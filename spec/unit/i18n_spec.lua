local helper = require("helper")

describe("I18n", function()
	local I18n, GetText, logger
	local files, reads

	-- A stand-in for KOReader's gettext: one table of translations for everything, a loader that merges a .mo
	-- file into it, and a rule for picking a plural form that the loader replaces
	local function fakeGetText()
		local rule = function(n)
			return n == 1 and 1 or 2
		end
		local fake = { current_lang = "fr", translation = {}, getPlural = rule, plural_rule = rule }
		function fake.loadMO(path)
			reads[#reads + 1] = path
			local behaviour = files[path]
			if type(behaviour) == "function" then
				return behaviour(fake)
			end
			fake.getPlural = function()
				return 0
			end
			return true
		end
		return setmetatable(fake, {
			__call = function(_, text)
				return text
			end,
		})
	end

	before_each(function()
		helper.reset()
		files, reads = {}, {}
		GetText = fakeGetText()
		I18n = helper.load("core.i18n", {
			gettext = GetText,
			["libs/libkoreader-lfs"] = {
				attributes = function(path, what)
					assert.equals("mode", what)
					return files[path] and "file" or nil
				end,
			},
		})
		logger = require("logger")
	end)

	after_each(helper.reset)

	local function mo(language)
		return "/plugins/opds/l10n/" .. language .. "/LC_MESSAGES/koreader.mo"
	end

	describe("candidates", function()
		it("looks for the language, then for the language without its region", function()
			assert.same({ mo("fr") }, I18n.candidates("/plugins/opds", "fr"))
			assert.same({ mo("pt_BR"), mo("pt") }, I18n.candidates("/plugins/opds", "pt_BR"))
			assert.same({ mo("zh-TW"), mo("zh") }, I18n.candidates("/plugins/opds", "zh-TW"))
		end)

		it("does not turn a language into a path out of the plugin", function()
			for _, lang in ipairs({ "../etc", "fr/../..", "", "fr fr", "fr.", "/fr" }) do
				assert.same({}, I18n.candidates("/plugins/opds", lang))
			end
			assert.same({}, I18n.candidates("/plugins/opds", nil))
		end)
	end)

	describe("load", function()
		it("reads the catalogue of the language KOReader shows", function()
			files[mo("fr")] = true
			assert.is_true(I18n.load("/plugins/opds"))
			assert.same({ mo("fr") }, reads)
		end)

		it("falls back to the language without its region when the region has no catalogue", function()
			GetText.current_lang = "pt_BR"
			files[mo("pt")] = true
			assert.is_true(I18n.load("/plugins/opds"))
			assert.same({ mo("pt") }, reads)
		end)

		it("prefers the region's own catalogue", function()
			GetText.current_lang = "pt_BR"
			files[mo("pt_BR")] = true
			files[mo("pt")] = true
			I18n.load("/plugins/opds")
			assert.same({ mo("pt_BR") }, reads)
		end)

		it("does nothing for English, which KOReader calls C, or for a language with no catalogue", function()
			GetText.current_lang = "C"
			files[mo("C")] = true
			assert.is_false(I18n.load("/plugins/opds"))
			GetText.current_lang = "de"
			assert.is_false(I18n.load("/plugins/opds"))
			assert.same({}, reads)
		end)

		it("does nothing without a language", function()
			GetText.current_lang = nil
			assert.is_false(I18n.load("/plugins/opds"))
			assert.same({}, reads)
		end)

		it("finds the folder of the plugin from where its own file is", function()
			local found = {}
			local lfs_stub = {
				attributes = function(path)
					found[#found + 1] = path
				end,
			}
			helper.reset()
			I18n = helper.load("core.i18n", { gettext = GetText, ["libs/libkoreader-lfs"] = lfs_stub })
			I18n.load()
			assert.same({ helper.plugin_root .. "/l10n/fr/LC_MESSAGES/koreader.mo" }, found)
		end)

		it("keeps KOReader's rule for plural forms, which loading a catalogue replaces", function()
			local rule = GetText.getPlural
			files[mo("fr")] = true
			I18n.load("/plugins/opds")
			assert.equals(rule, GetText.getPlural)
		end)

		describe("a catalogue KOReader cannot read", function()
			-- KOReader's loader raises for a catalogue without a Plural-Forms header
			before_each(function()
				files[mo("fr")] = function(fake)
					fake.getPlural = nil
					error("attempt to index a nil value")
				end
			end)

			it("does not stop the plugin", function()
				assert.is_false(I18n.load("/plugins/opds"))
			end)

			it("is logged, with the file", function()
				I18n.load("/plugins/opds")
				assert.is_true(logger.logged("warn", mo("fr")))
			end)

			it("leaves KOReader's rule for plural forms as it was", function()
				local rule = GetText.getPlural
				I18n.load("/plugins/opds")
				assert.equals(rule, GetText.getPlural)
			end)

			it("lets the catalogue of the language without its region be tried", function()
				GetText.current_lang = "fr_CA"
				files[mo("fr_CA")] = files[mo("fr")]
				files[mo("fr")] = true
				assert.is_true(I18n.load("/plugins/opds"))
				assert.same({ mo("fr_CA"), mo("fr") }, reads)
			end)
		end)

		describe("loading again", function()
			before_each(function()
				files[mo("fr")] = true
			end)

			it("changes nothing, however many modules ask", function()
				I18n.load("/plugins/opds")
				assert.is_true(I18n.load("/plugins/opds"))
				assert.is_true(I18n.load("/plugins/opds"))
				assert.equals(1, #reads)
			end)

			it("reads again when KOReader has replaced its translations, which drops the plugin's", function()
				I18n.load("/plugins/opds")
				GetText.translation = {}
				I18n.load("/plugins/opds")
				assert.equals(2, #reads)
			end)

			it("reads again for another language", function()
				I18n.load("/plugins/opds")
				GetText.current_lang = "it_IT"
				files[mo("it_IT")] = true
				assert.is_true(I18n.load("/plugins/opds"))
				assert.equals(mo("it_IT"), reads[#reads])
			end)
		end)
	end)
end)
