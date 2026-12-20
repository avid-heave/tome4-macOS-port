# Instructions for Claude in this repository

This repository is the owner's native Apple silicon build of Tales of Maj'Eyal (ToME) 1.7.6. It started from a copy of a community port, taken at commit f7b841b after two audits. The owner designs; Claude builds. Start each session by reading the newest handoff document in the owner's claude.ai Project "TOME macOS port" (named `tome-macos-port-handoff-<session>.<revision>.md`, e.g. `tome-macos-port-handoff-1.0.md`: the first number is the session, the second counts corrections within it).

## Standing rule: no activity toward other people's projects

Two outside projects are involved:
- the community port this copy came from (Jadeiin/tome4-macos-arm64 on GitHub)
- the original game, Tales of Maj'Eyal by DarkGod / Netcore Games, with its te4.org site, forums and code server

Toward either one: no pull requests, issues, stars, forks, pushes, forum posts, @-mentions, or references to their issues in anything pushed here. Reading and downloading their public code is fine. Commits the community port adds after f7b841b are unreviewed: read them before taking any in.

## Branches and commits

- Push only to a feature branch (`claude/...`). Main holds what the owner has approved.
- Commit as `Claude <noreply@anthropic.com>` and end each message with `Co-Authored-By: Claude <noreply@anthropic.com>`.
- Nothing from the owner's other game port belongs here: no names, paths, files or wording.

## Working with the owner

- Lead with the conclusion, then any decision they need to make. Keep it short.
- Plain English, with a concrete example: a named character in a specific situation, not labels you made up.
- When they ask for a recommendation, give one, and act on it if nothing is lost by doing so.
- Wait for their go-ahead before changing the build when a change was proposed as a plan.
- Don't ask whether they've tested on their Mac. They report findings unprompted.
- Say plainly what has and hasn't run on a real Mac. Tested in Claude's workspace, or only on GitHub's Mac machines, is not tested on the owner's Mac.
- Batch changes into one build. The owner says when a batch goes out; a fix for something that stops them playing ships at once.
- Test as fully as possible before a batch reaches the owner; their play-testing is not how bugs get found. Every gameplay or interface change gets a game check in `tests/game/checks` (see `tests/game/README.md`), with a screenshot for anything visual that Claude looks at. Don't hand the owner chores: never list things they will obviously do anyway, such as trying a new feature or judging how it looks and feels. Mention something only if a check genuinely couldn't cover it and it could be broken.
- Raise the build number in `macos/VERSION` (`1.7.6-mac.N`) by hand, in the same commit as a change meant for the owner to play, and tell them the number.

## Build conventions

- The owner builds by double-clicking `build-mac-app.command`. It runs `scripts/build-macos.sh all`, which wraps the Python build scripts in numbered steps.
- `scripts/ui.sh` and `scripts/buildui.py` produce the terminal display. Keep their rules: plain output off a terminal, `NO_COLOR`, basic colours only, lines that never wrap, the cursor always restored, one log per step, and a red ✗ line with the log's errors on failure.
- `build-mac-app.command` and `scripts/ui.sh` must stay bash 3.2 code, and `buildui.py` must use only Python's standard library. Keep everything in the `.command` inside `main()`, because `git pull` can replace it while it runs.
- CI's release workflow (`.github/workflows/build.yml`) still calls the Python scripts directly. Their default behaviour must not change.
