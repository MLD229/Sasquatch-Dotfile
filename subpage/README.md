# subpage — sub page (scratchpad) Sasquatch

`Super+S` ouvre/ferme la page, `Super+Alt+S` y envoie la fenêtre active.

La page est un **special workspace Hyprland** (`special:subpage`) : les apps
qu'on y met restent vivantes (cachées) quand la page est fermée.

## Fichiers

| fichier | rôle |
|---|---|
| `shell.qml` | décoration : deux surfaces **layer-shell** Quickshell (`subpage-bg` teinte chaude en background + `subpage` étiquette サブページ et contour en top). Pas une fenêtre. |
| `state.py` | source de vérité « la page est-elle ouverte ? » (`hyprctl monitors -j`) |
| `subpage.sh` | toggle (`toggle` / `open` / `close` / `status`) |
| `send.sh` | envoie la fenêtre active dans la page |
| `tests/verify.sh` | preuves scriptées (lint, netteté, focus, layers, synchronisation) |
| `_archive/` | ancienne version (fenêtre plein écran `main.qml`) — ne plus utiliser |

## Architecture (v2.3)

La décoration n'est **pas une fenêtre** : ce sont deux surfaces layer-shell
(`subpage-bg`, layer `background`, teinte chaude derrière les fenêtres ;
`subpage`, layer `top`, étiquette + contour, `exclusiveZone: 0`,
`keyboardFocus: None`). Conséquences :

- elle ne vit pas dans le workspace → **aucune windowrule**, aucun piège
  d'ordre d'ouverture, aucun `alterzorder` ;
- aucun blur demandé → **aucun voile flou** ;
- aucun focus clavier → **aucun vol de focus** ; `Échap` ne peut pas fermer la
  page (**fermeture = Super+S**) ;
- la région d'entrée (`mask`) du layer `top` couvre **toute la surface**
  quand la page est ouverte : un clic au centre d'une page vide est absorbé
  au lieu de tomber sur le bureau caché ; les fenêtres de la page, dessinées
  au-dessus, restent cliquables normalement.

Pourquoi deux layers : l'étiquette doit être en `top` (une surface
background/bottom est invisible sous l'overlay du special workspace), tandis
que la teinte chaude est en `background` pour ne jamais passer par-dessus les
fenêtres. Une fenêtre vraiment plein écran (jeu) recouvre l'étiquette —
comportement voulu ; les surfaces n'existent pas quand la page est fermée.

Visibilité : `state.py --watch` interroge Hyprland toutes les 150 ms. Fermer la
page autrement qu'avec le script fait disparaître la décoration en ~150 ms ;
5 s après fermeture, le process quickshell s'arrête seul.

## Tester

```sh
~/.config/subpage/tests/verify.sh      # captures + sorties dans tests/out/
```

Le script travaille sur un workspace de test vide et restaure le workspace de
l'utilisateur à la fin.

## Non couvert par les tests

Souris réelle sur les traits, jeu en plein écran, multi-écrans.
