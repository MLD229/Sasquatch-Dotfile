// TimeSection — chronomètre, minuteur, alarmes : un seul grand chiffre.
import QtQuick
import QtQuick.Layouts

Section {
    id: time
    required property var store
    signal escaped()
    readonly property string mode: time.store.timeTab
    readonly property var st: time.store.st

    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        Repeater {
            model: [{ k: "chrono", ka: "はかる", fr: "Chrono" }, { k: "timer", ka: "たいまー", fr: "Minuteur" },
                    { k: "alarme", ka: "あらーむ", fr: "Alarme" }]
            delegate: GlassButton {
                required property var modelData
                sumi: time.sumi
                Layout.fillWidth: true
                label: time.sumi.t(modelData.ka, modelData.fr)
                on: time.mode === modelData.k
                onClicked: time.store.timeTab = modelData.k
            }
        }
    }
    Text {
        Layout.alignment: Qt.AlignHCenter
        visible: time.mode !== "alarme"
        readonly property var src: time.mode === "chrono" ? time.st.stopwatch : time.st.timer
        text: src && src.text ? src.text : "00:00"
        color: src && src.running ? time.sumi.accentInk : time.sumi.ink
        font.family: "monospace"
        font.pixelSize: 40
    }
    RowLayout {
        Layout.fillWidth: true
        visible: time.mode === "timer"
        spacing: 6
        Repeater {
            model: [5, 10, 25, 45]
            delegate: GlassButton {
                required property int modelData
                sumi: time.sumi
                compact: true
                Layout.fillWidth: true
                label: modelData + time.sumi.t("ふん", " min")
                onClicked: time.store.startPreset(modelData)
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: time.mode !== "alarme"
        spacing: 6
        Field {
            id: minutes
            sumi: time.sumi
            visible: time.mode === "timer"
            placeholder: time.sumi.t("なんぷん？", "minutes libres…")
            validator: IntValidator { bottom: 1; top: 1440 }
            onAccepted: time.store.startPreset(parseInt(text, 10))
            onEscaped: time.escaped()
        }
        Repeater {
            model: [{ a: "start", g: "▶" }, { a: "pause", g: "⏸" }, { a: "reset", g: "⟲" }]
            delegate: GlassButton {
                required property var modelData
                sumi: time.sumi
                Layout.fillWidth: time.mode === "chrono"
                glyph: modelData.g
                onClicked: {
                    if (time.mode === "chrono") time.store.stopwatch(modelData.a);
                    else time.store.timer(modelData.a, parseInt(minutes.text, 10) || 0);
                }
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: time.mode === "alarme"
        spacing: 6
        function add() {
            if (time.store.addAlarm(parseInt(hh.text, 10), parseInt(mm.text, 10))) { hh.clear(); mm.clear(); hh.grab(); }
        }
        id: alarmRow
        Field { id: hh; sumi: time.sumi; centered: true; placeholder: "HH"; validator: IntValidator { bottom: 0; top: 23 }
                onAccepted: mm.grab(); onEscaped: time.escaped() }
        Text { text: ":"; color: time.sumi.ink; font.pixelSize: 14 }
        Field { id: mm; sumi: time.sumi; centered: true; placeholder: "MM"; validator: IntValidator { bottom: 0; top: 59 }
                onAccepted: alarmRow.add(); onEscaped: time.escaped() }
        GlassButton { sumi: time.sumi; glyph: "+"; onClicked: alarmRow.add() }
    }
    Repeater {
        model: time.mode === "alarme" ? time.store.alarms : []
        delegate: RowLayout {
            id: line
            required property var modelData
            Layout.fillWidth: true
            Text { text: "⏰"; color: time.sumi.inkDim; font.pixelSize: 11 }
            Text { Layout.fillWidth: true; text: line.modelData.hhmm; color: time.sumi.ink; font.family: "monospace"; font.pixelSize: 14 }
            GlassButton { sumi: time.sumi; compact: true; glyph: "✕"; onClicked: time.store.delAlarm(line.modelData.id) }
        }
    }
    Note {
        sumi: time.sumi
        Layout.fillWidth: true
        visible: time.mode === "alarme" && time.store.alarms.length === 0
        title: time.sumi.t("あらーむは ないよ", "Aucune alarme")
    }
}
