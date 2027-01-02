// GlassButton — LE bouton des deux sidebars : lavis d'encre, sans contour ;
// actif = lavis d'accent et trait dessous. Contour seulement au clavier.
import QtQuick
import QtQuick.Controls

Item {
    id: btn

    required property var sumi
    property string glyph: ""
    property string label: ""
    property string hint: ""
    property bool on: false
    property bool unavailable: false
    property bool compact: false
    property color tone: btn.sumi.accentInk
    signal clicked()

    readonly property bool hovered: area.containsMouse
    implicitHeight: btn.compact ? 26 : 32
    implicitWidth: Math.max(btn.implicitHeight, row.implicitWidth + (btn.compact ? 16 : 22))
    opacity: btn.unavailable ? 0.45 : 1
    activeFocusOnTab: !btn.unavailable
    Keys.onReturnPressed: if (!btn.unavailable) btn.clicked()
    Keys.onSpacePressed: if (!btn.unavailable) btn.clicked()

    Rectangle {
        anchors.fill: parent
        radius: 9
        color: btn.on ? btn.sumi.a(btn.tone, 0.24) : (btn.hovered ? btn.sumi.btnHover : btn.sumi.btn)
        border.width: btn.activeFocus ? 1 : 0
        border.color: btn.tone
        scale: area.pressed && !btn.unavailable ? 0.96 : 1
        Behavior on color { ColorAnimation { duration: 120 } }
    }
    Rectangle {
        visible: btn.on
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(18, parent.width - 10)
        height: 2
        radius: 1
        color: btn.tone
    }
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 5
        Text {
            visible: btn.glyph.length > 0
            text: btn.glyph
            color: btn.sumi.ink
            font.pixelSize: btn.compact ? 11 : 13
            anchors.verticalCenter: parent.verticalCenter
        }
        Text {
            visible: btn.label.length > 0
            text: btn.label
            color: btn.sumi.ink
            font.pixelSize: btn.compact ? 11 : 12
            anchors.verticalCenter: parent.verticalCenter
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: btn.unavailable ? Qt.ArrowCursor : Qt.PointingHandCursor
        onClicked: if (!btn.unavailable) btn.clicked()
    }
    ToolTip.visible: btn.hovered && btn.hint.length > 0
    ToolTip.delay: 500
    ToolTip.text: btn.hint
}
