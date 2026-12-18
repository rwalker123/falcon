---
paths:
  - "clients/godot_thin_client/src/scripts/devtools/**"
  - "clients/godot_thin_client/tools/playtest_report_probe.gd"
  - "clients/godot_thin_client/tools/playtest_report_probe.tscn"
  - "scripts/playtest_inbox.sh"
  - ".claude/settings.json"
---

# In-game playtest report (issue #1102) — a debug-build developer tool

F1 freezes the frame, the developer circles things with a red pen and types a note, and Send appends a
message to a **thread folder** in the game's own git worktree. A Claude Code session watching that folder
answers into the same folder; a non-modal chat panel shows the thread. **Active only when
`OS.is_debug_build()`** — `Main._setup_playtest_report` builds nothing in a release export.

## The thread format (the contract with the watcher)

`<worktree root>/.claude/playtest_reports/<YYYYMMDD-HHMMSS>/` — the root is two levels above `res://`,
accepted only if it holds a `.git` entry, else `user://playtest_reports/`. Messages are numbered files with
a 3-digit sequence **shared by both authors**:

| File | Meaning |
|---|---|
| `NNN-ray.md` | the developer's text — **the commit point** |
| `NNN-marked.png`, `NNN-clean.png`, `NNN-facts.json` | only when the message came from an F1 capture |
| `NNN-claude.md` | Claude's Markdown reply |

A message exists only once its `.md` does: attachments first, then `NNN-ray.md.tmp` renamed. Readers ignore
`*.tmp`. Next sequence = 1 + the highest `NNN` of any file present. `PlaytestThread` owns all of this.

## How a session works the inbox

Nothing outside a Claude Code session can push input into one, so the session watches the folder.
`scripts/playtest_inbox.sh` is its only interface to it. **A thread is waiting when its newest
message is Ray's**, and replying is what clears it, so there is no separate read mark.

| Command | What it does |
|---|---|
| `wait` | Blocks until a thread is waiting, prints its path, exits |
| `list` | Every waiting thread, oldest first |
| `show <dir>` | The thread's messages in order, with attachment paths |
| `reply <dir> <file\|-> [<steps.json>]` | Posts Markdown as the next Claude message, optionally with a step script |
| `announce` | Run by the `SessionStart` hook in `.claude/settings.json`: names waiting threads |

When the game is running from this worktree, run `wait` **in the background** (Bash
`run_in_background`). Its exit wakes the session. Then:

1. `show` the thread. Look at `marked.png` for any message that has one, and at `facts.json` for
   what each stroke points at. Open `clean.png` only when the red marks hide something.
2. **Reply before doing long work.** Ray is watching the panel, and an unanswered thread wakes
   `wait` again at once. For "fix it", reply with what you are about to do, then do it.
3. Start `wait` again.

The normal rules about what a message authorizes still apply. A question gets an answer, and a bug
report is a finding, the same as a pasted screenshot. "Fix it" and "file it" in the thread are
Ray's own words and count as his instruction. An automatic run-outcome message (below) is the
game's, not Ray's, and authorizes nothing.

To show Ray how to do something, attach a step script. Run `describe_ui` first when you are not
sure of a Control's path. The run's outcome comes back as a new message, with `NNN-run.json` and
`NNN-run-end.png` beside the steps file.

## Where things happen

- **Capture is synchronous in `open`**: the viewport image, the control catalogue (rects already in image
  pixels), the map layout (`MapView.report_view_state`) and the facts are all taken before the overlay node
  exists, so the overlay is never in `clean.png` and streaming snapshots cannot move what a stroke points at.
  Strokes are stored in the captured image's pixel space, so any interface scale / window size maps right.
  The chat panel, if open, IS in the frame (a rendered frame cannot be changed synchronously).
- **Address, UI first**: a stroke centroid on a visible, pickable, non-full-window Control addresses that
  Control (deepest, topmost: the catalogue is tree order sorted by canvas layer). Otherwise the map: a closed
  stroke lists hexes whose centres fall inside it, an open one the hexes it crosses (`PlaytestStrokeAddress`).
  The hex description is `MapView.report_describe_hex` — the hover card's own `HexCardRows` over the
  fog-filtered payload — taken at SEND time, not capture time.
- **Keys**: F1 is a `KeyboardArbiter.REGISTRY` row polled in `Main._process`, so it is inert while a text
  field has focus or the pause menu is open. The chat field is the one text field F1 must reach, so
  `PlaytestReport._input` reads it there (`is_bare_key`). Esc and Ctrl/Cmd+Enter are taken in `_input`, which
  runs before `Main._unhandled_input`'s `escape_claimant` chain; an open panel's Esc closes the panel first.
- **Polling**: a 1 s Timer watches the open thread (else the newest one). A reply landing while the panel is
  closed raises the badge; a thread already on disk at startup counts as read.

## Step scripts: the game drives itself, on the developer's click

Claude may write `NNN-claude-steps.json` (`{"steps": [{do, label, ...}]}`; verbs `click`, `click_hex`,
`double_click_hex`, `key`, `type`, `center_hex`, `wait`, `wait_turn`, `describe_ui`) BEFORE `NNN-claude.md`.
The panel lists the steps under the reply with a **Run steps** button; nothing runs until it is pressed. The
session cannot send faction verbs itself, so the GAME performs them as REAL input
(`PlaytestStepRunner`): `Input.parse_input_event` motion + button down/up at the target, key events built by
`KeyboardArbiter.synth_key_event`. **Mouse positions go through `get_viewport().get_final_transform()`** —
`parse_input_event` takes window pixels and the viewport divides the content scale back out (the probe runs
at scale 2 to prove it). The chat panel is `MOUSE_BEHAVIOR_DISABLED` for the run so it cannot swallow a click;
Stop (and Esc) live on their own control. A `control` is an absolute node path or the `A > B > C` chain a
stroke address prints (`PlaytestControlLookup`, shared by both directions). A run stops at the first
`not_found`; afterwards it writes `NNN-run.json`, `NNN-run-end.png` (not under a headless renderer),
`NNN-ui.json` per `describe_ui`, and an automatic `MMM-ray.md` outcome message that wakes the session.

## Verify

`tools/playtest_report_probe.tscn` (headless, exit status is the verdict) drives the whole thread loop over a
synthetic frame and a STUB map view. It proves the closed/open stroke logic and the file plumbing, **not** the
real hex maths in `MapView`, which needs a live world.

## Key scripts

| Script | Purpose |
|--------|---------|
| `src/scripts/devtools/PlaytestReport.gd` | Controller + markup overlay + poll + badge |
| `src/scripts/devtools/PlaytestChatPanel.gd` | The non-modal thread view and follow-up field |
| `src/scripts/devtools/PlaytestThread.gd` | The on-disk thread format (all statics) |
| `src/scripts/devtools/PlaytestReportWriter.gd` | Reports-dir resolution, stroke rasterising |
| `src/scripts/devtools/PlaytestStrokeAddress.gd` | Stroke → UI control / map hexes (pure) |
| `src/scripts/devtools/PlaytestStepRunner.gd` | Performs a step script as synthesized input |
| `src/scripts/devtools/PlaytestGhost.gd` | Ghost cursor, target ring and caption drawn during a run |
| `src/scripts/devtools/PlaytestControlLookup.gd` | Control catalogue + `find` for chains / paths (shared with stroke addresses) |
| `tools/playtest_report_preview.gd` / `.tscn` | Windowed render of the markup overlay and chat panel |
| `tools/playtest_report_probe.gd` / `.tscn` | The headless probe above |
| `scripts/playtest_inbox.sh` (repo root) | The session side: `wait` / `list` / `show` / `reply` / `announce` |
