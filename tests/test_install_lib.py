"""Tests install-lib.sh : link() sauvegardé, jamais destructeur, GPU lecture seule."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIB = ROOT / "install-lib.sh"


def run_bash(script, env_extra=None):
    env = dict(os.environ)
    if env_extra:
        env.update(env_extra)
    return subprocess.run(
        ["bash", "-c", f'source "{LIB}"; {script}'],
        capture_output=True, text=True, env=env, timeout=30,
    )


class TestLink(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.base = Path(self.tmp.name)
        self.src = self.base / "src"
        self.src.mkdir()
        (self.src / "fichier.txt").write_text("nouveau")
        self.dst = self.base / "config" / "app"

    def tearDown(self):
        self.tmp.cleanup()

    def test_lien_neuf_et_idempotent(self):
        r = run_bash(f'ASSUME_YES=1; link "{self.src}" "{self.dst}"; link "{self.src}" "{self.dst}"')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(os.readlink(self.dst), str(self.src))
        self.assertIn("Déjà lié", r.stdout)

    def test_dossier_reel_sauvegarde_jamais_detruit(self):
        self.dst.mkdir(parents=True)
        (self.dst / "ancien.txt").write_text("précieux")
        r = run_bash(f'ASSUME_YES=1; link "{self.src}" "{self.dst}"')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(self.dst.is_symlink())
        backups = list(self.dst.parent.glob("app.sasquatch-backup-*"))
        self.assertEqual(len(backups), 1)
        self.assertEqual((backups[0] / "ancien.txt").read_text(), "précieux")

    def test_refus_sans_yes_ne_touche_rien(self):
        self.dst.mkdir(parents=True)
        (self.dst / "ancien.txt").write_text("précieux")
        r = run_bash(f'link "{self.src}" "{self.dst}" </dev/null; echo "rc=$?"')
        self.assertIn("rc=1", r.stdout)
        self.assertFalse(self.dst.is_symlink())
        self.assertEqual((self.dst / "ancien.txt").read_text(), "précieux")

    def test_symlink_autre_cible_retire_lien_seul(self):
        autre = self.base / "autre"
        autre.mkdir()
        (autre / "garde.txt").write_text("intact")
        self.dst.parent.mkdir(parents=True)
        self.dst.symlink_to(autre)
        r = run_bash(f'ASSUME_YES=1; link "{self.src}" "{self.dst}"')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(os.readlink(self.dst), str(self.src))
        self.assertEqual((autre / "garde.txt").read_text(), "intact")

    def test_source_absente(self):
        r = run_bash(f'ASSUME_YES=1; link "{self.base}/absent" "{self.dst}"; echo "rc=$?"')
        self.assertIn("rc=1", r.stdout)
        self.assertFalse(self.dst.exists())

    def test_dry_run_ne_cree_rien(self):
        r = run_bash(f'DRY_RUN=1; ASSUME_YES=1; link "{self.src}" "{self.dst}"')
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("[dry-run]", r.stdout)
        self.assertFalse(self.dst.exists())
        self.assertFalse(self.dst.parent.exists())

    def test_manifeste(self):
        self.dst.mkdir(parents=True)
        manifest = self.base / "state" / "manifest.tsv"
        r = run_bash(
            f'ASSUME_YES=1; SASQUATCH_MANIFEST="{manifest}"; link "{self.src}" "{self.dst}"'
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        lignes = manifest.read_text().splitlines()
        self.assertTrue(any(l.startswith(f"backup\t{self.dst}\t") for l in lignes), lignes)
        self.assertTrue(any(l == f"link\t{self.dst}\t{self.src}" for l in lignes), lignes)


class TestDetectGpu(unittest.TestCase):
    def fake_drm(self, vendors):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for i, v in enumerate(vendors):
            d = Path(tmp.name) / f"card{i}" / "device"
            d.mkdir(parents=True)
            (d / "vendor").write_text(v + "\n")
        return tmp.name

    def test_nvidia_seule(self):
        r = run_bash("detect_gpu_vendors", {"SASQUATCH_DRM_ROOT": self.fake_drm(["0x10de"])})
        self.assertEqual(r.stdout.strip(), "nvidia")

    def test_hybride_deduplique(self):
        root = self.fake_drm(["0x8086", "0x10de", "0x10de"])
        r = run_bash("detect_gpu_vendors", {"SASQUATCH_DRM_ROOT": root})
        self.assertEqual(r.stdout.split(), ["intel", "nvidia"])

    def test_inconnu_sans_carte(self):
        r = run_bash("detect_gpu_vendors", {"SASQUATCH_DRM_ROOT": self.fake_drm([])})
        self.assertEqual(r.stdout.strip(), "inconnu")


class TestInstallShStatique(unittest.TestCase):
    def test_plus_de_rm_rf_destination(self):
        texte = (ROOT / "install.sh").read_text()
        self.assertNotIn('rm -rf "$dst"', texte)
        self.assertIn("install-lib.sh", texte)


if __name__ == "__main__":
    unittest.main()
