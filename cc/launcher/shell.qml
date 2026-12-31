// shell.qml — launcher Quickshell maison (Super), remplace rofi.
// Calcul DIRECT pendant la frappe (LauncherLogic.js, aucun eval, aucun
// outil tiers), apps .desktop + icônes (cc/bar/appindex.py, lu une fois
// à l'ouverture), fuzzy, actions système avec confirmation, > commande.
// Éphémère : lancé par launcher.sh à l'ouverture, Qt.quit() à la
// fermeture — aucun process permanent, aucun polling (palette lue une
// fois). Rofi reste le fallback documenté (launcher.sh si quickshell
// absent, Super+Alt+L en secours manuel tant que non confirmé).
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "LauncherLogic.js" as Logic

ShellRoot {
    id: root

    // Palette yohaku : secours = cc/palette.py, remplacée par /api/palette.
    property color ink: "#d1d1d1"
    property color inkDim: "#7c7c7c"
    property color paper: "#151515"
    property color accent: "#dddddd"

    property var apps: []          // [{id, name, icon, system}]
    property var results: []       // lignes affichées
    property string confirmId: ""  // action destructive en attente
    property bool scanDone: false
    property string loadError: ""

    readonly property string appindexPath: {
        var u = Qt.resolvedUrl("../bar/appindex.py").toString().replace("file://", "");
        return decodeURIComponent(u);
    }

    function rebuild(query) {
        var rows = [];
        if (root.confirmId) {
            var a = Logic.actionById(root.confirmId);
            rows.push({ kind: "confirm", id: a.id,
                        label: "Confirmer : " + a.label, hint: "Entrée", icon: "" });
            rows.push({ kind: "cancel", id: "", label: "Annuler",
                        hint: "Échap", icon: "" });
            root.results = rows;
            return;
        }
        var c = Logic.classify(query);
        if (c.kind === "calc")
            rows.push({ kind: "calc", id: c.result,
                        label: c.expr + " = " + c.result,
                        hint: "Entrée copie", icon: "" });
        else if (c.kind === "shell" && c.command)
            rows.push({ kind: "shell", id: c.command,
                        label: "Exécuter : " + c.command,
                        hint: "Entrée", icon: "" });

        var q = query.trim();
        var scored = [];
        var i, s;
        for (i = 0; i < Logic.ACTIONS.length; i++) {
            var act = Logic.ACTIONS[i];
            s = q ? Math.max(Logic.fuzzyScore(q, act.label),
                             Logic.fuzzyScore(q, act.keywords)) : -1;
            if (s >= 0)
                scored.push({ score: s + 2, row: { kind: "action", id: act.id,
                    label: act.label, hint: act.hint, icon: "" } });
        }
        for (i = 0; i < root.apps.length; i++) {
            var app = root.apps[i];
            if (!q) {
                if (!app.system)
                    scored.push({ score: 0, row: { kind: "app", id: app.id,
                        label: app.name, hint: "", icon: app.icon } });
                continue;
            }
            s = Logic.fuzzyScore(q, app.name);
            if (s >= 0)
                scored.push({ score: s, row: { kind: "app", id: app.id,
                    label: app.name, hint: "", icon: app.icon } });
        }
        scored.sort(function (x, y) { return y.score - x.score; });
        var limit = 8;
        for (i = 0; i < Math.min(scored.length, limit); i++)
            rows.push(scored[i].row);
        if (rows.length === 0) {
            if (!root.scanDone && root.apps.length === 0)
                rows.push({ kind: "loading", id: "",
                            label: "Chargement des apps…", hint: "", icon: "" });
            else
                rows.push({ kind: "rofi", id: "",
                            label: root.apps.length === 0
                                ? "Aucune app trouvée — ouvrir rofi"
                                : "Aucun résultat — ouvrir rofi",
                            hint: "Entrée", icon: "" });
        }
        root.results = rows;
    }

    function applyIndex(text) {
        try {
            var d = JSON.parse(text || "{}");
            if (!d.apps) throw new Error("apps absent");
            var list = [];
            for (var id in d.apps)
                list.push({ id: id, name: d.apps[id].name || id,
                            icon: d.apps[id].icon || "",
                            system: !!d.apps[id].system });
            list.sort(function (x, y) {
                return x.name.localeCompare(y.name); });
            if (list.length > 0) {
                root.apps = list;
                root.loadError = "";
            }
            return list.length;
        } catch (e) {
            root.loadError = "appindex illisible";
            console.warn("launcher: appindex illisible");
            return 0;
        }
    }

    // Cache d'abord (écrit par la barre / appindex --json) : liste
    // immédiate, le scan ci-dessous ne fait que rafraîchir. Sans ça,
    // le launcher restait vide pendant tout le scan .desktop+icônes.
    FileView {
        path: Qt.resolvedUrl("../bar/appindex.json")
        watchChanges: false
        printErrors: false
        onLoaded: {
            if (root.apps.length === 0 && root.applyIndex(this.text()) > 0)
                root.rebuild(input.text);
        }
    }

    Process {
        id: scan
        command: ["/usr/bin/python3", root.appindexPath, "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.applyIndex(this.text || "");
                root.scanDone = true;
                root.rebuild(input.text);
            }
        }
        onExited: function (exitCode) {
            if (exitCode !== 0) {
                root.scanDone = true;
                root.loadError = "appindex code " + exitCode;
                root.rebuild(input.text);
            }
        }
    }

    Process { id: runner; command: ["/usr/bin/true"] }
    // startDetached : l'enfant survit à Qt.quit(). L'ancien
    // running=true + quit après 150 ms tuait hyprctl/app avant
    // l'exécution — rien ne se lançait.
    function runDetached(argv) {
        runner.command = argv;
        runner.startDetached();
        Qt.quit();
    }

    function dispatchExec(cmd) {
        root.runDetached(["/bin/sh", "-c", cmd]);
    }

    function doAction(id) {
        var session = Quickshell.env("XDG_SESSION_ID") || "";
        if (id === "reboot" || id === "poweroff") {
            var method = id === "reboot" ? "Reboot" : "PowerOff";
            root.runDetached(["dbus-send", "--system", "--print-reply",
                      "--dest=org.freedesktop.login1", "/org/freedesktop/login1",
                      "org.freedesktop.login1.Manager." + method,
                      "boolean:false"]);
        } else if (id === "suspend") {
            root.runDetached(["systemctl", "suspend"]);
        } else if (id === "lock") {
            root.dispatchExec("loginctl lock-session" + (session ? " " + session : ""));
        } else if (id === "logout") {
            // Sans session résolue, ne pas deviner (cf. launcher-actions.py).
            if (session)
                root.runDetached(["loginctl", "terminate-session", session]);
            else
                Qt.quit();
        }
    }

    function activate(row) {
        if (!row) return;
        if (row.kind === "cancel") { root.confirmId = ""; root.rebuild(input.text); }
        else if (row.kind === "confirm") { root.confirmId = ""; root.doAction(row.id); }
        else if (row.kind === "action") {
            var a = Logic.actionById(row.id);
            if (a.confirm) { root.confirmId = a.id; root.rebuild(input.text); }
            else root.doAction(a.id);
        }
        else if (row.kind === "calc")
            root.dispatchExec("printf %s " + JSON.stringify(row.id) + " | wl-copy");
        else if (row.kind === "shell")
            root.dispatchExec(row.id);
        else if (row.kind === "rofi")
            root.runDetached(["/bin/sh", "-c",
                              "exec \"$HOME/.config/rofi/scripts/launcher.sh\""]);
        else if (row.kind === "app")
            root.runDetached(["/usr/bin/python3", root.appindexPath,
                              "--launch", row.id]);
    }

    Component.onCompleted: {
        scan.running = true;
        root.rebuild("");
        var xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE || xhr.status !== 200)
                return;
            try {
                var p = JSON.parse(xhr.responseText);
                if (p.text) root.ink = p.text;
                if (p.bg) root.paper = p.bg;
                if (p.accent) root.accent = p.accent;
                if (p.textDim || p.dim) root.inkDim = p.textDim || p.dim;
            } catch (e) {}
        };
        xhr.open("GET", "http://127.0.0.1:8765/api/palette");
        xhr.send(null);
    }

    PanelWindow {
        anchors { top: true; bottom: true; left: true; right: true }
        exclusiveZone: 0
        color: "transparent"
        WlrLayershell.namespace: "sasquatch-launcher"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        onVisibleChanged: if (visible) input.forceActiveFocus()

        MouseArea { anchors.fill: parent; onClicked: Qt.quit() }

        Rectangle {
            id: card
            width: 680
            height: 72 + Math.max(1, root.results.length) * 44 + 16
            anchors.horizontalCenter: parent.horizontalCenter
            y: parent.height * 0.22
            radius: 16
            color: Qt.rgba(root.paper.r, root.paper.g, root.paper.b, 0.88)
            border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.18)

            Text {
                text: "よ"
                color: root.accent
                font.pixelSize: 20
                anchors { left: parent.left; top: parent.top
                          leftMargin: 18; topMargin: 20 }
            }

            TextInput {
                id: input
                anchors { left: parent.left; right: parent.right; top: parent.top
                          leftMargin: 52; rightMargin: 18; topMargin: 18 }
                color: root.ink
                font.pixelSize: 22
                focus: true
                onTextChanged: { root.confirmId = ""; root.rebuild(text);
                                 list.currentIndex = 0; }
                Keys.onEscapePressed: Qt.quit()
                Keys.onReturnPressed: root.activate(root.results[list.currentIndex])
                Keys.onEnterPressed: root.activate(root.results[list.currentIndex])
                Keys.onDownPressed: list.currentIndex =
                    Math.min(list.currentIndex + 1, root.results.length - 1)
                Keys.onUpPressed: list.currentIndex =
                    Math.max(list.currentIndex - 1, 0)
                Text {
                    visible: !input.text
                    text: "Apps, calcul, reboot, > commande…"
                    color: root.inkDim
                    font.pixelSize: 22
                }
            }

            ListView {
                id: list
                anchors { left: parent.left; right: parent.right
                          top: input.bottom; bottom: parent.bottom
                          margins: 8; topMargin: 12 }
                model: root.results
                clip: true
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: list.width
                    height: 44
                    radius: 10
                    color: index === list.currentIndex
                        ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.18)
                        : "transparent"
                    Image {
                        visible: !!modelData.icon
                        source: modelData.icon ? "file://" + modelData.icon : ""
                        width: 28; height: 28
                        anchors { left: parent.left; leftMargin: 12
                                  verticalCenter: parent.verticalCenter }
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                    }
                    Text {
                        text: modelData.label
                        color: root.ink
                        font.pixelSize: 17
                        elide: Text.ElideRight
                        anchors { left: parent.left; leftMargin: 52
                                  right: hint.left; rightMargin: 12
                                  verticalCenter: parent.verticalCenter }
                    }
                    Text {
                        id: hint
                        text: modelData.hint
                        color: root.inkDim
                        font.pixelSize: 13
                        anchors { right: parent.right; rightMargin: 14
                                  verticalCenter: parent.verticalCenter }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.activate(modelData)
                    }
                }
            }
        }
    }
}
