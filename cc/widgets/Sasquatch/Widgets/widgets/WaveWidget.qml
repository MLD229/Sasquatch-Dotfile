// WaveWidget — ふでなみ, la vague au pinceau : le son dessiné à l'encre.
// Source unique : Music.vizVals (flux cava existant, /api/viz), demandé
// seulement quand le widget est visible. Aucun Timer, aucune animation :
// le dessin change quand les valeurs changent.
import QtQuick
import QtQuick.Shapes
import Sasquatch.Widgets 1.0
import "../Wave.js" as Wave

WidgetBase {
    id: root
    widgetType: "wave"

    readonly property string shape: (root.options && root.options.shape) || "stroke"
    readonly property string tint: (root.options && root.options.tint) || "ink"
    readonly property int smoothing: (root.options && typeof root.options.smoothing === "number") ? root.options.smoothing : 50
    readonly property int gain: (root.options && typeof root.options.gain === "number") ? root.options.gain : 100
    readonly property string weight: (root.options && root.options.weight) || "normal"
    readonly property int bars: (root.options && typeof root.options.bars === "number") ? root.options.bars : 24
    readonly property real thick: root.weight === "fin" ? 0.3 : root.weight === "epais" ? 0.85 : 0.55

    // ── abonnement : clé = instance, rejoué quand la CLÉ change ──
    readonly property string waveKey: root.instanceId + ":wave"
    property string _regKey: ""
    function vizSync(on) {
        var want = !!on && root.instanceId.length > 0;
        if (root._regKey.length > 0 && root._regKey !== root.waveKey)
            Music.wantViz(root._regKey, false);
        root._regKey = want ? root.waveKey : "";
        if (root.instanceId.length > 0)
            Music.wantViz(root.waveKey, want);
    }
    Component.onCompleted: root.vizSync(root.visible)
    onVisibleChanged: root.vizSync(root.visible)
    onWaveKeyChanged: root.vizSync(root.visible)
    Component.onDestruction: root.vizSync(false)

    readonly property bool showPeaks: !!(root.options && root.options.peaks === true)
    property var peaks: []
    property var levels: Wave.step([], [], root.bars, 0, 100)
    function advance() {
        var next = Wave.step(root.levels, Music.vizVals, root.bars, root.smoothing, root.gain);
        if (!Wave.same(next, root.levels))
            root.levels = next;
        if (root.showPeaks) {
            var held = Wave.hold(root.peaks, next, 0.025);
            if (!Wave.same(held, root.peaks))
                root.peaks = held;
        }
    }
    onBarsChanged: root.levels = Wave.step([], Music.vizVals, root.bars, 0, root.gain)
    Connections {
        target: Music
        enabled: root.visible
        function onVizValsChanged() { root.advance() }
    }

    // encre : toujours lisible sur ce qu'il y a derrière
    function colorAt(i) {
        if (root.tint === "accent")
            return root.tone(Theme.vizA);
        if (root.tint === "duo")
            return root.tone(Theme.mix(Theme.vizA, Theme.vizB, i / Math.max(1, root.bars - 1)));
        return root.ink;
    }

    Item {
        id: area
        anchors.fill: parent
        anchors.margins: root.pad
        readonly property real slot: width / Math.max(1, root.bars)
        readonly property real side: Math.max(0, Math.min(width, height))

        // barres et miroir : des gouttes d'encre
        Repeater {
            model: (root.shape === "bars" || root.shape === "mirror") ? root.bars : 0
            delegate: Rectangle {
                required property int index
                readonly property real level: root.levels[index] || 0
                width: Wave.barWidth(area.width, root.bars, root.thick)
                height: Math.max(width, level * area.height)
                radius: width / 2
                x: Wave.barX(area.width, root.bars, root.thick, index)
                y: root.shape === "mirror" ? (area.height - height) / 2 : area.height - height
                color: root.colorAt(index)
            }
        }
        Repeater {
            model: root.showPeaks && (root.shape === "bars" || root.shape === "mirror") ? root.bars : 0
            delegate: Rectangle {
                required property int index
                readonly property real level: root.peaks[index] || 0
                visible: level > 0.02
                width: Wave.barWidth(area.width, root.bars, root.thick)
                height: 2
                radius: 1
                x: Wave.barX(area.width, root.bars, root.thick, index)
                y: (root.shape === "mirror" ? (area.height - level * area.height) / 2
                                            : area.height - level * area.height) - 5
                color: root.ink
            }
        }
        // cercle : des traits autour d'un rond
        Repeater {
            model: root.shape === "circle" ? root.bars : 0
            delegate: Item {
                required property int index
                x: area.width / 2
                y: area.height / 2
                rotation: index * 360 / root.bars
                Rectangle {
                    readonly property real level: root.levels[parent.index] || 0
                    width: Math.max(1.5, area.side * 2.0 / root.bars * root.thick)
                    height: Math.max(width, level * area.side * 0.24)
                    radius: width / 2
                    x: -width / 2
                    y: -area.side * 0.25 - height
                    color: root.colorAt(parent.index)
                }
            }
        }
        // trait : un seul coup de pinceau, son épaisseur est le spectre
        Shape {
            id: brush
            anchors.fill: parent
            visible: root.shape === "stroke"
            preferredRendererType: Shape.CurveRenderer
            // attaque pleine, queue effilée ; `dry` = le filet sec au-dessus
            readonly property var lines: {
                var n = root.levels.length, top = [], bottom = [], dry = [];
                if (!brush.visible || n < 2 || area.width <= 0)
                    return { fill: [], dry: [] };
                var mid = area.height / 2, base = Math.max(1, area.height * 0.02 * root.thick);
                for (var i = 0; i < n; ++i) {
                    var t = i / (n - 1);
                    var taper = Math.min(1, 0.2 + t * 9) * (0.04 + 0.96 * Math.pow(1 - t, 0.55));
                    var h = (base + root.levels[i] * area.height * 0.3 * (0.6 + root.thick * 0.7)) * taper;
                    var y = mid + Math.sin(t * 6.5) * area.height * 0.05 - t * area.height * 0.04;
                    top.push(Qt.point(t * area.width, y - h));
                    bottom.push(Qt.point(t * area.width, y + h * 0.7));
                    if (t > 0.08 && t < 0.86)
                        dry.push(Qt.point(t * area.width, y - h * 1.3 - base * 2));
                }
                return { fill: top.concat(bottom.reverse(), [top[0]]), dry: dry };
            }
            ShapePath {
                strokeColor: "transparent"
                fillGradient: LinearGradient {
                    x1: 0; y1: 0; x2: Math.max(1, area.width); y2: 0
                    GradientStop { position: 0; color: root.colorAt(0) }
                    GradientStop { position: 0.5; color: root.colorAt(Math.floor(root.bars / 2)) }
                    GradientStop { position: 1; color: root.colorAt(root.bars - 1) }
                }
                PathPolyline { path: brush.lines.fill }
            }
            ShapePath {
                strokeColor: Theme.a(root.colorAt(Math.floor(root.bars / 2)), 0.45)
                strokeWidth: Math.max(1, area.height * 0.008)
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathPolyline { path: brush.lines.dry }
            }
        }
    }
}
