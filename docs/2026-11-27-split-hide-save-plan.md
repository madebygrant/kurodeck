# Tessera: split adjust, hiding unused apps, saving a layout

Items 3, 5 and 6 of the feature list from 2026-11-27. None is built yet. The
plan was written against `5fd9618`; re-check line numbers before acting. Items
1 and 2 (flip, undo) are done; 4 and 7 weren't asked for.

## Decisions first

1. Where a saved layout goes (wave 4). The config is hand-edited JSON5 with
   comments, and re-encoding it strips them. Recommended: copy a JSON5 snippet
   of the new profile to the clipboard instead of writing the file.
2. Whether undo brings hidden apps back (wave 3). Undo restores frames today,
   not app visibility.

## Wave 1: Shared geometry, slot fractions from frames and per-profile overrides

Split adjust has to turn a nudged frame back into slot fractions, and saving a
layout has to turn window frames into slots. Both need the inverse of
`frameFor`, so it gets its own tests before anything depends on it.

- Inverse geometry: a function taking a frame, a screen's usable area, its
  inset and the gap, and returning a `Slot`. The reverse of `frameFor`
  (`Config.swift:197`). Test that frame to slot to frame lands within 1pt,
  with and without insets and gaps.
- Per-profile overrides: a store mapping profile and slot name to a `Slot`,
  consulted by `Engine.frame(ofSlot:)` (`Engine.swift:316`). Persist it in
  UserDefaults the way the active profile is (`Platform.swift:106`,
  `MacPlatform.swift:418`), generalising `savedProfile`/`saveProfile` into a
  plain key-value read and write.
  - Risk: an override must be scoped to one profile. Slots are shared:
    `leftHalf` is in both cyberdeck and netrunner.

Exit: an override changes that slot's frame in one profile only, the overlay
draws the overridden frame, and the round-trip tests pass.

## Wave 2: Live split adjust

The first user of the overrides, proving them on something small and
reversible before layout saving builds on the same geometry.

- Keys: optional `keys.splitShrink`, `keys.splitGrow` and `keys.splitReset`
  on the switcher modifiers, wired into `hotkeys` (`Validate.swift:81`) and
  `bindings` in matching order.
- Moving the boundary: find the edge the anchor slot and the other slot share
  (`SwitcherBlock.anchorSlot`/`otherSlot`, `Config.swift:66`), move it by a
  fixed step, keep each side above a minimum width, then re-place the anchor
  and the current app. Profiles whose two slots share no edge, like offgrid,
  do nothing.
- Undo: make it undoable through `Engine.undoable`. Nudges should probably
  merge into one undo step while you keep pressing.
- Risk: a saved override silently beats the config, so editing that slot in
  the config appears to do nothing. Show active overrides in `tessera status`
  and have reset clear them. Decide whether a config reload clears them too.

Exit: on netrunner, grow moves the boundary between Helium and the right-hand
app, both windows follow, the ratio survives a restart, and reset puts back
the config's fractions.

## Wave 3: Hide what the profile doesn't use

Depends on nothing above and could run alongside wave 2. It sits after it to
keep this bigger change on screen separate from the geometry work.

- Config: an optional per-profile `hideOthers: true` on `Profile`
  (`Config.swift`).
- Platform: a call that hides every regular app except a given set, using
  `NSRunningApplication.hide()`. The fake records it.
- What counts as used: apps in `place`, plus the switcher's anchor and apps.
  Never hide Tessera, and probably not Finder.
- When it hides: only on a profile key or menu pick (`Layouts.apply` with
  `launch == true`). Never on load or after a screen change.
- Risk: visible and hard to undo by feel, since hidden apps don't come back on
  their own. Settle decision 2 before building it.

Exit: applying a profile with `hideOthers` hides Slack if the profile doesn't
use it. A screen change hides nothing, and profiles without the flag behave as
before.

## Wave 4: Save the current layout as a profile

Uses the wave 1 inverse geometry, and is the most design-heavy: naming,
matching and decision 1.

- Menu item "Save Layout as Profile…" with a sheet asking for a name and a key.
- Matching windows: turn each visible window Tessera knows (`config.apps`,
  matched by app name and `titleSuffix`) into a `place` entry. Skip windows
  from apps the config doesn't know, and list them in the result.
- Naming slots: reuse an existing slot when its fractions match within a small
  tolerance, otherwise invent a name. Map screens back to the names in
  `config.screens`.
- Output: per decision 1, copy to the clipboard and show a toast saying where
  to paste it.
- Risk: `SwitcherBlock` is required but the snapshot has no switcher. Default:
  anchor is the largest window, other slot the next largest, `apps` empty.

Exit: the pasted snippet passes `tessera --check`, and applying the new
profile reproduces the layout to within 2pt.

## Wave 5: Docs

They describe the finished keys and blocks.

- README feature lines, and `config.example.json` entries with comments for
  the split keys, `hideOthers`, and where saved layouts go.

Exit: every new key and block has a README line and a commented example.

## Why this order

The geometry wave comes first because two features rest on the same
conversion between frames and fractions; a bug there would show up twice in
two forms. Split adjust proves the override path on something small and
reversible before layout saving relies on it. Hiding is independent and could
go anywhere; it follows split adjust only to keep the larger change on screen
separate from the geometry work.

## What can slip

Wave 1 can't slip if wave 2 or 4 ships, since both depend on it. Any one of
the three features can be cut without affecting the others. Layout saving is
the most expensive and the easiest to live without, since writing slots by
hand is the status quo. Docs can trail but shouldn't be skipped: the new keys
are unbound until they're in your config.
