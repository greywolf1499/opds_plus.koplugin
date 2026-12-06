-- The ledger of downloaded books behind the "downloaded" marks and Open, on real files in a temp dir.
local helper = require("helper")
local lfs = require("lfs")

describe("LocalLibrary", function()
	local LocalLibrary, dir, ledger
	local fs = helper.fs

	local URL = "https://library.example.org/opds/download/42/epub?apiKey=key-of-the-reader"
	local ID = "https://library.example.org:443\nurn:uuid:dune"

	local function load()
		LocalLibrary = helper.load("services.local_library_index", {
			luasettings = require("support.luasettings"),
			["ffi/sha2"] = require("support.sha256_stub"),
		})
	end

	-- The module as a restarted KOReader gets it: the same files, nothing in memory.
	local function restart()
		package.loaded["services.local_library_index"] = nil
		LocalLibrary = require("services.local_library_index")
		LocalLibrary.open(ledger)
	end

	local function book(name)
		local path = dir .. "/" .. name
		local folder = path:match("^(.*)/[^/]*$")
		if lfs.attributes(folder, "mode") ~= "directory" then
			assert(lfs.mkdir(folder))
		end
		assert(fs.write(path, "PK-" .. name))
		return path
	end

	before_each(function()
		helper.reset()
		dir = helper.tmpdir()
		ledger = dir .. "/opdsplus_library.lua"
		load()
	end)

	after_each(helper.reset)

	describe("bookId", function()
		it("is the catalog's origin and the id of the book", function()
			assert.equals(ID, LocalLibrary.bookId("https://Library.Example.org/opds/catalog", "urn:uuid:dune"))
		end)

		it("leaves out the credentials of the catalog address", function()
			assert.equals(ID, LocalLibrary.bookId("https://reader:secret@library.example.org/opds", "urn:uuid:dune"))
		end)

		it("is nil without an id or a catalog address it can read", function()
			assert.is_nil(LocalLibrary.bookId("https://library.example.org/opds", nil))
			assert.is_nil(LocalLibrary.bookId("https://library.example.org/opds", ""))
			assert.is_nil(LocalLibrary.bookId(nil, "urn:uuid:dune"))
			assert.is_nil(LocalLibrary.bookId("not a url", "urn:uuid:dune"))
		end)
	end)

	it("remembers nothing until it is opened", function()
		local path = book("Dune.epub")

		LocalLibrary.record(path, URL, ID)

		assert.is_nil(LocalLibrary.find(ID, { URL }))
		assert.is_nil(lfs.attributes(ledger))
	end)

	it("finds a recorded book by its download link or by its id in the catalog", function()
		LocalLibrary.open(ledger)
		local path = book("Dune.epub")

		LocalLibrary.record(path, URL, ID)

		assert.equals(path, LocalLibrary.find(nil, { "https://elsewhere.example.org/other.epub", URL }))
		assert.equals(path, LocalLibrary.find(ID, { "https://library.example.org/opds/download/42/pdf" }))
		assert.is_nil(LocalLibrary.find("https://library.example.org:443\nurn:uuid:other", { URL .. "x" }))
		assert.is_nil(LocalLibrary.find(nil, nil))
	end)

	it("writes the ledger only when flushed, and finds the books again after a restart", function()
		LocalLibrary.open(ledger)
		local path = book("Dune.epub")
		LocalLibrary.record(path, URL, ID)
		assert.is_nil(lfs.attributes(ledger))

		LocalLibrary.flush()
		restart()

		assert.equals(path, LocalLibrary.find(nil, { URL }))
		assert.equals(path, LocalLibrary.find(ID))
	end)

	it("keeps no download link in the ledger, where an API key could be read", function()
		LocalLibrary.open(ledger)
		LocalLibrary.record(book("Dune.epub"), URL, ID)
		LocalLibrary.flush()

		local content = fs.read(ledger)
		assert.is_nil(content:find("apiKey", 1, true))
		assert.is_nil(content:find("library.example.org", 1, true))
		assert.is_nil(content:find("urn:uuid:dune", 1, true))
	end)

	it("forgets a book that was deleted, and finds it again once downloaded anew", function()
		LocalLibrary.open(ledger)
		local path = book("Dune.epub")
		LocalLibrary.record(path, URL, ID)
		assert(os.remove(path))

		assert.is_nil(LocalLibrary.find(ID, { URL }))
		LocalLibrary.flush()
		restart()
		book("Dune.epub")
		assert.is_nil(LocalLibrary.find(ID, { URL }))

		LocalLibrary.record(path, URL, ID)
		assert.equals(path, LocalLibrary.find(ID, { URL }))
	end)

	it("keeps a book whose folder is missing, as on a card that is not mounted", function()
		LocalLibrary.open(ledger)
		local path = book("card/Dune.epub")
		LocalLibrary.record(path, URL, ID)
		assert(os.remove(path))
		assert(lfs.rmdir(dir .. "/card"))

		assert.is_nil(LocalLibrary.find(ID, { URL }))

		book("card/Dune.epub")
		assert.equals(path, LocalLibrary.find(ID, { URL }))
	end)

	it("drops the books recorded longest ago once it holds too many", function()
		LocalLibrary.open(ledger)
		LocalLibrary.MAX_BOOKS = 3
		local paths = {}
		for index = 1, 4 do
			paths[index] = book("book" .. index .. ".epub")
			LocalLibrary.record(paths[index], URL .. index)
		end

		assert.is_nil(LocalLibrary.find(nil, { URL .. 1 }))
		for index = 2, 4 do
			assert.equals(paths[index], LocalLibrary.find(nil, { URL .. index }))
		end
	end)

	it("counts a book downloaded again as recent", function()
		LocalLibrary.open(ledger)
		LocalLibrary.MAX_BOOKS = 2
		local first, second, third = book("first.epub"), book("second.epub"), book("third.epub")
		LocalLibrary.record(first, URL .. 1)
		LocalLibrary.record(second, URL .. 2)
		LocalLibrary.record(first, URL .. 1)
		LocalLibrary.record(third, URL .. 3)

		assert.equals(first, LocalLibrary.find(nil, { URL .. 1 }))
		assert.is_nil(LocalLibrary.find(nil, { URL .. 2 }))
		assert.equals(third, LocalLibrary.find(nil, { URL .. 3 }))
	end)

	it("reads past entries of a damaged ledger it cannot use", function()
		assert(fs.write(ledger, [[return {
			books = { junk = "text", u1 = { path = 5, seq = 1 }, u2 = { path = "/x", seq = "one" } },
			next_seq = "many",
		}]]))
		LocalLibrary.open(ledger)
		local path = book("Dune.epub")

		assert.is_nil(LocalLibrary.find(nil, { URL }))
		LocalLibrary.record(path, URL)
		assert.equals(path, LocalLibrary.find(nil, { URL }))
	end)

	it("counts each change, so that marks worked out before it are redone", function()
		LocalLibrary.open(ledger)
		local before = LocalLibrary.generation()

		LocalLibrary.record(book("Dune.epub"), URL)

		assert.is_true(LocalLibrary.generation() > before)
	end)

	it("deletes the ledger and its backup, and records nothing after", function()
		LocalLibrary.open(ledger)
		LocalLibrary.record(book("Dune.epub"), URL)
		LocalLibrary.flush()
		assert(fs.write(ledger .. ".old", "return {}"))

		LocalLibrary.delete()
		LocalLibrary.record(book("Other.epub"), URL .. "other")
		LocalLibrary.flush()

		assert.is_nil(lfs.attributes(ledger))
		assert.is_nil(lfs.attributes(ledger .. ".old"))
		assert.is_nil(LocalLibrary.find(nil, { URL }))
	end)
end)
