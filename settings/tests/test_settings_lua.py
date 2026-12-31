#!/usr/bin/env python3
"""Tests du parsing Lua de settings.py (chantier 2026-12-13).

Settings lit hypr/hyprland.lua (source unique) au lieu des anciens .conf,
sans changer le format de son API. Lancer :
    python3 settings/tests/test_settings_lua.py
    python3 -m unittest discover -s settings/tests -v
"""

import importlib.util
import json
import os
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))

_spec = importlib.util.spec_from_file_location(
    "sasquatch_settings", os.path.join(REPO, "settings", "settings.py"))
settings = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(settings)


def parse(text):
    return settings._parse_keybinds_text(text)


def by_key(binds, key, mods=None):
    found = [b for b in binds if b["key"] == key
             and (mods is None or b["mods"] == mods)]
    assert len(found) == 1, (key, mods, found)
    return found[0]


class TestFormesDeBind(unittest.TestCase):
    """Chaque forme réelle de hyprland.lua (spec du chantier)."""

    LUA = """
local mod = "SUPER"
-- ── Essentiels ──
hl.bind(mod .. " + t", hl.dsp.exec_cmd("kitty"))
hl.bind(mod .. " + Q", hl.dsp.window.close())
hl.bind(mod .. " + SHIFT + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind(mod .. " + F", hl.dsp.window.fullscreen({ action = "toggle" }))
hl.bind(mod .. " + D", hl.dsp.window.fullscreen({ action = "toggle", mode = "maximized" }))
hl.bind(mod .. " + Z", hl.dsp.focus({ direction = "up" }))
hl.bind(mod .. " + SHIFT + Z", hl.dsp.window.move({ direction = "up" }))
hl.bind(mod .. " + R", hl.dsp.layout("togglesplit"))
hl.bind(mod .. " + SHIFT + P", hl.dsp.window.pseudo())
hl.bind(mod .. " + SHIFT + M", hl.dsp.exit())
hl.bind(mod .. " + CTRL + D", hl.dsp.window.resize({ x = 30, y = 0 }), { repeating = true })
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("~/.config/scripts/volume.sh up"), { locked = true, repeating = true })
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("~/.config/scripts/volume.sh mute"), { locked = true })
hl.bind(mod .. " + Super_L", hl.dsp.exec_cmd("pkill rofi || launcher"), { release = true })
hl.bind(mod .. " + mouse:272", hl.dsp.window.drag(), { mouse = true })
hl.bind(mod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })
hl.bind(mod .. " + Left", ws_clamp(-1))
hl.bind(mod .. " + SHIFT + Right", win_clamp(1))
"""

    @classmethod
    def setUpClass(cls):
        cls.binds = parse(cls.LUA)

    def test_format_api_exact(self):
        for bind in self.binds:
            self.assertEqual(
                set(bind),
                {"id", "type", "mods", "key", "dispatcher", "arg",
                 "section", "line"})
            self.assertIn(bind["type"], settings._BIND_TYPES)
            self.assertEqual(bind["mods"], bind["mods"].upper())
            self.assertEqual(len(bind["id"]), 8)

    def test_exec_et_mods(self):
        bind = by_key(self.binds, "t")
        self.assertEqual((bind["type"], bind["mods"], bind["dispatcher"],
                          bind["arg"], bind["section"]),
                         ("bind", "SUPER", "exec", "kitty", "Essentiels"))

    def test_dispatchers_sans_arg(self):
        self.assertEqual(by_key(self.binds, "Q")["dispatcher"], "killactive")
        self.assertEqual(by_key(self.binds, "P")["dispatcher"], "pseudo")
        self.assertEqual(by_key(self.binds, "M")["dispatcher"], "exit")
        for key in ("Q", "P", "M"):
            self.assertEqual(by_key(self.binds, key)["arg"], "")

    def test_fullscreen_et_float(self):
        self.assertEqual((by_key(self.binds, "F")["dispatcher"],
                          by_key(self.binds, "F")["arg"]),
                         ("fullscreen", ""))
        self.assertEqual((by_key(self.binds, "D", "SUPER")["dispatcher"],
                          by_key(self.binds, "D", "SUPER")["arg"]),
                         ("fullscreen", "1"))
        self.assertEqual(by_key(self.binds, "V")["dispatcher"],
                         "togglefloating")

    def test_directions_et_layout(self):
        self.assertEqual((by_key(self.binds, "Z", "SUPER")["dispatcher"],
                          by_key(self.binds, "Z", "SUPER")["arg"]),
                         ("movefocus", "up"))
        self.assertEqual(
            (by_key(self.binds, "Z", "SUPER SHIFT")["dispatcher"],
             by_key(self.binds, "Z", "SUPER SHIFT")["arg"]),
            ("movewindow", "up"))
        self.assertEqual((by_key(self.binds, "R")["dispatcher"],
                          by_key(self.binds, "R")["arg"]),
                         ("layoutmsg", "togglesplit"))

    def test_flags(self):
        self.assertEqual(by_key(self.binds, "D", "SUPER CTRL")["type"],
                         "binde")
        self.assertEqual(
            (by_key(self.binds, "D", "SUPER CTRL")["dispatcher"],
             by_key(self.binds, "D", "SUPER CTRL")["arg"]),
            ("resizeactive", "30 0"))
        volume = by_key(self.binds, "XF86AudioRaiseVolume")
        self.assertEqual((volume["type"], volume["mods"]),
                         ("bindel", ""))
        self.assertEqual(by_key(self.binds, "XF86AudioMute")["type"],
                         "bindl")
        self.assertEqual(by_key(self.binds, "Super_L")["type"], "bindr")
        self.assertEqual(by_key(self.binds, "mouse:272")["type"], "bindm")
        self.assertEqual(by_key(self.binds, "mouse:273")["type"], "bindm")

    def test_souris_drag_resize(self):
        self.assertEqual((by_key(self.binds, "mouse:272")["dispatcher"],
                          by_key(self.binds, "mouse:272")["arg"]),
                         ("movewindow", ""))
        self.assertEqual((by_key(self.binds, "mouse:273")["dispatcher"],
                          by_key(self.binds, "mouse:273")["arg"]),
                         ("resizewindow", ""))

    def test_non_traduisibles_explicites(self):
        left = by_key(self.binds, "Left")
        self.assertEqual((left["dispatcher"], left["arg"]),
                         ("lua", "ws_clamp(-1)"))
        right = by_key(self.binds, "Right", "SUPER SHIFT")
        self.assertEqual((right["dispatcher"], right["arg"]),
                         ("lua", "win_clamp(1)"))
        # Génération : aucun équivalent, donc commentaire sans unbind.
        self.assertIsNone(settings._lua_dispatcher("lua", "ws_clamp(-1)"))


class TestBoucleWorkspaces(unittest.TestCase):
    def test_depliee_azerty(self):
        binds = parse("""
local mod = "SUPER"
-- ── Workspaces (touches azerty 1..5) ──
local ws_keys = { "ampersand", "eacute", "quotedbl", "apostrophe", "parenleft" }
for i, key in ipairs(ws_keys) do
    hl.bind(mod .. " + " .. key, hl.dsp.focus({ workspace = i }))
    hl.bind(mod .. " + SHIFT + " .. key, hl.dsp.window.move({ workspace = i, follow = true }))
end
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
""")
        self.assertEqual(len(binds), 10)     # gesture ignoré
        focus = [b for b in binds if b["dispatcher"] == "workspace"]
        move = [b for b in binds if b["dispatcher"] == "movetoworkspace"]
        self.assertEqual([b["key"] for b in focus],
                         ["ampersand", "eacute", "quotedbl",
                          "apostrophe", "parenleft"])
        self.assertEqual([b["arg"] for b in focus],
                         ["1", "2", "3", "4", "5"])
        self.assertEqual([b["arg"] for b in move],
                         ["1", "2", "3", "4", "5"])
        self.assertTrue(all(b["mods"] == "SUPER SHIFT" for b in move))
        self.assertTrue(all(b["section"].startswith("Workspaces")
                            for b in binds))
        # Lignes concrètes : variables de boucle substituées, toutes uniques.
        self.assertEqual(len({b["line"] for b in binds}), 10)
        self.assertIn('"ampersand"', focus[0]["line"])
        self.assertIn("workspace = 1", focus[0]["line"])


class TestRobustesseParsing(unittest.TestCase):
    def test_commentaire_explicatif_pas_une_section(self):
        binds = parse("""
local mod = "SUPER"
-- ── Essentiels ──
hl.bind(mod .. " + t", hl.dsp.exec_cmd("kitty"))
-- Super seule (relachement) = launcher, voir aussi -- ceci
hl.bind(mod .. " + Super_L", hl.dsp.exec_cmd("rofi --show drun"), { release = true })
""")
        self.assertEqual([b["section"] for b in binds],
                         ["Essentiels", "Essentiels"])
        # Le « -- » DANS la chaîne exec est préservé.
        self.assertEqual(binds[1]["arg"], "rofi --show drun")

    def test_grand_en_tete_et_multiligne(self):
        binds = parse("""
local mod = "SUPER"
-- ═══════ KEYBINDS (ancien.conf) ═══════
hl.bind(mod .. " + t",
        hl.dsp.exec_cmd("kitty -e sh -c 'echo a,b (c)'"))
""")
        self.assertEqual(len(binds), 1)
        self.assertEqual(binds[0]["section"], "KEYBINDS")
        self.assertEqual(binds[0]["arg"], "kitty -e sh -c 'echo a,b (c)'")

    def test_parenthese_dans_chaine_ne_avale_pas_la_ligne_suivante(self):
        binds = parse("""
local mod = "SUPER"
hl.bind(mod .. " + t", hl.dsp.exec_cmd("echo ("))
hl.bind(mod .. " + b", hl.dsp.exec_cmd("dolphin"))
""")
        self.assertEqual([b["arg"] for b in binds], ["echo (", "dolphin"])

    def test_doublons_ids_uniques(self):
        binds = parse("""
local mod = "SUPER"
hl.bind(mod .. " + t", hl.dsp.exec_cmd("kitty"))
hl.bind(mod .. " + t", hl.dsp.exec_cmd("kitty"))
""")
        self.assertEqual(len({b["id"] for b in binds}), 2)

    def test_id_stable_au_reformatage(self):
        a = parse('local mod = "SUPER"\n'
                  'hl.bind(mod .. " + t", hl.dsp.exec_cmd("kitty"))\n')
        b = parse('local mod = "SUPER"\n-- ── Autre section ──\n'
                  'hl.bind( mod.." + t" ,  hl.dsp.exec_cmd( "kitty" ) )\n')
        self.assertEqual(a[0]["id"], b[0]["id"])

    def test_dispatcher_inconnu_en_lua(self):
        binds = parse("""
local mod = "SUPER"
hl.bind(mod .. " + F1", hl.dsp.window.pin())
hl.bind(mod .. " + F2", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mod .. " + F3", hl.dsp.window.move({ workspace = 2, follow = false }))
""")
        self.assertEqual((binds[0]["dispatcher"], binds[0]["arg"]),
                         ("lua", "hl.dsp.window.pin()"))
        self.assertEqual((binds[1]["dispatcher"], binds[1]["arg"]),
                         ("workspace", "e+1"))
        self.assertEqual((binds[2]["dispatcher"], binds[2]["arg"]),
                         ("movetoworkspacesilent", "2"))


class TestDefautsSysteme(unittest.TestCase):
    def test_pieges_workspace_rule_et_rounding_zero(self):
        defaults = settings._lua_system_defaults("""
hl.workspace_rule({ workspace = "special:subpage", gaps_out = 16, gaps_in = 6 })
hl.window_rule({ name = "overlay", match = { title = "^(X)$" }, rounding = 0 })
hl.config({ general = { gaps_in = 5, gaps_out = 10, layout = "dwindle" },
            misc = { close_special_on_empty = false } })
hl.config({
    decoration = {
        rounding = 12,
        shadow = { enabled = false, range = 20 },
        blur = { enabled = false, size = 8 },
    },
})
hl.config({ animations = { enabled = true } })
hl.animation({ leaf = "windows", enabled = false, speed = 3.0 })
""")
        self.assertEqual(defaults, {"gaps_in": 5, "gaps_out": 10,
                                    "rounding": 12, "animations": True})

    def test_dernier_hl_config_gagne_et_valeurs_modifiees(self):
        defaults = settings._lua_system_defaults("""
hl.config({ general = { gaps_in = 5, gaps_out = 10 } })
hl.config({ decoration = { rounding = 12 } })
hl.config({ animations = { enabled = true } })
hl.config({ general = { gaps_in = 8 }, decoration = { rounding = 0 },
            animations = { enabled = false } })
""")
        self.assertEqual(defaults, {"gaps_in": 8, "gaps_out": 10,
                                    "rounding": 0, "animations": False})

    def test_repli_si_absent(self):
        self.assertEqual(settings._lua_system_defaults(""),
                         {"gaps_in": 5, "gaps_out": 10,
                          "rounding": 12, "animations": True})
        self.assertEqual(settings._lua_system_defaults(
            "-- hl.config({ general = { gaps_in = 99 } })\n")["gaps_in"], 5)

    def test_read_system_priorite_settings_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            lua = os.path.join(tmp, "hyprland.lua")
            with open(lua, "w", encoding="utf-8") as f:
                f.write("hl.config({ general = { gaps_in = 7, gaps_out = 14 },"
                        " decoration = { rounding = 9 },"
                        " animations = { enabled = false } })\n")
            saved = os.path.join(tmp, "settings.json")
            with open(saved, "w", encoding="utf-8") as f:
                json.dump({"system": {"gaps_in": 3, "animations": True}}, f)
            with mock.patch.object(settings, "HYPRLAND_LUA", lua), \
                    mock.patch.object(settings, "SETTINGS_JSON", saved):
                self.assertEqual(settings._read_system(),
                                 {"gaps_in": 3, "gaps_out": 14,
                                  "rounding": 9, "animations": True})


class TestAllerRetourDispatcher(unittest.TestCase):
    """hyprlang -> Lua (_lua_dispatcher) -> hyprlang (_dispatcher_from_lua)."""

    CAS = [
        ("exec", "kitty", "exec", "kitty"),
        ("killactive", "", "killactive", ""),
        ("exit", "", "exit", ""),
        ("workspace", "3", "workspace", "3"),
        ("movetoworkspace", "3", "movetoworkspace", "3"),
        ("movetoworkspacesilent", "3", "movetoworkspacesilent", "3"),
        ("togglespecialworkspace", "subpage",
         "togglespecialworkspace", "subpage"),
        ("movefocus", "up", "movefocus", "up"),
        ("movewindow", "left", "movewindow", "left"),
        ("movewindow", "", "movewindow", ""),          # drag souris
        ("resizeactive", "30 0", "resizeactive", "30 0"),
        ("resizewindow", "", "resizewindow", ""),      # resize souris
        ("fullscreen", "", "fullscreen", ""),
        ("fullscreen", "1", "fullscreen", "1"),
        ("togglefloating", "", "togglefloating", ""),
        ("pseudo", "", "pseudo", ""),
        ("layoutmsg", "togglesplit", "layoutmsg", "togglesplit"),
        ("alterzorder", "top", "alterzorder", "top"),
    ]

    def test_aller_retour(self):
        for dispatcher, arg, want_d, want_a in self.CAS:
            with self.subTest(dispatcher=dispatcher, arg=arg):
                lua = settings._lua_dispatcher(dispatcher, arg)
                self.assertIsNotNone(lua)
                self.assertEqual(settings._dispatcher_from_lua(lua, {}),
                                 (want_d, want_a))

    def test_non_traduisibles(self):
        self.assertIsNone(settings._lua_dispatcher("lua", "ws_clamp(-1)"))
        self.assertIsNone(settings._lua_dispatcher("movefocus", ""))
        self.assertIsNone(settings._lua_dispatcher("inconnu", "x"))


class TestVraiHyprlandLua(unittest.TestCase):
    """Parsing du fichier réel du repo + comparaison avec l'ancien .conf."""

    @classmethod
    def setUpClass(cls):
        cls.binds = settings._parse_keybinds()

    def test_67_binds_ids_uniques(self):
        # 59 lignes hl.bind dont 2 templates de boucle dépliés en 10
        # (le 67e : Super+Alt+L, fallback rofi du launcher maison).
        self.assertEqual(len(self.binds), 67)
        self.assertEqual(len({b["id"] for b in self.binds}), 67)
        self.assertTrue(all(b["section"] for b in self.binds))

    def test_binds_connus(self):
        self.assertEqual(by_key(self.binds, "t")["arg"], "kitty")
        super_l = by_key(self.binds, "Super_L")
        self.assertEqual((super_l["type"], super_l["mods"]),
                         ("bindr", "SUPER"))
        self.assertIn("rofi/scripts/launcher.sh",
                      by_key(self.binds, "L", "SUPER ALT")["arg"])
        self.assertEqual((by_key(self.binds, "Left", "SUPER")["dispatcher"],
                          by_key(self.binds, "Left", "SUPER")["arg"]),
                         ("lua", "ws_clamp(-1)"))
        self.assertEqual(by_key(self.binds, "XF86AudioRaiseVolume")["type"],
                         "bindel")
        self.assertEqual(by_key(self.binds, "mouse:272")["dispatcher"],
                         "movewindow")
        workspaces = [b for b in self.binds
                      if b["dispatcher"] in ("workspace",
                                             "movetoworkspace")]
        self.assertEqual(len(workspaces), 10)

    def test_defauts_systeme_reels(self):
        with open(settings.HYPRLAND_LUA, encoding="utf-8") as f:
            self.assertEqual(settings._lua_system_defaults(f.read()),
                             {"gaps_in": 5, "gaps_out": 10,
                              "rounding": 12, "animations": True})

    def test_aller_retour_reel_hors_lua(self):
        lua_binds = [b for b in self.binds if b["dispatcher"] == "lua"]
        self.assertEqual(len(lua_binds), 6)   # ws_clamp/win_clamp x4 + molette x2
        for bind in self.binds:
            lua = settings._lua_dispatcher(bind["dispatcher"], bind["arg"])
            if bind["dispatcher"] == "lua":
                self.assertIsNone(lua, bind)
            else:
                self.assertIsNotNone(lua, bind)


class TestMigrationOverrides(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binds = settings._parse_keybinds()

    def test_table_legacy_complete(self):
        self.assertEqual(len(settings._LEGACY_KEYBIND_IDS), 66)
        combos = {(b["type"], b["mods"], b["key"]) for b in self.binds}
        for legacy_id, combo in settings._LEGACY_KEYBIND_IDS.items():
            self.assertIn(combo, combos, legacy_id)

    def test_override_existant_preserve(self):
        # dcbb9bc9 = ancien id .conf de « bind = $mod, t, exec, kitty »,
        # présent dans settings/settings.json du repo.
        resolved = settings._resolve_overrides(
            {"dcbb9bc9": "exec, kitty -e echo TEST-OVERRIDE"}, self.binds)
        target = by_key(self.binds, "t")
        self.assertEqual(resolved,
                         {target["id"]: "exec, kitty -e echo TEST-OVERRIDE"})

    def test_inconnu_conserve_et_nouveau_gagne(self):
        target = by_key(self.binds, "t")
        resolved = settings._resolve_overrides(
            {"dcbb9bc9": "exec, ancien", target["id"]: "exec, nouveau",
             "deadbeef": "exec, orphelin"}, self.binds)
        self.assertEqual(resolved[target["id"]], "exec, nouveau")
        self.assertEqual(resolved["deadbeef"], "exec, orphelin")
        self.assertNotIn("dcbb9bc9", resolved)

    def test_generation_avec_override_legacy(self):
        with tempfile.TemporaryDirectory() as tmp:
            saved = os.path.join(tmp, "settings.json")
            with open(saved, "w", encoding="utf-8") as f:
                json.dump({}, f)      # _read_system : défauts du Lua réel
            with mock.patch.object(settings, "SETTINGS_JSON", saved):
                lua = settings._keybinds_user_lua(
                    {"keybinds": {"dcbb9bc9": "exec, kitty -e echo TEST"}})
        self.assertIn('hl.unbind("SUPER + t")', lua)
        self.assertIn('hl.bind("SUPER + t", '
                      'hl.dsp.exec_cmd("kitty -e echo TEST"))', lua)
        self.assertIn("gaps_in = 5", lua)

    def test_generation_lua_et_inconnu_commentes_sans_unbind(self):
        left = by_key(self.binds, "Left", "SUPER")
        with tempfile.TemporaryDirectory() as tmp:
            saved = os.path.join(tmp, "settings.json")
            with open(saved, "w", encoding="utf-8") as f:
                json.dump({}, f)
            with mock.patch.object(settings, "SETTINGS_JSON", saved):
                lua = settings._keybinds_user_lua({"keybinds": {
                    left["id"]: "lua, ws_clamp(-1)",
                    "deadbeef": "exec, orphelin\ncode injecte()",
                }})
        self.assertIn("-- non traduit", lua)
        self.assertNotIn('hl.unbind("SUPER + Left")', lua)
        self.assertIn("-- override ignoré (bind introuvable, id deadbeef)",
                      lua)
        self.assertNotIn("\ncode injecte()", lua)

    def test_post_migre_les_anciens_ids(self):
        with tempfile.TemporaryDirectory() as tmp:
            saved = os.path.join(tmp, "settings.json")
            with open(saved, "w", encoding="utf-8") as f:
                json.dump({"keybinds": {"dcbb9bc9": "exec, kitty"}}, f)
            user_lua = os.path.join(tmp, "keybinds-user.lua")
            target = by_key(self.binds, "b")
            with mock.patch.object(settings, "SETTINGS_JSON", saved), \
                    mock.patch.object(settings, "KEYBINDS_USER_LUA",
                                      user_lua), \
                    mock.patch.object(settings.subprocess, "run",
                                      return_value=None):
                result = settings._post_keybinds(
                    {"id": target["id"], "command": "exec, dolphin"})
            self.assertEqual(result, {"ok": True, "reloaded": False})
            with open(saved, encoding="utf-8") as f:
                written = json.load(f)["keybinds"]
            kitty = by_key(self.binds, "t")
            self.assertEqual(written, {kitty["id"]: "exec, kitty",
                                       target["id"]: "exec, dolphin"})
            with open(user_lua, encoding="utf-8") as f:
                self.assertIn('hl.bind("SUPER + b"', f.read())


if __name__ == "__main__":
    unittest.main(verbosity=2)
