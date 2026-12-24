#!/bin/bash
set -euo pipefail
out="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
mkdir -p "$out" "$TARGET_TEMP_DIR/TileProducts"
export CLANG_MODULE_CACHE_PATH="$TARGET_TEMP_DIR/TileProducts/Modules"
bins=()
for arch in $ARCHS; do
  bin="$TARGET_TEMP_DIR/TileProducts/WindowTile-$arch"
  xcrun swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -O -sdk "$SDKROOT" -target "$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET" "$SRCROOT/DockTile/main.swift" -o "$bin"
  bins+=("$bin")
done
xcrun lipo -create "${bins[@]}" -output "$TARGET_TEMP_DIR/TileProducts/WindowTile"
names=(Blue Orange Purple Green Pink Teal)
shapes=('●' '◆' '■' '▲' '+' '−')
for i in 0 1 2 3 4 5; do
  app="$TARGET_TEMP_DIR/TileProducts/WinManTile$i.app"
  mkdir -p "$app/Contents/MacOS"
  cp "$TARGET_TEMP_DIR/TileProducts/WindowTile" "$app/Contents/MacOS/WindowTile"
  cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.winman.tile.$i</string>
<key>CFBundleName</key><string>WinMan ${shapes[$i]}</string>
<key>CFBundleDisplayName</key><string>WinMan ${shapes[$i]}</string>
<key>CFBundleExecutable</key><string>WindowTile</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>LSBackgroundOnly</key><false/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
  codesign --force --options runtime --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$app"
  dest="$out/WinMan ${names[$i]}.app/Contents"
  mkdir -p "$dest/MacOS" "$dest/_CodeSignature"
  for part in Info.plist MacOS/WindowTile _CodeSignature/CodeResources; do
    cp "$app/Contents/$part" "$dest/$part"
  done
done
