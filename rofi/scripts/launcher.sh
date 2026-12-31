#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Launcher rofi (combi : applis + actions + calcul)
#  Une seule instance, aucun outil tiers de calcul :
#    · app              → Entrée lance (drun)
#    · reboot/poweroff/suspend/lock/logout (ou en français)
#                       → action dans la liste, confirmation pour
#                         reboot, poweroff et logout
#    · calcul (2+2)     → Entrée affiche le résultat en tête,
#                         Entrée le copie (évaluateur maison)
#    · > commande       → Entrée propose, Entrée exécute
#  Le modi « actions » est un script du dotfile
#  (launcher-actions.py). Limite rofi : un modi script n'est pas
#  appelé pendant la frappe, donc pas de résultat en direct —
#  c'est le prix de ne dépendre ni du plugin rofi-calc ni de qalc.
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

MODI="combi,drun,run,window,actions:$ACTIONS"
COMBIS="drun,actions"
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
