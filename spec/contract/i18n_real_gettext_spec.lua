-- Contract checks for the translations: the catalogue that scripts/l10n.py compiles is read by KOReader's real
-- gettext, and core/i18n.lua leaves KOReader's own translations and its rule for plural forms as they were.
-- Opt-in like the rest of this tier (KOREADER_DIR); it needs python3 too.
local helper = require("helper")
local lfs = require("lfs")

local KOREADER = (os.getenv("KOREADER_DIR") or "/usr/lib/koreader"):gsub("/+$", "")

if lfs.attributes(KOREADER .. "/frontend/gettext.lua", "mode") ~= "file" then
	describe("translations in the real gettext", function()
		pending("no KOReader install at " .. KOREADER .. ": set KOREADER_DIR to run these checks")
	end)
	return
end

-- KOReader's gettext declares C types when it loads, which LuaJIT allows once: so once per run, and kept
local real

local function realGetText()
	if real then
		return real
	end
	local saved_path = package.path
	package.path = table.concat({ KOREADER .. "/?.lua", KOREADER .. "/frontend/?.lua", package.path }, ";")
	local ok, result = pcall(function()
		return assert(loadfile(KOREADER .. "/frontend/gettext.lua"))()
	end)
	package.path = saved_path
	assert(ok, result)
	real = result
	return real
end

local function read(path)
	local handle = assert(io.open(path, "rb"))
	local content = handle:read("*a")
	handle:close()
	return content
end

describe("translations in the real gettext", function()
	local GetText, I18n, plugin_dir, catalogue

	-- Compiles the French catalogue of the repository into <plugin_dir>/l10n, as the release does
	local function compile()
		plugin_dir = helper.tmpdir()
		local command = ("python3 %q compile --out %q"):format(helper.root .. "/scripts/l10n.py", plugin_dir .. "/l10n")
		local ok = os.execute(command .. " >/dev/null 2>&1")
		assert(ok == true or ok == 0, "scripts/l10n.py compile failed")
		catalogue = plugin_dir .. "/l10n/fr/LC_MESSAGES/koreader.mo"
		assert.equals("file", lfs.attributes(catalogue, "mode"))
	end

	before_each(function()
		helper.reset()
		GetText = realGetText()
		GetText.dirname = KOREADER .. "/l10n"
		if lfs.attributes(GetText.dirname .. "/fr/koreader.mo", "mode") ~= "file" then
			return pending("KOReader has no French catalogue to put the plugin's on top of")
		end
		assert(GetText.changeLang("fr"))
		compile()
		I18n = helper.load("core.i18n", { gettext = GetText })
	end)

	after_each(function()
		GetText.changeLang("C")
		helper.reset()
	end)

	it("translates the plugin on top of KOReader's own catalogue", function()
		local own = GetText("Cancel")
		assert.is_true(I18n.load(plugin_dir))
		assert.equals("Copie de %1", GetText("Copy of %1"))
		assert.equals("Interface alternative", GetText("Alternative UI"))
		assert.is_string(GetText("Settings"))
		assert.is_string(own)
	end)

	local function stream(n)
		local text = GetText.ngettext("Stream (%1 page)", "Stream (%1 pages)", n)
		return (text:gsub("%%1", tostring(n)))
	end

	it("picks the plural form with the rule of the catalogue", function()
		I18n.load(plugin_dir)
		assert.equals("Lire en flux (0 page)", stream(0))
		assert.equals("Lire en flux (1 page)", stream(1))
		assert.equals("Lire en flux (2 pages)", stream(2))
	end)

	it("keeps KOReader's rule for plural forms", function()
		local rule = GetText.getPlural
		I18n.load(plugin_dir)
		assert.equals(rule, GetText.getPlural)
	end)

	it("keeps KOReader's translations when a catalogue has no Plural-Forms header, which KOReader cannot load", function()
		local patched = read(catalogue):gsub("Plural%-Forms", "Pluralx-Forms", 1)
		local handle = assert(io.open(catalogue, "wb"))
		handle:write(patched)
		handle:close()
		-- Without the guard of core/i18n.lua KOReader raises here
		assert.is_false(pcall(GetText.loadMO, catalogue))

		local rule, own = GetText.getPlural, GetText("Cancel")
		assert.is_false(I18n.load(plugin_dir))
		assert.equals(rule, GetText.getPlural)
		assert.equals(own, GetText("Cancel"))
		assert.equals("Copy of %1", GetText("Copy of %1"))
	end)

	it("is read once, however many files ask", function()
		assert.is_true(I18n.load(plugin_dir))
		local loaded = GetText.translation
		assert.is_true(I18n.load(plugin_dir))
		assert.equals(loaded, GetText.translation)
	end)
end)
