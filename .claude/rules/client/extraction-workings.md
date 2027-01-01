---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_deposit_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/RungLadder.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/RungGates.gd"
  - "clients/godot_thin_client/native/src/dict/deposits.rs"
  - "clients/godot_thin_client/tools/ui_preview/chapters/workings.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/DrawerComposeController.gd"
  - "clients/godot_thin_client/src/scripts/Main.gd"
  - "clients/godot_thin_client/src/scripts/MapView.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_tile_vocab.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/RungCardController.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/{JobController,JobModel}.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/tile_branches.gd"
---

# Workings — the client half of the wood-and-stone producers

The sim side is `.claude/rules/core_sim/extraction.md`, which is authoritative for what every field
on the wire MEANS, and `docs/plan_extraction.md` is the design of record. This file is what the client
does with them. Read the sim one first — most of the traps here are its traps, arriving one layer out.

> #### A working opens as a job
>
> A working's doors (the land panel's column, the Work tab's row) open its **job** in the bottom panel and
> big view (`land-panel.md` → "One job"). `DrawerComposeController` keeps the facts and the sends
> (`deposit_facts` and the `deposit_*` calls); `JobModel` words them. The ladder's declarations are
> `RungCardController.declare_deposit` / `cancel_deposit`. `Stop` sends `stop_labor`, which drops the
> holding.

## Nothing is at risk without a grace period

`has_neglect_grace == false` means nothing is at risk here, so the bool is read BEFORE the countdown
number (`HudDepositVocab.is_at_risk`, the route vocabulary's twin and `AttentionController` alike). A
walked-away working that does have one states the idle line and the countdown.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/hud_deposit_vocab.gd` (`HudDepositVocab`) | The WORKINGS vocabulary leaf — one reader per field on a `deposits` row, one reader per field on a deposit-kind `ladder_rungs` CATALOG row (`catalog_*`) plus the branch-filtered walks over it (`branch_ladder` / `ladder_next_entry` / `ladder_rung_teaching`), the keeping verdict (`owes_keeping` / `is_short` / `is_at_risk`, the bool-before-the-number rule), and the composers the surfaces state a working with: `deposit_lines` (the land's lines, which carry no crew text), `deposit_row_value` (the Work row's value), `deposit_card_tooltip` (the panel column's hover), `deposit_verdict` / `runway_aside` / `deal_value` (the job). §7's fork lives inside it, once (`renews` → `supply_clause`/`runway_clause`/`deposit_verdict`/the DIAL). It also owns the ESCAPEMENT layer (issue #650): `rung_floor_fraction_of` / `per_worker_biomass_of` / `regrowth_samples_of`, the ONE `max` composition (`composed_floor`), the forecast-shaped view of a working (`forecast_source`) and the room above the dial (`room_next_turn`), plus the three-state take/runway readers (`assigned_cutters` / `assigned_take` / `stated_take` / `stated_runway`) and the standing rung's lesson (`standing_lesson` / `standing_lesson_known`), and the crewless words (`DEPOSIT_IDLE_WORD` — which `GATE_SHORT_NO_CREW` reads — `is_idle`, `DEPOSIT_IDLE_TIP`). A vocab module with static funcs, the `hud_route_vocab.gd` shape: it reads `SourceForecast` / `DetailFormat` / `HudFormat` / `HudComposeVocab` / `HudSelectionVocab` / `HudLoadoutVocab` / `HudWorkVocab` / `HudConst` / `RungGates` / `HudStyle` inside functions only, never in a `const`, so it adds no load cycle |
| `ui/hud/DrawerComposeController.gd` → `_is_past_apron` / `_work_party_view` / `_with_home_rate` | **A FAR WORKING POSTS A WORK PARTY**, through the forage and hunt jobs' own functions — see "⛔ A FAR WORKING IS AN ORDINARY FAR SOURCE" below |
| `ui/hud/DrawerComposeController.gd` → the deposit job's facts and sends | `deposit_door_open`, `deposit_standing_facts`, `open_door`, `deposit_facts`, `deposit_yield`, `deposit_start` / `deposit_stop` / `deposit_release` / `deposit_claim` and the `deposit_set_*` calls. The floor half is `_deposit_chart_model` (the ONE place the two floors are composed and the teaching note re-priced at the dial's own value), `_deposit_floor_takes` (the presets' hover metric) and `_deposit_yield_model` (the take off the crew curve, the `now → after` pair and the `renews` gate on the yields note); the crew curve is asked through `_deposit_crew_take_ask` / `_deposit_crew_take_view` / `_drag_deposit_crew_take`. `Start` sends `assign_labor <f> <b> extract <x> <y> <material> [floor] <n>` through the shared `_emit_assign_labor` |
| `ui/hud/JobModel.gd` → `deposit` / `ui/hud/JobController.gd` | The working's job: title, quiet words, verbs, columns and big-view sections (chart or stock left, next turns, crew, notes, Improve, kit, party, who), and the presses |
| `ui/hud/SubjectDrawerController.gd` → `_tile_terrain_lines`' deposit loop + `_cutters_on_working` | Where the ROWS are appended — with the rivers, **above the Discovered early return**, and the one place the catalog join is resolved and threaded in. The ROAD block is composed on that same fog-safe side and appended LAST on both branches (`roads.md`); the deposits are emitted where they are composed. `_cutters_on_working` is the SECOND join, and it is the deposit twin of `SelectionCardController.forage_hands`: the hex's cutters on one material summed across **every player band**, pending-aware, which is what makes the crew clause band-independent |
| `ui/hud/RungLadder.gd` → `deposit_track` / `_deposit_pile` / `_deposit_tooltip` / `deposit_building_verb` (a locked row's `🔒` and hover: `labor-ui.md` → "EVERY LADDER CARD'S RUNGS ARE BUTTONS") | The deposit branches' TRACK — `route_track`'s sibling, emitting the same `ROW_*` shape into the SAME `build_track` renderer |
| `ui/hud/RungGates.gd` → `deposit_gates` / `deposit_gates_for` / `deposit_row_refusal` / `deposit_tooltip_refusals` / `_deposit_crew_refusal` / `_deposit_craft_refusal` | The FIVE refusals, keyed on the RUNG rather than the verb, as `{kind, short, long}` records in the route branch's own shape. `cutters` is a REQUIRED parameter, a `deposits` row publishing no crew — see "the gates" below |
| `Main.gd` → `format_abandon_working` | **PUTTING A WORKING DOWN** — `abandon_working <faction> <x> <y> <material>`, its own builder beside `format_abandon` because it is its own verb rather than a widening of one. It refuses an empty material as the material-targeted improvement arm does, the token being half the working's identity. Only `command_guard` drives it; no control sends it |
| `Main.gd` → `format_improvement`'s deposit arm | The build verbs' GRAMMAR — `build <verb> <faction> <x> <y> <material>`, shaped off the verb's `ladderRungs` `source_kind`, refusing on an empty material |
| `ui/hud/BandPanelController.gd` → `_extract_source_models` / `_build_extract_row` / `_workings_roster_models` / `_workings_roster_cutters` / `_workings_roster_max_useful` / `_workings_roster_tooltip` / `_extract_strip_row` / `_working_yield_text` / `_deposit_ladder` | **THE GROUNDWORK SECTION'S SITE ROWS** — one row per working this band holds (its own `extract` row is the membership filter), nearest first, each wearing the work strip (`_extract_strip_row`), whose crew number is the sim's staffing, and opening the working's job on a click; see "⛔ A WORKING IS A SITE ROW" below. The deposit track it opens (`open_deposit_track`, `_emit_deposit_declaration`) is `RungCardController`'s |
| `ui/hud/hud_work_vocab.gd` → the `WORKINGS_ROSTER_*` row handle and name format + `EXTRACT_ROW_HEIGHT` + `RUNG_TRACK_STATE_GROUND_GIVES` | The site row's handle (`WORKINGS_ROSTER_ROW_META`), the extract web's take verb `cutting`, and the seventh rung state's SECOND word |
| `ui/hud/HudBandLaborState.gd` → `set_deposits` / `deposits` / `extract_assignment_of` / `workers_for_extract` / `effective_extract_workers` / `source_crew_pool_extract` | The section held WHOLE (the Work tab asks a whole-list question) and the per-working readers — each matching on the tile **and** the material, because that pair is the row's identity |
| `ui/hud/ComposeState.gd` → the `deposit_*` group | The composition: a source key, a crew, **a floor and its autofill one-shot**, the acting band and the band it was seeded from, and a kit. Still **no take species, no commit crop and no second axis** — a working takes one material and its rung is declared from the Work board. The floor is real on BOTH branches and offered on one: on a finite seam the member sits at its default for the job's own arithmetic and **does not ride the command** — the token is omitted so the sim's `unnamed_deposit_floor` fork answers, § "THE FLOOR TOKEN IS SENT ONLY WHERE A DIAL WAS OFFERED". `seed_deposit(count, floor)` seeds both from the band's own `extract` row |
| `ui/hud/HudBandLaborState.gd` → `floor_for_extract` | The dial's SEED, and the rule it exists to keep: a reopened job seeds from the ASSIGNMENT, never from `DepositState.floor` (see the note under the decoder's row) |
| `MapView.gd` → `_ingest_deposit_workings` / `_workings_on_tile` / `deposit_tile_lookup` | The per-TILE index the card's rows and its two actions read out of, `_ingest_road_network`'s twin. ⛔ **It does NOT de-duplicate on the tile** — two rows on one hex is the ordinary case here — and it holds the frame's rows **by reference** with its own profile span (`layers.deposits`), this being the widest section the client ingests |
| `ui/WorkingsSprites.gd` → `for_material` | The working marker's ART, material id → `assets/icons/workings/` texture, `null` for a material with no art (it keeps `FoodIcons.for_material`'s emoji). Read only through `SecondaryMarkerRenderer.face_for_material`, the one face the hex marker and the work overlay's row share. The family's row is in `sprites-widgets.md` |
| `native/src/dict/deposits.rs` | `deposits_to_array` — one dict per DEPOSIT-BEARING TILE, keyed `(tile, material)`, carrying the live working's state where a band has opened one — and nothing else now — the per-world catalog for both branches is the `source_kind: "deposit"` slice of `ladder_rungs` (`dict/subsistence.rs::ladder_rungs_to_array`, issue #175). The module header carries the whole field contract. The escapement three are appended last: `rung_floor_fraction` · `per_worker_biomass` · `regrowth_samples`, the curve through the SHARED `subsistence::regrowth_samples_packed` so an ABSENT vector stays EMPTY (*no curve was sent*) and a quarry's all-zero one stays a reading (*this does not grow*). **`default_kit_id`** and **`offered_kit_ids`** ride every row too (issue #663) — the take kit the rung the working HOLDS wants (the job's source default), and the kits the working offers in roster order, `none` never among them |

## ⛔ THE WORD "QUARRY" NAMES ONE RUNG, NEVER THIS BRANCH

`quarry` is `extraction:quarry` — one rung of one branch — so a coppice, a woodlot and a flint
scatter are all workings and none of them is a quarry. **No player-facing string in this arc may use
the word for a deposit, a pool or a roster.** The crew nouns are **`Foresters`** and **`Diggers`**,
the pool's noun is **`Groundwork`** — a word the player brings rather than the engine's own — and the
MATERIAL names the thing being worked (`Wood`, `Stone`).

**The RUNG's own name is the exception, and it is not a violation**: `extraction:quarry`'s
`display_name` is `Quarry` on the wire, so the ladder row, the pointer line's verb and the deal row's
`ONCE QUARRIED` all say it. That is the sim naming a rung, not the client naming this branch, and it
appears only where a rung is the subject.

The Quarrywork keeping pool retired with `docs/plan_site_crews.md`: the server refuses the
`quarrywork` token and the client carries no constant for it. `Groundwork` now names the Work tab's
section (`HudWorkVocab.WORK_SECTION_GROUNDWORK`), whose rows are the band's extract rows, each kept by
its own crew. **`Workings` was the earlier spelling and Ray overruled it**: *working* is the SIM's noun for an
opened deposit, which is what recommended it and what was wrong with it. The rationale is on the
const's own header in `hud_work_vocab.gd`; the identifiers still spell `WORKINGS_ROSTER_*`,
which appears on no label.

## ⛔ THREE SURFACES, ONE PER QUESTION

| the question | the surface |
|---|---|
| *what is on this ground* | a column per material on the bottom panel, and in the big view a `Key: value` row per material plus a blank-key payoff row where the rung buys something |
| *put a crew on it* | the working's job |
| *take it up a rung* | the job's `Improve` list, and the shared `RungLadder` TRACK off the Work tab row's `⌃` |

`upkeep_value` and `reverting_value` state the FIGURES on a hover (`deposit_card_tooltip` /
`deposit_roster_tooltip`) and `build_value` is the ladder's face for the row being built.

## ⛔ ONE TILE HOLDS TWO DEPOSITS, AND EVERY SURFACE IS KEYED `(tile, material)`

A wooded highland carries timber AND rock, and working one is not working the other. So the panel
draws **one column per MATERIAL**, and each job is about ONE working.

**A surface that rendered one row per TILE is the defect the whole `material` field exists to
prevent**, and it is a defect that reads as a working simply not being there. Every join in this arc
therefore carries both halves:

- `HudBandLaborState.pending_key` gained a FIFTH token for it. Without it a band's Wood edit and its
  Stone edit on one hex overwrite each other in the optimistic overlay — `roadwork`'s
  two-queued-roads trap with a second axis. It is OPTIONAL and no other kind reads it, so every
  existing call site is untouched.
- `effective_worker_map` reads the material off the CONFIRMED row for the same reason, or the pending
  row keys apart from the row it is shadowing and both draw.
- `Hud._emit_assign_labor` reads the material off the `species` token **on the `extract` kind alone**:
  on a forage row that same token is the CROP COMMIT, which is not part of that row's identity and
  must not enter its key.
- `extract_assignment_of` / `workers_for_extract` / `effective_extract_workers` /
  `source_crew_pool_extract` all match on the pair, or the Stone job opens on the Wood crew's count.
- **The compose SUBJECT KEY is `x,y:material`** (`DrawerComposeController.DEPOSIT_SUBJECT_KEY_FORMAT`),
  so `ComposeState`'s `_deposit_key` cannot let one hex's two jobs overwrite each other's crew.
- The roster's row meta and the row's declaring mark are both `"<x>,<y>:<material>"`, so a harness can
  say *this working* rather than *a working on this hex*.
- `_standing_assignment_extract` is `_standing_assignment`'s TWIN rather than a fourth arm of it, for
  exactly this reason: a tile-keyed lookup would answer the Wood row for a Stone job.

## ⛔ EVERY LABEL, PRICE, PAYOFF AND GATE COMES OFF `SubsistenceSection.ladderRungs`

Issue #650's other half. The branch shipped with `HudDepositVocab.RUNG_LABELS` — a hard-coded five —
and the wire publishes a catalog now: one row per rung of BOTH branches, per world, carrying
`rungKey · branch · order · displayName · verb · unlockKnowledge · requiresRung · earnsKnowledge ·
workCost · upkeepWorkPerTurn · buildMaterialCost · buildMaterialId · buildWorkPerWorkerTurn ·
yieldPerWorkerTurn · recoveryFraction · regrowthMultiplier · minDepositCapacity`.

**So a rung added to `intensification_ladder.json` appears on all three surfaces with NO client
edit** — the property the route branch's own catalog bought, arriving here for the same reason. It is
diffed WHOLE like `kits` and `ladderRungs` and cleared at the world boundary
(`FactionReadouts.reset_world_state`), because a delta never restates a per-world constant and the
previous game's rungs would otherwise still be on screen.

⛔ **ONE VECTOR CARRIES TWO LADDERS, WHICH IS WHY `branch` IS A FIELD.** `order` is a climb order
WITHIN a branch, so every walk either filters on `branch` first or is a bug — a shared order offers a
coppice above a quarry. `branch_ladder` is the filter and nothing reads the raw array.

## ⛔ A ROW DESCRIBES THE GROUND; THE WORKING IS ITS STATE (issue #650)

The section publishes **one row for every DISCOVERED tile that holds a deposit** — `foragePatches`'
own shape — and merges the registry's live `DepositSource` in where a band has opened one, deriving
the opening state where none has. So **the presence of a row is not the presence of a working**, and
most rows on a revealed map are ground nobody has touched: 3,245 of them on the shipped 80x52 at full
reveal, against `foragePatches`' 2,113.

Publishing the registry alone is what made the whole feature unreachable — the affordance is built
off these rows, and the registry is filled lazily by a crew being put on a working, so a fresh world
offered no way to open the first working anywhere on the map.

**`HudDepositVocab.is_unopened` is the client's reading of the difference, and it is a FINGERPRINT
rather than a flag.** The wire carries no *has a band opened this* bool, so the test is the whole of
`DepositSource::opening`'s state — owes no keeping, nothing banked on the ladder
(`ladder_position <= LADDER_UNSTARTED`), a seam at full `capacity`, nothing queued, and nothing taken
last turn. Every term of it moves the moment anybody does anything to the ground.

⛔ **`actual_take == 0` ALONE IS NOT THAT TEST, and reading it as one hides a working the player is
paying for.** A crew takes nothing in a dead season, behind a stalled build, or with the stock at its
rung's floor — all three of which the conjunction excludes on a different field. What the fingerprint
cannot separate is a working standing at its branch's free floor on a full seam with nothing queued
and nothing taken, which is field-for-field the opening state and costs the player nothing.

**What untouched ground SAYS, on each surface.** The land's row is the seam's own figure plus the
free floor's name (`Wood  600 · Deadfall`) — a full seam states ONE number, no hazard word of either
kind, and no payoff row, because a floor buys nothing over itself. The panel's column still opens the
job, which is what OPENS the working. The ROSTER never lists it at all, membership being the band's own `extract`
row. And `deposit_row_value` — the roster's composer, which does meet untouched rows the band holds —
appends `DEPOSIT_UNOPENED_WORD` and returns, carrying no over-cut clause, no runway, no hazard mark.

⛔ **`not being worked` IS THE IDLE WORKING'S SENTENCE AND MUST NOT BE FLATTENED INTO THIS ONE.**
`RUNWAY_NO_TAKE` on a seam somebody opened and walked away from is a real reading — that working WILL
run out — and on ground with no working it is a reading of a thing that does not exist.

**The ROSTER is unaffected, and that is by construction rather than by a filter added for this.**
`_workings_roster_models` skips any row the band has no `extract` assignment on, so untouched ground
is never listed however many rows arrive; the pool's three figures are cohort fields with no
client-side arithmetic, so the count and the shortfall mark cannot move either.

### The section is the widest the client ingests, so the ingest holds it BY REFERENCE

Measured live (80x52, `earthlike` / seed 0 / `late_forager_tribe`, release server, fog OFF so every
row publishes), on the frames that carry the section:

| | `layers.deposits` | `sites.forage` |
|---|---|---|
| with the ingest's `duplicate(true)` | **7.5 – 8.3 ms** | 0.9 – 1.5 ms |
| holding the rows | **2.0 – 2.2 ms** | 0.9 – 1.7 ms |

3,245 deep dict copies a frame, in other words, for a section a quarter of `foragePatches`' bytes —
and the copy bought nothing: nothing downstream stamps a derived key onto a deposit row, and
`HudBandLaborState` has always held the same array by reference. The rule and its two halves are
`turn-profiling.md` → "Snapshot sub-trees are HELD BY REFERENCE"; `snapshot_alias_guard` pins this
ingest with the other five, asserting BOTH of one hex's rows by identity so a lookup that kept one of
them cannot pass. **Its profile span is its own** (`MapView.PROFILE_LAYERS_DEPOSITS`) rather than
folded into the road network's, which is where it sat while it was invisible.

## ⛔ THE ROW'S STANDING SUMMARY IS IN THE WORKING'S OWN ACCOUNT, NEVER IN FOOD

The standing summary on the working's row hover (its text line, notes and tooltip; the crew count and `⚠` ride the row's trailing workers mark) is the shared standing summary
(`DrawerComposeController._standing_summary_model` → `SourceForecast.source_yield_readout`), the same
one a patch and a herd render. **A working pays no food**, so its zero belongs to its MATERIAL:
`♻ 2 foresters · +0.00 wood`, never `· +0.00 /turn`. The mechanism is one rule shared with the
plant and animal webs — `labor-ui.md` → "a WORKED ROW's zero account is decided by its KIND" — and it
is keyed off the row's `material`, the same half-identity every other join in this arc carries.

⛔ **AND THE LINE'S LEADING MARK TAKES §7'S FORK, SO A FINITE WORKING LEADS WITH NO GLYPH AT ALL**
(issue #650). That mark is a floor ZONE glyph and `♻` is the PEAK's, which a working offered no dial
cannot honestly wear — `HudDepositVocab.floor_mark`, the same one the working's row in the
work overlay's row model takes, so the panel's Stone column and the row for the same rock cannot answer differently. The `deposits` row is
passed to `_standing_summary_model` for exactly this; an `extract` call arriving without one answers
the finite reading rather than the confident one. The reasoning is `overlay-channels.md` → "a
working's mark forks on the ground's renewal rate".

⛔ **THE NUMBER IS THE SIM'S AND THE UNIT IS THE CLIENT'S.** `LaborAllocation.last_yields` is written
by turn resolution and, for `Forage` and `Hunt`, by the assign-time forecast seed
(`core_sim/src/bin/server.rs` → `seed_source_yield`); a working's material take rides the same
`material_yield` slot. What the client decides is which account an empty take is empty IN — never
whether to project one, which would be the forecast/actual split that seam exists to close.

**`workings_just_assigned` is the frame for it**, and it is a PAIR on one hex: a forage crew and a
forester crew both committed this turn, nothing resolved on either. Every other frame in this chapter
was authored with a resolved take, which is exactly why the harness rendered a figure where the live
game rendered `+0.00 /turn` — the broken state was the one state nothing staged. Its claims are the
UNITS, not the figures, so a seeded row renders more information through the same assertions rather
than failing them. `_working_band_fixture` was corrected with it: it carried the take in
`actual_yield`, the FOOD account, which no `Extract` row can pay.

## ⛔ NOTHING IN THE JOB SEEDS FROM A SOURCE-LEVEL FLOOR, AND THE WIRE NO LONGER CARRIES ONE

⛔ **A JOB STATES WHAT *ONE BAND* IS ASKING FOR, so its dial seeds from that band's own
`extract` row** (`HudBandLaborState.floor_for_extract`), which is `labor-ui.md`'s crop-seeding rule
applied to the floor. Seeding from a SOURCE-level field would silently adopt another band's deeper
order; and on ground nobody has opened, such a field reads `0`, which is *strip it bare* — the one
value that must never be reached by accident, which is exactly why `floor_for_extract` answers the
DEFAULT for an absent assignment rather than a wire zero.

**`DepositState` published a `floor` for an arc and it is gone** (PR #651 review). It reported where
THIS TURN's crews stopped — `DepositSource::last_floor`, kept at the DEEPEST floor any band cutting the
working named, a minimum because a floor is not additive — and no GDScript ever read it: the rule
above is why nothing may, and **its consequence is already `reachable`**, which the sim composes at
exactly that value. A field every reader is forbidden to read is a field the wire should not carry, so
it was removed from the `.fbs`, the codec, the snapshot, the native dict and the golden.
`DepositSource::last_floor` stays SIM-side, where `reachable` is composed from it. Re-deriving a
source-level floor on the client is not the way to answer a question about a composition.

## ⛔ THE READOUT IS DECIDED BY `regrowth_rate > 0`, NEVER BY `branch`

A flint scatter and a quarry are **both `extraction`** and read differently — same skill, same ladder,
and only one of them runs out. `HudDepositVocab.renews` is that fork, it is the only fork, and every
composer that needs it calls it rather than re-deriving:

| `regrowth_rate` | the land's row / the Work row | the FLOOR DIAL | the job's yield note | the job's verdict | the job's runway |
|---|---|---|---|---|---|
| `> 0` | the OVER-CUT word — `⚠ overdrawing` | offered — presets + chart | `renewable` (HEALTHY), or the overdraw flag + the source's noun (WARN) | none — the chart above the take carries the reach (a renewing working with no curve falls back to `deposit_verdict`) | the floor hint and the teaching line |
| `== 0` | the RUNWAY — `75 turns left` (Work row only) | none: rock does not come back | nothing: it renews nothing | *Gathering reaches 330 of 2,200. A quarry would reach 1,870.* | *Runs out in 275 turns at this rate.* |

⛔ **A CHARTED RENEWING JOB CARRIES NO VERDICT SENTENCE** (issue #650): the overdraw note says the
over-cut and the chart draws the reach. `HudDepositVocab.deposit_verdict`'s renewing arm is reached by
a renewing working the wire sent no CURVE for, which draws no chart. A finite seam keeps its own (`Gathering reaches … A quarry would reach …`).

**Forking on `branch` paints a renewing scatter with a runway that never moves**, and quotes a
quarry's `sustainable_take` of `0` as though it were a bill met. `ui_preview`'s `workings` chapter
stands a finite quarry beside a renewing flint scatter of the SAME branch, so either arm alone passes
and the pair does not.

### The over-cut predicate IS `actual > sustainable` AND a dig that can reach below the peak

`HudDepositVocab.overdraws(deposit, row_floor)` is the ONE predicate every deposit surface asks (the
land's `deposit_land_value`, `supply_clause`, the Work row's qualifiers and stripe, the panel column's
warning, the job's overdraw note): the deposit renews, `actual_take >
sustainable_take`, **and the lowest stock the dig can reach is below the stock where regrowth peaks**.
Lowest reachable = `capacity * max(rung_floor_fraction, the row's floor when stated)` (the same max
`composed_floor` takes); the peak is `SourceForecast.growth_peak_fraction` of `regrowth_samples`, which
span stock fraction `0..1` evenly (the reading `regrowth_at` interpolates on). A gathering rung reaches
only the top 15% of a seam, so it can never take the stock down to the half-full level where growth is
fastest and `⚠ overdrawing` would be false there; a deep rung with the same take still warns. A working
with no curve answers `true` (nothing says it cannot reach the peak). The row's `left standing` figure
states the EFFECTIVE floor, `composed_floor` of the dial, so a gathering row reads `85% left standing`.
The food webs are untouched: they read the sim's `overdraws` flag.

The paragraph below states why the bare comparison was safe at all and is still true of its first term:

The two food webs forbid exactly that comparison and read the sim's `overdraws` flag instead, because
a hunt's kill turn cashes a banked whole animal and spikes `actual` above a steady `sustainable` under
any policy (`labor-ui.md` → "THE ⚠ HAS ONE PRODUCER"). **A deposit take is a RATE with no lump in it**
— `last_take` is an accumulator the band rows add into and `advance_deposits` clears once a turn — and
`dict/deposits.rs` says at the field that the comparison IS the reading. There is no flag on this row
to read instead.

**The WORD is the food webs' own word.** `SourceForecast.YIELD_OVERDRAW_WORD` was split out of
`YIELD_TOOLTIP_OVERDRAW` — the `YIELD_RENEWABLE_NOTE` / `YIELD_TOOLTIP_RENEWABLE` pair's own structural
idiom — so the deposit row and the food row's hover cannot drift into two words for one idea. Taking
more than a source renews is one idea.

**IN TWO REGISTERS, AND THE JOB TAKES THE ONE ITS NEIGHBOURS TAKE.** A one-line clause on the land's
row or the Work row states the bare adjective (`over_cut_word`, *overdrawing*); a job's note states
the consequence in the source's own noun (`HudComposeVocab.LOCAL_OVERDRAW_NOTES` — *overdraws the
patch* / *the herd* / *the seam*). The deposit job wears the other jobs' register; `LOCAL_EXTRACT_OVERDRAW_NOTE` is a third ROW of that table rather than a
word this vocabulary spells for itself.

### ⛔ AND THE TAKE IT COMPARES IS THE ASSIGNMENT'S, BECAUSE `actualTake` IS WRITTEN AT TURN RESOLUTION

`DepositState.actualTake` is `0` for the whole frame between the press and the turn, so a bare read of it says
`Cutting 0 a turn` and *Nobody is cutting it* directly under a headline stating the rate that same
press had just committed to. **The sim declined to seed it and the reasoning is sound**
(`.claude/rules/core_sim/extraction.md`): it is a `+=` accumulator across bands, so an assign-time
write doubles under a re-assign and clobbers under a second band, both silently — and it is the
denominator of `turnsRemaining` and half the over-cut pair, so seeding it would put a projection on
both published readouts.

**So the three states are told apart from the ASSIGNMENT ROW, whose terms are all on the wire** —
`workers`, and the SEEDED `materialYield` (`core_sim/src/bin/server.rs` → `seed_source_yield`, whose
`Extract` arm prices the take through the very seam the turn takes). `HudDepositVocab.stated_take` and
`stated_runway` are the two readers, and the runway is `reachable ÷ that rate`, floored — linear and
exact, the same division the sim makes.

| state | how it reads |
|---|---|
| **nobody assigned** | the wire's `RUNWAY_NO_TAKE` sentence — *not being worked* / *Nobody is cutting it* |
| **assigned, nothing cut yet** | the FORECAST — this crew's seeded rate, and the runway at it |
| **cut last turn** | the realized figure — `actualTake` and the published `turnsRemaining` |

⛔ **THE PUBLISHED READING LEADS AND THE ASSIGNMENT IS THE FALLBACK, never the other way round.** A
resolved turn is a fact and a forecast is a promise; the seeded rate stands in for it only where
nothing came out at all. That ordering is also what keeps the SOURCE-level figures honest on a working
two bands cut: `actualTake` sums every band, and the assignment arm — one band's row — is reached only
when the working paid out nothing, where there is at most this turn's new crew to describe.

### The runway's two negatives are two sentences

`-1` (`RUNWAY_NOT_APPLICABLE`) means *this deposit RENEWS* and **cannot reach the runway arm by
construction** — that arm is entered only where `regrowth_rate == 0` — so a `-1` seen there is a sim
bug rather than a state, and `runway_clause` / `runway_aside` state nothing rather than rendering a
reading for it.

`-2` (`RUNWAY_NO_TAKE`) means *nobody is cutting it*, and renders **`not being worked`** on the Work row
and `DEPOSIT_RUNWAY_ASIDE_IDLE` in the job, **never `0 turns left` and never `Runs out in 0 turns`**.
The working WILL run out, just not while it stands idle; a zero there announces an exhaustion that has
not happened.

**It is also the sentinel `stated_runway` forks on**, and the two readings it now covers are the top
two rows of the table above: a `-2` beside a crewed assignment is the FORECAST's cue, and a `-2` beside
no assignment at all is the only place the idle sentence still renders. **The Work row and the land's row
keep the wire's own reading** — `runway_clause` / `supply_clause` take no assignment — so a working a
band has just crewed still reads *not being worked* there for one frame.

## THE LAND'S LINES: ONE ROW PER MATERIAL, AND FOUR SHAPES IN ALL

`HudDepositVocab.deposit_lines` is `HudRouteVocab.road_lines`' twin, and it keeps that composer's two
rules: only the material row is unconditional, and every JOIN is resolved at the CALL SITE and
threaded in (`SubjectDrawerController._tile_terrain_lines` resolves the catalog, so the vocab leaf
holds none). **The rows sit with the RIVERS, above the Discovered early return, and are EMITTED
there**, which is the sim's own fog gate read back: a deposit is published to a faction that merely
*remembers* the ground. The big view reads them (`selection-card.md` → "The lines the big view reads").

| key | rendered when | value |
|---|---|---|
| **`Wood`** / **`Stone`** — the MATERIAL names itself | the tile carries that deposit | `stock · rung · hazard`, joined by the road's own middot. `600 · Deadfall` at a full seam; `412 of 600 · Felling` once anything is taken; `… · ⚠ going back` where the keeping is short, or `… · ⚠ overdrawing` where a renewing seam is being cut over its renewal |
| **`" "`** (blank) | the rung buys something over its branch's FREE FLOOR | the payoff — `reaches 85% of the seam` off `recoveryFraction`, `grows back twice as fast` off `regrowthMultiplier` |

⛔ **A ROW THAT WOULD SAY "none" IS NOT RENDERED**, the road block's rule (issue #566): at either free
floor a material is exactly ONE row, and a rung that buys nothing on both axes draws no payoff row.
`Felling` is such a rung — it reaches what a deadfall reaches and renews no faster.

⛔ **NEVER `0 / 0`, AND NEVER A RATIO ON A FULL SEAM.** A deposit at capacity has had nothing taken
out of it, so the second figure would be a comparison with itself; and a tile with no deposit of that
material has no row at all.

### THE CREW COUNT IS BAND-INDEPENDENT

The panel's working column states the hands on the hex's material across **every player band**,
pending-aware, plus its builders (`SubjectDrawerController.deposit_crew`), so it answers *is this
ground being worked* whichever subject is picked. The band-specific reading is the Work tab's row,
which takes the panel band's own `cutters` and adds its bill, its runway and its countdown
(`deposit_row_value` / `deposit_roster_tooltip`).

⛔ **THE COUNT IS THE PENDING-AWARE READ (`effective_extract_workers`)**: the wire alone would show
nobody about a crew just committed until the turn resolved.

⛔ **IT IS A COUNT, NEVER A BILL.** No keeping figure and no countdown come with it.

**A CREWED WORKING WEARS A BADGE ON THE MAP** (issue #650) — drawn ONLY where a crew is on it, marked
by the MATERIAL — bundled art (`WorkingsSprites`: wood's cut logs, stone's squared blocks) with the
🪵 / 🪨 emoji as the fallback — and carrying a `⚒N` plate (`HudSelectionVocab.SOURCE_CREW_MARK`).
`map-markers.md` owns the decision and `overlay-channels.md` the draw.

### ⛔ NO UPKEEP ROW, NO COUNTDOWN, NO SHORTFALL FIGURE ON THE ROW

The hazard is a **word** in the row's clause list and the figures ride the hovers (`ctx.row_tooltips`,
never `[hint=…]`, which this Godot build does not parse):

- `deposit_card_tooltip` — `supply_tooltip`'s §7 pair (or the runway), plus `Holding it: <bill>` where
  the working owes one.
- `deposit_roster_tooltip` — the same, **plus the neglect COUNTDOWN**, and it is built ON TOP of the
  card's so the two cannot drift. The countdown lives on the Work tab's hover.

### THE RUNG'S REACH IS STATED BY THE PAYOFF ROW AND THE VERDICT

The payoff row (*reaches 85% of the seam*, off the catalog rather than off the working) and a finite
seam's verdict (*Gathering reaches 330 of 2,200. A quarry would reach 1,870.*) carry the case for
climbing.

⛔ **NEITHER IS DERIVED FROM `reachable / capacity`.** That ratio clamps to the STOCK, so it falls
as the rock is worked while the rung's reach never moves. Both read `recoveryFraction` off the catalog
against the working's own `capacity`.

## THE DEPOSIT JOB

A working is worked, so what the player composes is a crew. A deposit takes one material: no species, no
stance, no policy ceiling.

- **The floor dial is offered where `HudDepositVocab.renews` is true and nowhere else** (issue #650). Every
  `extract` row carries a floor, so the fork is the client's. A renewing working has the chart, the presets
  `Everything` · `Best` · `Learning` and `Leave standing`; a finite seam has `Left`, the stock and what is in
  reach, and sends `FLOOR_UNNAMED`.
- **The dial is the player's own setting.** Where the standing step cannot reach that deep
  (`composed_floor` above the setting), the chart draws the step's limit as a thin quiet line with its name,
  and the column's hover says it. The projection runs at the composed floor.
- **The floor sentence names what the job brings** (`HudFormat.floor_hint`'s `brings`).
- **The quiet words** say the leader `send(s) them` where the row is the leader's, and `keep(s) <material>`
  where the order stands and the row is not.
- **The band** defaults through the shared `_band_working_source` ladder, asked with the `(tile, material)` pair.
- **Hands** are capped by the player's Max (`at most`); a stone working's Max is at least one.
- **A working offers its `offered_kit_ids` and `No kit`, and nothing else** (issue #663).
  `KitRoster.extract_kits_for_working` drops every other `extract` kit. **The default is the working's
  (`default_kit_id`), then the job's** (`KitRoster.default_kit_for`), and a composed kit is dropped when the
  source changes.
- **`Improve`** lists the branch's ladder with `Build` and `Cancel`; the next step states what it pays.
- **`Start`** sends `assign_labor <f> <b> extract <x> <y> <material> [floor] <n> [kit <id>]`, then the
  priority where it is not Normal. The floor rides only where a dial was offered, the kit only where it
  differs from `defaultExtractKitId`. There is no range refusal: a far working posts a party.

### ⛔ A FAR WORKING IS AN ORDINARY FAR SOURCE — the range gate is retired

**There is no range refusal and nothing special about wood or stone**: every far job is the same
caravan (`.claude/rules/core_sim/work-party.md`), and the deposit job reuses the forage and hunt jobs'
functions.

- **`_is_past_apron`** — the one threshold, `band_work_range` from the PICKED band's own tile, `-1`
  UNKNOWN never FAR.
- **`_work_party_view`** asks `ForecastQuery.KIND_WORK_PARTY` with `source_kind`
  `WORK_PARTY_SOURCE_EXTRACT` and the working's `material` (the native bridge builds
  `WorkPartySource::Extract { x, y, material }`). The material rides the ask AND the subject key
  (`x,y:material`), one hex holding two workings. The floor asked is the one the committed row will
  carry — the dial where one was offered, `FLOOR_MIN` (strip it bare, the sim's reading of an unnamed
  floor on ground that never renews) where none was. `unknown_deposit` comes back through the ordinary
  `error` field and renders as `FORECAST_FAILED_FORMAT`, exactly as `unknown_patch` does.
- **The job's party section** (`JobModel._party_lines`) states `50 tiles away · first load home in 58
  turns`. A material keeps, so a working's take never carries the rot note.
- **`_with_home_rate(model, party_view, material)`** substitutes the reply's `rate_home` into the
  working's MATERIAL row — `rate_home` is in material units on an extract ask — so the take reads in
  the material, never food. The substitution is the forage job's own, parameterised on the account it
  lands in.

**THE WORKINGS ROSTER ROW STATES THE PARTY ON ITS HOVER**, through the work board's own composer
(`HudWorkVocab.party_block_lines`) plus `WORK_ROW_PARTY_RATE_HOME_FORMAT` — *Arriving home: +0.90 stone
a turn* off the row's `netRateHome`, in the row's material. The roster row is one fixed-height line
whose height the Work zone reserves, so the multi-line block rides the hover rather than the row
(`band-city-panel.md` → "The work row reports its own WORK PARTY").

**THE KIT RIDES THE COMMAND.** `Main.format_assign_labor`'s extract arm appends `_kit_token`, omitted
where the pick equals the WORKING's own `default_kit_id` (see "THE JOB'S KIT SELECTION RIDES THE
COMMAND" below). **The job-level fallback behind it is the wire's `SubsistenceSection.
defaultExtractKitId`** (decoded as `default_extract_kit_id` on both the full and the delta path, handed
to `HudBandLaborState.set_kit_roster` beside its five siblings), the hunt's precedence: the source's
own default first, the job's second.

**AND THE JOB STATES BOTH FIGURES.** Past the apron the take is the caravan's rate ARRIVING HOME
(above), and one note states the crew curve's take AT THE WORKING
(`HudDepositVocab.DEPOSIT_TAKE_AT_SOURCE_FORMAT`, *Cut at the working: 2.35 wood a turn*). The curve
still drives the deal, the chart's draw and the stepper cap at the source.

### ⛔ `max(rungFloorFraction, floor)` — ONE COMPOSITION, IN ONE NAMED FUNCTION

**`HudDepositVocab.composed_floor` is the only place in this client the two floors are put together**,
and everything downstream reads the model's own `floor` back through `_live_floor` rather than
composing the pair a second time. The rung's floor is `1 − recovery_fraction` — what the standing rung
cannot reach — and the crew's is the dial; both are *an amount left standing*, so a crew stops at
whichever is GREATER.

⛔ **ADDED, THEY DOUBLE-COUNT ON EVERY RUNG.** `extraction:gathering` strands 85% of a rock body, so a
sum would draw a gathering crew stopping 85% of the seam short of where it really stops — at every
dial position, on the one ground where the composition is not a no-op. **Every FORESTRY rung recovers
`1.0`**, so the `max` is the identity on the branch that most obviously has the dial and load-bearing
on the renewing extraction ground beside it; `_scatter_working` in the harness is that fixture.

`DrawerComposeController._deposit_chart_model` composes it once per render and once per live drag, and
feeds the result to `floor_chart_model` — which is what hands it to `project_stock`, to both crew
targets, to the verdict and to `HudDepositVocab.room_next_turn`.

#### ⛔ AND THE CREW'S HALF IS DISCARDED WHERE THE GROUND NEVER RENEWS — THIS MIRRORS THE SIM

`composed_floor` returns `rungFloorFraction` ALONE on a working that does not renew, which is
`extraction::deposit_effective_floor`'s own `if regrowth_rate <= NEVER_RENEWS` arm read back. A floor
protects REGROWTH: stock left standing on a renewing seam is next year's harvest, and on rock it
protects a future that does not exist — so it is not a conservation choice at all and must not bind.
**The two must move together**, and a client composing a floor the sim discards is the divergence that
renders as WRONG NUMBERS rather than as an error.

⛔ **AND IT BINDS IN PRACTICE, ON EVERY STONE WORKING.** A finite seam is offered no dial, so the job
passes `SourceForecast.DEFAULT_HARVEST_FLOOR` — 0.5, the value an omitted command token resolves to
sim-side — which sits ABOVE `extraction:quarry`'s own 0.15 and so won the `max`. The chart was never
the casualty (none is drawn); what under-reported was everything else fed from this one place — the
take, `stated_runway`, the useful-cutter cap, the two crew targets and the cap note. On a quarry worked
below half its body the room composed to NOTHING, and the client quoted a take of zero and a cap of
nobody on ground the sim would work for another fifty turns.

⛔ **THE FORK IS `renews()`, i.e. THE PUBLISHED `regrowth_rate`, WHICH IS THE RUNG-SCALED ONE — AND
THAT IS EXACT RATHER THAN CONVENIENT.** The sim asks the question of the GROUND's rate, un-scaled by
`regrowthMultiplier`, because *a rung scales a rate, it does not make the ground finite*. The wire
carries only the scaled product, and the un-scaled rate is **not** recoverable from it — but the two
PREDICATES are identical, because `intensification`'s config validation refuses any rung whose
multiplier is below `REGROWTH_UNCHANGED` (1.0). A never-zero multiplier makes `ground × multiplier > 0`
true exactly when `ground > 0`, and rock's own rate is `0`, so `0 × anything` keeps a quarry finite
however the ladder is tuned. **The day a rung is allowed to multiply by nothing, this reading breaks
silently** and the un-scaled rate has to reach the wire — a wood whose current rung multiplied by zero
would then read as finite and lose its dial.

⛔ **THE TEACHING LINE IS THE ONE READING TAKEN AT THE PLAYER'S FLOOR INSTEAD.** `systems::labor`'s
`Extract` arm passes the ROW's own floor to `intensification::learn_multiplier` and reaches the rung's
floor only through the workability predicate (`reachable_before`), so a line composed at the max would
promise a gathering crew ×1.70 for a dial they set to zero.

**The renews condition above leaves that untouched, and doubly so.** The line takes
`SourceForecast.clamp_floor(floor)` — the raw dial — so it never consulted the composition in the
first place; and it is stated only where the chart model is `known`, which a finite working never is
(a quarry publishes an all-zero curve, so there is no projection to walk). The teaching line is a
RENEWING working's readout, and on renewing ground the composition is byte-for-byte what it was.

### ⛔ THE ROOM IS THE DIAL'S, AND ON A FINITE SEAM IT REPRODUCES `reachable`

`HudDepositVocab.room_next_turn` is the shared `escapement_room_next_turn` asked of a working — this
turn's growth first, then what stands above the COMPOSED floor — and it is what the take, the
max-useful cap and the readout are all measured against, so none of them can be struck at a different
point on the dial. `reachable` on the wire is the sim's reading at the floor LAST turn's crews worked
to, which is the wrong number to cap a composition with.

**On a finite working the two are the same figure by ARITHMETIC rather than by a branch**: rock's curve
is all zeros, so the growth term is nothing and the room is `stock − rung floor × capacity`, which is
`extraction::deposit_reachable` at a crew that named no floor. What still reads `reachable` is the
RUNWAY, whose numerator it is.

### ⛔ A FINITE SEAM STATES A VERDICT AND A RUNWAY, A CHARTED ONE DOES NOT

A finite seam's chart model is not `known` (a quarry publishes an all-zero curve), so the job's notes
carry `HudDepositVocab.deposit_verdict` and `runway_aside` in its place (`JobModel._notes`). A charted
working carries the floor sentence and the teaching line, and the verdict only as the overdraw note's
hover.

⛔ **THE `renewable` NOTE ON THE YIELDS IS THE SAME FORK.** `YIELD_MODEL_RENEWS` is the gate, so a
quarry never reads `1.20 STONE RENEWABLE`; **its absence means `true`, which is a structural fact
about the two food webs rather than a fallback**.

**The next step's take** is the crew curve's **`next_rung_take`** at the stepper's crew (issue #663),
stated on the job's `Improve` list (`HudDepositVocab.deal_value`) — see "THE CREW CURVE" below. It is
absent while the curve is in flight, where the reply names no `next_rung` (the top of the branch), and
where the row prices the next rung at `0`.

### A stone working's stepper is the digger count

The sim works a seam that never renews (`HudDepositVocab.renews` false) with exactly its Max in heads,
so a Max of 0 staffs nobody. On such a working the stepper's floor is `HudDepositVocab.DIG_CREW_MIN`
(one: `−` greys at 1), its upper bound is still the band's working-age people, and `deposit_facts`
raises a seeded 0 to one (`raise_deposit_max_to`). `ui_preview` chapter `workings`, states
`workings_dig_crew` / `workings_wood_max`.

### The load waiting at a dig site

A slow dig fills a whole pack before its first stone lands home, so the stone sits at the site. An extract
row with a caravan (`pack_units > 0`) states it through `HudWorkVocab.dig_load_line`:
`8 of 13 stone in the load · home in 6 turns`, drawn as a line of its own on the Work tab's workings row
(`DIG_LOAD_LINE_META`, one party line of extra height) and among the notes of a worked deposit job.
The load is floored and the pack rounded to whole units. `load_home_in` 0 (no landing within the sim's
horizon) drops the `· home in N turns` clause, and so does a pack already on the road (`next_load_home_in > 0`),
whose countdown is the row's one load line (`Load in N turns`). A row with no caravan draws no line.

### ⛔ THE CREW CURVE — THE TAKE AND THE DEAL ARE THE SIM'S, AT THE STEPPER'S CREW

Issue #663. The job asks `ForecastQuery.KIND_DEPOSIT_CREW_TAKE` (`QueryCommand.deposit_crew_take`,
`bridge/query.rs`, on the seated link) and is answered with one row per crew `1..=max_workers`:
`take`, `armed_workers` and `next_rung_take`, beside `held_rung`, `next_rung` and `in_range`. The
hunt job's `HuntCrewTakeQuery` is the precedent and the seam is the same one. The row's `take` is
capped by the crew's carry near and far alike, as the hunt's is, and the client does no arithmetic on
it. `armed_workers` is the crew's WHOLE kits — the same count a committed row publishes as
`kitWorkersHolding` — and the job does not read it (see "THE `N of M available` LINE IS THE HUNT'S").

| figure | read off |
|---|---|
| NEXT TURN | the row's `take` |
| the next step's take | the row's `next_rung_take` |

**THE ASK.** `_deposit_crew_take_ask` composes subject, key and payload once for the build and the
drag: the SUBJECT is band + working (`x,y:material`), the KEY adds the kit, the floor, the band's gear
and the band's POOL — never the composed crew, so a stepper tick re-reads rows the seam already holds.
The floor is the one the command would store: the dial on a renewing working, `FLOOR_MIN` on a finite
one. The crew term goes through `_crew_take_workers`, the hunt curve's clamp (the sim refuses above
1000 as `invalid_crew`). A band with no hands in its pool asks nothing and reads an answered, EMPTY
curve: no take, no gear line. The floor chart's live drag re-asks through `_drag_deposit_crew_take`
on the hunt drag's rate limit and members, and the live refill reads `_deposit_live_crew_view`.

⛔ **WHILE THE REPLY IS PENDING THE JOB STATES NO TAKE AND NO DEAL** — the hunt job's rule.
The take's place carries `HudDepositVocab.DEPOSIT_TAKE_PENDING` and the next step's take is absent; the
kit shortfall owes the curve nothing and reads the band's gear throughout. A refusal renders `HudComposeVocab.FORECAST_FAILED_FORMAT`, except
`unknown_deposit`, the one token with its own sentence (`DEPOSIT_TAKE_UNKNOWN_DEPOSIT`) because it is
a state of the ground rather than a client bug.

⛔ **`in_range` IS A FLAG, AND NOTHING ON THE JOB READS IT.** The sim's curve no longer zeroes a
crew past the apron: a far working's rows carry the real take AT THE SOURCE in `take` /
`next_rung_take`, and `in_range: false` only says a work party carries it home. So no branch hides the
take, blanks the gear line, withholds the draw or disables the send on it — a far job reads the
curve exactly as a near one does, and the rate HOME comes from the work-party `extract` reply
(`_with_home_rate`), with the curve's take at the source stated beside it (see "AND THE JOB STATES
BOTH FIGURES").

⛔ **THE COMMITTED ROW'S `kitWorkersHolding` IS NOT READ BY THE JOB.** The curve answers every
stepper position, the committed crew included, so the job has one source per figure.

### ⛔ EVERY CREW-DRAW FIGURE IS THE CURVE'S TOO — THE WALK, THE PILLS, THE VERDICT AND THE CAP

`HudDepositVocab.curve_chart_model` is the overlay `_deposit_chart_model` returns through. The shared
`floor_chart_model` walks the stock at the bare `perWorkerBiomass × crew`, and its gear-bearing
`per_crew` path serves only a hunt (it keys on `body_mass`), so the deposit job recomposes over it
rather than changing the shared code. The overlay reads `curve_take_at(reply, crew)`:

| figure | composed as |
|---|---|
| the chart's projected series, `reached_turn`, `settled_fraction` | `SourceForecast.project_stock` with carry `ENGAGEMENT_UNBOUNDED` and engage = the row's take |
| *hold it after* | `curve_crew_reaching(reply, regrowth at the floor)` — the smallest crew whose row takes the growth |
| *clear it now* | `curve_crew_reaching(reply, room next turn)`, never below the crew whose walk reaches the floor |
| the *clear it now* floor | `_curve_crew_that_reaches` — the smallest crew in the curve whose own walk reaches the floor (the verdict that once also read it is retired) |
| the stepper's useful cap | `curve_useful_cutters` — the smallest crew reaching the curve's best take; `CUTTERS_UNCAPPED` when no row in range plateaus |
| the `now → after` pair | `after` = `min(take, regrowth at the floor)` |

**A ROOM-CAPPED ROW IS STILL A SAFE LIFT.** The row's take is `min(lift, room next turn)`. Below the
room it IS the lift; at the room it clears to the floor on the first turn either way, so a walk fed
the capped take reaches the floor on the same turn one fed the lift would.

⛔ **WITH NO CURVE, THE DRAW IS WITHHELD — NEVER THE BARE RATE.** Pending or failed, the
model carries `CHART_DRAW_WITHHELD_KEY`: an empty `series`, no `reached_turn` and
both crew targets at `NO_CREW_ANSWER`. The
chart shows the stock and the regrowth for the moment the reply takes. The cap falls back to the
band's pool alone.

**WHAT STILL READS NON-CURVE INPUTS, AND WHY EACH IS HONEST:**

- the chart's STOCK, FLOOR and REGROWTH line — no crew is in them.
- `_deposit_floor_takes`, the preset buttons' hover — room above each preset, no crew in it.
- the teaching note — the learn multiplier at the floor, not a take.
- the finite seam's runway aside — the sim's seeded assignment rate or its published
  `turnsRemaining`, never a client-side rate.
- the finite `deposit_verdict` — about reach, not about a crew's draw.

⛔ **THE WORK BOARD AND THE MAP OVERLAY READ THE SAME CAP, OFF THE ROW.** Neither holds a curve per
row, so the sim publishes the plateau on every committed `extract` row as `LaborAssignment.
usefulCutters` (decoded as `useful_cutters`): the smallest crew in `1..=pool` whose geared take reaches
the curve's best, at the row's own kit and floor — `curve_useful_cutters`' rule, with the job's own
pool. `HudDepositVocab.published_useful_cutters` reads it for the roster row
(`BandPanelController._workings_roster_max_useful`, through the band's own `extract_assignment_of`) and
for the overlay's overstaffed flag (`BandOverlayRenderer`). The pool while the take is still rising
needs no mapping — no hand on the row can exceed it — `CUTTERS_BARREN` arrives as `1`, and `0` (*does
not apply*) reads as `CUTTERS_UNCAPPED`. **There is no client quotient over the bare
`perWorkerBiomass`**, so a geared crew is measured against one ceiling on every surface.

**A working's crew is the sim's (#871)**: no control clamps a crew. The job's forecast crew for a
working the band does not yet cut is the curve's useful cutters (`curve_useful_cutters`) held to the
pool and the player's Max; `source_crew_pool_extract` (`effective_idle` plus the crew already there) is
that pool (`labor-ui.md` → "STAFFED SOURCES ON THE COMPOSE SHEETS").

### ⛔ THE CREW NOUN IS PER BRANCH, NEVER PER RUNG

The `Harvesters` rule (`labor-ui.md`): *a build in flight does not move the noun*. A crew cutting a
coppice is still `Foresters`, and a second word would be the plant web's retired `Foragers`/`Tenders`
fork arriving on a third branch. `BRANCH_CREW_NOUNS` / `BRANCH_COMMIT_VERBS`
are flat tables, each answering one question.

### ⛔ THE CAP IS THE SMALLER OF THE BAND'S HANDS AND WHAT THE WORKING CAN USE

A hand beyond the crew curve's plateau carries nothing home, so the `+` must not offer it —
`HudDepositVocab.curve_useful_cutters` over the reply, with `CUTTERS_UNCAPPED` while the curve is
pending, refused or out of range, which leaves the band's own pool as the only ceiling. The forage
job's max-useful rule, read off the sim's gear-bearing rows rather than a bare quotient. The Work
board and the map overlay read the same rule off the committed row (`published_useful_cutters`, above).

⛔ **THE RATE IS `DepositState.perWorkerBiomass`, NOT THE CATALOG'S `yieldPerWorkerTurn`.** They are
the same number for the rung the working STANDS on, and the wire one is published for
`build_work_per_worker_turn`'s reason: the sim writes worker output as a sum of terms, so a client
reading the config's figure goes stale in silence the day a second term lands. The DEAL row no longer
reads the catalog rate either: it prints the crew curve's `next_rung_take`, for the same reason one
rung up.

**AND IT IS RESOLVED BEFORE THE CHART** — the forage job's own load-bearing order. The chart and both
crew targets are read against a CREW, and reading them against a count the stepper is
about to clamp away makes the job draw a chart for a crew it then refuses to show.

## THE LADDER — the deposit branches' two tracks, on the Work tab

⛔ **HOSTED ON THE WORKING'S OWN WORK-TAB ROW** (the Groundwork section), where the plant and animal
ladders are opened from a work row's `⌃`. So the row carries the identical mark — the chevron plus the next rung's own policy glyph —
and it opens the identical `RungCardController` card through the identical `RungLadder.build_track`.

⛔ **THIS IS NOT roads.md's ROSTER RULE BEING BROKEN.** That rule forbids **a stepper, a crew count
and a kit picker** on a ROW, because a per-row worker count would re-introduce the per-tile work row
`docs/plan_standing_upkeep.md` §4.13b retired. A declaring mark is none of the three: it names no
crew, staffs nobody, and opens the card `cultivate` and `sow` are ordered from. **The per-row
prohibition is asserted** — `band_panel_preview` scans the ROWS for the stepper's own `−`/`+` faces
and for the road roster's `✕`.

`RungLadder.deposit_track` is `route_track`'s SIBLING, not a widening of `track`: that producer takes
a labor `kind` and a prefixed forecast source dict, and a working has neither. It emits `track`'s own
`ROW_*` shape into the SAME renderer, which is what keeps one rung reading one way on every card.
Three of the six original states are unreachable here structurally — `path` and `target` name legs of
a queued entry, and a deposit publishes membership (`is_queued`) rather than a destination.

### ⛔ THE FREE FLOOR RENDERS AS A FACT, NOT A PRICE OF ZERO

*THE SHAPE IS THE STATEMENT: a button is a CHOICE, and a banked rung, the rung you stand on and an
unmet prerequisite are all FACTS.* A working standing on `forestry:deadfall` reads `where you are` in
the live ink — a `Label`, no price, no `0 work`, no `free`, no disabled control. The road branch
already deleted its prose versions of this (`"free — nobody keeps a path"`) as *"four lines of prose
to say that the commonest road in the game costs nothing and does nothing."*

**A verbless rung ABOVE the standing one takes the seventh state** (`STATE_UNORDERED`) and SUPPLIES
its own word: `HudWorkVocab.RUNG_TRACK_STATE_GROUND_GIVES` (*the ground gives it*), because
`RUNG_TRACK_STATE_WORN_IN` is the route branch's traffic metaphor and describes nothing that happens
to a deposit. **The state enumeration is still ONE table** — which is why the word lives in
`HudWorkVocab` beside the other seven — and what differs per branch is which word the PRODUCER puts on
the row; `_row_face`'s own fallback for that state stays the route branch's.

### ⛔ A PRICED ROW QUOTES NO TURNS

`250 work · 1.50/turn upkeep`, and the material aside `+ 8 wood to raise it` beneath it through the
SHARED `_build_price_asides`. **No estimate**: it would be divided by a crew that may be on another
job entirely — the route branch's own finding, arriving here before it could ship. The two figures a
row states are the ones no crew moves.

**A row being BUILT is the one exception**, and it quotes the SIM's chained countdown
(`build_value` → `DetailFormat.build_countdown_value`, the five sentinels a patch, a herd and a road
all publish) rather than an estimate of this client's. `0%` there is the receipt that the press
landed, which is what makes a working `quarry` distinguishable from a failed one.

**The stall clause is DERIVED here, not published.** A deposit row carries no per-turn material draw
of its own, so `_build_price_asides` weighs the band's shelf against the pile exactly as a pen's
hurdles are — the plant and animal branches' path, not the route branch's.

### The gates, keyed on the RUNG and not on the verb

⛔ **BOTH free floors declare no verb**, so a verb-keyed table would hold two entries spelling `""`
and could not tell a deadfall from a stone scatter. A refusal is a `{kind, short, long}` record in the
route branch's own shape (`HudRouteVocab.GATE_*_KEY` — one record shape for every branch), and the
PRIORITY is per branch (`HudDepositVocab.GATE_ROW_PRIORITY`).

| # | gate | row says | hover says |
|---|---|---|---|
| 1 | **nobody declares it** — `verb == ""` | *(the state's own word)* | the ground already offers this; there is nothing to order. **Stated ALONE**, the loop `continue`s past every other gate |
| 2 | ⛔ **the SITE** — `minDepositCapacity` above this tile's `capacity` | `too small` | `Wants ground holding 100; this one holds 70.` |
| 3 | ⛔ **the CREW** — nobody on the working | `no crew` | `Nobody is on this ground. Put %s on it before you order a rung.` (`GATE_LONG_NO_CREW_FORMAT`, the branch's crew noun in the `%s`), with `GATE_LONG_NO_CREW_UNNAMED` — *"Put a crew on it"* — as the arm where no noun resolves |
| 4 | **the craft** — `unlockKnowledge` below `KNOWLEDGE_COMPLETE` | `needs Quarrying` | the live %, plus the learn-it-from remedy where a rung on this branch teaches it |
| 5 | **the ground** — `requiresRung` above the standing rung | `needs a felling` | `Needs a felling first.` |

⛔ **THE SITE GATE IS NEW TO THIS BRANCH** — the route branch has no placement rule at all — and it is
the whole of *you cannot quarry just anywhere*: it is what refuses a quarry on a 70-unit periglacial
scatter. **BOTH figures are published**, the threshold on the catalog and the capacity on the working,
so nothing here transcribes a rule the config owns.

⛔ **AND IT OUTRANKS THE CRAFT.** It is the one refusal here that no amount of learning or standing
will ever close — this ground will never take a quarry — so telling a player to go and learn Quarrying
for a 70-unit scatter is wrong advice. The GROUND gate sinks to LAST for the route branch's own
reason: it names a rung the track is already displaying one line up.

⛔ **THE CREW GATE IS THE ONLY REFUSAL ON THIS CARD WHOSE CAUSE IS NOWHERE ON THE SURFACE IT IS READ
FROM.** `queue_build_on_working_bands` filters `workers > 0` — `cultivate`'s shipped rule applied
unchanged, and the sim helper is not touched — so a working held at `felling` with its cutters pulled
off cannot be `coppice`d until somebody is put back on it. And the roster lists a 0-crew working (one
is still held and still owes, which is the whole reason the pool exists), so **the ladder opens on
that state in one click**. The roads.md per-row prohibition forbids a crew count on the row it is
opened from and the job that staffs the working is on another surface, so without the gate every
rung refuses with nothing anywhere near the card saying why.

⛔ **IT SITS BELOW THE SITE GATE AND ABOVE THE CRAFT**, which is the site gate's own argument read
twice. A 70-unit scatter will never take a quarry however many diggers stand on it, so *put diggers on
it* is wrong advice there and the SITE keeps the row. A craft, by contrast, is the branch's long game
while this bites TODAY and closes in one gesture — and it is the one refusal a player cannot see the
cause of from here, the craft's own progress being on the knowledge screen.

**THE REMEDY NAMES THE BRANCH'S OWN CREW NOUN**, lowercased into the sentence: *put foresters on it* on
a wood, *put diggers on it* on a rock, off the same `BRANCH_CREW_NOUNS` table the job reads. A branch this client has never heard of takes the unnamed form (*a crew*) rather
than printing a blank — the craft gate's own named/unnamed pair, one gate over.

**IT IS A FACT ABOUT THE WORKING RATHER THAN ABOUT THE RUNG**, so every ordered row carries the
identical refusal and the card reads as one statement; it is appended per rung anyway, the gate record
shape being per rung. The **free floor is untouched**: gate 1 declares no verb and `continue`s past
every other gate, so a rung nobody orders is never refused for want of a crew to order it with.

⛔ **THE CREW IS THE TAKE CREW, PENDING-AWARE, AND IT IS A REQUIRED PARAMETER** on both
`RungGates.deposit_gates` and `RungLadder.deposit_track`. A `deposits` row publishes no crew —
membership is the band's own `extract` row on the `(tile, material)` pair — so a defaulted argument
would be this client guessing at the one input it cannot read, and the roster's own membership filter
and this gate would then answer differently about the same working. `effective_extract_workers` is what
every caller resolves it through, and pending-aware is the CORRECT reading rather than merely the kind
one: `handle_assign_labor` mutates the band's `LaborAllocation` the moment the command arrives, so a
crew staffed this frame is a crew the verb sent next frame will find.

⛔ **THE CRAFT'S REMEDY NAMES THE RUNG THAT *TEACHES* IT, LOOKED UP THROUGH `earnsKnowledge`** — never
`requiresRung`. The two coincide on the five shipped rungs, which is exactly why reading the wrong one
looks correct; a gate reason is a REMEDY, so naming the wrong rung sends the player to stand on the
wrong ground. `""` — nothing on this branch teaches it — drops the remedy clause entirely, that being
a real state.

### THE PRESS — `build <verb> <faction> <x> <y> <material>`

The row's press emits the rung's verb through the existing improvement path
(`BandPanelController.improvement_requested` → `Main.format_improvement`) and carries no
`pending_entity`, the declaration landing on the working's own build meter rather than on the row's
crew — the road job's relay shape.

⛔ **THE MATERIAL IS THE POINT.** A working is keyed on the `(tile, material)` PAIR because one hex holds
two — a wooded highland holds timber AND rock — so a declaration carrying the tile alone raises the
OTHER working's ladder, and the resulting line parses perfectly. So the pair is refused in
`format_improvement` on `IMPROVEMENT_NO_MATERIAL`, and `_emit_deposit_declaration` reads the PAIR off
the `deposits` row itself (`tile_of` / `material_of`) and returns on `MATERIAL_NONE`.

**`command_guard` can only see a missing material, not a wrong one**, so the click path's claim is
`band_panel_preview`'s: it finds the rock's `⌃` by its own `(tile, material)` handle, presses the
ladder row it opens, and asserts the emitted line by EQUALITY.

**THE PRESS CLOSES THE CARD AND NAVIGATES NOWHERE**, which is the road ladder's press with its second
half dropped rather than a departure from it. That press ends on the acting band's Work tab because
the card it is made from floats over the map and the queue it joins is a panel away; this card
is anchored to a row of the Work tab's own Groundwork section, so the board the declaration lands on is
already the surface under the card and a `show_work_tab` would re-render the zone the player is looking
at to put them where they already are.

⛔ **NO `assign_labor` RIDES WITH IT.** This band demonstrably works this working — that is why the
Work tab lists it — which is the whole of the sim's *an improvement command reaches only bands already
working the source* rule. The one state where that is not enough is a working held at ZERO cutters,
and the CREW gate is what states it (above).

## ⛔ A WORKING IS A SITE ROW

`docs/plan_site_crews.md`. A working is kept by its own `extract` crew before it cuts.

**Membership is the band's own `extract` row** (`extract_assignment_of`), the `deposits` row supplying
the state, because a working publishes no keeper: it is held by the band that WORKS it. **A row held at
ZERO cutters still counts.** Untouched ground is never listed. Rows sort by distance ascending,
tie-broken by TILE and then by MATERIAL, so a wooded highland's two rows cannot swap frame to frame.

The Work tab's GROUNDWORK section draws one row per held working
(`BandPanelController._build_extract_row`), after the section head `GROUNDWORK`:

It is a harvest row's shape on the same frame (`_site_row_shell`), so its icon, title and strip sit
in the site rows' columns:

- **Line one**: the material's mark (`FoodIcons.for_material`), the name `Wood · 2 tiles SE` in one
  INK (`WORKINGS_ROW_NAME_META` — no longer a jump link, and never followed by the rung), the site's
  keeping mark (`⚠` kept < owed, `ⓘ` tools short) and the `⌃` that opens the ladder track. The row's hover is `_workings_roster_tooltip`.
- **Line two**: the rung the working stands on — `Coppice`, `Gathering` — and nothing else; covered
  keeping says nothing and no head count is stated (`band-city-panel.md` → "A site row is four lines").
  The keeping mark's hover is the whole-worker tending line.
- **Line three, the YIELD** (`_working_yield_text`, meta `WORK_ROW_ACCOUNTS_META`): what this band's
  crew took — its own `extract` row through `SourceForecast.source_yield_readout`, `+0.30 wood /turn`,
  only where the row `has_yield` — then `HudDepositVocab.deposit_row_qualifiers` (everything
  `deposit_row_value` says AFTER the rung: the build in flight, idle, over-cut or runway, the hazard),
  then the floor where the ground renews. Its ink is `deposit_value_color`, WARN on a hazard, and the
  row's stripe goes WARN with it.
- **Line four**: the `Priority` and `Build` pills, on a line of their own; a leader's row drops them. `EXTRACT_ROW_HEIGHT` is a
  site row's height with no party block; a far working's party block stays on the row's hover.
- **A click on the row opens the working's job** (`_open_source_sheet`). The row carries no `✕`.
- **The `Priority` mark, like a harvest or hunt row**: `work_priority <f> <band> <x> <y> <material>
  <level>`. A working is always addressed `<x> <y> <material>` — the bare tile is the PATCH on that
  hex (`band-city-panel.md` → "EVERY SITE VERB SPELLS ITS SOURCE ONE WAY").
- **A declared working build is the work strip's ladder chip** on its row (`HudDepositVocab.is_queued`);
  its hover is the build crew sentence off the `deposits` row's own `builders_staffed` /
  `builders_cap`, and the rung card the chip opens carries the in-flight row whose press stops the
  build with `unqueue` in the material form (`band-city-panel.md` → "THE BUILD CREW CHIP").
- **A crew of zero keeps nothing**, and the row's hover says so (`DEPOSIT_IDLE_TIP`).

## PUTTING A WORKING DOWN — `stop_labor`

A working raised above its free floor is a HOLDING, so `assign_labor … extract … 0` is not an undo: the
row, the bill and the meter's slow rot survive a crew of zero. What ends it is `stop_labor`, which the
job's `Stop` sends and which drops the row and its declared build through
`drop_holding_and_cancel_ring`.

`abandon_working <faction> <x> <y> <material>` is a server verb no control sends;
`Main.format_abandon_working` stays only because `command_guard` drives the server's grammar through
it. **`abandon` is the road's verb and does not reach a working**: `BuildSourceRef::target()` resolves
a tile pair to a forage source, so this client never sends it for one.

## THE CREWLESS READOUT — a crew of zero is not an absence of news

A working row at `0` cutters is **still billed**, and it goes back on its own. Both halves compose
client-side from fields already on the wire — **no schema change** — and nothing here derives a figure
the sim did not publish:

| the reading | the fields |
|---|---|
| this band has taken its hands off it | the band's own `extract` row (`effective_extract_workers`), never a `deposits` field |
| it is still billed, and by how much | `upkeepDemand` / `upkeepWorkersNeeded`, and `upkeepShortfall` where the pool is short |
| when it starts going back | `hasNeglectGrace` **before** `neglectGraceRemaining`, through the existing `reverting_value` |
| there is a rung to lose at all | `ladderPosition` / `upkeepDemand` — both free floors owe nothing and have no meter |

⛔ **THE `~104 TURNS` FIGURE IS NOT ON THE WIRE AND IS NOT COMPOSED.** It is the meter's whole bleed
to the free floor, which no published field states; what the client can honestly say is the GRACE
(`neglectGraceRemaining`, the countdown the sim does publish) and, where the bill is met, that the
working simply holds — billing — for ever. Approximating the rest here would be the client re-deriving
a number the sim already owns, which is this file's standing prohibition.

### `overstaffed` IS THE ONE WORD THREE WEBS SHARE, AND IT LIVES HERE

`HudDepositVocab.OVERSTAFFED_WORD` is `overstaffed` and `overstaffed_clause(workers, useful)` composes
`⚠ overstaffed` from it. **It carries no `DEPOSIT_` prefix, and the omission is the point**: `going
back` and `unopened` describe things only a working does, where a crew standing on a job with nothing
left for it is the same condition on a patch, a herd and a seam. The work board's row hover, the map
work overlay's `ATTENTION_OVERSTAFFED` row and the Groundwork row's value all come through
this one producer — two spellings would teach the player two marks for one state, the standing rule
`GATE_SHORT_NO_CREW` follows one section down.

The predicate is `SourceForecast.crew_is_wasted` (`workers > ceiling`, strictly) and nothing here
re-derives it. On the food webs the ceiling is the sim's `workers_needed` where published, with
`max_useful_workers` as the fallback. ⛔ **A working's ceiling is `published_useful_cutters` and never
`workers_needed`**: on an `extract` row that field is the take inverted and clamped into
`[1, crew]`, so it can never exceed the crew standing there and an overstaffed reading on it could
never fire. The standing summary on the working's row hover quotes the same number in its
overstaff note (`DrawerComposeController._overstaff_note_ceiling`). `labor-ui.md` → "The cap note and
the waste hazard are two questions of one ceiling" holds the predicate's own rules.

⛔ **`hazard_clause` RANKS THE TWO, IT DOES NOT JOIN THEM.** Its signature is
`hazard_clause(deposit, cutters = CUTTERS_UNSTATED, useful = CUTTERS_UNCAPPED)`: a working at risk
states `⚠ going back` and a working merely over-crewed states `⚠ overstaffed`, and where both hold the
LOSS is what the one-line cell spends itself on. A caller with no band in hand passes neither argument
and reaches the keeping question alone — both sentinels are the same `-1` the shared predicate reads
as *no claim*, so the defaults answer `""` for the waste arm without a branch of their own. The map's
work overlay deliberately does NOT use that ranking: a row has its own attention ladder, so it
asks the two questions separately and lets the ladder order them (`overlay-channels.md`).

**`deposit_row_value` / `deposit_value_color` therefore take a fourth argument**, `useful`, beside the
`cutters` they already take, and for the identical reason: a `deposits` row publishes neither this
band's crew nor this band's floor, so both arrive from the caller or not at all.

⛔ **THE ROSTER ROW DOES NOT GATE ON `workers_needed`, and the work board does.** The sim publishes
that field on all three webs now, and a work-board row's FACE states it in figures
(`SourceForecast.OVERSTAFF_NOTE_FORMAT`) — so the board suppresses the clause wherever the wire
answered, one condition getting one spelling. A working row's value states no such figures; the clause
is its only voice for the condition, so gating it here would delete the reading rather than de-dup it.

### ⛔ THE CLAUSE IS THE CREW GATE'S OWN WORD, AND `GATE_SHORT_NO_CREW` READS IT FROM THERE

`HudDepositVocab.DEPOSIT_IDLE_WORD` is `no crew`, and the gate's short form is now
`const GATE_SHORT_NO_CREW := DEPOSIT_IDLE_WORD`. A working with nobody on it is ONE condition — the
ladder refuses every rung on it and the Work row states it — so it gets ONE word; two spellings
would let one working read `nobody on it` on the row and `no crew` on the card it opens. It is also
SHORT for a measured reason: the value cell `clip_text`s against a control column holding two marks
now, and the clause that must survive is the HAZARD.

⛔ **THREE SILENCES, AND NONE MAY BE FLATTENED INTO ANOTHER.** `DEPOSIT_UNOPENED_WORD` is ground with
no working; `DEPOSIT_RUNWAY_IDLE` (*not being worked*) is the SOURCE's reading, i.e. nobody at all is
cutting it, so there is no rate to carry a runway forward on; `DEPOSIT_IDLE_WORD` is THIS BAND's
reading of a working it still holds. The last two can disagree — another band may be cutting the same
seam — **which is why the crew is an ARGUMENT and not a field**.

⛔ **THE BAND'S WORD REPLACES THE SOURCE'S RATHER THAN JOINING IT.** Where both would fire they are
two clauses spending the row on one silence, so `deposit_row_value` drops `DEPOSIT_RUNWAY_IDLE` and
keeps the reading the player can act on from this roster.

⛔ **`CUTTERS_UNSTATED` (-1) IS NOT A CREW OF ZERO.** It is the default on `deposit_row_value`,
`deposit_value_color` and `deposit_roster_tooltip`, and it is what the land's lines and every other
reader with no band in hand gets: a surface that cannot say whose hands are on a working must not
announce that nobody's are. The WORKINGS ROSTER is the one surface that can state the count, and it
passes `_workings_roster_cutters` — the same pending-aware reader the CREW gate takes.

**The hover's idle line is composed only where the working OWES a bill** (`owes_keeping`). On either
free floor there is nothing being spent, so there is nothing to say — the *no row for the absence of a
bill* rule, one register in. `deposit_roster_tooltip` therefore reads: the §7 take pair or the runway,
`Holding it: <bill>`, the idle line, then the countdown.

## THE `extract` LINE PASSES TWO GATES

`sim_runtime::command_text`'s grammar and the server's own `handle_assign_labor`: the native bridge
parses a line with the grammar BEFORE it sends, so a shape missing there is refused locally with
nothing failing anywhere.

- **`extract` is a TARGETED grammar of its own** — `extract <x> <y> <material> [floor] <workers>` —
  and **the material is not optional**: one tile can hold two workings, so a line naming only the tile
  names neither. It rides the **`species` token**, which is where the sim's own `extract` arm reads it
  from. **The FLOOR follows it in forage's own position** (issue #650), a validated NUMBER at
  `Main.FLOOR_COMMAND_DECIMALS` — never `str(float)`. **The kit rides the tail as `kit <id>`** (issue
  #663), after the worker count.
- ⛔ **THE FLOOR TOKEN IS SENT ONLY WHERE A DIAL WAS OFFERED, AND THE LINE THEREFORE HAS TWO SHAPES.**
  A finite seam has no dial, so there is no floor the player named — and sending the job's default
  anyway writes a conservation choice onto a row where nobody made one, indistinguishable in the
  field from a player who chose 50%. **It is the SILENCE the sim forks on**: `server::unnamed_deposit_floor`
  answers `STRIP_IT_BARE` on ground at `NEVER_RENEWS` and `DEFAULT_ESCAPEMENT_FLOOR` everywhere else
  (`core_sim/src/bin/server.rs`), a fork that was unreachable for as long as the client always spoke.
  The client asks ONE predicate — `HudDepositVocab.renews(deposit)`, the same one that
  decides whether to offer the dial, never a second reading of it — and `SourceForecast.FLOOR_UNNAMED`
  carries *no floor was named* through the payload as a sentinel outside `0..1`, which no dial value can
  collide with.

⛔ **THE JOB'S KIT SELECTION RIDES THE COMMAND, and a picker whose answer the line dropped would be
worse than none.** The job's send passes `ComposeState.deposit_kit_id()` into
`_emit_assign_labor`, and `Main.format_assign_labor`'s `extract` arm appends `_kit_token` after the
worker count (issue #663). `HudBandLaborState.default_kit_id` answers the wire's job-level `default_extract_kit_id` for `JOB_EXTRACT`
explicitly rather than by fall-through: falling through would mark the HUNT kit as this job's default.

⛔ **THE TOKEN IS OMITTED AGAINST THE WORKING'S OWN DEFAULT, NEVER THE JOB'S.** An `extract` line with
NO `kit` token means *the working's own derived kit* to the sim (it stores the rung's `default_kit_id`
itself), so `Hud._emit_assign_labor` passes the `deposits` row (`HudBandLaborState.find_deposit`) to
`KitRoster.default_kit_for` as the payload's `default_kit_id` — the hunt row's herd-first rule, for its
reason. Measured against the job's `none` instead, `_kit_token` would omit the token for a player's
deliberate bare-handed pick and the sim would put the axe back in their hands. `kit none` is therefore
the one selection an omitted token could get wrong, which is why `command_guard`'s third `extract`
drive sends it.

⛔ **THE `N of M available` LINE IS THE HUNT'S, WITH NOTHING SPECIAL FOR A WORKING.** An extract row
claims its WHOLE kit wherever it works — the Sled kit is a sled, the Woodcutting kit a sled AND an
axe, the Stone kit a sled AND wedges, on every rung — so `KitRoster.shortfall_line` reads it exactly as it reads spears and sled:
complete outfits, the scarcest of the kit's items, against the crew being composed, with the band's
committed row on the working (`HudBandLaborState.extract_assignment_of`) handed in so its published
`kitWorkersHolding` answers for the committed crew. A band holding sleds and no axe fields ZERO
Woodcutting kits and the line says so.

**`command_guard` keeps the two enumerations in step**: `extract` is a targeted drive in three shapes
(floored, unnamed, and floored with a `kit` tail), and `quarrywork` is on
`RETIRED_ASSIGN_LABOR_ROLES`.

## Tests

`ui_preview`'s `workings` chapter (`tools/ui_preview/chapters/workings.gd`) walks the land's rows, the
working's job and the ladder producer. It pushes its own rung CATALOG **and its own knowledge ROSTER**
through the real ingest (the deposit crafts are absent from the shared `fixtures_knowledge.gd` ladder),
stages its own band, and hands the hex back bare on the way out; an EMPTY `deposits` array there means
the ground holds nothing.

⛔ **THE CHAPTER STAGES ITS OWN BAND ON THE WORKING'S OWN HEX (`_band_at_the_working`).** The roster it
inherits is whichever one the previous chapter left, and a band with no idle worker clamps the crew to
0, which renders a perfectly ordinary job with no take. `BandFx.band_fixture()` camps far outside its
`work_range`, so the far-party states alone use `_band_beyond_reach`.

⛔ **THE FIXTURES CARRY THE ESCAPEMENT FOUR AT THE SHIPPED CONFIG FIGURES**, and the curve is built the
way the SIM builds it (`_deposit_regrowth_samples`), so rock's samples come back all-zero.
`_scatter_working` is the one fixture where the `max` composition is not a no-op: it renews, so it is
offered the dial, and it stands on a rung that strands 85% of the scatter.

**The LADDER's row states are asserted over the PRODUCER**: the SITE gate on a 70-unit scatter, the
CRAFT gate, the CREW gate as an A/B over one working, the free floor as a FACT, a priced row quoting no
turns, and a row mid-build quoting the sim's countdown. Every other ladder claim states
`LADDER_CUTTERS`, since the crew gate refuses every ordered rung on a working nobody holds.

`band_panel_preview` (`_assert_the_workings_roster_names_its_workings` and the frames
`band_panel_workings_roster` / `_track` / `_track_no_crew` / `_walked_away` / `_overstaffed` /
`_craft_gated`) covers the Work tab rows and the track opened from them: membership, sort, the name and
value cells, no stepper on any row, the gates, and the emitted `build quarry …` line by equality.

⛔ **THE CARD IS A `PopupPanel`, i.e. a `Window`, so a `Control`-rooted finder walks straight past
it.** Its rows are read through the `_rung_track_states` / `_rung_track_faces` pair, which recurse
through the Window.

⛔ **THE HOVERS ARE ASSERTED AS TEXT AND CANNOT BE RENDERED HERE.** Godot's tooltip delay runs on the
scaled clock and the harness holds `Engine.time_scale` at 0.

`command_guard` drives `abandon_working` through `Main.format_abandon_working`, and its Rust half
classifies it `PlaceAddressed`.

## THE TILE-SOURCED BRANCHES — monument and storage pit, and every `source_kind == "tile"` branch

Belief's `gathering_ground → monument` (verb `raise`, lesson `ritual`, `min_belief`) and food stores'
`unstored → storage_pit` (verb `dig`, lesson `storage`) are improvements standing ON a hex that a crew
keeps. The client path is the deposit path's shape, generic over the catalog: **no code names a branch,
a verb or a lesson** — `HudTileVocab` filters the catalog to `source_kind == "tile"` and every noun, verb,
cost and gate is read off its rows.

| surface | what it does |
|---|---|
| the land's rows and the panel's columns (`DrawerComposeController.tile_branch_models`, read by `SubjectDrawerController._append_tile_branch_rows` and `LandPanelController`) | one row per OFFERED tile branch, and **the column opens the store's job** (`land-panel.md` → "A store's job"). A branch whose site term is belief is stated by the `Sacred site` row; any other branch gets a row keyed by its catalog display name (`Food stores`) valued by the rung the tile stands at (`No store` / `Storage pit`, `HudTileVocab.standing_rung_name`); both carry the hex's crew. A branch is offered when its first buildable rung's unlock lesson is known **or** the tile already holds an improvement or crew of it (`HudTileVocab.is_offered`), so a fresh hex carries neither. The column opens where a band can staff it and the tile meets the site term (`_tile_build_available`); a tile failing the site term keeps the row as a **plain readout** whose hover carries the reason (`HudTileVocab.refusal_hover`: `No dead are buried here` / `Too few dead are buried here`, then the long sentence, worded by the TERM `min_belief`, never by the branch). A tile that is no own band's sacred site has no `Sacred site` row at all |
| the store's job (`open_tile_job`, `JobModelStore`) | `Build` on bare ground, or what stands; no crew count, since the game sends the workers. Commands and rules: `land-panel.md` → "A store's job" |
| the step card (`RungCardController.open_tile_track` → `RungLadder.tile_track`, gated by `RungGates.tile_gates`), opened from the Work tab's tile row chip (the same `strip_handlers` call) | the shared rung card. Gates in `HudTileVocab.GATE_ROW_PRIORITY` order: the **site** (`min_belief` against `tile_info.belief`), the **crew** (`No crew works this tile. Adding one starts the build…` — met by a band HOLDING a tile row on the hex, confirmed or pending, at any Max: `HudBandLaborState.tile_rows_held` is the gate's one input at every caller — the Work-tab chip, the store job, the land's `holds` test. A tile row's `workers` is the sim's STAFFED count and a tile improvement has no take, so it stays 0 until a build is declared; gating on it deadlocks the press that declares one. The sim admits a held `LaborTarget::Tile` row. `tile_crew_total` is that staffed count and feeds only the crew figure shown, never a gate), the **lesson** (named from the knowledge roster), the **rung beneath**. **The stone pile is an amber stall aside beside the cost, never a refusal** (the sim stalls a dry store). A press emits `build <verb> <f> <x> <y>` through `Main.format_improvement` (the catalog's `tile` source kind), with no `pending_entity` |
| the Work tab's tile row (`BandPanelController._build_tile_row` / `_put_tile_ladder_chip`) | the strip's ladder chip, off `RungGates.tile_rung_ready` (the crew refusal forgiven, as on a working) or the declared build. **The row IS the order**: adding a tile crew row on a bare tile declares the branch's first rung itself (`dig` / `raise`), so a held row at the root rung is already building and the rung card's press is a valid no-op. The queued chip's percent is the improvement's wire `build_fraction` (`HudDepositVocab.build_fraction_of`, read off the row's `site_of` duplicate). **The row's marks are the built rung's art**: the icon slot is `HudSprites.for_mark(HudTileVocab.branch_mark(ladder, branch))` (stamped `HudWorkVocab.TILE_ROW_MARK_META`) and the chip face is the same art beside the percent (`building_sprite` / `ready_sprite` on the strip row → `WorkStrip.M_LADDER_MARK`; a `TextureRect` in the chip's face, since the chip is a `PanelContainer`, not a `Button`). `HudTileVocab.RUNG_MARKS` keys the art by the catalog's rung wire key (`food_stores:storage_pit` → `storage_pit`, `belief:monument` → `monument`); a rung with no entry keeps the verb glyph (`▼` / `▲`) in the chip and an empty icon slot. **The strip's STANDING-RUNG mark** (the harvest rows' rung-held slot, left of the chip) is filled by `BandPanelController._put_tile_standing_mark`: when the held rung (`current_rung`) is above the branch root and has a `RUNG_MARKS` entry, the row carries `rung_glyph` (the verb glyph, the fallback), `rung_sprite` (→ `WorkStrip.M_RUNG_ART`) and `rung_tooltip` (`HudWorkVocab.WORK_ROW_RUNG_TILE_TOOLTIP_FORMAT`, `Storage pit — built on this ground.`). `WorkStrip._add_rung_mark` then draws a `TextureRect` (`WORK_ROW_RUNG_WIDTH` square, hover on it, `WORK_ROW_RUNG_META` stamped on it) instead of the glyph `Label`; at the root rung there is no mark, only the blank stamp on the marks run. The mark stays while a later rung is queued, the chip carrying the build.**A built store states its contents on line three** (the yield line's slot, under the rung line; a tile row draws no pill line, so the fixed `EXTRACT_ROW_HEIGHT` has the room): `HudWorkVocab.stored_line(improvement)` reads `14 / 400 stored` (whole numbers, `stored_food` truncated, off the improvement's `stored_food` / `store_capacity`), drawn by `_build_working_yield_line` in `INK_DIM` with `WORK_ROW_STORED_META` on the label and `WORK_ROW_STORED_TOOLTIP` as its hover. It draws only where `store_capacity > 0` (never `0 / 0`: a bare tile, a monument, or a pit whose contents the sim does not publish to this player has no line). A loss this turn (`store_spoiled > 0`) appends ` · N spoiled` and turns the whole line `WARN`, the yield line's own loss pattern. |

**A store's contents and reach ride ONE composer.** `HudWorkVocab.stored_line` produces the line for both
the Work tab's third line and the land's store row: `14 / 400 stored`, then ` · N spoiled`, then
` · out of reach` where `has_store_owner` and not `store_in_reach`. `stored_line_is_warn` says whether the
line inks WARN (a loss or out of reach); the Work tab reads it directly and the land's row hands it to
`DetailFormat.Context.warn_rows`. There, a tile-branch improvement
with `store_capacity > 0` whose owner is one of the player's bands reads `<rung> · <stored line>`
(`SubjectDrawerController._own_store_at`); any other row reads as before. The row's hover appends
`HudWorkVocab.store_card_hover`: `Dug by <band>.`, the in-reach or too-far sentence, and
`Dry food keeps N turns here.` only where the owner's `held_stores` row carries `shelf_life_turns`. The
Work tab line's hover leads with the reach sentence when out of reach.

**BELIEF IS NOT ON A WORK ROW'S `tile_info`.** The Work row carries no tile info of the land's, so `HudBandLaborState.tile_belief_at`
reads the map's `tile_belief` lookup (pushed beside the temperatures by `Main`; absent = zero), and
`RungCardController.tile_track_rows` fills `belief` from it where the dict carries none.

**`min_belief` IS A FLAT CATALOG FIELD** (`ladder_rungs_to_array`), not part of the site-rule dict.

Gates: `cargo xtask command-guard` drives both crew lines (one per shipped branch) and both build verbs
through the real server parser; `chapters/tile_branches.gd` (ui_preview) asserts the land's rows (hidden
before the lesson / shown / greyed with the belief reason), the exact emitted strings, each gate per
branch at the producer, the amber stone aside, and the Work tab's chip.

## See Also

- `.claude/rules/core_sim/extraction.md` — the sim half: the deposit as a stock with a regrowth rate,
  and what each field on the wire means
- `.claude/rules/client/roads.md` — the direct precedent: the land's
  conditional-row block, the ladder track and its gates
- `.claude/rules/client/land-panel.md` — the bottom panel, the big view and "One job"
- `.claude/rules/client/selection-card.md` — what is picked on a hex and the lines the big view reads
- `.claude/rules/client/land-readouts.md` — why the keeping figures live on a hover
- `.claude/rules/client/band-city-panel.md` — the Work zone the Groundwork rows and the track share
- `docs/plan_extraction.md` §7 — which readout a working publishes, and why the rate decides it

## A leader's order changes the Stone and Wood jobs and the Work tab (#860)

With a leader and an order for the material, the working's job says who sends the crew and offers to
take the stand back or hand it over, and the Work tab lists the leader's extract rows under the orders
group. `band-orders.md` owns both.
