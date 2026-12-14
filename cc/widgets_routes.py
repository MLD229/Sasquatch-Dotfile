#!/usr/bin/env python3
"""widgets_routes.py — routes HTTP des widgets (collage mince pour server.py).

server.py ne connaît que ces deux fonctions : il lit (code, charge) et les
envoie. Toute la logique est dans widgets_json (et ses modules). Le contrat
vu par le QML ne change pas :
  GET  /api/widgets -> 200 {"ok": true, "revision": N, "data": {...}}
                       400 {"ok": false, "error": "…"} (widgets.json corrompu)
  POST /api/widgets -> 200 {"ok": true, "revision": N, ...}
                       200 {"ok": false, ...}        (autoplace sans place, reapply ignoré)
                       400 {"ok": false, "error": "…"} (opération refusée : ValueError,
                                                         widgets.json corrompu, type inattendu)
Toute autre exception n'est PAS attrapée ici (comme avant : socketserver la
trace et coupe la connexion).
"""

import sys
import traceback

import widgets_json

PATH = "/api/widgets"

# Filet de sécurité : un type inattendu, dans l'opération ou dans un
# widgets.json abîmé, doit donner un 400 lisible, jamais une connexion coupée.
# La trace reste sur stderr : un vrai bug ne se cache pas derrière le 400.
_TYPE_ERRORS = (TypeError, AttributeError, KeyError, IndexError, OverflowError)


def _bad_type(exc):
    traceback.print_exc(file=sys.stderr)
    return 400, {"ok": False,
                 "error": "valeur de type inattendu dans l'opération ou dans "
                          "widgets.json (%s : %s)" % (type(exc).__name__, exc)}


def handle_get():
    """(code HTTP, charge JSON) pour GET /api/widgets (400 si widgets.json est corrompu)."""
    try:
        return 200, widgets_json.get_reply()
    except ValueError as exc:
        return 400, {"ok": False, "error": str(exc)}
    except _TYPE_ERRORS as exc:
        return _bad_type(exc)


def handle_post(body):
    """(code HTTP, charge JSON) pour POST /api/widgets ; `body` = JSON décodé."""
    try:
        return 200, widgets_json.apply(body)
    except ValueError as exc:
        return 400, {"ok": False, "error": str(exc)}
    except _TYPE_ERRORS as exc:
        return _bad_type(exc)
