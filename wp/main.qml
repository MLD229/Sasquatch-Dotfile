// Sasquatch Wallpaper Picker — sélecteur de fonds d'écran (Quickshell, Super+Y)
//
// Remplace waypaper comme outil de changement de wallpaper. Backend = serveur
// CC (127.0.0.1:8765) : liste, miniatures, choix de dossier (zenity côté
// serveur), application → apply-wallpaper.sh → theme-apply.sh → toute la
// palette du dotfile suit (cc/bar, kitty, fastfetch, CC, overlays japonais).
//
// Le « souvenir » du dossier = la config waypaper (clé folder=) : le sélecteur
// retombe dessus au lancement ; sur un fresh install où le dossier n'existe
// pas, l'UI affiche un bandeau et invite à choisir une image.
//
// Deux boutons de choix : « Dossier source… » (zenity dossier, mémorise
// folder= et recharge la liste sans appliquer) et « Choisir une image… »
// (zenity fichier, applique ; le dossier mémorisé suit le fichier).
//
// Recherche : champ en haut à droite, filtre la liste (filmstrip + navigation +
// compteur) sur le NOM des images. Insensible à la casse et aux accents,
// multi-mots dans n'importe quel ordre (« red spider » trouve
// « spider-man-...-red-...jpg »), les correspondances exactes remontent en tête.
//
// Style : même structure que le CC (veil + panneau glassmorphism centré avec
// dimensions explicites — jamais de ColumnLayout en fill direct dans la
// FloatingWindow), palette dynamique pollée via /api/palette, crossfade entre
// images, molette, filmstrip de miniatures (cache serveur).

import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "qml"

FloatingWindow {
    id: root

    // Token par installation (sécurité serveurs locaux) : lu via FileView
    // (inotify, aucun Timer/poll), envoyé en X-Sasquatch-Token sur chaque XHR.
    property FileView _tokenFile: FileView {
        path: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state"))
              + "/sasquatch/token"
        blockLoading: true
        watchChanges: true
        onFileChanged: reload()
    }
    function _sasquatchToken() {
        try { return String(_tokenFile.text() || "").trim(); } catch (e) { return ""; }
    }
    title: "Sasquatch Wallpaper"
    implicitWidth: Screen.width
    implicitHeight: Screen.height
    visible: true
    color: "transparent"

    // Palette (fallback Catppuccin Mocha, pollée /api/palette toutes les 2 s)
    property color cBg: "#1e1e2e"
    property color cBgSolid: "#181825"
    property color cCard: "#181825"
    property color cCardSolid: "#181825"
    property color cOverlay: "#000000"
    property color cText: "#cdd6f4"
    property color cTextDim: "#a6adc8"
    property color cAccent: "#89b4fa"
    property color cAccent2: "#94e2d5"
    property color cGood: "#a6e3a1"
    property color cWarn: "#f9e2af"
    property color cHot: "#f38ba8"

    // État du sélecteur
    property var wp: ({folder: "", folderExists: false, current: "", files: []})
    // results = liste FILTRÉE (c'est elle que l'UI affiche et parcourt)
    property var results: []
    property string query: ""
    property int idx: 0
    property bool applyBusy: false
    property bool picking: false
    property string curPath: ""
    property string oldPath: ""
    property string curName: ""

    // ---------- API helper (XHR, comme le CC) ----------
    function api(method, path, body, cb, timeoutMs) {
        var xhr = new XMLHttpRequest();
        xhr.timeout = timeoutMs || 3000;
        // Callback UNE seule fois : timeout/erreur puis DONE rappelaient cb
        // (applyBusy/picking relâchés deux fois, rechargements en double).
        var done = false;
        function finish(v) { if (!done) { done = true; if (cb) cb(v); } }
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE) {
                if (xhr.status >= 200 && xhr.status < 300) {
                    var parsed = null;
                    try { parsed = JSON.parse(xhr.responseText); } catch (e) { parsed = null; }
                    finish(parsed);
                } else {
                    finish(null);
                }
            }
        };
        xhr.ontimeout = function() { finish(null); };
        xhr.onerror = function() { finish(null); };
        try {
            xhr.open(method, "http://127.0.0.1:8765" + path);
            var _tok = root._sasquatchToken();
            if (_tok.length > 0) xhr.setRequestHeader("X-Sasquatch-Token", _tok);
            if (body !== null && body !== undefined) {
                xhr.setRequestHeader("Content-Type", "application/json");
                xhr.send(JSON.stringify(body));
            } else {
                xhr.send();
            }
        } catch (e) {
            finish(null);
        }
    }

    // Chemin → URL file:// : encoder chaque segment (un nom avec # ou ?
    // coupait l'URL, l'aperçu restait vide alors que la miniature marchait).
    function fileUrl(path) {
        if (!path) return "";
        return "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    // ---------- normalisation (recherche) ----------
    // Pas de String.normalize() garanti dans le moteur QML : table d'accents.
    function deaccent(s) {
        var map = {
            "à": "a", "â": "a", "ä": "a", "á": "a", "ã": "a", "å": "a",
            "é": "e", "è": "e", "ê": "e", "ë": "e",
            "í": "i", "ì": "i", "î": "i", "ï": "i",
            "ó": "o", "ò": "o", "ô": "o", "ö": "o", "õ": "o", "ø": "o",
            "ù": "u", "û": "u", "ü": "u", "ú": "u",
            "ç": "c", "ñ": "n", "ý": "y", "ÿ": "y",
            "œ": "oe", "æ": "ae", "ß": "ss"
        };
        var out = "";
        for (var i = 0; i < s.length; i++) {
            var c = s.charAt(i);
            out += (map[c] !== undefined) ? map[c] : c;
        }
        return out;
    }

    // « spider-man_2.png » → « spider man 2 »
    function normName(name) {
        var n = deaccent(("" + name).toLowerCase());
        n = n.replace(/\.[a-z0-9]{1,5}$/, "");          // extension
        n = n.replace(/[^a-z0-9]+/g, " ");              // séparateurs → espaces
        return n.replace(/^\s+/, "").replace(/\s+$/, "");
    }

    function normQuery() {
        var q = deaccent(root.query.toLowerCase());
        q = q.replace(/[^a-z0-9]+/g, " ");
        return q.replace(/^\s+/, "").replace(/\s+$/, "");
    }

    function hasFilter() { return root.normQuery().length > 0; }

    // ---------- données ----------
    function loadWallpapers() {
        root.api("GET", "/api/wallpapers", null, function(res) {
            if (!res) return;
            root.wp = res;
            root.curPath = res.current || "";
            root.curName = "";
            root.rebuild();
        });
    }

    // Recalcule la liste filtrée. La sélection courante est conservée si elle
    // est encore dedans, sinon on retombe sur le premier résultat.
    function rebuild() {
        var all = root.wp.files || [];
        var q = root.normQuery();
        var out = [];

        if (q.length === 0) {
            out = all.slice(0);
        } else {
            var toks = q.split(" ");
            var hits = [];
            for (var i = 0; i < all.length; i++) {
                var n = root.normName(all[i].name);
                var ok = true;
                var first = -1;
                for (var j = 0; j < toks.length; j++) {
                    var p = n.indexOf(toks[j]);
                    if (p < 0) { ok = false; break; }
                    if (first < 0 || p < first) first = p;
                }
                if (!ok) continue;
                // la requête entière (ordre exact) passe devant, puis la
                // position de la 1re occurrence.
                var exact = (n.indexOf(q) >= 0) ? 0 : 1;
                hits.push({ f: all[i], rank: exact * 1000 + first });
            }
            hits.sort(function(a, b) { return a.rank - b.rank; });
            for (var k = 0; k < hits.length; k++) out.push(hits[k].f);
        }

        root.results = out;

        if (out.length === 0) {
            root.idx = 0;
            root.curPath = "";
            root.curName = "";
            return;
        }
        var found = -1;
        for (var m = 0; m < out.length; m++) {
            if (out[m].path === root.curPath) { found = m; break; }
        }
        root.setCurrent(found < 0 ? 0 : found);
    }

    function setCurrent(n) {
        if (n < 0 || n >= root.results.length) return;
        if (root.results[n].path !== root.curPath) root.oldPath = root.curPath;
        root.idx = n;
        root.curPath = root.results[n].path;
        root.curName = root.results[n].name;
        if (strip) strip.positionViewAtIndex(n, ListView.Contain);
    }

    function goTo(n) {
        var len = root.results.length;
        if (len === 0) return;
        if (n < 0) n = len - 1;
        if (n >= len) n = 0;
        if (n === root.idx) return;
        root.setCurrent(n);
    }

    function clearQuery() {
        searchField.text = "";
        root.query = "";
        searchField.forceActiveFocus();
    }

    function escapeAction() {
        if (root.query.length > 0) root.clearQuery();
        else Qt.quit();
    }

    // ---------- actions ----------
    // Dossier source : zenity dossier, puis mémorisation folder= côté
    // backend et rechargement de la liste, sans appliquer de fond.
    function pickFolder() {
        if (root.picking) return;
        root.picking = true;
        root.api("POST", "/api/wallpaper/pick", {kind: "folder"}, function(res) {
            if (!res || !res.ok) {
                root.picking = false;
                searchField.forceActiveFocus();
                return;
            }
            root.api("POST", "/api/wallpaper/folder", {folder: res.path}, function(r2) {
                root.picking = false;
                searchField.forceActiveFocus();
                if (r2 && r2.ok) root.loadWallpapers();
            }, 30000);
        }, 200000);
    }

    // Image : le dossier mémorisé suit (le backend écrit folder=dirname
    // du fichier), donc la liste se recharge autour d'elle.
    function pickFile() {
        if (root.picking) return;
        root.picking = true;
        root.api("POST", "/api/wallpaper/pick", {kind: "file"}, function(res) {
            if (!res || !res.ok) {
                root.picking = false;
                searchField.forceActiveFocus();   // zenity a pris le focus
                return;
            }
            root.api("POST", "/api/wallpaper/apply", {file: res.path}, function(r2) {
                root.picking = false;
                searchField.forceActiveFocus();
                if (r2 && r2.ok) root.loadWallpapers();
            }, 30000);
        }, 200000);
    }

    function applyCurrent() {
        var files = root.results;
        if (root.applyBusy || !files || files.length === 0) return;
        root.applyBusy = true;
        root.api("POST", "/api/wallpaper/apply", {file: files[root.idx].path}, function(res) {
            root.applyBusy = false;
            if (res && res.ok) root.loadWallpapers();
        }, 30000);
    }

    function randomPick() {
        // 🎲 : pioche dans la liste AFFICHÉE (donc dans le filtre s'il y en a)
        var files = root.results;
        if (!files || files.length === 0) return;
        if (files.length === 1) { root.goTo(0); return; }
        var n = root.idx;
        while (n === root.idx) n = Math.floor(Math.random() * files.length);
        root.goTo(n);
    }

    // ---------- cycle de vie ----------
    onCurPathChanged: {
        imgOld.opacity = 1.0;
        fadeTimer.start();
    }
    Timer { id: fadeTimer; interval: 40; repeat: false; onTriggered: imgOld.opacity = 0.0 }

    onQueryChanged: root.rebuild()

    // ⚠️ Ne PAS quitter quand zenity (sélecteur lancé par le serveur) s'ouvre
    // par-dessus : la FloatingWindow perd visible=true, et un Qt.quit() à ce
    // moment annulerait le XHR pick → le serveur répond dans le vide
    // (BrokenPipe) → la sélection n'est jamais appliquée ni mémorisée.
    // On ne quitte que si l'utilisateur ferme vraiment (toggle wp.sh /
    // closewindow) alors qu'aucun pick n'est en cours.
    onVisibleChanged: {
        if (!visible && !root.picking) Qt.quit();
    }
    // Une seule voie par touche (Shortcut = niveau fenêtre, marche quel que
    // soit l'élément focalisé) : pas de doublon avec des Keys.on*Pressed.
    Shortcut { sequence: "Escape"; onActivated: root.escapeAction() }
    Shortcut { sequence: "Left";  onActivated: root.goTo(root.idx - 1) }
    Shortcut { sequence: "Right"; onActivated: root.goTo(root.idx + 1) }
    Shortcut { sequence: "Return"; onActivated: root.applyCurrent() }

    // ---------- pollers ----------
    Timer { interval: 2000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: root.api("GET", "/api/palette", null, function(p) {
            if (!p) return;
            // Champs absents = garder la valeur courante (palette partielle
            // ne doit pas mettre les couleurs à undefined).
            root.cBg = p.bg || root.cBg; root.cBgSolid = p.bgSolid || root.cBgSolid;
            root.cCard = p.card || root.cCard; root.cCardSolid = p.cardSolid || root.cCardSolid;
            root.cText = p.text || root.cText; root.cTextDim = p.textDim || root.cTextDim;
            root.cAccent = p.accent || root.cAccent; root.cAccent2 = p.accent2 || root.cAccent2;
            root.cOverlay = p.overlay || root.cOverlay;
            root.cGood = p.good || root.cGood; root.cWarn = p.warn || root.cWarn;
            root.cHot = p.hot || root.cHot;
        });
    }

    Component.onCompleted: {
        root.loadWallpapers();
        searchField.forceActiveFocus();
    }

    // ── UI (structure CC : veil + panel centré à dimensions explicites) ──
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(root.cBg.r, root.cBg.g, root.cBg.b, 0.74)
        // clic sur la voile = fermer (comme le CC)
        MouseArea { anchors.fill: parent; onClicked: Qt.quit() }
    }

    RowLayout {
        anchors.centerIn: parent
        spacing: 0

        Rectangle {
            id: panel
            Layout.preferredWidth: Math.min(1500, root.width - 90)
            Layout.preferredHeight: Math.min(920, root.height - 90)
            radius: 22
            color: Qt.rgba(root.cCard.r, root.cCard.g, root.cCard.b, 0.94)
            border.width: 1
            border.color: Qt.rgba(root.cAccent.r, root.cAccent.g, root.cAccent.b, 0.35)

            opacity: 0
            scale: 0.98
            Component.onCompleted: { opacity = 1; scale = 1; }
            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

            // clics sur le panneau (hors boutons) : ne pas fermer, rendre le
            // clavier au champ de recherche
            MouseArea {
                anchors.fill: parent
                onClicked: searchField.forceActiveFocus()
            }

            // Molette N'IMPORTE OÙ sur le panneau = changer de wallpaper
            // (les WheelHandler plus profonds — preview, filmstrip — gagnent).
            WheelHandler {
                onWheel: (event) => {
                    if (event.angleDelta.y !== 0)
                        root.goTo(root.idx - (event.angleDelta.y > 0 ? 1 : -1));
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 26
                spacing: 14

                // ── En-tête : titre + dossier + recherche + choix ──
                RowLayout { spacing: 12; Layout.fillWidth: true; Layout.preferredHeight: 42
                    Text { text: "壁紙"; font.pixelSize: 27; font.weight: Font.Bold; color: root.cAccent }
                    Rectangle { width: 1; height: 30; color: Qt.rgba(root.cTextDim.r, root.cTextDim.g, root.cTextDim.b, 0.35) }
                    ColumnLayout { spacing: 0
                        Text { text: "Sélecteur de fonds d'écran"; font.pixelSize: 15; font.weight: Font.DemiBold; color: root.cText }
                        Text {
                            text: root.wp.folder || "aucun dossier"
                            font.pixelSize: 12; color: root.cTextDim
                            elide: Text.ElideMiddle; Layout.maximumWidth: 420
                        }
                    }
                    Item { Layout.fillWidth: true }

                    // ── Champ de recherche : filtre la liste en direct ──
                    Rectangle {
                        id: searchBox
                        Layout.preferredWidth: 300
                        Layout.preferredHeight: 38
                        radius: 11
                        color: Qt.rgba(root.cCardSolid.r, root.cCardSolid.g, root.cCardSolid.b, 0.9)
                        border.width: 1
                        border.color: searchField.activeFocus
                                      ? Qt.rgba(root.cAccent.r, root.cAccent.g, root.cAccent.b, 0.8)
                                      : Qt.rgba(root.cTextDim.r, root.cTextDim.g, root.cTextDim.b, 0.22)

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: 11
                            visible: searchField.text.length === 0
                            text: "🔎 Rechercher une image…"
                            font.pixelSize: 13
                            color: Qt.rgba(root.cTextDim.r, root.cTextDim.g, root.cTextDim.b, 0.75)
                        }

                        TextInput {
                            id: searchField
                            anchors.left: parent.left
                            anchors.leftMargin: 11
                            anchors.right: clearHit.left
                            anchors.rightMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            verticalAlignment: TextInput.AlignVCenter
                            color: root.cText
                            selectionColor: root.cAccent
                            selectedTextColor: root.cBgSolid
                            font.pixelSize: 13
                            clip: true
                            // Filtre en direct : on ne touche pas à wp, on
                            // reconstruit seulement la liste affichée.
                            onTextChanged: {
                                if (root.query !== text) root.query = text;
                            }
                        }

                        // Compteur de résultats + ✕ de remise à zéro
                        Item {
                            id: clearHit
                            width: searchField.text.length > 0 ? 52 : 0
                            height: parent.height
                            anchors.right: parent.right

                            Text {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                visible: searchField.text.length > 0
                                text: root.results.length
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: root.results.length === 0 ? root.cHot : root.cAccent
                            }
                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                visible: searchField.text.length > 0
                                text: "✕"
                                font.pixelSize: 13
                                color: clearMa.containsMouse ? root.cHot : root.cTextDim
                                MouseArea {
                                    id: clearMa
                                    anchors.fill: parent
                                    anchors.margins: -6
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.clearQuery()
                                }
                            }
                        }
                    }

                    WpButton {
                        label: root.picking ? "…" : "📁 Dossier source…"
                        fg: root.cText; bg: root.cCardSolid
                        disabled: root.picking
                        onClicked: root.pickFolder()
                    }
                    WpButton {
                        label: root.picking ? "…" : "🖼 Choisir une image…"
                        fg: root.cText; bg: root.cCardSolid
                        disabled: root.picking
                        onClicked: root.pickFile()
                    }
                    WpButton { label: "✕"; fg: root.cHot; bg: root.cCardSolid; onClicked: Qt.quit() }
                }

                // ── Preview : image + crossfade + molette ──
                Item {
                    id: previewArea
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 200
                    clip: true

                    Image {
                        id: imgOld
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectFit
                        source: root.fileUrl(root.oldPath)
                        opacity: 0
                        Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                    }
                    Image {
                        id: imgNew
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectFit
                        source: root.fileUrl(root.curPath)
                        smooth: true
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !root.wp.folderExists && root.wp.files.length === 0
                        text: "⚠ Dossier introuvable — clique « Choisir une image… » pour repartir d'un fichier"
                        color: root.cWarn; font.pixelSize: 17
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: root.wp.folderExists && root.wp.files.length === 0
                        text: "Aucune image dans ce dossier"
                        color: root.cTextDim; font.pixelSize: 17
                    }
                    // Recherche sans résultat : on le dit au lieu de laisser
                    // une zone vide.
                    Text {
                        anchors.centerIn: parent
                        visible: root.wp.files.length > 0 && root.results.length === 0
                        text: "Aucune image ne correspond à « " + root.query + " »"
                        color: root.cWarn; font.pixelSize: 17
                    }

                    // Molette = défilement stylé
                    WheelHandler {
                        onWheel: (event) => {
                            if (event.angleDelta.y !== 0)
                                root.goTo(root.idx - (event.angleDelta.y > 0 ? 1 : -1));
                        }
                    }
                }

                // ── Filmstrip : miniatures (liste filtrée, cache serveur) ──
                ListView {
                    id: strip
                    Layout.fillWidth: true
                    Layout.preferredHeight: 66
                    orientation: ListView.Horizontal
                    spacing: 7
                    clip: true
                    model: root.results

                    // Molette sur la liste = la faire défiler horizontalement
                    // (le drag natif marche aussi) — PAS changer de wallpaper.
                    WheelHandler {
                        onWheel: (event) => {
                            if (event.angleDelta.y !== 0)
                                strip.contentX -= event.angleDelta.y > 0 ? 70 : -70;
                        }
                    }
                    delegate: Item {
                        required property var modelData
                        required property int index
                        width: 104; height: 66
                        Rectangle {
                            anchors.fill: parent
                            radius: 9
                            color: root.idx === index ? Qt.rgba(root.cAccent.r, root.cAccent.g, root.cAccent.b, 0.16)
                                                      : Qt.rgba(root.cCardSolid.r, root.cCardSolid.g, root.cCardSolid.b, 0.9)
                            border.width: root.idx === index ? 2 : 1
                            border.color: root.idx === index ? root.cAccent
                                                              : Qt.rgba(root.cTextDim.r, root.cTextDim.g, root.cTextDim.b, 0.2)
                            Image {
                                anchors.fill: parent
                                anchors.margins: 3
                                fillMode: Image.PreserveAspectCrop
                                source: "http://127.0.0.1:8765/api/wallpaper/thumb?file=" + encodeURIComponent(modelData.path)
                                sourceSize: Qt.size(200, 120)
                                smooth: true
                            }
                            MouseArea {
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.goTo(index)
                            }
                        }
                    }
                }

                // ── Pied : navigation + compteur + nom + appliquer ──
                RowLayout { spacing: 14; Layout.fillWidth: true; Layout.preferredHeight: 42
                    WpButton { label: "‹"; fg: root.cText; bg: root.cCardSolid; onClicked: root.goTo(root.idx - 1) }
                    WpButton { label: "›"; fg: root.cText; bg: root.cCardSolid; onClicked: root.goTo(root.idx + 1) }
                    WpButton { label: "🎲 Aléatoire"; fg: root.cText; bg: root.cCardSolid; onClicked: root.randomPick() }
                    ColumnLayout { spacing: 0
                        Text {
                            property int total: root.wp.files.length
                            text: root.results.length > 0
                                  ? (root.idx + 1) + " / " + root.results.length
                                    + (root.hasFilter() ? "   ·   " + root.results.length + " sur " + total : "")
                                  : "—"
                            font.pixelSize: 13; color: root.cAccent; font.weight: Font.DemiBold
                        }
                        Text {
                            text: root.curName || (root.hasFilter() ? "aucune correspondance" : "—")
                            font.pixelSize: 12; color: root.cTextDim
                            elide: Text.ElideMiddle; Layout.maximumWidth: 420
                        }
                    }
                    Item { Layout.fillWidth: true }
                    WpButton {
                        label: root.applyBusy ? "Application…" : "Appliquer"
                        accent: true
                        accentColor: root.cAccent
                        disabled: root.applyBusy || root.results.length === 0
                        onClicked: root.applyCurrent()
                    }
                }
            }
        }
    }
}
