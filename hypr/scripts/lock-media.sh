#!/bin/bash
# lock-media.sh — now playing pour hyprlock (pollé via cmd[update:2000]).
# Sortie : "♫ titre — artiste" si quelque chose joue, sinon vide → label invisible.
set -u

# -f : une réponse HTTP d'erreur (403/500) vaut serveur injoignable, pas
# un JSON à parser. Un seul jq pour les 3 champs (pollé toutes les 2 s au
# lock) ; @tsv échappe tab/newline éventuels du titre au lieu de casser
# le découpage. Types non-chaîne (réponse inattendue) → champ vide.
out=$(curl -sf -m 1 http://127.0.0.1:8765/api/music/status 2>/dev/null) || exit 0
[ -z "$out" ] && exit 0

IFS=$'\t' read -r playing title artist <<< "$(printf '%s' "$out" | jq -r '
    [ (.playing == true),
      (if (.title | type) == "string" then .title else "" end),
      (if (.artist | type) == "string" then .artist else "" end) ] | @tsv
' 2>/dev/null)"
[ "$playing" = "true" ] || exit 0
[ -n "$title" ] || exit 0

# hyprlock rend le markup Pango des cmd (cf. lock-ja.py) : un titre/artiste
# contenant & < > (ex. « Tom & Jerry », « <3 ») casserait le label.
# Échapper avant affichage (& en premier ; \& car bash ≥ 5.2 étend un &
# non échappé dans le remplacement en texte matché — patsub_replacement).
title=${title//&/\&amp;}; title=${title//</\&lt;}; title=${title//>/\&gt;}
artist=${artist//&/\&amp;}; artist=${artist//</\&lt;}; artist=${artist//>/\&gt;}
if [ -n "$artist" ]; then
    printf '♫ %s — %s\n' "$title" "$artist"
else
    printf '♫ %s\n' "$title"
fi
