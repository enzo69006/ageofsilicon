#!/bin/bash
# Emballe un Wine compilé (engine/build/build-engine.sh) dans l'archive du moteur.
# Repris de Siliconium (engine/pack-engine.sh, MIT), sans Wine Mono.
#
#   pack-engine.sh <dossier obj de Wine> <dossier Frameworks du modèle> <sortie.tar.xz>
#
# Structure (ce qu'attendent engine/kit/install-engine.sh et engine/kit/launch.sh) :
#   bin/wine, bin/wineserver
#   lib/wine/{i386-windows,x86_64-windows,x86_64-unix}/...
#   lib64/   les bibliothèques x86_64 que Wine charge, avec leurs dépendances
#   share/wine/{fonts,nls,wine.inf}
#   licenses/
set -euo pipefail
obj=$1 F=$2 out=$3
step() { printf '==> %s\n' "$*"; }
stage=$(mktemp -d)/engine
trap 'rm -rf "$(dirname "$stage")"' EXIT

step "Installation de Wine dans le paquet"
make -C "$obj" install-lib DESTDIR="$stage" prefix= > /dev/null
rm -rf "$stage/include" "$stage/share/man" "$stage/share/applications"
# le chargeur à l'endroit d'où le kit le lance
[ -e "$stage/lib/wine/x86_64-unix/wine" ] || cp -p "$stage/bin/wine" "$stage/lib/wine/x86_64-unix/wine"

step "Suppression des informations de débogage (elles contiennent les chemins de la machine de build)"
for f in "$stage"/bin/* "$stage"/lib/wine/x86_64-unix/*; do
  file "$f" | grep -q Mach-O && strip -S "$f" 2>/dev/null
done
find "$stage/lib/wine/x86_64-windows" -type f -exec x86_64-w64-mingw32-strip --strip-debug {} + 2>/dev/null
find "$stage/lib/wine/i386-windows" -type f -exec i686-w64-mingw32-strip --strip-debug {} + 2>/dev/null
if grep -rlaq "$HOME" "$stage"; then echo "des chemins de build restent dans le paquet" >&2; exit 1; fi

step "Ajout des bibliothèques que Wine charge"
mkdir -p "$stage/lib64"
# tout ce dont ces bibliothèques ont besoin dans le modèle, récursivement
queue=(libfreetype.6.dylib libgnutls.30.dylib libSDL2-2.0.0.dylib libSDL3.0.dylib libinotify.0.dylib)
seen=" "
while [ ${#queue[@]} -gt 0 ]; do
  lib=${queue[0]}; queue=("${queue[@]:1}")
  case "$seen" in *" $lib "*) continue ;; esac
  seen="$seen$lib "
  [ -f "$F/$lib" ] || { echo "absente du modèle : $lib" >&2; exit 1; }
  cp -pL "$F/$lib" "$stage/lib64/$lib"
  for dep in $(otool -L "$F/$lib" | awk 'NR>1 {print $1}' | grep '^@rpath/' | sed 's|@rpath/||'); do
    queue+=("$dep")
  done
done
# les noms sous lesquels Wine les ouvre
ln -sf libfreetype.6.dylib "$stage/lib64/libfreetype.dylib"
ln -sf libgnutls.30.dylib "$stage/lib64/libgnutls.dylib"
# la SDL2 du modèle est sdl2-compat (SDL2 sur SDL3) : elle ouvre SDL3 sous ce nom
ln -sf libSDL3.0.dylib "$stage/lib64/libSDL3.dylib"
for l in "$stage"/lib64/*.dylib; do
  [ -L "$l" ] && continue
  install_name_tool -add_rpath @loader_path "$l" 2>/dev/null || true
  codesign -fs - "$l" 2>/dev/null
done

# les modules de Wine trouvent lib64 depuis lib/wine/x86_64-unix
for f in "$stage"/lib/wine/x86_64-unix/*.so "$stage"/lib/wine/x86_64-unix/wine; do
  install_name_tool -add_rpath @loader_path/../../../lib64 "$f" 2>/dev/null || true
  codesign -fs - "$f" 2>/dev/null
done
install_name_tool -add_rpath @loader_path/../lib64 "$stage/bin/wine" 2>/dev/null || true
codesign -fs - "$stage/bin/wine" 2>/dev/null

# wineserver et certains modules (winebus : manettes) lient libinotify par son
# nom nu, que macOS ne sait pas charger : on les pointe vers la copie fournie
for f in "$stage"/bin/* "$stage"/lib/wine/x86_64-unix/*.so; do
  if otool -L "$f" 2>/dev/null | grep -q "^[[:space:]]*libinotify.dylib"; then
    install_name_tool -change libinotify.dylib @rpath/libinotify.0.dylib "$f"
    codesign -fs - "$f" 2>/dev/null
  fi
done
install_name_tool -add_rpath @executable_path/../lib64 "$stage/bin/wineserver"
codesign -fs - "$stage/bin/wineserver" 2>/dev/null

step "Licences"
mkdir -p "$stage/licenses"
cp "$obj/../src/COPYING.LIB" "$stage/licenses/wine-COPYING.LIB" 2>/dev/null || true
cp "$obj/../src/LICENSE" "$stage/licenses/wine-LICENSE" 2>/dev/null || true
cat > "$stage/licenses/README" <<'EOF'
Moteur Age of Silicon.
Wine : compilé depuis les sources CrossOver 26.3 publiées par CodeWeavers, avec
les patchs du dépôt Age of Silicon (engine/patches/wine, repris de Siliconium),
LGPL-2.1 ou ultérieure.
lib64 : bibliothèques x86_64 du modèle de wrapper de Sikarugir
(github.com/Sikarugir-App/Template), chacune sous sa propre licence (FreeType :
FTL/GPL-2 ; GnuTLS, nettle, gmp, libtasn1, libidn2, libunistring, gettext :
LGPL ; SDL2 : zlib).
EOF

step "Emballage de $out"
mkdir -p "$(dirname "$out")"
tar -C "$(dirname "$stage")" -cJf "$out" engine
shasum -a 256 "$out"
du -h "$out"
