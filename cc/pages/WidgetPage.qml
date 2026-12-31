// Page d'un widget — il se déroule dans le blanc : l'aperçu vivant, ses
// détails, ses réglages (du type), puis le socle commun. Tout est lu dans
// WidgetStore ; rien n'est gardé ici.
import QtQuick
import QtQuick.Layouts
import Sasquatch.Widgets 1.0
import "../qml"

Flickable {
    id: page

    property string widgetId: ""
    signal back()
    signal switchTo(string id)

    readonly property var inst: WidgetStore.byId(page.widgetId)
    readonly property var entry: page.inst ? WidgetRegistry.entry(page.inst.type) : null
    readonly property var specs: page.entry && page.entry.options ? page.entry.options : ({})
    readonly property var peers: page.inst ? WidgetStore.ofType(page.inst.type) : []
    readonly property var common: WidgetStore.doc.common || ({})
    property bool hereOnly: false
    readonly property bool hasOwn: !!(page.inst && page.inst.own && page.inst.own.length > 0)

    // valeur effective : celle de l'exemplaire, sinon le défaut du registre
    function eff(i, key) {
        var o = i && i.options ? i.options : ({});
        return o[key] !== undefined ? o[key] : page.specs[key]["default"];
    }

    // Des exemplaires d'avant le partage peuvent encore différer : on le dit.
    readonly property bool diverges: {
        var list = page.peers;
        for (var k in page.specs) {
            if (page.specs[k].scope === "instance") continue;
            for (var i = 0; i < list.length; ++i)
                if (page.eff(list[i], k) !== page.eff(page.inst, k))
                    return true;
        }
        return false;
    }
    function align() {
        for (var k in page.specs)
            if (page.specs[k].scope !== "instance") {
                WidgetStore.setOption(page.widgetId, k, page.eff(page.inst, k));
                return;
            }
    }

    // socle : valeur montrée et écriture selon la portée choisie
    function styleValue(key, fallback) {
        var s = page.inst && page.inst.style ? page.inst.style : ({});
        var v = page.hereOnly ? s[key] : (page.common[key] !== undefined ? page.common[key] : s[key]);
        return v !== undefined ? v : fallback;
    }
    function setStyle(key, value) {
        if (page.hereOnly) WidgetStore.setLocal(page.widgetId, key, value);
        else WidgetStore.setCommon(key, value);
    }

    // L'aperçu et la page forment une surface : les abonnements (son, stats…)
    // suivent leur visibilité.
    readonly property string surfaceKey: "widget-page"
    Component.onCompleted: Surface.set(page.surfaceKey, page.visible)
    onVisibleChanged: Surface.set(page.surfaceKey, page.visible)
    Component.onDestruction: Surface.drop(page.surfaceKey)

    contentHeight: body.implicitHeight + 24
    clip: true

    readonly property string type: page.inst ? page.inst.type : ""
    readonly property var typeKeys: Object.keys(page.specs).filter(function (k) { return page.specs[k].scope !== "instance"
               && (k !== "peaks" || ["bars", "mirror"].indexOf(page.eff(page.inst, "shape")) >= 0); })
    readonly property var placeKeys: Object.keys(page.specs).filter(function (k) { return page.specs[k].scope === "instance"; })

    function optionLabel(key) {
        var t = { mode: Lang.t("かたち", "Forme"),
                  showSeconds: Lang.t("びょう（おおきい かたち）", "Secondes (grand format)"),
                  hour24: Lang.t("じかんの かぞえかた", "Format des heures"),
                  showWatts: Lang.t("でんりょく", "Puissance (watts)"),
                  showLabel: Lang.t("なまえ", "Libellé"),
                  showSource: Lang.t("おとの もと", "Source"),
                  bars: Lang.t("ぼうの かず", "Nombre de barres"),
                  showBrightness: Lang.t("あかるさ", "Luminosité"),
                  maxTracks: Lang.t("きょくの かず", "Morceaux affichés"),
                  showArtist: Lang.t("うたう ひと", "Artiste"),
                  metric: Lang.t("はかる もの", "Mesure"),
                  stroke: Lang.t("ふでの ふとさ", "Trait"),
                  shape: Lang.t("かたち", "Forme"),
                  tint: Lang.t("すみの いろ", "Teinte"),
                  smoothing: Lang.t("なめらかさ", "Lissage"),
                  gain: Lang.t("おおきさ（％）", "Amplitude (%)"),
                  weight: Lang.t("ふでの ふとさ", "Épaisseur"),
                  maxItems: Lang.t("ならぶ かず", "Éléments affichés"),
                  maxNotes: Lang.t("めもの かず", "Notes affichées"),
                  showNames: Lang.t("なまえ", "Noms"),
                  showList: Lang.t("いちらん", "Liste"),
                  showBadge: Lang.t("かずの しるし", "Pastille de compte"),
                  showAdd: Lang.t("ついかの らん", "Champ d’ajout"),
                  showSparkline: Lang.t("うごきの せん", "Courbe d’historique"),
                  showTemp: Lang.t("おんど", "Températures"),
                  valueMode: Lang.t("すうちの だしかた", "Valeurs affichées"),
                  showDay: Lang.t("いちにちの せん", "Trait du jour"),
                  peaks: Lang.t("やまの しるし", "Repères de crête"),
                  count: Lang.t("ばしょの かず", "Nombre d’espaces"),
                  showCount: Lang.t("まどの かず", "Nombre de fenêtres") };
        return t[key] || key;
    }
    function optionChoices(key, spec) {
        if (!spec) return [];
        if (spec.type === "bool") {
            if (key === "hour24")
                return [{ value: true, label: "24" }, { value: false, label: "12" }];
            return [{ value: true, label: Lang.t("だす", "Oui") }, { value: false, label: Lang.t("かくす", "Non") }];
        }
        var names = { digital: Lang.t("でじたる", "Chiffres"), analog: Lang.t("はり", "Aiguilles"),
                      kana: Lang.t("かな", "Kana"), cpu: Lang.t("しーぴーゆー", "CPU"),
                      gpu: Lang.t("じーぴーゆー", "GPU"), ram: Lang.t("めもり", "RAM"),
                      fin: Lang.t("ほそい", "Fin"), normal: Lang.t("ふつう", "Normal"),
                      epais: Lang.t("ふとい", "Épais"),
                      stroke: Lang.t("ふで", "Trait"), bars: Lang.t("ぼう", "Barres"),
                      mirror: Lang.t("かがみ", "Miroir"), circle: Lang.t("わ", "Cercle"),
                      ink: Lang.t("すみ", "Encre"), accent: Lang.t("あくせんと", "Accent"),
                      duo: Lang.t("ふたいろ", "Deux teintes"), values: Lang.t("すうち", "Valeurs (Go)"),
                      percent: Lang.t("ぱーせんと", "Pourcentage") };
        return (spec.values || []).map(function (v) { return { value: v, label: names[v] || v }; });
    }

    // ── détails : lus dans les singletons que l'aperçu tient déjà abonnés ──
    readonly property var stats: (Env.stats && typeof Env.stats === "object") ? Env.stats : ({})
    function pct(v) { return typeof v === "number" ? Math.round(v) + "%" : "—"; }
    function gib(mib) { return (mib / 1024).toFixed(1); }
    function hm(min) {
        var h = Math.floor(min / 60), m = min % 60;
        return Lang.t(h + "じかん " + m + "ふん", h + " h " + m + " min");
    }
    function metric() { return page.inst && page.inst.options ? (page.inst.options.metric || "cpu") : "cpu"; }

    readonly property string headline: {
        var t = page.type;
        if (t === "clock")
            return Qt.formatDateTime(Env.now, page.inst.options && page.inst.options.hour24 === false
                                              ? "h:mm:ss AP" : "HH:mm:ss");
        if (t === "battery") return Env.batteryKnown ? Env.batteryPct + "%" : "—";
        if (t === "weather") return Env.weather && Env.weather.ok ? Math.round(Env.weather.temp) + "°" : "—";
        if (t === "media") return Music.hasTrack ? Music.title : Lang.t("しずか", "Aucun morceau");
        if (t === "volume") return Env.volume >= 0 ? Env.volume + "%" : "—";
        if (t === "playlist")
            return Playlist.playing ? Lang.t("さいせいちゅう", "En lecture") : Lang.t("とまっています", "À l’arrêt");
        if (t === "ring") {
            var m = page.metric(), s = page.stats;
            return page.pct(m === "gpu" ? (s.gpu ? s.gpu.util : undefined)
                            : m === "ram" ? (s.ram ? s.ram.pct : undefined) : s.cpu);
        }
        if (t === "tasks" || t === "calendar") {
            var left = Math.max(0, (Env.tasks.total || 0) - (Env.tasks.done || 0));
            return Env.tasksOk ? Lang.t("のこり " + left + "こ", left + " à faire") : "";
        }
        if (t === "notes") return Notes.ok ? Lang.t(Notes.count + "まい", Notes.count + " note(s)") : "";
        if (t === "notifications") return Notifs.ok ? Lang.t(Notifs.count + "けん", Notifs.count + " avis") : "";
        return "";
    }

    readonly property string details: {
        var t = page.type, out = [];
        if (t === "clock") {
            var d = Env.now;
            var day = Math.round((Date.UTC(d.getFullYear(), d.getMonth(), d.getDate())
                                  - Date.UTC(d.getFullYear(), 0, 1)) / 86400000) + 1;
            var th = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
            th.setUTCDate(th.getUTCDate() + 4 - (th.getUTCDay() || 7));      // semaine ISO
            var week = Math.ceil(((th - Date.UTC(th.getUTCFullYear(), 0, 1)) / 86400000 + 1) / 7);
            var off = -d.getTimezoneOffset() / 60;
            out = [Lang.t("ことし " + day + "にちめ", day + "e jour de l’année"),
                   Lang.t(week + "しゅうめ", "semaine " + week),
                   Lang.t("きょうは あと ", "encore ") + page.hm(1440 - d.getHours() * 60 - d.getMinutes()),
                   "UTC" + (off >= 0 ? "+" : "") + off];
        } else if (t === "battery") {
            var st = Env.batteryState;
            if (st === "Charging") out.push(Lang.t("じゅうでんちゅう", "En charge"));
            else if (st === "Full") out.push(Lang.t("まんたん", "Pleine"));
            else if (st === "Discharging") out.push(Lang.t("でんちで うごいています", "Sur batterie"));
            if (Env.batteryWatts > 0) out.push(Env.batteryWatts.toFixed(1) + " W");
            if (st === "Discharging" && Env.batteryMinutes >= 0)
                out.push(Lang.t("のこり ", "reste ") + page.hm(Env.batteryMinutes));
            if (!Env.batteryKnown) out.push(Lang.t("でんちが みえない", "Aucune batterie détectée"));
        } else if (t === "weather") {
            var w = Env.weather || ({});
            if (w.city) out.push(w.city);
            if (w.label) out.push(w.label);
            if (typeof w.age_s === "number")
                out.push(Lang.t(Math.round(w.age_s / 60) + "ふんまえ", "il y a " + Math.round(w.age_s / 60) + " min"));
        } else if (t === "media") {
            if (Music.artist) out.push(Music.artist);
            if (Music.player) out.push(Music.player);
            if (Music.paused) out.push(Lang.t("いちじ ていし", "en pause"));
        } else if (t === "volume") {
            if (Env.muted) out.push(Lang.t("おとを けしています", "Son coupé"));
            if (Env.brightness >= 0) out.push(Lang.t("あかるさ ", "Luminosité ") + Env.brightness + "%");
        } else if (t === "playlist") {
            out.push(Playlist.mpdOk ? Lang.t(Playlist.declaredCount + "きょく", Playlist.declaredCount + " morceaux")
                                    : Lang.t("MPD に つながらない", "MPD injoignable"));
        } else if (t === "ring") {
            var m = page.metric(), s = page.stats;
            if (m === "cpu" && typeof s.cpu_temp === "number") out.push(Math.round(s.cpu_temp) + "°");
            if (m === "gpu" && s.gpu) out.push(Math.round(s.gpu.temp) + "°", "VRAM " + page.gib(s.gpu.vram_used) + " / " + page.gib(s.gpu.vram_total) + " Go");
            if (m === "gpu" && !s.gpu) out.push(Lang.t("じーぴーゆーが みえない", "Carte graphique non mesurée"));
            if (m === "ram" && s.ram) out.push(page.gib(s.ram.used) + " / " + page.gib(s.ram.total) + " Go");
        } else if (t === "resources") {
            var r = page.stats;
            out.push("CPU " + page.pct(r.cpu), "RAM " + page.pct(r.ram ? r.ram.pct : undefined),
                     "GPU " + page.pct(r.gpu ? r.gpu.util : undefined));
        } else if (t === "wave") {
            out.push(Lang.t("20の おと。それより おおい ぼうは あいだを うめる",
                            "20 bandes de cava ; au-delà, les barres sont interpolées"));
        } else if (t === "connectivity" && Connectivity.sinkName) {
            out.push(Connectivity.sinkName);
        }
        return out.join("   ·   ");
    }

    // réglage écrit en mots (choix) ou tiré (nombre), selon le registre
    component Setting: Loader {
        id: setting
        property string key: ""
        readonly property var spec: page.specs[setting.key]
        sourceComponent: setting.spec && setting.spec.type === "int" ? stroke : choice
        Component {
            id: choice
            InkChoice {
                label: page.optionLabel(setting.key)
                choices: page.optionChoices(setting.key, setting.spec)
                value: page.inst ? page.eff(page.inst, setting.key) : undefined
                onPicked: function (v) { WidgetStore.setOption(page.widgetId, setting.key, v); }
            }
        }
        Component {
            id: stroke
            InkStroke {
                label: page.optionLabel(setting.key)
                from: setting.spec ? setting.spec.min : 0
                to: setting.spec ? setting.spec.max : 1
                value: page.inst ? page.eff(page.inst, setting.key) : from
                onCommitted: function (v) { WidgetStore.setOption(page.widgetId, setting.key, Math.round(v)); }
            }
        }
    }

    ColumnLayout {
        id: body
        width: page.width
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            spacing: 18
            Text {
                text: Lang.t("← もどる", "← Retour")
                color: Theme.textDim
                font.family: Theme.serif
                font.pixelSize: 15
                activeFocusOnTab: true
                Keys.onReturnPressed: page.back()
                MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: page.back() }
            }
            Text {
                Layout.fillWidth: true
                text: WidgetStore.title(page.type)
                color: Theme.ink
                font.family: Theme.serif
                font.pixelSize: 24
            }
            Repeater {
                model: page.peers.length > 1 ? page.peers : []
                delegate: Text {
                    id: peer
                    required property var modelData
                    text: (peer.modelData.host === "background" ? Lang.t("かべがみ", "Fond d’écran")
                                                                 : Lang.t("ほーむ", "Accueil"))
                          + (peer.modelData.options && peer.modelData.options.metric
                             ? " " + peer.modelData.options.metric.toUpperCase() : "")
                    color: peer.modelData.id === page.widgetId ? Theme.ink : Theme.textDim
                    font.underline: peer.modelData.id === page.widgetId
                    font.pixelSize: 13
                    MouseArea { anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor; onClicked: page.switchTo(peer.modelData.id) }
                }
            }
        }

        Text {
            visible: !page.inst
            text: Lang.t("この うぃじぇっとは もう ないよ", "Ce widget n’existe plus.")
            color: Theme.textDim
        }
        Text {
            visible: WidgetStore.writeError !== ""
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: WidgetStore.writeError
            color: Theme.hot
            font.pixelSize: 12
        }

        // aperçu : le VRAI composant, avec sa propre identité d'abonnement
        Loader {
            id: preview
            active: !!page.inst
            readonly property string variant: page.entry && page.entry.variants && page.entry.variants.hero ? "hero" : "normal"
            readonly property var natural: page.inst ? WidgetRegistry.variantSize(page.type, preview.variant) : ({ w: 560, h: 190 })
            Layout.preferredHeight: page.type === "ring" ? 220 : page.type === "toggles" ? 320
                                    : Math.min(240, Math.max(150, natural.h))
            Layout.preferredWidth: page.type === "ring" ? 220 : Math.min(560, body.width)
            source: page.inst ? WidgetRegistry.component(page.inst.type) : ""
            onLoaded: {
                item.instanceId = Qt.binding(function () { return "page:" + page.widgetId; });
                item.widgetType = page.inst.type;
                item.host = "cc";
                item.variant = preview.variant;
                item.style = Qt.binding(function () { return page.inst ? page.inst.style : ({}); });
                item.options = Qt.binding(function () { return page.inst ? page.inst.options : ({}); });
            }
        }
        Text {
            Layout.fillWidth: true
            visible: text.length > 0 && page.type !== "ring"   // l'anneau porte déjà le chiffre
            elide: Text.ElideRight
            text: page.inst ? page.headline : ""
            color: Theme.ink
            font.family: Theme.serif
            font.weight: Font.Light
            font.pixelSize: page.type === "media" || page.type === "playlist" ? 30 : 54
        }
        Text {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: page.details
            color: Theme.textDim
            font.pixelSize: 12
        }
        Sparkline {
            // historique déjà servi par /api/stats : aucune requête de plus
            visible: page.type === "ring"
            Layout.preferredWidth: Math.min(360, body.width)
            Layout.preferredHeight: 36
            lineColor: Theme.ink
            hist: page.type === "ring" && page.stats.history ? (page.stats.history[page.metric()] || []) : []
        }

        // ── réglages du TYPE, puis de CETTE place, générés depuis le registre ──
        Text {
            visible: page.typeKeys.length > 0
            Layout.topMargin: 10
            text: Lang.t(WidgetStore.title(page.type) + "の せってい — ぜんぶ おなじ",
                         "Réglages : " + WidgetStore.title(page.type) + " — pareils partout")
            color: Theme.ink
            font.family: Theme.serif
            font.pixelSize: 17
        }
        Text {
            visible: page.diverges
            text: Lang.t("ほかと ちがうよ — そろえる", "Diffère d’un autre exemplaire — aligner")
            color: Theme.warn
            font.pixelSize: 13
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: page.align() }
        }
        Repeater {
            model: page.typeKeys
            delegate: Setting {
                required property string modelData
                key: modelData
                Layout.fillWidth: true
            }
        }
        Text {
            visible: page.placeKeys.length > 0
            Layout.topMargin: 10
            text: Lang.t("この ばしょ だけ", "Cet exemplaire seulement")
            color: Theme.ink
            font.family: Theme.serif
            font.pixelSize: 17
        }
        Repeater {
            model: page.placeKeys
            delegate: Setting {
                required property string modelData
                key: modelData
                Layout.fillWidth: true
            }
        }

        // ── socle commun ──
        Text {
            Layout.topMargin: 10
            text: Lang.t("みんなの せってい", "Réglages communs")
            color: Theme.ink
            font.family: Theme.serif
            font.pixelSize: 17
        }
        InkChoice {
            Layout.fillWidth: true
            label: Lang.t("どこに", "Appliquer à")
            choices: [{ value: false, label: Lang.t("みんな", "Tous les widgets") },
                      { value: true, label: Lang.t("ここだけ", "Celui-ci seul") }]
            value: page.hereOnly
            onPicked: function (v) { page.hereOnly = v; }
        }
        InkStroke {
            Layout.fillWidth: true
            label: Lang.t("かどの まるみ", "Arrondi")
            from: 0; to: 24; step: 1
            value: page.styleValue("radius", 16)
            onCommitted: function (v) { page.setStyle("radius", Math.round(v)); }
        }
        InkStroke {
            Layout.fillWidth: true
            label: Lang.t("かみの こさ", "Voile de la carte")
            from: 0.03; to: 0.35; step: 0.01; scaleShown: 100; unit: " %"
            value: page.styleValue("alpha", 0.08)
            onCommitted: function (v) { page.setStyle("alpha", v); }
        }
        InkChoice {
            Layout.fillWidth: true
            label: Lang.t("ゆとり", "Densité")
            choices: [{ value: "aere", label: Lang.t("ひろい", "Aérée") },
                      { value: "normal", label: Lang.t("ふつう", "Normale") },
                      { value: "serre", label: Lang.t("せまい", "Serrée") }]
            value: page.styleValue("density", "normal")
            onPicked: function (v) { page.setStyle("density", v); }
        }
        InkChoice {
            Layout.fillWidth: true
            label: Lang.t("もじの いろ", "Encre du texte")
            choices: [{ value: "auto", label: Lang.t("じどう", "Auto") },
                      { value: "accent", label: Lang.t("あくせんと", "Accent") }]
            value: page.styleValue("ink", "auto")
            onPicked: function (v) { page.setStyle("ink", v); }
        }
        Text {
            visible: page.hasOwn
            text: Lang.t("ここだけの せってい あり — みんなと おなじに もどす",
                         "Ce widget a des exceptions — revenir au commun")
            color: Theme.accent
            font.pixelSize: 13
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: WidgetStore.inherit(page.widgetId) }
        }
    }
}
