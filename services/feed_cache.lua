-- Saved copies of catalog pages on disk, so a catalog opens at once and can be browsed without Wi-Fi.
--
-- Each page is one file, <sha256 of its cache key>.feed: an "OPDSPLUS-FEED 1" line, "name<TAB>value"
-- lines (the key it was saved for, its address, the catalog it belongs to and the HTTP validators), an
-- empty line, then the page exactly as the server sent it. Nothing in it is ever run as Lua. The file's
-- modification time is when the server last sent or confirmed the page.
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local Constants = require("models.constants")

local FeedCache = {}

local MAGIC = "OPDSPLUS-FEED 1"
local HEADER_LINES = 16
local FIELDS = { "url", "catalog", "etag", "last_modified", "content_type", "authentication_link", "response_url" }

-- getFullDataDir() makes a relative data dir absolute (Kindle runs from "."), but it is
-- missing on older KOReader and returns nil for other relative data dirs.
local function getBaseDir()
	local dir = DataStorage.getFullDataDir and DataStorage:getFullDataDir()
	return dir or DataStorage:getDataDir()
end

local CACHE_DIR = getBaseDir() .. "/cache/opds_plus/feeds"

local function isEntryName(name)
	return name:match("^%x+%.feed$") ~= nil
end

local function isOwnName(name)
	return isEntryName(name) or name:match("^%x+%.feed%.tmp$") ~= nil
end

local function ensureDir(path)
	if lfs.attributes(path, "mode") == "directory" then
		return true
	end
	local current = path:sub(1, 1) == "/" and "" or nil
	for part in path:gmatch("[^/]+") do
		current = current and (current .. "/" .. part) or part
		if lfs.attributes(current, "mode") ~= "directory" and not lfs.mkdir(current) then
			return false
		end
	end
	return true
end

local function pathFor(key)
	return CACHE_DIR .. "/" .. require("ffi/sha2").sha256(key) .. ".feed"
end

local function usableKey(key)
	return type(key) == "string" and key ~= "" and not key:find("[\r\n]")
end

-- The header fields of `text` (the start of a saved file), and where the page starts; nil when it is
-- not a saved feed.
local function parseHeader(text)
	if text:sub(1, #MAGIC + 1) ~= MAGIC .. "\n" then
		return nil
	end
	local header_end = text:find("\n\n", #MAGIC + 1, true)
	if not header_end then
		return nil
	end
	local fields = {}
	for line in text:sub(#MAGIC + 2, header_end):gmatch("([^\n]*)\n") do
		local name, value = line:match("^([%w_]+)\t(.*)$")
		if not name then
			return nil
		end
		fields[name] = value
	end
	return fields, header_end + 2
end

-- The header of the file at `path`, read line by line so a large page is never loaded for it.
local function readHeader(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local lines = {}
	for _ = 1, HEADER_LINES do
		local line = f:read("*l")
		if line == nil then
			break
		end
		lines[#lines + 1] = line
		if line == "" then
			break
		end
	end
	f:close()
	if lines[#lines] ~= "" then
		return nil
	end
	return (parseHeader(table.concat(lines, "\n") .. "\n"))
end

local function listEntries()
	local files, total = {}, 0
	if lfs.attributes(CACHE_DIR, "mode") ~= "directory" then
		return files, total
	end
	for name in lfs.dir(CACHE_DIR) do
		if isEntryName(name) then
			local path = CACHE_DIR .. "/" .. name
			local attr = lfs.attributes(path)
			if attr and attr.mode == "file" then
				files[#files + 1] = { path = path, size = attr.size or 0, mtime = attr.modification or 0 }
				total = total + (attr.size or 0)
			end
		end
	end
	return files, total
end

local function prune(max_bytes, keep_path)
	if not max_bytes or max_bytes <= 0 then
		return
	end
	local files, total = listEntries()
	if total <= max_bytes then
		return
	end
	table.sort(files, function(a, b)
		return a.mtime < b.mtime
	end)
	for _, file in ipairs(files) do
		if total <= max_bytes then
			break
		end
		if file.path ~= keep_path and os.remove(file.path) then
			total = total - file.size
		end
	end
end

--- The page saved for `key`, or nil.
-- @return table|nil { xml, etag, last_modified, content_type, authentication_link, response_url, url,
-- catalog, saved_at } (saved_at: when the server last sent or confirmed it, in os.time() seconds)
function FeedCache.get(key)
	if not usableKey(key) then
		return nil
	end
	local path = pathFor(key)
	local attr = lfs.attributes(path)
	if not attr or attr.mode ~= "file" then
		return nil
	end
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local data = f:read("*a")
	f:close()
	local fields, body_start = parseHeader(data or "")
	if not fields or fields.key ~= key or body_start > #data then
		return nil
	end
	local copy = { xml = data:sub(body_start), saved_at = attr.modification or 0 }
	for _, name in ipairs(FIELDS) do
		copy[name] = fields[name]
	end
	return copy
end

--- Whether a page is saved for `key`; reads only the start of the file.
function FeedCache.has(key)
	if not usableKey(key) then
		return false
	end
	local fields = readHeader(pathFor(key))
	return fields ~= nil and fields.key == key
end

--- Remove the page saved for `key`, if any.
function FeedCache.remove(key)
	if usableKey(key) then
		os.remove(pathFor(key))
	end
end

local function write(key, entry)
	local xml = entry.xml
	if type(xml) ~= "string" or xml == "" or #xml > Constants.FEED_CACHE.MAX_ENTRY_BYTES then
		return false
	end
	local lines = { MAGIC, "key\t" .. key }
	for _, name in ipairs(FIELDS) do
		local value = entry[name]
		if value ~= nil then
			if type(value) ~= "string" or value:find("[\r\n]") then
				return false
			end
			lines[#lines + 1] = name .. "\t" .. value
		end
	end
	if not ensureDir(CACHE_DIR) then
		return false
	end

	-- Write beside the target and rename, so a crash never leaves half a page behind.
	local path = pathFor(key)
	local tmp_path = path .. ".tmp"
	local f = io.open(tmp_path, "wb")
	if not f then
		return false
	end
	local written = f:write(table.concat(lines, "\n"), "\n\n", xml)
	local closed = f:close()
	if not (written and closed and os.rename(tmp_path, path)) then
		os.remove(tmp_path)
		return false
	end
	return path
end

--- Save a page, replacing what was saved for `key`, then drop the oldest pages over `max_bytes`. A page
-- that can't be saved (too large, or the write failed) removes what was saved for `key`: that is out of
-- date, and would otherwise be shown as the page.
-- @param entry table { xml, url, catalog, etag, last_modified, content_type, authentication_link, response_url }
-- @param max_bytes number|nil Size of all saved pages together; nil or 0 for no limit
-- @return boolean Whether it was saved
function FeedCache.put(key, entry, max_bytes)
	if not usableKey(key) then
		return false
	end
	local path = type(entry) == "table" and write(key, entry)
	if not path then
		FeedCache.remove(key)
		return false
	end
	prune(max_bytes, path)
	return true
end

--- Mark the page saved for `key` as confirmed now (the server answered 304 Not Modified).
-- @param validators table|nil { etag, last_modified } the server confirmed: a saved page with others is
-- another version of it, and is left as it is
-- @return boolean Whether the saved page was marked
function FeedCache.touch(key, validators)
	if not usableKey(key) then
		return false
	end
	local path = pathFor(key)
	if lfs.attributes(path, "mode") ~= "file" then
		return false
	end
	if validators then
		local fields = readHeader(path)
		if not fields or fields.key ~= key or fields.etag ~= validators.etag
			or fields.last_modified ~= validators.last_modified then
			return false
		end
	end
	return lfs.touch(path) ~= nil
end

--- Remove every page saved for the catalog at `catalog_url`.
-- @return number How many were removed
function FeedCache.purgeCatalog(catalog_url)
	if type(catalog_url) ~= "string" or catalog_url == "" then
		return 0
	end
	local removed = 0
	for _, file in ipairs((listEntries())) do
		local fields = readHeader(file.path)
		if fields and fields.catalog == catalog_url and os.remove(file.path) then
			removed = removed + 1
		end
	end
	return removed
end

--- Remove every saved page; files that are not ours stay.
function FeedCache.clear()
	if lfs.attributes(CACHE_DIR, "mode") ~= "directory" then
		return
	end
	for name in lfs.dir(CACHE_DIR) do
		if isOwnName(name) then
			os.remove(CACHE_DIR .. "/" .. name)
		end
	end
end

--- Remove every saved page and, when nothing else is in them, the plugin's cache directories.
-- lfs.rmdir only removes empty directories, so files that are not ours are never deleted.
function FeedCache.purge()
	FeedCache.clear()
	lfs.rmdir(CACHE_DIR)
	lfs.rmdir(CACHE_DIR:match("^(.*)/[^/]+$"))
end

--- How many pages are saved and the space they take.
function FeedCache.stats()
	local files, total = listEntries()
	return { count = #files, bytes = total }
end

return FeedCache
