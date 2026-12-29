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
    signal openWidget(string id)

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        // Molette seule : les glissés restent aux contrôles des widgets.
        interactive: false
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: homePage.empty ? height : host.contentHeight
        onContentHeightChanged: returnToBounds()
        onHeightChanged: returnToBounds()

        WidgetHost {
            id: host
            onInstanceActivated: function (id) { homePage.openWidget(id) }
            width: flick.width
            height: flick.contentHeight
            host: "cc"
        }
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: function (wheel) {
            var max = Math.max(0, flick.contentHeight - flick.height);
            var d = wheel.pixelDelta.y !== 0 ? wheel.pixelDelta.y
                                             : wheel.angleDelta.y / 120 * 64;
            flick.contentY = Math.max(0, Math.min(max, flick.contentY - d));
        }
    }

    // État vide : le blanc est le sujet ; une phrase et un geste.
    Column {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.topMargin: 28
        width: parent.width
        spacing: 10
        visible: homePage.empty

        Text {
            text: Lang.t("まだ なにも ないよ", "Le vide est à vous")
            color: Theme.ink
            font.family: Theme.serif
            font.pixelSize: 28
        }
        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: host.lastError.length > 0 ? host.lastError
                  : Lang.t("うぃじぇっとを おくと、ここに でるよ。", "Posez un widget : il s’écrira ici.")
            color: Theme.inkDim
            font.pixelSize: 13
        }
        Text {
            id: openLabel
            text: Lang.t("＋ うぃじぇっとを おく", "＋ Poser un widget")
            color: Theme.ink
            font.family: Theme.serif
            font.pixelSize: 18
            activeFocusOnTab: homePage.empty
            Keys.onReturnPressed: homePage.openStudio()
            Rectangle {
                anchors.top: parent.bottom
                anchors.topMargin: 3
                width: parent.width
                height: openArea.containsMouse || openLabel.activeFocus ? 3 : 1
                color: Theme.accent
            }
            MouseArea {
                id: openArea
                anchors.fill: parent
                anchors.margins: -8
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: homePage.openStudio()
            }
        }
    }
}
