// Slide bar Sasquatch (Super+C) — composition seulement.
//   qml/Store.qml   état, actions, ordonnanceur unique
//   qml/Sumi.qml    jetons « verre et encre » adaptés au fond
//   qml/*Section    une section par fichier
// Routes, token et port inchangés (server.py, 127.0.0.1:8778).
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import "qml"

PanelWindow {
    id: root

    property bool opened: false
    readonly property var tabs: ["todo", "time", "system", "clip"]

    Sumi {
        id: theme
        side: "right"
        share: 402 / Math.max(800, root.screen ? root.screen.width : 1920)
    }
    Api { id: http; base: "http://127.0.0.1:8778" }
    Store { id: app; sumi: theme; api: http }

    // ── fenêtre (overlay : ne pousse aucune fenêtre) ──
    anchors {
        top: true
        bottom: true
        right: true
    }
    margins {
        top: 10
        right: 10
        bottom: 10
    }
    implicitWidth: 392
    exclusiveZone: 0
    aboveWindows: true
    focusable: true
    color: "transparent"
    visible: true

    BackgroundEffect.blurRegion: Region {
        item: sheet
        radius: 9          // flou TRÈS léger (momo) : 18 était trop marqué
    }

    function close() {
        console.log("[sidebar] close() appelé — grabArmed=" + root.grabArmed
                    + " grabFailed=" + root.grabFailed + " opened=" + root.opened);
        openTimer.stop();    // Échap avant l'ouverture : pas de réouverture
        if (!root.opened) {
            quitTimer.restart();
            return;
        }
        root.opened = false;
        quitTimer.restart();
    }
    function pick(tab) {
        app.tab = tab;
        body.contentY = 0;
        if (tab === "todo")
            Qt.callLater(todoSection.grab);
    }

    Timer { id: openTimer; interval: 30; onTriggered: root.opened = true }
    Timer { id: quitTimer; interval: 240; onTriggered: Qt.quit() }      // durée de la sortie

    Shortcut { sequence: "Escape"; onActivated: root.close() }
    Shortcut { sequence: "Ctrl+1"; onActivated: root.pick("todo") }
    Shortcut { sequence: "Ctrl+2"; onActivated: root.pick("time") }
    Shortcut { sequence: "Ctrl+3"; onActivated: root.pick("system") }
    Shortcut { sequence: "Ctrl+4"; onActivated: root.pick("clip") }



    // Grab clavier (hyprland_focus_grab_v1) : permet au panneau de capter le
    // clavier (saisie to-do, Échap) tant que le compositeur l'accorde.
    // Il N'EST PLUS utilisé pour fermer au clic extérieur : sur Hyprland 0.56.2
    // le grab est perdu au bout de ~1 s même sans clic (une autre app prend le
    // focus), et l'ancien `onCleared: root.close()` fermait donc le panneau
    // tout seul. Fermeture = Échap ou SUPER+U.
    // SASQUATCH_SIDEBAR_NOGRAB=1 : ne demande aucun grab (captures, CI).
    property bool grabArmed: false
    property bool grabFailed: false

    Timer {
        id: grabArmTimer

        interval: 1500
        running: false
        repeat: false
        onTriggered: root.grabArmed = true
    }

    HyprlandFocusGrab {
        windows: [root]
        active: Quickshell.env("SASQUATCH_SIDEBAR_NOGRAB") !== "1" && !root.grabFailed
        onActiveChanged: {
            if (active) {
                grabArmTimer.restart();
            } else {
                grabArmTimer.stop();
                root.grabArmed = false;
            }
        }
        // ⚠️ NE PAS fermer sur `cleared`. Mesuré sur ce Hyprland 0.56.2 :
        // le grab est perdu au bout de ~1 s même sans clic (changement de focus
        // par une autre app), ce qui fermait le panneau tout seul — symptôme
        // « SUPER+U ouvre puis ça disparaît ». Fermeture = Échap ou SUPER+U.
        // (Le grab reste demandé : il sert au clavier tant qu'il tient.)
        onCleared: {
            root.grabArmed = false;
        }
    }

    Component.onCompleted: {
        app.start();
        openTimer.start();
        todoSection.grab();
    }

    // ── la feuille (glissement + fondu), sans contour ──
    Rectangle {
        id: sheet
        width: root.width
        height: root.height
        x: root.opened ? 0 : root.width + 6
        opacity: root.opened ? 1 : 0
        radius: 18
        color: theme.sheet
        Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            Header { sumi: theme; store: app; onCloseRequested: root.close() }
            ModesSection { sumi: theme; store: app }
            InkTabs {
                sumi: theme
                current: app.tab
                model: [
                    { k: "todo", label: theme.t("やること", "À faire"),
                      badge: app.counts.remaining > 0 ? String(app.counts.remaining) : "" },
                    { k: "time", label: theme.t("じかん", "Temps"),
                      badge: app.timerRunning || app.chronoRunning ? "●" : "" },
                    { k: "system", label: theme.t("ぱそこん", "Système"), badge: "" },
                    { k: "clip", label: theme.t("こぴー", "Copies"), badge: "" }
                ]
                onPicked: function (k) { root.pick(k); }
            }
            Flickable {
                id: body
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: content.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {
                    policy: body.contentHeight > body.height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                }
                ColumnLayout {
                    id: content
                    width: body.width
                    TodoSection { id: todoSection; sumi: theme; store: app; visible: app.tab === "todo"; onEscaped: root.close() }
                    TimeSection { sumi: theme; store: app; visible: app.tab === "time"; onEscaped: root.close() }
                    SystemSection { sumi: theme; store: app; visible: app.tab === "system" }
                    ClipSection { sumi: theme; store: app; visible: app.tab === "clip" }
                }
            }
            // fin de minuteur / alarme
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: app.flash ? 38 : 0
                visible: implicitHeight > 0
                radius: 10
                color: theme.goodInk
                clip: true
                Behavior on implicitHeight { NumberAnimation { duration: 150 } }
                Text {
                    anchors.centerIn: parent
                    text: app.flashMsg
                    color: theme.onFill(theme.goodInk)
                    font.pixelSize: 12
                    font.bold: true
                }
            }
        }
    }
}
