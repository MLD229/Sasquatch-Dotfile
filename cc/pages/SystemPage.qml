// SystemPage.qml — page « Système » du CC.
//
// Habillage v2 (spec microcopie §Style) : mêmes données et même route
// (/api/stats) que l'ancienne page, mais carte de verre (GlassCard) au lieu
// d'une tuile opaque, libellés en français, et distinction explicite entre
// « 0 % » (mesure réelle) et « Non mesuré » (donnée absente).
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../qml"
import Sasquatch.Widgets 1.0

Item {
    id: sysPage

    // Refcount Env : stats seulement quand la page est affichée.
    // Identité machine : /api/stats ne la fournit pas (son `cpu` est un
    // pourcentage). Lue UNE fois à l'ouverture de la page, aucun poll.
    property var info: ({})
    Component.onCompleted: {
        Env.want("systempage:env", "stats", sysPage.visible);
        Api.get("/api/sysinfo", function (d) {
            if (d)
                sysPage.info = d;
        }, 8000);
    }
    onVisibleChanged: Env.want("systempage:env", "stats", sysPage.visible)
    Component.onDestruction: Env.want("systempage:env", "stats", false)

    // Sondé par le shell ; repli sur la sonde partagée d'Env (page autonome).
    property var stats: Env.stats

    readonly property bool hasCpu: !!(stats && stats.cpu !== undefined)
    readonly property bool hasRam: !!(stats && stats.ram && stats.ram.pct !== undefined)
    readonly property bool hasGpu: !!(stats && stats.gpu && stats.gpu.util !== undefined)
    readonly property var st: stats || ({})

    // Bouton update cliquable : lance scripts/update.sh, état affiché ici.
    property string updateState: "Prêt"
    property bool updateRunning: false
    Process {
        id: updateProc
        command: ["bash", Quickshell.env("HOME") + "/.config/scripts/update.sh"]
        stderr: StdioCollector {
            onStreamFinished: {
                var t = (this.text || "").trim();
                if (t.length)
                    sysPage.updateState = t.split("\n").pop();
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = (this.text || "").trim().split("\n").filter(function (l) { return l.trim().length; });
                for (var i = 0; i < lines.length; ++i)
                    if (/Refus|Échec|partiel|Déjà à jour|Update terminé/.test(lines[i]))
                        sysPage.updateState = lines[i];
                if (!lines.length)
                    sysPage.updateState = "Aucune sortie";
            }
        }
        onExited: function (code, status) {
            sysPage.updateRunning = false;
            if (code !== 0)
                sysPage.updateState = "Échec ou dégradé (code " + code + ") — " + sysPage.updateState;
        }
    }

    // Même empilement serré que la page Outils (brief bugs §4) : Column, écart
    // Theme.spacing, aucune carte étirée sur la hauteur restante.
    Column {
        id: cards
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Theme.spacing

        GlassCard {
            // Hauteur naturelle du contenu (jauges + sparklines) : la carte
            // n'occupe plus un bloc de 260 px à moitié vide.
            width: cards.width
            title: "Utilisation"
            subtitle: "Processeur · Mémoire · Carte graphique"

            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 18

                Gauge {
                    pct: sysPage.hasCpu ? sysPage.st.cpu : 0
                    strokeColor: Theme.accent
                    label: "Processeur"
                    textColor: Theme.ink
                    labelColor: Theme.inkDim
                }
                Gauge {
                    pct: sysPage.hasRam ? sysPage.st.ram.pct : 0
                    strokeColor: Theme.accent2
                    label: "Mémoire"
                    textColor: Theme.ink
                    labelColor: Theme.inkDim
                }
                Gauge {
                    pct: sysPage.hasGpu ? sysPage.st.gpu.util : 0
                    strokeColor: Theme.warn
                    label: "Carte graph."
                    textColor: Theme.ink
                    labelColor: Theme.inkDim
                    showPct: sysPage.hasGpu
                }

                // « Non mesuré » plutôt que « 0 % » quand la sonde ne donne rien.
                Text {
                    visible: !sysPage.hasGpu
                    text: "Non mesuré"
                    color: Theme.inkDim
                    font.pixelSize: 10
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 6

                    Repeater {
                        model: [
                            { label: "Mém. vidéo", key: "vram", color: Theme.accent2 },
                            { label: "Temp. proc.", key: "cpu_temp", color: Theme.hot },
                            { label: "Temp. carte", key: "gpu_temp", color: Theme.warn },
                            { label: "Réseau", key: "down", color: Theme.accent }
                        ]
                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                text: modelData.label
                                font.pixelSize: 10
                                color: Theme.inkDim
                                Layout.preferredWidth: 78
                                elide: Text.ElideRight
                            }
                            Sparkline {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 24
                                hist: (sysPage.stats && sysPage.stats.history
                                       && sysPage.stats.history[modelData.key])
                                      ? sysPage.stats.history[modelData.key] : []
                                lineColor: modelData.color
                            }
                        }
                    }
                }
            }
        }

        GlassCard {
            width: cards.width
            title: "Mise à jour"
            subtitle: "Sasquatch · sans fermer la session"
            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                Rectangle {
                    Layout.preferredWidth: 150
                    Layout.preferredHeight: 36
                    radius: 18
                    color: sysPage.updateRunning ? Theme.inkDim : Theme.accent
                    Text {
                        anchors.centerIn: parent
                        text: sysPage.updateRunning ? "En cours…" : "Mettre à jour"
                        color: Theme.bg
                        font.pixelSize: 12
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: !sysPage.updateRunning
                        onClicked: {
                            sysPage.updateRunning = true;
                            sysPage.updateState = "Mise à jour en cours…";
                            updateProc.running = true;
                        }
                    }
                }
                Text {
                    Layout.fillWidth: true
                    text: sysPage.updateState
                    color: Theme.inkDim
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                }
            }
        }

        GlassCard {
            width: cards.width
            title: "Machine"
            subtitle: sysPage.info.distro || "—"

            RowLayout {
                Layout.fillWidth: true
                spacing: 18

                Repeater {
                    model: [
                        { k: "Processeur", v: sysPage.info.cpu || "—" },
                        { k: "Noyau", v: sysPage.info.kernel || "—" },
                        { k: "Session", v: sysPage.info.uptime || "—" }
                    ]
                    delegate: ColumnLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 1
                        Text { text: modelData.k; color: Theme.inkDim; font.pixelSize: 9 }
                        Text {
                            text: modelData.v
                            color: Theme.ink
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }
                }
            }
        }

    }
}
