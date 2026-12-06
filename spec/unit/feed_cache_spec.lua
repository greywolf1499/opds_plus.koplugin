local helper = require("helper")
local lfs = require("lfs")
local datastorage = require("support.datastorage")

describe("FeedCache", function()
	local fs = helper.fs
	local KEY = "opds|catalog|request-v2:0123abcd"
	local URL = "https://library.example.org/opds/new"
	local CATALOG = "https://library.example.org/opds"
	local FEED = "<feed><title>New</title><entry><title>A Book</title></entry></feed>"

	local FeedCache, Constants, data_dir, cache_dir

	local function load()
		package.loaded["services.feed_cache"] = nil
		FeedCache = helper.load("services.feed_cache", {
			datastorage = datastorage.new(data_dir),
			["ffi/sha2"] = require("support.sha256_stub"),
		})
		Constants = require("models.constants")
	end

	local function entry(overrides)
		local value = {
			xml = FEED,
			url = URL,
			catalog = CATALOG,
			etag = '"v1"',
			last_modified = "Mon, 02 Nov 2026 10:00:00 GMT",
			content_type = "application/atom+xml;profile=opds-catalog",
			authentication_link = "/auth.json",
			response_url = "https://library.example.org/opds/new/",
		}
		for name, override in pairs(overrides or {}) do
			value[name] = override ~= false and override or nil
		end
		return value
	end

	local function stored()
		if lfs.attributes(cache_dir, "mode") ~= "directory" then
			return {}
		end
		return fs.list(cache_dir)
	end

	-- The file that holds `key`, found by storing it and seeing which name appears.
	local function pathOf(key)
		local before = {}
		for _, name in ipairs(stored()) do before[name] = true end
		assert.is_true(FeedCache.put(key, entry()))
		for _, name in ipairs(stored()) do
			if not before[name] then return cache_dir .. "/" .. name end
		end
		error("no new file for " .. key)
	end

	local function age(path, seconds)
		local now = os.time()
		lfs.touch(path, now - seconds, now - seconds)
	end

	before_each(function()
		helper.reset()
		data_dir = helper.tmpdir()
		cache_dir = data_dir .. "/cache/opds_plus/feeds"
		load()
	end)

	after_each(helper.reset)

	describe("a stored feed", function()
		it("comes back with its validators, addresses and the time it was saved", function()
			local before = os.time()
			assert.is_true(FeedCache.put(KEY, entry()))

			local copy = FeedCache.get(KEY)
			assert.equals(FEED, copy.xml)
			assert.equals('"v1"', copy.etag)
			assert.equals("Mon, 02 Nov 2026 10:00:00 GMT", copy.last_modified)
			assert.equals("application/atom+xml;profile=opds-catalog", copy.content_type)
			assert.equals("/auth.json", copy.authentication_link)
			assert.equals("https://library.example.org/opds/new/", copy.response_url)
			assert.equals(URL, copy.url)
			assert.equals(CATALOG, copy.catalog)
			assert.is_true(copy.saved_at >= before - 1)
			assert.is_nil(copy.key)
			assert.is_true(FeedCache.has(KEY))
		end)

		it("keeps optional fields out when the server gave none", function()
			assert.is_true(FeedCache.put(KEY, entry({
				etag = false, last_modified = false, authentication_link = false, response_url = false,
			})))

			local copy = FeedCache.get(KEY)
			assert.equals(FEED, copy.xml)
			assert.is_nil(copy.etag)
			assert.is_nil(copy.last_modified)
			assert.is_nil(copy.authentication_link)
			assert.is_nil(copy.response_url)
		end)

		it("keeps a body with blank lines, tabs and binary bytes intact", function()
			local body = "{\n\n\t\"title\": \"x\"\0\255\n\n}\n"
			assert.is_true(FeedCache.put(KEY, entry({ xml = body })))

			assert.equals(body, FeedCache.get(KEY).xml)
		end)

		it("is named by a hash of its key, never by the address or the credentials in it", function()
			local path = pathOf(KEY)

			assert.matches("^" .. cache_dir:gsub("%p", "%%%0") .. "/%x+%.feed$", path)
			assert.equals(64 + #".feed", #path:match("[^/]+$"))
		end)

		it("replaces the copy kept for the same key", function()
			assert.is_true(FeedCache.put(KEY, entry()))
			assert.is_true(FeedCache.put(KEY, entry({ xml = "<feed>v2</feed>", etag = '"v2"' })))

			assert.equals("<feed>v2</feed>", FeedCache.get(KEY).xml)
			assert.equals('"v2"', FeedCache.get(KEY).etag)
			assert.equals(1, #stored())
		end)

		it("keeps different keys apart", function()
			assert.is_true(FeedCache.put(KEY, entry()))
			assert.is_true(FeedCache.put(KEY .. "-other", entry({ xml = "<feed>other</feed>" })))

			assert.equals(FEED, FeedCache.get(KEY).xml)
			assert.equals("<feed>other</feed>", FeedCache.get(KEY .. "-other").xml)
		end)
	end)

	describe("nothing is returned", function()
		it("for a key that was never stored", function()
			assert.is_nil(FeedCache.get(KEY))
			assert.is_false(FeedCache.has(KEY))
		end)

		it("for a file that is not a saved feed", function()
			local path = pathOf(KEY)
			fs.write(path, "garbage without a header")

			assert.is_nil(FeedCache.get(KEY))
		end)

		it("for a file whose header never ends", function()
			local path = pathOf(KEY)
			fs.write(path, "OPDSPLUS-FEED 1\nkey\t" .. KEY .. "\nurl\t" .. URL)

			assert.is_nil(FeedCache.get(KEY))
		end)

		it("for a file saved for another key (a hash collision or a copied file)", function()
			local path = pathOf(KEY)
			fs.write(path, "OPDSPLUS-FEED 1\nkey\tsomething else\n\n" .. FEED)

			assert.is_nil(FeedCache.get(KEY))
		end)

		it("for a file with a malformed header line", function()
			local path = pathOf(KEY)
			fs.write(path, "OPDSPLUS-FEED 1\nkey\t" .. KEY .. "\nnot a field\n\n" .. FEED)

			assert.is_nil(FeedCache.get(KEY))
		end)

		it("for a file of a newer format", function()
			local path = pathOf(KEY)
			fs.write(path, "OPDSPLUS-FEED 2\nkey\t" .. KEY .. "\n\n" .. FEED)

			assert.is_nil(FeedCache.get(KEY))
		end)

		it("for an empty body", function()
			local path = pathOf(KEY)
			fs.write(path, "OPDSPLUS-FEED 1\nkey\t" .. KEY .. "\n\n")

			assert.is_nil(FeedCache.get(KEY))
		end)
	end)

	describe("refuses to store", function()
		it("a feed larger than one copy may be", function()
			local limit = Constants.FEED_CACHE.MAX_ENTRY_BYTES
			assert.is_false(FeedCache.put(KEY, entry({ xml = ("x"):rep(limit + 1) })))
			assert.same({}, stored())

			assert.is_true(FeedCache.put(KEY, entry({ xml = ("x"):rep(limit) })))
		end)

		it("an empty or missing body", function()
			assert.is_false(FeedCache.put(KEY, entry({ xml = "" })))
			assert.is_false(FeedCache.put(KEY, entry({ xml = false })))
			assert.same({}, stored())
		end)

		local broken = { { "a line feed", "\n" }, { "a carriage return", "\r" } }
		for _, case in ipairs(broken) do
			it("a header value with " .. case[1] .. ", which would end the header early", function()
				assert.is_false(FeedCache.put(KEY, entry({ etag = '"v1"' .. case[2] .. "key\tforged" })))
				assert.is_false(FeedCache.put(KEY, entry({ url = URL .. case[2] })))
				assert.is_false(FeedCache.put(KEY .. case[2], entry()))
				assert.same({}, stored())
			end)
		end

		it("without a key", function()
			assert.is_false(FeedCache.put(nil, entry()))
			assert.is_nil(FeedCache.get(nil))
			assert.is_false(FeedCache.has(nil))
		end)
	end)

	describe("a newer page that cannot be saved", function()
		-- The copy kept before is out of date, and would be shown as the page
		it("drops the previous copy when it cannot be written", function()
			local path = pathOf(KEY)
			assert.is_true(lfs.mkdir(path .. ".tmp"))

			assert.is_false(FeedCache.put(KEY, entry({ xml = "<feed>v2</feed>" })))

			assert.is_nil(FeedCache.get(KEY))
			assert.is_false(fs.exists(path))
		end)

		it("drops the previous copy when it is too large to keep", function()
			pathOf(KEY)
			pathOf(KEY .. "-other")

			local limit = Constants.FEED_CACHE.MAX_ENTRY_BYTES
			assert.is_false(FeedCache.put(KEY, entry({ xml = ("x"):rep(limit + 1) })))

			assert.is_nil(FeedCache.get(KEY))
			assert.equals(FEED, FeedCache.get(KEY .. "-other").xml)
		end)
	end)

	it("removes one copy", function()
		local path = pathOf(KEY)
		pathOf(KEY .. "-other")

		FeedCache.remove(KEY)
		FeedCache.remove(KEY .. "-missing")
		FeedCache.remove(nil)

		assert.is_false(fs.exists(path))
		assert.is_true(FeedCache.has(KEY .. "-other"))
	end)

	describe("a copy the server confirmed", function()
		it("is marked as saved now", function()
			local path = pathOf(KEY)
			age(path, 3600)
			local old = FeedCache.get(KEY).saved_at

			assert.is_true(FeedCache.touch(KEY))

			assert.is_true(FeedCache.get(KEY).saved_at >= old + 3600 - 1)
			assert.is_false(FeedCache.touch(KEY .. "-missing"))
			assert.is_false(fs.exists(cache_dir .. "/missing"))
		end)

		it("is marked when it is the version the server confirmed", function()
			local path = pathOf(KEY)
			age(path, 3600)
			local old = FeedCache.get(KEY).saved_at

			assert.is_true(FeedCache.touch(KEY, { etag = '"v1"', last_modified = "Mon, 02 Nov 2026 10:00:00 GMT" }))

			assert.is_true(FeedCache.get(KEY).saved_at >= old + 3600 - 1)
		end)

		it("is left alone when it is another version", function()
			local path = pathOf(KEY)
			age(path, 3600)
			local old = FeedCache.get(KEY).saved_at

			assert.is_false(FeedCache.touch(KEY, { etag = '"v2"', last_modified = "Mon, 02 Nov 2026 10:00:00 GMT" }))
			assert.is_false(FeedCache.touch(KEY, { etag = '"v1"' }))

			assert.equals(old, FeedCache.get(KEY).saved_at)
		end)
	end)

	describe("the size limit", function()
		local function three()
			local oldest = pathOf(KEY .. "-1")
			local middle = pathOf(KEY .. "-2")
			local newest = pathOf(KEY .. "-3")
			age(oldest, 300)
			age(middle, 200)
			age(newest, 100)
			return oldest, middle, newest
		end

		it("drops the copies used longest ago first", function()
			local oldest, middle, newest = three()
			local size = lfs.attributes(newest, "size")

			assert.is_true(FeedCache.put(KEY .. "-4", entry(), size * 3))

			assert.is_false(fs.exists(oldest))
			assert.is_true(fs.exists(middle))
			assert.is_true(fs.exists(newest))
			assert.is_not_nil(FeedCache.get(KEY .. "-4"))
		end)

		it("never drops the copy just written, even alone over the limit", function()
			local oldest, middle, newest = three()

			assert.is_true(FeedCache.put(KEY .. "-4", entry(), 1))

			assert.is_false(fs.exists(oldest))
			assert.is_false(fs.exists(middle))
			assert.is_false(fs.exists(newest))
			assert.is_not_nil(FeedCache.get(KEY .. "-4"))
		end)

		it("drops nothing without a limit", function()
			three()

			FeedCache.put(KEY .. "-4", entry(), nil)
			FeedCache.put(KEY .. "-5", entry(), 0)

			assert.equals(5, #stored())
		end)

		it("leaves files that are not saved feeds alone", function()
			three()
			fs.write(cache_dir .. "/notes.txt", ("n"):rep(4096))

			FeedCache.put(KEY .. "-4", entry(), 1)

			assert.is_true(fs.exists(cache_dir .. "/notes.txt"))
		end)
	end)

	describe("purgeCatalog", function()
		it("removes the copies of one catalog only", function()
			assert.is_true(FeedCache.put(KEY .. "-a", entry()))
			assert.is_true(FeedCache.put(KEY .. "-b", entry({ url = CATALOG .. "/b" })))
			assert.is_true(FeedCache.put(KEY .. "-other", entry({ catalog = "https://other.example/opds" })))

			assert.equals(2, FeedCache.purgeCatalog(CATALOG))

			assert.is_nil(FeedCache.get(KEY .. "-a"))
			assert.is_nil(FeedCache.get(KEY .. "-b"))
			assert.is_not_nil(FeedCache.get(KEY .. "-other"))
		end)

		it("does nothing for a catalog that has no copies, or when nothing was ever saved", function()
			assert.equals(0, FeedCache.purgeCatalog(CATALOG))
			assert.is_true(FeedCache.put(KEY, entry()))
			assert.equals(0, FeedCache.purgeCatalog("https://other.example/opds"))
			assert.equals(0, FeedCache.purgeCatalog(nil))
			assert.is_not_nil(FeedCache.get(KEY))
		end)
	end)

	describe("clear", function()
		it("removes every copy and leftover temporary file, and keeps other files", function()
			assert.is_true(FeedCache.put(KEY, entry()))
			local path = pathOf(KEY .. "-2")
			fs.write(path .. ".tmp", "half a feed")
			fs.write(cache_dir .. "/notes.txt", "keep me")

			FeedCache.clear()

			assert.same({ "notes.txt" }, stored())
			assert.is_nil(FeedCache.get(KEY))
		end)

		it("does nothing when nothing was ever saved", function()
			assert.has_no.errors(FeedCache.clear)
			assert.is_nil(lfs.attributes(data_dir .. "/cache", "mode"))
		end)
	end)

	describe("purge", function()
		it("removes the copies and the plugin's cache directories", function()
			assert.is_true(FeedCache.put(KEY, entry()))

			FeedCache.purge()

			assert.is_nil(lfs.attributes(data_dir .. "/cache/opds_plus", "mode"))
			assert.equals("directory", lfs.attributes(data_dir .. "/cache", "mode"))
		end)

		it("keeps the plugin's cache directory while covers are still in it", function()
			assert.is_true(FeedCache.put(KEY, entry()))
			fs.write(data_dir .. "/cache/opds_plus/covers/a.img", "cover")

			FeedCache.purge()

			assert.is_nil(lfs.attributes(cache_dir, "mode"))
			assert.is_true(fs.exists(data_dir .. "/cache/opds_plus/covers/a.img"))
		end)
	end)

	it("counts the copies and the space they take", function()
		assert.same({ count = 0, bytes = 0 }, FeedCache.stats())
		local first = pathOf(KEY)
		local second = pathOf(KEY .. "-2")
		fs.write(cache_dir .. "/notes.txt", "not counted")

		assert.same({
			count = 2,
			bytes = lfs.attributes(first, "size") + lfs.attributes(second, "size"),
		}, FeedCache.stats())
	end)

	it("deletes only its own file names, inside its own directory", function()
		-- Stand-in filesystem: nothing here can reach the disk.
		local removed, rmdirs = {}, {}
		local listing = { ".", "..", "a.feed", "b.feed.tmp", "notes.txt", "cover.img", "feed", "x.feed.bak" }
		local fake_lfs = {
			attributes = function(path, field)
				local attr = path == "/fake/data/cache/opds_plus/feeds"
					and { mode = "directory", size = 0, modification = 0 }
					or { mode = "file", size = 10, modification = 0 }
				if field then return attr[field] end
				return attr
			end,
			symlinkattributes = function() return nil end,
			dir = function()
				local i = 0
				return function()
					i = i + 1
					return listing[i]
				end
			end,
			rmdir = function(path) rmdirs[#rmdirs + 1] = path return nil end,
			mkdir = function() return nil end,
			touch = function() return nil end,
		}
		helper.global("os", setmetatable({
			remove = function(path) removed[#removed + 1] = path return true end,
		}, { __index = os }))
		package.loaded["services.feed_cache"] = nil
		FeedCache = helper.load("services.feed_cache", {
			datastorage = { getFullDataDir = function() return "/fake/data" end },
			["libs/libkoreader-lfs"] = fake_lfs,
			["ffi/sha2"] = require("support.sha256_stub"),
		})

		FeedCache.clear()
		FeedCache.purge()

		local dir = "/fake/data/cache/opds_plus/feeds"
		assert.same({ dir .. "/a.feed", dir .. "/b.feed.tmp", dir .. "/a.feed", dir .. "/b.feed.tmp" }, removed)
		assert.same({ dir, "/fake/data/cache/opds_plus" }, rmdirs)
	end)
end)
