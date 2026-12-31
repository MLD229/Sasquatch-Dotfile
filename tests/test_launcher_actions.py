"""Launcher actions : évaluateur maison, parsing, protocole modi rofi.

Aucune exécution réelle : SASQUATCH_LAUNCHER_DRYRUN=1 partout.
"""
import importlib.util
import os
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "rofi" / "scripts" / "launcher-actions.py"

spec = importlib.util.spec_from_file_location("launcher_actions", SCRIPT)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


def run_modi(retv, arg="", info=""):
    env = dict(os.environ, ROFI_RETV=retv, ROFI_INFO=info,
               SASQUATCH_LAUNCHER_DRYRUN="1")
    return subprocess.run([sys.executable, str(SCRIPT), arg],
                          capture_output=True, text=True, env=env, timeout=10)


class Evaluator(unittest.TestCase):
    def test_basics(self):
        self.assertEqual(mod.evaluate("2+2"), 4)
        self.assertEqual(mod.evaluate("(3+4)*5"), 35)
        self.assertEqual(mod.evaluate("10%3"), 1)
        self.assertEqual(mod.evaluate("2^10"), 1024)
        self.assertEqual(mod.evaluate("2^3^2"), 512)  # associatif à droite
        self.assertEqual(mod.evaluate("-3+1,5"), -1.5)  # virgule française
        self.assertAlmostEqual(mod.evaluate("pi*2"), 6.283185307, places=8)
        self.assertEqual(mod.evaluate("sqrt(16)"), 4)
        self.assertEqual(mod.evaluate(" 7 / 2 "), 3.5)

    def test_rejects(self):
        for expr in ["", "bonjour", "pizza", "2+", "1/0", "2**3",
                     "__import__('os')", "9^9^9", "sqrt(-1)", "2;rm"]:
            with self.assertRaises(mod.CalcError, msg=expr):
                mod.evaluate(expr)

    def test_looks_like_calc(self):
        for text in ["2+2", "(1+2)*3", "sqrt(9)", "pi*2", "floor(e)"]:
            self.assertTrue(mod.looks_like_calc(text), text)
        for text in ["firefox", "42", "reboot", "pizza", "sincère", ""]:
            self.assertFalse(mod.looks_like_calc(text), text)

    def test_format(self):
        self.assertEqual(mod.format_result(4.0), "4")
        self.assertEqual(mod.format_result(3.5), "3.5")


class ModiProtocol(unittest.TestCase):
    def test_initial_list(self):
        out = run_modi("0").stdout
        for action in ["reboot", "poweroff", "suspend", "lock", "logout"]:
            self.assertIn(f"info\x1faction:{action}", out)
        self.assertIn("meta\x1f", out)  # filtrage par mots-clés

    def test_destructive_needs_confirmation(self):
        out = run_modi("1", info="action:reboot").stdout
        self.assertIn("info\x1fconfirm:reboot", out)
        self.assertIn("info\x1fcancel", out)
        self.assertNotIn("DRYRUN exec", out)  # rien n'est parti

    def test_confirm_executes_dryrun(self):
        out = run_modi("1", info="confirm:reboot").stdout
        self.assertIn("DRYRUN exec:", out)
        self.assertIn("Reboot", out)

    def test_lock_direct(self):
        out = run_modi("1", info="action:lock").stdout
        self.assertIn("loginctl lock-session", out)

    def test_custom_calc(self):
        out = run_modi("2", arg="2+2").stdout
        self.assertIn("2+2 = 4", out)
        self.assertIn("info\x1fcopy:4", out)
        out = run_modi("1", info="copy:4").stdout
        self.assertIn("DRYRUN copy: 4", out)

    def test_custom_system_keyword(self):
        out = run_modi("2", arg="reboot").stdout
        self.assertIn("info\x1fconfirm:reboot", out)

    def test_custom_shell_prefix(self):
        out = run_modi("2", arg="> echo salut").stdout
        self.assertIn("info\x1fshell:echo salut", out)
        self.assertNotIn("DRYRUN", out)  # proposition seulement
        out = run_modi("1", info="shell:echo salut").stdout
        self.assertIn("DRYRUN shell: echo salut", out)

    def test_custom_known_command_proposed_not_run(self):
        out = run_modi("2", arg="echo salut").stdout
        self.assertIn("info\x1fshell:echo salut", out)

    def test_custom_unknown_and_metachars(self):
        out = run_modi("2", arg="zzz-commande-inconnue").stdout
        self.assertIn("message", out)
        self.assertNotIn("shell:", out)
        # Métacaractères sans préfixe : jamais proposés en shell.
        out = run_modi("2", arg="echo a; rm -rf /").stdout
        self.assertNotIn("shell:", out)

    def test_cancel_does_nothing(self):
        out = run_modi("1", info="cancel").stdout
        self.assertEqual(out, "")


if __name__ == "__main__":
    unittest.main()
