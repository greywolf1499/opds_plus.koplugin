local helper = require("helper")
local ui_stub = require("support.ui")

-- Sync of a catalog whose own page lists no books, only links to other feeds (a combined feed, or a start page
-- with categories). Feeds are tables; DownloadManager is a fake that knows which books are on the device.
describe("SyncManager with linked feeds", function()
	local SyncManager, Constants, logger, dir, on_device

	local ROOT = "https://library.example.org/opds"
	local BOOKS = "https://library.example.org/dl/"

	local function book(title)
		return { title = title, acquisitions = { { href = BOOKS .. title .. ".epub", type = "application/epub+zip" } } }
	end

	local function link(title, url)
		return { title = title, url = url, acquisitions = {} }
	end

	-- What browser:genItemTableFromURL gives for a feed: the entries, and the feed's next page in `hrefs`
	local function page(entries, next_url)
		local items = { hrefs = { next = next_url } }
		for index, entry in ipairs(entries) do
			items[index] = entry
		end
		return items
	end

	-- The parts of OPDSBrowser that sync uses. `feeds` maps an address to its page, or to a function that
	-- stands in for loading it.
	local function new_browser(feeds, settings)
		local browser = {
			settings = settings or {},
			pending_syncs = {},
			fetched = {},
			updated = {},
		}
		browser.settings.sync_dir = dir
		function browser:genItemTableFromURL(url)
			self.fetched[#self.fetched + 1] = url
			local feed = feeds[url]
			if type(feed) == "function" then
				return feed()
			end
			return feed or page({})
		end
		function browser:getFileName(item)
			return item.title
		end
		function browser:getLocalDownloadPath(filename, filetype)
			return dir .. "/" .. filename .. "." .. filetype
		end
		function browser:updateFieldInCatalog(server, name, value)
			server[name] = value
			self.updated[#self.updated + 1] = name
		end
		return browser
	end

	local function sync(browser, server)
		server = server or {}
		server.url = server.url or ROOT
		server.title = server.title or "Library"
		SyncManager.fillPendingSyncs(browser, server)
		return server
	end

	-- Titles of the books queued, sorted
	local function queued(browser)
		local titles = {}
		for _, pending in ipairs(browser.pending_syncs) do
			titles[#titles + 1] = pending.file:match("([^/]+)%.epub$")
		end
		table.sort(titles)
		return table.concat(titles, ",")
	end

	local function timesFetched(browser, url)
		local count = 0
		for _, fetched in ipairs(browser.fetched) do
			if fetched == url then
				count = count + 1
			end
		end
		return count
	end

	before_each(function()
		helper.reset()
		on_device = {}
		dir = helper.tmpdir()
		local stubs = {
			device = {},
			["ui/downloadmgr"] = {},
			["core.state_manager"] = { getInstance = function() return { markDirty = function() end } end },
			["core.download_manager"] = {
				getFiletype = function(acquisition)
					return acquisition.href:match("%.(%w+)$")
				end,
				-- A book the "downloaded" marks know of
				findDownloaded = function(_, item)
					return on_device[item.acquisitions[1].href] and "/elsewhere/book.epub" or nil
				end,
				bookId = function()
					return nil
				end,
			},
		}
		for name, stand_in in pairs(ui_stub.new().stubs) do
			stubs[name] = stand_in
		end
		SyncManager = helper.load("core.sync_manager", stubs)
		Constants = require("models.constants")
		logger = require("logger")
	end)

	after_each(helper.reset)

	-- A combined feed: a Calibre-Web catalog (a menu of feeds) and a daily paper
	local function combinedFeed()
		return {
			[ROOT] = page({ link("Calibre-Web", ROOT .. "/cw"), link("Paper", ROOT .. "/paper") }),
			[ROOT .. "/cw"] = page({ link("New", ROOT .. "/cw/new"), link("Authors", ROOT .. "/cw/authors") }),
			[ROOT .. "/cw/new"] = page({ book("A"), book("B") }, ROOT .. "/cw/new?page=2"),
			[ROOT .. "/cw/new?page=2"] = page({ book("C") }),
			[ROOT .. "/cw/authors"] = page({ link("Ann", ROOT .. "/cw/authors/ann") }),
			[ROOT .. "/cw/authors/ann"] = page({ book("A") }),
			[ROOT .. "/paper"] = page({ book("Paper") }),
		}
	end

	it("queues the books of every linked feed and its next pages, each once", function()
		local browser = new_browser(combinedFeed())
		sync(browser)
		assert.equals("A,B,C,Paper", queued(browser))
	end)

	it("logs how many books each feed had", function()
		sync(new_browser(combinedFeed()))
		assert.is_true(logger.logged("dbg", ROOT .. "/cw/new?page=2"))
		assert.is_true(logger.logged("dbg", ROOT .. "/paper"))
	end)

	it("leaves the newest-book marker of the catalog alone", function()
		local browser = new_browser(combinedFeed())
		local server = sync(browser, { last_download = "something" })
		assert.same({}, browser.updated)
		assert.equals("something", server.last_download)
	end)

	it("does not open a feed more than " .. 3 .. " links below the catalog's page", function()
		assert.equals(3, Constants.SYNC.LINKED_FEEDS_MAX_DEPTH)
		local browser = new_browser({
			[ROOT] = page({ link("1", ROOT .. "/1") }),
			[ROOT .. "/1"] = page({ book("One"), link("2", ROOT .. "/2") }),
			[ROOT .. "/2"] = page({ book("Two"), link("3", ROOT .. "/3") }),
			[ROOT .. "/3"] = page({ book("Three"), link("4", ROOT .. "/4") }),
			[ROOT .. "/4"] = page({ book("Four") }),
		})
		sync(browser)
		assert.equals("One,Three,Two", queued(browser))
		assert.equals(0, timesFetched(browser, ROOT .. "/4"))
	end)

	it("opens no more than " .. 40 .. " feed pages, the catalog's page included", function()
		assert.equals(40, Constants.SYNC.LINKED_FEEDS_MAX_PAGES)
		local feeds = { [ROOT] = page({}) }
		for index = 1, 60 do
			feeds[ROOT][index] = link("Feed " .. index, ROOT .. "/" .. index)
			feeds[ROOT .. "/" .. index] = page({ book("Book" .. index) })
		end
		local browser = new_browser(feeds)
		sync(browser, { title = "Wide" })
		-- getSyncDownloadList reads the catalog's page first and finds no books
		assert.equals(1 + 40, #browser.fetched)
		assert.equals(39, #browser.pending_syncs)
	end)

	it("counts the maximum number of books to sync across all feeds", function()
		local browser = new_browser(combinedFeed(), { sync_max_dl = 2 })
		sync(browser)
		assert.equals(2, #browser.pending_syncs)
	end)

	it("opens a feed only once when links go round in a loop", function()
		local browser = new_browser({
			[ROOT] = page({ link("B", ROOT .. "/b"), link("Itself", ROOT) }),
			[ROOT .. "/b"] = page({ link("Back", ROOT), link("Next of itself", ROOT .. "/b"), book("L") }, ROOT .. "/b"),
		})
		sync(browser)
		assert.equals("L", queued(browser))
		assert.equals(1, timesFetched(browser, ROOT .. "/b"))
	end)

	it("carries on when a feed can't be loaded", function()
		local browser = new_browser({
			[ROOT] = page({ link("Broken", ROOT .. "/broken"), link("Empty", ROOT .. "/empty"), link("Good", ROOT .. "/good") }),
			[ROOT .. "/broken"] = function() error("timeout") end,
			[ROOT .. "/empty"] = function() return {} end,
			[ROOT .. "/good"] = page({ book("G") }),
		})
		sync(browser)
		assert.equals("G", queued(browser))
		assert.is_true(logger.logged("warn", ROOT .. "/broken"))
	end)

	it("syncs a catalog that lists books on its own page as before, without opening its links", function()
		local browser = new_browser({
			[ROOT] = page({ book("X"), book("Y"), link("More", ROOT .. "/more") }),
			[ROOT .. "/more"] = page({ book("Z") }),
		})
		local server = sync(browser)
		assert.equals("X,Y", queued(browser))
		assert.equals(BOOKS .. "X.epub", server.last_download)
		assert.equals(0, timesFetched(browser, ROOT .. "/more"))
	end)

	it("keeps the usual sync of a Project Gutenberg listing, whose books are links to a page each", function()
		local browser = new_browser({
			[ROOT] = page({ link("Book page", ROOT .. "/ebooks/1.opds") }),
			[ROOT .. "/ebooks/1.opds"] = page({ link("Related", ROOT .. "/related"), book("Gutenberg") }),
			[ROOT .. "/related"] = page({ book("Other") }),
		})
		local server = sync(browser)
		assert.equals(1, #browser.pending_syncs)
		assert.equals(BOOKS .. "Gutenberg.epub", browser.pending_syncs[1].url)
		assert.equals(BOOKS .. "Gutenberg.epub", server.last_download)
		assert.equals(0, timesFetched(browser, ROOT .. "/related"))
	end)

	it("does not open Project Gutenberg's book pages below the catalog's page", function()
		local browser = new_browser({
			[ROOT] = page({ link("Gutenberg", ROOT .. "/gutenberg") }),
			[ROOT .. "/gutenberg"] = page({ link("Book page", ROOT .. "/ebooks/1.opds") }),
		})
		sync(browser)
		assert.equals(0, timesFetched(browser, ROOT .. "/ebooks/1.opds"))
	end)

	it("does not follow the entry about signing in", function()
		local browser = new_browser({
			[ROOT] = page({ link("Feed", ROOT .. "/feed"),
				{ title = "Authentication information", url = ROOT .. "/auth", authentication = {}, acquisitions = {} } }),
			[ROOT .. "/feed"] = page({ book("F") }),
		})
		sync(browser)
		assert.equals("F", queued(browser))
		assert.equals(0, timesFetched(browser, ROOT .. "/auth"))
	end)

	describe("with books on the device", function()
		it("leaves out the books the downloaded marks know of", function()
			on_device[BOOKS .. "A.epub"] = true
			on_device[BOOKS .. "Paper.epub"] = true
			local browser = new_browser(combinedFeed())
			sync(browser)
			assert.equals("B,C", queued(browser))
		end)

		it("leaves out a book whose file is where sync would save it", function()
			local file = assert(io.open(dir .. "/B.epub", "w"))
			file:write("book")
			file:close()
			local browser = new_browser(combinedFeed())
			sync(browser)
			assert.equals("A,C,Paper", queued(browser))
		end)

		it("queues nothing in a second sync of an unchanged catalog", function()
			for _, title in ipairs({ "A", "B", "C", "Paper" }) do
				on_device[BOOKS .. title .. ".epub"] = true
			end
			local browser = new_browser(combinedFeed())
			sync(browser)
			assert.same({}, browser.pending_syncs)
		end)

		it("does not count them towards the maximum number of books to sync", function()
			on_device[BOOKS .. "A.epub"] = true
			on_device[BOOKS .. "B.epub"] = true
			local browser = new_browser(combinedFeed(), { sync_max_dl = 2 })
			sync(browser)
			assert.equals("C,Paper", queued(browser))
		end)

		it("queues them again in a force sync", function()
			on_device[BOOKS .. "A.epub"] = true
			local browser = new_browser(combinedFeed())
			browser.sync_force = true
			sync(browser)
			assert.equals("A,B,C,Paper", queued(browser))
		end)
	end)

	it("finds nothing when the catalog has syncing linked feeds turned off", function()
		local browser = new_browser(combinedFeed())
		sync(browser, { sync_linked_feeds = false })
		assert.same({}, browser.pending_syncs)
		assert.same({ ROOT }, browser.fetched)
	end)

	it("is fine with an empty catalog", function()
		local browser = new_browser({ [ROOT] = page({}) })
		sync(browser)
		assert.same({}, browser.pending_syncs)
	end)
end)
