#!/bin/sh
set -eu
cd "$(dirname "$0")"
fail() { echo "$*" >&2; exit 1; }

case "${1:-}" in
  --dmg) dmg=true; set -- --arch arm64 ;;
  "") dmg=false; set -- ;;
  *) fail "Usage: $0 [--dmg]" ;;
esac

grep -Exq '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*) [1-9][0-9]*' VERSION ||
  fail "VERSION は「0.1.2 3」の形式で指定してください"
read -r version build < VERSION
[ "$(cat VERSION)" = "$version $build" ] || fail "VERSION は 1 行で指定してください"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
root=$PWD
revision=development
if "$dmg"; then
  status=$(git status --porcelain --untracked-files=normal)
  [ -z "$status" ] || fail "未コミットの変更があります。配布前にコミットしてください。"
  revision=$(git rev-parse HEAD)
  tag="v$version"
  previous=$(git tag --list 'v[0-9]*' --sort=-version:refname | head -1)
  if [ -n "$previous" ]; then
    latest=$(printf '%s\n' "$previous" "$tag" | sort -V | tail -1)
    [ "$tag" != "$previous" ] && [ "$latest" = "$tag" ] || fail "$previous より新しい版を指定してください"
    old=$(git show "$previous:VERSION")
    [ "$build" -gt "${old##* }" ] || fail "ビルド番号を増やしてください"
  fi
  grep -Fxq "## ${version}（ビルド ${build}）" CHANGELOG.md || fail "CHANGELOG.md に今回の変更を記載してください"
  name="Blackrim-$version-build$build-arm64.dmg"
  [ ! -e "dist/$name" ] || fail "dist/$name は既に存在します"
  # Build exactly the tracked source at this revision, isolated from local caches and edits.
  mkdir "$tmp/source"
  git archive -o "$tmp/source.tar" "$revision"
  tar -xf "$tmp/source.tar" -C "$tmp/source"
  cd "$tmp/source"
  swift test
fi
swift build -c release "$@"
app="$tmp/image/Blackrim.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$root/dist"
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
<key>BlackrimRevision</key><string>$revision</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
cd "$root"
ditto "$app" dist/Blackrim.app

if "$dmg"; then
  test "$(lipo -archs "$app/Contents/MacOS/Blackrim")" = arm64
  ln -s /Applications "$tmp/image/Applications"
  hdiutil create -volname Blackrim -srcfolder "$tmp/image" -fs HFS+ -format UDZO "$tmp/Blackrim.dmg"
  hdiutil verify "$tmp/Blackrim.dmg"
  mv "$tmp/Blackrim.dmg" "$tmp/$name"
  checksum=$(cd "$tmp" && shasum -a 256 "$name")
  git tag -a "$tag" "$revision" -m "Blackrim $version (build $build)" -m "$checksum"
  mv "$tmp/$name" "dist/$name"
  printf '%s\n' "$checksum" > "dist/$name.sha256"
  echo "Created dist/$name ($tag, $revision)"
fi
