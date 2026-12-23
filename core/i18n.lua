local _ = require("gettext")

local I18n = {}

function I18n.load(plugin_dir)
    if not plugin_dir or plugin_dir == "" then
        local src = debug.getinfo(1, "S").source
        if src:sub(1, 1) == "@" then
            plugin_dir = src:sub(2):match("^(.*)/core/i18n%.lua$")
        end
    end
    if not plugin_dir or plugin_dir == "" then
        return false
    end

    local lang = _.current_lang
    if not lang or lang == "" or lang == "C" or lang:match("^en_US") == "en_US" then
        return false
    end

    local base_lang = lang:gsub("_.*$", "")
    local candidates = {
        plugin_dir .. "/l10n/" .. lang .. "/LC_MESSAGES/koreader.mo",
        plugin_dir .. "/l10n/" .. lang .. "/koreader.mo",
    }
    if base_lang ~= lang then
        table.insert(candidates, plugin_dir .. "/l10n/" .. base_lang .. "/LC_MESSAGES/koreader.mo")
        table.insert(candidates, plugin_dir .. "/l10n/" .. base_lang .. "/koreader.mo")
    end

    for i = 1, #candidates do
        if _.loadMO(candidates[i]) then
            return true
        end
    end
    return false
end

return I18n
