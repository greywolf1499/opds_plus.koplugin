local helper = require("helper")
local lfs = require("lfs")
local fake_http = require("support.fake_http")
local socketutil_stub = require("support.socketutil")
local ui_stub = require("support.ui")
local registry_stub = require("support.documentregistry")
local docsettings_stub = require("support.docsettings")

describe("DownloadManager", function()
	local DownloadManager, Constants, HttpClient
	local http, socketutil, ui, registry, doc_settings, state, device, reader_settings, dir
	local fs = helper.fs

	local HOST = "https://library.example.org"
	local URL = HOST .. "/download/dune.epub"
	local CATALOG = HOST .. "/opds"
	local BODY = "PK-the-book"
	local PROGRESS = "Downloading… (tap to cancel)"

	local function load_manager()
		local stubs = {
			["socket.http"] = http,
			socketutil = socketutil,
			["document/documentregistry"] = registry,
			docsettings = doc_settings,
			device = device,
			luasettings = require("support.luasettings"),
			["ffi/sha2"] = require("support.sha256_stub"),
			["core.state_manager"] = {
				getInstance = function()
					return state
				end,
			},
		}
		for name, stand_in in pairs(ui.stubs) do
			stubs[name] = stand_in
		end
		DownloadManager = helper.load("core.download_manager", stubs)
		Constants = require("models.constants")
		HttpClient = require("services.http_client")
	end

	-- What OPDSBrowser gives the download manager: only the fields and methods it uses.
	local function new_browser(fields)
		local browser = {
			settings = {},
			root_catalog_url = CATALOG,
			downloads = {},
			sync_server_list = { [CATALOG] = true },
			updates = 0,
			getServerFileName = function(_, _, filetype)
				return "from-the-server." .. filetype
			end,
			updateDownloadListItemTable = function(self)
				self.updates = self.updates + 1
			end,
		}
		for key, value in pairs(fields or {}) do
			browser[key] = value
		end
		return browser
	end

	-- A queue or sync entry whose book is served by the fake server.
	local function entry(name, response, fields)
		local item = { file = dir .. "/" .. name, url = HOST .. "/download/" .. name, catalog = CATALOG }
		for key, value in pairs(fields or {}) do
			item[key] = value
		end
		http:on(item.url, response or { code = 200, body = "contents of " .. name })
		return item
	end

	local function age(path, seconds)
		local then_ = os.time() - seconds
		assert(lfs.touch(path, then_, then_))
	end

	-- A book document as DocumentRegistry:openDocument gives it. `renders` marks one KOReader lays out
	-- itself (CreDocument), which has loadDocument() and no page count.
	local function book_document(props, renders)
		local document = { closed = false, loads = {} }
		function document:getProps()
			return props
		end
		function document:close()
			self.closed = true
		end
		if renders then
			function document:loadDocument(full)
				self.loads[#self.loads + 1] = full
				return self.loadable ~= false
			end
		else
			function document:getPageCount()
				return 321
			end
		end
		return document
	end

	before_each(function()
		helper.reset()
		http = fake_http.new()
		socketutil = socketutil_stub.new()
		ui = ui_stub.new()
		registry = registry_stub.new()
		doc_settings = docsettings_stub.new()
		state = {
			dirty = 0,
			markDirty = function(self)
				self.dirty = self.dirty + 1
			end,
		}
		device = {}
		reader_settings = {}
		dir = helper.tmpdir()
		helper.global("G_reader_settings", {
			readSetting = function(_, key)
				return reader_settings[key]
			end,
		})
		load_manager()
	end)

	after_each(helper.reset)

	describe("getFiletype", function()
		it("takes the type from the extension in the link when KOReader can open it", function()
			local link = { href = HOST .. "/books/dune.epub", type = "application/zip" }

			assert.equals("epub", DownloadManager.getFiletype(link))
		end)

		it("prefers the extension to the mimetype", function()
			local link = { href = HOST .. "/books/dune.pdf", type = "application/epub+zip" }

			assert.equals("pdf", DownloadManager.getFiletype(link))
		end)

		it("goes by the mimetype when the link has no extension", function()
			local link = { href = HOST .. "/download/42", type = "application/epub+zip" }

			assert.equals("epub", DownloadManager.getFiletype(link))
		end)

		it("maps a comic book type KOReader registers under another name", function()
			registry:add_extension("cbr")
			local link = { href = HOST .. "/download/42", type = "application/x-cbr" }

			assert.equals("cbr", DownloadManager.getFiletype(link))
		end)

		it("is nil when neither the extension nor the mimetype is something KOReader opens", function()
			local link = { href = HOST .. "/download/42", type = "application/zip" }

			assert.is_nil(DownloadManager.getFiletype(link))
		end)
	end)

	describe("getCurrentDownloadDir", function()
		it("is the sync folder while syncing", function()
			reader_settings.download_dir = "/downloads"
			local browser = new_browser({ sync = true, settings = { sync_dir = "/sync" } })

			assert.equals("/sync", DownloadManager.getCurrentDownloadDir(browser))
		end)

		it("is the download folder set in KOReader", function()
			reader_settings.download_dir = "/downloads"
			reader_settings.home_dir = "/home"

			assert.equals("/downloads", DownloadManager.getCurrentDownloadDir(new_browser()))
		end)

		it("is the home folder when there is no download folder", function()
			reader_settings.home_dir = "/home"
			reader_settings.lastdir = "/last"
			device.home_dir = "/device-home"

			assert.equals("/home", DownloadManager.getCurrentDownloadDir(new_browser()))
		end)

		it("is then the home folder of the device, and last the folder opened last", function()
			reader_settings.lastdir = "/last"
			device.home_dir = "/device-home"
			assert.equals("/device-home", DownloadManager.getCurrentDownloadDir(new_browser()))

			device.home_dir = nil
			assert.equals("/last", DownloadManager.getCurrentDownloadDir(new_browser()))
		end)
	end)

	describe("getLocalDownloadPath", function()
		before_each(function()
			reader_settings.download_dir = "/books"
		end)

		it("joins the download folder, the name and the type in lower case", function()
			local path = DownloadManager.getLocalDownloadPath(new_browser(), "Dune", "EPUB", URL)

			assert.equals("/books/Dune.epub", path)
		end)

		it("asks the browser for the name the server gives when there is none", function()
			local asked
			local browser = new_browser({
				getServerFileName = function(_, remote_url, filetype)
					asked = { remote_url, filetype }
					return "Dune (1965).epub"
				end,
			})

			local path = DownloadManager.getLocalDownloadPath(browser, nil, "epub", URL)

			assert.equals("/books/Dune (1965).epub", path)
			assert.same({ URL, "epub" }, asked)
		end)

		it("does not double the slash for the root folder", function()
			reader_settings.download_dir = "/"

			assert.equals("/Dune.epub", DownloadManager.getLocalDownloadPath(new_browser(), "Dune", "epub", URL))
		end)

		it("keeps a slash in a title from being taken for a folder", function()
			local path = DownloadManager.getLocalDownloadPath(new_browser(), "AC/DC", "epub", URL)

			assert.equals("/books/AC_DC.epub", path)
		end)

		it("drops bytes that are not valid UTF-8, as getSafeFilename does", function()
			local path = DownloadManager.getLocalDownloadPath(new_browser(), "Caf\233", "epub", URL)

			assert.equals("/books/Caf.epub", path)
		end)

		describe("with download subfolders", function()
			local DUNE = {
				title = "Dune",
				author = "Frank Herbert",
				series = "Dune Chronicles",
				series_index = "1",
				language = "en",
			}

			local function routed(fields, filename, item)
				return DownloadManager.getLocalDownloadPath(new_browser(fields), filename or "Dune", "epub", URL,
					item == nil and DUNE or item or nil)
			end

			it("puts the book in the folders the template makes of its metadata", function()
				local settings = { download_folder_template = "{Author}/[{Series}/]{Format}" }

				assert.equals("/books/Frank Herbert/Dune Chronicles/EPUB/Dune.epub", routed({ settings = settings }))
			end)

			it("leaves out the optional folders a book has no metadata for", function()
				local settings = { download_folder_template = "{Author}/[{Series}]" }

				assert.equals("/books/Frank Herbert/Dune.epub",
					routed({ settings = settings }, nil, { title = "Dune", author = "Frank Herbert" }))
			end)

			it("takes the template of the catalog over the global one", function()
				local fields = {
					settings = { download_folder_template = "{Author}" },
					root_catalog_title = "Home Library",
					root_catalog_folder_template = "{Catalog}",
				}

				assert.equals("/books/Home Library/Dune.epub", routed(fields))
			end)

			it("keeps the books of a catalog whose template is empty in the download folder", function()
				local fields = { settings = { download_folder_template = "{Author}" }, root_catalog_folder_template = "" }

				assert.equals("/books/Dune.epub", routed(fields))
			end)

			it("puts the name the server gives in the folders", function()
				local settings = { download_folder_template = "{Author}" }

				assert.equals("/books/Frank Herbert/from-the-server.epub",
					DownloadManager.getLocalDownloadPath(new_browser({ settings = settings }), nil, "epub", URL, DUNE))
			end)

			it("routes into the sync folder while syncing", function()
				local settings = { download_folder_template = "{Author}", sync_dir = "/sync" }

				assert.equals("/sync/Frank Herbert/Dune.epub", routed({ sync = true, settings = settings }))
			end)

			it("stays in the download folder without the book, or with a template that has an error", function()
				assert.equals("/books/Dune.epub", routed({ settings = { download_folder_template = "{Author}" } }, nil, false))
				assert.equals("/books/Dune.epub", routed({ settings = { download_folder_template = "{Author" } }))
			end)

			it("only works out the path, without making any folder", function()
				reader_settings.download_dir = dir
				local path = routed({ settings = { download_folder_template = "{Author}" } })

				assert.equals(dir .. "/Frank Herbert/Dune.epub", path)
				assert.is_false(fs.exists(dir .. "/Frank Herbert"))
			end)
		end)
	end)

	describe("getDownloadFolder", function()
		it("is the folder a book of that format goes to", function()
			reader_settings.download_dir = "/books"
			local browser = new_browser({ settings = { download_folder_template = "{Format}/{Author}" } })

			assert.equals("/books/PDF/Frank Herbert",
				DownloadManager.getDownloadFolder(browser, { author = "Frank Herbert" }, "pdf"))
			assert.equals("/books", DownloadManager.getDownloadFolder(new_browser(), { author = "Frank Herbert" }, "pdf"))
		end)
	end)

	describe("saveCatalogMetadata", function()
		local FILE = "/books/Dune.epub"
		local props, document

		before_each(function()
			props = { title = "Dune" }
			document = book_document(props)
			registry.open_document = function()
				return document
			end
		end)

		it("saves it as custom metadata, keeping the properties of the book as the original ones", function()
			local saved = DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." })

			assert.is_true(saved)
			assert.same({ description = "A desert planet." }, doc_settings.saved[FILE].custom_props)
			assert.equals("Dune", doc_settings.saved[FILE].doc_props.title)
			assert.equals(321, doc_settings.saved[FILE].doc_props.pages)
			assert.is_true(document.closed)
		end)

		it("loads only the metadata of a book KOReader lays out itself", function()
			document = book_document(props, true)

			assert.is_true(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))

			assert.same({ false }, document.loads)
			assert.is_nil(doc_settings.saved[FILE].doc_props.pages)
		end)

		it("leaves a book alone whose metadata can't be loaded", function()
			document = book_document(props, true)
			document.loadable = false

			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))

			assert.is_nil(doc_settings.saved[FILE])
			assert.is_true(document.closed)
		end)

		it("ignores a description that is not text, or is blank", function()
			for _, description in ipairs({ 42, "", "  \n\t " }) do
				assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = description }))
			end
			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, {}))
			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, nil))

			assert.same({}, doc_settings.saved)
			assert.same({}, registry.calls)
		end)

		it("leaves a book with custom metadata of its own alone", function()
			doc_settings.has_custom_metadata[FILE] = true

			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))

			assert.same({}, doc_settings.saved)
		end)

		it("keeps the description the book carries", function()
			props.description = "Written by the publisher."

			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))

			assert.same({}, doc_settings.saved)
		end)

		it("does replace a description of the book that is blank", function()
			props.description = "  "

			assert.is_true(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))
		end)

		it("does not open a file KOReader has no provider for", function()
			registry.open_document = function()
				error("must not be called")
			end

			assert.is_false(DownloadManager.saveCatalogMetadata("/books/Dune.xyz", { description = "A desert planet." }))
		end)

		it("does nothing when the book can't be opened", function()
			registry.open_document = function() end

			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))

			assert.same({}, doc_settings.saved)
		end)

		it("closes the book even when reading its properties fails", function()
			function document:getProps()
				error("corrupt")
			end

			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))

			assert.is_true(document.closed)
		end)

		it("reports it when KOReader couldn't write the metadata", function()
			doc_settings.flush_result = nil

			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))
		end)

		it("never raises, whatever goes wrong while saving, and logs it", function()
			doc_settings.flush_error = "disk full"

			assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { description = "A desert planet." }))

			assert.is_true(require("logger").logged("warn", "could not save the catalog metadata"))
		end)

		describe("with the series and language of the catalog", function()
			local CATALOG_META = { series = "Dune Chronicles", series_index = "3", language = "en" }

			it("saves what the book lacks, the index as a number as KOReader keeps it", function()
				assert.is_true(DownloadManager.saveCatalogMetadata(FILE, CATALOG_META))

				assert.same({ series = "Dune Chronicles", series_index = 3, language = "en" },
					doc_settings.saved[FILE].custom_props)
			end)

			it("keeps a fractional index", function()
				assert.is_true(DownloadManager.saveCatalogMetadata(FILE, { series = "Dune", series_index = "2.5" }))

				assert.equals(2.5, doc_settings.saved[FILE].custom_props.series_index)
			end)

			it("saves the series without an index that is not a plain number", function()
				for _, index in ipairs({ "IV", "0x10", "1e3", "-2", "nan", "3.", 7 }) do
					doc_settings.saved = {}

					assert.is_true(DownloadManager.saveCatalogMetadata(FILE, { series = "Dune", series_index = index }))

					local expected = index == 7 and 7 or nil
					assert.equals(expected, doc_settings.saved[FILE].custom_props.series_index, tostring(index))
					assert.equals("Dune", doc_settings.saved[FILE].custom_props.series)
				end
			end)

			it("keeps the series and language the book carries", function()
				props.series, props.series_index, props.language = "Children of Dune", 2, "fr"

				assert.is_false(DownloadManager.saveCatalogMetadata(FILE, CATALOG_META))

				assert.same({}, doc_settings.saved)
			end)

			it("adds only the index to a book of the same series that has none", function()
				props.series = "dune chronicles "

				assert.is_true(DownloadManager.saveCatalogMetadata(FILE, { series = "Dune Chronicles", series_index = "3" }))

				assert.same({ series_index = 3 }, doc_settings.saved[FILE].custom_props)
			end)

			it("never gives a book of another series the catalog's index", function()
				props.series = "Children of Dune"

				assert.is_false(DownloadManager.saveCatalogMetadata(FILE, { series = "Dune Chronicles", series_index = "3" }))
			end)

			it("fills each blank field on its own", function()
				props.description, props.language = "Written by the publisher.", "  "

				assert.is_true(DownloadManager.saveCatalogMetadata(FILE, {
					description = "A desert planet.", series = "Dune Chronicles", language = "en",
				}))

				assert.same({ series = "Dune Chronicles", language = "en" }, doc_settings.saved[FILE].custom_props)
			end)

			it("leaves a book with custom metadata of its own alone", function()
				doc_settings.has_custom_metadata[FILE] = true

				assert.is_false(DownloadManager.saveCatalogMetadata(FILE, CATALOG_META))
			end)
		end)
	end)

	describe("downloadFile", function()
		it("reports invalid URLs before opening the destination or making a request", function()
			local target = dir .. "/untouched.epub"
			fs.write(target, "keep this file")

			local invalid = { n = 4, nil, "", "http:", "http://" }
			for index = 1, invalid.n do
				assert.is_false(DownloadManager.downloadFile(new_browser(), target, invalid[index]))
				assert.equals("keep this file", fs.read(target))
				assert.equals("Invalid download URL.", ui:last().text)
			end

			assert.same({}, http.requests)
		end)

		local browser, target

		before_each(function()
			browser = new_browser()
			target = dir .. "/Dune.epub"
		end)

		it("saves the response in the file and reports success", function()
			http:on(URL, { code = 200, body = BODY })

			local ok = DownloadManager.downloadFile(browser, target, URL)

			assert.is_true(ok)
			assert.equals(BODY, fs.read(target))
			assert.same({}, ui:texts())
		end)

		it("calls back with the path of the file", function()
			http:on(URL, { code = 200, body = BODY })
			local arrived

			DownloadManager.downloadFile(browser, target, URL, nil, nil, function(path)
				arrived = path
			end)

			assert.equals(target, arrived)
		end)

		it("asks for an uncompressed body and sends the credentials", function()
			http:on(URL, { code = 200, body = BODY })

			DownloadManager.downloadFile(browser, target, URL, "reader", "s3cret")

			local request = http.requests[1]
			assert.equals("identity", request.headers["Accept-Encoding"])
			assert.equals("reader", request.user)
			assert.equals("s3cret", request.password)
		end)

		it("sends the custom headers of the catalog", function()
			HttpClient.setCatalogs({
				{ url = HOST .. "/opds", headers = { { name = "X-Api-Key", value = "abc" } } },
			})
			http:on(URL, { code = 200, body = BODY })

			DownloadManager.downloadFile(browser, target, URL)

			assert.equals("abc", http.requests[1].headers["X-Api-Key"])
		end)

		it("uses the timeouts meant for files and resets them afterwards", function()
			local seen
			http:on(URL, function()
				seen = { block = socketutil.block_timeout, total = socketutil.total_timeout }
				return { code = 200, body = BODY }
			end)

			DownloadManager.downloadFile(browser, target, URL)

			assert.same({ block = socketutil.FILE_BLOCK_TIMEOUT, total = socketutil.FILE_TOTAL_TIMEOUT }, seen)
			assert.equals(socketutil.DEFAULT_BLOCK_TIMEOUT, socketutil.block_timeout)
		end)

		it("refuses an address that is not http or https, without a request", function()
			local ok = DownloadManager.downloadFile(browser, target, "ftp://library.example.org/dune.epub")

			assert.is_false(ok)
			assert.same({ "Invalid protocol:\nftp" }, ui:texts())
			assert.same({}, http.requests)
			assert.is_nil(fs.read(target))
		end)

		it("deletes the file and says why when the server refuses", function()
			http:on(URL, { code = 404, status = "HTTP/1.1 404 Not Found", body = "<html>gone</html>" })
			local arrived = false

			local ok = DownloadManager.downloadFile(browser, target, URL, nil, nil, function()
				arrived = true
			end)

			assert.is_false(ok)
			assert.is_false(arrived)
			assert.same({ "Could not save file to:\n" .. target .. "\nHTTP/1.1 404 Not Found" }, ui:texts())
			assert.is_false(fs.exists(target))
		end)

		it("shows what the network said when there was no response", function()
			http:on(URL, { error = "connection refused" })

			local ok = DownloadManager.downloadFile(browser, target, URL)

			assert.is_false(ok)
			assert.same({ "Could not save file to:\n" .. target .. "\nconnection refused" }, ui:texts())
			assert.is_false(fs.exists(target))
		end)

		describe("redirects", function()
			local MIRROR = "https://mirror.example.net/dune.epub"

			it("saves the book from the address a redirect leads to, not what the redirect said", function()
				http:on(URL, { code = 302, headers = { Location = MIRROR }, body = "<html>moved</html>" })
				http:on(MIRROR, { code = 200, body = BODY })

				local ok = DownloadManager.downloadFile(browser, target, URL)

				assert.is_true(ok)
				assert.equals(BODY, fs.read(target))
				assert.same({}, ui:texts())
			end)

			it("follows a permanent redirect (308), which LuaSocket leaves alone", function()
				http:on(URL, { code = 308, headers = { Location = MIRROR } })
				http:on(MIRROR, { code = 200, body = BODY })

				assert.is_true(DownloadManager.downloadFile(browser, target, URL))
				assert.equals(BODY, fs.read(target))
			end)

			it("sends the credentials again when the redirect stays on the same server", function()
				http:on(URL, { code = 301, headers = { Location = "/files/dune.epub" } })
				http:on(HOST .. "/files/dune.epub", { code = 200, body = BODY })

				DownloadManager.downloadFile(browser, target, URL, "reader", "s3cret")

				assert.equals(HOST .. "/files/dune.epub", http.requests[2].url)
				assert.equals("reader", http.requests[2].user)
				assert.equals("s3cret", http.requests[2].password)
			end)

			it("keeps the credentials away from another server", function()
				http:on(URL, { code = 302, headers = { Location = MIRROR } })
				http:on(MIRROR, { code = 200, body = BODY })

				DownloadManager.downloadFile(browser, target, URL, "reader", "s3cret")

				assert.equals("reader", http.requests[1].user)
				assert.is_nil(http.requests[2].user)
				assert.is_nil(http.requests[2].password)
			end)

			it("keeps the custom headers of a catalog away from another server", function()
				HttpClient.setCatalogs({
					{ url = CATALOG, headers = { { name = "X-Api-Key", value = "abc" } } },
				})
				http:on(URL, { code = 302, headers = { Location = MIRROR } })
				http:on(MIRROR, { code = 200, body = BODY })

				DownloadManager.downloadFile(browser, target, URL)

				assert.equals("abc", http.requests[1].headers["X-Api-Key"])
				assert.is_nil(http.requests[2].headers["X-Api-Key"])
				assert.equals("identity", http.requests[2].headers["Accept-Encoding"])
			end)

			it("deletes the file and says why when the address a redirect leads to refuses", function()
				http:on(URL, { code = 302, headers = { Location = MIRROR } })
				http:on(MIRROR, { code = 404, status = "HTTP/1.1 404 Not Found", body = "<html>gone</html>" })

				local ok = DownloadManager.downloadFile(browser, target, URL)

				assert.is_false(ok)
				assert.same({ "Could not save file to:\n" .. target .. "\nHTTP/1.1 404 Not Found" }, ui:texts())
				assert.is_false(fs.exists(target))
			end)

			it("fails cleanly when the file cannot be written again for the next address", function()
				http:on(URL, function()
					-- The path turns into a folder while the first answer is on its way
					os.remove(target)
					assert(lfs.mkdir(target))
					return { code = 302, headers = { Location = MIRROR } }
				end)
				http:on(MIRROR, { code = 200, body = BODY })

				local ok = DownloadManager.downloadFile(browser, target, URL)

				assert.is_false(ok)
				assert.truthy(ui:last().text:find("Could not save file to:", 1, true))
				assert.equals(1, #http.requests)
			end)
		end)

		it("refuses a redirect from https to http, and deletes the file", function()
			http:on(URL, { code = 302, headers = { Location = "http://mirror.example.net/dune.epub" } })

			local ok = DownloadManager.downloadFile(browser, target, URL)

			assert.is_false(ok)
			local widget = ui:last()
			assert.equals("notice-warning", widget.icon)
			assert.truthy(widget.text:find("Insecure HTTPS → HTTP downgrade", 1, true))
			assert.truthy(widget.text:find("'" .. URL .. "'", 1, true))
			assert.truthy(widget.text:find("'http://mirror.example.net/dune.epub'", 1, true))
			assert.is_false(fs.exists(target))
		end)

		it("takes a redirect on plain http that never ends for an ordinary failure", function()
			local plain = "http://library.example.org/download/dune.epub"
			http:on(plain, { code = 302, headers = { Location = plain } })

			local ok = DownloadManager.downloadFile(browser, target, plain)

			assert.is_false(ok)
			assert.truthy(ui:last().text:find("Could not save file to:", 1, true))
			assert.is_nil(ui:last().icon)
		end)

		it("survives a redirect without a Location header", function()
			http:on(URL, { code = 302, status = "HTTP/1.1 302 Found" })

			local ok = DownloadManager.downloadFile(browser, target, URL)

			assert.is_false(ok)
			assert.same({ "Could not save file to:\n" .. target .. "\nHTTP/1.1 302 Found" }, ui:texts())
			assert.is_false(fs.exists(target))
		end)

		it("fails without a request when the file can't be created", function()
			http:on(URL, { code = 200, body = BODY })
			local missing = dir .. "/no/such/folder/Dune.epub"
			local arrived = false

			local ok = DownloadManager.downloadFile(browser, missing, URL, nil, nil, function()
				arrived = true
			end)

			assert.is_false(ok)
			assert.is_false(arrived)
			assert.same({}, http.requests)
			assert.same({ "Could not save file to:\n" .. missing .. "\nNo such file or directory" }, ui:texts())
		end)

		describe("into download subfolders", function()
			before_each(function()
				http:on(URL, { code = 200, body = BODY })
			end)

			it("makes the folders of a book under the download folder", function()
				reader_settings.download_dir = dir
				local routed = dir .. "/Frank Herbert/Dune Chronicles/Dune.epub"

				assert.is_true(DownloadManager.downloadFile(browser, routed, URL))

				assert.equals(BODY, fs.read(routed))
			end)

			it("makes them under the sync folder, which a sync download is not told about", function()
				fs.mkdirs(dir .. "/sync")
				browser.settings.sync_dir = dir .. "/sync"
				local routed = dir .. "/sync/Frank Herbert/Dune.epub"

				assert.is_true(DownloadManager.downloadFile(browser, routed, URL))

				assert.equals(BODY, fs.read(routed))
			end)

			it("never makes the download folder itself, which may be a card that is not there", function()
				reader_settings.download_dir = dir .. "/card"
				local routed = dir .. "/card/Frank Herbert/Dune.epub"

				assert.is_false(DownloadManager.downloadFile(browser, routed, URL))

				assert.is_false(fs.exists(dir .. "/card"))
				assert.same({}, http.requests)
				assert.same({ "Could not save file to:\n" .. routed .. "\nNo such file or directory" }, ui:texts())
			end)

			it("makes them under the folder a queued book was meant for, after the download folder changed", function()
				fs.mkdirs(dir .. "/old")
				fs.mkdirs(dir .. "/new")
				reader_settings.download_dir = dir .. "/new"
				local routed = dir .. "/old/Frank Herbert/Dune.epub"

				assert.is_true(DownloadManager.downloadFile(browser, routed, URL, nil, nil, nil,
					{ base_dir = dir .. "/old" }))

				assert.equals(BODY, fs.read(routed))
			end)

			it("makes none when the folder a queued book was meant for is gone", function()
				fs.mkdirs(dir .. "/new")
				reader_settings.download_dir = dir .. "/new"
				local routed = dir .. "/card/Frank Herbert/Dune.epub"

				assert.is_false(DownloadManager.downloadFile(browser, routed, URL, nil, nil, nil,
					{ base_dir = dir .. "/card" }))

				assert.is_false(fs.exists(dir .. "/card"))
				assert.same({}, http.requests)
			end)

			it("makes no folder outside the download folder", function()
				fs.mkdirs(dir .. "/books")
				reader_settings.download_dir = dir .. "/books"
				local elsewhere = dir .. "/elsewhere/Dune.epub"

				assert.is_false(DownloadManager.downloadFile(browser, elsewhere, URL))

				assert.is_false(fs.exists(dir .. "/elsewhere"))
				assert.same({}, http.requests)
			end)

			it("says why, without a request, when a folder can't be made", function()
				reader_settings.download_dir = dir
				fs.write(dir .. "/Frank Herbert", "a file where the folder would go")
				local routed = dir .. "/Frank Herbert/Dune Chronicles/Dune.epub"

				assert.is_false(DownloadManager.downloadFile(browser, routed, URL))

				assert.same({}, http.requests)
				local text = ui:texts()[1]
				assert.equals("Could not create folder:\n" .. dir .. "/Frank Herbert/Dune Chronicles\n",
					text:sub(1, #("Could not create folder:\n" .. dir .. "/Frank Herbert/Dune Chronicles\n")))
				assert.equals("a file where the folder would go", fs.read(dir .. "/Frank Herbert"))
			end)
		end)

		describe("with a description from the catalog", function()
			before_each(function()
				registry.open_document = function()
					return book_document({ title = "Dune" })
				end
				http:on(URL, { code = 200, body = BODY })
			end)

			it("saves it with the book", function()
				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { description = "A desert planet." })

				assert.same({ description = "A desert planet." }, doc_settings.saved[target].custom_props)
			end)

			it("saves the series and language of the catalog with it", function()
				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, {
					description = "A desert planet.",
					metadata = { series = "Dune Chronicles", series_index = "1", language = "en" },
				})

				assert.same({ description = "A desert planet.", series = "Dune Chronicles", series_index = 1, language = "en" },
					doc_settings.saved[target].custom_props)
			end)

			it("saves the series and language without a description", function()
				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { metadata = { language = "en" } })

				assert.same({ language = "en" }, doc_settings.saved[target].custom_props)
			end)

			it("saves none of the catalog's metadata when the setting is off", function()
				browser.settings.save_book_description = false

				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, {
					description = "A desert planet.", metadata = { series = "Dune Chronicles" },
				})

				assert.same({}, doc_settings.saved)
			end)

			it("does not when the setting is off", function()
				browser.settings.save_book_description = false

				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { description = "A desert planet." })

				assert.same({}, doc_settings.saved)
			end)

			it("does when the browser has no settings", function()
				browser.settings = nil

				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { description = "A desert planet." })

				assert.is_not_nil(doc_settings.saved[target])
			end)

			it("does not when the download failed", function()
				http.routes = {}
				http:on(URL, { code = 404 })

				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { description = "A desert planet." })

				assert.same({}, doc_settings.saved)
			end)

			it("still succeeds when saving it fails", function()
				doc_settings.flush_error = "disk full"

				local ok = DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { description = "A desert planet." })

				assert.is_true(ok)
				assert.equals(BODY, fs.read(target))
			end)
		end)

		describe("into a partial file", function()
			it("moves the book into place only once all of it arrived", function()
				local partial_seen
				http:on(URL, function()
					partial_seen = fs.exists(target .. ".part") and not fs.exists(target)
					return { code = 200, body = BODY }
				end)

				assert.is_true(DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { partial = true }))

				assert.is_true(partial_seen)
				assert.equals(BODY, fs.read(target))
				assert.is_false(fs.exists(target .. ".part"))
			end)

			it("replaces the copy on the device when the new one is complete", function()
				assert(fs.write(target, "old copy"))
				http:on(URL, { code = 200, body = BODY })

				assert.is_true(DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { partial = true }))

				assert.equals(BODY, fs.read(target))
			end)

			it("keeps the copy on the device when the new one fails", function()
				assert(fs.write(target, "old copy"))
				http:on(URL, { code = 500, status = "HTTP/1.1 500 Internal Server Error" })

				assert.is_false(DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { partial = true }))

				assert.equals("old copy", fs.read(target))
				assert.is_false(fs.exists(target .. ".part"))
			end)

			it("writes to the partial file it is given, also after a redirect", function()
				local MIRROR = "https://mirror.example.net/dune.epub"
				local partial = dir .. "/download.part"
				http:on(URL, { code = 302, headers = { Location = MIRROR }, body = "<html>moved</html>" })
				http:on(MIRROR, function()
					assert.equals("", fs.read(partial))
					return { code = 200, body = BODY }
				end)

				assert.is_true(DownloadManager.downloadFile(browser, target, URL, nil, nil, nil, { partial = partial }))

				assert.equals(BODY, fs.read(target))
				assert.is_false(fs.exists(partial))
			end)

			it("saves the catalog's description in the book once it is in place", function()
				http:on(URL, { code = 200, body = BODY })
				local opened
				registry.open_document = function(file)
					opened = file
					return book_document({ title = "Dune" })
				end

				DownloadManager.downloadFile(browser, target, URL, nil, nil, nil,
					{ partial = true, description = "A desert planet." })

				assert.equals(target, opened)
				assert.same({ description = "A desert planet." }, doc_settings.saved[target].custom_props)
			end)
		end)
	end)

	describe("checkDownloadFile", function()
		local browser, target

		before_each(function()
			browser = new_browser()
			target = dir .. "/Dune.epub"
			http:on(URL, { code = 200, body = BODY })
		end)

		it("tells the user and starts the download a moment later", function()
			local arrived
			DownloadManager.checkDownloadFile(browser, target, URL, "reader", "s3cret", function(path)
				arrived = path
			end)

			assert.same({}, http.requests)
			assert.equals(Constants.UI_TIMING.DOWNLOAD_SCHEDULE_DELAY, ui.scheduled[1].seconds)
			assert.equals("Downloading…", ui:last().text)
			assert.equals(Constants.UI_TIMING.NOTIFICATION_TIMEOUT, ui:last().timeout)

			ui:run_scheduled()

			assert.equals(BODY, fs.read(target))
			assert.equals(target, arrived)
			assert.equals("reader", http.requests[1].user)
		end)

		it("hands the description on to the download", function()
			registry.open_document = function()
				return book_document({ title = "Dune" })
			end

			DownloadManager.checkDownloadFile(browser, target, URL, nil, nil, nil, { description = "A desert planet." })
			ui:run_scheduled()

			assert.same({ description = "A desert planet." }, doc_settings.saved[target].custom_props)
		end)

		it("hands the series and language on to the download", function()
			registry.open_document = function()
				return book_document({ title = "Dune" })
			end

			DownloadManager.checkDownloadFile(browser, target, URL, nil, nil, nil, { metadata = { series = "Dune" } })
			ui:run_scheduled()

			assert.same({ series = "Dune" }, doc_settings.saved[target].custom_props)
		end)

		it("captures credential provenance before a delayed download and later catalog navigation", function()
			browser.root_catalog_url = "https://source.example/opds"
			DownloadManager.checkDownloadFile(browser, target, URL, "reader", "secret")
			browser.root_catalog_url = CATALOG
			ui:run_scheduled()
			assert.equals(BODY, fs.read(target))
			assert.is_nil(http.requests[1].user)
			assert.is_nil(http.requests[1].password)
		end)

		it("asks before it overwrites a file that exists", function()
			fs.write(target, "old copy")

			DownloadManager.checkDownloadFile(browser, target, URL)

			local widget = ui:last()
			assert.equals("ConfirmBox", widget.kind)
			assert.equals("The file " .. target .. " already exists. Do you want to overwrite it?", widget.text)
			assert.equals("Overwrite", widget.ok_text)
			assert.same({}, ui.scheduled)

			widget.ok_callback()
			ui:run_scheduled()

			assert.equals(BODY, fs.read(target))
		end)

		it("leaves the file alone when the user does not confirm", function()
			fs.write(target, "old copy")

			DownloadManager.checkDownloadFile(browser, target, URL)
			ui:run_scheduled()

			assert.equals("old copy", fs.read(target))
			assert.same({}, http.requests)
		end)
	end)

	describe("downloadDownloadList", function()
		local browser

		before_each(function()
			browser = new_browser()
		end)

		it("downloads the queue, takes the books that arrived off it and says how many", function()
			browser.downloads = { entry("a.epub"), entry("b.epub") }
			local a, b = browser.downloads[1], browser.downloads[2]

			local count = DownloadManager.downloadDownloadList(browser)

			assert.equals(2, count)
			assert.same({}, browser.downloads)
			assert.equals("contents of a.epub", fs.read(a.file))
			assert.equals("contents of b.epub", fs.read(b.file))
			assert.same({ PROGRESS, "2 books downloaded" }, ui:texts())
			assert.equals(ui.shown[1], ui.closed[1])
			assert.is_true(browser.download_list_updated)
			assert.equals(1, browser.updates)
			assert.equals(1, state.dirty)
		end)

		it("says 'book' for a single one", function()
			browser.downloads = { entry("a.epub") }

			DownloadManager.downloadDownloadList(browser)

			assert.equals("1 book downloaded", ui:last().text)
		end)

		it("keeps the books that failed in the queue", function()
			local failing = entry("b.epub", { code = 404 })
			browser.downloads = { entry("a.epub"), failing }

			local count = DownloadManager.downloadDownloadList(browser)

			assert.equals(1, count)
			assert.same({ failing }, browser.downloads)
		end)

		it("says nothing and leaves the state alone when nothing arrived", function()
			browser.downloads = { entry("a.epub", { code = 500 }) }

			local count = DownloadManager.downloadDownloadList(browser)

			assert.equals(0, count)
			assert.same({ PROGRESS }, ui:texts())
			assert.equals(0, state.dirty)
			assert.equals(0, browser.updates)
			assert.is_nil(browser.download_list_updated)
		end)

		it("downloads each book with its own credentials and description", function()
			registry.open_document = function()
				return book_document({ title = "Dune" })
			end
			local a = entry("a.epub", nil, {
				username = "ann", password = "secret", info = "About A", basic_auth_origin = HOST,
			})
			browser.downloads = { a, entry("b.epub", nil, {
				username = "bob", password = "pw", basic_auth_origin = HOST,
			}) }
			browser.root_catalog_url = "https://elsewhere.example/opds"

			DownloadManager.downloadDownloadList(browser)

			assert.equals("ann", http:requests_to(a.url)[1].user)
			assert.equals("secret", http:requests_to(a.url)[1].password)
			assert.equals("bob", http.requests[2].user)
			assert.equals("pw", http.requests[2].password)
			assert.same({ description = "About A" }, doc_settings.saved[a.file].custom_props)
			assert.is_nil(doc_settings.saved[dir .. "/b.epub"])
		end)

		it("saves the series and language each queued book was added with", function()
			registry.open_document = function()
				return book_document({ title = "Dune" })
			end
			local a = entry("a.epub", nil, {
				info = "About A", metadata = { series = "Dune", series_index = "2" }, basic_auth_origin = HOST,
			})
			browser.downloads = { a }

			DownloadManager.downloadDownloadList(browser)

			assert.same({ description = "About A", series = "Dune", series_index = 2 },
				doc_settings.saved[a.file].custom_props)
		end)

		it("withholds unproven legacy credentials and explains how to restore authenticated downloads", function()
			local legacy = entry("legacy.epub", { code = 401 }, { username = "reader", password = "secret" })
			browser.downloads = { legacy }
			assert.equals(0, DownloadManager.downloadDownloadList(browser))
			assert.is_nil(http.requests[1].user)
			assert.is_nil(http.requests[1].password)
			assert.same({ legacy }, browser.downloads)
			assert.matches("no saved catalog origin", ui:texts()[1], 1, true)
		end)

		it("downloads a book into its subfolders after the download folder changed", function()
			fs.mkdirs(dir .. "/old")
			reader_settings.download_dir = dir .. "/old"
			local queued = entry("a.epub", nil, { file = dir .. "/old/Frank Herbert/a.epub" })
			DownloadManager.addToDownloadQueue(browser, queued)
			fs.mkdirs(dir .. "/new")
			reader_settings.download_dir = dir .. "/new"

			assert.equals(1, DownloadManager.downloadDownloadList(browser))

			assert.equals("contents of a.epub", fs.read(dir .. "/old/Frank Herbert/a.epub"))
		end)

		it("retains a queued book's origin after the browser switches to its foreign download host", function()
			local queued = entry("foreign.epub", nil, { username = "reader", password = "secret" })
			browser.root_catalog_url = "https://source.example/opds?apiKey=example"
			DownloadManager.addToDownloadQueue(browser, queued)
			assert.equals("https://source.example:443", queued.basic_auth_origin)
			browser.root_catalog_url = CATALOG
			assert.equals(1, DownloadManager.downloadDownloadList(browser))
			assert.is_nil(http.requests[1].user)
			assert.is_nil(http.requests[1].password)
		end)

		describe("when the user cancels", function()
			before_each(function()
				ui.interrupted = true
			end)

			it("takes the books that reached the disk off the queue", function()
				local missing = entry("b.epub", { code = 404 })
				browser.downloads = { entry("a.epub"), missing }

				local count = DownloadManager.downloadDownloadList(browser)

				assert.equals(1, count)
				assert.same({ missing }, browser.downloads)
				assert.same({}, ui.closed)
			end)

			it("deletes a half-written file and keeps the book queued", function()
				local partial = entry("a.epub", { code = 200, body = "" })
				browser.downloads = { partial }

				local count = DownloadManager.downloadDownloadList(browser)

				assert.equals(0, count)
				assert.same({ partial }, browser.downloads)
				assert.is_false(fs.exists(partial.file))
			end)
		end)
	end)

	describe("downloadPendingSyncs", function()
		local browser

		local function toasts()
			local texts = ui:texts()
			assert.equals(PROGRESS, table.remove(texts, 1))
			return texts
		end

		before_each(function()
			browser = new_browser({ sync = true })
		end)

		it("downloads what is pending for the catalogs being synced", function()
			local list = { entry("a.epub"), entry("b.epub") }
			local a, b = list[1], list[2]

			local duplicates = DownloadManager.downloadPendingSyncs(browser, list)

			assert.same({}, duplicates)
			assert.same({}, list)
			assert.equals("contents of a.epub", fs.read(a.file))
			assert.equals("contents of b.epub", fs.read(b.file))
			assert.same({ "2 books downloaded" }, toasts())
			assert.equals(1, state.dirty)
		end)

		it("uses each sync entry's recorded catalog URL, not the currently displayed catalog", function()
			local other = "https://source.example/opds"
			browser.root_catalog_url = other
			browser.sync_server_list[other] = true
			local list = {
				entry("same.epub", nil, { username = "reader", password = "secret" }),
				entry("foreign.epub", nil, { username = "reader", password = "secret", catalog = other }),
			}
			DownloadManager.downloadPendingSyncs(browser, list)
			assert.equals("reader", http.requests[1].user)
			assert.equals("secret", http.requests[1].password)
			assert.is_nil(http.requests[2].user)
			assert.is_nil(http.requests[2].password)
			assert.same({}, list)
		end)

		it("makes the subfolders under the sync folder the books were found for, after it changed", function()
			fs.mkdirs(dir .. "/old sync")
			fs.mkdirs(dir .. "/new sync")
			browser.settings.sync_dir = dir .. "/new sync"
			local list = { entry("a.epub", nil, {
				file = dir .. "/old sync/Frank Herbert/a.epub", base_dir = dir .. "/old sync",
			}) }

			DownloadManager.downloadPendingSyncs(browser, list)

			assert.same({}, list)
			assert.equals("contents of a.epub", fs.read(dir .. "/old sync/Frank Herbert/a.epub"))
		end)

		it("leaves books of other catalogs pending", function()
			local other = entry("a.epub", nil, { catalog = "https://elsewhere.example.net/opds" })
			local list = { other }

			DownloadManager.downloadPendingSyncs(browser, list)

			assert.same({ other }, list)
			assert.same({}, http.requests)
			assert.same({}, toasts())
		end)

		it("hands back the books already on the device instead of downloading them", function()
			local mine = entry("a.epub")
			fs.write(mine.file, "my copy")
			local list = { mine, entry("b.epub") }

			local duplicates = DownloadManager.downloadPendingSyncs(browser, list)

			assert.same({ mine }, duplicates)
			assert.equals("my copy", fs.read(mine.file))
			assert.same({}, http:requests_to(mine.url))
			-- The sync manager puts the duplicates back on the list if the user chooses to download them
			assert.same({}, list)
		end)

		it("downloads over the books on the device when forced", function()
			local mine = entry("a.epub")
			fs.write(mine.file, "my copy")
			browser.sync_force = true

			local duplicates = DownloadManager.downloadPendingSyncs(browser, { mine })

			assert.same({}, duplicates)
			assert.equals("contents of a.epub", fs.read(mine.file))
		end)

		it("counts the books it downloaded, not the ones that were already there", function()
			local list = { entry("a.epub"), entry("b.epub"), entry("c.epub"), entry("old-1.epub"), entry("old-2.epub") }
			for _, name in ipairs({ "old-1.epub", "old-2.epub" }) do
				age(fs.write(dir .. "/" .. name, "mine"), 86400)
			end

			DownloadManager.downloadPendingSyncs(browser, list)

			assert.same({ "3 books downloaded" }, toasts())
		end)

		it("does not count a book that was already there, even when its file is recent", function()
			local list = { entry("a.epub"), entry("b.epub"), entry("old.epub"), entry("recent.epub") }
			age(fs.write(dir .. "/old.epub", "mine"), 86400)
			fs.write(dir .. "/recent.epub", "mine")

			DownloadManager.downloadPendingSyncs(browser, list)

			assert.same({ "2 books downloaded" }, toasts())
		end)

		it("says nothing when every book was already there", function()
			local list = { entry("a.epub"), entry("b.epub") }
			fs.write(dir .. "/a.epub", "mine")
			fs.write(dir .. "/b.epub", "mine")

			local duplicates = DownloadManager.downloadPendingSyncs(browser, list)

			assert.equals(2, #duplicates)
			assert.same({}, toasts())
		end)

		it("lets the notice time out when there are duplicates to ask about, so it does not cover the question", function()
			local list = { entry("a.epub"), entry("b.epub") }
			fs.write(dir .. "/b.epub", "mine")

			DownloadManager.downloadPendingSyncs(browser, list)

			assert.equals(Constants.UI_TIMING.DUPLICATE_NOTIFICATION_TIMEOUT, ui:last().timeout)
		end)

		it("keeps the notice until it is dismissed when there are none", function()
			DownloadManager.downloadPendingSyncs(browser, { entry("a.epub") })

			assert.is_nil(ui:last().timeout)
		end)

		it("passes each book's credentials and description on", function()
			registry.open_document = function()
				return book_document({ title = "Dune" })
			end
			local a = entry("a.epub", nil, { username = "ann", password = "secret", info = "About A" })

			DownloadManager.downloadPendingSyncs(browser, { a })

			assert.equals("ann", http.requests[1].user)
			assert.same({ description = "About A" }, doc_settings.saved[a.file].custom_props)
		end)

		it("saves the series and language of each synchronized book", function()
			registry.open_document = function()
				return book_document({ title = "Dune" })
			end
			local a = entry("a.epub", nil, { metadata = { language = "de" } })

			DownloadManager.downloadPendingSyncs(browser, { a })

			assert.same({ language = "de" }, doc_settings.saved[a.file].custom_props)
		end)

		describe("when the user cancels", function()
			before_each(function()
				ui.interrupted = true
			end)

			it("takes the books that reached the disk off the list and counts the new ones", function()
				local list = { entry("a.epub"), entry("b.epub", { code = 404 }), entry("old.epub") }
				age(fs.write(dir .. "/old.epub", "mine"), 86400)

				local duplicates = DownloadManager.downloadPendingSyncs(browser, list)

				assert.is_nil(duplicates)
				assert.equals(1, #list)
				assert.equals(dir .. "/b.epub", list[1].file)
				assert.same({ "1 book downloaded" }, toasts())
				assert.same({}, ui.closed)
			end)

			it("deletes a half-written file and keeps the book pending", function()
				local partial = entry("a.epub", { code = 200, body = "" })
				local list = { partial }

				DownloadManager.downloadPendingSyncs(browser, list)

				assert.same({ partial }, list)
				assert.is_false(fs.exists(partial.file))
			end)
		end)
	end)

	describe("the ledger of downloaded books", function()
		local LocalLibrary, ledger, refreshed

		local function browser_with_refresh(fields)
			local browser = new_browser(fields)
			function browser:refreshDownloaded()
				refreshed = refreshed + 1
			end
			return browser
		end

		before_each(function()
			LocalLibrary = require("services.local_library_index")
			ledger = dir .. "/opdsplus_library.lua"
			LocalLibrary.open(ledger)
			refreshed = 0
		end)

		it("records a downloaded book under its link and its id in the catalog, and refreshes the page", function()
			http:on(URL, { code = 200, body = BODY })
			local path = dir .. "/Dune.epub"

			assert.is_true(DownloadManager.downloadFile(browser_with_refresh(), path, URL, nil, nil, nil,
				{ library_id = "id of dune" }))

			assert.equals(path, LocalLibrary.find(nil, { URL }))
			assert.equals(path, LocalLibrary.find("id of dune"))
			assert.equals(1, refreshed)
		end)

		it("records nothing and refreshes nothing when the download fails", function()
			http:on(URL, { code = 404, status = "HTTP/1.1 404 Not Found" })

			DownloadManager.downloadFile(browser_with_refresh(), dir .. "/Dune.epub", URL, nil, nil, nil,
				{ library_id = "id of dune" })

			assert.is_nil(LocalLibrary.find("id of dune", { URL }))
			assert.equals(0, refreshed)
		end)

		it("leaves recording to KOReader itself for a download made in a subprocess", function()
			http:on(URL, { code = 200, body = BODY })

			DownloadManager.downloadFile(browser_with_refresh(), dir .. "/Dune.epub", URL, nil, nil, nil,
				{ library_id = "id of dune", record = false })

			assert.is_nil(LocalLibrary.find("id of dune", { URL }))
			assert.equals(0, refreshed)
		end)

		-- Interrupted, so that only what KOReader finds on disk after the subprocess counts: the subprocess
		-- can't change the ledger of the process that shows the catalog.
		it("records the books of the queue that arrived, saves the ledger and refreshes the page", function()
			local browser = browser_with_refresh()
			browser.downloads = {
				entry("a.epub", nil, { library_id = "id of a" }),
				entry("b.epub", { code = 500, status = "HTTP/1.1 500 Internal Server Error" }, { library_id = "id of b" }),
			}
			local a = browser.downloads[1]
			ui.interrupted = true

			DownloadManager.downloadDownloadList(browser)

			assert.equals(a.file, LocalLibrary.find("id of a"))
			assert.equals(a.file, LocalLibrary.find(nil, { a.url }))
			assert.is_nil(LocalLibrary.find("id of b"))
			assert.is_true(fs.exists(ledger))
			assert.equals(1, refreshed)
		end)

		it("records the synchronized books, also the ones that were on the device already", function()
			local browser = browser_with_refresh({ sync = true })
			local there = entry("there.epub", nil, { library_id = "id of there" })
			assert(fs.write(there.file, "already here"))
			local list = { entry("a.epub", nil, { library_id = "id of a" }), there }
			ui.interrupted = true

			DownloadManager.downloadPendingSyncs(browser, list)

			assert.equals(dir .. "/a.epub", LocalLibrary.find("id of a"))
			assert.equals(there.file, LocalLibrary.find("id of there"))
			assert.is_true(fs.exists(ledger))
			assert.equals(1, refreshed)
		end)
	end)

	describe("findDownloaded", function()
		local LocalLibrary, browser, names

		local function book(fields)
			local item = {
				id = "urn:uuid:dune",
				title = "Dune",
				author = "Frank Herbert",
				acquisitions = { { href = URL, type = "application/epub+zip" } },
			}
			for key, value in pairs(fields or {}) do
				item[key] = value
			end
			return item
		end

		-- Where the browser would save the book now: what a download of it gives
		local function predicted(item, fields)
			local name = item.author .. " - " .. item.title
			return DownloadManager.getLocalDownloadPath(new_browser(fields or { settings = browser.settings }),
				name, "epub", URL, item)
		end

		local function put(path)
			assert(fs.mkdirs(path:match("^(.*)/[^/]*$")))
			assert(fs.write(path, BODY))
			return path
		end

		before_each(function()
			LocalLibrary = require("services.local_library_index")
			reader_settings.download_dir = dir .. "/books"
			assert(fs.mkdirs(dir .. "/books"))
			names = 0
			browser = new_browser({
				root_catalog_title = "Library",
				getFileName = function(self, item)
					names = names + 1
					if self.root_catalog_raw_names then
						return nil
					end
					return item.author .. " - " .. item.title
				end,
			})
		end)

		it("finds a book the plugin downloaded, wherever it put it", function()
			LocalLibrary.open(dir .. "/opdsplus_library.lua")
			local path = put(dir .. "/elsewhere/renamed.epub")
			LocalLibrary.record(path, URL)

			assert.equals(path, DownloadManager.findDownloaded(browser, book()))
		end)

		it("finds a book by its id in the catalog after its link changed", function()
			LocalLibrary.open(dir .. "/opdsplus_library.lua")
			local path = put(dir .. "/elsewhere/renamed.epub")
			LocalLibrary.record(path, HOST .. "/old/link.epub", DownloadManager.bookId(browser, book()))

			assert.equals(path, DownloadManager.findDownloaded(browser, book()))
		end)

		it("finds a book at the path a download would give it", function()
			local path = put(predicted(book()))

			assert.equals(path, DownloadManager.findDownloaded(browser, book()))
			assert.is_nil(DownloadManager.findDownloaded(browser, book({ title = "Children of Dune" })))
		end)

		it("looks in the folders the subfolder template routes the book into", function()
			browser.settings.download_folder_template = "{Catalog}/{Author}"
			local path = put(predicted(book(), { settings = browser.settings, root_catalog_title = "Library" }))

			assert.equals(dir .. "/books/Library/Frank Herbert/Frank Herbert - Dune.epub", path)
			assert.equals(path, DownloadManager.findDownloaded(browser, book()))
		end)

		it("looks in the sync folder too", function()
			browser.settings.sync_dir = dir .. "/sync"
			local path = put(predicted(book(), { sync = true, settings = browser.settings }))

			assert.equals(dir .. "/sync/Frank Herbert - Dune.epub", path)
			assert.equals(path, DownloadManager.findDownloaded(browser, book()))
		end)

		it("finds the book in any of its formats", function()
			local item = book({ acquisitions = {
				{ href = HOST .. "/download/dune.pdf", type = "application/pdf" },
				{ href = URL, type = "application/epub+zip" },
			} })
			local path = put(predicted(item))

			assert.equals(path, DownloadManager.findDownloaded(browser, item))
		end)

		it("does not guess the name for a catalog whose books keep the server's file names", function()
			put(predicted(book()))
			browser.root_catalog_raw_names = true

			assert.is_nil(DownloadManager.findDownloaded(browser, book()))
		end)

		it("is nil for entries that are not books, and for streams and loans", function()
			put(predicted(book()))

			assert.is_nil(DownloadManager.findDownloaded(browser, { title = "Shelf", url = HOST .. "/shelf" }))
			assert.is_nil(DownloadManager.findDownloaded(browser, book({ acquisitions = {} })))
			assert.is_nil(DownloadManager.findDownloaded(browser, book({ acquisitions = {
				{ href = HOST .. "/stream/{pageNumber}", type = "image/jpeg", count = 12 },
				{ type = "borrow" },
			} })))
		end)

		it("works it out once per page, and again after a download or when asked afresh", function()
			LocalLibrary.open(dir .. "/opdsplus_library.lua")
			local item = book()
			assert.is_nil(DownloadManager.findDownloaded(browser, item))
			assert.is_nil(DownloadManager.findDownloaded(browser, item))
			assert.equals(1, names)

			local path = put(predicted(item))
			assert.equals(path, DownloadManager.findDownloaded(browser, item, true))
			assert(os.remove(path))
			LocalLibrary.record(put(dir .. "/other.epub"), HOST .. "/other.epub")

			assert.is_nil(DownloadManager.findDownloaded(browser, item))
		end)
	end)

	describe("bookId", function()
		it("is the id of the book in the open catalog", function()
			local LocalLibrary = require("services.local_library_index")
			local browser = new_browser()

			assert.equals(LocalLibrary.bookId(CATALOG, "urn:uuid:dune"),
				DownloadManager.bookId(browser, { id = "urn:uuid:dune" }))
			assert.is_nil(DownloadManager.bookId(browser, { title = "No id" }))
		end)
	end)

	describe("the download queue", function()
		it("adds an item at the end with the folder it is meant for, and marks the state dirty", function()
			local browser = new_browser()
			reader_settings.download_dir = "/books"
			browser.downloads = { { file = "/books/a.epub" } }

			DownloadManager.addToDownloadQueue(browser, { file = "/books/Frank Herbert/b.epub" })

			assert.same({
				{ file = "/books/a.epub" },
				{ file = "/books/Frank Herbert/b.epub", basic_auth_origin = HOST .. ":443", base_dir = "/books" },
			}, browser.downloads)
			assert.equals(1, state.dirty)
		end)

		it("removes the item at an index and marks the state dirty", function()
			local browser = new_browser()
			browser.downloads = { { file = "a" }, { file = "b" }, { file = "c" } }

			DownloadManager.removeFromDownloadQueue(browser, 2)

			assert.same({ { file = "a" }, { file = "c" } }, browser.downloads)
			assert.equals(1, state.dirty)
		end)

		it("clears the queue in place, so whoever holds it sees it empty", function()
			local browser = new_browser()
			browser.downloads = { { file = "a" }, { file = "b" } }
			local same_table = browser.downloads

			DownloadManager.clearDownloadQueue(browser)

			assert.equals(0, #same_table)
			assert.is_true(browser.download_list_updated)
			assert.equals(1, state.dirty)
		end)
	end)

	describe("many books at once", function()
		local LocalLibrary, browser, books_dir, refreshed
		local MIRROR = "https://mirror.example.net"

		local function epub(title)
			return { href = HOST .. "/download/" .. title .. ".epub", type = "application/epub+zip" }
		end

		local function pdf(title)
			return { href = HOST .. "/download/" .. title .. ".pdf", type = "application/pdf" }
		end

		-- A book of the feed by Ann Author; `links` are its acquisition links, an EPUB by default
		local function book(title, links, fields)
			local item = {
				id = "urn:book:" .. title,
				title = title,
				author = "Ann Author",
				acquisitions = links or { epub(title) },
			}
			for key, value in pairs(fields or {}) do
				item[key] = value
			end
			return item
		end

		local function path_of(title, filetype)
			return books_dir .. "/Ann Author - " .. title .. "." .. (filetype or "epub")
		end

		-- The server answers for each of the books with a file of its own
		local function serve(...)
			for _, item in ipairs({ ... }) do
				for _, link in ipairs(item.acquisitions) do
					http:on(link.href, { code = 200, body = "contents of " .. item.title })
				end
			end
		end

		local function filetypes(plan)
			local list = {}
			for _, planned in ipairs(plan.entries) do
				list[#list + 1] = planned.filetype
			end
			return list
		end

		before_each(function()
			LocalLibrary = require("services.local_library_index")
			LocalLibrary.open(dir .. "/opdsplus_library.lua")
			books_dir = dir .. "/books"
			reader_settings.download_dir = books_dir
			assert(fs.mkdirs(books_dir))
			refreshed = 0
			browser = new_browser({
				root_catalog_title = "Library",
				root_catalog_username = "ann",
				root_catalog_password = "pw",
				getFileName = function(self, item)
					if self.root_catalog_raw_names then
						return nil
					end
					return item.author .. " - " .. item.title
				end,
				refreshDownloaded = function()
					refreshed = refreshed + 1
				end,
			})
		end)

		describe("planBatch", function()
			it("plans every book of the list in order, with what the catalog says of it", function()
				local dune = book("Dune", nil, { content = "A desert planet.", series = "Dune", series_index = "1" })
				local shelf = { title = "Shelf", url = HOST .. "/shelf" }
				local emma = book("Emma")

				local plan = DownloadManager.planBatch(browser, { dune, shelf, emma })

				assert.equals(2, plan.books)
				assert.equals(2, #plan.entries)
				assert.same({
					title = "Dune",
					file = path_of("Dune"),
					folder = books_dir,
					filetype = "epub",
					url = HOST .. "/download/Dune.epub",
					info = "A desert planet.",
					metadata = { series = "Dune", series_index = "1" },
					catalog = "Library",
					username = "ann",
					password = "pw",
					library_id = DownloadManager.bookId(browser, dune),
					basic_auth_origin = HOST .. ":443",
					base_dir = books_dir,
				}, plan.entries[1])
				assert.equals(path_of("Emma"), plan.entries[2].file)
				assert.same({}, http.requests)
			end)

			it("routes each book into the subfolders of the template", function()
				browser.settings.download_folder_template = "{Catalog}/{Author}"

				local plan = DownloadManager.planBatch(browser, { book("Dune") })

				assert.equals(books_dir .. "/Library/Ann Author", plan.entries[1].folder)
				assert.equals(books_dir .. "/Library/Ann Author/Ann Author - Dune.epub", plan.entries[1].file)
			end)

			it("takes the format most books have, or the one asked for, and another one for a book without it", function()
				local items = {
					book("A", { epub("A"), pdf("A") }),
					book("B", { pdf("B") }),
					book("C", { epub("C") }),
					book("D", { epub("D") }),
				}

				local plan = DownloadManager.planBatch(browser, items)

				assert.equals("epub", plan.filetype)
				assert.same({ { filetype = "epub", books = 3 }, { filetype = "pdf", books = 2 } }, plan.filetypes)
				assert.same({ "epub", "pdf", "epub", "epub" }, filetypes(plan))
				assert.equals(path_of("B", "pdf"), plan.entries[2].file)

				plan = DownloadManager.planBatch(browser, items, { filetype = "pdf" })

				assert.equals("pdf", plan.filetype)
				assert.same({ "pdf", "pdf", "epub", "epub" }, filetypes(plan))
				assert.equals(HOST .. "/download/A.pdf", plan.entries[1].url)
			end)

			it("breaks a tie by the format the list offers first, and ignores a format no book has", function()
				local items = { book("A", { pdf("A"), epub("A") }), book("B", { epub("B"), pdf("B") }) }

				local plan = DownloadManager.planBatch(browser, items, { filetype = "cbz" })

				assert.equals("pdf", plan.filetype)
				assert.same({ "pdf", "pdf" }, filetypes(plan))
			end)

			it("leaves out the books on the device and counts them, unless asked to include them", function()
				local dune, emma = book("Dune"), book("Emma")
				assert(fs.write(path_of("Dune"), "already here"))

				local plan = DownloadManager.planBatch(browser, { dune, emma })

				assert.equals(1, plan.downloaded)
				assert.equals(1, plan.skipped)
				assert.equals(1, #plan.entries)
				assert.equals("Emma", plan.entries[1].title)

				plan = DownloadManager.planBatch(browser, { dune, emma }, { include_downloaded = true })

				assert.equals(1, plan.downloaded)
				assert.equals(0, plan.skipped)
				assert.equals(2, #plan.entries)
				assert.is_true(plan.entries[1].overwrite)
				assert.is_nil(plan.entries[2].overwrite)
			end)

			it("counts the books it can't download: streams, loans and formats KOReader can't open", function()
				local items = {
					book("Streamed", { { href = HOST .. "/stream/{pageNumber}", type = "image/jpeg", count = 12 } }),
					book("Lent", { { href = HOST .. "/borrow/1", type = "borrow" } }),
					book("Zipped", { { href = HOST .. "/download/1", type = "application/zip" } }),
				}

				local plan = DownloadManager.planBatch(browser, items)

				assert.equals(3, plan.books)
				assert.equals(3, plan.unavailable)
				assert.same({}, plan.entries)
				assert.same({}, plan.filetypes)
			end)

			it("plans a book once when two entries share its download or its file", function()
				local items = {
					book("Dune"),
					book("Dune again", { epub("Dune") }),
					book("Emma"),
					book("Emma", { { href = MIRROR .. "/emma.epub", type = "application/epub+zip" } }),
				}

				local plan = DownloadManager.planBatch(browser, items)

				assert.same({ "Dune", "Emma" }, { plan.entries[1].title, plan.entries[2].title })
				assert.equals(2, #plan.entries)
			end)

			it("leaves the name of each file to the server in a catalog that keeps the server's names", function()
				browser.root_catalog_raw_names = true

				local plan = DownloadManager.planBatch(browser, { book("Dune") })

				assert.is_nil(plan.entries[1].file)
				assert.equals(books_dir, plan.entries[1].folder)
				assert.equals("epub", plan.entries[1].filetype)
				assert.same({}, http.requests)
			end)
		end)

		describe("downloadBatch", function()
			local function progress(index, count, title)
				return "Downloading book " .. index .. " of " .. count .. "… (tap to cancel)\n\n" .. title
			end

			it("downloads one book after the other, shows how far it got and records them", function()
				local dune, emma = book("Dune"), book("Emma")
				serve(dune, emma)
				local plan = DownloadManager.planBatch(browser, { dune, emma })

				local result = DownloadManager.downloadBatch(browser, plan.entries)

				assert.equals("contents of Dune", fs.read(path_of("Dune")))
				assert.equals("contents of Emma", fs.read(path_of("Emma")))
				assert.is_false(fs.exists(path_of("Dune") .. ".part"))
				assert.same({ progress(1, 2, "Dune"), progress(2, 2, "Emma"), "2 books downloaded" }, ui:texts())
				-- Each message of progress is closed, the last one too
				assert.equals(ui.shown[1], ui.closed[1])
				assert.equals(ui.shown[2], ui.closed[2])
				assert.equals(2, #result.downloaded)
				assert.equals(path_of("Dune"), LocalLibrary.find(DownloadManager.bookId(browser, dune)))
				assert.equals(path_of("Emma"), LocalLibrary.find(nil, { HOST .. "/download/Emma.epub" }))
				assert.is_true(fs.exists(dir .. "/opdsplus_library.lua"))
				assert.equals(1, refreshed)
			end)

			it("saves what the catalog says of each book with it", function()
				local dune = book("Dune", nil, { content = "A desert planet.", language = "en" })
				serve(dune)
				registry.open_document = function()
					return book_document({ title = "Dune" })
				end

				DownloadManager.downloadBatch(browser, DownloadManager.planBatch(browser, { dune }).entries)

				assert.same({ description = "A desert planet.", language = "en" },
					doc_settings.saved[path_of("Dune")].custom_props)
			end)

			it("sends the catalog's credentials to its own server only", function()
				local dune = book("Dune")
				local emma = book("Emma", { { href = MIRROR .. "/emma.epub", type = "application/epub+zip" } })
				serve(dune, emma)

				DownloadManager.downloadBatch(browser, DownloadManager.planBatch(browser, { dune, emma }).entries)

				assert.equals("ann", http.requests[1].user)
				assert.equals("pw", http.requests[1].password)
				assert.equals(MIRROR .. "/emma.epub", http.requests[2].url)
				assert.is_nil(http.requests[2].user)
				assert.is_nil(http.requests[2].password)
			end)

			it("leaves a file that turned up since the plan alone, and records it", function()
				local dune, emma = book("Dune"), book("Emma")
				serve(dune, emma)
				local plan = DownloadManager.planBatch(browser, { dune, emma })
				assert(fs.write(path_of("Dune"), "already here"))

				DownloadManager.downloadBatch(browser, plan.entries)

				assert.equals("already here", fs.read(path_of("Dune")))
				assert.equals(1, #http.requests)
				assert.equals("1 book downloaded\n1 book was on the device already", ui:last().text)
				assert.equals(path_of("Dune"), LocalLibrary.find(DownloadManager.bookId(browser, dune)))
			end)

			it("replaces the books on the device it was asked to download again", function()
				local dune = book("Dune")
				serve(dune)
				assert(fs.write(path_of("Dune"), "old copy"))
				local plan = DownloadManager.planBatch(browser, { dune }, { include_downloaded = true })

				DownloadManager.downloadBatch(browser, plan.entries)

				assert.equals("contents of Dune", fs.read(path_of("Dune")))
				assert.equals("1 book downloaded", ui:last().text)
			end)

			it("says which books failed and offers to add them to Downloads", function()
				local dune, emma = book("Dune"), book("Emma")
				serve(dune)
				http:on(HOST .. "/download/Emma.epub", { code = 500, status = "HTTP/1.1 500 Internal Server Error" })
				local plan = DownloadManager.planBatch(browser, { dune, emma })

				local result = DownloadManager.downloadBatch(browser, plan.entries)

				assert.is_false(fs.exists(path_of("Emma")))
				assert.is_false(fs.exists(path_of("Emma") .. ".part"))
				assert.equals(1, #result.failed)
				local summary = ui:last()
				assert.equals("ConfirmBox", summary.kind)
				assert.equals("1 book downloaded\n1 book could not be downloaded", summary.text)
				assert.equals("Add to Downloads", summary.ok_text)
				assert.is_nil(LocalLibrary.find(DownloadManager.bookId(browser, emma)))

				summary.ok_callback()

				assert.equals(1, #browser.downloads)
				assert.equals(path_of("Emma"), browser.downloads[1].file)
				assert.equals(HOST .. "/download/Emma.epub", browser.downloads[1].url)
				assert.equals("1 book added to Downloads", ui:last().text)
			end)

			it("stops at the book the user cancels and removes what arrived of it", function()
				local a, b, c = book("A"), book("B"), book("C")
				serve(a, b, c)
				local plan = DownloadManager.planBatch(browser, { a, b, c })
				local run, real = 0, ui.Trapper.dismissableRunInSubprocess
				ui.Trapper.dismissableRunInSubprocess = function(self, work, widget)
					run = run + 1
					if run == 2 then
						-- The user taps while the second book is on its way
						assert(fs.write(path_of("B") .. ".part", "half of B"))
						return false
					end
					return real(self, work, widget)
				end

				local result = DownloadManager.downloadBatch(browser, plan.entries)

				assert.is_true(result.cancelled)
				assert.equals("contents of A", fs.read(path_of("A")))
				assert.is_false(fs.exists(path_of("B") .. ".part"))
				assert.is_false(fs.exists(path_of("B")))
				assert.equals(1, #http.requests)
				assert.equals("Download cancelled.\n1 book downloaded", ui:last().text)
				assert.equals(path_of("A"), LocalLibrary.find(DownloadManager.bookId(browser, a)))
				assert.is_nil(LocalLibrary.find(DownloadManager.bookId(browser, b)))
			end)

			it("counts a book that arrived just as the user cancelled", function()
				local dune, emma = book("Dune"), book("Emma")
				serve(dune, emma)
				local plan = DownloadManager.planBatch(browser, { dune, emma })
				ui.interrupted = true

				DownloadManager.downloadBatch(browser, plan.entries)

				assert.equals(path_of("Dune"), LocalLibrary.find(DownloadManager.bookId(browser, dune)))
				assert.equals(1, #http.requests)
				assert.equals("Download cancelled.\n1 book downloaded", ui:last().text)
			end)

			it("names a book after the server's file in a catalog that keeps the server's names", function()
				browser.root_catalog_raw_names = true
				local dune = book("Dune")
				serve(dune)
				local plan = DownloadManager.planBatch(browser, { dune })

				DownloadManager.downloadBatch(browser, plan.entries)

				local path = books_dir .. "/from-the-server.epub"
				assert.equals("contents of Dune", fs.read(path))
				assert.equals(path, LocalLibrary.find(DownloadManager.bookId(browser, dune)))
			end)

			it("removes the partial file of a book named by the server when the user cancels", function()
				browser.root_catalog_raw_names = true
				local dune = book("Dune")
				serve(dune)
				local plan = DownloadManager.planBatch(browser, { dune })
				-- What the subprocess got to write before the user stopped it
				local partial = books_dir .. "/opds_plus_download.part"
				ui.Trapper.dismissableRunInSubprocess = function()
					assert(fs.write(partial, "half"))
					return false
				end

				DownloadManager.downloadBatch(browser, plan.entries)

				assert.is_false(fs.exists(partial))
				assert.equals("Download cancelled.", ui:last().text)
			end)
		end)

		describe("queueBatch", function()
			it("adds the books to Downloads once, with the folder and the origin of their catalog", function()
				local dune = book("Dune", nil, { content = "A desert planet." })
				local plan = DownloadManager.planBatch(browser, { dune, book("Emma") })

				assert.equals(2, DownloadManager.queueBatch(browser, plan.entries))

				assert.same({
					file = path_of("Dune"),
					url = HOST .. "/download/Dune.epub",
					info = "A desert planet.",
					catalog = "Library",
					username = "ann",
					password = "pw",
					library_id = DownloadManager.bookId(browser, dune),
					basic_auth_origin = HOST .. ":443",
					base_dir = books_dir,
				}, browser.downloads[1])
				assert.equals("2 books added to Downloads", ui:last().text)
				assert.equals(1, state.dirty)

				assert.equals(0, DownloadManager.queueBatch(browser, plan.entries))

				assert.equals(2, #browser.downloads)
				assert.equals("These books are in Downloads already.", ui:last().text)
			end)

			it("asks the server for the name of each file in a catalog that keeps the server's names", function()
				browser.root_catalog_raw_names = true
				local plan = DownloadManager.planBatch(browser, { book("Dune") })

				DownloadManager.queueBatch(browser, plan.entries)

				assert.equals(books_dir .. "/from-the-server.epub", browser.downloads[1].file)
			end)
		end)
	end)
end)
