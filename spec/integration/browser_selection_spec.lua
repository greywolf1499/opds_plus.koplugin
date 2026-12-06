-- Selecting books in the browser: how taps, long-presses, Back and the title behave while books are selected.
--
-- ui.browser is loaded for real, with ui.batch_download, on top of a minimal cover menu; the KOReader modules
-- it requires are the support.ui stand-ins where a test looks at them, and permissive ones otherwise.
local helper = require("helper")
local permissive = require("support.permissive")
local ui_stub = require("support.ui")

describe("the browser while selecting books", function()
	local OPDSBrowser, BatchDownload, ui, remove_stand_ins, browser, shown_widgets

	local function book(title)
		return { title = title, acquisitions = { { href = "/" .. title .. ".epub", type = "application/epub+zip" } } }
	end

	local function feed(title)
		return { title = title, url = "/" .. title }
	end

	-- The class OPDSBrowser extends: it records what the browser hands it
	local function cover_menu()
		local CoverMenu = {}
		function CoverMenu:extend(subclass)
			subclass = subclass or {}
			subclass.__index = subclass
			return setmetatable(subclass, { __index = self })
		end
		function CoverMenu:switchItemTable(title, items, itemnumber)
			self.switched = { title = title, items = items, itemnumber = itemnumber }
		end
		function CoverMenu:onCloseWidget()
			self.closed = true
		end
		function CoverMenu:updateItems(select_number)
			self.updated = (self.updated or 0) + 1
			self.select_number = select_number
		end
		return CoverMenu
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		shown_widgets = {}
		function ui.UIManager:isWidgetShown(widget)
			return shown_widgets[widget] == true
		end
		remove_stand_ins = permissive.install()
		local stubs = { ["ui.menus.cover_menu"] = cover_menu() }
		for name, stub in pairs(ui.stubs) do
			stubs[name] = stub
		end
		OPDSBrowser = helper.load("ui.browser", stubs)
		BatchDownload = require("ui.batch_download")
		local titles = {}
		browser = setmetatable({
			catalog_title = "Fiction",
			paths = { { url = "https://example.com/opds", title = "Library" }, { url = "/fiction", title = "Fiction" } },
			item_table = { feed("Shelves"), book("A"), book("B") },
			titles = titles,
			title_bar = {
				setTitle = function(_, title)
					titles[#titles + 1] = title
				end,
			},
			page = 1,
			perpage = 10,
		}, OPDSBrowser)
		browser.menu_tap = function() end
		browser.onLeftButtonTap = browser.menu_tap
	end)

	after_each(function()
		remove_stand_ins()
		helper.reset()
	end)

	it("starts selecting on a long-press on a book of a catalog, with that book selected", function()
		local A = browser.item_table[2]

		assert.is_true(browser:onMenuHold(A))

		assert.equal(1, browser.selection.count)
		assert.is_true(browser:selectionMark(A))
		assert.is_false(browser:selectionMark(browser.item_table[3]))
		assert.is_nil(browser:selectionMark(browser.item_table[1]))
		assert.equal("1 book selected", browser.titles[#browser.titles])
		assert.equal(1, browser.updated)
	end)

	it("does not start selecting on a long-press on a feed", function()
		assert.is_true(browser:onMenuHold(browser.item_table[1]))

		assert.is_nil(browser.selection)
		assert.same({}, ui.shown)
	end)

	it("selects and unselects books on taps and long-presses, without opening anything", function()
		local A, B = browser.item_table[2], browser.item_table[3]
		browser:startSelection()
		assert.equal("Tap books to select them", browser.titles[#browser.titles])

		assert.is_true(browser:onMenuSelect(A))
		assert.is_true(browser:onMenuHold(B))
		assert.equal(2, browser.selection.count)

		browser:onMenuSelect(A)
		browser:onMenuSelect(browser.item_table[1])
		assert.equal(1, browser.selection.count)
		assert.is_true(browser:selectionMark(B))
		assert.same({}, ui.shown)
		assert.equal(2, #browser.paths)
	end)

	it("ends the selection on Back and on the return arrow, staying in the catalog", function()
		browser:onMenuHold(browser.item_table[2])
		assert.is_true(browser:onBack())
		assert.is_nil(browser.selection)
		assert.equal(browser.menu_tap, browser.onLeftButtonTap)
		assert.equal("Fiction", browser.titles[#browser.titles])

		browser:onMenuHold(browser.item_table[2])
		assert.is_true(browser:onReturn())
		assert.is_nil(browser.selection)
		assert.equal(2, #browser.paths)
	end)

	it("ends the selection when the browser closes or opens another catalog", function()
		browser:startSelection()
		local titles = #browser.titles
		browser:onCloseWidget()
		assert.is_nil(browser.selection)
		assert.equal(browser.menu_tap, browser.onLeftButtonTap)
		assert.equal(titles, #browser.titles)
		assert.is_true(browser.closed)

		local loading
		browser.loadCatalog = function(_, url)
			loading = { url = url, selecting = browser.selection ~= nil, tap = browser.onLeftButtonTap }
		end
		browser:startSelection()
		browser:updateCatalog("/fiction?page=2", true)
		assert.same({ url = "/fiction?page=2", selecting = false, tap = browser.menu_tap }, loading)
	end)

	it("says how many books are selected in the title, also when more books of the catalog load", function()
		browser:onMenuHold(browser.item_table[2])
		browser:switchItemTable("Fiction", browser.item_table, 3)
		assert.same({ title = "1 book selected", items = browser.item_table, itemnumber = 3 }, browser.switched)

		browser:switchItemTable(nil, browser.item_table)
		assert.is_nil(browser.switched.title)

		BatchDownload.finish(browser)
		browser:switchItemTable("Fiction", browser.item_table)
		assert.equal("Fiction", browser.switched.title)
	end)

	it("offers all the books loaded, saying when the catalog has more", function()
		local asked = {}
		BatchDownload.confirm = function(_, items, opts)
			asked[#asked + 1] = { items = items, opts = opts }
		end

		browser:downloadAll()
		browser.item_table.hrefs = { next = "/fiction?page=2" }
		browser:downloadAll()

		assert.equal(browser.item_table, asked[1].items)
		assert.same({ partial = false }, asked[1].opts)
		assert.same({ partial = true }, asked[2].opts)
	end)

	it("redraws the page once for books downloaded while it is shown", function()
		browser:refreshDownloaded()
		browser:refreshDownloaded()
		ui:run_scheduled()
		assert.is_nil(browser.updated)

		shown_widgets[browser] = true
		browser:refreshDownloaded()
		browser:refreshDownloaded()
		ui:run_scheduled()
		assert.equal(1, browser.updated)
		assert.equal(1, browser.select_number)
	end)
end)
