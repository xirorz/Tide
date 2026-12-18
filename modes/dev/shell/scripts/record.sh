#!/usr/bin/env bash
# Record the screen with gpu-screen-recorder.
#   record.sh region | window | screen <monitor> | stop | alive | status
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
        recorder_state
        rc=$?
        if [[ "$rc" -eq 2 ]]; then
            exit 2
        elif [[ "$rc" -eq 1 ]]; then
            remove_pid_file_if_owned "$rec_pid" "$rec_start"
            exit 0
        fi
        if ! kill -INT "$rec_pid" 2>/dev/null; then
            if is_tracked_recorder "$rec_pid" "$rec_start"; then
                echo "record.sh: could not signal recorder (pid $rec_pid)" >&2
                exit 1
            fi
            if kill -0 "$rec_pid" 2>/dev/null && ! proc_stat_info "$rec_pid" >/dev/null 2>&1; then
                echo "record.sh: cannot verify recorder status (pid $rec_pid)" >&2
                exit 2
            fi
            remove_pid_file_if_owned "$rec_pid" "$rec_start"
            exit 0
        fi
        for ((i = 0; i < 50; i++)); do
            if ! is_tracked_recorder "$rec_pid" "$rec_start"; then
                if kill -0 "$rec_pid" 2>/dev/null && ! proc_stat_info "$rec_pid" >/dev/null 2>&1; then
                    echo "record.sh: cannot verify recorder status (pid $rec_pid)" >&2
                    exit 2
                fi
                remove_pid_file_if_owned "$rec_pid" "$rec_start"
                exit 0
            fi
            sleep 0.1
        done
        echo "record.sh: recorder (pid $rec_pid) did not stop within 5s" >&2
        exit 1
        ;;
    region)
        geo=$(slurp -f "%wx%h+%x+%y") || exit 0
        [[ -n "$geo" ]] || exit 0
        target=(-w region -region "$geo")
        ;;
    window)
        geo=$(hyprctl activewindow -j | python3 -I -c 'import json, sys
w = json.load(sys.stdin)
sz, at = w.get("size") or [], w.get("at") or []
if len(sz) < 2 or len(at) < 2 or sz[0] <= 0 or sz[1] <= 0:
    sys.exit(1)
print("%dx%d+%d+%d" % (sz[0], sz[1], at[0], at[1]))') || exit 0
        target=(-w region -region "$geo")
        ;;
    screen)
        target=(-w "${2:-screen}")
        ;;
    *)
        echo "usage: record.sh region | window | screen <monitor> | stop | alive | status" >&2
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

# Temporarily enable monitor mode so the child keeps default SIGINT/SIGQUIT handling.
set -m
gpu-screen-recorder "${target[@]}" -q ultra -a default_output -ac opus -cr full -f 60 -o "$out" < /dev/null &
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
exit "$rc"
