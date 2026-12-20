#!/bin/zsh
# Builds Komori.app and runs it. Running it again restarts the app.
set -e
cd "$(dirname "$0")"
CONFIG=${1:-release}

swift build -c "$CONFIG"
BIN=$(swift build -c "$CONFIG" --show-bin-path)/Komori

# Bridge to MediaRemote (loaded by the system perl, see MediaBridge/bridge.m)
clang -dynamiclib -fobjc-arc -framework Foundation -mmacosx-version-min=14.0 \
  MediaBridge/bridge.m -o Komori/Resources/libKomoriMediaBridge.dylib

# WebP encoder for the shelf's quick actions (libwebp static, from Homebrew; a prebuilt one is in Resources)
[ -f /opt/homebrew/lib/libwebp.a ] && clang -dynamiclib -O2 -mmacosx-version-min=14.0 -I/opt/homebrew/include \
  WebPBridge/webp.c /opt/homebrew/lib/libwebp.a /opt/homebrew/lib/libsharpyuv.a -o Komori/Resources/libKomoriWebP.dylib 2>/dev/null

# zstd for the Figma clipboard (layer name when copying)
[ -f /opt/homebrew/lib/libzstd.a ] && clang -dynamiclib -O2 -mmacosx-version-min=14.0 -I/opt/homebrew/include \
  ZstdBridge/zstd.c /opt/homebrew/lib/libzstd.a -o Komori/Resources/libKomoriZstd.dylib 2>/dev/null

# Animation tokens, from the sandbox
[ ../shima-sandbox/motion-tokens.json -nt Komori/Resources/motion-tokens.json ] && cp ../shima-sandbox/motion-tokens.json Komori/Resources/

APP=build/Komori.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Komori"
cp -R Komori/Resources/ "$APP/Contents/Resources/"
cp Komori/Info.plist "$APP/Contents/Info.plist"
# Signing with a persistent developer certificate: permissions (folders, screen recording) don't reset after every build.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -n "$IDENTITY" ]; then
  codesign --force --deep -s "$IDENTITY" "$APP" >/dev/null 2>&1 || codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
else
  codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
fi

pkill -x Komori 2>/dev/null || true
sleep 0.3
open "$APP"
echo "Komori is running: $APP"
