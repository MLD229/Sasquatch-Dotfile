#!/usr/bin/env python3
"""widgets_ops.py — les opérations de `widgets_json.apply()`, une fonction par `op`.

Aucun chemin de fichier ici : la façade `widgets_json` fournit un objet `IO`
(lecture, écriture, registre, fond d'écran) à chaque appel. Ce module est donc
testable avec un faux IO, et les tests existants qui surchargent les chemins ou
`_wallpaper_context` sur `widgets_json` continuent de fonctionner.

Forme d'un handler : `fn(ctx) -> (instance, extra)`
  - `instance` : dict renvoyé dans la réponse (ou None) ;
  - `extra`    : dict fusionné dans la réponse (ou None) ;
  - ou `NoWrite(reply)` : réponse immédiate, le fichier n'est PAS touché
    (aucune révision) — `reapply` ignoré, `autoplace` sans place.

`apply()` écrit ensuite UNE révision, relit le fichier, et renvoie la version
relue (c'est elle qui fait foi).
"""

import collections

import autoplace
import widgets_doc as doc_ops
from widgets_rules import (GRID_COLUMNS, GRID_ROWS_MAX, OpError, clean_geo,
                           clean_options, clean_style, entry_of, host_of, px,
                           require_component, screen_of, to_int, variant_cell,
                           variant_of, GEO_KEYS, explicit_screen)

# Fonctions fournies par la façade, résolues À CHAQUE appel (donc surchargeables).
IO = collections.namedtuple("IO", "read write registry registry_file wallpaper")


class NoWrite(object):
    """Réponse immédiate : aucune écriture, aucune révision."""

    def __init__(self, reply):
        self.reply = reply


class Ctx(object):
    """Ce qu'un handler voit : l'opération, le document, le registre, l'IO."""

    def __init__(self, op, kind, doc, registry, io):
        self.op = op
        self.kind = kind
        self.doc = doc
        self.registry = registry
        self.io = io

    def instance(self):
        """(instance, entrée de registre) de l'`id` demandé."""
        _, inst = doc_ops.find(self.doc, self.op.get("id"))
        return inst, entry_of(self.registry, inst.get("type"))


# ── add / rm ────────────────────────────────────────────────────────────────
def _add(c):
    op, doc = c.op, c.doc
    widget_type = op.get("type")
    if not isinstance(widget_type, str):
        raise OpError("champ `type` manquant")
    entry = entry_of(c.registry, widget_type)
    # Type déclaré mais non livré : refus net, jamais une instance fantôme
    # que l'hôte ne saurait pas dessiner (brief bugs §1.5).
    require_component(entry, c.io.registry_file())

    host = host_of(entry, op.get("host") or (entry.get("hosts") or ["cc"])[0])
    variant = variant_of(entry, op.get("variant"))
    cell = variant_cell(entry, variant)
    screen = screen_of(op)

    if host == "cc":
        # Première cellule libre de la grille 12 colonnes (jamais un coin fixe :
        # deux ajouts ne peuvent pas se recouvrir).
        col, row = doc_ops.free_grid(doc, cell["cell"][0], cell["cell"][1])
        default_geo = {"col": col, "row": row,
                       "w": cell["cell"][0], "h": cell["cell"][1]}
    elif host == "background":
        fx, fy = doc_ops.free_fraction(doc, cell["w"], cell["h"], screen)
        default_geo = {"x": fx, "y": fy, "w": cell["w"], "h": cell["h"]}
    else:
        default_geo = {"slot": len(list(doc_ops.of_host(doc, host)))}
    geo = clean_geo(host, op.get("geo") or default_geo, ref=default_geo, screen=screen)

    wanted = op.get("id") if isinstance(op.get("id"), str) else None
    instance = {
        "id": doc_ops.unique_id(doc, widget_type, wanted),
        "type": widget_type,
        "host": host,
        "variant": variant,
        "geo": geo,
        "style": clean_style(entry, op.get("style")),
        "options": clean_options(entry, op.get("options")),
    }
    doc["instances"].append(instance)
    return instance, None


def _rm(c):
    index, instance = doc_ops.find(c.doc, c.op.get("id"))
    del c.doc["instances"][index]
    doc_ops.reslot_order(c.doc)
    return {"id": instance["id"]}, None


# ── move / resize / style / option ──────────────────────────────────────────
def _move_resize(c):
    instance, entry = c.instance()
    host = host_of(entry, instance.get("host"))
    keys = GEO_KEYS[host] if c.kind == "move" else ("w", "h")
    if host in ("bar", "subpage") and c.kind == "resize":
        raise OpError("hôte %s : pas de resize (l'ordre fait la place)" % host)
    instance["geo"] = clean_geo(host, c.op.get("geo") or {}, ref=instance.get("geo"),
                                keys=keys, screen=screen_of(c.op))
    return instance, None


def _style(c):
    instance, entry = c.instance()
    instance["style"] = clean_style(entry, c.op.get("style"), ref=instance.get("style"))
    return instance, None


def _option(c):
    instance, entry = c.instance()
    key = c.op.get("key")
    if not isinstance(key, str) or key not in (entry.get("options") or {}):
        raise OpError("option inconnue pour %r : %r" % (entry.get("id"), key))
    if "value" not in c.op:
        raise OpError("champ `value` manquant")
    instance["options"] = clean_options(entry, {key: c.op["value"]},
                                        ref=instance.get("options"))
    return instance, None


# ── variant ─────────────────────────────────────────────────────────────────
def _variant(c):
    instance, entry = c.instance()
    new_variant = variant_of(entry, c.op.get("variant"))
    instance["variant"] = new_variant
    # La variante définit la taille : on recale la géométrie dessus, sinon
    # « compact » garderait la place du « hero » (brief bugs §2).
    cell = variant_cell(entry, new_variant)
    host = instance.get("host")
    if host == "cc":
        geo = dict(instance.get("geo") or {})
        width = min(GRID_COLUMNS, cell["cell"][0])
        height = max(1, cell["cell"][1])
        col = int(geo.get("col", 0) or 0)
        row = int(geo.get("row", 0) or 0)
        col = min(col, GRID_COLUMNS - width)
        if not doc_ops.grid_free_at(c.doc, instance.get("id"), col, row, width, height):
            col, row = doc_ops.free_grid(c.doc, width, height,
                                         skip_id=instance.get("id"),
                                         rows=max(row + height, 1) + GRID_ROWS_MAX // 2)
        geo.update({"col": col, "row": row, "w": width, "h": height})
        instance["geo"] = clean_geo("cc", geo, ref=geo)
    elif host == "background":
        geo = dict(instance.get("geo") or {})
        geo.update({"w": cell["w"], "h": cell["h"]})
        instance["geo"] = clean_geo("background", geo, ref=geo, screen=screen_of(c.op))
    return instance, None


# ── reorder / setplacement ──────────────────────────────────────────────────
def _reorder(c):
    index, instance = doc_ops.find(c.doc, c.op.get("id"))
    target = to_int(c.op.get("to"), "to", 0, max(0, len(c.doc["instances"]) - 1))
    c.doc["instances"].insert(target, c.doc["instances"].pop(index))
    doc_ops.reslot_order(c.doc)
    return {"id": instance["id"], "to": target}, None


def _setplacement(c):
    # Interrupteur « Suivre le fond d'écran » du Studio : on n'écrit QUE le
    # drapeau, sans replacer les widgets (un toggle ne déplace rien).
    remembered = c.doc.get("placement")
    if not isinstance(remembered, dict) or not remembered.get("strategy"):
        raise OpError("aucun placement mémorisé — lancez « Placer les widgets » une fois")
    remembered["auto"] = bool(c.op.get("auto", True))
    return None, {"placement": remembered}


# ── autoplace ───────────────────────────────────────────────────────────────
def _autoplace(c):
    """Placement intelligent : le calcul vit dans autoplace.py (fonctions pures),
    l'écriture reste ICI. Tout ou rien : si un widget n'a pas de place,
    `place()` renvoie ok:false et on sort AVANT toute écriture (aucune révision,
    rien de déplacé — c'est la contrainte « on ne force pas »)."""
    op, doc = c.op, c.doc
    host = op.get("host") or "background"
    if host not in ("background", "cc"):
        raise OpError("autoplace : hôte non géré %r (background|cc)" % host)
    strategy = op.get("strategy") or "auto"
    if strategy not in autoplace.STRATEGIES:
        raise OpError("autoplace : stratégie inconnue %r (%s)"
                      % (strategy, ", ".join(autoplace.STRATEGIES)))
    screen = screen_of(op)
    # Bornes d'entrée (brief encre §C.1) : margin / gap viennent d'un champ du
    # Studio → nombre fini, 0..512, sinon OpError lisible.
    margin = px(op.get("margin", 24), "margin")
    gap = px(op.get("gap", 12), "gap")
    corner = op.get("corner") or "tr"
    wallpaper_path, lumgrid = c.io.wallpaper()
    computed = autoplace.place(
        doc["instances"], host=host, strategy=strategy, margin=margin, gap=gap,
        corner=corner, ids=op.get("ids"), screen=screen,
        wallpaper=wallpaper_path, lumgrid=lumgrid)
    if not computed.get("ok"):
        return NoWrite(computed)

    keys = ("x", "y", "w", "h") if host == "background" else ("col", "row", "w", "h")
    placed = []
    for item in computed["placed"]:
        _, inst = doc_ops.find(doc, item["id"])
        # Même validateur que `move` : les bornes de l'hôte s'appliquent.
        inst["geo"] = clean_geo(host, dict((k, item[k]) for k in keys),
                                ref=inst.get("geo"), screen=screen)
        entry = {"id": item["id"]}
        entry.update(inst["geo"])
        placed.append(entry)
    # Mémorisé : c'est ce bloc qui fait « suivre » le placement quand le papier
    # peint change (op `reapply`, appelée par apply-wallpaper.sh). `auto` =
    # l'interrupteur « Suivre le fond d'écran » du Studio.
    previous = doc.get("placement")
    doc["placement"] = {
        "strategy": strategy,
        "margin": margin,
        "gap": gap,
        "corner": corner,
        "host": host,
        "auto": bool(op.get("auto", True)),
    }
    # Résolution réelle : mémorisée pour que `reapply` (qui n'a pas de client
    # derrière lui) replace sur le bon écran. Sans `screen` valide dans cette
    # requête, on garde celle déjà connue ; un document ancien n'en a pas et
    # `reapply` retombe alors sur le repli nominal, comme avant.
    known = explicit_screen(op) or explicit_screen(previous)
    if known:
        doc["placement"]["screen"] = {"w": known[0], "h": known[1]}
    return None, {"placed": placed, "unplaced": [], "strategy": strategy,
                  "note": computed.get("note", ""), "placement": doc["placement"]}


HANDLERS = {
    "add": _add, "rm": _rm, "move": _move_resize, "resize": _move_resize,
    "style": _style, "variant": _variant, "option": _option,
    "reorder": _reorder, "setplacement": _setplacement, "autoplace": _autoplace,
}


# ── Point d'entrée ──────────────────────────────────────────────────────────
def _reapply(io, request):
    """`reapply` : rejoue le DERNIER placement mémorisé (le fond « suit »).

    apply-wallpaper.sh l'appelle après chaque changement de papier peint.
    `auto: false` (Studio) = on ne touche à rien. Renvoie (réponse, None) si
    ignoré, sinon (None, opération autoplace équivalente). La résolution est
    celle mémorisée avec le placement ; un `screen: {w, h}` valide dans la
    requête `reapply` la remplace (changement de moniteur).
    """
    doc0 = io.read()
    remembered = doc0.get("placement") or {}
    if (not isinstance(remembered, dict) or not remembered.get("strategy")
            or not remembered.get("auto", True)):
        return {"ok": True, "revision": doc0.get("revision"), "skipped": True,
                "reason": "placement auto désactivé"}, None
    op = dict(remembered)
    op["op"] = "autoplace"
    if explicit_screen(request):
        op["screen"] = request["screen"]
    return None, op


def apply(op, io):
    """Applique UNE opération, écrit, relit, renvoie la nouvelle révision."""
    if not isinstance(op, dict):
        raise OpError("opération attendue (objet JSON)")
    kind = op.get("op")
    if not isinstance(kind, str):
        raise OpError("champ `op` manquant")
    if kind not in HANDLERS and kind != "reapply":
        raise OpError("opération inconnue : %r" % kind)

    if kind == "reapply":
        early, op = _reapply(io, op)
        if early is not None:
            return early
        kind = "autoplace"

    registry = io.registry()
    doc = io.read()
    out = HANDLERS[kind](Ctx(op, kind, doc, registry, io))
    if isinstance(out, NoWrite):
        return out.reply
    instance, extra = out

    doc["version"] = 1
    doc["revision"] = int(doc.get("revision") or 0) + 1
    io.write(doc)

    # Relecture obligatoire : c'est le fichier relu qui fait foi.
    fresh = io.read()
    if fresh.get("revision") != doc["revision"]:
        raise OpError("relecture incohérente (révision %r au lieu de %r)"
                      % (fresh.get("revision"), doc["revision"]))
    written = None
    if instance and instance.get("id"):
        for inst in fresh["instances"]:
            if inst.get("id") == instance["id"]:
                written = inst
                break
    reply = {"ok": True, "revision": fresh["revision"]}
    if instance is not None:
        reply["instance"] = written or instance
    if extra:
        reply.update(extra)
    return reply
