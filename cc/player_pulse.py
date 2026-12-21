"""Source PipeWire/PulseAudio (filet de sécurité hors MPRIS) : streams
actifs vus par `pactl`, recherche du fichier local, primitives mpv.

Extrait de player.py (refonte 3). La logique de navigation next/prev
(`_pulse_jump`) reste dans player.py (elle compose ces primitives et doit
rester patchable depuis la façade). Les mpv lancés par `_pulse_play` sont
reaptés par un thread wait() ciblé (pas de SIGCHLD global).
"""

import os
import re
import shutil
import signal
import subprocess
import threading

_PULSE_SKIP_APPS = {"libcanberra", "speech-dispatcher", "xdg-desktop-portal",
                    "org.freedesktop.portal.Desktop", "pipewire", "pulseaudio",
                    "event sounds"}

def _pulse_streams():
    """Streams audio ACTIFS vus par pactl (sink-inputs Corked: no).

    Filet de sécurité : les apps sans MPRIS (mpv sans plugin, jeux, lecteurs
    exotiques…) sont invisibles pour playerctl. Leur audio, lui, transite par
    PipeWire → pactl les voit avec un nom. Corked: yes = stream en pause/idle
    (piste finie, lecteur qui traîne ouvert) → ignoré.
    """
    if shutil.which("pactl") is None:
        return []
    try:
        out = subprocess.run(["pactl", "list", "sink-inputs"], capture_output=True,
                             text=True, timeout=2).stdout or ""
    except Exception:
        return []
    streams = []
    for block in out.split("Sink Input #")[1:]:
        playing = None
        app = ""
        media = ""
        num = 0
        m = re.match(r"\s*(\d+)", block)
        if m:
            num = int(m.group(1))
        for line in block.splitlines():
            line = line.strip()
            if line.startswith("Corked:"):
                playing = line.split(":", 1)[1].strip().lower() == "no"
            elif line.startswith("application.name"):
                app = line.split("=", 1)[1].strip().strip('"')
            elif line.startswith("media.name"):
                media = line.split("=", 1)[1].strip().strip('"')
        if not playing:
            continue  # en pause / idle → pas d'audio audible
        if app.lower() in _PULSE_SKIP_APPS:
            continue
        # media.name finit souvent par « - mpv » / « - vlc » / « - firefox »
        title = media
        for suffix in (" - " + app, " - firefox", " - vlc", " - mpv"):
            if title.endswith(suffix):
                title = title[: -len(suffix)]
                break
        streams.append({"app": app or "audio", "title": title or media, "num": num})
    # Le numéro de sink-input est MONOTONIQUE (objet PipeWire) : le plus haut
    # = le stream créé le plus récemment → le lecteur « sélectionné » en dernier.
    streams.sort(key=lambda s: s["num"], reverse=True)
    return streams

# Recherche du fichier local (pactl ne donne que le nom) : TOUS les dossiers
# médias connus — la musique ET les vidéos (mp4/mkv…), adaptatif.
_PULSE_SEARCH_DIRS = (os.path.expanduser("~/songs"), os.path.expanduser("~/Music"),
                      os.path.expanduser("~/Téléchargements"),
                      os.path.expanduser("~/Vidéos"), os.path.expanduser("~/Videos"))
# Fallback playlist quand rien de local ne joue → la MUSIQUE seulement.
_PULSE_MUSIC_DIRS = (os.path.expanduser("~/songs"), os.path.expanduser("~/Music"))
_pulse_file_cache = {}


def _resolve_local_file(title):
    """Fichier local correspondant au titre d'un stream pulse (cache par titre).

    pactl ne donne que le NOM de fichier (media.name sans chemin) → on cherche
    dans les dossiers musique connus. Cache dict : la recherche scandir à
    chaque poll serait inutile.
    """
    if title in _pulse_file_cache:
        return _pulse_file_cache[title]
    found = None
    target = (title or "").lower()
    if target:
        for d in _PULSE_SEARCH_DIRS:
            if not os.path.isdir(d):
                continue
            try:
                with os.scandir(d) as it:
                    for e in it:
                        if e.is_file() and e.name.lower() == target:
                            found = e.path
                            break
            except OSError:
                continue
            if found:
                break
    _pulse_file_cache[title] = found
    return found


_PULSE_AUDIO_EXTS = (".mp3", ".flac", ".m4a", ".opus", ".ogg", ".wav", ".aac", ".wma")
_PULSE_VIDEO_EXTS = (".mp4", ".mkv", ".webm", ".avi", ".mov", ".m4v", ".wmv", ".ts", ".flv")
_PULSE_EXTS = _PULSE_AUDIO_EXTS + _PULSE_VIDEO_EXTS


def _pulse_folder_files(directory):
    """Fichiers jouables (audio ET vidéo) du dossier donné, triés par nom.
    → adaptatif : on continue dans le dossier du fichier courant, mp4 inclus."""
    files = []
    if not directory or not os.path.isdir(directory):
        return files
    try:
        with os.scandir(directory) as it:
            for e in it:
                if e.is_file() and e.name.lower().endswith(_PULSE_EXTS):
                    files.append(e.path)
    except OSError:
        return files
    return sorted(files, key=lambda p: os.path.basename(p).lower())


def _pulse_playlist_files():
    """Tous les fichiers audio des dossiers musique, triés (nom, insensible casse)."""
    files = []
    for d in _PULSE_MUSIC_DIRS:
        if not os.path.isdir(d):
            continue
        try:
            with os.scandir(d) as it:
                for e in it:
                    if e.is_file() and e.name.lower().endswith(_PULSE_EXTS):
                        files.append(e.path)
        except OSError:
            continue
    return sorted(files, key=lambda p: os.path.basename(p).lower())


def _pgrep_mpv():
    try:
        out = subprocess.run(["pgrep", "-x", "mpv"], capture_output=True,
                             text=True, timeout=2).stdout or ""
        return [int(x) for x in out.split() if x.strip().isdigit()]
    except Exception:
        return []


def _kill_local_mpv():
    """Tue les mpv dont la cmdline référence un de nos dossiers musique.
    (Précis : ne touche pas un mpv qui joue une vidéo ailleurs.)"""
    killed = 0
    for pid in _pgrep_mpv():
        try:
            with open("/proc/%d/cmdline" % pid, "rb") as f:
                cmd = f.read().replace(b"\0", b" ").decode("utf-8", "replace")
        except OSError:
            continue
        if any(d in cmd for d in _PULSE_SEARCH_DIRS):
            try:
                os.kill(pid, signal.SIGTERM)
                killed += 1
            except OSError:
                pass
    return killed


def _pulse_play(playlist):
    if not playlist:
        return False
    try:
        # start_new_session : le mpv survit au serveur (comme nohup/setsid).
        # Thread wait() ciblé : sans lui, zombie à chaque next/prev ; un
        # SIGCHLD=SIG_IGN global casserait les returncode de tout le serveur.
        proc = subprocess.Popen(["mpv"] + playlist, start_new_session=True,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        threading.Thread(target=proc.wait, daemon=True).start()
        return True
    except OSError:
        return False
