// Music.qml — singleton : état du lecteur + spectre cava (brief v1b).
//
// Règles :
//   - un widget Média ne fait AUCUN XMLHttpRequest : il lit Music (brief §2) ;
//   - TOUT poll est refcounté par consommateur visible (même modèle que
//     Env.want) : `wantStatus` (/api/music/status, 1 s), `wantSources`
//     (/api/music/sources, 5 s), `wantViz` (/api/viz, 60 ms). Chaque widget
//     s'enregistre quand il AFFICHE la donnée et se désenregistre quand il la
//     cache ou disparaît. Zéro consommateur = aucun timer, aucune requête ;
//   - un timer ne tourne que si ≥ 1 consommateur ET Surface.visible ;
//   - premier consommateur (ou retour de la surface) = lecture immédiate :
//     triggeredOnStart au passage de `running` à true, sans second appel ;
//   - le registre de surfaces vit dans Surface.qml (singleton neutre) : ni
//     Env ni Theme ne lisent plus Music, donc Music n'est instancié que par
//     un widget qui le lit réellement.
pragma Singleton
import QtQuick
import Quickshell
import Sasquatch.Widgets 1.0

QtObject {
    id: music

    // ── État brut du serveur ──────────────────────────────────────────────
    property var status: ({})
    property var vizVals: []
    property var sources: []
    property string pinned: ""
    property string lastError: ""
    property int statusPolls: 0
    property int vizPolls: 0
    property int sourcesPolls: 0

    // ── État dérivé (ce que lisent les widgets) ───────────────────────────
    readonly property string source: (music.status && typeof music.status.source === "string")
                                      ? music.status.source : "none"
    readonly property string player: (music.status && typeof music.status.player === "string")
                                      ? music.status.player : ""
    readonly property bool playing: !!(music.status && music.status.playing === true)
    readonly property bool paused: !!(music.status && music.status.paused === true)
    readonly property string title: (music.status && typeof music.status.title === "string")
                                    ? music.status.title : ""
    readonly property string artist: (music.status && typeof music.status.artist === "string")
                                     ? music.status.artist : ""
    readonly property string album: (music.status && typeof music.status.album === "string")
                                    ? music.status.album : ""
    readonly property bool hasTrack: music.title.length > 0
    readonly property real elapsed: (music.status && typeof music.status.elapsed === "number")
                                    ? music.status.elapsed : 0
    readonly property real duration: (music.status && typeof music.status.duration === "number")
                                     ? music.status.duration : 0
    readonly property real progress: {
        if (music.duration <= 0)
            return 0;
        return Math.max(0, Math.min(1, music.elapsed / music.duration));
    }

    // Pochette : le serveur renvoie déjà un chemin relatif (/albumart?...).
    readonly property string artPath: (music.status && typeof music.status.art === "string")
                                      ? music.status.art : ""
    readonly property string artUrl: (music.artPath.length === 0) ? ""
                                     : (music.artPath.charAt(0) === "/" ? Api.base + music.artPath
                                                                        : music.artPath)

    // ── Vocabulaire : jamais « MPRIS » / « Pulse » à l'écran (spec copy §1)
    // Un lecteur se nomme par ce que l'utilisateur voit : « Brave », « MPD »,
    // « Audio système ». `kind` vient du serveur, `detail` porte le nom brut.
    function prettyName(s) {
        var t = ("" + (s || "")).replace(/\.desktop$/i, "").replace(/[._-]+/g, " ").trim();
        if (t.length === 0)
            return "";
        return t.charAt(0).toUpperCase() + t.slice(1);
    }

    function readerLabel(kind, detail) {
        switch (kind) {
        case "mpris":
            var n = music.prettyName(detail);
            return n.length > 0 ? n : "Lecteur";
        case "mpd":
            return "MPD";
        case "pulse":
            return "Audio système";
        case "web":
            return "Navigateur";
        }
        return "Aucun lecteur";
    }

    // État d'une source en français, jamais `playing` / `idle`.
    function stateLabel(state) {
        switch ("" + state) {
        case "playing":
            return "en lecture";
        case "paused":
            return "en pause";
        case "idle":
            return "prêt";
        case "stopped":
            return "arrêté";
        }
        return "";
    }

    // Nom du lecteur actif (pilule du widget média).
    readonly property string sourceLabel: music.readerLabel(music.source, music.player)
    readonly property string sourceDetail: (music.player.length > 0) ? music.prettyName(music.player)
                                                                   : music.sourceLabel

    // Menu de choix des sources : noms humains + état, « Auto » en tête.
    readonly property var sourceChoices: {
        var out = [];
        var list = music.sources || [];
        for (var i = 0; i < list.length; ++i) {
            var s = list[i];
            if (!s)
                continue;
            var label = music.readerLabel(s.kind, s.detail);
            var st = music.stateLabel(s.state);
            out.push({ name: "" + s.name, label: label,
                       detail: st.length > 0 ? st : "" });
        }
        return out;
    }

    function clock(seconds) {
        var s = Math.max(0, Math.floor(seconds || 0));
        var m = Math.floor(s / 60);
        var r = s % 60;
        return m + ":" + (r < 10 ? "0" : "") + r;
    }

    // ── Consommateurs : comptage de références par topic ──────────────────
    // Clé = identité stable du widget (instanceId + rôle). Les trois `want*`
    // sont idempotents : un widget peut les appeler à chaque changement de
    // visibilité. Topics : viz (cava), status (titre, état, progression),
    // sources (menu de choix du lecteur).
    property var vizKeys: ({})
    property var statusKeys: ({})
    property var sourcesKeys: ({})
    property int vizRefs: 0
    property int statusRefs: 0
    property int sourcesRefs: 0

    // Alias en lecture seule de l'ancien registre (la vérité est Surface).
    readonly property bool surfaceVisible: Surface.visible
    readonly property bool vizActive: music.vizRefs > 0 && Surface.visible
    readonly property bool statusActive: music.statusRefs > 0 && Surface.visible
    readonly property bool sourcesActive: music.sourcesRefs > 0 && Surface.visible

    // Journal de vérification : SASQUATCH_MUSIC_DEBUG=1, lu avec `qs log`.
    readonly property bool debug: Quickshell.env("SASQUATCH_MUSIC_DEBUG") === "1"

    function _count(map) {
        var n = 0;
        for (var k in map)
            n += 1;
        return n;
    }

    function _want(topic, key, on) {
        var prop = topic + "Keys";
        var m = music[prop];
        var k = "" + key;
        if (k.length === 0 || k.charAt(0) === ":" || k.charAt(0) === "/")
            return; // clé sans instanceId : jamais de ref fantôme
        if (!!on === (m[k] === true))
            return;
        var copy = {};
        for (var a in m) {
            if (a !== k)
                copy[a] = m[a];
        }
        if (on)
            copy[k] = true;
        music[prop] = copy;
        music[topic + "Refs"] = music._count(copy);
        if (music.debug)
            console.log("music: want", topic, k, on ? "+" : "-", "refs =", music[topic + "Refs"]);
    }

    function wantViz(key, on) {
        music._want("viz", key, on);
    }

    function wantStatus(key, on) {
        music._want("status", key, on);
    }

    function wantSources(key, on) {
        music._want("sources", key, on);
    }

    // Compat : l'ancien appel d'un hôte est transmis au registre neutre.
    function setSurface(key, on) {
        Surface.set(key, on);
    }

    // ── Sondes ────────────────────────────────────────────────────────────
    function pollStatus() {
        if (music.debug)
            console.log("music: poll status");
        Api.get("/api/music/status", function (d) {
            music.statusPolls += 1;
            if (d && typeof d === "object" && typeof d.source === "string") {
                music.status = d;
                music.lastError = "";
            } else {
                music.lastError = "status indisponible — état précédent conservé";
            }
        });
    }

    // Silence prolongé (~3 s) : le même flux passe de 60 ms à 500 ms.
    property int _quietFrames: 0
    readonly property bool vizQuiet: music._quietFrames > 50

    function pollViz() {
        Api.get("/api/viz", function (d) {
            music.vizPolls += 1;
            if (!d || !Array.isArray(d.vals))
                return;
            var loud = d.vals.some(function (v) { return v > 0.02; });
            music._quietFrames = loud ? 0 : music._quietFrames + 1;
            if (loud || !music.vizQuiet)
                music.vizVals = d.vals;
        });
    }

    function refreshSources() {
        if (music.debug)
            console.log("music: poll sources");
        Api.get("/api/music/sources", function (d) {
            music.sourcesPolls += 1;
            if (d && Array.isArray(d.sources)) {
                music.sources = d.sources;
                music.pinned = (typeof d.pinned === "string") ? d.pinned : "";
            }
        });
    }

    // Épinglage : "" = retour à l'auto (le serveur persiste dans
    // ~/.config/cc/music.json et active_source() le respecte).
    function pinSource(name) {
        Api.post("/api/music/source", { name: "" + name }, function (d) {
            if (!d || d.ok !== true) {
                music.lastError = (d && d.error) ? d.error : "épinglage refusé";
                return;
            }
            music.pinned = (typeof d.pinned === "string") ? d.pinned : "";
            if (Array.isArray(d.sources))
                music.sources = d.sources;
            music.lastError = "";
            if (music.statusActive)
                music.pollStatus();
        });
    }

    // ── Transport (le widget appelle Music, jamais XHR — brief §2) ────────
    function toggle() {
        Api.post("/api/music/toggle", {}, function () {
            music.actionTimer.restart();
        });
    }

    function next() {
        Api.post("/api/music/next", {}, function () {
            music.actionTimer.restart();
        });
    }

    function prev() {
        Api.post("/api/music/prev", {}, function () {
            music.actionTimer.restart();
        });
    }

    // ── Timers ────────────────────────────────────────────────────────────
    // 1 s : le statut, seulement si un consommateur le montre et que la
    // surface est vue. Le passage à running=true lit tout de suite.
    property Timer statusTimer: Timer {
        interval: 1000
        repeat: true
        running: music.statusActive
        triggeredOnStart: true
        onTriggered: music.pollStatus()
    }

    // 60 ms : le spectre, uniquement si un cava est visible.
    property Timer vizTimer: Timer {
        interval: music.vizQuiet ? 500 : 60
        repeat: true
        running: music.vizActive
        onTriggered: music.pollViz()
    }

    // Riposte d'un transport : le serveur renvoie l'état, relu juste après
    // (seulement si le statut est affiché : sinon personne ne le lit).
    property Timer actionTimer: Timer {
        interval: 250
        repeat: false
        onTriggered: {
            if (music.statusActive)
                music.pollStatus();
        }
    }

    // Liste des sources (menu) : rafraîchie lentement, elle bouge peu.
    property Timer sourcesTimer: Timer {
        interval: 5000
        repeat: true
        running: music.sourcesActive
        triggeredOnStart: true
        onTriggered: music.refreshSources()
    }
}
