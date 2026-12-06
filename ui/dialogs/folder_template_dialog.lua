-- The dialogs that set the download subfolders, for every catalog or for one.
-- A list of ready-made templates comes first, so most users never type braces on an e-reader keyboard.
-- The editor of a custom template keeps its help behind a button: with the keyboard up, a long text would
-- push the field and its buttons off the screen. It shows where two example books would go on request,
-- rather than on every key press, which would redraw an e-ink screen.

local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local ButtonDialogBuilder = require("utils.button_dialog_builder")
local DownloadRouter = require("utils.download_router")

local FolderTemplateDialog = {}

local CHECK = "✓ "

FolderTemplateDialog.PRESETS = {
	{ text = _("Author"), template = "{Author}" },
	{ text = _("Author / Series"), template = "{Author}/[{Series}]" },
	{ text = _("Catalog / Author"), template = "{Catalog}/{Author}" },
	{ text = _("Catalog / Author / Series"), template = "{Catalog}/{Author}/[{Series}]" },
}

local function names()
	local list = {}
	for _, name in ipairs(DownloadRouter.TOKENS) do
		list[#list + 1] = "{" .. name .. "}"
	end
	return table.concat(list, " ")
end

--- What is wrong with a template, for the user
function FolderTemplateDialog.problem(code, detail)
	if code == "unknown_token" then
		return T(_("{%1} is not one of the names:\n%2"), detail, names())
	elseif code == "unclosed_token" then
		return _("A { has no } after it.")
	elseif code == "stray_brace" then
		return _("A } has no { before it.")
	elseif code == "unclosed_group" then
		return _("A [ has no ] after it.")
	elseif code == "stray_bracket" then
		return _("A ] has no [ before it.")
	elseif code == "nested_group" then
		return _("A part in [ ] can't have another [ ] in it.")
	elseif code == "too_deep" then
		return T(_("A template can make at most %1 folder levels."), detail)
	elseif code == "dot_folder" then
		return _("A folder can't be named . or ..")
	end
	return tostring(code)
end

--- A short name for a template: the name of a ready-made one, "none" for no subfolders, else the template
function FolderTemplateDialog.label(template)
	if template == nil or template == "" then
		return _("none")
	end
	for _, preset in ipairs(FolderTemplateDialog.PRESETS) do
		if preset.template == template then
			return preset.text
		end
	end
	return template
end

-- Where a book goes with a valid template, relative to the download folder
local function where(template, catalog, values)
	values.Catalog = catalog or _("Library")
	values.Language = "en"
	values.Format = "EPUB"
	local folder = DownloadRouter.render(template, values)
	return folder == "" and _("the download folder itself") or folder .. "/"
end

local function dune()
	return { Author = "Frank Herbert", Series = "Dune Chronicles", SeriesIndex = "1", Title = "Dune" }
end

local function frankenstein()
	return { Author = "Mary Shelley", Title = "Frankenstein" }
end

local function preview(template, catalog)
	local ok, code, detail = DownloadRouter.validate(template)
	if not ok then
		return FolderTemplateDialog.problem(code, detail)
	end
	return T(_("Dune by Frank Herbert, book 1 of Dune Chronicles, goes to:\n%1\n\nFrankenstein by Mary Shelley, in no series, goes to:\n%2"),
		where(template, catalog, dune()),
		where(template, catalog, frankenstein()))
end

local function help()
	return T(_("Subfolders are named after the book. Separate folder levels with /.\n\nNames: %1\n\nA part in [ ] is left out when the book has nothing for a name in it: {Author}/[{Series}] keeps a book in no series in its author's folder.\n\nAn empty template keeps books in the download folder itself."),
		names())
end

local function title(options)
	return options.catalog and T(_("Download subfolders: %1"), options.catalog) or _("Download subfolders")
end

--- Shows the editor of a custom template.
-- @param options table As for show; template is the text to start from
-- @return table The dialog
function FolderTemplateDialog.edit(options)
	local dialog
	dialog = InputDialog:new {
		title = title(options),
		input = options.template or "",
		input_hint = "{Author}/[{Series}]",
		buttons = {
			{
				{
					text = _("Names"),
					callback = function()
						UIManager:show(InfoMessage:new { text = help() })
					end,
				},
				{
					text = _("Preview"),
					callback = function()
						UIManager:show(InfoMessage:new {
							text = preview(util.trim(dialog:getInputText()), options.catalog),
						})
					end,
				},
			},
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
						local template = util.trim(dialog:getInputText())
						local ok, code, detail = DownloadRouter.validate(template)
						if not ok then
							UIManager:show(InfoMessage:new { text = FolderTemplateDialog.problem(code, detail) })
							return
						end
						UIManager:close(dialog)
						options.on_save(template)
					end,
				},
			},
		},
	}
	UIManager:show(dialog)
	dialog:onShowKeyboard()
	return dialog
end

--- Shows the list of subfolders to choose from, with the current choice checked.
-- @param options table
--   template string|nil The template now: nil for a catalog that uses the default, else "" for none
--   on_save function(template) Called with the new template: "" for no subfolders, nil for the default
--   catalog string|nil Title of the catalog, for {Catalog} in the preview
--   default_template string|nil The template of all catalogs; given for a catalog, which may use it
-- @return table The dialog
function FolderTemplateDialog.show(options)
	local for_catalog = options.default_template ~= nil
	local current = options.template
	if current == nil and not for_catalog then
		current = ""
	end
	local in_use = current
	if in_use == nil then
		in_use = options.default_template
	end
	local dialog

	local function choice(text, template, chosen)
		return (chosen and CHECK or "") .. text, function()
			UIManager:close(dialog)
			options.on_save(template)
		end
	end

	local now
	if in_use == "" then
		now = _("Books go to the download folder itself.")
	else
		now = T(_("Dune by Frank Herbert goes to:\n%1"),
			where(in_use, options.catalog, dune()))
	end

	local builder = ButtonDialogBuilder:new():setTitle(title(options) .. "\n\n" .. now)
	if for_catalog then
		builder:addButton(choice(T(_("Same as all catalogs (%1)"), FolderTemplateDialog.label(options.default_template)),
			nil, current == nil))
	end
	builder:addButton(choice(_("No subfolders"), "", current == ""))
	local custom = current ~= nil and current ~= ""
	for _, preset in ipairs(FolderTemplateDialog.PRESETS) do
		builder:addButton(choice(preset.text, preset.template, current == preset.template))
		if current == preset.template then
			custom = false
		end
	end
	builder:addButton((custom and CHECK .. T(_("Custom: %1"), current) or _("Custom…")), function()
		UIManager:close(dialog)
		FolderTemplateDialog.edit {
			template = in_use,
			catalog = options.catalog,
			on_save = options.on_save,
		}
	end)

	dialog = builder:build()
	UIManager:show(dialog)
	return dialog
end

return FolderTemplateDialog
