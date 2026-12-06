-- The books the plugin downloaded and where it saved them, behind the "downloaded" marks and Open.
--
-- A book is found by its download link or by its id in the catalog, so a book moved by a new download folder
-- or a link that changed (signed links, Kavita's API key) is still found. Both are kept as hashes: a download
-- link may hold the reader's API key. Books are dropped once their file is gone, unless their whole folder is
-- (a card that is not mounted), and the ones recorded longest ago once there are too many. Order comes from a
-- counter, not the clock, which an e-reader may lose.
local lfs = require("libs/libkoreader-lfs")

local RequestHeaders = require("utils.request_headers")

local LocalLibrary = {
	MAX_BOOKS = 5000,
}

-- file: the ledger; store: its LuaSettings, opened on first use; books: key -> { path, seq };
-- refs: seq -> number of keys of that book; count: number of books
local state = {}
local generation = 0

local function hash(prefix, text)
	return prefix .. require("ffi/sha2").sha256(text):sub(1, 32)
end

local function isSeq(seq)
	return type(seq) == "number" and seq >= 1 and seq < 2 ^ 50 and math.floor(seq) == seq
end

local function load()
	if state.books or not state.file then
		return state.books
	end
	local store = require("luasettings"):open(state.file)
	local books, refs, count, last = {}, {}, 0, 0
	local stored = store:readSetting("books")
	for key, entry in pairs(type(stored) == "table" and stored or {}) do
		if type(key) == "string" and type(entry) == "table" and type(entry.path) == "string"
			and isSeq(entry.seq) then
			books[key] = { path = entry.path, seq = entry.seq }
			if not refs[entry.seq] then
				count = count + 1
			end
			refs[entry.seq] = (refs[entry.seq] or 0) + 1
			last = math.max(last, entry.seq)
		end
	end
	state.store, state.books, state.refs, state.count, state.next_seq = store, books, refs, count, last + 1
	return books
end

local function forget(key)
	local entry = state.books[key]
	if not entry then
		return
	end
	state.books[key] = nil
	local left = state.refs[entry.seq] - 1
	if left > 0 then
		state.refs[entry.seq] = left
	else
		state.refs[entry.seq] = nil
		state.count = state.count - 1
	end
	state.dirty = true
end

local function forgetBook(seq)
	for key, entry in pairs(state.books) do
		if entry.seq == seq then
			forget(key)
		end
	end
end

local function keysOf(id, urls)
	local keys = {}
	if type(id) == "string" and id ~= "" then
		keys[#keys + 1] = hash("i", id)
	end
	for _, link in ipairs(urls or {}) do
		if type(link) == "string" and link ~= "" then
			keys[#keys + 1] = hash("u", link)
		end
	end
	return keys
end

--- The id of a book across the catalogs of one server: its origin, without credentials, and the book's id.
-- Plain text, kept with queued and synced books until they are downloaded.
-- @return string|nil
function LocalLibrary.bookId(catalog_url, id)
	if type(id) ~= "string" or id == "" then
		return nil
	end
	local origin = RequestHeaders.originKey(catalog_url)
	return origin and origin .. "\n" .. id or nil
end

--- Uses the ledger in `file`, which is only read once it is needed.
function LocalLibrary.open(file)
	state = { file = file }
end

--- Number of changes so far: marks worked out at an older one may be out of date.
function LocalLibrary.generation()
	return generation
end

--- Notes that the book downloaded from `url`, with the id `id` (see bookId), was saved at `path`.
function LocalLibrary.record(path, url, id)
	generation = generation + 1
	if type(path) ~= "string" or not load() then
		return
	end
	local keys = keysOf(id, { url })
	if #keys == 0 then
		return
	end
	local seq = state.next_seq
	state.next_seq = seq + 1
	for _, key in ipairs(keys) do
		forget(key)
		state.books[key] = { path = path, seq = seq }
	end
	state.refs[seq] = #keys
	state.count = state.count + 1
	state.dirty = true
	while state.count > LocalLibrary.MAX_BOOKS do
		local oldest
		for recorded in pairs(state.refs) do
			if not oldest or recorded < oldest then
				oldest = recorded
			end
		end
		forgetBook(oldest)
	end
end

--- Where a book is on the device, by its id (see bookId) or any of its download links.
-- @return string|nil Path of the book's file
function LocalLibrary.find(id, urls)
	if not load() then
		return nil
	end
	for _, key in ipairs(keysOf(id, urls)) do
		local entry = state.books[key]
		if entry then
			if lfs.attributes(entry.path, "mode") == "file" then
				return entry.path
			end
			local folder = entry.path:match("^(.*)/[^/]*$")
			if folder and folder ~= "" and lfs.attributes(folder, "mode") == "directory" then
				forgetBook(entry.seq)
			end
		end
	end
	return nil
end

--- Writes the ledger if it changed.
function LocalLibrary.flush()
	if not (state.dirty and state.store) then
		return
	end
	state.store:saveSetting("books", state.books)
	state.store:flush()
	state.dirty = false
end

--- Deletes the ledger and stops recording. Loads nothing: the plugin's folder may be gone already.
function LocalLibrary.delete()
	local file = state.file
	state = {}
	generation = generation + 1
	if file then
		os.remove(file)
		os.remove(file .. ".old")
	end
end

return LocalLibrary
