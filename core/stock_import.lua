-- Imports the catalogs of KOReader's own OPDS plugin, which keeps them in settings/opds.lua.
--
-- Reading is all that is done to that file: it is loaded in an empty environment, never saved, and what it holds
-- is copied (a username and a password included) into the list of OPDS Plus on this device only.
-- A catalog is the same as one of OPDS Plus when its address and username are.

local Constants = require("models.constants")
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local StockImport = {}

-- A settings file is a few kilobytes: a file this size is not one
local MAX_FILE_SIZE = 1024 * 1024

--- Where KOReader's OPDS plugin keeps its catalogs
function StockImport.path()
	return DataStorage:getSettingsDir() .. "/opds.lua"
end

--- Whether there is a file of KOReader's OPDS plugin to read
function StockImport.available(path)
	return lfs.attributes(path or StockImport.path(), "mode") == "file"
end

local function trimmed(value)
	return type(value) == "string" and value:match("^%s*(.-)%s*$") or ""
end

local function nonEmpty(value)
	return type(value) == "string" and value ~= "" and value or nil
end

-- What identifies a catalog: its address, without differences of case in the scheme and the host or a closing
-- slash, and the user it signs in as
local function keyOf(server)
	local url = trimmed(server.url)
	local scheme, rest = url:match("^(%a+://)(.*)$")
	if scheme then
		local host, path = rest:match("^([^/]*)(.*)$")
		url = scheme:lower() .. host:lower() .. path
	end
	url = url:gsub("/+$", "")
	return url .. "\0" .. (server.username or "")
end

-- The catalogs both plugins list when they are new, which a person may have removed on purpose
local default_keys
local function isDefault(catalog)
	if not default_keys then
		default_keys = {}
		for _, server in ipairs(Constants.DEFAULT_SERVERS) do
			default_keys[keyOf(server)] = true
		end
	end
	return default_keys[keyOf(catalog)] == true
end

-- The fields of a catalog that both plugins have, or nil when it is not one
local function normalize(entry)
	if type(entry) ~= "table" then
		return nil
	end
	local title, url = trimmed(entry.title), trimmed(entry.url)
	if title == "" or url == "" then
		return nil
	end
	return {
		title = title,
		url = url:match("^%a+://") and url or "http://" .. url,
		username = nonEmpty(entry.username),
		password = nonEmpty(entry.password),
		raw_names = entry.raw_names and true or nil,
		sync = entry.sync and true or nil,
	}
end

--- The catalogs of KOReader's OPDS plugin
-- @param path string|nil Its settings file (default: settings/opds.lua)
-- @return table|nil Catalogs, in its order; empty when the file has none of its own (it lists the ones it
-- offers a new person only once they were changed); nil when there is no file or it cannot be read
-- @return string|nil "missing" or "unreadable"
function StockImport.read(path)
	path = path or StockImport.path()
	if not StockImport.available(path) then
		return nil, "missing"
	end
	local size = lfs.attributes(path, "size")
	local chunk, err
	if size and size <= MAX_FILE_SIZE then
		chunk, err = loadfile(path)
	else
		err = "too large to be a settings file"
	end
	if not chunk then
		logger.warn("OPDS Plus: cannot read the catalogs of KOReader's OPDS plugin", path, err)
		return nil, "unreadable"
	end
	-- A settings file only holds data: let it see nothing of KOReader
	if setfenv then
		setfenv(chunk, {})
	end
	local ok, data = pcall(chunk)
	if not ok or type(data) ~= "table" then
		logger.warn("OPDS Plus: cannot read the catalogs of KOReader's OPDS plugin", path, data)
		return nil, "unreadable"
	end
	local catalogs = {}
	if type(data.servers) == "table" then
		for _, entry in ipairs(data.servers) do
			catalogs[#catalogs + 1] = normalize(entry)
		end
	end
	return catalogs
end

--- What an import would do
-- @param servers table Catalogs of OPDS Plus
-- @param catalogs table From StockImport.read
-- @return table items (every catalog once, in its order: catalog, and existing when OPDS Plus has it),
-- new (what a merge adds: not in OPDS Plus, and not one that both plugins list when they are new, which a
-- person may have removed), same (how many OPDS Plus has already) and removed (how many a replace drops)
function StockImport.plan(servers, catalogs)
	local have = {}
	for _, server in ipairs(servers) do
		have[keyOf(server)] = have[keyOf(server)] or server
	end
	local plan = { items = {}, new = {}, same = 0, removed = 0 }
	local seen, kept = {}, {}
	for _, catalog in ipairs(catalogs) do
		local key = keyOf(catalog)
		if not seen[key] then
			seen[key] = true
			local existing = have[key]
			plan.items[#plan.items + 1] = { catalog = catalog, existing = existing }
			if existing then
				plan.same = plan.same + 1
				kept[existing] = true
			elseif not isDefault(catalog) then
				plan.new[#plan.new + 1] = catalog
			end
		end
	end
	for _, server in ipairs(servers) do
		if not kept[server] then
			plan.removed = plan.removed + 1
		end
	end
	return plan
end

local function copy(catalog)
	return {
		title = catalog.title,
		url = catalog.url,
		username = catalog.username,
		password = catalog.password,
		raw_names = catalog.raw_names,
		sync = catalog.sync,
	}
end

--- Add what is new to the end of the list of OPDS Plus
-- @return number How many catalogs were added
function StockImport.merge(servers, plan)
	for _, catalog in ipairs(plan.new) do
		servers[#servers + 1] = copy(catalog)
	end
	return #plan.new
end

--- Make the list of OPDS Plus that of KOReader's plugin, in its order. A catalog in both stays as it is, with
-- the options of OPDS Plus it has.
-- @return table The catalogs of OPDS Plus that are no more
function StockImport.replace(servers, plan)
	local old = {}
	for index, server in ipairs(servers) do
		old[index] = server
	end
	local kept = {}
	for position = #servers, 1, -1 do
		servers[position] = nil
	end
	for _, item in ipairs(plan.items) do
		servers[#servers + 1] = item.existing or copy(item.catalog)
		kept[item.existing or false] = true
	end
	local removed = {}
	for _, server in ipairs(old) do
		if not kept[server] then
			removed[#removed + 1] = server
		end
	end
	return removed
end

return StockImport
