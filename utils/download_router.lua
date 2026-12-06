-- Download subfolders: turns a folder template such as "{Author}/[{Series}]" and a book's metadata into
-- the relative folder the book is saved in.
--
-- A template is text and {Name} tokens; a part in [ ] is left out when any token in it is empty. Values are
-- put in as they are, never read as a template again, and every folder name is made safe for FAT and
-- Windows, so no value can add a folder level or climb out of the download folder.

local util = require("util")

local DownloadRouter = {}

DownloadRouter.TOKENS = { "Catalog", "Author", "Series", "SeriesIndex", "Title", "Language", "Format" }
DownloadRouter.MAX_DEPTH = 6
DownloadRouter.MAX_COMPONENT_BYTES = 120

local KNOWN = {}
for _, name in ipairs(DownloadRouter.TOKENS) do
	KNOWN[name] = true
end

--- Splits a template into parts: { text = "..." }, { token = "Name" } and { group = { parts } }.
-- @return table|nil parts, or nil, error code, detail
local function parse(template)
	local parts, group = {}, nil
	local target = parts
	local position, length = 1, #template
	while position <= length do
		local char = template:sub(position, position)
		if char == "{" then
			local close = template:find("}", position + 1, true)
			if not close then
				return nil, "unclosed_token"
			end
			local name = template:sub(position + 1, close - 1)
			if not KNOWN[name] then
				return nil, "unknown_token", name
			end
			target[#target + 1] = { token = name }
			position = close + 1
		elseif char == "}" then
			return nil, "stray_brace"
		elseif char == "[" then
			if group then
				return nil, "nested_group"
			end
			group = {}
			target = group
			position = position + 1
		elseif char == "]" then
			if not group then
				return nil, "stray_bracket"
			end
			parts[#parts + 1] = { group = group }
			group, target = nil, parts
			position = position + 1
		else
			local stop = template:find("[{}%[%]]", position) or length + 1
			target[#target + 1] = { text = template:sub(position, stop - 1) }
			position = stop
		end
	end
	if group then
		return nil, "unclosed_group"
	end
	return parts
end

local function splitFolders(path)
	local folders = {}
	for folder in path:gmatch("[^/]+") do
		folders[#folders + 1] = folder
	end
	return folders
end

--- Checks a template.
-- @param template string|nil An empty template, or none, means no subfolders
-- @return true, or nil, error code ("unclosed_token", "unknown_token", "stray_brace", "nested_group",
--   "stray_bracket", "unclosed_group", "too_deep", "dot_folder"), detail (the unknown name, the depth limit)
function DownloadRouter.validate(template)
	local parts, code, detail = parse(template or "")
	if not parts then
		return nil, code, detail
	end
	-- The longest path the template can make, with a stand-in for every value
	local skeleton = {}
	for _, part in ipairs(parts) do
		for _, piece in ipairs(part.group or { part }) do
			skeleton[#skeleton + 1] = piece.text or "x"
		end
	end
	local folders = splitFolders(table.concat(skeleton))
	if #folders > DownloadRouter.MAX_DEPTH then
		return nil, "too_deep", DownloadRouter.MAX_DEPTH
	end
	for _, folder in ipairs(folders) do
		local name = util.trim(folder)
		if name == "." or name == ".." then
			return nil, "dot_folder"
		end
	end
	return true
end

-- A value on one line, with no slash to make a folder of it
local function cleanValue(value)
	if type(value) == "number" then
		value = tostring(value)
	end
	if type(value) ~= "string" then
		return ""
	end
	value = value:gsub("[/\\]", "_"):gsub("[\t\n\r\v\f]", " "):gsub("%c", ""):gsub("%s+", " ")
	return util.trim(value)
end

-- A folder name FAT and Windows accept, that is not hidden and not . or ..
local function cleanFolder(name)
	name = util.fixUtf8(name:gsub("%c", ""), "")
	name = util.replaceAllInvalidChars(name):gsub("^[%s%.]+", "")
	if #name > DownloadRouter.MAX_COMPONENT_BYTES then
		name = util.fixUtf8(name:sub(1, DownloadRouter.MAX_COMPONENT_BYTES), ""):gsub("[%s%.]+$", "")
	end
	return name
end

local function fill(parts, values, out)
	for _, part in ipairs(parts) do
		if part.text then
			out[#out + 1] = part.text
		elseif part.token then
			out[#out + 1] = cleanValue(values[part.token])
		else
			local inner = {}
			local complete = true
			for _, piece in ipairs(part.group) do
				if piece.token then
					local value = cleanValue(values[piece.token])
					if value == "" then
						complete = false
						break
					end
					inner[#inner + 1] = value
				else
					inner[#inner + 1] = piece.text
				end
			end
			if complete then
				out[#out + 1] = table.concat(inner)
			end
		end
	end
	return out
end

--- The relative folder a book goes to.
-- @param template string|nil See validate
-- @param values table Token name -> value; see valuesFor
-- @return string Folders separated by "/", or "" for none, which also stands for a template with an error;
--   then the error code follows
function DownloadRouter.render(template, values)
	if template == nil or template == "" then
		return ""
	end
	local ok, code = DownloadRouter.validate(template)
	if not ok then
		return "", code
	end
	local folders = {}
	for _, folder in ipairs(splitFolders(table.concat(fill(parse(template), values or {}, {})))) do
		folder = cleanFolder(folder)
		if folder ~= "" then
			folders[#folders + 1] = folder
			if #folders == DownloadRouter.MAX_DEPTH then
				break
			end
		end
	end
	return table.concat(folders, "/")
end

-- "3.0" -> "3", "03" -> "3", "1.50" -> "1.5"; anything else as it is
local function seriesIndex(index)
	if type(index) == "number" then
		index = tostring(index)
	end
	if type(index) ~= "string" then
		return nil
	end
	local whole, fraction = index:match("^%s*(%d+)%.?(%d*)%s*$")
	if not whole then
		return index
	end
	whole = whole:gsub("^0+", "")
	fraction = fraction:gsub("0+$", "")
	if whole == "" then
		whole = "0"
	end
	return fraction ~= "" and whole .. "." .. fraction or whole
end

local function text(value)
	return type(value) == "string" and value:find("%S") and value or nil
end

--- The token values of a catalog entry.
-- @param item table Book item of a feed (title, author, series, series_index, language)
-- @param catalog string|nil Title of the catalog
-- @param filetype string|nil File type of the format being downloaded
-- @return table Token name -> value, without the ones that are unknown
function DownloadRouter.valuesFor(item, catalog, filetype)
	item = item or {}
	local series = text(item.series)
	return {
		Catalog = text(catalog),
		Author = text(item.author),
		Series = series,
		SeriesIndex = series and seriesIndex(item.series_index) or nil,
		Title = text(item.title),
		Language = text(item.language),
		Format = text(filetype) and filetype:upper() or nil,
	}
end

--- A folder below another.
-- @param base string
-- @param relative string Folders from render; "" gives base
function DownloadRouter.join(base, relative)
	if relative == nil or relative == "" then
		return base
	end
	return base:gsub("/+$", "") .. "/" .. relative
end

--- Whether a path is below a folder, without any empty, . or .. folder on the way.
-- Compares the paths as written: it does not follow links.
function DownloadRouter.isUnder(base, path)
	if type(base) ~= "string" or base == "" or type(path) ~= "string" then
		return false
	end
	local prefix = base:gsub("/+$", "") .. "/"
	if path:sub(1, #prefix) ~= prefix or #path == #prefix then
		return false
	end
	for folder in (path:sub(#prefix + 1) .. "/"):gmatch("([^/]*)/") do
		if folder == "" or folder == "." or folder == ".." then
			return false
		end
	end
	return true
end

return DownloadRouter
