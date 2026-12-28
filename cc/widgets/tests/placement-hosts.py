#!/usr/bin/env python3
"""placement-hosts.py — placement par hôte et chevauchements (stdlib seule).

Sans serveur, sur un widgets.json temporaire.  Usage : python3 <ce fichier>
"""
import json
import os
import sys
import tempfile

CC = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TMP = tempfile.TemporaryDirectory()
os.environ["SASQUATCH_WIDGETS_JSON"] = os.path.join(TMP.name, "widgets.json")
os.environ.pop("SASQUATCH_REGISTRY_JSON", None)
sys.path.insert(0, CC)

import widgets_json as wj  # noqa: E402

wj._wallpaper_context = lambda: (None, None)     # aucun fond réel lu
SCREEN = {"w": 2560, "h": 1440}
FAILS = []


def check(label, ok):
    print("  %s %s" % ("OK  " if ok else "FAIL", label))
    if not ok:
        FAILS.append(label)


def reset(placement=None):
    doc = {"version": 1, "revision": 0, "seq": {}, "instances": []}
    wj._write(doc)
    for host in ("background", "cc"):
        for _ in range(2):
            wj.apply({"op": "add", "type": "clock", "host": host, "screen": SCREEN})
    if placement is not None:
        doc = wj.get()
        doc["placement"] = placement
        wj._write(doc)


def of(host):
    return [i for i in wj.get()["instances"] if i["host"] == host]


def geos(host):
    return [i["geo"] for i in of(host)]


def raw():
    with open(wj.WIDGETS_FILE, "rb") as f:
        return f.read()


def refused(op):
    before = raw()
    try:
        wj.apply(op)
    except wj.OpError as exc:
        return str(exc), raw() == before
    return None, False


def auto(host, **kw):
    op = {"op": "autoplace", "host": host, "strategy": "grid", "screen": SCREEN}
    op.update(kw)
    reply = wj.apply(op)
    assert reply["ok"], reply
    return reply


def disjoint(host):
    boxes = []
    for g in geos(host):
        if host == "cc":
            boxes.append((g["col"], g["row"], g["w"], g["h"]))
        else:
            boxes.append((g["x"] * SCREEN["w"], g["y"] * SCREEN["h"], g["w"], g["h"]))
    return not any(a[0] + .5 < b[0] + b[2] and b[0] + .5 < a[0] + a[2]
                   and a[1] + .5 < b[1] + b[3] and b[1] + .5 < a[1] + a[3]
                   for n, a in enumerate(boxes) for b in boxes[n + 1:])


print("== placement par hôte ==")
reset()
auto("cc", margin=10)
auto("background", margin=40)
p = wj.get()["placement"]
check("cc puis background : les deux survivent",
      p["cc"]["margin"] == 10 and p["background"]["margin"] == 40)

reset()
auto("cc")
before, data = geos("cc") + geos("background"), raw()
r = wj.apply({"op": "reapply"})
check("reapply après cc seul : skipped, rien ne bouge",
      r.get("skipped") is True and geos("cc") + geos("background") == before
      and raw() == data)

reset()
auto("background")
placed = geos("background")
auto("cc")
board = geos("cc")
wj.apply({"op": "move", "id": of("background")[0]["id"],
          "geo": {"x": 0.0, "y": 0.0}, "screen": SCREEN})
r = wj.apply({"op": "reapply"})
check("reapply rejoue le fond après un autoplace cc",
      not r.get("skipped") and geos("background") == placed and geos("cc") == board)

print("== migration ==")
for flat_host, key in (("background", "background"), ("cc", "cc"), (None, "background"),
                       ("bar", "background")):
    flat = {"strategy": "grid", "margin": 33, "auto": True}
    if flat_host:
        flat["host"] = flat_host
    reset(flat)
    wj.apply({"op": "style", "id": of("cc")[0]["id"], "style": {"alpha": 0.1}})
    p = wj.get()["placement"]
    check("plat host=%s → %s" % (flat_host, key),
          list(p) == [key] and p[key]["margin"] == 33 and p[key]["host"] == key)

reset({"strategy": "grid", "host": "cc"})
check("plat cc : reapply skipped", wj.apply({"op": "reapply"}).get("skipped") is True)
reset({"strategy": "grid", "host": "background"})
check("plat background : reapply rejoue", not wj.apply({"op": "reapply"}).get("skipped"))
for bad in ("n'importe quoi", [1], {"background": 3}, {"strategy": ["x"]},
            {"background": {"strategy": "grid", "margin": "abc"}}):
    reset(bad)
    check("bloc abîmé ignoré : %r" % (bad,),
          wj.apply({"op": "reapply"}).get("skipped") is True)

print("== setplacement ==")
reset()
auto("background")
msg, clean = refused({"op": "setplacement", "host": "cc", "auto": False})
check("hôte sans placement : erreur claire, rien écrit", clean and "le CC" in msg)
auto("cc")
p = wj.apply({"op": "setplacement", "auto": False})["placement"]
check("sans host = background", not p["background"]["auto"] and p["cc"]["auto"])
p = wj.apply({"op": "setplacement", "host": "cc", "auto": False})["placement"]
p = wj.apply({"op": "setplacement", "auto": True})["placement"]
check("host=cc ne touche que cc", p["background"]["auto"] and not p["cc"]["auto"])

print("== chevauchements ==")
reset()
a, b = of("cc")
for kind, geo in (("move", {"col": b["geo"]["col"], "row": b["geo"]["row"]}),
                  ("resize", {"w": 12, "h": 12})):
    msg, clean = refused({"op": kind, "id": a["id"], "geo": geo})
    check("%s cc en overlap refusé sans écriture" % kind,
          clean and msg == "chevauche %s" % b["id"])
for host in ("cc", "background"):
    target = of(host)[0]["geo"]
    new = wj.apply({"op": "add", "type": "clock", "host": host, "geo": target,
                    "screen": SCREEN})["instance"]["geo"]
    check("add %s en overlap : relocalisé, taille gardée" % host,
          disjoint(host) and (new["w"], new["h"]) == (target["w"], target["h"]))
a, b = of("background")[:2]
g = wj.apply({"op": "move", "id": a["id"], "screen": SCREEN,
              "geo": {"x": b["geo"]["x"], "y": b["geo"]["y"]}})["instance"]["geo"]
check("move background en overlap accepté",
      (g["x"], g["y"]) == (b["geo"]["x"], b["geo"]["y"]))

print("\n== bilan : %d échec(s) ==" % len(FAILS))
sys.exit(1 if FAILS else 0)
