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
