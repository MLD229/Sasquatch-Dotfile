#!/usr/bin/env bash
# Sasquatch Playlist — toggle launcher (Quickshell, Super+P).
#
# Gestionnaire de playlist MPD (panneau « Sasquatch Playlist »). Backend =
# serveur CC (sasquatch-cc, port 8765) : /api/playlist/status (toggles
# random/repeat/single), /api/playlist/list (playlist courante), /api/playlist/
# library (recherche bibliothèque), /api/playlist/load (chargement aléatoire),
# /api/playlist/pick (zenity dossier). L'UI suit la palette du thème.
#
# Lancé par le keybind Super+P (env Hyprland complet) OU par le bouton du CC
# (POST /api/playlist/open → le serveur lance ce script SANS signature) → on
# auto-détecte l'instance Hyprland courante si absente de l'environnement.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WIN_TITLE="Sasquatch Playlist"

# Instance Hyprland : requise pour hyprctl. Sous un keybind elle est déjà là ;
# depuis le serveur (service systemd user) il faut la retrouver dans /run/user.
if [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    sig=$(ls -t "/run/user/$(id -u)/hypr/" 2>/dev/null | head -1)
    if [ -n "$sig" ]; then
        export HYPRLAND_INSTANCE_SIGNATURE="$sig"
    fi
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
    # Titre EXACT : un onglet navigateur « Sasquatch Playlist » ne doit
    # pas faire croire le panneau ouvert (la fermeture vise déjà ^…$).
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
pkill -u "$(id -u)" -f "[q]uickshell.*pl/main.qml" >/dev/null 2>&1 || true

# Garantir le serveur backend (service systemd user, idempotent).
if ! systemctl --user is-active --quiet sasquatch-cc; then
    systemctl --user start sasquatch-cc
fi

# Attente de la réponse du serveur (max ~6s).
server_up=0
for i in $(seq 1 30); do
    # /api/palette : GET libre et bon marché. /api/stats réveillait
    # l'échantillonneur Metrics (spawn nvidia-smi) pour un simple ping,
    # et sans -f un 403/500 comptait comme « serveur up ».
    if curl -fs -o /dev/null -m 1 "http://127.0.0.1:8765/api/palette"; then
        server_up=1
        break
    fi
    sleep 0.2
done

if [ "$server_up" -ne 1 ]; then
    notify-send "Playlist" "Serveur injoignable (port 8765) — logs : journalctl --user -u sasquatch-cc" -t 3000
    exit 1
fi

# Positionne la fenêtre à DROITE (multi-résolution) :
# `move 100%-N` ne fonctionne pas avec match:title (bug Hyprland 0.56) →
# on injecte la règle avec la valeur absolue calculée AVANT de créer la fenêtre.
# Moniteur FOCALISÉ, en coordonnées logiques (width/scale + origine x/y) :
# avant, monitors[0] en pixels physiques → panneau hors écran sur un
# second moniteur ou un scale ≠ 1.
WIN_W=900
read -r X Y < <(hyprctl monitors -j 2>/dev/null | python3 -c "
import json, sys
try:
    mons = json.load(sys.stdin)
    m = next((m for m in mons if m.get('focused')), mons[0])
    scale = m.get('scale') or 1
    x = int(m.get('x', 0) + m['width'] / scale - $WIN_W - 16)
    print(max(int(m.get('x', 0)) + 8, x), int(m.get('y', 0)) + 62)
except Exception:
    print(1004, 62)
")
# 0.57 : `hyprctl keyword windowrule` (hyprlang) est mort — la règle runtime
# passe par hl.window_rule, même table que la config Lua.
hyprctl eval "hl.window_rule({match = {title = \"^(Sasquatch Playlist)\$\"}, move = \"$X $Y\"})" >/dev/null 2>&1
# NOTE : la règle runtime s'accumule jusqu'au reload (dernière gagnante, position
# identique à chaque ouverture → sans effet fonctionnel). Comportement assumé.

if ! command -v quickshell >/dev/null 2>&1; then
    notify-send "Playlist" "quickshell introuvable — panneau non lancé" -t 3000
    exit 1
fi

# Lance le panneau (exec : pas de bash permanent pendant l'ouverture)
exec quickshell -p "$SCRIPT_DIR/main.qml"
