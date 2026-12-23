# 🎨 Sasquatch · Rofi

Launcher (apps + calculatrice), menu d'alimentation, thème **blur · arrondi · palette du fond d'écran**.

```
rofi/
├── themes/
│   ├── sasquatch.rasi   ← thème principal (680px, fond translucide α 0,62)
│   ├── colors.rasi      ← palette générée (entre marqueurs SASQUATCH-PALETTE)
│   └── osd.rasi         ← OSD volume/luminosité
└── scripts/
    ├── launcher.sh      ← mode combi : apps (drun) + calcul (plugin rofi-calc)
    ├── calc-modi.sh     ← calcul qalc pour scripts/calc.sh (Super+U, --eval/--copy)
    ├── icon-gen.sh      ← génère des icônes depuis les .desktop
    └── powermenu.sh     ← menu alimentation
```

---

## ⚡ Prérequis

| Paquet | Rôle |
|--------|------|
| `rofi` (2.0, fournit `rofi-wayland`) | le lanceur |
| `rofi-calc` | **plugin natif** du mode `calc` (résultat pendant la frappe) |
| `libqalculate` (`qalc`) | moteur de calcul, appelé par le plugin |
| `wl-clipboard` (`wl-copy`/`wl-paste`) | copie du résultat |
| `papirus-icon-theme` (thème `Papirus-Dark`) | thème d'icônes |
| `JetBrainsMono Nerd Font` | police |

```bash
chmod +x scripts/*.sh
```

> `rofi/` est symlinké vers `~/.config/rofi` par `install.sh`. Le thème est passé
> explicitement avec `-theme` (pas de `config.rasi`).

### Plugin rofi-calc sans root

Le plugin est extrait du paquet officiel `extra/rofi-calc` dans
`~/.local/lib/rofi/libcalc.so` (pas besoin de `sudo pacman`). `launcher.sh`
le cherche d'abord dans `/usr/lib/rofi` (paquet installé), puis
`~/.local/lib/rofi`, puis `/usr/lib64/rofi`, et charge le premier dossier
contenant vraiment `libcalc.so` via `-plugin-path` (le Super+U de
`scripts/calc.sh` passe par `calc-modi.sh` + `qalc`, sans plugin).

`qalc` vit dans `/usr/sbin`, absent du PATH d'une session Hyprland : sans
`export PATH="/usr/sbin:/sbin:$PATH"`, le plugin ne calcule **rien** (liste
muette).

---

## 🔧 Utilisation

```bash
# Launcher : apps + calcul, une seule fenêtre
./scripts/launcher.sh

# Menu alimentation
./scripts/powermenu.sh

# Générateur d'icônes
./scripts/icon-gen.sh | rofi -dmenu -show-icons -theme themes/sasquatch.rasi
```

### Launcher — recherche d'applications

```bash
rofi -plugin-path "$HOME/.local/lib/rofi" \
     -show combi \
     -modi "combi,drun,run,window,calc" \
     -combi-modes "drun,calc" -combi-display-format "{text}" \
     -matching normal -sort -sorting-method fzf \
     -drun-match-fields "name,generic,exec,categories,keywords" \
     -no-drun-show-actions \
     -theme themes/sasquatch.rasi -show-icons -icon-theme Papirus-Dark
```

- `-matching normal` + `-sorting-method fzf` : résultats pertinents (taper `chro`
  ne renvoie que Google Chrome, au lieu de Sober/Brave/Tor avec `fuzzy`).
- `-drun-match-fields` : on cherche aussi dans `exec`/`categories`/`keywords`.
- `-no-drun-show-actions` : supprime les entrées « New Window / New Incognito »
  déclarées par Brave.
- `-combi-display-format "{text}"` : sinon chaque ligne est préfixée du nom du mode.

### Calculatrice dans le launcher

C'est le **modi natif** du plugin (`-modi calc`), pas un script : le plugin
recalcule à chaque frappe. Taper `2+2` affiche `Result: 2+2 = 4` en tête de
liste, avant les apps. Entrée copie le résultat (`-calc-command … wl-copy`).

> ⚠️ **Un mode script ne peut PAS faire ça** : `rofi-script(5)` — « Rofi calls
> the executable without arguments on startup ». rofi 2.0 n'appelle le script
> qu'une fois, il ne lui transmet pas la requête tapée. Un `calc-modi.sh`
> n'affiche donc jamais de résultat en direct : il faut le plugin natif.

> ⚠️ **Ne jamais remettre `children: [ inputbar, listview ]` dans `mainbox`** :
> mesuré, cette liste explicite fait disparaître la ligne `Result: …` du plugin.
> L'ordre par défaut (inputbar, message, listview) l'affiche correctement.

---

## ⌨️ Super+U — calculatrice

`~/.config/scripts/calc.sh` (→ `scripts/calc.sh` du dotfile) ouvre un
`rofi -dmenu` piloté par `rofi/scripts/calc-modi.sh` (`qalc`) : on tape
l'expression, Entrée calcule et copie le résultat, les 5 derniers calculs
sont reproposés. Super+U alors que la fenêtre est ouverte = toggle
(pid vérifié avant `kill`). Le calcul pendant la frappe, lui, vit dans le
launcher (modi natif ci-dessus).

---

## 🧹 Doublons / bruit dans la liste

- **Actions** (« New Window », « New Incognito ») : `-no-drun-show-actions`.
- Ne pas toucher aux entrées déjà en `NoDisplay=true` (Chrome, `krita_*`) :
  elles ne s'affichent pas.

---

## 🔑 Keybinds réels (hypr/hyprland.lua, source unique)

```lua
-- Super seule (relâchement) = launcher rofi (toggle)
hl.bind(mod .. " + Super_L", hl.dsp.exec_cmd("pkill rofi || ~/.config/rofi/scripts/launcher.sh"), { release = true })
-- Super+U = calculatrice (toggle) ; Super+C = sidebar Quickshell
hl.bind(mod .. " + U", hl.dsp.exec_cmd("~/.config/scripts/calc.sh"))
hl.bind(mod .. " + C", hl.dsp.exec_cmd("~/.config/cc/sidebar/sidebar.sh"))
-- Super+virgule = aide-mémoire des raccourcis
hl.bind(mod .. " + comma", hl.dsp.exec_cmd("pkill rofi || ~/.config/scripts/keybinds-reminder.sh"))
-- Powermenu
hl.bind(mod .. " + Escape", hl.dsp.exec_cmd("~/.config/rofi/scripts/powermenu.sh"))
```

> ⚠️ rofi 2.0 : `-no-custom` + stdin vide → sortie immédiate (menu vide).
> Les scripts qui pipent une liste (clipboard.sh, keybinds-reminder.sh)
> testent donc l'entrée AVANT d'appeler rofi.
