-- The pages of a DiViNa publication (Readium Web Publication Manifest for visual narratives): the images of
-- its reading order, as absolute URLs, so a page stream can show them one at a time.
local Constants = require("models.constants")
local JsonDecode = require("utils.json_decode")
local url = require("socket.url")

local Divina = {}

local IMAGE_EXTENSIONS = {
	avif = true, bmp = true, gif = true, jpeg = true, jpg = true, jxl = true, png = true, tif = true, tiff = true,
	webp = true,
}

-- What KOReader's RenderImage decodes (MuPDF, and libwebp for WebP); not AVIF, JPEG XL or HEIF
local DECODABLE_TYPES = {
	["image/bmp"] = true, ["image/gif"] = true, ["image/jpeg"] = true, ["image/png"] = true, ["image/tiff"] = true,
	["image/webp"] = true,
}
local DECODABLE_EXTENSIONS = {
	bmp = true, gif = true, jpeg = true, jpg = true, png = true, tif = true, tiff = true, webp = true,
}

local function mediaType(link)
	return type(link.type) == "string" and link.type:lower():match("^%s*([^;%s]+)") or nil
end

local function extensionOf(absolute)
	local path = (url.parse(absolute) or {}).path or ""
	local extension = path:match("%.([%w]+)$")
	return extension and extension:lower()
end

-- An entry without a type is an image only when its path says so
local function isImage(link, absolute)
	local kind = mediaType(link)
	if kind then
		return kind:match("^image/") ~= nil
	end
	return IMAGE_EXTENSIONS[extensionOf(absolute) or ""] == true
end

local function decodable(link, absolute)
	local kind = mediaType(link)
	if kind then
		return DECODABLE_TYPES[kind] == true
	end
	return DECODABLE_EXTENSIONS[extensionOf(absolute) or ""] == true
end

-- The absolute http(s) URL of a link of the reading order, or nil when it can't be fetched
local function resolve(manifest_url, link)
	if type(link) ~= "table" or type(link.href) ~= "string" or link.href == "" or link.templated == true then
		return nil
	end
	local absolute = url.absolute(manifest_url, link.href)
	local parsed = url.parse(absolute)
	if parsed and parsed.host and (parsed.scheme == "http" or parsed.scheme == "https") then
		return absolute
	end
end

-- A page in a format KOReader can't show is fetched from an alternate it can, when the manifest gives one
-- (Komga offers a JPEG conversion of any page that isn't JPEG, PNG or GIF)
local function pageUrl(manifest_url, link, absolute)
	if decodable(link, absolute) or type(link.alternate) ~= "table" then
		return absolute
	end
	for __, alternate in ipairs(link.alternate) do
		local alternate_url = resolve(manifest_url, alternate)
		if alternate_url and decodable(alternate, alternate_url) then
			return alternate_url
		end
	end
	return absolute
end

--- The image pages of a manifest
-- @param body string The manifest (JSON)
-- @param manifest_url string Where the manifest came from; relative links are resolved against it
-- @param max_pages number|nil Most pages accepted (Constants.STREAM_PREFETCH.MAX_MANIFEST_PAGES)
-- @return table|nil Absolute http(s) URLs of the pages, in reading order
-- @return string|nil Why there are none
function Divina.pages(body, manifest_url, max_pages)
	max_pages = max_pages or Constants.STREAM_PREFETCH.MAX_MANIFEST_PAGES
	local manifest, decode_error = JsonDecode.decode(body)
	if type(manifest) ~= "table" then
		return nil, "invalid manifest: " .. tostring(decode_error)
	end
	if type(manifest.readingOrder) ~= "table" then
		return nil, "the manifest has no reading order"
	end
	local pages = {}
	for __, link in ipairs(manifest.readingOrder) do
		local absolute = resolve(manifest_url, link)
		if absolute and isImage(link, absolute) then
			if #pages >= max_pages then
				return nil, "too many pages"
			end
			pages[#pages + 1] = pageUrl(manifest_url, link, absolute)
		end
	end
	if #pages == 0 then
		return nil, "the reading order has no images"
	end
	return pages
end

return Divina
