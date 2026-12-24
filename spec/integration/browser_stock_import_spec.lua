-- Importing the catalogs of KOReader's OPDS plugin in the browser: what a merge and a replace do to the list
-- of catalogs on screen and to the saved pages, and that the offer is made when the catalog opens.
--
-- ui.browser is loaded for real, with core.stock_import and the dialog on top of it; the file of KOReader's
-- plugin is a real file in a directory of the spec.
local datastorage = require("support.datastorage")
local helper = require("helper")
local permissive = require("support.permissive")
local ui_stub = require("support.ui")

describe("the browser importing the catalogs of KOReader's OPDS plugin", function()
	local OPDSBrowser, ui, remove_stand_ins, browser, purged, state

	local function cover_menu()
		local CoverMenu = {}
		function CoverMenu:extend(subclass)
			subclass = subclass or {}
			subclass.__index = subclass
			return setmetatable(subclass, { __index = self })
		end
		function CoverMenu:switchItemTable(title, items, itemnumber)
			self.item_table = items
			self.switched = { title = title, items = items, itemnumber = itemnumber }
		end
		function CoverMenu:init() self.key_events = {} end
		function CoverMenu:onCloseWidget() end
		function CoverMenu:updateItems() end
		return CoverMenu
	end

	local function rootTexts()
		local texts = {}
		for index, item in ipairs(browser.item_table) do
			texts[index] = item.text
		end
		return texts
	end

	local function writeStock(servers_lua)
		local handle = assert(io.open(require("core.stock_import").path(), "wb"))
		handle:write("return { [\"servers\"] = " .. servers_lua .. " }\n")
		handle:close()
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		purged = {}
		state = { settings = {}, dirty = 0 }
		function state:getSetting(key, default)
			if self.settings[key] == nil then
				return default
			end
			return self.settings[key]
		end
		function state:setSetting(key, value)
			self.settings[key] = value
		end
		function state:markDirty()
			self.dirty = self.dirty + 1
		end
		remove_stand_ins = permissive.install()
		local stubs = {
			datastorage = datastorage.new(helper.tmpdir()),
			["core.state_manager"] = {
				getInstance = function()
					return state
				end,
			},
			["ui.menus.cover_menu"] = cover_menu(),
			["ffi/sha2"] = require("support.sha256_stub"),
			["services.cover_loader"] = { stopPrefetch = function() end },
			["services.feed_cache"] = {
				purgeCatalog = function(url) purged[#purged + 1] = url end,
			},
		}
		for name, stub in pairs(ui.stubs) do
			stubs[name] = stub
		end
		OPDSBrowser = helper.load("ui.browser", stubs)
		require("core.feed_fetcher").hasCopy = function() return false end
		browser = setmetatable({
			paths = {},
			settings = {},
			servers = {
				{ title = "Library", url = "https://library.example/opds", username = "ann", password = "pw" },
				{ title = "Comics", url = "https://comics.example/opds", folder_template = "{Author}" },
			},
			pinned_feeds = {},
			item_table = {},
			downloads = {},
			page = 1,
			page_num = 1,
			perpage = 10,
		}, OPDSBrowser)
		browser.item_table = browser:genItemTableFromRoot()
	end)

	after_each(function()
		remove_stand_ins()
		helper.reset()
	end)

	it("adds the new catalogs to the list on screen, and keeps the others", function()
		writeStock([[{
			{ title = "Comics in KOReader", url = "https://comics.example/opds" },
			{ title = "Old", url = "http://old.example/opds", username = "bob", password = "pw" },
		}]])
		browser:showStockImport()

		ui:press(ui:last(), "Add 1 catalog")

		assert.same({ "Downloads", "Library", "Comics", "Old" }, rootTexts())
		assert.equals("bob", browser.servers[3].username)
		assert.equals("{Author}", browser.servers[2].folder_template)
		assert.equals("Added 1 catalog.", ui:last().text)
		assert.is_true(state.dirty > 0)
		assert.same({}, purged)
	end)

	it("makes the list that of KOReader's plugin, and forgets the saved pages of the catalogs that are no more", function()
		writeStock([[{
			{ title = "Old", url = "http://old.example/opds" },
			{ title = "Comics in KOReader", url = "https://comics.example/opds" },
		}]])
		browser:showStockImport()
		ui:press(ui:last(), "Replace the list…")

		ui:last().ok_callback()

		assert.same({ "Downloads", "Old", "Comics" }, rootTexts())
		assert.equals("{Author}", browser.servers[2].folder_template)
		assert.same({ "https://library.example/opds" }, purged)
		assert.is_true(state.dirty > 0)
	end)

	it("does not change the list inside a catalog, which is rebuilt when the root list is shown again", function()
		writeStock([[{ { title = "Old", url = "http://old.example/opds" } }]])
		browser.paths = { { url = "https://library.example/opds", title = "Library" } }
		browser.item_table = { { text = "Dune" } }
		browser:showStockImport()

		ui:press(ui:last(), "Add 1 catalog")

		assert.equals(3, #browser.servers)
		assert.same({ "Dune" }, { browser.item_table[1].text })
	end)

	it("offers the import when the catalog opens, once", function()
		writeStock([[{ { title = "Old", url = "http://old.example/opds" } }]])

		browser:offerStockImport()
		browser:offerStockImport()

		assert.equals(1, #ui.shown)
		assert.equals("ConfirmBox", ui:last().kind)
	end)
end)
