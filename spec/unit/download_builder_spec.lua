local helper = require("helper")
local ui_stub = require("support.ui")

describe("DownloadDialogBuilder", function()
	local Builder, ui, calls, queued, routed

	local HOST = "https://library.example.org"
	local OTHER = "https://other.example.org/opds"

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		calls, queued, routed = {}, {}, {}
		local stubs = {
			["ui/network/manager"] = {
				runWhenConnected = function(_, callback)
					callback()
				end,
			},
			["ui/widget/textboxwidget"] = { PTF_HEADER = "", PTF_BOLD_START = "", PTF_BOLD_END = "" },
			["services.kavita"] = {},
			["core.download_manager"] = {
				checkDownloadFile = function(browser, local_path, remote_url, username, password, callback, options)
					calls[#calls + 1] = {
						browser = browser, file = local_path, url = remote_url, username = username,
						password = password, callback = callback, options = options,
					}
				end,
				getFiletype = function()
					return "epub"
				end,
				getLocalDownloadPath = function(_, filename, filetype, _, book)
					routed[#routed + 1] = book
					return "/books/" .. filename .. "." .. filetype
				end,
				getCurrentDownloadDir = function()
					return "/books"
				end,
				getDownloadFolder = function(_, book, filetype)
					return "/books/" .. book.text .. "/" .. tostring(filetype)
				end,
				addToDownloadQueue = function(_, item)
					queued[#queued + 1] = item
				end,
				bookId = function(_, item)
					return item.id and "ledger id of " .. item.id
				end,
			},
		}
		for name, stand_in in pairs(ui.stubs) do
			stubs[name] = stand_in
		end
		Builder = helper.load("ui.dialogs.download_builder", stubs)
	end)

	after_each(helper.reset)

	describe("an entry of the Downloads list", function()
		-- The Downloads list while catalog OTHER is open: its parent browser is not the catalog the book came from
		local function open(dl_item)
			local manager = {
				downloads = { dl_item },
				root_catalog_url = OTHER,
				file_downloaded_callback = function() end,
				updateDownloadListItemTable = function() end,
				_manager = {},
			}
			local list = { _manager = manager, item_table = { { text = "Dune.epub" } } }
			assert.is_true(Builder.buildDownloadListItemDialog(list, { idx = 1, text = "Dune.epub" }))
			return ui:last()
		end

		it("downloads with the catalog the book was queued from, not the one open now", function()
			local viewer = open({
				file = "/books/Dune.epub", url = HOST .. "/dune.epub", username = "ann", password = "secret",
				info = "A desert planet.", catalog = "Library", basic_auth_origin = HOST .. ":443",
			})

			ui:press(viewer, "Download")

			assert.equals(1, #calls)
			assert.equals(HOST .. ":443", calls[1].options.basic_auth_origin)
			assert.equals("ann", calls[1].username)
			assert.equals("A desert planet.", calls[1].options.description)
		end)

		it("makes the book's subfolders under the folder it was queued for", function()
			local viewer = open({
				file = "/old/Frank Herbert/Dune.epub", url = HOST .. "/dune.epub", catalog = "Library",
				basic_auth_origin = HOST .. ":443", base_dir = "/old",
			})

			ui:press(viewer, "Download")

			assert.equals("/old", calls[1].options.base_dir)
		end)

		it("sends no credentials for an entry queued before origins were saved", function()
			local viewer = open({
				file = "/books/Dune.epub", url = HOST .. "/dune.epub", username = "ann", password = "secret",
				catalog = "Library",
			})

			ui:press(viewer, "Download")

			assert.is_false(calls[1].options.basic_auth_origin)
		end)

		it("saves the series and language the book was queued with", function()
			local metadata = { series = "Dune Chronicles", series_index = "1" }
			local viewer = open({
				file = "/books/Dune.epub", url = HOST .. "/dune.epub", catalog = "Library",
				basic_auth_origin = HOST .. ":443", metadata = metadata,
			})

			ui:press(viewer, "Download")

			assert.same(metadata, calls[1].options.metadata)
		end)

		it("records the book under the id it was queued with", function()
			local viewer = open({
				file = "/books/Dune.epub", url = HOST .. "/dune.epub", catalog = "Library",
				basic_auth_origin = HOST .. ":443", library_id = "ledger id of urn:uuid:dune",
			})

			ui:press(viewer, "Download")

			assert.equals("ledger id of urn:uuid:dune", calls[1].options.library_id)
		end)
	end)

	describe("the download dialog of a book", function()
		local item = {
			text = "Dune", content = "A desert planet.", series = "Dune Chronicles", series_index = "1",
			language = "en", id = "urn:uuid:dune",
			acquisitions = { { href = HOST .. "/dune.epub", type = "application/epub+zip" } },
		}
		local browser = {
			root_catalog_url = HOST .. "/opds", root_catalog_title = "Library",
			root_catalog_username = "ann", root_catalog_password = "secret",
		}

		local function format_button(dialog)
			for _, row in ipairs(dialog.buttons) do
				for _, button in ipairs(row) do
					if button.text and button.text:find("EPUB", 1, true) then
						return button
					end
				end
			end
		end

		it("downloads a format with the description, series and language of the book", function()
			browser.download_dialog = Builder.buildDownloadDialog(browser, item, "Dune", function() return "" end)

			format_button(browser.download_dialog).callback()

			assert.equals("A desert planet.", calls[1].options.description)
			assert.same({ series = "Dune Chronicles", series_index = "1", language = "en" }, calls[1].options.metadata)
			assert.equals("ledger id of urn:uuid:dune", calls[1].options.library_id)
			assert.same({ item }, routed)
		end)

		it("queues a format with them, on a long press", function()
			browser.download_dialog = Builder.buildDownloadDialog(browser, item, "Dune", function() return "" end)

			format_button(browser.download_dialog).hold_callback()

			assert.equals("A desert planet.", queued[1].info)
			assert.same({ series = "Dune Chronicles", series_index = "1", language = "en" }, queued[1].metadata)
			assert.equals("ledger id of urn:uuid:dune", queued[1].library_id)
			assert.same({ item }, routed)
		end)

		it("shows the folder the book goes to, under the download folder", function()
			local folders = {}
			Builder.buildDownloadDialog(browser, item, "Dune", function(folder)
				folders[#folders + 1] = folder
				return ""
			end)

			assert.same({ "/books/Dune/epub" }, folders)
		end)
	end)
end)
