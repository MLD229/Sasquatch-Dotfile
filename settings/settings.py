#!/usr/bin/env python3
"""Sasquatch Settings - backend HTTP (stdlib only, 127.0.0.1:8770).

Panneau de configuration du dotfile (Super+I) : veille (hypridle), palette,
horloge (hyprlock), raccourcis clavier (hypr/keybinds-user.lua) et
options du CC. Lit/écrit ~/.config/settings/settings.json (symlinké vers
settings/settings.json du repo) et ne modifie QUE la section concernée.

Conventions (identiques au CC) :
  - réponses JSON avec Content-Length (keep-alive HTTP/1.1)
  - 404 avec Content-Length: 0 (sinon le client QML bloque)
  - jamais d'écriture de settings.json pendant un GET
"""

import hashlib
import json
import os
import re
import signal
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = "127.0.0.1"
PORT = 8770

HOME = os.path.expanduser("~")
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _load_guard():
    """Charge cc/sasquatch_guard.py (garde partagée) sans toucher à sys.path.
    Introuvable → le serveur NE démarre PAS (jamais de repli ouvert)."""
    import sys
    if "sasquatch_guard" in sys.modules:
        return sys.modules["sasquatch_guard"]
    import importlib.util
    real = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
    for base in (os.path.join(REPO, "cc"), os.path.join(real, "cc"),
                 os.path.join(HOME, ".config", "cc")):
        path = os.path.join(base, "sasquatch_guard.py")
        if os.path.isfile(path):
            spec = importlib.util.spec_from_file_location("sasquatch_guard", path)
            mod = importlib.util.module_from_spec(spec)
            sys.modules["sasquatch_guard"] = mod
            spec.loader.exec_module(mod)
            return mod
    sys.exit("[settings] cc/sasquatch_guard.py introuvable — refus de démarrer "
             "sans garde (voir le chantier sécurité)")


guard = _load_guard()

# Chemins live (~/.config/* est symlinké vers le repo). realpath() protège
# contre les symlinks de FICHIER : on écrit toujours la cible réelle.
SETTINGS_JSON = os.path.realpath(
    os.path.join(HOME, ".config", "settings", "settings.json"))
HYPRIDLE_CONF = os.path.realpath(
    os.path.join(HOME, ".config", "hypr", "hypridle.conf"))
KEYBINDS_USER_LUA = os.path.realpath(
    os.path.join(REPO, "hypr", "keybinds-user.lua"))
APPLY_LANG = os.path.join(REPO, "scripts", "apply-lang.sh")

# ── Barre verticale Quickshell (cc/bar) ────────────────────────────────────
# Source unique des options de la barre : cc/bar/bar.json. Le panneau ne
# duplique RIEN dans settings.json ; il lit ce fichier et délègue toute
# écriture à barjson.py --set (garde-fou : bornes par clé, écriture atomique,
# ordre et indentation du fichier préservés).
BAR_JSON = os.path.realpath(os.path.join(HOME, ".config", "cc", "bar", "bar.json"))
BAR_WRITER = os.path.join(REPO, "cc", "bar", "barjson.py")
# Chemin de clé exposé par le panneau -> libellé du contrôle (documentation)
BAR_KEYS = {
    "bar.position": "position",
    "bar.width": "width",
    "bar.blur": "blur",
    "bar.persistentWorkspaces": "persistentWorkspaces",
    "appearance.blockAlpha": "blockAlpha",
    "appearance.hoverAlpha": "hoverAlpha",
    "appearance.cardAlpha": "cardAlpha",
    "runningApps.maxVisible": "maxVisible",
}
# Positions réellement honorées par la barre (cc/bar/shell.qml) : l'écriture
# est refusée en dehors de ce choix, même si barjson.py a la même table.
BAR_POSITIONS = ("left", "top", "right")

# Lectures (symlinks de dossier : équivalents repo/live).
PALETTE_QML = os.path.join(HOME, ".config", "cc", "qml", "Palette.qml")
THEME_APPLY = os.path.join(HOME, ".config", "scripts", "theme-apply.sh")

# ── Source unique Hyprland (raccourcis + défauts système du panneau) ───────
# hypr/hyprland.lua est la config vivante (Hyprland >= 0.57) : le panneau la
# PARSE (Python stdlib, sans exécuter le Lua) pour les raccourcis et pour les
# défauts gaps/rounding/animations. Les anciens hypr/keybinds.conf et
# hypr/conf.d/*.conf ne sont plus lus ici (conservés dans le repo comme
# référence historique, à archiver séparément si Moha le décide).
HYPRLAND_LUA = os.path.join(REPO, "hypr", "hyprland.lua")

# ---------------------------------------------------------------------------
# Palette (qml/Palette.qml régénéré par theme-apply.py)
# Format : `    readonly property color bg: "#1e1e2e"` (une ligne par propriété)
# ---------------------------------------------------------------------------
PALETTE_DEFAULTS = {
    "bg": "#1e1e2e", "bgSolid": "#181825", "card": "#181825", "cardSolid": "#181825",
    "text": "#cdd6f4", "textDim": "#a6adc8", "accent": "#89b4fa", "accent2": "#94e2d5",
    "overlay": "#000000", "good": "#a6e3a1", "warn": "#f9e2af", "hot": "#f38ba8",
}

# ARGB 8-hex accepté (Palette.qml contient overlay "#99021933", accent2 "#443d39a6")
_RE_PALETTE = re.compile(r'readonly property color (\w+): "?(#[0-9a-fA-F]{6,8})"?')

# ---------------------------------------------------------------------------
# Keybinds (hypr/hyprland.lua)
# ---------------------------------------------------------------------------
# Types exposés par l'API (héritage hyprlang, le front QML en dépend) et leur
# équivalent en flags Lua hl.bind(..., { locked/repeating/release/mouse }).
_BIND_TYPES = ("bind", "bindl", "binde", "bindel", "bindr", "bindm")

# Migration des ids d'override antérieurs au chantier Lua (2026-12-13).
# Avant : id = md5(ligne de hypr/keybinds.conf strippée)[:8], et les
# surcharges de settings.json["keybinds"] sont indexées par cet id.
# Après : id = md5("type|mods|key|dispatcher|arg")[:8] calculé sur le bind
# parsé depuis hyprland.lua (voir _parse_keybinds_text).
# Cette table traduit chaque ancien id vers le COMBO (type, mods, key) du
# bind correspondant dans hyprland.lua, pour qu'aucune surcharge existante
# ne soit perdue silencieusement : la résolution se fait à la lecture
# (_resolve_overrides, aucun GET n'écrit settings.json) et la migration est
# matérialisée dans settings.json au prochain POST /api/keybinds.
# Table générée le 2026-12-13 en appariant les 66 binds de keybinds.conf
# (état commité b1b1172) aux 66 binds parsés de hyprland.lua par combo
# (key insensible à la casse : SUPER_L conf -> Super_L Lua). À retirer le
# jour où plus aucun settings.json antérieur ne circule.
_LEGACY_KEYBIND_IDS = {
    "dcbb9bc9": ("bind", "SUPER", "t"),  # bind SUPER t -> exec, kitty
    "6e0c52e0": ("bind", "SUPER", "b"),  # bind SUPER b -> exec, ~/.config/scripts/bluetooth-manager.sh
    "a53fc9c9": ("bind", "SUPER", "e"),  # bind SUPER e -> exec, dolphin
    "c29086ae": ("bind", "SUPER", "o"),  # bind SUPER o -> exec, code
    "40c6e85f": ("bind", "SUPER", "y"),  # bind SUPER y -> exec, ~/.config/wp/wp.sh
    "72a29008": ("bind", "SUPER", "p"),  # bind SUPER p -> exec, ~/.config/pl/pl.sh
    "bd299f66": ("bind", "SUPER", "w"),  # bind SUPER w -> exec, brave --load-extension=~/.config/cc/browser-bridge
    "104fabc3": ("bind", "SUPER", "H"),  # bind SUPER H -> exec, ~/.config/scripts/obsidian-toggle.sh
    "b195247d": ("bind", "SUPER", "S"),  # bind SUPER S -> exec, ~/.config/subpage/subpage.sh
    "9f82c0b8": ("bind", "SUPER ALT", "S"),  # bind SUPER ALT S -> exec, ~/.config/subpage/send.sh
    "14ce0e28": ("bindr", "SUPER", "Super_L"),  # bindr SUPER Super_L -> exec, pkill rofi || ~/.config/rofi/scripts/launcher.sh
    "5278201e": ("bind", "SUPER", "comma"),  # bind SUPER comma -> exec, pkill rofi || ~/.config/scripts/keybinds-reminder.sh
    "77d97f4d": ("bind", "SUPER", "L"),  # bind SUPER L -> exec, hyprlock
    "93cca721": ("bind", "SUPER", "Q"),  # bind SUPER Q -> killactive
    "889a25e1": ("bind", "SUPER SHIFT", "M"),  # bind SUPER SHIFT M -> exit
    "93fb2355": ("bind", "SUPER", "Escape"),  # bind SUPER Escape -> exec, ~/.config/rofi/scripts/powermenu.sh
    "29954d2f": ("bind", "SUPER", "F"),  # bind SUPER F -> fullscreen
    "d295397b": ("bind", "SUPER", "V"),  # bind SUPER V -> exec, ~/.config/scripts/clipboard.sh
    "506e5742": ("bind", "SUPER SHIFT", "V"),  # bind SUPER SHIFT V -> togglefloating
    "7e441dcd": ("bind", "SUPER SHIFT", "P"),  # bind SUPER SHIFT P -> pseudo
    "38e522f4": ("bind", "SUPER", "R"),  # bind SUPER R -> layoutmsg, togglesplit
    "12f79d50": ("bind", "SUPER", "J"),  # bind SUPER J -> exec, ~/.config/cc/bar/bar.sh
    "58aaaaf4": ("bind", "SUPER", "U"),  # bind SUPER U -> exec, ~/.config/scripts/calc.sh
    "66336515": ("bind", "SUPER", "Z"),  # bind SUPER Z -> movefocus, up
    "e8f3e2fa": ("bind", "SUPER", "D"),  # bind SUPER D -> fullscreen, 1
    "e80694b6": ("bind", "SUPER SHIFT", "Z"),  # bind SUPER SHIFT Z -> movewindow, up
    "13a83980": ("bind", "SUPER SHIFT", "S"),  # bind SUPER SHIFT S -> movewindow, down
    "8be19f80": ("bind", "SUPER SHIFT", "Q"),  # bind SUPER SHIFT Q -> movewindow, left
    "3270954c": ("bind", "SUPER SHIFT", "D"),  # bind SUPER SHIFT D -> movewindow, right
    "9daf308e": ("bind", "SUPER", "ampersand"),  # bind SUPER ampersand -> workspace, 1
    "16da3209": ("bind", "SUPER", "eacute"),  # bind SUPER eacute -> workspace, 2
    "239f919e": ("bind", "SUPER", "quotedbl"),  # bind SUPER quotedbl -> workspace, 3
    "0f954353": ("bind", "SUPER", "apostrophe"),  # bind SUPER apostrophe -> workspace, 4
    "1aa9c9e7": ("bind", "SUPER", "parenleft"),  # bind SUPER parenleft -> workspace, 5
    "5c5b74b4": ("bind", "SUPER SHIFT", "ampersand"),  # bind SUPER SHIFT ampersand -> movetoworkspace, 1
    "dc5a8064": ("bind", "SUPER SHIFT", "eacute"),  # bind SUPER SHIFT eacute -> movetoworkspace, 2
    "84cb04b9": ("bind", "SUPER SHIFT", "quotedbl"),  # bind SUPER SHIFT quotedbl -> movetoworkspace, 3
    "d70752cf": ("bind", "SUPER SHIFT", "apostrophe"),  # bind SUPER SHIFT apostrophe -> movetoworkspace, 4
    "ffd45337": ("bind", "SUPER SHIFT", "parenleft"),  # bind SUPER SHIFT parenleft -> movetoworkspace, 5
    "af4889eb": ("bind", "SUPER", "Left"),  # bind SUPER Left -> lua, ws_clamp(-1)
    "04791eff": ("bind", "SUPER", "Right"),  # bind SUPER Right -> lua, ws_clamp(1)
    "abc06456": ("bind", "SUPER SHIFT", "Left"),  # bind SUPER SHIFT Left -> lua, win_clamp(-1)
    "6e6b6ffd": ("bind", "SUPER SHIFT", "Right"),  # bind SUPER SHIFT Right -> lua, win_clamp(1)
    "6f714054": ("bind", "SUPER", "mouse_down"),  # bind SUPER mouse_down -> lua, ws_clamp(1)
    "5f8ebb77": ("bind", "SUPER", "mouse_up"),  # bind SUPER mouse_up -> lua, ws_clamp(-1)
    "d271f5b8": ("binde", "SUPER CTRL", "D"),  # binde SUPER CTRL D -> resizeactive, 30 0
    "d2f9b7da": ("binde", "SUPER CTRL", "Q"),  # binde SUPER CTRL Q -> resizeactive, -30 0
    "fcef568a": ("binde", "SUPER CTRL", "Z"),  # binde SUPER CTRL Z -> resizeactive, 0 -30
    "49af8b47": ("binde", "SUPER CTRL", "S"),  # binde SUPER CTRL S -> resizeactive, 0 30
    "634f738a": ("bindel", "", "XF86AudioRaiseVolume"),  # bindel  XF86AudioRaiseVolume -> exec, ~/.config/scripts/volume.sh up
    "7dc65568": ("bindel", "", "XF86AudioLowerVolume"),  # bindel  XF86AudioLowerVolume -> exec, ~/.config/scripts/volume.sh down
    "71c14cae": ("bindl", "", "XF86AudioMute"),  # bindl  XF86AudioMute -> exec, ~/.config/scripts/volume.sh mute
    "12a85aa0": ("bindl", "", "XF86AudioPlay"),  # bindl  XF86AudioPlay -> exec, ~/.config/hypr/scripts/media-ctl.sh toggle
    "dd6f0a20": ("bindl", "", "XF86AudioNext"),  # bindl  XF86AudioNext -> exec, ~/.config/hypr/scripts/media-ctl.sh next
    "9c3868c5": ("bindl", "", "XF86AudioPrev"),  # bindl  XF86AudioPrev -> exec, ~/.config/hypr/scripts/media-ctl.sh prev
    "a53cc123": ("bindel", "", "XF86MonBrightnessUp"),  # bindel  XF86MonBrightnessUp -> exec, ~/.config/scripts/brightness.sh up
    "8f893ede": ("bindel", "", "XF86MonBrightnessDown"),  # bindel  XF86MonBrightnessDown -> exec, ~/.config/scripts/brightness.sh down
    "0081acb6": ("bind", "", "Print"),  # bind  Print -> exec, ~/.config/scripts/screenshot.sh full
    "22e57c3d": ("bind", "SUPER", "Print"),  # bind SUPER Print -> exec, ~/.config/scripts/screenshot.sh area
    "2bef37da": ("bind", "SUPER", "G"),  # bind SUPER G -> exec, ~/.config/cc/cc.sh
    "3fa77026": ("bind", "SUPER", "X"),  # bind SUPER X -> exec, ~/.config/scripts/showdesktop.sh
    "d1465909": ("bind", "SUPER", "C"),  # bind SUPER C -> exec, ~/.config/cc/sidebar/sidebar.sh
    "029ecbde": ("bindm", "SUPER", "mouse:272"),  # bindm SUPER mouse:272 -> movewindow
    "94b394e3": ("bindm", "SUPER", "mouse:273"),  # bindm SUPER mouse:273 -> resizewindow
    "b1fb4e63": ("bind", "SUPER", "I"),  # bind SUPER I -> exec, ~/.config/settings/settings.sh
    "5409a639": ("bind", "SUPER", "N"),  # bind SUPER N -> exec, ~/.config/aiko/aiko.sh
}

# ---------------------------------------------------------------------------
# hyprlang → Lua (Hyprland >= 0.57 : plus de hyprlang, dispatchers hl.dsp.*)
# ---------------------------------------------------------------------------
# Le panneau laisse taper la commande en syntaxe historique (« exec, kitty »).
# Elle est TRADUITE ici : keybinds-user.lua ne contient que du Lua.
_BIND_FLAGS = {
    "bind": "",
    "bindr": "release = true",
    "bindm": "mouse = true",
    "bindl": "locked = true",
    "binde": "repeating = true",
    "bindel": "locked = true, repeating = true",
}
_DIRECTIONS = {"l": "left", "r": "right", "u": "up", "d": "down",
               "left": "left", "right": "right", "up": "up", "down": "down"}


def _lua_str(s):
    """Chaîne Lua échappée (guillemets doubles)."""
    return '"%s"' % str(s).replace("\\", "\\\\").replace('"', '\\"')


def _lua_dispatcher(dispatcher, arg):
    """« dispatcher, arg » hyprlang → expression Lua hl.dsp.*.

    None = aucun équivalent connu : l'appelant écrit la ligne en COMMENTAIRE
    (rien ne casse, l'utilisateur voit ce qu'il doit adapter à la main)."""
    d = re.sub(r"\s+", " ", (dispatcher or "")).strip().lower()
    a = re.sub(r"\s+", " ", (arg or "")).strip()

    if d == "lua":
        # Bind Lua local non traduisible (ws_clamp/win_clamp de hyprland.lua :
        # fonctions locales, inaccessibles depuis keybinds-user.lua).
        # None -> ligne commentée à la génération, SANS hl.unbind : le bind
        # d'origine reste actif, rien ne casse.
        return None
    if d == "exec":
        return "hl.dsp.exec_cmd(%s)" % _lua_str(a)
    if d in ("killactive", "closewindow"):
        return "hl.dsp.window.close()"
    if d == "exit":
        return "hl.dsp.exit()"
    if d == "workspace":
        return "hl.dsp.focus({ workspace = %s })" % _lua_str(a or "1")
    if d in ("movetoworkspace", "movetoworkspacesilent"):
        ws = a.split(",")[0].strip() or "1"
        # « silent » (pas de hyprlang) = follow = false : l'écran ne suit pas.
        follow = "false" if d.endswith("silent") else "true"
        return "hl.dsp.window.move({ workspace = %s, follow = %s })" % (_lua_str(ws), follow)
    if d == "togglespecialworkspace":
        return "hl.dsp.workspace.toggle_special(%s)" % _lua_str(a)
    if d in ("movewindow", "movefocus"):
        if not a:
            # « movewindow » sans direction = drag à la souris (bindm,
            # hl.dsp.window.drag() dans hyprland.lua). movefocus sans
            # direction n'a pas d'équivalent : commentaire à la génération.
            return "hl.dsp.window.drag()" if d == "movewindow" else None
        target = "hl.dsp.window.move" if d == "movewindow" else "hl.dsp.focus"
        return "%s({ direction = %s })" % (target, _lua_str(_DIRECTIONS.get(a, a)))
    if d in ("resizeactive", "resizewindow"):
        parts = a.split()
        try:
            x, y = int(parts[0]), int(parts[1])
        except (IndexError, ValueError):
            return "hl.dsp.window.resize()"          # resize à la souris (bindm)
        return "hl.dsp.window.resize({ x = %d, y = %d })" % (x, y)
    if d == "fullscreen":
        if a in ("1", "maximize", "maximized"):
            return 'hl.dsp.window.fullscreen({ action = "toggle", mode = "maximized" })'
        return 'hl.dsp.window.fullscreen({ action = "toggle" })'
    if d == "togglefloating":
        return 'hl.dsp.window.float({ action = "toggle" })'
    if d == "pseudo":
        return "hl.dsp.window.pseudo()"
    if d == "layoutmsg":
        return "hl.dsp.layout(%s)" % _lua_str(a or "togglesplit")
    if d == "alterzorder":
        # Équivalent bien présent en 0.57 : hl.dsp.window.alter_zorder({mode}).
        return "hl.dsp.window.alter_zorder({ mode = %s })" % _lua_str(a or "top")
    return None


def _lua_dispatcher_from_command(command):
    d, _, a = (command or "").partition(",")
    return _lua_dispatcher(d, a)


# ---------------------------------------------------------------------------
# Parsing Lua léger (stdlib, SANS exécution) — hyprland.lua -> API panneau
# ---------------------------------------------------------------------------
# On ne parse que les formes réellement utilisées par le dotfile :
#   local mod = "SUPER" ; local ws_keys = { "ampersand", ... }
#   hl.bind(mod .. " + t", hl.dsp.exec_cmd("kitty"))
#   hl.bind("XF86AudioMute", hl.dsp.exec_cmd("..."), { locked = true })
#   for i, key in ipairs(ws_keys) do hl.bind(...) end   (dépliée)
#   hl.config({ general = { gaps_in = 5, ... }, ... })  (défauts système)
# Tout le reste (hl.env, hl.window_rule, hl.animation, fonctions locales…)
# est ignoré. Les scanners ci-dessous respectent les chaînes Lua : un
# « -- », une virgule ou une parenthèse DANS une chaîne ne compte pas.

def _lua_scan_string(text, i):
    """Index juste après la chaîne Lua commençant en i (guillemet simple/double)."""
    quote = text[i]
    i += 1
    while i < len(text):
        if text[i] == "\\":
            i += 2
            continue
        if text[i] == quote:
            return i + 1
        i += 1
    return len(text)


def _strip_lua_comment(line):
    """Retire un commentaire -- de fin de ligne (hors chaînes)."""
    i = 0
    while i < len(line):
        if line[i] in "\"'":
            i = _lua_scan_string(line, i)
            continue
        if line.startswith("--", i):
            return line[:i].rstrip()
        i += 1
    return line


def _collapse_ws_outside_strings(text):
    """Espaces multiples -> un seul, sans toucher au contenu des chaînes."""
    out = []
    i = 0
    pending_space = False
    while i < len(text):
        if text[i] in "\"'":
            if pending_space and out:
                out.append(" ")
            pending_space = False
            j = _lua_scan_string(text, i)
            out.append(text[i:j])
            i = j
            continue
        if text[i].isspace():
            pending_space = True
            i += 1
            continue
        if pending_space and out:
            out.append(" ")
        pending_space = False
        out.append(text[i])
        i += 1
    return "".join(out)


def _lua_balanced_end(text, start):
    """Index juste après le délimiteur fermant correspondant à text[start]
    (un de « ( { [ »), chaînes respectées. len(text) si jamais fermé."""
    pairs = {"(": ")", "{": "}", "[": "]"}
    stack = [pairs[text[start]]]
    i = start + 1
    while i < len(text) and stack:
        c = text[i]
        if c in "\"'":
            i = _lua_scan_string(text, i)
            continue
        if c in pairs:
            stack.append(pairs[c])
        elif c == stack[-1]:
            stack.pop()
            if not stack:
                return i + 1
        i += 1
    return len(text)


def _split_lua_top(text, sep):
    """Découpe sur sep (« , » ou « .. ») au niveau 0 (hors chaînes/tables)."""
    parts = []
    depth = 0
    start = 0
    i = 0
    while i < len(text):
        c = text[i]
        if c in "\"'":
            i = _lua_scan_string(text, i)
            continue
        if c in "({[":
            depth += 1
        elif c in ")}]":
            depth -= 1
        elif depth == 0 and text.startswith(sep, i):
            # « .. » ne doit pas mordre sur un nombre décimal (0.92) : la
            # concaténation Lua s'écrit avec des espaces dans le dotfile,
            # mais on exige quand même un non-chiffre autour.
            if sep != ".." or not (text[i - 1:i].isdigit()
                                   or text[i + 2:i + 3].isdigit()):
                parts.append(text[start:i])
                i += len(sep)
                start = i
                continue
        i += 1
    parts.append(text[start:])
    return parts


def _lua_unquote(token):
    """Chaîne Lua littérale -> valeur Python (None si ce n'en est pas une)."""
    token = (token or "").strip()
    if len(token) < 2 or token[0] not in "\"'" or token[-1] != token[0]:
        return None
    body = token[1:-1]
    escapes = {"n": "\n", "t": "\t", "r": "\r", "\\": "\\",
               '"': '"', "'": "'"}
    out = []
    i = 0
    while i < len(body):
        if body[i] == "\\" and i + 1 < len(body):
            nxt = body[i + 1]
            if nxt.isdigit():                      # \ddd (jusqu'à 3 chiffres)
                j = i + 1
                while j < len(body) and j < i + 4 and body[j].isdigit():
                    j += 1
                out.append(chr(int(body[i + 1:j]) % 256))
                i = j
                continue
            out.append(escapes.get(nxt, nxt))
            i += 2
            continue
        out.append(body[i])
        i += 1
    return "".join(out)


def _lua_string_expr(expr, env):
    """Évalue une expression chaîne simple : littéraux, variables connues
    (env : nom -> valeur) et concaténations « .. ». None si non évaluable
    (appel de fonction, variable inconnue…) : l'appelant garde le brut."""
    parts = _split_lua_top((expr or "").strip(), "..")
    out = []
    for part in parts:
        part = part.strip()
        value = _lua_unquote(part)
        if value is not None:
            out.append(value)
        elif re.fullmatch(r"[A-Za-z_]\w*", part) and part in env:
            out.append(str(env[part]))
        elif re.fullmatch(r"-?\d+", part):
            out.append(part)
        else:
            return None
    return "".join(out)


def _lua_table_fields(inner):
    """Champs de premier niveau d'une table Lua : {clé: valeur brute}.

    inner = contenu SANS les accolades externes. Les sous-tables restent en
    valeur brute (« { ... } ») : c'est ce qui empêche de confondre, par
    exemple, decoration.shadow.enabled avec animations.enabled, ou le
    rounding = 0 d'une window_rule avec decoration.rounding."""
    fields = {}
    i = 0
    n = len(inner)
    while i < n:
        while i < n and inner[i] in " \t\r\n,;":
            i += 1
        if i >= n:
            break
        # Clé : identifiant, ou ["clé"].
        key = None
        m = re.match(r"([A-Za-z_]\w*)\s*=", inner[i:])
        if m:
            key = m.group(1)
            i += m.end()
        else:
            m = re.match(r"\[\s*(\"[^\"]*\"|'[^']*')\s*\]\s*=", inner[i:])
            if m:
                key = _lua_unquote(m.group(1))
                i += m.end()
        if key is None:
            # Entrée positionnelle (liste) : on saute jusqu'à la virgule
            # de premier niveau suivante, sans l'enregistrer.
            depth = 0
            while i < n:
                c = inner[i]
                if c in "\"'":
                    i = _lua_scan_string(inner, i)
                    continue
                if c in "({[":
                    depth += 1
                elif c in ")}]":
                    depth -= 1
                elif c == "," and depth == 0:
                    break
                i += 1
            continue
        # Valeur : jusqu'à la virgule de premier niveau (ou la fin).
        start = i
        depth = 0
        while i < n:
            c = inner[i]
            if c in "\"'":
                i = _lua_scan_string(inner, i)
                continue
            if c in "({[":
                depth += 1
            elif c in ")}]":
                if depth == 0:
                    break
                depth -= 1
            elif c == "," and depth == 0:
                break
            i += 1
        fields[key] = inner[start:i].strip()
    return fields


def _lua_table_inner(raw):
    """Contenu d'une table « { ... } » brute, ou None si ce n'en est pas une."""
    raw = (raw or "").strip()
    if not raw.startswith("{"):
        return None
    end = _lua_balanced_end(raw, 0)
    return raw[1:end - 1] if end <= len(raw) and raw[end - 1:end] == "}" else None


def _lua_scalar(raw, env):
    """Valeur brute Lua -> Python (str/int/bool), None si non simple."""
    raw = (raw or "").strip()
    value = _lua_unquote(raw)
    if value is not None:
        return value
    if raw in ("true", "false"):
        return raw == "true"
    if re.fullmatch(r"-?\d+", raw):
        return int(raw)
    if re.fullmatch(r"[A-Za-z_]\w*", raw) and raw in env:
        return env[raw]
    return None


def _dispatcher_from_lua(expr, env):
    """Expression dispatcher Lua -> (dispatcher, arg) hyprlang historique.

    Inverse de _lua_dispatcher() pour les formes de hyprland.lua, afin que
    le panneau affiche/édite « exec, kitty » comme avant. Tout ce qui n'a
    pas d'équivalent hyprlang fidèle (ws_clamp/win_clamp, hl.dsp inconnu,
    variante non gérée) devient ("lua", <expression d'origine>) : explicite
    à l'affichage, et _lua_dispatcher("lua", ...) renvoie None, donc la
    génération keybinds-user.lua le commente sans hl.unbind (le bind
    d'origine reste actif)."""
    expr = _collapse_ws_outside_strings(expr or "")
    fallback = ("lua", expr)
    m = re.match(r"hl\.dsp\.([A-Za-z_][\w.]*)\s*\(", expr)
    if not m:
        return fallback
    name = m.group(1)
    open_idx = expr.index("(", m.start())
    end = _lua_balanced_end(expr, open_idx)
    if expr[end:].strip():
        return fallback                      # expression composée : prudence
    args = [a.strip() for a in _split_lua_top(expr[open_idx + 1:end - 1], ",")
            if a.strip()]
    first = args[0] if args else ""
    fields = {}
    table_inner = _lua_table_inner(first)
    if table_inner is not None:
        fields = _lua_table_fields(table_inner)

    def field_str(key):
        value = _lua_scalar(fields.get(key, ""), env)
        return value if isinstance(value, str) else None

    if name == "exec_cmd":
        cmd = _lua_string_expr(first, env)
        return ("exec", cmd) if cmd is not None else fallback
    if name == "window.close":
        return ("killactive", "")
    if name == "exit":
        return ("exit", "")
    if name == "window.pseudo":
        return ("pseudo", "")
    if name == "window.drag":
        return ("movewindow", "")            # bindm : voir _lua_dispatcher
    if name == "layout":
        msg = _lua_string_expr(first, env)
        return ("layoutmsg", msg) if msg is not None else fallback
    if name == "workspace.toggle_special":
        ws = _lua_string_expr(first, env) if first else ""
        return ("togglespecialworkspace", ws) if ws is not None else fallback
    if name == "window.alter_zorder":
        mode = field_str("mode")
        return ("alterzorder", mode or "top")
    if name == "window.fullscreen":
        if field_str("action") not in (None, "toggle"):
            return fallback
        mode = field_str("mode")
        if mode is None:
            return ("fullscreen", "")
        if mode == "maximized":
            return ("fullscreen", "1")       # hyprlang historique
        return fallback
    if name == "window.float":
        if field_str("action") in (None, "toggle"):
            return ("togglefloating", "")
        return fallback
    if name == "focus":
        direction = field_str("direction")
        if direction is not None:
            return ("movefocus", direction)
        if "workspace" in fields:
            ws = _lua_scalar(fields["workspace"], env)
            if ws is not None:
                return ("workspace", str(ws))
        return fallback
    if name == "window.move":
        direction = field_str("direction")
        if direction is not None:
            return ("movewindow", direction)
        if "workspace" in fields:
            ws = _lua_scalar(fields["workspace"], env)
            if ws is not None:
                follow = _lua_scalar(fields.get("follow", ""), env)
                disp = "movetoworkspacesilent" if follow is False \
                    else "movetoworkspace"
                return (disp, str(ws))
        return fallback
    if name == "window.resize":
        if not fields:
            return ("resizewindow", "")      # resize à la souris (bindm)
        x = _lua_scalar(fields.get("x", ""), env)
        y = _lua_scalar(fields.get("y", ""), env)
        if isinstance(x, int) and isinstance(y, int):
            return ("resizeactive", "%d %d" % (x, y))
        return fallback
    return fallback

# ---------------------------------------------------------------------------
# Template hypridle.conf (timeouts en SECONDES = minutes × 60)
# ---------------------------------------------------------------------------
HYPRIDLE_TEMPLATE = """# hypridle.conf — régénéré par le panneau Settings (Super+I)

general {
    lock_cmd = pidof hyprlock || hyprlock
    before_sleep_cmd = loginctl lock-session
    after_sleep_cmd = hyprctl eval 'hl.dispatch(hl.dsp.dpms("on"))'
    ignore_dbus_inhibit = false
}

# Diminue luminosité après {DIM}s
listener {
    timeout = {DIM}
    on-timeout = brightnessctl -s set 30%
    on-resume = brightnessctl -r
}

# Lock après {LOCK}s
listener {
    timeout = {LOCK}
    on-timeout = loginctl lock-session
}

# Écran off après {OFF}s
listener {
    timeout = {OFF}
    on-timeout = hyprctl eval 'hl.dispatch(hl.dsp.dpms("off"))'
    on-resume = hyprctl eval 'hl.dispatch(hl.dsp.dpms("on"))'
}

# Suspend après {SUSPEND}s
listener {
    timeout = {SUSPEND}
    on-timeout = systemctl suspend
}
"""

# Variante MINIMALE quand idle est désactivé : hypridle tourne pour le
# lock_cmd (lock au capot via logind → hyprlock) mais SANS les timeouts
# de veille (dim/lock auto/off/suspend).
HYPRIDLE_TEMPLATE_LOCK_ONLY = """# hypridle.conf — régénéré par le panneau Settings (Super+I)
# Mode idle désactivé : hypridle tourne UNIQUEMENT pour le lock au capot.
# (logind HandleLidSwitch=lock → lock-session → lock_cmd → hyprlock)

general {
    lock_cmd = pidof hyprlock || hyprlock
    before_sleep_cmd = loginctl lock-session
    after_sleep_cmd = hyprctl eval 'hl.dispatch(hl.dsp.dpms("on"))'
    ignore_dbus_inhibit = false
}
"""


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
# ThreadingHTTPServer : les POST sont des read-modify-write de settings.json
# (même tmp, même fichier). Sans verrou, deux POST concurrents (debounce
# veille/système + clic langue…) se marchent dessus : écriture perdue ou
# tmp entrelacé. Le verrou couvre lecture+écriture ; les appels longs
# (theme-apply jusqu'à 60 s) restent HORS verrou (voir _post_palette/clock).
WRITE_LOCK = threading.RLock()


def _section(settings, name):
    """Section settings.json sûre : un type inattendu (édition manuelle)
    vaut section absente au lieu de planter le handler en AttributeError."""
    value = settings.get(name)
    return value if isinstance(value, dict) else {}


def _read_settings(for_write=False):
    """settings.json : absent → {} ; corrompu/non-objet → {} en lecture,
    mais REFUS en écriture (sinon le premier POST réécrirait le fichier
    avec la seule section touchée et effacerait tout le reste)."""
    try:
        with open(SETTINGS_JSON, encoding="utf-8") as f:
            data = json.load(f)
    except FileNotFoundError:
        return {}
    except Exception as exc:
        if for_write:
            raise guard.Rejected(500, "settings_corrupt",
                                 "settings.json illisible (%s) — écriture "
                                 "refusée pour ne rien effacer" % exc)
        return {}
    if not isinstance(data, dict):
        if for_write:
            raise guard.Rejected(500, "settings_corrupt",
                                 "settings.json : objet attendu à la racine "
                                 "— écriture refusée pour ne rien effacer")
        return {}
    return data


def _atomic_write(path, text):
    """Écriture atomique : tmp imprévisible (mkstemp, pas de symlink suivi),
    fsync avant replace, mode du fichier d'origine préservé."""
    import tempfile
    directory = os.path.dirname(path) or "."
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".sasquatch-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        try:
            os.chmod(tmp, os.stat(path).st_mode & 0o777)
        except OSError:
            pass
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def _write_settings(data):
    _atomic_write(SETTINGS_JSON, json.dumps(data, indent=4) + "\n")


def _safe_minutes(v, default):
    try:
        return max(1, int(v))
    except (TypeError, ValueError, OverflowError):
        return default


def _hypridle_running():
    try:
        r = subprocess.run(["pgrep", "-u", str(os.getuid()), "-x", "hypridle"],
                           capture_output=True, timeout=3)
        return r.returncode == 0
    except Exception:
        return False


def _hyprctl_reload():
    """hyprctl reload sans exception : l'écriture a déjà eu lieu, un échec
    de reload se rapporte (reloaded: false), il ne devient pas un 500."""
    try:
        r = subprocess.run(["hyprctl", "reload"], capture_output=True,
                           timeout=10)
        return r.returncode == 0
    except Exception:
        return False


def _run_theme_apply():
    """~/.config/scripts/theme-apply.sh sans argument : relit le wallpaper
    (waypaper) et réapplique la palette. Timeout 60 s, stderr capturé."""
    try:
        cmd = [THEME_APPLY]
        if not os.access(THEME_APPLY, os.X_OK):
            cmd = ["bash", THEME_APPLY]
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        return r.returncode == 0
    except subprocess.TimeoutExpired:
        return False
    except Exception:
        return False


# ---------------------------------------------------------------------------
# palette
# ---------------------------------------------------------------------------
def _read_palette():
    """Parse qml/Palette.qml ; fallback Catppuccin Mocha si absent/corrompu."""
    try:
        with open(PALETTE_QML, encoding="utf-8") as f:
            content = f.read()
    except OSError:
        return dict(PALETTE_DEFAULTS)
    found = {}
    for m in _RE_PALETTE.finditer(content):
        found[m.group(1)] = m.group(2)
    out = {}
    for key, default in PALETTE_DEFAULTS.items():
        out[key] = found.get(key, default)
    return out


# ---------------------------------------------------------------------------
# keybinds
# ---------------------------------------------------------------------------
def _bind_type_from_flags(raw):
    """Table de flags hl.bind -> type hyprlang (bind/bindl/binde/bindel/
    bindr/bindm). Combinaison inconnue : on garde le flag le plus
    contraignant (mouse > release > locked+repeating > locked > repeating)
    plutôt que de perdre le bind."""
    inner = _lua_table_inner(raw or "")
    flags = set()
    if inner is not None:
        for key, value in _lua_table_fields(inner).items():
            if value.strip() == "true":
                flags.add(key)
    if "mouse" in flags:
        return "bindm"
    if "release" in flags:
        return "bindr"
    if "locked" in flags and "repeating" in flags:
        return "bindel"
    if "locked" in flags:
        return "bindl"
    if "repeating" in flags:
        return "binde"
    return "bind"


def _lua_paren_depth(text):
    """Profondeur de parenthèses hors chaînes (> 0 = instruction inachevée)."""
    depth = 0
    i = 0
    while i < len(text):
        if text[i] in "\"'":
            i = _lua_scan_string(text, i)
            continue
        if text[i] == "(":
            depth += 1
        elif text[i] == ")":
            depth -= 1
        i += 1
    return depth


def _substitute_env_outside_strings(text, env):
    """Remplace les identifiants connus par leur valeur (hors chaînes) :
    rend concrète la ligne d'un bind déplié depuis une boucle."""
    out = []
    i = 0
    while i < len(text):
        if text[i] in "\"'":
            j = _lua_scan_string(text, i)
            out.append(text[i:j])
            i = j
            continue
        m = re.match(r"[A-Za-z_]\w*", text[i:])
        if m:
            name = m.group(0)
            if name in env:
                value = env[name]
                out.append(_lua_str(value) if isinstance(value, str)
                           else str(value))
            else:
                out.append(name)
            i += len(name)
            continue
        out.append(text[i])
        i += 1
    return "".join(out)


def _parse_bind_statement(statement, section, env, seen_ids, concrete=False):
    """Un hl.bind(...) -> dict API, ou None si illisible.

    env : variables connues (local mod = "SUPER", variables de boucle
    dépliée). seen_ids : ids déjà émis, pour désambiguïser les doublons
    strictement identiques (l'ancien md5 de ligne les confondait)."""
    statement = _collapse_ws_outside_strings(statement)
    m = re.match(r"hl\.bind\s*\(", statement)
    if not m:
        return None
    open_idx = statement.index("(", m.start())
    end = _lua_balanced_end(statement, open_idx)
    args = [a.strip() for a in
            _split_lua_top(statement[open_idx + 1:end - 1], ",") if a.strip()]
    if len(args) < 2:
        return None
    combo = _lua_string_expr(args[0], env)
    if combo is None:
        combo = args[0]                      # brut, visible plutôt que perdu
    dispatcher, arg = _dispatcher_from_lua(args[1], env)
    bind_type = _bind_type_from_flags(args[2]) if len(args) > 2 else "bind"
    tokens = [t.strip() for t in combo.split("+") if t.strip()]
    if not tokens:
        return None
    mods = " ".join(t.upper() for t in tokens[:-1])
    key = tokens[-1]
    # Id stable GET -> POST : identité sémantique du bind, insensible au
    # formatage du Lua et au nom de section. Éditer le dispatcher/arg dans
    # hyprland.lua change l'id (même comportement qu'avant avec la ligne
    # .conf) ; les anciens ids .conf sont migrés via _LEGACY_KEYBIND_IDS.
    canonical = "|".join((bind_type, mods, key, dispatcher, arg))
    bind_id = hashlib.md5(canonical.encode("utf-8")).hexdigest()[:8]
    if bind_id in seen_ids:
        n = seen_ids[bind_id] + 1
        seen_ids[bind_id] = n
        bind_id = hashlib.md5(
            ("%s#%d" % (canonical, n)).encode("utf-8")).hexdigest()[:8]
    else:
        seen_ids[bind_id] = 1
    return {
        "id": bind_id,
        "type": bind_type,
        "mods": mods,
        "key": key,
        "dispatcher": dispatcher,
        "arg": arg,
        "section": section,
        # Boucle dépliée : ligne concrète (variables substituées), sinon
        # la ligne Lua d'origine telle quelle.
        "line": _substitute_env_outside_strings(statement, env)
                if concrete else statement,
    }


def _parse_keybinds_text(text):
    """Parse le texte de hyprland.lua -> liste de binds au format API.

    Sections : dernier en-tête « -- ── NOM ── » avant le bind (à défaut, le
    grand en-tête « -- ═══ NOM ═══ », parenthèse d'origine retirée).
    Boucles « for i, key in ipairs(liste_connue) do ... end » dépliées en
    binds individuels affichables (workspaces azerty 1..5). Les hl.gesture
    sont ignorés, comme avant."""
    binds = []
    seen_ids = {}
    section = ""
    env = {}                                 # local nom = "chaîne"
    lists = {}                               # local nom = { "a", "b" }
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        raw = lines[i]
        i += 1
        stripped = raw.strip()
        if stripped.startswith("--"):
            m = re.match(r"--\s*─+\s*(.+?)\s*─+\s*$", stripped)
            if m:
                section = m.group(1).strip()
                continue
            m = re.match(r"--\s*═+\s*(.+?)\s*═+\s*$", stripped)
            if m:
                section = re.sub(r"\s*\(.*\)\s*$", "", m.group(1)).strip()
            continue
        code = _strip_lua_comment(stripped)
        if not code:
            continue
        m = re.match(r"local\s+([A-Za-z_]\w*)\s*=\s*(\"[^\"]*\"|'[^']*')\s*$",
                     code)
        if m:
            env[m.group(1)] = _lua_unquote(m.group(2))
            continue
        m = re.match(r"local\s+([A-Za-z_]\w*)\s*=\s*\{(.*)\}\s*$", code)
        if m:
            items = [_lua_unquote(p) for p in _split_lua_top(m.group(2), ",")
                     if p.strip()]
            if items and all(v is not None for v in items):
                lists[m.group(1)] = items
            continue
        m = re.match(r"for\s+([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s+in\s+"
                     r"ipairs\(\s*([A-Za-z_]\w*)\s*\)\s+do\s*$", code)
        if m and m.group(3) in lists:
            # Capture du corps jusqu'au « end » correspondant, puis dépliage.
            body = []
            depth = 1
            while i < len(lines) and depth:
                inner = lines[i].strip()
                i += 1
                if re.search(r"\b(do|then|function)\s*$", inner) or \
                        re.match(r"(for|while|if)\b.*\b(do|then)\b", inner):
                    depth += 1
                elif inner == "end":
                    depth -= 1
                    if not depth:
                        break
                body.append(inner)
            for index, value in enumerate(lists[m.group(3)], start=1):
                loop_env = dict(env)
                loop_env[m.group(1)] = index
                loop_env[m.group(2)] = value
                for stmt in body:
                    stmt = _strip_lua_comment(stmt)
                    if stmt.startswith("hl.bind"):
                        bind = _parse_bind_statement(
                            stmt, section, loop_env, seen_ids, concrete=True)
                        if bind:
                            binds.append(bind)
            continue
        if code.startswith("hl.bind"):
            # hl.bind éventuellement sur plusieurs lignes : on accumule
            # jusqu'à parenthèses équilibrées.
            statement = code
            while _lua_paren_depth(statement) > 0 and i < len(lines):
                statement += " " + _strip_lua_comment(lines[i].strip())
                i += 1
            bind = _parse_bind_statement(statement, section, env, seen_ids)
            if bind:
                binds.append(bind)
    return binds


def _parse_keybinds(path=None):
    """Binds de hypr/hyprland.lua (source unique), format API inchangé :
    {"id", "type", "mods" (majuscules), "key", "dispatcher", "arg"
    (hyprlang), "section", "line" (ligne Lua d'origine)}."""
    try:
        with open(path or HYPRLAND_LUA, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return []
    return _parse_keybinds_text(text)


def _resolve_overrides(overrides, binds):
    """Overrides settings.json traduits vers les ids courants.

    Un id déjà courant gagne ; un ancien id .conf est traduit via
    _LEGACY_KEYBIND_IDS (combo -> bind courant) ; un id inconnu est CONSERVÉ
    tel quel (jamais supprimé silencieusement : la génération le commente).
    En cas de collision ancien/nouveau pour le même bind, le nouveau gagne
    (c'est le format écrit par le panneau actuel)."""
    if not isinstance(overrides, dict):
        return {}
    by_id = {b["id"]: b for b in binds}
    by_combo = {(b["type"], b["mods"], b["key"]): b for b in binds}
    resolved = {}
    for bid, command in overrides.items():
        if bid in by_id and isinstance(command, str):
            resolved[bid] = command
    for bid, command in overrides.items():
        if not isinstance(command, str):
            continue
        if bid in by_id:
            continue
        combo = _LEGACY_KEYBIND_IDS.get(bid)
        target = by_combo.get(combo) if combo else None
        if target is not None:
            resolved.setdefault(target["id"], command)
        else:
            resolved.setdefault(bid, command)
    return resolved


def _keybinds_with_overrides():
    """Binds effectifs : hyprland.lua + overrides de settings.json.

    Le panneau affiche donc ce qui est RÉELLEMENT actif, pas la ligne
    d'origine. Les ids sont ceux de hyprland.lua (stables pour les POST) ;
    les anciens ids .conf des overrides sont traduits à la lecture."""
    binds = _parse_keybinds()
    overrides = _resolve_overrides(_read_settings().get("keybinds"), binds)
    for bind in binds:
        command = overrides.get(bind["id"])
        if not command:
            continue
        dispatcher, _, arg = command.partition(",")
        bind["dispatcher"] = dispatcher.strip()
        bind["arg"] = arg.strip()
        bind["line"] = "%s = %s, %s, %s" % (bind["type"], bind["mods"], bind["key"], command.strip())
    return binds


def _keybinds_user_lua(settings=None):
    """Contenu complet de hypr/keybinds-user.lua (fichier REMPLACÉ en entier).

    Deux blocs :
      1. hl.config des options SYSTÈME modifiées par le panneau (gaps/rounding/
         animations) — les .conf ne sont plus lus par Hyprland 0.57 ;
      2. un hl.bind par raccourci surchargé (commandes stockées en hyprlang
         dans settings.json, traduites ici en hl.dsp.*).
    """
    settings = settings if settings is not None else _read_settings()
    system = _read_system()
    binds = _parse_keybinds()
    # Anciens ids .conf traduits ici aussi : un override antérieur au
    # chantier Lua continue de générer son hl.bind sans attendre un POST.
    overrides = _resolve_overrides(settings.get("keybinds"), binds)
    lines = [
        "-- keybinds-user.lua — généré par le panneau Settings (Super+I)",
        "-- REMPLACÉ EN ENTIER à chaque écriture : ne pas éditer à la main.",
        "-- Chargé en fin de hypr/hyprland.lua (pcall(dofile, ...) : absence tolérée).",
        "",
        "-- ── Système (gaps / rounding / animations) ──",
        "hl.config({",
        "    general = { gaps_in = %d, gaps_out = %d }," % (system["gaps_in"], system["gaps_out"]),
        "    decoration = { rounding = %d }," % system["rounding"],
        "    animations = { enabled = %s }," % ("true" if system["animations"] else "false"),
        "})",
        "",
        "-- ── Raccourcis surchargés ──",
    ]
    by_id = {b["id"]: b for b in binds}
    for bid, command in overrides.items():
        # Commande réduite à une ligne avant tout usage en commentaire Lua
        # (un \n dans settings.json ne doit pas devenir du code).
        command = " ".join(str(command).splitlines()).strip()
        target = by_id.get(bid)
        if not target:
            # hyprland.lua a changé depuis l'override (ou id inconnu) :
            # commenté explicitement, jamais perdu en silence.
            safe_bid = " ".join(str(bid).splitlines()).strip()
            lines.append("-- override ignoré (bind introuvable, id %s) : %s"
                         % (safe_bid, command))
            continue
        # Hyprland Lua : chaque modificateur séparé par " + "
        # (« SUPER SHIFT » + « V » → « SUPER + SHIFT + V », chaîne exacte
        # passée à hl.bind dans hyprland.lua, casse de la touche incluse).
        combo = " + ".join((target["mods"] or "").split() + [target["key"]])
        lua = _lua_dispatcher_from_command(command)
        if lua is None:
            lines.append("-- non traduit (à adapter) : bind = %s, %s, %s"
                         % (combo, target["dispatcher"], command))
            continue
        flags = _BIND_FLAGS.get(target["type"], "")
        # Hyprland 0.57 : hl.bind sur un combo déjà pris AJOUTE un bind (les deux
        # commandes partent). Il faut donc libérer le combo juste avant. hl.unbind
        # ne normalise pas : il reçoit la chaîne EXACTE passée à hl.bind.
        lines.append("hl.unbind(%s)  -- libère le combo (sinon la surcharge "
                     "s'ajoute au lieu de remplacer)" % _lua_str(combo))
        if flags:
            lines.append("hl.bind(%s, %s, { %s })  -- %s"
                         % (_lua_str(combo), lua, flags, command))
        else:
            lines.append("hl.bind(%s, %s)  -- %s" % (_lua_str(combo), lua, command))
    return "\n".join(lines) + "\n"


def _write_keybinds_lua(settings=None):
    """Réécrit hypr/keybinds-user.lua atomiquement (remplacement complet)."""
    content = _keybinds_user_lua(settings)
    _atomic_write(KEYBINDS_USER_LUA, content)
    return {"ok": True}


def _post_keybinds(body):
    """Enregistre un override de bind (settings.json) puis réécrit le Lua."""
    # Frontière : types, longueur, pas de caractère de contrôle (un \n ne doit
    # jamais atteindre keybinds-user.lua). La commande reste libre (exec, …) :
    # c'est le rôle du panneau — c'est le TOKEN qui protège l'écriture.
    bid = guard.opt_str(body, "id", "", max_len=16, pattern=r"[0-9a-fA-F]*")
    command = guard.opt_str(body, "command", "", max_len=512)
    binds = _parse_keybinds()
    if not any(b["id"] == bid for b in binds):
        return {"ok": False, "error": "bind introuvable"}
    if not command:
        return {"ok": False, "error": "commande vide"}
    settings = _read_settings(for_write=True)
    # Migration matérialisée à l'écriture (jamais pendant un GET) : les
    # anciens ids .conf encore présents deviennent des ids courants, les
    # ids inconnus sont conservés tels quels.
    overrides = _resolve_overrides(settings.get("keybinds"), binds)
    overrides[bid] = command
    settings["keybinds"] = overrides
    _write_settings(settings)
    _write_keybinds_lua(settings)
    # Reload complet : hl.bind ne peut PAS surcharger un bind par `eval`
    # (il en ajouterait un second sur le même combo).
    return {"ok": True, "reloaded": _hyprctl_reload()}


def _post_keybinds_reset():
    """Supprime tous les overrides de binds puis réécrit le Lua."""
    settings = _read_settings(for_write=True)
    settings["keybinds"] = {}
    _write_settings(settings)
    _write_keybinds_lua(settings)
    return {"ok": True, "reloaded": _hyprctl_reload()}


# ---------------------------------------------------------------------------
# POST handlers
# ---------------------------------------------------------------------------
def _post_veille(body):
    settings = _read_settings(for_write=True)
    idle = _section(settings, "idle")
    enabled = guard.opt_bool(body, "enabled", idle.get("enabled") if isinstance(idle.get("enabled"), bool) else True)
    dim_min, lock_min, off_min, suspend_min = (
        max(1, int(guard.opt_num(body, key, _safe_minutes(idle.get(key), dflt),
                                 lo=0, hi=10080)))
        for key, dflt in (("dim_min", 3), ("lock_min", 5),
                          ("off_min", 7), ("suspend_min", 15)))
    settings["idle"] = {**idle,
        "enabled": enabled,
        "dim_min": dim_min,
        "lock_min": lock_min,
        "off_min": off_min,
        "suspend_min": suspend_min,
    }
    _write_settings(settings)

    # Template complet si idle activé, sinon lock-only (hypridle tourne
    # quand même : lock_cmd = lock au capot via logind)
    if enabled:
        conf = (HYPRIDLE_TEMPLATE
                .replace("{DIM}", str(dim_min * 60))
                .replace("{LOCK}", str(lock_min * 60))
                .replace("{OFF}", str(off_min * 60))
                .replace("{SUSPEND}", str(suspend_min * 60)))
    else:
        conf = HYPRIDLE_TEMPLATE_LOCK_ONLY
    _atomic_write(HYPRIDLE_CONF, conf)

    # restart hypridle : pkill systématique, relance TOUJOURS (même si
    # idle désactivé — lock au capot dépend de lock_cmd)
    try:
        subprocess.run(["pkill", "-u", str(os.getuid()), "-x", "hypridle"],
                       capture_output=True, timeout=5)
    except Exception:
        pass
    try:
        devnull = open(os.devnull, "w")
        subprocess.Popen(["hypridle"], stdout=devnull, stderr=devnull,
                         start_new_session=True)
        devnull.close()
    except Exception:
        pass
    return {"ok": True, "hypridle": _hypridle_running()}


def _post_palette(body):
    with WRITE_LOCK:
        _post_palette_locked(body)
    return {"ok": True, "applied": _run_theme_apply()}


def _post_palette_locked(body):
    settings = _read_settings(for_write=True)
    pal = _section(settings, "palette")
    hexcol = r"#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?"
    mode = guard.opt_str(body, "mode", None, max_len=16,
                         pattern=r"[a-z][a-z0-9_-]{0,15}")
    mode = mode if mode is not None else (
        pal.get("mode") if isinstance(pal.get("mode"), str) else "auto")
    accent = guard.opt_str(body, "accent", None, max_len=9, pattern=hexcol)
    accent = accent if accent is not None else (
        pal.get("accent") if isinstance(pal.get("accent"), str) else "#88aaee")
    accent2 = guard.opt_str(body, "accent2", None, max_len=9, pattern=hexcol)
    accent2 = accent2 if accent2 is not None else (
        pal.get("accent2") if isinstance(pal.get("accent2"), str) else "#aa88ff")
    settings["palette"] = {**pal, "mode": mode, "accent": accent, "accent2": accent2}
    _write_settings(settings)
    return None          # theme-apply lancé par l'appelant, hors verrou


def _post_clock(body):
    with WRITE_LOCK:
        _post_clock_locked(body)
    _run_theme_apply()  # recharge hyprlock (lock_date), hors verrou
    return {"ok": True}


def _post_clock_locked(body):
    settings = _read_settings(for_write=True)
    clk = _section(settings, "clock")
    # Seuls les champs « {:spec} » sont admis : un « {0.__class__…} » dans un
    # format passé à str.format() lirait des attributs d'objets Python.
    waybar_format = guard.opt_str(
        body, "waybar_format", None, max_len=200, strip=False,
        pattern=r"(?:[^{}]|\{:[^{}]*\})*")
    if waybar_format is None:
        waybar_format = clk.get("waybar_format") if isinstance(
            clk.get("waybar_format"), str) else "\uf5d4  {:%H:%M   %d %b}"
    lock_24h = guard.opt_bool(body, "lock_24h", clk.get("lock_24h") if isinstance(clk.get("lock_24h"), bool) else True)
    lock_date = guard.opt_bool(body, "lock_date", clk.get("lock_date") if isinstance(clk.get("lock_date"), bool) else True)
    settings["clock"] = {**clk,
        "waybar_format": waybar_format,
        "lock_24h": lock_24h,
        "lock_date": lock_date,
    }
    _write_settings(settings)

    # NOTE (audit zone 10, 2026-12-16) : waybar_format et lock_24h ne sont
    # plus lus par aucun code vivant (waybar archivée, lock-ja.py ignore
    # lock_24h) ; seul lock_date agit, via theme-apply.py. Les champs sont
    # conservés tels quels en attendant la décision de Moha sur la section
    # HORLOGE du panneau.


def _post_cc(body):
    settings = _read_settings(for_write=True)
    cc = _section(settings, "cc")
    cava = guard.opt_bool(body, "cava", cc.get("cava") if isinstance(cc.get("cava"), bool) else True)
    # ocr_lang finit en argument `-l` de tesseract : codes de langue seulement.
    ocr_lang = guard.opt_str(
        body, "ocr_lang", None, max_len=64,
        pattern=r"[A-Za-z0-9_]{2,16}(?:\+[A-Za-z0-9_]{2,16}){0,3}")
    if ocr_lang is None:
        ocr_lang = cc.get("ocr_lang") if isinstance(
            cc.get("ocr_lang"), str) else "fra"
    cover_art = guard.opt_bool(body, "cover_art", cc.get("cover_art") if isinstance(cc.get("cover_art"), bool) else True)
    settings["cc"] = {**cc, "cava": cava, "ocr_lang": ocr_lang, "cover_art": cover_art}
    _write_settings(settings)
    return {"ok": True}


# ---------------------------------------------------------------------------
# Langue UI (FR/日本語) — mémoire permanente dans settings.json
# ---------------------------------------------------------------------------
def _read_lang():
    settings = _read_settings()
    mode = _section(settings, "lang").get("mode")
    return mode if mode in ("ja", "fr") else "ja"


def _bar_read():
    """Valeurs courantes de la barre, lues depuis cc/bar/bar.json.

    Aucune copie en mémoire du panneau : c'est le fichier qui fait foi (la
    barre le surveille et se recharge seule). Fichier absent/illisible →
    {"ok": false}, la section passe en lecture seule côté QML.
    """
    try:
        with open(BAR_JSON, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError) as exc:
        return {"ok": False, "error": "bar.json illisible : %s" % exc}
    if not isinstance(data, dict):
        return {"ok": False, "error": "bar.json : objet attendu à la racine"}
    bar = data.get("bar") if isinstance(data.get("bar"), dict) else {}
    app = data.get("appearance") if isinstance(data.get("appearance"), dict) else {}
    run = data.get("runningApps") if isinstance(data.get("runningApps"), dict) else {}
    return {
        "ok": True,
        "path": BAR_JSON,
        "values": {
            "bar.position": bar.get("position", "left"),
            "bar.width": bar.get("width", 40),
            "bar.blur": bool(bar.get("blur", True)),
            "bar.persistentWorkspaces": bar.get("persistentWorkspaces", 10),
            "appearance.blockAlpha": app.get("blockAlpha", 0.0),
            "appearance.hoverAlpha": app.get("hoverAlpha", 0.16),
            "appearance.cardAlpha": app.get("cardAlpha", 0.86),
            "runningApps.maxVisible": run.get("maxVisible", 3),
        },
    }


def _post_bar(body):
    """Une clé de bar.json : déléguée au writer chirurgical (barjson.py --set)."""
    key = (body or {}).get("key")
    value = (body or {}).get("value")
    if not isinstance(key, str):
        raise guard.bad("champ 'key' : chaîne attendue")
    if isinstance(value, (dict, list)) or (
            isinstance(value, float) and value != value) or (
            isinstance(value, float) and value in (float("inf"), float("-inf"))):
        raise guard.bad("champ 'value' : scalaire fini attendu")
    if isinstance(value, str) and (len(value) > 32 or "\n" in value):
        raise guard.bad("champ 'value' : chaîne courte attendue")
    if key not in BAR_KEYS:
        return {"ok": False, "error": "clé inconnue : %s" % key}
    if value is None:
        return {"ok": False, "error": "valeur manquante pour %s" % key}
    # Garde-fou supplémentaire côté serveur : une position qui ne serait pas
    # honorée par la barre ferait mentir le bouton du panneau.
    if key == "bar.position" and value not in BAR_POSITIONS:
        return {"ok": False,
                "error": "position attendue parmi %s" % ", ".join(BAR_POSITIONS)}
    if isinstance(value, bool):
        rendered = "true" if value else "false"
    elif isinstance(value, float):
        rendered = "%g" % value
    else:
        rendered = str(value)
    try:
        proc = subprocess.run(
            ["python3", BAR_WRITER, "--set", "%s=%s" % (key, rendered), "--file", BAR_JSON],
            capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError) as exc:
        return {"ok": False, "error": "writer injoignable : %s" % exc}
    lines = (proc.stdout or "").strip().splitlines()
    try:
        res = json.loads(lines[-1]) if lines else {"ok": False, "error": "aucune sortie"}
    except ValueError:
        return {"ok": False, "error": "sortie du writer illisible : %s" % (proc.stdout or "")[:200]}
    # On renvoie l'état RÉEL relu (pas la valeur demandée) : le panneau affiche
    # ce qui est vraiment dans le fichier après écriture.
    state = _bar_read().get("values")
    res["state"] = state
    # Pour la position, la valeur RELUE est répétée à la racine : le panneau
    # n'a pas à fouiller `state` pour savoir où est la barre.
    if key == "bar.position" and isinstance(state, dict):
        res["position"] = state.get("bar.position")
    return res


def _post_lang(body):
    mode = guard.opt_str(body, "mode", None, max_len=4)
    if mode not in ("ja", "fr"):
        return {"ok": False, "error": "mode invalide (ja|fr)"}
    settings = _read_settings(for_write=True)
    settings["lang"] = {"mode": mode}
    _write_settings(settings)
    # apply-lang.sh en arrière-plan : les renameworkspace prennent
    # ~1 s — ne JAMAIS bloquer la réponse HTTP (Popen non bloquant).
    try:
        cmd = [APPLY_LANG]
        if not os.access(APPLY_LANG, os.X_OK):
            cmd = ["bash", APPLY_LANG]
        devnull = open(os.devnull, "w")
        subprocess.Popen(cmd, stdout=devnull, stderr=devnull,
                         start_new_session=True)
        devnull.close()
    except Exception:
        pass
    return {"ok": True, "mode": mode}


# ---------------------------------------------------------------------------
# Système (section SYSTÈME : gaps, rounding, animations, wallpaper)
# ---------------------------------------------------------------------------
def _safe_int(v, default):
    try:
        return int(v)
    except (TypeError, ValueError, OverflowError):
        return default


def _lua_system_defaults(text):
    """Défauts gaps/rounding/animations lus dans les hl.config de hyprland.lua.

    Seuls les champs de PREMIER niveau de general/decoration/animations
    comptent : le gaps_out = 16 de hl.workspace_rule({ workspace =
    "special:subpage", ... }), le rounding = 0 des window_rule overlays et
    les enabled des sous-tables shadow/blur/animation ne sont jamais pris
    pour les défauts système. Plusieurs hl.config : le dernier qui définit
    une clé gagne (comme Hyprland). Repli codé en dur : 5, 10, 12, True."""
    out = {"gaps_in": 5, "gaps_out": 10, "rounding": 12, "animations": True}
    clean = "\n".join(_strip_lua_comment(line)
                      for line in (text or "").splitlines())
    for m in re.finditer(r"hl\.config\s*\(", clean):
        open_idx = clean.index("(", m.start())
        end = _lua_balanced_end(clean, open_idx)
        args = clean[open_idx + 1:end - 1].strip()
        table_inner = _lua_table_inner(args)
        if table_inner is None:
            continue
        sections = _lua_table_fields(table_inner)
        for section, keys in (("general", ("gaps_in", "gaps_out")),
                              ("decoration", ("rounding",)),
                              ("animations", ("animations",))):
            inner = _lua_table_inner(sections.get(section, ""))
            if inner is None:
                continue
            fields = _lua_table_fields(inner)
            for key in keys:
                # animations.enabled se lit dans le champ « enabled ».
                raw = fields.get("enabled" if key == "animations" else key)
                value = _lua_scalar(raw, {}) if raw is not None else None
                if key == "animations":
                    if isinstance(value, bool):
                        out[key] = value
                elif isinstance(value, int) and not isinstance(value, bool):
                    out[key] = value
    return out


def _read_system():
    """Valeurs gaps/rounding/animations effectives.

    Priorité : settings.json["system"] (ce que le panneau a écrit, régénéré
    en hl.config dans keybinds-user.lua) ; sinon les défauts parsés dans
    hypr/hyprland.lua, source unique."""
    try:
        with open(HYPRLAND_LUA, encoding="utf-8") as f:
            out = _lua_system_defaults(f.read())
    except OSError:
        out = _lua_system_defaults("")
    saved = _read_settings().get("system")
    if isinstance(saved, dict):
        for key in out:
            if key not in saved:
                continue
            out[key] = bool(saved[key]) if key == "animations" else _safe_int(saved[key], out[key])
    return out


def _post_system(body):
    """Écrit gaps/rounding/animations en Lua (hl.config) + reload.

    Plus aucun .conf n'est modifié : hypr/keybinds-user.lua est la surcouche
    unique, rechargée par `hyprctl reload` (qui relit hyprland.lua → dofile).
    """
    current = _read_system()
    system = {
        "gaps_in": int(guard.opt_num(body, "gaps_in", current["gaps_in"],
                                     lo=0, hi=30)),
        "gaps_out": int(guard.opt_num(body, "gaps_out", current["gaps_out"],
                                      lo=0, hi=50)),
        "rounding": int(guard.opt_num(body, "rounding", current["rounding"],
                                      lo=0, hi=30)),
        "animations": guard.opt_bool(body, "animations", current["animations"]),
    }
    settings = _read_settings(for_write=True)
    settings["system"] = system
    _write_settings(settings)
    _write_keybinds_lua(settings)
    return {"ok": True, "reloaded": _hyprctl_reload(),
            "system": _read_system()}


def _post_wallpaper(body=None):
    """Ouvre le sélecteur de wallpaper (toggle, comme le keybind SUPER+Y)."""
    try:
        wp = os.path.join(HOME, ".config", "wp", "wp.sh")
        cmd = [wp] if os.access(wp, os.X_OK) else ["bash", wp]
        subprocess.run(cmd, timeout=3)
        return {"ok": True}
    except Exception:
        return {"ok": False}


# ---------------------------------------------------------------------------
# HTTP handler
# ---------------------------------------------------------------------------
class Handler(guard.GuardMixin, BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    # ── Garde (cc/sasquatch_guard.py) ─────────────────────────────────────
    # TOUT POST exige le token (écritures settings.json / hypridle / Lua /
    # hyprctl reload / theme-apply / arrêt). GET sensible : /api/keybinds
    # expose les commandes shell des raccourcis (le panneau envoie le token) ;
    # /api/state renvoie settings.json entier, overrides inclus : même garde.
    # Les autres GET restent libres : Host/Origin bloquent le DNS-rebinding.
    SENSITIVE_GET = frozenset({"/api/keybinds", "/api/state"})

    def log_message(self, fmt, *args):
        pass

    def _json(self, obj, code=200):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _not_found(self):
        # Piège du projet : Content-Length: 0 obligatoire sur les 404,
        # sinon le client QML reste bloqué (keep-alive HTTP/1.1).
        self.send_response(404)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", "0")
        self.end_headers()

    # -- GET ---------------------------------------------------------------
    def route_get(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/":
            body = (b"<html><head><title>SasquatchSettings</title></head>"
                    b"<body><h1>SasquatchSettings</h1>"
                    b"<p>Serveur actif (127.0.0.1:8770).</p></body></html>")
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if path == "/api/health":
            self._json({"ok": True})
            return
        if path == "/api/state":
            self._json({"settings": _read_settings(),
                        "hypridle": _hypridle_running(),
                        "ok": True})
            return
        if path == "/api/palette":
            self._json(_read_palette())
            return
        if path == "/api/system":
            self._json(_read_system())
            return
        if path == "/api/keybinds":
            self._json({"keybinds": _keybinds_with_overrides(), "ok": True})
            return
        if path == "/api/lang":
            self._json({"mode": _read_lang()})
            return
        if path == "/api/bar":
            self._json(_bar_read())
            return
        self._not_found()

    # -- POST --------------------------------------------------------------
    def route_post(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        body = self.json_body        # dict garanti par la garde (400 sinon)
        # Palette/clock gèrent leur verrou (theme-apply long hors verrou) ;
        # wallpaper/close n'écrivent pas settings.json.
        if path in ("/api/palette", "/api/clock", "/api/wallpaper",
                    "/api/close"):
            self._route_post(body, path)
        else:
            with WRITE_LOCK:
                self._route_post(body, path)

    def _route_post(self, body, path):

        if path == "/api/veille":
            self._json(_post_veille(body))
            return
        if path == "/api/palette":
            self._json(_post_palette(body))
            return
        if path == "/api/clock":
            self._json(_post_clock(body))
            return
        if path == "/api/keybinds/reset":
            self._json(_post_keybinds_reset())
            return
        if path == "/api/keybinds":
            self._json(_post_keybinds(body))
            return
        if path == "/api/cc":
            self._json(_post_cc(body))
            return
        if path == "/api/system":
            self._json(_post_system(body))
            return
        if path == "/api/wallpaper":
            self._json(_post_wallpaper(body))
            return
        if path == "/api/lang":
            self._json(_post_lang(body))
            return
        if path == "/api/bar":
            self._json(_post_bar(body))
            return
        if path == "/api/close":
            self._json({"ok": True})

            def _shutdown():
                time.sleep(0.3)
                os._exit(0)

            threading.Thread(target=_shutdown, daemon=True).start()
            return
        self._not_found()


def _handle_sig(signum, frame):
    os._exit(0)


def main():
    guard.ensure_token()   # crée le token au 1er lancement (0600, hors dépôt)
    signal.signal(signal.SIGTERM, _handle_sig)
    signal.signal(signal.SIGINT, _handle_sig)
    httpd = ThreadingHTTPServer((HOST, PORT), Handler)
    httpd.daemon_threads = True   # comme cc/sidebar/aiko : arrêt sans attendre
    httpd.serve_forever()


if __name__ == "__main__":
    main()
