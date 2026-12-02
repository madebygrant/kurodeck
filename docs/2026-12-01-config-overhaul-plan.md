# Kurodeck: config overhaul

Replace the config's shape with one that says what you want instead of how to
wire it: profiles that name a layout and their apps, keys bound to the same
commands the CLI takes, and one block for features. Written against `13e6936`;
line numbers are hints.

## Why

- A profile restates itself. netrunner is 18 lines: a switcher block naming
  anchor, three slots and the cycled apps, then a `place` list repeating most
  of those apps, with `useSwitcherWindow` flags tying the two together.
- Internals leak. `useSwitcherWindow` exists only because `place` and the
  switcher are separate systems. The `0.499` right halves work around Ghostty
  snapping wider than its slot.
- Keys are scattered: nine single keys ride implicitly on `keys.switcher`,
  profile keys sit inside profiles, slot move has its own modifier, and a
  feature's key binds only if a separate top-level block exists.
- Six top-level feature blocks, half of them `{}`.

## Target shape

```json5
{
  screens: { main: "Built-in Retina Display", external: "LF32TU87" },
  apps: {
    // Plain apps need no entry: a profile can say "Zed".
    heliumDev:  { app: "Helium", titleSuffix: "Development", profileDir: "Default" },
    heliumWork: { app: "Helium", titleSuffix: "Work", profileDir: "Profile 1" },
  },
  profiles: {
    netrunner: {
      screen: "external", layout: "halves",
      anchor: "heliumDev",
      cycle: ["Herdr", "Zed", "Obsidian"],
      also: { heliumWork: "main", Slack: "main" },
    },
    hardline: {
      screen: "external", layout: { split: "columns", bottom: 0.25 },
      anchor: "Zed", cycle: ["heliumDev", "Herdr"],
      also: { Ghostty: "bottom", heliumWork: "main", Slack: "main" },
    },
  },
  keys: {
    "ctrl+alt": { "1-9": "switch", left: "cycle -1", right: "cycle", f: "maximize", tab: "previous",
                  z: "undo", "/": "prompt", d: "dive", i: "ice", h: "hud",
                  "-": "split left", "=": "split right", k: "keys" },
    "ctrl+alt+cmd": { l: "apply hardline", k: "apply cyberdeck", j: "apply netrunner", h: "apply offgrid" },
    "ctrl+alt+shift": { "1-9": "move" },
  },
  features: { ice: true, glitch: true, peek: 0.4, overlay: 1.0, dragToSlot: true },
  hud: { /* unchanged */ },
  rules: [ /* unchanged, slot names become region names */ ],
  defaultProfile: "netrunner",
}
```

## Decisions first

1. **Lower, don't rewrite.** Recommended: decode the new shape, then lower it
   into the model the engine already runs on (`Slot`, `SwitcherBlock`,
   `Placement`, `Profile`, `Config.swift:19`-`:117`). The engine, switcher,
   layouts and their tests stay as they are, and wave 1 can prove the new
   shape gives exactly today's frames. The old structs stop being `Codable`
   in wave 4.
2. **Layouts and region names.** Recommended built-ins, each on one screen:
   - `halves`: regions `left`, `right`
   - `full`: region `full`
   - `{ split: "columns", ratio?, bottom? }`: `left`, `right`, plus `bottom`
     when set (hardline's layout)
   - `{ split: "rows", ratio? }`: `top`, `bottom`

   Every screen in `screens` also has a whole-screen region named after it
   (`main`, `external`), and every profile gets `full` on its own screen for
   maximize. The anchor takes the first region, the cycle the second;
   `anchorSide: "right"` flips them. With one region (`full`, as offgrid
   uses), both share it. Custom slots stay possible through a
   top-level `slots` block, named the same way.
3. **What turns a feature on.** Recommended: `features` does, and keys only
   bind. ICE and the HUD can then be on with no key (CLI and menu only). A key
   bound to `ice` while ICE is off is a config error naming the fix.
4. **No old-format support.** Only one person uses it. Their config, the
   example and the README move to the new shape in wave 4; the old shape gets
   an error pointing at the README, not a migration.

## Wave 1: Profiles as layouts [done 2026-12-01]

The biggest win, and safe to land on its own because it lowers to today's model.

- New decodable types for the file: `ProfileSpec` (screen, layout, anchor,
  anchorSide, cycle, also, start, screens), `LayoutSpec` (a preset name or the
  split object), and app references that are either an `apps` key or a bare
  app name.
- `lower()`: build the slots each profile needs (named `<screen>.<region>`
  internally so profiles can share them), a `SwitcherBlock` (anchor slot,
  other slot, `full` for maximize), and a `place` list: anchor, cycle (all
  with the switcher-window flag), then `also`. Profile `slots` order for slot
  move is the layout's regions in order, then the screen regions used.
- Validation messages name the new paths (`profiles.netrunner.cycle[1]`).
- Tests: the scene config rewritten in the new shape lowers to the same
  frames and `place` lists as the old scene; one test per built-in layout;
  bare app names; `anchorSide`; an unknown region in `also`.
- Risk: `place` order decided which entry claimed a window first
  (`Layouts.swift`). Lowered order is anchor, cycle, `also`; check a
  two-windows-of-one-app case (twin profile in the tests).

Exit: `make test` passes with the scene config in the new shape, and the
user's four profiles, written by hand in the new shape, give the same frames
as today in `Kurodeck --check`.

## Wave 2: Keys bind commands [done 2026-12-01]

- `keys` becomes modifier groups (`"ctrl+alt"`) mapping keys to command
  strings, parsed with `Command(words)` (`Command.swift`). `"1-9": "switch"`
  expands to `switch 1` ... `switch 9`; the same for `move`.
- Bindings come from the parsed map instead of the parallel `hotkeys` and
  `actions` lists (`Validate.swift` `hotkeys`, `Engine.swift` `bindings`),
  which removes the ordering coupling between them. Each binding runs
  `engine.run`, except `switch n`, which keeps the peek press and release
  (`Engine.switcherPressed`).
- Everything that read `keys.switcher` and friends derives from the map:
  the overlay's hold modifiers (whichever group binds `switch`, and `move`),
  menu chords (`AppDelegate.swift`, `MenuState`), the key sheet
  (`KeySheet.swift`, which can now just list the map), and drag-to-slot's
  modifier (`Drag.swift`).
- Collision checks stay; unknown commands and bad modifiers are errors with
  the key's path.
- Risk: `cycle` from a key was a direct `switcher.step`; through `run` it
  hits the 0.4s throttle meant for scrolls. Bind keys to the unthrottled step.

Exit: every key in the user's current config does the same thing bound the
new way, and the overlay, menu and key sheet show the same chords.

## Wave 3: Features block and the Ghostty fix [done 2026-12-01]

- `features`: `ice`, `glitch` (bools), `peek` (seconds, or false), `overlay`
  (delay, or false), `dragToSlot`, `slotMove`. Replaces the six top-level
  blocks; `hud` stays its own block because it has content.
- Snap tolerance in code: when an app answers a placement with a frame a few
  points wider than the slot (Ghostty's cell grid), shift it back inside
  instead of letting the right-edge clamp push it over the neighbour
  (`Engine.clamp`). Then right halves can be exact `0.5`.
- Risk: the clamp also guards against bleeding onto the next screen; keep
  that, and only absorb small overshoots (under ~24pt) inside the slot.

Exit: with exact halves, Ghostty in a right half stays clear of the left half
after a switch, and every feature toggles from `features` alone.

## Wave 4: Cut over [done 2026-12-01]

- Remove `Codable` from the old structs and decode only the new shape; an old
  config fails with "this config is the old shape; see README".
- `save` writes a profile in the new shape (`Save.swift`): layout and regions
  where windows fit them, a custom `slots` entry only for those that don't.
- Rewrite the user's config (keeping its comments, by hand), the example
  config and the README's Configure and HUD sections.

Exit: `Kurodeck --check` passes on the rewritten live config, `make test`
passes, and the app behaves as before for a day of use.

## Wave 5: Schema for the editor [done 2026-12-02]

- `Resources/config.schema.json`, with `"$schema"` allowed at the top of the
  config, so Zed completes keys, layouts, regions, commands and HUD items and
  flags typos as you type.
- A test that the schema's lists (layouts, regions, commands, HUD built-ins,
  features) match the code's, so they can't drift.

Exit: opening the live config in Zed completes `layout` values and flags an
unknown `features` key.

## Why this order

Layouts first: they remove the most lines and, lowered onto today's model,
change no behaviour, so they can be checked frame for frame. Keys next,
because the overlay, menu and key sheet all read keys and change together.
Features and the Ghostty fix are small and independent. The cut-over waits
until everything decodes the new way, so the live config moves once. The
schema comes last because it describes the final shape.

## What can slip

- Wave 5 (schema) is a convenience.
- `anchorSide` can wait until a profile needs the anchor on the right.
- `rows` layouts can wait; none of the current profiles use one.
