<p align="center">
  <img src="docs/logo.png" alt="Kurodeck logo" width="128" height="128">
</p>

<h1 align="center">Kurodeck</h1>

<p align="center">Profile-based window layouts and an app switcher for macOS, driven by hotkeys.</p>

Kurodeck is a menu bar app. Each profile splits a screen with a layout and
places your apps in its regions. One key applies a profile. Within a profile,
an anchor app stays pinned while the switcher cycles the others through a
second region.

## Features

- Profiles that split a screen by a layout and place each app's window in a region, picked by the connected screens.
- A switcher: the `switch` keys show an app in the second region, `maximize` fills the screen with it.
- Slot move: the `move` keys send the focused window of any app to a
  region, and holding their modifiers while dragging a window drops it in the
  region under the pointer.
- Rules that send new windows of other apps to a region as they open.
- A command prompt (`prompt`): type `switch zed`, `apply netrunner` or `move left`, with tab completion.
- A launcher (`launcher`): your installed apps in a list you can type to filter; Return opens one.
- A window picker (`windows`): every window on this Space (minimized ones too) as "App · title", most recent first and leaving out the one you're in, typed to filter like the launcher; Return brings one up, minimized or not.
- A music player (`music`): pick a folder under `~/Music` and it plays, in track order or shuffled. See [Music](#music).
- Find (`find slack`): every open window by its app and title, from the prompt; Return brings it up, minimized or not.
- Split keys (`split left`, `split right`): move the line between the anchor
  and the cycle left and right, kept per profile. The windows on both sides follow.
- Save (`save research`): writes where your windows are now into the config as
  a profile, with custom slots for windows that sit in no region. Comments and order in
  the file stay as they were.
- A key sheet (`keys`, or Keys… in the menu): every key the config binds, on one card.
- Deep dive (`dive`): dims everything but the focused window, following focus until you turn it off.
- An optional glitch flash over the region on each switch (`features.glitch`), skipped under Reduce Motion.
- ICE (`ice`): holds every window Kurodeck placed where it is. Drag
  or resize one away and it snaps back with a red pulse; Kurodeck's own moves
  still work.
- A HUD (`hud`): a bar across a screen, showing
  whatever you list, including your own shell commands. Windows keep clear of
  it, and one that opens under it moves down (or shrinks, without room). See [HUD](#hud).
- Peek: hold a switcher number to look at that app; letting go returns to where you were.
- Flip back to the previous app (`previous`) and undo the last move (`undo`, again to redo).
- An overlay of the regions and their keys while you hold a modifier.
- Config reload on save, hotkey collision checks and keyboard-layout-aware keys.
- A `kurodeck` CLI and `kurodeck://` URLs, for Shortcuts, Raycast and the like.
- Open at login.

## Requirements

- macOS 15 or later
- Accessibility permission, to move windows and read the overlay keys
- To build from source, a Swift 6 toolchain (Xcode or the Command Line Tools)

## Install

### From a release

Download `Kurodeck-<version>.dmg` from
[Releases](https://github.com/madebygrant/kurodeck/releases) and drag
Kurodeck to Applications. The build is Apple Silicon only.

The app is signed ad hoc and not notarized, so macOS blocks the first launch.
Right-click Kurodeck and choose Open, or run:

```sh
xattr -d com.apple.quarantine /Applications/Kurodeck.app
```

Each update has a new ad hoc signature, so macOS drops the Accessibility
grant. Remove Kurodeck from System Settings > Privacy & Security >
Accessibility and grant it again.

To use the CLI, link it onto your `PATH`:

```sh
ln -sf /Applications/Kurodeck.app/Contents/MacOS/Kurodeck ~/bin/kurodeck
```

### From source

```sh
make install IDENTITY="Your Signing Identity"
```

This builds `Kurodeck.app`, copies it to `~/Applications`, links the CLI to
`~/bin/kurodeck` and opens the app. macOS ties the Accessibility grant to the
signing identity, so use a stable one rather than an ad-hoc signature.

## Configure

Copy `config.example.json` to
`~/Library/Application Support/kurodeck/config.json` and edit it. The file is
JSON5, so comments and trailing commas are fine. `make check` validates it,
lists the connected screens, and prints every region's frame and every key.
`make install` (or `make schema` on its own) copies
`Resources/config.schema.json` beside it, and the example's `"$schema"` line
then gives Zed and VS Code completion and typo warnings. A config kept
elsewhere with `KURODECK_CONFIG` needs the schema copied beside it by hand.

A profile is one screen split by a layout. The anchor app takes the first
region; the apps in `cycle` share the second, switched with number keys.
`also` puts other apps anywhere else:

```json5
"profiles": {
  "hardline": {
    "screen": "external", "screens": ["external"],
    "layout": { "split": "columns", "bottom": 0.25 },
    "anchor": "Zed", "cycle": ["heliumDev", "Herdr"],
    "also": { "Ghostty": "bottom", "Slack": "main" },
  },
},
```

| Layout | Regions |
| --- | --- |
| `"halves"` | `left`, `right` |
| `"full"` | `full` |
| `{ split: "columns", ratio, bottom }` | `left`, `right`, and `bottom` when set |
| `{ split: "rows", ratio }` | `top`, `bottom` |

Every profile also has `full` (its screen, for maximize) and a region named
after each screen in the top-level `screens` (`main`, `external`). `anchorSide: "right"`
swaps the anchor to the second region. For anything a layout doesn't cover,
add a custom slot to the top-level `slots` (fractions of a screen) and name it
in `also` or a rule; `save` writes new ones there.

An app is a name as macOS shows it (`"Slack"`), or a key in `apps` for one
that needs more: a window picked by its title, or a browser profile.

`keys` maps modifiers to keys to commands, the same commands the CLI takes.
`"1-9": "switch"` binds switch 1 to switch 9; a range takes `switch` or `move`
and runs low to high:

```json5
"keys": {
  "ctrl+alt": { "1-9": "switch", "left": "cycle -1", "right": "cycle", "f": "maximize", "/": "prompt" },
  "ctrl+alt+cmd": { "j": "apply netrunner", "h": "apply offgrid" },
  "ctrl+alt+shift": { "1-9": "move" },
},
```

`features` turns things on: `ice`, `glitch`, `slotMove` and `dragToSlot` take
true or false, and `peek` and `overlay` take seconds. A key bound to a feature
that's off is an error.

`theme` sets the colours of everything Kurodeck draws. Name a preset (`kuro`,
the gold default, `phosphor`, `synth`, `glacier` or `sodium-rain`), or start
from one and change some colours with hex values:

```json5
"theme": { "base": "glacier", "accent": "#00E5FF", "danger": "#FF5C7A" },
```

The colours are `accent` (lines, highlights, the mark), `onAccent` (text on an
accent fill), `danger`, `muted` (labels), `soft` (ordinary text), `bright` (text that
stands out) and `panel` (backgrounds). Keep `panel` dark: the dive's dimming
is drawn for a dark panel. A changed theme shows on the next reload.

`font` names an installed font family for the HUD and everything else
Kurodeck draws, in place of the bundled Nordwand Mono:
`"theme": { "base": "kuro", "font": "JetBrains Mono" }`. Each weight Kurodeck
uses takes the family's nearest one. A monospaced family keeps numbers from
shifting as they change. A family that isn't installed shows a note, and
Nordwand Mono stays; `kurodeck --check` says so too.

A config from before 0.3 fails to load with a message pointing here. Move it
to this shape by hand; `config.example.json` is the old example rewritten.

## CLI and URLs

The CLI and `kurodeck://` URLs take the same commands:

| CLI | URL |
| --- | --- |
| `kurodeck apply netrunner` | `kurodeck://apply/netrunner` |
| `kurodeck switch 2` or `switch zed` | `kurodeck://switch/2` |
| `kurodeck move 1` or `move left` | `kurodeck://move/1` |
| `kurodeck dive`, `ice`, `hud`, `launcher`, `windows`, `mic` | `kurodeck://dive` and so on |
| `kurodeck music`, `music tracks`, `music toggle`, `next`, `previous`, `shuffle` | `kurodeck://music/next` |
| `kurodeck music play "Liked Songs"`, a full path, or a `.m3u8` | `kurodeck://music/play/Liked%20Songs` |
| `kurodeck find slack general` | `kurodeck://find/slack` |
| `kurodeck split left`, `right`, `reset` | `kurodeck://split/left` |
| `kurodeck save research` | |
| `kurodeck send heliumWork` | |
| `kurodeck set deploy 3`, `clear deploy` | |
| `kurodeck agent running` (from a hook) | |
| `kurodeck keys` (prints them) | `kurodeck://keys` (shows the sheet) |
| `kurodeck cycle -1` | `kurodeck://cycle/-1` |
| `kurodeck maximize`, `previous`, `undo` | `kurodeck://maximize` and so on |
| `kurodeck status` | |
| `kurodeck ping` (exits 0 if the app is running, touching nothing) | |

The command prompt takes the same commands, with tab completion for profile,
app and region names, and window names after `find`. `status` prints in the prompt itself.

`move` sends the focused window, so from a terminal it moves the terminal. To
apply a profile when a Focus turns on, add a Shortcuts automation for that Focus
with an Open URLs action.

Any app can open these URLs, web pages included once you've told the browser to
allow them. The worst one can do is move your windows or start the apps in your
config, `launch` commands included. `save` writes the config, and `set`,
`clear`, `agent` and `send` put text on the bar or move a page between
browser profiles, so those work only from the prompt and the CLI.

## HUD

The HUD is a bar across one screen, or every screen. `items` fill it from the left and `right`
from the right end. With `"screen": "span"` the bar stretches over all your screens:
`items` go on the leftmost screen and `right` on the rightmost, and `middle`
(span only) at the right end of the leftmost screen, where it meets the next;
with one screen, `middle` is left off. Right items that would run into the left
ones are left off too, rather than drawn over them. An item is a built-in's name, or an object to change its
label, format or colour:

```json5
"hud": {
  "position": "bottom",      // top, or a corner (topLeft...) for a small panel
  "screen": "external",      // a `screens` ref, "all" for a bar on each, "span" across them; the first screen if unset
  "reserve": true,           // windows keep clear of the bar; false lets them under
  "hidden": false,           // true starts it hidden until its key or `kurodeck hud`
  "items": [
    "profile", "apps", "ice", "dive",
    { "text": "WAKE UP, NEO", "tone": "muted" },
  ],
  "right": [
    { "shell": "pmset -g batt | grep -o '[0-9]*%'", "label": "BAT", "icon": "battery.75percent", "every": 30 },
    { "item": "date", "format": "EEE dd MMM", "label": "DAY" },
    { "item": "time", "format": "HH:mm" },
  ],
},
```

A top bar sits under the menu bar, a bottom one above the Dock. Showing or
hiding a reserving bar moves only the windows it overlaps. A corner panel lists
`right` after `items`.

Built-ins: `profile` (a gold pill), `app` (the switcher's current app), `apps`
(all of them as numbered tabs, the current one underlined), `ice` and `dive`
(a chip while on, gone while off), `volume` (scroll to change it, click to
mute, right-click for the output menu (see [Menus](#menus)); it follows the volume keys too, and its icon turns to AirPods or headphones while they play), `time`, `date`, `uptime`, `meeting`,
`launcher`, `music` (see [Music](#music)), `airdrop`, `bluetooth`, `mic`,
`awake`, `wifi`, `battery` (its icon follows the charge, a bolt while
charging, a plug when held on the adapter; red at `alertBelow`, 20 unless set,
and under on battery; gone on a Mac without one), `badge` and `agents` (see
[Unread counts](#unread-counts) and [Coding agents](#coding-agents)).
Click a tab in `apps` to switch to it, or scroll over them to cycle. Click
`date` for the rest of today's events and tomorrow's.
Readings with a level draw as a gauge: the figure over twelve ticks lit to the
level. `volume`, `battery` and `wifi` (its signal strength) are gauges; give a
`shell` item `"meter": true` and a percentage it shows (`18%` or `18`) is one
too, anything else staying text. `"alertAbove": 80` on a gauge turns its
figure and the ticks past 80% red; `battery` turns red at `alertBelow`. A
gauge's small labels are 8 points, or `theme.labelSize` (6 to 12).
`date` directly before `time`, in the same module or both outside one, draws as
one clock: the date in grey, then the time; the time's digits turn like a
split-flap board on the minute. Apart, they draw apart. The
track, AirDrop and the next meeting scramble through other glyphs for a moment
as they change, and dropdowns and lists trace their frame and fill in top down
as they open, folding to a line as they close. Reduce Motion in Accessibility
turns those animations off.
With the menu bar set to hide (System Settings > Control Center), a top bar
takes the screen's top edge, and touching that edge slides the menu bar in
over it; macOS doesn't let an app stop that. So the bar moves down with the
menu bar and back up when it hides, covering the top of the window below for
as long as the menu bar would. `"followMenuBar": false` leaves it in place,
under the menu bar.
When Kurodeck starts, and when you unlock the Mac, a bar HUD boots: it draws in from
the left edge of the leftmost screen, and a log under it lists the screens, the
profile, the hotkeys and the permissions the HUD needs. With all of it fine the
log folds away after about a second; anything wrong is red, and the log stays
until you click. Any key skips to the finished bar. With Reduce Motion the bar
just appears, and the log only shows when something's wrong.
`mic` shows the default input, red and MUTED while muted; click it, or bind
the `mic` command to a key, to toggle it. A mic with no mute of its own is
muted by turning its input volume to zero, and unmuting puts the level back.
`awake` keeps the Mac and its display from sleeping while on, as
`caffeinate -d` does, and counts how long; click it to turn it on or off.
`wifi` shows the Wi-Fi icon, NONE when it isn't joined to a network and OFF
when Wi-Fi is off. Click it to turn Wi-Fi off, or back on. Right-click it for
nearby networks, the joined one first with a `●`, and pick one to join; a
network with a password joins only once you've joined it from the Wi-Fi menu,
as Kurodeck never sees passwords. Tab there turns Wi-Fi off too; while it's
off, the right-click offers to turn it on. macOS shows network names only to
apps with Location, so the first right-click asks for it; turned down, it
opens the setting.
`bluetooth` shows how many devices are connected. Click
it for your paired devices, connected ones first with a `●`, and pick one to
connect or disconnect it; the bar shows CONNECTING until it's done, and FAILED
for a few seconds if it couldn't. The first time, macOS asks to let Kurodeck
use Bluetooth; turned down, the item shows NO ACCESS and a click opens the setting.
`airdrop` shows who can AirDrop to you; click it to switch between Everyone
and Contacts Only (from Off, it goes to Everyone). Half a second after your
last click it restarts macOS's `sharingd` to apply the change, once however
many times you clicked, which briefly interrupts AirDrop and Handoff,
and it doesn't turn Wi-Fi or Bluetooth on. Click `launcher` for a
list of the apps in `~/Applications`, and in `/Applications` and
`/System/Applications` with their `Utilities` folders. Type to filter it (every word must match, names starting
with what you typed first), then click an app or pick one with the arrows and
Return; Esc closes it. Bind `launcher` to a key to open the same list
without the mouse: under the bar's `launcher` item while the HUD shows it,
otherwise near the top of the screen with the pointer.
Click the Kurodeck mark at the bar's left end for the power arc (see
[Menus](#menus)): Lock, Sleep, Theme and Config on the inner ring, Quit all,
Restart and Shut down on the outer one, which you hold to confirm. Theme lists the presets and writes the
one you pick to the config's `theme` (or its `base`, if `theme` sets colours of
its own, which stay), and the bar scrambles into the new colours. Each app quits as with Cmd-Q, so one with unsaved work
asks first; Finder and Kurodeck stay. A restart or shutdown waits until every
app has gone, so none of them reopens at the next login (Finder's windows and
Kurodeck itself may). On a bar, the boot log comes back listing each app as it
closes, and the bar sweeps away before the Mac goes off. While it waits, the
mark's arc shows only Cancel; after 30 seconds it gives up, with the apps still
open in red on the log (or a note naming them, without a bar). macOS asks once to
let Kurodeck control System Events, which does the restart or shutdown.
`meeting` is the event on now or next today, from the accounts in the
Calendar app (macOS asks for access once): it counts down and turns red
`alertBefore` minutes out (5 unless set), and a click joins its Zoom, Meet
or Teams call, or opens Calendar when there's none. Its `format` is for the start time of a later meeting.
`format` is a [date format pattern](https://www.unicode.org/reports/tr35/tr35-dates.html#Date_Field_Symbol_Table).
A `shell` line shows the first line its command prints, rerun every `every`
seconds (10 by default) and given up on after 5. Output starting with `!` shows
red, without the `!`, so a command can flag MUTED or OFF; empty output shows
just the icon. `tone` is `plain` (the default), `bright`, `accent`, `alert` or
`muted`. On the bar, `icon` (an [SF Symbol](https://developer.apple.com/sf-symbols/)
name, such as `wifi`, or one Kurodeck draws: `kurodeck.bluetooth`,
`kurodeck.airdrop` or `kurodeck.slack`) replaces the label; the built-ins have their own. Without
`items` it shows profile, app and ice, with date and time on the right.

Bar items can act. `click` runs a command on a click, `scroll` runs one per
scroll step with `$DELTA` set to 1 (up) or -1 (down), and `popup` shows a
command's output in a dropdown under the item, `key: value` lines in two
columns; click the item again or anywhere else to close it. After a `click` or
`scroll`, the item's own `shell` runs again so it shows the change at once:

```json5
{ "shell": "brightness -l | awk '/brightness/ { printf \"%d%%\", $4 * 100; exit }'", "icon": "sun.max",
  "scroll": "brightness $(brightness -l | awk -v d=$DELTA '/brightness/ { print $4 + d * 0.05; exit }')" },
{ "shell": "…", "icon": "wifi", "popup": "\"$HOME/Library/Application Support/kurodeck/scripts/wifi.sh\"" },
```

Longer commands are easier to keep as scripts beside the config, as above.

### Quiet items

`hideWhen` takes an item off the bar while its value matches, so it shows
only when it has something to say. It takes a test on a number, `"< 80"`,
`"<= 80"`, `"> 0"` or `">= 5"` (a `%` on the value is fine), or a value
matched whole, ignoring case: `"0"`, `"ON"`. Once on the bar an item stays at
least 10 seconds, so a value hovering at the line doesn't make the items
beside it jump. A shell item with `hideWhen` stays off until its first output.

```json5
{ "shell": "…/cpu.sh", "label": "CPU", "icon": "cpu", "meter": true, "hideWhen": "< 80" },
{ "item": "mic", "hideWhen": "ON" },    // only while muted
```

### A quiet bar

`"quiet": true` on `hud` draws items at their normal reading as shapes, without
words: a gauge as its ticks, and an item that's on or off (AirDrop on
Contacts, the mic on, awake off, music stopped or paused, a meeting more than
an hour away) as a square, lit or dim. Off normal, an item speaks as before:
volume or the mic muted, AirDrop on Everyone, a low battery, a meeting within
the hour, running agents. Changing the volume shows its figure over the ticks
until 2 seconds after the last change. New mail and finished agents speak for a minute,
then rest as a lit square until they change again. The time, profile, apps,
Bluetooth and anything with its own `click` or `popup` always speak.

`quietWhen` rests one item while its value matches, whether `quiet` is on or
not; it takes the same tests as `hideWhen`, and once speaking an item holds
10 seconds:

```json5
{ "push": "build", "quietWhen": "OK" },    // a square until a build fails
```

### Modules

On a bar, a module frames items, under a name of up to 5 letters stood on end
at its left if you give it one (`{ "items": [...] }` alone is just the frame). Its frame lights green for news inside (new mail, agents) and red
for an alert (anything red in it), and is a faint outline otherwise. Items
keep their own clicks. `"fold": true` shrinks a module to its name while
everything in it rests. A module holds items, not other modules.

```json5
"middle": [
  { "module": "SIG", "items": ["meeting", "agents", { "item": "badge", "app": "Mail" }] },
  { "module": "AUD", "items": ["mic", "volume", "music"] },
],
"right": [
  { "module": "LINK", "items": ["wifi", "bluetooth", "airdrop"] },
  { "module": "TIME", "items": ["date", "time"] },
],
```

### Two screens

With `"screen": "span"`, the screen holding the focused window has the lit
bar: the other dims, red items and the time aside. Clicking a dimmed bar lights
it until focus moves to another screen. `"dimUnfocused": false` keeps every bar
lit.

### Edge light

Three signals light the screens' edges, over everything and taking no clicks:
a red line along the top of every screen while an app records from the mic and
it isn't muted; every screen's frame breathing green from a minute before a
meeting until two minutes after it starts (with a `meeting` item on the bar);
and the built-in screen's bottom edge as a red line as long as the charge, off
the adapter at the battery's `alertBelow` (20% unless set). Reduce Motion keeps
the frame still. Each can be turned off:

```json5
"edges": { "onAir": true, "meeting": true, "battery": false },
```

### Pushed values

A `push` item shows whatever a script last sent it, and nothing until then:

```json5
{ "push": "deploy", "label": "DEPLOY", "icon": "shippingbox" },
```

```sh
kurodeck set deploy 3 LEFT     # shows DEPLOY 3 LEFT
kurodeck set deploy '!FAILED'  # red, as with shell items
kurodeck clear deploy          # off the bar
```

Only the first line of a value shows. Values outlast a config reload, but not
Kurodeck quitting.

### Unread counts

`badge` shows an app's Dock badge, read every `every` seconds (5 unless set),
and is gone while the app has none. A click opens the app. `app` is the name
under its Dock icon:

```json5
{ "item": "badge", "app": "Wrenfold", "label": "MAIL", "icon": "envelope.fill" },
{ "item": "badge", "app": "Slack", "icon": "kurodeck.slack" },
```

### Coding agents

`agents` counts coding agent sessions as their hooks report them: `1 WAITING`
in red, `2 RUNNING` in the accent colour, `1 DONE` for `doneFor` seconds after
one finishes (60 unless set). A click lists the sessions by folder; picking
one focuses the window it runs in, found by walking up from the agent's
process to the first app with a window, and preferring the window whose title
names the folder. An agent under a detached server (Herdr, tmux) has no such
app above it, so `app` names the one to bring forward instead:

```json5
{ "item": "agents", "app": "Herdr", "doneFor": 60 },
```

While any session runs, a line scans along the bar's edge, and the edge pulses
red once as a session starts waiting. `"agentMotion": false` under `hud` keeps
it still, as does Reduce Motion. `kurodeck status` lists the sessions as
reported, to check the hooks.

For Claude Code, and the apps that run it (Lares, Zed's Claude agent), add
these to `hooks` in `~/.claude/settings.json`. Each reads the session from the
hook's JSON, never waits on Kurodeck, and exits quietly when it isn't running:

```json
"UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "~/bin/kurodeck agent running", "timeout": 5 }] }],
"PostToolUse": [{ "matcher": "*", "hooks": [{ "type": "command", "command": "~/bin/kurodeck agent running", "timeout": 5 }] }],
"Notification": [{ "matcher": "permission_prompt|elicitation_dialog",
                  "hooks": [{ "type": "command", "command": "~/bin/kurodeck agent waiting", "timeout": 5 }] }],
"Stop": [{ "hooks": [{ "type": "command", "command": "~/bin/kurodeck agent done", "timeout": 5 }] }],
"SessionEnd": [{ "hooks": [{ "type": "command", "command": "~/bin/kurodeck agent end", "timeout": 5 }] }]
```

Claude Code has no hook for an approved permission, so a session stays
WAITING through the command you approved and turns RUNNING when it finishes.

Another agent can report with `kurodeck agent <running|waiting|done|end>
<session> <folder> [pid]`. A session whose process has gone is dropped; one
reported without a pid is dropped after 6 hours with no word.

### Browser profiles

An `apps` entry can carry a `tag` and a `color`, to tell two windows of one
browser apart. The tag shows as a chip on its `apps` tab, and switching to it
flashes a thin border in the colour over its slot:

```json5
"heliumDev":  { "app": "Helium", "titleSuffix": "Development", "profileDir": "Default", "tag": "DEV", "color": "#5CC8FF" },
"heliumWork": { "app": "Helium", "titleSuffix": "Work", "profileDir": "Profile 1", "tag": "WORK", "color": "#FFB347" },
```

`send heliumWork` opens the page in the browser's front window in that entry's
`profileDir`. Bind it to a key, as `"w": "send heliumWork"`. It reads the page
by AppleScript, so macOS asks once to let Kurodeck control the browser.

## Menus

A click or right-click on a bar item opens its menu as a panel under it. From
the top: the menu's path, with a prompt when it filters; what the menu controls,
if anything (the music card, or the output level); the rows; and the keys it
takes, drawn as key caps. A row has a light for what's on, numbers for a queue,
an icon, a second line, and a reading on the right. The arrows move, Return picks,
Esc closes, and a click picks too.

Menus of names filter as you type: the launcher, apps, windows, Wi-Fi networks,
coding agents, music folders and the queue. Every word must appear, and names
starting with what you typed come first. Short menus don't filter, so their
letter keys can act: in the output menu M mutes the mic.

Right-click `volume` for the output menu: a meter of the level (MUTED or FIXED
when it can't be changed), then the outputs grouped under Headphones, Speakers,
Displays and Other, the one in use lit and those with a fixed level marked, and
the mic under Input. Return switches output, Left and Right step the level, M
mutes or unmutes the mic, and picking the mic's row does the same. The meter
follows the volume keys while it's open.

The mark opens an arc instead: two rings, flush with the screen's edge, each
segment numbered. Up and Down change ring, Left and Right move along it, 1 to 7
jump, Return acts and Esc closes; a click works too. Quit all, Restart and Shut
down are held to confirm: hold Return or the mouse for 1.5 seconds while the
edge fills red, and a card says what will happen ("Quits 6 apps first").
Letting go early cancels.

## Music

`music` plays a folder of audio files (MP3, AAC and ALAC in M4A, FLAC, WAV, AIFF, CAF),
one after another, and stops after the last. Pick the folder from a list of the
folders in `root`, typed to filter like the launcher; the first row plays
everything under `root`. Files play in path order, so an album keeps its track
order, and subfolders such as discs follow each other.

```json5
"music": { "root": "~/Music", "shuffle": false },   // both optional; root is a full path or starts with ~
"keys": { "ctrl+alt": { "m": "music", "p": "music toggle", "[": "music previous", "]": "music next" } },
```

`music` picks a folder, `music tracks` lists what's queued, `music toggle` plays or pauses (asking for a folder if
there's none yet, and starting over after the last track), `music next` and
`music previous` skip (previous starts the track over if it's more than 3
seconds in), and `music shuffle`
shuffles what comes after the current track, or puts it back in order.
`music play <folder>` plays a folder under `root` without the list, `music
play Artist/Album` one further down. It also takes an `.m3u8` or `.m3u`
playlist, played in its own order, with entries relative to the playlist's
folder. The CLI also takes a full path anywhere; a URL only reaches what's
under `root`. On the
HUD, the `music` item shows the track: click it to play or pause, scroll it to
skip, and right-click it to list the queue. Over the list, a card shows the
cover, title, artist and album, the track's progress and buttons to go back,
play or pause, and skip; it keeps time while open. The list is in play order,
numbered, and opens at the playing track, NOW, with the rest marked by how far
away they are (+1, −2). It filters as you type; Return plays a track, Shift-Return
plays it next, Tab turns shuffle on or off, and Shift-Tab goes back to the folders.
Before anything is queued, right-click picks a folder. Saving the config doesn't stop
the music.

While a folder is queued, the track shows in Control Center's Now Playing,
with the title, artist, album and cover from the file's own tags (or the file
and folder names), and the keyboard's media keys (and headphone buttons) play,
pause and skip it. Before you pick a folder, or after one with nothing to play,
they stay with whichever player had them.

## Development

```sh
make test   # run the KurodeckCore tests
make icon   # regenerate Resources/AppIcon.icns
```

The tests cover KurodeckCore. The macOS side (`Sources/Kurodeck`) has none, so
after changing it, check these by hand on the installed app:

- Peek: hold a switcher number past `features.peek`, let go of the modifiers
  before the number, and the previous app comes back.
- Launch guard: with an app's window on another Space, a key that would open a
  second one shows an alert instead, and a sibling's window (Helium Work)
  doesn't block another (Helium Development).
- Drag: hold the move keys' modifiers mid-drag and the regions show; let go over one.
- Prompt: the `prompt` key, type, Tab, Return; the app you were in keeps focus.
- Font: the prompt and overlay draw in Nordwand Mono.
- ICE: `kurodeck ice`, drag a placed window away and let go; it snaps back
  with a red pulse. A switch still moves windows.
- HUD bar: spans its screen, the time ticks, and a `shell` item fills in.
- HUD space: `kurodeck hud` off and on; only windows under the bar shrink and
  grow back, the rest stay put, and undo still works.
- HUD hover and scroll: an item with actions washes gold under the pointer and
  keeps it through the clock's tick; scrolling volume moves in small, smooth
  steps and follows the volume keys.
- HUD popup: opens under Wi-Fi; a click on the item, on empty bar or in
  another app closes it.
- HUD with `"reserve": false`: clicks on empty bar reach the window beneath.
- Reload: with ICE armed and the HUD hidden, save the config; both stay so.
- HUD tabs: clicking a tab switches to it; scrolling over the tabs cycles.
- HUD launcher: typing filters straight away without the frontmost app
  losing focus, the arrows move the selection and keep it in view, Return or a
  click opens the app and closes the list, Esc closes it, and it scrolls past
  24 apps. Its key opens it under the bar item with typing in the filter
  straight away, again closes it, and with the HUD hidden it opens near the
  top of the screen with the pointer.
- Music: a picked folder plays and the bar shows the track, with level bars
  that move with the sound; it moves on at the
  end of each, a click pauses, a swipe skips one track, a right-click opens the
  folder list, and saving the config keeps it playing. The media keys play,
  pause and skip it, and Control Center shows the track, album and time.
- Agenda: clicking the date lists today's and tomorrow's events, all-day ones
  included; a second click closes it.
- Meeting: first run asks for calendar access; with an event on today, it
  shows, and a click opens the call.
- Find: `find` + a few letters lists windows from every app; Return focuses one,
  and a minimized one comes back up.
- Split: the split keys move the windows on both sides, Ghostty included, and a
  config reload keeps the line.
- Key sheet: the `keys` key shows it centred on the pointer's screen; any key or
  click closes it.

Publishing a GitHub release runs `.github/workflows/release-dmg.yml`, which
builds the app and attaches the DMG to the release.

## License

[MIT](LICENSE). Kurodeck ships [Nordwand Mono](https://github.com/tywr/Nordwand-Mono)
by Tanguy Vivier under the SIL Open Font License 1.1, in `Resources/Fonts` with
its licence.
