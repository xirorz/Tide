pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import ".."

// The game launcher (Mod+G, games/GameLauncher.qml). The library comes from
// scripts/games.py: Steam's local files (installed games, playtime, art) and the
// emulators set up in the launcher (~/.config/Tide/emulators.json: program, launch
// arguments with {rom}, game folders). Favourites, emulator play time and the "Pause
// local AI while playing" switch live in ~/.local/state/tide/games.json.
// Steam games launch through `steam -silent steam://rungameid/<id>`; emulator games
// start detached (a Tide restart never closes a game) and are followed by their
// process id. A controller (scripts/gamepad.py, only while the launcher is open)
// drives it the same way the keyboard does.
Singleton {
    id: root
    property bool open: false
    property string targetMonitor: ""
    function toggle() {
        if (open) { open = false; return; }
        if (Quickshell.screens.length < 2) {
            targetMonitor = Theme.monitor || (Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "");
            open = true;
            refresh();
            return;
        }
        if (!cursorMonProc.running) cursorMonProc.running = true;
    }
    Process {
        id: cursorMonProc
        command: [
            "python3", "-I", "-c",
            "import json, subprocess\n" +
            "px, py = [int(float(v.strip())) for v in subprocess.check_output(['hyprctl', 'cursorpos'], text=True).split(',')]\n" +
            "mons = json.loads(subprocess.check_output(['hyprctl', 'monitors', '-j'], text=True))\n" +
            "for m in mons:\n" +
            "    if m.get('disabled'): continue\n" +
            "    sc = float(m.get('scale') or 1) or 1.0\n" +
            "    w, h = float(m.get('width', 0)) / sc, float(m.get('height', 0)) / sc\n" +
            "    if int(m.get('transform', 0)) in (1, 3, 5, 7): w, h = h, w\n" +
            "    mx, my = float(m.get('x', 0)), float(m.get('y', 0))\n" +
            "    if mx <= px < mx + w and my <= py < my + h:\n" +
            "        print(m.get('name', '')); raise SystemExit(0)\n" +
            "for m in mons:\n" +
            "    if not m.get('disabled') and m.get('focused') and m.get('name'):\n" +
            "        print(m['name']); raise SystemExit(0)\n"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const pick = text.trim();
                const fallback = Theme.monitor || (Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "");
                root.targetMonitor = pick || fallback;
                root.open = true;
                root.refresh();
            }
        }
        onExited: (code, status) => {
            if (code !== 0 && !root.open) {
                root.targetMonitor = Theme.monitor || (Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "");
                root.open = true;
                root.refresh();
            }
        }
    }
    onOpenChanged: if (!open) { picking = false; }

    property var raw: []
    property string steamNote: ""          // the Steam helper couldn't answer: only installed games show
    property bool steamRunning: false
    property bool loading: false
    property var platformInfo: ({ steam: { name: "Steam", short: "STEAM" } })
    // emulator games get their last played and play time from Tide's own record
    // Steam apps that aren't games (Blender, Lossless Scaling…) stay out unless shown
    property bool showApps: false
    readonly property int appCount: raw.filter(g => g.kind && g.kind !== "game").length
    readonly property var games: raw.filter(g => showApps || !g.kind || g.kind === "game").map(g => {
        if (g.platform === "steam") return g;
        const rec = played[g.id];
        if (!rec) return g;
        const mins = rec.minutes || 0;
        const last = rec.last || 0;
        return Object.assign({}, g, {
            lastPlayed: g.platform === "lutris" ? Math.max(g.lastPlayed || 0, last) : last,
            playtime: g.platform === "lutris" ? Math.max(g.playtime || 0, mins) : mins
        });
    })
    function refresh() { if (!lister.running) { loading = true; lister.running = true; } }
    Process {
        id: lister
        command: ["python3", "-I", Quickshell.shellDir + "/scripts/games.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text);
                    root.raw = d.games; root.steamRunning = d.steamRunning; root.steamNote = d.steamNote || ""; root.lutrisFound = !!d.lutrisFound;
                    if (d.mangoFound !== undefined) root.mangoFound = !!d.mangoFound;
                    if (d.gamescopeFound !== undefined) root.gamescopeFound = !!d.gamescopeFound;
                    root.platformInfo = Object.assign({ steam: { name: "Steam", short: "STEAM" } }, d.platforms || {});
                } catch (e) {}
                root.loading = false;
            }
        }
    }

    // ---- what Tide remembers ----
    property var favs: []
    property bool pauseAi: true
    property var played: ({})                // non-Steam games: id -> { last, minutes }
    property var activeRuns: ({})            // id -> { id, pid, start, lastTick, lastSave }
    property var emuRun: null                // primary active non-Steam run (for compatibility)
    // ---- Steam-style minimal FPS counter (MangoHud fps_only, live inotify reload) ----
    property bool mangoFound: false
    Process {
        id: mangoCheck
        running: true
        command: ["sh", "-c", "test -f /usr/share/vulkan/implicit_layer.d/MangoHud.x86_64.json || command -v mangohud >/dev/null 2>&1"]
        onExited: code => root.mangoFound = code === 0
    }
    readonly property string fpsConfigFile: Quickshell.env("HOME") + "/.config/MangoHud/MangoHud.conf"
    property string fpsPosition: "off"
    property string fpsLastPosition: "top-left"
    property bool fpsContrast: false
    property string fpsSize: "medium"
    readonly property bool fpsEnabled: fpsPosition !== "off"
    readonly property var fpsPositions: ["off", "top-left", "top-right", "bottom-left", "bottom-right"]
    readonly property var fpsCycleOrder: ["off", "top-left", "top-right", "bottom-right", "bottom-left"]
    readonly property var fpsSizes: ["small", "medium", "large"]
    // ---- Gamescope session wrapping (PC, emulator, and Lutris launches) ----
    property bool gamescopeFound: false
    Process {
        id: gsCheck
        running: true
        command: ["sh", "-c", "command -v gamescope >/dev/null 2>&1"]
        onExited: code => root.gamescopeFound = code === 0
    }
    property bool gamescopeEnabled: true
    property bool gamescopeFullscreen: true
    property bool gamescopeHdr: false
    property bool gamescopeVrr: true
    property bool sidebarHidden: false
    property var overrides: ({})
    function gameOverride(id) { return (id && overrides[id]) || ({}); }
    function cycleGameOverride(id, key) {
        if (!id || (key !== "gamescope" && key !== "hdr")) return;
        const cur = gameOverride(id)[key] || "auto";
        const next = cur === "auto" ? "on" : cur === "on" ? "off" : "auto";
        const copy = Object.assign({}, overrides);
        const entry = Object.assign({}, copy[id] || ({}));
        if (next === "auto") delete entry[key];
        else entry[key] = next;
        if (Object.keys(entry).length === 0) delete copy[id];
        else copy[id] = entry;
        overrides = copy;
        saveState();
    }
    function effectiveGamescope(g) {
        if (!g || g.platform === "steam" || !gamescopeFound) return false;
        const ov = gameOverride(g.id).gamescope;
        return ov === "on" ? true : ov === "off" ? false : gamescopeEnabled;
    }
    function effectiveHdr(g) {
        if (!g) return gamescopeHdr;
        const ov = gameOverride(g.id).hdr;
        return ov === "on" ? true : ov === "off" ? false : gamescopeHdr;
    }
    readonly property var controllerIdleOptions: [0, 5, 10, 15, 30]
    property int controllerIdleMinutes: 10
    property bool stateLoaded: false
    property int _idleRunningMinutes: 0
    property bool _idleRestartPending: false
    function syncControllerIdle() {
        controllerIdleRestart.stop();
        if (!stateLoaded) return;
        if (controllerIdleMinutes <= 0) {
            _idleRestartPending = false;
            if (controllerIdleProc.running) controllerIdleProc.running = false;
            _idleRunningMinutes = 0;
            return;
        }
        if (controllerIdleProc.running) {
            if (_idleRunningMinutes === controllerIdleMinutes) return;
            _idleRestartPending = true;
            controllerIdleProc.running = false;
            return;
        }
        _idleRestartPending = false;
        _idleRunningMinutes = controllerIdleMinutes;
        controllerIdleProc.command = ["python3", "-I", Quickshell.shellDir + "/scripts/controller-idle.py", String(controllerIdleMinutes)];
        controllerIdleProc.running = true;
    }
    function setControllerIdleMinutes(m) {
        if (controllerIdleOptions.indexOf(m) < 0 || controllerIdleMinutes === m) return;
        controllerIdleMinutes = m;
        saveState();
        syncControllerIdle();
    }
    readonly property string stateFile: Quickshell.env("HOME") + "/.local/state/tide/games.json"
    function syncPrimaryRun(runs) {
        const keys = Object.keys(runs || {});
        if (!keys.length) return null;
        const r = runs[keys[0]];
        return { id: r.id, pid: r.pid, start: r.start };
    }
    FileView {
        id: sf
        path: root.stateFile
        printErrors: false
        onLoaded: {
            try {
                const d = JSON.parse(text());
                const now = Date.now();
                root.favs = d.favs || []; root.pauseAi = d.pauseAi !== false; root.played = d.played || {};
                let runs = {};
                if (d.activeRuns && typeof d.activeRuns === "object") {
                    for (const [k, r] of Object.entries(d.activeRuns)) {
                        if (r && r.pid > 0) runs[k] = { id: r.id || k, pid: r.pid, start: r.start || now, lastTick: now, lastSave: now };
                    }
                } else if (d.emuRun && d.emuRun.id && d.emuRun.pid > 0) {
                    const r = d.emuRun;
                    runs[r.id] = { id: r.id, pid: r.pid, start: r.start || now, lastTick: now, lastSave: now };
                }
                root.activeRuns = runs;
                root.emuRun = root.syncPrimaryRun(runs);
                root.showApps = d.showApps === true;
                root.artAdult = d.artAdult === true;
                root.lutris = d.lutris !== false;
                root.fpsPosition = root.fpsPositions.indexOf(d.fpsPosition) >= 0 ? d.fpsPosition : "off";
                root.fpsLastPosition = root.fpsPositions.indexOf(d.fpsLastPosition) > 0 ? d.fpsLastPosition : "top-left";
                root.fpsContrast = d.fpsContrast === true;
                root.fpsSize = root.fpsSizes.indexOf(d.fpsSize) >= 0 ? d.fpsSize : "medium";
                root.gamescopeEnabled = d.gamescopeEnabled !== false;
                root.gamescopeFullscreen = d.gamescopeFullscreen !== false;
                root.gamescopeHdr = d.gamescopeHdr === true;
                root.gamescopeVrr = d.gamescopeVrr !== false;
                root.sidebarHidden = d.sidebarHidden === true;
                root.overrides = (d.overrides && typeof d.overrides === "object") ? d.overrides : ({});
                root.controllerIdleMinutes = root.controllerIdleOptions.indexOf(d.controllerIdleMinutes) >= 0 ? d.controllerIdleMinutes : 10;
                root.syncFpsConfig();
            } catch (e) {}
            root.stateLoaded = true;
            root.syncControllerIdle();
        }
        onLoadFailed: {
            root.stateLoaded = true;
            root.syncControllerIdle();
        }
    }
    function saveState() {
        sf.setText(JSON.stringify({
            favs: favs, pauseAi: pauseAi, played: played, emuRun: emuRun, activeRuns: activeRuns,
            showApps: showApps, lutris: lutris, artAdult: artAdult,
            fpsPosition: fpsPosition, fpsLastPosition: fpsLastPosition, fpsContrast: fpsContrast, fpsSize: fpsSize,
            gamescopeEnabled: gamescopeEnabled, gamescopeFullscreen: gamescopeFullscreen,
            gamescopeHdr: gamescopeHdr, gamescopeVrr: gamescopeVrr, sidebarHidden: sidebarHidden,
            overrides: overrides,
            controllerIdleMinutes: controllerIdleMinutes
        }, null, 2));
    }
    Process {
        id: fpsWriter
        property bool pending: false
        onExited: {
            if (pending) { pending = false; root.syncFpsConfig(); }
        }
    }
    function syncFpsConfig() {
        if (fpsWriter.running) { fpsWriter.pending = true; return; }
        fpsWriter.command = ["python3", "-I", Quickshell.shellDir + "/scripts/games.py", "fps-config",
            JSON.stringify({ position: fpsPosition, contrast: fpsContrast, size: fpsSize })];
        fpsWriter.running = true;
    }
    function setFpsPosition(pos) {
        if (fpsPositions.indexOf(pos) < 0) return;
        if (pos !== "off") fpsLastPosition = pos;
        fpsPosition = pos;
        saveState(); syncFpsConfig();
    }
    function toggleFps() { setFpsPosition(fpsEnabled ? "off" : (fpsLastPosition || "top-left")); }
    function setFpsContrast(on) { fpsContrast = !!on; saveState(); syncFpsConfig(); }
    function setFpsSize(sz) { if (fpsSizes.indexOf(sz) < 0) return; fpsSize = sz; saveState(); syncFpsConfig(); }
    function cycleFpsPosition() {
        const i = fpsCycleOrder.indexOf(fpsPosition);
        setFpsPosition(fpsCycleOrder[(i >= 0 ? i + 1 : 1) % fpsCycleOrder.length]);
    }
    function setGamescopeEnabled(on) { gamescopeEnabled = !!on; saveState(); }
    function setGamescopeFullscreen(on) { gamescopeFullscreen = !!on; saveState(); }
    function setGamescopeHdr(on) { gamescopeHdr = !!on; saveState(); }
    function setGamescopeVrr(on) { gamescopeVrr = !!on; saveState(); }
    function setSidebarHidden(on) { sidebarHidden = !!on; saveState(); }
    function openInSteam(g) {
        if (!g || g.platform !== "steam") return;
        const id = String(g.appid || "");
        if (!/^\d+$/.test(id)) return;
        open = false;
        Quickshell.execDetached(["steam", "steam://nav/games/details/" + id]);
    }
    // Lutris's games (read from its own library); Settings → Games can turn them off
    property bool lutris: true
    property bool lutrisFound: false
    function setLutris(on) { lutris = on; saveState(); refreshSoon.restart(); }
    // games added by hand (Settings → Games): ~/.config/Tide/games.json
    readonly property string manualFile: Quickshell.env("HOME") + "/.config/Tide/games.json"
    property var manual: []
    FileView {
        id: mf
        path: root.manualFile
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { root.manual = JSON.parse(text()) || []; } catch (e) { root.manual = []; } }
    }
    function saveManual(list) { manual = list; mf.setText(JSON.stringify(list, null, 2) + "\n"); refreshSoon.restart(); }
    function setShowApps(on) { showApps = on; saveState(); }
    function isFav(id) { return favs.indexOf(id) >= 0; }
    function toggleFav(id) { favs = isFav(id) ? favs.filter(x => x !== id) : favs.concat([id]); saveState(); }
    // Optional preference remembered for local AI add-ons.
    function setPauseAi(on) { pauseAi = on; saveState(); }

    // ---- emulators (the launcher's "Add a game or emulator" / "Emulator settings") ----
    readonly property string emuFile: Quickshell.env("HOME") + "/.config/Tide/emulators.json"
    property var emulators: []
    FileView {
        id: ef
        path: root.emuFile
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: { try { root.emulators = JSON.parse(text()) || []; } catch (e) { root.emulators = []; } }
    }
    function saveEmulators(list) { emulators = list; ef.setText(JSON.stringify(list, null, 2) + "\n"); refreshSoon.restart(); }
    Timer { id: refreshSoon; interval: 300; onTriggered: root.refresh() }
    // the known ones (games.py emulators): platform, arguments, copies found, folders it suggests
    property var known: ({ platforms: {}, emulators: [] })
    function loadKnown() { if (!knownProc.running) knownProc.running = true; }
    Process {
        id: knownProc
        command: ["python3", "-I", Quickshell.shellDir + "/scripts/games.py", "emulators"]
        stdout: StdioCollector { onStreamFinished: { try { root.known = JSON.parse(text); } catch (e) {} } }
    }

    // a file or folder picker (zenity); the launcher steps aside while it's open
    property bool picking: false
    property var pickDone: null
    function pick(folder, title, done) {
        if (picker.running) return;
        pickDone = done; picking = true;
        picker.command = ["zenity", "--file-selection", "--title=" + title].concat(folder ? ["--directory"] : []);
        picker.running = true;
    }
    Process {
        id: picker
        stdout: StdioCollector {
            onStreamFinished: {
                root.picking = false;
                const p = text.trim();
                if (p && root.pickDone) root.pickDone(p);
                root.pickDone = null;
            }
        }
    }

    // ---- running games ----
    property var runningIds: []              // Steam appids
    function isRunning(g) { return !!g && (g.platform === "steam" ? runningIds.indexOf(g.appid) >= 0 : !!(activeRuns[g.id] || (emuRun && emuRun.id === g.id))); }
    function sessionMinutes(g) {
        if (!g || g.platform === "steam") return 0;
        const r = activeRuns[g.id];
        return r ? Math.max(0, (Date.now() - (r.start || Date.now())) / 60000) : 0;
    }
    function startRun(gid, pid) {
        if (!gid || !pid) return;
        const now = Date.now();
        const runs = Object.assign({}, root.activeRuns);
        const existing = runs[gid];
        runs[gid] = { id: gid, pid: pid, start: existing ? existing.start : now, lastTick: now, lastSave: now };
        const p = Object.assign({}, root.played);
        p[gid] = { last: Math.floor(now / 1000), minutes: (p[gid] || {}).minutes || 0 };
        root.played = p;
        root.activeRuns = runs;
        root.emuRun = root.syncPrimaryRun(runs);
        root.saveState();
    }
    function applyActivePoll(d) {
        const now = Date.now();
        const nextSteam = Array.isArray(d.steam) ? d.steam : [];
        if (root.runningIds.some(id => nextSteam.indexOf(id) < 0)) steamRefreshSoon.restart();
        root.runningIds = nextSteam;

        const tracked = (d.tracked && typeof d.tracked === "object") ? d.tracked : {};
        const detected = (d.detected && typeof d.detected === "object") ? d.detected : {};
        const runs = Object.assign({}, root.activeRuns);
        const p = Object.assign({}, root.played);
        let dirty = false, playedDirty = false;

        for (const [gid, r] of Object.entries(runs)) {
            const detPid = detected[gid] > 0 ? detected[gid] : 0;
            if (tracked[gid] === true || detPid > 0) {
                const dt = Math.max(0, Math.min(now - (r.lastTick || now), 60000));
                if (dt > 0) {
                    const prev = p[gid] || { last: Math.floor((r.start || now) / 1000), minutes: 0 };
                    p[gid] = { last: Math.floor(now / 1000), minutes: (prev.minutes || 0) + dt / 60000 };
                    playedDirty = true;
                }
                const lastSave = (now - (r.lastSave || 0) >= 60000) ? (dirty = true, now) : (r.lastSave || now);
                runs[gid] = { id: gid, pid: tracked[gid] === true ? r.pid : (detPid || r.pid), start: r.start || now, lastTick: now, lastSave: lastSave };
            } else {
                const dt = Math.max(0, Math.min(now - (r.lastTick || now), 15000));
                const prev = p[gid] || { last: Math.floor((r.start || now) / 1000), minutes: 0 };
                p[gid] = { last: Math.floor(now / 1000), minutes: (prev.minutes || 0) + dt / 60000 };
                delete runs[gid];
                if (root.launching && root.launching.id === gid && !root.gameUp) root.launchError = root.launching.title + " exited before opening a window.";
                playedDirty = true;
                dirty = true;
            }
        }
        for (const [gid, pid] of Object.entries(detected)) {
            if (!runs[gid] && pid > 0) {
                runs[gid] = { id: gid, pid: pid, start: now, lastTick: now, lastSave: now };
                const prev = p[gid] || { last: 0, minutes: 0 };
                p[gid] = { last: Math.floor(now / 1000), minutes: prev.minutes || 0 };
                playedDirty = true;
                dirty = true;
            }
        }
        if (playedDirty) root.played = p;
        root.activeRuns = runs;
        root.emuRun = root.syncPrimaryRun(runs);
        if (dirty) root.saveState();
    }
    function pollActive() {
        if (activeCheck.running) return;
        const payload = {};
        for (const [gid, r] of Object.entries(root.activeRuns)) payload[gid] = { pid: r.pid };
        activeCheck.command = ["python3", "-I", Quickshell.shellDir + "/scripts/games.py", "active", JSON.stringify(payload)];
        activeCheck.running = true;
    }
    Process {
        id: activeCheck
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.applyActivePoll(JSON.parse(text)); } catch (e) {}
                root.stepCheck();
            }
        }
    }
    Timer { id: steamRefreshSoon; interval: 2500; onTriggered: root.refresh() }
    readonly property bool fastPoll: root.open || root.launching !== null || Object.keys(root.activeRuns).length > 0
    Timer {
        id: activeFastTimer
        interval: root.launching !== null && root.launching.platform === "steam" && root.step < 2 ? 500 : 2000
        repeat: true; triggeredOnStart: true
        running: root.fastPoll
        onTriggered: root.pollActive()
    }
    Timer {
        id: activeBgTimer
        interval: 10000; repeat: true; triggeredOnStart: true
        running: !root.fastPoll
        onTriggered: root.pollActive()
    }

    // ---- launching ----
    property var launching: null
    property bool launchWithGamescope: false
    property string lastGamescopeAddr: ""
    property int step: -1                    // 0 starting (Steam / Gamescope / emulator), 1 getting ready, 2 launching
    property real stepAt: 0
    property bool gameUp: false              // the game's window is showing
    property string launchError: ""
    function emulatorOf(g) { return emulators.find(e => e.id === g.emulator) || null; }
    function launch(g, noGamescope) {
        if (!g) return;
        if (g.installed === false) { if (!downloading(g)) askInstall(g); return; }
        if (isRunning(g)) { resume(g); return; }
        const useGs = !noGamescope && effectiveGamescope(g);
        const useHdr = effectiveHdr(g);
        launchWithGamescope = useGs;
        lastGamescopeAddr = "";
        launchDismissTimer.stop();
        gamescopeFsRecheck.stop();
        gamescopeFsTries = 0;
        if (targetMonitor && /^[A-Za-z0-9._-]+$/.test(targetMonitor)) {
            Quickshell.execDetached(["hyprctl", "dispatch", "focusmonitor", targetMonitor]);
        }
        launching = g; launchError = ""; stepAt = Date.now(); gameUp = false;
        if (g.platform === "steam") {
            step = steamRunning ? 1 : 0;
            Quickshell.execDetached(mangoFound
                ? ["env", "MANGOHUD=1", "MANGOHUD_CONFIGFILE=" + fpsConfigFile, "steam", "-silent", "steam://rungameid/" + g.appid]
                : ["steam", "-silent", "steam://rungameid/" + g.appid]);
            if (step === 0 && !stepperSteam.running) stepperSteam.running = true;
            return;
        }
        const q = s => "'" + s.replace(/'/g, "'\\''") + "'";
        const gsSpec = { enabled: useGs, fullscreen: gamescopeFullscreen, hdr: useHdr, vrr: gamescopeVrr, exposeWayland: false };
        const mhSpec = { enabled: mangoFound, configFile: fpsConfigFile };
        if (g.command) {
            const spec = { platform: g.platform, command: g.command, cwd: g.cwd || "", monitor: targetMonitor, gamescope: gsSpec, mango: mhSpec };
            step = 0;
            emuStart.pendingId = g.id;
            emuStart.command = ["sh", "-c", "setsid python3 -I " + q(Quickshell.shellDir + "/scripts/games.py") + " run " + q(JSON.stringify(spec)) + " </dev/null >/dev/null 2>&1 & echo $!"];
            emuStart.running = true;
            return;
        }
        const e = emulatorOf(g);
        if (!e || !e.program) { launchError = "Set up " + (g.emuName || "the emulator") + " first (Emulator settings)."; step = 0; return; }
        step = 0;
        const spec = { platform: g.platform, program: e.program, args: e.args || "{rom}", rom: g.path, monitor: targetMonitor, gamescope: gsSpec, mango: mhSpec };
        emuStart.pendingId = g.id;
        emuStart.command = ["sh", "-c", "setsid python3 -I " + q(Quickshell.shellDir + "/scripts/games.py") + " run " + q(JSON.stringify(spec)) + " </dev/null >/dev/null 2>&1 & echo $!"];
        emuStart.running = true;
    }
    Process {
        id: emuStart
        property string pendingId: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const pid = parseInt(text.trim());
                const gid = emuStart.pendingId;
                emuStart.pendingId = "";
                if (!pid || !gid) return;
                root.startRun(gid, pid);
                if (root.launching && root.launching.id === gid && root.step === 0) {
                    root.step = 1;
                    root.stepAt = Date.now();
                    root.checkLaunchWindow();
                }
            }
        }
    }
    function syncGamescopeWindow(addr, currentFs) {
        if (!addr || addr === "no") return;
        const norm = addr.startsWith("0x") ? addr : ("0x" + addr);
        if (!/^0x[0-9a-fA-F]+$/.test(norm)) return;
        lastGamescopeAddr = norm;
        if (gamescopeFullscreen) {
            if (currentFs !== 2) {
                Quickshell.execDetached([
                    "hyprctl", "--batch",
                    "dispatch hl.dsp.focus({ window = \"address:" + norm + "\" }) ; " +
                    "dispatch hl.dsp.window.fullscreen_state({ action = \"set\", internal = 2, client = 2, window = \"address:" + norm + "\" })"
                ]);
            }
        } else if (currentFs !== 0) {
            Quickshell.execDetached([
                "hyprctl", "dispatch",
                "hl.dsp.window.fullscreen_state({ action = \"set\", internal = 0, client = 0, window = \"address:" + norm + "\" })"
            ]);
        }
    }
    property int gamescopeFsTries: 0
    Process {
        id: gamescopeFsProbe
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.lastGamescopeAddr) return;
                let win = null;
                try {
                    const cs = JSON.parse(text);
                    win = cs.find(c => c.address === root.lastGamescopeAddr) || cs.find(c => c.class === "gamescope");
                } catch (e) {}
                if (!win) return;
                root.lastGamescopeAddr = win.address;
                const wantFs = root.gamescopeFullscreen ? 2 : 0;
                if (win.fullscreen !== wantFs || win.fullscreenClient !== wantFs) {
                    root.syncGamescopeWindow(win.address, win.fullscreen);
                }
                if (root.gamescopeFsTries < 3) {
                    root.gamescopeFsTries++;
                    gamescopeFsRecheck.interval = root.gamescopeFsTries === 1 ? 500 : 1200;
                    gamescopeFsRecheck.restart();
                }
            }
        }
    }
    Timer {
        id: gamescopeFsRecheck
        interval: 250
        onTriggered: { if (root.lastGamescopeAddr && !gamescopeFsProbe.running) gamescopeFsProbe.running = true; }
    }
    Timer {
        id: launchDismissTimer
        interval: 180
        onTriggered: root.finishLaunch()
    }
    Timer {
        id: launchTimer
        interval: 250; repeat: true
        running: root.launching !== null && !root.launchError && !root.gameUp
        onTriggered: root.stepCheck()
    }
    function markGameUp() {
        if (!launching || gameUp) return;
        gameUp = true;
        step = 2;
        stepAt = Date.now();
        launchDismissTimer.restart();
    }
    function finishLaunch() {
        if (!launching) return;
        if (launchWithGamescope && lastGamescopeAddr) {
            gamescopeFsTries = 0;
            gamescopeFsRecheck.interval = 250;
            gamescopeFsRecheck.restart();
        }
        launching = null; step = -1; gameUp = false; open = false;
    }
    function checkLaunchWindow() {
        if (!launching || gameUp || windowCheck.running) return;
        if (launching.platform === "steam") {
            windowCheck.command = ["python3", "-I", Quickshell.shellDir + "/scripts/games.py", "window", "steam", launching.appid];
            windowCheck.running = true;
            return;
        }
        const run = activeRuns[launching.id] || (emuRun && emuRun.id === launching.id ? emuRun : null);
        if (run) {
            windowCheck.command = ["python3", "-I", Quickshell.shellDir + "/scripts/games.py", "window", String(run.pid)];
            windowCheck.running = true;
        }
    }
    Process {
        id: windowCheck
        // "<address> <fullscreen>" once the game has a window
        stdout: StdioCollector {
            onStreamFinished: {
                const w = text.trim().split(" ");
                if (w[0] === "no" || !w[0] || !root.launching || root.gameUp) return;
                const fs = parseInt(w[1] || "0");
                if (root.launchWithGamescope) root.syncGamescopeWindow(w[0], isNaN(fs) ? -1 : fs);
                root.markGameUp();
            }
        }
    }
    function stepCheck() {
        if (!launching || launchError) return;
        if (launching.platform === "steam") {
            if (step === 0 && !stepperSteam.running) stepperSteam.running = true;
            else if (runningIds.indexOf(launching.appid) >= 0 && step < 2) { step = 2; stepAt = Date.now(); checkLaunchWindow(); }
            // the game's process is up; stay until its window shows (Proton games take a while)
            if (step === 2 && !gameUp && Date.now() - stepAt > 60000) markGameUp();   // no window we can see: don't hold the screen
            if (step === 2 && !gameUp) checkLaunchWindow();
        } else if (launching.platform === "lutris") {
            // Lutris starts the game from its own process: follow the steps briskly
            if (step < 2 && Date.now() - stepAt > 500) { step++; stepAt = Date.now(); }
            else if (step === 2 && !gameUp && Date.now() - stepAt > 500) markGameUp();
        } else {
            const run = activeRuns[launching.id] || (emuRun && emuRun.id === launching.id ? emuRun : null);
            if (step === 0 && (run || Date.now() - stepAt > 400)) { step = 1; stepAt = Date.now(); }
            if (step === 1 && run) checkLaunchWindow();
            if (step >= 0 && !run && Date.now() - stepAt > 6000) launchError = launching.platform === "pc" ? (launching.title + " didn't start. Check its program path in Settings → Games.") : (launching.title + " didn't start. Check the emulator's program in Emulator settings.");
        }
        if (launching && !gameUp && Date.now() - stepAt > 120000) launchError = (launching.platform === "steam" ? "Steam" : launching.platform === "pc" ? launching.title : "The emulator") + " is taking a while.";
    }
    Process {
        id: stepperSteam
        command: ["pgrep", "-x", "steam"]
        onExited: code => { if (code === 0 && root.step === 0) { root.steamRunning = true; root.step = 1; root.stepAt = Date.now(); root.pollActive(); } }
    }
    // "Emulator settings": the emulator's own app, opened normally (no game)
    function openEmulator(e) {
        if (!e || !e.program) return;
        open = false;
        if (e.program.startsWith("flatpak run ") && !/[;&|$`<>'"\\]/.test(e.program)) {
            Quickshell.execDetached(e.program.trim().split(/\s+/));
            return;
        }
        Quickshell.execDetached(e.program.startsWith("flatpak run ") ? ["sh", "-c", e.program] : [e.program.replace(/^~/, Quickshell.env("HOME"))]);
    }
    function cancelLaunch() { launchDismissTimer.stop(); gamescopeFsRecheck.stop(); gamescopeFsTries = 0; launching = null; step = -1; gameUp = false; lastGamescopeAddr = ""; launchError = ""; }
    Process {
        id: resumeProc
        property int fallbackPid: 0
        stdout: StdioCollector {
            onStreamFinished: {
                const addr = text.trim().split(" ")[0];
                const pid = resumeProc.fallbackPid;
                resumeProc.fallbackPid = 0;
                const target = (addr && addr !== "no") ? "address:" + addr : (pid > 0 ? "pid:" + pid : "");
                if (target) Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.focus({ window = \"" + target + "\" })"]);
            }
        }
    }
    function resume(g) {
        if (!g) return;
        open = false;
        if (g.platform === "steam") {
            if (!/^\d+$/.test(String(g.appid || ""))) return;
            Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.focus({ window = \"class:^steam_app_" + g.appid + "$\" })"]);
            return;
        }
        const run = activeRuns[g.id] || (emuRun && emuRun.id === g.id ? emuRun : null);
        const pid = run ? Number(run.pid) : 0;
        if (!Number.isInteger(pid) || pid <= 0 || resumeProc.running) return;
        resumeProc.fallbackPid = pid;
        resumeProc.command = ["python3", "-I", Quickshell.shellDir + "/scripts/games.py", "window", String(pid)];
        resumeProc.running = true;
    }

    // ---- art from SteamGridDB (scripts/artdb.py): right-click a game → Choose art ----
    readonly property string artTool: Quickshell.shellDir + "/scripts/artdb.py"
    property bool artKey: false
    Process { id: artKeyCheck; running: true; command: ["python3", "-I", root.artTool, "has-key"]; stdout: StdioCollector { onStreamFinished: root.artKey = text.trim() === "true" } }
    // the key goes to artdb.py on standard input (never in a command line)
    function saveArtKey(k) { artKeyProc.pending = k; artKeyProc.running = true; }
    Process {
        id: artKeyProc
        property string pending: ""
        command: ["python3", "-I", root.artTool, "set-key"]
        stdinEnabled: true
        onStarted: { write(pending + "\n"); pending = ""; }
        onExited: artKeyCheck.running = true
    }
    property var artGame: null              // the game whose art is being chosen
    property string artKind: "cover"        // cover | hero
    property var artChoices: []
    property string artMatch: ""            // the game SteamGridDB found for the name
    property int artPage: 0                 // SteamGridDB gives 50 a page; "Show more" asks for the next
    property int artTotal: 0
    property bool artMore: false
    readonly property bool artFinding: artFind.running
    // adult art (SteamGridDB's NSFW): off unless turned on in Settings → Games
    property bool artAdult: false
    function setArtAdult(on) { artAdult = on; saveState(); }
    property bool artBusy: false
    property string artError: ""
    // what SteamGridDB is searched for: the game's name, or what you typed in the picker
    // (the game keeps its own name; a typed search skips the Steam id match)
    property string artSearch: ""
    function chooseArt(g, kind, search) {
        if (g !== artGame) { artSearch = ""; artApplied = ({}); artNote = ""; }
        if (search !== undefined) artSearch = search.trim() === g.title ? "" : search.trim();
        artGame = g; artKind = kind || "cover"; artChoices = []; artMatch = ""; artError = ""; artBusy = true;
        artPage = 0; artTotal = 0; artMore = false;
        artFindPage();
    }
    function artFindPage() {
        artFind.command = ["python3", "-I", artTool, "find", artKind, artSearch || artGame.title,
            artGame.platform === "steam" && !artSearch ? String(artGame.appid || "") : "", artAdult ? "1" : "0", String(artPage)];
        artFind.running = true;
    }
    function moreArt() {
        if (!artGame || artFind.running || !artMore) return;
        artBusy = true; artPage++;
        artFindPage();
    }
    Process {
        id: artFind
        stdout: StdioCollector {
            onStreamFinished: {
                root.artBusy = false;
                let d; try { d = JSON.parse(text); } catch (e) { root.artError = "SteamGridDB didn't answer"; return; }
                if (d.error) { root.artError = d.error; return; }
                root.artChoices = root.artPage > 0 ? root.artChoices.concat(d.items || []) : (d.items || []);
                root.artMatch = d.match || "";
                root.artTotal = d.total || root.artChoices.length;
                root.artMore = !!d.more;
                if (!root.artChoices.length) root.artError = "No " + (root.artKind === "cover" ? "covers" : "banners") + " for this game yet";
            }
        }
    }
    // what was applied while the picker is open (it stays open: cover, then banner, …)
    property var artApplied: ({})           // kind -> url
    property string artNote: ""
    function pickArt(url) {
        if (!artGame || artSet.running) return;
        artBusy = true; artNote = "";
        artSet.url = url; artSet.kind = artKind;
        artSet.command = ["python3", "-I", artTool, "set", artGame.id, artKind, url];
        artSet.running = true;
    }
    function resetArt() {
        if (!artGame || artSet.running) return;
        artSet.url = ""; artSet.kind = "";
        artSet.command = ["python3", "-I", artTool, "reset", artGame.id];
        artSet.running = true;
    }
    Process {
        id: artSet
        property string url: ""
        property string kind: ""
        stdout: StdioCollector {
            onStreamFinished: {
                root.artBusy = false;
                let d; try { d = JSON.parse(text); } catch (e) { d = { error: "Couldn't save it" }; }
                if (d.error) { root.artError = d.error; return; }
                // applied: the picker stays open for the other kind; Close when done
                if (artSet.kind) {
                    root.artApplied = Object.assign({}, root.artApplied, { [artSet.kind]: artSet.url });
                    root.artNote = (artSet.kind === "cover" ? "Cover" : "Banner") + " applied";
                } else {
                    root.artApplied = ({});
                    root.artNote = "Back to the game's own art";
                }
                root.refresh();
            }
        }
    }

    // ---- Steam installs (bin/tide-steam: Steam's own install, no Steam window) ----
    readonly property string steamTool: Quickshell.env("HOME") + "/.config/Tide/bin/tide-steam"
    readonly property var steamArgs: [steamTool, "--state", Quickshell.env("HOME") + "/.local/state/tide/steam"]
    // Install asks first: Steam's size for it and the free space (a dry run), then the real one
    property var installAsk: null           // { game, bytes, free, licences: [] }
    property string installError: ""
    function askInstall(g) {
        if (!g || installProc.running) return;
        installAsk = { game: g, bytes: -1, free: -1, licences: [] }; installError = "";
        installProc.dry = true;
        installProc.askGame = g;
        installProc.command = steamArgs.concat(["install", g.appid, "--dry-run"]);
        installProc.running = true;
    }
    function confirmInstall(acceptLicences) {
        if (!installAsk || installProc.running) return;
        installProc.dry = false;
        installProc.askGame = installAsk.game;
        installProc.command = steamArgs.concat(["install", installAsk.game.appid]).concat(acceptLicences ? ["--accept-licences"] : []);
        installProc.running = true;
    }
    function dismissInstallAsk() { installRetry.stop(); installAsk = null; installError = ""; }
    // Steam starting: the same question again (the size first, or the install itself)
    Timer { id: installRetry; interval: 3000; onTriggered: if (root.installAsk && !installProc.running) installProc.running = true }
    Process {
        id: installProc
        property bool dry: true
        property var askGame: null
        stdout: StdioCollector {
            onStreamFinished: {
                let d;
                try { d = JSON.parse(text); } catch (e) { if (root.installAsk) root.installError = "Steam didn't answer"; return; }
                if (d.error) {
                    if (!root.installAsk) return;
                    // Steam isn't running (or is still starting): start it, quietly, and ask
                    // again every 3 s for up to two minutes, then carry on by itself
                    if (["not-running", "not-ready", "timeout", "connection-failed"].indexOf(d.error.code) >= 0 && root.installAsk
                            && (root.installAsk.startedSteam || 0) < 40) {
                        if (!root.installAsk.startedSteam) Quickshell.execDetached(root.steamArgs.concat(["start", "--wait", "60"]));
                        root.installAsk = Object.assign({}, root.installAsk, { startedSteam: (root.installAsk.startedSteam || 0) + 1 });
                        root.installError = "";
                        installRetry.restart();
                        return;
                    }
                    root.installError = d.error.code === "licence-required" ? "" : d.error.message;
                    if (d.error.code === "licence-required" && root.installAsk)
                        root.installAsk = Object.assign({}, root.installAsk, { licences: d.error.licences || [] });
                    return;
                }
                if (installProc.dry) {
                    if (!root.installAsk) return;
                    root.installAsk = Object.assign({}, root.installAsk, { bytes: d.bytes_needed, free: d.bytes_free, startedSteam: 0 });
                    return;
                }
                // started: follow it in the download queue
                const g = (root.installAsk && root.installAsk.game) || installProc.askGame;
                if (!g) return;
                root.installing = Object.assign({}, root.installing, {
                    [g.appid]: { title: g.title, percent: 0, done: 0, total: d.bytes_needed || 0, state: "Starting", seenInQueue: false, missTicks: 0 }
                });
                root.steamQuiet();
                root.installAsk = null;
            }
        }
    }
    // appid -> { title, percent, done, total, state } while it downloads
    property var installing: ({})
    function downloading(g) { return Boolean(g && g.appid && installing[g.appid] !== undefined); }
    Timer {
        interval: 2000; repeat: true; triggeredOnStart: true
        running: Object.keys(root.installing).length > 0
        onTriggered: if (!dl.running) dl.running = true
    }
    Process {
        id: dl
        command: root.steamArgs.concat(["downloads"])
        stdout: StdioCollector {
            onStreamFinished: {
                let d;
                try { d = JSON.parse(text); } catch (e) { return; }
                if (d.error) return;
                const now = Object.assign({}, root.installing);
                root.steamQuiet();
                for (const id of Object.keys(now)) {
                    const it = (d.items || []).find(x => String(x.appid) === id);
                    if (it && it.completed) {
                        Quickshell.execDetached(["notify-send", "-a", "Tide", "--", now[id].title + " is installed", "Ready to play in the game launcher"]);
                        delete now[id];
                        if (root.cancelAsk && String(root.cancelAsk.appid) === id) root.cancelAsk = null;
                        root.refreshSoonInstalled.restart();
                        continue;
                    }
                    if (!it) {
                        const misses = (now[id].missTicks || 0) + 1;
                        if (!now[id].seenInQueue && misses < 10) {
                            now[id] = Object.assign({}, now[id], { missTicks: misses });
                            continue;
                        }
                        if (now[id].seenInQueue && (now[id].percent >= 95 || (now[id].total > 0 && now[id].done >= now[id].total))) {
                            Quickshell.execDetached(["notify-send", "-a", "Tide", "--", now[id].title + " is installed", "Ready to play in the game launcher"]);
                        }
                        delete now[id];
                        if (root.cancelAsk && String(root.cancelAsk.appid) === id) root.cancelAsk = null;
                        root.refreshSoonInstalled.restart();
                        continue;
                    }
                    const active = String(d.appid) === id;
                    now[id] = Object.assign({}, now[id], {
                        percent: active ? d.percent : now[id].percent,
                        done: it.bytes_done, total: it.bytes_total,
                        state: active ? d.state : (it.paused ? "Paused" : "Queued"),
                        seenInQueue: true, missTicks: 0
                    });
                }
                root.installing = now;
            }
        }
    }
    // Steam's own pop-ups ("notificationtoasts_N_desktop" windows, not notifications) for
    // what Tide is doing and already tells you: while Tide installs or removes a game and
    // a minute after, they're moved out of sight (Settings → Notifications). Steam uses the
    // same window for friend messages, so outside that time they show; muting Steam there
    // hides them all.
    property real steamQuietUntil: 0
    function steamQuiet() { steamQuietUntil = Date.now() + 60000; }
    function hideSteamToast(address, title) {
        if (!/^notificationtoasts_/.test(title) || !/^[0-9a-fA-F]+$/.test(address)) return;
        const tide = Notifications.steamTideNotices && (Object.keys(installing).length > 0 || Date.now() < steamQuietUntil);
        if (!tide && !Notifications.isMuted("Steam")) return;
        Quickshell.execDetached(["hyprctl", "dispatch", "hl.dsp.window.move({ workspace = \"special:tide-hidden\", window = \"address:0x" + address + "\", follow = false })"]);
    }
    Connections {
        target: Hyprland
        function onRawEvent(e) {
            if (e.name === "openwindow") {
                const p = e.data.split(",");
                if (p[2] === "steam") root.hideSteamToast(p[0], p.slice(3).join(","));
                else if (p[2] === "gamescope" && (root.launching ? root.launchWithGamescope : (root.gamescopeEnabled && Object.keys(root.activeRuns).length > 0))) {
                    root.syncGamescopeWindow(p[0], -1);
                    if (root.launching && !root.gameUp) root.markGameUp();
                    else { root.gamescopeFsTries = 0; gamescopeFsRecheck.interval = 250; gamescopeFsRecheck.restart(); }
                } else if (root.launching && !root.gameUp) {
                    if (root.launching.platform === "steam" && p[2] === "steam_app_" + root.launching.appid) {
                        root.markGameUp();
                    } else if (root.launching.platform !== "lutris") {
                        root.checkLaunchWindow();
                    }
                }
            } else if (e.name === "windowtitlev2") { const p = e.data.split(","); root.hideSteamToast(p[0], p.slice(1).join(",")); }
        }
    }
    property Timer refreshSoonInstalled: Timer { interval: 1500; onTriggered: root.refresh() }
    // Cancel while downloading uses `cancel-download` (re-checks disk manifest + live queue);
    // Uninstall uses `uninstall` and asks for confirmation in the launcher first.
    property var cancelAsk: null
    function askCancelInstall(g) {
        if (!g || !downloading(g) || cancelProc.running) return;
        cancelAsk = g;
    }
    function dismissCancelAsk() { cancelAsk = null; }
    function confirmCancelInstall() {
        const g = cancelAsk;
        cancelAsk = null;
        if (g) cancelInstall(g);
    }
    function cancelInstall(g) {
        if (!g || !g.appid || cancelProc.running) return;
        cancelProc.targetGame = g;
        cancelProc.command = steamArgs.concat(["cancel-download", String(g.appid)]);
        cancelProc.running = true;
    }
    Process {
        id: cancelProc
        property var targetGame: null
        stdout: StdioCollector {
            onStreamFinished: {
                const g = cancelProc.targetGame;
                cancelProc.targetGame = null;
                if (!g) return;
                let d = null;
                try { d = JSON.parse(text); } catch (e) {}
                if (d && !d.error && d.cancelled) {
                    const now = Object.assign({}, root.installing);
                    delete now[g.appid];
                    root.installing = now;
                    root.steamQuiet();
                    root.refreshSoonInstalled.restart();
                    Quickshell.execDetached(["notify-send", "-a", "Tide", "--", "Cancelled " + g.title, "Partial download files were removed"]);
                } else if (d && d.error && d.error.code === "already-installed") {
                    const now = Object.assign({}, root.installing);
                    delete now[g.appid];
                    root.installing = now;
                    root.refreshSoonInstalled.restart();
                    Quickshell.execDetached(["notify-send", "-a", "Tide", "--", g.title + " already finished installing", "Nothing was removed — use Uninstall if you want to remove it"]);
                } else if (d && d.error && d.error.code === "not-downloading") {
                    const now = Object.assign({}, root.installing);
                    delete now[g.appid];
                    root.installing = now;
                    root.refreshSoonInstalled.restart();
                    Quickshell.execDetached(["notify-send", "-a", "Tide", "--", g.title + " is no longer downloading", "Nothing was removed"]);
                } else {
                    Quickshell.execDetached(["notify-send", "-a", "Tide", "--", "Could not cancel " + g.title, (d && d.error && d.error.message) || "Check Steam downloads"]);
                }
            }
        }
    }
    function uninstall(g) {
        if (!g || g.platform !== "steam") return;
        Quickshell.execDetached(steamArgs.concat(["uninstall", g.appid]));
        steamQuiet();
        Quickshell.execDetached(["notify-send", "-a", "Tide", "--", "Removing " + g.title, "It stays in your library to install again"]);
        uninstallLater.restart();
    }
    property Timer uninstallLater: Timer { interval: 4000; onTriggered: root.refresh() }
    function gb(b) { return b >= 1e9 ? (b / 1e9).toFixed(1) + " GB" : Math.max(1, Math.round(b / 1e6)) + " MB"; }

    // ---- a controller, while the launcher is open ----
    property string pad: ""                  // its name, "" when none
    signal padPressed(string word)
    Process {
        running: root.open
        command: ["python3", "-I", Quickshell.shellDir + "/scripts/gamepad.py"]
        onRunningChanged: if (!running) root.pad = ""
        stdout: SplitParser {
            onRead: line => {
                if (line.startsWith("present ")) root.pad = line.slice(8);
                else if (line === "none") root.pad = "";
                else root.padPressed(line);
            }
        }
    }

    // the Guide / Home / PS button opens the launcher from anywhere (held 1 s over a
    // fullscreen game, so the game keeps a quick press)
    Process {
        running: true
        command: ["python3", "-I", Quickshell.shellDir + "/scripts/gamepad.py", "guide"]
        stdout: SplitParser { onRead: line => { if (line === "guide") root.toggle(); } }
    }
    Process {
        id: controllerIdleProc
        stdout: SplitParser { onRead: line => console.info("controller-idle:", line) }
        onExited: {
            root._idleRunningMinutes = 0;
            if (root._idleRestartPending) {
                root._idleRestartPending = false;
                root.syncControllerIdle();
            } else if (root.stateLoaded && root.controllerIdleMinutes > 0) {
                controllerIdleRestart.restart();
            }
        }
    }
    Timer {
        id: controllerIdleRestart
        interval: 5000
        onTriggered: root.syncControllerIdle()
    }

    GlobalShortcut {
        appid: "tide"
        name: "games"
        description: "Open the game launcher"
        onPressed: root.toggle()
    }
    GlobalShortcut {
        appid: "tide"
        name: "fps"
        description: "Toggle in-game FPS counter"
        onPressed: root.toggleFps()
    }
    IpcHandler {
        target: "games"
        function toggle(): void { root.toggle(); }
        function state(): string { return JSON.stringify({ open: root.open, monitor: root.targetMonitor, games: root.games.map(g => g.title + " [" + g.platform + "]"), running: root.runningIds, emuRun: root.emuRun, activeRuns: root.activeRuns, fps: { position: root.fpsPosition, contrast: root.fpsContrast, size: root.fpsSize, mangoFound: root.mangoFound }, gamescope: { enabled: root.gamescopeEnabled, fullscreen: root.gamescopeFullscreen, hdr: root.gamescopeHdr, vrr: root.gamescopeVrr, found: root.gamescopeFound }, overrides: root.overrides, controllerIdleMinutes: root.controllerIdleMinutes, sidebarHidden: root.sidebarHidden, launching: root.launching ? root.launching.title : "", step: root.step, error: root.launchError, pad: root.pad, emulators: root.emulators.map(e => e.name) }); }
        function pad(word: string): void { root.padPressed(word); }
        function owned(): string { return JSON.stringify({ total: root.raw.length, notInstalled: root.raw.filter(g => g.installed === false).length, note: root.steamNote }); }
        function fpsToggle(): void { root.toggleFps(); }
        function fpsContrastToggle(): void { root.setFpsContrast(!root.fpsContrast); }
        function fpsPosition(pos: string): void { root.setFpsPosition(pos); }
        function fpsCycle(): void { root.cycleFpsPosition(); }
        function gamescopeToggle(): void { root.setGamescopeEnabled(!root.gamescopeEnabled); }
        function sidebarToggle(): void { root.setSidebarHidden(!root.sidebarHidden); }
    }
}
