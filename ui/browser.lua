local BD = require("ui/bidi")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = ffiUtil.template

-- Import the custom cover menu for displaying book covers
local OPDSCoverMenu = require("ui.menus.cover_menu")

-- Import constants and utilities
local Constants = require("models.constants")

-- Import the OPDS menu builder
local OPDSMenuBuilder = require("ui.dialogs.menu_builder")

-- Import the download manager
local DownloadManager = require("core.download_manager")
local DownloadDialogBuilder = require("ui.dialogs.download_builder")
local BatchDownload = require("ui.batch_download")

-- Import the book info dialog
local BookInfoDialog = require("ui.dialogs.book_info_dialog")

-- Import the feed fetcher
local FeedFetcher = require("core.feed_fetcher")

-- Import the HTTP client
local HttpClient = require("services.http_client")
local CatalogLoader = require("services.catalog_loader")
local CoverLoader = require("services.cover_loader")
local FeedCopies = require("ui.feed_copies")
local SearchAll = require("ui.search_all")

-- Import the catalog manager
local CatalogManager = require("core.catalog_manager")
local PinManager = require("core.pin_manager")
local PinDialog = require("ui.dialogs.pin_dialog")
local StockImport = require("core.stock_import")
local StockImportDialog = require("ui.dialogs.stock_import_dialog")

-- Import the catalog utilities
local CatalogUtils = require("utils.catalog_utils")
local RequestHeaders = require("utils.request_headers")

-- Import the navigation handler
local NavigationHandler = require("core.navigation_handler")

-- Import the browser context factory
local BrowserContext = require("core.browser_context")

-- Import the sync manager
local SyncManager = require("core.sync_manager")

-- Import the state manager
local StateManager = require("core.state_manager")

-- Import the debug utility
local Debug = require("utils.debug")

-- Changed from Menu:extend to OPDSCoverMenu:extend to support cover images
local OPDSBrowser = OPDSCoverMenu:extend {
    catalog_type             = Constants.CATALOG_TYPE,
    search_type              = Constants.SEARCH_TYPE,
    search_template_type     = Constants.SEARCH_TEMPLATE_TYPE,
    acquisition_rel          = Constants.ACQUISITION_REL,
    borrow_rel               = Constants.BORROW_REL,
    stream_rel               = Constants.STREAM_REL,
    facet_rel                = Constants.FACET_REL,
    catalog_rel              = Constants.CATALOG_REL,
    image_rel                = Constants.IMAGE_REL,
    thumbnail_rel            = Constants.THUMBNAIL_REL,

    root_catalog_title       = nil,
    root_catalog_username    = nil,
    root_catalog_password    = nil,
    facet_groups             = nil,

    title_shrink_font_to_fit = true,
}

function OPDSBrowser:init()
    self:cancelCatalogLoad()
    FeedCopies.stop(self)
    self.selection = nil
    self.offline_copy = nil
    self._federated = nil
    -- Every browser shares the same live list of catalogs, which holds their custom HTTP headers
    HttpClient.setCatalogs(self.servers)
    self.item_table = self:genItemTableFromRoot()
    self.catalog_title = nil
    self.title_bar_left_icon = Constants.ICONS.MENU
    self.onLeftButtonTap = function()
        self:showOPDSMenu()
    end

    self.title_bar_right_icon = nil
    self.facet_groups = nil
    OPDSCoverMenu.init(self)

    -- Menu maps the back key to Close; walk up the catalog instead, and leave Home to close.
    if Device:hasKeys() then
        self.key_events.Back = { { Device.input.group.Back } }
        self.key_events.Close = { { "Home" } }
    end
end

function OPDSBrowser:onBack()
    if self.selection then
        BatchDownload.finish(self)
        return true
    end
    if self.paths and #self.paths > 0 then
        return self:onReturn()
    end
    return self:onClose()
end

function OPDSBrowser:_debugLog(...)
    Debug.log("Browser:", ...)
end

function OPDSBrowser:toggleViewMode()
    self:cancelCatalogLoad()
    -- Get current mode using StateManager
    local state = StateManager.getInstance()
    local current_mode = state:getDisplayMode()

    -- Toggle to opposite mode
    local new_mode = (current_mode == "list") and "grid" or "list"

    -- Save new mode via StateManager (handles persistence)
    state:setDisplayMode(new_mode)

    self:_debugLog("Toggling view mode from", current_mode, "to", new_mode)

    -- Show notification
    local mode_text = new_mode == "grid" and _("Grid View") or _("List View")
    UIManager:show(InfoMessage:new {
        text = T(_("Switched to %1"), mode_text),
        timeout = 1,
    })

    -- The views hold a different number of items per page, so remember the item, not the page.
    local itemnumber = self:getFocusedItemNumber()

    self:switchItemTable(self.catalog_title, self.item_table, itemnumber)

    -- switchItemTable paged with the old view's perpage and focused the first item.
    local page = self:getPageNumber(itemnumber)
    local select_number = itemnumber - ((page - 1) * self.perpage)
    if page ~= self.page or select_number ~= 1 then
        self.page = page
        self:updateItems(select_number)
    end
end

--- Number of the item that has to stay on screen when the view changes.
-- Menu only refocuses on devices with a D-pad, and every plain (cover-less) page adds the title bar rows to
-- self.selected. Without a D-pad that makes it point at an arbitrary item, so use the first item of the page.
function OPDSBrowser:getFocusedItemNumber()
    local selected = self.selected
    local first_of_page = ((self.page or 1) - 1) * (self.perpage or 0) + 1
    if not Device:hasDPad() or not selected or not self.perpage then
        return first_of_page
    end
    local columns = (self.layout and self.layout[1]) and #self.layout[1] or 1
    local in_page = ((selected.y - 1) * columns) + selected.x
    return ((self.page - 1) * self.perpage) + in_page
end

function OPDSBrowser:showOPDSMenu()
    local dialog = OPDSMenuBuilder.buildOPDSMenu(self)
    UIManager:show(dialog)
end

-- Shows facet menu for OPDS catalogs with facets/search support
function OPDSBrowser:showFacetMenu()
    local catalog_url = self.paths[#self.paths].url
    local has_covers = OPDSMenuBuilder.hasCovers(self.item_table)

    local dialog = OPDSMenuBuilder.buildFacetMenu(self, catalog_url, has_covers)
    UIManager:show(dialog)
end

-- Shows menu for catalogs without facets but with covers (for view toggle)
function OPDSBrowser:showCatalogMenu()
    local catalog_url = self.paths[#self.paths].url
    local has_covers = OPDSMenuBuilder.hasCovers(self.item_table)

    local dialog = OPDSMenuBuilder.buildCatalogMenu(self, catalog_url, has_covers)
    UIManager:show(dialog)
end

function OPDSBrowser:genItemTableFromRoot()
    return CatalogManager.genItemTableFromRoot(self.servers, self.downloads, _, self:pins())
end

--- The pinned feeds, a list that is saved with the settings
function OPDSBrowser:pins()
    if not self.pinned_feeds then
        self.pinned_feeds = {}
    end
    return self.pinned_feeds
end

local function atRoot(browser)
    return not browser.paths or #browser.paths == 0
end

--- Show the root list again after it changed, with the entry at `itemnumber` in focus (-1: stay on the page)
function OPDSBrowser:refreshRoot(itemnumber)
    if atRoot(self) then
        self.item_table = self:genItemTableFromRoot()
        self:switchItemTable(nil, self.item_table, itemnumber or -1)
    end
    StateManager.getInstance():markDirty()
end

function OPDSBrowser:addEditCatalog(item)
    local dialog = OPDSMenuBuilder.buildCatalogEditDialog(self, item)
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function OPDSBrowser:addSubCatalog(item_url)
    local dialog = OPDSMenuBuilder.buildSubCatalogDialog(self, item_url)
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function OPDSBrowser:editCatalogFromInput(fields, item, no_refresh)
    local old_server = item and item.kind == "catalog" and self.servers[item.server_idx]
    local linked = old_server and PinManager.pinsOf(self.servers, self:pins(), old_server)
    -- Inside a catalog the page shown is not the root list: the root list is rebuilt when it is shown again
    local __, itemnumber, should_refresh, server_idx = CatalogManager.editCatalogFromInput(
        self.servers, atRoot(self) and self.item_table or nil, fields, item, no_refresh)
    if not server_idx then return end
    if old_server then
        FeedCopies.forgetCatalog(old_server, self.servers[server_idx])
        PinManager.link(linked, self.servers[server_idx])
    end

    if should_refresh and atRoot(self) then
        self:refreshRoot(itemnumber)
    else
        StateManager.getInstance():markDirty()
    end
end

function OPDSBrowser:deleteCatalog(item)
    if item.kind ~= "catalog" or not self.servers[item.server_idx] then return end
    FeedCopies.forgetCatalog(self.servers[item.server_idx])
    CatalogManager.deleteCatalog(self.servers, nil, item)
    -- Its pins stay, marked as broken
    self:refreshRoot(-1)
end

--- Show the catalogs of KOReader's OPDS plugin that OPDS Plus does not have, to import them
function OPDSBrowser:showStockImport()
    StockImportDialog.show(self)
end

--- Offer that import once, when the catalog is opened
function OPDSBrowser:offerStockImport()
    StockImportDialog.offer(self)
end

--- Add the new catalogs of a plan of core/stock_import.lua, or make the list that of KOReader's plugin
-- @return number How many catalogs were added (a merge)
function OPDSBrowser:applyStockImport(plan, replace)
    local added = 0
    if replace then
        for __, server in ipairs(StockImport.replace(self.servers, plan)) do
            FeedCopies.forgetCatalog(server)
        end
    else
        added = StockImport.merge(self.servers, plan)
    end
    -- Its pins stay, marked as broken, as when a catalog is deleted
    self:refreshRoot(-1)
    return added
end

function OPDSBrowser:fetchFeed(item_url, headers_only)
    return FeedFetcher.fetchFeed(item_url, headers_only,
        self.root_catalog_username, self.root_catalog_password, nil, nil, self.root_catalog_url or false)
end

function OPDSBrowser:parseFeed(item_url)
    return FeedFetcher.parseFeed(item_url,
        self.root_catalog_username, self.root_catalog_password,
        function(...) self:_debugLog(...) end, nil, self.root_catalog_url or false)
end

function OPDSBrowser:getServerFileName(item_url, filetype)
    return FeedFetcher.getServerFileName(item_url, filetype,
        self.root_catalog_username, self.root_catalog_password, self.root_catalog_url or false)
end

function OPDSBrowser:getSearchTemplate(osd_url)
    return FeedFetcher.getSearchTemplate(osd_url, self.search_template_type,
        self.root_catalog_username, self.root_catalog_password,
        function(...) self:_debugLog(...) end, nil, self.root_catalog_url or false)
end

function OPDSBrowser:genItemTableFromURL(item_url)
    return FeedFetcher.genItemTableFromURL(item_url,
        self.root_catalog_username, self.root_catalog_password,
        function(...) self:_debugLog(...) end,
        function(catalog, catalog_url)
            return self:genItemTableFromCatalog(catalog, catalog_url)
        end, nil, self.root_catalog_url or false)
end

function OPDSBrowser:genItemTableFromCatalog(catalog, item_url)
    local context = BrowserContext.fromBrowser(self)

    local item_table, facet_groups, search_url = NavigationHandler.genItemTableFromCatalog(
        catalog, item_url, context,
        function(...) self:_debugLog(...) end)

    self.facet_groups = facet_groups
    self.search_url = search_url

    return item_table
end

function OPDSBrowser:cancelCatalogLoad()
    self._catalog_generation = (self._catalog_generation or 0) + 1
    local job = self._catalog_job
    self._catalog_job = nil
    if job and job.worker then job.worker:cancel() end
end

function OPDSBrowser:onCloseWidget()
    self:cancelCatalogLoad()
    FeedCopies.stop(self)
    BatchDownload.finish(self, true)
    return OPDSCoverMenu.onCloseWidget(self)
end

function OPDSBrowser:loadCatalog(item_url, context, callback)
    self:cancelCatalogLoad()
    CoverLoader.stopPrefetch(self)
    local job = {}
    self._catalog_job = job
    job.worker = CatalogLoader.start(item_url, context, function(packet, cancelled)
        if self._catalog_job ~= job then return end
        self._catalog_job = nil
        callback(packet, cancelled)
    end)
    return true
end

--- The catalog whose pages are browsed: its credentials, download options and whether its pages are saved
function OPDSBrowser:setRootCatalog(root)
    self.root_catalog_title = root.text
    self.root_catalog_url = root.url
    self.root_catalog_username = root.username
    self.root_catalog_password = root.password
    self.root_catalog_raw_names = root.raw_names
    self.root_catalog_stream_sync = root.stream_sync
    self.root_catalog_folder_template = root.folder_template
    self.root_catalog_headers = root.headers
    self.root_catalog_cache_offline = root.cache_offline
end

local function withOptions(options, extra)
    local copy = {}
    for name, value in pairs(options) do copy[name] = value end
    for name, value in pairs(extra) do copy[name] = value end
    return copy
end

--- Show a catalog page instead of the current one.
-- @param options table|nil context (to load with), paths (to restore), root (catalog entry of the root list
-- opened), title, search (search results: never saved), online (leave the saved copy out), refresh (show
-- the page again from its updated saved copy)
function OPDSBrowser:updateCatalog(item_url, paths_updated, options)
    options = options or {}
    local context = options.context or BrowserContext.fromBrowser(self)
    if options.search then context.feed_cache = nil end
    BatchDownload.finish(self)
    local mode = options.refresh and "saved" or FeedCopies.mode(self, item_url, context, options.online)
    if mode == "connect" then
        self:cancelCatalogLoad()
        local generation = self._catalog_generation
        NetworkMgr:runWhenConnected(function()
            if self._catalog_generation ~= generation then return end
            self:updateCatalog(item_url, paths_updated, withOptions(options, { context = context, online = true }))
        end)
        return true
    end
    return self:loadCatalog(item_url, FeedCopies.contextFor(mode, context), function(packet)
        local empty = packet and #packet.items == 0 and not packet.facets and not packet.search
        -- A saved copy that has gone, or shows nothing (the server may have more now), is not shown
        if packet and (packet.missing_copy or (empty and mode == "saved")) then
            if not options.refresh then
                self:updateCatalog(item_url, paths_updated, withOptions(options, { context = context, online = true }))
            end
            return
        end
        if not packet or empty then return end
        if options.paths then self.paths = options.paths end
        if options.root then self:setRootCatalog(options.root) end
        self.catalog_title = options.title or self.catalog_title
        self.offline_copy = FeedCopies.isOffline(mode, packet) or nil
        if NavigationHandler.applyCatalog(packet.items, packet.facets, packet.search, item_url, self, paths_updated,
                options.search and { search = true } or nil) then
            if mode == "saved" then FeedCopies.watch(self, item_url, context, packet.items, options.refresh) end
        end
    end)
end

--- Load the next page of the catalog and append its entries.
-- @param done function|nil done(appended, cancelled)
-- @param interactive boolean|nil The reader turned the page: without Wi-Fi and a saved copy, ask for Wi-Fi
-- @param online boolean|nil Leave the saved copy out (it has gone)
function OPDSBrowser:appendCatalog(item_url, done, interactive, online)
    local context = BrowserContext.fromBrowser(self)
    local path = self.paths and self.paths[#self.paths]
    if path and path.search then context.feed_cache = nil end
    local mode = FeedCopies.mode(self, item_url, context, online)
    if mode == "connect" then
        if not interactive then
            if done then done(false, true) end
            return false
        end
        self:cancelCatalogLoad()
        local generation = self._catalog_generation
        NetworkMgr:runWhenConnected(function()
            if self._catalog_generation ~= generation then return end
            self:appendCatalog(item_url, done, interactive, true)
        end)
        return true
    end
    return self:loadCatalog(item_url, FeedCopies.contextFor(mode, context), function(packet, cancelled)
        if packet and (packet.missing_copy or (mode == "saved" and #packet.items == 0)) then
            return self:appendCatalog(item_url, done, interactive, true)
        end
        if packet and FeedCopies.isOffline(mode, packet) then self.offline_copy = true end
        local appended = packet and NavigationHandler.appendItems(packet.items, self, self:getFocusedItemNumber())
        if appended and mode == "saved" then FeedCopies.watch(self, item_url, context, packet.items) end
        if done then done(appended == true, cancelled) end
    end)
end

function OPDSBrowser:searchCatalog(item_url)
    local dialog = OPDSMenuBuilder.buildSearchDialog(self, item_url)
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Shows dialog to download / stream a book
function OPDSBrowser:showDownloads(item)
    -- luacheck: ignore filename_orig
    local filename, filename_orig = self:getFileName(item)

    local function createTitle(path, file)
        return T(_("Download folder:\n%1\n\nDownload filename:\n%2\n\nDownload file type:"),
            BD.dirpath(path), file or _("<server filename>"))
    end

    self.download_dialog = DownloadDialogBuilder.buildDownloadDialog(self, item, filename, createTitle)
    UIManager:show(self.download_dialog)
end

-- Returns user selected or last opened folder
function OPDSBrowser:getCurrentDownloadDir()
    return DownloadManager.getCurrentDownloadDir(self)
end

function OPDSBrowser:getLocalDownloadPath(filename, filetype, remote_url, item)
    return DownloadManager.getLocalDownloadPath(self, filename, filetype, remote_url, item)
end

-- Menu action on item tap (Download a book / Show subcatalog / Search in catalog)
function OPDSBrowser:onMenuSelect(item)
    self:cancelCatalogLoad()
    if self.selection then
        BatchDownload.toggle(self, item)
        return true
    end
    if item.acquisitions then
        for i = #item.acquisitions, 1, -1 do
            if item.acquisitions[i].href and not item.acquisitions[i].type then
                table.remove(item.acquisitions, i)
            end
        end
    end
    if item.acquisitions and item.acquisitions[1] then -- book
        logger.dbg("Downloads available:", item)
        -- Show book info dialog first, allowing user to see details before downloading
        local book_info_dialog = BookInfoDialog.build(self, item)
        UIManager:show(book_info_dialog)
    else                         -- catalog or Search item
        if item.kind == "federated" and self._federated then
            SearchAll.open(self, item)
            return true
        end
        if atRoot(self) and item.kind == "downloads" then
            if #self.downloads > 0 then
                self:showDownloadList()
            end
            return true
        end
        if atRoot(self) and item.kind == "pin" then
            self:openPin(item)
            return true
        end
        self:openCatalog(item)
    end
    return true
end

--- The context to load a catalog's pages with: its credentials, sent only to its own server, and its
-- saved copies
-- @param root table Root list entry of the catalog (CatalogUtils.buildRootEntry)
function OPDSBrowser:rootContext(root)
    local context = BrowserContext.fromBrowser(self)
    context.username, context.password = root.username, root.password
    context.basic_auth_origin = RequestHeaders.originKey(root.url) or false
    context.feed_cache = BrowserContext.feedCache(self.settings, root)
    return context
end

--- Ask for terms and search all the catalogs at once
function OPDSBrowser:searchAllCatalogs()
    SearchAll.ask(self)
end

--- Open a pinned feed of the root list, as a page of its catalog
function OPDSBrowser:openPin(item)
    local pins = self:pins()
    local pin = pins[item.pin_idx]
    if not pin then return end
    local parent = PinManager.parentOf(self.servers, pin)
    if not parent then
        PinDialog.confirmUnpin(pins, pin, _("The catalog of this pinned feed was removed. Unpin it?"), function()
            self:refreshRoot(-1)
        end)
        return
    end
    local root = CatalogUtils.buildRootEntry(parent)
    self:updateCatalog(pin.url, false, {
        context = self:rootContext(root),
        title = pin.title,
        root = root,
    })
end

--- Whether the feed shown can be pinned to the root list: a page of a catalog, but not search results
function OPDSBrowser:canPinFeed()
    local path = self.paths and self.paths[#self.paths]
    return path ~= nil and not path.search and self.root_catalog_url ~= nil
end

--- Ask for a name and pin a feed of the catalog browsed to the root list
function OPDSBrowser:pinFeed(feed_url, title)
    local parent = PinManager.parentOf(self.servers, {
        catalog = self.root_catalog_url,
        catalog_title = self.root_catalog_title,
    })
    if not parent then return end
    PinDialog.pin(self:pins(), feed_url, title, parent, function()
        StateManager.getInstance():markDirty()
    end)
end

--- Rename, unpin or move a pinned feed of the root list
function OPDSBrowser:showPinDialog(item)
    local pins = self:pins()
    local pin = pins[item.pin_idx]
    if not pin then return end
    PinDialog.showActions(pins, pin, function(position)
        -- Downloads comes before the pins
        self:refreshRoot(position and position + 1 or -1)
    end)
end

--- Show the entries of a catalog, or ask for the terms of a search item.
-- An item of the root list also sets the credentials used for everything below it.
function OPDSBrowser:openCatalog(item)
    if item.authentication then
        return self:loadCatalog(item.authentication.url, { authentication = item.authentication }, function() end)
    end
    self:cancelCatalogLoad()
    local generation = self._catalog_generation
    local root = #self.paths == 0
    local context = root and self:rootContext(item) or BrowserContext.fromBrowser(self)
    if item.searchable then
        NetworkMgr:runWhenConnected(function()
            if self._catalog_generation ~= generation then return end
            if root then self:setRootCatalog(item) end
            self:searchCatalog(item.url)
        end)
        return
    end
    -- Without Wi-Fi, updateCatalog shows the saved copy, or asks for Wi-Fi first
    self:updateCatalog(item.url, false, {
        context = context,
        title = item.text or self.catalog_title or self.root_catalog_title,
        root = root and item or nil,
    })
end

--- Open the catalog chosen as default in the settings, if any.
-- It opens on top of the root list, so Back returns to the list of catalogs.
function OPDSBrowser:openDefaultCatalog()
    if #self.paths > 0 then return end
    local server = CatalogManager.findDefaultCatalog(self.servers)
    if server then
        self:openCatalog(CatalogUtils.buildRootEntry(server))
    end
end

-- Menu action on item long-press: select books or pin a feed in a catalog; on the root list, edit / delete
-- a catalog or rename / move / unpin a pinned feed
function OPDSBrowser:onMenuHold(item)
    if #self.paths > 0 then
        if BatchDownload.isBook(item) then
            if self.selection then
                BatchDownload.toggle(self, item)
            else
                BatchDownload.start(self, item)
            end
        elseif not self.selection and item.url and not item.authentication then
            self:pinFeed(item.url, item.text)
        end
        return true
    end
    if item.kind == "pin" then
        self:showPinDialog(item)
        return true
    end
    if item.kind ~= "catalog" then return true end -- Downloads item
    local dialog
    dialog = ButtonDialog:new {
        title = item.text,
        title_align = "center",
        buttons = {
            {
                {
                    text = _("Force sync"),
                    callback = function()
                        UIManager:close(dialog)
                        NetworkMgr:runWhenConnected(function()
                            self.sync_force = true
                            self:checkSyncDownload(item.server_idx)
                        end)
                    end,
                },
                {
                    text = _("Sync"),
                    callback = function()
                        UIManager:close(dialog)
                        NetworkMgr:runWhenConnected(function()
                            self.sync_force = false
                            self:checkSyncDownload(item.server_idx)
                        end)
                    end,
                },
            },
            {},
            {
                {
                    text = _("Delete"),
                    callback = function()
                        UIManager:show(ConfirmBox:new {
                            text = _("Delete OPDS catalog?"),
                            ok_text = _("Delete"),
                            ok_callback = function()
                                UIManager:close(dialog)
                                self:deleteCatalog(item)
                            end,
                        })
                    end,
                },
                {
                    text = _("Edit"),
                    callback = function()
                        UIManager:close(dialog)
                        self:addEditCatalog(item)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    return true
end

-- Menu action on return-arrow tap (go to one-level upper catalog)
function OPDSBrowser:onReturn()
    if self.selection then
        BatchDownload.finish(self)
        return true
    end
    if self._catalog_job then
        self:cancelCatalogLoad()
        return true
    end
    local path = self.paths[#self.paths - 1]
    if path and path.federated and self._federated then
        -- The list of results of Search all catalogs is kept in memory
        SearchAll.show(self, self._federated, self._federated.focus)
    elseif path then
        local paths = {}
        for index = 1, #self.paths - 1 do paths[index] = self.paths[index] end
        self:updateCatalog(path.url, true, { paths = paths, title = path.title, search = path.search })
    else
        -- return to root path, we simply reinit opdsbrowser
        self:init()
    end
    return true
end

-- Menu action on return-arrow long-press (return to root path)
function OPDSBrowser:onHoldReturn()
    self:init()
    return true
end

-- Fetch feed pages sequentially until the requested display page has room ahead.
-- `interactive`: the reader asked for the pages, so a page with no saved copy asks for Wi-Fi when it is off.
function OPDSBrowser:fetchAhead(page, done, interactive)
    page = page or self.page
    local hrefs = self.item_table.hrefs
    if page + 2 > self.page_num and hrefs and hrefs.next then
        self:appendCatalog(hrefs.next, function(appended, cancelled)
            if appended then
                self:fetchAhead(page, done, interactive)
            elseif done then
                done(not cancelled)
            end
        end, interactive)
    elseif done then
        done(true)
    end
end

-- Menu action on next-page chevron tap (request and show more catalog entries)
function OPDSBrowser:onNextPage(fill_only)
    self:cancelCatalogLoad()
    self:fetchAhead(nil, function(proceed)
        if proceed and not fill_only then OPDSCoverMenu.onNextPage(self) end
    end, not fill_only)
    return true
end

-- The last-page chevron and the page number dialog land on the last page fetched so far. Fetch ahead
-- for them too, or the next-page chevron stays disabled and the rest of the feed is out of reach.
function OPDSBrowser:onGotoPage(page)
    self:cancelCatalogLoad()
    if page >= self.page_num then
        self:fetchAhead(page, function(proceed)
            if proceed then OPDSCoverMenu.onGotoPage(self, page) end
        end, true)
        return true
    end
    return OPDSCoverMenu.onGotoPage(self, page)
end

function OPDSBrowser:showDownloadList()
    self.download_list = Menu:new {
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
        onMenuSelect = self.showDownloadListItemDialog,
        _manager = self,
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = self.showDownloadListMenu
    }
    self.download_list.close_callback = function()
        UIManager:close(self.download_list)
        self.download_list = nil
        if self.download_list_updated then
            self.download_list_updated = nil
            self.item_table[1].mandatory = #self.downloads
            self:updateItems(1, true)
        end
    end
    self:updateDownloadListItemTable()
    UIManager:show(self.download_list)
end

function OPDSBrowser:showDownloadListMenu()
    local dialog = DownloadDialogBuilder.buildDownloadListMenu(self)
    UIManager:show(dialog)
end

function OPDSBrowser:updateDownloadListItemTable(item_table)
    if item_table == nil then
        item_table = {}
        for i, item in ipairs(self.downloads) do
            item_table[i] = {
                text      = item.file:gsub(".*/", ""),
                mandatory = item.catalog,
            }
        end
    end
    local title = T(_("Downloads (%1)"), #item_table)
    self.download_list:switchItemTable(title, item_table)
end

function OPDSBrowser:confirmDownloadDownloadList()
    local dialog = DownloadDialogBuilder.buildDownloadAllConfirmation(self)
    UIManager:show(dialog)
end

function OPDSBrowser:confirmClearDownloadList()
    local dialog = DownloadDialogBuilder.buildClearQueueConfirmation(self)
    UIManager:show(dialog)
end

function OPDSBrowser:showDownloadListItemDialog(item)
    return DownloadDialogBuilder.buildDownloadListItemDialog(self, item)
end

-- Download whole download list
function OPDSBrowser:downloadDownloadList()
    return DownloadManager.downloadDownloadList(self)
end

function OPDSBrowser:setMaxSyncDownload()
    SyncManager.showMaxSyncDialog(self)
end

function OPDSBrowser:setSyncDir()
    SyncManager.showSyncDirChooser(self)
end

function OPDSBrowser:setSyncFiletypes()
    SyncManager.showFiletypesDialog(self)
end

-- Helper function to get filename and set nil if using raw names
function OPDSBrowser:getFileName(item)
    local filename = item.title
    if item.author then
        filename = item.author .. " - " .. filename
    end
    local filename_orig = filename
    if self.root_catalog_raw_names then
        filename = nil
    end
    return util.replaceAllInvalidChars(filename), util.replaceAllInvalidChars(filename_orig)
end

--- Where a book of the feed is on the device, while books on it are marked
-- @return string|nil Path of the book's file
function OPDSBrowser:isDownloaded(item)
    if self.settings and self.settings.show_downloaded_badge == false then
        return nil
    end
    return DownloadManager.findDownloaded(self, item)
end

--- Redraws the page once a book was downloaded, so that it gets its mark. Several downloads redraw it once.
function OPDSBrowser:refreshDownloaded()
    if self._downloaded_refresh_pending then
        return
    end
    self._downloaded_refresh_pending = true
    UIManager:nextTick(function()
        self._downloaded_refresh_pending = nil
        if UIManager:isWidgetShown(self) then
            self:refreshPage()
        end
    end)
end

--- Redraws the page, keeping the focus where it is
function OPDSBrowser:refreshPage()
    if not self.perpage or #(self.item_table or {}) == 0 then
        return
    end
    local itemnumber = self:getFocusedItemNumber()
    self:updateItems(math.max(1, itemnumber - ((self.page or 1) - 1) * self.perpage))
end

--- The title shown for a catalog page: it says when the page is a saved copy shown without the server
function OPDSBrowser:shownTitle(title)
    if title and self.offline_copy then
        return T(_("%1 (Offline)"), title)
    end
    return title
end

-- While books are selected, the title says how many
function OPDSBrowser:switchItemTable(new_title, ...)
    if self.selection and new_title then
        new_title = BatchDownload.title(self)
    else
        new_title = self:shownTitle(new_title)
    end
    return OPDSCoverMenu.switchItemTable(self, new_title, ...)
end

--- While books are selected: true for a selected book, false for one that is not; nil otherwise
function OPDSBrowser:selectionMark(item)
    return BatchDownload.mark(self, item)
end

--- Offers to download all the books loaded of the catalog
function OPDSBrowser:downloadAll()
    local hrefs = self.item_table and self.item_table.hrefs
    BatchDownload.confirm(self, self.item_table, { partial = hrefs ~= nil and hrefs.next ~= nil })
end

--- Starts selecting books of the catalog to download
function OPDSBrowser:startSelection()
    BatchDownload.start(self)
end

--- Closes the catalog and opens a book that is on the device
function OPDSBrowser:openLocalBook(file)
    if self._manager and self._manager.openDownloadedBook then
        self._manager:openDownloadedBook(file)
    end
end

function OPDSBrowser:updateFieldInCatalog(item, name, value)
    CatalogManager.updateCatalogField(item, name, value)
    StateManager.getInstance():markDirty()
end

function OPDSBrowser:checkSyncDownload(server_idx)
    SyncManager.checkAndStartSync(self, server_idx)
end

return OPDSBrowser
