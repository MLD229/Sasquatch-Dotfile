"""Source MPRIS (via `playerctl`) : découverte des lecteurs, récence de
lecture PAR LECTEUR, conversion en statut « now playing ».

Extrait de player.py (refonte 3) sans changement de comportement. Stdlib
only ; si `playerctl` est absent, aucune liste n'est produite (jamais d'exception).
"""

import math
import os
import shutil
import subprocess
import time
import urllib.parse

_SEP = "\x1f"

# Récence MPRIS PAR LECTEUR (nom playerctl) — pas un seul bucket "mpris"
# global. Avec un bucket unique, si un lecteur joue déjà et qu'un DEUXIÈME
# lecteur MPRIS démarre (ex. nouvel onglet YouTube pendant qu'un autre
# tourne/est en pause), "mpris" était déjà True → aucune transition détectée
# → le timestamp ne bougeait pas → le CC restait bloqué sur l'ancien lecteur
# au lieu du dernier vraiment lancé. Ici chaque instance MPRIS (souvent
# "chromium.instanceXXXX" par onglet) a son propre timestamp.
_mpris_since = {}
_mpris_prev_playing = {}
_mpris_init_done = False

# playerctl -a metadata --format : une ligne par lecteur, champs séparés par \x1f.
_FIELDS = ("playerName", "status", "title", "artist", "album",
           "mpris:artUrl", "mpris:length", "position", "xesam:url")
_FORMAT = _SEP.join("{{%s}}" % f for f in _FIELDS)


def _run_playerctl(args, timeout=2):
    """Exécute playerctl, retourne stdout (str) ou None (absent/échec)."""
    if shutil.which("playerctl") is None:
        return None
    try:
        out = subprocess.run(["playerctl"] + args, capture_output=True,
                             text=True, timeout=timeout)
    except Exception:
        return None
    return out.stdout if out.returncode == 0 else None


def _us_to_sec(v):
    try:
        out = round(float(v) / 1e6, 1)
    except (TypeError, ValueError, OverflowError):
        return 0
    return out if math.isfinite(out) and out > 0 else 0


def _mpris_players():
    """Lecteurs MPRIS actifs (piste non vide), triés Playing > Paused.

    NE PAS filtrer sur le titre : les fichiers locaux sans tags ID3 (ex.
    mp3 yt-dlp « Titre [id].mp3 ») exposent un titre VIDE mais jouent —
    les filtrer rend le lecteur invisible et le CC reste bloqué sur MPD.
    Le fallback titre vient du nom de fichier dans _mpris_to_status().
    """
    out = _run_playerctl(["--no-messages", "--all-players", "metadata",
                          "--format", _FORMAT])
    if out is None:
        # playerctl en échec ≠ aucun lecteur : ne pas purger la récence
        # (au retour, le lecteur Playing serait re-stampé « maintenant »
        # et volerait la priorité), ne pas consommer l'init à vide.
        return []
    players = []
    if out:
        for line in out.splitlines():
            parts = line.split(_SEP)
            # != 9 : un \x1f dans un titre décale tous les champs —
            # ligne rejetée plutôt qu'un statut silencieusement faux.
            if len(parts) != 9:
                continue
            name, status, title, artist, album, art, length, position, url = parts[:9]
            if status == "Stopped":
                continue
            players.append({
                "name": name,
                "status": status,
                "title": title or None,
                "artist": artist or None,
                "album": album or None,
                "art": art or None,
                "url": url or None,
                "duration": _us_to_sec(length),
                "elapsed": _us_to_sec(position),
            })
    _update_mpris_recency(players)
    # Tri : Playing avant Paused, puis (parmi les Playing) le lecteur le plus
    # RÉCEMMENT passé à Playing en premier. Sans le 2e critère, plusieurs
    # lecteurs Playing simultanés restaient dans l'ordre renvoyé par
    # playerctl (pas forcément le plus récent) → le CC affichait le mauvais.
    players.sort(key=lambda p: (0 if p["status"] == "Playing" else 1,
                                -_mpris_since.get(p["name"], 0.0)))
    return players


def _update_mpris_recency(players):
    """Met à jour _mpris_since par lecteur individuel (transition → Playing).

    Comme _track_playing_since, on ignore les transitions du tout premier
    appel (serveur qui démarre avec des lecteurs déjà actifs) pour ne pas
    donner artificiellement le même timestamp "now" à tout le monde.
    """
    global _mpris_init_done
    now = time.time()
    seen = set()
    for p in players:
        name = p["name"]
        seen.add(name)
        playing = p["status"] == "Playing"
        was = _mpris_prev_playing.get(name, False)
        if _mpris_init_done and playing and not was:
            _mpris_since[name] = now
        _mpris_prev_playing[name] = playing
    if not _mpris_init_done:
        _mpris_init_done = True
    # Nettoyage : lecteur fermé (onglet/appli quittée) → oublier son état,
    # sinon la mémoire grossit indéfiniment sur une session longue.
    for name in list(_mpris_prev_playing.keys()):
        if name not in seen:
            _mpris_prev_playing.pop(name, None)
            _mpris_since.pop(name, None)


def _mpris_to_status(p):
    # Fallback titre : fichier local sans tags ID3 → nom de fichier (sans
    # extension). Sans ça, l'UI affiche « Aucune musique en cours » alors
    # que VLC/mpv joue un fichier (mp3 yt-dlp, flac, etc.). La source du
    # nom = xesam:url (l'URL du fichier en lecture) — PAS mpris:artUrl,
    # qui pointe vers le cache d'art du lecteur (ex. ~/.cache/vlc/art/…).
    title = p["title"]
    if not title:
        url = p.get("url")
        if url and url.startswith("file://"):
            try:
                path = urllib.parse.urlparse(url).path
                # xesam:url est URL-encodé (espaces → %20, crochets → %5B…)
                path = urllib.parse.unquote(path)
                title = os.path.splitext(os.path.basename(path))[0]
            except Exception:
                pass
    return {
        "source": "mpris",
        "player": p["name"],
        "playing": p["status"] == "Playing",
        "paused": p["status"] == "Paused",
        "title": title,
        "artist": p["artist"],
        "album": p["album"],
        "file": None,
        "volume": 0,
        "elapsed": p["elapsed"],
        "duration": p["duration"],
        "art": ("/albumart?url=" + urllib.parse.quote(p["art"])) if p["art"] else None,
    }
