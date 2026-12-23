#!/usr/bin/env bash
# capture.sh — preuve visuelle de 愛子 en 3 images + preuve du cycle de vie.
# À lancer DANS la session Hyprland déverrouillée (c'est le seul prérequis :
# hyprlock recouvre tous les outputs, donc grim ne verrait que la serrure).
#
#   bash ~/.config/aiko/tests/capture.sh
#
# Produit : /tmp/aiko-1-vide.png, /tmp/aiko-2-reponse.png, /tmp/aiko-3-ferme.png
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-/tmp}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
PORT="${AIKO_PORT:-8791}"
vram() { command -v nvidia-smi >/dev/null 2>&1 \
    && nvidia-smi --query-gpu=memory.used --format=csv,noheader 2>/dev/null \
    || echo "n/a (pas de nvidia-smi)"; }
count() { pgrep -u "$(id -u)" -fc "$1" 2>/dev/null || true; }
export HYPRLAND_INSTANCE_SIGNATURE="${HYPRLAND_INSTANCE_SIGNATURE:-$(ls -t "$XDG_RUNTIME_DIR"/hypr 2>/dev/null | head -1)}"

geo() {   # "x,y wxh" de la surface layer aiko, ou rien
    hyprctl layers 2>/dev/null | awk '
        /namespace: aiko/ {
            for (i = 1; i <= NF; i++) if ($i == "xywh:") {
                printf "%s,%s %sx%s", $(i+1), $(i+2), $(i+3), $(i+4)
            }
        }'
}

if pgrep -u "$(id -u)" -x hyprlock >/dev/null 2>&1; then
    echo "✗ hyprlock tourne : déverrouille d'abord (la capture ne montrerait que la serrure)."
    exit 1
fi

# aiko.sh est un toggle : panneau déjà ouvert = l'étape 2 le FERMERAIT et
# l'étape 3 le rouvrirait (backend + modèle laissés en marche). Refuser.
if pgrep -u "$(id -u)" -f '[q]uickshell.*aiko/shell\.qml' >/dev/null 2>&1; then
    echo "✗ panneau aiko déjà ouvert : ferme-le d'abord (Super+N), puis relance."
    exit 1
fi
mkdir -p "$OUT" || { echo "✗ dossier de sortie inutilisable : $OUT"; exit 1; }
fails=0

echo "== 1. avant ouverture =="
echo "   llama-server aiko : $(count '[a]iko-ephemere')"
echo "   VRAM              : $(vram)"

# Panneau ouvert + message automatique (hook AIKO_DEMO)
# Note : pas d'apostrophe dans la valeur par défaut (dans ${VAR:-…} une quote
# non fermée casse tout le script).
AIKO_DEMO=1 AIKO_DEMO_TEXT="${AIKO_DEMO_TEXT:-Donne la commande pour lister les fenetres Hyprland en JSON, puis une ligne courte pour expliquer.}" \
    setsid "$DIR/aiko.sh" >/tmp/aiko-capture.log 2>&1 &

for _ in $(seq 1 50); do
    [ -n "$(geo)" ] && break
    sleep 0.1
done
G="$(geo)"
echo "== 2. panneau ouvert : layer à $G =="
sleep 0.8
if [ -n "$G" ] && grim -g "$G" "$OUT/aiko-1-vide.png" 2>/dev/null; then
    echo "   → $OUT/aiko-1-vide.png"
else
    echo "   ✗ capture 1 ratée (panneau ouvert ? géométrie « $G »)"; fails=1
fi
echo "   (attente de la réponse…)"
for _ in $(seq 1 120); do
    # un seul /api/state par tour : la route spawne pgrep + nvidia-smi
    state_json=$(curl -s -m1 "http://127.0.0.1:$PORT/api/state")
    toks=$(printf '%s' "$state_json" | sed -n 's/.*"tokens": *\([0-9]*\).*/\1/p')
    [ "${toks:-0}" -gt 5 ] && break
    sleep 0.3
done
sleep 1.2
if [ -n "$G" ] && grim -g "$G" "$OUT/aiko-2-reponse.png" 2>/dev/null; then
    echo "   → $OUT/aiko-2-reponse.png"
else
    echo "   ✗ capture 2 ratée"; fails=1
fi
echo "   llama-server : $(count '[a]iko-ephemere') · VRAM : $(vram)"

echo "== 3. fermeture =="
"$DIR/aiko.sh"
sleep 1.2
if grim "$OUT/aiko-3-ferme.png" 2>/dev/null; then
    echo "   → $OUT/aiko-3-ferme.png"
else
    echo "   ✗ capture 3 ratée"; fails=1
fi
echo "   llama-server : $(count '[a]iko-ephemere')"
echo "   backend      : $(count '[a]iko/server.py')"
echo "   quickshell   : $(count '^quickshell -p .*aiko')"
echo "   VRAM         : $(vram)"
echo "   état sur disque : $(ls -A ~/.local/state/aiko 2>/dev/null | tr '\n' ' ' || true)(attendu : prefs.json seul, ou rien — jamais d'historique)"

[ "$fails" = 0 ] || { echo "✗ preuve incomplète (voir ci-dessus)"; exit 1; }
