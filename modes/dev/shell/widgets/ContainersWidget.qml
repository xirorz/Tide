import QtQuick
import QtQuick.Layouts
import "../components/Icons.js" as Icons
import ".."
import "../components"
import "../services"

// Containers & systemd services widget (small: 240 wide compact status dots, medium:
// 360 wide with Start/Stop and Restart actions for Docker/Podman containers plus user-
// listed systemd units from Settings → Widgets).
Item {
    id: cw
    property string size: "medium"
    readonly property bool small: size === "small"
    implicitWidth: Theme.s(small ? 240 : 360)
    implicitHeight: (small ? smallCol.implicitHeight : medCol.implicitHeight) + Theme.s(32)

    readonly property var info: Widgets.containersData || ({ runtime: "none", daemonUp: false, containers: [], services: [] })
    readonly property var containers: info.containers || []
    readonly property var services: info.services || []
    readonly property int runningContainers: containers.filter(c => c.running).length
    readonly property int totalCount: containers.length + services.length

    // ---------- small ----------
    ColumnLayout {
        id: smallCol
        visible: cw.small
        x: Theme.s(18); y: Theme.s(16)
        width: Theme.s(204)
        spacing: Theme.s(8)

        RowLayout {
            Layout.fillWidth: true
            Text { Layout.fillWidth: true; text: "Containers"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: Theme.s(12); font.weight: Font.DemiBold }
            Text {
                visible: cw.containers.length > 0
                text: cw.runningContainers + "/" + cw.containers.length
                color: Theme.muted; font.family: Theme.mono; font.pixelSize: Theme.s(11)
            }
        }

        Text {
            visible: cw.totalCount === 0
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: cw.info.runtime === "none" ? "No container runtime found." : (!cw.info.daemonUp ? (cw.info.runtime + " daemon is stopped.") : "Nothing running.")
            color: Theme.text2; font.family: Theme.sans; font.pixelSize: Theme.s(12)
        }

        Repeater {
            model: cw.small ? cw.containers.slice(0, 4) : []
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: Theme.s(8)
                Rectangle { width: Theme.s(7); height: Theme.s(7); radius: Theme.s(3.5); color: modelData.running ? Theme.accent : Theme.white(0.25) }
                Text { Layout.fillWidth: true; elide: Text.ElideRight; text: modelData.name; color: Theme.text; font.family: Theme.sans; font.pixelSize: Theme.s(12) }
                Text { text: modelData.state; color: modelData.running ? Theme.text2 : Theme.muted; font.family: Theme.mono; font.pixelSize: Theme.s(11) }
            }
        }

        Repeater {
            model: cw.small ? cw.services.slice(0, Math.max(0, 4 - Math.min(4, cw.containers.length))) : []
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: Theme.s(8)
                Rectangle { width: Theme.s(7); height: Theme.s(7); radius: Theme.s(3.5); color: modelData.active ? Theme.accent : Theme.red }
                Text { Layout.fillWidth: true; elide: Text.ElideRight; text: modelData.name; color: Theme.text; font.family: Theme.sans; font.pixelSize: Theme.s(12) }
                Text { text: modelData.state; color: modelData.active ? Theme.text2 : Theme.muted; font.family: Theme.mono; font.pixelSize: Theme.s(11) }
            }
        }
    }

    // ---------- medium ----------
    ColumnLayout {
        id: medCol
        visible: !cw.small
        x: Theme.s(18); y: Theme.s(16)
        width: Theme.s(324)
        spacing: Theme.s(10)

        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.s(8)
            Text { Layout.fillWidth: true; text: "Containers & services"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: Theme.s(12); font.weight: Font.DemiBold }
            Rectangle {
                visible: cw.info.runtime !== "none"
                implicitWidth: rtLbl.implicitWidth + Theme.s(12); implicitHeight: Theme.s(20); radius: Theme.s(6)
                color: cw.info.daemonUp ? Theme.accentSoft : Theme.white(0.08)
                Text {
                    id: rtLbl
                    anchors.centerIn: parent
                    text: cw.info.daemonUp ? (cw.info.runtime + " · " + cw.runningContainers + "/" + cw.containers.length) : (cw.info.runtime + " · off")
                    color: cw.info.daemonUp ? Theme.accent : Theme.muted
                    font.family: Theme.mono; font.pixelSize: Theme.s(10.5)
                }
            }
            HoverButton {
                implicitWidth: Theme.s(24); implicitHeight: Theme.s(24); radius: Theme.s(8)
                hoverFill: false
                color: hovered ? Theme.white(0.14) : Theme.white(0.06)
                onClicked: Widgets.refreshContainers()
                Icon { anchors.centerIn: parent; path: Icons.pRestart; size: Theme.s(12); color: Theme.muted }
            }
        }

        Text {
            visible: cw.totalCount === 0
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: cw.info.runtime === "none"
                ? "Install Docker or Podman, or add systemd units in Settings → Widgets."
                : (!cw.info.daemonUp
                    ? "The " + cw.info.runtime + " daemon isn't running. Start it or add systemd units in Settings → Widgets."
                    : "No containers yet. Add systemd units to watch in Settings → Widgets.")
            color: Theme.text2; font.family: Theme.sans; font.pixelSize: Theme.s(12)
        }

        Flickable {
            visible: cw.totalCount > 0
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(Theme.s(250), bodyCol.implicitHeight)
            contentHeight: bodyCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            WheelScroll {}

            ColumnLayout {
                id: bodyCol
                width: medCol.width
                spacing: Theme.s(8)

                Repeater {
                    model: !cw.small ? cw.containers : []
                    delegate: Item {
                        id: cnt
                        required property var modelData
                        Layout.fillWidth: true
                        implicitHeight: Theme.s(38)
                        HoverHandler { id: cntHov }

                        RowLayout {
                            anchors.fill: parent
                            spacing: Theme.s(8)
                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                width: Theme.s(8); height: Theme.s(8); radius: Theme.s(4)
                                color: cnt.modelData.running ? Theme.accent : Theme.white(0.28)
                            }
                            Column {
                                Layout.fillWidth: true
                                spacing: 1
                                Text {
                                    width: parent.width; elide: Text.ElideRight
                                    text: cnt.modelData.name
                                    color: Theme.text; font.family: Theme.sans; font.pixelSize: Theme.s(12.5); font.weight: Font.Medium
                                }
                                Text {
                                    width: parent.width; elide: Text.ElideRight
                                    text: cnt.modelData.image ? (cnt.modelData.status + " · " + cnt.modelData.image) : cnt.modelData.status
                                    color: Theme.muted; font.family: Theme.mono; font.pixelSize: Theme.s(10.5)
                                }
                            }
                            Row {
                                visible: cntHov.hovered && !Widgets.editing
                                spacing: Theme.s(4)
                                HoverButton {
                                    enabled: !Widgets.containersBusy
                                    implicitWidth: actTxt.implicitWidth + Theme.s(14); implicitHeight: Theme.s(24); radius: Theme.s(7)
                                    hoverFill: false
                                    color: cnt.modelData.running ? Theme.white(hovered ? 0.16 : 0.1) : Theme.accentSoft
                                    onClicked: Widgets.containerAction(cw.info.runtime, cnt.modelData.running ? "stop" : "start", cnt.modelData.name)
                                    Text {
                                        id: actTxt
                                        anchors.centerIn: parent
                                        text: cnt.modelData.running ? "Stop" : "Start"
                                        color: cnt.modelData.running ? Theme.text2 : Theme.accent
                                        font.family: Theme.sans; font.pixelSize: Theme.s(11); font.weight: Font.Medium
                                    }
                                }
                                HoverButton {
                                    visible: cnt.modelData.running
                                    enabled: !Widgets.containersBusy
                                    implicitWidth: Theme.s(24); implicitHeight: Theme.s(24); radius: Theme.s(7)
                                    hoverFill: false
                                    color: Theme.white(hovered ? 0.16 : 0.1)
                                    onClicked: Widgets.containerAction(cw.info.runtime, "restart", cnt.modelData.name)
                                    Icon { anchors.centerIn: parent; path: Icons.pRestart; size: Theme.s(12); color: Theme.text2 }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    visible: cw.containers.length > 0 && cw.services.length > 0
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Theme.white(0.08)
                }

                Repeater {
                    model: !cw.small ? cw.services : []
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.s(8)
                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            width: Theme.s(8); height: Theme.s(8); radius: Theme.s(4)
                            color: modelData.active ? Theme.accent : Theme.red
                        }
                        Column {
                            Layout.fillWidth: true
                            spacing: 1
                            Text { width: parent.width; elide: Text.ElideRight; text: modelData.name; color: Theme.text; font.family: Theme.sans; font.pixelSize: Theme.s(12.5); font.weight: Font.Medium }
                            Text { text: modelData.scope + " service"; color: Theme.muted; font.family: Theme.sans; font.pixelSize: Theme.s(10.5) }
                        }
                        Text { text: modelData.state; color: modelData.active ? Theme.text2 : Theme.red; font.family: Theme.mono; font.pixelSize: Theme.s(11) }
                    }
                }
            }
        }
    }
}
