#!/bin/zsh
# Builds Komori.app and runs it. Running it again restarts the app.
# For a signed, notarized release build use ./release.sh instead.
set -e
cd "$(dirname "$0")"
./scripts/bundle.sh "${1:-release}"

APP=build/Komori.app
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
