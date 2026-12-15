# Kurodeck: agent status, quiet items, mail and Helium profiles

Make the bar say what needs attention during agentic work: which agents are
running or waiting, unread mail, and which Helium window is which, while items
with nothing to say stay off it. Written against `a5b42b0`; line numbers are
hints. Every option here is set in the config, and each wave carries its own
schema, validation and tests.

## Why

- The bar shows 15 items at equal weight all day. CPU, RAM, AirDrop, awake and
  mic only matter in one state.
- Nothing says an agent is waiting. Claude Code, Lares and Zed run side by
  side, and a blocked agent costs minutes while Slack has the attention.
- The two Helium windows look the same on the bar. The switcher tells them
  apart by title suffix, but nothing on screen does.
- Slack is on the bar, email isn't.

## Findings

- **Mail via Wrenfold needs no change to Wrenfold.** It puts its unread count
  on its Dock icon (`src/routes/+page.svelte:128`, `setBadgeCount`), and Dock
  badges read through the Accessibility access Kurodeck already has: the Dock
  app's items carry `AXStatusLabel`. Tested on this Mac, it returned
  `Wrenfold = 3` and `Slack = 1`. One generic `badge` item covers mail and can
  replace `scripts/slack.sh`.
- **Not verified:** whether Helium gives the focused tab's URL by AppleScript
  (wave 3), and what Lares and Zed's agent can run when an agent changes state
  (wave 2).

## Wave 1: Push channel and quiet items [done 2026-12-15]

Here because the agent item and the mail item need both: agent status is
pushed in, not polled, and a count of zero should disappear.

- **Push items.** `kurodeck set <name> <value>` and `kurodeck clear <name>`,
  over the Mach port the CLI already uses (`Sources/Kurodeck/Control.swift`,
  `Sources/KurodeckCore/Command.swift`). A new item type:
  `{ "push": "deploy", "label": "DEPLOY", "icon": "…" }`. A leading `!` shows
  red, as for shell items. Values survive a config reload.
- **Quiet items.** A per-item `hideWhen`: `"< 80"` for CPU, `"0"` for counts,
  `"OFF"` for awake and mic. On built-ins, shell and push items.

**Exit:** `kurodeck set test 5` shows on the bar within a second,
`kurodeck clear test` removes it, and CPU with `hideWhen` goes under its
threshold.

**Risk:** `hideWhen` changes the bar's width as items come and go; the middle
group shouldn't jump around.

## Wave 2: Counts that matter [done 2026-12-15]

Here because both are small once wave 1 exists, and they deliver the most.

- **Badge item.**
  `{ "item": "badge", "app": "Wrenfold", "label": "MAIL", "click": "open -a Wrenfold" }`.
  Reads the Dock badge every few seconds (`every`, default 5); hidden while
  the app has none.
- **Agent item.** `kurodeck agent <running|waiting|done>`, reading Claude
  Code's hook JSON (session id and folder) from stdin. The `agents` item shows
  `2 RUNNING`, red with `1 WAITING`. A click lists sessions by folder name;
  picking one focuses its window. Config: `{ "item": "agents", "doneFor": 60 }`,
  the seconds a finished session stays listed.
  - **Investigate:** which hooks Lares and Zed's agent can run. Without any,
    they call `kurodeck agent` from a wrapper script or wait for a later
    version.

**Exit:** starting a Claude Code session shows `1 RUNNING`, a permission
prompt turns it red, and clicking it brings that terminal forward. An unread
email in Wrenfold shows `MAIL 1` within 5 seconds.

**Risks:**

- The hooks go in `~/.claude/settings.json`, Claude Code's config, not
  Kurodeck's. Show the exact lines before adding them.
- A session that crashes never reports `done`; sessions need a timeout or a
  check that the process is alive.
- Matching a session to its window by folder name is a guess when two
  sessions share a folder.

## Wave 3: Helium profiles [done 2026-12-15]

Independent of waves 1 and 2, so it can run beside them or move earlier. Third
only because it's worth less.

- **Profile tags.** On an `apps` entry: `"tag": "DEV", "color": "#5CC8FF"`.
  The switcher tab shows the tag as a small chip in that colour, and switching
  to the window flashes a thin border in it, reusing the glitch overlay's
  window code.
- **Open link in the other profile.** `kurodeck send <app>`, bound like
  `"o": "send heliumWork"` in `keys`. Opens the URL in that entry's
  `profileDir`, which the config already has.
  - **Investigate:** whether Helium gives the focused tab's URL by
    AppleScript. If not, it takes the URL on the clipboard.

**Exit:** the two Helium tabs read `DEV` and `WORK` in different colours, and
the key opens the current page in the other profile's window.

**Risk:** asking Helium for its tab URL makes macOS show an Automation prompt
the first time.

## Wave 4: Agent motion [done 2026-12-15]

Here because it draws the state wave 2 creates.

- **Edge scan and pulse.** While any agent runs, a slow scan line travels the
  bar's bottom rule. When one starts waiting, the rule pulses red once.
  `"agentMotion": false` under `hud` turns it off, as does Reduce Motion.

**Exit:** the line runs only while a session runs, stops when all finish, and
the pulse fires once per new waiting session, not every second.

**Risk:** an animation that runs for hours must cost next to nothing: one Core
Animation layer, no timer.

## Wave 5: The working config and cleanup [done 2026-12-15]

Last because it describes and uses what the others leave, and the deletion is
only safe once the badge item has proved itself.

- Update the working config: add `agents` and the `MAIL` badge, swap the Slack
  shell item for a badge item, add `hideWhen` to CPU, RAM, mic and awake, and
  tag the two Helium entries.
- Delete `scripts/slack.sh` once the Slack badge has run for a few days.
- README: a section on push items and agents, with the Claude Code hook lines
  to copy.

**Exit:** the bar at rest shows fewer items than today, and
`kurodeck --check` passes.

## Why this order

Wave 1 is plumbing both wave 2 items stand on, so it goes first though little
of it shows. Wave 2 is the payoff. Wave 4 needs wave 2's agent state to draw.
Wave 3 depends on nothing and sits third by value alone. Wave 5 is last
because it edits the working config, and deletes a script, on the strength of
features that should be proven first.

## What can slip

Waves 1 and 2 are the point of the plan. Wave 4 is decoration and can wait.
Wave 3 can slip or be split: the tags are cheap, and the link-sending hangs on
an unverified answer about Helium. In wave 5, deleting `slack.sh` can wait as
long as it likes.
