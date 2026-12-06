-- Pinned feeds: feeds found inside a catalog, listed on the root list for one-tap access.
-- A pin is { title, url, catalog = <address of its catalog>, catalog_title, added }. It keeps no
-- credentials or headers: those of its catalog are used when it is opened, so they stay current.

local PinManager = {}

local function trim(text)
	return type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
end

local function indexOf(pins, pin)
	for index, candidate in ipairs(pins) do
		if candidate == pin then
			return index
		end
	end
end

--- Pin a feed.
-- @param pins table List of pins (changed in place)
-- @param title string Name shown on the root list
-- @param url string Absolute HTTP(S) address of the feed
-- @param catalog table Catalog (server) the feed was found in
-- @param now number|nil Time of pinning
-- @return table|nil, boolean The pin (nil when refused) and whether it is new (false when already pinned)
function PinManager.add(pins, title, url, catalog, now)
	title = trim(title)
	if title == "" or type(url) ~= "string" or not url:lower():match("^https?://") or url:find("%%s")
		or type(catalog) ~= "table" or type(catalog.url) ~= "string" then
		return nil, false
	end
	for __, pin in ipairs(pins) do
		if pin.url == url and pin.catalog == catalog.url then
			return pin, false
		end
	end
	local pin = {
		title = title,
		url = url,
		catalog = catalog.url,
		catalog_title = catalog.title,
		added = now or os.time(),
	}
	table.insert(pins, pin)
	return pin, true
end

--- Rename a pin. An empty name keeps the old one.
-- @return boolean Whether the pin was renamed
function PinManager.rename(pins, pin, title)
	title = trim(title)
	if title == "" or not indexOf(pins, pin) then
		return false
	end
	pin.title = title
	return true
end

--- Unpin a pin.
-- @return boolean Whether it was in the list
function PinManager.remove(pins, pin)
	local index = indexOf(pins, pin)
	if not index then
		return false
	end
	table.remove(pins, index)
	return true
end

--- Move a pin one place up (delta -1) or down (delta 1).
-- @return number|nil Its new position, nil when it cannot move
function PinManager.move(pins, pin, delta)
	local index = indexOf(pins, pin)
	local target = index and index + delta
	if not target or target < 1 or target > #pins then
		return nil
	end
	pins[index], pins[target] = pins[target], pins[index]
	return target
end

--- The catalog a pin belongs to: the one with its address and name, else the first with its address.
-- @return table|nil, number|nil The catalog and its position in servers, nil when it was removed
function PinManager.parentOf(servers, pin)
	if type(pin) ~= "table" or type(pin.catalog) ~= "string" then
		return nil, nil
	end
	local first, first_index
	for index, server in ipairs(servers or {}) do
		if server.url == pin.catalog then
			if server.title == pin.catalog_title then
				return server, index
			end
			if not first then
				first, first_index = server, index
			end
		end
	end
	return first, first_index
end

--- The pins that belong to a catalog.
function PinManager.pinsOf(servers, pins, catalog)
	local list = {}
	for __, pin in ipairs(pins or {}) do
		if PinManager.parentOf(servers, pin) == catalog then
			table.insert(list, pin)
		end
	end
	return list
end

--- Make pins belong to a catalog, after its address or name changed.
function PinManager.link(pins, catalog)
	for __, pin in ipairs(pins) do
		pin.catalog = catalog.url
		pin.catalog_title = catalog.title
	end
end

return PinManager
