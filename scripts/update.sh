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
# chez l'utilisateur, ils ne doivent pas bloquer l'update. On les restaure
# avant pull, theme-apply les régénère.
GENERATED="kitty/kitty.conf hypr/theme.lua hypr/hyprlock.conf mako/config rofi/themes/colors.rasi fastfetch/config.jsonc"
DIRTY="$(git status --porcelain | grep -vE '^.. (kitty/kitty\.conf|hypr/theme\.lua|hypr/hyprlock\.conf|mako/config|rofi/themes/colors\.rasi|fastfetch/config\.jsonc|cc/bar/bar\.json)$' || true)"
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
git checkout -- $GENERATED 2>/dev/null || true
[ "$OLD" != "$NEW" ] && { git merge --ff-only --quiet "$NEW" || { say "Échec pull ff."; exit 1; }; }

# Relink seulement : mêmes paires que doctor/install, aucun effet système.
DRY_RUN=0; ASSUME_YES=1; source "$DOTDIR/install-lib.sh"
FAIL=0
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
