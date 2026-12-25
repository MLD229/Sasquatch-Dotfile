#!/usr/bin/env bash
# Sasquatch Wallpaper Picker — toggle launcher (Quickshell, Super+Y).
#
# Remplace waypaper comme outil de changement de wallpaper. Backend = serveur
# CC (sasquatch-cc, port 8765) : /api/wallpapers (liste), /api/wallpaper/apply
# (apply-wallpaper.sh → theme-apply.sh → toute la palette suit), /api/wallpaper/
# pick (zenity dossier/fichier). L'UI suit la palette du thème.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WIN_TITLE="Sasquatch Wallpaper"

# Détection robuste de fenêtre : parse du JSON hyprctl avec python
# (grep échoue sur sortie vide/erronée).
window_open() {
    python3 - "$WIN_TITLE" <<'EOF'
import json, subprocess, sys
title = sys.argv[1]
try:
    out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=3)
    data = json.loads(out.stdout)
    # Titre EXACT : un onglet navigateur contenant le titre ne doit pas
    # faire croire le panneau ouvert (même correctif que pl.sh).
    sys.exit(0 if any((c.get("title") or "") == title for c in data) else 1)
except Exception:
    sys.exit(1)
EOF
}

# Toggle OFF : si la fenêtre est déjà ouverte, la fermer.
if window_open; then
    # 0.57 : dispatcher Lua (l'ancien `dispatch closewindow` est mort).
    printf -v __code 'hl.dispatch(hl.dsp.window.close({window = "title:^(%s)$"}))' "$WIN_TITLE"
    hyprctl eval "$__code" >/dev/null 2>&1
    exit 0
fi

# Purge des instances quickshell orphelines de ce panneau.
pkill -u "$UID" -f "[q]uickshell.*wp/main.qml" >/dev/null 2>&1 || true

# Garantir le serveur backend (service systemd user, idempotent).
if ! systemctl --user is-active --quiet sasquatch-cc; then
    systemctl --user start sasquatch-cc
fi

# Attente de la réponse du serveur (max ~6s).
server_up=0
for i in $(seq 1 30); do
    # -f : un 403/500 n'est pas "serveur up" ; /api/palette ne réveille pas
    # Metrics/nvidia-smi comme /api/stats.
    if curl -fs -o /dev/null -m 1 "http://127.0.0.1:8765/api/palette"; then
        server_up=1
        break
    fi
    sleep 0.2
done

if [ "$server_up" -ne 1 ]; then
    notify-send "Wallpaper" "Serveur injoignable (port 8765) — logs : journalctl --user -u sasquatch-cc" -t 3000
    exit 1
fi

if ! command -v quickshell >/dev/null 2>&1; then
    notify-send "Wallpaper" "quickshell introuvable — panneau impossible" -t 3000
    exit 1
fi
quickshell -p "$SCRIPT_DIR/main.qml" &
QS_PID=$!

# Le rice a `misc:focus_on_activate = false` : la fenêtre se mappe SANS focus,
# et le champ de recherche ne recevrait aucune touche. On la focalise dès
# qu'elle existe (le QML rend ensuite le clavier au champ de recherche).
for i in $(seq 1 30); do
    sleep 0.1
    if hyprctl clients -j 2>/dev/null | grep -q "\"title\": \"$WIN_TITLE\""; then
        hyprctl eval "hl.dispatch(hl.dsp.focus({window = \"title:^($WIN_TITLE)\$\"}))" >/dev/null 2>&1
        break
    fi
done

wait "$QS_PID"
