# Age of Silicon

Jouer à **Age of Empires** (avec *The Rise of Rome*) et **Age of Empires II** (avec *The Conquerors*) dans leurs versions Windows sur un Mac à puce Apple (série M).

Le projet part de [Siliconium](https://github.com/sirdankdabs/siliconium) (commit `c8bc478`), qui fait la même chose pour Call of Duty : un Wine compilé depuis les sources CrossOver 26.3, des patchs pour le pilote macOS de Wine, et une app SwiftUI au-dessus.

> État : base du moteur et squelette de l'app. Aucun jeu n'a encore été vérifié de bout en bout ; l'archive du moteur n'est pas encore publiée (il faut la construire, voir [engine/README.md](engine/README.md)).

## Parties séparées

| Dossier | Quoi | Langage | Build |
|---|---|---|---|
| [`engine/`](engine/README.md) | Le moteur : Wine (CrossOver 26.3 + nos patchs), le kit de scripts qui l'installe et lance les jeux, les outils natifs (mode d'affichage, x87sidecar) | Bash, C, Swift (outils en ligne de commande), patchs Wine | `engine/build/build-engine.sh` (Wine), `engine/make-kit.sh` (kit) |
| [`app/`](app/README.md) | L'app Mac : choisir un jeu et son dossier, installer le moteur, jouer, soloQ | SwiftUI | `app/build-app.sh` |
| [`server/`](server/README.md) | Le serveur de soloQ (file classée 1v1, Elo), pour un VPS | Go | `go build ./cmd/soloq-server` |

Règle : **l'app ne contient aucun code du moteur, et le moteur ne connaît pas l'app.** La seule chose qui les relie est le kit, un dossier de scripts que l'app embarque et lance ; le format de leur dialogue est décrit dans [docs/INTERFACE.md](docs/INTERFACE.md). Chaque partie a son propre `VERSION`, son README et son script de build.

```
age of silicon/
├── app/                  app SwiftUI (Package.swift, Sources/, build-app.sh)
├── engine/
│   ├── build/            construction de Wine (sources CrossOver 26.3 + patchs)
│   ├── patches/wine/     nos patchs Wine (LGPL) et leur ordre (series)
│   ├── kit/              scripts lancés par l'app (install, préfixe, lancement, catalogue)
│   ├── tools/            sources des outils natifs (displaymode, x87-bundle…)
│   └── make-kit.sh       assemble le kit (scripts + outils compilés)
├── server/               serveur de soloQ (Go), indépendant de l'app et du moteur
└── docs/
    ├── INTERFACE.md      le contrat entre app et moteur
    └── SOLOQ.md          la soloQ : règles et protocole entre app et serveur
```

## Jeux visés

| id | Jeu | Exécutable |
|---|---|---|
| `aoe1` | Age of Empires | `EMPIRES.EXE` |
| `aoe1-ror` | Age of Empires : The Rise of Rome | `EMPIRESX.EXE` |
| `aoe2` | Age of Empires II : The Age of Kings | `EMPIRES2.EXE` |
| `aoe2-tc` | Age of Empires II : The Conquerors | `age2_x1/age2_x1.exe` |

Ces jeux utilisent DirectDraw et DirectSound : ils passent par wined3d (OpenGL) de Wine, sans DXVK ni DXMT. Le catalogue est dans [`engine/kit/games.sh`](engine/kit/games.sh).

## Construire

```bash
# 1. le moteur (une fois, ~30 min ; voir engine/README.md pour les dépendances Homebrew)
engine/build/build-engine.sh
# 2. l'app, avec le kit du moteur dedans
app/build-app.sh
```

Puis ouvrir `dist/Age of Silicon.app`, « Installer le moteur… » et choisir `dist/ageofsilicon-engine-<version>.tar.xz`.

## Licences

Code de l'app et scripts : MIT (voir [LICENSE](LICENSE), qui garde la mention de Siliconium). Patchs Wine : LGPL-2.1 ou ultérieure. Détail dans [NOTICE.md](NOTICE.md). Age of Empires est une marque de Microsoft ; ce projet ne fournit aucun fichier des jeux.
