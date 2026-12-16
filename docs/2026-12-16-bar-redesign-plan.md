# Wave plan: the bar redesign

Checked against `d406ef4` on 2026-12-16

**Source:** the bar canvas (https://claude.ai/artifact/SqkY3JUcjG7ztFA6cU5ZZo), board "The pick", with detail from "B + C + E · Quiet modules of meters", "E · One meter language", "F · Two screens, one bar", "J · The screen's edge" and "H · Mechanical counters". The build order is the one agreed in conversation. If `main` has moved on, re-check before starting a wave. Line numbers are hints.

**Nothing is removed.** Every item works as today. Items with a level become gauges; items with no level or state (`profile`, `app`, `apps`, `ice`, `dive`, `launcher`, `uptime`, `text`, shell items without `meter`, pushed values) stay as they are. The corner panel keeps its label-and-value rows: gauges and modules apply to bars only. The quiet rule, modules and edge light are each opt-in or can be switched off.

**Already done (before this plan):**
- `hideWhen` hides an item while its value matches a rule (`Hud.swift:276`).
- Agents drop off after `doneFor` (`Hud.swift:381`).
- Values scramble as they change (`flicker`, `HudWindow.swift:394`).
- Span mode puts `items`, `middle` and `right` on the right screens (`HudPlacement.bar`, `Hud.swift:126`).
- Click-through overlay windows exist (`OverlayWindows.swift`).
- App activation is an event (`MacPlatform.swift:56`).

## Wave 1: One gauge for every reading [done 2026-12-16]
**Why first:** the quiet rule, modules and edge light all draw with it or read its levels. Size: medium.

- **1.1** A 0…1 level for each built-in that has one, in the core, with tests: volume and battery from what's read today (`Hud.swift:357`, `:388`), Wi-Fi signal strength from CoreWLAN (`:396`), Bluetooth as connected devices out of a cap (`:404`), shell items with `meter` as now.
- **1.2** A gauge style on `HudRow`: a small label over the figure, twelve ticks, a red tail past a warning line. It takes over from the `.meter(Double)` drawing style (`Hud.swift:45`), drawn in `barContent` (`HudWindow.swift:222`). The `meter` config key keeps working and now asks for a gauge. `[risk: visible]`
- **1.3** A warning line per item: `alertBelow` as today, plus an above-the-line form for CPU and RAM.
- **1.4** `date` and `time` stay separate items. When `date` sits directly before `time`, they draw as one stacked clock, the date as its small label; configured apart, they draw apart as today. `[risk: visible]`
- **1.5** The gauge's label size as a theme setting, since 7 px is at the edge of legible on a 1× display.

**Exit criterion:** `make test` passes; the installed bar shows volume, battery, Wi-Fi, Bluetooth, CPU and RAM as the same gauge on both screens, and every other item as it was.

## Wave 2: The quiet rule, opt-in [done 2026-12-16]
**Why here:** it only changes how a wave 1 gauge is drawn, and it makes the bar narrow enough for modules (wave 4) to fit the built-in screen. Size: medium.

- **2.1** `"quiet": true` on `hud` turns the rule on; off (the default) keeps today's words. Add to `Config.swift` beside `hideWhen` (`:200`), the keys set (`:205`) and `Resources/config.schema.json`.
- **2.2** `quietWhen` per item, beside `hideWhen`: while it matches, the row rests (ticks only) instead of going. Works with `quiet` off, for one item at a time.
- **2.3** With `quiet` on, built-ins rest when normal: gauges as ticks; on/off items (AirDrop, awake, music, mic, meeting, agents, badges) as one square, lit or dim. Items with no state are untouched. `[risk: visible]`
- **2.4** News fades: agents' done speaks for a minute, then rests as a lit square until the agents menu is opened; badges likewise. Choices like MUTED speak until undone.
- **2.5** Hovering one end of the bar makes every resting row on that screen speak (the bar view's hover, `HudWindow.swift:~127`).

**Exit criterion:** with `quiet` off the bar reads as wave 1 left it; with it on, at rest only the clock and stateless items show words, muting the mic makes MIC MUTED appear in red, and hovering an end shows every label there.

## Wave 3: Two screens act as one [done 2026-12-16]
**Why here:** independent of modules and mostly visible; it fixes the external screen having no clock before the bar's layout grows. Size: small to medium.

- **3.1** The focused screen, in the core: from the focused window's frame (`frontmostWindowSummary`, `MacPlatform.swift:187`), updated on app activation and window moves; tested on the fake platform.
- **3.2** The bar on the other screen dims to 40 %, except rows in the alert tone. `"dimUnfocused": false` turns it off. `[risk: visible]`
- **3.3** In span mode, the clock (`time`, with `date` if stacked) sits on the focused screen; one screen, no change. `[risk: visible]`

**Exit criterion:** moving focus between screens moves the clock and the dimming within a frame; a muted mic stays bright on the dimmed screen.

## Wave 4: Modules, optional [done 2026-12-16]
**Why here:** the only wave that adds to the config format; after 1–3 what it frames has stopped changing. Size: large.

- **4.1** Config: a `{ "module": "LINK", "items": [...] }` entry inside `items`, `middle` and `right`. Bare items still work, unframed; configs without modules load unchanged. Schema and `Validate.swift`.
- **4.2** Rows carry their module; the core decides its state: green when an item has news, red when one is in the alert tone, else quiet.
- **4.3** Draw frame, cut corners and rotated tag in `barContent`. A module can `fold` to its tag while all its items rest (LOAD). `[risk: visible]`
- **4.4** Check the widest case on real fonts: the external middle with SIG, AUD and LOAD all speaking. If it overflows, folding modules fold first.

**Exit criterion:** a config with modules loads and validates; old configs load unchanged; framed modules show on both screens and the widest case fits.

## Wave 5: Edge light [done 2026-12-16]
**Why here:** it reads states waves 1–2 already compute, in its own window, so it can't break the bar. Size: medium.

- **5.1** Mic in use from `kAudioDevicePropertyDeviceIsRunningSomewhere` on the default input (`Mic.swift`), as a platform event. On air means in use and not muted.
- **5.2** One click-through overlay per screen, built like `OverlayWindows.swift`, drawing only the border: red top line while on air; green breathing frame from a minute before a meeting (the `meeting` item's `alertBefore`); red bottom line for battery under 20 %, built-in only.
- **5.3** (Plan author's addition) The overlay is left out of screen capture (`sharingType = .none`), so the on-air line doesn't show in a screen share.
- **5.4** `"edges": { "onAir": true, "meeting": true, "battery": true }`, each switchable off; Reduce Motion: a still frame instead of breathing.

**Exit criterion:** recording a voice memo shows the red line on both screens and muting removes it; meeting and battery edges are shown by tests on the fake platform.

## Wave 6: Flip clock and the docs [done 2026-12-16]
**Why last:** the flip is polish on wave 1's clock, and the README describes what 1–5 leave behind. Size: small.

- **6.1** A split-flap turn for the clock's digits on the minute; nothing else on the bar moves. Reduce Motion: no turn. `[risk: visible]`
- **6.2** Delete the internal `.meter(Double)` drawing style once nothing draws it. Internal only: the `meter` config key and items using it keep working. `[risk: irreversible]` (code deletion, recoverable from git)
- **6.3** README: rewrite the HUD section for gauges and the warning line, `quiet` and `quietWhen`, hover, modules, the focused screen and the clock, `dimUnfocused`, and edge light; update the schema descriptions.

**Exit criterion:** `make test` passes, nothing draws `.meter`, every existing item still appears, and the README describes the bar as it now behaves.

**Left out on purpose:** A (the day line), rejected. D (the wire), I (ghost bar), K (one sentence), L (the spine): not chosen. G's afterglow could be added later. A module's tag opening one panel for the group (the LINK panel on the B + E board) can come later; until then clicks go to the items as today.

**Why this order.** The gauge is the shared drawing, so it goes first. The quiet rule makes the bar narrow enough for modules. Focus dimming is cheap and fixes the missing clock early. Modules come once what they frame is stable, as the one config addition. The edge light reads states that already exist, and polish and docs come last.

**What can slip.** Waves 1 and 2 are the redesign, and without them the rest doesn't make sense. Wave 3 is cheap and nearly as important on two screens. Wave 4 is the biggest, and the bar works without it: quiet gauges alone rank and shrink it. Waves 5 and 6 can wait as long as needed.
