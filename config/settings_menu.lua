local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template
local CatalogManager = require("core.catalog_manager")
local Constants = require("models.constants")
local FolderTemplateDialog = require("ui.dialogs.folder_template_dialog")
local PinDialog = require("ui.dialogs.pin_dialog")
local PinManager = require("core.pin_manager")
local PresetLabels = require("utils.preset_labels")
local UpdateDialog = require("ui.dialogs.update_dialog")
local Version = require("opds_plus_version")

local SettingsMenu = {}

local function stopCoverPrefetch(plugin)
	if plugin.opds_browser then
		require("services.cover_loader").stopPrefetch(plugin.opds_browser)
	end
end

local function notify(text, timeout)
	UIManager:show(InfoMessage:new {
		text = text,
		timeout = timeout or 2,
	})
end

local function fontSetting(plugin, key)
	local value = plugin:getSetting(key)
	if value == nil then
		return Constants.DEFAULT_FONT_SETTINGS[key]
	end
	return value
end

local function fontName(value)
	if value == "smallinfofont" then
		return _("Default UI")
	elseif value == "infofont" then
		return _("Alternative UI")
	end
	return (tostring(value):gsub("[-_]", " "))
end

-- An item that opens a setting's dialog over the menu, and repaints the menu once the dialog applies a value
-- (KOReader only repaints by itself after checkable items).
local function dialogItem(item, open)
	item.keep_menu_open = true
	item.callback = function(touchmenu_instance)
		open(function()
			if touchmenu_instance then
				touchmenu_instance:updateItems()
			end
		end)
	end
	return item
end

-- A checkbox for a boolean setting. `default_on` says how a missing value reads; `on_text`/`off_text` are
-- shown after the change.
local function toggleItem(plugin, spec)
	local function current()
		local value = plugin:getSetting(spec.key)
		if spec.default_on then
			return value ~= false
		end
		return value == true
	end
	return {
		text = spec.text,
		enabled_func = spec.enabled_func,
		separator = spec.separator,
		checked_func = current,
		callback = function()
			local enabled = not current()
			plugin:saveSetting(spec.key, enabled)
			if spec.after then
				spec.after(enabled)
			end
			local text = enabled and spec.on_text or spec.off_text
			if text then
				notify(text, spec.timeout)
			end
		end,
	}
end

-- One radio entry per catalog, plus "None", for choosing the catalog that opens on launch
local function buildDefaultCatalogItems(plugin)
	local function choose(server)
		CatalogManager.setDefaultCatalog(plugin.servers, server)
		plugin.opds_settings:flush()
		notify(server
			and T(_("%1 will open when you browse catalogs.\n\nPress Back to return to the list of catalogs."),
				server.title)
			or _("The list of catalogs will be shown when you browse catalogs."))
	end

	local items = {
		{
			text = _("None (show the list of catalogs)"),
			radio = true,
			checked_func = function()
				return CatalogManager.findDefaultCatalog(plugin.servers) == nil
			end,
			callback = function()
				choose(nil)
			end,
			separator = true,
		},
	}
	local servers = plugin.servers
	for i = 1, #servers do
		local server = servers[i]
		table.insert(items, {
			text = server.title,
			radio = true,
			checked_func = function()
				return server.is_default == true
			end,
			callback = function()
				choose(server)
			end,
		})
	end
	return items
end

-- Saved copies of catalog pages, shown when the device is offline (see services/feed_cache.lua)
local function offlineCopiesItem(plugin)
	local function enabled()
		return plugin:getSetting("feed_cache_enabled") ~= false
	end
	return {
		text = _("Offline copies"),
		sub_item_table = {
			toggleItem(plugin, {
				key = "feed_cache_enabled",
				default_on = true,
				text = _("Keep offline copies of catalog pages"),
				after = function(on)
					if not on then
						plugin:clearFeedCache(true)
					end
				end,
				on_text = _("Catalog pages you open will be kept, so you can browse them offline."),
				off_text = _("Catalog pages are no longer kept. The saved copies were removed."),
			}),
			toggleItem(plugin, {
				key = "feed_cache_saved_first",
				default_on = true,
				text = _("Show saved pages first"),
				enabled_func = enabled,
				separator = true,
			}),
			dialogItem({
				text_func = function()
					return T(_("Size limit: %1 MB"),
						plugin:getSetting("feed_cache_max_mb") or Constants.FEED_CACHE.DEFAULT_MAX_MB)
				end,
				enabled_func = enabled,
			}, function(on_change)
				plugin:showFeedCacheSizeDialog(on_change)
			end),
			{
				text = _("Clear offline copies"),
				callback = function()
					plugin:clearFeedCache()
				end,
			},
		},
	}
end

-- Feeds pinned to the catalog list (see core/pin_manager.lua): tap one to rename, move or unpin it.
-- The list is filled in place, so the open submenu shows a change at once.
local function pinnedFeedsItem(plugin)
	local list = {}
	local fill
	local function changed(touchmenu_instance)
		plugin.opds_settings:flush()
		if plugin.opds_browser and plugin.opds_browser.refreshRoot then
			plugin.opds_browser:refreshRoot(-1)
		end
		fill()
		if touchmenu_instance then
			touchmenu_instance:updateItems()
		end
	end
	fill = function()
		for index = #list, 1, -1 do
			list[index] = nil
		end
		local pins = plugin.pinned_feeds or {}
		if #pins == 0 then
			list[1] = {
				text = _("No pinned feeds. Long-press a feed in a catalog to pin it."),
				enabled = false,
			}
			return list
		end
		for index, pin in ipairs(pins) do
			local parent = PinManager.parentOf(plugin.servers, pin)
			list[index] = {
				text = T(_("%1 (%2)"), pin.title, parent and parent.title or _("catalog removed")),
				keep_menu_open = true,
				callback = function(touchmenu_instance)
					PinDialog.showActions(pins, pin, function()
						changed(touchmenu_instance)
					end)
				end,
			}
		end
		return list
	end
	return {
		text = _("Pinned feeds"),
		sub_item_table_func = fill,
	}
end

-- The catalogs searched by "Search all catalogs" on the catalog list: all, unless one is left out here
local function searchAllItem(plugin)
	return {
		text = _("Search all catalogs"),
		sub_item_table_func = function()
			local list = {}
			for index, server in ipairs(plugin.servers or {}) do
				list[index] = {
					text = server.title or server.url or "",
					checked_func = function()
						return server.federated_search ~= false
					end,
					callback = function()
						if server.federated_search == false then
							server.federated_search = nil
						else
							server.federated_search = false
						end
						plugin.opds_settings:flush()
					end,
				}
			end
			if #list == 0 then
				list[1] = { text = _("No catalogs yet."), enabled = false }
			end
			return list
		end,
	}
end

local function catalogsGroup(plugin)
	return {
		text = _("Catalogs"),
		sub_item_table = {
			{
				text_func = function()
					local server = CatalogManager.findDefaultCatalog(plugin.servers)
					return server and T(_("Default catalog: %1"), server.title) or _("Default catalog")
				end,
				sub_item_table_func = function()
					return buildDefaultCatalogItems(plugin)
				end,
			},
			pinnedFeedsItem(plugin),
			searchAllItem(plugin),
			offlineCopiesItem(plugin),
		},
	}
end

local function displayModeItem(plugin)
	local function mode()
		return plugin.settings.display_mode == "grid" and "grid" or "list"
	end
	local function choose(new_mode, text)
		plugin.settings.display_mode = new_mode
		plugin.opds_settings:saveSetting("settings", plugin.settings)
		plugin.opds_settings:flush()
		notify(text)
	end
	return {
		text_func = function()
			return mode() == "grid" and _("Display mode: Grid") or _("Display mode: List")
		end,
		sub_item_table = {
			{
				text = _("List"),
				radio = true,
				checked_func = function()
					return mode() == "list"
				end,
				callback = function()
					choose("list", _("Display mode set to List View.\n\nChanges will apply when you next browse a catalog."))
				end,
			},
			{
				text = _("Grid"),
				radio = true,
				checked_func = function()
					return mode() == "grid"
				end,
				callback = function()
					choose("grid", _("Display mode set to Grid View.\n\nChanges will apply when you next browse a catalog."))
				end,
			},
		},
	}
end

local function listViewItem(plugin)
	return {
		text = _("List view"),
		sub_item_table = {
			dialogItem({
				text_func = function()
					local preset = plugin:getCurrentPresetName()
					if preset == "Custom" then
						return T(_("Cover size: Custom (%1%)"), math.floor(plugin:getCoverHeightRatio() * 100 + 0.5))
					end
					return T(_("Cover size: %1"), PresetLabels.name(preset))
				end,
			}, function(on_change)
				plugin:showCoverSizeMenu(on_change)
			end),
		},
	}
end

local function gridViewItem(plugin)
	local BORDERS = {
		none = _("None"),
		hash = _("Hash grid"),
		individual = _("Individual tiles"),
	}
	return {
		text = _("Grid view"),
		sub_item_table = {
			dialogItem({
				text_func = function()
					local columns = plugin.settings.grid_columns or Constants.DEFAULT_GRID_SETTINGS.columns
					return T(N_("Layout: %1 (%2 column)", "Layout: %1 (%2 columns)", columns),
						PresetLabels.name(plugin.settings.grid_size_preset or Constants.DEFAULT_GRID_SETTINGS.size_preset),
						columns)
				end,
			}, function(on_change)
				plugin:showGridLayoutMenu(on_change)
			end),
			dialogItem({
				text_func = function()
					local style = plugin.settings.grid_border_style or Constants.DEFAULT_GRID_BORDER_SETTINGS.border_style
					return T(_("Borders: %1"), BORDERS[style] or style)
				end,
			}, function(on_change)
				plugin:showGridBorderMenu(on_change)
			end),
		},
	}
end

local function fontsItem(plugin)
	local function sameFont()
		return fontSetting(plugin, "use_same_font") == true
	end
	local function colorItem(color, text, message)
		return {
			text = text,
			radio = true,
			checked_func = function()
				return fontSetting(plugin, "info_color") == color
			end,
			callback = function()
				plugin:saveSetting("info_color", color)
				notify(message)
			end,
		}
	end
	return {
		text = _("Fonts & text"),
		sub_item_table = {
			toggleItem(plugin, {
				key = "use_same_font",
				text = _("Same font for titles and details"),
				default_on = Constants.DEFAULT_FONT_SETTINGS.use_same_font,
				separator = true,
				on_text = _("Now using the same font for title and details.\n\nChanges apply on next catalog browse."),
				off_text = _("Now using separate fonts for title and details.\n\nChanges apply on next catalog browse."),
			}),
			dialogItem({
				text_func = function()
					return T(_("Title font: %1"), fontName(fontSetting(plugin, "title_font")))
				end,
			}, function(on_change)
				plugin:showFontSelectionMenu("title_font", _("Title font"), on_change)
			end),
			dialogItem({
				text_func = function()
					return T(_("Title size: %1 pt"), fontSetting(plugin, "title_size"))
				end,
			}, function(on_change)
				plugin:showSizeSelectionMenu("title_size", _("Title font size"), 12, 24, 16, on_change)
			end),
			toggleItem(plugin, {
				key = "title_bold",
				text = _("Bold titles"),
				default_on = Constants.DEFAULT_FONT_SETTINGS.title_bold,
				separator = true,
				on_text = _("Title is now bold."),
				off_text = _("Title is now regular weight."),
			}),
			dialogItem({
				text_func = function()
					local key = sameFont() and "title_font" or "info_font"
					return T(_("Details font: %1"), fontName(fontSetting(plugin, key)))
				end,
				enabled_func = function()
					return not sameFont()
				end,
			}, function(on_change)
				plugin:showFontSelectionMenu("info_font", _("Details font"), on_change)
			end),
			dialogItem({
				text_func = function()
					return T(_("Details size: %1 pt"), fontSetting(plugin, "info_size"))
				end,
			}, function(on_change)
				plugin:showSizeSelectionMenu("info_size", _("Details font size"), 10, 20, 14, on_change)
			end),
			toggleItem(plugin, {
				key = "info_bold",
				text = _("Bold details"),
				default_on = Constants.DEFAULT_FONT_SETTINGS.info_bold,
				on_text = _("Information text is now bold."),
				off_text = _("Information text is now regular weight."),
			}),
			{
				text_func = function()
					return fontSetting(plugin, "info_color") == "black"
						and _("Details color: Black") or _("Details color: Dark gray")
				end,
				sub_item_table = {
					colorItem("dark_gray", _("Dark gray (subtle)"), _("Information text color set to dark gray.")),
					colorItem("black", _("Black (high contrast)"), _("Information text color set to black.")),
				},
			},
		},
	}
end

local function appearanceGroup(plugin)
	return {
		text = _("Appearance"),
		sub_item_table = {
			displayModeItem(plugin),
			listViewItem(plugin),
			gridViewItem(plugin),
			fontsItem(plugin),
			toggleItem(plugin, {
				key = "navigation_thumbnails",
				text = _("Thumbnails on navigation entries"),
				default_on = true,
				on_text = _("Thumbnails on navigation entries enabled.\n\nChanges apply on next catalog browse."),
				off_text = _("Thumbnails on navigation entries disabled.\n\nChanges apply on next catalog browse."),
			}),
		},
	}
end

local function coversGroup(plugin)
	local function stop()
		stopCoverPrefetch(plugin)
	end
	return {
		text = _("Covers"),
		sub_item_table = {
			toggleItem(plugin, {
				key = "prefer_large_covers",
				text = _("Prefer large covers"),
				on_text = _("High-quality cover source enabled.\n\nChanges apply on next catalog browse."),
				off_text = _("Fast thumbnail cover source enabled.\n\nChanges apply on next catalog browse."),
			}),
			toggleItem(plugin, {
				key = "cover_parallel_downloads",
				text = _("Parallel cover downloads"),
				default_on = true,
				after = stop,
				on_text = _("Parallel cover downloads enabled.\n\nSeveral covers are downloaded at once."),
				off_text = _("Parallel cover downloads disabled.\n\nCovers are downloaded one at a time."),
			}),
			toggleItem(plugin, {
				key = "cover_prefetch_enabled",
				text = _("Prefetch neighboring covers"),
				after = stop,
				timeout = 3,
				separator = true,
				on_text = _("Neighboring cover prefetch enabled.\n\nWhile idle in a cover view, cache covers for one neighboring page. Requires Cover Cache and Parallel Cover Downloads."),
				off_text = _("Neighboring cover prefetch disabled."),
			}),
			{
				text = _("Cover cache"),
				sub_item_table = {
					toggleItem(plugin, {
						key = "cover_cache_enabled",
						text = _("Enable cover cache"),
						default_on = true,
						after = stop,
						on_text = _("Cover cache enabled.\n\nPreviously downloaded covers can be reused."),
						off_text = _("Cover cache disabled.\n\nCovers will be fetched from the server each time."),
					}),
					dialogItem({
						text_func = function()
							return T(_("Cache size: %1 MB"),
								plugin:getSetting("cover_cache_max_mb") or Constants.COVER_CACHE.DEFAULT_MAX_MB)
						end,
					}, function(on_change)
						plugin:showCoverCacheSizeDialog(on_change)
					end),
					dialogItem({
						text_func = function()
							return T(_("Cache TTL: %1 min"),
								plugin:getSetting("cover_cache_ttl_minutes") or Constants.COVER_CACHE.DEFAULT_TTL_MINUTES)
						end,
						separator = true,
					}, function(on_change)
						plugin:showCoverCacheTTLDialog(on_change)
					end),
					{
						text = _("Clear cover cache"),
						callback = function()
							plugin:clearCoverCache()
						end,
					},
				},
			},
		},
	}
end

local function downloadsGroup(plugin)
	return {
		text = _("Downloads"),
		separator = true,
		sub_item_table = {
			toggleItem(plugin, {
				key = "save_book_description",
				text = _("Save catalog metadata with downloads"),
				default_on = true,
				on_text = _("The description, series and language a catalog gives will be saved with downloaded books."),
				off_text = _("Catalog metadata will no longer be saved with downloaded books."),
			}),
			toggleItem(plugin, {
				key = "show_downloaded_badge",
				text = _("Mark downloaded books"),
				default_on = true,
				on_text = _("Books that are on the device will be marked with ✓ in catalogs."),
				off_text = _("Books that are on the device will no longer be marked in catalogs."),
			}),
			dialogItem({
				text_func = function()
					local template = plugin:getSetting("download_folder_template")
					return T(_("Download subfolders: %1"),
						FolderTemplateDialog.label(type(template) == "string" and template or nil))
				end,
			}, function(on_change)
				plugin:showDownloadFolderTemplateDialog(on_change)
			end),
		},
	}
end

local function pageStreamingGroup(plugin)
	local LIMITS = Constants.STREAM_PREFETCH
	local function pagesAhead()
		local value = plugin:getSetting("stream_prefetch_pages")
		if type(value) ~= "number" or value ~= value then
			return LIMITS.DEFAULT_PAGES
		end
		return math.max(0, math.min(LIMITS.MAX_PAGES, math.floor(value)))
	end
	local choices = {}
	for pages = 0, LIMITS.MAX_PAGES do
		choices[#choices + 1] = {
			text = pages == 0 and _("Off") or T(N_("1 page", "%1 pages", pages), pages),
			radio = true,
			checked_func = function()
				return pagesAhead() == pages
			end,
			callback = function()
				plugin:saveSetting("stream_prefetch_pages", pages)
			end,
		}
	end
	return {
		text = _("Page streaming"),
		separator = true,
		sub_item_table = {
			{
				text_func = function()
					local pages = pagesAhead()
					return T(_("Pages loaded ahead: %1"), pages == 0 and _("off") or pages)
				end,
				sub_item_table = choices,
			},
			toggleItem(plugin, {
				key = "stream_prefetch_any",
				text = _("Load pages ahead on other servers"),
				enabled_func = function()
					return pagesAhead() > 0
				end,
				timeout = 6,
				on_text = _("Pages will be loaded ahead on every server. Some servers mark a page as read as soon as it is loaded, which can move your reading progress there."),
				off_text = _("Pages will be loaded ahead only from Kavita and Komga, and for DiViNa comics."),
			}),
		},
	}
end

local function updatesGroup(plugin)
	return {
		text = _("Updates"),
		sub_item_table = {
			{
				text = _("Check for updates"),
				callback = function()
					UpdateDialog.checkNow(plugin)
				end,
			},
			{
				text = _("Automatic update check (weekly)"),
				checked_func = function()
					return plugin:getSetting(UpdateDialog.AUTO_CHECK) ~= false
				end,
				callback = function()
					plugin:saveSetting(UpdateDialog.AUTO_CHECK, plugin:getSetting(UpdateDialog.AUTO_CHECK) == false)
				end,
			},
			{
				text = _("Roll back to previous version"),
				enabled_func = function()
					return UpdateDialog.hasBackup(plugin)
				end,
				callback = function()
					UpdateDialog.rollback(plugin)
				end,
			},
			{
				text = _("Allow updating a development install"),
				checked_func = function()
					return plugin:getSetting(UpdateDialog.ALLOW_DEV) == true
				end,
				callback = function()
					local allow = plugin:getSetting(UpdateDialog.ALLOW_DEV) ~= true
					plugin:saveSetting(UpdateDialog.ALLOW_DEV, allow)
					if allow then
						UIManager:show(InfoMessage:new {
							text = _("Updates will now replace a development install. A linked plugin folder is moved aside as the backup; the folder it points to is not changed."),
						})
					end
				end,
			},
		},
	}
end

local function developerGroup(plugin)
	return {
		text = _("Developer"),
		sub_item_table = {
			{
				text = _("Debug mode"),
				checked_func = function()
					return plugin.settings.debug_mode == true
				end,
				callback = function()
					plugin.settings.debug_mode = not plugin.settings.debug_mode
					plugin.opds_settings:saveSetting("settings", plugin.settings)
					plugin.opds_settings:flush()
					notify(plugin.settings.debug_mode and
						_("Debug mode enabled.\n\nDetailed logging is now active.") or
						_("Debug mode disabled.\n\nNormal logging restored."))
				end,
			},
		},
	}
end

local function aboutItem(plugin)
	return {
		text = T(_("About OPDS Plus v%1"), Version.VERSION),
		callback = function()
			UIManager:show(InfoMessage:new {
				text = T(_("OPDS Plus Plugin\nVersion: %1\n\nAn enhanced OPDS catalog browser with cover display support.\n\nFeatures:\n• List and Grid view modes\n• Customizable covers and fonts\n• Grid border options\n\nBased on KOReader's OPDS plugin"), Version.VERSION)
					.. "\n\n" .. UpdateDialog.lastCheckedText(plugin),
				timeout = 5,
			})
		end,
	}
end

function SettingsMenu.create(plugin)
	return {
		{
			text = _("Browse catalogs"),
			callback = function()
				plugin:onShowOPDSPlusCatalog()
			end,
		},
		{
			text = _("Settings"),
			sub_item_table = {
				catalogsGroup(plugin),
				appearanceGroup(plugin),
				coversGroup(plugin),
				downloadsGroup(plugin),
				pageStreamingGroup(plugin),
				updatesGroup(plugin),
				developerGroup(plugin),
				aboutItem(plugin),
			},
		},
	}
end

return SettingsMenu
