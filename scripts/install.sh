#!/usr/bin/env bash
# Builds Fyngarin and installs it to /Applications as a normal Mac app, then launches it.
# Re-run any time to update the installed copy.
#   scripts/install.sh            # build, install, launch
#   scripts/install.sh --no-open  # build and install only
set -euo pipefail
cd "$(dirname "$0")/.."

DEST="/Applications/Fyngarin.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if ! security find-identity -p codesigning 2>/dev/null | grep -q '"Fyngarin Dev"'; then
  echo "Note: no 'Fyngarin Dev' signing identity. macOS will ask for Camera/Accessibility again after each update."
  echo "      Run scripts/make-dev-cert.sh once to keep permissions across updates."
fi

scripts/bundle.sh

if pgrep -x Fyngarin >/dev/null; then
  echo "Quitting the running Fyngarin…"
  pkill -x Fyngarin || true
  for _ in {1..20}; do pgrep -x Fyngarin >/dev/null || break; sleep 0.2; done
fi

echo "Installing to $DEST"
rm -rf "$DEST"
ditto build/Fyngarin.app "$DEST"
"$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
codesign --verify --deep --strict "$DEST" && echo "Signature OK"

if [[ "${1:-}" != "--no-open" ]]; then
  open "$DEST"
  echo "Fyngarin is running — look for the ✋ icon in the menu bar."
fi
