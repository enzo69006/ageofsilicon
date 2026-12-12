# Patchs Wine

Patchs pour les sources Wine de CrossOver 26.3, repris de Siliconium (`kit/patches/`, commit `c8bc478`).

**Licence : LGPL-2.1 ou ultérieure** (celle de Wine), pas MIT comme le reste du dépôt.

Ils s'appliquent dans l'ordre du fichier [`series`](series), pas dans l'ordre alphabétique :

```bash
engine/build/apply-patches.sh <sources Wine> --check
```

Le rôle de chaque groupe et les patchs laissés de côté sont décrits dans [engine/README.md](../../README.md#les-patchs-wine).
