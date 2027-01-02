---
paths:
  - "clients/godot_thin_client/src/scripts/ui/{TellingPanel,TellingInk,TellingSurface,NarrativeForkPanel,ProseOverlay}.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_telling_vocab.gd"
---

<!-- Extracted verbatim from lines 211-213 of clients/godot_thin_client/CLAUDE.md at blob 20553fb8f9b193b80338a8c06765d511b81b601e
     (the PRE-SPLIT original — read it with `git cat-file blob 20553fb8f9b193b80338a8c06765d511b81b601e`;
     clients/godot_thin_client/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# The written Telling and the narrative fork

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/ProseOverlay.gd` | **The Telling's modal prose-card skeleton**, which the fork is built on: the node IS the full-screen dismiss catcher, with the dim scrim and the nested `AutoSizingPanel` card (stylebox, scroll, body VBox) as children, plus the fit (`_fit_card`), the viewport pinning (`_sync_to_viewport`, `_reposition_card`) and the large wrapped narration paragraph (`_build_narration(text)`). A subclass fills the body in `_build_body` and answers a click outside the card in `_on_dismiss`. The geometry and narration type constants live here, and the fork reads them by inheritance |
| `ui/NarrativeForkPanel.gd` | **The Telling** (`docs/plan_the_telling.md`) — the narrative fork decision surface. A modal centred overlay: the node IS a full-screen dismiss **catcher** (+ a dim scrim) with the card nested INSIDE it as a child, reusing TurnOrb's catcher-nesting exactly (siblings let the catcher swallow the choice clicks). The skeleton is inherited from `ProseOverlay`. The card is an **`AutoSizingPanel`** (`fit_to_content`) because wardrobe entries vary a lot in prose length. Content top-to-bottom: the **narration** in the active voice register (the hero element — large, generous leading, wrapped, never truncated), the **choices** in catalog order (the `is_defer` one `ghost`, the rest `primary`; **every choice is always enabled** — defer is the out the gate depends on), the **gloss** collapsed behind a "beneath the telling" toggle (the real sampled numbers, `sedentarization.score = 41.00`, deliberately not prettified), and a **voice-register toggle** built from the registers the fork ACTUALLY carries (`VoiceLine.register` is free-form by design — nothing hardcodes `mythic`/`warm`; an unknown stored preference falls back to the FIRST available). The preference persists to `user://narrative.cfg` (`[narrative] voice_register`) via **static** `load_voice_register`/`save_voice_register`/`text_in_register`, which `Hud` also calls so the need's label uses the same register. Opens from the `decision` need and **automatically the first time a beat appears** (tracked by `beat_id`, so a dismissed fork does not re-open every snapshot). Answering emits `answer_selected` → `Hud.answer_fork_requested` → `Main` → `answer_fork <faction> <beat> <choice>`, clearing the local cache optimistically. Its **eyebrow carries the voice MEDIUM's accent** (`set_voice_medium`, pushed by `Hud.update_voice_medium`) — the one place a fork shows the medium, since the narration is medium-independent by design; the accent table + its `oral` fallback live in `TellingPanel.accent_for`, so the two narrative surfaces can never drift to different colours for the same medium |
| `ui/TellingPanel.gd` | The written Telling: entries, the telling on the surface, open / rolled-up state, clicks, arrows, placement |
| `ui/TellingInk.gd` | One leaf: layout, the stroke-by-stroke uncovering, the drawing |
| `ui/TellingSurface.gd` | The painted surface or small roll, its shadow, and the scroll's three-slice closing sheet |
| `ui/hud/hud_telling_vocab.gd` | Every constant of the above: the media table, sizes, pacing, motion timelines, ink shape |

## The written Telling

The story is written by hand on a floating picture at the top right of the free room: a hide (`oral`), a cave wall
(`painted`) or a scroll (`written`). `HudTellingVocab.MEDIA` holds each medium's surface, small roll, hand, ink,
type size, line height, writing box and grain, with `oral` as the fallback for an unknown `mediumId` (free-form on
the wire). The medium never selects different copy. The HUD around it stays dark; the light surface is a picture of
a written thing, not a panel background, and no other HUD panel takes it.

**One definition of the split.** `TellingPanel.handles_kind()` (`narrative_beat` / `narrative_fork`) is what the
event dock asks, so a kind lands in one surface only. The panel keeps the last `ENTRY_LIMIT` (40) entries,
de-duplicated by `tick|kind|label|detail`; the `detail` gloss is never shown. Only a world boundary resets it
(`Hud.reset_world_state`).

**A passing remark is told once a session.** The sim fires `tier=ambient` beats (hunger, growth, a gathering) again on
a cooldown, in the same few wordings. One is de-duplicated by its words alone, so a repeat is not kept, does not open
the panel and is not read. A remark that names something new has new words, and is told. Every other tier is told
each time it fires. The memory is the panel's own entries: after a load or a client restart it is rebuilt from the
server's event log (`command_events_retention_turns`, 20), so a remark last told before that can be told again.

**A telling is one tick's beats, and each beat is its own leaf.** The first batch after construction or a reset is
history: it shows the small roll and neither opens nor speaks. The one exception is a new game: while the snapshot's
turn is at or under `OPENING_TICK + 1` and the newest telling is `OPENING_TICK`, that first batch is the opening and
starts from its first line. `Hud.ingest_command_events` passes the turn in; `update_overlay`, which records it, is
dispatched earlier in the same snapshot. A save loaded on a later turn shows only the roll. The opening needs no hold
behind the loading overlay: `Main` applies no snapshot to the HUD until `_try_reveal_world` has hidden it. A newer
tick replaces the telling and opens (unless one is waiting, below); the same tick joins it. A line is written, holds, smudges away and the next is
written; then it rests, waits while the pointer is over it, and rolls up. A click during writing finishes the line;
any other click rolls up and stops the voice. The small roll reopens the last leaf, written and silent. `‹ ›` turn
through the current telling on the hide and wall and through every telling kept on the scroll; a turned leaf is read
aloud.

**A telling waits while the outfitting card covers the writing.** `State.WAITING` holds one that is about to start
while the expanded card is drawn over the medium's writing box: nothing opens, nothing is read, the small roll shows.
The test is the two rects, so a wide window shows both at once. It starts when the card is put away, closes, or
either rect moves, and a click on the small roll starts it at once. A card whose two-frame fit is pending counts as
covering. A newer tick that arrives while one waits joins after it instead of replacing it, so an opening is still told
to a player who ends the turn with the card open. A telling already being written is never interrupted.

**Pacing** follows `NarratorController.line_progress` (`narrator.md`): speaking uncovers to the voice's position,
waiting holds up to `VOICE_WAIT_SECONDS` and then goes at the silent pace, off is the silent pace, done finishes.
The position never goes backwards.

**Placement.** `FRAME_SIZE` is the layout unit; the picture is drawn at `FULL_SCALE` of it at most, less where it is a
smaller share of `HudLayer.floating_room`, which includes the event dock's overlay strip as well as docked panels, and
sits left of any card showing in the right dock and below the stage's strip (which moves it and never resizes it). It
is a child of the HUD just below the stage root, so an open surface covers it. In the small layout it stands in the
room's top right corner, left of the turn corner where they would meet. It is hidden under the map view and the
big views, and in the small layout under a stage screen too (`Hud._place_telling`); writing and voice go on, and a
telling that arrives meanwhile waits to be seen. The node takes no mouse; only the
picture, its arrows and the small roll do, and nothing waits on it.

**The arrows have a row of their own.** Every medium's writing box ends above `ARROW_PREV_RECT` / `ARROW_NEXT_RECT`,
so no line reaches an arrow; a long line steps its size down to fit the shorter box. `TellingInk.word_rects` is the
ink each placed word can cover, and the `telling` chapter holds every line the sim can send clear of both arrows on
all three surfaces.

**Drawing.** `TellingInk` draws the words once into one `SubViewport` and accumulates this frame's dabs into a
second that is never cleared while a leaf is written; one rect on screen multiplies ink by mask by grain. Both
viewports are disabled whenever nothing new is drawn, and a rolled-up panel runs no `_process`. Layout is in frame
units, so a small surface is the same layout rasterised smaller. The voice's Fraunces is each hand's fallback font.

**Harness.** The clock is frozen there, so `ui_preview/chapters/telling.gd` parks the writing and the motion through
the panel's `debug_*` hooks, and fills every noun slot of `beat_definitions.json` with its longest value to check
that each line fits each surface.

## The fork is a stage question

`TurnOrbController` asks the stage for the fork (`HudStageVocab.ID_FORK`): it takes an empty stage the first time a beat appears and waits behind anything else open. `ProseOverlay` is a stage surface now: no scrim, no click-outside catcher and no viewport pinning; its card centres in the room the stage hands it (`room_bounds`). Answering emits `answer_fork` and leaves the stage, but the fork stays in `pending_forks` with `answered_choice` set until the turn resolves: a fork with `answered_choice != ""` is an answered need, is not auto-opened and does not block End Turn. Reopening it (`Change ▸`) outlines the choice on record, and picking another sends `answer_fork` again.
