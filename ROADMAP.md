# Louver roadmap

Louver already covers what Magnet and Rectangle do. These are the things worth building
next, roughly in order of value. Issues and pull requests for any of them are welcome.

## Shipped

- **Conflict check** with one-click Quit (panel, Settings, welcome tour).
- **Move between displays**, keeping the layout.
- **Secure Input awareness** and diagnostic logging for shortcuts.
- **louver:// links** for Raycast, Shortcuts and scripts.
- **Thirds, two-thirds, Larger / Smaller** (portrait-aware), and a "When Pressed Again"
  choice: nothing, cycle sizes, or move to the next display.
- **Drag to snap:** bottom-edge thirds; snapped windows return to their own size when
  dragged away.
- **Move and resize with Right ⌥** (drag / right-drag anywhere in a window).
- **Side by Side (swap on a second press), Tile Windows (2, 3 or 4 most recent; rotate on a second press), focus by direction, Almost Fill, Full Height**, with one-press
  undo for multi-window actions.
- **Multi-step Undo**, the hold-a-trigger shortcut cheat sheet, and notices instead of beeps.
- **Window switcher with search:** in the app switcher, ↓ opens the selected app's windows
  (titles, minimized ones marked) and letting go raises that one window; typing filters apps
  and windows; W closes and M minimizes the selected window. No Screen Recording permission.

- **Snap Assist:** after a half, third or two-thirds snap, the free side offers your other
  windows (icons and titles); click one or press Right ⌥ and its number. Esc skips.
- **Linked resizing (keyboard):** Larger and Smaller move the edge two snapped windows
  share, so the one beside it resizes too. One Undo puts both back.
- **Keyboard cheat sheet:** holding a trigger shows the keyboard itself, each key carrying
  the miniature screen for what it does. The same picture heads Settings › Shortcuts.

Tried and removed for simplicity: focus border, snap stacks, reserved area,
per-display on/off, scroll resizing, window position memory, per-app positions ("Always Open
Here"; its code is kept in `Removed/AppPositions/`).

## Build order

1. **Releases**: done. Developer ID signed, notarized builds on GitHub Releases, which
   Louver finds and installs itself.
2. **Saved layouts**: removed before 1.0 because they weren't reliable enough (see
   "Saved layouts and workspaces" below). The code is kept in `Removed/Layouts/`.
3. **Window switcher with search**: done (see Shipped). Next steps are under "App switcher"
   below.
4. **Linked resizing and Snap Assist**: done for the keyboard (see Shipped). Still to do:
   linked resizing when an edge is dragged with the mouse, and window previews in Snap Assist.

---

## 1. Bigger features

### Saved layouts and workspaces ⭐
*Built once and taken out before 1.0 (15 November 2026): matching windows to saved ones,
reopening closed windows and launching apps had too many ways to surprise people. The
earlier code is in `Removed/Layouts/` (the manager, the Settings pane and the miniature);
the panel section, shortcut slots and `louver://layout` links would need rebuilding. To
come back, it has to be dependable first: no window opened or hidden that wasn't asked for.*
- **Save an arrangement:** one click saves which apps are open, where their windows sit
  and on which display ("Coding", "Writing", "Meetings").
- **Restore with a shortcut:** for example, Right ⌥ 1.
- **Follow the monitors:** when a monitor is plugged in or unplugged, the matching layout is
  applied automatically. Laptop users who dock every day feel this pain constantly.
- **Launch what's missing:** opening a layout also starts any app in it that isn't running.

### App switcher 2.0 (done)
- **New look:** a frosted panel with a hairline border, a sliding accent highlight, and the
  selected icon slightly enlarged.
- **More information:** window-count badges, faded icons for hidden or minimized apps, the
  app name and window count, and a row of key hints.
- **Switches on release:** like ⌘-Tab, the app comes forward when you let go of Right ⌘.
- **Keys while open:** Esc cancels, Q quits, H hides, 1–9 jumps.
- **Mouse:** hover to select, click to switch.

### Window switcher (done)
- **Window rows:** ↓ expands the selected app into its windows; ← / → move through them and
  on into the next app's; ↑ goes back to apps. Releasing the trigger raises that window.
- **Type to filter:** apps by name, windows by title; the query shows in the HUD. ⌫ edits,
  Esc clears and then cancels, Return switches.
- **Window keys:** W closes and M minimizes the selected window, beside Q, H and 1–9.
- **No new permission:** icons and titles only, so no Screen Recording prompt.

**Next for the switcher**
- **Windows on other desktops:** rows only list the current desktop's windows and minimized
  ones, because that's all Accessibility reports. Listing the rest needs private APIs or
  Screen Recording.
- **Say so in the app:** the Settings › App Switcher text and the cheat sheet still only
  describe ← / →.
- **Open apps not running yet:** include pinned or recent apps that aren't running in the
  search.
- **Peek:** briefly bring the selected app's windows forward while browsing, like Windows'
  Aero Peek.
- **Style options:** icon size, position (centre or bottom of the screen), and a compact
  mode.

### Window previews
- **Live previews:** optional thumbnails in the window row (needs Screen Recording
  permission, so off by default).

### Move and resize from anywhere with the mouse
- **Move:** hold Right ⌥ and drag anywhere inside a window.
- **Resize:** hold Right ⌥ and right-drag to resize from the nearest corner.

### Custom grids and zones
- **Drawn grids:** user-drawn grids, like Windows' FancyZones.
- **Wide-monitor presets:** thirds, a centered 60% column, and a 2/3 + 1/3 split.
- **Zone overlay:** hold Shift while dragging to see the zones.

### Per-app rules
*Built once as "App Positions" and taken out before 1.0 (16 November 2026). The code is in
`Removed/AppPositions/`. Ignoring whole apps is still in (Settings › Ignored Apps).*
- **Default placements:** for example, "Slack always opens on the right third of display 2",
  applied automatically to new windows.
- **Ignore rules:** skip floating panels or specific windows.

### Multi-monitor moves
- **Throw:** send a window to the next display, keeping its relative size and position.
- **Gather:** pull all windows onto the main screen with one shortcut.

### Linked resizing ⭐
*Done for Larger and Smaller (16 November 2026). Dragging the shared edge with the mouse is
not linked yet: it needs Louver to watch other apps' windows being resized.*
- **Shared edges move together:** when two windows are snapped side by side, dragging the
  edge between them resizes both, so there's never a gap or overlap.
- This is one of the most-loved Windows features, and few Mac apps do it well.

### Snap Assist
*Done (16 November 2026), with icons and titles. Live previews would need Screen Recording.*
- **Fill the other half:** after snapping a window to one half, show the other open windows
  as small previews in the empty half. Click one to fill that half.
- **Quick split screen:** two keystrokes, no hunting for windows.

### Tidy and arrange
- **Arrange all:** one shortcut tiles every visible window on the current screen into a
  sensible grid.
- **Cascade:** stack the current screen's windows neatly.
- **Gather an app's windows:** collect every window of the frontmost app onto one screen.

### Keyboard-only window focus
- **Directional focus:** Right ⌥ ⇧ + arrows focuses the window to the left, right, above or
  below. You can move around the screen without the mouse.
- **Swap:** Right ⌥ ⌃ + arrows swaps the current window with its neighbour.

### Focus mode
- **Dim the rest:** dim or blur everything except the frontmost window, with one toggle.
- **Hide others:** hide every other app except the current one.

### Undo history
- **Many steps back:** extend Restore into full undo for window moves. Right ⌥ ⌫ steps back
  one move at a time, per window, not only the first one.

### Display-aware details
- **Per-display gaps and margins:** for example, bigger gaps on an ultrawide.
- **Notch awareness:** handle the notch on MacBooks correctly.
- **Separate layouts per display:** a different arrangement for each monitor shape.

---

## 2. Polish

- **Snap animation:** a short spring animation when windows snap, with optional sound or
  trackpad feedback.
- **Menu bar layout picker:** a small visual grid instead of a long text menu.
- **Automation:** Shortcuts.app actions (App Intents), a `louver://` URL scheme, and a
  Raycast extension.
- **Interactive tutorial:** on first run, it asks you to try each shortcut and confirms each
  one works.
- **iCloud sync:** settings and layouts follow the user to their other Macs.
- **Generalised Caps Lock key:** a "Hyper key" (⌃⌥⌘⇧) mode.
- **Import and export settings:** a single file to share, with presets such as "Rectangle
  defaults", "Magnet defaults" and "Left-handed".
- **Translations:** especially German, French and Nordic languages, since the AltGr / Right ⌥
  issue affects those users most. Also full VoiceOver labels.

---

## 3. For teams

- **Managed preferences (MDM):** IT can set shortcuts for a whole team, and lock them.

## 4. Project

- **Signed releases:** done. Releases are signed with a Developer ID and notarized
  (`Scripts/release.sh`).
- **Updates:** done. Louver installs new releases from GitHub itself, by a click or
  automatically. Still open: delta updates, and a choice of beta releases.
- **Crash reports:** opt-in and privacy-friendly.
- **Tests:** `Scripts/test.sh` covers shortcut matching, defaults, geometry and the
  switcher's logic. Still to do: an Xcode test target, and running it in CI on every pull
  request.
- **Website:** a short demo video. Window management is easiest to understand moving.
