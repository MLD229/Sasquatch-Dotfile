#!/usr/bin/env bash
# Sasquatch Settings — toggle launcher (même pattern que cc/cc.sh).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Log sous XDG_RUNTIME_DIR (pas de nom prévisible en /tmp, symlink suivi) ;
# sans runtime dir, /dev/null plutôt qu'un fichier partagé.
LOGFILE="${XDG_RUNTIME_DIR:+$XDG_RUNTIME_DIR/sasquatch-settings-server.log}"
LOGFILE="${LOGFILE:-/dev/null}"
WIN_TITLE="Sasquatch Settings"

is_alive() {
    curl -sf -o /dev/null -m 1 "http://127.0.0.1:8770/api/health"
}

# Détection robuste de fenêtre : parse du JSON hyprctl avec python
# (grep échoue sur sortie vide/erronée).
window_open() {
    python3 - "$WIN_TITLE" <<'EOF'
import json, subprocess, sys
title = sys.argv[1]
try:
    out = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=3)
    data = json.loads(out.stdout)
    sys.exit(0 if any((c.get("title") or "") == title for c in data) else 1)
except Exception:
    sys.exit(1)
EOF
}

# Toggle OFF : si la fenêtre Settings est déjà ouverte, la fermer.
if window_open; then
    # 0.57 : dispatcher Lua (l'ancien `dispatch closewindow` est mort).
    printf -v __code 'hl.dispatch(hl.dsp.window.close({window = "title:^(%s)$"}))' "$WIN_TITLE"
    hyprctl eval "$__code" >/dev/null 2>&1
    exit 0
fi

# Purge des instances quickshell orphelines de ce panneau.
pkill -u "$UID" -f "[q]uickshell.*settings/main.qml" >/dev/null 2>&1 || true

# Démarre le serveur backend s'il n'est pas déjà vivant.
if ! is_alive; then
    nohup python3 "$SCRIPT_DIR/settings.py" >"$LOGFILE" 2>&1 &
fi

# Attente de la réponse du serveur (max ~6s).
server_up=0
for i in $(seq 1 30); do
    if curl -sf -o /dev/null -m 1 "http://127.0.0.1:8770/api/health"; then
        server_up=1
        break
    fi
    sleep 0.2
done

if [ "$server_up" -ne 1 ]; then
    notify-send "Sasquatch Settings" "Serveur injoignable (port 8770) — panneau non lancé" -t 3000
    exit 1
fi

quickshell -p "$SCRIPT_DIR/main.qml"
