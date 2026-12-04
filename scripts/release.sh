#!/usr/bin/env bash
# Builds a distributable Fyngarin DMG.
#   scripts/release.sh 0.3.0
#
# Signing / notarization come from the environment (all optional — without them you get an
# ad-hoc or "Fyngarin Dev" build that Gatekeeper will warn about):
#   DEVELOPER_ID      "Developer ID Application: Your Name (TEAMID)"
#   TEAM_ID           Apple team ID
#   NOTARY_PROFILE    a keychain profile made with: xcrun notarytool store-credentials NOTARY_PROFILE ...
#   APPCAST_URL       https URL where appcast.xml will live (enables Sparkle updates)
#   SPARKLE_PUBLIC_KEY  EdDSA public key from Sparkle's generate_keys
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: scripts/release.sh VERSION}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
DIST="dist"
ARCHIVE="$DIST/Fyngarin.xcarchive"
APP="$DIST/Fyngarin.app"
DMG="$DIST/Fyngarin-$VERSION.dmg"

if [[ -n "${DEVELOPER_ID:-}" ]]; then
  SIGN="$DEVELOPER_ID"
elif security find-identity -p codesigning 2>/dev/null | grep -q '"Fyngarin Dev"'; then
  SIGN="Fyngarin Dev"
else
  SIGN="-"
fi
if [[ -n "${DEVELOPER_ID:-}" ]]; then
  ENTITLEMENTS="App/Fyngarin.entitlements"   # strict: Team IDs match, so library validation stays on
else
  ENTITLEMENTS="App/Fyngarin-Local.entitlements"
fi
echo "==> Fyngarin $VERSION ($BUILD_NUMBER), signing with: $SIGN ($ENTITLEMENTS)"

rm -rf "$DIST"
mkdir -p "$DIST"
xcodegen generate --quiet

echo "==> Tests"
swift test --parallel 2>&1 | tail -3

echo "==> Archive"
xcodebuild -project Fyngarin.xcodeproj -scheme Fyngarin -configuration Release -archivePath "$ARCHIVE" \
  -derivedDataPath .build/release archive -quiet \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGN_IDENTITY="$SIGN" DEVELOPMENT_TEAM="${TEAM_ID:-}" OTHER_CODE_SIGN_FLAGS="--timestamp" \
  CODE_SIGN_ENTITLEMENTS="$ENTITLEMENTS" \
  FYNGARIN_APPCAST_URL="${APPCAST_URL:-}" FYNGARIN_SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-}"
ditto "$ARCHIVE/Products/Applications/Fyngarin.app" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
"$APP/Contents/MacOS/Fyngarin" --selftest | tail -1

notarize() {
  local target="$1"
  if [[ -z "${NOTARY_PROFILE:-}" || "$SIGN" == "-" || "$SIGN" == "Fyngarin Dev" ]]; then
    echo "    (skipping notarization: needs DEVELOPER_ID and NOTARY_PROFILE)"
    return 0
  fi
  local upload="$target"
  if [[ -d "$target" ]]; then
    upload="$DIST/notarize.zip"
    ditto -c -k --keepParent "$target" "$upload"
  fi
  xcrun notarytool submit "$upload" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$target"
}

echo "==> Notarize app"
notarize "$APP"

echo "==> DMG"
STAGE="$DIST/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Fyngarin.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Fyngarin $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
[[ "$SIGN" != "-" ]] && codesign --force --sign "$SIGN" --timestamp "$DMG"

echo "==> Notarize DMG"
notarize "$DMG"

if [[ -n "${DEVELOPER_ID:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
  spctl --assess --type open --context context:primary-signature -v "$DMG" || true
fi
shasum -a 256 "$DMG" | tee "$DMG.sha256"
echo "==> Done: $DMG"
