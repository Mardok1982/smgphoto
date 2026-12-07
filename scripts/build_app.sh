#!/bin/bash
# Compila SMGPhoto e crea build/SMGPhoto.app (Apple Silicon + Intel).
# Uso: bash scripts/build_app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN_DIR=$(swift build -c release "${ARCHS[@]}" --show-bin-path)

APP=build/SMGPhoto.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/SMGPhoto" "$APP/Contents/MacOS/SMGPhoto"
cp Support/Info.plist "$APP/Contents/Info.plist"

# Icona
ICONSET=build/AppIcon.iconset
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Support/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d Support/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# Firma locale (ad-hoc): necessaria per avviare l'app su Apple Silicon.
codesign --force --deep --sign - "$APP"

(cd build && ditto -c -k --keepParent SMGPhoto.app SMGPhoto-macOS.zip)
echo "Pronto: $APP e build/SMGPhoto-macOS.zip"
