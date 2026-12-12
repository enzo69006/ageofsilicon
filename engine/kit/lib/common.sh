# Age of Silicon — définitions communes aux scripts du kit (sourcé, pas exécuté).
#
# Contrat avec l'app (docs/INTERFACE.md) :
#   - une ligne « ==> … » sur la sortie standard est une étape de progression ;
#   - une ligne « ERROR: … » est une erreur à montrer au joueur ;
#   - code de sortie 0 = succès.
#
# Variables d'environnement reconnues :
#   AOS_HOME   dossier de données (défaut : ~/Library/Application Support/Age of Silicon)

kit=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
home=${AOS_HOME:-"$HOME/Library/Application Support/Age of Silicon"}
export AOS_HOME="$home"
engine="$home/engine"
prefix="$home/prefix"
wine_loader="$engine/lib/wine/x86_64-unix/wine"
wineserver="$engine/bin/wineserver"
mkdir -p "$home/logs" "$home/cache"

step() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# Réglages du joueur : settings.conf, lignes NAME=value (écrit par l'app).
# Seuls les noms en majuscules sont lus, et rien n'est évalué.
load_settings() {
  local f="$home/settings.conf" k v
  [ -f "$f" ] || return 0
  while IFS='=' read -r k v; do
    case "$k" in ''|'#'*) continue ;; esac
    [[ "$k" =~ ^[A-Z][A-Z0-9_]*$ ]] || continue
    export "$k=$v"
  done < "$f"
}

engine_installed() { [ -x "$wine_loader" ] && [ -x "$wineserver" ]; }

# Environnement Wine commun (préfixe, moteur, journalisation).
wine_env() {
  export WINEPREFIX="$prefix"
  export WINESERVER="$wineserver"
  export WINEDLLPATH="$engine/lib/wine/x86_64-windows:$engine/lib/wine/x86_64-unix:$engine/lib/wine/i386-windows"
  export WINEDEBUG=${WINEDEBUG:--all}
  export WINEMSYNC=${WINEMSYNC:-1}
  # Pas de .NET ni de navigateur HTML pour ces jeux : pas d'invite d'installation
  export WINEDLLOVERRIDES=${WINEDLLOVERRIDES:-"mscoree,mshtml="}
}

# Garde le journal sous 2 Mo (le dernier Mo).
log_cap() {
  local f=$1 s
  [ -f "$f" ] || return 0
  s=$(stat -f %z "$f" 2>/dev/null || echo 0)
  if [ "$s" -gt 2097152 ]; then
    tail -c 1048576 "$f" > "$f.tmp" && mv -f "$f.tmp" "$f"
  fi
}
