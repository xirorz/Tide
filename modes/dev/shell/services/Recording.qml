pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// While a recording runs the island shows a red dot and the elapsed time.
// Tide's scripts/record.sh calls:
//   qs -p <shell dir> ipc call recording startManaged
//   qs -p <shell dir> ipc call recording stopped
// Custom recorders can call:
//   qs -p <shell dir> ipc call recording start
//   qs -p <shell dir> ipc call recording stopped    (recorder ended by itself)
// Clicking the island stops the tracked recorder (or runs recordStopCommand when set).
Singleton {
    id: root
    property bool active: false
    property bool managed: false
    property bool stopping: false
    property string error: ""
    property int seconds: 0
    readonly property string time: String(Math.floor(seconds / 60)).padStart(2, "0") + ":" + String(seconds % 60).padStart(2, "0")

    function begin(isManaged) {
        seconds = 0;
        error = "";
        stopping = false;
        aliveProc.trackingAlerted = false;
        managed = isManaged;
        active = true;
    }
    function start() { begin(false); }
    function startManaged() { begin(true); }
    function markStopped() {
        active = false;
        managed = false;
        stopping = false;
        aliveProc.trackingAlerted = false;
        error = "";
    }
    function reportStopError(msg) {
        stopping = false;
        error = msg;
        Quickshell.execDetached(["notify-send", "-u", "critical", "-a", "Screen Recording", "--", "Couldn't stop recording", msg]);
    }
    function stop() {
        if (!active || stopping) return;
        error = "";
        stopping = true;
        var cmd = (Theme.recordStopCommand || "").trim();
        if (cmd !== "" && !managed) {
            customStopProc.command = ["sh", "-c", cmd];
            customStopProc.running = true;
        } else {
            stopProc.running = true;
        }
    }

    Timer { interval: 1000; repeat: true; running: root.active; onTriggered: root.seconds++ }
    Timer {
        interval: 5000
        repeat: true
        running: root.active && root.managed && !root.stopping
        onTriggered: if (!aliveProc.running) aliveProc.running = true
    }

    Process {
        id: stopProc
        property string errText: ""
        command: ["bash", Quickshell.shellDir + "/scripts/record.sh", "stop"]
        onStarted: errText = ""
        stderr: StdioCollector { id: stopErr; onStreamFinished: stopProc.errText = text.trim() }
        onExited: code => {
            if (code === 0) {
                root.markStopped();
            } else {
                root.reportStopError(stopProc.errText || stopErr.text.trim() || "Could not confirm recording stopped; recorder may still be running.");
            }
        }
    }

    Process {
        id: customStopProc
        property string errText: ""
        onStarted: errText = ""
        stderr: StdioCollector { id: customStopErr; onStreamFinished: customStopProc.errText = text.trim() }
        onExited: code => {
            if (code === 0) {
                root.markStopped();
            } else {
                root.reportStopError(customStopProc.errText || customStopErr.text.trim() || ("Stop command failed (exit " + code + ")."));
            }
        }
    }

    Process {
        id: aliveProc
        property string errText: ""
        property bool trackingAlerted: false
        command: ["bash", Quickshell.shellDir + "/scripts/record.sh", "alive"]
        onStarted: errText = ""
        stderr: StdioCollector { id: aliveErr; onStreamFinished: aliveProc.errText = text.trim() }
        onExited: code => {
            if (!root.active || !root.managed || root.stopping) return;
            if (code === 0) {
                trackingAlerted = false;
            } else if (code === 1) {
                root.markStopped();
            } else {
                const msg = aliveProc.errText || aliveErr.text.trim() || "Lost recording tracking; recorder may still be running.";
                root.error = msg;
                if (!trackingAlerted) {
                    trackingAlerted = true;
                    Quickshell.execDetached(["notify-send", "-u", "critical", "-a", "Screen Recording", "--", "Recording status uncertain", msg]);
                }
            }
        }
    }

    IpcHandler {
        target: "recording"
        function start(): void { root.start(); }
        function startManaged(): void { root.startManaged(); }
        function stop(): void { root.stop(); }
        function stopped(): void { root.markStopped(); }
    }

    Component.onCompleted: reattachProc.running = true

    Process {
        id: reattachProc
        property string outText: ""
        property string errText: ""
        command: ["bash", Quickshell.shellDir + "/scripts/record.sh", "status"]
        onStarted: { outText = ""; errText = ""; }
        stdout: StdioCollector { id: reattachOut; onStreamFinished: reattachProc.outText = text.trim() }
        stderr: StdioCollector { id: reattachErr; onStreamFinished: reattachProc.errText = text.trim() }
        onExited: code => {
            if (root.active || root.stopping) return;
            if (code === 0) {
                const raw = reattachProc.outText || reattachOut.text.trim();
                const elapsed = parseInt(raw, 10);
                root.begin(true);
                root.seconds = isNaN(elapsed) || elapsed < 0 ? 0 : elapsed;
            } else if (code === 2) {
                const msg = reattachProc.errText || reattachErr.text.trim() || "Lost recording tracking; recorder may still be running.";
                root.begin(true);
                root.error = msg;
                aliveProc.trackingAlerted = true;
                Quickshell.execDetached(["notify-send", "-u", "critical", "-a", "Screen Recording", "--", "Recording status uncertain", msg]);
            }
        }
    }
}
