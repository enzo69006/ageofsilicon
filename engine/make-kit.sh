#!/bin/bash
# Assemble le kit du moteur dans un dossier : les scripts de engine/kit/ et les
# outils natifs de engine/tools/ compilés. C'est la seule chose que l'app
# prend du moteur (docs/INTERFACE.md) : elle l'embarque dans
# Age of Silicon.app/Contents/Resources/kit.
#
#   engine/make-kit.sh <dossier de sortie>
#
# Il faut : Xcode Command Line Tools (swiftc, clang) ; mingw-w64 (Homebrew) pour
# aos-lobby.exe, le lanceur des parties soloQ (sans lui, le reste marche).
set -euo pipefail
engine_dir=$(cd -- "$(dirname -- "$0")" && pwd)
out=${1:?usage: make-kit.sh <dossier de sortie>}
build="$engine_dir/../.build/engine-tools"
step() { printf '==> %s\n' "$*"; }

step "Copie des scripts du moteur"
rm -rf "$out"; mkdir -p "$out/tools" "$build"
ditto "$engine_dir/kit" "$out"
cp "$engine_dir/VERSION" "$out/VERSION"
cp "$engine_dir/tools/gamemode-plist.py" "$engine_dir/tools/drs-image.py" "$out/tools/"

step "Compilation de displaymode (mode d'affichage du bureau)"
swiftc -O -target arm64-apple-macos14.0 -o "$out/tools/displaymode" "$engine_dir/tools/displaymode.swift" \
  -framework AppKit -framework CoreGraphics -framework IOKit

step "Compilation de x87-bundle (x87sidecar + mode Jeu)"
clang -O2 -arch arm64 -mmacosx-version-min=14.0 -o "$out/tools/x87-bundle" "$engine_dir/tools/x87-bundle.c"

if command -v i686-w64-mingw32-gcc > /dev/null; then
  step "Compilation de aos-lobby.exe (lancement des parties par le lobby DirectPlay)"
  i686-w64-mingw32-gcc -O2 -s -static-libgcc -o "$out/tools/aos-lobby.exe" "$engine_dir/tools/aos-lobby.c" -ldplayx -lole32 -luuid
  step "Compilation de aosrelay.dll (fournisseur DirectPlay du relais soloQ)"
  i686-w64-mingw32-gcc -O2 -s -static-libgcc -shared -o "$out/tools/aosrelay.dll" \
    "$engine_dir/tools/aosrelay/aosrelay.c" "$engine_dir/tools/aosrelay/aosrelay.def" -lws2_32 -luuid
else
  printf 'note : i686-w64-mingw32-gcc absent (brew install mingw-w64) : pas de aos-lobby.exe, la soloQ ne lancera pas le jeu dans la partie\n'
fi

strip -S "$out/tools/displaymode" "$out/tools/x87-bundle"
chmod 755 "$out"/*.sh "$out/tools/displaymode" "$out/tools/x87-bundle"
find "$out" -name '.DS_Store' -delete
step "Kit du moteur prêt dans $out"
