// Sumi — jetons « verre et encre » des deux sidebars. Copie IDENTIQUE dans
// cc/sidebar/qml et aiko/qml (un test le vérifie). Les seules couleurs écrites
// en dur sont le secours de palette.
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: sumi

    // ── palette : secours, remplacé par /api/palette ──
    property color bg: "#1e1e2e"
    property color bgSolid: "#181825"
    property color text: "#cdd6f4"
    property color textDim: "#a6adc8"
    property color accent: "#89b4fa"
    property color good: "#a6e3a1"
    property color warn: "#f9e2af"
    property color hot: "#f38ba8"

    function apply(p) {
        if (!p || !p.bg)
            return false;
        var keys = ["bg", "bgSolid", "text", "textDim", "accent", "good", "warn", "hot"];
        for (var i = 0; i < keys.length; ++i)
            if (typeof p[keys[i]] === "string" && p[keys[i]].length > 0)
                sumi[keys[i]] = p[keys[i]];
        return true;
    }

    // ── contraste ──
    function a(c, x) { return Qt.rgba(c.r, c.g, c.b, x); }
    function mix(c, d, t) { return Qt.rgba(c.r + (d.r - c.r) * t, c.g + (d.g - c.g) * t, c.b + (d.b - c.b) * t, 1); }
    function lin(v) { return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }
    function lum(c) { return 0.2126 * sumi.lin(c.r) + 0.7152 * sumi.lin(c.g) + 0.0722 * sumi.lin(c.b); }
    function ratio(x, y) { return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); }
    function over(g, alpha) {            // verre (bgSolid, alpha) sur un gris g
        return Qt.rgba(sumi.bgSolid.r * alpha + g * (1 - alpha), sumi.bgSolid.g * alpha + g * (1 - alpha),
                       sumi.bgSolid.b * alpha + g * (1 - alpha), 1);
    }
    // Même teinte, éclaircie ou foncée jusqu'au contraste demandé.
    function readable(c, minimum) {
        var back = sumi.backLum;
        if (sumi.ratio(sumi.lum(c), back) >= minimum)
            return c;
        var to = back < 0.18 ? sumi.mix(c, Qt.rgba(1, 1, 1, 1), 1) : sumi.mix(c, Qt.rgba(0, 0, 0, 1), 1);
        var lo = 0, hi = 1;
        for (var i = 0; i < 12; ++i) {
            var mid = (lo + hi) / 2;
            if (sumi.ratio(sumi.lum(sumi.mix(c, to, mid)), back) >= minimum) hi = mid; else lo = mid;
        }
        return sumi.mix(c, to, hi);
    }

    // ── adaptation à l'image : grille de luminance du fond, sans aucun poll ──
    property string side: "right"        // bord occupé par le panneau
    property real share: 0.22            // largeur du panneau / écran
    property var grid: null
    readonly property real behind: {     // case la plus défavorable sous le panneau
        var g = sumi.grid;
        if (!g || !g.values || g.values.length !== g.w * g.h)
            return -1;
        var n = Math.max(1, Math.ceil(sumi.share * g.w));
        var first = sumi.side === "left" ? 0 : g.w - n;
        var light = sumi.lum(sumi.text) > sumi.lum(sumi.bgSolid);
        var worst = light ? 0 : 1;
        for (var y = 0; y < g.h; ++y)
            for (var x = first; x < first + n; ++x)
                worst = light ? Math.max(worst, g.values[y * g.w + x]) : Math.min(worst, g.values[y * g.w + x]);
        return worst;
    }
    // Plancher : des fenêtres, inconnues de la grille, peuvent être derrière.
    readonly property real glassFloor: 0.68
    readonly property real sheetAlpha: {
        if (sumi.behind < 0)
            return 0.76;
        var ink = sumi.lum(sumi.text), lo = sumi.glassFloor, hi = 0.95;
        for (var i = 0; i < 12; ++i) {
            var mid = (lo + hi) / 2;
            if (sumi.ratio(ink, sumi.lum(sumi.over(sumi.behind, mid))) >= 7) hi = mid; else lo = mid;
        }
        return hi;
    }
    readonly property real backLum: sumi.lum(sumi.over(sumi.behind < 0 ? 0.5 : sumi.behind, sumi.sheetAlpha))

    // ── jetons ──
    readonly property color sheet: sumi.a(sumi.bgSolid, sumi.sheetAlpha)
    readonly property color card: sumi.a(Qt.darker(sumi.bgSolid, 1.35), 0.34)
    readonly property color field: sumi.a(Qt.darker(sumi.bgSolid, 1.8), 0.55)
    readonly property color menu: sumi.a(sumi.bgSolid, 0.98)
    readonly property color btn: sumi.a(sumi.text, 0.07)
    readonly property color btnHover: sumi.a(sumi.text, 0.13)
    readonly property color line: sumi.a(sumi.text, 0.16)
    readonly property color ink: sumi.text
    readonly property color inkDim: sumi.readable(sumi.mix(sumi.text, sumi.textDim, 0.55), 4.0)
    readonly property color accentInk: sumi.readable(sumi.accent, 3.2)
    readonly property color goodInk: sumi.readable(sumi.good, 3.2)
    readonly property color warnInk: sumi.readable(sumi.warn, 3.2)
    readonly property color hotInk: sumi.readable(sumi.hot, 3.2)
    function onFill(fill) {              // encre posée sur un aplat
        var l = sumi.lum(fill);
        return sumi.ratio(sumi.lum(sumi.text), l) >= sumi.ratio(sumi.lum(sumi.bgSolid), l) ? sumi.text : sumi.bgSolid;
    }

    // ── langue et écriture (settings.json → lang.mode, comme le CC) ──
    property string langMode: "ja"
    readonly property bool ja: sumi.langMode !== "fr"
    function t(kana, fr) { return sumi.ja ? kana : fr; }
    function dateLine(d) {
        if (sumi.ja)
            return (d.getMonth() + 1) + "がつ " + d.getDate() + "にち "
                   + ["にち", "げつ", "か", "すい", "もく", "きん", "ど"][d.getDay()] + "ようび";
        return ["dim.", "lun.", "mar.", "mer.", "jeu.", "ven.", "sam."][d.getDay()] + " " + d.getDate() + " "
               + ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."][d.getMonth()];
    }
    readonly property string serif: {
        var have = Qt.fontFamilies(), want = ["Noto Serif CJK JP", "Noto Serif JP", "Source Han Serif JP"];
        for (var i = 0; i < want.length; ++i)
            if (have.indexOf(want[i]) >= 0)
                return want[i];
        return "serif";
    }

    function _readLang(txt) {
        try {
            var d = JSON.parse(txt);
            sumi.langMode = (d && d.lang && d.lang.mode === "fr") ? "fr" : "ja";
        } catch (e) { /* fichier absent ou en cours d'écriture */ }
    }
    function _readGrid(txt) {
        try { sumi.grid = JSON.parse(txt); } catch (e) { /* idem */ }
    }
    property FileView _lang: FileView {
        path: Quickshell.env("HOME") + "/.config/settings/settings.json"
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: sumi._readLang(text())
        onLoaded: sumi._readLang(text())
    }
    property FileView _grid: FileView {
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/sasquatch-lumgrid.json"
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: sumi._readGrid(text())
        onLoaded: sumi._readGrid(text())
    }
}
