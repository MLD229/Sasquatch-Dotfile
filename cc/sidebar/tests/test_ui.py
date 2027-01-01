#!/usr/bin/env python3
"""Garde-fous des deux sidebars : jetons uniques, routes, cadences, cache."""
import importlib.util
import os
import re
import sys
import unittest

SIDEBAR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AIKO = os.path.join(SIDEBAR, "..", "..", "aiko")
SHARED = ("Sumi.qml", "Api.qml", "GlassButton.qml", "Seal.qml", "Note.qml")
ROUTES = {
    SIDEBAR: {"palette", "env", "player", "clipboard", "state", "todo", "modes",
              "system", "media", "action", "stopwatch", "timer", "alarm"},
    AIKO: {"palette", "state", "chat", "stop", "new", "model", "shutdown"},
}


def read(*parts):
    with open(os.path.join(*parts), encoding="utf-8") as f:
        return f.read()


def qml(root):
    out = {"shell.qml": read(root, "shell.qml")}
    for name in os.listdir(os.path.join(root, "qml")):
        out[name] = read(root, "qml", name)
    return {k: re.sub(r"(?m)^\s*//.*$", "", v) for k, v in out.items()}


class SidebarsTest(unittest.TestCase):
    def test_composants_communs_identiques(self):
        for name in SHARED:
            self.assertEqual(read(SIDEBAR, "qml", name), read(AIKO, "qml", name), name)

    def test_aucune_couleur_en_dur_hors_secours(self):
        for root in (SIDEBAR, AIKO):
            for name, code in qml(root).items():
                if name != "Sumi.qml":
                    self.assertNotRegex(code, r'"#[0-9a-fA-F]{3,8}"', name)

    def test_aucun_kanji_dans_l_interface(self):
        for root in (SIDEBAR, AIKO):
            for name, code in qml(root).items():
                self.assertIsNone(re.search(r"[\u3400-\u9fff]", code), name)

    def test_routes_inchangees(self):
        for root, expected in ROUTES.items():
            used = set(re.findall(r'"/api/([a-z_]+)', "".join(qml(root).values())))
            self.assertEqual(used, expected)

    def test_un_seul_ordonnanceur(self):
        # droite : l'horloge du Store ; aiko : la même, plus la lecture du flux
        for root, count in ((SIDEBAR, 1), (AIKO, 2)):
            code = "".join(qml(root).values())
            self.assertEqual(len(re.findall(r"repeat: true", code)), count, root)

    def test_composition_courte(self):
        for root in (SIDEBAR, AIKO):
            self.assertLess(len(read(root, "shell.qml").split("\n")), 220, root)

    def test_cache_des_niveaux(self):
        sys.path.insert(0, SIDEBAR)
        spec = importlib.util.spec_from_file_location("sidebar_server", os.path.join(SIDEBAR, "server.py"))
        server = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(server)
        calls = []

        def read_level():
            calls.append(1)
            return len(calls)

        self.assertEqual(server.level("x", read_level), 1)
        self.assertEqual(server.level("x", read_level), 1)
        server._LEVELS.pop("x")                  # ce que fait POST /api/system
        self.assertEqual(server.level("x", read_level), 2)


if __name__ == "__main__":
    unittest.main()
