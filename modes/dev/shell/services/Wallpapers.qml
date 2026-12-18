pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import ".."

// The wallpaper library for the island's picker (SUPER+W): files in "wallpaperDir"
// (~/wallpapers), their thumbnails (scripts/wallthumbs.sh), palettes (matugen,
// dry run) and sizes, the recent list, and applying one (scripts/wallpaper-apply.sh).
Singleton {
    id: root
    readonly property string dir: Theme.opt("wallpaperDir", Quickshell.env("HOME") + "/wallpapers")
    readonly property string shownDir: dir.replace(Quickshell.env("HOME"), "~")
    readonly property string thumbDir: Quickshell.env("HOME") + "/.cache/tide/wallthumbs"
    property var files: []            // [{ name, path, title, video, thumb }]
    property var recent: []           // paths, newest first
    property string applied: ""       // path of the wallpaper on screen now
    property string _appliedRaw: ""
    property var appliedByMonitor: ({}) // { "DP-2": "/path/to/wall.png", ... }
    property bool stateLoaded: false
    property int thumbRev: 0

    function resolveApplied() {
        const t = _appliedRaw;
        if (!t) return;
        // a video wallpaper's link points at its thumbnail
        const v = root.files.find(f => f.video && t.endsWith(Qt.md5(f.name) + ".png"));
        root.applied = v ? v.path : t;
    }

    function appliedFor(mon) {
        if (mon && mon !== "All") {
            const p = root.appliedByMonitor[mon];
            if (p) return p;
            return Object.keys(root.appliedByMonitor).length === 0 ? root.applied : "";
        }
        return root.applied;
    }

    function toggle() { IslandState.toggle("wallpapers"); }

    function isVideo(n) { return /\.(mp4|webm|mkv|mov)$/i.test(n); }
    function title(n) {
        const base = n.replace(/\.[^.]+$/, "").replace(/[-_]+/g, " ").trim();
        return base.charAt(0).toUpperCase() + base.slice(1);
    }
    function thumbFor(name) { return "file://" + thumbDir + "/" + Qt.md5(name) + ".png"; }

    // login: video wallpapers start again (awww brings back the still ones by itself)
    Component.onCompleted: Quickshell.execDetached(["bash", Quickshell.shellDir + "/scripts/wallpaper-restore.sh"])
    function refresh() {
        listProc.running = true;
        thumbsProc.running = true;
        appliedProc.running = true;
        recentFile.reload();
        stateFile.reload();
    }
    Process {
        id: listProc
        command: ["sh", "-c", "ls -1 -- \"$1\"", "ls", root.dir]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = [];
                for (const n of text.split("\n")) {
                    if (!/\.(png|jpe?g|webp|bmp|gif|mp4|webm|mkv|mov)$/i.test(n)) continue;
                    out.push({ name: n, path: root.dir + "/" + n, title: root.title(n), video: root.isVideo(n), thumb: root.thumbFor(n) });
                }
                root.files = out;
                root.resolveApplied();
            }
        }
    }
    // makes any missing thumbnails (new files)
    Process { id: thumbsProc; command: ["bash", Quickshell.shellDir + "/scripts/wallthumbs.sh", root.dir]; onExited: root.thumbRev++ }
    Process {
        id: appliedProc
        command: ["sh", "-c", "readlink -f \"$HOME/.current.wall\""]
        stdout: StdioCollector {
            onStreamFinished: {
                root._appliedRaw = text.trim();
                root.resolveApplied();
            }
        }
    }
    FileView {
        id: recentFile
        path: Quickshell.env("HOME") + "/.local/state/tide/wallpapers-recent"
        printErrors: false
        onLoaded: root.recent = text().split("\n").filter(x => x)
    }
    FileView {
        id: stateFile
        path: Quickshell.env("HOME") + "/.local/state/tide/wallpaper.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                root.appliedByMonitor = (parsed && typeof parsed === "object" && !Array.isArray(parsed)) ? parsed : {};
            } catch (e) {
                root.appliedByMonitor = {};
            }
            root.stateLoaded = true;
        }
        onLoadFailed: {
            root.appliedByMonitor = {};
            root.stateLoaded = true;
        }
    }

    // apply: outputs "all" or "DP-1,HDMI-A-1"; transition grow | fade | wipe
    function apply(f, outputs, transition, rgb, colors) {
        applied = f.path;
        const next = Object.assign({}, appliedByMonitor);
        const targets = outputs === "all"
            ? Hyprland.monitors.values.map(m => m.name)
            : String(outputs || "").split(",").map(s => s.trim()).filter(Boolean);
        for (const m of targets) next[m] = f.path;
        appliedByMonitor = next;
        const r = [f.path].concat(recent.filter(x => x !== f.path)).slice(0, 24);
        recent = r;
        Quickshell.execDetached(["bash", Quickshell.shellDir + "/scripts/wallpaper-apply.sh", f.path, outputs,
            Theme.reduceMotion ? "none" : transition, rgb ? "1" : "0", colors === false ? "0" : "1",
            String(Theme.durWallpaper / 1000)]);
    }

    IpcHandler {
        target: "wallpapers"
        function toggle(): void { root.toggle(); }
        function open(): void { IslandState.open("wallpapers", ""); }
        function close(): void { if (IslandState.mode === "wallpapers") IslandState.close(); }
    }
    GlobalShortcut {
        appid: "tide"
        name: "wallpapers"
        description: "Open the wallpaper picker"
        onPressed: root.toggle()
    }
}
