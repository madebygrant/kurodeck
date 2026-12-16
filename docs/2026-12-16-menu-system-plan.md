# Wave plan: the combined menu system

Checked against `6feb155` on 2026-12-16

**Source:** the design canvas (https://claude.ai/artifact/PwEmofFg4RZpu8YwYZwisU), version `1797393667-614c`, mainly board F · Combined system, with boards A, B, D and E for detail. The item IDs below (F.rows, D.meter and so on) mean board F's rows, board D's meter, etc. If the canvas or `main` has moved on since then, re-check before starting a wave. Line numbers are hints.

**Already done (before this plan):**
- Action rows drop out of a filter (the `actions:` parameter of `pickerMatches`).
- The list opens on a chosen row.
- Only on-screen rows have views, so long lists are fast.
- The queue shows song names, plays the file you picked, and is titled "QUEUE · …".
- AirPods and other headphones are detected.

Today the engine sends every menu to the window code as a list of strings: a tab marks right-hand text and an empty string draws a divider (`Engine.togglePicker`, `Engine.swift:629`; `Picker`, `HudWindow.swift:~1097`). That format can't carry a status light, a second line, live readings or key actions. Every wave depends on replacing it first.

## Wave 1: A real menu model in the core, with no visible change [done 2026-12-16]
**Why first:** every later wave needs rows that carry more than one string, and porting all 13 menus is safe now that the look isn't changing at the same time. Size: large.

- **1.1** Add the menu types to the core module: a `Menu` with a path, whether it filters, rows, the row to open on, keys and an optional instrument. A row has a marker (number, light on or off), icon, name, second line, right-hand readings, tone (plain, current, danger), and whether it needs a hold. Also dividers and section headings. Source: F, the four layers and "one shape".
- **1.2** Replace `togglePicker(_:_:under:preselect:actions:)` on the platform protocol with `toggleMenu(_ menu: Menu, under:)`, plus `updateMenu` for live content (the protocol is at `Platform.swift:283`). Update the test fake to match.
- **1.3** Add a key event, `.menuKey(id)`, so keys in the footer reach the engine the way `.picked` does today.
- **1.4** Port all 13 menus to the new model, with the same content and order as today: launcher, windows, agents, Bluetooth, Wi-Fi, Wi-Fi off, output, theme, power, the restart/shut down confirmation, cancelling a pending power-off, music folders, and the queue (`Engine.swift:409-625`, `Agents.swift:83`, `Music.swift:104-132`). For this wave the window code draws the new model exactly as it draws today.
- **1.5** Choose filtering per menu instead of by row count. Filter: launcher, windows, agents, music folders, queue, Wi-Fi. Never filter: output, Bluetooth, theme, power, confirmations (F, "Filter · by what it lists"). Replaces the "9 rows or more" rule at `HudWindow.swift:1121`. `[risk: visible]`: a Bluetooth list of 9 or more devices loses its filter.
- **1.6** Tests: one per menu asserting its rows, markers and filter flag, built from the existing tests in `MusicTests` and `IceHudTests` that check picker contents.

**Exit criterion:** `make test` passes with every menu built through `Menu`. Each menu, opened in the installed app, looks and behaves exactly as it did at `6feb155`.

## Wave 2: The panel frame [done 2026-12-16]
**Why here:** the four-layer frame is what every later wave draws into. Doing it once for all menus keeps them consistent, and it can only start once rows carry structure (wave 1). Size: large.

- **2.1** Make every panel 360 px wide and keep the cut corners and outline (F rules; `HudPopup.chrome`, `HudWindow.swift:1041`). `[risk: visible]`
- **2.2** Header: the path (`queue/dune`, `output`, `wifi`), plus the prompt with a block cursor and a match count ("3 / 22") when the menu filters (A header). Replaces the mark, the title and the "type to filter" line. `[risk: visible]`
- **2.3** Rows: marker column, icon, name, optional second line and right-hand readings. The current row gets the tinted wash, danger rows are red (D, F). Row heights grow to fit the second line, so the visible-rows code needs to handle mixed heights. `[risk: visible]`
- **2.4** Highlight the letters a filter matched, in the accent colour with an underline (A). The core's matching needs to return which letters matched.
- **2.5** Footer: the menu's key hints drawn as key caps (A, F "04 Keys"). It stays empty until wave 3 adds keys.
- **2.6** Group rows under headings: output by Headphones, Speakers and Displays (D), Wi-Fi by Current and Nearby (plan author's addition, following D's row rule).

**Exit criterion:** all 13 menus open in the new frame, checked with one screenshot each. Arrows, Return, Esc, filtering and clicking work as before.

## Wave 3: Actions become keys [done 2026-12-16]
**Why here:** the footer exists now (2.5), so action rows can leave the list without anything becoming unreachable. This must land before the instruments, which assume the actions have moved out of the rows. Size: medium.

- **3.1** Queue: ⇥ toggles shuffle. Remove the "◂ Folders" and "Shuffle" rows and the `tracksHead` offset (`Music.swift:96-150`). `[risk: visible]`
- **3.2** Queue: a key back to the folders. The design uses `/`, but in a filtering list `/` would be typed into the filter. **Decision needed:** ⇧⇥, ⌘←, or catch `/` only while the filter is empty.
- **3.3** Queue: ⇧↵ plays the selected track next. This is a new feature: move that file to just after the current track (A footer).
- **3.4** Output: ←→ changes the level in 5% steps, and `m` mutes or unmutes the mic (D, F).
- **3.5** Wi-Fi: "Turn Wi-Fi off" moves from the last row to a key (`Engine.swift:622`). **Decision needed:** which key. `[risk: visible]`
- **3.6** Tests for each key action through `.menuKey`.

**Exit criterion:** no menu has an action row. Every action from `6feb155` is still reachable by a key shown in its footer, and tests cover each one.

## Wave 4: Instruments [done 2026-12-16]
**Why here:** they need the frame (wave 2) and the keys (wave 3), and they're the first content that changes while a menu is open, which needs `updateMenu` from 1.2. Size: large.

- **4.1** Platform data, added only to the core's protocol and the Mac code: the playing track's length (`AudioPlayer.duration`, `AudioPlayer.swift:35`), its cover art from the existing cache (`MacPlatform.swift:846`), and each output's kind (headphones, speakers or display) and whether its level is fixed, building on the existing headphones detection.
- **4.2** Music card: cover art (or the rings pattern when there's none), song name, artist · album from tags, a 32-step progress bar, elapsed and total time, and previous/pause/next buttons that do the same as the keys (B, F). `[risk: visible]`
- **4.3** Update the card and the queue's current row while the menu is open: once a second for progress, and on track changes, with the distances (−1, NOW, +1) recalculated.
- **4.4** Output level meter: 24 bars, the percentage, and the mute state, tracking the volume keys while open (D). `[risk: visible]`
- **4.5** Output rows: status light, icon (AirPods or headphones, speaker or display), name, a second line with the kind, and "fixed level" on outputs without volume control (D).
- **4.6** A mic row under the outputs (input name, muted state), linked to `m` from 3.4 (D).

**Exit criterion:** with music playing, the queue menu's progress bar advances and moves to the next track without reopening. The output menu's meter follows the volume keys while open.

## Wave 5: The arc power menu and hold-to-confirm [done 2026-12-16]
**Why here:** it's a separate window type, independent of the panel's internals but using the same colours, keys and menu model. Saving it until last means the riskiest new interaction lands on a stable base. Size: large.

- **5.1** Arc layout as a function in the core, with tests: each segment sized to its label plus 10 px either side, leftover space shared out, starting at the bar's bottom edge (E as refined, the `ring()` function on the canvas).
- **5.2** Arc window: inner ring Lock, Sleep, Theme, Config; outer ring Quit all, Restart, Shut down. Jump numbers above labels, opening from the mark (`Engine.togglePower`, `Engine.swift:487`). `[risk: visible]`
- **5.3** Keys: ↑↓ change ring, ←→ move around it, 1–7 jump, ↵ acts, Esc closes. Clicks work too.
- **5.4** Hold-to-confirm: holding Return or the mouse for 1.5 s fills the red edge, letting go cancels, and a card says what it will do ("Quits 6 apps first"). This replaces the restart/shut down confirmation list and the `.confirmPowerOff` menu (`Engine.swift:207-211`). `[risk: visible]`
- **5.5** While a power-off is pending, the arc shows only Cancel. The design doesn't cover this; it's the plan author's addition, matching today's behaviour (`Engine.swift:489-492`).
- **5.6** Theme opens the theme panel from the arc, as "Theme ›" does today.
- **5.7** Use the same hold on panel rows marked as needing it. Its first user is "Quit all apps" if it stays a row; otherwise it's ready for later. *Dropped 2026-12-16: Quit all went to the arc, so no panel row needs a hold yet. `MenuRow.hold` stays in the model for when one does.*

**Exit criterion:** the mark opens the arc. Every power action works by key and by click, restart and shut down need a full hold and cancel on release, and the arc layout tests pass.

## Wave 6: Remove the old path and document it [done 2026-12-16]
**Why last:** the old string list can only go once nothing calls it, and the docs describe what waves 1–5 leave behind. Size: small.

- **6.1** Delete the string-based list API, the tab-for-right-text and empty-string-for-divider conventions, the `Platform` extension at `Platform.swift:523`, and the `.confirmPowerOff` case. `[risk: irreversible]` (code deletion, recoverable from git).
- **6.2** README: one section on menus, covering the four layers, which menus filter, the footer keys, the arc, and hold-to-confirm. Update the music, volume and power sections, including the right-click behaviour and the new keys.
- **6.3** Update the config schema and the CLI usage text only if new commands were added along the way (3.3 adds none).

**Exit criterion:** a search for the old picker API finds nothing, `make test` passes, and the README describes each menu as it now behaves.

**Left out on purpose:**
- **Hold ⌫ to forget a Bluetooth device** (F output column): forgetting a pairing needs a private macOS API.
- **Per-earbud battery and codec** (D, F): no public API exposes them.
- **C · Drum, and the extra ideas not drawn** (decoding animation, previews, searching everything, pull-down, pinned menus): not chosen. They can go in a later plan.
- **The opening animation**: stays as today, tracing the outline, since the design didn't change it.

**Why this order.** Wave 1 is the foundation and deliberately changes nothing visible, so if anything breaks it shows up as a bug against known behaviour. Wave 2 then changes the look of every menu at once, while the content stays the same. Keys come before instruments because the instruments assume the action rows are gone, and live updates are only worth building once there's something to update. The arc is last among the features because it's new interaction rather than restyling, and it's the one most likely to need several rounds of tuning. To argue for a different order, you'd want to ship one menu end to end first, for example music through waves 1–4. That gets a showcase sooner but leaves two styles of menu side by side for a while.

**What can slip.** Waves 1 and 2 are non-negotiable: without them nothing else exists. Wave 3 is close to required, since otherwise the action rows stay. Wave 4 can be trimmed: the music card has the most impact, while the output meter and mic row can wait. Wave 5 can slip entirely without hurting the rest, because the power menu would simply use the new panel. Wave 6's deletion should not slip past the point where everything has been ported, or two list systems drift apart.
