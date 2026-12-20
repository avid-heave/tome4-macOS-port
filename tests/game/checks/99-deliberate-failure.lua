-- Temporary: proves a failing check fails the test build. Never merged.
return {
	name = "Deliberate failure",
	run = function(t)
		t.wait_turns(1)
		t.check(t.player.life < 0, "Deliberate failure: the player is alive")
	end,
}
