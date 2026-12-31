# 🎨 Sasquatch · Rofi

Launcher (apps + actions + calcul maison), menu d'alimentation, thème **blur · arrondi · palette du fond d'écran**.

```
rofi/
├── themes/
│   ├── sasquatch.rasi   ← thème principal (680px, fond translucide α 0,62)
│   ├── colors.rasi      ← palette générée (entre marqueurs SASQUATCH-PALETTE)
│   └── osd.rasi         ← OSD volume/luminosité
└── scripts/
    ├── launcher.sh      ← combi : apps (drun) + actions (modi script maison)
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
     -modi "combi,drun,run,window,actions:$HOME/.config/rofi/scripts/launcher-actions.py" \
     -combi-modes "drun,actions" -combi-display-format "{text}" \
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

Le modi script maison `launcher-actions.py` vit dans le combi, à côté des
apps, sans outil tiers (ni plugin rofi-calc, ni qalc) :

- **Actions système** : taper `reboot`, `poweroff`, `suspend`, `lock`,
  `logout` (ou redémarrer, éteindre, veille, verrouiller, déconnexion)
  fait apparaître l'action ; Entrée la lance, avec confirmation d'abord
  pour reboot, poweroff et logout.
- **Calcul** : taper `2+2`, `(3+4)*5`, `sqrt(16)`, `2^10`, `pi*2` puis
  Entrée affiche `2+2 = 4` en tête ; Entrée copie le résultat.
  Évaluateur maison sans `eval` : `+ - * / % ^`, parenthèses, décimaux
  (virgule française acceptée), constantes `pi`/`e`/`tau`, fonctions
  `sqrt sin cos tan log ln abs round floor ceil`.
- **Commande shell** : `> commande` puis Entrée propose l'exécution,
  Entrée exécute (détaché du launcher). Une commande simple connue du
  PATH sans métacaractère est aussi proposée ; rien ne part jamais sans
  ce second Entrée explicite.

> ⚠️ **Limite rofi** : un modi script n'est appelé qu'à la sélection ou
> sur entrée personnalisée (`ROFI_RETV=2`), jamais pendant la frappe.
> Le résultat de calcul s'affiche donc après Entrée, pas en direct —
> c'est le prix de ne dépendre d'aucun plugin natif. À confirmer chez
> Moha : dans le combi, Entrée sur un calcul sans app correspondante
> doit bien arriver au modi actions en entrée personnalisée.

---

## ⌨️ Super+U — calculatrice

`~/.config/scripts/calc.sh` (→ `scripts/calc.sh` du dotfile) ouvre un
`rofi -dmenu` piloté par `rofi/scripts/calc-modi.sh` (évaluateur maison) : on tape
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
