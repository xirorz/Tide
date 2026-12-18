import QtQuick
import QtQuick.Layouts
import "../components/Icons.js" as Icons
import ".."
import "../components"
import "../services"

// Settings: a 1240x1180 panel in the middle of the main screen (radius 26). Sidebar
// (236px) with the sections, content on the right, scrolling. Opened from the
// control center's gear or the launcher; Escape, the X or a click outside closes it.
Item {
    id: st
    readonly property bool open: IslandState.settingsOpen
    width: Math.min(Theme.s(1240), parent ? parent.width - Theme.s(48) : Theme.s(1240))
    // tall enough that Monitors (the longest section) fits without scrolling
    height: Math.min(Theme.s(1180), parent ? parent.height - Theme.s(120) : Theme.s(1180))

    // Use the Control Center spring, expanding around the middle of the screen.
    PanelReveal { id: reveal; open: st.open }
    visible: (open || reveal.position > 0) && !Games.picking && !IslandState.steppedAside
    enabled: open
    opacity: reveal.position
    transformOrigin: Item.Center
    scale: reveal.panelScale
    transform: Translate { y: reveal.offsetY }
    property string lastSection: ""
    onOpenChanged: {
        if (open) {
            forceActiveFocus();
            if (reveal.position === 0 || lastSection !== IslandState.settingsSection) flick.contentY = 0;
            if (Addons.tabletHasPlugins) Addons.checkTablets();
            if (!Addons.tabletActive && IslandState.settingsSection === "tablet") IslandState.settingsSection = "themes";
            if (!Addons.hasAi && IslandState.settingsSection === "ai") IslandState.settingsSection = "themes";
        } else { lastSection = IslandState.settingsSection; }
    }
    property var aiComp: null
    property var tabletComp: null
    function _loadAiSection() {
        if (aiComp || !Addons.hasAi) return;
        const comp = Qt.createComponent(Qt.resolvedUrl("AISection.qml"));
        function finish() {
            if (comp.status === Component.Ready) st.aiComp = comp;
            else if (comp.status === Component.Error) console.warn("Settings: failed to load AISection.qml: " + comp.errorString());
        }
        if (comp.status === Component.Loading) comp.statusChanged.connect(finish);
        else finish();
    }
    function _loadTabletSection() {
        if (tabletComp || !Addons.hasTablets) return;
        const comp = Qt.createComponent(Qt.resolvedUrl("TabletSection.qml"));
        function finish() {
            if (comp.status === Component.Ready) st.tabletComp = comp;
            else if (comp.status === Component.Error) console.warn("Settings: failed to load TabletSection.qml: " + comp.errorString());
        }
        if (comp.status === Component.Loading) comp.statusChanged.connect(finish);
        else finish();
    }
    Connections {
        target: Addons
        function onHasAiChanged() { st._loadAiSection(); }
        function onHasTabletsChanged() { st._loadTabletSection(); }
        function onTabletActiveChanged() {
            if (!Addons.tabletActive && IslandState.settingsSection === "tablet") IslandState.settingsSection = "themes";
        }
    }
    Component.onCompleted: { st._loadAiSection(); st._loadTabletSection(); if (open) forceActiveFocus(); }
    focus: open
    // an island tool takes over
    Connections {
        target: IslandState
        function onModeChanged() { if (IslandState.isTool(IslandState.mode)) IslandState.closeSettings(); }
    }
    Keys.onEscapePressed: IslandState.closeSettings()

    readonly property var nav: allNav.filter(n => (n.key !== "tablet" || (Addons.hasTablets && Addons.tabletActive !== null)) && (n.key !== "power" || Power.hasBattery) && (n.key !== "ai" || Addons.hasAi))
    readonly property var allNav: [
        { key: "themes", label: "Themes", icon: "M4 6 H20 V18 H4 Z M4 10 H20 M8 14 H11" },
        { key: "appearance", label: "Appearance", icon: "M12 3 A9 9 0 1 0 12 21 C13 21 13.5 20.2 13.5 19.4 C13.5 18.5 12.9 18.2 12.9 17.4 C12.9 16.5 13.6 16 14.5 16 H17 A4 4 0 0 0 21 12 C21 7 17 3 12 3 Z M7.5 11 L7.6 11 M10 7.5 L10.1 7.5 M14.5 7.5 L14.6 7.5" },
        { key: "keybinds", label: "Keybinds", icon: "M3 7 H21 V17 H3 Z M7 11 L7.1 11 M10 11 L10.1 11 M13 11 L13.1 11 M16 11 L16.1 11 M8 14 H16" },
        { key: "monitors", label: "Monitors", icon: "M3 4 H21 V16 H3 Z M9 20 H15 M12 16 V20" },
        { key: "tablet", label: "Tablet", icon: "M3 5 H21 V19 H3 Z M7 5 V19 M5 8 L5.1 8 M5 16 L5.1 16 M14 15 L17 9" },
        { key: "widgets", label: "Widgets", icon: "M4 4 H11 V11 H4 Z M13 4 H20 V11 H13 Z M4 13 H11 V20 H4 Z M13 13 H20 V20 H13 Z" },
        { key: "login", label: "Login screen", icon: "M5 11 H19 V20 H5 Z M8 11 V8 A4 4 0 0 1 16 8 V11 M12 15 V16.5" },
        { key: "notifications", label: "Notifications", icon: "M6 16 V11 A6 6 0 0 1 18 11 V16 L19.5 18 H4.5 Z M10 20 H14" },
        { key: "games", label: "Games", icon: "M6 10h4M8 8v4M15 11h.01M18 9h.01M7 6h10a4 4 0 014 4v4a4 4 0 01-4 4H7a4 4 0 01-4-4v-4a4 4 0 014-4z" },
        { key: "ai", label: "AI", icon: "M12 3 L13.8 7.7 L18.5 9.5 L13.8 11.3 L12 16 L10.2 11.3 L5.5 9.5 L10.2 7.7 Z M18 15 L18.8 17.2 L21 18 L18.8 18.8 L18 21 L17.2 18.8 L15 18 L17.2 17.2 Z" },
        { key: "power", label: "Power", icon: "M7 7 H17 V18 H7 Z M10 4 H14 V7 M12 10 L10.5 13 H13.5 L12 16" },
        { key: "system", label: "System", icon: "M4 20 V10 M10 20 V4 M16 20 V13 M22 20 H2" },
        { key: "apps", label: "Apps and Hyprland", icon: "M5 5 H11 V11 H5 Z M13 5 H19 V11 H13 Z M5 13 H11 V19 H5 Z M13 13 H19 V19 H13 Z" }
    ]

    Surface { anchors.fill: parent; kind: "panel"; radius: Theme.s(26) }
    // clicks on the panel stay here (outside it closes)
    MouseArea { anchors.fill: parent; enabled: st.open }

    // ---------- sidebar ----------
    Item {
        id: side
        width: Theme.s(236)
        height: parent.height
        Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.white(0.07) }
        Column {
            x: Theme.s(12); y: Theme.s(20)
            width: parent.width - Theme.s(24)
            spacing: Theme.s(3)
            Row {
                leftPadding: Theme.s(10)
                bottomPadding: Theme.s(16)
                spacing: Theme.s(10)
                Icon { anchors.verticalCenter: parent.verticalCenter; path: Icons.sliders; size: Theme.s(18); color: Theme.accent }
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Settings"; color: Theme.text; font.family: Theme.sans; font.pixelSize: Theme.type.h2[0]; font.weight: Theme.type.h2[1] }
            }
            Repeater {
                model: st.nav
                delegate: HoverButton {
                    id: nb
                    required property var modelData
                    readonly property bool on: IslandState.settingsSection === modelData.key
                    width: parent.width
                    height: Theme.s(40)
                    radius: Theme.s(11)
                    hoverFill: false
                    color: on ? Theme.white(0.1) : hovered ? Theme.white(0.06) : "transparent"
                    onClicked: { if (nb.on) flick.contentY = 0; else IslandState.settingsSection = nb.modelData.key; }
                    Row {
                        anchors.left: parent.left; anchors.leftMargin: Theme.s(12)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Theme.s(11)
                        Icon { anchors.verticalCenter: parent.verticalCenter; path: nb.modelData.icon; color: nb.on ? Theme.text : Theme.text2 }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: nb.modelData.label
                            color: nb.on ? Theme.text : Theme.text2
                            font.family: Theme.sans; font.pixelSize: Theme.s(13); font.weight: nb.on ? Font.Medium : Font.Normal
                        }
                    }
                }
            }
        }
    }

    // ---------- content ----------
    Flickable {
        id: flick
        anchors.left: side.right
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.topMargin: 1
        anchors.bottomMargin: footerBar.visible ? footerBar.height : 1
        clip: true
        contentHeight: content.implicitHeight + Theme.s(58)
        boundsBehavior: Flickable.StopAtBounds
        WheelScroll {}
        Loader {
            id: content
            // A section change fades out the existing page before replacing it.
            property string section: IslandState.settingsSection
            Component.onCompleted: section = requested
            readonly property string requested: IslandState.settingsSection
            onRequestedChanged: if (!st.open || !reveal.position) section = requested
            PanelReveal {
                id: pageMotion
                open: content.section === content.requested
                onRunningChanged: if (!running && !open) Qt.callLater(swap)
                function swap() {
                    if (running || open) return;
                    content.section = content.requested;
                    flick.contentY = 0;
                }
            }
            enabled: pageMotion.open
            opacity: pageMotion.position
            transform: Translate { x: -pageMotion.offsetY }
            x: Theme.s(32); y: Theme.s(26)
            width: Math.min(flick.width - Theme.s(64), ["themes", "tablet"].indexOf(content.section) >= 0 ? Theme.s(10000) : Theme.s(820))
            sourceComponent: content.section === "ai" && st.aiComp ? st.aiComp
                : content.section === "tablet" && st.tabletComp ? st.tabletComp
                : (({
                    themes: themesC, appearance: appearanceC, keybinds: keybindsC, monitors: monitorsC,
                    system: systemC, apps: appsC, widgets: widgetsC, games: gamesC, notifications: notificationsC, power: powerC, login: loginC
                })[content.section] || themesC)
        }
    }

    // a section's footer (Monitors: Apply / Keep), always visible at the bottom
    Item {
        id: footerBar
        readonly property Item host: content.item && content.item.footer ? content.item.footer : null
        visible: host !== null
        enabled: pageMotion.open
        opacity: pageMotion.position
        anchors.left: side.right; anchors.right: parent.right; anchors.bottom: parent.bottom
        height: Theme.s(64)
        Rectangle { width: parent.width; height: 1; color: Theme.white(0.07) }
        onHostChanged: if (host) { host.parent = footerBar; host.visible = true; host.anchors.fill = undefined; host.x = 32; host.width = Qt.binding(() => Math.min(footerBar.width - 64, 820)); host.anchors.verticalCenter = footerBar.verticalCenter; }
    }

    HoverButton {
        anchors.right: parent.right; anchors.top: parent.top
        anchors.margins: Theme.s(16)
        implicitWidth: Theme.s(32); implicitHeight: Theme.s(32); radius: Theme.s(16)
        onClicked: IslandState.closeSettings()
        Icon { anchors.centerIn: parent; path: Icons.close; size: Theme.s(14); color: Theme.muted }
    }

    Component { id: themesC; ThemesSection {} }
    Component { id: appearanceC; AppearanceSection {} }
    Component { id: keybindsC; KeybindsSection {} }
    Component { id: systemC; SystemSection {} }
    Component { id: monitorsC; MonitorsSection {} }
    Component { id: appsC; AppsSection {} }
    Component { id: widgetsC; WidgetsSection {} }
    Component { id: gamesC; GamesSection {} }
    Component { id: notificationsC; NotificationsSection {} }
    Component { id: powerC; PowerSection {} }
    Component { id: loginC; LoginScreenSection {} }
}
