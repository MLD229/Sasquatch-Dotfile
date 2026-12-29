// InkChoice — un réglage écrit en mots ; le mot choisi est souligné au pinceau.
import QtQuick
import QtQuick.Layouts
import Sasquatch.Widgets 1.0

RowLayout {
    id: line

    property string label: ""
    property var choices: []          // [{ value, label }]
    property var value
    signal picked(var value)

    spacing: 14

    Text {
        Layout.preferredWidth: 150
        Layout.alignment: Qt.AlignTop
        wrapMode: Text.WordWrap
        text: line.label
        color: Theme.textDim
        font.pixelSize: 13
    }
    Flow {
        Layout.fillWidth: true
        spacing: 18
        Repeater {
            model: line.choices
            delegate: Text {
                id: word
                required property var modelData
                readonly property bool on: word.modelData.value === line.value
                text: word.modelData.label
                color: word.on || area.containsMouse ? Theme.ink : Theme.textDim
                font.family: Theme.serif
                font.pixelSize: 17
                activeFocusOnTab: true
                Keys.onReturnPressed: line.picked(word.modelData.value)
                Keys.onSpacePressed: line.picked(word.modelData.value)
                Rectangle {
                    anchors.top: parent.bottom
                    anchors.topMargin: 2
                    width: parent.width
                    height: word.on ? 3 : 1
                    radius: 1.5
                    color: Theme.accent
                    visible: word.on || word.activeFocus
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    anchors.margins: -5
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: line.picked(word.modelData.value)
                }
            }
        }
    }
}
