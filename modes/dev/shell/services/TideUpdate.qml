pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Tide updates are explicit and independent of the package manager.
Singleton {
    id: root
    readonly property string tool: Quickshell.shellDir + "/../../../bin/tide-update"
    property var status: ({state: "idle", message: "Not checked yet"})
    readonly property bool checking: checker.running
    readonly property bool available: status.state === "available"
    readonly property bool installing: status.state === "installing"
    property real started: 0

    function check() {
        if (!checking && !installing) checker.running = true;
    }
    Process {
        id: checker
        command: ["python3", "-I", root.tool]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text);
                    // Keep the completion message through a QML reload and initial check.
                    if (data.state === "current" && root.status.state === "installed"
                        && root.status.head === data.head && Date.now() - root.started < 120000) return;
                    root.status = data;
                }
                catch (e) { root.status = {state: "error", message: "Tide check failed · try again"}; }
            }
        }
    }

    function install() {
        if (!available || checking || Updates.phase !== "list" || Updates.dryRun) return;
        const args = ["python3", "-I", tool, "--install", status.head, status.target];
        started = Date.now();
        status = {state: "installing", message: "Updating Tide…"};
        // Git may replace this very file and trigger a shell reload.
        Quickshell.execDetached(args);
    }

    FileView {
        id: result
        path: Updates.dir + "/tide.json"
        printErrors: false
        onLoaded: {
            try {
                const data = JSON.parse(text());
                if (data.time < root.started || Date.now() - data.time > 120000) return;
                if (!root.installing && root.status.state !== "idle"
                    && !(data.state === "installed" && root.status.state === "current" && data.head === root.status.head)) return;
                root.started = data.time;
                root.status = data;
            } catch (e) {}
        }
    }
    Timer {
        interval: 500; repeat: true; running: root.installing
        onTriggered: {
            if (Date.now() - root.started > 120000)
                root.status = {state: "error", message: "Update unconfirmed · check again"};
            else result.reload();
        }
    }
}
