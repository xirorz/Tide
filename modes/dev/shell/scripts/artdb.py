#!/usr/bin/env python3
# Game art from SteamGridDB (the game launcher: right-click a game → Choose art).
# A free API key from steamgriddb.com (Settings → Games) is kept in
# ~/.local/state/tide/steamgriddb-key (only you can read it). Picked art is downloaded
# to ~/.local/share/tide/art/ and remembered per game in ~/.local/state/tide/art.json
# ({game id: {cover, hero}}), which scripts/games.py puts over the game's own art.
#
#   artdb.py has-key                     true / false
#   artdb.py set-key                     the key on standard input ("" removes it)
#   artdb.py find <kind> <title> [appid] [adult] [page]
#                                        {match: the game SteamGridDB found, total,
#                                        items: [{thumb, url}] (50 a page, from 0)};
#                                        kind: cover (600x900) | hero (wide banner);
#                                        adult: 1 includes adult art
#   artdb.py set <game id> <kind> <url>  download it and use it for that game
#   artdb.py reset <game id>             back to the game's own art
import fcntl, hashlib, json, os, sys, urllib.parse, urllib.request
from pathlib import Path

STATE = Path.home() / ".local/state/tide"
KEY = STATE / "steamgriddb-key"
CHOSEN = STATE / "art.json"
ART = Path.home() / ".local/share/tide/art"
API = "https://www.steamgriddb.com/api/v2"


def is_sgdb_url(url):
    try:
        u = urllib.parse.urlparse(str(url or ""))
    except ValueError:
        return False
    host = (u.hostname or "").lower()
    return u.scheme == "https" and (host == "steamgriddb.com" or host.endswith(".steamgriddb.com"))


class SafeRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urllib.parse.urljoin(req.full_url, newurl)
        if not is_sgdb_url(target):
            raise urllib.error.URLError("Unsafe redirect target")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


OPENER = urllib.request.build_opener(SafeRedirect)


def out(v):
    print(json.dumps(v))


def key():
    try:
        return KEY.read_text().strip()
    except OSError:
        return ""


def get(path):
    req = urllib.request.Request(API + path, headers={"Authorization": "Bearer " + key(), "User-Agent": "Tide"})
    with OPENER.open(req, timeout=15) as r:
        return json.load(r)


def find(kind, title, appid="", adult=False, page=0):
    if not key():
        return out({"error": "Add your SteamGridDB API key in Settings → Games first"})
    what = "grids" if kind == "cover" else "heroes"
    q = "?" + "&".join((["dimensions=600x900"] if kind == "cover" else []) + (["nsfw=any"] if adult else []) + [f"page={page}"])
    match = ""
    try:
        d = None
        if appid and appid.isdigit():
            try:
                d = get(f"/{what}/steam/{appid}{q}")
                match = title
            except urllib.error.HTTPError:
                d = None
        if not d or not d.get("data"):
            s = get("/search/autocomplete/" + urllib.parse.quote(title, safe=""))
            if not s.get("data"):
                return out({"error": f"SteamGridDB doesn't know \"{title}\". Try another name above."})
            match = s["data"][0].get("name", "")
            d = get(f"/{what}/game/{s['data'][0]['id']}{q}")
    except urllib.error.HTTPError as e:
        return out({"error": "SteamGridDB refused the key (check it in Settings → Games)" if e.code in (401, 403) else f"SteamGridDB answered {e.code}"})
    except (urllib.error.URLError, TimeoutError, ValueError) as e:
        return out({"error": "Couldn't reach SteamGridDB"})
    items = [{"thumb": a.get("thumb") or a.get("url"), "url": a.get("url")}
             for a in d.get("data", []) if a.get("url") and (adult or not a.get("nsfw")) and not a.get("humor")]
    out({"match": match, "items": items, "total": d.get("total", len(items)), "more": len(d.get("data", [])) >= d.get("limit", 50)})


def chosen():
    try:
        return json.loads(CHOSEN.read_text())
    except (OSError, ValueError):
        return {}


def save(c):
    STATE.mkdir(parents=True, exist_ok=True)
    tmp = CHOSEN.with_name(f".{CHOSEN.name}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps(c, indent=1))
    tmp.replace(CHOSEN)


def set_art(gid, kind, url):
    if not is_sgdb_url(url):
        return out({"error": "Not a SteamGridDB picture"})
    u = urllib.parse.urlparse(url)
    ext = os.path.splitext(u.path)[1].lower()
    ext = ext if ext in (".png", ".jpg", ".jpeg", ".webp") else ".png"
    ART.mkdir(parents=True, exist_ok=True)
    dest = ART / (hashlib.sha1(gid.encode()).hexdigest()[:16] + "-" + kind + ext)
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Tide"})
        with OPENER.open(req, timeout=30) as r:
            data = r.read(30_000_001)
    except (urllib.error.URLError, TimeoutError):
        return out({"error": "Couldn't download it"})
    if len(data) > 30_000_000:
        return out({"error": "Picture is too large (over 30 MB)"})
    if not data:
        return out({"error": "Couldn't download it"})
    tmp = dest.with_name(f".{dest.name}.{os.getpid()}.tmp")
    try:
        tmp.write_bytes(data)
        tmp.replace(dest)
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise
    STATE.mkdir(parents=True, exist_ok=True)
    with open(STATE / "art.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        c = chosen()
        old = (c.get(gid) or {}).get(kind)
        c.setdefault(gid, {})[kind] = str(dest)
        save(c)
        if old and old != str(dest):
            try:
                old_p = Path(old)
                if old_p.resolve().parent == ART.resolve():
                    old_p.unlink(missing_ok=True)
            except OSError:
                pass
    out({"ok": True, "path": str(dest)})


def reset(gid):
    """Back to the game's own art."""
    STATE.mkdir(parents=True, exist_ok=True)
    with open(STATE / "art.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        c = chosen()
        g = c.get(gid, {})
        for kind in ("cover", "hero"):
            p = g.pop(kind, None)
            if p:
                try:
                    old_p = Path(p)
                    if old_p.resolve().parent == ART.resolve():
                        old_p.unlink(missing_ok=True)
                except OSError:
                    pass
        if gid in c and not g:
            del c[gid]
        save(c)
    out({"ok": True})


def main(a):
    if a[:1] == ["has-key"]:
        return out(bool(key()))
    if a[:1] == ["set-key"]:
        k = sys.stdin.readline().strip()
        STATE.mkdir(parents=True, exist_ok=True)
        if not k:
            KEY.unlink(missing_ok=True)
        else:
            tmp = KEY.with_name(f".{KEY.name}.{os.getpid()}.tmp")
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            try:
                with os.fdopen(fd, "w") as f:
                    f.write(k + "\n")
                os.chmod(tmp, 0o600)
                os.replace(tmp, KEY)
            except BaseException:
                tmp.unlink(missing_ok=True)
                raise
        return out({"ok": True})
    if a[:1] == ["find"] and len(a) >= 3 and a[1] in ("cover", "hero"):
        return find(a[1], a[2], a[3] if len(a) > 3 else "", len(a) > 4 and a[4] == "1",
                    int(a[5]) if len(a) > 5 and a[5].isdigit() else 0)
    if a[:1] == ["set"] and len(a) == 4 and a[2] in ("cover", "hero"):
        return set_art(a[1], a[2], a[3])
    if a[:1] == ["reset"] and len(a) == 2:
        return reset(a[1])
    print(__doc__ if __doc__ else "usage: see the top of this file", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]) or 0)
