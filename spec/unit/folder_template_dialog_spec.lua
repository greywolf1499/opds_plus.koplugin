local helper = require("helper")
local ui_stub = require("support.ui")

describe("FolderTemplateDialog", function()
	local Dialog, ui, saved, saves

	local function open(options)
		options = options or {}
		options.on_save = function(template)
			saves = saves + 1
			saved = template
		end
		return Dialog.show(options)
	end

	local function closed(widget)
		for _, gone in ipairs(ui.closed) do
			if gone == widget then
				return true
			end
		end
		return false
	end

	-- The button labelled `label`, with or without the check mark of the current choice
	local function button(dialog, label)
		for _, row in ipairs(dialog.buttons) do
			for _, candidate in ipairs(row) do
				if candidate.text == label or candidate.text == "✓ " .. label then
					return candidate
				end
			end
		end
	end

	local function choose(dialog, label)
		return assert(button(dialog, label), "no button " .. label).callback()
	end

	local function checked(dialog)
		local found = {}
		for _, row in ipairs(dialog.buttons) do
			for _, candidate in ipairs(row) do
				if candidate.text:sub(1, #"✓ ") == "✓ " then
					found[#found + 1] = candidate.text:sub(#"✓ " + 1)
				end
			end
		end
		return found
	end

	-- Opens the editor of a custom template from the list
	local function custom(options)
		local list = open(options)
		for _, row in ipairs(list.buttons) do
			for _, candidate in ipairs(row) do
				if (candidate.text:gsub("^✓ ", "")):find("^Custom") then
					candidate.callback()
					return ui:last(), list
				end
			end
		end
		error("no custom button")
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		Dialog = helper.load("ui.dialogs.folder_template_dialog", ui.stubs)
		saved, saves = nil, 0
	end)

	after_each(helper.reset)

	describe("the list of subfolders", function()
		it("offers no subfolders, the ready-made templates and a custom one, without a keyboard", function()
			local list = open()

			assert.equals("ButtonDialog", list.kind)
			for _, label in ipairs({ "No subfolders", "Author", "Author / Series", "Catalog / Author",
				"Catalog / Author / Series", "Custom…" }) do
				assert.truthy(button(list, label), label)
			end
			assert.is_nil(button(list, "Same as all catalogs"))
		end)

		it("checks no subfolders without a template", function()
			assert.same({ "No subfolders" }, checked(open()))
			assert.same({ "No subfolders" }, checked(open({ template = "" })))
		end)

		it("checks the ready-made template in use", function()
			assert.same({ "Author / Series" }, checked(open({ template = "{Author}/[{Series}]" })))
		end)

		it("checks a custom template, and shows it", function()
			local list = open({ template = "{Language}/{Author}" })

			assert.same({ "Custom: {Language}/{Author}" }, checked(list))
		end)

		it("saves the template chosen, and closes", function()
			local list = open({ template = "" })

			choose(list, "Catalog / Author")

			assert.equals("{Catalog}/{Author}", saved)
			assert.is_true(closed(list))
		end)

		it("saves no subfolders as an empty template", function()
			choose(open({ template = "{Author}" }), "No subfolders")

			assert.equals("", saved)
		end)

		it("shows where a book goes with the subfolders in use", function()
			local list = open({ template = "{Author}/[{Series}]" })

			assert.truthy(list.title:find("Frank Herbert/Dune Chronicles/", 1, true), list.title)
		end)

		it("shows that a book stays in the download folder without subfolders", function()
			local list = open()

			assert.truthy(list.title:find("download folder", 1, true), list.title)
		end)

		describe("for a catalog", function()
			local function catalog(options)
				options.catalog = "Home Library"
				return open(options)
			end

			it("offers the subfolders of all catalogs, checked when the catalog has none of its own", function()
				local list = catalog({ default_template = "{Author}" })

				assert.same({ "Same as all catalogs (Author)" }, checked(list))
				assert.truthy(list.title:find("Home Library", 1, true), list.title)
			end)

			it("saves the subfolders of all catalogs as nil", function()
				local list = catalog({ default_template = "{Author}", template = "" })

				choose(list, "Same as all catalogs (Author)")

				assert.equals(1, saves)
				assert.is_nil(saved)
				assert.is_true(closed(list))
			end)

			it("names no subfolders as the default", function()
				assert.truthy(button(catalog({ default_template = "" }), "Same as all catalogs (none)"))
			end)

			it("previews the default with the catalog's name", function()
				local list = catalog({ default_template = "{Catalog}/{Author}" })

				assert.truthy(list.title:find("Home Library/Frank Herbert/", 1, true), list.title)
			end)

			it("checks its own template over the default", function()
				assert.same({ "No subfolders" }, checked(catalog({ default_template = "{Author}", template = "" })))
			end)
		end)
	end)

	describe("the editor of a custom template", function()
		it("starts from the template in use, with the keyboard", function()
			local editor, list = custom({ template = "{Language}/{Author}" })

			assert.equals("InputDialog", editor.kind)
			assert.equals("{Language}/{Author}", editor:getInputText())
			assert.is_true(editor.keyboard_shown)
			assert.is_true(closed(list))
		end)

		it("starts from the default for a catalog without its own", function()
			local editor = custom({ catalog = "Home Library", default_template = "{Author}" })

			assert.equals("{Author}", editor:getInputText())
		end)

		it("lists what each name stands for on request", function()
			local editor = custom()

			ui:press(editor, "Names")

			local text = ui:last().text
			for _, name in ipairs({ "{Catalog}", "{Author}", "{Series}", "{SeriesIndex}", "{Title}", "{Language}",
				"{Format}", "[ ]" }) do
				assert.truthy(text:find(name, 1, true), name)
			end
		end)

		it("saves what the user typed, without spaces around it, and closes", function()
			local editor = custom()
			editor.typed = "  {Language}/[{Series}]  "

			ui:press(editor, "Save")

			assert.equals("{Language}/[{Series}]", saved)
			assert.is_true(closed(editor))
		end)

		it("saves an empty template, which keeps books in the download folder", function()
			local editor = custom({ template = "{Title}" })
			editor.typed = " "

			ui:press(editor, "Save")

			assert.equals("", saved)
		end)

		it("says what is wrong with a template that has an error, and stays open", function()
			local editor = custom()
			for typed, says in pairs({
				["{Publisher}"] = "{Publisher}",
				["{Author"] = "{",
				["Author}"] = "}",
				["[{Series}"] = "[",
				["{Series}]"] = "]",
				["[a[b]]"] = "[ ]",
				["a/b/c/d/e/f/g"] = "6",
				["../{Author}"] = "..",
			}) do
				editor.typed = typed
				ui:press(editor, "Save")

				assert.equals(0, saves, typed)
				assert.equals("InfoMessage", ui:last().kind, typed)
				assert.truthy(ui:last().text:find(says, 1, true), typed .. ": " .. ui:last().text)
			end
			assert.is_false(closed(editor))
		end)

		it("shows where a book in a series and one in none would go", function()
			local editor = custom({ catalog = "Home Library", default_template = "" })
			editor.typed = "{Catalog}/{Author}/[{Series}/]"

			ui:press(editor, "Preview")

			local text = ui:last().text
			assert.truthy(text:find("Home Library/Frank Herbert/Dune Chronicles/", 1, true), text)
			assert.truthy(text:find("Home Library/Mary Shelley/", 1, true), text)
			assert.is_false(closed(editor))
		end)

		it("previews the error of a template that has one", function()
			local editor = custom()
			editor.typed = "{Publisher}"

			ui:press(editor, "Preview")

			assert.truthy(ui:last().text:find("{Publisher}", 1, true))
		end)

		it("closes without saving on Cancel", function()
			local editor = custom({ template = "{Title}" })
			editor.typed = "{Author}"

			ui:press(editor, "Cancel")

			assert.equals(0, saves)
			assert.is_true(closed(editor))
		end)
	end)

	describe("label", function()
		it("names a ready-made template, shows a custom one and says none for no subfolders", function()
			assert.equals("Author / Series", Dialog.label("{Author}/[{Series}]"))
			assert.equals("{Language}", Dialog.label("{Language}"))
			assert.equals("none", Dialog.label(""))
			assert.equals("none", Dialog.label(nil))
		end)
	end)
end)
