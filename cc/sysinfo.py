#!/usr/bin/env python3
"""sysinfo.py — données du tableau de bord (profil système, mises à jour, tâches).

Aucune dépendance : lecture de /proc et /etc, plus `pacman -Qu` et `yay -Qua`
pour les mises à jour (avec cache, jamais bloquant pour le rendu).
"""
import json
import os
import platform
import re
import shutil
import socket
import subprocess
import threading
import time
import urllib.parse
import urllib.request

STATE_DIR = os.path.expanduser("~/.local/state/sasquatch-cc")
TASKS_FILE = os.path.join(STATE_DIR, "tasks.json")

_sys_cache = {"at": 0.0, "data": None}
# ThreadingHTTPServer : sans verrou, N requêtes simultanées sur cache froid
# lancent N fois lspci / pacman+yay (25 s) / les 2 appels open-meteo.
_refresh_lock = threading.Lock()
_upd_cache = {"at": 0.0, "data": None}
_UPD_TTL = 900.0


def _read(path, default=""):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return default


def _distro():
    for line in _read("/etc/os-release").splitlines():
        if line.startswith("PRETTY_NAME="):
            return line.split("=", 1)[1].strip().strip('"')
    return platform.platform()


def _cpu():
    txt = _read("/proc/cpuinfo")
    m = re.search(r"^model name\s*:\s*(.+)$", txt, re.M)
    if m:
        return re.sub(r"\s+", " ", m.group(1)).strip()
    return platform.processor() or "CPU"


def _gpu():
    """GPU par lspci (rapide). Repli : /sys/class/drm/card*/device/uevent."""
    if shutil.which("lspci"):
        try:
            out = subprocess.run(["lspci"], capture_output=True, text=True, timeout=4).stdout
            gpus = []
            for line in out.splitlines():
                if re.search(r"\b(VGA|3D controller|Display)\b", line):
                    gpus.append(line.split(": ", 1)[-1].strip())
            if gpus:
                return " / ".join(gpus[:2])
        except (OSError, subprocess.SubprocessError):
            pass
    return ""


def _uptime():
    try:
        up = float(_read("/proc/uptime").split()[0])
    except (ValueError, IndexError):
        return 0
    return int(up)


def humain(sec):
    sec = int(sec)
    j, reste = divmod(sec, 86400)
    h, reste = divmod(reste, 3600)
    m = reste // 60
    if j:
        return "%dj %dh %02dm" % (j, h, m)
    if h:
        return "%dh %02dm" % (h, m)
    return "%dm" % m


def _user():
    """USER, sinon os.getlogin() — qui lève OSError hors terminal (l'ancien
    `A or B if cond else C` n'était pas protégé et pouvait faire un 500)."""
    try:
        return os.environ.get("USER") or os.getlogin()
    except Exception:
        return os.environ.get("USER") or "user"


def sysinfo():
    """Profil système pour la carte identité. Cache 60 s (l'uptime est recalculé)."""
    with _refresh_lock:
        return _sysinfo_locked()


def _sysinfo_locked():
    now = time.time()
    if not _sys_cache["data"] or now - _sys_cache["at"] > 60:
        _sys_cache["data"] = {
            "user": _user(),
            "host": socket.gethostname(),
            "distro": _distro(),
            "kernel": platform.release(),
            "shell": os.path.basename(os.environ.get("SHELL", "")) or "?",
            "cpu": _cpu(),
            "cores": os.cpu_count() or 0,
            "gpu": _gpu(),
        }
        _sys_cache["at"] = now
    d = dict(_sys_cache["data"])
    d["uptime_s"] = _uptime()
    d["uptime"] = humain(d["uptime_s"])
    d["hour"] = int(time.strftime("%H"))
    return d


def _lignes(cmd, timeout):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError) as exc:
        return None, repr(exc)[:120]
    if p.returncode not in (0, 1):
        return None, (p.stderr or "").strip()[:120]
    return [l for l in (p.stdout or "").splitlines() if l.strip()], ""


def updates(max_age=_UPD_TTL):
    """{pacman, aur, total, ok, erreur, age_s}. Cache 15 min.

    pacman -Qu : paquets des dépôts à mettre à jour (nécessite une base
    synchronisée — sinon la liste est vide sans erreur, on le dit).
    yay -Qua   : paquets AUR à mettre à jour (réseau, ~1-3 s).
    """
    with _refresh_lock:
        return _updates_locked(max_age)


def _updates_locked(max_age):
    now = time.time()
    if _upd_cache["data"] is not None and now - _upd_cache["at"] < max_age:
        d = dict(_upd_cache["data"])
        d["age_s"] = int(now - _upd_cache["at"])
        return d
    pac, err1 = _lignes(["pacman", "-Qu"], 12)
    aur = []
    err2 = ""
    if shutil.which("yay"):
        aur, err2 = _lignes(["yay", "-Qua", "--aur"], 25) or ([], "")
    ok = pac is not None
    d = {
        "pacman": len(pac or []),
        "aur": len(aur or []),
        "total": len(pac or []) + len(aur or []),
        "ok": ok,
        "erreur": err1 or err2,
        "verifie": time.strftime("%H:%M"),
    }
    _upd_cache.update({"at": now, "data": d})
    d = dict(d)
    d["age_s"] = 0
    return d


def _tasks_read():
    try:
        with open(TASKS_FILE, "r", encoding="utf-8") as fh:
            d = json.load(fh)
        if isinstance(d, dict) and isinstance(d.get("items"), list):
            # Entrée corrompue (chaîne, nombre) : écartée, sinon toggle/
            # remove/done plantent sur it.get et coupent la connexion.
            d["items"] = [it for it in d["items"] if isinstance(it, dict)]
            return d
    except (OSError, ValueError):
        pass
    return {"items": []}


def _tasks_write(d):
    os.makedirs(STATE_DIR, exist_ok=True)
    tmp = TASKS_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(d, fh, ensure_ascii=False, indent=1)
    os.replace(tmp, TASKS_FILE)


def tasks(action="list", **kw):
    """Liste / ajoute / coche / supprime une tâche. Écriture atomique."""
    d = _tasks_read()
    items = d["items"]
    if action == "add":
        t = kw.get("text").strip() if isinstance(kw.get("text"), str) else ""
        if t:
            # Id unique même pour deux ajouts dans la même milliseconde
            # (toggle/remove visent par id : un doublon coche les deux).
            new_id = int(time.time() * 1000)
            for it in items:
                try:
                    new_id = max(new_id, int(it.get("id")) + 1)
                except (TypeError, ValueError):
                    pass
            items.append({"id": new_id, "text": t[:200],
                          "done": False, "at": time.strftime("%Y-%m-%d %H:%M")})
            _tasks_write(d)
    elif action == "toggle":
        for it in items:
            if str(it.get("id")) == str(kw.get("id")):
                it["done"] = not it.get("done")
                break
        _tasks_write(d)
    elif action == "remove":
        d["items"] = [it for it in items if str(it.get("id")) != str(kw.get("id"))]
        _tasks_write(d)
    elif action == "clear":
        d["items"] = [it for it in items if not it.get("done")]
        _tasks_write(d)
    items = d["items"]
    return {"items": items, "total": len(items),
            "done": len([i for i in items if i.get("done")])}


# ── Météo (open-meteo, sans clé) ────────────────────────────────────────────
WMO = {0: "ciel dégagé", 1: "plutôt dégagé", 2: "partiellement nuageux", 3: "couvert",
       45: "brouillard", 48: "brouillard givrant", 51: "bruine", 53: "bruine",
       55: "bruine dense", 61: "pluie faible", 63: "pluie", 65: "forte pluie",
       71: "neige faible", 73: "neige", 75: "forte neige", 80: "averses",
       81: "averses", 82: "fortes averses", 95: "orage", 96: "orage grêle",
       99: "orage violent"}
_wx_cache = {"at": 0.0, "city": None, "data": None}
_WX_TTL = 600.0


def _get_json(url, timeout=6):
    req = urllib.request.Request(url, headers={"User-Agent": "sasquatch-cc/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8"))


def weather(city=None):
    """{ok, city, temp, code, label, is_day, hourly, daily, lat, lon, age_s}.
    hourly = [{time, temp, code}] 3 jours, daily = [{date, code, min, max}].
    open-meteo, cache 10 min
    (60 s seulement après un échec : un hoquet réseau ne doit pas figer
    « indisponible » pendant 10 minutes)."""
    city = (city or "").strip() or "Lyon"
    with _refresh_lock:
        return _weather_locked(city)


def _weather_locked(city):
    now = time.time()
    c = _wx_cache
    ttl = _WX_TTL if (c["data"] or {}).get("ok") else 60.0
    if c["data"] and c["city"] == city and now - c["at"] < ttl:
        d = dict(c["data"])
        d["age_s"] = int(now - c["at"])
        return d
    try:
        g = _get_json("https://geocoding-api.open-meteo.com/v1/search?"
                      + urllib.parse.urlencode({"name": city, "count": 1, "language": "fr"}))
        hit = (g.get("results") or [{}])[0]
        lat, lon = hit.get("latitude"), hit.get("longitude")
        nom = hit.get("name") or city
        if lat is None:
            raise ValueError("ville introuvable")
        f = _get_json("https://api.open-meteo.com/v1/forecast?"
                      + urllib.parse.urlencode({"latitude": lat, "longitude": lon,
                                                "current": "temperature_2m,weather_code,is_day",
                                                "hourly": "temperature_2m,weather_code",
                                                "daily": "weather_code,temperature_2m_max,temperature_2m_min",
                                                "forecast_days": 3,
                                                "timezone": "auto"}))
        cur = f.get("current") or {}
        code = int(cur.get("weather_code") or 0)
        hourly = []
        h = f.get("hourly") or {}
        for t, tp, cd in zip(h.get("time") or [], h.get("temperature_2m") or [],
                             h.get("weather_code") or []):
            if isinstance(tp, (int, float)):
                hourly.append({"time": t, "temp": round(tp, 1),
                               "code": int(cd) if isinstance(cd, (int, float)) else code})
        daily = []
        dly = f.get("daily") or {}
        for dt, cd, mx, mn in zip(dly.get("time") or [], dly.get("weather_code") or [],
                                  dly.get("temperature_2m_max") or [],
                                  dly.get("temperature_2m_min") or []):
            daily.append({"date": dt,
                          "code": int(cd) if isinstance(cd, (int, float)) else code,
                          "max": round(mx) if isinstance(mx, (int, float)) else None,
                          "min": round(mn) if isinstance(mn, (int, float)) else None})
        data = {"ok": True, "city": nom, "temp": round(cur.get("temperature_2m") or 0),
                "code": code, "label": WMO.get(code, "—"),
                "is_day": cur.get("is_day") != 0,
                "hourly": hourly, "daily": daily,
                "lat": lat, "lon": lon}
    except Exception as exc:  # noqa: BLE001
        data = {"ok": False, "city": city, "erreur": repr(exc)[:120],
                "temp": None, "code": None, "label": "indisponible"}
    _wx_cache.update({"at": now, "city": city, "data": data})
    d = dict(data)
    d["age_s"] = 0
    return d
