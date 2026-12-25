-- Sync Manager for OPDS Browser
-- Handles catalog synchronization, sync settings, and batch downloads

local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local SpinWidget = require("ui/widget/spinwidget")
local TextViewer = require("ui/widget/textviewer")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local Constants = require("models.constants")
local DownloadManager = require("core.download_manager")
local StateManager = require("core.state_manager")
local CatalogUtils = require("utils.catalog_utils")

local SyncManager = {}

--- Show dialog to set maximum number of files to sync
-- @param browser table OPDSBrowser instance
function SyncManager.showMaxSyncDialog(browser)
	local current_max_dl = browser.settings.sync_max_dl or Constants.SYNC.DEFAULT_MAX_DOWNLOADS
	local spin = SpinWidget:new {
		title_text = _("Set maximum sync size"),
		info_text = _("Set the max number of books to download at a time"),
		value = current_max_dl,
		value_min = 0,
		value_max = Constants.SYNC.MAX_DOWNLOADS_LIMIT,
		value_step = Constants.SYNC.STEP,
		value_hold_step = Constants.SYNC.HOLD_STEP,
		default_value = Constants.SYNC.DEFAULT_MAX_DOWNLOADS,
		wrap = true,
		ok_text = _("Save"),
		callback = function(spin)
			browser.settings.sync_max_dl = spin.value
			StateManager.getInstance():markDirty()
		end,
	}
	UIManager:show(spin)
end

--- Show directory chooser for sync folder
-- @param browser table OPDSBrowser instance
function SyncManager.showSyncDirChooser(browser)
	local force_chooser_dir
	if Device:isAndroid() then
		force_chooser_dir = Device.home_dir
	end

	require("ui/downloadmgr"):new {
		onConfirm = function(inbox)
			logger.info("set opds sync folder", inbox)
			browser.settings.sync_dir = inbox
			StateManager.getInstance():markDirty()
		end,
	}:chooseDir(force_chooser_dir)
end

--- Show dialog to set file types to sync
-- @param browser table OPDSBrowser instance
function SyncManager.showFiletypesDialog(browser)
	local input = browser.settings.filetypes
	local dialog
	dialog = InputDialog:new {
		title = _("File types to sync"),
		description = _("A comma separated list of desired filetypes"),
		input_hint = _("epub, mobi"),
		input = input,
		buttons = {
			{
				{
					text = _("Cancel"),
					id = "close",
					callback = function()
						UIManager:close(dialog)
					end,
				},
				{
					text = _("Save"),
					is_enter_default = true,
					callback = function()
						local str = dialog:getInputText()
						browser.settings.filetypes = str ~= "" and str or nil
						StateManager.getInstance():markDirty()
						UIManager:close(dialog)
					end,
				},
			},
		},
	}
	UIManager:show(dialog)
	dialog:onShowKeyboard()
end

--- Parse filetypes string into a lookup table
-- Types are lowercase in the table: KOReader matches extensions without regard to case, and a server can
-- send `.EPUB` as well as `.epub`.
-- @param filetypes_str string Comma-separated list of filetypes
-- @return table|nil Lookup table of filetypes, or nil if no filter
function SyncManager.parseFiletypes(filetypes_str)
	if not filetypes_str then
		return nil
	end

	local file_list = {}
	for filetype in util.gsplit(filetypes_str, ",") do
		filetype = util.trim(filetype):lower()
		if filetype ~= "" then
			file_list[filetype] = true
		end
	end
	-- A field with nothing but spaces and commas filters nothing
	if next(file_list) == nil then
		return nil
	end
	return file_list
end

--- Check if sync is properly configured and start sync process
-- @param browser table OPDSBrowser instance
-- @param server_idx number|nil Place in browser.servers of the one catalog to sync (nil for all set to sync)
function SyncManager.checkAndStartSync(browser, server_idx)
	if not browser.settings.sync_dir then
		UIManager:show(InfoMessage:new {
			text = _("Please choose a folder for sync downloads first.\n\nOpen the menu at the top left of the list of catalogs and tap \"Set sync folder\"."),
		})
		return
	end

	local servers_to_sync = {}
	if server_idx then
		-- A specific server is synced even when its sync option is off
		servers_to_sync[1] = browser.servers[server_idx]
	else
		for _, server in ipairs(browser.servers) do
			if server.sync then
				table.insert(servers_to_sync, server)
			end
		end
	end

	if #servers_to_sync == 0 then
		UIManager:show(InfoMessage:new {
			text = _("No catalogs are set to sync.\n\nLong-press a catalog, tap Edit and tick “Sync catalog”."),
		})
		return
	end

	browser.sync = true
	local info = InfoMessage:new {
		text = _("Synchronizing lists…"),
	}
	UIManager:show(info)
	UIManager:forceRePaint()

	-- A failing feed must not leave the progress message on screen or the browser stuck in sync mode.
	local ok, err = pcall(function()
		for _, server in ipairs(servers_to_sync) do
			SyncManager.fillPendingSyncs(browser, server)
		end
	end)

	UIManager:close(info)
	browser.sync = false

	if not ok then
		logger.err("OPDS Plus: sync failed:", err)
		UIManager:show(InfoMessage:new {
			text = T(_("Sync failed:\n%1"), tostring(err)),
		})
		return
	end

	if #browser.pending_syncs > 0 then
		Trapper:wrap(function()
			SyncManager.downloadPendingSyncs(browser)
		end)
	else
		UIManager:show(InfoMessage:new {
			text = _("Up to date!"),
		})
	end
end

--- Fill pending syncs list for a specific server
-- @param browser table OPDSBrowser instance
-- @param server table Server configuration
function SyncManager.fillPendingSyncs(browser, server)
	-- Set browser context for this server
	browser.root_catalog_password  = server.password
	browser.root_catalog_raw_names = server.raw_names
	browser.root_catalog_username  = server.username
	browser.root_catalog_title     = server.title
	browser.root_catalog_url       = server.url
	browser.root_catalog_folder_template = server.folder_template
	browser.root_catalog_headers   = server.headers
	browser.root_catalog_cache_offline = server.cache_offline
	browser.sync_server            = server
	browser.sync_server_list       = browser.sync_server_list or {}
	browser.sync_max_dl            = browser.settings.sync_max_dl or Constants.SYNC.DEFAULT_MAX_DOWNLOADS

	local file_list                = SyncManager.parseFiletypes(browser.settings.filetypes)
	local new_last_download        = nil
	local dl_count                 = 1

	local sync_list                = SyncManager.getSyncDownloadList(browser)

	-- A catalog whose own page lists no books, only links to other feeds, finds nothing above. Unless that is
	-- turned off for the catalog, the books of the feeds it links to are synced instead.
	local from_linked_feeds        = false
	if sync_list and #sync_list == 0 and SyncManager.syncsLinkedFeeds(server) then
		local linked_books = SyncManager.getLinkedFeedsSyncList(browser, server.url)
		if linked_books then
			sync_list = linked_books
			from_linked_feeds = true
		end
	end

	if sync_list then
		for i, entry in ipairs(sync_list) do
			local item = entry
			if not from_linked_feeds then
				item = SyncManager.getBookFromBookPage(browser, entry)
			end

			for j, link in ipairs(item.acquisitions) do
				-- Only save first link in case of several file types. Books from several feeds have no single
				-- newest book, so their catalog gets no marker.
				if i == 1 and j == 1 and not from_linked_feeds then
					new_last_download = link.href
				end
				local filetype = DownloadManager.getFiletype(link)
				if filetype then
					if not file_list or file_list[filetype:lower()] then
						local filename = browser:getFileName(entry)
						local download_path = browser:getLocalDownloadPath(filename, filetype, link.href, item)
						-- With no marker to stop at, books already on the device are left out instead
						local skip = from_linked_feeds and not browser.sync_force
							and SyncManager.isOnDevice(browser, item, download_path)
						if not skip and dl_count <= browser.sync_max_dl then
							table.insert(browser.pending_syncs, {
								file = download_path,
								url = link.href,
								username = browser.root_catalog_username,
								password = browser.root_catalog_password,
								catalog = server.url,
								info = CatalogUtils.getDescription(item),
								metadata = CatalogUtils.getBookMetadata(item),
								library_id = DownloadManager.bookId(browser, item),
								-- Pending syncs are kept: the sync folder may change before they are downloaded
								base_dir = browser.settings.sync_dir,
							})
							dl_count = dl_count + 1
						end
						break
					end
				end
			end
		end
	end

	browser.sync_server_list[server.url] = true
	if new_last_download then
		logger.dbg("Updating opds last download for server", server.title, "to", new_last_download)
		browser:updateFieldInCatalog(server, "last_download", new_last_download)
	end
end

--- Whether sync goes through the feeds a catalog links to when its own page lists no books.
-- On unless turned off in the catalog's Edit dialog.
-- @param server table Server configuration
-- @return boolean
function SyncManager.syncsLinkedFeeds(server)
	return server.sync_linked_feeds ~= false
end

--- The book a feed entry stands for. Project Gutenberg lists each book as a link to a feed about that one book.
-- @param browser table OPDSBrowser instance
-- @param entry table Feed entry
-- @return table The entry of the book in that feed, or the entry itself
function SyncManager.getBookFromBookPage(browser, entry)
	local sub_table = {}
	if entry.url then
		sub_table = SyncManager.getSyncDownloadList(browser, entry.url) or {}
	end
	if #sub_table > 0 then
		-- Second element has most options, but a sub-feed may only have one entry
		return sub_table[2] or sub_table[1]
	end
	return entry
end

--- Whether a book is on the device already: one the plugin downloaded before (as the "downloaded" marks of the
-- browser find it), or any file where sync would save it.
-- @param browser table OPDSBrowser instance
-- @param item table Feed entry of the book
-- @param download_path string Where sync would save it
-- @return boolean
function SyncManager.isOnDevice(browser, item, download_path)
	return DownloadManager.findDownloaded(browser, item) ~= nil
		or lfs.attributes(download_path, "mode") == "file"
end

-- An entry with something to download
local function hasDownloadLink(entry)
	local first = entry.acquisitions and entry.acquisitions[1]
	return first ~= nil and first.href ~= nil
end

-- An entry with nothing to download, only an address
local function isLinkOnly(entry)
	return entry.url ~= nil and (entry.acquisitions == nil or #entry.acquisitions == 0)
end

-- A Project Gutenberg book: a link to a feed about that one book (see getBookFromBookPage)
local function isBookPage(entry)
	return isLinkOnly(entry) and util.stringEndsWith(entry.url, ".opds")
end

-- A link to another feed, such as one catalog of a combined feed or a category. The entry about signing in,
-- which a page may end with, is not one.
local function isFeedLink(entry)
	return isLinkOnly(entry) and not isBookPage(entry) and not entry.authentication
end

-- Whether a feed lists no books, only links to other feeds
local function onlyLinksToFeeds(items)
	local has_feed_link = false
	for _, entry in ipairs(items) do
		if hasDownloadLink(entry) or isBookPage(entry) then
			return false
		end
		has_feed_link = has_feed_link or isFeedLink(entry)
	end
	return has_feed_link
end

-- The entries of a feed, or nil when it can't be loaded, so that one broken feed doesn't stop the sync
local function loadFeed(browser, url)
	local ok, items = pcall(browser.genItemTableFromURL, browser, url)
	if not ok or type(items) ~= "table" then
		logger.warn("OPDS Plus: sync could not load feed", url, items)
		return nil
	end
	return items
end

--- Get the books of a catalog whose own page lists none, only links to other feeds: a combined feed, or a
-- start page with categories.
-- Feeds are opened in the order they are found, each with its next pages, down to
-- Constants.SYNC.LINKED_FEEDS_MAX_DEPTH links below the catalog's page. No more than
-- Constants.SYNC.LINKED_FEEDS_MAX_PAGES feed pages are opened, the catalog's page included, and none twice.
-- Project Gutenberg's book pages are not opened.
-- @param browser table OPDSBrowser instance
-- @param root_url string The catalog's own page
-- @return table|nil The books, each once, or nil when the catalog's page lists books or links to no feed
function SyncManager.getLinkedFeedsSyncList(browser, root_url)
	local root = loadFeed(browser, root_url)
	if not root or not onlyLinksToFeeds(root) then
		return nil
	end

	local books = {}
	local found = {}                  -- download link -> true, for the books in `books`
	local opened = {}                 -- feed page -> true
	local to_open = { { url = root_url, depth = 0 } }
	local pages_opened = 0

	while #to_open > 0 and pages_opened < Constants.SYNC.LINKED_FEEDS_MAX_PAGES do
		local page = table.remove(to_open, 1)
		if not opened[page.url] then
			opened[page.url] = true
			pages_opened = pages_opened + 1

			-- The catalog's own page is loaded already
			local items = page.url == root_url and root or loadFeed(browser, page.url)
			local new_books = 0
			for _, entry in ipairs(items or {}) do
				if hasDownloadLink(entry) then
					local href = entry.acquisitions[1].href
					if not found[href] then
						found[href] = true
						table.insert(books, entry)
						new_books = new_books + 1
					end
				elseif isFeedLink(entry) and page.depth < Constants.SYNC.LINKED_FEEDS_MAX_DEPTH then
					table.insert(to_open, { url = entry.url, depth = page.depth + 1 })
				end
			end
			local next_page = items and items.hrefs and items.hrefs.next
			if next_page then
				table.insert(to_open, { url = next_page, depth = page.depth })
			end
			logger.dbg("OPDS Plus: sync found", new_books, "books in", page.url)
		end
	end

	logger.dbg("OPDS Plus: sync opened", pages_opened, "feed pages and found", #books, "books")
	return books
end

--- Get list of books to download for sync
-- @param browser table OPDSBrowser instance
-- @param url_arg string|nil URL to fetch (nil uses sync_server.url)
-- @return table|nil List of entries to sync, or nil if up to date
function SyncManager.getSyncDownloadList(browser, url_arg)
	local sync_table = {}
	local fetch_url = url_arg or browser.sync_server.url
	local sub_table
	local up_to_date = false

	while #sync_table < browser.sync_max_dl and not up_to_date do
		sub_table = browser:genItemTableFromURL(fetch_url)

		-- Handle timeout
		if #sub_table == 0 then
			return sync_table
		end

		local count = 1
		local acquisitions_empty = false

		-- Handle Project Gutenberg style entries
		-- Entries without links (e.g. a notice at the top of the feed) have no url and no acquisitions
		while #sub_table[count].acquisitions == 0 do
			local entry_url = sub_table[count].url
			if entry_url and util.stringEndsWith(entry_url, ".opds") then
				acquisitions_empty = true
				break
			end
			if count == #sub_table then
				return sync_table
			end
			count = count + 1
		end

		-- First entry in table is the newest
		-- If already downloaded, return
		local first_href
		if acquisitions_empty then
			first_href = sub_table[count].url
		else
			first_href = sub_table[count].acquisitions[1].href
		end

		if first_href == browser.sync_server.last_download and not browser.sync_force then
			return nil
		end

		local href
		for i, entry in ipairs(sub_table) do
			if acquisitions_empty then
				if i >= count then
					href = entry.url
				else
					href = nil
				end
			else
				href = entry.acquisitions[1] and entry.acquisitions[1].href
			end

			if href then
				if href == browser.sync_server.last_download and not browser.sync_force then
					up_to_date = true
					break
				else
					table.insert(sync_table, entry)
				end
			end
		end

		if not sub_table.hrefs.next then
			break
		end
		fetch_url = sub_table.hrefs.next
	end

	return sync_table
end

--- Download all pending sync items and handle duplicates
-- @param browser table OPDSBrowser instance
function SyncManager.downloadPendingSyncs(browser)
	local dl_list = browser.pending_syncs
	local duplicate_list = DownloadManager.downloadPendingSyncs(browser, dl_list)

	if duplicate_list and #duplicate_list > 0 then
		SyncManager.showDuplicateFilesDialog(browser, dl_list, duplicate_list)
	end
end

--- Show dialog for handling duplicate files during sync
-- @param browser table OPDSBrowser instance
-- @param dl_list table Download list
-- @param duplicate_list table List of duplicate files
function SyncManager.showDuplicateFilesDialog(browser, dl_list, duplicate_list)
	local duplicate_files = { _("These files are already on the device:") }
	for _, entry in ipairs(duplicate_list) do
		table.insert(duplicate_files, entry.file)
	end
	local text = table.concat(duplicate_files, "\n")

	local textviewer
	textviewer = TextViewer:new {
		title = _("Duplicate files"),
		text = text,
		buttons_table = {
			{
				{
					text = _("Do nothing"),
					callback = function()
						textviewer:onClose()
					end
				},
				{
					text = _("Overwrite"),
					callback = function()
						browser.sync_force = true
						textviewer:onClose()
						for _, entry in ipairs(duplicate_list) do
							table.insert(dl_list, entry)
						end
						Trapper:wrap(function()
							DownloadManager.downloadPendingSyncs(browser, dl_list)
						end)
					end
				},
				{
					text = _("Download copies"),
					callback = function()
						browser.sync_force = true
						textviewer:onClose()
						-- Next to each book, which download subfolders may have put in a folder of its own
						for _, entry in ipairs(duplicate_list) do
							local folder, file_name = util.splitFilePathName(entry.file)
							util.makePath(folder .. "copies")
							entry.file = folder .. "copies/" .. file_name
							table.insert(dl_list, entry)
						end

						Trapper:wrap(function()
							DownloadManager.downloadPendingSyncs(browser, dl_list)
						end)
					end
				},
			},
		},
	}
	UIManager:show(textviewer)
end

return SyncManager
