---
paths:
  - "core_sim/src/network.rs"
  - "clients/godot_thin_client/src/scripts/Main.gd"
  - "clients/godot_thin_client/src/scripts/GameLaunch.gd"
  - "clients/godot_thin_client/src/scripts/WorldStatusPoll.gd"
  - "clients/godot_thin_client/src/scripts/ui/LandingScreen.gd"
  - "clients/godot_thin_client/src/scripts/Hud.gd"
  - "clients/godot_thin_client/src/scripts/MapView.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/FactionReadouts.gd"
  - "clients/godot_thin_client/src/scripts/ui/{TellingPanel,AnnotationRenderer,BandOverlayRenderer}.gd"
---

# World handoff — which world is this frame from?

The server can hold a succession of worlds in one process (`new_game`, `map_size`/ResetMap), and a
client can connect at any point in that succession. This file is the contract that decides **which
world a given snapshot frame belongs to, and what the client is allowed to do before it knows**. It
spans both halves because either half can break it alone.

## The rule

**A newly connected client is sent NOTHING until the next broadcast.** The server does not offer a
connecting client the last frame it happens to have, because that frame belongs to whatever world
existed *at accept time*, which is not necessarily the world the connecting client is about to ask
for — and the client cannot tell the two apart.

The client, correspondingly:

1. holds the **loading overlay** until a FULL snapshot arrives whose `world_epoch` exceeds the
   baseline it captured at `_ready` (`GameLaunch.last_world_epoch`, persisted across `Main.tscn`
   reloads);
2. **keeps re-sending `new_game` until a world reveals** — the request is retried until *answered*,
   not until *sent*;
3. **clears its per-world caches whenever the applied `world_epoch` changes**, because a full
   snapshot restates only what the new world *has*, never what it lacks.

## Why the epoch gate cannot do this alone

`world_epoch` is a monotonic **server-side** counter (`rebuild_world_from_config` bumps it, the
capture stamps it into every header). A client can compare it against a world it has already
revealed — that is what makes the in-session `Abandon Run → New Game` path correct — but on the
**first launch of a client process** the baseline is `0`, and every epoch a live server can produce
beats `0`. The gate is structurally unable to recognise a stale frame there.

That is not hypothetical. With the connect-time replay still in place, a fresh client process
against a server holding a previous world reveals **the previous world**:

```
Main._ready baseline_epoch=0
reveal_candidate epoch=2 baseline=0 turn=6  -> REVEALING     <- the OLD world
apply epoch=2 turn=6 ...                                     <- old map, old HUD state
apply epoch=3 turn=1 ...                                     <- the world we asked for, ~1s later
```

The precondition is simply **the server outliving the client process** — a separately started
server, repeated `--client-only` runs, or launching from the Godot editor.

## Removing the replay is the fix; the alternatives all still race

Every cheaper-looking option was worked through and fails on the same window — **a frame that
arrives after our request but was produced before it**:

| Rejected | Why |
|---|---|
| "Tell the server to reset" | It already does. `new_game` throws the whole Bevy app away and builds a new one; the second world comes back at turn 1 with an empty knowledge ledger. **No server state leaks** — the stale data is a frame the server *hands out*, not state it *kept*. |
| Clear the cached frame when a rebuild begins | Only covers accept-during-rebuild. The observed failure is accept-**before** the command is dequeued, where the cache is still legitimately current. |
| Connect the stream only after sending `new_game` | The replay fires at accept time, which is after the send and may still precede the rebuild. |
| Treat the first frame on a connection as the baseline | Hangs forever on the normal case (idle server, first frame IS the world we asked for). |
| A client-chosen token echoed in the snapshot header | Race-free, and the only thing that would work *with* the replay — but it needs a command field, a schema field, decoder work and a golden re-record to buy what deleting 14 lines buys. Reach for it only if a future client genuinely needs to attach to a world it did not create. |

**Nothing else consumed the replay.** The Godot client always sends `new_game` on connect, so it
never wants the previous world; no test or tool connects to those sockets. Attaching a client to a
running game is not a flow that exists today — if it ever does, it needs the token above, not the
replay back.

## The dropped-first-frame race, and why the retry is the answer

Deleting the replay exposes a pre-existing hole on the accept path: a frame published while the
connection is still sitting in the TCP backlog is broadcast **before** the socket joins the client
list, and that client never gets it. The replay used to paper over this by accident.

The topology has since changed — accept and broadcast are separate threads handing sockets over a
channel (`snapshot-socket.md`) — and the race survives it unchanged, now with the handoff as one more
place a frame can overtake a new client.

It cannot be closed on the server: the backlog means a connection exists for the OS before the
server knows about it, so *some* frame can always be broadcast into the gap. So the client closes it
instead — `NEW_GAME_ANSWER_TIMEOUT` re-sends `new_game` if no world has revealed, and the retry is
**unbounded on purpose**: a stuck loading screen is unrecoverable for the player, while a redundant
`new_game` merely builds another fresh world.

**Size that timeout off the measurement, not off patience.** Its two failure modes are not
symmetric. Firing early interrupts a *healthy* generation, costing the player a different world than
the one already being built (a `seed 0` re-roll) plus a second worldgen — on every large-map start on
a slow machine. Firing late only means a rare dropped frame self-heals slowly. So it is set at ~7x
the measured worst case: `new_game.begin`→`new_game.completed` for the largest offered map (Huge,
128x80) is **4.4s in a debug build**, which is what the client runs. A snug fit here is a bug.

## A world the client did not ask for

A scenario (`scenarios.md`) builds a world from a terminal or from `run_stack.sh --scenario`, so a
client can arrive at a world that **no request of its own** produced. Three pieces cover it:

- **The menu learns of it by asking.** The landing screen opens no stream, so it polls the
  faction-free `WorldStatus` query (`WorldStatusQuery` / `WorldStatusReply { world_active,
  world_epoch }`, answered before the `world_active` gate) through `WorldStatusPoll`, once every
  `POLL_INTERVAL_SECONDS`.
- **The attach rule is in one place** (`WorldStatusPoll`). With `FALCON_ATTACH_WORLD=1`, which
  `run_stack.sh --scenario` sets after the load has already succeeded, the client attaches to the
  first active world it sees. Without the flag, the first reply's epoch is the baseline, and only a
  **higher** epoch that turns up while the menu is open attaches. A client started against a world
  that is already running still shows the menu. The flag is spent after one attach
  (`GameLaunch.attach_env_spent`), so an Abandon does not attach straight back.
- **An attaching `Main` sends no world request.** `GameLaunch.pending_attach_epoch` takes precedence
  over both other handoff slots. `Main` sends no `new_game` or `load_game` and runs no
  `NEW_GAME_ANSWER_TIMEOUT` retry, sets the reveal baseline to the attach epoch minus one, and asks
  for its frame with `resync`.

**That `resync` is what delivers the frame, so the server has to answer it.** The world was
published before this seat was claimed, so the seat has no ring entry yet. A `Resync` from a seated
connection on an active world therefore publishes that seat's first frame, which is always a full
baseline (`factions.md` → "A SEAT'S FIRST PUBLICATION IS ITS BASELINE"). It answers
`resync.no_world` only when the server is idle. Without this, the reveal waited on whatever command
next forced a recapture.

## The scenario slot

`GameLaunch.pending_scenario_path` is the fourth way a world arrives (the Load pane's scenario rows,
`.claude/rules/client/save-load-menu.md`). `Main` sends `load_scenario` on the `load_game` latch and reveal
gate; precedence is attach > scenario > load > new game. Once revealed it is recorded as an attached run
(`active_attach_epoch` = the revealed epoch) so a scene reload re-attaches instead of restarting it.

## Key scripts

| Script | Purpose |
|--------|---------|
| `WorldStatusPoll.gd` (`class_name WorldStatusPoll`) | The landing screen's `world_status` poll and the attach rule above. Owns no socket: the sender is injected and replies come from the screen's single drain. One ask in flight at a time, and its ids wrap inside its `QueryRequestIds` block, because the poll never ends. Emits `attach_requested(epoch)` once |

## The client-side half: empty is not "unchanged" across a world boundary

Even with a perfect gate, the reset in (3) above is still required, and it fixes a second bug the
gate never touched. "A field absent from a delta means *unchanged*" is correct **within** one world
and wrong **across** worlds, and several surfaces merge rather than replace:

- **`FactionReadouts._ingest_intensification`** iterates the payload. A fresh world sends
  `intensification_knowledge: []`, the loop body never runs, and `Herding ✓` from the previous game
  renders forever.
- **`TellingPanel`** is deliberately never reset on a full snapshot (its de-dup makes re-ingesting
  the `commandEvents` ring harmless, and resetting would drop scrolled-off history). Right within a
  world; wrong across one — a world change is not a new snapshot of the same story.

**`map_size`/ResetMap rebuilds the world with no scene reload**, so this half is not merely
belt-and-braces for the launch case — it is the only thing making an in-session world change
correct. Key the reset on the **applied `world_epoch` changing**, never on scene construction.

### As built: `_reset_per_world_state`, and how to decide what belongs in it

`Main._apply_snapshot` compares a **full** snapshot's `world_epoch` against `_world_epoch_applied` and,
on a change, calls `_reset_per_world_state()` **before any dispatch**, then stores the new value. That
order is the contract: the same snapshot carries the new world's backfill (the `commandEvents` ring,
the knowledge rows, the herd list), so resetting *after* the dispatch would wipe what just landed.

`Main` decides only WHEN. Each surface owns its own reset, reached by the usual silent `has_method`
probe — `hud.reset_world_state()` (a **coordinator delegator**; `HudLayer` grows no feature logic, it
calls `FactionReadouts.reset_world_state` / `TellingPanel.reset` / `cancel_active_targeting` /
`ForecastQuery.reset`) and
`map_view.reset_world_state()` (which fans out to `AnnotationRenderer` / `BandOverlayRenderer`). `Main`
also clears `_campaign_label_signature` / `_victory_analytics_signature`, which print once per
*distinct* value and would otherwise stay silent in a new world that happened to match the old one.

**The test for a cache is the shape, not a list**: it needs clearing iff it does *not* rebuild wholesale
from each snapshot. Three shapes qualify — it **merges** (the knowledge strip above); it is **keyed by
an id and erases only on ABSENCE** (`culture_layer_map`); or it was **pushed IN from
another surface** keyed by an id the new world reuses (`BandOverlayRenderer._labor_pending` from the
HUD, `AnnotationRenderer._selected_trade_entity` (pushed by the Trade tab until issue #381 retired it; the overlay toggle moved to `MapPanel` and no longer pushes a selection), MapView's culture highlight from
the Culture tab, the selection triplet `selected_unit_id` / `selected_herd_id` / `selected_tile` +
`cycle_index`, and the HUD's **forecast-query seam** — `ForecastQuery`'s answers are keyed by kind +
band id + herd id and a new world hands out BOTH again, band ids restarting low and herd ids being
derived from species + index (`herd_red_deer_00`), so a held answer matches the new world's composed
key exactly and renders the previous world's numbers as a live forecast; a held REFUSAL is worse,
`ask` declining to re-put a question it holds a server token for). Everything `display_snapshot`
clears-and-refills — the `tile_*` lookups, `food_sites`,
`discovered_sites`, `forage_patch_lookup`, `harvest_sites`/`scout_sites`, `units`/`herds`, the overlay
channels, every `TerrainRenderer` raster, `SecondaryMarkerRenderer`'s per-frame slots — heals itself and
is deliberately **absent** from the reset, as are the genuine view PREFERENCES (`active_overlay_key`,
the trade-overlay toggle, the terrain-highlight id, the texture/grid toggles).

Two asymmetries worth keeping:

- **The selection is cleared silently, not through `selection_cleared`.** `_apply_snapshot` ends in
  `_refresh_hud_selection`, which reads the cleared MapView state and drops the HUD card the same
  frame — one path, no double-clear.
- **Targeting is cancelled from the HUD side only.** `HudLayer.reset_world_state` calls
  `cancel_active_targeting()`, whose normal path pushes `{}` down to `AnnotationRenderer._targeting`;
  clearing the renderer's mirror as well would let the banner and the reticle desync.

**Verify with `ui_preview`'s `world_reset` state**, which is a behavioural guard rather than a picture:
it seeds faction knowledge and a book of beats, asserts both are present, calls
`Hud.reset_world_state()`, then asserts `FactionReadouts.faction_tracks` is empty and so is the
Telling's `_entries`. **The forecast seam's half is a chapter of its own**
(`ui_preview/chapters/forecast_seam.gd`, PNG-less and last), for the same reason and one more: a stale
answer renders as a perfectly ordinary forecast, so the fix is invisible in every frame the harness
takes. It seeds an ANSWER and a REFUSAL through the real `ask`/`deliver` round trip, asserts both are
held, resets, and asserts the seam answers `STATE_PENDING` and puts the question again.

**IT ASKS THE CACHE, NOT A RENDERED SURFACE, and it has to.** It used to read the top-bar knowledge
strip's Label visibility, and the argument for a behavioural guard was that a PNG could not tell a
hidden strip from one that was never seeded. That strip is gone — issue #450 deleted the whole
top-right block, `TopBar` and `TurnBlock` included — so there is no longer any rendered surface in
this harness to read: the faction's knowledge draws on the Band/City dock's KNOWLEDGE tab, which
`ui_preview` does not instantiate. The cache is the better witness in any case, being precisely what
`reset_world_state` exists to clear.
