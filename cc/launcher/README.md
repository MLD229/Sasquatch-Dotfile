# Launcher Quickshell maison

Super ouvre ce launcher (éphémère, aucun process permanent, aucun polling) :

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

## Fallback rofi

Rofi reste installé et documenté tant que ce launcher n'est pas confirmé
chez Moha : `launcher.sh` bascule sur `rofi/scripts/launcher.sh` si
quickshell est absent, et **Super+Alt+L** ouvre rofi directement.
