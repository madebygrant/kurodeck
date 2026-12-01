<p align="center">
  <img src="docs/logo.png" alt="Tessera logo" width="128" height="128">
</p>

<h1 align="center">Tessera</h1>

<p align="center">Profile-based window layouts and an app switcher for macOS, driven by hotkeys.</p>

Tessera is a menu bar app. You define slots (fractions of a named screen) and
profiles that place your apps into them. One key applies a profile. Within a
profile, an anchor app stays pinned while the switcher cycles the others
through a second slot.

## Features

- Profiles that place each app's window in a slot, picked by the connected screens.
- A switcher: `keys.switcher` + 1..N shows an app in the other slot, `F` maximizes it.
- Slot move: `keys.slotMove` + 1..N sends the focused window of any app to a
  slot, and holding `keys.slotMove` while dragging a window drops it in the slot
  under the pointer.
- Rules that send new windows of other apps to a slot as they open.
- A command prompt (`keys.prompt`): type `switch zed`, `apply netrunner` or `move left`, with tab completion.
- Deep dive (`keys.dive`): dims everything but the focused window, following focus until you turn it off.
- An optional glitch flash over the slot on each switch (`glitch`), skipped under Reduce Motion.
- Peek: hold a switcher number to look at that app; letting go returns to where you were.
- Flip back to the previous app (`keys.previous`) and undo the last move (`keys.undo`, again to redo).
- An overlay of the slots and their keys while you hold a modifier.
- Config reload on save, hotkey collision checks and keyboard-layout-aware keys.
- A `tessera` CLI and `tessera://` URLs, for Shortcuts, Raycast and the like.
- A Sketchybar item, and windows kept clear of Sketchybar's bar without an inset.
- Open at login.

## Requirements

- macOS 15 or later
- Accessibility permission, to move windows and read the overlay keys
- To build from source, a Swift 6 toolchain (Xcode or the Command Line Tools)

## Install

### From a release

Download `Tessera-<version>.dmg` from
[Releases](https://github.com/madebygrant/tessera/releases) and drag
Tessera to Applications. The build is Apple Silicon only.

The app is signed ad hoc and not notarized, so macOS blocks the first launch.
Right-click Tessera and choose Open, or run:

```sh
xattr -d com.apple.quarantine /Applications/Tessera.app
```

Each update has a new ad hoc signature, so macOS drops the Accessibility
grant. Remove Tessera from System Settings > Privacy & Security >
Accessibility and grant it again.

To use the CLI, link it onto your `PATH`:

```sh
ln -sf /Applications/Tessera.app/Contents/MacOS/Tessera ~/bin/tessera
```

### From source

```sh
make install IDENTITY="Your Signing Identity"
```

This builds `Tessera.app`, copies it to `~/Applications`, links the CLI to
`~/bin/tessera` and opens the app. macOS ties the Accessibility grant to the
signing identity, so use a stable one rather than an ad-hoc signature.

## Configure

Copy `config.example.json` to
`~/Library/Application Support/tessera/config.json` and edit it. The file is
JSON5, so comments and trailing commas are fine. `make check` validates it and
lists the connected screens.

## CLI and URLs

The CLI and `tessera://` URLs take the same commands:

| CLI | URL |
| --- | --- |
| `tessera apply netrunner` | `tessera://apply/netrunner` |
| `tessera switch 2` or `switch zed` | `tessera://switch/2` |
| `tessera move 1` or `move leftHalf` | `tessera://move/1` |
| `tessera dive` | `tessera://dive` |
| `tessera cycle -1` | `tessera://cycle/-1` |
| `tessera maximize`, `previous`, `undo` | `tessera://maximize` and so on |
| `tessera status`, `push` | |

The command prompt takes the same commands, with tab completion for profile,
app and slot names. `status` prints in the prompt itself.

`move` sends the focused window, so from a terminal it moves the terminal. To
apply a profile when a Focus turns on, add a Shortcuts automation for that Focus
with an Open URLs action.

Any app can open these URLs, web pages included once you've told the browser to
allow them. The worst one can do is move your windows or start the apps in your
config, `launch` commands included.

## Sketchybar

`sketchybar/items/tessera.sh` and `sketchybar/plugins/tessera.sh` add a bar item
that shows the current app and profile and cycles apps on scroll.

## Development

```sh
make test   # run the TesseraCore tests
make icon   # regenerate Resources/AppIcon.icns
```

The tests cover TesseraCore. The macOS side (`Sources/Tessera`) has none, so
after changing it, check these by hand on the installed app:

- Peek: hold a switcher number past `peek.after`, let go of the modifiers
  before the number, and the previous app comes back.
- Launch guard: with an app's window on another Space, a key that would open a
  second one shows an alert instead, and a sibling's window (Helium Work)
  doesn't block another (Helium Development).
- Bar: `brew services restart sketchybar`; within a few seconds, windows sit
  below the bar again.
- Drag: hold `keys.slotMove` mid-drag and the slots show; let go over one.
- Prompt: `keys.prompt`, type, Tab, Return; the app you were in keeps focus.
- Font: the prompt and overlay draw in Nordwand Mono.

Publishing a GitHub release runs `.github/workflows/release-dmg.yml`, which
builds the app and attaches the DMG to the release.

## License

[MIT](LICENSE). Tessera ships [Nordwand Mono](https://github.com/tywr/Nordwand-Mono)
by Tanguy Vivier under the SIL Open Font License 1.1, in `Resources/Fonts` with
its licence.
