#!/bin/bash
# scripts/bluetooth.sh — toggle Bluetooth rapide (bluetoothctl, CLI pure).
# Non bindé : Super+B passe par bluetooth-manager.sh (UI blueman, wrapper
# anti-crash scan BLE). Ce script reste disponible pour la CLI.
set -u

cmd="${1:-}"

# Si bluetoothctl est absent (requirements bluez-utils) → message explicite
if ! command -v bluetoothctl >/dev/null 2>&1; then
    notify-send "Bluetooth" "bluetoothctl introuvable — installe bluez-utils" -t 3000 2>/dev/null
    exit 1
fi

case $cmd in
    toggle)
        if bluetoothctl show 2>/dev/null | grep -q "Powered: yes"; then
            if bluetoothctl power off >/dev/null 2>&1; then
                notify-send "Bluetooth" "Désactivé" -i bluetooth-disabled -t 2000
            else
                notify-send "Bluetooth" "Échec de la désactivation" -t 2000; exit 1
            fi
        else
            if bluetoothctl power on >/dev/null 2>&1; then
                notify-send "Bluetooth" "Activé" -i bluetooth -t 2000
            else
                notify-send "Bluetooth" "Échec de l'activation (adaptateur absent ?)" -t 2000; exit 1
            fi
        fi
    ;;
    status)
        # Nom complet après le premier « : » (un nom peut contenir des espaces).
        DEV=$(bluetoothctl info 2>/dev/null | sed -n 's/^[[:space:]]*Name: *//p' | head -1)
        notify-send "Bluetooth" "${DEV:-Aucun appareil connecté}" -t 2000
    ;;
    menu)
        blueman-manager &
    ;;
    *)
        echo "Usage: $0 {toggle|status|menu}" >&2; exit 2
    ;;
esac
