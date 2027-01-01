# install-lib.sh — fonctions partagées d'install.sh, testables isolément.
# Sourcé par install.sh ; ne rien exécuter au chargement.
# Globals attendus (défauts sûrs si absents) : ASSUME_YES, CLEAN, DRY_RUN,
# LINKS_SKIPPED (tableau), fonctions info/success/warning.

: "${ASSUME_YES:=0}"
: "${CLEAN:=0}"
: "${DRY_RUN:=0}"
declare -p LINKS_SKIPPED >/dev/null 2>&1 || LINKS_SKIPPED=()
declare -F info >/dev/null || info() { echo "[INFO]  $1"; }
declare -F success >/dev/null || success() { echo "[OK]    $1"; }
declare -F warning >/dev/null || warning() { echo "[WARN]  $1"; }


# ask_yn MESSAGE DEFAULT(yes|no) — choix toujours à l'utilisateur :
# terminal -> prompt y/n ; bouton/launcher sans terminal -> menu rofi
# Oui/Non ; sans rofi -> défaut sûr annoncé, jamais de blocage stdin.
ask_yn() {
    local msg="$1" def="${2:-no}" explicit="${3:-}" ans=""
    if [ -t 0 ]; then
        if [ "$def" = yes ]; then read -rp "  $msg [Y/n] " ans || return 1
        else read -rp "  $msg [y/N] " ans || return 1; fi
        [ -z "$ans" ] && { [ "$def" = yes ]; return; }
        [[ "$ans" =~ ^[YyOo]$ ]]
        return
    fi
    if command -v rofi >/dev/null 2>&1 && [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]; then
        ans=$(printf 'Oui\nNon\n' | rofi -dmenu -i -p "$msg" 2>/dev/null) || ans=""
        [ "$ans" = "Oui" ]
        return
    fi
    warning "Choix impossible sans terminal ni rofi, défaut sûr appliqué : $msg"
    [ "$def" = yes ] && [ "$explicit" != explicit ]
}

# Chemin de sauvegarde libre à côté de $1 : <dst>.sasquatch-backup-<date>,
# suffixe numérique si déjà pris. Ne supprime jamais rien.
backup_path_for() {
    local dst="$1" ts candidate n=1
    ts="$(date +%Y%m%d-%H%M%S)"
    candidate="$dst.sasquatch-backup-$ts"
    while [ -e "$candidate" ] || [ -L "$candidate" ]; do
        n=$((n + 1))
        candidate="$dst.sasquatch-backup-$ts-$n"
    done
    printf '%s' "$candidate"
}

# link SRC DST — crée le symlink DST -> SRC sans jamais détruire de données :
#   - déjà lié à SRC : rien (idempotent) ;
#   - symlink vers autre chose : seul le lien est retiré, jamais sa cible ;
#   - fichier/dossier réel : déplacé en sauvegarde horodatée à côté, jamais
#     rm -rf (l'ancien comportement détruisait la config remplacée) ;
#   - DRY_RUN=1 : annonce seulement, ne touche à rien.
# Retour 1 + LINKS_SKIPPED si le lien n'est pas créé.
link() {
    local src="$1"
    local dst="$2"

    if [ ! -e "$src" ]; then
        warning "Source absente, lien ignoré : $src"
        if [ "$CLEAN" != 1 ]; then
            warning "  → Ancien clone ou structure périmée ? Relance avec : bash install.sh --clean"
        fi
        LINKS_SKIPPED+=("$dst (source absente : $src)")
        return 1
    fi

    if [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$(readlink -f "$src")" ]; then
        success "Déjà lié : $dst"
        return 0
    fi

    if [ "$DRY_RUN" = 1 ]; then
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            info "[dry-run] sauvegarderait $dst puis lierait -> $src"
        else
            info "[dry-run] lierait $dst -> $src"
        fi
        return 0
    fi

    if ! mkdir -p "$(dirname "$dst")"; then
        warning "Dossier parent impossible à créer pour : $dst"
        LINKS_SKIPPED+=("$dst")
        return 1
    fi

    if [ -L "$dst" ]; then
        # Lien vers une autre cible (ou mort) : retirer le lien seul.
        if [ "$ASSUME_YES" != 1 ]; then
            ask_yn "⚠ '$dst' est un lien vers $(readlink "$dst"). Le remplacer ?" no || { warning "Ignoré : $dst"; LINKS_SKIPPED+=("$dst"); return 1; }
        fi
        rm -f "$dst" || { warning "Lien impossible à retirer : $dst"; LINKS_SKIPPED+=("$dst"); return 1; }
    elif [ -e "$dst" ]; then
        if [ "$ASSUME_YES" != 1 ]; then
            ask_yn "⚠ '$dst' existe déjà. Le sauvegarder puis lier ?" no || { warning "Ignoré : $dst"; LINKS_SKIPPED+=("$dst"); return 1; }
        fi
        local backup
        backup="$(backup_path_for "$dst")"
        if ! mv "$dst" "$backup"; then
            warning "Sauvegarde impossible, rien écrasé : $dst"
            LINKS_SKIPPED+=("$dst")
            return 1
        fi
        info "Sauvegardé : $dst -> $backup"
        # Manifeste (rollback) si install.sh l'a activé.
        if [ -n "${SASQUATCH_MANIFEST:-}" ]; then
            mkdir -p "$(dirname "$SASQUATCH_MANIFEST")" 2>/dev/null || true
            printf 'backup\t%s\t%s\n' "$dst" "$backup" >> "$SASQUATCH_MANIFEST" 2>/dev/null || true
        fi
    fi

    if ln -s "$src" "$dst"; then
        success "Lié : $dst"
        if [ -n "${SASQUATCH_MANIFEST:-}" ]; then
            mkdir -p "$(dirname "$SASQUATCH_MANIFEST")" 2>/dev/null || true
            printf 'link\t%s\t%s\n' "$dst" "$src" >> "$SASQUATCH_MANIFEST" 2>/dev/null || true
        fi
    else
        warning "Lien impossible à créer : $dst"
        LINKS_SKIPPED+=("$dst")
        return 1
    fi
}

# Détection GPU lecture seule : vendor PCI via /sys/class/drm (aucun spawn
# nvidia-smi, aucun effet). Affiche : nvidia|amd|intel|inconnu (un par ligne,
# dédupliqué). SASQUATCH_DRM_ROOT surchargeable pour les tests.
detect_gpu_vendors() {
    local root="${SASQUATCH_DRM_ROOT:-/sys/class/drm}"
    local f vendor seen=" "
    for f in "$root"/card*/device/vendor; do
        [ -r "$f" ] || continue
        vendor="$(cat "$f" 2>/dev/null)"
        case "$vendor" in
            0x10de) vendor=nvidia ;;
            0x1002) vendor=amd ;;
            0x8086) vendor=intel ;;
            *) continue ;;
        esac
        case "$seen" in *" $vendor "*) ;; *) seen="$seen$vendor "; printf '%s\n' "$vendor" ;; esac
    done
    [ "$seen" = " " ] && printf 'inconnu\n'
    return 0
}

# --- Réseau : jamais remplacer le gestionnaire en silence -----------------
# Lecture seule. Affiche un token par gestionnaire actif OU activé :
# networkmanager | iwd | networkd. systemctl surchargeable pour les tests
# (SASQUATCH_SYSTEMCTL, chemin d'un stub) — aucun effet système ici.
detect_network_managers() {
    local ctl="${SASQUATCH_SYSTEMCTL:-systemctl}" svc token
    command -v "$ctl" >/dev/null 2>&1 || return 0
    for svc in NetworkManager iwd systemd-networkd; do
        case "$svc" in
            NetworkManager) token=networkmanager ;;
            iwd) token=iwd ;;
            systemd-networkd) token=networkd ;;
        esac
        if "$ctl" is-active --quiet "$svc" 2>/dev/null || "$ctl" is-enabled --quiet "$svc" 2>/dev/null; then
            printf '%s\n' "$token"
        fi
    done
}

# Contenu DHCP networkd pour un type d'interface (wlan|ether).
networkd_dhcp_content() {
    printf '[Match]\nType=%s\n\n[Network]\nDHCP=yes\n' "$1"
}

# deploy_networkd_dhcp DIR [SUDO] — écrit les .network DHCP Sasquatch dans
# DIR seulement s'ils sont absents. Un fichier existant différent est
# sauvegardé horodaté, jamais écrasé en silence. SUDO vide = écriture
# directe (tests, dossier temporaire) ; SUDO=sudo en install réelle.
deploy_networkd_dhcp() {
    local dir="$1" sudo_cmd="${2:-}" type name dst tmp
    if [ -n "$sudo_cmd" ]; then
        $sudo_cmd mkdir -p "$dir" || return 1
    else
        mkdir -p "$dir" || return 1
    fi
    for type in wlan ether; do
        name="20-sasquatch-$type.network"
        dst="$dir/$name"
        tmp="$(mktemp)" || return 1
        networkd_dhcp_content "$type" > "$tmp"
        if [ -e "$dst" ] && cmp -s "$tmp" "$dst" 2>/dev/null; then
            info "Config réseau déjà en place : $dst"
            rm -f "$tmp"; continue
        fi
        if [ -e "$dst" ]; then
            local backup="$dst.sasquatch-backup-$(date +%Y%m%d-%H%M%S)"
            if [ -n "$sudo_cmd" ]; then $sudo_cmd cp -a "$dst" "$backup" || { rm -f "$tmp"; return 1; }
            else cp -a "$dst" "$backup" || { rm -f "$tmp"; return 1; }; fi
            info "Config réseau existante sauvegardée : $backup"
        fi
        if [ -n "$sudo_cmd" ]; then
            $sudo_cmd install -m 644 "$tmp" "$dst" || { rm -f "$tmp"; return 1; }
        else
            install -m 644 "$tmp" "$dst" || { rm -f "$tmp"; return 1; }
        fi
        rm -f "$tmp"
        success "Config DHCP déployée : $dst"
    done
}

# Vrai si un .network quelconque existe déjà dans DIR (config utilisateur
# ou autre outil : on ne déploie pas par-dessus sans le dire).
networkd_config_exists() {
    local dir="$1" f
    for f in "$dir"/*.network; do [ -e "$f" ] && return 0; done
    return 1
}
