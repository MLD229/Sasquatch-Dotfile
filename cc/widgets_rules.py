#!/usr/bin/env python3
"""widgets_rules.py — règles de validation de widgets.json (module PUR).

Aucun fichier lu ni écrit ici : on reçoit l'entrée du registre, la valeur
proposée par le client, la valeur actuelle (`ref`) et on rend la valeur
VALIDÉE et CLAMPÉE, ou on lève OpError (message lisible pour le client HTTP).

Règles (brief widgets v1 §4) :
  - chaque nombre est clampé sur les bornes du registre ;
  - clé inconnue = refus explicite, jamais d'écriture silencieuse.
"""

import os

GRID_COLUMNS = 12
GRID_ROWS_MAX = 64
FREE_MIN_W = 120
FREE_MIN_H = 64
FREE_MAX = 8192
SLOT_MAX = 64
# Écran de repli quand le client ne dit pas sa taille (curl, tests) : sert
# seulement à borner `x + w/écran <= 1`, jamais à décider d'un rendu.
NOMINAL_SCREEN = (1920, 1080)
# Cascade d'ajout sur le fond (brief bugs §1.2) : +0.02 par instance.
CASCADE_STEP = 0.02
GEO_KEYS = {
    "cc": ("col", "row", "w", "h"),
    "background": ("x", "y", "w", "h"),
    "bar": ("slot",),
    "subpage": ("slot",),
}
STYLE_KEYS = ("alpha", "accent", "blur", "radius", "density", "ink")
# Optionnelles : présentes seulement si posées (pas de défaut recopié).
STYLE_CHOICES = {"density": ("aere", "normal", "serre"), "ink": ("auto", "accent")}
HOSTS = ("background", "cc", "bar", "subpage")


class OpError(ValueError):
    """Opération refusée (message lisible destiné au client HTTP)."""


# ── Nombres ─────────────────────────────────────────────────────────────────
def num(value, name):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise OpError("%s doit être un nombre" % name)
    return float(value)


def clamp(value, low, high):
    return max(low, min(high, value))


def to_int(value, name, low, high):
    return int(round(clamp(num(value, name), low, high)))


def px(value, name):
    """Distance en pixels (margin / gap d'`autoplace`) : nombre FINI, borné 0..512.

    Brief encre §C.1 : ces deux valeurs viennent d'un champ du Studio, elles ne
    doivent jamais sortir de l'écran ni faire déborder le calcul. `float()` dans
    un try → message lisible (OpError), jamais une TypeError brute remontée au
    client HTTP."""
    if isinstance(value, bool):
        raise OpError("%s doit être un nombre (0..512)" % name)
    try:
        v = float(value)
    except (TypeError, ValueError):
        raise OpError("%s doit être un nombre (0..512)" % name)
    if v != v or v in (float("inf"), float("-inf")):  # NaN / ±inf
        raise OpError("%s doit être un nombre fini (0..512)" % name)
    return int(round(clamp(v, 0.0, 512.0)))


# ── Registre : type, composant, hôte, variante ──────────────────────────────
def entry_of(registry, widget_type):
    entry = registry.get(widget_type)
    if entry is None:
        raise OpError("type inconnu : %r" % widget_type)
    return entry


def require_component(entry, registry_file):
    """Refuse une entrée dont le composant n'est pas RÉELLEMENT livré.

    Deux niveaux de vérification — le champ `component` du registre, puis le
    FICHIER sur le disque, avec la MÊME règle que `WidgetRegistry.component()`
    (chemin = `<dossier du registre>/widgets/<component>`). Sans le second,
    `add` acceptait une instance que l'hôte ne savait pas dessiner.
    """
    comp = (entry.get("component") or "").strip()
    if not comp:
        raise OpError("widget %r non livré (composant vide)" % entry.get("id"))
    path = os.path.normpath(os.path.join(os.path.dirname(registry_file), "widgets", comp))
    if not os.path.isfile(path):
        raise OpError("widget %r : composant %r absent du disque"
                      % (entry.get("id"), "widgets/" + comp))


def host_of(entry, host):
    if host not in HOSTS:
        raise OpError("hôte inconnu : %r" % host)
    if host not in (entry.get("hosts") or []):
        raise OpError("hôte %r non autorisé pour %r" % (host, entry.get("id")))
    return host


def variant_of(entry, variant):
    variants = entry.get("variants") or {}
    if variant is None:
        variant = entry.get("defaultVariant") or (list(variants)[0] if variants else "normal")
    if not isinstance(variant, str):
        # Un type non hachable (liste, objet) ferait lever une TypeError au `in`.
        raise OpError("variante invalide pour %r : chaîne attendue" % entry.get("id"))
    if variant not in variants:
        raise OpError("variante inconnue pour %r : %r" % (entry.get("id"), variant))
    return variant


def variant_cell(entry, variant):
    """Taille naturelle d'une variante : px (fond) et cellules (cc)."""
    spec = (entry.get("variants") or {}).get(variant) or {}
    cell = spec.get("cell") or [4, 2]
    return {
        "w": int(spec.get("w") or 360),
        "h": int(spec.get("h") or 180),
        "cell": [int(cell[0]) if len(cell) > 0 else 4,
                 int(cell[1]) if len(cell) > 1 else 2],
    }


# ── Écran ───────────────────────────────────────────────────────────────────
def explicit_screen(op):
    """(w, h) si `op["screen"]` est une taille d'écran valide, sinon None.

    Sert aussi à relire la résolution mémorisée dans le bloc `placement`
    (même forme `{w, h}`) : un document ancien ou abîmé donne simplement None.
    """
    src = op.get("screen") if isinstance(op, dict) else None
    if not isinstance(src, dict):
        return None
    raw_w = src.get("w")
    raw_h = src.get("h")
    if isinstance(raw_w, bool) or isinstance(raw_h, bool):
        return None
    if not isinstance(raw_w, (int, float)) or not isinstance(raw_h, (int, float)):
        return None
    if raw_w != raw_w or raw_h != raw_h or abs(raw_w) == float("inf") \
            or abs(raw_h) == float("inf"):
        return None                      # NaN / ±inf : round() lèverait une erreur
    w = int(round(float(raw_w)))
    h = int(round(float(raw_h)))
    if w < 200 or h < 200:
        return None
    return (w, h)


def screen_of(op, fallback=None):
    """(w, h) de l'écran réel si le client le dit, sinon repli nominal.

    Le fond est en FRACTIONS : sans la largeur réelle, impossible de garantir
    `x + w/écran <= 1` (brief bugs §1.2). Le Studio et l'hôte de fond envoient
    donc `screen: {w, h}` ; un curl sans ce champ retombe sur 1920x1080.
    """
    return explicit_screen(op) or fallback or NOMINAL_SCREEN


def bg_bounds(width, height, screen):
    """(max_x, max_y) en fractions : `x + w/écran <= 1`, `y + h/écran <= 1`."""
    scr_w, scr_h = screen
    return (max(0.0, 1.0 - width / float(scr_w)),
            max(0.0, 1.0 - height / float(scr_h)))


# ── Géométrie, style, options ───────────────────────────────────────────────
def _merge(ref, patch, known, what, refuse):
    """`ref` + `patch` (patch partiel). Clé hors `known` → OpError(refuse(clé))."""
    if patch is None:
        patch = {}
    if not isinstance(patch, dict):
        raise OpError("%s doit être un objet" % what)
    base = dict(ref or {})
    for key, value in patch.items():
        if key not in known:
            raise OpError(refuse(key))
        base[key] = value
    return base


def clean_geo(host, geo, ref=None, keys=None, screen=None):
    """Geo validée et clampée pour `host`. `ref` = geo existante (patch partiel)."""
    allowed = keys if keys is not None else GEO_KEYS[host]
    base = _merge(ref, geo, allowed, "geo",
                  lambda k: "clé geo inconnue pour l'hôte %s : %r" % (host, k))
    if host == "cc":
        col = to_int(base.get("col", 0), "geo.col", 0, GRID_COLUMNS - 1)
        row = to_int(base.get("row", 0), "geo.row", 0, GRID_ROWS_MAX)
        width = to_int(base.get("w", 4), "geo.w", 1, GRID_COLUMNS)
        height = to_int(base.get("h", 2), "geo.h", 1, GRID_ROWS_MAX)
        width = min(width, GRID_COLUMNS)
        col = min(col, GRID_COLUMNS - width)
        return {"col": col, "row": row, "w": width, "h": height}
    if host == "background":
        width = to_int(base.get("w", 360), "geo.w", FREE_MIN_W, FREE_MAX)
        height = to_int(base.get("h", 180), "geo.h", FREE_MIN_H, FREE_MAX)
        # x + w/écran <= 1 : la borne dépend de la taille du widget.
        max_x, max_y = bg_bounds(width, height, screen or NOMINAL_SCREEN)
        return {
            "x": round(clamp(num(base.get("x", 0.0), "geo.x"), 0.0, max_x), 4),
            "y": round(clamp(num(base.get("y", 0.0), "geo.y"), 0.0, max_y), 4),
            "w": width,
            "h": height,
        }
    return {"slot": to_int(base.get("slot", 0), "geo.slot", 0, SLOT_MAX)}


def clean_style(entry, style, ref=None):
    bounds = entry.get("style") or {}
    alpha_b = bounds.get("alpha") or [0.03, 0.35]
    blur_b = bounds.get("blur") or [0, 20]
    radius_b = bounds.get("radius") or [0, 24]
    accents = bounds.get("accent") or ["auto"]

    base = _merge(ref, style, STYLE_KEYS, "style",
                  lambda k: "clé style inconnue : %r" % k)
    accent = base.get("accent", "auto")
    if accent not in accents:
        raise OpError("accent inconnu : %r (autorisés : %s)" % (accent, ", ".join(accents)))
    out = {
        "alpha": round(clamp(num(base.get("alpha", 0.08), "style.alpha"),
                             float(alpha_b[0]), float(alpha_b[1])), 3),
        "accent": accent,
        "blur": to_int(base.get("blur", 9), "style.blur", int(blur_b[0]), int(blur_b[1])),
        "radius": to_int(base.get("radius", 16), "style.radius",
                         int(radius_b[0]), int(radius_b[1])),
    }
    for key, allowed in STYLE_CHOICES.items():
        if key in base:
            if base[key] not in allowed:
                raise OpError("style.%s : %r hors de %s" % (key, base[key], allowed))
            out[key] = base[key]
    return out


def clean_options(entry, options, ref=None):
    specs = entry.get("options") or {}
    base = _merge(ref, options, specs, "options",
                  lambda k: "option inconnue pour %r : %r" % (entry.get("id"), k))
    out = {}
    for key, spec in specs.items():
        value = base.get(key, spec.get("default"))
        kind = spec.get("type")
        if kind == "int":
            out[key] = to_int(value, "option %s" % key,
                              int(spec.get("min", 0)), int(spec.get("max", 1000)))
        elif kind == "bool":
            if not isinstance(value, bool):
                raise OpError("option %s : booléen attendu" % key)
            out[key] = value
        elif kind == "enum":
            allowed = spec.get("values") or []
            if value not in allowed:
                raise OpError("option %s : valeur %r hors de %s" % (key, value, allowed))
            out[key] = value
        elif kind == "string":
            if not isinstance(value, str):
                raise OpError("option %s : chaîne attendue" % key)
            out[key] = value
        else:
            out[key] = value
    return out
