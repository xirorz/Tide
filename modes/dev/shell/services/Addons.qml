pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Discovers optional local add-ons at startup without static imports.
Singleton {
    id: root
    property bool hasAi: false
    property bool hasVoice: false
    property bool hasTablets: false
    property bool hasRgb: false
    property bool hasMovie: false
    property bool hasHdr: false
    property var ai: null
    property var voice: null
    property var tablets: null
    property var rgb: null
    property var movie: null
    property var hdr: null

    readonly property bool aiEnabled: hasAi && !!ai && !!ai.enabled
    readonly property bool aiOpen: aiEnabled && !!ai.open
    readonly property bool aiLiveActive: aiEnabled && !!ai.liveActive
    readonly property bool aiLiveAvailable: aiEnabled && !!ai.liveAvailable
    readonly property bool aiCanCall: aiEnabled && !!ai.canCall
    readonly property string aiStage: aiLiveActive && ai.stage ? ai.stage : ""
    readonly property bool aiHasTerm: aiLiveActive && !!ai.hasTerm
    readonly property string aiName: aiEnabled && ai.name ? ai.name : ""

    readonly property string voiceState: hasVoice && !!voice && voice.state ? voice.state : "idle"
    readonly property string voiceTime: hasVoice && !!voice && voice.time ? voice.time : "0:00"
    readonly property string voiceDoneText: hasVoice && !!voice && voice.doneText ? voice.doneText : ""

    readonly property bool tabletHasPlugins: hasTablets && !!tablets && !!tablets.hasPlugins
    readonly property var tabletActive: hasTablets && !!tablets ? tablets.active : null
    readonly property bool rgbOk: hasRgb && !!rgb && !!rgb.ok

    function toggleAi() { if (ai && ai.toggle) ai.toggle(); }
    function startAi(manual) { if (ai && ai.start) ai.start(manual); }
    function stopVoice() { if (voice && voice.stop) voice.stop(); }
    function checkTablets() { if (tablets && tablets.check) tablets.check(); }

    function _load(relPath, onReady) {
        const comp = Qt.createComponent(Qt.resolvedUrl("../" + relPath));
        function finish() {
            if (comp.status === Component.Ready) {
                const obj = comp.createObject(root);
                if (obj) onReady(obj);
                else console.warn("Addons: failed to instantiate " + relPath);
            } else if (comp.status === Component.Error) {
                console.warn("Addons: failed to load " + relPath + ": " + comp.errorString());
            }
        }
        if (comp.status === Component.Loading) comp.statusChanged.connect(finish);
        else finish();
    }

    Process {
        running: true
        command: ["test", "-f", Quickshell.shellDir + "/eve/EveAddon.qml"]
        onExited: code => {
            if (code === 0) {
                root._load("eve/EveAddon.qml", obj => { root.ai = obj; root.hasAi = true; });
            }
        }
    }

    Process {
        running: true
        command: ["test", "-f", Quickshell.shellDir + "/island/VoiceAddon.qml"]
        onExited: code => {
            if (code === 0) {
                root._load("island/VoiceAddon.qml", obj => { root.voice = obj; root.hasVoice = true; });
            }
        }
    }

    Process {
        running: true
        command: ["test", "-f", Quickshell.shellDir + "/services/TabletAddon.qml"]
        onExited: code => {
            if (code === 0) {
                root._load("services/TabletAddon.qml", obj => { root.tablets = obj; root.hasTablets = true; });
            }
        }
    }

    Process {
        running: true
        command: ["test", "-f", Quickshell.shellDir + "/services/RgbAddon.qml"]
        onExited: code => {
            if (code === 0) {
                root._load("services/RgbAddon.qml", obj => { root.rgb = obj; root.hasRgb = true; });
            }
        }
    }

    Process {
        running: true
        command: ["test", "-f", Quickshell.shellDir + "/services/MovieAddon.qml"]
        onExited: code => {
            if (code === 0) {
                root._load("services/MovieAddon.qml", obj => { root.movie = obj; root.hasMovie = true; });
            }
        }
    }

    Process {
        running: true
        command: ["test", "-f", Quickshell.shellDir + "/services/HdrAddon.qml"]
        onExited: code => {
            if (code === 0) {
                root._load("services/HdrAddon.qml", obj => { root.hdr = obj; root.hasHdr = true; });
            }
        }
    }
}
