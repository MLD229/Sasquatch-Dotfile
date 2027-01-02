// Store — état et actions de la sidebar droite. Aucun rendu ici.
// UN ordonnanceur remplace les quatre polls : la cadence suit ce qui est
// visible (500 ms seulement quand un chrono ou minuteur affiché tourne).
import QtQuick

QtObject {
    id: s

    required property var sumi
    required property var api
    property string tab: "todo"          // todo | time | system | clip
    property string timeTab: "chrono"
    property bool showDone: false

    property bool serverOk: true
    property string lastError: ""
    property date now: new Date()
    property var st: ({})
    property var todo: []
    property var counts: ({ total: 0, remaining: 0, done: 0 })
    property var alarms: []
    property var modes: ({})
    property var envTools: ({})
    property int kelvin: 4000
    property int volume: 0
    property int brightness: 0
    property var player: ({})
    property var clips: []
    property string clipError: ""
    property int lastEventId: 0
    property string flashMsg: ""
    property bool flash: false

    readonly property bool chronoRunning: !!(s.st.stopwatch && s.st.stopwatch.running)
    readonly property bool timerRunning: !!(s.st.timer && s.st.timer.running)
    readonly property int period: (s.tab === "time" && (s.chronoRunning || s.timerRunning)) ? 500
                                  : s.timerRunning ? 1000 : 2000

    property var _stamp: ({})
    function due(key, ms) {
        var t = Date.now();
        if (t - (s._stamp[key] || 0) < ms - 50)
            return false;
        s._stamp[key] = t;
        return true;
    }
    function tick() {
        s.now = new Date();
        s.refreshState();
        if (s.due("palette", 10000)) s.refreshPalette();
        if (s.due("env", 10000)) s.refreshEnv();
        if (s.tab === "system" && s.due("player", 4000)) s.refreshPlayer();
        if (s.tab === "clip" && s.due("clips", 4000)) s.refreshClips();
    }
    function start() { s.tick(); s.clock.start(); }
    onTabChanged: {                      // l'onglet ouvert se remplit aussitôt
        s._stamp.player = 0;
        s._stamp.clips = 0;
        if (s.clock.running) s.tick();
    }
    property Timer clock: Timer {
        interval: s.period
        repeat: true
        onTriggered: s.tick()
    }

    // ── lectures ──
    function get(path, cb) {
        s.api.call("GET", path, null, function (d, status) { cb(status >= 200 && status < 300 ? d : null); });
    }
    function refreshPalette() { s.get("/api/palette", function (p) { s.sumi.apply(p); }); }
    function refreshEnv() { s.get("/api/env", function (e) { if (e) s.envTools = e; }); }
    function refreshPlayer() { s.get("/api/player", function (p) { s.player = p || ({}); }); }
    function refreshClips() {
        s.get("/api/clipboard", function (c) {
            s.clips = (c && c.items) ? c.items : [];
            s.clipError = !c ? "server" : (c.ok === false ? String(c.error || "") : "");
        });
    }
    function refreshState() {
        s.get("/api/state?since=" + s.lastEventId, function (d) {
            if (!d) { s.serverOk = false; return; }
            s.applyState(d);
        });
    }
    function applyState(d) {
        s.serverOk = true;
        s.st = d;
        s.todo = d.todo || [];
        s.counts = d.counts || { total: 0, remaining: 0, done: 0 };
        s.alarms = d.alarms || [];
        s.modes = d.modes || {};
        if (d.modes && d.modes.kelvin && !s.kelvinDebounce.running)
            s.kelvin = d.modes.kelvin;
        if (d.volume && typeof d.volume.volume === "number")
            s.volume = d.volume.volume;
        if (d.brightness && typeof d.brightness.brightness === "number")
            s.brightness = d.brightness.brightness;
        var evs = d.events || [];
        for (var i = 0; i < evs.length; i++) {
            if (evs[i].id > s.lastEventId) {
                s.lastEventId = evs[i].id;
                s.flashMsg = (evs[i].kind === "alarm" ? "⏰ " : "⏱ ")
                             + (evs[i].label || s.sumi.t("じかんだよ", "temps écoulé"));
                s.flash = true;
                s.flashTimer.restart();
            }
        }
    }
    property Timer flashTimer: Timer { interval: 6000; onTriggered: s.flash = false }

    // ── actions ──
    function post(path, body) {
        s.api.call("POST", path, body || {}, function (res) {
            if (res && res.ok === false && res.error)
                s.lastError = res.error;
            else if (res && res.ok)
                s.lastError = "";
            s.refreshState();
        });
    }
    function addTodo(text) {
        var t = text.trim();
        if (t !== "") s.post("/api/todo", { action: "add", text: t });
    }
    function todoAct(action, id) { s.post("/api/todo", { action: action, id: id }); }
    function clearDone() { s.post("/api/todo", { action: "clear_done" }); }

    function modeAvailable(m) {
        var t = s.envTools;
        if (m === "bluesun") return !!t.hyprsunset;
        if (m === "dnd") return !!t.makoctl;
        if (m === "lite" || m === "gaming") return !!t.hyprland;
        return true;
    }
    function modeHint(m) {
        if (s.modeAvailable(m)) return "";
        if (m === "bluesun") return s.sumi.t("hyprsunset が ないよ — sudo pacman -S hyprsunset", "hyprsunset absent — sudo pacman -S hyprsunset");
        if (m === "dnd") return s.sumi.t("mako が ないよ", "mako absent");
        return s.sumi.t("Hyprland が こたえない", "session Hyprland injoignable");
    }
    function modeOn(m) { return !!s.modes[m] || (m === "bluesun" && !!s.envTools.hyprsunset_running); }
    function toggleMode(m) {
        if (!s.modeAvailable(m)) { s.lastError = s.modeHint(m); return; }
        s.post("/api/modes", { mode: m, on: !s.modeOn(m), kelvin: s.kelvin });
    }
    function setKelvin(v) { s.kelvin = Math.round(v / 50) * 50; s.kelvinDebounce.restart(); }
    property Timer kelvinDebounce: Timer {
        interval: 300
        onTriggered: if (s.modes.bluesun) s.post("/api/modes", { mode: "bluesun", on: true, kelvin: s.kelvin })
    }
    function setLevel(target, v) {
        var n = Math.round(v);
        if (target === "volume") s.volume = n; else s.brightness = n;
        s.post("/api/system", { target: target, value: n });
    }
    function media(action) { s.post("/api/media", { action: action }); }
    function action(name, extra) {
        var body = { name: name };
        if (extra !== undefined) body.id = extra;
        s.post("/api/action", body);
        if (name === "wallpaper_next")   // nouvelle palette dans ~2 s
            s._stamp.palette = Date.now() - 8000;
    }
    function stopwatch(a) { s.post("/api/stopwatch", { action: a }); }
    function timer(a, minutes) {
        var body = { action: a };
        if (a === "start" && minutes > 0) body.seconds = minutes * 60;
        s.post("/api/timer", body);
    }
    function startPreset(minutes) { s.post("/api/timer", { action: "start", seconds: minutes * 60 }); }
    function addAlarm(h, m) {
        if (isNaN(h) || isNaN(m) || h < 0 || h > 23 || m < 0 || m > 59)
            return false;
        s.post("/api/alarm", { action: "add", hhmm: (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m });
        return true;
    }
    function delAlarm(id) { s.post("/api/alarm", { action: "del", id: id }); }
}
