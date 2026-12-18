pragma ComponentBehavior: Bound
import QtQuick

Item {
    id: pane
    required property real radius
    required property real density

    Loader {
        id: optics
        anchors.fill: parent
        active: GraphicsInfo.api !== GraphicsInfo.Software
        sourceComponent: ShaderEffect {
            readonly property vector2d extent: Qt.vector2d(width, height)
            readonly property real corner: pane.radius
            readonly property real density: pane.density
            fragmentShader: Qt.resolvedUrl("aero-white.frag.qsb")
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: !optics.item || (optics.item as ShaderEffect).status === ShaderEffect.Error
        radius: pane.radius
        color: Qt.rgba(0.11, 0.11, 0.11, pane.density)
        border.color: Qt.rgba(1, 1, 1, 0.46)
    }
}
