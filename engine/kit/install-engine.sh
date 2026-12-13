#!/bin/bash
# Age of Silicon — installe le moteur (Wine) dans $AOS_HOME/engine.
#
#   install-engine.sh [archive.tar.xz]
#   install-engine.sh --update-x87
#   install-engine.sh --update-cnc-ddraw
#
# La base est notre Wine, construit depuis les sources par
# engine/build/build-engine.sh (CrossOver 26.3 + engine/patches/wine). Il vient :
#   1. de l'archive passée en argument, ou de AOS_ENGINE_ARCHIVE ;
#   2. sinon, de la release GitHub du dépôt (AOS_ENGINE_URL / AOS_ENGINE_SHA256,
#      valeurs par défaut ci-dessous une fois une release publiée).
# Par-dessus : x87sidecar d'athei (calculs x87 rapides sous Rosetta 2, utile aux
# jeux 32 bits comme Age of Empires) et le chargeur de Wine déclaré « jeu »
# (mode Jeu de macOS).
#
# Repris de Siliconium (kit/install-engine.sh, MIT), sans DXVK, DXMT, MoltenVK,
# Wine Gecko ni le repli sur CrossOver : AoE I/II utilisent DirectDraw/DirectSound.
set -euo pipefail
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
. "$kit/lib/dl-progress.sh"
. "$kit/lib/display.sh"

engine_version=$(cat "$kit/VERSION" 2>/dev/null || cat "$kit/../VERSION" 2>/dev/null || echo dev)
# Renseignés quand une archive du moteur est publiée en release.
engine_url=${AOS_ENGINE_URL:-"https://github.com/enzo69006/ageofsilicon/releases/download/engine-$engine_version/ageofsilicon-engine-$engine_version.tar.xz"}
engine_sha=${AOS_ENGINE_SHA256:-}
x87_fallback_tag=v1.9.1
x87_fallback_sha=e18d1c2443f1440ae5a8e137dd0c85ec33e53506b67604675826094122106615
downloads="$home/downloads"

fetch() { # url fichier sha256
  if [ ! -f "$2" ] || [ "$(sha "$2")" != "$3" ]; then
    curl -fsSL --retry 3 -o "$2.part" "$1" || { rm -f "$2.part"; die "téléchargement impossible : $1"; }
    mv -f "$2.part" "$2"
  fi
  [ "$(sha "$2")" = "$3" ] || die "$(basename "$2") : la somme SHA-256 ne correspond pas"
}

# x87sidecar : dernière release d'athei (somme publiée par GitHub), sinon la
# version connue ci-dessus.
x87_install() { # x87_install <moteur>
  local dest=$1 json tag sha tmp
  json=$(curl -fsSL https://api.github.com/repos/athei/x87sidecar/releases/latest 2>/dev/null || true)
  tag=$(printf '%s' "$json" | /usr/bin/python3 -I -c 'import json,sys
try: print(json.load(sys.stdin)["tag_name"])
except Exception: pass' 2>/dev/null || true)
  sha=$(printf '%s' "$json" | /usr/bin/python3 -I -c 'import json,sys
try:
    r = json.load(sys.stdin)
    print(next(a["digest"].split(":")[1] for a in r["assets"] if a["name"] == "x87sidecar.tar.xz"))
except Exception: pass' 2>/dev/null || true)
  if [ -z "$tag" ] || [ -z "$sha" ]; then tag=$x87_fallback_tag sha=$x87_fallback_sha; fi
  fetch "https://github.com/athei/x87sidecar/releases/download/$tag/x87sidecar.tar.xz" \
    "$downloads/x87sidecar-$tag.tar.xz" "$sha"
  tmp=$(mktemp -d)
  tar -xJf "$downloads/x87sidecar-$tag.tar.xz" -C "$tmp"
  rm -f "$downloads/x87sidecar-$tag.tar.xz"
  xattr -d com.apple.quarantine "$tmp/x87sidecar" 2>/dev/null || true
  if ! "$tmp/x87sidecar" --probe > /dev/null 2>&1; then
    echo "note : x87sidecar $tag ne prend pas en charge ce Rosetta ; les jeux tourneront sans accélération x87" >&2
  fi
  mkdir -p "$dest/bin"
  mv -f "$tmp/x87sidecar" "$dest/bin/x87sidecar"
  rm -rf "$tmp"
  echo "$tag" > "$dest/x87sidecar.version"
  step "x87sidecar $tag installé"
}

mkdir -p "$downloads"
trap 'rmdir "$downloads" 2>/dev/null || true' EXIT

if [ "${1:-}" = --update-cnc-ddraw ]; then
  engine_installed || die "le moteur n'est pas encore installé"
  cncddraw_install "$engine"
  exit 0
fi
if [ "${1:-}" = --update-x87 ]; then
  engine_installed || die "le moteur n'est pas encore installé"
  x87_install "$engine"
  exit 0
fi

step "Vérification du Mac"
[ "$(uname -m)" = arm64 ] || die "Age of Silicon est prévu pour les Mac à puce Apple (série M)"
/usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null ||
  die "Rosetta 2 est absent. Installez-le avec : softwareupdate --install-rosetta --agree-to-license"

archive=${1:-${AOS_ENGINE_ARCHIVE:-}}
if [ -z "$archive" ]; then
  [ -n "$engine_sha" ] ||
    die "aucune archive du moteur publiée pour la version $engine_version : construisez-la avec engine/build/build-engine.sh puis passez-la à install-engine.sh"
  archive="$downloads/ageofsilicon-engine-$engine_version.tar.xz"
  if [ ! -f "$archive" ] || [ "$(sha "$archive")" != "$engine_sha" ]; then
    step "Téléchargement du moteur $engine_version"
    sil_curl_progress "Téléchargement du moteur $engine_version" 130 "$archive.part" -fsSL --retry 3 "$engine_url" ||
      { rm -f "$archive.part"; die "téléchargement du moteur impossible (vérifiez la connexion)"; }
    mv -f "$archive.part" "$archive"
  fi
  [ "$(sha "$archive")" = "$engine_sha" ] || { rm -f "$archive"; die "l'archive du moteur est abîmée ; réessayez"; }
fi
[ -f "$archive" ] || die "archive introuvable : $archive"

new="$engine.new"
rm -rf "$new"
step "Extraction du moteur"
tmp=$(mktemp -d)
tar -xJf "$archive" -C "$tmp" || die "extraction du moteur impossible"
[ -x "$tmp/engine/lib/wine/x86_64-unix/wine" ] || { rm -rf "$tmp"; die "archive inattendue : pas de engine/lib/wine/x86_64-unix/wine"; }
mv "$tmp/engine" "$new"; rm -rf "$tmp"
case "$archive" in "$downloads"/*) rm -f "$archive" ;; esac

step "Installation de l'accélérateur x87"
x87_install "$new"

step "Installation de cnc-ddraw (affichage DirectDraw mis à l'échelle)"
cncddraw_install "$new"

step "Déclaration de Wine comme jeu (mode Jeu de macOS)"
if [ -f "$kit/tools/gamemode-plist.py" ]; then
  /usr/bin/python3 -I "$kit/tools/gamemode-plist.py" "$new/lib/wine/x86_64-unix/wine" > /dev/null &&
    codesign -fs - "$new/lib/wine/x86_64-unix/wine" 2>/dev/null || true
fi

cat > "$new/ageofsilicon.version" <<EOF
engine=$engine_version
x87sidecar=$(cat "$new/x87sidecar.version")
EOF
# Une app téléchargée par un navigateur est en quarantaine, et tout ce qu'elle
# écrit aussi : Gatekeeper empêcherait Wine de charger ses bibliothèques.
xattr -dr com.apple.quarantine "$new" 2>/dev/null || true
rm -rf "$engine.old"
[ -d "$engine" ] && mv "$engine" "$engine.old"
mv "$new" "$engine"
rm -rf "$engine.old"
step "Moteur prêt"
