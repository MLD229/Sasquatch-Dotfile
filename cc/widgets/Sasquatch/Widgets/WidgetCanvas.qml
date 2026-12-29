// WidgetCanvas.qml — placement des widgets dans un hôte.
//
// Deux géométries (brief §4/§5) :
//   grid : hôte `cc` — 12 colonnes, ligne 96 px, écart 14 ; geo = {col,row,w,h}
//   free : hôte `background` — geo.x/geo.y en FRACTIONS 0..1 (robuste au
//          changement de résolution), geo.w/geo.h en px, bornés au canvas
//   slot : hôte `bar|subpage` — geo.slot (ordre entier)
//
// Le QML ne réécrit JAMAIS widgets.json : drag/resize postent une seule
// opération au relâchement (move / resize) sur POST /api/widgets. L'hôte
// relit ensuite le fichier (FileView) : la vérité reste le fichier du serveur.
import QtQuick
import Sasquatch.Widgets 1.0

Item {
    id: canvas

    property string host: "cc"
    property string layout: "grid"
    property bool editing: false
    property var instances: []

    // ── Instances RÉELLEMENT dessinables (anti « widget fantôme ») ─────────
    // Un type absent du registre, ou dont le fichier composant n'est pas livré,
    // n'est JAMAIS dessiné : c'était jusqu'ici un rectangle d'attente permanent
    // (« des widgets inexistants sont montrés »). Le calcul est fait HORS
    // liaison (`resolveState()` lit un singleton : ses dépendances ne sont pas
    // tracées par une binding), puis rafraîchi sur les événements utiles.
    property var renderable: []
    property var loggedIds: ({})

    function refreshRenderable() {
        var out = [];
        var list = canvas.instances || [];
        var logged = canvas.loggedIds || ({});
        for (var i = 0; i < list.length; ++i) {
            var it = list[i];
            if (!it)
                continue;
            var st = WidgetRegistry.resolveState(it.type);
            if (st.ok) {
                out.push(it);
                continue;
            }
            // Une seule ligne par instance, jamais un silence : c'est la trace
            // qui explique pourquoi un widget du fichier n'est pas à l'écran.
            if (!logged[it.id]) {
                logged[it.id] = true;
                console.warn("widgets: " + canvas.host + " — instance ignorée "
                             + it.id + " (type " + it.type + ") : " + st.reason);
            }
        }
        canvas.loggedIds = logged;
        canvas.renderable = out;
        canvas.syncModel(out);
    }

    // Modèle indexé par id : une relecture met à jour les widgets existants au
    // lieu de tous les détruire et recharger (clignotement après chaque action).
    property var instById: ({})
    ListModel { id: ids }
    function syncModel(list) {
        var map = {};
        for (var i = 0; i < list.length; ++i)
            map[list[i].id] = list[i];
        for (var j = ids.count - 1; j >= 0; --j)
            if (!map[ids.get(j).wid])
                ids.remove(j);
        canvas.instById = map;
        for (var k = 0; k < list.length; ++k) {
            var at = -1;
            for (var m = k; m < ids.count; ++m)
                if (ids.get(m).wid === list[k].id) { at = m; break; }
            if (at < 0)
                ids.insert(k, { wid: list[k].id });
            else if (at !== k)
                ids.move(at, k, 1);
        }
    }

    // ── Aimantation (édition libre) : bords, marge, centre, voisins ────────
    signal geometryCommitted(string id, var before)
    signal opFailed(string message)
    property real guideX: -1
    property real guideY: -1
    readonly property real px: 1 / Math.max(0.01, canvas.scale)   // 1 px écran

    function snapAxis(pos, size, total, others) {
        var cand = [[0, 0], [24, 24], [total - size, total], [total - size - 24, total - 24],
                    [(total - size) / 2, total / 2]];
        for (var i = 0; i < others.length; ++i) {
            var a = others[i][0], b = a + others[i][1];
            cand.push([a, a], [b - size, b], [b + 12, b + 12], [a - size - 12, a - 12]);
        }
        var best = { v: pos, guide: -1 }, dist = 8 * canvas.px;
        for (var j = 0; j < cand.length; ++j) {
            var d = Math.abs(cand[j][0] - pos);
            if (d < dist && cand[j][0] >= 0 && cand[j][0] <= total - size) {
                dist = d;
                best = { v: cand[j][0], guide: cand[j][1] };
            }
        }
        return best;
    }

    function snapped(wrapper) {
        var xs = [], ys = [];
        for (var i = 0; i < canvas.renderable.length; ++i) {
            var it = canvas.renderable[i];
            if (it.id === wrapper.wid)
                continue;
            var r = canvas.rectFor(it);
            xs.push([r.x, r.w]);
            ys.push([r.y, r.h]);
        }
        return { x: canvas.snapAxis(wrapper.x, wrapper.width, canvas.width, xs),
                 y: canvas.snapAxis(wrapper.y, wrapper.height, canvas.height, ys) };
    }

    onInstancesChanged: canvas.refreshRenderable()

    Connections {
        target: WidgetRegistry
        function onAvailabilityChanged() { canvas.refreshRenderable() }
        // le registre peut arriver APRÈS les instances : on rejoue alors
        function onRevisionChanged() { canvas.refreshRenderable() }
    }

    // Studio (v1c-2) : id de l'instance sélectionnée (posé par la page) et
    // deux signaux remontés au parent — le canvas ne décide jamais du sort
    // d'une instance, il signale (la page poste).
    property string selectedId: ""
    signal instanceClicked(string id)
    signal instanceActivated(string id)    // clic d'usage → page widget
    signal instanceRemoveRequested(string id)

    // Grille CC (brief §5)
    property int columns: 12
    property real rowHeight: 96
    property real gap: Theme.spacing

    // Lignes réellement occupées (hôte grid). Sert à dimensionner le board sur
    // son contenu : une grille de 5 lignes sur un panneau plein écran laissait
    // la moitié basse vide.
    readonly property int usedRows: {
        var r = 0;
        for (var i = 0; i < canvas.renderable.length; ++i) {
            var g = canvas.renderable[i].geo || {};
            r = Math.max(r, Math.round(g.row || 0) + Math.round(g.h || 1));
        }
        return Math.max(1, r);
    }
    readonly property real contentHeight: canvas.usedRows * canvas.rowHeight
                                          + Math.max(0, canvas.usedRows - 1) * canvas.gap

    // Rectangles de widgets qui doivent CAPTER la souris (masque d'entrée du
    // fond d'écran). Correctif brief bugs §1.6/§3 : plus de plafond à 8, et
    // hors édition seuls les widgets `live` captent — les autres laissent
    // passer le clic au lieu de l'avaler. Aucun rectangle vide n'est émis.
    readonly property var inputRects: {
        var out = [];
        var list = canvas.renderable || [];
        for (var i = 0; i < list.length; ++i) {
            var inst = list[i];
            if (!inst)
                continue;
            // TOUS les widgets captent la souris : sur le fond d'écran aussi,
            // un widget doit réagir (momo : « aucun ne réagit au clic »).
            // Le masque ne couvre que les rectangles des widgets, donc le reste
            // du bureau continue de traverser.
            var r = canvas.rectFor(inst);
            if (!(r.w > 0) || !(r.h > 0))
                continue;
            out.push({ x: r.x, y: r.y, w: r.w, h: r.h });
        }
        return out;
    }

    readonly property real cellWidth: Math.max(1, (canvas.width - canvas.gap * (canvas.columns - 1)) / canvas.columns)

    // ── Bornes de placement libre (brief §4) ──────────────────────────────
    // Un widget de largeur `wPx` ne peut pas commencer plus loin que
    // 1 - wPx/canvasW : sinon x + w/canvasW > 1 et le widget sort de l'écran.
    // C'est cette fraction-là qui est PERSISTÉE au relâchement du drag : sans
    // elle, le fichier gardait 0.9 pour un widget de 420 px sur 900 px et le
    // widget « sautait » à chaque relecture (le rendu reclampe, pas le JSON).
    function freeX(fx, wPx) {
        var lim = Math.max(0, 1 - Math.max(0, wPx) / Math.max(1, canvas.width));
        var v = (typeof fx === "number" && isFinite(fx)) ? fx : 0;
        return Math.max(0, Math.min(lim, v));
    }

    function freeY(fy, hPx) {
        var lim = Math.max(0, 1 - Math.max(0, hPx) / Math.max(1, canvas.height));
        var v = (typeof fy === "number" && isFinite(fy)) ? fy : 0;
        return Math.max(0, Math.min(lim, v));
    }

    // ── Visibilité de la surface (brief v1b) ──────────────────────────────
    // Surface (singleton neutre) dit si une surface d'accueil est visible ;
    // masquer l'hôte (CC fermé, fond d'écran caché) arrête les polls
    // refcountés (Env, Theme, Music) sans instancier Music. Enregistrement par clé pour que plusieurs hôtes du même
    // processus ne s'annulent pas.
    property string surfaceKey: canvas.host
    onVisibleChanged: Surface.set(canvas.surfaceKey, canvas.visible)
    Component.onCompleted: {
        Surface.set(canvas.surfaceKey, canvas.visible)
        canvas.refreshRenderable()
    }
    Component.onDestruction: Surface.drop(canvas.surfaceKey)

    // ── Géométrie ─────────────────────────────────────────────────────────
    function cellOf(inst) {
        var g = (inst && inst.geo) ? inst.geo : ({});
        return {
            col: Math.max(0, Math.round(g.col || 0)),
            row: Math.max(0, Math.round(g.row || 0)),
            w: Math.max(1, Math.round(g.w || 4)),
            h: Math.max(1, Math.round(g.h || 2))
        };
    }

    function rectFor(inst) {
        if (canvas.layout === "grid") {
            var c = canvas.cellOf(inst);
            var cw = canvas.cellWidth;
            return {
                x: c.col * (cw + canvas.gap),
                y: c.row * (canvas.rowHeight + canvas.gap),
                w: c.w * cw + (c.w - 1) * canvas.gap,
                h: c.h * canvas.rowHeight + (c.h - 1) * canvas.gap
            };
        }
        var g = (inst && inst.geo) ? inst.geo : ({});
        var fx = (typeof g.x === "number") ? g.x : 0;
        var fy = (typeof g.y === "number") ? g.y : 0;
        var w = (typeof g.w === "number") ? g.w : 360;
        var h = (typeof g.h === "number") ? g.h : 180;
        w = Math.min(w, canvas.width);
        h = Math.min(h, canvas.height);
        // Clamp en FRACTION : x + w/canvasW <= 1 (et idem en y).
        fx = canvas.freeX(fx, w);
        fy = canvas.freeY(fy, h);
        return {
            x: fx * canvas.width,
            y: fy * canvas.height,
            w: Math.max(1, w),
            h: Math.max(1, h)
        };
    }

    // Taille réelle de la surface : le serveur en a besoin pour borner
    // `x + w/écran <= 1` sur l'hôte libre (il ne connaît pas l'écran).
    function screenOp() {
        return { w: Math.round(canvas.width), h: Math.round(canvas.height) };
    }

    // ── État de rendu par instance (vignette d'attente) ───────────────────
    // Chaque Loader déclare son statut ici : la page (Studio) et les sondes
    // savent combien d'instances sont RÉELLEMENT dessinées, sans lire l'arbre.
    //   status : 0 Null (source vide) · 1 Ready · 2 Loading · 3 Error
    property var loadStates: ({})

    function setLoadState(id, status) {
        if (typeof id !== "string" || id.length === 0)
            return;
        var m = Object.assign({}, canvas.loadStates);
        m[id] = status;
        canvas.loadStates = m;
    }

    function statusOf(id) {
        var v = canvas.loadStates[id];
        return (typeof v === "number") ? v : 0;
    }

    readonly property int readyCount: canvas.countStatus(1)
    readonly property int pendingCount: {
        // Dépend de loadStates ET de la liste : un ajout non encore chargé
        // compte, et un retrait disparaît.
        var n = 0;
        var list = canvas.renderable || [];
        var seen = canvas.loadStates || {};
        for (var i = 0; i < list.length; ++i) {
            var it = list[i];
            if (!it)
                continue;
            var s = seen[it.id];
            if (typeof s !== "number" || s !== 1)
                n += 1;
        }
        return n;
    }

    function countStatus(status) {
        var n = 0;
        var list = canvas.renderable || [];
        var seen = canvas.loadStates || {};
        for (var i = 0; i < list.length; ++i) {
            var it = list[i];
            if (it && seen[it.id] === status)
                n += 1;
        }
        return n;
    }

    // Libellé de la vignette : dit POURQUOI il n'y a rien de dessiné.
    function pendingLabel(loader, type) {
        var t = (typeof type === "string" && type.length > 0) ? type : "widget";
        if (loader.status === Loader.Error)
            return "échec de chargement · " + t;
        var src = (loader.source === undefined || loader.source === null) ? "" : ("" + loader.source);
        if (src.length === 0)
            return "composant non livré · " + t;
        return "chargement… · " + t;
    }

    function commitMove(wrapper) {
        var inst = wrapper.inst;
        if (!inst)
            return;
        if (canvas.layout !== "grid") {
            var s = canvas.snapped(wrapper);
            wrapper.x = s.x.v;
            wrapper.y = s.y.v;
        }
        var geo;
        if (canvas.layout === "grid") {
            var col = Math.round(wrapper.x / (canvas.cellWidth + canvas.gap));
            var row = Math.round(wrapper.y / (canvas.rowHeight + canvas.gap));
            geo = { col: col, row: row };
        } else {
            // Les fractions persistées respectent x + w/canvasW <= 1 : ce que
            // l'écran affiche est ce que le fichier contient (aucun saut à la
            // relecture).
            var wPx = Math.max(1, wrapper.width);
            var hPx = Math.max(1, wrapper.height);
            var fx = canvas.freeX(wrapper.x / Math.max(1, canvas.width), wPx);
            var fy = canvas.freeY(wrapper.y / Math.max(1, canvas.height), hPx);
            geo = {
                x: Math.round(fx * 10000) / 10000,
                y: Math.round(fy * 10000) / 10000
            };
        }
        var op = { op: "move", id: inst.id, geo: geo };
        if (canvas.layout !== "grid")
            op.screen = canvas.screenOp();
        canvas.post(op);
    }

    function commitResize(wrapper) {
        var inst = wrapper.inst;
        if (!inst)
            return;
        var geo;
        if (canvas.layout === "grid") {
            var gw = Math.max(1, Math.round(wrapper.width / (canvas.cellWidth + canvas.gap)));
            var gh = Math.max(1, Math.round(wrapper.height / (canvas.rowHeight + canvas.gap)));
            geo = { w: gw, h: gh };
        } else {
            geo = { w: Math.round(wrapper.width), h: Math.round(wrapper.height) };
        }
        var op = { op: "resize", id: inst.id, geo: geo };
        if (canvas.layout !== "grid")
            op.screen = canvas.screenOp();
        canvas.post(op);
    }

    signal resync()

    function post(op) {
        var cur = canvas.instById[op.id];
        var before = cur ? Object.assign({}, cur.geo) : null;
        Api.post("/api/widgets", op, function (d) {
            if (!d || d.ok !== true) {
                var why = (d && d.error) || Api.lastReason || "pas de réponse du serveur";
                console.warn("widgets: opération refusée —", why);
                canvas.resync();   // l'écran revient à ce que dit le fichier
                canvas.opFailed(op.op + " : " + why);
                return;
            }
            canvas.geometryCommitted(op.id, before);
        });
    }

    // Repères d'aimantation, visibles pendant le geste seulement.
    Rectangle {
        z: 200; visible: canvas.guideX >= 0; color: Theme.accent
        x: Math.min(canvas.guideX, canvas.width - width); width: canvas.px; height: canvas.height
    }
    Rectangle {
        z: 200; visible: canvas.guideY >= 0; color: Theme.accent
        y: Math.min(canvas.guideY, canvas.height - height); height: canvas.px; width: canvas.width
    }

    // ── Instances ─────────────────────────────────────────────────────────
    Repeater {
        model: ids

        delegate: Item {
            id: wrapper
            // Nom d'objet : diagnostic (studio-probe.qml compte les wrappers et
            // l'état des Loader pour prouver qu'une instance est RENDUE).
            objectName: "widget-wrapper"
            required property string wid
            property var inst: canvas.instById[wrapper.wid]
            readonly property bool busy: !!(loader.item && loader.item.busy === true)

            function sync() {
                if (!canvas.editing || wrapper.busy || !wrapper.inst)
                    return;
                wrapper.x = wrapper.r.x;
                wrapper.y = wrapper.r.y;
                wrapper.width = wrapper.r.w;
                wrapper.height = wrapper.r.h;
            }
            // Studio : les Binding sont inactives, on suit la géométrie ici.
            onRChanged: wrapper.sync()
            Connections {
                target: canvas
                function onResync() { wrapper.sync() }
            }

            function updateGuides() {
                if (!wrapper.busy || canvas.layout === "grid")
                    return;
                var s = canvas.snapped(wrapper);
                canvas.guideX = s.x.guide;
                canvas.guideY = s.y.guide;
            }
            onXChanged: wrapper.updateGuides()
            onYChanged: wrapper.updateGuides()
            onBusyChanged: if (!wrapper.busy) { canvas.guideX = -1; canvas.guideY = -1; }

            // Cote en direct pendant le geste.
            Text {
                z: 201
                visible: wrapper.busy
                anchors.horizontalCenter: parent.horizontalCenter
                y: wrapper.y > height ? -height : wrapper.height
                text: Math.round(wrapper.x) + ", " + Math.round(wrapper.y) + "  ·  "
                      + Math.round(wrapper.width) + " × " + Math.round(wrapper.height)
                font.pixelSize: Math.round(11 * canvas.px)
                color: Theme.ink
                style: Text.Outline
                styleColor: Theme.bgSolid
            }
            property var r: canvas.rectFor(wrapper.inst)
            // Luminance du papier peint DERRIÈRE cette carte (0..1), -1 =
            // inconnue. Seul l'hôte `background` la fournit : ailleurs le
            // widget est posé sur le verre du panneau (CC/bar), donc l'encre
            // de palette est la bonne réponse. C'est ce qui rend lisible chaque
            // carte séparément sur un fond mixte, sans ajouter de fond.
            readonly property real bgLum: (canvas.host === "background"
                                           && canvas.width > 1 && canvas.height > 1)
                ? Theme.lumAt(wrapper.r.x / canvas.width, wrapper.r.y / canvas.height,
                              (wrapper.r.x + wrapper.r.w) / canvas.width,
                              (wrapper.r.y + wrapper.r.h) / canvas.height)
                : -1
            // L'instance sélectionnée passe devant les autres (Studio).
            z: (wrapper.inst && wrapper.inst.id === canvas.selectedId) ? 5 : 1

            // Placé par l'hôte hors édition ; en édition le drag écrit x/y et la
            // poignée de resize écrit width/height. Aucune liaison directe
            // width/height ici : elle se réappliquait pendant le drag et
            // annulait le redimensionnement (l'aperçu du Studio était figé).
            Binding {
                target: wrapper
                property: "x"
                value: wrapper.r.x
                when: !canvas.editing
            }
            Binding {
                target: wrapper
                property: "y"
                value: wrapper.r.y
                when: !canvas.editing
            }
            Binding {
                target: wrapper
                property: "width"
                value: wrapper.r.w
                when: !canvas.editing
            }
            Binding {
                target: wrapper
                property: "height"
                value: wrapper.r.h
                when: !canvas.editing
            }

            // Amorçage : quand l'hôte démarre DÉJÀ en édition (Studio), les
            // Binding x/y/w/h sont inactives et le widget naissait en 0,0 à la
            // taille par défaut au lieu de sa géométrie enregistrée.
            Component.onCompleted: {
                if (canvas.editing) {
                    wrapper.x = wrapper.r.x;
                    wrapper.y = wrapper.r.y;
                    wrapper.width = wrapper.r.w;
                    wrapper.height = wrapper.r.h;
                }
            }

            Loader {
                id: loader
                objectName: "widget-loader"
                anchors.fill: parent
                // Chemin du composant : registre UNIQUEMENT (brief §4).
                source: WidgetRegistry.component(wrapper.inst ? wrapper.inst.type : "")
                // Statut publié au canvas (compteur « prêt / en attente »).
                onStatusChanged: canvas.setLoadState(wrapper.inst ? wrapper.inst.id : "", loader.status)
                Component.onCompleted: canvas.setLoadState(wrapper.inst ? wrapper.inst.id : "", loader.status)
            }
            Connections {
                target: loader.item
                ignoreUnknownSignals: true
                function onActivated() { canvas.instanceActivated(wrapper.wid) }
            }

            // Vignette d'attente EXPLICITE (brief transparence §3) : un widget
            // dont le composant n'est pas livré, ou dont le chargement échoue,
            // doit se VOIR — jamais un trou invisible. Posée SOUS le Loader :
            // dès que celui-ci est Ready, elle disparaît.
            Rectangle {
                objectName: "widget-pending"
                anchors.fill: parent
                radius: Theme.radiusCard
                visible: loader.status !== Loader.Ready
                color: Theme.fill(0.10)
                border.width: 1
                border.color: Theme.a(Theme.warn, 0.35)

                Column {
                    anchors.centerIn: parent
                    width: Math.max(1, parent.width - 20)
                    spacing: 2

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: canvas.pendingLabel(loader, wrapper.inst ? wrapper.inst.type : "")
                        color: Theme.ink
                        font.pixelSize: 11
                        elide: Text.ElideRight
                        wrapMode: Text.NoWrap
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        visible: wrapper.inst !== undefined && wrapper.inst !== null
                        text: (wrapper.inst && wrapper.inst.variant) ? wrapper.inst.variant : ""
                        color: Theme.inkDim
                        font.pixelSize: 9
                        elide: Text.ElideRight
                        wrapMode: Text.NoWrap
                    }
                }
            }

            Binding {
                target: loader.item
                property: "instanceId"
                value: wrapper.inst ? wrapper.inst.id : ""
                when: loader.status === Loader.Ready
            }
            Binding {
                target: loader.item
                property: "host"
                value: canvas.host
                when: loader.status === Loader.Ready
            }
            // Luminance locale → l'encre du widget (WidgetBase.ink / inkDim /
            // accentInk). Binding et non affectation : elle doit suivre un
            // changement de wallpaper sans relancer l'hôte.
            Binding {
                target: loader.item
                property: "bgLum"
                value: wrapper.bgLum
                when: loader.status === Loader.Ready
            }
            Binding {
                target: loader.item
                property: "variant"
                value: wrapper.inst ? wrapper.inst.variant : "normal"
                when: loader.status === Loader.Ready
            }
            Binding {
                target: loader.item
                property: "editing"
                value: canvas.editing
                when: loader.status === Loader.Ready
            }
            Binding {
                target: loader.item
                property: "style"
                value: wrapper.inst ? (wrapper.inst.style || ({})) : ({})
                when: loader.status === Loader.Ready
            }
            Binding {
                target: loader.item
                property: "options"
                value: wrapper.inst ? (wrapper.inst.options || ({})) : ({})
                when: loader.status === Loader.Ready
            }
            Binding {
                target: loader.item
                property: "dragTarget"
                value: wrapper
                when: loader.status === Loader.Ready
            }
            Binding {
                target: loader.item
                property: "selected"
                value: !!(wrapper.inst && wrapper.inst.id === canvas.selectedId)
                when: loader.status === Loader.Ready
            }
            // Échelle du conteneur : l'aperçu du Studio réduit un écran
            // entier, la poignée de resize en a besoin (WidgetBase.uiScale).
            Binding {
                target: loader.item
                property: "uiScale"
                value: canvas.scale
                when: loader.status === Loader.Ready
            }

            Connections {
                target: loader.item
                ignoreUnknownSignals: true
                function onDragFinished() {
                    canvas.commitMove(wrapper);
                }
                function onResizeFinished() {
                    canvas.commitResize(wrapper);
                }
                function onEditClicked() {
                    canvas.instanceClicked(wrapper.inst ? wrapper.inst.id : "");
                }
                function onRemoveRequested() {
                    canvas.instanceRemoveRequested(wrapper.inst ? wrapper.inst.id : "");
                }
            }
        }
    }
}
