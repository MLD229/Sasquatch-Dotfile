// Header — sceau, heure (rafraîchie par l'ordonnanceur), date, fermeture.
import QtQuick
import QtQuick.Layouts

RowLayout {
    id: head

    required property var sumi
    required property var store
    signal closeRequested()
    Layout.fillWidth: true
    spacing: 10

    Seal { sumi: head.sumi; Layout.alignment: Qt.AlignTop; Layout.topMargin: 6 }
    ColumnLayout {
        spacing: 0
        Layout.fillWidth: true
        Text {
            text: Qt.formatDateTime(head.store.now, "HH:mm")
            color: head.sumi.ink
            font.family: head.sumi.serif
            font.weight: Font.Light
            font.pixelSize: 34
        }
        Text {
            text: head.store.serverOk ? head.sumi.dateLine(head.store.now)
                  : head.sumi.t("さーばーに つながらない — systemctl --user start sasquatch-sidebar",
                                "Serveur injoignable — systemctl --user start sasquatch-sidebar")
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            color: head.store.serverOk ? head.sumi.inkDim : head.sumi.warnInk
            font.pixelSize: 11
        }
    }
    GlassButton {
        sumi: head.sumi
        Layout.alignment: Qt.AlignTop
        compact: true
        glyph: "✕"
        hint: head.sumi.t("とじる（Échap）", "Fermer (Échap)")
        onClicked: head.closeRequested()
    }
}
