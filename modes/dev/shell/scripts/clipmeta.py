#!/usr/bin/env python3
"""Where and when each clipboard entry came from, next to cliphist.

The metadata lives in ~/.local/state/tide/clipmeta.json as
{"<cliphist id>": {"app": "<window class>", "time": <unix seconds>}}.

  clipmeta.py add <id> <app>    record a new clip (no-op if the id is known)
  clipmeta.py delete <id>       delete one entry from cliphist and the metadata
  clipmeta.py clear             wipe cliphist and the metadata
  clipmeta.py cleanup           keep clipboardMax entries, drop ones older than
                                clipboardDays (theme.json); on by default unless clipboardCleanup is false
"""
import fcntl
import json
import os
import subprocess
import sys
import time

STATE = os.environ.get("TIDE_CLIPMETA", os.path.expanduser("~/.local/state/tide/clipmeta.json"))
THEME = os.environ.get("TIDE_THEME", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "theme.json"))
THUMB_DIR = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or os.path.expanduser("~/.cache"), "tide-clipboard")


def load():
    try:
        with open(STATE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save(meta):
    state_dir = os.path.dirname(STATE)
    if state_dir:
        os.makedirs(state_dir, exist_ok=True)
    tmp = STATE + f".{os.getpid()}.tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(meta, f)
        os.chmod(tmp, 0o600)
        os.replace(tmp, STATE)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def remove_thumbs(ids=None):
    if not os.path.isdir(THUMB_DIR) or os.path.islink(THUMB_DIR):
        return
    if ids is None:
        try:
            names = os.listdir(THUMB_DIR)
        except OSError:
            return
        for name in names:
            if name.endswith(".png"):
                p = os.path.join(THUMB_DIR, name)
                if not os.path.islink(p):
                    try:
                        os.unlink(p)
                    except OSError:
                        pass
        return
    for cid in ids:
        s = str(cid or "")
        if not s.isdigit():
            continue
        p = os.path.join(THUMB_DIR, f"{s}.png")
        if not os.path.islink(p):
            try:
                os.unlink(p)
            except OSError:
                pass


def cliphist_ids():
    try:
        r = subprocess.run(["cliphist", "list"], capture_output=True, text=True)
    except OSError:
        return None
    if r.returncode != 0:
        return None
    return [line.split("\t", 1)[0] for line in r.stdout.splitlines() if "\t" in line]


def cliphist_delete(ids):
    if ids:
        try:
            subprocess.run(["cliphist", "delete"], input="".join(i + "\t\n" for i in ids), text=True)
        except OSError:
            pass


def theme():
    try:
        with open(THEME) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    state_dir = os.path.dirname(STATE)
    if state_dir:
        os.makedirs(state_dir, exist_ok=True)
    with open(STATE + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        meta = load()
        if cmd == "add" and len(sys.argv) >= 3:
            cid = sys.argv[2]
            if cid not in meta:
                meta[cid] = {"app": sys.argv[3] if len(sys.argv) > 3 else "", "time": int(time.time())}
                save(meta)
        elif cmd == "delete" and len(sys.argv) >= 3:
            cid = sys.argv[2]
            cliphist_delete([cid])
            remove_thumbs([cid])
            meta.pop(cid, None)
            save(meta)
        elif cmd == "clear":
            try:
                subprocess.run(["cliphist", "wipe"])
            except OSError:
                pass
            remove_thumbs(None)
            save({})
        elif cmd == "cleanup":
            cfg = theme()
            if not cfg.get("clipboardCleanup", True):
                return
            keep = max(0, int(cfg.get("clipboardMax", 50)))
            days = float(cfg.get("clipboardDays", 7))
            ids = cliphist_ids()
            if ids is None:
                return
            cutoff = time.time() - days * 86400
            drop = set(ids[keep:])
            drop |= {i for i in ids if i in meta and meta[i].get("time", 0) < cutoff}
            cliphist_delete(sorted(drop))
            alive = set(ids) - drop
            remove_thumbs(drop)
            if os.path.isdir(THUMB_DIR) and not os.path.islink(THUMB_DIR):
                try:
                    for name in os.listdir(THUMB_DIR):
                        if name.endswith(".png") and name[:-4].isdigit() and name[:-4] not in alive:
                            p = os.path.join(THUMB_DIR, name)
                            if not os.path.islink(p):
                                try:
                                    os.unlink(p)
                                except OSError:
                                    pass
                except OSError:
                    pass
            save({k: v for k, v in meta.items() if k in alive})
        else:
            print(__doc__.strip(), file=sys.stderr)
            sys.exit(1)


if __name__ == "__main__":
    main()
