# Tide

A Quickshell shell for Hyprland: a bar with an island, widgets, a control center,
Settings, themes ("modes") with sessions, a game launcher, park mode with a kid space,
an update center and a login screen manager. Lightweight, and every feature can be
turned off. The shell itself is in `modes/dev/shell`; its full notes are in
`modes/dev/README.md`.

**Already installed Tide?** [Update it once from the terminal, then use the Updates panel.](#update-tide)

![Tide on a 4K screen](docs/screenshots/desktop.jpg)

**The island in action**: the clock in the middle of the bar turns into whatever you need, then back.
The calculator, clipboard history, the resource center, the power menu, themes, the volume pop-up and a notification:

![The island morphing between tools](docs/screenshots/island-tour.webp)

## Screenshots

Close-ups at full size (taken on a 4K screen, interface at 115%), so the text is readable.

**The island**: the clock in the middle of the bar morphs into everything else.

| | |
|---|---|
| ![Launcher](docs/screenshots/launcher.png) | ![All apps](docs/screenshots/all-apps.png) |
| Launcher: recent apps and quick tools | Show all apps, A to Z |
| ![Math in the launcher](docs/screenshots/launcher-math.png) | ![Calculator](docs/screenshots/calculator.png) |
| Type math in the launcher | Calculator |
| ![Power menu](docs/screenshots/power-menu.png) | ![Themes](docs/screenshots/themes.png) |
| Power menu | Themes (modes) |
| ![Wallpapers](docs/screenshots/wallpapers.png) | ![Island at rest](docs/screenshots/island.png) |
| Wallpapers (images and videos) | The island at rest |

**Resource center**: GPU, CPU, memory, disk, network and processes, no terminal needed.

![Resource center](docs/screenshots/resource-center.png)

**Bar, control center and update center**

| | | |
|---|---|---|
| ![Control center](docs/screenshots/control-center.png) | ![Update center](docs/screenshots/updates.png) | ![Bar](docs/screenshots/bar-right.png) |
| Control center | Update center (hold back any package) | The bar's right side |

**Game launcher**: Steam, emulators and Lutris in one place; right-click a game for SteamGridDB art.

![Game launcher](docs/screenshots/game-launcher.jpg)
![Game art from SteamGridDB](docs/screenshots/game-art.jpg)

**Settings**

| | |
|---|---|
| ![Appearance](docs/screenshots/settings-appearance.png) | ![Monitors](docs/screenshots/settings-monitors.png) |
| Appearance | Monitors |
| ![Games](docs/screenshots/settings-games.png) | ![Login screen](docs/screenshots/settings-login-screen.png) |
| Games | Login screen (SilentSDDM) |
| ![Keybinds](docs/screenshots/settings-keybinds.png) | ![Terminal greeting](docs/screenshots/terminal-greeting.png) |
| Keybinds | Terminal greeting |

**Desktop widgets**

![Widgets](docs/screenshots/widgets.jpg)

## Update Tide

Already see a **Tide** row in the **Updates** panel? Skip straight to
[future updates](#future-updates-in-the-panel).

### One last manual update

If the panel has no **Tide** row, run this one-time update from a terminal.
You don't need to reinstall Tide or use `sudo`. These commands work even if
the installer linked `~/.config/Tide` to a clone elsewhere.

First, check where Tide came from and whether you have local changes.

```sh
git -C "$HOME/.config/Tide" remote get-url origin
git -C "$HOME/.config/Tide" status --short --branch
```

Continue only if the remote is the official `xirorz/Tide` repository on
GitHub, the branch is `main`, and there are no local changes or commits
ahead of `origin/main`. A “behind” count is fine. If you use a fork or have
local edits, review them in Git before updating.

Run both lines together to get the latest public version.

```sh
git -C "$HOME/.config/Tide" fetch origin main &&
git -C "$HOME/.config/Tide" merge --ff-only --no-autostash --no-overwrite-ignore FETCH_HEAD
```

If Git reports a conflict or refuses to fast-forward, stop and review the
files it lists. Avoid forcing the update or deleting local files.

After the update succeeds, **log out of Hyprland and log back in**. Open
**Updates** in the tray and look for the **Tide** row. If it says
**Up to date**, you're ready for future updates.

### Future updates in the panel

1. Open **Updates** from the tray. Tide checks automatically on the same
   schedule as package updates. Click **Check** in the **Tide** row to check now.
2. When an update is available, review the current and incoming commit IDs
   and the latest change. Click **Update Tide** in that row. The package
   update button handles system packages separately.
3. Quickshell may reload while the update installs. Log out and back in to
   apply all changes.

The panel leaves custom branches, forks, local edits and diverged histories
for manual review. It never resets or stashes your work.

## Install

On an Arch-based system (Arch, CachyOS, EndeavourOS…):

```sh
git clone https://github.com/xirorz/Tide.git
cd Tide
./install.sh
```

It asks only a few things, with nothing pre-picked: your web browser and file manager
(or skip, to keep what you have), your terminal, and the terminal greeting (Tide's wave
or a random Pokémon). It asks for an AUR helper too if the PC has none, and offers
SilentSDDM as an optional login screen (`--with-sddm` enables it non-interactively). Bluetooth is set up only when the PC has it. `./install.sh --yes` asks
nothing and skips optional SDDM. It uses Tide’s wave on a fresh install
and keeps your saved terminal greeting when you run it again.

Then the installer checks the PC, installs whatever is missing (from the
official repos and the AUR, with yay or paru; it installs yay if there's neither) and
sets Tide up: Hyprland's config, the lock and idle screens, the wallpaper daemon,
fonts, and colours (plus SilentSDDM if chosen). Files it replaces are kept next to
them as `<file>.before-tide`. It's safe to run again; `./install.sh --dry-run` only
shows what it would do. Then restart, pick Hyprland on the login screen and log in.

The installer checks Quickshell's Qt build and runtime versions before replacing
your desktop configuration. If they differ, it installs missing build dependencies
with pacman and builds a pinned Quickshell 0.3.2 from source as your user.
This can take several minutes. Tide verifies the result before saving it in
`~/.local/state/tide/quickshell/`. Other shells keep their usual Quickshell.
Tide prefers the regular `qs` again once its Qt versions match.

### Bluetooth reconnection

When Tide starts, Bluetooth powers on, or you pair a device, Tide enables
incoming connections on each powered adapter with an unblocked paired device
if BlueZ supports it. This setting applies to the whole adapter. Tide leaves
discovery, visibility and device trust unchanged. Devices that initiate their
own connection can reconnect with Control Center closed. For devices that
need the computer to initiate the connection, use **Connect** in Control Center.

### After system updates

When Tide starts, it asks systemd to watch the local pacman database for changes.
After a package transaction finishes, Tide checks Qt again. If needed, it builds
a replacement in the background without restarting your session. The next
launch uses the verified build. Tide also checks at startup, so an update made
while logged out can add several minutes to the next launch.

If pacman or another rebuild is busy, Tide waits up to 15 seconds at login,
then retries the repair in the background for up to 45 minutes. Tide tries
the available Quickshell immediately after that wait. If Qt still mismatches,
Quickshell may crash. The next launch picks up a verified replacement.
The 15-second limit applies to waiting for locks, not to compilation.

Existing users can start the watcher after updating Tide with
`~/.config/Tide/bin/tide-qs --watch-updates` or wait for the next login.
Automatic repairs run as your user. Missing build tools are downloaded from
the configured repositories over HTTPS, checked against pacman's hashes and
signatures, and unpacked temporarily. A failed repair leaves the old build in
place. At launch Tide then tries the installed `qs`, which may crash on a mismatch.

Run `./install.sh --check-qt` to diagnose without installing anything. Check
`~/.local/state/tide/quickshell/rebuild.log` for build errors or
`journalctl --user -u tide-qt-repair.service` for watcher errors.
Rerun `./install.sh` to install missing tools and retry. The installer stops on
failure before changing desktop configuration. Its `--allow-qt-mismatch` flag
skips repair for that installation only.

To uninstall or cleanly reset Tide later (interactive choices, `--dry-run`, `--all`, or `--packages`):

```sh
./uninstall.sh
```

It works from a bare console right after installing Arch or CachyOS: you need your user
(with sudo), a network connection and git (`sudo pacman -S git`).

Tide lives in `~/.config/Tide` (the installer links it there if you cloned it
elsewhere). Your own settings are made on first use and stay out of the repo; extras
only your PC needs (its hardware, apps, startup programs) go in `hypr/local.lua`.

## Credits

- Login screen theme: [SilentSDDM](https://github.com/uiriansan/SilentSDDM) by uiriansan (GPL-3.0), installed from its own AUR package (`sddm-silent-theme`); Tide ships none of its files and only writes its own settings file next to the theme
- Fonts (SIL Open Font License, licences next to each in `fonts/`): Inter, Geist,
  DM Sans, IBM Plex Sans, Space Grotesk, Orbitron, Monoton, JetBrains Mono, Fredoka
- Steam helper: `vendor/ugos-steam` (built into `bin/tide-steam`)

## License

Tide is free software under the [GNU General Public License v3.0](LICENSE): use it,
change it and share it as you like. If you share a changed version, it stays under
GPL-3.0 with its source available, the same licence SilentSDDM uses. Fonts and other
third-party parts keep their own licences, listed under Credits.

## Support

Tide is free and stays free. If it's useful to you and you'd like to say thanks, you
can buy me a coffee — completely optional, and appreciated.

[![Support Tide on Ko-fi](https://img.shields.io/badge/Ko--fi-Support%20Tide-ff5e5b?logo=ko-fi&logoColor=white)](https://ko-fi.com/xirorz)
