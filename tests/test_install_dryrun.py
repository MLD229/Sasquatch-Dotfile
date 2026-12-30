"""Tests install.sh --dry-run : plan complet, zéro modification, zéro sudo."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


class TestDryRun(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()
        self.stubs = Path(self.tmp.name) / "stubs"
        self.stubs.mkdir()
        self.log = Path(self.tmp.name) / "calls.log"
        # pacman : aucun paquet présent. sudo/systemctl/yay : journalisés,
        # ne doivent jamais être appelés en dry-run (pacman -Qi excepté).
        (self.stubs / "pacman").write_text("#!/bin/sh\nexit 1\n")
        for name in ("sudo", "systemctl", "yay", "chsh"):
            (self.stubs / name).write_text(
                f'#!/bin/sh\necho "{name} $@" >> "{self.log}"\nexit 1\n'
            )
        for f in self.stubs.iterdir():
            f.chmod(0o755)

    def tearDown(self):
        self.tmp.cleanup()

    def run_install(self, *args):
        env = dict(os.environ)
        env["HOME"] = str(self.home)
        env["PATH"] = f"{self.stubs}:{env['PATH']}"
        env["SASQUATCH_DRM_ROOT"] = str(Path(self.tmp.name) / "pas-de-drm")
        return subprocess.run(
            ["bash", str(ROOT / "install.sh"), *args],
            capture_output=True, text=True, env=env,
            stdin=subprocess.DEVNULL, timeout=60,
        )

    def test_dry_run_ne_modifie_rien(self):
        r = self.run_install("--dry-run", "--yes")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(list(self.home.iterdir()), [], "dry-run a créé des fichiers")
        self.assertFalse(self.log.exists(), f"appels interdits en dry-run : {self.log.read_text() if self.log.exists() else ''}")
        for attendu in ("[dry-run]", "Essentiel (officiel)", "AUR, consentement explicite",
                        "brave-bin", "GPU détecté", "logind", "rien n'a été modifié"):
            self.assertIn(attendu, r.stdout)

    def test_argument_inconnu_code_1(self):
        r = self.run_install("--nimporte-quoi")
        self.assertEqual(r.returncode, 1)
        self.assertIn("Argument inconnu", r.stdout)

    def test_help(self):
        r = self.run_install("--help")
        self.assertEqual(r.returncode, 0)
        self.assertIn("--dry-run", r.stdout)


class TestInstallStatique(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.texte = (ROOT / "install.sh").read_text()

    def bloc(self, debut, fin):
        return self.texte[self.texte.index(debut):self.texte.index(fin)]

    def test_brave_et_nvidia_hors_essentiel(self):
        essentiel = "\n".join(
            l.split("#")[0] for l in self.bloc("PKGS_ESSENTIAL=(", "PKGS_HARDWARE_NVIDIA=(").splitlines()
        )
        self.assertNotIn("brave-bin", essentiel)
        self.assertNotIn("nvidia-utils", essentiel)
        self.assertIn("firefox", essentiel)

    def test_aur_consentement_explicite(self):
        self.assertIn('confirm_yes "Installer depuis l\'AUR', self.texte)
        self.assertIn("explicit", self.bloc("install_aur_group()", "install_group \"Essentiel\""))

    def test_pas_de_bootstrap_yay(self):
        self.assertNotIn("makepkg", self.texte)
        self.assertNotIn("aur.archlinux.org/yay.git", self.texte)

    def test_logind_dropin_pas_edition_principale(self):
        self.assertIn("logind.conf.d/50-sasquatch-lid.conf", self.texte)
        self.assertNotIn('sed -i \\\n        -e \'s/^#\\?HandleLidSwitch', self.texte)

    def test_codes_de_sortie(self):
        self.assertIn("exit 2", self.texte)
        self.assertIn("SYSTEM_FAILED", self.texte)


if __name__ == "__main__":
    unittest.main()
