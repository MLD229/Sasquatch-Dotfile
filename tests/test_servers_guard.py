"""Les 4 VRAIS serveurs (cc/server.py, cc/sidebar/server.py,
settings/settings.py, aiko/server.py), chargés depuis le dépôt, sur port
éphémère, avec leurs dépendances internes (metrics, mpd, clock, llm…) remplacées
par des stubs : on teste le câblage de la garde et la validation des champs,
pas Hyprland ni QML.

    python3 -m unittest discover -s tests -v

Sécurité des tests : aucune route qui lance un process, arrête le serveur
(/api/close, /api/shutdown) ou touche ~/.config n'est appelée AVEC un token.
Le token et les fichiers d'état vivent dans un dossier temporaire.
"""

import http.client
import importlib.util
import json
import os
import sys
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from unittest import mock

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "cc"))
import sasquatch_guard as guard  # noqa: E402
import web_bridge                # noqa: E402  (réel : on teste le pont)

TOKEN_HEADER = guard.TOKEN_HEADER


def stub(name, **attrs):
    m = mock.MagicMock(name=name)
    for k, v in attrs.items():
        setattr(m, k, v)
    return m


def load(modname, relpath, stubs):
    path = os.path.join(REPO, relpath)
    with mock.patch.dict(sys.modules, stubs):
        spec = importlib.util.spec_from_file_location(modname, path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
    return mod


def request(port, method, path, body=None, headers=None, host=None,
            raw_body=None):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        c.putrequest(method, path, skip_host=True, skip_accept_encoding=True)
        c.putheader("Host", host or "127.0.0.1:%d" % port)
        payload = raw_body
        if payload is None and body is not None:
            payload = json.dumps(body).encode()
        hdrs = dict(headers or {})
        for k, v in hdrs.items():
            c.putheader(k, v)
        if method == "POST" and "Content-Length" not in hdrs:
            c.putheader("Content-Length", str(len(payload or b"")))
        c.endheaders(payload)
        r = c.getresponse()
        data = r.read()
        try:
            return r.status, json.loads(data)
        except ValueError:
            return r.status, None
    finally:
        c.close()


class ServerCase:
    """Tests communs aux 4 serveurs (mélangé à unittest.TestCase)."""

    FREE_GET = "/api/health"
    GOOD_POST = ("/api/x", {})          # POST valide AVEC token → 200
    TYPE_POST = ("/api/x", {"a": []})   # POST à champ mal typé → 400
    SENSITIVE_GET = None                # GET qui exige le token (ou None)
    SENSITIVE_OK_BODY = None

    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory()
        cls._env = mock.patch.dict(os.environ, {"XDG_STATE_HOME": cls._tmp.name})
        cls._env.start()
        cls.token = guard.ensure_token()
        cls.mod = cls.build()
        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), cls.mod.Handler)
        cls.srv.daemon_threads = True
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()
        cls._env.stop()
        cls._tmp.cleanup()

    def r(self, *a, **kw):
        return request(self.port, *a, **kw)

    def th(self, extra=None):
        h = {TOKEN_HEADER: self.token, "Content-Type": "application/json"}
        h.update(extra or {})
        return h

    def alive(self):
        st, _ = self.r("GET", self.FREE_GET)
        self.assertEqual(st, 200)

    # ── les 9 exigences du brief, sur le vrai serveur ─────────────────────
    def test_origin_etrangere_403(self):
        path, body = self.GOOD_POST
        st, js = self.r("POST", path, body,
                        self.th({"Origin": "https://evil.example"}))
        self.assertEqual((st, js["code"]), (403, "bad_origin"))

    def test_host_etranger_403(self):
        st, js = self.r("GET", self.FREE_GET, host="evil.example:%d" % self.port)
        self.assertEqual((st, js["code"]), (403, "bad_host"))

    def test_sec_fetch_site_cross_site_403_sur_route_mutante(self):
        path, body = self.GOOD_POST
        st, js = self.r("POST", path, body,
                        self.th({"Sec-Fetch-Site": "cross-site"}))
        self.assertEqual((st, js["code"]), (403, "cross_site"))

    def test_local_sans_token_403_sur_route_sensible(self):
        path, body = self.GOOD_POST
        st, js = self.r("POST", path, body)
        self.assertEqual((st, js["code"]), (403, "missing_token"))
        if self.SENSITIVE_GET:
            st, js = self.r("GET", self.SENSITIVE_GET)
            self.assertEqual((st, js["code"]), (403, "missing_token"))

    def test_local_avec_token_ok(self):
        path, body = self.GOOD_POST
        st, js = self.r("POST", path, body, self.th())
        self.assertEqual(st, 200, js)
        if self.SENSITIVE_GET:
            st, _ = self.r("GET", self.SENSITIVE_GET,
                           headers={TOKEN_HEADER: self.token})
            self.assertEqual(st, 200)

    def test_lecture_non_sensible_locale_ok_sans_token(self):
        st, _ = self.r("GET", self.FREE_GET)
        self.assertEqual(st, 200)

    def test_corps_trop_gros_400_413(self):
        path, _ = self.GOOD_POST
        st, js = self.r("POST", path, None,
                        self.th({"Content-Length": str(2 * 1024 * 1024)}))
        self.assertEqual(st, 413)
        self.alive()

    def test_json_liste_400_sans_crash(self):
        path, _ = self.GOOD_POST
        for raw in (b"[1,2,3]", b"42", b'"x"', b"{oops"):
            st, js = self.r("POST", path, headers=self.th(), raw_body=raw)
            self.assertEqual(st, 400, raw)
        self.alive()

    def test_content_length_invalide_400_sans_crash(self):
        path, _ = self.GOOD_POST
        for bad in ("abc", "-5", "1.5", ""):
            st, js = self.r("POST", path, headers=self.th(
                {"Content-Length": bad}), raw_body=b"")
            self.assertEqual(st, 400, repr(bad))
        self.alive()

    def test_champ_mal_type_400(self):
        path, body = self.TYPE_POST
        st, js = self.r("POST", path, body, self.th())
        self.assertEqual((st, js["code"]), (400, "bad_input"), js)
        self.alive()


# ═══════════════════════════════════════════════════════════════════════════
class TestSettings(ServerCase, unittest.TestCase):
    GOOD_POST = ("/api/cc", {"cava": True})
    TYPE_POST = ("/api/keybinds", {"id": 5, "command": "exec, kitty"})

    @classmethod
    def build(cls):
        mod = load("settings_mod", "settings/settings.py", {})
        d = cls._tmp.name
        mod.SETTINGS_JSON = os.path.join(d, "settings.json")
        mod.KEYBINDS_USER_LUA = os.path.join(d, "keybinds-user.lua")
        mod.HYPRIDLE_CONF = os.path.join(d, "hypridle.conf")
        mod._run_theme_apply = lambda: True          # jamais le vrai script
        return mod

    def test_validation_des_champs(self):
        cases = [
            ("/api/keybinds", {"id": "abcd1234", "command": ["a"]}),
            ("/api/keybinds", {"id": "abcd1234", "command": "a\nb"}),
            ("/api/keybinds", {"id": "zz;rm", "command": "exec, kitty"}),
            ("/api/palette", {"accent": 5}),
            ("/api/palette", {"accent": "red;rm -rf /"}),
            ("/api/palette", {"accent2": "#12"}),
            ("/api/palette", {"mode": ["auto"]}),
            ("/api/clock", {"waybar_format": "{0.__class__}"}),
            ("/api/clock", {"lock_24h": "yes"}),
            ("/api/cc", {"ocr_lang": "-psm 0"}),
            ("/api/cc", {"ocr_lang": 7}),
            ("/api/bar", {"key": ["bar.width"], "value": 1}),     # TypeError avant
            ("/api/bar", {"key": "bar.width", "value": {"x": 1}}),
            ("/api/veille", {"dim_min": "abc"}),
            ("/api/system", {"animations": "oui"}),
        ]
        for path, body in cases:
            st, js = self.r("POST", path, body, self.th())
            self.assertEqual(st, 400, (path, body, js))
        self.alive()

    def test_palette_valide_est_stockee(self):
        st, js = self.r("POST", "/api/palette",
                        {"accent": "#88AAEE", "accent2": "#aa88ff80"}, self.th())
        self.assertEqual((st, js["ok"]), (200, True))
        with open(self.mod.SETTINGS_JSON) as f:
            pal = json.load(f)["palette"]
        self.assertEqual(pal["accent"], "#88AAEE")

    def test_clock_format_par_defaut_accepte(self):
        st, _ = self.r("POST", "/api/clock",
                       {"waybar_format": "\uf5d4  {:%H:%M   %d %b}"}, self.th())
        self.assertEqual(st, 200)

    def test_close_exige_le_token(self):
        st, js = self.r("POST", "/api/close", {})        # sans token : 403, pas d'exit
        self.assertEqual((st, js["code"]), (403, "missing_token"))


class TestSidebar(ServerCase, unittest.TestCase):
    GOOD_POST = ("/api/todo", {"action": "add", "text": "acheter du pain"})
    TYPE_POST = ("/api/todo", {"action": "add", "text": 12})
    SENSITIVE_GET = "/api/clipboard"

    @classmethod
    def build(cls):
        mod = load("sidebar_mod", "cc/sidebar/server.py",
                   {"clock": stub("clock"), "modes": stub("modes")})
        mod.STATE = mod._default_state()
        mod.CLOCK = mock.MagicMock()
        mod.MODES = mock.MagicMock()
        mod.save_state = lambda: None
        mod.clipboard_entries = lambda n=3: {"ok": True, "items": []}
        return mod

    def test_validation_des_champs(self):
        cases = [
            ("/api/system", {"target": "volume", "value": [1]}),
            ("/api/system", {"target": "volume", "value": "50"}),
            ("/api/system", {"target": 5, "value": 10}),
            ("/api/timer", {"action": "start", "seconds": "x"}),
            ("/api/alarm", {"action": "del", "id": {"a": 1}}),
            ("/api/modes", {"mode": "dnd", "on": "true"}),
            ("/api/media", {"action": 3}),
            ("/api/action", {"name": "clipboard_copy", "id": "--help"}),
            ("/api/action", {"name": "clipboard_copy", "id": [1]}),
        ]
        for path, body in cases:
            st, js = self.r("POST", path, body, self.th())
            self.assertEqual(st, 400, (path, body, js))
        st, _ = self.r("GET", "/api/state?since=abc", None, self.th())  # /api/state exige le token
        self.assertEqual(st, 400)
        self.alive()

    def test_todo_valide_persiste_en_memoire(self):
        st, js = self.r("POST", "/api/todo",
                        {"action": "add", "text": "ok"}, self.th())
        self.assertEqual((st, js["ok"]), (200, True))


class TestAiko(ServerCase, unittest.TestCase):
    FREE_GET = "/api/context"
    GOOD_POST = ("/api/new", {})
    TYPE_POST = ("/api/chat", {"text": 123})

    @classmethod
    def build(cls):
        llm = stub("llm",
                   load_models=lambda: {"profiles": {"rapide": {"label": "R"}},
                                        "default": "rapide"},
                   resolve_profile=lambda cfg: ("rapide", ""),
                   PREFS_FILE="/nonexistent/prefs.json", MODELS_DIR="/nonexistent")
        return load("aiko_mod", "aiko/server.py", {"llm": llm})

    def test_validation_des_champs(self):
        cases = [
            ("/api/chat", {"text": ["a"]}),
            ("/api/chat", {"text": "x" * 16001}),
            ("/api/chat", {"text": "salut", "inject_context": "oui"}),
            ("/api/chat", {"text": "salut", "profile": 5}),
            ("/api/model", {"profile": ["rapide"]}),
        ]
        for path, body in cases:
            st, js = self.r("POST", path, body, self.th())
            self.assertEqual(st, 400, (path, body, js))
        self.alive()

    def test_toutes_les_routes_post_exigent_le_token(self):
        for path in ("/api/chat", "/api/stop", "/api/new", "/api/model",
                     "/api/shutdown"):
            st, js = self.r("POST", path, {"text": "x"})
            self.assertEqual((st, js["code"]), (403, "missing_token"), path)


class TestCC(ServerCase, unittest.TestCase):
    FREE_GET = "/"                      # page d'accueil HTML, aucune stub requise
    GOOD_POST = ("/api/notes", {"op": "add", "text": "note"})
    TYPE_POST = ("/api/tasks", {"action": 5})
    SENSITIVE_GET = "/api/notes"

    @classmethod
    def build(cls):
        notes = stub("notes", get=lambda: {"ok": True, "notes": [], "count": 0},
                     apply=lambda b: {"ok": True},
                     OpError=type("OpError", (Exception,), {}))
        names = ["metrics", "viz", "mpd", "player", "actions", "palette",
                 "sysinfo", "wallpaper", "playlist", "cava", "modes"]
        stubs = {n: stub(n) for n in names}
        stubs["config"] = stub("config", HOST="127.0.0.1", PORT=0)
        stubs["widgets_routes"] = stub("widgets_routes", PATH="/api/widgets")
        stubs["notes"] = notes
        # web_bridge : le VRAI module (réellement testé, token par installation)
        stubs["web_bridge"] = web_bridge
        return load("cc_server_mod", "cc/server.py", stubs)

    def test_validation_des_champs(self):
        cases = [
            ("/api/notes", {"op": 5}),
            ("/api/notes", {"op": "add", "text": ["x"]}),
            ("/api/modes", {"mode": "dnd", "on": "yes"}),
            ("/api/modes", {"mode": "bluesun", "on": True, "kelvin": "chaud"}),
            ("/api/notifications", {"op": "dismiss", "id": "-a"}),
            ("/api/notifications", {"op": "dismiss", "id": [1]}),
            ("/api/system/volume", {"v": "abc"}),      # coupait le son avant
            ("/api/system/volume", {"v": [1]}),
            ("/api/system/brightness", {"v": 1e999}),
            ("/api/music/source", {"name": 5}),
            ("/api/music/seek", {"pos": "x"}),
            ("/api/wallpaper/apply", {"file": []}),
            ("/api/wallpaper/folder", {"folder": 3}),
            ("/api/playlist/add", {"file": 5}),
            ("/api/playlist/load", {"folder": [], "random": True}),
            ("/api/playlist/seek", {"sec": "10"}),
            ("/api/imgsearch", {"q": 123}),
        ]
        for path, body in cases:
            st, js = self.r("POST", path, body, self.th())
            self.assertEqual(st, 400, (path, body, js))
        st, _ = self.r("POST", "/api/system/volume", headers=self.th(),
                       raw_body=b'{"v": Infinity}')
        self.assertEqual(st, 400)
        self.alive()

    # ── pont web (token par installation, plus de secret dans le dépôt) ──
    EXT = {"Origin": "chrome-extension://abcdefghijklmnopabcdefghijklmnop"}

    def push(self, token, **extra):
        body = {"token": token, "title": "T", "playing": True,
                "position": 1.0, "duration": 10.0}
        body.update(extra)
        return self.r("POST", "/api/music/web", body, dict(self.EXT))

    def test_pont_web_token_installation_ok(self):
        st, js = self.push(self.token)
        self.assertEqual((st, js), (200, {"command": None}))
        self.assertEqual(web_bridge.web_status()["title"], "T")

    def test_pont_web_ancien_token_du_depot_refuse(self):
        for old in ("changeme", "sasquatch", "x" * 43, "", None, 5):
            st, js = self.push(old)
            self.assertEqual(st, 403, old)

    def test_pont_web_header_token_accepte_aussi(self):
        st, js = self.r("POST", "/api/music/web", {"title": "H"},
                        {TOKEN_HEADER: self.token, **self.EXT})
        self.assertEqual(st, 200, js)

    def test_pont_web_corps_64kio(self):
        st, js = self.push(self.token, pad="a" * 70000)
        self.assertEqual((st, js["code"]), (413, "body_too_large"))

    def test_pont_web_art_non_http_neutralisee(self):
        self.push(self.token, art="file:///etc/passwd", url="javascript:alert(1)")
        s = web_bridge.web_status()
        self.assertIsNone(s["art"])
        self.assertIsNone(s["file"])
        self.push(self.token, art="https://i.ytimg.com/vi/x/0.jpg")
        self.assertTrue(web_bridge.web_status()["art"].startswith("/albumart?url="))

    def test_origine_extension_refusee_hors_pont(self):
        st, js = self.r("POST", "/api/notes", {"op": "add", "text": "x"},
                        {TOKEN_HEADER: self.token, **self.EXT})
        self.assertEqual((st, js["code"]), (403, "bad_origin"))

    def test_pont_desactive_si_token_indisponible(self):
        with mock.patch.object(guard, "current_token", return_value=None):
            st, js = self.push(self.token)
            self.assertEqual((st, js["code"]), (403, "token_unavailable"))

    def test_config_py_ne_contient_plus_de_secret(self):
        path = os.path.join(REPO, "cc", "config.py")
        if not os.path.exists(path):
            self.skipTest("cc/config.py absent de ce dépôt de test")
        with open(path, encoding="utf-8") as f:
            self.assertNotIn("WEB_BRIDGE_TOKEN", f.read())


if __name__ == "__main__":
    unittest.main()
