#!/usr/bin/env bash
# Tide uninstaller: cleanly removes selected Tide files, configs, state, services,
# login screen tweaks, and optional Tide-specific packages.
#   ./uninstall.sh             interactive choices (select what to keep or remove)
#   ./uninstall.sh --yes       remove shell, Hyprland configs, and system helpers (no prompt)
#   ./uninstall.sh --all       remove everything Tide installed (except packages unless --packages)
#   ./uninstall.sh --dry-run   show what would be removed without changing anything
set -euo pipefail

main() {
    local DRY=0 YES=0 ALL=0 EXPLICIT=0
    local DO_SHELL=0 DO_HYPR=0 DO_STATE=0 DO_SYSTEM=0 DO_SDDM=0 DO_IWD=0 DO_REPO=0 DO_REPO_BACKUPS=0 DO_PACKAGES=0
    local FAILED=0

    usage() {
        cat <<'EOF'
Usage: ./uninstall.sh [OPTIONS]

Interactive by default (asks what to keep or remove).

Options:
  --dry-run        Print actions without changing anything
  --yes, -y        Non-interactive mode (default: shell + hypr + system; keeps state/SDDM/repo/backups/packages)
  --all            Select shell, hypr, state, system, SDDM, and ~/.config/Tide removal (keeps backups and --packages)
  --shell          Remove shell greeting hook, app tint, tide-awww.service, fonts, and ~/.current.wall
  --hypr           Restore/remove ~/.config/hypr/{hyprland.lua,hyprlock.conf,hypridle.conf,monitors.conf}
  --state          Remove ~/.local/state/tide and ~/.cache/tide
  --system         Remove /usr/lib/tide, polkit rule, and battery charge-limit unit/udev rule
  --sddm           Restore SDDM/SilentSDDM backups and remove Tide login-screen files
  --remove-repo    Remove ~/.config/Tide (unlinks symlink if cloned elsewhere; deletes if real dir)
  --remove-backups Remove *.before-tide and ~/.config/Tide.before-tide-* backups after restoring
  --packages       Remove Tide-only packages (keeps hyprland, networkmanager, pipewire, browsers, terminals)
  --help, -h       Show this help and exit
EOF
    }

    local a
    for a in "$@"; do
        case "$a" in
            --dry-run) DRY=1 ;;
            --yes|-y) YES=1 ;;
            --all) ALL=1 ;;
            --shell) DO_SHELL=1; EXPLICIT=1 ;;
            --hypr) DO_HYPR=1; EXPLICIT=1 ;;
            --state) DO_STATE=1; EXPLICIT=1 ;;
            --system) DO_SYSTEM=1; EXPLICIT=1 ;;
            --sddm) DO_SDDM=1; EXPLICIT=1 ;;
            --remove-repo) DO_REPO=1; EXPLICIT=1 ;;
            --remove-backups) DO_REPO_BACKUPS=1; EXPLICIT=1 ;;
            --packages) DO_PACKAGES=1; EXPLICIT=1 ;;
            --help|-h) usage; exit 0 ;;
            *)
                echo "Unknown option: $a" >&2
                usage >&2
                exit 2
                ;;
        esac
    done
    [ -t 0 ] || YES=1

    local HERE TIDE SYS TS
    HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
    TIDE="$HOME/.config/Tide"
    SYS="${TIDE_UNINSTALL_ROOT:-}"
    TS="$(date +%Y%m%d-%H%M%S)"

    local B=$'\e[1m' D=$'\e[2m' G=$'\e[32m' Y=$'\e[33m' R=$'\e[0m'
    step() { printf '\n%s● %s%s\n' "$B" "$1" "$R"; }
    say() { printf '  %s\n' "$*"; }
    warn() { printf '  %swarning:%s %s\n' "$Y" "$R" "$*"; }
    run() {
        if [ "$DRY" = 1 ]; then
            printf '  %swould run:%s %s\n' "$D" "$R" "$*"
        else
            "$@"
        fi
    }

    ask_yn() {
        local prompt="$1" def="${2:-Y}" ans
        if [ "$YES" = 1 ]; then
            [ "$def" = "Y" ] && return 0 || return 1
        fi
        local hint="[Y/n]"
        [ "$def" = "N" ] && hint="[y/N]"
        while true; do
            read -r -p "  ${prompt} ${hint} " ans
            ans="${ans:-$def}"
            case "$ans" in
                [yY]|[yY][eE][sS]) return 0 ;;
                [nN]|[nN][oO]) return 1 ;;
            esac
        done
    }

    remove_safe() {
        local p="$1" kind="${2:-any}"
        if [ -L "$p" ]; then
            if [ "$kind" = "symlink-ok" ]; then
                if ! run rm -f "$p"; then warn "failed to unlink $p"; FAILED=1; fi
            else
                warn "refusing symlink path: $p"
                FAILED=1
            fi
            return
        fi
        [ -e "$p" ] || return 0
        if [ -d "$p" ]; then
            if ! run rm -rf "$p"; then warn "failed to remove directory $p"; FAILED=1; fi
        else
            if ! run rm -f "$p"; then warn "failed to remove $p"; FAILED=1; fi
        fi
    }

    remove_sudo_safe() {
        local p="$1" kind="${2:-file}"
        if [ -L "$p" ]; then
            warn "refusing symlink path: $p"
            FAILED=1
            return
        fi
        [ -e "$p" ] || return 0
        if [ "$kind" = "dir" ]; then
            if [ ! -d "$p" ]; then warn "expected directory, skipping $p"; FAILED=1; return; fi
            if ! run sudo rm -rf "$p"; then warn "failed to remove $p"; FAILED=1; fi
        else
            if [ ! -f "$p" ]; then warn "expected regular file, skipping $p"; FAILED=1; return; fi
            if ! run sudo rm -f "$p"; then warn "failed to remove $p"; FAILED=1; fi
        fi
    }

    pick_backup_path() {
        local base="$1" cand="$1" n=1
        while [ -e "$cand" ] || [ -L "$cand" ]; do
            cand="${base}-${n}"
            n=$((n + 1))
        done
        printf '%s\n' "$cand"
    }

    restore_user_backup() {
        local bk="$1" dst="$2" saved=""
        if [ -L "$bk" ] || [ -L "$dst" ] || [ ! -f "$bk" ]; then
            warn "refusing unsafe restore for $dst (symlink or non-regular backup)"
            FAILED=1
            return 1
        fi
        if [ -e "$dst" ]; then
            if [ ! -f "$dst" ]; then
                warn "refusing unsafe restore for $dst (non-regular destination)"
                FAILED=1
                return 1
            fi
            if ! cmp -s "$dst" "$bk" 2>/dev/null; then
                saved="$(pick_backup_path "${dst}.before-tide-uninstall-${TS}")"
                if ! run cp -a "$dst" "$saved"; then
                    warn "failed to save current $dst -> $saved"
                    FAILED=1
                    return 1
                fi
                say "saved current $dst -> $(basename "$saved")"
            fi
        fi
        if ! run cp -a "$bk" "$dst"; then
            warn "failed to restore $bk -> $dst"
            FAILED=1
            return 1
        fi
        say "restored $dst from $(basename "$bk")"
        if [ "$DO_REPO_BACKUPS" = 1 ]; then
            remove_safe "$bk" "no-symlink"
        fi
        return 0
    }

    restore_sudo_backup() {
        local bk="$1" dst="$2" saved="" need_save=0
        if [ -L "$bk" ] || [ -L "$dst" ] || [ ! -f "$bk" ]; then
            warn "refusing unsafe SDDM backup restore for $dst"
            FAILED=1
            return 1
        fi
        if [ -e "$dst" ]; then
            if [ ! -f "$dst" ]; then
                warn "refusing unsafe SDDM backup restore for non-regular $dst"
                FAILED=1
                return 1
            fi
            if [ -r "$dst" ] && [ -r "$bk" ]; then
                if ! cmp -s "$dst" "$bk" 2>/dev/null; then
                    need_save=1
                fi
            elif [ "$DRY" = 1 ]; then
                say "would save current $dst -> $(basename "${dst}.before-tide-uninstall-${TS}") if modified"
            elif ! sudo cmp -s "$dst" "$bk" 2>/dev/null; then
                need_save=1
            fi
            if [ "$need_save" = 1 ]; then
                saved="$(pick_backup_path "${dst}.before-tide-uninstall-${TS}")"
                if ! run sudo cp -a "$dst" "$saved"; then
                    warn "failed to save current $dst -> $saved"
                    FAILED=1
                    return 1
                fi
                say "saved current $dst -> $(basename "$saved")"
            fi
        fi
        if ! run sudo cp -a "$bk" "$dst"; then
            warn "failed to restore $bk -> $dst"
            FAILED=1
            return 1
        fi
        say "restored $dst from $(basename "$bk")"
        if [ "$DO_REPO_BACKUPS" = 1 ]; then
            remove_sudo_safe "$bk" "file"
        fi
        return 0
    }

    step "Checking environment"
    [ "$(id -u)" = 0 ] && { echo "Run uninstall.sh as yourself, not root (it uses sudo only for root-owned files)." >&2; exit 1; }
    [ -n "${HOME:-}" ] && [ "$HOME" != "/" ] && [ -d "$HOME" ] || { echo "Invalid HOME directory: ${HOME:-unset}" >&2; exit 1; }

    local PKG_CANDIDATES=(
        sddm-silent-theme quickshell quickshell-bin awww awww-bin
        mpvpaper matugen matugen-bin cliphist gpu-screen-recorder
    )
    local INSTALLED_PKGS=() pkg
    if command -v pacman >/dev/null 2>&1; then
        for pkg in "${PKG_CANDIDATES[@]}"; do
            if pacman -Q "$pkg" >/dev/null 2>&1; then
                INSTALLED_PKGS+=("$pkg")
            fi
        done
    fi

    local HAS_SYSTEM=0 HAS_SDDM=0 HAS_IWD=0 HAS_REPO_BACKUPS=0
    if [ -e "${SYS}/usr/lib/tide/tide-root" ] || [ -L "${SYS}/usr/lib/tide/tide-root" ] \
       || [ -e "${SYS}/usr/share/polkit-1/actions/org.tide.root.policy" ] || [ -L "${SYS}/usr/share/polkit-1/actions/org.tide.root.policy" ] \
       || [ -e "${SYS}/etc/systemd/system/tide-charge-limit.service" ] || [ -L "${SYS}/etc/systemd/system/tide-charge-limit.service" ] \
       || [ -e "${SYS}/etc/udev/rules.d/90-tide-charge-limit.rules" ] || [ -L "${SYS}/etc/udev/rules.d/90-tide-charge-limit.rules" ]; then
        HAS_SYSTEM=1
    fi
    if [ -e "${SYS}/etc/NetworkManager/conf.d/tide-iwd.conf" ] || [ -L "${SYS}/etc/NetworkManager/conf.d/tide-iwd.conf" ]; then
        HAS_IWD=1
    fi

    local bk uf
    for bk in "${SYS}/etc/sddm.conf.d/zz-tide-theme.conf" "${SYS}/usr/share/sddm/themes/silent/backgrounds/tide" "${SYS}/usr/local/share/fonts/tide" \
              "${SYS}/etc/sddm.conf.before-tide" "${SYS}"/etc/sddm.conf.d/*.before-tide "${SYS}/var/lib/sddm/state.conf.before-tide" \
              "${SYS}"/usr/share/sddm/themes/silent/*.user "${SYS}"/usr/share/sddm/themes/silent/configs/*.user; do
        if [ -e "$bk" ] || [ -L "$bk" ]; then
            HAS_SDDM=1
            break
        fi
    done
    for bk in "$HOME/.config/Tide.before-tide-"* "$HOME/.config/hypr/"*.before-tide; do
        if [ -e "$bk" ] || [ -L "$bk" ]; then
            HAS_REPO_BACKUPS=1
            break
        fi
    done

    if [ "$ALL" = 1 ]; then
        DO_SHELL=1; DO_HYPR=1; DO_STATE=1; DO_SYSTEM=1; DO_SDDM=1; DO_REPO=1
    elif [ "$EXPLICIT" = 0 ]; then
        if [ "$YES" = 1 ]; then
            DO_SHELL=1; DO_HYPR=1; DO_SYSTEM=1
        else
            step "Choose what to remove"
            if ask_yn "Remove shell greeting, app tint, tide-awww service, user fonts, and ~/.current.wall?" "Y"; then DO_SHELL=1; fi
            if ask_yn "Restore/remove Tide Hyprland configs (~/.config/hypr/*)?" "Y"; then DO_HYPR=1; fi
            if ask_yn "Remove Tide state & cache (~/.local/state/tide, ~/.cache/tide)?" "N"; then DO_STATE=1; fi
            if [ "$HAS_SYSTEM" = 1 ]; then
                if ask_yn "Remove Tide root helper, polkit rule, and battery charge-limit unit?" "Y"; then DO_SYSTEM=1; fi
            fi
            if [ "$HAS_IWD" = 1 ]; then
                if ask_yn "Remove /etc/NetworkManager/conf.d/tide-iwd.conf (iwd Wi-Fi backend drop-in)?" "N"; then DO_IWD=1; fi
            fi
            if [ "$HAS_SDDM" = 1 ]; then
                if ask_yn "Restore/remove Tide SDDM and SilentSDDM login-screen changes?" "Y"; then DO_SDDM=1; fi
            fi
            if [ -L "$TIDE" ]; then
                if ask_yn "Unlink ~/.config/Tide symlink (keeps your separate clone folder)?" "Y"; then DO_REPO=1; fi
            elif [ -e "$TIDE" ]; then
                say "${Y}note:${R} $TIDE is a real directory (removing it deletes any personal/untracked files inside it)"
                if ask_yn "Delete $TIDE completely?" "N"; then DO_REPO=1; fi
            fi
            if [ "$HAS_REPO_BACKUPS" = 1 ]; then
                if ask_yn "Remove backup files (~/.config/Tide.before-tide-* and *.before-tide after restore)?" "N"; then DO_REPO_BACKUPS=1; fi
            fi
            if [ ${#INSTALLED_PKGS[@]} -gt 0 ]; then
                say "Tide-specific packages currently installed: ${INSTALLED_PKGS[*]}"
                if ask_yn "Uninstall those Tide-only packages too (keeps Hyprland/NetworkManager/browsers/terminals)?" "N"; then DO_PACKAGES=1; fi
            fi
        fi
    fi

    if [ "$DO_SHELL" = 0 ] && [ "$DO_HYPR" = 0 ] && [ "$DO_STATE" = 0 ] && [ "$DO_SYSTEM" = 0 ] \
       && [ "$DO_SDDM" = 0 ] && [ "$DO_IWD" = 0 ] && [ "$DO_REPO" = 0 ] && [ "$DO_REPO_BACKUPS" = 0 ] && [ "$DO_PACKAGES" = 0 ]; then
        say "Nothing selected; leaving everything untouched."
        exit 0
    fi

    # The package watcher is transient. Stop it before removing its script or build directory.
    if (( DO_SHELL || DO_STATE || DO_REPO )); then
        local qt_unit
        for qt_unit in tide-qt-repair.path tide-qt-repair.service; do
            if systemctl --user is-active --quiet "$qt_unit" 2>/dev/null; then
                if ! run systemctl --user stop "$qt_unit"; then
                    warn "failed to stop $qt_unit"
                    FAILED=1
                fi
            fi
        done
    fi

    # 1. Undo Tide hooks while $TIDE still exists
    if [ "$DO_SHELL" = 1 ]; then
        step "Shell integration and user services"
        local greet_bin="" tint_bin=""
        if [ -x "$TIDE/bin/tide-greet" ]; then greet_bin="$TIDE/bin/tide-greet"
        elif [ -x "$HERE/bin/tide-greet" ]; then greet_bin="$HERE/bin/tide-greet"; fi
        if [ -n "$greet_bin" ]; then
            if ! run "$greet_bin" uninstall; then warn "tide-greet uninstall failed"; FAILED=1; fi
        fi

        if [ -x "$TIDE/bin/tide-apptint" ]; then tint_bin="$TIDE/bin/tide-apptint"
        elif [ -x "$HERE/bin/tide-apptint" ]; then tint_bin="$HERE/bin/tide-apptint"; fi
        if [ -n "$tint_bin" ]; then
            if ! run "$tint_bin" off; then warn "tide-apptint off failed"; FAILED=1; fi
        fi

        if command -v pgrep >/dev/null 2>&1 && pgrep -f 'qs -p .*/Tide' >/dev/null 2>&1; then
            run pkill -f 'qs -p .*/Tide' || true
        fi

        local unit="$HOME/.config/systemd/user/tide-awww.service"
        if [ -e "$unit" ] || [ -L "$unit" ]; then
            if command -v systemctl >/dev/null 2>&1; then
                if systemctl --user is-active --quiet tide-awww.service 2>/dev/null; then
                    if ! run systemctl --user stop tide-awww.service; then warn "failed to stop tide-awww.service"; FAILED=1; fi
                fi
            fi
            remove_safe "$unit" "symlink-ok"
            if command -v systemctl >/dev/null 2>&1; then
                if ! run systemctl --user daemon-reload; then
                    warn "systemctl --user daemon-reload failed; fix your systemd user session"
                    FAILED=1
                fi
            fi
        fi

        remove_safe "$HOME/.local/share/fonts/tide" "no-symlink"
        remove_safe "$HOME/.current.wall" "symlink-ok"
        if command -v fc-cache >/dev/null 2>&1; then
            run fc-cache -f >/dev/null 2>&1 || true
        fi
    fi

    # 2. Restore / remove Tide Hyprland configs
    if [ "$DO_HYPR" = 1 ]; then
        step "Hyprland configs"
        local f dst bk mark tpl tpl_name saved
        for f in hyprland.lua hyprlock.conf hypridle.conf; do
            dst="$HOME/.config/hypr/$f"
            bk="${dst}.before-tide"
            case "$f" in
                hyprland.lua) mark="Tide/hypr/hyprland.lua"; tpl_name="hyprland-loader.lua" ;;
                hypridle.conf) mark="Written by Tide"; tpl_name="hypridle.conf" ;;
                hyprlock.conf) mark="Tide/colors/hyprlock-colors.conf"; tpl_name="hyprlock.conf" ;;
            esac
            tpl=""
            if [ -f "$TIDE/install/$tpl_name" ] && [ ! -L "$TIDE/install/$tpl_name" ]; then
                tpl="$TIDE/install/$tpl_name"
            elif [ -f "$HERE/install/$tpl_name" ] && [ ! -L "$HERE/install/$tpl_name" ]; then
                tpl="$HERE/install/$tpl_name"
            fi
            if [ -e "$bk" ] || [ -L "$bk" ]; then
                restore_user_backup "$bk" "$dst" || true
            elif [ -e "$dst" ] || [ -L "$dst" ]; then
                if [ -L "$dst" ] || [ ! -f "$dst" ]; then
                    say "kept non-regular/symlink $dst"
                elif grep -qsF "$mark" "$dst"; then
                    if [ -n "$tpl" ] && cmp -s "$dst" "$tpl" 2>/dev/null; then
                        if ! run rm -f "$dst"; then warn "failed to remove $dst"; FAILED=1; else say "removed $dst"; fi
                    else
                        saved="$(pick_backup_path "${dst}.before-tide-uninstall-${TS}")"
                        if ! run cp -a "$dst" "$saved"; then
                            warn "failed to save modified $dst -> $saved (keeping $dst)"
                            FAILED=1
                        elif ! run rm -f "$dst"; then
                            warn "failed to remove $dst (copy kept at $(basename "$saved"))"
                            FAILED=1
                        else
                            say "saved modified $dst -> $(basename "$saved") and removed $dst"
                        fi
                    fi
                else
                    say "kept custom $dst (no Tide marker found)"
                fi
            fi
        done

        local mon="$HOME/.config/hypr/monitors.conf"
        if [ -e "$mon" ] || [ -L "$mon" ]; then
            if [ -f "$mon" ] && [ ! -L "$mon" ] && [ "$(tr -d ' \t\r\n' < "$mon")" = "monitor=,preferred,auto,1" ]; then
                if ! run rm -f "$mon"; then warn "failed to remove $mon"; FAILED=1; else say "removed default $mon"; fi
            else
                say "kept custom $mon"
            fi
        fi
    fi

    # 3. Remove Tide state & cache (runs after tide-apptint off so apptint doesn't recreate state)
    if [ "$DO_STATE" = 1 ]; then
        step "State and cache"
        remove_safe "$HOME/.local/state/tide" "no-symlink"
        remove_safe "$HOME/.cache/tide" "no-symlink"
    fi

    # 4. System helpers (root-owned)
    if [ "$DO_SYSTEM" = 1 ]; then
        step "System helpers"
        remove_sudo_safe "${SYS}/usr/lib/tide/tide-root" "file"
        if [ -d "${SYS}/usr/lib/tide" ] && [ ! -L "${SYS}/usr/lib/tide" ]; then
            run sudo rmdir --ignore-fail-on-non-empty "${SYS}/usr/lib/tide" || true
        fi
        remove_sudo_safe "${SYS}/usr/share/polkit-1/actions/org.tide.root.policy" "file"

        local unit_sys="${SYS}/etc/systemd/system/tide-charge-limit.service"
        local udev_sys="${SYS}/etc/udev/rules.d/90-tide-charge-limit.rules"
        if [ -e "$unit_sys" ] || [ -L "$unit_sys" ] || [ -e "$udev_sys" ] || [ -L "$udev_sys" ]; then
            if [ -e "$unit_sys" ] && [ ! -L "$unit_sys" ]; then
                if ! run sudo systemctl disable --now tide-charge-limit.service; then
                    warn "failed to disable tide-charge-limit.service"
                    FAILED=1
                fi
            fi
            remove_sudo_safe "$unit_sys" "file"
            remove_sudo_safe "$udev_sys" "file"
            if ! run sudo systemctl daemon-reload; then warn "sudo systemctl daemon-reload failed"; FAILED=1; fi
            if command -v udevadm >/dev/null 2>&1; then
                if ! run sudo udevadm control --reload; then warn "sudo udevadm control --reload failed"; FAILED=1; fi
            fi
        fi
    fi

    if [ "$DO_IWD" = 1 ]; then
        step "NetworkManager iwd drop-in"
        remove_sudo_safe "${SYS}/etc/NetworkManager/conf.d/tide-iwd.conf" "file"
    fi

    # 5. SDDM & SilentSDDM
    if [ "$DO_SDDM" = 1 ]; then
        step "SDDM login screen"
        remove_sudo_safe "${SYS}/etc/sddm.conf.d/zz-tide-theme.conf" "file"
        remove_sudo_safe "${SYS}/usr/share/sddm/themes/silent/backgrounds/tide" "dir"
        remove_sudo_safe "${SYS}/usr/local/share/fonts/tide" "dir"

        for uf in "${SYS}"/usr/share/sddm/themes/silent/*.user "${SYS}"/usr/share/sddm/themes/silent/configs/*.user; do
            [ -e "$uf" ] || [ -L "$uf" ] || continue
            local ubk="${uf}.before-tide"
            if [ -e "$ubk" ] || [ -L "$ubk" ]; then
                restore_sudo_backup "$ubk" "$uf" || true
            elif [ -f "$uf" ] && [ ! -L "$uf" ]; then
                if [ -r "$uf" ]; then
                    if grep -qi "Tide" "$uf" 2>/dev/null; then
                        remove_sudo_safe "$uf" "file"
                    else
                        say "kept non-Tide $uf"
                    fi
                elif [ "$DRY" = 1 ]; then
                    say "would check/remove $uf if Tide-created"
                elif sudo grep -qi "Tide" "$uf" 2>/dev/null; then
                    remove_sudo_safe "$uf" "file"
                else
                    say "kept non-Tide $uf"
                fi
            else
                warn "refusing symlink or non-regular file: $uf"
                FAILED=1
            fi
        done

        for bk in "${SYS}/etc/sddm.conf.before-tide" "${SYS}"/etc/sddm.conf.d/*.before-tide "${SYS}/var/lib/sddm/state.conf.before-tide"; do
            [ -e "$bk" ] || [ -L "$bk" ] || continue
            local orig="${bk%.before-tide}"
            restore_sudo_backup "$bk" "$orig" || true
        done

        local dm
        dm=$(readlink -f "${SYS}/etc/systemd/system/display-manager.service" 2>/dev/null || true)
        if [ "$(basename "${dm:-none}")" = "sddm.service" ]; then
            say "note: display-manager.service still points to sddm.service (left active so your login manager isn't disabled)"
        fi
    fi

    # 6. Optional Tide-only packages
    if [ "$DO_PACKAGES" = 1 ]; then
        step "Tide packages"
        if [ ${#INSTALLED_PKGS[@]} -eq 0 ]; then
            say "no Tide-specific packages to remove"
        else
            local pac_flags=(-Rns)
            [ "$YES" = 1 ] && pac_flags+=(--noconfirm)
            if ! run sudo pacman "${pac_flags[@]}" "${INSTALLED_PKGS[@]}"; then
                warn "pacman failed to remove selected packages"
                FAILED=1
            fi
        fi
    fi

    # 7. Remove ~/.config/Tide last (after changing directory out of it)
    if [ "$DO_REPO" = 1 ] || [ "$DO_REPO_BACKUPS" = 1 ]; then
        step "Tide repository folder"
        cd "$HOME"
        if [ "$DO_REPO" = 1 ]; then
            if [ -L "$TIDE" ]; then
                remove_safe "$TIDE" "symlink-ok"
                say "if you cloned elsewhere (such as $HERE), remove that clone directory manually if no longer needed"
            elif [ -e "$TIDE" ]; then
                remove_safe "$TIDE" "no-symlink"
            fi
        fi
        if [ "$DO_REPO_BACKUPS" = 1 ]; then
            local rb
            for rb in "$HOME/.config/Tide.before-tide-"*; do
                [ -e "$rb" ] || [ -L "$rb" ] || continue
                remove_safe "$rb" "symlink-ok"
            done
        fi
    fi

    step "Done"
    if [ "$DRY" = 1 ]; then
        say "that was a dry run: nothing was changed"
    elif [ "$FAILED" = 1 ]; then
        say "${Y}Tide uninstall finished with warnings/errors (see above).${R}"
        exit 1
    else
        say "${G}Tide has been removed.${R}"
        say "Log out or restart if Hyprland or SDDM configs were restored/removed."
    fi
}

main "$@"
