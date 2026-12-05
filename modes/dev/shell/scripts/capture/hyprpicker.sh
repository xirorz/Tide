#!/usr/bin/env bash

pick_color() {
    local fmt=$1 title=$2 prefix=$3
    local color display dir tmp swatch=""
    local icon_args=()

    color=$(hyprpicker -b -f "$fmt") || exit 0
    [ -n "$color" ] || exit 0

    printf '%s' "$color" | wl-copy -n

    if [ -n "$prefix" ]; then
        display="${prefix}(${color})"
    else
        display="$color"
    fi

    if command -v magick >/dev/null 2>&1; then
        dir="${XDG_RUNTIME_DIR:-$HOME/.cache}/tide-hyprpicker"
        mkdir -p "$dir" && chmod 700 "$dir"
        if tmp=$(mktemp "$dir/color.XXXXXX.png"); then
            if magick -size 64x64 "xc:$display" "$tmp" 2>/dev/null; then
                mv -f "$tmp" "$dir/color.png"
                swatch="$dir/color.png"
                icon_args=(-i "$swatch")
            else
                rm -f "$tmp"
            fi
        fi
    fi

    notify-send -a "Hyprpicker" "${icon_args[@]}" -- "$title" "$display"
    exit 0
}

case "${1:-}" in
-rgb)
    pick_color rgb "RGB color picked" "rgb"
    ;;
-hsv)
    pick_color hsv "HSV color picked" "hsv"
    ;;
-hex)
    pick_color hex "HEX color picked" ""
    ;;
*)
    echo "Usage: $0 [-rgb|-hex|-hsv]"
    exit 1
    ;;
esac
