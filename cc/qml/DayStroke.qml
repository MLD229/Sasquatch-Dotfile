// DayStroke — la journée en un trait de pinceau : encré jusqu'à maintenant.
// Repeint seulement quand l'heure (minute) ou une couleur change.
import QtQuick

Canvas {
    id: stroke

    property real progress: 0          // 0..1 (minuit → minuit)
    property color ink: "white"
    property color accent: "white"

    implicitHeight: 12
    onProgressChanged: requestPaint()
    onInkChanged: requestPaint()
    onAccentChanged: requestPaint()
    onWidthChanged: requestPaint()

    onPaint: {
        var c = getContext("2d");
        c.reset();
        var w = width - 6, mid = height / 2;
        if (w <= 0) return;
        // attaque appuyée, sortie effilée
        function half(t) { return 0.4 + 2.4 * Math.min(1, t * 14) * Math.pow(1 - t, 0.6); }
        function brush(to, alpha) {
            c.beginPath();
            var i, t;
            for (i = 0; i <= 60; ++i) {
                t = to * i / 60;
                c.lineTo(3 + t * w, mid - half(t) + Math.sin(t * 9) * 0.6);
            }
            for (i = 60; i >= 0; --i) {
                t = to * i / 60;
                c.lineTo(3 + t * w, mid + half(t) + Math.sin(t * 9) * 0.6);
            }
            c.closePath();
            c.fillStyle = Qt.rgba(stroke.ink.r, stroke.ink.g, stroke.ink.b, alpha);
            c.fill();
        }
        brush(1, 0.22);
        brush(Math.max(0.01, stroke.progress), 0.9);
        c.beginPath();
        c.arc(3 + stroke.progress * w, mid + Math.sin(stroke.progress * 9) * 0.6, 3, 0, 2 * Math.PI);
        c.fillStyle = stroke.accent;
        c.fill();
    }
}
