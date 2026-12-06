local helper = require("helper")
local shims = require("support.json_shims")

describe("DiViNa page lists", function()
	local Divina
	local MANIFEST = "https://komga.example.org/opds/v2/books/0B1/manifest"

	before_each(function()
		helper.reset()
		Divina = helper.load("utils.divina", { rapidjson = shims.rapidjson() })
	end)
	after_each(helper.reset)

	local function manifest(entries)
		local parts = {}
		for index, entry in ipairs(entries) do
			parts[index] = entry
		end
		return '{"metadata":{"title":"Comic"},"readingOrder":[' .. table.concat(parts, ",") .. "]}"
	end

	it("lists the images of the reading order, in order, resolved against the manifest", function()
		local pages = assert(Divina.pages(manifest({
			'{"href":"https://komga.example.org/opds/v2/books/0B1/pages/1","type":"image/jpeg","width":800}',
			'{"href":"pages/2","type":"image/png"}',
			'{"href":"/static/3.webp"}',
		}), MANIFEST))
		assert.same({
			"https://komga.example.org/opds/v2/books/0B1/pages/1",
			"https://komga.example.org/opds/v2/books/0B1/pages/2",
			"https://komga.example.org/static/3.webp",
		}, pages)
	end)

	it("leaves out entries that are not images, templated or unusable", function()
		local pages = assert(Divina.pages(manifest({
			'{"href":"chapter.html","type":"text/html"}',
			'{"href":"page{n}.jpg","type":"image/jpeg","templated":true}',
			'{"href":"","type":"image/jpeg"}',
			'{"type":"image/jpeg"}',
			'"not a link"',
			'{"href":"ftp://komga.example.org/1.jpg","type":"image/jpeg"}',
			'{"href":"no-type-no-extension"}',
			'{"href":"kept.JPG?w=600"}',
		}), MANIFEST))
		assert.same({ "https://komga.example.org/opds/v2/books/0B1/kept.JPG?w=600" }, pages)
	end)

	it("takes an image alternate KOReader can show for a page it can't", function()
		local pages = assert(Divina.pages(manifest({
			'{"href":"pages/1","type":"image/avif","alternate":[{"href":"pages/1?convert=jpeg","type":"image/jpeg"}]}',
			'{"href":"pages/2","type":"image/png","alternate":[{"href":"pages/2?convert=jpeg","type":"image/jpeg"}]}',
			'{"href":"pages/3","type":"image/jxl"}',
			'{"href":"pages/4","type":"image/heif","alternate":[{"href":"4.html","type":"text/html"},'
				.. '{"href":"ftp://komga.example.org/4.jpg","type":"image/jpeg"},"no",'
				.. '{"href":"https://cdn.example.net/4.webp","type":"image/webp"}]}',
			'{"href":"5.avif","alternate":[{"href":"5.png"}]}',
		}), MANIFEST))
		assert.same({
			"https://komga.example.org/opds/v2/books/0B1/pages/1?convert=jpeg",
			"https://komga.example.org/opds/v2/books/0B1/pages/2",
			"https://komga.example.org/opds/v2/books/0B1/pages/3",
			"https://cdn.example.net/4.webp",
			"https://komga.example.org/opds/v2/books/0B1/5.png",
		}, pages)
	end)

	it("refuses a manifest without images, a malformed one and an oversized list", function()
		assert.is_nil(Divina.pages(manifest({ '{"href":"a.html","type":"text/html"}' }), MANIFEST))
		assert.is_nil(Divina.pages("{not json", MANIFEST))
		assert.is_nil(Divina.pages('{"readingOrder":"pages"}', MANIFEST))
		assert.is_nil(Divina.pages("", MANIFEST))
		assert.is_nil(Divina.pages(nil, MANIFEST))
		local entries = {}
		for index = 1, 4 do entries[index] = '{"href":"' .. index .. '.jpg"}' end
		local pages, err = Divina.pages(manifest(entries), MANIFEST, 3)
		assert.is_nil(pages)
		assert.matches("too many", err)
		assert.equals(4, #assert(Divina.pages(manifest(entries), MANIFEST, 4)))
	end)
end)
