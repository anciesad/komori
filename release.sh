#!/bin/zsh
# Builds a release of Komori: Developer ID signature with the hardened runtime, a DMG, notarization,
# and the Sparkle appcast. Publishes nothing: the files end up in build/release/ for a GitHub release.
#
# One-time setup on the release Mac (see docs/RELEASING.md):
#   - a "Developer ID Application" certificate in the keychain
#   - a notarytool profile:  xcrun notarytool store-credentials komori-notary --apple-id <id> --team-id <team>
#   - a Sparkle key:         .build/artifacts/sparkle/Sparkle/bin/generate_keys --account komori
#   - python3, for dmgbuild (installed into build/dmgbuild-venv on first run)
#
# ./release.sh                 full release
# ./release.sh --no-notarize   signed DMG only, to test locally
set -e
cd "$(dirname "$0")"
NOTARIZE=1; [ "$1" = "--no-notarize" ] && NOTARIZE=0
PROFILE=${KOMORI_NOTARY_PROFILE:-komori-notary}
SPARKLE_ACCOUNT=${KOMORI_SPARKLE_ACCOUNT:-komori}
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
REPO=https://github.com/anciesad/komori

ID=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
[ -n "$ID" ] || { echo "No Developer ID Application certificate in the keychain."; exit 1; }

./scripts/bundle.sh release
APP=build/Komori.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
echo "Komori $VERSION, signing as: $ID"

# The Sparkle public key goes into the bundle only here, so local builds never offer updates.
PUB=$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p 2>/dev/null) || PUB=""  # it prints errors to stdout
if [ -n "$PUB" ]; then
  /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $PUB" "$APP/Contents/Info.plist"
elif [ $NOTARIZE = 1 ]; then
  echo "No Sparkle key '$SPARKLE_ACCOUNT' in the keychain. Run: $SPARKLE_BIN/generate_keys --account $SPARKLE_ACCOUNT"; exit 1
else
  echo "No Sparkle key yet: this test build has updates off."
fi

# Sign from the inside out, never with --deep.
sign() { codesign --force --timestamp --options runtime -s "$ID" "$@"; }
for lib in "$APP"/Contents/Resources/*.dylib; do sign "$lib"; done
SP="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$SP/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SP/XPCServices/Downloader.xpc"
sign "$SP/Autoupdate"
sign "$SP/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign --entitlements Komori/Komori.entitlements "$APP"
codesign --verify --deep --strict --verbose=1 "$APP"

OUT=build/release
rm -rf "$OUT"; mkdir -p "$OUT"
DMG="$OUT/Komori-$VERSION.dmg"
# The installer window (background, icon positions) is laid out by dmgbuild, kept in its own venv under build/.
VENV=build/dmgbuild-venv
[ -x "$VENV/bin/dmgbuild" ] || { python3 -m venv "$VENV" && "$VENV/bin/pip" -q install "dmgbuild>=1.6"; }
"$VENV/bin/dmgbuild" -s scripts/dmg/settings.py -D app="$APP" "Komori $VERSION" "$DMG"
codesign --force --timestamp -s "$ID" "$DMG"

if [ $NOTARIZE = 0 ]; then
  echo "Signed, not notarized: $DMG"
  exit 0
fi

xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl -a -t open --context context:primary-signature -v "$DMG"

# Appcast for Sparkle, signed with the private key from the keychain. Release notes come from
# docs/release-notes/<version>.md when it exists.
NOTES=docs/release-notes/$VERSION.md
[ -f "$NOTES" ] && cp "$NOTES" "$OUT/Komori-$VERSION.md"
"$SPARKLE_BIN/generate_appcast" --account "$SPARKLE_ACCOUNT" --embed-release-notes \
  --download-url-prefix "$REPO/releases/download/v$VERSION/" --link "$REPO" -o "$OUT/appcast.xml" "$OUT"
rm -f "$OUT/Komori-$VERSION.md"

echo
echo "Ready in $OUT:"
ls -1 "$OUT"
echo "Attach both files to a GitHub release tagged v$VERSION."
