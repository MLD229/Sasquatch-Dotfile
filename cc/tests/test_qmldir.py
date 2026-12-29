#!/usr/bin/env python3
"""qmldir : tout type livré doit être déclaré, tout déclaré doit exister.

Bug vécu le 2026-12-29 : WidgetPage.qml ajouté par la tranche 2 de la
refonte CC sans ligne dans cc/pages/qmldir -> « WidgetPage is not a type »
au premier Super+G chez Moha, invisible ici (pas de Quickshell/Qt6).
Un dossier avec qmldir n'expose que ses types déclarés : un fichier
présent mais non déclaré est un type fantôme.

    python3 -m unittest discover -s cc/tests -p 'test_qmldir.py' -v
"""
import os
import unittest

REPO = os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.abspath(__file__))))

# Fichiers volontairement hors qmldir : chargés par chemin
# (Qt.createComponent + resolvedUrl) seulement si le module Quickshell
# optionnel existe, pour qu'un import absent ne tue pas le shell.
# Voir Connectivity.qml (_make) et l'en-tête de chaque sonde.
HORS_QMLDIR = {
    "cc/widgets/Sasquatch/Widgets/BtProbe.qml",
    "cc/widgets/Sasquatch/Widgets/NetProbe.qml",
}


def parse_qmldir(path):
    """Retourne (module, {nom: fichier}, {singletons})."""
    module, declared, singletons = None, {}, set()
    with open(path, encoding="utf-8", errors="replace") as f:
        for raw in f:
            parts = raw.split("#", 1)[0].split()
            if not parts:
                continue
            if parts[0] == "module" and len(parts) >= 2:
                module = parts[1]
            elif parts[0] == "singleton" and len(parts) >= 4:
                declared[parts[1]] = parts[3]
                singletons.add(parts[1])
            elif len(parts) >= 3 and parts[0][:1].isupper():
                declared[parts[0]] = parts[2]
    return module, declared, singletons


def find_qmldirs():
    found = []
    for dirpath, dirnames, filenames in os.walk(REPO):
        dirnames[:] = [d for d in dirnames
                       if d not in (".git", "__pycache__", "_archive")]
        if "qmldir" in filenames:
            found.append(os.path.join(dirpath, "qmldir"))
    return sorted(found)


class QmldirTest(unittest.TestCase):
    def test_qmldirs_trouves(self):
        # Si ce compte tombe à 0, le test ne garde plus rien.
        self.assertGreaterEqual(len(find_qmldirs()), 3)

    def test_types_declares_et_fichiers(self):
        for qmldir in find_qmldirs():
            folder = os.path.dirname(qmldir)
            rel = os.path.relpath(qmldir, REPO)
            with self.subTest(qmldir=rel):
                module, declared, singletons = parse_qmldir(qmldir)
                self.assertIsNotNone(module, f"{rel} : ligne module absente")
                # Déclaré -> fichier présent, nom = nom du fichier.
                for name, filename in sorted(declared.items()):
                    path = os.path.join(folder, filename)
                    self.assertTrue(
                        os.path.isfile(path),
                        f"{rel} : {name} déclaré vers {filename} absent")
                    self.assertEqual(
                        os.path.splitext(os.path.basename(filename))[0], name,
                        f"{rel} : {name} != fichier {filename}")
                    # Singleton déclaré <-> pragma Singleton, les deux sens
                    # (un écart tue le shell entier au chargement).
                    with open(path, encoding="utf-8", errors="replace") as f:
                        pragma = "pragma Singleton" in f.read()
                    self.assertEqual(
                        pragma, name in singletons,
                        f"{rel} : {filename} pragma Singleton={pragma} "
                        f"mais déclaré singleton={name in singletons}")
                # Fichier présent -> déclaré (le bug WidgetPage), sauf
                # les sondes lazy documentées ci-dessus.
                for filename in sorted(os.listdir(folder)):
                    if not filename.endswith(".qml"):
                        continue
                    rel_file = os.path.relpath(
                        os.path.join(folder, filename), REPO)
                    if rel_file in HORS_QMLDIR:
                        continue
                    self.assertIn(
                        os.path.splitext(filename)[0], declared,
                        f"{rel_file} présent mais non déclaré dans {rel} : "
                        f"« {os.path.splitext(filename)[0]} is not a type »")


if __name__ == "__main__":
    unittest.main()
