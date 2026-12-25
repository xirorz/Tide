#!/usr/bin/env bash
# At login, reconcile awww's cached images with Tide and restart video wallpapers.
# ~/.local/state/tide/wallpaper.json says what each screen shows (wallpaper-apply.sh
# writes it); without it, the last wallpaper applied, on every screen, if it's a video.
# Both draw on the background layer and the one that starts last is on top, so the video
# waits for awww's picture to be up first; a video already playing above awww is left
# alone (running this twice is fine), one that ended up under it is started again.
state="$HOME/.local/state/tide/wallpaper.json"
recent="$HOME/.local/state/tide/wallpapers-recent"
# where each screen's background layers are, bottom first: "<monitor> <namespace> <pid>"
layers() {
    hyprctl layers -j | python3 -I -c 'import json,sys
for mon, v in json.load(sys.stdin).items():
    for l in v["levels"].get("0", []):
        print(mon, l["namespace"], l["pid"])'
}
# awww itself: started again if it isn't
# running, e.g. it was started before this session's display was known
if ! pgrep -x awww-daemon >/dev/null && systemctl --user cat tide-awww.service >/dev/null 2>&1; then
    systemctl --user import-environment WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE
    systemctl --user reset-failed tide-awww.service
    systemctl --user restart tide-awww.service
fi
# the lock screen, sized for the screens connected now (only rewritten when they changed)
"$HOME/.config/Tide/bin/tide-lockconf" >/dev/null 2>&1 &
# Give the daemon time to create its outputs and replay its cache. Don't hold
# the picker lock while waiting. Re-read state afterwards in case a user picked
# an image or a timed session ended during startup.
mkdir -p "$(dirname "$state")"
for _ in {1..30}; do
    mons=$(hyprctl monitors -j | python3 -I -c 'import json,sys; print(" ".join(m["name"] for m in json.load(sys.stdin)))')
    if [[ -n $mons ]]; then
        pgrep -x awww-daemon >/dev/null || break
        ready=$(layers | awk '$2 == "awww-daemon" {print $1}')
        missing=0
        for m in $mons; do grep -Fxq "$m" <<< "$ready" || missing=1; done
        (( missing )) || break
    fi
    sleep 0.5
done
exec 9>"$state.lock" || exit 1
flock 9 || exit 1
shown=$(awww query -j 2>/dev/null)
for m in $mons; do
    f=$(python3 -I -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))
except Exception: pass' "$state" "$m")
    [ -z "$f" ] && [ ! -f "$state" ] && f=$(head -1 "$recent" 2>/dev/null)
    [ -f "$f" ] || continue
    case "${f,,}" in
        *.mp4|*.webm|*.mkv|*.mov) ;;
        *)
            # Legacy recent-only fallback was for videos. Never broadcast a still.
            [[ -f "$state" ]] || continue
            if ! python3 -I -c 'import json,sys
try:
    outputs = json.load(sys.stdin)[""]
    sys.exit(0 if any(o["name"] == sys.argv[1] and o["displaying"].get("image") == sys.argv[2] for o in outputs) else 1)
except (ValueError, KeyError, TypeError, AttributeError):
    sys.exit(1)' "$m" "$f" <<< "$shown"; then
                awww img "$f" -o "$m" -t none -f Nearest
            fi
            continue ;;
    esac
    order=$(layers | awk -v m="$m" '$1 == m { print $2 " " $3 }')
    vpid=$(echo "$order" | awk '$1 == "mpvpaper" { print $2; exit }')
    if [ -n "$vpid" ]; then
        # playing: fine when nothing of awww's is above it
        echo "$order" | awk '$1 == "mpvpaper" { v = 1; next } v && $1 == "awww-daemon" { under = 1 } END { exit !under }' || continue
        kill "$vpid" 2>/dev/null; sleep 0.3
    fi
    setsid mpvpaper -o '--loop --no-audio' "$m" "$f" 9>&- >/dev/null 2>&1 &
    echo "video  $m  $f"
done
exec 9>&-

# the lights: Tide's wallpaper colour again (scripts/rgb-apply.sh). When an optional
# local matugen-openrgb.service restarts at login, wait for it to settle first (up to 60 s).
rgb_script="$(dirname "$(readlink -f "$0")")/rgb-apply.sh"
if [ -f "$rgb_script" ] && [ -x "$HOME/.local/bin/matugen-openrgb-sync" ] && [ -f "$HOME/.config/Tide/colors/colors.css" ]; then
    (
        if systemctl --user cat matugen-openrgb.service >/dev/null 2>&1; then
            start=$(cut -d' ' -f1 /proc/uptime | cut -d. -f1)
            for _ in $(seq 60); do
                done_at=$(systemctl --user show matugen-openrgb.service -p InactiveEnterTimestampMonotonic --value 2>/dev/null)
                if systemctl --user -q is-active openrgb-server.service 2>/dev/null \
                   && [ "$(systemctl --user show matugen-openrgb.service -p ActiveState --value 2>/dev/null)" != activating ] \
                   && [ "${done_at:-0}" -ge $(( start * 1000000 - 5000000 )) ]; then
                    break
                fi
                sleep 1
            done
            sleep 1
        fi
        bash "$(dirname "$(readlink -f "$0")")/rgb-apply.sh" >/dev/null 2>&1
    ) &
fi
