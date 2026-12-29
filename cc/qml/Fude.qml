// Fude (ふで, le pinceau) — écrire pour agir : kana, romaji ou français.
import QtQuick
import Sasquatch.Widgets 1.0
import "Fude.js" as Matcher

Item {
    id: fude

    property var commands: []          // [{ id, label, keys }]
    signal run(string id)

    readonly property string text: input.text
    // preeditText : les propositions suivent la saisie IME (fcitx5) en cours.
    readonly property var matches: Matcher.match(input.text + input.preeditText, fude.commands, 5)
    property int cursor: 0
    onMatchesChanged: fude.cursor = 0

    function focusInput() { input.forceActiveFocus(); }
    function clear() { input.clear(); }
    function type(s) { input.forceActiveFocus(); input.insert(input.cursorPosition, s); }
    function choose(i) {
        var c = fude.matches[i];
        if (!c) return;
        input.clear();
        fude.run(c.id);
    }

    implicitHeight: 40

    TextInput {
        id: input
        anchors.fill: parent
        anchors.bottomMargin: 4
        verticalAlignment: TextInput.AlignVCenter
        color: Theme.ink
        selectionColor: Theme.accent
        selectedTextColor: Theme.bgSolid
        font.family: Theme.serif
        font.pixelSize: 19
        clip: true
        onAccepted: fude.choose(fude.cursor)
        Keys.onPressed: function (ev) {
            var n = fude.matches.length;
            if (n === 0) return;
            if (ev.key === Qt.Key_Down) fude.cursor = (fude.cursor + 1) % n;
            else if (ev.key === Qt.Key_Up) fude.cursor = (fude.cursor + n - 1) % n;
            else if (ev.key === Qt.Key_Tab) input.text = fude.matches[fude.cursor].label;
            else return;
            ev.accepted = true;
        }

        Text {
            anchors.fill: parent
            verticalAlignment: Text.AlignVCenter
            visible: input.text.length === 0 && input.preeditText.length === 0
            text: Lang.t("かいて うごかす", "Écrire pour agir")
            color: Theme.inkDim
            font: input.font
        }
    }
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: input.activeFocus ? 2 : 1
        color: input.activeFocus ? Theme.accent : Theme.a(Theme.ink, 0.35)
    }

    Rectangle {
        y: parent.height + 6
        width: parent.width
        height: list.implicitHeight + 12
        visible: fude.matches.length > 0
        radius: 10
        color: Theme.a(Theme.bgSolid, 1)

        Column {
            id: list
            x: 6
            y: 6
            width: parent.width - 12
            Repeater {
                model: fude.matches
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    width: list.width
                    height: 34
                    radius: 6
                    color: row.index === fude.cursor ? Theme.a(Theme.accent, 0.22) : "transparent"
                    Text {
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.label
                        color: Theme.ink
                        font.family: Theme.serif
                        font.pixelSize: 16
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: fude.cursor = row.index
                        onClicked: fude.choose(row.index)
                    }
                }
            }
        }
    }
}
