// Lang — langue de l'interface : la MÊME que le reste du système
// (settings.json → lang.mode, comme scripts/apply-lang.sh). Aucun réglage
// nouveau, aucun poll : lecture + inotify.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: lang

    property string mode: "ja"
    readonly property bool ja: lang.mode !== "fr"

    function t(kana, fr) { return lang.ja ? kana : fr; }

    function read(txt) {
        try {
            var d = JSON.parse(txt);
            lang.mode = (d && d.lang && d.lang.mode === "fr") ? "fr" : "ja";
        } catch (e) {
            // fichier absent ou en cours d'écriture : on garde la langue courante
        }
    }

    property FileView file: FileView {
        path: Quickshell.env("HOME") + "/.config/settings/settings.json"
        blockLoading: true
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onTextChanged: lang.read(text())
        onLoaded: lang.read(text())
    }
}
