# よはく (yohaku) — le Control Center écrit dans le vide de l'image

Règles
1. L'image décide de la place : l'encre va dans la partie calme, jamais sur le sujet.
2. La lumière décide du voile : juste assez pour 4,5:1.
3. Un seul objet plein coloré : le sceau よ (page active, état du serveur).
4. Un pinceau : on écrit pour agir (kana, romaji, français).

## Réglages : trois étages, une source (`widgets.json`, écrit par le serveur seul)
| Étage | Contenu | Portée |
|---|---|---|
| Socle `common` | arrondi, voile de carte, densité, encre (ce que WidgetBase dessine) | tous ; exception par exemplaire (`own`) |
| Type `types` | comportement : mode, secondes, format des heures… | tous les exemplaires du type |
| Place (instance) | variante, géométrie, quantités (`scope: "instance"`) | un exemplaire |

Un nouveau réglage est commun seulement si WidgetBase le rend. Position et taille ne se partagent jamais.

## Contrats
- `widgets.json` : clés optionnelles `common`, `types`, `own` ; `style.density`, `style.ink`.
- `POST /api/widgets` : ops `common {key,value}`, `inherit {id}` ; `option` vaut pour le type
  (sauf `scope: "instance"`) ; `style` note l'exception. GET, routes, token inchangés.
- `cc.sh open <id>` + IPC Quickshell `cc open <id>`.

## Les 15 widgets, puis les nouveaux (un type = une page)
| Tranche | Widgets | Page (détails → réglages du type) |
|---|---|---|
| 3 Son | **ふでなみ** (nouveau type `wave`) | aperçu → forme (barres, trait, miroir, cercle), lissage, retombée, couleur ; place : nombre 8–48 |
| 3 Son | media, volume, playlist | pochette et trait d'avance, sources, sorties ; icônes à l'encre adaptative |
| 4 Temps | calendar, weather | mois et jour choisi ; météo de la route (prévisions = changement de contrat) |
| 4 Temps | nouveaux : compte à rebours, saisons (24 termes, en kana) | calcul local, aucune requête |
| 5 Machine | resources, battery, connectivity | un trait par mesure, historique existant |
| 6 Quotidien | tasks, notes, notifications | liste complète, actions, état vide avec geste |
| 7 Lancement | apps, workspaces, toggles | ordre et contenu |
| 8 | Atelier à l'échelle 1, « ranger dans le vide » | puis encre noire sur ciel clair |

ふでなみ : un seul flux `Music.vizVals` (20 bandes, minuteur 60 ms existant, `wantViz`) pour
tous les exemplaires ; lissage, retombée et forme sont du dessin côté client, cava.conf inchangé.
Abonnements : la page s'inscrit sous `page:<id>`, jamais sous l'id de la carte.

## Livré après la tranche 2
Pages batterie, météo, musique, son, liste de lecture et anneau ; type `ring` (えんそう) ;
encres adaptatives de ces familles ; réabonnement corrigé (`onEnvKeyChanged`).
Reporté : ふでなみ, première tâche de la tranche suivante.

## Tranche 4
ふでなみ (type `wave` : trait, barres, miroir, cercle) sur le flux cava existant, ralenti à 500 ms
après ~3 s de silence. Tous les types ont leur page ; encres adaptatives partout.
Suite : Système et Outils en yohaku, puis Atelier à l'échelle 1.

## Tranche 5 : les 17 widgets
Encre « auto » presque neutre (la teinte franche = « accent ») ; sceau de détails au survol ;
`InkState` pour les états vides et d'erreur ; textes en kana ; `style.accent` et `style.blur`
retirés (ignorés puis effacés au prochain enregistrement) ; densité et encre dans l'atelier.
Nouveaux réglages : horloge `showDay`, anneau `showTemp`, vague `peaks`.

## Les deux sidebars
Super+C (`cc/sidebar`) et Super+N (`aiko`) : état séparé du rendu (`qml/Store.qml`), une
section par fichier, jetons communs `qml/Sumi.qml` (copie identique des deux côtés, testée).
Opacité du verre calculée depuis la grille de luminance (plancher 0,68 : des fenêtres peuvent
être derrière). Un ordonnanceur d'état par panneau (le flux aiko n'est lu que pendant
une réponse). Routes, token et ports inchangés.
