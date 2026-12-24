local helper = require("helper")

-- Translators work from what xgettext finds in the source: the literal inside _(), N_(), C_() and NC_(). These
-- checks read every runtime file the same way, so a string that could never be extracted, or that a language
-- cannot put in its own word order, fails here instead of reaching a translator (or a user) as English.
describe("translatable strings", function()
	local lines

	local function readAll(path)
		local handle = assert(io.open(path, "rb"))
		local content = handle:read("*a")
		handle:close()
		return content
	end

	-- { file, line, text } of every line of the plugin that is not a comment
	local function codeLines()
		if lines then
			return lines
		end
		lines = {}
		for _, module in ipairs(helper.plugin_modules()) do
			local path = helper.plugin_root .. "/" .. (module:gsub("%.", "/")) .. ".lua"
			local number = 0
			for text in (readAll(path) .. "\n"):gmatch("(.-)\r?\n") do
				number = number + 1
				if not text:match("^%s*%-%-") then
					lines[#lines + 1] = { file = module, line = number, text = text }
				end
			end
		end
		return lines
	end

	-- What is in the quoted string that starts at text[start], and where it ends
	local function quoted(text, start)
		local quote = text:sub(start, start)
		if quote ~= '"' and quote ~= "'" then
			return nil
		end
		local index = start + 1
		while index <= #text do
			local char = text:sub(index, index)
			if char == "\\" then
				index = index + 2
			elseif char == quote then
				return text:sub(start + 1, index - 1), index
			else
				index = index + 1
			end
		end
	end

	-- The calls of a translation function in a line: where each starts and where its first argument is. A call
	-- whose argument is on the next line is left out: its string is checked where it is written
	local function calls(text)
		local found = {}
		local from = 1
		while true do
			local start, finish, name = (" " .. text):find("[^%w_%.:]([NC]*_)%(", from)
			if not start then
				break
			end
			-- The line was padded with a space, so `start` is where the name starts in `text`
			local argument = text:find("%S", finish)
			if argument then
				found[#found + 1] = { name = name, from = start, argument = argument }
			end
			from = finish + 1
		end
		return found
	end

	-- Whether a piece of code written between quotes has a word in it, apart from escapes such as \n
	local function hasWord(literal)
		return literal:gsub("\\.", ""):match("%a") ~= nil
	end

	local function failures(problems)
		return #problems == 0 and "" or ("\n" .. table.concat(problems, "\n"))
	end

	it("are written as literals, because xgettext reads the source and cannot run it", function()
		local problems = {}
		for _, code in ipairs(codeLines()) do
			for _, call in ipairs(calls(code.text)) do
				local first = code.text:sub(call.argument, call.argument + 1)
				if not (first:match("^[\"']") or first == "[[") then
					problems[#problems + 1] = ("%s:%d: %s() is not given a string literal"):format(code.file, code.line, call.name)
				end
			end
		end
		assert.equals("", failures(problems))
	end)

	it("are whole sentences, with no space at either end for a value to be appended to", function()
		local problems = {}
		for _, code in ipairs(codeLines()) do
			for _, call in ipairs(calls(code.text)) do
				local content = quoted(code.text, call.argument)
				if content and (content:match("^%s") or content:match("%s$")) then
					problems[#problems + 1] = ("%s:%d: \"%s\" starts or ends with a space; use a %%1 placeholder")
						:format(code.file, code.line, content)
				end
			end
		end
		assert.equals("", failures(problems))
	end)

	it("are not glued to words around them, because other languages order the words differently", function()
		local problems = {}
		for _, code in ipairs(codeLines()) do
			local list = calls(code.text)
			for index, call in ipairs(list) do
				local _, finish = quoted(code.text, call.argument)
				if finish then
					local before = select(2, code.text:sub(1, call.from - 1):match("([\"'])([^\"']*)%1%s*%.%.%s*$"))
					local after = select(2, code.text:sub(finish + 1):match("^%s*%)%s*%.%.%s*([\"'])([^\"']*)%1"))
					local neighbour = (before and hasWord(before) and before) or (after and hasWord(after) and after)
					if neighbour then
						problems[#problems + 1] = ("%s:%d: \"%s\" is joined to a translated string; use a %%1 placeholder")
							:format(code.file, code.line, neighbour)
					end

					-- Two translated strings in one expression, as in _("Stream") .. " (" .. n .. ")" .. _("pages")
					local following = list[index + 1]
					if following then
						local gap = code.text:sub(finish + 1, following.from - 1)
						local paragraphs = gap:match("^%s*%)%s*%.%.%s*\"[\\n]*\"%s*%.%.%s*$")
						if gap:find("..", 1, true) and not paragraphs then
							problems[#problems + 1] = ("%s:%d: two translated strings are joined; use one string with placeholders")
								:format(code.file, code.line)
						end
					end
				end
			end
		end
		assert.equals("", failures(problems))
	end)

	-- Some modules call _() while they load (ui/search_all.lua is one), which reads the translations of that moment
	it("are loaded before main.lua requires any other module", function()
		local first
		for text in readAll(helper.plugin_root .. "/main.lua"):gmatch("(.-)\r?\n") do
			if text:match("require") and not text:match("^%s*%-%-") then
				first = text
				break
			end
		end
		assert.equals('require("core.i18n").load()', first)
	end)

	it("do not stop _meta.lua from loading, which KOReader runs even when the plugin is disabled", function()
		local source = readAll(helper.plugin_root .. "/_meta.lua")
		assert.is_truthy(source:find('pcall(function()\n    require("core.i18n").load()\nend)', 1, true))
	end)
end)
