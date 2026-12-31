// InkState — état vide ou d'erreur, le même partout : un trait de pinceau,
// ce qui se passe, pourquoi, et le geste suivant. Jamais un texte tronqué.
import QtQuick
import Sasquatch.Widgets 1.0

Column {
    id: state

    property string title: ""
    property string reason: ""
    property string action: ""
    property bool error: false
    property color ink: Theme.text
    property color dim: Theme.textDim
    property color mark: Theme.warn
    signal acted()

    readonly property real unit: Math.max(11, Math.min(16, state.width * 0.052))
    spacing: 5

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        width: 28
        height: 3
        radius: 1.5
        color: state.error ? state.mark : state.dim
    }
    Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: state.title
        color: state.ink
        font.family: Theme.serif
        font.pixelSize: state.unit
    }
    Text {
        width: parent.width
        visible: text.length > 0
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        maximumLineCount: 3
        elide: Text.ElideRight
        text: state.reason
        color: state.dim
        font.pixelSize: Math.round(state.unit * 0.8)
    }
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        visible: state.action.length > 0
        text: state.action
        color: state.ink
        font.underline: true
        font.pixelSize: Math.round(state.unit * 0.85)
        MouseArea {
            anchors.fill: parent
            anchors.margins: -6
            cursorShape: Qt.PointingHandCursor
            onClicked: state.acted()
        }
    }
}
