"""Pont navigateur → CC (source « web » pour le now-playing).

Chromium/Brave n'expose PAS MPRIS nativement → YouTube dans le navigateur
est invisible pour playerctl/MPD. Ce module reçoit le now-playing poussé
par l'extension Chromium maison (cc/browser-bridge/) via POST /api/music/web,
et lui fait passer les commandes (toggle/seek/next…) dans la réponse.

Protocole (POST /api/music/web) :
  body : {token, title, artist, album, art, duration, position, playing,
          paused, url}
  → réponse : {command: null|{type: "toggle"|"play"|"pause"|"stop"|"next"|
              "prev"|"seek", pos: <secondes>}}

Sécurité : token PAR INSTALLATION (~/.local/state/sasquatch/token, 0600,
jamais dans le dépôt — voir sasquatch_guard.py) exigé, dans le corps
({"token": …}, comme l'extension l'envoie déjà) ou l'en-tête X-Sasquatch-Token.
Le serveur (GuardMixin) vérifie déjà Host/Origin/token ; handle_web_post
re-vérifie (défense en profondeur). Token indisponible → pont désactivé.
Les URL image/page poussées doivent être http(s) : « art » est ensuite
téléchargé par /albumart, un file:// ou un chemin local n'a rien à y faire.
"""

import math
import threading
import time
import urllib.parse

import sasquatch_guard as guard

# ── État partagé ────────────────────────────────────────────────────────
_lock = threading.Lock()
_state = {
    "token_ok": False,
    "playing": False,
    "paused": False,
    "title": None,
    "artist": None,
    "album": None,
    "art": None,        # URL d'image (https://…)
    "duration": 0.0,
    "position": 0.0,
    "url": None,
    "last_seen": 0.0,   # time.time() du dernier POST — pour la fraîcheur
    "playing_since": 0.0,  # transition False→True (récence de lecture)
    "player": None,     # nom du player (ex. "youtube", "netflix"…)
}
_command = None        # commande en attente pour l'extension
_command_at = 0.0      # timestamp de la commande (timeout si l'extension ne POST pas)
_STALE_AFTER = 5.0     # au-delà : la source web est considérée morte
_CMD_TIMEOUT = 3.0     # au-delà : la commande en attente est périmée


def _f(v):
    """Nombre fini ≥ 0 : "nan"/"inf"/négatif de l'extension ne doivent pas
    émettre du JSON invalide (NaN) vers le QML."""
    try:
        out = float(v or 0)
    except (TypeError, ValueError, OverflowError):
        return 0.0
    return out if math.isfinite(out) and out > 0 else 0.0


def _s(v, max_len=512):
    return v[:max_len] if isinstance(v, str) and v else None


def _u(v):
    """URL http(s) bornée, sinon None (pas de file://, data:, chemin local…)."""
    if not isinstance(v, str) or not v or len(v) > 2048:
        return None
    return v if v.lower().startswith(("http://", "https://")) else None


def _fresh():
    return time.time() - _state["last_seen"] <= _STALE_AFTER


def handle_web_post(body, header_token=None):
    """Traite un POST /api/music/web. Retourne la réponse JSON (dict)."""
    global _command, _command_at
    if guard.current_token() is None:
        return {"error": "web bridge désactivé (token indisponible)"}
    if not (guard.token_ok(header_token) or guard.token_ok(body.get("token"))):
        return {"error": "bad token"}
    with _lock:
        # Source morte puis revenue : l'ancien playing=True périmé masquait
        # la transition False→True, playing_since restait celui d'il y a
        # une heure et faussait l'arbitrage de récence entre sources.
        if not _fresh():
            _state["playing"] = False
            _state["playing_since"] = 0.0
        playing = bool(body.get("playing"))
        # Transition False→True = la lecture a démarré dans le navigateur.
        # C'est LA récence qui départage les sources (le « dernier lancé »).
        if playing and not _state["playing"]:
            _state["playing_since"] = time.time()
        _state.update({
            "token_ok": True,
            "playing": playing,
            "paused": bool(body.get("paused")),
            "title": _s(body.get("title")),
            "artist": _s(body.get("artist")),
            "album": _s(body.get("album")),
            "art": _u(body.get("art")),
            "duration": _f(body.get("duration")),
            "position": _f(body.get("position")),
            "url": _u(body.get("url")),
            "player": _s(body.get("player"), 64),
            "last_seen": time.time(),
        })
        cmd = _command
        cmd_at = _command_at
        _command = None
        _command_at = 0.0
    # Commande périmée (l'extension n'a pas POSTé à temps) → ne pas envoyer.
    if cmd is not None and time.time() - cmd_at > _CMD_TIMEOUT:
        cmd = None
    return {"command": cmd}


def push_command(cmd):
    """Met une commande en attente pour l'extension (appelé par player.py
    quand la source active est « web »)."""
    global _command, _command_at
    with _lock:
        _command = cmd
        _command_at = time.time()


def web_status():
    """Statut de la source web (dict style player.py), ou None si morte."""
    with _lock:
        if not _state["token_ok"] or not _fresh():
            return None
        return {
            "source": "web",
            "player": _state["player"] or "navigateur",
            "playing": _state["playing"],
            "paused": _state["paused"],
            "title": _state["title"],
            "artist": _state["artist"],
            "album": _state["album"],
            "file": _state["url"],
            "volume": 0,
            "elapsed": _state["position"],
            "duration": _state["duration"],
            "playing_since": _state["playing_since"],
            "art": ("/albumart?url=" + urllib.parse.quote(_state["art"]))
                   if _state["art"] else None,
        }
