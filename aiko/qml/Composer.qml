// Composer — écrire ; Entrée envoie, Maj+Entrée va à la ligne.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

RowLayout {
    id: composer

    required property var sumi
    required property var store
    Layout.fillWidth: true
    spacing: 8
    function grab() { input.forceActiveFocus(); }
    function fill(text) { input.text = text; input.cursorPosition = text.length; input.forceActiveFocus(); }
    function submit() {
        if (composer.store.send(input.text))
            input.clear();
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: Math.max(40, Math.min(110, input.contentHeight + 20))
        radius: 12
        color: composer.sumi.field
        ScrollView {
            anchors.fill: parent
            anchors.margins: 4
            TextArea {
                id: input
                placeholderText: composer.sumi.t("きいてね…", "Demandez une commande ou une explication…")
                placeholderTextColor: composer.sumi.inkDim
                color: composer.sumi.ink
                selectionColor: composer.sumi.accentInk
                selectedTextColor: composer.sumi.onFill(composer.sumi.accentInk)
                font.pixelSize: 13
                wrapMode: TextArea.Wrap
                background: null
                selectByMouse: true
                focus: true
                Keys.onPressed: function (ev) {
                    if ((ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) && !(ev.modifiers & Qt.ShiftModifier)) {
                        composer.submit();
                        ev.accepted = true;
                    }
                }
            }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width - 20
            height: 2
            radius: 1
            color: composer.sumi.accentInk
            visible: input.activeFocus
        }
    }
    GlassButton {
        sumi: composer.sumi
        Layout.alignment: Qt.AlignBottom
        implicitHeight: 40
        implicitWidth: 44
        glyph: composer.store.streaming ? "■" : "↵"
        on: composer.store.streaming
        tone: composer.store.streaming ? composer.sumi.hotInk : composer.sumi.accentInk
        hint: composer.store.streaming ? composer.sumi.t("とめる", "Interrompre")
                                       : composer.sumi.t("おくる（Enter）", "Envoyer (Entrée)")
        onClicked: composer.store.streaming ? composer.store.stop() : composer.submit()
    }
}
