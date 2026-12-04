#!/usr/bin/env bash
# Builds Fyngarin.app with Xcode into ./build and signs it.
#   scripts/bundle.sh            # Release build
#   scripts/bundle.sh --run      # build, then (re)launch
#   CONFIG=Debug scripts/bundle.sh
#
# Signing: uses the "Fyngarin Dev" identity if present (run scripts/make-dev-cert.sh once).
# With ad-hoc signing macOS forgets the Camera/Accessibility grants on every rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-Release}"
IDENTITY="${FYNGARIN_SIGN_IDENTITY:-Fyngarin Dev}"
DERIVED=".build/xcode"
APP="build/Fyngarin.app"

if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  SIGN="$IDENTITY"
else
  SIGN="-"
  echo "Ad-hoc signing. Run scripts/make-dev-cert.sh once so Camera/Accessibility grants survive rebuilds."
fi

command -v xcodegen >/dev/null || { echo "xcodegen not found: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

xcodebuild -project Fyngarin.xcodeproj -scheme Fyngarin -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED" CODE_SIGN_IDENTITY="$SIGN" build -quiet

rm -rf "$APP"
mkdir -p build
ditto "$DERIVED/Build/Products/$CONFIG/Fyngarin.app" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP ($CONFIG, signed: $SIGN)"

if [[ "${1:-}" == "--run" ]]; then
  pkill -x Fyngarin 2>/dev/null || true
  sleep 0.5
  open "$APP"
fi
