// Note — état vide ou d'erreur : un trait, ce qui se passe, pourquoi.
import QtQuick

Column {
    id: note

    required property var sumi
    property string title: ""
    property string reason: ""
    property bool error: false
    spacing: 4

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        width: 24
        height: 2
        radius: 1
        color: note.error ? note.sumi.warnInk : note.sumi.inkDim
    }
    Text {
        width: note.width
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: note.title
        color: note.sumi.ink
        font.family: note.sumi.serif
        font.pixelSize: 13
    }
    Text {
        width: note.width
        visible: text.length > 0
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: note.reason
        color: note.sumi.inkDim
        font.pixelSize: 11
    }
}
