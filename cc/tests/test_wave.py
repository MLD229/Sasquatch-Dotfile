#!/usr/bin/env python3
"""ふでなみ et pages de toutes les familles."""
import json
import os
import re
import shutil
import subprocess
import unittest

CC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODULE = os.path.join(CC, "widgets", "Sasquatch", "Widgets")


def read(*parts):
    with open(os.path.join(*parts), encoding="utf-8") as f:
        return f.read()


def code(*parts):
    return re.sub(r"//.*", "", read(*parts))


JS = r"""
const fs = require('fs'), vm = require('vm'), assert = require('assert');
const W = {};
vm.runInNewContext(fs.readFileSync(process.argv[1], 'utf8').replace(/^\.pragma.*$/m, ''), W);
assert.strictEqual(W.resample([0, 1], 5)[2], 0.5);
assert.strictEqual(W.resample([], 8).length, 8);
let v = W.step([], [1, 1], 4, 50, 100);
assert(v[0] > 0.7 && v[0] < 1, 'montee vive');
let d = W.step(v, [0, 0], 4, 50, 100);
assert(d[0] < v[0] && d[0] > 0, 'retombee');
for (let i = 0; i < 80; i++) d = W.step(d, [0, 0], 4, 90, 100);
assert.strictEqual(d[0], 0);
assert.strictEqual(W.step([], [1], 3, 0, 250)[0], 1);
assert(W.same([0, 0], [0, 0.001]) && !W.same([0], [0.1]));
// nombre fixe : étirer grossit les barres existantes
assert(W.barWidth(480, 24, 0.55) > W.barWidth(240, 24, 0.55) * 1.9);
assert(Math.abs(W.barX(480, 24, 0.55, 23) + W.barWidth(480, 24, 0.55) - 480) < 10);
"""


class WaveTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "node absent")
    def test_calcul(self):
        r = subprocess.run(["node", "-e", JS, os.path.join(MODULE, "Wave.js")],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_abonnement_et_budget(self):
        src = code(MODULE, "widgets", "WaveWidget.qml")
        self.assertIn("onWaveKeyChanged: root.vizSync", src)
        self.assertIn("Music.wantViz(root.waveKey", src)
        self.assertNotRegex(src, r"\bTimer\b|wantStatus|Api\.|Animation\b")

    def test_barre_sans_contour_et_ressources_valeurs(self):
        bar = read(CC, "bar", "bar.json")
        self.assertIn('"borderAlpha": 0.0', bar)
        self.assertIn('"borderHoverAlpha": 0.0', bar)
        pill = code(CC, "bar", "qml", "Pill.qml")
        self.assertIn("border.width: 0", pill)
        res = code(MODULE, "widgets", "ResourcesWidget.qml")
        self.assertIn("gibPair(root.ramUsed, root.ramTotal)", res)
        self.assertIn("gibPair(root.vramUsed, root.vramTotal)", res)
        self.assertIn('valueMode !== "percent"', res)
        media = code(MODULE, "widgets", "MediaWidget.qml")
        self.assertIn("var slot = w / n", media)

    def test_encres_des_autres_familles(self):
        for name in ("Apps", "Calendar", "Connectivity", "Notes", "Notifications",
                     "Tasks", "Toggles", "Workspaces", "Wave"):
            src = code(MODULE, "widgets", name + "Widget.qml")
            src = re.sub(r"(root\.tone|Theme\.toneOn)\((Theme\.mix\()?Theme\.\w+(, Theme\.\w+)?", "", src)
            with self.subTest(name):
                self.assertNotRegex(src, r"Theme\.(ink|inkDim|vizA|vizB|hot|warn|good|glassBtn|text|border)\b")

    def test_chaque_type_a_une_page_et_des_libelles(self):
        registry = json.loads(read(MODULE, "registry.json"))["widgets"]
        store = read(MODULE, "WidgetStore.qml")
        pages = json.loads("[" + re.search(r"pageTypes: \[([^\]]*)\]", store).group(1) + "]")
        self.assertEqual(sorted(pages), sorted(w["id"] for w in registry))
        page = read(CC, "pages", "WidgetPage.qml")
        for widget in registry:
            for key, spec in widget["options"].items():
                with self.subTest(widget=widget["id"], option=key):
                    self.assertRegex(page, r"\b%s: Lang\.t\(" % key)
                    for value in spec.get("values", []):
                        self.assertRegex(page, r"\b%s: Lang\.t\(" % value)



class Regression20261231(unittest.TestCase):
    def test_no_valueless_property_and_no_bar_border(self):
        import re
        from pathlib import Path
        for qml in Path(CC).rglob("*.qml"):
            src = qml.read_text()
            self.assertIsNone(re.search(r"(?m)^\s*property\s+\w+\s+\w+:\s*$", src), str(qml))
        for qml in (Path(CC) / "bar").rglob("*.qml"):
            for m in re.finditer(r"border\.width:\s*([^\n]+)", qml.read_text()):
                self.assertEqual(m.group(1).strip(), "0", str(qml))


if __name__ == "__main__":
    unittest.main()
