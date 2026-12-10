# Developing Louver

How to build Louver, how it works inside, and how to send a change. For what it does, see the
[README](../README.md) and the [user guide](GUIDE.md).

## Build and run

```bash
git clone https://github.com/garyoneill/louver.git
```

1. Open `Louver.xcodeproj` in Xcode 16 or later. The project uses a synchronized folder
   group, so any file you add under `Louver/` is compiled automatically.
2. Select the **Louver** scheme and press **⌘R**.

Or build from the command line:

```bash
Scripts/build.sh
```

```bash
open "build/DerivedData/Build/Products/Debug/Louver.app"
```

`Scripts/build.sh` uses `/Applications/Xcode.app` even if `xcode-select` points at the
Command Line Tools.

Louver lives in the menu bar (look for the L icon) and, unless you turn **Show in Dock** off
in Settings › General, in the Dock too. Opening the app a second time (from Finder or
Spotlight) opens Settings.

## Granting Accessibility permission

Louver needs Accessibility access to move other apps' windows and to see its shortcuts.
It reacts only to its own shortcuts and passes every other key event through untouched. It
never stores or sends anything.

1. On first launch, a welcome window explains this. Click **Open System Settings**.
2. In **Privacy & Security › Accessibility**, turn on **Louver**.
   If it isn't listed, click **"Louver isn't in the list?"** in the welcome window, or
   use **+** to add the app.
3. Switch back. Louver notices within about a second and starts working. No relaunch
   is needed.

> **Keep the permission across rebuilds:** run `Scripts/setup_local_signing.sh` once. It
> creates a "Louver Local Signing" certificate in your login keychain, and `Scripts/build.sh`
> then signs every build with it, so macOS keeps Louver's Accessibility permission when you
> rebuild. Without it, builds are ad-hoc signed and you have to remove and re-add Louver in
> Accessibility after each rebuild. Releases are signed with your Developer ID instead.
**macOS 15 and later:** turn off macOS's own edge tiling in System Settings › Desktop & Dock
› *Drag windows to screen edges to tile*. Otherwise you'll see two previews. Settings ›
Snapping warns you when it's on.

## How it works

```
Louver/
├── App/
│   ├── AppDelegate.swift          entry point, wiring, lifecycle
│   ├── StatusMenuController.swift menu bar icon and menu
│   ├── MainMenu.swift             the standard menus (so ⌘V, ⌘W, ⌘Q work in Louver's windows)
│   └── DebugSnapshots.swift       DEBUG only: render UI to PNGs
├── Permissions/
│   ├── PermissionsManager.swift   AXIsProcessTrusted polling and change notifications
│   └── OnboardingView.swift       first-launch window
├── Hotkeys/
│   ├── EventTapEngine.swift       CGEventTap on its own thread, right-vs-left matching
│   ├── HotkeyManager.swift        main-thread façade, config snapshots, key recorder
│   ├── KeyBinding.swift           key codes, device modifier masks, TriggerKey, KeyBinding
│   ├── KeyNames.swift             layout-aware key names (UCKeyTranslate)
│   ├── ShortcutConflicts.swift    warnings for shadowed system shortcuts and duplicates
│   └── CapsLockRemapper.swift     Caps Lock → F18 via hidutil, with restore
├── Window/
│   ├── AXWindow.swift             AXUIElement window wrapper
│   ├── ScreenGeometry.swift       AX ↔ Cocoa coordinates, snap geometry, anchoring
│   ├── WindowAction.swift         every action, its defaults and menu metadata
│   └── WindowManager.swift        applies frames: cycling, restore, retries, constraints
├── Services/
│   ├── ConflictDetector.swift     finds other window managers and macOS tiling
│   ├── SecureInputMonitor.swift   notices Secure Input (when macOS hides keystrokes)
│   ├── UpdateChecker.swift        the daily look at GitHub Releases for a newer version
│   ├── VersionNumber.swift        comparing version numbers
│   └── URLRouter.swift            louver:// links
├── AppSwitcher/
│   ├── AppSwitcher.swift          ordering, sessions, window rows, search, activation
│   ├── AppSwitcherHUD.swift       icon strip, window row and search panel
│   ├── SwitcherContent.swift      what the HUD is given to draw
│   └── SwitcherSearch.swift       matching, key → command or typed text
├── DragSnap/
│   ├── DragSnapController.swift   global mouse monitor, drag detection, zones
│   └── SnapPreviewWindow.swift    translucent landing preview
├── SnapAssist/SnapAssist.swift    the free side's window picker: when to offer, layout, clicks
├── Settings/
│   ├── AppSettings.swift          UserDefaults-backed ObservableObject (saves instantly)
│   ├── SettingsView.swift         System Settings-style sidebar, shared header and keycap views
│   ├── ShortcutField.swift        keycap shortcut field with a ⋯ menu (trigger, default, clear)
│   ├── Panes/                     General, Shortcuts, Snapping, App Switcher, Ignored Apps, About
│   ├── LaunchAtLogin.swift        SMAppService
│   └── SettingsWindowController.swift
├── Shared/
│   ├── KeyboardMap.swift          the keyboard by key position, and which action sits on which key
│   ├── KeyboardMapView.swift      the keyboard drawn (cheat sheet, Settings › Shortcuts)
│   └── LouverLogo.swift           vector logo: menu bar template glyph and app icon
└── Resources/Assets.xcassets      AppIcon (generated by Scripts/generate_icons.sh)
```

### Tests

```bash
Scripts/test.sh
```

Two small programs in `Tests/`, compiled against the app's own source files. `Tests/keys`
hands key and mouse events straight to the event tap (nothing is posted to the system) and
checks shortcut matching, every default shortcut, snap geometry, shortcut
conflicts, `louver://` links, the keys Snap Assist takes, the side each snap leaves free,
linked resizing and the keyboard picture. `Tests/switcher` drives the real switcher with made-up
window lists; it never switches, quits, closes or minimizes anything, and needs at least
three ordinary apps running.

### Telling left from right

`KeyboardShortcuts` and Carbon's `RegisterEventHotKey` can't tell Left ⌘ from Right ⌘, so Louver
uses a `CGEventTap` on `keyDown`, `keyUp` and `flagsChanged`. `CGEventFlags` carries two
kinds of modifier information:

- **Device-independent** flags such as `.maskCommand` mean "some ⌘ is down".
- **Device-dependent** bits in the low 16 bits say which one:
  `NX_DEVICERCMDKEYMASK = 0x10`, `NX_DEVICELCMDKEYMASK = 0x08`,
  `NX_DEVICERALTKEYMASK = 0x40`, `NX_DEVICELALTKEYMASK = 0x20`.

A shortcut matches only when its side's bit is set, the other side's bit is not, no other
⌘ or ⌥ is held, and Shift and Control exactly match the binding. So a Right ⌘C binding never
touches Left ⌘C, and the reverse is also true. Matching events are
swallowed, including their `keyUp`. Everything else is returned unchanged. The tap runs on a
dedicated thread and does only a few integer comparisons against a lock-protected snapshot,
so typing is never delayed by main-thread work. If the system disables the tap
(`tapDisabledByTimeout` or `tapDisabledByUserInput`), it's re-enabled immediately, and a
3‑second watchdog backs that up.

### The switcher's keyboard

While the switcher is open and its trigger is held, the tap hands it the arrows, Esc, Return,
⌫ and every printable key, and swallows each key-up it swallowed the key-down of. Nothing is
taken without the trigger: plain typing, Left ⌘ and Right ⌘ ⌃ combos pass through, as do Tab
and the function keys. The tap only sorts keys by position (`SwitcherKey`); the switcher
decides on the main thread what a key means, using the keyboard layout, so Q is the key
labelled Q and typed text is what that key types.

The HUD opens on the main thread a moment after the tap swallows Right ⌘ →. A key pressed in
that moment (Right ⌘ →, then W straight away) is held for the switcher instead of reaching the
frontmost app as ⌘W: the tap counts the switching shortcuts it has sent, and the main thread
reports how many it had handled when the switcher last closed. Releasing the trigger always
ends it.

Window lists come from Accessibility (`AXWindows`), read when a row opens. Titles for search
are read in the background the first time you type, so a slow app can't hold up typing.

### Coordinates

AX positions use a top-left origin on the primary display, with y pointing down. `NSScreen`
uses a bottom-left origin, with y pointing up. Converting between them is a flip around the
primary display's height: `axY = primaryHeight − (cocoaY + height)`. This works for any
monitor arrangement (see `ScreenGeometry.swift`). All snap math happens in AX space against
`NSScreen.visibleFrame`, so the menu bar and Dock are respected. Keyboard actions use the
display that holds most of the window. Drag-to-snap uses the display under the cursor.

### Edge cases handled

- **Min or max sizes:** if the app clamps the size, the window is re-aligned to the intended
  edge. For example, a too-wide window stays flush right on a right-half snap.
- **Non-resizable windows:** moved into place without resizing.
- **Apps that ignore the first resize:** retried once after 80 ms.
- **`AXEnhancedUserInterface`:** temporarily disabled so changes don't animate slowly.
- **Hung apps:** every AX call has a 0.25 s timeout (0.35 s when listing an app's windows).
- **Native full-screen windows:** skipped.

## Sending a change

Issues and pull requests are welcome. Before sending a change:

1. Run `Scripts/test.sh` (it compiles and runs the two test binaries in `Tests/`; no Xcode
   test target is needed). If you switch apps while it runs, one switcher check can fail;
   run it again.
2. Build with `Scripts/build.sh` and try the change in the running app. Debug builds accept
   `louver://debug/…` links for checking things without clicking through the UI (see
   `handleDebugURL` in `AppDelegate.swift`); none of them exist in Release builds.
3. Keep every line of Settings text to one line at the window's normal width. To see each
   page at full length, render it offscreen:

   ```bash
   LOUVER_SNAPSHOT_DIR=/tmp/louver LOUVER_SNAPSHOT_TALL=1 build/DerivedData/Build/Products/Debug/Louver.app/Contents/MacOS/Louver
   ```

   `LOUVER_SNAPSHOT_APPEARANCE=dark` draws dark mode. Offscreen renders have no accent
   colour, so prominent buttons and switches come out grey there.

## Distribution: sign and notarize

```bash
TEAM_ID=ABCDE12345 Scripts/release.sh
```

The script archives with the hardened runtime, has Xcode sign it with the team's **Developer
ID Application** certificate (Xcode creates one if there isn't one yet), sends it to Apple's
notary service with the account Xcode is signed in to, staples the ticket and packs
`build/Louver-<version>.dmg`. Nothing to type; the Xcode account must be the team's Account
Holder or an Admin. You only need this to hand a build to other people; for your own Mac,
`Scripts/build.sh` is enough. No entitlements are required, because the app isn't sandboxed
and AX and event taps work under the hardened runtime.

## Making a release

```bash
TEAM_ID=ABCDE12345 Scripts/release.sh
```

makes `build/Louver-<version>.dmg`, signed and notarized, with Louver.app and a link to
Applications. (`Scripts/make_dmg.sh` alone packs a locally signed copy, for trying the DMG
without Apple.) Publish it on GitHub as a release with a tag such as `v1.1`, and attach
the DMG. Louver's update check reads the newest release from GitHub, and Settings › About
shows the first line of its notes, so keep that line short. Drafts and pre-releases are never
offered.

Installed copies install the DMG themselves (`Louver/Services/UpdateInstaller.swift`), and only
if the Louver inside is newer and meets the running copy's own code-signing requirement: the
same team's Developer ID. So **every release has to be made with `Scripts/release.sh` and the
same Apple team** (any Apple Developer ID under the bundle identifier `app.louver.Louver` is also
accepted). A release signed some other way is refused by every installed copy.

To try an install end to end without publishing, a Debug build reads a local file shaped like
GitHub's answer when `LOUVER_UPDATE_FEED` is set, and with `LOUVER_UPDATE_TEST=1` checks and
installs three seconds after launch.

## Regenerating the icon

The logo (an L with a window nested in its corner) is drawn in code
(`Louver/Shared/LouverLogo.swift`). After editing it, run:

```bash
Scripts/generate_icons.sh
```
