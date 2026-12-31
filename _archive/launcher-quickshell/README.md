# Launcher Quickshell maison — ARCHIVE, DESACTIVE

Desactive le 2026-12-31 sur decision de Moha : rofi redevient le launcher
principal (Super, calcul instantane via plugin rofi-calc). Ce dossier est
conserve tel quel dans `_archive/`, aucun bind ni service ne le lance.
Pour le reactiver : le remettre sous `cc/launcher/` et rebrancher Super
dans `hypr/hyprland.lua`.

Historique : Super ouvrait ce launcher (éphémère, aucun process permanent, aucun polling) :

- **Apps** `.desktop` avec icônes, recherche fuzzy, Entrée lance.
- **Calcul direct pendant la frappe** : `2+2`, `(3+4)*5`, `sqrt(16)`,
  `2^10`, `pi*2` → résultat en tête, Entrée copie. Évaluateur maison
  (`LauncherLogic.js`, aucun eval, aucun outil tiers).
- **Actions** : `reboot`, `poweroff`, `suspend`, `lock`, `logout`
  (ou en français), confirmation pour reboot/poweroff/logout.
- **Commande** : `> commande` puis Entrée exécute, détaché via Hyprland.
- Échap ou clic dehors ferme, flèches pour naviguer.

Encre yohaku : palette du fond lue une fois à l'ouverture
(`/api/palette`, secours lisibles si backend absent).

## Fallback rofi (historique)

`launcher.sh` basculait sur `rofi/scripts/launcher.sh` si quickshell
était absent, et **Super+Alt+L** ouvrait rofi directement.
