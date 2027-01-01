// Section — une carte : un titre discret et son contenu.
import QtQuick
import QtQuick.Layouts

Rectangle {
    id: section

    required property var sumi
    property string title: ""
    default property alias content: body.data

    Layout.fillWidth: true
    implicitHeight: body.implicitHeight + 20
    radius: 12
    color: section.sumi.card

    ColumnLayout {
        id: body
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8
        Text {
            visible: section.title.length > 0
            text: section.title
            color: section.sumi.inkDim
            font.family: section.sumi.serif
            font.pixelSize: 12
        }
    }
}
