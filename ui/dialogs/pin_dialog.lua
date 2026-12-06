-- Dialogs for pinned feeds (see core/pin_manager.lua): pinning a feed, and renaming, moving or unpinning a
-- pin. Used by the browser's root list and by Settings › Catalogs › Pinned feeds.

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local PinManager = require("core.pin_manager")

local PinDialog = {}

local function nameDialog(title, text, hint, action_text, on_enter)
	local dialog
	dialog = InputDialog:new {
		title = title,
		input = text or "",
		input_hint = hint,
		buttons = { {
			{
				text = _("Cancel"),
				id = "close",
				callback = function()
					UIManager:close(dialog)
				end,
			},
			{
				text = action_text,
				is_enter_default = true,
				callback = function()
					if on_enter(dialog:getInputText()) then
						UIManager:close(dialog)
					end
				end,
			},
		} },
	}
	UIManager:show(dialog)
	dialog:onShowKeyboard()
	return dialog
end

--- Ask for a name and pin a feed to the catalog list.
-- @param pins table List of pins
-- @param feed_url string Address of the feed
-- @param title string|nil Name offered
-- @param catalog table Catalog the feed belongs to
-- @param on_pinned function Called once a new pin was added
function PinDialog.pin(pins, feed_url, title, catalog, on_pinned)
	return nameDialog(_("Pin to catalog list"), title, _("Name on the catalog list"), _("Pin"), function(name)
		local pin, added = PinManager.add(pins, name, feed_url, catalog)
		if not pin then
			return false
		end
		if added then
			on_pinned(pin)
			UIManager:show(InfoMessage:new { text = _("Pinned to the catalog list."), timeout = 2 })
		else
			UIManager:show(InfoMessage:new { text = T(_("Already pinned as “%1”."), pin.title) })
		end
		return true
	end)
end

--- Ask for a new name of a pin.
-- @param on_change function Called once it was renamed
function PinDialog.rename(pins, pin, on_change)
	return nameDialog(_("Rename pinned feed"), pin.title, nil, _("Rename"), function(name)
		if not PinManager.rename(pins, pin, name) then
			return false
		end
		on_change()
		return true
	end)
end

--- Unpin a pin once the user confirms.
-- @param text string|nil Question asked (default: Unpin "<name>"?)
-- @param on_change function Called once it was unpinned
-- @param on_confirm function|nil Called first when the user confirms (to close a dialog under the question)
function PinDialog.confirmUnpin(pins, pin, text, on_change, on_confirm)
	UIManager:show(ConfirmBox:new {
		text = text or T(_("Unpin “%1”?"), pin.title),
		ok_text = _("Unpin"),
		ok_callback = function()
			if on_confirm then on_confirm() end
			if PinManager.remove(pins, pin) then
				on_change()
			end
		end,
	})
end

--- Rename, unpin or move a pin.
-- @param on_change function on_change(position): called after a change, with the pin's new place in the
-- list after a move (nil otherwise)
function PinDialog.showActions(pins, pin, on_change)
	local dialog
	local index
	for i, candidate in ipairs(pins) do
		if candidate == pin then index = i end
	end
	if not index then return end
	local function move(delta)
		UIManager:close(dialog)
		local position = PinManager.move(pins, pin, delta)
		if position then on_change(position) end
	end
	dialog = ButtonDialog:new {
		title = pin.title,
		title_align = "center",
		buttons = {
			{
				{
					text = _("Rename"),
					callback = function()
						UIManager:close(dialog)
						PinDialog.rename(pins, pin, function() on_change() end)
					end,
				},
				{
					text = _("Unpin"),
					callback = function()
						PinDialog.confirmUnpin(pins, pin, nil, function() on_change() end, function()
							UIManager:close(dialog)
						end)
					end,
				},
			},
			{
				{
					text = _("Move up"),
					enabled = index > 1,
					callback = function() move(-1) end,
				},
				{
					text = _("Move down"),
					enabled = index < #pins,
					callback = function() move(1) end,
				},
			},
		},
	}
	UIManager:show(dialog)
	return dialog
end

return PinDialog
