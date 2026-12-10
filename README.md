<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Louver's icon">
</p>

<h1 align="center">Louver</h1>

<p align="center">
  <b>Snap windows and switch apps without leaving the keyboard.</b><br>
  A free, open-source menu bar app for macOS.
</p>

<p align="center">
  <a href="https://github.com/garyoneill/louver/releases/latest"><img src="https://img.shields.io/github/v/release/garyoneill/louver?label=download&color=2f6df6" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-1e3a8a" alt="macOS 13 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3b82f6" alt="MIT License"></a>
  <a href="https://github.com/garyoneill/louver/stargazers"><img src="https://img.shields.io/github/stars/garyoneill/louver?style=flat&color=f5b301" alt="GitHub stars"></a>
</p>

<p align="center">
  <a href="https://github.com/garyoneill/louver/releases/latest"><b>Download Louver</b></a> ·
  <a href="https://louver.app">louver.app</a> ·
  <a href="docs/GUIDE.md">User guide</a>
</p>

<p align="center">
  <img src="docs/images/keyboard.png" alt="Hold Right Option by itself and every shortcut appears on a picture of your keyboard, each key showing where it puts the window.">
</p>

Louver puts your windows into halves, thirds and quarters with one key, and switches between
your apps and their windows from the keyboard. It uses the ⌘ and ⌥ keys on the **right** side
of your keyboard, so the left ones keep every shortcut macOS already gives you: Left ⌘C still
copies.

Hold Right ⌥ by itself and the picture above appears, with every shortcut on its key. There is
nothing to memorise.

> ⭐ **If Louver saves you a few clicks a day, please star the repository.** It is the easiest
> way to help other Mac users find it.

## What it does

### One key for each layout

Hold **Right ⌥** and press one key. The keys are laid out the way the windows are:

| Keys | Where the window goes |
|---|---|
| ← → ↑ ↓ | Left, right, top or bottom half |
| Q W E | Left, center or right third |
| D G | Left or right two-thirds |
| U I J K | The four quarters, in the same square as the keys |
| F | Fill the screen (no full-screen Space) |
| A · H · X | Almost fill · full height · full width |
| C | Center |
| S · T | Side by side with the window you used before · tile your recent windows |
| = − | Larger · smaller |
| [ ] | Previous · next display |
| ⌫ | Undo, step by step |

Every shortcut can be changed, and Caps Lock can be the trigger key instead.

### Snap one window, pick what goes beside it

<img src="docs/images/snap-assist.png" alt="Snap Assist: after a window is snapped, the free side offers the other windows as numbered cards.">

After a snap, the free side offers your other windows. Press a number, use the arrow keys and
Return, or click: a split screen in two keystrokes. Larger and Smaller then resize both windows
together.

### An app switcher for the right hand

<img src="docs/images/app-switcher.png" alt="The App Switcher: a row of app icons with Notes selected and its windows listed underneath.">

Hold **Right ⌘** and tap ← or → to move between your open apps; let go to switch. Press ↓ to
pick one of an app's windows, or just type part of an app's name or a window's title. Q quits,
H hides, W closes a window, M minimizes it. It never asks for Screen Recording.

### Everything in the menu bar too

<img src="docs/images/menu-bar-panel.png" width="440" align="right" alt="The menu bar panel: a picture of the screen with the front window on it, layouts below, and switches for Drag to Snap, App Switcher and Dim Others.">

Prefer the mouse? Click the menu bar icon. Point at a layout and the little picture of your
screen shows where the front window will go before you click.

- **Drag to snap:** drag a window to a screen edge or corner, with a preview of where it lands.
- **Move and resize from anywhere:** hold Right ⌥ and drag anywhere on a window to move it, or
  take it to an edge to snap it. Right-click and drag to resize.
- **Dim other windows:** everything but the window you're using fades back.
- **Focus by direction:** Right ⌘ ⇧ and an arrow moves to the nearest window that way.
- **Gaps:** space around snapped windows, from none to 24 points.
- **Ignored apps:** Louver leaves their windows alone.
- **Links for automation:** `louver://snap/left-half` and friends, for Raycast, Shortcuts and
  scripts.

<br clear="right">

### Settings that look like your Mac's

<img src="docs/images/settings-shortcuts.png" alt="Settings, on the Shortcuts page: a picture of the keyboard with each shortcut on its key, and the choice of which side keeps the macOS shortcuts.">

Choose which side of the keyboard keeps the macOS shortcuts, and Louver's move to the other
side by themselves. A UK or US keyboard, light or dark, all in a window that works like
System Settings.

## Install

1. Download **Louver-1.0.dmg** from the [latest release](https://github.com/garyoneill/louver/releases/latest).
2. Open it and drag **Louver** onto **Applications**.
3. Open Louver from Applications. It is signed and notarized by Apple, so it opens like any
   other app.
4. The welcome tour asks for **Accessibility** access, which is what lets Louver move windows.
   Switch Louver on in the list it opens, and you're done.

After that, Louver keeps itself up to date: when a new release is out, Settings › About offers
**Install**, which downloads it from GitHub, checks it is signed by the same developer, puts it
in place and reopens Louver. Switch on **Install Updates Automatically** and it does that by
itself while you're away from your Mac.

Louver needs macOS 13 or later. It has been tested on macOS 26 and 27; if something is off on
an older version, please [open an issue](https://github.com/garyoneill/louver/issues).

Prefer to build it yourself? See [Developing Louver](docs/DEVELOPMENT.md): clone, then
`Scripts/build.sh`.

## Privacy

- **One permission:** Accessibility, to move windows. Louver never asks for Screen Recording.
- **Your typing:** Louver watches for its own shortcuts. It never records or sends what you type.
- **Network:** once a day it asks GitHub whether a newer release is out, with no identifier and
  no cookies, and downloads the release from GitHub when you install it. You can switch the
  check off in Settings › About. Nothing else leaves your Mac: no analytics, no account.

## Documentation

- [User guide](docs/GUIDE.md): every shortcut, the App Switcher's keys, Snap Assist, settings,
  `louver://` links and what to do when a shortcut doesn't work.
- [Developing Louver](docs/DEVELOPMENT.md): building, how it works inside, tests and releases.
- [Roadmap](ROADMAP.md): what could come next.

## Contributing

Bug reports, ideas and pull requests are all welcome. Before sending a change, run
`Scripts/test.sh` and try it in the running app; [Developing Louver](docs/DEVELOPMENT.md) has
the details.

## License

Louver is free and open source under the [MIT License](LICENSE). © 2026 Gary O’Neill.

<p align="center">
  <b>Like Louver?</b> <a href="https://github.com/garyoneill/louver/stargazers">Star it on GitHub</a>
  and tell a friend who still drags windows around by hand.
</p>
