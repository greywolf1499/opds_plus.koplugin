-- Settings dialog builders for OPDS Plus
-- Extracted from main.lua for better organization and maintainability

local ButtonDialogBuilder = require("utils.button_dialog_builder")
local FolderTemplateDialog = require("ui.dialogs.folder_template_dialog")
local InfoMessage = require("ui/widget/infomessage")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local Constants = require("models.constants")
local FeedCache = require("services.feed_cache")
local PresetLabels = require("utils.preset_labels")
local ImageLoader = require("services.image_loader")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template

local SettingsDialogs = {}

-- Each dialog takes an optional `on_change`, called once it has saved a new value, so the menu that
-- opened it can show the value.
local function changed(on_change)
	if on_change then
		on_change()
	end
end

--- Show cover size preset selection menu
-- @param plugin table Plugin instance (OPDS main)
-- @param on_change function|nil Called after a new size is saved
function SettingsDialogs.showCoverSizeMenu(plugin, on_change)
	local current_preset = plugin:getCurrentPresetName()
	local current_ratio = plugin:getCoverHeightRatio()

	local builder = ButtonDialogBuilder:new()
		:setTitle(_("Cover Size Settings\n\nSelect a preset or choose custom size"))

	-- Add preset buttons with checkmarks and descriptions
	local presets = Constants.COVER_SIZE_PRESETS
	for i = 1, #presets do
		local preset = presets[i]
		local is_current = (current_preset == preset.name)
		local button_text = PresetLabels.name(preset.name) .. " - " .. PresetLabels.coverDescription(preset.name)
		if is_current then
			button_text = "✓ " .. button_text
		end

		builder:addButton(button_text, function()
			UIManager:close(plugin.cover_size_dialog)
			plugin:setCoverHeightRatio(preset.ratio, preset.name)
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("Cover size set to %1 (%2%).\n\n%3\n\nChanges will apply when you next browse a catalog."),
					PresetLabels.name(preset.name),
					math.floor(preset.ratio * 100),
					PresetLabels.coverDescription(preset.name)),
				timeout = 3,
			})
		end)
	end

	builder:addSeparator()

	-- Add custom option
	local custom_button_text = _("Custom")
	if current_preset == "Custom" then
		custom_button_text = "✓ " .. T(_("Custom (%1%)"), math.floor(current_ratio * 100))
	end

	builder:addButton(custom_button_text, function()
		UIManager:close(plugin.cover_size_dialog)
		SettingsDialogs.showCustomSizeDialog(plugin, on_change)
	end)

	plugin.cover_size_dialog = builder:build()
	UIManager:show(plugin.cover_size_dialog)
end

--- Show custom cover size spinner dialog
-- @param plugin table Plugin instance (OPDS main)
-- @param on_change function|nil Called after a new size is saved
function SettingsDialogs.showCustomSizeDialog(plugin, on_change)
	local current_ratio = plugin:getCoverHeightRatio()
	local current_percent = math.floor(current_ratio * 100)
	local spin_widget
	spin_widget = SpinWidget:new {
		title_text = _("Custom Cover Size"),
		info_text = _("Adjust the size of book covers as a percentage of screen height.\n\n• Smaller values = more books per page\n• Larger values = bigger covers, fewer books per page\n\nRecommended: 8-12% for compact, 15-20% for large"),
		value = current_percent,
		value_min = 5,
		value_max = 25,
		value_step = 1,
		value_hold_step = 5,
		unit = "%",
		ok_text = _("Apply"),
		default_value = 10,
		callback = function(spin)
			local new_ratio = spin.value / 100
			plugin:setCoverHeightRatio(new_ratio, "Custom")
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("Cover size set to Custom (%1%).\n\nChanges will apply when you next browse a catalog."),
					spin.value),
				timeout = 3,
			})
		end,
		extra_text = _("Back to Presets"),
		extra_callback = function()
			UIManager:close(spin_widget)
			SettingsDialogs.showCoverSizeMenu(plugin, on_change)
		end,
	}
	UIManager:show(spin_widget)
end

--- Show font selection menu
-- @param plugin table Plugin instance
-- @param setting_key string Setting key (e.g., "title_font")
-- @param title string Dialog title
-- @param on_change function|nil Called after a new font is saved
function SettingsDialogs.showFontSelectionMenu(plugin, setting_key, title, on_change)
	local current_font = plugin:getSetting(setting_key)
	local available_fonts = plugin:getAvailableFonts()

	local builder = ButtonDialogBuilder:new()
		:setTitle(T(_("%1 Selection\n\nChoose a font"), title))

	-- Add fonts with checkmarks, with separators every 5 items
	for i, font_info in ipairs(available_fonts) do
		local is_current = (current_font == font_info.value)
		local button_text = font_info.name
		if is_current then
			button_text = "✓ " .. button_text
		end

		builder:addButton(button_text, function()
			UIManager:close(plugin.font_dialog)
			plugin:saveSetting(setting_key, font_info.value)
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("%1 set to:\n%2\n\nChanges will apply when you next browse a catalog."),
					title,
					font_info.name),
				timeout = 3,
			})
		end)

		-- Add separator every 5 items for readability
		if i % 5 == 0 and i < #available_fonts then
			builder:addSeparator()
		end
	end

	plugin.font_dialog = builder:build()
	UIManager:show(plugin.font_dialog)
end

--- Show font size selection spinner
-- @param plugin table Plugin instance
-- @param setting_key string Setting key (e.g., "title_size")
-- @param title string Dialog title
-- @param min_size number Minimum font size
-- @param max_size number Maximum font size
-- @param default_size number Default font size
-- @param on_change function|nil Called after a new size is saved
function SettingsDialogs.showSizeSelectionMenu(plugin, setting_key, title, min_size, max_size, default_size, on_change)
	local current_size = plugin:getSetting(setting_key)

	local spin_widget = SpinWidget:new {
		title_text = title,
		info_text = _("Adjust the font size.\n\nChanges will apply when you next browse a catalog."),
		value = current_size,
		value_min = min_size,
		value_max = max_size,
		value_step = 1,
		value_hold_step = 2,
		unit = "pt",
		ok_text = _("Apply"),
		default_value = default_size,
		callback = function(spin)
			plugin:saveSetting(setting_key, spin.value)
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("%1 set to %2pt.\n\nChanges will apply when you next browse a catalog."),
					title,
					spin.value),
				timeout = 2,
			})
		end,
	}
	UIManager:show(spin_widget)
end

--- Show grid layout preset menu
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new layout is saved
function SettingsDialogs.showGridLayoutMenu(plugin, on_change)
	local current_columns = plugin.settings.grid_columns or 3
	local current_preset = plugin.settings.grid_size_preset or "Balanced"

	local presets = {
		{ name = "Compact",  columns = 4, desc = _("More books per page, smaller covers") },
		{ name = "Balanced", columns = 3, desc = _("Good balance of size and quantity") },
		{ name = "Spacious", columns = 2, desc = _("Fewer books, larger covers") },
	}

	local builder = ButtonDialogBuilder:new()
		:setTitle(_("Grid Layout Presets\n\nChoose how books are displayed in grid view"))

	-- Add preset buttons
	for i, preset in ipairs(presets) do
		local is_current = (current_preset == preset.name and current_columns == preset.columns)
		local button_text = T(N_("%1 (%2 column)", "%1 (%2 columns)", preset.columns),
			PresetLabels.name(preset.name), preset.columns)
		if is_current then
			button_text = "✓ " .. button_text
		end

		builder:addButton(button_text, function()
			UIManager:close(plugin.grid_layout_dialog)
			plugin.settings.grid_columns = preset.columns
			plugin.settings.grid_size_preset = preset.name
			plugin.opds_settings:saveSetting("settings", plugin.settings)
			plugin.opds_settings:flush()
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("Grid layout set to %1\n\n%2\n\nChanges will apply when you next browse a catalog in grid view."),
					PresetLabels.name(preset.name), preset.desc),
				timeout = 2.5,
			})
		end)
	end

	builder:addSeparator()

	-- Custom option
	local custom_text = _("Custom")
	local is_custom = (current_preset ~= "Compact" and current_preset ~= "Balanced" and current_preset ~= "Spacious")
	if is_custom then
		custom_text = "✓ " .. T(N_("Custom (%1 column)", "Custom (%1 columns)", current_columns), current_columns)
	end

	builder:addButton(custom_text, function()
		UIManager:close(plugin.grid_layout_dialog)
		SettingsDialogs.showGridColumnsMenu(plugin, on_change)
	end)

	plugin.grid_layout_dialog = builder:build()
	UIManager:show(plugin.grid_layout_dialog)
end

--- Show custom grid columns menu
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new column count is saved
function SettingsDialogs.showGridColumnsMenu(plugin, on_change)
	local current_columns = plugin.settings.grid_columns or 3

	local builder = ButtonDialogBuilder:new()
		:setTitle(_("Custom Grid Columns\n\nManually choose column count"))

	for cols = 2, 4 do
		local is_current = (current_columns == cols)
		local button_text
		if cols == 2 then
			button_text = _("2 columns (wider)")
		elseif cols == 3 then
			button_text = _("3 columns (balanced)")
		else
			button_text = _("4 columns (compact)")
		end

		if is_current then
			button_text = "✓ " .. button_text
		end

		builder:addButton(button_text, function()
			UIManager:close(plugin.grid_columns_dialog)
			plugin.settings.grid_columns = cols
			plugin.settings.grid_size_preset = "Custom"
			plugin.opds_settings:saveSetting("settings", plugin.settings)
			plugin.opds_settings:flush()
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("Grid columns set to %1 (Custom).\n\nChanges will apply when you next browse a catalog in grid mode."), cols),
				timeout = 2,
			})
		end)
	end

	builder:addSeparator()
	builder:addBackButton("← " .. _("Back to Presets"), function()
		UIManager:close(plugin.grid_columns_dialog)
		SettingsDialogs.showGridLayoutMenu(plugin, on_change)
	end)

	plugin.grid_columns_dialog = builder:build()
	UIManager:show(plugin.grid_columns_dialog)
end

--- Show grid border style menu
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new border setting is saved
function SettingsDialogs.showGridBorderMenu(plugin, on_change)
	local current_style = plugin.settings.grid_border_style or "none"
	local current_size = plugin.settings.grid_border_size or 2
	local current_color = plugin.settings.grid_border_color or "dark_gray"

	local styles = {
		{ id = "none",       name = _("No Borders"),       desc = _("Clean, borderless grid") },
		{ id = "hash",       name = _("Hash Grid"),        desc = _("Shared borders like # pattern") },
		{ id = "individual", name = _("Individual Tiles"), desc = _("Each book has its own border") },
	}

	local builder = ButtonDialogBuilder:new()
		:setTitle(_("Grid Border Settings\n\nCustomize the appearance of grid borders"))
		:addLabel(_("Border Style"))

	-- Add style options
	builder:addOptionsWithCheckmarkAndDesc(styles, current_style, function(style)
		UIManager:close(plugin.grid_border_dialog)
		plugin.settings.grid_border_style = style.id
		plugin.opds_settings:saveSetting("settings", plugin.settings)
		plugin.opds_settings:flush()
		changed(on_change)
		UIManager:show(InfoMessage:new {
			text = T(_("Border style set to: %1\n\n%2\n\nChanges will apply when you next browse a catalog in grid view."),
				style.name, style.desc),
			timeout = 2.5,
		})
	end)

	builder:addSeparator()

	-- Border Customization (only if not "none")
	if current_style ~= "none" then
		builder:addLabel(_("Customize Borders"))

		-- Border Size
		builder:addButton(T(_("Border Thickness: %1px"), current_size), function()
			UIManager:close(plugin.grid_border_dialog)
			SettingsDialogs.showGridBorderSizeMenu(plugin, on_change)
		end)

		-- Border Color
		local color_display = current_color == "dark_gray" and _("Dark Gray") or
			current_color == "light_gray" and _("Light Gray") or
			_("Black")
		builder:addButton(T(_("Border Color: %1"), color_display), function()
			UIManager:close(plugin.grid_border_dialog)
			SettingsDialogs.showGridBorderColorMenu(plugin, on_change)
		end)
	end

	plugin.grid_border_dialog = builder:build()
	UIManager:show(plugin.grid_border_dialog)
end

--- Show border thickness spinner
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new thickness is saved
function SettingsDialogs.showGridBorderSizeMenu(plugin, on_change)
	local current_size = plugin.settings.grid_border_size or 2
	local spin_widget
	spin_widget = SpinWidget:new {
		title_text = _("Border Thickness"),
		info_text = _("Adjust the thickness of grid borders.\n\n• Thinner borders = more subtle\n• Thicker borders = more defined\n\nRecommended: 2-3px"),
		value = current_size,
		value_min = 1,
		value_max = 5,
		value_step = 1,
		value_hold_step = 1,
		unit = "px",
		ok_text = _("Apply"),
		default_value = 2,
		callback = function(spin)
			plugin.settings.grid_border_size = spin.value
			plugin.opds_settings:saveSetting("settings", plugin.settings)
			plugin.opds_settings:flush()
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("Border thickness set to %1px.\n\nChanges will apply when you next browse a catalog in grid view."),
					spin.value),
				timeout = 2,
			})
		end,
		extra_text = _("Back to Borders"),
		extra_callback = function()
			UIManager:close(spin_widget)
			SettingsDialogs.showGridBorderMenu(plugin, on_change)
		end,
	}
	UIManager:show(spin_widget)
end

--- Show border color selection menu
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new color is saved
function SettingsDialogs.showGridBorderColorMenu(plugin, on_change)
	local current_color = plugin.settings.grid_border_color or "dark_gray"

	local colors = {
		{ id = "light_gray", name = _("Light Gray"), desc = _("Subtle, minimal contrast") },
		{ id = "dark_gray",  name = _("Dark Gray"),  desc = _("Balanced, clear definition") },
		{ id = "black",      name = _("Black"),      desc = _("High contrast, bold borders") },
	}

	local builder = ButtonDialogBuilder:new()
		:setTitle(_("Border Color\n\nChoose the color for grid borders"))

	builder:addOptionsWithCheckmarkAndDesc(colors, current_color, function(color)
		UIManager:close(plugin.grid_border_color_dialog)
		plugin.settings.grid_border_color = color.id
		plugin.opds_settings:saveSetting("settings", plugin.settings)
		plugin.opds_settings:flush()
		changed(on_change)
		UIManager:show(InfoMessage:new {
			text = T(_("Border color set to: %1\n\n%2\n\nChanges will apply when you next browse a catalog in grid view."),
				color.name, color.desc),
			timeout = 2.5,
		})
	end)

	builder:addSeparator()
	builder:addBackButton("← " .. _("Back to Border Settings"), function()
		UIManager:close(plugin.grid_border_color_dialog)
		SettingsDialogs.showGridBorderMenu(plugin, on_change)
	end)

	plugin.grid_border_color_dialog = builder:build()
	UIManager:show(plugin.grid_border_color_dialog)
end

--- Show cover cache size spinner (MB)
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new size is saved
function SettingsDialogs.showCoverCacheSizeDialog(plugin, on_change)
	local current_mb = plugin:getSetting("cover_cache_max_mb") or Constants.COVER_CACHE.DEFAULT_MAX_MB

	local spin_widget = SpinWidget:new {
		title_text = _("Cover Cache Size"),
		info_text = _("Set the maximum disk space used for cached cover images.\n\nLarger values improve offline reuse and reduce refetching after browsing."),
		value = current_mb,
		value_min = Constants.COVER_CACHE.MIN_MAX_MB,
		value_max = Constants.COVER_CACHE.MAX_MAX_MB,
		value_step = 8,
		value_hold_step = 32,
		unit = "MB",
		ok_text = _("Apply"),
		default_value = Constants.COVER_CACHE.DEFAULT_MAX_MB,
		callback = function(spin)
			plugin:saveSetting("cover_cache_max_mb", spin.value)
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("Cover cache size set to %1 MB."), spin.value),
				timeout = 2,
			})
		end,
	}

	UIManager:show(spin_widget)
end

--- Show cover cache TTL spinner (minutes)
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new TTL is saved
function SettingsDialogs.showCoverCacheTTLDialog(plugin, on_change)
	local current_ttl = plugin:getSetting("cover_cache_ttl_minutes") or Constants.COVER_CACHE.DEFAULT_TTL_MINUTES

	local spin_widget = SpinWidget:new {
		title_text = _("Cover Cache TTL"),
		info_text = _("Set how long cached covers remain fresh before revalidation by refetching.\n\nShorter TTL picks up changed covers sooner. Longer TTL reduces network requests."),
		value = current_ttl,
		value_min = Constants.COVER_CACHE.MIN_TTL_MINUTES,
		value_max = Constants.COVER_CACHE.MAX_TTL_MINUTES,
		value_step = 5,
		value_hold_step = 60,
		unit = _("min"),
		ok_text = _("Apply"),
		default_value = Constants.COVER_CACHE.DEFAULT_TTL_MINUTES,
		callback = function(spin)
			plugin:saveSetting("cover_cache_ttl_minutes", spin.value)
			changed(on_change)
			UIManager:show(InfoMessage:new {
				text = T(_("Cover cache TTL set to %1 minutes."), spin.value),
				timeout = 2,
			})
		end,
	}

	UIManager:show(spin_widget)
end

--- Show the dialog of the download subfolders of every catalog
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new template is saved
function SettingsDialogs.showDownloadFolderTemplateDialog(plugin, on_change)
	FolderTemplateDialog.show({
		template = plugin:getSetting("download_folder_template"),
		on_save = function(template)
			plugin:saveSetting("download_folder_template", template)
			changed(on_change)
		end,
	})
end

--- Clear disk cover cache
--- Show the size limit of the offline copies of catalog pages
-- @param plugin table Plugin instance
-- @param on_change function|nil Called after a new size is saved
function SettingsDialogs.showFeedCacheSizeDialog(plugin, on_change)
	UIManager:show(SpinWidget:new {
		title_text = _("Offline copies size"),
		info_text = _("The most disk space the saved catalog pages may use. The pages opened longest ago are removed first."),
		value = plugin:getSetting("feed_cache_max_mb") or Constants.FEED_CACHE.DEFAULT_MAX_MB,
		value_min = Constants.FEED_CACHE.MIN_MAX_MB,
		value_max = Constants.FEED_CACHE.MAX_MAX_MB,
		value_step = 1,
		value_hold_step = 10,
		unit = "MB",
		ok_text = _("Apply"),
		default_value = Constants.FEED_CACHE.DEFAULT_MAX_MB,
		callback = function(spin)
			plugin:saveSetting("feed_cache_max_mb", spin.value)
			changed(on_change)
		end,
	})
end

--- Remove every saved catalog page
-- @param quiet boolean|nil Say nothing (the caller tells the user)
function SettingsDialogs.clearFeedCache(quiet)
	local bytes = FeedCache.stats().bytes
	FeedCache.clear()
	if quiet then
		return
	end
	UIManager:show(InfoMessage:new {
		text = T(_("Offline copies removed (%1 MB freed)."), string.format("%.1f", bytes / 1024 / 1024):gsub("%.0$", "")),
		timeout = 2,
	})
end

function SettingsDialogs.clearCoverCache()
	ImageLoader.clearCache()
	UIManager:show(InfoMessage:new {
		text = _("Cover cache cleared."),
		timeout = 2,
	})
end

return SettingsDialogs
