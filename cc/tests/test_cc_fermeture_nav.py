#!/usr/bin/env python3
"""CC : fermeture nette au clic extérieur + navigation horizontale en haut.

Bug Moha 2026-12-31 : clic extérieur -> CC invisible mais input bloqué,
réapparitions. Cause : maintien peek (encre effacée, fenêtre plein écran
toujours là) en conflit avec le clic de fermeture, et fermeture sans
démappage préalable. Garde statique, QML réel non testable ici.
"""
import os
import re
import unittest

CC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(*parts):
    with open(os.path.join(CC, *parts), encoding="utf-8") as f:
        return f.read()


class FermetureTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.main = read("main.qml")
        cls.nav = read("qml", "InkNav.qml")
        cls.sh = read("cc.sh")

    def test_plus_de_peek(self):
        self.assertNotIn("pressAndHold", self.main)
        self.assertNotIn("root.peek", self.main)

    def test_clic_exterieur_ferme_des_appui(self):
        self.assertIn("onPressed: root.quit()", self.main)
        self.assertNotIn("onClicked: root.quit()\n            onPressAndHold", self.main)

    def test_quit_idempotent_et_demappe_avant_sortie(self):
        self.assertIn("property bool closing: false", self.main)
        quit_body = self.main.split("function quit() {", 1)[1].split("}", 1)[0]
        self.assertIn("if (root.closing)", quit_body)
        self.assertLess(self.main.index("root.visible = false;\n        Qt.quit();"),
                        self.main.index("Qt.quit();") + 1)

    def test_closewindow_ne_laisse_pas_de_process_cache(self):
        self.assertIn("onClosing:", self.main)
        self.assertIn("root.quit();", self.main.split("onClosing:", 1)[1][:200])
        # cc.sh attend la disparition puis purge un éventuel orphelin
        self.assertIn("window_open || break", self.sh)
        self.assertGreaterEqual(self.sh.count('pkill -f "[q]uickshell.*cc/main.qml"'), 2)

    def test_main_qml_une_seule_racine(self):
        # Régression 2026-12-31 23:17 : le retrait du RowLayout avait
        # laissé son accolade fermante, la racine se fermait avant les
        # Component et le CC ne se lançait plus (parse error QML).
        # La profondeur d'accolades ne doit retomber à 0 qu'à la fin.
        src = re.sub(r'"(?:\\.|[^"\\])*"', '""', self.main)
        src = re.sub(r"//.*", "", src)
        depth = 0
        opened = False
        lines = src.splitlines()
        for i, line in enumerate(lines):
            depth += line.count("{") - line.count("}")
            opened = opened or depth > 0
            self.assertGreaterEqual(depth, 0, f"accolade en trop ligne {i+1}")
            if opened and depth == 0:
                self.assertEqual(i, len(lines) - 1,
                                 f"racine fermée trop tôt ligne {i+1}")
        self.assertEqual(depth, 0)

    def test_nav_horizontale_en_haut_stable(self):
        # InkNav : rangée horizontale, sceau glissant en x
        self.assertIn("Row {", self.nav)
        self.assertIn("drag.axis: Drag.XAxis", self.nav)
        self.assertNotIn("Drag.YAxis", self.nav)
        # Placée en haut, centrée sur l'écran, hors colonne yohaku
        self.assertIn("anchors.horizontalCenter: parent.horizontalCenter", self.main)
        self.assertIn("anchors.topMargin: root.margin - 14", self.main)
        # La colonne commence sous la barre, sur toutes les pages
        self.assertIn("y: root.margin + 52", self.main)


if __name__ == "__main__":
    unittest.main()
