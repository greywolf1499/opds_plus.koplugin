-- Downloading many books of a feed at once: all the books loaded, or those the user selects.
--
-- Selecting: a long-press on a book starts it, taps then select and unselect books, the menu button offers to
-- download them, and Back ends it. The state lives in browser.selection while it lasts.
local BD = require("ui/bidi")
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template

local CatalogUtils = require("utils.catalog_utils")
local DownloadManager = require("core.download_manager")

local BatchDownload = {}

local FORMATS_PER_ROW = 3

--- Whether an item of a feed is a book
BatchDownload.isBook = CatalogUtils.isBook

--- Whether a list of items has a book in it
BatchDownload.hasBooks = CatalogUtils.hasBooks

local function planTitle(browser, plan, partial)
	local paragraphs = {}
	local count = #plan.entries
	if count > 0 then
		paragraphs[1] = T(N_("Download 1 book to:\n%2", "Download %1 books to:\n%2", count), count,
			BD.dirpath(DownloadManager.getCurrentDownloadDir(browser)))
		if plan.skipped > 0 then
			paragraphs[#paragraphs + 1] = T(N_("1 book on the device is left out.",
				"%1 books on the device are left out.", plan.skipped), plan.skipped)
		end
	else
		paragraphs[1] = T(N_("1 book is on the device already.", "%1 books are on the device already.",
			plan.downloaded), plan.downloaded)
	end
	if plan.unavailable > 0 then
		paragraphs[#paragraphs + 1] = T(N_("1 book has no format KOReader can open.",
			"%1 books have no format KOReader can open.", plan.unavailable), plan.unavailable)
	end
	if partial then
		paragraphs[#paragraphs + 1] = _("Only the books loaded so far are included.")
	end
	return table.concat(paragraphs, "\n\n")
end

--- Asks how to download the books among `items`, then downloads them or adds them to Downloads.
-- The user may pick the format and download the books on the device again.
-- @param browser table OPDSBrowser instance
-- @param items table Items of the feed; those that are not books are left out
-- @param opts table|nil partial: the feed has more books than those loaded; on_start: called once the user
--   chose to download or queue the books
function BatchDownload.confirm(browser, items, opts)
	opts = opts or {}
	local choice = { fresh = true }
	local plan = DownloadManager.planBatch(browser, items, choice)
	choice.fresh = nil
	if plan.books == 0 then
		UIManager:show(InfoMessage:new { text = _("There are no books here to download.") })
		return
	end
	if #plan.entries == 0 and plan.downloaded == 0 then
		UIManager:show(InfoMessage:new {
			text = T(N_("The book has no format KOReader can open.",
				"None of the %1 books has a format KOReader can open.", plan.unavailable), plan.unavailable),
		})
		return
	end

	local dialog
	local show
	local function replan()
		UIManager:close(dialog)
		plan = DownloadManager.planBatch(browser, items, choice)
		show()
	end
	local function start(work)
		UIManager:close(dialog)
		if opts.on_start then
			opts.on_start()
		end
		work(plan.entries)
	end

	show = function()
		local buttons = {}
		if #plan.filetypes > 1 then
			local row
			for index, format in ipairs(plan.filetypes) do
				if (index - 1) % FORMATS_PER_ROW == 0 then
					row = {}
					buttons[#buttons + 1] = row
				end
				row[#row + 1] = {
					text = (format.filetype == plan.filetype and "✓ " or "")
						.. T(_("%1 (%2)"), format.filetype:upper(), format.books),
					callback = function()
						choice.filetype = format.filetype
						replan()
					end,
				}
			end
		end
		if plan.downloaded > 0 then
			buttons[#buttons + 1] = { {
				text = (choice.include_downloaded and "☑ " or "☐ ") .. T(N_("Include the book on the device",
					"Include the %1 books on the device", plan.downloaded), plan.downloaded),
				callback = function()
					choice.include_downloaded = not choice.include_downloaded
					replan()
				end,
			} }
		end
		local some = #plan.entries > 0
		buttons[#buttons + 1] = {
			{
				text = _("Cancel"),
				callback = function()
					UIManager:close(dialog)
				end,
			},
			{
				text = _("Add to Downloads"),
				enabled = some,
				callback = function()
					start(function(entries)
						DownloadManager.queueBatch(browser, entries)
					end)
				end,
			},
			{
				text = _("Download"),
				enabled = some,
				callback = function()
					start(function(entries)
						NetworkMgr:runWhenConnected(function()
							Trapper:wrap(function()
								DownloadManager.downloadBatch(browser, entries)
							end)
						end)
					end)
				end,
			},
		}
		dialog = ButtonDialog:new {
			title = planTitle(browser, plan, opts.partial),
			title_align = "center",
			buttons = buttons,
		}
		UIManager:show(dialog)
	end
	show()
end

--- The title of the browser while books are selected
function BatchDownload.title(browser)
	local count = browser.selection and browser.selection.count or 0
	if count == 0 then
		return _("Tap books to select them")
	end
	return T(N_("1 book selected", "%1 books selected", count), count)
end

local function refresh(browser)
	local title = browser.selection and BatchDownload.title(browser)
		or (browser.shownTitle and browser:shownTitle(browser.catalog_title)) or browser.catalog_title
	if browser.title_bar and title then
		browser.title_bar:setTitle(title, true)
	end
	if browser.refreshPage then
		browser:refreshPage()
	end
end

--- Starts selecting books, with `item` selected if it is given
function BatchDownload.start(browser, item)
	if not browser.selection then
		browser.selection = { items = {}, count = 0, left_tap = browser.onLeftButtonTap }
		browser.onLeftButtonTap = function()
			BatchDownload.showMenu(browser)
		end
	end
	if item and CatalogUtils.isBook(item) and not browser.selection.items[item] then
		BatchDownload.toggle(browser, item)
	else
		refresh(browser)
	end
end

--- Selects a book, or unselects it
function BatchDownload.toggle(browser, item)
	local selection = browser.selection
	if not selection or not CatalogUtils.isBook(item) then
		return
	end
	if selection.items[item] then
		selection.items[item] = nil
		selection.count = selection.count - 1
	else
		selection.items[item] = true
		selection.count = selection.count + 1
	end
	refresh(browser)
end

local function selectAll(browser, selected)
	local selection = browser.selection
	selection.items, selection.count = {}, 0
	if selected then
		for __, item in ipairs(browser.item_table or {}) do
			if CatalogUtils.isBook(item) then
				selection.items[item] = true
				selection.count = selection.count + 1
			end
		end
	end
	refresh(browser)
end

--- Stops selecting books, and gives the menu button back its menu
-- @param quiet boolean|nil Do not redraw, for a browser that is closing
function BatchDownload.finish(browser, quiet)
	local selection = browser.selection
	if not selection then
		return
	end
	browser.selection = nil
	browser.onLeftButtonTap = selection.left_tap
	if not quiet then
		refresh(browser)
	end
end

--- While books are selected: true for a selected book, false for one that is not; nil otherwise
function BatchDownload.mark(browser, item)
	if not browser.selection or not CatalogUtils.isBook(item) then
		return nil
	end
	return browser.selection.items[item] == true
end

--- The selected books, in the order of the feed
function BatchDownload.selected(browser)
	local list = {}
	if browser.selection then
		for __, item in ipairs(browser.item_table or {}) do
			if browser.selection.items[item] then
				list[#list + 1] = item
			end
		end
	end
	return list
end

--- The menu of the menu button while books are selected
function BatchDownload.showMenu(browser)
	local count = browser.selection and browser.selection.count or 0
	local dialog
	local function action(text, work, enabled)
		return { {
			text = text,
			enabled = enabled ~= false,
			align = "left",
			callback = function()
				UIManager:close(dialog)
				work()
			end,
		} }
	end
	dialog = ButtonDialog:new {
		buttons = {
			action(T(_("Download selected (%1)…"), count), function()
				BatchDownload.confirm(browser, BatchDownload.selected(browser), {
					on_start = function()
						BatchDownload.finish(browser)
					end,
				})
			end, count > 0),
			action(_("Select all"), function()
				selectAll(browser, true)
			end),
			action(_("Select none"), function()
				selectAll(browser, false)
			end),
			{},
			action(_("Exit selection"), function()
				BatchDownload.finish(browser)
			end),
		},
		shrink_unneeded_width = true,
		anchor = function()
			return browser.title_bar.left_button.image.dimen
		end,
	}
	UIManager:show(dialog)
end

return BatchDownload
