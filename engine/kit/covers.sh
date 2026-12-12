#!/bin/bash
# Age of Silicon — couverture d'un jeu, tirée des fichiers du jeu du joueur.
#
#   covers.sh <id> <dossier du jeu>
#
# Écrit $AOS_HOME/cache/covers/<id>.jpg (si absent ou plus ancien que le fichier
# du jeu) et affiche son chemin. Code 3 : pas de couverture connue pour ce jeu.
# Le dépôt ne contient aucune image des jeux : l'image vient de l'écran-titre
# du jeu installé (fichier DRS, image SLP + palette ; tools/drs-image.py).
set -euo pipefail
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
. "$kit/games.sh"

id=${1:-}; folder=${2:-}
[ -n "$id" ] && game_field "$id" 1 > /dev/null || die "jeu inconnu : ${id:-(aucun)}"
[ -d "$folder" ] || die "dossier introuvable : $folder"

# id → fichier DRS (relatif au dossier du jeu), image SLP, fichier de palette, palette
case "$id" in
  aoe1)     spec="data/Interfac.drs 50105 data/Interfac.drs 50501" ;;   # écran-titre
  aoe1-ror) spec="data2/Interfac.drs 50105 data2/Interfac.drs 50501" ;; # écran-titre de Rise of Rome
  *) exit 3 ;;
esac
read -r drs slp pal_drs pal <<< "$spec"

# le nom des fichiers peut changer de casse d'une copie à l'autre
find_ci() { find "$folder" -maxdepth 2 -ipath "$folder/$1" -type f 2>/dev/null | head -1; }
drs_path=$(find_ci "$drs"); pal_path=$(find_ci "$pal_drs")
[ -n "$drs_path" ] && [ -n "$pal_path" ] || exit 3

out="$home/cache/covers/$id.jpg"
if [ ! -f "$out" ] || [ "$drs_path" -nt "$out" ]; then
  mkdir -p "$home/cache/covers"
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  /usr/bin/python3 -I "$kit/tools/drs-image.py" "$drs_path" "$slp" "$pal_path" "$pal" "$tmp/cover.ppm" ||
    die "image illisible dans $drs_path"
  sips -s format jpeg -s formatOptions 88 "$tmp/cover.ppm" --out "$tmp/cover.jpg" > /dev/null ||
    die "conversion de la couverture impossible"
  mv -f "$tmp/cover.jpg" "$out"
fi
printf '%s\n' "$out"
