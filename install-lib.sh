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
            local confirm
            read -rp "  ⚠ '$dst' est un lien vers $(readlink "$dst"). Le remplacer ? [y/N] " confirm || confirm=""
            [[ "$confirm" =~ ^[Yy]$ ]] || { warning "Ignoré : $dst"; LINKS_SKIPPED+=("$dst"); return 1; }
        fi
        rm -f "$dst" || { warning "Lien impossible à retirer : $dst"; LINKS_SKIPPED+=("$dst"); return 1; }
    elif [ -e "$dst" ]; then
        if [ "$ASSUME_YES" != 1 ]; then
            local confirm
            read -rp "  ⚠ '$dst' existe déjà. Le sauvegarder puis lier ? [y/N] " confirm || confirm=""
            [[ "$confirm" =~ ^[Yy]$ ]] || { warning "Ignoré : $dst"; LINKS_SKIPPED+=("$dst"); return 1; }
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
