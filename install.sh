#!/bin/bash

# ─────────────────────────────────────────
#   Sasquatch-Dotfile — install.sh
#   Adapté pour une fresh install Hyprland
#   v1.2 — paquets résilients (échec non bloquant) + flags --no-packages/--yes
# ─────────────────────────────────────────
#   Quelques prompts interactifs (install paquets, écrasement
#   symlinks, chsh) : répondre Y / Entrée pour laisser faire.
# ─────────────────────────────────────────

set -uo pipefail

DOTDIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CONFIG="$HOME/.config"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m'

info()    { echo -e "${BLUE}[INFO]${NC}  $1"; }
success() { echo -e "${GREEN}[OK]${NC}    $1"; }
warning() { echo -e "${YELLOW}[WARN]${NC}  $1"; }
error()   { echo -e "${RED}[ERROR]${NC} $1"; }
header()  { echo -e "\n${BOLD}${BLUE}━━━ $1 ━━━${NC}"; }
# Fonctions testables (link sauvegardé, détection GPU lecture seule).
# shellcheck source=install-lib.sh
source "$DOTDIR/install-lib.sh"
# Manifeste des liens/sauvegardes créés (rollback : scripts/rollback.sh).
SASQUATCH_MANIFEST="${SASQUATCH_MANIFEST:-$HOME/.local/state/sasquatch/install-manifest.tsv}"

# ─── Arguments ───────────────────────────
# install.sh [--clean|-c] [--no-packages] [--yes|-y]
#   --clean        : sauvegarde ~/.config → ~/.config.backup-<date> PUIS vide le
#                    dossier pour une réinstallation propre. À utiliser sur une
#                    machine/compte qui a déjà une vieille config (ex. test après
#                    une restructuration du repo) — sinon les symlinks existants
#                    ne sont pas remplacés et les nouvelles features manquent.
#   --no-packages  : saute l'installation des paquets (test du CÂBLAGE :
#                    symlinks, services user, permissions — rien ne bloque sur
#                    un build AUR long comme llama.cpp-cuda). Aucun effet
#                    système : pas de sudo (logind, services système) ni de
#                    chsh, seulement des avertissements pour ce qui est sauté.
#   --yes|-y       : OUI automatique aux prompts à défaut OUI seulement
#                    (non-interactif). Ne consent JAMAIS à la place de
#                    l'utilisateur pour le build IA (défaut NON, sauté) ni
#                    pour --clean (confirmation explicite toujours demandée).
CLEAN=0
NO_PACKAGES=0
ASSUME_YES=0
DRY_RUN=0
for arg in "$@"; do
    case "$arg" in
        --clean|-c) CLEAN=1 ;;
        --no-packages) NO_PACKAGES=1 ;;
        --yes|-y) ASSUME_YES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        -h|--help)
            echo "Usage : bash install.sh [--clean|-c] [--no-packages] [--yes|-y] [--dry-run]"
            echo "  --dry-run      : affiche le plan (paquets, liens, effets système), ne modifie rien"
            echo "  --clean        : backup ~/.config → ~/.config.backup-<date> puis réinstall propre"
            echo "  --no-packages  : saute les paquets, sans sudo ni chsh (test câblage)"
            echo "  --yes|-y       : OUI aux prompts à défaut OUI ; jamais l'IA ni --clean"
            exit 0
            ;;
        *) error "Argument inconnu : $arg (voir --help)"; exit 1 ;;
    esac
done
[ "$DRY_RUN" = 1 ] && { SASQUATCH_MANIFEST=""; header "DRY-RUN — plan seulement, aucune modification"; }

# Prompt OUI par défaut (Entrée = OUI) — courte-circuité par --yes, sauf si
# le 2e argument vaut "explicit" : --yes ne consent alors pas à la place de
# l'utilisateur (réservé à --clean, qui déplace ~/.config).
confirm_yes() { # confirm_yes "message" [explicit]
    if [ "$ASSUME_YES" = 1 ] && [ "${2:-}" != "explicit" ]; then return 0; fi
    ask_yn "$1" yes "${2:-}"
}

# Prompt NON par défaut (Entrée = NON) — pour les options skippables (IA locale).
# --yes ne le transforme PAS en OUI : le défaut NON est conservé sans prompt
# (un build AUR long ne doit jamais partir d'un flag d'automatisation).
confirm_no() { # confirm_no "message"
    if [ "$ASSUME_YES" = 1 ]; then
        info "--yes : défaut NON conservé, sans prompt — $1"
        return 1
    fi
    ask_yn "$1" no
}

# Si --clean : backup complet puis dossier vide (réinstall propre).
if [ "$CLEAN" = 1 ] && [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] --clean : sauvegarderait ~/.config puis réinstallation propre (confirmation explicite requise)"
elif [ "$CLEAN" = 1 ]; then
    header "Nettoyage de l'ancienne configuration"
    TS="$(date +%Y%m%d-%H%M%S)"
    BACKUP="$CONFIG.backup-$TS"
    if [ -e "$CONFIG" ]; then
        if [ -e "$BACKUP" ]; then
            error "$BACKUP existe déjà — nettoyage refusé (mv y imbriquerait la config). Renomme-le puis relance."
            exit 1
        elif confirm_yes "Sauvegarder $CONFIG → $BACKUP puis vider ?" explicit; then
            if ! mv "$CONFIG" "$BACKUP"; then
                error "Sauvegarde de $CONFIG impossible — rien n'a été déplacé, installation interrompue."
                exit 1
            fi
            mkdir -p "$CONFIG"
            success "Ancienne config sauvegardée : $BACKUP"
            info "~/.config vidé — installation propre en cours..."
        else
            warning "Nettoyage annulé — installation sur la config existante (risque : anciennes features)"
        fi
    else
        success "Pas de ~/.config existant — rien à nettoyer"
    fi
fi

# ─── yay (AUR seulement) ───────────────
# Plus de bootstrap automatique (audit supply-chain 2026-12-30) : installer
# yay = exécuter un PKGBUILD AUR, un choix manuel. Les paquets officiels
# passent par pacman directement ; sans yay, seuls les groupes AUR
# (consentement explicite) sont sautés.
header "Vérification de yay (groupes AUR seulement)"
if command -v yay &>/dev/null; then
    success "yay présent"
else
    warning "yay absent — groupes AUR sautés. Pour les activer : installer yay manuellement (https://aur.archlinux.org/packages/yay) puis relancer."
fi

# ─── Dépendances ───────────────────────
header "Installation des dépendances"

# Groupes de paquets (même set que requirements — source de vérité).
#   ESSENTIEL : base desktop — sans eux, pas de session utilisable.
#   FEATURES  : CC + panneaux Quickshell (Super+G/Y/P/I/N), musique, OCR.
#   OPTIONNEL : AUR longs/fragiles ou features indépendantes (tablette).
#   IA LOCALE (Aiko) : SKIPPABLE — prompt dédié plus bas, défaut NON
#   (l'IA n'est pas encore build ; llama.cpp-cuda = build AUR long).
# Un échec de paquet ne bloque plus le reste (avant, yay -S ... || exit 1
# → le premier paquet qui échouait annulait le câblage complet : symlinks,
# services, permissions, hook waypaper, .desktop brave).

PKGS_ESSENTIAL=(
    ttf-jetbrains-mono-nerd

    eza
    bat
    brightnessctl
    playerctl
    mpc                     # client MPD (autostart.sh : mpc clear au boot)
    libqalculate       # backend qalc du plugin rofi-calc (launcher Super)
    python-pillow

    # Presse-papier (clipboard.sh, SUPER+V) + captures (grim/slurp)
    cliphist
    wl-clipboard
    grim
    slurp
    libnotify

    # Réseau / BT
    iwd
    bluez
    bluez-utils
    blueman
    dolphin

    # Son (pipewire-pulse + pavucontrol)
    pipewire-pulse
    pavucontrol
    mpv                     # lecteur par défaut audio/vidéo (mimeapps : mp3, mp4…)

    # Icônes / curseurs / thèmes (rofi + env.conf)
    papirus-icon-theme
    bibata-cursor-theme
    catppuccin-gtk-theme-mocha
    qt5ct
    kvantum

    # Portail XDG (partage d'écran, dialogues)
    xdg-desktop-portal-hyprland

    # Éditeur par défaut (config.fish EDITOR)
    neovim

    # Navigateur par défaut (décision Moha 2026-12-30) : Firefox, officiel.
    # Brave (brave-bin, AUR) est en option AUR plus bas, consentement distinct.
    firefox

    rofi
    rofi-calc         # plugin modi « calc » du launcher (Super = apps + calcul)
    mako

    hyprland
    hyprpaper
    hyprlock
    hypridle

    kitty
    fish
    starship
    fastfetch

    xdg-user-dirs
    xdg-utils

    pipewire
    wireplumber

    polkit-gnome

    qt5-wayland
    qt6-wayland

    noto-fonts
    noto-fonts-emoji

    # IME japonais (fcitx5 + mozc) — bascule Ctrl+Shift+1
    fcitx5
    fcitx5-mozc
    fcitx5-configtool
    fcitx5-gtk
    fcitx5-qt
    noto-fonts-cjk

)

# Matériel NVIDIA : installé seulement si un GPU NVIDIA est détecté
# (détection lecture seule /sys, voir install-lib.sh). Sur VM ou autre GPU,
# ces paquets sont sautés sans échec.
PKGS_HARDWARE_NVIDIA=(
    nvidia-utils            # nvidia-smi (metrics.py)
    libva-nvidia-driver     # décodage VA-API NVIDIA
)

PKGS_FEATURES=(
    # Control Center (Super+G, cc/) — UI Quickshell + backend python
    quickshell
    mpd                     # lecteur local + fifos (cava + finder) — REQUIS par le CC
    cava                    # égaliseur synchronisé (fifo raw)
    alsa-utils              # arecord (micro, Music Finder)
    songrec                 # reconnaissance Shazam (Music Finder)
    tesseract               # OCR écran (cc/ocr.sh)
    tesseract-data-fra      # langue française pour tesseract
    curl                    # healthcheck serveur (cc/cc.sh)
    jq                      # parsing JSON (lock-media.sh au lock, scripts)
    ffmpeg                  # fallback finder (si pw-record absent)
    zenity                  # sélecteurs « Parcourir » (wp Super+Y, pl Super+P, cc)

    # ── Slide bar (Super+U, cc/sidebar) ──────────────────────────────────
    # UI Quickshell + backend Python (port 8778). Les dépendances déjà
    # listées plus haut couvrent le reste (mako, cliphist, wl-clipboard,
    # grim, brightnessctl, playerctl, quickshell).
    hyprsunset              # mode « lumière bleue » (filtre anti-bleu Hyprland)
    power-profiles-daemon   # mode « gaming » : powerprofilesctl = performance

)

PKGS_OPTIONAL=(
    code                    # VS Code — lecteur code/txt (mimeapps, bind $mod+O)
    obsidian                # extra — vault Obsidian (Sasquatch-Files, bind Super+H)
)

# AUR : jamais installé par --yes ni en silence (audit supply-chain
# 2026-12-30). Consentement explicite distinct, yay requis (pas de
# bootstrap automatique de yay : l'installer est un choix manuel).
PKGS_AUR_OPTIONAL=(
    brave-bin               # AUR — navigateur secondaire (Super+W) ; Firefox reste défaut
    opentabletdriver        # AUR — daemon tablette XP-Pen (service user activé plus bas)
)

# IA locale (aiko/, sidebar 愛子 Super+N).
# IMPORTANT — deux binaires, deux vitesses (mesuré sur le 3B, GTX 1660 Ti) :
#   * llama-cpp (extra, Arch) : CPU SEUL      → 12,8 tok/s
#   * llama.cpp-cuda (AUR)    : GPU CUDA      → ~80 tok/s
# Le projet utilise en priorité un build GPU précompilé dans ~/.local/bin
# (Vulkan, 80 tok/s, installé sans sudo). D'où le défaut NON : installer le
# paquet AUR allonge énormément l'install et reste moins rapide que le build
# Vulkan déjà présent. aiko/installer.sh vérifie et explique les deux.
PKGS_AI=(
    llama-cpp               # extra — llama-server, CPU SEUL (12,8 tok/s) : filet de sécurité
)
PKGS_AI_AUR=(
    llama.cpp-cuda          # AUR — llama-server CUDA (~80 tok/s) — build LONG
)

PKGS_FAILED=()
PKGS_SKIPPED=()    # absents mais volontairement non installés (--no-packages)
PKGS_DECLINED=()   # absents, groupe optionnel refusé au prompt
LINKS_SKIPPED=()   # liens refusés/écrasés-non : à rappeler dans le récapitulatif
SYSTEM_FAILED=()   # effets système tentés et échoués (logind, services système)

# Installe un groupe OFFICIEL sans bloquer : pacman directement (pas yay,
# officiel/AUR séparés). Échec du lot → retry paquet par paquet pour isoler
# un nom inconnu/déplacé sans perdre tout le groupe.
install_group() {
    local label="$1"; shift
    local missing=() pkg
    for pkg in "$@"; do
        pacman -Qi "$pkg" &>/dev/null || missing+=("$pkg")
    done
    if [ ${#missing[@]} -eq 0 ]; then
        success "$label : déjà présents"
        return 0
    fi
    if [ "$DRY_RUN" = 1 ]; then
        info "[dry-run] $label (officiel) installerait : ${missing[*]}"
        return 0
    fi
    if [ "$NO_PACKAGES" = 1 ]; then
        warning "$label : ${missing[*]} — non installés (--no-packages)"
        PKGS_SKIPPED+=("${missing[@]}")
        return 1
    fi
    warning "$label manquants : ${missing[*]}"
    if sudo pacman -S --needed --noconfirm "${missing[@]}"; then
        success "$label installés"
        return 0
    fi
    local still=()
    for pkg in "${missing[@]}"; do
        pacman -Qi "$pkg" &>/dev/null && continue
        sudo pacman -S --needed --noconfirm "$pkg" >/dev/null 2>&1 || still+=("$pkg")
    done
    if [ ${#still[@]} -gt 0 ]; then
        error "$label : échec sur ${still[*]} — je continue, à réinstaller ensuite"
        PKGS_FAILED+=("${still[@]}")
        return 1
    fi
    success "$label installés (retry unitaire)"
    return 0
}

# Groupe AUR : consentement EXPLICITE distinct — --yes ne consent jamais à
# un build AUR, yay absent = sauté proprement.
install_aur_group() {
    local label="$1"; shift
    local missing=() pkg
    for pkg in "$@"; do
        pacman -Qi "$pkg" &>/dev/null || missing+=("$pkg")
    done
    if [ ${#missing[@]} -eq 0 ]; then
        success "$label (AUR) : déjà présents"
        return 0
    fi
    if [ "$DRY_RUN" = 1 ]; then
        info "[dry-run] $label (AUR, consentement explicite requis) : ${missing[*]}"
        return 0
    fi
    if [ "$NO_PACKAGES" = 1 ]; then
        warning "$label (AUR) : ${missing[*]} — non installés (--no-packages)"
        PKGS_SKIPPED+=("${missing[@]}")
        return 1
    fi
    if ! command -v yay &>/dev/null; then
        warning "$label (AUR) sauté, yay absent : ${missing[*]}"
        PKGS_DECLINED+=("${missing[@]}")
        return 1
    fi
    if ! confirm_yes "Installer depuis l'AUR ($label) : ${missing[*]} ?" explicit; then
        warning "$label (AUR) refusé : ${missing[*]}"
        PKGS_DECLINED+=("${missing[@]}")
        return 1
    fi
    if yay -S --needed --noconfirm "${missing[@]}"; then
        success "$label (AUR) installés"
        return 0
    fi
    local still=()
    for pkg in "${missing[@]}"; do
        pacman -Qi "$pkg" &>/dev/null || still+=("$pkg")
    done
    if [ ${#still[@]} -gt 0 ]; then
        error "$label (AUR) : échec sur ${still[*]} — je continue"
        PKGS_FAILED+=("${still[@]}")
        return 1
    fi
    success "$label (AUR) installés"
    return 0
}

install_group "Essentiel" "${PKGS_ESSENTIAL[@]}"
install_group "Features"  "${PKGS_FEATURES[@]}"

# Matériel : détection GPU lecture seule, paquets NVIDIA seulement si présents.
GPU_VENDORS="$(detect_gpu_vendors)"
info "GPU détecté(s) (lecture seule /sys) : $(echo "$GPU_VENDORS" | tr '\n' ' ')"
case " $GPU_VENDORS " in
    *" nvidia "*) install_group "Matériel NVIDIA" "${PKGS_HARDWARE_NVIDIA[@]}" ;;
    *) info "Pas de GPU NVIDIA détecté — paquets NVIDIA sautés (sans échec)" ;;
esac

# Groupe optionnel : prompt avant d'installer (AUR tablette, VS Code,
# Obsidian — features indépendantes, pas requises pour la session).
# Défaut OUI (Entrée ou --yes installent, comme avant) ; en --no-packages
# aucun prompt, install_group signale déjà les absents comme sautés.
# Prompt seulement s'il manque vraiment quelque chose.
_optional_missing=()
for _pkg in "${PKGS_OPTIONAL[@]}"; do
    pacman -Qi "$_pkg" &>/dev/null || _optional_missing+=("$_pkg")
done
if [ ${#_optional_missing[@]} -eq 0 ] || [ "$NO_PACKAGES" = 1 ] || [ "$DRY_RUN" = 1 ]; then
    install_group "Optionnel" "${PKGS_OPTIONAL[@]}"
elif confirm_yes "Installer le groupe optionnel (${_optional_missing[*]}) ?"; then
    install_group "Optionnel" "${PKGS_OPTIONAL[@]}"
else
    warning "Groupe optionnel refusé : ${_optional_missing[*]} — binds/mimeapps associés en mode dégradé"
    PKGS_DECLINED+=("${_optional_missing[@]}")
fi

install_aur_group "Optionnel" "${PKGS_AUR_OPTIONAL[@]}"

# ─── IA locale (Aiko) — SKIPPABLE ──────────
# llama-cpp (extra, CPU seul 12,8 tok/s) + llama.cpp-cuda (AUR, build LONG).
# Défaut NON : aiko tourne déjà avec le build Vulkan de ~/.local/bin
# (~80 tok/s). Ces paquets ne servent que de filet si ce build disparaît.
# Vérifier les modèles GGUF : bash $DOTDIR/aiko/installer.sh --check
if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] IA locale (défaut NON) : llama-cpp officiel + llama.cpp-cuda AUR, sur demande seulement"
elif [ "$NO_PACKAGES" = 1 ]; then
    warning "IA locale : llama-cpp/llama.cpp-cuda ignorés (--no-packages)"
elif confirm_no "Installer llama-cpp (CPU seul, officiel) pour Aiko ?"; then
    install_group "IA locale" "${PKGS_AI[@]}"
    install_aur_group "IA locale CUDA" "${PKGS_AI_AUR[@]}"
else
    warning "IA locale skippée — Aiko exige un llama-server : bash $DOTDIR/aiko/installer.sh"
fi

# ─── XDG ───────────────────────────────
header "Initialisation des dossiers XDG"
if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] créerait les dossiers XDG (~/.config, ~/songs, état mpd)"
else
mkdir -p "$CONFIG"
mkdir -p "$HOME/.local/share/icons"
mkdir -p "$HOME/songs"                 # bibliothèque musicale (mpd.conf music_directory)
mkdir -p "$HOME/.local/share/mpd/playlists"   # MPD : socket + state PAR USER (mpd.conf) — sinon mpd refuse de démarrer
if command -v xdg-user-dirs-update &>/dev/null; then
    xdg-user-dirs-update
    success "Dossiers XDG créés"
else
    warning "xdg-user-dirs-update absent (paquet xdg-user-dirs) — dossiers XDG non initialisés"
fi
fi

# ─── Fonction symlink ───────────────────
# link() vit dans install-lib.sh (testée isolément) : sauvegarde horodatée
# de l'existant, jamais de rm -rf, manifeste pour rollback.

# ─── Lock à la fermeture du capot ───────────────────────
# Effet système isolé (audit 2026-12-30) : drop-in logind opt-in, jamais
# d'édition de /etc/systemd/logind.conf. Réversible en supprimant le
# drop-in. Consentement explicite : --yes ne consent pas à un effet /etc.
header "Configuration lid switch lock"
LOGIND_DROPIN=/etc/systemd/logind.conf.d/50-sasquatch-lid.conf
if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] proposerait le drop-in logind $LOGIND_DROPIN (capot = lock, consentement explicite)"
elif [ "$NO_PACKAGES" = 1 ]; then
    warning "logind : lock capot sauté (--no-packages, aucun sudo) — relance sans le flag pour l'appliquer"
elif [ -f "$LOGIND_DROPIN" ]; then
    success "Capot fermé = lock (drop-in logind déjà présent)"
elif confirm_yes "Écrire $LOGIND_DROPIN (fermeture du capot = verrouillage) ?" explicit; then
    if sudo mkdir -p /etc/systemd/logind.conf.d && printf '[Login]\nHandleLidSwitch=lock\nHandleLidSwitchExternalPower=lock\nHandleLidSwitchDocked=lock\n' | sudo tee "$LOGIND_DROPIN" >/dev/null; then
        success "Capot fermé = lock (drop-in logind, réversible : supprimer $LOGIND_DROPIN)"
    else
        warning "logind : écriture du drop-in impossible — lock capot NON appliqué"
        SYSTEM_FAILED+=("logind drop-in")
    fi
else
    warning "logind : lock capot refusé — comportement système inchangé"
fi

# ─── Hook thème dynamique (config waypaper) ──
# Le fichier config.ini sert de « souvenir » du dossier/wallpaper courants
# (lu par le backend CC et apply-wallpaper.sh). Le thème est appliqué par
# apply-wallpaper.sh directement (hyprpaper + theme-apply.sh) — plus aucune
# dépendance au binaire waypaper (retiré des paquets).
# Idempotent : ne touche pas une config existante.
header "Hook thème dynamique"
if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] configurerait waypaper/config.ini (hook thème, dossier, fond par défaut si aucun choisi)"
else
WP_CFG="$CONFIG/waypaper/config.ini"
WP_HOOK='post_command = ~/.config/scripts/theme-apply.sh $wallpaper'
mkdir -p "$(dirname "$WP_CFG")"
# Dossier de wallpapers par défaut (vide, idempotent) : sans clé folder=,
# waypaper retombe sur ~/Pictures → le sélecteur affiche des images jamais
# choisies. Vide → « aucune image » tant qu'aucun dossier n'est choisi.
mkdir -p ~/Wall-E-Desk
if [ ! -f "$WP_CFG" ]; then
    printf '[settings]\nfolder = ~/Wall-E-Desk\n%s\n' "$WP_HOOK" > "$WP_CFG"
    success "config.ini waypaper créé avec le hook thème"
elif ! grep -q '^post_command' "$WP_CFG"; then
    if grep -q '^\[settings\]' "$WP_CFG"; then
        sed -i '/^\[settings\]/a post_command = ~/.config/scripts/theme-apply.sh $wallpaper' "$WP_CFG"
    else
        printf '\n[settings]\n%s\n' "$WP_HOOK" >> "$WP_CFG"
    fi
    success "Hook thème ajouté à waypaper"
else
    success "Hook thème déjà présent"
fi

# Garde configs existantes : sans clé folder=, waypaper retombe sur ~/Pictures
# → le sélecteur affiche des images jamais choisies. On force le
# dossier par défaut juste après [settings] (idempotent via le grep).
if ! grep -q '^folder' "$WP_CFG"; then
    sed -i '/^\[settings\]/a folder = ~/Wall-E-Desk' "$WP_CFG"
    success "folder par défaut Wall-E-Desk ajouté à waypaper"
fi

# Wallpaper par défaut au premier boot (mission CC, choix de Moha le
# 2026-12-26) : sans clé wallpaper=, le premier login partait sur fond noir
# (palette par défaut, pas de lumgrid pour l'encre adaptative des widgets).
# On copie le fond livré (wp/default-wallpaper.jpg, dégradé sombre aux
# couleurs de la palette par défaut) dans ~/Wall-E-Desk et on le désigne
# comme fond courant — UNIQUEMENT si aucun fond n'est déjà choisi : un
# wallpaper= existant (choix de l'utilisateur) n'est jamais écrasé, et la
# copie elle-même n'écrase pas un fichier du même nom déjà présent.
if ! grep -q '^wallpaper[[:space:]]*=[[:space:]]*[^[:space:]]' "$WP_CFG"; then
    WP_DEFAULT="$HOME/Wall-E-Desk/sasquatch-default.jpg"
    if [ ! -e "$WP_DEFAULT" ]; then
        cp "$DOTDIR/wp/default-wallpaper.jpg" "$WP_DEFAULT" 2>/dev/null || true
    fi
    if [ -f "$WP_DEFAULT" ]; then
        if grep -q '^wallpaper[[:space:]]*=' "$WP_CFG"; then
            # Clé présente mais vide : la remplir, pas en ajouter une seconde
            # (les lecteurs prennent la première occurrence).
            sed -i "s|^wallpaper[[:space:]]*=.*|wallpaper = $WP_DEFAULT|" "$WP_CFG"
        elif grep -q '^\[settings\]' "$WP_CFG"; then
            sed -i "/^\[settings\]/a wallpaper = $WP_DEFAULT" "$WP_CFG"
        else
            printf '\n[settings]\nwallpaper = %s\n' "$WP_DEFAULT" >> "$WP_CFG"
        fi
        success "wallpaper par défaut installé (premier boot, remplaçable via Super+Y)"
    else
        warning "wallpaper par défaut non copié — premier boot sur fond noir"
    fi
fi

fi

# ─── Symlinks ──────────────────────────
header "Création des symlinks"

link "$DOTDIR/hypr"                     "$CONFIG/hypr"
link "$DOTDIR/rofi"                     "$CONFIG/rofi"
link "$DOTDIR/mako"                     "$CONFIG/mako"
link "$DOTDIR/kitty"                    "$CONFIG/kitty"
link "$DOTDIR/fcitx5"                   "$CONFIG/fcitx5"   # IME japonais (config+profile+conf)
link "$DOTDIR/fish"                     "$CONFIG/fish"
link "$DOTDIR/fastfetch"                "$CONFIG/fastfetch"
link "$DOTDIR/starship.toml"            "$CONFIG/starship.toml"
link "$DOTDIR/scripts"                  "$CONFIG/scripts"
link "$DOTDIR/cc"                       "$CONFIG/cc"             # Control Center (Quickshell, Super+G)
# État neutre des widgets (2026-11-24) : `cc/widgets.json` n'est PLUS versionné
# — c'est le placement de l'UTILISATEUR, réécrit à chaque drag par
# POST /api/widgets. Le dépôt livre un modèle neutre (`cc/widgets.default.json`,
# zéro instance) et ce bloc le copie UNE fois, s'il est absent. Jamais
# d'écrasement : une réinstall ne doit pas effacer le bureau de l'utilisateur.
if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] créerait widgets.json (canevas vide) si absent"
elif [ ! -e "$CONFIG/cc/widgets.json" ]; then
    if cp "$DOTDIR/cc/widgets.default.json" "$CONFIG/cc/widgets.json" 2>/dev/null; then
        success "widgets.json créé (canevas vide — aucun widget pré-placé)"
    else
        warning "widgets.json non créé (modèle illisible ?) — le CC démarrera sans widget"
    fi
else
    info "widgets.json existant conservé (placement de l'utilisateur)"
fi
link "$DOTDIR/wp"                       "$CONFIG/wp"             # Sélecteur de fonds d'écran (Quickshell, Super+Y)
link "$DOTDIR/pl"                       "$CONFIG/pl"             # Playlist MPD (Quickshell, Super+P)
link "$DOTDIR/aiko"                     "$CONFIG/aiko"           # Sidebar 愛子 Aiko (Quickshell chat IA, Super+N)
link "$DOTDIR/mpd"                      "$CONFIG/mpd"            # mpd.conf + fifo CC Capture (finder)
link "$DOTDIR/settings"                 "$CONFIG/settings"       # Panneau Settings (Quickshell, Super+I)
link "$DOTDIR/subpage"                  "$CONFIG/subpage"        # Sub page (scratchpad Hyprland, Super+S)
link "$DOTDIR/themes/gtk/gtk-3.0"       "$CONFIG/gtk-3.0"
link "$DOTDIR/themes/gtk/gtk-4.0"       "$CONFIG/gtk-4.0"
link "$DOTDIR/themes/qt/kdeglobals"     "$CONFIG/kdeglobals"
link "$DOTDIR/mimeapps.list"            "$CONFIG/mimeapps.list"   # associations par défaut (code/mpv)
# themes/icons et themes/cursors retirés : absents du repo
# Icônes/curseurs gérés par les paquets : papirus-icon-theme, bibata-cursor-theme

# ─── .desktop Brave + services ────────
if [ "$DRY_RUN" = 1 ]; then
    header "Services et .desktop (plan)"
    info "[dry-run] patcherait brave-browser.desktop si Brave présent (extension CC)"
    info "[dry-run] réseau : détecterait le gestionnaire actuel (NetworkManager/dhcpcd/connman/iwd/networkd, lecture seule) ; gestionnaire complet présent = conservé, rien remplacé ; sinon proposerait iwd+systemd-networkd+systemd-resolved avec déploiement DHCP .network et lien resolv.conf (sauvegarde) avant activation (consentement explicite)"
    info "[dry-run] proposerait l'activation bluetooth (consentement explicite)"
    info "[dry-run] activerait les services user : mpd, audio, sasquatch-cc, sasquatch-sidebar, sasquatch-bar, sasquatch-bg, fcitx5 (+ tablette si paquet présent) ; aiko lié jamais activé ; waybar arrêtée/désactivée si présente"
else
# ─── .desktop Brave + extension CC ────────
# L'extension maison browser-bridge (cc/browser-bridge) fait le pont
# YouTube→CC (MPRIS natif absent sur certains Chromium). Le keybind Super+W
# passe --load-extension, mais un lancement depuis rofi/drun utilise le
# .desktop SANS l'extension → le pont ne se charge pas. On copie le .desktop
# système vers ~/.local/share/applications avec Exec patché (idempotent).
# Exec de .desktop n'expand PAS ~ → chemin absolu $HOME ici.
header "Extension CC dans le .desktop Brave"
BRAVE_DESKTOP_SRC="/usr/share/applications/brave-browser.desktop"
BRAVE_DESKTOP_DST="$HOME/.local/share/applications/brave-browser.desktop"
if [ -f "$BRAVE_DESKTOP_SRC" ]; then
    mkdir -p "$(dirname "$BRAVE_DESKTOP_DST")"
    if [ ! -f "$BRAVE_DESKTOP_DST" ] || ! grep -q 'load-extension' "$BRAVE_DESKTOP_DST"; then
        cp "$BRAVE_DESKTOP_SRC" "$BRAVE_DESKTOP_DST"
        # Le .desktop de brave-bin peut écrire Exec=/usr/bin/brave (ou
        # brave-browser[-stable]) : l'ancien motif ^Exec=brave ne matchait
        # alors rien, et le succès était annoncé quand même.
        sed -i -E "s#^Exec=(/usr/bin/)?(brave|brave-browser|brave-browser-stable)([[:space:]]|$)#Exec=\1\2 --load-extension=$HOME/.config/cc/browser-bridge\3#" "$BRAVE_DESKTOP_DST"
        if grep -q 'load-extension' "$BRAVE_DESKTOP_DST"; then
            success "brave-browser.desktop patché (extension CC chargée)"
        else
            warning "brave-browser.desktop NON patché (forme Exec= non reconnue) — extension CC absente via rofi, présente via Super+W"
        fi
    else
        success "brave-browser.desktop déjà patché"
    fi
else
    warning ".desktop brave-browser introuvable (brave-bin pas installé ?) — Super+W garde l'extension, rofi non"
fi

# ─── Services systemd ──────────────────────
header "Activation des services systemd"

# Services système : sudo requis, donc sautés en --no-packages (test du
# câblage sans effet système). Lecture seule is-enabled conservée pour info.
# Réseau : détecter d'abord, ne jamais remplacer le gestionnaire actuel
# en silence. NetworkManager, dhcpcd ou connman présent = on le garde
# (ils gèrent DHCP et DNS), iwd/networkd/resolved ne sont ni activés ni
# configurés, resolv.conf intouché. Sans gestionnaire complet,
# iwd+networkd+resolved seulement sur choix explicite, config DHCP
# .network déployée AVANT activation (sinon Wi-Fi associé sans IP) et
# resolv.conf lié au stub resolved avec sauvegarde (sinon IP sans DNS).
# Rollback : sudo systemctl disable --now iwd systemd-networkd
# systemd-resolved ; sudo rm /etc/systemd/network/20-sasquatch-*.network
# /etc/resolv.conf ; restaurer /etc/resolv.conf.sasquatch-backup-* si présent.
_net_managers="$(detect_network_managers)"
_net_dir="${SASQUATCH_NETWORK_DIR:-/etc/systemd/network}"
_resolv_conf="${SASQUATCH_RESOLV_CONF:-/etc/resolv.conf}"
if printf '%s\n' "$_net_managers" | grep -qxE 'networkmanager|dhcpcd|connman'; then
    success "Réseau : gestionnaire existant détecté [$(printf '%s' "$_net_managers" | tr '\n' ' ')], conservé tel quel (iwd/networkd/resolved non touchés)"
elif [ "$NO_PACKAGES" = 1 ]; then
    warning "Réseau : gestionnaires détectés [${_net_managers:-aucun}] — activation iwd/networkd sautée (--no-packages, aucun sudo)"
elif printf '%s\n' "$_net_managers" | grep -qx iwd && printf '%s\n' "$_net_managers" | grep -qx networkd; then
    success "Réseau : iwd + systemd-networkd déjà en place"
    if networkd_config_exists "$_net_dir"; then
        info "Config .network existante conservée dans $_net_dir"
    elif confirm_yes "Aucune config .network : déployer le DHCP Sasquatch dans $_net_dir ?" explicit; then
        deploy_networkd_dhcp "$_net_dir" sudo && sudo systemctl restart systemd-networkd || { warning "Déploiement DHCP réseau en échec"; SYSTEM_FAILED+=("réseau DHCP"); }
    else
        warning "Sans .network, le Wi-Fi peut s'associer sans adresse IP — config à faire à la main"
    fi
    # DNS : networkd publie les DNS du DHCP via resolved seulement.
    if "${SASQUATCH_SYSTEMCTL:-systemctl}" is-enabled --quiet systemd-resolved 2>/dev/null && "${SASQUATCH_SYSTEMCTL:-systemctl}" is-active --quiet systemd-resolved 2>/dev/null && [ "$(resolv_conf_state "$_resolv_conf")" = resolved ]; then
        success "DNS : systemd-resolved actif, $_resolv_conf lié à son stub"
    elif confirm_yes "DNS : activer systemd-resolved et lier $_resolv_conf à son stub (ancien fichier sauvegardé) ?" explicit; then
        if sudo systemctl enable --now systemd-resolved && deploy_resolved_resolv "$_resolv_conf" sudo; then
            sudo systemctl restart systemd-networkd || warning "Redémarrage networkd en échec — DNS publiés au prochain bail DHCP"
            success "DNS : systemd-resolved en place"
        else
            warning "DNS : mise en place systemd-resolved en échec — les noms peuvent ne pas résoudre"
            SYSTEM_FAILED+=("DNS resolved")
        fi
    else
        warning "DNS refusé — sans resolved, IP et route peuvent marcher mais pas les noms"
    fi
elif confirm_yes "Aucun gestionnaire réseau complet détecté [${_net_managers:-aucun}]. Activer iwd + systemd-networkd + systemd-resolved (DNS), déployer le DHCP .network et lier $_resolv_conf au stub resolved (sauvegarde) ?" explicit; then
    if deploy_networkd_dhcp "$_net_dir" sudo; then
        _resolved_ok=0
        for svc in iwd systemd-networkd systemd-resolved; do
            if sudo systemctl enable --now "$svc"; then
                success "$svc activé"
                [ "$svc" = systemd-resolved ] && _resolved_ok=1
            else
                warning "Échec activation $svc"
                SYSTEM_FAILED+=("service $svc")
            fi
        done
        # resolv.conf seulement une fois resolved réellement actif :
        # sinon lien vers un stub mort et DNS cassé sans retour.
        if [ "$_resolved_ok" = 1 ]; then
            deploy_resolved_resolv "$_resolv_conf" sudo || { warning "DNS : lien $_resolv_conf en échec — ancien fichier conservé/restauré"; SYSTEM_FAILED+=("DNS resolv.conf"); }
        else
            warning "DNS : systemd-resolved non activé, $_resolv_conf laissé intact"
        fi
        # Vérification lecture seule, sans casser : route par défaut ?
        if ip route show default 2>/dev/null | grep -q .; then
            success "Réseau : route par défaut présente ($(ip route show default 2>/dev/null | head -1))"
        else
            warning "Réseau : pas encore de route par défaut — connecte le Wi-Fi (iwctl) puis vérifie : ip route ; rollback : sudo systemctl disable --now iwd systemd-networkd systemd-resolved, restaurer $_resolv_conf.sasquatch-backup-* si présent"
        fi
    else
        warning "Déploiement DHCP réseau en échec — iwd/networkd/resolved NON activés, $_resolv_conf intact"
        SYSTEM_FAILED+=("réseau DHCP")
    fi
else
    warning "Réseau refusé — gestionnaire à choisir à la main, rien n'a été remplacé"
fi

# Bluetooth : consentement séparé du réseau.
if systemctl is-enabled bluetooth &>/dev/null; then
    success "bluetooth déjà activé"
elif [ "$NO_PACKAGES" = 1 ]; then
    warning "bluetooth non activé — sauté (--no-packages, aucun sudo)"
elif confirm_yes "Activer le service système bluetooth ?" explicit; then
    if sudo systemctl enable --now bluetooth; then
        success "bluetooth activé"
    else
        warning "Échec activation bluetooth"
        SYSTEM_FAILED+=("service bluetooth")
    fi
else
    warning "bluetooth refusé — à gérer à la main"
fi

# Service USER mpd (lecteur du CC). Peut échouer hors session graphique
# (pas de XDG_RUNTIME_DIR) — c'est le cas d'une fresh install en TTY :
# on tente, sinon on prévient (autostart.sh le lancera au login).
if systemctl --user enable --now mpd 2>/dev/null; then
    success "mpd (service user) activé"
else
    warning "Service user mpd non activé (pas de session) — autostart.sh le lancera au login"
fi

# Service USER opentabletdriver (tablette graphique XP-Pen Star 03, 28bd:0907).
# Le kernel Arch n'a PAS hid_uclogic → OTD fait le relais tablette→libinput
# (Hyprland voit la tablette virtuelle, pression + tilt). Idempotent.
# Piège : après un test manuel, le service peut rester arrêté (dead) alors
# qu'il est enabled → la tablette ne répond plus. On vérifie qu'il tourne
# VRAIMENT (is-active), pas juste qu'il est activé.
# Groupe optionnel refusé ou paquet en échec : ne pas tenter d'activer un
# service absent (le diagnostic « pas de session » serait faux).
if ! pacman -Qi opentabletdriver &>/dev/null; then
    warning "opentabletdriver absent (groupe optionnel refusé, échec ou --no-packages) — service tablette non activé"
elif systemctl --user enable --now opentabletdriver 2>/dev/null; then
    if systemctl --user is-active --quiet opentabletdriver; then
        success "opentabletdriver (service user) actif — tablette XP-Pen Star 03"
    else
        warning "opentabletdriver activé mais INACTIF (dead) — daemon crashé ? Vérifier : journalctl --user -u opentabletdriver"
    fi
else
    warning "Service user opentabletdriver non activé (pas de session) — à activer au login"
fi

# Services USER audio (PipeWire/WirePlumber) — SANS EUX : pas de son, wpctl/pactl
# échouent (volume.sh, CC volume morts). Les sockets ne sont
# pas activées par défaut sur une machine neuve → on les active explicitement.
if systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber 2>/dev/null; then
    success "Services user audio activés (pipewire/pulse/wireplumber)"
else
    warning "Services user audio non activés (pas de session graphique ?) — à activer au login"
fi

# Service USER sasquatch-cc (backend du Control Center, port 8765).
# Permanent + Restart=always → le serveur survit aux relogins (cleanup-orphans
# ne le tue pas : pas de signature Hyprland) et un crash ne le tue plus en
# silence. Idempotent : daemon-reload puis enable --now.
SD_USER="$CONFIG/systemd/user"
mkdir -p "$SD_USER"
link "$DOTDIR/cc/sasquatch-cc.service" "$SD_USER/sasquatch-cc.service"
systemctl --user daemon-reload 2>/dev/null || true
if systemctl --user enable --now sasquatch-cc 2>/dev/null; then
    success "sasquatch-cc (service user) activé"
else
    warning "Service user sasquatch-cc non activé (pas de session) — cc.sh le lancera au besoin"
fi

# Service USER sasquatch-sidebar (backend de la slide bar, port 8778).
# Il porte le chrono / timer / alarme et la to-do : il DOIT tourner même
# panneau fermé, d'où le service permanent (Restart=always) et pas un
# process lancé par le panneau.
link "$DOTDIR/cc/sidebar/sasquatch-sidebar.service" "$SD_USER/sasquatch-sidebar.service"
# Coin supérieur gauche = libérer le workspace (démon `hyprctl cursorpos`).
link "$DOTDIR/scripts/sasquatch-hotcorner.service" "$SD_USER/sasquatch-hotcorner.service"
systemctl --user daemon-reload 2>/dev/null || true
if systemctl --user enable --now sasquatch-sidebar 2>/dev/null; then
    success "sasquatch-sidebar (service user) activé"
else
    warning "Service user sasquatch-sidebar non activé — sidebar.sh le démarrera au besoin"
fi
# Le service vit dans le repo : le repo est lié dans ~/.config/cc, donc le
# fichier .service pointe vers le Python du repo via WorkingDirectory.

# Waybar archivée dans _archive/waybar (2026-12-13) : plus aucun lien créé.
#
# La barre verticale Quickshell (cc/bar, Super+J) remplace waybar. L'unité
# reste présente dans ~/.config/systemd/user (retour arrière possible en une
# commande) mais install.sh ne l'active plus JAMAIS et l'arrête si elle
# tourne : deux barres se superposeraient.
#
# Ce que install.sh NE fait plus :
#   - `systemctl --user enable waybar` (l'ancienne version activait l'unité
#     avant de la désactiver plus bas : deux écritures pour un résultat nul) ;
#   - l'info « waybar déjà activée », qui laissait croire à une activation.
#
# Retour arrière : restaurer _archive/waybar vers waybar/, relier, puis
#   systemctl --user enable --now waybar && systemctl --user stop sasquatch-bar
systemctl --user daemon-reload 2>/dev/null || true
if systemctl --user is-active --quiet waybar 2>/dev/null; then
    if systemctl --user stop waybar 2>/dev/null; then
        success "waybar arrêtée (seule la barre verticale doit tourner)"
    else
        warning "waybar tourne encore — deux barres risquent de se superposer"
    fi
fi
if systemctl --user is-enabled --quiet waybar 2>/dev/null; then
    # `disable` enlève le lien de démarrage automatique, pas le fichier
    # d'unité ; on re-lie juste après pour qu'il reste là (piège v1 #7).
    systemctl --user disable waybar 2>/dev/null && \
        info "waybar retirée du démarrage automatique (archivée dans _archive/waybar)" || \
        warning "waybar : désactivation impossible (à faire à la main)"
        systemctl --user daemon-reload 2>/dev/null || true
fi
info "waybar n'est plus lancée par theme-apply.sh ni par apply-lang.sh (gardes en place)"

# ─── Barre verticale Quickshell (cc/bar, Super+J) ────────────────────────
# Remplace waybar : barre verticale gauche, palette du wallpaper via le
# backend CC (8765, service sasquatch-cc), config versionnée bar.json.
# Le service ne fait tourner QUE la surface QML (pas de backend à elle).
header "Barre verticale Quickshell (cc/bar)"
link "$DOTDIR/cc/bar/bar.service" "$SD_USER/sasquatch-bar.service"
chmod +x "$DOTDIR/cc/bar/bar.sh" "$DOTDIR/cc/bar/appindex.py"
systemctl --user daemon-reload 2>/dev/null || true
# Dépendances de la barre (toutes déjà dans les listes de paquets ci-dessus) :
#   quickshell (surface), rofi (module search), playerctl/brightnessctl (via
#   backend CC), python3 (appindex.py, stdlib seulement), grim (captures).
for _bin in quickshell rofi python3 brightnessctl playerctl; do
    if command -v "$_bin" >/dev/null 2>&1; then
        success "barre : $_bin présent"
    else
        warning "barre : $_bin MANQUANT — la barre tourne en mode dégradé"
    fi
done
if systemctl --user enable --now sasquatch-bar 2>/dev/null; then
    success "sasquatch-bar (service user) activé"
else
    warning "sasquatch-bar non activé (pas de session) — bar.sh la lance au besoin"
fi

# ─── Hôte fond d'écran Quickshell (cc/background) ───────────────────────
# Sans ce lien + enable, les widgets placés sur le fond (Studio) n'étaient
# JAMAIS affichés sur une installation neuve : sasquatch-bg.service existait
# dans le dépôt mais rien ne l'installait ni ne le démarrait (audit CC du
# 2026-12-25). Même modèle que sasquatch-bar : service = seule autorité,
# background.sh ne fait que le piloter (toggle/status).
header "Hôte fond d'écran Quickshell (cc/background)"
link "$DOTDIR/cc/background/sasquatch-bg.service" "$SD_USER/sasquatch-bg.service"
chmod +x "$DOTDIR/cc/background/background.sh"
systemctl --user daemon-reload 2>/dev/null || true
if systemctl --user enable --now sasquatch-bg 2>/dev/null; then
    success "sasquatch-bg (service user) activé — widgets du fond affichés"
else
    warning "sasquatch-bg non activé (pas de session) — autostart.sh le démarrera au login"
fi

# Gardes des scripts de thème / de langue : ils ne doivent plus JAMAIS lancer
# waybar (c'était le lanceur du login et de chaque changement de wallpaper :
# c'est ce qui la faisait « revenir »). Vérification, pas de correction
# silencieuse : si une garde manque, on le dit.
_guards_ok=1
for _s in "$DOTDIR/scripts/theme-apply.sh" "$DOTDIR/scripts/apply-lang.sh"; do
    if grep -q "barre verticale" "$_s" 2>/dev/null; then
        success "garde waybar présente : ${_s#"$DOTDIR"/}"
    else
        warning "garde waybar ABSENTE dans ${_s#"$DOTDIR"/} — ce script peut relancer waybar"
        _guards_ok=0
    fi
done
[ "$_guards_ok" = "1" ] && info "aucun script ne (re)lance waybar (sasquatch-bar est la seule barre)"

# Service USER fcitx5 (IME japonais, mozc). Le fichier existait dans le dépôt
# mais n'était JAMAIS lié : sur un compte neuf, `systemctl --user start fcitx5`
# d'autostart.sh échouait en silence → aucune saisie japonaise au premier login.
# L'unité porte ConditionEnvironment=XDG_CURRENT_DESKTOP=Hyprland : elle reste
# volontairement inactive sous KDE (c'est KWin qui y lance fcitx5).
link "$DOTDIR/fcitx5/fcitx5.service" "$SD_USER/fcitx5.service"
systemctl --user daemon-reload 2>/dev/null || true
if systemctl --user enable --now fcitx5 2>/dev/null; then
    success "fcitx5 (service user) activé — IME japonais (inactif sous KDE)"
else
    warning "fcitx5 : unité liée mais non activée (pas de session) — autostart.sh la démarrera"
fi

# ─── Aiko : service FACULTATIF, JAMAIS activé ────────────────────────────
# Le backend aiko est lancé À LA DEMANDE par aiko.sh (Super+N) et il s'arrête
# à la fermeture du panneau : c'est ce qui garantit « zéro process aiko »
# (contrat du projet). Le service existe seulement pour pré-ouvrir le port si
# on le veut ; il est donc copié mais PAS activé. aiko.sh le détecte
# (systemctl --user is-active) et le réutilise au lieu de doubler le backend.
link "$DOTDIR/aiko/aiko.service" "$SD_USER/aiko.service"
systemctl --user daemon-reload 2>/dev/null || true
systemctl --user is-enabled --quiet aiko.service && \
    warning "aiko.service est ACTIVÉ : il ne pré-ouvre le port qu'au login et retombe inactive à la 1re fermeture (désactiver : systemctl --user disable --now aiko)" || \
    info "aiko.service présent mais NON activé (voulu : aiko.sh gère le cycle de vie)"

fi

# ─── Scripts exécutables ───────────────
header "Permissions des scripts"
if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] rendrait les scripts du dépôt exécutables"
else
_chmod_ok=1
for _pat in scripts/*.sh hypr/scripts/*.sh rofi/scripts/*.sh cc/*.sh \
            cc/bar/*.sh cc/background/*.sh cc/sidebar/*.sh aiko/*.sh settings/*.sh pl/*.sh \
            wp/*.sh subpage/*.sh subpage/*.py subpage/tests/*.sh set-wall.sh; do
    # Glob sans correspondance = motif littéral passé à chmod = échec visible.
    chmod +x "$DOTDIR"/$_pat || _chmod_ok=0
done
if [ "$_chmod_ok" = 1 ]; then
    success "Scripts rendus exécutables"
else
    warning "Certains scripts n'ont pas pu être rendus exécutables (voir ci-dessus)"
fi
fi

# ─── Fish comme shell par défaut ───────
header "Shell par défaut"
# chsh modifie le compte système (et peut demander un mot de passe) :
# sauté en --no-packages, comme les autres effets système.
if [ "$DRY_RUN" = 1 ]; then
    info "[dry-run] proposerait Fish comme shell par défaut (chsh, consentement explicite)"
elif [ "$NO_PACKAGES" = 1 ] && command -v fish >/dev/null 2>&1 && [ "$SHELL" != "$(command -v fish)" ]; then
    warning "Fish non défini comme shell — chsh sauté (--no-packages, aucun effet système)"
elif command -v fish >/dev/null 2>&1 && [ "$SHELL" != "$(command -v fish)" ]; then
    if confirm_yes "Définir Fish comme shell par défaut ?" explicit; then
        chsh -s "$(command -v fish)" && success "Fish défini comme shell par défaut" \
            || warning "chsh a échoué (mot de passe ?) — à faire manuellement"
    fi
else
    success "Fish déjà défini (ou absent)"
fi

# ─── Vérification du lanceur rofi (Super) ────────────────────────────────
# Le lanceur ne doit jamais échouer en silence : sur une machine fraîche, un
# ~/.config/rofi déjà présent (refusé à l'écrasement) ou un plugin calc absent
# donne un Super qui ne fait rien, alors que tout le reste du rice marche.
header "Lanceur rofi (Super)"
_rofi_ok=1
for f in "$CONFIG/rofi/scripts/launcher.sh" "$CONFIG/rofi/themes/sasquatch.rasi" "$CONFIG/rofi/themes/colors.rasi"; do
    if [ -e "$f" ]; then success "présent : ${f#"$HOME"/}"; else warning "MANQUANT : $f"; _rofi_ok=0; fi
done
[ -x "$CONFIG/rofi/scripts/launcher.sh" ] || { warning "launcher.sh non exécutable"; _rofi_ok=0; }
if command -v rofi >/dev/null 2>&1; then
    success "binaire rofi : $(rofi -version 2>/dev/null | head -1)"
else
    warning "binaire rofi ABSENT (paquet rofi)"; _rofi_ok=0
fi
_calc=""
for d in /usr/lib/rofi /usr/lib64/rofi "$HOME/.local/lib/rofi"; do
    [ -f "$d/libcalc.so" ] && { _calc="$d"; break; }
done
if [ -n "$_calc" ]; then
    success "plugin rofi-calc : $_calc/libcalc.so (Super = apps + calculatrice)"
else
    warning "plugin rofi-calc ABSENT : pas de calcul instantane (apps + actions seules) → sudo pacman -S rofi-calc"
fi
if [ "$_rofi_ok" = 1 ]; then
    success "Lanceur rofi opérationnel"
else
    warning "→ le raccourci Super ne fera rien tant que ces points ne sont pas réglés"
fi

# ─── Récapitulatif ─────────────────────
header "Récapitulatif"
if [ ${#PKGS_FAILED[@]} -gt 0 ]; then
    warning "Paquets NON installés (${#PKGS_FAILED[@]}) : ${PKGS_FAILED[*]}"
    warning "  → Relance : yay -S --needed --noconfirm ${PKGS_FAILED[*]}"
elif [ ${#PKGS_SKIPPED[@]} -gt 0 ]; then
    warning "Paquets absents, volontairement non installés (--no-packages, ${#PKGS_SKIPPED[@]}) : ${PKGS_SKIPPED[*]}"
else
    success "Tous les paquets requis sont présents"
fi
if [ ${#PKGS_DECLINED[@]} -gt 0 ]; then
    info "Groupe optionnel refusé au prompt (${#PKGS_DECLINED[@]}) : ${PKGS_DECLINED[*]} — relance install.sh pour l'installer"
fi
if [ ${#LINKS_SKIPPED[@]} -gt 0 ]; then
    warning "Liens NON créés (${#LINKS_SKIPPED[@]}) — relance en acceptant l'écrasement ou avec --yes :"
    for _l in "${LINKS_SKIPPED[@]}"; do warning "  • $_l"; done
fi
if ! ls "$HOME"/models/*.gguf &>/dev/null; then
    info "Aiko (Super+N) : aucun GGUF dans ~/models — lance : bash $DOTDIR/aiko/installer.sh (3B ~1,9 Go, 7B ~4,7 Go)"
fi
if [ ! -x "$HOME/.local/bin/llama-server" ] && ! command -v llama-server >/dev/null 2>&1; then
    info "Aiko (Super+N) : llama-server absent — bash $DOTDIR/aiko/installer.sh (build Vulkan ~80 tok/s, ou paquet CPU seul 12,8 tok/s)"
fi

if [ "$DRY_RUN" = 1 ]; then
    echo -e "\n${BLUE}${BOLD}━━━ Dry-run terminé : plan ci-dessus, rien n'a été modifié ━━━${NC}\n"
    exit 0
fi
if [ ${#SYSTEM_FAILED[@]} -gt 0 ]; then
    warning "Effets système en échec : ${SYSTEM_FAILED[*]}"
fi
# Code de sortie honnête : 0 = complet, 2 = installé mais dégradé
# (paquets/liens/effets système manquants), 1 = échec dur plus haut.
if [ ${#PKGS_FAILED[@]} -gt 0 ] || [ ${#LINKS_SKIPPED[@]} -gt 0 ] || [ ${#SYSTEM_FAILED[@]} -gt 0 ]; then
    echo -e "\n${YELLOW}${BOLD}━━━ Sasquatch-Dotfile installé AVEC des manques (voir récapitulatif ci-dessus) ━━━${NC}"
    echo -e "${YELLOW}  → Redémarre ta session pour appliquer tous les changements.${NC}\n"
    exit 2
fi
echo -e "\n${GREEN}${BOLD}━━━ Sasquatch-Dotfile installé avec succès ! ━━━${NC}"
echo -e "${YELLOW}  → Redémarre ta session pour appliquer tous les changements.${NC}\n"
exit 0
