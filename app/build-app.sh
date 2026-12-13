#!/bin/bash
set -euo pipefail
app_dir=$(cd -- "$(dirname -- "$0")" && pwd)
root=$(cd -- "$app_dir/.." && pwd)
version=$(cat "$app_dir/VERSION")
app="$root/dist/Age of Silicon.app"
build="$root/.build/app"
step() { printf '==> %s\n' "$*"; }

step "Compilation de l'app"
swift build -c release -Xswiftc -file-prefix-map -Xswiftc "$root=." \
  --package-path "$app_dir" --scratch-path "$build/swift" > /dev/null
bin=$(swift build -c release --package-path "$app_dir" --scratch-path "$build/swift" --show-bin-path)/AgeOfSilicon

step "Assemblage de $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/AgeOfSilicon"
strip -S "$app/Contents/MacOS/AgeOfSilicon"

step "Kit du moteur"
"$root/engine/make-kit.sh" "$app/Contents/Resources/kit"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Age of Silicon</string>
  <key>CFBundleDisplayName</key><string>Age of Silicon</string>
  <key>CFBundleIdentifier</key><string>io.github.ageofsilicon</string>
  <key>CFBundleExecutable</key><string>AgeOfSilicon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.strategy-games</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
find "$app" -name '.DS_Store' -delete
xattr -cr "$app"
codesign -fs "${AOS_SIGN_IDENTITY:--}" --deep "$app" 2>/dev/null
# Signature ad hoc : macOS lie les autorisations (accès au Bureau, etc.) à
# l'exigence désignée ; par défaut c'est l'empreinte du build, et chaque build
# redemandait. On la remplace par l'identifiant de l'app (repris de Siliconium).
if [ -z "${AOS_SIGN_IDENTITY:-}" ]; then
  codesign -fs - -r='designated => identifier "io.github.ageofsilicon"' "$app" 2>/dev/null
fi
step "Construit : $app ($(du -sh "$app" | cut -f1))"
