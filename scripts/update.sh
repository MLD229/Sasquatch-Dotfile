#!/bin/bash
# update.sh — mise à jour Sasquatch sûre, sans tuer la session.
#   git pull fast-forward seulement (refuse arbre sale ou divergent),
#   relink des liens ~/.config (sauvegarde horodatée, jamais rm -rf),
#   daemon-reload + redémarrage ciblé des services user Sasquatch actifs,
#   doctor lecture seule en contrôle final.
# Options : --dry-run (plan seulement), --no-restart,
#           --session (quitte Hyprland après, relogin — explicite seulement).
# Jamais de reboot automatique. Codes : 0 ok, 2 dégradé, 1 échec/refus.
set -u
DRY=0; RESTART=1; SESSION=0
for a in "$@"; do case "$a" in
  --dry-run) DRY=1;; --no-restart) RESTART=0;; --session) SESSION=1;;
  -h|--help) sed -n '2,10p' "$0"; exit 0;;
  *) echo "Option inconnue : $a" >&2; exit 1;;
esac; done
DOTDIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
cd "$DOTDIR" || exit 1
say() { printf '%s\n' "$*"; }

# Fichiers régénérés par le thème (palette wallpaper) : sales en permanence
# chez l'utilisateur, ils ne doivent pas bloquer l'update. On les sauvegarde
# puis on les restaure avant pull, theme-apply les régénère.
GENERATED="kitty/kitty.conf hypr/theme.lua hypr/hyprlock.conf mako/config rofi/themes/colors.rasi fastfetch/config.jsonc"
# État runtime suivi par git mais écrit par l'usage (épingles barre, réglages
# Settings, timeouts hypridle) : même traitement, sauf restauration après
# pull — l'état de l'utilisateur gagne sur les défauts amont, et la
# sauvegarde ci-dessous garde une copie des deux côtés.
RUNTIME="cc/bar/bar.json settings/settings.json hypr/hypridle.conf"
DIRTY="$(git status --porcelain | grep -vE '^.. (kitty/kitty\.conf|hypr/theme\.lua|hypr/hyprlock\.conf|mako/config|rofi/themes/colors\.rasi|fastfetch/config\.jsonc|cc/bar/bar\.json|settings/settings\.json|hypr/hypridle\.conf)$' || true)"
if [ -n "$DIRTY" ]; then
  say "Refus : arbre sale, modifications locales présentes (commit ou stash d'abord) :"
  printf '%s\n' "$DIRTY"; exit 1
fi
OLD="$(git rev-parse HEAD)"
BRANCH="$(git branch --show-current)"
[ -n "$BRANCH" ] || { say "Refus : HEAD détaché."; exit 1; }
git fetch --quiet origin "$BRANCH" || { say "Échec fetch."; exit 1; }
NEW="$(git rev-parse "origin/$BRANCH")"
if [ "$OLD" = "$NEW" ]; then say "Déjà à jour : ${OLD:0:7}"; 
elif git merge-base --is-ancestor "$OLD" "$NEW"; then
  say "Mise à jour ${OLD:0:7} -> ${NEW:0:7} :"; git log --oneline "$OLD..$NEW"
else
  say "Refus : historique divergent, pas de fast-forward possible."; exit 1
fi
[ "$DRY" = 1 ] && { say "[dry-run] pull ff, relink, restart services, doctor — rien touché."; exit 0; }

STATE="$HOME/.local/state/sasquatch"; mkdir -p "$STATE"
printf '%s %s\n' "$(date -Is)" "$OLD" >> "$STATE/update-history.tsv"
FAIL=0
if [ "$OLD" != "$NEW" ]; then
  # Sauvegarde de tout fichier généré/runtime localement modifié (stagé ou
  # non, supprimé ou non suivi), puis restauration fichier par fichier :
  # un pathspec non suivi dans la liste (hypr/theme.lua, gitignoré) faisait
  # échouer le checkout ENTIER en silence, et l'update partait sale.
  # Sauvegarde impossible = refus avant tout checkout destructeur.
  BACKUP="$STATE/backup-$(date +%Y%m%d-%H%M%S)-$$"
  for f in $GENERATED $RUNTIME; do
    if git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      git diff --quiet HEAD -- "$f" 2>/dev/null && continue
      if [ -f "$f" ]; then
        mkdir -p "$BACKUP/$(dirname "$f")" && cp -a "$f" "$BACKUP/$f" \
          || { say "Refus : sauvegarde impossible pour $f, rien touché."; exit 1; }
      else
        mkdir -p "$BACKUP/.deleted/$(dirname "$f")" && touch "$BACKUP/.deleted/$f" \
          || { say "Refus : sauvegarde impossible pour $f, rien touché."; exit 1; }
      fi
    elif [ -f "$f" ]; then
      mkdir -p "$BACKUP/$(dirname "$f")" && cp -a "$f" "$BACKUP/$f" \
        || { say "Refus : sauvegarde impossible pour $f, rien touché."; exit 1; }
    fi
  done
  [ -d "$BACKUP" ] && say "État local sauvegardé : $BACKUP"
  # L'état runtime de l'utilisateur revient par-dessus les défauts amont
  # (et aussi si le merge échoue : jamais d'état retiré sans retour).
  restore_runtime() {
    local f rc=0
    for f in $RUNTIME; do
      if [ -f "$BACKUP/$f" ]; then
        mkdir -p "$(dirname "$f")" && cp -a "$BACKUP/$f" "$f" || rc=1
      elif [ -f "$BACKUP/.deleted/$f" ]; then
        rm -f "$f" || rc=1
      fi
    done
    return $rc
  }
  for f in $GENERATED $RUNTIME; do
    if git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      git checkout HEAD -- "$f" || { restore_runtime; say "Refus : restauration de $f impossible avant pull, sauvegarde : $BACKUP"; exit 1; }
    elif [ -f "$f" ] && git cat-file -e "$NEW:$f" 2>/dev/null; then
      # Non suivi ici mais suivi par l'amont : le merge refuserait à
      # chaque update. Déjà sauvegardé ci-dessus, on libère le chemin.
      rm -f "$f" || { restore_runtime; say "Refus : $f non suivi bloque le pull, sauvegarde : $BACKUP"; exit 1; }
    fi
  done
  if ! git merge --ff-only --quiet "$NEW"; then
    if restore_runtime; then say "Échec pull ff, état runtime restauré (sauvegarde : $BACKUP)."
    else say "Échec pull ff ET restauration runtime incomplète, sauvegarde : $BACKUP"; fi
    exit 1
  fi
  restore_runtime || { say "Restauration runtime incomplète, sauvegarde : $BACKUP"; FAIL=1; }
fi

# Relink seulement : mêmes paires que doctor/install, aucun effet système.
# FAIL n'est pas remis à zéro : une restauration runtime incomplète plus
# haut doit rester un code dégradé (2), pas un succès annoncé.
DRY_RUN=0; ASSUME_YES=1; source "$DOTDIR/install-lib.sh"
for pair in hypr\|hypr rofi\|rofi mako\|mako kitty\|kitty fcitx5\|fcitx5 \
            fish\|fish fastfetch\|fastfetch starship.toml\|starship.toml \
            scripts\|scripts cc\|cc wp\|wp pl\|pl aiko\|aiko mpd\|mpd \
            settings\|settings subpage\|subpage gtk-3.0\|themes/gtk/gtk-3.0 \
            gtk-4.0\|themes/gtk/gtk-4.0 kdeglobals\|themes/qt/kdeglobals \
            mimeapps.list\|mimeapps.list; do
  link "$DOTDIR/${pair#*|}" "$HOME/.config/${pair%%|*}" || FAIL=1
done
# Un lien refusé/ignoré ne doit pas annuler la mise à jour : dégradé, pas rollback.
[ "$FAIL" = 1 ] && say "Relink partiel : certains liens ignorés (voir ci-dessus), mise à jour conservée."

# Services user ciblés : seulement ceux actifs, jamais la session.
if [ "$RESTART" = 1 ] && command -v systemctl >/dev/null; then
  systemctl --user daemon-reload 2>/dev/null || true
  for svc in sasquatch-cc sasquatch-sidebar sasquatch-bg sasquatch-bar; do
    if systemctl --user is-active --quiet "$svc" 2>/dev/null; then
      systemctl --user restart "$svc" && say "Redémarré : $svc" || say "Échec restart : $svc"
    fi
  done
  command -v makoctl >/dev/null && makoctl reload 2>/dev/null || true
fi

"$DOTDIR/scripts/doctor.sh"; DOC=$?
say "Update terminé : $(git rev-parse --short HEAD) (doctor=$DOC)"
if [ "$SESSION" = 1 ]; then
  say "--session demandé : fermeture Hyprland, reconnecte-toi."
  command -v hyprctl >/dev/null && hyprctl dispatch exit
fi
[ "$DOC" = 0 ] && [ "$FAIL" = 0 ] && exit 0 || exit 2
