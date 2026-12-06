local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local TrapWidget = require("ui/widget/trapwidget")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local FeedFetcher = require("core.feed_fetcher")
local NavigationHandler = require("core.navigation_handler")
local BackgroundTask = require("services.background_task")
local Constants = require("models.constants")
local CatalogUtils = require("utils.catalog_utils")
local Debug = require("utils.debug")
local Result = require("utils.result")
local UrlUtils = require("utils.url_utils")

local CatalogLoader = {}

--- Read a catalog page into a packet the UI process can use. Runs in a subprocess, or here for a saved copy.
-- context.feed_cache ({ catalog, max_bytes }) lets the page be saved and shown from its saved copy;
-- context.cache_only shows only saved copies. The packet's `copy` ({ stale, saved_at }) tells that a copy
-- was shown, and `missing_copy` that a page asked for without the network has none.
function CatalogLoader.prepare(url, context)
	local state = FeedFetcher.newRequestState(context.basic_auth_origin or false)
	state.disk = context.feed_cache
	state.cache_only = context.cache_only or nil
	context.fetch_state = state
	local result = Result.wrapPcall(function()
		if context.authentication then
			local document, err = require("services.authentication").fetch(url, context.authentication.source)
			state.errors[#state.errors + 1] = {
				text = document and require("utils.auth_document").describe(document) or err,
				authentication = document ~= nil,
			}
			return { items = {}, state = state }
		end
		local items, facets, search = FeedFetcher.genItemTableFromURL(url, context.username, context.password,
			nil, function(catalog, address)
				return NavigationHandler.genItemTableFromCatalog(catalog, address, context)
			end, state)
		return { items = items, facets = facets, search = search, state = state }
	end)()
	if result:isErr() then
		-- A page that could not be read is not saved to be shown again
		state.disk_writes, state.disk_touches = {}, {}
		return { error = result.error, state = state }
	end
	local packet = result.value
	if state.served_copy then
		packet.copy = { stale = state.stale, saved_at = state.saved_at }
	end
	if state.missing and state.missing[UrlUtils.stripFragment(url)] then
		packet.missing_copy = true
	end
	return packet
end

--- Whether saved pages can be checked with the server after they are shown (not where KOReader cannot
-- fork, as on Android)
function CatalogLoader.canRevalidate()
	return BackgroundTask.available()
end

--- Ask the server about a page that was shown from its saved copy, in a background process that input
-- does not cancel. What it learns updates the copies; its messages are dropped.
-- @param callback function(result) { ok, signature } (signature: CatalogUtils.itemsSignature of the page
-- now, when ok), or nil when it could not be checked
-- @return table|nil The task (task:cancel()), or nil when no background process could be started
function CatalogLoader.revalidate(url, context, callback)
	local online = {}
	for name, value in pairs(context) do online[name] = value end
	online.cache_only = nil
	return BackgroundTask.start(function()
		local packet = CatalogLoader.prepare(url, online)
		local state = packet.state
		local ok = not packet.error and not state.stale and #state.errors == 0
		state.errors = {}
		return { ok = ok, signature = ok and CatalogUtils.itemsSignature(packet.items) or nil, state = state }
	end, function(result)
		if result and result.state then
			FeedFetcher.applyRequestState(result.state, { quiet = true })
		end
		callback(result and { ok = result.ok, signature = result.signature } or nil)
	end, Constants.FEED_CACHE.REVALIDATE_TIMEOUT)
end

function CatalogLoader.start(url, context, callback)
	local job = { running = true, cancelled = false }

	local function deliver(packet)
		if job.cancelled then return end
		if type(packet) ~= "table" then
			Debug.error("CatalogLoader:", "Catalog subprocess returned no result")
			UIManager:show(InfoMessage:new { text = _("Catalog loading failed. Please try again.") })
			callback(nil)
			return
		end
		FeedFetcher.applyRequestState(packet.state)
		if packet.error then
			Debug.error("CatalogLoader:", packet.error)
			UIManager:show(InfoMessage:new { text = _("Catalog loading failed. Please try again.") })
			callback(nil)
		else
			callback(packet)
		end
	end

	if context.cache_only then
		-- A saved copy is read here: no subprocess to start and no "Loading" message to flash
		job.running = false
		function job:cancel()
			if self.cancelled then return true end
			self.cancelled = true
			callback(nil, true)
			return true
		end
		UIManager:nextTick(function()
			if not job.cancelled then deliver(CatalogLoader.prepare(url, context)) end
		end)
		return job
	end

	local widget = TrapWidget:new { text = _("Loading catalog... (tap or press a key to cancel)") }
	job.widget = widget

	function job:cancel()
		if self.cancelled then return true end
		self.cancelled = true
		if self.running then widget.dismiss_callback() end
		if self.fallback then UIManager:close(self.fallback) end
		return true
	end

	local function dismiss() return job:cancel() end
	widget.onAnyKeyPressed = dismiss
	widget.onTapDismiss = dismiss
	widget.onHoldDismiss = dismiss
	widget.onSwipeDismiss = dismiss
	widget.onPanReleaseDismiss = dismiss
	function widget:onCloseWidget()
		if job.running then job:cancel() end
		return TrapWidget.onCloseWidget(self)
	end

	Trapper:wrap(function()
		UIManager:show(widget)
		UIManager:forceRePaint()
		local completed, packet = Trapper:dismissableRunInSubprocess(function()
			return CatalogLoader.prepare(url, context)
		end, widget)
		job.running = false
		UIManager:close(widget)
		if job.cancelled then
			callback(nil, true)
		elseif completed then
			deliver(packet)
		else
			Debug.error("CatalogLoader:", "Could not start catalog subprocess")
			job.fallback = ConfirmBox:new {
				text = _("Background catalog loading is unavailable. Load in the foreground instead? Input will pause until loading finishes."),
				ok_text = _("Load"),
				ok_callback = function()
					if not job.cancelled then deliver(CatalogLoader.prepare(url, context)) end
				end,
				cancel_callback = function()
					job:cancel()
					callback(nil, true)
				end,
			}
			UIManager:show(job.fallback)
		end
	end)
	return job
end

return CatalogLoader
