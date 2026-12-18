import QtQuick
import "../components/Icons.js" as Icons
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import ".."
import "../components"
import "../services"

// The Dev mode top bar: floating 38px pills, 12px from the sides and 10px from the top.
// Left: workspace dots + window title. Right: network/resources, tray + updates,
// the AI button and the control cluster. The center pill is the island (island/Island.qml).
Item {
    id: bar
    required property var screen
    property alias leftGroup: leftRow
    property alias rightGroup: rightRow
    property bool ccOpen: false
    property bool upOpen: false
    property bool trayOpen: false         // a tray icon's menu (TrayMenu)
    // anything dropped down from the bar (the whole layer takes input while it's open)
    readonly property bool panelOpen: ccOpen || upOpen || trayOpen
    function closePanels() { ccOpen = false; upOpen = false; trayOpen = false; }
    onTrayOpenChanged: {
        if (trayOpen) {
            ccOpen = false; upOpen = false; IslandState.closeSettings();
            if (IslandState.isTool(IslandState.mode)) IslandState.close();
        } else {
            trayMenu.close();
        }
    }
    // the window is rebuilt on a Dark/Glass switch; keep the control center open
    Component.onCompleted: ccOpen = IslandState.ccOpen

    // only one thing open at a time: the island closes the control center and back
    // the control center replaces an open tool; Eve and the clock stay
    onCcOpenChanged: {
        IslandState.ccOpen = ccOpen;
        if (ccOpen) { upOpen = false; trayOpen = false; IslandState.closeSettings(); }
        if (ccOpen && IslandState.isTool(IslandState.mode)) IslandState.close();
    }
    onUpOpenChanged: {
        if (upOpen) { ccOpen = false; trayOpen = false; IslandState.closeSettings(); }
        if (upOpen && IslandState.isTool(IslandState.mode)) IslandState.close();
    }
    Connections {
        target: IslandState
        function onModeChanged() { if (IslandState.isTool(IslandState.mode)) bar.closePanels(); }
        function onControlCenterRequested() { bar.ccOpen = true; }
        function onControlCenterToggleRequested() { bar.ccOpen = !bar.ccOpen; }
        function onControlCenterCloseRequested() { bar.ccOpen = false; }
    }

    readonly property var active: ToplevelManager.activeToplevel
    // the focused window: the app's own name (from its desktop entry: "Claude", not
    // "com.anthropic.claude"), then what the window shows, without the app's name
    // repeated at its end ("YouTube — Mozilla Firefox" -> "Firefox · YouTube")
    readonly property string appName: {
        const id = active ? active.appId || "" : "";
        if (!id) return "";
        const e = DesktopEntries.heuristicLookup(id);
        if (e && e.name) return e.name;
        const last = id.split(".").pop().replace(/[-_]/g, " ");
        return last.charAt(0).toUpperCase() + last.slice(1);
    }
    readonly property string windowLabel: {
        if (!active) return "";
        let t = (active.title || "").trim();
        const n = appName, low = n.toLowerCase();
        if (n) {
            // "page — Mozilla Firefox", "file - Visual Studio Code": the tail names the app
            const m = t.match(/^(.*\S)\s+[—–-]\s+([^—–-]+)$/);
            if (m && (m[2].toLowerCase().indexOf(low) >= 0 || low.indexOf(m[2].toLowerCase()) >= 0)) t = m[1];
            if (t.toLowerCase() === low) t = "";
        }
        return n ? (t ? n + " · " + t : n) : t;
    }
    readonly property bool aiOpen: Addons.aiOpen

    RowLayout {
        id: leftRow
        x: Theme.s(12)
        y: Theme.s(10)
        height: Theme.s(38)
        spacing: Theme.s(8)

        Workspaces { screen: bar.screen }

        Pill {
            visible: bar.active !== null && bar.active.title !== ""
            padH: Theme.s(15)
            GlassLabel {
                Layout.maximumWidth: Theme.s(420)
                elide: Text.ElideRight
                text: bar.windowLabel
                color: Theme.text2
                font.family: Theme.sans
                font.pixelSize: Theme.s(12)
            }
        }
    }

    RowLayout {
        id: rightRow
        anchors.right: parent.right
        anchors.rightMargin: Theme.s(12)
        y: Theme.s(10)
        height: Theme.s(38)
        spacing: Theme.s(8)

        SystemPill {}
        TrayPill {
            id: trayPill
            panelOpen: bar.upOpen
            onToggled: bar.upOpen = !bar.upOpen
            onMenuRequested: (menu, item) => {
                if (bar.trayOpen && trayMenu.anchorItem === item) { bar.trayOpen = false; return; }
                bar.ccOpen = false; bar.upOpen = false;
                if (trayMenu.open(menu, item)) bar.trayOpen = true;
            }
        }

        // Optional AI corner button (shown only when the local AI add-on is present and enabled)
        Item {
            visible: Addons.aiEnabled
            Layout.preferredWidth: Theme.s(38)
            Layout.preferredHeight: Theme.s(38)
            Surface { anchors.fill: parent; kind: "bar"; radius: Theme.s(19) }
            Rectangle {
                anchors.fill: parent
                radius: Theme.s(19)
                color: "transparent"
                border.width: 1
                border.color: Theme.white(0.45)
                visible: bar.aiOpen
            }
            Icon { anchors.centerIn: parent; path: Icons.sparkle; size: Theme.s(17) }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: Addons.toggleAi()
            }
        }

        ControlCluster {
            open: bar.ccOpen
            onToggled: bar.ccOpen = !bar.ccOpen
        }
    }

    // right edge under the tray pill, where the updates count is. Built in the background
    // once the bar is up (Boot), or at once if it's opened first; it opens only once
    // it's built, so its drop-in animation still plays
    Loader {
        id: upLoader
        x: rightRow.x + trayPill.x + trayPill.width - width
        y: Theme.s(58)
        asynchronous: !bar.upOpen && !Boot.finishNow
        active: bar.upOpen || Boot.settled || status === Loader.Ready
        onLoaded: if (!bar.upOpen) Boot.ready("updates")
        sourceComponent: UpdatesPanel {
            open: bar.upOpen && upLoader.status === Loader.Ready
            maxHeight: Math.min(Theme.s(828), bar.height - Theme.s(58) - Theme.s(12))
            onCloseRequested: bar.upOpen = false
        }
    }

    TrayMenu {
        id: trayMenu
        onCloseRequested: bar.trayOpen = false
    }

    Loader {
        id: ccLoader
        anchors.right: parent.right
        anchors.rightMargin: Theme.s(12)
        y: Theme.s(58)
        asynchronous: !bar.ccOpen && !Boot.finishNow
        active: bar.ccOpen || Boot.settled || status === Loader.Ready
        onLoaded: if (!bar.ccOpen) Boot.ready("control-center")
        sourceComponent: ControlCenter {
            open: bar.ccOpen && ccLoader.status === Loader.Ready
            maxHeight: bar.height - Theme.s(58) - Theme.s(12)
            onCloseRequested: bar.ccOpen = false
        }
    }
}
