// Surface.qml — singleton NEUTRE : registre des surfaces d'accueil visibles.
//
// Il ne dépend de rien (ni Music, ni Env, ni Theme) : tout singleton qui veut
// savoir « le fond d'écran est-il vu ? » lit `Surface.visible`, sans jamais
// instancier un autre singleton.
//
// Deux entrées indépendantes :
//   - set(clé, on)          : un hôte déclare sa surface visible / cachée
//                             (WidgetHost, CC) ;
//   - setCovered(clé, on)   : un écran est recouvert par une fenêtre plein
//                             écran (shell.qml). `canvas.visible` reste vrai
//                             dans ce cas : seule cette entrée le voit.
// `visible` est vrai si au moins une surface est montrée ET que tous les
// écrans enregistrés ne sont pas recouverts. Aucune surface enregistrée =
// visible (un hôte qui n'appelle pas set() garde l'ancien comportement).
pragma Singleton
import QtQuick

QtObject {
    id: surface

    property var keys: ({})
    property int total: 0
    property int shown: 0
    property var coverKeys: ({})
    property int coverTotal: 0
    property int coverShown: 0

    // Écrit UNE seule fois par changement (pas de liaison sur les compteurs) :
    // pas d'état intermédiaire, donc pas de stop/start parasite des timers.
    property bool visible: true
    readonly property bool covered: surface.coverTotal > 0 && surface.coverShown === surface.coverTotal

    function _put(map, key, on) {
        var copy = {};
        for (var a in map) {
            if (a !== key)
                copy[a] = map[a];
        }
        if (on !== undefined)
            copy[key] = on;
        return copy;
    }

    function _tally(map) {
        var t = 0;
        var s = 0;
        for (var k in map) {
            t += 1;
            if (map[k])
                s += 1;
        }
        return [t, s];
    }

    function _recompute() {
        var hostOk = (surface.total === 0) ? true : (surface.shown > 0);
        var cov = surface.coverTotal > 0 && surface.coverShown === surface.coverTotal;
        surface.visible = hostOk && !cov;
    }

    function set(key, on) {
        var k = "" + key;
        var v = !!on;
        if (surface.keys[k] === v)
            return;
        var m = surface._put(surface.keys, k, v);
        var c = surface._tally(m);
        surface.keys = m;
        surface.total = c[0];
        surface.shown = c[1];
        surface._recompute();
    }

    function drop(key) {
        var k = "" + key;
        if (!surface.keys.hasOwnProperty(k))
            return;
        var m = surface._put(surface.keys, k, undefined);
        var c = surface._tally(m);
        surface.keys = m;
        surface.total = c[0];
        surface.shown = c[1];
        surface._recompute();
    }

    function setCovered(key, on) {
        var k = "" + key;
        var v = !!on;
        if (surface.coverKeys[k] === v)
            return;
        var m = surface._put(surface.coverKeys, k, v);
        var c = surface._tally(m);
        surface.coverKeys = m;
        surface.coverTotal = c[0];
        surface.coverShown = c[1];
        surface._recompute();
    }

    function dropCovered(key) {
        var k = "" + key;
        if (!surface.coverKeys.hasOwnProperty(k))
            return;
        var m = surface._put(surface.coverKeys, k, undefined);
        var c = surface._tally(m);
        surface.coverKeys = m;
        surface.coverTotal = c[0];
        surface.coverShown = c[1];
        surface._recompute();
    }
}
