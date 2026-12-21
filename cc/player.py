"""Multi-source « now playing » : MPRIS (playerctl → Brave/Firefox/Spotify…)
+ MPD + web bridge + PipeWire. Le CC affiche le lecteur qui joue VRAIMENT
(YouTube dans le navigateur, musique locale MPD…), avec l'image/pochette, la
position synchronisée et des contrôles routés vers la bonne source.

Refonte 3 — player.py est la FAÇADE : API publique inchangée (now_playing,
toggle, next_track, prev_track, stop, seek, fetch_art, music_sources,
set_source) et orchestration (récence entre sources, épingle, commandes).
Le reste vit dans des modules dédiés :
  player_mpris.py  découverte MPRIS (playerctl) + récence par lecteur
  player_pulse.py  streams PipeWire/Pulse + primitives mpv
  player_art.py    fetch_art (protections SSRF, lecture locale bornée, cache)

Tous les noms (privés compris) restent accessibles via `player.<nom>` et une
affectation `player.<nom> = …` (tests : monkeypatch) est répercutée dans le
module qui définit ce nom — voir _Facade en bas de fichier.

Stdlib only.
"""

import json
import os
import sys
import time
import types
import urllib.parse

import player_art
import player_mpris
import player_pulse
from mpd import mpd_status, mpd_simple_command, mpd_toggle, mpd_available
from web_bridge import web_status, push_command as web_push_command
# Noms utilisés par l'orchestration ci-dessous (imports explicites : lisibles
# par les outils ; le reste des noms est repris par _reexport).
from player_mpris import (_mpris_players, _mpris_since, _mpris_to_status,
                          _run_playerctl)
from player_pulse import (_kill_local_mpv, _pulse_folder_files,
                          _pulse_play, _pulse_playlist_files,
                          _pulse_streams, _resolve_local_file)


def _reexport(module):
    """Reprend dans cette façade tous les noms (privés compris) d'un module."""
    for _n, _v in vars(module).items():
        if _n.startswith("__") or isinstance(_v, types.ModuleType):
            continue
        globals()[_n] = _v


for _m in (player_mpris, player_pulse, player_art):
    _reexport(_m)

# PAS de SIGCHLD=SIG_IGN global : il rendait returncode==0 pour TOUS les
# subprocess du serveur (playerctl, nvidia-smi, zenity en échec acceptés
# comme succès). Les mpv de _pulse_play sont reapés par un thread wait()
# ciblé (player_pulse._pulse_play).

# Récence de lecture : quand un lecteur (MPRIS ou MPD) est passé à « Playing ».
# Le CC affiche « le dernier en général » : si YouTube joue en fond et que
# l'utilisateur lance MPD après, MPD gagne (il a démarré plus récemment) —
# l'ancien code donnait priorité fixe à MPRIS Playing, donc le web gagnait
# toujours.
_playing_since = {"mpd": 0.0, "web": 0.0}
_prev_playing = {"mpd": False, "web": False}
_init_done = False


# ── Épinglage de source (brief widgets v1b) ─────────────────────────────────
# POST /api/music/source {"name": "mpris:brave"} écrit la source choisie dans
# ~/.config/cc/music.json ; active_source() la respecte tant qu'elle existe et
# retombe sur l'auto (la plus récente) dès qu'elle disparaît.
# Le fichier ne contient QUE ce choix : aucune donnée de lecture, aucun secret.
MUSIC_PIN_FILE = os.environ.get("SASQUATCH_MUSIC_JSON") or os.path.expanduser(
    "~/.config/cc/music.json")


def _read_pin():
    """Nom de la source épinglée, ou "" (fichier absent / illisible / invalide)."""
    try:
        with open(MUSIC_PIN_FILE, "r", encoding="utf-8") as f:
            doc = json.load(f)
    except Exception:
        return ""
    name = doc.get("source") if isinstance(doc, dict) else None
    return name if isinstance(name, str) else ""


def _write_pin(name):
    """Écriture atomique (tmp + os.replace), une seule clé, 4 espaces."""
    path = MUSIC_PIN_FILE
    directory = os.path.dirname(path)
    if directory:
        os.makedirs(directory, exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump({"source": name}, f, indent=4, sort_keys=True)
        f.write("\n")
    os.replace(tmp, path)


def _pin_target(mpris=None, st=None):
    """(source, player) épinglés, ou None : aucune épingle, ou la source
    épinglée a disparu → retour à l'auto (brief v1b)."""
    name = _read_pin()
    if not name:
        return None
    kind, _, rest = name.partition(":")
    if kind == "mpris":
        players = _mpris_players() if mpris is None else mpris
        for p in players:
            if p["name"] == rest:
                return ("mpris", p["name"])
        return None
    if kind == "mpd":
        return ("mpd", None) if mpd_available() else None
    if kind == "pulse":
        streams = _pulse_streams()
        return ("pulse", streams[0]["app"]) if streams else None
    return None


def _mpd_to_status(st):
    st = dict(st)
    st["source"] = "mpd"
    st["player"] = "MPD"
    st["art"] = ("/albumart?t=" + urllib.parse.quote(st["file"])) if st.get("file") else None
    return st


def _pulse_status(p):
    """Statut d'un stream PipeWire/PulseAudio (mpv, jeu, lecteur sans MPRIS)."""
    local = _resolve_local_file(p["title"])
    art = ("/albumart?local=" + urllib.parse.quote(local)) if local else None
    return {"source": "pulse", "player": p["app"], "playing": True,
            "paused": False, "title": p["title"], "artist": None,
            "album": None, "file": local, "volume": 0, "elapsed": 0,
            "duration": 0, "art": art}



def _pulse_jump(direction):
    """next/prev pour l'audio local (pulse) : playlist mpv depuis la piste
    suivante/précédente. Le wrap est circulaire → à la fin d'une piste, mpv
    enchaîne automatiquement (auto-advance). Ne vole PAS le contrôle d'une
    autre app (vlc, jeu…) : seuls les mpv qui jouent depuis nos dossiers
    musique sont tués."""
    pulse = _pulse_streams()
    app = pulse[0]["app"] if pulse else None
    if app and app.lower() != "mpv":
        return False  # pas notre affaire (vlc, jeu, navigateur sans MPRIS…)
    cur = None
    if pulse:
        cur = _resolve_local_file(pulse[0]["title"])
    if cur:
        # ADAPTATIF : on continue dans le dossier du fichier courant
        # (audio OU vidéo). Si le dossier n'a qu'un fichier → musique.
        files = _pulse_folder_files(os.path.dirname(cur))
        if len(files) < 2:
            files = _pulse_playlist_files()
    else:
        files = _pulse_playlist_files()
    if not files:
        return False
    if cur in files:
        idx = files.index(cur)
    else:
        idx = -1 if direction > 0 else 0  # rien de local → début (next) / fin (prev)
    n = len(files)
    start = (idx + direction) % n
    playlist = files[start:] + files[:start]
    _kill_local_mpv()
    return _pulse_play(playlist)


def music_sources():
    """GET /api/music/sources : sources détectées + épingle courante."""
    pinned = _read_pin()
    # Une seule passe de découverte (1 playerctl au lieu de 2 par appel) :
    # les données sont partagées avec _pin_target() et active_source().
    mpris = _mpris_players()
    st = mpd_status()
    wst = web_status()
    sources = []
    for p in mpris:
        sources.append({"name": "mpris:" + p["name"], "kind": "mpris",
                        "label": "MPRIS", "detail": p["name"],
                        "state": "playing" if p["status"] == "Playing" else "paused"})
    if mpd_available():
        state = "playing" if st.get("playing") else ("paused" if st.get("paused") else "idle")
        sources.append({"name": "mpd", "kind": "mpd", "label": "MPD",
                        "detail": st.get("title") or "socket OK", "state": state})
    for s in _pulse_streams():
        sources.append({"name": "pulse", "kind": "pulse", "label": "Pulse",
                        "detail": s["app"], "state": "playing"})
    target = _pin_target(mpris, st)
    src, name = active_source(mpris, st, wst)
    return {"ok": True, "pinned": pinned, "pinnedActive": target is not None,
            "sources": sources,
            "active": {"source": src, "player": name}}


def set_source(name):
    """POST /api/music/source : épingle une source détectée, ou remet en auto
    ("" / "auto"). Refus explicite si la source n'est pas détectée."""
    name = (name or "").strip()
    if not name or name == "auto":
        _write_pin("")
        return music_sources()
    doc = music_sources()
    known = [s["name"] for s in doc["sources"]]
    if name not in known:
        return {"ok": False,
                "error": "source inconnue : %s (détectées : %s)"
                         % (name, ", ".join(known) if known else "aucune")}
    _write_pin(name)
    return music_sources()


def now_playing():
    """Statut unifié : le lecteur qui joue et a démarré le plus récemment.

    Ordre : (1) parmi les lecteurs qui jouent (MPRIS ou MPD), le plus récent
    (2) sinon le lecteur en pause le plus récent (3) sinon rien. Ne renvoie
    JAMAIS une piste « chargée » comme si elle jouait.
    """
    mpris = _mpris_players()
    mpris_active = mpris[0] if mpris else None
    st = mpd_status()
    wst = web_status()
    _track_playing_since(mpris, st, wst)

    mpris_playing = bool(mpris_active and mpris_active["status"] == "Playing")
    mpris_paused = bool(mpris_active and mpris_active["status"] == "Paused")
    mpd_playing = bool(st.get("playing"))
    mpd_paused = bool(st.get("paused") and st.get("title"))
    # Le web_bridge (extension Chromium maison) n'est utile que quand le
    # navigateur n'expose PAS MPRIS (sites sans MediaSession API). Brave
    # moderne expose un MPRIS natif complet → si un lecteur MPRIS est actif,
    # on IGNORE la source web pour éviter le doublon (même lecture affichée
    # 2×, « via Brave » qui oscille avec « via YouTube »).
    web_playing = bool(wst and not mpris_active and wst["playing"])
    web_paused = bool(wst and not mpris_active and wst["paused"])

    # Épingle de source (brief v1b) : elle prime sur la récence tant que la
    # source épinglée existe encore (sinon _pin_target → None = auto).
    pinned = _pin_target(mpris, st)
    if pinned is not None:
        if pinned[0] == "mpris":
            for p in mpris:
                if p["name"] == pinned[1]:
                    return _mpris_to_status(p)
        elif pinned[0] == "mpd":
            if st.get("file") or st.get("title"):
                return _mpd_to_status(st)
            return {"source": "mpd", "player": "MPD", "playing": False, "paused": False,
                    "title": None, "artist": None, "album": None, "file": None,
                    "volume": st.get("volume", 0), "elapsed": 0, "duration": 0, "art": None}
        elif pinned[0] == "pulse":
            streams = _pulse_streams()
            if streams:
                return _pulse_status(streams[0])

    # Le plus récemment activé parmi les lecteurs qui jouent VRAIMENT.
    cands = []
    if mpris_playing:
        mpris_when = _mpris_since.get(mpris_active["name"], 0.0)
        cands.append(("mpris", mpris_when, _mpris_to_status(mpris_active)))
    if mpd_playing:
        cands.append(("mpd", _playing_since["mpd"], _mpd_to_status(st)))
    if web_playing and wst:
        # La récence du web vient du POST (transition False→True dans le
        # navigateur), pas du poll serveur — sinon au démarrage le web et
        # MPRIS auraient tous les deux 0.0 et le tri stable donnerait mpris.
        wsince = wst.get("playing_since") or 0.0
        cands.append(("web", wsince, wst))
    if cands:
        cands.sort(key=lambda c: c[1], reverse=True)
        return cands[0][2]

    # Filet de sécurité PipeWire : rien en MPRIS/MPD/web, mais un stream est
    # AUDIBLE (mpv sans plugin, jeu, lecteur exotique…) → on l'affiche.
    pulse = _pulse_streams()
    if pulse:
        return _pulse_status(pulse[0])

    # Rien ne joue : le lecteur en pause le plus récent.
    paused = []
    if mpris_paused:
        mpris_when = _mpris_since.get(mpris_active["name"], 0.0)
        paused.append(("mpris", mpris_when, _mpris_to_status(mpris_active)))
    if mpd_paused:
        paused.append(("mpd", _playing_since["mpd"], _mpd_to_status(st)))
    if web_paused and wst:
        paused.append(("web", wst.get("playing_since") or 0.0, wst))
    if paused:
        paused.sort(key=lambda c: c[1], reverse=True)
        return paused[0][2]

    return {"source": "none", "player": None, "playing": False, "paused": False,
            "title": None, "artist": None, "album": None, "file": None,
            "volume": 0, "elapsed": 0, "duration": 0, "art": None}


def _track_playing_since(mpris, st, wst=None):
    """Met à jour _playing_since quand un lecteur passe à Playing
    (transition, pas à chaque poll — sinon la récence serait « toujours
    maintenant » pour le lecteur qui joue en continu).

    Au PREMIER appel (serveur qui démarre alors que des sources jouent
    déjà), on initialise _prev_playing SANS marquer de transition :
    sinon toutes les sources actives auraient le même timestamp « now »
    et la première de la liste (mpris) gagnerait toujours, même si c'est
    le web/MPD qui a démarré en dernier.
    """
    global _playing_since, _prev_playing, _init_done
    now = time.time()
    mpd_playing = bool(st.get("playing"))
    web_playing = bool(wst and wst["playing"])

    if not _init_done:
        _prev_playing = {"mpd": mpd_playing, "web": web_playing}
        _init_done = True
        return

    if mpd_playing and not _prev_playing["mpd"]:
        _playing_since["mpd"] = now
    if web_playing and not _prev_playing["web"]:
        _playing_since["web"] = now
    _prev_playing = {"mpd": mpd_playing, "web": web_playing}


def active_source(mpris=None, st=None, wst=None):
    """(source, player_name) — même logique de récence que now_playing().

    Les trois paramètres sont optionnels (données déjà collectées par
    l'appelant, pour éviter un second playerctl/MPD) ; sans eux le
    comportement est identique à l'ancien."""
    if mpris is None:
        mpris = _mpris_players()
    if st is None:
        st = mpd_status()
    if wst is None:
        wst = web_status()
    _track_playing_since(mpris, st, wst)
    mpris_playing = [p for p in mpris if p["status"] == "Playing"]
    mpd_playing = bool(st.get("playing"))
    # Idem now_playing() : la source web est ignorée quand un MPRIS est actif
    # (navigateur moderne = MPRIS natif → le web_bridge serait un doublon).
    web_playing = bool(wst and not mpris and wst["playing"])
    web_paused = bool(wst and not mpris and wst["paused"])

    # Épingle de source (brief v1b) : les contrôles vont à la source choisie
    # tant qu'elle existe ; source disparue → auto (récence).
    pinned = _pin_target(mpris, st)
    if pinned is not None:
        return pinned

    # Tous les lecteurs qui jouent, triés par récence.
    playing = []
    if mpris_playing:
        # mpris_playing[0] est déjà le plus récent (mpris trié par
        # _mpris_players()) — on récupère SON timestamp individuel.
        top = mpris_playing[0]
        playing.append(("mpris", _mpris_since.get(top["name"], 0.0), top["name"]))
    if mpd_playing:
        playing.append(("mpd", _playing_since["mpd"], None))
    if web_playing and wst:
        playing.append(("web", wst.get("playing_since") or 0.0,
                        wst["player"] if wst else None))
    if playing:
        playing.sort(key=lambda c: c[1], reverse=True)
        return playing[0][0], playing[0][2]

    pulse = _pulse_streams()
    if pulse:
        return "pulse", pulse[0]["app"]

    # Rien ne joue : lecteur en pause le plus récent.
    paused = []
    if mpris:
        top = mpris[0]
        paused.append(("mpris", _mpris_since.get(top["name"], 0.0), top["name"]))
    if mpd_playing or (st.get("paused") and st.get("title")):
        paused.append(("mpd", _playing_since["mpd"], None))
    if web_paused and wst:
        paused.append(("web", wst.get("playing_since") or 0.0, wst["player"]))
    if paused:
        paused.sort(key=lambda c: c[1], reverse=True)
        return paused[0][0], paused[0][2]
    return "mpd", None


def _mpris_cmd(name, *args):
    return _run_playerctl(["--player", name] + list(args)) is not None


def toggle():
    src, name = active_source()
    if src == "web":
        web_push_command({"type": "toggle"})
        return True
    if src == "mpris":
        return _mpris_cmd(name, "play-pause")
    if src == "pulse":
        return False  # pas de contrôle sans MPRIS
    return mpd_toggle()


def next_track():
    src, name = active_source()
    if src == "web":
        web_push_command({"type": "next"})
        return True
    if src == "mpris":
        return _mpris_cmd(name, "next")
    if src == "pulse":
        return _pulse_jump(+1)
    return mpd_simple_command("next")


def prev_track():
    src, name = active_source()
    if src == "web":
        web_push_command({"type": "prev"})
        return True
    if src == "mpris":
        return _mpris_cmd(name, "previous")
    if src == "pulse":
        return _pulse_jump(-1)
    return mpd_simple_command("previous")


def stop():
    src, name = active_source()
    if src == "web":
        web_push_command({"type": "stop"})
        return True
    if src == "mpris":
        return _mpris_cmd(name, "stop")
    if src == "pulse":
        return False
    return mpd_simple_command("stop")


def seek(pos):
    try:
        pos = max(0, int(pos))
    except (TypeError, ValueError, OverflowError):
        return False
    src, name = active_source()
    if src == "web":
        web_push_command({"type": "seek", "pos": pos})
        return True
    if src == "mpris":
        return _mpris_cmd(name, "position", str(pos))
    if src == "pulse":
        return False  # pas de seek sans MPRIS (ne pas chercher MPD par erreur)
    return mpd_simple_command("seekcur %d" % pos)


class _Facade(types.ModuleType):
    """Répercute `player.<nom> = valeur` vers le module qui DÉFINIT ce nom.

    Sans cela, découper player.py casserait tout monkeypatch existant
    (`mock.patch.object(player, "_run_playerctl", …)`) : la fonction patchée
    vivrait désormais dans player_mpris et ne verrait pas le patch.
    """

    def __setattr__(self, name, value):
        types.ModuleType.__setattr__(self, name, value)
        if name.startswith("__"):
            return
        for sub in (player_mpris, player_pulse, player_art):
            if name in vars(sub) and not isinstance(vars(sub)[name], types.ModuleType):
                setattr(sub, name, value)


sys.modules[__name__].__class__ = _Facade
