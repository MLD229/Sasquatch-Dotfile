// ClipSection — les dernières copies ; un clic les remet dans le presse-papiers.
import QtQuick
import QtQuick.Layouts

Section {
    id: copies
    required property var store
    property var copied: null

    Repeater {
        model: copies.store.clips
        delegate: Rectangle {
            id: line
            required property var modelData
            Layout.fillWidth: true
            implicitHeight: Math.max(34, preview.implicitHeight + 14)
            radius: 8
            color: area.containsMouse ? copies.sumi.btnHover : copies.sumi.btn
            Text {
                id: preview
                anchors.left: parent.left
                anchors.right: mark.left
                anchors.margins: 10
                anchors.verticalCenter: parent.verticalCenter
                text: line.modelData.preview
                color: copies.sumi.ink
                font.pixelSize: 11
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Text {
                id: mark
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: copies.copied === line.modelData.id ? "✓" : "⧉"
                color: copies.copied === line.modelData.id ? copies.sumi.goodInk : copies.sumi.inkDim
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { copies.copied = line.modelData.id; copies.store.action("clipboard_copy", line.modelData.id); }
            }
        }
    }
    Note {
        sumi: copies.sumi
        Layout.fillWidth: true
        Layout.topMargin: 10
        Layout.bottomMargin: 10
        visible: copies.store.clips.length === 0
        error: copies.store.clipError !== ""
        title: copies.store.clipError !== "" ? copies.sumi.t("こぴーが よめない", "Presse-papiers illisible")
                                           : copies.sumi.t("こぴーは まだ ないよ", "Presse-papiers vide")
        reason: copies.store.clipError === "" ? copies.sumi.t("こぴーすると ここに でるよ（cliphist）", "Les copies apparaissent ici (cliphist).")
                : copies.store.clipError === "server" ? "journalctl --user -u sasquatch-sidebar" : copies.store.clipError
    }
}
