local helper = require("helper")
local ui_stub = require("support.ui")

describe("SettingsMenu", function()
	-- Items whose job is done once they run, so the menu may close after them.
	local ACTIONS = {
		["Browse catalogs"] = true,
		["Clear cover cache"] = true,
		["Clear offline copies"] = true,
		["Check for updates"] = true,
		["Roll back to previous version"] = true,
	}

	local SettingsMenu, plugin, menu, items, opened, ui

	local function label(item)
		return item.text_func and item.text_func() or item.text or ""
	end

	local function children(item)
		if item.sub_item_table_func then
			return item.sub_item_table_func()
		end
		return item.sub_item_table
	end

	-- Every item of the menu, submenus and the default-catalog choices included.
	local function walk(list, out)
		for _, item in ipairs(list) do
			table.insert(out, item)
			local sub = children(item)
			if sub then
				walk(sub, out)
			end
		end
		return out
	end

	-- The item reached by following labels from the top of the menu; a label ending in "*" matches its prefix.
	local function find(path)
		local list, found = menu, nil
		for _, wanted in ipairs(path) do
			found = nil
			for _, item in ipairs(list or {}) do
				local text = label(item)
				local prefix = wanted:match("^(.*)%*$")
				if text == wanted or (prefix and text:sub(1, #prefix) == prefix) then
					found = item
					break
				end
			end
			assert(found, "no menu item " .. wanted)
			list = children(found)
		end
		return found
	end

	local function build()
		menu = SettingsMenu.create(plugin)
		items = walk(menu, {})
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		local stubs = ui.stubs
		stubs["ui.dialogs.update_dialog"] = { AUTO_CHECK = "ota_auto_check", ALLOW_DEV = "ota_allow_dev" }
		SettingsMenu = helper.load("config.settings_menu", stubs)
		opened = {}
		local function opener(name)
			return function(_self, ...)
				local args = { ... }
				opened[#opened + 1] = { name = name, on_change = args[select("#", ...)] }
			end
		end
		plugin = {
			settings = {},
			servers = { { title = "Example catalog" } },
			opds_settings = { saveSetting = function() end, flush = function() end },
			getSetting = function(self, key)
				return self.settings[key]
			end,
			saveSetting = function(self, key, value)
				self.settings[key] = value
			end,
			getCurrentPresetName = function(self)
				return self.settings.cover_size_preset or "Regular"
			end,
			getCoverHeightRatio = function(self)
				return self.settings.cover_height_ratio or 0.1
			end,
			showCoverSizeMenu = opener("cover size"),
			showGridLayoutMenu = opener("grid layout"),
			showGridBorderMenu = opener("grid borders"),
			showFontSelectionMenu = opener("font"),
			showSizeSelectionMenu = opener("size"),
			showCoverCacheSizeDialog = opener("cache size"),
			showCoverCacheTTLDialog = opener("cache ttl"),
			showDownloadFolderTemplateDialog = opener("download subfolders"),
			showFeedCacheSizeDialog = opener("offline copies size"),
			clearFeedCache = function(_self, quiet)
				opened[#opened + 1] = { name = "clear offline copies", quiet = quiet }
			end,
		}
		build()
	end)

	after_each(helper.reset)

	it("groups the settings, with updates, developer options and about last", function()
		local labels = {}
		for _, item in ipairs(children(find({ "Settings" }))) do
			labels[#labels + 1] = label(item)
		end
		local about = table.remove(labels)
		assert.same({ "Catalogs", "Appearance", "Covers", "Downloads", "Page streaming", "Updates", "Developer" }, labels)
		assert.truthy(about:find("^About OPDS Plus v"))
	end)

	it("loads stream pages ahead, two by default, and on other servers only once allowed", function()
		local function ahead()
			return find({ "Settings", "Page streaming", "Pages loaded ahead*" })
		end
		local other = find({ "Settings", "Page streaming", "Load pages ahead on other servers" })
		assert.equals("Pages loaded ahead: 2", label(ahead()))
		local choices, texts = children(ahead()), {}
		for index, choice in ipairs(choices) do
			texts[index] = label(choice)
			assert.is_true(choice.radio)
			assert.equals(index == 3, choice.checked_func())
		end
		assert.same({ "Off", "1 page", "2 pages", "3 pages" }, texts)
		assert.is_false(other.checked_func())
		assert.is_true(other.enabled_func())

		other.callback()
		assert.is_true(plugin.settings.stream_prefetch_any)
		assert.matches("mark a page as read", ui:last().text)

		choices[1].callback()
		assert.equals(0, plugin.settings.stream_prefetch_pages)
		assert.equals("Pages loaded ahead: off", label(ahead()))
		assert.is_true(choices[1].checked_func())
		assert.is_false(choices[3].checked_func())
		assert.is_false(other.enabled_func())
		choices[4].callback()
		assert.equals("Pages loaded ahead: 3", label(ahead()))
	end)

	it("has no empty group, no item without an action and no repeated label within a group", function()
		local function check(list, where)
			local seen = {}
			for _, item in ipairs(list) do
				local text = label(item)
				assert.is_true(text ~= "", "an item without a label in " .. where)
				assert.is_nil(seen[text], "repeated label " .. text .. " in " .. where)
				seen[text] = true
				local sub = children(item)
				if sub then
					assert.is_true(#sub > 0, text .. " is empty")
					check(sub, text)
				elseif item.enabled ~= false then -- a disabled item is a note
					assert.is_function(item.callback, text .. " does nothing")
				end
			end
		end
		check(menu, "the top menu")
	end)

	-- KOReader keeps the menu open after a checkable item by itself; the others need the flag.
	it("keeps the menu open after an item that opens a setting's dialog", function()
		local dialogs = 0
		for _, item in ipairs(items) do
			local text = label(item)
			if item.callback and not item.checked_func and not ACTIONS[text] and not text:find("^About") then
				dialogs = dialogs + 1
				assert.is_true(item.keep_menu_open, text)
			end
		end
		-- At least the nine dialogs of this change; new ones are checked by the loop above.
		assert.is_true(dialogs >= 9, "found " .. dialogs .. " dialog items")
	end)

	it("closes the menu after an action", function()
		local actions = 0
		for _, item in ipairs(items) do
			if ACTIONS[label(item)] then
				actions = actions + 1
				assert.is_nil(item.keep_menu_open, label(item))
			end
		end
		assert.equals(5, actions)
	end)

	it("shows the current value of each setting in its label", function()
		plugin.settings = {
			display_mode = "grid",
			cover_size_preset = "Custom",
			cover_height_ratio = 0.12,
			grid_size_preset = "Balanced",
			grid_columns = 3,
			grid_border_style = "hash",
			use_same_font = false,
			title_font = "smallinfofont",
			title_size = 18,
			info_font = "Noto_Serif-Regular",
			info_size = 13,
			info_color = "black",
			cover_cache_max_mb = 96,
			cover_cache_ttl_minutes = 30,
			download_folder_template = "{Author}/[{Series}]",
		}
		build()
		assert.equals("Display mode: Grid", label(find({ "Settings", "Appearance", "Display mode*" })))
		assert.equals("Cover size: Custom (12%)", label(find({ "Settings", "Appearance", "List view", "Cover size*" })))
		assert.equals("Layout: Balanced (3 columns)", label(find({ "Settings", "Appearance", "Grid view", "Layout*" })))
		assert.equals("Borders: Hash grid", label(find({ "Settings", "Appearance", "Grid view", "Borders*" })))
		local fonts = { "Settings", "Appearance", "Fonts & text" }
		local function font_item(name)
			return label(find({ fonts[1], fonts[2], fonts[3], name }))
		end
		assert.equals("Title font: Default UI", font_item("Title font*"))
		assert.equals("Title size: 18 pt", font_item("Title size*"))
		assert.equals("Details font: Noto Serif Regular", font_item("Details font*"))
		assert.equals("Details size: 13 pt", font_item("Details size*"))
		assert.equals("Details color: Black", font_item("Details color*"))
		assert.equals("Cache size: 96 MB", label(find({ "Settings", "Covers", "Cover cache", "Cache size*" })))
		assert.equals("Cache TTL: 30 min", label(find({ "Settings", "Covers", "Cover cache", "Cache TTL*" })))
		assert.equals("Default catalog", label(find({ "Settings", "Catalogs", "Default catalog*" })))
		assert.equals("Size limit: 10 MB", label(find({ "Settings", "Catalogs", "Offline copies", "Size limit*" })))
		assert.equals("Download subfolders: Author / Series",
			label(find({ "Settings", "Downloads", "Download subfolders*" })))
	end)

	it("keeps offline copies of catalog pages, and removes them when that is turned off", function()
		local copies = { "Settings", "Catalogs", "Offline copies" }
		local keep = find({ copies[1], copies[2], copies[3], "Keep offline copies of catalog pages" })
		local first = find({ copies[1], copies[2], copies[3], "Show saved pages first" })
		assert.is_true(keep.checked_func())
		assert.is_true(first.checked_func())
		assert.is_true(first.enabled_func())

		keep.callback()

		assert.is_false(plugin.settings.feed_cache_enabled)
		assert.same({ { name = "clear offline copies", quiet = true } }, opened)
		assert.is_false(first.enabled_func())
		assert.is_false(find({ copies[1], copies[2], copies[3], "Size limit*" }).enabled_func())

		keep.callback()
		assert.is_true(plugin.settings.feed_cache_enabled)
		assert.equals(1, #opened)

		first.callback()
		assert.is_false(plugin.settings.feed_cache_saved_first)
	end)

	it("clears the offline copies on request", function()
		find({ "Settings", "Catalogs", "Offline copies", "Clear offline copies" }).callback()
		assert.same({ { name = "clear offline copies" } }, opened)
	end)

	it("says when downloads go to no subfolders", function()
		for _, template in ipairs({ false, "" }) do
			plugin.settings = { download_folder_template = template or nil }
			build()
			assert.equals("Download subfolders: none", label(find({ "Settings", "Downloads", "Download subfolders*" })))
		end
	end)

	it("marks the books that are on the device until that is turned off", function()
		local item = find({ "Settings", "Downloads", "Mark downloaded books" })
		assert.is_true(item.checked_func())
		item.callback()
		assert.is_false(plugin.settings.show_downloaded_badge)
		assert.is_false(item.checked_func())
	end)

	it("shows the title font for details while one font is used for both", function()
		plugin.settings = { use_same_font = true, title_font = "infofont", info_font = "smallinfofont" }
		build()
		local item = find({ "Settings", "Appearance", "Fonts & text", "Details font*" })
		assert.equals("Details font: Alternative UI", label(item))
		assert.is_false(item.enabled_func())
	end)

	it("repaints the open menu with the new value once a dialog applies it", function()
		local dialogs = 0
		for _, item in ipairs(items) do
			if item.keep_menu_open and item.callback then
				dialogs = dialogs + 1
				local touchmenu = { updates = 0 }
				function touchmenu:updateItems()
					self.updates = self.updates + 1
				end
				opened = {}
				item.callback(touchmenu)
				assert.equals(1, #opened, label(item))
				assert.equals(0, touchmenu.updates, label(item))
				opened[1].on_change()
				assert.equals(1, touchmenu.updates, label(item))
			end
		end
		assert.is_true(dialogs >= 9, "found " .. dialogs .. " dialog items")
	end)

	it("opens a dialog from outside a touch menu without failing on apply", function()
		find({ "Settings", "Covers", "Cover cache", "Cache size*" }).callback()
		assert.equals("cache size", opened[1].name)
		assert.has_no.errors(opened[1].on_change)
	end)

	describe("pinned feeds", function()
		local PINNED = { "Settings", "Catalogs", "Pinned feeds" }
		local touchmenu, flushed

		local function labels()
			local list = {}
			for i, item in ipairs(children(find(PINNED))) do
				list[i] = label(item)
			end
			return list
		end

		before_each(function()
			plugin.servers = { { title = "Example catalog", url = "https://example.org/opds" } }
			plugin.pinned_feeds = {
				{ title = "New books", url = "https://example.org/opds/new", catalog = "https://example.org/opds",
					catalog_title = "Example catalog" },
				{ title = "Manga", url = "https://gone.example/manga", catalog = "https://gone.example",
					catalog_title = "Gone" },
			}
			flushed = 0
			plugin.opds_settings.flush = function() flushed = flushed + 1 end
			touchmenu = { updates = 0 }
			function touchmenu:updateItems() self.updates = self.updates + 1 end
			build()
		end)

		it("says how to pin a feed while none is pinned", function()
			plugin.pinned_feeds = {}
			local list = children(find(PINNED))

			assert.equals(1, #list)
			assert.equals("No pinned feeds. Long-press a feed in a catalog to pin it.", label(list[1]))
			assert.is_false(list[1].enabled)
		end)

		it("lists the pinned feeds with their catalog", function()
			assert.same({ "New books (Example catalog)", "Manga (catalog removed)" }, labels())
		end)

		it("moves a pinned feed, and shows the new order in the open menu", function()
			local list = children(find(PINNED))
			assert.is_true(list[1].keep_menu_open)
			list[1].callback(touchmenu)
			ui:press(ui:last(), "Move down")

			assert.equals("Manga", plugin.pinned_feeds[1].title)
			assert.same({ "Manga (catalog removed)", "New books (Example catalog)" },
				{ label(list[1]), label(list[2]) })
			assert.equals(1, touchmenu.updates)
			assert.equals(1, flushed)
		end)

		it("unpins a pinned feed once confirmed, and says so when none is left", function()
			local list = children(find(PINNED))
			for _ = 1, 2 do
				list[1].callback(touchmenu)
				ui:press(ui:last(), "Unpin")
				ui:last().ok_callback()
			end

			assert.same({}, plugin.pinned_feeds)
			assert.equals(1, #list)
			assert.is_false(list[1].enabled)
			assert.equals(2, touchmenu.updates)
		end)

		it("renames a pinned feed", function()
			children(find(PINNED))[1].callback(touchmenu)
			ui:press(ui:last(), "Rename")
			ui:last().typed = "Latest"
			ui:press(ui:last(), "Rename")

			assert.equals("Latest", plugin.pinned_feeds[1].title)
			assert.equals(1, flushed)
		end)

		it("updates the catalog list of an open browser", function()
			local refreshed = 0
			plugin.opds_browser = { refreshRoot = function() refreshed = refreshed + 1 end }
			children(find(PINNED))[2].callback(touchmenu)
			ui:press(ui:last(), "Move up")

			assert.equals(1, refreshed)
		end)
	end)

	describe("search all catalogs", function()
		local SEARCH_ALL = { "Settings", "Catalogs", "Search all catalogs" }
		local flushed

		before_each(function()
			plugin.servers = {
				{ title = "Library", url = "https://library.example/opds" },
				{ title = "Comics", url = "https://comics.example/opds", federated_search = false },
			}
			flushed = 0
			plugin.opds_settings.flush = function() flushed = flushed + 1 end
			build()
		end)

		it("has a checkbox for each catalog, ticked unless the catalog is left out", function()
			local list = children(find(SEARCH_ALL))

			assert.same({ "Library", "Comics" }, { label(list[1]), label(list[2]) })
			assert.is_true(list[1].checked_func())
			assert.is_false(list[2].checked_func())
		end)

		it("leaves a catalog out or puts it back, and saves that", function()
			local list = children(find(SEARCH_ALL))

			list[1].callback()
			list[2].callback()

			assert.is_false(plugin.servers[1].federated_search)
			assert.is_nil(plugin.servers[2].federated_search)
			assert.is_false(list[1].checked_func())
			assert.is_true(list[2].checked_func())
			assert.equals(2, flushed)
		end)

		it("says so when there is no catalog", function()
			plugin.servers = {}
			local list = children(find(SEARCH_ALL))

			assert.equals(1, #list)
			assert.equals("No catalogs yet.", label(list[1]))
			assert.is_false(list[1].enabled)
		end)
	end)

	it("switches the display mode with radio items", function()
		local display = find({ "Settings", "Appearance", "Display mode*" })
		local list, grid = children(display)[1], children(display)[2]
		assert.is_true(list.radio and grid.radio)
		assert.is_true(list.checked_func())
		grid.callback()
		assert.equals("grid", plugin.settings.display_mode)
		assert.is_true(grid.checked_func())
		assert.is_false(list.checked_func())
		assert.equals("Display mode: Grid", label(display))
	end)
end)
