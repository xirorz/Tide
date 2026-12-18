# Shared by the installer and Tide's launcher. Query with the actual shell
# path so a path-specific qs wrapper selects the same binary as at login.
tide_qs_dir="$HOME/.local/state/tide/quickshell"
tide_qs_local="$tide_qs_dir/quickshell"

probe_qt() {
    local info line
    local pattern='^Qt:[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+)[[:space:]]+\(built against ([0-9]+\.[0-9]+\.[0-9]+)\)'
    info=$(LC_ALL=C "$1" -p "$HOME/.config/Tide/modes/dev/shell" --version -v 2>&1) || return 1
    while IFS= read -r line; do
        if [[ $line =~ $pattern ]]; then
            qt_runtime=${BASH_REMATCH[1]}
            qt_built=${BASH_REMATCH[2]}
            return 0
        fi
    done <<< "$info"
    return 1
}

select_qs() {
    qs_bin=qs
    probe_qt qs || return 1
    if [[ $qt_runtime != "$qt_built" && -x $tide_qs_local ]]; then
        local runtime=$qt_runtime built=$qt_built
        if probe_qt "$tide_qs_local" && [[ $qt_runtime == "$runtime" && $qt_built == "$runtime" ]]; then
            qs_bin=$tide_qs_local
        else
            qt_runtime=$runtime
            qt_built=$built
        fi
    fi
}
