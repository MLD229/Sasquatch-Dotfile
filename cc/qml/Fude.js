.pragma library
// ふで — retrouve une action depuis des kana, du romaji ou du français.
var accents = { "à": "a", "â": "a", "ç": "c", "é": "e", "è": "e", "ê": "e", "ë": "e",
                "î": "i", "ï": "i", "ô": "o", "ö": "o", "ù": "u", "û": "u", "ü": "u" };

function norm(s) {
    var t = String(s || "").toLowerCase(), out = "";
    for (var i = 0; i < t.length; ++i) {
        var ch = t.charAt(i), code = t.charCodeAt(i);
        if (code >= 0x30A1 && code <= 0x30F6)      // katakana → hiragana
            ch = String.fromCharCode(code - 0x60);
        ch = accents[ch] || ch;
        if (" -'’・　".indexOf(ch) < 0)
            out += ch;
    }
    return out;
}

function score(q, key) {
    if (key === q) return 100;
    if (key.indexOf(q) === 0) return 80;
    if (q.length > 1 && key.indexOf(q) > 0) return 40;
    if (q.length < 3) return 0;
    var j = 0;
    for (var i = 0; i < key.length && j < q.length; ++i)
        if (key.charAt(i) === q.charAt(j)) j += 1;
    return j === q.length ? 20 : 0;
}

// commands : [{id, label, keys}] → les `limit` meilleures, ordre stable.
function match(query, commands, limit) {
    var q = norm(query), found = [];
    if (!q) return found;
    for (var i = 0; i < commands.length; ++i) {
        var keys = commands[i].keys.concat([commands[i].label]), best = 0;
        for (var k = 0; k < keys.length; ++k)
            best = Math.max(best, score(q, norm(keys[k])));
        if (best > 0) found.push({ cmd: commands[i], score: best, order: i });
    }
    found.sort(function (a, b) { return b.score - a.score || a.order - b.order; });
    return found.slice(0, limit).map(function (f) { return f.cmd; });
}
