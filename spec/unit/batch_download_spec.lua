local helper = require("helper")
local ui_stub = require("support.ui")

-- The dialogs that ask how to download many books, and selecting books by tapping them. DownloadManager is a
-- fake here: it hands out the plans a test gives it and records what the dialogs ask of it.
describe("BatchDownload", function()
	local BatchDownload, ui, plans, downloaded, queued, browser, titles, refreshes, next_plan

	local function book(title)
		return { title = title, acquisitions = { { href = "/" .. title .. ".epub", type = "application/epub+zip" } } }
	end

	local function feed(title)
		return { title = title, url = "/" .. title }
	end

	-- A plan as DownloadManager.planBatch returns it, with `count` entries
	local function plan(count, fields)
		local result = {
			entries = {},
			books = count,
			downloaded = 0,
			skipped = 0,
			unavailable = 0,
			filetypes = { { filetype = "epub", books = count } },
			filetype = "epub",
		}
		for index = 1, count do
			result.entries[index] = { title = "Book " .. index, filetype = "epub" }
		end
		for key, value in pairs(fields or {}) do
			result[key] = value
		end
		return result
	end

	local function copy(options)
		local result = {}
		for key, value in pairs(options or {}) do
			result[key] = value
		end
		return result
	end

	-- The texts of a dialog's buttons, row by row
	local function rows(dialog)
		local result = {}
		for _, row in ipairs(dialog.buttons) do
			local texts = {}
			for _, button in ipairs(row) do
				texts[#texts + 1] = button.text
			end
			result[#result + 1] = texts
		end
		return result
	end

	local function button(dialog, text)
		for _, row in ipairs(dialog.buttons) do
			for _, candidate in ipairs(row) do
				if candidate.text == text then
					return candidate
				end
			end
		end
		error("no button labelled " .. text, 2)
	end

	local function original_tap() end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		plans, downloaded, queued, titles, refreshes = {}, {}, {}, {}, 0
		next_plan = function()
			return plan(2)
		end
		local stubs = {
			["ui/network/manager"] = {
				runWhenConnected = function(_, work)
					work()
				end,
			},
			["core.download_manager"] = {
				getCurrentDownloadDir = function()
					return "/books"
				end,
				planBatch = function(_, items, opts)
					plans[#plans + 1] = { items = items, opts = copy(opts) }
					return next_plan(items, opts)
				end,
				downloadBatch = function(_, entries)
					downloaded[#downloaded + 1] = entries
				end,
				queueBatch = function(_, entries)
					queued[#queued + 1] = entries
				end,
			},
		}
		for name, stub in pairs(ui.stubs) do
			stubs[name] = stub
		end
		BatchDownload = helper.load("ui.batch_download", stubs)
		browser = {
			catalog_title = "Fiction",
			item_table = { feed("Shelves"), book("A"), book("B"), feed("More"), book("C") },
			onLeftButtonTap = original_tap,
			title_bar = {
				setTitle = function(_, title, no_refresh)
					titles[#titles + 1] = { title, no_refresh }
				end,
				left_button = { image = { dimen = "menu button" } },
			},
			refreshPage = function()
				refreshes = refreshes + 1
			end,
		}
	end)

	after_each(function()
		helper.reset()
	end)

	describe("asking how to download", function()
		it("plans afresh, then shows where the books go and what to do with them", function()
			BatchDownload.confirm(browser, browser.item_table)

			assert.equal(1, #plans)
			assert.equal(browser.item_table, plans[1].items)
			assert.same({ fresh = true }, plans[1].opts)
			local dialog = ui:last()
			assert.equal("ButtonDialog", dialog.kind)
			assert.equal("Download 2 books to:\n/books", dialog.title)
			assert.same({ { "Cancel", "Add to Downloads", "Download" } }, rows(dialog))
			assert.is_true(button(dialog, "Download").enabled)
			assert.is_true(button(dialog, "Add to Downloads").enabled)
		end)

		it("says which books are left out, which cannot be opened, and that more may follow", function()
			next_plan = function()
				return plan(1, { books = 4, downloaded = 2, skipped = 2, unavailable = 1 })
			end
			BatchDownload.confirm(browser, browser.item_table, { partial = true })

			assert.equal("Download 1 book to:\n/books\n\n"
				.. "2 books on the device are left out.\n\n"
				.. "1 book has no format KOReader can open.\n\n"
				.. "Only the books loaded so far are included.", ui:last().title)
		end)

		it("offers each format, three to a row, with the chosen one ticked, and re-plans in the one tapped", function()
			next_plan = function(_, opts)
				return plan(4, {
					filetypes = {
						{ filetype = "epub", books = 4 }, { filetype = "pdf", books = 2 }, { filetype = "fb2", books = 1 },
						{ filetype = "cbz", books = 1 },
					},
					filetype = opts.filetype or "epub",
				})
			end
			BatchDownload.confirm(browser, browser.item_table)
			local first = ui:last()
			assert.same({
				{ "✓ EPUB (4)", "PDF (2)", "FB2 (1)" },
				{ "CBZ (1)" },
				{ "Cancel", "Add to Downloads", "Download" },
			}, rows(first))

			ui:press(first, "PDF (2)")

			assert.same({ first }, ui.closed)
			assert.equal(2, #plans)
			assert.same({ filetype = "pdf" }, plans[2].opts)
			assert.equal(browser.item_table, plans[2].items)
			assert.same({ "EPUB (4)", "✓ PDF (2)", "FB2 (1)" }, rows(ui:last())[1])
		end)

		it("leaves out the format buttons when the books come in one format", function()
			BatchDownload.confirm(browser, browser.item_table)

			assert.same({ { "Cancel", "Add to Downloads", "Download" } }, rows(ui:last()))
		end)

		it("offers to download the books on the device again, and takes the offer back", function()
			next_plan = function(_, opts)
				if opts.include_downloaded then
					return plan(3, { downloaded = 2 })
				end
				return plan(1, { books = 3, downloaded = 2, skipped = 2 })
			end
			BatchDownload.confirm(browser, browser.item_table)
			assert.same({ "☐ Include the 2 books on the device" }, rows(ui:last())[1])

			ui:press(ui:last(), "☐ Include the 2 books on the device")
			assert.same({ include_downloaded = true }, plans[2].opts)
			assert.equal("Download 3 books to:\n/books", ui:last().title)
			assert.same({ "☑ Include the 2 books on the device" }, rows(ui:last())[1])

			ui:press(ui:last(), "☑ Include the 2 books on the device")
			assert.same({ include_downloaded = false }, plans[3].opts)
			assert.same({ "☐ Include the 2 books on the device" }, rows(ui:last())[1])
		end)

		it("keeps the format chosen when the books on the device are included", function()
			next_plan = function(_, opts)
				return plan(2, {
					downloaded = 1,
					filetypes = { { filetype = "epub", books = 2 }, { filetype = "pdf", books = 2 } },
					filetype = opts.filetype or "epub",
				})
			end
			BatchDownload.confirm(browser, browser.item_table)
			ui:press(ui:last(), "PDF (2)")
			ui:press(ui:last(), "☐ Include the book on the device")

			assert.same({ filetype = "pdf", include_downloaded = true }, plans[3].opts)
		end)

		it("downloads the planned books once the device is online", function()
			local started = 0
			BatchDownload.confirm(browser, browser.item_table, {
				on_start = function()
					started = started + 1
				end,
			})
			local dialog = ui:last()
			ui:press(dialog, "Download")

			assert.same({ dialog }, ui.closed)
			assert.equal(1, started)
			assert.equal(1, #downloaded)
			assert.equal(2, #downloaded[1])
			assert.equal("Book 1", downloaded[1][1].title)
			assert.same({}, queued)
		end)

		it("adds the planned books to Downloads instead", function()
			local started = 0
			BatchDownload.confirm(browser, browser.item_table, {
				on_start = function()
					started = started + 1
				end,
			})
			ui:press(ui:last(), "Add to Downloads")

			assert.equal(1, started)
			assert.equal(1, #queued)
			assert.equal(2, #queued[1])
			assert.same({}, downloaded)
		end)

		it("does nothing when cancelled", function()
			local started = 0
			BatchDownload.confirm(browser, browser.item_table, {
				on_start = function()
					started = started + 1
				end,
			})
			local dialog = ui:last()
			ui:press(dialog, "Cancel")

			assert.same({ dialog }, ui.closed)
			assert.equal(0, started)
			assert.same({}, downloaded)
			assert.same({}, queued)
		end)

		it("says so when there are no books", function()
			next_plan = function()
				return plan(0, { filetypes = {}, filetype = nil })
			end
			BatchDownload.confirm(browser, { feed("Shelves") })

			assert.same({ "There are no books here to download." }, ui:texts())
		end)

		it("says so when no book has a format KOReader can open", function()
			next_plan = function()
				return plan(0, { books = 3, unavailable = 3, filetypes = {}, filetype = nil })
			end
			BatchDownload.confirm(browser, browser.item_table)
			assert.same({ "None of the 3 books has a format KOReader can open." }, ui:texts())

			next_plan = function()
				return plan(0, { books = 1, unavailable = 1, filetypes = {}, filetype = nil })
			end
			BatchDownload.confirm(browser, { book("A") })
			assert.equal("The book has no format KOReader can open.", ui:texts()[2])
		end)

		it("lets nothing start when all the books are on the device, until they are included", function()
			next_plan = function(_, opts)
				if opts.include_downloaded then
					return plan(2, { downloaded = 2 })
				end
				return plan(0, { books = 2, downloaded = 2, skipped = 2 })
			end
			BatchDownload.confirm(browser, browser.item_table)
			local dialog = ui:last()

			assert.equal("2 books are on the device already.", dialog.title)
			assert.is_false(button(dialog, "Download").enabled)
			assert.is_false(button(dialog, "Add to Downloads").enabled)

			ui:press(dialog, "☐ Include the 2 books on the device")
			assert.is_true(button(ui:last(), "Download").enabled)
		end)
	end)

	describe("selecting books", function()
		local A, B, C

		before_each(function()
			A, B, C = browser.item_table[2], browser.item_table[3], browser.item_table[5]
		end)

		it("starts with the book long-pressed selected, and the menu button showing what to do", function()
			BatchDownload.start(browser, B)

			assert.is_table(browser.selection)
			assert.equal(1, browser.selection.count)
			assert.is_true(BatchDownload.mark(browser, B))
			assert.is_false(BatchDownload.mark(browser, A))
			assert.not_equal(original_tap, browser.onLeftButtonTap)
			assert.same({ "1 book selected", true }, titles[#titles])
			assert.equal(1, refreshes)

			browser.onLeftButtonTap()
			assert.equal("ButtonDialog", ui:last().kind)
			assert.equal("menu button", ui:last().anchor())
		end)

		it("starts with nothing selected without a book", function()
			BatchDownload.start(browser)

			assert.equal(0, browser.selection.count)
			assert.same({ "Tap books to select them", true }, titles[#titles])

			BatchDownload.start(browser, browser.item_table[1])
			assert.equal(0, browser.selection.count)
		end)

		it("selects a book tapped and unselects it on the next tap, but never a feed", function()
			BatchDownload.start(browser)
			BatchDownload.toggle(browser, A)
			BatchDownload.toggle(browser, C)
			assert.same({ "2 books selected", true }, titles[#titles])

			BatchDownload.toggle(browser, A)
			BatchDownload.toggle(browser, browser.item_table[1])

			assert.equal(1, browser.selection.count)
			assert.is_false(BatchDownload.mark(browser, A))
			assert.is_true(BatchDownload.mark(browser, C))
			assert.same({ "1 book selected", true }, titles[#titles])
		end)

		it("does not count a book twice when a long-press starts on a book selected already", function()
			BatchDownload.start(browser, A)
			BatchDownload.start(browser, A)

			assert.equal(1, browser.selection.count)
			assert.is_true(BatchDownload.mark(browser, A))
		end)

		it("marks nothing while nothing is being selected, and never a feed", function()
			assert.is_nil(BatchDownload.mark(browser, A))
			BatchDownload.toggle(browser, A)
			assert.is_nil(browser.selection)

			BatchDownload.start(browser)
			assert.is_nil(BatchDownload.mark(browser, browser.item_table[1]))
		end)

		it("ends with the menu button and the title given back", function()
			BatchDownload.start(browser, A)
			BatchDownload.finish(browser)

			assert.is_nil(browser.selection)
			assert.equal(original_tap, browser.onLeftButtonTap)
			assert.same({ "Fiction", true }, titles[#titles])
			assert.is_nil(BatchDownload.mark(browser, A))

			local count = #titles
			BatchDownload.finish(browser)
			assert.equal(count, #titles)
		end)

		it("lists the books selected in the order of the feed", function()
			BatchDownload.start(browser, C)
			BatchDownload.toggle(browser, A)

			assert.same({ A, C }, BatchDownload.selected(browser))
		end)

		describe("menu", function()
			local function menu()
				browser.onLeftButtonTap()
				return ui:last()
			end

			it("downloads the books selected, in the order of the feed, and ends the selection", function()
				BatchDownload.start(browser, C)
				BatchDownload.toggle(browser, A)
				local dialog = menu()
				assert.same({
					{ "Download selected (2)…" }, { "Select all" }, { "Select none" }, {}, { "Exit selection" },
				}, rows(dialog))

				ui:press(dialog, "Download selected (2)…")
				assert.same({ dialog }, ui.closed)
				assert.same({ A, C }, plans[1].items)
				assert.is_table(browser.selection)

				ui:press(ui:last(), "Download")
				assert.is_nil(browser.selection)
				assert.equal(original_tap, browser.onLeftButtonTap)
				assert.equal(1, #downloaded)
			end)

			it("keeps the selection when the download is cancelled", function()
				BatchDownload.start(browser, A)
				ui:press(menu(), "Download selected (1)…")
				ui:press(ui:last(), "Cancel")

				assert.equal(1, browser.selection.count)
			end)

			it("cannot download while nothing is selected", function()
				BatchDownload.start(browser)

				assert.is_false(button(menu(), "Download selected (0)…").enabled)
			end)

			it("selects every book of the page, and then none", function()
				BatchDownload.start(browser)
				ui:press(menu(), "Select all")

				assert.equal(3, browser.selection.count)
				assert.same({ A, B, C }, BatchDownload.selected(browser))
				assert.same({ "3 books selected", true }, titles[#titles])

				ui:press(menu(), "Select none")
				assert.equal(0, browser.selection.count)
				assert.same({}, BatchDownload.selected(browser))
				assert.same({ "Tap books to select them", true }, titles[#titles])
			end)

			it("ends the selection", function()
				BatchDownload.start(browser, A)
				ui:press(menu(), "Exit selection")

				assert.is_nil(browser.selection)
				assert.equal(original_tap, browser.onLeftButtonTap)
			end)
		end)
	end)
end)
