<div align="center">
    <h1>【 Sasquatch-Dotfile 】</h1>
    <h3>Hyprland dotfiles — Arch Linux · thème adaptatif</h3>
</div>

<div align="center">

![](https://img.shields.io/github/last-commit/MLD229/Sasquatch-Dotfile?style=for-the-badge&color=FF9E64&logoColor=D9E0EE&labelColor=292324)
![](https://img.shields.io/github/stars/MLD229/Sasquatch-Dotfile?style=for-the-badge&logo=andela&color=FFB686&logoColor=D9E0EE&labelColor=292324)
[![](https://img.shields.io/github/repo-size/MLD229/Sasquatch-Dotfile?color=CAC992&label=SIZE&logo=googledrive&style=for-the-badge&logoColor=D9E0EE&labelColor=292324)](https://github.com/MLD229/Sasquatch-Dotfile)
![](https://img.shields.io/github/issues/MLD229/Sasquatch-Dotfile?style=for-the-badge&color=8BD5CA&logoColor=D9E0EE&labelColor=292324)

</div>

<div align="center">
    <h2>• overview •</h2>
</div>

<details>
  <summary>Notable features</summary>

  - **Thème adaptatif** — le fond d'écran pilote toutes les couleurs (barre Quickshell `cc/bar`, kitty, bordures, hyprlock, mako, rofi, panneaux)
  - **Interface localisée** — barre Quickshell et hyprlock en hiragana, workspaces `いち`〜`じゅう`, toggle FR
  - **Panneaux Quickshell faits main** — Control Center (perf + musique + égaliseur), Settings, Sidebar IA 愛子, Playlist MPD
  - **Widgets sur le fond d'écran** — hôte `sasquatch-bg` installé et démarré par `install.sh`, wallpaper par défaut au premier boot, ajout/placement via le Control Center (Studio : aperçu par hôte, sélection, scroll, placement par hôte, chevauchement CC refusé)
  - **IA locale avec vision (optionnelle, en développement)** — llama.cpp + Qwen2.5-VL, capture de zone → description ; CUDA et les dépendances sont **skippables** à l'installation
  - **MPD local** — socket user isolé, now-playing partout, cava synchronisé, Shazam intégré
  - **Raccourcis éditables** depuis le panneau Settings (67 binds, sans toucher aux fichiers)

</details>

<details>
  <summary>Installation</summary>

```bash
git clone https://github.com/MLD229/Sasquatch-Dotfile.git
cd Sasquatch-Dotfile
bash install.sh
```

Redémarre ta session après l'installation. Au premier boot, un wallpaper
par défaut est appliqué (palette générée) et l'hôte de widgets fond
`sasquatch-bg` démarre : les widgets placés via le Control Center
s'affichent sur le bureau dès l'installation.

> **IA locale (aiko/, `Super+N`) : optionnelle.** `install.sh` demande
> confirmation avant `llama.cpp-cuda` (build AUR long, CUDA) — réponds `N`
> pour la skipper tant que l'IA n'est pas build. Le reste s'installe sans
> bloquer (un échec de paquet ne stoppe plus le câblage).

<details>
  <summary>⚠️ Réseau (machine neuve)</summary>

`install.sh` détecte d'abord le gestionnaire réseau actuel, en lecture
seule. NetworkManager présent = conservé tel quel, rien n'est remplacé.
Sans gestionnaire complet, il propose explicitement `iwd` +
`systemd-networkd` et déploie avant activation le DHCP
`/etc/systemd/network/20-sasquatch-{wlan,ether}.network` (`DHCP=yes`),
sans écraser une config existante (sauvegarde horodatée si différente).
Rollback : `sudo systemctl disable --now iwd systemd-networkd` puis
`sudo rm /etc/systemd/network/20-sasquatch-*.network`.
</details>

</details>

<details>
  <summary>Software overview</summary>

| Software | Purpose |
| ------------- | ------------- |
| [Hyprland](https://github.com/hyprwm/Hyprland) | The compositor (window manager) |
| `cc/bar` (Quickshell) | Barre verticale — localisée, toggle FR (waybar archivée dans `_archive/waybar/`, plus utilisée) |
| [Quickshell](https://github.com/Quickshell/Quickshell) | Widget system — Control Center, Settings, Aiko, Playlist, wallpaper picker |
| [Rofi](https://github.com/lbonn/rofi) | Launcher fallback (Super+Alt+L), powermenu, OSD, aide-mémoire |
| [Mako](https://github.com/emersion/mako) | Notifications |
| [Fcitx5 + Mozc](https://github.com/fcitx/fcitx5) | Japanese input method (IME, `Ctrl+Espace` / `Super+Espace`) |
| [Kitty + Fish + Starship](https://github.com/kovidgoyal/kitty) | Terminal / Shell / Prompt |
| [Hyprlock / Hypridle](https://github.com/hyprwm/hyprlock) | Lock screen (musique) / idle |
| [MPD + cava + songrec](https://musicpd.org/) | Local music server + equalizer + Shazam |
| [OpenTabletDriver](https://github.com/OpenTabletDriver/OpenTabletDriver) | Tablet (service user) |

- Liste exhaustive des dépendances : `requirements` (source de vérité, synchro avec install.sh).

</details>

<div align="center">
    <h2>• screenshots •</h2>
</div>

### 🎨 Thème adaptatif (v2)

**Le wallpaper pilote toute l'interface — horloge flottante... 
![image](screenshots/adaptative-v2-betta.png)

**Kitty + fastfetch — terminal et prompt synchronisés sur la palette sombre**
![image](screenshots/adaptative-v2-fastfetch.png)

### 🧡 Ambiance

**Ancienne waybar (archivée, capture historique) — barre épurée aux teintes adaptatives**
![image](screenshots/ambre-waybar.png)

**Terminal re-teinté — fastfetch affiche la palette active (bloc SASQUATCH-PALETTE)**
![image](screenshots/ambre-fastfetch.png)

**Sélecteur de fonds d'écran (`Super+Y`) — grille + bouton 🎲 ; changer l'image re-teinte toute l'interface**
![image](screenshots/ambre-wallpaper-picker.png)

**Panneau Settings (`Super+I`) — veille, apparence, horloge, raccourcis éditables, système**
![image](screenshots/ambre-settings.png)

### 🇯🇵 Interface localisée

**Workspaces nommés — `いち`〜`じゅう` renommés à chaud, date du jour en hiragana**
![image](screenshots/japonais-piliers.png)

**Ancienne waybar localisée (archivée, capture historique) — labels hiragana + tooltips**
![image](screenshots/japonais-waybar.png)

### 🛠️ Widgets & outils

**Control Center (`Super+G`) — dashboard temps réel CPU/RAM/GPU/VRAM, now-playing MPD avec pochette, égaliseur cava synchronisé**
![image](screenshots/cc-dashboard.png)

**Control Center compact — contrôles musique + infos système au premier coup d'œil**
![image](screenshots/cc-compact.png)

**Dolphin + playlist MPD (`Super+P`) — playlist cliquable, toggles random/repeat/single, recherche**
![image](screenshots/dolphin-playlist.png)

**Mise à jour en un clic** — bouton « Mettre à jour » dans CC Système (ou taper `update` dans le launcher) : pull fast-forward seulement, relink, redémarrage des services Sasquatch, doctor, sans fermer la session. Terminal : `scripts/update.sh [--dry-run|--no-restart|--session]`.

**Aide-mémoire des raccourcis (`Super+,`) — tous les binds dans un launcher rofi**
![image](screenshots/rofi-raccourcis.png)

<details>
  <summary>Keybinds</summary>

Source de vérité : `hypr/hyprland.lua` (parsé par Settings → RACCOURCIS ;
les anciens `hypr/keybinds.conf` et `hypr/conf.d/*.conf` sont archivés dans `_archive/hypr-conf/`).

<details>
  <summary>Here's an image, just in case:</summary>

![image](screenshots/rofi-raccourcis.png)

</details>

| Touche | Action |
|--------|--------|
| **Super** (seule) | Launcher rofi : apps, calcul instantané (rofi-calc), actions, `> commande` (toggle) |
| **Super + Alt + L** | Launcher rofi (secours, même launcher) |
| **Super + ,** | Aide-mémoire des raccourcis (toggle) |
| **Super + T / W / E / O** | Terminal / Brave / Dolphin / VS Code |
| **Super + G / I / N** | Control Center / Settings / Sidebar Aiko |
| **Super + U / V** | Calculatrice maison (évaluateur sans outil tiers) / Presse-papier (cliphist) |
| **Super + C** | Sidebar Quickshell (slide bar) |
| **Super + B** | Bluetooth (blueman, wrapper anti-crash) |
| **Super + L / Escape** | Verrouiller / Powermenu |
| **Super + Q / Shift+M** | Fermer la fenêtre / Quitter la session |
| **Super + F / D** | Fullscreen / Agrandir |
| **Super + P / Shift+P** | Playlist MPD / Pseudo-tiling |
| **Super + R** | Toggle split |
| **Super + J** | Masquer/afficher la barre Quickshell (`cc/bar`) |
| **Super + X** | Afficher le bureau (showdesktop) |
| **Super + Shift+V** | Libre/flottant |
| **Super + S / Alt+S** | Subpage (special workspace) : toggle / envoyer la fenêtre active dedans |
| **Super + H** | Obsidian (toggle, float) |
| **Super + Z / Shift+Z / Ctrl+Z** | Focus / déplacer / resize (Z,S,Q,D = haut,bas,gauche,droite) |
| **Super + 1..5 / Shift+1..5** | Workspace / déplacer vers workspace |
| **Super + ←/→ / molette** | Workspace précédent/suivant (borné 1–10, sans boucle) ; **Super+Shift+←/→** déplace la fenêtre active de même |
| **Super + Y** | Sélecteur de fonds d'écran (thème dynamique) |
| **Ctrl+Espace / Super+Espace** | Bascule IME japonais (TriggerKeys fcitx5) |
| **XF86Audio\*** / **XF86MonBrightness\*** | Volume / luminosité + OSD |
| **Print / Super+Print** | Screenshot plein écran / zone |

</details>

<details>
  <summary>Thème dynamique</summary>

Le fond d'écran pilote les couleurs de **toute** l'interface : barre Quickshell, kitty,
bordures Hyprland, hyprlock, mako, rofi, CC, settings, fastfetch.

- `scripts/theme-apply.py` extrait la palette (PIL) — fond sombre teinté, texte
  clair, accent = couleur vive du fond, accent2 = complémentaire.
- `scripts/theme-apply.sh` orchestre (verrou `flock`, rechargements sans flash).
- Zones retintées entre markers `SASQUATCH-PALETTE-BEGIN/END` dans 6 fichiers (kitty, hyprlock, mako, rofi, fastfetch, CC), plus `hypr/theme.lua` généré pour les bordures.
- **Chaîne d'application** : le picker (`Super+Y`) et `./set-wall.sh <image>`
  passent par `cc/apply-wallpaper.sh` (hyprpaper direct, plus de dépendance
  waypaper) qui enchaîne `theme-apply.sh`. `~/.config/waypaper/config.ini`
  ne sert plus que de mémoire (dossier du picker + fond courant).

</details>

<details>
  <summary>Modules Quickshell</summary>

**🎛️ Control Center — `Super+G`**
Dashboard temps réel : CPU/RAM/GPU/VRAM/températures/réseau, now-playing MPD
(pochette, seek, contrôles), **égaliseur cava synchronisé** sur la sortie audio
réelle, **Music Finder** (8 s de capture PipeWire → Shazam via songrec),
screenshot (zone/plein écran/fenêtre). Backend Python 100 % stdlib, service
systemd user permanent (`sasquatch-cc`, logs : `journalctl --user -u sasquatch-cc`).
**Studio widgets** : ajouter, placer et personnaliser les widgets du fond
d'écran depuis le CC — aperçu par hôte (fond / CC), sélection et scroll,
placement par hôte avec écran pris en compte partout, chevauchement avec le
CC refusé proprement. L'hôte fond `sasquatch-bg` est installé et activé par
`install.sh` (filet au login dans autostart), wallpaper par défaut au
premier boot.

**⚙️ Panneau Settings — `Super+I`**
Sections : **VEILLE** (timeouts hypridle), **APPARENCE** (palette auto/manuelle),
**HORLOGE** (format hyprlock ; les anciens champs waybar sont sans effet, waybar étant archivée), **RACCOURCIS** (67 binds éditables, parsés depuis `hypr/hyprland.lua` →
overrides dans `hypr/keybinds-user.lua`), **CONTROL PANEL**, **SYSTÈME** (gaps,
rounding, animations). Sauvegarde automatique dans `settings/settings.json`.

**🤖 Sidebar 愛子 Aiko — `Super+N`**
Chat IA **locale** avec vision : llama-server (llama.cpp CUDA) + Qwen2.5-VL-3B
GGUF, backend stdlib (SSE), capture de zone → vision, historique autosave.
Lazy : ne tourne que si la sidebar est ouverte. Setup : `aiko/installer.sh`.
**Optionnelle** : CUDA et les dépendances sont skippables à l'installation
(l'IA n'est pas encore build — réponds NON au prompt `llama.cpp-cuda`).

**🎵 Playlist MPD — `Super+P`**
Toggles random/repeat/single, liste cliquable, recherche/ajout, dossier musique.
MPD isolé par utilisateur (socket unix, pas de port TCP partagé).

</details>

<details>
  <summary>Structure</summary>

```
Sasquatch-Dotfile/
├── aiko/          ← Sidebar 愛子 — chat IA locale + vision (Super+N)
│                   backend Python stdlib (8791) + llama-server (8792, lazy)
├── cc/            ← Control Center (Super+G) : dashboard perf, now-playing,
│                   Shazam, screenshot, Studio widgets ; service `sasquatch-cc`,
│                   hôte fond `sasquatch-bg` (widgets sur le bureau)
├── fastfetch/     ← logo + palette dynamique (bloc SASQUATCH-PALETTE)
├── fcitx5/        ← IME japonais (bascule Ctrl+Espace, optionnel)
├── fish/          ← config.fish (alias, MPD_HOST socket user)
├── hypr/          ← hyprland.lua (source unique), hypridle/hyprlock/
│                   hyprpaper.conf + scripts (autostart, lock-ja, media-ctl…)
├── install.sh     ← installateur (symlinks + paquets + services)
├── kitty/ mako/   ← thèmes (bloc SASQUATCH-PALETTE)
├── mpd/           ← lecteur local, socket user + fifo CC Capture
├── pl/            ← Playlist MPD (Super+P) : random/repeat/single, recherche
├── rofi/          ← themes/ (sasquatch, osd, colors) + scripts (launcher, powermenu)
├── scripts/       ← theme-apply, volume, brightness, screenshot, calc, clipboard…
├── settings/      ← Panneau Settings (Super+I) : veille, apparence, horloge,
│                   raccourcis, système — sauvegarde auto
├── starship.toml
├── subpage/       ← Subpage (Super+S) : special workspace + décoration Quickshell
├── themes/        ← GTK + Qt (voir settings.ini/kdeglobals pour les thèmes demandés)
├── docs/          ← briefs/rapports historiques des sessions de dev (non maintenus)
├── mimeapps.list  ← applications par défaut (types MIME)
├── requirements   ← liste des dépendances (source de vérité avec install.sh)
├── screenshots/   ← captures du README
├── Sasquatch-Files/ ← vault de documentation historique (144 fichiers, non maintenu)
├── set-wall.sh    ← changer le fond + appliquer le thème en une commande
├── tests/         ← tests garde/token des serveurs locaux
├── _archive/      ← ancien code conservé en retour arrière (waybar, hypr-conf) — non utilisé
└── wp/            ← Sélecteur de fonds d'écran (Super+Y) : grille + 🎲 aléatoire
```

</details>

<details>
  <summary>Vérifier avant de pousser (CI locale)</summary>

```sh
scripts/ci.sh                   # headless : suites Python, py_compile, bash -n
scripts/ci.sh --full            # + Quickshell/Hyprland réels (intrusif)
scripts/ci.sh --install-hook    # hook pre-push ; n'écrase pas un hook existant
```

Code ≠ 0 au moindre échec ; chaque suite est listée OK, FAIL ou SKIP avec sa raison.

</details>

<details>
  <summary>Veille / suspend (NVIDIA)</summary>

Gel GPU au réveil corrigé par `scripts/fix-suspend.sh` (à lancer en `sudo`) :
`nvidia_drm.modeset=1` (GRUB), `NVreg_PreserveVideoMemoryAllocations=1`
(modprobe) et services `nvidia-suspend` / `nvidia-resume` / `nvidia-hibernate`.

</details>
