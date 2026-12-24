---
paths:
  - "clients/godot_thin_client/src/scripts/devtools/**"
  - "clients/godot_thin_client/tools/playtest_report_probe.gd"
  - "clients/godot_thin_client/tools/playtest_report_probe.tscn"
  - "scripts/playtest_inbox.sh"
  - ".claude/settings.json"
  - ".claude/skills/playtest/**"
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
| `side` | empty marker: a side thread, written before `001-ray.md`; see the /playtest skill |

A message exists only once its `.md` does: attachments first, then `NNN-ray.md.tmp` renamed. Readers ignore
`*.tmp`. Next sequence = 1 + the highest `NNN` of any file present. `PlaytestThread` owns all of this.

## The session side

`scripts/playtest_inbox.sh` is the session's only interface to the folder: `wait`, `list`,
`show`, `reply <dir> <file|-> [<steps.json>]`, `dispatch <dir>` and `announce`. **A thread is
waiting when its newest message is Ray's**, and replying is what clears it, so there is no separate
read mark. A **side** thread (the `side` marker) also stops waiting once `dispatch` records its
newest message in `.dispatched`: the watching session hands it to a background helper instead of
reading it, and `wait` prints `main <dir>` or `side <dir>` so the session can tell which is which.

**Threads belong to the watcher's session.** `wait` writes the session's id to
`playtest_reports/.watcher-session`; `announce`, which runs from the `SessionStart` and
`UserPromptSubmit` hooks in `.claude/settings.json`, reads the hook's `session_id` from stdin and
speaks only when it matches. Before this, every session in the checkout was told to answer the
waiting threads, and each one asked Ray whether it should; the answer is always no.

How a session takes part (launching the stack, the watcher it must re-arm, replying, step scripts,
what a message authorizes) is the `/playtest` skill, `.claude/skills/playtest/SKILL.md`. It loads
only when a playtest starts, which is why it is not here.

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
- **Polling**: a 1 s Timer watches the open thread (else the newest one). The top-right badge is up whenever
  the panel is closed, so the thread reopens without a new message; a reply landing while it is closed
  changes its wording to "Claude replied"; a thread already on disk at startup counts as read.
- **The panel ends above the turn orb** (`PlaytestChatPanel.ORB_CLEARANCE`, from `TurnOrb.CLUSTER_HEIGHT`),
  so End Turn stays clickable with the chat open.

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
`NNN-ui.json` for the first `describe_ui` (`NNN-ui-2.json`, `-3`, … for later ones), and an automatic `MMM-ray.md` outcome message that wakes the session.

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
| `scripts/playtest_inbox.sh` (repo root) | The session side: `wait` / `list` / `show` / `dispatch` / `reply` / `announce` |
