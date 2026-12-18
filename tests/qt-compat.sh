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
    systemctl)
        [[ $* == "--user start --no-block tide-qt-repair.service" ]] || exit 1
        echo retry >> "$HOME/queued" ;;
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
# Use a private pacman lock even if the host is performing an update.
fixture="$HOME/.config/Tide"
mkdir -p "$fixture/bin" "$fixture/install"
cp bin/tide-qs "$fixture/bin/"
cp install/qt.sh "$fixture/install/"
sed 's|/var/lib/pacman/db.lck|"$HOME/db.lck"|g' install/rebuild-quickshell.sh > "$fixture/install/rebuild-quickshell.sh"
start() { timeout 21 "$fixture/bin/tide-qs" -p "$fixture/modes/dev/shell"; }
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

# A compatible launch bypasses a busy database. A mismatch waits for both
# locks on a single deadline, then requests the watcher without blocking.
touch "$HOME/db.lck"
start > "$HOME/matched"
grep -Fq "$tide_qs_local" "$HOME/matched"
[[ ! -e $HOME/queued ]]
mv "$tide_qs_local" "$HOME/backup"
exec 8>"$tide_qs_dir/build.lock"
flock 8
(sleep 5; mv "$HOME/db.lck" "$HOME/released") &
release=$!
before=$SECONDS
start > "$HOME/deferred" 2>"$HOME/messages"
elapsed=$((SECONDS - before))
wait "$release"
flock -u 8
(( elapsed >= 14 && elapsed <= 18 ))
grep -Fq "$HOME/bin/qs" "$HOME/deferred"
grep -q 'Retrying in the background' "$HOME/messages"
[[ $(cat "$HOME/queued") == retry && $(wc -l < "$HOME/builds") == 2 ]]

# The queued service waits for pacman, then repairs once and reuses the result.
touch "$HOME/db.lck"
timeout 12 bash "$fixture/install/rebuild-quickshell.sh" --after-update &
retry=$!
sleep 3
[[ ! -e $tide_qs_local && $(wc -l < "$HOME/builds") == 2 ]]
mv "$HOME/db.lck" "$HOME/released"
wait "$retry"
start > "$HOME/repaired"
grep -Fq "$tide_qs_local" "$HOME/repaired"
[[ $(wc -l < "$HOME/builds") == 3 && ! -f $HOME/privileged ]]
echo "Qt lock and retry tests passed."
