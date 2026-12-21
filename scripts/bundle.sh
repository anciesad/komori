#!/bin/zsh
# Builds Komori and assembles build/Komori.app, unsigned. Used by run.sh and release.sh.
set -e
cd "$(dirname "$0")/.."
CONFIG=${1:-release}

swift build -c "$CONFIG"
BINDIR=$(swift build -c "$CONFIG" --show-bin-path)

# Bridge to MediaRemote (loaded by the system perl, see MediaBridge/bridge.m)
clang -dynamiclib -fobjc-arc -framework Foundation -mmacosx-version-min=14.0 \
  MediaBridge/bridge.m -o Komori/Resources/libKomoriMediaBridge.dylib

# WebP encoder for the shelf's quick actions (libwebp static, from Homebrew; a prebuilt one is in Resources)
[ -f /opt/homebrew/lib/libwebp.a ] && clang -dynamiclib -O2 -mmacosx-version-min=14.0 -I/opt/homebrew/include \
  WebPBridge/webp.c /opt/homebrew/lib/libwebp.a /opt/homebrew/lib/libsharpyuv.a -o Komori/Resources/libKomoriWebP.dylib 2>/dev/null

# zstd for the Figma clipboard (layer name when copying)
[ -f /opt/homebrew/lib/libzstd.a ] && clang -dynamiclib -O2 -mmacosx-version-min=14.0 -I/opt/homebrew/include \
  ZstdBridge/zstd.c /opt/homebrew/lib/libzstd.a -o Komori/Resources/libKomoriZstd.dylib 2>/dev/null

# Maintainer only: motion tokens tuned in a local design sandbox next to the repo, if it exists and is newer.
[ ../shima-sandbox/motion-tokens.json -nt Komori/Resources/motion-tokens.json ] && cp ../shima-sandbox/motion-tokens.json Komori/Resources/

APP=build/Komori.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BINDIR/Komori" "$APP/Contents/MacOS/Komori"
cp -R Komori/Resources/ "$APP/Contents/Resources/"
cp Komori/Info.plist "$APP/Contents/Info.plist"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
# Sparkle (in-app updates), found by the binary through @executable_path/../Frameworks
ditto "$BINDIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
