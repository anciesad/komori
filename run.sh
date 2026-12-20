#!/bin/zsh
# Собирает Komori.app и запускает его. Повторный запуск перезапускает приложение.
set -e
cd "$(dirname "$0")"
CONFIG=${1:-release}

swift build -c "$CONFIG"
BIN=$(swift build -c "$CONFIG" --show-bin-path)/Komori

# Мост к MediaRemote (грузится системным perl — см. MediaBridge/bridge.m)
clang -dynamiclib -fobjc-arc -framework Foundation -mmacosx-version-min=14.0 \
  MediaBridge/bridge.m -o Komori/Resources/libKomoriMediaBridge.dylib

# Кодер WebP для быстрых действий полки (libwebp статически, из Homebrew; уже собранный — в Resources)
[ -f /opt/homebrew/lib/libwebp.a ] && clang -dynamiclib -O2 -mmacosx-version-min=14.0 -I/opt/homebrew/include \
  WebPBridge/webp.c /opt/homebrew/lib/libwebp.a /opt/homebrew/lib/libsharpyuv.a -o Komori/Resources/libKomoriWebP.dylib 2>/dev/null

# zstd для буфера Figma (имя слоя при копировании)
[ -f /opt/homebrew/lib/libzstd.a ] && clang -dynamiclib -O2 -mmacosx-version-min=14.0 -I/opt/homebrew/include \
  ZstdBridge/zstd.c /opt/homebrew/lib/libzstd.a -o Komori/Resources/libKomoriZstd.dylib 2>/dev/null

# Токены анимаций — из песочницы
[ -f ../shima-sandbox/motion-tokens.json ] && cp ../shima-sandbox/motion-tokens.json Komori/Resources/

APP=build/Komori.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Komori"
cp -R Komori/Resources/ "$APP/Contents/Resources/"
cp Komori/Info.plist "$APP/Contents/Info.plist"
# Подпись постоянным сертификатом разработчика: права (папки, запись экрана) не сбрасываются после каждой сборки.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -n "$IDENTITY" ]; then
  codesign --force --deep -s "$IDENTITY" "$APP" >/dev/null 2>&1 || codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
else
  codesign --force --deep -s - "$APP" >/dev/null 2>&1 || true
fi

pkill -x Komori 2>/dev/null || true
sleep 0.3
open "$APP"
echo "Komori запущена: $APP"
