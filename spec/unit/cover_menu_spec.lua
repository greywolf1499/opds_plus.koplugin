local helper = require("helper")

-- The menu of a feed without covers: KOReader's Menu draws it, and books on the device get a ✓ where it
-- shows counts.
describe("OPDSCoverMenu without covers", function()
	local CoverMenu, drawn

	before_each(function()
		helper.reset()
		drawn = 0
		local Menu = {}
		function Menu:extend(class)
			return setmetatable(class, { __index = self })
		end
		function Menu.updateItems()
			drawn = drawn + 1
		end
		CoverMenu = helper.load("ui.menus.cover_menu", {
			["ui/widget/menu"] = Menu,
			["ui.menus.list_menu"] = {},
			["ui.menus.grid_menu"] = {},
			["utils.debug"] = { log = function() end },
			["core.state_manager"] = {
				getInstance = function()
					return {
						getDisplayMode = function()
							return "list"
						end,
					}
				end,
			},
			["services.cover_loader"] = { stopLoading = function() end, schedulePrefetch = function() end },
		})
	end)

	after_each(helper.reset)

	local function menu(items, on_device)
		return setmetatable({
			item_table = items,
			isDownloaded = function(_, item)
				return on_device[item] and "/books/" .. item.text .. ".epub" or nil
			end,
		}, { __index = CoverMenu })
	end

	it("marks the books that are on the device, and only those", function()
		local dune = { text = "Dune", acquisitions = { { href = "/dune.epub" } } }
		local emma = { text = "Emma", acquisitions = { { href = "/emma.epub" } } }
		local on_device = { [dune] = true }

		menu({ dune, emma }, on_device):updateItems(1)

		assert.equals(1, drawn)
		assert.equals("✓", dune.mandatory_func())
		assert.is_nil(emma.mandatory_func())
		-- The mark follows the book: downloaded later, it has the mark on the next draw
		on_device[emma] = true
		assert.equals("✓", emma.mandatory_func())
	end)

	it("leaves navigation entries and their counts alone", function()
		local shelf = { text = "Shelf", url = "/shelf", mandatory = "12" }

		menu({ shelf }, {}):updateItems(1)

		assert.is_nil(shelf.mandatory_func)
		assert.equals("12", shelf.mandatory)
	end)

	it("marks nothing in a menu that does not track downloads", function()
		local dune = { text = "Dune", acquisitions = { { href = "/dune.epub" } } }
		local plain = setmetatable({ item_table = { dune } }, { __index = CoverMenu })

		plain:updateItems(1)

		assert.is_nil(dune.mandatory_func())
	end)

	it("shows a box for each book while books are selected, ticked for those selected", function()
		local dune = { text = "Dune", acquisitions = { { href = "/dune.epub" } } }
		local emma = { text = "Emma", acquisitions = { { href = "/emma.epub" } } }
		local shelf = { text = "Shelf", url = "/shelf", mandatory = "12" }
		local selected = {}
		local list = menu({ dune, emma, shelf }, { [dune] = true })
		function list:selectionMark(item)
			if self.selecting then
				return selected[item] == true
			end
		end

		list:updateItems(1)
		assert.equals("✓", dune.mandatory_func())
		assert.is_nil(emma.mandatory_func())

		list.selecting = true
		selected[emma] = true
		assert.equals("✓ ☐", dune.mandatory_func())
		assert.equals("☑", emma.mandatory_func())
		assert.is_nil(shelf.mandatory_func)

		list.selecting = false
		assert.equals("✓", dune.mandatory_func())
	end)
end)
