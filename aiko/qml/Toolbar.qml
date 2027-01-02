// Toolbar — les options : modèle, contexte, nouvelle conversation.
import QtQuick
import QtQuick.Layouts

RowLayout {
    id: bar

    required property var sumi
    required property var store
    Layout.fillWidth: true
    spacing: 6

    GlassButton {
        sumi: bar.sumi
        compact: true
        label: bar.sumi.t("はやい ", "Rapide ") + "3B"
        on: bar.store.profile === "rapide"
        hint: "Qwen2.5-3B Q4_K_M — ~1.9 Go"
        onClicked: bar.store.setProfile("rapide")
    }
    GlassButton {
        sumi: bar.sumi
        compact: true
        label: bar.sumi.t("かしこい ", "Précis ") + "7B"
        on: bar.store.profile === "best"
        hint: bar.sumi.t("Qwen2.5-7B — ~4.7 Go（VRAM ぎりぎり）", "Qwen2.5-7B Q4_K_M — ~4.7 Go (marge VRAM faible)")
        onClicked: bar.store.setProfile("best")
    }
    Item { Layout.fillWidth: true }
    GlassButton {
        sumi: bar.sumi
        compact: true
        label: bar.sumi.t("どっと", "Contexte")
        on: bar.store.injectContext
        hint: bar.sumi.t("どっとふぁいるの ばしょを そえる", "Joint un résumé des chemins du dotfile")
        onClicked: bar.store.toggleContext()
    }
    GlassButton {
        sumi: bar.sumi
        compact: true
        label: bar.sumi.t("あたらしく", "Nouveau")
        hint: bar.sumi.t("りれきを けす（Ctrl+N）", "Efface l’historique en mémoire (Ctrl+N)")
        onClicked: bar.store.newConversation()
    }
}
