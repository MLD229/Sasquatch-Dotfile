#!/usr/bin/env python3
"""widgets_doc.py — opérations PURES sur le document widgets.json en mémoire.

Recherche d'instance, identifiants monotones, ordre des hôtes ordonnés, et
recherche de place libre pour un `add` (grille `cc` / cascade du fond).
Rien n'est lu ni écrit sur disque ici. Le placement GLOBAL intelligent
(`autoplace`) reste dans autoplace.py : ce module ne fait que le « premier
emplacement libre » d'un ajout ou d'un changement de variante.
"""

from widgets_rules import (CASCADE_STEP, GRID_COLUMNS, GRID_ROWS_MAX, OpError,
                           bg_bounds, clamp)


def of_host(doc, host, skip_id=None):
    """Instances (dict) de `host`, sauf celle dont l'id vaut `skip_id`."""
    for inst in doc["instances"]:
        if not isinstance(inst, dict) or inst.get("host") != host:
            continue
        if skip_id is not None and inst.get("id") == skip_id:
            continue
        yield inst


def find(doc, instance_id):
    if not isinstance(instance_id, str) or not instance_id:
        raise OpError("id d'instance manquant")
    for index, inst in enumerate(doc["instances"]):
        if isinstance(inst, dict) and inst.get("id") == instance_id:
            return index, inst
    raise OpError("instance inconnue : %r" % instance_id)


# ── Identifiants ────────────────────────────────────────────────────────────
def _bump_seq(doc, widget_type, instance_id):
    """Un id explicite (`clock-7`) pousse le compteur au-delà : jamais réutilisé."""
    tail = instance_id.rsplit("-", 1)[-1]
    if not tail.isdigit():
        return
    seq = doc.setdefault("seq", {})
    seq[widget_type] = max(int(seq.get(widget_type) or 0), int(tail))


def unique_id(doc, widget_type, wanted=None):
    """`<type>-<n>` monotone : un id supprimé ne revient JAMAIS (brief §1.3).

    Le compteur vit dans le document (`seq`), pas dans les instances : une
    suppression ne le fait donc pas reculer, et deux instances du même type ne
    peuvent pas se retrouver avec le même identifiant.
    """
    taken = {inst.get("id") for inst in doc["instances"] if isinstance(inst, dict)}
    seq = doc.setdefault("seq", {})
    if isinstance(wanted, str) and wanted and wanted not in taken:
        _bump_seq(doc, widget_type, wanted)
        return wanted
    number = int(seq.get(widget_type) or 0)
    while True:
        number += 1
        candidate = "%s-%d" % (widget_type, number)
        if candidate not in taken:
            break
    seq[widget_type] = number
    return candidate


def reslot_order(doc):
    """Les hôtes bar/subpage sont ordonnés : slot = position dans le fichier."""
    slot = 0
    for inst in doc["instances"]:
        if isinstance(inst, dict) and inst.get("host") in ("bar", "subpage"):
            inst["geo"] = {"slot": slot}
            slot += 1


# ── Grille `cc` (brief bugs §1.1) ───────────────────────────────────────────
def cells_taken(doc, host, skip_id=None):
    """Ensemble des cellules (col, row) occupées par les instances de `host`."""
    taken = set()
    for inst in of_host(doc, host, skip_id):
        g = inst.get("geo") or {}
        col = int(g.get("col", 0) or 0)
        row = int(g.get("row", 0) or 0)
        width = max(1, int(g.get("w", 4) or 4))
        height = max(1, int(g.get("h", 2) or 2))
        for c in range(col, min(GRID_COLUMNS, col + width)):
            for r in range(row, row + height):
                taken.add((c, r))
    return taken


def _block_free(taken, col, row, width, height):
    return not any((c, r) in taken
                   for c in range(col, col + width)
                   for r in range(row, row + height))


def free_grid(doc, width, height, skip_id=None, rows=None):
    """Première cellule libre, balayage haut → bas puis gauche → droite.

    Jamais un coin fixe : deux `add` successifs du même type ne se recouvrent
    pas (brief bugs §1.1). Si la grille est pleine, on repart à (0, 0).
    """
    taken = cells_taken(doc, "cc", skip_id)
    width = max(1, min(GRID_COLUMNS, int(width)))
    height = max(1, int(height))
    for row in range(0, rows or GRID_ROWS_MAX):
        for col in range(0, GRID_COLUMNS - width + 1):
            if _block_free(taken, col, row, width, height):
                return col, row
    return 0, 0


def grid_free_at(doc, instance_id, col, row, width, height):
    """Vrai si le bloc (col,row,w,h) ne touche aucune AUTRE instance `cc`."""
    taken = cells_taken(doc, "cc", instance_id)
    if col < 0 or col + width > GRID_COLUMNS or row < 0:
        return False
    return _block_free(taken, col, row, width, height)


# ── Fond d'écran : cascade puis balayage ────────────────────────────────────
def background_rects(doc, screen):
    """Rectangles px des instances de fond, pour le test de chevauchement."""
    scr_w, scr_h = screen
    out = []
    for inst in of_host(doc, "background"):
        g = inst.get("geo") or {}
        try:
            x = float(g.get("x", 0.0)) * scr_w
            y = float(g.get("y", 0.0)) * scr_h
            w = float(g.get("w", 360))
            h = float(g.get("h", 180))
        except (TypeError, ValueError):
            continue
        out.append((x, y, w, h))
    return out


def free_fraction(doc, width, height, screen, skip_id=None):
    """Position libre du fond : cascade de 0.02 par instance, puis balayage.

    Le décalage en cascade est demandé (brief bugs §1.2) ; le balayage n'entre
    en jeu que si la cascade tombe sur un widget déjà posé. Aucun chevauchement
    tant qu'il reste de la place, et `x + w/écran <= 1` dans tous les cas.
    """
    scr_w, scr_h = screen
    width = float(width)
    height = float(height)
    max_x, max_y = bg_bounds(width, height, screen)
    occupied = background_rects(doc, screen)

    def free(x, y):
        px, py = x * scr_w, y * scr_h
        for (ox, oy, ow, oh) in occupied:
            if px < ox + ow and ox < px + width and py < oy + oh and oy < py + height:
                return False
        return True

    n = len([i for i in of_host(doc, "background") if i.get("id") != skip_id])
    base = 0.5 + CASCADE_STEP * n
    for k in range(0, 60):
        x = clamp(base + CASCADE_STEP * k, 0.0, max_x)
        y = clamp(base + CASCADE_STEP * k, 0.0, max_y)
        if free(x, y):
            return round(x, 4), round(y, 4)

    # Cascade bloquée (bord d'écran) : balayage complet, pas à pas.
    y = 0.0
    while y <= max_y:
        x = 0.0
        while x <= max_x:
            if free(x, y):
                return round(x, 4), round(y, 4)
            x += CASCADE_STEP
        y += CASCADE_STEP
    return round(max_x, 4), round(max_y, 4)
