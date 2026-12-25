import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import ".."
import "../components"
import "../services"

// Countdown / Pomodoro timer widget (small: 220 wide progress ring, medium: 320 wide
// with quick presets, +/- 1m nudge, and Start/Pause/Reset). State lives in Widgets.qml
// so resizing doesn't interrupt an active countdown.
Item {
    id: tw
    property string size: "medium"
    readonly property bool small: size === "small"
    implicitWidth: Theme.s(small ? 220 : 320)
    implicitHeight: (small ? smallCol.implicitHeight : medCol.implicitHeight) + Theme.s(32)

    readonly property real progress: Widgets.timerTotalSec > 0 ? Math.max(0, Math.min(1, Widgets.timerLeftSec / Widgets.timerTotalSec)) : 0

    function fmt(sec) {
        const s = Math.max(0, Math.floor(sec));
        const h = Math.floor(s / 3600);
        const m = Math.floor((s % 3600) / 60);
        const r = s % 60;
        if (h > 0) return h + ":" + String(m).padStart(2, "0") + ":" + String(r).padStart(2, "0");
        return String(m).padStart(2, "0") + ":" + String(r).padStart(2, "0");
    }

    // ---------- small ----------
    ColumnLayout {
        id: smallCol
        visible: tw.small
        x: Theme.s(18); y: Theme.s(16)
        width: Theme.s(184)
        spacing: Theme.s(12)

        RowLayout {
            Layout.fillWidth: true
            Text { Layout.fillWidth: true; text: "Timer"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: Theme.s(12); font.weight: Font.DemiBold }
            Text { text: Widgets.timerRunning ? "Running" : (Widgets.timerLeftSec < Widgets.timerTotalSec ? "Paused" : "Ready"); color: Widgets.timerRunning ? Theme.accent : Theme.muted; font.family: Theme.sans; font.pixelSize: Theme.s(11) }
        }

        Item {
            Layout.alignment: Qt.AlignHCenter
            width: Theme.s(92); height: Theme.s(92)
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: "transparent"; strokeColor: Theme.white(0.14); strokeWidth: Theme.s(5)
                    PathAngleArc { centerX: Theme.s(46); centerY: Theme.s(46); radiusX: Theme.s(41); radiusY: Theme.s(41); startAngle: 0; sweepAngle: 360 }
                }
                ShapePath {
                    fillColor: "transparent"; strokeWidth: Theme.s(5); capStyle: ShapePath.RoundCap
                    strokeColor: tw.progress <= 0 ? "transparent" : Theme.accent
                    PathAngleArc { centerX: Theme.s(46); centerY: Theme.s(46); radiusX: Theme.s(41); radiusY: Theme.s(41); startAngle: -90; sweepAngle: 360 * tw.progress }
                }
            }
            Text {
                anchors.centerIn: parent
                text: tw.fmt(Widgets.timerLeftSec)
                color: Theme.text
                font.family: Theme.mono
                font.pixelSize: Theme.s(18)
                font.weight: Font.DemiBold
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.s(6)
            HoverButton {
                Layout.fillWidth: true
                implicitHeight: Theme.s(28); radius: Theme.s(8)
                hoverFill: false
                color: Widgets.timerRunning ? Theme.white(hovered ? 0.16 : 0.1) : (hovered ? Qt.lighter(Theme.accent, 1.12) : Theme.accent)
                onClicked: Widgets.timerToggle()
                Text { anchors.centerIn: parent; text: Widgets.timerRunning ? "Pause" : "Start"; color: Widgets.timerRunning ? Theme.text : Theme.ink; font.family: Theme.sans; font.pixelSize: Theme.s(11.5); font.weight: Font.DemiBold }
            }
            HoverButton {
                implicitWidth: Theme.s(56); implicitHeight: Theme.s(28); radius: Theme.s(8)
                hoverFill: false
                color: Theme.white(hovered ? 0.14 : 0.08)
                onClicked: Widgets.timerReset()
                Text { anchors.centerIn: parent; text: "Reset"; color: Theme.text2; font.family: Theme.sans; font.pixelSize: Theme.s(11.5) }
            }
        }
    }

    // ---------- medium ----------
    ColumnLayout {
        id: medCol
        visible: !tw.small
        x: Theme.s(18); y: Theme.s(16)
        width: Theme.s(284)
        spacing: Theme.s(12)

        RowLayout {
            Layout.fillWidth: true
            Text { Layout.fillWidth: true; text: "Timer"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: Theme.s(12); font.weight: Font.DemiBold }
            Text { text: Widgets.timerRunning ? "Running" : (Widgets.timerLeftSec < Widgets.timerTotalSec ? "Paused" : "Ready"); color: Widgets.timerRunning ? Theme.accent : Theme.muted; font.family: Theme.sans; font.pixelSize: Theme.s(11) }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.s(8)
            Text {
                Layout.fillWidth: true
                text: tw.fmt(Widgets.timerLeftSec)
                color: Theme.text
                font.family: Theme.mono
                font.pixelSize: Theme.s(36)
                font.weight: Font.Light
            }
            Row {
                spacing: Theme.s(4)
                HoverButton {
                    implicitWidth: Theme.s(34); implicitHeight: Theme.s(26); radius: Theme.s(8)
                    hoverFill: false
                    color: Theme.white(hovered ? 0.14 : 0.08)
                    onClicked: Widgets.timerAdjust(-60)
                    Text { anchors.centerIn: parent; text: "-1m"; color: Theme.text2; font.family: Theme.mono; font.pixelSize: Theme.s(11) }
                }
                HoverButton {
                    implicitWidth: Theme.s(34); implicitHeight: Theme.s(26); radius: Theme.s(8)
                    hoverFill: false
                    color: Theme.white(hovered ? 0.14 : 0.08)
                    onClicked: Widgets.timerAdjust(60)
                    Text { anchors.centerIn: parent; text: "+1m"; color: Theme.text2; font.family: Theme.mono; font.pixelSize: Theme.s(11) }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Theme.s(4); radius: Theme.s(2)
            color: Theme.white(0.14)
            Rectangle {
                width: parent.width * tw.progress
                height: parent.height; radius: parent.radius
                color: Theme.accent
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.s(6)
            Repeater {
                model: [5, 15, 25, 45]
                delegate: HoverButton {
                    required property int modelData
                    readonly property bool sel: !Widgets.timerRunning && Widgets.timerTotalSec === modelData * 60 && Widgets.timerLeftSec === Widgets.timerTotalSec
                    Layout.fillWidth: true
                    implicitHeight: Theme.s(26); radius: Theme.s(8)
                    hoverFill: false
                    color: sel ? Theme.accentSoft : Theme.white(hovered ? 0.14 : 0.07)
                    onClicked: Widgets.timerSet(modelData)
                    Text {
                        anchors.centerIn: parent
                        text: parent.modelData + "m"
                        color: parent.sel ? Theme.accent : Theme.text2
                        font.family: Theme.mono; font.pixelSize: Theme.s(11)
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.s(8)
            HoverButton {
                Layout.fillWidth: true
                implicitHeight: Theme.s(32); radius: Theme.s(9)
                hoverFill: false
                color: Widgets.timerRunning ? Theme.white(hovered ? 0.16 : 0.1) : (hovered ? Qt.lighter(Theme.accent, 1.12) : Theme.accent)
                onClicked: Widgets.timerToggle()
                Text {
                    anchors.centerIn: parent
                    text: Widgets.timerRunning ? "Pause" : (Widgets.timerLeftSec < Widgets.timerTotalSec && Widgets.timerLeftSec > 0 ? "Resume" : "Start")
                    color: Widgets.timerRunning ? Theme.text : Theme.ink
                    font.family: Theme.sans; font.pixelSize: Theme.s(12); font.weight: Font.DemiBold
                }
            }
            HoverButton {
                implicitWidth: Theme.s(74); implicitHeight: Theme.s(32); radius: Theme.s(9)
                hoverFill: false
                color: Theme.white(hovered ? 0.14 : 0.08)
                onClicked: Widgets.timerReset()
                Text { anchors.centerIn: parent; text: "Reset"; color: Theme.text2; font.family: Theme.sans; font.pixelSize: Theme.s(12) }
            }
        }
    }
}
