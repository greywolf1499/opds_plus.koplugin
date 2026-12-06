-- Download Manager for OPDS Browser
-- Handles all file download operations, queuing, and progress tracking

local BD = require("ui/bidi")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local InfoMessage = require("ui/widget/infomessage")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local url = require("socket.url")
local util = require("util")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template

local Constants = require("models.constants")
local HttpClient = require("services.http_client")
local DownloadRouter = require("utils.download_router")
local FileUtils = require("utils.file_utils")
local LocalLibrary = require("services.local_library_index")
local RequestHeaders = require("utils.request_headers")
local StateManager = require("core.state_manager")

local DownloadManager = {}

-- Extract filetype from an acquisition link
-- @param link table Acquisition link with href and type
-- @return string|nil File extension or nil if unsupported
function DownloadManager.getFiletype(link)
	local filetype = util.getFileNameSuffix(link.href)
	if not DocumentRegistry:hasProvider("dummy." .. filetype) then
		filetype = nil
	end
	return filetype or FileUtils.mimeExtension(link.type, DocumentRegistry)
end

-- The download folder outside of a sync
local function downloadDir()
	return G_reader_settings:readSetting("download_dir") or G_reader_settings:readSetting("home_dir")
		or Device.home_dir or G_reader_settings:readSetting("lastdir")
end

-- Get the current download directory based on context
-- Without a download folder set, use the home folder like KOReader does since koreader/koreader#16263:
-- on a first launch the last folder is the hidden one holding the quickstart guide.
-- @param browser table OPDSBrowser instance
-- @return string Download directory path
function DownloadManager.getCurrentDownloadDir(browser)
	if browser.sync then
		return browser.settings.sync_dir
	else
		return downloadDir()
	end
end

-- The download subfolder template in effect: the open catalog's own, else the one set for all catalogs
local function folderTemplate(browser)
	if browser.root_catalog_folder_template ~= nil then
		return browser.root_catalog_folder_template
	end
	return browser.settings and browser.settings.download_folder_template or ""
end

-- The folder the template makes of a book under the download or sync folder `base`
local function folderUnder(browser, base, item, filetype)
	local values = DownloadRouter.valuesFor(item, browser.root_catalog_title, filetype)
	return DownloadRouter.join(base, DownloadRouter.render(folderTemplate(browser), values))
end

-- The folder a book goes to: the download folder, and the subfolders the template makes of the book
-- @param browser table OPDSBrowser instance
-- @param item table|nil Book item of the feed; without one, the download folder itself
-- @param filetype string|nil File type of the format to download
-- @return string Folder path
function DownloadManager.getDownloadFolder(browser, item, filetype)
	local download_dir = DownloadManager.getCurrentDownloadDir(browser)
	if not item then
		return download_dir
	end
	return folderUnder(browser, download_dir, item, filetype)
end

-- The path of file `filename` in `folder`, made safe for the file system of the download folder `base`
local function pathIn(folder, filename, base)
	filename = util.getSafeFilename(filename, base)
	return util.fixUtf8((folder ~= "/" and folder or "") .. "/" .. filename, "_")
end

-- Build local download path for a file
-- Works out the path only: the folders are made when the book is downloaded.
-- @param browser table OPDSBrowser instance
-- @param filename string|nil Desired filename (nil to use server filename)
-- @param filetype string File extension
-- @param remote_url string URL to download from
-- @param item table|nil Book item of the feed, whose metadata routes it into subfolders
-- @return string Local file path
function DownloadManager.getLocalDownloadPath(browser, filename, filetype, remote_url, item)
	local download_dir = DownloadManager.getCurrentDownloadDir(browser)
	local folder = DownloadManager.getDownloadFolder(browser, item, filetype)

	filename = filename and filename .. "." .. filetype:lower()
		or browser:getServerFileName(remote_url, filetype)
	return pathIn(folder, filename, download_dir)
end

--- The id of a book of the open catalog in the ledger of downloaded books
-- @return string|nil
function DownloadManager.bookId(browser, item)
	return LocalLibrary.bookId(browser.root_catalog_url, item and item.id)
end

-- The links of a book that download a file KOReader can open: no page streams and no loans
local function downloadLinks(item)
	local links = {}
	for _, link in ipairs(item.acquisitions) do
		if type(link) == "table" and link.href and not link.count and link.type ~= "borrow" then
			local filetype = DownloadManager.getFiletype(link)
			if filetype then
				links[#links + 1] = { href = link.href, filetype = filetype }
			end
		end
	end
	return links
end

local function lookUp(browser, item, download_dir, sync_dir)
	local links = downloadLinks(item)
	if #links == 0 then
		return nil
	end
	local hrefs = {}
	for index, link in ipairs(links) do
		hrefs[index] = link.href
	end
	local file = LocalLibrary.find(DownloadManager.bookId(browser, item), hrefs)
	if file or browser.root_catalog_raw_names or not browser.getFileName then
		return file
	end
	-- Not one the plugin saved, or saved before it kept a ledger: look where a download would put it now
	local filename = browser:getFileName(item)
	if not filename then
		return nil
	end
	local seen = {}
	for _, base in ipairs({ download_dir or false, sync_dir or false }) do
		if base and not seen[base] then
			seen[base] = true
			for _, link in ipairs(links) do
				local folder = folderUnder(browser, base, item, link.filetype)
				if lfs.attributes(folder, "mode") == "directory" then
					local path = pathIn(folder, filename .. "." .. link.filetype:lower(), base)
					if lfs.attributes(path, "mode") == "file" then
						return path
					end
				end
			end
		end
	end
	return nil
end

--- Where a book of the feed is on the device: where the plugin saved it, or where a download would put it now.
-- Worked out once per book until something is downloaded or a setting it depends on changes.
-- @param fresh boolean|nil Work it out again anyway
-- @return string|nil Path of the book's file
function DownloadManager.findDownloaded(browser, item, fresh)
	if type(item) ~= "table" or type(item.acquisitions) ~= "table" then
		return nil
	end
	local download_dir = downloadDir()
	local sync_dir = browser.settings and browser.settings.sync_dir
	local memo = table.concat({
		LocalLibrary.generation(), tostring(download_dir), tostring(sync_dir), folderTemplate(browser),
		tostring(browser.root_catalog_title), tostring(browser.root_catalog_raw_names),
		tostring(browser.root_catalog_url),
	}, "\n")
	if not fresh and item._downloaded_memo == memo then
		return item._downloaded_file or nil
	end
	local file = lookUp(browser, item, download_dir, sync_dir)
	item._downloaded_memo, item._downloaded_file = memo, file or false
	return file
end

-- Makes the subfolders a book was routed into. Only below a download or sync folder that exists, so that a
-- card that is not mounted does not get a folder of the same name on the device.
-- @param base_dir string|nil The folder a queued book was meant for, which the download folder may no longer be
-- @return true, or nil and the folder and the error when it could not be made
local function makeFolders(browser, local_path, base_dir)
	local folder = local_path:match("^(.*)/[^/]*$")
	if not folder or folder == "" or lfs.attributes(folder, "mode") == "directory" then
		return true
	end
	local bases = { base_dir or false, downloadDir() or false, browser.settings and browser.settings.sync_dir or false }
	for _, base in ipairs(bases) do
		if base and lfs.attributes(base, "mode") == "directory" and DownloadRouter.isUnder(base, folder) then
			local ok, err = util.makePath(folder)
			if not ok then
				return nil, folder, err and err:match("^(.-) %(creating") or err
			end
			return true
		end
	end
	return true
end

-- Read the metadata KOReader shows for a book that has not been opened yet
-- @param file string Path of the book
-- @return table|nil Book properties, or nil if the book can't be read
local function readBookProps(file)
	local document = DocumentRegistry:hasProvider(file) and DocumentRegistry:openDocument(file)
	if not document then
		return nil
	end
	local ok, props = pcall(function()
		local pages
		if document.loadDocument then -- CreDocument: load only the metadata
			if not document:loadDocument(false) then
				return nil
			end
		else
			pages = document:getPageCount()
		end
		local book_props = document:getProps()
		book_props.pages = pages
		return book_props
	end)
	document:close()
	return ok and props or nil
end

local function hasText(value)
	return type(value) == "string" and value:find("%S") ~= nil
end

-- A series index as KOReader keeps it: a number, from plain decimal digits only
local function seriesIndex(value)
	if type(value) == "number" then
		return value >= 0 and value < math.huge and value or nil
	end
	local digits = type(value) == "string" and value:match("^%s*(%d+%.?%d*)%s*$")
	return digits and not digits:find("%.$") and tonumber(digits) or nil
end

local function sameSeries(a, b)
	return util.trim(a):lower() == util.trim(b):lower()
end

-- What the book lacks of what the catalog says about it
local function missingProps(props, metadata)
	local custom = {}
	if hasText(metadata.description) and not hasText(props.description) then
		custom.description = metadata.description
	end
	if hasText(metadata.series) then
		local series, index = util.trim(metadata.series), seriesIndex(metadata.series_index)
		if not hasText(props.series) then
			custom.series, custom.series_index = series, index
		elseif props.series_index == nil and index and sameSeries(props.series, series) then
			custom.series_index = index
		end
	end
	if hasText(metadata.language) and not hasText(props.language) then
		custom.language = util.trim(metadata.language)
	end
	return custom
end

-- Save what a catalog says about a book (description, series and its index, language) as KOReader custom
-- book metadata, so that it shows in Book information. Only fields the book leaves blank are filled, and a
-- book that has custom metadata already, which the reader may have edited, is left alone.
-- @param file string Path of the downloaded book
-- @param metadata table|nil Plain text description, series, series_index and language
-- @return boolean True if anything was saved
function DownloadManager.saveCatalogMetadata(file, metadata)
	if type(metadata) ~= "table" or not (hasText(metadata.description) or hasText(metadata.series)
		or hasText(metadata.language)) then
		return false
	end
	local ok, saved = pcall(function()
		if DocSettings:findCustomMetadataFile(file) then
			return false
		end
		local props = readBookProps(file)
		if not props then
			return false
		end
		local custom = missingProps(props, metadata)
		if next(custom) == nil then
			return false
		end
		local custom_settings = DocSettings.openSettingsFile()
		custom_settings:saveSetting("doc_props", props) -- KOReader keeps a copy of the original properties
		custom_settings:saveSetting("custom_props", custom)
		return custom_settings:flushCustomMetadata(file) == true
	end)
	if not ok then
		logger.warn("DownloadManager:saveCatalogMetadata: could not save the catalog metadata of", file, saved)
	end
	return ok and saved
end

-- Download a file from remote URL to local path
-- @param browser table OPDSBrowser instance
-- @param local_path string Local file path to save to
-- @param remote_url string URL to download from
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @param caller_callback function|nil Callback function on success
-- @param options table|nil Optional extras: description (plain text from the catalog entry) and metadata
--   (series, series_index, language; see CatalogUtils.getBookMetadata), saved with the book; basic_auth_origin;
--   base_dir, the download or sync folder a queued book was meant for, under which its subfolders may be made;
--   library_id, the book's id in the ledger of downloaded books (see DownloadManager.bookId); record = false
--   to leave the ledger alone
-- @return boolean True if download succeeded
function DownloadManager.downloadFile(browser, local_path, remote_url, username, password, caller_callback, options)
	logger.dbg("Downloading file", local_path, "from", remote_url)
	local code, headers, status, info
	local basic_auth_origin = options and options.basic_auth_origin
	if basic_auth_origin == nil then basic_auth_origin = browser.root_catalog_url or false end
	local parsed = type(remote_url) == "string" and url.parse(remote_url)
	if not parsed or not parsed.host then
		logger.warn("DownloadManager:downloadFile: invalid download URL")
		UIManager:show(InfoMessage:new { text = _("Invalid download URL.") })
		return false
	end

	if parsed.scheme == "http" or parsed.scheme == "https" then
		local made, folder, folder_error = makeFolders(browser, local_path, options and options.base_dir)
		if not made then
			logger.warn("DownloadManager:downloadFile: could not create", folder, folder_error)
			UIManager:show(InfoMessage:new {
				text = T(_("Could not create folder:\n%1\n%2"), BD.dirpath(folder), folder_error or ""),
			})
			return false
		end
		-- Create the file before asking the server, so that a place we can't write to fails at once, without a request
		local file, open_error = io.open(local_path, "w")
		if not file then
			logger.warn("DownloadManager:downloadFile: could not open", local_path, open_error)
			UIManager:show(InfoMessage:new {
				text = T(_("Could not save file to:\n%1\n%2"),
					BD.filepath(local_path),
					open_error and open_error:match(": ([^:]+)$") or open_error),
			})
			return false
		end
		socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, socketutil.FILE_TOTAL_TIMEOUT)
		-- Redirects are followed by the client rather than by LuaSocket, which drops the credentials of a
		-- redirect to the same server and sends the custom headers of the catalog to any other. The first
		-- request writes to the file opened above; after a redirect it is opened again, which also empties
		-- it of whatever the redirect said.
		local first_request = true
		code, headers, status, info = socket.skip(1, HttpClient.request({
			url      = remote_url,
			headers  = { ["Accept-Encoding"] = "identity" },
			user     = username,
			password = password,
		}, {
			basic_auth_origin = basic_auth_origin,
			sink = function()
				---@type file*?
				local handle = file
				if not first_request then
					local reopen_error
					handle, reopen_error = io.open(local_path, "w")
					if not handle then
						return nil, reopen_error
					end
				end
				first_request = false
				return ltn12.sink.file(handle)
			end,
		}))
		socketutil:reset_timeout()
	else
		UIManager:show(InfoMessage:new {
			text = T(_("Invalid protocol:\n%1"), parsed.scheme),
		})
		return false
	end

	if code == 200 then
		logger.dbg("File downloaded to", local_path)
		local save_metadata = not browser.settings or browser.settings.save_book_description ~= false
		if save_metadata and options and (options.description or options.metadata) then
			local metadata = { description = options.description }
			for key, value in pairs(options.metadata or {}) do
				metadata[key] = value
			end
			DownloadManager.saveCatalogMetadata(local_path, metadata)
		end
		-- A subprocess can't change the ledger of KOReader itself, which records what it finds after one
		if not (options and options.record == false) then
			LocalLibrary.record(local_path, remote_url, options and options.library_id)
			LocalLibrary.flush()
			if browser.refreshDownloaded then
				browser:refreshDownloaded()
			end
		end
		if caller_callback then
			caller_callback(local_path)
		end
		return true
	elseif code == Constants.HTTP_STATUS.FOUND and info.url:match("^https")
		and headers and headers.location and headers.location:match("^http[^s]") then
		util.removeFile(local_path)
		UIManager:show(InfoMessage:new {
			text = T(_("Insecure HTTPS → HTTP downgrade attempted by redirect from:\n\n'%1'\n\nto\n\n'%2'.\n\nPlease inform the server administrator that many clients disallow this because it could be a downgrade attack."),
				BD.url(info.url), BD.url(headers.location)),
			icon = "notice-warning",
		})
	else
		util.removeFile(local_path)
		logger.dbg("DownloadManager:downloadFile: Request failed:", status or code)
		logger.dbg("DownloadManager:downloadFile: Response headers:", headers)
		UIManager:show(InfoMessage:new {
			text = T(_("Could not save file to:\n%1\n%2"),
				BD.filepath(local_path),
				status or code or "network unreachable"),
		})
	end

	return false
end

-- Check if file exists and prompt user, then download
-- @param browser table OPDSBrowser instance
-- @param local_path string Local file path to save to
-- @param remote_url string URL to download from
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @param caller_callback function|nil Callback function on success
-- @param options table|nil Optional extras, see downloadFile
function DownloadManager.checkDownloadFile(browser, local_path, remote_url, username, password, caller_callback, options)
	local download_options = {}
	for key, value in pairs(options or {}) do download_options[key] = value end
	if download_options.basic_auth_origin == nil then
		download_options.basic_auth_origin = browser.root_catalog_url or false
	end
	local function download()
		UIManager:scheduleIn(Constants.UI_TIMING.DOWNLOAD_SCHEDULE_DELAY, function()
			DownloadManager.downloadFile(browser, local_path, remote_url, username, password, caller_callback, download_options)
		end)
		UIManager:show(InfoMessage:new {
			text = _("Downloading…"),
			timeout = Constants.UI_TIMING.NOTIFICATION_TIMEOUT,
		})
	end

	if lfs.attributes(local_path) then
		UIManager:show(ConfirmBox:new {
			text = T(_("The file %1 already exists. Do you want to overwrite it?"), BD.filepath(local_path)),
			ok_text = _("Overwrite"),
			ok_callback = function()
				download()
			end,
		})
	else
		download()
	end
end

-- Download all items in the download queue
-- @param browser table OPDSBrowser instance
-- @return number Count of successfully downloaded files
function DownloadManager.downloadDownloadList(browser)
	for __, item in ipairs(browser.downloads) do
		if not item.basic_auth_origin and (item.username or item.password) then
			UIManager:show(InfoMessage:new {
				text = _("Some queued downloads have no saved catalog origin. Their username and password will not be sent. If authentication is required, remove these entries and add them again from their catalog."),
			})
			break
		end
	end
	local info = InfoMessage:new { text = _("Downloading… (tap to cancel)") }
	UIManager:show(info)
	UIManager:forceRePaint()

	local completed, downloaded = Trapper:dismissableRunInSubprocess(function()
		local dl = {}
		for _, item in ipairs(browser.downloads) do
			if DownloadManager.downloadFile(browser, item.file, item.url, item.username, item.password, nil,
				{
					description = item.info,
					metadata = item.metadata,
					basic_auth_origin = item.basic_auth_origin or false,
					base_dir = item.base_dir,
					record = false,
				}) then
				dl[item.file] = true
			end
		end
		return dl
	end, info)

	if completed then
		UIManager:close(info)
	end

	local dl_count = #browser.downloads
	for i = dl_count, 1, -1 do
		local item = browser.downloads[i]
		if downloaded and downloaded[item.file] then
			table.remove(browser.downloads, i)
			LocalLibrary.record(item.file, item.url, item.library_id)
		else -- if subprocess has been interrupted, check for the downloaded file
			local attr = lfs.attributes(item.file)
			if attr then
				if attr.size > 0 then
					table.remove(browser.downloads, i)
					LocalLibrary.record(item.file, item.url, item.library_id)
				else -- incomplete download
					os.remove(item.file)
				end
			end
		end
	end

	dl_count = dl_count - #browser.downloads
	if dl_count > 0 then
		LocalLibrary.flush()
		if browser.refreshDownloaded then
			browser:refreshDownloaded()
		end
		browser:updateDownloadListItemTable()
		browser.download_list_updated = true
		StateManager.getInstance():markDirty()
		UIManager:show(InfoMessage:new {
			text = T(N_("1 book downloaded", "%1 books downloaded", dl_count), dl_count)
		})
	end

	return dl_count
end

-- Download pending sync items
-- @param browser table OPDSBrowser instance
-- @param dl_list table List of items to download
-- @return table|nil List of duplicate files or nil
function DownloadManager.downloadPendingSyncs(browser, dl_list)
	local function dismissable_download()
		local info = InfoMessage:new { text = _("Downloading… (tap to cancel)") }
		UIManager:show(info)
		UIManager:forceRePaint()

		local completed, downloaded, duplicate_list = Trapper:dismissableRunInSubprocess(function()
			local dl = {}
			local dupe_list = {}
			for _, item in ipairs(dl_list) do
				if browser.sync_server_list[item.catalog] then
					if lfs.attributes(item.file) and not browser.sync_force then
						table.insert(dupe_list, item)
					else
						if DownloadManager.downloadFile(browser, item.file, item.url, item.username, item.password, nil,
							{
								description = item.info,
								metadata = item.metadata,
								basic_auth_origin = item.catalog or false,
								base_dir = item.base_dir,
								record = false,
							}) then
							dl[item.file] = true
						end
					end
				end
			end
			return dl, dupe_list
		end, info)

		if completed then
			UIManager:close(info)
		end

		-- A book that was already on the device is not one this run downloaded, however recent its file is
		local is_duplicate = {}
		for _, item in ipairs(duplicate_list or {}) do
			is_duplicate[item.file] = true
		end

		local dl_count = 0
		local recorded = 0
		local dl_size = #dl_list
		for i = dl_size, 1, -1 do
			local item = dl_list[i]
			if downloaded and downloaded[item.file] then
				dl_count = dl_count + 1
				table.remove(dl_list, i)
				LocalLibrary.record(item.file, item.url, item.library_id)
				recorded = recorded + 1
			else -- if subprocess has been interrupted, check for the downloaded file
				local attr = lfs.attributes(item.file)
				if attr then
					if attr.size > 0 then
						table.remove(dl_list, i)
						LocalLibrary.record(item.file, item.url, item.library_id)
						recorded = recorded + 1
						-- Only count files touched within the freshness window
						if not is_duplicate[item.file]
							and attr.modification > os.time() - Constants.SYNC.DOWNLOAD_FRESHNESS_SECONDS then
							dl_count = dl_count + 1
						end
					else -- incomplete download
						os.remove(item.file)
					end
				end
			end
		end

		local duplicate_count = duplicate_list and #duplicate_list or 0
		if recorded > 0 then
			LocalLibrary.flush()
			if browser.refreshDownloaded then
				browser:refreshDownloaded()
			end
		end
		-- Make downloaded count timeout if there's a duplicate file prompt
		local timeout = nil
		if duplicate_count > 0 then
			timeout = Constants.UI_TIMING.DUPLICATE_NOTIFICATION_TIMEOUT
		end

		if dl_count > 0 then
			UIManager:show(InfoMessage:new {
				text = T(N_("1 book downloaded", "%1 books downloaded", dl_count), dl_count),
				timeout = timeout,
			})
		end

		StateManager.getInstance():markDirty()
		return duplicate_list
	end

	return dismissable_download()
end

-- Add item to download queue
-- @param browser table OPDSBrowser instance
-- @param download_item table Item with file, url, username, password, info (description), metadata, catalog
function DownloadManager.addToDownloadQueue(browser, download_item)
	download_item.basic_auth_origin = RequestHeaders.originKey(browser.root_catalog_url) or false
	-- The file's subfolders are made at download time, maybe after the download folder was changed
	download_item.base_dir = DownloadManager.getCurrentDownloadDir(browser)
	table.insert(browser.downloads, download_item)
	StateManager.getInstance():markDirty()
end

-- Remove item from download queue
-- @param browser table OPDSBrowser instance
-- @param index number Index of item to remove
function DownloadManager.removeFromDownloadQueue(browser, index)
	table.remove(browser.downloads, index)
	StateManager.getInstance():markDirty()
end

-- Clear all items from download queue
-- @param browser table OPDSBrowser instance
function DownloadManager.clearDownloadQueue(browser)
	for i in ipairs(browser.downloads) do
		browser.downloads[i] = nil
	end
	browser.download_list_updated = true
	StateManager.getInstance():markDirty()
end

return DownloadManager
