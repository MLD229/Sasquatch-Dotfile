#!/usr/bin/env bash
# Sasquatch Control Center — toggle launcher.
#
# Le serveur backend est un service systemd user (sasquatch-cc.service) :
# Restart=always + logs journald → plus de crash silencieux ni de cava
# orphelin au relogin (le service n'a PAS de signature Hyprland, donc
# cleanup-orphans.sh ne le tue plus). Ce script ne fait que toggler la
# fenêtre Quickshell et garantir que le service est actif.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WIN_TITLE="Sasquatch CC"

# Module de widgets partagé (Sasquatch.Widgets) — brief widgets v1 §0.1 :
# le partage de code entre processus Quickshell passe par QML_IMPORT_PATH.
if [ -d "$HOME/.config/cc/widgets" ]; then
    export QML_IMPORT_PATH="$HOME/.config/cc/widgets${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}"
fi

# Détection robuste de fenêtre : parse du JSON hyprctl avec python
# (grep échoue sur sortie vide/erronée).
window_open() {
    python3 - "$WIN_TITLE" <<'EOF'
import json, subprocess, sys
title = sys.argv[1]
try:
    out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=3)
    data = json.loads(out.stdout)
    sys.exit(0 if any(title in (c.get("title") or "") for c in data) else 1)
except Exception:
    sys.exit(1)
EOF
}

# `cc.sh open <id>` : ouvrir la page d'un widget (clic sur le fond).
OPEN_ID=""
if [ "${1:-}" = "open" ]; then
    OPEN_ID="${2:-}"
fi

# CC déjà ouvert + widget demandé : on lui parle par l'IPC de Quickshell.
if [ -n "$OPEN_ID" ] && window_open; then
    quickshell ipc -p "$SCRIPT_DIR/main.qml" call cc open "$OPEN_ID"
    exit $?
fi

# Toggle OFF : si la fenêtre CC est déjà ouverte, la fermer.
if window_open; then
    # Hyprland >= 0.57 : `hyprctl dispatch closewindow` (syntaxe hyprlang) a
    # disparu — le dispatcher est désormais du Lua (hl.dsp.window.close).
    printf -v __code 'hl.dispatch(hl.dsp.window.close({window = "title:^(%s)$"}))' "$WIN_TITLE"
    hyprctl eval "$__code" >/dev/null 2>&1
    # Attendre la disparition réelle : un process caché derrière une
    # fenêtre démapée garderait l'input plein écran en invisible
    # (bug signalé par Moha le 2026-12-31). S'il traîne, on le purge.
    for _ in $(seq 1 10); do
        window_open || break
        sleep 0.1
    done
    if window_open; then
        pkill -f "[q]uickshell.*cc/main.qml" >/dev/null 2>&1 || true
    fi
    exit 0
fi

# Purge des instances quickshell orphelines de ce panneau, puis attendre
# leur sortie avant d'en lancer une nouvelle (pas de double instance).
pkill -f "[q]uickshell.*cc/main.qml" >/dev/null 2>&1 || true
for _ in $(seq 1 10); do
    pgrep -f "[q]uickshell.*cc/main.qml" >/dev/null 2>&1 || break
    sleep 0.1
done

# Garantir le serveur backend (service systemd user, idempotent).
if ! systemctl --user is-active --quiet sasquatch-cc; then
    systemctl --user start sasquatch-cc
fi

# Attente de la réponse du serveur (max ~6s — démarrage en ~1s).
server_up=0
for i in $(seq 1 30); do
    if curl -s -o /dev/null -m 1 "http://127.0.0.1:8765/api/stats"; then
        server_up=1
        break
    fi
    sleep 0.2
done

if [ "$server_up" -ne 1 ]; then
    notify-send "Sasquatch CC" "Serveur injoignable (port 8765) — logs : journalctl --user -u sasquatch-cc" -t 3000
    exit 1
fi

SASQUATCH_CC_OPEN="$OPEN_ID" quickshell -p "$SCRIPT_DIR/main.qml"
