#!/usr/bin/env bash
# Apply a wallpaper:
#   wallpaper-apply.sh <file> <outputs: all | DP-1,HDMI-A-1> <transition: grow|fade|wipe> <rgb: 0|1> [colors: 1|0] [duration in seconds]
# Images go through awww, videos through mpvpaper (looping). ~/.current.wall points at
# it (a video's thumbnail stands in), matugen recolors from it, and with rgb=1 the
# lights follow (using rgb-apply.sh and theme.json's rgbBrightness).
file="$1"; outputs="${2:-all}"; transition="${3:-grow}"; rgb="${4:-0}"
# colors=0 (the picker's Colors box unticked): only the picture changes; Tide's colours,
# your matugen themes and the lights stay as they are
colors="${5:-1}"
[[ -f "$file" ]] || { echo "no such file: $file" >&2; exit 1; }
# The picker launches detached jobs. Serialize display changes with the state
# update so two quick selections on different screens can't lose an entry.
state="$HOME/.local/state/tide/wallpaper.json"
mkdir -p "$(dirname "$state")"
exec 9>"$state.lock" || exit 1
flock 9 || exit 1
name=$(basename "$file")
thumb="$HOME/.cache/tide/wallthumbs/$(printf "%s" "$name" | md5sum | cut -d' ' -f1).png"

if [[ "$outputs" == all ]]; then
    mons=$(hyprctl monitors -j | python3 -I -c 'import json,sys; print(" ".join(m["name"] for m in json.load(sys.stdin)))')
else
    mons=${outputs//,/ }
fi

case "${name,,}" in
    *.mp4|*.webm|*.mkv|*.mov)
        for m in $mons; do
            pkill -f "mpvpaper.* ${m}( |$)" 2>/dev/null || true
            setsid mpvpaper -o '--loop --no-audio' "$m" "$file" 9>&- >/dev/null 2>&1 &
        done
        colors_from="$thumb"
        ;;
    *)
        for m in $mons; do pkill -f "mpvpaper.* ${m}( |$)" 2>/dev/null || true; done
        # Grow starts from the cursor on the screen
        # it's on (awww counts from the bottom-left), the other screens grow from center
        cur=$(hyprctl cursorpos)
        monitors=$(hyprctl monitors -j)
        for m in $mons; do
            read -r fps pos < <(python3 -I -c 'import json,sys
cx, cy = (float(v) for v in sys.argv[2].split(","))
for mon in json.load(sys.stdin):
    if mon["name"] == sys.argv[1]:
        fps = max(1, min(255, round(mon.get("refreshRate") or 60)))
        sc = float(mon.get("scale") or 1.0)
        pw, ph = int(mon["width"]), int(mon["height"])
        if int(mon.get("transform", 0)) % 2 == 1:
            pw, ph = ph, pw
        lw, lh = pw / sc, ph / sc
        lx, ly = cx - mon["x"], cy - mon["y"]
        if 0 <= lx < lw and 0 <= ly < lh:
            px = max(0, min(pw, int(lx * sc)))
            py = max(0, min(ph, int((lh - ly) * sc)))
            print(fps, f"{px},{py}")
        else:
            print(fps, "center")
        break
else:
    print(60, "center")' "$m" "$cur" <<< "$monitors") || { fps=60; pos=center; }
            [[ "$transition" == grow ]] || pos=center
            awww img "$file" -o "$m" -t "$transition" --transition-pos "$pos" --transition-duration "${6:-0.3}" \
                --transition-bezier 0.22,1,0.36,1 --transition-fps "$fps" --transition-step 255 -f Nearest &
        done
        wait
        colors_from="$file"
        ;;
esac

# Store every output, including secondary images restored by a mode switch.
python3 -I - "$state" "$file" $mons <<'PY'
import json, os, sys
p, f, mons = sys.argv[1], sys.argv[2], sys.argv[3:]
try:
    with open(p) as fp:
        d = json.load(fp)
except Exception:
    d = {}
d.update({m: f for m in mons})
tmp = f"{p}.{os.getpid()}.tmp"
with open(tmp, "w") as fp:
    json.dump(d, fp, indent=2)
os.replace(tmp, p)
PY
[[ ${7:-} == secondary ]] && exit 0
ln -sfn "$colors_from" "$HOME/.current.wall"
# recent list for the picker's Recent filter (newest first, unique, 24 kept)
recent="$HOME/.local/state/tide/wallpapers-recent"
mkdir -p "$(dirname "$recent")"
{ echo "$file"; grep -vxF "$file" "$recent" 2>/dev/null || true; } | head -24 > "$recent.$$.tmp" && mv -f "$recent.$$.tmp" "$recent"
exec 9>&-

# Tide's own colours first (~/.config/Tide/colors: colors.css for the shell,
# hyprlock-colors.conf), from the picker's thumbnail when there is one: the same colours
# as the full image, many times faster. Through scripts/matugen.sh: matugen 4 would
# otherwise wait for a colour to be picked.
[[ "$colors" == 0 ]] && exit 0
mat_from="$colors_from"
[[ -s "$thumb" ]] && mat_from="$thumb"
if [[ -s "$mat_from" && -x "$(dirname "$0")/matugen.sh" ]]; then
    "$(dirname "$0")/matugen.sh" image -c "$HOME/.config/Tide/colors/matugen.toml" "$mat_from"
fi
# tinted apps follow the new colours (only while Tinted is on for apps)
"$HOME/.config/Tide/bin/tide-apptint" refresh >/dev/null 2>&1 &
# then your own matugen setup (other apps' themes), if you have one, without waiting
if [[ -f "$HOME/.config/matugen/config.toml" && -s "$colors_from" && -x "$(dirname "$0")/matugen.sh" ]]; then
    "$(dirname "$0")/matugen.sh" image "$colors_from" >/dev/null 2>&1 &
fi

if [[ "$rgb" == 1 && -f "$(dirname "$0")/rgb-apply.sh" ]]; then
    # the lights take the wallpaper's color, vivid, at "rgbBrightness" (scripts/rgb-apply.sh)
    bash "$(dirname "$0")/rgb-apply.sh" >/dev/null 2>&1 &
fi
