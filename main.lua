-- Before any other module of the plugin: some read translated text as they load
require("core.i18n").load()

local BD = require("ui/bidi")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local FeedCache = require("services.feed_cache")
local ImageLoader = require("services.image_loader")
local LocalLibrary = require("services.local_library_index")
local NetworkMgr = require("ui/network/manager")
local OPDSBrowser = require("ui.browser")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

-- Import constants
local Constants = require("models.constants")

-- Import settings manager
local Settings = require("config.settings")
local SettingsMenu = require("config.settings_menu")

-- Import settings dialogs
local SettingsDialogs = require("ui.dialogs.settings_dialogs")

-- Import state manager
local StateManager = require("core.state_manager")

-- Loaded now, so an update that replaces the files on disk never mixes them into this process
local UpdateDialog = require("ui.dialogs.update_dialog")

local OPDS = WidgetContainer:extend {
    name = "opdsplus",
    opds_settings_file = DataStorage:getSettingsDir() .. "/opdsplus.lua",
    -- Where the plugin saved the books it downloaded, see services/local_library_index.lua
    library_file = DataStorage:getSettingsDir() .. "/opdsplus_library.lua",
    settings = nil,
    servers = nil,
    downloads = nil,
}

function OPDS:init()
    -- Initialize settings
    local settings_manager = Settings:new(self.opds_settings_file)
    self.settings_manager = settings_manager
    self.opds_settings = settings_manager.storage
    self.settings = settings_manager.data

    -- Initialize defaults
    settings_manager:initializeDefaults()
    LocalLibrary.open(self.library_file)

    if settings_manager.is_first_run then
        self.updated = true -- first run, force flush
    end

    -- Initialize state manager singleton
    StateManager.getInstance(self)

    -- Load servers, downloads, and pending syncs
    self.servers = self.opds_settings:readSetting("servers", Constants.DEFAULT_SERVERS)
    self.downloads = self.opds_settings:readSetting("downloads", {})
    self.pending_syncs = self.opds_settings:readSetting("pending_syncs", {})
    -- Feeds pinned to the root list, see core/pin_manager.lua
    self.pinned_feeds = self.opds_settings:readSetting("pinned_feeds", {})

    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)

    local ok, err = pcall(UpdateDialog.cleanupLeftovers, self)
    if not ok then
        logger.warn("OPDS+ OTA: cleanup raised", err)
    end
end

function OPDS:getCoverHeightRatio()
    return self.settings.cover_height_ratio or Constants.DEFAULT_COVER_HEIGHT_RATIO
end

function OPDS:setCoverHeightRatio(ratio, preset_name)
    self.settings.cover_height_ratio = ratio
    self.settings.cover_size_preset = preset_name or "Custom"
    self.opds_settings:saveSetting("settings", self.settings)
    self.opds_settings:flush()
end

function OPDS:getCurrentPresetName()
    return self.settings.cover_size_preset or "Regular"
end

function OPDS:saveSetting(key, value)
    self.settings[key] = value
    self.opds_settings:saveSetting("settings", self.settings)
    self.opds_settings:flush()
end

function OPDS:getSetting(key)
    if self.settings[key] ~= nil then
        return self.settings[key]
    end
    return Constants.DEFAULT_FONT_SETTINGS[key]
end

function OPDS:getAvailableFonts()
    local fonts = {}

    -- Add KOReader's built-in UI fonts first
    table.insert(fonts, { name = _("Default UI (Noto Sans)"), value = "smallinfofont" })
    table.insert(fonts, { name = _("Alternative UI"), value = "infofont" })

    -- Scan font directories for available fonts
    local font_dirs = {
        "./fonts", -- KOReader's font directory
    }

    -- Add user's font directory if it exists
    local user_font_dir = DataStorage:getDataDir() .. "/fonts"
    if lfs.attributes(user_font_dir, "mode") == "directory" then
        table.insert(font_dirs, user_font_dir)
    end

    local font_extensions = {
        [".ttf"] = true,
        [".otf"] = true,
        [".ttc"] = true,
    }

    -- Scan directories for font files
    local seen_fonts = {}
    for i, font_dir in ipairs(font_dirs) do
        if lfs.attributes(font_dir, "mode") == "directory" then
            for entry in lfs.dir(font_dir) do
                if entry ~= "." and entry ~= ".." then
                    local path = font_dir .. "/" .. entry
                    local mode = lfs.attributes(path, "mode")

                    -- Check if it's a font file
                    if mode == "file" then
                        local ext = entry:match("%.([^.]+)$")
                        if ext then
                            ext = "." .. ext:lower()
                            if font_extensions[ext] then
                                local font_name = entry:match("^(.+)%.")
                                if font_name and not seen_fonts[font_name] then
                                    seen_fonts[font_name] = true
                                    local display_name = font_name:gsub("%-", " "):gsub("_", " ")
                                    table.insert(fonts, {
                                        name = display_name,
                                        value = font_name,
                                    })
                                end
                            end
                        end
                        -- Also check subdirectories
                    elseif mode == "directory" then
                        local subdir_path = path
                        for subentry in lfs.dir(subdir_path) do
                            if subentry ~= "." and subentry ~= ".." then
                                local subpath = subdir_path .. "/" .. subentry
                                if lfs.attributes(subpath, "mode") == "file" then
                                    local ext = subentry:match("%.([^.]+)$")
                                    if ext then
                                        ext = "." .. ext:lower()
                                        if font_extensions[ext] then
                                            local font_name = subentry:match("^(.+)%.")
                                            if font_name and not seen_fonts[font_name] then
                                                seen_fonts[font_name] = true
                                                local display_name = font_name:gsub("%-", " "):gsub("_", " ")
                                                table.insert(fonts, {
                                                    name = display_name,
                                                    value = font_name,
                                                })
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- Sort alphabetically by display name
    table.sort(fonts, function(a, b) return a.name < b.name end)

    return fonts
end

function OPDS:onDispatcherRegisterActions()
    Dispatcher:registerAction("opdsplus_show_catalog",
        { category = "none", event = "ShowOPDSPlusCatalog", title = _("OPDS Plus Catalog"), filemanager = true, }
    )

    Dispatcher:registerAction("opdsplus_sync_all",
        { category = "none", event = "StartOPDSSyncAllCatalogs", title = _("OPDS Plus: Sync all catalogs"), filemanager = true, }
    )

    Dispatcher:registerAction("opdsplus_force_sync_all",
        { category = "none", event = "StartOPDSForceSyncAllCatalogs", title = _("OPDS Plus: Force sync all catalogs"), filemanager = true, }
    )
end

function OPDS:_createBrowserInstance()
    return OPDSBrowser:new {
        servers = self.servers,
        downloads = self.downloads,
        settings = self.settings,
        pending_syncs = self.pending_syncs,
        pinned_feeds = self.pinned_feeds,
        title = _("OPDS Plus Catalog"),
        is_popout = false,
        is_borderless = true,
        title_bar_fm_style = true,
        show_covers = true,
        _manager = self,
        file_downloaded_callback = function(file)
            self:showFileDownloadedDialog(file)
        end,
        close_callback = function()
            if self.opds_browser.download_list then
                self.opds_browser.download_list.close_callback()
            end
            UIManager:close(self.opds_browser)
            self.opds_browser = nil
            LocalLibrary.flush()
            if self.last_downloaded_file then
                if self.ui.file_chooser then
                    local pathname = util.splitFilePathName(self.last_downloaded_file)
                    self.ui.file_chooser:changeToPath(pathname, self.last_downloaded_file)
                end
                self.last_downloaded_file = nil
            end
        end,
    }
end

function OPDS:_startSyncFromDispatcher(force_sync)
    if UpdateDialog.restartGate() then
        return
    end
    NetworkMgr:runWhenConnected(function()
        -- Syncing overwrites the browser's catalog credentials, so never reuse the browser the user may have open.
        -- This one is not shown and is not kept in self.opds_browser, which is only for the visible browser.
        local browser = self:_createBrowserInstance()
        browser.sync_force = force_sync
        browser:checkSyncDownload()
    end)
end

function OPDS:onStartOPDSSyncAllCatalogs()
    self:_startSyncFromDispatcher(false)
end

function OPDS:onStartOPDSForceSyncAllCatalogs()
    self:_startSyncFromDispatcher(true)
end

function OPDS:addToMainMenu(menu_items)
    if not self.ui.document then -- FileManager menu only
        menu_items.opdsplus = {
            text = _("OPDS Plus Catalog"),
            sub_item_table = SettingsMenu.create(self)
        }
    end
end

function OPDS:showCoverSizeMenu(on_change)
    SettingsDialogs.showCoverSizeMenu(self, on_change)
end

function OPDS:showCustomSizeDialog()
    SettingsDialogs.showCustomSizeDialog(self)
end

function OPDS:showFontSelectionMenu(setting_key, title, on_change)
    SettingsDialogs.showFontSelectionMenu(self, setting_key, title, on_change)
end

function OPDS:showSizeSelectionMenu(setting_key, title, min_size, max_size, default_size, on_change)
    SettingsDialogs.showSizeSelectionMenu(self, setting_key, title, min_size, max_size, default_size, on_change)
end

function OPDS:showGridLayoutMenu(on_change)
    SettingsDialogs.showGridLayoutMenu(self, on_change)
end

function OPDS:showGridColumnsMenu()
    SettingsDialogs.showGridColumnsMenu(self)
end

function OPDS:showGridBorderMenu(on_change)
    SettingsDialogs.showGridBorderMenu(self, on_change)
end

function OPDS:showGridBorderSizeMenu()
    SettingsDialogs.showGridBorderSizeMenu(self)
end

function OPDS:showGridBorderColorMenu()
    SettingsDialogs.showGridBorderColorMenu(self)
end

function OPDS:showCoverCacheSizeDialog(on_change)
    SettingsDialogs.showCoverCacheSizeDialog(self, on_change)
end

function OPDS:showCoverCacheTTLDialog(on_change)
    SettingsDialogs.showCoverCacheTTLDialog(self, on_change)
end

function OPDS:showDownloadFolderTemplateDialog(on_change)
    SettingsDialogs.showDownloadFolderTemplateDialog(self, on_change)
end

function OPDS:clearCoverCache()
    SettingsDialogs.clearCoverCache()
end

function OPDS:showFeedCacheSizeDialog(on_change)
    SettingsDialogs.showFeedCacheSizeDialog(self, on_change)
end

function OPDS:clearFeedCache(quiet)
    SettingsDialogs.clearFeedCache(quiet)
end

function OPDS:onShowOPDSPlusCatalog()
    if UpdateDialog.restartGate() then
        return
    end
    self.opds_browser = self:_createBrowserInstance()
    UIManager:show(self.opds_browser)
    self.opds_browser:openDefaultCatalog()
    self.opds_browser:offerStockImport()
    UpdateDialog.scheduleAutoCheck(self)
end

function OPDS:showFileDownloadedDialog(file)
    self.last_downloaded_file = file
    UIManager:show(ConfirmBox:new {
        text = T(_("File saved to:\n%1\nWould you like to read the downloaded book now?"), BD.filepath(file)),
        ok_text = _("Read now"),
        ok_callback = function()
            self:openDownloadedBook(file)
        end,
    })
end

--- Closes the catalog and opens a book that is on the device
function OPDS:openDownloadedBook(file)
    self.last_downloaded_file = nil
    if self.opds_browser then
        self.opds_browser.close_callback()
    end
    if self.ui.document then
        self.ui:switchDocument(file)
    else
        self.ui:openFile(file)
    end
end

function OPDS:onFlushSettings()
    if self.updated then
        self.opds_settings:flush()
        self.updated = nil
    end
    LocalLibrary.flush()
end

function OPDS:onSuspend()
    UpdateDialog.cancelCheck()
end

function OPDS:onCloseWidget()
    UpdateDialog.cancelCheck()
end

-- Called by KOReader's plugin manager for "Delete plugin and settings". Downloaded books are left alone.
-- The plugin folder may already be gone when this runs, so it must not load any modules lazily.
function OPDS:deletePluginSettings()
    UpdateDialog.cancelCheck()
    self.settings_manager:delete()
    LocalLibrary.delete()
    -- Before the covers: both live under cache/opds_plus, which is removed once it is empty.
    FeedCache.purge()
    ImageLoader.purgeCache()
    self.updated = nil
end

return OPDS
