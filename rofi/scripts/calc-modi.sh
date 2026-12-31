#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  Sasquatch · Calcul maison pour scripts/calc.sh (Super+U)
#  Interface inchangée :
#    calc-modi.sh --eval "2+2"      → affiche « 2+2 = 4 » (ou rien)
#    calc-modi.sh --copy "2+2 = 4"  → copie « 4 » (wl-copy)
#  Moteur : l'évaluateur de launcher-actions.py, aucun outil tiers
#  pour Super+U — qalc/libqalculate ne servent qu'au calcul
#  instantané du launcher Super (plugin rofi-calc). Pas un modi
#  rofi : rofi n'appelle un mode script
#  qu'à la sélection, sans la requête tapée pendant la frappe.
# ─────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

case "${1:-}" in
    --eval)
        expr="${2:-}"
        [ -n "$expr" ] || exit 0
        python3 - "$SCRIPT_DIR" "$expr" <<'PYEOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location(
    "launcher_actions", sys.argv[1] + "/launcher-actions.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
expr = sys.argv[2]
# Même garde qu'avant : sans opérateur/fonction, ce n'est pas un
# calcul (« bonjour », « pizza » ne produisent aucun résultat).
if mod.looks_like_calc(expr):
    print(f"{expr} = {mod.format_result(mod.evaluate(expr))}")
PYEOF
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
