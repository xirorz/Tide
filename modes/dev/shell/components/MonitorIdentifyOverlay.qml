import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import ".."
import "../services"

// Click-through overlay shown on every monitor when clicking Identify in
// Settings → Monitors. Displays each screen's index badge, port name, and mode.
PanelWindow {
    id: ov
    required property var modelData
    screen: modelData
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "tide-identify"
    color: "transparent"
    mask: Region {}

    readonly property var meta: IslandState.identifyInfo[modelData.name] || null
    readonly property int num: meta && meta.num ? meta.num : (Quickshell.screens.indexOf(modelData) + 1)
    readonly property string portName: meta && meta.name ? meta.name : modelData.name
    readonly property string modelLabel: meta && meta.model !== undefined ? String(meta.model || "") : String(modelData.model || "")
    readonly property string resLabel: meta && meta.res ? meta.res : (modelData.width + " × " + modelData.height)
    readonly property string subtitle: [modelLabel, resLabel].filter(x => x !== "").join(" · ")
    readonly property bool isMain: meta ? !!meta.main : (modelData.name === (Theme.monitor || (Quickshell.screens[0] ? Quickshell.screens[0].name : "")))
    readonly property bool selected: IslandState.identifySelected === modelData.name

    Item {
        id: card
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: Theme.s(44)
        width: row.implicitWidth + Theme.s(40)
        height: Math.max(Theme.s(84), row.implicitHeight + Theme.s(32))
        opacity: 0
        scale: Theme.reduceMotion ? 1 : 0.94

        Component.onCompleted: enterAnim.restart()
        ParallelAnimation {
            id: enterAnim
            NumberAnimation {
                target: card
                property: "opacity"
                from: 0; to: 1
                duration: Theme.reduceMotion ? 0 : Theme.durDrop
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.standard
            }
            NumberAnimation {
                target: card
                property: "scale"
                from: Theme.reduceMotion ? 1 : 0.94; to: 1
                duration: Theme.reduceMotion ? 0 : Theme.durDrop
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.standard
            }
        }

        Surface {
            id: bgSurface
            anchors.fill: parent
            kind: "panel"
            radius: Theme.s(22)
            useShadowLayer: false
        }
        Rectangle {
            anchors.fill: parent
            radius: bgSurface.rr
            color: "transparent"
            border.width: 2
            border.color: ov.selected ? Theme.accent : Theme.white(0.18)
            antialiasing: true
        }

        RowLayout {
            id: row
            anchors.centerIn: parent
            spacing: Theme.s(18)

            Rectangle {
                Layout.preferredWidth: Theme.s(56)
                Layout.preferredHeight: Theme.s(56)
                radius: Theme.s(16)
                color: ov.selected ? Theme.accent : Theme.white(0.12)
                Text {
                    anchors.centerIn: parent
                    text: String(ov.num)
                    color: ov.selected ? Theme.ink : Theme.text
                    font.family: Theme.mono
                    font.pixelSize: Theme.s(26)
                    font.weight: Font.Bold
                }
            }

            Column {
                spacing: Theme.s(4)
                Row {
                    spacing: Theme.s(10)
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: ov.portName
                        color: Theme.text
                        font.family: Theme.sans
                        font.pixelSize: Theme.s(26)
                        font.weight: Font.Bold
                    }
                    Rectangle {
                        visible: ov.isMain
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: mainTxt.implicitWidth + Theme.s(16)
                        implicitHeight: Theme.s(24)
                        radius: Theme.s(12)
                        color: Theme.accentSoft
                        border.width: 1
                        border.color: Theme.accentLine
                        Text {
                            id: mainTxt
                            anchors.centerIn: parent
                            text: "Main"
                            color: Theme.accent
                            font.family: Theme.sans
                            font.pixelSize: Theme.s(12)
                            font.weight: Font.DemiBold
                        }
                    }
                }
                Text {
                    visible: ov.subtitle !== ""
                    text: ov.subtitle
                    color: Theme.text2
                    font.family: Theme.mono
                    font.pixelSize: Theme.s(13)
                }
            }
        }
    }
}
