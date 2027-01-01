// Store — conversation (en mémoire seulement), flux NDJSON et actions.
// Aucun rendu ici. Un seul ordonnanceur de 5 s (état ; palette toutes les
// 10 s) au lieu de deux polls ; le flux n'est lu que pendant une réponse.
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: s

    required property var sumi
    required property var api

    property string engine: "idle"       // idle | loading | ready | error
    property string profile: "rapide"
    property string profileLabel: "3B"
    property real tokS: 0
    property int vram: 0
    property int coldMs: 0
    property int firstMs: 0
    property bool streaming: false
    property bool injectContext: false
    property bool binaryMissing: false
    property string errMsg: ""
    property string notice: ""
    property ListModel msgs: ListModel {}

    property var _chat: null
    property int _cursor: 0
    property string _pending: ""
    property int _ticks: 0
    readonly property bool dbg: Quickshell.env("AIKO_DEBUG") === "1"
    signal sent()

    readonly property string stateText: {
        var t = s.sumi.t;
        if (s.engine === "loading")
            return t("もでるを よみこみちゅう…", "chargement du modèle…");
        if (s.engine === "ready")
            return t("じゅんび できた", "prêt") + " · " + s.profileLabel
                   + (s.tokS > 0 ? " · " + s.tokS.toFixed(1) + " tok/s" : "")
                   + " · VRAM " + (s.vram / 1024).toFixed(2) + " Go";
        if (s.engine === "error")
            return t("えんじんが とまった", "erreur moteur");
        return t("もでるは おやすみちゅう", "modèle déchargé · 0 process");
    }

    // ── lectures ──
    function start() { s.refreshPalette(); s.refreshState(); s.clock.start(); }
    function refreshPalette() {
        s.api.call("GET", "/api/palette", null, function (p) { s.sumi.apply(p); });
    }
    function refreshState() {
        s.api.call("GET", "/api/state", null, function (d) {
            if (!d || d.state === undefined) { s.engine = "idle"; return; }
            if (!s.streaming)
                s.engine = d.state;
            var prof = d.profile || d.profile_pref;
            if (prof) {
                s.profile = prof;
                s.profileLabel = (d.profiles && d.profiles[prof]) || (prof === "best" ? "7B" : "3B");
            }
            if (d.binary !== undefined)
                s.binaryMissing = d.binary === null;
            s.vram = d.vram_mib || 0;
            if (typeof d.tok_s === "number")
                s.tokS = d.tok_s;
        });
    }
    property Timer clock: Timer {
        interval: 5000
        repeat: true
        onTriggered: {
            if (!s.streaming) s.refreshState();
            if (++s._ticks % 2 === 0) s.refreshPalette();
        }
    }

    // ── conversation ──
    function send(text) {
        var q = text.trim();
        if (!q || s.streaming)
            return false;
        s.msgs.append({ "role": "user", "text": q, "meta": "" });
        s.msgs.append({ "role": "assistant", "text": "", "meta": "…" });
        s.errMsg = "";
        s.notice = "";
        s.streaming = true;
        s._cursor = 0;
        s._pending = "";
        s.tokS = 0;
        var xhr = s.api.open("POST", "/api/chat");
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.timeout = 0;             // démarrage à froid : pas de coupure côté client
        s._chat = xhr;
        xhr.send(JSON.stringify({ "text": q, "profile": s.profile, "inject_context": s.injectContext }));
        s.streamPoll.restart();
        s.sent();
        return true;
    }
    function _lastIsAssistant() {
        return s.msgs.count > 0 && s.msgs.get(s.msgs.count - 1).role === "assistant";
    }
    function handleEvent(line) {
        var o;
        try { o = JSON.parse(line); } catch (e) { return; }
        var last = s.msgs.count - 1;
        if (o.e === "status") {
            s.engine = "loading";
            s.notice = o.text || "";
        } else if (o.e === "ready") {
            s.engine = "ready";
            s.notice = "";
            s.profileLabel = o.label || s.profileLabel;
            s.coldMs = o.cold_start_ms || 0;
            s.firstMs = o.first_token_ms || 0;
            s.vram = o.vram_mib || s.vram;
        } else if (o.e === "token") {
            if (s._lastIsAssistant())
                s.msgs.setProperty(last, "text", s.msgs.get(last).text + o.t);
        } else if (o.e === "done") {
            s.tokS = o.tok_s || 0;
            s.engine = "ready";
            if (s._lastIsAssistant()) {
                var bits = [];
                if (o.tokens) bits.push(o.tokens + " tokens");
                if (o.tok_s) bits.push(o.tok_s.toFixed(1) + " tok/s");
                if (o.first_token_ms)
                    bits.push(s.sumi.t("さいしょ ", "1er token ") + (o.first_token_ms / 1000).toFixed(1) + " s");
                s.msgs.setProperty(last, "meta", o.stopped ? s.sumi.t("とめたよ", "interrompu") : bits.join(" · "));
            }
            if (s.dbg)
                console.log("[aiko-ui] done tokens=" + o.tokens + " tok_s=" + o.tok_s);
        } else if (o.e === "error") {
            s.errMsg = o.message || s.sumi.t("えらー", "erreur");
            s.engine = "error";
            if (s._lastIsAssistant() && s.msgs.get(last).text.length === 0)
                s.msgs.remove(last);
        }
    }
    function pump() {
        var xhr = s._chat;
        if (!xhr)
            return;
        var all = "";
        try { all = xhr.responseText || ""; } catch (e) { all = ""; }
        if (all.length > s._cursor) {
            var lines = (s._pending + all.substring(s._cursor)).split("\n");
            s._cursor = all.length;
            s._pending = lines.pop();
            for (var i = 0; i < lines.length; ++i)
                if (lines[i].trim().length > 0)
                    s.handleEvent(lines[i].trim());
        }
        if (xhr.readyState === 4) {
            s.streamPoll.stop();
            if (s._pending.trim().length > 0)
                s.handleEvent(s._pending.trim());
            s._pending = "";
            s._chat = null;
            s.streaming = false;
            if (s._lastIsAssistant() && s.msgs.get(s.msgs.count - 1).text.length === 0 && !s.errMsg)
                s.msgs.setProperty(s.msgs.count - 1, "meta", s.sumi.t("へんじが なかった", "pas de réponse"));
        }
    }
    property Timer streamPoll: Timer { interval: 50; repeat: true; onTriggered: s.pump() }

    function _abort() {
        if (s._chat) {
            try { s._chat.abort(); } catch (e) { /* déjà fini */ }
        }
        s._chat = null;
        s.streamPoll.stop();
        s.streaming = false;
    }
    function stop() {
        s.api.call("POST", "/api/stop", {});
        s._abort();
        if (s._lastIsAssistant())
            s.msgs.setProperty(s.msgs.count - 1, "meta", s.sumi.t("とめたよ", "interrompu"));
    }
    function newConversation() {
        if (s.streaming)
            s.stop();
        s.api.call("POST", "/api/new", {});
        s.msgs.clear();
        s.notice = "";
        s.errMsg = "";
        s.tokS = 0;
    }
    function setProfile(p) {
        if (s.streaming)
            return;
        s.profile = p;
        s.profileLabel = p === "best" ? "7B" : "3B";
        s.api.call("POST", "/api/model", { "profile": p }, function (r, code) {
            if (!r || r.ok !== true) {
                s.errMsg = (r && r.error) || (s.sumi.t("もでるを かえられない", "changement de modèle refusé") + " (" + code + ")");
                return;
            }
            s.errMsg = "";
            s.engine = "idle";
            s.vram = 0;
            s.tokS = 0;
            s.say((r.persisted ? s.sumi.t("おぼえたよ。", "Modèle mémorisé. ") : s.sumi.t("おぼえられなかった。", "Modèle non mémorisé. "))
                  + s.sumi.t("つぎの しつもんで よみこむよ", "Chargé au prochain message."));
        });
    }
    function toggleContext() {
        s.injectContext = !s.injectContext;
        s.say(s.injectContext ? s.sumi.t("つぎの しつもんに どっとふぁいるを そえる", "Contexte du dotfile joint au prochain message.")
                              : s.sumi.t("そえるのを やめた", "Contexte retiré."));
    }
    function say(text) { s.notice = text; s.noticeTimer.restart(); }
    property Timer noticeTimer: Timer { interval: 3500; onTriggered: s.notice = "" }

    function copy(text) {
        if (s.copier.running)
            return;              // un wl-copy déjà en vol : ne pas annoncer une copie perdue
        s.copier.command = ["wl-copy", text];
        s.copier.running = true;
    }
    property Process copier: Process {
        command: ["wl-copy", ""]
        onExited: function (code) {
            s.say(code === 0 ? s.sumi.t("こぴーしたよ。きったで じぶんで はってね", "Copié — collez-le vous-même dans kitty.")
                             : s.sumi.t("こぴー できなかった", "Copie impossible (wl-copy).") + " (" + code + ")");
        }
    }

    // fermeture : le modèle est déchargé et la conversation disparaît
    function shutdown() {
        s.clock.stop();
        s._abort();
        s.api.call("POST", "/api/shutdown", {});
    }

    // découpe ``` : [{code, body, open}]
    function segments(t) {
        var out = [], i = 0;
        if (!t)
            return out;
        while (i < t.length) {
            var a = t.indexOf("```", i);
            if (a < 0) { out.push({ "code": false, "body": t.substring(i) }); break; }
            if (a > i)
                out.push({ "code": false, "body": t.substring(i, a) });
            var e = t.indexOf("```", a + 3);
            var body = (e < 0 ? t.substring(a + 3) : t.substring(a + 3, e)).replace(/^[a-zA-Z0-9_+.-]*\r?\n/, "");
            out.push({ "code": true, "body": body.replace(/\s+$/, ""), "open": e < 0 });
            if (e < 0)
                break;
            i = e + 3;
        }
        return out;
    }
}
