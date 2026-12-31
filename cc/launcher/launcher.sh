#!/usr/bin/env bash
# Launcher Quickshell maison (Super) — éphémère, aucun process permanent.
# Toggle : un second appel ferme. Fallback documenté : quickshell absent
# → launcher rofi (rofi/scripts/launcher.sh, calcul sur Entrée).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATTERN="[q]uickshell.*cc/launcher/shell\.qml"

launcher_pids() {
    local pid
    for pid in $(pgrep -u "$UID" -x quickshell 2>/dev/null); do
        if tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "$PATTERN"; then
            printf '%s\n' "$pid"
        fi
    done
}

pids="$(launcher_pids)"
if [ -n "$pids" ]; then
    kill -TERM $pids 2>/dev/null || true
    exit 0
fi

if ! command -v quickshell >/dev/null 2>&1; then
    exec "$HOME/.config/rofi/scripts/launcher.sh"
fi

exec quickshell -p "$SCRIPT_DIR/shell.qml"
