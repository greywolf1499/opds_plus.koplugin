-- Stand-ins that accept anything, for loading UI modules of the plugin without KOReader.
--
--   local permissive = require("support.permissive")
--   local remove = permissive.install()
--   local Browser = require("ui.browser") -- KOReader modules it requires are stand-ins
--   ...
--   remove()
local M = {}

-- A module that accepts anything: any field is the stand-in again, calling it gives it back.
function M.module()
	local stand_in = {}
	local function same()
		return stand_in
	end
	local function zero()
		return 0
	end
	local function empty()
		return ""
	end
	setmetatable(stand_in, {
		__index = function(_, key)
			if type(key) == "number" then
				return nil -- ipairs() over a stand-in must end
			end
			return stand_in
		end,
		__call = same,
		__concat = empty,
		__tostring = empty,
		__len = zero,
		__unm = zero,
		__add = zero,
		__sub = zero,
		__mul = zero,
		__div = zero,
		__mod = zero,
		__pow = zero,
		__lt = function()
			return false
		end,
		__le = function()
			return false
		end,
	})
	return stand_in
end

--- Lets require() fall back to a stand-in for any module that no other searcher finds. `refuse(name)` may
-- return a message instead, for names that must not get one.
-- @return function Takes the searcher out again and forgets the stand-ins it handed out
function M.install(refuse)
	local searchers = package.loaders
	local loaded = {}
	local function searcher(name)
		local message = refuse and refuse(name)
		if message then
			return message
		end
		return function()
			loaded[#loaded + 1] = name
			return M.module()
		end
	end
	table.insert(searchers, searcher)
	return function()
		for index = #searchers, 1, -1 do
			if searchers[index] == searcher then
				table.remove(searchers, index)
			end
		end
		for _, name in ipairs(loaded) do
			package.loaded[name] = nil
		end
	end
end

return M
