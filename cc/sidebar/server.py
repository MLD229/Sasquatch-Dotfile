#!/usr/bin/env python3
"""Sasquatch sidebar — backend HTTP (stdlib only, 127.0.0.1:8778).

POURQUOI UN SERVEUR À PART (et pas une extension de cc/server.py) :
  * le timer/chrono/alarme doit continuer PANNEAU FERMÉ → il faut un process
    permanent. Celui du CC tourne déjà, mais on ne veut pas risquer de le
    casser : la règle du brief est « on consomme le CC, on ne le modifie pas ».
  * un service systemd user dédié (sasquatch-sidebar.service) = redémarrage
    automatique, logs journald, et aucune dépendance au cycle de vie du QML.

PALETTE : on ne réimplémente rien. On importe cc/palette.py (le module du CC,
qui lit ~/.config/cc/qml/Palette.qml régénéré par theme-apply.py) ; si
l'import échoue on interroge le CC (GET /api/palette sur 8765) ; en dernier
recours seulement, les défauts Catppuccin.

État persistant : $XDG_STATE_HOME/sasquatch/sidebar-state.json
(écriture atomique tmp + os.replace → jamais de JSON tronqué).

Endpoints
  GET  /api/health
  GET  /api/palette                → palette du wallpaper courant
  GET  /api/env                    → outils présents/absents + session Hyprland
  GET  /api/state?since=N          → todo + chrono/timer/alarmes + modes + events
  POST /api/todo        {action: add|toggle|del|clear_done, text?, id?, prio?}
  POST /api/stopwatch   {action: start|pause|reset}
  POST /api/timer       {action: start|pause|reset, seconds?, label?}
  POST /api/alarm       {action: add|del, hhmm?, id?}
  POST /api/modes       {mode: lite|gaming|bluesun|dnd|nosleep, on: bool, kelvin?}
  POST /api/system      {target: volume|brightness, value: 0..100}
  POST /api/media       {action: playpause|next|prev}
  POST /api/action      {name: wallpaper_next|lock|screenshot|clipboard_copy}
  GET  /api/clipboard               → 3 dernières entrées cliphist
  GET  /api/player                  → piste en cours (playerctl)
"""

import json
import math
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import clock as clockmod          # noqa: E402
import modes as modesmod          # noqa: E402


def _load_guard():
    """Charge cc/sasquatch_guard.py (module de garde partagé) sans toucher à
    sys.path. Introuvable → le serveur NE démarre PAS (jamais de repli ouvert)."""
    if "sasquatch_guard" in sys.modules:
        return sys.modules["sasquatch_guard"]
    import importlib.util
    here = os.path.dirname(os.path.realpath(__file__))
    for base in (os.path.dirname(here), os.path.expanduser("~/.config/cc")):
        path = os.path.join(base, "sasquatch_guard.py")
        if os.path.isfile(path):
            spec = importlib.util.spec_from_file_location("sasquatch_guard", path)
            mod = importlib.util.module_from_spec(spec)
            sys.modules["sasquatch_guard"] = mod
            spec.loader.exec_module(mod)
            return mod
    sys.exit("[sidebar] cc/sasquatch_guard.py introuvable — refus de démarrer "
             "sans garde (voir le chantier sécurité)")


guard = _load_guard()

PORT = int(os.environ.get("SASQUATCH_SIDEBAR_PORT", "8778"))
HOST = "127.0.0.1"
CC_DIR = os.path.expanduser("~/.config/cc")
CC_PORT = 8765

STATE_HOME = os.environ.get("XDG_STATE_HOME",
                            os.path.join(os.path.expanduser("~"), ".local", "state"))
STATE_DIR = os.path.join(STATE_HOME, "sasquatch")
STATE_FILE = os.path.join(STATE_DIR, "sidebar-state.json")

PALETTE_FALLBACK = {   # secours Catppuccin — même défaut que cc/palette.py
    "bg": "#1e1e2e", "bgSolid": "#181825", "card": "#181825",
    "cardSolid": "#181825", "text": "#cdd6f4", "textDim": "#a6adc8",
    "accent": "#89b4fa", "accent2": "#94e2d5", "overlay": "#000000",
    "good": "#a6e3a1", "warn": "#f9e2af", "hot": "#f38ba8",
}

LOCK = threading.RLock()
REQ_COUNT = {}        # {path: n} — sert aux tests (« le QML interroge bien »)
# Borné aux routes connues : un chemin 404 arbitraire ne doit pas faire
# grossir le dict sans fin dans ce process permanent.
_KNOWN_PATHS = frozenset({
    "/api/health", "/api/palette", "/api/env", "/api/state",
    "/api/clipboard", "/api/player", "/api/modes", "/api/todo",
    "/api/stopwatch", "/api/timer", "/api/alarm", "/api/system",
    "/api/media", "/api/action"})


def _count_req(key):
    if key.removeprefix("POST ") not in _KNOWN_PATHS:
        key = "_autre"
    REQ_COUNT[key] = REQ_COUNT.get(key, 0) + 1
STATE = {}
CLOCK = None
MODES = None
DIRTY = {"v": False}


# ── état persistant ───────────────────────────────────────────────────────

def _sanitize_state(data):
    """État persisté mal typé (édition manuelle, ancienne version) : on ne
    garde que des formes sûres, sinon todo_counts/snapshot/ticker plantent
    en boucle (ticker avale l'exception : timer/alarme ne sonnent plus)."""
    if not isinstance(data, dict):
        return {}
    def _list(key):
        v = data.get(key)
        return v if isinstance(v, list) else []
    def _num(v):
        return (isinstance(v, (int, float)) and not isinstance(v, bool)
                and math.isfinite(v))
    todo = []
    for it in _list("todo"):
        if isinstance(it, dict) and isinstance(it.get("id"), int) \
                and not isinstance(it.get("id"), bool) \
                and isinstance(it.get("text"), str):
            it["done"] = bool(it.get("done"))
            todo.append(it)
    data["todo"] = todo
    nxt = data.get("next_todo_id")
    if not isinstance(nxt, int) or isinstance(nxt, bool) or nxt <= max(
            [i["id"] for i in todo], default=0):
        data["next_todo_id"] = max([i["id"] for i in todo], default=0) + 1
    for key in ("stopwatch", "timer", "modes", "modes_saved", "procs"):
        if not isinstance(data.get(key), dict):
            data[key] = {}
    # Dicts imbriqués : un accum/ends_at mal typé plantait snapshot() et
    # tick() avant les alarmes (plus aucune sonnerie, en silence).
    sw = data["stopwatch"]
    sw["accum"] = float(sw["accum"]) if _num(sw.get("accum")) else 0.0
    sw["started_at"] = sw["started_at"] if _num(sw.get("started_at")) else None
    sw["running"] = bool(sw.get("running")) and sw["started_at"] is not None
    t = data["timer"]
    t["ends_at"] = t["ends_at"] if _num(t.get("ends_at")) else None
    t["total"] = int(t["total"]) if _num(t.get("total")) else 0
    t["remaining"] = float(t["remaining"]) if _num(t.get("remaining")) else 0.0
    t["running"] = bool(t.get("running")) and t["ends_at"] is not None
    t["label"] = t["label"] if isinstance(t.get("label"), str) else ""
    t["done"] = bool(t.get("done", True))
    # procs : pid entiers seulement (un [123] plantait _pid_matches).
    data["procs"] = {k: v for k, v in data["procs"].items()
                     if isinstance(v, int) and not isinstance(v, bool)}
    # modes : kelvin numérique, owners liste de chaînes.
    modes = data["modes"]
    if "kelvin" in modes and not _num(modes["kelvin"]):
        modes.pop("kelvin")
    saved = data["modes_saved"]
    for entry in saved.values():
        if isinstance(entry, dict) and "owners" in entry:
            v = entry["owners"]
            entry["owners"] = [x for x in v if isinstance(x, str)] \
                if isinstance(v, list) else []
    data["alarms"] = [a for a in _list("alarms")
                      if isinstance(a, dict) and _num(a.get("target"))
                      and isinstance(a.get("id"), str)
                      and isinstance(a.get("hhmm"), str)]
    data["events"] = [e for e in _list("events")
                      if isinstance(e, dict) and isinstance(e.get("id"), int)
                      and not isinstance(e.get("id"), bool)]
    seq = data.get("event_seq")
    floor = max([e["id"] for e in data["events"]], default=0)
    if not isinstance(seq, int) or isinstance(seq, bool) or seq < floor:
        data["event_seq"] = floor
    return data


def load_state():
    try:
        with open(STATE_FILE, encoding="utf-8") as f:
            return _sanitize_state(json.load(f))
    except (OSError, ValueError, TypeError):
        return {}


def save_state():
    os.makedirs(STATE_DIR, exist_ok=True)
    import tempfile
    fd, tmp = tempfile.mkstemp(dir=STATE_DIR, prefix=".sidebar-",
                               suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(STATE, f, ensure_ascii=False, indent=1)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, STATE_FILE)  # atomique : jamais de JSON tronqué
        dfd = os.open(STATE_DIR, os.O_DIRECTORY)
        try:
            os.fsync(dfd)
        finally:
            os.close(dfd)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    DIRTY["v"] = False


def mark_dirty():
    DIRTY["v"] = True


def _default_state():
    return {"todo": [], "next_todo_id": 1, "stopwatch": {}, "timer": {},
            "alarms": [], "events": [], "event_seq": 0,
            "modes": {}, "modes_saved": {}, "procs": {}}


# ── palette : on consomme le mécanisme existant ───────────────────────────

def read_palette():
    """1) cc/palette.py (source de vérité, lit qml/Palette.qml)
       2) GET http://127.0.0.1:8765/api/palette (le CC)
       3) défauts."""
    try:
        if CC_DIR not in sys.path:
            sys.path.insert(0, CC_DIR)
        import palette as cc_palette            # noqa: WPS433
        return cc_palette.read_palette()
    except Exception:
        pass
    try:
        with urllib.request.urlopen(
                "http://127.0.0.1:%d/api/palette" % CC_PORT, timeout=2) as r:
            return json.loads(r.read().decode("utf-8"))
    except Exception:
        return dict(PALETTE_FALLBACK)


def _cc_post(path, payload=None, timeout=8):
    """POST vers le CC existant (screenshot / wallpaper) — on consomme."""
    data = json.dumps(payload or {}).encode("utf-8")
    req = urllib.request.Request(
        "http://127.0.0.1:%d%s" % (CC_PORT, path), data=data,
        headers=guard.client_headers({"Content-Type": "application/json"}),
        method="POST")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8") or "{}")


def _cc_get(path, timeout=8):
    req = urllib.request.Request("http://127.0.0.1:%d%s" % (CC_PORT, path),
                                 headers=guard.client_headers())
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8") or "{}")


# ── helpers système ───────────────────────────────────────────────────────

def _run(cmd, timeout=6):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True,
                           errors="replace", timeout=timeout)
        return p.returncode, p.stdout.strip(), p.stderr.strip()
    except FileNotFoundError:
        return 127, "", "%s introuvable" % cmd[0]
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"


def set_volume(value):
    if not shutil.which("wpctl"):
        return {"ok": False, "error": "wpctl absent"}
    v = max(0.0, min(1.0, float(value) / 100.0))
    rc, _, err = _run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@",
                       "%.2f" % v])
    return {"ok": rc == 0, "volume": round(v * 100), "err": err}


def get_volume():
    if not shutil.which("wpctl"):
        return {"ok": False, "volume": 0, "muted": False}
    rc, out, _ = _run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
    m = re.search(r"Volume:\s*([0-9.]+)", out or "")
    if not m:
        # pas de sink par défaut (session sans audio) : on le dit, on ne
        # renvoie pas un faux 0 % silencieux.
        return {"ok": False, "volume": 0, "muted": False,
                "error": (out or "").strip()[:120] or "aucun sink par défaut"}
    return {"ok": rc == 0, "volume": int(round(float(m.group(1)) * 100)),
            "muted": "[MUTED]" in (out or "")}


def get_brightness():
    if not shutil.which("brightnessctl"):
        return {"ok": False, "brightness": 0}
    rc, out, _ = _run(["brightnessctl", "-m"])
    # format observé : "intel_backlight,backlight,26666,100%,26666"
    # → le pourcentage n'est pas toujours en 5e position : on prend le
    # premier champ de la forme NN%.
    pct = 0
    for field in (out or "").split(","):
        m = re.match(r"\s*(\d+)%\s*$", field)
        if m:
            pct = int(m.group(1))
            break
    return {"ok": rc == 0 and bool(out), "brightness": pct,
            "error": "" if out else "brightnessctl: sortie vide"}


# /api/state est relu toutes les 0,5 à 2 s : sans cache, chaque lecture lançait
# wpctl ET brightnessctl. Un écart extérieur apparaît donc au plus 5 s après.
_LEVELS: dict = {}
LEVEL_TTL = 5.0


def level(key, read):
    now = time.monotonic()
    hit = _LEVELS.get(key)
    if hit and now - hit[0] < LEVEL_TTL:
        return hit[1]
    value = read()
    _LEVELS[key] = (now, value)
    return value


def set_brightness(value):
    if not shutil.which("brightnessctl"):
        return {"ok": False, "error": "brightnessctl absent"}
    pct = max(1, min(100, int(value)))
    rc, _, err = _run(["brightnessctl", "set", "%d%%" % pct])
    return {"ok": rc == 0, "brightness": pct, "err": err}


def player_status():
    if not shutil.which("playerctl"):
        return {"ok": False, "error": "playerctl absent"}
    def q(fmt):
        rc, out, _ = _run(["playerctl", "metadata", "--format", fmt])
        return out if rc == 0 else ""
    return {"ok": True, "title": q("{{title}}"), "artist": q("{{artist}}"),
            "status": q("{{status}}")}


def clipboard_entries(n=3):
    if not shutil.which("cliphist"):
        return {"ok": False, "error": "cliphist absent", "items": []}
    rc, out, _ = _run(["cliphist", "list"])
    items = []
    for line in (out or "").splitlines()[:n]:
        cid, _, preview = line.partition("\t")
        # cliphist rend les images en brut : "[[ binary data 189 KiB png 342x691 ]]".
        # Illisible dans la sidebar → on le résume. Le texte multi-lignes est
        # aplati et coupé court (une ligne = une entrée).
        p = preview.strip()
        m = re.match(r"\[\[\s*binary data\s+([\d.]+\s*\w+)\s+(\w+)\s+(\d+x\d+)\s*\]\]", p)
        if m:
            p = "image %s · %s · %s" % (m.group(2).upper(), m.group(3), m.group(1))
        else:
            p = " ".join(p.split())
            if len(p) > 70:
                p = p[:69].rstrip() + "…"
        items.append({"id": cid, "preview": p})
    return {"ok": rc == 0, "items": items}


def clipboard_copy(cid):
    if not shutil.which("cliphist") or not shutil.which("wl-copy"):
        return {"ok": False, "error": "cliphist/wl-copy absent"}
    # decode d'abord, en mémoire : un id périmé ne doit pas vider le
    # presse-papier en annonçant un succès.
    try:
        p1 = subprocess.run(["cliphist", "decode", str(cid)],
                            capture_output=True, timeout=5)
    except Exception as exc:
        return {"ok": False, "error": str(exc)}
    if p1.returncode != 0 or not p1.stdout:
        return {"ok": False, "error": "cliphist decode en échec (id périmé ?)"}
    try:
        p2 = subprocess.Popen(["wl-copy"], stdin=subprocess.PIPE)
        try:
            p2.communicate(p1.stdout, timeout=5)
        except subprocess.TimeoutExpired:
            p2.kill()
            p2.wait()
            return {"ok": False, "error": "wl-copy sans réponse"}
        return {"ok": p2.returncode == 0}
    except Exception as exc:
        return {"ok": False, "error": str(exc)}


def next_wallpaper():
    """Appelle le mécanisme existant : CC (/api/wallpaper/random puis apply,
    qui lance apply-wallpaper.sh) — on ne touche à aucun script."""
    try:
        pick = _cc_get("/api/wallpaper/random")
        if not pick.get("ok"):
            return {"ok": False, "error": pick.get("error", "aucun fond")}
        res = _cc_post("/api/wallpaper/apply", {"file": pick.get("path")})
        return {"ok": bool(res.get("ok")), "name": pick.get("name"),
                "path": pick.get("path"), "cc": res}
    except Exception as exc:
        return {"ok": False, "error": "CC 8765 injoignable (%s)" % exc}


# ── todo ──────────────────────────────────────────────────────────────────

def todo_counts():
    items = STATE["todo"]
    return {"total": len(items), "remaining": sum(1 for i in items if not i["done"]),
            "done": sum(1 for i in items if i["done"])}


def todo_action(body):
    action = guard.opt_str(body, "action", "", max_len=32)
    items = STATE["todo"]
    if action == "add":
        text = guard.opt_str(body, "text", "", max_len=2000)
        if not text:
            return {"ok": False, "error": "texte vide"}
        item = {"id": STATE["next_todo_id"], "text": text[:300],
                "done": False, "prio": "high" if body.get("prio") == "high" else "normal",
                "ts": int(time.time())}
        STATE["next_todo_id"] += 1
        items.append(item)
        mark_dirty()
        return {"ok": True, "item": item}
    if action == "toggle":
        for it in items:
            if it["id"] == body.get("id"):
                it["done"] = not it["done"]
                it["done_ts"] = int(time.time()) if it["done"] else None
                mark_dirty()
                return {"ok": True, "item": it}
        return {"ok": False, "error": "tâche introuvable"}
    if action == "del":
        before = len(items)
        STATE["todo"] = [i for i in items if i["id"] != body.get("id")]
        if len(STATE["todo"]) == before:
            return {"ok": False, "error": "tâche introuvable"}
        mark_dirty()
        return {"ok": True}
    if action == "clear_done":
        n = sum(1 for i in items if i["done"])
        STATE["todo"] = [i for i in items if not i["done"]]
        mark_dirty()
        return {"ok": True, "removed": n}
    if action == "set_prio":
        for it in items:
            if it["id"] == body.get("id"):
                it["prio"] = "high" if it["prio"] != "high" else "normal"
                mark_dirty()
                return {"ok": True, "item": it}
        return {"ok": False, "error": "tâche introuvable"}
    return {"ok": False, "error": "action inconnue: %s" % action}


# ── ticker (le temps tourne sans aucune UI) ───────────────────────────────

def ticker():
    while True:
        try:
            with LOCK:
                fired = CLOCK.tick()
                if fired:
                    mark_dirty()
                if DIRTY["v"]:
                    save_state()
            for ev in fired:
                if ev["kind"] == "timer":
                    clockmod._notify("Timer terminé", ev["label"] or "Timer")
                else:
                    clockmod._notify("Alarme", ev["label"] or "")
        except Exception:
            pass
        time.sleep(0.5)


# ── HTTP ──────────────────────────────────────────────────────────────────

class Handler(guard.GuardMixin, BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    # ── Garde (cc/sasquatch_guard.py) ─────────────────────────────────────
    # TOUT POST exige le token. GET sensibles : /api/clipboard (cliphist =
    # mots de passe copiés) et /api/state (todo personnelle ; le panneau
    # envoie le token, vérifié dans shell.qml). Le reste (palette, player,
    # modes) reste libre : Host/Origin bloquent le DNS-rebinding.
    SENSITIVE_GET = frozenset({"/api/clipboard", "/api/state"})

    def log_message(self, fmt, *args):        # journal plus discret
        sys.stderr.write("[sidebar] %s\n" % (fmt % args))

    def _json(self, obj, code=200):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    # ── GET ──
    def route_get(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        qs = urllib.parse.parse_qs(parsed.query)
        _count_req(path)

        if path == "/api/health":
            self._json({"ok": True, "service": "sasquatch-sidebar",
                        "port": PORT, "pid": os.getpid(),
                        "state_file": STATE_FILE,
                        "requests": dict(REQ_COUNT)})
            return
        if path == "/api/palette":
            self._json(read_palette())
            return
        if path == "/api/env":
            with LOCK:
                env = MODES.env()
            # État RÉEL de hyprsunset : il peut tourner sans que la sidebar
            # l'ait lancé (démarré à la main, ou relancé par le service). Sans
            # ça, le bouton « Lumière bleue » s'affichait éteint alors que le
            # filtre était actif.
            env["hyprsunset_running"] = bool(
                subprocess.run(["pgrep", "-u", str(os.getuid()),
                                "-x", "hyprsunset"], capture_output=True,
                               timeout=3).returncode == 0)
            env.update({"volume": level("volume", get_volume),
                        "brightness": level("brightness", get_brightness)})
            self._json(env)
            return
        if path == "/api/state":
            try:
                since = int((qs.get("since") or ["0"])[0] or 0)
            except ValueError:
                self._json({"ok": False, "error": "since : entier attendu",
                            "code": "bad_input"}, 400)
                return
            with LOCK:
                snap = CLOCK.snapshot()
                snap["todo"] = [dict(i) for i in STATE["todo"]]
                snap["counts"] = todo_counts()
                snap["modes"] = dict(STATE.get("modes", {}))
                snap["events"] = [e for e in snap["events"] if e["id"] > since]
                snap["server"] = True
            snap["volume"] = level("volume", get_volume)
            snap["brightness"] = level("brightness", get_brightness)
            self._json(snap)
            return
        if path == "/api/clipboard":
            self._json(clipboard_entries(3))
            return
        if path == "/api/player":
            self._json(player_status())
            return
        if path == "/api/modes":
            with LOCK:
                self._json(MODES.status())
            return
        self._json({"ok": False, "error": "not found"}, 404)

    # ── POST ──
    def route_post(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        _count_req("POST " + path)
        body = self.json_body        # dict garanti par la garde (400 sinon)
        res = {"ok": False, "error": "not found"}

        with LOCK:
            if path == "/api/todo":
                res = todo_action(body)
            elif path == "/api/stopwatch":
                res = CLOCK.stopwatch(guard.opt_str(body, "action", "", max_len=32))
                mark_dirty()
                res["stopwatch"] = CLOCK.snapshot()["stopwatch"]
            elif path == "/api/timer":
                res = CLOCK.timer(
                    guard.opt_str(body, "action", "start", max_len=32) or "start",
                    guard.opt_num(body, "seconds", None, lo=0, hi=10**7),
                    guard.opt_str(body, "label", "", max_len=200))
                mark_dirty()
            elif path == "/api/alarm":
                alarm_action = guard.opt_str(body, "action", "", max_len=32)
                if alarm_action == "add":
                    res = CLOCK.add_alarm(
                        guard.opt_str(body, "hhmm", "", max_len=8),
                        guard.opt_str(body, "label", "", max_len=200))
                elif alarm_action == "del":
                    res = CLOCK.del_alarm(guard.opt_id(body, "id"))
                else:
                    res = {"ok": False, "error": "action inconnue"}
                res["alarms"] = CLOCK.snapshot()["alarms"]
                mark_dirty()
            elif path == "/api/modes":
                res = MODES.set(guard.opt_str(body, "mode", "", max_len=16),
                                guard.opt_bool(body, "on"),
                                guard.opt_num(body, "kelvin", None,
                                              lo=1000, hi=20000))
                mark_dirty()
            if res.get("ok") or path in ("/api/todo", "/api/modes"):
                save_state()
        if path == "/api/system":
            target = guard.opt_str(body, "target", "", max_len=16)
            value = guard.opt_num(body, "value", 0, lo=0, hi=100)
            if target == "volume":
                res = set_volume(value)
            elif target == "brightness":
                res = set_brightness(value)
            _LEVELS.pop(target, None)      # la valeur réglée se relit aussitôt
        elif path == "/api/media":
            act = guard.opt_str(body, "action", "", max_len=16)
            cmd = {"playpause": ["playerctl", "play-pause"],
                   "next": ["playerctl", "next"],
                   "prev": ["playerctl", "previous"]}.get(act)
            if not cmd:
                res = {"ok": False, "error": "action inconnue"}
            elif not shutil.which("playerctl"):
                res = {"ok": False, "error": "playerctl absent"}
            else:
                rc, _, err = _run(cmd)
                res = {"ok": rc == 0, "err": err, "player": player_status()}
        elif path == "/api/action":
            name = guard.opt_str(body, "name", "", max_len=32)
            if name == "wallpaper_next":
                res = next_wallpaper()
            elif name == "lock":
                if shutil.which("hyprlock"):
                    subprocess.Popen(["hyprlock"], stdout=subprocess.DEVNULL,
                                     stderr=subprocess.DEVNULL)
                    res = {"ok": True}
                else:
                    res = {"ok": False, "error": "hyprlock absent"}
            elif name == "screenshot":
                if not shutil.which("grim"):
                    res = {"ok": False, "error": "grim absent"}
                else:
                    try:
                        res = _cc_post("/api/screenshot?mode=area")
                    except Exception as exc:
                        res = {"ok": False, "error": "CC injoignable (%s)" % exc}
            elif name == "clipboard_copy":
                cid = guard.opt_id(body, "id")
                if cid is None or not re.fullmatch(r"[0-9]{1,20}", str(cid)):
                    raise guard.bad("champ 'id' : identifiant cliphist numérique attendu")
                res = clipboard_copy(str(cid))
            else:
                res = {"ok": False, "error": "action inconnue"}
        self._json(res)


def main():
    global STATE, CLOCK, MODES
    guard.ensure_token()   # crée le token au 1er lancement (0600, hors dépôt)
    STATE = load_state()
    defaults = _default_state()
    for k, v in defaults.items():
        STATE.setdefault(k, v)
    CLOCK = clockmod.Clock(STATE)
    MODES = modesmod.ModeEngine(STATE)
    save_state()

    # Reprise après redémarrage du backend : si un mode « processus » était
    # actif (lumière bleue, anti-veille), on le relance. Sans ça, le filtre
    # restait éteint après un restart du service alors que l'état disait
    # « actif » — et la sidebar affichait un bouton allumé sans effet.
    def _reprendre_modes():
        try:
            eng = MODES                      # réf. locale (jamais None ici)
            m = STATE.get("modes") or {}
            if m.get("bluesun"):
                res = eng.set("bluesun", True, kelvin=m.get("kelvin"))
                print("[sidebar] reprise lumière bleue:", res.get("ok"),
                      flush=True)
            if m.get("nosleep"):
                eng.set("nosleep", True)
        except Exception as exc:          # jamais bloquant au démarrage
            print("[sidebar] reprise modes échouée:", exc, flush=True)

    threading.Thread(target=_reprendre_modes, daemon=True).start()
    threading.Thread(target=ticker, daemon=True).start()
    srv = ThreadingHTTPServer((HOST, PORT), Handler)
    srv.daemon_threads = True
    print("[sidebar] http://%s:%d (état: %s)" % (HOST, PORT, STATE_FILE),
          flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        with LOCK:
            MODES.shutdown()
            save_state()


if __name__ == "__main__":
    main()
