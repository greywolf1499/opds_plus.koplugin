local helper = require("helper")

describe("DownloadRouter", function()
	local DownloadRouter

	local DUNE = {
		Catalog = "Home Library",
		Author = "Frank Herbert",
		Series = "Dune Chronicles",
		SeriesIndex = "1",
		Title = "Dune",
		Language = "en",
		Format = "EPUB",
	}

	local function with(changes)
		local values = {}
		for key, value in pairs(DUNE) do
			values[key] = value
		end
		for key, value in pairs(changes) do
			values[key] = value ~= false and value or nil
		end
		return values
	end

	before_each(function()
		helper.reset()
		DownloadRouter = helper.load("utils.download_router")
	end)

	after_each(helper.reset)

	describe("validate", function()
		it("accepts no template, every token and optional parts", function()
			assert.is_true(DownloadRouter.validate(""))
			assert.is_true(DownloadRouter.validate("{Author}/[{Series}/]"))
			assert.is_true(DownloadRouter.validate(
				"{Catalog}/{Language}/{Format}/{Author}/[{Series} ({SeriesIndex})]/{Title}"))
			assert.is_true(DownloadRouter.validate("Books/[Comics]"))
		end)

		it("names a token it does not know", function()
			assert.same({ nil, "unknown_token", "Publisher" }, { DownloadRouter.validate("{Author}/{Publisher}") })
			assert.same({ nil, "unknown_token", "author" }, { DownloadRouter.validate("{author}") })
		end)

		it("finds braces and brackets without their other half", function()
			assert.same({ nil, "unclosed_token" }, { DownloadRouter.validate("{Author") })
			assert.same({ nil, "stray_brace" }, { DownloadRouter.validate("Author}") })
			assert.same({ nil, "unclosed_group" }, { DownloadRouter.validate("[{Series}") })
			assert.same({ nil, "stray_bracket" }, { DownloadRouter.validate("{Series}]") })
			assert.same({ nil, "nested_group" }, { DownloadRouter.validate("[{Author}/[{Series}]]") })
		end)

		it("refuses more folder levels than it makes", function()
			assert.is_true(DownloadRouter.validate("a/b/c/d/e/f"))
			assert.same({ nil, "too_deep", 6 }, { DownloadRouter.validate("a/b/c/d/e/f/g") })
		end)

		it("refuses a folder named . or ..", function()
			assert.same({ nil, "dot_folder" }, { DownloadRouter.validate("../{Author}") })
			assert.same({ nil, "dot_folder" }, { DownloadRouter.validate("{Author}/[./]") })
			assert.same({ nil, "dot_folder" }, { DownloadRouter.validate("{Author}/ .. /x") })
		end)

		it("is not fooled by a value that looks like a token", function()
			assert.is_true(DownloadRouter.validate("{Title}"))
			assert.equals("{Author}", DownloadRouter.render("{Title}", with({ Title = "{Author}" })))
		end)
	end)

	describe("render", function()
		it("is empty without a template, so books stay in the download folder", function()
			assert.equals("", DownloadRouter.render("", DUNE))
			assert.equals("", DownloadRouter.render(nil, DUNE))
		end)

		it("puts the values in place of the tokens", function()
			assert.equals("Home Library/en/EPUB/Frank Herbert/Dune Chronicles 1/Dune", DownloadRouter.render(
				"{Catalog}/{Language}/{Format}/{Author}/{Series} {SeriesIndex}/{Title}", DUNE))
		end)

		it("leaves out a folder whose token is empty", function()
			assert.equals("Frank Herbert", DownloadRouter.render("{Author}/{Series}", with({ Series = false })))
			assert.equals("Dune Chronicles", DownloadRouter.render("{Author}/{Series}", with({ Author = "  " })))
		end)

		it("leaves out an optional part when any token in it is empty", function()
			local template = "{Author}/[{Series}/][{SeriesIndex} - ]{Title}"
			assert.equals("Frank Herbert/Dune Chronicles/1 - Dune", DownloadRouter.render(template, DUNE))
			assert.equals("Frank Herbert/Dune", DownloadRouter.render(template,
				with({ Series = false, SeriesIndex = false })))
			assert.equals("Frank Herbert/Dune Chronicles/Dune", DownloadRouter.render(template,
				with({ SeriesIndex = false })))
		end)

		it("keeps an optional part of plain text", function()
			assert.equals("Books/Frank Herbert", DownloadRouter.render("[Books/]{Author}", DUNE))
		end)

		it("keeps a slash or backslash in a value from making a folder", function()
			assert.equals("AC_DC/Back in Black", DownloadRouter.render("{Author}/{Title}",
				with({ Author = "AC/DC", Title = "Back in Black" })))
			assert.equals("a_b", DownloadRouter.render("{Author}", with({ Author = "a\\b" })))
		end)

		it("replaces the characters FAT and Windows refuse", function()
			assert.equals("Dune_ Part One_", DownloadRouter.render("{Title}", with({ Title = "Dune: Part One?" })))
			assert.equals("a_b_c_d_e", DownloadRouter.render("{Title}", with({ Title = 'a*b"c<d>e' })))
		end)

		it("drops control characters and turns line breaks into spaces", function()
			assert.equals("Dune Messiah", DownloadRouter.render("{Title}", with({ Title = "Dune\nMessiah" })))
			assert.equals("Dune", DownloadRouter.render("{Title}", with({ Title = "Du\0ne\127" })))
		end)

		it("drops leading dots, so no folder is hidden, and trailing dots and spaces", function()
			assert.equals("hidden/Frank Herbert", DownloadRouter.render(".hidden/{Author}", DUNE))
			assert.equals("Vol", DownloadRouter.render("{Title}", with({ Title = " ...Vol. . " })))
		end)

		it("never makes a folder named . or ..", function()
			assert.equals("Frank Herbert", DownloadRouter.render("{Title}/{Author}", with({ Title = ".." })))
			assert.equals("Frank Herbert", DownloadRouter.render("{Series}/{Author}", with({ Series = "." })))
			assert.equals("", DownloadRouter.render("../{Author}", DUNE))
		end)

		it("shortens a long folder name without breaking a character", function()
			local name = DownloadRouter.render("{Title}", with({ Title = string.rep("é", 100) }))

			assert.is_true(#name <= DownloadRouter.MAX_COMPONENT_BYTES)
			assert.equals(string.rep("é", 60), name)
		end)

		it("drops bytes that are not UTF-8", function()
			assert.equals("Caf", DownloadRouter.render("{Title}", with({ Title = "Caf\233" })))
		end)

		it("makes at most six folder levels", function()
			local values = with({ Title = "a/b" })
			assert.equals("1/2/3/4/5/6", DownloadRouter.render("1/2/3/4/5/6", values))
			assert.equals("1/2/3/4/5/a_b", DownloadRouter.render("1/2/3/4/5/{Title}", values))
		end)

		it("ignores empty folders the template asks for", function()
			assert.equals("Frank Herbert/Dune", DownloadRouter.render("/{Author}//{Title}/", DUNE))
		end)

		it("is empty for a template with an error, and says which", function()
			assert.same({ "", "unknown_token" }, { DownloadRouter.render("{Publisher}", DUNE) })
		end)

		it("is empty when every value it asks for is missing", function()
			assert.equals("", DownloadRouter.render("[{Series}]/{Language}", with({ Series = false, Language = false })))
		end)
	end)

	describe("valuesFor", function()
		local book = {
			title = "Dune",
			author = "Frank Herbert, Brian Herbert",
			series = "Dune Chronicles",
			series_index = "1.50",
			language = "en",
		}

		it("takes the values from the book, the catalog and the format", function()
			assert.same({
				Catalog = "Home Library",
				Author = "Frank Herbert, Brian Herbert",
				Series = "Dune Chronicles",
				SeriesIndex = "1.5",
				Title = "Dune",
				Language = "en",
				Format = "EPUB",
			}, DownloadRouter.valuesFor(book, "Home Library", "epub"))
		end)

		it("writes a whole series index without decimals", function()
			for given, shown in pairs({ ["3"] = "3", ["3.0"] = "3", ["03"] = "3", ["2.25"] = "2.25", ["IV"] = "IV" }) do
				local values = DownloadRouter.valuesFor({ series = "S", series_index = given }, nil, "epub")
				assert.equals(shown, values.SeriesIndex, given)
			end
		end)

		it("has no series index without a series", function()
			assert.is_nil(DownloadRouter.valuesFor({ series_index = "3" }, nil, "epub").SeriesIndex)
		end)

		it("leaves out what is unknown", function()
			assert.same({ Title = "Dune" }, DownloadRouter.valuesFor({ title = "Dune" }))
		end)
	end)

	describe("join", function()
		it("puts the folders under the download folder", function()
			assert.equals("/books/A/B", DownloadRouter.join("/books", "A/B"))
			assert.equals("/books/A", DownloadRouter.join("/books/", "A"))
			assert.equals("/A", DownloadRouter.join("/", "A"))
		end)

		it("is the download folder itself without folders", function()
			assert.equals("/books", DownloadRouter.join("/books", ""))
		end)
	end)

	describe("isUnder", function()
		it("is true for a folder below the base", function()
			assert.is_true(DownloadRouter.isUnder("/books", "/books/A"))
			assert.is_true(DownloadRouter.isUnder("/books/", "/books/A/B"))
			assert.is_true(DownloadRouter.isUnder("/", "/A"))
		end)

		it("is false for the base itself, another folder, or a way out of the base", function()
			assert.is_false(DownloadRouter.isUnder("/books", "/books"))
			assert.is_false(DownloadRouter.isUnder("/books", "/bookshelf/A"))
			assert.is_false(DownloadRouter.isUnder("/books", "/books/../etc"))
			assert.is_false(DownloadRouter.isUnder("/books", "/books/A/./B"))
			assert.is_false(DownloadRouter.isUnder("/books", "/books//A"))
			assert.is_false(DownloadRouter.isUnder("", "/books/A"))
			assert.is_false(DownloadRouter.isUnder(nil, "/books/A"))
		end)
	end)
end)
