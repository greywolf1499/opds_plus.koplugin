local helper = require("helper")
local ui_stub = require("support.ui")

describe("FederatedSearch", function()
	local DAY = 24 * 3600
	local NOW = 1000 * DAY
	local FederatedSearch, ui, prepared, answers, applied

	-- A fake CatalogLoader.prepare: answers[url] is the packet (or a function of the context giving it)
	local function prepare(url, context)
		prepared[#prepared + 1] = { url = url, context = context }
		local answer = answers[url]
		if type(answer) == "function" then answer = answer(context) end
		local packet = {}
		for name, value in pairs(answer or { items = {} }) do packet[name] = value end
		packet.state = packet.state or { errors = {}, url = url }
		return packet
	end

	local function books(n, hrefs)
		local list = { hrefs = hrefs or {} }
		for i = 1, n do
			list[i] = { text = "Book " .. i, acquisitions = { { href = "/dl/" .. i, type = "application/epub+zip" } } }
		end
		return list
	end

	local function target(fields)
		local server = { title = "Library", url = "https://library.example/opds" }
		for name, value in pairs(fields or {}) do server[name] = value end
		local found = FederatedSearch.targets({ server }, NOW)[1]
		found.context = { username = "ann", basic_auth_origin = "https://library.example:443",
			feed_cache = { catalog = server.url, max_bytes = 1 }, cache_only = true }
		return found
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		prepared, answers, applied = {}, {}, {}
		ui.stubs["services.catalog_loader"] = { prepare = prepare }
		ui.stubs["core.feed_fetcher"] = {
			applyRequestState = function(state, options)
				applied[#applied + 1] = { state = state, quiet = options and options.quiet }
			end,
		}
		FederatedSearch = helper.load("services.federated_search", ui.stubs)
	end)

	after_each(helper.reset)

	describe("which catalogs are searched", function()
		it("takes every catalog with an address, but not those left out in the settings", function()
			local servers = {
				{ title = "A", url = "https://a.example/opds" },
				{ title = "Left out", url = "https://b.example/opds", federated_search = false },
				{ title = "No address" },
				{ title = "C", url = "https://c.example/search?q=%s", federated_search = true },
			}
			local list = FederatedSearch.targets(servers, NOW)

			assert.equals(2, #list)
			assert.equals("A", list[1].title)
			assert.equals(1, list[1].server_idx)
			assert.equals(servers[1], list[1].server)
			assert.equals("C", list[2].title)
			assert.equals(4, list[2].server_idx)
		end)

		it("searches a catalog whose address has %s with that address", function()
			local found = target({ url = "https://c.example/search?q=%s" })

			assert.equals("https://c.example/search?q=%s", found.template)
			assert.is_true(found.known)
			assert.is_true(found.own_template)
		end)

		it("reuses the search found in the last week, and looks again after that", function()
			assert.equals("https://library.example/search?q=%s",
				target({ search_template = "https://library.example/search?q=%s", search_checked = NOW - 6 * DAY }).template)
			local none = target({ search_template = false, search_checked = NOW - DAY })
			assert.is_nil(none.template)
			assert.is_true(none.known)

			assert.is_false(target({ search_template = "https://library.example/search?q=%s",
				search_checked = NOW - 8 * DAY }).known)
			-- A clock that was set back does not keep an old answer forever
			assert.is_false(target({ search_template = false, search_checked = NOW + DAY }).known)
			assert.is_false(target({ search_template = "x?q=%s" }).known)
		end)
	end)

	describe("searching one catalog", function()
		local ROOT = "https://library.example/opds"
		local TEMPLATE = "https://library.example/search?q=%s"
		local SEARCH = "https://library.example/search?q=dumas%20p%C3%A8re"

		it("finds the search of the catalog first, then searches with its credentials but saves nothing", function()
			answers[ROOT] = { items = books(3), search = TEMPLATE }
			answers[SEARCH] = { items = books(12) }

			local result = FederatedSearch.searchOne(target(), "dumas père")

			assert.equals(2, #prepared)
			assert.equals(ROOT, prepared[1].url)
			-- The start page is read as when browsing: it may be served from and saved as an offline copy
			assert.same({ catalog = ROOT, max_bytes = 1 }, prepared[1].context.feed_cache)
			assert.equals(SEARCH, prepared[2].url)
			assert.equals("ann", prepared[2].context.username)
			assert.equals("https://library.example:443", prepared[2].context.basic_auth_origin)
			assert.is_nil(prepared[2].context.feed_cache)
			assert.is_nil(prepared[2].context.cache_only)
			assert.equals("results", result.status)
			assert.equals(12, result.count)
			assert.equals(12, #result.items)
			assert.is_false(result.more)
			assert.equals(SEARCH, result.url)
			assert.equals(TEMPLATE, result.discovered)
			assert.equals(2, #result.states)
		end)

		it("searches at once with a search it already knows", function()
			answers[SEARCH] = { items = books(1) }

			local result = FederatedSearch.searchOne(target({ search_template = TEMPLATE, search_checked = NOW }),
				"dumas père")

			assert.equals(1, #prepared)
			assert.equals(SEARCH, prepared[1].url)
			assert.equals("results", result.status)
			assert.is_nil(result.discovered)
		end)

		it("tells a catalog without search, and remembers that it has none", function()
			answers[ROOT] = { items = books(3) }

			local result = FederatedSearch.searchOne(target(), "dumas")

			assert.equals(1, #prepared)
			assert.equals("no_search", result.status)
			assert.is_false(result.discovered)
		end)

		it("tells a search that found nothing", function()
			answers[SEARCH] = { items = books(0) }

			local result = FederatedSearch.searchOne(target({ search_template = TEMPLATE, search_checked = NOW }),
				"dumas père")

			assert.equals("empty", result.status)
			assert.equals(0, result.count)
		end)

		it("keeps the first 50 results, and says there are more", function()
			answers[SEARCH] = { items = books(60, { next = "https://library.example/search?page=2" }) }

			local result = FederatedSearch.searchOne(target({ search_template = TEMPLATE, search_checked = NOW }),
				"dumas père")

			assert.equals(50, #result.items)
			assert.equals(60, result.count)
			assert.is_true(result.trimmed)
			assert.is_true(result.more)
		end)

		it("keeps the link to the next page of results it did not trim", function()
			answers[SEARCH] = { items = books(20, { next = "https://library.example/search?page=2" }) }

			local result = FederatedSearch.searchOne(target({ search_template = TEMPLATE, search_checked = NOW }),
				"dumas père")

			assert.equals(20, #result.items)
			assert.is_false(result.trimmed)
			assert.is_true(result.more)
			assert.equals("https://library.example/search?page=2", result.items.hrefs.next)
		end)

		it("tells a catalog whose start page could not be read, and keeps no answer about its search", function()
			answers[ROOT] = { items = {}, state = { errors = {
				{ text = "Catalog not found.", http_status = 404 },
				{ text = "Cannot get catalog info from " .. ROOT },
			} } }

			local result = FederatedSearch.searchOne(target(), "dumas")

			assert.equals("error", result.status)
			assert.equals("Catalog not found.", result.message)
			assert.is_nil(result.discovered)
			answers[ROOT] = { error = "boom" }
			assert.equals("error", FederatedSearch.searchOne(target(), "dumas").status)
		end)

		it("tells a catalog that refused the credentials apart from one that failed", function()
			answers[SEARCH] = { items = {}, state = { errors = {
				{ text = "Failed to authenticate. Please check your username and password.", http_status = 403 },
			} } }
			local known = { search_template = TEMPLATE, search_checked = NOW }

			local result = FederatedSearch.searchOne(target(known), "dumas père")
			assert.equals("auth", result.status)
			assert.equals("Failed to authenticate. Please check your username and password.", result.message)

			answers[SEARCH] = { items = {}, state = { errors = { { text = "Sign in with Example", authentication = true } } } }
			assert.equals("auth", FederatedSearch.searchOne(target(known), "dumas père").status)
			answers[SEARCH] = { items = {}, state = { errors = { { text = "Server response status: 500.", http_status = 500 } } } }
			assert.equals("error", FederatedSearch.searchOne(target(known), "dumas père").status)
		end)

		it("forgets a remembered search that failed, so the next search looks for it again", function()
			answers[SEARCH] = { error = "boom" }

			local remembered = FederatedSearch.searchOne(target({ search_template = TEMPLATE, search_checked = NOW }),
				"dumas père")
			assert.equals("error", remembered.status)
			assert.is_true(remembered.forget)

			answers["https://library.example/opds?q=dumas"] = { error = "boom" }
			local own = FederatedSearch.searchOne(target({ url = "https://library.example/opds?q=%s" }), "dumas")
			assert.equals("error", own.status)
			assert.is_nil(own.forget)
		end)
	end)

	describe("the results", function()
		it("lists the catalogs that found books first, then the others, each in catalog order", function()
			local results = {
				{ status = "error", title = "A" },
				{ status = "results", title = "B" },
				{ status = "no_search", title = "C" },
				{ status = "empty", title = "D" },
				{ status = "auth", title = "E" },
				{ status = "results", title = "F" },
			}
			FederatedSearch.sort(results)

			local order = {}
			for i, result in ipairs(results) do order[i] = result.title end
			assert.same({ "B", "F", "D", "C", "A", "E" }, order)
		end)

		it("remembers what it learned about the search of each catalog", function()
			local found = { title = "Found", url = "https://a.example/opds" }
			local none = { title = "None", url = "https://b.example/opds" }
			local gone = { title = "Gone", url = "https://c.example/opds", search_template = "x?q=%s", search_checked = 1 }
			local same = { title = "Same", url = "https://d.example/opds" }

			local changed = FederatedSearch.remember({
				{ server = found, discovered = "https://a.example/search?q=%s" },
				{ server = none, discovered = false },
				{ server = gone, forget = true },
				{ server = same },
			}, NOW)

			assert.is_true(changed)
			assert.equals("https://a.example/search?q=%s", found.search_template)
			assert.equals(NOW, found.search_checked)
			assert.is_false(none.search_template)
			assert.equals(NOW, none.search_checked)
			assert.is_nil(gone.search_template)
			assert.is_nil(gone.search_checked)
			assert.is_nil(same.search_checked)
			assert.is_false(FederatedSearch.remember({ { server = same } }, NOW))
		end)
	end)

	describe("searching all catalogs", function()
		local co, work, mode, done, widgets

		local function finish(packet)
			local ok, err = coroutine.resume(co, true, packet)
			assert(ok, err)
		end

		local function start(list)
			return FederatedSearch.start(list, "dumas", function(results, cancelled)
				done = { results = results, cancelled = cancelled }
			end)
		end

		local function catalogs()
			local servers = {
				{ title = "Empty", url = "https://a.example/search?q=%s" },
				{ title = "Full", url = "https://b.example/search?q=%s" },
			}
			local list = FederatedSearch.targets(servers, NOW)
			for _, found in ipairs(list) do found.context = {} end
			answers["https://a.example/search?q=dumas"] = { items = {} }
			answers["https://b.example/search?q=dumas"] = { items = books(2) }
			return list, servers
		end

		before_each(function()
			mode, done, widgets = "async", nil, {}
			ui.stubs["ui/widget/trapwidget"] = {
				new = function(_self, options)
					options.dismiss_callback = function() end
					widgets[#widgets + 1] = options
					return options
				end,
				onCloseWidget = function() end,
			}
			ui.stubs["ui/trapper"] = {
				wrap = function(_self, run)
					co = coroutine.create(run)
					local ok, err = coroutine.resume(co)
					assert(ok, err)
				end,
				dismissableRunInSubprocess = function(_self, run, widget)
					if mode == "unavailable" then return false end
					work = run
					widget.dismiss_callback = function()
						local ok, err = coroutine.resume(co, false)
						assert(ok, err)
					end
					return coroutine.yield()
				end,
			}
			helper.reset()
			for name, stub in pairs(ui.stubs) do helper.stub(name, stub) end
			FederatedSearch = require("services.federated_search")
		end)

		it("searches the catalogs in turn, then gives the results with their catalogs", function()
			local list, servers = catalogs()
			start(list)

			assert.equals("Searching 1/2: Empty… (tap or press a key to cancel)", widgets[1].text)
			finish(work())
			assert.equals("Searching 2/2: Full… (tap or press a key to cancel)", widgets[2].text)
			assert.is_nil(done)
			finish(work())

			assert.is_false(done.cancelled)
			assert.equals("Full", done.results[1].title)
			assert.equals(servers[2], done.results[1].server)
			assert.equals(2, done.results[1].server_idx)
			assert.equals("empty", done.results[2].status)
			assert.equals(servers[1], done.results[2].server)
			-- What the searches learned is kept, without a message for each failure
			assert.equals(2, #applied)
			assert.is_true(applied[1].quiet)
			assert.is_nil(done.results[1].states)
		end)

		it("stops when cancelled, giving what was found so far but saying it was cancelled", function()
			local list = catalogs()
			local job = start(list)
			finish(work())
			widgets[2].onTapDismiss()

			assert.is_true(done.cancelled)
			assert.equals(1, #done.results)
			assert.equals("Empty", done.results[1].title)
			assert.equals(1, #applied)
			assert.is_true(job:cancel())
		end)

		it("asks once before searching in the foreground when no background process can be started", function()
			mode = "unavailable"
			local list = catalogs()
			start(list)

			local ask = ui:last()
			assert.equals("ConfirmBox", ask.kind)
			assert.equals(0, #prepared)
			ask.ok_callback()

			assert.equals(2, #prepared)
			assert.is_false(done.cancelled)
			assert.equals(2, #done.results)
			assert.equals("Full", done.results[1].title)
		end)

		it("searches nothing more when the foreground search is declined", function()
			mode = "unavailable"
			start(catalogs())
			ui:last().cancel_callback()

			assert.equals(0, #prepared)
			assert.is_true(done.cancelled)
			assert.same({}, done.results)
		end)

		it("ends a pending question when the search is cancelled", function()
			mode = "unavailable"
			local job = start(catalogs())
			local ask = ui:last()
			job:cancel()

			assert.is_true(done.cancelled)
			assert.equals(ask, ui.closed[#ui.closed])
			assert.equals("dead", coroutine.status(co))
		end)
	end)
end)
