import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Bluetooth
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import "../components/Icons.js" as Icons
import ".."
import "../components"
import "../services"

// The control center: drops down from the right corner when the control cluster is
// clicked. 384px wide, at most 830px tall (then it scrolls, no scrollbar), radius 24,
// padding 14, sections 10px apart. Escape or a click outside closes it.
Item {
    id: cc
    property bool open: false
    signal closeRequested()

    width: Theme.s(384)
    height: Math.min(col.implicitHeight + Theme.s(28), maxHeight)
    // the panel may grow down to 12px above the screen's bottom edge
    property real maxHeight: Theme.s(10000)
    // One spring for the entire panel, anchored at the control cluster.
    // Reversing mid-flight keeps both the current pose and its velocity.
    visible: open || reveal.position > 0
    enabled: open
    opacity: reveal.position
    transformOrigin: Item.TopRight
    scale: reveal.panelScale
    transform: Translate { y: reveal.offsetY }
    PanelReveal { id: reveal; open: cc.open }
    focus: open
    Keys.onEscapePressed: cc.closeRequested()

    onOpenChanged: {
        if (open) {
            expand = "";
            netProc.running = true;
            wifiProc.running = true;
            savedProc.running = true;
            cc.refreshMonBrightness();
            pwFor = ""; pwError = ""; optsFor = ""; wifiError = ""; btOptsFor = ""; btConnectError = "";
            forceActiveFocus();
        } else {
            btConnectDelay.stop();
            btRetryTimer.stop();
            wifiError = "";
            btConnectError = "";
        }
        Notifications.markSeen();
    }

    property string expand: ""          // "" | "net" | "bt" | "out" | "in" | "movie"
    onExpandChanged: {
        if (expand !== "bt") btOptsFor = "";
        if (expand === "net") {
            netProc.running = true;
            savedProc.running = true;
            cc.rescanWifi();
        } else {
            pwFor = ""; pwError = ""; optsFor = ""; wifiError = "";
        }
    }

    // ---------- helpers ----------
    readonly property string onBg: Theme.accent
    // capture: close first, then the shared Capture service runs it
    function capture(fn) { cc.closeRequested(); fn(); }

    // ---------- network (nmcli) ----------
    property string ethDevice: ""
    property string ethState: ""        // connected | disconnected | unavailable
    property string wifiDevice: ""
    property string ssid: ""
    property var wifiRows: []
    property bool wifiScanning: false
    property bool wifiRefreshPending: false
    property string _wifiSig: ""

    function nmSplit(line) {
        // nmcli -t escapes ':' inside values as '\:'
        const out = [];
        let cur = "";
        for (let i = 0; i < line.length; i++) {
            const c = line[i];
            if (c === "\\" && i + 1 < line.length) { cur += line[++i]; continue; }
            if (c === ":") { out.push(cur); cur = ""; continue; }
            cur += c;
        }
        out.push(cur);
        return out;
    }
    Process {
        id: netProc
        command: ["nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device"]
        stdout: StdioCollector {
            onStreamFinished: {
                let eth = "", ethSt = "", wdev = "", wssid = "";
                for (const l of text.split("\n")) {
                    const f = cc.nmSplit(l);
                    if (f[1] === "ethernet" && (eth === "" || f[2] === "connected")) { eth = f[0]; ethSt = f[2]; }
                    if (f[1] === "wifi") { wdev = f[0]; if (f[2] === "connected") wssid = f[3]; }
                }
                cc.ethDevice = eth; cc.ethState = ethSt; cc.wifiDevice = wdev; cc.ssid = wssid;
            }
        }
    }
    Process {
        id: wifiProc
        command: ["nmcli", "-t", "-f", "IN-USE,SSID,SECURITY,SIGNAL", "device", "wifi", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (cc.pwFor !== "" || cc.pwBusy) {
                    cc.wifiRefreshPending = true;
                    return;
                }
                // a network is listed once per access point: one row each, connected if
                // any of its access points is the one in use, keeping the strongest signal
                const seen = {}, rows = [];
                for (const l of text.split("\n")) {
                    const f = cc.nmSplit(l);
                    if (!f[1]) continue;
                    const sig = Math.max(0, Math.min(100, parseInt(f[3], 10) || 0));
                    if (seen[f[1]]) {
                        if (f[0] === "*") seen[f[1]].inUse = true;
                        if (sig > seen[f[1]].signal) seen[f[1]].signal = sig;
                        if (!seen[f[1]].secure && (f[2] || "") !== "" && f[2] !== "--") {
                            seen[f[1]].security = f[2] || "";
                            seen[f[1]].secure = true;
                        }
                        continue;
                    }
                    seen[f[1]] = {
                        name: f[1],
                        inUse: f[0] === "*",
                        security: f[2] || "",
                        secure: (f[2] || "") !== "" && f[2] !== "--",
                        signal: sig
                    };
                    rows.push(seen[f[1]]);
                }
                rows.sort((a, b) => {
                    if (a.inUse !== b.inUse) return b.inUse - a.inUse;
                    const aSaved = Boolean(cc.savedWifi[a.name]);
                    const bSaved = Boolean(cc.savedWifi[b.name]);
                    if (aSaved !== bSaved) return bSaved - aSaved;
                    if (a.signal !== b.signal) return b.signal - a.signal;
                    return a.name.localeCompare(b.name);
                });
                const sigStr = rows.map(r => r.name + "|" + (r.inUse ? 1 : 0) + "|" + r.security + "|" + Math.round(r.signal / 10)).join("\n");
                if (sigStr === cc._wifiSig) return;
                cc._wifiSig = sigStr;
                const prevY = wifiFlick.contentY;
                cc.wifiRows = rows;
                const maxY = Math.max(0, wifiFlick.contentHeight - wifiFlick.height);
                wifiFlick.contentY = Math.max(0, Math.min(prevY, maxY));
            }
        }
    }
    Process {
        id: wifiRescanProc
        command: ["nmcli", "device", "wifi", "rescan"]
        onRunningChanged: cc.wifiScanning = running
        onExited: {
            if (!wifiProc.running) wifiProc.running = true;
        }
    }
    function rescanWifi() {
        if (cc.wifiDevice !== "" && !wifiRescanProc.running) wifiRescanProc.running = true;
        if (!wifiProc.running) wifiProc.running = true;
    }
    Timer { interval: 5000; repeat: true; running: cc.open; onTriggered: netProc.running = true }
    Timer {
        id: wifiListTimer
        interval: 4000
        repeat: true
        running: cc.open && cc.expand === "net" && cc.wifiDevice !== ""
        onTriggered: if (!wifiProc.running) wifiProc.running = true
    }
    Timer {
        id: wifiRescanTimer
        interval: 10000
        repeat: true
        running: cc.open && cc.expand === "net" && cc.wifiDevice !== ""
        onTriggered: if (!wifiRescanProc.running) wifiRescanProc.running = true
    }
    // Wi-Fi networks with a saved profile connect with one click; a secured one without
    // opens the password box under its row (scripts/wifi-connect.sh)
    property var savedWifi: ({})
    onSavedWifiChanged: {
        cc._wifiSig = "";
        if (cc.open && cc.expand === "net" && !wifiProc.running) wifiProc.running = true;
    }
    Process {
        id: savedProc
        // Map SSID -> most recently used saved profile name (ignoring timestamp=0 drafts)
        command: ["python3", "-I", "-c",
            "import json, subprocess\n" +
            "def split_nm(line):\n" +
            "    out, cur, i = [], '', 0\n" +
            "    while i < len(line):\n" +
            "        c = line[i]\n" +
            "        if c == '\\\\' and i + 1 < len(line):\n" +
            "            i += 1; cur += line[i]\n" +
            "        elif c == ':':\n" +
            "            out.append(cur); cur = ''\n" +
            "        else:\n" +
            "            cur += c\n" +
            "        i += 1\n" +
            "    out.append(cur)\n" +
            "    return out\n" +
            "r = subprocess.run(['nmcli', '-t', '-f', 'NAME,TYPE,TIMESTAMP', 'connection', 'show'], capture_output=True, text=True)\n" +
            "best = {}\n" +
            "for line in (r.stdout or '').splitlines():\n" +
            "    f = split_nm(line)\n" +
            "    if len(f) < 3 or f[1] != '802-11-wireless' or not f[2] or f[2] == '0':\n" +
            "        continue\n" +
            "    try: ts = int(f[2])\n" +
            "    except ValueError: continue\n" +
            "    sr = subprocess.run(['nmcli', '-g', '802-11-wireless.ssid', 'connection', 'show', 'id', f[0]], capture_output=True, text=True)\n" +
            "    ssid = (sr.stdout or '').strip()\n" +
            "    if ssid and (ssid not in best or ts > best[ssid][0]):\n" +
            "        best[ssid] = (ts, f[0])\n" +
            "print(json.dumps({k: v[1] for k, v in best.items()}))\n"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                let s = {};
                try {
                    const parsed = JSON.parse((text || "{}").trim());
                    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) s = parsed;
                } catch (e) {}
                cc.savedWifi = s;
            }
        }
    }
    property string pwFor: ""           // the network whose password box is open
    onPwForChanged: {
        if (pwFor === "" && wifiRefreshPending) {
            wifiRefreshPending = false;
            if (!wifiProc.running) wifiProc.running = true;
        }
    }
    property string pwError: ""
    property bool pwBusy: false
    property string wifiConnecting: ""
    property string wifiError: ""
    property var _pendingConnect: null
    // the connected network: a click shows Disconnect and Forget under it
    property string optsFor: ""
    Timer {
        id: wifiFollowUp
        interval: 1200
        onTriggered: {
            cc._wifiSig = "";
            if (!netProc.running) netProc.running = true;
            if (!wifiProc.running) wifiProc.running = true;
            if (!savedProc.running) savedProc.running = true;
            Net.refresh();
        }
    }
    function pickWifi(row) {
        if (wifiAct.running || cc.wifiConnecting === row.name) return;
        cc.wifiError = "";
        if (row.inUse) { pwFor = ""; optsFor = optsFor === row.name ? "" : row.name; return; }
        optsFor = "";
        const savedProfile = savedWifi[row.name] || "";
        if (row.secure && !savedProfile) {
            pwError = "";
            pwFor = pwFor === row.name ? "" : row.name;
            return;
        }
        if (savedProfile !== "") {
            const args = ["--wait", "25", "connection", "up", "id", savedProfile].concat(cc.wifiDevice ? ["ifname", cc.wifiDevice] : []);
            connectTo(args, row.name, row);
        } else {
            const args = ["--wait", "25", "device", "wifi", "connect", row.name].concat(cc.wifiDevice ? ["ifname", cc.wifiDevice] : []);
            connectTo(args, row.name, row);
        }
    }
    Process {
        id: joinProc
        property string pw: ""
        stdinEnabled: true
        onStarted: { write(pw + "\n"); pw = ""; }
        stdout: StdioCollector { id: joinOut }
        onExited: code => {
            cc.pwBusy = false;
            cc._wifiSig = "";
            netProc.running = true; wifiProc.running = true; savedProc.running = true;
            Net.refresh();
            wifiFollowUp.restart();
            if (code === 0) { cc.pwFor = ""; cc.pwError = ""; cc.wifiError = ""; }
            else cc.pwError = joinOut.text.trim() || "Couldn't connect";
        }
    }
    Process {
        id: wifiAct
        onExited: {
            cc.optsFor = "";
            cc.wifiConnecting = "";
            cc.wifiError = "";
            cc._wifiSig = "";
            netProc.running = true; wifiProc.running = true; savedProc.running = true;
            Net.refresh();
            wifiFollowUp.restart();
        }
    }
    function disconnectWifi() {
        if (!cc.wifiDevice) return;
        wifiAct.command = ["nmcli", "device", "disconnect", cc.wifiDevice];
        wifiAct.running = true;
    }
    // forget: the profile the Wi-Fi is using goes (its saved password with it)
    function forgetWifi() {
        if (!cc.wifiDevice) return;
        wifiAct.command = ["sh", "-c", "c=$(nmcli -g GENERAL.CONNECTION device show \"$1\") && [ -n \"$c\" ] && nmcli connection delete id \"$c\"", "sh", cc.wifiDevice];
        wifiAct.running = true;
    }
    function joinWifi(row, password) {
        if (joinProc.running || !password) return;
        pwBusy = true; pwError = "";
        joinProc.pw = password;
        joinProc.command = ["bash", Quickshell.shellDir + "/scripts/wifi-connect.sh", cc.wifiDevice, row.name, row.security];
        joinProc.running = true;
    }
    Process {
        id: connectProc
        property string label: ""
        property var row: null
        stdout: StdioCollector { id: connectOut }
        stderr: StdioCollector { id: connectErr }
        onExited: (code, status) => {
            const label = connectProc.label;
            const row = connectProc.row;
            const errText = (connectErr.text.trim() || connectOut.text.trim());
            if (cc._pendingConnect) {
                const p = cc._pendingConnect;
                cc._pendingConnect = null;
                cc.connectTo(p.args, p.label, p.row);
                return;
            }
            cc.wifiConnecting = "";
            cc._wifiSig = "";
            if (!netProc.running) netProc.running = true;
            if (!wifiProc.running) wifiProc.running = true;
            if (!savedProc.running) savedProc.running = true;
            Net.refresh();
            wifiFollowUp.restart();
            if (code !== 0) {
                if (row && row.secure && /secret|password|auth|psk|key/i.test(errText)) {
                    cc.pwError = "Password required";
                    cc.pwFor = row.name;
                } else {
                    const firstErr = errText ? errText.replace(/^Error:\s*/i, "").split("\n")[0] : "";
                    cc.wifiError = "Couldn't connect to " + label + (firstErr ? ": " + firstErr : "");
                    Quickshell.execDetached(["notify-send", "-a", "Network", "--", "Couldn't connect", label + " needs a password or is out of range."]);
                }
            }
        }
    }
    function connectTo(args, label, row) {
        if (connectProc.running) {
            if (connectProc.label === label) return;
            cc._pendingConnect = { args: args, label: label, row: row || null };
            connectProc.running = false;
            return;
        }
        cc.wifiError = "";
        cc.wifiConnecting = label;
        connectProc.label = label;
        connectProc.row = row || null;
        connectProc.command = ["nmcli"].concat(args);
        connectProc.running = true;
    }

    readonly property string netName: Net.kind === "wifi" ? "Wi-Fi" : Net.kind === "ethernet" ? "Ethernet" : "Offline"
    readonly property string netSub: Net.kind === "ethernet" ? "Connected" : Net.kind === "wifi" ? "Connected · " + cc.ssid : "Not connected"
    readonly property string ethSub: ethState === "connected" ? "Connected · Wired" : ethState === "unavailable" ? "Unplugged" : "Cable plugged in"

    // ---------- bluetooth ----------
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool btOn: adapter ? adapter.enabled : false
    readonly property var btDevices: adapter ? adapter.devices.values.filter(d => d.paired || d.connected) : []
    readonly property int btConnected: btDevices.filter(d => d.connected).length
    readonly property string btSub: btOn ? "On · " + btConnected + (btConnected === 1 ? " device" : " devices") : "Off"
    // Pause discovery while connecting so BlueZ inquiry/LE scans don't block BR/EDR paging
    readonly property bool btSearch: open && expand === "bt" && btOn && btConnectingAddr === ""
    property var btScanAdapter: null
    property string btConnectingAddr: ""
    property var btConnectingDev: null
    property string btConnectError: ""
    property int btConnectAttempt: 0
    onBtOnChanged: {
        if (!btOn) {
            btConnectDelay.stop();
            btRetryTimer.stop();
            btConnectingAddr = "";
            btConnectingDev = null;
            btConnectAttempt = 0;
            btConnectError = "";
        }
    }
    function syncBtDiscovery() {
        if (btScanAdapter && (!btSearch || btScanAdapter !== adapter)) {
            btScanAdapter.discovering = false;
            btScanAdapter = null;
        }
        if (btSearch && adapter && btScanAdapter !== adapter) {
            adapter.discovering = true;
            btScanAdapter = adapter;
        }
    }
    onBtSearchChanged: syncBtDiscovery()
    onAdapterChanged: syncBtDiscovery()
    Component.onDestruction: {
        if (btScanAdapter) {
            btScanAdapter.discovering = false;
            btScanAdapter = null;
        }
    }
    function btLabel(d) {
        if (!d) return "";
        if (d.deviceName) return d.deviceName;
        const n = (d.name || "").trim();
        const a = (d.address || "").replace(/[:-]/g, "").toUpperCase();
        return n && n.replace(/[:-]/g, "").toUpperCase() !== a ? n : "";
    }
    // nearby devices that aren't paired yet (named ones: unnamed MAC-only beacons are skipped)
    readonly property var btNearby: adapter ? adapter.devices.values.filter(d => !d.paired && !d.connected && cc.btLabel(d) !== "") : []
    // pair, trust (so it reconnects by itself later), then connect
    property var btAsked: ({})          // addresses paired from here
    property string btFailed: ""        // the last device that didn't pair
    property string btOptsFor: ""       // address whose Connect/Disconnect + Forget row is open
    // a device asking for a code (services/BtAgent.qml): the Bluetooth list opens to it
    Connections {
        target: BtAgent
        function onAsked() {
            if (!cc.open) IslandState.controlCenterRequested();
            cc.expand = "bt";
        }
    }
    function btPair(d) {
        if (d.pairing) { d.cancelPair(); return; }
        btFailed = "";
        btAsked[d.address] = true;
        d.pair();
    }
    function btForget(d) {
        if (!d) return;
        btOptsFor = "";
        delete btAsked[d.address];
        btFailed = "";
        btConnectError = "";
        if (btConnectingAddr === d.address) {
            btConnectDelay.stop();
            btRetryTimer.stop();
            btConnectingAddr = "";
            btConnectingDev = null;
            btConnectAttempt = 0;
        }
        d.forget();
    }
    function btConnect(d) {
        if (!d || !d.address || d.connected) return;
        if (btConnectingAddr === d.address && (btConnectProc.running || btConnectDelay.running || btRetryTimer.running)) return;
        btConnectDelay.stop();
        btRetryTimer.stop();
        btOptsFor = "";
        btFailed = "";
        btConnectError = "";
        if (d.blocked) d.blocked = false;
        if (!d.trusted) d.trusted = true;
        const wasScanning = !!(adapter && adapter.discovering);
        btConnectingDev = d;
        btConnectingAddr = d.address;
        btConnectAttempt = 1;
        btConnectDelay.interval = wasScanning ? 350 : 50;
        btConnectDelay.restart();
    }
    Timer {
        id: btConnectDelay
        interval: 350
        onTriggered: {
            if (!cc.btConnectingAddr || !cc.btOn) return;
            if (cc.btConnectingDev && cc.btConnectingDev.connected) {
                cc.btConnectingAddr = "";
                cc.btConnectingDev = null;
                cc.btConnectAttempt = 0;
                return;
            }
            btConnectProc.command = ["timeout", "12", "bluetoothctl", "connect", cc.btConnectingAddr];
            btConnectProc.running = true;
        }
    }
    Timer {
        id: btRetryTimer
        interval: 700
        onTriggered: {
            if (!cc.btConnectingAddr || !cc.btOn) return;
            if (cc.btConnectingDev && cc.btConnectingDev.connected) {
                cc.btConnectingAddr = "";
                cc.btConnectingDev = null;
                cc.btConnectAttempt = 0;
                return;
            }
            cc.btConnectAttempt++;
            btConnectProc.command = ["timeout", "12", "bluetoothctl", "connect", cc.btConnectingAddr];
            btConnectProc.running = true;
        }
    }
    Process {
        id: btConnectProc
        onExited: code => {
            const dev = cc.btConnectingDev;
            const addr = cc.btConnectingAddr;
            if (code === 0 || (dev && dev.connected)) {
                cc.btConnectingAddr = "";
                cc.btConnectingDev = null;
                cc.btConnectAttempt = 0;
                cc.btConnectError = "";
            } else if (cc.btConnectAttempt < 2 && cc.btOn && dev && addr !== "") {
                btRetryTimer.restart();
            } else {
                cc.btConnectError = dev ? (dev.name || dev.deviceName || addr) : addr;
                cc.btConnectingAddr = "";
                cc.btConnectingDev = null;
                cc.btConnectAttempt = 0;
            }
        }
    }
    Instantiator {
        model: cc.adapter ? cc.adapter.devices : null
        delegate: Connections {
            required property var modelData
            target: modelData
            function onConnectedChanged() {
                if (modelData.connected && cc.btConnectingAddr === modelData.address) {
                    btConnectDelay.stop();
                    btRetryTimer.stop();
                    cc.btConnectingAddr = "";
                    cc.btConnectingDev = null;
                    cc.btConnectAttempt = 0;
                    cc.btConnectError = "";
                }
            }
            function onPairedChanged() {
                if (!modelData.paired) return;
                if (BtAgent.ask && BtAgent.ask.kind === "display") BtAgent.ask = null;
                if (!cc.btAsked[modelData.address]) return;
                delete cc.btAsked[modelData.address];
                cc.btFailed = "";
                modelData.trusted = true;
                modelData.connect();
            }
            // pairing ended without pairing: say so (instead of nothing happening)
            function onPairingChanged() {
                if (modelData.pairing || modelData.paired || !cc.btAsked[modelData.address]) return;
                delete cc.btAsked[modelData.address];
                cc.btFailed = modelData.name || modelData.deviceName;
                if (BtAgent.ask) BtAgent.ask = null;
            }
        }
    }
    function btIcon(d) {
        const i = d.icon || "";
        if (i.indexOf("headset") >= 0 || i.indexOf("headphone") >= 0) return Icons.headset;
        if (i.indexOf("mouse") >= 0) return Icons.mouse;
        if (i.indexOf("gaming") >= 0 || i.indexOf("joystick") >= 0) return Icons.controller;
        if (i.indexOf("phone") >= 0) return Icons.phone;
        if (i.indexOf("microphone") >= 0) return Icons.mic;
        return Icons.bluetooth;
    }
    function btBattery(d) {
        if (!d) return -1;
        if (d.batteryAvailable) return Math.round(d.battery * 100);
        const addr = (d.address || "").toLowerCase();
        const addrFlat = addr.replace(/[:-]/g, "");
        const name = (d.name || d.deviceName || "").toLowerCase().trim();
        const devs = Peripherals.devices || [];
        for (let i = 0; i < devs.length; i++) {
            const p = devs[i];
            if (p.percent === undefined || p.percent === null) continue;
            const pid = (p.id || "").toLowerCase();
            const pidFlat = pid.replace(/[:-]/g, "");
            if (addr !== "" && (pid.indexOf(addr) >= 0 || (addrFlat !== "" && pidFlat.indexOf(addrFlat) >= 0))) {
                return Math.round(p.percent);
            }
            const pm = (p.model || "").toLowerCase().trim();
            if (name !== "" && pm !== "" && (pm.indexOf(name) >= 0 || name.indexOf(pm) >= 0)) {
                return Math.round(p.percent);
            }
        }
        return -1;
    }

    // ---------- stay awake: services/Idle.qml (shared with Settings) ----------

    // ---------- sound ----------
    // (sinks and volume live in services/Audio.qml, shared with the volume pop-up)

    // ---------- monitor brightness (DDC/CI via ddcutil) ----------
    // adjusts all connected DDC/CI monitors together over their I2C buses
    property var monDisplays: []            // [{ bus, cur, max }]
    readonly property bool monOk: monDisplays.length > 0
    property int monBrightness: 50          // 0..100
    property bool monPending: false
    property bool monReprobe: false
    property int monGen: 0
    property int _monProbeGen: 0
    function refreshMonBrightness() {
        if (monProbeProc.running || monSetProc.running || monDebounce.running || monPending) return;
        _monProbeGen = monGen;
        monProbeProc.running = true;
    }
    function setMonBrightness(v) {
        monBrightness = Math.max(0, Math.min(100, v));
        monGen++;
        monDebounce.restart();
    }
    function applyMonBrightness() {
        if (!monOk) return;
        if (monSetProc.running) { monPending = true; return; }
        const args = ["bash", Quickshell.shellDir + "/scripts/monitor-brightness.sh", "set", String(monBrightness)];
        for (const d of monDisplays) args.push(d.bus + ":" + (d.max || 100));
        monSetProc.command = args;
        monSetProc.running = true;
    }
    Timer {
        id: monDebounce
        interval: 120
        onTriggered: cc.applyMonBrightness()
    }
    Process {
        id: monProbeProc
        running: true
        command: ["bash", Quickshell.shellDir + "/scripts/monitor-brightness.sh", "probe"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text.trim() || "{}");
                    const list = Array.isArray(data.displays) ? data.displays : [];
                    cc.monDisplays = list;
                    if (list.length > 0 && cc._monProbeGen === cc.monGen && !monDebounce.running && !monSetProc.running && !cc.monPending) {
                        const b = Number(data.brightness);
                        if (!isNaN(b)) cc.monBrightness = Math.max(0, Math.min(100, Math.round(b)));
                    }
                } catch (e) {}
            }
        }
    }
    Process {
        id: monSetProc
        onExited: code => {
            if (cc.monPending) {
                cc.monPending = false;
                cc.applyMonBrightness();
                return;
            }
            if (code !== 0 && !cc.monReprobe) {
                cc.monReprobe = true;
                cc.refreshMonBrightness();
            } else if (code === 0) {
                cc.monReprobe = false;
            }
        }
    }

    // ---------- media ----------
    readonly property var player: {
        const ps = Mpris.players.values;
        return ps.find(p => p.isPlaying) || ps[0] || null;
    }
    readonly property bool playing: player !== null && player.isPlaying
    Timer {
        interval: 1000; repeat: true
        running: cc.open && cc.playing
        onTriggered: if (cc.player) cc.player.positionChanged()
    }
    function mmss(s) {
        s = Math.max(0, Math.floor(s));
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    // ---------- the panel ----------
    Surface { anchors.fill: parent; kind: "panel"; radius: Theme.s(24) }

    // swallow clicks on the panel so they don't reach the outside-click catcher
    MouseArea { anchors.fill: parent }

    // taller than the screen (a laptop): it stops above the bottom edge and scrolls
    Flickable {
        id: scroller
        anchors.fill: parent
        contentHeight: col.implicitHeight + Theme.s(28)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
    ColumnLayout {
        id: col
        x: Theme.s(14); y: Theme.s(14)
        width: cc.width - Theme.s(28)
        spacing: Theme.s(10)

        // ===== header =====
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.s(4)
            Layout.rightMargin: Theme.s(2)
            T { text: "Control center"; px: Theme.type.h2[0]; weight: Theme.type.h2[1]; color: Theme.text; Layout.fillWidth: true }
            HoverButton {
                implicitWidth: Theme.s(30); implicitHeight: Theme.s(30)
                onClicked: IslandState.openSettings("")
                Icon { anchors.centerIn: parent; path: Icons.sliders; color: Theme.text2 }
            }
        }

        // ===== quick tiles =====
        GridLayout {
            Layout.fillWidth: true
            columns: (Addons.hasMovie && Quickshell.screens.length > 1) ? 2 : 3
            columnSpacing: Theme.s(8)
            rowSpacing: Theme.s(8)
            uniformCellWidths: true

            QuickTile {
                title: cc.netName
                sub: cc.netSub
                icon: Net.kind === "wifi" ? Icons.wifiArcs : Icons.ethernet
                on: Net.kind !== "none"
                chevron: cc.expand === "net" ? Icons.chevronUp : Icons.chevronDown
                expanded: cc.expand === "net"
                onClicked: cc.expand = cc.expand === "net" ? "" : "net"
            }
            QuickTile {
                title: "Bluetooth"
                sub: cc.btSub
                icon: Icons.bluetooth
                on: cc.btOn
                chevron: cc.expand === "bt" ? Icons.chevronUp : Icons.chevronDown
                expanded: cc.expand === "bt"
                onClicked: cc.expand = cc.expand === "bt" ? "" : "bt"
            }
            QuickTile {
                title: "Stay awake"
                sub: Idle.awake ? "Screen stays on" : "Off"
                icon: Icons.cup
                on: Idle.awake
                onClicked: Idle.awake = !Idle.awake
            }
            QuickTile {
                visible: Addons.hasMovie && Quickshell.screens.length > 1
                title: "Movie"
                sub: !Addons.movie ? ""
                     : Addons.movie.active
                       ? (Addons.movie.sleepActive ? Addons.movie.keepScreen + " · " + Addons.movie.sleepLabel : Addons.movie.keepScreen + " lit")
                       : (Addons.movie.sleepActive ? "Sleep in " + Addons.movie.sleepLabel : "Black out other screens")
                icon: Icons.film
                on: !!Addons.movie && (Addons.movie.active || Addons.movie.sleepActive)
                chevron: cc.expand === "movie" ? Icons.chevronUp : Icons.chevronDown
                expanded: cc.expand === "movie"
                splitChevron: true
                onChevronClicked: cc.expand = cc.expand === "movie" ? "" : "movie"
                onClicked: {
                    if (!Addons.movie) return;
                    if (Addons.movie.active) {
                        Addons.movie.stop();
                    } else {
                        cc.closeRequested();
                        Addons.movie.start();
                    }
                }
            }
        }

        // ===== network list =====
        Fold {
            expanded: cc.expand === "net"
            Card {
                padding: Theme.s(8)
                spacing: Theme.s(2)

                ListRow {
                    rowHeight: Theme.s(46)
                    icon: Icons.ethernet
                    title: "Ethernet"
                    sub: cc.wifiConnecting === "Ethernet" ? "Connecting…" : cc.ethSub
                    trailing: cc.ethState === "connected" ? Icons.check : ""
                    trailingStroke: 2.2
                    trailingColor: Theme.text
                    onClicked: if (cc.ethDevice) cc.connectTo(["device", "connect", cc.ethDevice], "Ethernet")
                }
                RowLayout {
                    Layout.fillWidth: true
                    SectionLabel {
                        Layout.fillWidth: true
                        text: cc.wifiScanning ? "Wi-Fi networks · scanning…" : "Wi-Fi networks"
                    }
                    HoverButton {
                        implicitWidth: Theme.s(26)
                        implicitHeight: Theme.s(26)
                        radius: Theme.s(8)
                        enabled: cc.wifiDevice !== "" && !cc.wifiScanning
                        opacity: cc.wifiScanning ? 0.45 : 1
                        onClicked: cc.rescanWifi()
                        Icon {
                            anchors.centerIn: parent
                            path: Icons.pRestart
                            size: Theme.s(13)
                            color: Theme.muted
                        }
                    }
                }
                T {
                    visible: cc.wifiError !== ""
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.s(8); Layout.rightMargin: Theme.s(8)
                    wrapMode: Text.WordWrap
                    text: cc.wifiError
                    px: Theme.s(11); color: Theme.red
                }
                Item {
                    visible: cc.wifiRows.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.min(wifiCol.implicitHeight, Theme.s(260))
                    Flickable {
                        id: wifiFlick
                        anchors.fill: parent
                        contentWidth: width
                        contentHeight: wifiCol.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        interactive: contentHeight > height
                        ColumnLayout {
                            id: wifiCol
                            width: wifiFlick.width
                            spacing: Theme.s(2)
                            Repeater {
                                model: cc.wifiRows
                                delegate: ColumnLayout {
                                    id: wrow
                                    required property var modelData
                                    readonly property bool connected: modelData.inUse
                                    readonly property bool connecting: cc.wifiConnecting === modelData.name
                                    readonly property bool disconnecting: wrow.connected && wifiAct.running
                                    readonly property bool asking: cc.pwFor === modelData.name
                                    Layout.fillWidth: true
                                    spacing: Theme.s(4)
                                    ListRow {
                                        rowHeight: Theme.s(42)
                                        icon: Icons.wifiArcs
                                        iconColor: wrow.connected ? Theme.text : Theme.muted
                                        title: wrow.modelData.name
                                        sub: wrow.connecting ? "Connecting…"
                                             : wrow.disconnecting ? "Disconnecting…"
                                             : (wrow.connected ? "Connected" : cc.savedWifi[wrow.modelData.name] ? "Saved" : wrow.modelData.secure ? "Secured" : "Open") + (wrow.modelData.signal > 0 ? " · " + wrow.modelData.signal + "%" : "")
                                        trailing: wrow.connected ? Icons.check : wrow.modelData.secure ? Icons.lock : Icons.chevronRight
                                        onClicked: cc.pickWifi(wrow.modelData)
                                    }
                                    // connected: Disconnect, or Forget (removes the saved password too)
                                    Fold {
                                        expanded: wrow.connected && cc.optsFor === wrow.modelData.name
                                        Row {
                                            Layout.leftMargin: Theme.s(8)
                                            Layout.bottomMargin: Theme.s(4)
                                            spacing: Theme.s(8)
                                            SegmentButton { label: "Disconnect"; onClicked: cc.disconnectWifi() }
                                            SegmentButton { label: "Forget"; onClicked: cc.forgetWifi() }
                                        }
                                    }
                                    // the password box: Enter connects; a wrong password says so here
                                    Fold {
                                        expanded: wrow.asking
                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.leftMargin: Theme.s(8); Layout.rightMargin: Theme.s(8)
                                            implicitHeight: Theme.s(36)
                                            radius: Math.min(Theme.s(18), Theme.s(10) * Theme.radiusScale)
                                            color: Qt.rgba(0, 0, 0, 0.3)
                                            border.width: 1
                                            border.color: cc.pwError ? Theme.red : pw.activeFocus ? Theme.accent : Theme.white(0.1)
                                            TextInput {
                                                id: pw
                                                anchors.fill: parent
                                                anchors.leftMargin: Theme.s(12); anchors.rightMargin: Theme.s(84)
                                                verticalAlignment: TextInput.AlignVCenter
                                                clip: true
                                                echoMode: TextInput.Password
                                                enabled: !cc.pwBusy
                                                color: Theme.text; font.family: Theme.mono; font.pixelSize: Theme.s(12)
                                                readonly property bool promptOpen: wrow.asking && visible
                                                onPromptOpenChanged: {
                                                    text = "";
                                                    if (promptOpen) Qt.callLater(function() { if (promptOpen && enabled) forceActiveFocus(); });
                                                }
                                                onAccepted: cc.joinWifi(wrow.modelData, text)
                                                Keys.onEscapePressed: { cc.pwFor = ""; cc.forceActiveFocus(); }
                                                Text { visible: !pw.text; anchors.verticalCenter: parent.verticalCenter; text: "Password"; color: Theme.muted; font.family: Theme.sans; font.pixelSize: Theme.s(12) }
                                            }
                                            HoverButton {
                                                anchors.right: parent.right; anchors.rightMargin: Theme.s(4)
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: Theme.s(74); height: Theme.s(28); radius: Theme.s(8)
                                                color: Theme.white(0.07)
                                                onClicked: cc.joinWifi(wrow.modelData, pw.text)
                                                T { anchors.centerIn: parent; text: cc.pwBusy ? "Joining…" : "Join"; px: Theme.s(11); color: Theme.text2 }
                                            }
                                        }
                                    }
                                    T {
                                        visible: wrow.asking && cc.pwError !== ""
                                        Layout.leftMargin: Theme.s(10)
                                        text: cc.pwError
                                        px: Theme.s(11); color: Theme.red
                                    }
                                }
                            }
                        }
                    }
                    Rectangle {
                        visible: wifiFlick.contentHeight > wifiFlick.height
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.s(1)
                        y: wifiFlick.visibleArea.yPosition * wifiFlick.height
                        width: Theme.s(3)
                        height: Math.max(Theme.s(24), wifiFlick.visibleArea.heightRatio * wifiFlick.height)
                        radius: width / 2
                        color: Theme.white(0.22)
                        z: 5
                    }
                }
                T {
                    visible: cc.wifiRows.length === 0
                    Layout.leftMargin: Theme.s(8)
                    Layout.bottomMargin: Theme.s(4)
                    text: cc.wifiDevice ? "No networks found" : "No Wi-Fi adapter"
                    px: Theme.s(11); color: Theme.muted
                }
            }
        }

        // ===== bluetooth list =====
        Fold {
            expanded: cc.expand === "bt"
            Card {
                padding: Theme.s(8)
                spacing: Theme.s(2)

                HoverButton {
                    Layout.fillWidth: true
                    implicitHeight: Theme.s(40)
                    radius: Theme.s(11)
                    onClicked: if (cc.adapter) cc.adapter.enabled = !cc.adapter.enabled
                    T { x: Theme.s(8); anchors.verticalCenter: parent.verticalCenter; text: "Bluetooth"; px: Theme.s(12.5); weight: Font.Medium }
                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: Theme.s(8)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.s(36); height: Theme.s(22); radius: Theme.s(11)
                        color: cc.btOn ? Theme.text : Theme.white(0.18)
                        Rectangle {
                            y: Theme.s(2)
                            x: cc.btOn ? Theme.s(16) : Theme.s(2)
                            width: Theme.s(18); height: Theme.s(18); radius: Theme.s(9)
                            color: cc.btOn ? Theme.ink : Theme.text
                        }
                    }
                }
                // a device asking for a code: confirm it, type it, or type it on the device
                ColumnLayout {
                    id: btAsk
                    readonly property var q: BtAgent.ask
                    visible: cc.btOn && !!q
                    Layout.fillWidth: true
                    Layout.margins: Theme.s(8)
                    spacing: Theme.s(8)
                    T {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        px: Theme.s(12)
                        text: !btAsk.q ? "" : btAsk.q.kind === "confirm" ? "Does " + btAsk.q.device + " show this code?"
                            : btAsk.q.kind === "display" ? "Type this code on " + btAsk.q.device + ", then press Enter on it"
                            : btAsk.q.kind === "authorize" ? "Let " + btAsk.q.device + " pair with this computer?"
                            : "Type the code " + btAsk.q.device + " shows"
                    }
                    T {
                        visible: !!btAsk.q && btAsk.q.code !== ""
                        text: btAsk.q ? btAsk.q.code.split("").join(" ") : ""
                        px: Theme.s(24); weight: Font.DemiBold
                        font.family: Theme.mono
                        color: Theme.accent
                    }
                    Rectangle {
                        visible: !!btAsk.q && (btAsk.q.kind === "pin" || btAsk.q.kind === "passkey")
                        Layout.fillWidth: true
                        implicitHeight: Theme.s(36)
                        radius: Math.min(Theme.s(18), Theme.s(10) * Theme.radiusScale)
                        color: Qt.rgba(0, 0, 0, 0.3)
                        border.width: 1; border.color: codeIn.activeFocus ? Theme.accent : Theme.white(0.1)
                        TextInput {
                            id: codeIn
                            anchors.fill: parent; anchors.leftMargin: Theme.s(12); anchors.rightMargin: Theme.s(12)
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.text; font.family: Theme.mono; font.pixelSize: Theme.s(14)
                            inputMethodHints: Qt.ImhDigitsOnly
                            onVisibleChanged: if (visible) { text = ""; forceActiveFocus(); }
                            onAccepted: BtAgent.answer(true, text)
                        }
                    }
                    Row {
                        spacing: Theme.s(8)
                        visible: !!btAsk.q && btAsk.q.kind !== "display"
                        SegmentButton { label: btAsk.q && (btAsk.q.kind === "pin" || btAsk.q.kind === "passkey") ? "Pair" : btAsk.q && btAsk.q.kind === "authorize" ? "Allow" : "Confirm"; primary: true; onClicked: BtAgent.answer(true, codeIn.text) }
                        SegmentButton { label: "Cancel"; onClicked: BtAgent.answer(false) }
                    }
                }
                T {
                    visible: cc.btOn && cc.btFailed !== "" && !BtAgent.ask
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.s(8); Layout.rightMargin: Theme.s(8)
                    wrapMode: Text.WordWrap
                    text: "Couldn't pair with " + cc.btFailed + ". Put it in pairing mode and try again."
                    px: Theme.s(11); color: Theme.red
                }
                T {
                    visible: cc.btOn && cc.btConnectError !== "" && !BtAgent.ask
                    Layout.fillWidth: true
                    Layout.leftMargin: Theme.s(8); Layout.rightMargin: Theme.s(8)
                    wrapMode: Text.WordWrap
                    text: "Couldn't connect to " + cc.btConnectError + ". Wake the device and try again."
                    px: Theme.s(11); color: Theme.red
                }
                SectionLabel { visible: cc.btOn && cc.btDevices.length > 0; text: "Devices" }
                Repeater {
                    model: cc.btOn ? cc.btDevices : []
                    delegate: ColumnLayout {
                        id: brow
                        required property var modelData
                        readonly property bool openOpts: cc.btOptsFor === modelData.address
                        readonly property bool isConnecting: brow.modelData.state === BluetoothDeviceState.Connecting || cc.btConnectingAddr === brow.modelData.address
                        readonly property bool isDisconnecting: brow.modelData.state === BluetoothDeviceState.Disconnecting
                        readonly property int bat: {
                            Peripherals.devices;
                            return cc.btBattery(brow.modelData);
                        }
                        Layout.fillWidth: true
                        spacing: Theme.s(4)
                        ListRow {
                            rowHeight: Theme.s(44)
                            icon: cc.btIcon(brow.modelData)
                            iconColor: brow.modelData.connected ? Theme.text : Theme.muted
                            title: brow.modelData.name || brow.modelData.deviceName
                            sub: brow.isConnecting
                                 ? "Connecting…"
                                 : brow.isDisconnecting
                                 ? "Disconnecting…"
                                 : brow.modelData.connected
                                 ? ("Connected" + (brow.bat >= 0 ? " · " + brow.bat + "%" : ""))
                                 : "Paired"
                            quickIcon: brow.modelData.connected ? Icons.power : ""
                            onQuickClicked: {
                                cc.btOptsFor = "";
                                brow.modelData.disconnect();
                            }
                            trailing: brow.openOpts ? Icons.chevronDown : (brow.modelData.connected ? Icons.check : Icons.chevronRight)
                            onClicked: cc.btOptsFor = brow.openOpts ? "" : brow.modelData.address
                        }
                        // connected or paired: Disconnect / Connect, or Forget (unpairs and removes from BlueZ)
                        Fold {
                            expanded: brow.openOpts
                            Row {
                                Layout.leftMargin: Theme.s(8)
                                Layout.bottomMargin: Theme.s(4)
                                spacing: Theme.s(8)
                                SegmentButton {
                                    label: brow.isConnecting ? "Connecting…" : brow.modelData.connected ? "Disconnect" : "Connect"
                                    primary: !brow.modelData.connected
                                    onClicked: {
                                        if (brow.isConnecting) return;
                                        cc.btOptsFor = "";
                                        brow.modelData.connected ? brow.modelData.disconnect() : cc.btConnect(brow.modelData);
                                    }
                                }
                                SegmentButton {
                                    label: "Forget"
                                    onClicked: cc.btForget(brow.modelData)
                                }
                            }
                        }
                    }
                }
                SectionLabel { visible: cc.btOn; text: cc.btSearch && cc.adapter && cc.adapter.discovering ? "Nearby · searching…" : "Nearby" }
                Repeater {
                    model: cc.btOn ? cc.btNearby : []
                    delegate: ListRow {
                        required property var modelData
                        rowHeight: Theme.s(44)
                        icon: cc.btIcon(modelData)
                        iconColor: Theme.muted
                        title: cc.btLabel(modelData)
                        sub: modelData.pairing ? "Pairing…" : "Not paired"
                        action: modelData.pairing ? "Cancel" : "Pair"
                        onClicked: cc.btPair(modelData)
                    }
                }
                T {
                    visible: cc.btOn && cc.btNearby.length === 0
                    Layout.leftMargin: Theme.s(8)
                    Layout.bottomMargin: Theme.s(4)
                    text: "Put the device in pairing mode to see it here"
                    px: Theme.s(11); color: Theme.muted
                }
            }
        }

        // ===== optional local movie mode options (bar/MovieCardAddon.qml) =====
        Fold {
            id: movieFold
            expanded: Addons.hasMovie && cc.expand === "movie" && Quickshell.screens.length > 1
            Loader {
                active: movieFold.mounted
                Layout.fillWidth: true
                source: active ? Qt.resolvedUrl("MovieCardAddon.qml") : ""
                onLoaded: if (item) {
                    item.onBg = Qt.binding(() => cc.onBg);
                    item.closeRequested.connect(cc.closeRequested);
                }
            }
        }

        // ===== appearance =====
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Theme.s(52)
            radius: Theme.s(16)
            color: Theme.tile
            T { x: Theme.s(14); anchors.verticalCenter: parent.verticalCenter; text: "Appearance"; px: Theme.s(14); weight: Font.DemiBold }
            Rectangle {
                anchors.right: parent.right
                anchors.rightMargin: Theme.s(8)
                anchors.verticalCenter: parent.verticalCenter
                width: seg.implicitWidth + Theme.s(6)
                height: Theme.s(36)
                radius: Theme.s(12)
                color: Qt.rgba(0, 0, 0, 0.3)
                Row {
                    id: seg
                    x: Theme.s(3); y: Theme.s(3)
                    spacing: Theme.s(2)
                    Segment { label: "Dark"; on: Theme.surface !== "glass" && Theme.surface !== "tinted"; onClicked: Theme.setSurface("dark") }
                    Segment { label: "Glass"; on: Theme.surface === "glass"; onClicked: Theme.setSurface("glass") }
                    Segment { label: "Tinted"; on: Theme.surface === "tinted"; onClicked: Theme.setSurface("tinted") }
                }
            }
        }

        // ===== battery (laptops): level and time, power mode, screen brightness =====
        Card {
            visible: Power.hasBattery
            padding: Theme.s(12)
            hPadding: Theme.s(14)
            spacing: Theme.s(8)

            RowLayout {
                Layout.fillWidth: true
                T { text: "Battery"; px: Theme.s(14); weight: Font.DemiBold; Layout.fillWidth: true }
                T { text: Math.round(Power.level * 100) + "% · " + Power.status; px: Theme.s(12); color: Theme.muted }
            }
            // power mode (power-profiles-daemon)
            Rectangle {
                visible: Power.hasProfiles
                Layout.fillWidth: true
                implicitHeight: Theme.s(36)
                radius: Theme.s(12)
                color: Qt.rgba(0, 0, 0, 0.3)
                Row {
                    x: Theme.s(3); y: Theme.s(3)
                    spacing: Theme.s(2)
                    readonly property int n: Power.hasPerformance ? 3 : 2
                    readonly property real w: (parent.width - Theme.s(6) - Theme.s(2) * (n - 1)) / n
                    Segment { width: parent.w; label: "Power saver"; on: Power.profile === "saver"; onClicked: Power.setProfile("saver") }
                    Segment { width: parent.w; label: "Balanced"; on: Power.profile === "balanced"; onClicked: Power.setProfile("balanced") }
                    Segment { visible: Power.hasPerformance; width: parent.w; label: "Performance"; on: Power.profile === "performance"; onClicked: Power.setProfile("performance") }
                }
            }
            // the screen's brightness
            RowLayout {
                visible: Power.hasBacklight
                Layout.fillWidth: true
                spacing: Theme.s(10)
                Icon { path: Icons.sun; color: Theme.muted }
                VolumeSlider {
                    Layout.fillWidth: true
                    value: Power.brightness
                    onMoved: v => Power.setBrightness(v)
                }
                T {
                    Layout.preferredWidth: Theme.s(22)
                    horizontalAlignment: Text.AlignRight
                    text: Math.round(Power.brightness * 100)
                    px: Theme.s(11); mono: true; color: Theme.muted
                }
            }
        }

        // ===== lighting: external monitor brightness (DDC/CI via ddcutil) and optional local RGB =====
        Fold {
            expanded: Addons.rgbOk || cc.monOk
            Card {
                padding: Theme.s(12)
                hPadding: Theme.s(14)
                spacing: Theme.s(8)

                RowLayout {
                    Layout.fillWidth: true
                    T { text: "Lighting"; px: Theme.s(14); weight: Font.DemiBold; Layout.fillWidth: true }
                    T {
                        visible: !(Addons.rgbOk && cc.monOk)
                        text: Addons.rgbOk ? "RGB" : (cc.monDisplays.length > 1 ? "Monitor brightness · " + cc.monDisplays.length : "Monitor brightness")
                        px: Theme.s(12); color: Theme.muted
                    }
                }
                Loader {
                    visible: Addons.rgbOk
                    active: Addons.rgbOk
                    Layout.fillWidth: true
                    source: active ? Qt.resolvedUrl("RgbRowAddon.qml") : ""
                    onLoaded: if (item) item.showHeader = Qt.binding(() => cc.monOk)
                }
                ColumnLayout {
                    visible: cc.monOk
                    Layout.fillWidth: true
                    spacing: Theme.s(4)
                    T {
                        visible: Addons.rgbOk
                        text: cc.monDisplays.length > 1
                            ? "Monitor brightness · " + cc.monDisplays.length + " displays"
                            : "Monitor brightness"
                        px: Theme.s(11); color: Theme.muted
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.s(10)
                        Icon { path: Icons.shotScreen; color: Theme.muted }
                        VolumeSlider {
                            Layout.fillWidth: true
                            value: cc.monBrightness / 100
                            onMoved: v => cc.setMonBrightness(Math.round(v * 100))
                        }
                        T {
                            Layout.preferredWidth: Theme.s(22)
                            horizontalAlignment: Text.AlignRight
                            text: cc.monBrightness
                            px: Theme.s(11); mono: true; color: Theme.muted
                        }
                    }
                }
            }
        }

        // ===== sound =====
        Card {
            padding: Theme.s(12)
            hPadding: Theme.s(14)
            spacing: Theme.s(8)

            RowLayout {
                Layout.fillWidth: true
                T { text: "Sound"; px: Theme.s(14); weight: Font.DemiBold; Layout.fillWidth: true }
                T { visible: Audio.quickPair; text: "Output"; px: Theme.s(12); color: Theme.muted }
            }
            // two named outputs (theme.json speakersSink / headphonesSink): one button each
            GridLayout {
                visible: Audio.quickPair
                Layout.fillWidth: true
                columns: 2
                columnSpacing: Theme.s(6)
                uniformCellWidths: true
                OutputButton { label: "Speakers"; icon: Icons.speakers; node: Audio.speakers }
                OutputButton { label: "Headphones"; icon: Icons.headset; node: Audio.headphones }
            }
            // otherwise: the output in use (click to pick another) and its volume
            DeviceButton {
                visible: !Audio.quickPair; label: "Output"; device: Audio.label(Audio.sink); open: cc.expand === "out"; onClicked: cc.expand = cc.expand === "out" ? "" : "out" }
            Fold {
                id: sinksFold
                expanded: !Audio.quickPair && cc.expand === "out"
                spacing: Theme.s(8)
                Repeater {
                    model: sinksFold.mounted ? Audio.sinks : []
                    delegate: DeviceRow { required property var modelData; node: modelData; on: modelData === Audio.sink; onClicked: { Audio.use(modelData); cc.expand = ""; } }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.s(10)
                Icon { path: Icons.speaker; color: Theme.muted }
                VolumeSlider {
                    Layout.fillWidth: true
                    value: Audio.volume
                    onMoved: v => Audio.setVolume(v)
                }
                T {
                    Layout.preferredWidth: Theme.s(22)
                    horizontalAlignment: Text.AlignRight
                    text: Audio.sink ? Math.round(Audio.volume * 100) : "–"
                    px: Theme.s(11); mono: true; color: Theme.muted
                }
            }
            // input: the microphone and its level (with the pickers)
            DeviceButton {
                visible: !Audio.quickPair; label: "Input"; device: Audio.label(Audio.source); open: cc.expand === "in"; onClicked: cc.expand = cc.expand === "in" ? "" : "in" }
            Fold {
                id: sourcesFold
                expanded: !Audio.quickPair && cc.expand === "in"
                spacing: Theme.s(8)
                Repeater {
                    model: sourcesFold.mounted ? Audio.sources : []
                    delegate: DeviceRow { required property var modelData; node: modelData; on: modelData === Audio.source; onClicked: { Audio.useSource(modelData); cc.expand = ""; } }
                }
            }
            RowLayout {
                visible: !Audio.quickPair
                Layout.fillWidth: true
                spacing: Theme.s(10)
                Icon { path: Icons.mic; color: Theme.muted }
                VolumeSlider {
                    Layout.fillWidth: true
                    value: Audio.inVolume
                    onMoved: v => Audio.setInVolume(v)
                }
                T {
                    Layout.preferredWidth: Theme.s(22)
                    horizontalAlignment: Text.AlignRight
                    text: Audio.source ? Math.round(Audio.inVolume * 100) : "–"
                    px: Theme.s(11); mono: true; color: Theme.muted
                }
            }
        }

        // ===== capture =====
        Card {
            padding: Theme.s(12)
            spacing: Theme.s(8)

            RowLayout {
                Layout.fillWidth: true
                T { text: "Screenshot"; px: Theme.s(14); weight: Font.DemiBold; Layout.fillWidth: true }
                // the quick way in, for next time
                T { text: "Mod+S"; px: Theme.s(11); mono: true; color: Theme.dim; Layout.rightMargin: Theme.s(4) }
                FolderButton { onClicked: Capture.openScreenshots() }
            }
            GridLayout {
                Layout.fillWidth: true
                columns: 3; columnSpacing: Theme.s(6); uniformCellWidths: true
                CaptureButton { label: "Region"; icon: Icons.shotRegion; onClicked: cc.capture(() => Capture.screenshot("region")) }
                CaptureButton { label: "Window"; icon: Icons.shotWindow; onClicked: cc.capture(() => Capture.screenshot("window")) }
                CaptureButton { label: "Screen"; icon: Icons.shotScreen; onClicked: cc.capture(() => Capture.screenshot("screen")) }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Theme.s(4)
                Row {
                    Layout.fillWidth: true
                    spacing: Theme.s(7)
                    Rectangle { width: Theme.s(7); height: Theme.s(7); radius: Theme.s(4); color: Theme.red; anchors.verticalCenter: parent.verticalCenter }
                    T { text: "Record"; px: Theme.s(14); weight: Font.DemiBold }
                }
                FolderButton { onClicked: Capture.openRecordings() }
            }
            GridLayout {
                Layout.fillWidth: true
                columns: 3; columnSpacing: Theme.s(6); uniformCellWidths: true
                CaptureButton { label: "Region"; icon: Icons.corners; dot: Qt.point(12, 12); dotR: 2.5; onClicked: cc.capture(() => Capture.record("region")) }
                CaptureButton { label: "Window"; icon: Icons.shotWindow; dot: Qt.point(12, 14); dotR: 2; onClicked: cc.capture(() => Capture.record("window")) }
                CaptureButton { label: "Screen"; icon: Icons.shotScreen; dot: Qt.point(12, 10); dotR: 2; onClicked: cc.capture(() => Capture.record("screen")) }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.white(0.07) }
            GridLayout {
                Layout.fillWidth: true
                columns: 3; columnSpacing: Theme.s(6); uniformCellWidths: true
                ToolButton { label: "OCR"; icon: Icons.ocr; onClicked: cc.capture(() => Capture.ocr()) }
                ToolButton { label: "Color"; icon: Icons.picker; onClicked: cc.capture(() => Capture.colorPicker()) }
                ToolButton { label: "Timer"; icon: Icons.timer; onClicked: Capture.timer() }
            }
        }

        // ===== now playing =====
        Card {
            visible: cc.playing
            padding: Theme.s(12)
            spacing: Theme.s(10)

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.s(12)
                ClippingRectangle {
                    implicitWidth: Theme.s(46); implicitHeight: Theme.s(46)
                    radius: Theme.s(10)
                    color: "transparent"
                    // linear-gradient(135deg, #3A3A3F, #18181B)
                    Shape {
                        anchors.fill: parent
                        ShapePath {
                            strokeWidth: -1
                            fillGradient: LinearGradient {
                                x1: 0; y1: 0; x2: Theme.s(46); y2: Theme.s(46)
                                GradientStop { position: 0; color: "#3A3A3F" }
                                GradientStop { position: 1; color: "#18181B" }
                            }
                            PathRectangle { x: 0; y: 0; width: Theme.s(46); height: Theme.s(46) }
                        }
                    }
                    Icon { anchors.centerIn: parent; path: Icons.music; color: Theme.muted; visible: art.status !== Image.Ready }
                    Image {
                        id: art
                        anchors.fill: parent
                        source: cc.player ? cc.player.trackArtUrl : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize: Qt.size(92, 92)
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.s(2)
                    T { Layout.fillWidth: true; elide: Text.ElideRight; text: cc.player ? cc.player.trackTitle : ""; px: Theme.s(13); weight: Font.DemiBold }
                    T { Layout.fillWidth: true; elide: Text.ElideRight; text: cc.player ? cc.player.trackArtist : ""; px: Theme.s(12); color: Theme.muted }
                }
                EqBars { running: cc.open && cc.playing; Layout.alignment: Qt.AlignVCenter }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.s(8)
                T { text: cc.player ? cc.mmss(cc.player.position) : "0:00"; px: Theme.s(11); mono: true; color: Theme.muted }
                SeekBar {
                    Layout.fillWidth: true
                    animating: cc.open && cc.playing
                    progress: cc.player && cc.player.length > 0 ? cc.player.position / cc.player.length : 0
                    onSeek: f => { if (cc.player && cc.player.canSeek) cc.player.position = f * cc.player.length; }
                }
                T { text: cc.player ? cc.mmss(cc.player.length) : "0:00"; px: Theme.s(11); mono: true; color: Theme.muted }
            }

            Row {
                Layout.alignment: Qt.AlignHCenter
                spacing: Theme.s(18)
                HoverButton {
                    width: Theme.s(34); height: Theme.s(34)
                    onClicked: if (cc.player) cc.player.previous()
                    Icon { anchors.centerIn: parent; path: Icons.prev; filled: true; stroke: -1 }
                }
                HoverButton {
                    width: Theme.s(34); height: Theme.s(34); radius: Theme.s(17)
                    hoverFill: false
                    color: Theme.text
                    onClicked: if (cc.player) cc.player.togglePlaying()
                    Icon { anchors.centerIn: parent; path: cc.playing ? Icons.pause : Icons.play; filled: true; stroke: -1; color: Theme.ink }
                }
                HoverButton {
                    width: Theme.s(34); height: Theme.s(34)
                    onClicked: if (cc.player) cc.player.next()
                    Icon { anchors.centerIn: parent; path: Icons.next; filled: true; stroke: -1 }
                }
            }
        }
        // ===== notifications: the only part that scrolls, 3 cards tall =====
        ColumnLayout {
            id: notifSection
            Layout.fillWidth: true
            spacing: Theme.s(6)

            RowLayout {
                id: notifHeader
                Layout.fillWidth: true
                Layout.leftMargin: Theme.s(4)
                Layout.rightMargin: Theme.s(4)
                Layout.topMargin: Theme.s(4)
                T { text: "Notifications"; px: Theme.type.h2[0]; weight: Theme.type.h2[1]; Layout.fillWidth: true }
                HoverButton {
                    implicitWidth: clearLbl.implicitWidth + Theme.s(12)
                    implicitHeight: Theme.s(24)
                    onClicked: Notifications.clearAll()
                    T { id: clearLbl; anchors.centerIn: parent; text: "Clear all"; px: Theme.s(12); color: Theme.muted }
                }
            }
            Flickable {
                id: notifView
                visible: notifRep.count > 0
                Layout.fillWidth: true
                // three full cards (fewer if there are fewer), less if the panel would
                // run past the bottom of the screen
                readonly property real threeCards: {
                    notifCol.implicitHeight;
                    const n = Math.min(3, notifRep.count);
                    let h = 0;
                    for (let i = 0; i < n; i++) {
                        const it = notifRep.itemAt(i);
                        if (it) h += it.implicitHeight;
                    }
                    return h + Math.max(0, n - 1) * 6;
                }
                // everything above the list: the fixed sections, the header and the gaps
                readonly property real room: {
                    let used = 28 + notifHeader.implicitHeight + 4 + 6;
                    for (const c of col.children) {
                        if (c === notifSection || !c.visible) continue;
                        used += c.implicitHeight + col.spacing;
                    }
                    return cc.maxHeight - used;
                }
                Layout.preferredHeight: Math.max(0, Math.min(threeCards, room))
                contentHeight: notifCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height
                WheelScroll {}

                ColumnLayout {
                    id: notifCol
                    width: notifView.width
                    spacing: Theme.s(6)
                    Repeater {
                        id: notifRep
                        model: Notifications.list
                        delegate: NotificationCard {
                            required property var modelData
                            n: modelData
                        }
                    }
                }
            }
        }
    }
    }


    // ================= pieces =================

    // text at the design's sizes (some are fractional, so they go through pointSize)
    component T: Text {
        property real px: Theme.s(13)
        property int weight: Font.Normal
        property bool mono: false
        color: Theme.text
        font.family: mono ? Theme.mono : Theme.sans
        font.pointSize: px * 0.75
        font.weight: weight
    }

    // a section block: tile background, radius 16
    component Card: Rectangle {
        id: card
        property real padding: Theme.s(12)
        property real hPadding: padding
        property alias spacing: inner.spacing
        default property alias content: inner.data
        Layout.fillWidth: true
        implicitHeight: inner.implicitHeight + padding * 2
        radius: Theme.s(16)
        color: Theme.tile
        ColumnLayout {
            id: inner
            x: card.hPadding
            y: card.padding
            width: card.width - card.hPadding * 2
        }
    }

    component SectionLabel: Item {
        property alias text: lbl.text
        Layout.fillWidth: true
        Layout.topMargin: Theme.s(2)
        implicitHeight: lbl.implicitHeight + Theme.s(12)
        Rectangle { width: parent.width; height: 1; color: Theme.white(0.07) }
        T { id: lbl; x: Theme.s(8); y: Theme.s(8); px: Theme.s(11); color: Theme.muted }
    }

    component QuickTile: HoverButton {
        id: qt
        property string title
        property string sub
        property string icon
        property string chevron: ""
        property bool on: false
        property bool expanded: false
        property bool splitChevron: false
        signal chevronClicked()
        Layout.fillWidth: true
        implicitHeight: tileCol.implicitHeight + Theme.s(24)
        radius: Theme.s(16)
        hoverFill: false
        color: Theme.tile
        Rectangle {
            anchors.fill: parent
            radius: Theme.s(16)
            color: "transparent"
            border.width: 1
            border.color: Theme.white(0.45)
            visible: qt.expanded
        }
        ColumnLayout {
            id: tileCol
            x: Theme.s(12); y: Theme.s(12)
            width: qt.width - Theme.s(24)
            spacing: Theme.s(10)
            RowLayout {
                Layout.fillWidth: true
                Rectangle {
                    implicitWidth: Theme.s(32); implicitHeight: Theme.s(32); radius: Theme.s(16)
                    color: qt.on ? cc.onBg : Theme.white(0.1)
                    Icon { anchors.centerIn: parent; path: qt.icon; color: qt.on ? Theme.ink : Theme.muted }
                }
                Item { Layout.fillWidth: true }
                Icon { visible: qt.chevron !== "" && !qt.splitChevron; path: qt.chevron; size: Theme.s(14); color: Theme.muted }
                HoverButton {
                    visible: qt.chevron !== "" && qt.splitChevron
                    implicitWidth: Theme.s(26); implicitHeight: Theme.s(26)
                    radius: Theme.s(8)
                    hoverFill: false
                    color: hovered ? Theme.white(0.14) : "transparent"
                    onClicked: qt.chevronClicked()
                    Icon { anchors.centerIn: parent; path: qt.chevron; size: Theme.s(14); color: Theme.muted }
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                T { text: qt.title; px: Theme.s(14); weight: Font.DemiBold }
                T { Layout.fillWidth: true; text: qt.sub; px: Theme.s(11); color: Theme.muted; elide: Text.ElideRight }
            }
        }
    }

    component ListRow: HoverButton {
        id: lr
        property real rowHeight: Theme.s(44)
        property string icon
        property color iconColor: Theme.text
        property string title
        property string sub
        property string trailing: ""
        property real trailingStroke: 1.6
        property color trailingColor: Theme.muted
        property string action: ""
        property string quickIcon: ""
        signal quickClicked()
        Layout.fillWidth: true
        implicitHeight: rowHeight
        radius: Theme.s(11)
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.s(8)
            anchors.rightMargin: Theme.s(8)
            spacing: Theme.s(10)
            Icon { path: lr.icon; color: lr.iconColor }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                T { Layout.fillWidth: true; elide: Text.ElideRight; text: lr.title; px: Theme.s(12.5); weight: Font.Medium }
                T { text: lr.sub; px: Theme.s(11); color: Theme.muted }
            }
            HoverButton {
                visible: lr.quickIcon !== ""
                implicitWidth: Theme.s(28); implicitHeight: Theme.s(28)
                radius: Theme.s(8)
                hoverFill: false
                color: hovered ? Theme.white(0.14) : Theme.white(0.06)
                onClicked: lr.quickClicked()
                Icon { anchors.centerIn: parent; path: lr.quickIcon; size: Theme.s(13); color: parent.hovered ? Theme.text : Theme.muted }
            }
            Icon { visible: lr.trailing !== ""; path: lr.trailing; size: Theme.s(14); stroke: lr.trailingStroke; color: lr.trailingColor }
            Rectangle {
                visible: lr.action !== ""
                implicitWidth: actLbl.implicitWidth + Theme.s(16)
                implicitHeight: actLbl.implicitHeight + Theme.s(8)
                radius: Theme.s(8)
                color: Theme.white(0.07)
                T { id: actLbl; anchors.centerIn: parent; text: lr.action; px: Theme.s(11); color: Theme.text2 }
            }
        }
    }

    component Segment: HoverButton {
        property string label
        property bool on: false
        width: segLbl.implicitWidth + Theme.s(32)
        height: Theme.s(30)
        radius: Theme.s(9)
        hoverFill: false
        color: on ? cc.onBg : "transparent"
        T { id: segLbl; anchors.centerIn: parent; text: parent.label; px: Theme.s(12); weight: Font.Medium; color: parent.on ? Theme.ink : Theme.text2 }
    }

    component OutputButton: HoverButton {
        id: ob
        property string label
        property string icon
        property var node: null
        readonly property bool on: node !== null && Pipewire.defaultAudioSink === node
        Layout.fillWidth: true
        implicitHeight: Theme.s(40)
        radius: Theme.s(11)
        hoverFill: false
        color: on ? cc.onBg : Qt.rgba(0, 0, 0, 0.25)
        opacity: node ? 1 : 0.5
        onClicked: Audio.use(node)
        Row {
            x: Theme.s(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.s(8)
            Icon { path: ob.icon; color: ob.on ? Theme.ink : Theme.text2 }
            T { anchors.verticalCenter: parent.verticalCenter; text: ob.label; px: Theme.s(12); weight: Font.Medium; color: ob.on ? Theme.ink : Theme.text2 }
        }
    }

    component FolderButton: HoverButton {
        implicitWidth: Theme.s(26); implicitHeight: Theme.s(26)
        Icon { anchors.centerIn: parent; path: Icons.folder; size: Theme.s(14); color: Theme.muted }
    }

    component CaptureButton: HoverButton {
        id: cb
        property string label
        property string icon
        property point dot: Qt.point(-1, -1)
        property real dotR: 0
        Layout.fillWidth: true
        implicitHeight: Theme.s(54)
        radius: Theme.s(11)
        hoverFill: false
        color: Qt.rgba(0, 0, 0, 0.25)
        Column {
            anchors.centerIn: parent
            spacing: Theme.s(5)
            Item {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Theme.s(16); height: Theme.s(16)
                Icon { path: cb.icon; color: Theme.soft }
                Icon { visible: cb.dotR > 0; path: Icons.circle(cb.dot.x, cb.dot.y, cb.dotR); filled: true; stroke: -1; color: Theme.soft }
            }
            T { anchors.horizontalCenter: parent.horizontalCenter; text: cb.label; px: Theme.s(11); color: Theme.soft }
        }
    }

    component ToolButton: HoverButton {
        id: tb
        property string label
        property string icon
        Layout.fillWidth: true
        implicitHeight: Theme.s(32)
        Row {
            anchors.centerIn: parent
            spacing: Theme.s(6)
            Icon { path: tb.icon; size: Theme.s(14); color: Theme.text2; anchors.verticalCenter: parent.verticalCenter }
            T { text: tb.label; px: Theme.s(11.5); color: Theme.text2; anchors.verticalCenter: parent.verticalCenter }
        }
    }

    // the wavy played part (accent, moving), a 4px handle, then the flat rest
    component NotificationCard: HoverButton {
        id: nc
        property var n
        readonly property string iconSource: {
            if (!n) return "";
            if (n.image) return n.image;
            if (n.appIcon) return n.appIcon.indexOf("/") === 0 || n.appIcon.indexOf("file:") === 0 ? n.appIcon : Quickshell.iconPath(n.appIcon, true);
            const e = n.desktopEntry ? DesktopEntries.byId(n.desktopEntry) : null;
            return e && e.icon ? Quickshell.iconPath(e.icon, true) : "";
        }
        readonly property string bodyText: {
            if (!n) return "";
            const b = (n.body || "").replace(/<[^>]*>/g, "");
            const lines = [];
            if (n.appName && n.summary) lines.push(n.summary);
            if (b) lines.push(b);
            return lines.join("\n");
        }
        Layout.fillWidth: true
        implicitHeight: ncRow.implicitHeight + Theme.s(20)
        radius: Theme.s(14)
        hoverFill: false
        color: Theme.tile
        onClicked: Notifications.activate(n)
        RowLayout {
            id: ncRow
            x: Theme.s(12); y: Theme.s(10)
            width: nc.width - Theme.s(24)
            spacing: Theme.s(10)
            Rectangle {
                Layout.alignment: Qt.AlignTop
                implicitWidth: Theme.s(28); implicitHeight: Theme.s(28); radius: Theme.s(8)
                color: Theme.white(0.08)
                IconImage {
                    anchors.centerIn: parent
                    visible: nc.iconSource !== ""
                    source: nc.iconSource
                    implicitSize: Theme.s(16)
                }
                Icon { anchors.centerIn: parent; visible: nc.iconSource === ""; path: Icons.bell; size: Theme.s(14) }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: Theme.s(2)
                RowLayout {
                    Layout.fillWidth: true
                    T { Layout.fillWidth: true; elide: Text.ElideRight; text: nc.n ? (nc.n.appName || nc.n.summary) : ""; px: Theme.s(12); weight: Font.DemiBold }
                    T { text: nc.n ? Notifications.ago(nc.n) : ""; px: Theme.s(12); color: Theme.muted }
                    HoverButton {
                        id: dismissNotice
                        implicitWidth: Theme.s(24); implicitHeight: Theme.s(24)
                        radius: Theme.s(12)
                        Accessible.role: Accessible.Button
                        Accessible.name: "Dismiss notification"
                        Accessible.onPressAction: Notifications.dismissOne(nc.n)
                        onClicked: Notifications.dismissOne(nc.n)
                        Icon {
                            anchors.centerIn: parent
                            path: Icons.close
                            size: Theme.s(14)
                            color: dismissNotice.hovered ? Theme.text : Theme.muted
                        }
                    }
                }
                T {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: nc.bodyText
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                    px: Theme.s(12); color: Theme.text2
                }
            }
        }
    }
}
