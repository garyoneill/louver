# Contributing to Louver

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

**Reporting a problem:** open an [issue](https://github.com/garyoneill/louver/issues/new/choose).
The form asks for your macOS version and keyboard, because most shortcut problems depend on
them.

**Sending a change:**

1. Build with `Scripts/build.sh` and try the change in the running app.
2. Run `Scripts/test.sh`. It compiles and runs the two test programs in `Tests/`; no Xcode
   test target is needed.
3. Keep Settings text to one line at the window's normal width, and match the plain wording
   the app already uses.
4. Open a pull request that says what changed and how you tried it.

[Developing Louver](docs/DEVELOPMENT.md#sending-a-change) has the details: how it works inside,
debug links, and rendering every screen offscreen.

By contributing you agree that your work is released under the [MIT License](LICENSE).
