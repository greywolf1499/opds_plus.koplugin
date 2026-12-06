local http = require("socket.http")
local HttpClient = require("services.http_client")
local CatalogUtils = require("utils.catalog_utils")
local Constants = require("models.constants")
local Divina = require("utils.divina")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local JsonDecode = require("utils.json_decode")
local logger = require("logger")
local ltn12 = require("ltn12")
local RenderImage = require("ui/renderimage")
local RequestHeaders = require("utils.request_headers")
local Screen = require("device").screen
local StreamLoader = require("services.stream_loader")
local StreamPrefetch = require("services.stream_prefetch")
local StreamProgress = require("core.stream_progress")
local socket = require("socket")
local socketutil = require("socketutil")
local UIManager = require("ui/uimanager")
local url = require("socket.url")
local _ = require("gettext")

local OPDSPSE = { MAX_SAVED_STREAMS = StreamProgress.MAX_SAVED_STREAMS }

-- This function attempts to pull chapter progress from Kavita.
function OPDSPSE:getLastPage(remote_url, username, password, basic_auth_origin)
    local provider, err = CatalogUtils.parseKavitaStream(remote_url)
    if not provider then
        if err then logger.warn("OPDSPSE:getLastPage:", err) end
        logger.dbg("OPDSPSE:getLastPage: no Kavita progress endpoint")
        return 0
    end
    local progress_url = provider.base .. "/api/Reader/get-progress?chapterId=" .. provider.chapter
    local auth_url = provider.base .. "/api/Plugin/authenticate?apiKey=" .. provider.api_key .. "&pluginName=KOReader-OPDS"
    if basic_auth_origin ~= nil then
        username, password = HttpClient.basicCredentialsFor(auth_url, basic_auth_origin, username, password)
    end

    -- Do an HTTP POST to get the Bearer Token for authentication of the /api/Reader/get-progress endpoint
    local auth_data = {}
    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    local auth_code = socket.skip(1, http.request {
        method = "POST",
        url = auth_url,
        redirect = false,
        headers = HttpClient.withCustomHeaders(auth_url, {
            ["Accept-Encoding"] = "identity",
            ["Authentication"] = url.unescape(provider.api_key),
        }),
        sink = ltn12.sink.table(auth_data),
        user = username,
        password = password,
    })
    socketutil:reset_timeout()
    if auth_code ~= 200 then
        logger.warn("OPDSPSE:getLastPage: authentication request failed")
        return 0
    end

    local auth = JsonDecode.decode(table.concat(auth_data))
    if type(auth) ~= "table" or type(auth.token) ~= "string" or not auth.token:find("%S")
        or not RequestHeaders.validate("Authorization", "Bearer " .. auth.token) then
        logger.warn("OPDSPSE:getLastPage: invalid authentication response")
        return 0
    end

    socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
    -- HttpClient keeps the token and credentials on their original server across redirects.
    local code, headers, status, info = socket.skip(1, HttpClient.request({
        url = progress_url,
        headers = {
            ["Accept-Encoding"] = "identity",
            ["Authorization"] = "Bearer " .. auth.token,
        },
        user = username,
        password = password,
    }, { basic_auth_origin = basic_auth_origin }))
    socketutil:reset_timeout()
    if not headers or code ~= 200 then
        logger.warn("OPDSPSE:getLastPage: progress request failed:", status or code)
        return 0
    end
    local progress = JsonDecode.decode(info.body)
    local page = type(progress) == "table" and progress.pageNum
    if type(page) ~= "number" or not CatalogUtils.pageNumber(page + 1) then
        logger.warn("OPDSPSE:getLastPage: invalid progress response")
        return 0
    end
    return page
end

function OPDSPSE:openBook(browser, item, acquisition, choose_page, use_feed_position)
    if type(acquisition.href) ~= "string" then
        return self:streamPages(acquisition.href, acquisition.count, choose_page)
    end
    if acquisition.manifest and acquisition.pages == nil then
        return self:loadManifest(browser, item, acquisition, choose_page, use_feed_position)
    end
    local pages = acquisition.pages
    local settings = browser.settings
    if type(settings) ~= "table" then
        logger.warn("OPDSPSE: local resume storage is unavailable")
        return self:streamPages(acquisition.href, acquisition.count, choose_page,
            browser.root_catalog_username, browser.root_catalog_password, acquisition.last_read,
            { basic_auth_origin = browser.root_catalog_url or false, pages = pages })
    end
    local prefetch = StreamPrefetch.pagesAhead(settings, StreamPrefetch.kind(acquisition.href, acquisition.manifest))
    if settings.stream_progress ~= nil and type(settings.stream_progress) ~= "table" then
        logger.warn("OPDSPSE: invalid local resume storage")
        settings.stream_progress = nil
    end
    local identity = type(item.id) == "string" and item.id ~= "" and item.id or acquisition.href
    local key = require("ffi/sha2").sha256(table.concat({
        browser.root_catalog_url or acquisition.href, browser.root_catalog_username or "", identity,
    }, "\0"))
    local catalog_url, username, password =
        browser.root_catalog_url, browser.root_catalog_username, browser.root_catalog_password
    local provider, scope
    local function streamScope()
        return HttpClient.cacheKey(acquisition.href, username, password, catalog_url) .. ":" .. provider.count
    end
    if browser.root_catalog_stream_sync == true then
        local result = require("services.stream_provider").new(acquisition.href,
            CatalogUtils.pageNumber(acquisition.count), catalog_url, username, password)
        if result.success then
            provider = result.value
            scope = streamScope()
        else
            UIManager:show(InfoMessage:new {
                text = result.error .. "\n\n" .. _("This stream will use local progress only."),
            })
        end
    end
    local progress = StreamProgress.new(settings, key, acquisition.count, function(records)
        if browser._manager then
            browser._manager:saveSetting("stream_progress", records)
        else
            logger.warn("OPDSPSE: local progress could not be flushed without a settings manager")
        end
    end, scope)
    local position = acquisition.last_read
    if not use_feed_position then position = progress:page() or position end
    if provider then
        local function start(explicit_page)
            if self._viewer then UIManager:close(self._viewer) end
            if self._sync then self._sync:stop() end
            local sync = require("core.stream_sync").new(progress, provider, function()
                if browser.root_catalog_stream_sync ~= true
                    or browser.root_catalog_url ~= catalog_url
                    or browser.root_catalog_username ~= username or browser.root_catalog_password ~= password
                    or streamScope() ~= scope then return false end
                if browser.servers then
                    local server = require("core.catalog_manager").findCatalogByUrl(browser.servers, catalog_url)
                    return server ~= nil and server.stream_sync == true
                        and server.username == username and server.password == password
                end
                return true
            end)
            self._sync = sync
            local open
            open = function(page)
                return self:streamPages(acquisition.href, acquisition.count, false, username, password, page, {
                    basic_auth_origin = catalog_url,
                    pages = pages,
                    prefetch = prefetch,
                    sync_owner = sync,
                    on_page = function(painted) sync:onPage(painted) end,
                    on_flush = function() sync:pause() end,
                    on_resume = function() sync:start(open, progress:page()) end,
                    on_close = function()
                        sync:stop()
                        if self._sync == sync then self._sync = nil end
                    end,
                })
            end
            sync:start(open, position, explicit_page)
            return sync.viewer
        end
        if choose_page then
            return self:jumpToPage(nil, acquisition.count, start)
        end
        return start(use_feed_position and CatalogUtils.pageNumber(acquisition.last_read) or nil)
    end
    return self:streamPages(acquisition.href, acquisition.count, choose_page,
        browser.root_catalog_username, browser.root_catalog_password, position, {
            basic_auth_origin = browser.root_catalog_url or false,
            pages = pages,
            prefetch = prefetch,
            on_page = function(page) progress:recordPage(page) end,
            on_flush = function() progress:flush() end,
        })
end

-- Loads the reading order of a DiViNa manifest, then opens the book on its pages.
function OPDSPSE:loadManifest(browser, item, acquisition, choose_page, use_feed_position)
    local manifest_url = acquisition.href
    local username, password = browser.root_catalog_username, browser.root_catalog_password
    local basic_auth_origin = browser.root_catalog_url or false
    local max_pages = Constants.STREAM_PREFETCH.MAX_MANIFEST_PAGES
    return StreamLoader.start(function()
        socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
        local code, headers, status, info = socket.skip(1, HttpClient.request({
            url = manifest_url,
            headers = {
                ["Accept"] = "application/divina+json, application/webpub+json;q=0.9, application/json;q=0.8",
                ["Accept-Encoding"] = "identity",
            },
            user = username,
            password = password,
        }, {
            basic_auth_origin = basic_auth_origin,
            max_bytes = Constants.STREAM_PREFETCH.MAX_MANIFEST_BYTES,
            total_timeout = true,
        }))
        socketutil:reset_timeout()
        if code ~= 200 or not headers then
            logger.warn("OPDSPSE: manifest could not be loaded", code, status)
            return { error = true }
        end
        local pages, err = Divina.pages(info.body, info.url or manifest_url, max_pages)
        if not pages then
            logger.warn("OPDSPSE: unusable manifest:", err)
            return { error = true }
        end
        return { pages = pages }
    end, function(packet, reason)
        local pages = packet and packet.pages
        local valid = type(pages) == "table" and #pages >= 1 and #pages <= max_pages
        for index = 1, valid and #pages or 0 do
            if type(pages[index]) ~= "string" then valid = false end
        end
        if not valid then
            if reason ~= "cancelled" then
                UIManager:show(InfoMessage:new { text = _("Could not load this book's page list.") })
            end
            return
        end
        local book = {}
        for key, value in pairs(acquisition) do book[key] = value end
        book.pages, book.count = pages, #pages
        self:openBook(browser, item, book, choose_page, use_feed_position)
    end, { text = _("Loading page list... (tap or press a key to cancel)") })
end

function OPDSPSE:streamPages(remote_url, count, continue, username, password, last_page_read, options)
    local stream_address = type(remote_url) == "string" and url.parse(remote_url)
    if not stream_address or not stream_address.host or
        (stream_address.scheme ~= "http" and stream_address.scheme ~= "https") then
        logger.warn("OPDSPSE:streamPages: invalid stream URL")
        UIManager:show(InfoMessage:new { text = _("Invalid stream URL.") })
        return
    end
    count = CatalogUtils.pageNumber(count)
    local pages = options and options.pages
    if pages ~= nil then
        count = type(pages) == "table" and CatalogUtils.pageNumber(#pages) or nil
        for page = 1, count or 0 do
            if type(pages[page]) ~= "string" then count = nil end
        end
    end
    if not count then
        logger.warn("OPDSPSE: invalid stream page count")
        UIManager:show(InfoMessage:new { text = _("Invalid stream page count.") })
        return
    end
    if count > 1 and not pages and not remote_url:find("{pageNumber}", 1, true) then
        logger.warn("OPDSPSE: missing page-number template")
        UIManager:show(InfoMessage:new { text = _("Invalid stream URL.") })
        return
    end
    local provider, provider_error
    if not pages then provider, provider_error = CatalogUtils.parseKavitaStream(remote_url) end
    if provider_error then
        logger.warn("OPDSPSE:", provider_error)
        UIManager:show(InfoMessage:new { text = _("Invalid stream URL.") })
        return
    end
    if continue then
        self:jumpToPage(nil, count, function(page)
            self:streamPages(remote_url, count, false, username, password, page, options)
        end)
        return
    end
    local initial_page = CatalogUtils.pageNumber(last_page_read)
    if last_page_read ~= nil and not initial_page then logger.warn("OPDSPSE: invalid resume position") end
    local lookup_progress = not initial_page and provider ~= nil
    initial_page = initial_page or 1
    if initial_page > count then
        logger.warn("OPDSPSE: resume position exceeds page count")
        initial_page = count
    end
    if self._sync and self._sync ~= (options and options.sync_owner) then
        self._sync:stop()
        self._sync = nil
    end
    if self._viewer then UIManager:close(self._viewer) end
    local closed, loaded_page = false, nil
    local request_generation = 0
    -- Pages read ahead: one at a time, in the background, and only after the page shown is painted
    local ahead = math.min(CatalogUtils.pageNumber(options and options.prefetch) or 0,
        Constants.STREAM_PREFETCH.MAX_PAGES, count - 1)
    local cache = ahead > 0 and StreamPrefetch.newCache(ahead) or nil
    local prefetch_job, prefetch_page, waiting, prefetched_after
    local prefetch_generation = 0
    local prepared_page, prepared_image = 1, RenderImage:renderImageFile("resources/koreader.png", false)
    local page_table = {image_disposable = true}
    setmetatable(page_table, {__index = function (_pages, key)
        if type(key) ~= "number" then return nil end
        if not CatalogUtils.pageNumber(key) or key > count then
            logger.warn("OPDSPSE: page outside stream bounds")
            return nil
        end
        if key == prepared_page then
            local image = prepared_image
            prepared_image = nil
            return image
        end
    end})
    local function fetch(page, lookup, max_bytes)
        local basic_auth_origin = options and options.basic_auth_origin
        if lookup then
            local ok, progress = pcall(self.getLastPage, self, remote_url, username, password, basic_auth_origin)
            if ok then
                page = math.min(CatalogUtils.pageNumber(progress + 1) or 1, count)
            else
                logger.warn("OPDSPSE: progress lookup failed; starting at the first page")
            end
        end
        local index = string.format("%.0f", page - 1)
        local page_url
        if pages then
            page_url = pages[page]
        elseif provider then
            -- Kavita's OPDS image GET writes progress, even in versions accepting saveProgress=false.
            page_url = provider.base .. "/api/Reader/image?chapterId=" .. provider.chapter
                .. "&page=" .. index .. "&apiKey=" .. provider.api_key .. "&extractPdf=true"
        else
            page_url = remote_url:gsub("{pageNumber}", index)
            page_url = page_url:gsub("{maxWidth}", tostring(Screen:getWidth()))
        end
        logger.dbg("OPDSPSE: streaming page", page)
        socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
        local code, headers, status, info = socket.skip(1, HttpClient.request({
            url = page_url,
            headers = { ["Accept-Encoding"] = "identity" },
            user = username,
            password = password,
        }, { basic_auth_origin = basic_auth_origin, max_bytes = max_bytes }))
        socketutil:reset_timeout()
        if code ~= 200 or not headers then
            logger.warn("OPDSPSE: page could not be loaded", code, status)
            return { error = true }
        end
        return { page = page, data = info.body or "" }
    end
    local ImageViewer = require("ui/widget/imageviewer")
    local viewer = ImageViewer:new{
        image = page_table,
        fullscreen = true,
        with_title_bar = false,
        image_disposable = false, -- instead set page_table image_disposable to true
        images_list_nb = count,
    }
    self._viewer = viewer
    viewer._images_list_cur = initial_page
    if initial_page ~= 1 then viewer:update() end
    function viewer:cancelPageRequest()
        request_generation = request_generation + 1
        waiting = nil
        local job = self._page_job
        self._page_job = nil
        if job then job:cancel() end
    end
    local function stopPrefetch()
        prefetch_generation = prefetch_generation + 1
        local job = prefetch_job
        prefetch_job, prefetch_page, waiting = nil, nil, nil
        if job then job:cancel() end
    end
    local function decode(data)
        local ok, image = pcall(RenderImage.renderImageData, RenderImage, data, #data, false)
        if ok and image then return image end
        logger.warn("OPDSPSE: page image could not be decoded")
    end
    local function present(page, image)
        prepared_page, prepared_image = page, image
        loaded_page = page
        if cache then cache:focus(page) end
        -- The initial placeholder may already have the requested cursor; native switching skips that case.
        if viewer._images_list_cur == page then viewer._images_list_cur = 0 end
        ImageViewer.switchToImageNum(viewer, page)
    end
    local schedulePrefetch
    schedulePrefetch = function()
        if closed or not cache or prefetch_page or viewer._page_job or not loaded_page then return end
        local page = StreamPrefetch.nextPage(loaded_page, count, ahead, cache)
        if not page then return end
        local generation = prefetch_generation
        prefetch_page = page
        local job = StreamLoader.start(function()
            return fetch(page, false, Constants.STREAM_PREFETCH.MAX_PAGE_BYTES)
        end, function(packet)
            if closed or generation ~= prefetch_generation then return end
            prefetch_job, prefetch_page = nil, nil
            local deliver = waiting
            waiting = nil
            if deliver then
                if packet then return deliver(packet) end
                -- Asked for in the foreground after all, without the size limit of reading ahead
                return viewer:switchToImageNum(page)
            end
            -- A page that failed stops reading ahead until another page is shown
            if packet and packet.page == page and cache:put(page, packet.data) then
                UIManager:nextTick(schedulePrefetch)
            end
        end, { background = true })
        if not job.done and prefetch_page == page and generation == prefetch_generation then
            prefetch_job = job
        end
    end
    function viewer:switchToImageNum(page, lookup)
        if closed then return end
        page = CatalogUtils.pageNumber(page)
        if not page or page > count then
            logger.warn("OPDSPSE: page outside stream bounds")
            return
        end
        self:cancelPageRequest()
        if page == loaded_page and not lookup then return end
        local generation = request_generation
        local function failed(reason)
            UIManager:nextTick(function()
                if closed or generation ~= request_generation then return end
                if not loaded_page then UIManager:close(self) end
                if reason ~= "cancelled" then
                    local text = reason == "unavailable"
                        and _("Background page loading is unavailable. Try again or download the book instead.")
                        or _("Could not load this page. Reading progress was not changed.")
                    UIManager:show(InfoMessage:new { text = text })
                end
            end)
        end
        local function deliver(packet, reason)
            if closed or generation ~= request_generation then return end
            self._page_job = nil
            if not packet then failed(reason); return end
            local result_page = CatalogUtils.pageNumber(packet.page)
            if not result_page or result_page > count or type(packet.data) ~= "string" then
                logger.warn("OPDSPSE: invalid stream worker response")
                failed("failed")
                return
            end
            local image = decode(packet.data)
            if not image then
                failed("failed")
                return
            end
            present(result_page, image)
            if cache then cache:put(result_page, packet.data) end
        end
        if not lookup and cache then
            local data = cache:get(page)
            local image = data and decode(data)
            if image then
                present(page, image)
                return
            end
            cache:drop(page)
            -- The page being read ahead is the one wanted: wait for it instead of asking twice
            if prefetch_page == page then
                waiting = deliver
                return
            end
        end
        stopPrefetch()
        local job = StreamLoader.start(function() return fetch(page, lookup) end, deliver)
        if not job.done then self._page_job = job end
    end
    local recorded_page
    function viewer:adoptStreamPage(page)
        recorded_page = nil
        self:switchToImageNum(page)
        UIManager:setDirty(self, "ui")
    end
    function viewer:paintTo(...)
        ImageViewer.paintTo(self, ...)
        if not loaded_page or loaded_page ~= self._images_list_cur then return end
        if options and options.on_page and recorded_page ~= loaded_page then
            recorded_page = loaded_page
            options.on_page(loaded_page)
        end
        if cache and prefetched_after ~= loaded_page then
            prefetched_after = loaded_page
            cache:trim(loaded_page - 1, loaded_page + ahead)
            UIManager:nextTick(schedulePrefetch)
        end
    end
    function viewer:onSuspend()
        self:cancelPageRequest()
        stopPrefetch()
        prefetched_after = nil
        if options and options.on_flush then options.on_flush() end
        if not closed and not loaded_page then UIManager:close(self) end
    end
    function viewer:onResume()
        if not closed and options and options.on_resume then options.on_resume() end
    end
    function viewer:onCloseWidget()
        closed = true
        self:onSuspend()
        if cache then cache:clear() end
        if options and options.on_close then options.on_close() end
        if OPDSPSE._viewer == self then OPDSPSE._viewer = nil end
        return ImageViewer.onCloseWidget(self)
    end
    UIManager:show(viewer)
    viewer:switchToImageNum(initial_page, lookup_progress)
    return viewer
end

-- Shows a page number dialog for page streaming.
function OPDSPSE:jumpToPage(viewer, count, on_select)
    local input_dialog
    input_dialog = InputDialog:new{
        title = _("Enter page number"),
        input_type = "number",
        input_hint = "(" .. "1 - " .. count .. ")",
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = _("Stream"),
                    is_enter_default = true,
                    callback = function()
                        local page_num = CatalogUtils.pageNumber(input_dialog:getInputText())
                        if page_num and page_num <= count then
                            UIManager:close(input_dialog)
                            if on_select then on_select(page_num) else viewer:switchToImageNum(page_num) end
                        else
                            UIManager:show(InfoMessage:new { text = _("Enter a whole page number within the displayed range.") })
                        end
                    end,
                },
            }
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

return OPDSPSE
