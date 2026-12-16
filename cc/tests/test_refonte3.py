"""Tests refonte 3 (stdlib unittest) : façade player, fetch_art, Metrics lazy.

Lancer depuis la racine du dépôt :  python3 -m unittest cc/tests/test_refonte3.py -v
(ou, depuis cc/ :  python3 -m unittest tests.test_refonte3 -v)
"""
import os
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))      # cc/

import player            # noqa: E402
import player_art        # noqa: E402
import metrics as metrics_mod  # noqa: E402

PUBLIC = ("now_playing", "toggle", "next_track", "prev_track", "stop", "seek",
          "fetch_art", "music_sources", "set_source")
NONE_KEYS = {"source", "player", "playing", "paused", "title", "artist", "album",
             "file", "volume", "elapsed", "duration", "art"}
IDLE_MPD = {"playing": False, "paused": False, "title": None, "artist": None,
            "album": None, "file": None, "volume": 0, "elapsed": 0, "duration": 0}


class PlayerFacade(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        pin = os.path.join(self.tmp.name, "music.json")
        self.patches = [
            mock.patch.object(player, "MUSIC_PIN_FILE", pin),
            mock.patch.object(player, "mpd_status", lambda: dict(IDLE_MPD)),
            mock.patch.object(player, "mpd_available", lambda: False),
            mock.patch.object(player, "web_status", lambda: None),
            mock.patch.object(player, "_pulse_streams", lambda: []),
        ]
        for p in self.patches:
            p.start()
        self.addCleanup(lambda: [p.stop() for p in self.patches])
        self.addCleanup(self.tmp.cleanup)

    def test_public_api_importable(self):
        for n in PUBLIC:
            self.assertTrue(callable(getattr(player, n)), n)
        # server.py importe ces noms tels quels
        ns = {}
        exec("from player import (now_playing, toggle, next_track, prev_track,"
             " stop, seek, fetch_art, music_sources, set_source)", ns)

    def test_now_playing_shape_without_sources(self):
        with mock.patch.object(player, "_mpris_players", lambda: []):
            st = player.now_playing()
        self.assertEqual(set(st), NONE_KEYS)
        self.assertEqual(st["source"], "none")
        self.assertFalse(st["playing"])

    def test_music_sources_shape_and_single_discovery(self):
        calls = []
        def fake():
            calls.append(1)
            return []
        with mock.patch.object(player, "_mpris_players", fake):
            doc = player.music_sources()
        self.assertEqual(set(doc), {"ok", "pinned", "pinnedActive", "sources", "active"})
        self.assertTrue(doc["ok"])
        self.assertEqual(doc["sources"], [])
        self.assertEqual(doc["pinned"], "")
        self.assertFalse(doc["pinnedActive"])
        self.assertEqual(set(doc["active"]), {"source", "player"})
        self.assertEqual(len(calls), 1, "une seule découverte MPRIS par appel")

    def test_set_source_unknown_and_auto(self):
        with mock.patch.object(player, "_mpris_players", lambda: []):
            r = player.set_source("mpris:nope")
            self.assertFalse(r["ok"])
            self.assertIn("source inconnue", r["error"])
            self.assertTrue(player.set_source("auto")["ok"])

    def test_patch_on_facade_reaches_submodule(self):
        # _run_playerctl est défini dans player_mpris : le patch façade doit
        # être vu par _mpris_players (c'est le rôle de _Facade).
        line = "\x1f".join(["brave", "Playing", "Titre", "Art", "Alb", "", "60000000", "1000000", ""])
        with mock.patch.object(player, "_run_playerctl", lambda *a, **k: line + "\n"):
            st = player.now_playing()
        self.assertEqual(st["source"], "mpris")
        self.assertEqual(st["player"], "brave")
        self.assertTrue(st["playing"])
        self.assertEqual(st["duration"], 60.0)
        # et restauré après le patch
        self.assertIs(player._run_playerctl, player.player_mpris._run_playerctl)

    def test_pin_roundtrip(self):
        line = "\x1f".join(["vlc", "Paused", "T", "", "", "", "0", "0", ""])
        with mock.patch.object(player, "_run_playerctl", lambda *a, **k: line + "\n"):
            r = player.set_source("mpris:vlc")
            self.assertTrue(r["ok"])
            self.assertEqual(r["pinned"], "mpris:vlc")
            self.assertTrue(r["pinnedActive"])


class FetchArt(unittest.TestCase):
    def setUp(self):
        # Aucune connexion réseau ne doit être tentée sur ces cas.
        def boom(*a, **k):
            raise AssertionError("connexion réseau tentée")
        p = mock.patch.object(player_art.socket, "socket", boom)
        p.start()
        self.addCleanup(p.stop)

    def test_private_and_special_urls_refused(self):
        for u in ("http://127.0.0.1/a.png", "http://10.0.0.5/a", "http://192.168.1.1/a",
                  "http://169.254.169.254/latest", "http://[::1]/a", "http://[::ffff:127.0.0.1]/a",
                  "http://localhost/a", "http://printer.local/a", "http://intranet/a",
                  "http://user:pw@example.com/a", "ftp://example.com/a", "javascript:1",
                  "", None, 42):
            self.assertIsNone(player.fetch_art(u), u)

    def test_hostname_resolving_to_private_refused(self):
        fake = [(2, 1, 6, "", ("127.0.0.1", 80))]
        with mock.patch.object(player_art.socket, "getaddrinfo", lambda *a, **k: fake):
            self.assertIsNone(player.fetch_art("http://evil.example.com/a.png"))
        mixed = [(2, 1, 6, "", ("93.184.216.34", 80)), (2, 1, 6, "", ("10.0.0.1", 80))]
        with mock.patch.object(player_art.socket, "getaddrinfo", lambda *a, **k: mixed):
            self.assertIsNone(player.fetch_art("http://mixed.example.com/a.png"))

    def test_ip_blocked_helper(self):
        for ip in ("127.0.0.1", "10.1.2.3", "100.64.0.1", "::1", "fe80::1", "::ffff:10.0.0.1", "zzz"):
            self.assertTrue(player._art_ip_blocked(ip), ip)
        self.assertFalse(player._art_ip_blocked("93.184.216.34"))

    def test_local_file_allowlist_and_symlink(self):
        with tempfile.TemporaryDirectory() as root, tempfile.TemporaryDirectory() as other:
            root = os.path.realpath(root)
            ok = os.path.join(root, "cover.jpg")
            with open(ok, "wb") as f:
                f.write(b"x" * 300)
            secret = os.path.join(other, "secret.jpg")
            with open(secret, "wb") as f:
                f.write(b"y" * 300)
            link = os.path.join(root, "link.jpg")
            os.symlink(secret, link)
            with mock.patch.object(player, "_art_local_roots", lambda: (root,)):
                self.assertEqual(player.fetch_art("file://" + ok), b"x" * 300)
                self.assertIsNone(player.fetch_art("file://" + link))       # symlink sortant
                self.assertIsNone(player.fetch_art("file://" + secret))     # hors racine
                self.assertIsNone(player.fetch_art("file:///etc/passwd"))
                self.assertIsNone(player.fetch_art("file://otherhost" + ok))


class MetricsLazy(unittest.TestCase):
    def make(self, **kw):
        m = metrics_mod.Metrics()
        m.sample_period = kw.get("period", 0.05)
        m.idle_timeout = kw.get("idle", 0.4)
        m.wake_prime = 0
        self.addCleanup(m.stop)
        return m

    def test_no_sampling_nor_spawn_before_first_request(self):
        with mock.patch.object(metrics_mod.subprocess, "run") as run, \
             mock.patch.object(metrics_mod.Metrics, "_sample") as samp:
            before = {t.name for t in threading.enumerate()}
            m = self.make()
            time.sleep(0.3)
            self.assertFalse(m.sampling)
            self.assertEqual(samp.call_count, 0)
            self.assertEqual(run.call_count, 0)
            self.assertNotIn("metrics", {t.name for t in threading.enumerate()} - before)

    def test_get_stats_works_then_idles_then_resumes(self):
        m = self.make(idle=0.4)
        d = m.get_stats()                       # réveil + échantillon immédiat
        self.assertTrue(m.sampling)
        self.assertIn("history", d)
        self.assertEqual(set(d["history"]), {"cpu", "ram", "gpu", "vram", "cpu_temp",
                                             "gpu_temp", "up", "down"})
        self.assertIn("cpu", d)
        self.assertIn("ram", d)
        time.sleep(0.3)
        n1 = len(m.get_stats()["history"]["cpu"])
        self.assertGreater(n1, 1, "historique alimenté à 1 Hz (ici 20 Hz)")
        # inactivité > idle_timeout → arrêt
        deadline = time.time() + 3
        while m.sampling and time.time() < deadline:
            time.sleep(0.05)
        self.assertFalse(m.sampling)
        time.sleep(0.2)
        self.assertNotIn("metrics", [t.name for t in threading.enumerate()])
        # reprise immédiate
        d2 = m.get_stats()
        self.assertTrue(m.sampling)
        self.assertTrue(d2["history"]["cpu"])

    def test_spawn_only_when_active(self):
        with mock.patch.object(metrics_mod.subprocess, "run",
                               side_effect=FileNotFoundError) as run:
            m = self.make(idle=0.3)
            time.sleep(0.2)
            self.assertEqual(run.call_count, 0)
            m.get_stats()
            self.assertGreaterEqual(run.call_count, 1)      # nvidia-smi tenté
            deadline = time.time() + 3
            while m.sampling and time.time() < deadline:
                time.sleep(0.05)
            frozen = run.call_count
            time.sleep(0.3)
            self.assertEqual(run.call_count, frozen, "plus aucun spawn à l'arrêt")

    def test_stop_is_final_and_get_stats_still_answers(self):
        m = self.make(idle=5)
        m.get_stats()
        self.assertTrue(m.sampling)
        m.stop()
        self.assertFalse(m.sampling)
        d = m.get_stats()                       # ne relance rien
        self.assertIn("history", d)
        self.assertFalse(m.sampling)
        m.stop()                                # idempotent

    def test_old_history_dropped_after_long_pause(self):
        m = self.make(idle=0.2, period=0.01)
        m.get_stats()
        m.stop = m.stop   # (pas de changement)
        deadline = time.time() + 3
        while m.sampling and time.time() < deadline:
            time.sleep(0.02)
        # simule une pause plus longue que la fenêtre (HIST_LEN périodes)
        m._last_sample -= metrics_mod.HIST_LEN * m.sample_period + 5
        m.get_stats()
        self.assertLessEqual(len(m.get_stats()["history"]["cpu"]), 3)


if __name__ == "__main__":
    unittest.main()
