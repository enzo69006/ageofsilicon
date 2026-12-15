# Age of Silicon — DirectPlay de Microsoft dans le préfixe (sourcé).
#
# Le DirectPlay de Wine ne sait pas créer de partie TCP/IP (dpwsockx :
# « session creation is not yet supported ») et son lancement par lobby
# n'initialise pas la connexion. Comme winetricks (verbe directplay), on prend
# les DLL de Microsoft dans dxnt.cab du redistribuable DirectX de février 2010
# (celui de juin 2010 n'a pas de dxnt.cab). Le lien Microsoft d'origine ne
# répond plus : copie de web.archive.org, puis miroir repris de winetricks.

dx_name=directx_feb2010_redist.exe
dx_urls="https://web.archive.org/web/20100205000000id_/https://download.microsoft.com/download/E/E/1/EE17FF74-6C45-4575-9CF4-7FC2597ACD18/directx_feb2010_redist.exe
https://files.holarse-linuxgaming.de/mirrors/microsoft/directx_feb2010_redist.exe"
dx_sha=f6d191e89a963d7cca34f169d30f49eab99c1ed3bb92da73ec43617caaa1e93f
dp_files="dplaysvr.exe dplayx.dll dpmodemx.dll dpnet.dll dpnhpast.dll dpnhupnp.dll dpnsvr.exe dpwsockx.dll"
dp_marker() { printf '%s/.aos-directplay' "$prefix"; }

directplay_installed() { [ -f "$(dp_marker)" ]; }

# Dossier des DLL 32 bits du préfixe (syswow64 dans un préfixe 64 bits).
dp_sysdir() {
  if [ -d "$prefix/drive_c/windows/syswow64" ]; then
    printf '%s/drive_c/windows/syswow64' "$prefix"
  else
    printf '%s/drive_c/windows/system32' "$prefix"
  fi
}

install_directplay() {
  local cache="$home/cache/$dx_name" tmp sysdir f src url
  if [ ! -f "$cache" ] || [ "$(sha "$cache")" != "$dx_sha" ]; then
    step "Téléchargement de DirectPlay (redistribuable DirectX de Microsoft, février 2010)"
    for url in $dx_urls; do
      rm -f "$cache.part"
      curl -fL --retry 3 -o "$cache.part" "$url" && [ "$(sha "$cache.part")" = "$dx_sha" ] && break
      printf 'note : %s indisponible ou différent, essai suivant\n' "$url"
      rm -f "$cache.part"
    done
    [ -f "$cache.part" ] || die "téléchargement du redistribuable DirectX impossible"
    mv -f "$cache.part" "$cache"
  fi

  step "Installation de DirectPlay dans le préfixe"
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/aos-dx.XXXXXX")
  # bsdtar (celui de macOS) lit les archives CAB, y compris l'exécutable autoextractible
  (cd "$tmp" && tar -xf "$cache" dxnt.cab 2>/dev/null) || true
  if [ ! -f "$tmp/dxnt.cab" ]; then
    # repli : l'exécutable s'extrait lui-même sous Wine
    "$wine_loader" "$cache" /Q "/T:$("$wine_loader" winepath -w "$tmp" 2>/dev/null)" > /dev/null 2>&1
    "$wineserver" -w 2>/dev/null
  fi
  [ -f "$tmp/dxnt.cab" ] || { rm -rf "$tmp"; die "dxnt.cab introuvable dans le redistribuable DirectX"; }
  mkdir -p "$tmp/x"
  (cd "$tmp/x" && tar -xf "$tmp/dxnt.cab") || { rm -rf "$tmp"; die "extraction de dxnt.cab impossible"; }

  sysdir=$(dp_sysdir)
  for f in $dp_files; do
    src=$(find "$tmp/x" -maxdepth 1 -iname "$f" | head -1)
    [ -n "$src" ] || { rm -rf "$tmp"; die "$f absent de dxnt.cab"; }
    cp -f "$src" "$sysdir/$f"
  done
  rm -rf "$tmp"

  local dll
  for dll in dplaysvr.exe dplayx dpmodemx dpnet dpnhpast dpnhupnp dpnsvr.exe dpwsockx; do
    "$wine_loader" reg add 'HKCU\Software\Wine\DllOverrides' /v "$dll" /d native /f > /dev/null 2>&1
  done
  local regsvr32="C:\\windows\\system32\\regsvr32.exe"
  [ -d "$prefix/drive_c/windows/syswow64" ] && regsvr32="C:\\windows\\syswow64\\regsvr32.exe"
  for dll in dplayx.dll dpnet.dll dpnhpast.dll dpnhupnp.dll; do
    "$wine_loader" "$regsvr32" /s "$dll" > /dev/null 2>&1
  done
  "$wineserver" -w 2>/dev/null
  date '+%Y-%m-%d' > "$(dp_marker)"
  step "DirectPlay installé"
}

# Fournisseur DirectPlay « relais » (engine/tools/aosrelay) : le trafic du jeu
# passe par le relais du serveur soloQ, sans port à ouvrir chez les joueurs.
relay_sp_guid="{5A0E0E11-7C1F-4B47-9C2A-0A0E5111C0FF}"

install_relay_sp() {  # install_relay_sp <aosrelay.dll>
  local dll=$1 sysdir key
  [ -f "$dll" ] || die "aosrelay.dll absent du kit (engine/make-kit.sh, il faut mingw-w64)"
  sysdir=$(dp_sysdir)
  cmp -s "$dll" "$sysdir/aosrelay.dll" || cp -f "$dll" "$sysdir/aosrelay.dll"
  grep -q "$relay_sp_guid" "$prefix/system.reg" 2>/dev/null && return 0
  key='HKLM\Software\Microsoft\DirectPlay\Service Providers\Age of Silicon Relay'
  "$wine_loader" reg add "$key" /v Guid /d "$relay_sp_guid" /f /reg:32 > /dev/null 2>&1
  "$wine_loader" reg add "$key" /v Path /d aosrelay.dll /f /reg:32 > /dev/null 2>&1
  "$wine_loader" reg add "$key" /v dwReserved1 /t REG_DWORD /d 0 /f /reg:32 > /dev/null 2>&1
  "$wine_loader" reg add "$key" /v dwReserved2 /t REG_DWORD /d 0 /f /reg:32 > /dev/null 2>&1
  "$wineserver" -w 2>/dev/null
}
