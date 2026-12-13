# Age of Silicon — DirectPlay de Microsoft dans le préfixe (sourcé).
#
# Le DirectPlay de Wine ne sait pas créer de partie TCP/IP (dpwsockx :
# « session creation is not yet supported ») et son lancement par lobby
# n'initialise pas la connexion. Comme winetricks (verbe directplay), on prend
# les DLL de Microsoft dans le redistribuable DirectX de juin 2010.

dx_url="https://download.microsoft.com/download/8/4/A/84A35BF1-DAFE-4AE8-82AF-AD2AE20B6B14/directx_Jun2010_redist.exe"
dx_sha=053f76dcbb28802e23341b6a787e3b0791c0fa5c8d4d011b1044172dbf89c73b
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
  local cache="$home/cache/directx_Jun2010_redist.exe" tmp sysdir f src
  if [ ! -f "$cache" ] || [ "$(sha "$cache")" != "$dx_sha" ]; then
    step "Téléchargement de DirectPlay (redistribuable DirectX de Microsoft, 95 Mo)"
    curl -fL --retry 3 -o "$cache.part" "$dx_url" || die "téléchargement du redistribuable DirectX impossible"
    [ "$(sha "$cache.part")" = "$dx_sha" ] || { rm -f "$cache.part"; die "redistribuable DirectX corrompu (empreinte inattendue)"; }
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
