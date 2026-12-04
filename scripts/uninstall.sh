#!/usr/bin/env bash
# Removes Fyngarin from this Mac: the app, its settings, recordings and privacy permissions.
#   scripts/uninstall.sh       # asks first
#   scripts/uninstall.sh -y    # no prompt
set -euo pipefail

BUNDLE_ID="dev.fyngarin.app"
DEST="/Applications/Fyngarin.app"

if [[ "${1:-}" != "-y" ]]; then
  read -r -p "Remove Fyngarin, its settings, recordings and permissions? [y/N] " answer
  [[ "$answer" =~ ^[Yy]$ ]] || { echo "Cancelled."; exit 0; }
fi

pkill -x Fyngarin 2>/dev/null || true
rm -rf "$DEST"
defaults delete "$BUNDLE_ID" 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/Fyngarin"
tccutil reset Camera "$BUNDLE_ID" >/dev/null 2>&1 || true
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true

echo "Fyngarin removed. If it was a login item, also remove it in System Settings ▸ General ▸ Login Items."
