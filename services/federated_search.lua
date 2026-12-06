-- Search all catalogs at once: find the search of each catalog, run it with that catalog's credentials and
-- give one result per catalog.
--
-- The search of a catalog is the one its start page offers (OpenSearch, an Atom {searchTerms} link or an
-- OPDS 2.0 {?query} link), or its own address when that has %s in it. What was found is kept with the
-- catalog (search_template: the address with %s, or false for none; search_checked: when) for a week, so a
-- later search goes straight to it. Search terms and results are never written to disk.
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local TrapWidget = require("ui/widget/trapwidget")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local util = require("util")
local _ = require("gettext")
local T = ffiUtil.template

local FeedFetcher = require("core.feed_fetcher")
local UrlUtils = require("utils.url_utils")

local FederatedSearch = {
	-- The address of the list of results in the browser's paths
	URL = "opdsplus:federated",
	-- Results kept for each catalog; a catalog that found more opens its search again when tapped
	MAX_ITEMS = 50,
	-- How long the search found for a catalog is used before its start page is read again
	TEMPLATE_TTL = 7 * 24 * 3600,
}

-- Order of the results: catalogs that found books, then those that found nothing, have no search, failed
local RANK = { results = 1, empty = 2, no_search = 3, auth = 4, error = 4 }

--- Whether a catalog is searched by Search all catalogs
function FederatedSearch.included(server)
	return type(server) == "table" and type(server.url) == "string" and server.url ~= ""
		and server.federated_search ~= false
end

--- The search of a catalog, when it is known without reading its start page.
-- @return string|nil Address with %s, or nil for none
-- @return boolean Whether that is known (false: read the start page to find out)
-- @return boolean Whether it is the catalog's own address
function FederatedSearch.knownTemplate(server, now)
	if server.url:find("%s", 1, true) then
		return server.url, true, true
	end
	local checked = tonumber(server.search_checked)
	local template = server.search_template
	if checked and checked <= now and now - checked < FederatedSearch.TEMPLATE_TTL
		and (template == false or type(template) == "string") then
		return template or nil, true, false
	end
	return nil, false, false
end

--- The catalogs to search, in catalog order: { server_idx, server, title, url, template, known, own_template }.
-- The caller adds the context to read each catalog with (its credentials and offline copies).
function FederatedSearch.targets(servers, now)
	local list = {}
	for index, server in ipairs(servers or {}) do
		if FederatedSearch.included(server) then
			local template, known, own = FederatedSearch.knownTemplate(server, now)
			list[#list + 1] = {
				server_idx = index,
				server = server,
				title = server.title or server.url,
				url = server.url,
				template = template,
				known = known,
				own_template = own,
			}
		end
	end
	return list
end

local function failed(packet)
	return packet.error ~= nil
end

local function firstError(packet)
	local errors = packet.state and packet.state.errors or {}
	return errors[1]
end

local function failure(result, packet)
	local err = firstError(packet)
	local auth = false
	for _, message in ipairs(packet.state and packet.state.errors or {}) do
		if type(message) == "table" and (message.authentication
				or message.http_status == 401 or message.http_status == 403) then
			auth = true
		end
	end
	result.status = auth and "auth" or "error"
	-- A failure inside the reader (packet.error) has no message for the reader: the UI gives a general one
	if type(err) == "table" then
		result.message = type(err.text) == "string" and err.text or nil
	elseif type(err) == "string" then
		result.message = err
	end
	return result
end

--- Search one catalog. Runs in a subprocess: the result is plain data.
-- @param target table An entry of FederatedSearch.targets, with its context
-- @param query string The search terms
-- @param prepare function|nil Reads a page (CatalogLoader.prepare)
-- @return table { status = "results"|"empty"|"no_search"|"auth"|"error", items (at most MAX_ITEMS), count,
-- more, trimmed, url, facets, search, discovered (the search found: address or false), forget (the
-- search kept failed: look for it again), message, states (to apply in the UI process) }
function FederatedSearch.searchOne(target, query, prepare)
	prepare = prepare or require("services.catalog_loader").prepare
	local result = { states = {} }
	local template = target.template
	if not target.known then
		local packet = prepare(target.url, target.context)
		result.states[#result.states + 1] = packet.state
		if failed(packet) or (not packet.search and firstError(packet)) then
			return failure(result, packet)
		end
		template = packet.search
		result.discovered = template or false
	end
	if not template then
		result.status = "no_search"
		return result
	end

	-- Results are never kept as offline copies
	local context = {}
	for name, value in pairs(target.context or {}) do context[name] = value end
	context.feed_cache, context.cache_only, context.fetch_state = nil, nil, nil
	result.url = UrlUtils.buildSearchUrl(template, util.urlEncode(query))
	local packet = prepare(result.url, context)
	result.states[#result.states + 1] = packet.state
	local items = packet.items or {}
	if failed(packet) or (#items == 0 and firstError(packet)) then
		-- A remembered search that fails may have moved: look for it again next time
		if target.known and not target.own_template then result.forget = true end
		return failure(result, packet)
	end

	result.count = #items
	result.trimmed = #items > FederatedSearch.MAX_ITEMS
	local kept = {}
	for index = 1, math.min(#items, FederatedSearch.MAX_ITEMS) do kept[index] = items[index] end
	if not result.trimmed then kept.hrefs = items.hrefs end
	result.items = kept
	result.more = result.trimmed or (items.hrefs and items.hrefs.next ~= nil) or false
	result.facets, result.search = packet.facets, packet.search
	result.status = #items > 0 and "results" or "empty"
	return result
end

--- Sort results: catalogs that found books first, then those that found nothing, have no search, and
-- failed; in catalog order within each.
function FederatedSearch.sort(results)
	for index, result in ipairs(results) do result._order = index end
	table.sort(results, function(a, b)
		local ra, rb = RANK[a.status] or 5, RANK[b.status] or 5
		if ra ~= rb then return ra < rb end
		return a._order < b._order
	end)
	for _, result in ipairs(results) do result._order = nil end
	return results
end

--- Keep what the results tell about the search of each catalog with the catalog.
-- @return boolean Whether a catalog changed (the settings are to be saved)
function FederatedSearch.remember(results, now)
	local changed = false
	for _, result in ipairs(results or {}) do
		local server = result.server
		if server then
			if result.discovered ~= nil then
				server.search_template = result.discovered
				server.search_checked = now
				changed = true
			elseif result.forget then
				server.search_template = nil
				server.search_checked = nil
				changed = true
			end
		end
	end
	return changed
end

--- Search the catalogs one after the other, each in a subprocess the reader can cancel.
-- @param targets table FederatedSearch.targets, each with its context
-- @param query string The search terms
-- @param callback function(results, cancelled) The results (sorted, each with its server, server_idx
-- and title); when cancelled, those of the catalogs searched so far
-- @return table The job: job:cancel()
function FederatedSearch.start(targets, query, callback)
	local job = { running = false, cancelled = false }
	local results = {}
	local co

	local function resume(...)
		local ok, err = coroutine.resume(co, ...)
		if not ok then error(err) end
	end

	function job:cancel()
		if self.cancelled then return true end
		self.cancelled = true
		if self.running and self.widget then self.widget.dismiss_callback() end
		if self.asking then
			UIManager:close(self.asking)
			self.asking = nil
			resume(false)
		end
		return true
	end

	local function dismiss() return job:cancel() end

	local function background(index, target)
		local widget = TrapWidget:new {
			text = T(_("Searching %1/%2: %3… (tap or press a key to cancel)"), index, #targets, target.title),
		}
		widget.onAnyKeyPressed = dismiss
		widget.onTapDismiss = dismiss
		widget.onHoldDismiss = dismiss
		widget.onSwipeDismiss = dismiss
		widget.onPanReleaseDismiss = dismiss
		function widget:onCloseWidget()
			if job.running then job:cancel() end
			return TrapWidget.onCloseWidget(self)
		end
		job.widget = widget
		job.running = true
		UIManager:show(widget)
		UIManager:forceRePaint()
		local completed, result = Trapper:dismissableRunInSubprocess(function()
			return FederatedSearch.searchOne(target, query)
		end, widget)
		job.running = false
		job.widget = nil
		UIManager:close(widget)
		return completed, result
	end

	-- Without a subprocess, ask once whether to search in the foreground (input waits meanwhile)
	local function askForeground()
		job.asking = ConfirmBox:new {
			text = _("Background search is unavailable. Search in the foreground instead? Input will pause until the search finishes."),
			ok_text = _("Search"),
			ok_callback = function()
				job.asking = nil
				resume(true)
			end,
			cancel_callback = function()
				job.asking = nil
				job.cancelled = true
				resume(false)
			end,
		}
		UIManager:show(job.asking)
		return coroutine.yield()
	end

	local function foreground(index, target)
		local message = InfoMessage:new {
			text = T(_("Searching %1/%2: %3…"), index, #targets, target.title),
		}
		UIManager:show(message)
		UIManager:forceRePaint()
		local result = FederatedSearch.searchOne(target, query)
		UIManager:close(message)
		return result
	end

	Trapper:wrap(function()
		co = coroutine.running()
		local in_foreground = false
		for index, target in ipairs(targets) do
			if job.cancelled then break end
			local result
			if in_foreground then
				result = foreground(index, target)
			else
				local completed
				completed, result = background(index, target)
				if job.cancelled then break end
				if not completed then
					if not askForeground() or job.cancelled then break end
					in_foreground = true
					result = foreground(index, target)
				end
			end
			if type(result) == "table" then
				for _, state in ipairs(result.states or {}) do
					FeedFetcher.applyRequestState(state, { quiet = true })
				end
				result.states = nil
			else
				result = { status = "error" }
			end
			result.server, result.server_idx, result.title = target.server, target.server_idx, target.title
			results[#results + 1] = result
		end
		callback(FederatedSearch.sort(results), job.cancelled)
	end)
	return job
end

return FederatedSearch
