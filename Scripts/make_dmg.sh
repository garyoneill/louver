#!/bin/bash
# Packs Louver in a disk image: build/Louver-<version>.dmg, holding Louver.app and a link to
# Applications, so it installs by dragging one onto the other.
#
#   Scripts/make_dmg.sh                    builds a Release copy (locally signed) and packs it
#   Scripts/make_dmg.sh path/Louver.app    packs that copy (Scripts/release.sh passes the
#                                          signed and notarized one)
set -euo pipefail
cd "$(dirname "$0")/.."

if [ $# -ge 1 ]; then
  APP="$1"
else
  Scripts/build.sh Release
  APP="build/DerivedData/Build/Products/Release/Louver.app"
fi
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="build/Louver-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# ditto keeps the signature and extended attributes exactly as built.
ditto "$APP" "$STAGE/Louver.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "Louver $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null
codesign --verify --deep --strict "$APP"
echo "Made $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' ')), Louver $VERSION"
shasum -a 256 "$DMG"
