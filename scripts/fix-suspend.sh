#!/bin/bash
# fix-suspend.sh — active le support suspend/resume propre pour NVIDIA
# (GTX 1660 Ti / driver 610). Sans ça : écran noir au réveil → reboot obligatoire.
#
# À lancer (sudo requis) :  sudo bash ~/.config/scripts/fix-suspend.sh
# (le repo est symlinké dans ~/.config, le script vit dans scripts/)
set -euo pipefail

GRUB=/etc/default/grub

echo "=== 1/3 — Paramètres kernel NVIDIA (GRUB) ==="
# Les DEUX paramètres sont requis : modeset seul (ajouté à la main, autre
# outil) ne doit pas faire sauter PreserveVideoMemoryAllocations.
if grep -q "nvidia_drm.modeset=1" "$GRUB" && grep -q "nvidia.NVreg_PreserveVideoMemoryAllocations=1" "$GRUB"; then
    echo "✔ déjà présents dans $GRUB"
else
    BAK="${GRUB}.bak.$(date +%Y%m%d-%H%M%S)"
    cp -n "$GRUB" "$BAK"
    echo "→ backup: $BAK"
    # N'ajouter que les paramètres manquants (pas de doublon si un seul présent).
    ADD=""
    grep -q "nvidia_drm.modeset=1" "$GRUB" || ADD="$ADD nvidia_drm.modeset=1"
    grep -q "nvidia.NVreg_PreserveVideoMemoryAllocations=1" "$GRUB" || ADD="$ADD nvidia.NVreg_PreserveVideoMemoryAllocations=1"
    sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=\"\(.*\)\"$/GRUB_CMDLINE_LINUX_DEFAULT=\"\\1$ADD\"/" "$GRUB"
    # Vérifier que le sed a bien matché (guillemets simples, ligne absente… :
    # avant, le script annonçait « cmdline modifiée » sans rien changer).
    if ! grep -q "nvidia_drm.modeset=1" "$GRUB" || ! grep -q "nvidia.NVreg_PreserveVideoMemoryAllocations=1" "$GRUB"; then
        echo "✘ GRUB_CMDLINE_LINUX_DEFAULT non modifiée dans $GRUB (format inattendu ?)" >&2
        echo "  Ajoute à la main :$ADD" >&2
        exit 1
    fi
    echo "→ cmdline modifiée:"
    grep '^GRUB_CMDLINE_LINUX_DEFAULT' "$GRUB"
    grub-mkconfig -o /boot/grub/grub.cfg
    echo "✔ grub.cfg régénéré (REBOOT nécessaire pour activer modeset)"
fi

echo ""
echo "=== 2/3 — Services NVIDIA suspend/resume/hibernate ==="
systemctl enable nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service 2>&1
echo "✔ services activés"

echo ""
echo "=== 3/3 — Vérification ==="
echo "méthode de veille : $(cat /sys/power/mem_sleep)"
for s in nvidia-suspend nvidia-resume nvidia-hibernate; do
    echo "$s : $(systemctl is-enabled $s.service)"
done

echo ""
echo "=== Terminé ==="
echo "Un REBOOT est nécessaire (nvidia_drm.modeset)."
echo "Ensuite, test : systemctl suspend → réveiller → l'écran doit revenir sans reboot."
echo "Si l'écran ne revient toujours pas : hyprctl eval 'hl.dispatch(hl.dsp.dpms(\"on\"))' (hypridle le fait déjà via after_sleep_cmd)."
