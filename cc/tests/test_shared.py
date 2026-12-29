#!/usr/bin/env python3
"""Réglages partagés des widgets : une source, aucune divergence, aucun fantôme."""
import json
import os
import re
import sys
import tempfile
import unittest

CC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, CC)
import widgets_json  # noqa: E402

MODULE = os.path.join(CC, "widgets", "Sasquatch", "Widgets")


class SharedTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.old = widgets_json.WIDGETS_FILE
        widgets_json.WIDGETS_FILE = os.path.join(self.tmp.name, "widgets.json")

    def tearDown(self):
        widgets_json.WIDGETS_FILE = self.old
        self.tmp.cleanup()

    def op(self, **kw):
        reply = widgets_json.apply(kw)
        self.assertTrue(reply.get("ok"), reply)
        return reply

    def doc(self):
        with open(widgets_json.WIDGETS_FILE, encoding="utf-8") as f:
            return json.load(f)

    def add(self, kind, host):
        return self.op(op="add", type=kind, host=host)["instance"]["id"]

    def get(self, wid):
        return next(i for i in self.doc()["instances"] if i["id"] == wid)

    def test_option_de_type(self):
        a, b = self.add("clock", "background"), self.add("clock", "cc")
        self.op(op="option", id=b, key="mode", value="kana")
        self.assertEqual(self.get(a)["options"]["mode"], "kana")
        c = self.add("clock", "cc")
        self.assertEqual(self.get(c)["options"]["mode"], "kana")
        for w in (a, b, c):
            self.op(op="rm", id=w)
        self.assertEqual(self.get(self.add("clock", "cc"))["options"]["mode"], "kana")

    def test_option_de_place(self):
        a, b = self.add("media", "background"), self.add("media", "cc")
        self.op(op="option", id=a, key="bars", value=40)
        self.assertEqual(self.get(a)["options"]["bars"], 40)
        self.assertEqual(self.get(b)["options"]["bars"], 28)
        self.assertNotIn("bars", self.doc().get("types", {}).get("media", {}))

    def test_socle_exception_heritage(self):
        a, b = self.add("clock", "background"), self.add("notes", "cc")
        self.op(op="style", id=b, style={"radius": 4})
        self.op(op="common", key="radius", value=20)
        self.op(op="common", key="density", value="serre")
        self.assertEqual(self.get(a)["style"]["radius"], 20)
        self.assertEqual(self.get(b)["style"]["radius"], 4)
        self.assertEqual(self.get(b)["style"]["density"], "serre")
        self.op(op="inherit", id=b)
        self.assertEqual(self.get(b)["style"]["radius"], 20)
        self.assertNotIn("own", self.get(b))

    def test_refus(self):
        self.add("clock", "cc")
        for bad in ({"op": "common", "key": "accent", "value": "text"},
                    {"op": "common", "key": "density", "value": "x"},
                    {"op": "common", "key": "radius"}):
            with self.assertRaises(Exception, msg=bad):
                reply = widgets_json.apply(bad)
                if not reply.get("ok"):
                    raise ValueError(reply)

    def test_document_existant_intact(self):
        a, b = self.add("clock", "background"), self.add("clock", "cc")
        doc = self.doc()                      # divergence d'avant le partage
        doc["instances"][1]["options"]["mode"] = "analog"
        with open(widgets_json.WIDGETS_FILE, "w", encoding="utf-8") as f:
            json.dump(doc, f)
        self.op(op="move", id=a, geo={"x": 0.5, "y": 0.5})
        self.assertEqual(self.get(b)["options"]["mode"], "analog")
        self.op(op="option", id=a, key="mode", value="digital")     # « aligner »
        self.assertEqual(self.get(b)["options"]["mode"], "digital")


class FantomeTest(unittest.TestCase):
    def test_chaque_option_est_rendue(self):
        with open(os.path.join(MODULE, "registry.json"), encoding="utf-8") as f:
            registry = json.load(f)["widgets"]
        for entry in registry:
            with open(os.path.join(MODULE, "widgets", entry["component"]), encoding="utf-8") as f:
                code = re.sub(r"//.*", "", f.read())
            for key in entry.get("options", {}):
                with self.subTest(widget=entry["id"], option=key):
                    self.assertRegex(code, r"options\.%s\b" % key)
                    for name in re.findall(r"property \w+ (\w+):[^\n]*options\.%s\b" % key, code):
                        rest = code.replace("options.%s" % key, "")
                        self.assertGreater(len(re.findall(r"\b%s\b" % name, rest)), 1,
                                           "lu mais jamais utilisé")

    def test_aucun_kanji(self):
        folder = os.path.join(MODULE, "widgets")
        for name in os.listdir(folder):
            with open(os.path.join(folder, name), encoding="utf-8") as f:
                code = re.sub(r"//.*", "", f.read())
            self.assertIsNone(re.search(r"[\u3400-\u9fff]", code), name)

    def test_socle_rendu_par_la_base(self):
        with open(os.path.join(MODULE, "WidgetBase.qml"), encoding="utf-8") as f:
            base = f.read()
        for needle in ("radiusFor(base.style)", "cardAlpha(base.style",
                       "densityFactor(base.style)", "base.style.ink"):
            self.assertIn(needle, base)


if __name__ == "__main__":
    unittest.main()
