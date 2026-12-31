// InkNav — les quatre espaces écrits à l'horizontale, en haut de l'écran,
// à position stable sur toutes les pages (demande Moha 2026-12-31 : la
// colonne verticale changeait de place à chaque switch). Le sceau よ marque
// la page et glisse sous le mot courant ; on clique un mot, on tire le
// sceau, ou on fait tourner la molette. Le sceau devient « ! » si le
// serveur se tait. Encre yohaku adaptative, aucun polling.
import QtQuick
import Sasquatch.Widgets 1.0

Item {
    id: nav

    property var items: []             // [{ id, kana, fr }]
    property string current: ""
    property bool online: true
    signal picked(string id)

    implicitWidth: words.implicitWidth + 24
    implicitHeight: 44

    readonly property int index: {
        for (var i = 0; i < nav.items.length; ++i)
            if (nav.items[i].id === nav.current) return i;
        return 0;
    }
    function step(d) {
        var n = nav.items.length;
        if (n > 0) nav.picked(nav.items[Math.max(0, Math.min(n - 1, nav.index + d))].id);
    }
    property real sealTarget: 0

    // Voile discret sous la barre : lisible même hors de la colonne
    // d'encre, quelle que soit la partie calme choisie par l'image.
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Theme.a(Theme.bgSolid, 0.45)
    }

    Row {
        id: words
        anchors.centerIn: parent
        spacing: 34

        Repeater {
            id: rep
            model: nav.items

            delegate: Item {
                id: word
                required property var modelData
                required property int index
                readonly property bool on: word.index === nav.index
                width: label.implicitWidth
                height: 44
                activeFocusOnTab: true
                Keys.onReturnPressed: nav.picked(word.modelData.id)
                Keys.onSpacePressed: nav.picked(word.modelData.id)

                Binding {
                    target: nav
                    property: "sealTarget"
                    value: words.x + word.x + word.width / 2
                    when: word.on
                }

                readonly property color tone: word.on || area.containsMouse ? Theme.ink : Theme.inkDim

                Text {
                    id: label
                    anchors.centerIn: parent
                    text: Lang.ja ? word.modelData.kana : word.modelData.fr
                    color: word.tone
                    font.family: Theme.serif
                    font.pixelSize: 19
                    Behavior on color { ColorAnimation { duration: 140 } }
                }
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -5
                    visible: word.activeFocus
                    color: "transparent"
                    radius: 6
                    border.width: 2
                    border.color: Theme.accent
                }
                MouseArea {
                    id: area
                    anchors.fill: parent
                    anchors.margins: -8
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: nav.picked(word.modelData.id)
                }
            }
        }
    }

    Rectangle {
        id: seal
        width: 22
        height: 22
        radius: 4
        color: nav.online ? Theme.accent : Theme.hot
        x: nav.sealTarget - width / 2
        y: nav.height - height + 6
        Behavior on x { enabled: !grip.drag.active; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Text {
            anchors.centerIn: parent
            text: nav.online ? "よ" : "!"
            color: Theme.bgSolid
            font.family: Theme.serif
            font.pixelSize: 14
            font.bold: true
        }
        MouseArea {
            id: grip
            anchors.fill: parent
            anchors.margins: -6
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            drag.target: seal
            drag.axis: Drag.XAxis
            drag.minimumX: 0
            drag.maximumX: Math.max(0, nav.width - seal.width)
            onReleased: {
                var centre = seal.x + seal.width / 2, best = 0, dist = 1e9;
                for (var i = 0; i < rep.count; ++i) {
                    var it = rep.itemAt(i), d = Math.abs(words.x + it.x + it.width / 2 - centre);
                    if (d < dist) { dist = d; best = i; }
                }
                seal.x = Qt.binding(function () { return nav.sealTarget - seal.width / 2; });
                nav.picked(nav.items[best].id);
            }
        }
    }

    WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        property real sum: 0
        onWheel: function (ev) {
            sum += ev.angleDelta.y;
            if (Math.abs(sum) >= 120) {
                nav.step(sum < 0 ? 1 : -1);
                sum = 0;
            }
        }
    }
}
