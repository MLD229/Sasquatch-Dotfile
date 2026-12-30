#!/bin/bash
# rollback.sh — défait les liens créés par install.sh, depuis le manifeste
# ~/.local/state/sasquatch/install-manifest.tsv (écrit par link()).
#
# Règles (audit 2026-12-30) : ne retirer QUE le lien géré (encore pointé
# vers la source du manifeste), restaurer la sauvegarde seulement si la
# destination est libre, ne jamais écraser un fichier modifié depuis,
# ne jamais toucher ~/songs, wallpapers, modèles, données Aiko.
# Les paquets ne sont pas désinstallés (liste présentée par install.sh).
#
# Usage : rollback.sh [--apply]   (défaut : dry-run, affiche seulement)
set -u

APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1
MANIFEST="${SASQUATCH_MANIFEST:-$HOME/.local/state/sasquatch/install-manifest.tsv}"

if [ ! -f "$MANIFEST" ]; then
    echo "rollback: aucun manifeste ($MANIFEST) — rien à défaire"
    exit 0
fi

# Dernière action par destination gagne (réinstallations successives).
declare -A LINK_SRC BACKUP_PATH
while IFS=$'\t' read -r kind dst val; do
    case "$kind" in
        link) LINK_SRC["$dst"]="$val" ;;
        backup) BACKUP_PATH["$dst"]="$val" ;;
    esac
done < "$MANIFEST"

for dst in "${!LINK_SRC[@]}"; do
    src="${LINK_SRC[$dst]}"
    link_managed=0
    if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
        link_managed=1
        if [ "$APPLY" = 1 ]; then
            rm -f "$dst" && echo "rollback: lien retiré $dst"
        else
            echo "rollback: [dry-run] retirerait le lien $dst"
        fi
    elif [ -e "$dst" ] || [ -L "$dst" ]; then
        echo "rollback: $dst modifié depuis l'install — laissé intact"
        continue
    fi
    backup="${BACKUP_PATH[$dst]:-}"
    if [ -n "$backup" ] && { [ -e "$backup" ] || [ -L "$backup" ]; }; then
        # En dry-run, le lien géré est encore là mais serait retiré avant
        # la restauration : il ne bloque pas la sauvegarde.
        if { [ -e "$dst" ] || [ -L "$dst" ]; } && ! { [ "$APPLY" != 1 ] && [ "$link_managed" = 1 ]; }; then
            echo "rollback: sauvegarde $backup non restaurée ($dst occupé)"
        elif [ "$APPLY" = 1 ]; then
            mv "$backup" "$dst" && echo "rollback: restauré $backup -> $dst"
        else
            echo "rollback: [dry-run] restaurerait $backup -> $dst"
        fi
    fi
done

[ "$APPLY" = 1 ] || echo "rollback: dry-run — relancer avec --apply pour appliquer"
exit 0
