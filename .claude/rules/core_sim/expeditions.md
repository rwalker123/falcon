---
paths:
  - "core_sim/src/{sites,sites_config,expedition_config}.rs"
  - "core_sim/src/systems/expeditions.rs"
  - "core_sim/src/data/{sites_config,expedition_config}.json"
  - "core_sim/tests/{detached_party,station_expedition}.rs"
---

<!-- Extracted verbatim from lines 52-53;4004-4381 of core_sim/CLAUDE.md at blob dcc757587f8c9308590997ee600abc64a34e6712
     (the PRE-SPLIT original — read it with `git cat-file blob dcc757587f8c9308590997ee600abc64a34e6712`;
     core_sim/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# Expeditions — wondrous sites, scouting, shipments and stationed parties

## Config files

| File | Purpose |
|------|---------|
| `src/data/sites_config.json` | Wondrous Sites catalog (`catalog`: per-`site_id` `category`/`display_name`/`glyph`/`placement_rule`/`discovery_reward.morale_bonus`) + `placement` rules (per-rule `max_sites`, `min_spacing`, and the union of rule inputs: `min_relief`, `max_habitability_pressure`, `min_food_weight`). Loader `sites_config.rs`, env override `SITES_CONFIG_PATH`. Not wired into the `reload_config` hot-reload path (mirrors `fauna_config.json`) |
| `src/data/expedition_config.json` | Expedition tuning. Scout: `comm_range_tiles` (discovery-report range), `comm_range_tech_factor` (stubbed 1.0 tech hook), `observe_sight_range` (**9** — the per-turn LOS radius a party maps at, and it is the **EQUIPPED** tier: the party resolves it through `EquipmentStat::ExpeditionSightRange` off the kit it launched with, and the `wayfinding` item declares the **bare** `6.0` that this key used to be flatly. **PLAYTEST DIAL**; see "A party's reach is its KIT's" below), `provision_draw_per_worker_per_tile` (launch larder draw = party × distance × this), `provision_upkeep_per_worker` (per-turn drain = party × this, scouts only). A far **hunt** is not an expedition: it is a work party (`work-party.md`), tuned in `labor_config.json`. Scout replenish `replenish` block: `low_turns` (top up below party × upkeep × this), `reach_tiles`. Band-fission `settle` block: `min_founding_workers` (**4**) and `parent_min_workers` (**6**) — the two worker floors a `split_band` must clear, one on each half; the arc lives in `.claude/rules/core_sim/fission.md` and is nothing to do with an expedition (`parent_min_workers` is also the floor below which a band that lost people to another people goes over with them — `factions.md`). Party-defection `defection` block: `party_pull_threshold` (**0.3**) — its row is in `factions.md`'s config table. Loader `expedition_config.rs`, env override `EXPEDITION_CONFIG_PATH`. Not on the `reload_config` hot-reload path (mirrors `sites_config.json`). **Validated** — `ExpeditionConfig::validate()` runs inside `from_json_str`, so *every* load path is covered; a broken invariant is logged at **error** level (`expedition_config.invalid_rejected`) and the config refused, falling back to the builtin rather than silently disabling a feature. Enforced: `comm_range_tech_factor` finite & `> 0`, `observe_sight_range ≥ 1`, `provision_draw_per_worker_per_tile`/`provision_upkeep_per_worker` finite & `≥ 0`, `replenish.low_turns ≥ 1`, `replenish.reach_tiles ≥ 1`, `settle.min_founding_workers ≥ 1` (at `0` the gate cannot refuse anything — a silently disabled feature rather than a tuning; the "off for a playtest" value is `1`, which is a real band). **`settle.parent_min_workers` is deliberately NOT bounded below** — `0` there is a real policy ("the parent may give everything"), unlike its sibling, for which a band of nobody is not a band. Deliberately **left free**: `comm_range_tiles` (`0` = "walk back into camp to report") |
## Wondrous Sites

Data-driven catalog of notable map features tiles can hold, hidden under fog until a faction's
vision reveals them, then recorded in a per-faction registry. v1 = sim + snapshot producer (the
client markers/readout are a separate slice). Authoritative design:
`docs/plan_exploration_and_sites.md` §3. Catalog `src/data/sites_config.json`, loader
`sites_config.rs` (mirrors `fauna_config.rs`: baked-in builtin + `SITES_CONFIG_PATH` override).

**Catalog** (`SitesConfig`): `catalog` keyed by `site_id` — each `SiteDef` carries `category`
(`landmark`/`settle_site`, free-form so new categories need no schema change), `display_name`,
`glyph`, `placement_rule`, and a `discovery_reward` (v1: a single `morale_bonus` lever, a struct
so future per-category rewards slot in). `placement` holds the per-rule tuning (`max_sites`,
`min_spacing`, and the union of rule inputs). Shipped: `great_peak` (landmark, rule
`prominent_mountain`) + `verdant_basin` (settle_site, rule `fertile_settle`).

**Placement** (`sites::place_wondrous_sites`, Startup after `spawn_initial_world` +
`apply_tag_budget_solver`): for each catalog entry, run its `placement_rule` against the tiles and
stamp a `SiteTag { site_id }` on the chosen tile entities, capped at `max_sites`, spaced by
`min_spacing` (Chebyshev), one site per tile. Deterministic under the map seed (`WorldGenSeed ^
SITE_PLACEMENT_SEED_SALT`; idempotent — a world that already carries `SiteTag`s is skipped).
- `prominent_mountain`: tiles whose `Tile.mountain` relief `>= min_relief`, tallest-first (ties by
  position), greedily placed.
- `fertile_settle`: tiles whose habitability pressure (`tile_morale_pressure` total — the same
  helper the snapshot's `habitability` uses) `<= max_habitability_pressure` **and** that carry a
  `FoodModuleTag` with `seasonal_weight >= min_food_weight`, shuffled (seeded) then greedily placed.
- On an 80×52 earthlike map both rules hit their `max_sites` cap (5 `great_peak` + 5 `verdant_basin`).

**Discovery** (`sites::discover_sites`, `TurnStage::Visibility` **after** `calculate_visibility`):
sites are rare, so it iterates the (few) `Query<(&Tile, &SiteTag)>` × the `VisibilityLedger`'s
factions. If a site's tile is `Discovered`/`Active` (ever seen, `is_discovered`) for faction F and
`(F, pos)` not already in `DiscoveredSites` → record it, apply the reward, push a feed entry.
Newly-found sites are processed in a stable `(faction, y, x, site_id)` order so the feed/reward are
deterministic.
- **Reward (v1):** `discovery_reward.morale_bonus` added once to each of F's `PopulationCohort`
  bands (clamped 0..1). Config-driven — the extension hook for settlement/resource/diplomacy rewards.
- **Command feed:** `CommandEventKind::SiteDiscovered` (`site_discovered`) with label = site display
  name, detail = `category=<c> at (x,y)`.

**Registry + persistence.** `DiscoveredSites` resource: per-faction `Vec<DiscoveredSiteRecord {
pos, site_id }>` + a `seen` set backing an O(1) `contains(faction, pos)`. **Snapshot-persisted** —
`restore_sim_state` rebuilds it from the checkpoint so a rollback
neither un-discovers a site nor retains discoveries made after the restore point. (The `SiteTag`s
themselves are worldgen tile tags and, like `FoodModuleTag`, are **not** rebuilt on rollback — the
registry is the durable record.)

**Snapshot (per-faction, no tile leak).** Undiscovered sites are **never** in `TileState`, so the
fog can't leak them. Instead the capture exports a per-faction `discoveredSites`
(`snapshot_discovered_sites`, resolving each record's `category`/`display_name`/`glyph` from the
catalog), mirroring `SedentarizationState`. Wire shape:
`discoveredSites:[DiscoveredSitesState{ faction:uint, sites:[DiscoveredSite{ x, y, site_id,
category, display_name, glyph }] }]` on both `WorldSnapshot` and `WorldDelta` (`snapshot.fbs`,
`sim_schema`). See "Visibility Systems" for the discovery hook in the turn flow.

---

## Scouting expeditions and the parties that share their machinery

A **detached traveling party** a faction outfits and drives out — to **explore** (scout), to
**carry a shipment** (trade, "A shipment is a party that WALKS IT" below) or to hold a post
("A stationed party" below). One traveling-party system. Authoritative
design: `docs/plan_exploration_and_sites.md` §2 (scout) + the Implementation-model subsection.
Config `src/data/expedition_config.json`, loader `expedition_config.rs` (`EXPEDITION_CONFIG_PATH`
override, not on the hot-reload path).

**A far HUNT is not an expedition.** A hunt that leaves the band's apron is a **work party** posted
by the band's own labour (`work-party.md`): it follows its herd anywhere, its take flows home, and
the band feeds it. There is no hunting mission, no hunting launch verb and no hunt-trip forecast on
this path — `ExpeditionMission` is `Scout | Trade | Station | Attack` (`Attack` is the party a marching army unit rides in, `battles.md` -> "War between peoples"; an **envoy** is a `Trade`
whose `terms` are `ShipmentTerms::Envoy`, published as `"envoy"` — `diplomacy.md` → "Treaties").

**An expedition is another `StartingUnit` band.** It reuses `PopulationCohort` + `BandTravel` /
`advance_band_movement` + `LaborAllocation` + `StartingUnit`, tagged with the `Expedition` component
(`components.rs`: `home_band`, `mission`, `phase: Outbound|AwaitingOrders|Returning|Stationed`,
`announced`, `pending_reveal: Vec<UVec2>`) and **deliberately lacking `ResidentBand`**.
Carrying `StartingUnit` is required: it makes the party a moving snapshot marker and lets `move_band`
retarget it — but it is **excluded from live faction fog reveal** (`Without<Expedition>` in
`calculate_visibility`), because discovery is comm-range gated.

**Isolation via the positive `ResidentBand` marker.** Every real band gets `ResidentBand` at spawn
(`spawn_population_entity`) and on rollback restore; expeditions never do. Systems that must not see
expeditions filter `With<ResidentBand>`: `simulate_population`, `advance_population_migration`,
`sedentarization_tick`, `apply_starting_inventory_effects`, `balance_supply_networks`, and the
default-band command pickers (`select_starting_band` / `select_founder_band` `None`-bits branch).
Left **bare** (expeditions included): `advance_band_movement`, `advance_expeditions`,
`advance_labor_allocation`, the snapshot capture query, `collect_metrics`, `discover_sites`,
`advance_husbandry`. So expeditions are excluded **by construction** — the safe default survives new
settlement-arc systems. (A **new band never comes from an expedition** — it comes from a resident
band splitting in two; see `.claude/rules/core_sim/fission.md`.)

**`advance_expeditions`** (`systems.rs`, `TurnStage::Population`, registered right after
`advance_band_movement`, before the Visibility stage's `discover_sites`) runs per expedition each
turn. **Map documentation — (a)+(b) — is SHARED by every mission:** a ranging party maps the terrain
it crosses regardless of verb. **(a) observe** the tiles in LOS of its current tile — at **the radius
its own kit resolves**, see "A party's reach is its KIT's" below — into the private `pending_reveal`
buffer (reusing `visibility_systems::visible_tiles_in_range` — the pure geometry behind
`reveal_tiles_in_range` — **without** touching the faction map), and charge the wayfinding gear for
whatever of it was genuinely new; **(b) comm check + flush** — when within `effective_comm_range()`
(= `comm_range_tiles × comm_range_tech_factor`, rounded) hex distance of the home band's **live**
tile, promote every buffered tile to `Discovered` on the faction map (`FactionVisibilityMap::discover`,
Unexplored→Discovered, never downgrading `Active`) and clear the buffer — so the map lights up **as a
lump on return**, and `discover_sites` records any
`SiteTag` on the flushed tiles for free. **Provisioned parties** (scout, trade) then **(c)** drain
provisions by `party × provision_upkeep_per_worker` (non-fatal at zero
in v1) + opportunistic replenish — **gather first, then hunt**, see below; **(d) phase transitions**
— `Outbound` + arrived (no `BandTravel`) → `AwaitingOrders` + one-shot `ExpeditionArrived` feed;
`Returning` → chase the home band's live tile (refresh `BandTravel`) and, once within comm range **or
the moment that band cannot be resolved at all**, fold workers + leftover provisions back into the
band + despawn (`ExpeditionReturned`, after the flush so the final findings report — see "One
fold-back, two moments"); `AwaitingOrders` waits.

- **Shared take helpers** (`fauna.rs`): **`hunt_escapement_ceiling(floor, biomass,
  carrying_capacity)`** is THE take ceiling on the animal web — `max(0, B − floor·K)` — and
  `quantise_animal_take` rounds it to whole animals. It takes **no ecology, no `FaunaConfig`, no
  `improvement` and no ladder**, which is what makes the take `r`-independent structurally rather
  than by convention; see "The hunt policy axis" in `fauna.md`. **`HuntYield::apply(take,
  output_multiplier)`** (via `FaunaConfig::hunt_yield_for`) is the single per-species biomass→food
  conversion. `hunt_take` (`systems.rs` — band Hunt labor + the **scout's opportunistic replenish**)
  calls them, so no formula has a second copy. A detached party applies **no** output
  multiplier (`EXPEDITION_OUTPUT_MULTIPLIER` — a detached party carries no band morale modifier).
- **A party's take pays BOTH components of the species' `HuntYield`** (#337,
  `docs/plan_hunt_yield_model.md`). Provisions go into the party's pack (`stores[FOOD]`,
  carry-capped) and fold into the home band's larder. **Materials** go into that same `LocalStore`
  as batches and move home with `LocalStore::drain_materials_into` at the `Returning` fold-back —
  **batch by batch**, so a mammoth hide is never averaged into a hare pelt on the walk home. A haul
  that arrives with no home band left to receive it is simply lost, exactly as the carried food is.
  Both scale off the biomass the party **carried**, never what it killed.
- **`Expedition::carried_trade` is RETIRED** (arc #527) with the axis it banked; a material batch has
  the party's own store, which the checkpoint carries whole. The feed line's haul text reads
  `systems::expeditions::materials_carried` — the party's own batch total — so a party coming home
  with a pack full of hides is never called empty.
- **The IN-FLIGHT half needs no sim work.** `PopulationCohortState.materialBatches` is resolved from
  `cohort.stores` with **no `ResidentBand` gate**, so a detached party's carried materials are on the
  wire per batch, with their exact readings, for the whole trip.
- **The scout's opportunistic replenish banks its hides too** — a roadside kill is skinned as well as
  butchered. The hides are a **byproduct** of a food take and never the reason for one: the replenish
  search skips inedible herds outright (issue #373, "Gather first, then hunt" below).
- **The improvements are NOT an expedition concept, and that is a TYPE-LEVEL fact.**
  `Cultivate`/`Sow`/`Tame`/`Corral` are place-bound work a *resident* band does; no
  `ExpeditionMission` variant can name a build verb.

**Commands** (full proto/runtime/text/server plumbing, mirroring `move_band`):
- `send_expedition <faction> <band> <party_workers> <x> <y> [kit <id>]` — validates land target + `1 ≤
  party_workers ≤ available_workers` (the band, and nothing else), draws `party × distance ×
  provision_draw_per_worker_per_tile` provisions from the band larder (partial OK), removes the
  workers from `band.working`, and spawns the detached `Expedition` cohort. Feed `ExpeditionSent`.
  The **kit is a named trailing pair** (`kit <id>`, proto field `kit_id = 6`), on
  the shape every party verb shares, and it **fails closed** — an unknown id, or one whose `jobs` does not
  list `expedition`, is a command failure before anything is drawn off the band. Absent = the
  `expedition` job's default (`ranging`). Nothing else may follow it.
- `recall_expedition <faction> <expedition_band_id>` — resolves the entity via
  `resolve_expedition_entity` (checks the `Expedition` component + faction), sets `phase = Returning`
  (works for every verb). Feed `ExpeditionRecalled`. **A party standing in its home band's own camp
  is CANCELLED on the spot** rather than sent on a round trip — see "One fold-back, two moments"
  below.
- **There is no hunting launch verb.** `send_hunt_expedition` (and the retired `hunt_game` /
  `hunt_fauna` single-task orders) are gone from the text grammar, the proto and the server; a far
  hunt is `assign_labor … hunt …` and posts a work party.
- **There is no settle verb on this path.** `settle_expedition` held proto field **51** and turned an
  arrived party into a resident band; it is **retired**, and the slot carries `split_band` now — a
  verb about a *resident* band, which is why it is documented in `.claude/rules/core_sim/fission.md`
  rather than here. A scouting party is composed for scouting, so founding a band from one means
  founding it from inputs nobody chose; that rule file carries the argument.
- **Retargeting a scout waypoint is just `move_band` on the expedition entity** — `handle_move_band`
  has a hook that re-arms a moved expedition to `Outbound` + `announced = false`.
- `CommandEventKind` variants: `ExpeditionSent`, `ExpeditionArrived`, `ExpeditionRecalled`,
  `ExpeditionReturned`, `BandFounded` (in `as_str` + the server label map).

**Snapshot.** `PopulationCohortState` carries client discriminators `isExpedition` /
`expeditionMission` (`"scout"`|`"trade"`|`"envoy"`|`"station"`|`"attack"`) / `expeditionPhase`
(`outbound`|`awaiting`|`returning`|`stationed`) /
`expeditionCarryCap` (`party ×` the per-worker carry of the pack the **mission** fills, `0` for a
scout) and persistence-only `homeBandEntity` / `expeditionAnnounced` / `pendingRevealX` /
`pendingRevealY` (`snapshot.fbs`, `sim_schema`). Capture fills them from `Option<&Expedition>`;
`restore_sim_state` re-attaches `Expedition` for a rolled-back in-flight party (resolving
`home_band` from `homeBandEntity` via the cohort entity-remap; missing home band → log + skip) and
re-attaches `ResidentBand` to every non-expedition cohort so the `With<ResidentBand>` systems keep
running after a rollback.

**No hunt-expedition field is on the wire.** `huntReach`, `expeditionViabilityWarnTurns`,
`expeditionPerWorkerCarry`, `expeditionEtaTurns`, `expeditionProjectedDelivery`,
`expeditionRecurring`, `expeditionFloor` and `expeditionTripBound` were deleted with the hunting
expedition, and so was the `HuntTripForecastQuery` / `HuntTripForecastReply` / `HuntTripRow` query.
**`PopulationCohortState` carries no `maxExpeditionPartySize`** either — see "A party is bounded
by the BAND".

- **`PopulationCohortState.expeditionForecastHorizonTurns`** carries
  `labor_config.finish_forecast_horizon_turns`, the scale the finish forecast's "never" is relative
  to (`work-party.md` → "Leave the kill"). Pinned on the exported snapshot by
  `detached_party::every_cohort_publishes_the_forecast_horizon_on_the_wire`.
- `HerdTelemetryState.{provisionsPerBiomass, fodderPerBiomass}` — the **band / local-hunt** terms,
  from which the client composes the ceiling at **any** floor: `max(0, B − floor·K) × rate`. **THERE
  IS NO BUILD TERM ANYWHERE IN IT** — a build is staffed in its own right
  (`docs/plan_standing_upkeep.md` §2.2). There is no `huntPolicyCeilings` row list: four rows cannot
  answer a continuous dial (`yield-forecast.md` → "the sim exports the answer"). A herd below a floor
  composes `0` for it, which is the escapement rule rather than a special case. A **completed** corral
  is never hunt-drawn at all — the Hunt arm takes the tend branch — and `fauna::hunt_forecast` is the
  one place that phase split lives (`herd.is_corralled()` → `SourceYieldForecast::tended`).
- `PopulationCohortState.huntPerWorkerProvisions:float` (one hunter's provisions/turn throughput =
  the bare carrier lift (`carry::per_worker_carry`, the porter row) `× fauna_config.hunt.provisions_per_biomass`) — a
  global lever echoed onto **every** cohort (the `workRange` idiom). **Species-blind**: never clamp a
  per-herd preview with it; the per-herd rates are `HerdTelemetryState.perWorkerYield` /
  `perWorkerTrade`.

**The resident band's local-hunt yield preview is an exported ANSWER**, not client arithmetic: a
whole-animal take runs through `floor()`, so the sim exports the number
(`fauna::hunt_source_yield_preview` → `SourceYield.actual`) and
`band_hunt_preview::exported_snapshot_fields_reproduce_band_hunt_take` pins it to what `hunt_take`
really pays the band — healthy / clamp-binding depleted / collapsing herd × every worker count × every
swept floor × a unit and a discontent-reduced output multiplier. If the preview ever drifts from the
take, that test fails.

### A party is bounded by the BAND, not by a config lever

`handle_send_expedition` and `server::outfit_detached_party` bound a party by
**`available_workers`** and nothing else, on every verb. Pinned by
`server::tests::a_party_is_bounded_by_the_band_alone`, which asserts a party the band can field
launches *and* a party past the band is refused.

### The forecast is ASKED FOR, not pre-computed

**The client sends a `QueryCommand` and the sim answers it on the same socket** — see
`sim_runtime/proto/command.proto` for the wire and `core_sim/src/forecast_query.rs` for the answer.
`HuntCrewTakeQuery`, `ForageCrewTakeQuery`, `DepositCrewTakeQuery` and `WorkPartyForecastQuery` ride
this channel and are documented with their arcs.

**The command socket answers.** `handle_proto_client` `try_clone`s the stream, spawns a writer thread
over a per-connection reply channel, and `Command::Query` carries a clone of that channel — so an
answer reaches the connection that asked, correlated by `request_id`. A query is dispatched **ahead
of** the generic command arm: it never enters the replay log (replaying a question reproduces
nothing, into a channel whose connection is gone) and it `continue`s past the post-command recapture,
because it changed nothing to republish.

**It fails closed, with a token.** `no_active_world`, `unknown_herd`, `unknown_band`, `unknown_kit`,
`kit_wrong_job`, `invalid_floor`, `invalid_party` — named constants in
`sim_runtime::commands::query_error`, so the client's match arms and the server's answers cannot
drift. A kit is **never** quietly swapped for the job default, the same rule the launch commands
follow: a party silently re-armed answers a different question than the one asked.

**Every row echoes the party it answered**, so a client can assert the answer is for its own question
instead of trusting position in a list.

#### What the query replaced, and what it cost

`HerdTelemetryState` carries no per-party estimate tables. Pre-computing them **for every huntable
herd, on every frame** was wrong for anyone who had worn their gear or picked another kit, and it was
most of snapshot capture.

**The measurement, which is the whole argument** (`core_sim/tests/capture_cost.rs`, run with
`--ignored --nocapture`): a fully-revealed 80×52 map, fog off, five captures after two warm-up turns,
**debug** build.

| phase | with the tables | without |
|---|---|---|
| `snapshot.build` | **49.51 ms** | **3.15 ms** |
| `snapshot.build.herds` | **46.22 ms** (93.4%) | **0.06 ms** (1.8%) |
| `snapshot.build.forage_patches` | 1.35 ms | 1.31 ms |

`forage_patches` is the largest remaining section.

## A party's reach is its KIT's — `observe_sight_range` is the EQUIPPED tier

A detached party's observation radius was a **flat** `expedition_config.observe_sight_range` with no
kit term in it at all, while the *resident* band's posted vantage had been kit-aware for a long time
(`visibility_systems.rs` resolves `scout_vantage_range(labor.scout.vantage_range, &scout_kit, wear)`,
so the wayfinding kit buys 2 tiles against 1 bare-handed). The party is priced the same way now:
`advance_expeditions` resolves

```text
equipment_cfg.expedition_sight_range(cfg.observe_sight_range as f32, &party_kit, &party_wear)
```

**once per party per turn**, exactly as it resolves the haul and gather tiers beside it, and rounds
the answer for the reveal geometry.

**`observe_sight_range` is now the EQUIPPED value and ships `9`; the `wayfinding` item declares the
bare `6.0`** — which is what that key used to be flatly. So **nothing regresses**: a party carrying
no wayfinding gear sees exactly what it saw before, and a kitted one sees three tiles further. It is
pure upside for carrying the gear, and `ranging` carries it (`equipment.md` → "The `expedition` job").

### ⛔ IT IS A SECOND STAT, NOT THE VANTAGE'S

`EquipmentStat::ExpeditionSightRange` is its own stat rather than a reuse of `ScoutVantageRange`, and
the reason is mechanical: `rate_tier` takes the **equipped** side from the caller's baseline and the
**unequipped** side from the item, and an item declares **one** unequipped side per stat. Reusing the
vantage's stat would therefore drag a bare-handed *party* down to the vantage's bare `1.0` — wrong,
because a band standing still sees `observe_sight_range` far with no gear at all, and a detached party
is the same people with the same eyes. **What the gear buys is reach beyond unaided sight, never the
ability to see at all.**

A posted vantage (one or two people on a hilltop, equipped range 2) and a whole ranging party are two
different observers with two different **bare** values, so they are two stats. One item may legally
declare both, and `wayfinding` does.

### The gear is charged AT OBSERVE TIME, on tiles genuinely new

A party buffers its observations in `pending_reveal` and flushes them to the faction map later, so
there are three places the charge could have gone and only one of them is a *use*:

| where | what it would actually price |
|---|---|
| at the **comm flush** | the turn the party walked back into camp — and a long trip lands its whole bill in one lump |
| per **buffered tile** | re-crossing ground the party already mapped — a turn clock in a per-use costume, which `equipment.md` forbids outright |
| **at observe, on new ground** | the looking that was actually done ✅ |

So a tile is counted only if it is **not already in the party's own `pending_reveal` buffer** *and*
**not already `Discovered`/`Active` on the party's faction map** (`ledger.is_discovered`, a **read** —
the flush still owns every mutation of the ledger). The count is accumulated across the observe loop
and charged once after it, `wear_kit(.., WearQuantum::TileRevealed, newly_seen)` — **accrue after
take**, the ordering every wear site uses, so this turn's ground was seen at the tier it was priced
with and any step-down lands next turn.

Charging while the party is *out doing the looking* settles two things the flush could not: an
**orphaned** party that never reports still wore its gear, and a long trip does not bill its whole
march on one turn.

**Pinned in `core_sim/tests/expedition_sight.rs`**, whose important test is
`a_party_re_walking_mapped_ground_wears_nothing` — the turn-clock guard, asserted together with its
liveness half (`a_party_mapping_new_ground_wears_the_kit_down`), because a charge that never fired at
all would pass the guard on its own.

### The resolved reach rides the wire per kit

`KitOption.expeditionSightRange` (appended last, subsistence section) carries what a party carrying
that kit observes at, so a launch sheet's gear line quotes the sim's own number. **It is not
`scoutVantageRange` read twice** — the two observers have different bare readings, so a sheet quoting
the vantage's would tell a bare ranging party it sees one tile when it sees six.

## Gather first, then hunt — how a provisioned party feeds itself

A **provisioned** party (`Scout` and `Trade`, the two missions that drain
`provision_upkeep_per_worker`) tops itself up when its larder falls below
`party × provision_upkeep_per_worker × replenish.low_turns`, off the ground within
`replenish.reach_tiles`. It does so in **one order**:

1. **Gather.** The nearest `ForagePatch` in reach with room above `DEFAULT_ESCAPEMENT_FLOOR` is drawn
   through the same `forage::forage_take` primitive a resident band's gatherers use, at that same
   restrained floor — so replenishing on the march can never be the thing that ruins a stand. The
   draw is bounded by the party's **room to the low-water mark**, inverted through the stand's own
   conversion rate (the plant twin of the roadside kill's `carry_room_biomass`), so a nearly
   topped-up party takes less off the ground rather than gathering food it must drop. The kit's
   baskets are charged `WearQuantum::BiomassGathered` for the biomass actually taken.
   **The gather is site-bound, as a band's is**: the season goes through `forage::gather_season` with `wild_ground_refuses_gathering`, so a stand at the wild rung off a gathering site yields a party nothing, a gathering site yields, and ground opened by Seed Selection or Worked Land yields once it is Tended (`intensification.md` -> "Site relaxations"). Pinned by `tests/expedition_replenish.rs::a_scout_gathers_nothing_off_a_gathering_site_and_something_on_one`.
2. **Hunt.** Only if the party is *still* below the mark does it fall through to the opportunistic
   roadside kill, unchanged.

> ### ⛔ IT IS AN ORDER, NOT A SCORE — do not add a ranking pass between the two
>
> Gathering costs no lives, no animals and no weapon wear; the party spends baskets and walks on. A
> kill costs casualties, spears and a herd. So a party exhausts the safe option before it picks a
> fight, and that single rule is the whole model. A scoring pass would let a fat herd outbid a stand
> the party could have stripped for nothing — the one trade nobody would make.
>
> The stand is chosen by `(distance, y, x)` rather than by first match, because
> `ForageRegistry::patches` is a `HashMap` and its iteration order is not deterministic; the herd
> search keeps its "first match" walk over the herd `Vec`, which is ordered.

**The gather rate is kit-resolved, like every other carry on both webs.** It is
`coverage.weighted_rate(forage_per_worker_biomass_capacity(labor.forage.per_worker_biomass_capacity,
…))` — the bare-handed baseline `1.6` stepped up to the baskets' own `8.0` tier, averaged over the
crews the party's gear actually covers. A party sent out with `none` gathers bare-handed for its whole
life, which is what the kit choice at launch is *for* (`equipment.md` → "The `expedition` job").

### The replenish hunt skips INEDIBLE herds outright (issue #373)

The herd search tests `HuntYield::edible()` (`provisions_per_biomass > 0`) before distance. A starving
party used to kill a Grey Wolf Pack it could not eat — spending casualties, spears and a whole herd to
bank pelts — and then walk on still starving.

**Skipped, not ranked last**, and the reason is what the arm is *for*: it is triggered by the **food**
low-water mark, so a quarry that pays no provisions cannot answer the question that was asked.
Materials are a byproduct of a food take here and never the reason for one; the hunt verb remains the
way to go after pelts deliberately.

Pinned by `core_sim/tests/expedition_replenish.rs` — four fixtures: a party the stand can fill does
not hunt, a party with no stand in reach does, a starving party leaves an inedible herd standing, and
the `ranging` kit gathers strictly more than bare hands.

## One fold-back, two moments

`systems::expeditions::fold_party_into_band` is **the** settlement routine for a party that has come
home: `working` back into the band's pool, the leftover pack into its larder, its material batches
into that same store, `sync_size`. Its companion
`expedition_returned_event` builds the `ExpeditionReturned` line. Two callers, one routine:

- **`advance_expeditions`'s `Returning` arm**, for a party that walked home; and
- **`handle_recall_expedition`**, for a party recalled while standing on its home band's own tile.

**The recall's condition is positional and state-based, never "turn 0"**: exact co-location with the
band plus `party_owes_a_report(expedition) == false`. Recalling a party that had not moved used to
publish `Returning` and then make the player wait a turn for a fold-back of a party that had gone
nowhere, which read as the order doing nothing.

- **"At home" is exact co-location, not the comm range** the `Returning` arm folds back within. A
  party two tiles out is genuinely away, and settling it from there would *teleport* its workers home
  rather than cancel an order that had not taken effect.
- **"Owes a report" is about the map, not the pack.** The one thing an out-of-band fold-back cannot
  do is promote `Expedition::pending_reveal` to the faction map — that flush needs the visibility
  ledger and the elevation field, which only the system has — so a party still holding observed tiles
  takes the ordinary `Returning` path, which flushes and *then* folds. Food and materials are deliberately
  **not** part of the test: the shared routine settles both identically, so making a party standing in
  camp with a full pack wait a turn would reintroduce the round trip the cancel removes.
- **The cancel emits both the `ExpeditionRecalled` ack and the `ExpeditionReturned` line** — the ack
  answers the button press (`status=cancelled`), the fold-back line reports what happened to the
  world. The `ExpeditionReturned` detail stays `status=returned` in **both** cases: nothing about the
  world differs between a cancel and a homecoming, so encoding *how the fold-back was triggered* into
  a field that otherwise reports *what happened* would force every reader to know both.

**An orphaned party folds back where it stands.** The `Returning` arm now tests
`near_home || home_pos.is_none()`. `near_home` answers *"am I close enough to hand things over?"*;
whether there is anyone to hand them **to** is a different question, and conflating them left a party
whose `home_band` could not be resolved permanently `false` on the fold-back **and** on the
`else if let Some(home)` retarget below it — a live cohort parked on its tile for the rest of the
game, workers, pack and pelts held out of the economy. The arm's own comment already stated the
intent ("no home band left to receive them means the haul is simply lost, exactly as the carried food
is"); it was merely unreachable. Guards:
`server::tests::{a_party_recalled_in_camp_folds_back_without_waiting_a_turn,
a_party_recalled_in_the_field_walks_home_and_folds_back}` — the pair, so "cancel at once" cannot
become the only way a recall ever completes — and
`detached_party::a_returning_party_with_no_home_band_left_does_not_haunt_the_map`.

---

## A shipment is a party that WALKS IT — the trade verb (arc #527, issue #517)

Design of record: `docs/plan_contact_and_logistics.md` §Q5. The **first rider on the connection
primitive** #538 landed. `ExpeditionMission::Trade { destination_band, destination_name }` is the
fourth verb on the one traveling-party system, launched by
`send_trade_expedition <faction> <band> <party_workers> <destination_band_id> [food <amount>]
[material <material_id> <amount>]... [kit <id>]` (`SendTradeExpeditionCommand`, proto field **55**).

**There is deliberately NO persistent link component.** What maintains a link is a *route*, the route
ladder (#532) is what will hold that state, and building link state before any route exists to hold
it would be inventing the ladder's model in advance. So the rider is an expedition, and its state is
`Expedition::cargo`.

**The supply network's links ride the same primitive.** Near same-faction bands that hold a live
tie are linked, and a delivery moves goods across that link (`logistics.md`); the shipment is what
carries mass where `reach_tiles` does not — and across a faction line, where no supply link reaches.

### The connection gates the LAUNCH, and arrival is not re-gated

The sender's PEOPLE must know where the destination is: `ConnectionLedger::launch_aim` (via
`dealings::check_destination`) answers for the sender's own people, a band visible on the people's map,
or any edge — **live or parked** — from any band of the people, and returns `None` only for a band the
people never met, which is the one refusal. Knowing where a band is belongs to the people; tie
STRENGTH stays per band (see "A party aims at what its people know" below).

**If the tie decayed to nothing while the party walked, the shipment still lands.** The party is
standing in their camp; presence beats the ledger, and the decision to send was made turns ago.

**There is no same-faction check on the launch path** — not in the command, not in the connection
gate. Faction is a property of the endpoint (`connections.md`), which is what makes #458 (cross-faction
trade) nearly free. **The one faction comparison on the delivery path is the receiver's standing answer**
(`dealings::standing_answer_covers`, `diplomacy.md`): a gift to one's own people lands on arrival, and
anything else waits for the receiving people to answer. `trade_expedition.rs` delivers
**cross-faction in every test**, through an accepted offer, so the claim is exercised rather than
asserted.

### Cargo is food, FODDER and materials — and the hay weight is derived, not guessed

Three accounts, and the third arrived late. `docs/plan_contact_and_logistics.md` said the cargo was
"food, fodder and materials" from the start and `TradeCargoItem`'s `{ id, is_material, amount }`
shape was chosen so *"a third account (fodder) is a value rather than a schema change"* — then the
shipping slice built two thirds of it. **Fodder's absence from a manifest was an oversight, never a
decision** (issue #590); nothing about hay and bread being separate currencies ever implied separate
*logistics*, and the currency question itself is settled in
`.claude/rules/core_sim/husbandry.md` → "WHY HAY AND BREAD ARE TWO ACCOUNTS".

**Food is the numéraire at weight 1.0, so every other good's weight is a statement about how it
compares to bread.** `carry.fodder_carry_weight` is **0.5**, and it is not a taste — it is solved
from the only comparison that means anything, *how long one trader's load feeds one mouth*.

> **"Feeds one mouth for N turns" is the unit, and it is a product.** *Enough hay to feed one goat
> for 40 turns* is the same quantity as *40 goats for one turn*, or *four goats for ten* — which is
> exactly why it is the right yardstick. You cannot compare 6 units of bread to 12 units of hay
> directly, because they are not the same stuff; you can compare **how long each load keeps
> something alive**, and that is one sentence on both sides.

| | units per trader | one unit feeds | **one load feeds** |
|---|---|---|---|
| food | `12.0 / 1.0` = **12** | one person for `1 / 0.16` = 6.25 turns | **one person for 75 turns** |
| fodder | `12.0 / 0.5` = **24** | one goat for `1 / 0.29` = 3.4 turns | **one goat for about 80 turns** |

- The food column is the porter's `lift_per_worker` (7.0) against
  `demographics_config.consumption.per_capita_draw` (0.16).
- The fodder column is anchored on a **mid-sized pennable animal**, because one animal's feed is
  `fodder_per_biomass × body_mass` and the roster spans 500× — crag_goat (`0.05 × 6` = 0.30) and
  wild_sheep (`0.05 × 5.6` = 0.28), which are the animals hay is historically *for*. Solving
  `6.0 / (37.5 × 0.29)` gives 0.55; **0.5 is the clean dial beside it**.
- The spread across the rest of the roster is honest and intended: one load feeds a fowl for 1,026
  turns and an aurochs for **2**.
- **In pen-sized terms, which is how a player meets it:** a 20-goat pen eats 6 hay a turn, so one
  trader's load carries it two turns and two traders carry it four.

> **THE DENOMINATOR IS ONE ANIMAL, NOT ONE PEN — and getting that wrong moves the answer 10×.**
> #590's own scoping proposed ~0.05 by measuring against a *whole herd at carrying capacity*: a red
> deer pen's 72 hay/turn is 240 deer eating at once, so "one turn of a pen's hay" is a fundamentally
> different quantity from "one turn of an animal's hay". The per-animal denominator is the one that
> compares to a *person*, which is what the food side is measured in.
>
> **The consequence, stated rather than buried: a one-worker load is well under a turn of feed for a
> full-sized pen.** Shipped hay is for topping up and for relief; a pen lives off its own fenced
> grass and a local hay field, and no convoy will ever sustain one. That is the intended shape — the
> alternative is a weight that makes hay nearly massless and turns every pen into a logistics
> endpoint — but it is a real consequence of the number and it is on the record here.

**`fodder_carry_weight` is a PLAYTEST DIAL and it is coupled.** It is 0.5 only because a hay unit is
worth about half a food unit in feeding value, which is a fact about `flora_config`'s
`hay_grass.fodder_per_biomass` (0.20) and the fauna roster's `fodder_per_biomass` rates. **Retune
either of those and this number is stale** — it is derived, so re-derive it rather than nudging it.

**The food ledger stays food-only, and the fodder ledger's route arm came alive on all three legs.**
A shipment's hay is booked on `last_fodder_transfers`' `TransferLink::Route` arm — **debited at
launch, credited on delivery, and credited again on the fold-back** so a recalled shipment leaves no
phantom sent-but-never-received figure standing. It is never booked on `last_food_transfers`: the
larder identity `larder_delta == foodIncome − foodConsumption − foodSpoiled − foodLeftBehind +
transferReceived − transferSent` is about food that entered a *larder*, and hay never enters one. The
`fodderTransferRoute{Received,Sent}Turn` wire fields were minted dead against exactly this day and
now read non-zero; the local-pair-is-a-rate / route-pair-is-an-event distinction beside them is
unchanged.

> **THE HOMECOMING GUARD HAS TO COVER ALL THREE ACCOUNTS.** `fold_party_into_band` carries a comment
> that *"the one thing a homecoming must not do is quietly destroy them"* — and for the whole life of
> the shipping slice it covered food and materials only, because fodder could not be aboard. The
> moment hay became loadable that comment was a promise the code did not keep, and a recalled party's
> hay was **destroyed** rather than returned. The delivery path had the same hole, one degree less
> bad: hay handed over simply never arrived. Both are fixed and both carry a regression test that
> asserts the band's `FODDER` balance across the round trip.
>
> **THE GUARANTEE IS PER-ACCOUNT, NOT GENERAL — which is the part that will bite again.** Nothing in
> `fold_party_into_band` iterates the party's store; each account is moved by a hand-written line, so
> an account with no line is not *dropped*, it is **destroyed silently**, with no test failing and no
> event saying anything. A cargo account therefore has **three** sites, not one: the load site, the
> delivery settle, and the fold-back settle. Miss the third and the bug is invisible until a player
> recalls a loaded party.
>
> **A new cargo account is not done when it can be loaded; it is done when it can come home.**

### Cargo is a SEPARATE store on the party

`Expedition::cargo: LocalStore`, never `cohort.stores`. The party eats out of its pack every turn
(below), so a shipment parked there would be quietly eaten by the people hauling it, arriving short
with nothing to notice.

- **Carry cap** = `carry::carry_capacity` (the one capacity function every carrier uses — `band-carry.md`) — `party_workers ×` the **resolved**
  per-worker carry (`per_worker_carry`, the porter row of `carry.carriers`; travois no longer lifts it) —
  where a shipment's mass is
  `carry::CarryLoad` — `food + carry.fodder_carry_weight × fodder + Σ (material amount × its `materials.json` `weight`)` (items 0).
  The two weights are config levers, the carry is resolved rather than read, and none of the three is
  a literal. See "Cargo is food, FODDER and materials" below
  for where the fodder weight's number comes from.
- **Materials are peeled batch by batch** — `LocalStore::take_material_batches`, which walks the
  store's own band-key order and splits only the last batch. **A split is not a merge**: an amount is
  a quantity of one identical material, so each draw carries its source batch's readings verbatim and
  two ratings of one material leave as two batches and arrive as two batches. It is deliberately
  *not* `take_material`, which sorts worst-first on a named **axis** — that is the crafting bench's
  question, and a trader says *"four hide"*, not *"four hide by suppleness"*.
- **It rides the checkpoint whole**, the path `pending_contacts` took: `capture_sim_state` clones the
  entire `Expedition` into `ExpeditionRecord` and restore clones it back. In-flight cargo is real
  state — the goods have already left the sender's store — so a rollback that zeroed it would destroy
  them.
- **An undeliverable shipment comes home in it.** `fold_party_into_band` settles the cargo beside the
  party's own pack and returns a `FoldBack` that keeps the two stores apart — `pack_food` /
  `pack_materials` from the party's `stores`, `cargo_food` / `cargo_fodder` / `cargo_materials` from
  `Expedition::cargo` — so the feed line and the ledger cannot disagree about one arrival, and
  `FoldBack::book_home` can book each store under its own cause, per rating for the batches.

### The launch books TWO causes: the cargo is the shipment, the walking larder is the party's own

Every route writer books through `LaborAllocation::book_crossing` with a `TransferCause`
(`campaign.md` → "The cause key and the crossings list"), and the trade launch is the one writer that
moves two different things at once. The debit used to be `cargo + provisions` in one number, so a row
reading *"Shipment to Bitterbrook — 12.0"* overstated the shipment by what the party eats on the
road. It is now two crossings:

| What left | Cause | Counterparty | Why |
|---|---|---|---|
| the cargo — food, hay, each material batch at its rating | `ShipmentOut` | the destination band, with its faction | a transfer to another band |
| the walking larder (`provisions`) | `PartyProvisions` | none | the party's own rations, eaten on the road and folded back if unspent — the scout's launch-larder cause |

**The food ledger's route arm is unchanged** — it still carries cargo plus larder, because both left
the larder through neither consumption nor a pen; the split is in the cause. Both are booked **after**
`launch_party_from_band`, so every row names the party's `BandId` (`TransferCrossing::party`), the key
a client groups one shipment under. `ResolvedShipment` carries the destination's faction for the
counterparty, since a foreign destination may have no row on the sender's wire. Pinned by
`server::tests::a_shipment_launch_books_cargo_as_shipment_out_and_the_larder_as_party_provisions`.

The other route writers, by cause:

| Site | Cause | Counterparty / party |
|---|---|---|
| a scout's launch larder (`handle_send_expedition`) | `PartyProvisions` | none / the scout party |
| a shipment landing (`advance_expeditions`, `Outbound`) | `ShipmentIn` — food, hay, and each drained batch at the rating it moved at | the sender (the party's `home_band`) / the party |
| the `Returning` fold-back, and a cancel in camp — **the pack** | `PartyHome`, through the one `FoldBack::book_home` | none / the party |
| the `Returning` fold-back, and a cancel in camp — **the undelivered cargo** | `ShipmentReturned` — food, hay, and each batch at its rating, through the same `FoldBack::book_home` | the destination (`ExpeditionMission::consignee`, the counterparty its `ShipmentOut` named) / the party |

**The destination's faction rides `ExpeditionMission::Trade::destination_faction`**, fixed at launch,
because the cargo comes home *because* the destination is gone often enough that re-reading it off
the live band would leave the returned rows unable to name it. It is never branched on. Pinned by
`server::tests::a_shipment_cancelled_in_camp_comes_home_as_shipment_returned` (food and hay, a cancel
in camp),
`transfer_fodder_ledger::undelivered_hay_coming_home_is_a_shipment_returned_row_naming_the_destination`
and `trade_expedition::a_destination_that_vanishes_sends_the_party_home_with_its_cargo` (hay and
material batches, the `Returning` fold-back after the destination died).

**`PartyHome` and `PartyProvisions` are not trade.** They ride the route arm because a party carried
the goods, which keeps the ledger whole, but the other end is the band's own people. The cause is what
lets a trade readout leave them out and a food readout put a homecoming beside the hunts it came from.

### The phases are the ones that already exist

`Outbound` → (arrive, deposit) → `Returning` → fold back. **No new `ExpeditionPhase`**: the party does
exactly two things and both already have a phase.

- **Walks toward `Expedition::aim`, not the destination's live tile** — see "A party aims at what its
  people know" below. Bands are nomadic, so the aim follows the destination only while the sender
  knows where it is.
- **Arrival is the comm-range proximity** the fold-back already uses (*"near enough to hand things
  over"*), not exact co-location, so a chase between two moving bands converges — and it additionally
  requires the destination to be known this turn (own people, or seen by the party).
- **A destination not found turns the party for home CARRYING THE CARGO**: standing on its aim with
  the destination out of sight, the party turns `Returning` with an `ExpeditionRecalled` line,
  detail `status=returning reason=destination_not_found destination=<id> expedition=<bits>` — the
  destination-gone line's shape with its own reason.
- **A destination that cannot be resolved turns the party for home CARRYING THE CARGO**, the twin of
  the lost-herd guard. Its feed line rides `CommandEventKind::ExpeditionRecalled` — the kind that
  means *"this party has been turned for home"*, the same state change the recall verb makes —
  because `TradeDelivered` would be a lie about a shipment that has not been delivered. Its detail
  carries `destination=<id>` like the launch and delivery lines: the label names the band through
  `destination_display()`'s `band <id>` fallback, and that token is the only key the client has to
  swap in its own roster label (`EventDockPanel::_swap_band_label`). Without it this one row of a
  shipment's life prints a raw id beside siblings that print the band's name.
- **A delivered shipment's party walks home empty.** A return exists only when the receiver accepts a
  pending offer, and the party waits in the camp for that answer in `AwaitingOrders` — see
  `.claude/rules/core_sim/diplomacy.md`. A shipment the receiver's standing answer covers (a gift to
  one's own people, answer on) lands on arrival exactly as above.

### A trade party is provisioned like a SCOUT, and that is where the trip's cost lives

It takes the scout provisions arm **whole** rather than a trade-shaped copy: a launch draw of
`party × distance × provision_draw_per_worker_per_tile`, `party × provision_upkeep_per_worker` per
turn, and the same opportunistic replenish off the ground it crosses — **gathering before hunting**.
It is a walking party carrying no quarry, which is the same two facts about a scout.

> **⛔ A TRADE PARTY CARRIES NO KIT UNLESS THE COMMAND NAMES ONE.** A kit it does name is validated
> against the `expedition` job as a scout's is, but an absent `kit` token resolves to the item-less
> `none` kit (`server::resolve_trade_party_kit`, `NO_KIT_ID`), for every trade-mission launch — a
> shipment, an envoy and an agreed party all go through `launch_trade_party`. The walk is already fed
> from the band's store, and the trade sheet offers no kit choice, so defaulting to `ranging` silently
> took a spear, a sled and a basket off a band's hunters and foragers for a one-worker gift. The
> ranging kit (`default_kits.expedition`) stays the scout's. Pinned by
> `server::tests::a_trade_party_carries_no_kit_unless_one_is_named`.

**So there is deliberately no friction or loss lever on the `trade` block.** A farther destination
already costs more, in food, and a percentage-lost-per-tile dial on top would price distance twice —
once as something the player can provision for and once as goods vanishing for no stated reason.

### Fails closed, on every axis

Empty cargo, cargo the band does not hold, cargo over the carry cap, an unknown material id, a
commodity key that is not the larder's, a destination that is not a resident band, and a destination
with no tie are each a **command failure with a reason** — never a clamp and never a silently
trimmed manifest. Every check runs before anything is drawn, so a refused shipment leaves the band
exactly as it stood (asserted, not assumed).

The band half of outfitting — the resident-band gate, the party bound, the cohort template — is
`server::outfit_detached_party`, so no verb
acquires its own copy of them; the spawn is `launch_party_from_band`. `sim_runtime::FOOD_CARGO_KEY` restates this crate's `FOOD` because
`sim_runtime` does not depend on the sim, and **the server does not trust it**: a non-material line
whose id is not the larder's key is refused, so a drift fails loudly rather than shipping the wrong
good.

### The wire

`expeditionMission` gains `"trade"` (and `"envoy"` for a cargo-less treaty party, whose errand rides
`PopulationCohortState.envoyTerms`), and `PopulationCohortState` gains four appended fields on both
`WorldSnapshot` and `WorldDelta` (one `PopulationSection` serves both):
`expeditionDestinationBand` (the key every command addresses the destination by, never rendered) /
`expeditionDestinationName` (its display twin — the party outlives its target's presence in the viewer's world, so a
name resolvable only at launch has to be *carried*) / `expeditionCargoFood` /
`expeditionCargoMaterials`, which **reuses `MaterialPayoff`** rather than minting a second table and
carries the same three contracts as every material readout in this arc: never summed, empty is *"no
row"* not zero, key always present.

> #### `expeditionDestinationName` IS EMPTY, because bands have no names in this game
>
> **Empty means "no name", not "unknown"** — the same *"empty is no row, never a zero"* contract the
> material rows beside it use. The sim declines to guess, and a client renders whatever it already
> calls that band (its own positional label, "Band 2"), joined on `expeditionDestinationBand`.
>
> It first shipped filled from `starting_unit_label` → **`StartingUnit.kind`**, which is the unit
> *archetype* — `"BandForager"` for every seeded band. So an in-flight party's row read *"Bound for
> BandForager"*, for every destination in the game, **and disagreed with the label the rest of the
> HUD gives that same band**. A wrong name is worse than none: none has a fallback, and a
> plausible-looking one does not.
>
> **The field stays, and it is not cosmetic.** When a second faction lands (#513) a foreign band's
> name has to come from the sim — the client holds no roster to resolve one from. Filling it means
> designing a band naming scheme, which is its own piece of work and not a field default.
>
> **`ExpeditionMission::destination_name` is what crosses the wire; `destination_display` is not.**
> The display form falls back to `band <id>` so the sim's own event feed always has something to
> print, and with no names that id tier is the *normal* path rather than an edge case. It is
> deliberately never published: an id-shaped string on the wire would fight the label the client
> already has. Every feed line carries `destination=<id>` in its `detail`, which is the key a client
> needs to substitute its own label.

`CommandEventKind::TradeDelivered` (`trade_delivered`) is the landing beat — its own kind, because it
is the one expedition event that happens where *other people* live.

**The pack is FOUR fields, because the player asks about it twice and the mass rule takes three
terms.**

| field | answers | shape |
|---|---|---|
| `carryPerWorker` | *"how big a shipment can I send?"* — **before** there is a party | `carry::per_worker_carry` — the **resolved** per-worker carry, never the raw lever — published onto **every** cohort |
| `carryFodderWeight` | *"what does a unit of hay cost me in pack space?"* | `expedition_config.carry.fodder_carry_weight`, same every-cohort echo |
| `expeditionCarryCap` | *"how full is this party?"* — a party already on the map | `party_workers ×` the per-worker carry of the pack **its mission** fills |

The three published terms are the sim's own mass expression, and the client holds it verbatim:

```text
mass = expeditionCargoFood
     + carryFodderWeight   × expeditionCargoFodder
     + Σ (material amount × MaterialDefState.carryWeight)
cap  = party_workers × carryPerWorker
```

They ride **every cohort** rather than only the parties: the outfit UI prices a manifest for a party
that does not exist yet, and `party_workers` is the number the stepper is *choosing*. Same idiom as
`huntPerWorkerProvisions` / `expeditionForecastHorizonTurns`.

> **THE MASS LEVER SHIPS BECAUSE THE SIM MUST NOT REFUSE ON A RULE THE CLIENT CANNOT EVALUATE.**
>
> It was first withheld on the reasoning that a flat material weight was a v1 simplification, retired: every material now weighs what `materials.json` says (`MaterialDefState.carryWeight`). **That is true and it does not decide
> the question**: `per_worker_carry` is no less provisional, and every lever this subsystem echoes is
> a tuning that can move.
>
> What decides it is *"build it, send it, render the refusal"* — which makes the cargo picker a
> guessing game. The player adds hide rows one at a time against a cap meter that cannot move and
> finds out on submit. **A refusal tells the player what went wrong after they got it wrong; a live
> meter stops them getting it wrong.** When a *goods* weight gains a real model — the density axis
> `materials.json` does not author yet — that lever changes, the client's expression changes with it,
> and both move in the same PR: the ordinary cost of a client-side readout, not a new hazard.
>
> **The carrier side is deliberately NOT left on those terms**, because it is the half expected to
> grow — see the callout below.
>
> **The server-side refusal is unchanged and remains the authority.** The meter is a courtesy that
> keeps the player from ever meeting it.

> #### ⛔ THE CARRY IS RESOLVED BY THE SIM; THE CLIENT OWNS ONLY THE MULTIPLICATION
>
> `carryPerWorker` publishes **what one worker on this shipment carries**, not
> the porter row's raw `lift_per_worker`. Today they are the same number — a party carries what its people can
> carry — and the field is still deliberately not documented as the second one (issue #626).
>
> **What the distinction buys is a bound on what the client's copy of the rule contains.** `cap =
> party_workers × per_worker_carry` is a *formula*, and a client holding a formula holds an
> assumption about what carry depends on: today, *"workers, and nothing else"*. Carry is the term
> expected to grow a carrier-side model — a cart, a wagon, a `trade_carry` equipment stat, a road
> grade — and the day one lands, a client multiplying a raw lever renders a cap the sim does not
> enforce, in whichever direction the model moved, **with nothing failing**: the meter just lies.
> Publishing the resolved number leaves the client owning one multiplication, which no carrier model
> can invalidate.
>
> **The goods weights stay raw lever echoes, deliberately.** What a unit of hay or hide costs in pack
> space is a property of the *cargo*, not of the carrier, so they acquire no carrier-side model to
> resolve and gain nothing from the same treatment.
>
> **TWO EXPRESSIONS, EACH WRITTEN ONCE, AND EVERY CONSUMER CALLS ONE.**
> `carry::per_worker_carry` answers the per-worker question and
> `carry::carry_capacity` is its product with the party. The launch refusal (`resolve_shipment`) and the
> per-mission `expeditionCarryCap` are both the second; the every-cohort echo is the first. **Neither
> is ever restated at a call site** — and that is a rule about the model that is *not* per-worker: a
> wagon holds what it holds however many people walk beside it, so it attaches inside
> `carry::carry_capacity`, where a consumer that multiplied a per-worker number itself could never see
> it. The refusal would enforce the wagon while the published cap went on quoting `workers ×
> per-worker`, and nothing would fail. So the snapshot takes the **config** down to the cohort row
> (`ExpeditionLevers::trade`, the one borrow in a struct of scalars) rather than a pre-multiplied
> scalar, and resolves **per band row** rather than once per capture: an input that comes to vary by
> band — a cart kit — is then a change to the resolver's arguments and nothing else.
>
> **What the WIRE shape still assumes is that carry is linear in the party.** The client is handed a
> per-worker number and multiplies, so a model that is not linear — that same wagon — is a change to
> what the field *publishes*, not merely to what resolves it: a cap-shaped answer would have to cross
> instead, and before launch there is no party to hang one on. That is a wire question for the day a
> wagon exists, and a different question from the one this seam settles.
>
> Pinned by `bin/server.rs`'s `the_published_per_worker_carry_is_the_cap_the_launch_command_enforces`,
> which reads the carry off the **encoded envelope** and asserts both sides of the boundary — a
> manifest of exactly `party × published` launches whole, one epsilon over is refused with the larder
> untouched. It is asserted against the *published* number rather than against the config because a
> carry model that grew server-side but skipped the resolver would satisfy an equality with
> the porter row's `lift_per_worker` and still mis-meter every client. It lives with the launch command rather
> than in `tests/trade_expedition.rs` because that harness spawns its party by hand and never
> consults the cap, so neither half of the boundary is observable from it.

**The three carry different wire bounds, deliberately.** The published carry is asserted
**positive** for the horizon's reason — a `0` lets a client render a zero cap and refuse every
manifest a player could build, so the resolver must preserve the lever's validated positivity
whatever it later multiplies it by. `fodder_carry_weight` is asserted
only **finite and `>= 0`**, because `0` is a legitimate setting on a *goods* weight (*"materials are
weightless"*) and asserting positivity would pin a tuning as if it were a rule.

**`expeditionCarryCap` resolves per mission**: a trade party's and an army's packs are
`carry::carry_capacity` — the **resolved** carry times the party, per the callout above. `0` is a
scout's, a stationed party's and a resident band's answer.
Pinned by `trade_expedition::{every_cohort_publishes_the_shipment_mass_levers_on_the_wire,
a_trade_partys_carry_cap_is_quoted_at_the_resolved_shipment_carry}` — the first composes a real
shipment's mass out of nothing but wire fields and checks it against the published cap, the second
asserts the cap is `carry::carry_capacity`'s product **and not** the hunt lever's, after first asserting
the two numbers differ so "quoted at the right one" is falsifiable.

### The food ledger gained two terms, and one of the holes was pre-existing

A shipment moves food between larders through neither `foodIncome` nor `foodConsumption`, so
`PopulationCohortState.transferReceived` / `transferSent` were added to close it — and the **same**
pair closes the crossings between linked camps (then the retired pooling, now a logistics
delivery), which had been moving food between larders untracked since turn one. The full argument, the identity and the reset window live in
`.claude/rules/core_sim/campaign.md` → the transfer callout; what belongs here is which expedition
seams write it: the launch draw (cargo **and** the walk's larder, for both this verb and the scout's),
the shipment's arrival at the destination, and every fold-back including the in-camp cancel.

---

## An envoy, and what a shipment's bundles pay home (#233)

**An envoy is a trade party with no cargo** (`send_envoy`, `handle_send_envoy` →
`launch_trade_party` with `ShipmentCargo::Lines(empty)` and `ShipmentTerms::Envoy { proposed,
outcome }`): provisioned like a scout, walking to `aim`, the same arrival rule and the same
lost-destination guards. The `Arrived` arm posts the treaty proposal instead of a delivery
(`dealings::post_envoy_proposal`) and the envoy waits in the camp (`AwaitingOrders`); the `Returning`
fold-back reads `outcome` and tells its people (`dealings::report_envoy_home`). The launch's feed line
reads `mission=envoy`.

**`Expedition::exchange_return`** is the store of goods the party walks home **whatever becomes of its
cargo's dealing** — the payment an agreed-trade bundle made on arrival. A covered part the receiver
could not pay for rides apart on `Expedition::unpaid_return` and is booked `ShipmentReturned`, not
`ExchangeIn`. `fold_party_into_band` takes both beside `cargo` and returns them on the
`FoldBack` (`exchange_*`, `unpaid_*`); `book_home` books the first
`ExchangeIn` and the second `ShipmentReturned` against the consignee and `book_defected` folds it into the defection's books. Every
fold-back site passes it (`Returning`, a cancel in camp, a defection), and the checkpoint carries it
with the party.

## The Attack mission — a marching unit's party

`ExpeditionMission::Attack { target: BandId, unit: UnitId, target_name }` (wire `"attack"`, party noun `"marching"`) is
launched by `unit_march`, never by an expedition verb. It is a detached cohort with its own `BandId` and the home
band's `BandName`, no `ResidentBand`, an item-less kit and its own `BandEquipment` (the unit's weapons); `war::advance_war`
walks, feeds and starves it, and `advance_expeditions` leaves it alone until it is `Returning`, when the ordinary
fold-back returns its people, pack and gear to the home band (`PartyGear`). A party out of food has no provision arm of
its own: the war system eats it and desertion is the war system's. `expeditionCarryCap` publishes `workers x per-worker carry`
for it, as for a shipment.

## A stationed party — contact now, news later (issue #774)

Design of record: `docs/plan_contact_and_logistics.md` → "Settled by #774". The fifth verb on the one
traveling-party system, and the first use of the connection primitive that is not a route: the posted
people are standing with the host, but a tie is how well the home band knows the host, so it rises
only as news reaches home, and news travels at the pace a runner walks.

`ExpeditionMission::Station { host_band, host_name }`, launched by `station_expedition <faction>
<band> <party_workers> <host_band_id> [kit <id>]` (`StationExpeditionCommand`, proto field **84**).
The kit resolves against the `expedition` job exactly as a shipment's does
(`server::resolve_expedition_job_kit`, shared by both verbs). The host's name is read off its
`BandName` at launch and carried, for `destination_name`'s reason: the party outlives the host's
presence in the viewer's world. The host is followed by `BandId`, so a fission that keeps the id with
one half keeps the post.

### The launch gates, all before anything is drawn

`server::resolve_post` refuses, each as a command failure with a reason, and a refused launch leaves
the band exactly as it stood: the shared resident-band and party-size gate
(`outfit_detached_party`); a host that is not a resident band (a detached party is not one); the host
being the home band; a host the home band's **people** never met (`ConnectionLedger::launch_aim`
returns `None` — exactly the shipment's gate; a parked edge from any band of the people passes); and,
for a host of **another people**, that
people's hospitality. A same-people host never asks it. **The one faction comparison on the whole
path** is `FactionHospitality::admits(treaties, host, from)` (`factions.md` -> "Hospitality") —
asked at launch and again every turn of the post. A launch draws workers and the kit and nothing
else: **no provisions, no cargo**.

### Phases

`Outbound` walks toward **`Expedition::aim`**, the tile the party's people believe the host is at —
never the host's live tile for free (see "A party aims at what its people know" below). It arrives
on the comm-range proximity a shipment uses, and only on a host the party knows the position of this
turn; arrival flips to the new `ExpeditionPhase::Stationed` (wire
`stationed`) with one `ExpeditionArrived` line (`status=stationed host=<id>`). `Stationed` stays and
follows: it chases the host's live tile whenever it is not standing on it (the party is standing with
them, which is presence). `Returning` and the fold-back
are the shared path. `Stationed` is genuinely new state — no other phase both stays and moves.

### The tie rises only on landed reports

A stationed party credits nothing to the ledger directly. The tie `home -> host` gains
`gain_per_contact` for each landed `StationReport` (`ContactsThisTurn::record`, below), exactly as a
returning scout's flushed report does, and decays at the ordinary rate on every turn no report lands.
A far post's tie therefore keeps fading for a runner's walk after arrival, then climbs one contact per
landed report to full and holds there while a report lands each turn; inside the comm range it rises
from the first turn the party has news. A tie that decayed to nothing is parked, not deleted, and a
landing report raises it again; no post-ending check reads the tie's strength, so a parked tie never
ends a post. See `connections.md` -> "A stationed party's reports". **One-way**: the host gains no edge
toward the sender, and the party is not a contact subject (subjects are resident bands only).

### The news is a stream of reports, a runner's walk behind

A station party does **not** use the scouts' "flush only inside the comm range". Each turn the observe
pass's output (`pending_reveal` and `pending_contacts`, which already carry the observed turn) is
bundled into one `StationReport { land_turn, tiles, sightings }` on `Expedition::station_reports`:

```text
d          = hex distance, the party's tile to the home band's LIVE tile, at dispatch
delay      = 0                                        if d <= effective_comm_range()
           = turns_for(path time past the first
             effective_comm_range() hexes, runner pace)  otherwise
           = no report yet                            with no way home
land_turn  = dispatch turn + delay
```

`station_report_delay` is that function. The runner walks by travel time (`travel.md`,
`Traveller::Runner`), so closed ground and roads change the delay. With no way home the party keeps
its buffers (`pending_reveal`, `pending_contacts`) and bundles them on the first turn there is one.
Each turn every report with `land_turn <= now` lands as the scout flush lands its buffer — tiles
through `FactionVisibilityMap::discover` (`Discovered`, never `Active`), sightings through
`ContactsThisTurn::record` with the **observed** turn and so the landed turn on clocks 2 and 3. The
home ledger's `last_seen_turn` therefore trails `last_contact_turn` by exactly the walk. Raising
`comm_range_tech_factor` widens the instant zone until a report is instant anywhere; that is the hook,
not a second mechanism.

**The reach is on the wire**: `PopulationCohortState.commRangeTiles` (`snapshot.fbs`, appended last; decode key
`comm_range_tiles`) is `effective_comm_range()` echoed on every cohort, the `moveFerryReachTiles` idiom — global
config, derived at capture, never saved. A client quoting a report's delay reads it, the cohort's
`bandMoveTilesPerTurn` and `station_report_delay`'s two branches above. Pinned by
`station_expedition::the_comm_range_is_published_on_every_cohort_row`.

- **The runner also carries who the host knows, one hop.** When a turn's report is bundled, the
  host's LIVE and FRESH outgoing ties (`ConnectionLedger::live_sightings_of(host, since_turn)`:
  every edge `host -> X` with `strength > NO_TIE` and `last_contact_turn >= since_turn`) are merged into its `sightings`, except the home band itself, the host
  and any band the party sighted directly that turn (a direct sighting is fresher and wins, via
  `or_insert`). Each is a `Sighting` taken from the HOST's edge: its `last_seen_position`,
  `subject_name`, `subject_faction` and `last_seen_turn` as the observed turn. It lands exactly like
  the party's own sightings, as `ContactsThisTurn::record_report(home, X, ..)`: news, never a
  meeting, so no gathering and no belief; clock 1 holds the host's memory (and the never-backwards
  guard protects a fresher one home already holds) and clocks 2 and 3 hold the landing turn. Never
  X's own ties. **Fresh means contacted last turn**: `since_turn = current_turn -
  LEDGER_CONTACT_LAG_TURNS` (1), because `advance_expeditions` runs in `Population` and
  `advance_connections` stamps a turn's contacts later in `Visibility`, so the newest contact the
  ledger can hold at bundling is the previous turn's. A live but stale host tie is not carried:
  carrying it every turn would pin home's `home -> X` at full while the host's own bleeds out, so
  home would know X better than the host does. A host of another people carries too: the post is gated on hospitality, and these
  ties feed the knowledge rider's watching channel (`connections.md` -> "Knowledge is the third
  rider"). The carried sightings live inside `StationReport::sightings`, so they ride the
  checkpoint with the `Expedition` and no saved shape changed. Pinned by `station_expedition.rs`:
  a far band's tie lands on the landing turn and not before; a parked tie, the tie back to the home
  band and a gathering are all absent; a band seen directly and known to the host lands once at
  the direct position.
- **A landed sighting counts only when it is news.** The landing loop passes a sighting to
  `record_report` only if its observed turn is greater than the home edge's `last_seen_turn` (or
  there is no edge). A carried tie re-delivers the host's memory every turn its edge is kept fresh;
  the same old observation is not a contact, so it neither raises strength nor refreshes clock 3,
  and an observation nobody renews bleeds out on the ordinary clock. The party's own direct
  sighting of its host is a turn newer each turn, so it always passes. Pinned by
  `station_expedition::{a_stationed_posts_landed_reports_advance_clock_one_every_turn,
  a_carried_tie_that_is_not_news_does_not_hold_the_home_tie_up}`.
- **The fold-back lands every report still in transit** (`Returning` and near home, or home
  unresolvable) — the party carries its own news home. A party with no home band to report to
  simply loses it, as a scout loses its findings.
- **Tiles in transit count as already seen**: the observe pass does not re-report ground a runner is
  carrying, and does not charge the wayfinding gear for it again.
- **`party_owes_a_report` includes reports in transit**, so a recall in camp with news still on the
  way takes the `Returning` path (only that arm lands them) rather than the in-camp cancel.
- **Reports ride the checkpoint** with the `Expedition`, as does the `aim` (`SAVE_FORMAT_VERSION` 40).

### The home band feeds the party

The party carries no larder: no launch draw, no upkeep, no replenish (the provisions arm is
`Scout | Trade` only). From launch until fold-back its workers are charged to the **home band's** meal
each turn, at the working-age ration, as part of that band's ordinary consumption —
`work-party.md` → "The home band feeds its party" applied to a detached party.

- **The seam is `DemographicState::party_working`** (`systems/population.rs`):
  `stationed_party_workers` sums, per home band, the working-age head-count of every party whose
  mission is `fed_by_home_band()`; the meal's demand counts those mouths, and nothing else (they bear
  no children and age no further). The pre-pass that prices the breeding ceiling's would-be births
  takes the same number, so the two cannot diverge.
- **The larder identity is unchanged**: the charge is inside `last_food_consumption`, the larder's
  one debit, so `larder_delta == -foodConsumption` (plus the other terms) closes to the fixed-point
  unit. `last_food_need` includes the party, so a band that cannot cover it shows a `foodShortfall`
  and its people take the deficit like any other hunger.
- **The forward readings count the same mouths.** `PopulationCohort::fed_party_workers` is that
  head-count as the turn's meal took it (rewritten every turn, one turn stale across a launch or a
  fold-back); `snapshot::band_food_terms` adds it to the band's own working bracket, so the home
  band's `turnsOfFood` and the hunting need clock reckon on the party's rations too.
- **The party row publishes the not-food-limited runway** (`turnsOfFood` 999): its pack is empty by
  design, and an empty pack must not read as a famine.

### What ends a post

Checked each turn while `Outbound` or `Stationed`, in this order; any one turns the party `Returning`
with an `ExpeditionRecalled` line whose detail is `status=returning reason=<token> host=<id>
expedition=<bits>` (`host=` is the key a client swaps its own band label in by, as `destination=` is
on a shipment's lines):

| reason | when |
|---|---|
| `home_gone` | the party's home band no longer exists (nobody to feed it or take its reports); checked first, and the party then folds where it stands through the `home_pos.is_none()` path |
| `host_gone` | the host `BandId` no longer resolves to a resident band |
| `hospitality_closed` | the host's people are not the party's and have withdrawn their hospitality |
| `host_not_found` | the party stands on its aim, does not see the host, and the host is not its own people (written by `advance_expeditions`; `host=` rides along) |
| `recalled` | the player's `recall_expedition` (written by the verb, with `host=`) |

**A home band that cannot cover its party's rations does not end the post.** The party stays and
the tie goes on rising on landed reports; the shortfall is the band's, borne through the ordinary meal its
demographics already run (a non-zero `foodShortfall`, starvation by the usual rules). Nothing is
gained by walking the party home, so bringing it back for hunger is the player's recall.
### A party aims at what its people know

Applies to a stationed party's `Outbound` phase and a shipment's alike, through one helper
(`steer_toward_target`). `Expedition::aim: Option<UVec2>` (`None` for the other verbs) is the tile
the party is walking toward, and it rides the checkpoint with the `Expedition`.

- **At launch** (`resolve_post`, `resolve_shipment`) the aim is `ConnectionLedger::launch_aim`: the
  target's live tile when the sender knows it (the target is the sender's own people — your own
  bands are always visible to you — or the target's tile is `Active` on the sender's fog map),
  otherwise the freshest `last_seen_position` across every edge from any resident band of the sender's
  people to the target, live or parked (`launch_aim` returns `None` when there is none, and the launch
  gate refuses with *"your people has never met <band>"*). **The shipment (`check_destination`) and the
  station post (`resolve_post`) share this gate**: knowing the target is the people's, so a band whose
  own edge is parked or absent can still launch when a sibling holds one or the target is on the map.
- **Each `Outbound` turn** the aim becomes the target's live tile only if the target is the sender's
  own people, or the party sees the target this turn (its BandId is among the observe pass's
  sightings, read before the station bundle drains `pending_contacts`). Otherwise the aim is kept
  and the party walks to it.
- **Arrival** is within comm range of the target's live tile **and** the position known this turn.
- **Not found.** Standing on the aim with the target unknown ends the trip: `Returning` plus an
  `ExpeditionRecalled` line. A post's line is `status=returning reason=host_not_found host=<id>
  expedition=<bits>`; a shipment's is `status=returning reason=destination_not_found
  destination=<id> expedition=<bits>`.

Pinned by `station_expedition::{a_party_finds_no_sign_of_a_host_that_moved_out_of_sight,
a_party_that_sees_a_host_that_moved_a_little_stations_with_it,
a_same_people_host_that_moved_is_followed_without_sight, an_aim_set_mid_walk_survives_a_checkpoint_round_trip}`
and `trade_expedition::{a_shipment_that_finds_nobody_where_the_destination_was_comes_home_with_its_cargo,
a_shipment_that_sees_a_destination_that_moved_a_little_delivers}`, each not-found case paired with a
control that sees the target.

### Tests

`core_sim/tests/station_expedition.rs` drives real turns: a far post's tie decaying until the first
report lands, rising by exactly one contact per landed report to full and holding there for 100 post
turns beside a control edge that bleeds out (the parked tie raised again included), with the host
gaining no edge; the tie rising from the first report inside the comm range; the report lag equal to the runner's walk past the comm range;
lag 0 under a widened comm range; `Discovered` not `Active`; the fold-back landing in-transit news;
each ending, and a starving home band keeping its party; the meal against a twin world and the larder identity in fixed point; the checkpoint
round trip with reports in transit; the mission, host and phase off the encoded frame. The launch
gates and the recall verb are `server::tests::{a_station_order_*, every_station_refusal_*,
a_stationed_party_can_be_recalled_*}`.
