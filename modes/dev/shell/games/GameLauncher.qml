import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import ".."
import "../components"
import "../services"

// The game launcher (the design's "Game launcher" artboard), full screen on the main
// monitor while Games.open: the selected game's art behind everything, the library
// sidebar (search, Library and Platforms with counts), the selected game (platform,
// title, when you last played and for how long, Play / Resume, favourite, the "Pause
// local AI while playing" switch), and the shelf of covers. Keys: arrows move, Enter
// plays, typing searches, Esc clears the search, then closes.
PanelWindow {
    id: gl
    required property real progress
    screen: Quickshell.screens.find(s => s.name === (Games.targetMonitor || Theme.monitor)) || Quickshell.screens[0]
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: !Games.open || Games.gameUp ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive
    WlrLayershell.namespace: "tide-games"
    color: "transparent"
    mask: Games.open ? null : passThrough
    Region { id: passThrough }
    visible: !Games.picking && !IslandState.steppedAside

    // The design is a 1440 × 900 full-screen view: every size scales with the screen
    // (2.4× on a 4K monitor), so the launcher reads the same on any display.
    readonly property real k: Math.min(width / 1440, height / 900)
    function u(px) { return Math.round(px * k); }

    // ---- what's shown ----
    property string cat: "all"            // all | recent | fav | steam
    property string query: ""
    property int sel: 0
    readonly property real contentX: Games.sidebarHidden ? gl.u(48) : gl.u(304)
    readonly property int shelfCols: Games.sidebarHidden ? 7 : 6
    // platforms: names and badges from games.py; icons from the design (a pad for the rest)
    readonly property var icons: ({ steam: "M12 3a9 9 0 100 18 9 9 0 000-18zM9 14l3 1.5M15 9a2 2 0 100 4 2 2 0 000-4z",
        switch: "M8 4h3v16H8a3 3 0 01-3-3V7a3 3 0 013-3zM13 4h3a3 3 0 013 3v10a3 3 0 01-3 3h-3zM8 8h0M16 15h0",
        gc: "M12 3l8 4.5v9L12 21l-8-4.5v-9z", ps2: "M4 7h16v10H4zM8 11h3M15 11h1", gba: "M5 8h14v8H5zM8 11v2M7 12h2M16 12h0" })
    function plat(k) {
        const p = Games.platformInfo[k] || { name: k, short: k.toUpperCase() };
        return { name: p.name, short: p.short, icon: icons[k] || "M6 10h4M8 8v4M15 11h.01M18 9h.01M7 6h10a4 4 0 014 4v4a4 4 0 01-4 4H7a4 4 0 01-4-4v-4a4 4 0 014-4z" };
    }
    // a game without art: the design's glow from colors picked by its title
    function glow(s) { let h = 0; for (const c of s) h = (h * 31 + c.charCodeAt(0)) >>> 0; return Qt.hsla((h % 360) / 360, 0.55, 0.55, 1); }
    readonly property var all: Games.games.slice().sort((a, b) => (b.installed !== false) - (a.installed !== false) || b.lastPlayed - a.lastPlayed || a.title.localeCompare(b.title))
    readonly property var shown: {
        let l = all;
        if (cat === "recent") l = l.filter(g => g.lastPlayed > 0).slice(0, 8);
        else if (cat === "installed") l = l.filter(g => g.installed !== false);
        else if (cat === "fav") l = l.filter(g => Games.isFav(g.id));
        else if (cat !== "all") l = l.filter(g => g.platform === cat);
        const q = query.trim().toLowerCase();
        return q ? l.filter(g => g.title.toLowerCase().indexOf(q) >= 0) : l;
    }
    readonly property var g: shown[Math.min(sel, shown.length - 1)] || null
    onShownChanged: if (sel >= shown.length) sel = Math.max(0, shown.length - 1)
    readonly property var titles: Object.assign({ all: "All games", installed: "Installed", recent: "Recently played", fav: "Favorites" },
        ...Object.keys(Games.platformInfo).map(k => ({ [k]: Games.platformInfo[k].name })))

    function ago(t) {
        if (!t) return "Never played";
        const days = Math.floor((Date.now() / 1000 - t) / 86400);
        const when = days <= 0 ? "today" : days === 1 ? "yesterday" : days < 7 ? days + " days ago" : days < 14 ? "last week"
            : days < 30 ? Math.floor(days / 7) + " weeks ago" : days < 60 ? "last month" : days < 365 ? Math.floor(days / 30) + " months ago"
            : days < 730 ? "1 year ago" : Math.floor(days / 365) + " years ago";
        return "Played " + when;
    }
    function fpsPosShort(p) {
        return p === "top-left" ? "TL" : p === "top-right" ? "TR" : p === "bottom-left" ? "BL" : p === "bottom-right" ? "BR" : "";
    }
    function formatPlaytime(mins) {
        if (!mins || mins <= 0) return "";
        if (mins < 1) return mins >= 0.25 ? "< 1 min" : "";
        const m = Math.round(mins);
        if (m < 60) return m + " min";
        const h = Math.floor(m / 60), rem = m % 60;
        if (h >= 100) return Math.round(m / 60) + " h";
        return rem ? h + "h " + rem + "m" : h + "h";
    }
    function shortPlaytime(mins) {
        if (!mins || mins < 1) return "";
        const m = Math.round(mins);
        if (m < 60) return m + "m";
        const h = Math.floor(m / 60), rem = m % 60;
        if (h >= 100) return Math.round(m / 60) + "h";
        return rem ? h + "h " + rem + "m" : h + "h";
    }
    function meta(x) {
        if (!x) return "";
        if (Games.isRunning(x)) {
            const sess = Games.sessionMinutes(x);
            const sessTxt = sess >= 1 ? formatPlaytime(sess) : "";
            const totTxt = formatPlaytime(x.playtime);
            if (sessTxt && totTxt && Math.round(sess) < Math.round(x.playtime || 0))
                return "Running · " + sessTxt + " (" + totTxt + " total)";
            if (sessTxt) return "Running · " + sessTxt;
            return totTxt ? "Running now · " + totTxt + " total" : "Running now";
        }
        if (Games.downloading(x)) {
            const d = Games.installing[x.appid];
            return (d.state === "Downloading" ? "Downloading " : d.state + " ") + Math.round(d.percent) + "%" + (d.total ? " · " + Games.gb(d.done) + " of " + Games.gb(d.total) : "");
        }
        const pt = formatPlaytime(x.playtime);
        if (x.installed === false) return "Not installed" + (pt ? " · " + ago(x.lastPlayed).toLowerCase() + " · " + pt : "");
        return ago(x.lastPlayed) + (pt ? " · " + pt : "");
    }
    readonly property var gameLauncher: gl       // handed to the emulator set-up
    function close() { Games.open = false; }
    property bool details: false             // the selected game's details (Uninstall)
    property bool confirmUninstall: false
    property int detailsBtnIdx: 1
    property bool optionsOpen: false         // Y button / ... menu (Art, Open in Steam, Uninstall...)
    property int optIdx: 0
    property bool optConfirmUninstall: false
    property int installBtnIdx: 1
    property int cancelBtnIdx: 0
    property int artIdx: 0
    property string artFocus: "grid"         // "grid" | "footer"
    property int artFooterIdx: 1             // 0: reset, 1: close
    property string panel: ""             // "", "emulators", "edit": the emulator set-up (mouse and keyboard)
    readonly property bool modalOpen: panel !== "" || Games.artGame !== null || Games.installAsk !== null || Games.cancelAsk !== null || details || optionsOpen || Games.launching !== null
    function back() {
        if (Games.artGame) Games.artGame = null;
        else if (Games.installAsk) Games.dismissInstallAsk();
        else if (Games.cancelAsk) Games.dismissCancelAsk();
        else if (details) { details = false; confirmUninstall = false; }
        else if (optionsOpen) { optionsOpen = false; optConfirmUninstall = false; }
        else if (Games.launching) Games.cancelLaunch();
        else if (panel) panel = panel === "edit" ? "emulators" : "";
        else if (query) query = "";
        else close();
    }
    // controller navigation across all zones: "shelf" | "hero" | "top" | "side"
    property string zone: "shelf"
    property int heroIdx: 0
    property int topIdx: 0
    property int sideIdx: 0
    readonly property var cats: ["all", "installed", "recent", "fav"].concat(Object.keys(Games.platformInfo).filter(k => all.some(x => x.platform === k)))
    readonly property var heroActions: {
        if (!gl.g) return [];
        const l = ["play", "fav", "art", "details", "options"];
        if (Addons.aiEnabled) l.push("pauseAi");
        if (Games.mangoFound) l.push("fps");
        if (Games.mangoFound && Games.fpsEnabled) l.push("contrast");
        if (Games.gamescopeFound) l.push("gamescope");
        return l;
    }
    onHeroActionsChanged: if (heroIdx >= heroActions.length) heroIdx = Math.max(0, heroActions.length - 1)
    readonly property string heroFocused: zone === "hero" ? (heroActions[heroIdx] || "") : ""
    readonly property var topActions: ["sidebar", "settings", "close"]
    readonly property string topFocused: zone === "top" ? (topActions[topIdx] || "") : ""
    readonly property var sideItems: {
        const l = gl.cats.map(k => ({ kind: "cat", key: k }));
        if (Games.appCount > 0) l.push({ kind: "showApps" });
        l.push({ kind: "addGame" }, { kind: "emuSettings" }, { kind: "hideSidebar" });
        return l;
    }
    onSideItemsChanged: if (sideIdx >= sideItems.length) sideIdx = Math.max(0, sideItems.length - 1)
    readonly property var sideFocusedItem: zone === "side" ? (sideItems[sideIdx] || null) : null
    readonly property var optionItems: {
        if (!gl.g) return [];
        const dl = Games.downloading(gl.g);
        const run = Games.isRunning(gl.g);
        const inst = gl.g.installed === false;
        const fav = Games.isFav(gl.g.id);
        const l = [
            { key: "play", label: dl ? "Cancel download" : inst ? "Install" : run ? "Resume" : "Play", icon: dl ? "M6 6 L18 18 M18 6 L6 18" : inst ? "M12 4v11M7 10l5 5 5-5M5 20h14" : "M8 5 V19 L19 12 Z" }
        ];
        if (gl.g.platform !== "steam" && !inst && !run && !dl && Games.effectiveGamescope(gl.g))
            l.push({ key: "play_direct", label: "Launch without Gamescope", icon: "M8 5 V19 L19 12 Z" });
        if (gl.g.platform !== "steam" && !inst && Games.gamescopeFound) {
            const ov = Games.gameOverride(gl.g.id);
            const gsMode = ov.gamescope || "auto";
            const hdrMode = ov.hdr || "auto";
            l.push({
                key: "ov_gamescope",
                label: "Gamescope: " + (gsMode === "on" ? "Always on" : gsMode === "off" ? "Always off" : ("Default (" + (Games.gamescopeEnabled ? "On" : "Off") + ")")),
                icon: "M4 6h16v12H4z M8 10h8v4H8z"
            });
            if (Games.effectiveGamescope(gl.g) || hdrMode !== "auto") {
                l.push({
                    key: "ov_hdr",
                    label: "Gamescope HDR: " + (hdrMode === "on" ? "Always on" : hdrMode === "off" ? "Always off" : ("Default (" + (Games.gamescopeHdr ? "On" : "Off") + ")")),
                    icon: "M12 3v3M12 18v3M3 12h3M18 12h3M5.6 5.6l2.1 2.1M16.3 16.3l2.1 2.1M5.6 18.4l2.1-2.1M16.3 7.7l2.1-2.1M12 8a4 4 0 100 8 4 4 0 000-8z"
                });
            }
        }
        l.push(
            { key: "art_cover", label: "Choose cover art", icon: "M4 5h16v14H4z M8.5 10a1.5 1.5 0 100-3 1.5 1.5 0 000 3z M4 16l4-4 3 3 4-5 5 6" },
            { key: "art_hero", label: "Choose banner art", icon: "M3 7h18v10H3z M7 11.5a1.5 1.5 0 100-3 1.5 1.5 0 000 3z M3 15l5-4 3.5 3.5L15 11l6 6" },
            { key: "fav", label: fav ? "Remove from favorites" : "Add to favorites", icon: "M12 20s-7-4.4-7-10a4 4 0 017-2.6A4 4 0 0119 10c0 5.6-7 10-7 10z" }
        );
        if (gl.g.platform === "steam")
            l.push({ key: "open_steam", label: "Open in Steam", icon: "M14 3h7v7 M10 14L21 3 M21 14v5a2 2 0 01-2 2H5a2 2 0 01-2-2V5a2 2 0 012-2h5" });
        if (gl.g.emulator && Games.emulatorOf(gl.g))
            l.push({ key: "emu_settings", label: "Open " + (gl.g.emuName || "emulator") + " settings", icon: "M12 15a3 3 0 100-6 3 3 0 000 6zM19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1A1.7 1.7 0 004.6 9a1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z" });
        l.push({ key: "details", label: "Details", icon: "M12 4a8 8 0 100 16 8 8 0 000-16zM12 11v5M12 8h.01" });
        if (gl.g.platform === "steam" && !inst)
            l.push({ key: "uninstall", label: gl.optConfirmUninstall ? "Confirm uninstall " + gl.g.title + "?" : "Uninstall", danger: gl.optConfirmUninstall, icon: "M4 7h16M10 11v6M14 11v6M6 7l1 12a2 2 0 002 2h6a2 2 0 002-2l1-12M9 7V4a1 1 0 011-1h4a1 1 0 011 1v3" });
        return l;
    }
    onOptionItemsChanged: if (optIdx >= optionItems.length) optIdx = Math.max(0, optionItems.length - 1)
    function openDetails() {
        if (!gl.g) return;
        confirmUninstall = false;
        detailsBtnIdx = (gl.g.platform === "steam" && gl.g.installed !== false) ? 1 : 0;
        details = true;
    }
    function openOptions() {
        if (!gl.g) return;
        optIdx = 0;
        optConfirmUninstall = false;
        optionsOpen = true;
    }
    function triggerOption(item) {
        if (!item || !gl.g) return;
        if (item.key !== "uninstall") optConfirmUninstall = false;
        if (item.key === "play") {
            optionsOpen = false;
            Games.downloading(gl.g) ? Games.askCancelInstall(gl.g) : Games.launch(gl.g);
        } else if (item.key === "play_direct") {
            optionsOpen = false;
            Games.launch(gl.g, true);
        } else if (item.key === "ov_gamescope") {
            Games.cycleGameOverride(gl.g.id, "gamescope");
        } else if (item.key === "ov_hdr") {
            Games.cycleGameOverride(gl.g.id, "hdr");
        } else if (item.key === "art_cover") {
            optionsOpen = false;
            Games.chooseArt(gl.g, "cover");
        } else if (item.key === "art_hero") {
            optionsOpen = false;
            Games.chooseArt(gl.g, "hero");
        } else if (item.key === "fav") {
            Games.toggleFav(gl.g.id);
        } else if (item.key === "open_steam") {
            optionsOpen = false;
            Games.openInSteam(gl.g);
        } else if (item.key === "emu_settings") {
            const e = Games.emulatorOf(gl.g);
            optionsOpen = false;
            if (e) Games.openEmulator(e);
        } else if (item.key === "details") {
            optionsOpen = false;
            openDetails();
        } else if (item.key === "uninstall") {
            if (optConfirmUninstall) {
                Games.uninstall(gl.g);
                optionsOpen = false;
                optConfirmUninstall = false;
            } else {
                optConfirmUninstall = true;
            }
        }
    }
    function triggerHeroAction(key) {
        if (!gl.g) return;
        if (key === "play") { Games.downloading(gl.g) ? Games.askCancelInstall(gl.g) : Games.launch(gl.g); }
        else if (key === "fav") Games.toggleFav(gl.g.id);
        else if (key === "art") Games.chooseArt(gl.g, "cover");
        else if (key === "details") openDetails();
        else if (key === "options") openOptions();
        else if (key === "pauseAi") Games.setPauseAi(!Games.pauseAi);
        else if (key === "fps") Games.toggleFps();
        else if (key === "contrast") Games.setFpsContrast(!Games.fpsContrast);
        else if (key === "gamescope") Games.setGamescopeEnabled(!Games.gamescopeEnabled);
    }
    function triggerTopAction(key) {
        if (key === "sidebar") Games.setSidebarHidden(!Games.sidebarHidden);
        else if (key === "settings") { gl.close(); IslandState.openSettings("games"); }
        else if (key === "close") gl.close();
    }
    function triggerSideItem(item) {
        if (!item) return;
        if (item.kind === "cat") { cat = item.key; sel = 0; zone = shown.length ? "shelf" : "hero"; }
        else if (item.kind === "showApps") Games.setShowApps(!Games.showApps);
        else if (item.kind === "addGame") { gl.close(); IslandState.openSettings("games"); }
        else if (item.kind === "emuSettings") {
            const e = gl.g && gl.g.emulator ? Games.emulatorOf(gl.g) : null;
            if (e) Games.openEmulator(e);
            else { gl.close(); IslandState.openSettings("games"); }
        } else if (item.kind === "hideSidebar") Games.setSidebarHidden(true);
    }
    // R3 (or button): jump to the next first letter; the letter shows big for a moment
    property string jumpLetter: ""
    Timer { id: letterHide; interval: 900; onTriggered: gl.jumpLetter = "" }
    function jump() {
        if (!shown.length) return;
        const first = x => (x.title.match(/[A-Za-z0-9]/) || ["#"])[0].toUpperCase();
        const cur = g ? first(g) : "";
        let i = shown.findIndex((x, k) => k > sel && first(x) !== cur);
        if (i < 0) i = 0;
        sel = i; jumpLetter = first(shown[i]); letterHide.restart();
    }
    function enterSide() {
        if (Games.sidebarHidden) return false;
        const i = cats.indexOf(cat);
        sideIdx = i >= 0 ? i : 0;
        zone = "side";
        return true;
    }
    function move(word) {
        const cols = gl.shelfCols;
        if (zone === "side") {
            if (Games.sidebarHidden) { zone = shown.length ? "shelf" : "top"; return; }
            if (word === "up" || word === "down") {
                sideIdx = Math.max(0, Math.min(sideItems.length - 1, sideIdx + (word === "down" ? 1 : -1)));
                const it = sideItems[sideIdx];
                if (it && it.kind === "cat") { cat = it.key; sel = 0; }
            } else if (word === "right") {
                zone = shown.length ? "shelf" : gl.g ? "hero" : "top";
            }
            return;
        }
        if (zone === "top") {
            if (word === "left") {
                if (topIdx > 0) topIdx--;
                else enterSide();
            } else if (word === "right") {
                topIdx = Math.min(topActions.length - 1, topIdx + 1);
            } else if (word === "down") {
                if (gl.g) { heroIdx = 0; zone = "hero"; }
                else if (shown.length) zone = "shelf";
            }
            return;
        }
        if (zone === "hero") {
            if (word === "left") {
                if (heroIdx > 0) heroIdx--;
                else enterSide();
            } else if (word === "right") {
                heroIdx = Math.min(heroActions.length - 1, heroIdx + 1);
            } else if (word === "up") {
                topIdx = 0; zone = "top";
            } else if (word === "down") {
                if (shown.length) zone = "shelf";
            }
            return;
        }
        if (word === "right") sel = shown.length ? Math.min(shown.length - 1, sel + 1) : 0;
        else if (word === "left") {
            if (sel % cols === 0) enterSide();
            else sel = Math.max(0, sel - 1);
        } else if (word === "down") {
            sel = shown.length ? Math.min(shown.length - 1, sel + cols) : 0;
        } else if (word === "up") {
            if (sel >= cols) {
                sel = sel - cols;
            } else {
                shelf.positionViewAtBeginning();
                if (gl.g) { heroIdx = 0; zone = "hero"; }
                else { topIdx = 0; zone = "top"; }
            }
        }
    }
    function ensureArtVisible() {
        const n = Games.artChoices.length;
        if (!n || artFlick.width <= 0) return;
        const cols = Games.artKind === "hero" ? 3 : 6;
        const row = Math.floor(artIdx / cols);
        const wide = Games.artKind === "hero";
        const w = Math.floor(wide ? (artFlow.width - gl.u(24)) / 3 : (artFlow.width - gl.u(60)) / 6) - 1;
        const h = wide ? w * 0.32 : w * 1.5;
        const step = h + gl.u(12);
        const top = row * step;
        const bot = top + h;
        const maxY = Math.max(0, artFlick.contentHeight - artFlick.height);
        if (top < artFlick.contentY) artFlick.contentY = Math.max(0, top);
        else if (bot > artFlick.contentY + artFlick.height) artFlick.contentY = Math.min(maxY, bot - artFlick.height + gl.u(8));
        if (artIdx >= n - cols * 2) Games.moreArt();
    }
    function handleModalPad(word) {
        if (word === "back") { back(); return; }
        if (optionsOpen) {
            const n = optionItems.length;
            if (!n) return;
            if (word === "options") { optionsOpen = false; optConfirmUninstall = false; return; }
            if (word === "up" || word === "down") {
                optConfirmUninstall = false;
                optIdx = (optIdx + (word === "down" ? 1 : n - 1)) % n;
            } else if (word === "ok") {
                triggerOption(optionItems[optIdx]);
            }
            return;
        }
        if (Games.artGame !== null) {
            if (word === "prev" || word === "next") {
                Games.chooseArt(Games.artGame, Games.artKind === "cover" ? "hero" : "cover", Games.artSearch);
                return;
            }
            if (word === "fav") { Games.resetArt(); return; }
            if (artFocus === "footer") {
                if (word === "up" && Games.artChoices.length > 0) { artFocus = "grid"; ensureArtVisible(); }
                else if (word === "left" || word === "right") artFooterIdx = artFooterIdx === 0 ? 1 : 0;
                else if (word === "ok") { if (artFooterIdx === 0) Games.resetArt(); else Games.artGame = null; }
                return;
            }
            const n = Games.artChoices.length;
            const cols = Games.artKind === "hero" ? 3 : 6;
            if (!n) {
                if (word === "down" || word === "left" || word === "right") artFocus = "footer";
                return;
            }
            if (word === "left") { artIdx = Math.max(0, artIdx - 1); ensureArtVisible(); }
            else if (word === "right") { artIdx = Math.min(n - 1, artIdx + 1); ensureArtVisible(); }
            else if (word === "up") { if (artIdx >= cols) { artIdx -= cols; ensureArtVisible(); } }
            else if (word === "down") {
                if (artIdx + cols < n) { artIdx += cols; ensureArtVisible(); }
                else if (Math.floor(artIdx / cols) < Math.floor((n - 1) / cols)) { artIdx = n - 1; ensureArtVisible(); }
                else { artFocus = "footer"; artFooterIdx = 1; }
            } else if (word === "ok" && Games.artChoices[artIdx]) {
                Games.pickArt(Games.artChoices[artIdx].url);
            }
            return;
        }
        if (Games.installAsk !== null) {
            if (word === "left" || word === "right") installBtnIdx = installBtnIdx === 0 ? 1 : 0;
            else if (word === "ok") {
                if (installBtnIdx === 0) Games.dismissInstallAsk();
                else {
                    const lic = Games.installAsk.licences.length > 0;
                    if (Games.installAsk.bytes >= 0 || lic) Games.confirmInstall(lic);
                }
            }
            return;
        }
        if (Games.cancelAsk !== null) {
            if (word === "left" || word === "right") cancelBtnIdx = cancelBtnIdx === 0 ? 1 : 0;
            else if (word === "ok") {
                if (cancelBtnIdx === 0) Games.dismissCancelAsk();
                else Games.confirmCancelInstall();
            }
            return;
        }
        if (details) {
            const hasUn = !!gl.g && gl.g.platform === "steam" && gl.g.installed !== false;
            if (hasUn && (word === "left" || word === "right")) detailsBtnIdx = detailsBtnIdx === 0 ? 1 : 0;
            else if (word === "ok") {
                if (hasUn && detailsBtnIdx === 0) {
                    if (confirmUninstall) { Games.uninstall(gl.g); details = false; confirmUninstall = false; }
                    else confirmUninstall = true;
                } else { details = false; confirmUninstall = false; }
            }
        }
    }
    Connections {
        target: Games
        function onArtGameChanged() { gl.artIdx = 0; gl.artFocus = "grid"; if (!Games.artGame) keys.forceActiveFocus(); }
        function onArtKindChanged() { gl.artIdx = 0; gl.artFocus = "grid"; }
        function onInstallAskChanged() { if (Games.installAsk) gl.installBtnIdx = 1; }
        function onCancelAskChanged() { if (Games.cancelAsk) gl.cancelBtnIdx = 0; }
        function onSidebarHiddenChanged() { if (Games.sidebarHidden && gl.zone === "side") gl.zone = gl.shown.length ? "shelf" : "hero"; }
        function onPadPressed(word) {
            if (!Games.open) return;
            if (gl.modalOpen) { gl.handleModalPad(word); return; }
            if (["up", "down", "left", "right"].indexOf(word) >= 0) gl.move(word);
            else if (word === "ok") {
                if (gl.zone === "side") gl.triggerSideItem(gl.sideFocusedItem);
                else if (gl.zone === "hero") gl.triggerHeroAction(gl.heroFocused);
                else if (gl.zone === "top") gl.triggerTopAction(gl.topFocused);
                else if (gl.g && !Games.downloading(gl.g)) Games.launch(gl.g);
            }
            else if (word === "play" && gl.g) Games.launch(gl.g);
            else if (word === "back") { if (gl.zone !== "shelf") gl.zone = "shelf"; else gl.back(); }
            else if (word === "options") gl.openOptions();
            else if (word === "fav" && gl.g) Games.toggleFav(gl.g.id);
            else if (word === "sidebar") Games.setSidebarHidden(!Games.sidebarHidden);
            else if (word === "jump") gl.jump();
            else if (word === "prev" || word === "next") {
                const i = gl.cats.indexOf(gl.cat), n = gl.cats.length;
                gl.cat = gl.cats[(i + (word === "next" ? 1 : n - 1)) % n]; gl.sel = 0;
                const si = gl.cats.indexOf(gl.cat);
                if (si >= 0) gl.sideIdx = si;
            }
        }
    }

    // ---- keys ----
    Item {
        id: keys
        enabled: Games.open
        anchors.fill: parent
        focus: true
        Component.onCompleted: forceActiveFocus()
        Keys.onPressed: e => {
            if (nameIn.activeFocus) return;
            if (e.key === Qt.Key_Escape) gl.back();
            else if (gl.modalOpen) {
                if (e.key === Qt.Key_Up) gl.handleModalPad("up");
                else if (e.key === Qt.Key_Down) gl.handleModalPad("down");
                else if (e.key === Qt.Key_Left) gl.handleModalPad("left");
                else if (e.key === Qt.Key_Right) gl.handleModalPad("right");
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) gl.handleModalPad("ok");
                else return;
            }
            else if (e.key === Qt.Key_Tab) Games.setSidebarHidden(!Games.sidebarHidden);
            else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
                if (gl.zone === "side") gl.triggerSideItem(gl.sideFocusedItem);
                else if (gl.zone === "hero") gl.triggerHeroAction(gl.heroFocused);
                else if (gl.zone === "top") gl.triggerTopAction(gl.topFocused);
                else if (gl.g) Games.launch(gl.g);
            }
            else if (e.key === Qt.Key_Right) gl.move("right");
            else if (e.key === Qt.Key_Left) gl.move("left");
            else if (e.key === Qt.Key_Down) gl.move("down");
            else if (e.key === Qt.Key_Up) gl.move("up");
            else if (e.key === Qt.Key_Backspace) gl.query = gl.query.slice(0, -1);
            else if (e.text && (e.text.trim() || (e.text === " " && gl.query.length > 0)) && !(e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) gl.query += e.text;
            else return;
            e.accepted = true;
        }
    }

    // Composite the art and controls together during the fade so overlapping
    // layers do not darken independently. Zoom from outside the screen edges.
    Rectangle {
        anchors.fill: parent
        color: "#050507"
        enabled: Games.open
        opacity: gl.progress
        scale: Theme.reduceMotion ? 1 : 1 + 0.025 * (1 - gl.progress)
        layer.enabled: gl.progress > 0 && gl.progress < 1
        layer.smooth: true

        // no art (emulator games): the design's glow in the game's own colors
        Rectangle {
            id: heroGlow
            anchors.fill: parent
            visible: heroArt.status !== Image.Ready
            readonly property color c: gl.g ? gl.glow(gl.g.title) : Theme.accent
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0; color: Qt.rgba(heroGlow.c.r * 0.55, heroGlow.c.g * 0.55, heroGlow.c.b * 0.55, 1) }
                GradientStop { position: 0.6; color: Qt.rgba(heroGlow.c.r * 0.15, heroGlow.c.g * 0.15, heroGlow.c.b * 0.15, 1) }
                GradientStop { position: 1; color: "#050507" }
            }
        }
        Image {
            id: heroArt
            anchors.fill: parent
            source: gl.g && gl.g.hero ? "file://" + gl.g.hero : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Theme.reduceMotion ? 0 : Theme.durWallpaper } }
        }
        // the design's two fades: from the left (under the sidebar and text) and from the bottom (under the shelf)
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Qt.rgba(5 / 255, 5 / 255, 7 / 255, 0.85) }
                GradientStop { position: 0.45; color: Qt.rgba(5 / 255, 5 / 255, 7 / 255, 0.35) }
                GradientStop { position: 1; color: Qt.rgba(5 / 255, 5 / 255, 7 / 255, 0.15) }
            }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.3; color: Qt.rgba(5 / 255, 5 / 255, 7 / 255, 0) }
                GradientStop { position: 0.55; color: Qt.rgba(5 / 255, 5 / 255, 7 / 255, 0.65) }
                GradientStop { position: 1; color: Qt.rgba(5 / 255, 5 / 255, 7 / 255, 0.95) }
            }
        }

        // ============ SIDEBAR ============
        Rectangle {
            id: side
            visible: !Games.sidebarHidden
            x: gl.u(16); y: gl.u(16)
            width: gl.u(248); height: parent.height - gl.u(32)
            radius: gl.u(24)
            color: Theme.surface === "glass" ? "transparent" : Theme.panelFill
            border.width: Theme.surface === "glass" ? 0 : 1
            border.color: Theme.white(0.07)
            Loader {
                anchors.fill: parent
                active: Theme.surface === "glass"
                sourceComponent: LiquidGlass { radius: side.radius; density: 0.72 }
            }
            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: gl.u(18); anchors.bottomMargin: gl.u(18)
                anchors.leftMargin: gl.u(12); anchors.rightMargin: gl.u(12)
                spacing: gl.u(4)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: gl.u(8); Layout.rightMargin: gl.u(2); Layout.bottomMargin: gl.u(14)
                    spacing: gl.u(10)
                    Icon { path: "M6 10h4M8 8v4M15 11h.01M18 9h.01M7 6h10a4 4 0 014 4v4a4 4 0 01-4 4H7a4 4 0 01-4-4v-4a4 4 0 014-4z"; size: gl.u(18); color: Theme.text }
                    Text { Layout.fillWidth: true; text: "Games"; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(16); font.weight: Font.Bold }
                    HoverButton {
                        width: gl.u(30); height: gl.u(30); radius: gl.u(10)
                        border.width: gl.topFocused === "sidebar" ? gl.u(2) : 0
                        border.color: Theme.accent
                        onClicked: Games.setSidebarHidden(true)
                        Icon { anchors.centerIn: parent; path: "M4 5h16v14H4z M9 5v14 M15 10l-2 2 2 2"; size: gl.u(15); color: Theme.soft }
                    }
                }
                Rectangle {
                    Layout.fillWidth: true; Layout.leftMargin: gl.u(2); Layout.rightMargin: gl.u(2); Layout.bottomMargin: gl.u(10)
                    implicitHeight: gl.u(36); radius: gl.u(11)
                    color: Qt.rgba(0, 0, 0, 0.3); border.width: 1; border.color: gl.query ? Theme.accentLine : Theme.white(0.08)
                    Row {
                        anchors.left: parent.left; anchors.leftMargin: gl.u(12); anchors.verticalCenter: parent.verticalCenter
                        spacing: gl.u(8)
                        Icon { anchors.verticalCenter: parent.verticalCenter; path: "M11 4 A7 7 0 1 0 11.01 4 M16 16 L20 20"; size: gl.u(14); color: Theme.muted }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: gl.query || "Search games"; color: gl.query ? Theme.text : Theme.dim; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                    }
                }
                Repeater {
                    model: [
                        { title: "Library", items: [
                            { key: "all", label: "All games", icon: "M5 5h6v6H5zM13 5h6v6h-6zM5 13h6v6H5zM13 13h6v6h-6z", count: gl.all.length },
                            { key: "installed", label: "Installed", icon: "M12 4v11M7 10l5 5 5-5M5 20h14", count: gl.all.filter(x => x.installed !== false).length },
                            { key: "recent", label: "Recently played", icon: "M12 4a8 8 0 100 16 8 8 0 000-16zM12 8v4l3 2", count: "" },
                            { key: "fav", label: "Favorites", icon: "M12 20s-7-4.4-7-10a4 4 0 017-2.6A4 4 0 0119 10c0 5.6-7 10-7 10z", count: gl.all.filter(x => Games.isFav(x.id)).length }] },
                        { title: "Platforms", items: Object.keys(Games.platformInfo).filter(k => gl.all.some(x => x.platform === k)).map(k => (
                            { key: k, label: gl.plat(k).name, icon: gl.plat(k).icon, count: gl.all.filter(x => x.platform === k).length })) }
                    ]
                    delegate: ColumnLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: gl.u(4)
                        Text { Layout.leftMargin: gl.u(12); Layout.topMargin: gl.u(12); Layout.bottomMargin: gl.u(4); text: parent.modelData.title; color: "#7C7C82"; font.family: Theme.sans; font.pixelSize: gl.u(11) }
                        Repeater {
                            model: parent.modelData.items
                            delegate: HoverButton {
                                required property var modelData
                                readonly property bool on: gl.cat === modelData.key
                                readonly property bool focused: !!gl.sideFocusedItem && gl.sideFocusedItem.kind === "cat" && gl.sideFocusedItem.key === modelData.key
                                Layout.fillWidth: true
                                implicitHeight: gl.u(38); radius: gl.u(11)
                                hoverFill: !on
                                color: on ? Theme.white(0.12) : hovered ? Theme.white(0.06) : "transparent"
                                border.width: focused ? gl.u(2) : 0
                                border.color: Theme.accent
                                onClicked: { gl.cat = modelData.key; gl.sel = 0; gl.zone = "side"; }
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: gl.u(12); anchors.rightMargin: gl.u(12)
                                    spacing: gl.u(10)
                                    Icon { path: parent.parent.modelData.icon; size: gl.u(16); color: parent.parent.on ? Theme.text : Theme.soft }
                                    Text { Layout.fillWidth: true; text: parent.parent.modelData.label; color: parent.parent.on ? Theme.text : Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(13); font.weight: parent.parent.on ? Font.Medium : Font.Normal }
                                    Text { text: parent.parent.modelData.count; color: Theme.text; opacity: 0.7; font.family: Theme.mono; font.pixelSize: gl.u(11) }
                                }
                            }
                        }
                    }
                }
                Item { Layout.fillHeight: true }
                // Steam apps that aren't games (Blender, Lossless Scaling…), hidden by default
                HoverButton {
                    visible: Games.appCount > 0
                    Layout.fillWidth: true
                    implicitHeight: gl.u(38); radius: gl.u(11)
                    border.width: !!gl.sideFocusedItem && gl.sideFocusedItem.kind === "showApps" ? gl.u(2) : 0
                    border.color: Theme.accent
                    onClicked: Games.setShowApps(!Games.showApps)
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: gl.u(12); anchors.rightMargin: gl.u(12)
                        spacing: gl.u(10)
                        Text { Layout.fillWidth: true; text: "Show non-game apps"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                        Text { text: Games.appCount; color: Theme.text; opacity: 0.6; font.family: Theme.mono; font.pixelSize: gl.u(11) }
                        Rectangle {
                            implicitWidth: gl.u(30); implicitHeight: gl.u(18); radius: gl.u(9)
                            color: Games.showApps ? Theme.accent : Theme.white(0.18)
                            Rectangle { y: gl.u(2); x: Games.showApps ? parent.width - width - gl.u(2) : gl.u(2); width: gl.u(14); height: gl.u(14); radius: gl.u(7); color: Games.showApps ? Theme.ink : Theme.text }
                        }
                    }
                }
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.white(0.08) }
                // emulators: both open the set-up
                Repeater {
                    model: [["Add a game or emulator", "M12 5v14M5 12h14"], ["Emulator settings", "M12 15a3 3 0 100-6 3 3 0 000 6zM19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1A1.7 1.7 0 004.6 9a1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z"]]
                    delegate: HoverButton {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        implicitHeight: gl.u(38); radius: gl.u(11)
                        border.width: !!gl.sideFocusedItem && gl.sideFocusedItem.kind === (index === 0 ? "addGame" : "emuSettings") ? gl.u(2) : 0
                        border.color: Theme.accent
                        // Add: the set-up. Emulator settings: the selected game's emulator, opened
                        // normally (its settings live there); the set-up when there's none
                        onClicked: {
                            const e = gl.g && gl.g.emulator ? Games.emulatorOf(gl.g) : null;
                            if (modelData[0] === "Emulator settings" && e) Games.openEmulator(e);
                            else { gl.close(); IslandState.openSettings("games"); }    // Settings → Games: one place to add
                        }
                        Row {
                            anchors.left: parent.left; anchors.leftMargin: gl.u(12); anchors.verticalCenter: parent.verticalCenter
                            spacing: gl.u(10)
                            Icon { anchors.verticalCenter: parent.verticalCenter; path: parent.parent.modelData[1]; size: gl.u(16); color: Theme.soft }
                            Text { anchors.verticalCenter: parent.verticalCenter; text: parent.parent.modelData[0]; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(13) }
                        }
                    }
                }
                HoverButton {
                    Layout.fillWidth: true
                    implicitHeight: gl.u(38); radius: gl.u(11)
                    border.width: !!gl.sideFocusedItem && gl.sideFocusedItem.kind === "hideSidebar" ? gl.u(2) : 0
                    border.color: Theme.accent
                    onClicked: Games.setSidebarHidden(true)
                    Row {
                        anchors.left: parent.left; anchors.leftMargin: gl.u(12); anchors.verticalCenter: parent.verticalCenter
                        spacing: gl.u(10)
                        Icon { anchors.verticalCenter: parent.verticalCenter; path: "M4 5h16v14H4z M9 5v14 M15 10l-2 2 2 2"; size: gl.u(16); color: Theme.soft }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: "Hide sidebar"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(13) }
                    }
                }
            }
        }

        // ============ TOP BAR UTILITIES (show sidebar / Settings / close) ============
        HoverButton {
            visible: Games.sidebarHidden
            x: gl.u(48); y: gl.u(22)
            width: showSideRow.implicitWidth + gl.u(28); height: gl.u(38); radius: gl.u(19)
            hoverFill: false
            color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.85 : 0.6)
            border.width: gl.topFocused === "sidebar" ? gl.u(2.5) : 1
            border.color: gl.topFocused === "sidebar" ? Theme.accent : Theme.white(0.14)
            onClicked: Games.setSidebarHidden(false)
            Row {
                id: showSideRow
                anchors.centerIn: parent
                spacing: gl.u(8)
                Icon { anchors.verticalCenter: parent.verticalCenter; path: "M4 5h16v14H4z M9 5v14 M13 10l2 2-2 2"; size: gl.u(16); color: Theme.text }
                Text { anchors.verticalCenter: parent.verticalCenter; text: gl.titles[gl.cat] || "Sidebar"; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(12.5); font.weight: Font.Medium }
            }
        }
        Row {
            anchors.right: parent.right; anchors.rightMargin: gl.u(24)
            y: gl.u(22)
            spacing: gl.u(10)
            HoverButton {
                width: gl.u(38); height: gl.u(38); radius: gl.u(19)
                hoverFill: false
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.85 : 0.6)
                border.width: gl.topFocused === "settings" ? gl.u(2.5) : 1
                border.color: gl.topFocused === "settings" ? Theme.accent : Theme.white(0.14)
                onClicked: { gl.close(); IslandState.openSettings("games"); }
                Icon { anchors.centerIn: parent; path: "M12 15a3 3 0 100-6 3 3 0 000 6zM19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1A1.7 1.7 0 004.6 9a1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z"; size: gl.u(16); color: Theme.text }
            }
            HoverButton {
                width: gl.u(38); height: gl.u(38); radius: gl.u(19)
                hoverFill: false
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.85 : 0.6)
                border.width: gl.topFocused === "close" ? gl.u(2.5) : 1
                border.color: gl.topFocused === "close" ? Theme.accent : Theme.white(0.14)
                onClicked: gl.close()
                Icon { anchors.centerIn: parent; path: "M6 6 L18 18 M18 6 L6 18"; size: gl.u(16); color: Theme.text }
            }
        }

        // ============ HERO ============
        // scrolling the games moves the selected game's header up with them (and fades
        // it), so the grid gets the room: up to where the shelf meets the top
        readonly property real shelfTop: Math.max(gl.u(470), gl.u(120) + hero.implicitHeight + gl.u(40))
        readonly property real lift: Math.max(0, Math.min(shelf.contentY + shelf.topMargin, shelfTop - gl.u(40)))
        ColumnLayout {
            id: hero
            visible: gl.g !== null && opacity > 0
            opacity: 1 - Math.min(1, parent.lift / gl.u(220))
            x: gl.contentX; y: gl.u(120) - parent.lift
            width: parent.width - x - gl.u(48)
            spacing: gl.u(14)
            Row {
                spacing: gl.u(8)
                Rectangle {
                    width: pRow.implicitWidth + gl.u(22); height: gl.u(26); radius: gl.u(13)
                    color: Theme.white(0.14)
                    Row {
                        id: pRow
                        anchors.centerIn: parent
                        spacing: gl.u(7)
                        Icon { anchors.verticalCenter: parent.verticalCenter; path: gl.g ? gl.plat(gl.g.platform).icon : ""; size: gl.u(14); color: Theme.text }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: gl.g ? gl.plat(gl.g.platform).name + (gl.g.emuName ? " · " + gl.g.emuName : "") : ""; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(12); font.weight: Font.Medium }
                    }
                }
                Rectangle {
                    visible: Games.isRunning(gl.g)
                    width: rRow.implicitWidth + gl.u(22); height: gl.u(26); radius: gl.u(13)
                    color: Theme.accent
                    Row {
                        id: rRow
                        anchors.centerIn: parent
                        spacing: gl.u(7)
                        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: gl.u(6); height: gl.u(6); radius: gl.u(3); color: Theme.ink }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: "Running"; color: Theme.ink; font.family: Theme.sans; font.pixelSize: gl.u(12); font.weight: Font.DemiBold }
                    }
                }
            }
            Text {
                Layout.fillWidth: true
                text: gl.g ? gl.g.title : ""
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                lineHeight: 1.02
                color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(64); font.weight: Font.Bold; font.letterSpacing: -0.03 * gl.u(64)
                style: Text.Raised; styleColor: Qt.rgba(0, 0, 0, 0.25)
            }
            Text { text: gl.meta(gl.g); color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(14) }
            Rectangle {
                visible: Games.downloading(gl.g)
                Layout.preferredWidth: gl.u(420); implicitHeight: gl.u(6); radius: gl.u(3)
                color: Theme.white(0.15)
                Rectangle { width: parent.width * (Games.downloading(gl.g) ? Games.installing[gl.g.appid].percent / 100 : 0); height: parent.height; radius: parent.radius; color: Theme.accent; Behavior on width { NumberAnimation { duration: 400 } } }
            }
            Row {
                Layout.topMargin: gl.u(8)
                spacing: gl.u(10)
                HoverButton {
                    readonly property bool dl: Games.downloading(gl.g)
                    width: playRow.implicitWidth + gl.u(60); height: gl.u(52); radius: gl.u(26)
                    hoverFill: false
                    color: dl ? Theme.white(hovered ? 0.2 : 0.14) : hovered ? Qt.lighter(Theme.accent, 1.08) : Theme.accent
                    border.width: gl.heroFocused === "play" ? gl.u(2.5) : 0
                    border.color: dl ? Theme.accent : "#FFFFFF"
                    onClicked: dl ? Games.askCancelInstall(gl.g) : Games.launch(gl.g)
                    Row {
                        id: playRow
                        anchors.centerIn: parent
                        spacing: gl.u(10)
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            readonly property bool inst: gl.g && gl.g.installed === false
                            path: Games.downloading(gl.g) ? "M6 6 L18 18 M18 6 L6 18" : inst ? "M12 4v11M7 10l5 5 5-5M5 20h14" : "M8 5 V19 L19 12 Z"
                            filled: !inst && !Games.downloading(gl.g); stroke: filled ? -1 : 2.2; size: gl.u(18)
                            color: Games.downloading(gl.g) ? Theme.text : Theme.ink
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Games.downloading(gl.g) ? "Cancel" : gl.g && gl.g.installed === false ? "Install" : Games.isRunning(gl.g) ? "Resume" : "Play"
                            color: Games.downloading(gl.g) ? Theme.text : Theme.ink; font.family: Theme.sans; font.pixelSize: gl.u(16); font.weight: Font.Bold
                        }
                    }
                }
                HoverButton {
                    readonly property bool fav: gl.g ? Games.isFav(gl.g.id) : false
                    width: gl.u(52); height: gl.u(52); radius: gl.u(26)
                    hoverFill: false
                    color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "fav" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "fav" ? Theme.accent : Theme.white(0.14)
                    onClicked: if (gl.g) Games.toggleFav(gl.g.id)
                    Icon { anchors.centerIn: parent; path: "M12 20s-7-4.4-7-10a4 4 0 017-2.6A4 4 0 0119 10c0 5.6-7 10-7 10z"; filled: parent.fav; size: gl.u(20); color: parent.fav ? Theme.accent : Theme.text }
                }
                HoverButton {
                    width: gl.u(52); height: gl.u(52); radius: gl.u(26)
                    hoverFill: false
                    color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "art" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "art" ? Theme.accent : Theme.white(0.14)
                    onClicked: if (gl.g) Games.chooseArt(gl.g, "cover")
                    Icon { anchors.centerIn: parent; path: "M4 5h16v14H4z M8.5 10a1.5 1.5 0 100-3 1.5 1.5 0 000 3z M4 16l4-4 3 3 4-5 5 6"; size: gl.u(19); color: Theme.text }
                }
                HoverButton {
                    width: gl.u(52); height: gl.u(52); radius: gl.u(26)
                    hoverFill: false
                    color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "details" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "details" ? Theme.accent : Theme.white(0.14)
                    onClicked: gl.openDetails()
                    Icon { anchors.centerIn: parent; path: "M12 4a8 8 0 100 16 8 8 0 000-16zM12 11v5M12 8h.01"; size: gl.u(20); color: Theme.text }
                }
                HoverButton {
                    width: gl.u(52); height: gl.u(52); radius: gl.u(26)
                    hoverFill: false
                    color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "options" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "options" ? Theme.accent : Theme.white(0.14)
                    onClicked: gl.openOptions()
                    Icon { anchors.centerIn: parent; path: "M6 12h.01M12 12h.01M18 12h.01"; stroke: 3; size: gl.u(20); color: Theme.text }
                }
                // "Pause local AI while playing": shown only when the optional local AI add-on is enabled
                HoverButton {
                    visible: Addons.aiEnabled
                    anchors.verticalCenter: parent.verticalCenter
                    width: aiRow.implicitWidth + gl.u(28); height: gl.u(40); radius: gl.u(20)
                    hoverFill: false
                    color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "pauseAi" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "pauseAi" ? Theme.accent : Theme.white(0.14)
                    onClicked: Games.setPauseAi(!Games.pauseAi)
                    Row {
                        id: aiRow
                        anchors.centerIn: parent
                        spacing: gl.u(10)
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: gl.u(32); height: gl.u(20); radius: gl.u(10)
                            color: Games.pauseAi ? Theme.accent : Theme.white(0.18)
                            Rectangle {
                                y: gl.u(2); x: Games.pauseAi ? parent.width - width - gl.u(2) : gl.u(2)
                                width: gl.u(16); height: gl.u(16); radius: gl.u(8)
                                color: Games.pauseAi ? Theme.ink : Theme.text
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : Theme.durHover } }
                            }
                        }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: "Pause local AI while playing"; color: "#E5E5EA"; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                    }
                }
                HoverButton {
                    visible: Games.mangoFound
                    anchors.verticalCenter: parent.verticalCenter
                    width: fpsRow.implicitWidth + gl.u(28); height: gl.u(40); radius: gl.u(20)
                    hoverFill: false
                    color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "fps" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "fps" ? Theme.accent : Theme.white(0.14)
                    onClicked: Games.toggleFps()
                    Row {
                        id: fpsRow
                        anchors.centerIn: parent
                        spacing: gl.u(10)
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: gl.u(32); height: gl.u(20); radius: gl.u(10)
                            color: Games.fpsEnabled ? Theme.accent : Theme.white(0.18)
                            Rectangle {
                                y: gl.u(2); x: Games.fpsEnabled ? parent.width - width - gl.u(2) : gl.u(2)
                                width: gl.u(16); height: gl.u(16); radius: gl.u(8)
                                color: Games.fpsEnabled ? Theme.ink : Theme.text
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : Theme.durHover } }
                            }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "FPS" + (Games.fpsEnabled ? " · " + gl.fpsPosShort(Games.fpsPosition) : "")
                            color: "#E5E5EA"; font.family: Theme.sans; font.pixelSize: gl.u(12.5)
                        }
                    }
                }
                HoverButton {
                    visible: Games.mangoFound && Games.fpsEnabled
                    anchors.verticalCenter: parent.verticalCenter
                    width: contrastRow.implicitWidth + gl.u(28); height: gl.u(40); radius: gl.u(20)
                    hoverFill: false
                    color: Games.fpsContrast ? Qt.rgba(57 / 255, 1.0, 20 / 255, hovered ? 0.22 : 0.14) : Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "contrast" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "contrast" ? Theme.accent : Games.fpsContrast ? Qt.rgba(57 / 255, 1.0, 20 / 255, 0.7) : Theme.white(0.14)
                    onClicked: Games.setFpsContrast(!Games.fpsContrast)
                    Row {
                        id: contrastRow
                        anchors.centerIn: parent
                        spacing: gl.u(8)
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: gl.u(8); height: gl.u(8); radius: gl.u(4)
                            color: "#39FF14"; opacity: Games.fpsContrast ? 1.0 : 0.45
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Contrast"
                            color: Games.fpsContrast ? "#39FF14" : "#E5E5EA"
                            font.family: Theme.sans; font.pixelSize: gl.u(12.5)
                            font.weight: Games.fpsContrast ? Font.DemiBold : Font.Normal
                        }
                    }
                }
                HoverButton {
                    visible: Games.gamescopeFound
                    anchors.verticalCenter: parent.verticalCenter
                    width: gsRow.implicitWidth + gl.u(28); height: gl.u(40); radius: gl.u(20)
                    hoverFill: false
                    color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, hovered ? 0.8 : 0.5)
                    border.width: gl.heroFocused === "gamescope" ? gl.u(2.5) : 1
                    border.color: gl.heroFocused === "gamescope" ? Theme.accent : Theme.white(0.14)
                    onClicked: Games.setGamescopeEnabled(!Games.gamescopeEnabled)
                    Row {
                        id: gsRow
                        anchors.centerIn: parent
                        spacing: gl.u(10)
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: gl.u(32); height: gl.u(20); radius: gl.u(10)
                            color: Games.gamescopeEnabled ? Theme.accent : Theme.white(0.18)
                            Rectangle {
                                y: gl.u(2); x: Games.gamescopeEnabled ? parent.width - width - gl.u(2) : gl.u(2)
                                width: gl.u(16); height: gl.u(16); radius: gl.u(8)
                                color: Games.gamescopeEnabled ? Theme.ink : Theme.text
                                Behavior on x { NumberAnimation { duration: Theme.reduceMotion ? 0 : Theme.durHover } }
                            }
                        }
                        Text { anchors.verticalCenter: parent.verticalCenter; text: "Gamescope"; color: "#E5E5EA"; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                    }
                }
            }
        }

        // ============ SHELF ============
        ColumnLayout {
            x: gl.contentX
            y: parent.shelfTop - parent.lift
            width: parent.width - x - gl.u(32)
            height: parent.height - y - gl.u(16)
            spacing: gl.u(12)
            Row {
                spacing: gl.u(10)
                Text { text: gl.titles[gl.cat] || ""; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(16); font.weight: Font.DemiBold }
                Text { anchors.baseline: parent.children[0].baseline; text: gl.shown.length + (gl.shown.length === 1 ? " game" : " games") + (gl.query ? " · \"" + gl.query + "\"" : ""); color: Theme.muted; font.family: Theme.mono; font.pixelSize: gl.u(12) }
            }
            Text { visible: Games.steamNote !== ""; text: Games.steamNote; color: Theme.muted; font.family: Theme.sans; font.pixelSize: gl.u(12) }
            Text {
                visible: !Games.loading && gl.shown.length === 0
                text: gl.query ? "No games match \"" + gl.query + "\"" : gl.cat === "fav" ? "No favourites yet: press X on a game to add it here" : "No games found. Installed Steam games show up here."
                color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(13)
            }
            GridView {
                id: shelf
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                topMargin: gl.u(8); leftMargin: gl.u(4)
                cellWidth: (width - gl.u(20)) / gl.shelfCols
                cellHeight: (cellWidth - gl.u(16)) * 4 / 3 + gl.u(44)
                model: gl.shown
                currentIndex: gl.sel
                boundsBehavior: Flickable.StopAtBounds
                WheelScroll {}
                delegate: Item {
                    id: cover
                    required property var modelData
                    required property int index
                    readonly property bool selected: index === gl.sel
                    width: shelf.cellWidth; height: shelf.cellHeight
                    HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: { gl.zone = "shelf"; if (gl.sel === cover.index) Games.launch(cover.modelData); else gl.sel = cover.index; } }
                    // right-click: choose its art (SteamGridDB)
                    TapHandler { acceptedButtons: Qt.RightButton; onTapped: { gl.sel = cover.index; gl.zone = "shelf"; Games.chooseArt(cover.modelData, "cover"); } }
                    Column {
                        x: 0; width: parent.width - gl.u(16)
                        y: hov.hovered || cover.selected ? -gl.u(4) : 0
                        Behavior on y { NumberAnimation { duration: Theme.reduceMotion ? 0 : Theme.durHover; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.standard } }
                        spacing: gl.u(8)
                        Rectangle {
                            width: parent.width; height: width * 4 / 3; radius: gl.u(14)
                            color: "#18181B"
                            border.width: cover.selected ? gl.u(2.5) : 1
                            border.color: cover.selected ? (gl.zone === "shelf" ? Theme.accent : Theme.white(0.5)) : Theme.white(0.1)
                            ClippingRectangle {
                                anchors.fill: parent; anchors.margins: parent.border.width
                                radius: parent.radius - parent.border.width
                                color: "transparent"
                                Image {
                                    id: coverArt
                                    anchors.fill: parent
                                    // not installed: grey and dim (the design's owned-not-installed look)
                                    opacity: cover.modelData.installed === false && !Games.downloading(cover.modelData) ? 0.55 : 1
                                    layer.enabled: cover.modelData.installed === false
                                    layer.effect: MultiEffect { saturation: -1 }
                                    source: !cover.modelData.cover ? "" : cover.modelData.cover.startsWith("/") ? "file://" + cover.modelData.cover : cover.modelData.cover
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    sourceSize.width: 400
                                }
                                // no art: the title on a card in the game's colors
                                Rectangle {
                                    id: noArt
                                    anchors.fill: parent
                                    visible: coverArt.status !== Image.Ready
                                    readonly property color c: gl.glow(cover.modelData.title)
                                    gradient: Gradient {
                                        GradientStop { position: 0; color: Qt.rgba(noArt.c.r * 0.7, noArt.c.g * 0.7, noArt.c.b * 0.7, 1) }
                                        GradientStop { position: 1; color: "#08080A" }
                                    }
                                }
                                Text {
                                    visible: coverArt.status !== Image.Ready
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: gl.u(10)
                                    wrapMode: Text.WordWrap
                                    text: cover.modelData.title
                                    color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(15); font.weight: Font.Bold
                                }
                                Rectangle {
                                    x: gl.u(8); y: gl.u(8)
                                    width: shortT.implicitWidth + gl.u(14); height: gl.u(20); radius: gl.u(10)
                                    color: Qt.rgba(0, 0, 0, 0.5)
                                    Text { id: shortT; anchors.centerIn: parent; text: gl.plat(cover.modelData.platform).short; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(10); font.weight: Font.DemiBold }
                                }
                                Rectangle {
                                    visible: ptT.text !== "" && !Games.downloading(cover.modelData)
                                    anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: gl.u(8)
                                    width: ptT.implicitWidth + gl.u(14); height: gl.u(20); radius: gl.u(10)
                                    color: Qt.rgba(0, 0, 0, 0.55)
                                    Text { id: ptT; anchors.centerIn: parent; text: gl.shortPlaytime(cover.modelData.playtime); color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(10); font.weight: Font.DemiBold }
                                }
                                // downloading: progress along the bottom
                                Rectangle {
                                    visible: Games.downloading(cover.modelData)
                                    anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                    anchors.margins: gl.u(8)
                                    height: gl.u(5); radius: gl.u(3)
                                    color: Qt.rgba(0, 0, 0, 0.5)
                                    Rectangle { width: parent.width * (Games.downloading(cover.modelData) ? Games.installing[cover.modelData.appid].percent / 100 : 0); height: parent.height; radius: parent.radius; color: Theme.accent }
                                }
                                Rectangle {
                                    visible: cover.modelData.installed === false && !Games.downloading(cover.modelData)
                                    anchors.right: parent.right; anchors.rightMargin: gl.u(8); y: gl.u(8)
                                    width: instT.implicitWidth + gl.u(14); height: gl.u(20); radius: gl.u(10)
                                    color: Qt.rgba(0, 0, 0, 0.55)
                                    Text { id: instT; anchors.centerIn: parent; text: "Install"; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(10); font.weight: Font.DemiBold }
                                }
                                Rectangle {
                                    visible: Games.isRunning(cover.modelData)
                                    anchors.right: parent.right; anchors.rightMargin: gl.u(8); y: gl.u(8)
                                    width: resT.implicitWidth + gl.u(14); height: gl.u(20); radius: gl.u(10)
                                    color: Theme.accent
                                    Text { id: resT; anchors.centerIn: parent; text: "Resume"; color: Theme.ink; font.family: Theme.sans; font.pixelSize: gl.u(10); font.weight: Font.Bold }
                                }
                            }
                        }
                        Text { width: parent.width; elide: Text.ElideRight; leftPadding: gl.u(2); text: cover.modelData.title; color: Theme.muted; font.family: Theme.sans; font.pixelSize: gl.u(11.5) }
                    }
                }
            }
        }

        // ============ LAUNCHING ============
        SpringPopup {
            id: launchingOverlay
            backdrop: true
            anchors.fill: parent
            payload: Games.launching
            color: Qt.rgba(0, 0, 0, 0.55)
            MouseArea { anchors.fill: parent }
            Rectangle {
                id: launchCard
                anchors.centerIn: parent
                scale: launchingOverlay.contentScale
                transform: Translate { y: launchingOverlay.slide }
                // as wide as the title needs (up to a limit; longer ones wrap to two lines)
                TextMetrics { id: launchTitleM; text: launchingOverlay.displayData ? launchingOverlay.displayData.title : ""; font.family: Theme.sans; font.pixelSize: gl.u(17); font.weight: Font.Bold }
                width: Math.min(gl.u(720), Math.max(gl.u(420), launchTitleM.advanceWidth + gl.u(52 + 56 + 14 + 8)))
                height: lc.implicitHeight + gl.u(52); radius: gl.u(26)
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, 0.9)
                border.width: 1; border.color: Theme.white(0.14)
                ColumnLayout {
                    id: lc
                    x: gl.u(26); y: gl.u(26)
                    width: parent.width - gl.u(52)
                    spacing: gl.u(16)
                    Row {
                        spacing: gl.u(14)
                        ClippingRectangle {
                            width: gl.u(56); height: gl.u(74); radius: gl.u(10)
                            color: "#18181B"
                            Image { anchors.fill: parent; source: launchingOverlay.displayData && launchingOverlay.displayData.cover ? "file://" + launchingOverlay.displayData.cover : ""; fillMode: Image.PreserveAspectCrop; asynchronous: true; sourceSize.width: 120 }
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: gl.u(3)
                            Text { width: launchCard.width - gl.u(52 + 56 + 14); wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight; text: launchingOverlay.displayData ? launchingOverlay.displayData.title : ""; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(17); font.weight: Font.Bold }
                            Text { text: launchingOverlay.displayData ? gl.plat(launchingOverlay.displayData.platform).name + (launchingOverlay.displayData.emuName ? " · " + launchingOverlay.displayData.emuName : "") : ""; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12) }
                        }
                    }
                    Repeater {
                        model: !launchingOverlay.displayData ? [] : launchingOverlay.displayData.platform === "steam"
                            ? ["Starting Steam in the background", "Checking for updates", "Launching " + launchingOverlay.displayData.title]
                            : launchingOverlay.displayData.platform === "lutris" ? ["Starting Lutris", "Getting the game ready", "Launching " + launchingOverlay.displayData.title]
                            : launchingOverlay.displayData.platform === "pc" ? (Games.launchWithGamescope ? ["Starting Gamescope", "Launching " + launchingOverlay.displayData.title, "Ready"] : ["Starting " + launchingOverlay.displayData.title, "Waiting for its window", "Ready"])
                            : (Games.launchWithGamescope ? ["Starting Gamescope & " + (launchingOverlay.displayData.emuName || "emulator"), "Loading " + launchingOverlay.displayData.title, "Ready"] : ["Starting " + (launchingOverlay.displayData.emuName || "the emulator"), "Loading your save and controller profile", "Launching " + launchingOverlay.displayData.title])
                        delegate: Row {
                            required property var modelData
                            required property int index
                            readonly property bool done: index < Games.step
                            readonly property bool active: index === Games.step
                            spacing: gl.u(10)
                            Item {
                                width: gl.u(16); height: gl.u(16)
                                anchors.verticalCenter: parent.verticalCenter
                                Icon { visible: parent.parent.done; anchors.centerIn: parent; path: "M5 12 L10 17 L19 7"; size: gl.u(14); stroke: 2.4; color: Theme.accent }
                                Rectangle {
                                    visible: parent.parent.active
                                    anchors.centerIn: parent
                                    width: gl.u(14); height: gl.u(14); radius: gl.u(7)
                                    color: "transparent"
                                    border.width: gl.u(2); border.color: Theme.white(0.2)
                                    Rectangle { width: gl.u(5); height: gl.u(5); radius: gl.u(3); color: Theme.accent; x: (parent.width - width) / 2; y: -gl.u(1.5) }
                                    RotationAnimation on rotation { from: 0; to: 360; duration: 900; loops: Animation.Infinite; running: parent.visible }
                                }
                                Rectangle { visible: !parent.parent.done && !parent.parent.active; anchors.centerIn: parent; width: gl.u(8); height: gl.u(8); radius: gl.u(4); color: Theme.white(0.2) }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, launchCard.width - gl.u(52 + 26))
                                elide: Text.ElideRight
                                text: parent.modelData
                                color: parent.done ? Theme.soft : parent.active ? Theme.text : Theme.muted
                                font.family: Theme.sans; font.pixelSize: gl.u(13)
                            }
                        }
                    }
                    Text { visible: Games.launchError !== ""; Layout.fillWidth: true; wrapMode: Text.WordWrap; text: Games.launchError + (Games.pad !== "" ? " Press B to close." : " Esc to close."); color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12) }
                }
            }
        }

        // ============ ART (right-click a game: covers or banners from SteamGridDB) ============
        SpringPopup {
            id: artGameOverlay
            backdrop: true
            anchors.fill: parent
            payload: Games.artGame
            color: Qt.rgba(0, 0, 0, 0.55)
            MouseArea { anchors.fill: parent; onClicked: Games.artGame = null }
            Rectangle {
                anchors.centerIn: parent
                scale: artGameOverlay.contentScale
                transform: Translate { y: artGameOverlay.slide }
                width: gl.u(860); height: artCol.implicitHeight + gl.u(52); radius: gl.u(26)
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, 0.95)
                border.width: 1; border.color: Theme.white(0.14)
                MouseArea { anchors.fill: parent }
                ColumnLayout {
                    id: artCol
                    x: gl.u(26); y: gl.u(26)
                    width: parent.width - gl.u(52)
                    spacing: gl.u(14)
                    RowLayout {
                        Layout.fillWidth: true
                        Text { Layout.fillWidth: true; elide: Text.ElideRight; text: "Art for " + (artGameOverlay.displayData ? artGameOverlay.displayData.title : ""); color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(17); font.weight: Font.Bold }
                        Repeater {
                            model: [{ k: "cover", l: "Cover" }, { k: "hero", l: "Banner" }]
                            delegate: HoverButton {
                                required property var modelData
                                implicitWidth: artTab.implicitWidth + gl.u(26); implicitHeight: gl.u(30); radius: gl.u(10)
                                hoverFill: Games.artKind !== modelData.k
                                color: Games.artKind === modelData.k ? Theme.accent : Theme.white(0.07)
                                onClicked: Games.chooseArt(Games.artGame, modelData.k, Games.artSearch)
                                Text { id: artTab; anchors.centerIn: parent; text: parent.modelData.l; color: Games.artKind === parent.modelData.k ? Theme.ink : Theme.text2; font.family: Theme.sans; font.pixelSize: gl.u(12); font.weight: Font.Medium }
                            }
                        }
                    }
                    // what to look for on SteamGridDB: the game's name, or a better one (Enter);
                    // the game keeps its own name
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: gl.u(10)
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: gl.u(38); radius: gl.u(11)
                            color: Qt.rgba(0, 0, 0, 0.35)
                            border.width: 1; border.color: nameIn.activeFocus ? Theme.accent : Theme.white(0.12)
                            TextInput {
                                id: nameIn
                                anchors.fill: parent; anchors.leftMargin: gl.u(14); anchors.rightMargin: gl.u(14)
                                verticalAlignment: TextInput.AlignVCenter
                                clip: true
                                color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(13.5)
                                text: artGameOverlay.displayData ? (Games.artSearch || artGameOverlay.displayData.title) : ""
                                onAccepted: if (text.trim() && Games.artGame) Games.chooseArt(Games.artGame, Games.artKind, text)
                                Keys.onEscapePressed: Games.artGame = null
                            }
                        }
                        HoverButton {
                            implicitWidth: renT.implicitWidth + gl.u(28); implicitHeight: gl.u(38); radius: gl.u(11)
                            color: Theme.white(0.07)
                            enabled: !!Games.artGame && nameIn.text.trim() !== ""
                            opacity: enabled ? 1 : 0.5
                            onClicked: Games.chooseArt(Games.artGame, Games.artKind, nameIn.text)
                            Text { id: renT; anchors.centerIn: parent; text: "Search"; color: Theme.text2; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                        }
                    }
                    Text {
                        visible: Games.artMatch !== "" && !Games.artBusy
                        Layout.fillWidth: true; elide: Text.ElideRight
                        text: "SteamGridDB found: " + Games.artMatch + " (not it? search for another name above)"
                        color: Theme.muted; font.family: Theme.sans; font.pixelSize: gl.u(12)
                    }
                    Text {
                        visible: Games.artError !== "" || (Games.artBusy && !(Games.artFinding && Games.artChoices.length > 0))
                        Layout.fillWidth: true; wrapMode: Text.WordWrap
                        text: Games.artError || (!Games.artFinding ? "Saving…" : Games.artChoices.length ? "Loading more…" : "Looking on SteamGridDB…")
                        color: Games.artError ? Theme.red : Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12.5)
                    }
                    Text {
                        visible: Games.artNote !== "" && !Games.artBusy && Games.artError === ""
                        text: "✓ " + Games.artNote + (Games.artKind === "cover" && !Games.artApplied.hero ? " · pick a banner too, or Close" : Games.artKind === "hero" && !Games.artApplied.cover ? " · pick a cover too, or Close" : "")
                        color: Theme.accent; font.family: Theme.sans; font.pixelSize: gl.u(12.5)
                    }
                    // all of SteamGridDB's choices, 50 at a time: scrolling down loads more
                    Flickable {
                        id: artFlick
                        visible: Games.artChoices.length > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(artFlow.implicitHeight + gl.u(4), gl.u(600))
                        contentHeight: artFlow.implicitHeight + gl.u(4)
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        WheelScroll {}
                        // infinite scroll: near the bottom, the next 50 load by themselves
                        onContentYChanged: if (contentY + height > contentHeight - gl.u(400)) Games.moreArt()
                    Flow {
                        id: artFlow
                        y: gl.u(2)
                        width: artFlick.width
                        spacing: gl.u(12)
                        Repeater {
                            model: Games.artChoices
                            delegate: ClippingRectangle {
                                id: pick
                                required property var modelData
                                required property int index
                                readonly property bool wide: Games.artKind === "hero"
                                readonly property bool focused: gl.artFocus === "grid" && pick.index === gl.artIdx
                                width: Math.floor(wide ? (artFlow.width - gl.u(24)) / 3 : (artFlow.width - gl.u(60)) / 6) - 1
                                height: wide ? width * 0.32 : width * 1.5
                                radius: gl.u(12)
                                color: "#18181B"
                                readonly property bool applied: Games.artApplied[Games.artKind] === modelData.url
                                border.width: pickHover.hovered || applied || focused ? 3 : 0; border.color: Theme.accent
                                Image { anchors.fill: parent; source: pick.modelData.thumb; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                HoverHandler { id: pickHover; cursorShape: Qt.PointingHandCursor }
                                TapHandler { onTapped: { gl.artIdx = pick.index; gl.artFocus = "grid"; Games.pickArt(pick.modelData.url); } }
                            }
                        }
                    }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            text: "From steamgriddb.com · click one to use it" + (Games.artTotal > 0 ? " · " + Games.artChoices.length + " of " + Games.artTotal : "")
                            color: Theme.muted; font.family: Theme.sans; font.pixelSize: gl.u(11.5)
                        }
                        Text {
                            visible: Games.artFinding && Games.artChoices.length > 0
                            text: "Loading more…"
                            color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(11.5)
                        }
                        HoverButton {
                            implicitWidth: resetT.implicitWidth + gl.u(28); implicitHeight: gl.u(34); radius: gl.u(11)
                            color: Theme.white(0.07)
                            border.width: gl.artFocus === "footer" && gl.artFooterIdx === 0 ? gl.u(2.5) : 0
                            border.color: Theme.accent
                            onClicked: Games.resetArt()
                            Text { id: resetT; anchors.centerIn: parent; text: "Use the game's own"; color: Theme.text2; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                        }
                        HoverButton {
                            implicitWidth: closeT.implicitWidth + gl.u(28); implicitHeight: gl.u(34); radius: gl.u(11)
                            color: Theme.white(0.07)
                            border.width: gl.artFocus === "footer" && gl.artFooterIdx === 1 ? gl.u(2.5) : 0
                            border.color: Theme.accent
                            onClicked: Games.artGame = null
                            Text { id: closeT; anchors.centerIn: parent; text: "Close"; color: Theme.text2; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                        }
                    }
                }
            }
        }

        // ============ INSTALL (asks first: size and free space; licence agreements) ============
        SpringPopup {
            id: installAskOverlay
            backdrop: true
            anchors.fill: parent
            payload: Games.installAsk
            color: Qt.rgba(0, 0, 0, 0.55)
            MouseArea { anchors.fill: parent; onClicked: Games.dismissInstallAsk() }
            Rectangle {
                anchors.centerIn: parent
                scale: installAskOverlay.contentScale
                transform: Translate { y: installAskOverlay.slide }
                width: gl.u(460); height: ic.implicitHeight + gl.u(52); radius: gl.u(26)
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, 0.95)
                border.width: 1; border.color: Theme.white(0.14)
                MouseArea { anchors.fill: parent }
                readonly property var a: installAskOverlay.displayData || ({ game: {}, bytes: -1, free: -1, licences: [] })
                ColumnLayout {
                    id: ic
                    x: gl.u(26); y: gl.u(26)
                    width: parent.width - gl.u(52)
                    spacing: gl.u(14)
                    Row {
                        spacing: gl.u(14)
                        ClippingRectangle {
                            width: gl.u(56); height: gl.u(74); radius: gl.u(10)
                            color: "#18181B"
                            Image { anchors.fill: parent; readonly property string c: installAskOverlay.displayData && installAskOverlay.displayData.game.cover ? installAskOverlay.displayData.game.cover : ""; source: c ? (c.startsWith("/") ? "file://" : "") + c : ""; fillMode: Image.PreserveAspectCrop; asynchronous: true; sourceSize.width: 120 }
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: gl.u(3)
                            Text { width: gl.u(320); elide: Text.ElideRight; text: "Install " + (installAskOverlay.displayData ? installAskOverlay.displayData.game.title : "") + "?"; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(17); font.weight: Font.Bold }
                            Text {
                                text: !installAskOverlay.displayData ? "" : installAskOverlay.displayData.startedSteam ? "Starting Steam…" : installAskOverlay.displayData.bytes < 0 ? "Asking Steam for the size…" : Games.gb(installAskOverlay.displayData.bytes) + (installAskOverlay.displayData.free >= 0 ? " · " + Games.gb(installAskOverlay.displayData.free) + " free" : "")
                                color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12)
                            }
                        }
                    }
                    Text {
                        visible: !!installAskOverlay.displayData && installAskOverlay.displayData.licences.length > 0
                        Layout.fillWidth: true; wrapMode: Text.WordWrap
                        text: "This game asks you to accept " + (installAskOverlay.displayData ? installAskOverlay.displayData.licences.length : 0) + " licence agreement(s) first:\n" + (installAskOverlay.displayData ? installAskOverlay.displayData.licences.map(l => l.url).join("\n") : "")
                        color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12)
                    }
                    Text { visible: Games.installError !== ""; Layout.fillWidth: true; wrapMode: Text.WordWrap; text: Games.installError; color: Theme.red; font.family: Theme.sans; font.pixelSize: gl.u(12) }
                    Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: "It downloads in the background through Steam; no Steam window opens."; color: Theme.muted; font.family: Theme.sans; font.pixelSize: gl.u(11.5) }
                    RowLayout {
                        Layout.fillWidth: true
                        Item { Layout.fillWidth: true }
                        CardBtn { k: gl.k; focused: gl.installBtnIdx === 0; label: "Cancel"; onClicked: Games.dismissInstallAsk() }
                        CardBtn { k: gl.k;
                            readonly property bool lic: !!installAskOverlay.displayData && installAskOverlay.displayData.licences.length > 0
                            focused: gl.installBtnIdx === 1
                            label: lic ? "Accept and install" : "Install"; primary: true
                            enabled: !!Games.installAsk && (Games.installAsk.bytes >= 0 || lic)
                            opacity: enabled ? 1 : 0.5
                            onClicked: Games.confirmInstall(lic)
                        }
                    }
                }
            }
        }

        // ============ CANCEL DOWNLOAD (asks first; safe against completion race) ============
        SpringPopup {
            id: cancelAskOverlay
            backdrop: true
            anchors.fill: parent
            payload: Games.cancelAsk
            color: Qt.rgba(0, 0, 0, 0.55)
            MouseArea { anchors.fill: parent; onClicked: Games.dismissCancelAsk() }
            Rectangle {
                anchors.centerIn: parent
                scale: cancelAskOverlay.contentScale
                transform: Translate { y: cancelAskOverlay.slide }
                width: gl.u(460); height: cc.implicitHeight + gl.u(52); radius: gl.u(26)
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, 0.95)
                border.width: 1; border.color: Theme.white(0.14)
                MouseArea { anchors.fill: parent }
                ColumnLayout {
                    id: cc
                    x: gl.u(26); y: gl.u(26)
                    width: parent.width - gl.u(52)
                    spacing: gl.u(14)
                    Row {
                        spacing: gl.u(14)
                        ClippingRectangle {
                            width: gl.u(56); height: gl.u(74); radius: gl.u(10)
                            color: "#18181B"
                            Image { anchors.fill: parent; readonly property string c: cancelAskOverlay.displayData && cancelAskOverlay.displayData.cover ? cancelAskOverlay.displayData.cover : ""; source: c ? (c.startsWith("/") ? "file://" : "") + c : ""; fillMode: Image.PreserveAspectCrop; asynchronous: true; sourceSize.width: 120 }
                        }
                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: gl.u(3)
                            Text { width: gl.u(320); elide: Text.ElideRight; text: "Cancel " + (cancelAskOverlay.displayData ? cancelAskOverlay.displayData.title : "") + " download?"; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(17); font.weight: Font.Bold }
                            Text {
                                text: cancelAskOverlay.displayData ? gl.meta(cancelAskOverlay.displayData) : ""
                                color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12)
                            }
                        }
                    }
                    Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: "This removes the partial download from Steam. If the install already finished, nothing will be removed."; color: Theme.muted; font.family: Theme.sans; font.pixelSize: gl.u(11.5) }
                    RowLayout {
                        Layout.fillWidth: true
                        Item { Layout.fillWidth: true }
                        CardBtn { k: gl.k; focused: gl.cancelBtnIdx === 0; label: "Keep downloading"; onClicked: Games.dismissCancelAsk() }
                        CardBtn { k: gl.k; focused: gl.cancelBtnIdx === 1; label: "Cancel download"; danger: true; onClicked: Games.confirmCancelInstall() }
                    }
                }
            }
        }

        // ============ DETAILS (hours, last played; Uninstall for Steam games) ============
        SpringPopup {
            id: detailsOverlay
            backdrop: true
            anchors.fill: parent
            presented: gl.details && gl.g !== null
            color: Qt.rgba(0, 0, 0, 0.55)
            MouseArea { anchors.fill: parent; onClicked: { gl.details = false; gl.confirmUninstall = false; } }
            Rectangle {
                anchors.centerIn: parent
                scale: detailsOverlay.contentScale
                transform: Translate { y: detailsOverlay.slide }
                width: gl.u(460); height: dc.implicitHeight + gl.u(52); radius: gl.u(26)
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, 0.95)
                border.width: 1; border.color: Theme.white(0.14)
                MouseArea { anchors.fill: parent }
                ColumnLayout {
                    id: dc
                    x: gl.u(26); y: gl.u(26)
                    width: parent.width - gl.u(52)
                    spacing: gl.u(10)
                    Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: gl.g ? gl.g.title : ""; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(18); font.weight: Font.Bold }
                    Text { text: gl.g ? gl.plat(gl.g.platform).name + (gl.g.emuName ? " · " + gl.g.emuName : "") + (gl.g.installed === false ? " · not installed" : "") : ""; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                    Text { text: gl.g ? gl.ago(gl.g.lastPlayed) + (gl.formatPlaytime(gl.g.playtime) ? " · " + gl.formatPlaytime(gl.g.playtime) + " played" : "") : ""; color: Theme.muted; font.family: Theme.sans; font.pixelSize: gl.u(12.5) }
                    Text { visible: !!gl.g && !!gl.g.path; Layout.fillWidth: true; elide: Text.ElideMiddle; text: gl.g && gl.g.path ? gl.g.path : ""; color: Theme.muted; font.family: Theme.mono; font.pixelSize: gl.u(11) }
                    RowLayout {
                        Layout.topMargin: gl.u(8)
                        Layout.fillWidth: true
                        // Steam only, and it asks once more: the game's files are deleted
                        CardBtn { k: gl.k;
                            readonly property bool canUn: !!gl.g && gl.g.platform === "steam" && gl.g.installed !== false
                            visible: canUn
                            focused: canUn && gl.detailsBtnIdx === 0
                            label: gl.confirmUninstall ? "Uninstall " + (gl.g ? gl.g.title : "") + "?" : "Uninstall"
                            danger: gl.confirmUninstall
                            onClicked: { if (gl.confirmUninstall) { Games.uninstall(gl.g); gl.details = false; gl.confirmUninstall = false; } else gl.confirmUninstall = true; }
                        }
                        Item { Layout.fillWidth: true }
                        CardBtn { k: gl.k;
                            readonly property bool hasUn: !!gl.g && gl.g.platform === "steam" && gl.g.installed !== false
                            focused: gl.detailsBtnIdx === (hasUn ? 1 : 0)
                            label: "Close"
                            onClicked: { gl.details = false; gl.confirmUninstall = false; }
                        }
                    }
                }
            }
        }

        // ============ GAME OPTIONS MENU (Y / ... button) ============
        SpringPopup {
            id: optionsOpenOverlay
            backdrop: true
            anchors.fill: parent
            presented: gl.optionsOpen && gl.g !== null
            color: Qt.rgba(0, 0, 0, 0.55)
            MouseArea { anchors.fill: parent; onClicked: { gl.optionsOpen = false; gl.optConfirmUninstall = false; } }
            Rectangle {
                anchors.centerIn: parent
                scale: optionsOpenOverlay.contentScale
                transform: Translate { y: optionsOpenOverlay.slide }
                width: gl.u(420); height: optCol.implicitHeight + gl.u(44); radius: gl.u(26)
                color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, 0.96)
                border.width: 1; border.color: Theme.white(0.14)
                MouseArea { anchors.fill: parent }
                ColumnLayout {
                    id: optCol
                    x: gl.u(22); y: gl.u(22)
                    width: parent.width - gl.u(44)
                    spacing: gl.u(6)
                    Column {
                        Layout.fillWidth: true
                        Layout.leftMargin: gl.u(8); Layout.rightMargin: gl.u(8); Layout.bottomMargin: gl.u(8)
                        spacing: gl.u(2)
                        Text { width: parent.width; elide: Text.ElideRight; text: gl.g ? gl.g.title : ""; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(17); font.weight: Font.Bold }
                        Text { text: gl.g ? gl.plat(gl.g.platform).name + (gl.g.emuName ? " · " + gl.g.emuName : "") : ""; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12) }
                    }
                    Repeater {
                        model: gl.optionItems
                        delegate: HoverButton {
                            required property var modelData
                            required property int index
                            readonly property bool focused: index === gl.optIdx
                            Layout.fillWidth: true
                            implicitHeight: gl.u(42); radius: gl.u(12)
                            hoverFill: false
                            color: modelData.danger ? Theme.red : focused ? Theme.white(0.14) : hovered ? Theme.white(0.08) : "transparent"
                            border.width: focused ? gl.u(2) : 0
                            border.color: modelData.danger ? "#FFFFFF" : Theme.accent
                            onClicked: { gl.optIdx = index; gl.triggerOption(modelData); }
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: gl.u(12); anchors.rightMargin: gl.u(12)
                                spacing: gl.u(12)
                                Icon { path: parent.parent.modelData.icon; size: gl.u(16); color: parent.parent.modelData.danger ? "#FFFFFF" : parent.parent.focused ? Theme.accent : Theme.soft }
                                Text { Layout.fillWidth: true; elide: Text.ElideRight; text: parent.parent.modelData.label; color: parent.parent.modelData.danger ? "#FFFFFF" : Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(13.5); font.weight: parent.parent.focused ? Font.DemiBold : Font.Normal }
                            }
                        }
                    }
                }
            }
        }

        // the letter X jumped to
        Rectangle {
            visible: gl.jumpLetter !== ""
            anchors.centerIn: parent
            width: gl.u(120); height: gl.u(120); radius: gl.u(30)
            color: Qt.rgba(24 / 255, 24 / 255, 27 / 255, 0.85)
            border.width: 1; border.color: Theme.white(0.14)
            Text { anchors.centerIn: parent; text: gl.jumpLetter; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(64); font.weight: Font.Bold }
        }

        // ============ KEY HINTS: the pad's buttons when one is connected, the keyboard's otherwise ============
        Row {
            visible: Games.pad === "" && !gl.panel
            anchors.right: parent.right; anchors.rightMargin: gl.u(32)
            anchors.bottom: parent.bottom; anchors.bottomMargin: gl.u(20)
            spacing: gl.u(18)
            Repeater {
                model: gl.optionsOpen
                    ? [["Enter", "Select"], ["Esc", "Close"], ["Up / Down", "Move"]]
                    : Games.artGame !== null
                    ? [["Enter", "Pick art"], ["Arrows", "Move"], ["Esc", "Close"]]
                    : [["Enter", "Select"], ["Arrows", "Navigate"], ["Tab", Games.sidebarHidden ? "Show sidebar" : "Hide sidebar"], ["Esc", "Back"], ["Type", "Search"]]
                delegate: Row {
                    required property var modelData
                    spacing: gl.u(7)
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: kk.implicitWidth + gl.u(14); height: gl.u(22); radius: gl.u(6)
                        color: Theme.white(0.12)
                        Text { id: kk; anchors.centerIn: parent; text: parent.parent.modelData[0]; color: Theme.text; font.family: Theme.mono; font.pixelSize: gl.u(11) }
                    }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: parent.modelData[1]; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12) }
                }
            }
        }
        Row {
            visible: Games.pad !== "" && !gl.panel
            anchors.right: parent.right; anchors.rightMargin: gl.u(32)
            anchors.bottom: parent.bottom; anchors.bottomMargin: gl.u(20)
            spacing: gl.u(18)
            Repeater {
                model: gl.optionsOpen
                    ? [["A", "Select"], ["B", "Close"], ["Up / Down", "Move"]]
                    : Games.artGame !== null
                    ? [["A", "Pick art"], ["B", "Close"], ["LB RB", "Cover / Banner"], ["X", "Reset art"]]
                    : [["A", "Select"], ["B", "Back"], ["Y", "Options"], ["X", "Favorite"], ["Select", Games.sidebarHidden ? "Show sidebar" : "Hide sidebar"], ["LB RB", "Categories"]]
                delegate: Row {
                    required property var modelData
                    spacing: gl.u(7)
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(gl.u(22), kt.implicitWidth + gl.u(12)); height: gl.u(22); radius: gl.u(11)
                        color: Theme.white(0.14)
                        Text { id: kt; anchors.centerIn: parent; text: parent.parent.modelData[0]; color: Theme.text; font.family: Theme.sans; font.pixelSize: gl.u(11); font.weight: Font.Bold }
                    }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: parent.modelData[1]; color: Theme.soft; font.family: Theme.sans; font.pixelSize: gl.u(12) }
                }
            }
        }
    }
}
