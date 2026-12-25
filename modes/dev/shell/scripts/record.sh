#!/usr/bin/env bash
# Record the screen with gpu-screen-recorder.
#   record.sh region | window | screen <monitor> | toggle-cursor | stop | alive | status
# Tells the island when recording starts and ends (the red recording pill).
set -u

shell_dir="$(cd "$(dirname "$0")/.." && pwd)"
save_dir="${XDG_VIDEOS_DIR:-$HOME/Videos}/Recordings"
runtime_dir="${XDG_RUNTIME_DIR:-/tmp/tide-runtime-$(id -u)}"
pid_file="$runtime_dir/tide-recording.pid"

ensure_runtime_dir() {
    [[ ! -L "$runtime_dir" ]] || return 1
    if [[ ! -e "$runtime_dir" ]]; then
        mkdir -p -m 700 "$runtime_dir" 2>/dev/null || return 1
    fi
    [[ -d "$runtime_dir" && ! -L "$runtime_dir" && -w "$runtime_dir" ]] || return 1
    chmod 700 "$runtime_dir" 2>/dev/null || true
    [[ -w "$runtime_dir" ]]
}

proc_stat_info() {
    # Print "<state> <starttime>" from /proc/<pid>/stat, parsing after the last ')'.
    local stat_file="/proc/$1/stat" line rest
    [[ -r "$stat_file" ]] || return 1
    IFS= read -r line < "$stat_file" || return 1
    rest="${line##*) }"
    local -a fields
    read -ra fields <<< "$rest"
    [[ ${#fields[@]} -ge 20 ]] || return 1
    printf '%s %s\n' "${fields[0]}" "${fields[19]}"
}

is_tracked_recorder() {
    local pid="${1:-}" expected_start="${2:-}"
    [[ "$pid" =~ ^[0-9]+$ && "$expected_start" =~ ^[0-9]+$ ]] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    local info state cur_start
    info=$(proc_stat_info "$pid") || return 1
    read -r state cur_start <<< "$info"
    [[ "$state" != "Z" && "$cur_start" == "$expected_start" ]] || return 1
    local comm="" cmdline=""
    [[ -r "/proc/$pid/comm" ]] && IFS= read -r comm < "/proc/$pid/comm" || true
    [[ -r "/proc/$pid/cmdline" ]] && cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null || true)
    [[ "$comm" == gpu-screen-reco* || "$cmdline" == *gpu-screen-recorder* ]]
}

read_pid_file() {
    [[ -f "$pid_file" && ! -L "$pid_file" ]] || return 1
    local pid start epoch extra
    IFS=' ' read -r pid start epoch extra < "$pid_file" || return 1
    [[ "$pid" =~ ^[0-9]+$ && "$start" =~ ^[0-9]+$ && -z "$extra" ]] || return 1
    if [[ -n "$epoch" ]]; then
        [[ "$epoch" =~ ^[0-9]+$ ]] || return 1
    else
        epoch=0
    fi
    printf '%s %s %s\n' "$pid" "$start" "$epoch"
}

write_pid_file() {
    local pid="$1" start="$2" epoch="${3:-0}" tmp
    [[ "$epoch" =~ ^[0-9]+$ ]] || epoch=0
    if [[ -L "$pid_file" ]]; then
        rm -f "$pid_file" 2>/dev/null || return 1
    fi
    tmp=$(mktemp "$runtime_dir/.tide-recording.pid.XXXXXX" 2>/dev/null) || return 1
    if ! chmod 600 "$tmp" 2>/dev/null || ! printf '%s %s %s\n' "$pid" "$start" "$epoch" > "$tmp" 2>/dev/null || ! mv -f "$tmp" "$pid_file" 2>/dev/null; then
        rm -f "$tmp" 2>/dev/null || true
        return 1
    fi
    return 0
}

remove_pid_file_if_owned() {
    local pid="$1" start="$2" cur_pid cur_start _
    if read -r cur_pid cur_start _ < <(read_pid_file); then
        if [[ "$cur_pid" == "$pid" && "$cur_start" == "$start" ]]; then
            rm -f "$pid_file"
        fi
    fi
}

recorder_state() {
    rec_pid=""
    rec_start=""
    rec_epoch=0
    if [[ ! -e "$pid_file" && ! -L "$pid_file" ]]; then
        echo "record.sh: recording tracking file is missing ($pid_file); recorder may still be running" >&2
        return 2
    fi
    if ! read -r rec_pid rec_start rec_epoch < <(read_pid_file); then
        echo "record.sh: recording tracking file is invalid or unreadable ($pid_file); recorder may still be running" >&2
        return 2
    fi
    if is_tracked_recorder "$rec_pid" "$rec_start"; then
        return 0
    fi
    if kill -0 "$rec_pid" 2>/dev/null && ! proc_stat_info "$rec_pid" >/dev/null 2>&1; then
        echo "record.sh: cannot verify recorder status (pid $rec_pid)" >&2
        return 2
    fi
    return 1
}

notify_record_error() {
    local msg="$1"
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -u critical -a "Screen Recording" -- "Recording error" "$msg" >/dev/null 2>&1 || true
    fi
}

abort_untracked_child() {
    local pid="$1" i
    kill -INT "$pid" 2>/dev/null || true
    for ((i = 0; i < 20; i++)); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
        kill -TERM "$pid" 2>/dev/null || true
        for ((i = 0; i < 5; i++)); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
        done
    fi
    if kill -0 "$pid" 2>/dev/null; then
        kill -KILL "$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true
}

stop_recorder() {
    recorder_state
    local rc=$?
    if [[ "$rc" -eq 2 ]]; then
        return 2
    elif [[ "$rc" -eq 1 ]]; then
        remove_pid_file_if_owned "$rec_pid" "$rec_start"
        return 0
    fi
    if ! kill -INT "$rec_pid" 2>/dev/null; then
        if is_tracked_recorder "$rec_pid" "$rec_start"; then
            echo "record.sh: could not signal recorder (pid $rec_pid)" >&2
            return 1
        fi
        if kill -0 "$rec_pid" 2>/dev/null && ! proc_stat_info "$rec_pid" >/dev/null 2>&1; then
            echo "record.sh: cannot verify recorder status (pid $rec_pid)" >&2
            return 2
        fi
        remove_pid_file_if_owned "$rec_pid" "$rec_start"
        return 0
    fi
    local i
    for ((i = 0; i < 50; i++)); do
        if ! is_tracked_recorder "$rec_pid" "$rec_start"; then
            if kill -0 "$rec_pid" 2>/dev/null && ! proc_stat_info "$rec_pid" >/dev/null 2>&1; then
                echo "record.sh: cannot verify recorder status (pid $rec_pid)" >&2
                return 2
            fi
            remove_pid_file_if_owned "$rec_pid" "$rec_start"
            return 0
        fi
        sleep 0.1
    done
    echo "record.sh: recorder (pid $rec_pid) did not stop within 5s" >&2
    return 1
}

cursor_target() {
    python3 -I -c '
import json, subprocess, sys
pos = json.loads(subprocess.check_output(["hyprctl", "cursorpos", "-j"], text=True))
mons = json.loads(subprocess.check_output(["hyprctl", "monitors", "-j"], text=True))
clients = json.loads(subprocess.check_output(["hyprctl", "clients", "-j"], text=True))
cx, cy = float(pos.get("x", 0)), float(pos.get("y", 0))
mon = None
for m in mons:
    if m.get("disabled"):
        continue
    sc = float(m.get("scale") or 1)
    tr = int(m.get("transform") or 0)
    mw, mh = float(m.get("width", 0)) / sc, float(m.get("height", 0)) / sc
    if tr in (1, 3, 5, 7):
        mw, mh = mh, mw
    mx, my = float(m.get("x", 0)), float(m.get("y", 0))
    if mx <= cx < mx + mw and my <= cy < my + mh:
        mon = m
        break
if not mon:
    for m in mons:
        if not m.get("disabled") and m.get("focused"):
            mon = m
            break
if not mon:
    sys.exit(1)

mon_name = mon.get("name", "screen")
ws_id = (mon.get("activeWorkspace") or {}).get("id")
sc = float(mon.get("scale") or 1)
tr = int(mon.get("transform") or 0)
mw, mh = float(mon.get("width", 0)) / sc, float(mon.get("height", 0)) / sc
if tr in (1, 3, 5, 7):
    mw, mh = mh, mw

cands = []
for c in clients:
    if not c.get("mapped") or c.get("hidden"):
        continue
    if ws_id is not None and (c.get("workspace") or {}).get("id") != ws_id:
        continue
    at, sz = c.get("at") or [], c.get("size") or []
    if len(at) < 2 or len(sz) < 2 or sz[0] <= 0 or sz[1] <= 0:
        continue
    x, y, w, h = float(at[0]), float(at[1]), float(sz[0]), float(sz[1])
    if x <= cx < x + w and y <= cy < y + h:
        cands.append(c)

if not cands:
    print(f"screen\t{mon_name}\t{mon_name}\t{mon_name}")
    sys.exit(0)

cands.sort(key=lambda c: (0 if c.get("floating") else 1, int(c.get("focusHistoryID") or 9999)))
win = cands[0]
label = (win.get("title") or win.get("class") or mon_name).replace("\t", " ").replace("\n", " ").strip()
if len(label) > 48:
    label = label[:45] + "..."
at, sz = win["at"], win["size"]
w, h = int(sz[0]), int(sz[1])
is_fs = bool((win.get("fullscreen") or 0) > 0 or (win.get("fullscreenClient") or 0) > 0)
if is_fs or (w >= mw * 0.98 and h >= mh * 0.98):
    print(f"screen\t{mon_name}\t{label} ({mon_name})\t{mon_name}")
else:
    print(f"region\t{w}x{h}+{int(at[0])}+{int(at[1])}\t{label}\t{mon_name}")
'
}

resolve_monitor() {
    python3 -I -c '
import json, re, subprocess, sys
mode, spec = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else ""
mons = json.loads(subprocess.check_output(["hyprctl", "monitors", "-j"], text=True))
if mode == "screen":
    if spec and spec != "screen":
        print(spec)
        sys.exit(0)
    for m in mons:
        if not m.get("disabled") and m.get("focused"):
            print(m.get("name", ""))
            sys.exit(0)
elif mode == "window":
    w = json.loads(subprocess.check_output(["hyprctl", "activewindow", "-j"], text=True))
    mid = w.get("monitor")
    for m in mons:
        if m.get("id") == mid and m.get("name"):
            print(m["name"])
            sys.exit(0)
elif mode == "region":
    k = re.match(r"^(\d+)x(\d+)\+(-?\d+)\+(-?\d+)$", spec)
    if k:
        cx = int(k.group(3)) + int(k.group(1)) / 2.0
        cy = int(k.group(4)) + int(k.group(2)) / 2.0
        for m in mons:
            if m.get("disabled"):
                continue
            sc = float(m.get("scale") or 1)
            tr = int(m.get("transform") or 0)
            mw, mh = float(m.get("width", 0)) / sc, float(m.get("height", 0)) / sc
            if tr in (1, 3, 5, 7):
                mw, mh = mh, mw
            mx, my = float(m.get("x", 0)), float(m.get("y", 0))
            if mx <= cx < mx + mw and my <= cy < my + mh:
                print(m.get("name", ""))
                sys.exit(0)
for m in mons:
    if not m.get("disabled") and m.get("focused") and m.get("name"):
        print(m["name"])
        break
' "$1" "${2:-}" 2>/dev/null
}

monitor_is_hdr() {
    local target_mon="${1:-}"
    [[ -n "$target_mon" ]] || return 1
    python3 -I -c '
import json, re, shutil, subprocess, sys
target = sys.argv[1]

def check_modetest(text):
    conn = None
    prop = ""
    wait_blob = False
    for raw in text.splitlines():
        m = re.match(r"^\d+\s+\d+\s+(?:connected|disconnected)\s+(\S+)", raw)
        if m:
            conn = m.group(1)
            prop = ""
            wait_blob = False
            continue
        if conn != target:
            continue
        mp = re.match(r"^\s+\d+\s+(Colorspace|HDR_OUTPUT_METADATA):", raw)
        if mp:
            prop = mp.group(1)
            wait_blob = False
            continue
        if re.match(r"^\s+\d+\s+\S+:", raw):
            prop = ""
            wait_blob = False
            continue
        s = raw.strip()
        if prop == "Colorspace" and s.startswith("value:"):
            val = s.split(":", 1)[1].strip()
            if val in ("9", "10"):
                return True
        elif prop == "HDR_OUTPUT_METADATA":
            if s.startswith("value:"):
                wait_blob = True
                rest = s.split(":", 1)[1].strip()
                if rest and rest.strip("0"):
                    return True
            elif wait_blob:
                if re.fullmatch(r"[0-9a-fA-F]+", s):
                    if s.strip("0"):
                        return True
                elif s:
                    wait_blob = False
    return None

if shutil.which("modetest"):
    outputs = []
    for drv in ("amdgpu", "i915", "xe", "nvidia-drm"):
        r = subprocess.run(["modetest", "-M", drv, "-c"], capture_output=True, text=True, timeout=2)
        if r.returncode == 0 and r.stdout:
            res = check_modetest(r.stdout)
            if res is True:
                sys.exit(0)
            elif res is False:
                outputs.append(False)
    r = subprocess.run(["modetest", "-c"], capture_output=True, text=True, timeout=2)
    if r.returncode == 0 and r.stdout:
        res = check_modetest(r.stdout)
        if res is True:
            sys.exit(0)

# Fallback: Hyprland monitor preset
try:
    mons = json.loads(subprocess.check_output(["hyprctl", "monitors", "-j"], text=True, timeout=2))
    for m in mons:
        if m.get("name") == target and m.get("colorManagementPreset") in ("hdr", "hdredid"):
            sys.exit(0)
except Exception:
    pass
sys.exit(1)
' "$target_mon" 2>/dev/null
}

pick_hdr_codec() {
    gpu-screen-recorder --info 2>/dev/null | python3 -I -c '
import sys
in_codecs = False
codecs = set()
for line in sys.stdin:
    s = line.strip()
    if s.startswith("section="):
        in_codecs = (s == "section=video_codecs")
    elif in_codecs and s:
        codecs.add(s)
for pref in ("hevc_hdr", "av1_hdr"):
    if pref in codecs:
        print(pref)
        break
' 2>/dev/null
}

notify_label=""
rec_mon=""
case "${1:-}" in
    alive)
        recorder_state
        rc=$?
        if [[ "$rc" -eq 0 ]]; then
            exit 0
        elif [[ "$rc" -eq 1 ]]; then
            remove_pid_file_if_owned "$rec_pid" "$rec_start"
            exit 1
        else
            exit 2
        fi
        ;;
    status)
        if [[ ! -e "$pid_file" && ! -L "$pid_file" ]]; then
            exit 1
        fi
        recorder_state
        rc=$?
        if [[ "$rc" -eq 0 ]]; then
            now=$(date +%s 2>/dev/null || echo 0)
            elapsed=0
            if [[ "$rec_epoch" =~ ^[0-9]+$ && "$rec_epoch" -gt 0 && "$now" =~ ^[0-9]+$ && "$now" -gt "$rec_epoch" ]]; then
                elapsed=$(( now - rec_epoch ))
            fi
            printf '%s\n' "$elapsed"
            exit 0
        elif [[ "$rc" -eq 1 ]]; then
            remove_pid_file_if_owned "$rec_pid" "$rec_start"
            exit 1
        else
            exit 2
        fi
        ;;
    stop)
        stop_recorder
        exit $?
        ;;
    toggle-cursor)
        recorder_state 2>/dev/null
        rc=$?
        if [[ "$rc" -eq 0 ]]; then
            stop_recorder
            rc=$?
            "$HOME/.config/Tide/bin/tide-qs" -p "$shell_dir" ipc call recording stopped >/dev/null 2>&1 || true
            exit "$rc"
        elif [[ "$rc" -eq 1 ]]; then
            remove_pid_file_if_owned "$rec_pid" "$rec_start"
        fi
        IFS=$'\t' read -r rec_kind rec_spec notify_label rec_mon < <(cursor_target) || exit 1
        if [[ "$rec_kind" == "screen" ]]; then
            target=(-w "$rec_spec")
        elif [[ "$rec_kind" == "region" ]]; then
            target=(-w region -region "$rec_spec")
        else
            exit 1
        fi
        ;;
    region)
        geo=$(slurp -f "%wx%h+%x+%y") || exit 0
        [[ -n "$geo" ]] || exit 0
        rec_mon=$(resolve_monitor region "$geo" || true)
        target=(-w region -region "$geo")
        ;;
    window)
        geo=$(hyprctl activewindow -j | python3 -I -c 'import json, sys
w = json.load(sys.stdin)
sz, at = w.get("size") or [], w.get("at") or []
if len(sz) < 2 or len(at) < 2 or sz[0] <= 0 or sz[1] <= 0:
    sys.exit(1)
print("%dx%d+%d+%d" % (sz[0], sz[1], at[0], at[1]))') || exit 0
        rec_mon=$(resolve_monitor window || true)
        target=(-w region -region "$geo")
        ;;
    screen)
        rec_mon=$(resolve_monitor screen "${2:-screen}" || true)
        target=(-w "${2:-screen}")
        ;;
    *)
        echo "usage: record.sh region | window | screen <monitor> | toggle-cursor | stop | alive | status" >&2
        exit 1
        ;;
esac

if ! ensure_runtime_dir; then
    msg="record.sh: cannot write recording tracking directory ($runtime_dir)"
    echo "$msg" >&2
    notify_record_error "$msg"
    exit 1
fi

if read -r old_pid old_start _ < <(read_pid_file); then
    if is_tracked_recorder "$old_pid" "$old_start"; then
        echo "record.sh: recording already active (pid $old_pid)" >&2
        exit 1
    fi
    remove_pid_file_if_owned "$old_pid" "$old_start"
fi

mkdir -p "$save_dir"
out="$save_dir/$(date +%Y-%m-%d-%H-%M-%S).mp4"

rec_pid=""
rec_start=""
pid_written=0
notified_start=0
cleanup() {
    if [[ -n "$rec_pid" && -n "$rec_start" ]] && is_tracked_recorder "$rec_pid" "$rec_start"; then
        return
    fi
    if [[ "$notified_start" == 1 ]]; then
        "$HOME/.config/Tide/bin/tide-qs" -p "$shell_dir" ipc call recording stopped >/dev/null 2>&1 || true
    fi
    if [[ "$pid_written" == 1 && -n "$rec_pid" && -n "$rec_start" ]]; then
        remove_pid_file_if_owned "$rec_pid" "$rec_start"
    fi
}
forward_sig() {
    if [[ -n "$rec_pid" ]]; then
        kill -INT "$rec_pid" 2>/dev/null || true
    fi
}
trap cleanup EXIT
trap forward_sig INT TERM

is_hdr=0
codec_args=(-q ultra -cr full -fm cfr)
if [[ -n "$rec_mon" ]] && monitor_is_hdr "$rec_mon"; then
    hdr_codec=$(pick_hdr_codec)
    if [[ -n "$hdr_codec" ]]; then
        is_hdr=1
        codec_args=(-k "$hdr_codec" -bm cbr -q 45000 -cr limited -fm cfr)
    fi
fi

# Temporarily enable monitor mode so the child keeps default SIGINT/SIGQUIT handling.
set -m
gpu-screen-recorder "${target[@]}" -a default_output -ac opus "${codec_args[@]}" -f 60 -o "$out" < /dev/null &
rec_pid=$!
set +m

if info=$(proc_stat_info "$rec_pid" 2>/dev/null); then
    read -r _ rec_start <<< "$info"
fi
rec_epoch=$(date +%s 2>/dev/null || echo 0)

if [[ -z "$rec_start" ]]; then
    if ! kill -0 "$rec_pid" 2>/dev/null; then
        rc=0
        wait "$rec_pid" || rc=$?
        exit "$rc"
    fi
    abort_untracked_child "$rec_pid"
    msg="record.sh: could not read recorder tracking info; aborted recording"
    echo "$msg" >&2
    notify_record_error "$msg"
    exit 1
fi

if ! write_pid_file "$rec_pid" "$rec_start" "$rec_epoch"; then
    abort_untracked_child "$rec_pid"
    msg="record.sh: could not save recording tracking file; aborted recording"
    echo "$msg" >&2
    notify_record_error "$msg"
    exit 1
fi
pid_written=1

if ! "$HOME/.config/Tide/bin/tide-qs" -p "$shell_dir" ipc call recording startManaged >/dev/null 2>&1; then
    abort_untracked_child "$rec_pid"
    remove_pid_file_if_owned "$rec_pid" "$rec_start"
    pid_written=0
    msg="record.sh: could not notify Tide island to show recording indicator; aborted recording"
    echo "$msg" >&2
    notify_record_error "$msg"
    exit 1
fi
notified_start=1
if [[ -n "$notify_label" ]] && command -v notify-send >/dev/null 2>&1; then
    hdr_tag=""
    [[ "$is_hdr" == 1 ]] && hdr_tag=" (HDR)"
    notify-send -t 2500 -a "Screen Recording" -- "Recording started" "$notify_label$hdr_tag · Press F12 to stop" >/dev/null 2>&1 || true
fi

rc=0
while true; do
    wait "$rec_pid" && rc=0 || rc=$?
    if ! is_tracked_recorder "$rec_pid" "$rec_start"; then
        if kill -0 "$rec_pid" 2>/dev/null; then
            wait "$rec_pid" && rc=0 || rc=$?
        fi
        break
    fi
done
if [[ -s "$out" ]] && command -v notify-send >/dev/null 2>&1; then
    hdr_tag=""
    [[ "$is_hdr" == 1 ]] && hdr_tag=" (HDR)"
    notify-send -t 4000 -a "Screen Recording" -- "Recording saved" "$(basename "$out")$hdr_tag in $save_dir" >/dev/null 2>&1 || true
fi
exit "$rc"
