-- Game-check runner. Loaded inside a real game by scripts/check-first-floor.py --checks.
--
-- Each file in tests/game/checks/ returns a table:
--   return {
--     name = "Short description shown in the report",
--     run = function(t) ... end,
--   }
-- run() executes inside the live game, on the first floor, with a fresh dwarf Bulwark.
-- It may wait for frames and game turns; everything else is ordinary game Lua.
-- A check passes if run() returns without an error.
--
-- Helpers on t:
--   t.player                      the player actor
--   t.check(condition, message)   fail the check with message unless condition is true
--   t.log(message)                write a line to the report
--   t.wait_ms(ms)                 let the game run for ms milliseconds of real time
--   t.wait_turns(n)               let n player turns pass (the player waits)
--   t.free_spot_next_to(actor)    x, y of an empty grid next to actor
--   t.spawn(name, x, y, fields)   create a zone actor by its define_as name; fields are copied onto it
--   t.spawn_dummy(x, y)           a passive orc with 10000 life, for hitting things
--   t.messages()                  message-log lines since the check started, colour codes removed
--   t.saw_message(text)           true if any of those lines contains text (plain match)
--   t.screenshot(label)           save a picture of the whole screen to the check report
-- Actors made with spawn/spawn_dummy are removed after the check, pass or fail.
--
-- Lines printed (read by the Python side):
--   [GAME CHECK] start <id>
--   [GAME CHECK] note <id> :: <text>
--   [GAME CHECK] screenshot <id> :: <real path>
--   [GAME CHECK] pass <id> ms=<n>
--   [GAME CHECK] fail <id> :: <first line of the error>
--   [GAME CHECKS] done total=<n> passed=<n>

local DATA = "/data-native-floor-check/"
local CHECK_TIMEOUT_MS = 60000

local H = {}

local function now() return core.game.getTime() end

-- While the player is deciding what to do, the game normally stops ticking
-- until a key or mouse event arrives. While checks run, the runner switches the
-- engine to timed ticks (TICKS_PER_SECOND), so a waiting check always resumes.
local TICKS_PER_SECOND = 100
local function next_tick()
	coroutine.yield()
end

local function first_line(text)
	text = tostring(text or "")
	return (text:match("^[^\n]*") or text)
end

local function plain(text)
	text = tostring(text or "")
	local ok, cleaned = pcall(function() return text:removeColorCodes() end)
	return ok and cleaned or text
end

local function new_context(id, started)
	local t = {id = id, player = game.player, spawned = {}}
	local log_display = game.uiset and game.uiset.logdisplay
	t._mark = log_display and log_display.log and log_display.log[1] or nil

	local function over_time()
		if now() - started > CHECK_TIMEOUT_MS then
			error("Check took longer than "..(CHECK_TIMEOUT_MS / 1000).." seconds", 0)
		end
	end

	function t.check(condition, message)
		if not condition then error(message or "check failed", 2) end
		return condition
	end

	function t.log(message)
		print("[GAME CHECK] note "..id.." :: "..first_line(message))
	end

	function t.wait_ms(ms)
		local stop = now() + (ms or 0)
		repeat
			next_tick()
			over_time()
		until now() >= stop
	end

	local function wait_for_player_turn()
		local p = game.player
		while not (game.paused and p:enoughEnergy()) do
			next_tick()
			over_time()
		end
	end

	function t.wait_turns(n)
		local p = game.player
		wait_for_player_turn()
		for _ = 1, (n or 1) do
			local turn = game.turn
			p:useEnergy()
			repeat
				next_tick()
				over_time()
			until game.turn > turn and game.paused and p:enoughEnergy()
		end
	end

	function t.free_spot_next_to(actor)
		actor = actor or game.player
		for dx = -1, 1 do for dy = -1, 1 do
			local x, y = actor.x + dx, actor.y + dy
			if (dx ~= 0 or dy ~= 0) and game.level.map:isBound(x, y)
				and not game.level.map:checkAllEntities(x, y, "block_move", actor) then
				return x, y
			end
		end end
		error("No empty grid next to "..tostring(actor.name), 2)
	end

	function t.spawn(name, x, y, fields)
		local e = game.zone:makeEntityByName(game.level, "actor", name)
		t.check(e, "This zone has no actor called "..tostring(name))
		for k, v in pairs(fields or {}) do e[k] = v end
		game.zone:addEntity(game.level, e, "actor", x, y)
		t.spawned[#t.spawned + 1] = e
		return e
	end

	function t.spawn_dummy(x, y)
		return t.spawn("ORC", x, y, {name = "Check dummy", ai = "none", max_life = 10000, life = 10000, no_drops = true})
	end

	function t.messages()
		local out = {}
		local lines = log_display and log_display.log or {}
		for _, entry in ipairs(lines) do
			if entry == t._mark then break end
			table.insert(out, 1, plain(entry.str))
		end
		return out
	end

	function t.saw_message(text)
		for _, line in ipairs(t.messages()) do
			if line:find(text, 1, true) then return true end
		end
		return false
	end

	function t.screenshot(label)
		t.wait_ms(300) -- let the screen catch up with whatever the check just did
		local png = game:takeScreenshot()
		t.check(type(png) == "string" and #png > 8, "The screenshot came back empty")
		fs.mkdir("/game-checks")
		local safe_label = tostring(label):gsub("[^%w%-]", "-")
		local file = ("/game-checks/%s-%s.png"):format(id, safe_label)
		local f = fs.open(file, "w")
		f:write(png)
		f:close()
		print("[GAME CHECK] screenshot "..id.." :: "..tostring(fs.getRealPath(file)))
		return file
	end

	return t
end

local function cleanup(t)
	for _, e in ipairs(t.spawned) do
		pcall(function()
			if game.level:hasEntity(e) then game.level:removeEntity(e, true) end
			e.dead = true
		end)
	end
end

local function run_all(ids)
	local passed = 0
	for _, id in ipairs(ids) do
		print("[GAME CHECK] start "..id)
		local started = now()
		local loaded, load_error = loadfile(DATA.."check-"..id..".lua")
		local ok, err
		if not loaded then
			ok, err = false, load_error
		else
			local spec
			ok, spec = pcall(loaded)
			if ok and (type(spec) ~= "table" or type(spec.run) ~= "function") then
				ok, err = false, "The check file must return a table with a run function"
			elseif ok then
				local t = new_context(id, started)
				ok, err = xpcall(function() return spec.run(t) end, debug.traceback)
				cleanup(t)
			else
				err = spec
			end
		end
		if ok then
			passed = passed + 1
			print(("[GAME CHECK] pass %s ms=%d"):format(id, now() - started))
		else
			print("[GAME CHECK] fail "..id.." :: "..first_line(err))
			print("[GAME CHECK] detail "..id.."\n"..tostring(err))
		end
	end
	print(("[GAME CHECKS] done total=%d passed=%d"):format(#ids, passed))
end

function H.start(ids)
	print("[GAME CHECKS] starting total="..#ids)
	game:registerCoroutine("native-game-checks", coroutine.create(function()
		local ok, err = xpcall(function() run_all(ids) end, debug.traceback)
		core.game.setRealtime(0)
		if not ok then
			print("[GAME CHECKS] runner error :: "..first_line(err))
			print(tostring(err))
		end
	end))
	core.game.setRealtime(TICKS_PER_SECOND)
end

return H
