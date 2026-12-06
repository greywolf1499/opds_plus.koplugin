local helper = require("helper")
local ui_stub = require("support.ui")

describe("CatalogLoader", function()
	local Loader, ui, co, work, mode, applied, prepared, replies, fail_mapping, tasks, fetch, background_available

	local function start()
		return Loader.start("https://catalog.example/feed", {}, function(packet, cancelled)
			replies[#replies + 1] = { packet = packet, cancelled = cancelled }
		end)
	end

	local function finish(packet)
		local ok, err = coroutine.resume(co, true, packet)
		assert(ok, err)
	end

	before_each(function()
		helper.reset()
		ui = ui_stub.new()
		mode, applied, prepared, replies, fail_mapping, tasks = "async", {}, 0, {}, false, {}
		fetch = function() end
		local trap = {
			new = function(_self, options)
				options.dismiss_callback = function() end
				return options
			end,
			onCloseWidget = function() end,
		}
		ui.stubs["ui/widget/trapwidget"] = trap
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
		ui.stubs["core.feed_fetcher"] = {
			newRequestState = function() return { errors = {}, missing = {} } end,
			applyRequestState = function(state, options)
				applied[#applied + 1] = state
				state.applied_quietly = options and options.quiet or nil
			end,
			genItemTableFromURL = function(url, _user, _pass, _debug, map, state)
				prepared = prepared + 1
				fetch(url, state)
				return map({ feed = {} }, url)
			end,
		}
		ui.stubs["services.background_task"] = {
			start = function(run, on_done, timeout)
				local task = { run = run, on_done = on_done, timeout = timeout }
				function task.cancel() task.cancelled = true end
				tasks[#tasks + 1] = task
				return task
			end,
			available = function() return background_available end,
		}
		ui.stubs["ffi/sha2"] = require("support.sha256_stub")
		ui.stubs["core.navigation_handler"] = {
			genItemTableFromCatalog = function()
				if fail_mapping then error("injected mapping failure") end
				return { { title = "Book" }, hrefs = { next = "/page2" } }, { Genre = {} }, "/search"
			end,
		}
		Loader = helper.load("services.catalog_loader", ui.stubs)
	end)

	after_each(helper.reset)

	it("delivers plain catalog metadata and parent-side state only after completion", function()
		start()
		assert.same({}, replies)
		assert.same({}, applied)
		local packet = work()
		finish(packet)
		assert.same({ packet.state }, applied)
		assert.equals("Book", replies[1].packet.items[1].title)
		assert.equals("/page2", replies[1].packet.items.hrefs.next)
		assert.equals("/search", replies[1].packet.search)
		assert.same({ Genre = {} }, replies[1].packet.facets)
	end)

	it("cancels the worker without publishing state or a failure message", function()
		local job = start()
		job.widget:onAnyKeyPressed()
		job:cancel()
		assert.same({ { cancelled = true } }, replies)
		assert.same({}, applied)
		assert.equals(1, #ui.shown)
		assert.is_false(job.running)
	end)

	it("reports missing or failed worker output instead of treating it as an empty catalog", function()
		start()
		finish(nil)
		assert.matches("Catalog loading failed", ui:last().text)
		assert.is_nil(replies[1].packet)
		assert.same({}, applied)
		start()
		fail_mapping = true
		finish(work())
		assert.matches("Catalog loading failed", ui:last().text)
		assert.is_nil(replies[2].packet)
		assert.is_true(require("logger").logged("warn", "injected mapping failure"))
	end)

	it("asks before a blocking fallback and never starts it after cancellation", function()
		mode = "unavailable"
		local cancelled = start()
		local stale_prompt = ui:last()
		assert.equals(0, prepared)
		cancelled:cancel()
		stale_prompt.ok_callback()
		assert.equals(0, prepared)
		start()
		ui:last().ok_callback()
		assert.equals(1, prepared)
		assert.equals("Book", replies[1].packet.items[1].title)
	end)

	describe("saved copies", function()
		local URL = "https://catalog.example/feed"
		local DISK = { catalog = "https://catalog.example/opds", max_bytes = 1024 }

		local function load(context)
			return Loader.start(URL, context, function(packet, cancelled)
				replies[#replies + 1] = { packet = packet, cancelled = cancelled }
			end)
		end

		it("hands the reader the catalog's copy settings", function()
			local packet = Loader.prepare(URL, { feed_cache = DISK })

			assert.same(DISK, packet.state.disk)
			assert.is_nil(packet.state.cache_only)
			assert.is_nil(packet.copy)
			assert.is_nil(packet.missing_copy)
		end)

		it("reads a saved copy here, without a subprocess or a loading message", function()
			fetch = function(_url, state)
				state.served_copy, state.saved_at = true, 1234
			end

			load({ feed_cache = DISK, cache_only = true })
			assert.same({}, ui.shown)
			assert.equals(0, prepared)
			ui:run_scheduled()

			assert.equals(1, prepared)
			assert.is_true(replies[1].packet.state.cache_only)
			assert.same({ saved_at = 1234 }, replies[1].packet.copy)
			assert.equals("Book", replies[1].packet.items[1].title)
			assert.same({ replies[1].packet.state }, applied)
		end)

		it("tells the browser when the copy served stands in for a server that did not answer", function()
			fetch = function(_url, state)
				state.served_copy, state.stale, state.saved_at = true, true, 99
			end

			local packet = Loader.prepare(URL, { feed_cache = DISK })

			assert.same({ stale = true, saved_at = 99 }, packet.copy)
		end)

		it("reports a page that has no copy", function()
			fetch = function(url, state) state.missing[url] = true end

			load({ feed_cache = DISK, cache_only = true })
			ui:run_scheduled()

			assert.is_true(replies[1].packet.missing_copy)
		end)

		it("saves nothing from a page that could not be read", function()
			fetch = function(url, state)
				state.disk_writes = { [url] = { xml = "<feed/>" } }
				state.disk_touches = { [url] = { xml = "<feed/>" } }
			end
			fail_mapping = true

			local packet = Loader.prepare(URL, { feed_cache = DISK })

			assert.truthy(packet.error)
			assert.same({}, packet.state.disk_writes)
			assert.same({}, packet.state.disk_touches)
		end)

		it("can be cancelled before the copy is read", function()
			local job = load({ feed_cache = DISK, cache_only = true })

			job:cancel()
			job:cancel()
			ui:run_scheduled()

			assert.equals(0, prepared)
			assert.same({ { cancelled = true } }, replies)
		end)

		describe("checking a copy with the server", function()
			local results

			local function revalidate(context)
				results = {}
				return Loader.revalidate(URL, context or { feed_cache = DISK, cache_only = true }, function(result)
					results[#results + 1] = { result = result }
				end)
			end

			it("asks the server in the background and hands back what the page shows now", function()
				local seen
				fetch = function(_url, state) seen = state end
				local task = revalidate()

				assert.equals(require("models.constants").FEED_CACHE.REVALIDATE_TIMEOUT, task.timeout)
				local result = task.run()
				assert.is_nil(seen.cache_only)
				assert.same(DISK, seen.disk)
				assert.equals(require("utils.catalog_utils").itemsSignature(
					{ { title = "Book" }, hrefs = { next = "/page2" } }), result.signature)
				assert.is_true(result.ok)

				task.on_done(result)
				assert.equals(1, #applied)
				assert.is_true(applied[1].applied_quietly)
				assert.same({ { result = { ok = true, signature = result.signature } } }, results)
			end)

			local failures = {
				{ "did not answer", function(_url, state) state.stale = true end },
				{ "answered with an error", function(_url, state) state.errors[1] = { text = "Catalog not found." } end },
			}
			for _, case in ipairs(failures) do
				it("hands back no signature when the server " .. case[1] .. ", and drops its messages", function()
					fetch = case[2]
					local task = revalidate()

					local result = task.run()
					task.on_done(result)

					assert.is_false(result.ok)
					assert.is_nil(result.signature)
					assert.same({}, result.state.errors)
					assert.same({ { result = { ok = false } } }, results)
				end)
			end

			it("is possible only where a background process can be started", function()
				background_available = true
				assert.is_true(Loader.canRevalidate())
				background_available = false
				assert.is_false(Loader.canRevalidate())
			end)

			it("hands back nil when the check failed", function()
				local task = revalidate()

				task.on_done(nil)

				assert.same({ {} }, results)
				assert.same({}, applied)
			end)
		end)
	end)
end)
