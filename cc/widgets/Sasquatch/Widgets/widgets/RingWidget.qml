// RingWidget — えんそう, double anneau (style B choisi par Moha le
// 2026-12-29) : anneau extérieur épais + anneau intérieur fin concentrique,
// point rond au bout du trait. Processeur, carte graphique ou mémoire.
// Aucun Timer : Env (flux stats partagé, compté par
// visibilité) fournit la mesure ; l'encre ne bouge que si le chiffre change.
// Shape et non Canvas : pas d'image tampon par anneau.
import QtQuick
import QtQuick.Shapes
import Sasquatch.Widgets 1.0

WidgetBase {
    id: root

    readonly property var envTopics: ["stats"]
    readonly property string envKey: root.instanceId + ":env"
    property string _envRegKey: ""
    function envSync(on) {
        var want = !!on && root.instanceId.length > 0;
        if (root._envRegKey.length > 0 && root._envRegKey !== root.envKey)
            Env.want(root._envRegKey, "stats", false);
        root._envRegKey = want ? root.envKey : "";
        if (root.instanceId.length > 0)
            Env.want(root.envKey, "stats", want);
    }
    Component.onCompleted: root.envSync(root.visible)
    onVisibleChanged: root.envSync(root.visible)
    onEnvKeyChanged: root.envSync(root.visible)    // après recalcul de la clé
    Component.onDestruction: root.envSync(false)
    widgetType: "ring"

    readonly property string metric: (root.options && root.options.metric) || "cpu"
    readonly property bool showLabel: !(root.options && root.options.showLabel === false)
    readonly property string weight: (root.options && root.options.stroke) || "normal"

    readonly property var s: (Env.stats && typeof Env.stats === "object") ? Env.stats : ({})
    readonly property var raw: root.metric === "gpu" ? (root.s.gpu ? root.s.gpu.util : undefined)
                             : root.metric === "ram" ? (root.s.ram ? root.s.ram.pct : undefined)
                             : root.s.cpu
    readonly property bool measured: typeof root.raw === "number" && isFinite(root.raw)
    // arrondi : pas d'animation pour des dixièmes invisibles
    readonly property int target: root.measured ? Math.max(0, Math.min(100, Math.round(root.raw))) : 0
    property real shown: root.target
    Behavior on shown {
        enabled: root.visible
        NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
    }
    readonly property bool showTemp: !(root.options && root.options.showTemp === false)
    readonly property var temp: root.metric === "cpu" ? root.s.cpu_temp
                              : root.metric === "gpu" && root.s.gpu ? root.s.gpu.temp : undefined
    readonly property color tone: root.target >= 92 ? root.tone_(Theme.hot)
                                : root.target >= 80 ? root.tone_(Theme.warn) : root.ink
    function tone_(c) { return Theme.toneOn(c, root.bgLum); }

    readonly property real side: Math.max(24, Math.min(root.width, root.height) - 2 * root.pad)
    readonly property real lw: root.side * (root.weight === "fin" ? 0.04 : root.weight === "epais" ? 0.11 : 0.072)
    readonly property real radiusRing: root.side / 2 - root.lw
    readonly property bool showValues: !root.options || root.options.valueMode !== "percent"
    readonly property string gibText: {
        if (!root.showValues) return "";
        var used = root.metric === "ram" && root.s.ram ? root.s.ram.used
                 : root.metric === "gpu" && root.s.gpu ? root.s.gpu.vram_used : undefined;
        var total = root.metric === "ram" && root.s.ram ? root.s.ram.total
                  : root.metric === "gpu" && root.s.gpu ? root.s.gpu.vram_total : undefined;
        return (typeof used === "number" && typeof total === "number" && total > 0)
            ? (used / 1024).toFixed(1) + "/" + (total / 1024).toFixed(0) : "";
    }
    readonly property string caption: root.metric === "gpu" ? Lang.t("じーぴーゆー", "GPU")
                                    : root.metric === "ram" ? Lang.t("めもり", "RAM")
                                    : Lang.t("しーぴーゆー", "CPU")

    Item {
        anchors.centerIn: parent
        width: root.side
        height: root.side

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {                                  // piste : le cercle entier
                strokeColor: Theme.a(root.ink, 0.18)
                strokeWidth: root.lw
                fillColor: "transparent"
                PathAngleArc {
                    centerX: root.side / 2; centerY: root.side / 2
                    radiusX: root.radiusRing; radiusY: root.radiusRing
                    startAngle: 0; sweepAngle: 360
                }
            }
            ShapePath {                                  // le coup de pinceau
                strokeColor: root.measured && root.shown > 0.5 ? root.tone : "transparent"
                strokeWidth: root.lw
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: root.side / 2; centerY: root.side / 2
                    radiusX: root.radiusRing; radiusY: root.radiusRing
                    startAngle: -90; sweepAngle: 3.59 * root.shown
                }
            }
            ShapePath {                                  // anneau intérieur fin (style B)
                strokeColor: Theme.a(root.ink, 0.35)
                strokeWidth: Math.max(1, root.lw * 0.16)
                fillColor: "transparent"
                PathAngleArc {
                    centerX: root.side / 2; centerY: root.side / 2
                    radiusX: root.radiusRing - root.lw * 1.05; radiusY: radiusX
                    startAngle: 0; sweepAngle: 360
                }
            }
        }
        Rectangle {                                      // le point, au bout du trait
            readonly property real a: (-90 + 3.59 * root.shown) * Math.PI / 180
            visible: root.measured
            width: Math.max(6, root.lw * 0.95)
            height: width
            radius: width / 2
            color: root.tone
            x: root.side / 2 + root.radiusRing * Math.cos(a) - width / 2
            y: root.side / 2 + root.radiusRing * Math.sin(a) - height / 2
        }
        Column {
            anchors.centerIn: parent
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: root.side * 0.78
                horizontalAlignment: Text.AlignHCenter
                text: !root.measured ? "—"
                      : (root.gibText.length > 0 ? root.gibText : Math.round(root.shown) + "%")
                color: root.ink
                font.family: Theme.serif
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: 10
                font.pixelSize: Math.round(root.side * 0.22)
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.measured && root.gibText.length > 0
                text: visible ? Math.round(root.shown) + "% · Go" : ""
                color: root.inkDim
                font.pixelSize: Math.max(8, Math.round(root.side * 0.075))
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.showLabel
                text: root.measured || Env.statsPolls === 0 ? root.caption
                      : root.caption + Lang.t(" みえない", " non mesuré")
                color: root.inkDim
                font.pixelSize: Math.max(8, Math.round(root.side * 0.075))
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.showTemp && typeof root.temp === "number" && root.side >= 110
                text: visible ? Math.round(root.temp) + "°" : ""
                color: root.temp >= 80 ? root.tone_(Theme.hot) : root.inkDim
                font.pixelSize: Math.max(8, Math.round(root.side * 0.075))
            }
        }
    }
}
