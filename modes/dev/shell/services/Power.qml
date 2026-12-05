pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import ".."

// Power on a laptop: the battery (level, charging, time left), the power mode
// (power-profiles-daemon: Power saver / Balanced / Performance), the screen's
// brightness (brightnessctl) and low-battery warnings. On a desktop nothing shows.
Singleton {
    id: root

    // ---- battery ----
    readonly property var dev: UPower.displayDevice
    property bool preview: false           // the laptop parts on a desktop (IPC, for trying them)
    readonly property bool hasBattery: preview || (!!dev && dev.ready && dev.isLaptopBattery)
    readonly property real level: dev && dev.ready && dev.isLaptopBattery ? dev.percentage : (preview ? 0.64 : 0)
    readonly property bool charging: !!dev && (dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.PendingCharge)
    readonly property bool full: !!dev && dev.state === UPowerDeviceState.FullyCharged
    // running on the battery (a real one): what the "on battery" options react to
    readonly property bool onBattery: !!dev && dev.ready && dev.isLaptopBattery && dev.state === UPowerDeviceState.Discharging
    function hm(sec) {
        const m = Math.round(sec / 60);
        return m >= 60 ? Math.floor(m / 60) + " h " + (m % 60) + " min" : m + " min";
    }
    readonly property string status: {
        if (!hasBattery) return "";
        if (full) return "Full";
        if (charging) return dev.timeToFull > 0 ? "Charging · full in " + hm(dev.timeToFull) : "Charging";
        return dev && dev.timeToEmpty > 0 ? hm(dev.timeToEmpty) + " left" : (preview ? "3 h 10 min left" : "On battery");
    }

    // ---- power mode ----
    // PowerProfiles is only touched once the daemon owns its name: asking for it earlier
    // starts the daemon over D-Bus, and at boot that start waits for the network, which
    // held the whole shell for the 25 s D-Bus timeout.
    property bool profilesReady: false
    property int profileChecks: 0
    readonly property bool hasProfiles: profilesReady
    function checkProfiles() { if (!profilesReady && !profilesCheck.running) profilesCheck.running = true; }
    Process {
        id: profilesCheck
        running: true
        command: ["sh", "-c", "for n in net.hadess.PowerProfiles org.freedesktop.UPower.PowerProfiles; do busctl --system call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus NameHasOwner s $n 2>/dev/null | grep -q 'b true' && exit 0; done; exit 1"]
        onExited: code => {
            root.profileChecks++;
            root.profilesReady = code === 0;
            if (root.profilesReady || root.profileChecks >= 12) root.follow();
        }
    }
    Timer { interval: 5000; repeat: true; running: !root.profilesReady && root.profileChecks < 12; onTriggered: root.checkProfiles() }
    readonly property string profile: root.profilesReady && PowerProfiles.profile === PowerProfile.PowerSaver ? "saver" : root.profilesReady && PowerProfiles.profile === PowerProfile.Performance ? "performance" : "balanced"
    readonly property bool hasPerformance: root.profilesReady && PowerProfiles.hasPerformanceProfile
    function setProfile(p) {
        if (!root.profilesReady) return;
        PowerProfiles.profile = p === "saver" ? PowerProfile.PowerSaver : p === "performance" ? PowerProfile.Performance : PowerProfile.Balanced;
    }

    // ---- screen brightness (the laptop's own panel) ----
    property bool hasBacklight: false
    property real brightness: 0            // 0..1
    function readBrightness() { if (!bl.running) bl.running = true; }
    Process {
        id: bl
        running: true
        command: ["brightnessctl", "-m", "-c", "backlight", "info"]
        stdout: StdioCollector {
            onStreamFinished: {
                // name,class,current,percent%,max
                const f = text.trim().split("\n")[0].split(",");
                root.hasBacklight = f.length >= 5 && f[1] === "backlight";
                if (root.hasBacklight) root.brightness = parseInt(f[3]) / 100;
            }
        }
    }
    function setBrightness(v) {
        brightness = Math.max(0.02, Math.min(1, v));
        Quickshell.execDetached(["brightnessctl", "-q", "-c", "backlight", "set", Math.round(brightness * 100) + "%"]);
    }
    // keys and other apps change it too
    Timer { interval: 5000; repeat: true; running: root.hasBacklight; onTriggered: root.readBrightness() }

    // ---- on battery (Settings → Power): Power saver, and the battery's idle times ----
    readonly property bool saverOnBattery: Theme.opt("powerSaverOnBattery", true)
    readonly property bool saverAtWarning: Theme.opt("powerSaverAtWarning", true)
    readonly property bool batteryIdle: Theme.opt("idleOnBattery", true)
    readonly property var batteryTimings: Theme.opt("idleBattery", { dim: 2, lock: 5, dpms: 5, suspend: 15 })
    // what to go back to when the charger comes back (kept across shell restarts)
    property var saved: ({})
    property bool savedLoaded: false
    FileView {
        id: savedFile
        path: Quickshell.env("HOME") + "/.local/state/tide/power.json"
        printErrors: false
        onLoaded: {
            try { root.saved = JSON.parse(text()) || {}; } catch (e) { root.saved = {}; }
            // a file saved before Idle had read its times holds all zeros ("Never"):
            // dropped, not restored
            if (root.saved.idle && Object.keys(root.saved.idle).every(k => !root.saved.idle[k])) delete root.saved.idle;
            root.savedLoaded = true; root.follow();
        }
        onLoadFailed: { root.savedLoaded = true; root.follow(); }
    }
    function save(d) { saved = d; savedFile.setText(JSON.stringify(d, null, 2)); }
    onOnBatteryChanged: follow()
    onProfilesReadyChanged: follow()
    // also when the battery is first ready (booting on the charger with "on battery"
    // left in the file) and once Idle has read its times
    readonly property bool batteryReady: !!dev && dev.ready && dev.isLaptopBattery
    onBatteryReadyChanged: follow()
    Connections { target: Idle; function onLoadedChanged() { root.follow(); } }
    function follow() {
        if (!savedLoaded || !Idle.loaded || !batteryReady) return;
        const d = Object.assign({}, saved);
        let changed = false;
        if (onBattery) {
            if (!d.battery) {
                d.battery = true;
                if (batteryIdle) { d.idle = Idle.timings; Idle.setAll(batteryTimings); }
                changed = true;
            }
            if (saverOnBattery && hasProfiles && !d.profileApplied) {
                if (profile !== "saver") { d.profile = profile; setProfile("saver"); }
                d.profileApplied = true;
                changed = true;
            }
            if (changed) save(d);
        } else if (d.battery) {
            if (d.idle) { Idle.setAll(d.idle); delete d.idle; changed = true; }
            if (d.profile) {
                if (hasProfiles) {
                    if (profile === "saver") setProfile(d.profile);
                    delete d.profile;
                    delete d.profileApplied;
                    changed = true;
                } else if (profileChecks >= 12) {
                    delete d.profile;
                    delete d.profileApplied;
                    changed = true;
                }
            } else if (d.profileApplied) {
                delete d.profileApplied;
                changed = true;
            }
            if (!d.idle && !d.profile) save({});
            else if (changed) save(d);
        }
    }
    // on battery with the battery's idle times in use: Settings → Apps edits those, so
    // the plugged-in times (kept in "saved") come back unchanged on plug-in
    readonly property bool batteryIdleActive: onBattery && !!saved.battery && !!saved.idle && batteryIdle
    function setIdle(key, minutes) {
        if (batteryIdleActive) setBatteryTiming(key, minutes);
        else Idle.set(key, minutes);
    }
    // a new battery idle time while on battery: used right away
    function setBatteryTiming(key, minutes) {
        const t = Object.assign({}, batteryTimings);
        t[key] = minutes;
        Theme.set("idleBattery", t);
        if (onBattery && saved.battery && batteryIdle) Idle.setAll(t);
    }

    // ---- charge limit (where the battery has one): bin/tide-power ----
    property bool chargeLimitSupported: false
    property int chargeLimit: 100
    readonly property string powerTool: Quickshell.env("HOME") + "/.config/Tide/bin/tide-power"
    Process {
        id: limitProc
        running: true
        command: [root.powerTool, "charge-limit"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text);
                    if (d.supported !== undefined) { root.chargeLimitSupported = d.supported; root.chargeLimit = d.limit; root.chargeLimitWritable = !!d.writable; }
                    if (d.note) Quickshell.execDetached(["notify-send", "-a", "Tide", "--", "Charge limit", d.note]);
                    else if (d.error) Quickshell.execDetached(["notify-send", "-a", "Tide", "--", "Charge limit", d.error]);
                } catch (e) {}
            }
        }
        // the password window has to be seen: Settings steps aside while it's asked
        onExited: if (root.limitAside) { root.limitAside = false; IslandState.stepBack(); }
    }
    property bool chargeLimitWritable: false
    property bool limitAside: false
    // the battery forgets the limit at every start: set the kept one again at login
    Component.onCompleted: Quickshell.execDetached([powerTool, "apply"])
    function setChargeLimit(pct) {
        if (limitProc.running) return;
        // only the first change asks for the password (then Settings steps aside for it)
        if (!chargeLimitWritable) { limitAside = true; IslandState.stepAside(); }
        limitProc.command = [powerTool, "charge-limit", String(pct)];
        limitProc.running = true;
    }

    // ---- low battery: a warning at the level in Settings → Power, and again at 5% ----
    readonly property int warnAt: Theme.opt("batteryWarn", 20)
    property int warned: 101               // the lowest level warned about this discharge
    onLevelChanged: {
        if (!hasBattery || preview) return;
        const pct = Math.round(level * 100);
        if (charging || full) { warned = 101; return; }
        if (warnAt > 0 && pct <= warnAt && warned > warnAt) {
            warned = warnAt;
            const saver = saverAtWarning && hasProfiles && profile !== "saver";
            if (saver) {
                // remembered like "Power saver on battery" does, so plugging in brings it back
                const d = Object.assign({}, saved);
                if (!d.profile) d.profile = profile;
                d.battery = true;
                save(d);
                setProfile("saver");
            }
            Quickshell.execDetached(["notify-send", "-a", "Tide", "-i", "battery-low", "Battery low", pct + "% left. Plug in soon." + (saver ? " Switched to Power saver." : "")]);
        } else if (pct <= 5 && warned > 5) {
            warned = 5;
            Quickshell.execDetached(["notify-send", "-a", "Tide", "-u", "critical", "-i", "battery-caution", "Battery almost empty", pct + "% left. Plug in now."]);
        }
    }
    onChargingChanged: if (charging) warned = 101

    IpcHandler {
        target: "power"
        function state(): string { return JSON.stringify({ onBattery: root.onBattery, saved: root.saved, chargeLimit: root.chargeLimitSupported ? root.chargeLimit : null, battery: root.hasBattery, level: Math.round(root.level * 100), status: root.status, profiles: root.hasProfiles, profile: root.profile, backlight: root.hasBacklight, brightness: Math.round(root.brightness * 100) }); }
        function preview(on: bool): void { root.preview = on; }
    }
}
