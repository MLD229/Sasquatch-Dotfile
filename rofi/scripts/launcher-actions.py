#!/usr/bin/env python3
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Actions du launcher (modi script rofi « actions »)
#
#  Dans le combi du launcher, à côté des apps :
#    · taper reboot / poweroff / suspend / lock / logout
#      (ou redémarrer, éteindre, veille, verrouiller, déconnexion)
#      → l'action apparaît dans la liste, Entrée la lance ;
#      reboot, poweroff et logout demandent confirmation d'abord.
#    · taper un calcul (2+2, (3+4)*5, sqrt(16), 10%3, 2^10, pi*2)
#      puis Entrée → le résultat s'affiche en tête, Entrée le copie.
#    · taper > commande (ou $ commande) puis Entrée → proposition
#      d'exécution, Entrée exécute. Sans préfixe, une commande simple
#      dont le premier mot existe dans le PATH est aussi proposée,
#      jamais exécutée sans ce second Entrée explicite.
#
#  Aucun outil tiers : évaluateur maison (pas d'eval, pas de qalc,
#  pas de plugin rofi-calc), aucun polling, aucun process permanent.
#  Limite rofi : un modi script n'est appelé qu'à la sélection ou
#  sur entrée personnalisée (ROFI_RETV=2), jamais pendant la frappe
#  → pas de résultat en direct, c'est Entrée qui affiche le résultat.
#
#  SASQUATCH_LAUNCHER_DRYRUN=1 : n'exécute rien, affiche la commande
#  qui partirait (tests, vérification manuelle).
# ─────────────────────────────────────────────────────────────
import math
import os
import re
import shutil
import subprocess
import sys

DRYRUN = os.environ.get("SASQUATCH_LAUNCHER_DRYRUN") == "1"

# ── Évaluateur arithmétique (descente récursive, aucun eval) ─────
CONSTANTS = {"pi": math.pi, "e": math.e, "tau": math.tau}
FUNCTIONS = {
    "sqrt": math.sqrt, "sin": math.sin, "cos": math.cos, "tan": math.tan,
    "log": math.log10, "ln": math.log, "abs": abs,
    "round": lambda x: float(round(x)), "floor": lambda x: float(math.floor(x)),
    "ceil": lambda x: float(math.ceil(x)),
}
_TOKEN_RE = re.compile(
    r"\s*(?:(?P<num>\d+(?:[.,]\d*)?|[.,]\d+)|(?P<name>[a-zA-Z_]+)|(?P<op>[+\-*/%^()]))"
)


class CalcError(ValueError):
    pass


def _tokenize(expr):
    tokens, pos = [], 0
    while pos < len(expr):
        if expr[pos].isspace():
            pos += 1
            continue
        m = _TOKEN_RE.match(expr, pos)
        if not m:
            raise CalcError(f"caractère refusé : {expr[pos]!r}")
        pos = m.end()
        if m.group("num") is not None:
            tokens.append(("num", float(m.group("num").replace(",", "."))))
        elif m.group("name") is not None:
            tokens.append(("name", m.group("name").lower()))
        else:
            tokens.append(("op", m.group("op")))
    tokens.append(("end", None))
    return tokens


class _Parser:
    def __init__(self, tokens):
        self.tokens, self.i = tokens, 0

    def peek(self):
        return self.tokens[self.i]

    def next(self):
        tok = self.tokens[self.i]
        self.i += 1
        return tok

    def expect(self, op):
        if self.next() != ("op", op):
            raise CalcError(f"« {op} » attendu")

    def parse(self):
        value = self.expr()
        if self.peek()[0] != "end":
            raise CalcError("expression incomplète ou en trop")
        return value

    def expr(self):  # + -
        value = self.term()
        while self.peek() in (("op", "+"), ("op", "-")):
            op = self.next()[1]
            rhs = self.term()
            value = value + rhs if op == "+" else value - rhs
        return value

    def term(self):  # * / %
        value = self.factor()
        while self.peek() in (("op", "*"), ("op", "/"), ("op", "%")):
            op = self.next()[1]
            rhs = self.factor()
            if op == "*":
                value *= rhs
            elif rhs == 0:
                raise CalcError("division par zéro")
            elif op == "/":
                value /= rhs
            else:
                value %= rhs
        return value

    def factor(self):  # ^ associatif à droite, unaire
        if self.peek() == ("op", "-"):
            self.next()
            return -self.factor()
        if self.peek() == ("op", "+"):
            self.next()
            return self.factor()
        base = self.atom()
        if self.peek() == ("op", "^"):
            self.next()
            exp = self.factor()
            if abs(exp) > 1000 or (base != 0 and abs(exp * math.log10(abs(base))) > 300):
                raise CalcError("exposant trop grand")
            try:
                return base ** exp
            except (OverflowError, ZeroDivisionError) as exc:
                raise CalcError(str(exc)) from exc
        return base

    def atom(self):
        kind, val = self.next()
        if kind == "num":
            return val
        if (kind, val) == ("op", "("):
            value = self.expr()
            self.expect(")")
            return value
        if kind == "name":
            if val in CONSTANTS:
                return CONSTANTS[val]
            if val in FUNCTIONS:
                self.expect("(")
                arg = self.expr()
                self.expect(")")
                try:
                    return float(FUNCTIONS[val](arg))
                except (ValueError, OverflowError) as exc:
                    raise CalcError(str(exc)) from exc
            raise CalcError(f"nom inconnu : {val}")
        raise CalcError("nombre ou parenthèse attendu")


def evaluate(expr):
    """Évalue une expression arithmétique sûre. Lève CalcError sinon."""
    if not expr or len(expr) > 200:
        raise CalcError("expression vide ou trop longue")
    value = _Parser(_tokenize(expr)).parse()
    if not math.isfinite(value):
        raise CalcError("résultat non fini")
    return value


def format_result(value):
    if value == int(value) and abs(value) < 1e15:
        return str(int(value))
    return f"{value:.10g}"


def looks_like_calc(text):
    """Vrai si le texte est une expression, pas un nom d'app/commande.

    Exige un opérateur ou une fonction : « 42 » seul reste une recherche
    d'app, « firefox » aussi. Un nom inconnu (pizza, sincère) échoue à
    l'évaluation et ne produit aucun résultat.
    """
    t = text.strip()
    if not t or not re.search(r"[0-9]", t) and not re.search(
            r"\b(pi|tau|e|sqrt|sin|cos|tan|log|ln|abs|round|floor|ceil)\b", t, re.I):
        return False
    if not re.search(r"[+\-*/%^()]|\b(sqrt|sin|cos|tan|log|ln|abs|round|floor|ceil)\s*\(", t, re.I):
        return False
    try:
        evaluate(t)
    except CalcError:
        return False
    return True


# ── Actions système ──────────────────────────────────────────────
# id → (libellé, icône, mots-clés de filtrage, confirmation requise)
ACTIONS = {
    "reboot":   ("󰜉  Redémarrer (reboot)", "system-reboot",
                 "reboot redémarrer redemarrer restart", True),
    "poweroff": ("󰐥  Éteindre (poweroff)", "system-shutdown",
                 "poweroff shutdown éteindre eteindre arrêter arreter", True),
    "suspend":  ("󰤄  Veille (suspend)", "system-suspend",
                 "suspend veille sleep", False),
    "lock":     ("󰌾  Verrouiller (lock)", "system-lock-screen",
                 "lock verrouiller serrure", False),
    "logout":   ("󰍃  Déconnexion (logout)", "system-log-out",
                 "logout déconnexion deconnexion quitter session", True),
    "update":   ("󰚰  Mettre à jour Sasquatch (update)", "system-software-update",
                 "update mise à jour maj sasquatch", True),
}
ALIASES = {
    "reboot": "reboot", "redémarrer": "reboot", "redemarrer": "reboot",
    "restart": "reboot",
    "poweroff": "poweroff", "shutdown": "poweroff", "éteindre": "poweroff",
    "eteindre": "poweroff",
    "suspend": "suspend", "veille": "suspend", "sleep": "suspend",
    "lock": "lock", "verrouiller": "lock",
    "logout": "logout", "déconnexion": "logout", "deconnexion": "logout",
    "update": "update", "maj": "update",
}


def _session_id():
    session = os.environ.get("XDG_SESSION_ID", "")
    if not session:
        try:
            session = subprocess.run(
                ["loginctl", "show-user", os.environ.get("USER", ""),
                 "-p", "Display", "--value"],
                capture_output=True, text=True, timeout=3).stdout.strip()
        except (OSError, subprocess.TimeoutExpired):
            session = ""
    return session


def action_command(action):
    """Commande réelle d'une action, même logique que powermenu.sh."""
    if action == "reboot":
        return ["dbus-send", "--system", "--print-reply",
                "--dest=org.freedesktop.login1", "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager.Reboot", "boolean:false"]
    if action == "poweroff":
        return ["dbus-send", "--system", "--print-reply",
                "--dest=org.freedesktop.login1", "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager.PowerOff", "boolean:false"]
    if action == "suspend":
        return ["systemctl", "suspend"]
    if action == "lock":
        session = _session_id()
        return ["loginctl", "lock-session"] + ([session] if session else [])
    if action == "logout":
        session = _session_id()
        # Sans session résolue, ne pas deviner : terminate-user tuerait
        # aussi les sessions TTY/SSH du même compte (cf. powermenu.sh).
        return ["loginctl", "terminate-session", session] if session else None
    if action == "update":
        script = os.path.expanduser("~/.config/scripts/update.sh")
        return ["kitty", "-e", "bash", "-c",
                f"{script}; echo; read -p 'Entrée pour fermer…'"]
    return None


def run_command(argv):
    if DRYRUN:
        print("DRYRUN exec:", " ".join(argv))
        return 0
    if argv and argv[0] == "kitty":  # update : long, détaché, jamais tué à 10 s
        subprocess.Popen(argv, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         stdin=subprocess.DEVNULL, start_new_session=True)
        return 0
    try:
        rc = subprocess.run(argv, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=10).returncode
    except (OSError, subprocess.TimeoutExpired):
        rc = 1
    if rc != 0 and shutil.which("notify-send"):
        subprocess.run(["notify-send", "-a", "Launcher", "Action échouée",
                        " ".join(argv[:2])], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, check=False)
    return rc


def run_shell(command):
    if DRYRUN:
        print("DRYRUN shell:", command)
        return 0
    # Détaché du launcher : la commande survit à la fermeture de rofi.
    subprocess.Popen(["sh", "-c", command], stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL,
                     start_new_session=True)
    return 0


def copy_text(text):
    if DRYRUN:
        print("DRYRUN copy:", text)
        return 0
    if shutil.which("wl-copy"):
        subprocess.run(["wl-copy"], input=text.encode(), check=False)
    return 0


# ── Protocole modi script rofi ───────────────────────────────────
def entry(label, info, icon=None, meta=None):
    parts = [label + "\0info\x1f" + info]
    if icon:
        parts.append("icon\x1f" + icon)
    if meta:
        parts.append("meta\x1f" + meta)
    print("\x1f".join(parts))


def list_actions():
    print("\0prompt\x1fApps")
    for action, (label, icon, keywords, _confirm) in ACTIONS.items():
        entry(label, f"action:{action}", icon=icon, meta=keywords)


def confirm_or_run(action):
    label, icon, _kw, needs_confirm = ACTIONS[action]
    if not needs_confirm:
        argv = action_command(action)
        return run_command(argv) if argv else 1
    print("\0prompt\x1fConfirmer ?")
    entry(f"✓  Confirmer : {label.split('  ', 1)[-1]}",
          f"confirm:{action}", icon=icon, meta="oui confirmer")
    entry("✗  Annuler", "cancel", meta="non annuler")
    return 0


def parse_custom(text):
    """Entrée personnalisée tapée puis Entrée → proposition en tête."""
    t = text.strip()
    if not t or "\n" in t:
        return 0
    if t.lower() in ALIASES:
        return confirm_or_run(ALIASES[t.lower()])
    if looks_like_calc(t):
        result = format_result(evaluate(t))
        print("\0prompt\x1fRésultat")
        entry(f"{t} = {result}", f"copy:{result}", icon="accessories-calculator",
              meta="copier résultat")
        return 0
    # Shell libre : préfixe explicite, ou commande simple connue du PATH
    # sans métacaractère. Dans les deux cas, rien ne part sans le second
    # Entrée sur la proposition affichée.
    if t[0] in ">$":
        command = t[1:].strip()
        if command:
            print("\0prompt\x1fExécuter ?")
            entry(f"▶  Exécuter : {command}", f"shell:{command}",
                  icon="utilities-terminal", meta="exécuter commande")
        return 0
    first = t.split()[0]
    if re.fullmatch(r"[\w@%+=:,./ -]+", t) and shutil.which(first):
        print("\0prompt\x1fExécuter ?")
        entry(f"▶  Exécuter : {t}", f"shell:{t}",
              icon="utilities-terminal", meta="exécuter commande")
        return 0
    print("\0message\x1fNi calcul ni commande connue — préfixe > pour du shell libre")
    return 0


def handle_selection(info):
    kind, _, value = info.partition(":")
    if kind == "action" and value in ACTIONS:
        return confirm_or_run(value)
    if kind == "confirm" and value in ACTIONS:
        argv = action_command(value)
        return run_command(argv) if argv else 1
    if kind == "copy":
        return copy_text(value)
    if kind == "shell" and value:
        return run_shell(value)
    return 0  # cancel et inconnu : ne rien faire


def main(argv):
    retv = os.environ.get("ROFI_RETV", "0")
    if retv == "1":  # sélection d'une entrée de la liste
        return handle_selection(os.environ.get("ROFI_INFO", ""))
    if retv == "2":  # texte tapé, Entrée sans sélection
        return parse_custom(argv[1] if len(argv) > 1 else "")
    list_actions()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
