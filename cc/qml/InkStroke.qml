// InkStroke — un nombre qu'on tire le long d'un trait. Écrit au relâchement ;
// hors tirage, la position suit TOUJOURS la valeur enregistrée.
import QtQuick
import QtQuick.Layouts
import Sasquatch.Widgets 1.0

RowLayout {
    id: line

    property string label: ""
    property real from: 0
    property real to: 1
    property real step: 1
    property real value: 0
    property string unit: ""
    property real scaleShown: 1
    signal committed(real value)

    property real drag: -1            // -1 = pas de tirage en cours
    readonly property real shown: line.drag >= 0 ? line.drag : line.value
    function snap(v) {
        var s = Math.round(v / line.step) * line.step;
        return Math.max(line.from, Math.min(line.to, Math.round(s * 1000) / 1000));
    }
    function nudge(d) { line.committed(line.snap(line.value + d * line.step)); }

    spacing: 14

    Text {
        Layout.preferredWidth: 150
        text: line.label
        color: Theme.textDim
        font.pixelSize: 13
    }
    Item {
        id: track
        Layout.fillWidth: true
        Layout.maximumWidth: 320
        implicitHeight: 22
        activeFocusOnTab: true
        Keys.onLeftPressed: line.nudge(-1)
        Keys.onRightPressed: line.nudge(1)
        readonly property real ratio: Math.max(0, Math.min(1, (line.shown - line.from) / (line.to - line.from)))
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 1
            color: Theme.a(Theme.ink, 0.35)
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width * track.ratio
            height: 3
            radius: 1.5
            color: Theme.ink
        }
        Rectangle {
            x: parent.width * track.ratio - width / 2
            anchors.verticalCenter: parent.verticalCenter
            width: 12
            height: 12
            radius: 2
            color: Theme.accent
            border.width: track.activeFocus ? 2 : 0
            border.color: Theme.ink
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            function at(x) { return line.snap(line.from + (line.to - line.from) * x / width); }
            onPressed: function (m) { line.drag = at(m.x); }
            onPositionChanged: function (m) { if (pressed) line.drag = at(m.x); }
            onReleased: { line.committed(line.drag); line.drag = -1; }
            onCanceled: line.drag = -1
        }
    }
    Text {
        Layout.preferredWidth: 50
        text: Math.round(line.shown * line.scaleShown) + line.unit
        color: Theme.ink
        font.family: Theme.serif
        font.pixelSize: 15
    }
    Item { Layout.fillWidth: true }
}
