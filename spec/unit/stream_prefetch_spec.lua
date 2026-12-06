local helper = require("helper")

describe("Stream prefetch", function()
	local StreamPrefetch
	local KAVITA = "https://kavita.example.org/api/opds/KEY/image?chapterId=42&pageNumber={pageNumber}"
	local KOMGA = "https://komga.example.org/opds/v1.2/books/0B1/pages/{pageNumber}?convert=jpeg"
	local OTHER = "https://cdn.example.net/pages/{pageNumber}?width={maxWidth}"

	before_each(function()
		helper.reset()
		StreamPrefetch = require("services.stream_prefetch")
	end)
	after_each(helper.reset)

	describe("which streams are read ahead", function()
		it("names the servers whose page requests leave reading progress alone", function()
			assert.equals("kavita", StreamPrefetch.kind(KAVITA))
			assert.equals("komga", StreamPrefetch.kind(KOMGA))
			assert.equals("divina", StreamPrefetch.kind("https://komga.example.org/opds/v2/books/0B1/manifest", true))
			assert.equals("other", StreamPrefetch.kind(OTHER))
			assert.equals("other", StreamPrefetch.kind("https://example.org/opds/v1.2/books/0B1/pages/3"))
			assert.equals("other", StreamPrefetch.kind(nil))
		end)

		it("reads two pages ahead on known servers, and on others only once allowed", function()
			assert.equals(2, StreamPrefetch.pagesAhead({}, "kavita"))
			assert.equals(2, StreamPrefetch.pagesAhead({}, "komga"))
			assert.equals(2, StreamPrefetch.pagesAhead({}, "divina"))
			assert.equals(0, StreamPrefetch.pagesAhead({}, "other"))
			assert.equals(2, StreamPrefetch.pagesAhead({ stream_prefetch_any = true }, "other"))
			assert.equals(3, StreamPrefetch.pagesAhead({ stream_prefetch_pages = 3 }, "komga"))
			assert.equals(0, StreamPrefetch.pagesAhead({ stream_prefetch_pages = 0, stream_prefetch_any = true }, "other"))
		end)

		it("keeps an unusable setting within bounds", function()
			assert.equals(3, StreamPrefetch.pagesAhead({ stream_prefetch_pages = 99 }, "kavita"))
			assert.equals(0, StreamPrefetch.pagesAhead({ stream_prefetch_pages = -1 }, "kavita"))
			assert.equals(1, StreamPrefetch.pagesAhead({ stream_prefetch_pages = 1.6 }, "kavita"))
			assert.equals(2, StreamPrefetch.pagesAhead({ stream_prefetch_pages = "lots" }, "kavita"))
			assert.equals(2, StreamPrefetch.pagesAhead(nil, "kavita"))
		end)
	end)

	describe("kept pages", function()
		it("keeps no page when nothing is read ahead", function()
			local cache = StreamPrefetch.newCache(0)
			assert.is_false(cache:put(1, "one"))
			assert.is_nil(cache:get(1))
		end)

		it("drops the least recently used page past the page limit, before any page is shown", function()
			local cache = StreamPrefetch.newCache(1)
			cache:put(1, "one")
			cache:put(2, "two")
			cache:put(3, "three")
			assert.equals("one", cache:get(1))
			cache:put(4, "four")
			assert.equals("one", cache:get(1))
			assert.is_nil(cache:get(2))
			assert.equals("four", cache:get(4))
		end)

		it("stays within its byte limit and refuses a page too large to keep", function()
			local cache = StreamPrefetch.newCache(5, 10, 6)
			assert.is_true(cache:put(1, "aaaa"))
			assert.is_true(cache:put(2, "bbbb"))
			assert.is_true(cache:put(3, "cccc"))
			assert.is_nil(cache:get(1))
			assert.equals(8, cache.bytes)
			assert.is_false(cache:put(4, "ddddddd"))
			assert.is_nil(cache:get(4))
			assert.equals(8, cache.bytes)
		end)

		it("replaces a page it already has without counting it twice", function()
			local cache = StreamPrefetch.newCache(3)
			cache:put(1, "one")
			cache:put(1, "uno!")
			assert.equals("uno!", cache:get(1))
			assert.equals(4, cache.bytes)
		end)

		it("keeps only the pages around the one shown", function()
			local cache = StreamPrefetch.newCache(5)
			for page = 1, 5 do cache:put(page, tostring(page)) end
			cache:trim(3, 4)
			assert.same({ false, false, true, true, false }, {
				cache:has(1), cache:has(2), cache:has(3), cache:has(4), cache:has(5),
			})
			cache:clear()
			assert.is_false(cache:has(3))
			assert.equals(0, cache.bytes)
		end)

		it("drops one page", function()
			local cache = StreamPrefetch.newCache(3)
			cache:put(1, "one")
			cache:put(2, "two")
			cache:drop(1)
			assert.is_false(cache:has(1))
			assert.equals(3, cache.bytes)
		end)

		it("drops the pages behind the one shown before any page ahead", function()
			local cache = StreamPrefetch.newCache(3, 12, 4)
			cache:focus(5)
			for page = 4, 6 do assert.is_true(cache:put(page, "xxxx")) end
			-- The page shown was read last; the page before it still goes first, then the one shown
			assert.equals("xxxx", cache:get(5))
			assert.is_true(cache:put(7, "xxxx"))
			assert.same({ false, true, true, true }, { cache:has(4), cache:has(5), cache:has(6), cache:has(7) })
			assert.is_true(cache:put(8, "xxxx"))
			assert.same({ false, true, true, true }, { cache:has(5), cache:has(6), cache:has(7), cache:has(8) })
		end)

		it("refuses a page ahead rather than drop a nearer one", function()
			local cache = StreamPrefetch.newCache(3, 8, 4)
			cache:focus(1)
			assert.is_true(cache:put(2, "xxxx"))
			assert.is_true(cache:put(3, "xxxx"))
			assert.is_false(cache:put(4, "xxxx"))
			assert.same({ true, true, false }, { cache:has(2), cache:has(3), cache:has(4) })
			assert.equals(8, cache.bytes)
			-- Pages no longer near the one shown give way to it
			cache:focus(9)
			assert.is_true(cache:put(9, "xxxx"))
			assert.is_true(cache:has(9))
		end)

		-- What services/kavita.lua does: show a page (fetched unless kept), then read ahead until a page is
		-- refused or the pages ahead are all kept
		it("fetches every page once while reading on, whatever the page size", function()
			local ahead, budget, largest = 3, 12, 4
			for size = 1, largest do
				local cache = StreamPrefetch.newCache(ahead, budget, largest)
				local fetched, twice = {}, {}
				local function fetch(page)
					if fetched[page] then twice[#twice + 1] = page end
					fetched[page] = true
					return string.rep("x", size)
				end
				for current = 1, 20 do
					local kept = cache:get(current)
					cache:focus(current)
					if not kept then cache:put(current, fetch(current)) end
					cache:trim(current - 1, current + ahead)
					local page = StreamPrefetch.nextPage(current, 40, ahead, cache)
					while page and cache:put(page, fetch(page)) do
						page = StreamPrefetch.nextPage(current, 40, ahead, cache)
					end
				end
				assert.same({}, twice, "pages of " .. size .. " fetched twice")
				for page = 1, 20 + ahead do
					assert.is_true(fetched[page] == true, "page " .. page .. " of " .. size .. " never fetched")
				end
			end
		end)
	end)

	describe("the next page to fetch", function()
		it("is the nearest page ahead that is not kept, within the stream", function()
			local cache = StreamPrefetch.newCache(4)
			assert.equals(5, StreamPrefetch.nextPage(4, 10, 2, cache))
			cache:put(5, "five")
			assert.equals(6, StreamPrefetch.nextPage(4, 10, 2, cache))
			cache:put(6, "six")
			assert.is_nil(StreamPrefetch.nextPage(4, 10, 2, cache))
			assert.is_nil(StreamPrefetch.nextPage(10, 10, 2, cache))
			assert.equals(10, StreamPrefetch.nextPage(9, 10, 3, StreamPrefetch.newCache(5)))
			assert.is_nil(StreamPrefetch.nextPage(4, 10, 0, cache))
		end)
	end)
end)
