local datastorage = require("support.datastorage")
local helper = require("helper")

describe("StockImport", function()
	local StockImport, storage, dir

	local function write(path, content)
		local handle = assert(io.open(path, "wb"))
		handle:write(content)
		handle:close()
	end

	local function read(path)
		local handle = assert(io.open(path, "rb"))
		local content = handle:read("*a")
		handle:close()
		return content
	end

	-- A settings file as KOReader's OPDS plugin writes it
	local function stockFile(servers_lua)
		write(StockImport.path(), "-- we can read Lua syntax here!\nreturn {\n    [\"servers\"] = " .. servers_lua .. ",\n}\n")
	end

	before_each(function()
		helper.reset()
		dir = helper.tmpdir()
		storage = datastorage.new(dir)
		StockImport = helper.load("core.stock_import", { datastorage = storage })
	end)

	after_each(helper.reset)

	it("keeps its catalogs in settings/opds.lua of KOReader", function()
		assert.equals(dir .. "/settings/opds.lua", StockImport.path())
	end)

	describe("read", function()
		it("has nothing to read without the file", function()
			assert.is_false(StockImport.available())
			local catalogs, reason = StockImport.read()
			assert.is_nil(catalogs)
			assert.equals("missing", reason)
		end)

		it("copies the fields that both plugins have, with the username and the password", function()
			stockFile([[{
				{ title = "Library", url = "https://lib.example/opds", username = "ann", password = "pw", raw_names = true, sync = true },
				{ title = "Plain", url = "https://plain.example/opds" },
			}]])

			assert.is_true(StockImport.available())
			assert.same({
				{ title = "Library", url = "https://lib.example/opds", username = "ann", password = "pw", raw_names = true, sync = true },
				{ title = "Plain", url = "https://plain.example/opds" },
			}, StockImport.read())
		end)

		it("takes the title and the address as they would be typed in the edit dialog", function()
			stockFile([[{
				{ title = "  Spaces  ", url = "  books.example/opds  ", username = "", password = "" },
			}]])

			assert.same({ { title = "Spaces", url = "http://books.example/opds" } }, StockImport.read())
		end)

		it("leaves out what is not a catalog and keeps the order of the rest", function()
			stockFile([[{
				{ title = "One", url = "http://one.example" },
				"not a catalog",
				{ title = "No address" },
				{ url = "http://no-title.example" },
				{ title = "Two", url = "http://two.example" },
			}]])

			local catalogs = StockImport.read()
			assert.equals(2, #catalogs)
			assert.same({ "One", "Two" }, { catalogs[1].title, catalogs[2].title })
		end)

		it("has no catalogs of its own when the file lists none", function()
			write(StockImport.path(), "return { [\"settings\"] = {} }\n")

			assert.same({}, StockImport.read())
		end)

		it("does not change the file", function()
			stockFile([[{ { title = "One", url = "http://one.example", password = "pw" } }]])
			local before = read(StockImport.path())

			StockImport.read()
			StockImport.plan({}, StockImport.read())

			assert.equals(before, read(StockImport.path()))
		end)

		it("loads the file with nothing of KOReader in reach", function()
			local marker = dir .. "/touched"
			write(StockImport.path(), 'os.execute("touch ' .. marker .. '")\nreturn { servers = {} }\n')

			local catalogs, reason = StockImport.read()

			assert.is_nil(catalogs)
			assert.equals("unreadable", reason)
			assert.is_nil(io.open(marker, "rb"))
		end)

		it("does not read what is not a settings file", function()
			write(StockImport.path(), "this is not Lua {")
			assert.equals("unreadable", select(2, StockImport.read()))

			write(StockImport.path(), 'return "text"')
			assert.equals("unreadable", select(2, StockImport.read()))

			write(StockImport.path(), "return {} -- " .. ("x"):rep(1024 * 1024 + 1))
			assert.equals("unreadable", select(2, StockImport.read()))
		end)
	end)

	describe("plan", function()
		local function catalog(title, url, username)
			return { title = title, url = url, username = username }
		end

		it("adds the catalogs OPDS Plus does not have and counts the ones it has", function()
			local servers = { catalog("Mine", "http://mine.example/opds"), catalog("Shared", "http://shared.example/opds") }

			local plan = StockImport.plan(servers, {
				catalog("Shared in KOReader", "http://shared.example/opds"),
				catalog("Other", "http://other.example/opds"),
			})

			assert.equals(1, #plan.new)
			assert.equals("Other", plan.new[1].title)
			assert.equals(1, plan.same)
			assert.equals(1, plan.removed)
		end)

		it("takes addresses that differ only in the case of the host or a closing slash for the same", function()
			local plan = StockImport.plan({ catalog("A", "http://Lib.Example/opds/") }, {
				catalog("A", "HTTP://lib.example/opds"),
			})

			assert.equals(0, #plan.new)
			assert.equals(1, plan.same)
		end)

		it("does not take the case of the path for the same", function()
			local plan = StockImport.plan({ catalog("A", "http://lib.example/OPDS") }, { catalog("A", "http://lib.example/opds") })

			assert.equals(1, #plan.new)
		end)

		it("takes another username on the same address for another catalog", function()
			local plan = StockImport.plan({ catalog("Ann", "http://lib.example", "ann") }, {
				catalog("Ann", "http://lib.example", "ann"),
				catalog("Bob", "http://lib.example", "bob"),
			})

			assert.equals(1, #plan.new)
			assert.equals("Bob", plan.new[1].title)
		end)

		it("lists a catalog once, whatever its plugin lists", function()
			local plan = StockImport.plan({}, {
				catalog("One", "http://one.example"),
				catalog("One again", "http://one.example"),
			})

			assert.equals(1, #plan.new)
			assert.equals(1, #plan.items)
		end)

		it("does not bring back a catalog both plugins list when they are new that was removed on purpose", function()
			local plan = StockImport.plan({}, {
				catalog("Project Gutenberg", "https://m.gutenberg.org/ebooks.opds/?format=opds"),
				catalog("Mine", "http://mine.example"),
			})

			assert.equals(1, #plan.new)
			assert.equals("Mine", plan.new[1].title)
			assert.equals(2, #plan.items)
		end)

		it("brings a catalog of the same address that has a login, which is not the one listed when new", function()
			local plan = StockImport.plan({}, {
				catalog("Gutenberg", "https://m.gutenberg.org/ebooks.opds/?format=opds", "ann"),
			})

			assert.equals(1, #plan.new)
		end)
	end)

	describe("merge", function()
		it("adds the new catalogs at the end, as copies of what both plugins have", function()
			local servers = { { title = "Mine", url = "http://mine.example", headers = { { name = "X", value = "y" } } } }
			local incoming = { { title = "New", url = "http://new.example", username = "ann", password = "pw", sync = true } }

			local added = StockImport.merge(servers, StockImport.plan(servers, incoming))

			assert.equals(1, added)
			assert.equals(2, #servers)
			assert.same({ title = "New", url = "http://new.example", username = "ann", password = "pw", sync = true }, servers[2])
			assert.not_equal(incoming[1], servers[2])
			assert.equals("Mine", servers[1].title)
		end)

		it("adds nothing the second time", function()
			local servers = {}
			local incoming = { { title = "New", url = "http://new.example" } }

			StockImport.merge(servers, StockImport.plan(servers, incoming))
			local added = StockImport.merge(servers, StockImport.plan(servers, incoming))

			assert.equals(0, added)
			assert.equals(1, #servers)
		end)
	end)

	describe("replace", function()
		it("makes the list that of KOReader's plugin, in its order, in the same table", function()
			local servers = { { title = "Mine", url = "http://mine.example" } }
			local list = servers

			StockImport.replace(servers, StockImport.plan(servers, {
				{ title = "B", url = "http://b.example" },
				{ title = "A", url = "http://a.example" },
			}))

			assert.equals(list, servers)
			assert.same({ "B", "A" }, { servers[1].title, servers[2].title })
			assert.equals(2, #servers)
		end)

		it("keeps what OPDS Plus knows of a catalog that is in both", function()
			local mine = { title = "Mine", url = "http://both.example", headers = { { name = "X", value = "y" } }, folder_template = "{Author}" }
			local servers = { mine }

			StockImport.replace(servers, StockImport.plan(servers, { { title = "Theirs", url = "http://both.example" } }))

			assert.equals(mine, servers[1])
			assert.equals("{Author}", servers[1].folder_template)
		end)

		it("says which catalogs are no more", function()
			local gone = { title = "Gone", url = "http://gone.example" }
			local kept = { title = "Kept", url = "http://kept.example" }
			local servers = { gone, kept }

			local removed = StockImport.replace(servers, StockImport.plan(servers, { { title = "Kept", url = "http://kept.example" } }))

			assert.same({ gone }, removed)
			assert.same({ kept }, servers)
		end)

		it("brings the catalogs that both plugins list when they are new, as it takes the whole list", function()
			local servers = {}

			StockImport.replace(servers, StockImport.plan(servers, {
				{ title = "Project Gutenberg", url = "https://m.gutenberg.org/ebooks.opds/?format=opds" },
			}))

			assert.equals("Project Gutenberg", servers[1].title)
		end)
	end)
end)
