local helper = require("helper")

-- A cell of the grid is often wider than its cover: the height of a row decides the size of the covers, so in
-- landscape they are narrow. The title and the author get the width of the cell, not of the cover.
describe("OPDSGridMenu cells", function()
	local GridMenu, titles, authors

	-- A widget class: new() returns its options, and runs init() like KOReader's widgets do
	local function class(created)
		local base = {}
		function base:extend(subclass)
			return setmetatable(subclass, { __index = self })
		end
		function base:new(options)
			local widget = setmetatable(options or {}, { __index = self })
			if created then
				created[#created + 1] = widget
			end
			if widget.init then
				widget:init()
			end
			return widget
		end
		return base
	end

	before_each(function()
		helper.reset()
		titles, authors = {}, {}
		local state = {
			getFontSettings = function()
				return { title_size = 14, info_size = 12 }
			end,
			getGridBorderSettings = function()
				return { style = "none", size = 2, color = "dark_gray" }
			end,
			getGridLayoutSettings = function()
				return { preset_name = "Custom", columns = 4 }
			end,
		}
		local widgets = {
			["ui/widget/textboxwidget"] = class(titles),
			["ui/widget/textwidget"] = class(authors),
		}
		for _, name in ipairs({
			"container/centercontainer", "container/framecontainer", "container/inputcontainer",
			"container/topcontainer", "horizontalgroup", "horizontalspan", "imagewidget", "linewidget", "menu",
			"verticalgroup", "verticalspan",
		}) do
			widgets["ui/widget/" .. name] = class()
		end
		helper.stub("ui/geometry", class())
		helper.stub("ui/gesturerange", class())
		helper.stub("ui/size", { line = { focus_indicator = 2 }, padding = { tiny = 1 } })
		helper.stub("ui/font", { getFace = function() return {} end })
		helper.stub("ui/uimanager", { setDirty = function() end })
		helper.stub("ffi/blitbuffer", {})
		-- A screen where a font is drawn at twice its size
		helper.stub("device", {
			screen = {
				scaleBySize = function(_, size) return size * 2 end,
				getWidth = function() return 1280 end,
				getHeight = function() return 800 end,
			},
		})
		helper.stub("utils.debug", { log = function() end })
		helper.stub("core.state_manager", { getInstance = function() return state end })
		helper.stub("services.cover_loader", {
			getMemory = function()
				return { get = function() end }
			end,
		})
		helper.stub("ui.utils", {
			createPlaceholderCover = function() return {} end,
			parseTitleAuthor = function(entry) return entry.title, entry.author end,
			truncateText = function(text) return text end,
		})
		GridMenu = helper.load("ui.menus.grid_menu", widgets)
	end)

	after_each(helper.reset)

	local function draw(cell_width, cover_width)
		local item_group = { clear = function() end }
		local menu = setmetatable({
			item_table = { { title = "The Brief Wondrous Life of Oscar Wao", author = "Junot Díaz" } },
			item_group = item_group,
			page_info = { resetLayout = function() end },
			return_button = { resetLayout = function() end },
			updatePageInfo = function() end,
			inner_dimen = { w = 1280 },
			page = 1,
			columns = 1,
		}, { __index = GridMenu })
		function menu:_recalculateDimen()
			self.perpage = 1
			self.cell_width, self.cell_height = cell_width, 320
			self.cover_width, self.cover_height = cover_width, 225
		end
		menu:updateItems(1)
	end

	it("give the title and the author the width of the cell", function()
		draw(307, 150)

		assert.equals(1, #titles)
		assert.equals("The Brief Wondrous Life of Oscar Wao", titles[1].text)
		-- The cell without its padding of 6 on each side
		assert.equals(295, titles[1].width)
		assert.equals(1, #authors)
		assert.equals(295, authors[1].max_width)
	end)

	it("have room for two lines of the title at the size the screen draws them", function()
		draw(307, 150)

		-- A line of TextBoxWidget with line_height = 0 is as tall as the scaled font
		local line_height = 14 * 2
		assert.equals(2, math.floor(titles[1].height / line_height))
	end)

	it("leave the text its scaled height under the cover", function()
		local menu = setmetatable({}, { __index = GridMenu })

		menu:setGridDimensions()

		-- Two lines of the title, the gap to the author, the author, and the gap to the cover
		local text_height = 2 * math.ceil(14 * 2 * 1.3) + 4 + math.ceil(12 * 2 * 1.2) + 6
		assert.equals(text_height, menu.cell_height - menu.cover_height - 2 * 6)
	end)
end)
