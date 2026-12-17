// HomePage.qml — page d'accueil du CC (brief widgets v1c-1).
//
// Le contenu ne vient PAS d'ici : la page ne fait que poser l'hôte `cc` sur
// la grille 12 colonnes (ligne 96 px, écart 14). Chaque carte est une
// instance de widgets.json, placée par WidgetCanvas, composant résolu par le
// registre. Ajouter/déplacer une carte = POST /api/widgets, jamais un
// changement de ce fichier (brief §4/§5).
import QtQuick
import Sasquatch.Widgets 1.0

Item {
    id: homePage

    // La page prend la hauteur de SON contenu : le board du CC s'ajuste au
    // nombre de lignes réellement posées (plus de moitié vide sous le board).
    // Sans widget, on réserve la place de l'état vide.
    implicitHeight: homePage.empty ? 240 : host.contentHeight
    implicitWidth: 400

    readonly property bool empty: host.instanceCount === 0
    signal openStudio()

    WidgetHost {
        id: host
        anchors.fill: parent
        host: "cc"
    }

    // État vide : widgets.json neuf ou absent → dire quoi faire.
    Column {
        anchors.centerIn: parent
        spacing: Theme.spacing
        visible: homePage.empty

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Aucun widget sur l'Accueil"
            color: Theme.ink
            font.pixelSize: 16
            font.bold: true
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: host.lastError.length > 0 ? host.lastError : "Ajoutez-en depuis la page Widgets."
            color: Theme.inkDim
            font.pixelSize: 11
        }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: openLabel.implicitWidth + 28
            height: 34
            radius: Theme.radiusBtn
            color: Theme.a(Theme.accent, openArea.containsMouse ? 0.45 : 0.28)
            Behavior on color { ColorAnimation { duration: 120 } }

            Text {
                id: openLabel
                anchors.centerIn: parent
                text: "Ouvrir les widgets"
                color: Theme.ink
                font.pixelSize: 12
            }
            MouseArea {
                id: openArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: homePage.openStudio()
            }
        }
    }
}
