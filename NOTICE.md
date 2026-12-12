# Origine et licences

## Siliconium

Age of Silicon part de [Siliconium](https://github.com/sirdankdabs/siliconium), commit `c8bc478` (« Siliconium 1.5.4 »), sous licence MIT, Copyright (c) 2026 Siliconium contributors. Cette mention est conservée dans [LICENSE](LICENSE).

Repris et adapté (MIT) :

| Ici | Dans Siliconium |
|---|---|
| `engine/build/build-engine.sh`, `engine/build/pack-engine.sh` | `engine/build-engine.sh`, `engine/pack-engine.sh` |
| `engine/kit/install-engine.sh`, `setup-prefix.sh`, `launch.sh` | `kit/install-engine.sh`, `kit/setup-prefix.sh`, `kit/launch.sh` (très simplifiés) |
| `engine/kit/lib/dl-progress.sh`, `engine/kit/lib/game-bundle.sh` | `kit/tools/dl-progress.sh`, `kit/tools/game-bundle.sh` |
| `engine/tools/displaymode.swift`, `x87-bundle.c`, `gamemode-plist.py` | `kit/tools/` |
| `app/build-app.sh`, `EngineBridge.swift` | `build-app.sh`, `runScript` de `app/Sources/Siliconium/Model.swift` (principe : lignes `==>` / `ERROR:`) |

## Patchs Wine — LGPL-2.1 ou ultérieure

`engine/patches/wine/*.patch` modifient Wine ; ils sont sous la licence de Wine, LGPL-2.1 ou ultérieure, et non sous MIT. Ils viennent de `kit/patches/` de Siliconium. Le patch `wine-winemac-transparent-cursor.patch` s'appuie sur le contournement du curseur d'Elvin Hayatov (Wine MR !11880).

## Composants téléchargés au build ou à l'installation (non inclus dans le dépôt)

- Wine : sources CrossOver 26.3 de CodeWeavers (LGPL).
- Bibliothèques x86_64 du [modèle Sikarugir](https://github.com/Sikarugir-App/Template) : FreeType, GnuTLS et dépendances, SDL2, chacune sous sa licence.
- [x87sidecar](https://github.com/athei/x87sidecar) d'athei, sous sa propre licence.
- [cnc-ddraw](https://github.com/FunkyFr3sh/cnc-ddraw) de FunkyFr3sh (MIT) : DirectDraw mise à l'échelle (fenêtre, plein écran 4:3, étiré), téléchargé par `engine/kit/lib/display.sh` avec sa somme SHA-256.

## Jeux

Age of Empires et Age of Empires II sont des marques de Microsoft. Le dépôt ne contient et ne télécharge aucun fichier des jeux : il faut une copie installée.
