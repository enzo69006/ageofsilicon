#!/bin/bash
# Age of Silicon — réglages du joueur ($AOS_HOME/settings.conf, NAME=value).
#
#   settings.sh get <NOM>           valeur (vide si absent)
#   settings.sh set <NOM> <valeur>  écrit ou remplace la ligne
#   settings.sh unset <NOM>         retire la ligne
#
# L'app passe par ce script plutôt que d'écrire le fichier elle-même
# (docs/INTERFACE.md). Les réglages connus sont décrits dans launch.sh.
set -euo pipefail
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
f="$home/settings.conf"
name=${2:-}
[[ "$name" =~ ^[A-Z][A-Z0-9_]*$ ]] || die "nom de réglage invalide : ${name:-(aucun)}"
touch "$f"
case "${1:-}" in
get) awk -F= -v k="$name" '$1 == k { sub(/^[^=]*=/, ""); v = $0 } END { if (v != "") print v }' "$f" ;;
set|unset)
  value=${3:-}
  [ "$1" = unset ] || [[ "$value" != *$'\n'* ]] || die "valeur invalide"
  grep -v "^$name=" "$f" > "$f.tmp" || true
  [ "$1" = unset ] || printf '%s=%s\n' "$name" "$value" >> "$f.tmp"
  mv -f "$f.tmp" "$f"
  ;;
*) die "usage : settings.sh get|set|unset <NOM> [valeur]" ;;
esac
