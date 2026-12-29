.pragma library
// よはく — composition : l'image décide où l'interface s'écrit et combien de
// voile il faut. Fonctions pures (aucun état, aucun timer), testées sous node
// par cc/tests/test_yohaku.py. Couleurs : objets {r,g,b} en 0..1.

function lin(c) { return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); }
function relLum(c) { return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b); }
function contrast(a, b) { return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05); }

// Cadrage PreserveAspectCrop : fraction image = o + fraction écran * s.
function cover(sw, sh, iw, ih) {
    if (!(sw > 0 && sh > 0 && iw > 0 && ih > 0))
        return { ox: 0, oy: 0, sx: 1, sy: 1 };
    var k = Math.max(sw / iw, sh / ih);
    var sx = sw / (iw * k), sy = sh / (ih * k);
    return { ox: (1 - sx) / 2, oy: (1 - sy) / 2, sx: sx, sy: sy };
}

function valid(g) { return !!(g && g.values && g.w > 0 && g.values.length === g.w * g.h); }

// Agitation d'une case : détail fin (si la grille le fournit) + pente locale.
function busyAt(g, x, y) {
    var i = y * g.w + x, v = g.values[i];
    var dx = x + 1 < g.w ? Math.abs(v - g.values[i + 1]) : 0;
    var dy = y + 1 < g.h ? Math.abs(v - g.values[i + g.w]) : 0;
    var d = (g.detail && g.detail.length === g.values.length) ? g.detail[i] : 0;
    return 4 * d + dx + dy;
}

// Mesure de la zone derrière un rectangle écran (px).
function measure(g, o, x, w) {
    var c = cover(o.screenW, o.screenH, o.imgW, o.imgH);
    function cell(f, n) { return Math.max(0, Math.min(n, f * n)); }
    var x0 = Math.floor(cell(c.ox + c.sx * x / o.screenW, g.w));
    var x1 = Math.ceil(cell(c.ox + c.sx * (x + w) / o.screenW, g.w));
    var y0 = Math.floor(cell(c.oy + c.sy * o.margin / o.screenH, g.h));
    var y1 = Math.ceil(cell(c.oy + c.sy * (o.screenH - o.margin) / o.screenH, g.h));
    var n = 0, busy = 0, detail = 0, max = 0, min = 1;
    for (var j = y0; j < y1; ++j) {
        for (var i = x0; i < x1; ++i) {
            var k = j * g.w + i, v = g.values[k];
            busy += busyAt(g, i, j);
            detail += (g.detail && g.detail.length === g.values.length) ? g.detail[k] : 0;
            max = Math.max(max, v);
            min = Math.min(min, v);
            n += 1;
        }
    }
    n = Math.max(1, n);
    return { busy: busy / n, detail: detail / n, max: max, min: min };
}

// Voile (teinte `wash`, opacité a) posé sur un gris de luma g.
function composite(wash, a, g) {
    return { r: a * wash.r + (1 - a) * g, g: a * wash.g + (1 - a) * g, b: a * wash.b + (1 - a) * g };
}

// Plus petite opacité qui garantit `ratio` entre l'encre et le fond composé.
function needed(ink, wash, g, ratio) {
    var il = relLum(ink), light = il > relLum(wash);
    function ok(a) {
        var bl = relLum(composite(wash, a, g));
        return (light ? bl < il : bl > il) && contrast(il, bl) >= ratio;
    }
    if (ok(0)) return 0;
    if (!ok(1)) return 1;
    var lo = 0, hi = 1;
    for (var i = 0; i < 14; ++i) {
        var mid = (lo + hi) / 2;
        if (ok(mid)) hi = mid; else lo = mid;
    }
    return hi;
}

// La lumière ET la texture décident du voile.
function veil(o, m) {
    var worst = relLum(o.ink) > relLum(o.wash) ? m.max : m.min;
    // Seule l'encre principale décide du voile : les teintes secondaires et
    // d'état s'éclaircissent d'elles-mêmes (readable), pas en noircissant l'image.
    var a = Math.max(needed(o.ink, o.wash, worst, 4.5), Math.min(0.5, m.detail * 5));
    a = Math.min(0.92, a);
    return { alpha: a, backdrop: relLum(composite(o.wash, a, worst)) };
}

// Trois ancrages seulement (gauche, droite, centre) : la colonne ne vagabonde
// pas. Le centre doit être nettement plus calme pour être choisi.
function place(g, o) {
    var spots = [
        { side: "left", x: o.margin, malus: 0 },
        { side: "right", x: o.screenW - o.margin - o.colW, malus: 0.001 },
        { side: "center", x: (o.screenW - o.colW) / 2, malus: 0.04 }
    ];
    if (!valid(g))
        return { side: "left", x: o.margin, alpha: 0.82,
                 backdrop: relLum(composite(o.wash, 0.82, 0.5)) };
    var best = null;
    for (var i = 0; i < spots.length; ++i) {
        var m = measure(g, o, spots[i].x, o.colW);
        var v = veil(o, m);
        var score = m.busy + 0.15 * v.alpha + spots[i].malus;
        if (!best || score < best.score - 1e-9)
            best = { side: spots[i].side, x: spots[i].x, alpha: v.alpha,
                     backdrop: v.backdrop, score: score };
    }
    return best;
}

// Même teinte, luminosité ajustée jusqu'à être lisible sur `bg` (lum. relative).
function readable(c, bg, ratio) {
    if (!(bg >= 0) || contrast(relLum(c), bg) >= ratio)
        return { r: c.r, g: c.g, b: c.b };
    var target = (1.05 / (bg + 0.05) >= (bg + 0.05) / 0.05) ? 1 : 0;
    function mix(t) {
        return { r: c.r + (target - c.r) * t, g: c.g + (target - c.g) * t, b: c.b + (target - c.b) * t };
    }
    var lo = 0, hi = 1;
    for (var i = 0; i < 14; ++i) {
        var mid = (lo + hi) / 2;
        if (contrast(relLum(mix(mid)), bg) >= ratio) hi = mid; else lo = mid;
    }
    return mix(hi);
}
