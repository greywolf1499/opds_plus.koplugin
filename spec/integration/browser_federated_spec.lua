-- Search all catalogs in the browser: asking for the terms, searching each included catalog with its own
-- credentials, listing one entry per catalog, opening a catalog's results and going back.
--
-- ui.browser and ui.search_all are loaded for real, with services.federated_search, except its start: the
-- search of the catalogs is a fake that records what it was asked and lets the test give the results. The
-- catalog loader and the network manager are fakes too.
local helper = require("helper")
local permissive = require("support.permissive")
local ui_stub = require("support.ui")

describe("the browser searching all catalogs", function()
	local URL = "https://library.example/opds"
	local OTHER = "https://comics.example/opds"
	local SEARCH_ALL = "\u{f002} Search all catalogs…"
	local OPDSBrowser, ui, remove_stand_ins, browser, loads, wifi_asked, searches, StateManager, connected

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
		-- Like KOReader's Menu, a new start forgets the way down
		function CoverMenu:init()
			self.key_events = {}
			self.paths = {}
		end
		function CoverMenu:onCloseWidget() end
		function CoverMenu:updateItems() end
		return CoverMenu
	end

	local function book(title)
		return { title = title, text = title, acquisitions = { { href = "/" .. title .. ".epub", type = "application/epub+zip" } } }
	end

	local function texts()
		local list = {}
		for i, item in ipairs(browser.item_table) do
			list[i] = { item.text, item.mandatory }
		end
		return list
	end

	local function search(query)
		browser:searchAllCatalogs()
		local dialog = ui:last()
		dialog.typed = query
		ui:press(dialog, "Search")
		table.remove(wifi_asked, 1)()
		return searches[#searches]
	end

	-- Search, and have the catalogs answer with `results` (in catalog order; servers are added)
	local function searchWith(query, results)
		local run = search(query)
		for index, result in ipairs(results) do
			local target = run.targets[index]
			result.server, result.server_idx, result.title = target.server, target.server_idx, target.title
		end
		run.callback(require("services.federated_search").sort(results), false)
		return run
	end

	local function libraryResults(extra)
		local result = {
			status = "results",
			url = URL .. "/search?q=dune",
			items = { book("Dune"), book("Dune Messiah") },
			count = 2,
			more = false,
			trimmed = false,
		}
		for name, value in pairs(extra or {}) do result[name] = value end
		return result
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		loads, wifi_asked, searches, connected = {}, {}, {}, true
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
				canRevalidate = function() return false end,
			},
			["services.feed_cache"] = { purgeCatalog = function() end },
		}
		for name, stub in pairs(ui.stubs) do
			stubs[name] = stub
		end
		OPDSBrowser = helper.load("ui.browser", stubs)
		require("core.feed_fetcher").hasCopy = function() return false end
		require("services.federated_search").start = function(targets, query, callback)
			local run = { targets = targets, query = query, callback = callback }
			searches[#searches + 1] = run
			return { cancel = function() run.cancelled = true end }
		end
		StateManager = require("core.state_manager")
		browser = setmetatable({
			settings = {},
			servers = {
				{ title = "Library", url = URL, username = "ann", password = "secret" },
				{ title = "Comics", url = OTHER },
				{ title = "Left out", url = "https://left.example/opds", federated_search = false },
			},
			downloads = {},
			page = 1,
			page_num = 1,
			perpage = 10,
		}, OPDSBrowser)
		browser:init()
	end)

	after_each(function()
		remove_stand_ins()
		helper.reset()
	end)

	describe("asking for the terms", function()
		it("says how many catalogs it searches, and searches those with the terms typed", function()
			browser:searchAllCatalogs()
			local dialog = ui:last()

			assert.equals("InputDialog", dialog.kind)
			assert.equals("Search all catalogs", dialog.title)
			assert.equals("Searches 2 catalogs.", dialog.description)
			assert.is_true(dialog.keyboard_shown)

			dialog.typed = "  dune  "
			ui:press(dialog, "Search")

			assert.same({ dialog }, ui.closed)
			assert.equals(1, #wifi_asked)
			wifi_asked[1]()
			assert.equals(1, #searches)
			assert.equals("dune", searches[1].query)
			assert.same({ "Library", "Comics" }, { searches[1].targets[1].title, searches[1].targets[2].title })
		end)

		it("does not search for nothing", function()
			browser:searchAllCatalogs()
			local dialog = ui:last()
			dialog.typed = "   "
			ui:press(dialog, "Search")

			assert.same({}, ui.closed)
			assert.same({}, wifi_asked)
		end)

		it("says when there is no catalog to search", function()
			for _, server in ipairs(browser.servers) do server.federated_search = false end

			browser:searchAllCatalogs()

			assert.equals("InfoMessage", ui:last().kind)
			assert.equals(
				"No catalogs to search. Add a catalog, or include one in Settings → Catalogs → Search all catalogs.",
				ui:last().text)
		end)

		it("offers it first in the menu of the catalog list", function()
			browser:showOPDSMenu()
			ui:press(ui:last(), SEARCH_ALL)

			assert.equals("Search all catalogs", ui:last().title)
		end)
	end)

	describe("searching", function()
		it("reads each catalog with its own credentials, and none of its saved pages for the terms", function()
			local run = search("dune")
			local library, comics = run.targets[1].context, run.targets[2].context

			assert.equals("ann", library.username)
			assert.equals("secret", library.password)
			assert.equals("https://library.example:443", library.basic_auth_origin)
			assert.is_nil(comics.username)
			assert.equals("https://comics.example:443", comics.basic_auth_origin)
			assert.is_nil(library.sync)
			-- Pages of the catalog (to find its search) may come from its saved copies; the search does not
			assert.equals(OTHER, comics.feed_cache.catalog)
		end)

		it("goes back to the catalog list when the reader leaves before it ends", function()
			local run = search("dune")

			browser:cancelCatalogLoad()
			run.callback({ libraryResults({ server = browser.servers[1] }) }, false)

			assert.is_true(run.cancelled)
			assert.same({}, browser.paths)
			assert.equals("Downloads", browser.item_table[1].text)
		end)

		it("shows nothing when the reader cancels it", function()
			local run = search("dune")

			run.callback({ libraryResults({ server = browser.servers[1] }) }, true)

			assert.same({}, browser.paths)
			assert.equals("Downloads", browser.item_table[1].text)
		end)

		it("keeps the search found for a catalog with it, to be saved", function()
			local run = search("dune")
			StateManager.getInstance():markClean()

			browser:cancelCatalogLoad()
			run.callback({ libraryResults({ server = browser.servers[1], discovered = URL .. "/search?q=%s" }) }, false)

			assert.equals(URL .. "/search?q=%s", browser.servers[1].search_template)
			assert.is_number(browser.servers[1].search_checked)
			assert.is_true(StateManager.getInstance():isDirty())
		end)
	end)

	describe("the list of results", function()
		before_each(function()
			searchWith("dune", {
				libraryResults(),
				{ status = "results", url = OTHER .. "/search?q=dune", items = { book("Dune 1") }, count = 60,
					more = true, trimmed = true },
			})
		end)

		it("has an entry for each catalog with how many books it found", function()
			assert.equals("Search: dune", browser.switched.title)
			assert.same({ { "Library", "2" }, { "Comics", "50+" } }, texts())
			assert.same({ { url = "opdsplus:federated", title = "Search: dune", search = true, federated = true } },
				browser.paths)
			assert.is_false(browser:canPinFeed())
		end)

		it("opens the books a catalog found from memory, as that catalog's", function()
			browser:onMenuSelect(browser.item_table[1])

			assert.same({}, loads)
			assert.equals("Library: search results", browser.switched.title)
			assert.same({ "Dune", "Dune Messiah" }, { browser.item_table[1].text, browser.item_table[2].text })
			assert.equals("ann", browser.root_catalog_username)
			assert.equals(URL, browser.root_catalog_url)
			assert.same({ url = URL .. "/search?q=dune", title = "Library: search results", search = true },
				browser.paths[2])
		end)

		it("loads the next page of a catalog's results with its credentials, and does not save it", function()
			browser._federated.results[1].items.hrefs = { next = URL .. "/search?q=dune&page=2" }

			browser:onMenuSelect(browser.item_table[1])

			assert.equals(1, #loads)
			assert.equals(URL .. "/search?q=dune&page=2", loads[1].url)
			assert.equals("ann", loads[1].context.username)
			assert.is_nil(loads[1].context.feed_cache)
		end)

		it("loads the results of a catalog that found more than the list keeps", function()
			browser:onMenuSelect(browser.item_table[2])

			assert.equals(1, #loads)
			assert.equals(OTHER .. "/search?q=dune", loads[1].url)
			assert.equals("https://comics.example:443", loads[1].context.basic_auth_origin)
			assert.is_nil(loads[1].context.feed_cache)
			loads[1].callback({ items = { book("Dune 1"), book("Dune 2") } })
			assert.equals("Comics: search results", browser.switched.title)
			assert.equals(OTHER, browser.root_catalog_url)
			assert.same({ url = OTHER .. "/search?q=dune", title = "Comics: search results", search = true },
				browser.paths[2])
		end)

		it("goes back to the list at the catalog opened, then to the catalog list", function()
			browser:onMenuSelect(browser.item_table[2])
			loads[1].callback({ items = { book("Dune 1") } })

			browser:onReturn()

			assert.equals(1, #loads)
			assert.equals("Search: dune", browser.switched.title)
			assert.equals(2, browser.switched.itemnumber)
			assert.same({ { "Library", "2" }, { "Comics", "50+" } }, texts())
			assert.equals(1, #browser.paths)

			browser:onReturn()

			assert.same({}, browser.paths)
			assert.equals("Downloads", browser.item_table[1].text)
		end)

		it("going back to the list drops a page still waiting for Wi-Fi", function()
			browser:onMenuSelect(browser.item_table[1])
			connected = false
			browser:updateCatalog(URL .. "/series", false)
			assert.equals(1, #wifi_asked)

			browser:onReturn()
			connected = true
			table.remove(wifi_asked, 1)()

			assert.same({}, loads)
			assert.same({}, wifi_asked)
			assert.equals("Search: dune", browser.catalog_title)
			assert.equals(1, #browser.paths)
		end)

		it("searches again with the same terms from its menu", function()
			browser.onLeftButtonTap()
			ui:press(ui:last(), SEARCH_ALL)

			assert.equals("Search all catalogs", ui:last().title)
			assert.equals("dune", ui:last().input)
		end)
	end)

	describe("a catalog without books found", function()
		local function tapOnly(result)
			searchWith("dune", { result })
			browser:onMenuSelect(browser.item_table[1])
		end

		it("says it found nothing", function()
			tapOnly({ status = "empty", url = URL .. "/search?q=dune", items = {}, count = 0 })

			assert.equals("Library", texts()[1][1])
			assert.equals("Library found nothing for “dune”.", ui:last().text)
			assert.same({}, loads)
			assert.equals(1, #browser.paths)
		end)

		it("says it has no search", function()
			tapOnly({ status = "no_search" })

			assert.equals("no search", texts()[1][2])
			assert.equals("Library has no search.", ui:last().text)
		end)

		it("gives the reason a search failed", function()
			tapOnly({ status = "auth", message = "Authentication required for catalog." })

			assert.equals("sign-in failed", texts()[1][2])
			assert.equals("Authentication required for catalog.", ui:last().text)
		end)

		it("says a search failed when there is no reason", function()
			tapOnly({ status = "error" })

			assert.equals("failed", texts()[1][2])
			assert.equals("The search failed.", ui:last().text)
		end)
	end)
end)
