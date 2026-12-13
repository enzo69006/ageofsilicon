# Moteur Age of Silicon

Le moteur fait tourner les exécutables Windows d'Age of Empires I/II sur un Mac à puce Apple : un **Wine x86_64** (WoW64 pour les jeux 32 bits) qui tourne sous **Rosetta 2**, construit depuis les sources **CrossOver 26.3** publiées par CodeWeavers, avec nos patchs.

Repris de [Siliconium](https://github.com/sirdankdabs/siliconium) (commit `c8bc478`), sans ce qui ne sert qu'à Call of Duty (DXVK, DXMT, MoltenVK, mtld3d, Steam, Battle.net, Plutonium…).

Le moteur ne dépend pas de l'app : tout s'utilise en ligne de commande. L'app ne fait que lancer les scripts du kit (voir [docs/INTERFACE.md](../docs/INTERFACE.md)).

## Contenu

| Chemin | Rôle |
|---|---|
| `VERSION` | version du moteur (archive et kit) |
| `build/build-engine.sh` | télécharge les sources CrossOver 26.3 et le modèle Sikarugir (sommes SHA-256 vérifiées), applique les patchs, compile Wine, appelle `pack-engine.sh` |
| `build/apply-patches.sh` | applique `patches/wine/series` à un arbre Wine ; `--check` pour vérifier seulement |
| `build/pack-engine.sh` | emballe le Wine compilé dans `dist/ageofsilicon-engine-<version>.tar.xz` |
| `patches/wine/` | nos patchs Wine (LGPL) et leur ordre (`series`) |
| `kit/` | les scripts que l'app lance : `games.sh`, `install-engine.sh`, `setup-prefix.sh`, `launch.sh`, `settings.sh`, `lib/` |
| `kit/lib/display.sh` | affichage : cnc-ddraw (fenêtre, plein écran 4:3, étiré, pixels nets) ou DirectDraw de Wine |
| `tools/` | sources des outils natifs : `displaymode.swift` (garde et remet le mode d'affichage du bureau), `x87-bundle.c` (x87sidecar + mode Jeu), `gamemode-plist.py` |
| `make-kit.sh` | assemble le kit : scripts + outils compilés |

## Construire Wine

Il faut les Xcode Command Line Tools et, avec Homebrew : `bison flex mingw-w64 freetype sdl2 gnutls vulkan-headers`.

```bash
engine/build/build-engine.sh            # dossier de travail : ~/Library/Caches/ageofsilicon-engine
```

Résultat : `dist/ageofsilicon-engine-<version>.tar.xz`.

## Utiliser le moteur sans l'app

```bash
engine/make-kit.sh /tmp/aos-kit
/tmp/aos-kit/install-engine.sh dist/ageofsilicon-engine-0.1.0.tar.xz
/tmp/aos-kit/launch.sh play aoe2-tc "/chemin/vers/Age of Empires II"
```

Les données vont dans `~/Library/Application Support/Age of Silicon` (`AOS_HOME` pour en changer) : `engine/`, `prefix/`, `logs/`, `cache/`, `settings.conf`.

## Les patchs Wine

Les 14 patchs de `patches/wine/` viennent de Siliconium. Ils s'appliquent sur CrossOver 26.3 **dans l'ordre de `series`** (vérifié avec `apply-patches.sh --check` sur l'archive de sources dont la somme SHA-256 est dans `build-engine.sh`). L'ordre alphabétique ne marche pas : les patchs winemac dépendent les uns des autres.

| Groupe | Patchs | Pourquoi pour AoE |
|---|---|---|
| ntdll | `wine-ntdll`, `wine-ntdll-pipe2` | Rosetta 2, relais x87sidecar (jeux 32 bits riches en calcul x87) ; pipe2 et macOS 27 |
| Son | `wine-coreaudio-*`, `wine-dsound-sse2-mixer` | AoE I/II utilisent DirectSound : mixeur 32 bits plus rapide, pas de craquements en Bluetooth |
| winemac | `wine-winemac-*` (7) | Cmd+Tab propre en plein écran, luminosité (gamma) réappliquée au retour, curseur ; les patchs souris de visée (mouselook) restent inactifs (pas de `WINE_MAC_MOUSELOOK`) mais sont nécessaires à l'ordre des suivants |

Laissés de côté (propres à Call of Duty ou à Steam) : `wine-ntdll-steamwebhelper` (incompatible avec `wine-ntdll`), `wine-ntdll-hide-wine-exports`, `wine-windowscodecs-64bpprgba`, `wine-winegstreamer-nv12`, `wine-winebus-*`, `wine-xinput-async-vibration`.

Variables lues par ces patchs : `X87_SIDECAR_PATH`, `X87_SIDECAR_PROGRAMS` (ntdll), `SIL_HIDE_ON_DEACTIVATE`, `SIL_REAPPLY_GAMMA`, `SIL_DISPLAYMODE_RECORD`, `WINE_MAC_MOUSELOOK` (winemac), `SIL_COREAUDIO_HAL_PERIOD` (son). Le préfixe `SIL_` vient de Siliconium ; on le garde pour ne pas modifier les patchs.

## À faire

- Construire et publier l'archive du moteur 0.1.0 (puis renseigner `AOS_ENGINE_SHA256` par défaut dans `kit/install-engine.sh`).
- Vérifier chaque jeu (8 bits/palette en DirectDraw, changement de résolution, son, vidéos d'intro, multijoueur en réseau local).
- Décider pour les versions HD/DE de AoE2 et leurs DLC (Direct3D : DXVK ou wined3d).
