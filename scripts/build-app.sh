#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/Krono.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_PATH="$ROOT_DIR/Resources/AppIcon.icns"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [ ! -f "$ICON_PATH" ]; then
  echo "Generating AppIcon.icns..."
  swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICON_PATH"
fi
cp "$ICON_PATH" "$RESOURCES_DIR/AppIcon.icns"

TMP_BUILD="$(mktemp -d)"
trap 'rm -rf "$TMP_BUILD"' EXIT

shopt -s nullglob
CORE_FILES=("$ROOT_DIR/Sources/KronoCore"/*.swift)
APP_FILES=("$ROOT_DIR/Sources/Krono"/*.swift)
shopt -u nullglob

echo "Compiling KronoCore module ($TARGET)..."
swiftc -swift-version 6 -O -whole-module-optimization \
  -target "$TARGET" \
  -module-name KronoCore \
  -emit-module \
  -emit-module-path "$TMP_BUILD/KronoCore.swiftmodule" \
  -emit-object \
  -o "$TMP_BUILD/KronoCore.o" \
  "${CORE_FILES[@]}"

echo "Compiling Krono app ($TARGET)..."
swiftc -swift-version 6 -O -whole-module-optimization \
  -target "$TARGET" \
  -I "$TMP_BUILD" \
  "$TMP_BUILD/KronoCore.o" \
  "${APP_FILES[@]}" \
  -lsqlite3 \
  -framework IOKit \
  -framework AppKit \
  -framework SwiftUI \
  -framework Charts \
  -framework ServiceManagement \
  -o "$MACOS_DIR/Krono"

strip -x "$MACOS_DIR/Krono"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>Krono</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.krono</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Krono</string>
    <key>CFBundleDisplayName</key>
    <string>Krono</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.3.0</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Built: $APP_DIR"
du -sh "$APP_DIR"
ls -lh "$MACOS_DIR/Krono"

if [ "${1:-}" = "--install" ]; then
  rm -rf "/Applications/Krono.app"
  cp -R "$APP_DIR" "/Applications/Krono.app"
  codesign --force --deep --sign - "/Applications/Krono.app" >/dev/null 2>&1 || true
  touch "/Applications/Krono.app"
  echo "Installed: /Applications/Krono.app"
  du -sh "/Applications/Krono.app"
fi
