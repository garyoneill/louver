#!/bin/bash
# Compiles and runs Louver's checks (Tests/). Nothing is installed and no input is posted;
# the switcher checks need at least three ordinary apps running. Usage: Scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="build/tests"
mkdir -p "$OUT"
S="Louver"

echo "== Keys, shortcuts, geometry, links =="
swiftc -swift-version 5 \
  "$S/Hotkeys/EventTapEngine.swift" "$S/Hotkeys/KeyBinding.swift" "$S/Hotkeys/KeyNames.swift" "$S/Hotkeys/ShortcutConflicts.swift" \
  "$S/Window/WindowAction.swift" "$S/Window/ScreenGeometry.swift" "$S/Services/URLRouter.swift" \
  "$S/Shared/Log.swift" "$S/AppSwitcher/SwitcherSearch.swift" "$S/Hotkeys/KeyboardLayout.swift" "$S/Shared/KeyboardMap.swift" "$S/Services/VersionNumber.swift" "$S/SnapAssist/SnapAssistLayout.swift" Tests/keys/main.swift -o "$OUT/keys"
"$OUT/keys" | grep -v "^ok" || true
"$OUT/keys" > /dev/null

echo "== Switcher logic =="
swiftc -swift-version 5 \
  "$S/Hotkeys/EventTapEngine.swift" "$S/Hotkeys/KeyBinding.swift" "$S/Hotkeys/KeyNames.swift" \
  "$S/Window/WindowAction.swift" "$S/Window/ScreenGeometry.swift" "$S/Window/AXWindow.swift" \
  "$S/Shared/Log.swift" "$S/AppSwitcher/AppSwitcher.swift" "$S/AppSwitcher/SwitcherSearch.swift" "$S/AppSwitcher/SwitcherContent.swift" \
  Tests/switcher/main.swift -o "$OUT/switcher"
"$OUT/switcher" | grep -v "^ok" || true
"$OUT/switcher" > /dev/null
