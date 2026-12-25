#!/usr/bin/env python3
# The game launcher's library (services/Games.qml), from local files only:
#   games.py            {"games": [...], "steamRunning": bool}
#   games.py running    the appids running now (a cheap check while the launcher is open)
#   games.py emulators  the known emulators: each one's platform, file types and launch
#                       arguments, copies found on this PC and game folders it suggests
# Emulators (~/.config/Tide/emulators.json, set up in the launcher's "Add a game or
# emulator"): each one's folders are scanned for its file types; a game launches as
# <program> <arguments with {rom}>. Settings stay in the emulator itself.
# Steam: installed games from each library's steamapps/appmanifest_*.acf (libraries
# listed in steamapps/libraryfolders.vdf), last played and playtime from the signed-in
# account's userdata/<id>/config/localconfig.vdf, art from the account's custom grid
# (userdata/<id>/config/grid) or appcache/librarycache/<appid>/. A game is running when
# Steam's launcher process for it (SteamLaunch AppId=<id>) exists.
import glob, json, os, re, shlex, shutil, subprocess, sys

STEAM = next((p for p in (os.path.expanduser("~/.local/share/Steam"), os.path.expanduser("~/.steam/steam"))
              if os.path.isdir(p)), "")
# installed things that aren't games
NOT_GAMES = re.compile(r"^(Proton|Steam Linux Runtime|Steamworks Common|SteamVR|Steam Audio)", re.I)


def vdf(text):
    """Valve's text KeyValues into nested dicts."""
    tokens = re.findall(r'"((?:[^"\\]|\\.)*)"|([{}])', text)
    root, stack, key = {}, [], None
    cur = root
    for s, brace in tokens:
        if brace == "{":
            new = {}
            cur[key] = new
            stack.append(cur)
            cur, key = new, None
        elif brace == "}":
            cur = stack.pop() if stack else root
        elif key is None:
            key = s
        else:
            cur[key] = s
            key = None
    return root


def read(p):
    try:
        with open(p, errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def libraries():
    data = vdf(read(f"{STEAM}/steamapps/libraryfolders.vdf")).get("libraryfolders", {})
    paths = [v.get("path") for v in data.values() if isinstance(v, dict) and v.get("path")]
    return paths or [STEAM]


def account():
    """The signed-in account's userdata folder (SteamID64 → account id)."""
    users = vdf(read(f"{STEAM}/config/loginusers.vdf")).get("users", {})
    for sid, u in users.items():
        if isinstance(u, dict) and u.get("MostRecent") == "1":
            return str(int(sid) - 76561197960265728)
    dirs = [d for d in glob.glob(f"{STEAM}/userdata/*") if os.path.basename(d) != "0"]
    return os.path.basename(max(dirs, key=os.path.getmtime)) if dirs else ""


def _as_int(v):
    try:
        return int(v or 0)
    except (TypeError, ValueError):
        return 0


def all_activity(primary_acct=""):
    """Aggregate Steam Playtime (+PlaytimeDisconnected) and LastPlayed across userdata accounts."""
    dirs = [d for d in glob.glob(f"{STEAM}/userdata/*") if os.path.isdir(d) and os.path.basename(d) not in ("0", "config")]
    if primary_acct:
        dirs.sort(key=lambda d: os.path.basename(d) != primary_acct)
    merged = {}
    for d in dirs:
        t = read(f"{d}/config/localconfig.vdf")
        if not t:
            continue
        apps = vdf(t).get("UserLocalConfigStore", {}).get("Software", {}).get("Valve", {}).get("Steam", {})
        apps = apps.get("apps") or apps.get("Apps") or {}
        for k, v in apps.items():
            if not isinstance(v, dict):
                continue
            mins = _as_int(v.get("Playtime")) + _as_int(v.get("PlaytimeDisconnected"))
            last = _as_int(v.get("LastPlayed"))
            cur = merged.get(k)
            if cur is None:
                merged[k] = {"Playtime": mins, "LastPlayed": last}
            else:
                if mins > cur["Playtime"]:
                    cur["Playtime"] = mins
                if last > cur["LastPlayed"]:
                    cur["LastPlayed"] = last
    return merged


def art(appid, acct):
    grid = f"{STEAM}/userdata/{acct}/config/grid"
    cache = f"{STEAM}/appcache/librarycache/{appid}"
    def first(*names, where=None):
        for n in names:
            hits = glob.glob(f"{grid}/{n}") if where == "grid" else glob.glob(f"{cache}/{n}") + glob.glob(f"{cache}/*/{n}")
            if hits:
                return hits[0]
        return ""
    return {
        "cover": first(f"{appid}p.png", f"{appid}p.jpg", where="grid") or first("library_600x900.jpg", "library_capsule.jpg"),
        "hero": first(f"{appid}_hero.png", f"{appid}_hero.jpg", where="grid") or first("library_hero.jpg"),
        "logo": first(f"{appid}_logo.png", where="grid") or first("logo.png"),
        "header": first("header.jpg", "library_header.jpg"),
    }


# platform → shown name, short badge, file types; emulator → platform, launch arguments, programs to look for
PLATFORMS = {
    "switch": ("Switch", "SWITCH", ["xci", "nsp", "nca", "nro", "nso"]),
    "switch2": ("Switch 2", "SWITCH 2", ["nup", "xci", "nsp", "nca", "nro", "nso"]),
    "3ds": ("Nintendo 3DS", "3DS", ["3ds", "cci", "cia", "cxi", "3dsx", "app"]),
    "ps2": ("PlayStation 2", "PS2", ["iso", "chd", "cso", "gz"]),
    "gc": ("GameCube / Wii", "GC", ["iso", "gcm", "gcz", "rvz", "wbfs", "ciso", "wad"]),
    "ps1": ("PlayStation", "PS1", ["cue", "chd", "pbp", "m3u"]),
    "gba": ("Game Boy Advance", "GBA", ["gba", "gb", "gbc"]),
    "psp": ("PSP", "PSP", ["iso", "cso", "pbp"]),
    "wiiu": ("Wii U", "WIIU", ["wua", "wud", "wux", "rpx"]),
    "ds": ("Nintendo DS", "DS", ["nds"]),
    "ps3": ("PlayStation 3", "PS3", ["iso", "pkg"]),
    "retro": ("RetroArch", "RETRO", ["zip", "7z", "nes", "sfc", "smc", "z64", "n64", "md", "gen", "sms", "pce"]),
}
EMULATORS = {
    "lichii": ("Lichii", "switch", "-f -g {rom}", ["lichii", "Lichii"], ""),       # an Eden fork (Switch and Switch 2)
    "eden": ("Eden", "switch", "-f -g {rom}", ["eden", "Eden"], "dev.eden_emu.eden"),
    "ryujinx": ("Ryujinx", "switch", "--fullscreen {rom}", ["ryujinx", "Ryujinx"], "io.github.ryubing.Ryujinx"),
    "citron": ("Citron", "switch", "-f -g {rom}", ["citron"], ""),
    "suyu": ("Suyu", "switch", "-f -g {rom}", ["suyu"], "org.suyu_emu.suyu"),
    "azahar": ("Azahar", "3ds", "{rom}", ["azahar"], "org.azahar_emu.Azahar"),
    "pcsx2": ("PCSX2", "ps2", "-batch -fullscreen -- {rom}", ["pcsx2-qt", "pcsx2"], "net.pcsx2.PCSX2"),
    "dolphin": ("Dolphin", "gc", "-b -e {rom}", ["dolphin-emu"], "org.DolphinEmu.dolphin-emu"),
    "duckstation": ("DuckStation", "ps1", "-batch -fullscreen -- {rom}", ["duckstation-qt", "duckstation"], "org.duckstation.DuckStation"),
    "mgba": ("mGBA", "gba", "-f {rom}", ["mgba-qt", "mgba"], "io.mgba.mGBA"),
    "ppsspp": ("PPSSPP", "psp", "--fullscreen {rom}", ["PPSSPPSDL", "ppsspp"], "org.ppsspp.PPSSPP"),
    "cemu": ("Cemu", "wiiu", "-f -g {rom}", ["Cemu", "cemu"], "info.cemu.Cemu"),
    "melonds": ("melonDS", "ds", "-f {rom}", ["melonDS"], "net.kuribo64.melonDS"),
    "rpcs3": ("RPCS3", "ps3", "--no-gui {rom}", ["rpcs3"], "net.rpcs3.RPCS3"),
    # RetroArch needs a core per system: put it in the arguments (-L /path/to/core.so)
    "retroarch": ("RetroArch", "retro", "-f -L CORE {rom}", ["retroarch"], "org.libretro.RetroArch"),
}
EMU_FILE = os.path.expanduser("~/.config/Tide/emulators.json")


# emulators that run more than one system (the first is the one in EMULATORS)
MORE_SYSTEMS = {"lichii": ["switch2"], "dolphin": [], "retroarch": []}


def find_programs(names, flatpak):
    """Where an emulator is installed: on PATH, as a Flatpak, or an AppImage in the usual places."""
    import shutil
    out = [shutil.which(n) for n in names if shutil.which(n)]
    if flatpak and shutil.which("flatpak"):
        try:
            if subprocess.run(["flatpak", "info", flatpak], capture_output=True).returncode == 0:
                out.append("flatpak run " + flatpak)
        except OSError:
            pass
    # programs that desktop entries launch (an AppImage or unpacked build anywhere)
    for f in glob.glob(os.path.expanduser("~/.local/share/applications/*.desktop")) + glob.glob("/usr/share/applications/*.desktop"):
        m = re.search(r"^Exec=\"?([^\"\s]+)", read(f), re.M)
        if m and os.path.basename(m.group(1)).lower().split(".")[0] in {n.lower() for n in names} and os.path.isfile(m.group(1)):
            out.append(m.group(1))
    for d in ("~/Applications", "~/.local/bin", "~/Downloads", "~/AppImages", "/opt"):
        for n in names:
            out += glob.glob(os.path.expanduser(f"{d}/*{n}*.AppImage")) + glob.glob(os.path.expanduser(f"{d}/{n}*/*.AppImage"))
    return list(dict.fromkeys(out))


def suggest_folders(emu, platform):
    """Game folders the emulator already knows (its qt-config.ini), and ROM folders named for the platform."""
    out = []
    for ini in glob.glob(os.path.expanduser(f"~/.config/{emu}*/qt-config.ini")) + glob.glob(os.path.expanduser(f"~/.config/{emu}-emu/qt-config.ini")):
        out += re.findall(r"gamedirs\\\d+\\path=(/[^\n]+)", read(ini))
    names = {platform, PLATFORMS[platform][1].lower()}
    for root in ("~/roms", "~/ROMs", "~/Games", "/mnt/*/roms", "/mnt/*/ROMs", "/mnt/*/Games"):
        for d in glob.glob(os.path.expanduser(root) + "/*"):
            b = os.path.basename(d).lower()
            if os.path.isdir(d) and (b in names or re.sub(r"\d+$", "", b) in names):
                out.append(d)
    return [d for d in dict.fromkeys(out) if os.path.isdir(d)]


def emulators_info():
    return {"platforms": {k: {"name": v[0], "short": v[1], "exts": v[2]} for k, v in PLATFORMS.items()},
            "emulators": [{"id": k, "name": v[0], "platform": v[1], "platforms": [v[1]] + MORE_SYSTEMS.get(k, []), "args": v[2], "exts": PLATFORMS[v[1]][2],
                           "found": find_programs(v[3], v[4]), "folders": suggest_folders(k, v[1])} for k, v in EMULATORS.items()]}


def cover_for(path, folder):
    """A cover next to the game (same name, .png/.jpg) or in a covers folder (by file
    name or by cleaned title)."""
    stem = os.path.splitext(os.path.basename(path))[0]
    here = os.path.dirname(path)
    dirs = [here] + [os.path.join(b, n) for b in (here, folder) for n in ("covers", "Covers", "icons", "Icons")]
    for d in dirs:
        for name in (stem, clean_title(os.path.basename(path))):
            for ext in ("png", "jpg", "jpeg", "webp"):
                c = os.path.join(d, f"{name}.{ext}")
                if os.path.isfile(c):
                    return c
    # loosely named pictures in a covers / icons folder ("bananza.jpg" for DonkeyKongBananza):
    # the picture's name inside the title, or a shared word of 4+ letters
    squash = lambda s: re.sub(r"[^a-z0-9]", "", s.lower())
    title = clean_title(os.path.basename(path))
    words = {w for w in re.findall(r"[a-z0-9]{4,}", title.lower())} | {squash(title)}
    for d in dirs[1:]:
        for f in sorted(glob.glob(os.path.join(d, "*"))):
            if f.rsplit(".", 1)[-1].lower() not in ("png", "jpg", "jpeg", "webp"):
                continue
            name = os.path.splitext(os.path.basename(f))[0]
            if (len(squash(name)) >= 4 and squash(name) in squash(title)) or words & set(re.findall(r"[a-z0-9]{4,}", name.lower())):
                return f
    return ""


def clean_title(name):
    t = os.path.splitext(name)[0]
    t = re.sub(r"\[[^\]]*\]|\([^)]*\)", "", t)      # [0100…][v0], (USA), (Rev 1)…
    t = re.sub(r"_+", " ", t)
    if " " not in t.strip():
        t = re.sub(r"\.+", " ", t)                   # Super.Mario.Bros → Super Mario Bros
    if " " not in t.strip():
        t = re.sub(r"(?<=[a-z])(?=[A-Z])", " ", t)   # DonkeyKongBananza → Donkey Kong Bananza
    t = re.sub(r"\s*\+\s*(update|dlc)\b.*$", "", t, flags=re.I)   # "… + Update 1.8.0"
    t = re.sub(r"\s+", " ", t).strip(" -")
    # catalog style "Legend of Zelda, The - Ocarina…" → "The Legend of Zelda - Ocarina…"
    t = re.sub(r"^(.+?), (The|A|An)\b", r"\2 \1", t)
    return t or name


def emulator_games():
    try:
        emus = json.load(open(EMU_FILE))
    except (OSError, ValueError):
        return []
    out = []
    for e in emus:
        for entry in e.get("folders", []):
            folder = entry.get("path", "") if isinstance(entry, dict) else entry
            plat = (entry.get("platform") if isinstance(entry, dict) else "") or e.get("platform", "")
            # the emulator's file types plus this folder's system's usual ones (a Switch 2
            # folder still finds .nup when the list was filled in for Switch)
            exts = {x.lower() for x in (e.get("exts") or [])} | set(PLATFORMS.get(plat, ("", "", []))[2])
            if not folder:
                continue
            for root, dirs, files in os.walk(folder):
                if root[len(folder):].count(os.sep) >= 3:
                    dirs[:] = []
                for f in files:
                    if f.rsplit(".", 1)[-1].lower() in exts:
                        path = os.path.join(root, f)
                        out.append({"id": "emu:" + e["id"] + ":" + path, "emulator": e["id"], "emuName": e.get("name", ""),
                                    "platform": plat, "title": clean_title(f), "path": path, "installed": True,
                                    "lastPlayed": 0, "playtime": 0, "running": False, "ready": True,
                                    "cover": cover_for(path, folder), "hero": "", "logo": "", "header": ""})
    return out


def app_types(appids):
    """Steam's own app type ("game", "application", "tool"…) for these appids, from the
    binary appcache/appinfo.vdf (format 28 or 29: entry headers, binary key-values,
    and from 29 on a string table at the end). Only the wanted entries are parsed."""
    import struct
    want, out = {int(a) for a in appids}, {}
    try:
        with open(f"{STEAM}/appcache/appinfo.vdf", "rb") as fh:
            data = fh.read()
    except OSError:
        return out
    if len(data) < 8:
        return out
    try:
        magic, _ = struct.unpack_from("<II", data, 0)
    except struct.error:
        return out
    v29 = magic == 0x07564429
    if magic not in (0x07564428, 0x07564429):
        return out
    pos = 8
    strings = []
    if v29:
        if len(data) < 16:
            return out
        try:
            (table,) = struct.unpack_from("<q", data, 8)
            pos = 16
            if table < 0 or table + 4 > len(data):
                return out
            n, = struct.unpack_from("<I", data, table)
            q = table + 4
            for _ in range(n):
                e = data.index(b"\0", q)
                strings.append(data[q:e].decode("utf-8", "replace"))
                q = e + 1
        except (struct.error, ValueError, OverflowError):
            return out

    def key(p):
        if v29:
            (i,) = struct.unpack_from("<I", data, p)
            return strings[i] if i < len(strings) else "", p + 4
        e = data.index(b"\0", p)
        return data[p:e].decode("utf-8", "replace"), e + 1

    def kv(p):
        obj = {}
        while True:
            t = data[p]; p += 1
            if t == 8:
                return obj, p
            k, p = key(p)
            if t == 0:
                obj[k], p = kv(p)
            elif t == 1:
                e = data.index(b"\0", p); obj[k] = data[p:e].decode("utf-8", "replace"); p = e + 1
            elif t in (2, 3, 4, 6):
                p += 4
            elif t in (7, 10):
                p += 8
            else:
                return obj, p

    while pos + 8 <= len(data) and want - out.keys():
        appid, size = struct.unpack_from("<II", data, pos)
        if appid == 0:
            break
        nxt = pos + 8 + size
        if appid in want:
            try:
                info, _ = kv(pos + 8 + 60)
                out[str(appid)] = (info.get("appinfo", {}).get("common", {}).get("type") or "").lower()
            except (IndexError, struct.error, ValueError):
                pass
        pos = nxt
    return out


LUTRIS = os.path.expanduser("~/.local/share/lutris")
MANUAL_FILE = os.path.expanduser("~/.config/Tide/games.json")
STATE_FILE = os.path.expanduser("~/.local/state/tide/games.json")


def lutris_games():
    """Lutris's installed games, read-only from its pga.db; covers and banners from its
    coverart and banners folders. They launch with `lutris lutris:rungameid/<id>`."""
    import sqlite3
    try:
        if json.load(open(STATE_FILE)).get("lutris") is False:      # Settings → Games → Lutris off
            return []
    except (OSError, ValueError):
        pass
    db = f"{LUTRIS}/pga.db"
    if not os.path.isfile(db):
        return []
    try:
        con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
        rows = con.execute("select id, name, slug, runner, lastplayed, playtime from games where installed = 1").fetchall()
        con.close()
    except sqlite3.Error:
        return []
    out = []
    for gid, name, slug, runner, last, hours in rows:
        img = lambda d: next((f for f in (f"{LUTRIS}/{d}/{slug}.jpg", f"{LUTRIS}/{d}/{slug}.png", os.path.expanduser(f"~/.cache/lutris/{d}/{slug}.jpg")) if os.path.isfile(f)), "")
        out.append({"id": f"lutris:{gid}", "platform": "lutris", "title": name, "installed": True, "runner": runner or "",
                    "command": ["lutris", f"lutris:rungameid/{gid}"], "lastPlayed": int(last or 0), "playtime": int(round((hours or 0) * 60)),
                    "running": False, "ready": True, "cover": img("coverart"), "hero": img("banners"), "logo": "", "header": ""})
    return out


def chosen_art(games):
    """Art picked in the launcher (scripts/artdb.py, ~/.local/state/tide/art.json) over
    the game's own."""
    try:
        with open(os.path.expanduser("~/.local/state/tide/art.json")) as f:
            picked = json.load(f)
    except (OSError, ValueError):
        return games
    for g in games:
        for kind, v in (picked.get(g.get("id", "")) or {}).items():
            if kind in ("cover", "hero") and os.path.isfile(v):
                g[kind] = v
    return games


DESKTOP_DIRS = (
    os.path.expanduser("~/.local/share/applications"),
    "/usr/share/applications",
)


def desktop_cwd(prog):
    """Working directory (Path=) from a matching .desktop entry, or prog's parent folder."""
    prog_norm = os.path.normpath(prog)
    prog_real = os.path.realpath(prog_norm)
    for d in DESKTOP_DIRS:
        for f in sorted(glob.glob(f"{d}/*.desktop")):
            t = read(f)
            em = re.search(r"^Exec=(.+)$", t, re.M)
            pm = re.search(r"^Path=(.+)$", t, re.M)
            if not em or not pm:
                continue
            try:
                parts = shlex.split(em.group(1))
            except ValueError:
                continue
            if parts and os.path.basename(parts[0]) == "env":
                parts = parts[1:]
                while parts and "=" in parts[0] and not parts[0].startswith("/"):
                    parts = parts[1:]
            if not parts:
                continue
            ebin = os.path.expanduser(parts[0])
            if os.path.normpath(ebin) == prog_norm or (os.path.exists(ebin) and os.path.realpath(ebin) == prog_real):
                cwd = os.path.expanduser(pm.group(1).strip())
                if os.path.isdir(cwd):
                    return cwd
    parent = os.path.dirname(prog_norm)
    return parent if os.path.isdir(parent) else ""


def manual_games():
    """Games added by hand in Settings → Games: a program, AppImage or script, launched directly."""
    try:
        items = json.load(open(MANUAL_FILE))
    except (OSError, ValueError):
        return []
    out = []
    for g in items if isinstance(items, list) else []:
        prog = os.path.expanduser(g.get("program", ""))
        if not prog:
            continue
        out.append({"id": "pc:" + g.get("id", prog), "platform": "pc", "title": g.get("name") or os.path.basename(prog), "installed": True,
                    "command": [prog] + (g.get("args") or []), "path": prog, "cwd": desktop_cwd(prog), "lastPlayed": 0, "playtime": 0, "running": False, "ready": True,
                    "cover": os.path.expanduser(g.get("cover", "")), "hero": "", "logo": "", "header": ""})
    return out


TIDE_STEAM = os.path.expanduser("~/.config/Tide/bin/tide-steam")


def steam_owned():
    """Owned games that aren't installed, from Tide's Steam helper (vendor/ugos-steam,
    through the running Steam client; it keeps the last answer when Steam is closed).
    Returns (games, note, helper_stats): note explains failures; helper_stats maps appid -> (minutes, last_played)."""
    if not os.access(TIDE_STEAM, os.X_OK):
        return [], "", {}
    try:
        r = subprocess.run([TIDE_STEAM, "--state", os.path.expanduser("~/.local/state/tide/steam"), "library"],
                           capture_output=True, text=True, timeout=25)
        d = json.loads(r.stdout or "{}")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return [], "Steam's full library isn't available right now, so only installed games show.", {}
    if "error" in d:
        return [], "Steam's full library isn't available right now (" + d["error"].get("code", "error") + "), so only installed games show.", {}
    acct = account() if STEAM else ""
    out = []
    helper_stats = {}
    for g in d.get("games", []):
        if "appid" not in g:
            continue
        appid = str(g["appid"])
        mins = _as_int(g.get("minutes_played"))
        last = _as_int(g.get("last_played"))
        if mins or last:
            cur = helper_stats.get(appid)
            helper_stats[appid] = (mins, last) if cur is None else (max(cur[0], mins), max(cur[1], last))
        if g.get("installed") or g.get("kind", "game") != "game":
            continue
        local = art(appid, acct)
        out.append({"id": "steam:" + appid, "appid": appid, "platform": "steam", "title": g.get("name", appid), "kind": "game",
                    "installed": False, "lastPlayed": last, "playtime": mins,
                    "running": False, "ready": True, "cover": local["cover"] or g.get("cover", ""), "hero": local["hero"],
                    "logo": local["logo"], "header": local["header"]})
    return out, ("Showing the last library Steam gave (Steam isn't running)." if d.get("stale") else ""), helper_stats


def running():
    try:
        out = subprocess.run(["ps", "-eo", "args"], capture_output=True, text=True).stdout
    except OSError:
        return []
    return sorted({m.group(1) for m in re.finditer(r"SteamLaunch AppId=(\d+)", out)})


def steam_running():
    try:
        return subprocess.run(["pgrep", "-x", "steam"], capture_output=True).returncode == 0
    except OSError:
        return False


def games(helper_stats=None):
    if not STEAM:
        return []
    acct = account()
    act = all_activity(acct)
    helper_stats = helper_stats or {}
    now = set(running())
    out, seen = [], set()
    for lib in libraries():
        for f in glob.glob(f"{lib}/steamapps/appmanifest_*.acf"):
            st = vdf(read(f)).get("AppState", {})
            appid, name = st.get("appid", ""), st.get("name", "")
            if not appid or appid in seen or NOT_GAMES.search(name):
                continue
            seen.add(appid)
            a = act.get(appid, {})
            h_mins, h_last = helper_stats.get(appid, (0, 0))
            last = max(_as_int(a.get("LastPlayed")), _as_int(st.get("LastPlayed")), h_last)
            playtime = max(_as_int(a.get("Playtime")), h_mins)
            out.append({"id": "steam:" + appid, "appid": appid, "platform": "steam", "title": name, "kind": "",
                        "installed": True, "lastPlayed": last, "playtime": playtime,
                        "running": appid in now,
                        # still downloading or updating (StateFlags without "fully installed")
                        "ready": (int(st.get("StateFlags") or 4) & 4) != 0 and int(st.get("StateFlags") or 4) & 0x400 == 0,
                        **art(appid, acct)})
    # Steam's app type: Blender, Lossless Scaling and the like are "application"
    kinds = app_types([g["appid"] for g in out])
    for g in out:
        g["kind"] = kinds.get(g["appid"], "")
    return out


PC_WRAPPERS = {
    "sh", "bash", "dash", "zsh", "fish", "env",
    "python", "python3", "node", "perl", "ruby",
    "setsid", "nohup", "gamemoderun", "gamescope", "mangohud", "prime-run", "uwsm-app", "flatpak",
}


def proc_snapshot(need_cmd=False):
    """Single /proc/[pid] scan returning (procs, cmds).
    procs maps pid -> (ppid, sid); cmds maps pid -> argv list when need_cmd is True."""
    self_pid = os.getpid()
    procs, cmds = {}, {}
    for d in glob.glob("/proc/[0-9]*/stat"):
        st = read(d)
        rp = st.rfind(")")
        if not st or rp < 0:
            continue
        f = st[rp + 2:].split()
        if len(f) < 4:
            continue
        try:
            pid = int(d.split("/")[2])
            ppid = int(f[1])
            sid = int(f[3])
        except ValueError:
            continue
        if pid == self_pid or ppid == self_pid:
            continue
        procs[pid] = (ppid, sid)
        if need_cmd:
            try:
                with open(f"/proc/{pid}/cmdline", "rb") as fh:
                    raw = fh.read().decode("utf-8", "replace")
                cmds[pid] = [a for a in raw.split("\0") if a]
            except OSError:
                pass
    return procs, cmds


def pids_for_root(root_pid, procs):
    """All PIDs descending from root_pid or sharing its session id."""
    kids = {root_pid} | {pid for pid, (_, sid) in procs.items() if sid == root_pid}
    changed = True
    while changed:
        changed = False
        for pid, (ppid, _) in procs.items():
            if ppid in kids and pid not in kids:
                kids.add(pid)
                changed = True
    return kids


def steam_appids_from_cmds(cmds):
    out = set()
    for argv in cmds.values():
        if "SteamLaunch" in argv:
            for a in argv:
                if a.startswith("AppId=") and a[6:].isdigit():
                    out.add(a[6:])
    return sorted(out)


def _match_prog(arg, prog, prog_norm, prog_real, prog_base):
    if arg == prog or os.path.normpath(arg) in (prog_norm, prog_real):
        return True
    if os.path.basename(arg) == prog_base and "/" in arg:
        try:
            return os.path.realpath(arg) == prog_real
        except OSError:
            return False
    return False


def active_status(tracked_raw):
    """Fast single-/proc scan for Steam appids, tracked Tide sessions, and external PC/emulator launches."""
    try:
        tracked_in = json.loads(tracked_raw or "{}")
        if not isinstance(tracked_in, dict):
            tracked_in = {}
    except ValueError:
        tracked_in = {}

    procs, cmds = proc_snapshot(need_cmd=True)
    # Ignore any interpreter running games.py itself so argv payloads cannot self-match.
    scan_cmds = {
        pid: argv for pid, argv in cmds.items()
        if argv and not any(a == "games.py" or a.endswith("/games.py") for a in argv[:4])
    }

    live_pids = set(procs)
    tracked_out = {}
    for gid, entry in tracked_in.items():
        try:
            tpid = int(entry.get("pid") if isinstance(entry, dict) else entry)
        except (TypeError, ValueError, AttributeError):
            tracked_out[gid] = False
            continue
        tracked_out[gid] = tpid > 0 and bool(pids_for_root(tpid, procs) & live_pids)

    matches = {}

    # External / wrapper-launched manual PC games
    try:
        with open(MANUAL_FILE) as fh:
            manual_items = json.load(fh)
    except (OSError, ValueError):
        manual_items = []
    pc_specs = []
    for g in manual_items if isinstance(manual_items, list) else []:
        prog = os.path.expanduser(g.get("program", ""))
        gid = "pc:" + g.get("id", prog)
        progs = [prog] if prog else []
        extra = g.get("matchPrograms")
        if isinstance(extra, list):
            for ep in extra:
                if isinstance(ep, str) and ep:
                    progs.append(os.path.expanduser(ep))
        for p in progs:
            p_norm = os.path.normpath(p)
            pc_specs.append((gid, p, p_norm, os.path.realpath(p_norm), os.path.basename(p_norm)))

    # External / CLI-launched emulator games (folder + hint aware; zero os.walk)
    try:
        with open(EMU_FILE) as fh:
            emus = json.load(fh)
    except (OSError, ValueError):
        emus = []
    emu_specs = []
    for e in emus if isinstance(emus, list) else []:
        eid = e.get("id", "")
        if not eid:
            continue
        hints = {eid.lower()}
        info = EMULATORS.get(eid)
        if info:
            hints.update(n.lower() for n in info[3] if n)
            if info[4]:
                hints.add(info[4].lower())
        e_prog = os.path.expanduser(e.get("program", ""))
        if e_prog:
            hints.add(os.path.basename(e_prog).lower())
        hints = {h for h in hints if len(h) >= 3}
        fspecs = []
        for entry in e.get("folders", []):
            folder = os.path.expanduser(entry.get("path", "") if isinstance(entry, dict) else entry)
            plat = (entry.get("platform") if isinstance(entry, dict) else "") or e.get("platform", "")
            exts = {x.lower().lstrip(".") for x in (e.get("exts") or [])} | set(PLATFORMS.get(plat, ("", "", []))[2])
            if folder and exts:
                fld = folder.rstrip("/")
                fspecs.append((fld, os.path.realpath(folder).rstrip("/"), exts))
        if fspecs and hints:
            emu_specs.append((eid, hints, fspecs))

    for pid, argv in scan_cmds.items():
        cmd0_base = os.path.basename(argv[0])
        is_wrap = cmd0_base in PC_WRAPPERS
        for gid, prog, prog_norm, prog_real, prog_base in pc_specs:
            tokens = argv[:4] if is_wrap else argv[:1]
            if any(_match_prog(tok, prog, prog_norm, prog_real, prog_base) for tok in tokens):
                matches.setdefault(gid, set()).add(pid)
        if emu_specs and len(argv) > 1:
            head_lc = " ".join(argv[:3] if is_wrap else argv[:1]).lower()
            for eid, hints, fspecs in emu_specs:
                if not any(h in head_lc for h in hints):
                    continue
                for arg in argv[1:]:
                    if arg.startswith("-") or "." not in arg:
                        continue
                    cand = os.path.expanduser(arg[7:] if arg.startswith("file://") else arg)
                    ext = cand.rsplit(".", 1)[-1].lower()
                    for fld, fld_real, exts in fspecs:
                        if ext not in exts:
                            continue
                        rom_path = ""
                        if cand.startswith(fld + "/"):
                            rom_path = cand
                        elif fld_real != fld and cand.startswith(fld_real + "/"):
                            rom_path = fld + cand[len(fld_real):]
                        if rom_path and os.path.isfile(cand):
                            matches.setdefault(f"emu:{eid}:{rom_path}", set()).add(pid)
                            break

    detected = {}
    for gid, pids in matches.items():
        roots = [p for p in pids if procs.get(p, (0, 0))[0] not in pids]
        detected[gid] = min(roots or pids)

    return {"steam": steam_appids_from_cmds(scan_cmds), "tracked": tracked_out, "detected": detected}


MANGOHUD_CONF = os.path.expanduser("~/.config/MangoHud/MangoHud.conf")
FPS_POSITIONS = ("off", "top-left", "top-right", "bottom-left", "bottom-right")
FPS_SIZES = {"small": 18, "medium": 24, "large": 32}


def mangohud_available():
    return os.path.isfile("/usr/share/vulkan/implicit_layer.d/MangoHud.x86_64.json") or (shutil.which("mangohud") is not None)


def render_fps_config(cfg):
    """Render minimal Steam-style MangoHud config (number only, no background, optional high contrast)."""
    if not isinstance(cfg, dict):
        cfg = {}
    pos = cfg.get("position", "off")
    if pos not in FPS_POSITIONS:
        pos = "off"
    contrast = bool(cfg.get("contrast", False))
    size_key = str(cfg.get("size", "medium")).lower()
    font_size = FPS_SIZES.get(size_key, 24)
    lines = [
        "# Managed by Tide (Settings -> Games -> FPS counter)",
        "fps_only",
        "background_alpha=0",
        "round_corners=0",
        "hud_no_margin",
        "offset_x=10",
        "offset_y=8",
        f"font_size={font_size}",
        f"position={pos if pos != 'off' else 'top-left'}",
        "text_outline",
        "text_outline_color=000000",
        f"text_outline_thickness={2.4 if contrast else 1.2}",
        f"text_color={'39FF14' if contrast else 'E5E5E5'}",
        f"alpha={1.0 if contrast else 0.80}",
        "toggle_hud=Shift_R+F12",
    ]
    if pos == "off":
        lines.append("no_display")
    return "\n".join(lines) + "\n"


def write_fps_config(cfg_raw, path=MANGOHUD_CONF):
    """Write MangoHud config in-place so running games reload via inotify without losing the watch."""
    if isinstance(cfg_raw, str):
        try:
            cfg = json.loads(cfg_raw or "{}")
        except ValueError:
            cfg = {}
    elif isinstance(cfg_raw, dict):
        cfg = cfg_raw
    else:
        cfg = {}
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    text = render_fps_config(cfg)
    with open(path, "w") as fh:
        fh.write(text)
    return {"ok": True, "path": path, "available": mangohud_available()}


THEME_FILE = os.path.expanduser("~/.config/Tide/modes/dev/theme.json")


def gamescope_available():
    return shutil.which("gamescope") is not None


def mangoapp_available():
    return shutil.which("mangoapp") is not None


def preferred_monitor_name():
    try:
        with open(THEME_FILE) as fh:
            return json.load(fh).get("monitor", "") or ""
    except (OSError, ValueError):
        return ""


def target_monitor_info(preferred=""):
    """Read native size, refresh rate, HDR and VRR capability for the target monitor."""
    fallback = {"name": "", "width": 1920, "height": 1080, "refresh": 60, "hdr": False, "vrr": False}
    try:
        monitors = json.loads(subprocess.run(["hyprctl", "monitors", "-j"], capture_output=True, text=True, timeout=5).stdout or "[]")
    except (OSError, ValueError, subprocess.TimeoutExpired):
        monitors = []
    if not isinstance(monitors, list) or not monitors:
        return fallback
    mon = None
    if preferred:
        mon = next((m for m in monitors if isinstance(m, dict) and m.get("name") == preferred), None)
    if mon is None:
        mon = next((m for m in monitors if isinstance(m, dict) and m.get("focused")), monitors[0])
    if not isinstance(mon, dict):
        return fallback
    hw = mon.get("hardwareDetails") or {}
    return {
        "name": mon.get("name", ""),
        "width": int(mon.get("width") or 1920),
        "height": int(mon.get("height") or 1080),
        "refresh": int(round(float(mon.get("refreshRate") or 60))),
        "hdr": bool(hw.get("hdr")),
        "vrr": bool(hw.get("vrrCapable") or mon.get("vrr")),
    }


def resolve_emulator_cmd(program, args_template, rom_path):
    """Build argv list for an emulator launch without intermediate shell expansion."""
    prog = str(program or "").strip()
    if prog.startswith("flatpak run "):
        base = shlex.split(prog)
    else:
        base = [os.path.expanduser(prog)] if prog else []
    try:
        tokens = shlex.split(args_template or "{rom}")
    except ValueError:
        tokens = ["{rom}"]
    return base + [t.replace("{rom}", rom_path or "") for t in tokens]


def build_gamescope_prefix(gs_cfg, mon, use_mangoapp=False):
    """Construct gamescope CLI flags matched to the monitor and user settings."""
    w = int((mon or {}).get("width") or 1920)
    h = int((mon or {}).get("height") or 1080)
    r = int((mon or {}).get("refresh") or 60)
    fullscreen = bool(gs_cfg.get("fullscreen", True))
    args = [
        "gamescope", "--backend", "wayland",
        "-W", str(w), "-H", str(h),
        "-w", str(w), "-h", str(h),
        "-r", str(r),
        "-f" if fullscreen else "-b",
    ]
    if fullscreen:
        args.append("--force-windows-fullscreen")
    if gs_cfg.get("exposeWayland", False):
        args.append("--expose-wayland")
    if gs_cfg.get("vrr", True) and (mon or {}).get("vrr"):
        args.append("--adaptive-sync")
    if gs_cfg.get("hdr", False) and (mon or {}).get("hdr"):
        args.append("--hdr-enabled")
    if use_mangoapp:
        args.append("--mangoapp")
    args.append("--")
    return args


def prepare_launch(spec, mon=None, has_gamescope=None, has_mangoapp=None, has_mangohud=None, lutris_running=False):
    """Resolve final (argv, env_updates, env_unset, cwd) for direct/emulator/lutris launches."""
    if has_gamescope is None:
        has_gamescope = gamescope_available()
    if has_mangoapp is None:
        has_mangoapp = mangoapp_available()
    if has_mangohud is None:
        has_mangohud = mangohud_available()

    if spec.get("command"):
        cmd = [str(x) for x in spec["command"]]
    else:
        cmd = resolve_emulator_cmd(spec.get("program", ""), spec.get("args", "{rom}"), spec.get("rom", ""))
    cwd = os.path.expanduser(spec.get("cwd", "") or "")
    gs_cfg = spec.get("gamescope") or {}
    mh_cfg = spec.get("mango") or {}

    use_gs = bool(gs_cfg.get("enabled")) and has_gamescope
    if spec.get("platform") == "lutris" and lutris_running:
        use_gs = False

    conf_file = os.path.expanduser(mh_cfg.get("configFile") or MANGOHUD_CONF)
    mh_on = bool(mh_cfg.get("enabled"))
    env_updates = {}
    env_unset = []

    if use_gs:
        expose_wl = bool(gs_cfg.get("exposeWayland", False))
        child_cmd = cmd if expose_wl else (["env", "-u", "EGL_PLATFORM"] + cmd)
        use_mapp = mh_on and has_mangoapp
        argv = build_gamescope_prefix(gs_cfg, mon, use_mangoapp=use_mapp) + child_cmd
        if bool(gs_cfg.get("hdr", False)) and bool((mon or {}).get("hdr")):
            env_updates["DXVK_HDR"] = "1"
        if use_mapp:
            env_updates["MANGOHUD_CONFIGFILE"] = conf_file
            env_unset.append("MANGOHUD")
        elif mh_on and has_mangohud:
            env_updates["MANGOHUD"] = "1"
            env_updates["MANGOHUD_CONFIGFILE"] = conf_file
    else:
        argv = cmd
        if mh_on and has_mangohud:
            env_updates["MANGOHUD"] = "1"
            env_updates["MANGOHUD_CONFIGFILE"] = conf_file

    return argv, env_updates, env_unset, cwd


def run_launch(spec_raw):
    spec = json.loads(spec_raw) if isinstance(spec_raw, str) else (spec_raw or {})
    gs_enabled = bool((spec.get("gamescope") or {}).get("enabled"))
    lutris_running = False
    if spec.get("platform") == "lutris":
        try:
            lutris_running = subprocess.run(["pgrep", "-x", "lutris"], capture_output=True).returncode == 0
        except OSError:
            lutris_running = False
    mon_pref = str(spec.get("monitor") or "").strip() or preferred_monitor_name()
    mon = target_monitor_info(mon_pref) if (gs_enabled and not lutris_running) else None
    argv, env_updates, env_unset, cwd = prepare_launch(spec, mon=mon, lutris_running=lutris_running)
    if not argv:
        raise SystemExit("No launch command specified")
    env = dict(os.environ)
    for k in env_unset:
        env.pop(k, None)
    env.update(env_updates)
    if cwd and os.path.isdir(cwd):
        os.chdir(cwd)
    os.execvpe(argv[0], argv, env)


if __name__ == "__main__":
    if sys.argv[1:] == ["running"]:
        print(json.dumps(running()))
    elif sys.argv[1:2] == ["active"]:
        print(json.dumps(active_status(sys.argv[2] if len(sys.argv) > 2 else "{}")))
    elif sys.argv[1:2] == ["fps-config"]:
        print(json.dumps(write_fps_config(sys.argv[2] if len(sys.argv) > 2 else "{}")))
    elif sys.argv[1:2] == ["run"] and len(sys.argv) > 2:
        run_launch(sys.argv[2])
    elif sys.argv[1:2] == ["window"] and len(sys.argv) > 2:
        # has the game opened a window yet? "<address> <fullscreen>" or "no"
        #   window PID           the process, its session, or descendants
        #   window steam APPID   Steam's launch of that game
        steam = sys.argv[2] == "steam" and len(sys.argv) > 3
        procs, cmds = proc_snapshot(need_cmd=steam)
        if steam:
            roots = [pid for pid, argv in cmds.items() if "SteamLaunch" in argv and f"AppId={sys.argv[3]}" in argv]
            kids = set()
            for r in roots:
                kids |= pids_for_root(r, procs)
        else:
            kids = pids_for_root(int(sys.argv[2]), procs)
        try:
            clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True).stdout or "[]")
        except (OSError, ValueError):
            clients = []
        wins = [c for c in clients if c.get("pid") in kids or (steam and c.get("class") == "steam_app_" + sys.argv[3])]
        win = min(wins, key=lambda c: bool(c.get("floating")), default=None)     # the main window, not a dialog
        print(f"{win['address']} {win.get('fullscreen', 0)}" if win else "no")
    elif sys.argv[1:] == ["emulators"]:
        print(json.dumps(emulators_info()))
    else:
        owned, note, helper_stats = steam_owned()
        print(json.dumps({"games": chosen_art(games(helper_stats) + owned + emulator_games() + lutris_games() + manual_games()), "steamRunning": steam_running(), "steamNote": note,
                          "lutrisFound": os.path.isfile(f"{LUTRIS}/pga.db"), "mangoFound": mangohud_available(),
                          "gamescopeFound": gamescope_available(),
                          "platforms": dict({k: {"name": v[0], "short": v[1]} for k, v in PLATFORMS.items()},
                                            lutris={"name": "Lutris", "short": "LUTRIS"}, pc={"name": "PC", "short": "PC"})}))
