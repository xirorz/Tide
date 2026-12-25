#!/usr/bin/env sh

if [ "$1" != "c" ]; then
    sleep 0.5
fi

if [ -z "$XDG_PICTURES_DIR" ]; then
    XDG_PICTURES_DIR="$HOME/Pictures"
fi

save_dir="${3:-$XDG_PICTURES_DIR/Screenshots}"
save_file=$(date +'%y%m%d_%Hh%Mm%Ss_screenshot.png')
full_path="$save_dir/$save_file"
mkdir -p "$save_dir"

mockup_mode="$2"

print_error() {
    cat <<EOF
    ./screenshot.sh <action> [mockup]
    ...valid actions are...
        c  : print screen under mouse cursor
        p  : print selected screen
        s  : snip selected region
        w  : snip focused window
EOF
}

cursor_monitor() {
    command -v hyprctl >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || return 1
    python3 -I -c '
import json, subprocess
pos = json.loads(subprocess.check_output(["hyprctl", "cursorpos", "-j"], text=True))
mons = json.loads(subprocess.check_output(["hyprctl", "monitors", "-j"], text=True))
cx, cy = pos.get("x", 0), pos.get("y", 0)
pick = ""
for m in mons:
    if m.get("disabled"):
        continue
    sc = float(m.get("scale") or 1)
    tr = int(m.get("transform") or 0)
    w, h = float(m.get("width", 0)) / sc, float(m.get("height", 0)) / sc
    if tr in (1, 3, 5, 7):
        w, h = h, w
    mx, my = float(m.get("x", 0)), float(m.get("y", 0))
    if mx <= cx < mx + w and my <= cy < my + h:
        pick = m.get("name", "")
        break
if not pick:
    for m in mons:
        if not m.get("disabled") and m.get("focused"):
            pick = m.get("name", "")
            break
if pick:
    print(pick)
' 2>/dev/null
}

rc=0
case $1 in
    c)
        mon=$(cursor_monitor || true)
        if [ -n "$mon" ] && command -v grim >/dev/null 2>&1; then
            grim -o "$mon" "$full_path" || rc=$?
        else
            hyprshot -s -m output -m active -o "$save_dir" -f "$save_file" || rc=$?
        fi
        ;;
    p)
        hyprshot -s -m output -o "$save_dir" -f "$save_file" || rc=$?
        ;;
    s)
        hyprshot -s -m region -o "$save_dir" -f "$save_file" || rc=$?
        ;;
    w)
        hyprshot -s -m window -o "$save_dir" -f "$save_file" || rc=$?
        ;;
    *)
        print_error
        exit 1
        ;;
esac

# hyprshot might exit before grim finishes writing the file.
# Wait up to 3 seconds for the file to appear (unless hyprshot reported abort/error).
if [ "$rc" -eq 0 ]; then
    i=0
    while [ "$i" -lt 30 ]; do
        if [ -f "$full_path" ]; then
            break
        fi
        sleep 0.1
        i=$((i + 1))
    done
fi

if [ -f "$full_path" ]; then
    # Copiar al portapapeles si no es mockup
    if [ "$mockup_mode" != "mockup" ]; then
        if command -v wl-copy >/dev/null 2>&1; then
            wl-copy < "$full_path"
        elif command -v xclip >/dev/null 2>&1; then
            xclip -selection clipboard -t image/png < "$full_path"
        fi
    fi

    # Procesar mockup
    if [ "$mockup_mode" = "mockup" ]; then
        temp_file="${full_path%.png}_temp.png"
        mockup_file="${full_path%.png}_mockup.png"
        mockup_success=true

        # Redondear esquinas y transparencia
        if [ "$mockup_success" = true ]; then
            magick "$full_path" \
                \( +clone -alpha extract -draw 'fill black polygon 0,0 0,20 20,0 fill white circle 20,20 20,0' \
                   \( +clone -flip \) -compose Multiply -composite \
                   \( +clone -flop \) -compose Multiply -composite \
                \) -alpha off -compose CopyOpacity -composite "$temp_file" || mockup_success=false
        fi

        # Añadir sombra
        if [ "$mockup_success" = true ]; then
            magick "$temp_file" \
                \( +clone -background black -shadow 60x20+0+10 -alpha set -channel A -evaluate multiply 1 +channel \) \
                +swap -background none -layers merge +repage "$mockup_file" || mockup_success=false
        fi

        if [ "$mockup_success" = true ] && [ -f "$mockup_file" ]; then
            rm "$temp_file"
            mv "$mockup_file" "$full_path"
            if command -v wl-copy >/dev/null 2>&1; then
                wl-copy < "$full_path"
            elif command -v xclip >/dev/null 2>&1; then
                xclip -selection clipboard -t image/png < "$full_path"
            fi
        else
            echo "Warning: Mockup processing failed, manteniendo original." >&2
            rm -f "$temp_file" "$mockup_file"
            if [ "$mockup_mode" = "mockup" ]; then
                if command -v wl-copy >/dev/null 2>&1; then
                    wl-copy < "$full_path"
                elif command -v xclip >/dev/null 2>&1; then
                    xclip -selection clipboard -t image/png < "$full_path"
                fi
            fi
        fi
    fi

    # Action notifications block until the daemon reports an action or close.
    # Bound the process as well as the visible notification because some local
    # notification daemons never send the close response.
    ACTION=$(timeout --foreground 9s notify-send -t 7000 \
        -a "Capture" -i "$full_path" "Screenshot saved" "in $full_path" \
        -A "view=View" -A "edit=Edit" -A "open=Open Folder" || true)

    case "$ACTION" in
        view) xdg-open "$full_path" ;;
        edit) swappy -f "$full_path" ;;
        open) xdg-open "$save_dir" ;;
    esac
else
    notify-send -a "Capture" "Screenshot Aborted"
fi
