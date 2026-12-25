local helper = require("helper")
local permissive = require("support.permissive")
local ui_stub = require("support.ui")

-- The menu button of a catalog offers to download its books, all at once or the ones the user selects.
describe("the catalog menus", function()
	local MenuBuilder, ui, remove_stand_ins, browser, called, stock

	local DOWNLOAD_ALL = "\u{2B07} Download all books…"
	local SELECT = "\u{2611} Select books…"
	local PIN = "\u{F08D} Pin to catalog list"

	local function texts(dialog)
		local result = {}
		for _, row in ipairs(dialog.buttons) do
			result[#result + 1] = row[1] and row[1].text or ""
		end
		return result
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		remove_stand_ins = permissive.install()
		stock = { available = function() return false end }
		local stubs = { ["core.stock_import"] = stock }
		for name, stub in pairs(ui.stubs) do stubs[name] = stub end
		MenuBuilder = helper.load("ui.dialogs.menu_builder", stubs)
		called = {}
		browser = {
			item_table = {
				{ text = "Shelf", url = "/shelf" },
				{ text = "Dune", acquisitions = { { href = "/dune.epub", type = "application/epub+zip" } } },
			},
			downloadAll = function()
				called[#called + 1] = "download all"
			end,
			startSelection = function()
				called[#called + 1] = "select"
			end,
		}
	end)

	after_each(function()
		remove_stand_ins()
		helper.reset()
	end)

	for _, build in ipairs({ "buildCatalogMenu", "buildFacetMenu" }) do
		describe(build, function()
			it("offers to download all the books, or to select some", function()
				local dialog = MenuBuilder[build](browser, "/fiction", false)
				local rows = texts(dialog)
				assert.same({ DOWNLOAD_ALL, SELECT, "" }, { rows[1], rows[2], rows[3] })

				ui:press(dialog, DOWNLOAD_ALL)
				ui:press(dialog, SELECT)

				assert.same({ "download all", "select" }, called)
				assert.same({ dialog, dialog }, ui.closed)
			end)

			it("offers neither in a catalog without books", function()
				browser.item_table = { { text = "Shelf", url = "/shelf" } }
				local rows = texts(MenuBuilder[build](browser, "/fiction", false))

				assert.not_equal(DOWNLOAD_ALL, rows[1])
				for _, text in ipairs(rows) do
					assert.not_equal(SELECT, text)
				end
			end)

			it("offers to pin the feed it shows to the catalog list", function()
				browser.catalog_title = "Fiction"
				browser.canPinFeed = function() return true end
				browser.pinFeed = function(_, url, title)
					called[#called + 1] = "pin " .. url .. " as " .. title
				end
				local dialog = MenuBuilder[build](browser, "/fiction", false)

				ui:press(dialog, PIN)

				assert.same({ "pin /fiction as Fiction" }, called)
				assert.same({ dialog }, ui.closed)
			end)

			it("does not offer to pin a feed that cannot be pinned, like search results", function()
				browser.canPinFeed = function() return false end

				for _, text in ipairs(texts(MenuBuilder[build](browser, "/fiction", false))) do
					assert.not_equal(PIN, text)
				end
			end)
		end)
	end

	describe("buildOPDSMenu", function()
		local SEARCH_ALL = "\u{f002} Search all catalogs…"

		it("offers to search all catalogs first", function()
			browser.searchAllCatalogs = function() called[#called + 1] = "search all" end
			local dialog = MenuBuilder.buildOPDSMenu(browser)

			assert.same({ SEARCH_ALL, "", "Add catalog" }, { texts(dialog)[1], texts(dialog)[2], texts(dialog)[3] })
			ui:press(dialog, SEARCH_ALL)

			assert.same({ "search all" }, called)
			assert.same({ dialog }, ui.closed)
		end)

		describe("the import of the catalogs of KOReader's OPDS plugin", function()
			local IMPORT = "Import from KOReader's OPDS…"

			it("is not offered without a file of that plugin", function()
				for _, text in ipairs(texts(MenuBuilder.buildOPDSMenu(browser))) do
					assert.not_equal(IMPORT, text)
				end
			end)

			it("is offered below Add catalog when there is one, with the sync menu intact", function()
				stock.available = function() return true end
				browser.showStockImport = function() called[#called + 1] = "import" end
				local dialog = MenuBuilder.buildOPDSMenu(browser)
				local rows = texts(dialog)

				assert.same({ "Add catalog", IMPORT, "", "Sync all catalogs" }, { rows[3], rows[4], rows[5], rows[6] })
				assert.equals("Set file types to sync", rows[#rows])
				ui:press(dialog, IMPORT)

				assert.same({ "import" }, called)
				assert.same({ dialog }, ui.closed)
			end)
		end)
	end)

	describe("the catalog dialog", function()
		local KEEP = "Keep offline copies"
		local saved, typed

		before_each(function()
			saved, typed = {}, {}
			helper.reset()
			local stubs = {}
			for name, stub in pairs(ui.stubs) do stubs[name] = stub end
			stubs["ui/widget/multiinputdialog"] = {
				new = function(_, dialog)
					dialog.widgets = {}
					function dialog:addWidget(widget) self.widgets[#self.widgets + 1] = widget end
					function dialog:getFields() return typed end
					function dialog:onCloseKeyboard() end
					return dialog
				end,
			}
			stubs["ui/widget/checkbutton"] = {
				new = function(_, button)
					function button:onTapCheckButton()
						self.checked = not self.checked
						if self.callback then self.callback() end
					end
					return button
				end,
			}
			MenuBuilder = helper.load("ui.dialogs.menu_builder", stubs)
			browser.editCatalogFromInput = function(_, fields, item)
				saved[#saved + 1] = { fields = fields, item = item }
			end
		end)

		local function checkbox(dialog, text)
			for _, widget in ipairs(dialog.widgets) do
				if widget.text == text then return widget end
			end
		end

		local function save(dialog)
			for _, row in ipairs(dialog.buttons) do
				for _, button in ipairs(row) do
					if button.text == "Save" then return button.callback() end
				end
			end
		end

		local function edit(item, fields)
			typed = fields
			return MenuBuilder.buildCatalogEditDialog(browser, item)
		end

		it("offers to sync linked feeds, ticked unless the catalog has it turned off", function()
			local LINKED = "Sync linked feeds"
			assert.is_true(checkbox(edit(nil, {}), LINKED).checked)
			assert.is_true(checkbox(edit({ url = "https://a.example" }, {}), LINKED).checked)
			assert.is_false(checkbox(edit({ url = "https://a.example", sync_linked_feeds = false }, {}), LINKED).checked)

			local dialog = edit(nil, { "A", "https://a.example", "", "" })
			save(dialog)
			assert.is_true(saved[1].fields[11])
			checkbox(dialog, LINKED):onTapCheckButton()
			save(dialog)
			assert.is_false(saved[2].fields[11])
		end)

		it("offers to keep offline copies, ticked for a catalog without credentials", function()
			assert.is_true(checkbox(edit(nil, {}), KEEP).checked)
			assert.is_true(checkbox(edit({ url = "https://a.example", cache_offline = true, username = "ann" }, {}), KEEP).checked)
			assert.is_false(checkbox(edit({ url = "https://a.example", username = "ann" }, {}), KEEP).checked)
			assert.is_false(checkbox(edit({ url = "https://a.example", cache_offline = false }, {}), KEEP).checked)
		end)

		it("keeps the catalog's choice when the box was not touched", function()
			for _, choice in ipairs({ true, false }) do
				save(edit({ url = "https://a.example", cache_offline = choice }, { "A", "https://a.example", "", "" }))
				assert.equals(choice, saved[#saved].fields[10])
			end
			save(edit(nil, { "A", "https://a.example", "ann", "secret" }))
			assert.is_nil(saved[#saved].fields[10])
		end)

		it("stores a choice only when it differs from what the catalog gets by default", function()
			local dialog = edit({ url = "https://a.example", cache_offline = true }, { "A", "https://a.example", "", "" })
			local box = checkbox(dialog, KEEP)
			box:onTapCheckButton()
			box:onTapCheckButton()
			save(dialog)
			assert.is_nil(saved[1].fields[10])

			dialog = edit(nil, { "A", "https://a.example", "", "" })
			checkbox(dialog, KEEP):onTapCheckButton()
			save(dialog)
			assert.is_false(saved[2].fields[10])

			dialog = edit({ url = "https://a.example" }, { "A", "https://a.example", "ann", "secret" })
			box = checkbox(dialog, KEEP)
			box:onTapCheckButton()
			box:onTapCheckButton()
			save(dialog)
			assert.is_true(saved[3].fields[10])
		end)
	end)

	it("marks searches as search results, which are never saved", function()
		local updated
		browser.updateCatalog = function(_, search_url, paths_updated, options)
			updated = { url = search_url, paths_updated = paths_updated, options = options }
		end
		local dialog = MenuBuilder.buildSearchDialog(browser, "https://a.example/search?q=%s")
		dialog.getInputText = function() return "dune" end

		ui:press(dialog, "Search")

		assert.equals("Search results", browser.catalog_title)
		assert.is_falsy(updated.paths_updated)
		assert.same({ search = true }, updated.options)
	end)
end)
