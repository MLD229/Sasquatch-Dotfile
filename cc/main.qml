// Sasquatch Control Center — よはく (yohaku, « le blanc laissé »).
//
// Le CC n'est plus un panneau : c'est une inscription écrite sur le fond
// d'écran, dans sa partie calme. L'image (lumgrid) décide du côté et de la
// densité du voile ; le sceau marque la page ; on agit en écrivant.
// Contrats backend inchangés (capture : POST /api/screenshot?mode=…).
import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import "qml"
import "pages"
import Sasquatch.Widgets 1.0
import "widgets/Sasquatch/Widgets/Yohaku.js" as Yohaku

FloatingWindow {
    id: root

    title: "Sasquatch CC"
    implicitWidth: Screen.width
    implicitHeight: Screen.height
    visible: true
    color: "transparent"

    // ---------- state ----------
    // Vrai tant qu'aucune requête n'a abouti ni échoué (pas de point rouge au démarrage).
    readonly property bool serverOk: (Api.okCount + Api.failCount === 0) ? true : Api.online
    property bool everShown: false
    // true while the panel is hidden for a screenshot / OCR selection;
    // prevents quit() during the hide.
    property bool suppressQuit: false
    // true while a screenshot request is in flight; blocks double-click.
    property bool shotBusy: false
    // Fermeture en cours : garde anti-réentrance (clic extérieur, Échap,
    // croix, closewindow Hyprland et onVisibleChanged convergent ici).
    property bool closing: false
    // Stats partagées (Env, refcount) : demandées seulement fenêtre visible.
    readonly property var stats: Env.stats
    // Page affichée : "home" (board de widgets) | "widgets" (Studio, l'espace
    // widget) | "sys" (perf) | "tools" (outils)
    property string page: "home"
    property string shotStatus: ""

    // ---------- helpers ----------
    function quit() {
        if (root.closing)
            return;
        root.closing = true;
        // Le serveur backend est un service systemd user (sasquatch-cc) :
        // il vit en permanence, le CC ne fait que se fermer. NE PAS appeler
        // /api/close (ça tuerait le serveur → restart inutile à chaque
        // ouverture + perte de la synchro musique).
        // Démapper AVANT de quitter : l'input est rendu au bureau tout de
        // suite, même si la sortie du process prend un instant. Sans ça,
        // la fenêtre plein écran invisible continuait de capter les clics.
        root.visible = false;
        Qt.quit();
    }
    // closewindow (toggle Super+G) : ne jamais laisser un process caché
    // derrière une fenêtre démapée, il bloquerait l'écran en invisible.
    onClosing: function (close) {
        close.accepted = true;
        root.quit();
    }

    // Hide the panel, take a screenshot, then restore. The panel must not
    // appear in the capture, so we unmap (visible=false) BEFORE asking the
    // server, and only restore once the capture completed (server responds
    // after grim/slurp finishes, with a long timeout for interactive area/window).
    function takeScreenshot(mode) {
        if (shotBusy) return;  // block double-click while a capture is in flight
        shotBusy = true;
        suppressQuit = true;
        visible = false;
        Api.post("/api/screenshot?mode=" + mode, {}, function(res) {
            shotBusy = false;
            suppressQuit = false;
            visible = true;
            // Retour visible : un échec (sélection annulée, outil manquant)
            // ne doit pas laisser le bouton muet.
            shotStatus = (res && res.ok) ? Lang.t("とれたよ ✓", "capturé ✓")
                                         : ("⚠ " + ((res && res.error) || "capture impossible"));
        }, 120000);
    }

    // ---------- composition : l'image décide ----------
    readonly property int margin: 64       // passe aussi sous la barre (40 px)
    readonly property real inkColW: Math.min(root.width - 2 * root.margin,
                                             Math.max(640, Math.min(940, Math.round(root.width * 0.46))))
    readonly property var lumGrid: ({ w: Theme.lumGridW, h: Theme.lumGridH,
                                      values: Theme.lumValues, detail: Theme.detailValues })
    readonly property var frame: ({ screenW: root.width, screenH: root.height, margin: root.margin,
                                    colW: root.inkColW, imgW: painting.implicitWidth,
                                    imgH: painting.implicitHeight, ink: Theme.ink,
                                    wash: Theme.bgSolid })
    readonly property var compo: Yohaku.place(root.lumGrid, root.frame)
    // L'atelier prend toute la largeur : c'est une surface de travail.
    readonly property bool wide: root.page === "widgets" && root.widgetId === ""
    readonly property bool compactHead: root.wide || root.widgetId !== ""
    readonly property real colX: root.wide ? root.margin : root.compo.x
    readonly property real colW: root.wide ? root.width - 2 * root.margin : root.inkColW
    readonly property string side: root.wide ? "full" : root.compo.side
    readonly property bool painted: painting.status === Image.Ready
    // Sans image (chemin inconnu), les fenêtres restent derrière : voile dense.
    readonly property real washAlpha: Math.max(root.compo.alpha, root.wide ? 0.6 : 0,
                                               root.painted ? 0 : 0.82)
    Binding { target: Theme; property: "backdrop"; value: root.compo.backdrop }

    // ---------- heure, phrase, état ----------
    property date clock: new Date()
    readonly property string greeting: {
        var h = root.clock.getHours();
        if (h < 5) return Lang.t("おやすみ", "Bonne nuit");
        if (h < 11) return Lang.t("おはよう", "Bonjour");
        if (h < 18) return Lang.t("こんにちは", "Bon après-midi");
        return Lang.t("こんばんは", "Bonsoir");
    }
    readonly property var kanaDays: ["ついたち", "ふつか", "みっか", "よっか", "いつか", "むいか",
        "なのか", "ようか", "ここのか", "とおか", "じゅういちにち", "じゅうににち", "じゅうさんにち",
        "じゅうよっか", "じゅうごにち", "じゅうろくにち", "じゅうしちにち", "じゅうはちにち",
        "じゅうくにち", "はつか", "にじゅういちにち", "にじゅうににち", "にじゅうさんにち",
        "にじゅうよっか", "にじゅうごにち", "にじゅうろくにち", "にじゅうしちにち",
        "にじゅうはちにち", "にじゅうくにち", "さんじゅうにち", "さんじゅういちにち"]
    readonly property string dateText: {
        var d = root.clock, m = d.getMonth(), w = d.getDay();
        if (Lang.ja)
            return ["いち", "に", "さん", "し", "ご", "ろく", "しち", "はち", "く", "じゅう",
                    "じゅういち", "じゅうに"][m] + "がつ " + root.kanaDays[d.getDate() - 1] + "  "
                   + ["にち", "げつ", "か", "すい", "もく", "きん", "ど"][w] + "ようび";
        return Env.dayShort[w] + " " + d.getDate() + " " + Env.monthLong[m];
    }
    // La machine parle en un mot ; le chiffre n'apparaît que s'il explique.
    readonly property var mood: {
        var s = root.stats;
        if (!root.serverOk)
            return { text: Lang.t("さーばーに つながらない", "Serveur injoignable"), color: Theme.hot };
        if (!s || !s.hostname)
            return { text: "", color: Theme.inkDim };
        var t = Math.max(s.cpu_temp || 0, s.gpu_temp || 0);
        var ram = s.ram ? s.ram.pct : 0;
        if (t >= 80)
            return { text: Lang.t("ぱそこんが あつい", "La machine chauffe") + "  " + Math.round(t) + "°", color: Theme.hot };
        if ((s.cpu || 0) >= 80 || ram >= 85)
            return { text: Lang.t("ぱそこんは いそがしい", "La machine est chargée") + "  cpu "
                           + Math.round(s.cpu || 0) + " %, ram " + Math.round(ram) + " %", color: Theme.warn };
        return { text: Lang.t("ぱそこんは しずか", "La machine est calme"), color: Theme.inkDim };
    }

    // ---------- les quatre espaces et les actions ----------
    readonly property var spaces: [
        { id: "home", kana: "ほーむ", fr: "Accueil", more: ["home", "hoomu"] },
        { id: "widgets", kana: "うぃじぇっと", fr: "Widgets", more: ["atelier", "studio", "wijetto"] },
        { id: "sys", kana: "しすてむ", fr: "Système", more: ["system", "shisutemu", "cpu", "ram"] },
        { id: "tools", kana: "どうぐ", fr: "Outils", more: ["tools", "dougu"] }
    ]
    readonly property var commands: {
        function c(id, kana, fr, more) {
            return { id: id, label: Lang.t(kana, fr), keys: [kana, fr].concat(more) };
        }
        var out = root.spaces.map(function (s) { return c(s.id, s.kana, s.fr, s.more); });
        // une entrée par type posé qui a une page (l'exemplaire du CC d'abord)
        WidgetStore.pageTypes.forEach(function (type) {
            var list = WidgetStore.ofType(type);
            if (list.length === 0)
                return;
            var pick = list.filter(function (i) { return i.host === "cc"; })[0] || list[0];
            var name = WidgetStore.title(type);
            out.push(c("widget:" + pick.id, name + " の せってい", "Réglages : " + name, [name, type]));
        });
        if (WidgetStore.ofType("wave").length === 0)
            out.push(c("wave", "ふでなみを おく", "Poser ふでなみ (visualiseur)",
                       ["ふでなみ", "fudenami", "visualiseur", "cava", "wave"]));
        if (root.missingRings.length > 0)
            out.push(c("rings", "えんそうを おく", "Poser les anneaux CPU, GPU, RAM",
                       ["えんそう", "anneau", "ring", "gpu"]));
        return out.concat([
            c("full", "すくしょ ぜんぶ", "Capturer l’écran", ["sukusho", "screenshot", "capture"]),
            c("area", "すくしょ はんい", "Capturer une zone", ["sukusho", "hani", "zone", "capture"]),
            c("window", "すくしょ まど", "Capturer une fenêtre", ["sukusho", "mado", "capture"]),
            c("translate", "ほんやく", "Traduire une zone", ["honyaku", "translate", "ocr"]),
            c("song", "この きょく", "Reconnaître la musique", ["きょく", "kyoku", "musique", "shazam"]),
            c("close", "とじる", "Fermer", ["tojiru", "quitter", "close"])
        ]);
    }
    // Page d'un widget : un niveau SOUS l'espace courant (le sceau ne bouge pas).
    property string widgetId: ""
    function go(space) {
        root.widgetId = "";
        root.page = space;
    }
    function openWidget(id) {
        var inst = WidgetStore.byId(id);
        if (!inst || WidgetStore.pageTypes.indexOf(inst.type) < 0)
            return;
        fude.clear();
        root.widgetId = id;
    }
    IpcHandler {
        target: "cc"
        function open(id: string) { root.openWidget(id) }
    }

    readonly property var missingRings: ["cpu", "gpu", "ram"].filter(function (m) {
        return !WidgetStore.ofType("ring").some(function (i) {
            return i.host === "cc" && i.options && i.options.metric === m;
        });
    })

    function run(id) {
        if (id === "wave") {
            WidgetStore.write({ op: "add", type: "wave", host: "cc", variant: "normal" });
            root.go("home");
            return;
        }
        if (id === "rings") {
            root.missingRings.forEach(function (m) {
                WidgetStore.write({ op: "add", type: "ring", host: "cc", variant: "normal", options: { metric: m } });
            });
            root.go("home");
            return;
        }
        if (id.indexOf("widget:") === 0) {
            root.openWidget(id.slice(7));
            return;
        }
        if (id === "full" || id === "area" || id === "window") {
            root.takeScreenshot(id);
        } else if (id === "translate" || id === "song") {
            root.go("tools");
            Qt.callLater(function () {
                var p = pageLoader.item;
                if (p && id === "translate") p.translateScreen();
                else if (p) p.recognize();
            });
        } else if (id === "close") {
            root.quit();
        } else {
            root.go(id);
        }
    }

    onVisibleChanged: {
        Env.want("cc:shell-stats", "stats", visible);
        if (visible) everShown = true;
        // Quit only after the window was actually shown once.
        if (everShown && !visible && !suppressQuit) quit();
    }
    Component.onDestruction: Env.want("cc:shell-stats", "stats", false)
    Component.onCompleted: {
        Env.want("cc:shell-stats", "stats", visible);
        Qt.callLater(function () {
            fude.focusInput();
            var wanted = Quickshell.env("SASQUATCH_CC_OPEN");
            if (wanted)
                root.openWidget(wanted);
        });
    }

    Shortcut { sequence: "Ctrl+1"; onActivated: root.go("home") }
    Shortcut { sequence: "Ctrl+2"; onActivated: root.go("widgets") }
    Shortcut { sequence: "Ctrl+3"; onActivated: root.go("sys") }
    Shortcut { sequence: "Ctrl+4"; onActivated: root.go("tools") }
    Shortcut { sequence: "Ctrl+Up"; onActivated: inkNav.step(-1) }
    Shortcut { sequence: "Ctrl+Down"; onActivated: inkNav.step(1) }
    Shortcut { sequence: "Ctrl+Left"; onActivated: inkNav.step(-1) }
    Shortcut { sequence: "Ctrl+Right"; onActivated: inkNav.step(1) }
    Shortcut { sequence: "Ctrl+K"; onActivated: fude.focusInput() }
    Shortcut {
        sequence: "Escape"
        // Don't steal Escape while typing in the image-search / translate field.
        enabled: !(pageLoader.item && pageLoader.item.searchFocused === true)
        onActivated: fude.text.length > 0 ? fude.clear()
                     : root.widgetId !== "" ? root.widgetId = "" : root.quit()
    }

    // Un seul Timer (inchangé) : réveil à la minute, fenêtre visible seulement.
    Timer {
        running: root.visible
        repeat: true
        triggeredOnStart: true
        interval: 60000
        onTriggered: {
            var d = new Date();
            root.clock = d;
            interval = 60000 - (d.getSeconds() * 1000 + d.getMilliseconds()) + 50;
        }
    }

    Item {
        id: stage
        anchors.fill: parent
        // Taper n'importe où écrit sur le pinceau.
        Keys.onPressed: function (ev) {
            if (ev.text.length === 1 && ev.text.charCodeAt(0) > 32 && ev.text.charCodeAt(0) !== 127
                    && !(ev.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                fude.type(ev.text);
                ev.accepted = true;
            }
        }

        // ---------- la peinture : le fond d'écran revient au premier plan ----------
        Image {
            id: painting
            anchors.fill: parent
            source: Theme.wallpaperPath.length > 0
                    ? "file://" + Theme.wallpaperPath.split("/").map(encodeURIComponent).join("/") : ""
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(root.width, root.height)
            asynchronous: true
            opacity: root.painted ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 220 } }
        }
        // Clic extérieur = fermeture, dès l'appui (pas au relâcher) :
        // l'ancien maintien pour regarder la peinture (peek) effaçait
        // l'encre pendant que la fenêtre plein écran gardait l'input,
        // d'où un CC invisible qui bloquait tout puis réapparaissait.
        MouseArea {
            anchors.fill: parent
            onPressed: root.quit()
        }

        Item {
            anchors.fill: parent

            // ---------- うすずみ : le voile, juste assez dense, sous l'encre seule ----------
            Rectangle {
                id: wash
                readonly property real feather: 220
                readonly property bool openLeft: root.side === "left" || root.side === "full"
                readonly property bool openRight: root.side === "right" || root.side === "full"
                x: openLeft ? 0 : Math.max(0, root.colX - feather)
                width: (openRight ? root.width : Math.min(root.width, root.colX + root.colW + feather)) - x
                height: root.height
                property real density: root.washAlpha   // suit l'image en douceur
                Behavior on density { NumberAnimation { duration: 220 } }
                readonly property color full: Theme.a(Theme.bgSolid, wash.density)
                readonly property color none: Theme.a(Theme.bgSolid, 0)
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: wash.openLeft ? wash.full : wash.none }
                    GradientStop {
                        position: wash.openLeft ? 0.001 : Math.max(0, Math.min(0.49, (root.colX - wash.x) / wash.width))
                        color: wash.full
                    }
                    GradientStop {
                        position: wash.openRight ? 0.999
                                  : Math.max(0.5, Math.min(1, (root.colX + root.colW - wash.x) / wash.width))
                        color: wash.full
                    }
                    GradientStop { position: 1; color: wash.openRight ? wash.full : wash.none }
                }
            }

            // ---------- l'inscription ----------
            Item {
                id: column
                x: root.colX
                // Sous la barre de navigation horizontale fixe (en haut,
                // centrée, même place sur toutes les pages).
                y: root.margin + 52
                width: root.colW
                height: root.height - root.margin - (root.margin + 52)

                MouseArea { anchors.fill: parent }   // un clic dans le texte ne ferme pas

                ColumnLayout {
                        anchors.fill: parent
                        spacing: 14

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 16

                            ColumnLayout {
                                visible: !root.compactHead   // atelier et page widget : hauteur utile
                                spacing: 0
                                Text {
                                    text: Qt.formatDateTime(root.clock, "hh:mm")
                                    color: Theme.ink
                                    font.family: Theme.serif
                                    font.weight: Font.Light
                                    font.pixelSize: Math.round(Math.max(72, Math.min(112, root.inkColW * 0.12)))
                                }
                                Text {
                                    text: root.dateText
                                    color: Theme.inkDim
                                    font.family: Theme.serif
                                    font.pixelSize: 15
                                }
                            }
                            Item { Layout.fillWidth: true }
                            WeatherWidget {
                                instanceId: "cc-header"   // sans identifiant : aucun abonnement
                                variant: "compact"
                                Layout.alignment: Qt.AlignTop
                                Layout.preferredWidth: 172
                                Layout.preferredHeight: 54
                            }
                            IconButton {
                                Layout.alignment: Qt.AlignTop
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                glyph: "✕"
                                fontSize: 14
                                glyphColor: Theme.ink
                                onClicked: root.quit()
                            }
                        }

                        DayStroke {
                            visible: !root.compactHead
                            Layout.fillWidth: true
                            progress: (root.clock.getHours() * 60 + root.clock.getMinutes()) / 1440
                            ink: Theme.ink
                            accent: Theme.accent
                        }

                        Flow {
                            visible: !root.compactHead || !root.serverOk
                            Layout.fillWidth: true
                            spacing: 14
                            Text {
                                text: root.greeting + Lang.t("。", ".")
                                color: Theme.ink
                                font.family: Theme.serif
                                font.pixelSize: 20
                            }
                            Text {
                                text: root.mood.text
                                color: root.mood.color
                                font.family: Theme.serif
                                font.pixelSize: 20
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.go("sys")
                                }
                            }
                        }
                        Text {
                            visible: text.length > 0
                            text: !root.serverOk ? "journalctl --user -u sasquatch-cc"
                                  : root.page !== "tools" ? root.shotStatus : ""
                            color: root.serverOk ? Theme.inkDim : Theme.hot
                            font.pixelSize: 12
                        }

                        Fude {
                            id: fude
                            z: 10
                            Layout.fillWidth: true
                            commands: root.commands
                            onRun: function (id) { root.run(id); }
                        }

                        Loader {
                            id: pageLoader
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 0
                            sourceComponent: root.widgetId !== "" ? widgetPage
                                             : root.page === "home" ? homePage
                                             : root.page === "widgets" ? studioPage
                                             : root.page === "tools" ? toolsPage
                                             : sysPage
                            property bool ready: false
                            Component.onCompleted: ready = true
                            onSourceComponentChanged: if (ready) pageIn.restart()
                        }
                        NumberAnimation {
                            id: pageIn
                            target: pageLoader
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: 160
                            easing.type: Easing.OutCubic
                        }
                    }

                }
            }

            // Navigation des quatre espaces : horizontale, en haut,
            // centrée sur l'écran — position stable quelle que soit la
            // page ou le côté choisi par la composition yohaku.
            InkNav {
                id: inkNav
                anchors.top: parent.top
                anchors.topMargin: root.margin - 14
                anchors.horizontalCenter: parent.horizontalCenter
                items: root.spaces
                current: root.page
                online: root.serverOk
                onPicked: function (id) { root.go(id); }
            }
        }
    }

    Component {
        id: widgetPage
        WidgetPage {
            widgetId: root.widgetId
            onBack: root.widgetId = ""
            onSwitchTo: function (id) { root.widgetId = id }
        }
    }
    Component {
        id: homePage
        HomePage {
            onOpenStudio: root.go("widgets")
            onOpenWidget: function (id) { root.openWidget(id) }
        }
    }

    Component {
        id: studioPage
        StudioPage {}
    }

    Component {
        id: sysPage
        SystemPage {
            stats: root.stats
        }
    }

    Component {
        id: toolsPage
        ToolsPage {
            shotStatus: root.shotStatus
            onScreenshotRequested: function(mode) { root.takeScreenshot(mode); }
            onHidePanel: { root.suppressQuit = true; root.visible = false; }
            onShowPanel: { root.suppressQuit = false; root.visible = true; }
        }
    }
}
