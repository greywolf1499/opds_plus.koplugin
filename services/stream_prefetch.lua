-- Reading a page stream ahead: which streams may be read ahead, how far, and the page bytes kept meanwhile.
--
-- Fetching a page a reader has not reached must not move their reading progress, so only servers whose page
-- requests are known to leave it alone are read ahead by default:
--   kavita  /api/Reader/image, the read-only endpoint services/kavita.lua uses instead of the OPDS image
--   komga   OPDS 1.2 page streaming (getBookPageOpds), which writes no progress
--   divina  the reading order of an OPDS 2 DiViNa manifest (Komga serves those pages read-only too)
-- Other servers may record a page as read when it is requested; they are read ahead only once allowed
-- (stream_prefetch_any).
--
-- Only raw bytes are kept, so a page is decoded when it is shown, and the bytes kept are bounded.
local CatalogUtils = require("utils.catalog_utils")
local Constants = require("models.constants")
local url = require("socket.url")

local LIMITS = Constants.STREAM_PREFETCH

local StreamPrefetch = {}

--- The kind of stream, for the read-ahead policy
-- @param remote_url string The page-stream URL (or the manifest URL)
-- @param manifest boolean|nil The stream is a DiViNa manifest
-- @return string "kavita", "komga", "divina" or "other"
function StreamPrefetch.kind(remote_url, manifest)
	if manifest then
		return "divina"
	end
	if type(remote_url) ~= "string" then
		return "other"
	end
	if CatalogUtils.parseKavitaStream(remote_url) then
		return "kavita"
	end
	local parsed = url.parse(remote_url)
	if parsed and (parsed.path or ""):match("/opds/v1%.2/books/[^/]+/pages/{pageNumber}$") then
		return "komga"
	end
	return "other"
end

--- How many pages to fetch ahead of the one shown
-- @param settings table|nil Plugin settings (stream_prefetch_pages, stream_prefetch_any)
-- @param kind string What StreamPrefetch.kind says
-- @return number 0 to LIMITS.MAX_PAGES
function StreamPrefetch.pagesAhead(settings, kind)
	settings = type(settings) == "table" and settings or {}
	local ahead = settings.stream_prefetch_pages
	if type(ahead) ~= "number" or ahead ~= ahead then
		ahead = LIMITS.DEFAULT_PAGES
	end
	ahead = math.max(0, math.min(LIMITS.MAX_PAGES, math.floor(ahead)))
	if kind ~= "kavita" and kind ~= "komga" and kind ~= "divina" and settings.stream_prefetch_any ~= true then
		return 0
	end
	return ahead
end

local Cache = {}
Cache.__index = Cache

--- Page bytes kept for one open stream: the page shown, the one before it and those read ahead
-- @param ahead number Pages read ahead (0 keeps none)
-- @param max_bytes number|nil Bytes kept at most (LIMITS.MAX_BYTES)
-- @param max_page_bytes number|nil A larger page is not kept (LIMITS.MAX_PAGE_BYTES)
function StreamPrefetch.newCache(ahead, max_bytes, max_page_bytes)
	ahead = ahead or 0
	return setmetatable({
		ahead = ahead,
		max_pages = ahead > 0 and ahead + 2 or 0,
		max_bytes = max_bytes or LIMITS.MAX_BYTES,
		max_page_bytes = max_page_bytes or LIMITS.MAX_PAGE_BYTES,
		data = {},
		order = {},
		bytes = 0,
	}, Cache)
end

local function forget(order, page)
	for index = #order, 1, -1 do
		if order[index] == page then
			table.remove(order, index)
			return
		end
	end
end

function Cache:has(page)
	return self.data[page] ~= nil
end

function Cache:get(page)
	local data = self.data[page]
	if data then
		forget(self.order, page)
		self.order[#self.order + 1] = page
	end
	return data
end

function Cache:drop(page)
	local data = self.data[page]
	if data then
		self.bytes = self.bytes - #data
		self.data[page] = nil
		forget(self.order, page)
	end
end

--- The page shown, which decides the pages worth keeping
function Cache:focus(page)
	self.current = page
end

-- How useful a kept page is, the most useful first: the pages ahead of the one shown, nearest first, then the
-- page shown, then the one before it. Any other page (or any page, while none is shown) is of no further use.
function Cache:rank(page)
	local current = self.current
	if current then
		if page > current and page <= current + self.ahead then
			return page - current
		end
		if page == current then
			return self.ahead + 1
		end
		if page == current - 1 then
			return self.ahead + 2
		end
	end
	return math.huge
end

--- Keep a page's bytes, making room by dropping the least useful pages, the least recently used of equals.
-- A page more useful than this one is never dropped for it: reading ahead would only fetch it again.
-- @return boolean The page is kept
function Cache:put(page, data)
	if self.max_pages < 1 or type(data) ~= "string" or #data > self.max_page_bytes then
		return false
	end
	self:drop(page)
	self.data[page] = data
	self.order[#self.order + 1] = page
	self.bytes = self.bytes + #data
	local rank = self:rank(page)
	while #self.order > self.max_pages or self.bytes > self.max_bytes do
		local victim, victim_rank
		for __, kept in ipairs(self.order) do
			if kept ~= page then
				local kept_rank = self:rank(kept)
				if not victim or kept_rank > victim_rank then
					victim, victim_rank = kept, kept_rank
				end
			end
		end
		if not victim or victim_rank < rank then
			self:drop(page)
			return false
		end
		self:drop(victim)
	end
	return true
end

--- Keep only the pages from first to last
function Cache:trim(first, last)
	for page in pairs(self.data) do
		if page < first or page > last then
			self:drop(page)
		end
	end
end

function Cache:clear()
	self.data, self.order, self.bytes, self.current = {}, {}, 0, nil
end

--- The page to fetch next: the nearest of the `ahead` pages after `current` that is not kept
-- @return number|nil
function StreamPrefetch.nextPage(current, count, ahead, cache)
	for page = current + 1, math.min(current + ahead, count) do
		if not cache:has(page) then
			return page
		end
	end
end

return StreamPrefetch
