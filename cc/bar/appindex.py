#!/usr/bin/env python3
# appindex.py — index des fichiers .desktop pour la barre Quickshell (cc/bar).
#
# Deux modes :
#   appindex.py --json            → imprime l'index complet en JSON sur stdout
#   appindex.py --launch <id>     → lance l'application dont l'id desktop est <id>
#
# Aucun port, aucun service : l'index est calculé au démarrage (QML le lit via
# Quickshell.Io.Process) et écrit en cache dans cc/bar/appindex.json.
#
# JSON produit :
#   {"generated": <ts>, "apps": {"spotify": {"name": "Spotify", "icon": "/abs/spotify.png",
#                                            "exec": "spotify", "class": "spotify",
#                                            "terminal": false}, ...},
#    "classes": {"spotify": "spotify", ...}}   # classe normalisée → id desktop
#
# L'icône est résolue ici (thème hicolor puis Papirus puis Tango) : le QML ne
# fait aucun parcours de répertoire, il affiche un chemin absolu ou rien.

import functools
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time

HOME = os.path.expanduser("~")

DESKTOP_DIRS = [
    os.path.join(HOME, ".local/share/applications"),
    "/usr/share/applications",
    "/usr/local/share/applications",
    "/var/lib/flatpak/exports/share/applications",
    os.path.join(HOME, ".local/share/flatpak/exports/share/applications"),
    "/var/lib/snapd/desktop/applications",
]

# Ordre de préférence des thèmes (le premier trouvé gagne) ; hicolor est le
# standard, Papirus est ce qui est installé sur ce poste.
ICON_THEMES = ["hicolor", "Papirus", "Papirus-Dark", "Adwaita", "Tango"]
ICON_ROOTS = [
    os.path.join(HOME, ".local/share/icons"),
    os.path.join(HOME, ".icons"),
    "/usr/share/icons",
    "/usr/local/share/icons",
]
ICON_SIZES = ["512x512", "256x256", "128x128", "96x96", "64x64", "48x48",
              "32x32", "scalable", "symbolic", "24x24", "22x22", "16x16"]
ICON_EXTS = [".png", ".svg", ".xpm"]

_exec_cache = {}


def _norm_class(value):
    """Normalise un nom de classe Hyprland / id desktop (minuscules alnum)."""
    return re.sub(r"[^a-z0-9]", "", (value or "").lower())


def _parse_desktop(path):
    """Retourne un dict de la section [Desktop Entry], ou None."""
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            lines = fh.read().splitlines()
    except OSError:
        return None

    # Un .desktop peut contenir plusieurs groupes [X-...] : on ne lit que le
    # premier [Desktop Entry] (le reste = actions, non utilisé ici).
    entry = {}
    inside = False
    for raw in lines:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            if inside:          # deuxième groupe → on arrête
                break
            inside = line == "[Desktop Entry]"
            continue
        if not inside or "=" not in line:
            continue
        key, _, val = line.partition("=")
        key = key.strip()
        if key not in entry:      # les clés localisées (Name[fr]) sont ignorées
            entry[key] = val.strip()
    return entry or None


@functools.lru_cache(maxsize=1)
def _icon_roots():
    """Liste des dossiers d'icônes à fouiller, dans l'ordre de préférence.

    Mémoïsée : sans ça, chaque resolve_icon() re-stat environ un millier de
    chemins (thèmes × racines × tailles × catégories) — une fois par app.
    """
    roots = []
    for theme in ICON_THEMES:
        for root in ICON_ROOTS:
            base = os.path.join(root, theme)
            if not os.path.isdir(base):
                continue
            for size in ICON_SIZES:
                for cat in ("apps", "applications", "mimetypes", "devices"):
                    d = os.path.join(base, size, cat)
                    if os.path.isdir(d):
                        roots.append(d)
            # certains thèmes posent directement les icônes dans <theme>/
            roots.append(base)
    # dernier recours : pixmaps
    roots.append("/usr/share/pixmaps")
    roots.append(os.path.join(HOME, ".local/share/pixmaps"))
    return roots


def _index_dir(path):
    """mtime de l'index : sert de cache pour éviter de relister à chaque icône."""
    if path not in _exec_cache:
        try:
            _exec_cache[path] = set(os.listdir(path))
        except OSError:
            _exec_cache[path] = set()
    return _exec_cache[path]


def resolve_icon(name):
    """Chemin absolu d'une icône, ou "" si introuvable."""
    if not name:
        return ""
    name = name.strip().strip('"')
    if os.path.isabs(name) and os.path.isfile(name):
        return name
    stem, ext = os.path.splitext(name)
    if ext.lower() in ICON_EXTS:          # "spotify.png" → cherche "spotify.*"
        name = stem
    exts = ICON_EXTS
    for d in _icon_roots():
        entries = _index_dir(d)
        for e in exts:
            f = name + e
            if f in entries:
                return os.path.join(d, f)
    return ""


def _exec_program(exec_line):
    """Commande argv à partir de la ligne Exec (substitution %f/%u faite).

    Découpage shlex (spec Desktop Entry) : un argument quoté
    (Exec=env FOO="a b" app, chemin avec espace échappé) reste UN argument,
    là où un split() le cassait en morceaux au lancement. Les codes de champ
    sont retirés après découpage : un jeton réduit à un code ("%f") disparaît,
    "%%" devient un "%" littéral.
    """
    try:
        parts = shlex.split(exec_line or "")
    except ValueError:            # guillemet non fermé : repli tolérant
        parts = (exec_line or "").split()
    out = []
    for part in parts:
        cleaned = re.sub(r"%[fFuUdDnNickvm]", "", part.replace("%%", "\0"))
        cleaned = cleaned.replace("\0", "%")
        if cleaned:
            out.append(cleaned)
    return out


def _desktop_files(base):
    """(id, chemin) des .desktop sous `base`, sous-dossiers compris.

    Spec Desktop Entry : un fichier kde/foo.desktop a pour id "kde-foo".
    Sans récursion, ces entrées (fréquentes côté KDE) étaient invisibles.
    """
    found = []
    for root, dirs, names in os.walk(base):
        dirs.sort()
        for fn in sorted(names):
            if fn.endswith(".desktop"):
                rel = os.path.relpath(os.path.join(root, fn), base)
                app_id = rel[: -len(".desktop")].replace(os.sep, "-")
                found.append((app_id, os.path.join(root, fn)))
    return found


def build_index():
    apps = {}
    classes = {}
    seen = set()       # ids déjà tranchés par un dossier prioritaire
    order = []         # (app_id, record) dans l'ordre de découverte
    for d in DESKTOP_DIRS:
        if not os.path.isdir(d):
            continue
        for app_id, path in _desktop_files(d):
            if app_id in seen:    # ~/.local prime sur /usr/share, quel que
                continue          # soit le type d'entrée (visible/système)
            entry = _parse_desktop(path)
            if not entry or entry.get("Type", "Application") != "Application":
                continue
            seen.add(app_id)
            # Hidden=true (spec) : l'entrée est SUPPRIMÉE, et elle masque
            # celle des dossiers moins prioritaires. À ne pas confondre avec
            # NoDisplay (applis « système » : modules KDE, configurateurs),
            # absentes d'un menu mais que momo veut pouvoir épingler :
            # indexées avec "system": true.
            if entry.get("Hidden", "false").lower() == "true":
                continue
            is_system = entry.get("NoDisplay", "false").lower() == "true"
            exec_line = entry.get("Exec", "")
            argv = _exec_program(exec_line)
            if not argv:
                continue
            record = {
                "name": entry.get("Name", app_id),
                "icon": resolve_icon(entry.get("Icon", "")),
                "exec": exec_line,
                "argv": argv,
                "class": entry.get("StartupWMClass", "") or app_id,
                "terminal": entry.get("Terminal", "false").lower() == "true",
                "system": is_system,
            }
            apps[app_id] = record
            order.append((app_id, record))

    # Table classes : plusieurs clés pour retrouver l'icône depuis Hyprland
    # (classe déclarée, id desktop, nom du binaire). Les entrées visibles
    # priment sur les entrées système, à ordre de découverte égal.
    for want_system in (False, True):
        for app_id, record in order:
            if record["system"] is not want_system:
                continue
            for key in (record["class"], app_id,
                        os.path.basename(record["argv"][0])):
                k = _norm_class(key)
                if k and k not in classes:
                    classes[k] = app_id
    return {"generated": time.time(), "apps": apps, "classes": classes}


# ── Cache ────────────────────────────────────────────────────────────────────
CACHE_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                          "appindex.json")


def _write_cache(idx):
    """Écriture atomique du cache (tmp + replace) : un lecteur concurrent
    (AppIndex.qml au démarrage, do_launch) ne voit jamais un JSON tronqué."""
    tmp = CACHE_PATH + ".tmp"
    try:
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(idx, fh, ensure_ascii=False)
        os.replace(tmp, CACHE_PATH)
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass


def _read_cache():
    try:
        with open(CACHE_PATH, "r", encoding="utf-8") as fh:
            idx = json.load(fh)
    except (OSError, ValueError):
        return None
    return idx if isinstance(idx, dict) and isinstance(idx.get("apps"), dict) else None


def _argv_runnable(argv):
    if not argv:
        return False
    prog = argv[0]
    if os.sep in prog:
        return os.path.isfile(prog) and os.access(prog, os.X_OK)
    return shutil.which(prog) is not None


# ── Lancement ────────────────────────────────────────────────────────────────
def _notify(msg):
    try:
        subprocess.Popen(["notify-send", "Barre Sasquatch", msg, "-t", "3000"],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         stdin=subprocess.DEVNULL, start_new_session=True,
                         close_fds=True)
    except OSError:
        pass


def do_launch(app_id):
    # Cache d'abord : reconstruire tout l'index (scan .desktop + icônes) à
    # chaque clic coûtait un scan complet pour lancer une app déjà connue.
    # Rebuild seulement si l'id est absent du cache ou si son binaire a
    # disparu (paquet retiré depuis le scan) — l'état réel tranche.
    idx = _read_cache()
    app = idx["apps"].get(app_id) if idx else None
    if not app or not _argv_runnable(app.get("argv") or []):
        idx = build_index()
        _write_cache(idx)
        app = idx["apps"].get(app_id)
    if not app:
        # App épinglée devenue indisponible (paquet retiré, id désinstallé) :
        # message explicite, jamais un clic silencieux sans effet (brief §8).
        msg = f"application introuvable : {app_id}"
        print(f"appindex: {msg}", file=sys.stderr)
        _notify(msg)
        return 2
    argv = list(app["argv"])
    if app.get("terminal"):
        term = os.environ.get("TERMINAL") or shutil.which("kitty") or "xterm"
        argv = [term, "-e"] + argv
    try:
        subprocess.Popen(argv, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
                         start_new_session=True, close_fds=True,
                         cwd=HOME)
    except OSError as exc:
        msg = f"lancement impossible : {app_id} ({exc.strerror or exc})"
        print(f"appindex: {msg}", file=sys.stderr)
        _notify(msg)
        return 3
    return 0


def main(argv):
    if "--json" in argv:
        idx = build_index()
        _write_cache(idx)
        json.dump(idx, sys.stdout, ensure_ascii=False)
        sys.stdout.write("\n")
        return 0
    if "--launch" in argv:
        i = argv.index("--launch")
        if i + 1 >= len(argv):
            print("appindex: --launch exige un id", file=sys.stderr)
            return 1
        return do_launch(argv[i + 1])
    if "--icon" in argv:
        i = argv.index("--icon")
        if i + 1 >= len(argv):
            return 1
        print(resolve_icon(argv[i + 1]))
        return 0
    print(__doc__ or "appindex.py --json | --launch <id> | --icon <name>",
          file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
