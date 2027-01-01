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


class TestReseau(unittest.TestCase):
    def stub_systemctl(self, actifs):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        stub = Path(tmp.name) / "systemctl"
        cases = "|".join(actifs) if actifs else "aucun"
        templates = " ".join(a for a in actifs if "@" in a)
        stub.write_text(
            '#!/bin/sh\n'
            f'case "$1" in list-*) for u in {templates or "aucun"}; do echo "$u enabled"; done; exit 0;; esac\n'
            f'case "$3" in {cases}) exit 0;; *) exit 1;; esac\n')
        stub.chmod(0o755)
        return str(stub)

    def test_detecte_networkmanager(self):
        r = run_bash("detect_network_managers", {"SASQUATCH_SYSTEMCTL": self.stub_systemctl(["NetworkManager"])})
        self.assertEqual(r.stdout.split(), ["networkmanager"])

    def test_detecte_iwd_networkd(self):
        r = run_bash("detect_network_managers", {"SASQUATCH_SYSTEMCTL": self.stub_systemctl(["iwd", "systemd-networkd"])})
        self.assertEqual(r.stdout.split(), ["iwd", "networkd"])

    def test_detecte_aucun(self):
        r = run_bash("detect_network_managers", {"SASQUATCH_SYSTEMCTL": self.stub_systemctl([])})
        self.assertEqual(r.stdout.strip(), "")

    def test_deploye_dhcp_et_idempotent(self):
        with tempfile.TemporaryDirectory() as d:
            r = run_bash(f'deploy_networkd_dhcp "{d}"; deploy_networkd_dhcp "{d}"')
            self.assertEqual(r.returncode, 0, r.stderr)
            for t, noms in (("wlan", "Name=wl*"), ("ether", "Name=en* eth*")):
                c = (Path(d) / f"20-sasquatch-{t}.network").read_text()
                self.assertIn(f"Type={t}", c); self.assertIn("DHCP=yes", c)
                # Match restreint : pas de DHCP sur interfaces virtuelles.
                self.assertIn(noms, c)
            self.assertIn("déjà en place", r.stdout)
            self.assertEqual(list(Path(d).glob("*.sasquatch-backup-*")), [])

    def test_existant_different_sauvegarde(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "20-sasquatch-wlan.network"; f.write_text("perso\n")
            r = run_bash(f'deploy_networkd_dhcp "{d}"')
            self.assertEqual(r.returncode, 0, r.stderr)
            backups = list(Path(d).glob("*.sasquatch-backup-*"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_text(), "perso\n")
            self.assertIn("DHCP=yes", f.read_text())

    def test_config_exists(self):
        with tempfile.TemporaryDirectory() as d:
            r = run_bash(f'networkd_config_exists "{d}"; echo rc=$?')
            self.assertIn("rc=1", r.stdout)
            (Path(d) / "10-perso.network").write_text("x")
            r = run_bash(f'networkd_config_exists "{d}"; echo rc=$?')
            self.assertIn("rc=0", r.stdout)

    def test_detecte_dhcpcd_connman(self):
        # Gestionnaires complets : install doit les conserver, pas
        # activer iwd+networkd par-dessus.
        for svc, token in (("dhcpcd", "dhcpcd"), ("connman", "connman")):
            r = run_bash("detect_network_managers", {"SASQUATCH_SYSTEMCTL": self.stub_systemctl([svc])})
            self.assertEqual(r.stdout.split(), [token])

    def test_detecte_dhcpcd_template(self):
        # dhcpcd@wlan0 seul : is-enabled dhcpcd répond non, détection
        # par les unités template.
        r = run_bash("detect_network_managers", {"SASQUATCH_SYSTEMCTL": self.stub_systemctl(["dhcpcd@wlan0"])})
        self.assertEqual(r.stdout.split(), ["dhcpcd"])

    def test_resolv_conf_lien_relatif_resolved(self):
        with tempfile.TemporaryDirectory() as d:
            rc = Path(d) / "resolv.conf"; rc.symlink_to("../run/systemd/resolve/stub-resolv.conf")
            r = run_bash(f'resolv_conf_state "{rc}"; deploy_resolved_resolv "{rc}"')
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(r.stdout.splitlines()[0], "resolved")
            self.assertEqual(list(Path(d).glob("*.sasquatch-backup-*")), [])

    def test_resolv_conf_absent_puis_idempotent(self):
        with tempfile.TemporaryDirectory() as d:
            rc = Path(d) / "resolv.conf"
            r = run_bash(f'resolv_conf_state "{rc}"; deploy_resolved_resolv "{rc}"; resolv_conf_state "{rc}"; deploy_resolved_resolv "{rc}"')
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(r.stdout.splitlines()[0], "absent")
            self.assertIn("resolved", r.stdout)
            self.assertEqual(os.readlink(rc), "/run/systemd/resolve/stub-resolv.conf")
            self.assertEqual(list(Path(d).glob("*.sasquatch-backup-*")), [])

    def test_resolv_conf_existant_sauvegarde(self):
        with tempfile.TemporaryDirectory() as d:
            rc = Path(d) / "resolv.conf"; rc.write_text("nameserver 9.9.9.9\n")
            r = run_bash(f'resolv_conf_state "{rc}"; deploy_resolved_resolv "{rc}"')
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(r.stdout.splitlines()[0], "autre")
            backups = list(Path(d).glob("resolv.conf.sasquatch-backup-*"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_text(), "nameserver 9.9.9.9\n")
            self.assertEqual(os.readlink(rc), "/run/systemd/resolve/stub-resolv.conf")

    def test_resolv_conf_lien_autre_sauvegarde(self):
        with tempfile.TemporaryDirectory() as d:
            rc = Path(d) / "resolv.conf"; rc.symlink_to("/etc/NetworkManager/resolv.conf")
            r = run_bash(f'deploy_resolved_resolv "{rc}"')
            self.assertEqual(r.returncode, 0, r.stderr)
            backups = list(Path(d).glob("resolv.conf.sasquatch-backup-*"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(os.readlink(backups[0]), "/etc/NetworkManager/resolv.conf")
            self.assertEqual(os.readlink(rc), "/run/systemd/resolve/stub-resolv.conf")

    def test_install_ne_remplace_pas_gestionnaire_existant(self):
        texte = (ROOT / "install.sh").read_text()
        self.assertIn("gestionnaire existant détecté", texte)
        self.assertIn("networkmanager|dhcpcd|connman", texte)
        self.assertIn("deploy_networkd_dhcp", texte)
        self.assertIn("deploy_resolved_resolv", texte)
        self.assertIn("systemd-resolved", texte)
        self.assertNotIn("for svc in iwd systemd-networkd bluetooth", texte)

if __name__ == "__main__":
    unittest.main()
