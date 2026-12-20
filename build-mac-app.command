#!/bin/bash
# Build the Tales of Maj'Eyal Mac app on this Mac, in one go.
#
# Double-click this file in Finder (it opens in Terminal), or run it in
# Terminal:  ./build-mac-app.command
#
# It checks for Apple's command-line tools, updates this folder to the
# newest code of its branch, builds ToME 1.7.6 for Apple silicon with the
# libraries from Homebrew, and opens the finished disk image. Logs go to
# the "logs" folder here. Saves and settings are never touched.
#
# Env (optional): TOME_NO_UPDATE=1 (build this folder as it is),
# TOME_NO_OPEN=1 (don't open the disk image at the end).
set -Eeuo pipefail  # -E: the ERR trap also works inside main()

# All of it inside a function, read in full before anything runs: the
# "git pull" below can replace this very file, and bash reads a script as
# it goes, so a changed file would otherwise run half-old, half-new lines.
main() {
  cd "$(dirname "$0")"
  HERE="$(pwd)"
  start=$SECONDS
  # shellcheck source=scripts/ui.sh
  . scripts/ui.sh

  stopped() {
    [ "$?" != 130 ] || exit 130  # Ctrl+C: build-macos.sh already said so
    ui_fail "The build stopped after $(ui_dur $((SECONDS - start)))."
    printf '    The red lines above say why. To get help, share them and the\n' >&2
    printf '    log file named there.\n\n' >&2
    exit 1
  }
  trap stopped ERR

  ui_title "Tales of Maj'Eyal ${UI_DOT} building the Mac app"

  # 1. A folder path the build can use (its build recipe can't handle spaces)
  case "$HERE" in
    *" "*)
      trap - ERR
      ui_fail "This folder's path has a space in it, which the build can't handle:"
      printf '    %s\n' "$HERE" >&2
      printf '    Move the folder somewhere without spaces, such as your home folder, and run it again.\n\n' >&2
      exit 1 ;;
  esac

  # 2. Apple's command-line tools (compiler, git, make)
  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install >/dev/null 2>&1 || true
    trap - ERR
    ui_fail "Apple's command-line tools aren't installed yet."
    printf '    A window has opened to install them. When it has finished, run this again.\n\n' >&2
    exit 1
  fi

  # 3. The newest code of this branch
  if [ -z "${TOME_NO_UPDATE:-}" ] && [ -d .git ]; then
    if out="$(git pull --ff-only 2>&1)"; then
      case "$out" in
        *"Already up to date"*) ui_ok "Code is up to date" ;;
        *) ui_ok "Got the newest code" ;;
      esac
    else
      ui_warn "Couldn't update; building the code that's here."
      printf '%s\n' "$out" | tail -3 | sed 's/^/    /' >&2
    fi
  fi
  export TOME_VERSION="${TOME_VERSION:-$(tr -d ' \n' < macos/VERSION 2>/dev/null || echo '?')}"
  ui_kv "Build" "$TOME_VERSION"
  subject="$(git log -1 --format=%s 2>/dev/null || true)"
  [ "${#subject}" -le 60 ] || subject="${subject:0:57}..."
  ui_kv "Code" "$(git rev-parse --short HEAD 2>/dev/null || echo '?')  $subject"
  ui_kv "Logs" "$HERE/logs"

  # 4. Build: libraries, ToME, the app, the disk image (prints its own progress)
  bash scripts/build-macos.sh all

  # 5. Done: open the disk image (drag the app to Applications to install)
  trap - ERR
  dmg="$HERE/dist/Tales-of-MajEyal-$TOME_VERSION-arm64.dmg"
  ui_kv "Next" "drag the app onto Applications in the window that opens"
  ui_kv "" "(replacing the old app keeps your saves, settings and add-ons)"
  printf '\n'
  [ -n "${TOME_NO_OPEN:-}" ] || open "$dmg"
}
main "$@"
exit
