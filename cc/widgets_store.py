#!/usr/bin/env python3
"""widgets_store.py — accès disque à widgets.json et au registre.

Seul module qui touche aux fichiers des widgets. Les chemins sont passés en
paramètre (c'est la façade `widgets_json` qui les possède), donc rien ici ne
dépend d'un état global.

  read_doc(path)       -> document (valeurs de repli posées) ou OpError
  write_doc(path, doc) -> écriture ATOMIQUE (temporaire + os.replace), 4 espaces
  load_registry(path)  -> {id: entrée}
  locked(path)         -> verrou exclusif inter-process autour d'un cycle
                          lecture → modification → écriture
"""

import contextlib
import json
import os
import tempfile

try:
    import fcntl
except ImportError:                      # plateforme sans fcntl : pas de verrou
    fcntl = None

from widgets_rules import OpError


def default_document():
    return {"version": 1, "revision": 0, "seq": {}, "instances": []}


def read_doc(path):
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except FileNotFoundError:
        return default_document()
    except OSError as exc:
        raise OpError("widgets.json illisible : %s" % exc)
    except (ValueError, RecursionError) as exc:
        # JSONDecodeError, mais aussi UnicodeDecodeError (octets non UTF-8) et
        # imbrication démesurée : tous sont un fichier corrompu, pas un plantage.
        raise OpError("widgets.json invalide : %s" % exc)
    if not isinstance(doc, dict) or not isinstance(doc.get("instances"), list):
        raise OpError("widgets.json invalide (tableau `instances` attendu)")
    if not isinstance(doc.get("version"), int):
        doc["version"] = 1
    if not isinstance(doc.get("revision"), int):
        doc["revision"] = 0
    # Compteurs d'identifiants : jamais remis à zéro, même après une
    # suppression (brief bugs §1.3).
    if not isinstance(doc.get("seq"), dict):
        doc["seq"] = {}
    return doc


def write_doc(path, doc):
    """Écriture atomique : temporaire dans le MÊME dossier, fsync, os.replace."""
    folder = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(prefix=".widgets.json.", suffix=".tmp", dir=folder)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(doc, f, indent=4, ensure_ascii=False)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        try:
            os.chmod(tmp, 0o644)
        except OSError:
            pass
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def load_registry(path):
    """{id: entrée} depuis le registre embarqué (seule source des chemins)."""
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except OSError as exc:
        raise OpError("registre illisible : %s" % exc)
    except (ValueError, RecursionError) as exc:
        raise OpError("registre invalide : %s" % exc)
    if not isinstance(data, dict) or not isinstance(data.get("widgets") or [], list):
        raise OpError("registre invalide (liste `widgets` attendue)")
    entries = {}
    for item in data.get("widgets") or []:
        if isinstance(item, dict) and isinstance(item.get("id"), str):
            entries[item["id"]] = item
    return entries


@contextlib.contextmanager
def locked(path):
    """Verrou exclusif (flock) autour d'un cycle lecture-modification-écriture.

    Le serveur est multi-thread et la CLI tourne dans un autre process
    (apply-wallpaper.sh → `reapply`) : sans verrou, deux `apply` simultanés
    liraient la MÊME révision N et écriraient tous deux N+1 — l'un des deux
    changements serait perdu en silence. Le verrou vit dans un fichier à côté
    (`.widgets.json.lock`), jamais dans widgets.json lui-même. Si le dossier
    n'est pas inscriptible on continue sans verrou : l'écriture échouera de
    toute façon avec son message habituel.
    """
    fd = None
    if fcntl is not None:
        folder = os.path.dirname(path) or "."
        lock_path = os.path.join(folder, "." + os.path.basename(path) + ".lock")
        try:
            fd = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o644)
            fcntl.flock(fd, fcntl.LOCK_EX)
        except OSError:
            if fd is not None:
                os.close(fd)
            fd = None
    try:
        yield
    finally:
        if fd is not None:
            os.close(fd)                 # fermer le descripteur libère le verrou
