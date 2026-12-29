#!/usr/bin/env python3
"""よはく : composition, contraste, commandes, grille de détail."""
import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

CC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

JS = r"""
const fs = require('fs'), vm = require('vm'), assert = require('assert');
function load(p) {
  const c = {};
  vm.runInNewContext(fs.readFileSync(p, 'utf8').replace(/^\.pragma.*$/m, ''), c);
  return c;
}
const Y = load(process.argv[1] + '/widgets/Sasquatch/Widgets/Yohaku.js');
const F = load(process.argv[1] + '/qml/Fude.js');
const white = {r: .92, g: .92, b: .93}, dark = {r: .08, g: .08, b: .1};
function grid(f) {
  const values = [], detail = [];
  for (let y = 0; y < 18; y++) for (let x = 0; x < 32; x++) {
    values.push(f(x, y)[0]); detail.push(f(x, y)[1]);
  }
  return {w: 32, h: 18, values, detail};
}
const o = {screenW: 1920, screenH: 1080, margin: 64, colW: 800, imgW: 1920, imgH: 1080,
           ink: white, wash: dark};
// sujet texturé à gauche -> encre à droite, et inversement
assert.strictEqual(Y.place(grid(x => [.2, x < 14 ? .2 : 0]), o).side, 'right');
assert.strictEqual(Y.place(grid(x => [.2, x > 18 ? .2 : 0]), o).side, 'left');
assert.strictEqual(Y.place(grid(() => [.2, 0]), o).side, 'left');   // égalité
assert.strictEqual(Y.place({w: 32, h: 18, values: []}, o).alpha, .82);
// image sombre : aucun voile ; image claire : contraste 4,5 tenu
assert.strictEqual(Y.place(grid(() => [.05, 0]), o).alpha, 0);
const b = Y.place(grid(() => [.9, 0]), o);
assert(b.alpha > .5 && Y.contrast(Y.relLum(white), b.backdrop) >= 4.49);
// couleur d'état lisible sur clair comme sur sombre
const warn = {r: .976, g: .886, b: .686};
for (const bg of [1, .5, .02])
  assert(Y.contrast(Y.relLum(Y.readable(warn, bg, 3.2)), bg) >= 3.19, 'warn ' + bg);
assert.strictEqual(Y.readable(warn, -1, 3.2).g, warn.g);
// cadrage : une image 4:3 sur un écran 16:9 est rognée en haut et en bas
const c = Y.cover(1920, 1080, 1600, 1200);
assert(c.sx === 1 && c.oy > .12 && c.oy < .13);
// commandes : romaji, français accentué, katakana
const cmds = [{id: 'a', label: 'ほんやく', keys: ['ほんやく', 'Traduire', 'honyaku']},
              {id: 'b', label: 'しすてむ', keys: ['しすてむ', 'Système']}];
assert.strictEqual(F.match('hony', cmds, 5)[0].id, 'a');
assert.strictEqual(F.match('systeme', cmds, 5)[0].id, 'b');
assert.strictEqual(F.match('ホンヤク', cmds, 5)[0].id, 'a');
assert.strictEqual(F.match('', cmds, 5).length, 0);
"""


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class YohakuTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "node absent")
    def test_js(self):
        r = subprocess.run(["node", "-e", JS, CC], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_grille_de_detail(self):
        try:
            from PIL import Image, ImageDraw
        except ImportError:
            self.skipTest("Pillow absent")
        sys.path.insert(0, CC)
        ta = load("ta", os.path.join(CC, "..", "scripts", "theme-apply.py"))
        wp = load("wp", os.path.join(CC, "wallpaper.py"))
        img = Image.new("RGB", (640, 360), (128, 128, 128))
        d = ImageDraw.Draw(img)
        for x in range(0, 320, 8):       # rayures à gauche, aplat à droite
            d.rectangle([x, 0, x + 3, 359], fill=(20, 20, 20))
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "w.png")
            img.save(path)
            grid = ta.lumgrid(path)
            det = grid["detail"]
            self.assertEqual(len(det), 32 * 18)
            self.assertGreater(det[5], 0.05)
            self.assertLess(det[27], 0.01)
            wp._read_config = lambda: (tmp, path)
            api = wp.lumgrid()
            self.assertEqual(api["detail"], det)
            self.assertEqual(api["values"], grid["values"])

    def test_accent2_opaque(self):
        ta = load("ta2", os.path.join(CC, "..", "scripts", "theme-apply.py"))
        p = {k: "#112233" for k in ("BG", "BG_ALT", "FG", "FG_DIM", "ACCENT",
                                    "GREEN", "YELLOW", "RED")}
        p["ACCENT2"] = "#aa88ff"
        self.assertIn('accent2: "#aa88ff"', ta.b_cc(p))


if __name__ == "__main__":
    unittest.main()
