import QtQuick
import QtQuick.Layouts
import ".."

// Clip a full-size layout while its allocated height changes. Retain
// the children during collapse, then release optional loaders and rows.
Item {
    id: fold
    required property bool expanded
    property alias spacing: contents.spacing
    default property alias rows: contents.data
    readonly property bool mounted: expanded || motion.position > 0
    PanelReveal { id: motion; open: fold.expanded }
    visible: mounted
    enabled: expanded
    opacity: motion.position
    clip: motion.position < 1
    Layout.fillWidth: true
    // Cancel the ColumnLayout gap progressively instead of snapping it at zero.
    Layout.bottomMargin: Theme.reduceMotion ? 0 : -(1 - motion.position) * (parent ? parent.spacing : 0)
    implicitHeight: contents.implicitHeight * (Theme.reduceMotion ? 1 : motion.position)
    ColumnLayout {
        id: contents
        width: parent.width
        spacing: 0
    }
}
