local helper = require("helper")
local ui_stub = require("support.ui")

-- Sync of a catalog whose own page lists no books, only links to other feeds (a combined feed, or a start page
-- with categories). Feeds are tables; DownloadManager is a fake that knows which books are on the device.
describe("SyncManager with linked feeds", function()
	local SyncManager, Constants, logger, dir, on_device

	local ROOT = "https://library.example.org/opds"
	local BOOKS = "https://library.example.org/dl/"

	local function book(title, href)
		return { title = title, acquisitions = { { href = href or BOOKS .. title .. ".epub", type = "application/epub+zip" } } }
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
	-- stands in for loading it. A feed that is not there loads as the fetcher gives a page it couldn't load.
	local function new_browser(feeds, settings)
		local browser = {
			settings = settings or {},
			pending_syncs = {},
			fetched = {},
			paths_asked = 0,
			updated = {},
		}
		browser.settings.sync_dir = dir
		function browser:genItemTableFromURL(url)
			self.fetched[#self.fetched + 1] = url
			local feed = feeds[url]
			if type(feed) == "function" then
				return feed()
			end
			return feed or {}
		end
		function browser:getFileName(item)
			return item.title
		end
		function browser:getLocalDownloadPath(filename, filetype)
			self.paths_asked = self.paths_asked + 1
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
			titles[#titles + 1] = pending.file:match("([^/]+)%.%w+$")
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

	-- Whether a debug line was logged with all these values
	local function loggedWith(...)
		local wanted = { ... }
		for _, call in ipairs(logger.calls) do
			if call.level == "dbg" then
				local all = true
				for _, value in ipairs(wanted) do
					local seen = false
					for index = 1, call.n do
						seen = seen or call[index] == value
					end
					all = all and seen
				end
				if all then
					return true
				end
			end
		end
		return false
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

	it("opens every feed page once, the catalog's page included", function()
		local browser = new_browser(combinedFeed())
		sync(browser)
		assert.equals(7, #browser.fetched)
		for url in pairs(combinedFeed()) do
			assert.equals(1, timesFetched(browser, url))
		end
	end)

	it("logs how many new books each feed page had, and how many were queued", function()
		on_device[BOOKS .. "Paper.epub"] = true
		sync(new_browser(combinedFeed()))
		assert.is_true(loggedWith(2, ROOT .. "/cw/new"))
		assert.is_true(loggedWith(1, ROOT .. "/cw/new?page=2"))
		assert.is_true(loggedWith(0, ROOT .. "/cw/authors/ann"))
		-- queued, books found, already on the device
		assert.is_true(loggedWith("Library", 3, 4, 1))
	end)

	it("leaves the newest-book marker of the catalog alone", function()
		local browser = new_browser(combinedFeed())
		local server = sync(browser, { last_download = "something" })
		assert.same({}, browser.updated)
		assert.equals("something", server.last_download)
	end)

	it("does not open a feed more than 3 links below the catalog's page", function()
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

	it("opens no more than 40 feed pages, the catalog's page included, and logs where it stopped", function()
		assert.equals(40, Constants.SYNC.LINKED_FEEDS_MAX_PAGES)
		local feeds = { [ROOT] = page({}) }
		for index = 1, 60 do
			feeds[ROOT][index] = link("Feed " .. index, ROOT .. "/" .. index)
			feeds[ROOT .. "/" .. index] = page({ book("Book" .. index) })
		end
		local browser = new_browser(feeds)
		sync(browser)
		assert.equals(40, #browser.fetched)
		assert.equals(39, #browser.pending_syncs)
		assert.is_true(logger.logged("info", "sync stopped after"))
	end)

	it("reads a feed to its last page before it opens the next feed", function()
		local browser = new_browser({
			[ROOT] = page({ link("New", ROOT .. "/new"), link("Hot", ROOT .. "/hot") }),
			[ROOT .. "/new"] = page({ book("N1") }, ROOT .. "/new?page=2"),
			[ROOT .. "/new?page=2"] = page({ book("N2") }, ROOT .. "/new?page=3"),
			[ROOT .. "/new?page=3"] = page({ book("N3") }),
			[ROOT .. "/hot"] = page({ book("H1") }),
		})
		sync(browser)
		assert.same({ ROOT, ROOT .. "/new", ROOT .. "/new?page=2", ROOT .. "/new?page=3", ROOT .. "/hot" },
			browser.fetched)
	end)

	it("counts the maximum number of books to sync across all feeds", function()
		local browser = new_browser(combinedFeed(), { sync_max_dl = 2 })
		sync(browser)
		assert.equals(2, #browser.pending_syncs)
	end)

	it("opens nothing when the maximum number of books to sync is 0", function()
		local browser = new_browser(combinedFeed(), { sync_max_dl = 0 })
		sync(browser)
		assert.same({}, browser.fetched)
	end)

	it("queues only the file types to sync", function()
		local browser = new_browser({
			[ROOT] = page({ link("Feed", ROOT .. "/feed") }),
			[ROOT .. "/feed"] = page({ book("Comic", BOOKS .. "comic.cbz"), book("Novel", BOOKS .. "novel.epub") }),
		}, { filetypes = "epub" })
		sync(browser)
		assert.equals("Novel", queued(browser))
	end)

	it("opens a feed only once when links go round in a loop", function()
		local browser = new_browser({
			[ROOT] = page({ link("B", ROOT .. "/b"), link("Itself", ROOT) }),
			[ROOT .. "/b"] = page({ link("Back", ROOT), link("Next of itself", ROOT .. "/b"), book("L") }, ROOT .. "/b"),
		})
		sync(browser)
		assert.equals("L", queued(browser))
		assert.same({ ROOT, ROOT .. "/b" }, browser.fetched)
	end)

	it("carries on when a feed can't be loaded", function()
		local browser = new_browser({
			[ROOT] = page({ link("Broken", ROOT .. "/broken"), link("Missing", ROOT .. "/missing"),
				link("Good", ROOT .. "/good") }),
			[ROOT .. "/broken"] = function() error("bad feed") end,
			-- "/missing" loads as {}, as the fetcher gives a page it couldn't load (after showing why)
			[ROOT .. "/good"] = page({ book("G") }),
		})
		sync(browser)
		assert.equals("G", queued(browser))
		assert.is_true(logger.logged("warn", ROOT .. "/broken"))
	end)

	it("reads the catalog's page only once when it can't be loaded", function()
		local browser = new_browser({})
		sync(browser)
		assert.same({ ROOT }, browser.fetched)
		assert.same({}, browser.pending_syncs)
	end)

	it("syncs a catalog that lists books on its own page as before, reading its page once", function()
		local browser = new_browser({
			[ROOT] = page({ book("X"), book("Y"), link("More", ROOT .. "/more") }),
			[ROOT .. "/more"] = page({ book("Z") }),
		})
		local server = sync(browser)
		assert.equals("X,Y", queued(browser))
		assert.equals(BOOKS .. "X.epub", server.last_download)
		assert.same({ ROOT }, browser.fetched)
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

	it("opens neither Project Gutenberg's book pages nor the next pages of their listing below the catalog's page", function()
		local browser = new_browser({
			[ROOT] = page({ link("Gutenberg", ROOT .. "/gutenberg") }),
			[ROOT .. "/gutenberg"] = page({ link("Book page", ROOT .. "/ebooks/1.opds") }, ROOT .. "/gutenberg?page=2"),
		})
		sync(browser)
		assert.same({ ROOT, ROOT .. "/gutenberg" }, browser.fetched)
	end)

	it("does not follow the entry about signing in, which has no download links at all", function()
		local browser = new_browser({
			[ROOT] = page({ link("Feed", ROOT .. "/feed"),
				{ text = "Authentication information", url = ROOT .. "/auth", authentication = {} } }),
			[ROOT .. "/feed"] = page({ book("F") }),
		})
		sync(browser)
		assert.equals("F", queued(browser))
		assert.equals(0, timesFetched(browser, ROOT .. "/auth"))
	end)

	describe("with books on the device or waiting", function()
		it("leaves out the books the downloaded marks know of, without working out where they'd go", function()
			on_device[BOOKS .. "A.epub"] = true
			on_device[BOOKS .. "Paper.epub"] = true
			local browser = new_browser(combinedFeed())
			sync(browser)
			assert.equals("B,C", queued(browser))
			assert.equals(2, browser.paths_asked)
		end)

		it("leaves out a book whose file is where sync would save it", function()
			local file = assert(io.open(dir .. "/B.epub", "w"))
			file:write("book")
			file:close()
			local browser = new_browser(combinedFeed())
			sync(browser)
			assert.equals("A,C,Paper", queued(browser))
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

		it("does not queue a book again that is still waiting from an earlier sync", function()
			local browser = new_browser(combinedFeed())
			sync(browser)
			sync(browser)
			sync(browser)
			assert.equals("A,B,C,Paper", queued(browser))
		end)

		it("queues a book that two feeds offer from different addresses once, as they'd go to the same file", function()
			local browser = new_browser({
				[ROOT] = page({ link("One", ROOT .. "/one"), link("Two", ROOT .. "/two") }),
				[ROOT .. "/one"] = page({ book("Same", "https://one.example.org/same.epub") }),
				[ROOT .. "/two"] = page({ book("Same", "https://two.example.org/same.epub") }),
			})
			sync(browser)
			assert.equals("Same", queued(browser))
		end)

		it("costs one request per feed page, and queues nothing, in a second sync of an unchanged catalog", function()
			local first = new_browser(combinedFeed())
			sync(first)
			for _, pending in ipairs(first.pending_syncs) do
				on_device[pending.url] = true
			end
			local second = new_browser(combinedFeed())
			sync(second)
			assert.same({}, second.pending_syncs)
			assert.equals(7, #second.fetched)
		end)
	end)

	it("syncs only the catalog's own page when the catalog has syncing linked feeds turned off", function()
		local browser = new_browser(combinedFeed())
		sync(browser, { sync_linked_feeds = false })
		assert.same({}, browser.pending_syncs)
		assert.same({ ROOT }, browser.fetched)
	end)

	it("is fine with an empty catalog", function()
		local browser = new_browser({ [ROOT] = page({}) })
		sync(browser)
		assert.same({}, browser.pending_syncs)
		assert.same({ ROOT }, browser.fetched)
	end)
end)
