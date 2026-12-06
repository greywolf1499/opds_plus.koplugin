local helper = require("helper")

describe("PinManager", function()
	local PinManager
	local library, comics, pins

	local function titles(list)
		local values = {}
		for index, pin in ipairs(list) do
			values[index] = pin.title
		end
		return values
	end

	before_each(function()
		helper.reset()
		PinManager = helper.load("core.pin_manager")
		library = { title = "Library", url = "https://library.example/opds" }
		comics = { title = "Comics", url = "https://comics.example/opds" }
		pins = {}
	end)

	after_each(helper.reset)

	describe("add", function()
		it("pins a feed under the catalog it was found in", function()
			local pin, added = PinManager.add(pins, "  Magic shelf  ", library.url .. "/shelf/3", library, 1700000000)

			assert.is_true(added)
			assert.same({
				title = "Magic shelf",
				url = library.url .. "/shelf/3",
				catalog = library.url,
				catalog_title = "Library",
				added = 1700000000,
			}, pin)
			assert.equals(pin, pins[1])
		end)

		it("adds new pins at the end", function()
			PinManager.add(pins, "One", library.url .. "/1", library)
			PinManager.add(pins, "Two", library.url .. "/2", library)

			assert.same({ "One", "Two" }, titles(pins))
		end)

		it("returns the existing pin for a feed already pinned from the same catalog", function()
			local first = PinManager.add(pins, "Shelf", library.url .. "/shelf", library)

			local pin, added = PinManager.add(pins, "Shelf again", library.url .. "/shelf", library)

			assert.is_false(added)
			assert.equals(first, pin)
			assert.same({ "Shelf" }, titles(pins))
		end)

		it("pins the same address again when it comes from another catalog", function()
			PinManager.add(pins, "Shelf", "https://shared.example/shelf", library)

			local __, added = PinManager.add(pins, "Shelf", "https://shared.example/shelf", comics)

			assert.is_true(added)
			assert.equals(2, #pins)
		end)

		it("keeps the shelf of an OPDS 2 feed in the address", function()
			local pin = PinManager.add(pins, "Keep reading", library.url .. "#opdsplus-group=2", library)

			assert.equals(library.url .. "#opdsplus-group=2", pin.url)
		end)

		local refused = {
			{ "an empty name", "   ", "https://library.example/opds/a" },
			{ "a missing name", nil, "https://library.example/opds/a" },
			{ "a missing address", "Shelf", nil },
			{ "an address that is not HTTP", "Shelf", "file:///etc/passwd" },
			{ "a search template", "Search", "https://library.example/opds/search?q=%s" },
		}
		for _, case in ipairs(refused) do
			it("refuses " .. case[1], function()
				local pin, added = PinManager.add(pins, case[2], case[3], library)

				assert.is_nil(pin)
				assert.is_false(added)
				assert.same({}, pins)
			end)
		end

		it("refuses a feed without the catalog it belongs to", function()
			assert.is_nil(PinManager.add(pins, "Shelf", library.url .. "/a", nil))
			assert.is_nil(PinManager.add(pins, "Shelf", library.url .. "/a", { title = "No address" }))
			assert.same({}, pins)
		end)
	end)

	describe("rename", function()
		it("renames a pin, trimming the name", function()
			local pin = PinManager.add(pins, "Shelf", library.url .. "/a", library)

			assert.is_true(PinManager.rename(pins, pin, "  Favourites "))

			assert.equals("Favourites", pin.title)
		end)

		it("keeps the old name when the new one is empty", function()
			local pin = PinManager.add(pins, "Shelf", library.url .. "/a", library)

			assert.is_false(PinManager.rename(pins, pin, "  "))

			assert.equals("Shelf", pin.title)
		end)

		it("does nothing for a pin that is no longer in the list", function()
			local pin = PinManager.add(pins, "Shelf", library.url .. "/a", library)
			PinManager.remove(pins, pin)

			assert.is_false(PinManager.rename(pins, pin, "Other"))
			assert.equals("Shelf", pin.title)
		end)
	end)

	describe("remove", function()
		it("unpins a pin and keeps the others in order", function()
			PinManager.add(pins, "One", library.url .. "/1", library)
			local two = PinManager.add(pins, "Two", library.url .. "/2", library)
			PinManager.add(pins, "Three", library.url .. "/3", library)

			assert.is_true(PinManager.remove(pins, two))

			assert.same({ "One", "Three" }, titles(pins))
		end)

		it("does nothing for a pin that was already removed", function()
			local one = PinManager.add(pins, "One", library.url .. "/1", library)
			PinManager.remove(pins, one)

			assert.is_false(PinManager.remove(pins, one))
		end)
	end)

	describe("move", function()
		before_each(function()
			PinManager.add(pins, "One", library.url .. "/1", library)
			PinManager.add(pins, "Two", library.url .. "/2", library)
			PinManager.add(pins, "Three", library.url .. "/3", library)
		end)

		it("moves a pin up", function()
			assert.equals(1, PinManager.move(pins, pins[2], -1))

			assert.same({ "Two", "One", "Three" }, titles(pins))
		end)

		it("moves a pin down", function()
			assert.equals(3, PinManager.move(pins, pins[2], 1))

			assert.same({ "One", "Three", "Two" }, titles(pins))
		end)

		it("leaves the first pin where it is when moved up, and the last when moved down", function()
			assert.is_nil(PinManager.move(pins, pins[1], -1))
			assert.is_nil(PinManager.move(pins, pins[3], 1))

			assert.same({ "One", "Two", "Three" }, titles(pins))
		end)

		it("does nothing for a pin that is no longer in the list", function()
			assert.is_nil(PinManager.move(pins, { title = "Gone" }, -1))
		end)
	end)

	describe("parentOf", function()
		it("finds the catalog a pin belongs to and its position", function()
			local pin = PinManager.add(pins, "Shelf", comics.url .. "/a", comics)

			local server, index = PinManager.parentOf({ library, comics }, pin)

			assert.equals(comics, server)
			assert.equals(2, index)
		end)

		it("prefers the catalog with the same name when two share an address", function()
			local work = { title = "Work account", url = library.url, username = "work" }
			local pin = PinManager.add(pins, "Shelf", library.url .. "/a", work)

			assert.equals(work, (PinManager.parentOf({ library, work }, pin)))
		end)

		it("still finds a renamed catalog by its address", function()
			local pin = PinManager.add(pins, "Shelf", library.url .. "/a", library)
			library.title = "Home library"

			assert.equals(library, (PinManager.parentOf({ comics, library }, pin)))
		end)

		it("finds nothing once the catalog is removed", function()
			local pin = PinManager.add(pins, "Shelf", library.url .. "/a", library)

			assert.is_nil(PinManager.parentOf({ comics }, pin))
		end)

		it("finds nothing for a pin without a catalog", function()
			assert.is_nil(PinManager.parentOf({ library }, { title = "Odd", url = library.url }))
		end)
	end)

	describe("pinsOf and link", function()
		it("moves the pins of an edited catalog to its new address and name", function()
			local a = PinManager.add(pins, "A", library.url .. "/a", library)
			local b = PinManager.add(pins, "B", comics.url .. "/b", comics)
			local linked = PinManager.pinsOf({ library, comics }, pins, library)

			PinManager.link(linked, { title = "Moved", url = "https://moved.example/opds" })

			assert.same({ a }, linked)
			assert.equals("https://moved.example/opds", a.catalog)
			assert.equals("Moved", a.catalog_title)
			assert.equals(comics.url, b.catalog)
		end)

		it("leaves a pin of another catalog with the same address alone", function()
			local work = { title = "Work account", url = library.url }
			PinManager.add(pins, "Mine", library.url .. "/a", library)
			local theirs = PinManager.add(pins, "Theirs", library.url .. "/b", work)

			local linked = PinManager.pinsOf({ library, work }, pins, library)

			assert.equals(1, #linked)
			assert.are_not.equal(theirs, linked[1])
		end)
	end)
end)
