import QtQuick
import Quickshell
import Quickshell.Wayland
import "components"
import "services"

// Glass mode only: the surfaces' drop shadows in their own layer, under the shell.
// Hyprland blurs the "tide-shell" layer wherever it is more than 40% opaque; a shadow
// stacked on the screen dim crosses that and showed as a blurred ring. This layer has
// no blur rule, so shadows here never blur.
PanelWindow {
    id: sw
    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    mask: Region {}
    WlrLayershell.namespace: "tide-shadows"
    WlrLayershell.layer: (IslandState.ccOpen || IslandState.settingsOpen || IslandState.isTool(IslandState.mode)) ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    function effOpacity(it) {
        let a = 1;
        for (let cur = it; cur; cur = cur.parent) {
            if (!cur.visible) return 0;
            a *= cur.opacity;
            if (a <= 0) return 0;
        }
        return a;
    }

    Repeater {
        model: Shadows.items
        delegate: SurfaceShadow {
            id: d
            required property var modelData
            readonly property var src: modelData
            visible: !!src && src.visible && !!src.QsWindow.window && src.QsWindow.window.screen === sw.screen
            w: src ? src.width : 0
            h: src ? src.height : 0
            radius: src ? src.rr : 0
            spec: src ? src.spec : ({ sy: 0, sb: 0, sa: 0 })
            property bool tracking: false
            function sync() {
                if (!d.src || !d.visible) { d.opacity = 0; return; }
                const p = d.src.mapToItem(null, 0, 0);
                d.x = p.x;
                d.y = p.y;
                d.opacity = sw.effOpacity(d.src);
            }
            function poke() {
                sync();
                if (d.visible) {
                    tracking = true;
                    trackStop.restart();
                } else {
                    tracking = false;
                    trackStop.stop();
                }
            }
            Timer {
                id: trackStop
                interval: Math.max(700, Theme.durMorph + Theme.durHide + 200)
                onTriggered: { d.sync(); d.tracking = false; }
            }
            // follow the surface during morphs, drops and resizes, then stop at idle
            FrameAnimation {
                running: d.visible && d.tracking
                onTriggered: d.sync()
            }
            Component.onCompleted: poke()
            onVisibleChanged: poke()
            Connections {
                target: d.src
                function onXChanged() { d.poke(); }
                function onYChanged() { d.poke(); }
                function onWidthChanged() { d.poke(); }
                function onHeightChanged() { d.poke(); }
                function onOpacityChanged() { d.poke(); }
                function onVisibleChanged() { d.poke(); }
            }
            Connections {
                target: d.src ? d.src.parent : null
                function onXChanged() { d.poke(); }
                function onYChanged() { d.poke(); }
                function onWidthChanged() { d.poke(); }
                function onHeightChanged() { d.poke(); }
                function onOpacityChanged() { d.poke(); }
                function onScaleChanged() { d.poke(); }
                function onVisibleChanged() { d.poke(); }
            }
            Connections {
                target: d.src && d.src.parent ? d.src.parent.parent : null
                function onXChanged() { d.poke(); }
                function onYChanged() { d.poke(); }
                function onWidthChanged() { d.poke(); }
                function onHeightChanged() { d.poke(); }
            }
            Connections {
                target: Theme
                function onUiScaleChanged() { d.poke(); }
                function onBarStyleChanged() { d.poke(); }
            }
            Connections {
                target: IslandState
                function onModeChanged() { d.poke(); }
                function onSettingsOpenChanged() { d.poke(); }
                function onCcOpenChanged() { d.poke(); }
            }
        }
    }
}
