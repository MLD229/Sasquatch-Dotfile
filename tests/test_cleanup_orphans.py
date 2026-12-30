"""Tests cleanup-orphans.sh : périmètre réduit, services systemd épargnés."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "hypr" / "scripts" / "cleanup-orphans.sh"


class TestCleanupOrphans(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.proc = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def fake_pid(self, pid, comm, sig, cgroup="0::/user.slice/session.scope", cmdline=None):
        d = self.proc / str(pid)
        d.mkdir()
        (d / "comm").write_text(comm + "\n")
        (d / "environ").write_bytes(
            f"HYPRLAND_INSTANCE_SIGNATURE={sig}\0PATH=/usr/bin\0".encode()
        )
        (d / "cgroup").write_text(cgroup + "\n")
        (d / "cmdline").write_bytes((cmdline or comm).replace(" ", "\0").encode() + b"\0")

    def run_dry(self, cur="nouvelle"):
        env = dict(os.environ)
        env["HYPRLAND_INSTANCE_SIGNATURE"] = cur
        env["SASQUATCH_PROC_ROOT"] = str(self.proc)
        return subprocess.run(
            ["bash", str(SCRIPT), "--dry-run"],
            capture_output=True, text=True, env=env, timeout=30,
        )

    def test_demon_ancienne_signature_vise(self):
        self.fake_pid(101, "mako", "ancienne")
        r = self.run_dry()
        self.assertIn("tuerait 101", r.stdout)

    def test_fenetre_utilisateur_epargnee(self):
        self.fake_pid(102, "kitty", "ancienne")
        self.fake_pid(103, "firefox", "ancienne")
        r = self.run_dry()
        self.assertIn("aucun orphelin", r.stdout)

    def test_service_systemd_epargne(self):
        # La barre (quickshell) gérée par systemd ne doit jamais être tuée.
        self.fake_pid(
            104, "quickshell", "ancienne",
            cgroup="0::/user.slice/user-1000.slice/user@1000.service/app.slice/sasquatch-bar.service",
        )
        r = self.run_dry()
        self.assertIn("aucun orphelin", r.stdout)

    def test_signature_courante_epargnee(self):
        self.fake_pid(105, "mako", "nouvelle")
        r = self.run_dry()
        self.assertIn("aucun orphelin", r.stdout)

    def test_serveur_cc_hors_systemd_vise(self):
        self.fake_pid(106, "python3", "ancienne",
                      cmdline="python3 /home/u/.config/cc/server.py")
        r = self.run_dry()
        self.assertIn("tuerait 106", r.stdout)

    def test_editeur_sur_server_py_epargne(self):
        # Une cmdline contenant cc/server.py ne suffit pas : il faut
        # l'interpréteur python exécutant ce script.
        self.fake_pid(109, "nvim", "ancienne",
                      cmdline="nvim /home/u/.config/cc/server.py")
        self.fake_pid(110, "python3", "ancienne",
                      cmdline="python3 -u /home/u/.config/cc/sidebar/server.py")
        r = self.run_dry()
        self.assertNotIn("tuerait 109", r.stdout)
        self.assertIn("tuerait 110", r.stdout)

    def test_python_quelconque_epargne(self):
        self.fake_pid(107, "python3", "ancienne", cmdline="python3 mon-script.py")
        r = self.run_dry()
        self.assertIn("aucun orphelin", r.stdout)

    def test_hors_session_rien(self):
        self.fake_pid(108, "mako", "ancienne")
        env = dict(os.environ)
        env.pop("HYPRLAND_INSTANCE_SIGNATURE", None)
        env["SASQUATCH_PROC_ROOT"] = str(self.proc)
        r = subprocess.run(["bash", str(SCRIPT), "--dry-run"],
                           capture_output=True, text=True, env=env, timeout=30)
        self.assertIn("hors session", r.stdout)


if __name__ == "__main__":
    unittest.main()
