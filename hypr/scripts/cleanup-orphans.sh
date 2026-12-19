#!/bin/bash
# cleanup-orphans.sh — purge les process orphelins d'une session Hyprland précédente.
#
# Pourquoi : au relogin / crash / restart d'Hyprland, les process lancés par
# l'ancienne session gardent leur ancienne HYPRLAND_INSTANCE_SIGNATURE dans
# /proc/<pid>/environ. Leur compositor est mort → ils ne s'affichent plus, mais
# ils continuent de tourner et bloquent les nouveaux services :
#   - quickshell → theme-apply.sh voit une "barre vivante" (pgrep) et skip → pas de palette
#   - fcitx5  → singleton : le nouveau `fcitx5 -d` sort → IME japonais (mozc) mort
#   - mako    → socket $XDG_RUNTIME_DIR/mako.sock occupé → le nouveau crashe
#   - CC      → port 8765 occupé par l'ancien server.py → "Address already in use"
#   - wl-paste/polkit/hyprpaper/kitty → doublons ou fenêtres fantômes
#
# Ce script tue tout process de l'utilisateur dont la signature Hyprland diffère
# de l'instance courante. Les process SANS signature (systemd user, dbus,
# serveurs lancés à la main hors session) sont épargnés.
#
# Usage : lancé par autostart.sh en tête de session (ou à la main dans la session).
set -u

CUR_INST="${HYPRLAND_INSTANCE_SIGNATURE:-}"
if [ -z "$CUR_INST" ]; then
    echo "cleanup-orphans: hors session Hyprland — rien à faire"
    exit 0
fi

# Nos propres PIDs uniquement (pas de permission denied sur /proc root).
MY_PIDS="$(ps -u "$(id -u)" -o pid= 2>/dev/null | tr -d ' ')"
[ -n "$MY_PIDS" ] || exit 0

# Lecture en bash pur (read -d '') : l'ancienne version spawnait tr+sed+head
# par PID (~3 exec × tous les process de l'utilisateur, à chaque login).
old_sig() {
    local entry
    [ -r "/proc/$1/environ" ] || return 0
    while IFS= read -r -d '' entry; do
        case "$entry" in
            HYPRLAND_INSTANCE_SIGNATURE=*)
                printf '%s' "${entry#HYPRLAND_INSTANCE_SIGNATURE=}"
                return 0
                ;;
        esac
    done < "/proc/$1/environ" 2>/dev/null
    return 0
}

# Passe 1 : TERM (fermeture propre — fcitx5 emmène mozc_server avec lui)
KILLED=0
for pid in $MY_PIDS; do
    [ "$pid" = "$$" ] && continue
    sig=$(old_sig "$pid")
    if [ -n "$sig" ] && [ "$sig" != "$CUR_INST" ]; then
        kill "$pid" 2>/dev/null && KILLED=1
    fi
done

# Passe 2 : 1.5 s pour sortir proprement, puis KILL les survivants.
# Rien tué (login propre, cas normal) → pas d'attente : autostart enchaîne
# sans le délai systématique de 1.5 s à chaque login.
[ "$KILLED" = 1 ] || { echo "cleanup-orphans: aucun orphelin"; exit 0; }
sleep 1.5
for pid in $MY_PIDS; do
    [ "$pid" = "$$" ] && continue
    [ -d "/proc/$pid" ] || continue
    sig=$(old_sig "$pid")
    if [ -n "$sig" ] && [ "$sig" != "$CUR_INST" ]; then
        kill -9 "$pid" 2>/dev/null
    fi
done

echo "cleanup-orphans: purge session précédente terminée"
exit 0
