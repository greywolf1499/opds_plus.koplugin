-- Search all catalogs from the catalog list: ask for the terms, search every catalog that is included (see
-- services/federated_search.lua) and list one entry per catalog with what it found. Tapping an entry shows
-- that catalog's results as a page of the catalog, with its credentials; Back comes to the list again. The
-- list is kept in memory only, as a paths entry the browser shows from it.
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local util = require("util")
local _ = require("gettext")
local N_ = _.ngettext
local T = ffiUtil.template

local NavigationHandler = require("core.navigation_handler")
local StateManager = require("core.state_manager")
local Constants = require("models.constants")
local FederatedSearch = require("services.federated_search")
local CoverLoader = require("services.cover_loader")
local FeedCopies = require("ui.feed_copies")
local CatalogUtils = require("utils.catalog_utils")

local SearchAll = {}

local LABEL = Constants.ICONS.SEARCH .. " " .. _("Search all catalogs…")
SearchAll.LABEL = LABEL

local function status(result)
	if result.status == "results" then
		local count = math.min(result.count or #(result.items or {}), FederatedSearch.MAX_ITEMS)
		return result.more and T(_("%1+"), count) or tostring(count)
	elseif result.status == "empty" then
		return "0"
	elseif result.status == "no_search" then
		return _("no search")
	elseif result.status == "auth" then
		return _("sign-in failed")
	end
	return _("failed")
end

local function run(browser, query)
	browser:cancelCatalogLoad()
	local targets = FederatedSearch.targets(browser.servers, os.time())
	for _, target in ipairs(targets) do
		target.context = browser:rootContext(CatalogUtils.buildRootEntry(target.server))
		target.context.sync = nil
	end
	local job = {}
	browser._catalog_job = job
	job.worker = FederatedSearch.start(targets, query, function(results, cancelled)
		if FederatedSearch.remember(results, os.time()) then
			StateManager.getInstance():markDirty()
		end
		if browser._catalog_job ~= job then return end
		browser._catalog_job = nil
		if cancelled then return end
		SearchAll.show(browser, { query = query, results = results })
	end)
end

--- Ask for the terms and search all catalogs that are included
-- @param query string|nil Terms to start with
function SearchAll.ask(browser, query)
	local count = #FederatedSearch.targets(browser.servers, os.time())
	if count == 0 then
		UIManager:show(InfoMessage:new {
			text = _("No catalogs to search. Add a catalog, or include one in Settings → Catalogs → Search all catalogs."),
		})
		return
	end
	local dialog
	dialog = InputDialog:new {
		title = _("Search all catalogs"),
		input = query,
		input_hint = _("Alexandre Dumas"),
		description = T(N_("Searches %1 catalog.", "Searches %1 catalogs.", count), count),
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
					text = _("Search"),
					is_enter_default = true,
					callback = function()
						local terms = util.trim(dialog:getInputText() or "")
						if terms == "" then return end
						UIManager:close(dialog)
						browser:cancelCatalogLoad()
						local generation = browser._catalog_generation
						NetworkMgr:runWhenConnected(function()
							if browser._catalog_generation ~= generation then return end
							run(browser, terms)
						end)
					end,
				},
			},
		},
	}
	UIManager:show(dialog)
	dialog:onShowKeyboard()
end

--- Show the list of results, one entry per catalog
-- @param federated table { query, results, focus }
-- @param itemnumber number|nil Entry to show
function SearchAll.show(browser, federated, itemnumber)
	-- Whatever was still on its way (a page waiting for Wi-Fi) belongs to the page left
	browser:cancelCatalogLoad()
	CoverLoader.stopPrefetch(browser)
	FeedCopies.stop(browser)
	browser._federated = federated
	local title = T(_("Search: %1"), federated.query)
	browser.paths = { { url = FederatedSearch.URL, title = title, search = true, federated = true } }
	browser:setRootCatalog({})
	browser.catalog_title = title
	browser.offline_copy = nil
	browser.facet_groups = nil
	browser.search_url = nil
	browser.title_bar_left_icon = Constants.ICONS.MENU
	browser.onLeftButtonTap = function()
		local dialog
		dialog = ButtonDialog:new {
			buttons = { { {
				text = LABEL,
				callback = function()
					UIManager:close(dialog)
					SearchAll.ask(browser, federated.query)
				end,
				align = "left",
			} } },
			shrink_unneeded_width = true,
			anchor = function()
				return browser.title_bar.left_button.image.dimen
			end,
		}
		UIManager:show(dialog)
	end
	local items = {}
	for index, result in ipairs(federated.results) do
		items[index] = {
			text = result.title,
			mandatory = status(result),
			kind = "federated",
			result_idx = index,
		}
	end
	browser:switchItemTable(title, items, itemnumber or 1)
end

local function explain(federated, result)
	local text
	if result.status == "empty" then
		text = T(_("%1 found nothing for “%2”."), result.title, federated.query)
	elseif result.status == "no_search" then
		text = T(_("%1 has no search."), result.title)
	else
		text = result.message or _("The search failed.")
	end
	UIManager:show(InfoMessage:new { text = text })
end

--- Open the results of the catalog of an entry of the list, as a page of that catalog
function SearchAll.open(browser, item)
	local federated = browser._federated
	local result = federated and federated.results[item.result_idx]
	if not result then return end
	if result.status ~= "results" then
		explain(federated, result)
		return
	end
	federated.focus = item.result_idx
	local root = CatalogUtils.buildRootEntry(result.server)
	local title = T(_("%1: search results"), result.title)
	if result.trimmed then
		browser:updateCatalog(result.url, false, {
			context = browser:rootContext(root),
			root = root,
			title = title,
			search = true,
		})
		return
	end
	browser:setRootCatalog(root)
	browser.catalog_title = title
	browser.offline_copy = nil
	local items = { hrefs = result.items.hrefs }
	for index, entry in ipairs(result.items) do
		local copy = {}
		for name, value in pairs(entry) do copy[name] = value end
		items[index] = copy
	end
	NavigationHandler.applyCatalog(items, result.facets, result.search, result.url, browser, false, { search = true })
end

return SearchAll
