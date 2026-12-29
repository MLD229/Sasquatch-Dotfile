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

    function optionLabel(key) {
        var t = { mode: Lang.t("かたち", "Forme"),
                  showSeconds: Lang.t("びょう（おおきい かたち）", "Secondes (grand format)"),
                  hour24: Lang.t("じかんの かぞえかた", "Format des heures") };
        return t[key] || key;
    }
    function optionChoices(key, spec) {
        if (spec.type === "bool") {
            if (key === "hour24")
                return [{ value: true, label: "24" }, { value: false, label: "12" }];
            return [{ value: true, label: Lang.t("だす", "Oui") }, { value: false, label: Lang.t("かくす", "Non") }];
        }
        var names = { digital: Lang.t("でじたる", "Chiffres"), analog: Lang.t("はり", "Aiguilles"),
                      kana: Lang.t("かな", "Kana") };
        return (spec.values || []).map(function (v) { return { value: v, label: names[v] || v }; });
    }

    // Horloge : le tic d'une seconde d'Env existe déjà, aucun Timer ajouté.
    readonly property var details: {
        var d = Env.now;
        var day = Math.round((Date.UTC(d.getFullYear(), d.getMonth(), d.getDate())
                              - Date.UTC(d.getFullYear(), 0, 1)) / 86400000) + 1;
        var t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
        t.setUTCDate(t.getUTCDate() + 4 - (t.getUTCDay() || 7));         // semaine ISO
        var week = Math.ceil(((t - Date.UTC(t.getUTCFullYear(), 0, 1)) / 86400000 + 1) / 7);
        var left = 1440 - d.getHours() * 60 - d.getMinutes();
        var off = -d.getTimezoneOffset() / 60;
        var h = Math.floor(left / 60), m = left % 60;
        return [Lang.t("ことし " + day + "にちめ", day + "e jour de l’année"),
                Lang.t(week + "しゅうめ", "semaine " + week),
                Lang.t("きょうは あと " + h + "じかん " + m + "ふん", "encore " + h + " h " + m + " min"),
                "UTC" + (off >= 0 ? "+" : "") + off].join("   ·   ");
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
                text: Lang.t("とけい", "Horloge")
                color: Theme.ink
                font.family: Theme.serif
                font.pixelSize: 24
            }
            Repeater {
                model: page.peers.length > 1 ? page.peers : []
                delegate: Text {
                    id: peer
                    required property var modelData
                    text: peer.modelData.host === "background" ? Lang.t("かべがみ", "Fond d’écran")
                                                                : Lang.t("ほーむ", "Accueil")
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
            Layout.preferredWidth: Math.min(560, body.width)
            Layout.preferredHeight: 190
            source: page.inst ? WidgetRegistry.component(page.inst.type) : ""
            onLoaded: {
                item.instanceId = Qt.binding(function () { return "page:" + page.widgetId; });
                item.widgetType = page.inst.type;
                item.host = "cc";
                item.variant = "hero";
                item.style = Qt.binding(function () { return page.inst ? page.inst.style : ({}); });
                item.options = Qt.binding(function () { return page.inst ? page.inst.options : ({}); });
            }
        }
        Text {
            text: Qt.formatDateTime(Env.now, page.inst && page.inst.options && page.inst.options.hour24 === false
                                             ? "h:mm:ss AP" : "HH:mm:ss")
            color: Theme.ink
            font.family: Theme.serif
            font.weight: Font.Light
            font.pixelSize: 54
        }
        Text {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: page.details
            color: Theme.textDim
            font.pixelSize: 12
        }

        // ── réglages du TYPE, générés depuis le registre ──
        Text {
            Layout.topMargin: 10
            text: Lang.t("とけいの せってい — ぜんぶの とけいで おなじ",
                         "Réglages de l’horloge — pareils sur toutes")
            color: Theme.ink
            font.family: Theme.serif
            font.pixelSize: 17
        }
        Text {
            visible: page.diverges
            text: Lang.t("ほかの とけいと ちがうよ — そろえる", "Diffère d’une autre horloge — aligner")
            color: Theme.warn
            font.pixelSize: 13
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: page.align() }
        }
        Repeater {
            model: page.inst ? Object.keys(page.specs) : []
            delegate: InkChoice {
                id: opt
                required property string modelData
                Layout.fillWidth: true
                label: page.optionLabel(opt.modelData)
                choices: page.optionChoices(opt.modelData, page.specs[opt.modelData])
                value: page.inst ? page.eff(page.inst, opt.modelData) : undefined
                onPicked: function (v) { WidgetStore.setOption(page.widgetId, opt.modelData, v); }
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
            text: Lang.t("この とけいだけの せってい あり — みんなと おなじに もどす",
                         "Cette horloge a des exceptions — revenir au commun")
            color: Theme.accent
            font.pixelSize: 13
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: WidgetStore.inherit(page.widgetId) }
        }
    }
}
