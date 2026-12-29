// InkNav — les quatre espaces écrits à la verticale, comme l'inscription d'un
// rouleau. Le sceau よ marque la page ; on clique un mot, on tire le sceau, ou
// on fait tourner la molette. Le sceau devient « ! » si le serveur se tait.
import QtQuick
import Sasquatch.Widgets 1.0

Item {
    id: nav

    property var items: []             // [{ id, kana, fr }]
    property string current: ""
    property bool online: true
    signal picked(string id)

    implicitWidth: 60
    implicitHeight: words.implicitHeight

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

    Column {
        id: words
        x: 28
        width: 32
        spacing: 30

        Repeater {
            id: rep
            model: nav.items

            delegate: Item {
                id: word
                required property var modelData
                required property int index
                readonly property bool on: word.index === nav.index
                width: 32
                height: Lang.ja ? kana.implicitHeight : latin.implicitWidth
                activeFocusOnTab: true
                Keys.onReturnPressed: nav.picked(word.modelData.id)
                Keys.onSpacePressed: nav.picked(word.modelData.id)

                Binding { target: nav; property: "sealTarget"; value: word.y + word.height / 2; when: word.on }

                readonly property color tone: word.on || area.containsMouse ? Theme.ink : Theme.inkDim

                Column {
                    id: kana
                    visible: Lang.ja
                    anchors.horizontalCenter: parent.horizontalCenter
                    Repeater {
                        model: word.modelData.kana.split("")
                        delegate: Text {
                            required property string modelData
                            readonly property bool small: "ぁぃぅぇぉっゃゅょゎ".indexOf(modelData) >= 0
                            width: 22
                            height: 23
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: modelData
                            color: word.tone
                            font.family: Theme.serif
                            font.pixelSize: 19
                            // règles du tategaki : ー pivote, petits kana en haut à droite
                            rotation: modelData === "ー" ? 90 : 0
                            transform: Translate { x: small ? 2 : 0; y: small ? -2 : 0 }
                            Behavior on color { ColorAnimation { duration: 140 } }
                        }
                    }
                }
                Text {
                    id: latin
                    visible: !Lang.ja
                    anchors.centerIn: parent
                    rotation: 90
                    text: word.modelData.fr
                    color: word.tone
                    font.family: Theme.serif
                    font.pixelSize: 17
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
                    anchors.margins: -6
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: nav.picked(word.modelData.id)
                }
            }
        }
    }

    Rectangle {
        id: seal
        width: 24
        height: 24
        radius: 4
        color: nav.online ? Theme.accent : Theme.hot
        y: nav.sealTarget - height / 2
        Behavior on y { enabled: !grip.drag.active; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Text {
            anchors.centerIn: parent
            text: nav.online ? "よ" : "!"
            color: Theme.bgSolid
            font.family: Theme.serif
            font.pixelSize: 15
            font.bold: true
        }
        MouseArea {
            id: grip
            anchors.fill: parent
            anchors.margins: -6
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            drag.target: seal
            drag.axis: Drag.YAxis
            drag.minimumY: 0
            drag.maximumY: Math.max(0, words.height - seal.height)
            onReleased: {
                var centre = seal.y + seal.height / 2, best = 0, dist = 1e9;
                for (var i = 0; i < rep.count; ++i) {
                    var it = rep.itemAt(i), d = Math.abs(it.y + it.height / 2 - centre);
                    if (d < dist) { dist = d; best = i; }
                }
                seal.y = Qt.binding(function () { return nav.sealTarget - seal.height / 2; });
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
