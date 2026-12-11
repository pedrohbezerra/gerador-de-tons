#!/bin/zsh
# Compila o Gerador de tons e empacota em build/Gerador de tons.app
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Gerador de tons.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Binário universal (Apple Silicon + Intel)
for arch in arm64 x86_64; do
  xcrun swiftc -O -parse-as-library -swift-version 5 \
    -target $arch-apple-macos14.0 \
    Sources/main.swift -o build/GeradorDeTons-$arch
done
lipo -create build/GeradorDeTons-arm64 build/GeradorDeTons-x86_64 -output "$APP/Contents/MacOS/GeradorDeTons"
rm build/GeradorDeTons-*

# Ícone
xcrun swift -swift-version 5 Tools/make_icon.swift build/icon.png
mkdir build/AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset build/icon.png

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Gerador de tons</string>
  <key>CFBundleDisplayName</key><string>Gerador de tons</string>
  <key>CFBundleIdentifier</key><string>local.geradordetons</string>
  <key>CFBundleExecutable</key><string>GeradorDeTons</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF

codesign --force --deep --sign - "$APP"
echo "OK: $APP"
