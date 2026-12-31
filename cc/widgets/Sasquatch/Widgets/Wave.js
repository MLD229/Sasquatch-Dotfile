.pragma library
// ふでなみ — calcul pur du spectre affiché (testé sous node, test_wave.py).

// n valeurs à partir des bandes de cava (interpolation ; ne crée aucune
// information au-delà des bandes reçues).
function resample(vals, n) {
    var out = [], m = vals ? vals.length : 0;
    for (var i = 0; i < n; ++i) {
        if (m === 0) { out.push(0); continue; }
        var x = n > 1 ? i * (m - 1) / (n - 1) : 0;
        var a = Math.floor(x), b = Math.min(m - 1, a + 1);
        out.push(vals[a] + (vals[b] - vals[a]) * (x - a));
    }
    return out;
}

// Un pas : montée vive, retombée selon `smoothing` (0..90), ampleur `gain` (%).
function step(prev, vals, n, smoothing, gain) {
    var target = resample(vals, n), out = [];
    var fall = Math.max(0, Math.min(90, smoothing)) / 100;
    for (var i = 0; i < n; ++i) {
        var t = Math.min(1, target[i] * gain / 100);
        var p = (prev && prev.length === n) ? prev[i] : 0;
        var k = t > p ? fall * 0.4 : fall;
        var v = p * k + t * (1 - k);
        out.push(v < 0.004 ? 0 : v);
    }
    return out;
}

function same(a, b) {
    if (!a || !b || a.length !== b.length) return false;
    for (var i = 0; i < a.length; ++i)
        if (Math.abs(a[i] - b[i]) > 0.002) return false;
    return true;
}

// Géométrie des barres : nombre FIXE (réglage), étirer grossit les barres
// existantes, n'en ajoute jamais (Moha 2026-12-31).
function barWidth(width, bars, thick) {
    var slot = width / Math.max(1, bars);
    return Math.max(1.5, slot * thick);
}
function barX(width, bars, thick, i) {
    var slot = width / Math.max(1, bars);
    return i * slot + (slot - barWidth(width, bars, thick)) / 2;
}

// Crêtes : retiennent le maximum, puis retombent d'un cran par image reçue.
function hold(peaks, levels, drop) {
    return levels.map(function (v, i) {
        var p = (peaks && peaks.length === levels.length) ? peaks[i] : 0;
        return Math.max(v, p - drop, 0);
    });
}
