#!/bin/bash
# Applique nos patchs Wine (engine/patches/wine/series, dans l'ordre) à un
# arbre de sources Wine (CrossOver 26.3).
#
#   engine/build/apply-patches.sh <dossier des sources Wine> [--check]
#
# --check : vérifie seulement que chaque patch s'applique (sur une copie).
set -euo pipefail
engine_dir=$(cd -- "$(dirname -- "$0")/.." && pwd)
patches="$engine_dir/patches/wine"
src=${1:?usage: apply-patches.sh <sources Wine> [--check]}
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
[ -f "$src/configure.ac" ] || die "pas un arbre de sources Wine : $src"

if [ "${2:-}" = --check ]; then
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  cp -cR "$src" "$tmp/src" 2>/dev/null || cp -R "$src" "$tmp/src"
  src="$tmp/src"
fi

n=0
while IFS= read -r p; do
  case "$p" in ''|'#'*) continue ;; esac
  [ -f "$patches/$p" ] || die "patch introuvable : $p"
  (cd "$src" && patch -p1 --forward --quiet < "$patches/$p") > /dev/null || die "le patch ne s'applique pas : $p"
  n=$((n + 1))
done < "$patches/series"
printf '==> %d patchs appliqués\n' "$n"
