# Contrat entre l'app et le moteur

L'app (`app/`) et le moteur (`engine/`) ne partagent pas de code. Ils se parlent uniquement par **le kit** : le dossier produit par `engine/make-kit.sh`, que `app/build-app.sh` copie dans `Age of Silicon.app/Contents/Resources/kit`.

## Lancement

L'app lance `/bin/bash <kit>/<script> <arguments…>` avec la variable `AOS_HOME` (dossier de données, défaut `~/Library/Application Support/Age of Silicon`).

En développement, `AOS_KIT=<chemin>/engine/kit` fait utiliser à l'app les scripts du dépôt au lieu de ceux embarqués (les outils natifs, eux, ne sont présents qu'après `engine/make-kit.sh`).

## Sortie des scripts

Une ligne à la fois, sur la sortie standard ou d'erreur :

| Préfixe | Sens | Ce que fait l'app |
|---|---|---|
| `==> ` | étape de progression | l'affiche comme état en cours |
| `ERROR: ` | erreur pour le joueur | l'affiche en alerte |
| autre | détail | va dans le journal |

Code de sortie 0 : succès. Autre : échec (le message est dans la dernière ligne `ERROR:`).

## Scripts

| Commande | Rôle |
|---|---|
| `games.sh list` | catalogue, une ligne par jeu : `id\|nom\|exécutable\|état` |
| `games.sh find <id> <dossier>` | chemin de l'exécutable du jeu dans le dossier |
| `install-engine.sh [archive.tar.xz]` | installe le moteur dans `$AOS_HOME/engine` (archive locale, ou release publiée) |
| `install-engine.sh --update-x87` | met à jour x87sidecar seulement |
| `setup-prefix.sh init\|update\|reset` | préfixe Wine `$AOS_HOME/prefix` |
| `launch.sh play <id> <dossier> [args…]` | lance le jeu ; revient quand il se ferme |
| `launch.sh lobby <id> <dossier> host\|join <guid> <pseudo> [ip\|-] [relais hôte:port] [pair]` | lance le jeu directement dans une partie multijoueur (soloQ, lobby DirectPlay), par le relais si on le donne, sinon en TCP/IP vers l'IP de l'hôte ; installe DirectPlay (et le fournisseur du relais) au besoin ; revient quand il se ferme |
| `setup-prefix.sh directplay` | installe le DirectPlay de Microsoft dans le préfixe (télécharge le redistribuable DirectX de février 2010) |
| `launch.sh stop` | arrête tout ce qui tourne dans le préfixe |
| `covers.sh <id> <dossier>` | extrait l'écran-titre du jeu installé en JPEG dans `$AOS_HOME/cache/covers/` et affiche son chemin ; code 3 = pas de couverture connue |
| `launch.sh display-modes` | modes d'affichage, une ligne `id\|libellé` (réglage `DISPLAY_MODE`) |
| `settings.sh get\|set\|unset <NOM> [valeur]` | lit ou écrit un réglage du joueur (ex. `MUTE=1`) |

## Réglages

`$AOS_HOME/settings.conf`, lignes `NOM=valeur` (noms en majuscules), lu par `launch.sh`. L'app passe par `settings.sh` et n'écrit jamais ce fichier elle-même. Liste des réglages : voir l'en-tête de [engine/kit/launch.sh](../engine/kit/launch.sh).

## Ce qui reste du côté du moteur

Tout ce qui touche à Wine (chemins du moteur, préfixe, registre, variables `WINE*`, patchs, x87sidecar, mode d'affichage) reste dans `engine/`. Si l'app a besoin d'une information du moteur, on ajoute une commande au kit plutôt que de lire ses fichiers depuis Swift. Seule exception actuelle : l'app teste la présence de `$AOS_HOME/engine/lib/wine/x86_64-unix/wine` pour savoir si le moteur est installé.
