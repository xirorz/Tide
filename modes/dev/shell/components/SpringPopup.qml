import QtQuick
import ".."

// Keep popups mounted while the spring returns to zero. Actions are disabled
// immediately. Data-backed dialogs can retain their last display value on exit.
Rectangle {
    id: popup
    property var payload: null
    property bool presented: payload !== null && payload !== undefined
    property var displayData: null
    property bool backdrop: false
    readonly property real progress: motion.position
    readonly property real contentScale: motion.panelScale
    readonly property real slide: motion.offsetY
    signal dismissed()

    onPayloadChanged: if (payload != null) displayData = payload
    Component.onCompleted: if (payload != null) displayData = payload
    PanelReveal {
        id: motion
        open: popup.presented
        // A same-frame close can settle without a position change.
        onRunningChanged: if (!running && !open && position === 0) {
            popup.displayData = null;
            popup.dismissed();
        }
    }
    visible: presented || progress > 0
    enabled: presented
    opacity: progress
    color: "transparent"
    scale: backdrop ? 1 : contentScale
    transform: Translate { y: popup.backdrop ? 0 : popup.slide }
}
