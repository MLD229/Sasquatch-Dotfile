#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Calcul qalc pour scripts/calc.sh (Super+U)
#  calc.sh attendait ce fichier (absent du dépôt : Super+U sortait
#  en erreur avant même d'ouvrir rofi). Interface :
#    calc-modi.sh --eval "2+2"      → affiche « 2+2 = 4 » (ou rien)
#    calc-modi.sh --copy "2+2 = 4"  → copie « 4 » (wl-copy)
#  Pas un modi rofi : rofi 2.0 n'appelle un mode script qu'au
#  démarrage, sans la requête tapée (cf. rofi/README.md). Le calcul
#  pendant la frappe vit dans le launcher (plugin rofi-calc natif).
# ─────────────────────────────────────────────────────────────

# qalc vit dans /usr/sbin, souvent absent du PATH d'une session Hyprland.
export PATH="/usr/sbin:/sbin:$PATH"

case "${1:-}" in
    --eval)
        expr="${2:-}"
        [ -n "$expr" ] || exit 0
        # Sans chiffre ni fonction/constante connue, qalc invente des
        # unités fantômes pour du texte (« bonjour » → « 0,000000001 B·b·d »).
        # Frontières de mot obligatoires : en sous-chaîne, « pizza » (pi),
        # « sincère » (sin), « logique » (log) et « tante » (tan) passaient.
        printf '%s' "$expr" | grep -qiE \
            '[0-9]|\b(sqrt|sin|cos|tan|log|ln|pi|abs|round|floor|ceil)\b' || exit 0
        command -v qalc >/dev/null 2>&1 || exit 0
        result="$(timeout 3 qalc -t "$expr" 2>/dev/null)" || exit 0
        [ -n "$result" ] && printf '%s = %s\n' "$expr" "$result"
        ;;
    --copy)
        line="${2:-}"
        # Résultat = après le DERNIER « = » (l'expression peut en contenir).
        result="${line##* = }"
        [ -n "$result" ] && [ "$result" != "$line" ] || exit 1
        printf '%s' "$result" | wl-copy
        ;;
    *)
        echo "usage: $0 --eval <expression> | --copy '<expr = résultat>'" >&2
        exit 2
        ;;
esac
