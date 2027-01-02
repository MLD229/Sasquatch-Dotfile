// SliderRow — libellé, trait, valeur. Pendant le tirage, au plus un envoi
// toutes les 150 ms (chaque envoi lance une commande), puis un au relâchement.
import QtQuick
import QtQuick.Layouts

ColumnLayout {
    id: row

    required property var sumi
    property string label: ""
    property string suffix: ""
    property real from: 0
    property real to: 100
    property real value: 0
    property bool enabledControl: true
    property string reason: ""
    signal moved(real v)

    property real drag: -1
    property real _sent: 0
    readonly property real shown: row.drag >= 0 ? row.drag : row.value
    function at(x, w) { return row.from + (row.to - row.from) * Math.max(0, Math.min(1, x / w)); }

    Layout.fillWidth: true
    spacing: 2
    opacity: row.enabledControl ? 1 : 0.55

    RowLayout {
        Layout.fillWidth: true
        Text {
            text: row.label
            color: row.sumi.ink
            font.pixelSize: 12
            Layout.fillWidth: true
        }
        Text {
            text: row.enabledControl ? Math.round(row.shown) + row.suffix : row.reason
            color: row.sumi.inkDim
            font.pixelSize: 11
        }
    }
    Item {
        id: track
        Layout.fillWidth: true
        implicitHeight: 18
        readonly property real ratio: Math.max(0, Math.min(1, (row.shown - row.from) / (row.to - row.from)))
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 4; radius: 2; color: row.sumi.line }
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * track.ratio; height: 4; radius: 2; color: row.sumi.accentInk }
        Rectangle {
            x: track.ratio * (parent.width - width)
            anchors.verticalCenter: parent.verticalCenter
            width: 12
            height: 12
            radius: 6
            color: row.sumi.ink
            visible: row.enabledControl
        }
        MouseArea {
            anchors.fill: parent
            enabled: row.enabledControl
            cursorShape: Qt.PointingHandCursor
            preventStealing: true
            onPressed: function (m) { row.drag = row.at(m.x, width); }
            onPositionChanged: function (m) {
                if (!pressed) return;
                row.drag = row.at(m.x, width);
                if (Date.now() - row._sent >= 150) { row._sent = Date.now(); row.moved(row.drag); }
            }
            onReleased: { row.moved(row.drag); row.drag = -1; }
            onCanceled: row.drag = -1
        }
    }
}
