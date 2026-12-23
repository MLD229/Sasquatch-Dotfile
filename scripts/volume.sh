#!/bin/bash
# volume.sh — volume (wpctl) + notification mako
# replace-id : les notifications se remplacent (pas de superposition en rafale)
IDFILE="${XDG_RUNTIME_DIR:-/tmp}/sasquatch-volume-notif.id"

case ${1:-} in
    up)   wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ 5%+ ;;
    down) wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%- ;;
    mute) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
    '')   ;;  # sans argument : afficher l'état
    *)    echo "Usage: $0 {up|down|mute}" >&2; exit 2 ;;
esac

# wpctl absent/en échec : ne pas afficher un faux « 0 % ».
if ! VOL_LINE=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null) || [ -z "$VOL_LINE" ]; then
    notify-send "Volume" "wpctl indisponible" -t 2000 2>/dev/null || true
    exit 1
fi
VOL=$(printf '%s' "$VOL_LINE" | awk '{print int($2*100)}')
case $VOL in ''|*[!0-9]*) VOL=0 ;; esac
MUTED=$(printf '%s' "$VOL_LINE" | grep -c MUTED)
LAST_ID=$(cat "$IDFILE" 2>/dev/null || echo 0)
case $LAST_ID in ''|*[!0-9]*) LAST_ID=0 ;; esac

if [ "$MUTED" -gt 0 ]; then
    notify-send -r "$LAST_ID" -p "Volume" "Muet" -t 1200 > "$IDFILE"
    ~/.config/scripts/osd.sh "Volume" 0 "󰝟"
else
    notify-send -r "$LAST_ID" -p "Volume" "$VOL%" -t 1200 > "$IDFILE"
    if [ "$VOL" -le 33 ]; then ICON="󰕿"; elif [ "$VOL" -le 66 ]; then ICON="󰖀"; else ICON="󰕾"; fi
    ~/.config/scripts/osd.sh "Volume" "$VOL" "$ICON"
fi
