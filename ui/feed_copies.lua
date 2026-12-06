-- How the browser uses saved copies of catalog pages (services/feed_cache.lua): which pages it loads from
-- their copy, the background checks of copies shown while connected, and redrawing a page whose server
-- copy changed.
--
-- A page is loaded in one of four ways:
--   "online"  from the server (a saved copy still stands in when the server does not answer);
--   "connect" Wi-Fi is off and the page has no copy: ask for Wi-Fi, then load it from the server;
--   "offline" Wi-Fi is off: only the saved copy is shown;
--   "saved"   the saved copy is shown at once and checked with the server in the background.
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local CatalogLoader = require("services.catalog_loader")
local FeedCache = require("services.feed_cache")
local FeedFetcher = require("core.feed_fetcher")
local Constants = require("models.constants")
local CatalogUtils = require("utils.catalog_utils")
local RequestHeaders = require("utils.request_headers")

local FeedCopies = {}

--- How to load a page (see the top of this file)
-- @param online boolean|nil Leave the saved copy out (it has gone)
function FeedCopies.mode(browser, url, context, online)
	local copy = not online and context.feed_cache ~= nil
		and FeedFetcher.hasCopy(url, context.username, context.password, context.basic_auth_origin)
	if not NetworkMgr:isConnected() then
		return copy and "offline" or "connect"
	end
	local settings = browser.settings or {}
	if copy and settings.feed_cache_saved_first ~= false and CatalogLoader.canRevalidate() then
		return "saved"
	end
	return "online"
end

--- The context to load a page with in `mode`
function FeedCopies.contextFor(mode, context)
	if mode ~= "offline" and mode ~= "saved" then
		return context
	end
	local copy = {}
	for name, value in pairs(context) do copy[name] = value end
	copy.cache_only = true
	return copy
end

--- Whether the page in `packet` is a saved copy shown without the server
function FeedCopies.isOffline(mode, packet)
	return mode == "offline" or (packet ~= nil and packet.copy ~= nil and packet.copy.stale == true)
end

local function runNext(browser, checks)
	if checks.running or #checks.pending == 0 then
		return
	end
	local check = table.remove(checks.pending, 1)
	local running = {}
	checks.running = running
	running.task = CatalogLoader.revalidate(check.url, check.context, function(result)
		if checks.running ~= running then return end
		checks.running = nil
		checks.queued[check.url] = nil
		FeedCopies.checked(browser, check.url, result)
		runNext(browser, checks)
	end)
	if not running.task then
		checks.running = nil
		checks.pending, checks.queued = {}, {}
	end
end

local function check(browser, url, context)
	local checks = browser._copy_checks
	if not checks then
		checks = { pending = {}, queued = {} }
		browser._copy_checks = checks
	end
	if checks.queued[url] or #checks.pending >= Constants.FEED_CACHE.MAX_REVALIDATE then
		return
	end
	checks.queued[url] = true
	checks.pending[#checks.pending + 1] = { url = url, context = context }
	runNext(browser, checks)
end

--- Remember what a page shown from its saved copy shows, and check the copy with the server.
-- The pages of what the browser shows (its first page and the pages appended to it) form a view. A view
-- shown again because the server changed (`refreshed`) is not shown again a second time, and pages checked
-- for it are not checked again: a feed that changes on every request (random books) would never settle.
function FeedCopies.watch(browser, url, context, items, refreshed)
	local view = browser._copy_view
	if not view or view.table ~= browser.item_table then
		view = {
			table = browser.item_table,
			signatures = {},
			checked = refreshed and view and view.checked or {},
			refreshed = refreshed,
		}
		browser._copy_view = view
	end
	view.signatures[url] = CatalogUtils.itemsSignature(items)
	if not view.checked[url] then
		check(browser, url, context)
	end
end

--- What the server said about a page shown from its copy. The page is shown again from the updated copies
-- when it changed and nothing else is going on: the reader is still on the first page of it, with no dialog
-- open, no books selected and nothing loading.
function FeedCopies.checked(browser, url, result)
	local view = browser._copy_view
	if not result or not result.ok or not view or view.table ~= browser.item_table then
		return
	end
	view.checked[url] = true
	local shown = view.signatures[url]
	if not shown or shown == result.signature or view.refreshed then
		return
	end
	if browser.selection or browser._catalog_job or (browser.page or 1) > 1
		or UIManager:getTopmostVisibleWidget() ~= browser then
		return
	end
	local path = browser.paths and browser.paths[#browser.paths]
	if path then
		browser:updateCatalog(path.url, true, { title = browser.catalog_title, refresh = true })
	end
end

--- Stop checking pages (the browser closes or goes back to the list of catalogs)
function FeedCopies.stop(browser)
	local checks = browser._copy_checks
	browser._copy_checks, browser._copy_view = nil, nil
	if checks then
		checks.pending = {}
		local running = checks.running
		checks.running = nil
		if running and running.task then running.task.cancel() end
	end
end

local function headersOf(server)
	local parts = {}
	for _, header in ipairs(RequestHeaders.copy(server.headers) or {}) do
		parts[#parts + 1] = tostring(header.name) .. "\n" .. tostring(header.value)
	end
	return table.concat(parts, "\n\n")
end

--- Forget the saved pages of a catalog that was deleted (`new` nil) or whose address, credentials, custom
-- headers or choice to keep copies changed
function FeedCopies.forgetCatalog(old, new)
	if type(old) ~= "table" or not old.url then
		return
	end
	if new and old.url == new.url and old.username == new.username and old.password == new.password
		and headersOf(old) == headersOf(new)
		and CatalogUtils.keepsOfflineCopies(old) == CatalogUtils.keepsOfflineCopies(new) then
		return
	end
	FeedCache.purgeCatalog(old.url)
end

return FeedCopies
