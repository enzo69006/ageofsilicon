#!/bin/bash
# Age of Silicon — lance un jeu sur le moteur.
#
#   launch.sh play <id> <dossier du jeu> [arguments du jeu…]
#   launch.sh lobby <id> <dossier du jeu> host|join <guid de la partie> <pseudo> [ip de l'hôte|-] [relais hôte:port] [pair]
#                                 lance le jeu directement dans une partie
#                                 multijoueur (lobby DirectPlay, soloQ) : par le
#                                 relais si on le donne (pair 1 = hôte, 2 = l'autre),
#                                 sinon en TCP/IP direct vers l'IP de l'hôte
#   launch.sh stop                arrête tout ce qui tourne dans le préfixe
#   launch.sh display-modes       modes d'affichage, une ligne id|libellé
#
# <id> : voir `games.sh list` (aoe1, aoe1-ror, aoe2, aoe2-tc).
# Revient quand le jeu se ferme. Journal : $AOS_HOME/logs/<id>.log
#
# Réglages ($AOS_HOME/settings.conf, NAME=value) :
#   X87=0               sans x87sidecar
#   GAME_MODE=0         sans le mode Jeu de macOS
#   DISPLAY_MODE=…      window (défaut), fullscreen-43, fullscreen, fullscreen-int,
#                       wine-desktop, wine-fullscreen : voir lib/display.sh
#   VIRTUAL_DESKTOP=WxH taille de la fenêtre en mode wine-desktop (défaut 800x600)
#   MUTE=1              sans son (le pilote CoreAudio de Wine n'est pas chargé :
#                       ni DirectSound ni musique MIDI)
#   HIDE_ON_DEACTIVATE=0  en mode wine-fullscreen, le jeu ne se masque pas sur Cmd+Tab
#   RENDERER=d3d9       rendu cnc-ddraw en Direct3D 9 (DXVK/Vulkan) au lieu d'OpenGL
#   SHOW_FPS=1          compteur de performances Metal de macOS en haut à droite
#                       (FPS, temps d'image) ; seulement avec RENDERER=d3d9
#   REAPPLY_GAMMA=0     ne pas réappliquer la luminosité du jeu au retour (Cmd+Tab)
#   KEEP_DISPLAY=0      ne pas garder/restaurer le mode d'affichage du bureau
#   LOBBY_APP_GUID={…}  identifiant DirectPlay du jeu pour `lobby` (essais)
#
# Simplifié depuis Siliconium (kit/launch.sh, MIT) : pas de Direct3D 9/11
# (DXVK, DXMT) ; Age of Empires I/II passent par DirectDraw → wined3d → OpenGL.
set -uo pipefail
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
. "$kit/games.sh"
. "$kit/lib/game-bundle.sh"
. "$kit/lib/display.sh"
. "$kit/lib/directplay.sh"

stop_all() {
  [ -x "$wineserver" ] || return 0
  WINEPREFIX="$prefix" "$wineserver" -k 2>/dev/null || true
  WINEPREFIX="$prefix" "$wineserver" -w 2>/dev/null || true
}

displaymode_tool="$kit/tools/displaymode"
stop_displaymode() {
  pkill -TERM -f '/tools/displaymode [0-9]' 2>/dev/null || return 0
  for _ in $(seq 25); do pgrep -qf '/tools/displaymode [0-9]' || return 0; sleep 0.2; done
}
restore_display() {
  [ -x "$displaymode_tool" ] || return 0
  "$displaymode_tool" restore >> "$home/logs/displaymode.log" 2>&1 || true
  "$displaymode_tool" restore-gamma 2>/dev/null || true
}

case "${1:-}" in
stop)
  stop_displaymode
  stop_all
  restore_display
  step "Arrêté"
  exit 0
  ;;
display-modes) display_modes; exit 0 ;;
play|lobby) ;;
*) die "usage : launch.sh play <id> <dossier du jeu> [arguments…] | lobby <id> <dossier> host|join <guid> <pseudo> [ip|-] [relais pair] | stop | display-modes" ;;
esac

mode=$1; id=${2:-}; folder=${3:-}
shift 3 2>/dev/null || shift $#
if [ "$mode" = lobby ]; then
  role=${1:-}; session=${2:-}; player=${3:-}; host_ip=${4:--}; relay=${5:-}; relay_peer=${6:-}
  [ "$role" = host ] || [ "$role" = join ] || die "lobby : rôle host ou join attendu"
  [[ "$session" =~ ^\{[0-9A-Fa-f-]{36}\}$ ]] || die "lobby : GUID de partie invalide"
  [[ "$player" =~ ^[A-Za-z0-9_-]{1,16}$ ]] || die "lobby : pseudo invalide"
  if [ -n "$relay" ]; then
    [[ "$relay" =~ ^[A-Za-z0-9.:-]+:[0-9]+$ ]] || die "lobby : relais invalide (hôte:port)"
    [ "$relay_peer" = 1 ] || [ "$relay_peer" = 2 ] || die "lobby : pair du relais invalide"
  else
    [ "$role" = host ] || [[ "$host_ip" =~ ^[0-9.]+$ ]] || die "lobby : IP de l'hôte manquante"
  fi
  set --
fi
[ -n "$id" ] && game_field "$id" 1 > /dev/null || die "jeu inconnu : ${id:-(aucun)} (voir games.sh list)"
name=$(game_field "$id" 2)
[ -n "$folder" ] && [ -d "$folder" ] || die "choisissez le dossier d'installation de $name"
exe=$(game_exe "$id" "$folder") || die "$(game_field "$id" 3) introuvable dans $folder : choisissez le dossier d'installation de $name"
exe_name=$(basename "$exe")
engine_installed || die "installez d'abord le moteur"
load_settings
log="$home/logs/$id.log"
log_cap "$log"

step "Préparation de $name"
stop_displaymode
stop_all
restore_display
[ -f "$prefix/system.reg" ] || "$kit/setup-prefix.sh" init || exit 1
wine_env
if [ "${MUTE:-0}" = 1 ]; then
  export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;winecoreaudio.drv=d"
fi
# HUD Metal d'Apple : ne s'affiche qu'avec un rendu Metal natif (RENDERER=d3d9,
# DXVK → MoltenVK) ; l'OpenGL de macOS n'en a pas.
[ "${SHOW_FPS:-0}" = 1 ] && export MTL_HUD_ENABLED=1
# Pas de « mouse look » (patch winemac de Siliconium, prévu pour les FPS) : AoE
# cache le curseur de macOS et dessine le sien ; avec le mouse look, le curseur
# était détaché et revenait au centre de l'écran.
export WINE_MAC_MOUSELOOK=0

# Affichage : cnc-ddraw (fenêtre / plein écran 4:3 / étiré) ou DirectDraw de Wine
DISPLAY_USES_CNC=
display_prepare "$exe"

# Le chargeur de Wine dans un paquet d'app « jeu » : mode Jeu de macOS
use_wine "$wine_loader"

# x87sidecar pour l'exécutable du jeu (calculs x87 sous Rosetta 2)
if [ "${X87:-1}" != 0 ] && [ -x "$engine/bin/x87sidecar" ]; then
  export X87_SIDECAR_PROGRAMS="$exe_name"
  if [ -n "${WINELOADER:-}" ] && [ -x "$kit/tools/x87-bundle" ]; then
    export X87_SIDECAR_PATH="$kit/tools/x87-bundle" SIL_X87_SIDECAR="$engine/bin/x87sidecar"
  else
    export X87_SIDECAR_PATH="$engine/bin/x87sidecar"
  fi
else
  unset X87_SIDECAR_PROGRAMS X87_SIDECAR_PATH SIL_X87_SIDECAR
fi

# Patchs winemac (engine/patches/wine) : masquer le jeu plein écran sur Cmd+Tab,
# réappliquer sa luminosité (gamma) à son retour
# Seulement en plein écran Wine : en fenêtre (bureau virtuel ou cnc-ddraw), la
# fenêtre se réduisait sur Cmd+Tab et AoE1 restait noir et bloqué au retour
# (test du 2026-12-12).
if [ "${DISPLAY_MODE:-window}" = wine-fullscreen ] && [ "${HIDE_ON_DEACTIVATE:-1}" != 0 ]; then
  export SIL_HIDE_ON_DEACTIVATE=1
else
  unset SIL_HIDE_ON_DEACTIVATE
fi
[ "${REAPPLY_GAMMA:-1}" != 0 ] && export SIL_REAPPLY_GAMMA=1
# grands espaces d'adressage pour les exécutables 32 bits
export WINE_LARGE_ADDRESS_AWARE=1

# Mode d'affichage : Wine change la résolution pour ces jeux (800x600,
# 1024x768…) et ne la remet pas toujours en place après un plantage. On garde
# le mode du bureau (sans le changer) et on le remet à la fin.
if [ "${KEEP_DISPLAY:-1}" != 0 ] && [ "${DISPLAY_MODE:-window}" = wine-fullscreen ] && [ -x "$displaymode_tool" ]; then
  read -r dw dh _ < <("$displaymode_tool" current 2>/dev/null || true)
  if [ -n "${dw:-}" ] && [ -n "${dh:-}" ]; then
    SIL_KEEP_UNSCALED=2 "$displaymode_tool" "$dw" "$dh" $$ >> "$home/logs/displaymode.log" 2>&1 &
  fi
fi
trap 'stop_displaymode; restore_display' EXIT

cmd=("$wine")
if [ -n "${VIRTUAL_DESKTOP:-}" ]; then
  [[ "$VIRTUAL_DESKTOP" =~ ^[0-9]+x[0-9]+$ ]] || die "VIRTUAL_DESKTOP doit être de la forme 1024x768"
  cmd+=(explorer "/desktop=AgeOfSilicon,$VIRTUAL_DESKTOP")
fi
if [ "$mode" = lobby ]; then
  lobby_exe="$kit/tools/aos-lobby.exe"
  [ -f "$lobby_exe" ] || die "aos-lobby.exe absent du kit (engine/make-kit.sh, il faut mingw-w64)"
  directplay_installed || install_directplay
  if [ -n "$relay" ]; then
    install_relay_sp "$kit/tools/aosrelay.dll"
    export AOS_RELAY="$relay" AOS_RELAY_SESSION="$session" AOS_RELAY_PEER="$relay_peer" AOS_LOBBY_SP="$relay_sp_guid"
    # journal du fournisseur (erreurs ; trace détaillée avec AOS_RELAY_TRACE=1)
    export AOS_RELAY_LOG="Z:${home//\//\\}\\logs\\relay.log"
  else
    unset AOS_RELAY AOS_RELAY_SESSION AOS_RELAY_PEER AOS_LOBBY_SP
  fi
  winpath() { printf 'Z:%s' "${1//\//\\}"; }
  # Identifiant DirectPlay du jeu pour le lobby (le même chez les deux joueurs).
  case "$id" in
  aoe1) app_guid="{5A0E0E11-7C1F-4B47-9C2A-0A0E5111C001}" ;;
  aoe1-ror) app_guid="{5A0E0E11-7C1F-4B47-9C2A-0A0E5111C002}" ;;
  aoe2) app_guid="{5A0E0E11-7C1F-4B47-9C2A-0A0E5111C003}" ;;
  *) app_guid="{5A0E0E11-7C1F-4B47-9C2A-0A0E5111C004}" ;;
  esac
  app_guid=${LOBBY_APP_GUID:-$app_guid}
  cmd+=("$(winpath "$lobby_exe")" "$role" "$(winpath "$exe")" "$app_guid" "$session" "$player")
  [ "$role" = join ] && [ "$host_ip" != - ] && cmd+=("$host_ip")
else
  cmd+=("$exe" "$@")
fi

step "Lancement de $name"
{
  printf '\n=== %s — %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$name"
  printf 'exe=%s\nx87=%s gamemode=%s affichage=%s son=%s\n' "$exe" "${X87_SIDECAR_PROGRAMS:-off}" "${WINELOADER:+on}" "${DISPLAY_MODE:-window}${VIRTUAL_DESKTOP:+ $VIRTUAL_DESKTOP}" "$([ "${MUTE:-0}" = 1 ] && echo coupé || echo oui)"
} >> "$log"
# Les jeux de cette époque cherchent leurs fichiers dans le dossier courant
cd "$(dirname "$exe")" || die "dossier du jeu inaccessible : $(dirname "$exe")"
"${cmd[@]}" >> "$log" 2>&1
status=$?
"$wineserver" -w 2>/dev/null
step "$name s'est fermé"
[ "$status" = 0 ] || printf 'note : code de sortie %s (voir logs/%s.log)\n' "$status" "$id"
exit 0
