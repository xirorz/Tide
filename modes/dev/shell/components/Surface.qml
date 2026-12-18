import QtQuick
import ".."
import "../services"

// Shared shell surface. Hyprland blurs the backdrop under glass.
Item {
    id: s
    property string kind: "bar"          // bar | card | panel | island
    property real radius: height / 2
    // the island scales its own radius; bars and panels follow Appearance → roundness here
    readonly property real rr: kind === "island" ? radius : Math.min(height / 2, radius * Theme.radiusScale)
    property bool glass: Theme.surface === "glass"

    readonly property var spec: {
        // Appearance → Bar style → Text and icons: bar pills draw nothing behind them
        if (kind === "bar" && Theme.barStyle === "text")
            return { fill: "transparent", border: 0, sy: 0, sb: 0, sa: 0 };
        // widget cards look like bar pills but always keep their background
        if (kind === "bar" || kind === "card")
            return glass ? { density: 0.42, sy: 8, sb: 24, sa: 0.28 }
                         : { fill: Theme.barFill, border: 0.06, sy: 0, sb: 0, sa: 0 };
        if (kind === "panel")
            return glass ? { density: 0.50, sy: 30, sb: 80, sa: 0.5 }
                         : { fill: Theme.panelFill, border: 0.07, sy: 30, sb: 80, sa: 0.6 };
        // island: solid black in dark (the wallpaper's darkest tone in tinted), glass in glass
        return glass ? { density: 0.50, sy: 30, sb: 80, sa: 0.5 }
                     : { fill: Theme.islandFill, border: 0.08, sy: 30, sb: 80, sa: 0.55 };
    }

    // ---- outer shadow, masked out under the surface ----
    // Off by default ("shadows" in theme.json; the island follows "islandShadow").
    // When off, nothing is created: no layers, no MultiEffect. In dark mode the shadow
    // is drawn right here; in glass mode it goes to the unblurred shadow layer
    // (ShadowWindow.qml) so Hyprland's blur never catches it.
    readonly property bool shadowOn: (kind === "island" ? Theme.islandShadow : Theme.shadows) && spec.sa > 0
    property bool useShadowLayer: true
    readonly property bool shadowInLayer: shadowOn && glass && useShadowLayer
    onShadowInLayerChanged: shadowInLayer ? Shadows.add(s) : Shadows.remove(s)
    Component.onCompleted: if (shadowInLayer) Shadows.add(s)
    Component.onDestruction: Shadows.remove(s)
    Loader {
        active: s.shadowOn && !s.glass
        sourceComponent: SurfaceShadow { w: s.width; h: s.height; radius: s.rr; spec: s.spec }
    }

    Loader {
        anchors.fill: parent
        active: s.glass && !!s.spec.density
        sourceComponent: LiquidGlass {
            radius: s.rr
            density: s.spec.density || 0
        }
    }

    Rectangle {
        visible: !s.glass
        anchors.fill: parent
        radius: s.rr
        color: s.spec.fill || "transparent"
        border.width: 1
        border.color: Theme.white(s.spec.border || 0)
        antialiasing: true
    }
}
