#!/bin/bash
# brightness.sh — luminosité (brightnessctl) + notification mako
# replace-id : les notifications se remplacent (pas de superposition en rafale)
IDFILE="${XDG_RUNTIME_DIR:-/tmp}/sasquatch-brightness-notif.id"

case ${1:-} in
    up)   brightnessctl set 5%+ ;;
    down) brightnessctl set 5%- ;;
    '')   ;;  # sans argument : afficher l'état
    *)    echo "Usage: $0 {up|down}" >&2; exit 2 ;;
esac

# brightnessctl absent / pas de backlight : ne pas afficher un faux « 0 % ».
PCT=$(brightnessctl get 2>/dev/null)
MAX=$(brightnessctl max 2>/dev/null)
case $PCT in ''|*[!0-9]*)
    notify-send "Luminosité" "brightnessctl indisponible" -t 2000 2>/dev/null || true
    exit 1 ;;
esac
# MAX absent/0 (pas de backlight) : pas de division par zéro, VAL reste vide.
case $MAX in ''|*[!0-9]*|0) VAL=0 ;; *) VAL=$(( PCT * 100 / MAX )) ;; esac
LAST_ID=$(cat "$IDFILE" 2>/dev/null || echo 0)
case $LAST_ID in ''|*[!0-9]*) LAST_ID=0 ;; esac

notify-send -r "$LAST_ID" -p "Luminosité" "$VAL%" -t 1200 > "$IDFILE"
~/.config/scripts/osd.sh "Luminosité" "$VAL" "󰃟"
