#!/bin/bash
# Creates a self-signed code-signing certificate, "Louver Local Signing", in your login
# keychain, for local development builds.
#
# Why: ad-hoc-signed builds get a new signature every time, so macOS forgets Louver's
# Accessibility permission after each rebuild. Signing every build with the same certificate
# keeps the signature stable, so the permission survives rebuilds.
#
# It's only for builds on this Mac. Releases are signed with your Developer ID (Scripts/release.sh).
# Remove it any time in Keychain Access (search "Louver Local Signing").
set -euo pipefail

NAME="Louver Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "✓ \"$NAME\" already exists in your login keychain."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT   # the private key never stays on disk

openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -subj "/CN=$NAME" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null

# A throwaway password protects the bundle only while it's handed to `security import`.
PASS="$(openssl rand -hex 16)"
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
  -out "$WORK/identity.p12" -passout "pass:$PASS"

# -T lets codesign use the key without asking each time.
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "✓ Created \"$NAME\" in your login keychain."
echo "  Scripts/build.sh now signs every build with it."
