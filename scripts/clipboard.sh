#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Presse-papier (cliphist + rofi)
#  SUPER+V : historique du presse-papier, copie la sélection
#  SUPER+V (déjà ouvert) : referme (toggle)
# ─────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
THEME="$SCRIPT_DIR/../rofi/themes/sasquatch.rasi"
PIDFILE="${XDG_RUNTIME_DIR:-/tmp}/sasquatch-clipboard.pid"

# Si cliphist est absent (requirements cliphist) → message explicite.
if ! command -v cliphist >/dev/null 2>&1; then
    notify-send "Presse-papier" "cliphist introuvable — installe cliphist" -t 3000 2>/dev/null
    exit 1
fi

# Toggle : si le presse-papier est déjà ouvert → le refermer.
# Piège : vérifier que le PID stocké est bien rofi — un PID réutilisé après
# relogin (kill -0 répond « vivant » à tort) tuerait un processus innocent.
_pid="$(cat "$PIDFILE" 2>/dev/null || true)"
case $_pid in ''|*[!0-9]*) _pid="" ;; esac
if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null \
    && [ "$(cat "/proc/$_pid/comm" 2>/dev/null)" = "rofi" ]; then
    kill "$_pid" 2>/dev/null
    rm -f "$PIDFILE"
    exit 0
fi
rm -f "$PIDFILE"

OUT="$(mktemp)"
# Historique vide → rien à afficher (rofi 2.0 sortirait aussitôt avec
# stdin vide + -no-custom, on dirait « ça marche pas »). Message explicite.
HIST_LIST="$(mktemp)"
cliphist list > "$HIST_LIST" 2>/dev/null
if [ ! -s "$HIST_LIST" ]; then
    notify-send "Presse-papier" "Historique vide — copie quelque chose d'abord" -t 2000
    rm -f "$OUT" "$HIST_LIST"
    exit 0
fi
rofi \
    -dmenu \
    -theme "$THEME" \
    -p "  Presse-papier" \
    -i \
    -no-custom \
    "$@" <"$HIST_LIST" >"$OUT" 2>/dev/null &
RPID=$!
echo "$RPID" > "$PIDFILE"
wait "$RPID"
rm -f "$PIDFILE" "$HIST_LIST"
SELECTION="$(cat "$OUT")"
rm -f "$OUT"

[ -n "$SELECTION" ] && printf '%s\n' "$SELECTION" | cliphist decode | wl-copy
