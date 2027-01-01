// ModesSection — les cinq modes, toujours visibles ; la température de
// couleur n'apparaît que quand la lumière du soir est active.
import QtQuick
import QtQuick.Layouts

Section {
    id: modes
    required property var store

    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        Repeater {
            model: [
                { k: "lite", ka: "かるい", fr: "Allégé" },
                { k: "gaming", ka: "げーむ", fr: "Jeu" },
                { k: "bluesun", ka: "よる", fr: "Soir" },
                { k: "dnd", ka: "しずか", fr: "Silence" },
                { k: "nosleep", ka: "ねない", fr: "Éveil" }
            ]
            delegate: Pill {
                required property var modelData
                sumi: modes.sumi
                label: modes.sumi.t(modelData.ka, modelData.fr)
                on: modes.store.modeOn(modelData.k)
                unavailable: !modes.store.modeAvailable(modelData.k)
                hint: modes.store.modeHint(modelData.k)
                onToggled: modes.store.toggleMode(modelData.k)
            }
        }
    }
    SliderRow {
        sumi: modes.sumi
        visible: modes.store.modeOn("bluesun")
        label: modes.sumi.t("いろの あたたかさ", "Température de couleur")
        suffix: " K"
        from: 2500
        to: 6500
        value: modes.store.kelvin
        onMoved: function (v) { modes.store.setKelvin(v); }
    }
    Text {
        Layout.fillWidth: true
        visible: modes.store.lastError !== ""
        text: modes.store.lastError
        color: modes.sumi.warnInk
        font.pixelSize: 11
        wrapMode: Text.Wrap
    }
}
