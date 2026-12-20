#!/usr/bin/env bash
# Tide installer: run it once from the cloned folder, as yourself (not root).
#   ./install.sh            a few questions (browser, file manager, ...), then it checks
#                           this PC, installs what's missing and sets Tide up
#   ./install.sh --yes        no questions: only what Tide needs (choices skipped)
#   ./install.sh --with-sddm  also install and configure SDDM + SilentSDDM login screen
#   ./install.sh --dry-run    only say what it would do (combine with --yes)
#   ./install.sh --check-qt   check Tide's Quickshell and Qt versions without installing
#   ./install.sh --allow-qt-mismatch   accept a reported version mismatch during install
# It's safe to run again: anything already there is left as it is. Files it replaces
# are kept next to them as <file>.before-tide.
set -euo pipefail

DRY=0 YES=0 WITH_SDDM=0 CONFIG_FAILED=0 CHECK_QT=0 ALLOW_QT_MISMATCH=0
for a in "$@"; do
    case $a in
        --dry-run) DRY=1 ;;
        --check-qt) CHECK_QT=1 ;;
        --allow-qt-mismatch) ALLOW_QT_MISMATCH=1 ;;
        --yes|-y) YES=1 ;;
        --with-sddm) WITH_SDDM=1 ;;
    esac
done
[ -t 0 ] || YES=1          # not typed at a terminal: no questions
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
TIDE="$HOME/.config/Tide"
B=$'\e[1m' D=$'\e[2m' G=$'\e[32m' Y=$'\e[33m' R=$'\e[0m'
step() { printf '\n%s● %s%s\n' "$B" "$1" "$R"; }
say() { printf '  %s\n' "$*"; }
run() { if [ $DRY = 1 ]; then printf '  %swould run:%s %s\n' "$D" "$R" "$*"; else "$@"; fi; }
backup() {  # keep the user's own regular file once, next to it (never follow symlinks)
    if [ -L "$1" ] || [ -L "$1.before-tide" ]; then
        say "${Y}warning:${R} refusing to back up symlinked path $1"
        return 1
    fi
    if [ -e "$1" ] && [ ! -f "$1" ]; then
        say "${Y}warning:${R} refusing to back up non-regular path $1"
        return 1
    fi
    if [ -f "$1" ] && [ ! -e "$1.before-tide" ]; then
        run cp -a "$1" "$1.before-tide"
        say "kept yours as $1.before-tide"
    fi
}

install_user_file() {  # safely install $1 -> $2 without ever writing through a symlink
    local src="$1" dst="$2" mode="${3:-backup}" parent
    parent="$(dirname "$dst")"
    if [ -L "$parent" ]; then
        say "${Y}warning:${R} refusing to write into symlinked directory $parent (-> $(readlink "$parent" 2>/dev/null || echo '?'))"
        CONFIG_FAILED=1
        return 1
    fi
    if [ -L "$dst" ]; then
        say "${Y}warning:${R} refusing to overwrite symlinked config $dst (-> $(readlink "$dst" 2>/dev/null || echo '?')); manage it in your dotfiles or replace it with a regular file"
        CONFIG_FAILED=1
        return 1
    fi
    if [ -e "$dst" ] && [ ! -f "$dst" ]; then
        say "${Y}warning:${R} refusing to overwrite non-regular path $dst"
        CONFIG_FAILED=1
        return 1
    fi
    if [ "$mode" = "backup" ]; then
        if [ -L "$dst.before-tide" ]; then
            say "${Y}warning:${R} refusing to use symlinked backup path $dst.before-tide"
            CONFIG_FAILED=1
            return 1
        fi
        if ! backup "$dst"; then
            CONFIG_FAILED=1
            return 1
        fi
    fi
    if [ $DRY = 1 ]; then
        run cp "$src" "$dst"
    else
        local tmp
        tmp="$(mktemp "$parent/.$(basename "$dst").tide.XXXXXX")"
        if ! cp "$src" "$tmp" || ! mv -f "$tmp" "$dst"; then
            rm -f "$tmp" 2>/dev/null || true
            CONFIG_FAILED=1
            return 1
        fi
    fi
}

source "$HERE/install/qt.sh"
check_qt() {
    if ! select_qs; then
        echo "Could not verify Qt. Check qs -p \"$TIDE/modes/dev/shell\" --version -v." >&2
        return 1
    fi
    if [[ $qt_runtime == "$qt_built" ]]; then
        say "Quickshell and Qt match ($qt_runtime, $qs_bin)."
        return 0
    fi
    echo "Quickshell was built for Qt $qt_built but loads Qt $qt_runtime. Tide may crash." >&2
    if (( CHECK_QT )); then
        echo "Run ./install.sh to rebuild Quickshell for Tide." >&2
        return 1
    elif (( ALLOW_QT_MISMATCH )); then
        say "Skipping repair at your request despite the Qt mismatch."
    elif (( DRY )); then
        say "would install missing build dependencies and rebuild Quickshell for Qt $qt_runtime"
    else
        say "Building a Tide-only copy of Quickshell for Qt $qt_runtime. This may take several minutes."
        if ! bash "$HERE/install/rebuild-quickshell.sh" "$qt_runtime" ||
           ! select_qs || [[ $qt_runtime != "$qt_built" ]]; then
            echo "Quickshell repair failed. Desktop configuration was left untouched." >&2
            echo "Check the build errors above or update the full system and rerun the installer." >&2
            return 1
        fi
        say "Verified Quickshell for Qt $qt_runtime ($qs_bin)."
    fi
}

if (( CHECK_QT )); then
    check_qt
    exit 0
fi

# ---- the system ----
step "Checking this PC"
[ "$(id -u)" = 0 ] && { echo "Run it as yourself, not root (it asks for your password when it needs to)."; exit 1; }
command -v pacman >/dev/null || { echo "Tide's installer needs an Arch-based system (pacman) for now."; exit 1; }
say "Arch-based system: yes"

# ---- what you'd like with it (each can be skipped) ----
# ask "question" "key|Label|packages" ... → sets ANSWER to the key. Nothing is
# recommended: Enter means Skip where there is one, otherwise a number is needed.
ask() {
    local q=$1; shift
    local opts=("$@") i=1 o skip=""
    for o in "${opts[@]}"; do [ "${o%%|*}" = skip ] && skip=skip; done
    if [ $YES = 1 ]; then ANSWER=${skip:-${opts[0]%%|*}}; return; fi
    printf '\n  %s%s%s\n' "$B" "$q" "$R"
    for o in "${opts[@]}"; do o=${o#*|}; printf '    %s%d%s  %s\n' "$B" $i "$R" "${o%%|*}"; i=$((i + 1)); done
    while true; do
        read -r -p "  Number${skip:+ (Enter = skip)}: " n
        if [ -z "$n" ] && [ -n "$skip" ]; then ANSWER=skip; return; fi
        if [[ $n =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#opts[@]} ]; then ANSWER=${opts[$((n - 1))]%%|*}; return; fi
    done
}
pkgs_of() {  # the packages of the chosen option
    local o; for o in "${@:2}"; do [ "${o%%|*}" = "$1" ] && { o=${o#*|}; echo "${o#*|}"; return; }; done
}
EXTRA=()
step "A few choices"
[ $YES = 1 ] && say "no questions (--yes): only what Tide needs"

if [ -z "$(bash "$HERE/modes/dev/shell/scripts/aur-helper.sh" 2>/dev/null || true)" ]; then
    O=("yay|yay|" "paru|paru|"); ask "AUR helper (Tide needs one: some of its parts are in the AUR)" "${O[@]}"; WANT_HELPER=$ANSWER
fi
O=("firefox|Firefox|firefox" "chromium|Chromium|chromium" "brave|Brave|brave-bin" "zen|Zen Browser|zen-browser-bin" "chrome|Google Chrome|google-chrome" "skip|Skip (keep what I have)|")
ask "Web browser" "${O[@]}"; BROWSER=$ANSWER; EXTRA+=($(pkgs_of "$ANSWER" "${O[@]}"))
O=("nemo|Nemo|nemo" "nautilus|Nautilus (GNOME Files)|nautilus" "thunar|Thunar|thunar" "dolphin|Dolphin|dolphin" "skip|Skip (keep what I have)|")
ask "File manager (Super+E)" "${O[@]}"; FILES=$ANSWER; EXTRA+=($(pkgs_of "$ANSWER" "${O[@]}"))
# Tide needs a terminal (Super+Enter, the update window): with one of these already
# here, Skip keeps it; with none, one has to be picked (--yes takes the first)
O=("kitty|Kitty|kitty" "alacritty|Alacritty|alacritty" "foot|Foot|foot" "ghostty|Ghostty|ghostty" "wezterm|WezTerm|wezterm")
HAVE_TERM=""
# the one Tide already uses (a reinstall), else the first one here
cur=""
saved_greeting=""
if [ -f "$HERE/modes/dev/theme.json" ] && command -v python3 >/dev/null 2>&1; then
    saved=$(python3 -I - "$HERE/modes/dev/theme.json" <<'PYTHON'
import json, sys
with open(sys.argv[1]) as f:
    config = json.load(f)
if not isinstance(config, dict):
    sys.exit("Expected a JSON object in theme.json")
print(config.get("terminalGreeting", ""), config.get("terminal", ""), sep=":")
PYTHON
    ) || { echo "Could not read theme.json. Existing settings left untouched." >&2; exit 1; }
    saved_greeting=${saved%%:*}
    cur=${saved#*:}
fi
for t in $cur kitty alacritty foot ghostty wezterm; do if command -v "$t" >/dev/null; then HAVE_TERM=$t; break; fi; done
if [ -n "$HAVE_TERM" ]; then O+=("skip|Skip (keep $HAVE_TERM)|"); fi
ask "Terminal (Super+Enter)" "${O[@]}"; TERMINAL=$ANSWER; EXTRA+=($(pkgs_of "$ANSWER" "${O[@]}"))
if [ "$TERMINAL" = skip ]; then TERMINAL=$HAVE_TERM; fi
# what a terminal shows when it opens (Settings → Appearance → Terminal can change it)
O=("tide|Tide's breaking wave, in your wallpaper's colours|" "pokemon|A random Pokémon each time|pokemon-colorscripts-git")
if (( YES )) && [[ $saved_greeting == tide || $saved_greeting == pokemon ]]; then
    GREETING=$saved_greeting
else
    ask "Terminal greeting" "${O[@]}"
    GREETING=$ANSWER
fi
EXTRA+=($(pkgs_of "$GREETING" "${O[@]}"))
# Login screen (opt-in: --with-sddm or interactive selection; --yes keeps your current setup)
if [ $WITH_SDDM = 1 ]; then
    SDDM_CHOICE=sddm
    say "Login screen: SDDM with SilentSDDM (--with-sddm)"
else
    O=("sddm|SDDM with SilentSDDM (switches display manager to SDDM)|sddm sddm-silent-theme" "skip|Skip (keep my current login screen)|")
    ask "Login screen" "${O[@]}"; SDDM_CHOICE=$ANSWER
fi
EXTRA+=($(pkgs_of "$SDDM_CHOICE" "sddm|SDDM|sddm sddm-silent-theme" "skip|Skip|"))
# Bluetooth: only when the PC has it (no question)
BLUETOOTH=no
if [ -n "$(ls /sys/class/bluetooth 2>/dev/null || true)" ]; then BLUETOOTH=yes; EXTRA+=(bluez bluez-utils); say "Bluetooth: this PC has it, so it's set up"; fi
# a laptop: power modes (Power saver / Balanced / Performance), unless TLP or tuned
# already manage power (they'd fight)
LAPTOP=no
if ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
    LAPTOP=yes
    if pacman -Q tlp >/dev/null 2>&1 || pacman -Q tuned >/dev/null 2>&1 || pacman -Q tuned-ppd >/dev/null 2>&1; then
        say "Laptop: battery found (TLP or tuned manages power, so Tide leaves it to them)"
    else
        EXTRA+=(power-profiles-daemon); say "Laptop: battery found, power modes set up"
    fi
fi

# ---- packages ----
step "Packages"
PKGS=(
    git base-devel
    # the compositor and the shell
    hyprland quickshell uwsm xdg-desktop-portal-hyprland hyprpolkitagent hyprlock hypridle hyprpicker
    # wallpapers and colours
    awww mpvpaper matugen ffmpeg
    # sound, media, screens, network
    pipewire pipewire-pulse wireplumber libpulse playerctl brightnessctl networkmanager
    # clipboard, capture, OCR, recording
    wl-clipboard cliphist grim slurp tesseract tesseract-data-eng gpu-screen-recorder
    # Tide's tools
    python python-gobject libnotify zenity pacman-contrib curl polkit xdg-utils
    # the terminal greeting (bin/tide-greet)
    fastfetch
    # the lock screen's font (SDDM + sddm-silent-theme are opt-in via Login screen)
    ttf-iosevka-nerd
    # the volume app the control center opens
    pavucontrol
)
PKGS+=("${EXTRA[@]}")
# missing is what nothing installed provides (matugen-bin or matugen-git count as
# matugen); each missing one installs from the repos when they have it, else its -bin
# build from the AUR (only these have one)
need_err_file=$(mktemp)
need_out=""
need_rc=0
need_out=$(pacman -T "${PKGS[@]}" 2>"$need_err_file") || need_rc=$?
need_stderr=$(cat "$need_err_file" 2>/dev/null || true)
rm -f "$need_err_file"
NEED=()
if [ "$need_rc" = 0 ]; then
    NEED=()
elif [ "$need_rc" = 127 ] && [ -n "$need_out" ]; then
    mapfile -t NEED <<< "$need_out"
else
    echo "Could not check installed packages with pacman -T (exit $need_rc)${need_stderr:+: $need_stderr}" >&2
    exit 1
fi
MISSING=()
for p in "${NEED[@]}"; do
    if pacman -Si "$p" >/dev/null 2>&1; then MISSING+=("$p")
    else case $p in matugen|quickshell|awww) MISSING+=("$p-bin") ;; *) MISSING+=("$p") ;; esac; fi
done
if [ ${#MISSING[@]} -eq 0 ]; then
    say "everything Tide needs is installed"
else
    say "missing: ${MISSING[*]}"
    # an AUR helper for the packages that live in the AUR (yay or paru; yay if neither)
    HELPER=$(bash "$HERE/modes/dev/shell/scripts/aur-helper.sh" 2>/dev/null || true)
    if [ -z "$HELPER" ]; then
        HELPER=${WANT_HELPER:-yay}
        say "no AUR helper: installing $HELPER"
        run sudo pacman -S --needed --noconfirm git base-devel
        if [ $DRY = 0 ]; then
            tmp=$(mktemp -d)
            git clone --depth 1 "https://aur.archlinux.org/$HELPER-bin.git" "$tmp/$HELPER-bin"
            (cd "$tmp/$HELPER-bin" && makepkg -si --noconfirm)
            rm -rf "$tmp"
        else
            say "would build $HELPER-bin from the AUR"
        fi
    fi
    # the ones from the AUR are built from scripts anyone can edit: name them, and
    # (asked at a terminal) let the helper show each build script first, as the update
    # window does. --yes can't ask, so it says what it builds unreviewed.
    AUR=()
    for p in "${MISSING[@]}"; do pacman -Si "$p" >/dev/null 2>&1 || AUR+=("$p"); done
    [ ${#AUR[@]} -gt 0 ] && say "from the AUR: ${AUR[*]}"
    if [ $YES = 1 ]; then
        [ ${#AUR[@]} -gt 0 ] && say "${Y}--yes: built without showing their build scripts${R} (run without --yes to read them first)"
        case $HELPER in
            yay) run yay -S --needed --noconfirm --answerdiff None --answerclean None --removemake "${MISSING[@]}" ;;
            paru) run paru -S --needed --noconfirm --skipreview "${MISSING[@]}" ;;
        esac
    else
        case $HELPER in
            yay) run yay -S --needed --diffmenu --answerdiff All --answerclean None --removemake "${MISSING[@]}" ;;
            paru) run paru -S --needed --review "${MISSING[@]}" ;;
        esac
    fi
fi

# Check after package installation, before replacing any existing Tide setup.
step "Quickshell and Qt"
if (( DRY )) && ! command -v qs >/dev/null; then
    say "would check Qt compatibility after installing Quickshell"
else
    check_qt
fi

# ---- where Tide lives: ~/.config/Tide ----
step "Placing Tide in ~/.config/Tide"
if [ "$(readlink -f "$TIDE" 2>/dev/null)" = "$HERE" ]; then
    say "already there"
else
    if [ -e "$TIDE" ] || [ -L "$TIDE" ]; then run mv "$TIDE" "$TIDE.before-tide-$(date +%Y%m%d-%H%M%S)"; say "moved the old ~/.config/Tide aside"; fi
    run mkdir -p "$HOME/.config"
    run ln -s "$HERE" "$TIDE"
    say "linked $TIDE → $HERE"
fi

# ---- Hyprland: the loader points at Tide ----
step "Hyprland"
hypr_dir="$HOME/.config/hypr"
if [ -L "$hypr_dir" ]; then
    say "${Y}warning:${R} refusing to write configs into symlinked directory $hypr_dir (-> $(readlink "$hypr_dir" 2>/dev/null || echo '?'))"
    CONFIG_FAILED=1
else
    run mkdir -p "$hypr_dir"
    hypr_lua="$hypr_dir/hyprland.lua"
    if [ -L "$hypr_lua" ]; then
        if [ -f "$hypr_lua" ] && cmp -s "$HERE/install/hyprland-loader.lua" "$hypr_lua"; then
            say "Tide's loader is already in place (symlink kept untouched)"
        else
            install_user_file "$HERE/install/hyprland-loader.lua" "$hypr_lua" || true
        fi
    elif [ -f "$hypr_lua" ] && cmp -s "$HERE/install/hyprland-loader.lua" "$hypr_lua"; then
        say "Tide's loader is already in place"
    elif install_user_file "$HERE/install/hyprland-loader.lua" "$hypr_lua"; then
        say "~/.config/hypr/hyprland.lua now loads Tide"
    fi

    mon_conf="$hypr_dir/monitors.conf"
    if [ -L "$mon_conf" ]; then
        if [ -e "$mon_conf" ]; then
            say "monitors: kept existing symlinked monitors.conf"
        else
            say "${Y}warning:${R} refusing to write monitors.conf through symlinked path $mon_conf"
            CONFIG_FAILED=1
        fi
    elif [ ! -e "$mon_conf" ]; then
        if [ $DRY = 1 ]; then say "would write monitors.conf (every screen at its preferred mode)"
        else printf 'monitor=,preferred,auto,1\n' > "$mon_conf"; fi
        say "monitors: each screen at its best mode (change them in Settings → Monitors)"
    fi

    # the lock and idle configs: Tide's, unless they already are (Tide's Settings edit them)
    for f in hyprlock.conf hypridle.conf; do
        dst="$hypr_dir/$f"
        mark=$([ "$f" = hypridle.conf ] && echo "Written by Tide" || echo "Tide/colors/hyprlock-colors.conf")
        if [ -L "$dst" ]; then
            if [ -f "$dst" ] && grep -qsF "$mark" "$dst"; then
                say "$f: already Tide's (symlink kept untouched)"
            else
                install_user_file "$HERE/install/$f" "$dst" || true
            fi
        elif [ ! -e "$dst" ] || ! grep -qsF "$mark" "$dst"; then
            if install_user_file "$HERE/install/$f" "$dst"; then
                say "$f: Tide's"
            fi
        fi
    done
fi

# the lock screen, sized for the screens here (redone at every login)
if [ $DRY = 1 ]; then say "would size the lock screen for this PC's screens"
else "$HERE/bin/tide-lockconf" || true; fi

# ---- services ----
step "Services"
SERVICE_FAILED=0
if [ -L "$HOME/.config/systemd/user" ]; then
    say "${Y}warning:${R} refusing to write into symlinked directory $HOME/.config/systemd/user"
    CONFIG_FAILED=1
else
    run mkdir -p "$HOME/.config/systemd/user"
    install_user_file "$HERE/install/systemd/tide-awww.service" "$HOME/.config/systemd/user/tide-awww.service" no-backup || true
fi
if [ $DRY = 1 ]; then
    run systemctl --user daemon-reload
    say "wallpaper daemon: tide-awww (started at login)"
elif systemctl --user daemon-reload; then
    say "wallpaper daemon: tide-awww (started at login)"
else
    say "${Y}warning:${R} systemctl --user daemon-reload failed; fix your systemd user session and re-run"
    SERVICE_FAILED=1
fi
# Tide's root helper: the steps that need the password (charge limit, login screen,
# printer firewall) run from a root-owned copy, named in the password window
if [ $DRY = 1 ]; then say "would install Tide's root helper in /usr/lib/tide (and its polkit action)"
else
    sudo install -D -o root -g root -m 755 "$HERE/install/root/tide-root" /usr/lib/tide/tide-root
    sudo install -D -o root -g root -m 644 "$HERE/install/root/org.tide.root.policy" /usr/share/polkit-1/actions/org.tide.root.policy
    say "root helper: /usr/lib/tide/tide-root (asks for the password only when a setting needs it)"
fi
# Login screen setup (opt-in only; transactional rollback on failure)
LOGIN_FAILED=0
if [ "$SDDM_CHOICE" = sddm ]; then
    if [ $DRY = 1 ]; then
        say "would configure SilentSDDM login screen and point its session at Hyprland"
        dm=$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)
        if [ "$(basename "${dm:-none}")" != sddm.service ]; then
            [ -n "$dm" ] && say "your login screen was $(basename "$dm"): would switch to SDDM"
            run sudo systemctl enable -f sddm.service
        fi
    elif sudo /usr/lib/tide/tide-root login-install "$(id -u)"; then
        say "login screen theme: SilentSDDM"
        say "login screen: Hyprland is the session"
    else
        say "${Y}warning:${R} SDDM login setup failed; all login screen changes were rolled back"
        LOGIN_FAILED=1
    fi
else
    say "login screen: skipped (re-run with --with-sddm anytime to configure SilentSDDM)"
fi

# ---- fonts, colours, folders ----
step "Fonts, colours and folders"
if [ -L "$HOME/.local/share/fonts" ] || [ -L "$HOME/.local/share/fonts/tide" ]; then
    say "${Y}warning:${R} refusing to copy fonts into symlinked directory $HOME/.local/share/fonts/tide"
    CONFIG_FAILED=1
else
    run mkdir -p "$HOME/.local/share/fonts/tide"
    if [ $DRY = 1 ]; then say "would copy Tide's fonts to ~/.local/share/fonts/tide"
    else find "$HERE/fonts" -name '*.ttf' -exec cp -u {} "$HOME/.local/share/fonts/tide/" \;; fc-cache -f "$HOME/.local/share/fonts/tide" >/dev/null; fi
    say "fonts: Tide's (also for the lock screen)"
fi
if [ ! -f "$HERE/colors/colors.css" ]; then
    # until the first wallpaper: colours from Tide's blue
    run matugen color hex "#3C8CE0" -c "$HERE/colors/matugen.toml"
    say "colours: Tide's default (they follow your wallpaper from the first one you pick)"
fi
[ -f "$HERE/mode" ] || { if [ $DRY = 1 ]; then say "would set the mode to dev"; else echo dev > "$HERE/mode"; fi; }
run mkdir -p "$HOME/wallpapers"
say "wallpapers go in ~/wallpapers (Super+W)"
# the terminal greeting (Settings → Appearance → Terminal): Tide's wave, one line in
# your shell's startup file
if [ $DRY = 1 ]; then say "would add Tide's terminal greeting to your shell's startup"
else "$HERE/bin/tide-greet" install >/dev/null; say "terminal greeting: $([ "$GREETING" = pokemon ] && echo "Pokémon" || echo "Tide's wave") (Settings → Appearance)"; fi

# ---- your choices as Tide's defaults ----
step "Your apps"
if [ $DRY = 1 ]; then say "would set Tide's terminal to $TERMINAL and file manager to $FILES"
else
    python3 -I - "$HERE/modes/dev/theme.json" "$TERMINAL" "$FILES" "$GREETING" <<'PY'
import json, sys, os
p, term, files, greeting = sys.argv[1:]
try: d = json.load(open(p))
except FileNotFoundError: d = {}
d["terminal"] = term
if files != "skip": d["fileManager"] = files
d["terminalGreeting"] = greeting
os.makedirs(os.path.dirname(p), exist_ok=True)
json.dump(d, open(p, "w"), indent=2)
PY
fi
say "Super+Enter: $TERMINAL$([ "$FILES" != skip ] && echo ", Super+E: $FILES")"
case $BROWSER in
    firefox) desk=firefox.desktop ;; chromium) desk=chromium.desktop ;; brave) desk=brave-browser.desktop ;;
    zen) desk=zen.desktop ;; chrome) desk=google-chrome.desktop ;; *) desk= ;;
esac
if [ -n "$desk" ]; then run xdg-settings set default-web-browser "$desk" || true; say "default browser: $BROWSER"; fi
if [ "$BLUETOOTH" = yes ]; then run sudo systemctl enable bluetooth.service; say "Bluetooth: on (from the next start)"; fi
if [ "$LAPTOP" = yes ] && [[ " ${EXTRA[*]} " == *" power-profiles-daemon "* ]]; then run sudo systemctl enable --now power-profiles-daemon.service; say "power modes: on"; fi
# Tide's network controls use NetworkManager. Nothing is switched off without asking:
# with iwd, NetworkManager uses iwd for Wi-Fi (iwd keeps its saved networks); with
# systemd-networkd or dhcpcd, you're asked first (saved Wi-Fi may need entering again),
# and --yes leaves them alone. Changes take effect from the next start, so the install
# keeps its connection.
if ! systemctl -q is-active NetworkManager.service 2>/dev/null; then
    use_nm=1
    if systemctl -q is-enabled iwd.service 2>/dev/null || systemctl -q is-active iwd.service 2>/dev/null; then
        if [ $DRY = 1 ]; then say "would make NetworkManager use iwd for Wi-Fi (/etc/NetworkManager/conf.d/tide-iwd.conf)"
        else
            sudo mkdir -p /etc/NetworkManager/conf.d
            printf '# Tide: NetworkManager uses iwd for Wi-Fi, so iwd keeps its saved networks\n[device]\nwifi.backend=iwd\n' \
                | sudo tee /etc/NetworkManager/conf.d/tide-iwd.conf >/dev/null
        fi
        say "network: NetworkManager with iwd for Wi-Fi (your saved networks stay)"
    fi
    others=()
    for other in systemd-networkd.service dhcpcd.service; do
        systemctl -q is-enabled "$other" 2>/dev/null && others+=("$other")
    done
    if [ ${#others[@]} -gt 0 ]; then
        if [ $YES = 1 ]; then
            use_nm=0
            say "${Y}network: left as it is${R} (${others[*]} is in charge). Tide's Wi-Fi and network controls need NetworkManager; to switch:"
            say "  sudo systemctl disable ${others[*]} && sudo systemctl enable NetworkManager  (then restart; saved Wi-Fi may need entering again)"
        else
            printf '\n  %sNetwork%s: this PC uses %s. Tide'"'"'s Wi-Fi and network controls need NetworkManager.\n' "$B" "$R" "${others[*]}"
            say "Switching turns ${others[*]} off from the next start; saved Wi-Fi may need entering again."
            read -r -p "  Switch to NetworkManager? [y/N] " yn
            if [[ $yn == [yY]* ]]; then
                for other in "${others[@]}"; do run sudo systemctl disable "$other"; done
            else
                use_nm=0
                say "network: left as it is (Tide's network controls won't work until NetworkManager runs)"
            fi
        fi
    fi
    if [ $use_nm = 1 ]; then
        run sudo systemctl enable NetworkManager.service
        say "network: NetworkManager from the next start"
    fi
fi

# ---- the Steam helper: ships prebuilt as bin/tide-steam (no Rust needed) ----
if [ ! -x "$HERE/bin/tide-steam" ]; then
    if [ -f "$HERE/bin/tide-steam" ]; then run chmod +x "$HERE/bin/tide-steam"
    else say "${Y}the Steam helper (bin/tide-steam) is missing:${R} the game launcher can't install games until it's back (bin/build-tide-steam rebuilds it)"; fi
fi

step "Done"
if [ $DRY = 1 ]; then
    if [ "${CONFIG_FAILED:-0}" = 1 ]; then
        say "${Y}dry run found symlinked or non-regular config paths (see warnings above); nothing was changed.${R}"
        exit 1
    else
        say "that was a dry run: nothing was changed"
    fi
elif [ "${CONFIG_FAILED:-0}" = 1 ] || [ "${SERVICE_FAILED:-0}" = 1 ] || [ "${LOGIN_FAILED:-0}" = 1 ]; then
    if [ "${CONFIG_FAILED:-0}" = 1 ]; then say "${Y}symlinked or non-regular config paths were left untouched (see warnings above).${R}"; fi
    if [ "${SERVICE_FAILED:-0}" = 1 ]; then say "${Y}systemd user service reload failed (see warning above).${R}"; fi
    if [ "${LOGIN_FAILED:-0}" = 1 ]; then say "${Y}SDDM login setup failed and was rolled back (re-run with --with-sddm once fixed).${R}"; fi
    exit 1
else
    say "${G}Tide is installed.${R} Restart, pick Hyprland on the login screen and log in."
    say "Then: Super+W for a wallpaper, Super+Space for the launcher, Super+D for the control center."
fi
