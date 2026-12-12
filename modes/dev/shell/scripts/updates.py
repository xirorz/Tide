#!/usr/bin/env python3
# Lists pending updates as one JSON object, without touching the live pacman
# database: checkupdates (pacman-contrib, its own temporary copy of the sync dbs),
# yay or paru -Qua (AUR; scripts/aur-helper.sh) and flatpak. Also lists Arch and CachyOS news posted since the
# last full upgrade.
import html, json, os, re, shutil, subprocess, sys, urllib.request
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime

# packages that only take effect after a restart
SYSTEM = re.compile(r"^(linux(-[a-z0-9-]+)?|linux-firmware.*|nvidia.*|lib32-nvidia.*|mesa|lib32-mesa|vulkan-radeon|"
                    r"systemd|systemd-libs|glibc|lib32-glibc|amd-ucode|intel-ucode|dbus|dbus-broker)$")


def run(cmd, env=None):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=180, env=env).stdout
    except Exception:
        return ""


def size_mb(text):
    m = re.match(r"([\d.]+)\s*([KMG]i?B|B)", text.strip())
    if not m:
        return 0
    n, u = float(m.group(1)), m.group(2)[0]
    return n / 1024 if u == "K" else n * 1024 if u == "G" else n / 1048576 if u == "B" else n


def repo():
    if not shutil.which("checkupdates"):
        return []
    rows = []
    for line in run(["checkupdates"]).splitlines():
        f = line.split()
        if len(f) >= 4 and f[2] == "->":
            rows.append({"name": f[0], "from": f[1], "to": f[3], "repo": "", "mb": 0})
    if rows:
        # repository and download size from checkupdates' synced copy of the dbs
        db = os.environ.get("CHECKUPDATES_DB") or f"{os.environ.get('TMPDIR', '/tmp')}/checkup-db-{os.getuid()}/"
        info = run(["pacman", "-Si", "--dbpath", db] + [r["name"] for r in rows])
        by = {}
        cur = {}
        for line in info.splitlines():
            k, _, v = line.partition(":")
            k, v = k.strip(), v.strip()
            if k == "Repository":
                cur = {"repo": v}
            elif k == "Name":
                by[v] = cur
            elif k == "Download Size":
                cur["mb"] = size_mb(v)
        for r in rows:
            r["repo"] = by.get(r["name"], {}).get("repo", "")
            r["mb"] = by.get(r["name"], {}).get("mb", 0)
    return rows


def aur_helper():
    """yay or paru: scripts/aur-helper.sh with the Settings → System choice."""
    here = os.path.dirname(os.path.abspath(__file__))
    return run(["bash", os.path.join(here, "aur-helper.sh"), os.environ.get("TIDE_AUR_HELPER", "auto")]).strip()


def aur():
    helper = aur_helper()
    if not helper:
        return []
    rows = []
    for line in run([helper, "-Qua"]).splitlines():
        f = line.split()
        if len(f) >= 4 and f[2] == "->":
            rows.append({"name": f[0], "from": f[1], "to": f[3], "repo": "aur", "mb": 0})
    return rows


def flatpak():
    if not shutil.which("flatpak"):
        return []
    have_branch, have_app = {}, {}
    for line in run(["flatpak", "list", "--columns=application,branch,version"]).splitlines():
        f = line.split("\t")
        if len(f) >= 3:
            have_branch[(f[0], f[1])] = f[2]
            have_app.setdefault(f[0], f[2])
    rows = []
    for line in run(["flatpak", "remote-ls", "--updates", "--columns=name,application,version,download-size,origin,ref"]).splitlines():
        f = line.split("\t")
        if len(f) < 5:
            continue
        ref = f[5] if len(f) >= 6 else ""
        branch = ref.rsplit("/", 1)[-1] if "/" in ref else ""
        from_ver = have_branch.get((f[1], branch), have_app.get(f[1], ""))
        rows.append({"name": f[0] or f[1], "id": f[1], "ref": ref, "from": from_ver, "to": f[2], "repo": f[4], "mb": size_mb(f[3])})
    return rows


RECENT_RE = re.compile(r"^\[([^\]]+)\]\s+\[ALPM\]\s+(upgraded|installed|downgraded|removed)\s+(\S+)\s+\(([^)]+)\)")


def recent(hours=48, limit=60):
    try:
        with open("/var/log/pacman.log", "rb") as fh:
            fh.seek(0, os.SEEK_END)
            size = fh.tell()
            start = max(0, size - 262144)
            fh.seek(start)
            data = fh.read().decode("utf-8", "replace")
            if start > 0 and "\n" in data:
                data = data.split("\n", 1)[1]
    except Exception:
        return []
    cutoff = datetime.now(timezone.utc) - timedelta(hours=hours)
    rows = []
    for line in data.splitlines():
        m = RECENT_RE.match(line)
        if not m:
            continue
        ts, action, name, ver = m.groups()
        try:
            when = datetime.fromisoformat(ts.replace("Z", "+00:00"))
            if when.tzinfo is None:
                when = when.replace(tzinfo=timezone.utc)
        except Exception:
            continue
        if when < cutoff:
            continue
        if action in ("upgraded", "downgraded") and " -> " in ver:
            frm, to = ver.split(" -> ", 1)
        else:
            frm, to = "", ver
        rows.append({"name": name, "action": action, "from": frm.strip(), "to": to.strip(), "when": int(when.timestamp())})
    rows.reverse()
    return rows[:limit]


def last_upgrade():
    try:
        with open("/var/log/pacman.log", errors="replace") as fh:
            last = None
            for line in fh:
                if "starting full system upgrade" in line:
                    last = line
        if last:
            return datetime.fromisoformat(last[1:last.index("]")].replace("Z", "+00:00"))
    except Exception:
        pass
    return None


FEEDS = {"arch": "https://archlinux.org/feeds/news/", "cachyos": "https://cachyos.org/rss.xml"}


def clean_xml(s):
    s = re.sub(r"^\s*<!\[CDATA\[(.*?)\]\]>\s*$", r"\1", s, flags=re.S)
    return html.unescape(s).strip()


def news(sources):
    since = last_upgrade()
    if since and since.tzinfo is None:
        since = since.replace(tzinfo=timezone.utc)
    posts, ok = [], False
    for src in sources:
        try:
            req = urllib.request.Request(FEEDS[src], headers={"User-Agent": "tide-updates"})
            xml = urllib.request.urlopen(req, timeout=10).read().decode("utf-8", "replace")
        except Exception:
            continue
        ok = True
        for item in re.findall(r"<item>(.*?)</item>", xml, re.S):
            title = re.search(r"<title>(.*?)</title>", item, re.S)
            link = re.search(r"<link>(.*?)</link>", item, re.S)
            date = re.search(r"<pubDate>(.*?)</pubDate>", item, re.S)
            if not date:
                continue
            try:
                when = parsedate_to_datetime(clean_xml(date.group(1)))
                if when.tzinfo is None:
                    when = when.replace(tzinfo=timezone.utc)
            except Exception:
                continue
            if since and when > since:
                posts.append({"source": src, "title": clean_xml(title.group(1)) if title else "",
                              "link": clean_xml(link.group(1)) if link else "", "when": int(when.timestamp())})
    posts.sort(key=lambda p: -p["when"])
    return {"ok": ok, "posts": posts}


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if "--news" in argv:
        idx = argv.index("--news")
        news_arg = argv[idx + 1] if idx + 1 < len(argv) else ""
    else:
        news_arg = "arch,cachyos"
    r = repo()
    out = {
        "system": [x for x in r if SYSTEM.match(x["name"])],
        "apps": [x for x in r if not SYSTEM.match(x["name"])],
        "aur": aur(),
        "flatpak": flatpak(),
        "recent": recent(),
        # --news arch,cachyos (which feeds to read; none with --news "")
        "news": news([s for s in news_arg.split(",") if s in FEEDS]),
        "checked": int(datetime.now(timezone.utc).timestamp()),
    }
    print(json.dumps(out))


if __name__ == "__main__":
    main()
