"""Garde systemd : tout service qui redémarre a une borne anti crash-loop."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SERVICES = [
    "cc/sasquatch-cc.service",
    "cc/bar/bar.service",
    "cc/background/sasquatch-bg.service",
    "cc/sidebar/sasquatch-sidebar.service",
    "scripts/sasquatch-hotcorner.service",
    "fcitx5/fcitx5.service",
    "aiko/aiko.service",
]


class TestServicesGuard(unittest.TestCase):
    def test_borne_crash_loop_partout(self):
        for rel in SERVICES:
            texte = (ROOT / rel).read_text()
            with self.subTest(service=rel):
                self.assertIn("Restart=", texte)
                self.assertIn("StartLimitIntervalSec=", texte)
                self.assertIn("StartLimitBurst=", texte)
                # La borne vit dans [Unit], avant [Service].
                self.assertLess(texte.index("StartLimitBurst="), texte.index("[Service]"))


if __name__ == "__main__":
    unittest.main()
