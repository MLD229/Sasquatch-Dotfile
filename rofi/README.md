# 🎨 Sasquatch · Rofi

Launcher principal Super (apps + calcul instantané rofi-calc + actions maison), menu d'alimentation, thème **blur · arrondi · palette du fond d'écran**.

```
rofi/
├── themes/
│   ├── sasquatch.rasi   ← thème principal (680px, fond translucide α 0,62)
│   ├── colors.rasi      ← palette générée (entre marqueurs SASQUATCH-PALETTE)
│   └── osd.rasi         ← OSD volume/luminosité
└── scripts/
    ├── launcher.sh      ← combi : apps (drun) + calc instantané + actions
    ├── launcher-actions.py ← actions système, calcul, shell (modi « actions »)
    ├── calc-modi.sh     ← calcul maison pour scripts/calc.sh (Super+U, --eval/--copy)
    ├── icon-gen.sh      ← génère des icônes depuis les .desktop
    └── powermenu.sh     ← menu alimentation
```

---

## ⚡ Prérequis

| Paquet | Rôle |
|--------|------|
| `rofi` (2.0, fournit `rofi-wayland`) | le lanceur |
| `wl-clipboard` (`wl-copy`/`wl-paste`) | copie du résultat |
| `papirus-icon-theme` (thème `Papirus-Dark`) | thème d'icônes |
| `JetBrainsMono Nerd Font` | police |

```bash
chmod +x scripts/*.sh
```

> `rofi/` est symlinké vers `~/.config/rofi` par `install.sh`. Le thème est passé
> explicitement avec `-theme` (pas de `config.rasi`).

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
rofi -show combi \
     -modi "combi,drun,run,window,calc,actions:$HOME/.config/rofi/scripts/launcher-actions.py" \
     -combi-modes "drun,calc,actions" -combi-display-format "{text}" \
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

### Actions, calcul et commandes dans le launcher

Le calcul **instantané pendant la frappe** passe par le plugin natif
`rofi-calc` (qalc) : un modi script n'est jamais appelé pendant la frappe,
c'est le seul moyen dans rofi. `launcher.sh` ne l'ajoute au combi que si
`libcalc.so` est présent, sinon repli apps + actions. Le modi script
maison `launcher-actions.py` vit à côté des apps :

- **Actions système** : taper `reboot`, `poweroff`, `suspend`, `lock`,
  `logout` (ou redémarrer, éteindre, veille, verrouiller, déconnexion)
  fait apparaître l'action ; Entrée la lance, avec confirmation d'abord
  pour reboot, poweroff et logout.
- **Calcul instantané** : taper `2+2`, `(3+4)*5`, `sqrt(16)` affiche le
  résultat pendant la frappe (rofi-calc) ; Entrée le copie. Sans plugin,
  le calcul maison du modi actions reste dispo : Entrée affiche
  `2+2 = 4`, Entrée copie (évaluateur sans `eval`).
- **Commande shell** : `> commande` puis Entrée propose l'exécution,
  Entrée exécute (détaché du launcher). Une commande simple connue du
  PATH sans métacaractère est aussi proposée ; rien ne part jamais sans
  ce second Entrée explicite.

> ⚠️ **Limite rofi** : un modi script n'est appelé qu'à la sélection,
> jamais pendant la frappe — d'où le plugin natif pour l'instantané.
> Le launcher Quickshell maison est désactivé/archivé dans
> `_archive/launcher-quickshell/` (décision Moha 2026-12-31), rien effacé.

---

## ⌨️ Super+U — calculatrice

`~/.config/scripts/calc.sh` (→ `scripts/calc.sh` du dotfile) ouvre un
`rofi -dmenu` piloté par `rofi/scripts/calc-modi.sh` (évaluateur maison) : on tape
l'expression, Entrée calcule et copie le résultat, les 5 derniers calculs
sont reproposés. Super+U alors que la fenêtre est ouverte = toggle
(pid vérifié avant `kill`). Le calcul pendant la frappe, lui, vit dans le
launcher rofi (plugin rofi-calc ci-dessus).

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
