// Field — saisie : un lavis, un trait au focus, aucun contour.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: field

    required property var sumi
    property alias text: input.text
    property alias validator: input.validator
    property string placeholder: ""
    property bool centered: false
    signal accepted()
    signal escaped()
    function grab() { input.forceActiveFocus(); }
    function clear() { input.clear(); }

    Layout.fillWidth: true
    implicitHeight: 32
    radius: 8
    color: field.sumi.field

    TextField {
        id: input
        anchors.fill: parent
        leftPadding: 10
        rightPadding: 10
        topPadding: 0
        bottomPadding: 0
        verticalAlignment: TextInput.AlignVCenter
        horizontalAlignment: field.centered ? TextInput.AlignHCenter : TextInput.AlignLeft
        color: field.sumi.ink
        selectionColor: field.sumi.accentInk
        selectedTextColor: field.sumi.onFill(field.sumi.accentInk)
        placeholderText: field.placeholder
        placeholderTextColor: field.sumi.inkDim
        font.pixelSize: 12
        background: null
        onAccepted: field.accepted()
        Keys.onEscapePressed: field.escaped()
    }
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - 12
        height: 2
        radius: 1
        color: field.sumi.accentInk
        visible: input.activeFocus
    }
}
