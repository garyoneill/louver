# Louver user guide

Everything Louver does, in detail. For a quick tour, see the [README](../README.md).

## Default shortcuts

| Shortcut | Action |
|---|---|
| Right ⌥ ← / → / ↑ / ↓ | Left / right / top / bottom half |
| Right ⌥ F | Fill the visible screen (not macOS full screen, no new Space) |
| Right ⌥ C | Centre without resizing (shrinks to fit if larger than the screen) |
| Right ⌥ ⌫ | Undo: step back through the window's last moves, to where it started |
| Right ⌥ U / I / J / K | Top-left / top-right / bottom-left / bottom-right quarter (the keys form the same square) |
| Right ⌥ Q / W / E | Left / centre / right third (three keys in a row) |
| Right ⌥ D / G | Left / right two-thirds (either side of F, which fills) |
| Right ⌥ A | Almost fill (90% of the screen, centred) |
| Right ⌥ H | Full height (keeps the window's width and position) |
| Right ⌥ X | Full width (keeps the window's height and position) |
| Right ⌥ S | Side by Side: the window you're in and the one you used before it. Press again to swap |
| Right ⌥ T | Tile your most recent windows: 2 halves, 3 thirds, 4 or more a 2 × 2 grid. Press again to rotate |
| Right ⌥ = / − | Larger / Smaller |
| Right ⌥ [ / ] | Move the window to the previous / next display (a snapped window keeps its layout) |
| Right ⌘ ← / → | Previous / next app (switches when you let go of Right ⌘) |
| Right ⌘ ⇧ ← → ↑ ↓ | Focus the nearest window in that direction |

While the App Switcher is open and you're still holding Right ⌘:

| Key | Action |
|---|---|
| ← / → | Move the selection (hold to glide through apps) |
| ↓ | Show the selected app's windows. ← / → then move through them, and on into the next app's |
| ↑ | Back to apps |
| Type | Narrow the apps and windows to what you type. ⌫ deletes |
| 1 to 9 | Jump straight to that app |
| Q | Quit the selected app |
| H | Hide the selected app |
| W | Close the selected window (the app's front window if the windows aren't showing) |
| M | Minimise the selected window, or bring a minimised one back |
| ↩ | Switch now |
| Esc | Clear what you typed, then cancel without switching |
| Mouse | Hover to select, click to switch |

Let go of Right ⌘ on a window and that one window comes forward, un-minimised if it has to be.
Minimised windows are marked ⊖.

Typing searches app names and window titles together, ignoring case and accents, and every
word has to match: `saf inv` finds Safari's "Invoice" window. When only a window matches, its
row opens by itself. Just type: a search can start with any letter. Q, H, W and M pressed on
their own are commands (Quit, Hide, Close, Minimise) and act after a short beat or when you
let go; followed straight away by another letter they are the start of a search instead
("mail", "word"), and Esc or ⌫ takes one back before it acts. Once you've typed a search,
letters stay letters. 1 to 9 jump to an app until you've typed something.

Window rows list the windows on the current desktop, plus minimised ones. A window on
another desktop or in full screen is reached through its app, as before.

One rule covers everything you do to a window: hold Right ⌥ and press one key. There is no
Shift to remember and no second trigger. Right ⌘ ← / → is separate because it opens the app
switcher, which stays open while Right ⌘ is held; focus by direction is the only default
with Shift, because every plain arrow is already taken.

Right ⌥ plus a letter normally types a symbol (ƒ, ∂, å). Those are still there on the left ⌥
key. If you type with Right ⌥ (on many European layouts it's how you reach @, €, [ and ]),
set *Snapping* to Caps Lock in Settings › Shortcuts and every one of these moves with
it. Change any single shortcut there too.

Holding Larger or Smaller keeps resizing; edges against the screen stay put, and a half or
a third stays full height (Smaller only narrows it). On a portrait
display, thirds stack top to bottom.

## Customising shortcuts

All of this is in Settings › Shortcuts. Every change saves the moment you make it.

- **Choose a trigger per shortcut:** Left ⌘, Right ⌘, Left ⌥, Right ⌥ or Caps Lock. Left and
  right are fully separate keys. The group pickers at the top set every shortcut in a group
  at once.
- **Change the key:** click the keycap field and press a new key. If you hold a trigger key
  while pressing, that trigger is recorded too. Esc cancels. The ⋯ menu next to each field
  changes its trigger key, restores its default or clears it.
- **Keep normal shortcuts safe:** *macOS Shortcuts Stay On* picks which side, **Left ⌘ and
  ⌥** (default) or **Right ⌘ and ⌥**, keeps its normal macOS behaviour. Change it and Louver's
  shortcuts move to the other side by themselves. If you later set a shortcut by hand that
  would take over a normal combo on that side (Left ⌘C would no longer copy), its row says so
  and offers **Use Right ⌘** or **Use Caps Lock**.
- **Restore defaults:** ⋯ › Restore Default resets one shortcut. **Default Shortcuts ›
  Restore** at the bottom of Settings › Shortcuts resets every shortcut, and Settings ›
  General › **Default Settings › Restore** resets everything except Open at Login and your
  ignored apps.

## Drag to snap

Drag a window by its title bar to an edge or corner of the screen. A preview shows where it
will land; let go and it snaps there. Pull a snapped window away and it goes back to its own
size. Holding Right ⌥ and dragging anywhere on a window does the same. Both are switched on
and off in Settings › Snapping:

<img src="images/settings-snapping.png" alt="Settings, on the Snapping page: Drag to Snap, Move and Resize with Right Option, Keyboard Snapping, When Pressed Again and Snap Assist.">

| Drag to… | Result |
|---|---|
| Left / right edge | Left / right half |
| Top edge | Fill visible screen |
| Bottom edge | Left, centre or right third, by where you let go (bottom half on a portrait display) |
| Any corner | That quarter |

## Also included

- **Conflict check:** Louver spots other window managers (Rectangle, Magnet,
  BetterSnapTool, Moom, Spectacle, Divvy, Amethyst, AeroSpace, Loop, Swish) and macOS's own
  tiling. It offers a one-click **Quit** in the menu bar panel, Settings › General and the
  welcome tour.
- **Displays:** **Right ⌥ [ / ]** moves a window between displays. A snapped window keeps
  its layout.
- **Shortcut cheat sheet:** hold a trigger key (Right ⌥, Right ⌘ or Caps Lock) on its own
  for a moment and a picture of your keyboard appears: a UK keyboard (tall Return, § at the
  top left) or a US one, whichever is attached. Settings › Shortcuts has a UK / US switch. The key you're holding is lit, and
  every key it turns into a shortcut shows a miniature screen of where the window goes, so
  the layout explains itself: U I over J K are the four quarters, Q W E the thirds. Shortcuts
  that also need ⇧ are listed under it. The same picture, small, heads Settings › Shortcuts.
  Turn the sheet off in Settings › Shortcuts.
- **Snap Assist, in detail:** it appears after you snap a window to a half, a two-thirds or a left or right third (by
  shortcut, by dragging or from the menu bar panel), a moment after the window lands. It is offered every time, whatever
  is on the free side already and even when the window was in that place before you pressed:
  the same press always gives the same result. Pick a window with its number (by itself), the arrow keys and Return, or a click. With
  Right ⌥ still held, a number can be pressed straight after the snap, before the panel
  appears. Windows are listed most recently used
  first, from every display, by icon and title (no Screen Recording permission). The window
  you pick is snapped like any other, so Undo, dragging it away and moving it between
  displays all work on it. Right ⌥ with a digit you've made a shortcut of your own stays
  yours. Ignored for 12 seconds, it goes away by itself. Turn it off in Settings › Snapping.
- **Linked resizing:** Larger and Smaller move the edge two snapped windows share, so the
  window beside the one you're resizing gives up or takes exactly that space, with no gap and
  no overlap. It applies to windows Louver placed that are still where it put them, on the
  desktop you're looking at. One Undo puts both back.
- **Several windows at once:** **Side by Side** (Right ⌥ S) splits the screen between the
  window you're in (left) and the one you used just before it (right), even if that one was
  on another display. On a portrait display they stack, one above the other. Press it again
  to swap them. **Tile Windows** (Right ⌥ T) shares the display equally between your most
  recently used windows there: two side by side, three in thirds, four or more as a 2 × 2
  grid of the four you used last (the rest stay behind them). The window you're in takes the
  first place, top left. Press it again to rotate them one place. Windows that can't be
  resized are left alone. Undo puts every window back, one press at a time.
- **Dim Other Windows:** everything except the window you're in fades back, so it stands out.
  Click anything dimmed to switch to it. Turn it on in Settings › General (with how
  dark it gets), or from the menu bar icon's right-click menu. Off by default.
- **Dock icon:** off by default, so Louver lives in the menu bar. Turn on Show in Dock in
  Settings › General and clicking the Dock icon opens Settings; right-click it for Dim Other
  Windows and Pause.
- **Spacing:** snapped windows meet edge to edge by default. For a gap around and between
  them, set Settings › Snapping › Gap Between Windows (up to 24 pt).
- **Focus by direction:** Right ⌘ ⇧ + arrows moves focus to the nearest window that way, on
  any display.
- **Almost Fill** (Right ⌥ A), **Full Height** (Right ⌥ H) and **Full Width** (Right ⌥ X).
- **Honest feedback:** when an app can't get any smaller, or a full-screen window can't be
  arranged, a small notice says so instead of a bare beep.
- **Ignored apps:** in Settings › Ignored Apps, choose **Add App** and Louver leaves that
  app's windows alone: its snapping shortcuts pass straight through to the app, and drag to
  snap and Right ⌥ drag don't touch it.
- **Secure Input:** when a password field or a security-minded app turns on Secure Input,
  macOS hides keystrokes from every utility. Louver shows "Paused while you type a password"
  instead of silently ignoring your shortcuts.

## First run and the menu

- **Welcome tour:** three steps. An animated demo of snapping, a guided Accessibility step
  that moves on by itself once access is granted, then a short lesson: one shortcut at a time
  on large keys that light up as you press them (snap, open the App Switcher, centre). Louver
  stays in front until you click Done, so the App Switcher opens there but doesn't switch, and
  Snap Assist waits until afterwards. Reopen it any time from the menu with **Welcome Tour…**.
- **Menu bar panel:** click the menu bar icon. At the top is a small picture of your screen
  with the front window on it; point at any place below and the window moves to where it
  would land, with the action's name and shortcut. The places are drawn as small divided displays,
  and each pane is the button for it. Under them, the actions that aren't a place are named
  rows, in pairs (Fill Screen and Almost Fill, Full Height and Full Width, Side by Side and
  Tile Windows, Centre and Undo, with Previous and Next Display added when there's a second
  display, so the rows are always even and Undo is always last); then three on/off tiles (Drag to Snap, App
  Switcher, Dim Other Windows) whose badge lights up when they're on; then Settings and Quit. The header is the name and the Pause switch; a line under the name
  appears only when something needs attention (paused, or no access). It never takes focus from the window you're snapping. It opens the
  way the system's own menu bar items do: on the press, under the icon, with a menu's corner
  radius, and the icon stays highlighted for as long as it's open. Right-click the icon for a classic menu: Pause, Dim Other
  Windows, Settings, Welcome Tour, About, Website, Star Louver on GitHub, Contact and Quit, each with its symbol.
- **Windows open centred:** Settings and the welcome tour open in the middle of the screen
  you're using (between the menu bar and the Dock), every time they're opened, including
  when one was left open somewhere else and is called back.
- **About:** Settings › About has the version, who built Louver, the website, the source
  code, the licence,
  the update check and a way back into the welcome tour. "About Louver" in the menus opens that page;
  there is no separate About window.

## Automation: `louver://` links

Use these from Raycast, Shortcuts, Alfred, Keyboard Maestro or a terminal:

```bash
open -g "louver://snap/left-half"
```

| Link | Does |
|---|---|
| `louver://snap/<place>` | Snap the front window. Places: `left-half`, `right-half`, `top-half`, `bottom-half`, `top-left`, `top-right`, `bottom-left`, `bottom-right`, `left-third`, `center-third`, `right-third`, `left-two-thirds`, `right-two-thirds`, `larger`, `smaller`, `fill`, `almost-fill`, `full-height` (or `maximize-height`), `full-width` (or `maximize-width`), `center`, `undo` (or `restore`), `side-by-side`, `tile-all`, `focus-left` / `-right` / `-up` / `-down` |
| `louver://display/next`, `louver://display/previous` | Move the front window to another display |
| `louver://pause`, `louver://resume`, `louver://toggle` | Pause or resume Louver |
| `louver://settings` | Open Settings |

A Raycast script command is just a script:

```bash
#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title Snap Left Half
# @raycast.mode silent
open -g "louver://snap/left-half"
```

## Updates and what Louver sends

Once a day Louver asks GitHub for the newest release of
[garyoneill/louver](https://github.com/garyoneill/louver/releases). If it is newer than the
copy you have, Settings › About and the menu bar icon's right-click menu offer to install it.

**Install** downloads the release's disk image from GitHub, opens it out of sight and checks
the Louver inside: it has to be a newer version, signed by the same developer as the one you
have. Then it takes the old Louver's place and Louver reopens, keeping its Accessibility
permission and every setting. If any step fails, nothing is changed and Settings › About says
why. A copy that can't replace itself (one still in Downloads, or in a folder you can't write
to) offers **Download** instead, which opens the release on GitHub.

**Install Updates Automatically** (on unless you switch it off) does the same by itself when
the daily check finds a release, then reopens Louver once you've left your Mac alone for a
minute, so it never disappears in the middle of something. Louver says which version it is
the first time it opens after an update.

Turn the whole thing off with **Check for Updates** in Settings › About, or press
**Check Now** there at any time. The check carries no identifier, no account and no cookies.
That and the download are the only requests Louver makes. There are no analytics.

## When a shortcut doesn't work

1. Click the menu bar icon. The panel says whether Louver is **On**, **Paused**, waiting on
   Secure Input, or needs Accessibility access.
2. Check Louver is switched on in System Settings › Privacy & Security › Accessibility.
3. Watch the log while you press the shortcut:

```bash
/usr/bin/log stream --predicate 'subsystem == "app.louver.Louver"' --level info
```

Each shortcut logs the action and app, or the reason it couldn't act (for example "no window
found" or "didn't accept a new frame"). Nothing you type is ever logged.

## Troubleshooting

- **Shortcuts stopped working after an update:** in System Settings › Privacy & Security ›
  Accessibility, remove Louver with −, then add it again with +.
- **Caps Lock is stuck as F18 after a crash:** relaunch Louver, which restores the
  original mapping. Rebooting also resets it.
- **Right ⌥ types characters on my layout:** in Settings › Shortcuts, set *Snapping* to
  **Caps Lock**. (On such a layout the welcome tour offers this in one click.)
- **I'm left-handed or prefer the left keys:** in Settings › Shortcuts, set *macOS Shortcuts
  Stay On* to **Right ⌘ and ⌥**. Louver's shortcuts move to the left keys by themselves.
- **App switching skips an app:** the switcher lists apps with a window open, on any desktop
  and minimised windows included. Hidden apps and apps with no windows appear once you turn
  on *Include Hidden Apps* in Settings › App Switcher.
- **A window isn't in an app's row:** rows list windows on the current desktop and minimised
  ones. Switch to the app to reach a window on another desktop or in full screen.
