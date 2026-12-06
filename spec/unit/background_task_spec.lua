local helper = require("helper")
local ui_stub = require("support.ui")

describe("BackgroundTask", function()
	local BackgroundTask, ui, clock, directory
	local children, next_pid, kills, can_fork, tmpnames

	local function step()
		local task = table.remove(ui.scheduled, 1)
		assert(task, "no scheduled task")
		clock = clock + task.seconds
		task.callback()
	end

	-- Runs the child's work in this process, as the forked copy would, and marks it finished.
	local function complete(pid)
		children[pid].work()
		children[pid].done = true
	end

	local function run(work, timeout)
		local results = {}
		local task = BackgroundTask.start(work, function(result)
			results[#results + 1] = { result = result }
		end, timeout)
		return task, results
	end

	before_each(function()
		helper.reset()
		directory = helper.tmpdir()
		ui = ui_stub.new()
		clock, next_pid = 0, 0
		can_fork = true
		children, kills, tmpnames = {}, {}, {}
		helper.global("os", setmetatable({
			tmpname = function()
				local path = directory .. "/task-" .. (#tmpnames + 1)
				tmpnames[#tmpnames + 1] = path
				helper.fs.write(path, "")
				return path
			end,
		}, { __index = os }))
		BackgroundTask = helper.load("services.background_task", {
			["ui/uimanager"] = ui.UIManager,
			["ui/time"] = {
				now = function() return clock end,
				s = function(seconds) return seconds end,
			},
			["ffi/posix_h"] = {},
			ffi = {
				os = "Test",
				C = {
					getpid = function() return 100 end,
					kill = function(pid)
						kills[#kills + 1] = pid
						children[pid].done = true
					end,
				},
			},
			["ffi/util"] = {
				runInSubProcess = function(work)
					if not can_fork then return nil end
					next_pid = next_pid + 1
					children[next_pid] = { work = work }
					return next_pid
				end,
				isSubProcessDone = function(pid)
					local child = children[pid]
					assert.is_nil(child.reaped, "must never reap or kill an already reaped PID")
					if child.done then
						child.reaped = true
						return true
					end
					return false
				end,
			},
		})
	end)

	after_each(helper.reset)

	it("hands back what the work returned, once it has finished, and removes its temporary file", function()
		local _, results = run(function()
			return { signature = "abc", nested = { 1, 2, "three" }, flag = true }
		end, 30)

		step()
		assert.same({}, results)

		complete(1)
		step()

		assert.same({ { result = { signature = "abc", nested = { 1, 2, "three" }, flag = true } } }, results)
		assert.is_false(helper.fs.exists(tmpnames[1]))
		assert.same({}, ui.scheduled)
	end)

	local failures = {
		{ "raised an error", function() error("boom") end },
		{ "returned nothing", function() end },
		{ "returned something that can't be passed back", function() return { callback = print } end },
	}
	for _, case in ipairs(failures) do
		it("hands back nil when the work " .. case[1], function()
			local _, results = run(case[2], 30)

			complete(1)
			step()

			assert.same({ {} }, results)
			assert.is_false(helper.fs.exists(tmpnames[1]))
		end)
	end

	it("hands back nil when the result file was damaged", function()
		local _, results = run(function() return { ok = true } end, 30)

		complete(1)
		helper.fs.write(tmpnames[1], "not an encoded value")
		step()

		assert.same({ {} }, results)
	end)

	it("stops a task that runs too long and hands back nil", function()
		local _, results = run(function() return { ok = true } end, 5)

		for _ = 1, 100 do
			if #results > 0 then break end
			step()
		end

		assert.same({ 1 }, kills)
		assert.same({ {} }, results)
		assert.is_false(helper.fs.exists(tmpnames[1]))
		assert.same({}, ui.scheduled)
	end)

	it("can be cancelled: the child is stopped, nothing is handed back and nothing is left scheduled", function()
		local task, results = run(function() return { ok = true } end, 30)

		task:cancel()
		task:cancel()

		assert.same({ 1 }, kills)
		assert.same({}, ui.scheduled)
		assert.same({}, results)
		assert.is_false(helper.fs.exists(tmpnames[1]))
	end)

	it("does not stop a child that has already finished when cancelled", function()
		local task, results = run(function() return { ok = true } end, 30)
		complete(1)

		task:cancel()

		assert.same({}, kills)
		assert.same({}, results)
	end)

	it("starts nothing when no process can be forked", function()
		can_fork = false

		local task, results = run(function() return true end, 30)

		assert.is_nil(task)
		assert.same({}, results)
		assert.same({}, ui.scheduled)
		assert.is_false(helper.fs.exists(tmpnames[1]))
	end)

	it("starts nothing where there is no temporary directory (Android)", function()
		helper.global("os", setmetatable({
			tmpname = function() error("no /tmp") end,
		}, { __index = os }))

		local task = run(function() return true end, 30)

		assert.is_nil(task)
		assert.same({}, children)
	end)

	it("tells whether tasks can run here, leaving no file behind", function()
		assert.is_true(BackgroundTask.available())
		assert.is_false(helper.fs.exists(tmpnames[1]))

		package.loaded["services.background_task"] = nil
		helper.global("os", setmetatable({
			tmpname = function() error("no /tmp") end,
		}, { __index = os }))
		BackgroundTask = require("services.background_task")
		assert.is_false(BackgroundTask.available())
	end)
end)
