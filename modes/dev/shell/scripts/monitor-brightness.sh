#!/usr/bin/env bash
# Read or set hardware brightness (VCP code 0x10) across all connected DDC/CI
# monitors sequentially via ddcutil:
#   monitor-brightness.sh probe
#   monitor-brightness.sh set <0..100> [bus[:max] ...]

detect_buses() {
    local hdr_list=""
    if command -v hyprctl >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
        hdr_list=$(hyprctl monitors -j 2>/dev/null | python3 -I -c '
import json, sys
try:
    for m in json.load(sys.stdin):
        if m.get("colorManagementPreset") in ("hdr", "hdredid") and m.get("name"):
            print(m["name"])
except Exception:
    pass
' 2>/dev/null || true)
    fi

    ddcutil --skip-ddc-checks detect --brief 2>/dev/null | awk -v hdr="$hdr_list" '
        BEGIN {
            n = split(hdr, a, "\n")
            for (i = 1; i <= n; i++) if (a[i] != "") is_hdr[a[i]] = 1
        }
        function flush() {
            if (valid && bus != "" && !(conn in is_hdr) && !seen[bus]++) print bus
            valid = 0; bus = ""; conn = ""
        }
        /^Display [0-9]+/ { flush(); valid = 1; next }
        /^[^[:space:]]/   { flush(); next }
        valid && /I2C bus:.*\/dev\/i2c-[0-9]+/ {
            bus = $0
            sub(/.*\/dev\/i2c-/, "", bus)
            sub(/[^0-9].*/, "", bus)
            next
        }
        valid && /DRM connector:/ {
            conn = $0
            sub(/.*DRM connector:[[:space:]]*/, "", conn)
            sub(/^card[0-9]+-/, "", conn)
            sub(/[[:space:]].*/, "", conn)
            next
        }
        END { flush() }
    '
}

cmd_probe() {
    if ! command -v ddcutil >/dev/null 2>&1; then
        printf '{"brightness":0,"displays":[]}\n'
        return 0
    fi

    mapfile -t buses < <(detect_buses)
    if (( ${#buses[@]} == 0 )); then
        printf '{"brightness":0,"displays":[]}\n'
        return 0
    fi

    local lines="" out b
    for b in "${buses[@]}"; do
        out=$(ddcutil --bus "$b" --skip-ddc-checks --terse getvcp 10 2>/dev/null || true)
        out="${out//$'\n'/ }"
        lines+="${b}|${out}"$'\n'
    done

    printf '%s' "$lines" | python3 -I -c '
import json, re, sys

displays = []
pcts = []
pat = re.compile(r"^(\d+)\|.*VCP\s+10\s+C\s+(\d+)\s+(\d+)\b")

for line in sys.stdin:
    m = pat.match(line)
    if not m:
        continue
    bus, cur, max_val = int(m.group(1)), int(m.group(2)), int(m.group(3))
    if max_val <= 0:
        continue
    displays.append({"bus": bus, "cur": cur, "max": max_val})
    pct = max(0, min(100, round(cur * 100 / max_val)))
    pcts.append(pct)

brightness = max(0, min(100, round(sum(pcts) / len(pcts)))) if pcts else 0
print(json.dumps({"brightness": brightness, "displays": displays}, separators=(",", ":")))
'
}

cmd_set() {
    command -v ddcutil >/dev/null 2>&1 || return 1

    local pct="${1:-}"
    [[ "$pct" =~ ^-?[0-9]+$ ]] || { echo "invalid brightness percentage: $pct" >&2; return 1; }
    shift
    (( pct < 0 )) && pct=0
    (( pct > 100 )) && pct=100

    local targets=("$@")
    if (( ${#targets[@]} == 0 )); then
        mapfile -t targets < <(detect_buses)
    fi
    (( ${#targets[@]} > 0 )) || return 1

    local rc=0
    local item bus max_val raw
    for item in "${targets[@]}"; do
        if [[ "$item" == *:* ]]; then
            bus="${item%%:*}"
            max_val="${item#*:}"
        else
            bus="$item"
            max_val=100
        fi
        [[ "$bus" =~ ^[0-9]+$ && "$max_val" =~ ^[0-9]+$ ]] && (( max_val > 0 )) || return 1

        if (( max_val == 100 )); then
            raw="$pct"
        else
            raw=$(( (pct * max_val + 50) / 100 ))
        fi
        (( raw < 0 )) && raw=0
        (( raw > max_val )) && raw="$max_val"

        ddcutil --bus "$bus" --skip-ddc-checks --noverify setvcp 10 "$raw" >/dev/null 2>&1 || rc=1
    done

    return "$rc"
}

case "${1:-}" in
    probe) cmd_probe ;;
    set)   shift; cmd_set "$@" ;;
    *)     echo "usage: $0 {probe|set <0..100> [bus[:max] ...]}" >&2; exit 2 ;;
esac
