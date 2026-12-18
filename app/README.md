# App Age of Silicon

L'app Mac (SwiftUI, macOS 14+) : la liste des jeux, le choix du dossier d'installation de chacun, l'installation du moteur et le bouton Jouer.

Elle ne contient **aucun code du moteur** : elle lance les scripts du kit embarqué dans `Contents/Resources/kit` et lit leurs lignes `==>` / `ERROR:` (voir [docs/INTERFACE.md](../docs/INTERFACE.md)). Le pont est dans [`Sources/AgeOfSilicon/EngineBridge.swift`](Sources/AgeOfSilicon/EngineBridge.swift).

## Fichiers

| Fichier | Rôle |
|---|---|
| `Package.swift` | paquet Swift, cible exécutable `AgeOfSilicon` |
| `VERSION` | version de l'app (indépendante de `engine/VERSION`) |
| `Sources/AgeOfSilicon/AgeOfSiliconApp.swift` | point d'entrée |
| `Sources/AgeOfSilicon/EngineBridge.swift` | lancement des scripts du kit, lecture de leur sortie |
| `Sources/AgeOfSilicon/AppModel.swift` | état de l'app : catalogue (lu dans `games.sh list`), dossiers des jeux, progression, erreurs |
| `Sources/AgeOfSilicon/Views.swift` | interface : bibliothèque des jeux à gauche, fiche du jeu à droite (réglages courants en vue, le reste sous « Advanced ») |
| `Sources/AgeOfSilicon/GameIllustration.swift` | illustration dessinée d'un jeu, quand le moteur n'a pas d'écran-titre à extraire |
| `Sources/AgeOfSilicon/SoloQClient.swift` | connexion au serveur soloQ (protocole de [docs/SOLOQ.md](../docs/SOLOQ.md)) |
| `Sources/AgeOfSilicon/SoloQModel.swift` | état de la soloQ : connexion, file, partie trouvée, résultat |
| `Sources/AgeOfSilicon/SoloQViews.swift` | page SoloQ (« Ranked 1v1 » dans la barre latérale) |
| `build-app.sh` | compile l'app, appelle `engine/make-kit.sh` pour le kit, assemble `dist/Age of Silicon.app` |

## Construire

```bash
app/build-app.sh
```

Pendant le développement, pour essayer l'app sur les scripts du dépôt sans reconstruire :

```bash
swift run --package-path app
# avec AOS_KIT="$PWD/engine/kit" dans l'environnement
```
