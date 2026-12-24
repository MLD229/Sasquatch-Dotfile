"""Gestionnaire de playlist MPD — panneau « Sasquatch Playlist » (Super+P).

Le panneau (pl/main.qml, lancé par pl/pl.sh) pilote le MPD via le serveur
CC (127.0.0.1:8765). Routes exposées (cc/server.py) :
  GET  /api/playlist/status  → random/repeat/single/consume + état
  GET  /api/playlist/list    → pistes de la playlist courante
  GET  /api/playlist/library → bibliothèque du dossier courant (scan + filtre)
  POST /api/playlist/toggle  {mode}   → random|repeat|single|consume
  POST /api/playlist/play    {pos}    → sauter à la piste
  POST /api/playlist/remove  {pos}    → retirer une piste
  POST /api/playlist/clear / shuffle
  POST /api/playlist/add     {file, play} → ajouter (et jouer) un morceau
  POST /api/playlist/load    {folder, random} → clear + add dossier + play
  POST /api/playlist/folder  {folder} → mémorise le dossier de bibliothèque
  POST /api/playlist/pick             → zenity dossier
  POST /api/playlist/open             → toggle le panneau (bouton du CC)

Contrainte : MPD ne lit QUE music_directory (~/songs). Le « choix du
dossier » permet donc de naviguer dans un dossier SOUS la racine MPD
(albums, playlists…) ; un dossier hors racine renvoie une erreur claire.
"""

import math
import os
import tempfile
import subprocess
import threading

from mpd import _mpd_quote, _mpd_readline, _mpd_send, _mpd_socket

# ── Constantes ─────────────────────────────────────────────────────
# music_directory du mpd.conf (repo) — la racine que MPD sait lire.
MUSIC_DIR = os.path.expanduser("~/songs")
AUDIO_EXTS = (".mp3", ".flac", ".ogg", ".opus", ".m4a", ".aac", ".wav", ".wma")
# Souvenir du dossier de bibliothèque choisi dans le panneau (texte brut,
# fichier séparé de settings.json pour ne pas entrer en course avec le
# panneau Settings qui réécrit settings.json).
FOLDER_STATE = os.path.expanduser("~/.config/settings/playlist_folder")
PLAYLIST_SH = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "pl", "pl.sh")
MAX_LIBRARY_FILES = 5000


# ── Primitives MPD ─────────────────────────────────────────────────
# Bascule random/repeat/… et play/pause sont des read-modify-write :
# deux clics rapides liraient le même état et poseraient la même valeur.
_TOGGLE_LOCK = threading.Lock()
# Un seul sélecteur zenity à la fois (chaque POST bloquait un thread
# serveur jusqu'à 180 s et empilait les dialogues).
_PICK_LOCK = threading.Lock()


def _read_response(f):
    """Lit une réponse MPD → (True, dict) si terminée par OK, sinon
    (False, {}). Un EOF avant OK (MPD qui meurt en pleine réponse) est
    un échec, pas un succès partiel."""
    out = {}
    while True:
        line = _mpd_readline(f)
        if line == "OK":
            return True, out
        if line == "" or line.startswith("ACK"):
            return False, {}
        if ": " in line:
            k, v = line.split(": ", 1)
            out[k] = v


def _mpd_cmd(cmd):
    """Envoie une commande MPD simple, retourne le dict clé/valeur."""
    try:
        s, f = _mpd_socket()
        try:
            _mpd_send(f, cmd)
            ok, out = _read_response(f)
            return out if ok else {}
        finally:
            s.close()
    except Exception:
        return {}


def _mpd_ok(cmd):
    """Envoie une commande MPD, retourne True si OK (pas d'ACK ni d'EOF)."""
    try:
        s, f = _mpd_socket()
        try:
            _mpd_send(f, cmd)
            ok, _out = _read_response(f)
            return ok
        finally:
            s.close()
    except Exception:
        return False


def _mpd_batch(cmds):
    """Envoie N commandes sur UNE connexion (pipeline par paquets de 100),
    retourne la liste des succès. Avant : une connexion par `add`, soit
    jusqu'à MAX_LIBRARY_FILES connexions pour charger la racine.
    Un échec individuel (fichier pas encore indexé…) n'arrête pas les
    suivants, comme avant."""
    results = []
    if not cmds:
        return results
    try:
        s, f = _mpd_socket()
        try:
            for i in range(0, len(cmds), 100):
                chunk = cmds[i:i + 100]
                for cmd in chunk:
                    _mpd_send(f, cmd)
                for _cmd in chunk:
                    ok, _out = _read_response(f)
                    results.append(ok)
        finally:
            s.close()
    except Exception:
        results.extend([False] * (len(cmds) - len(results)))
    return results


def _int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def _mpd_playlistinfo():
    """playlistinfo → liste de dicts {pos, file, title, artist, album, duration}."""
    try:
        s, f = _mpd_socket()
        try:
            _mpd_send(f, "playlistinfo")
            tracks, cur = [], None
            while True:
                line = _mpd_readline(f)
                if line == "OK":
                    break
                if line == "" or line.startswith("ACK"):
                    # EOF/ACK en pleine réponse : liste tronquée ≠ file
                    # vide (même règle que _read_response).
                    return None
                if line.startswith("file: "):
                    if cur is not None:
                        tracks.append(cur)
                    cur = {"file": line.split(": ", 1)[1], "title": None,
                           "artist": None, "album": None, "duration": 0}
                elif cur is not None and ": " in line:
                    k, v = line.split(": ", 1)
                    if k == "Pos":
                        cur["pos"] = _int(v, -1)
                    elif k == "Title":
                        cur["title"] = v
                    elif k == "Artist":
                        cur["artist"] = v
                    elif k == "Album":
                        cur["album"] = v
                    elif k == "Time":
                        try:
                            cur["duration"] = int(v)
                        except ValueError:
                            cur["duration"] = 0
            if cur is not None:
                tracks.append(cur)
            return tracks
        finally:
            s.close()
    except Exception:
        return None


def _title_of(track):
    """Titre affichable : tag sinon basename (fichiers yt-dlp sans tags)."""
    t = track.get("title")
    if t:
        return t
    f = track.get("file") or ""
    return os.path.splitext(os.path.basename(f))[0] if f else "Piste inconnue"


# ── API ────────────────────────────────────────────────────────────
def playlist_status():
    st = _mpd_cmd("status")
    if not st:
        return {"ok": False, "error": "MPD injoignable"}
    # time = "elapsed:total" (ou vide en stop) ; elapsed peut être float.
    elapsed, total = 0, 0
    t = st.get("time", "")
    if ":" in t:
        try:
            elapsed = int(t.split(":")[0])
            total = int(t.split(":")[1])
        except ValueError:
            pass
    try:
        elapsed = float(st.get("elapsed", elapsed))
    except (TypeError, ValueError):
        pass
    try:
        total = float(st.get("duration", total))
    except (TypeError, ValueError):
        pass
    return {
        "ok": True,
        "state": st.get("state", "stop"),
        "random": st.get("random", "0") == "1",
        "repeat": st.get("repeat", "0") == "1",
        "single": st.get("single", "0") == "1",
        "consume": st.get("consume", "0") == "1",
        "volume": _int(st.get("volume"), 0),
        "song": _int(st.get("song"), -1),
        "playlistlength": _int(st.get("playlistlength"), 0),
        "elapsed": elapsed,
        "duration": total,
    }


def playlist_list():
    st = _mpd_cmd("status")
    if not st:
        # MPD injoignable ≠ file vide : l'UI doit pouvoir le dire.
        return {"ok": False, "error": "MPD injoignable", "tracks": []}
    cur = _int(st.get("song"), -1)
    tracks = _mpd_playlistinfo()
    if tracks is None:
        return {"ok": False, "error": "MPD injoignable", "tracks": []}
    out = []
    for t in tracks:
        pos = _int(t.get("pos"), -1)
        out.append({
            "pos": pos,
            "file": t.get("file"),
            "title": _title_of(t),
            "artist": t.get("artist") or "",
            "album": t.get("album") or "",
            "duration": t.get("duration", 0),
            "current": pos == cur,
        })
    return {"ok": True, "tracks": out}


def playlist_toggle(mode):
    if mode not in ("random", "repeat", "single", "consume"):
        return {"ok": False, "error": "mode inconnu"}
    with _TOGGLE_LOCK:
        st = _mpd_cmd("status")
        if not st:
            return {"ok": False, "error": "MPD injoignable"}
        cur = st.get(mode, "0") == "1"
        new = "1" if not cur else "0"
        ok = _mpd_ok("%s %s" % (mode, new))
    # value = état RÉEL : si la commande a échoué, l'ancien état tient.
    return {"ok": ok, "mode": mode, "value": (new == "1") if ok else cur}


def playlist_play(pos):
    try:
        pos = int(pos)
    except (TypeError, ValueError):
        return {"ok": False, "error": "pos invalide"}
    if pos < 0:
        return {"ok": False, "error": "pos invalide"}
    return {"ok": _mpd_ok("play %d" % pos)}


def playlist_playtoggle():
    """Bascule lecture/pause."""
    with _TOGGLE_LOCK:
        st = _mpd_cmd("status")
        if not st:
            return {"ok": False, "error": "MPD injoignable"}
        if st.get("state") == "play":
            return {"ok": _mpd_ok("pause 1"), "playing": False}
        return {"ok": _mpd_ok("play"), "playing": True}


def playlist_stop():
    return {"ok": _mpd_ok("stop")}


def playlist_next():
    return {"ok": _mpd_ok("next")}


def playlist_prev():
    return {"ok": _mpd_ok("previous")}


def playlist_seek(sec):
    """Seek absolu dans la piste courante (barre de progression cliquable)."""
    try:
        sec = float(sec)
    except (TypeError, ValueError):
        return {"ok": False, "error": "sec invalide"}
    if not math.isfinite(sec):
        return {"ok": False, "error": "sec invalide"}
    if sec < 0:
        sec = 0
    return {"ok": _mpd_ok("seekcur %d" % int(sec))}


def playlist_remove(pos):
    try:
        pos = int(pos)
    except (TypeError, ValueError):
        return {"ok": False, "error": "pos invalide"}
    if pos < 0:
        return {"ok": False, "error": "pos invalide"}
    return {"ok": _mpd_ok("delete %d" % pos)}


def playlist_clear():
    return {"ok": _mpd_ok("clear")}


def playlist_shuffle():
    return {"ok": _mpd_ok("shuffle")}


def playlist_add(file_, play=False):
    """Ajoute un morceau/dossier (chemin relatif à MUSIC_DIR). play → le joue."""
    file_ = (file_ or "").strip()
    if not file_:
        return {"ok": False, "error": "fichier vide"}
    # Échappement obligatoire : le nom vient du client HTTP, un « \n » non
    # échappé injecterait une commande MPD supplémentaire (cf. _mpd_quote).
    try:
        uri = _mpd_quote(file_)
    except ValueError:
        return {"ok": False, "error": "nom de fichier invalide (caractère de contrôle)"}
    if not play:
        if not _mpd_ok('add "%s"' % uri):
            return {"ok": False, "error": "add refusé (hors bibliothèque MPD ?)"}
        return {"ok": True}
    # addid + playid : jouer LA piste ajoutée, pas « la dernière » relue
    # après coup (un add concurrent ou un consume entre les deux faisait
    # jouer autre chose).
    res = _mpd_cmd('addid "%s"' % uri)
    song_id = _int(res.get("Id"), -1)
    if song_id < 0:
        return {"ok": False, "error": "add refusé (hors bibliothèque MPD ?)"}
    return {"ok": _mpd_ok("playid %d" % song_id)}


# ── Bibliothèque (scan du dossier courant) ─────────────────────────
def get_folder():
    """Dossier de bibliothèque courant (défaut : racine MPD)."""
    try:
        with open(FOLDER_STATE, encoding="utf-8") as f:
            folder = f.read().strip()
        if folder and os.path.isdir(os.path.expanduser(folder)):
            return os.path.expanduser(folder)
    except OSError:
        pass
    return MUSIC_DIR


def set_folder(folder):
    raw = (folder or "").strip()
    if not raw:
        return {"ok": False, "error": "dossier introuvable"}
    folder = os.path.abspath(os.path.expanduser(raw))
    if not os.path.isdir(folder):
        return {"ok": False, "error": "dossier introuvable"}
    try:
        os.makedirs(os.path.dirname(FOLDER_STATE), exist_ok=True)
        # mkstemp imprévisible : le tmp fixe suivait un symlink planté.
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(FOLDER_STATE),
                                   prefix=".playlist_folder.")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(folder + "\n")
                f.flush()
                os.fsync(f.fileno())
            os.replace(tmp, FOLDER_STATE)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError:
        return {"ok": False, "error": "état non inscriptible"}
    return {"ok": True, "folder": folder}


def _scan_audio(folder, query=None, limit=MAX_LIBRARY_FILES):
    """Fichiers audio du dossier (récursif, cap `limit`), triés par dossier."""
    query = (query or "").strip().lower()
    files = []
    try:
        for root, dirs, names in os.walk(folder):
            dirs.sort()
            for n in sorted(names):
                if len(files) >= limit:
                    break
                if not n.lower().endswith(AUDIO_EXTS):
                    continue
                if query and query not in n.lower():
                    continue
                files.append(os.path.join(root, n))
            if len(files) >= limit:
                break
    except OSError:
        pass
    return files


def _rel_to_music(folder):
    """Chemin relatif à MUSIC_DIR si `folder` est dedans, sinon None.
    Un sous-dossier nommé « ..hidden » est DEDANS : seul un composant
    « .. » exact sort de la racine."""
    try:
        rel = os.path.relpath(folder, MUSIC_DIR)
    except ValueError:
        return None
    if rel == ".." or rel.startswith(".." + os.sep):
        return None
    return rel


def library_list(folder=None, query=None, meta=False):
    """Fichiers audio du dossier courant (ou choisi) + chemins relatifs MPD.
    meta=True : dossier + inLibrary seuls, SANS scan récursif — c'est ce
    que demande le panneau à l'ouverture (il jetait la liste complète,
    jusqu'à 5000 fichiers scannés et sérialisés pour rien)."""
    folder = os.path.expanduser((folder or "").strip()) or get_folder()
    in_library = _rel_to_music(folder) is not None
    rel_files = []
    if not meta and os.path.isdir(folder):
        for path in _scan_audio(folder, query):
            rel_files.append({
                "name": os.path.basename(path),
                "path": path,
                "rel": os.path.relpath(path, MUSIC_DIR) if in_library else path,
            })
    return {
        "ok": True,
        "folder": folder,
        "musicDir": MUSIC_DIR,
        "inLibrary": in_library,
        "count": None if meta else len(rel_files),
        "files": rel_files,
    }


def load_folder(folder=None, random=False):
    """Clear + charge un dossier + play. random → active le mode aléatoire.
    Le dossier doit être sous MUSIC_DIR (MPD ne lit que sa racine)."""
    folder = os.path.expanduser((folder or "").strip()) or get_folder()
    if not os.path.isdir(folder):
        return {"ok": False, "error": "dossier introuvable"}
    rel = _rel_to_music(folder)
    if rel is None:
        return {"ok": False,
                "error": "dossier hors bibliothèque MPD (%s)" % MUSIC_DIR}
    # Ne pas vider la file pour un dossier sans audio (avant : clear
    # d'abord, découverte ensuite).
    if not _scan_audio(folder, limit=1):
        return {"ok": False, "error": "aucun fichier audio dans le dossier"}
    if rel == ".":
        # Racine MPD : pas d'`add` de dossier → ajout fichier par fichier,
        # mais en pipeline sur une seule connexion (_mpd_batch).
        cmds = []
        for path in _scan_audio(folder):
            try:
                cmds.append('add "%s"' % _mpd_quote(
                    os.path.relpath(path, MUSIC_DIR)))
            except ValueError:
                # Nom de fichier avec caractère de contrôle : ignoré, jamais envoyé.
                continue
    else:
        try:
            cmds = ['add "%s"' % _mpd_quote(rel)]
        except ValueError:
            return {"ok": False, "error": "nom de dossier invalide (caractère de contrôle)"}
    if not _mpd_ok("clear"):
        return {"ok": False, "error": "MPD injoignable"}
    added = _mpd_batch(cmds)
    if not any(added):
        # Racine comprise : tous les add refusés après le clear = file
        # perdue, jamais un {ok: True, count: 0} mensonger.
        return {"ok": False, "error": "add refusé (file vidée)"}
    if random:
        _mpd_ok("random 1")
    st = _mpd_cmd("status")
    n = _int(st.get("playlistlength"), 0)
    if n > 0:
        _mpd_ok("play 0")
    return {"ok": True, "count": n, "random": random}


def pick_folder():
    """Sélecteur natif zenity (le serveur a DISPLAY/WAYLAND via le manager).
    Un seul à la fois : les POST suivants répondent tout de suite."""
    if not _PICK_LOCK.acquire(blocking=False):
        return {"ok": False, "error": "sélecteur déjà ouvert"}
    try:
        proc = subprocess.run(
            ["zenity", "--file-selection", "--directory",
             "--title=Choisir un dossier de musique (bibliothèque MPD)"],
            capture_output=True, text=True, timeout=180)
    except (OSError, subprocess.TimeoutExpired):
        return {"ok": False, "error": "zenity indisponible"}
    finally:
        _PICK_LOCK.release()
    path = proc.stdout.strip()
    if proc.returncode != 0 or not path:
        return {"ok": False, "error": "annulé"}
    return {"ok": True, "path": path}


# ── Ouverture du panneau depuis le CC ──────────────────────────────
def _hypr_signature():
    """Signature de l'instance Hyprland courante (socket le plus récent).
    Le serveur tourne en service systemd user : pas de signature dans son
    env → pl.sh lancé depuis ici ne verrait pas Hyprland sans ça."""
    d = os.path.join("/run/user", str(os.getuid()), "hypr")
    try:
        sigs = sorted(
            os.listdir(d),
            key=lambda s: os.path.getmtime(os.path.join(d, s)),
            reverse=True)
        return sigs[0] if sigs else None
    except OSError:
        return None


def open_panel():
    """Toggle du panneau playlist (bouton dans la tuile musique du CC)."""
    if not os.path.isfile(PLAYLIST_SH):
        return {"ok": False, "error": "pl.sh introuvable"}
    env = dict(os.environ)
    sig = _hypr_signature()
    if sig:
        env["HYPRLAND_INSTANCE_SIGNATURE"] = sig
    try:
        subprocess.Popen(["bash", PLAYLIST_SH], env=env,
                         start_new_session=True,
                         stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL)
        return {"ok": True}
    except OSError:
        return {"ok": False, "error": "impossible de lancer pl.sh"}
