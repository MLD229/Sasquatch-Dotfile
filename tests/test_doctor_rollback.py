"""Tests doctor.sh (lecture seule) et rollback.sh (manifeste, dry-run défaut)."""
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def run_script(self, name, *args, env_extra=None):
        env = dict(os.environ)
        env["HOME"] = str(self.home)
        if env_extra:
            env.update(env_extra)
        return subprocess.run(
            ["bash", str(ROOT / "scripts" / name), *args],
            capture_output=True, text=True, env=env, timeout=60,
        )


class TestDoctor(Base):
    def test_home_vide_degrade_code_2(self):
        r = self.run_script("doctor.sh")
        self.assertEqual(r.returncode, 2)
        self.assertIn("DEGRADED", r.stdout)
        self.assertEqual(list(self.home.iterdir()), [], "doctor a modifié le HOME")

    def test_json_valide(self):
        r = self.run_script("doctor.sh", "--json")
        data = json.loads(r.stdout)
        self.assertIn("checks", data)
        self.assertTrue(any(c["name"].startswith("lien") for c in data["checks"]))

    def test_liens_install_couverts(self):
        # Tous les liens ~/.config posés par install.sh sont diagnostiqués.
        r = self.run_script("doctor.sh", "--json")
        names = {c["name"] for c in json.loads(r.stdout)["checks"]}
        for name in ("fcitx5", "fastfetch", "starship.toml", "gtk-3.0",
                     "gtk-4.0", "kdeglobals", "mimeapps.list"):
            self.assertIn(f"lien {name}", names)

    def test_lien_correct_pass(self):
        cfg = self.home / ".config"
        cfg.mkdir()
        (cfg / "hypr").symlink_to(ROOT / "hypr")
        r = self.run_script("doctor.sh")
        self.assertIn("PASS      lien hypr", r.stdout)


class TestRollback(Base):
    def setUp(self):
        super().setUp()
        self.manifest = Path(self.tmp.name) / "manifest.tsv"
        self.env = {"SASQUATCH_MANIFEST": str(self.manifest)}
        self.dst = self.home / ".config" / "app"
        self.dst.parent.mkdir(parents=True)
        self.src = Path(self.tmp.name) / "src"
        self.src.mkdir()
        self.backup = Path(str(self.dst) + ".sasquatch-backup-20261230-180000")
        self.backup.mkdir()
        (self.backup / "ancien.txt").write_text("précieux")
        self.dst.symlink_to(self.src)
        self.manifest.write_text(
            f"backup\t{self.dst}\t{self.backup}\nlink\t{self.dst}\t{self.src}\n"
        )

    def test_dry_run_par_defaut(self):
        r = self.run_script("rollback.sh", env_extra=self.env)
        self.assertEqual(r.returncode, 0)
        self.assertIn("[dry-run]", r.stdout)
        # Le lien géré serait retiré avant restauration : le dry-run doit
        # annoncer la restauration, pas un blocage sur destination occupée.
        self.assertIn("restaurerait", r.stdout)
        self.assertNotIn("non restaurée", r.stdout)
        self.assertTrue(self.dst.is_symlink())
        self.assertTrue(self.backup.exists())

    def test_apply_retire_lien_et_restaure(self):
        r = self.run_script("rollback.sh", "--apply", env_extra=self.env)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertFalse(self.dst.is_symlink())
        self.assertEqual((self.dst / "ancien.txt").read_text(), "précieux")
        self.assertFalse(self.backup.exists())

    def test_modifie_depuis_laisse_intact(self):
        self.dst.unlink()
        self.dst.mkdir()
        (self.dst / "nouveau.txt").write_text("à moi")
        r = self.run_script("rollback.sh", "--apply", env_extra=self.env)
        self.assertIn("laissé intact", r.stdout)
        self.assertEqual((self.dst / "nouveau.txt").read_text(), "à moi")
        self.assertTrue(self.backup.exists())

    def test_sans_manifeste(self):
        r = self.run_script("rollback.sh",
                            env_extra={"SASQUATCH_MANIFEST": str(Path(self.tmp.name) / "absent")})
        self.assertEqual(r.returncode, 0)
        self.assertIn("aucun manifeste", r.stdout)


if __name__ == "__main__":
    unittest.main()
