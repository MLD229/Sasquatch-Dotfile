// あいこ — sidebar gauche (Super+N) : chat local éphémère. Composition seulement.
//   qml/Store.qml   conversation, flux NDJSON, actions
//   qml/Sumi.qml    jetons « verre et encre » (identiques à cc/sidebar)
// Routes, token et port inchangés (server.py, 127.0.0.1:8791 ou $AIKO_PORT).
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "qml"

PanelWindow {
    id: root

    property bool opened: false
    property bool closing: false

    Sumi {
        id: theme
        side: "left"
        share: 430 / Math.max(800, root.screen ? root.screen.width : 1920)
    }
    Api {
        id: http
        base: "http://127.0.0.1:" + (Quickshell.env("AIKO_PORT") || "8791")
        timeout: 6000
    }
    Store { id: app; sumi: theme; api: http }

    anchors {
        top: true
        bottom: true
        left: true
    }
    margins {
        top: 8           // sous la barre cc/bar (layer-shell « top »)
        bottom: 10
        left: 10
    }
    implicitWidth: 420
    exclusiveZone: 0
    aboveWindows: true
    focusable: true
    color: "transparent"
    visible: true
    WlrLayershell.namespace: "aiko"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    BackgroundEffect.blurRegion: Region {
        item: sheet
        radius: 9
    }

    function close() {
        if (root.closing)
            return;
        root.closing = true;
        openTimer.stop();    // Échap avant l'ouverture : pas de réouverture
        root.opened = false;
        app.shutdown();
        quitTimer.restart();
    }

    Timer { id: openTimer; interval: 40; onTriggered: { root.opened = true; composer.grab(); } }
    Timer { id: quitTimer; interval: 260; onTriggered: Qt.quit() }

    // Hook de test : AIKO_DEMO=1 envoie un message tout seul (tests/capture.sh)
    Timer {
        interval: 1400
        running: Quickshell.env("AIKO_DEMO") === "1"
        repeat: false
        onTriggered: app.send(Quickshell.env("AIKO_DEMO_TEXT")
            || "Donne la commande pour recharger Hyprland, puis une ligne d'explication.")
    }

    Shortcut { sequence: "Escape"; onActivated: root.close() }
    Shortcut { sequences: ["Ctrl+N"]; onActivated: app.newConversation() }

    Component.onCompleted: {
        app.start();
        openTimer.start();
    }

    Rectangle {
        id: sheet
        width: root.width
        height: root.height
        x: root.opened ? 0 : -root.width - 6
        opacity: root.opened ? 1 : 0
        radius: 18
        color: theme.sheet
        clip: true
        Behavior on x { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            Header { sumi: theme; store: app; onCloseRequested: root.close() }
            Toolbar { sumi: theme; store: app }
            MessageList { sumi: theme; store: app; onSuggested: function (q) { composer.fill(q); } }
            Note {
                sumi: theme
                Layout.fillWidth: true
                visible: app.binaryMissing
                error: true
                title: theme.t("llama-server が みつからない", "llama-server introuvable")
                reason: "bash ~/.config/aiko/installer.sh"
            }
            Text {
                Layout.fillWidth: true
                visible: text.length > 0
                text: app.errMsg.length > 0 ? app.errMsg : app.notice
                color: app.errMsg.length > 0 ? theme.warnInk : theme.inkDim
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }
            Composer { id: composer; sumi: theme; store: app }
        }
    }
}
