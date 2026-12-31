// WeatherWidget.qml — widget `weather` (catalogue §6 / tranche v1d).
//
// Variantes :
//   compact  220x64   température + icône (glyphe météo)
//   normal   360x180  + ville + libellé
//   hero     560x260  + courbe horaire 3 jours (rendu carte nuit de Moha,
//                     31/12 : lune, condition kana, ligne fine, repères jours)
//
// Règle tenue : aucun widget ne sonde. Tout vient de Env.weather (poll 10 min
// dans Env), qui reflète /api/weather {ok, city, temp, code, label, age_s}.
// Le serveur NE fournit PAS de prévision quotidienne : la ligne 3 jours ne
// s'affiche donc que si un jour `daily` (ou `forecast`) apparaît un jour dans
// le payload. Rien n'est inventé, rien n'est simulé.
import QtQuick
import Sasquatch.Widgets 1.0

WidgetBase {
    id: root

    // Refcount Env : ne poller que si ce widget est affiché (voir Env.want).
    readonly property var envTopics: ["weather"]
    readonly property string envKey: root.instanceId + ":env"
    // Clé effectivement enregistrée : instanceId est posé par le Binding du
    // canvas APRÈS onCompleted, donc sans re-sync la clé ":env" (instance
    // vide) restait enregistrée pour toujours et le poll ne s'arrêtait plus.
    property string _envRegKey: ""
    function envSync(on) {
        var want = !!on && root.instanceId.length > 0;
        if (root._envRegKey.length > 0 && root._envRegKey !== root.envKey)
            for (var i = 0; i < root.envTopics.length; ++i)
                Env.want(root._envRegKey, root.envTopics[i], false);
        root._envRegKey = want ? root.envKey : "";
        if (root.instanceId.length > 0)
            for (var j = 0; j < root.envTopics.length; ++j)
                Env.want(root.envKey, root.envTopics[j], want);
    }
    Component.onCompleted: root.envSync(root.visible)
    onVisibleChanged: root.envSync(root.visible)
    onEnvKeyChanged: root.envSync(root.visible)    // après recalcul de la clé
    Component.onDestruction: root.envSync(false)
    widgetType: "weather"

    readonly property var w: (Env.weather && typeof Env.weather === "object") ? Env.weather : ({})
    readonly property bool ok: root.w.ok === true
    readonly property bool hasTemp: (typeof root.w.temp === "number")
    readonly property int code: (typeof root.w.code === "number") ? root.w.code : -1
    readonly property string city: (typeof root.w.city === "string" && root.w.city.length > 0)
                                   ? root.w.city : "—"
    readonly property bool showLabel: !(root.options && root.options.showLabel === false)
    readonly property string label: (root.showLabel && typeof root.w.label === "string") ? root.w.label : ""
    readonly property string tempText: root.hasTemp ? (Math.round(root.w.temp) + "°") : "—"

    // Trois états distincts (spec copy) : chargement / valeur / indisponible.
    readonly property bool loading: Env.weatherPolls === 0
    readonly property bool unavailable: !root.loading && (!root.ok || !root.hasTemp)
    // Sous-titre : « Lyon · plutôt dégagé » (une seule ligne, jamais vide).
    readonly property string subtitle: {
        var parts = [];
        if (root.ok && root.city !== "—")
            parts.push(root.city);
        if (root.ok && root.label.length > 0)
            parts.push(root.label);
        return parts.join(" · ");
    }
    // Fraîcheur en français : « actualisé il y a 5 min », jamais « open-meteo ».
    readonly property string ageText: {
        if (typeof root.w.age_s !== "number")
            return "";
        var s = Math.max(0, Math.round(root.w.age_s));
        if (s < 60)
            return Lang.t("いま こうしんした", "actualisé à l'instant");
        var m = Math.round(s / 60);
        if (m < 60)
            return Lang.t(m + "ふんまえ", "actualisé il y a " + m + " min");
        return Lang.t(Math.round(m / 60) + "じかんまえ", "actualisé il y a " + Math.round(m / 60) + " h");
    }

    // Icône dessinée au Canvas (aucune dépendance, aucune couleur en dur,
    // jamais d'émoji couleur : la police du rice substituait les émojis et
    // cassait la teinte). `kind` : 0 inconnu, 1 soleil, 2 éclaircies,
    // 3 couvert, 4 brouillard, 5 pluie, 6 neige, 7 averses, 8 orage.
    component WxIcon: Canvas {
        id: wx

        property int kind: 0
        property bool night: false
        property color tint: root.tone(Theme.vizA)

        onKindChanged: requestPaint()
        onNightChanged: requestPaint()
        onTintChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            var ctx = getContext("2d");
            ctx.reset();
            var w = width;
            var h = height;
            var S = Math.min(w, h);
            if (S < 6)
                return;
            ctx.strokeStyle = wx.tint;
            ctx.fillStyle = wx.tint;
            ctx.lineWidth = Math.max(1.2, S * 0.065);
            ctx.lineCap = "round";
            ctx.lineJoin = "round";
            var cx = w / 2;
            var cy = h / 2;

            function sun(x, y, r) {
                ctx.beginPath();
                ctx.arc(x, y, r, 0, Math.PI * 2);
                ctx.stroke();
                for (var i = 0; i < 8; ++i) {
                    var a = i * Math.PI / 4;
                    ctx.beginPath();
                    ctx.moveTo(x + Math.cos(a) * r * 1.42, y + Math.sin(a) * r * 1.42);
                    ctx.lineTo(x + Math.cos(a) * r * 1.9, y + Math.sin(a) * r * 1.9);
                    ctx.stroke();
                }
            }

            function moon(x, y, r) {
                // Croissant : arc extérieur puis arc intérieur en retour.
                ctx.beginPath();
                ctx.arc(x, y, r, Math.PI * 0.35, Math.PI * 1.65);
                ctx.arc(x + r * 0.55, y - r * 0.12, r * 0.82,
                        Math.PI * 1.55, Math.PI * 0.45, true);
                ctx.closePath();
                ctx.fill();
            }

            function flake(x, y, r) {
                for (var i = 0; i < 3; ++i) {
                    var a = i * Math.PI / 3;
                    ctx.beginPath();
                    ctx.moveTo(x - Math.cos(a) * r, y - Math.sin(a) * r);
                    ctx.lineTo(x + Math.cos(a) * r, y + Math.sin(a) * r);
                    ctx.stroke();
                }
            }

            function cloud(x, y, r) {
                ctx.beginPath();
                ctx.arc(x - r * 0.9, y, r * 0.62, Math.PI * 0.5, Math.PI * 1.5);
                ctx.arc(x - r * 0.2, y - r * 0.45, r * 0.72, Math.PI * 1.05, Math.PI * 1.85);
                ctx.arc(x + r * 0.75, y - r * 0.15, r * 0.6, Math.PI * 1.4, Math.PI * 2.05);
                ctx.closePath();
                ctx.stroke();
            }

            switch (wx.kind) {
            case 1:
                if (wx.night)
                    moon(cx, cy, S * 0.30);
                else
                    sun(cx, cy, S * 0.20);
                break;
            case 2:
                if (wx.night)
                    moon(cx + S * 0.20, cy - S * 0.18, S * 0.17);
                else
                    sun(cx + S * 0.17, cy - S * 0.17, S * 0.12);
                cloud(cx - S * 0.06, cy + S * 0.12, S * 0.28);
                break;
            case 3:
                cloud(cx, cy, S * 0.34);
                break;
            case 4:
                for (var f = 0; f < 3; ++f) {
                    ctx.beginPath();
                    ctx.moveTo(S * 0.16, cy - S * 0.14 + f * S * 0.14);
                    ctx.lineTo(S * 0.84 - (f === 1 ? S * 0.12 : 0), cy - S * 0.14 + f * S * 0.14);
                    ctx.stroke();
                }
                break;
            case 5:
                cloud(cx, cy - S * 0.12, S * 0.28);
                for (var r5 = 0; r5 < 3; ++r5) {
                    ctx.beginPath();
                    ctx.moveTo(cx - S * 0.20 + r5 * S * 0.17, cy + S * 0.20);
                    ctx.lineTo(cx - S * 0.25 + r5 * S * 0.17, cy + S * 0.34);
                    ctx.stroke();
                }
                break;
            case 6:
                if (wx.night) {
                    // Carte de Moha : lune + flocon, pas de nuage.
                    moon(cx - S * 0.14, cy + S * 0.04, S * 0.30);
                    flake(cx + S * 0.26, cy - S * 0.24, S * 0.13);
                } else {
                    cloud(cx, cy - S * 0.12, S * 0.28);
                    for (var d6 = 0; d6 < 3; ++d6) {
                        ctx.beginPath();
                        ctx.arc(cx - S * 0.18 + d6 * S * 0.17, cy + S * 0.28, Math.max(1, S * 0.035), 0, Math.PI * 2);
                        ctx.fill();
                    }
                }
                break;
            case 7:
                cloud(cx, cy - S * 0.12, S * 0.28);
                for (var r7 = 0; r7 < 2; ++r7) {
                    ctx.beginPath();
                    ctx.moveTo(cx - S * 0.12 + r7 * S * 0.24, cy + S * 0.20);
                    ctx.lineTo(cx - S * 0.20 + r7 * S * 0.24, cy + S * 0.36);
                    ctx.stroke();
                }
                break;
            case 8:
                cloud(cx, cy - S * 0.14, S * 0.28);
                ctx.beginPath();
                ctx.moveTo(cx + S * 0.02, cy + S * 0.13);
                ctx.lineTo(cx - S * 0.10, cy + S * 0.28);
                ctx.lineTo(cx + S * 0.02, cy + S * 0.28);
                ctx.lineTo(cx - S * 0.06, cy + S * 0.44);
                ctx.stroke();
                break;
            default:
                ctx.beginPath();
                ctx.arc(cx, cy, Math.max(1.5, S * 0.06), 0, Math.PI * 2);
                ctx.fill();
            }
        }
    }

    function kindFor(c) {
        if (c < 0)
            return 0;
        if (c <= 1)
            return 1;
        if (c === 2)
            return 2;
        if (c === 3)
            return 3;
        if (c === 45 || c === 48)
            return 4;
        if (c >= 51 && c <= 67)
            return 5;
        if (c >= 71 && c <= 77)
            return 6;
        if (c >= 80 && c <= 82)
            return 7;
        if (c >= 95)
            return 8;
        return 3;
    }

    readonly property int kind: root.kindFor(root.code)
    readonly property bool isDay: root.w.is_day !== false
    // Condition en kana, comme la carte de Moha (ゆき -1ど).
    readonly property string kanaLabel: ["てんき", "はれ", "くもりときどきはれ", "くもり",
                                         "きり", "あめ", "ゆき", "にわかあめ", "かみなり"][root.kind]
    readonly property string condText: Lang.t(root.kanaLabel, root.label)
    readonly property string tempDo: root.hasTemp
        ? Lang.t(Math.round(root.w.temp) + "ど", Math.round(root.w.temp) + "°") : "—"
    readonly property var hourly: Array.isArray(root.w.hourly) ? root.w.hourly : []
    readonly property bool hasCurve: root.hourly.length >= 12

    readonly property color tint: root.ok ? root.tone(Theme.vizA) : root.inkDim

    // Prévision : tolérant sur les noms de champs, vide = pas de ligne.
    readonly property var days: {
        if (Array.isArray(root.w.daily))
            return root.w.daily;
        if (Array.isArray(root.w.forecast))
            return root.w.forecast;
        return [];
    }
    readonly property int dayCount: Math.min(3, root.days.length)
    readonly property bool hasDays: root.dayCount > 0

    function dayName(d, i) {
        if (!d)
            return "";
        var v = d.day || d.label || d.name || d.date || "";
        if (typeof v !== "string" || v.length === 0)
            return "";
        return v.length > 6 ? v.substring(0, 6) : v;
    }

    function dayCode(d) {
        if (!d)
            return -1;
        return (typeof d.code === "number") ? d.code : -1;
    }

    function dayRange(d) {
        if (!d)
            return "";
        var mx = (typeof d.max === "number") ? d.max
               : (typeof d.tmax === "number") ? d.tmax
               : (typeof d.temp_max === "number") ? d.temp_max : null;
        var mn = (typeof d.min === "number") ? d.min
               : (typeof d.tmin === "number") ? d.tmin
               : (typeof d.temp_min === "number") ? d.temp_min : null;
        if (mx === null && mn === null)
            return "";
        if (mn === null)
            return Math.round(mx) + "°";
        if (mx === null)
            return Math.round(mn) + "°";
        return Math.round(mx) + "° / " + Math.round(mn) + "°";
    }

    // ── Tailles dérivées de la carte ──────────────────────────────────────
    readonly property real innerH: Math.max(8, root.height - 2 * root.pad)
    // Carte courte (4x1 = 96 px dans le board du CC) : le bloc normal doit
    // tenir SANS sortir de la carte (correctif v1c-1 — le libellé et l'icône
    // étaient coupés par le bord arrondi).
    readonly property bool shortCard: root.innerH < 110
    readonly property real tempSize: Math.max(16, Math.min(root.innerH * (root.compact ? 0.58
                                                          : (root.shortCard ? 0.36 : 0.44)),
                                                           (root.width - 2 * root.pad) * 0.42))
    // Icône : carrée, un peu plus grande que la ligne de température.
    readonly property real iconSide: Math.max(16, Math.round(root.tempSize * 0.92))
    readonly property real dayIconSide: Math.max(10, Math.round(root.labelSize * 1.3))
    readonly property real citySize: Math.max(10, Math.min(16, Math.round(root.innerH * 0.10)))
    readonly property real labelSize: Math.max(9, Math.round(root.citySize * 0.86))
    // Correctif v1c-2 : pied du hero (« données open-meteo · il y a N s »).
    // Sa hauteur est RÉSERVÉE, sinon le bloc du milieu pouvait passer dessous.
    readonly property bool showAge: root.hero && typeof root.w.age_s === "number"
    readonly property real ageH: root.showAge ? Math.round(root.labelSize * 1.6) : 0

    // Température : le chiffre et le degré ont des tailles DIFFÉRENTES.
    // Correctif v1c-1 : à la taille du chiffre, le glyphe « ° » de la police
    // du rice sort presque aussi gros qu'un chiffre (cercle disproportionné).
    // Ici le degré est un exposant à 42 % et remonté de 6 %.
    component Temp: Item {
        id: tp

        property string digits: root.loading ? "…" : (root.hasTemp ? (Math.round(root.w.temp) + "") : "—")
        property real size: root.tempSize
        // Le degré suit la taille du chiffre (constat brief §2 : l'exposant à
        // 42 % se lisait comme un point parasite).
        readonly property real degSize: Math.round(tp.size * 0.95)

        implicitWidth: Math.round(tpDigit.implicitWidth + tpDeg.implicitWidth)
        implicitHeight: Math.round(tpDigit.implicitHeight)

        Text {
            id: tpDigit
            text: tp.digits
            color: root.ink
            font.pixelSize: tp.size
            font.weight: Font.Light
        }

        Text {
            id: tpDeg
            x: tpDigit.implicitWidth
            y: 0
            visible: root.hasTemp
            text: "°"
            color: root.ink
            font.pixelSize: tp.degSize
            font.weight: Font.Light
        }
    }

    // ── compact : icône + température ─────────────────────────────────────
    Row {
        visible: root.compact && !root.blank
        anchors.centerIn: parent
        spacing: Math.round(root.pad * 0.6)

        WxIcon {
            width: root.iconSide
            height: root.iconSide
            anchors.verticalCenter: parent.verticalCenter
            kind: root.kind
            night: !root.isDay
            tint: root.tint
        }

        Temp {
            size: root.tempSize
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    // ── normal + hero : carte lune de Moha (31/12) ────────────────────────
    // En-tête icône + condition kana à gauche, température à droite,
    // courbe horaire fine 3 jours, repères きょう / あす / あさって.
    // Sans donnée horaire (ancien serveur) : repli ville + libellé, rien
    // d'inventé.
    component Curve: Canvas {
        id: cv
        property color line: root.tone(Theme.vizA)
        property color dot: root.inkDim
        onLineChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        Component.onCompleted: requestPaint()
        Connections {
            target: Env
            function onWeatherChanged() { cv.requestPaint(); }
        }
        onPaint: {
            var ctx = getContext("2d");
            ctx.reset();
            var pts = root.hourly;
            if (pts.length < 2 || width < 20 || height < 12)
                return;
            var mn = 1e9, mx = -1e9;
            for (var i = 0; i < pts.length; ++i) {
                mn = Math.min(mn, pts[i].temp);
                mx = Math.max(mx, pts[i].temp);
            }
            if (mx - mn < 2) { mx += 1; mn -= 1; }
            var padY = height * 0.14;
            function X(i) { return i / (pts.length - 1) * (width - 2) + 1; }
            function Y(t) { return padY + (mx - t) / (mx - mn) * (height - 2 * padY); }
            // Ligne fine, encre adaptative, aucun remplissage lourd.
            ctx.strokeStyle = cv.line;
            ctx.lineWidth = 1.4;
            ctx.lineJoin = "round";
            ctx.beginPath();
            for (var j = 0; j < pts.length; ++j) {
                if (j === 0) ctx.moveTo(X(j), Y(pts[j].temp));
                else ctx.lineTo(X(j), Y(pts[j].temp));
            }
            ctx.stroke();
            // Points de repère au début de chaque jour (0 h, 24 h, 48 h).
            ctx.fillStyle = cv.dot;
            for (var d = 0; d < 3; ++d) {
                var idx = Math.min(pts.length - 1, d * 24);
                ctx.beginPath();
                ctx.arc(X(idx), Y(pts[idx].temp), 2.2, 0, Math.PI * 2);
                ctx.fill();
            }
        }
    }

    Item {
        id: block
        visible: !root.compact && !root.blank
        anchors.fill: parent
        anchors.margins: root.pad

        Row {
            id: head
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: Math.max(root.iconSide, Math.round(root.tempSize * 1.15))
            spacing: Math.round(root.pad * 0.6)

            WxIcon {
                width: root.iconSide
                height: root.iconSide
                anchors.verticalCenter: parent.verticalCenter
                kind: root.kind
                night: !root.isDay
                tint: root.tint
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - root.iconSide - tempRight.width
                                   - 2 * head.spacing)
                spacing: 1

                Text {
                    width: parent.width
                    text: root.condText
                    color: root.ink
                    font.pixelSize: Math.max(13, Math.round(root.tempSize * 0.52))
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    wrapMode: Text.NoWrap
                }

                Text {
                    width: parent.width
                    visible: root.city !== "—"
                    text: root.city
                    color: root.inkDim
                    font.pixelSize: root.labelSize
                    elide: Text.ElideRight
                    wrapMode: Text.NoWrap
                }
            }

            Column {
                id: tempRight
                anchors.verticalCenter: parent.verticalCenter
                spacing: 0

                Text {
                    anchors.right: parent.right
                    text: root.tempDo
                    color: root.ink
                    font.pixelSize: Math.max(15, Math.round(root.tempSize * 0.62))
                    font.weight: Font.Light
                }

                Text {
                    anchors.right: parent.right
                    visible: root.hasDays && root.dayRange(root.days[0]).length > 0
                    text: root.hasDays ? root.dayRange(root.days[0]) : ""
                    color: root.inkDim
                    font.pixelSize: root.labelSize
                }
            }
        }

        Curve {
            id: curve
            visible: root.hasCurve
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: head.bottom
            anchors.topMargin: Math.round(root.pad * 0.5)
            anchors.bottom: dayLabels.top
            anchors.bottomMargin: 2
        }

        Text {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: head.bottom
            anchors.bottom: dayLabels.top
            visible: !root.hasCurve
            text: root.subtitle
            color: root.inkDim
            font.pixelSize: root.citySize
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            wrapMode: Text.NoWrap
        }

        Row {
            id: dayLabels
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.round(root.labelSize * 1.5)
            visible: root.hasCurve

            Repeater {
                model: [Lang.t("きょう", "aujourd'hui"),
                        Lang.t("あす", "demain"),
                        Lang.t("あさって", "après-demain")]
                delegate: Text {
                    width: dayLabels.width / 3
                    text: "● " + modelData
                    color: root.inkDim
                    font.pixelSize: root.labelSize
                    elide: Text.ElideRight
                    wrapMode: Text.NoWrap
                }
            }
        }
    }

    // Hero : la fraîcheur de la donnée est RÉELLE (champ age_s du payload) —
    // jamais de valeur inventée. Alignée en pied, hauteur réservée (`ageH`).
    Text {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: root.pad
        visible: root.showAge
        height: root.ageH
        text: root.ageText
        color: Theme.a(root.inkDim, 0.75)
        font.pixelSize: root.labelSize
        elide: Text.ElideRight
        wrapMode: Text.NoWrap
        verticalAlignment: Text.AlignBottom
    }

    readonly property bool blank: root.loading || root.unavailable
    InkState {
        anchors.centerIn: parent
        width: parent.width - 2 * root.pad
        visible: root.blank
        title: root.loading ? Lang.t("よみこみちゅう", "Récupération…") : Lang.t("てんきが わからない", "Météo indisponible")
        reason: root.unavailable && !root.compact
                ? Lang.t("いんたーねっとを たしかめてね", "Vérifiez la connexion internet.") : ""
        error: root.unavailable
        ink: root.ink
        dim: root.inkDim
        mark: root.tone(Theme.warn)
    }
}
