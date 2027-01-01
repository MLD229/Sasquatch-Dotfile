// Bubble — un message : la question dans un lavis à droite, la réponse écrite
// directement sur le verre ; les blocs de code se copient (jamais exécutés).
import QtQuick

Item {
    id: row

    required property var sumi
    required property var store
    required property int index
    required property string role
    required property string text
    required property string meta
    readonly property bool mine: row.role === "user"
    readonly property var segs: row.store.segments(row.text)
    readonly property bool writing: row.store.streaming && !row.mine && row.index === row.store.msgs.count - 1
    implicitHeight: bubble.implicitHeight

    Rectangle {
        id: bubble
        width: row.mine ? Math.min(row.width * 0.86, hint.implicitWidth + 24) : row.width
        x: row.mine ? row.width - width : 0
        implicitHeight: body.implicitHeight + (row.mine ? 16 : 6)
        radius: 12
        color: row.mine ? row.sumi.a(row.sumi.accentInk, 0.18) : "transparent"

        Text { id: hint; visible: false; text: row.text; font.pixelSize: 13; textFormat: Text.PlainText }
        Column {
            id: body
            x: row.mine ? 12 : 2
            y: row.mine ? 8 : 3
            width: parent.width - (row.mine ? 24 : 4)
            spacing: 6
            Repeater {
                model: row.segs
                delegate: Column {
                    id: seg
                    required property int index
                    required property var modelData
                    width: body.width
                    Rectangle {
                        visible: seg.modelData.code === true
                        width: parent.width
                        height: visible ? code.implicitHeight + 16 : 0
                        radius: 8
                        color: row.sumi.field
                        Column {
                            id: code
                            x: 10
                            y: 8
                            width: parent.width - 20
                            spacing: 6
                            Text {
                                width: parent.width
                                text: seg.modelData.body
                                color: row.sumi.ink
                                font.family: "JetBrainsMono Nerd Font, monospace"
                                font.pixelSize: 12
                                wrapMode: Text.WrapAnywhere
                                textFormat: Text.PlainText
                            }
                            GlassButton {
                                sumi: row.sumi
                                compact: true
                                visible: seg.modelData.open !== true
                                label: row.sumi.t("こぴー", "Copier")
                                hint: row.sumi.t("こぴーだけ。じっこうは しないよ", "Copie seulement, rien n’est exécuté")
                                onClicked: row.store.copy(seg.modelData.body)
                            }
                        }
                    }
                    Text {
                        visible: seg.modelData.code !== true
                        width: parent.width
                        text: (seg.modelData.body || "") + (row.writing && seg.index === row.segs.length - 1 ? "▍" : "")
                        color: row.sumi.ink
                        font.pixelSize: 13
                        lineHeight: 1.15
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                }
            }
            Text {                    // réponse pas encore commencée
                visible: row.writing && row.segs.length === 0
                text: "▍"
                color: row.sumi.inkDim
            }
            Text {
                visible: row.meta.length > 0 && !(row.writing && row.meta === "…")
                width: parent.width
                text: row.meta
                color: row.sumi.inkDim
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }
    }
}
