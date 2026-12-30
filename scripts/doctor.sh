#!/bin/bash
# doctor.sh — diagnostic lecture seule de l'installation Sasquatch.
# N'inspecte que l'état courant (liens, services, binaires, GPU) ; ne prouve
# pas une installation fraîche (VM) et ne modifie RIEN.
# Sortie : lignes PASS/DEGRADED/FAILED ; --json pour la forme machine.
# Code de sortie : 0 sain, 2 dégradé.
set -u

JSON=0
[ "${1:-}" = "--json" ] && JSON=1
DOTDIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
# shellcheck source=../install-lib.sh
source "$DOTDIR/install-lib.sh" >/dev/null 2>&1 || true

DEGRADED=0
RESULTS=()
report() { # report ETAT NOM DETAIL
    RESULTS+=("$1|$2|$3")
    [ "$1" != "PASS" ] && DEGRADED=1
    [ "$JSON" = 1 ] || printf '%-9s %-28s %s\n' "$1" "$2" "$3"
}

# Liens ~/.config -> dépôt (même liste que install.sh, paires nom|source)
for pair in hypr\|hypr rofi\|rofi mako\|mako kitty\|kitty fcitx5\|fcitx5 \
            fish\|fish fastfetch\|fastfetch starship.toml\|starship.toml \
            scripts\|scripts cc\|cc wp\|wp pl\|pl aiko\|aiko mpd\|mpd \
            settings\|settings subpage\|subpage gtk-3.0\|themes/gtk/gtk-3.0 \
            gtk-4.0\|themes/gtk/gtk-4.0 kdeglobals\|themes/qt/kdeglobals \
            mimeapps.list\|mimeapps.list; do
    name="${pair%%|*}"
    dst="$HOME/.config/$name"
    if [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$(readlink -f "$DOTDIR/${pair#*|}")" ]; then
        report PASS "lien $name" "$dst"
    elif [ -e "$dst" ] || [ -L "$dst" ]; then
        report DEGRADED "lien $name" "$dst existe mais ne pointe pas vers le dépôt"
    else
        report DEGRADED "lien $name" "$dst absent"
    fi
done

# Services user (lecture seule)
for svc in sasquatch-cc sasquatch-sidebar sasquatch-bar sasquatch-bg; do
    if ! command -v systemctl >/dev/null 2>&1; then
        report DEGRADED "service $svc" "systemctl absent"
    elif systemctl --user is-active --quiet "$svc" 2>/dev/null; then
        report PASS "service $svc" "actif"
    elif systemctl --user is-enabled --quiet "$svc" 2>/dev/null; then
        report DEGRADED "service $svc" "activé mais inactif (crash-loop ? journalctl --user -u $svc)"
    else
        report DEGRADED "service $svc" "non activé"
    fi
done

# Binaires essentiels
for bin in hyprland quickshell kitty fish rofi mako mpd cava firefox; do
    if command -v "$bin" >/dev/null 2>&1; then
        report PASS "binaire $bin" "$(command -v "$bin")"
    else
        report DEGRADED "binaire $bin" "absent du PATH"
    fi
done

# GPU (lecture seule /sys)
GPU="$(detect_gpu_vendors 2>/dev/null | tr '\n' ' ')"
if [ -n "${GPU// /}" ] && [ "${GPU// /}" != "inconnu" ]; then
    report PASS "GPU" "$GPU"
else
    report DEGRADED "GPU" "aucun vendor reconnu dans /sys/class/drm"
fi

if [ "$JSON" = 1 ]; then
    printf '{"degraded":%s,"checks":[' "$([ "$DEGRADED" = 1 ] && echo true || echo false)"
    first=1
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r st nm dt <<<"$r"
        [ "$first" = 1 ] || printf ','
        first=0
        printf '{"state":"%s","name":"%s","detail":"%s"}' "$st" "$nm" "${dt//\"/\\\"}"
    done
    printf ']}\n'
fi

[ "$DEGRADED" = 1 ] && exit 2
exit 0
