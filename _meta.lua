local src = debug.getinfo(1, "S").source
if src:sub(1, 1) == "@" then
    local dir = src:sub(2):match("^(.*)/_meta%.lua$")
    if dir then
        local ok, i18n = pcall(dofile, dir .. "/core/i18n.lua")
        if ok and i18n and i18n.load then
            i18n.load(dir)
        end
    end
end

local _ = require("gettext")
local V = require("opds_plus_version")
return {
    name = "opdsplus",
    fullname = _("OPDS Plus"),
    version = V.VERSION,
    description = _([[OPDS catalog browser with book cover display support. Browse and download books from online catalogs with visual cover previews in list or grid view.]]),
}
