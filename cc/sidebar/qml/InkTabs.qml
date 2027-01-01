// InkTabs — les onglets écrits en mots ; le mot actif est souligné.
import QtQuick
import QtQuick.Layouts

RowLayout {
    id: tabs

    required property var sumi
    property var model: []              // [{ k, label, badge }]
    property string current: ""
    signal picked(string k)
    Layout.fillWidth: true
    spacing: 0

    Repeater {
        model: tabs.model
        delegate: Item {
            id: tab
            required property var modelData
            readonly property bool on: tab.modelData.k === tabs.current
            Layout.fillWidth: true
            implicitHeight: 30
            activeFocusOnTab: true
            Keys.onReturnPressed: tabs.picked(tab.modelData.k)
            Row {
                anchors.centerIn: parent
                spacing: 4
                Text {
                    id: word
                    text: tab.modelData.label
                    color: tab.on || area.containsMouse || tab.activeFocus ? tabs.sumi.ink : tabs.sumi.inkDim
                    font.family: tabs.sumi.serif
                    font.pixelSize: 14
                }
                Text {
                    visible: text.length > 0
                    text: tab.modelData.badge || ""
                    color: tabs.sumi.accentInk
                    font.pixelSize: 10
                }
            }
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: tab.on ? parent.width - 22 : 0
                height: 2
                radius: 1
                color: tabs.sumi.accentInk
                Behavior on width { NumberAnimation { duration: 140 } }
            }
            MouseArea {
                id: area
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: tabs.picked(tab.modelData.k)
            }
        }
    }
}
