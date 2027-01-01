// Seal — le sceau よ, seul aplat d'accent de l'en-tête.
import QtQuick

Rectangle {
    id: seal
    required property var sumi
    implicitWidth: 20
    implicitHeight: 20
    radius: 4
    color: seal.sumi.accentInk
    Text {
        anchors.centerIn: parent
        text: "よ"
        color: seal.sumi.onFill(seal.color)
        font.family: seal.sumi.serif
        font.pixelSize: 12
    }
}
