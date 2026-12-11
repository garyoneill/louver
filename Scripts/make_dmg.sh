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
VOLUME="Louver"
# An earlier Louver disk image left open (from trying the last one) is ejected; anything else
# with that name is left alone.
if [ -d "/Volumes/$VOLUME" ]; then
  if diskutil info "/Volumes/$VOLUME" 2>/dev/null | grep -q "Protocol: *Disk Image"; then
    hdiutil detach "/Volumes/$VOLUME" >/dev/null 2>&1 || hdiutil detach -force "/Volumes/$VOLUME" >/dev/null
  else
    echo "✗ Eject the disk named $VOLUME first."; exit 1
  fi
fi
WORK="$(mktemp -d)"
trap 'hdiutil detach "/Volumes/$VOLUME" >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT

# What goes on the disk: Louver, a link to Applications, the window's background picture
# (1x and 2x in one TIFF). Louver's icon goes on the disk itself after the layout (below).
STAGE="$WORK/stage"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/Louver.app"          # keeps the signature and Apple's stapled ticket
ln -s /Applications "$STAGE/Applications"
swift Scripts/DMGBackground/main.swift "$WORK/art" >/dev/null
tiffutil -cathidpicheck "$WORK/art/background.png" "$WORK/art/background@2x.png" -out "$STAGE/.background/background.tiff" 2>/dev/null

# A writable image first, so the Finder can lay out its window; then the compressed one.
hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg" >/dev/null
hdiutil attach -readwrite -noverify -noautoopen "$WORK/rw.dmg" >/dev/null

# The window: 660 × 420, no toolbar, 128-point icons, Louver on the left and Applications on
# the right, as Scripts/DMGBackground draws the arrow between them.
if ! osascript -e 'tell application "Finder" to get name of startup disk' >/dev/null 2>&1; then
  echo "✗ This needs permission to control the Finder: System Settings › Privacy & Security › Automation."
  exit 1
fi
# Where the window opens: the Finder keeps one fixed position on the screen, so it's centred on
# a screen the size of this Mac's (1512 × 982 on a 14-inch MacBook Pro, the most common size).
# Size: 660 × 420 of content plus the 28-point title bar.
read -r SW SH <<< "$(osascript -e 'tell application "Finder" to get bounds of window of desktop' 2>/dev/null | awk -F', ' '{print $3, $4}')"
SW=${SW:-1512}; SH=${SH:-982}
WIN_W=660; WIN_H=448
LEFT=$(( (SW - WIN_W) / 2 )); TOP=$(( (SH - WIN_H) / 2 ))
RIGHT=$(( LEFT + WIN_W )); BOTTOM=$(( TOP + WIN_H ))
osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLUME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {$LEFT, $TOP, $RIGHT, $BOTTOM}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 128
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "Louver.app" of container window to {167, 210}
    set position of item "Applications" of container window to {487, 210}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
# Louver's icon on the disk itself. NSWorkspace writes .VolumeIcon.icns and sets the flag the
# Finder looks for (copying the file and SetFile alone don't survive the Finder's own writes).
cat > "$WORK/seticon.swift" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
guard let icon = NSImage(contentsOfFile: args[1]),
      NSWorkspace.shared.setIcon(icon, forFile: args[2], options: []) else { exit(1) }
SWIFT
swift "$WORK/seticon.swift" "$APP/Contents/Resources/AppIcon.icns" "/Volumes/$VOLUME" || echo "  (the disk keeps the plain icon)"

# The Finder writes the layout to .DS_Store; wait for it, then eject (retrying while the Finder
# lets go of the disk).
for _ in $(seq 1 20); do [ -f "/Volumes/$VOLUME/.DS_Store" ] && break; sleep 0.5; done
sync
for attempt in 1 2 3 4 5; do
  hdiutil detach "/Volumes/$VOLUME" >/dev/null 2>&1 && break
  [ "$attempt" = 5 ] && hdiutil detach -force "/Volumes/$VOLUME" >/dev/null
  sleep 2
done
rm -f "$DMG"
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null 2>&1
codesign --verify --deep --strict "$APP"
echo "Made $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' ')), Louver $VERSION"
shasum -a 256 "$DMG"
