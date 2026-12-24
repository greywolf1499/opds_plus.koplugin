-- Importing the catalogs of KOReader's OPDS plugin (see core/stock_import.lua): a preview of what was found,
-- with the choice to add what is new or to replace the list, and a one-time offer when the catalog opens.

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template

local StateManager = require("core.state_manager")
local StockImport = require("core.stock_import")

local StockImportDialog = {}

-- How many titles the preview lists before "and 3 more"
local PREVIEW_TITLES = 8

local function info(text)
	UIManager:show(InfoMessage:new { text = text })
end

local function nothingToImport()
	return _("KOReader's OPDS plugin has no catalogs of its own to import.")
end

local function preview(plan)
	if #plan.new == 0 then
		return _("OPDS Plus has all the catalogs of KOReader's OPDS plugin.")
	end
	local lines = { T(N_("Found %1 catalog of KOReader's OPDS plugin that OPDS Plus does not have:",
		"Found %1 catalogs of KOReader's OPDS plugin that OPDS Plus does not have:", #plan.new), #plan.new) }
	for position = 1, math.min(#plan.new, PREVIEW_TITLES) do
		lines[#lines + 1] = "• " .. plan.new[position].title
	end
	if #plan.new > PREVIEW_TITLES then
		lines[#lines + 1] = T(_("and %1 more"), #plan.new - PREVIEW_TITLES)
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = _("Usernames and passwords are copied to OPDS Plus on this device. The list of KOReader's OPDS plugin is not changed.")
	return table.concat(lines, "\n")
end

local function confirmReplace(browser, plan)
	local text = _("Replace the list of catalogs of OPDS Plus with the one of KOReader's OPDS plugin?\n\nCatalogs that are in both keep their settings. The others are removed from OPDS Plus, with their saved pages.")
	if plan.removed > 0 then
		text = text .. "\n\n" .. T(N_("%1 catalog will be removed.", "%1 catalogs will be removed.", plan.removed),
			plan.removed)
	end
	UIManager:show(ConfirmBox:new {
		text = text,
		ok_text = _("Replace"),
		ok_callback = function()
			browser:applyStockImport(plan, true)
			info(_("The list of catalogs was replaced."))
		end,
	})
end

--- Show what KOReader's OPDS plugin has that OPDS Plus does not, and import it when asked to
-- @param browser table OPDSBrowser instance
function StockImportDialog.show(browser)
	local catalogs, reason = StockImport.read()
	if not catalogs then
		info(reason == "missing" and nothingToImport()
			or _("The catalogs of KOReader's OPDS plugin could not be read."))
		return
	end
	if #catalogs == 0 then
		info(nothingToImport())
		return
	end
	local plan = StockImport.plan(browser.servers, catalogs)
	local dialog
	local buttons = { {
		{
			text = _("Cancel"),
			callback = function()
				UIManager:close(dialog)
			end,
		},
		{
			text = #plan.new > 0 and T(N_("Add %1 catalog", "Add %1 catalogs", #plan.new), #plan.new) or _("Add"),
			enabled = #plan.new > 0,
			callback = function()
				UIManager:close(dialog)
				local added = browser:applyStockImport(plan, false)
				info(T(N_("Added %1 catalog.", "Added %1 catalogs.", added), added))
			end,
		},
	}, { {
		text = _("Replace the list…"),
		callback = function()
			UIManager:close(dialog)
			confirmReplace(browser, plan)
		end,
	} } }
	dialog = ButtonDialog:new {
		title = preview(plan),
		title_align = "left",
		buttons = buttons,
	}
	UIManager:show(dialog)
end

--- Offer to import, once: when KOReader's OPDS plugin has catalogs that OPDS Plus does not. Declining is
-- final; the catalog menu has the import for later.
-- @param browser table OPDSBrowser instance
function StockImportDialog.offer(browser)
	local state = StateManager.getInstance()
	if state:getSetting("stock_import_offered", false) then
		return
	end
	local catalogs = StockImport.read()
	if not catalogs then
		return
	end
	local plan = StockImport.plan(browser.servers, catalogs)
	if #plan.new == 0 then
		return
	end
	state:setSetting("stock_import_offered", true)
	UIManager:show(ConfirmBox:new {
		text = T(N_("KOReader's OPDS plugin has %1 catalog that OPDS Plus does not have. Import it?",
			"KOReader's OPDS plugin has %1 catalogs that OPDS Plus does not have. Import them?", #plan.new),
			#plan.new) .. "\n\n" .. _("You can import them later from the menu at the top left of the list of catalogs."),
		ok_text = _("Review"),
		cancel_text = _("Not now"),
		ok_callback = function()
			StockImportDialog.show(browser)
		end,
	})
end

return StockImportDialog
