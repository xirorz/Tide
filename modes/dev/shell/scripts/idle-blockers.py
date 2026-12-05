#!/usr/bin/env python3
# Who is keeping the screen awake right now, for Tide's idle rules (Idle.qml):
#   [{"kind", "name", "cls", "rule"}]
# kind: "inhibitor" (a systemd "block idle" lock, e.g. Claude's "Keep computer awake"),
#       "window" (a window holding Hyprland's idle-inhibit), "game" or "video".
# rule: "game" / "video" for the built-in "always keeps awake" ones, else "".
# Games: a visible window from Steam/Proton, Lutris, Heroic or gamescope (or a child
# of those launchers), or with Hyprland's content type "game". Fullscreen video: a
# fullscreen window with content type "video", or fullscreen and holding idle-inhibit.
# Tide's own Stay awake isn't listed.
import json, os, re, subprocess

LAUNCHERS = re.compile(r"steam|lutris|heroic|gamescope|proton|wine", re.I)
GAME_CLASS = re.compile(r"^(steam_app_\d+|gamescope|steam_proton)$|^lutris|^heroic", re.I)


def run(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def parent_is_launcher(pid):
    for _ in range(8):
        try:
            with open(f"/proc/{pid}/stat") as fh:
                st = fh.read()
        except OSError:
            return False
        rp = st.rfind(")")
        if rp < 0:
            return False
        f = st[rp + 2:].split()
        if len(f) < 2:
            return False
        try:
            pid = int(f[1])
        except ValueError:
            return False
        if pid <= 1:
            return False
        try:
            with open(f"/proc/{pid}/comm") as fh:
                if LAUNCHERS.search(fh.read()):
                    return True
        except OSError:
            return False
    return False


def parse_inhibitors():
    items = []
    raw_json = run(["systemd-inhibit", "--list", "--json=short", "--no-pager"]).strip()
    if raw_json:
        try:
            data = json.loads(raw_json)
            if isinstance(data, list):
                for item in data:
                    if not isinstance(item, dict):
                        continue
                    what = str(item.get("what") or "")
                    who = str(item.get("who") or item.get("comm") or "")
                    comm = str(item.get("comm") or "")
                    if "idle" in what.split(":") and item.get("mode") == "block" and who != "Tide":
                        items.append({"kind": "inhibitor", "name": who, "cls": comm, "rule": ""})
                return items
        except ValueError:
            pass
    for line in run(["systemd-inhibit", "--list", "--no-legend", "--no-pager"]).splitlines():
        f = line.split()
        # WHO UID USER PID COMM WHAT WHY... MODE
        if len(f) >= 7 and "idle" in f[5].split(":") and f[-1] == "block" and f[0] != "Tide":
            items.append({"kind": "inhibitor", "name": f[0], "cls": f[4], "rule": ""})
    return items


def main():
    out = parse_inhibitors()
    try:
        clients = json.loads(run(["hyprctl", "clients", "-j"]) or "[]")
        shown = {m["activeWorkspace"]["id"] for m in json.loads(run(["hyprctl", "monitors", "-j"]) or "[]")}
    except (ValueError, KeyError, TypeError):
        clients, shown = [], set()
    for c in clients:
        cls = c.get("class", "")
        visible = c.get("workspace", {}).get("id") in shown and not c.get("hidden")
        full = bool(c.get("fullscreen"))
        game = visible and (GAME_CLASS.search(cls) or c.get("contentType") == "game" or parent_is_launcher(c.get("pid", 0)))
        video = full and (c.get("contentType") == "video" or c.get("inhibitingIdle"))
        if game:
            out.append({"kind": "game", "name": c.get("title") or cls, "cls": cls, "rule": "game"})
        elif video:
            out.append({"kind": "video", "name": cls, "cls": cls, "rule": "video"})
        elif c.get("inhibitingIdle"):
            out.append({"kind": "window", "name": cls, "cls": cls, "rule": ""})
    print(json.dumps(out))


if __name__ == "__main__":
    main()
