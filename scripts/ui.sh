# Terminal output for the Mac build scripts (sourced; bash 3.2 compatible,
# as macOS's /bin/bash is). Live lines (spinner, progress bar) are in
# buildui.py; this file prints the lines that stay.
#
# Colour only on a terminal, never with NO_COLOR or TERM=dumb; ✓ ✗ symbols
# only in a UTF-8 locale. Off a terminal (CI logs) everything is plain text.

UI_TTY=0
if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ]; then UI_TTY=1; fi
if [ "$UI_TTY" = 1 ] && [ -z "${NO_COLOR:-}" ]; then
  UI_B=$'\033[1m' UI_D=$'\033[2m' UI_R=$'\033[31m' UI_G=$'\033[32m'
  UI_Y=$'\033[33m' UI_C=$'\033[36m' UI_0=$'\033[0m'
else
  UI_B='' UI_D='' UI_R='' UI_G='' UI_Y='' UI_C='' UI_0=''
fi
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
  *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) UI_OK='✓' UI_X='✗' UI_WARN='!' UI_DOT='·' ;;
  *) UI_OK='ok' UI_X='x' UI_WARN='!' UI_DOT='-' ;;
esac
[ "$UI_TTY" = 1 ] || { UI_OK='ok' UI_X='x' UI_DOT='-'; }

UI_PY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/buildui.py"

ui_dur() { # SECONDS -> "45s", "3m 05s", "1h 02m"
  local s=$1
  if [ "$s" -lt 60 ]; then printf '%ds' "$s"
  elif [ "$s" -lt 3600 ]; then printf '%dm %02ds' $((s / 60)) $((s % 60))
  else printf '%dh %02dm' $((s / 3600)) $((s % 3600 / 60)); fi
}

# Title of the whole run
ui_title() { printf '\n%s%s%s\n' "$UI_B" "$*" "$UI_0"; }

# "[3/6] Compiling ToME" (plain: "==> [3/6] ..." as before)
ui_step() { # N TOTAL TITLE [NOTE]
  if [ "$UI_TTY" = 1 ]; then
    printf '\n%s%s[%d/%d]%s %s%s%s' "$UI_B" "$UI_C" "$1" "$2" "$UI_0" "$UI_B" "$3" "$UI_0"
    [ -z "${4:-}" ] || printf '  %s%s%s' "$UI_D" "$4" "$UI_0"
    printf '\n'
  else
    printf '\n==> [%d/%d] %s%s\n' "$1" "$2" "$3" "${4:+ ($4)}"
  fi
}

ui_ok()   { printf '  %s%s%s %s\n' "$UI_G" "$UI_OK" "$UI_0" "$*"; }
ui_info() { printf '    %s%s%s\n' "$UI_D" "$*" "$UI_0"; }
ui_warn() { printf '  %s%s%s %s%s%s\n' "$UI_Y$UI_B" "$UI_WARN" "$UI_0" "$UI_Y" "$*" "$UI_0" >&2; }
ui_fail() { printf '\n  %s%s %s%s\n' "$UI_R$UI_B" "$UI_X" "$*" "$UI_0" >&2; }

# A label and value pair for summaries: "  Disk image   path"
ui_kv() { printf '  %s%-13s%s %s\n' "$UI_D" "$1" "$UI_0" "$2"; }

# After a failed command: the log's error lines (or its last lines), then
# where the whole log is.
ui_show_log() { # LOG
  local log=$1 errs
  [ -s "$log" ] || return 0
  errs="$(grep -E '(^|[^a-z])(error|Error|ERROR)[: ]|fatal:|\*\*\*' "$log" | head -12 || true)"
  if [ -n "$errs" ]; then
    printf '    %sThe errors:%s\n' "$UI_D" "$UI_0" >&2
    printf '%s\n' "$errs" | cut -c1-240 | sed "s/^/    $UI_R/; s/\$/$UI_0/" >&2
  else
    printf '    %sThe last lines:%s\n' "$UI_D" "$UI_0" >&2
    tail -20 "$log" | cut -c1-240 | sed 's/^/    /' >&2
  fi
  printf '    %sWhole log:%s %s\n' "$UI_D" "$UI_0" "$log" >&2
}

# Run a command quietly behind a spinner (output in LOG); on failure show the
# log and stop. Off a terminal, or with TOME_VERBOSE=1, its output shows as
# it comes.
ui_run() { # LABEL LOG CMD...
  local label=$1 log=$2 rc=0
  shift 2
  if [ "$UI_TTY" = 1 ] && [ -z "${TOME_VERBOSE:-}" ]; then
    python3 "$UI_PY" run "$label" "$log" -- "$@" || rc=$?
  else
    printf '  %s\n' "$label"
    "$@" || rc=$?
  fi
  [ "$rc" = 0 ] && return 0
  [ "$rc" = 130 ] && ui_stopped
  ui_fail "$label: failed"
  [ "$UI_TTY" = 1 ] && [ -z "${TOME_VERBOSE:-}" ] && ui_show_log "$log"
  exit "$rc"
}

ui_stopped() {
  printf '\n  %s%s Stopped.%s Run it again to start over.\n' \
    "$UI_Y$UI_B" "$UI_WARN" "$UI_0" >&2
  exit 130
}
