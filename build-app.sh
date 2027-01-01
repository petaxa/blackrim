#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build -c release
app=dist/Blackrim.app
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Blackrim" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Blackrim</string>
<key>CFBundleIdentifier</key><string>dev.blackrim.viewer</string>
<key>CFBundleName</key><string>Blackrim</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify "$app"
