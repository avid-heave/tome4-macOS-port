# Game checks

Automatic tests that run inside the real game. Every push to a `claude/` branch builds the app on GitHub's Mac, starts it, creates a dwarf Bulwark, enters the first floor, and runs every check in `checks/`. The owner's play-testing should find nothing that a check could have found.

## Adding a check for a feature

One file per feature in `checks/`, named so it sorts in a sensible order (`20-message-log-colours.lua`). The file returns a name and a `run` function:

```lua
return {
	name = "Shield Pummel stuns an adjacent orc",
	run = function(t)
		local x, y = t.free_spot_next_to(t.player)
		local orc = t.spawn_dummy(x, y)
		-- ...use the feature the way a player would...
		t.wait_turns(1)
		t.check(orc:hasEffect(orc.EFF_STUNNED), "The orc was not stunned")
		t.screenshot("after-pummel")
	end,
}
```

The helpers are listed at the top of `harness.lua`. Checks run one after another on the same character, so each check leaves the game as it found it. Spawned actors are removed automatically.

Things already on the floor when checks start:
- Norgan, the dwarf ally from the start of the game, stands nearby and attacks hostile monsters, including a spawned dummy. A check that counts damage or watches the log should allow for his attacks.
- The orc "NativeTargetDummy" from the built-in targeting test (`--talents`) is still standing next to the player.
- While checks run, the engine ticks on a timer (100 times a second) instead of waiting for key presses. Normal play is restored afterwards.

A visual feature gets a screenshot. Claude looks at it before the batch goes to the owner.

## Running

GitHub's Mac runs all checks on every push to a `claude/` branch (the "Play the game automatically" step). To run them on a Mac by hand, after a build:

```
/usr/bin/python3 scripts/check-first-floor.py --talents --checks
```

Add `--only 00-runner-self-test` to run one check.

Results go to `logs/game-checks-bundled-check.json`, with screenshots in `logs/game-checks/`. On GitHub, the screenshots are also printed into the job log as base64 between `=== SCREENSHOT <name>` and `=== END` lines, and saved as the `game-checks` artifact.

Without `--checks`, `check-first-floor.py` behaves exactly as before; the release workflow still uses it that way.
