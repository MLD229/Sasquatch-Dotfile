#!/usr/bin/env python3
"""widgets_routes.py — routes HTTP des widgets (collage mince pour server.py).

server.py ne connaît que ces deux fonctions : il lit (code, charge) et les
envoie. Toute la logique est dans widgets_json (et ses modules). Le contrat
vu par le QML ne change pas :
  GET  /api/widgets -> 200 {"ok": true, "revision": N, "data": {...}}
  POST /api/widgets -> 200 {"ok": true, "revision": N, ...}
                       200 {"ok": false, ...}        (autoplace sans place, reapply ignoré)
                       400 {"ok": false, "error": "…"} (opération refusée : ValueError)
Toute autre exception n'est PAS attrapée ici (comme avant : socketserver la
trace et coupe la connexion).
"""

import widgets_json

PATH = "/api/widgets"


def handle_get():
    """(code HTTP, charge JSON) pour GET /api/widgets."""
    return 200, widgets_json.get_reply()


def handle_post(body):
    """(code HTTP, charge JSON) pour POST /api/widgets ; `body` = JSON décodé."""
    try:
        return 200, widgets_json.apply(body)
    except ValueError as exc:
        return 400, {"ok": False, "error": str(exc)}
