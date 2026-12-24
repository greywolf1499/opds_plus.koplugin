-- What the user reads for the presets of the list and grid views. The settings keep the English name of a
-- preset (it is the key the layout code looks up), so only its display is translated.
local _ = require("gettext")

local PresetLabels = {}

--- The name of a cover size or grid layout preset, as shown
-- @param name string Name the preset is saved under
-- @return string The translated name, or the name itself for one that is not known
function PresetLabels.name(name)
	local names = {
		-- translators: size of the covers in the list view, the smallest of the presets
		Compact = _("Compact"),
		Regular = _("Regular"),
		Large = _("Large"),
		["Extra Large"] = _("Extra Large"),
		-- translators: layout of the grid view with 3 columns, between Compact and Spacious
		Balanced = _("Balanced"),
		-- translators: layout of the grid view with the fewest, largest covers
		Spacious = _("Spacious"),
		Custom = _("Custom"),
	}
	return names[name] or name
end

--- How many books a cover size preset fits on a page, as a sentence
-- @param name string Name the preset is saved under
-- @return string|nil The sentence, nil for a preset that is not known
function PresetLabels.coverDescription(name)
	local descriptions = {
		Compact = _("8 books per page"),
		Regular = _("6 books per page (default)"),
		Large = _("4 books per page"),
		["Extra Large"] = _("3 books per page"),
	}
	return descriptions[name]
end

return PresetLabels
