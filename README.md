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
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-3b82f6" alt="MIT Licence"></a>
  <a href="https://github.com/garyoneill/louver"><img src="https://img.shields.io/github/stars/garyoneill/louver?style=flat&color=f5b301&label=%E2%98%85%20star" alt="Star Louver on GitHub"></a>
</p>

<p align="center">
  <a href="https://github.com/garyoneill/louver/releases/latest"><b>Download Louver</b></a> ·
  <a href="https://louver.app">louver.app</a> ·
  <a href="docs/GUIDE.md">User guide</a>
</p>

<p align="center">
  <img src="docs/images/keyboard.png" alt="Hold Right Option by itself and every shortcut appears on a picture of your keyboard, each key showing where it puts the window.">
</p>

Louver puts a window in half, a third or a quarter of the screen with one key, and gets you to
any app or window without touching the mouse. It uses the ⌘ and ⌥ keys on the right of your
keyboard, so the ones on the left keep doing what macOS already does. Left ⌘C still copies.

There's nothing to memorise. Hold Right ⌥ on its own and the picture above appears, with every
shortcut on its key.

> ⭐ If Louver saves you a few clicks a day, please star it with the button at the top right of
> this page. It's how other Mac users find it.

## One key for each layout

Hold Right ⌥ and press one key. The keys sit roughly where the window goes:

| Keys | Where the window goes |
|---|---|
| ← → ↑ ↓ | Left, right, top or bottom half |
| Q W E | Left, centre or right third |
| D G | Left or right two-thirds |
| U I J K | The four quarters, in the same square as the keys |
| F | Fill the screen (without a full-screen Space) |
| A, H, X | Almost fill, full height, full width |
| C | Centre |
| S, T | Side by side with the window you used before, or tile your recent windows |
| = and − | Larger and smaller |
| [ and ] | Previous and next display |
| ⌫ | Undo, one step at a time |

You can change any of them, and use Caps Lock as the trigger key instead of Right ⌥.

## Fill the other side, then switch between them

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/snap-assist.png" alt="Snap Assist: after a window is snapped, the free side offers the other windows as numbered cards.">
      <p><b>Snap Assist</b><br>After a snap, the empty side shows your other windows. Press a
      number, use the arrow keys and Return or just click one. Larger and Smaller then resize
      both windows together.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/app-switcher.png" alt="The App Switcher: a row of app icons with Notes selected and its windows listed underneath.">
      <p><b>App Switcher</b><br>Hold Right ⌘ and tap ← or → through your apps, then let go.
      Press ↓ for one of an app's windows, or type part of a name. Apps whose windows are
      minimised or on another desktop are in the list too.</p>
    </td>
  </tr>
</table>

While the App Switcher is open, Q quits the app you're on, H hides it, W closes a window and M
minimises it. It never asks for Screen Recording.

## Learn it in a minute

<img src="docs/images/welcome-tour.png" width="420" align="right" alt="The welcome tour's last page: two large keys, Right Option lit blue and a left arrow, with 'Now press ←' under them and a progress bar for Snap, Switch and Centre.">

The first time you open Louver, a short tour gets it working and then has you try it. It asks
for the one permission Louver needs and opens the right page of System Settings for you.

Then it shows one shortcut at a time on large keys that light up as you press them on your own
keyboard. Snap the tour's window to a side, open the App Switcher and centre the window. Those
are the three things you'll use most.

<br clear="right">

## Or use the mouse

<img src="docs/images/menu-bar-panel.png" width="400" align="right" alt="The menu bar panel: a picture of the screen with the front window on it, snap places below and switches for Drag to Snap, App Switcher and Dim Others.">

Click the menu bar icon and point at a place. A small picture of your screen shows where the
front window will go before you click.

You can also drag a window to an edge or corner of the screen to snap it, with a preview of
where it will land. Hold Right ⌥ to drag a window from anywhere inside it, or right-click and
drag to resize it.

Settings has the rest. Dim Other Windows fades everything except the window you're using.
Right ⌘ ⇧ and an arrow jumps to the nearest window in that direction. You can add gaps between
snapped windows and tell Louver to leave certain apps alone. Raycast, Shortcuts and scripts
can drive it with links such as `louver://snap/left-half`.

<br clear="right">

## Settings that look like the rest of your Mac

<img src="docs/images/settings-shortcuts.png" alt="Settings, on the Shortcuts page: a picture of the keyboard with each shortcut on its key, and the choice of which side keeps the macOS shortcuts.">

Choose which side of the keyboard keeps the macOS shortcuts and Louver's move to the other side
by themselves. The keyboard picture comes in a UK or US layout, in light or dark mode.

## Install

1. Download the `.dmg` from the [latest release](https://github.com/garyoneill/louver/releases/latest).
2. Open it and drag Louver onto Applications. If you open Louver straight from the disk image
   instead, it offers to move itself there.
3. Open Louver from Applications. It's signed and notarised by Apple, so it opens like any
   other app.
4. The welcome tour asks for Accessibility access, which is what lets Louver move windows.
   When macOS asks, choose Open System Settings and switch Louver on.

Louver keeps itself up to date from GitHub Releases. New versions install while you're away
from your Mac, and you can turn that off or install by hand in Settings › About.

You need macOS 13 or later. I've tested it on macOS 26 and 27, so if anything looks wrong on an
older version please [open an issue](https://github.com/garyoneill/louver/issues).

If you'd rather build it yourself, clone the repository and run `Scripts/build.sh`.
[Developing Louver](docs/DEVELOPMENT.md) has the details.

## Privacy

Louver needs one permission, Accessibility, to move windows. It never asks for Screen
Recording. It watches for its own shortcuts and never records or sends what you type.

Once a day it asks GitHub whether there's a newer release, with no identifier and no cookies,
and it downloads updates from GitHub. You can turn the check off in Settings › About. Nothing
else leaves your Mac. There are no analytics and no account.

## More

The [user guide](docs/GUIDE.md) covers every shortcut, the App Switcher's keys, Snap Assist,
settings, `louver://` links and what to do if a shortcut doesn't work.
[Developing Louver](docs/DEVELOPMENT.md) explains how to build it, how it works and how releases
are made, and the [roadmap](ROADMAP.md) lists what might come next.

Bug reports, ideas and pull requests are welcome. Please run `Scripts/test.sh` and try your
change in the app before sending it. [CONTRIBUTING](CONTRIBUTING.md) has the rest.

## Licence

Louver is free and open source under the [MIT License](LICENSE). © 2026 Gary O’Neill.

<p align="center">
  If Louver earns its place in your menu bar, a <a href="https://github.com/garyoneill/louver">star on GitHub</a>
  helps other Mac users find it.
</p>
