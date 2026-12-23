#!/bin/bash
# osd.sh — OSD barre de progression (rofi) pour volume/luminosité.
# Usage : osd.sh <label> <percent> [icon]
# Anti-superposition : tue l'OSD précédent (pkill) avant d'en lancer un nouveau.
LABEL="${1:-}"
PCT="${2:-}"
ICON="${3:-󰓃}"
case $PCT in ''|*[!0-9]*) exit 1 ;; esac
# Borne avant l'arithmétique : un PCT démesuré déborderait en négatif (bash 64 bits).
[ "${#PCT}" -gt 4 ] && PCT=9999

# Tue l'OSD précédent s'il existe (course-safe pendant les rafales bindel).
# [r]ofi : pattern bracketé — un pkill -f non bracketé s'auto-matcherait
# quand la cmdline du shell contient le pattern.
pkill -u "$UID" -f "[r]ofi.*osd.rasi" 2>/dev/null

BARW=16
# Volume jusqu'à 150 % (wpctl -l 1.5) : barre pleine, pourcentage affiché tel quel.
FILLED=$(( PCT * BARW / 100 ))
[ "$FILLED" -gt "$BARW" ] && FILLED=$BARW
BAR=""
for ((i=0; i<BARW; i++)); do
    if [ "$i" -lt "$FILLED" ]; then BAR="${BAR}━"; else BAR="${BAR}─"; fi
done

printf '%s  %s\n%s  %s%%\n' "$ICON" "$LABEL" "$BAR" "$PCT" | \
    rofi -dmenu -theme ~/.config/rofi/themes/osd.rasi -no-custom -lines 2 -p "" &
RPID=$!
sleep 0.9
kill "$RPID" 2>/dev/null
exit 0
