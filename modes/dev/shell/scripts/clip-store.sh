#!/usr/bin/env bash
# Run by `wl-paste --watch` for every new clip (text and images) when clipboard
# history is enabled: store it in cliphist, note which app it came from and
# when, then run the cleanup cycle.
dir="$(cd "$(dirname "$0")" && pwd)"
theme_file="${TIDE_THEME:-$dir/../../theme.json}"
python3 -I - "$theme_file" <<'PY' || exit 0
import json, sys
try:
    with open(sys.argv[1]) as f:
        cfg = json.load(f)
except (OSError, ValueError):
    cfg = {}
sys.exit(0 if isinstance(cfg, dict) and cfg.get("clipboardEnabled") is True else 1)
PY
cliphist store || exit 0
id=$(cliphist list | head -1 | cut -f1)
app=$(hyprctl activewindow -j 2>/dev/null | python3 -I -c 'import json,sys
try: print(json.load(sys.stdin).get("class", ""))
except Exception: print("")')
[ -n "$id" ] && python3 -I "$dir/clipmeta.py" add "$id" "$app"
python3 -I "$dir/clipmeta.py" cleanup
