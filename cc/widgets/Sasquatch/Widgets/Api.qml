// Api.qml — singleton : SEUL point d'entrée HTTP du système de widgets (CC 8765).
//
// Règle (brief §2) : un widget ne fait AUCUN XMLHttpRequest lui-même. Il lit
// Theme / Env / Music, qui passent par ce singleton.
// Règle : une panne du serveur ne casse jamais le shell — `online` passe à
// faux, l'appelant reçoit `null` et garde ses valeurs précédentes.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: api

    // Surcharge de TEST (harnais, machine où 8765 est occupé par un autre
    // utilisateur) : SASQUATCH_CC_URL=http://127.0.0.1:8799. Sans variable,
    // c'est l'adresse du service — comportement inchangé.
    readonly property string base: {
        var v = Quickshell.env("SASQUATCH_CC_URL");
        return (typeof v === "string" && v.length > 0) ? v : "http://127.0.0.1:8765";
    }

    // ── Token par installation (chantier sécurité) ────────────────────────
    // Généré au 1er lancement par les serveurs dans
    // $XDG_STATE_HOME/sasquatch/token (0600, hors dépôt). Envoyé en en-tête
    // X-Sasquatch-Token sur CHAQUE requête (les routes libres l'ignorent ; les
    // POST et les GET sensibles l'exigent). FileView = lecture locale, pas
    // d'XHR file://, AUCUN Timer / poll : `watchChanges` s'appuie sur inotify,
    // et un 403 force une relecture au prochain appel.
    readonly property string tokenPath: {
        var st = Quickshell.env("XDG_STATE_HOME");
        if (typeof st !== "string" || st.length === 0)
            st = Quickshell.env("HOME") + "/.local/state";
        return st + "/sasquatch/token";
    }
    property string _token: ""
    property FileView tokenFile: FileView {
        path: api.tokenPath
        blockLoading: true
        watchChanges: true
        onFileChanged: {
            api._token = "";
            reload();
        }
    }

    function _readToken() {
        if (api._token.length > 0)
            return api._token;
        var t = "";
        try {
            t = String(api.tokenFile.text() || "").trim();
        } catch (e) {
            // fichier pas encore créé (serveur en cours de démarrage) :
            // on retentera au prochain appel, sans rien casser.
            t = "";
        }
        api._token = t;
        return t;
    }

    // État observable (le harnais affiche `online` : preuve que le serveur vit).
    property bool online: false
    property string lastError: ""
    property int okCount: 0
    property int failCount: 0
    property int lastStatus: 0
    // Motif du dernier échec : le `error` du serveur serait sinon perdu
    // (les appelants reçoivent `null`).
    property string lastReason: ""

    // ── Transport ─────────────────────────────────────────────────────────
    // `retries` : un GET est retenté une fois (démarrage du serveur), un POST
    // jamais (on ne veut pas rejouer une écriture).
    // `timeoutMs` : optionnel (défaut 3000). Les routes OCR/IA (imgsearch,
    // translate, finder) répondent en dizaines de secondes : sans ce paramètre
    // le POST était coupé avant la réponse (v1c-1).
    function _call(method, path, body, cb, retries, timeoutMs) {
        var left = (retries === undefined) ? 0 : retries;
        var xhr = new XMLHttpRequest();
        xhr.timeout = (typeof timeoutMs === "number" && timeoutMs > 0) ? timeoutMs : 3000;
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            var data = null;
            try {
                data = JSON.parse(xhr.responseText);
            } catch (e) {
                data = null;
            }
            api.lastStatus = xhr.status;
            if (xhr.status === 403) {
                // token périmé (rotation) ou absent : relu au prochain appel.
                api._token = "";
                try {
                    api.tokenFile.reload();
                } catch (e) {}
            }
            if (xhr.status >= 200 && xhr.status < 300 && data !== null) {
                api.online = true;
                api.okCount += 1;
                api.lastError = "";
                if (cb)
                    cb(data);
                return;
            }
            if (left > 0) {
                // timeoutMs transmis : sans lui, la relance retombait sur le
                // défaut 3000 ms et coupait les routes lentes.
                api._call(method, path, body, cb, left - 1, timeoutMs);
                return;
            }
            api.failCount += 1;
            api.lastReason = (data && data.error) ? String(data.error)
                             : (xhr.status === 0 ? "" : "HTTP " + xhr.status);
            if (xhr.status === 0)
                api.online = false;
            api.lastError = method + " " + path + " → " + xhr.status;
            if (cb)
                cb(null);
        };
        xhr.open(method, api.base + path);
        var tok = api._readToken();
        if (tok.length > 0)
            xhr.setRequestHeader("X-Sasquatch-Token", tok);
        if (method === "POST") {
            xhr.setRequestHeader("Content-Type", "application/json");
            xhr.send(JSON.stringify(body || {}));
        } else {
            xhr.send(null);
        }
    }

    function get(path, cb, timeoutMs) {
        api._call("GET", path, null, cb, 1, timeoutMs);
    }

    function post(path, body, cb, timeoutMs) {
        api._call("POST", path, body || {}, cb, 0, timeoutMs);
    }
}
