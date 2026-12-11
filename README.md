<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Louver's icon">
</p>

<h1 align="center">Louver</h1>

<p align="center">
  <b>Snap windows and switch apps without leaving the keyboard.</b><br>
  A free and open source window manager for macOS.
</p>

<p align="center">
  <a href="https://github.com/garyoneill/louver/releases/latest/download/Louver-1.0.dmg"><img src="https://img.shields.io/badge/Download_for_macOS-2f6df6?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>
  <a href="https://github.com/garyoneill/louver/stargazers"><img src="https://img.shields.io/github/stars/garyoneill/louver?style=for-the-badge&logo=github&logoColor=white&label=Stars&color=2f6df6&labelColor=24292f" alt="GitHub stars"></a>
  <br>
  <a href="https://buymeacoffee.com/garyoneill"><img src="https://img.shields.io/badge/Buy_me_a_coffee-24292f?style=for-the-badge&logo=buymeacoffee&logoColor=FFDD00" alt="Buy me a coffee"></a>
  <a href="https://x.com/garyoneill"><img src="https://img.shields.io/badge/Follow_on_X-24292f?style=for-the-badge&logo=x&logoColor=white" alt="Follow on X"></a>
  <br>
  <sub>Like it? Click <b>☆ Star</b> at the top right of this page.</sub>
</p>

<p align="center">
  <a href="https://github.com/garyoneill/louver/releases/latest"><img src="https://img.shields.io/github/v/release/garyoneill/louver?style=for-the-badge&label=version&color=2f6df6&labelColor=24292f" alt="Version"></a>
  <a href="#install"><img src="https://img.shields.io/badge/macOS-13%2B-2f6df6?style=for-the-badge&labelColor=24292f" alt="macOS 13 or later"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-2f6df6?style=for-the-badge&labelColor=24292f" alt="MIT Licence"></a>
</p>

<p align="center">
  <a href="#one-key-for-each-layout">Features</a> ·
  <a href="#install">Install</a> ·
  <a href="docs/GUIDE.md">User Guide</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://louver.app">louver.app</a>
</p>

<br>

<p align="center">
  <img src="docs/images/keyboard.png" alt="Hold Right Option by itself and every shortcut appears on a picture of your keyboard, each key showing where it puts the window.">
</p>

Louver puts a window in half, a third or a quarter of the screen with one key, and gets you to
any app or window without touching the mouse. It uses the ⌘ and ⌥ keys on the right of your
keyboard, so the ones on the left keep doing what macOS already does. Left ⌘C still copies.

There's nothing to memorise. Hold Right ⌥ on its own and the picture above appears, with every
shortcut on its key.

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

## Fill the other side with Snap Assist

After a snap, the empty side shows your other windows. Press a number, use the arrow keys and
Return or just click one. That's a split screen in two keystrokes, and Larger and Smaller then
resize both windows together.

<p align="center">
  <img src="docs/images/snap-assist.png" width="560" alt="Snap Assist: after a window is snapped, the free side offers the other windows as numbered cards.">
</p>

## Switch apps with your right hand

Hold Right ⌘ and tap ← or → through your apps, then let go. Press ↓ for one of an app's windows,
or type part of a name. Apps whose windows are minimised or on another desktop are in the list
too. While it's open, Q quits the app you're on, H hides it, W closes a window and M minimises
it. It never asks for Screen Recording.

<p align="center">
  <img src="docs/images/app-switcher.png" width="560" alt="The App Switcher: a row of app icons with Notes selected and its windows listed underneath.">
</p>

## Learn it in a minute

The first time you open Louver, a short tour gets it working and then has you try it. It asks
for the one permission Louver needs and opens the right page of System Settings for you. Then it
shows one shortcut at a time on large keys that light up as you press them on your own keyboard.

<p align="center">
  <img src="docs/images/welcome-tour.png" width="480" alt="The welcome tour's last page: two large keys, Right Option lit blue and a left arrow, with 'Now press ←' under them and a progress bar for Snap, Switch and Centre.">
</p>

## Or use the mouse

Click the menu bar icon and point at a place. A small picture of your screen shows where the
front window will go before you click. You can also drag a window to an edge or corner of the
screen to snap it, or hold Right ⌥ to drag a window from anywhere inside it and right-click and
drag to resize it.

<p align="center">
  <img src="docs/images/menu-bar-panel.png" width="360" alt="The menu bar panel: a picture of the screen with the front window on it, snap places below and switches for Drag to Snap, App Switcher and Dim Others.">
</p>

## Settings that look like the rest of your Mac

Choose which side of the keyboard keeps the macOS shortcuts and Louver's move to the other side
by themselves. You can also dim every window except the one you're using, add gaps between
snapped windows and tell Louver to leave certain apps alone.

Raycast, Shortcuts and scripts can drive Louver with links, for example
`louver://snap/left-half`.

<p align="center">
  <img src="docs/images/settings-shortcuts.png" width="760" alt="Settings, on the Shortcuts page: a picture of the keyboard with each shortcut on its key, and the choice of which side keeps the macOS shortcuts.">
</p>

## Install

1. [Download Louver-1.0.dmg](https://github.com/garyoneill/louver/releases/latest/download/Louver-1.0.dmg)
   from the latest release.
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

## Questions

<details>
<summary><b>A shortcut does nothing. What should I check?</b></summary>
<br>

Make sure Louver is switched on in System Settings › Privacy & Security › Accessibility, and
that the app in front isn't in Settings › Ignored Apps. If a password field has the focus,
macOS keeps every key to itself until you leave it. The
[user guide](docs/GUIDE.md) has a longer list.
</details>

<details>
<summary><b>My keyboard types characters with Right ⌥. Can I use another key?</b></summary>
<br>

Yes. Settings › Shortcuts lets you change every shortcut and use Caps Lock as the trigger key
instead. On keyboards where ⌥ types letters, the welcome tour offers this in one click.
</details>

<details>
<summary><b>Does it work with more than one display?</b></summary>
<br>

Yes. Hold Right ⌥ and press [ or ] to send the front window to the previous or next display.
Every other layout works on whichever display the window is on.
</details>

<details>
<summary><b>How do I remove Louver?</b></summary>
<br>

Click the menu bar icon and choose Quit Louver, then drag Louver from Applications to the Bin.
You can also remove it from the Accessibility list in System Settings.
</details>

## Contributing

Bug reports, ideas and pull requests are welcome. Please run `Scripts/test.sh` and try your
change in the app before sending it. [CONTRIBUTING](CONTRIBUTING.md) has the rest, and the
[roadmap](ROADMAP.md) lists what might come next.

## Support Louver

Louver is free. If it earns its place on your Mac, click **☆ Star** at the top right of this
page so other Mac users can find it. A coffee helps keep it going, and you can also follow me
on X.

<p align="center">
  <a href="https://buymeacoffee.com/garyoneill"><img src="https://img.shields.io/badge/Buy_me_a_coffee-24292f?style=for-the-badge&logo=buymeacoffee&logoColor=FFDD00" alt="Buy me a coffee"></a>
  <a href="https://x.com/garyoneill"><img src="https://img.shields.io/badge/Follow_on_X-24292f?style=for-the-badge&logo=x&logoColor=white" alt="Follow on X"></a>
</p>

## Licence

Louver is free and open source under the [MIT License](LICENSE). © 2026 Gary O’Neill.
