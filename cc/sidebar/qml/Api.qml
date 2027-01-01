// Api — appels HTTP locaux avec le token par installation. Copie identique
// dans les deux sidebars.
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: api

    property string base: ""
    property int timeout: 4000

    property FileView _token: FileView {
        path: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state"))
              + "/sasquatch/token"
        blockLoading: true
        watchChanges: true
        onFileChanged: reload()
    }
    function token() {
        try { return String(api._token.text() || "").trim(); } catch (e) { return ""; }
    }

    // Requête ouverte, en-têtes posés (le flux NDJSON d'aiko s'en sert).
    function open(method, path) {
        var xhr = new XMLHttpRequest();
        xhr.open(method, api.base + path);
        var tok = api.token();
        if (tok.length > 0)
            xhr.setRequestHeader("X-Sasquatch-Token", tok);
        return xhr;
    }
    // cb(données ou null, statut HTTP)
    function call(method, path, body, cb) {
        var xhr = api.open(method, path);
        xhr.timeout = api.timeout;
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            var data = null;
            try { data = JSON.parse(xhr.responseText); } catch (e) { data = null; }
            if (cb)
                cb(data, xhr.status);
        };
        if (body !== null && body !== undefined) {
            xhr.setRequestHeader("Content-Type", "application/json");
            xhr.send(JSON.stringify(body));
        } else {
            xhr.send(null);
        }
    }
}
