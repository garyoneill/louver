# Louver roadmap

Louver covers the everyday window moves. These are the things worth building next, roughly
in order of value. Issues and pull requests for any of them are welcome.

## Shipped in 1.0

- **Snapping from the keyboard:** halves, thirds, two-thirds, quarters, Fill, Almost Fill,
  Full Height, Full Width, Centre, Larger and Smaller (portrait-aware) and multi-step Undo.
  A "When Pressed Again" choice: nothing, cycle sizes or move to the next display.
- **Several windows at once:** Side by Side (swap on a second press) and Tile Windows (2, 3
  or 4 most recent; rotate on a second press).
- **Snap Assist:** after a snap to a half, a two-thirds or a left or right third, the free side
  offers your other windows. Pick one with its number, the arrow keys and Return or a click.
- **Linked resizing (keyboard):** Larger and Smaller move the edge two snapped windows share.
- **Drag to snap**, with thirds along the bottom edge, and **move and resize from anywhere**
  with Right ⌥.
- **App Switcher** on Right ⌘, with each app's windows, search and keys to quit, hide,
  close and minimise. No Screen Recording permission.
- **The keyboard picture:** hold a trigger key by itself to see every shortcut on its key.
- **Focus by direction** (Right ⌘ ⇧ and an arrow), **Dim Other Windows**, gaps, ignored
  apps, Caps Lock as a trigger key, a menu bar panel and `louver://` links.
- **Conflict check** for other window managers, Secure Input awareness and a hands-on
  welcome tour.
- **Updates from GitHub Releases**, installed with one click or automatically.

## Next

- **Linked resizing with the mouse:** dragging the edge between two snapped windows resizes
  both, with no gap or overlap.
- **Snap Assist after a quarter:** offer the other three corners in turn.
- **Keyboard control of the menu bar panel:** arrows and Return to pick a place.
- **Type to filter in Snap Assist,** for screens with many windows.
- **Swap neighbours:** move the current window into its neighbour's place and back.

## Later

- **Saved layouts and workspaces:** save which apps are open and where ("Coding",
  "Meetings"), restore with a shortcut, and follow the monitors when a laptop is docked. It
  has to be dependable first: no window opened or hidden that wasn't asked for.
- **App Switcher:** windows on other desktops (needs private APIs or Screen Recording),
  apps that aren't running yet in the search, and style options (icon size, position).
- **Window previews:** optional thumbnails, off by default because they need Screen Recording.
- **Custom grids and zones:** user-drawn grids, wide-monitor presets, a zone overlay while
  dragging.
- **Per-app placements:** for example "Slack always opens on the right third of display 2".
- **Tidy up:** cascade, and gather every window of an app onto one screen.
- **Per-display details:** different gaps for different displays.
- **Snap animation,** Shortcuts actions (App Intents), a Raycast extension, a Hyper key
  (⌃⌥⇧⌘) mode, import and export of settings and translations (German, French and the
  Nordic languages first, since Right ⌥ matters most there).
- **For teams:** managed preferences, so IT can set shortcuts for everyone.

## Project

- **Tests:** `Scripts/test.sh` covers shortcut matching, defaults, geometry and the App
  Switcher's logic. Still to do: an Xcode test target, and running it on every pull request.
- **Crash reports:** opt-in and privacy-friendly.
- **A short demo video** for the README. Window management is easiest to understand moving.

## Tried and removed

A focus border, snap stacks, a reserved screen area, per-display on/off, scroll resizing,
window position memory, per-app positions and saved layouts. Each was built and taken out
before 1.0 because it surprised people more often than it helped.
