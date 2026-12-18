pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Design tokens from the Dev mode canvas. Values in theme.json override the defaults,
// and the accent follows the wallpaper through pywal (~/.cache/wal/colors.json).
Singleton {
    id: root

    property var cfg: ({})
    property var wal: ({})
    property var roles: ({})

    function opt(key, fallback) {
        return root.cfg[key] !== undefined ? root.cfg[key] : fallback;
    }
    // a colour by name: pywal's (if it's installed) or matugen's from the wallpaper; pywal's
    // colorN names map to matugen's colours so either works
    readonly property var walToRole: ({ color0: "background", color1: "red", color2: "green", color3: "yellow", color4: "blue",
                                         color5: "magenta", color6: "cyan", color7: "foreground", color8: "outline" })
    function walColor(name, fallback) {
        const c = root.wal.colors;
        if (c && c[name]) return c[name];
        if (root.roles[name]) return root.roles[name];
        const r = walToRole[name];
        return r && root.roles[r] ? root.roles[r] : fallback;
    }

    // surface: "glass", "dark" or "tinted" (never light); the island follows it. Tinted is
    // dark and solid, in the wallpaper's own dark surface colours (matugen, colors.css)
    readonly property string surface: opt("surface", "glass")
    readonly property bool tinted: surface === "tinted"
    // the wallpaper's dark surface with a little of its accent mixed in, so it reads as
    // tinted even when the wallpaper is dark or grey
    function tone(role, fallback, mix) {
        if (!tinted) return fallback;
        const base = roles[role] || fallback;
        return Qt.tint(base, Qt.rgba(accent.r, accent.g, accent.b, mix || 0.12));
    }
    // solid fills (dark and tinted); they fade when the wallpaper changes
    property color barFill: tone("surface-low", "#0D0D0F", 0.12)
    property color panelFill: tone("surface", "#0D0D0F", 0.1)
    property color islandFill: tone("surface-lowest", "#000000", 0.08)
    property color tileFill: tone("surface-container", "#18181B", 0.14)
    Behavior on barFill { ColorAnimation { duration: 600 } }
    Behavior on panelFill { ColorAnimation { duration: 600 } }
    Behavior on islandFill { ColorAnimation { duration: 600 } }
    Behavior on tileFill { ColorAnimation { duration: 600 } }
    // drop shadows under surfaces: off (flat) by default; the island can differ
    readonly property bool shadows: opt("shadows", false)
    readonly property bool islandShadow: opt("islandShadow", shadows)
    // the one monitor the shell runs on (Hyprland name)
    readonly property string monitor: opt("monitor", "")

    // type
    // Settings → Appearance → Interface size: Small (1, the design) / Medium / Large.
    // Every size in the shell goes through s() (pointSize through sf()); at Small they
    // return the value untouched, so today's look stays pixel for pixel.
    // Appearance → Interface size: a number, or "auto" (the default): sized to the main
    // screen, as designed from 4K, 90% at 1440p, 80% at 1080p and below (a laptop)
    readonly property var uiScaleSetting: opt("uiScale", "auto")
    readonly property real autoScale: {
        const sc = Quickshell.screens.find(x => x.name === monitor) || Quickshell.screens[0];
        const h = sc ? sc.height : 2160;
        return h >= 2000 ? 1 : h >= 1400 ? 0.9 : 0.8;
    }
    readonly property real uiScale: uiScaleSetting === "auto" ? autoScale : (Number(uiScaleSetting) || 1)
    function s(px) { return uiScale === 1 ? px : Math.round(px * uiScale); }
    function sf(pt) { return pt * uiScale; }
    readonly property string sans: opt("font", "Inter")
    readonly property string mono: opt("monoFont", "JetBrains Mono")

    // text
    readonly property color text: "#F5F5F7"
    readonly property color text2: "#C7C7CC"
    readonly property color muted: "#9A9AA0"
    readonly property color dim: "#7C7C82"
    readonly property color soft: "#E5E5EA"
    readonly property color ink: "#0A0A0B"
    readonly property color red: "#FF453A"

    // accent from the wallpaper
    // "accentFromWallpaper": false keeps the fixed accentFallback (the picker's
    // "Accent across the shell" switch)
    readonly property color accentTarget: opt("accentFromWallpaper", true)
        ? walColor(opt("walAccent", "primary"), opt("accentFallback", "#F2A23C"))
        : opt("accentFallback", "#F2A23C")
    // a new palette crossfades every accent at once (500ms, linear)
    property color accent: accentTarget
    Behavior on accent { ColorAnimation { duration: root.reduceMotion ? 0 : root.durAccent; easing.type: Easing.Linear } }
    readonly property color accentSoft: Qt.rgba(accent.r, accent.g, accent.b, 0.14)
    readonly property color accentLine: Qt.rgba(accent.r, accent.g, accent.b, 0.4)
    readonly property var eq: {
        const names = opt("walEq", ["color2", "color4", "color1", "color7"]);
        const fb = opt("eqFallback", ["#3C8CE0", "#F2A23C", "#F25C5C", "#E6ECF5"]);
        return [0, 1, 2, 3].map(i => walColor(names[i], fb[i]));
    }

    // network arrows: one wallpaper color each ("netDown" / "netUp" in theme.json)
    readonly property color netDown: walColor(opt("netDown", "cyan"), "#3C8CE0")
    readonly property color netUp: walColor(opt("netUp", "magenta"), "#F2A23C")

    // ---- motion and typography sheet ("Tide motion and typography") ----
    // surfaces and status colors
    readonly property color islandBg: islandFill
    readonly property color panelBg: panelFill
    readonly property color critical: "#FF453A"
    readonly property color warning: "#FFB340"
    // three curves; everything that moves uses one of them
    readonly property var spring: [0.2, 0.9, 0.25, 1.15, 1, 1]     // island morphs, anything that grows
    readonly property var standard: [0.2, 0.8, 0.2, 1, 1, 1]       // panels, reveals, hovers
    // the island opening: the spring with less overshoot (the sheet's felt too strong there)
    readonly property var islandSpring: [0.2, 0.9, 0.3, 1.05, 1, 1]
    // timings (ms), divided by Settings → Appearance → Animation speed (1 = the sheet)
    readonly property real motionSpeed: Math.max(0.25, opt("motionSpeed", 1))
    function panelStep(seconds, opening) {
        return Math.min(seconds, 0.032) * motionSpeed * (opening ? 1 : 2);
    }
    readonly property int durMorph: Math.round(300 / motionSpeed)        // island: width, height, radius together
    readonly property int durReveal: Math.round(300 / motionSpeed)       // content fades in + rises 6px ...
    readonly property int delayReveal: Math.round(120 / motionSpeed)     // ... after the shape has started to settle
    readonly property int durHide: Math.round(150 / motionSpeed)         // content fades out before the shape shrinks
    readonly property int durIslandHide: Math.round(90 / motionSpeed)    // island content clears quickly as shape begins morphing
    readonly property int delayIslandReveal: Math.round(65 / motionSpeed) // panel content starts fading in once island clears rest size
    readonly property int durIslandReveal: Math.round(235 / motionSpeed)  // island panel reveal
    readonly property int delayPillReveal: Math.round(65 / motionSpeed)  // pill content returns once shrink approaches rest pill
    readonly property int durPillReveal: Math.round(140 / motionSpeed)    // pill content fade-in
    readonly property int durDrop: Math.round(300 / motionSpeed)         // nominal opening time for panels
    readonly property int durHover: Math.round(180 / motionSpeed)        // hovers and selection
    readonly property int durWallpaper: Math.round(300 / motionSpeed)    // wallpaper change
    readonly property int durAccent: Math.round(500 / motionSpeed)       // accent crossfade
    // Reduced motion (Appearance): morphs and drops become 150ms fades, no hover
    // lifts, loops hold still; the recording dot keeps pulsing (it's a warning)
    // (an animation speed of 0 means the same)
    readonly property bool reduceMotion: opt("reduceMotion", false) || opt("motionSpeed", 1) === 0
    // corner roundness (Appearance, 0–24; 18 = the design): scales the bar, panels and
    // the island; Hyprland's window corners follow (14 at 18)
    readonly property real roundness: opt("roundness", 18)
    readonly property real radiusScale: roundness / 18
    // Optional local AI add-on toggle (used when eve/EveAddon.qml is installed)
    readonly property bool aiEnabled: opt("aiEnabled", false)
    // Appearance → Bar style: "pills" (the design) or "text" (bare text and icons)
    readonly property string barStyle: opt("barStyle", "pills")
    // type scale: [size px, weight, letter spacing px]
    readonly property var type: ({
        h1: [s(22), Font.Bold, sf(-0.22)],
        h2: [s(16), Font.Bold, 0],
        title: [s(15), Font.DemiBold, 0],
        body: [s(13), Font.Normal, 0],
        bodyStrong: [s(13), Font.DemiBold, 0],
        small: [s(12), Font.Normal, 0],
        caption: [s(11.5), Font.Normal, 0],
        mono: [s(12), Font.Normal, 0],
        monoStat: [s(30), Font.Medium, sf(-0.6)]
    })
    // large type tracks tighter: -0.02em from 22px up
    function tracking(px) { return px >= 22 ? -0.02 * px : 0; }

    function white(a) { return Qt.rgba(1, 1, 1, a); }
    function fg(a) { return Qt.rgba(245 / 255, 245 / 255, 247 / 255, a); }

    readonly property int workspaceCount: opt("workspaceCount", 5)
    readonly property string audioApp: opt("audioApp", "pavucontrol")
    readonly property string recordStopCommand: opt("recordStopCommand", "")
    readonly property int updatesEveryMinutes: opt("updatesEveryMinutes", 30)
    // control center output buttons: part of each PipeWire sink's name
    // two outputs to flip between (parts of their names): set, the control center shows
    // them as buttons and the volume pop-up flips between them; not set, it lists every
    // output and input to pick from
    readonly property string speakersSink: opt("speakersSink", "")
    readonly property string headphonesSink: opt("headphonesSink", "")
    readonly property color tile: surface === "glass" ? white(0.08) : tileFill   // the sheet's tile

    // the control center's Dark/Glass/Tinted switch writes "surface" back to theme.json
    function setSurface(v) {
        set("surface", v);
        // Tinted reaches GTK and Qt apps too while they're set to dark (bin/tide-apptint)
        Quickshell.execDetached([Quickshell.env("HOME") + "/.config/Tide/bin/tide-apptint", "follow", v]);
    }
    // write one setting back to theme.json (and apply it now; the file watcher
    // doesn't report our own write)
    property bool cfgValid: true
    function set(key, value) {
        const c = Object.assign({}, root.cfg);
        c[key] = value;
        root.cfg = c;
        if (!cfgValid) {
            console.warn("theme.json: skipping write after parse error");
            return;
        }
        cfgFile.setText(JSON.stringify(c, null, 2) + "\n");
    }

    // CSS "ease" and the island's springy curve
    readonly property var easeCss: standard
    readonly property var easeInOutCss: [0.42, 0, 0.58, 1, 1, 1]
    readonly property var springCss: spring

    function loadCfg(raw) {
        if (!raw || !raw.trim()) { cfgValid = true; return; }
        try {
            const parsed = JSON.parse(raw);
            if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                root.cfg = parsed;
                cfgValid = true;
            } else {
                cfgValid = false;
            }
        } catch (e) {
            cfgValid = false;
            console.warn("theme.json:", e);
        }
    }

    // theme.json and the colours are read at once (blocking, they're tiny), so the bar
    // is built once with the right monitor, look and size instead of being built with
    // the defaults and then rebuilt when the files arrive
    Component.onCompleted: {
        try { loadCfg(cfgFile.text()); } catch (e) {}
        root.roles = parseRoles(rolesFile.text());
    }
    function parseRoles(t) {
        const out = {};
        const re = /--([\w-]+):\s*(#[0-9a-fA-F]{6})/g;
        let m;
        while ((m = re.exec(t || "")) !== null) out[m[1]] = m[2];
        return out;
    }

    FileView {
        id: cfgFile
        path: Quickshell.shellDir + "/../theme.json"
        blockLoading: true
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.loadCfg(text())
        onLoadFailed: err => { if (err === FileViewError.FileNotFound) root.cfgValid = true; }
    }
    FileView {
        path: Quickshell.env("HOME") + "/.cache/wal/colors.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try { root.wal = JSON.parse(text()); } catch (e) { root.wal = {}; }
        }
    }
    // matugen roles (primary, secondary, tertiary, ...) from the wallpaper, in Tide's own
    // file (~/.config/Tide/colors, written by scripts/wallpaper-apply.sh)
    FileView {
        id: rolesFile
        path: Quickshell.env("HOME") + "/.config/Tide/colors/colors.css"
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.roles = root.parseRoles(text())
    }
}
