#!/bin/bash
# Age of Silicon — le préfixe Wine (le « disque C: ») où tournent les jeux.
#
#   setup-prefix.sh init      crée le préfixe s'il n'existe pas, et le règle
#   setup-prefix.sh update    met le préfixe à jour pour le moteur installé
#   setup-prefix.sh reset     supprime le préfixe (les dossiers des jeux ne sont pas touchés)
#   setup-prefix.sh directplay  installe le DirectPlay de Microsoft (multijoueur)
#
# Repris de Siliconium (kit/setup-prefix.sh, MIT), sans Plutonium.
set -uo pipefail
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
. "$kit/lib/directplay.sh"
engine_installed || die "installez d'abord le moteur"
wine_env

reg() { "$wine_loader" reg "$@" > /dev/null 2>&1; }

# Réglages pour des jeux DirectDraw 8 bits de 1997-2000 :
#   - Direct3D/DirectDraw de Wine sur OpenGL (wined3d) ;
#   - version de Windows : XP (ce que les patchs de compatibilité de ces jeux visent) ;
#   - pas de boîte de dialogue de plantage de Wine (le journal suffit).
configure_prefix() {
  step "Réglage du préfixe pour Age of Empires"
  reg add 'HKCU\Software\Wine\Direct3D' /v renderer /d gl /f
  reg add 'HKCU\Software\Wine' /v Version /d winxp /f
  reg add 'HKCU\Software\Wine\WineDbg' /v ShowCrashDialog /t REG_DWORD /d 0 /f
  # Le pilote macOS de Wine : Cmd devient Ctrl (raccourcis du jeu), Option reste Alt.
  reg add 'HKCU\Software\Wine\Mac Driver' /v LeftCommandIsCtrl /d y /f
  reg add 'HKCU\Software\Wine\Mac Driver' /v RightCommandIsCtrl /d y /f
  "$wineserver" -w 2>/dev/null
}

init_prefix() {
  if [ ! -f "$prefix/system.reg" ] || [ ! -d "$prefix/drive_c" ]; then
    step "Création du préfixe Wine"
    "$wine_loader" wineboot --init > "$home/logs/wineboot.log" 2>&1 ||
      die "Wine n'a pas pu créer le préfixe (voir logs/wineboot.log)"
    "$wineserver" -w 2>/dev/null
    [ -f "$prefix/system.reg" ] && [ -d "$prefix/drive_c" ] ||
      die "Wine n'a pas pu créer le préfixe (voir logs/wineboot.log)"
    configure_prefix
  fi
}

case "${1:-}" in
init)
  init_prefix
  step "Préfixe prêt"
  ;;
update)
  init_prefix
  step "Mise à jour du préfixe"
  "$wine_loader" wineboot -u > "$home/logs/wineboot.log" 2>&1
  "$wineserver" -w 2>/dev/null
  configure_prefix
  step "Préfixe prêt"
  ;;
directplay)
  init_prefix
  install_directplay
  ;;
reset)
  "$wineserver" -k 2>/dev/null
  step "Suppression du préfixe"
  rm -rf "$prefix"
  step "Préfixe supprimé"
  ;;
*)
  die "usage : setup-prefix.sh init | update | reset | directplay"
  ;;
esac
