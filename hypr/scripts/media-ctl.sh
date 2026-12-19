#!/bin/bash
# media-ctl.sh <toggle|next|prev|stop>
# Contrôle musique depuis le lock (bindl) : API CC (MPRIS + MPD + web unifiés),
# fallback playerctl si le serveur CC est down.
set -u

cmd="${1:-toggle}"
# Liste fermée : $cmd part dans l'URL du POST tokenisé — un argument libre
# (ex. ../../…) viserait une autre route de l'API locale avec le token.
case "$cmd" in
    toggle|next|prev|stop) ;;
    *) echo "usage: media-ctl.sh <toggle|next|prev|stop>" >&2; exit 2 ;;
esac
api="http://127.0.0.1:8765/api/music/$cmd"

# Ping léger /api/palette (comme pl.sh/wp.sh) plutôt que /api/stats, qui
# réveille l'échantillonnage Metrics ; -f : un 403/500 vaut serveur down
# et déclenche le fallback playerctl au lieu d'un POST perdu en silence.
if curl -sf -m 1 http://127.0.0.1:8765/api/palette >/dev/null 2>&1; then
    printf 'X-Sasquatch-Token: %s\n' "$(cat "${XDG_STATE_HOME:-$HOME/.local/state}/sasquatch/token" 2>/dev/null)" \
        | curl -s -m 2 -H @- -X POST "$api" >/dev/null 2>&1
    exit 0
fi

case "$cmd" in
    toggle) playerctl play-pause 2>/dev/null ;;
    next)   playerctl next 2>/dev/null ;;
    prev)   playerctl previous 2>/dev/null ;;
    stop)   playerctl stop 2>/dev/null ;;
esac
exit 0
