#!/bin/bash
# Builds a Debug copy of Louver into ./build. Usage: Scripts/build.sh [Debug|Release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"
# Use the full Xcode even if xcode-select points at the Command Line Tools.
if ! xcodebuild -version >/dev/null 2>&1 && [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
xcodebuild -project Louver.xcodeproj -scheme Louver -configuration "$CONFIG" \
  -derivedDataPath build/DerivedData build | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" || true
APP="build/DerivedData/Build/Products/$CONFIG/Louver.app"
[ -d "$APP" ] || exit 1

# Re-sign with the stable local certificate (see Scripts/setup_local_signing.sh), so macOS
# keeps Louver's Accessibility permission across rebuilds. Falls back to the ad-hoc signature.
IDENTITY="$(security find-identity -p codesigning 2>/dev/null | awk -F'"' '/"Louver Local Signing"/ { split($0, a, " "); print a[2]; exit }')"
if [ -n "$IDENTITY" ]; then
  # Sign any bundled libraries first: macOS won't load code signed by a different identity.
  find "$APP/Contents" \( -name "*.dylib" -o -name "*.framework" \) -prune -print0 2>/dev/null |
    xargs -0 -I{} codesign --force --options runtime --sign "$IDENTITY" {} 2>&1 | grep -v "replacing existing signature" || true
  codesign --force --options runtime --sign "$IDENTITY" "$APP" 2>&1 | grep -v "replacing existing signature" || true
  codesign --verify --deep --strict "$APP" || { echo "Signature check failed"; exit 1; }
  echo "Signed with Louver Local Signing (permissions survive rebuilds)"
else
  echo "Note: ad-hoc signed. Run Scripts/setup_local_signing.sh so Accessibility survives rebuilds."
fi

# Bump the bundle's timestamp so Finder and the Dock refresh their cached icon.
touch "$APP" && echo "Built: $APP"
