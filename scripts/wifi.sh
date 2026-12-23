#!/bin/bash
# scripts/wifi.sh — WiFi via iwd (iwctl) + systemd-networkd.
# Non bindé : usage manuel (terminal) — {toggle|status|menu}.
# La stack réseau est iwd + systemd-networkd (pas NetworkManager).
set -u

cmd="${1:-}"

# Si iwctl est absent (requirements iwd) → message explicite
if ! command -v iwctl >/dev/null 2>&1; then
    notify-send "WiFi" "iwctl introuvable — installe iwd" -t 3000 2>/dev/null
    exit 1
fi

# Détection auto de l'interface sans fil (override via WIFI_DEV)
DEV="${WIFI_DEV:-$(ls /sys/class/net 2>/dev/null | grep '^wl' | head -1)}"
DEV="${DEV:-wlan0}"

case $cmd in
    toggle)
        if iwctl device "$DEV" show 2>/dev/null | grep -q "Powered on"; then
            if iwctl device "$DEV" set-property Powered off >/dev/null 2>&1; then
                notify-send "WiFi" "Désactivé" -i network-wireless-off -t 2000
            else
                notify-send "WiFi" "Échec de la désactivation" -t 2000; exit 1
            fi
        else
            if iwctl device "$DEV" set-property Powered on >/dev/null 2>&1; then
                notify-send "WiFi" "Activé" -i network-wireless -t 2000
            else
                notify-send "WiFi" "Échec de l'activation (interface $DEV absente ?)" -t 2000; exit 1
            fi
        fi
    ;;
    status)
        # SSID complet : tout ce qui suit le libellé (les espaces sont fréquents).
        SSID=$(iwctl station "$DEV" show 2>/dev/null | sed -n 's/.*Connected network[[:space:]]*//p' | head -1)
        notify-send "WiFi" "${SSID:-Aucun réseau connecté}" -t 2000
    ;;
    menu)
        kitty --title "iwctl" -e iwctl &
    ;;
    *)
        echo "Usage: $0 {toggle|status|menu}" >&2; exit 2
    ;;
esac
