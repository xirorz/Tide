#!/usr/bin/env bash
# No package installation, network, or running desktop required.
set -euo pipefail
cd "$(dirname "$0")/.."
export HOME
HOME=$(mktemp -d)
trap 'rm -r -- "$HOME"' EXIT
export PATH="$HOME/bin:$PATH"
mkdir "$HOME/bin"
source install/qt.sh
mkdir -p "$tide_qs_dir"

cat > "$HOME/bin/qs" <<'PROBE'
#!/bin/bash
[[ $1 == -p && $2 == "$HOME/.config/Tide/modes/dev/shell" ]] || exit 2
if [[ $3 == --version && $4 == -v ]]; then
    if [[ $0 == "$HOME/bin/qs" ]]; then build=$SYSTEM_QT; else build=$LOCAL_QT; fi
    echo "Qt: 6.12.1 (built against $build)"
else
    echo "$0 $3 $4"
fi
PROBE
chmod +x "$HOME/bin/qs"
launch() { bin/tide-qs -p "$HOME/.config/Tide/modes/dev/shell" ipc list; }
expect_mismatch() {
    if ./install.sh --check-qt --allow-qt-mismatch >"$HOME/log" 2>&1; then
        echo "Unexpected successful Qt check" >&2
        exit 1
    fi
    grep -q 'may crash' "$HOME/log"
}
export SYSTEM_QT=6.12.0 LOCAL_QT=6.12.1
expect_mismatch
cp "$HOME/bin/qs" "$tide_qs_local"
./install.sh --check-qt
[[ $(launch) == "$tide_qs_local ipc list" ]]
LOCAL_QT=6.11.0
expect_mismatch
SYSTEM_QT=6.12.1
LOCAL_QT=6.12.1
./install.sh --check-qt
[[ $(launch) == "$HOME/bin/qs ipc list" ]]
echo "Qt selection tests passed."

# Simulate an update made while logged out. Block all real systemd, package
# installation and git operations, and stand in for the compiler.
for program in systemctl systemd-run sudo notify-send pacman git cmake; do
    cat > "$HOME/bin/$program" <<'STUB'
#!/bin/bash
case ${0##*/} in
    systemctl) exit 1 ;;
    systemd-run) echo "$*" >> "$HOME/watch" ;;
    sudo) touch "$HOME/privileged"; exit 1 ;;
    notify-send) exit 0 ;;
    pacman) [[ $1 == -T ]] ;;
    git)
        if [[ $1 == clone ]]; then
            echo clone >> "$HOME/builds"
            mkdir -p "${!#}"
        elif [[ $3 == rev-parse ]]; then
            echo 4f508be500dea6e5732cc3d50382a0048b17e7b1
        fi ;;
    cmake)
        if [[ $1 == --build ]]; then
            mkdir -p "$2/src"
            cp "$HOME/bin/qs" "$2/src/quickshell"
        fi ;;
esac
STUB
    chmod +x "$HOME/bin/$program"
done
start() { bin/tide-qs -p "$HOME/.config/Tide/modes/dev/shell"; }
SYSTEM_QT=6.12.0
LOCAL_QT=6.11.0
echo '# old build' >> "$tide_qs_local"
cp "$tide_qs_local" "$HOME/previous"
launch >/dev/null
[[ ! -f $HOME/builds && ! -f $HOME/watch ]]
# Bad output must not replace the old executable.
start > "$HOME/start"
cmp "$HOME/previous" "$tide_qs_local"
grep -q 'PathChanged=/var/lib/pacman/local' "$HOME/watch"
grep -q 'did not verify' "$tide_qs_dir/rebuild.log"
LOCAL_QT=6.12.1
mv "$tide_qs_local" "$HOME/stale"
start > "$HOME/first" &
pid=$!
start > "$HOME/second"
wait "$pid"
grep -Fq "$tide_qs_local" "$HOME/first"
grep -Fq "$tide_qs_local" "$HOME/second"
[[ $(wc -l < "$HOME/builds") == 2 && ! -f $HOME/privileged ]]
echo "Qt automatic repair tests passed."
