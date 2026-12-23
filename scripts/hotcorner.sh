#!/usr/bin/env bash
# hotcorner.sh — coin supérieur gauche = même action que Super+X (libérer le
# workspace / show desktop).
#
# Pourquoi un démon qui sonde au lieu d'un `MouseArea` : le coin appartient à
# la fenêtre qui l'occupe, donc une surface layer ne reçoit jamais le survol
# quand une fenêtre est plein écran. `hyprctl cursorpos` lit la position
# globale, quel que soit ce qu'il y a dessous.
#
# Réglages : zone 8x8 px, 2 relevés consécutifs (≈400 ms de maintien), puis
# obligation de sortir du coin avant de re-déclencher.
set -uo pipefail

# Lancé comme service systemd --user, ce script n'hérite pas de l'environnement
# Wayland : sans signature, `hyprctl` échoue à chaque sonde (200 ms) et le coin
# ne se déclenche jamais. On la retrouve depuis le socket runtime.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
# (Re)résout la signature de l'instance Hyprland vivante la plus récente.
# Appelée au départ ET après une série d'échecs : un service démarré avant
# Hyprland (ou survivant à un redémarrage de session) gardait sinon une
# signature morte et sondait dans le vide pour toujours (Restart=always ne
# sert à rien, la boucle ne sort jamais).
resolve_signature() {
    local sig
    sig="$(ls -t "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -n1)"
    if [ -n "$sig" ]; then
        HYPRLAND_INSTANCE_SIGNATURE="$sig"
        export HYPRLAND_INSTANCE_SIGNATURE
    fi
}
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || [ ! -d "$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE" ]; then
    resolve_signature
fi
export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}"

ZONE="${HOTC_ZONE:-8}"
POLL="${HOTC_POLL:-0.2}"
ACTION="${HOTC_ACTION:-$HOME/.config/scripts/showdesktop.sh}"
# Réglages invalides : un POLL non numérique ferait échouer sleep à chaque
# tour → boucle occupée qui spawn hyprctl en continu.
case $ZONE in ''|*[!0-9]*) ZONE=8 ;; esac
case $POLL in ''|*[!0-9.]*|*.*.*) POLL=0.2 ;; esac

seen=0
armed=1
fails=0

while :; do
    read -r x y <<<"$(hyprctl cursorpos 2>/dev/null | tr -d ',')"
    # Coordonnées entières signées uniquement (sortie d'erreur hyprctl écartée).
    case ${x:-} in ''|*[!0-9-]*|-|*--*) x="" ;; esac
    case ${y:-} in ''|*[!0-9-]*|-|*--*) y="" ;; esac
    if [ -z "${x:-}" ] || [ -z "${y:-}" ]; then
        fails=$((fails + 1))
        # ≈5 s d'échecs (25 × 0,2 s) : la signature est probablement périmée.
        if [ "$fails" -ge 25 ]; then
            resolve_signature
            fails=0
        fi
        sleep "$POLL"; continue
    fi
    fails=0
    # x >= 0 aussi : un moniteur à gauche du principal a des x négatifs, et
    # tout son bord supérieur déclenchait le coin (x <= ZONE toujours vrai).
    if [ "$x" -ge 0 ] && [ "$x" -le "$ZONE" ] && [ "$y" -ge 0 ] && [ "$y" -le "$ZONE" ]; then
        seen=$((seen + 1))
        if [ "$armed" = "1" ] && [ "$seen" -ge 2 ]; then
            armed=0
            # Journal minimal : chaque déclenchement, avec la sortie réelle du
            # script (un échec silencieux a déjà laissé 14 fenêtres cachées
            # sans fichier d'état).
            log="${XDG_STATE_HOME:-$HOME/.local/state}/sasquatch-hotcorner.log"
            mkdir -p "$(dirname "$log")"
            # Rotation simple : le journal ne grossit pas sans borne.
            if [ -f "$log" ] && [ "$(stat -c %s "$log" 2>/dev/null || echo 0)" -gt 262144 ]; then
                mv -f "$log" "$log.1" 2>/dev/null || true
            fi
            { echo "[$(date +%H:%M:%S)] trigger cursor=$x,$y state=${XDG_RUNTIME_DIR:-unset}"; "$ACTION" 2>&1; } >>"$log"
            notify-send -t 1200 "Bureau" "Coin supérieur gauche" 2>/dev/null || true
        fi
    else
        seen=0
        if [ "$armed" = "0" ]; then
            armed=1
        fi
    fi
    sleep "$POLL"
done
