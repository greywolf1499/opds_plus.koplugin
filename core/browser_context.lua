-- Browser Context Factory for OPDS Browser
-- Centralizes creation of context objects passed to navigation and parsing functions
-- This eliminates repeated context building code (DRY principle)

local Constants = require("models.constants")
local CatalogUtils = require("utils.catalog_utils")
local Result = require("utils.result")
local RequestHeaders = require("utils.request_headers")

local BrowserContext = {}

--- Where pages of a catalog are saved: { catalog = <its URL>, max_bytes = <size of all copies> }, or nil
-- when saving is off or the catalog's pages are not kept (CatalogUtils.keepsOfflineCopies)
-- @param settings table|nil Plugin settings (feed_cache_enabled, feed_cache_max_mb)
-- @param catalog table|nil The catalog: url, username, password, headers, cache_offline
function BrowserContext.feedCache(settings, catalog)
	if type(catalog) ~= "table" or type(catalog.url) ~= "string"
		or (settings and settings.feed_cache_enabled == false) or not CatalogUtils.keepsOfflineCopies(catalog) then
		return nil
	end
	local mb = tonumber(settings and settings.feed_cache_max_mb)
	if not mb or mb <= 0 then mb = Constants.FEED_CACHE.DEFAULT_MAX_MB end
	return { catalog = catalog.url, max_bytes = math.floor(mb * 1024 * 1024) }
end

--- Create a parsing/navigation context from browser state
-- This context is passed to NavigationHandler and FeedFetcher functions
-- @param browser table OPDSBrowser instance or table with required fields
-- @return table Context object with all OPDS type constants and auth info
function BrowserContext.fromBrowser(browser)
	return {
		-- OPDS MIME type patterns
		catalog_type = browser.catalog_type,
		search_type = browser.search_type,
		search_template_type = browser.search_template_type,

		-- Relationship type patterns
		acquisition_rel = browser.acquisition_rel,
		borrow_rel = browser.borrow_rel,
		stream_rel = browser.stream_rel,
		facet_rel = browser.facet_rel,
		catalog_rel = browser.catalog_rel,

		-- Image relationship types
		thumbnail_rel = browser.thumbnail_rel,
		image_rel = browser.image_rel,

		-- Runtime state
		sync = browser.sync,
		prefer_large_covers = browser.settings and browser.settings.prefer_large_covers == true,
		navigation_thumbnails = not browser.settings or browser.settings.navigation_thumbnails ~= false,

		-- Authentication
		username = browser.root_catalog_username,
		password = browser.root_catalog_password,
		basic_auth_origin = RequestHeaders.originKey(browser.root_catalog_url) or false,

		-- Saved copies of the catalog's pages
		feed_cache = BrowserContext.feedCache(browser.settings, {
			url = browser.root_catalog_url,
			username = browser.root_catalog_username,
			password = browser.root_catalog_password,
			headers = browser.root_catalog_headers,
			cache_offline = browser.root_catalog_cache_offline,
		}),
	}
end

--- Create a minimal context for unauthenticated requests
-- Useful for public catalogs or initial discovery
-- @param browser table OPDSBrowser instance with type constants
-- @return table Context object without authentication
function BrowserContext.anonymous(browser)
	local context = BrowserContext.fromBrowser(browser)
	context.username = nil
	context.password = nil
	return context
end

--- Create a context with custom authentication
-- Useful when credentials differ from browser's root catalog
-- @param browser table OPDSBrowser instance with type constants
-- @param username string|nil Username for HTTP auth
-- @param password string|nil Password for HTTP auth
-- @return table Context object with custom credentials
function BrowserContext.withAuth(browser, username, password, catalog_url)
	local context = BrowserContext.fromBrowser(browser)
	context.username = username
	context.password = password
	context.basic_auth_origin = RequestHeaders.originKey(catalog_url) or false
	return context
end

--- Create a context for sync operations
-- Sets sync flag to true, which affects parsing behavior
-- @param browser table OPDSBrowser instance
-- @return table Context object with sync mode enabled
function BrowserContext.forSync(browser)
	local context = BrowserContext.fromBrowser(browser)
	context.sync = true
	return context
end

--- Validate that a context has all required fields
-- @param context table Context object to validate
-- @return Result Result.ok(context) if valid, Result.err(message) if invalid
function BrowserContext.validate(context)
	local required_fields = {
		"catalog_type",
		"search_type",
		"search_template_type",
		"acquisition_rel",
		"borrow_rel",
		"stream_rel",
		"facet_rel",
		"catalog_rel",
		"thumbnail_rel",
		"image_rel",
	}

	for _, field in ipairs(required_fields) do
		if context[field] == nil then
			return Result.err("Missing required field: " .. field)
		end
	end

	return Result.ok(context)
end

--- Validate context with legacy (boolean, error) return pattern
-- For backward compatibility with existing code
-- @param context table Context object to validate
-- @return boolean, string|nil True if valid, false + error message if invalid
function BrowserContext.validateLegacy(context)
	local result = BrowserContext.validate(context)
	return result:unpack()
end

return BrowserContext
