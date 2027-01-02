// Header — sceau, あいこ, état du moteur, fermeture.
import QtQuick
import QtQuick.Layouts

ColumnLayout {
    id: head

    required property var sumi
    required property var store
    signal closeRequested()
    Layout.fillWidth: true
    spacing: 6

    RowLayout {
        Layout.fillWidth: true
        spacing: 10
        Seal { sumi: head.sumi }
        ColumnLayout {
            spacing: 0
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: "あいこ"
                color: head.sumi.ink
                font.family: head.sumi.serif
                font.pixelSize: 22
                font.letterSpacing: 2
            }
            Text {
                Layout.fillWidth: true
                text: head.sumi.t("この ぱそこんの なかだけ。のこらないよ", "Local. La conversation n’est pas gardée.")
                color: head.sumi.inkDim
                font.pixelSize: 11
            }
        }
        GlassButton {
            sumi: head.sumi
            Layout.alignment: Qt.AlignTop
            compact: true
            glyph: "✕"
            hint: head.sumi.t("とじる（Échap）— もでるを おろす", "Fermer (Échap) — décharge le modèle")
            onClicked: head.closeRequested()
        }
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 7
        Rectangle {
            implicitWidth: 6
            implicitHeight: 6
            radius: 3
            color: head.store.engine === "ready" ? head.sumi.goodInk
                   : head.store.engine === "loading" ? head.sumi.warnInk
                   : head.store.engine === "error" ? head.sumi.hotInk : head.sumi.inkDim
        }
        Text {
            Layout.fillWidth: true
            text: head.store.stateText
                  + (head.store.engine === "ready" && head.store.coldMs > 0
                     ? " · cold " + (head.store.coldMs / 1000).toFixed(1) + " s" : "")
            color: head.sumi.inkDim
            font.pixelSize: 11
            elide: Text.ElideRight
        }
    }
}
