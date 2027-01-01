// Pill — une tuile de mode : le mot, un point quand il est actif.
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

Rectangle {
    id: pill

    required property var sumi
    property string label: ""
    property string hint: ""
    property bool on: false
    property bool unavailable: false
    signal toggled()

    Layout.fillWidth: true
    implicitHeight: 44
    radius: 10
    color: pill.on ? pill.sumi.a(pill.sumi.accentInk, 0.24) : (area.containsMouse ? pill.sumi.btnHover : pill.sumi.btn)
    opacity: pill.unavailable ? 0.45 : 1
    border.width: pill.activeFocus ? 1 : 0
    border.color: pill.sumi.accentInk
    activeFocusOnTab: true
    Keys.onReturnPressed: pill.toggled()
    Keys.onSpacePressed: pill.toggled()
    Behavior on color { ColorAnimation { duration: 120 } }

    Column {
        anchors.centerIn: parent
        spacing: 5
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 6
            height: 6
            radius: 3
            color: pill.on ? pill.sumi.accentInk : pill.sumi.line
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, pill.width - 6)
            elide: Text.ElideRight
            text: pill.label
            color: pill.sumi.ink
            font.pixelSize: 11
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: pill.toggled()
    }
    ToolTip.visible: area.containsMouse && pill.hint.length > 0
    ToolTip.text: pill.hint
}
