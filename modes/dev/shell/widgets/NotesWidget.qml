import QtQuick
import QtQuick.Layouts
import "../components/Icons.js" as Icons
import ".."
import "../components"
import "../services"

// Multi-instance Sticky Notes + Checklist widget (~/.local/state/tide/sticky-notes.json).
// Each note can switch between freeform text and interactive checklist items, rename its
// title, cycle a subtle color tint, or spawn another sticky note right from its header.
Item {
    id: nw
    property string noteId: "notes"
    property real boxW: 340
    property real boxH: 170
    implicitWidth: Theme.s(boxW)
    implicitHeight: Theme.s(boxH)

    readonly property var note: Widgets.noteData(noteId)
    readonly property bool isList: note.mode === "list"
    readonly property bool hasDone: isList && note.items.some(it => it.done)
    readonly property color tintColor: {
        const t = note.tint;
        if (t === "accent") return Theme.accent;
        if (t === "amber") return "#F59E0B";
        if (t === "sage") return "#34D399";
        if (t === "sky") return "#38BDF8";
        if (t === "rose") return "#FB7185";
        return "transparent";
    }

    // subtle sticky-note tint overlay (keeps Theme card glass/dark base intact)
    Rectangle {
        visible: nw.note.tint !== ""
        anchors.fill: parent
        radius: Theme.s(22)
        color: Qt.rgba(nw.tintColor.r, nw.tintColor.g, nw.tintColor.b, 0.08)
        border.width: 1
        border.color: Qt.rgba(nw.tintColor.r, nw.tintColor.g, nw.tintColor.b, 0.22)
    }

    // header: editable title + tint dot + mode switch (text / checklist) + new sticky note
    RowLayout {
        id: hdr
        x: Theme.s(16); y: Theme.s(12)
        width: nw.implicitWidth - Theme.s(32)
        height: Theme.s(26)
        spacing: Theme.s(6)

        TextInput {
            id: titleIn
            Layout.fillWidth: true
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            text: nw.note.title
            color: Theme.soft
            font.family: Theme.sans
            font.pixelSize: Theme.s(12)
            font.weight: Font.DemiBold
            selectByMouse: true
            selectionColor: Theme.white(0.2)
            enabled: !Widgets.editing
            onEditingFinished: {
                const next = text.trim() || "Sticky note";
                if (next !== nw.note.title) Widgets.updateNote(nw.noteId, { title: next });
            }
            Connections {
                target: nw
                function onNoteChanged() {
                    if (!titleIn.activeFocus && titleIn.text !== nw.note.title) titleIn.text = nw.note.title;
                }
            }
        }

        // tint cycle dot
        HoverButton {
            visible: !Widgets.editing
            implicitWidth: Theme.s(22); implicitHeight: Theme.s(22); radius: Theme.s(11)
            hoverFill: false
            color: hovered ? Theme.white(0.14) : "transparent"
            onClicked: Widgets.cycleNoteTint(nw.noteId)
            Rectangle {
                anchors.centerIn: parent
                width: Theme.s(10); height: Theme.s(10); radius: Theme.s(5)
                color: nw.note.tint === "" ? Theme.white(0.32) : nw.tintColor
                border.width: 1
                border.color: Theme.white(0.3)
            }
        }

        // toggle between freeform notes and checklist
        HoverButton {
            visible: !Widgets.editing
            implicitWidth: Theme.s(24); implicitHeight: Theme.s(24); radius: Theme.s(8)
            hoverFill: false
            color: nw.isList ? Theme.accentSoft : hovered ? Theme.white(0.14) : "transparent"
            onClicked: Widgets.setNoteMode(nw.noteId, nw.isList ? "text" : "list")
            Icon {
                anchors.centerIn: parent
                path: nw.isList ? "M5 7 H9 M5 12 H9 M5 17 H9 M12 7 H19 M12 12 H19 M12 17 H19" : "M5 6 L8 9 L12 4 M14 7 H19 M5 15 L8 18 L12 13 M14 16 H19"
                size: Theme.s(13)
                color: nw.isList ? Theme.accent : Theme.muted
            }
        }

        // spawn another sticky note
        HoverButton {
            visible: !Widgets.editing
            implicitWidth: Theme.s(24); implicitHeight: Theme.s(24); radius: Theme.s(8)
            hoverFill: false
            color: hovered ? Theme.white(0.14) : "transparent"
            onClicked: Widgets.add("notes")
            Icon {
                anchors.centerIn: parent
                path: "M12 5 V19 M5 12 H19"
                size: Theme.s(13)
                color: Theme.muted
            }
        }
    }

    // ---------- mode: freeform text ----------
    Flickable {
        id: fl
        visible: !nw.isList
        x: Theme.s(16); y: Theme.s(44)
        width: nw.implicitWidth - Theme.s(32)
        height: Math.max(0, nw.implicitHeight - Theme.s(44) - Theme.s(14))
        contentHeight: pad.contentHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        WheelScroll {}
        TextEdit {
            id: pad
            width: fl.width
            wrapMode: TextEdit.Wrap
            text: nw.note.text
            color: Theme.text
            font.family: Theme.sans
            font.pixelSize: Theme.s(13)
            selectByMouse: true
            selectionColor: Theme.white(0.2)
            enabled: !Widgets.editing
            onTextChanged: if (text !== nw.note.text) Widgets.updateNote(nw.noteId, { text: text })
            onCursorRectangleChanged: if (cursorRectangle.y + cursorRectangle.height > fl.contentY + fl.height) fl.contentY = cursorRectangle.y + cursorRectangle.height - fl.height
            Connections {
                target: nw
                function onNoteChanged() {
                    if (!pad.activeFocus && pad.text !== nw.note.text) pad.text = nw.note.text;
                }
            }
            Text { visible: !pad.text && !pad.activeFocus; text: "Jot something down…"; color: Theme.dim; font: pad.font }
        }
    }

    // ---------- mode: checklist ----------
    Item {
        visible: nw.isList
        x: Theme.s(16); y: Theme.s(44)
        width: nw.implicitWidth - Theme.s(32)
        height: Math.max(0, nw.implicitHeight - Theme.s(44) - Theme.s(12))

        Flickable {
            id: listFl
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: addRow.top
            anchors.bottomMargin: Theme.s(6)
            contentHeight: listCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            WheelScroll {}

            Column {
                id: listCol
                width: listFl.width
                spacing: Theme.s(4)

                Text {
                    visible: nw.note.items.length === 0
                    width: parent.width
                    topPadding: Theme.s(4)
                    text: "No tasks yet — add one below."
                    color: Theme.dim
                    font.family: Theme.sans
                    font.pixelSize: Theme.s(12)
                }

                Repeater {
                    model: nw.note.items
                    delegate: Item {
                        id: taskRow
                        required property var modelData
                        width: listCol.width
                        height: Math.max(Theme.s(26), taskTxt.implicitHeight + Theme.s(6))
                        HoverHandler { id: rowHov }

                        HoverButton {
                            anchors.left: parent.left
                            anchors.right: delBtn.left
                            anchors.rightMargin: Theme.s(4)
                            anchors.verticalCenter: parent.verticalCenter
                            height: parent.height
                            radius: Theme.s(8)
                            enabled: !Widgets.editing
                            onClicked: Widgets.toggleNoteItem(nw.noteId, taskRow.modelData.id)
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.s(4)
                                anchors.rightMargin: Theme.s(4)
                                spacing: Theme.s(8)
                                Rectangle {
                                    Layout.alignment: Qt.AlignVCenter
                                    width: Theme.s(16); height: Theme.s(16); radius: Theme.s(5)
                                    color: taskRow.modelData.done ? Theme.accent : "transparent"
                                    border.width: 1.5
                                    border.color: taskRow.modelData.done ? Theme.accent : Theme.white(0.35)
                                    Icon {
                                        visible: !!taskRow.modelData.done
                                        anchors.centerIn: parent
                                        path: Icons.check
                                        size: Theme.s(11)
                                        stroke: 2.4
                                        color: Theme.ink
                                    }
                                }
                                Text {
                                    id: taskTxt
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    wrapMode: Text.WordWrap
                                    text: taskRow.modelData.text
                                    color: taskRow.modelData.done ? Theme.muted : Theme.text
                                    font.family: Theme.sans
                                    font.pixelSize: Theme.s(12.5)
                                    font.strikeout: !!taskRow.modelData.done
                                }
                            }
                        }

                        HoverButton {
                            id: delBtn
                            visible: !Widgets.editing && rowHov.hovered
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.s(22); height: Theme.s(22); radius: Theme.s(6)
                            onClicked: Widgets.removeNoteItem(nw.noteId, taskRow.modelData.id)
                            Icon { anchors.centerIn: parent; path: Icons.close; size: Theme.s(11); color: Theme.muted }
                        }
                    }
                }
            }
        }

        RowLayout {
            id: addRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Theme.s(28)
            spacing: Theme.s(6)

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: Theme.s(8)
                color: taskIn.activeFocus ? Qt.rgba(0, 0, 0, 0.32) : Theme.white(0.06)
                border.width: 1
                border.color: taskIn.activeFocus ? Theme.accentLine : Theme.white(0.08)
                TextInput {
                    id: taskIn
                    anchors.fill: parent
                    anchors.leftMargin: Theme.s(8); anchors.rightMargin: Theme.s(8)
                    verticalAlignment: TextInput.AlignVCenter
                    clip: true
                    color: Theme.text
                    font.family: Theme.sans
                    font.pixelSize: Theme.s(12)
                    enabled: !Widgets.editing
                    onAccepted: {
                        Widgets.addNoteItem(nw.noteId, text);
                        text = "";
                    }
                    Text { visible: !taskIn.text && !taskIn.activeFocus; anchors.verticalCenter: parent.verticalCenter; text: "Add a task…"; color: Theme.dim; font: taskIn.font }
                }
            }

            HoverButton {
                visible: nw.hasDone && !Widgets.editing
                implicitWidth: clrLbl.implicitWidth + Theme.s(14)
                Layout.fillHeight: true
                radius: Theme.s(8)
                color: Theme.white(0.08)
                onClicked: Widgets.clearDoneNoteItems(nw.noteId)
                Text { id: clrLbl; anchors.centerIn: parent; text: "Clear done"; color: Theme.text2; font.family: Theme.sans; font.pixelSize: Theme.s(11) }
            }
        }
    }
}
