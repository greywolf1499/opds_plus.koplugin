-- Feed Fetcher for OPDS Browser
-- Handles all HTTP requests, caching, and feed parsing

local BD = require("ui/bidi")
local Cache = require("cache")
local DocumentRegistry = require("document/documentregistry")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local socket = require("socket")
local socketutil = require("socketutil")
local _ = require("gettext")
local T = require("ffi/util").template

local OPDSParser = require("core.parser")
local Constants = require("models.constants")
local HttpClient = require("services.http_client")
local FeedCache = require("services.feed_cache")
local RequestHeaders = require("utils.request_headers")
local UrlUtils = require("utils.url_utils")
local FileUtils = require("utils.file_utils")
local Result = require("utils.result")
local AuthDocument = require("utils.auth_document")
local url = require("socket.url")

local FeedFetcher = {}

-- Create the catalog cache
local CatalogCache = Cache:new {
	slots = Constants.CACHE_SLOTS,
}

-- Servers (by origin) that refused a catalog request for its Accept header: until KOReader restarts their
-- catalogs are asked for without one, as before the plugin sent it
local refuses_accept = {}

local function reportError(message, state)
	if state then
		state.errors[#state.errors + 1] = message
	elseif message.authentication then
		UIManager:show(require("ui/widget/textviewer"):new {
			title = _("Authentication information"), text = message.text,
		})
	else
		UIManager:show(InfoMessage:new(message))
	end
end

--- State a background reader fills in and hands back to the UI process.
-- Saved copies on disk (services/feed_cache.lua) are used only when `disk` is set, to
-- { catalog = <catalog URL>, max_bytes = <size of all copies> }; with `cache_only` they are used without
-- the network. What the reader learns is collected in disk_writes/disk_touches (copy key -> page; false in
-- disk_writes: remove the copy), the addresses with no copy in `missing`, and in
-- `served_copy`/`stale`/`saved_at` whether and which copies were shown instead of the server's answer.
function FeedFetcher.newRequestState(basic_auth_origin)
	return {
		cache = {}, refuses_accept = {}, errors = {}, basic_auth_origin = basic_auth_origin,
		disk_writes = {}, disk_touches = {}, missing = {},
	}
end

-- A background reader returns its cache/negotiation changes and messages to the UI process.
-- @param options table|nil { quiet = true } to keep the messages to itself (a check in the background)
function FeedFetcher.applyRequestState(state, options)
	for key, value in pairs(state.cache) do CatalogCache:insert(key, value) end
	for origin in pairs(state.refuses_accept) do refuses_accept[origin] = true end
	local max_bytes = state.disk and state.disk.max_bytes
	for key, page in pairs(state.disk_writes or {}) do
		if page then
			FeedCache.put(key, page, max_bytes)
		else
			FeedCache.remove(key)
		end
	end
	for key, page in pairs(state.disk_touches or {}) do
		-- The server confirmed `page`: the saved copy is marked when it is that version, and replaced otherwise
		if not FeedCache.touch(key, page) then
			FeedCache.put(key, page, max_bytes)
		end
	end
	if not (options and options.quiet) then
		for __, message in ipairs(state.errors) do reportError(message) end
	end
end

--- The key a catalog page is kept under in memory.
function FeedFetcher.cacheKey(item_url, username, password, basic_auth_origin)
	return "opds|catalog|" .. HttpClient.cacheKey(UrlUtils.stripFragment(item_url), username, password,
		basic_auth_origin)
end

--- The key a catalog page's copy is saved under on disk. Only the custom headers of its own server count, so
-- editing another catalog's headers keeps the copies (the key kept in memory covers every catalog's).
function FeedFetcher.copyKey(item_url, username, password, basic_auth_origin)
	return "opds|copy|" .. HttpClient.ownCacheKey(UrlUtils.stripFragment(item_url), username, password,
		basic_auth_origin)
end

--- Whether a copy of the page is saved on disk.
function FeedFetcher.hasCopy(item_url, username, password, basic_auth_origin)
	return FeedCache.has(FeedFetcher.copyKey(item_url, username, password, basic_auth_origin))
end

-- Whether a page can be saved under its copy key: not when a redirect brought it from another server
-- that has custom headers, which that key does not cover.
local function copyKeyCovers(item_url, response_url)
	if not response_url or RequestHeaders.originKey(response_url) == RequestHeaders.originKey(item_url) then
		return true
	end
	return not HttpClient.hasCustomHeaders(response_url)
end

-- Whether the custom headers of the catalog a URL belongs to set Accept themselves
local function catalogSetsAccept(item_url)
	for __, header in ipairs(HttpClient.customHeadersFor(item_url) or {}) do
		if type(header) == "table" and type(header.name) == "string" and header.name:lower() == "accept"
			and RequestHeaders.validate(header.name, header.value) then
			return true
		end
	end
	return false
end

local function refusedAccept(code)
	return code == Constants.HTTP_STATUS.NOT_ACCEPTABLE or code == Constants.HTTP_STATUS.UNSUPPORTED_MEDIA_TYPE
end

-- Fetch raw XML feed from URL
-- @param item_url string URL to fetch from
-- @param headers_only boolean If true, only fetch headers (HEAD request)
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @param cached table|nil Earlier copy of the feed ({ xml, etag, last_modified }) the server may confirm
-- unchanged; with stale_ok it is also returned when the server can't be reached or fails (5xx)
-- @param state table|nil Collect changes and messages for a background reader
-- @return string|table XML content or headers, nil on error
-- @return table|nil Response headers of a GET
-- @return string|nil Final response URL
-- @return boolean|nil Whether authentication information was handled
-- @return boolean|nil Whether the copy was returned because the server could not answer
function FeedFetcher.fetchFeed(item_url, headers_only, username, password, cached, state, basic_auth_origin)
	item_url = UrlUtils.stripFragment(item_url)
	if basic_auth_origin == nil and state then basic_auth_origin = state.basic_auth_origin end
	socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
	local own_headers = { ["Accept-Encoding"] = "identity" }
	if cached and not headers_only then
		own_headers["If-None-Match"] = cached.etag
		own_headers["If-Modified-Since"] = cached.last_modified
	end
	-- Only catalogs are negotiated: a HEAD request asks about a book
	local origin = RequestHeaders.originKey(item_url)
	local send_accept = not headers_only and not (origin and refuses_accept[origin])
		and not catalogSetsAccept(item_url)
	if send_accept then
		own_headers["Accept"] = Constants.CATALOG_ACCEPT
	end
	-- Redirects are followed by the client rather than by LuaSocket, which drops the credentials of a
	-- redirect to the same server and sends the custom headers of the catalog to any other
	local function get()
		return socket.skip(1, HttpClient.request({
			url      = item_url,
			method   = headers_only and "HEAD" or "GET",
			headers  = own_headers,
			user     = username,
			password = password,
		}, { basic_auth_origin = basic_auth_origin }))
	end
	local code, headers, status, info = get()
	if send_accept and refusedAccept(code) then
		logger.info("OPDS: the server refused the catalog Accept header, asking again without it:", item_url)
		if origin then
			refuses_accept[origin] = true
			if state then state.refuses_accept[origin] = true end
		end
		own_headers["Accept"] = nil
		code, headers, status, info = get()
	end
	socketutil:reset_timeout()

	if headers_only then
		return headers
	end

	if cached and code == Constants.HTTP_STATUS.NOT_MODIFIED then
		return cached.xml, headers, cached.response_url
	end

	-- No answer (a string error from LuaSocket) or a server error: the saved copy is better than nothing
	if cached and cached.stale_ok and (type(code) ~= "number" or code >= 500) then
		logger.info("OPDS: showing the saved copy, the server did not answer:", item_url, status or code)
		return cached.xml, nil, cached.response_url, nil, true
	end

	if code == Constants.HTTP_STATUS.OK or code == Constants.HTTP_STATUS.UNAUTHORIZED then
		local document, recognized, err = AuthDocument.parse(info.body, headers and headers["content-type"])
		if not recognized and code == Constants.HTTP_STATUS.UNAUTHORIZED then
			local link = AuthDocument.headerLink(headers and headers.link)
			if link then
				recognized = true
				document, err = require("services.authentication").fetch(url.absolute(info.url, link), info.url)
			end
		end
		if recognized then
			logger.info("OPDS: authentication discovery response")
			reportError({ text = document and AuthDocument.describe(document) or err,
				authentication = document ~= nil }, state)
			return nil, nil, nil, true
		end
	end

	if code == Constants.HTTP_STATUS.OK then
		local xml = info.body
		return xml ~= "" and xml, headers, info.url
	end

	-- Handle errors
	local text, icon
	if headers and headers.location and code == Constants.HTTP_STATUS.MOVED_PERMANENTLY then
		text = T(_("The catalog has been permanently moved. Please update catalog URL to '%1'."),
			BD.url(headers.location))
	elseif headers and headers.location and code == Constants.HTTP_STATUS.FOUND
		and info.url:match("^https")
		and headers.location:match("^http[^s]") then
		text = T(
			_(
				"Insecure HTTPS → HTTP downgrade attempted by redirect from:\n\n'%1'\n\nto\n\n'%2'.\n\nPlease inform the server administrator that many clients disallow this because it could be a downgrade attack."),
			BD.url(info.url), BD.url(headers.location))
		icon = "notice-warning"
	else
		local error_message = {
			["401"] = _("Authentication required for catalog. Please add a username and password."),
			["403"] = _("Failed to authenticate. Please check your username and password."),
			["404"] = _("Catalog not found."),
			["406"] = _("Cannot get catalog. Server refuses to serve uncompressed content."),
		}
		text = code and error_message[tostring(code)] or
			T(_("Cannot get catalog. Server response status: %1."), status or code)
	end

	reportError({
		text = text,
		icon = icon,
		-- Lets Search all catalogs tell a refused login (401, 403) from other failures
		http_status = type(code) == "number" and code or nil,
	}, state)
	logger.dbg(string.format("OPDS: Failed to fetch catalog `%s`: %s", item_url, text))

	return nil
end

--- Tell whether a payload is an HTML page (a login page, a web reader, an error page) rather than a feed
-- @param text string Payload
-- @return boolean
function FeedFetcher.isWebPage(text)
	if type(text) ~= "string" then return false end
	local head = text:sub(1, 1024):gsub("^\239\187\191", ""):lower()
	-- Past an XML declaration and comments, an XHTML page starts the same way
	head = head:gsub("^%s*<%?xml.-%?>", "")
	repeat
		local stripped = head:gsub("^%s*<!%-%-.-%-%->", "", 1)
		local changed = stripped ~= head
		head = stripped
	until not changed
	head = head:match("^%s*(.*)$")
	return head:match("^<!doctype%s+html[%s>]") ~= nil or head:match("^<html[%s>]") ~= nil
end

-- Parse feed with caching support
-- @param item_url string URL to fetch and parse
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @param debug_callback function|nil Optional debug logging callback
-- @return table Parsed feed or nil on error
-- @return boolean|nil Whether authentication information was handled instead of a catalog
function FeedFetcher.parseFeed(item_url, username, password, debug_callback, state, basic_auth_origin)
	-- One request per feed: a server that tags or dates its feeds answers "not modified" when the copy
	-- kept here is still current, and one that does not just sends the feed.
	item_url = UrlUtils.stripFragment(item_url)
	if basic_auth_origin == nil and state then basic_auth_origin = state.basic_auth_origin end
	local key = FeedFetcher.cacheKey(item_url, username, password, basic_auth_origin)
	local disk = state and state.disk
	local copy_key = disk and FeedFetcher.copyKey(item_url, username, password, basic_auth_origin)
	local cached, saved, feed, headers, response_url, authentication, from_copy
	if state and state.cache_only then
		-- Without the network: the saved copy or nothing, and no message (the browser decides what next)
		saved = disk and FeedCache.get(copy_key)
		if not saved then
			state.missing[item_url] = true
			return nil
		end
		cached, feed, response_url, from_copy = saved, saved.xml, saved.response_url, true
	else
		cached = CatalogCache:check(key)
		if not cached and disk then
			saved = FeedCache.get(copy_key)
			cached = saved
		end
		local offered = cached
		if cached and disk then
			offered = { stale_ok = true }
			for name, value in pairs(cached) do offered[name] = value end
		end
		feed, headers, response_url, authentication, from_copy = FeedFetcher.fetchFeed(
			item_url, false, username, password, offered, state, basic_auth_origin)
		if from_copy then state.stale = true end
	end
	local content_type = headers and headers["content-type"]
	local authentication_link = AuthDocument.headerLink(headers and headers.link)
	local fresh = false

	if feed and cached and feed == cached.xml then
		content_type = cached.content_type or content_type
		authentication_link = authentication_link or cached.authentication_link
		if from_copy then
			state.served_copy = true
			if saved and saved.saved_at then
				state.saved_at = math.min(state.saved_at or saved.saved_at, saved.saved_at)
			end
		elseif disk and not copyKeyCovers(item_url, response_url) then
			state.disk_writes[copy_key] = false
		elseif disk then
			-- The server confirmed the copy it was asked about (the one in memory, or else the saved one):
			-- the saved copy counts as saved now if it is that one, and is replaced by it otherwise
			local page = { url = item_url, catalog = disk.catalog }
			for __, name in ipairs({ "xml", "etag", "last_modified", "content_type", "authentication_link", "response_url" }) do
				page[name] = cached[name]
			end
			state.disk_touches[copy_key] = page
			if saved and (saved.etag or saved.last_modified) then
				CatalogCache:insert(key, saved)
				state.cache[key] = saved
			end
		end
		if debug_callback then
			debug_callback("Cache hit for", item_url)
		end
	elseif feed then
		fresh = true
		if headers and (headers["etag"] or headers["last-modified"]) then
			local entry = {
				xml = feed,
				etag = headers["etag"],
				last_modified = headers["last-modified"],
				content_type = content_type,
				authentication_link = authentication_link,
				response_url = response_url ~= item_url and response_url or nil,
			}
			CatalogCache:insert(key, entry)
			if state then state.cache[key] = entry end
		end
	end

	if not feed then
		return nil, authentication
	end

	if FeedFetcher.isWebPage(feed) then
		logger.dbg("OPDS: a web page came back instead of a catalog:", item_url, content_type)
		reportError({
			text = T(_("This address is a web page, not an OPDS catalog:\n\n%1\n\nCheck the catalog URL; the server's documentation gives the address of its OPDS feed."),
				BD.url(item_url)),
		}, state)
		return nil
	end

	local parsed = OPDSParser:parse(feed, content_type)

	-- Saved once it parsed: a page that can't be read is not kept to be shown again
	if fresh and disk and parsed then
		state.disk_writes[copy_key] = copyKeyCovers(item_url, response_url) and {
			xml = feed,
			url = item_url,
			catalog = disk.catalog,
			etag = headers and headers["etag"],
			last_modified = headers and headers["last-modified"],
			content_type = content_type,
			authentication_link = authentication_link,
			response_url = response_url ~= item_url and response_url or nil,
		}
	end
	authentication_link = authentication_link or AuthDocument.feedLink(parsed)
	parsed._opdsplus_authentication = authentication_link and {
		url = url.absolute(response_url or item_url, authentication_link),
		source = response_url or item_url,
	} or nil
	return parsed
end

-- Parse feed with Result-based error handling
-- @param item_url string URL to fetch and parse
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @param debug_callback function|nil Optional debug logging callback
-- @return Result Result with parsed feed or error
function FeedFetcher.parseFeedResult(item_url, username, password, debug_callback, state, basic_auth_origin)
	local authentication
	local result = Result.wrapPcall(function()
		local feed
		feed, authentication = FeedFetcher.parseFeed(item_url, username, password, debug_callback, state, basic_auth_origin)
		return feed
	end)()

	-- Convert nil success to error
	if result:isOk() and result.value == nil then
		if authentication then return Result.err("Authentication information displayed", "AUTH_DOCUMENT") end
		if state and state.missing and state.missing[UrlUtils.stripFragment(item_url)] then
			return Result.err("No saved copy", "NO_COPY")
		end
		return Result.err("Failed to fetch or parse feed")
	end

	return result
end

-- Extract server filename from URL headers
-- @param item_url string URL to check
-- @param filetype string|nil Desired file extension
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @return string Filename extracted from server or URL
function FeedFetcher.getServerFileName(item_url, filetype, username, password, basic_auth_origin)
	local headers = FeedFetcher.fetchFeed(item_url, true, username, password, nil, nil, basic_auth_origin)
	local filename

	if headers then
		filename = UrlUtils.parseContentDisposition(headers["content-disposition"])

		if not filename and headers["location"] then
			-- Same rules as for the address itself: no query string, and percent-escapes decoded
			local from_location = UrlUtils.extractFilename(headers["location"])
			if from_location ~= "" then
				filename = from_location
			end
		end
	end

	if not filename then
		filename = UrlUtils.extractFilename(item_url)
	end

	filename = FileUtils.ensureExtension(filename, filetype, function(suffix)
		return DocumentRegistry:hasProvider("dummy." .. suffix)
	end)

	return filename
end

-- Get OpenSearch template from descriptor URL
-- @param osd_url string OpenSearch descriptor URL
-- @param search_template_type string Expected template MIME type pattern
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @param debug_callback function|nil Optional debug logging callback
-- @return string|nil Search template URL with {searchTerms} placeholder
function FeedFetcher.getSearchTemplate(osd_url, search_template_type, username, password, debug_callback, state, basic_auth_origin)
	local search_descriptor = FeedFetcher.parseFeed(osd_url, username, password, debug_callback, state, basic_auth_origin)

	---@diagnostic disable-next-line: undefined-field
	if search_descriptor and search_descriptor.OpenSearchDescription and search_descriptor.OpenSearchDescription.Url then
		---@diagnostic disable-next-line: undefined-field
		for _, candidate in ipairs(search_descriptor.OpenSearchDescription.Url) do
			if candidate.type and candidate.template and candidate.type:find(search_template_type) then
				return candidate.template:gsub("{searchTerms}", "%%s")
			end
		end
	end

	return nil
end

-- Generate item table from URL (wrapper for common pattern)
-- @param item_url string URL to fetch catalog from
-- @param username string|nil Optional HTTP auth username
-- @param password string|nil Optional HTTP auth password
-- @param debug_callback function|nil Optional debug logging callback
-- @param catalog_parser function Function to parse catalog into item table
-- @param state table|nil Collect changes and messages instead of showing UI in the worker
-- @return table Item table suitable for menu display
function FeedFetcher.genItemTableFromURL(item_url, username, password, debug_callback, catalog_parser, state, basic_auth_origin)
	local result = FeedFetcher.parseFeedResult(item_url, username, password, debug_callback, state, basic_auth_origin)

	local catalog = result:unwrapOrElse(function(err)
		if result.code == "AUTH_DOCUMENT" or result.code == "NO_COPY" then return nil end
		logger.info("Cannot get catalog info from", item_url, err)
		reportError({
			text = T(_("Cannot get catalog info from %1"), (item_url and BD.url(item_url) or "nil")),
		}, state)
		return nil
	end)

	-- Call the provided catalog parser function
	-- Pass catalog and the item_url
	return catalog_parser(catalog, item_url)
end

-- Clear the catalog cache
function FeedFetcher.clearCache()
	CatalogCache:clear()
end

return FeedFetcher
