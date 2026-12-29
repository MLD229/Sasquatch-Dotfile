#!/usr/bin/env python3
"""Routes /api/ : tout appel client doit viser une route qui existe.

Meme famille que le bug WidgetPage du 2026-12-29 (type non declare dans
le qmldir, invisible sans Quickshell) : un appel QML/script vers une
route renommee ou jamais ecrite echoue en silence (404 avale par le
callback), et une typo dans SENSITIVE_GET / BODY_TOKEN_POST desactive
la garde token de cette route sans aucun signal.

    python3 -m unittest discover -s tests -p 'test_routes.py' -v

Le serveur vise par un appel est deduit du port litteral de la ligne
(8765 cc, 8770 settings, 8778 sidebar, 8791 aiko), sinon du dossier
(aiko/, cc/sidebar/, settings/, reste = cc). Les appels construits
dynamiquement ("/api/" + variable) echappent a ce garde : aujourd'hui
il n'y en a aucun hors query string, verifie a la main le 2026-12-29.
"""
import os
import re
import unittest

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SERVERS = {
    "cc": "cc/server.py",
    "settings": "settings/settings.py",
    "sidebar": "cc/sidebar/server.py",
    "aiko": "aiko/server.py",
}
PORTS = {"8765": "cc", "8770": "settings", "8778": "sidebar",
         "8791": "aiko", "8780": "aiko"}
CLIENT_EXTS = {".qml", ".js", ".sh", ".py", ".html"}
SKIP_DIRS = {".git", "__pycache__", "_archive", "tests"}


def read(rel):
    with open(os.path.join(REPO, rel), encoding="utf-8",
              errors="replace") as f:
        return f.read()


def handled_routes(server):
    """Routes reellement servies : comparaisons `path ==` / `path in`."""
    txt = read(SERVERS[server])
    routes = set(re.findall(r'path == "(/api/[^"]+)"', txt))
    for bloc in re.findall(r'path in \(([^)]*)\)', txt):
        routes |= set(re.findall(r'"(/api/[^"]+)"', bloc))
    if server == "cc":
        # Route deleguee : cc/widgets_routes.py, montee par server.py.
        m = re.search(r'^PATH = "(/api/[^"]+)"',
                      read("cc/widgets_routes.py"), re.M)
        if m:
            routes.add(m.group(1))
    return routes


def guard_constants(server):
    """Constantes de garde par route declarees dans le serveur."""
    txt = read(SERVERS[server])
    found = {}
    for name in ("SENSITIVE_GET", "BODY_TOKEN_POST",
                 "EXTENSION_ORIGIN_POST", "_KNOWN_PATHS"):
        m = re.search(name + r' = frozenset\(\{([^}]*)\}\)', txt)
        if m:
            found[name] = set(re.findall(r'"(/api/[^"]+)"', m.group(1)))
    return found


def client_calls():
    """(fichier:ligne, serveur vise, route) pour chaque appel litteral."""
    server_files = set(SERVERS.values())
    calls = []
    for dirpath, dirnames, filenames in os.walk(REPO):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            if os.path.splitext(name)[1] not in CLIENT_EXTS:
                continue
            rel = os.path.relpath(os.path.join(dirpath, name), REPO)
            if rel in server_files:
                continue
            for lineno, line in enumerate(read(rel).splitlines(), 1):
                stripped = line.strip()
                if stripped.startswith(("//", "#", "*")):
                    continue
                for route in re.findall(r'/api/[A-Za-z0-9_./-]+', line):
                    route = route.rstrip(".")
                    port = re.search(r'127\.0\.0\.1:(\d+)', line)
                    if port and port.group(1) in PORTS:
                        server = PORTS[port.group(1)]
                    elif rel.startswith("aiko/"):
                        server = "aiko"
                    elif rel.startswith("cc/sidebar/"):
                        server = "sidebar"
                    elif rel.startswith("settings/"):
                        server = "settings"
                    else:
                        server = "cc"
                    calls.append(("%s:%d" % (rel, lineno), server, route))
    return calls


class RoutesTest(unittest.TestCase):
    def test_serveurs_trouves(self):
        # Si un compte tombe a 0, le garde ne garde plus rien.
        for server in SERVERS:
            self.assertGreaterEqual(len(handled_routes(server)), 5, server)
        self.assertGreaterEqual(len(client_calls()), 50)

    def test_appels_clients_vers_routes_existantes(self):
        handled = {s: handled_routes(s) for s in SERVERS}
        # Route finissant par / = prefixe + suffixe dynamique borne par
        # l'appelant (ex. media-ctl.sh : liste fermee toggle|next|prev|
        # stop) : on exige au moins une route reelle sous le prefixe.
        broken = ["%s -> %s %s" % (where, server, route)
                  for where, server, route in client_calls()
                  if route not in handled[server]
                  and not (route.endswith("/")
                           and any(h.startswith(route)
                                   for h in handled[server]))]
        self.assertEqual(broken, [],
                         "appels vers des routes inexistantes (404 "
                         "silencieux cote QML) :\n" + "\n".join(broken))

    def test_constantes_garde_sur_routes_existantes(self):
        # Une typo ici = garde token inactive sur la route visee.
        for server in SERVERS:
            handled = handled_routes(server)
            for name, routes in guard_constants(server).items():
                self.assertLessEqual(
                    routes, handled,
                    "%s.%s vise des routes inexistantes : %s"
                    % (server, name, sorted(routes - handled)))

    def test_known_paths_sidebar_complet(self):
        # _KNOWN_PATHS borne le compteur de requetes : une route oubliee
        # y est comptee « _autre », les tests d'integration la ratent.
        known = guard_constants("sidebar").get("_KNOWN_PATHS", set())
        self.assertEqual(known, handled_routes("sidebar"))


if __name__ == "__main__":
    unittest.main()
