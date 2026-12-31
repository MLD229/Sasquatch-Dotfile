#!/usr/bin/env python3
"""Retrait de style.accent / style.blur : anciens fichiers et clients acceptés."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

CC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, CC)
import widgets_json  # noqa: E402

MODULE = os.path.join(CC, "widgets", "Sasquatch", "Widgets")


class RetraitStyleTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.old = widgets_json.WIDGETS_FILE
        widgets_json.WIDGETS_FILE = os.path.join(self.tmp.name, "widgets.json")

    def tearDown(self):
        widgets_json.WIDGETS_FILE = self.old
        self.tmp.cleanup()

    def doc(self):
        with open(widgets_json.WIDGETS_FILE, encoding="utf-8") as f:
            return json.load(f)

    def test_migration_douce(self):
        wid = widgets_json.apply({"op": "add", "type": "clock", "host": "cc",
                                  "style": {"blur": 9, "accent": "text"}})["instance"]["id"]
        doc = self.doc()
        doc["instances"][0]["style"].update(blur=12, accent="primary")   # ancien fichier
        with open(widgets_json.WIDGETS_FILE, "w", encoding="utf-8") as f:
            json.dump(doc, f)
        reply = widgets_json.apply({"op": "style", "id": wid,
                                    "style": {"radius": 8, "blur": 3}})       # ancien client
        self.assertTrue(reply.get("ok"), reply)
        style = self.doc()["instances"][0]["style"]
        self.assertEqual(style["radius"], 8)
        self.assertNotIn("blur", style)
        self.assertNotIn("accent", style)

    def test_cle_inconnue_toujours_refusee(self):
        wid = widgets_json.apply({"op": "add", "type": "clock", "host": "cc"})["instance"]["id"]
        try:
            reply = widgets_json.apply({"op": "style", "id": wid, "style": {"glow": 1}})
        except Exception:
            return
        self.assertFalse(reply.get("ok"), reply)

    def test_registre_nettoye(self):
        with open(os.path.join(MODULE, "registry.json"), encoding="utf-8") as f:
            for w in json.load(f)["widgets"]:
                self.assertFalse({"blur", "accent"} & set(w["style"]), w["id"])

    @unittest.skipUnless(shutil.which("node"), "node absent")
    def test_cretes(self):
        js = ("const fs=require('fs'),vm=require('vm'),a=require('assert'),W={};"
              "vm.runInNewContext(fs.readFileSync(process.argv[1],'utf8').replace(/^\\.pragma.*$/m,''),W);"
              "let p=W.hold([], [0.5], 0.1); a.strictEqual(p[0],0.5);"
              "p=W.hold(p,[0],0.1); a(Math.abs(p[0]-0.4)<1e-9);"
              "for(let i=0;i<9;i++)p=W.hold(p,[0],0.1); a.strictEqual(p[0],0);")
        r = subprocess.run(["node", "-e", js, os.path.join(MODULE, "Wave.js")],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)


if __name__ == "__main__":
    unittest.main()
