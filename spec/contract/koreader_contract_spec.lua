-- Contract checks between the specs' stand-ins and a real KOReader install.
--
-- The rest of the suite runs against stand-ins (spec/support/, spec/vendor/) so that it needs no KOReader.
-- This tier is their safety net. It runs the stand-ins against the real modules, and it checks that every
-- KOReader API the plugin calls still exists. It is opt-in: it only runs when it finds a KOReader install
-- (KOREADER_DIR, default /usr/lib/koreader), so CI and fresh clones stay hermetic.
--
--   scripts/test.sh --contract
--   KOREADER_DIR=/opt/koreader scripts/test.sh --contract
local helper = require("helper")
local lfs = require("lfs")

local KOREADER = (os.getenv("KOREADER_DIR") or "/usr/lib/koreader"):gsub("/+$", "")

local function read(path)
	local handle = assert(io.open(path, "rb"))
	local content = handle:read("*a")
	handle:close()
	return content
end

if lfs.attributes(KOREADER .. "/frontend/util.lua", "mode") ~= "file" then
	describe("KOReader contract", function()
		pending("no KOReader install at " .. KOREADER .. ": set KOREADER_DIR to run these checks")
	end)
	return
end

local function pack(...)
	return { n = select("#", ...), ... }
end

-- Runs a real KOReader file and returns what it returns, without registering it with require(): the
-- stand-ins that the specs use for the same module stay in place. `stand_ins` replaces the modules the
-- file needs native libraries for; everything else it requires comes from the install.
local function load_real(relative, stand_ins)
	local saved_path = package.path
	package.path = table.concat({
		KOREADER .. "/?.lua",
		KOREADER .. "/frontend/?.lua",
		KOREADER .. "/common/?.lua",
		package.path,
	}, ";")
	local already_loaded = {}
	for name in pairs(package.loaded) do
		already_loaded[name] = true
	end
	local saved = {}
	for name, value in pairs(stand_ins or {}) do
		saved[name] = { loaded = package.loaded[name], preload = package.preload[name] }
		package.loaded[name] = nil
		package.preload[name] = function()
			return value
		end
	end
	local ok, result = pcall(function()
		return assert(loadfile(KOREADER .. "/" .. relative))()
	end)
	for name, previous in pairs(saved) do
		package.loaded[name] = previous.loaded
		package.preload[name] = previous.preload
	end
	-- What the file required stays with it and does not leak into the specs that follow
	for name in pairs(package.loaded) do
		if not already_loaded[name] and not saved[name] then
			package.loaded[name] = nil
		end
	end
	package.path = saved_path
	assert(ok, result)
	return result
end

-- A call's outcome for comparing two implementations: its results, or just the fact that it failed
-- (error messages carry the position of the code that raised them).
local function outcome(fn, ...)
	local results = pack(pcall(fn, ...))
	if not results[1] then
		return { failed = true }
	end
	return results
end

local function show(args)
	local parts = {}
	for index = 1, args.n or #args do
		parts[index] = string.format("%q", tostring(args[index]))
	end
	return table.concat(parts, ", ")
end

describe("KOReader contract", function()
	before_each(helper.reset)
	after_each(helper.reset)

	describe("vendored files", function()
		local vendored = {
			["luxl.lua"] = "frontend/luxl.lua",
			["socket/url.lua"] = "common/socket/url.lua",
		}
		for copy, original in pairs(vendored) do
			it("spec/vendor/" .. copy .. " is the " .. original .. " of the installed KOReader", function()
				assert(
					read(helper.spec_root .. "/vendor/" .. copy) == read(KOREADER .. "/" .. original),
					"spec/vendor/"
						.. copy
						.. " differs from "
						.. original
						.. ": copy the installed file and update spec/vendor/README.md"
				)
			end)
		end
	end)

	describe("the util stand-in", function()
		local stand_in, real

		before_each(function()
			stand_in = require("util")
			real = load_real("frontend/util.lua", {
				["ffi/utf8proc"] = {},
				["ffi/util"] = {
					isAndroid = function()
						return false
					end,
				},
			})
			-- The original parses `mount`; util_stub.lua always answers "ext4"
			real.getFilesystemType = stand_in.getFilesystemType
		end)

		local function agrees(name, cases)
			for _, args in ipairs(cases) do
				args.n = args.n or #args
				local expected = outcome(real[name], unpack(args, 1, args.n))
				local actual = outcome(stand_in[name], unpack(args, 1, args.n))
				assert.same(expected, actual, name .. "(" .. show(args) .. ")")
			end
		end

		local long_name = string.rep("\u{e9}", 300) .. ".epub"

		local cases = {
			trim = { { "" }, { "   " }, { "x" }, { "  x  " }, { "\t a b \n" }, { "a  b" }, { " \u{e9} " } },
			stringEndsWith = { { "file.epub", ".epub" }, { "file.epub", "" }, { "a", "abc" }, { "", "" }, { "abc", "c" } },
			replaceAllInvalidChars = {
				{ "a/b" }, { 'a:b*c?"<>|' }, { "name. " }, { "a  " }, { ".." }, { "" }, { " ..x. . " }, { "a\\b" },
			},
			splitFilePathName = {
				{ "" }, { "a" }, { "/" }, { "/a" }, { "a/b" }, { "/x/y/z.epub" }, { "dir/" }, { "../x.epub" },
			},
			splitFileNameSuffix = {
				{ "" }, { "a" }, { "a.b" }, { "a.b.c" }, { ".hidden" }, { "a." }, { "x.EPUB" }, { "dir.d/file" },
			},
			getFileNameSuffix = { { "" }, { "a" }, { "a.b" }, { "a.b.c" }, { "x.EPUB" }, { "dir.d/file" } },
			fixUtf8 = {
				{ "ok", "?" }, { "\255", "?" }, { "a\195", "" }, { "\195\169\128x", "?" }, { "", "?" },
				{ "\240\159\152\128", "?" }, { "\240\159\152", "?" },
				-- A folder name cut at a byte limit in the middle of a character
				{ string.rep("\u{e9}", 61):sub(1, 121), "" },
			},
			unicodeCodepointToUtf8 = {
				{ 65 }, { 233 }, { 0x7FF }, { 0x800 }, { 8364 }, { 0xFFFF }, { 128512 }, { 0x10FFFF },
			},
			htmlEntitiesToUtf8 = {
				{ "&amp;" }, { "&lt;b&gt;" }, { "&#65;" }, { "&#x1F600;" }, { "&nbsp;" }, { "&unknown;" },
				{ "a &amp;amp; b" }, { "&#xZZ;" }, { "no entity" },
			},
			htmlToPlainText = { { "<p>Hi</p>" }, { "a<br/>b" }, { "plain" }, { "x &amp; y" }, { "<b>bold</b> &lt;3" } },
			htmlToPlainTextIfHtml = { { "<p>Hi</p>" }, { "plain" }, { "a &amp; b" }, { "<b>x</b>" }, { "" } },
			getSafeFilename = {
				{ "a/b.epub" }, { "a:b.epub" }, { "x\n y.epub" }, { long_name }, { "<b>T</b>.pdf" },
				{ "no suffix" }, { "a/b.epub", "/tmp" }, { "a.thisisalongextension" }, { "a\r\nb\tc.epub" },
			},
			urlEncode = { { "a b" }, { "a/b?c=d&e" }, { "\u{e9}" }, { "100%" }, { "a b", "" }, { "a/b c", "/" } },
		}
		for name, name_cases in pairs(cases) do
			it("util." .. name .. " gives what KOReader gives", function()
				agrees(name, name_cases)
			end)
		end

		it("util.gsplit splits like KOReader", function()
			local function parts(module, ...)
				local list = {}
				for part in module.gsplit(...) do
					list[#list + 1] = part
				end
				return list
			end

			for _, args in ipairs({
				{ "a,b,,c", "," },
				{ "a b  c" },
				{ "abc", "x" },
				{ ",a,", ",", false, true },
				{ "a1b22c", "%d+", true },
				{ "", "," },
			}) do
				assert.same(parts(real, unpack(args)), parts(stand_in, unpack(args)), show(args))
			end
			assert.has_error(function()
				parts(real, "abc", "x*")
			end)
			assert.has_error(function()
				parts(stand_in, "abc", "x*")
			end)
		end)

		it("util.makePath and util.removeFile report what KOReader reports", function()
			local function exercise(module)
				local base = helper.tmpdir()
				local function relative(value)
					return type(value) == "string" and (value:gsub(base:gsub("%p", "%%%0"), "<tmp>")) or value
				end
				local nested = base .. "/a/b/c"
				local created, create_err = module.makePath(nested)
				local again = module.makePath(nested)
				local handle = assert(io.open(base .. "/file.txt", "w"))
				handle:close()
				local through_file, through_err = module.makePath(base .. "/file.txt/sub")
				local removed = module.removeFile(base .. "/file.txt")
				local not_a_file, not_a_file_err = module.removeFile(base .. "/a")
				local no_file, no_file_err = module.removeFile(nil)
				return {
					created = created and true,
					create_err = create_err,
					again = again,
					is_directory = lfs.attributes(nested, "mode"),
					through_file = through_file,
					through_err = relative(through_err),
					removed = removed and true,
					file_gone = lfs.attributes(base .. "/file.txt", "mode"),
					not_a_file = not_a_file,
					not_a_file_err = relative(not_a_file_err),
					no_file = no_file,
					no_file_err = no_file_err,
				}
			end

			assert.same(exercise(real), exercise(stand_in))
		end)
	end)

	describe("the ffi/util stand-in", function()
		it("template fills in %1, %2... like KOReader", function()
			local stand_in = require("ffi/util")
			local real = load_real("ffi/util.lua", { ["libs/libkoreader-lfs"] = lfs })
			-- KOReader's LuaJIT has Lua 5.2's table.pack; plain LuaJIT does not
			local original_pack = table.pack
			table.pack = original_pack or pack

			local ok, err = pcall(function()
				for _, args in ipairs({
					{ "no parameters" },
					{ "%1 of %2", "a", "b" },
					{ "%2 before %1", "a", "b" },
					{ "%3 is missing", "a" },
					{ "100%", "x" },
					{ "%10 is two digits", "a" },
					{ "%1 and %1", "x" },
					{ "%0 is not a parameter", "x" },
					{ "", "x" },
				}) do
					assert.same(
						outcome(real.template, unpack(args)),
						outcome(stand_in.template, unpack(args)),
						show(args)
					)
				end
			end)

			table.pack = original_pack
			assert(ok, err)
		end)
	end)

	describe("the socketutil stand-in", function()
		local stand_in, real

		before_each(function()
			stand_in = require("support.socketutil").new()
			-- LuaSocket comes from the test toolchain: KOReader's own socket.lua needs its native core
			require("socket")
			require("ltn12")
			real = load_real("frontend/socketutil.lua", {
				device = { model = "contract" },
				version = {
					getShortVersion = function()
						return "v0"
					end,
				},
				["socket.http"] = { USERAGENT = "LuaSocket 3" },
				["ssl.https"] = {},
				["ffi/util"] = require("ffi/util"),
			})
		end)

		it("has the constants of KOReader", function()
			local checked = 0
			for name, value in pairs(stand_in) do
				if type(name) == "string" and name:match("^[A-Z_]+$") then
					assert.equals(real[name], value, name)
					checked = checked + 1
				end
			end
			assert.is_true(checked >= 9)
		end)

		it("starts with the timeouts of KOReader", function()
			assert.equals(real.block_timeout, stand_in.block_timeout)
			assert.equals(real.total_timeout, stand_in.total_timeout)
		end)

		it("sets and resets the timeouts like KOReader", function()
			for _, args in ipairs({ { 1, 2 }, {}, { 7 } }) do
				real:set_timeout(unpack(args))
				stand_in:set_timeout(unpack(args))
				assert.same({ real.block_timeout, real.total_timeout }, { stand_in.block_timeout, stand_in.total_timeout })
			end

			real:reset_timeout()
			stand_in:reset_timeout()
			assert.same({ real.block_timeout, real.total_timeout }, { stand_in.block_timeout, stand_in.total_timeout })
		end)

		it("redacts what KOReader redacts from headers and requests", function()
			local headers = {
				authorization = "Basic abc",
				cookie = "a=b",
				["proxy-authorization"] = "x",
				["set-cookie"] = "c=d",
				accept = "text/html",
				["x-token"] = "visible",
			}
			local request = { url = "http://a.example/", user = "me", password = "pw", method = "GET", headers = headers }

			assert.same(real.redact_headers(headers), stand_in.redact_headers(headers))
			assert.same(real.redact_request(request), stand_in.redact_request(request))
		end)
	end)

	describe("the cache stand-in", function()
		local function exercise(Cache)
			local cache = Cache:new({ slots = 20 })
			local value = { xml = "<feed/>", etag = '"1"' }
			cache:insert("key", value)
			local found = cache:check("key")
			local missing = cache:check("other")
			cache:clear()
			return {
				same_table = rawequal(found, value),
				missing = missing,
				after_clear = cache:check("key"),
			}
		end

		it("stores, finds and clears plain tables like KOReader's Cache", function()
			local real = load_real("frontend/cache.lua", {
				["libs/libkoreader-lfs"] = lfs,
				["ffi/sha2"] = {
					md5 = function(text)
						return text
					end,
				},
			})

			assert.same(exercise(real), exercise(require("support.cache").new()))
			assert.same({ same_table = true }, { same_table = exercise(real).same_table })
		end)

		it("has no used_size, so the plugin must not call it", function()
			local real = load_real("frontend/cache.lua", {
				["libs/libkoreader-lfs"] = lfs,
				["ffi/sha2"] = { md5 = tostring },
			})

			assert.is_nil(real.used_size)
		end)
	end)

	describe("the KOReader API the plugin uses", function()
		-- Inherited from Widget and the base classes the scan can't see in a widget's own file
		local inherited = { new = true, extend = true, init = true, handleEvent = true }
		local inherited_from = {
			["ui/widget/imageviewer"] = { paintTo = "ui/widget/container/widgetcontainer" },
		}
		-- Modules whose members the scan can't judge: Device is assembled for each platform; the members of
		-- `socket` that are modules of their own live in other files
		local skipped = { device = true, socket = true }

		local function strip_comments(source)
			return (source:gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", ""))
		end

		local function real_source(module)
			local path_form = module:gsub("%.", "/")
			for _, form in ipairs({ "/frontend/", "/", "/common/" }) do
				local path = KOREADER .. form .. path_form .. ".lua"
				if lfs.attributes(path, "mode") == "file" then
					return read(path)
				end
			end
		end

		local function used_members()
			local names = helper.plugin_modules()
			-- The plugin's own modules are required with dots (core.parser), KOReader's with slashes
			local own, own_dirs = {}, {}
			for _, name in ipairs(names) do
				own[name] = true
				local dir = name:match("^([^.]+)%.")
				if dir then
					own_dirs[dir] = true
				end
			end
			local function is_own(module)
				local dir = module:match("^([^.]+)%.")
				return own[module] or (dir ~= nil and own_dirs[dir] == true)
			end

			local used = {} -- module -> member -> first file that uses it
			for _, name in ipairs(names) do
				local file = name:gsub("%.", "/") .. ".lua"
				local source = strip_comments(read(helper.plugin_root .. "/" .. file))
				-- `local host = require("socket.url").parse(url).host` binds a field of the module, not the module
				for alias, module, rest in source:gmatch(
					"local%s+([%w_]+)%s*=%s*require%s*%(?%s*[\"']([^\"']+)[\"']%s*%)?([^\n]*)") do
					if not is_own(module) and not rest:find("^%s*[%.:%[%(]") then
						for member in source:gmatch("%f[%w_]" .. alias .. "[.:]([%w_]+)") do
							used[module] = used[module] or {}
							used[module][member] = used[module][member] or file
						end
					end
				end
			end
			return used
		end

		it("is still there: every member of a KOReader module the plugin calls is in that module", function()
			local used = used_members()
			local scanned, missing = {}, {}
			for module, members in pairs(used) do
				local source = not skipped[module] and real_source(module)
				if source then
					scanned[#scanned + 1] = module
					for member, file in pairs(members) do
						local parent = inherited_from[module] and inherited_from[module][member]
						local definition = parent and real_source(parent) or source
						if not inherited[member] and not definition:find("%f[%w_]" .. member .. "%f[^%w_]") then
							missing[#missing + 1] = module .. "." .. member .. " (" .. file .. ")"
						end
					end
				end
			end
			table.sort(missing)

			assert.same({}, missing)
			-- The scan must have looked at something, or an empty result proves nothing
			assert.is_true(#scanned >= 20, "scanned only " .. #scanned .. " KOReader modules")
			local scanned_set = {}
			for _, module in ipairs(scanned) do
				scanned_set[module] = true
			end
			for _, module in ipairs({ "util", "ui/uimanager", "socketutil", "luxl", "ui/bidi", "ui/trapper" }) do
				assert.is_true(scanned_set[module], module .. " was not scanned")
			end
		end)
	end)

	describe("the touch menu that shows the settings", function()
		local touchmenu = read(KOREADER .. "/frontend/ui/widget/touchmenu.lua")
			:gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", "")

		local function settings_items()
			local stubs = require("support.ui").new().stubs
			stubs["ui.dialogs.update_dialog"] = {}
			local SettingsMenu = helper.load("config.settings_menu", stubs)
			local plugin = {
				settings = {},
				servers = { { title = "Example catalog" } },
				getSetting = function(self, key)
					return self.settings[key]
				end,
				getCurrentPresetName = function()
					return "Regular"
				end,
				getCoverHeightRatio = function()
					return 0.1
				end,
			}
			local items = {}
			local function walk(list)
				for _, item in ipairs(list) do
					items[#items + 1] = item
					local sub = item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
					if sub then
						walk(sub)
					end
				end
			end
			walk(SettingsMenu.create(plugin))
			helper.reset()
			return items
		end

		it("still reads every item field the settings menu sets", function()
			local fields, missing = {}, {}
			for _, item in ipairs(settings_items()) do
				for field in pairs(item) do
					fields[field] = true
				end
			end
			for field in pairs(fields) do
				if not touchmenu:find("%." .. field .. "%f[^%w_]") then
					missing[#missing + 1] = field
				end
			end
			table.sort(missing)
			assert.same({}, missing)
			for _, field in ipairs({ "keep_menu_open", "checked_func", "radio", "text_func", "enabled_func", "enabled" }) do
				assert.is_true(fields[field], field .. " is no longer used: the check proves less than it claims")
			end
		end)

		it("greys out a button given enabled = false, as the pin dialog's Move up / Move down", function()
			local buttontable = read(KOREADER .. "/frontend/ui/widget/buttontable.lua")
			assert.truthy(buttontable:find("enabled = btn_entry%.enabled,"))
		end)

		it("hands an item's callback the menu, which can repaint its items", function()
			assert.truthy(touchmenu:find("callback%(self%)"))
			assert.truthy(touchmenu:find("function TouchMenu:updateItems%("))
			assert.truthy(touchmenu:find("elseif not item%.keep_menu_open then%s+self:closeMenu%(%)"))
		end)
	end)

	describe("the marks of books that are on the device", function()
		local function source(relative)
			return (read(KOREADER .. "/frontend/" .. relative):gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", ""))
		end

		it("lays the mark over the top right corner of the cover", function()
			local overlap = source("ui/widget/overlapgroup.lua")
			assert.truthy(overlap:find("wget%.overlap_align"))
			assert.truthy(overlap:find("overlap_align == \"right\""))
			assert.truthy(overlap:find("self%.dimen"))
		end)

		it("asks a menu entry for its mark each time it draws it", function()
			local menu = source("ui/widget/menu.lua")
			assert.truthy(menu:find("mandatory_func = item%.mandatory_func"))
			assert.truthy(menu:find("self%.mandatory_func and self%.mandatory_func%(%) or self%.mandatory"))
		end)

		it("can tell whether the catalog is still on screen before redrawing it", function()
			local uimanager = source("ui/uimanager.lua")
			assert.truthy(uimanager:find("function UIManager:isWidgetShown%(widget%)"))
		end)
	end)

	describe("downloading many books at once", function()
		local function source(relative)
			return (read(KOREADER .. "/frontend/" .. relative):gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", ""))
		end

		-- downloadBatch shows its own message for each book and clears that callback before closing it
		it("cancels a run when the message it shows is closed, also after the run", function()
			local trapper = source("ui/trapper.lua")
			assert.truthy(trapper:find("function Trapper:dismissableRunInSubprocess%(task, trap_widget_or_string"))
			assert.truthy(trapper:find("trap_widget%.dismiss_callback = function%(%)%s+coroutine%.resume%(_coroutine, false%)"))
			assert.is_nil(trapper:find("trap_widget%.dismiss_callback = nil"))
			local infomessage = source("ui/widget/infomessage.lua")
			assert.truthy(infomessage:find("if self%.dismiss_callback then%s+self%.dismiss_callback%(%)"))
			assert.truthy(infomessage:find("function InfoMessage:onTapClose%(%)"))
		end)

		it("asks the menu for its menu button's action on each tap", function()
			local menu = source("ui/widget/menu.lua")
			assert.truthy(menu:find("left_icon_tap_callback = function%(%) self:onLeftButtonTap%(%) end"))
		end)

		it("sets the title the menu shows without redrawing it", function()
			assert.truthy(source("ui/widget/menu.lua"):find("self%.title_bar:setTitle%(new_title, true%)"))
			assert.truthy(source("ui/widget/titlebar.lua"):find("function TitleBar:setTitle%(title, no_refresh%)"))
		end)

		it("has a thick border for the box of a selected cover", function()
			assert.truthy(source("ui/size.lua"):find("thick = Screen:scaleBySize%("))
		end)

		it("draws the ticks and boxes with a font of the fallbacks", function()
			local font = source("ui/font.lua")
			assert.truthy(font:find("\"freefont/FreeSans%.ttf\""))
		end)
	end)

	describe("the input dialog of the download subfolders", function()
		local source = read(KOREADER .. "/frontend/ui/widget/inputdialog.lua")

		it("can change and read the text the user is typing", function()
			assert.truthy(source:find("function InputDialog:setInputText(", 1, true))
			assert.truthy(source:find("function InputDialog:getInputText(", 1, true))
			assert.truthy(source:find("function InputDialog:onShowKeyboard(", 1, true))
		end)

		it("shows a description above the field, and a hint inside it", function()
			assert.truthy(source:find("info_text = self.description", 1, true))
			assert.truthy(source:find("hint = self.input_hint", 1, true))
		end)
	end)

	describe("the book metadata KOReader keeps", function()
		local bookinfo = read(KOREADER .. "/frontend/apps/filemanager/filemanagerbookinfo.lua")
			:gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", "")

		it("lists every property the plugin saves from a catalog", function()
			local block = bookinfo:match("props%s*=%s*(%b{})")
			assert.is_string(block, "found no BookInfo.props")
			local props = {}
			for prop in block:gmatch("\"([%w_]+)\"") do
				props[prop] = true
			end
			for _, prop in ipairs({ "description", "series", "series_index", "language" }) do
				assert.is_true(props[prop], prop .. " is no longer a book property")
			end
		end)

		it("keeps a series index as a number", function()
			assert.truthy(bookinfo:find("input_type%s*=%s*prop_key%s*==%s*\"series_index\"%s*and%s*\"number\""))
			local document = read(KOREADER .. "/frontend/document/document.lua")
			assert.truthy(document:find("series_index%s*=%s*tonumber%(series_index%)"))
		end)
	end)

	describe("the book types KOReader registers", function()
		-- mimetype -> set of extensions, from every addProvider("ext", "mimetype", ...) of the document providers
		local function registrations()
			local by_mimetype, extensions = {}, {}
			local dir = KOREADER .. "/frontend/document"
			for name in lfs.dir(dir) do
				if name:match("%.lua$") then
					local source = read(dir .. "/" .. name)
					for extension, mimetype in source:gmatch("addProvider%(%s*\"([^\"]+)\"%s*,%s*\"([^\"]+)\"") do
						by_mimetype[mimetype] = by_mimetype[mimetype] or {}
						by_mimetype[mimetype][extension] = true
						extensions[extension] = true
					end
				end
			end
			return by_mimetype, extensions
		end

		it("leave the types the plugin maps itself unregistered, and open what they map to", function()
			local Constants = helper.load("models.constants")
			local by_mimetype, extensions = registrations()
			assert.is_true(extensions.epub and extensions.cbz and true, "found no providers to compare with")
			for mimetype, extension in pairs(Constants.MIME_EXTENSIONS) do
				assert.is_nil(by_mimetype[mimetype], mimetype .. " is registered now: its entry is not needed")
				if extension ~= "cb7" then
					assert.is_true(extensions[extension], extension .. " is not opened by KOReader")
				end
			end
		end)

		it("include every type the stand-in registry knows, under the extension it gives", function()
			local registry = require("support.documentregistry").new()
			local by_mimetype = registrations()
			for mimetype in pairs(registry.mimetypes) do
				assert.is_table(by_mimetype[mimetype], mimetype .. " is not registered by KOReader")
				local extension = registry:mimeToExt(mimetype)
				assert.is_true(by_mimetype[mimetype][extension], mimetype .. " is not registered as " .. extension)
			end
		end)
	end)

	-- services/feed_cache.lua, services/background_task.lua and ui/feed_copies.lua
	describe("the offline copies of catalog pages", function()
		local function source(relative)
			return (read(KOREADER .. "/" .. relative):gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", ""))
		end

		local function quote(text)
			return "'" .. text:gsub("'", "'\\''") .. "'"
		end

		-- Runs `script` in KOReader's own luajit, from `dir`, with KOReader's lfs as `lfs`.
		local function run(dir, script)
			local prelude = "local lfs = assert(package.loadlib(" .. string.format("%q", KOREADER .. "/libs/libkoreader-lfs.so")
				.. ", 'luaopen_lfs'))() "
			local handle = assert(io.popen("cd " .. quote(dir) .. " && " .. quote(KOREADER .. "/luajit") .. " -e "
				.. quote(prelude .. script) .. " 2>&1"))
			local output = handle:read("*a")
			handle:close()
			return output
		end

		it("checks pages in a forked process that it can poll, and stop", function()
			local util = source("ffi/util.lua")
			assert.truthy(util:find("function util.runInSubProcess(func, with_pipe, double_fork)", 1, true))
			-- The child runs the task under xpcall and always exits, without returning into KOReader
			assert.truthy(util:find("func%(pid, child_write_fd, child_read_fd%)%s+end, debug%.traceback%)"
				.. "%s+if not ok then%s+print%([^\n]*%)%s+end%s+C%._exit%(0%)"))
			assert.truthy(util:find("return pid, parent_read_fd, parent_write_fd", 1, true))
			assert.truthy(util:find("function util.isSubProcessDone(pid, wait)", 1, true))
			assert.truthy(util:find("C.waitpid(pid, status, wait and 0 or C.WNOHANG)", 1, true))
			local uimanager = source("frontend/ui/uimanager.lua")
			assert.truthy(uimanager:find("function UIManager:scheduleIn(seconds, action, ...)", 1, true))
			assert.truthy(uimanager:find("function UIManager:unschedule(action)", 1, true))
		end)

		it("hands a check's result back with the string.buffer of KOReader's luajit", function()
			local output = run(helper.tmpdir(), [[
				local buffer = require("string.buffer")
				local result = buffer.decode(buffer.encode({ ok = true, signature = "abc",
					state = { errors = {}, missing = { ["https://a.example/feed"] = true }, stale = false } }))
				io.write(tostring(result.ok), " ", result.signature, " ",
					tostring(result.state.missing["https://a.example/feed"]), " ", tostring(result.state.stale))
			]])
			assert.equals("true abc true false", output)
		end)

		it("marks a page the server confirmed as saved now, with lfs.touch", function()
			local output = run(helper.tmpdir(), [[
				local file = assert(io.open("page.feed", "w"))
				file:write("x")
				file:close()
				assert(lfs.touch("page.feed", 1000, 1000))
				local before = lfs.attributes("page.feed", "modification")
				assert(lfs.touch("page.feed"))
				io.write(before, " ", tostring(lfs.attributes("page.feed", "modification") > 1000))
			]])
			assert.equals("1000 true", output)
		end)

		it("keeps the copies under the data directory, made absolute where KOReader can", function()
			local datastorage = source("datastorage.lua")
			assert.truthy(datastorage:find("function DataStorage:getDataDir()", 1, true))
			assert.truthy(datastorage:find("function DataStorage:getFullDataDir()", 1, true))
		end)

		it("waits for Wi-Fi before asking the server about a page it has no copy of", function()
			local network = source("frontend/ui/network/manager.lua")
			assert.truthy(network:find("function NetworkMgr:isConnected()", 1, true))
			assert.truthy(network:find(
				"function NetworkMgr:runWhenConnected%(callback%)%s+if self:isConnected%(%) then%s+callback%(%)%s+else%s+"
				.. "self:beforeWifiAction%(callback%)"))
		end)

		-- A refreshed page replaces the one shown only while nothing covers the catalog.
		it("can tell which window is on top, skipping invisible ones", function()
			local uimanager = source("frontend/ui/uimanager.lua")
			assert.truthy(uimanager:find(
				"function UIManager:getTopmostVisibleWidget%(%)%s+for i = #self%._window_stack, 1, %-1 do%s+"
				.. "local widget = self%._window_stack%[i%]%.widget%s+if not widget%.invisible then%s+return widget"))
		end)
	end)
end)
