local helper = require("helper")
local fake_http = require("support.fake_http")
local socketutil_stub = require("support.socketutil")
local ui_stub = require("support.ui")
local json_shims = require("support.json_shims")

describe("Kavita page streaming", function()
	local OPDSPSE, HttpClient
	local http, ui, viewer

	local SERVER = "https://kavita.example.org"
	local OTHER = "https://cdn.example.net"
	local API_KEY = "KEY-123"
	local STREAM = SERVER .. "/api/opds/" .. API_KEY .. "/image?chapterId=42&pageNumber={pageNumber}&maxWidth={maxWidth}"
	local AUTH = SERVER .. "/api/Plugin/authenticate?apiKey=" .. API_KEY .. "&pluginName=KOReader-OPDS"
	local PROGRESS = SERVER .. "/api/Reader/get-progress?chapterId=42"
	local SIGN_IN = '{"username":"reader","token":"TOKEN-1","refreshToken":"REFRESH-1","apiKey":"KEY-123"}'

	-- The read-only reader endpoint, not the progress-writing OPDS image endpoint.
	local function page_url(number)
		return SERVER .. "/api/Reader/image?chapterId=42&page=" .. number .. "&apiKey=" .. API_KEY .. "&extractPdf=true"
	end

	local function progress_of(number)
		return '{"volumeId":1,"chapterId":42,"pageNum":' .. number .. ',"seriesId":2,"libraryId":1}'
	end

	-- Kavita knows the reader and has them on page `number`
	local function kavita_knows(number)
		http:on(AUTH, { code = 200, body = SIGN_IN })
		http:on(PROGRESS, { code = 200, body = progress_of(number) })
	end

	before_each(function()
		helper.reset()
		http = fake_http.new()
		ui = ui_stub.new()
		viewer = nil

		-- Pages come back as a table saying what they were made of, so a spec can tell them apart
		local render_image = {}
		function render_image:renderImageData(data, size)
			if data == "INVALID" then return nil end
			return { page = data, size = size }
		end
		function render_image:renderImageFile(path)
			return { placeholder = path }
		end

		local image_viewer = {}
		function image_viewer:new(options)
			viewer = setmetatable(options, { __index = self })
			viewer._images_list = options.image
			viewer.image = viewer._images_list[1]
			viewer._images_list_cur = 1
			return viewer
		end
		function image_viewer:switchToImageNum(number)
			if self.image and self.image.free then self.image:free() end
			self.image = self._images_list[number]
			self._images_list_cur = number
		end
		function image_viewer:update() end
		function image_viewer:paintTo() end
		function image_viewer:onCloseWidget()
			if self.image and self.image.free then self.image:free() end
		end
		local close = ui.UIManager.close
		-- Invoke close hooks for image-ownership assertions, unlike the recording-only shared fake.
		---@diagnostic disable-next-line: duplicate-set-field
		ui.UIManager.close = function(manager, widget)
			close(manager, widget)
			if widget.onCloseWidget then widget:onCloseWidget() end
		end

		local stubs = {
			rapidjson = json_shims.rapidjson(),
			["socket.http"] = http,
			socketutil = socketutil_stub.new(),
			device = {
				screen = {
					getWidth = function()
						return 600
					end,
				},
			},
			["ui/renderimage"] = render_image,
			["ui/widget/imageviewer"] = image_viewer,
			["ffi/sha2"] = { sha256 = function(value) return "hash:" .. value end },
		}
		for name, stand_in in pairs(ui.stubs) do
			stubs[name] = stand_in
		end
		OPDSPSE = helper.load("services.kavita", stubs)
		HttpClient = require("services.http_client")
	end)

	after_each(helper.reset)

	describe("opt-in server progress", function()
		local browser, item, acquisition, remote_page, writes
		before_each(function()
			remote_page, writes = 2, {}
			browser = {
				settings = {}, root_catalog_url = SERVER .. "/api/opds/" .. API_KEY .. "/",
				root_catalog_stream_sync = true, _manager = { saveSetting = function() end },
			}
			item, acquisition = { id = "book" }, { href = STREAM, count = 20 }
			http:on(AUTH, { body = SIGN_IN })
			http:on(SERVER .. "/api/Reader/chapter-info?chapterId=42&extractPdf=true", {
				body = '{"pages":20,"volumeId":1,"seriesId":2,"libraryId":1}',
			})
			http:on(PROGRESS, function() return { body = progress_of(remote_page) } end)
			http:on(SERVER .. "/api/Reader/progress", function(request)
				assert.equals("POST", request.method)
				remote_page = require("utils.json_decode").decode(request.body).pageNum
				writes[#writes + 1] = remote_page
				return { body = "true" }
			end)
			for page = 0, 19 do
				http:on(page_url(page), { body = "PAGE" })
			end
		end)

		it("pulls before reading and writes only painted rewinds and completion, not speculative pages", function()
			OPDSPSE:openBook(browser, item, acquisition)
			assert.equals(3, viewer._images_list_cur)
			viewer:paintTo()
			ui:run_scheduled()
			assert.same({}, writes)
			-- Pages 4 and 5 were read ahead, and reading them wrote nothing
			local read_ahead = {}
			for _, request in ipairs(http.requests) do read_ahead[request.url] = true end
			assert.is_true(read_ahead[page_url(3)] and read_ahead[page_url(4)])
			viewer:switchToImageNum(5)
			ui:run_scheduled()
			assert.same({}, writes)
			viewer:paintTo()
			ui:run_scheduled()
			assert.same({ 4 }, writes)
			viewer:switchToImageNum(1)
			viewer:paintTo()
			ui:run_scheduled()
			viewer:switchToImageNum(20)
			viewer:paintTo()
			ui:run_scheduled()
			assert.same({ 4, 0, 20 }, writes)
			viewer:onCloseWidget()
			assert.same({}, http.unmatched)
		end)

		it("retains unsent close progress and reconciles before sending it on reopening", function()
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			viewer:switchToImageNum(5)
			viewer:paintTo()
			viewer:onCloseWidget()
			ui:run_scheduled()
			assert.same({}, writes)
			OPDSPSE:openBook(browser, item, acquisition)
			assert.equals(5, viewer._images_list_cur)
			viewer:paintTo()
			ui:run_scheduled()
			assert.same({ 4 }, writes)
		end)

		it("requires a fresh conflict choice after custom authentication changes", function()
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			viewer:switchToImageNum(5)
			viewer:paintTo()
			viewer:onCloseWidget()
			HttpClient.setCatalogs({ {
				url = browser.root_catalog_url, headers = { { name = "Authorization", value = "Bearer other" } },
			} })
			OPDSPSE:openBook(browser, item, acquisition)
			assert.equals("ButtonDialog", ui:last().kind)
			assert.same({}, writes)
			ui:press(ui:last(), "Use server page 3")
			viewer:paintTo()
			ui:run_scheduled()
			assert.same({}, writes)
		end)

		it("invalidates an unfinished sync lookup when a local-only stream replaces it", function()
			local jobs = {}
			---@diagnostic disable-next-line: duplicate-set-field
			require("services.stream_loader").start = function(work, callback)
				local job = { work = work, callback = callback }
				function job:cancel() self.cancelled = true end
				jobs[#jobs + 1] = job
				return job
			end
			OPDSPSE:openBook(browser, item, acquisition)
			local previous = OPDSPSE._sync
			OPDSPSE:openBook(browser, { id = "other" }, {
				href = OTHER .. "/pages/{pageNumber}", count = 20, last_read = 3,
			})
			local replacement = OPDSPSE._viewer
			assert.is_true(jobs[1].cancelled)
			assert.is_true(previous.stopped)
			jobs[1].callback(jobs[1].work())
			assert.equals(replacement, OPDSPSE._viewer)
			assert.equals(2, #jobs)
		end)
	end)

	describe("getLastPage", function()
		it("rejects decoded API keys that cannot safely become authentication headers", function()
			for _, key in ipairs({ "secret%0D%0AX-Test%3A%20value", "secret%00", "%20%20" }) do
				http.requests = {}
				assert.equals(0, OPDSPSE:getLastPage(SERVER .. "/api/opds/" .. key .. "/image?chapterId=42"))
				assert.same({}, http.requests)
			end
			assert.is_true(require("logger").logged("warn", "Invalid Kavita API key"))
		end)

		it("withholds foreign catalog Basic credentials but retains the provider's own API key and token", function()
			kavita_knows(7)
			assert.equals(7, OPDSPSE:getLastPage(STREAM, "reader", "secret", OTHER .. "/opds"))
			for _, request in ipairs(http.requests) do
				assert.is_nil(request.user)
				assert.is_nil(request.password)
			end
			assert.equals(API_KEY, http.requests[1].headers.Authentication)
			assert.equals("Bearer TOKEN-1", http.requests[2].headers.Authorization)
		end)

		it("skips non-Kavita and empty URLs without sending a request", function()
			assert.equals(0, OPDSPSE:getLastPage(OTHER .. "/stream?page={pageNumber}"))
			assert.equals(0, OPDSPSE:getLastPage(OTHER .. "/stream?next=/api/opds/key/image?chapterId=42"))
			assert.equals(0, OPDSPSE:getLastPage(""))
			assert.same({}, http.requests)
		end)

		it("decodes reordered JSON fields across all response chunks", function()
			http:on(AUTH, function(request)
				request.raw.sink('{\n "refreshToken": "REFRESH-1",')
				request.raw.sink('\n "token": "TOKEN-1" }')
				return { code = 200 }
			end)
			http:on(PROGRESS, { code = 200, body = '{"seriesId":2,\n"pageNum":7}' })

			assert.equals(7, OPDSPSE:getLastPage(STREAM))
			assert.equals("Bearer TOKEN-1", http.requests[2].headers["Authorization"])
		end)

		it("does not request progress when the authentication response has no usable token", function()
			for _, body in ipairs({
				"", "{bad", '{"token":null}', '{"token":""}', '{"token":42}', '{"token":"  "}',
				'{"token":"secret\\r\\nX-Test: value"}',
			}) do
				http.routes = {}
				http.requests = {}
				http:on(AUTH, { code = 200, body = body })

				assert.equals(0, OPDSPSE:getLastPage(STREAM))
				assert.equals(1, #http.requests)
			end
			assert.is_true(require("logger").logged("warn", "authentication response"))
		end)

		it("rejects malformed, fractional and negative progress with an explicit warning", function()
			for _, body in ipairs({ "{bad", '{"pageNum":"seven"}', '{"pageNum":1.5}', '{"pageNum":-1}' }) do
				http.routes = {}
				http:on(AUTH, { code = 200, body = SIGN_IN })
				http:on(PROGRESS, { code = 200, body = body })

				assert.equals(0, OPDSPSE:getLastPage(STREAM))
			end
			assert.is_true(require("logger").logged("warn", "progress response"))
		end)

		it("signs in with the API key and asks for the progress with the token it gets", function()
			kavita_knows(7)

			local page = OPDSPSE:getLastPage(STREAM, "reader", "s3cret")

			assert.equals(7, tonumber(page))
			assert.equals(2, #http.requests)
			local sign_in, progress = http.requests[1], http.requests[2]
			assert.equals("POST", sign_in.method)
			assert.equals(AUTH, sign_in.url)
			assert.equals(API_KEY, sign_in.headers["Authentication"])
			assert.equals("reader", sign_in.user)
			assert.equals("s3cret", sign_in.password)
			assert.equals("GET", progress.method)
			assert.equals(PROGRESS, progress.url)
			assert.equals("Bearer TOKEN-1", progress.headers["Authorization"])
			assert.equals("identity", progress.headers["Accept-Encoding"])
			assert.equals("reader", progress.user)
			assert.equals("s3cret", progress.password)
		end)

		it("starts from the first page when Kavita refuses the sign-in", function()
			http:on(AUTH, { code = 401 })

			assert.equals(0, OPDSPSE:getLastPage(STREAM, "reader", "s3cret"))
			assert.equals(1, #http.requests)
		end)

		it("starts from the first page when the progress can't be read", function()
			http:on(AUTH, { code = 200, body = SIGN_IN })
			http:on(PROGRESS, { code = 404 })

			assert.equals(0, OPDSPSE:getLastPage(STREAM, "reader", "s3cret"))
		end)

		it("starts from the first page when the progress says no page", function()
			http:on(AUTH, { code = 200, body = SIGN_IN })
			http:on(PROGRESS, { code = 200, body = "{}" })

			assert.equals(0, OPDSPSE:getLastPage(STREAM, "reader", "s3cret"))
		end)

		it("sends the custom headers of the catalog with both requests", function()
			HttpClient.setCatalogs({
				{ url = SERVER .. "/opds", headers = { { name = "X-Api-Key", value = "abc" } } },
			})
			kavita_knows(7)

			OPDSPSE:getLastPage(STREAM, "reader", "s3cret")

			assert.equals("abc", http.requests[1].headers["X-Api-Key"])
			assert.equals("abc", http.requests[2].headers["X-Api-Key"])
		end)

		describe("when the progress is redirected", function()
			it("keeps the token and the credentials on the same server", function()
				http:on(AUTH, { code = 200, body = SIGN_IN })
				http:on(PROGRESS, { code = 301, headers = { Location = "/api/Reader/progress?chapterId=42" } })
				http:on(SERVER .. "/api/Reader/progress?chapterId=42", { code = 200, body = progress_of(7) })

				local page = OPDSPSE:getLastPage(STREAM, "reader", "s3cret")

				assert.equals(7, tonumber(page))
				local second = http.requests[3]
				assert.equals("Bearer TOKEN-1", second.headers["Authorization"])
				assert.equals("reader", second.user)
				assert.equals("s3cret", second.password)
			end)

			it("keeps the token, the credentials and the custom headers away from another server", function()
				HttpClient.setCatalogs({
					{ url = SERVER .. "/opds", headers = { { name = "X-Api-Key", value = "abc" } } },
				})
				http:on(AUTH, { code = 200, body = SIGN_IN })
				http:on(PROGRESS, { code = 302, headers = { Location = OTHER .. "/progress" } })
				http:on(OTHER .. "/progress", { code = 200, body = progress_of(7) })

				local page = OPDSPSE:getLastPage(STREAM, "reader", "s3cret")

				assert.equals(7, tonumber(page))
				local second = http.requests[3]
				assert.equals(OTHER .. "/progress", second.url)
				assert.is_nil(second.headers["Authorization"])
				assert.is_nil(second.headers["X-Api-Key"])
				assert.is_nil(second.user)
				assert.is_nil(second.password)
			end)

			it("follows a permanent redirect (308), which LuaSocket leaves alone", function()
				http:on(AUTH, { code = 200, body = SIGN_IN })
				http:on(PROGRESS, { code = 308, headers = { Location = SERVER .. "/api/Reader/progress?chapterId=42" } })
				http:on(SERVER .. "/api/Reader/progress?chapterId=42", { code = 200, body = progress_of(7) })

				assert.equals(7, tonumber(OPDSPSE:getLastPage(STREAM, "reader", "s3cret")))
			end)
		end)
	end)

	describe("streamPages", function()
		it("rejects unusable page counts before HTTP or viewer construction", function()
			for _, count in ipairs({ 0, -1, 1.5, math.huge, "many" }) do
				OPDSPSE:streamPages(STREAM, count, false)
				assert.matches("page count", ui:last().text)
			end
			assert.is_nil(viewer)
			assert.same({}, http.requests)
		end)

		it("uses an explicit PSE position without looking up Kavita progress", function()
			OPDSPSE:streamPages(STREAM, 30, false, nil, nil, 12)
			for _, request in ipairs(http.requests) do
				assert.not_equal(AUTH, request.url)
				assert.not_equal(PROGRESS, request.url)
			end
		end)

		it("does not fetch an initial page before a page-number choice is accepted", function()
			OPDSPSE:streamPages(STREAM, 30, true)
			assert.is_nil(viewer)
			assert.same({}, http.requests)
			assert.equals("InputDialog", ui:last().kind)
		end)

		it("opens only the requested page, clamped to the last available image", function()
			http:on(page_url(29), { code = 200, body = "LAST" })
			OPDSPSE:streamPages(STREAM, 30, false, nil, nil, 99)
			assert.equals(30, viewer._images_list_cur)
			assert.equals("LAST", viewer.image.page)
			assert.equals(1, #http.requests)
			assert.equals(page_url(29), http.requests[1].url)
		end)

		it("rejects fractional and invalid jump input without closing the chooser", function()
			OPDSPSE:streamPages(STREAM, 30, true)
			local dialog = ui:last()
			for _, value in ipairs({ "0", "-1", "1.5", "31", "wrong" }) do
				dialog.typed = value
				ui:press(dialog, "Stream")
				assert.matches("whole page number", ui:last().text)
				assert.is_nil(viewer)
				assert.same({}, http.requests)
				assert.same({}, ui.closed)
			end
			dialog.typed = "8"
			http:on(page_url(7), { code = 200, body = "EIGHT" })
			ui:press(dialog, "Stream")
			assert.equals(8, viewer._images_list_cur)
			assert.equals(1, #http.requests)
		end)

		it("never fetches out-of-bounds indices or treats table metadata as an image", function()
			http:on(page_url(0), { code = 200, body = "ONE" })
			OPDSPSE:streamPages(STREAM, 30, false, nil, nil, 1)
			for _, key in ipairs({ 0, -1, 1.5, 31, "free" }) do
				assert.is_nil(viewer._images_list[key])
			end
			assert.equals(1, #http.requests)
		end)

		it("reports invalid stream URLs without opening the viewer or making a request", function()
			local invalid = { n = 4, nil, "", "http:", "http://" }
			for index = 1, invalid.n do
				OPDSPSE:streamPages(invalid[index], 30, false)
				assert.equals("Invalid stream URL.", ui:last().text)
			end

			assert.is_nil(viewer)
			assert.same({}, http.requests)
		end)

		-- Opens the viewer with no progress known, and gives the pages it was handed
		local function open(last_page_read)
			http:on(AUTH, { code = 401 })
			OPDSPSE:streamPages(STREAM, 30, false, "reader", "s3cret", last_page_read)
			return setmetatable({}, { __index = function(_pages, page)
				viewer:switchToImageNum(page)
				return viewer.image
			end })
		end

		it("shows the pages in a viewer that starts after the page Kavita says was read", function()
			kavita_knows(7)
			http:on(page_url(7), { code = 200, body = "EIGHT" })

			OPDSPSE:streamPages(STREAM, 30, false, "reader", "s3cret")

			assert.equals(30, viewer.images_list_nb)
			assert.equals(8, viewer._images_list_cur)
		end)

		it("starts from the first page when Kavita can't say", function()
			open()

			assert.equals(1, viewer._images_list_cur)
		end)

		it("starts from the first page when Kavita's answer says no page", function()
			http:on(AUTH, { code = 200, body = SIGN_IN })
			http:on(PROGRESS, { code = 200, body = "{}" })

			OPDSPSE:streamPages(STREAM, 30, false, "reader", "s3cret")

			assert.equals(1, viewer._images_list_cur)
		end)

		it("starts from the page it was told to", function()
			open(5)

			assert.equals(5, viewer._images_list_cur)
		end)

		it("fetches a zero-based page through Kavita's read-only reader endpoint", function()
			local pages = open()
			http:on(page_url(0), { code = 200, body = "PAGE-0-BYTES" })

			local image = pages[1]

			assert.same({ page = "PAGE-0-BYTES", size = 12 }, image)
			local request = http.requests[#http.requests]
			assert.equals(page_url(0), request.url)
			assert.equals("GET", request.method)
			assert.equals("identity", request.headers["Accept-Encoding"])
			assert.equals("reader", request.user)
			assert.equals("s3cret", request.password)
		end)

		it("sends the custom headers of the catalog with a page", function()
			HttpClient.setCatalogs({
				{ url = SERVER .. "/opds", headers = { { name = "X-Api-Key", value = "abc" } } },
			})
			local pages = open()
			http:on(page_url(0), { code = 200, body = "PAGE-0-BYTES" })

			local _ = pages[1]

			assert.equals("abc", http.requests[#http.requests].headers["X-Api-Key"])
		end)

		it("shows the placeholder when a page can't be fetched", function()
			local pages = open()
			http:on(page_url(1), { code = 404 })

			assert.same({ placeholder = "resources/koreader.png" }, pages[2])
		end)

		describe("when a page is redirected", function()
			it("keeps the credentials on the same server", function()
				local pages = open()
				local before = #http.requests
				http:on(page_url(0), { code = 301, headers = { Location = "/pages/0.jpg" }, body = "<html>moved</html>" })
				http:on(SERVER .. "/pages/0.jpg", { code = 200, body = "PAGE-0-BYTES" })

				local image = pages[1]

				assert.same({ page = "PAGE-0-BYTES", size = 12 }, image)
				local second = http.requests[before + 2]
				assert.equals(SERVER .. "/pages/0.jpg", second.url)
				assert.equals("reader", second.user)
				assert.equals("s3cret", second.password)
			end)

			it("keeps the credentials and the custom headers away from another server", function()
				HttpClient.setCatalogs({
					{ url = SERVER .. "/opds", headers = { { name = "X-Api-Key", value = "abc" } } },
				})
				local pages = open()
				local before = #http.requests
				http:on(page_url(0), { code = 302, headers = { Location = OTHER .. "/0.jpg" } })
				http:on(OTHER .. "/0.jpg", { code = 200, body = "PAGE-0-BYTES" })

				local image = pages[1]

				assert.same({ page = "PAGE-0-BYTES", size = 12 }, image)
				local first, second = http.requests[before + 1], http.requests[before + 2]
				assert.equals("abc", first.headers["X-Api-Key"])
				assert.equals("reader", first.user)
				assert.is_nil(second.headers["X-Api-Key"])
				assert.is_nil(second.user)
				assert.is_nil(second.password)
			end)

			it("follows a permanent redirect (308), which LuaSocket leaves alone", function()
				local pages = open()
				http:on(page_url(0), { code = 308, headers = { Location = SERVER .. "/pages/0.jpg" } })
				http:on(SERVER .. "/pages/0.jpg", { code = 200, body = "PAGE-0-BYTES" })

				assert.same({ page = "PAGE-0-BYTES", size = 12 }, pages[1])
			end)

			it("shows the placeholder when what the redirect leads to is refused", function()
				local pages = open()
				http:on(page_url(0), { code = 302, headers = { Location = OTHER .. "/0.jpg" } })
				http:on(OTHER .. "/0.jpg", { code = 404 })

				assert.same({ placeholder = "resources/koreader.png" }, pages[1])
			end)
		end)
	end)

	describe("local book resume", function()
		local browser, item, acquisition, flushed
		local GENERIC = OTHER .. "/pages/{pageNumber}?width={maxWidth}"

		before_each(function()
			flushed = 0
			browser = {
				settings = {}, root_catalog_url = OTHER .. "/opds", root_catalog_username = "reader",
				_manager = { saveSetting = function() flushed = flushed + 1 end },
			}
			item = { id = "urn:book:42" }
			acquisition = { href = GENERIC, count = 20, last_read = 7 }
			http:on(OTHER .. "/pages/6?width=600", { code = 200, body = "SEVEN" })
			http:on(OTHER .. "/pages/4?width=600", { code = 200, body = "FIVE" })
			http:on(OTHER .. "/pages/10?width=600", { code = 200, body = "ELEVEN" })
		end)

		it("uses generic PSE resume, saves only displayed pages, and preserves a local rewind", function()
			OPDSPSE:openBook(browser, item, acquisition)
			assert.equals(7, viewer._images_list_cur)
			assert.equals(1, #http.requests)
			assert.equals(OTHER .. "/pages/6?width=600", http.requests[1].url)
			assert.is_nil(browser.settings.stream_progress)
			viewer:paintTo()
			local key, saved = next(browser.settings.stream_progress)
			assert(saved)
			assert.equals(7, saved.page)
			assert.is_nil(viewer._images_list[11])
			assert.equals(1, #http.requests)
			assert.equals(7, browser.settings.stream_progress[key].page)
			viewer:switchToImageNum(5)
			assert.equals(7, browser.settings.stream_progress[key].page)
			viewer:paintTo()
			assert.equals(5, browser.settings.stream_progress[key].page)
			assert.equals(0, flushed)
			viewer:onSuspend()
			viewer:onCloseWidget()
			assert.equals(1, flushed)
			OPDSPSE:openBook(browser, item, acquisition)
			assert.equals(5, viewer._images_list_cur)
			OPDSPSE:openBook(browser, item, acquisition, false, true)
			assert.equals(7, viewer._images_list_cur)
		end)

		it("keeps an existing position after an HTTP or decode failure", function()
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			local key = next(browser.settings.stream_progress)
			local original = viewer.image
			http.routes = {}
			http:on(OTHER .. "/pages/4?width=600", { code = 200, body = "INVALID" })
			viewer:switchToImageNum(5)
			viewer:paintTo()
			viewer:switchToImageNum(6)
			viewer:paintTo()
			assert.equals(7, browser.settings.stream_progress[key].page)
			assert.equals(original, viewer.image)
			assert.equals(7, viewer._images_list_cur)
			ui:run_scheduled()
			assert.matches("progress was not changed", ui:last().text)
		end)

		it("scopes positions to the catalog, account and feed identity", function()
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			item.id = "urn:book:43"
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			browser.root_catalog_username = "another"
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			browser.root_catalog_url = OTHER .. "/another-opds"
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			local count = 0
			for _ in pairs(browser.settings.stream_progress) do count = count + 1 end
			assert.equals(4, count)
		end)

		it("does not send catalog Basic credentials to an initial cross-origin stream URL", function()
			browser.root_catalog_url = SERVER .. "/opds"
			browser.root_catalog_password = "secret"
			OPDSPSE:openBook(browser, item, acquisition)
			assert.equals(1, #http.requests)
			assert.equals(OTHER .. "/pages/6?width=600", http.requests[1].url)
			assert.is_nil(http.requests[1].user)
			assert.is_nil(http.requests[1].password)
		end)

		it("discards deferred page errors after a newer page or viewer close", function()
			local function errors()
				local messages = {}
				for _, widget in ipairs(ui.shown) do
					if widget.kind == "InfoMessage" then messages[#messages + 1] = widget.text end
				end
				return messages
			end
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:switchToImageNum(6)
			viewer:switchToImageNum(11)
			ui:run_scheduled()
			assert.same({}, errors())
			viewer:switchToImageNum(6)
			viewer:onCloseWidget()
			ui:run_scheduled()
			assert.same({}, errors())
		end)

		it("bounds remembered books by evicting the oldest record", function()
			local records = {}
			for index = 1, OPDSPSE.MAX_SAVED_STREAMS do
				records["book-" .. index] = { page = 1, updated = index }
			end
			browser.settings.stream_progress = records
			OPDSPSE:openBook(browser, item, acquisition)
			viewer:paintTo()
			assert.is_nil(records["book-1"])
			assert.is_not_nil(records["book-2"])
			local count = 0
			for _ in pairs(records) do count = count + 1 end
			assert.equals(OPDSPSE.MAX_SAVED_STREAMS, count)
		end)

		describe("asynchronous ownership", function()
			local jobs
			local function complete(index, reason)
				local job = jobs[index]
				job.done = true
				job.callback(not reason and job.request() or nil, reason)
			end
			before_each(function()
				jobs = {}
				local loader = require("services.stream_loader")
				---@diagnostic disable-next-line: duplicate-set-field
				loader.start = function(request, callback)
					local job = { request = request, callback = callback }
					function job:cancel() self.cancelled = true end
					jobs[#jobs + 1] = job
					return job
				end
			end)

			it("keeps the displayed source until a current result replaces it and is painted", function()
				OPDSPSE:openBook(browser, item, acquisition)
				assert.same({}, http.requests)
				viewer:paintTo()
				assert.is_nil(browser.settings.stream_progress)
				complete(1)
				assert.is_nil(browser.settings.stream_progress)
				viewer:paintTo()
				local key = next(browser.settings.stream_progress)
				local original, freed = viewer.image, 0
				original.free = function() freed = freed + 1 end
				viewer:switchToImageNum("5")
				assert.equals(original, viewer.image)
				assert.equals(0, freed)
				viewer:switchToImageNum(11)
				assert.is_true(jobs[2].cancelled)
				complete(2)
				assert.equals(original, viewer.image)
				assert.equals(0, freed)
				complete(3)
				assert.equals(1, freed)
				assert.equals(7, browser.settings.stream_progress[key].page)
				viewer:paintTo()
				assert.equals(11, browser.settings.stream_progress[key].page)
			end)

			it("cancels on suspend and close, flushes painted progress, and rejects late results", function()
				OPDSPSE:openBook(browser, item, acquisition)
				complete(1)
				viewer:paintTo()
				local original = viewer.image
				viewer:switchToImageNum(5)
				viewer:onSuspend()
				assert.is_true(jobs[2].cancelled)
				assert.equals(1, flushed)
				complete(2)
				assert.equals(original, viewer.image)
				viewer:switchToImageNum(11)
				viewer:onCloseWidget()
				assert.is_true(jobs[3].cancelled)
				complete(3)
				assert.equals(original, viewer.image)
				assert.equals(1, flushed)
			end)

			it("does provider lookup only in the worker and decodes the chosen page in the parent", function()
				kavita_knows(7)
				http:on(page_url(7), { code = 200, body = "EIGHT" })
				OPDSPSE:streamPages(STREAM, 30)
				assert.same({}, http.requests)
				complete(1)
				assert.equals(3, #http.requests)
				assert.equals(8, viewer._images_list_cur)
				assert.equals("EIGHT", viewer.image.page)
			end)

			it("closes an initial placeholder on cancellation without saving fictitious progress", function()
				OPDSPSE:openBook(browser, item, acquisition)
				complete(1, "cancelled")
				ui:run_scheduled()
				assert.equals(viewer, ui.closed[#ui.closed])
				assert.is_nil(OPDSPSE._viewer)
				assert.is_nil(browser.settings.stream_progress)
				assert.same({}, http.requests)
			end)

			it("surfaces worker startup failure without silently blocking in the foreground", function()
				OPDSPSE:openBook(browser, item, acquisition)
				complete(1, "unavailable")
				ui:run_scheduled()
				assert.matches("Background page loading is unavailable", ui:last().text)
				assert.same({}, http.requests)
				assert.is_nil(OPDSPSE._viewer)
			end)
		end)
	end)

	describe("reading ahead", function()
		local KOMGA = "https://komga.example.org"
		local KOMGA_STREAM = KOMGA .. "/opds/v1.2/books/0B1/pages/{pageNumber}"
		local MANIFEST = KOMGA .. "/opds/v2/books/0B1/manifest"
		local browser, item, acquisition, jobs

		local function komga_page(page)
			return KOMGA .. "/opds/v1.2/books/0B1/pages/" .. (page - 1)
		end

		-- Like StreamLoader: the request runs when the spec says so, a failed one arrives as nil, "failed"
		local function complete(index, reason)
			local job = jobs[index]
			job.done = true
			if reason then return job.callback(nil, reason) end
			local packet = job.request()
			if type(packet) ~= "table" or packet.error then return job.callback(nil, "failed") end
			job.callback(packet)
		end

		local function urls()
			local list = {}
			for index, request in ipairs(http.requests) do list[index] = request.url end
			return list
		end

		local function saved_page()
			local __, saved = next(browser.settings.stream_progress or {})
			return saved and saved.page
		end

		-- The first page shown and painted, and the tick after it run
		local function open_on_first_page()
			local first = #jobs + 1
			OPDSPSE:openBook(browser, item, acquisition)
			complete(first)
			viewer:paintTo()
			ui:run_scheduled()
		end

		before_each(function()
			jobs = {}
			local loader = require("services.stream_loader")
			---@diagnostic disable-next-line: duplicate-set-field
			loader.start = function(request, callback, options)
				local job = { request = request, callback = callback, background = options ~= nil and options.background == true }
				function job:cancel() self.cancelled = true end
				jobs[#jobs + 1] = job
				return job
			end
			browser = {
				settings = {}, root_catalog_url = KOMGA .. "/opds/v1.2/catalog",
				_manager = { saveSetting = function() end },
			}
			item = { id = "urn:komga:0B1" }
			acquisition = { href = KOMGA_STREAM, count = 10 }
			for page = 1, 10 do
				http:on(komga_page(page), { body = "P" .. page })
			end
		end)

		it("fetches the next two pages one at a time once a page is shown, without recording them", function()
			OPDSPSE:openBook(browser, item, acquisition)
			complete(1)
			viewer:paintTo()
			assert.equals(1, #jobs)
			ui:run_scheduled()
			assert.equals(2, #jobs)
			assert.is_true(jobs[2].background)
			complete(2)
			assert.equals(2, #jobs)
			ui:run_scheduled()
			assert.equals(3, #jobs)
			assert.is_true(jobs[3].background)
			complete(3)
			ui:run_scheduled()
			assert.equals(3, #jobs)
			assert.same({ komga_page(1), komga_page(2), komga_page(3) }, urls())
			assert.equals(1, saved_page())
			assert.equals("P1", viewer.image.page)
		end)

		it("shows a page read ahead without fetching it again, and records it once painted", function()
			open_on_first_page()
			complete(2)
			ui:run_scheduled()
			viewer:switchToImageNum(2)
			assert.equals("P2", viewer.image.page)
			assert.equals(2, viewer._images_list_cur)
			assert.equals(3, #jobs)
			assert.is_falsy(jobs[3].cancelled)
			assert.equals(1, saved_page())
			viewer:paintTo()
			assert.equals(2, saved_page())
			complete(3)
			ui:run_scheduled()
			assert.equals(4, #jobs)
			complete(4)
			assert.same({ komga_page(1), komga_page(2), komga_page(3), komga_page(4) }, urls())
		end)

		it("takes over a page being read ahead instead of asking for it twice", function()
			open_on_first_page()
			viewer:switchToImageNum(2)
			assert.equals(2, #jobs)
			assert.is_falsy(jobs[2].cancelled)
			assert.equals("P1", viewer.image.page)
			viewer:switchToImageNum(2)
			assert.equals(2, #jobs)
			complete(2)
			assert.equals("P2", viewer.image.page)
			assert.equals(2, viewer._images_list_cur)
			viewer:paintTo()
			assert.equals(2, saved_page())
			assert.same({ komga_page(1), komga_page(2) }, urls())
		end)

		it("fetches every page once when three pages ahead fill the memory kept", function()
			local limits = require("models.constants").STREAM_PREFETCH
			local max_bytes, max_page_bytes = limits.MAX_BYTES, limits.MAX_PAGE_BYTES
			finally(function() limits.MAX_BYTES, limits.MAX_PAGE_BYTES = max_bytes, max_page_bytes end)
			-- Three pages fit, out of the five worth keeping: the page before, the page shown and three ahead
			limits.MAX_BYTES, limits.MAX_PAGE_BYTES = 12, 4
			browser.settings.stream_prefetch_pages = 3
			http.routes = {}
			for page = 1, 10 do
				http:on(komga_page(page), { body = string.format("P%03d", page) })
			end
			local function settle()
				local index = 1
				while jobs[index] do
					if not jobs[index].done and not jobs[index].cancelled then
						complete(index)
						ui:run_scheduled()
					end
					index = index + 1
				end
			end
			open_on_first_page()
			settle()
			for page = 2, 7 do
				local started = #jobs
				viewer:switchToImageNum(page)
				assert.equals(string.format("P%03d", page), viewer.image.page)
				assert.equals(started, #jobs)
				viewer:paintTo()
				ui:run_scheduled()
				settle()
			end
			local fetched = {}
			for __, request_url in ipairs(urls()) do
				assert.is_nil(fetched[request_url], request_url .. " fetched twice")
				fetched[request_url] = true
			end
			assert.equals(10, #urls())
		end)

		it("asks again in the foreground for a page taken over from reading ahead that failed", function()
			http.routes = {}
			http:on(komga_page(1), { body = "P1" })
			open_on_first_page()
			viewer:switchToImageNum(2)
			complete(2)
			assert.equals(3, #jobs)
			assert.is_false(jobs[3].background)
			complete(3)
			ui:run_scheduled()
			assert.matches("Could not load this page", ui:last().text)
			assert.equals("P1", viewer.image.page)
			assert.equals(3, #jobs)
		end)

		it("stops reading ahead for a page jumped to, and on suspend and close", function()
			open_on_first_page()
			viewer:switchToImageNum(8)
			assert.is_true(jobs[2].cancelled)
			assert.is_false(jobs[3].background)
			complete(2)
			complete(3)
			assert.equals("P8", viewer.image.page)
			viewer:paintTo()
			ui:run_scheduled()
			assert.is_true(jobs[4].background)
			viewer:onSuspend()
			assert.is_true(jobs[4].cancelled)
			viewer:onResume()
			viewer:switchToImageNum(9)
			assert.equals(5, #jobs)
			assert.is_false(jobs[5].background)
			viewer:onCloseWidget()
			assert.is_true(jobs[5].cancelled)
			complete(5)
			ui:run_scheduled()
			assert.equals("P8", viewer.image.page)
		end)

		it("reads other servers ahead only once allowed, and no server once turned off", function()
			local OTHER_STREAM = OTHER .. "/pages/{pageNumber}"
			http:on(OTHER .. "/pages/0", { body = "O1" })
			http:on(OTHER .. "/pages/1", { body = "O2" })
			acquisition.href = OTHER_STREAM
			open_on_first_page()
			assert.equals(1, #jobs)
			browser.settings.stream_prefetch_any = true
			open_on_first_page()
			assert.equals(3, #jobs)
			assert.is_true(jobs[3].background)
			acquisition.href = KOMGA_STREAM
			browser.settings.stream_prefetch_pages = 0
			open_on_first_page()
			assert.equals(4, #jobs)
		end)

		it("reads Kavita ahead through its read-only reader endpoint", function()
			browser.root_catalog_url = SERVER .. "/api/opds/" .. API_KEY .. "/"
			acquisition.href, item.id = STREAM, "kavita-book"
			kavita_knows(4)
			http:on(page_url(4), { body = "K5" })
			http:on(page_url(5), { body = "K6" })
			open_on_first_page()
			assert.equals("K5", viewer.image.page)
			complete(2)
			assert.equals(page_url(5), http.requests[#http.requests].url)
		end)

		describe("a DiViNa manifest", function()
			local divina

			before_each(function()
				browser.root_catalog_url = KOMGA .. "/opds/v2/catalog"
				browser.root_catalog_username, browser.root_catalog_password = "reader", "secret"
				divina = { type = "application/divina+json", href = MANIFEST, manifest = true, count = 36 }
				http:on(MANIFEST, { body = '{"readingOrder":['
					.. '{"href":"pages/1","type":"image/jpeg"},{"href":"pages/2","type":"image/jpeg"},'
					.. '{"href":"https://cdn.example.net/3.jpg","type":"image/jpeg"}]}' })
				http:on(KOMGA .. "/opds/v2/books/0B1/pages/1", { body = "D1" })
				http:on(KOMGA .. "/opds/v2/books/0B1/pages/2", { body = "D2" })
				http:on("https://cdn.example.net/3.jpg", { body = "D3" })
			end)

			it("streams the images of its reading order, and reads them ahead", function()
				OPDSPSE:openBook(browser, item, divina)
				assert.equals(1, #jobs)
				assert.is_false(jobs[1].background)
				assert.is_nil(viewer)
				complete(1)
				assert.equals(3, viewer.images_list_nb)
				complete(2)
				assert.equals("D1", viewer.image.page)
				viewer:paintTo()
				ui:run_scheduled()
				complete(3)
				ui:run_scheduled()
				complete(4)
				assert.same({
					MANIFEST, KOMGA .. "/opds/v2/books/0B1/pages/1", KOMGA .. "/opds/v2/books/0B1/pages/2",
					"https://cdn.example.net/3.jpg",
				}, urls())
				assert.equals("reader", http.requests[1].user)
				assert.equals("reader", http.requests[3].user)
				assert.is_nil(http.requests[4].user)
				assert.is_nil(http.requests[4].password)
				assert.equals(36, divina.count)
				assert.is_nil(divina.pages)
			end)

			it("syncs its progress with Komga when the catalog does, writing only pages shown", function()
				local remote, writes = 2, {}
				browser.root_catalog_stream_sync = true
				http:on(KOMGA .. "/api/v1/books/0B1", function()
					return { body = '{"id":"0B1","media":{"pagesCount":3},"readProgress":{"page":' .. remote
						.. ',"completed":' .. tostring(remote == 3) .. ',"lastModified":"v' .. remote .. '"}}' }
				end)
				http:on(KOMGA .. "/api/v1/books/0B1/read-progress", function(request)
					assert.equals("PATCH", request.method)
					remote = require("utils.json_decode").decode(request.body).page
					writes[#writes + 1] = remote
					return { code = 204, body = "" }
				end)
				-- Runs every job still waiting, oldest first, and what they schedule
				local function settle()
					for __ = 1, 20 do
						ui:run_scheduled()
						local pending
						for index, job in ipairs(jobs) do
							if not job.done and not job.cancelled then pending = index; break end
						end
						if not pending then return end
						complete(pending)
					end
				end
				OPDSPSE:openBook(browser, item, divina)
				settle()
				assert.equals(2, viewer._images_list_cur)
				assert.equals("D2", viewer.image.page)
				viewer:paintTo()
				settle()
				assert.same({}, writes)
				assert.equals("https://cdn.example.net/3.jpg", http.requests[#http.requests].url)
				viewer:switchToImageNum(3)
				assert.equals("D3", viewer.image.page)
				assert.same({}, writes)
				viewer:paintTo()
				settle()
				assert.same({ 3 }, writes)
				for __, request in ipairs(http.requests) do
					if request.url:find(KOMGA, 1, true) == 1 then
						assert.equals("reader", request.user)
					else
						assert.is_nil(request.user)
					end
				end
			end)

			it("resumes within the pages the manifest has", function()
				browser.settings.stream_progress = {}
				divina.last_read = 30
				OPDSPSE:openBook(browser, item, divina, false, true)
				complete(1)
				assert.equals(3, viewer._images_list_cur)
				complete(2)
				assert.equals("D3", viewer.image.page)
			end)

			it("says so when its page list can't be loaded, and opens nothing", function()
				http.routes = {}
				http:on(MANIFEST, { code = 401 })
				OPDSPSE:openBook(browser, item, divina)
				complete(1)
				assert.matches("page list", ui:last().text)
				assert.is_nil(viewer)
				OPDSPSE:openBook(browser, item, divina)
				complete(2, "cancelled")
				assert.equals(1, #ui.shown)
			end)
		end)
	end)
end)
