// Pill.qml — surface arrondie de base (bloc / pilule).
//
// Purement visuelle : AUCUNE MouseArea ici. Le module hôte possède sa
// MouseArea et pilote `hovered` / `active` — c'est ce qui évite les conflits
// d'événements entre le fond et les enfants cliquables.
// Couleurs : uniquement des tokens de Palette (brief §9).
// Brief v2 §3 : bordure visible SEULEMENT au survol / actif (sinon rien),
// et c'est le fond qui remonte (hoverAlpha), pas le texte.
import QtQuick
import "."

Rectangle {
    id: pill

    property bool hovered: false
    property bool active: false
    property bool focused: false               // focus clavier (anneau, opacity seule)
    property bool flat: false                  // true = pas de fond au repos
    property color fillColor: "transparent"    // vide = couleurs par défaut
    property color strokeColor: "transparent"
    // v4 §3 : MÊME rayon pour toutes les pilules de la barre (Config.pillRadius),
    // un module ne peut le changer que s'il le justifie (aucun ne le fait).
    property int radiusDefault: Config.pillRadius
    property int strokeWidth: 1

    radius: radiusDefault
    color: {
        if (pill.fillColor.a > 0)
            return pill.fillColor;
        if (pill.active && !pill.flat)
            return BarPalette.blockActive;
        if (pill.hovered && !pill.flat)
            return BarPalette.blockHover;
        return BarPalette.block;
    }
    // Bordure : toujours 1 px, seule sa COULEUR change (transition de couleur
    // uniquement, pas de largeur animée). Au repos elle vaut BarPalette.border,
    // donc alpha = bar.json borderAlpha (0 = invisible, aucun hex ajouté).
    border.width: pill.strokeWidth
    border.color: pill.strokeColor.a > 0 ? pill.strokeColor
                  : (pill.active ? BarPalette.accentBar
                     : (pill.hovered ? BarPalette.borderHover : BarPalette.border))

    Behavior on color { ColorAnimation { duration: 140; easing.type: Easing.OutCubic } }
    Behavior on border.color { ColorAnimation { duration: 140; easing.type: Easing.OutCubic } }
    Behavior on radius { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

    // Anneau de focus clavier : visible seulement si `focused` (fondu 120 ms).
    Rectangle {
        anchors.fill: parent
        anchors.margins: -2
        radius: pill.radius + 2
        color: "transparent"
        border.width: 1
        border.color: BarPalette.accent
        opacity: pill.focused ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
    }
}
