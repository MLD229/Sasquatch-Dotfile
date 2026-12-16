#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Power Menu
#  Menu d'alimentation avec icônes Nerd Font
# ─────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
THEME="$SCRIPT_DIR/../themes/sasquatch.rasi"

# Options
SHUTDOWN="󰐥  Éteindre"
REBOOT="󰜉  Redémarrer"
SUSPEND="󰤄  Veille"
LOGOUT="󰍃  Déconnexion"
LOCK="󰌾  Verrouiller"
CANCEL="  Annuler"

# Lancer rofi
CHOICE=$(printf "%s\n%s\n%s\n%s\n%s\n%s" \
    "$LOCK" "$SUSPEND" "$LOGOUT" "$REBOOT" "$SHUTDOWN" "$CANCEL" \
    | rofi -dmenu \
           -theme "$THEME" \
           -p "󰐥  Alimentation" \
           -lines 6 \
           -no-custom \
           "$@")

# Échec silencieux = menu qui se ferme sans rien faire (inhibiteur logind,
# polkit…) : prévenir au lieu de laisser croire que l'action est partie.
fail() { notify-send -a "Alimentation" "Action échouée" "$1" 2>/dev/null; }

# Déconnexion = CETTE session graphique, pas terminate-user qui tue aussi
# les sessions TTY/SSH du même compte.
logout() {
    local session="${XDG_SESSION_ID:-}"
    [ -n "$session" ] || session="$(loginctl show-user "$USER" -p Display --value 2>/dev/null)"
    [ -n "$session" ] && loginctl terminate-session "$session"
}

case "$CHOICE" in
    "$SHUTDOWN")  dbus-send --system --print-reply --dest=org.freedesktop.login1 \
                    /org/freedesktop/login1 org.freedesktop.login1.Manager.PowerOff boolean:false \
                    >/dev/null || fail "Éteindre" ;;
    "$REBOOT")    dbus-send --system --print-reply --dest=org.freedesktop.login1 \
                    /org/freedesktop/login1 org.freedesktop.login1.Manager.Reboot boolean:false \
                    >/dev/null || fail "Redémarrer" ;;
    "$SUSPEND")   systemctl suspend || fail "Veille" ;;
    "$LOGOUT")    logout || fail "Déconnexion" ;;
    "$LOCK")      loginctl lock-session || fail "Verrouiller" ;;
    *)            exit 0 ;;
esac
