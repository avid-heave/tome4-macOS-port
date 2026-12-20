#!/usr/bin/env python3
"""Live terminal output for the Mac build scripts. Standard library only
(macOS's own python3 runs it, before anything else is installed).

  buildui.py run LABEL LOG -- CMD...
      Run CMD with its output going to LOG. On a terminal: a spinner and the
      time while it runs, then "✓ LABEL  12s". Elsewhere (CI logs): CMD's
      output as it comes, no log file.

  buildui.py make LOG OBJDIR OBJLIST REBUILD -- MAKE ARGS...
      Run make (output to LOG) with a progress bar: the engine's object files
      compiled out of those this build needs. OBJLIST is a file listing the
      object files, relative to OBJDIR, as written by build-native.py;
      REBUILD is "y" when the build flags changed (every file recompiles).
      Elsewhere: one line a minute.

Both exit with the command's status. On failure the caller shows the log.
Colour follows the terminal: off with NO_COLOR, on a dumb terminal or when
the output isn't a terminal. Ctrl+C stops the command and restores the
cursor; files already compiled are kept, so the next run continues.
"""
import os
import re
import shutil
import signal
import subprocess
import sys
import time

TTY = sys.stdout.isatty() and os.environ.get("TERM", "dumb") != "dumb"
COLOR = TTY and not os.environ.get("NO_COLOR")
UTF = TTY and "utf" in (sys.stdout.encoding or "").lower()


def sgr(code):
    return "\033[%sm" % code if COLOR else ""


BOLD, DIM, RED, GREEN, YELLOW, CYAN, RESET = (
    sgr(1), sgr(2), sgr(31), sgr(32), sgr(33), sgr(36), sgr(0))
OK = "✓" if UTF else "ok"
FAIL = "✗" if UTF else "x"
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏" if UTF else "|/-\\"
FULL, EMPTY = ("█", "░") if UTF else ("#", "-")
DOT = "·" if UTF else "-"
ANSI = re.compile(r"\033\[[0-9;]*m")


def dur(s):
    s = int(s)
    if s < 60:
        return "%ds" % s
    if s < 3600:
        return "%dm %02ds" % (s // 60, s % 60)
    return "%dh %02dm" % (s // 3600, s % 3600 // 60)


def cols():
    return max(40, shutil.get_terminal_size((80, 24)).columns)


def visible(s):
    return len(ANSI.sub("", s))


def fit(parts, width):
    """Join (text, droppable) parts; drop droppable ones from the end until
    the line fits, so it never wraps (a wrapped line can't be redrawn)."""
    parts = list(parts)
    while True:
        line = "".join(p for p, _ in parts)
        if visible(line) < width or not any(d for _, d in parts):
            return line
        for i in range(len(parts) - 1, -1, -1):
            if parts[i][1]:
                del parts[i]
                break


class Live:
    """One line redrawn in place; cursor hidden while it's shown."""

    def __enter__(self):
        if TTY:
            sys.stdout.write("\033[?25l")
        return self

    def draw(self, line):
        if TTY:
            sys.stdout.write("\r" + line + RESET + "\033[K")
            sys.stdout.flush()

    def clear(self):
        if TTY:
            sys.stdout.write("\r\033[K")

    def __exit__(self, *exc):
        if TTY:
            sys.stdout.write("\r\033[K\033[?25h")
            sys.stdout.flush()


def start(cmd, log):
    if log is None:
        return subprocess.Popen(cmd)
    with open(log, "w") as f:
        return subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT,
                                stdin=subprocess.DEVNULL)


def wait(proc, tick):
    """Call tick() until proc ends; Ctrl+C stops it. Returns its status."""
    try:
        while proc.poll() is None:
            tick()
            time.sleep(0.1)
        return proc.returncode
    except KeyboardInterrupt:
        proc.send_signal(signal.SIGINT)
        try:
            proc.wait(10)
        except subprocess.TimeoutExpired:
            proc.kill()
        return 130


def done_line(label, secs, extra=""):
    return "  %s%s%s %s  %s%s%s%s" % (GREEN, OK, RESET, label, DIM, dur(secs),
                                     extra, RESET)


def cmd_run(label, log, cmd):
    t0 = time.time()
    if not TTY:
        print("  " + label, flush=True)
        return subprocess.call(cmd)
    proc = start(cmd, log)
    with Live() as live:
        def tick():
            el = time.time() - t0
            frame = SPIN[int(el * 10) % len(SPIN)]
            live.draw(fit([("  %s%s%s " % (CYAN, frame, RESET), False),
                           (label, False),
                           ("  %s%s" % (DIM, dur(el)), True)], cols()))
        rc = wait(proc, tick)
    if rc == 0:
        print(done_line(label, time.time() - t0))
    return rc


# build-native.py's recipe prints one of these per file it compiles:
# "    CC  path/to/file.o" (C), "    CXX path/to/file.o" (C++),
# "    OBJC path/to/file.o" (Objective-C), and "    LINK t-engine" last.
COMPILED = re.compile(r"^\s+(CC|CXX|OBJC)\s+(\S+\.o)\s*$")
SUFFIX = {"CC": ".c", "CXX": ".cpp", "OBJC": ".m"}


def stale_objects(objdir, objs):
    """How many objects make will compile: missing, or older than a file they
    depend on (from the .d files the compiler writes) or than the build
    flags (build-config.json, beside OBJDIR)."""
    config = os.path.join(os.path.dirname(objdir), "build-config.json")
    n = 0
    for o in objs:
        path = os.path.join(objdir, o)
        try:
            t = os.path.getmtime(path)
        except OSError:
            n += 1
            continue
        try:
            with open(path[:-2] + ".d") as f:
                text = f.read().replace("\\\n", " ")
        except OSError:  # no dependency file: make will rebuild it
            n += 1
            continue
        # Only the first rule; the compiler's -MP adds empty "header.h:" rules
        # after it. "\ " is a space inside a path.
        rule = text.split("\n", 1)[0].replace("\\ ", "\0")
        deps = [d.replace("\0", " ") for d in rule.split(":", 1)[1].split()] \
            if ":" in rule else []
        for d in deps + [config]:
            d = os.path.join(objdir, d)
            try:
                if os.path.getmtime(d) > t:
                    n += 1
                    break
            except OSError:  # a header that's gone: make rebuilds it
                n += 1
                break
    return n


def cmd_make(log, objdir, objlist, rebuild, cmd):
    with open(objlist) as f:
        objs = f.read().split()
    if not objs:
        sys.exit("buildui.py: the build recipe lists no files: %s" % objlist)
    objset = set(objs)
    # TOME_UI_PASSES=2: a build that compiles every file twice
    passes = max(1, int(os.environ.get("TOME_UI_PASSES", "1") or 1))
    full = len(objs) * passes
    total = full if rebuild == "y" or passes > 1 else stale_objects(objdir, objs)
    fresh = total == full
    t0 = time.time()
    proc = start(cmd, log)
    seen, last, first_at, pos = [], "", None, 0
    state = {"lastline": -60.0}

    def scan():
        nonlocal pos, last, first_at, total
        try:
            with open(log, errors="replace") as f:
                f.seek(pos)
                chunk = f.read()
        except OSError:
            return
        # only whole lines; the rest is read next time
        cut = chunk.rfind("\n") + 1
        pos += len(chunk[:cut].encode("utf-8", "replace"))
        for line in chunk[:cut].splitlines():
            m = COMPILED.match(line)
            if m and m.group(2) in objset:
                seen.append(m.group(2))
                last = os.path.basename(m.group(2))[:-2] + SUFFIX[m.group(1)]
                if first_at is None:
                    first_at = time.time()
            elif line.strip().startswith("LINK"):
                last = "LINK"
        if len(seen) > total:  # more than the estimate: a full rebuild
            total = full

    def eta():
        n = len(seen)
        if first_at is None or n < 8 or total <= n:
            return ""
        spent = time.time() - first_at
        if spent < 20:
            return ""
        left = (total - n) * spent / n
        if left < 60:
            return "under a minute left"
        return "about %d min left" % round(left / 60 + 0.5)

    def status():
        n = min(len(seen), total)
        if last == "LINK":
            return n, "linking the game"
        if first_at is None:
            return n, "preparing: reading the build recipe"
        return n, last

    def tick_tty(live, frame):
        scan()
        el = time.time() - t0
        n, doing = status()
        pct = 100 * n // total if total else 100
        w = 24 if cols() >= 100 else 16
        filled = w * n // total if total else w
        bar = "%s%s%s%s%s" % (GREEN, FULL * filled, DIM, EMPTY * (w - filled),
                              RESET)
        spin = SPIN[frame % len(SPIN)]
        left = eta()
        parts = [("  %s%s%s " % (CYAN, spin, RESET), False),
                 (bar, False),
                 (" %s%3d%%%s" % (BOLD, pct, RESET), False),
                 ("  %d/%d files" % (n, total), True),
                 ("  %s%s%s" % (DIM, dur(el), RESET), True)]
        if left:
            parts.append(("  " + left, True))
        if doing:
            parts.append(("  %s%s %s%s" % (DIM, DOT, doing, RESET), True))
        live.draw(fit(parts, cols()))

    def tick_plain():
        scan()
        el = time.time() - t0
        if el - state["lastline"] >= 60:
            state["lastline"] = el
            n, doing = status()
            pct = 100 * n // total if total else 100
            print("  compiling: %d of %d files (%d%%), %s%s" % (
                n, total, pct, dur(el), ("; " + eta()) if eta() else ""),
                flush=True)

    if not fresh and TTY:
        print("  %s%d of %d files changed since the last build%s" % (
            DIM, total, full, RESET))
    if TTY:
        with Live() as live:
            frame = [0]

            def tick():
                frame[0] += 1
                if frame[0] % 3 == 0:  # redraw ~3 times a second
                    tick_tty(live, frame[0] // 3)
            rc = wait(proc, tick)
    else:
        rc = wait(proc, tick_plain)
    scan()
    if rc == 0:
        n = len(seen)
        what = ("%d files compiled" % n) if n else "nothing to recompile"
        print(done_line(what, time.time() - t0))
    return rc


def main(argv):
    if "--" not in argv:
        sys.exit(__doc__)
    i = argv.index("--")
    args, cmd = argv[1:i], argv[i + 1:]
    if args[:1] == ["run"] and len(args) == 3:
        return cmd_run(args[1], args[2], cmd)
    if args[:1] == ["make"] and len(args) == 5:
        return cmd_make(args[1], args[2], args[3], args[4], cmd)
    sys.exit(__doc__)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
