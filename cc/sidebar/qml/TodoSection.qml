// TodoSection — écrire, cocher, prioriser. Les faites sont à part.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Section {
    id: todo
    required property var store
    signal escaped()
    function grab() { input.grab(); }
    readonly property var rows: todo.store.todo.filter(function (i) { return i.done === todo.store.showDone; })

    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        Field {
            id: input
            sumi: todo.sumi
            placeholder: todo.sumi.t("やることを かく", "Nouvelle tâche…")
            onAccepted: { todo.store.addTodo(text); clear(); }
            onEscaped: todo.escaped()
        }
        GlassButton {
            sumi: todo.sumi
            glyph: "+"
            onClicked: { todo.store.addTodo(input.text); input.clear(); }
        }
    }
    ListView {
        id: list
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(contentHeight, 320)
        visible: todo.rows.length > 0
        clip: true
        spacing: 2
        model: todo.rows
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        delegate: Item {
            id: line
            required property var modelData
            width: list.width
            height: 30
            Rectangle {
                anchors.fill: parent
                radius: 7
                color: hover.hovered ? todo.sumi.btn : "transparent"
            }
            HoverHandler { id: hover }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 6
                anchors.rightMargin: 6
                spacing: 8
                Rectangle {
                    implicitWidth: 15
                    implicitHeight: 15
                    radius: 4
                    color: line.modelData.done ? todo.sumi.goodInk : todo.sumi.field
                    Text {
                        anchors.centerIn: parent
                        visible: line.modelData.done
                        text: "✓"
                        color: todo.sumi.onFill(todo.sumi.goodInk)
                        font.pixelSize: 10
                    }
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -6
                        cursorShape: Qt.PointingHandCursor
                        onClicked: todo.store.todoAct("toggle", line.modelData.id)
                    }
                }
                Text {
                    Layout.fillWidth: true
                    text: line.modelData.text
                    elide: Text.ElideRight
                    color: line.modelData.done ? todo.sumi.inkDim : todo.sumi.ink
                    font.pixelSize: 12
                    font.strikeout: line.modelData.done
                }
                Text {           // priorité : toujours visible si haute, sinon au survol
                    visible: !line.modelData.done && (line.modelData.prio === "high" || hover.hovered)
                    text: "!"
                    color: line.modelData.prio === "high" ? todo.sumi.hotInk : todo.sumi.inkDim
                    font.pixelSize: 13
                    font.bold: true
                    MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: todo.store.todoAct("set_prio", line.modelData.id) }
                }
                Text {
                    visible: hover.hovered
                    text: "✕"
                    color: todo.sumi.inkDim
                    font.pixelSize: 11
                    MouseArea { anchors.fill: parent; anchors.margins: -6; cursorShape: Qt.PointingHandCursor; onClicked: todo.store.todoAct("del", line.modelData.id) }
                }
            }
        }
    }
    Note {
        sumi: todo.sumi
        Layout.fillWidth: true
        Layout.topMargin: 10
        Layout.bottomMargin: 10
        visible: todo.rows.length === 0
        title: todo.store.showDone ? todo.sumi.t("おわったものは ないよ", "Rien de fait pour l’instant")
                                   : todo.sumi.t("やることは ないよ", "Aucune tâche")
        reason: todo.store.showDone ? "" : todo.sumi.t("うえに かいて Enter", "Écrivez au-dessus, puis Entrée.")
    }
    RowLayout {
        Layout.fillWidth: true
        GlassButton {
            sumi: todo.sumi
            compact: true
            label: todo.store.showDone ? todo.sumi.t("← のこり", "← À faire")
                                       : todo.sumi.t("おわった ", "Faites ") + todo.store.counts.done
            onClicked: todo.store.showDone = !todo.store.showDone
        }
        Item { Layout.fillWidth: true }
        GlassButton {
            sumi: todo.sumi
            compact: true
            visible: todo.store.counts.done > 0
            label: todo.sumi.t("おわったのを けす", "Effacer les faites")
            tone: todo.sumi.hotInk
            onClicked: todo.store.clearDone()
        }
    }
}
