local helper = require("helper")

describe("PresetLabels", function()
	local PresetLabels

	before_each(function()
		helper.reset()
		PresetLabels = helper.load("utils.preset_labels", {
			gettext = function(text)
				return "<" .. text .. ">"
			end,
		})
	end)

	after_each(helper.reset)

	it("translates the name of every preset the settings can hold", function()
		for _, name in ipairs({ "Compact", "Regular", "Large", "Extra Large", "Balanced", "Spacious", "Custom" }) do
			assert.equals("<" .. name .. ">", PresetLabels.name(name))
		end
	end)

	it("shows a name it does not know as it is", function()
		assert.equals("Cozy", PresetLabels.name("Cozy"))
		assert.is_nil(PresetLabels.name(nil))
	end)

	it("describes how many books a cover size fits on a page", function()
		assert.equals("<8 books per page>", PresetLabels.coverDescription("Compact"))
		assert.equals("<6 books per page (default)>", PresetLabels.coverDescription("Regular"))
		assert.is_nil(PresetLabels.coverDescription("Custom"))
	end)
end)
