.pragma library
// LauncherLogic.js — logique pure du launcher Quickshell maison.
// Aucun eval, aucun outil tiers : évaluateur arithmétique par descente
// récursive (même grammaire que rofi/scripts/launcher-actions.py),
// recherche fuzzy, actions système. Testé sous node par
// tests/test_launcher_logic.py (le pragma est retiré à la lecture).

var CONSTANTS = { pi: Math.PI, e: Math.E, tau: Math.PI * 2 };
var FUNCTIONS = {
    sqrt: Math.sqrt, sin: Math.sin, cos: Math.cos, tan: Math.tan,
    log: function (x) { return Math.log(x) / Math.LN10; },
    ln: Math.log, abs: Math.abs,
    round: Math.round, floor: Math.floor, ceil: Math.ceil
};

function tokenize(expr) {
    var tokens = [], i = 0;
    while (i < expr.length) {
        var c = expr[i];
        if (c === " " || c === "\t") { i++; continue; }
        var rest = expr.substring(i);
        var m = rest.match(/^(\d+(?:[.,]\d*)?|[.,]\d+)/);
        if (m) { tokens.push({ k: "num", v: parseFloat(m[1].replace(",", ".")) }); i += m[1].length; continue; }
        m = rest.match(/^([a-zA-Z_]+)/);
        if (m) { tokens.push({ k: "name", v: m[1].toLowerCase() }); i += m[1].length; continue; }
        if ("+-*/%^()".indexOf(c) >= 0) { tokens.push({ k: "op", v: c }); i++; continue; }
        throw new Error("caractère refusé : " + c);
    }
    tokens.push({ k: "end", v: null });
    return tokens;
}

function evaluate(expr) {
    if (!expr || expr.length > 200) throw new Error("expression vide ou trop longue");
    var tokens = tokenize(expr), pos = 0;
    function peek() { return tokens[pos]; }
    function next() { return tokens[pos++]; }
    function expect(op) { var t = next(); if (t.k !== "op" || t.v !== op) throw new Error(op + " attendu"); }
    function parseExpr() {
        var v = parseTerm();
        while (peek().k === "op" && (peek().v === "+" || peek().v === "-")) {
            var op = next().v, rhs = parseTerm();
            v = op === "+" ? v + rhs : v - rhs;
        }
        return v;
    }
    function parseTerm() {
        var v = parseFactor();
        while (peek().k === "op" && "*/%".indexOf(peek().v) >= 0) {
            var op = next().v, rhs = parseFactor();
            if (op === "*") v *= rhs;
            else if (rhs === 0) throw new Error("division par zéro");
            else if (op === "/") v /= rhs;
            else v %= rhs;
        }
        return v;
    }
    function parseFactor() {
        if (peek().k === "op" && peek().v === "-") { next(); return -parseFactor(); }
        if (peek().k === "op" && peek().v === "+") { next(); return parseFactor(); }
        var base = parseAtom();
        if (peek().k === "op" && peek().v === "^") {
            next();
            var exp = parseFactor();
            if (Math.abs(exp) > 1000 ||
                (base !== 0 && Math.abs(exp * Math.log(Math.abs(base)) / Math.LN10) > 300))
                throw new Error("exposant trop grand");
            return Math.pow(base, exp);
        }
        return base;
    }
    function parseAtom() {
        var t = next();
        if (t.k === "num") return t.v;
        if (t.k === "op" && t.v === "(") { var v = parseExpr(); expect(")"); return v; }
        if (t.k === "name") {
            if (CONSTANTS.hasOwnProperty(t.v)) return CONSTANTS[t.v];
            if (FUNCTIONS.hasOwnProperty(t.v)) {
                expect("(");
                var arg = parseExpr();
                expect(")");
                return FUNCTIONS[t.v](arg);
            }
            throw new Error("nom inconnu : " + t.v);
        }
        throw new Error("nombre ou parenthèse attendu");
    }
    var value = parseExpr();
    if (peek().k !== "end") throw new Error("expression incomplète ou en trop");
    if (!isFinite(value) || isNaN(value)) throw new Error("résultat non fini");
    return value;
}

function formatResult(value) {
    if (value === Math.round(value) && Math.abs(value) < 1e15)
        return String(Math.round(value));
    return String(parseFloat(value.toPrecision(10)));
}

// Vrai si le texte est un calcul, pas un nom d'app : opérateur ou
// fonction exigés, « 42 » seul et « firefox » restent des recherches.
function calcResult(text) {
    var t = (text || "").trim();
    if (!t) return null;
    var hasDigit = /[0-9]/.test(t);
    var hasFunc = /\b(pi|tau|e|sqrt|sin|cos|tan|log|ln|abs|round|floor|ceil)\b/i.test(t);
    if (!hasDigit && !hasFunc) return null;
    if (!/[+\-*/%^()]/.test(t) &&
        !/\b(sqrt|sin|cos|tan|log|ln|abs|round|floor|ceil)\s*\(/i.test(t))
        return null;
    try { return formatResult(evaluate(t)); }
    catch (e) { return null; }
}

// ── Fuzzy : sous-séquence, bonus début de mot et caractères consécutifs ──
function normalize(s) {
    return ("" + (s || "")).toLowerCase()
        .replace(/[àâä]/g, "a").replace(/[éèêë]/g, "e")
        .replace(/[îï]/g, "i").replace(/[ôö]/g, "o")
        .replace(/[ùûü]/g, "u").replace(/ç/g, "c");
}

function fuzzyScore(query, target) {
    var q = normalize(query).replace(/\s+/g, "");
    var t = normalize(target);
    if (!q) return 0;
    var score = 0, ti = 0, prevMatch = -2;
    for (var qi = 0; qi < q.length; qi++) {
        var found = -1;
        for (var j = ti; j < t.length; j++) {
            if (t[j] === q[qi]) { found = j; break; }
        }
        if (found < 0) return -1;
        score += 1;
        if (found === prevMatch + 1) score += 3;              // consécutif
        if (found === 0 || /[\s\-_/]/.test(t[found - 1])) score += 4; // début de mot
        score -= Math.min(found - ti, 5) * 0.1;              // écart
        prevMatch = found;
        ti = found + 1;
    }
    if (t.indexOf(q) === 0) score += 10;                     // préfixe exact
    else if (t.indexOf(q) > 0) score += 5;                   // sous-chaîne
    return score - t.length * 0.01;
}

// ── Actions système ──────────────────────────────────────────────────────
var ACTIONS = [
    { id: "reboot",   label: "Redémarrer",    hint: "reboot",   confirm: true,
      keywords: "reboot redemarrer restart" },
    { id: "poweroff", label: "Éteindre",      hint: "poweroff", confirm: true,
      keywords: "poweroff shutdown eteindre arreter" },
    { id: "suspend",  label: "Veille",        hint: "suspend",  confirm: false,
      keywords: "suspend veille sleep" },
    { id: "lock",     label: "Verrouiller",   hint: "lock",     confirm: false,
      keywords: "lock verrouiller" },
    { id: "logout",   label: "Déconnexion",   hint: "logout",   confirm: true,
      keywords: "logout deconnexion quitter session" }
];

function actionById(id) {
    for (var i = 0; i < ACTIONS.length; i++)
        if (ACTIONS[i].id === id) return ACTIONS[i];
    return null;
}

// Classe la requête : calcul direct, commande > explicite, sinon recherche.
function classify(text) {
    var t = (text || "").trim();
    if (t.length > 1 && (t[0] === ">" || t[0] === "$"))
        return { kind: "shell", command: t.substring(1).trim() };
    var r = calcResult(t);
    if (r !== null) return { kind: "calc", expr: t, result: r };
    return { kind: "search", query: t };
}
