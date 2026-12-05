import QtQuick
import ".."

// A 220px range slider in the accent (like the design's accent-colored input range).
// `value` follows the setting; dragging reports moved(v) live and released(v) at the end.
Item {
    id: sl
    property real from: 0
    property real to: 1
    property real step: 1
    property real value: 0
    signal moved(real v)
    signal released(real v)
    implicitWidth: Theme.s(220)
    implicitHeight: Theme.s(22)
    readonly property real shown: ma.pressed ? dragV : value
    property real dragV: 0
    readonly property real frac: to > from ? Math.max(0, Math.min(1, (shown - from) / (to - from))) : 0

    function at(x) {
        const pad = Theme.s(8);
        const span = Math.max(1, width - pad * 2);
        const f = Math.max(0, Math.min(1, (x - pad) / span));
        const raw = from + f * (to - from);
        const stepped = step > 0 ? from + Math.round((raw - from) / step) * step : raw;
        return Math.max(from, Math.min(to, stepped));
    }
    Rectangle {
        x: Theme.s(8); width: parent.width - Theme.s(16)
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.s(4); radius: Theme.s(2)
        color: Theme.white(0.15)
        Rectangle { width: parent.width * sl.frac; height: parent.height; radius: Theme.s(2); color: Theme.accent }
    }
    Rectangle {
        x: Theme.s(8) + (sl.width - Theme.s(16)) * sl.frac - width / 2
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.s(16); height: Theme.s(16); radius: Theme.s(8)
        color: Theme.text
        border.width: 3
        border.color: Theme.accent
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onPressed: mouse => { sl.dragV = sl.at(mouse.x); sl.moved(sl.dragV); }
        onPositionChanged: mouse => { if (pressed) { const v = sl.at(mouse.x); if (v !== sl.dragV) { sl.dragV = v; sl.moved(v); } } }
        onReleased: sl.released(sl.dragV)
    }
}
