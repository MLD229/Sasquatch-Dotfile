#!/usr/bin/env python3
"""sasquatch_guard — garde HTTP commune aux 4 serveurs locaux (stdlib only).

Utilisé par cc/server.py (8765), cc/sidebar/server.py (8778),
settings/settings.py (8770) et aiko/server.py (8791). Un seul fichier : la
logique de sécurité vit à UN endroit, testée une fois.

Ce que fait la garde, dans cet ordre, pour CHAQUE requête :
  1. cible de requête sane (commence par « / », pas « // », pas d'URL absolue) ;
  2. en-tête Host = 127.0.0.1:<port du serveur> ou localhost:<port>
     (bloque le DNS-rebinding : un nom étranger pointant vers 127.0.0.1 est
     refusé même en lecture) ;
  3. Origin, s'il est présent, doit être local (http(s)://127.0.0.1|localhost
     [:port]) ; « null » et tout le reste → 403. Exception explicite par route :
     origine d'extension navigateur (pont web du CC), toujours avec token ;
  4. sur les routes mutantes (tout POST) et sensibles : Sec-Fetch-Site
     cross-site OU same-site → 403 ;
  5. token par installation (en-tête X-Sasquatch-Token) sur ces mêmes routes.

Puis, pour les POST : corps borné, JSON objet obligatoire, 400 explicite sinon.

Token : ~/.local/state/sasquatch/token (0600, créé au premier lancement par le
premier serveur qui démarre, jamais dans le dépôt). Relu si le fichier change
(rotation sans redémarrer les autres serveurs).

CLI :
  python3 sasquatch_guard.py path                     # chemin du token
  python3 sasquatch_guard.py show                     # affiche le token
  python3 sasquatch_guard.py rotate                   # nouveau token
  python3 sasquatch_guard.py ext-config <dossier>     # écrit config.local.js
                                                      # pour l'extension navigateur
"""

import hmac
import json
import math
import os
import re
import secrets
import stat
import sys
import threading
import urllib.parse

TOKEN_HEADER = "X-Sasquatch-Token"
MAX_BODY = 1024 * 1024          # 1 Mio : aucun POST légitime n'approche
SOCKET_TIMEOUT = 30             # s — un client qui promet un corps et se tait
                                # ne bloque plus un thread indéfiniment
LOCAL_HOSTS = ("127.0.0.1", "localhost")
EXTENSION_SCHEMES = ("chrome-extension", "moz-extension")

_TOKEN_RE = re.compile(r"^[A-Za-z0-9_-]{32,128}$")
_CL_RE = re.compile(r"^[0-9]{1,12}$")
_CTL_RE = re.compile(r"[\x00-\x1f\x7f]")


def _log(msg):
    sys.stderr.write("[guard] %s\n" % msg)
    sys.stderr.flush()


# ═══════════════════════════════════════════════════════════════════════════
# Token par installation
# ═══════════════════════════════════════════════════════════════════════════

def state_dir():
    base = (os.environ.get("XDG_STATE_HOME")
            or os.path.join(os.path.expanduser("~"), ".local", "state"))
    return os.path.join(base, "sasquatch")


def token_path():
    return os.path.join(state_dir(), "token")


def _read_token_file(path):
    """Token valide, ou None (absent, symlink, mauvais propriétaire, format)."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    except OSError:
        return None
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            return None
        if st.st_mode & 0o077:
            try:
                os.fchmod(fd, 0o600)      # lisible par d'autres : on referme
            except OSError:
                return None
        data = os.read(fd, 256).decode("ascii", "ignore").strip()
    finally:
        os.close(fd)
    return data if _TOKEN_RE.match(data) else None


def _create_token_file(path):
    """Crée le token de façon atomique et sans course entre serveurs.

    Écrit un fichier temporaire 0600 (O_EXCL) puis os.link() vers le chemin
    final : link échoue si le fichier existe déjà → le perdant relit celui du
    gagnant. Retourne le token créé, ou None si quelqu'un l'a créé avant.
    """
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    token = secrets.token_urlsafe(32)
    tmp = "%s.%d.%s.tmp" % (path, os.getpid(), secrets.token_hex(4))
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        os.write(fd, (token + "\n").encode("ascii"))
        os.fsync(fd)
    finally:
        os.close(fd)
    try:
        os.link(tmp, path)
    except FileExistsError:
        token = None
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass
    return token


def load_token(create=False):
    """Lit le token ; le crée si absent et create=True. None si indisponible.

    Un fichier PRÉSENT mais invalide (corrompu, autre propriétaire, symlink)
    n'est jamais écrasé automatiquement : on échoue fermé (None) et on le dit.
    """
    path = token_path()
    tok = _read_token_file(path)
    if tok or not create:
        return tok
    if os.path.lexists(path):
        # Course au 1er lancement : le fichier vient d'apparaître entre la
        # lecture et ce test (un autre serveur l'a créé) → relire avant de
        # conclure à un token invalide.
        tok = _read_token_file(path)
        if tok:
            return tok
        _log("token illisible ou invalide (%s) — `sasquatch_guard.py rotate` "
             "pour le régénérer" % path)
        return None
    try:
        for _ in range(3):
            created = _create_token_file(path)
            if created:
                return created
            tok = _read_token_file(path)
            if tok:
                return tok
    except OSError as exc:
        _log("création du token impossible (%s) : %s" % (path, exc))
    return None


class _TokenCache:
    """Token en mémoire, relu si le fichier change (inode/mtime/chemin)."""

    def __init__(self):
        self._lock = threading.Lock()
        self._tok = None
        self._sig = None

    @staticmethod
    def _signature():
        path = token_path()
        try:
            st = os.stat(path)
            return (path, st.st_ino, st.st_mtime_ns)
        except OSError:
            return (path, None, None)

    def get(self, create=True):
        sig = self._signature()
        with self._lock:
            if self._tok and sig == self._sig:
                return self._tok
            tok = load_token(create=create)
            self._tok = tok
            self._sig = self._signature() if tok else None
            return tok


_cache = _TokenCache()


def current_token():
    """Token courant (créé au besoin) ou None si indisponible → fail closed."""
    return _cache.get(create=True)


def ensure_token():
    """À appeler dans main() de chaque serveur : crée le token au 1er lancement."""
    tok = current_token()
    if tok is None:
        _log("TOKEN INDISPONIBLE : toutes les routes mutantes/sensibles "
             "répondront 403 (voir %s)" % token_path())
    return tok


def token_ok(candidate):
    tok = current_token()
    if not tok or not isinstance(candidate, str) or not candidate:
        return False
    return hmac.compare_digest(candidate.encode("utf-8"), tok.encode("ascii"))


def client_headers(extra=None):
    """En-têtes pour un client Python local (ex. sidebar → CC)."""
    h = dict(extra or {})
    tok = load_token(create=False)
    if tok:
        h[TOKEN_HEADER] = tok
    return h


# ═══════════════════════════════════════════════════════════════════════════
# Rejets et validation d'entrées
# ═══════════════════════════════════════════════════════════════════════════

class Rejected(Exception):
    """Requête refusée : status HTTP + code machine + message lisible."""

    def __init__(self, status, code, message, close=False):
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message
        self.close = close


def bad(message, code="bad_input"):
    return Rejected(400, code, message)


def _typename(v):
    return type(v).__name__


def opt_str(body, key, default="", *, max_len=1024, strip=True,
            pattern=None, allow_ctl=False):
    """Chaîne optionnelle. Absent/None → default. Mal typé → 400.

    Jamais de .strip() sur autre chose qu'une chaîne : c'est ici que ça se joue.
    """
    v = body.get(key)
    if v is None:
        return default
    if not isinstance(v, str):
        raise bad("champ '%s' : chaîne attendue (reçu %s)" % (key, _typename(v)))
    if strip:
        v = v.strip()
    if len(v) > max_len:
        raise bad("champ '%s' trop long (max %d)" % (key, max_len))
    if not allow_ctl and _CTL_RE.search(v):
        raise bad("champ '%s' : caractères de contrôle interdits" % key)
    if pattern is not None and not re.fullmatch(pattern, v):
        raise bad("champ '%s' : format invalide" % key)
    return v


def req_str(body, key, **kw):
    v = opt_str(body, key, default=None, **kw)
    if not v:
        raise bad("champ '%s' requis" % key)
    return v


def opt_bool(body, key, default=False):
    v = body.get(key)
    if v is None:
        return default
    if not isinstance(v, bool):
        raise bad("champ '%s' : booléen attendu (reçu %s)" % (key, _typename(v)))
    return v


def opt_num(body, key, default=None, *, lo=None, hi=None):
    """Nombre fini (int/float, pas bool, pas NaN/Infinity), borné."""
    v = body.get(key)
    if v is None:
        return default
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        raise bad("champ '%s' : nombre attendu (reçu %s)" % (key, _typename(v)))
    if isinstance(v, float) and not math.isfinite(v):
        raise bad("champ '%s' : nombre fini attendu" % key)
    if (lo is not None and v < lo) or (hi is not None and v > hi):
        raise bad("champ '%s' hors bornes [%s, %s]" % (key, lo, hi))
    return v


def opt_id(body, key, default=None):
    """Identifiant : entier ou chaîne courte (jamais liste/objet)."""
    v = body.get(key)
    if v is None:
        return default
    if isinstance(v, bool):
        raise bad("champ '%s' : identifiant attendu" % key)
    if isinstance(v, int):
        return v
    if isinstance(v, str) and 0 < len(v) <= 64 and not _CTL_RE.search(v):
        return v
    raise bad("champ '%s' : identifiant attendu (entier ou chaîne courte)" % key)


# ═══════════════════════════════════════════════════════════════════════════
# Contrôles Host / Origin / Sec-Fetch-Site
# ═══════════════════════════════════════════════════════════════════════════

def host_ok(host_header, port):
    if not host_header:
        return False
    name, sep, p = host_header.strip().lower().rpartition(":")
    # len bornée avant int() : un port de 5000 chiffres levait ValueError
    # (limite int de Python) → 500 au lieu d'un 403 propre.
    if not sep or not p.isdigit() or len(p) > 5 or int(p) != port:
        return False
    return name in LOCAL_HOSTS


def origin_class(origin):
    """'local' | 'extension' | 'foreign' pour un en-tête Origin."""
    o = (origin or "").strip()
    if not o or o.lower() == "null":
        return "foreign"
    try:
        parts = urllib.parse.urlsplit(o)
        _ = parts.port                      # lève ValueError si port invalide
    except ValueError:
        return "foreign"
    if parts.username or parts.password or parts.path not in ("", "/") \
            or parts.query or parts.fragment:
        return "foreign"
    if parts.scheme in ("http", "https") and parts.hostname in LOCAL_HOSTS:
        return "local"
    if parts.scheme in EXTENSION_SCHEMES and parts.hostname:
        return "extension"
    return "foreign"


def read_json_body(handler, limit=MAX_BODY):
    """Corps JSON → dict, ou Rejected(400/413). Ne lit jamais plus que `limit`.

    Les erreurs de cadrage (Content-Length invalide/négatif/dupliqué,
    Transfer-Encoding) ferment la connexion : des octets non consommés
    désynchroniseraient le keep-alive HTTP/1.1.
    """
    h = handler.headers
    if h.get("Transfer-Encoding") is not None:
        raise Rejected(400, "bad_framing",
                       "Transfer-Encoding non supporté", close=True)
    cls = h.get_all("Content-Length")
    if not cls:
        return {}
    if len(cls) != 1 or not _CL_RE.match(cls[0].strip()):
        raise Rejected(400, "bad_content_length",
                       "Content-Length invalide", close=True)
    length = int(cls[0].strip())
    if length == 0:
        return {}
    if length > limit:
        raise Rejected(413, "body_too_large",
                       "corps trop gros (max %d octets)" % limit, close=True)
    try:
        raw = handler.rfile.read(length)
    except OSError:                         # timeout / client parti
        raise Rejected(400, "body_incomplete",
                       "corps incomplet (timeout)", close=True)
    if len(raw) != length:
        raise Rejected(400, "body_incomplete", "corps incomplet", close=True)
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, ValueError, RecursionError):
        raise bad("JSON invalide", "bad_json")
    if not isinstance(data, dict):
        raise bad("objet JSON attendu (reçu %s)" % _typename(data), "bad_json")
    return data


# ═══════════════════════════════════════════════════════════════════════════
# Mixin à placer AVANT BaseHTTPRequestHandler
# ═══════════════════════════════════════════════════════════════════════════

class GuardMixin:
    """Garde + lecture du corps + filet 500 JSON, pour un BaseHTTPRequestHandler.

    Le serveur définit route_get() / route_post() (ses anciens do_GET/do_POST,
    qui lisent `self.json_body` au lieu de parser le corps eux-mêmes) et
    déclare ses routes :

      SENSITIVE_GET          GET qui exigent le token (données privées)
      BODY_TOKEN_POST        POST dont le token peut venir du corps {"token"}
                             (pont web : l'extension l'envoie déjà ainsi)
      EXTENSION_ORIGIN_POST  POST qui acceptent une Origin d'extension navigateur
      MAX_BODY_BY_PATH       limites de corps par route (défaut : MAX_BODY)

    TOUT POST exige le token. Une route hors listes = GET libre.
    """

    SENSITIVE_GET = frozenset()
    BODY_TOKEN_POST = frozenset()
    EXTENSION_ORIGIN_POST = frozenset()
    MAX_BODY_BY_PATH = {}
    timeout = SOCKET_TIMEOUT
    json_body = None
    _response_started = False

    # -- cycle de requête ---------------------------------------------------
    def do_GET(self):
        self._guarded("GET")

    def do_POST(self):
        self._guarded("POST")

    def send_response(self, code, message=None):
        self._response_started = True
        super().send_response(code, message)

    def route_get(self):
        raise NotImplementedError

    def route_post(self):
        raise NotImplementedError

    # -- cœur ---------------------------------------------------------------
    def _guarded(self, method):
        self._response_started = False
        self.json_body = {}
        try:
            self._check(method)
            if method == "POST":
                self.route_post()
            else:
                self.route_get()
        except Rejected as exc:
            self._send_rejection(exc)
        except (BrokenPipeError, ConnectionResetError,
                ConnectionAbortedError, TimeoutError):
            self.close_connection = True
        except Exception as exc:                          # noqa: BLE001
            _log("erreur interne %s %s : %s: %s"
                 % (method, self.path[:80], type(exc).__name__, exc))
            if not self._response_started:
                self._send_rejection(Rejected(
                    500, "internal_error", "erreur interne du serveur",
                    close=True))
            else:
                self.close_connection = True

    def _check(self, method):
        target = self.path
        if not target.startswith("/") or target.startswith("//"):
            raise Rejected(400, "bad_target", "cible de requête invalide",
                           close=True)
        path = urllib.parse.urlsplit(target).path
        port = self.server.server_address[1]
        hdr = self.headers

        if not host_ok(hdr.get("Host"), port):
            raise Rejected(403, "bad_host", "Host non autorisé", close=True)

        origin = hdr.get("Origin")
        oclass = origin_class(origin) if origin is not None else None
        if oclass == "foreign":
            raise Rejected(403, "bad_origin", "Origin non autorisée",
                           close=True)
        if oclass == "extension" and not (
                method == "POST" and path in self.EXTENSION_ORIGIN_POST):
            raise Rejected(403, "bad_origin",
                           "Origin d'extension refusée sur cette route",
                           close=True)

        mutating = method == "POST"
        sensitive = mutating or path in self.SENSITIVE_GET

        if method == "GET":
            # Un GET n'a pas de corps ; s'il en annonce un, désynchro garantie.
            lengths = hdr.get_all("Content-Length") or []
            if (hdr.get("Transfer-Encoding") is not None
                    or len(lengths) > 1
                    or (lengths and lengths[0].strip() not in ("0", "00"))):
                raise Rejected(400, "bad_framing", "GET avec corps refusé",
                               close=True)

        if sensitive and oclass != "extension":
            site = (hdr.get("Sec-Fetch-Site") or "").strip().lower()
            if site in ("cross-site", "same-site"):
                raise Rejected(403, "cross_site",
                               "requête inter-sites refusée", close=True)

        deferred = False
        if sensitive:
            if current_token() is None:
                raise Rejected(403, "token_unavailable",
                               "token indisponible : route désactivée",
                               close=True)
            if not token_ok(hdr.get(TOKEN_HEADER)):
                if mutating and path in self.BODY_TOKEN_POST:
                    deferred = True      # vérifié après lecture du corps
                else:
                    code = ("missing_token" if hdr.get(TOKEN_HEADER) is None
                            else "bad_token")
                    raise Rejected(403, code, "token requis ou invalide",
                                   close=True)

        if mutating:
            limit = self.MAX_BODY_BY_PATH.get(path, MAX_BODY)
            self.json_body = read_json_body(self, limit)
            if deferred and not token_ok(self.json_body.get("token")):
                raise Rejected(403, "bad_token", "token requis ou invalide")

    def _send_rejection(self, exc):
        payload = {"ok": False, "error": exc.message, "code": exc.code}
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        try:
            self.send_response(exc.status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            if exc.close:
                self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
        except OSError:
            pass
        if exc.close:
            self.close_connection = True


# ═══════════════════════════════════════════════════════════════════════════
# CLI
# ═══════════════════════════════════════════════════════════════════════════

def _cli(argv):
    cmd = argv[1] if len(argv) > 1 else "path"
    if cmd == "path":
        print(token_path())
        return 0
    if cmd == "show":
        tok = load_token(create=True)
        if not tok:
            print("token indisponible", file=sys.stderr)
            return 1
        print(tok)
        return 0
    if cmd == "rotate":
        try:
            os.unlink(token_path())
        except FileNotFoundError:
            pass
        tok = load_token(create=True)
        if not tok:
            print("rotation impossible", file=sys.stderr)
            return 1
        print("nouveau token écrit dans %s (0600)" % token_path())
        print("→ relancer l'extension : ext-config <dossier>")
        return 0
    if cmd == "ext-config":
        if len(argv) < 3:
            print("usage: ext-config <dossier de l'extension>", file=sys.stderr)
            return 2
        tok = load_token(create=True)
        if not tok:
            print("token indisponible", file=sys.stderr)
            return 1
        dest = os.path.join(argv[2], "config.local.js")
        fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("// Généré par sasquatch_guard.py — NE PAS COMMITER.\n"
                    "self.SASQUATCH_BRIDGE_TOKEN = %s;\n" % json.dumps(tok))
        os.chmod(dest, 0o600)
        print("écrit : %s (0600) — recharger l'extension dans le navigateur"
              % dest)
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(_cli(sys.argv))
