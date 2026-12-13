#!/bin/bash
# apply-lang.sh — applique la langue mémorisée (settings.json → lang.mode) à l'UI.
#
#   Waybar     : copie la config de la langue (config = FR, config.ja = 日本語).
#                Waybar est MORTE (remplacée par la barre verticale cc/bar) :
#                ce script ne la DÉMARRE plus jamais — il l'arrête seulement si
#                elle traîne. Les anciennes branches de lancement sont retirées.
#   Workspaces : hyprctl eval hl.dsp.workspace.rename 1..10 (noms JA ou numéros FR),
#                sans déplacer les fenêtres.
#   wallclock / hyprlock / clock-ja : NON redémarrés — ils relisent
#                settings.json à chaque tick/exécution.
#
# Appelé par : settings.py (toggle du panneau Super+I) et autostart.sh (login).
set -u

SETTINGS_JSON="$HOME/.config/settings/settings.json"

# Langue mémorisée : "ja" par défaut (état actuel du système).
LANG_MODE=$(python3 - "$SETTINGS_JSON" <<'EOF'
import json, sys
try:
    data = json.load(open(sys.argv[1], encoding="utf-8"))
    mode = (data or {}).get("lang", {}).get("mode")
    print(mode if mode in ("ja", "fr") else "ja")
except Exception:
    print("ja")
EOF
)

# ── Workspaces : rename à chaud (sans déplacer les fenêtres) ──
# JA : lectures hiragana (règles rules.conf au boot, re-renommés ici selon la
# langue mémorisée) ; FR : numéros. `dispatch` est la syntaxe 0.56
# (`hyprctl renameworkspace` = "unknown request").
# ⚠️ ORDRE : renommer AVANT le redémarrage waybar — si waybar est (re)démarré
# avant le rename, il garde les anciens noms en cache et ne suit pas le
# changement (bug observé : noms JA affichés alors que hyprctl dit FR).
if [ "$LANG_MODE" = "ja" ]; then
    NAMES=(いち に さん よん ご ろく なな はち きゅう じゅう)
else
    NAMES=(1 2 3 4 5 6 7 8 9 10)
fi
for i in $(seq 1 10); do
    # 0.57 : `hyprctl dispatch renameworkspace` (hyprlang) n'existe plus.
    hyprctl eval "hl.dispatch(hl.dsp.workspace.rename({workspace = $i, name = \"${NAMES[$((i - 1))]}\"}))" >/dev/null 2>&1
done

# ── Waybar archivée (_archive/waybar, 2026-12-13) : on l'arrête si elle traîne ──
if systemctl --user is-active --quiet waybar 2>/dev/null; then
    systemctl --user stop waybar >/dev/null 2>&1 || true
fi
if [ "$LANG_MODE" = "ja" ]; then
    notify-send "Sasquatch" "Langue : 日本語" 2>/dev/null || true
else
    notify-send "Sasquatch" "Langue : Français" 2>/dev/null || true
fi

exit 0
