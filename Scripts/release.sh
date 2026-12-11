#!/bin/bash
# Makes the release: Louver signed with your Developer ID, notarized by Apple, stapled, and
# packed in build/Louver-<version>.dmg, ready to attach to a GitHub release.
#
# Xcode does the Apple side with the account it's signed in to (Xcode › Settings › Accounts):
# it creates the Developer ID certificate if there isn't one yet and sends Louver to Apple's
# notary service. Nothing to type. The account must be the team's Account Holder or Admin.
#
# Usage: TEAM_ID=ABCDE12345 Scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

: "${TEAM_ID:?Set TEAM_ID to your Apple Developer Team ID (developer.apple.com › Account › Membership)}"
OUT="build/release"
ARCHIVE="$OUT/Louver.xcarchive"
DONE="$OUT/notarized"

if ! xcodebuild -version >/dev/null 2>&1 && [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

VERSION="$(sed -n 's/.*MARKETING_VERSION = \([0-9.]*\);.*/\1/p' Louver.xcodeproj/project.pbxproj | head -1)"
echo "▸ Louver $VERSION"
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then
  echo "  (v$VERSION is already tagged: installed copies only take a release whose version is newer.)"
fi

rm -rf "$OUT" && mkdir -p "$OUT"

echo "▸ Archiving…"
xcodebuild -project Louver.xcodeproj -scheme Louver -configuration Release -archivePath "$ARCHIVE" archive \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Automatic ENABLE_HARDENED_RUNTIME=YES -allowProvisioningUpdates \
  | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)"

echo "▸ Signing with Developer ID and sending to Apple for notarization…"
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>destination</key><string>upload</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/upload" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates \
  | grep -E "error:|EXPORT (SUCCEEDED|FAILED)|Upload succeeded|Uploaded"

echo "▸ Waiting for Apple (usually a few minutes)…"
for attempt in $(seq 1 60); do
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$DONE" > "$OUT/notary.log" 2>&1; then
    break
  fi
  if grep -qiE "invalid|rejected" "$OUT/notary.log"; then
    echo "✗ Apple rejected it:"; grep -iE "error|invalid|rejected" "$OUT/notary.log" | head -20; exit 1
  fi
  [ "$attempt" = 60 ] && { echo "✗ Apple hasn't finished after 30 minutes. Last answer:"; tail -5 "$OUT/notary.log"; exit 1; }
  sleep 30
done
APP="$DONE/Louver.app"

echo "▸ Checking…"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"

Scripts/make_dmg.sh "$APP"
