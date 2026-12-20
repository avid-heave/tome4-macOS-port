-- Proves the game-check runner works in a real game, so later feature checks can rely on it.
return {
	name = "Check runner: turns, walking, spawning, messages, failures and screenshots",
	run = function(t)
		local p = t.player
		t.check(game.zone.short_name == "reknor-escape" and game.level.level == 1, "Not on the first floor")

		-- Turns pass while the player waits.
		local turn = game.turn
		t.wait_turns(2)
		t.check(game.turn > turn, "Game turns did not advance")
		t.log("two player turns passed, game turn "..turn.." -> "..game.turn)

		-- The player can walk to an empty grid.
		local x, y = t.free_spot_next_to(p)
		p:move(x, y)
		t.check(p.x == x and p.y == y, "Player did not walk to "..x..","..y)
		t.wait_turns(1)

		-- A spawned actor appears next to the player, then is cleaned up after the check.
		local dx, dy = t.free_spot_next_to(p)
		local dummy = t.spawn_dummy(dx, dy)
		local Map = require "engine.Map"
		t.check(game.level:hasEntity(dummy) and game.level.map(dx, dy, Map.ACTOR) == dummy,
			"Spawned dummy is not on the map")

		-- Messages reach the log and can be read back.
		game.log("Game check runner message.")
		t.check(t.saw_message("Game check runner message."), "Message log did not record the test message")

		-- A failing condition is reported as a failure.
		local caught = not pcall(t.check, false, "expected failure")
		t.check(caught, "A failed condition was not reported")

		-- Screenshots are saved.
		local file = t.screenshot("first-floor")
		t.check(fs.exists(file), "Screenshot file was not written")
	end,
}
