#!/bin/bash
# Age of Silicon — catalogue des jeux reconnus par le moteur.
#
#   games.sh list                 une ligne par jeu : id|nom|exécutable|état
#   games.sh find <id> <dossier>  chemin de l'exécutable du jeu dans ce dossier
#
# Une source unique : l'app lit `games.sh list` plutôt que de recopier la liste.
# État (affiché par l'app, en anglais) : « Planned » tant que le jeu n'a pas été
# vérifié de bout en bout sur ce moteur.
set -euo pipefail

# id|nom|exécutable (nom Windows, casse ignorée)|état
catalog() {
  cat <<'EOF'
aoe1|Age of Empires|EMPIRES.EXE|Menu works · gameplay untested
aoe1-ror|Age of Empires: The Rise of Rome|EMPIRESX.EXE|Planned
aoe2|Age of Empires II: The Age of Kings|EMPIRES2.EXE|Planned
aoe2-tc|Age of Empires II: The Conquerors|age2_x1.exe|Planned
EOF
}

game_field() {  # game_field <id> <n° de champ>
  catalog | awk -F'|' -v id="$1" -v n="$2" '$1 == id { print $n; found = 1 } END { exit !found }'
}

# Cherche l'exécutable sans tenir compte de la casse, dans le dossier et un
# niveau en dessous (The Conquerors est dans age2_x1/).
game_exe() {  # game_exe <id> <dossier>
  local exe
  exe=$(game_field "$1" 3) || return 1
  [ -d "$2" ] || return 1
  find "$2" -maxdepth 2 -type f -iname "$exe" 2>/dev/null | head -1 | grep . || return 1
}

# Sourcé par un autre script : seulement les fonctions.
[ "${BASH_SOURCE[0]}" = "$0" ] || return 0

case "${1:-}" in
list) catalog ;;
find)
  id=${2:?id manquant}; dir=${3:?dossier manquant}
  game_exe "$id" "$dir" || { printf 'ERROR: %s introuvable dans %s\n' "$(game_field "$id" 3 || echo "$id")" "$dir" >&2; exit 1; }
  ;;
*) printf 'ERROR: usage : games.sh list | find <id> <dossier>\n' >&2; exit 2 ;;
esac
