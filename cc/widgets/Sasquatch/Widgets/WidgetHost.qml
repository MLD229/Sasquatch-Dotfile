// WidgetHost.qml — hôte générique (brief §1/§5).
//
// Rôle : lire widgets.json, garder les instances de SON hôte (`cc`, `background`,
// `bar`, `subpage`), et les placer via WidgetCanvas (grille ou libre).
// Un seul hôte sait lire le fichier : les widgets, eux, ne connaissent rien.
//
// Relecture : FileView + watchChanges (un `os.replace` change l'inode → on
// relit le fichier, on ne garde aucun handle), débat 150 ms, et une `revision`
// identique est ignorée (brief §5).
import QtQuick
import Sasquatch.Widgets 1.0

Item {
    id: hostRoot

    property string host: "cc"
    property bool editing: false
    readonly property string layout: (hostRoot.host === "cc") ? "grid" : "free"

    property var instances: []
    property int revision: -1
    property bool ready: false
    readonly property string lastError: WidgetStore.lastError
    signal instanceActivated(string id)

    // Le fichier est lu par WidgetStore ; l'hôte ne garde que SES instances.
    function adopt() {
        var parsed = WidgetStore.doc;
        if (WidgetStore.revision < 0)
            return;
        var rev = (typeof parsed.revision === "number") ? parsed.revision : 0;
        if (rev === hostRoot.revision)
            return;
        var kept = [];
        for (var i = 0; i < parsed.instances.length; ++i) {
            var it = parsed.instances[i];
            if (!it || typeof it.id !== "string" || typeof it.type !== "string")
                continue;
            if (it.host !== hostRoot.host)
                continue;
            // Pas de filtre « composant livré » ici : le registre se charge en
            // asynchrone, l'ordre n'est pas garanti. Un widget déclaré mais non
            // livré (media en v1a) a simplement une URL de composant vide :
            // WidgetCanvas ne charge alors rien (Loader.source = "").
            kept.push(it);
        }
        hostRoot.revision = rev;
        hostRoot.instances = kept;
        hostRoot.ready = true;
        // Trace de relecture : prouve dans le journal qu'une instance ajoutée
        // est prise en compte SANS redémarrer l'hôte (brief bugs §1.4).
        console.log("widgets:", hostRoot.host, "révision", rev, "instances", kept.length);
    }

    // Écriture : jamais dans le fichier, toujours un POST (brief §4).
    function op(obj, cb) {
        Api.post("/api/widgets", obj, function (d) {
            if (!d || d.ok !== true)
                console.warn("widgets:", d ? d.error : "pas de réponse");
            if (cb)
                cb(d);
        });
    }

    // Taille réelle de la surface : le serveur s'en sert pour borner le
    // placement libre (x + w/écran <= 1) et la cascade d'ajout.
    readonly property var screenSize: ({ w: Math.round(canvas.width),
                                         h: Math.round(canvas.height) })

    function add(type, variant, geo) {
        var req = { op: "add", type: type, host: hostRoot.host, variant: variant, geo: geo };
        if (hostRoot.layout !== "grid")
            req.screen = hostRoot.screenSize;
        hostRoot.op(req);
    }

    function removeInstance(id) {
        hostRoot.op({ op: "rm", id: id });
    }

    WidgetCanvas {
        id: canvas
        anchors.fill: parent
        host: hostRoot.host
        layout: hostRoot.layout
        editing: hostRoot.editing
        instances: hostRoot.instances
        onInstanceActivated: function (id) { hostRoot.instanceActivated(id) }
    }

    readonly property int instanceCount: hostRoot.instances.length
    // Union des zones qui captent la souris (brief bugs §1.6) : lue par
    // BackgroundMask, recalculée à chaque changement d'instance, d'édition ou
    // de taille de surface.
    readonly property var maskRects: canvas.inputRects
    // Hauteur naturelle du contenu (hôte grid) : le conteneur s'y ajuste.
    readonly property real contentHeight: (hostRoot.layout === "grid") ? canvas.contentHeight : 0

    Connections {
        target: WidgetStore
        function onRevisionChanged() { hostRoot.adopt() }
    }
    Component.onCompleted: hostRoot.adopt()
}
