// SystemSection — niveaux, lecture en cours, trois gestes.
import QtQuick
import QtQuick.Layouts

Section {
    id: sys
    required property var store
    readonly property var tools: sys.store.envTools

    SliderRow {
        sumi: sys.sumi
        label: sys.sumi.t("おと", "Volume")
        suffix: " %"
        value: sys.store.volume
        enabledControl: !!sys.tools.wpctl
        reason: sys.sumi.t("wpctl が ないよ", "wpctl absent")
        onMoved: function (v) { sys.store.setLevel("volume", v); }
    }
    SliderRow {
        sumi: sys.sumi
        label: sys.sumi.t("あかるさ", "Luminosité")
        suffix: " %"
        value: sys.store.brightness
        enabledControl: !!sys.tools.brightnessctl
        reason: sys.sumi.t("brightnessctl が ないよ", "brightnessctl absent")
        onMoved: function (v) { sys.store.setLevel("brightness", v); }
    }
    Text {
        Layout.fillWidth: true
        Layout.topMargin: 6
        elide: Text.ElideRight
        text: sys.store.player.title ? sys.store.player.title + (sys.store.player.artist ? " — " + sys.store.player.artist : "")
              : sys.tools.playerctl ? sys.sumi.t("いまは しずか", "Rien en lecture")
              : sys.sumi.t("playerctl が ないよ", "playerctl absent")
        color: sys.store.player.title ? sys.sumi.ink : sys.sumi.inkDim
        font.pixelSize: 12
    }
    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        Repeater {
            model: [{ a: "prev", g: "⏮" }, { a: "playpause", g: "⏯" }, { a: "next", g: "⏭" }]
            delegate: GlassButton {
                required property var modelData
                sumi: sys.sumi
                Layout.fillWidth: true
                glyph: modelData.g
                unavailable: !sys.tools.playerctl
                hint: sys.tools.playerctl ? "" : sys.sumi.t("playerctl が ないよ", "playerctl absent")
                onClicked: sys.store.media(modelData.a)
            }
        }
    }
    GridLayout {
        Layout.fillWidth: true
        Layout.topMargin: 6
        columns: 3
        columnSpacing: 6
        GlassButton { sumi: sys.sumi; Layout.fillWidth: true; label: sys.sumi.t("かぎ", "Verrouiller"); onClicked: sys.store.action("lock") }
        GlassButton { sumi: sys.sumi; Layout.fillWidth: true; label: sys.sumi.t("すくしょ", "Capture"); onClicked: sys.store.action("screenshot") }
        GlassButton {
            sumi: sys.sumi
            Layout.fillWidth: true
            label: sys.sumi.t("つぎの え", "Fond suivant")
            unavailable: !sys.tools.hyprland
            hint: sys.tools.hyprland ? "" : sys.sumi.t("はいぷらんど が ないよ", "session Hyprland absente")
            onClicked: sys.store.action("wallpaper_next")
        }
    }
}
