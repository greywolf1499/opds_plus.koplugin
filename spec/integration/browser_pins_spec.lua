-- Pinned feeds in the browser: pinning a feed found inside a catalog, opening it from the root list with
-- the credentials of its catalog, and renaming, moving and unpinning it.
--
-- ui.browser is loaded for real, with core.catalog_manager, core.pin_manager and ui.feed_copies; the
-- catalog loader and the network manager are fakes that record what the browser asks of them.
local helper = require("helper")
local permissive = require("support.permissive")
local ui_stub = require("support.ui")

describe("the browser with pinned feeds", function()
	local URL = "https://library.example/opds"
	local OTHER = "https://comics.example/opds"
	local PIN = "\u{F08D} "
	local OPDSBrowser, ui, remove_stand_ins, browser, loads, wifi_asked, purged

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
		for i, item in ipairs(browser.item_table) do
			texts[i] = item.text
		end
		return texts
	end

	local function shown(kind)
		for index = #ui.shown, 1, -1 do
			if ui.shown[index].kind == kind then
				return ui.shown[index]
			end
		end
	end

	local function button(dialog, text)
		for _, row in ipairs(dialog.buttons) do
			for _, candidate in ipairs(row) do
				if candidate.text == text then
					return candidate
				end
			end
		end
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		loads, wifi_asked, purged = {}, {}, {}
		remove_stand_ins = permissive.install()
		local stubs = {
			["ui.menus.cover_menu"] = cover_menu(),
			["ffi/sha2"] = require("support.sha256_stub"),
			["services.cover_loader"] = { stopPrefetch = function() end },
			["ui/network/manager"] = {
				isConnected = function() return true end,
				runWhenConnected = function(_, callback) wifi_asked[#wifi_asked + 1] = callback end,
			},
			["services.catalog_loader"] = {
				start = function(url, context, callback)
					local load = { url = url, context = context, callback = callback }
					loads[#loads + 1] = load
					return { cancel = function() load.cancelled = true end }
				end,
				canRevalidate = function() return false end,
			},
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
				{ title = "Library", url = URL, username = "ann", password = "secret" },
				{ title = "Comics", url = OTHER },
			},
			pinned_feeds = {
				{ title = "New books", url = URL .. "/new", catalog = URL, catalog_title = "Library" },
				{ title = "Manga", url = OTHER .. "/manga", catalog = OTHER, catalog_title = "Comics" },
			},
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

	it("lists the pinned feeds between Downloads and the catalogs, with the name of their catalog", function()
		assert.same({ "Downloads", PIN .. "New books", PIN .. "Manga", "Library", "Comics" }, rootTexts())
		assert.equals("Library", browser.item_table[2].mandatory)
	end)

	it("starts without pinned feeds", function()
		browser.pinned_feeds = nil
		browser.item_table = browser:genItemTableFromRoot()

		assert.same({ "Downloads", "Library", "Comics" }, rootTexts())
		assert.same({}, browser:pins())
	end)

	describe("opening a pin", function()
		it("loads its feed with the credentials of its catalog, under that catalog", function()
			browser:onMenuSelect(browser.item_table[2])

			assert.equals(1, #loads)
			assert.equals(URL .. "/new", loads[1].url)
			assert.equals("ann", loads[1].context.username)
			assert.equals("secret", loads[1].context.password)
			assert.equals("https://library.example:443", loads[1].context.basic_auth_origin)
			loads[1].callback({ items = { { text = "Dune", url = URL .. "/dune" } } })
			assert.equals("New books", browser.switched.title)
			assert.same({ { url = URL .. "/new", title = "New books" } }, browser.paths)
			assert.equals(URL, browser.root_catalog_url)
			assert.equals("Library", browser.root_catalog_title)
			assert.equals("ann", browser.root_catalog_username)
		end)

		it("keeps saved copies of a pin of a public catalog with that catalog's copies", function()
			browser:onMenuSelect(browser.item_table[3])

			assert.equals(OTHER, loads[1].context.feed_cache.catalog)
			assert.is_nil(loads[1].context.username)
		end)

		it("sends the credentials of its catalog only to that catalog's server", function()
			browser.pinned_feeds[1].url = "https://cdn.example/new"
			browser.item_table = browser:genItemTableFromRoot()

			browser:onMenuSelect(browser.item_table[2])

			assert.equals("https://library.example:443", loads[1].context.basic_auth_origin)
		end)

		it("follows its catalog when that catalog moves in the list", function()
			table.insert(browser.servers, 1, { title = "Other", url = "https://other.example/opds" })
			browser.item_table = browser:genItemTableFromRoot()

			browser:onMenuSelect(browser.item_table[2])

			assert.equals("ann", loads[1].context.username)
		end)

		it("offers to unpin a pin whose catalog was removed", function()
			table.remove(browser.servers, 1)
			browser.item_table = browser:genItemTableFromRoot()
			assert.equals("Catalog removed", browser.item_table[2].mandatory)

			browser:onMenuSelect(browser.item_table[2])

			assert.same({}, loads)
			local confirm = shown("ConfirmBox")
			assert.equals("The catalog of this pinned feed was removed. Unpin it?", confirm.text)
			confirm.ok_callback()
			assert.equals(1, #browser.pinned_feeds)
			assert.same({ "Downloads", PIN .. "Manga", "Comics" }, rootTexts())
		end)
	end)

	it("opens Downloads from the root list, whatever is pinned", function()
		browser.downloads = { { file = "/books/a.epub", catalog = "Library" } }
		local opened = 0
		browser.showDownloadList = function() opened = opened + 1 end
		browser.item_table = browser:genItemTableFromRoot()

		browser:onMenuSelect(browser.item_table[1])

		assert.equals(1, opened)
		assert.same({}, loads)
	end)

	it("opens a catalog of the root list below the pins", function()
		browser:onMenuSelect(browser.item_table[4])

		assert.equals(URL, loads[1].url)
		assert.equals("ann", loads[1].context.username)
	end)

	describe("long-pressing a pin", function()
		local dialog

		before_each(function()
			browser:onMenuHold(browser.item_table[2])
			dialog = shown("ButtonDialog")
		end)

		it("offers to rename, unpin and move it", function()
			assert.equals("New books", dialog.title)
			assert.is_false(button(dialog, "Move up").enabled)
			assert.is_not_false(button(dialog, "Move down").enabled)
		end)

		it("renames it", function()
			ui:press(dialog, "Rename")
			local input = shown("InputDialog")
			assert.equals("New books", input.input)
			input.typed = "Latest"
			ui:press(input, "Rename")

			assert.equals("Latest", browser.pinned_feeds[1].title)
			assert.equals(PIN .. "Latest", browser.item_table[2].text)
			assert.equals(-1, browser.switched.itemnumber)
		end)

		it("unpins it once confirmed", function()
			ui:press(dialog, "Unpin")
			shown("ConfirmBox").ok_callback()

			assert.same({ "Downloads", PIN .. "Manga", "Library", "Comics" }, rootTexts())
		end)

		it("moves it down, keeping it in focus", function()
			ui:press(dialog, "Move down")

			assert.same({ "Downloads", PIN .. "Manga", PIN .. "New books", "Library", "Comics" }, rootTexts())
			assert.equals(3, browser.switched.itemnumber)
		end)
	end)

	it("does nothing on a long-press of Downloads", function()
		browser:onMenuHold(browser.item_table[1])

		assert.same({}, ui.shown)
	end)

	it("syncs the catalog that was long-pressed, below the pins", function()
		local synced = {}
		browser.checkSyncDownload = function(_, server_idx) synced[#synced + 1] = server_idx end

		browser:onMenuHold(browser.item_table[5])
		ui:press(shown("ButtonDialog"), "Sync")
		wifi_asked[1]()

		assert.same({ 2 }, synced)
	end)

	describe("pinning a feed", function()
		before_each(function()
			browser:onMenuSelect(browser.item_table[4])
			loads[1].callback({ items = { { text = "Science fiction", url = URL .. "/sf" } } })
		end)

		it("pins a feed of the catalog that is long-pressed, under the name typed", function()
			browser:onMenuHold(browser.item_table[1])
			local input = shown("InputDialog")
			assert.equals("Science fiction", input.input)
			input.typed = "SF"
			ui:press(input, "Pin")

			local pin = browser.pinned_feeds[3]
			assert.equals("SF", pin.title)
			assert.equals(URL .. "/sf", pin.url)
			assert.equals(URL, pin.catalog)
			assert.equals("Library", pin.catalog_title)
			assert.equals("Pinned to the catalog list.", shown("InfoMessage").text)
		end)

		it("says when the feed is already pinned", function()
			browser:pinFeed(URL .. "/new", "Newest")
			ui:press(shown("InputDialog"), "Pin")

			assert.equals(2, #browser.pinned_feeds)
			assert.equals("Already pinned as “New books”.", shown("InfoMessage").text)
		end)

		it("can pin the feed shown, but not search results", function()
			assert.is_true(browser:canPinFeed())
			browser.paths[#browser.paths].search = true
			assert.is_false(browser:canPinFeed())
		end)

		it("does not pin a sign-in entry", function()
			browser:onMenuHold({ text = "Authentication information", url = URL .. "/auth", authentication = {} })

			assert.is_nil(shown("InputDialog"))
		end)

		it("leaves the root list to be rebuilt with the pin when the reader goes back to it", function()
			browser:pinFeed(URL .. "/sf", "SF")
			ui:press(shown("InputDialog"), "Pin")
			browser:onReturn()

			assert.same({ "Downloads", PIN .. "New books", PIN .. "Manga", PIN .. "SF", "Library", "Comics" },
				rootTexts())
		end)
	end)

	describe("editing catalogs", function()
		local FIELDS = { "Home library", URL .. "/v2", "ann", "secret", false, false, nil, false, nil, nil }

		it("keeps the pins of a catalog whose address or name changed", function()
			browser:editCatalogFromInput(FIELDS, browser.item_table[4])

			assert.equals(URL .. "/v2", browser.pinned_feeds[1].catalog)
			assert.equals("Home library", browser.pinned_feeds[1].catalog_title)
			assert.same({ "Downloads", PIN .. "New books", PIN .. "Manga", "Home library", "Comics" }, rootTexts())
			assert.equals("Home library", browser.item_table[2].mandatory)
		end)

		it("adds a catalog at the end of the root list", function()
			browser:editCatalogFromInput({ "Third", "https://third.example/opds" })

			assert.equals("Third", browser.item_table[6].text)
			assert.equals(6, browser.switched.itemnumber)
		end)

		it("adds a catalog found inside another without changing the page shown", function()
			browser:onMenuSelect(browser.item_table[4])
			local page = { { text = "Science fiction", url = URL .. "/sf" } }
			loads[1].callback({ items = page })

			browser:editCatalogFromInput({ "SF", URL .. "/sf" }, nil, true)

			assert.equals(page, browser.item_table)
			assert.equals(1, #browser.item_table)
			assert.equals("SF", browser.servers[3].title)
		end)

		it("marks the pins of a deleted catalog as broken", function()
			browser:deleteCatalog(browser.item_table[4])

			assert.same({ URL }, purged)
			assert.same({ "Downloads", PIN .. "New books", PIN .. "Manga", "Comics" }, rootTexts())
			assert.equals("Catalog removed", browser.item_table[2].mandatory)
		end)
	end)
end)
