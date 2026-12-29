"""Wallpaper picker — lister / choisir / appliquer un fond d'écran (Sasquatch).

Le sélecteur (Quickshell, Super+Y) remplace waypaper comme outil de
changement de wallpaper. Le « souvenir » du dossier = la config waypaper
elle-même (clé folder=) : pas de fichier d'état séparé. Sur un fresh
install où le dossier mémorisé n'existe pas, la liste est vide et l'UI
invite à parcourir (zenity, lancé par le serveur — il a DISPLAY/WAYLAND
via le manager systemd user).

Pipeline apply : config.ini (folder + wallpaper) → `apply-wallpaper.sh`
(hyprpaper direct, plus de dépendance waypaper) → theme-apply.sh
→ toute la palette suit (kitty, fastfetch, CC, overlays japonais…).
Le script commun est partagé avec wallpaper.sh (restauration au login).
"""

import hashlib
import io
import os
import random
import re
import subprocess
import tempfile
import threading

from config import RUNTIME_DIR

CONFIG_INI = os.path.expanduser("~/.config/waypaper/config.ini")
IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp")
THUMB_DIR = os.path.join(RUNTIME_DIR, "sasquatch-wp-thumbs")
THUMB_SIZE = (240, 135)


def _read_config():
    """Lit folder + wallpaper depuis config.ini waypaper (expansion ~)."""
    folder = wallpaper = None
    try:
        with open(CONFIG_INI) as f:
            for line in f:
                s = line.strip()
                key, _, val = s.partition("=")
                key = key.strip()
                if key == "folder":
                    folder = os.path.expanduser(val.strip())
                elif key == "wallpaper":
                    # Pas startswith : "wallpaperengine_folder" commence aussi
                    # par "wallpaper" → matching strict par clé exacte.
                    raw = val.strip()
                    # Préfixe moniteur waypaper ("eDP-1:~/..." / "eDP-1:/...") :
                    # ne retirer que devant ~/ ou /, sinon un chemin contenant
                    # ":" ("/home/.../a:b.jpg") serait tronqué.
                    raw = re.sub(r"^[^/:~]+:(?=[~/])", "", raw)
                    wallpaper = os.path.expanduser(raw)
    except OSError:
        pass
    return folder, wallpaper


_CONFIG_LOCK = threading.Lock()


def _write_config(folder, wallpaper):
    """Écrit folder= / wallpaper= dans config.ini, préserve le reste.

    Atomique (tmp + os.replace) et sérialisé : deux applys concurrents ne
    doivent ni tronquer le fichier ni perdre l'écriture de l'autre. Le
    dossier parent est créé (fresh install sans ~/.config/waypaper)."""
    # Un chemin contenant \n/\r (légal sous Linux) injecterait des clés
    # arbitraires dans config.ini : refusé, jamais écrit tel quel.
    for v in (folder, wallpaper):
        if v is not None and ("\n" in v or "\r" in v):
            return False
    with _CONFIG_LOCK:
        try:
            with open(CONFIG_INI) as f:
                lines = f.readlines()
        except OSError:
            lines = []
        out = []
        wf = ww = False
        for line in lines:
            s = line.strip()
            key = s.partition("=")[0].strip()
            if key == "folder" and folder is not None:
                if not wf:
                    out.append(f"folder = {folder}\n")
                wf = True
            elif key == "wallpaper" and wallpaper is not None:
                if not ww:
                    out.append(f"wallpaper = {wallpaper}\n")
                ww = True
            else:
                out.append(line)
        if folder is not None and not wf:
            out.append(f"folder = {folder}\n")
        if wallpaper is not None and not ww:
            out.append(f"wallpaper = {wallpaper}\n")
        try:
            parent = os.path.dirname(CONFIG_INI)
            os.makedirs(parent, exist_ok=True)
            # mkstemp imprévisible : un tmp fixe suivrait un symlink planté
            # (même famille que settings/sidebar/playlist).
            fd, tmp = tempfile.mkstemp(dir=parent, prefix=".config-",
                                       suffix=".tmp")
            try:
                with os.fdopen(fd, "w") as f:
                    f.writelines(out)
                    f.flush()
                    os.fsync(f.fileno())
                os.replace(tmp, CONFIG_INI)
            except OSError:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                raise
            return True
        except OSError:
            return False


def list_wallpapers():
    """Images du dossier courant (triées par nom) + état."""
    folder, current = _read_config()
    files = []
    if folder and os.path.isdir(folder):
        try:
            names = sorted(
                n for n in os.listdir(folder)
                if n.lower().endswith(IMAGE_EXTS)
                and os.path.isfile(os.path.join(folder, n))
            )
        except OSError:
            names = []
        files = [{"name": n, "path": os.path.join(folder, n)} for n in names]
    return {
        "folder": folder,
        "folderExists": bool(folder) and os.path.isdir(folder),
        "current": current,
        "files": files,
    }


def random_wallpaper():
    """Pioche un fichier aléatoire dans le dossier courant (bouton aléatoire)."""
    data = list_wallpapers()
    if not data["files"]:
        return {"ok": False, "error": "aucun fichier"}
    pick = random.choice(data["files"])
    return {"ok": True, "name": pick["name"], "path": pick["path"]}


def set_folder(folder):
    """Mémorise le dossier choisi (écrit config.ini folder=) + liste."""
    folder = os.path.expanduser((folder or "").strip())
    if folder:
        # Absolu : un relatif persisté serait relu depuis le cwd du serveur.
        folder = os.path.abspath(folder)
    if not folder or not os.path.isdir(folder):
        return {"ok": False, "error": "dossier introuvable"}
    if not _write_config(folder, None):
        return {"ok": False, "error": "config illisible"}
    return {"ok": True, **list_wallpapers()}


def apply_wallpaper(path):
    """Applique un wallpaper : config.ini + apply-wallpaper.sh (hyprpaper
    direct, plus de dépendance waypaper) + theme-apply.sh (palette)."""
    path = os.path.expanduser((path or "").strip())
    if path:
        path = os.path.abspath(path)
    if not path or not os.path.isfile(path):
        return {"ok": False, "error": "fichier introuvable"}
    script = os.path.expanduser("~/.config/cc/apply-wallpaper.sh")
    # Vérifier le script AVANT d'écrire config.ini : sinon un apply
    # impossible laisse config et écran désynchronisés.
    if not os.access(script, os.X_OK):
        return {"ok": False, "error": "apply-wallpaper.sh introuvable"}
    if not _write_config(os.path.dirname(path), path):
        return {"ok": False, "error": "config illisible"}
    try:
        proc = subprocess.Popen(
            [script, path],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        # Reaping ciblé (pas de SIGCHLD global, cf. player.py).
        threading.Thread(target=proc.wait, daemon=True).start()
    except OSError:
        return {"ok": False, "error": "apply-wallpaper.sh introuvable"}
    return {"ok": True}


_PICK_LOCK = threading.Lock()


def pick_path(kind):
    """Sélecteur natif zenity (le serveur a DISPLAY/WAYLAND via le manager).
    kind: "folder" → dossier, sinon fichier. Renvoie {ok, path}."""
    if kind == "folder":
        cmd = ["zenity", "--file-selection", "--directory",
               "--title=Choisir un dossier de fonds d'écran"]
    else:
        cmd = ["zenity", "--file-selection",
               "--title=Choisir un fond d'écran"]
    # Un seul sélecteur à la fois : deux zenity empilés (double clic,
    # autre client) se volent le focus et le premier choix écrase le second.
    if not _PICK_LOCK.acquire(blocking=False):
        return {"ok": False, "error": "sélecteur déjà ouvert"}
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
    except (OSError, subprocess.TimeoutExpired):
        return {"ok": False, "error": "zenity indisponible"}
    finally:
        _PICK_LOCK.release()
    path = proc.stdout.strip()
    if proc.returncode != 0 or not path:
        return {"ok": False, "error": "annulé"}
    return {"ok": True, "path": path}


def _release_memory():
    """Rend au kernel la mémoire libérée. glibc garde une arène par thread et
    ne la rend pas : après quelques décodages d'images 4K le RSS reste haut
    (pic mesuré 884 Mo) alors que les buffers sont déjà libérés."""
    try:
        import ctypes
        ctypes.CDLL("libc.so.6").malloc_trim(0)
    except Exception:
        pass


# Les miniatures sont générées à la demande par le filmstrip : N requêtes
# concurrentes = N décodages 4K en RAM en même temps (c'était le pic).
_THUMB_LOCK = threading.Lock()


def thumbnail(path):
    """Miniature JPEG (cache sha1) pour le filmstrip du sélecteur."""
    path = os.path.expanduser((path or "").strip())
    if not path or not os.path.isfile(path):
        return None
    # Route sans token (un <Image> QML ne porte pas d'en-tête) : borner aux
    # images du picker — enfants directs du dossier courant, ou le fond
    # courant (Studio). Sans ça, tout processus local pouvait faire
    # miniaturiser n'importe quelle image du disque (photos perso incluses).
    # Comparaison lexicale (abspath, pas realpath) : un symlink rangé dans
    # le dossier reste servi, comme list_wallpapers le liste.
    folder, current = _read_config()
    apath = os.path.abspath(path)
    in_folder = bool(folder) and os.path.dirname(apath) == os.path.abspath(folder)
    is_current = bool(current) and apath == os.path.abspath(current)
    if not (in_folder or is_current):
        return None
    try:
        from PIL import Image, ImageOps
    except ImportError:
        return None
    try:
        st = os.stat(path)
        # mtime+taille dans la clé : remplacer l'image au même chemin ne doit
        # pas servir l'ancienne miniature pour toujours.
        key = hashlib.sha1(
            f"{path}\0{st.st_mtime_ns}\0{st.st_size}".encode()).hexdigest()[:16]
    except OSError:
        return None
    try:
        os.makedirs(THUMB_DIR, exist_ok=True)
    except OSError:
        return None
    out_path = os.path.join(THUMB_DIR, key + ".jpg")
    if os.path.exists(out_path):
        try:
            with open(out_path, "rb") as f:
                return f.read()
        except OSError:
            pass
    # Série (une miniature à la fois) : borne la RAM du serveur.
    with _THUMB_LOCK:
        # Un autre thread a pu générer le fichier pendant l'attente du verrou.
        if os.path.exists(out_path):
            try:
                with open(out_path, "rb") as f:
                    return f.read()
            except OSError:
                pass
        try:
            resample = getattr(Image, "Resampling", Image).LANCZOS
            with Image.open(path) as src:
                # draft() : les JPEG se décodent réduits (÷8) — décisif sur 4K.
                try:
                    src.draft("RGB", (THUMB_SIZE[0] * 2, THUMB_SIZE[1] * 2))
                except Exception:
                    pass
                # EXIF comme lumgrid : une photo portrait ne doit pas
                # apparaître couchée dans le filmstrip.
                img = ImageOps.exif_transpose(src)
                img.thumbnail(THUMB_SIZE, resample)
                buf = io.BytesIO()
                img.convert("RGB").save(buf, "JPEG", quality=82)
            data = buf.getvalue()
            # Atomique : un lecteur hors verrou ne doit pas lire un JPEG tronqué.
            fd, tmp = tempfile.mkstemp(dir=THUMB_DIR, prefix=".thumb-",
                                       suffix=".tmp")
            try:
                with os.fdopen(fd, "wb") as f:
                    f.write(data)
                os.replace(tmp, out_path)
            except OSError:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                raise
            return data
        except Exception:
            return None
        finally:
            _release_memory()


# ── Lumgrid : luminance du papier peint, pour le texte adaptatif des widgets ─
LUMGRID_W = 32
LUMGRID_H = 18
_LUMGRID_CACHE: dict = {"key": None, "data": None}
_LUMGRID_LOCK = threading.Lock()


def detail_grid(img):
    """Texture par case (0..1) : sans elle, un feuillage ou une ville réduits à
    32x18 paraissent calmes. Identique dans theme-apply.py et wallpaper.py."""
    from PIL import Image, ImageChops
    w, h = LUMGRID_W * 6, LUMGRID_H * 6
    g = img.convert("L").resize((w + 1, h + 1))
    base = g.crop((0, 0, w, h))
    edges = ImageChops.add(ImageChops.difference(base, g.crop((1, 0, w + 1, h))),
                           ImageChops.difference(base, g.crop((0, 1, w, h + 1))))
    small = edges.resize((LUMGRID_W, LUMGRID_H), Image.BOX)
    return [round(v / 255.0, 3) for v in small.tobytes()]


def lumgrid():
    """Grille 32x18 de luminance (0..1) du wallpaper courant.

    Sert au texte adaptatif des widgets (Theme.qml) : fond clair → encre sombre.
    Cache par (chemin, mtime, taille). Si PIL est absent ou si l'image est
    illisible : `values` vide — le thème garde son texte clair, jamais de crash.
    Sérialisé : deux requêtes concurrentes ne décodent pas deux fois la 4K.
    """
    with _LUMGRID_LOCK:
        return _lumgrid_locked()


def _lumgrid_locked():
    _, path = _read_config()
    if not path or not os.path.isfile(path):
        return {"wallpaper": path or "", "w": 0, "h": 0, "values": []}
    try:
        stat = os.stat(path)
        key = (path, stat.st_mtime_ns, stat.st_size)
    except OSError:
        return {"wallpaper": path, "w": 0, "h": 0, "values": []}
    cached = _LUMGRID_CACHE
    if cached["key"] == key and cached["data"] is not None:
        return cached["data"]

    try:
        from PIL import Image, ImageOps
    except ImportError:
        return {"wallpaper": path, "w": 0, "h": 0, "values": []}
    try:
        # MÊME séquence que scripts/theme-apply.py:lumgrid() (draft JPEG,
        # orientation EXIF, resize) : fichier et API donnent la même grille.
        with Image.open(path) as src:
            try:
                src.draft("RGB", (LUMGRID_W * 2, LUMGRID_H * 2))
            except Exception:
                pass
            full = ImageOps.exif_transpose(src).convert("RGB")
            img = full.resize((LUMGRID_W, LUMGRID_H))
            detail = detail_grid(full)
        raw = img.tobytes()
        values = []
        for i in range(0, len(raw), 3):
            r, g, b = raw[i], raw[i + 1], raw[i + 2]
            lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
            values.append(round(lum, 3))
    except Exception:
        return {"wallpaper": path, "w": 0, "h": 0, "values": []}

    data = {"wallpaper": path, "w": LUMGRID_W, "h": LUMGRID_H, "values": values,
            "detail": detail}
    _LUMGRID_CACHE["key"] = key
    _LUMGRID_CACHE["data"] = data
    return data
