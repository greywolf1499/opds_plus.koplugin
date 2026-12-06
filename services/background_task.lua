-- Runs a function in a forked copy of KOReader and hands its result back to the UI process, without a
-- trap widget: the user keeps reading and tapping while it runs. Used to check saved catalog pages
-- with the server after they were shown.
--
-- The child writes its result, encoded with LuaJIT's string.buffer, to a temporary file (a pipe could
-- fill up and block it before it exits); the UI process polls for the child to finish.
local UIManager = require("ui/uimanager")
local FFIUtil = require("ffi/util")
local ffi = require("ffi")
local time = require("ui/time")
local buffer = require("string.buffer")
require("ffi/posix_h")

if ffi.os == "Linux" then
	-- pcall: a no-op if KOReader already declares it.
	pcall(ffi.cdef, "int prctl(int, ...);")
end

local BackgroundTask = {}

local POLL_INTERVAL = 0.2
local available

--- Whether tasks can run here: they need a temporary directory, which Android lacks.
function BackgroundTask.available()
	if available == nil then
		local ok, path = pcall(os.tmpname)
		available = ok and path ~= nil
		if available then
			os.remove(path)
		end
	end
	return available
end

local function readResult(path)
	local file = io.open(path, "rb")
	local data = file and file:read("*a")
	if file then
		file:close()
	end
	os.remove(path)
	if not data or data == "" then
		return nil
	end
	local ok, result = pcall(buffer.decode, data)
	return ok and result or nil
end

--- Start `work` in a subprocess.
-- @param work function Runs in the child; its return value (plain data: tables, strings, numbers,
-- booleans) is handed back
-- @param on_done function(result) Called in the UI process with that value, or nil when the work failed,
-- ran longer than `timeout` seconds or returned something that can't be passed back; never after cancel()
-- @param timeout number Seconds before the child is stopped
-- @return table|nil The task (task:cancel() stops it), or nil when no subprocess could be started
function BackgroundTask.start(work, on_done, timeout)
	-- os.tmpname() raises where /tmp does not exist (Android).
	local has_path, path = pcall(os.tmpname)
	if not has_path or not path then
		return nil
	end
	local parent = ffi.C.getpid()
	local pid = FFIUtil.runInSubProcess(function()
		if ffi.os == "Linux" then
			-- Die with the UI process (PR_SET_PDEATHSIG = 1, SIGKILL = 9); bail out if it is already gone.
			local word = ffi.typeof("unsigned long")
			if ffi.C.prctl(1, word(9), word(0), word(0), word(0)) ~= 0 or ffi.C.getppid() ~= parent then
				return
			end
		end
		local ok, result = pcall(work)
		if not ok or result == nil then
			return
		end
		local encoded, data = pcall(buffer.encode, result)
		if not encoded then
			return
		end
		local file = io.open(path, "wb")
		if file then
			file:write(data)
			file:close()
		end
	end)
	if not pid then
		os.remove(path)
		return nil
	end

	local task = { pid = pid }
	local deadline = time.now() + time.s(timeout)
	local poll

	local function stop()
		if not FFIUtil.isSubProcessDone(pid) then
			-- The child has no descendants, so kill its PID directly: it may not have reached
			-- runInSubProcess's process group setup yet.
			ffi.C.kill(pid, 9)
			FFIUtil.isSubProcessDone(pid, true)
		end
		os.remove(path)
	end

	poll = function()
		if task.finished then
			return
		end
		if FFIUtil.isSubProcessDone(pid) then
			task.finished = true
			on_done(readResult(path))
		elseif time.now() > deadline then
			task.finished = true
			stop()
			on_done(nil)
		else
			UIManager:scheduleIn(POLL_INTERVAL, poll)
		end
	end

	function task.cancel()
		if task.finished then
			return
		end
		task.finished = true
		UIManager:unschedule(poll)
		stop()
	end

	UIManager:scheduleIn(POLL_INTERVAL, poll)
	return task
end

return BackgroundTask
