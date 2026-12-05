#!/usr/bin/env python3
# Changes one shortcut in Tide's Hyprland config (Settings → Keybinds).
#   keybind-set.py <line> "<old keys>" "<new keys>"     e.g. 72 "SUPER + T" "SUPER + SHIFT + T"
# Refuses if another bind already uses the new keys. Keeps a daily backup
# (hyprland.lua.before-tide-YYYYMMDD), checks the config with Hyprland --verify-config
# and puts the old file back if it fails, then reloads Hyprland.
# Prints one JSON line: {"ok": true} or {"ok": false, "error": "..."}.
import fcntl, json, os, re, shutil, subprocess, sys, tempfile, time

PATH = os.path.expanduser("~/.config/Tide/hypr/hyprland.lua")
LOADER = os.path.expanduser("~/.config/hypr/hyprland.lua")


def norm(k):
    return " + ".join(p.strip().upper() if len(p.strip()) == 1 else p.strip() for p in k.split("+"))


def done(ok, error=""):
    print(json.dumps({"ok": ok, "error": error}))
    sys.exit(0)


def write_atomic(path, content, mode=0o644):
    parent = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(prefix=".hyprland.", suffix=".tmp", dir=parent)
    try:
        with os.fdopen(fd, "w") as f:
            f.write(content)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


if len(sys.argv) < 4:
    done(False, "Missing arguments.")
try:
    line_no = int(sys.argv[1])
except ValueError:
    done(False, "Invalid line number.")
old, new = sys.argv[2], sys.argv[3]
if not new.strip() or not re.fullmatch(r"[A-Za-z0-9_+:\- ]+", new):
    done(False, "Invalid key combination.")

with open(PATH + ".lock", "w") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    mode = os.stat(PATH).st_mode & 0o7777
    lines = open(PATH).read().split("\n")
    if not (0 < line_no <= len(lines)) or f'hl.bind("{old}"' not in lines[line_no - 1]:
        done(False, "The config changed since Settings read it. Reopen Keybinds and try again.")
    submap = None
    submap_of = {}
    binds = []
    for i, l in enumerate(lines, 1):
        sm = re.match(r'\s*hl\.define_submap\(\s*"([^"]+)"', l)
        if sm:
            submap = sm.group(1)
            continue
        if submap and re.match(r"\s*end\s*\)", l):
            submap = None
            continue
        submap_of[i] = submap
        m = re.match(r'\s*hl\.bind\("([^"]+)"', l)
        if m:
            binds.append((i, m.group(1)))
    target_submap = submap_of.get(line_no)
    for i, existing in binds:
        if i != line_no and submap_of.get(i) == target_submap and norm(existing).lower() == norm(new).lower():
            done(False, f"{new} is already used (line {i}).")

    backup = f"{PATH}.before-tide-{time.strftime('%Y%m%d')}"
    if not os.path.exists(backup):
        shutil.copy2(PATH, backup)
    before = "\n".join(lines)
    lines[line_no - 1] = lines[line_no - 1].replace(f'hl.bind("{old}"', f'hl.bind("{new}"', 1)
    write_atomic(PATH, "\n".join(lines), mode)
    try:
        r = subprocess.run(["Hyprland", "--verify-config", "-c", LOADER], capture_output=True, text=True, timeout=15)
        ok = "config ok" in (r.stdout + r.stderr)
    except (OSError, subprocess.SubprocessError):
        ok = False
    if not ok:
        write_atomic(PATH, before, mode)
        done(False, "Hyprland didn't accept that key, so nothing changed.")
    subprocess.run(["hyprctl", "reload"], capture_output=True)
    done(True)
