// Backend.qml — singleton : SEUL point d'entrée HTTP de la barre (CC 8765).
//
// Brief §5 : un timer unique (~2 s) alimente tous les modules. Aucun module
// n'ouvre de requête ni de timer : il lit les propriétés de ce singleton.
// Une sonde ne tourne que si un consommateur existe (module présent dans une
// barre activée, ou popup ouverte) ; une seule requête GET en vol par route.
// Brief §10.11 : les routes sont GET ou POST, lues dans cc/server.py :
//   GET  /api/stats              → ram{used,total,pct}, net{up,down,iface} (Ko/s)
//   GET  /api/system/volume      → {volume, muted}          (PLAT, pas imbriqué)
//   POST /api/system/volume      {"v": 0-100} ou {"mute": bool}
//   GET  /api/system/brightness  → {brightness}
//   POST /api/system/brightness  {"v": 0-100}
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: be

    // Token par installation (sécurité serveurs locaux) : lu via FileView
    // (inotify, aucun Timer/poll), envoyé en X-Sasquatch-Token sur chaque XHR.
    property FileView _tokenFile: FileView {
        path: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state"))
              + "/sasquatch/token"
        blockLoading: true
        watchChanges: true
        onFileChanged: reload()
    }
    function _sasquatchToken() {
        try { return String(_tokenFile.text() || "").trim(); } catch (e) { return ""; }
    }

    readonly property string apiBase: "http://127.0.0.1:8765"

    // ── État exposé ───────────────────────────────────────────────────────
    property var stats: ({})
    property var volume: ({ volume: 0, muted: false })
    property int brightness: -1
    property bool ttlOk: false            // au moins une réponse /api/stats reçue
    property bool volOk: false
    property bool brightOk: false
    property bool dnd: false
    property string lastError: ""
    property var netHistory: []           // dernier débit descendant (Ko/s)

    readonly property real netUp: be.stats && be.stats.net ? (be.stats.net.up || 0) : -1
    readonly property real netDown: be.stats && be.stats.net ? (be.stats.net.down || 0) : -1
    readonly property string netIface: be.stats && be.stats.net ? (be.stats.net.iface || "") : ""
    readonly property real ramPct: be.stats && be.stats.ram ? (be.stats.ram.pct || 0) : -1
    readonly property int volPct: be.volume ? (be.volume.volume || 0) : 0
    readonly property bool muted: be.volume ? !!be.volume.muted : false
    readonly property bool online: be.netIface.length > 0

    // ── HTTP ──────────────────────────────────────────────────────────────
    // Au-delà de staleMs, la requête en vol est abandonnée : la garde ne peut
    // pas rester bloquée si xhr.timeout n'est pas honoré par le moteur QML.
    readonly property int staleMs: 8000
    property var _inflight: ({})
    property int _seq: 0

    function get(path, cb) {
        var now = Date.now();
        var prev = be._inflight[path];
        if (prev) {
            if (Math.abs(now - prev.at) < be.staleMs)
                return;
            delete be._inflight[path];
            prev.xhr.abort();
        }
        var xhr = new XMLHttpRequest();
        var seq = ++be._seq;
        be._inflight[path] = { xhr: xhr, at: now, seq: seq };
        xhr.timeout = 3000;
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            var cur = be._inflight[path];
            if (!cur || cur.seq !== seq)
                return;            // requête abandonnée
            delete be._inflight[path];
            if (xhr.status < 200 || xhr.status >= 300) {
                if (cb) cb(null);
                return;
            }
            var d = null;
            try {
                d = JSON.parse(xhr.responseText);
            } catch (e) {
                d = null;
            }
            if (cb) cb(d);
        };
        xhr.open("GET", be.apiBase + path);
        var _tok = be._sasquatchToken();
        if (_tok.length > 0) xhr.setRequestHeader("X-Sasquatch-Token", _tok);
        xhr.send(null);
    }

    // Dernière requête POST par route : un drag de slider en émet beaucoup,
    // et une réponse ancienne arrivée après une récente ne doit pas faire
    // revenir l'affichage en arrière. Le statut HTTP compte : un 403/500
    // n'est pas un succès, cb reçoit null et l'appelant resynchronise.
    property var _postSeq: ({})

    function post(path, body, cb) {
        var xhr = new XMLHttpRequest();
        var seq = (be._postSeq[path] || 0) + 1;
        be._postSeq[path] = seq;
        xhr.timeout = 3000;
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            if (be._postSeq[path] !== seq)
                return;            // une requête plus récente a pris le relais
            if (xhr.status < 200 || xhr.status >= 300) {
                if (cb) cb(null);
                return;
            }
            var d = null;
            try {
                d = JSON.parse(xhr.responseText);
            } catch (e) {
                d = null;
            }
            if (cb) cb(d);
        };
        xhr.open("POST", be.apiBase + path);
        var _tok = be._sasquatchToken();
        if (_tok.length > 0) xhr.setRequestHeader("X-Sasquatch-Token", _tok);
        xhr.setRequestHeader("Content-Type", "application/json");
        xhr.send(JSON.stringify(body || {}));
    }

    // ── Sondes ────────────────────────────────────────────────────────────
    function pollStats() {
        be.get("/api/stats", function (d) {
            if (!d) {
                be.ttlOk = false;
                be.lastError = "stats indisponibles";
                return;
            }
            be.ttlOk = true;
            be.stats = d;
            var h = be.netHistory.slice(0);
            h.push(be.netDown);
            while (h.length > 40)
                h.shift();
            be.netHistory = h;
            be.lastError = "";
        });
    }

    function pollVolume() {
        be.get("/api/system/volume", function (d) {
            if (!d || typeof d.volume !== "number") {
                be.volOk = false;
                return;
            }
            be.volOk = true;
            be.volume = d;
        });
    }

    function pollBrightness() {
        be.get("/api/system/brightness", function (d) {
            if (!d || typeof d.brightness !== "number") {
                be.brightOk = false;
                return;
            }
            be.brightOk = true;
            be.brightness = d.brightness;
        });
    }

    // DND : mako est le serveur de notifications de la session (le QML ne
    // déclare PAS de NotificationServer : deux démons se disputeraient
    // org.freedesktop.Notifications). On lit donc l'état avec makoctl.
    property Process dndProc: Process {
        command: ["makoctl", "mode"]
        stdout: StdioCollector {
            onStreamFinished: {
                var txt = this.text || "";
                be.dnd = txt.indexOf("do-not-disturb") >= 0;
            }
        }
    }
    function pollDnd() {
        if (!be.dndProc.running)
            be.dndProc.running = true;
    }
    function toggleDnd() {
        // POST-équivalent local : makoctl mode -t inverse le mode.
        be.dndProc2.running = true;
    }
    property Process dndProc2: Process {
        command: ["makoctl", "mode", "-t", "do-not-disturb"]
        onRunningChanged: if (!running) be.pollDnd()
    }

    // ── Actions ───────────────────────────────────────────────────────────
    function setVolume(v) {
        var val = Math.max(0, Math.min(100, Math.round(v)));
        be.volume = ({ volume: val, muted: be.muted });
        be.post("/api/system/volume", { v: val }, function (d) {
            if (d && typeof d.volume === "number")
                be.volume = d;
            else
                be.pollVolume();   // échec : l'optimiste ne doit pas rester
        });
    }
    function nudgeVolume(delta) {
        be.setVolume(be.volPct + delta);
    }
    function toggleMute() {
        var m = !be.muted;
        be.volume = ({ volume: be.volPct, muted: m });
        be.post("/api/system/volume", { mute: m }, function (d) {
            if (d && typeof d.volume === "number")
                be.volume = d;
            else
                be.pollVolume();
        });
    }
    function setBrightness(v) {
        var val = Math.max(0, Math.min(100, Math.round(v)));
        be.brightness = val;
        be.post("/api/system/brightness", { v: val }, function (d) {
            if (d && typeof d.brightness === "number")
                be.brightness = d.brightness;
            else
                be.pollBrightness();
        });
    }

    // ── Consommateurs ─────────────────────────────────────────────────────
    function _has(name) {
        return Config.modules.indexOf(name) >= 0;
    }
    readonly property bool needStats:
        (Config.enabled && (be._has("netRate") || be._has("quickToggles")))
        || Ui.popup === "network"
    readonly property bool needVolume:
        (Config.enabled && (be._has("volume") || be._has("quickToggles")))
        || Ui.popup === "volume"
    readonly property bool needDnd:
        (Config.enabled && be._has("quickToggles")) || Ui.popup === "notifications"

    // Lecture immédiate quand un besoin apparaît (bar.json rechargé à chaud).
    onNeedStatsChanged: if (be.needStats) be.pollStats()
    onNeedVolumeChanged: if (be.needVolume) be.pollVolume()
    onNeedDndChanged: if (be.needDnd) be.pollDnd()

    // ── Timer unique (brief §5 / §10.10) ──────────────────────────────────
    // Arrêté sans consommateur. La luminosité n'est lue qu'à la demande.
    property int tickCount: 0
    property Timer tick: Timer {
        interval: 2000
        repeat: true
        running: be.needStats || be.needVolume || be.needDnd
        triggeredOnStart: true
        onTriggered: {
            if (be.needStats)
                be.pollStats();
            if (be.needVolume)
                be.pollVolume();
            if (be.needDnd && be.tickCount % 5 === 0)   // 10 s
                be.pollDnd();
            be.tickCount += 1;
        }
    }
}
