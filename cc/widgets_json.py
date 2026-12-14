#!/usr/bin/env python3
"""widgets_json.py — écrivain UNIQUE de cc/widgets.json (brief widgets v1 §4).

Le QML (Studio, drag, panneau de style) et la barre ne réécrivent JAMAIS le
fichier : ils passent par POST /api/widgets, donc par `apply()` ici.

Ce fichier est la FAÇADE (API et CLI inchangées). Le travail est réparti :
  widgets_rules.py  validation / clamp (pur : bornes du registre, clés connues)
  widgets_doc.py    recherche d'instance, ids monotones, place libre (pur)
  widgets_ops.py    une fonction par opération (add, move, style, autoplace…)
  widgets_store.py  lecture / écriture atomique / verrou / registre (disque)
  autoplace.py      calcul des géométries du placement intelligent (pur)
  widgets_routes.py collage HTTP pour server.py (codes, enveloppes)
Ici : les chemins (surchargeables par l'environnement), la mise en relation
des modules, et la CLI.

Règles (brief §4), inchangées :
  - `type` validé contre le registre (`cc/widgets/Sasquatch/Widgets/registry.json`) ;
  - clé inconnue = refus explicite ; chaque nombre clampé sur les bornes ;
  - `revision` incrémentée à chaque écriture ;
  - écriture atomique, 4 espaces ; APRÈS écriture : relecture obligatoire, et
    c'est la version relue qui est renvoyée
    ({"ok": true, "revision": N, "instance": {...}}).
  - ajout : première cellule libre (cc) ou cascade (fond), ids `<type>-<n>`
    monotones (compteur `seq`), `variant` recale la géométrie.

Concurrence : `apply()` prend un verrou exclusif (`.widgets.json.lock`) pour tout
le cycle lecture → modification → écriture : deux requêtes simultanées (threads
du serveur ou CLI de apply-wallpaper.sh) ne peuvent plus écrire la même révision.

API :
  get()               -> document complet ({"version","revision","instances"})
  get_reply()         -> {"ok": true, "revision": N, "data": document}
  apply(op)           -> {"ok": true, "revision": N, "instance": {...}}
                         lève OpError (ValueError) si l'opération est invalide.

Opérations : add | rm | move | resize | style | variant | option | reorder |
             autoplace | reapply | setplacement

`autoplace` ne calcule RIEN ici : cc/autoplace.py fournit les géométries, les
règles les valident, UNE seule révision est écrite. Tout ou rien : si un widget
n'a pas de place, `autoplace` répond {"ok": false, "unplaced": [...],
"reason": "..."} et le fichier n'est PAS touché.

CLI (pour les tests et Asuka) :
  widgets_json.py get
  widgets_json.py apply '{"op": "move", "id": "clock-bg", "geo": {"x": 1.4}}'
  widgets_json.py apply -           # lit l'opération JSON sur stdin
Sortie : une ligne JSON sur stdout, toujours. Code 0 = opération traitée,
2 = plantage inattendu (traceback sur stderr).
"""

import json
import os
import sys

import widgets_ops
import widgets_store
from widgets_rules import (CASCADE_STEP, FREE_MAX, FREE_MIN_H, FREE_MIN_W,  # noqa: F401
                           GEO_KEYS, GRID_COLUMNS, GRID_ROWS_MAX, HOSTS,
                           NOMINAL_SCREEN, SLOT_MAX, STYLE_KEYS, OpError)

HERE = os.path.dirname(os.path.abspath(__file__))

# Surcharges d'environnement : les tests tournent sur une copie, sans jamais
# toucher le widgets.json du service.
REGISTRY_FILE = os.environ.get("SASQUATCH_REGISTRY_JSON") or os.path.join(
    HERE, "widgets", "Sasquatch", "Widgets", "registry.json")
WIDGETS_FILE = os.environ.get("SASQUATCH_WIDGETS_JSON") or os.path.join(
    HERE, "widgets.json")


# ── Disque et environnement (chemins lus À CHAQUE appel) ───────────────────
def default_document():
    return widgets_store.default_document()


def load_registry():
    """{id: entrée} depuis le registre embarqué (seule source des chemins)."""
    return widgets_store.load_registry(REGISTRY_FILE)


def _read():
    return widgets_store.read_doc(WIDGETS_FILE)


def _write(doc):
    widgets_store.write_doc(WIDGETS_FILE, doc)


def _wallpaper_context():
    """(chemin, lumgrid) du fond courant — jamais bloquant : au pire (None, None).

    `wallpaper.lumgrid()` est déjà en cache par (chemin, mtime, taille) : la
    luminance n'est pas recalculée à chaque placement. Une machine sans PIL ou
    sans wallpaper retombe sur (None, None) et `autoplace` choisit son repli.
    """
    try:
        import wallpaper as wallpaper_mod
        grid = wallpaper_mod.lumgrid()
    except Exception:
        return None, None
    if not isinstance(grid, dict):
        return None, None
    path = grid.get("wallpaper") or None
    if not grid.get("values"):
        return path, None
    return path, grid


def _io():
    # Des lambdas : le nom est résolu au moment de l'appel, pas à l'import.
    return widgets_ops.IO(read=lambda: _read(),
                          write=lambda doc: _write(doc),
                          registry=lambda: load_registry(),
                          registry_file=lambda: REGISTRY_FILE,
                          wallpaper=lambda: _wallpaper_context())


# ── API ────────────────────────────────────────────────────────────────────
def get():
    """Document complet (l'appelant l'enveloppe : {"ok":true,"revision":N,"data":…})."""
    return _read()


def get_reply():
    """Enveloppe de lecture, commune à la route HTTP et à la CLI."""
    doc = get()
    return {"ok": True, "revision": doc.get("revision", 0), "data": doc}


def apply(op):
    """Applique UNE opération (verrouillée), écrit, relit, renvoie la révision."""
    with widgets_store.locked(WIDGETS_FILE):
        return widgets_ops.apply(op, _io())


# ── Anciens noms (tests existants) ─────────────────────────────────────────
# Les helpers ont déménagé ; ces alias gardent les imports des tests d'avant la
# refonte. À supprimer quand les tests importeront les nouveaux modules.
from widgets_rules import (clamp as _clamp,  # noqa: E402,F401
                           clean_geo as _geo, clean_options as _options,
                           clean_style as _style, entry_of as _entry,
                           host_of as _host, num as _num, px as _px,
                           screen_of as _screen, to_int as _int,
                           variant_of as _variant, variant_cell as _variant_cell)
from widgets_doc import (_bump_seq,  # noqa: E402,F401
                         background_rects as _background_rects,
                         cells_taken as _cells_taken, find as _find,
                         free_fraction as _free_fraction, free_grid as _free_grid,
                         grid_free_at as _grid_free_at, reslot_order as _reslot_order,
                         unique_id as _unique_id)


def _require_component(entry):
    from widgets_rules import require_component
    require_component(entry, REGISTRY_FILE)


# ── CLI ────────────────────────────────────────────────────────────────────
def _emit(obj):
    json.dump(obj, sys.stdout, ensure_ascii=False)
    sys.stdout.write("\n")
    sys.stdout.flush()


def main(argv):
    if len(argv) < 2:
        _emit({"ok": False, "error": "usage : widgets_json.py get|apply <json|->"})
        return 0
    action = argv[1]
    try:
        if action == "get":
            _emit(get_reply())
            return 0
        if action == "apply":
            if len(argv) < 3:
                _emit({"ok": False, "error": "opération JSON manquante"})
                return 0
            raw = sys.stdin.read() if argv[2] == "-" else argv[2]
            try:
                op = json.loads(raw)
            except json.JSONDecodeError as exc:
                _emit({"ok": False, "error": "JSON invalide : %s" % exc})
                return 0
            _emit(apply(op))
            return 0
        _emit({"ok": False, "error": "action inconnue : %r" % action})
        return 0
    except OpError as exc:
        _emit({"ok": False, "error": str(exc)})
        return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Exception as exc:            # plantage inattendu : visible, pas silencieux
        sys.stderr.write("widgets_json.py: %s\n" % exc)
        _emit({"ok": False, "error": "plantage inattendu : %s" % exc})
        sys.exit(2)
