# Age of Silicon — affichage des jeux DirectDraw (sourcé par install-engine.sh et launch.sh).
#
# Les jeux passent par cnc-ddraw (github.com/FunkyFr3sh/cnc-ddraw, MIT), une
# DirectDraw qui dessine l'image du jeu dans une fenêtre OpenGL et sait la
# mettre à l'échelle : fenêtre, plein écran 4:3 avec bandes noires, plein écran
# étiré (16:9, 16:10…), mise à l'échelle entière. Sans changer le mode de
# l'écran du Mac (le changement de mode DirectDraw de Wine échoue pour AoE1 :
# « Impossible d'initialiser la résolution graphique »).
#
# Modes (réglage DISPLAY_MODE, voir `display_modes`) :
#   window         fenêtre redimensionnable, à la taille du jeu (défaut)
#   fullscreen-43  plein écran sans bordure, 4:3 avec bandes noires
#   fullscreen     plein écran sans bordure, image étirée à tout l'écran
#   fullscreen-int plein écran, agrandissement entier (pixels nets), bandes noires
#   wine-desktop   sans cnc-ddraw : DirectDraw de Wine dans un bureau virtuel
#                  (VIRTUAL_DESKTOP, défaut 800x600)
#   wine-fullscreen sans cnc-ddraw : DirectDraw de Wine en plein écran

cncddraw_version=v7.1.0.0
cncddraw_sha=0b13ab89a64c9918189b1dadd449ef6ed3cb3b7b19cabd96d8adbd95505bb908
cncddraw_url="https://github.com/FunkyFr3sh/cnc-ddraw/releases/download/$cncddraw_version/cnc-ddraw.zip"

# id|libellé : la liste que l'app affiche (`launch.sh display-modes`), en anglais comme l'app
display_modes() {
  cat <<'EOF'
window|Windowed
fullscreen-43|Fullscreen 4:3 (black bars)
fullscreen|Fullscreen stretched (widescreen)
fullscreen-int|Fullscreen pixel-perfect (integer scaling)
wine-desktop|Wine window 800x600 (no cnc-ddraw)
wine-fullscreen|Wine fullscreen (no cnc-ddraw)
EOF
}

# cncddraw_install <moteur> : ddraw.dll et ses shaders dans <moteur>/share/ageofsilicon/cnc-ddraw
cncddraw_install() {
  local dest="$1/share/ageofsilicon/cnc-ddraw" zip="$home/downloads/cnc-ddraw-$cncddraw_version.zip" tmp
  if [ -f "$dest/ddraw.dll" ] && [ "$(cat "$dest/VERSION" 2>/dev/null)" = "$cncddraw_version" ]; then
    return 0
  fi
  mkdir -p "$home/downloads"
  if [ ! -f "$zip" ] || [ "$(sha "$zip")" != "$cncddraw_sha" ]; then
    curl -fsSL --retry 3 -o "$zip.part" "$cncddraw_url" || { rm -f "$zip.part"; die "téléchargement de cnc-ddraw impossible"; }
    mv -f "$zip.part" "$zip"
  fi
  [ "$(sha "$zip")" = "$cncddraw_sha" ] || { rm -f "$zip"; die "cnc-ddraw : la somme SHA-256 ne correspond pas"; }
  tmp=$(mktemp -d)
  ditto -x -k "$zip" "$tmp" || { rm -rf "$tmp"; die "extraction de cnc-ddraw impossible"; }
  [ -f "$tmp/ddraw.dll" ] || { rm -rf "$tmp"; die "archive cnc-ddraw inattendue"; }
  rm -rf "$dest"; mkdir -p "$dest"
  cp "$tmp/ddraw.dll" "$tmp/ddraw.ini" "$dest/"
  cp -R "$tmp/Shaders" "$dest/Shaders"
  echo "$cncddraw_version" > "$dest/VERSION"
  rm -rf "$tmp" "$zip"
  step "cnc-ddraw $cncddraw_version installé"
}

# Chemin Windows (Z:) d'un chemin du Mac
winpath() { printf 'Z:%s' "${1//\//\\}"; }

# display_prepare <exe> : règle l'environnement de lancement selon DISPLAY_MODE.
# Exporte CNC_DDRAW_CONFIG_FILE et ajoute ddraw=n,b à WINEDLLOVERRIDES pour les
# modes cnc-ddraw ; positionne VIRTUAL_DESKTOP pour wine-desktop.
display_prepare() {
  local exe=$1 mode=${DISPLAY_MODE:-window} cnc="$engine/share/ageofsilicon/cnc-ddraw"
  local ini="$home/cache/ddraw.ini" sys="$prefix/drive_c/windows/syswow64"
  display_modes | cut -d'|' -f1 | grep -qx "$mode" || die "mode d'affichage inconnu : $mode"
  case "$mode" in
    wine-desktop) VIRTUAL_DESKTOP=${VIRTUAL_DESKTOP:-800x600}; return 0 ;;
    wine-fullscreen) VIRTUAL_DESKTOP=; return 0 ;;
  esac
  VIRTUAL_DESKTOP=
  [ -f "$cnc/ddraw.dll" ] || cncddraw_install "$engine"
  # la DLL dans le préfixe, pas dans le dossier du jeu (qui n'est jamais modifié)
  cmp -s "$cnc/ddraw.dll" "$sys/ddraw.dll" || cp "$cnc/ddraw.dll" "$sys/ddraw.dll" ||
    die "impossible d'installer cnc-ddraw dans le préfixe"
  local fullscreen=false windowed=true maintas=false boxing=false aspect=
  # Rendu de cnc-ddraw : opengl (OpenGL de macOS, sur Metal) ou d3d9 (Direct3D 9 du
  # moteur : DXVK → MoltenVK → Metal quand le moteur fournit DXVK). Comparaison en cours.
  local renderer=opengl
  [ "${RENDERER:-opengl}" = d3d9 ] && renderer=direct3d9
  case "$mode" in
    window) ;;
    fullscreen-43) fullscreen=true; maintas=true; aspect=4:3 ;;
    fullscreen) fullscreen=true ;;
    fullscreen-int) fullscreen=true; maintas=true; boxing=true ;;
  esac
  # Fichier écrit à chaque lancement : la section [ddraw] vaut pour tous les jeux,
  # les sections par jeu (reprises du ddraw.ini de cnc-ddraw) gardent leurs réglages.
  {
    printf '; Écrit par Age of Silicon (engine/kit/lib/display.sh) à chaque lancement.\n'
    printf '[ddraw]\n'
    printf 'renderer=%s\nwindowed=%s\nfullscreen=%s\nmaintas=%s\nboxing=%s\naspect_ratio=%s\n' \
      "${CNC_RENDERER:-$renderer}" "$windowed" "$fullscreen" "$maintas" "$boxing" "$aspect"
    printf 'width=0\nheight=0\nborder=%s\nresizable=true\nsavesettings=0\nadjmouse=true\n' \
      "$([ "$fullscreen" = true ] && echo false || echo true)"
    printf 'vsync=false\nmaxfps=-1\nno_compat_warning=true\n'
    printf 'shader=%s\n' "$(winpath "$cnc/Shaders/interpolation/catmull-rom-bilinear.glsl")"
    printf '\n'
    # sections par jeu du ddraw.ini d'origine (empires, empiresx, EMPIRES2, age2_x1…)
    # (le fichier d'origine a des fins de ligne Windows : on les retire)
    tr -d '\r' < "$cnc/ddraw.ini" | awk '/^\[/{s=($0 != "[ddraw]")} s'
  } > "$ini"
  export CNC_DDRAW_CONFIG_FILE
  CNC_DDRAW_CONFIG_FILE=$(winpath "$ini")
  export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;ddraw=n,b"
  DISPLAY_USES_CNC=1
}
