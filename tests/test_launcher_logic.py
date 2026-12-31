"""Launcher Quickshell ARCHIVE (_archive/launcher-quickshell, desactive
le 31/12/2026, rofi principal) : logique pure JS testée sous node.

Le pragma library QML est retiré à la lecture ; le reste du fichier est
du JS standard, exactement celui chargé par shell.qml.
"""
import json
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOGIC = ROOT / "_archive" / "launcher-quickshell" / "LauncherLogic.js"
SHELL = ROOT / "_archive" / "launcher-quickshell" / "shell.qml"


def run_js(expr):
    src = LOGIC.read_text(encoding="utf-8").replace(".pragma library", "")
    code = src + f"\nconsole.log(JSON.stringify({expr}));"
    out = subprocess.run(["node", "-e", code], capture_output=True,
                         text=True, timeout=10)
    if out.returncode != 0:
        raise AssertionError(out.stderr)
    return json.loads(out.stdout)


@unittest.skipUnless(shutil.which("node"), "node absent")
class LauncherLogic(unittest.TestCase):
    def test_calc_direct(self):
        self.assertEqual(run_js('calcResult("2+2")'), "4")
        self.assertEqual(run_js('calcResult("(3+4)*5")'), "35")
        self.assertEqual(run_js('calcResult("sqrt(16)")'), "4")
        self.assertEqual(run_js('calcResult("2^10")'), "1024")
        self.assertEqual(run_js('calcResult("-3+1,5")'), "-1.5")
        # Fonction + constante sans chiffre : reste un calcul.
        self.assertEqual(run_js('calcResult("floor(e)")'), "2")

    def test_calc_rejects(self):
        for text in ["firefox", "42", "reboot", "pizza", "2+", "1/0",
                     "9^9^9", "2;rm", ""]:
            self.assertIsNone(run_js(f"calcResult({json.dumps(text)})"), text)

    def test_classify(self):
        self.assertEqual(run_js('classify("> ls -la").kind'), "shell")
        self.assertEqual(run_js('classify("2+2").kind'), "calc")
        self.assertEqual(run_js('classify("firefox").kind'), "search")

    def test_fuzzy(self):
        self.assertGreater(run_js('fuzzyScore("fire", "Firefox")'), 0)
        self.assertGreater(run_js('fuzzyScore("fx", "Firefox")'), 0)
        self.assertEqual(run_js('fuzzyScore("zzz", "Firefox")'), -1)
        # Préfixe exact bat une sous-séquence éparpillée.
        self.assertGreater(run_js('fuzzyScore("code", "Code")'),
                           run_js('fuzzyScore("code", "Discord Code")'))

    def test_actions_confirm(self):
        self.assertTrue(run_js('actionById("reboot").confirm'))
        self.assertTrue(run_js('actionById("poweroff").confirm'))
        self.assertFalse(run_js('actionById("lock").confirm'))


class LauncherShell(unittest.TestCase):
    def test_no_polling_no_eval(self):
        shell = SHELL.read_text(encoding="utf-8")
        logic = LOGIC.read_text(encoding="utf-8")
        self.assertNotIn("eval(", logic)
        self.assertEqual(shell.count("Timer {"), 0)
        self.assertIn("sasquatch-launcher", shell)

    def test_launch_detached_and_cache_first(self):
        # Régression 31/12 : running + Qt.quit(150 ms) tuait l'enfant,
        # rien ne se lançait ; liste vide pendant le scan sans cache.
        shell = SHELL.read_text(encoding="utf-8")
        self.assertIn("runner.startDetached()", shell)
        self.assertNotIn("/usr/bin/hyprctl", shell)
        self.assertIn("../bar/appindex.json", shell)
        self.assertIn("Chargement des apps", shell)
        self.assertIn("ouvrir rofi", shell)
        sh = (ROOT / "_archive" / "launcher-quickshell" / "launcher.sh").read_text(
            encoding="utf-8")
        self.assertIn("rofi/scripts/launcher.sh", sh)


if __name__ == "__main__":
    unittest.main()
