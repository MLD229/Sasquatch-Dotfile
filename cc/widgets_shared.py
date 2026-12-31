"""Réglages partagés des widgets : UNE source, projetée à chaque écriture.

Trois étages, sans recouvrement :
  socle (`doc.common`)   ce que WidgetBase dessine : radius, alpha, density, ink.
                         Tous les widgets ; exception possible (`instance.own`).
  type  (`doc.types`)    comment un type se comporte (ex. horloge : mode).
  place (instance)       variante, géométrie, options `scope: "instance"`.

Le serveur (seul écrivain) recopie socle et type dans les instances avant
chaque écriture : les lecteurs (fond, CC, barre) n'ont rien à résoudre et ne
peuvent pas diverger.
"""

COMMON_KEYS = ("radius", "alpha", "density", "ink")


def type_scoped(entry, options):
    """Les options d'une instance qui appartiennent à son TYPE."""
    specs = (entry or {}).get("options") or {}
    return {k: v for k, v in (options or {}).items()
            if k in specs and specs[k].get("scope") != "instance"}


def project(doc):
    """Recopie socle et type dans les instances (en place)."""
    common = doc.get("common") or {}
    types = doc.get("types") or {}
    for inst in doc.get("instances") or []:
        own = inst.get("own") or []
        style = inst.get("style")
        if isinstance(style, dict):
            style.pop("accent", None)       # migration douce, au prochain enregistrement
            style.pop("blur", None)
            for key in COMMON_KEYS:
                if key in common and key not in own:
                    style[key] = common[key]
        shared = types.get(inst.get("type"))
        if shared and isinstance(inst.get("options"), dict):
            inst["options"].update(shared)
    return doc
