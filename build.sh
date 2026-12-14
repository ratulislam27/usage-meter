#!/bin/bash
# Builds "Usage Meter.app" (Apple Silicon + Intel) and the DMG into ./dist
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.1"
APP="dist/Usage Meter.app"
DMG="dist/UsageMeter-$VERSION.dmg"

rm -rf build dist
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" -o "build/UsageMeter-$arch" Sources/*.swift
done
lipo -create build/UsageMeter-arm64 build/UsageMeter-x86_64 -output "$APP/Contents/MacOS/UsageMeter"

swift make-icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

swift make-logos.swift "$APP/Contents/Resources"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Usage Meter</string>
    <key>CFBundleDisplayName</key><string>Usage Meter</string>
    <key>CFBundleIdentifier</key><string>local.usagemeter</string>
    <key>CFBundleExecutable</key><string>UsageMeter</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"

mkdir -p build/dmg
cp -R "$APP" build/dmg/
"$APP/Contents/MacOS/UsageMeter" --render-guide "build/dmg/Start Here.pdf"
cp "build/dmg/Start Here.pdf" dist/
ln -s /Applications build/dmg/Applications
hdiutil create -volname "Usage Meter" -srcfolder build/dmg -ov -format UDZO "$DMG" >/dev/null

echo "Built $DMG"

# Spare copies of the app show up beside the installed one, so leave none behind.
# (KEEP_APP=1 keeps dist/Usage Meter.app for local testing.)
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for copy in "$PWD/build/dmg/Usage Meter.app" "$PWD/dist/Usage Meter.app"; do
    if [ -n "${KEEP_APP:-}" ] && [ "$copy" = "$PWD/dist/Usage Meter.app" ]; then continue; fi
    "$LSREGISTER" -u "$copy" >/dev/null 2>&1 || true
    rm -rf "$copy"
done
rm -rf build
