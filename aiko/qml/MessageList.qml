// MessageList — le fil, qui suit la réponse tant qu'on est en bas ; vide, il
// propose trois questions.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: feed

    required property var sumi
    required property var store
    signal suggested(string text)
    property bool follow: true
    Layout.fillWidth: true
    Layout.fillHeight: true

    ListView {
        id: list
        anchors.fill: parent
        clip: true
        spacing: 10
        model: feed.store.msgs
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        onMovementEnded: feed.follow = list.atYEnd
        onCountChanged: if (feed.follow) Qt.callLater(list.positionViewAtEnd)
        onContentHeightChanged: if (feed.follow && feed.store.streaming) Qt.callLater(list.positionViewAtEnd)
        delegate: Bubble {
            width: list.width - 6
            sumi: feed.sumi
            store: feed.store
        }
    }
    Connections {
        target: feed.store
        function onSent() { feed.follow = true; Qt.callLater(list.positionViewAtEnd); }
    }
    Column {
        anchors.centerIn: parent
        width: parent.width - 40
        spacing: 8
        visible: feed.store.msgs.count === 0
        Note {
            sumi: feed.sumi
            width: parent.width
            title: feed.sumi.t("なにを しらべる？", "Une commande, une question courte ?")
            reason: feed.sumi.t("こたえは こぴーできる。じっこうは しないよ", "Les commandes se copient ; rien n’est exécuté.")
        }
        Repeater {
            model: [
                { ka: "まどの いちらん", q: "lister les fenêtres Hyprland" },
                { ka: "まどの すくしょ", q: "capture d'écran de la fenêtre active" },
                { ka: "まどの すきま", q: "changer le gap entre fenêtres" }
            ]
            delegate: GlassButton {
                required property var modelData
                sumi: feed.sumi
                width: parent.width
                label: feed.sumi.t(modelData.ka, modelData.q)
                onClicked: feed.suggested(modelData.q)
            }
        }
    }
}
