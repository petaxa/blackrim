#!/bin/sh
set -eu
cd "$(dirname "$0")"
version=0.1.1
build=2
case "${1:-}" in
  --dmg) dmg=true; set -- --arch arm64 ;;
  "") dmg=false; set -- ;;
  *) echo "Usage: $0 [--dmg]" >&2; exit 1 ;;
esac
swift build -c release "$@"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/image/Blackrim.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist
icons="$tmp/Blackrim.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Assets/Blackrim.png --out "$icons/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" Assets/Blackrim.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Blackrim.icns"
cp "$(swift build -c release "$@" --show-bin-path)/Blackrim" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Blackrim</string>
<key>CFBundleIconFile</key><string>Blackrim.icns</string>
<key>CFBundleIdentifier</key><string>dev.blackrim.viewer</string>
<key>CFBundleName</key><string>Blackrim</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$build</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto "$app" dist/Blackrim.app

if "$dmg"; then
  test "$(lipo -archs "$app/Contents/MacOS/Blackrim")" = arm64
  ln -s /Applications "$tmp/image/Applications"
  output="dist/Blackrim-$version-build$build-arm64.dmg"
  hdiutil create -volname Blackrim -srcfolder "$tmp/image" -fs HFS+ -format UDZO "$tmp/Blackrim.dmg"
  hdiutil verify "$tmp/Blackrim.dmg"
  mv "$tmp/Blackrim.dmg" "$output"
  echo "Created $output"
fi
