#!/bin/bash
# Regenerates the app icon PNGs from the vector drawing code in Louver/Shared/LouverLogo.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/icongen"
swiftc -O Louver/Shared/LouverLogo.swift Scripts/IconGen/main.swift -o "$BIN"
"$BIN" Louver/Resources/Assets.xcassets/AppIcon.appiconset
