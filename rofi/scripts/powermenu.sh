#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Power Menu
#  Menu d'alimentation avec icônes Nerd Font
# ─────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
THEME="$SCRIPT_DIR/../themes/sasquatch.rasi"

# Rofi absent (install partielle) : le menu ne s'ouvrait pas, en silence.
if ! command -v rofi >/dev/null 2>&1; then
    command -v notify-send >/dev/null 2>&1 && \
        notify-send -a "Alimentation" "Menu indisponible" \
            "rofi absent : sudo pacman -S rofi" 2>/dev/null
    echo "rofi introuvable" >&2
    exit 127
fi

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

# Session graphique courante (XDG_SESSION_ID, repli Display du user).
session_id() {
    local session="${XDG_SESSION_ID:-}"
    [ -n "$session" ] || session="$(loginctl show-user "$USER" -p Display --value 2>/dev/null)"
    printf '%s' "$session"
}

# Déconnexion = CETTE session graphique, pas terminate-user qui tue aussi
# les sessions TTY/SSH du même compte.
logout() {
    local session
    session="$(session_id)"
    [ -n "$session" ] && loginctl terminate-session "$session"
}

# Verrouillage de CETTE session aussi : sans ID, loginctl devine la
# session de l'appelant, ce qui peut rater quand l'environnement du
# bind ne porte pas XDG_SESSION_ID. Repli sans ID si rien de résolu.
lock() {
    local session
    session="$(session_id)"
    if [ -n "$session" ]; then
        loginctl lock-session "$session"
    else
        loginctl lock-session
    fi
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
    "$LOCK")      lock || fail "Verrouiller" ;;
    *)            exit 0 ;;
esac
