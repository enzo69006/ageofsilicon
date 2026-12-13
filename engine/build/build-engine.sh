#!/bin/bash
# Age of Silicon — construit le moteur (Wine) entièrement depuis des sources ouvertes.
#
# Repris de Siliconium (engine/build-engine.sh, MIT) et adapté :
#   - Wine : sources CrossOver 26.3 publiées par CodeWeavers (LGPL) + nos
#     patchs (engine/patches/wine/, appliqués dans l'ordre du fichier `series`),
#     pour un hôte macOS x86_64 (tourne sous Rosetta 2), avec les modules
#     Windows i386 et x86_64 (WoW64 : Age of Empires I/II sont des jeux 32 bits) ;
#   - les bibliothèques macOS x86_64 que Wine charge (FreeType, GnuTLS et ses
#     dépendances, SDL2) : modèle de wrapper de Sikarugir (open source) ;
#   - pas de Wine Mono : aucun des jeux visés n'est un programme .NET.
#
# Résultat : dist/ageofsilicon-engine-<version>.tar.xz, que
# engine/kit/install-engine.sh installe et complète (x87sidecar).
#
#   engine/build/build-engine.sh [dossier de travail]
#       (défaut : ~/Library/Caches/ageofsilicon-engine)
#
# Il faut : Xcode Command Line Tools, Homebrew avec bison, flex, mingw-w64,
# freetype, sdl2, gnutls et vulkan-headers (en-têtes seulement : les
# bibliothèques utilisées sont celles, x86_64, du modèle).
set -euo pipefail
engine_dir=$(cd -- "$(dirname -- "$0")/.." && pwd)
root=$(cd -- "$engine_dir/.." && pwd)
work=${1:-"$HOME/Library/Caches/ageofsilicon-engine"}
version=$(cat "$engine_dir/VERSION")
step() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
fetch() {  # fetch <url> <fichier> <sha256>
  [ -f "$2" ] && [ "$(shasum -a 256 "$2" | cut -d' ' -f1)" = "$3" ] && return 0
  curl -fL --retry 3 -o "$2.part" "$1" && mv -f "$2.part" "$2"
  [ "$(shasum -a 256 "$2" | cut -d' ' -f1)" = "$3" ] || die "somme de contrôle invalide : $2"
}

cx_src_url=https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz
cx_src_sha=ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872
tpl_url=https://github.com/Sikarugir-App/Template/releases/download/v1.0/Template-1.0.24.tar.xz
tpl_sha=4b5f89eeb9ef139936bdfad33d9b420b05ea4597cb7d63376674f7a8e171321c

mkdir -p "$work/downloads"
cd "$work"
step "Téléchargement des sources"
fetch "$cx_src_url" downloads/crossover-sources-26.3.0.tar.gz "$cx_src_sha"
fetch "$tpl_url" downloads/Template-1.0.24.tar.xz "$tpl_sha"

if [ ! -f src/.patched ]; then
  step "Extraction de Wine et application de nos patchs"
  rm -rf src unpack; mkdir unpack
  tar -xzf downloads/crossover-sources-26.3.0.tar.gz -C unpack
  mv "$(find unpack -maxdepth 3 -type f -name configure.ac -path '*wine*' -exec dirname {} \; | head -1)" src
  rm -rf unpack
  "$engine_dir/build/apply-patches.sh" src
  touch src/.patched
fi
if [ ! -d template ]; then
  mkdir template; tar -xJf downloads/Template-1.0.24.tar.xz -C template
fi
F=$(find "$work/template" -maxdepth 3 -type d -name Frameworks -path '*Contents*' | head -1)

step "Configuration"
export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p obj; cd obj
# Les outils de build (convertisseur de polices) chargent FreeType ; make retire
# les variables DYLD_*, donc on lie les bibliothèques du modèle là où ils cherchent.
ln -sfn "$F" lib64; ln -sf "$F/libfreetype.dylib" libfreetype.dylib
[ -f Makefile ] || ../src/configure \
  --host=x86_64-apple-darwin --enable-archs=i386,x86_64 --disable-tests \
  --without-x --without-wayland --without-gstreamer --without-cups --without-sane \
  --without-gphoto --without-v4l2 --without-pcap --without-usb --without-krb5 \
  --without-capi --without-netapi --without-oss --without-pulse --without-alsa \
  --without-udev --without-dbus --without-unwind --without-opencl \
  --with-freetype --with-gnutls --with-sdl --with-vulkan \
  CC="clang -arch x86_64" CXX="clang++ -arch x86_64" \
  CFLAGS="-O2 -g" LDFLAGS="-arch x86_64 -L$F -Wl,-rpath,@loader_path/../../lib64" \
  FREETYPE_CFLAGS="-I/opt/homebrew/include/freetype2" FREETYPE_LIBS="-L$F -lfreetype" \
  GNUTLS_CFLAGS="-I/opt/homebrew/include" GNUTLS_LIBS="-L$F -lgnutls" \
  SDL2_CFLAGS="-I/opt/homebrew/include/SDL2" SDL2_LIBS="$F/libSDL2-2.0.0.dylib" > ../configure.log
step "Compilation (environ 30 minutes)"
make -j"$(sysctl -n hw.ncpu)" > ../make.log 2>&1 || die "échec de la compilation (voir $work/make.log)"
cd ..
"$engine_dir/build/pack-engine.sh" "$work/obj" "$F" "$root/dist/ageofsilicon-engine-$version.tar.xz"
