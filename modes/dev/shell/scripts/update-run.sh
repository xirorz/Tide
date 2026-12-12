#!/usr/bin/env bash
# Runs the update inside the floating terminal (class tide-updates).
#   update-run.sh <real|dry> <aur 0|1> <flatpak 0|1> <snapshot 0|1> [run id] [review 0|1]
# AUR packages go through scripts/aur-review.sh: with review on (the default) each
# one's build script can be read here first.
# Everything the terminal shows is copied to $DIR/log (script(1) keeps pacman on a
# real tty, so its questions still work). Lines starting with "::tide::" are markers
# the updates panel follows: run <id>, step <name>, rc <step> <code>, end <seconds>.
mode=$1 aur=$2 flat=$3 snap=$4 id=$5 review=${6:-1}
[ "$review" = 0 ] && review=0 || review=1
id=${id//[^A-Za-z0-9._-]/}
# held back in the panel (comma-separated names): skipped, and said so
held=${TIDE_HELD:-}
held=${held//[^A-Za-z0-9@._+,-]/}
export TIDE_HELD=$held
# optional scoped run: TIDE_ONLY_GROUP (flatpak | aur) and optional TIDE_ONLY_TARGET (ref/app id or pkg)
only_group=${TIDE_ONLY_GROUP:-}
case $only_group in
    flatpak|aur) ;;
    *) only_group="" ;;
esac
only_target=${TIDE_ONLY_TARGET:-}
only_target=${only_target//[^A-Za-z0-9@._+\/-]/}
while [[ "$only_target" == -* ]]; do only_target=${only_target#-}; done
action=${TIDE_ACTION:-update}
case $action in
    update|uninstall) ;;
    *) action=update ;;
esac
here=$(dirname "$(readlink -f "$0")")
DIR="${XDG_RUNTIME_DIR:-$HOME/.cache}/tide-updates"
mkdir -p "$DIR" && chmod 700 "$DIR"
LOG="$DIR/log"
: > "$LOG"
echo $$ > "$DIR/pid"
start=$(date +%s)
fake=""
sh_quote() { printf '%q' "$1"; }
mark() { echo "::tide:: $*" >> "$LOG"; }
mark run "$id"
finish() {
    [ -n "$fake" ] && rm -f "$fake"
    [ -f "$DIR/pid" ] || return
    mark end $(( $(date +%s) - start ))
    rm -f "$DIR/pid"
}
trap finish EXIT
trap 'exit 129' HUP

# headings in the window: the accent (TIDE_ACCENT, from the shell) and greys
hex=${TIDE_ACCENT:-#F2A23C}; hex=${hex#\#}; hex=${hex: -6}
A=$(printf '\e[38;2;%d;%d;%dm' 0x${hex:0:2} 0x${hex:2:2} 0x${hex:4:2})
B=$'\e[1m' D=$'\e[38;2;154;154;160m' R=$'\e[0m'
say() { printf '%s\n' "$*"; }
heading() { printf '\n%s%s●%s %s%s%s  %s%s%s\n\n' "$A" "" "$R" "$B" "$1" "$R" "$D" "$2" "$R"; }
if [ "$action" = uninstall ]; then
    printf '\e]2;Uninstall\a'
    clear
    printf '\n%sUninstall%s\n%sConfirm removal and type your password right here. The panel follows along.%s\n' "$B" "$R" "$D" "$R"
else
    printf '\e]2;Updates\a'
    clear
    printf '\n%sUpdates%s\n%sAnswer questions and type your password right here. The panel follows along.%s\n' "$B" "$R" "$D" "$R"
fi

step() {  # step <name> <command>
    case $1 in
        pacman) heading "System packages" "pacman" ;;
        aur)
            if [ "$action" = uninstall ]; then heading "Uninstall AUR package" "pacman -Rns"
            else heading "AUR packages" "$(bash "$here/aur-helper.sh" "${TIDE_AUR_HELPER:-auto}")"
            fi ;;
        flatpak)
            if [ "$action" = uninstall ]; then heading "Uninstall Flatpak" "flatpak uninstall"
            else heading "Flatpak apps" "flatpak"
            fi ;;
    esac
    mark step "$1"
    script -qfea -c "$2" "$LOG"
    local rc=$?
    mark rc "$1" "$rc"
    return $rc
}

run_flatpak_group() {
    if [ -n "$only_target" ]; then
        step flatpak "flatpak update -y $(sh_quote "$only_target")"
        return $?
    fi
    if [ -z "$held" ]; then
        step flatpak "flatpak update -y"
        return $?
    fi
    # every ref with an update except those whose app ID or full ref is in held
    mapfile -t refs < <(
        flatpak remote-ls --updates --columns=application,ref 2>/dev/null \
        | awk -F'\t' -v h="$held" '
            BEGIN { n = split(h, a, ","); for (i = 1; i <= n; i++) if (a[i] != "") skip[a[i]] = 1 }
            { app=$1; ref=($2 != "" ? $2 : $1); if (ref != "" && !(app in skip) && !(ref in skip)) print ref }
        ' | grep -E '^[A-Za-z0-9._+/-]+$'
    )
    if [ "${#refs[@]}" -gt 0 ]; then
        flat_cmd="flatpak update -y"
        for r in "${refs[@]}"; do flat_cmd+=" $(sh_quote "$r")"; done
        step flatpak "$flat_cmd"
        return $?
    fi
    return 0
}

if [ "$mode" = dry ]; then
    if [ "$action" = uninstall ] && [ -n "$only_target" ]; then
        if [ "$only_group" = flatpak ]; then
            msg=":: flatpak uninstall $(sh_quote "$only_target")"
            step flatpak "bash -c 'echo $(sh_quote "$msg"); sleep 2; echo \"Uninstall complete.\"'"
        elif [ "$only_group" = aur ]; then
            msg=":: sudo pacman -Rns $(sh_quote "$only_target")"
            step aur "bash -c 'echo $(sh_quote "$msg"); sleep 2; echo \"(1/1) removing $only_target\"'"
        fi
    elif [ "$only_group" = flatpak ]; then
        msg=":: flatpak update -y${only_target:+ $(sh_quote "$only_target")}"
        step flatpak "bash -c 'echo $(sh_quote "$msg"); sleep 2; echo \"Updates complete.\"'"
    elif [ "$only_group" = aur ]; then
        step aur "bash $(sh_quote "$here/aur-review.sh") dry $review $(sh_quote "$only_target")"
    else
        # a rehearsal with the design's sample output: nothing is installed
        fake=$(mktemp)
        cat > "$fake" <<'EOF'
say() { printf '%s\n' "$1"; sleep "${2:-0.25}"; }
say ':: Synchronizing package databases...' 0.6
say ' core is up to date'; say ' extra is up to date'; say ' cachyos is up to date'
say ':: Starting full system upgrade...' 0.5
say 'resolving dependencies...'; say 'looking for conflicting packages...'
say ''; say 'Packages (3)  linux-cachyos-6.17.9-1  mesa-25.2.7-1  firefox-145.0.1-1'; say ''
say 'Total Download Size:   244.00 MiB'
read -r -p ':: Proceed with installation? [Y/n] ' a
say ':: Retrieving packages...' 1.2
say '(1/3) checking keys in keyring' 0.4; say '(2/3) checking package integrity' 0.4
say ':: Processing package changes...'
say '(1/3) upgrading linux-cachyos' 0.9; say '(2/3) upgrading mesa' 0.9; say '(3/3) upgrading firefox' 0.9
say 'warning: /etc/pacman.conf installed as /etc/pacman.conf.pacnew'
say ':: Running post-transaction hooks...' 0.6
say '(1/2) Updating linux initcpios...' 1; say '(2/2) Install DKMS modules' 1
EOF
        step pacman "bash $(sh_quote "$fake")"
        [ "$aur" = 1 ] && step aur "bash $(sh_quote "$here/aur-review.sh") dry $review"
        [ "$flat" = 1 ] && step flatpak "bash -c 'echo \":: flatpak update -y\"; sleep 2; echo \"Updates complete.\"'"
        rm -f "$fake"
        fake=""
    fi
else
    [ -z "$only_target" ] && [ -n "$held" ] && printf '%sHeld back (not updated): %s%s\n' "$D" "${held//,/, }" "$R"
    if [ "$action" = uninstall ] && [ -n "$only_target" ]; then
        if [ "$only_group" = flatpak ]; then
            step flatpak "flatpak uninstall $(sh_quote "$only_target")"
            ok=$?
        elif [ "$only_group" = aur ]; then
            if [ "$snap" = 1 ]; then step aur "sudo pacman -Rns $(sh_quote "$only_target")"
            else step aur "sudo env SNAP_PAC_SKIP=y pacman -Rns $(sh_quote "$only_target")"
            fi
            ok=$?
        fi
    elif [ "$only_group" = flatpak ]; then
        run_flatpak_group
        ok=$?
    elif [ "$only_group" = aur ]; then
        step aur "bash $(sh_quote "$here/aur-review.sh") real $review $(sh_quote "$only_target")"
        ok=$?
    else
        # snap-pac takes the before/after snapshots; SNAP_PAC_SKIP turns that off
        ign=""; [ -n "$held" ] && ign=" --ignore $(sh_quote "$held")"
        if [ "$snap" = 1 ]; then step pacman "sudo pacman -Syu$ign"; else step pacman "sudo env SNAP_PAC_SKIP=y pacman -Syu$ign"; fi
        ok=$?
        [ $ok = 0 ] && [ "$aur" = 1 ] && step aur "bash $(sh_quote "$here/aur-review.sh") real $review"
        [ $ok = 0 ] && [ "$flat" = 1 ] && run_flatpak_group
    fi
fi

finish
took=$(( $(date +%s) - start ))
took_s=$(( took / 60 ))m$(( took % 60 ))s; [ $took -lt 60 ] && took_s=${took}s
if [ "${ok:-0}" = 0 ] && ! grep -q '^::tide:: rc [a-z]* [1-9]' "$LOG"; then
    printf '\n%s✓%s %sAll done%s %sin %s%s\n' "$A" "$R" "$B" "$R" "$D" "$took_s" "$R"
else
    printf '\n\e[38;2;255;105;97m✕%s %sSomething didn\x27t finish.%s %sThe output above says what happened.%s\n' "$R" "$B" "$R" "$D" "$R"
fi
read -r -s -n 1 -p "${D}Press any key to close this window.${R}"
