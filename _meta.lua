-- KOReader runs this file as the plugin when the plugin is disabled, and then main.lua never loads, so the
-- translations are loaded here too (loading twice changes nothing). It must not fail: the list of plugins
-- is built from it.
pcall(function()
    require("core.i18n").load()
end)

local _ = require("gettext")
local V = require("opds_plus_version")
return {
    name = "opdsplus",
    fullname = _("OPDS Plus"),
    version = V.VERSION,
    description = _([[OPDS catalog browser with book cover display support. Browse and download books from online catalogs with visual cover previews in list or grid view.]]),
}
