-- Loads the translations that ship with the plugin into KOReader's gettext.
--
-- KOReader keeps one translation table for the whole interface and has no domain for a plugin, so the
-- catalogue in l10n/<language>/LC_MESSAGES/koreader.mo is read on top of KOReader's own, once KOReader has
-- loaded its catalogue for the language the user chose. A plugin's text that KOReader already translates
-- (Cancel, Settings, ...) is translated by the plugin's catalogue instead, which is how a translator may
-- word it for OPDS Plus.
local GetText = require("gettext")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local I18n = {}

local last -- what the last load did, so that loading again changes nothing

-- The folder of the plugin, found from where this file is, for callers that do not know it
local function pluginDir()
	local source = debug.getinfo(1, "S").source
	return source:sub(1, 1) == "@" and source:sub(2):match("^(.*)/core/i18n%.lua$") or nil
end

--- Where the catalogue of a language may be, the most specific first: "pt_BR" before "pt"
-- @param plugin_dir string Folder of the plugin
-- @param lang string Language code of KOReader, such as "fr" or "pt_BR"
-- @return table Paths of .mo files; empty when the code is not a plain language code
function I18n.candidates(plugin_dir, lang)
	if type(lang) ~= "string" or not lang:match("^[%a][%w_%-]*$") then
		return {}
	end
	local names = { lang }
	local base = lang:match("^([^_%-]+)[_%-]")
	if base then
		names[#names + 1] = base
	end
	local paths = {}
	for _, name in ipairs(names) do
		paths[#paths + 1] = plugin_dir .. "/l10n/" .. name .. "/LC_MESSAGES/koreader.mo"
	end
	return paths
end

-- Reads one catalogue. KOReader's loader throws when the catalogue has no Plural-Forms header, and it replaces
-- the rule that picks a plural form for the whole interface with the one of the catalogue it reads, so both
-- are handled here: a bad catalogue must not stop the plugin, and must not change how KOReader counts.
local function readCatalogue(path)
	local plural_rule = GetText.getPlural
	local ok, loaded = pcall(GetText.loadMO, path)
	GetText.getPlural = plural_rule
	if not ok then
		logger.warn("OPDS Plus: cannot read the translations", path, loaded)
		return false
	end
	return loaded == true
end

--- Translate the plugin into the language KOReader shows, when the plugin has a catalogue for it
-- @param plugin_dir string|nil Folder of the plugin; found from the location of this file when absent
-- @return boolean Whether a catalogue was loaded
function I18n.load(plugin_dir)
	plugin_dir = plugin_dir or pluginDir()
	local lang = GetText.current_lang
	-- KOReader replaces its table of translations when the language changes, which also drops ours
	if last and last.translation == GetText.translation and last.dir == plugin_dir and last.lang == lang then
		return last.loaded
	end
	last = { translation = GetText.translation, dir = plugin_dir, lang = lang, loaded = false }
	if not plugin_dir or plugin_dir == "" or lang == "C" then
		return false
	end
	for _, path in ipairs(I18n.candidates(plugin_dir, lang)) do
		if lfs.attributes(path, "mode") == "file" and readCatalogue(path) then
			logger.dbg("OPDS Plus: translations loaded from", path)
			last.loaded = true
			break
		end
	end
	return last.loaded
end

return I18n
