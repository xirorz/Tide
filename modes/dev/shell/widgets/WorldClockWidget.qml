import QtQuick
import QtQuick.Layouts
import ".."
import "../services"

// World clock widget (small: 220 wide compact times, medium: 340 wide with day &
// relative offset). Zones are configured in Settings → Widgets and computed offline via
// scripts/worldclock.py (Python stdlib zoneinfo).
Item {
    id: wc
    property string size: "medium"
    readonly property bool small: size === "small"
    implicitWidth: Theme.s(small ? 220 : 340)
    implicitHeight: (small ? smallCol.implicitHeight : medCol.implicitHeight) + Theme.s(32)

    // ---------- small ----------
    ColumnLayout {
        id: smallCol
        visible: wc.small
        x: Theme.s(18); y: Theme.s(16)
        width: Theme.s(184)
        spacing: Theme.s(8)

        Text { text: "World clock"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: Theme.s(12); font.weight: Font.DemiBold }
        Text { visible: Widgets.clockTimes.length === 0; text: "Add cities in Settings."; color: Theme.text2; font.family: Theme.sans; font.pixelSize: Theme.s(12) }

        Repeater {
            model: wc.small ? Widgets.clockTimes : []
            delegate: RowLayout {
                required property var modelData
                Layout.fillWidth: true
                spacing: Theme.s(6)
                Text {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: modelData.label
                    color: Theme.text
                    font.family: Theme.sans; font.pixelSize: Theme.s(12)
                }
                Text {
                    text: modelData.time + (modelData.ampm ? " " + modelData.ampm : "")
                    color: Theme.text2
                    font.family: Theme.mono; font.pixelSize: Theme.s(12)
                }
            }
        }
    }

    // ---------- medium ----------
    ColumnLayout {
        id: medCol
        visible: !wc.small
        x: Theme.s(18); y: Theme.s(16)
        width: Theme.s(304)
        spacing: Theme.s(10)

        RowLayout {
            Layout.fillWidth: true
            Text { Layout.fillWidth: true; text: "World clock"; color: Theme.soft; font.family: Theme.sans; font.pixelSize: Theme.s(12); font.weight: Font.DemiBold }
            Text { visible: Widgets.clockTimes.length > 0; text: Widgets.clock24h ? "24h" : "12h"; color: Theme.muted; font.family: Theme.mono; font.pixelSize: Theme.s(11) }
        }

        Text {
            visible: Widgets.clockTimes.length === 0
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: "No cities configured. Add time zones in Settings → Widgets."
            color: Theme.text2; font.family: Theme.sans; font.pixelSize: Theme.s(12)
        }

        Repeater {
            model: !wc.small ? Widgets.clockTimes : []
            delegate: ColumnLayout {
                id: crow
                required property var modelData
                required property int index
                Layout.fillWidth: true
                spacing: Theme.s(8)
                Rectangle { visible: crow.index > 0; Layout.fillWidth: true; implicitHeight: 1; color: Theme.white(0.08) }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.s(8)
                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        width: Theme.s(7); height: Theme.s(7); radius: Theme.s(3.5)
                        color: crow.modelData.isDay ? Theme.accent : Theme.white(0.28)
                    }
                    Column {
                        Layout.fillWidth: true
                        spacing: 1
                        Text {
                            width: parent.width; elide: Text.ElideRight
                            text: crow.modelData.label
                            color: Theme.text
                            font.family: Theme.sans; font.pixelSize: Theme.s(13); font.weight: Font.Medium
                        }
                        Text {
                            text: crow.modelData.day + " · " + crow.modelData.offset + (crow.modelData.tzAbbr ? " · " + crow.modelData.tzAbbr : "")
                            color: Theme.muted
                            font.family: Theme.sans; font.pixelSize: Theme.s(11)
                        }
                    }
                    Row {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: Theme.s(3)
                        Text {
                            id: mainTm
                            text: crow.modelData.time
                            color: Theme.text
                            font.family: Theme.mono; font.pixelSize: Theme.s(16); font.weight: Font.Medium
                        }
                        Text {
                            visible: !!crow.modelData.ampm
                            anchors.baseline: mainTm.baseline
                            text: crow.modelData.ampm
                            color: Theme.muted
                            font.family: Theme.mono; font.pixelSize: Theme.s(10.5)
                        }
                    }
                }
            }
        }
    }
}
