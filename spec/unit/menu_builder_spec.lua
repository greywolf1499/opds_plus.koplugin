local helper = require("helper")
local permissive = require("support.permissive")
local ui_stub = require("support.ui")

-- The menu button of a catalog offers to download its books, all at once or the ones the user selects.
describe("the catalog menus", function()
	local MenuBuilder, ui, remove_stand_ins, browser, called

	local DOWNLOAD_ALL = "\u{2B07} Download all books…"
	local SELECT = "\u{2611} Select books…"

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
		MenuBuilder = helper.load("ui.dialogs.menu_builder", ui.stubs)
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
		end)
	end
end)
