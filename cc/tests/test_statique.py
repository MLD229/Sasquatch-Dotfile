#!/usr/bin/env python3
"""Garde-fous statiques : qmldir complet, aucun kanji, encres adaptatives."""
import os
import re
import unittest

CC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WIDGETS = os.path.join(CC, "widgets", "Sasquatch", "Widgets", "widgets")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


class StatiqueTest(unittest.TestCase):
    def test_qmldir_complet(self):
        # Quickshell refuse un type non déclaré (« is not a type », fix 08832bb).
        for folder in ("pages", os.path.join("widgets", "Sasquatch", "Widgets")):
            path = os.path.join(CC, folder)
            declared = re.findall(r"(\S+\.qml)\s*$", read(os.path.join(path, "qmldir")), re.M)
            code = "".join(read(os.path.join(r, f)) for r, _, fs in os.walk(CC)
                           for f in fs if f.endswith(".qml"))
            for name in os.listdir(path):
                # exigé dès que le fichier est employé comme TYPE (les sondes
                # chargées par URL, BtProbe et NetProbe, n'en ont pas besoin)
                if name.endswith(".qml") and re.search(r"(?m)^\s*%s\s*\{" % name[:-4], code):
                    self.assertIn(name, declared, "%s non déclaré dans %s/qmldir" % (name, folder))

    def test_aucun_kanji(self):
        for root, dirs, files in os.walk(CC):
            dirs[:] = [d for d in dirs if d not in ("bar", "sidebar", "__pycache__")]
            for name in files:
                if name.endswith((".qml", ".js", ".py", ".json", ".sh", ".md")):
                    with self.subTest(name):
                        self.assertIsNone(re.search(r"[\u3400-\u9fff]", read(os.path.join(root, name))))

    def test_encres_adaptatives(self):
        for name in ("Battery", "Weather", "Volume", "Media", "Playlist", "Resources", "Ring"):
            code = re.sub(r"//.*", "", read(os.path.join(WIDGETS, name + "Widget.qml")))
            code = re.sub(r"(root\.tone_?|Theme\.toneOn)\(Theme\.\w+", "", code)
            with self.subTest(name):
                self.assertNotRegex(code, r"Theme\.(ink|inkDim|vizA|vizB|hot|warn|glassBtn|glassCard)\b")

    def test_reabonnement_sur_la_cle(self):
        # onInstanceIdChanged se déclenche AVANT que la clé soit recalculée :
        # le widget s'inscrivait sous « :env », ignoré par Env.
        for name in os.listdir(WIDGETS):
            with self.subTest(name):
                self.assertNotRegex(read(os.path.join(WIDGETS, name)),
                                    r"onInstanceIdChanged:\s*root\.(env|music)Sync")

    def test_anneau_sans_timer(self):
        code = read(os.path.join(WIDGETS, "RingWidget.qml"))
        self.assertNotRegex(re.sub(r"//.*", "", code), r"\bTimer\b|Canvas|loops:|Animation\.Infinite")


if __name__ == "__main__":
    unittest.main()
