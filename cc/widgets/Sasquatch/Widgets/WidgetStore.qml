// WidgetStore — widgets.json lu UNE fois par processus. L'hôte et la page
// widget lisent ici ; toute écriture passe par le serveur puis est relue.
// Aucune copie optimiste : si le serveur refuse, l'écran ne bouge pas.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Sasquatch.Widgets 1.0

QtObject {
    id: store

    readonly property url path: Qt.resolvedUrl("../../../widgets.json")
    property var doc: ({ instances: [] })
    property int revision: -1
    property string lastError: ""       // lecture du fichier
    property string writeError: ""      // dernier refus du serveur
    readonly property var instances: store.doc.instances
    // Types qui ont une page au clic (une ligne à ajouter par type livré).
    readonly property var pageTypes: ["clock", "battery", "weather", "media", "volume", "playlist", "ring",
        "wave", "apps", "calendar", "connectivity", "notes", "notifications", "resources", "tasks",
        "toggles", "workspaces"]
    function title(type) {
        var n = { clock: ["とけい", "Horloge"], battery: ["でんち", "Batterie"], weather: ["てんき", "Météo"],
                  media: ["おんがく", "Musique"], volume: ["おと", "Son"], playlist: ["ぷれいりすと", "Liste de lecture"],
                  ring: ["えんそう", "Anneau"], wave: ["ふでなみ", "ふでなみ"], apps: ["あぷり", "Applications"],
                  calendar: ["かれんだー", "Agenda"], connectivity: ["つながり", "Connectivité"], notes: ["めも", "Notes"],
                  notifications: ["おしらせ", "Notifications"], resources: ["りそーす", "Ressources"],
                  tasks: ["やること", "Tâches"], toggles: ["すいっち", "Bascules"],
                  workspaces: ["わーくすぺーす", "Espaces de travail"] }[type];
        return n ? Lang.t(n[0], n[1]) : type;
    }

    function byId(id) {
        var list = store.instances;
        for (var i = 0; i < list.length; ++i)
            if (list[i].id === id) return list[i];
        return null;
    }
    function ofType(type) {
        return store.instances.filter(function (i) { return i.type === type; });
    }

    function apply(txt) {
        var d = null;
        try {
            d = JSON.parse(txt);
        } catch (e) {
            store.lastError = "widgets.json invalide (" + e.message + ")";
            return;
        }
        if (!d || !Array.isArray(d.instances)) {
            store.lastError = "widgets.json sans tableau `instances`";
            return;
        }
        store.lastError = "";
        var rev = (typeof d.revision === "number") ? d.revision : 0;
        if (rev === store.revision)
            return;
        store.doc = d;
        store.revision = rev;
        console.log("widgets: magasin révision", rev, "instances", d.instances.length);
    }

    function write(op) {
        Api.post("/api/widgets", op, function (d) {
            store.writeError = (d && d.ok === true) ? ""
                             : ((d && d.error) || Api.lastReason || "pas de réponse du serveur");
            store.file.reload();
        });
    }
    function setOption(id, key, value) { store.write({ op: "option", id: id, key: key, value: value }); }
    function setCommon(key, value) { store.write({ op: "common", key: key, value: value }); }
    function setLocal(id, key, value) {
        var style = {};
        style[key] = value;
        store.write({ op: "style", id: id, style: style });
    }
    function inherit(id) { store.write({ op: "inherit", id: id }); }

    property Timer debounce: Timer {
        interval: 150
        onTriggered: store.file.reload()
    }
    // Filet déjà présent dans WidgetHost (os.replace change l'inode), déplacé
    // ici : UN seul par processus au lieu d'un par hôte, et arrêté quand
    // aucune surface n'est visible.
    property Timer safety: Timer {
        interval: 1500
        repeat: true
        running: Surface.visible
        triggeredOnStart: true
        onTriggered: store.file.reload()
    }
    property FileView file: FileView {
        path: store.path
        watchChanges: true
        blockLoading: true
        printErrors: true
        onFileChanged: store.debounce.restart()
        onTextChanged: store.apply(store.file.text())
        onLoaded: store.apply(store.file.text())
    }
}
