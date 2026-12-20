#!/bin/bash
# Build the native Apple silicon app of Tales of Maj'Eyal, in numbered steps.
#
#   bash scripts/build-macos.sh all        every step, then a summary
#   bash scripts/build-macos.sh STEP       one step: libraries, source,
#                                          compile, app, check, dmg
#
# build-mac-app.command runs "all" for the owner. It needs an Apple silicon
# Mac with Apple's Command Line Tools and Homebrew in /opt/homebrew. Homebrew
# supplies the game's libraries; packaging copies them into the app, so
# players don't need Homebrew.
#
# Output: dist/Tales of Maj'Eyal.app and dist/Tales-of-MajEyal-<build>-arm64.dmg.
# One log per step in logs/. Saves and settings are never touched.
#
# Env (optional): TOME_VERSION (build number; default: macos/VERSION),
# TOME_BUILD_JOBS (files compiled at a time; default: all CPU cores),
# TOME_VERBOSE=1 (show every command's output on a terminal too).
#
# bash 3.2 code, as macOS's /bin/bash is.
set -Eeuo pipefail  # -E: the ERR trap also works inside functions

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck source=scripts/ui.sh
. scripts/ui.sh

PY=/usr/bin/python3
BREW=/opt/homebrew/bin/brew
LOGS="$ROOT/logs"
APP="$ROOT/dist/Tales of Maj'Eyal.app"
BUILD="$ROOT/build/native"
STEPS=6
STEP_TITLE="starting"
mkdir -p "$LOGS"

stopped_at() { # LINE STATUS
  [ "$2" != 130 ] || exit 130
  printf '\n  build-macos.sh stopped at line %s (status %s), step: %s\n' \
    "$1" "$2" "$STEP_TITLE" >&2
  exit "$2"
}
trap 'stopped_at "$LINENO" "$?"' ERR
trap ui_stopped INT

step() { # N TITLE [NOTE]
  STEP_TITLE=$2
  ui_step "$1" "$STEPS" "$2" "${3:-}"
}

fail() { # MESSAGE [DETAIL LINES...]
  ui_fail "$1"
  shift
  local line
  for line in "$@"; do printf '    %s\n' "$line" >&2; done
  printf '\n' >&2
  exit 1
}

need_mac() {
  [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] ||
    fail "This builds only on an Apple silicon Mac, in a native (not Rosetta) Terminal."
}

game_version() { "$PY" -c 'import json; print(json.load(open("project.json"))["version"])'; }

build_number() {
  if [ -n "${TOME_VERSION:-}" ]; then printf '%s\n' "$TOME_VERSION"
  elif [ -s macos/VERSION ]; then tr -d ' \n' < macos/VERSION; echo
  else echo "$(game_version)-mac.dev"; fi
}

# [1/6] The libraries the game uses, from Homebrew
step_libraries() {
  [ -x "$BREW" ] || fail "Homebrew isn't installed in /opt/homebrew." \
    "It supplies the game's libraries. Install it from https://brew.sh," \
    "then run this again."
  local count
  count="$({ grep -c '^brew ' Brewfile || true; })"
  if HOMEBREW_NO_AUTO_UPDATE=1 "$BREW" bundle check --file=Brewfile --no-upgrade \
      > "$LOGS/mac-libraries.log" 2>&1; then
    ui_ok "Already installed"
  else
    ui_run "Installing the game's libraries" "$LOGS/mac-libraries.log" \
      "$BREW" bundle install --file=Brewfile --no-upgrade
  fi
  ui_info "$count libraries from the Brewfile ${UI_DOT} $BREW"
}

# [2/6] The official ToME source, checked against its fingerprint, and the
# porting patch
step_source() {
  local version archive label files
  version="$(game_version)"
  archive="$ROOT/downloads/$("$PY" -c 'import json; print(json.load(open("project.json"))["source_archive"])')"
  if [ -f "$archive" ]; then label="Checking the ToME $version source"
  else label="Downloading the ToME $version source"; fi
  ui_run "$label" "$LOGS/mac-source.log" "$PY" scripts/fetch-source.py
  ui_info "official archive, fingerprint matches ${UI_DOT} ${archive#"$ROOT/"}"
  ui_run "Applying the porting patch" "$LOGS/mac-patch.log" "$PY" scripts/patch-native.py
  files="$({ grep -c '^+++ ' patches/native-arm64.patch || true; })"
  ui_info "$files files patched, 2 Lua helpers added"
}

# [3/6] Compile the engine, with a progress bar
step_compile() {
  local jobs rebuild rc=0
  jobs="${TOME_BUILD_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
  ui_info "for arm64 ${UI_DOT} $jobs files at a time"
  # The recipe lists every file it compiles and says whether the build flags
  # changed (then every file recompiles).
  if ! "$PY" scripts/build-native.py --recipe-only > "$LOGS/mac-recipe.log" 2>&1; then
    ui_fail "Writing the build recipe: failed"
    ui_show_log "$LOGS/mac-recipe.log"
    exit 1
  fi
  rebuild="$(tail -1 "$LOGS/mac-recipe.log" | sed 's/^rebuild=//')"
  [ "$rebuild" = y ] || rebuild=n
  python3 "$UI_PY" make "$LOGS/mac-compile.log" "$BUILD/obj" "$BUILD/objects.txt" \
    "$rebuild" -- /usr/bin/make --no-print-directory -s -C "$BUILD" -j"$jobs" || rc=$?
  [ "$rc" = 0 ] || {
    [ "$rc" != 130 ] || ui_stopped
    ui_fail "Compiling ToME: failed"
    ui_show_log "$LOGS/mac-compile.log"
    exit "$rc"
  }
  [ -x "$BUILD/t-engine" ] || fail "Compiling finished but the game program is missing:" "$BUILD/t-engine"
  ui_info "the game program ${UI_DOT} $(/usr/bin/lipo -archs "$BUILD/t-engine" 2>/dev/null || echo '?')"
}

# [4/6] The app: game files, bundled libraries, signature
step_app() {
  local version res missing="" f size libs
  version="$(game_version)"
  ui_run "Building the app" "$LOGS/mac-app.log" \
    "$PY" scripts/package-native.py --bundled-only --build-version "$(build_number)"
  # The files the game can't start without, not just a finished compile
  res="$APP/Contents/Resources"
  for f in "$APP/Contents/MacOS/t-engine" "$APP/Contents/Info.plist" \
      "$res/bootstrap" "$res/game/engines" "$res/game/modules/tome-$version.team" \
      "$res/game/loader/native-display.lua" "$res/game/loader/native-lua51.lua" \
      "$res/game/thirdparty/jit"; do
    [ -e "$f" ] || missing="$missing ${f#"$APP/"}"
  done
  [ -z "$missing" ] || fail "The app is missing files the game needs to start:" $missing
  size="$(du -sh "$APP" | cut -f1 | tr -d ' ')"
  libs="$("$PY" -c 'import json, sys; print(len(json.load(open(sys.argv[1]))["runtime_libraries"]))' \
    "$res/runtime-libraries.json" 2>/dev/null || echo '?')"
  ui_info "$size ${UI_DOT} $libs bundled libraries ${UI_DOT} signed ad hoc"
}

# [5/6] Checks: arm64 only, links stay inside the app, libraries load
step_check() {
  ui_run "Architecture, links and signature" "$LOGS/mac-verify.log" \
    "$PY" scripts/verify-native.py
  ui_run "Loading the bundled libraries, also after moving the app" \
    "$LOGS/mac-runtime.log" "$PY" scripts/check-bundled-runtime.py
}

dmg_path() { echo "$ROOT/dist/Tales-of-MajEyal-$(build_number)-arm64.dmg"; }

# Run by step_dmg behind a spinner: the app and an Applications shortcut
make_dmg() {
  local dmg stage
  dmg="$(dmg_path)"
  rm -f "$ROOT"/dist/Tales-of-MajEyal-*-mac.*-arm64.dmg
  mkdir -p "$ROOT/build"
  stage="$(mktemp -d "$ROOT/build/dmg-stage.XXXXXX")"
  /usr/bin/ditto "$APP" "$stage/Tales of Maj'Eyal.app"
  ln -s /Applications "$stage/Applications"
  /usr/bin/hdiutil create -ov -volname "Tales of Maj'Eyal $(build_number)" \
    -srcfolder "$stage" -fs HFS+ -format UDZO "$dmg"
  rm -rf "$stage"
}

# [6/6] The disk image
step_dmg() {
  ui_run "Making the disk image" "$LOGS/mac-dmg.log" bash "$ROOT/scripts/build-macos.sh" _dmg
}

summary() { # START_SECONDS
  local dmg minimum
  dmg="$(dmg_path)"
  minimum="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' \
    "$APP/Contents/Info.plist" 2>/dev/null || echo '?')"
  printf '\n%s%s%s %s%s%s  %s%s%s\n' "$UI_G" "$UI_OK" "$UI_0" \
    "$UI_B" "Built Tales of Maj'Eyal $(build_number)" "$UI_0" \
    "$UI_D" "$(ui_dur $((SECONDS - $1)))" "$UI_0"
  ui_kv "Disk image" "$dmg"
  ui_kv "Size" "$(du -h "$dmg" | cut -f1 | tr -d ' ')"
  ui_kv "For" "arm64, macOS $minimum or later"
}

main() {
  local what="${1:-all}" start=$SECONDS
  case "$what" in
    _dmg) make_dmg; return ;;
    all|libraries|source|compile|app|check|dmg) need_mac ;;
    *) printf 'Usage: bash scripts/build-macos.sh all|libraries|source|compile|app|check|dmg\n' >&2
       exit 2 ;;
  esac
  case "$what" in
    all)
      step 1 "The game's libraries"; step_libraries
      step 2 "ToME source and the porting patch"; step_source
      step 3 "Compiling ToME" "the long part"; step_compile
      step 4 "Building the app"; step_app
      step 5 "Checking the app"; step_check
      step 6 "Disk image"; step_dmg
      summary "$start" ;;
    libraries) step 1 "The game's libraries"; step_libraries ;;
    source) step 2 "ToME source and the porting patch"; step_source ;;
    compile) step 3 "Compiling ToME" "the long part"; step_compile ;;
    app) step 4 "Building the app"; step_app ;;
    check) step 5 "Checking the app"; step_check ;;
    dmg) step 6 "Disk image"; step_dmg; summary "$start" ;;
  esac
}

main "$@"
