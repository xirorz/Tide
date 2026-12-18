//@ pragma UseQApplication
// Tide · Dev mode shell (Quickshell)
// Run:  qs -p ~/.config/Tide/modes/dev/shell
import QtQuick
import Quickshell
import Quickshell.Wayland
import "components"
import "services"
import "widgets"
import "games"
import "park"

ShellRoot {
    id: shellRoot
    Variants {
        // only the monitor named in theme.json (or the first one if it isn't connected)
        model: {
            const all = Quickshell.screens;
            const pick = all.filter(s => s.name === Theme.monitor);
            return pick.length > 0 ? pick : all.slice(0, 1);
        }

        Scope {
            id: perScreen
            required property var modelData

            // reserves the bar's space: 10px top + 38px pill. Hyprland's gaps_out (12)
            // then puts windows at y=60 like the design.
            PanelWindow {
                screen: perScreen.modelData
                anchors { top: true; left: true; right: true }
                implicitHeight: 1
                color: "transparent"
                exclusiveZone: Theme.s(48)
                mask: Region {}
                WlrLayershell.namespace: "tide-spacer"
            }

            // rebuilt when Dark/Glass changes: the layer's name, and so whether
            // Hyprland's blur rule applies, is fixed when the window is created
            Variants {
                model: [Theme.surface]
                Scope {
                    id: look
                    required property var modelData
                    // glass only: the unblurred shadow layer, created first so it sits under the shell
                    LazyLoader {
                        active: look.modelData === "glass"
                        ShadowWindow { screen: perScreen.modelData }
                    }
                    ShellWindow {
                        screen: perScreen.modelData
                    }
                }
            }
        }
    }

    // desktop widgets: on the screen picked in Settings → Widgets (the main one by default)
    Variants {
        model: {
            if (!Widgets.enabled) return [];
            const want = Widgets.screen || Theme.monitor;
            const pick = Quickshell.screens.filter(s => s.name === want);
            return pick.length > 0 ? pick : Quickshell.screens.slice(0, 1);
        }
        Scope {
            id: widgetScreen
            required property var modelData
            // Wayland fixes the blur namespace when it creates the layer.
            Variants {
                model: [Widgets.cardGlass]
                WidgetLayer {
                    required property bool modelData
                    screen: widgetScreen.modelData
                }
            }
        }
    }

    // optional local AI panel add-on (skipped when absent)
    property var _aiWindow: null
    function _loadAiWindow() {
        if (_aiWindow || !Addons.hasAi) return;
        const comp = Qt.createComponent(Qt.resolvedUrl("eve/EveWindow.qml"));
        function finish() {
            if (comp.status === Component.Ready && !_aiWindow && Addons.hasAi) {
                _aiWindow = comp.createObject(shellRoot);
                if (!_aiWindow) console.warn("shell: failed to instantiate eve/EveWindow.qml");
            } else if (comp.status === Component.Error) {
                console.warn("shell: failed to load eve/EveWindow.qml: " + comp.errorString());
            }
        }
        if (comp.status === Component.Loading) comp.statusChanged.connect(finish);
        else finish();
    }
    Connections {
        target: Addons
        function onHasAiChanged() { shellRoot._loadAiWindow(); }
    }

    // park mode (hold Super+Alt+P): over everything on every screen while parked
    Variants {
        model: Park.parked || Park.preview ? Quickshell.screens : []
        ParkScreen {}
    }

    // monitor identify badges (Settings → Monitors → Identify): click-through over every screen
    PanelReveal { id: identify; open: IslandState.identifyMonitors }
    Variants {
        model: identify.open || identify.position > 0 ? Quickshell.screens : []
        MonitorIdentifyOverlay { progress: identify.position }
    }

    // Keep the launcher loaded only until the closing spring reaches zero.
    PanelReveal { id: gameReveal; open: Games.open }
    LazyLoader {
        active: Games.open || gameReveal.position > 0
        GameLauncher { progress: gameReveal.position }
    }

    // load the island's state (IPC + global shortcut), the recording service, and the
    // notification daemon at startup
    Component.onCompleted: {
        IslandState.mode;
        Session.active;
        Games.open;
        Park.parked;
        Power.hasBattery;
        Recording.active;
        ClipHist.enabled;
        Notifications.unseen;
        Addons.hasAi;
        shellRoot._loadAiWindow();
        Wallpapers.files;
        Drives.list;
        Idle.awake;
        Fonts.loaded;
    }
}
