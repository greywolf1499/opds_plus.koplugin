local helper = require("helper")
local ui_stub = require("support.ui")

-- Every dialog behind a setting reports a change, so the menu under it can show the new value.
describe("SettingsDialogs", function()
	local SettingsDialogs, ui, plugin, changes, cleared

	local function on_change()
		changes = changes + 1
	end

	-- Taps the first button of the dialog shown last whose label contains `text`.
	local function tap(text)
		local dialog = ui:last()
		for _, row in ipairs(dialog.buttons or {}) do
			for _, button in ipairs(row) do
				if button.callback and button.text:find(text, 1, true) then
					return button.callback()
				end
			end
		end
		error("no button with " .. text)
	end

	local function apply(value)
		local spin = ui:last()
		assert.equals("SpinWidget", spin.kind)
		spin.value = value
		spin.callback(spin)
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		local stubs = ui.stubs
		stubs["services.image_loader"] = { clearCache = function() end }
		cleared = 0
		stubs["services.feed_cache"] = {
			clear = function() cleared = cleared + 1 end,
			stats = function() return { count = 3, bytes = 3 * 1024 * 1024 } end,
		}
		SettingsDialogs = helper.load("ui.dialogs.settings_dialogs", stubs)
		changes = 0
		plugin = {
			settings = { grid_border_style = "hash", grid_border_size = 2, grid_border_color = "dark_gray" },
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
			setCoverHeightRatio = function(self, ratio, preset)
				self.settings.cover_height_ratio = ratio
				self.settings.cover_size_preset = preset
			end,
			getAvailableFonts = function()
				return { { name = "Default UI (Noto Sans)", value = "smallinfofont" }, { name = "Alternative UI", value = "infofont" } }
			end,
		}
	end)

	after_each(helper.reset)

	it("reports a cover size preset and a custom size reached from the presets", function()
		SettingsDialogs.showCoverSizeMenu(plugin, on_change)
		tap("Compact")
		assert.equals("Compact", plugin.settings.cover_size_preset)
		assert.equals(1, changes)
		SettingsDialogs.showCoverSizeMenu(plugin, on_change)
		tap("Custom")
		apply(14)
		assert.equals(0.14, plugin.settings.cover_height_ratio)
		assert.equals(2, changes)
	end)

	it("reports a font and a font size", function()
		SettingsDialogs.showFontSelectionMenu(plugin, "title_font", "Title font", on_change)
		tap("Alternative UI")
		assert.equals("infofont", plugin.settings.title_font)
		SettingsDialogs.showSizeSelectionMenu(plugin, "title_size", "Title size", 12, 24, 16, on_change)
		apply(20)
		assert.equals(20, plugin.settings.title_size)
		assert.equals(2, changes)
	end)

	it("reports a grid layout preset and custom columns reached from the presets", function()
		SettingsDialogs.showGridLayoutMenu(plugin, on_change)
		tap("Spacious")
		assert.equals(2, plugin.settings.grid_columns)
		SettingsDialogs.showGridLayoutMenu(plugin, on_change)
		tap("Custom")
		tap("4 ")
		assert.equals(4, plugin.settings.grid_columns)
		assert.equals("Custom", plugin.settings.grid_size_preset)
		assert.equals(2, changes)
	end)

	it("reports a border style, thickness and color, each reached from the border dialog", function()
		SettingsDialogs.showGridBorderMenu(plugin, on_change)
		tap("Individual")
		assert.equals("individual", plugin.settings.grid_border_style)
		SettingsDialogs.showGridBorderMenu(plugin, on_change)
		tap("Thickness")
		apply(4)
		assert.equals(4, plugin.settings.grid_border_size)
		SettingsDialogs.showGridBorderMenu(plugin, on_change)
		tap("Color")
		tap("Black")
		assert.equals("black", plugin.settings.grid_border_color)
		assert.equals(3, changes)
	end)

	it("reports the cover cache size and TTL", function()
		SettingsDialogs.showCoverCacheSizeDialog(plugin, on_change)
		apply(128)
		SettingsDialogs.showCoverCacheTTLDialog(plugin, on_change)
		apply(45)
		assert.equals(128, plugin.settings.cover_cache_max_mb)
		assert.equals(45, plugin.settings.cover_cache_ttl_minutes)
		assert.equals(2, changes)
	end)

	it("reports the size limit of the offline copies", function()
		SettingsDialogs.showFeedCacheSizeDialog(plugin, on_change)
		local spin = ui:last()
		assert.equals(10, spin.value)
		assert.equals(1, spin.value_min)
		assert.equals(200, spin.value_max)
		apply(25)
		assert.equals(25, plugin.settings.feed_cache_max_mb)
		assert.equals(1, changes)
	end)

	it("clears the offline copies, saying how much space that freed unless asked to be quiet", function()
		SettingsDialogs.clearFeedCache()
		assert.equals(1, cleared)
		assert.truthy(ui:last().text:find("3 MB", 1, true))

		local shown = #ui.shown
		SettingsDialogs.clearFeedCache(true)
		assert.equals(2, cleared)
		assert.equals(shown, #ui.shown)
	end)

	it("works without anyone to report to", function()
		SettingsDialogs.showCoverCacheSizeDialog(plugin)
		assert.has_no.errors(function()
			apply(64)
		end)
		assert.equals(64, plugin.settings.cover_cache_max_mb)
	end)

	it("reports the download subfolders, starting from the saved ones", function()
		plugin.settings.download_folder_template = "{Author}"
		SettingsDialogs.showDownloadFolderTemplateDialog(plugin, on_change)
		local list = ui:last()
		assert.equals("ButtonDialog", list.kind)

		assert.has_error(function()
			tap("Same as all catalogs")
		end)
		tap("✓ Author")
		SettingsDialogs.showDownloadFolderTemplateDialog(plugin, on_change)
		tap("Author / Series")

		assert.equals("{Author}/[{Series}]", plugin.settings.download_folder_template)
		assert.equals(2, changes)
	end)
end)
