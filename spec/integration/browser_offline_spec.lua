-- Saved copies of catalog pages in the browser: browsing without Wi-Fi, showing a saved copy at once and
-- checking it with the server in the background, and forgetting the copies of a catalog that changed.
--
-- ui.browser is loaded for real, with ui.feed_copies and core.navigation_handler; the catalog loader, the
-- network manager and the saved copies on disk are fakes that record what the browser asks of them.
local helper = require("helper")
local permissive = require("support.permissive")
local ui_stub = require("support.ui")

describe("the browser with saved copies of catalog pages", function()
	local URL = "https://library.example/opds"
	local OPDSBrowser, ui, remove_stand_ins, browser
	local connected, copies, can_check, loads, checks, wifi_asked, purged, top_widget

	local function book(title)
		return { title = title, acquisitions = { { href = "/" .. title .. ".epub", type = "application/epub+zip" } } }
	end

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
		function CoverMenu:onCloseWidget() end
		function CoverMenu:updateItems() end
		return CoverMenu
	end

	local function deliver(load, packet)
		load.callback(packet)
	end

	local function page(...)
		return { items = { ... } }
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		connected, copies, can_check = true, {}, true
		loads, checks, wifi_asked, purged = {}, {}, {}, {}
		remove_stand_ins = permissive.install()
		local stubs = {
			["ui.menus.cover_menu"] = cover_menu(),
			["ffi/sha2"] = require("support.sha256_stub"),
			["services.cover_loader"] = { stopPrefetch = function() end },
			["ui/network/manager"] = {
				isConnected = function() return connected end,
				runWhenConnected = function(_, callback) wifi_asked[#wifi_asked + 1] = callback end,
			},
			["services.catalog_loader"] = {
				start = function(url, context, callback)
					local load = { url = url, context = context, callback = callback }
					loads[#loads + 1] = load
					return { cancel = function() load.cancelled = true end }
				end,
				revalidate = function(url, context, callback)
					local check = { url = url, context = context, callback = callback }
					checks[#checks + 1] = check
					return { cancel = function() check.cancelled = true end }
				end,
				canRevalidate = function() return can_check end,
			},
			["services.feed_cache"] = {
				purgeCatalog = function(url) purged[#purged + 1] = url end,
			},
		}
		for name, stub in pairs(ui.stubs) do
			stubs[name] = stub
		end
		function ui.UIManager:getTopmostVisibleWidget()
			return top_widget
		end
		OPDSBrowser = helper.load("ui.browser", stubs)
		local FeedFetcher = require("core.feed_fetcher")
		FeedFetcher.hasCopy = function(url) return copies[url] == true end
		browser = setmetatable({
			paths = {},
			settings = {},
			servers = { { title = "Library", url = URL } },
			item_table = {},
			downloads = {},
			page = 1,
			page_num = 1,
			perpage = 10,
		}, OPDSBrowser)
		top_widget = browser
	end)

	after_each(function()
		remove_stand_ins()
		helper.reset()
	end)

	local function openLibrary(item)
		browser:openCatalog(item or { text = "Library", url = URL })
	end

	describe("without Wi-Fi", function()
		before_each(function() connected = false end)

		it("opens a catalog from its saved copy and says so in the title", function()
			copies[URL] = true

			openLibrary()

			assert.equals(1, #loads)
			assert.is_true(loads[1].context.cache_only)
			assert.equals(URL, loads[1].context.feed_cache.catalog)
			deliver(loads[1], page(book("A")))
			assert.equals("Library (Offline)", browser.switched.title)
			assert.same({ { url = URL, title = "Library" } }, browser.paths)
			assert.same({}, wifi_asked)
			assert.same({}, checks)
		end)

		it("asks for Wi-Fi to open a catalog that has no saved copy, then loads it from the server", function()
			openLibrary()

			assert.same({}, loads)
			assert.equals(1, #wifi_asked)
			connected = true
			wifi_asked[1]()
			assert.equals(1, #loads)
			assert.is_nil(loads[1].context.cache_only)
			deliver(loads[1], page(book("A")))
			assert.equals("Library", browser.switched.title)
		end)

		it("does not load a catalog asked for Wi-Fi once the reader went elsewhere", function()
			openLibrary()
			browser:cancelCatalogLoad()

			connected = true
			wifi_asked[1]()

			assert.same({}, loads)
		end)

		it("asks for Wi-Fi when the saved copy has gone in the meantime", function()
			copies[URL] = true
			openLibrary()

			deliver(loads[1], { items = {}, missing_copy = true })

			assert.equals(1, #loads)
			assert.equals(1, #wifi_asked)
			assert.same({}, browser.paths)
		end)

		it("does not save the pages of a catalog with credentials, unless it opted in", function()
			connected = true
			openLibrary({ text = "Private", url = URL, username = "ann", password = "secret" })
			assert.is_nil(loads[1].context.feed_cache)

			openLibrary({ text = "Private", url = URL, username = "ann", password = "secret", cache_offline = true })
			assert.equals(URL, loads[2].context.feed_cache.catalog)
		end)

		describe("next pages", function()
			local done

			before_each(function()
				copies[URL] = true
				openLibrary()
				deliver(loads[1], page(book("A")))
				done = {}
			end)

			local function append(interactive)
				browser:appendCatalog(URL .. "?page=2", function(appended, cancelled)
					done[#done + 1] = { appended = appended, cancelled = cancelled }
				end, interactive)
			end

			it("come from their saved copies", function()
				copies[URL .. "?page=2"] = true

				append()
				assert.is_true(loads[2].context.cache_only)
				deliver(loads[2], page(book("B")))

				assert.same({ { appended = true } }, done)
				assert.equals(2, #browser.item_table)
				assert.equals("Library (Offline)", browser.switched.title)
			end)

			it("without a saved copy are left out, asking for Wi-Fi only when the reader turned the page", function()
				append()
				assert.same({ { appended = false, cancelled = true } }, done)
				assert.same({}, wifi_asked)

				append(true)
				assert.equals(1, #wifi_asked)
				connected = true
				wifi_asked[1]()
				assert.is_nil(loads[2].context.cache_only)
				deliver(loads[2], page(book("B")))
				assert.same({ appended = true }, done[2])
			end)
		end)
	end)

	describe("with Wi-Fi", function()
		it("loads a catalog that has no saved copy from the server", function()
			openLibrary()

			assert.is_nil(loads[1].context.cache_only)
			assert.equals(URL, loads[1].context.feed_cache.catalog)
			assert.same({}, wifi_asked)
		end)

		it("says when the server did not answer and a saved copy is shown instead", function()
			openLibrary()

			deliver(loads[1], { items = { book("A") }, copy = { stale = true, saved_at = 1 } })

			assert.equals("Library (Offline)", browser.switched.title)
			assert.same({ { url = URL, title = "Library" } }, browser.paths)
		end)

		local function savedPage(packet)
			copies[URL] = true
			openLibrary()
			assert.is_true(loads[1].context.cache_only)
			deliver(loads[1], packet or page(book("A")))
		end

		it("shows the saved copy at once and checks it with the server in the background", function()
			savedPage()

			assert.equals("Library", browser.switched.title)
			assert.equals(1, #checks)
			assert.equals(URL, checks[1].url)
			assert.is_nil(checks[1].context.cache_only)
			checks[1].callback({ ok = true, signature = require("utils.catalog_utils").itemsSignature(browser.item_table) })
			assert.equals(1, #loads)
		end)

		it("shows the page again, once, when the server's page changed", function()
			savedPage()

			checks[1].callback({ ok = true, signature = "changed" })
			assert.equals(2, #loads)
			assert.equals(URL, loads[2].url)
			assert.is_true(loads[2].context.cache_only)
			deliver(loads[2], page(book("A"), book("New")))

			assert.equals(2, #browser.item_table)
			assert.equals("Library", browser.switched.title)
			assert.same({ { url = URL, title = "Library" } }, browser.paths)
			assert.equals(1, #checks)
		end)

		local in_the_way = {
			{ "the reader turned the page", function() browser.page = 2 end },
			{ "a dialog is open", function() top_widget = {} end },
			{ "books are being selected", function() browser:startSelection() end },
			{ "another catalog is loading", function() browser:appendCatalog(URL .. "?page=2", nil) end },
		}
		for _, case in ipairs(in_the_way) do
			it("does not show the page again when " .. case[1], function()
				savedPage()
				case[2]()
				local loaded = #loads

				checks[1].callback({ ok = true, signature = "changed" })

				assert.equals(loaded, #loads)
			end)
		end

		it("does not show the page again when the check failed or the reader went elsewhere", function()
			savedPage()
			checks[1].callback({ ok = false })
			checks[1].callback(nil)
			assert.equals(1, #loads)

			browser.item_table = {}
			checks[1].callback({ ok = true, signature = "changed" })
			assert.equals(1, #loads)
		end)

		it("loads from the server when the saved copy has gone in the meantime", function()
			savedPage({ items = {}, missing_copy = true })

			assert.equals(2, #loads)
			assert.is_nil(loads[2].context.cache_only)
			assert.same({}, checks)
		end)

		it("loads from the server when the saved copy shows nothing, which the server may have now", function()
			savedPage(page())

			assert.equals(2, #loads)
			assert.is_nil(loads[2].context.cache_only)
			assert.same({}, checks)
			deliver(loads[2], page(book("A")))
			assert.equals(1, #browser.item_table)
		end)

		it("loads a next page from the server when its saved copy shows nothing", function()
			savedPage()
			copies[URL .. "?page=2"] = true
			local done = {}

			browser:appendCatalog(URL .. "?page=2", function(appended) done[#done + 1] = appended end)
			assert.is_true(loads[2].context.cache_only)
			deliver(loads[2], page())

			assert.equals(3, #loads)
			assert.is_nil(loads[3].context.cache_only)
			deliver(loads[3], page(book("B")))
			assert.same({ true }, done)
			assert.equals(2, #browser.item_table)
		end)

		it("checks pages one after another", function()
			savedPage()
			copies[URL .. "?page=2"] = true
			browser:appendCatalog(URL .. "?page=2")
			deliver(loads[2], page(book("B")))

			assert.equals(1, #checks)
			checks[1].callback({ ok = true, signature = require("utils.catalog_utils").itemsSignature({ book("A") }) })
			assert.equals(2, #checks)
			assert.equals(URL .. "?page=2", checks[2].url)
		end)

		it("stops checking when the browser closes", function()
			savedPage()

			browser:onCloseWidget()

			assert.is_true(checks[1].cancelled)
		end)

		local server_first = {
			{ "the reader wants the server's page first", function() browser.settings.feed_cache_saved_first = false end },
			{ "pages cannot be checked in the background", function() can_check = false end },
			{ "saving copies is off", function() browser.settings.feed_cache_enabled = false end },
		}
		for _, case in ipairs(server_first) do
			it("loads from the server when " .. case[1], function()
				copies[URL] = true
				case[2]()

				openLibrary()

				assert.is_nil(loads[1].context.cache_only)
			end)
		end

		it("never saves or shows saved copies of search results", function()
			copies[URL .. "/search?q=dune"] = true
			browser.root_catalog_url = URL

			browser:updateCatalog(URL .. "/search?q=dune", false, { title = "Search results", search = true })

			assert.is_nil(loads[1].context.cache_only)
			assert.is_nil(loads[1].context.feed_cache)
			deliver(loads[1], page(book("A")))
			assert.is_true(browser.paths[1].search)
			browser:appendCatalog(URL .. "/search?q=dune&page=2")
			assert.is_nil(loads[2].context.feed_cache)
		end)

		it("does not save the next page of search results it fetches to fill the screen", function()
			browser.root_catalog_url = URL

			browser:updateCatalog(URL .. "/search?q=dune", false, { title = "Search results", search = true })
			local first = page(book("A"))
			first.items.hrefs = { next = URL .. "/search?q=dune&page=2" }
			deliver(loads[1], first)

			assert.equals(2, #loads)
			assert.equals(URL .. "/search?q=dune&page=2", loads[2].url)
			assert.is_nil(loads[2].context.feed_cache)
		end)
	end)

	describe("forgetting saved copies", function()
		local item

		before_each(function()
			browser.item_table = browser:genItemTableFromRoot()
			item = browser.item_table[2]
			item.idx = 2
		end)

		it("forgets the copies of a deleted catalog", function()
			browser:deleteCatalog(item)

			assert.same({ URL }, purged)
		end)

		it("keeps the copies of a catalog when only its name or folders changed", function()
			browser:editCatalogFromInput({ "My library", URL, "", "", false, false, nil, false, nil, nil }, item)

			assert.same({}, purged)
		end)

		local changes = {
			{ "address", { "Library", URL .. "/v2", "", "", false, false, nil, false, nil, nil } },
			{ "credentials", { "Library", URL, "ann", "secret", false, false, nil, false, nil, true } },
			{ "headers", { "Library", URL, "", "", false, false, { { name = "X-Key", value = "k" } }, false, nil, true } },
			{ "choice to keep copies", { "Library", URL, "", "", false, false, nil, false, nil, false } },
		}
		for _, case in ipairs(changes) do
			it("forgets the copies of a catalog whose " .. case[1] .. " changed", function()
				browser:editCatalogFromInput(case[2], item)

				assert.same({ URL }, purged)
			end)
		end
	end)
end)
