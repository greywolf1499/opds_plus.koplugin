local helper = require("helper")
local ui_stub = require("support.ui")

-- The book dialog's rows of buttons. Its widgets are stand-ins that keep their options, and the ButtonTable
-- stand-in keeps the rows it was given, which is what these tests look at.
describe("BookInfoDialog", function()
	local BookInfoDialog, ui, tables, found, opened

	local function widget(kind)
		local class = { kind = kind }
		function class:new(options)
			local instance = options or {}
			instance.kind = kind
			instance.getSize = function()
				return { w = 100, h = 100 }
			end
			if kind == "ButtonTable" then
				tables[#tables + 1] = instance
			end
			return instance
		end
		return class
	end

	before_each(function()
		helper.reset()
		-- The real label helper, so the dialog is tested with the logic it uses
		local RealCatalogUtils = require("utils.catalog_utils")
		ui = ui_stub.new()
		tables, found, opened = {}, {}, {}
		local stubs = {
			["device"] = {
				screen = {
					getWidth = function()
						return 600
					end,
					getHeight = function()
						return 800
					end,
				},
				hasKeys = function()
					return false
				end,
			},
			["ffi/blitbuffer"] = { COLOR_WHITE = 0, COLOR_BLACK = 1, COLOR_DARK_GRAY = 2 },
			["ui/font"] = {
				getFace = function()
					return {}
				end,
			},
			["ui/geometry"] = widget("Geom"),
			["ui/gesturerange"] = widget("GestureRange"),
			["ui/renderimage"] = {},
			["ui/size"] = {
				padding = { large = 10, default = 5, small = 2, tiny = 1, button = 2 },
				border = { window = 2, thin = 1, default = 2 },
				radius = { window = 4 },
				line = { thin = 1 },
			},
			["ui/widget/textboxwidget"] = widget("TextBoxWidget"),
			["socket.url"] = {},
			["services.kavita"] = {},
			["services.image_loader"] = {},
			["services.cover_loader"] = {
				defer = function() end,
				stopPrefetch = function() end,
				getMemory = function()
					return {
						get = function()
							return nil
						end,
					}
				end,
			},
			["ui.utils"] = {
				formatSeriesInfo = function()
					return nil
				end,
			},
			["utils.catalog_utils"] = {
				getDescription = function()
					return "A desert planet."
				end,
				getBookMetadata = function()
					return {}
				end,
				formatName = RealCatalogUtils.formatName,
			},
			["core.download_manager"] = {
				getFiletype = function(acquisition)
					return acquisition.type == "application/epub+zip" and "epub" or nil
				end,
				findDownloaded = function(browser, item, fresh)
					found[#found + 1] = { browser = browser, item = item, fresh = fresh }
					return item.on_device
				end,
			},
		}
		for _, name in ipairs({
			"ui/widget/buttontable", "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
			"ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/widget/imagewidget",
			"ui/widget/container/inputcontainer", "ui/widget/container/movablecontainer",
			"ui/widget/container/scrollablecontainer", "ui/widget/textwidget", "ui/widget/titlebar",
			"ui/widget/verticalgroup", "ui/widget/verticalspan",
		}) do
			local kind = name:match("([^/]+)$")
			stubs[name] = widget(kind == "buttontable" and "ButtonTable" or kind)
		end
		stubs["ui/widget/textboxwidget"].PTF_HEADER = ""
		stubs["ui/widget/textboxwidget"].PTF_BOLD_START = ""
		stubs["ui/widget/textboxwidget"].PTF_BOLD_END = ""
		for name, stand_in in pairs(ui.stubs) do
			stubs[name] = stand_in
		end
		BookInfoDialog = helper.load("ui.dialogs.book_info_dialog", stubs)
	end)

	after_each(helper.reset)

	local function browser()
		return {
			root_catalog_url = "https://library.example.org/opds",
			openLocalBook = function(_, file)
				opened[#opened + 1] = file
			end,
		}
	end

	local function book(fields)
		local item = {
			title = "Dune",
			author = "Frank Herbert",
			acquisitions = { { href = "https://library.example.org/dune.epub", type = "application/epub+zip" } },
		}
		for key, value in pairs(fields or {}) do
			item[key] = value
		end
		return item
	end

	local function rows()
		return assert(tables[#tables], "no button table").buttons
	end

	local function labels(row)
		local texts = {}
		for _, button in ipairs(row) do
			texts[#texts + 1] = button.text
		end
		return texts
	end

	it("opens a book that is on the device from its first row", function()
		local catalog = browser()
		local item = book({ on_device = "/books/Frank Herbert - Dune.epub" })

		BookInfoDialog.build(catalog, item)

		assert.same({ "Open (EPUB)" }, labels(rows()[1]))
		assert.is_true(found[1].fresh)
		assert.equals(item, found[1].item)
		ui:press({ buttons = rows() }, "Open (EPUB)")
		assert.same({ "/books/Frank Herbert - Dune.epub" }, opened)
		assert.equals(catalog.book_info_dialog, ui.closed[1])
	end)

	it("has no Open row for a book that is not on the device", function()
		BookInfoDialog.build(browser(), book())

		for _, row in ipairs(rows()) do
			for _, text in ipairs(labels(row)) do
				assert.is_nil(text:match("^Open"))
			end
		end
	end)

	it("calls the Kobo variant of an EPUB KEPUB, and a plain EPUB EPUB", function()
		local function downloadLabel(href)
			local item = book({ acquisitions = { { href = href, type = "application/epub+zip" } } })
			BookInfoDialog.build(browser(), item)
			for _, row in ipairs(rows()) do
				for _, text in ipairs(labels(row)) do
					if text:find("Download (", 1, true) then
						return text
					end
				end
			end
		end

		assert.is_truthy(downloadLabel("https://library.example.org/download/7/kepub/"):find("(KEPUB)", 1, true))
		assert.is_truthy(downloadLabel("https://library.example.org/download/7/epub/"):find("(EPUB)", 1, true))
	end)

	it("offers to resume a stream where it was left", function()
		local item = book({
			acquisitions = { { href = "https://library.example.org/pse/{pageNumber}", count = 40, last_read = 12 } },
		})

		BookInfoDialog.build(browser(), item)

		local resume
		for _, row in ipairs(rows()) do
			for _, text in ipairs(labels(row)) do
				if text:find("Resume (12)", 1, true) then
					resume = text
				end
			end
		end
		assert.is_not_nil(resume, "no Resume button")
	end)
end)
