local datastorage = require("support.datastorage")
local helper = require("helper")
local ui_stub = require("support.ui")

describe("StockImportDialog", function()
	local Dialog, StockImport, ui, state, browser, applied

	local function writeStock(servers_lua)
		local handle = assert(io.open(StockImport.path(), "wb"))
		handle:write("return { [\"servers\"] = " .. servers_lua .. " }\n")
		handle:close()
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		local stubs = { datastorage = datastorage.new(helper.tmpdir()) }
		for name, stub in pairs(ui.stubs) do
			stubs[name] = stub
		end
		state = { settings = {} }
		function state:getSetting(key, default)
			if self.settings[key] == nil then
				return default
			end
			return self.settings[key]
		end
		function state:setSetting(key, value)
			self.settings[key] = value
		end
		stubs["core.state_manager"] = {
			getInstance = function()
				return state
			end,
		}
		Dialog = helper.load("ui.dialogs.stock_import_dialog", stubs)
		StockImport = require("core.stock_import")
		applied = {}
		browser = {
			servers = { { title = "Mine", url = "http://mine.example" } },
			applyStockImport = function(_, plan, replace)
				applied[#applied + 1] = { plan = plan, replace = replace }
				return replace and 0 or #plan.new
			end,
		}
	end)

	after_each(helper.reset)

	describe("show", function()
		it("says so when KOReader's OPDS plugin has no file", function()
			Dialog.show(browser)

			assert.same({ "KOReader's OPDS plugin has no catalogs of its own to import." }, ui:texts())
		end)

		it("says so when the file lists no catalogs", function()
			writeStock("{}")

			Dialog.show(browser)

			assert.same({ "KOReader's OPDS plugin has no catalogs of its own to import." }, ui:texts())
		end)

		it("says so when the file cannot be read", function()
			local handle = assert(io.open(StockImport.path(), "wb"))
			handle:write("not Lua {")
			handle:close()

			Dialog.show(browser)

			assert.same({ "The catalogs of KOReader's OPDS plugin could not be read." }, ui:texts())
		end)

		it("lists what is new, and tells that nothing is taken from or changed in KOReader's list", function()
			writeStock([[{
				{ title = "Library", url = "http://lib.example" },
				{ title = "Mine in KOReader", url = "http://mine.example" },
			}]])

			Dialog.show(browser)

			local dialog = ui:last()
			assert.equals("ButtonDialog", dialog.kind)
			assert.matches("Found 1 catalogs? of KOReader's OPDS plugin that OPDS Plus does not have", dialog.title)
			assert.matches("• Library", dialog.title, 1, true)
			assert.is_nil(dialog.title:find("Mine in KOReader", 1, true))
			assert.matches("is not changed", dialog.title)
		end)

		it("lists the first eight, and how many more there are", function()
			local entries = {}
			for number = 1, 11 do
				entries[#entries + 1] = ('{ title = "Catalog %d", url = "http://c%d.example" }'):format(number, number)
			end
			writeStock("{" .. table.concat(entries, ",") .. "}")

			Dialog.show(browser)

			local title = ui:last().title
			assert.truthy(title:find("• Catalog 8", 1, true))
			assert.is_nil(title:find("• Catalog 9", 1, true))
			assert.truthy(title:find("and 3 more", 1, true))
		end)

		it("adds the new catalogs, and says how many", function()
			writeStock([[{ { title = "A", url = "http://a.example" }, { title = "B", url = "http://b.example" } }]])
			Dialog.show(browser)
			local dialog = ui:last()

			ui:press(dialog, "Add 2 catalogs")

			assert.equals(1, #applied)
			assert.is_false(applied[1].replace)
			assert.equals(2, #applied[1].plan.new)
			assert.same({ dialog }, ui.closed)
			assert.equals("Added 2 catalogs.", ui:last().text)
		end)

		it("cannot add when there is nothing new, and says OPDS Plus has them all", function()
			writeStock([[{ { title = "Mine in KOReader", url = "http://mine.example" } }]])

			Dialog.show(browser)

			local dialog = ui:last()
			assert.matches("has all the catalogs", dialog.title)
			for _, row in ipairs(dialog.buttons) do
				for _, button in ipairs(row) do
					if button.text == "Add" then
						assert.is_false(button.enabled)
					end
				end
			end
		end)

		it("asks before it replaces the list, and says how many catalogs are removed", function()
			writeStock([[{ { title = "A", url = "http://a.example" } }]])
			Dialog.show(browser)

			ui:press(ui:last(), "Replace the list…")

			local confirm = ui:last()
			assert.equals("ConfirmBox", confirm.kind)
			assert.matches("1 catalog will be removed", confirm.text)
			assert.equals(0, #applied)

			confirm.ok_callback()

			assert.is_true(applied[1].replace)
			assert.equals("The list of catalogs was replaced.", ui:last().text)
		end)

		it("does not replace anything until the question is confirmed", function()
			writeStock([[{ { title = "A", url = "http://a.example" } }]])
			Dialog.show(browser)

			ui:press(ui:last(), "Replace the list…")

			assert.equals(0, #applied)
		end)
	end)

	describe("offer", function()
		it("offers once, when KOReader's plugin has catalogs OPDS Plus does not", function()
			writeStock([[{ { title = "A", url = "http://a.example" } }]])

			Dialog.offer(browser)

			local box = ui:last()
			assert.equals("ConfirmBox", box.kind)
			assert.matches("has 1 catalogs? that OPDS Plus does not have", box.text)
			assert.is_true(state.settings.stock_import_offered)

			Dialog.offer(browser)

			assert.equals(1, #ui.shown)
		end)

		it("goes to the preview when the offer is accepted", function()
			writeStock([[{ { title = "A", url = "http://a.example" } }]])
			Dialog.offer(browser)

			ui:last().ok_callback()

			assert.equals("ButtonDialog", ui:last().kind)
		end)

		it("does not ask without a file, without catalogs, or when OPDS Plus has them all", function()
			Dialog.offer(browser)
			assert.same({}, ui.shown)

			writeStock("{}")
			Dialog.offer(browser)
			assert.same({}, ui.shown)

			writeStock([[{ { title = "Mine in KOReader", url = "http://mine.example" } }]])
			Dialog.offer(browser)
			assert.same({}, ui.shown)
			assert.is_nil(state.settings.stock_import_offered)
		end)

		it("does not offer the catalogs both plugins list when they are new", function()
			writeStock([[{ { title = "Project Gutenberg", url = "https://m.gutenberg.org/ebooks.opds/?format=opds" } }]])

			Dialog.offer(browser)

			assert.same({}, ui.shown)
		end)
	end)
end)
