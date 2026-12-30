---
paths:
  - "sim_ai/**"
  - "core_sim/src/record.rs"
  - "core_sim/tests/ai_seat_scenario.rs"
  - "core_sim/tests/ai_bench.rs"
  - "core_sim/tests/ai_record_import.rs"
  - "core_sim/tests/common/ai_process.rs"
  - "core_sim/tests/common/seat_harness.rs"
---

# The AI driver: a player process on a seat

`sim_ai` is a player process (`docs/plan_ai_opponents.md` §1, `docs/plan_ai_driver.md` §1, §7). It
connects to the command and stream ports, claims a seat, is sent that seat's frames, and sends
commands. The server cannot tell it from the Godot client. This file is the as-built record of the
wire it speaks, the constants it restates, the script format its fixture brain reads, and the
launcher contract it is spawned under; the design is the two plan documents.

## The crate boundary is a build error

`sim_ai/Cargo.toml` depends on `sim_runtime` (and through it `sim_schema`) and **never on
`core_sim` or `bevy`**. `sim_ai/tests/crate_boundary.rs` reads the manifest and fails on either
name. The same integration-test target is what makes `cargo test --workspace` build the `sim_ai`
binary, which `core_sim/tests/ai_seat_scenario.rs` and `ai_bench.rs` then run. The shipped
simulation config is a **file include** (`include_str!` in `bench/mod.rs`), the same file the
server embeds — a config the bench needs, not a crate it links.

Modules: `main.rs` (args, the `bench`/`play` dispatch, the turn loop), `link.rs` (claim · greet ·
hold · reconnect · resync, the seated `ask`, plus the unseated world-builder connection),
`oracle.rs` (the crew-take oracle: the `HuntCrewTake` question a herd is forecast by, its
link-backed and unasked answerers), `view.rs` (`SeatView`,
`SeatMemory`, `Perception`), `geometry.rs` (the odd-r hex distance, restated), `profile.rs`
(`AiProfile`, `Difficulty`, the file), `orchestrator/` (`Plan`, `RulesOrchestrator`, `triggers`), `specialists/`
(the trait, `Food`, `Land`, `Dealings`, `Leaders`, `Craft`, `Supply`, `Stores`, `War`, `WarnOff`, `targeting`, `Scripted`), `arbiter.rs` (the six steps), `brain.rs` (`Brain`,
`PassBrain`, and the `Composite` the scripted and utility brains are configurations of),
`board.rs` (the demand board), `orders.rs` (the release of a chief-run row before a hand command), `instruments/` (`scoreboard.rs`, `decisions.rs`,
`observations.rs`, the `Instruments` writer trio), `bench/` (`mod.rs` the harness,
`measures.rs` the logs → measures, `ratchet.rs` report ·
compare · check · baselines), `viewer/` (`mod.rs` the join and the page writer, `page.html` the
template), `import_record.rs` (a server run record → a seat log directory; `replay_record` is the
frame-replay chain it and `llm-digest` share), `orchestrator/llm.rs` and `llm_digest.rs` (the LLM
orchestrator probe, below), `orchestrator/llm_live.rs` (the live `LlmOrchestrator`),
`help_digest.rs` (the help-bot experiment's game report, #1107).

## The wire sequence (`link.rs`)

1. Connect the **command** socket, `set_nodelay`, write `ClaimSeat { request_id, faction_id, ai: true }` (the flag that puts the seat under the turn timeout) as
   the first `[u32 LE length][protobuf]` frame. Replies are `QueryReplyEnvelope` frames on the same
   socket, read on a thread and routed to the pending claim by `request_id`.
2. A grant carries the token. **Only then** connect the **stream** socket and write the token as its
   first `SEAT_TOKEN_BYTES` (8) bytes, little-endian, unframed; frames follow as
   `[u32 LE length][FlatBuffers envelope]`, read on a second thread.
3. Send `Resync`: a stream connection is sent nothing it did not ask for (`world-handoff.md`), so
   the first full frame is requested. The same on every reconnect.

⛔ **One command connection for the life of the process.** The seat belongs to the connection
(`factions.md` → Seats); every command goes on it. A dropped command link is rebuilt after
`RECONNECT_BACKOFF`, re-claimed (a fresh token), and the stream is closed and re-greeted with the new
token — a stale token is a stream that is silently sent nothing. A dropped *stream* alone is reopened
with the token the seat still holds. **The two sockets carry separate generations** — `generation`
for the command link, `stream_generation` for the stream — and a reader thread is stamped with its
own, so a stale thread's last words are ignored. `reconnect` bumps both and spawns a new reply
reader; `reopen_stream` bumps only the stream's and spawns **none**, because the command socket is
still live and a second `read_exact` on it would split a reply frame between two readers. Exactly one
reply reader exists per command socket, for that socket's life.

**Claim refusals.** `seat_occupied` is retried `SEAT_CLAIM_ATTEMPTS` (8) times, `SEAT_CLAIM_RETRY_BACKOFF`
(250 ms) apart — a reconnect races the server's read loop freeing the old socket's seat.
`unknown_seat` is retried **forever** on `UNKNOWN_SEAT_RETRY_BACKOFF` (2 s): the launcher spawns the
process off a roster event, and a world rebuild may seat the faction later. `already_seated` is a
bug and fails loudly.

**Restated constants.** `SEAT_TOKEN_BYTES`, the two claim-retry constants, `RECONNECT_BACKOFF` and
the 5 s claim-reply timeout are duplicated from `core_sim/src/network.rs` and the client's
`command_link.rs` by the same rule `SnapshotStream.gd` duplicates them: this crate must not link the
server, so the server's values are the authority and these are restated with a pointer.

**Host verbs are never sent.** `Turn`, `Rollback` and `SetFogEnabled` are refused in `Link::send`
by a debug assertion. **The token is a secret**: `SeatToken`'s `Debug` prints `SeatToken(<redacted>)`
and it has no `Display`.

## Perception (`view.rs`)

`SeatView { snapshot, last_acted_tick }`. A full frame replaces the snapshot (logged at info with
`world_epoch`, `frame_seq`, `tick`; never the token); a delta goes through
`WorldSnapshot::apply_delta`, and an `ApplyDeltaError` — or a delta before any full frame — marks the
chain broken: the loop sends `Resync` and every delta is dropped until a full frame lands.

⛔ **`last_acted_tick` does not survive a world rebuild** (`carried_acted_tick`). The turn loop skips
a tick it has already acted on (`tick <= acted`), so a tick carried across a rebuild silences the
seat: a New Game or Load from the client's menu leaves the child running and its claim intact
(`retain_claimed_seats` keeps a faction still in the roster), and the AI resyncs at the new world's
tick 0. Every turn up to the old world's last-acted tick would then skip both `decide` **and** the
`Orders{Ready}` send — an occupied, silent seat, so each of those turns burns the full
`seat_turn_timeout_seconds` (120 s) before the server auto-submits, and `turns_observed` stops
climbing so `--turns n` never ends. The tick is therefore carried only while the frame's
`world_epoch` matches **and** its tick is ≥ the one held; anything else clears it. A mid-turn
recapture at the same epoch keeps it.

## The turn loop (`main.rs`)

On every frame the view is updated. When the frame's `tick` is one the brain has not acted on,
`observe` folds it in with the link as its oracle (`Brain::observe(view, &mut LinkOracle)` — the
memory's rows, then the crew-take questions of the tick, then the land reading), then
`decide` runs with an rng seeded from `(seed, faction, tick)`, its commands go out on the link, and
`Orders { faction_id, Ready }` follows — **always**, even when `decide` returned nothing. A mid-turn
recapture arrives with the same tick and is never acted on twice. `decide` runs on the main thread
under `DECIDE_BUDGET` (30 s, `profile.rs`, well under the server's 120 s `seat_turn_timeout_seconds`); an overrun
is a warning and `ready` is submitted regardless. The questions are outside that budget and
bounded on their own: at most `CREW_TAKE_ASKS_PER_TICK` (8) per tick (plus, on a tick a band's
outfitting window is open, up to `OUTFIT_CREW_TAKE_ASKS` (32) hypothetical-kit asks), each waited for up to
`QUERY_REPLY_TIMEOUT` (5 s, the claim's allowance) on the link's reply channel — `Link::ask`
never reads the socket itself, since the reply reader owns it; what arrives meanwhile (a
recapture) is deferred and handed out by `next_event` afterwards. On the Standard bench a
question is answered in about a millisecond (2,045 asks over eight seeds × 60 turns, 0.95 ms
each on average, the slowest 36 ms behind a turn's resolution). `--turns n` counts tick advances and exits 0 when
reached; the seat releases with the socket and is auto-submitted from then on. `--seed 0` derives the
seed from the faction.

**Arguments.** `--ports-file <path>` (default `$SIM_PORTS_FILE`; reads `host`, `command`,
`snapshot_flat`) *or* `--host --command-port --stream-port`; `--faction <u32>`;
`--brain pass|scripted|utility`; `--script <path>`; `--profile <id>` (default the file's first
entry); `--difficulty <id>` (default `normal`); `--profiles <path>` (a file replacing the embedded
one whole — missing or broken fails the process, never falls back); `--disable <specialist>`
(repeatable, the ablations); `--orchestrator rules|llm` with `--llm-endpoint`,
`--llm-model`, `--llm-replay <decisions.jsonl>` ("The live `LlmOrchestrator`"); `--seed <u64>`; `--turns <n>`; `--log-dir <path>` (opens the three
instruments below; absent, the process plays unmeasured). A first word of `bench` selects the
harness, `viewer` the run viewer, `import-record` the record importer, `llm-digest` /
`llm-check` the LLM probe's two tools, and `help-digest` the help bot's game report; `play` is
accepted and stripped; anything else is the player, so the launcher's `sim_ai --ports-file … --faction N` is
unchanged.

**The brain's sink.** `Brain::decide(&mut self, view, rng, sink: &mut dyn DecisionSink)` — the
sink is a trait object from `instruments::decisions`, so a brain writes records without knowing
about files, and a brain with nothing to record (`PassBrain`) ignores it. The `ready` row is the
**loop's**, written after the `Orders { Ready }` send, because the loop is what submits — a brain
that overran its budget still gets one. `ScriptedBrain` records one accepted `Decision` per fired
line (`specialist: "scripted"`, `intent: "script"`, both scores `SCRIPT_SCORE` = 1.0, `reason` the
resolved command text), so a Scripted-vs-Pass comparison reads non-zero on the specialist row.

**The brain's lens.** `Brain::lens(&self) -> BrainLens<'_>` is the read-only window the
observation record is captured through — the plan in force, the alarms pending since it, the
`SeatMemory`, and the profile's `land.horizon_tiles`. `Composite` answers all four; the default
(`PassBrain`) answers the empty lens, so a Pass seat's observations carry `plan: null` and no
`last_seen_tick`. The loop reads it **before** `decide`, so what the record shows is what the brain
was handed, not what it did.

## The utility brain (`brain.rs`, `orchestrator/`, `specialists/`, `arbiter.rs`)

`docs/plan_ai_driver.md` §1–§6 is the design; this is what stands. The three brains are one
`Composite { orchestrator, specialists, arbiter, memory, plan }` with parts removed:

| Brain | Orchestrator | Specialists | Arbiter |
|---|---|---|---|
| `PassBrain` | — | — | emits nothing (a unit struct, not a composite) |
| `ScriptedBrain` | none (`Plan::pass_through`) | `Scripted` | `Arbiter::PassThrough` — every proposal accepted in order, raw = final |
| `UtilityBrain` | `RulesOrchestrator` | `Food`, `Land` (minus `--disable`), `Dealings`, `Leaders`, `Craft`, `Supply`, `Stores`, `War`, `WarnOff` (always) | `Arbiter::Weighing` — the six steps |

**`observe`, then `decide`.** `Brain::observe` folds the frame in ahead of the observation
record: `memory.observe` (sightings, arrivals, what every worked row realized) and **the land
reading of every own band** (`ground::read_all` → the composite's `ground: GroundReadings`, shown
on the lens as `readings`), once per tick — the turn loop (`main.rs`) calls it before
`Observation::capture`, and `decide` calls it again as a no-op on a tick already folded in, so
the reading the record shows is the one the specialists are handed. **`decide`, in order:**
`observe`; a `warn!` per command the sim refused last turn — the feed's `… failed` rows;
`board.settle` (a grant the frame carries is fulfilled, one past its window is expired — below);
the orchestrator (a `plan` record when it re-plans); every specialist proposes over the plan, the
memory and the readings (an `alarm` record per alarm, queued for the *next* plan, and its
**demands**); `board.post`; for every own band with an open outfitting window,
`orchestrator.outfit` → `board.plan` and one `set_starting_loadout`; the arbiter over the
proposals; `memory.record_choices` (the accepted intents and their memos — a move target, a
pending split); `memory.remember_runways`; the commands are **the loadouts first**, then the
arbiter's. `on_full_frame(tick)` forgets everything stamped later than `tick` (the
board's entries too), drops a plan adopted after it, **and resets the orchestrator's goal
cadence** (`Orchestrator::forget_after`) so the dropped plan is re-planned at the new epoch's
first tick. **It is called only for a full frame that rewinds the seat** (`view::rewinds`: a new
`world_epoch`, or a tick behind the one held). The same world republished — a `Resync` answered
after the world's own broadcast, a mid-turn recapture — is `Replaced { rewound: false }` and the
brain keeps everything. ⛔ Forgetting on it was the tick-2 divergence: the link asks `Resync` on
connect, and when `new_game` had landed first the server answered with a second full frame of
tick 1 (`resync.published`, against `resync.no_world` when the ask came first) after the seat
had acted on the first; `forget_after` cleared `known_bands`, every band read as newborn at
tick 2, the pending split's birth was pinned on the parent, which re-split and walked to settle
itself — five of sixty seeds in two sweeps of one build, seed 9 reading 0 working / 26 hunger
deaths one time and 15 / 8 the next. The server kept its order throughout: the split was
applied at tick 1 on both branches (`starting_loadout.applied … band=4` ahead of
`orders.accepted`). Dropping the plan alone left `since_turn` in the future: `plan()` then
returned `None` for a full cadence and `plan_for` fell back to `Plan::pass_through`, whose budgets
and priorities are empty — a rival that played nothing for the first 8 turns after every New Game
or Load.

**`RulesOrchestrator`** (`orchestrator/rules.rs`, `--orchestrator rules`, the default;
`docs/plan_ai_opponents.md` §4). The plan's `stances` are the profile's primary stances plus
`Military` while a trigger holds (canonical order `growth`, `military`, `trade`, `faith`, no
duplicates); `Plan::stance_token()` joins them with `+` (`growth+military`), and every record
field named `stance` carries that token. **Budgets** are equal worker shares over the roster's
worker-spending specialists (`Food`, `Land` — whichever are on it); `Dealings`, `War` and `WarnOff` spend no
workers and get none. **Priorities**: `Food` 1.0, `Land` 1.0, `War` 1.0 while Military is active
and 0.0 otherwise, `Dealings` unlisted (1.0). **Food goals**: `runway_turns` is always the
profile's `modifiers.reserve_turns`; under Growth the net income and ground rung are
`tuning.purposes.growth`'s, otherwise the largest net income and the highest rung over the active
stances' `tuning.purposes` rows. **War goals** (`Goals::War(WarGoals { aim, army_wanted, after_win, engage_armies, army_odds })`, under
the `war` key) are present only while a trigger holds: `Attack { band }` while a planned attack
holds, else `Defend`, with `army_wanted` the larger of the two when both hold; `after_win` is `conquer`
for an expansionist people else `raid` (`VictoryOrder::default_for`), and the rules fight armies at
`modifiers.fight_odds` (`engage_armies` true, `army_odds = fight_odds`). **Re-plans** when
`tick − since_turn ≥ goal_cadence_turns`, when an alarm arrived since the last plan, or on the
turn a trigger starts or clears (the stances or war goals the rules would now write differ from the
plan in force); an alarm moves `tuning.alarm_budget_shift` of worker share to the alarming
specialist, taken from the others pro rata, and the next cadence plan reverts it — the goals never
move with an alarm. The `reason` names the primary stances, the shift and why (`growth people;
military while threat: army 41 (6 warriors) 3 hexes from band 2`), plus `; food_short moved 0.25
of the budget to food` after an alarm shift. `forget_after(tick)` also clears the trigger state
stamped after `tick`.

**The triggers** (`orchestrator/triggers.rs`, pure functions of the view, unit-tested):

- **A threat** (`read_threat`): a sighted foreign army (`snapshot.sighted_armies`, in sight, size
  above zero, not a `scouts` party) standing within `war_reach_tiles` of any own resident band
  (hex distance, `geometry.rs`) or with `status == "at_gates"`; or, when none, an own camp under
  attack by a foreign unit (`snapshot.battles`, `attacker_kind == "unit"`, a foreign
  `attacker_faction`; a herd's `pack` is not one). The strongest army (most warriors) is what
  `army_wanted` is sized against: `max(war_min_warriors_to_raid, ceil(warriors × fight_odds))`.
  The orchestrator remembers the last turn a threat was observed (`ThreatState`); the trigger holds
  until `tuning.threat_clear_turns` quiet turns have passed.
- **A planned attack** (`AttackState`): made by the people's own intention, only when
  `behaviors.will_raid && modifiers.expansionist`, no attack is planned and
  `tuning.attack_rest_turns` have passed since the last one ended. The target is the best one
  `specialists::targeting::Targeting::best_from_own` finds — the same reading `War` raises and
  marches by. It **holds** while the target still qualifies or a unit is away on it, is **made** once a
  unit was seen away on it (`UnitState.target_band` is the attack's band; a defence party chasing
  an army has `target_unit` and no band, so it never launches or ends an attack) and none is out
  on it now, and is **dropped** when no unit is away on it and the target no longer qualifies;
  either ending starts the rest timer.

The `plan` record and the observation's `plan` carry `stance` (the token), `triggers` (an array of
sentences: `threat: army 41 (6 warriors) 3 hexes from band 2`, `planned attack: band 12 (size
18)`), and `goals: { <specialist>: … }` — an untagged `GoalsRecord`: a `Food` row is
`{ net_income_per_turn, runway_turns, ground_rung }`, a `War` row `{ aim: "attack" | "defend",
target_band?, army_wanted, after_win, engage_armies, army_odds }`. The viewer's orchestrator panel shows the triggers beside the stance
and renders goals as `net +1.0/turn · runway 12t · toward field` / `attack band 12 · army 6 · after a win: raid · armies at 1.25x`. Every
plan carries a `source` (`rules`). Because the stance moves only with the triggers,
`orchestrator.stance_switches_per_100_turns` counts trigger shifts: 0 for a people that is never
threatened and never plans an attack.

**Budgets are a share of the seat's working-age pool per turn**, charged by the arbiter as
`floor(share × Σ own working_age)`. A specialist reads its share (`Plan::worker_share`) and sizes a
proposal to it — *negative income* caps the idle hands it places at its budget and moves the rest
next turn — because a proposal larger than the slice is `over_budget` whatever its score.

**The intent key** is `<specialist>:<kind>:<subject>` (`food:assign:2`, `land:move:2`,
`food:upgrade:2`, `food:settle:9`); the scripted fixture's is the bare `script`; a loadout's is
`orchestrator:outfit:<band>` under the specialist name `orchestrator` (`ORCHESTRATOR_ID`), which is
on no roster and passes no arbiter step.
`Dealings` writes `dealings:answer:<dealing id>`. The middle token is the class the behaviour gate
reads: `raid` needs `will_raid`, `trade` needs `will_trade` (an `answer` is gated by neither: a people
that will not trade still answers a gift). The bench's intent histogram groups on `<specialist>:<kind>`.

**The arbiter's rejection set**, fixed: `behavior_gated` (step 1), `outscored` (a second proposal
under an intent already accepted this turn), `conflict` (a **claim** already taken this turn),
`over_budget`. **A claim is a move, a split or a row, never a band**: `Cost::moves` is the bands
a proposal walks (`move_band`), `Cost::splits` the bands it splits (`split_band` — a split
collides with a move of the band, a band walking does not split, and never with another split of
it: the sim applies each `split_band` as it arrives against the floors as they then stand, so two
splits of one band in a turn are two orders, not one claim), `Cost::rows` the labor rows it sets,
keyed as `view::row_key` — every `assign_labor` it emits, donors and targets both, and the
patch's forage row for a `cultivate` / `sow`.
`Cost::claimed` reads them off the commands themselves, so a proposal cannot claim less than it
sends. The sim takes several labor orders for one band in a turn, so two proposals on one band
collide only where they set the same row or both walk it — the old one-order-per-band rule cost
`Land` five conflicts to `Food` on seed 11 and rejected a hold beside an assignment on the same
band. Selection: sorted by final score; `selection_top_k = 1` is argmax; above it each pass draws
uniformly among the top k still unpicked from the `(seed, faction, tick)` rng, so the order — not
the set — is what difficulty moves. **A standing bill goes first**: a proposal marked
`Proposal::standing` — *hold the ground* on a completed rung, nothing else — is walked before
every bid, in score order among the bills, still under the budget and the claims among themselves;
the bids are then selected with those claims taken. A hold is a bill the seat owes, not a bid:
priced as the rung lost it still lost 51,9 on seed 23 to a same-band assignment through `conflict`
the turn the rung completed, and the patch unwound.

## A chief's rows (`orders.rs`)

A band with a leader has a chief who works the rows its band orders list (`.claude/rules/core_sim/leadership.md`;
the wire carries `chiefOwned` / `orderKind` on each `LaborAssignmentState`), and the sim refuses
`assign_labor`, `stop_labor` and `work_priority` on such a row ("<Leader> keeps food on hand - choose Crew
it yourself"). The seat plays by the player's rule: `orders::release_chief_rows` runs over the turn's
commands in `Composite::decide`, **after** the arbiter, and puts `band_order <faction> <band> <orderKind>
release <x> <y>` (a patch or a dig stand) or `release <herd id>` (a hunt row) directly in front of the first
hand command on each row the frame shows `chiefOwned`; the command itself follows in the same turn. A
row two commands name is released once. It is per ROW: the seat never claims a row back, and a row
that is not `chiefOwned` (a row already released) gets no per-row release. **One exception, the
kind:** an `assign_labor` forage or hunt onto a row the frame shows NO row for, in a band whose `food`
`bandOrders` entry is `chiefOwned`, is preceded by `band_order <faction> <band> food release` (no row).
The sim lists a source under the chief's order itself (a restaff after another command can pick the
very herd the seat is about to crew), so the row can be the chief's server-side before any frame shows
it, and the server's per-row release refuses a row the band does not hold ("has no food row there for
the chief to hand over"); only the kind's release gets past it. Seed 54, t59: `stop_labor 1 2 59 11`
then `assign_labor 1 2 hunt game_aurochs_80` was refused with "Tidefell's elders keep food on hand".
Once the kind is released, a later per-row food release for that band in the same pass is not sent,
because the kind release handed the whole food order over and the server refuses the row release
after it; per-row releases of other order kinds (a dig stand) are untouched.
The release is derived from the commands, not proposed, so no specialist bids on it and
`Cost::claimed` claims a one-row `band_order` under the same `row_key` the labor commands on that
row claim. The scripted brain goes through the same `Composite::decide`. The release is not in
`decisions.jsonl` `commands_text` (that is the arbiter's accepted proposal); it is in the commands sent
and the server's run record.

## The demand board (`board.rs`)

`docs/plan_ai_driver.md` §4 (*"The demand board — specialists never talk to each other"*, *"The
board's first customer is outfitting"*) is the design; this is what stands. A specialist posts a
`Demand { requester, band, resource: Resource::Kit(id) | Resource::Material(id) | Resource::Craft
{ item, start_tick }, amount, by_tick, priority }` — the loadout's own vocabulary, a kit by
`equipment.json` roster id, a material by `materials.json` id, a craft by `recipes.json` recipe
id with the turn a crafter should start — through `Proposals.demands`, and never sees the board
again. The board is a field of `Composite`; nothing but the composite and the orchestrator touch
it.

**The lifecycle**, every transition a `demand` record (`DemandRecord { tick, requester, band,
resource: "kit:<id>" | "material:<id>" | "craft:<recipe>@t<start>", amount, state, granted,
reason }`): `posted` (`Board::post`, at the tick the specialists proposed); `planned { granted }`
(`Board::plan`, the orchestrator's grant for the band's open demands **in the order `open_for`
gave them**, the record's `reason` naming the trim when the grant is under the ask); **`declined
{ reason }`** (a grant of zero — nothing was sent, so nothing can fulfil it — with the
orchestrator's reason: `carry spent`, `not on the pick list`,
`parent cannot supply`, `not on the kit roster`, `the bare kit is never a line`, or `no crafter
yet` for a craft on a band whose bench has no auto-craft (`auto-craft decides` where it is on); terminal, and the requester does not re-post within the frame — the window
is one frame, and its next turn's rules read what the band holds); `fulfilled { granted }`
(`Board::settle`, at the top of `decide` after `observe`, when the frame carries the grant);
`expired` (a `planned` entry the frame after its window still does not carry — the sim refused
the loadout, and the failed-command `warn!` says why — or a `posted` entry past its window). **A loadout demand expires with its
window**: the sim opens a band's window for exactly one frame (`close_opening_window` clears every
window on the turn advance and nothing re-opens one; a splinter's opens the turn it is born, one
frame long too), so `by_tick` is the window's tick and `open_for(band, tick)` reads only
`tick ≤ by_tick`. Outfitting is therefore decided every turn, for every own band whose
`loadout_window` is `Some` and `open`, never on the plan cadence.

**The settle reading.** A kit grant is carried when the band's `kit_tiers` row for that kit is
**armed** — `kit_armed`: above the item-less `none` kit's row on *any* of the axes a kit grants
(`attack`, `hunt_carry_per_worker_biomass`, `forage_carry_per_worker_biomass`,
`scout_vantage_range`, `build_work_per_worker`), the `hunting_kits_held` reading generalised,
because a gathering kit grants no attack and a stalking kit no baskets — **or** when its
`equipment_batches` carry every item of the kit's `item_ids` at `count ≥ granted` (the
`BandKitTiersState` doc's rule stands: the tiers are *"the RESOLVED answer"*, the batches are the
belt for a cohort whose tiers are not on the wire). A material grant is carried when
`material_batches` sum to at least the granted units.

**`Food` posts** (`Food::outfit_demands`) for every own band with an open window, sized by an
**outfit walk in two passes** (`Food::outfit_split`), symmetric between patches and herds:

- **Pass 1, the sustained crews.** Each hand goes to the site - patch OR herd - whose next hand earns
  the most of its **sustained take at Best** over `food.projection_horizon_turns`, ties to the
  basket, until every site's sustained crew is filled or the band is out of hands. A patch's `k`-th
  hand earns `regrowth_at(BEST_FLOOR) × provisions_per_biomass × horizon / sustained_hands` while
  `k ≤ sustained_hands` (`ceil(that regrowth / rate)`). A herd's `j`-th hunter earns
  `min(likely(j), regrowth) − min(likely(j − 1), regrowth)` over the horizon, where `regrowth` is
  `regrowth_at(BEST_FLOOR) × provisions_per_biomass` and `likely` is the sim's curve at the rate that
  lands HOME, while `j` is within the crew that carries the regrowth (the smallest crew whose `likely`
  reaches it, else the curve's plateau). **No room term is in this pass on either side**: the stock
  above the floor is one-time, and a crew sized on it is idle once it is spent.
- **Pass 2, the one-time room.** The hands left over after every sustained crew in reach is filled -
  the hands *split to feed* exists for - each go to the site with the most room above its floor left,
  the room counted once on each side. A patch's hand beyond its sustained crew carries
  `per_worker_biomass × horizon` of the room above `BEST_FLOOR × K` (`× provisions_per_biomass`); a
  herd's hunter beyond its sustained crew takes `(likely(j) − regrowth) × horizon`, bounded by the
  room above the herd's floor. Ties go to the basket, and a hand no room pays goes to a basket (a
  spare basket is not forfeited budget, an unspent slot is). `outfit_demands` logs the two passes'
  hand counts (`outfit split … sustained_hands … room_hands`).

**Both sides are priced as the band will be OUTFITTED, not as it stands.** A patch's per-hand rate
is `Food::equipped_patch_rate` - the patch's published `per_worker_yield`, which the sim strikes at
the roster's equipped reference (`equipped_reference(ForageCarry)`), never the rate a row of the
band realized with bare hands (the walk is buying the baskets; a splinter's window reads rows its
parent worked unequipped). A herd's curve is `assume_kit_held` (below), struck by **the stream
keep** (below).

#### Storage: a band with no chief declares it; a band with a chief answers the proposal

`Food::build_storage` (`food:storage:<band>`) reads the band's `storageSaves` and, for a row whose lesson is
known, with no build declared, `foodSaved >= storageBuildMinSaved` (`labor_config.band_orders.storage_build_min_saved`,
echoed on the cohort) and the band holding the build material (`materialOnHand >= materialNeeded`), sends the
command the player's Build button sends: `assign_labor <f> <b> band <branch>` (a band improvement) or `... tile
<branch> <x> <y>` on the band's tile (`tileKept`). It is silent for a band with a leader (`leaderKind != 0`),
for a traveling band and for a band **short of food** (`Food::short_of_food`: `turnsOfFood` below the profile's
`food.runway_floor_turns`, the `FoodShort` alarm's own reading).

A **storehouse** row (`goodsSaved > 0`) is ordered on its own lever, `goodsSaved >= storehouseBuildMinSaved`, with the same
guards, only when no food storage row qualifies; a led band approves a goods proposal on the same echoed lever.
`goodsSaved` reads 0 once the first storehouse has room, so no second one is ordered.

**A store is ordered only when it pays** (a leaderless band's `build_storage` and a led band's
`answer_proposal` both ask `storage_may_be_ordered` and `storage_pays_back`; the food rung and the
storehouse take the same test). It is silent unless all of these hold: the band is not traveling, not
short of food, its steady income is not below its need (`food::income_below_need`, the same reading the
income search fires on) and `SeatMemory::move_target` names no planned or running camp move; and
the store pays back over `food.storage_payback_turns` (**60**): with `fph = steady_income /
working_age` (food per working hand), `saved = (foodSaved + goodsSaved x food.goods_weight_work) x
horizon` and `cost = (buildWork + upkeepWork x horizon) x fph`, it is ordered when `saved > cost`. A
band with no income or no hands prices nothing as worth it. Work is priced in food at the band's own
food per working hand; goods weight is priced in work by `food.goods_weight_work` (**20.0** work per
unit of carry weight): gathered organic materials cost about 14-15 work per unit of weight (fibre
about 15, hide about 14; wood about 1.4 and stone about 0.8 are cheap), shipped gear recipes about 24
work per item at weight 1.0 (median; range 7 to 56), so 20 sits between the two. `buildWork` and
`upkeepWork` ride each `storageSaves` row (`StorageSaveState.build_work` / `upkeep_work`, appended
after `goodsSaved`, native keys `build_work` / `upkeep_work`): the rung's `build_cost(RUNG_COST_UNSCALED)`
(pit 40, storehouse 60, granary 120) and its `upkeep_demand` a turn (the band or tile keeping load).

**A store that has become a loss is dropped** (`Food::drop_lossy_store`, `food:drop_store:<band>`): a
band that owns a store with a keeping row (`kind == tile`, same tile and branch, `storeCapacity > 0`,
`storeOwnerBand` its own) and is short of food, or whose camp has left the store's reach
(`storeInReach` false), sends `stop_labor` on that row, the command the player's Stop sends. The rule
never re-orders; the store is taken up again only if `build_storage` passes its tests afresh.

`Food::answer_proposal` (`food:proposal:<band>`) reads the band's `chiefProposals` row off the wire as any
player would (`.claude/rules/core_sim/work-party.md` -> "A chief proposes a build") and answers it with
`approve_proposal <f> <b>` or `defer_proposal <f> <b> <build_key>`: a band short of food puts every build off except a plant climb (`plant:` key, it costs hands not food);
a storage proposal (its rung is a `storageSaves` row) is approved when `foodSaved` reaches the echoed lever and
the lesson is known with nothing declared; any other build is approved when its food figure is above zero. The
server knows nothing of seats. The hunt row no longer books surplus spoilage, so the stream keep below prices
only a herd's eat-share and is not double counted.

#### The stream keep: a herd is worth what the band EATS of its landing stream

Flesh keeps four turns (`demographics_config.json`), so a crew that lands more than the band eats
inside them feeds the larder's rot, not the band. The AI therefore prices a herd at
`kept_stream(likely, net_eat) = likely x stream_keep`, with `stream_keep = min(1, net_eat / likely)`
(`specialists/food/sources.rs`) and `net_eat = net_eat_rate(band, herd)` = the band's `food_need`
less the steady income (`realized_yield`) of every row but the hunt row on that herd, `0`-floored;
`NO_EAT_CAP` (infinity) while the frame carries no `food_need` (a splinter's first frame). The shape
is the **stream**, not one kill against one meal: a 7.2 aurochs against a 19-food meal never
discounts, while a band eating 0.9 a turn off a crew landing 1.2 keeps 0.75 of it (seed 18's
splinter lost 5.4 of one kill). It is applied at both places the AI prices a herd, so they cannot
disagree: `outfit_split` (the sustained crew is the smallest whose kept take reaches
`min(regrowth, net_eat)`, and every pass-1 and pass-2 value is the kept stream) and `Source::expected`
/ `marginal` (the herd source's `eat_cap`, which every per-turn rule reads). A patch is capped by
nothing (a plant keeps). Ties stay with the basket and no lever was added. This replaced
`kept_share`, which compared one animal to the `hunt_meals` entry and capped at 1 on every shipped
bench seed, so it moved no decision.

**A source another band of the seat's own people works is not a source for this band**
(`food::worked_by_another_own_band`, off the frame's own bands' `labor_assignments`): the sim refuses
a second band of one people a row on a patch, herd or deposit ("One band of a people per source" in
`work-party.md`), so `reachable_sources`, the cluster and herd-stream readings, the land reading and
*split to feed*'s site list skip it; a band already holding the row keeps it, and rival peoples' rows
exclude nothing new (`foreign_band_at` stays as is).
**A source the seat promised to leave, or that soldiers hold against it, is not a source either**
(`food::barred_by_warn_off`: `warn_off.leave_promises` with this people as promiser,
`warn_off.held_sources` with it as the people held against). `food::source_closed_to(view, band, key)`
is the one question every place asks, the two readings together, and it replaced the bare
`worked_by_another_own_band` at every call site (the source lists, both cluster readings, the
herd-stream reading, the land reading in `ground.rs`). Unlike the other half it bars a band that
holds a row too: the sim ends such rows quietly. `Food::propose` also drops any proposal whose
command opens, staffs or builds on a barred source (`Food::names_barred_source`: an `assign_labor`
forage or hunt, a `build`); a `stop_labor` is never dropped. **A patch on the tile another own band camps on
or is walking to is that band's too**, row or not: a child split to feed opens its row a turn or two
after it arrives, and without this the parent took the child's patch meanwhile (bench seed 3, t5:
band 2 onto 68,36, band 4's settle target; band 4, refused it, hunted fowl for 0.3 a turn and the
seed's hunger deaths went 7 to 15). Between two bands bound for one tile the lower band id keeps it.
Two of the seat's bands opening one source in the same turn collide at the arbiter (`Cost::sources`,
a `conflict`): the frame shows neither row yet, and the sim refuses the second.

**A proposal answer and a band order's `set` are sent after the turn's other commands**
(`brain::restaffs_last`): `approve_proposal` / `defer_proposal` / `band_order … set` restaff the band,
and the chief's managing pass in that restaff can retire one of his rows or take a free source, so a
release or `stop_labor` sent after it on that row was refused (bench seed 54, t43: "Band 2 has no food
row there for the chief to hand over"), and so was another band's assign onto that source (bench seed
50, t47: "Otterbank already works (58, 7)").

**A far hunt row whose every pack is lost is the row to empty first** (`Food::packs_all_lost`, in
`row_to_empty` beside *no useful crew* and *dead row*): the herd stands past `work_range` and the
sim's crew curve - struck at the walk's rot, a walk of four turns or more losing flesh whole -
lands nothing at any crew. The reason reads `every pack lost on the walk to hunt herd_9 (6 hexes
out)`. It needs no gain guard, like the other troubled rows.

**A source this people has a live claim on is never the merely lowest row** (`food::has_live_claim`, in
`sources.rs` beside `barred_by_warn_off`). A live claim is a pending `demand` dealing of ours on the source
in `snapshot.dealings`, a `refused_demands` record with us as demander, or a `held_sources` record with us as
holder. `row_to_empty` skips such a row in its last tier (`WHY_LOWEST_ROW`) and the next lowest row is
considered, or none when it was the only one; the troubled kinds (overused, no useful crew, packs lost, dead
row) are still emptied, claim or no claim. The same predicate keeps two other places off a claimed row: `Food::draw`
leaves a claimed row at least one hand (a draw thins it, never empties it) and *make room for the build*
never pauses a claimed patch. Without it the garrison seat gave up the patch it had just demanded.

**A herd is priced off the sim's own crew-take curve, for the kit it would be hunted with, at the
rate that lands home** (`SeatMemory::outfit_take`). At the outfitting window the ordinary curve
(`SeatMemory::crew_take`, the kit held) is the one a held kit prices; `HuntCrewTakeQuery::assume_kit_held`
(proto 8) asks the same question with the band priced as if it held `max_workers` fresh units of
every item of the kit and no other row competing for them (`answer_hunt_crew_take`; equal, row for
row, to the ordinary curve of a band that really holds them). `SeatMemory::refresh_outfit_takes`,
run in `Composite::observe` after the held-kit curves, asks it for every own band whose loadout
window is open and every huntable herd within `hunt_reach` that a roster kit clears - under the
herd's own `herd_kit_id` when that kit clears it (mass window and `attack > defense`), else the
roster's best clearing kit (`Food::outfit_kit_for`) - nearest first, at most `OUTFIT_CREW_TAKE_ASKS`
(32) a window, since a window is one frame and cannot wait for next tick. The answers are a cache of
their own, dropped at the next ask. A herd with no curve gets no hunter.

⛔ **THE CURVE THE AI READS IS WHAT LANDS HOME, NOT THE TAKE AT THE SOURCE.** `HuntCrewTakeRow`'s
`animals_likely` is a resident band's take at the source and does not move with distance. Past
`band_work_range` a herd is a work party (`work-party.md`): it walks out, porters ferry packs home and
flesh rots on the walk, so on a boar herd at 5 hexes a crew of 6 takes 3.6 a turn at the source and
lands 1.3. Each row therefore also carries `home_animals_likely` (the caravan forecast's `rate_home`
over the herd's food per animal, through the same `forecast_hunt_caravan` the turn and the compose
sheet's `rate_home` answer through; equal to `animals_likely` inside the apron) and
`home_first_load_turn` (when the first pack lands; `0` inside the apron). `CrewTakeCurve::from_reply`
reads the home rate: `likely` is the home rate in food, `low` / `high` keep their spread scaled by
the same home-to-source ratio, and `first_load` rides each row. Every reader of the curve -
`expected` / `marginal` / `per_worker_yield` / `best_crew`, the reasons' quoted take, the outfit walk -
therefore reads what lands. Before this the AI priced every far herd at the source rate and sent the
band's hunters to herds that landed a third of the forecast (seeds 54, 18, 4, 16 of the sweep:
realized ÷ likely 0.4–0.55).

The demands: the baskets at `DEMAND_PRIORITY_GATHERING` (1.0 — forage pays first, and a hand
without a basket gathers nothing better than bare hands do), and **one `Resource::Kit` per kit id**
at `DEMAND_PRIORITY_HUNTING` (0.8 — hunting is what opens penning, second to the sites), summed over
the hunters dealt to the herds hunted under it. A band for whom no herd in reach clears a kit, or
whom the sim priced nothing for, ends the walk with every hand on a basket: a spare basket is not
forfeited budget, an unspent slot is. The mass window reads `HerdTelemetryState::body_mass` —
*"Biomass of one animal of this species … `0` if unknown"* — against
`KitOptionState::attack_min/max_body_mass` (*"`0` on either end means unbounded"*); a herd whose
mass reads unknown is trusted only to a kit with no upper bound. Why value and not a plateau: on
the bench's ground `gathering 17` fed seed 23 to t60 (21 working, no death) where sizing the
baskets at the sustained plateau alone (`gathering 2, big_game 15`) starved it (4 working, 19 dead).

**Beside the kits, the hoe estimate — posted, not crafted** (`Food::hoe_estimate`, off the land
reading's shape, "The land reading" below; nothing when the band has no reading). From the
shape's first planned band that holds a patch with `tended_food > 0`, its richest such patch:
hoes wanted = `Site::tended_keepers_hoed` (the keeping crew alone, hoed — the take crew gathers
and needs none) + `founding_min_workers` builders (the wire's founding floor stands in for the
crew the first cultivate would be dealt), one hoe each; materials = `HOE_RECIPE_BONE` (0.2) bone + `HOE_RECIPE_FIBRE` (1) fibre per hoe, the total rounded up to whole units (`whole_units_for`, past `DEMAND_ROUNDING_TOLERANCE` of float noise)
(`recipes.json` → `hoes`); and a `Resource::Craft { item: "hoes", start_tick }` for that many,
where the turn cultivation is expected known is `CULTIVATION_LESSON_COST / (LADDER_LEARN_RATE ×
the patch sites the shape works)` turns from now (`intensification_ladder.json`:
`lesson_costs.cultivation` 40, `learn_rate` 1.0 per worked source per turn) and the crafter
starts `hoes × HOE_RECIPE_WORK (5) / (HOE_CRAFT_CREW (1) × CRAFT_PROGRESS_PER_WORKER_TURN (2.0)
× BARE_HAND_CRAFT_RATE (0.5, bone's `hand_working.rate` — the hoes read bone's `density`, so
bone is the bench material))` turns before that, never before now. All three at
`DEMAND_PRIORITY_HOES` (0.6 — after the kits that feed today, before `Land`'s scout). The
constants are restated in one block at the top of `rules.rs` (with `HOE_BUILD_WORK_PER_WORKER`,
below); the server's config is the authority, and
`config_pins::the_hoe_constants_match_the_shipped_config` holds every one of them to the shipped
JSON by `include_str!` of `recipes.json`, `materials.json`, `intensification_ladder.json` and
`equipment.json` (a file include, not a crate link — the `SHIPPED_CONFIG` rule), so a retune of
any key fails that test rather than silently mis-sizing the estimate. The orchestrator fulfils the bone and fibre it can from the window's material budget
(the pre-fill fills what they leave, below) and **declines the craft** — `auto-craft decides` when the band's bench has auto-craft on (`Craft` runs
the bench, below), `no crafter yet` otherwise — so the log carries the ask and its timing and nothing
is crafted for it. On the eight Standard bench seeds at t1 every band posts `bone 2, fibre 6,
craft:hoes ×6` — two hoed keepers on the richest climbable patch plus the founding four.
**`Land` posts** (`Land::outfit_demands`) `wayfinding` ×
`ceil(land.scout_range / the kit's published vantage tier)` (the roster's `scout_vantage_range` for `wayfinding`, one tile where it is unlisted) for a band with an open window that is blind (fewer than
`known_tiles_floor` known tiles within the horizon), at `DEMAND_PRIORITY_SCOUT` (0.5 — after
food; it sees farther and nothing eats it).

**The orchestrator resolves** (`RulesOrchestrator::outfit` → `Outfit { band, kits, materials,
grants: Vec<(Resource, Grant)> }`, a `Grant { granted, reason }` per demand — `whole`, `trimmed`
with the reason, or `declined` with it): the kit demands ranked by their `priority`
(ties by requester id), walked granting `min(asked, what the carry left can hold)` —
**one carry budget** (`loadoutWindow.carryCapacity`) for kits and materials alike, a kit weighing its
items × `openingLoadout.itemCarryWeight` and a material unit its `carryWeight` (`materials.json` `weight`), exactly as the
sim's `OverCarry` weighs an order (`band-carry.md`); on a splinter's take
(`parent_band_id != 0`) the cap is the parent's supply of **every item** the kit lists —
`BandLoadoutSupplyRowState` is *"One cap row … how many units of `id` this take may claim"*,
keyed per **item**, and the window's doc is explicit: *"A kit row cannot be capped on its own …
what the sim validates is the expanded item list, whole"* — so a kit's cap is the minimum over
its `item_ids` and each grant draws those items down (the sled both hunting kits carry is one
supply). Two demands for one kit coalesce into one line; a `none` kit and a kit the roster does
not name are never lines. Materials the same way against the carry left and the pick list;
then, on a grant window, **the campaign pre-fill fills whatever carry the demands left**
(`rules::prefill_over`: `opening_loadout.material_defaults`, the sim's own suggestion,
scaled to the material load the carry left can hold and floored — proportional, remainder unspent,
`fit_to_carry`'s rule), coalesced with the demanded lines. A splinter's take carries no pre-fill.
Before the pre-fill filled the remainder, a material demand displaced it entirely and left the
budget unspent. Never a load above the carry: the sim refuses the whole order.

**The composite emits** (`Composite::outfit_windows`): one `set_starting_loadout` per open window
with something to send — a window with nothing gets no order, because an empty order on a
splinter's take *"would hand the whole dowry back"* (`BandLoadoutWindowState::kits`) — placed
**before** the arbiter's commands, and recorded as an accepted `decision` with `specialist:
"orchestrator"`, `intent: orchestrator:outfit:<band>`, both scores `OUTFIT_SCORE` (1.0, "not
weighed"), `reason: "outfit: gathering 8, big_game 9 [food 17 asked, land 0 asked]"` and
`commands_text` in the grammar. **The loadout does not pass the arbiter's six steps**: it spends
no worker budget and gives no band an order, the two things the steps ration (`arbiter.rs`). §3's
"the orchestrator never emits a command" stays true — it resolves, the composite emits.

**The grammar arm.** `render_command_line` renders `set_starting_loadout <faction> <band> [kit
<id> <n>]... [material <id> <units>]...` and its round-trip test parses it back, so the decision
log's `commands_text` and a human seat's imported `set_starting_loadout` read the same way.

**Measures** (`board.*`, reported and **not ratcheted** — the ratchet takes the board on once it
has a second customer): `board.posted`, `board.expired`, `board.declined` (every hoe craft today, with either reason),
`board.fulfilment_rate` (`fulfilled / (fulfilled + expired)`, `null` with neither; a declined
demand is outside it), `board.latency_turns` (mean ticks from a demand's `posted` record to its
`fulfilled` one), and `board.<requester>.fulfilment_rate`. **The viewer**:
the Orchestrator panel's *Demand board* block lists this tick's demand records (`requester ·
resource ×amount · state (granted)`), and a band's ledger row shows `outfitted: gathering 8 ·
big_game 9` on the tick its loadout was sent (read off the `orchestrator:outfit` decision); the
Decisions tabs gain `orchestrator` the moment such a decision exists, since the tab set is the
decision log's specialist names.

### `Food` (`specialists/food/`: `mod.rs` the plumbing, `rules.rs` the eight rules, `ledger.rs` the projection, `sources.rs` the source vocabulary)

Owns `runway_turns`; alarms `food_short` when the minimum own-band `turns_of_food` is below
`food.runway_floor_turns`. **The AI asks for a source and the sim staffs it (#871).** A forage or
hunt `assign_labor` carries `workers: 0` (`NO_MAX`, `Food::assign`) - the count on a staffed row is
the player's Max and `0` means none, so the sim staffs the row from the pool its priority order
leaves (`.claude/rules/core_sim/work-party.md`, *Three staffing passes*). The count a rule PLANS
(`Cost::workers`, the ledger projection, the reason's `x6`) is the ledger's, never on the wire; the
row's `workers` read back next frame is the sim's crew. A rule that empties a row sends `stop_labor`
(`Food::release`), never `assign_labor ... 0`; a rule that only thins one sends nothing, so the
"donor reduction" lines are gone from every rule's commands. The band-wide roles
(`warrior` only: `roadwork` is staffed from a Max, and `scout` is a range in tiles past the local range that the sim staffs) stays a count the player sets. A build names no count at all: the
declaration is the whole order and the sim deals the builders.
Every assignment is `assign_labor` with kit and floor left `None` (the
job's default on the wire) — except *draw down to survive*'s, which states the floor; `policy` is
left `None` too, because the field is **retired** —
*"a labor assignment carries a `floor`, not a stance … the server ignores it"*
(`CommandPayload::AssignLabor::policy`), so the balanced take is the default floor.

**Only a NEW source is an `assign_labor`** (`Food::open`, `Food::holds_row`). A row the band already
holds is staffed by the sim from the pool whatever count or floor-less order is sent, so a rule's
`assign` onto a held row is dropped from its commands: *negative income*'s dealt hands, the single
best source, a row emptied onto a source, *feed while moving*, *spare hands into hunts* and *hold the
ground*'s raise all go through `open`. The hands dealt onto held rows still price the change (the pool
they leave is real), and the donor side stays real - `stop_labor` for an emptied row - so a candidate whose commands are all dropped is discarded (`reassignments` retains
only candidates with a command), and *hold the ground* answers nothing when the sim already keeps the
row first. Idle hands beside rows at their floor therefore produce no *negative income* order; they
are *draw down to survive*'s case, which now also considers a forage row the sim staffed with nobody
while the band has idle hands (`workers == 0 && idle_workers > 0`), pricing it at the idle crew, and
lowers its floor. The no-op "N idle hands -> forage X" order used to win arbitration every turn
(score about 0.7 against about 0.08) and starved the drawdown on bench seed 3.

**No kit, no hunt.** `equipment.json`: *"A SPAWNING BAND OWNS NO EQUIPMENT AT ALL … HUNTING YIELDS
NOTHING AT ANY CREW SIZE until a spear is crafted"*; a seat that sends no loadout plays bare-handed
(the opening window closes with nothing applied, `starting_loadout::close_opening_window`), which
is what the demand board above now answers on turn one. So a herd is a
source (`reachable_sources`) only for a band holding a unit of **the kit that herd is hunted
under**, and **credits no more hands than the units it holds**: per herd, the kit is the row's
`HerdTelemetryState::default_kit_id` (*"the one `assign_labor … hunt <herd> <n>` resolves when
the player names none"*), else `WorldSnapshot::default_hunt_kit_id` (`herd_kit_id`, `sources.rs`);
its units are, over the kit's `KitOptionState::item_ids`, the least of the summed `count` of the
band's `equipment_batches` rows for each item (`kit_units_held` - a party needs every item of the
kit; an item-less kit bounds nothing, a kit the roster does not list arms nobody), **less the
hands the sim reads as useful on the band's other hunt rows under the same kit**
(`min(workers, hunt_useful_workers)` per row: the units are the band's, not the herd's, so one
spear arms one hunter on one herd, not one on each - and a row nobody is useful on is the row
rule 1 empties first, so its hands free their units). **A band with no unit left is no source
for the herd; a band with one is, and the crew the `Source` credits (`crew_cap`) is the curve's
plateau, never the units held.** The sim prices each crew size from its own share of the band's
gear (the other rows' claims netted: `HuntCrewCurveInputs::other_rows`) and counts the unarmed
hands the quarry lets beat for the armed ones (`core_sim` `fauna.md` -> the crew curve), so
re-capping the crew by the units held priced a beater at nothing: a 4-hand band with 3 spears read
a boar at 3 hands while the sim staffed and took with 4, and the seat's search found no better job
for its hands (seed 11, tick 11). `expected` / `marginal` count no hand past the plateau, and
`usable(existing, more)` is what a rule may *send* - rule 1's single-source candidate, the
row-to-empty candidates, *feed while moving* and *spare hands into hunts* all assign a herd at most
its plateau.

**A herd is forecast by the sim's crew take, never by its row's rate.** The herd row's
`per_worker_yield` is the kit's **carry** (the big-game sled, `40 biomass × 0.02` = 0.8, at the
then-shipped meat rate, on every herd in view), not a kill rate: ranked on it, seed 54 put hunters on a boar, read a full carry a
hunter, and the sim paid 0.24 once in four turns — one boar at a time, about what bone spears do
(`engage 0.33` as the boar then shipped, `retreat 0.25`). The sim already answers the real question:
`QueryPayload::HuntCrewTake` is, per crew size `1..=max_workers`, the low / likely / high
**animals** a *resident* band brings down per turn at the base tuning, with the band's live wear
and kit coverage priced in and `armed_crew` saying why the curve stops (`answer_hunt_crew_take`,
`core_sim/src/forecast_query.rs` — the compose sheet's own number). `oracle.rs` is how the brain
asks it: `CrewTakeOracle::crew_take(&CrewTakeAsk) -> Option<CrewTakeCurve>`, the ask naming the
faction, the band (its wear is a term), the herd, the kit the herd is hunted under
(`herd_kit_id`), the floor (`BEST_FLOOR`, the wire default every row is worked at — a term of
the answer, not a filter) and `max_workers = working_age`; the curve is the reply **converted to
food** (animals × the row's `food_per_animal`) with `body_food` kept beside it. `LinkOracle` asks
the seated link; `Unasked` answers nothing (what `decide`'s own fold and the tests use); the
tests' `Canned` serves curves by herd id. **The cache and its key.** `SeatMemory::crew_takes` is
per `(band, herd)`, refreshed in the composite's `observe` by `refresh_crew_takes` — after the
rows are folded (a row is held to the forecast it was staffed under) and before the ground is
read — for every huntable herd within `SeatMemory::hunt_reach` of an own band whose animals are
worth food:
a question is due when there is no entry, when the **key** has changed (the kit id, the band's
resolved `attack` under it off `kit_tiers`, the units held, and the herd's biomass in
`CREW_TAKE_BIOMASS_BUCKET` (0.25) fractions of its `K`), or when the entry is
`CREW_TAKE_REFRESH_TURNS` (5) old (the sim's answer moves with wounds and wear the key does not
carry). The herds never asked about come first, then the nearest; `CREW_TAKE_ASKS_PER_TICK` (8)
are asked and the rest wait for next tick, so a fresh band with thirteen herds in reach has them
all within two ticks (on the bench, 4.5 a tick on average, with something left waiting on one
tick in seven). An unanswered question is cached as such and re-asked on the same terms, never
every tick. A rewind (`forget_after`) drops every curve. **A herd with no curve is not a
source that turn** (`reachable_sources` skips it), whatever its row says. On the `Source` a herd's
`expected(hands)` is the curve's `likely` at `min(hands, crew_cap)`, `marginal` the difference,
`per_worker_yield` is `likely(1)` (the smallest crew's take, so every caller reading a per-hand
rate reads something honest — the row-empty guard's `runway_gain_fraction × rate` idiom included),
and the **best crew** is the size taking the most per hunter (`CrewTakeCurve::best_crew`). Every
reason that names a herd as a destination quotes the curve at the crew sent
(`Source::describe_for`): `hunt game_aurochs_80: 2 hunters, likely 0.45/turn (sim crew take, low
0.00 high 0.45)` — and on seed 54 those two hunters brought an aurochs (1.6 food) home at t8,
t13, t19, t35 and t42, a kill every five to six turns against a body of 1.6 at 0.45 a turn.
Before
this the reading was band-wide (`hunting_kits_held`, the hunt-job kits whose `kit_tiers` row
resolves an `attack` above the bare hand's — kept for the log): a band holding **one** `big_game`
kit read a deer row at `0.8` a hunter and rule 1 multiplied by twelve hands, three turns running
on bench seed 19 (t2–t4, the sim's own reading three useful hunters, then one), for no food.
Nothing is said in a reason: the rules simply rank forage. Before the kit gate at all, `Food` sent
twelve hands to a herd every turn for the first 10–13 turns of every bench seed, each rejected
next turn as *no useful crew*.

**Surplus hands are free hands.** `LaborAssignmentState::workers_needed` is *"Minimum workers that
would have produced this turn's take — the overstaffing signal. `workers > workers_needed` ⇒ the
binding constraint was not labor, so the extra workers were idle"*, so a row's surplus is
`workers − workers_needed` (`surplus_hands`, `sources.rs`; `0` on a row whose `workers_needed` is
`0` — a fresh row and one that produced nothing alike, neither an overstaffing signal). The sim's
`workers_needed` already counts the hands the row's site kept with (`docs/plan_site_crews.md` §4),
so the surplus needs no correction for keeping. `Food::draw` never takes a row below its keeping
hands on either tier (`keeping_hands`: the source's `upkeepHands`, rounded up): a hand drawn under
that line comes out of the keeping and rots the site.
`Food::draw` frees hands in three tiers — idle, then the surplus on the rows offered for it (each
down to its `workers_needed`, at no cost), then the rows named until each is empty — a row the
caller names in `keep` is never drawn below the crew given for it on either tier (*hold the
ground*'s harvesters) — and every rule that moves hands draws through it.
Before the surplus tier a band that had parked all seventeen hands on a patch needing eight read
`idle 0`, so no rule could find a hand to move and the seat went silent for fifty turns.

**There is no builders pool to release.** A declared build is dealt its hands by the sim from what
the rows leave (`docs/plan_labor_at_scale.md`, *Builds join the site's crew*), so a build that cannot
progress holds none and a rule never reaches into a band-wide pool. *Upgrade the ground* declares and
sizes nothing: it frees the hands the build is priced on by reducing the rows. **There is no keeping
pool to trim** either: a patch is kept by its own forage row, which keeps first and gathers with the
rest (`docs/plan_site_crews.md` §2.1), so a keeping hand the bill does not need is already
gathering.

**The cluster is one reading, shared.** `cluster_take(view, memory, band, standing, hands,
is_dead)` (`sources.rs`) is what a band of `hands` would take per turn from **every** workable site
within its `work_range` of `standing` — the sites `reachable_sources` would admit (discovered,
`workable_patch_at`, forecast above zero, unowned or own, under no foreign band, not dead), each
rated by `Food::rate` with the ceiling `Source` carries, the hands dealt greedily to the best rate
first up to each site's **plateau** — the smallest crew `n` with `crew_take(n) == crew_take(n+1)`,
which for `min(n × rate, ceiling)` is `ceil(ceiling / rate)` — then the next site; `total` is the
takes summed and `sites` is `(tile, hands dealt, take)` per site. `cluster_take_over` is the same
deal on top of crews already standing (`existing(tile)`, whose take is not counted again; `None`
strikes a site out); `cluster_sites` is the same site list with its rates, for a caller that
prices the sites itself (outfitting), and `sustained_hands` is the crew whose take reaches a
site's Best-floor regrowth. `Land` ranks a standing tile on it (`Ceiling::Standing`, the whole
stand), so the two specialists read ground the same way; `Food` deals its free hands through
`deal_free_hands`, **two passes of the same deal**: every site up to its sustained crew first
(`Ceiling::Sustained`), then the hands left up to each site's **surplus** crew
(`Ceiling::Surplus` — the room above the floor, `max(0, biomass − BEST_FLOOR × K) ×
provisions_per_biomass`, whose plateau `ceil(room / rate)` counts only the hands *above* the
sustained crew), each pass through rule 1's `improves` guard. A patch at or below its floor has
no room and takes no second-pass hand; hands neither pass can place stay idle, which is what
*split to feed* reads next. `is_dead` is `Food::is_dead` handed in as a
closure — `Land` holds none of `Food`'s dead-row levers and passes `NEVER_DEAD`; a dead source
already reads its realized rate, which is what made it dead, so the cluster weighs it down
without a verdict.

**The plan hands `Food` goals** (`Plan.goals[food]` = `Goals::Food(FoodGoals { net_income_per_turn,
runway_turns, ground_rung })`, from `tuning.purposes` and `modifiers.reserve_turns`), and **the goal gap is the score**:
every rule projects the band's book under its change through the ledger below and scores
`goal_progress` (the arbiter then applies the plan's priority; a specialist no longer scales by a profile weight). A rule handed no goals — `Plan::pass_through`, the scripted brain's plan,
whose brain has no `Food` — proposes nothing (`the_pass_through_plan_proposes_nothing_from_any_rule`).
Each rule yields at most one proposal per band, the arbiter keeps those whose claims (the rows they
set, the band's move) do not collide, and the `reason` is
`"<rule>: <subject> [ledger: trough X at tN, positive again tM]"` so the viewer shows which rule
fired and what the ledger said. The rules, in `propose` order:

> **Every decision reads `food_need`, never `food_consumption`.** `food_consumption` is what the
> people managed to eat — `min(need, larder)` at meal time, and the meal comes before the turn's
> take lands — so a band whose larder is short at meal time reads as eating less than it does and
> breaking even while it starves. `food_need` is what they must eat, the same number the sim's own
> runway drains by. The instruments (`scoreboard.jsonl`, `observations.jsonl`, the bench measures)
> still record `food_consumption`: a record of what was eaten is a fact, not a decision.

> **What a rule may take off a food row** (`Food::still_fed`). *Negative income*'s moves off a row (the
> lowest or troubled row onto another source, alone or with the free hands), *feed while moving* and
> *spare hands into hunts* each leave the band fed: the hands give up their rows' **steady** yield
> (`eaten_realized`, a kill's lump spread over its interval; a surplus hand gives up nothing, nor does a
> dead row, one with no useful crew or one whose packs are all lost), and either the steady income left
> still covers `food_need`, or the larder carries the shortfall for the new crew's first-food turns and
> the steady income after the swap covers the need or beats the income before. First-food turns
> (`Source::first_food_turns`) are one turn for a patch, and for a herd the curve's `first_load` plus
> `ceil(body_food / landing)`; no safety margin is added. What the new source lands (`Source::landing`) is the curve's home take, not cut by the stream
> keep. The guard changes no source's price.

- **negative income** (`food:assign:<band>`) — fires on the band's steady income
  (`food::steady_income`: `eaten_realized` summed over its rows) under `food_need`
  **or** `idle_workers > 0` **or** a row with surplus (idle and surplus hands alike are negative income
  against what they could earn). Weighs three reassignments within budget — (a) the free hands,
  idle plus every row's surplus with each donor row cut to its `workers_needed`, **dealt across
  the sites in reach in two passes** (`deal_free_hands`, above: each site's sustained crew
  first, then the room above its floor; one `assign_labor` per site that changes, its reason
  naming both — `forage 30,20 ×9 (sustained 2, surplus 7)` — so a band in a cluster spreads
  over it instead of piling seventeen onto a site needing eight, and a patch stripped to its
  floor takes no more; dealt by the standing stock, seed 19's t9 handed eight "surplus" hands
  to a patch at its floor that took nothing extra) and, weighed beside it, the same hands onto
  the single best source none of them leave
  (which may be a herd, up to its kit units; one site in reach and no herd: nowhere to put
  them, and the rule is silent) — **either only where the hands improve the take** (`Food::improves`): a site's
  marginal take of the hands moved, read against the patch's **honest ceiling**
  (`honest_ceiling`, the room above the Best floor plus the floor's regrowth — a patch
  `Source`'s `ceiling`), must be at least `food.runway_gain_fraction × moved × rate`, the
  row-empty guard's idiom. That alone holds seed 23's t45–t52 shuffle (47,5 and 49,5 each read as
  having room for one more hand by the standing stock while the frame read that hand as surplus
  wherever it stood; at the honest ceiling the other patch's marginal for it is nothing —
  `the_seed_23_shuffle_is_held_by_the_marginal_test_alone` stages the shape). There is no
  row-full half: reading the band's row there as full when `workers ≥ workers_needed` misread a
  one-hand row, since `workers_needed` is only the crew that produced *this turn's* take — 60,12
  at `w1 n1` read "full", and seed 50's parent sat with six spare hands beside it and starved
  (11 working / 11 hunger deaths at t60; with the half gone the seed reads 45 alive, no death).
  On the eight Standard bench seeds the marginal-only guard, the honest `Source` ceiling and
  the pool releases together read 327 alive / 20 hunger deaths / 14 patches improved at t60
  against the row-full form's 306 / 16 / 10 — seed 27's 17 deaths the whole of the difference
  in deaths, from the hold at t28 described under "The pools release their spare hands"
  (above), which the row-full half had masked by keeping that seed on another path
  entirely, (b) the *row to empty first* onto the best other source, (c) both onto the best
  source for the whole crew — and takes
  the one closing the most goal gap, ties broken by net income added (`closer`: once the goals
  are met every candidate closes the same nothing, and without the tiebreak the band took the
  first one offered). The row to empty first is an **overused** row (`Food::overused`), read by
  job. **A hunt row** reads the sim's `LaborAssignmentState::overdraws`: a kill turn cashes a
  whole banked animal, so a hunt's `actual_yield` spikes above its `sustainable_yield` under any
  floor, and the field's doc says it replaces that comparison, *"which mis-fires on a hunt's
  lumpy per-turn take"*. **A forage row** reads a take above its regrowth (`actual_yield >
  sustainable_yield`) on a patch at or below its floor (`biomass ≤ floor × carrying_capacity`; a
  patch the frame does not carry reads at its floor): `overdraws` needs `floor <
  MSY_BIOMASS_FRACTION` (the sim's `floor_overdraws`), so it is never true for a row at the
  default floor. ⛔ Read through `overdraws` alone (80b6c1e8, the last commit of #664) no forage
  row was ever the row to empty first: rule 1 fell through to the lowest-paying row, moved hands
  onto stripped ground, and the forager seat starved on both bench seeds (seed 19: 1 working, 25
  hunger deaths; seed 40: 0 working, 26) against the baseline's 16 and 20 working with none —
  the baseline had been written one commit earlier and `--check` was not rerun. A take above the
  regrowth on a patch above its floor is the room above the floor being taken, not overuse — so
  rule 1 does not empty a row *draw down to survive* set below Best while it strips that room.
  (Before the floor half, a fresh patch read "overused" every other turn and rule 1 shuffled
  band 2's hands between 47,5 and 49,5 for the whole of seed 23's t45–t50.) Or a hunt row the
  sim marks
  **`hunt_useful_workers == 0`**, or a **dead row** (below) — those need no gain guard — and
  failing one of those the lowest-paying row, which moves
  only onto ground out-paying it by `food.runway_gain_fraction` per worker **and** whose marginal
  take exceeds what the row earns today, **and, on a patch, only where its hands improve the
  take** (the free-hand path's `improves`: a patch at its floor with its regrowth already taken
  has no marginal for the next hand — without it a hunter on a zero turn went back onto the
  full patch it had been surplus on, and back to the herd, every other turn of seed 54's
  t26–t45). ⛔ Distinctness is not improvement: with only "are these
  distinct rows" between them, two rows paying the same shuffled workers every turn under the alarm
  at the specialist's highest score, and one-order-per-band then rejected the idle hands as
  `conflict`. Not for a travelling band, nor for a child still walking to the site it was split
  toward (it must not strip the parent's ground — the same reason the next rule excludes it).
  Carries its change forward: rules 3–5 project **on top of it**.
- **feed while moving** (`food:feed_move:<band>`) — a band with a move target in memory and not
  yet `is_traveling` works what will fall **outside** its range from the target before it leaves:
  the idle hands and the crews of rows that stay in range after the move, onto the best source that
  will not. Never a band `born_by_split` within `food.split_settle_turns` of its birth.
- **split to feed** (`food:split:<band>`, then `food:settle:<child>`) — after rule 1's change the
  band's projected **net income is still negative or** its projected runway still under
  `goals.runway_turns` (a larder does not make a band that eats more than it earns fed), the
  parent may give up at least `founding_min_workers` (`working_age − founding_parent_min_workers`
  — **the sim's two split floors are on every cohort**,
  `PopulationCohortState::founding_min_workers` / `founding_parent_min_workers`, *"The two floors
  cross the wire; the verdict does not."*, so a crew the sim would refuse as too small is not
  asked for), no split is pending, the band is not itself a child still walking to its site,
  **the sim has not refused a split of this band at its current size or larger**
  (`SeatMemory::split_refused_at`, below), and a discovered, workable, walkable (`is_walkable`:
  not `WATER`), unowned-or-own, not-dead site **outside** `work_range`, under no foreign band and
  **not already one child's** — not within another own band's `work_range`, not the target of a
  pending split or of a child still walking (the pending entry clears the turn the child
  appears, and without this the parent split toward the same site again the next turn: seed 19
  sent three children of four to a site sustaining four, t3/t4/t16, and starved them all) —
  would feed a child on its own. **The child is sized to the site**: its crew is the site's
  `sustained_hands` at the band's rate, at least `founding_min_workers`, capped at what the
  parent may give up. **Feasible means the child survives** (`Food::child_projection`): its
  share of the larder and of the band's consumption (`crew / working_age`), no income but the
  site's Best-floor series for that crew (`floor_income`, the room above the floor front-loaded
  then the regrowth), projected over the horizon, must `survives`. **Two rings**: a feasible site
  within `food.split_search_tiles` (the supply link reach) always beats one beyond it, out to
  `food.split_reach_tiles`; within a ring the child's projected net income ranks, nearer first on
  a tie. `split_band <crew>`, with `Memo::Split { target }`. **Budget-free**: the proposal is
  `Cost::claimed(0, …)` — a split moves people out of the band, it is not labor churn against
  `Food`'s share, and its split claim still collides with any move of the band; charged
  to the budget it was `over_budget` on seed 19 every turn rule 1's shuffle claimed the hands
  first (proposed t6, rejected, silent until t33). The change carried to the ledger is the
  parent's: the rows the crew leaves are lost, **the mouths that leave with it are gained**
  (`consumption × crew / working_age`, payoff `0`); the child's take is the child's.
  The child appears on the parent's tile next turn (`split_band_from_parent`,
  `core_sim/src/systems/fission.rs`); `SeatMemory` matches it and **settle** walks it there with
  `move_band` under `food:settle:<child>` every turn until arrival (the commitment bonus), the
  travel priced by `view::turns_to_walk` off the band's published pace (`bandMoveTilesPerTurn`).
  Estimates by hex distance over that pace are approximate until #1194: closed ground and roads
  change a walk's time.
  The refusal memory is the belt behind the floors: a split can be refused for a reason the floors
  do not state, the refusal shows in the failed-command log, the pending entry expires — and the
  memory learns from the frame that a band of *that* size cannot split, so the rule is silent
  until the band has grown. (With the shipped floors `4` / `6`, ten working-age split 4, nine
  split nothing, seventeen split the site's sustained crew.)
- **spare hands into hunts** (`food:hunt:<band>`) — projected net after rule 1 is at
  `goals.net_income_per_turn` or within `food.near_positive_fraction` of it, **or** is at least zero
  while the band holds its reserve (`Food::holds_the_reserve`: food in hand, whatever the goal; the
  net each candidate must then keep is break-even rather than the goal), and a live huntable
  herd is in reach: the most hands off the **forage rows** — their surplus first, then the
  lowest-paying (never the idle hands — those are rule 1's, and a hunt drawn from them competed
  with the assignment for the same rows) — whose leaving keeps the projected net at the
  goal with the herd's take counted, and whose projection survives.
- **hold the ground** (`food:hold:<band>`) — a patch the seat owns, or a herd on the band's hunt
  row (`Food::kept_sites`, `KeptSite`), whose row reads
  `upkeep_shortfall > 0` (the standing-upkeep bill for holding its rung, unpaid —
  `docs/plan_standing_upkeep.md`) has **its own forage row raised** on the band that holds it —
  **with or without hands on the row**, since a row with nobody on it keeps nothing
  (`docs/plan_site_crews.md` §2.1: the row's crew keeps first and gathers with the rest). Each short
  row is raised by the hands its keeping is missing, `ceil(upkeepWorkersNeeded − upkeepHands)`, at
  least one (`HOLD_MIN_HANDS`, `Food::keeping_hands_missing`) — a patch still reading short with
  the wire's count already keeping is kept by hands delivering under the `PER_WORKER_OUTPUT` the
  count is `ceil`ed by (49,5 on seed 23: `need 1, supplied 0.98, short 0.92`), and one more hand is
  what closes it. The reason reads `hold the ground: N hands keeping …`. One proposal per band
  naming every short patch; the kit left `None` — the keeping's tools follow from the patch's rung.
  The hands come from the idle first, then the surplus,
  then the lowest rows — **never from a short row itself** (raising a row by hands drawn off the
  same row keeps nothing) and **never the harvesters**: every kept patch keeps its sustained crew on
  its row (`sustained_hands` at the band's rate, at least `HOLD_MIN_HANDS`; `Food::draw`'s `keep`
  floors), only what stands above it being drawable, and short of the missing hands the hold pays
  what it can find, down to one, rather than nothing. ⛔ On seed 27 an earlier hold drew all three
  forage hands off 37,35 for its own bill, priced the tended premium those hands would have
  gathered, and the band's income read 0.00 from t29 until it starved (17 hunger deaths). The
  change is priced like any reassignment: what they earned where they stood against **the rung
  lost** — an unpaid bill costs the whole improvement, so the hold keeps, as a `Change::Series`
  over the horizon, the rung's premium per turn (`tended_yield`, `field_yield` on a field, less
  the wild take the row's crew makes on that patch; nothing where nobody forages it) **once the
  rung is complete** (`is_cultivated` / `is_field`; the bill runs during the build too, but a patch
  mid-build earns no premium yet) plus, **on the horizon's last turn**, the rebuild the seat would
  otherwise declare again: the work already done (`cultivation_work_done`, the full cost once
  complete) in builder-turns (`/ build_work_per_worker_turn`) at the row's rate. The rebuild sits at
  the end because an avoided cost is never food in hand: it raises the runway the goal is held
  against, never the trough. Put on the first turn it read as 76 food at t0, the survival check
  lied, and band 4 on seed 23 gave its last forage hand to a hold at t25 and starved. **On a
  completed rung the proposal is `standing`** — a bill the arbiter pays before weighing any bid
  (above); mid-build it is a bid like any other. **A bill the band cannot pay without starving is
  defaulted on**: the projection with the bill paid must `survives` (trough above zero), as every
  other rule's must, or nothing is proposed and the rung unwinds. Paid unconditionally, band 2 on
  seed 24 held 7,18 three times at a projected trough of −22, −40 and 2 with seven hands, and by
  t32 kept three, built with four and fed nobody. Over the sixty-seed sweep the unconditional bill
  ends with 286 working, 1103 hunger deaths and 29 improved patches; gated on `survives`, 399, 951
  and 15 — survival is the purpose, so the gate stands and the patches it lets go are the price.
  Fires before *upgrade the ground*: holding what the band has beats declaring the next rung.
  **A herd is held the same way** (`docs/plan_site_crews.md` §2.2): its hunt row is raised by the
  hands its keeping is missing, never drawn from, and kept at its keeping hands when another site
  is short. Its bill is priced at the row's own take — an unkept herd sheds the flock the row
  culls — with no rebuild term, because tameness never bleeds; a tamed herd's hold is `standing`.
- **upgrade the ground declines a build the band cannot keep once it stands**
  (`docs/plan_site_crews.md` §2.1). The finished rung's bill (`rungQuotes[plant:tended].upkeepDemand` /
  `rungQuotes[plant:farm].upkeepDemand`, above what the patch owes today), in bare hands (`/ buildWorkPerWorkerTurn`),
  on top of what the band already owes (`Food::keeping_owed`: every site its rows hold, a build in
  flight at its **finished** bill, a herd's `rungQuotes[animal:pastoral].upkeepDemand` / `rungQuotes[animal:pen].upkeepDemand` while declared)
  must fit in the free hands plus the hands already keeping (`upkeepHands`), or the climb is not
  proposed. It is a gate, not a price: nothing about the ranking of the climbs that pass moves.
- **upgrade the ground skips a patch another people owns** (`ForagePatchState::owner` set and not this
  people). Such a patch may be gathered from but the sim refuses the climb ("Another people hold the
  patch"), and the refused order would be the band's one upgrade of the turn.
- **upgrade the ground** (`food:upgrade:<band>`) — `goals.ground_rung > wild`, the rung's gate
  knowledge known, and a worked forage patch below it with nothing declared (`build_destination_rung`
  is *"empty when no band has declared it"*; a patch of the band's own with a destination named holds
  the seat's single climb, since **the rule declares one climb at a time** — a second declaration
  would split the free hands the first was priced to have). Knowledge is `snapshot.intensification_knowledge[faction].knowledges[id]
  .progress >= KNOWLEDGE_COMPLETE` (1.0) — the row is *"0..1 (1.0 = known)"*, there is no `known`
  flag on the ladder row (`CraftKnowledgeState` has one; `LadderKnowledgeProgress` does not), and
  `FloraShareInfo::can_cultivate` is the **species ceiling**, not the gate. Tended if the patch is
  not `is_cultivated` and `cultivation` is known; field if the goal is `field`, the patch is
  cultivated, `seed_selection` is known and `sow_site_refusal` is empty. Priced by the ledger:
  `income_gained` = the committed (else largest legal share) plant's `cultivate_payoff` /
  `sow_payoff` minus the row's take today; `income_lost` = the rows the builders' hands are drawn
  from; `payoff_turn` =
  `ceil((work_cost − work_done) / (builders × build_work_per_worker_turn))` — there is **no**
  reduced yield during the build (`yield_fraction_while_building` is not in the ladder JSON:
  *"the gatherers on a source take exactly what their hands carry whatever is being built beside
  them"*). Builders = the free hands (idle plus every row's surplus — **the patch's own row
  included**, cut to its `workers_needed`, which is what keeps the declaration attached), all of
  them since they cost nothing, then the smallest crew up to the rung's `max_builders`
  (`ladder_rungs[].max_builders`) whose projection survives and whose payoff is inside
  `food.projection_horizon_turns`, drawn from the hunt rows, then the lowest forage rows.
  Commands: `cultivate`/`sow`, **then the row reductions** (`stop_labor` for an emptied row) — the
  declaration is the whole order, and the sim deals the builders from the hands the rows leave.
- **make room for the build** (`food:room:<band>`) — the sim staffs every food row's keepers and
  hold crew before any builder, so a fed band whose rows take every hand leaves its build with
  nobody. **Room is wanted** (`Food::room_wanted`) when the band has a climb in flight (a patch
  one of its forage rows works, with a build declared and `builders_cap > 0`) and it **holds its
  reserve** (`Food::holds_the_reserve`): the band's book at its **steady** income
  (`Food::steady_book`: `food::steady_income`, `eaten_realized` over its rows — `food_income` pulses
  with every hunt
  kill, and a reserve read on it was undone the turn after it was spent), projected over
  `food.projection_horizon_turns`, survives and ends lasting at least `goals.runway_turns`, the
  personality's reserve. ⛔ One test for both halves: a larder-only runway (stock ÷ drain) kept a
  row paused on sweep seed 5 from t24 to t40 while *draw down to survive* was stripping the band's
  other patch, because the two rules read the band's food two ways. While room is wanted
  *negative income*, *split to feed* and *spare hands into hunts* are silent, so no free hand is
  placed on food and the hands the sim leaves over go to the build; with no build in flight spare
  hands go to food as before. While the build reads `builders_staffed < builders_cap` the rule
  **pauses** the band's lowest-paying forage row (`Food::row_rate`) — `assign_labor` at floor
  `PAUSED_FLOOR` (1.0), so the stand is never above the floor and the sim staffs the row's keepers
  only — one row a turn, and only where the band still holds its reserve with that row's
  `realized_yield` gone. ⛔ **Never a
  patch with a build declared on it**: a climb needs take room on its own patch
  (`requires_work_room`), and pausing it blocked the build it was paused for (`blocked_reason:
  escapement`, bench seed 59 t19). Once room is no longer wanted — the build stands, or the
  band no longer holds its reserve — every paused row goes back to Best in one proposal (`harvest
  again: forage x,y, …`). Both proposals are `standing` at `MAKE_ROOM_SCORE` (1.0):
  the declared build's hands are a bill, not a bid. *Draw down to survive* never touches a paused
  row. Without the rule, the AI's rule 1 put every hand the staffing freed onto a new food tile
  (seed 59 band 2 at t23: food income 1.96 against a need of 1.51, *"1 surplus hands … -> forage
  4,14"*), and the build sat at 0 builders from t22 to t49.
- **draw down to survive** (`food:drawdown:<band>`) — the projection of **the plan in force** —
  the band's book plus every change rules 1–5 proposed this turn (rules 2–5 answer their change
  through `*_change`, and `propose` collects them) — troughs at or below zero. Candidates: each
  worked forage row at each floor from a `FLOOR_STEP` (0.1, the slider's coarse step: ten
  projections per row) under Best down to `food.survival_floor`, each priced through the patch
  model below as a `Change::Series` (the row's `actual_yield` lost, `floor_income` gained). The
  **highest** floor whose projection survives wins the row; none surviving, **the floor whose
  projection has the highest trough** — the latest, shallowest failure: *survival outranks the
  peak* means "die last", never "strip the stand". Either way **a rung must buy a turn**
  (`RUNG_MIN_GAIN_TURNS` = 1: the floor's trough at least one turn of the band's consumption
  above the plan in force's, or it is not stepped to — the slide on seed 23, t34–t40, stepped
  0.4 → 0.3 → 0.2 → 0.1 a rung a turn for a hair of gap each). The row closing the most goal
  gap wins the band, **provided it closes any** (`goal_progress > 0`, the guard every rule has).
  A crew
  already carrying less than the room above Best takes the same at any floor — its series is the
  book it already has — so stripping the patch moves nothing but the learning rate
  (`plan_harvest_floor.md` §3: `learn_mult = floor / 0.5`, *"stripping teaches nothing"*);
  without the guard the first bench run proposed it at −0.7, accepted for want of a rival, and
  cultivation stalled at 0.10 from t4 to t12 on both seeds. The command is the
  row's own `assign_labor … forage x y <workers>` with `floor: Some(f)`; the reason is
  `"draw down to survive: forage 20,8 to floor 0.2, patch spent by t14 [ledger: …]"`, the spent
  turn being `FloorIncome::spent_at`. Never below `survival_floor`; never on a hunt row (a hunt's
  floor is the herd's escapement, not priced here). **Restore, with hysteresis**: when the plan
  in force survives at the row's current floor, still survives with the floor back at Best,
  **and** the band's `turns_of_food` is at or above `goals.runway_turns` (the runway the plan
  already hands `Food` — no new lever), the row goes back to `floor: None` under the same intent
  with the reason `"floor back to best: forage x,y [ledger: …]"`; until then the drawn-down floor
  holds. Without the runway condition the seat alternated drawdown and restore on one row every
  other turn (seed 23, t31–t40): a Best-floor projection front-loads the room above Best exactly
  as the drawdown did, so both survived. A floor within `FLOOR_TOLERANCE` (a tenth of a step) of
  a rung is that rung. **And every rule that re-issues a worked row carries the row's floor**
  (`Food::assign`): `floor: None` is the wire default, Best, so an upgrade's reduction of a row
  drawn down the turn before silently put it back (seed 23: t31 drawdown, t32 upgrade's
  `assign_labor forage 47,5 2`, t34 the same drawdown again); a row the band does not work yet
  takes the default.

### The projection ledger (`specialists/food/ledger.rs`)

A pure function of numbers, tested alone. `Book { stock, income, consumption }` is a band's food
book off the frame (`stores[FOOD_CARGO_KEY]` with the fixed-point divided out as the scoreboard
does, `food_income`, and `food_need` as the consumption term); `Reassignment { income_lost, income_gained, payoff_turn }`
is a change; `project_all(book, changes, horizon)` walks `stock_t+1 = stock_t + income − Σ lost +
Σ gained(t ≥ its payoff) − consumption` for `food.projection_horizon_turns` and answers
`Projection { stock, trough: (min, turn), positive_again: first turn net ≥ 0, net_after,
runway_at_end: stock_end / consumption (NOT_FOOD_LIMITED_TURNS when the band eats nothing) }`.
`survives` is §4's rule verbatim: `trough > 0`. `goal_progress(goals, before, after)` is the goal
gap closed — `(goal − value).max(0) / goal` on the runway and on the net income, each normalised to
its goal, averaged over `GOAL_TERMS` (2) — so `1.0` closes both whole gaps, `0` is no change, and a
change away from the goals reads negative. A gap is not capped at 1: a band eating more than it
earns has a runway *below zero* at the horizon, and closing that is more than a goal's worth. Once
both goals are met every change reads `0`, which is why the rules break ties on net income added.

**The ledger models the patch, not only the band** (§4). `BEST_FLOOR` (0.5) restates
`components::DEFAULT_ESCAPEMENT_FLOOR` (= `fauna::MSY_BIOMASS_FRACTION`), the wire default every
assignment gets with `floor: None`; sustained take at floor `f` is `r · fK · (1 − f)`, maximal
at `0.5` (`docs/plan_harvest_floor.md` §2). `PatchBook { biomass, capacity, provisions_per_biomass,
regrowth_samples, hands, per_worker_biomass }` is one worked patch off `ForagePatchState` with the
row's crew, and `floor_income(patch, floor, horizon) -> FloorIncome { per_turn, spent_at }` walks
it: each turn the take is `min(max(0, B − floor × K), hands × per_worker_biomass)` in biomass ×
`provisions_per_biomass`, then the patch regrows `regrowth_at(samples, B / K)` capped at `K` —
the take then the regrowth, the sim's own order — so the standing biomass above the floor is
front-loaded and the floor's regrowth follows; `spent_at` is the first turn whose take leaves the
patch at the floor. The regrowth is **the wire's own curve, interpolated**, not the logistic's
shape: `ForagePatchState::regrowth_samples` is *"This patch's own per-turn regrowth, in biomass,
sampled at evenly spaced fractions of `K` … Sample `i` of `n` is the delta at `B = i/(n−1) ×
K`; the x-axis is implicit and a client interpolates"*, and *"The `0.0` sample is the reseed floor's
lift, not zero"*, so a stripped patch regrows what the sim says it does; an empty vector reads `0`
— a curve not sent is not a flat one. `Change { Flat(Reassignment) | Series { income_lost,
income_gained: Vec<f32> } }` is what `project_changes(book, changes, horizon)` walks (a series'
entry for the turn, its last entry held past its end); `project_all` is the flat case over it.

⛔ **A source is ranked on what the crew will take, and on what this seat has measured — never on
the published per-worker rate alone.** Three facts of the frame forced this:

1. `per_worker_yield` is a *rate*; a crew of `n` takes `min(n × rate, ceiling)` with the ceiling
   composed from wire terms as `biomass × provisions_per_biomass` (the take at a zero escapement
   floor; the sim's default floor is not published, so it is an upper bound). Ranking on the rate
   sent seventeen hands to a herd of two animals.
2. **Every herd's `per_worker_yield` reads 0.8** on the fixture worlds — the kit's carry, not a
   kill rate — so a herd is forecast by the sim's crew-take curve instead ("A herd is forecast by
   the sim's crew take", above). A **patch** is still ranked on what this seat has measured:
   `SeatMemory` keeps what every worked row **realized** per worker and the mean per web
   (`realized_for_kind`), and a patch is ranked on its own realized rate, else the web's, else the
   forecast (`Food::rate`; a herd key answers the forecast it is handed). **The forecast is
   trusted over a window, and the take is accounted against it.** Per worked row the memory keeps
   `expected_sum` and `realized_sum` since the row was last staffed at its current crew (a crew
   change restarts them) and `worked_turns` at that crew; a row's **window** is the turns one
   kill takes at that crew — `ceil(body_food / likely)`, the herd's `food_per_animal` over the
   curve's likely (the rate that lands home) at the crew, **after the turns until the first pack lands**
   (`first_load`: the walk out and the pack filling, so a far row is not judged before anything could
   have been credited and its hands moved, which restarted the walk; **floored by the row's own
   `walk_tiles`**, out and back at the band's published pace (`view::turns_to_walk`), because a herd steps before the
   labor pass runs: one shuttling on the apron's edge is priced inside it and resolves a tile out,
   the crew spends its first turn walking and a one-turn window read it dead — seed 37 t7, `took
   0.00 of 2.34 expected over 1 turns`) — on a hunt row, and the profile's `food.dead_row_turns` on
   a patch
   (judged over one turn, a patch that paid nothing once was dead for good: 141 working and 30
   hunger deaths over the eight bench seeds against 157 and 13 before). A hunt row's expected is
   the curve's likely at its crew; a patch row's is **the hands the sim counted**
   (`min(workers, workers_needed)`, the whole crew when it counted nobody) × `per_worker_yield`
   — the hands above `workers_needed` were idle by the sim's own reading, which is the surplus
   signal, not a verdict on the ground (forecast at the whole crew, a patch stripped to its floor
   under fifteen hands read a tenth and was dead in one turn; every patch in seed 54's reach was
   dead by t10, rule 1 fell silent with nine surplus hands, and the band split twice and starved)
   — **capped by what the ground can give this turn**, the room above the Best floor plus the
   floor's regrowth (`surplus_room + regrowth_at(BEST_FLOOR) × provisions_per_biomass`): a patch
   standing at its floor expects only its regrowth, which is what it pays, so the accounting
   cannot call it poor for being at the floor. A row is **dead** (`Realized::dead_under`) when `worked_turns ≥
   window` and `realized_sum < food.poor_yield_fraction × expected_sum`: the row *negative
   income* empties first, and avoided while remembered, its reason carrying the accounting —
   `dead row hunt game_aurochs_80: took 0.00 of 2.46 expected over 11 turns`. A row forecast
   nothing (a hunt with no curve, a crew the curve says takes nothing) has a window of `0` and is
   never poor. Judged per turn against the carry, seed 54's boar row read poor on its first zero
   turn — the kill was three turns off — was emptied, and the herd was remembered at 0.05 a
   hunter for the run. **And a hunt row is priced by its window too** (`Food::row_rate`, what a
   row is "lowest" by and what a hand leaving it costs): while the window runs it pays its
   forecast per hand, once the window has run what it realized over it; priced at its turn's
   take, one hunter read as the lowest row on every zero turn and was bounced onto a full patch
   and back every other turn of seed 54's t26–t45, each bounce the band's one order, so the
   upgrade it should have made was `conflict` for twenty turns.
   ⛔ **The web's mean can weigh a source down but never veto it** — it is consulted only while it
   is *positive*. A non-positive prior says nothing and the source falls back to its own forecast.
   Without that guard a single `0.0` folded into `realized_by_kind["hunt"]` rated **every** hunt
   source 0.0 forever; `best_source` filters on `expected() > 0`, so all of them dropped out and
   `Food` proposed nothing at all from tick 4 to tick 30 of bench seed 23.
3. **A patch row is not a gathering site.** `forage_patches` is published for every food-bearing
   tile, but `assign_labor forage` is refused *"nobody gathers here"* unless the tile carries a
   food module (`plant_rung_site_refusal` → `FoodSiteRegistry::is_site`), so a forage source must
   also be in `snapshot.food_modules`.

### `Land`

**`Land` and `Food` rank ground by one reading, and it counts herds** (`cluster_take`,
`herd_streams` in `specialists/food/sources.rs`): beside the workable patches, every huntable
herd a camp on the candidate tile could hunt is dealt hands up to its **sustained crew** (the
smallest crew whose kept take reaches the herd's regrowth at Best, within the curve's plateau) at the
sim's crew-take curve, struck by the stream
keep above. **A herd counts only where the sim has priced it for that tile, never by a guess**: from
the band's own tile the curve is the one it asked (the take that lands home, herds within
`hunt_reach`); from another tile within `work_range` of the herd the take is a camp kill's, the
curve's **at-source** take (`CrewTakeRow::source_likely`, `animals_likely x food_per_animal`, the
same number at every distance and exactly what the sim lands home inside the apron); from any other
tile, or for a herd with no curve, it counts for nothing. So *better ground* and *move everyone*
move a band whose patches are poor toward a rich herd, with the margin and departure-memory guards
below unchanged, and a band with no herd in reach stays. The two readings that deal hands onto
patch rows alone - `Food`'s free-hand deal and the bench's `ground.*` sustained measure - stay
patches-only (`PATCHES_ONLY`): a herd is hunted through its own rules, never dealt a tile. Pinned by
`land::tests::a_band_with_poor_patches_moves_its_camp_toward_a_rich_herd`.

Owns `patches_owned`; alarms `land_short` when what the band's crew would take per turn from the
cluster it stands in (`cluster_take(here, working_age).total`, the `Food` section's shared
reading) is below its `food_need`, and no tile in view reads a better cluster — the same
comparison *better ground* moves on.

- *blind* — fewer than `land.known_tiles_floor` known tiles within `land.horizon_tiles` of a band
  asks to see `land.scout_range` tiles past the local range with `assign_labor … scout <tiles>`, once ("already asked" reads the Scout row's `scoutingRange`, not its workers). `land:scout:<band>`.
  ⛔ **The `scout <x> <y>` verb is retired server-side** (`command.retired=ignored`,
  `core_sim/src/bin/server.rs`); the standing scout role posts vantage points around the band.
- *better ground* — **positions by the cluster, not the patch** (`plan_ai_driver.md` §4). While
  the runway is falling, every discovered, **walkable** (the frame's `tiles` row is not
  `TerrainTags::WATER` — `ensure_land_tile`, `core_sim/src/bin/server.rs`, refuses a `move_band`
  onto one as `water_tile`; a tile with no row is not offered), **unoccupied** tile within
  `land.horizon_tiles` — any land tile, not only a site: the band stands on a tile and works the
  sites around it — is read as `cluster_take(tile, working_age).total`, against the same reading
  of the tile the band stands on. The tile whose total clears the band's own by
  `land.better_ground_gain_fraction` of itself (`(total − own) / total`), and which is **not the
  tile the band most recently left** (`SeatMemory::left_from`), proposes `move_band` with
  `Memo::Move { target, from: here }`; ties go to the nearer tile, then the lower `(x, y)`. The
  reason is `"better ground in view: 3 sites at 12,7 take 4.1/turn vs 0.7 here"`. One rich patch
  loses to a tile that reaches four, and a band standing beside ground it can work is not moved
  onto it. The intent persists until arrival while the target's cluster still out-takes the
  band's own: the memory holds the target and re-proposes the same `land:move:<band>` each turn,
  which is what the commitment bonus rewards. **Or the land reading's move-everyone target**
  (`Land::move_all_target`): when the band's reading classifies as `MoveAll` — the far covering
  names a `move_target`, the near ring does not feed the population, and the covering around the
  target does ("The land reading" below) — the move is toward that target under the same
  `land:move:<band>`, runway falling or not, scored at `MOVE_ALL_SCORE` (1.0 —
  *better ground*'s own score is a gain fraction under one, so the whole-band move outranks any
  in-view gain) with the reason `"move everyone: to 12,7 — the ground around it feeds 30 of 30
  people, the near ring 18"`, persisting while the reading still names the target. Gated on the
  kind and not on "a target exists and the near ring is short" alone: that looser reading fired
  once on the eight Standard bench seeds, on a band of two at t54 of seed 3 toward ground that fed
  nobody. `MoveAll` reads on no Standard seed at the tick-2 reading (seed 13 read it only under
  the tick-1 reading with herds priced at the sled's carry), so the rule is inert on the eight.

⛔ **Two guards on *better ground*, because the margin alone does not stop the oscillation.** On
bench seed 11 the band walked 20,8 → 18,8 (t12) → 20,8 (t17) → 18,8 (t19), and every arrival
dropped its rows (t19: 16 of 17 idle again). The rate under the cluster reading is
`patch_per_worker_yield` — the band's **realized** rate where it has worked, else the frame's
forecast — so the tile under
the band was read on what it had just stripped (20,8 fell 1.80 → 0.11 a turn under 17 hands) while
the tile it had left was read on a forecast, or on the last realized figure before it was left, that
the stripping had not yet reached. Each tile therefore always out-paid the other by a hair. The
margin refuses a move that buys nearly nothing — distinctness is not improvement, the runway
shuffle's lesson — and the departure memory refuses the one move the margin cannot judge: back onto
the tile whose reading is a forecast rather than the rate the band is realizing now. Neither guard
alone closed it; a tile can out-pay by the whole margin on a forecast the band's own arrival will
disprove.
  **A new walk is started only on food that lasts it** (`Land::affords_the_walk`, for both targets):
  `food on hand >= food_need x (walk + first food)`, the walk `view::turns_to_walk` over the hex distance
  plus `UNSEEN_GROUND_SLACK_TURNS` (1: the frame publishes no terrain cost) and first food one turn
  where the target reaches a workable patch, else the quickest herd's `ceil(body_food / take)`. A band
  whose own cluster takes nothing and can afford no candidate walks to the nearest one. A walk already
  under way is not re-checked, and the `land_short` alarm does not read the larder.
- *rejoin* (`Land::rejoin`) — an own resident band walks back within logistics reach of help. **A new walk starts only
  when all four hold**: (1) the band is short of food (`specialists::food::short_of_food`, the `FoodShort` alarm's own
  predicate) and has no `pooling_links`; (2) `food::income_below_need` (steady income under
  `food_need`; a positive net is recovering, and one lean or fat hunt turn does not decide it); (3)
  `cluster_take_sustained(here, working_age).total < food_need` (the ground it stands on cannot feed it at the
  sustained take - the observation's `ground.sustained_take_here`); (4) the walk, `ceil(hex distance / the band's published pace)` (`view::turns_to_walk`),
  is at most `turns_of_food` (a walking band earns nothing). The helper is the nearest other own resident band that is
  not short of food (ties to the lower band id); the target is the discovered, walkable, foreign-free tile nearest the
  hungry band within `LINK_REACH_TILES` (3) of the helper's tile (`geometry` distance, wrapped; ties to the lower
  `(x, y)`). The snapshot carries no link-reach lever (`supplyNetworkSpanTiles` is the span a network formed at), so the
  constant restates `supply_network_config.json` `reach_tiles` and
  `land::tests::the_link_reach_matches_the_shipped_config` pins it by `include_str!`. `move_band` under
  `land:move:<band>` with `Memo::Rejoin`, scored at `MOVE_ALL_SCORE` with the reason `rejoin: no band in reach and food
  short; walking to x,y beside band M`; while it fires *better ground* proposes nothing for the band, so one
  `land:move` goes out. **Once started** it persists through the move-target memory: `SeatMemory::is_rejoining` marks a
  target set under `Memo::Rejoin` (cleared on arrival, by a later `Memo::Move`, and by `forget_after`), and a marked
  target still standable and within reach of a fed own band is re-proposed each turn, with conditions 2-4 not
  re-checked, until arrival or until the band has a link or is no longer short. A *better ground* target is never
  continued as a rejoin. Not subject to the `left_from` guard. Silent with no fed own band.
- *room* — for an expansionist people (`modifiers.expansionist`), a band above `land.split_size` standing on ground the faction owns
  proposes `split_band` with half its workers. `land:split:<band>`.

⛔ **`Land` ranks ground by what it pays a worker, not by what is standing on it.**
`carrying_capacity` is the land's biomass `K`; `per_worker_yield` is what the crew eats, and the two
disagree badly — on bench seed 23 the band's own tile carried the neighbourhood's most biomass
(195.0) at its **worst** rate (0.249/worker), beside a 150.0 tile paying 0.531 and a 70.0 tile
paying 0.548. Ranked on capacity, *better ground* correctly found nothing better and the band
starved where it stood: 17 → 5 workers, 19 hunger deaths, with `Land` silent for all 30 turns. So
the cluster deals hands to the best `patch_per_worker_yield` first — the same accessor `Food`
rates a source with, so the two specialists cannot drift apart — and `carrying_capacity` enters
only through the ceiling that sets a site's plateau, never as a rank; the tiebreak between equal
clusters is distance, then `(x, y)`.

⛔ **And on ground `Food` will actually work.** `Food::reachable_sources` filters patches on
`is_food_site`, because `assign_labor … forage` is refused *"nobody gathers here"* off a food module
(`plant_rung_site_refusal`, `core_sim/src/bin/server.rs`). `Land` reads ground only through
`cluster_take`, which admits a site on that predicate (`workable_patch_at`), on both its paths —
*better ground* and `alarm`. Rate-eligibility is one accessor pair, not two:
without the site half, *better ground* walked the band onto a high-rate non-site patch that `Food`
then excluded on arrival, and a non-site patch counted as "something better in view" and suppressed
`land_short` from the other direction. The alarm above is the same
correction: it once compared a *stock* to a *rate* (`195.0 < 4.09`) and so could never fire.

⛔ **Misery, not contact, hands people over.** The sim's defection is the wellbeing trickle with the
same-people filter lifted (`advance_population_migration`, `.claude/rules/core_sim/factions.md` →
"Defection is the unhappy trickle with the same-people filter lifted"): a band below
`migration.morale_threshold` sheds people toward a happier band within `migration.base_reach`, a
foreign one only when no band of its own people qualifies, it is tied to that band by a live contact
and its people offer hospitality — and a whole band goes over only when a cross-people move leaves it
below `settle.parent_min_workers`. A well-fed band never loses anyone, so an AI seat that keeps its
bands fed keeps them; one that lets morale collapse beside a thriving rival camp bleeds people to it.
A detached party goes whole under the same test (`advance_party_defection`). *Better ground*
excludes ground a visible foreign band stands on, which also keeps an AI band out of a rival's reach.

### `War` (`specialists/war.rs`, `specialists/targeting.rs`)

`docs/plan_battles.md` -> "The AI's appetite for war"; `docs/plan_ai_opponents.md` §4. Always on (not
in `DISABLEABLE_SPECIALISTS`, like `Dealings`); every intent is `war:raid:<what>:<subject>` (`raise` /
`march` / `attack` / `victory` / `recall`), so the arbiter's `will_raid` gate forbids the lot for a
profile that does not raid. It is built with the profile's `modifiers` (`expansionist`, `fight_odds`)
and the war tuning, and reads only the seat's own `army` section (`UnitState`), `sighted_armies` and
the foreign resident bands in `populations`. The score is `gain` (`0..=1`); the arbiter applies the
plan's priority for War (step 2), so War does not.

**The plan decides whether there is a war.** `Plan::war_goals()` is `None` unless the rules
orchestrator has a trigger in force; with none, `War` starts **nothing new**: no raise, no march, no
attack on an army. Its standing follow-ups are always proposed: **after a win** (`awaiting_victory`)
`unit_victory` with the plan's `after_win` (`raid`, `raze` or `conquer`; with no war goals in force, the
profile's default: `conquer` when `modifiers.expansionist`, else `raid`); **a marching unit whose
`in_supply` is false is recalled**. Both are standing bills.

- **One war at a time.** With any sendable unit away (a Squad with a home band, or a war party;
  status other than `home`, so an `assembling` unit counts as away) it raises and marches nothing new.
- **`Attack { band }`**: raise or march only against that band, and only while it is still a valid
  target from the band considered (else nothing). A lone band (no tribe) with a militia and a
  `warPartyMax` of at least `war_min_warriors_to_raid` raises a `war_party` of `min(army_wanted,
  warPartyMax, militia)` — never the sim-refused count above `warPartyMax`. A home Squad holding at
  least the minimum is `unit_march`ed on the band when the army that fight wants fits its warriors.
  A band in a tribe is levied: a home Squad whose `soldiers_want` is under `army_wanted` is asked for
  it (`unit_resize`) and marched once it fills.
- **`Defend`**: no band is attacked. Sighted armies are attacked (below); a war party is raised for
  one, sized as above (`war_party ... unit=<enemy>`, `target_unit` set), and a tribe's Squad is
  levied to `army_wanted`.
- **A sighted army** may be attacked under either aim (`war:raid:attack:<enemy unit>`, `unit_attack`),
  read off `snapshot.sighted_armies` (the seat's people's sightings: unit, faction, x, y and the size
  range `sizeLow..sizeHigh` — the exact size never reaches a seat, so `size` below is the midpoint,
  `targeting::estimated_size`, the same estimate a player reads). Candidates are sendable units with warriors: one at home, or
  away and supplied (`in_supply`), not in a battle (`battle == 0`) and not `engaged` /
  `awaiting_victory` (an away unit, `assembling` included, is retargeted in place and does not
  restart its assembly). **A unit already chasing an army (`UnitState.target_unit`) keeps it while
  that army is still in the sighted set.** An army qualifies when `size × army_odds <= unit warriors` (`army_odds` is the plan's `WarGoals`
  value — the profile's `fight_odds` under the rules, the model's engagement under the LLM; with
  `engage_armies` false no army is attacked or raised against; a band target keeps `fight_odds`)
  and it stands within `war_reach_tiles` of the unit's own hex (`UnitState.x`/`y`: the party's while
  away, the band's camp at home). `gain = size × army_odds / own warriors × (1 - distance / (reach +
  1))`. One attack a turn (the best unit/army pair); a Squad at home that also has a band to march on
  gets the higher-scoring of the march and the attack. An army at the gates is answered the same way,
  by a home Squad; there is no sally.
- **Scouts do not draw a march off.** A unit away with a `target_band` and not `returning` is never bid at a
  `kind == "scouts"` row (`best_army`): scouts step back from an army at its own pace, so a chase would only lead it off
  its road. A unit at home or on its way home may still be sent at them, and real armies are weighed as before.
- **A headquarters is left alone.** A `kind == "headquarters"` row is never bid at: its size is its own people, not
  the guard on it.
- **Several camps muster.** The attack bid takes every other home unit that would pick the same army, so a
  war can start from two camps at once. When the group stands in two or more different camps each
  `unit_attack` carries `muster=` the tile of the camp nearest the army (`muster_tile`; ties to the lowest
  `(x, y)`) and the units gather before they set off; one unit, or every unit from one camp, carries none.
  A unit with status `mustering` is retargetable like a marching one. The bench seat (`forager`) never
  raids, so the ratchet does not move on this.
- **A target is one shared reading** (`Targeting` in `targeting.rs`, called by `War` and by the rules
  orchestrator so they cannot disagree): a foreign non-expedition band the seat's people has **met**
  (`Targeting::met`, the sim's `dealings::check_destination` rule off the frame: its tile is `Active` in
  the visibility raster, or a `connections` edge of any strength from any own resident band names it)
  with `size > 0` within `war_reach_tiles`, and **weaker**: `army_wanted(size) = max(war_min_warriors_to_raid,
  ceil(size / war_people_per_warrior × fight_odds))` is at most what the own band can field
  (`Targeting::capacity`: a lone band's published `warPartyMax`, or the warriors of a Squad standing on
  it when those are more; **a band in a tribe is levied, never raised from, so only its homed Squad
  counts** — otherwise the plan names an attack from a tribe band whose `warPartyMax` no unit ever
  launches, and `War` stays silent for the rest of the game). `gain = army_wanted / capacity × (1 - distance / (reach + 1))`. Ties: nearer, then
  lower band id.
- **A unit holding a source answers a threat.** `holding` (a unit standing on a source it scattered a crew
  from, `warn-off.md`) is in `STATUSES_RETARGETABLE`, so a weaker army in reach is attacked by it. A march
  or hold at a source names a band in `UnitState.target_band` (of the people whose crew is scattered) and
  is **not a march on that band**: `targeting::marches_on_band` is false when `target_source` is set, and
  `any_unit_away_on` (the planned attack's launch and end), `best_army`'s "on the road to a camp" test
  and the out-of-supply recall's wording all read it that way. The recall reads `... on the march to a
  source: recall`. The army helper `best_army_for` and the Squad and war-party sizing live in
  `targeting.rs` (`Targeting::best_army_for`, `is_ready_squad`, `war_party_size`) because `WarnOff`
  shares them.
- **No claims.** A raise or march moves no worker, row or band, so `Cost::claimed` is empty. The sim
  refuses a march at a people not yet met, so an unmet band is never raised against or marched on; a
  refusal for another reason shows as last turn's `failed` warning.
- The `decisions.jsonl` reason names the target band, its people and its distance, and the party size.
- A rover seat is played under `scripts/run_stack.sh --scenario core_sim/scenarios/war_playtest.json`
  through the file's `rivals` section (`scenarios.md` -> "Scenario section: `rivals`"); the packaged
  launcher never passes `--profile`, so its seats take the first profile (`forager`).
  `tests/war_playtest_scenario.rs` drives the same seat over real sockets.
- Opening values for every lever are playtest levers; the bench seat (`forager`) never raids, so the
  ratchet does not move on war until a threat reaches it.

### `Supply` (`specialists/supply.rs`)

Always-on duty, every proposal `standing` with an empty `Cost`. `supply:fill:<band>` asks the server to fill a
short leaderless band. `supply:level:<to_band>` is the levelling that replaced the retired pooling
(`logistics.md` -> AI): per component of directly linked own bands (union-find over `pooling_links`), target
= component food x band people / component people; receivers by largest per-head deficit, givers only
leaderless bands directly linked to the receiver (nearest link, then lowest id), `floor(min(excess, deficit))`
units of food per `supply_move`, skipped under `supply.level_min_units`. One proposal per receiver carries its moves.

### `Stores` (`specialists/stores.rs`)

Always-on duty, every proposal `standing` with an empty `Cost`, intent `stores:last:<band>`. A chief opens
a stone and a wood order when he takes his post, at Normal, and the deal funds a store ahead of a build
(`work-party.md` -> "A store is crewed for what it draws"): on bench seed 54 a new chief took both
builders off a patch 64% tended to dig, and it was never finished. Each material order of an own band that
is `chiefOwned` and above Low is sent `band_order <f> <b> <kind> set <its target> low`, so a store is dug
with the hands food and builds leave. Food and fodder orders, and an order the chief does not run, are
never touched. Sent only while the frame shows the order above Low, so once per order. A build waiting on
stone or wood cannot progress, takes no hands, and leaves them to the store.

### `Craft` (`specialists/craft.rs`)

The bench runs itself through the engine's per-band auto-craft verbs (`bench_auto <f> <b> on|off`,
`bench_auto_skip <f> <b>`; `render_command_line` renders both and a round-trip test parses them
back). Always on like `Dealings` (`UtilityBrain::build` pushes it after the optional two; not in
`DISABLEABLE_SPECIALISTS`), every proposal `standing` with an empty `Cost`; intents `craft:auto:<band>`
and `craft:skip:<band>`. Per own resident band each turn, off the band's published `bench`:

- **Auto-craft follows the food.** `bench.auto` is switched **off** while the band is short of food
  and **on** while it is fed. Short is the one predicate `Food` and the `FoodShort` alarm use
  (`specialists::food::short_of_food`: `turns_of_food < food.runway_floor_turns`). A toggle matching
  the bench's current state is never sent.
- **A stuck order is skipped.** The engine's `auto_craft_skip` refuses while ANY order is workable
  (`BenchIsWorking`) and when the head is not auto or is the chief's, so the seat asks only when the
  head order is `auto`, not `by_chief`, and **every** order reads `danger` on `BenchOrderState::blocked_severity` (short of an input,
  not workable; a crewless workable order reads `neutral` and a crewed one nothing, and both hold the
  skip). The frame is the last turn's resolution, so a turn's change in stores can still refuse a skip
  the frame allowed. After
  `tuning.craft_skip_after_turns` consecutive turns of that, `bench_auto_skip` is sent and the streak
  restarts. The streak is kept per band **keyed by tick**: a turn extends it only when the previous
  sighting was the tick before, so a rewind or a gap can never read as a continuation.

The hoe estimate's craft demand stays on the board and is declined `auto-craft decides` where the
band's bench has auto-craft on, `no crafter yet` otherwise; nothing else on the board changed.

### `Dealings` (`specialists/dealings.rs`)

`docs/plan_early_diplomacy.md` §1, §4. **The seat answers every dealing addressed to its people, every
turn it is still open**, with `answer_dealing` (`CommandPayload::AnswerDealing`). Silence refuses a
dealing (`offer_wait_turns`, shipped 1), so an AI that did not answer would leave a human's party
standing in its camp and then walking home with its cargo. **The AI never sends an offer, so a
`reply` (the sender's take-it-or-walk-home step) is never addressed to it**; `answer` returns `None` for
a kind it does not know, so silence would be a decline. It is the architecture's own answer to "a new
decision": a specialist proposing, the arbiter disposing — not a branch in the composite. **It is always
on** (`UtilityBrain::build` pushes it after the optional two) and is not in `DISABLEABLE_SPECIALISTS`,
which the ratchet's *never wins* gate walks: a bench with no dealings would fail it. `PassBrain` stays
pass and the scripted brain has no `Dealings`.

**A duty, not a bid.** An answer spends no worker and claims no row, band or move, so each is a
`standing` proposal (`Cost::default()`, the arbiter pays it first and never outscores it by a bid) with a
fixed `ANSWER_SCORE`. The plan lists no priority for it, so `Plan::priority` answers
`UNLISTED_PRIORITY` (1.0) for a specialist the plan funds nothing with — a priority of nothing would
score its every proposal zero in the log. `Food` and `Land` are always listed when on the roster, so
nothing they do moved.

**What it reads, all off its own frame:** `snapshot.dealings` rows with `receiver_faction` = its people
(the rows it sent are the other side's to answer); the receiving band's holdings (`stores[provisions]`
over `FIXED_POINT_SCALE`, `fodder_store`, `material_batches` summed per material id) and runway
(`turns_of_food`); the pack echoes on that band (`carry_per_worker`, `expedition_trade_fodder_carry_weight`, and the materials' `carry_weight`); the offer's `party_workers`; and its own live opinion of the
sender (`snapshot.own_goodwill`, `0` where it holds none). A dealing whose receiving band is not among
its own rows is skipped, not guessed at.

**Worth is the sim's formula.** `sim_runtime::worth` — `Σ load_g × amount_g / (amount_g + held_g)` — on
the AI's own holdings, with the load of a unit of food `1.0` (`FOOD_LOAD_WEIGHT`, the carry currency's
numéraire) and the other two goods' from the echoes. Restating the arithmetic in `sim_ai` was the
alternative; `core_sim::goodwill` and this specialist now call one function.

- **An offer** (stage 1 or 2) is **refused outright when the cargo is not wanted**: the cargo's worth to
  the AI (`sim_runtime::worth` on its own holdings) as a share of the cargo's full load (the same sum
  with nothing held) is under `dealings.want_floor`, or the cargo is empty (gift or offer — the wire
  does not tell them apart, and one rule for unwanted goods is the intent). The reason carries the
  share and the floor: `offer 5: cargo worth 0.012 of load 1.000 (share 0.012 < floor 0.100): refuse`.
  **A gift** (`DealingState.terms == "gift"`: a shipment sent without `offer`, a scout's `give`) that
  clears the floor is **accepted with an empty return** (the reason says it is a gift) — a gift brings
  nothing back, and the sim refuses a return on one. Only an offer (`terms` `"offer"`, or empty) is priced:
  it is **accepted** and the AI names a return: the target load is
  `dealings.return_fairness × trade_factor × worth(cargo)`, where `trade_factor = max(1 + goodwill,
  dealings.hostile_trade_factor)` is the one function every trade answer uses (no opinion makes a trade
  impossible: a lopsided enough deal overcomes bad goodwill, and a gift is unaffected), the return filled from the goods its band holds the most
  **load** of first (surplus by load, not by count, so 30 hay at half weight loses to 20 bone), each good
  taken `min(held, load still owed ÷ weight, party carry still free ÷ weight)` and rounded **down** to a
  hundredth (`AMOUNT_STEPS_PER_UNIT` — an `f32` that crossed the wire must not exceed what the band
  holds once the sim reads it back as fixed-point). The sender is assumed to hold none of what it is
  given back, so the return counts at its full load. **Food is left out while the band's runway is under
  `dealings.food_runway_floor_turns`** (a floor: at the floor food is allowed). Nothing to name is an
  accept with an empty return. The party's carry is `party_workers × carry_per_worker` of **its own**
  band's echo — the sender's pack is the sender's to compute and is not on the AI's frame, so a people
  that has learned `travois` and a people that has not carry the same 12 per worker (travois lifts sleds and baskets, not people), and an over-cap return
  is a refused answer (the sim's own check stands as the authority).
- **A proposal or a counter** (stage 4) is accepted when `worth_received × trade_factor
  >= worth_given`, else refused; accept on a proposal carries no `returned` (the terms are written).
  Legs are the shipper's point of view: the AI is the consignee (it receives `goods_sent`, gives
  `goods_asked`) unless `shipper_band` is its own band (a counter of its own proposal), when they read
  the other way. A leg it cannot cover from its band's holdings is refused rather than answered into a
  failure. **No AI counters or proposes yet.**
- **A treaty proposal** (`kind == "treaty_proposal"`, the full terms asked for) is **accepted iff the
  AI's own live goodwill toward the proposer (`snapshot.own_goodwill`, `0` where it holds none) is at
  least `dealings.treaty_goodwill` AND its word record of the proposer (the same row's `word_total`,
  `0` where none) is at least `dealings.treaty_word`**, else refused. The terms are not weighed — a people that likes you
  enough takes road rights, hospitality and agreed trade as written. The AI never counters a treaty,
  proposes one, sends an envoy or ends one. Unit-tested at both sides of the threshold
  (`a_treaty_proposal_is_accepted_at_the_goodwill_threshold_and_refused_below_it`).
- **A demand to leave a source** (`kind == "demand"`, `docs/plan_warn_off.md` §6). `share` is the **steady** food of this people's rows on the source over the steady food of
  the receiving band's forage and hunt rows (`eaten_realized`, the `realized_yield` less the share it cannot
  eat, which `Food::steady_book` counts income by); never `actual_yield` or `food_income`, which pulse with
  every hunt kill (a wait turn would read the main herd as nothing, a kill turn a poor herd as everything).
  A deposit gives none, `0` with no row. Under
  `dealings.demand_minor_share`: **leave** (`accept`) when the demander is stronger or a friend, else
  refuse. Otherwise a demander that is not stronger is refused; a stronger one is answered with
  **`CounterStay`** for the dealing's `stay_turns` (`warn_off.stay_default_turns` when `0`), paid from the
  surplus as an offer's return is (`size_return`, no food under `food_runway_floor_turns`) for a load of
  `dealings.stay_price_share x the source's steady food per turn x turns`; when the surplus cannot reach
  that load, **leave**. **Stronger** and **friend** are `targeting.rs`'s shared readings
  (`Targeting::their_force`, `is_stronger`, `is_friend`): their visible non-expedition bands'
  `ceil(size / war_people_per_warrior)` plus their armies in sight (not scouts or a headquarters) against
  `Targeting::total_capacity`; a people with nothing in view is never stronger. The share, the price and a stay
  offer's yield are read off the band of ours working the source (`working_band`, the one taking most food
  there), since the dealing may be addressed to another; the surplus stays the addressed band's, which pays.
- **A pay-to-stay offer** (`kind == "stay_offer"`) is judged as the demander: accepted when
  `worth(pay_goods) x trade_factor >= stay_price_share x the source's sustained food per turn x turns`
  (`ground::patch_sustained_food`, `ground::herd_sustained`: the arithmetic a ground `Site` carries; a
  source with no food reading prices at `0` and is accepted). When the frame says this people is the
  payer (`payer_faction`, a counter to its own offer) it accepts only when its surplus covers the pay.
- **Peace** (`kind == "peace"`) is accepted unless the plan's war goal is `Attack` on a band of that people.
- **`reason` carries the numbers**, so `decisions.jsonl` shows what the AI judged: an offer's
  `cargo worth W to us; fairness F -> return load L of T (party cap C, runway Rt >= floor): return …`,
  a proposal's `worth received R x trade factor F (goodwill G) = X >= worth given V: accept`.

Unit-tested beside the rule (`specialists/dealings.rs`), the warn-off answers at and either side of each
threshold (minor share, friend, stronger, the surplus that does and does not cover a price, an unseen
demander, the stay price, a herd and a deposit, a counter to its own offer, peace), and: the return sized from the biggest holding, a
good already held discounting the cargo's worth, surplus by load, a return spilling into the next good,
the food floor (under, at), the carry and holdings bounds, the empty return, the fairness lever, the
accept/refuse threshold at ±goodwill, the cannot-cover refusal, the counter's reversed legs, and that
only dealings addressed to the people are answered. The warn-off chain over real sockets is `core_sim/tests/ai_warn_off_scenario.rs` (a human `demand_leave` an AI people answers by leaving; a raiding AI's demand, the human's refusal, the scatter and `held_sources`; both people work one shared herd, the AI's `demand_want_share` is set to `0` for the run). The whole path over real sockets is
`core_sim/tests/ai_dealings_scenario.rs` ("The scenario…" below).

### `Leaders` (`specialists/leaders.rs`)

**A tribe led by a stand-in is given a leader at once**, with `assign_leader <f> <leader_id>
tribe=<id>`. The choice is the best organiser (`best_organiser`: the most Civic experience,
then in all, then the lowest id, so a Military Leader is left for the army) of the people's
pool and the band leaders of THAT tribe's member bands (`snapshot.leaders`, own people only; a band's
tribe is its `tribe_id`). A band the choice leaves is named `fill=` the best organiser left in the
pool, the sim's own rule for a vacated band post; with an empty pool `fill` is omitted and the sim
raises one. Tribes are ordered in id order, and a pool leader one order takes is not offered to the
next. A settled tribe and the band posts get no order, although a leader's Civic experience widens
the reach of the post they hold ("A leader's reach", `leadership.md`): those posts are never empty, and
the AI does not move sitting leaders to gain from it.

**Then its empty unit posts are filled** (`unit_posts`): each own unit with no leader that stands at
home takes a pool leader with `assign_leader <f> <leader_id> unit=<id>`, highest unit first. A unit
with a headquarters takes the one with the most `army.units`, then `army.rangeHexes`; a soldier unit
the one with the largest `army.help + attacking + defending + hold`; then military experience, total
experience, lowest id. A unit in the field is left alone and `unit_headquarters` is never sent. The
`War` specialist, asking the levy for soldiers, takes a Squad that puts no headquarters past
`hq_units_limit` while another has room (`overloads_headquarters`); it never sends `unit_new`.

It is a duty like `Dealings`: a `standing` proposal (`leaders:assign:<tribe>`, `leaders:unit:<unit>`,
`Cost::default()`),
always on and not in `DISABLEABLE_SPECIALISTS`. Unit-tested beside the rule.

### `WarnOff` (`specialists/warn_off.rs`)

`docs/plan_warn_off.md` §6; what the sim does is `warn-off.md`. Always on after `War` (`UtilityBrain::build`
pushes it last; not in `DISABLEABLE_SPECIALISTS`), empty `Cost`, no worker budget, never `standing`. The
plan lists no priority for it, so it reads `UNLISTED_PRIORITY`. Intents: `warn_off:raid:demand:<source>`,
`warn_off:raid:scatter:<source>`, `warn_off:raid:take:<unit>`, `warn_off:raid:recall:<unit>`
(the `raid` class, so the arbiter's `will_raid` gate covers them, and the specialist proposes none of
them for a people that will not raid) and `warn_off:peace:<faction>` (never gated). `<source>` is `x,y`
or the herd id. It reads `snapshot.warn_off` (`foreign_workings`, `refused_demands`, `leave_promises`,
`stay_contracts`, `held_sources`, `hostilities`), `snapshot.dealings`, its own bands' rows and the army.
A source is **wanted** when another people works it and one of our bands (staffed row, forage or digging
on the hex, hunt on the herd) gets at least `dealings.demand_want_share` of its steady food from it (the same
`eaten_realized` share `Dealings` reads, never one turn's `actual_yield`; a deposit gives none).

0. **A tribe is needed to ask** (#844): with no band in a tribe (`tribe_id != 0`) the seat skips the
   demand and scatters a wanted source it works at once (step 2 allows it with no refusal or
   hostility, unless a friend or under a contract); the reason says it has no tribe.
1. **Demand.** No war goals in the plan, no demand of ours still in `snapshot.dealings`, and
   `demand_rest_turns` since the last one. Skipped: a friend, a people hostile to us, a refusal of ours
   standing on the source, a promise of theirs to us, a stay contract either way, and a people not
   **weaker**: the army wanted against the band aimed at (`Targeting::aimed_band`: the wire's band when
   it is visible and met, else that people's nearest visible, met band; the band `0` case) fits what an
   own band can field within reach (`Targeting::is_weaker_target`, `best_from_own`). The largest share
   goes, ties to the lower source key (tile before herd, then position or id): `demand_leave ... envoy=<dealings.envoy_workers>` from the
   working band (one with the hands for the envoy) to the aimed band.
2. **Scatter.** The same wanted sources while a refused demand of ours stands on one, or we are hostile to
   the people (a stay contract is a promise we keep: skipped); no war goals, no sendable unit away
   (`any_unit_away`), the target still weaker, and `demand_rest_turns` since our last scatter (a first
   scatter after a refusal is at once; the rest also bounds a scatter the sim keeps refusing). The unit:
   the home Squad nearest the source holding the force wanted (`Targeting::is_ready_squad`), sent
   `unit_march ... source=`, else the nearest lone band's war party of that size
   (`Targeting::war_party_size`, the sizing `War` raises with) `war_party ... source=`.
3. **Take, hold, recall.** For each `held_sources` row of ours whose unit is `holding`: the first turn
   (`can_take`, once per `(unit, since_turn)`) `unit_source take band=<our band working it>`. It then
   **keeps holding**. ⛔ Recalling it the same turn lets their crew walk straight back and be scattered
   again, a loop; the sim sends the unit home when its food runs low. It is recalled earlier when none of
   our bands works the source any more, or when the plan has war goals **and** `War` could not send it at
   an army (`Targeting::best_army_for`, shared with `War`: a recall issued beside `War`'s `unit_attack`
   would undo it).
4. **Peace.** For each hostility where they are stronger or we will not raid, with no attack planned on a
   band of theirs, `peace_after_turns` since `last_attack_turn`, no peace dealing of ours pending and
   `peace_after_turns` since our last offer: `propose_peace ... envoy=` from the own band (with the hands for the envoy) nearest to their nearest
   visible, met band.

**The memory is keyed by tick**, as `Craft`'s streak is: the last demand, scatter, peace offer per people
and each told take are stamps a rewind (a stamp after the frame's tick) reads as none. Nothing is sent in a
world with no foreign working, no hold and no hostility, so a seat that never meets another people is
unchanged by the specialist.

### The land reading (`ground.rs`)

**What the discovered ground would feed, and the shape of the band that would feed on it, read
before any rule runs** — a crate-level pure computation, **taken once per own band per tick in
the composite's `observe`** (`ground::read_all` → `GroundReadings`, a `BandGround { reading,
classified }` per band id) and handed to every specialist's `propose` and to the observation
record alike, so what a rule reads and what the log shows are one reading. What consumes it
today: `Food`'s hoe estimate (the shape's climbable patch and its worked patch count, above) and
`Land`'s move-everyone target on a `MoveAll` kind; the kit walk and the split rule do not, so no
food decision moves on it. Two layers. The **site layer** (`Site`): every
discovered site the faction could work — a forage patch that is a gathering site
(`workable_patch_at`), unowned or its own, walkable, under no foreign band, forecast above zero;
or a `huntable` herd under no foreign band — with `sustained_food`
(a patch: `regrowth_at(regrowth_samples, BEST_FLOOR) × provisions_per_biomass`, the same
arithmetic the ledger and `cluster_take_sustained` use; **a herd: the lesser of that line — its
regrowth clamped at zero, the low samples being the Allee decline — and what its best crew likely
brings home off the sim's crew-take curve** cached for the band, `SeatMemory::crew_take`),
`sustained_hands` (a patch: `food::sustained_hands` at the band's `patch_per_worker_yield`; a
herd: the curve's best crew, `CrewTakeCurve::best_crew`, the size taking the most per hunter),
and the farmed pair **at the best committable crop** — `Food::climb_payoff`, the
selection *upgrade the ground* declares with (the patch's `committed_species` plant if it may
climb, else the largest `share` in `composition` whose `can_cultivate` / `can_sow` holds), whose
`FloraShareInfo::cultivate_payoff` is `tended_food` and whose `sow_payoff` is `field_food`
(`0` where `sow_site_refusal` names a reason). ⛔ Not the patch row's `tended_yield` /
`field_yield`: those are **species-blind** — they quote whatever crop the patch is already
committed to, which at the start is nothing, so `tended_yield` read equal to the wild regrowth on
every patch of the first sweep (`FloraShareInfo::cultivate_payoff`'s doc: *"the shipped
per-patch quotes are species-blind: they read whatever the patch is already committed to
(usually nothing)"*). Each payoff is a crew-free patch total, so its take crew is `ceil(yield /
rate)` like the wild one, plus the keeping crew `ceil(*_upkeep_demand /
build_work_per_worker_turn)` bare-handed and, as a second number, hoed at
`build_work_per_worker_turn + HOE_BUILD_WORK_PER_WORKER` (`0.5`, restated in `rules.rs`'s hoe
block from `equipment.json` → `items.hoes`, the **`plain`** tier's `build_work` effect, and pinned
to it by `config_pins`. **The OPENING tier, deliberately** — the hoes' knapped `flint` tier is worth
`0.7`, and pricing a crew at it would quote the brain a rate its faction cannot reach until it has
found a stone deposit); `tended_keepers_hoed` is that hoed keeping crew alone
(`0` where no plant can climb), the number the hoe estimate counts — `tended_hands_hoed` includes
the take crew, who gather and need no hoe. A herd site also carries `kit_needed`
(`herd_kit_id`), `kit_units_held`, and **`unforecast`** — `true` for a herd the sim has not
answered for yet (no curve cached for this band), which stays in the site list at `0` food and
`0` hands so the record says which herds were not forecast; a herd whose curve takes nothing
reads `0`, forecast, and is left out like any site feeding nobody. Since the curve is the
band's own (its wear, its coverage), at tick 1 every bench band — holding `0` of every hunt kit
— is answered a curve of nothing for every herd in reach, so the full reading's wild food at t1
is its patches' (seed 54: `people_fed_wild_stay` 61.8 → 26.8, the patches-only figure, and
`start_kind` `stay` → `short`; the outfit lands after the tick-1 command, the herds are re-asked
at tick 2 under the new key and read their crew take from then on — which is why the bench
captures its `ground.*` measures at tick 2, "The land reading" below). The **hex layer** (`Hex`): every discovered, walkable,
unoccupied hex within some site's reach, with the patches within `work_range` and the herds
within `SeatMemory::hunt_reach` of it — the site layer convolved with the two ranges.
`people_fed = food / (food_need / size)`, what one of the band's people must eat.

**The shape** (`Reading::plan(levers, anchor, bound)`): standing hexes for up to `k_max = 1 +
floor((working_age − founding_parent_min_workers) / founding_min_workers)` bands (the sim's two
split floors off the cohort row; `1` when the band cannot spare a founding crew), chosen from the
candidate hexes within `bound` steps of `anchor`, maximising people fed with each site counted
once — greedy maximum coverage (Nemhauser, Wolsey & Fisher 1978) then a Teitz–Bart (1968)
interchange: (1) the hex with the greatest uncovered value, a candidate within
`food.split_search_tiles` of a hex already chosen weighed up by `1 + land.pooling_weight`, the
anchor tried first and **kept** when within `land.stay_tolerance` of the best, and after the first
band a hex must add a founding crew's people (`founding_min_workers × size / working_age`) to be a
band; (2) each chosen hex swapped against each unchosen candidate while a swap raises the wild food
covered, a kept anchor never swapped out; (3) each band claims the sites it is the first to cover,
its `hands` are their `sustained_hands` clamped to the floors (the first band at least the
parent's, the rest at least the founding floor, none above `working_age`), `people = hands × size
/ working_age`, `people_uncovered = size − Σ people`, the farmed sums take each patch at
`max(tended_food, sustained_food)` / `max(field_food, sustained_food)` with herds as they are,
and **the kits the band would want** are summed per band — `baskets` (Σ `sustained_hands` over
its patch sites) and `hunt_kits` (per `kit_needed`, Σ hunter hands over its herds). Those read
the roster's kit for the herd and never the units held: **at tick 1 every band holds `0` of
every hunt kit**, because the outfit lands after the tick-1 command, so a plan made at tick 1
reasons about the kits the roster offers, not the ones in hand.
`move_target` is the best single hex anywhere discovered when it beats the first planned band by
more than `stay_tolerance` **and** lies beyond `food.split_reach_tiles` of the band's current hex.
Greedy is not monotone in the candidate set: a wider bound can pick one large hex whose leftovers
are each under a founding crew's worth where a narrower one placed two (seed 55 at t1: local 37.2
people, far 34.4).

**The classification** (`Reading::classify` → `StartKind`): the covering at four bounds — `stay`
(the band's own hex, bound 0), `local` (`split_search_tiles`), `far` (`split_reach_tiles`),
`visible` (everything discovered) — and the kind is the first that feeds the whole band on wild
food: `Stay`, `SplitLocal`, `SplitFar`, then `MoveAll` when the far covering names a `move_target`
and the near-ring covering around it feeds everyone, else `Short`. `Classified::shape` is the
covering the kind was read off — `stay` for `Stay`, `local` for `SplitLocal`, `far` for
`SplitFar`, the covering around the target for `MoveAll`, `far` for `Short` — and is what the hoe
estimate reads its patches off. Wild here means the sustained
take of patches **and herds** — a herd counts whether or not the band holds its kit (outfitting is
the next step, not the reading's), and at t1 every bench band holds `0` units of `big_game` and
`trapping` — which is why the patches-only classification is published beside it. **The bench
reads the ground at tick 2**, not tick 1 (`GROUND_CAPTURE_TICK`, `bench/measures.rs`): a herd's
food in the reading is its crew take for *this band*, and at tick 1 every band holds no kit, so
every herd reads nothing and the tick-1 reading describes a bare band, not the start; at tick 2
the outfit has landed and the herds are re-asked under the new key. The observation carries its
`ground` block on every tick; only the capture moves. On the sixty bench seeds at tick 2,
`--map-size standard`, with the herds priced by the band's own crew take, the full reading says
1 `Stay` / 17 `SplitLocal` / 17 `SplitFar` / 0 `MoveAll` / 25 `Short` (seed 54 is the one
`Stay`: its own hex feeds 36.5 of 30 on wild ground, 26.9 from its patches alone) — a herd a
band holds one spear for feeds what that spear brings down, not its regrowth, so a band's own hex
rarely feeds thirty. `MoveAll` reads on no Standard seed: it needs a `move_target`, and the
discovered ground rarely reaches past the far ring at t2; where it does no single hex beats the
first planned band by the tolerance — so a seed whose `visible` covering feeds everyone with no
move target still reads `Short` (seed 18: `visible` 40.0 people, `stay` 28.2, kind `short`).

**Published**: the observation's `ground` block (`GroundRecord`, present only on a seat whose
`BrainLens::ground` carries the profile's levers and whose `readings` hold the band — the utility
brain; `null` on Pass and Scripted) is **the brain's own reading** for the seat's **largest own
band** — the `BandGround` its specialists are handed that tick, never a second computation — its
numbers, `k_max`, the site rows,
`kind`, the four shapes, `move_target` with its distance, `around_target`, and **the same
classification with the herds struck out** (`Reading::patches_only` → `kind_patches`,
`local_patches`, `visible_patches`) — what the ground feeds with no hunt kit at all, beside the
full one. Off the record at tick 2 (`GROUND_CAPTURE_TICK`, above) the bench reads the `ground.people*` measures
(`…_local_patches` / `…_visible_patches` for the patches-only coverings) and the
`ground.start_kind` / `ground.start_kind_patches` labels.

### `SeatMemory` (`view.rs`)

A pure function of the frames received, dropped past a full frame's tick. Per tile, the last tick
it was `Active` (or first known, for ground discovered before the process watched), decayed by the
difficulty's `memory_horizon_turns` (`0` never decays); last turn's chosen intents; the alarms
since the last plan; per band the move target still being walked to **and the intent it was
accepted under** (`land:move:<band>` or `food:settle:<band>` — `move_intent`, what the observation's
`intent_in_force` reads; cleared on arrival) and last turn's `turns_of_food`; per worked row
(`<band>:<kind>:<x>,<y>` or `<band>:<kind>:<fauna_id>`) what it realized per worker, and the
accounting since it was last staffed at its current crew — `crew`, `worked_turns`,
`expected_sum`, `realized_sum`, `window` (`Realized`; "The projection ledger" item 2 above) —
kept when the row is emptied so a dead source is judged on its record; and per `(band, herd)`
the sim's crew-take curve (`crew_takes`, "A herd is forecast by the sim's crew take" above).
**A herd is priced at what this seat has measured it landing, once it has a record**
(`SeatMemory::herd_realization`): the hunt row's `realized_sum / expected_sum` over a completed
window (`worked_turns >= window`: the first-load wait plus the turns one kill takes, as above),
clamped to `0..=1` - a forecast is cut by an unlucky window and never raised by a lucky one - scales
that herd's home likely **wherever the herd is priced**: the stream keep's input, `Source::expected`
/ `marginal`, `outfit_split`, and the move reading (`herd_streams`). With no completed window there
is no record and the forecast stands, so a zero turn before the kill is due is never a rate. A
completed window in which nothing landed (`Some(0.0)`) is a dead row: `Food` already reads it as
dead, and `herd_streams` drops the herd (`Land` passes no dead-row judgement of its own) while the
record is remembered. Why: the sim's forecast runs 1.3-2x ahead of what a shared or drifting herd
lands, and with the stream cap clipping a herd to `need - other rows` an overstated forecast
under-staffs the hunt (seed 18: band 2 staffed 6 hunters where it had 10 and the stock ran out at
t46), while a camp moved toward a herd that lands nothing keeps three hunters on it for 28 turns
(seed 9). A patch keeps its own realized-rate memory (`Food::rate`); its forecast is exact, and the
memory exists for the crew-over-plateau case.

**What to remember is stated by the proposal, not parsed from its commands.** `Proposal.memo:
Option<Memo>` — `Memo::Move { band, target, from }` (any specialist's `move_band`; `from` is the
tile the band stands on as it is accepted) or `Memo::Split { band, target, workers }` — is what
`record_choices(tick, (intent, memo)…)` reads, so the memory never has to know a verb's shape. A
`Move` also records `left_from[band] = (from, tick)` — the tile the band most recently departed,
which *better ground* never proposes walking back to; decayed by the horizon, cleared by
`forget_after`. Constructed with `SeatMemory::new(memory_horizon_turns,
food.split_settle_turns, food.dead_row_turns)`: the settle turns and the patch window are facts
about the seat, so they are passed once at construction and not to every `observe`.

**The split bookkeeping.** An accepted `Memo::Split` is pushed onto `pending_splits[parent]`, a
**list** in acceptance order (one entry today — *split to feed* proposes once per band per turn —
but the arbiter admits several splits of one band in a turn, and the sim founds one child per
order). `observe` keeps the own band ids of the last frame (`known_bands`); an own band **not
among them** standing on the tile of a parent with a pending entry is that parent's next child,
matched to the **earliest** pending entry (the sim founds the children in the order the orders
arrived, and new bands are walked in the frame's ascending-id order), and the entry moves to
`born_by_split[child] = SplitBirth { tick, target }`. ⛔ **A band
never matches its own pending entry**: `forget_after` clears `known_bands` and keeps a pending
entry stamped at or before the rewind, so the next `observe` reads every own band as new — the
parent included, on its own split tile — and without the guard the parent landed in
`born_by_split`. A pending entry
no child has answered within `split_settle_turns` is a refused split: it is dropped, and
`split_refused[parent]` records the parent's `working_age` in that frame — what the sim refused
was a band of that size, and *split to feed* asks again only once the band is larger. The sim's
split floors are on the wire and size the crew; this is the belt behind them, for a refusal the
floors do not explain. That entry
is **kept across the memory horizon** (a refusal is a fact about the sim, not a sighting) and
cleared by `forget_after`. A birth is dropped when the child stands on its target or the memory
horizon passes. `forget_after` drops pending entries and births stamped later than the tick and
clears `known_bands`. `pending_split(band)` (the earliest; `pending_splits(band)` the list) and
`born_by_split(band)` are what *split to feed* / *settle* / *feed while moving* read; the
observation's `born_by_split: Option<TilePos>` is the settle target, which the page shows as
`↳ split, settling to x,y` under the band.

⛔ **A row nobody was useful on is not a measurement.** `per_worker` is an `Option`, and the
denominator is `useful_workers(row)` — `hunt_useful_workers` on a hunt row, `workers` otherwise. A
row whose denominator is zero records **no** per-worker figure and never joins `realized_by_kind`:
`hunt_useful_workers == 0` means the hunt did not happen, not that the herd yields nothing. Folding
it in as a measured `0.0` is what poisoned the whole hunt web above.

**Restated constants.** The visibility raster is fixed-point: `Active` = `Scalar::SCALE` (1.0),
`Discovered` = `SCALE / 2`, `Unexplored` = 0 (`visibility_raster_from_ledger`,
`core_sim/src/snapshot/vision.rs`) — `VISIBILITY_ACTIVE` / `VISIBILITY_DISCOVERED` in `view.rs`.
`geometry.rs` restates `hex_distance_wrapped` (odd-r offset → axial, cube distance, the shortest
wrapped column delta) from `core_sim/src/grid_utils.rs`, because the sim measures `work_range` (the
apron past which a row posts a work party) in that metric.

## The profile file (`data/ai_profiles.json`, `profile.rs`)

Embedded at build time; `deny_unknown_fields` on every struct, `schemars` derives the schema a
unit test validates the shipped file against, and `validate()` refuses an incoherent file (empty or
duplicate stances, a non-positive reserve, `fight_odds` under 1, zero cadence, a share outside
0..1). Five profiles ship (`forager` first, which the launcher takes): `forager` (growth, holds
what it has, never raids), `rover` (growth, expansionist, raids and trades), `warband` (military,
expansionist, raids, will not trade), `garrison` (military, holds what it has, raids), `trader`
(trade, expansionist, never raids). Each key has one consumer:

| Key | Consumer | Effect |
|---|---|---|
| `stances` (`growth` / `military` / `trade` / `faith`, non-empty, no duplicates) | `RulesOrchestrator` | the **primary stances**: the purposes the people holds when nothing presses it; a trigger adds `military` |
| `behaviors.will_raid`, `behaviors.will_trade` | arbiter step 1; `RulesOrchestrator` (`will_raid`) | gate the `raid` / `trade` intent classes; a people that will not raid never plans an attack |
| `modifiers.expansionist` | `Land`, `War`, `RulesOrchestrator` | *room* splits a large band only for an expansionist people; a won fight is `conquer`ed, else `raid`ed; only an expansionist raiding people plans an attack |
| `modifiers.reserve_turns` (`> 0`) | `RulesOrchestrator` → `Food` | the runway target `Food` scores toward under every stance — the goal, where `food.runway_floor_turns` is the alarm — and the reserve *make room for the build* holds while it pauses a row |
| `modifiers.fight_odds` (`>= 1`) | `War`, `RulesOrchestrator` | the strength ratio wanted before an attack: a force is sized to the opposing warriors (or a band's people ÷ `war_people_per_warrior`) times this; low is bold, high is cautious |
| `commitment` | arbiter step 3 | `score *= 1 + commitment` on an intent chosen last turn (no other consumer: the LLM orchestrator no longer has a stance to hold) |
| `food.runway_floor_turns` | `Food` | the `food_short` alarm and *runway* |
| `food.dead_row_turns` | `SeatMemory`, `Food` | the window a patch is judged over; a herd's is its kill cadence (`ceil(body_food / likely)` off the sim's curve) |
| `food.poor_yield_fraction` | `Food` | the share of its forecast a row must realize over its window not to be dead |
| `food.runway_gain_fraction` | `Food` | the per-worker gain *negative income* must buy before it empties a merely lowest row |
| `food.projection_horizon_turns` | `Food` (the ledger) | how far ahead a band's stock is projected, and the longest payoff *upgrade the ground* waits for |
| `food.split_search_tiles` | `Food` | *split to feed*'s **near ring** — how far from a band a site is looked for first (the supply link reach) |
| `food.split_reach_tiles` | `Food` | *split to feed*'s **far ring** — the furthest a site is looked for when the near ring has nothing feasible; validated `≥ split_search_tiles` |
| `food.split_settle_turns` | `SeatMemory`, `Food` | turns a pending split waits for its child; turns after birth a child is exempt from *feed while moving* |
| `food.near_positive_fraction` | `Food` | how far under the net-income goal *spare hands into hunts* still fires |
| `food.survival_floor` | `Food` | the lowest harvest floor *draw down to survive* may set, `0 ≤ f ≤ BEST_FLOOR` (the forager's and the rover's are `0`: survival outranks the peak) |
| `land.known_tiles_floor` | `Land` | *blind*'s floor |
| `land.split_size` | `Land` | *room*'s band size |
| `land.horizon_tiles` | `Land` | how far *blind* counts and *better ground* looks |
| `land.scout_range` | `Land` | how many tiles past its local range *blind* asks a band to see (forager 2, rover 4); the sim staffs the scouts |
| `land.better_ground_gain_fraction` | `Land` | the per-worker gain, as a share of the target's rate, *better ground* must buy before it moves a band |
| `land.stay_tolerance` | the land reading (`ground.rs`) | the band's own hex is kept as the first planned band when within this fraction of the best hex's value, and a `move_target` must beat the first planned band by more than it; `≥ 0`, default `0.1` |
| `land.pooling_weight` | the land reading | a candidate hex within `food.split_search_tiles` of a hex already chosen has its value multiplied by `1 + this`; `≥ 0`, default `0.25` |
| `dealings.return_fairness` | `Dealings` | the share of an offer's worth to this people named back as a return load; shipped **1.0**; finite, `>= 0` |
| `dealings.food_runway_floor_turns` | `Dealings` | a band under this runway names no food in a return; shipped **10**; finite, `>= 0` (distinct from `food.runway_floor_turns`, the alarm) |
| `dealings.want_floor` | `Dealings` (an offer) | the share of a cargo's full load that its worth to this people must reach to be taken at all; under it (or an empty cargo) the offer is refused outright and no return is priced; shipped **0.1**; a fraction in `0..=1`, `0` takes everything |
| `dealings.treaty_goodwill` | `Dealings` (a treaty proposal) | the goodwill needed toward a proposer to accept a treaty, on the `-1..=+1` scale; shipped **0.2**; the answer is accept at or above it, refuse below |
| `dealings.treaty_word` | `Dealings` (a treaty proposal) | the lowest word total toward a proposer a treaty is accepted at, on the `-1..=+1` scale; shipped **-0.2**; a people never dealt with reads 0 and passes |
| `dealings.hostile_trade_factor` | `Dealings` (a trade) | the floor of `trade_factor = max(1 + goodwill, this)`, so even goodwill -1 trades at this share of an even deal; shipped **0.25**; in `(0, 1]` |
| `dealings.demand_minor_share` | `Dealings` (a demand) | the share of the working band's steady food a source gives under which it is minor (left to a stronger demander or a friend, else refused); shipped **0.15**; a fraction in `0..=1` |
| `dealings.stay_price_share` | `Dealings` (a demand, a stay offer) | the share of the source's food over the contract's turns that staying is priced at, paid or asked; shipped **0.25**; a fraction in `0..=1` |
| `dealings.demand_want_share` | `WarnOff` | the share of a band's steady food (`realized_yield`) a source another people also works must give before the people demands it; shipped **0.25**; a fraction in `0..=1` |
| `dealings.demand_rest_turns` | `WarnOff` | turns between two demands, and between two scatters under hostility alone; shipped **10**; `>= 1` |
| `dealings.peace_after_turns` | `WarnOff` | quiet turns of a hostility before an offer of peace, and turns between two offers; shipped **10**; `>= 1` |
| `dealings.envoy_workers` | `WarnOff` | the hands of the envoy a demand or an offer of peace travels with (`envoy=`); shipped **1**; `>= 1`. A standing link is a kept road the whole way between two bands, which the sim demands without an envoy and nearly no pair has, so the seat always sends one, and only from a band with that many working-age hands |
| `supply.level_food_per_head` | `Supply` | whether the seat levels food per head across its linked own bands each turn; shipped **true** |
| `supply.level_min_units` | `Supply` | the smallest levelling move, whole units; shipped **1**; `>= 1` |

| Difficulty key | Consumer | Effect |
|---|---|---|
| `selection_top_k` | arbiter step 4 | 1 = argmax; k = uniform among the top k per pass |
| `goal_cadence_turns` | `RulesOrchestrator` | turns a plan stands |
| `memory_horizon_turns` | `SeatMemory` | a tile seen longer ago is unknown again; 0 = never |

| Tuning key | Consumer | Effect |
|---|---|---|
| `alarm_budget_shift` | `RulesOrchestrator` | worker share moved to an alarming specialist for one cadence |
| `hunt_search_beyond_work_range` | `SeatMemory::hunt_reach` | **the seat's hunting search radius** in hex steps beyond a band's `work_range` (shipped **3**): a herd inside `work_range + this` is one the seat asks crew-take curves for, ranks as a hunt source, prices a hunting kit against, and keeps a hunt row on when the band moves. The seat's own horizon, not a sim rule — the sim has no hunt-only reach (a work party follows its herd anywhere). `SeatMemory::default` reads the shipped value, so a memory built without a profile searches as a seat does |
| `craft_skip_after_turns` | `Craft` | consecutive turns an auto-craft order short of materials may wait at the head of a bench before `bench_auto_skip` is sent (shipped **3**, an opening value; `> 0`) |
| `war_min_warriors_to_raid` | `War`, `RulesOrchestrator` | the fewest soldiers a raid starts from and the floor of every `army_wanted`: a lone band's militia must hold this many to raise a war party, a home Squad this many to be marched (shipped **4**, an opening value) |
| `war_reach_tiles` | `War` | the furthest a target band may stand, in hex steps; the gain falls linearly to zero at it (shipped **8**) |
| `war_people_per_warrior` | `War`, `RulesOrchestrator` | how many of a rival band's people one warrior out-matches: the army a fight with a band wants is `ceil(size / this × fight_odds)` (shipped **5**) |
| `threat_clear_turns` | `RulesOrchestrator` | quiet turns after the last threat observed before the threat trigger clears (shipped **5**, an opening value) |
| `attack_rest_turns` | `RulesOrchestrator` | turns after a planned attack is made or dropped before the rules plan another (shipped **10**, an opening value) |
| `purposes.<stance>.net_income_per_turn`, `purposes.<stance>.ground_rung` | `RulesOrchestrator` → `Food` | the food goals of each stance: the net-income target (`> 0`) and the plant rung *upgrade the ground* climbs toward (`wild` / `tended` / `field`). Shipped growth 1.0 `field`, military 0.25 `tended`, trade 0.5 `tended`, faith 0.5 `tended`. Under Growth the plan uses growth's row, otherwise the largest income and highest rung over the active stances |
| `llm.endpoint`, `llm.model`, `llm.temperature`, `llm.seed`, `llm.num_ctx`, `llm.keep_alive` | `LlmOrchestrator` | the model server and the request's sampling options (shipped `http://localhost:11434`, `qwen3.5:9b`, 0.2, 7, 8192, `30m`) |
| `llm.reply_wait_seconds` | `LlmOrchestrator` | how long one `decide` waits for the model before playing the rules' plan; shipped **20**; validated positive and under `DECIDE_BUDGET` (30 s) |
| `llm.request_timeout_seconds` | `LlmOrchestrator` | how long the worker waits on one HTTP request; shipped **120**; a reply after `reply_wait_seconds` and inside this is adopted late |

`StartProfileOverrides::ai_profile_overrides` and the `late_forager_tribe` block that carried
`scout_bias` / `camp_rotation_period` are deleted: a start profile is per campaign and AI tuning is
per seat (`docs/plan_ai_opponents.md` §7).

## The instruments (`instruments/`)

Three JSON-lines files under `--log-dir`, one record per line, every write flushed so a killed
process leaves the ticks it saw behind. The bench reads the first two and nothing else; the viewer
reads all three.

**`scoreboard.jsonl`** — one `ScoreRow` per **acted** tick, written before `decide` runs, off the
`SeatView` (`plan_ai_driver.md` §8.1). `tick`, `faction`, `population_children/working/elders`
(this faction's `demographics` row), `food_stock` (Σ own bands' `stores[FOOD_CARGO_KEY]`, the wire's
fixed-point divided out by `FIXED_POINT_SCALE`), `food_income`, `food_consumption` (what was
eaten — a record, not what any rule decides on),
`sustainable_yield`, `actual_yield` (Σ own labor rows), `runway_turns` (min `turns_of_food`;
`NOT_FOOD_LIMITED_TURNS` = 999.0 when no band is limited, restated from
`core_sim::snapshot::population`), `idle_workers`, `patches_owned` / `patches_improved`
(`owner == faction`; of those `is_cultivated || is_field`), `herd_biomass_in_view`,
`herds_corralled`, `intensification_knowledge` and `craft_knowledge` (id → progress),
`deaths_by_cause` (cause token → count), `victory_progress` (mode id → progress; the frame is
viewer-scoped, so `victory.modes` is already this seat's), and `commands_failed` — this faction's
feed rows whose label ends `" failed"` (`emit_command_failure`, `core_sim/src/bin/server.rs`: a
command the *sim* refused; the seat gate's refusals are `command.rejected` log lines and never
reach the feed).

⛔ **A `died` event's tick is one behind the frame that first carries it** (`EVENT_TICK_LAG` = 1).
The population systems run on tick T in `TurnStage::Population`, then `advance_tick` and
`capture_snapshot` run in `TurnStage::Snapshot` (`core_sim/src/lib.rs`), in that order — so the row
at frame T counts the `died` rows stamped T − 1: the turn that produced the frame. Counting at T
reads every death as zero. The cause vocabulary (`hunger` / `cold` / `heat` / `age`) and the
`kind` token `died` are restated from `DeathCause::as_str` and `CommandEventKind::as_str`; the
`count=` token is what is summed, so one row burying three people counts three.

**`decisions.jsonl`** — tagged by `kind`: `decision` (`tick`, `specialist`, `intent`, `score_raw`,
`score_final`, `outcome: accepted | rejected` with `rejected_by: <arbiter step>` on a rejection,
`reason`, `commands`, `commands_text`), `plan` (`tick`, `stance` — the active stances joined by `+` —, `since_tick`, `budgets`,
`priorities`, `triggers`, `goals`, `source`, `reason`), `llm` (the model's asks, "The live `LlmOrchestrator`"), `alarm` (`tick`, `specialist`, `alarm`), `ready` (`tick`), `link` (`tick`,
`event: command_reconnect | stream_reopen`), and `demand` (`tick`, `requester`, `band`,
`resource`, `amount`, `state`, `granted`, `reason` — the board's transitions, above), and
`income_search` (`tick`, `band`, `fired`, `ended`, `gate` — below). Only `decision`, `income_search`,
`ready` and `link` are written by the two shipped brains; `plan` and `alarm` are the
orchestrator's (`plan_ai_driver.md` §3) and `demand` the board's.

`commands_text` is the proposal's commands, one line each, in the **text-command grammar**:
`assign_labor 1 7001 forage 3 4 5`, `move_band 1 7001 4 9`, `split_band 1 7001 4`,
`answer_dealing 2 9 accept food 3.06`. The printer is
`sim_runtime::render_command_line`, beside the parser — **the one renderer both sides of the wire
share**: this log and the server's run record (`core_sim/src/record.rs`) write the same line for
the same payload, and a unit test there parses every rendered verb back through
`parse_command_line`. It renders the verbs a player process emits (`assign_labor`, `move_band`,
`split_band`, `set_starting_loadout`, `answer_dealing`, `order … ready`); any other verb falls back to its `Debug`
form, readable and deliberately unparsable. `commands` (the count) is unchanged, so slice 3's
measures are not moved.

**`observations.jsonl`** — one `observation` record per acted tick (`plan_ai_driver.md` §8.4),
written at the same point as the `ScoreRow`, **before** `decide`, off the same view and the brain's
lens: `tick`, `faction`, `radius`, `grid` (`width`, `height`, `wrap_horizontal`), `plan`
(`stance`, `since_tick`, `budgets`, `priorities`, `triggers`, `goals`; `null` for Pass and Scripted), `alarms`
(`specialist`, `alarm`, `since_tick` — the ones pending since that plan), `ledger` (`stock`,
`income`, `consumption`, `runway_turns`, `working_age`, `idle_workers`), `bands` (own resident
bands: `band_id`, `x`, `y`, `size`, `working_age`, `idle_workers`, `turns_of_food`, `food_income`,
`food_consumption`, `work_range`, `hunt_reach`, `is_traveling`, `assignments` [`job`, `target:
{x,y} | {herd_id} | null`, `workers`, `actual_yield`, `sustainable_yield`, `hunt_useful_workers`,
and the readout the client's Forage/Hunt sheets show — `workers_needed`, `wasted_yield`,
`overdraws`, `kit_id` (null on a band-wide role), `floor`, `species` (the commit crop, null for
the tile's pick), `take_species` (empty = the whole basket), `improvement` (the declared build
verb, null when none)], `intent_in_force` —
the intent the memory holds a move target under, `land:move:<band>` or `food:settle:<band>` —
`move_target`, and `born_by_split` — the site a child band was split toward, while it has not
reached it), and `neighborhood`:
every **discovered** tile within `radius` hex steps of any own band, sorted `(y, x)`, with
`terrain` (the `tiles` row's variant name, `null` when the frame carries no row), `food_site`
(`food::is_food_site`), `forage_biomass`, `carrying_capacity`, `per_worker_yield` (the frame's
forecast), `rated_per_worker_yield` (`food::patch_per_worker_yield` for the nearest own band — the
number `Food` and `Land` actually rank on), `owner`, `cultivated`, `field`,
`cultivation_progress`, `field_progress`, `build` (the climb declared on the source —
`destination_rung`, `builders_staffed`, `builders_cap`, `turns_remaining`, `blocked_reason`; null when no
rung is named), `upkeep` (`demand`, `supplied`, `shortfall`, `workers_needed`, `kit_id`; null when
the source demands nothing), `herd` (`id`, `species`, `biomass`, `per_worker_yield`, `huntable`,
`corralled`, `corral_progress`, and its own `build` / `upkeep`; the first herd on the tile),
`last_seen_tick` (`SeatMemory::last_seen`, undecayed) and `nearest_own_band_distance`; and
`ground` — the land reading for the largest own band (`GroundRecord`, "The land reading" above),
`null` on a brain whose lens carries no levers. The
`ledger` also counts the seat's improved ground over the **whole frame** — `patches_owned`,
`patches_cultivated`, `patches_field` — because an owned patch may sit outside the radius. A tile
the seat has never discovered is **absent**, not null — the specialists filter on `is_discovered`
before reading anything, and so does the record. Every one of these is a field the frame carries;
the record derives nothing the client would have to (`labor-ui.md` → "THE ⚠ HAS ONE PRODUCER").

`radius` is `observation_radius(horizon)` = `max(OBSERVATION_RADIUS_FLOOR (3), land.horizon_tiles)`
— wide enough for a band's `work_range` and for everything `Land` looks at.

## The bench (`sim_ai bench`)

`sim_ai bench [--seeds <u64,…>] [--turns <n>] [--map-size tiny|small|standard|large|huge]
--seats <spec> … --out <dir> [--server <path>] [--config <path>] [--compare <other-out-dir>]
[--check <baselines.json>] [--write-baselines <path>] [--scenario <path>]`.
`--seeds` defaults to **`54,18,22,59,50,20,3,37`** (`DEFAULT_SEEDS`; `BASELINE_SEEDS` is the
same list as numbers, and a unit test holds the two to each other): eight Standard starts chosen
off the land reading's `ground.start_kind` at tick 2 in the sixty-seed sweep of this build ("The
land reading", above: 1 `stay` / 17 `split_local` / 17 `split_far` / 0 `move_all` / 25
`short`) — 54 the one `stay`, 22 and 59 `split_local`, 50 and 20 `split_far`, 18, 3 and 37
`short` — so the ratchet measures the rules against every kind of start the reading names, not
only the ground that feeds a band where it stands. (The two before them, `19,40`, were the Tiny
starts with the best ground by `ground.best_cluster_in_horizon`.) `--turns` defaults to
**`60`**
(`DEFAULT_TURNS`): cultivation costs 50 work units and a crew of a few builders takes ~15–25
turns, so a 30-turn run ends inside the investment's dip and the ratchet's end-of-run population
reads the trough. `--server` defaults to `server` beside
the executable; `--config` to the embedded shipped config; seat `0` and a repeated faction are
refused. An operator's `RUST_LOG` is passed through to the
seats (default `info`).

**The seat spec** is `<faction>=<brain>[:<script|profile>][@<difficulty>][~<specialist>]*[+<orchestrator>]`:
the token after `:` is a script for `scripted` and a profile for `utility`; `@` names a difficulty,
each `~` a specialist left off the roster and a trailing `+` the orchestrator (`rules` |
`llm`), all `utility` only. `1=pass`, `2=scripted:orders.txt`, `1=utility:forager`,
`1=utility:rover@hard~land~food`, `1=utility:forager@hard+llm`. `--llm-endpoint`, `--llm-model`
and `--llm-replay <previous out dir>` are passed to the `+llm` seats only.

**`--scenario <path>`** loads a scenario file (`core_sim/scenarios/*.json`) in place of
`new_game` (`UnseatedConnection::load_scenario`, answered by the server's `ScenarioOp` reply; a
refusal fails the seed with the reply), and skips the capacity question: the world, its seed and
its peoples are the file's, so `--seeds` only names the output directories and `--map-size` is
not read. The seats play the factions the file seats; seat 0 is still held until they claim. It
is how a war is benched, since on the menu's worlds the majors start `min_separation` (20) apart
and `war_reach_tiles` is 8, so no Standard seed makes contact in 60 turns: `--scenario
core_sim/scenarios/war_playtest.json --seeds 1 --seats 1=utility:rover@hard` puts a rover 4
hexes from a passive camp.

Per seed, under `<out>/<seed>/`: the scratch `simulation_config.json` (the shipped one with
`map_seed` pinned, and the four port keys rewritten to a probed free base from 46000 up — the same
four-key rewrite as `core_sim::apply_port_base`, restated; **nothing else moves**, the separations
are the shipped profile's archetype `min_separation`s; the seat count rides `new_game` as
`major=<seats>`),
`ports.json`, `server.log`, `saves/`, and one `seat_<f>/` per seat holding its three instruments
and `sim_ai.log`. The server is started with `SIM_CONFIG_PATH` / `SIM_PORTS_FILE` / `SIM_SAVE_DIR`
set and `SIM_PORT_BASE` removed, exactly as `core_sim/tests/query_seat_gate.rs` does. Seats are this
same executable, spawned with `--turns n --log-dir <out>/<seed>/seat_<f>`. The server is killed on
drop, panic or early return included.

**The world is one a player can select** (`plan_ai_driver.md` §8.4): the `earthlike` preset at
one of the New Game menu's sizes — `--map-size`, **default `standard`** (the size the project
standardises on): `MAP_SIZES` in `bench/mod.rs` restates `MapSizes.gd`'s `OPTIONS`
(`clients/godot_thin_client/src/scripts/MapSizes.gd`, the authority) as tiny 56×36, small 66×42,
standard 80×52, large 104×64, huge 128×80, and `the_map_sizes_match_the_clients_registry` parses
the script's `OPTIONS` block and holds the table to it — start profile `late_forager_tribe`, the
shipped separation, seed pinned per run. The size is written to `report.json` (`map_size`, top
level) and nowhere else: the observation already carries the grid's `width`/`height`, and the
scoreboard row has no header. Before `new_game` the harness asks the server `FactionCapacity {
width, profile_id }` on the same unseated connection (`UnseatedConnection::ask`) and fails the run
with `WorldTooSmall` naming the size and both numbers if the `major` archetype's `site_count − 1` is
below the seats requested — the alternative is a clamped roster and a rival waiting forever on `unknown_seat`.
Then `new_game` is sent and synchronised by a `ListSaves` question behind it. A 3-turn seed is
~3.5 s wall on Tiny and ~13 s on Huge (release build; the world generation dominates).

**The New Game recipe** — to open the world a bench seed played, from the client menu: preset
*Earthlike*, size = the run's `--map-size` (*Standard* for the shipped baselines), seed = the
bench seed (one of the eight defaults for the shipped baselines), start
profile *late_forager_tribe*, rivals = the number of `--seats` (2 for the shipped set). The
human holds seat 0 — the seat the bench only *holds* and never plays — and the rivals are seats 1
and 2 in `--seats` order; the AI played seat 1 (`1=utility:forager@hard`), seat 2 was Pass. The
world is the same; what differs is that the menu's game has the human at seat 0 where the bench
auto-submitted it.

⛔ **The bench holds the human seat until every rival has claimed.** The turn gate resolves the
moment every *occupied* seat has submitted, so a rival that claimed and readied before its neighbour
claimed would advance the world alone, and which tick a seat first sees would depend on process
scheduling. So the harness claims seat 0 on a `Link` of its own before spawning the rivals, polls
`server.log` for `seat.claimed … faction=<f>` (ANSI stripped, token-matched so `faction=1` is not
`faction=10`) for each, then drops the link. Nothing is ever sent on it, and it is not a host: turns
resolve on the rivals' `ready` alone (`SeatTurnGate` → `TurnWait::Resolve`).

**Measures** (`bench/measures.rs`, `plan_ai_driver.md` §8.2), a flat map of dotted name → value,
`null` where the log cannot answer yet, written to `<out>/report.json` and printed as a table
(knowledge and victory rows omitted from the table only):

| Layer | Measures |
|---|---|
| whole seat | every `ScoreRow` scalar at the last row; `knowledge.intensification.<id>`, `knowledge.craft.<id>`, `victory.<mode>`; `deaths.<cause>` for **every** cause (0 when none, so two runs always carry the same keys); `hunger_deaths_total` and `commands_failed_total` over the run |
| per specialist (`specialist.<name>.`) | `accepted`, `rejected.<rejected_by>`, `acceptance_rate`, `liveness` (1.0 iff accepted > 0 in **every** window of `LIVENESS_WINDOW_TURNS` = 10 over the run's tick span; the utility seat's test gate is the weaker, seat-level one in "The `income_search` row" below), `intent_churn` (mean distinct accepted intents per window); and `intent.<specialist>:<kind>`, the share of every accepted decision under each intent class |
| orchestrator | `orchestrator.stance_switches_per_100_turns` (a change of the `stance` token between consecutive plans, so it counts trigger shifts: `growth` → `growth+military` and back), `orchestrator.alarm_latency_turns` (mean ticks from an `alarm` to the next `plan` whose budgets differ from the one in force) — `null` on a seat whose brain writes no `plan`/`alarm` records (Pass, Scripted) |
| the LLM orchestrator | `orchestrator.llm.asks`, `.adopted`, `.late`, `.fallbacks`, `.replay_misses`, `.latency_mean_seconds`, `.latency_max_seconds`, `.stance_switches`; `null` on a seat with no `llm` rows; reported, not ratcheted |
| the demand board | `board.posted`, `board.expired`, `board.declined`, `board.fulfilment_rate`, `board.latency_turns`, `board.<requester>.fulfilment_rate` (the board section above); reported, not ratcheted |
| the ground at the start | `ground.sustained_take_at_start` (what the start band's sites give per turn at the Best floor's regrowth from the tile it stands on — `food::cluster_take_sustained`, the cluster dealt with each site capped at its sustained regrowth and its `sustained_hands`), `ground.best_cluster_in_horizon` (the best such reading over the discovered, walkable tiles within `land.horizon_tiles`), `ground.consumption_at_start` (the first row's `food_consumption`); off the **first `observations.jsonl` record** (`GroundObservation` on every band observation), read there and not off the scoreboard row because the reading needs the seat's memory and the profile's horizon; `None` on a seat with no observation log; reported, not ratcheted — the world sets them, and they are what the default seeds are chosen by |
| the land reading at the start | off the **observation at tick 2** (`GROUND_CAPTURE_TICK` — the earliest at or after it carrying a `ground` block; tick 1's herds read a bare band, since the outfit lands after the tick-1 command) (`GroundRecord`, the utility brain's): `ground.people` (the largest band's size), `ground.people_fed_wild_stay` / `_local` / `_far` / `_visible` (the people its wild ground feeds under each covering), `ground.people_fed_tended_local` / `ground.people_fed_field_local` (the near-ring ground farmed), `ground.planned_bands_local`, `ground.move_target_distance` (0 = none), `ground.people_fed_wild_local_patches` / `ground.people_fed_wild_visible_patches` (the herds struck out); and the labels `ground.start_kind` and `ground.start_kind_patches` (`stay` / `split_local` / `split_far` / `move_all` / `short`), carried in `report.json`'s `labels: {seed: {seat: {name: word}}}` and printed as table rows, since a measure is a number; reported, not ratcheted; absent on a seat whose brain carries no levers |
| link | `link.turns_observed` (distinct scoreboard ticks), `link.turns_lost_to_timeout` (observed ticks with no `ready`), `link.reconnects` (`command_reconnect` records; a stream reopen is not one) |

**`--compare`** requires the same seeds, turns, map size and seat **factions** (the brains may
differ — that is what a comparison is for) and writes `this − other` per measure (`null` where
either side is) into the report's `compare` and a delta column, plus `intent_distance_l1` per
seat: Σ |Δ| over the two runs' `intent.*` shares (0 = the same behaviour, 2 = disjoint) — the
number "two profiles that visibly differ" resolves to. **`--check`** loads `{ map_size, runs: {
"<seats joined by a space>": { seeds, turns, seats, measures: {seed: {seat: {measure}}},
tolerance: {measure: abs} } } }`, **refuses first** — one line, no table — when the file's
`map_size` is not the run's (`BaselinesFile::same_map_size`: *"the baselines are for a tiny world
and this run is standard; pass --map-size tiny or write baselines for standard to another file"*;
a Tiny start and a Standard one are different worlds, so there is nothing to tabulate), finds
the entry with this run's exact seeds, turns and seat specs (none is a mismatch naming what the
file holds), and lists every violation then exits 1: a measure in `tolerance` fails **below**
`baseline − tolerance`, except the lower-is-better set (`hunger_deaths_total`, `deaths.*`,
`link.turns_lost_to_timeout`, `link.reconnects`, `commands_failed_total`,
`orchestrator.stance_switches_per_100_turns`) which fails **above** `baseline + tolerance`.
Measures absent from `tolerance`, or `null` on either side, are reported, never checked.
**`--write-baselines`** upserts this run's entry into the file (merging, not replacing; a new
file takes the run's `map_size`, an existing one on another size is refused the same way
`--check` refuses) with
tolerance `BASELINE_TOLERANCE` = 0 on the `RATCHETED_MEASURES` — `population_children`,
`population_working`, `population_elders`, `food_stock`, `hunger_deaths_total`,
`commands_failed_total`, `orchestrator.stance_switches_per_100_turns`.

⛔ **A dead seat is not a bar, and `--check` says so before it compares anything.** A run that
starves to `population_working` 0 records `hunger_deaths_total` 0 and `food_stock` 0 as well — and
under lower-is-better at tolerance 0 those zeros would fail *the fix*: reviving the band produces
deaths where the baseline holds none. So the file carries a first-class `degenerate: [{seed, seat,
note}]` list, `--write-baselines` marks every row it writes whose `population_working` is
`NO_WORKING_POPULATION`, and `--check` runs a liveness precondition first:

- the list and the rows must agree — a dead row nobody marked, or a marked row that is alive, is a
  `degenerate_marker` violation, so the file cannot quietly drift into blessing a corpse;
- a row recorded dead **gates nothing** — its outcome measures are not comparable;
- a row recorded *alive* whose run has no working population is a `seat_alive` violation in its own
  right, which is what still catches a regression into death.

**A specialist that is never once accepted is a violation, not a silence.** For the roster the seat
spec implies (`utility` → `DISABLEABLE_SPECIALISTS` minus its `~` ablations, `scripted` →
`scripted`, `pass` → none), `specialist.<name>.accepted` must reach `MIN_ACCEPTED` (1); an
**absent** key — the shape a specialist that never proposed leaves behind — reads
`NO_DECISIONS_ACCEPTED` and fails the same way. Held against the run alone, not the baseline.
Without it an inert specialist read as a passing check: `Land` proposed **nothing** across 30 turns
of bench seed 23 and `--check` was green.

⛔ **"Ignored" and "correctly declined" are different states, and only the file can tell them
apart.** Seed 23 is now the second kind. Once `better_patch` gained the food-site filter it shares
with `Food::reachable_sources`, no unowned gathering site within `land.horizon_tiles` out-pays the
ground the band already stands on — so `Land` raises `land_short` for all 30 turns and has nothing
legal to propose, and its measures go absent for the *right* reason. No measure carries that
judgement, so the file carries it: a `declined: [{seed, seat, specialist, note}]` list beside
`degenerate`, keyed on all three so an exemption covers exactly one cell. The note is the point —
it must say why the seat is inert, or the next reader "restores" the measures by relaxing the very
filter that stopped the band walking onto ground `assign_labor … forage` refuses.

It self-retires both ways it can rot: a declared specialist that starts winning again is a
`declined_marker` violation (withdraw the line), and a declaration with a blank note is a
`declined_marker` violation **and** exempts nothing, so a note-less row can never suppress the gate.
`a_declined_specialist_is_exempt_on_its_own_row_only` pins the narrowness — the sibling specialist
on the same row and the same specialist on another seed both still fail.

⚠ Unlike `degenerate`, which `as_baselines` **derives** from `population_working`, this list is a
hand-written judgement no regeneration can recompute — so `upsert` carries it across
`--write-baselines` explicitly. Without that, regenerating would delete the exemption and the next
`--check` would go red citing a violation the same command had just erased the explanation for.

⛔ **The gate is "never wins", not `liveness`.** §8.2's bar is *"a specialist whose proposals never
win is not being measured by the ablation, it is being ignored"* — and losing a single window to a
higher-scoring sibling is ordinary arbitration, not being ignored. On seed 11 `Land` wins at ticks 9
and 23 and loses five conflicts to `Food` in between (under the one-order-per-band rule of the
time), so its
`liveness` is 0 while it is plainly alive. Gating on `liveness` would fail that seat and the only
ways to clear it — rescoring `Land`, or splitting a band between specialists — are changing the
brain to move a number. So `liveness` stays **reported** and ratchetable through `tolerance`, and
never gates on its own.

**`sim_ai/bench/baselines.json`** holds one entry, `1=utility:forager@hard 2=pass` on the
bench's default seeds `54, 18, 22, 59, 50, 20, 3, 37` for its default 60 turns
(`BASELINE_SEEDS` / `BASELINE_TURNS` / `BASELINE_SEAT_SETS`; a unit test holds the file to them),
recorded on the **Standard** `earthlike` world — the file's top-level `"map_size": "standard"`
(`BASELINE_MAP_SIZE`, pinned by the same test) — with the outfitting board sizing the loadout
by value, conflicts per claim, free hands landing where they take more (the honest ceiling, no
row-full reading), the pools releasing their spare hands, and *hold the ground* a standing bill
sized by what a keeper supplies, keeping the harvesters, and defaulted on when paying it would
starve the band, and food rotting at the end of its shelf life (#797). At t60, alive / hunger
deaths / `patches_improved` by start kind: 54 (`stay`) 55 / 0 / 1; 18 (`stay`) 52 / 0 / 2; 22
(`stay`) 43 / 0 / 0; 59 (`stay`) 45 / 0 / 1; 20 (`stay`) 40 / 0 / 0; 50 (`split_far`) 43 / 0 / 0;
3 (`short`) 35 / 0 / 1; 37 (`short`) 50 / 0 / 1. `hard` because argmax makes the run the rules' — at `normal` two proposals for one
band in the top two are a seeded coin flip. Seat 2 is Pass, starves on every seed alike, and is
marked `degenerate` on all eight by the writer. `Land` wins on all eight seeds (6 to 15 moves
accepted), so the file's `declined` list is empty.

**Builds join the site's crew (#872) moved the entry.** Every declared build is dealt its own hands
(no queue, no head), so `food`'s upgrade rule declares **one climb at a time** (a second declaration
would split the free hands the first was priced to have). Against the entry it replaced, at t60 working
population by seed 54 / 18 / 22 / 59 / 50 / 20 / 3 / 37 went 26 / 22 / 20 / 26 / 22 / 24 / 9 / 24 to
33 / 25 / 21 / 26 / 25 / 24 / 12 / 26, hunger deaths stayed 0 on every `stay`/`split`/`short` seed
but 3 (15 to 14), and `patches_improved` reads 2 / 0 / 0 / 1 / 0 / 0 / 0 / 1. The sim staffs every
food row's hold crew before a builder, so the climb finishes only because *make room for the build*
pauses a row for it; without that rule `patches_improved` fell to 0 on seeds 22 / 59 / 50 / 37. On
a 20-seed sweep (seeds 1–24 less the bench's 3 / 18 / 20 / 22) the rule moved `patches_improved`
1 → 3 and hunger deaths 121 → 120 at an unchanged working population of 373. Runway holds near 999
turns on seeds 50 and 54, so `Land` (which needs a falling runway) never proposes there: both are `declined`
rows with a note; seed 37's `declined` row was withdrawn because `Land` wins there again.

**Builders rank by priority group, and a crew rounds its keeping once, moved it again.** On the
20-seed paired sweep (seeds 1–20) against the order before it: `food_stock` 39.8 → 49.0 (15 seeds
better, 4 worse), `patches_improved` 0.10 → 0.75 (10 better, none worse), children 14.7 → 15.5,
working 19.0 → 18.9, hunger deaths 0.05 → 0.10 (one death on one seed). The band's own cluster now
feeds it for the whole run on seeds 22, 37 and 59 — `Land` raises no `land_short` and proposes
nothing — so all three joined 20, 50 and 54 as `declined` rows with a note.

**The chief's food keep-up (#860) moved it once more.** `Land` wins one `move_band` on seeds 50
(tick 57) and 59 (tick 43), because the band's runway falls there again, so the `declined` rows for
those two seeds were withdrawn. Asking a stand or patch for its stock above the floor and dealing
the food refill ahead of another order's kitted refill then holds seed 50's runway near 27 turns, so
`Land` proposes nothing there again and seed 50's `declined` row is back; seed 59 stays withdrawn
(`Land` decides there). The file's `declined` rows are seeds 20, 22, 37, 50 and 54. A refused hand command on a chief's row no longer happens: the seat
releases the row first ("A chief's rows", above), so `commands_failed_total` is 0 on all eight seeds.

**Kitting by what lands home, and moving toward herds (#860), moved it again.** The turn-one
outfit deals hands by sustained take at the home rate, a herd is priced at what the band eats of
its stream and at what the seat has measured it landing, and `Land` reads herds when it ranks
ground. `Land` now moves on all eight seeds, so the file's `declined` list is empty. On the
20-seed paired sweep (seeds 1–20) against the build before: working 16.65 → 22.35, hunger deaths
6.95 → 3.00 (11 better, 4 worse), food stock 41.5 → 36.8. Seeds 2, 13 and 18 end worse.

**One band of a people per source (#862) moved it again.** A seat's bands no longer share a patch,
herd or working, so a band crowded out of its own ground no longer takes what a sibling's crew
leaves on the sibling's site. On the eight bench seeds: alive 42.0 → 43.9 a seed (4 better, 3
worse), hunger deaths 3.4 → 2.5. On the 20-seed paired sweep (seeds 1–20) against the build before:
alive 41.65 → 41.45 (8 better, 9 worse), working 22.05 → 21.55, food stock 26.9 → 31.7 (10 better,
7 worse), hunger deaths 2.60 → 4.70 (3 better, 7 worse).

**One carry model and the opening goods allowance (#1074) moved it again.** Every material now
weighs its `materials.json` weight and the opening grant is `carry.opening_goods_per_worker`, so
the grant pre-fill puts about 4–5 more fibre and 2–3 more hide in the opening outfit. That moves
when the bench starts and who hunts, and each seed then takes its own path. On the eight bench
seeds food went 5 better / 3 worse (22, 20, 37 lower). On the 60-seed paired sweep (seeds 1–60)
against the build before: food stock 45.6 → 50.2 (41 better, 19 worse; mean +4.6, 95% about
+0.9 to +8.4), working 22.9 → 23.2 (25 better, 24 worse), hunger deaths 2 → 1 in total. Taking
only the demanded materials instead (no pre-fill) was measured and is worse on all eight seeds:
the bench then never starts the basket order the forage crews rely on.

**Leaders earned by fighting, and `Stores` (#956), moved it again.** Militia battles bank Military points,
so a small band's first chief comes sooner (seed 18 t31, seed 54 t49) and lists stone and wood; with those
points at 0 both seeds match the build before exactly. On the eight bench seeds alive went 372 to 371 and
food 445.4 to 451.4. On the 40-seed paired sweep (seeds 1-40) against the build before: 25 identical, 4
better and 3 worse in people alive, alive 1922 to 1918, food stock 1995.5 to 1992.6, hunger deaths 26 to 28
(seed 9 7 to 3, seed 31 0 to 6). Without `Stores` the same sweep reads 1916, 1976.9 and 29.

⛔ **The start kinds above are what the seeds read NOW, not what they were chosen for.** The
eight were picked to span `stay` / `split_local` / `split_far` / `short`; the sim changes since
(the work party, site crews, spoilage) moved the tick-2 ground reading, and the set now covers
no `split_local` start at all. **Regenerate the entry in the PR that moves it, with the numbers
in the PR body**. The CI job `ai-bench` (`.github/workflows/rust.yml`) runs `--check` with the
shipped seats on every non-draft PR that changes a file Rust can see, and on `main` at each
release and twice a month, release-built on Linux (a draft PR runs it when marked ready); before it existed the
ratchet was on-demand, and a PR that skipped the rewrite left the next one to inherit violations
it did not cause — the entry drifted across #734 to #764, and again at #824.

⛔ **The file must parse back to the f64 it was written from.** The tolerance is 0, so `sim_ai`
takes serde_json with `float_roundtrip`: the default float parse is best-effort and read seed
12's `food_stock` 20.447092056274414 back as …418, failing `--check` on a run that replayed the
baseline decision for decision.

⛔ **Every seed replays.** Two sweeps of seeds 1–60 on one build once diverged on five (1, 9,
26, 31, 42) at tick 2 — the seat forgetting itself on a republished full frame (the turn loop
section above), not the server — and seed 12 once in four runs (5 working / 16 deaths against
17 / 3). With the brain forgetting only on a rewind, two sweeps replay all sixty decision for
decision. The ratchet fails only on a regression, so a non-replaying seed would pass on its
better branch and fail on its worse without a code change — which is why the defaults are the
seeds that replayed in every run before the fix too.

## The run viewer (`sim_ai viewer`, `viewer/`)

`sim_ai viewer <run-dir> [--seed <s>] [--seat <f>] --out <page.html>` — `<run-dir>` is a bench
`--out` (the defaults are the lowest seed directory under it and the lowest `seat_<f>` under that)
**or a launcher run directory** (below). It reads the seat's `scoreboard.jsonl`, `decisions.jsonl`
and `observations.jsonl` and joins them **by tick** into one `RunModel { seed, faction, seat_dir,
turns, specialists }`: a `Turn` per tick any log names, carrying `score` (the `ScoreRow`),
`observation`, `decisions` (every proposal weighed that tick), `plan` (the one adopted **on** that
tick), `alarms` (raised that tick), `ready`, `link_events`, `demands` (the board's records that
tick), and the resolved `plan_in_force` / `alarms_in_force`; `specialists` is every specialist
the decision log names, sorted — the page's
tab set. A part no log wrote is `null` — a missing `observations.jsonl` is an empty one, and the
page is still written; the two measured logs are required. A link event with no tick lands on the
first turn.

⛔ **The plan in force is resolved by the writer, not read off the observation.** The observation is
captured *before* `decide`, so on the first acted tick `observation.plan` is `null` while the `plan`
record for that very tick exists — the orchestrator adopted it during that `decide`. Read naively,
turn 1 said "no orchestrator". `resolve_in_force` walks the turns ascending: the plan in force is
this tick's `plan` record, else the observation's plan, else what was in force on the previous
turn; the alarms follow the same rule (raised this tick, else the observation's pending set, else
the previous turn's). `None` only when the whole run adopted no plan, which is what the page shows
as "no orchestrator".

⛔ **The page is one file that fetches nothing.** The template (`viewer/page.html`, `include_str!`)
holds all CSS and JS inline and takes the model by string replacement of one marker
(`__RUN_MODEL_JSON__`) inside `<script id="run-model" type="application/json">`; the JSON has
`<`, `>` and `&` escaped to `<` … so a reason string holding `</script>` cannot end the
element early. `assert_self_contained` refuses to write a page containing `http://`, `https://` or
`src=` (`EXTERNAL_RESOURCE_MARKERS`) — it is published where every external host is blocked and
must open from a file with no network — and `core_sim/tests/ai_bench.rs` asserts the same on a
real run's page. The SVG is built as markup inside `<svg>` elements rather than through
`createElementNS`, so the page names no namespace URL either.

**The page** (phone-first: one column under 700 px; two from 700 px — map, ledger, work and
scoreboard down the left, orchestrator and decisions down the right; three from 1200 px — map |
ledger, work, scoreboard | orchestrator, decisions; `main` stops widening at `--page-max-width`
(1700 px) and centres, panels `align-items: start`. ⛔ **The map is capped, not scaled to the
column**: `#hexmap` is `width: auto; max-width: 100%; max-height: var(--map-max-height)` —
`min(60vh, 560px)` — centred, `preserveAspectRatio="xMidYMid meet"`, so a wider window shows
more panels rather than a bigger map that pushes them below the fold. The title's seat path is an
ellipsised `.path` span with the full path in its `title`, so it never forces horizontal scroll.
Light/dark by `prefers-color-scheme`; the system font stack): a **turn scrubber** (range input, ◀ ▶ buttons, ← → keys, the current tick)
over four inline-SVG **sparklines** of the run — stock, income vs consumption, runway (the 999
sentinel drawn as a gap), hunger deaths per tick — with the current tick marked; the **local map**,
the observation's neighbourhood as odd-r hexes unwrapped around the first own band, outlined by
`owner` (own / rival / none), with glyphs for cultivated (□) and field (≡), a herd disc sized by
biomass, band markers labelled `b<band_id> ·<size>` with a dashed ring at `work_range`, and a
legend that says never-seen tiles are not drawn, and **every hex a band works this tick** (a tile
target directly, a herd target through the herd's hex) outlined in `--worked` with a badge of the
workers on it — tapping a hex lists its record and then that tick's worked rows on it, each as the
client's readout states it (job, band, crew, useful workers on a hunt, "N would do" when
overstaffed, actual of sustainable per turn, ⚠ overdraws, uncollected yield, kit, floor, take,
commit, declared build), plus the tile's progress meters, build and upkeep; the **ledger** (the
six numbers, then a row per band with its worked rows in that same form and the intent in force);
the **Work** panel under it — per band, workers by every job kind its rows name (so a new role
appears with no template change) and idle of working-age, then the seat's improved ground
(owned / cultivated / fields off the ledger), each source's
declared climb with the builders staffed on it and their cap, and every upkeep row in view (owned patches, herds); the **seat scoreboard** under
that — every `ScoreRow` field for the tick, captioned as the seat's ratchet
numbers and not a tile score; the **orchestrator** panel — the plan in force (stance, since tick,
a row per specialist with budget share, priority and its goals — `net +1.0/turn · runway 12t ·
toward field` for `Food`, `—` for a specialist with none), the alarms in force, and this tick's
re-plan (with its goals) / alarm / link events; and
**decisions** as **tabs**, `All` plus one per entry of `specialists`, each showing that
specialist's accepted proposals then the rejected ones grouped by `rejected_by` (specialist,
intent, reason, raw → final score, `commands_text`), "no proposals" when it has none, and the
tick's `ready` line.

⛔ **Only a food site takes the biomass ramp.** `forage_biomass` is published for every
food-bearing tile, but `assign_labor … forage` is refused off a food module (the same fact that
shapes `Food::reachable_sources`), so painting every tile by biomass made land the band cannot
gather from read as rich as a site. A tile with `food_site` is filled on the `--ramp0 → --ramp1`
ramp (the maximum is taken over food sites only) and carries a small filled dot at its centre
(`--site`); land with a patch row but no site is one neutral `--land`; a tile with no patch row
(water, bare ground) keeps `--nopatch`. The herd disc is unchanged.

**Per-band focus.** Tapping a band's row in the ledger or its marker on the map focuses it: the
marker and its work-range ring take `--focus`, and every decisions tab is filtered to proposals
that name the band — the intent's subject token, or the band token of a command line (the third
token for `assign_labor` / `move_band` / `split_band`; any token for a verb the page does not know).
An "all bands" control clears it. Tab and focus are page state in memory, never in the URL.

## A played game becomes a viewable run (`core_sim/src/record.rs`, `sim_ai import-record`)

The instruments above are a `sim_ai` process's own; the human's client writes none. So the
**server** records what every seat was sent and what every seat said, and `import-record` turns
that into the same three logs — the page is then the same for the AI's seat and the human's, on
the same world.

**The record** is on while `SIM_RECORD_DIR` names a directory (`core_sim::record::RECORD_DIR_ENV`;
the launcher sets it, below). The server logs `record.open record_dir=…` when it opens and, beside
it and again at every world build, `record.view seat=0 run_dir=… command="sim_ai viewer <run dir>
--seat 0 --out <run dir>/seat_0.html"` (`log_record_view` in `bin/server.rs`) — the viewer line for
the human's seat in the server's own log, with the run directory taken as the record's parent. The
program is the generic `sim_ai` because the server cannot know whether the reader has a bundled
binary or runs `cargo run -p sim_ai --release --`; the launcher and `scripts/run_stack.sh` print the
resolved form. It repeats at the world build because a record holds nothing to view before one, and
there is no shutdown hook to log from: the server ends on a signal. Under it:

```text
<record>/run.json                          RunInfo: map_preset_id, width, height, map_seed (as built —
                                           a requested 0 is resolved by then), start_profile_id,
                                           roster, world_epoch; rewritten at every world build
<record>/commands.jsonl                    CommandRecord per line: tick, faction (the seat the sending
                                           connection held; null unseated), connection (the opaque
                                           id, never the token), verb, command
<record>/seat_<f>/frames/<world_epoch>/<frame_seq>.bin
                                           every frame published to seat f, the FlatBuffers envelope
                                           exactly as the socket writes it, without its u32 length,
                                           under the world that published it
```

⛔ **A frame is filed under its world, and an import reads exactly one world.** One `SIM_RECORD_DIR`
covers a whole launcher session, but `SeatPublishState.frame_seq` is fresh per world (a rebuild is a
brand-new `App`) and is dropped when the seat is released — and a session rebuilds routinely, since
`load_game` bumps the epoch exactly as `new_game` does and `new_game` is re-armed after a theme
change. Flat filenames therefore had world 2's `1.bin, 2.bin, …` overwrite world 1's file for file,
and `import-record` replayed the splice as one run without a word, because both chains base off the
same origin. The epoch directory keeps them apart; `frame_files` takes the **latest** epoch present —
the world the per-build `run.json` describes — and `warn!`s on stderr naming the earlier ones it
passed over. A rival's disconnect/reclaim mid-world stays within its own epoch and chains as before.

`run.json` is written from `retain_claimed_seats` — the `seats.roster` moment. A command line is
written from `dispatch_connection_command`, **beside `log_dispatched_command` and under its
exclusion policy** (`is_replayable`): the record holds the timeline and never a query, a claim, a
save, a rollback or a resync. The line is `render_command_line` on the wire payload, rendered by
the reader thread (`WireLine`, the third element of `CommandDelivery`) only while a recorder is
open; the server's own senders carry none and are not recorded. The tick is `SimulationTick` at
dispatch: the seat's `order … ready` for turn T is stamped T, and so are the orders it sent that
turn.

⛔ **Frames are recorded at three sites, because the publisher is not the only sender.** The
publisher's sink is wrapped (`RecordingSink`: the socket first, then the record); and the two
frames the command loop delivers itself — a resync's full frame (`handle_resync`) and a rollback's
(`handle_rollback`) — go through `deliver_frame`, which records too. A rival's chain **starts** on
a resync frame (it claims, then asks), and that frame is minted on its own fresh `frame_seq` that
every following delta bases on; a record without it would apply nothing.

⛔ **Nothing on the turn path waits for the disk.** `RunRecorder` owns one `run-recorder` thread
behind an unbounded channel; the publisher thread and the command loop enqueue and return. A write
that fails is a `warn!` (`record.frame.failed` / `record.command.failed` / `record.run.failed`)
and the job is dropped. The writer names a frame by decoding only its header
(`sim_runtime::decode_frame_header`), never the world.

**`sim_ai import-record <record-dir> --seat <f> --out <log-dir>`** reads
`seat_<f>/frames/<latest world_epoch>/*.bin` in `frame_seq` order through the same
`decode_frame_flatbuffer` + `apply_delta` chain a live seat uses (a delta before a full frame, or
off a broken chain, is dropped with a warning and the replay resumes at the next full frame), and for each tick writes the `ScoreRow` and `Observation` a
`sim_ai` process would have written off that view with **no brain lens** — `plan` and `alarms`
null, radius `OBSERVATION_RADIUS_FLOOR`. Every `commands.jsonl` line of that seat becomes one
accepted `Decision`: specialist `human`, intent `human:<verb>`, both scores 1.0, `commands_text`
the recorded line; an `order` line becomes the tick's `ReadyRecord` and no decision. The record's
layout constants and the two record types are restated in `import_record.rs` (`core_sim` is the
authority; this crate cannot link it).

⛔ **A tick's state is its LAST frame.** A mid-tick recapture carries the same tick as the turn
frame before it, so a tick can have several frames; the importer captures a tick's row the moment a
frame of another tick arrives — after the last of them — and once more at the end. That is the
world with the tick's own orders applied, so the human's ledger at tick T shows the rows T's
commands set. A live `sim_ai` observes the **first** frame of a tick, before its own commands: the
two pages differ by exactly the seat's own orders on that tick.

**The viewer accepts a launcher run directory.** `<data_dir>/runs/<run_id>` (`launcher.md`) holds
`seat_<f>/` for every rival the launcher spawned with `--log-dir`, and `record/`. `locate_seat`
treats a directory holding `record/` or `seat_<f>/` directly as the seed directory itself: a seat
with logs is read; a seat the record has frames for and no logs — the human's — is imported into
`seat_<f>/` on the fly; with no `--seat` the lowest seat, logged or recorded, is the default; the
page is labelled `<run_id> (seed <map_seed>)` off `run.json`.

**The recipe — play, quit, then paste.** Launch the packaged game, play some turns against a
rival, quit. The launcher's log (stderr) holds `run directory: <path>` and, under "open this run
with:", **one complete command per seat** — the human's at start, each rival's the moment the
supervisor started it, and all of them again at exit (`launcher.md` → the run directory):

```text
<sim_ai> viewer <run dir> --seat 0 --out <run dir>/seat_0.html    # your seat, imported from the record
<sim_ai> viewer <run dir> --seat 1 --out <run dir>/seat_1.html    # the rival's, from its own logs
```

`<sim_ai>` is the packaged binary the launcher itself spawned rivals with and `<run dir>` is
absolute, so a line pastes as printed. `--seat 0` is the human (`HUMAN_FACTION_ID`); the rivals are
the roster's other ids. The record of the last `KEPT_RUNS` sessions is kept.

## The LLM orchestrator probe (`orchestrator/llm.rs`, `llm_digest.rs`, `scripts/llm_orchestrator_probe.py`)

A feasibility harness for `plan_ai_opponents.md` §5's goal-layer LLM, and the pieces the live
orchestrator ("The live `LlmOrchestrator`", below) reuses: the reply type, the schema, the prompt,
the digest. The probe tools themselves (`llm-digest`, `llm-check`, the Python runner) are on no
decision path.

- **The reply type** is `LlmPlan { attack_band, army_wanted, after_win, engage, goals, reason }` (`deny_unknown_fields`):
  - `attack_band` is a band id from the digest's `Targets` list, or `0` (`NO_ATTACK`) for no
    attack;
  - `army_wanted` is the warriors the people wants under arms for what it intends (an attack, a
    defence, or both), `0` for none;
  - `after_win` is `raid` (take goods and captives), `raze` (raid, then burn stores and wreck fields
    and herds) or `conquer` (take the camp and its people as your own); `withdraw` is not offered;
  - `engage` is `hold` (attack no army), `cautious` (attack an army only at the profile's
    `fight_odds`) or `bold` (at an even fight, `MIN_FIGHT_ODDS` = 1.0). It becomes
    `WarGoals { engage_armies, army_odds }` (`Engage::odds`); no infinity reaches a record;
  - `goals` is `LlmFoodGoals { net_income_per_turn, runway_turns, ground_rung }`;
  - `reason` is one short sentence.

  The model is the people's goal layer and decides only what is judgement: whether to attack and
  whom, how large an army, and the food goals that serve its purposes. **The reply has no stance,
  no worker budget and no priority**: the stances and the threat trigger are the rules' facts, the
  budgets are the rules' equal shares, and the priorities are the rules' fixed ones (Food and Land
  1, War 1 while Military is active) — a model-set priority would only fight War's 0/1. There is
  no per-band split-or-hold choice either: the probe found a 9B model's splits followed
  personality, not the situation, so split-or-hold stays with the rules.
  `llm_plan_schema_text()` is the JSON schema handed to the model as Ollama's `format`. It is
  inlined (no `$ref`) and keeps the field order, `attack_band` first and `reason` last, so a
  constrained decoder writes the numbers before the justification. That order is why `schemars`
  carries `preserve_order`. `llm_plan_schema()` sorts the keys and is test-only.
- **The ranges are named constants** (`INCOME_GOAL_*`, `RUNWAY_GOAL_*`, `REASON_MAX_CHARS`). The
  `#[schemars(range)]` literals are pinned to them by a test. `LlmPlan::violations` lists every
  value out of range. `attack_band` and `army_wanted` have no schema range: the orchestrator
  validates them against the frame ("The live `LlmOrchestrator`", below).
- **The digest** (`digest`, taking a `MilitaryState` from `RulesOrchestrator::military_state`) is
  the one-page report the model reads. The `BANDS` block is context for the model, not something
  it answers. It contains:
  - the profile as prose (`personality_prose`, generated from the keys, never written per
    profile): each primary stance's purpose and what food is to it (the wording is
    `plan_ai_opponents.md` §4's table), whether the people is expansionist and what that means,
    its reserve in turns, how many times stronger than an enemy it wants to be before it fights
    (`fight_odds`), whether it will raid and trade, and its alarm floor;
  - `STANCES IN FORCE`: the stances, then each trigger in force as `Plan.triggers` words it, or
    *"No trigger holds: the people is at its primary stance(s)"*;
  - `MILITARY`: **Threats** (each foreign army in sight within reach, via
    `triggers::sighted_threats`, plus an own camp under attack), **Targets** (each band
    `Targeting::candidates` offers: id, faction, people, distance from the nearest own band, the
    warriors a fight wants, and whether one of the people's bands can raise that; *"This people does
    not raid"* and no list when `will_raid` is false; the total the bands can field),
    **Your force** (per own band its militia and `warPartyMax`, and every own unit away with kind,
    warriors, status and target), the **planned attack in force** (or none) and the **rest timer**
    while it runs;
  - the food book (from `food_need`, not `food_consumption`; its income is `food::steady_income`,
    the rows' steady take, never `food_income`, which a hunt lands in lumps), and each band's
    `income … vs need …` line reads the same way;
  - a `BANDS` block for each resident band (`band_reports`). It gives the band's book, then
    `Ground here` (the sustained take of the food sites in reach, from `cluster_take_sustained`,
    patches only), then `Split`. The `Split` line is the option `Food::split_option` finds, or
    the `NoSplit` reason in words. A possible split adds a line for **the band that stays**: its
    net income and when its food runs out (or its runway at the horizon's end), without the split
    and with it;
  - people, land and knowledge;
  - the alarms since the last plan;
  - the plan in force, as `PlanShown` says: `Whole(plan, reason)` (also its war goals),
    `Stance { stances, since }` (*"Stances in force: growth and military, held since turn 12. The
    rest of the plan is not shown …"*), or `Nothing` (`NO_PLAN_YET`, *"Not shown: choose the plan
    this situation calls for."*).
  - **`SYSTEM_PROMPT`** says the model is the people's goal layer: it judges whether to attack and
    on whom, how large an army to keep, and the food goals; food is the goal only for a growth
    people, otherwise enough to feed the people and the army with the reserve in hand; a threat is
    defended against whatever it says.
- **`Food::split_option`** is *split to feed*'s site search without its need gate. It returns a
  `SplitOption { target, distance, crew, far, child_net_per_turn, child_trough, parent_before,
  parent_after, horizon }` or a `NoSplit`
  (`BelowFoundingFloors`, `SplitPending`, `RefusedAtThisSize`, `WalkingChild`,
  `NoFeasibleSite`). The rule itself calls `split_gates`, then its need gate, then `split_site`,
  so the extraction changed nothing; the bench `--check` passed unchanged. `parent_before` /
  `parent_after` are `ParentOutlook { net_per_turn, runs_out_at, runway_at_end }`, the band's
  book projected with no change and with `split_parent_change`, the change the rule itself
  scores (the rows the crew leaves lost, its mouths gone). A model shown only the child's side
  read a split as expansion and never as relief: the forager held on every band, including the
  28 its rules split to feed. The option answers
  "could this band split, and where", not "would the rule fire". A fed band can therefore have
  an option the rule never takes.
- **`fallback_plan(rules, profile, tick, alarms)`** is what `RulesOrchestrator` would adopt:
  `standing_plan`, the base plan with the latest alarm's budget shift, over the stances the
  frame `rules` has `sense`d calls for. A model's plan can be compared to it.
- **`sim_ai llm-digest --record <SIM_RECORD_DIR> --seat <f> [--profiles a,b] [--ticks auto|N,…]
  --out <dir>`** replays a recorded seat through `import_record::replay_record` and writes
  `digests/t<tick>_<profile>.txt`, `schema.json`, `system_prompt.txt` and `index.json` (each
  digest with its fallback plan and alarms). The military picture is read off that one frame: a
  threat in it shows, but no attack is ever in force (the model's judgement, or the played seat's
  history, neither of which a single frame holds).
  - Each listed profile reads the same frames, so the profiles are compared on one situation.
  - `auto` picks ticks 2, the middle tick, the last tick, and the first tick from 3 on where
    any profile's `food_short` alarm fires. That alarm is `Food::alarm`, the specialist's own
    rule.
  - `land_short` is not derived offline.
  - **The view is each tick's first frame** (`TickPoint::First`), the frame a live seat acts on.
    `import` reads `TickPoint::Last`, the world after the tick's commands. Read at the last
    frame, a rule's split at T showed the band already smaller and "not possible".
  - **The offline memory** is one `SeatMemory` per profile, built as `UtilityBrain` builds it
    and fed `observe` plus `refresh_crew_takes` with the `Unasked` oracle each tick. Herds
    therefore have no crew-take curve and are not food sources, so the food figures cover
    patches only. The memory never learns the seat's accepted intents, so it holds no pending
    split. On the tick after a band's split, the offline option names the first site again,
    where the live rule had moved on to a second one.
  - `--ticks split --seat-log <seat log dir> --played-profile <id>` picks every tick at which the
    played seat's rules split a band (accepted `food:split:<band>` / `land:split:<band>` in its
    `decisions.jsonl`). It adds up to `SPLIT_HOLD_SAMPLE` evenly spread ticks where a band had a
    split option and the rules held. Each `index.json` entry carries `bands: [{band,
    split_possible, rules}]`, with `rules` filled for the played profile only.
  - `--no-current-plan` writes each report with `NO_PLAN_YET` as its plan section. A model shown
    the fallback plan, under a prompt that asks it to keep the plan stable, copies that plan, so
    the plan it would choose on its own is read from a report with none in force. The live
    orchestrator always asks this way.
- **`sim_ai llm-check <file>`** parses one model reply through the Rust type. It prints `{parsed,
  error, violations, plan}` and always exits 0, so the runner does not re-implement the parse.
- **`sim_ai help-digest --record <SIM_RECORD_DIR> --seat <f> [--ticks auto|N,…] --out <dir>`**
  (`help_digest.rs`) is experiment tooling for the in-game help-bot probe (#1107, phase 2) and is
  on no decision path. It replays the seat like `llm-digest` (each tick's first frame) and writes
  `digests/t<tick>.txt` plus `index.json` (`[{tick, file, bands}]`). The report is what the
  **player** sees about their own people, in the game's words — a FACTION block (turn, bands /
  tribes / cities, Pull to settle, Mobility, peoples in view, treaties, sighted armies, deaths by
  cause) and one BAND block per own band (people, food stock / income / need / net / runway,
  spoilage, work crews with crew-now-of-max and take, builds with progress, herds and predators
  within reach, leader, morale, weapons short). Every figure is a snapshot field read the way the
  client's band panel reads it; a line whose field is absent is left out, and **no quantity is
  computed that the snapshot does not hold**. `auto` is every 5th tick from tick 2 plus the last.
  It reuses `llm_digest`'s tick parser and `orchestrator/llm.rs`'s number formatters.
  - **The food figures are the client's, not the cohort's.** Income is the sum of the forage and
    hunt crews' `realized_yield` (the steady average the band's Food row and breakdown sum, not
    `food_income`, which is this turn's take); net is income minus need, rot, miscount and food
    left behind (`DetailFormat.band_net_food`); the runway is `turns_of_food`, worded as the
    client's `food_turns_text`. That runway walks the per-source arrival schedules, which the net
    does not carry, so a runway can run longer or shorter than the net alone implies.
  - **Player words.** Rung and build names come from the frame's own `ladder_rungs` roster
    (label, with the verb: "Tended patch (Cultivate)"). The work-row words ("Foraging",
    "Hunting", the deposit's material for an extract row) are a small table in `help_digest.rs`,
    because the client holds them only in GDScript (`hud_hex_card_vocab.gd` `JOB_VERBS`). People
    and animals print as whole numbers.
  - **"Needs you:" per band restates CLIENT logic for this experiment tool.** It lists what the
    turn orb would list for the band (`AttentionController.build_band_attention`, wording from
    `hud_attention_vocab.gd`). Rows the sim publishes print its sentence verbatim: the chief's
    offer (`chief_proposals[].text`, riding the idle-workers row, or the falling-food /
    low-yield / spoiling row when no hand is idle) and the land warning (the orb's two lines
    composed from the sim's `feedable` / `mouths`). Rows the client derives are mirrored rule for
    rule: starving (`BandFoodStatus.is_critical` runway under 5 turns, or a meal missed), losing
    population (smaller than the previous tick; reason as `_decline_reason`, less its battle and
    lethal-temperature branches, which read client-only state, with the plain "terrain" /
    "climate" labels) and idle workers (the published `idle_workers`, not the client's
    pending- and muster-netted `people_idle`). The thresholds are named consts citing the
    GDScript const they copy (`band_status_config.json` defaults); the GDScript is the authority,
    so a change there must be copied here. **Not mirrored** (client-only state or cross-band):
    starving pen, under-kept rung and herd, herd thinning, awaiting orders, tribe proposals, city
    join, and the event-fed rows (crew hand-off, gathering, leader emerged, knowledge, dealings,
    forks).
  - **Herds "near"** are those within the band's `work_range`; predators within the larger of
    `work_range` and `watched_radius`. Wild / tamed / penned is the herd's `animal:pastoral` /
    `animal:pen` rung quote.
  - **A single-faction scenario cannot be benched** (the bench holds seat 0 and refuses to play
    it, and a held seat records only its first frames). To record one, start the server with
    `SIM_RECORD_DIR`, `cargo xtask command --port <base+1> load_scenario <file>`, then run
    `sim_ai --faction 0 --brain utility --profile <p> --turns N` against its ports.
- **The runner** is `scripts/llm_orchestrator_probe.py`. It needs only the Python standard
  library and an Ollama on `localhost:11434`. It is called as `--dir <llm-digest out>…
  --models a,b`, where `--dir` repeats and each directory is a situation. For every model ×
  digest it sends `/api/chat` with `stream: false`, temperature 0.2, a fixed seed and `think`
  from `--think` (default `false`). It writes `runs/<stamp>/results.jsonl`, `table.md` (plans
  side by side, with the rules' fallback and each band's choice beside the rules') and `summary.md`. The
  summary gives parse rate, range violations, latency against `DECIDE_BUDGET` and profile
  divergence. Where the reports carry bands, it adds splits chosen per split option by profile,
  agreement with the rules, and splits chosen where none was possible.
  - Models run one at a time and each is unloaded after its batch.
  - A seed's frames come from `SIM_RECORD_DIR=<dir> sim_ai bench --seeds <one seed> …`. Use one
    record directory per seed, because each bench seed is a new server whose world epoch starts
    again.

## The live `LlmOrchestrator` (`orchestrator/llm_live.rs`)

`--orchestrator llm` swaps `RulesOrchestrator` for a local model behind the same `Orchestrator`
trait (`plan_ai_driver.md` §3, §9; `plan_ai_opponents.md` §4, §5). The model is the people's goal
layer; it wraps a `RulesOrchestrator` (built `with_model_attacks`), which keeps the facts: the
**primary stances**, the **threat trigger** (`sense`, as under `rules`), the worker budgets and
priorities, the alarm shift, the fallback plan, and `outfit` — **outfit is always delegated
unchanged**; the model never sees a loadout.

- **What is the model's, what is the rules'.** The **planned attack is the model's intention**:
  under `llm` the rules never plan one (`with_model_attacks` turns the `may_plan` branch of
  `AttackState::step` off), but its lifecycle — launched, made, dropped, the rest timer — is still
  the rules' `AttackState`. **Active stances** are the primary stances plus `Military` while the
  threat holds or the model's planned attack holds, so the people returns home when the trigger
  clears. **War goals** are built as the rules build them (Attack if a planned attack holds, else
  Defend if the threat holds, else none) with the model's `army_wanted`. **Food goals** start
  from the rules' purposes for the stances in force and are replaced by the model's `goals` after
  clamping. **Budgets** are the rules' equal shares; the alarm shift is as under `rules`.
- **When it asks.** (a) No plan yet — the first tick, and the first after `forget_after`; (b)
  `tick − last_ask_tick ≥ goal_cadence_turns`; (c) a **rising edge**: an alarm kind in this
  tick's alarms that the previous `plan` call did not carry, or **the threat trigger newly
  holding**. Never on a persistent alarm — the bench raises 13–62 alarm records per 60-turn seed.
  On a tick with alarms and no ask the plan in force is re-answered from its *unshifted* base with
  `RulesOrchestrator`'s alarm shift (`shift_for_alarms`, source `llm_alarm`), so
  `orchestrator.alarm_latency_turns` reads as it does for the rules orchestrator. **A trigger that
  starts or clears between asks** (an attack made or dropped, a threat gone quiet) re-plans the
  plan in force with the model's held choices over the new stances and war goals
  (`replanned_for_triggers`, no ask, the plan's source unchanged); a fallback plan holds no model
  choice, so its re-plan is the rules' own. With no alarm, no ask and no trigger shift nothing
  changes.
- **What it shows.** The digest of the band's frame with `band_reports` and the military picture
  (`military_state`), and of the plan in force **only the stances in force and the turn they were
  taken up** (`PlanShown::Stance`; the first ask, `Nothing`). Shown the whole plan, every model in
  the probe copied it, so the plan's numbers are never shown.
- **How it asks.** One worker thread per orchestrator, spawned on the first ask, fed an `Ask {
  id, tick, system, user }` over an mpsc channel and answering `Reply { id, tick, raw, latency }`.
  The request is `POST {endpoint}/api/chat` with `model`, the system prompt and the digest as
  messages, `format` the schema value, `stream: false`, `think: false`, `keep_alive` and
  `options { temperature, seed, num_ctx }`; `message.content` is the raw plan. The client is
  `ureq` 3 (`default-features = false, features = ["json"]` — plain http to localhost, no TLS
  backend; the proxy environment is ignored). `plan` sends the ask and waits
  `tuning.llm.reply_wait_seconds`, which the profile validator holds under `DECIDE_BUDGET` (now
  in `profile.rs`, `main.rs` imports it).
- **A reply in time** is evaluated and adopted (`llm`, record outcome `adopted`). **No reply in
  time** adopts the rules' plan (`llm_fallback`, reason naming the timeout, outcome `fallback`) and
  the ask stays pending. On every later `plan` the worker's channel is drained: a reply for the
  pending ask is evaluated and adopted then (outcome `late`, `adopted_tick` the tick it landed); a
  reply for an ask a newer one superseded is recorded (`superseded`) and dropped. A reply that
  parses badly, or an HTTP failure, adopts the fallback at the ask tick; the same failure on a
  late reply changes nothing.
- **Evaluating a reply** (`LlmOrchestrator::evaluate`, shared by every source). The reply is
  parsed (a parse failure touches nothing), then `RulesOrchestrator::choose_attack` validates the
  model's `attack_band` against the frame, then `choice_from_reply` clamps the rest, then
  `plan_with` writes the plan over the rules' (`ModelChoice { army_wanted, after_win, engage, food }`). Every change
  of the model's word is a line in `clamped` on the `llm` row:
  - `attack_band` is `0` when the profile has `will_raid == false`, when the band is not in
    `Targeting::candidates` (foreign, met, in reach, with people), or when no own band can raise
    the army a fight with it wants (`best_from_own` finds nothing — the rules would drop the attack
    the next turn). That clamp is recorded but is not the model's own `0`: **an attack in force is
    left untouched by it** (no drop, no rest timer);
  - a **new** attack while the rest timer runs is `0`;
  - **keep the first**: while a unit is away on the attack in force (or it has been launched), a
    different `attack_band` — including `0` — changes nothing. With no unit away, a different band
    switches the attack and the model's own `0` drops it (starting the rest timer);
  - `army_wanted` is clamped to `Σ Targeting::capacity` over the own bands; the plan's war army is
    then the model's, except that it is **never under `war_min_warriors_to_raid`** (a war's floor,
    attack or defence), **never under the planned attack's own `army_wanted`** (a smaller party is
    rejected by the target reading, nothing would be raised and the attack would stall) and, when the threat holds and the model said `0`, it is the rules' defend
    size — the model cannot talk the people out of defending itself;
  - the goals are clamped to `INCOME_GOAL_*` / `RUNWAY_GOAL_*` and the reason cut to
    `REASON_MAX_CHARS`; the reason is prefixed `"llm: "`. The alarm shift is applied after, to
    whatever plan is adopted.
- **A fallback** (no reply in time, a bad parse, an HTTP failure, a replay miss) adopts the rules'
  plan over the stances the rules compute and **the planned attack already in force**; the model's
  army and food choices are dropped until the next reply, but **the last adopted `after_win` and
  `engage` are kept** (`ModelChoice::style_only`; with none adopted, the rules' own).
- **The records.** `decisions.jsonl` `kind: llm` (`LlmRecord`): `tick` (the ask's), `adopted_tick`,
  `model`, `outcome` (`adopted` | `late` | `fallback` | `superseded` | `replay_miss`),
  `latency_seconds`, `error` (`timeout:` / `http:` / `parse:` / `replay:` prefix), `prompt` (the
  digest, verbatim), `raw`, `attack_band`, `army_wanted`, `after_win` and `engage` (as adopted, after validation; the reply itself is in
  `raw`), `stance` (the stances in force of the adopted plan, `+`-joined), `clamped`, `reason`. A timeout writes its `fallback` at the ask tick and the late reply writes its own
  `late` row later. The orchestrator hands them over through `Orchestrator::drain_records`
  (empty by default), which `Composite::plan_for` drains into the sink after every `plan`.
- **Replay** (`--llm-replay <decisions.jsonl>`; bench `--llm-replay <previous --out dir>`, each
  `+llm` seat reading `<dir>/<seed>/seat_<f>/decisions.jsonl`; refused when it is the run's own
  `--out`). No network: at an ask at tick T the recorded `llm` rows asked at T answer it. A row
  with a `raw` is evaluated again now (an `adopted` row and a parse failure both reproduce); a
  timeout row falls back now and, when a `late` row for T follows, adopts its `raw` at the first
  `plan` with tick ≥ its `adopted_tick`; no row at T is a `replay_miss` fallback. The evaluation
  path is the live one — only the reply source differs — so a deterministic world replays the run's
  plans exactly. A rewind that reuses a tick (a new epoch) finds the first row at that tick.
- **`forget_after`** drops the plan in force, the model's held choices, the pending ask, the
  previous-alarms and previous-threat flags, `last_ask_tick` and the rules' trigger state, so the
  next `plan` asks.
- **Config** is `tuning.llm` in `ai_profiles.json` (`LlmTuning`, validated): `endpoint`
  (`http://localhost:11434`), `model` (`qwen3.5:9b`), `temperature` (0.2), `seed` (7), `num_ctx`
  (8192), `keep_alive` (`30m`), `reply_wait_seconds` (20, must be positive and under
  `DECIDE_BUDGET`'s 30), `request_timeout_seconds` (120). The player's `--llm-endpoint` and
  `--llm-model` replace the first two for one run, as do the bench's, which pass them (and
  `--llm-replay`) only to seats whose spec is `+llm`.
- **Choosing it.** The player's `--orchestrator rules|llm` (default `rules`); the
  bench seat spec's trailing `+<orchestrator>` (`1=utility:forager@hard+llm`, after any `~`
  ablations; utility only, refused on `pass` / `scripted`; a `+` that names no orchestrator stays
  in the text, so a script path may hold one). The spec text is the report's key, so a `+llm`
  seat's measures are separate from the rules seat's.
- **Plan source and reason.** `Plan { reason, source }` and `PlanRecord { source, reason }` (and
  the observation's `PlanInForce`) carry where a plan came from — `rules`, `llm`,
  `llm_alarm` (a model's plan with the alarm shift), `llm_fallback` — and a sentence on why:
  `RulesOrchestrator`'s is `"growth people"` (with the shift and its triggers when one holds) plus `"; food_short moved 0.25 of the
  budget to food"` when shifted. The viewer's Orchestrator panel shows both beside the stance.
- **Measures** (reported, not ratcheted; `null` when the seat wrote no `llm` rows):
  `orchestrator.llm.asks` (asks made — `late` and `superseded` rows are second words on an earlier
  ask), `.adopted`, `.late`, `.fallbacks`, `.replay_misses`, `.latency_mean_seconds`,
  `.latency_max_seconds`, `.stance_switches` (changes of the stance token between consecutive
  `llm` rows).

## The script format (`ScriptedBrain`)

One command per line in `sim_runtime::command_text` form, prefixed with when it fires; `#` comments
and blank lines are ignored.

```text
12: split_band {faction} {own_band:0} 4      # absolute: fires on tick 12
+0: split_band {faction} {own_band:0} 4      # relative: the first tick this brain saw, plus 0
```

The `+<n>:` form exists because a script cannot know what tick the world it joins will be at. Two
substitutions, resolved against the view at fire time: `{faction}` is this seat's faction;
`{own_band:N}` is the `band_id` of the N-th `populations` row (row order, zero-based) whose
`faction` is this seat's. An unresolvable substitution or an unparsable line is a logged error and
the line is skipped.

## The launcher contract: `seats.roster`

The server emits one INFO event at every world build, from `retain_claimed_seats` in
`core_sim/src/bin/server.rs`, on the log stream (`log_stream.rs`, `[u32 LE length][JSON]` lines on
the `log` port):

```json
{"target":"shadow_scale::server","message":"seats.roster","fields":{"factions":"[0,1,2]","world_epoch":3}}
```

`factions` is the roster in order as a JSON array **inside a string** (`tracing` fields carry no
arrays); `world_epoch` is the build it belongs to. The launcher's `parse_roster_event` is the contract
twin. **Timing:** the launcher connects to the log port before it starts the human's client, and the
boot world is idle until that client asks for one, so no roster can precede its reader; the server
does not re-emit on connection. The supervisor and the exit rule are `launcher.md`.

## The scenario, the bench and the record tests (`core_sim/tests/ai_seat_scenario.rs`, `ai_bench.rs`, `ai_record_import.rs`)

All three drive the built `server` and the built `sim_ai` over the real sockets and share
`core_sim/tests/common/ai_process.rs`: `Scratch`, the kill-on-drop `Process`, `server_binary`,
`sim_ai_binary` (the sibling, or the private fallback build into `target/ai_process_fallback`),
`strip_ansi`, `log_tail`. The scenario and the record test also share
`core_sim/tests/common/seat_harness.rs`: the small world (24×16 `earthlike`, seed 11, one rival,
separation shrunk to 6), `start_server(case, port_base, record_dir)`, `build_world` (a `new_game`
on an unseated connection, synchronised by a `ListSaves` behind it), `run_scripted_sim_ai` and
`run_utility_sim_ai` (both over one `run_sim_ai`), `jsonl` (a JSON-lines log as values, in
`ai_process.rs`), and `Link` — claim · greet · resync · full frame, the shipped client's own
handshake. Each test holds its own port block (45300, 45400, 45500) so the servers cannot collide.

`Link` reads its snapshot stream on a dedicated thread (`spawn_frame_reader`) that hands frames
to `next_frame` over a channel, so a test that pauses between reads is never dropped by the
server's write timeout (`snapshot-socket.md`). The reader socket has no read timeout; the
deadline is the consumer's `recv_timeout(RESPONSE_TIMEOUT)`.

`a_utility_sim_ai_outfits_its_band_on_the_first_turn` (`ai_seat_scenario.rs`, port block
45500) is the §11 row 7 bar — *one demand round-trips posted → planned → fulfilled*: the
built `sim_ai --brain utility --profile forager --difficulty hard` (argmax, so the run is the
rules' and not the seeded draw's) plays `UTILITY_TURNS` (3) with a `--log-dir`, and the test
asserts no
`command.rejected` in the server log; a `decision` with intent `orchestrator:outfit:<band>` whose
`commands_text[0]` starts `set_starting_loadout`; for that band a `demand` resource whose records
read `posted`, then `planned`, then `fulfilled` in that order; and, reading the rival's world back
through seat 1 after the AI has released it, that the `equipment_batches` of the band **and
every resident band of its faction** together hold, for every kit, at least the units of every
item the roster's kit lists that **the sim's own partition rule leaves the family**. On the
harness world *split to feed* fires on the grant turn, and a split of a still-granting parent
partitions the grant rather than moving goods (`starting-loadout.md` → "What a SPLIT gives the
splinter"): the splinter's window gets its slice of the parent's carry, `asked ÷ working` of it,
less the food it walked out with, and the parent is re-fitted to what is left by `fit_to_carry`'s
proportional-floored rule. The test **replays the rule as a lower bound**: it reads the parent's
`loadout_window.carryCapacity` and its working-age hands off the world **before** the AI plays (a
claim of seat 1, released — a closed window is absent from the frame), takes the grant-turn
`food:split:<band>` decisions in the order the log sent them with their `split_band … <workers>`,
and asserts the family holds at least the line fitted to `budget × (working_age − Σ asked) ÷
working_age` of carry. It is a bound rather than an exact replay because the sim divides by the
fractional working pool and nets the splinter's food mass, neither of which the frame carries. A later turn's split is a take, which moves goods inside the family and changes
nothing it holds. With no split the replay is the identity and the family — the parent alone —
must hold the whole line exactly as granted.

`ai_record_import.rs` starts the server with `SIM_RECORD_DIR` set, seats the scripted `sim_ai` for
3 turns **without** `--log-dir` (standing in for the human), and asserts: `run.json` carries the
seed and a two-seat roster; every `commands.jsonl` line carries exactly `tick, faction,
connection, verb, command` (no token); the seat's lines are one `split_band` and three `order`s;
`import-record --seat 1` then `viewer <run dir> --seat 1` writes a page whose `specialists` is
`["human"]`, with `AI_TURNS + 1` turns (the tick the seat claimed at plus one per turn played —
it exits on seeing the last, which the record still holds), a score row and a lens-less
observation on each, one `human:split_band` decision on the first whose line is the grammar's, a
`ready` on the three acted ticks and none on the last. About 3 s.

`ai_dealings_scenario.rs` (port block 45600) is the §1 bar for slice 1d — *an AI people answers a
gift*: the built `sim_ai` (utility, `forager`, `hard`) plays seat 1 while the test plays the human
seat 0 on a connection of its own, readying every new tick. The human sends a scout east with a food
pack and `strangers offer`; the scout sights the rival's camp and posts a pending offer; **the test
answers nothing to the offer**. The AI accepts it, which posts a **reply** to the human (the sender
asked for something back, so it decides), and the test takes it with `answer_dealing … accept`. It
asserts, all off the frames the human seat is sent, that the offer reaches the human's `dealings`,
that a `reply` addressed to the human replaces it, and that after the take and a `recall_expedition`
the return lands
at the sender's home band as an `ExchangeIn` crossing and the human people's `own_goodwill` row for
the rival carries exchange credit. The AI's `decisions.jsonl` is read only for the accepted
`dealings:answer:<id>` decision, in the grammar, whose `reason` carries `cargo worth`. Two things it
had to get right: the AI must be seated **before** the human readies (a vacant seat never holds the
turn, so the world would otherwise resolve — and with `offer_wait_turns` at 1 the offer would lapse —
before the process joined), and the run is counted in ticks, not frames (a turn is several frames).
One lever is moved for the run, `dealings.food_runway_floor_turns` to `0` through `--profiles`, so
whether the rival names food does not depend on how far its larder has fallen when the offer lands;
the floor is pinned by the unit tests.

`ai_bench.rs` runs the built bench on seed 11: all-Pass twice over `TURNS` (6), asserting every
measure identical and every `--compare` delta zero or null; then `1=scripted 2=pass` with the
scenario's split script, asserting `specialist.scripted.accepted > 0` and that at least one
scoreboard measure of seat 1 differs from the same seat's under Pass — "acts instead of passing" as
a number; then `1=utility:forager 2=pass`, asserting `specialist.food.accepted > 0`, that the
**seat** is live (below), `commands_failed_total` 0, and no `command.rejected` /
`command.split.rejected` line in the server log — a proposal the server refuses is a bug in the
specialist's command construction, and this is where it shows. Then `sim_ai viewer` on that run:
the page exists, inlines exactly `UTILITY_TURNS` turns each carrying its observation, score row
and `ready`, and contains none of the external-resource markers.

⛔ **The utility leg runs `UTILITY_TURNS`, not `TURNS`, and the test proves its own span first.**
Liveness cuts windows of `LIVENESS_WINDOW_TURNS` (10, restated here from `measures.rs`), so over a
6-tick span there is exactly **one** window and "won in every window" is arithmetically the same
claim as `accepted > 0` — which the line above it already makes. `UTILITY_TURNS` is
`LIVENESS_WINDOW_TURNS + 2`, and the test asserts `link.turns_observed > LIVENESS_WINDOW_TURNS`
*before* it asserts liveness, so the assertion cannot silently decay back into a restatement.
Seconds, not minutes; the 30-turn baselines are not generated by a test.

⛔ **The liveness the test gates on is the seat's, read off `decisions.jsonl`, not
`specialist.food.liveness`.** On a one-band seat a proposal that claims the band's rows or its
move shuts the others out for the turn, so a window in which `Land`
wins the band twice is a window `Food` lost to ordinary arbitration - on Tiny seed 11 that is the
run's two-tick second window, and `specialist.food.liveness` reads 0 while the seat is plainly
playing. Gating on it would fail a healthy seat, and the only ways to clear it change the brain
(the same argument the ratchet's "never wins" gate rests on, above). So the test cuts the same
windows over the scoreboard's tick span, and **a window passes by one of two things**:

- **(a)** an accepted decision from some specialist falls in it; or
- **(b)** on every observed tick in it, every band whose Food trigger fired recorded an
  `income_search` row that ended `no_improving_candidate` or `blocked`. A tick with no
  `income_search` row, or a fired row that ended `proposed` (a proposal that then won nothing),
  fails the window.

**At least one window must pass by (a)**, so a seat that never acts cannot pass on (b)'s silence
alone. The span assertion and `specialist.food.accepted > 0` stand as before.

**The `income_search` row** (`decisions.jsonl`, `kind: income_search`, `IncomeSearchRecord`):
one per own band per tick, written by the brain from `Proposals.searches` (Food fills it:
`Food::assess_income_searched`). `fired` is rule 1's trigger - the band's steady income under
`food_need`, idle hands, or surplus/dead rows in the seat's memory; `ended` is `not_fired` |
`proposed` | `no_improving_candidate` (the candidate search priced everything and none closes the
goal gap) | `blocked`, and a blocked row's `gate` names what stopped it before pricing: `no_goals`,
`traveling` (a band under way), `born_by_split` (a freshly split band), `room_wanted` (a build
wants the room) or `no_budget`. The trigger's definition lives in the specialist and the test
reads whether it fired from the row, so a change to the specialist's trigger reaches the test
through the log and not through a copy of it. The viewer does not draw the rows.

`ai_seat_scenario.rs` is a built `server` and a built `sim_ai --brain scripted --faction 1 --turns
3`, over the real sockets. The script's one order is `split_band {faction} {own_band:0} 4` — the
`settle.min_founding_workers` floor, legal for a 30-person starting band with `parent_min_workers 6`
to spare — so the rival's resident band count moves by one. Frames are viewer-scoped and fogged, so
the rival's world is read through **seat 1** both times: before, on a connection released before the
AI starts, and after, once the AI has exited and released it. The test also asserts the tick
advanced by at least three,
`seat.claimed … faction=1` is in the server log, and no `command.rejected` is. The `sim_ai` binary is
the server binary's sibling; if a narrower `cargo test` invocation left it unbuilt, the test builds
it into a private target directory (`FALLBACK_TARGET_DIR` = `ai_process_fallback`, as above),
because the outer `cargo test` holds the shared target directory's lock for the whole run.

- **An answer to a chief's offer collides with a labor command on its band** (`Cost::answers` /
  `Cost::labors`, `arbiter.rs`): the sim re-derives the offer after each `assign_labor` /
  `stop_labor`, so an `approve_proposal` / `defer_proposal` sent after one finds it gone ("Nobody is
  proposing a build for that band", bench seed 18, t52, with the answer sent last by `restaffs_last`).
  Whichever scores higher is kept, the other is `conflict`. A labor command on another band is no
  conflict.
