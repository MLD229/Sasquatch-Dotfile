#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Launcher rofi PRINCIPAL (Super)
#  combi : applis + calcul instantane + actions
#    · app              → Entrée lance (drun)
#    · calcul (2+2)     → resultat INSTANTANE pendant la frappe
#                         (plugin natif rofi-calc/qalc, seul moyen :
#                         un modi script n'est jamais appele pendant
#                         la frappe) ; Entrée copie le resultat
#    · reboot/poweroff/suspend/lock/logout (ou en français)
#                       → action dans la liste (modi maison
#                         launcher-actions.py), confirmation pour
#                         reboot, poweroff et logout
#    · > commande       → Entrée propose, Entrée exécute
#  Plugin rofi-calc absent : repli propre, apps + actions seules
#  (le calcul maison du modi actions reste dispo sur Entrée).
#  Launcher Quickshell maison : desactive/archive dans
#  _archive/launcher-quickshell/ (decision Moha 2026-12-31).
# ─────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
THEME="$SCRIPT_DIR/../themes/sasquatch.rasi"
ACTIONS="$SCRIPT_DIR/launcher-actions.py"

# Rofi absent (install partielle) : le bind Super échouait en silence.
if ! command -v rofi >/dev/null 2>&1; then
    command -v notify-send >/dev/null 2>&1 && \
        notify-send -a Rofi "Lanceur indisponible" \
            "rofi absent : sudo pacman -S rofi" 2>/dev/null
    echo "rofi introuvable" >&2
    exit 127
fi

# Calcul instantane : plugin natif rofi-calc si present (libcalc.so).
CALC_MODI=""
for d in /usr/lib/rofi /usr/lib64/rofi "$HOME/.local/lib/rofi"; do
    [ -f "$d/libcalc.so" ] && { CALC_MODI="calc"; break; }
done
if [ -n "$CALC_MODI" ]; then
    MODI="combi,drun,run,window,calc,actions:$ACTIONS"
    COMBIS="drun,calc,actions"
else
    MODI="combi,drun,run,window,actions:$ACTIONS"
    COMBIS="drun,actions"
fi
ARGS=(-show combi -modi "$MODI" -combi-modes "$COMBIS"
      -combi-display-format "{text}"
      -theme "$THEME"
      -show-icons -icon-theme "Papirus-Dark"
      -drun-display-format "{name}"
      -drun-match-fields "name,generic,exec,categories,keywords"
      -no-drun-show-actions
      -display-combi "  Apps"
      -terminal "kitty"
      -no-lazy-grab -sort -sorting-method fzf -matching normal)

exec rofi "${ARGS[@]}" "$@"
