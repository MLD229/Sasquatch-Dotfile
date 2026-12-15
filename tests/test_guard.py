"""Tests de cc/sasquatch_guard.py — stdlib uniquement, hors Hyprland/QML.

    python3 -m unittest discover -s tests -v
"""

import http.client
import json
import os
import socket
import stat
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "cc"))
import sasquatch_guard as guard  # noqa: E402


class Harness(guard.GuardMixin, BaseHTTPRequestHandler):
    """Même câblage que les 4 vrais serveurs."""
    protocol_version = "HTTP/1.1"
    SENSITIVE_GET = frozenset({"/api/secret"})
    BODY_TOKEN_POST = frozenset({"/api/bridge"})
    EXTENSION_ORIGIN_POST = frozenset({"/api/bridge"})
    MAX_BODY_BY_PATH = {"/api/bridge": 256}
    timeout = 1                                  # tests rapides (corps tronqué)

    def log_message(self, *a):
        pass

    def _json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def route_get(self):
        if self.path == "/api/boom":
            raise RuntimeError("bug de route")
        self._json({"ok": True, "path": self.path})

    def route_post(self):
        name = guard.opt_str(self.json_body, "name", "")      # peut lever 400
        self._json({"ok": True, "name": name})


class GuardBase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory()
        cls._old = os.environ.get("XDG_STATE_HOME")
        os.environ["XDG_STATE_HOME"] = cls._tmp.name
        cls.token = guard.ensure_token()
        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), Harness)
        cls.srv.daemon_threads = True
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()
        if cls._old is None:
            os.environ.pop("XDG_STATE_HOME", None)
        else:
            os.environ["XDG_STATE_HOME"] = cls._old
        cls._tmp.cleanup()

    # -- helpers ----------------------------------------------------------
    def req(self, method, path, body=None, headers=None, host="default",
            raw_body=None):
        """Requête avec contrôle total des en-têtes (Host inclus)."""
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            c.putrequest(method, path, skip_host=True,
                         skip_accept_encoding=True)
            c.putheader("Host", ("127.0.0.1:%d" % self.port)
                        if host == "default" else host)
            payload = raw_body
            if payload is None and body is not None:
                payload = json.dumps(body).encode()
            for k, v in (headers or {}).items():
                c.putheader(k, v)
            if payload is not None and "Content-Length" not in (headers or {}):
                c.putheader("Content-Length", str(len(payload)))
            c.endheaders(payload)
            r = c.getresponse()
            data = r.read()
            try:
                parsed = json.loads(data)
            except ValueError:
                parsed = None
            return r.status, parsed
        finally:
            c.close()

    def tok(self, extra=None):
        h = {guard.TOKEN_HEADER: self.token, "Content-Type": "application/json"}
        h.update(extra or {})
        return h

    def alive(self):
        """Le serveur répond encore normalement (aucun thread/serveur cassé)."""
        st, _ = self.req("GET", "/api/health")
        self.assertEqual(st, 200)


class TestOriginHostFetch(GuardBase):
    def test_origin_etrangere_rejetee_403(self):
        st, js = self.req("POST", "/api/x", {"name": "a"},
                          self.tok({"Origin": "http://evil.example"}))
        self.assertEqual(st, 403)
        self.assertEqual(js["code"], "bad_origin")
        self.assertFalse(js["ok"])

    def test_origin_null_et_pieges_rejetes(self):
        for o in ("null", "http://127.0.0.1.evil.com", "http://localhost@evil.com",
                  "https://evil.com:80", "ftp://127.0.0.1"):
            st, _ = self.req("POST", "/api/x", {}, self.tok({"Origin": o}))
            self.assertEqual(st, 403, o)

    def test_origin_locale_acceptee_avec_token(self):
        st, _ = self.req("POST", "/api/x", {"name": "a"},
                         self.tok({"Origin": "http://127.0.0.1:3000"}))
        self.assertEqual(st, 200)

    def test_origin_etrangere_rejetee_aussi_en_get(self):
        st, _ = self.req("GET", "/api/health",
                         headers={"Origin": "https://evil.example"})
        self.assertEqual(st, 403)

    def test_host_etranger_rejete_403_en_lecture(self):
        for h in ("evil.example", "evil.example:%d" % self.port,
                  "127.0.0.1:1", "127.0.0.1", "localhost.evil.com:%d" % self.port):
            st, js = self.req("GET", "/api/health", host=h)
            self.assertEqual(st, 403, h)
            self.assertEqual(js["code"], "bad_host")

    def test_host_localhost_accepte(self):
        st, _ = self.req("GET", "/api/health", host="localhost:%d" % self.port)
        self.assertEqual(st, 200)

    def test_sec_fetch_site_cross_site_rejete_sur_route_mutante(self):
        for site in ("cross-site", "same-site"):
            st, js = self.req("POST", "/api/x", {},
                              self.tok({"Sec-Fetch-Site": site}))
            self.assertEqual(st, 403, site)
            self.assertEqual(js["code"], "cross_site")

    def test_sec_fetch_same_origin_ou_none_accepte(self):
        for site in ("same-origin", "none"):
            st, _ = self.req("POST", "/api/x", {"name": "a"},
                             self.tok({"Sec-Fetch-Site": site}))
            self.assertEqual(st, 200, site)

    def test_sec_fetch_cross_site_rejete_sur_get_sensible_pas_sur_get_libre(self):
        st, _ = self.req("GET", "/api/secret",
                         headers={guard.TOKEN_HEADER: self.token,
                                  "Sec-Fetch-Site": "cross-site"})
        self.assertEqual(st, 403)
        st, _ = self.req("GET", "/api/health",
                         headers={"Sec-Fetch-Site": "cross-site"})
        self.assertEqual(st, 200)       # lecture libre : <img> QML/navigateur ok

    def test_cible_ambigue_ne_contourne_pas_le_token(self):
        # http.server (3.12) réduit déjà « //x » en « /x » ; la garde juge le
        # même chemin que celui que la route verra → toujours 403 sans token.
        st, _ = self.req("GET", "//api/secret")
        self.assertEqual(st, 403)
        # forme absolue : refusée net (le routeur et la garde liraient
        # des chemins différents).
        st, js = self.req("GET", "http://127.0.0.1:%d/api/secret" % self.port)
        self.assertEqual((st, js["code"]), (400, "bad_target"))


class TestToken(GuardBase):
    def test_client_local_sans_token_rejete_403_sur_route_sensible(self):
        st, js = self.req("POST", "/api/x", {"name": "a"})
        self.assertEqual((st, js["code"]), (403, "missing_token"))
        st, js = self.req("GET", "/api/secret")
        self.assertEqual((st, js["code"]), (403, "missing_token"))

    def test_mauvais_token_403(self):
        st, js = self.req("POST", "/api/x", {}, {guard.TOKEN_HEADER: "x" * 43})
        self.assertEqual((st, js["code"]), (403, "bad_token"))

    def test_client_local_avec_token_ok(self):
        st, js = self.req("POST", "/api/x", {"name": "ok"}, self.tok())
        self.assertEqual((st, js["name"]), (200, "ok"))
        st, _ = self.req("GET", "/api/secret", headers=self.tok())
        self.assertEqual(st, 200)

    def test_lecture_non_sensible_locale_ok_sans_token(self):
        st, js = self.req("GET", "/api/health")
        self.assertEqual(st, 200)
        self.assertTrue(js["ok"])

    def test_route_inconnue_en_post_sans_token_est_403_pas_404(self):
        st, _ = self.req("POST", "/api/n-existe-pas", {})
        self.assertEqual(st, 403)

    def test_pont_web_token_dans_le_corps_et_origine_extension(self):
        ext = {"Origin": "chrome-extension://abcdefghijklmnop"}
        st, _ = self.req("POST", "/api/bridge", {"token": self.token}, ext)
        self.assertEqual(st, 200)
        st, js = self.req("POST", "/api/bridge", {"token": "faux"}, ext)
        self.assertEqual((st, js["code"]), (403, "bad_token"))
        st, _ = self.req("POST", "/api/bridge", {}, ext)
        self.assertEqual(st, 403)
        # Une origine d'extension n'ouvre RIEN d'autre que la route du pont.
        st, js = self.req("POST", "/api/x", {"name": "a"},
                          self.tok(ext))
        self.assertEqual((st, js["code"]), (403, "bad_origin"))
        st, _ = self.req("GET", "/api/health", headers=ext)
        self.assertEqual(st, 403)

    def test_pont_web_corps_limite_par_route(self):
        st, js = self.req("POST", "/api/bridge",
                          {"token": self.token, "pad": "a" * 1000})
        self.assertEqual((st, js["code"]), (413, "body_too_large"))

    def test_token_unique_0600_et_stable(self):
        path = guard.token_path()
        self.assertTrue(path.startswith(self._tmp.name))
        mode = stat.S_IMODE(os.stat(path).st_mode)
        self.assertEqual(mode, 0o600)
        self.assertEqual(guard.load_token(create=True), self.token)
        self.assertGreaterEqual(len(self.token), 32)

    def test_creation_concurrente_un_seul_token(self):
        with tempfile.TemporaryDirectory() as d:
            old = os.environ["XDG_STATE_HOME"]
            os.environ["XDG_STATE_HOME"] = d
            try:
                out, barrier = [], threading.Barrier(8)

                def go():
                    barrier.wait()
                    out.append(guard.load_token(create=True))
                ts = [threading.Thread(target=go) for _ in range(8)]
                [t.start() for t in ts]
                [t.join() for t in ts]
                self.assertEqual(len(set(out)), 1)
                self.assertIsNotNone(out[0])
                self.assertEqual(os.listdir(os.path.join(d, "sasquatch")),
                                 ["token"])          # aucun .tmp résiduel
            finally:
                os.environ["XDG_STATE_HOME"] = old

    def test_token_invalide_ou_permissif_echoue_ferme(self):
        with tempfile.TemporaryDirectory() as d:
            old = os.environ["XDG_STATE_HOME"]
            os.environ["XDG_STATE_HOME"] = d
            try:
                os.makedirs(os.path.join(d, "sasquatch"))
                p = guard.token_path()
                with open(p, "w") as f:
                    f.write("trop-court")
                self.assertIsNone(guard.load_token(create=True))   # pas écrasé
                with open(p) as f:
                    self.assertEqual(f.read(), "trop-court")
            finally:
                os.environ["XDG_STATE_HOME"] = old

    def test_rotation_prise_en_compte_sans_redemarrage(self):
        with tempfile.TemporaryDirectory() as d:
            old = os.environ["XDG_STATE_HOME"]
            os.environ["XDG_STATE_HOME"] = d
            try:
                t1 = guard.current_token()
                os.unlink(guard.token_path())
                t2 = guard.current_token()
                self.assertNotEqual(t1, t2)
                self.assertTrue(guard.token_ok(t2))
                self.assertFalse(guard.token_ok(t1))
            finally:
                os.environ["XDG_STATE_HOME"] = old


class TestEntrees(GuardBase):
    def test_corps_trop_gros_rejete_sans_le_lire(self):
        # Content-Length annoncé 2 Mio, on n'envoie quasi rien : doit répondre
        # tout de suite (413), pas attendre le corps.
        t0 = time.time()
        st, js = self.req("POST", "/api/x", None,
                          self.tok({"Content-Length": str(2 * 1024 * 1024)}))
        self.assertEqual(st, 413)
        self.assertEqual(js["code"], "body_too_large")
        self.assertLess(time.time() - t0, 3)
        self.alive()

    def test_json_liste_nombre_chaine_null_rejetes_400(self):
        for raw in (b"[1,2]", b"42", b'"x"', b"null", b"true"):
            st, js = self.req("POST", "/api/x", headers=self.tok(), raw_body=raw)
            self.assertEqual(st, 400, raw)
            self.assertEqual(js["code"], "bad_json")
        self.alive()

    def test_json_invalide_utf8_invalide_et_infinity(self):
        for raw in (b"{oops", b"\xff\xfe{}", b"{" * 50000):
            st, js = self.req("POST", "/api/x", headers=self.tok(), raw_body=raw)
            self.assertEqual(st, 400, raw[:10])
        self.alive()

    def test_content_length_invalide_rejete_sans_crash(self):
        for bad in ("abc", "-5", "1.5", "0x10", "", "9" * 30, "1e3"):
            st, js = self.req("POST", "/api/x", headers=self.tok(
                {"Content-Length": bad}), raw_body=b"")
            self.assertEqual(st, 400, repr(bad))
            self.assertEqual(js["code"], "bad_content_length")
        self.alive()

    def test_content_length_duplique_et_transfer_encoding(self):
        s = socket.create_connection(("127.0.0.1", self.port), timeout=3)
        s.sendall(("POST /api/x HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n%s: %s\r\n"
                   "Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}"
                   % (self.port, guard.TOKEN_HEADER, self.token)).encode())
        self.assertIn(b" 400 ", s.recv(4096).split(b"\r\n")[0] + b" ")
        s.close()
        s = socket.create_connection(("127.0.0.1", self.port), timeout=3)
        s.sendall(("POST /api/x HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n%s: %s\r\n"
                   "Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n"
                   % (self.port, guard.TOKEN_HEADER, self.token)).encode())
        self.assertIn(b" 400 ", s.recv(4096).split(b"\r\n")[0] + b" ")
        s.close()
        self.alive()

    def test_corps_tronque_ne_bloque_pas_un_thread(self):
        s = socket.create_connection(("127.0.0.1", self.port), timeout=5)
        s.sendall(("POST /api/x HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n%s: %s\r\n"
                   "Content-Length: 100\r\n\r\n{\"a\":"
                   % (self.port, guard.TOKEN_HEADER, self.token)).encode())
        t0 = time.time()
        first = s.recv(4096).split(b"\r\n")[0]       # le serveur abandonne (timeout=1)
        self.assertIn(b"400", first)
        self.assertLess(time.time() - t0, 4)
        s.close()
        self.alive()

    def test_champ_mal_type_400_explicite_sans_crash(self):
        for v in (123, [1], {"a": 1}, True, 1.5):
            st, js = self.req("POST", "/api/x", {"name": v}, self.tok())
            self.assertEqual(st, 400, v)
            self.assertEqual(js["code"], "bad_input")
        self.alive()

    def test_erreur_de_route_donne_500_json_pas_une_connexion_coupee(self):
        st, js = self.req("GET", "/api/boom")
        self.assertEqual((st, js["code"]), (500, "internal_error"))
        self.alive()

    def test_get_avec_corps_refuse(self):
        st, _ = self.req("GET", "/api/health", None,
                         {"Content-Length": "5"}, raw_body=b"hello")
        self.assertEqual(st, 400)


class TestValidateurs(unittest.TestCase):
    def test_opt_str(self):
        self.assertEqual(guard.opt_str({"a": " x "}, "a"), "x")
        self.assertEqual(guard.opt_str({}, "a", None), None)
        for bad in (1, [], {}, True):
            with self.assertRaises(guard.Rejected):
                guard.opt_str({"a": bad}, "a")
        with self.assertRaises(guard.Rejected):
            guard.opt_str({"a": "x\ny"}, "a")
        self.assertEqual(guard.opt_str({"a": "x\ny"}, "a", allow_ctl=True), "x\ny")
        with self.assertRaises(guard.Rejected):
            guard.opt_str({"a": "x" * 11}, "a", max_len=10)
        with self.assertRaises(guard.Rejected):
            guard.opt_str({"a": "zz"}, "a", pattern=r"#[0-9a-f]{6}")

    def test_opt_num_bool_id(self):
        self.assertEqual(guard.opt_num({"v": 5}, "v", lo=0, hi=10), 5)
        for bad in ("5", True, [5], float("nan"), float("inf"), 11, -1):
            with self.assertRaises(guard.Rejected):
                guard.opt_num({"v": bad}, "v", lo=0, hi=10)
        with self.assertRaises(guard.Rejected):
            guard.opt_bool({"b": 1}, "b")
        self.assertEqual(guard.opt_id({"i": "12"}, "i"), "12")
        for bad in ([1], {}, True, "x" * 65):
            with self.assertRaises(guard.Rejected):
                guard.opt_id({"i": bad}, "i")


if __name__ == "__main__":
    unittest.main()
