#!/bin/bash
# screenshot.sh [full|area|window] [cc]
# Capture d'écran Wayland native (grim + slurp).
#  - fichier PNG dans ~/Pictures/Screenshots
#  - copie dans le presse-papier (wl-copy)
#  - notification aperçu (replace-id : pas d'empilement)
#  - 2e arg "cc" : appelé depuis le Control Center → ferme le CC avant la capture
DIR="$HOME/Pictures/Screenshots"
mkdir -p "$DIR" || { notify-send "Screenshot" "Dossier $DIR inaccessible" -t 2500; exit 1; }
FILE="$DIR/$(date +%Y%m%d_%H%M%S_%N).png"

# appelé depuis le Control Center : on masque le CC avant de capturer
if [[ "${2:-}" == "cc" ]]; then
    hyprctl eval 'hl.dispatch(hl.dsp.window.close({window = "title:^(Sasquatch CC)$"}))' >/dev/null 2>&1
    sleep 0.35
fi

# slurp annulé (Échap) = géométrie vide : « annulée », pas une erreur grim.
case ${1:-} in
    full)   grim "$FILE" ;;
    window) GEO=$(slurp -o -f '%x,%y %wx%h') && [ -n "$GEO" ] && grim -g "$GEO" "$FILE" ;;
    area)   GEO=$(slurp) && [ -n "$GEO" ] && grim -g "$GEO" "$FILE" ;;
    *)
        notify-send "Screenshot" "usage: screenshot.sh [full|area|window] [cc]" -t 2500
        exit 1 ;;
esac

if [[ ! -f "$FILE" || ! -s "$FILE" ]]; then
    notify-send "Screenshot" "Capture annulée" -t 1500
    exit 1
fi

IDFILE="${XDG_RUNTIME_DIR:-/tmp}/sasquatch-screenshot-notif.id"
LAST_ID=$(cat "$IDFILE" 2>/dev/null || echo 0)
case $LAST_ID in ''|*[!0-9]*) LAST_ID=0 ;; esac
if wl-copy < "$FILE"; then
    MSG="$(basename "$FILE") — copié ✓"
else
    MSG="$(basename "$FILE") — copie presse-papier échouée"
fi
notify-send -r "$LAST_ID" -p "Screenshot" "$MSG" -i "$FILE" -t 2500 \
    > "$IDFILE" 2>/dev/null
echo "$FILE"
