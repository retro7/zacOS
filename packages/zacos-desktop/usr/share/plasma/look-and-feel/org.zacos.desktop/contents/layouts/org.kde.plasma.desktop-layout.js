/*
 * zacOS default desktop layout (global themes org.zacos.desktop and
 * org.zacos.desktop.dark). Plasma runs this script for a user whose desktop
 * has no layout yet (first login), and when the global theme is applied
 * with "use desktop layout from theme".
 *
 *   top bar  [menu] [app name] [global menu] ......... [system tray] [clock]
 *   dock     [full-screen launcher] [pinned + running apps] | [trash]
 *
 * The zacOS menu and app-name widgets are written in milestone M2b. Until
 * then the slots use stock Plasma widgets; swapping them in is a change of
 * these two lines (an empty string leaves the slot out):
 */
const ZACOS_MENU_WIDGET = "org.kde.plasma.kickoff";   // M2b: "org.zacos.menu"
const ZACOS_APPNAME_WIDGET = "";                       // M2b: "org.zacos.appname"

// Applications pinned to the dock: Files, Browser, Terminal, Settings, Software.
const ZACOS_DOCK_LAUNCHERS = [
    "applications:org.kde.dolphin.desktop",
    "preferred://browser",
    "applications:org.kde.konsole.desktop",
    "applications:systemsettings.desktop",
    "applications:org.kde.discover.desktop",
];

const TOP_BAR_HEIGHT = 28;   // px
const DOCK_HEIGHT = 56;      // px (icons scale with the dock)

function addConfigured(panel, plugin, group, values) {
    const widget = panel.addWidget(plugin);
    if (group) {
        widget.currentConfigGroup = group;
        for (const key in values) {
            widget.writeConfig(key, values[key]);
        }
    }
    return widget;
}

// Desktop: stock wallpaper plugin on every desktop of the current activity.
const desktopsArray = desktopsForActivity(currentActivity());
for (let j = 0; j < desktopsArray.length; j++) {
    desktopsArray[j].wallpaperPlugin = "org.kde.image";
}

// ---------------------------------------------------------------- top bar
const topBar = new Panel;
topBar.location = "top";
topBar.height = TOP_BAR_HEIGHT;
topBar.lengthMode = "fill";
topBar.floating = false;
topBar.hiding = "none";
topBar.opacity = "translucent";

if (ZACOS_MENU_WIDGET) {
    topBar.addWidget(ZACOS_MENU_WIDGET);
}
if (ZACOS_APPNAME_WIDGET) {
    topBar.addWidget(ZACOS_APPNAME_WIDGET);
}
topBar.addWidget("org.kde.plasma.appmenu");
topBar.addWidget("org.kde.plasma.panelspacer");
topBar.addWidget("org.kde.plasma.systemtray");
addConfigured(topBar, "org.kde.plasma.digitalclock", ["Appearance"], {
    showDate: true,
    dateFormat: "custom",
    customDateFormat: "ddd d MMM",
    dateDisplayFormat: 1,   // BesideTime
});

// ---------------------------------------------------------------- dock
const dock = new Panel;
dock.location = "bottom";
dock.height = DOCK_HEIGHT;
dock.floating = true;
dock.alignment = "center";
dock.lengthMode = "fit";
dock.hiding = "none";
dock.opacity = "translucent";

dock.addWidget("org.kde.plasma.kickerdash");
addConfigured(dock, "org.kde.plasma.icontasks", ["General"], {
    launchers: ZACOS_DOCK_LAUNCHERS,
    showOnlyCurrentDesktop: false,
    showOnlyCurrentActivity: true,
});
dock.addWidget("org.kde.plasma.marginsseparator");
dock.addWidget("org.kde.plasma.trash");
