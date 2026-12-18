---
paths:
  - "core_sim/src/{demographics_config,generations,supply,supply_network_config,fixed_store}.rs"
  - "core_sim/tests/fixed_stores.rs"
  - "core_sim/src/{sedentarization,sedentarization_config,settlement_stage_config}.rs"
  - "core_sim/src/{mobility,mobility_config}.rs"
  - "core_sim/src/{wellbeing_config,victory,provinces,start_profile}.rs"
  - "core_sim/src/metrics.rs"
  - "core_sim/src/data/victory_config.json"
  - "core_sim/src/starting_loadout.rs"
  - "core_sim/src/scenario/bands.rs"
  - "core_sim/src/data/start_profiles.json"
  - "core_sim/tests/starting_loadout.rs"
  - "core_sim/src/systems/{population,trade,breeding_shed}.rs"
  - "core_sim/src/snapshot/population.rs"
  - "core_sim/src/data/{demographics_config,supply_network_config,sedentarization_config,mobility_config}.json"
  - "core_sim/tests/{supply_network,sedentarization,founding_lines,breeding_shed,mobility_score,mobility_override_takes_effect}.rs"
  - "core_sim/src/lineage.rs"
  - "core_sim/src/spoilage.rs"
  - "core_sim/tests/storage_lesson.rs"
  - "core_sim/tests/lineage_contact.rs"
---

<!-- Extracted verbatim from lines 48-51;4382-4760 of core_sim/CLAUDE.md at blob dcc757587f8c9308590997ee600abc64a34e6712
     (the PRE-SPLIT original — read it with `git cat-file blob dcc757587f8c9308590997ee600abc64a34e6712`;
     core_sim/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# Campaign loop & system activation

## Config files

| File | Purpose |
|------|---------|
| `src/data/turn_pipeline_config.json` → `population` | The place-based morale levers: `attrition_penalty_scale` (**0.2**), `hardness_penalty_scale` (**0.05**), `attrition_morale_tolerance` (**0.05** — terrain attrition up to this rate drains no morale; finite, `>= 0`), `fresh_water_morale_bonus` (**0.005** — morale per turn on fresh-watered ground; finite, `>= 0`). OPENING VALUES, playtest levers; the last two are stageable in the Workbench as the `turn_pipeline` kind (env `TURN_PIPELINE_CONFIG_PATH`) |
| `src/data/sedentarization_config.json` | Sedentarization Score tuning (a tether readout that gates nothing): EMA `smoothing`, input `weights` (domestication/surplus/resource_density/population/belief), and saturation `references` |
| `src/data/mobility_config.json` | Mobility Score tuning (strict: required fields, unknown keys refused, no hand `Default`): EMA `smoothing` (**0.95**, in `[0, 1)`), input `weights` (`skills` **0.5**, `distance` **0.5**, finite and `>= 0`), and `references.hexes_per_turn` (**1.0**, `> 0`, equal to `labor_config.json` `band_move_tiles_per_turn` so a band walking every turn at full pace saturates). OPENING VALUES, playtest levers; stageable in the Workbench as the `mobility` kind, env override `MOBILITY_CONFIG_PATH` |
| `src/data/demographics_config.json` | Demographic population tuning: `initial_distribution` (children/working/elders split), `consumption` (per-capita food draw + per-bracket factors), `startup` (`food_reserve_days` seeded into each band's larder + `well_fed_morale_bonus`), **`keeping`** (how food keeps, #706 — `classes`, each `{ id, shelf_life_turns }`: **`flesh` 4.0**, **`fresh_plant` 8.0**, **`dry` 60.0**; `startup_class` **`dry`**, the class the opening reserve is seeded into; `plant_fallback_class` **`fresh_plant`** / `kill_fallback_class` **`flesh`**, where a take's food lands when no species says; **`preservation`** (#708, a list of `{ rung, class, shelf_life_turns }` — the value a class's shelf life takes while a band holds that store rung: `camp_stores:drying_rack` flesh **20** and fresh_plant **30**, `food_stores:storage_pit` dry **120**, PLAYTEST DIALS; see "What a store buys" below); **`fixed_stores`** (#709, a list of `{ rung, capacity }` — a tile store's capacity in food units, `food_stores:storage_pit` **400**, ≈150 people × 20 turns, a PLAYTEST DIAL; see "A storage pit is its band's second larder" below). Validated at parse — unique ids, finite positive shelf lives, every named class present — and every fauna/flora species' `keeping` is reconciled against it at boot; see "Food spoils by keeping class" below), `births` (`birth_rate` + the `reserve` stock factor (`bonus`/`saturation_turns`) + the `trend` flow factor (`surplus_gain`/`surplus_saturation`/`deficit_penalty`/`deficit_saturation`); morale-independent), `maturation_rate`/`aging_rate`/`elder_mortality_rate`, `scarcity` (starvation + per-bracket vulnerability, deficit-capped), `lineage.founding_lines` (`L`, **8**, a `NonZeroU16` so `0` is a parse error — how many founding lines a starting band holds; see "Founding lines" below), `lineage.people_per_line` (`K`, **19**, a `NonZeroU16` — how many people one line carries before births stop; an isolated starting band ceilings at `L × K` = 152, pinned above the shipped `band_size` by `demographics_config::tests::the_shipped_starting_band_opens_below_its_breeding_ceiling`; see "The breeding ceiling" below), `lineage.free_breeding_at` (**500** PEOPLE, a `NonZeroU32` — the head-count at which a people breeds freely for good: a people is latched into `FreeBreedingPeoples`, and no population of it is capped again, in the pre-pass of the turn a breeding population opens at it or its own ceiling is at least it and its uncapped births carry it there (that turn's births are uncapped, so the head-count can pass it); before the latch the effective ceiling is `min(shared ceiling, free_breeding_at)`; pinned above the shipped `L × K` by `demographics_config::tests::the_shipped_lone_band_ceiling_sits_below_the_free_breeding_size`, so a lone band opens capped; see "The breeding ceiling" below), `lineage.shed_share` (**0.25**, an `f32` validated in `(0, 1]` at parse: the share of a breeding population's excess over its ceiling that leaves each turn, a PLAYTEST DIAL; see "Shedding above the ceiling" below), `cold` and `heat` (the two temperature tails — `onset_temp` / `mortality_scale` / `max_mortality` plus each tail's own `child_vulnerability` 1.25 / `working_vulnerability` 1.0 / `elder_vulnerability` 1.5, a different ordering from `scarcity`'s; see “The cold/heat death model is PUBLISHED” below for why the two tails differ in all three parameters and why both are calibrated ahead of the map's current range). **This file is the SOLE source of demographics tuning** (#350): `demographics_config.rs` has no hand-written `Default` impls — `DemographicsConfig::default()` parses the builtin JSON, and every field is required with `deny_unknown_fields`, so a missing or unknown key is a parse error rather than a silent fallback to a second set of numbers that can drift (it did: `per_capita_draw` was 0.03 in Rust against 0.16 here). Do not re-add `#[serde(default)]` — the root `Default` parses through serde, so a container-level default would make it recurse. **The loader is strict to match**, and that strictness is no longer demographics-specific: it now lives in the shared `config_load.rs` seam and applies to every boot config (see `.claude/rules/core_sim/config-loading.md`). Strictness without a loud loader would only move the silent substitution one layer out — the whole file instead of one key |
| `src/data/start_profiles.json` | Campaign initialization. Per profile: `food_modules`, `victory_modes_enabled` (AI tuning is per seat and lives in `sim_ai/data/ai_profiles.json`, not here) and a required, ordered **`archetypes`** array — one entry per kind of people (shipped: `major`, `minor`; `factions.md` → "Start archetypes"). Each archetype carries `id`, `display_label`, `min_separation`, `default_count` and the per-people opening: `starting_units` (`kind`/`count`/`band_size` — major 30, minor 12), `starting_knowledge_tags`, `inventory` — plus the **required** `opening_loadout` block (the minor's is the major's with `kit_defaults` empty; the figures below are the major's): `pickable_materials` (`bone`, `fibre`, `hide`, `wood`, `stone` — the picker's list, in the order it is drawn), `material_defaults` (`bone 2` / `fibre 12` / `hide 6`) and **`kit_defaults`** (`big_game 5` / `trapping 5` / `gathering 7` — one kit per hand on the shipped 30-person band). Together they are the **opening band's** default outfit (load 47 against its ≈ 47 goods allowance), APPLIED after the world-build meal, not suggested; a splinter's default is `split_default_outfit`, not these. ⛔ **There is no budget in this file**: what a band may outfit is its CARRY less its larder (`.claude/rules/core_sim/band-carry.md`), and the retired `material_points` key is **refused at load**, not ignored (`start_profile::the_retired_material_points_key_is_refused`). `StartProfiles::validate_against_materials` rejects a pickable or default naming a material the roster does not carry, and `validate_against_equipment` rejects a `kit_defaults` key the equipment roster does not carry **or one whose `uses` is empty** — both run from `build_headless_app`. Defaults over the band's allowance are fitted at apply (`fit_to_carry`, materials cut before tools); the full rules are `starting-loadout.md` |
| `src/data/supply_network_config.json` | Supply-network tuning: `reach_tiles` (connection radius, in **hex steps**), `reach_tiles_in_tribe` (**5**: the free pooling reach of a pair of bands in one tribe, a value not a multiplier), `reach_tiles_with_messengers` (**4**: the free pooling reach of a people that knows `messengers` — a value, not a multiplier; see the Supply Network section below; staged by the Workbench kind `supply_network`, proto 13, env `SUPPLY_NETWORK_CONFIG_PATH`, validated against the trail's reach at the edit) (the retired pooling's `throughput_per_turn`, `friction` and `min_transfer_fraction` levers are gone; goods move by `logistics_config.json`, see `logistics.md`) |
| `src/data/wellbeing_config.json` | Civilization Wellbeing tuning: `discontent` (`content_morale`/`floor_morale` productivity curve, `grievance_gain`/`grievance_decay`/`trapped_multiplier`), `productivity` (`floor_mult`, `discontent_weight`), `migration` (own morale-scaled onset: `morale_threshold`, `max_rate`, `base_reach`, `attractive_morale`, `min_morale_gap`, `dependent_weight`), `independence` (`grievance_threshold` — see `independence.md`), `culture` (the near / far from the ancestors morale term: `near_bonus`, `away_drag`, `belief_half_saturation` — key table in `belief.md`), `cohesion` (`base_ceiling`, `belief_lift`, `belief_half_saturation`, `drag` — table in `belief.md`), `leadership` (`popularity_per_met_order`, `strain_per_falling_order`, `starvation_strain`, `starvation_full_at`, `egalitarian_sensitivity`, `drift_per_met_order` — table in `leadership.md`) |
## Scenario section

The **bands** section of a scenario file (`core_sim/src/scenario/bands.rs`; the loader is
`scenarios.md`). A listed faction spawns these bands, in file order, **instead of** its archetype's
`starting_units`. A faction the file does not list spawns as its profile says. Every key is
required except `outfit`, `leader`, `auto_craft` and `stock`.

| key | meaning | refused when |
|---|---|---|
| `factions[].faction` | Faction index (`0` is the human) | listed twice, or absent from the built world |
| `factions[].knowledge` | Tags **added** to the archetype's `starting_knowledge_tags`, each seeded **fully known** (progress `1.0`), not at the tag's start-profile `progress` | a tag `start_profile_knowledge_tags.json` does not carry (the profile path only warns; a scenario refuses), or a tag listed twice |
| `factions[].bands` | The faction's bands. **The first holds the opening outfit window** (`stamp_starting_loadout` opens it on the lowest `BandId`, and scenario bands spawn first) | empty |
| `bands[].id` | The band's name inside the file; later sections refer to the band by it | used twice anywhere in the file |
| `bands[].at` | `[x, y]`, used **exactly**, with no faction-start offset and no nearest-land search | off the map, or water |
| `bands[].size` | Head-count | `0` |
| `bands[].ages` | `children` / `working` / `elders` shares, in place of `initial_distribution`; **divided by their sum**, so the head-count is `size` | any negative, or sum off 1 by more than `AGES_SUM_TOLERANCE` |
| `bands[].founding_lines` | `L` for this band, in place of `lineage.founding_lines` | `0` |
| `bands[].larder` | `[{ class, amount }]`, the larder **exactly** (`[]` is an empty larder), in place of the `food_reserve_days` reset | unknown keeping class, class listed twice, negative amount |
| `bands[].outfit` | Optional `{ kits, materials }` (name → count), replayed as `SetStartingLoadout`, so it **replaces** the default fitted to this band (the faction's first band's, which holds the game's opening window) or is stated in a window the loader opens for the band (any other band, `scenarios.md`). Absent keeps that default and opens no window; the default exists only for the faction's first band, so a later band with no `outfit` opens with no gear (shipped `start_stock_fraction` is `0.0`) unless the file gives it `stock` | unknown kit, kit with empty `uses`, unknown material, a kit or material key repeated, or the window's own refusals (`OverCarry`, …) |
| `bands[].leader` | Optional `bool`. `true` gives the band a leader (`BandLeadership::appoint`: kind from the band's own culture axis, name from the leader-name catalog for the band id; the file names neither), as a setter before the outfit and labor replays, so a `band_order` entry has a leader to order through. Absent leaves it to emergence | the band has no culture layer yet, at `bands[j].leader` |
| `bands[].auto_craft` | Optional `bool`. `true` switches the band's bench auto-craft on, replayed through `command_seam::apply_set_auto_craft` (the body of `bench_auto <faction> <band> on`) after the outfit and before labor, so the bench fills from the gear the outfit left. Absent leaves it off | the verb's own band lookup refusal, at `bands[j].auto_craft` |
| `bands[].wounded_soldiers` | Optional `{ count, turns }` (both required inside it, unknown keys refused), #1052. After the soldiers are dealt (`bands::apply_wounded_soldiers`, right after `apply_soldiers`), `count` of the band's Warrior-row soldiers are wounded for `turns` turns through `PopulationCohort::apply_wounded` (every one a warrior), so the guard Squad's published `wounded` reads them on the load frame. Absent wounds nobody. Not exported | `count` or `turns` of `0`, or `count` above the soldiers the band stands (at `bands[j].wounded_soldiers`) |
| `bands[].stock` | Optional `{ kits, items, materials }` (name → whole count; all three keys required inside it; a repeated key is refused). A settled stock written straight into the band's inventory after the outfitting windows close (`bands::apply_stock`): kits expand to their items, `items` names loose equipment (the bench tools no kit holds: `loom`, `tanning_frame`, `bone_awl`, `billet`), `materials` deposit at the opening reading. Each item is a fresh batch at its default tier, added to what the band already holds; the carry cap is not applied. Valid with `opening` true or false. Absent adds nothing | unknown kit, kit with empty `uses`, unknown item, unknown material (at `bands[j].stock.kits\|items\|materials.<id>`); a negative or non-integer count (a serde error, `line L, column C`) |

The band's `StartingUnit` kind and tags are the archetype's **first** `starting_units` entry. An
archetype with none is refused, because there is nothing to spawn the band as.

**Export** writes every faction that has a band and fits `world.archetypes`: `at`, `size`, `ages` (the elders share is the remainder, so the three sum to one), `founding_lines`, the larder by keeping class, `knowledge` (tags held at the completion threshold), and, on every band, `outfit` as whole kits read greedily off the gear it holds (roster order) plus the whole units of each material the human archetype's pick list names, `leader: true` on a band that holds one, and `auto_craft` when on. A band opens at exactly the `size`, `ages` and `larder` the file states (`finish_scenario` stamps them again after the build turn). Gear no kit is made of and the materials the pick list lacks are written as the band's `stock` (`items`, `materials`); hay and worn or crafted-tier gear are noted.

## Campaign Loop & System Activation

### Start Flow
- **Boot idle → `new_game`**: `bin/server.rs` boots **IDLE** — it binds its ports and command
  listener but does **not** run the Startup worldgen, so no world exists and nothing is captured or
  broadcast (Bevy's `Startup` schedule only fires on the first `app.update()`, so simply not calling
  `run_turn` leaves the world ungenerated; `ElevationField` stays uninserted, so the Snapshot stage
  must never run on the empty world — see the `world_active` guard). A world is generated **on
  demand** by `new_game <preset_id> <width> <height> <seed> <profile_id> [<archetype_id>=<count> ...]` (proto field
  **43**; `seed == 0` randomizes, mirroring `map_size`/ResetMap; an unknown `profile_id` or an unknown
  `archetype_id` is rejected without building, an unknown `preset_id` falls through to the worldgen
  default). The trailing **`<archetype_id>=<count>`** tokens are the player's New Game picks, one per
  start archetype — **peoples other than the player's own, not roster size**. **An archetype left off
  means its UNATTENDED count** (`unattended_archetype_counts`): its `default_count` pin in
  `start_profiles.json`, else none. The shipped pins are `null`, so on the shipped profile an unlisted
  archetype and an explicit `=0` build the same world — they remain different *requests*, and a pin is
  what separates them. The New Game screen's pre-selected counts are a different question entirely
  (`archetype_capacities`, derived from the map), which is why the client sends its picks explicitly
  rather than omitting them — see `.claude/rules/client/new-game-setup.md`. A count above what the
  grid seats is clamped, in catalog order, with a warning, never refused
  (`.claude/rules/core_sim/factions.md` → "The map decides the ceiling"). `new_game` and `map_size`
  (ResetMap) share one world-build helper (`rebuild_world_from_config`). A `turn` sent **before** a
  world exists is rejected with a warning. See `server-dev`'s boot flow in `bin/server.rs`.
- **Data**: `StartProfile` records with `starting_units`, `starting_knowledge_tags`, `inventory`
- **Spawn**: Worldgen seeds the profile's `starting_units`, unlocks `ScoutArea`, `FollowHerd`. Each spawned band's head-count comes from its unit's `band_size` (config lever in `start_profiles.json`; falls back to `DEFAULT_STARTING_BAND_SIZE` = 30 in `start_profile.rs`) — no hardcoded size. `late_forager_tribe` ships a **single ~30-person band** (labor-pool scale per `docs/plan_early_game_labor.md`), not the retired four-band/900-person opening.
- **Camps**: Transient settlement-likes with `PortableBuildings`, `CampStorage`, `DecayOnAbandon` (backlog — not yet built)
- **Sedentarization**: implemented — see the dedicated section below.
- **Settlements are derived, never founded** (#176): there is no founding command. A settlement is a tribe or a lone band; its stage is resolved each turn from its people, store rung, stored food and anchor belief. See "Settlements: derived clusters" below.

### The outfitting window — the ONE source of starting gear and material

Nothing at the *spawn* grants a band anything: `equipment.json` ships `start_stock_fraction: 0.0`
(`.claude/rules/core_sim/equipment.md`) and no material declares a start stock
(`.claude/rules/core_sim/crafting.md`). What a band owns comes through its own outfitting window,
*after* the generated map is on screen — which is the point: an opening kit chosen against a map you
have not seen is a coin toss, and one chosen against the herds and forage actually in front of you
is the first real decision of the game.

**A band is nevertheless never bare-handed.** The sim commits that window's **default** the moment
the band exists — the campaign's `kit_defaults` / `material_defaults`, re-fitted to that band's own
budgets — so the player's decision is a *revision* of an outfit the band is already standing in,
rather than a form that must be submitted for anything to happen at all.

**The whole model lives in `.claude/rules/core_sim/starting-loadout.md`** — a window per band, the
grant/take supplies and what caps each, the replacement semantics, the whole-order refusals, and the
wire split between `PopulationCohortState.loadoutWindow` (per band) and
`CampaignSection.openingLoadout` (campaign-wide). It loads on `starting_loadout.rs` and
`systems/fission.rs`, which is every seam that can change any of it.

> **The section this replaced described a SINGLE, CAMPAIGN-WIDE window** — one global budget pair,
> the band selected by the `StartingUnit` marker, `open` and both budgets on the campaign section —
> and every one of those statements is now false. It is not retained as history: the arc's own rule
> file states what is true, and a second account here is exactly the duplication the hub/rule split
> exists to prevent.


### Population & Demographics (Settlement & Population Economy — Phase 1)
The bedrock number the rest of the economy builds on. Each `PopulationCohort` (a band — the first
"location"; tile-housed population arrives in Phase 3) carries three fixed-point **age brackets** —
**children / working-age / elders** — plus a local **`stores`** larder (food under the `FOOD` key).
`size` is a derived
`u32` cache of the bracket sum. Design: `docs/plan_settlement_population.md`.

`simulate_population` (`systems.rs`, `TurnStage::Population`) delegates each cohort to the pure
`advance_demographics` (config: `demographics_config.json`):
1. **Consume** — draw `per_capita_draw × weighted_mouths` (dependents eat less) from the band's
   own larder; shortfall is the food **deficit**.
2. **Deaths** — starvation scales with the deficit (dependents more vulnerable via `scarcity`
   weights); temperature kills past `cold.onset_temp` or `heat.onset_temp`, weighted by that tail's
   own vulnerabilities. A bracket dies of the **larger** of the two terms, never their sum — see
   below.
3. **Births → children** — `birth_rate × working × hunger × reserve × trend × ceiling` (see
   "Fertility is stock **and** flow" below; `ceiling` is "The breeding ceiling"). Births are
   **morale-independent** (Civilization Wellbeing — see below): contentment doesn't change
   procreation, and morale **never** causes faction population loss. `advance_demographics` no longer takes morale; the retired `births.morale_floor` lever is
   gone.
4. **Maturation** children→working, **aging** working→elders, **elder mortality**. All flows use
   the turn's *opening* values and apply together (a newborn doesn't mature the same turn); the
   total is clamped to `population_cap`. The **dependency ratio** `(children+elders)/working` is
   the core tension.

#### The cold/heat death model is PUBLISHED, because the climate bands are not it

The temperature term of step 2 is food-independent — it kills on a full larder — and runs off **two
independent tails**, the cold one below `cold.onset_temp` and the heat one above `heat.onset_temp`:

```
min(excess × <tail>.mortality_scale, <tail>.max_mortality) × <tail>.<bracket>_vulnerability
```

where `excess` is how far the tile sits past that tail's onset. At the shipped tuning the habitable
band is **0.0 °–40.0 °**.

##### Lethal cold begins exactly at the Polar boundary — by coincidence of two levers, not by code

`cold.onset_temp` is 0.0 and so is `climate.polar_max_temp`, so Boreal (0–3 °) and Temperate
(3–18 °) ground is survivable end to end and **only Polar ground kills**. The tile card's climate
label and its survivability verdict therefore agree by construction, which is exactly the mismatch
issue #614 was opened about: at the retired 6 ° onset the bottom three degrees of the *Temperate*
band were lethal, so a tile reading "Temperate, 3.7 °" bled people every turn.

⛔ **Nothing in code enforces the alignment.** The two values live in different config files
(`demographics_config.json` and the preset's `climate` block) and are set independently; move either
and the label and the verdict drift apart again, silently. The threshold sets still answer different
questions — the climate ladder names ground, the tails price it — and there is no arithmetic from one
to the other. The agreement is a tuning choice to be re-checked whenever either moves, not an
invariant to lean on.

##### Two tails, not one tolerance — they differ in threshold, slope AND ceiling

The model used to be `|tile.temperature − ambient_temperature| > cold.temp_tolerance`, a single
symmetric deviation. That forced the two onsets to mirror each other about the 18 ° ambient, which
put heat death at 30 ° — a warm summer day, not a lethal condition.

| Tail | Onset | Calibration extreme | `mortality_scale` | `max_mortality` |
|---|---|---|---|---|
| `cold` | 0.0 ° | −57 ° | 0.00175 (`0.10 ÷ 57`) | 0.10 |
| `heat` | 40.0 ° | +57 ° | 0.00176 (`0.03 ÷ 17`) | 0.03 |

**Extreme heat is markedly less lethal than extreme cold**, because heat is survivable with shade and
water where −57 ° demands shelter, fire and clothing. The deadliest heat therefore costs a band about
a third of what the deadliest cold does — ~1.2 against ~3.0 people per turn on a band of 23. All
three parameters differ, which is why the per-tail split was necessary rather than cosmetic: a
symmetric deviation from an ambient can express none of it. "Restoring symmetry" here would be
undoing the model.

##### The rates are calibrated to the range the map SHOULD reach, not the one it has

Each tail rises from zero at its onset to its ceiling at its own target extreme, ±57 °. Today's
generator spans **−18.5 ° to +31.0 °** (`polar_temp` −5.0 to `equator_temp` 30.0, less up to
`elevation_lapse_span` 12.0, plus element jitter of −1.5 to +1.0). So today the coldest reachable
tile costs a worker 3.2 %/turn, neither ceiling is reachable, and **the heat tail is entirely
dormant** — nothing comes within nine degrees of its onset.

That is intended. Calibrating to today's narrower span would have to be redone the moment the range
widened, and would flatten every tile below −18.5 ° onto one identical rate the day such tiles
existed. **Issue #622 widens the generator's range, and these four rate numbers are what it must be
checked against.**

The cold curve as shipped: 0 % at 0 °, 0.33 % at −1.9 °, 1.75 % at −10 °, 3.2 % at −18.5 °, 7.0 % at
−40 °, 10 % at −57 ° (the ceiling binds from −57.1 ° down). The playtest that forced the graded ramp
had a band of 23 losing 2.7 people a turn on that −1.9 ° tile, because the retired `mortality_scale`
of 0.02 reached the ceiling five degrees past the onset and so made the model binary rather than
graded.

##### Hunger and cold combine with `max`, not `+`

A bracket's death fraction is `max(starvation, temperature)`. You can only die once, and the additive
form double-counted the band that was starving *and* freezing. It also makes the `DeathCause`
attribution honest: the losing term contributes exactly nothing to the deaths it is not credited
with. Ties still go to `Hunger` — a band suffering both is a food problem the player can act on.

##### The temperature term has TWO causes, and the tail carries its own

`DeathCause::Cold` and `DeathCause::Heat` are separate values (tokens `cold` / `heat`, label phrases
"died of cold" / "died of heat"). One arithmetic term produces both, so a bare fraction cannot say
which happened — before `Heat` existed, a band baking past the 40 ° onset reported `cause=cold`.

⛔ **Which side of the band a tile is on is decided in exactly ONE place.**
`active_temperature_tail` returns an `ActiveTemperatureTail { tail, excess, cause }`, and that
`cause` is threaded into `dominant_death_cause` rather than re-derived from the temperature by
whoever needs it — two comparisons against the onsets are two chances to get the sign backwards.
`dominant_death_cause` takes it as an `Option`, `None` being exactly the survivable band where the
temperature term is zero and no cause exists to name.

The cause rides the event's **detail string** (`cause=`), not a schema field, so a new variant is
**not** a `.fbs` change — but it *is* a wire contract, and a client with an unknown token falls back
to rendering the raw word.

The old `min(…, 1.0)` clamp on the combined fraction is **gone, because it can no longer fire**:
starvation is bounded by the deficit and the temperature term by `max_mortality × vulnerability`,
both ≤ 1 (asserted in `demographics_config`), so the maximum of the two is ≤ 1. Only the sum could
exceed it.

##### The cold takes the old first, with no special-casing

Each tail carries its own `child_vulnerability` / `working_vulnerability` / `elder_vulnerability`,
mirroring `scarcity`'s shape but **deliberately not its ordering**: temperature is 1.5 for elders,
1.25 for children, 1.0 for working-age, where starvation weights children and elders alike at 1.5.
The two do not hurt the same people equally, which is the whole reason for a second set.

> ⛔ **`max_mortality` caps the TILE's base rate, and the multiplier is applied AFTER it.** A
> bracket's real ceiling is `max_mortality × vulnerability` — 10 % / 12.5 % / 15 % on the cold tail.
>
> Clamping after the multiplier reads like the safer ordering, and it was tried and rejected: it
> saturates elders at −38.1 ° and children at −45.7 °, so from −45.7 ° down every bracket lands on
> exactly the same number and the age ordering vanishes in the coldest ground on the map — the one
> place it is supposed to bite hardest. Capping the base rate keeps elders above children above
> workers at every temperature.

The published model is the **base** rate only — the vulnerabilities stay in the sim. What a client
can honestly state is what the *tile* imposes, which is what the climate chip claims; a band's actual
losses depend on its age mix, a property of the band and not of the ground. So the six constants ride
the snapshot in their own table — `MapSection.temperatureSurvivability`
(`TemperatureSurvivability`: `coldOnsetTemp` / `coldMortalityScale` / `coldMaxMortality` /
`heatOnsetTemp` / `heatMortalityScale` / `heatMaxMortality`), appended after `climateBands` — read at
capture straight off the live `DemographicsConfigHandle`, never restated. A per-run constant, diffed whole beside `climate_bands`
in `diff_rasters`, so a delta re-sends it only when the tuning moves. The client states the range the
sim enforces instead of inferring one from the band cut points, which is the mistake the separate
table exists to make impossible.

> #### `elder_mortality_rate` sets the elder SHARE; `initial_distribution` is where the rates settle
>
> Two facts about the bracket flows that decide how this block is tuned, and both are structural
> rather than a property of the shipped numbers.
>
> **The elder bracket is a pure sink.** Elders neither work nor bear children, and nothing leaves the
> bracket except death: births are `working × fertility`, and the child/working pair never reads the
> elder count. So `elder_mortality_rate` does not appear in the growth rate **at all** — it decides
> only how long old age lasts (`1 / rate` turns) and therefore what fraction of a band is elderly.
> Shortening old age is a composition change, never a growth re-tune in disguise, and the pairing is
> pinned by `elder_mortality_moves_the_elder_share_and_not_the_growth_rate` (equal growth *while* the
> shares stay far apart, so a sim that had stopped ageing anyone could not pass it).
>
> **`initial_distribution` is the settled equilibrium of `maturation_rate` / `aging_rate` /
> `elder_mortality_rate` at neutral fertility**, not a free-standing flavour dial. A seed that
> disagrees with the rates is a band drifting off its own declared opening over its first tens of
> turns, which is exactly what makes an early-game figure measured on turn 0 stop describing the band
> by turn 40. Re-tune the rates and the seed moves with them — the shares are
> `C : W : E = (λ−1+aging)/maturation : 1 : aging/(λ−1+elder_mortality)`, normalized, where `λ` is the
> growth eigenvalue of the child/working pair.

> **The flows are REPORTED, not discarded** (issue #272). `DemographicOutcome::flows` carries
> births, **both** age transitions (maturations and agings) and the per-bracket death terms (with the
> dominant `DeathCause` per bracket)
> out of `advance_demographics`, and a per-band `DemographicFlowAccumulator` turns each rate into
> whole-person feed events (`born` / `came_of_age` / `aged` / `died`, plus `migrated` off the
> already-whole
> `last_emigrated`/`last_immigrated`). A rate has to accumulate before it can be an event — a
> thirty-person band earns a fraction of a birth per turn — and the carry is checkpoint state.
> **`elder_mortality` is one of those death terms**, not a separate aging transition: it rides in
> `flows.elder_deaths` with `DeathCause::Age`, because in a fed band in fair weather it is the *only*
> mortality there is, and leaving it out made a healthy band shrink in silence.
> See `.claude/rules/core_sim/event-feed.md`.

> #### Fertility is stock **and** flow — three named factors, not two larder ratios
>
> **`fertility = birth_rate × hunger × reserve × trend`** (`fertility_factors`, design:
> `docs/plan_population_growth_model.md`). The retired model read the **larder only** — both its
> terms divided `food_store` by one turn's demand — so **negative net food did not stop growth and
> barely slowed it**: `surplus_ratio` saturated at a **two-turn** buffer, and the shipped 30-person
> band with income at zero spent ~**18 of its 20 turns** of runway at *peak* fertility before the
> brake engaged, accelerating into the cliff its own growth was causing. The unfiled mirror was just
> as wrong: a band whose income exactly covered consumption read as poor purely for not hoarding.
>
> - **`hunger`** = `consumed / demand` — the retired `fed_ratio`, and the **gate**: the only factor
>   that reaches 0, so an empty larder bears nobody however the other two are tuned. `reserve` ∈
>   `[1, 1.5]` and `trend` ∈ `[0.25, 1.25]` both bracket 1.0 and cannot zero the product, which is
>   why the stack needs **no floor lever** (an early draft had one; it was inert and was dropped).
> - **`reserve`** (stock) = `1 + bonus × min(reserve_turns / saturation_turns, 1)`. Same shape as the
>   retired `surplus_ratio` term with the saturation point promoted to config —
>   **`saturation_turns = 1.0` reproduces the old curve exactly** (pinned by
>   `reserve_saturation_turns_reproduces_the_old_curve_at_one`); the shipped **10.0** makes a band
>   bank roughly a season to earn the full bonus.
> - **`trend`** (flow, new) — two-sided around 1.0 off
>   `net_ratio = (steady_income − demand) / demand`, so surplus *raises* fertility as well as deficit
>   lowering it. **`steady_income` is Σ per-source `SourceYield.realized`, never Σ `actual`** —
>   `actual` is lumpy by design (a big-game hunt pays 0 for six turns then spikes) and fertility must
>   not sawtooth with whole-animal timing. The one exception is a need row (follow-the-herd hunt), read at its `sustainable` because its `realized` is 0 on every waiting turn (`need_row_contributes_sustainable_to_steady_income`; `work-party.md` -> "Hunting by need"). It is the negation of the same net drain `turnsOfFood`
>   divides by, so a band whose panel shows a shrinking runway is exactly a band whose `trend` is
>   below 1 — the two readouts cannot disagree about direction.
>   > **`FoodFlow::pen_feed_upkeep` is RETIRED, and so is the runway's copy of it.** Both subtracted
>   > what a band's pens ate from the food its people live on, which was the fertility (and runway)
>   > half of *"human food is not animal feed"*: keeping animals suppressed your births. A pen eats
>   > grass and hay. **Both readouts lost the same term**, so they still cannot disagree.
>
> **Damp, not stop.** `trend.deficit_penalty` (0.75) is the single damp-vs-stop lever: a collapsed
> band still breeds at 25% of base, leaving starvation mortality as the real consequence of a deficit
> rather than punishing one bad stretch twice. **`1.0` stops growth outright** — a config change, not
> a code change (pinned by `deficit_penalty_of_one_stops_growth_outright`).
>
> **`None` flow is NO DATA, never a famine.** `last_yields` is rebuilt each turn, so `band_food_flow` must distinguish *unprojected* from *genuinely zero* — the same trap
> already documented for the arrivals schedule in `larder_runway_turns`. **Staffed assignments with
> empty `last_yields`** = telemetry no turn has written → `None` → neutral trend (otherwise a band
> that has not resolved yet would be denied births); **empty `assignments`** = a really idle band → `Some` with zero income. The
> disambiguation is `assignments.is_empty()` and it is pinned by `food_flow_tests`.
>
> Because `simulate_population` runs *before* `advance_labor_allocation`, the flow reading is one
> turn stale by construction — correct, since fertility should track the trend a band has been
> living rather than a single turn's haul.
>
> **The factors are EXPORTED, and the wire's not-projected sentinel is a ZERO RESERVE.** The set
> `simulate_population` resolved is parked on the cohort as `last_fertility_factors` — recomputed
> each turn, exactly like `last_morale_contributions` — and published as
> `PopulationCohortState.fertilityHunger/Reserve/Trend` (fixed-point, **neutral at 1e6, not at 0**:
> these multiply, they do not sum). `advance_demographics` returns them alongside the new bracket
> state (`DemographicOutcome`) rather than the capture re-deriving them, because they are resolved on
> the turn's *opening* brackets and *pre-meal* larder — a recomputation at capture would publish
> numbers that never drove a birth (`the_capture_publishes_the_factors_that_actually_drove_the_births`).
> A cohort that has not yet been through a turn publishes the all-zero default, and **`reserve == 0` is what makes that
> unambiguous**: a computed `reserve` is `1 + bonus × ramp` with both terms ≥ 0, so it is ≥ 1 by
> construction, while `hunger` and `trend` both legitimately reach 0. The client keys "no reading" off
> it and must never render a missing set as a famine — the same no-data rule the `trend` factor itself
> obeys, one level up. `the_returned_factors_multiply_out_to_the_births_they_explain` pins the
> attribution against the observed births, because a breakdown that adds up to the wrong answer is
> worse than no breakdown. Client half: the band panel's **Growth** row + its itemized disclosure.

**Morale attribution (why morale/population falls).** Morale is now computed as the signed sum of a
**named contributor set** (`MoraleContributions` on the cohort — the Layer-1 spine of Civilization
Wellbeing, below): `settling` (`+population_growth_rate`), `terrain` (`−terrain pressure`, net of the allowance below),
`climate` (`−cold pressure`), `unrest` (crisis impacts + cultural sentiment, signed), `culture`
(near / far from the band's belief anchor, signed — `belief.md` → "The culture morale term"), `cohesion`
(the band over its cohesion ceiling, ≤ 0 — `belief.md` → "The cohesion morale
term"), `leadership` (signed, a led band only - `leadership.md` -> "The band judges its leader by what he delivers"), `fresh_water` (≥ 0, below). Their
sum IS
`last_morale_delta`; adding a future factor is a new `MoraleFactor` variant + one field, not a
rewrite of the morale update. The dominant *negative* contributor becomes `last_morale_cause`
(`MoraleCause` ∈ `None | Terrain | Cold | Unrest | Culture | Cohesion | Leadership`) when the delta is negative, else `None`. Drivers:
`Terrain` = terrain attrition + logistics hardness, `Cold` = temperature-difference penalty,
`Unrest` = crisis impacts + cultural sentiment, `Culture` = the away side of the near / far from
the ancestors term — a band not tied to its ancestors' place at full strength (`belief.md` → "The
formula").
Starvation is deliberately **not** a morale cause — it stays on the days-of-food path. The two
place-based (negative) terms come from the shared **`tile_morale_pressure(terrain, temperature,
&MoralePressureConfig)`** helper (`systems.rs`), which returns the tile-intrinsic per-turn morale
drain (terrain + cold, ≥ 0; KarstCavernMouth ≈ 0.0725 at ambient temperature) so the sim and the
snapshot read from one source. The cold term has a **tolerance dead-band**: `max(0, |temp − ambient|
− temperature_morale_tolerance) × temperature_morale_penalty` (config `temperature_morale_tolerance`
= 9.0 in `simulation_config.json`), so temperate mid-latitudes (|Δ| ≤ 9°) bleed **zero** climate
morale and only genuine extremes (poles/high-alt/equator) drain — e.g. at ambient 18° a −5° pole
(|Δ| = 23°) drains `(23−9)·0.004 = 0.056`, a 30° equator (|Δ| = 12°) drains `0.012`.
The terrain term has the same dead-band shape: `max(0, attrition_rate − attrition_morale_tolerance) ×
attrition_penalty_scale + max(0, logistics_penalty − 1) × hardness_penalty_scale`. At the shipped
`attrition_morale_tolerance` = 0.05 the gentlest ground (AlluvialPlain, attrition 0.05, logistics
0.95) drains nothing, so settling's gain is kept there; Floodplain (0.08, 1.05) drains
`0.03 × 0.2 + 0.05 × 0.05 = 0.0085`; KarstCavernMouth ≈ 0.0725. The allowance lives in
`MoralePressureConfig`, so `habitability` (the tile's `tile_morale_pressure` total) and the morale
term stay one computation. **Fresh water** is a separate, positive Layer-1 term, never part of
`habitability` and never a `MoraleCause`: `+fresh_water_morale_bonus` (0.005) while the band's
CURRENT tile is fresh-watered by `forage::tile_is_fresh_watered` (FRESHWATER tag, any river edge,
or a FRESHWATER neighbour; a salt coast does not count), resolved in the `simulate_population`
pre-pass beside culture and cohesion (`resolve_fresh_water_terms`). Published as
`moraleFreshWater:long` (native dict `morale_fresh_water`). Both levers are in
`turn_pipeline_config.json` → `population`, validated finite and `>= 0` at parse; both are Workbench rows under the
`turn_pipeline` kind. Tests: `core_sim/tests/fresh_water_morale.rs`. Habitability
reuses this helper, so most of the map rates Hospitable/Fair and only extremes read Harsh/Hostile. These fields are **recomputed each turn** by
`simulate_population`. Exported as `PopulationCohortState.moraleDelta`
(fixed-point `long`, `FIXED_POINT_SCALE` = 1e6) + `moraleCause:ubyte` (`0=None, 1=Terrain, 2=Cold,
3=Unrest, 4=Culture, 5=Cohesion, 6=Leadership`). `TileState.habitability:long` carries the band-independent `tile_morale_pressure` total
for the tile (same fixed-point scale) so the client can rate a hex's harshness. All three are wired
through `sim_schema`/`snapshot.rs`; the client consumes them for a morale trend arrow + named cause
and a Tile-card Habitability line (client half).

**Food is band-local from day one** (the same store a settlement/storage-pit will hold later at
scale). Provisions **left `FactionInventory` entirely**: labor income (forage + hunt, in
`advance_labor_allocation`) and husbandry (`advance_husbandry`, split across the
owner's bands) income now credit the acting band's local `stores` (food under the `FOOD` key). At Startup
(`seed_cohort_demographics`) each band is seeded with `startup.food_reserve_days` turns of its own
demand (`food_demand`, shared with the consumption path) plus a well-fed morale bonus — no faction
provisions grant to distribute. Bands **share** via the supply network (below); storage-pit
distribution is a later addition. Starvation is deficit-capped (a 10% shortfall kills at most 10%)
so a dry larder bleeds down over several turns rather than in one.

Each band's goods live in a `LocalStore` (`components.rs`) — a commodity-keyed bag held on
`PopulationCohort.stores`, so the same store carries any future good. **Food is the exception: it is
held by keeping class** in its own `FoodMix` (see "Food spoils by keeping class" below), and
`get(FOOD)` reads its total, so every read-only site sees one `"provisions"` number. Brackets + store ride the client wire as `PopulationCohortState.stores` so the HUD can render
the exact larder. A per-faction age-structure + dependency-ratio HUD readout ships as
`PopulationDemographicsState` (new `.fbs` table aggregated at capture, wired through
sim_schema/snapshot/native/`Hud.gd` exactly like `SedentarizationState`).

### Food spoils by keeping class (#706)

Design of record: `docs/plan_civilization_steps.md` §Step 5. **Food rots at the END of its shelf
life, whole**: the larder holds each class as age-stamped lots, and a lot that reaches its class's
`shelf_life_turns` rots; nothing rots earlier, so anyone who joins the band meanwhile (a birth, a
party coming home, a band merging) can eat it. Engine: `core_sim/src/spoilage.rs`.

- **A keeping class has one property, `shelf_life_turns`** (`demographics_config.json` → `keeping`).
  Every fauna and flora species names its class (`keeping`, required): all game — meat, milk and eggs
  — is `flesh`; the aquatic plants (`kelp`, `shellfish_beds`, `river_fish`) are `flesh`; plainly dry
  nuts, seeds, grains and pods (`wild_emmer`, `seed_grasses`, `hazel`, `oak_mast`, `pine_nut`,
  `wild_rice`, `chestnut`, `sunflower`, `wild_pulses`, `mesquite`) are `dry`; everything else is
  `fresh_plant`. Preservation is a longer shelf life, nothing else.
- **A BAND'S shelf life is read through ONE function, `spoilage::band_shelf_life(keeping, held,
  class)`.** The larder's rot (`rot_band_larders`), the forecast walk (`rot_ahead`, horizon included)
  and a hunting crew's meal (`hunt_by_need::meal_food`, `work-party.md` → "Hunting by need") all call
  it with the band's own `HeldPreservation`, so they cannot disagree about how long a kill lasts
  (`spoilage::keeps_no_longer_than` compares two classes through it — the hunting need clock counts
  only the larder classes that keep no longer than the kill). With nothing held it returns the
  class's `shelf_life_turns`; what a store adds is "What a store buys" below. A caravan pack's rot on
  the road (`rots_in_transit`, `work_party::TransitRot`, the landing in `systems::labor`) is NOT a
  band's food and reads `spoilage::base_shelf_life` instead.
- **What a store buys** (#708). `demographics_config.json` -> `keeping.preservation` is a list of
  `{ rung, class, shelf_life_turns }`: the VALUE a class's shelf life takes while a rung is held -
  never a multiplier, so retuning a class's base cannot drag the preserved life with it. Shipped:
  `camp_stores:drying_rack` -> `flesh` **20.0** (base 4) and `fresh_plant` **30.0** (base 8: meat and greens dry on one rack; later rungs on `camp_stores` can follow it) and `food_stores:storage_pit` -> `dry`
  **120.0** (base 60); both are OPENING VALUES, PLAYTEST DIALS. **The rung's source kind decides
  what the entry means**, never anything written in it: a `band`-kind entry (the rack) is a shelf
  life of the band's OWN LARDER while the band holds the rung (its `BandImprovementRegistry`
  record, fully - `on_completion`; `spoilage::PreservationScene::held_by(band)`); a `tile`-kind
  entry (the pit) is the shelf life of food INSIDE that store, and never lengthens any larder (see
  "A storage pit is its band's second larder" below). A band's shelf life for a class is the
  longest of the base and every band-kind preservation it holds (`spoilage::band_shelf_life(keeping,
  held, class)`), where `held` is the band's `HeldPreservation`, resolved ONCE per band per system
  run - `rot_band_larders` (the real rot), `rot_ahead` (the runway's forecast walk),
  `keeps_no_longer_than` and `hunt_by_need`'s meal all take it, so the rot and the meal lengthen
  together. ⛔ **A caravan pack on the walk is away from the camp**, so `rots_in_transit` /
  `work_party::TransitRot` and the landing in `systems::labor` take no preservation and use
  `spoilage::base_shelf_life`. Validated: at load (`KeepingConfig::validate`) every entry names a
  configured class, a finite `shelf_life_turns` STRICTLY above that class's base (a preservation
  that does not lengthen is a lever that does nothing) and no `(rung, class)` pair twice; at boot
  (`build_headless_app` -> `validate_preservation(&ladder)` and `validate_fixed_stores(&ladder)`,
  panics like the fauna/flora reconciliations) the rung must exist, must be one something raises
  (not a root) and must sit on a `band` or `tile` branch, and a tile-kind entry needs a
  `fixed_stores` capacity for its rung (and every store a preservation entry). Pinned by
  `core_sim/tests/storage_branches.rs` and `demographics_config`'s tests. The rack and the pit are
  `intensification.md` -> "The band kind" / "The tile kind".
- **The larder holds food per class and per age** — `LocalStore`'s `FoodMix`, a `class → [FoodBatch
  { age, stored, amount }]` map, lots oldest first, equal ages and larder times merged. `add` lands a lot at age 0;
  `add_aged` lands one that was carried (a caravan pack lands aged by its walk). **Every take removes
  the oldest lot of a class first**; a proportional move (`proportional`, `split`, so a dowry, a
  pool, a shed, a launch larder) scales every lot by the same factor, so the moving share keeps its
  ages; `merge` keeps the incoming ages. A class the keeping table does not carry is never aged: it
  stays one age-0 lot. The generic
  `add` / `set` / `take` **panic on `FOOD`**, so no site can make classless food: food enters through
  `add_food` / `add_food_mix`, is eaten through `spoilage::eat_least_time_left` (least shelf life left first), and **moves through `take_food_mix`** — a proportional take, exact to the
  micro-unit, so the composition that leaves is the composition that was there. `reset_food` replaces
  the whole larder and is for the opening reserve and fixtures only.
- **The meal eats whatever is closest to rotting first** (`simulate_population` →
  `spoilage::eat_least_time_left`): the lot with the least time left (`spoilage::time_left`: the
  class's shelf life for the band, less the lot's age), ties broken by `spoilage::plan_meal`: the
  larder before a store, the nearer store, the class that rots fastest (`KeepingConfig::eat_order`:
  flesh, then greens, then grain), the older lot, the longer-stored lot. Fresh food is therefore
  still eaten flesh, greens, grain; it is an old lot that jumps the queue. A detached party's
  upkeep (`systems::expeditions`) eats the same way (`spoilage::eat_least_time_left`, no preservation
  held, no storage lesson taught): grain a turn from spoiling goes before fresh meat.
- **The larder rot runs once a turn, right after the meal and before the turn's take lands**
  (`spoilage::rot_band_larders`, next in the Population chain after `simulate_population`): every
  lot ages one turn (`FoodMix::age_and_expire`) and a lot whose age has reached its class's shelf
  life rots whole. A kill landing on turn *T* (age 0) feeds the meals of *T+1 … T+shelf* and rots in
  the rot pass of *T+shelf* (flesh, 4 turns: a 48-food mammoth on a band needing 2 reads 46, 44, 42,
  then the remaining 40 rots in the fourth pass). A band that needs nothing rots nothing early. The
  meal takes the lot with the least time left first.
- **A take lands in the class of what was taken.** A hunt (wild, pen, a party's roadside kill or a
  raid) lands in the herd species' class; a gather lands in each class in proportion to that class's
  share of the basket's conversion rate (`forage::patch_food_mix` — the same `rung_rate` the rate
  itself is, restricted to the species of that class). Where no species is known the
  `plant_fallback_class` / `kill_fallback_class` answer.
- **The opening reserve is seeded into `startup_class`** (`dry`, 60 turns), which outlasts the
  20-turn reserve, so a new band does not lose it on turn one.
- **Composition is conserved through every move**: a fission dowry divides the larder class by class
  on the worker share; supply pooling sends each sender's proportional mix and pays each receiver the
  proportional mix of what its network's senders gave (friction is a share of that pot, so it takes
  every class alike); a party's launch larder, trade cargo, a delivery, a fold-back
  and a provision cost all move a proportional mix.
- **A detached party's pack carries its composition but does not rot in this slice.** The larder
  rot is `With<ResidentBand>`; the pack keeps its lots and ages and lands home in the band's larder,
  where they rot by this rule.

#### The band's spoilage, and the storage it would save

Surplus spoilage belongs to the band and its storage, never to a hunt row. Engine:
`core_sim/src/band_spoilage.rs`, `spoilage::spoilage_ahead`.

- **`spoilage_ahead`** walks the larder and the reachable stores forward
  `labor_config.yield_average_horizon_turns` turns in the turn's own order (the meal eats whatever is
  closest to rotting, `plan_meal`; the rot pass; then the steady income lands at age 0), at the band's
  held preservation (stores at the store lives), and returns the food each class rots a turn averaged
  over the window. A FORWARD projection, never a trailing average. The income is each food row's
  `realized` split by keeping class (`band_spoilage::income_by_class`: a hunt row by its herd's class,
  `FaunaConfig::keeping_for` else `kill_fallback_class`; a forage row by `forage::patch_food_mix`
  shares; a need row at its `sustainable`, as `band_food_flow` reads it).
- **A chief stops gathering extra at his target, and the walk knows it.** For a band with a leader
  whose food order the chief owns (`LaborAllocation::chief_owns`, `BandSpoilInputs::has_leader`), the
  walk is handed `chief_stops_at` = the order's target turns x the meal. On every walked turn whose
  food on hand (larder plus the stores in reach, after the meal and the rot - the figure
  `food_orders::OrderReadings::of` reads) is at or above it, the rows the chief lists land only what the meal still needs after the rows he does not list (a player's own rows keep landing in full: `spoilage_ahead`'s `chief_income`, read off the rows `order_rows` lists by `band_spoilage::income_by_class_where`)
  (scaled across the keeping classes in proportion; never more than their whole income); below
  it the whole income lands. A band with no leader, or whose food order is the player's, walks the
  full income every turn. `spoilAhead`, `storageSaves.foodSaved` and the chief's storage proposals
  all read the one walk, so all follow the cut. The runway (`rot_ahead_with_stores`) is a different
  walk and is unchanged.
- **Wire** (own resident bands, appended last on `PopulationCohortState`, not on the redaction
  allow-list): `spoilAhead:[KeepingSpoil{keeping, food}]` (non-zero classes, the keeping table's
  order), `storageSaves:[StorageSave{rung, keeping, foodSaved, lessonKnown, declared, materialId,
  materialNeeded, materialOnHand, tileKept}]` - one row per `keeping.preservation` entry whose rung
  the band does not hold - `storageBuildMinSaved` (the lever below, echoed) - and `heldStores:[HeldStore{rung,
  keeping, shelfLifeTurns}]`, one row per `keeping.preservation` rung the band HOLDS (the rack at its camp; a
  store on the tile the band stands on), so the rack reads "meat keeps 20 turns". `BandImprovementState`
  also carries `buildFraction` (the tile improvement's twin, `BandImprovement::build_fraction`). Native keys
  `spoil_ahead`, `storage_saves`, `storage_build_min_saved`, `held_stores`, `band_improvements`.
- **`foodSaved`** = the total spoil rate now less the same projection with that entry's class held
  at its `shelf_life_turns`. **Approximation for a tile store (the pit):** its class is treated as
  held in the larder rather than modelling the deposit into the pit. `lessonKnown` is the faction
  knowing the rung's `unlock_knowledge`; `declared` a build of the rung already declared for the
  band (the band row's `BuildSource::Band`, or a tile build on the band's own tile). No rung or class
  id is named in the engine.
- **A rung that keeps several classes has one `storageSaves` row per class**, each priced alone; the build's figure is `BandSpoilage::rung_food_saved`, the projection with every class the rung keeps held at once (not published). The chief's storage candidate and the spoiling trigger rank and gate on it.
- **The chief proposes it; the player approves it** (`chief_proposals.rs`, `work-party.md` -> "A chief
  proposes a build"). A `storageSaves` row with the lesson known, nothing declared and `foodSaved >=
  labor_config.band_orders.storage_build_min_saved` (**0.2** food/turn, a Workbench row) is a proposal
  candidate whose ranking value is its `foodSaved`; nothing is declared until `approve_proposal`. The
  chief never declares a storage build. A rival's food specialist reads the same rows and the same
  echoed threshold and declares for itself (`ai-driver.md`).

#### A storage pit is its band's second larder (#709)

Design of record: `docs/plan_civilization_steps.md` → "The storage pit is its band's second larder".
Engine: `core_sim/src/fixed_store.rs`. **A store belongs to whoever built it**, and it is NOT a
supply-network node: pooling evens food out per person, so a node with no people would be emptied
into its neighbours every turn, and every level above the band (a chief's food order, a tribe's
shared works and its "who comes first", a city's rations, a nation's stores) needs a store with an
owner. Sharing between bands goes through the owner's larder and ordinary pooling.

- **State on the `TileImprovement`**: `owner: Option<BandId>`, `contents: FoodMix` (aged lots, as a
  larder) and the per-turn `spoiled_this_turn`. An improvement is a store when it holds a rung at or
  above a `keeping.fixed_stores` entry (`KeepingConfig::store_spec`: the highest such rung; capacity
  plus the per-class in-store lives off that rung's `preservation` entries). Checkpoint state
  (`SAVE_FORMAT_VERSION` 59).
- **The tile crew row orders the pit.** `assign_labor <faction> <band> tile food_stores <x> <y> <n>`
  on a tile with no pit declares the dig (`storage_pit`) with the row, once the `storage` lesson is
  known; with the lesson unknown the row is assigned and nothing is declared. A tile that holds a
  pit declares nothing. The explicit `build dig` is a harmless repeat. The mechanism is
  `intensification.md` -> "The tile kind". The improvement's dig meter is published as
  `TileImprovementState.buildFraction` (`TileImprovement::build_fraction`, the shared
  `intensification::build_fraction` seam; derived at capture, nothing saved).
- **The owner** is set when the first crew places it (`TileImprovementRegistry::place_owned`; a
  later crew does not take it over). At the top of `deposit_into_stores` an owner that no longer
  exists as a resident band, or is no longer of the improvement's `faction`, is cleared; an
  unowned store is adopted by the lowest `BandId` of its people with a staffed `LaborTarget::Tile`
  row on it. A split keeps the parent's `BandId`, so the parent keeps the pit; bands do not merge.
- **"Within reach"** is `hex_distance_wrapped(band, store) <= supply_network_config.reach_tiles`. A
  band uses the stores it OWNS, nearest first (ties by tile); **a ward of a city also uses every store
  another ward of its city owns** that stands within `reach_tiles` of that owner ward, after its own and
  by distance from the ward, all through `owned_stores_in_reach`, so the meal, the deposit, the runway,
  the fertility reserve, the food order and `storeInReach` agree. A ward READS a head-count share of the
  city's stores (`ward_people / city_people`) where it counts them as its own food, and the meal draws
  wards in `BandId` order. `leadership.md` -> "A city grows out of a tribe" has the whole rule.
- **Three systems in the Population chain:**
  - `draw_from_stores` (`.before(simulate_population)`, so the births pre-pass sees it): across the
    larder and the stores in reach it plans the meal (`spoilage::plan_meal`, `min(demand, larder +
    stores)` eaten by least time left where each lot is kept: the band's larder life for a larder
    lot, the store's in-store life for a store lot) and moves exactly the store-held lots of that
    plan into the larder, keeping their ages. The meal eats by the same key, so every moved lot is
    eaten that turn in full; a store lot the plan does not reach stays put. A moved lot's larder
    time left is never above its store time left (a store's life is above the base), so the meal
    cannot pass over a moved lot for food the plan left behind. Nothing is moved out to make room
    for a deposit. It also resets the two ledger terms each turn.
  - `rot_store_contents` (`.after(rot_band_larders)`): every store's lots age one turn and expire at
    the in-store life, whole. A store that no longer holds a store rung (unkept, fell to the root)
    loses everything. Both go on `spoiled_this_turn` — never on a band's `foodSpoiled`, and they
    teach no storage.
  - `deposit_into_stores` (`.after(advance_labor_allocation)`, before `sedentarization_tick`): the
    larder's lots of a stored class with larder clock `stored == 0` (this turn's arrivals: takes,
    landed packs; pooled food and the opening reserve have been aged by the rot pass) move into the
    owned stores in reach up to each one's room; the rest stays. A drawn lot has been aged by then,
    so food cannot ping-pong. A dowry or fold-back landing between the rot pass and the deposit
    counts as an arrival too.
- **Two ledger terms**, `last_food_into_store` / `last_food_from_store` (wire `foodIntoStore` /
  `foodFromStore`): the identity below.
- **The food a band can reach is its food** (`fixed_store::reachable_stores`, one helper): the
  runway (`band_turns_of_food` → `spoilage::rot_ahead_with_stores`, the meal eating by the same
  least-time-left plan across the larder and the stores, each at its own lives — the longest
  in-store life per class where stores differ; `rot_ahead` is that walk with no stores) and the
  fertility `reserve` (`DemographicState::reachable_store_food`) count it, and so does the chief's
  food order (`food_orders::OrderReadings::of`: larder plus the owned stores in reach, over the
  need, in turns; `work-party.md` -> "The food and fodder orders"); `hunger` does not need to
  (the draw already fed the meal). The hunting need clock and meal pass no stores — dry food keeps
  longer than a kill, so it was excluded anyway.
- **The tether**: `sedentarization_tick`'s surplus input adds every store's contents to its
  improvement's faction, regardless of reach.
- **Wire** (appended): `TileImprovementState.storedFood` / `storeCapacity` (`0` = not a store) /
  `hasStoreOwner` / `storeOwnerBand` (a bool beside the id, because `0` is a real `BandId`) /
  `storeSpoiled`; contents, owner and spoiled read zero/false to any viewer but the improvement's
  people, capacity follows the row's fog. `storeInReach` (#711, appended last) is whether the owner
  band stands within reach of the store this turn: `snapshot::capture` builds the set of reachable
  `(x, y, branch)` stores from the resident bands through `fixed_store::stores_in_reach_of`, which
  calls `owned_stores_in_reach` (the meal's, the deposit's and `foodInStoresInReach`'s one reach
  rule), and `snapshot::routes::tile_improvement_states` publishes membership under the same
  own-faction gate as the owner id; unowned, out of reach, not a store (`storeCapacity == 0`) and
  every other viewer read `false`. `PopulationCohortState.foodIntoStore` / `foodFromStore` /
  `foodInStoresInReach` (not on the foreign-row allow-list). Native keys are the snake_case.

Pinned by `core_sim/tests/fixed_stores.rs` (deposit by class and up to capacity, out of reach does
nothing, an empty larder eats from the pit and the runway reads it, an old pit lot is eaten before fresh
larder food and an old larder lot before fresh pit food, drawn food never stays in the larder, a
non-owner never touches it,
adoption, filling in, the identity on deposit and draw turns, the surplus, save/load) and
`storage_branches::a_band_near_a_pit_keeps_its_larder_to_the_base_life_and_food_in_the_pit_to_the_pit_life`.

#### `foodSpoiled` is one term, and the ledger identity carries it

`PopulationCohort::last_food_spoiled` is the turn's whole rot — the larder rot (which also resets it
each turn) plus any caravan pack's **transit rot** (`work-party.md` → "A pack rots by its walk"). On
the wire as `PopulationCohortState.foodSpoiled`, appended last:

```text
larder_delta == foodIncome − foodConsumption − foodSpoiled − foodLeftBehind + transferReceived − transferSent
                − foodIntoStore + foodFromStore − foodMiscounted
```

`foodMiscounted` is the food the books lose this turn (#712, "Books" below): a granary deposit's
miscount lands on the depositing band, and a pooling shipment's on the sending band.

`foodSpoiled` keeps its meaning (what rotted this turn); the larder part is now paid at expiry. A
rotten caravan pack is **credited as income when it lands and debited as spoilage the same turn**,
so `foodIncome` stays `Σ actual` — the one producer the rows report — and the loss is this one term.
Pinned with a live, non-zero rot by `integration_tests/tests/spoilage_food_ledger.rs`.

#### `foodLeftBehind` — food a long move could not carry

A `move_band` farther than the ferry reach sheds the band down to its carry
(`.claude/rules/core_sim/band-carry.md`), and the food it drops is a real debit that is neither
consumption nor a transfer. `LaborAllocation::last_food_left_behind` holds it from the move command
until the next turn frame — the `transferReceived` accumulation shape, cleared in
`reset_transfer_ledger` — and it rides the wire as `PopulationCohortState.foodLeftBehind`. **There is
no fodder twin**: the fodder ledger has no spoil term, so dropped hay is simply gone.

#### The runway reads the larder less what will rot uneaten

`turnsOfFood` for a resident band counts the larder less `spoilage::rot_ahead`: the larder walked
forward through the same meal-then-rot turns the sim runs, at the forward `demand` and with no
income, so a lot that would expire before the band could eat it is not runway. The turns after are
walked as before. A detached party reads its pack whole. `spoilage::tests::the_forecast_is_what_the_turns_actually_rot`
pins the walk against the turns.

#### Rot teaches storage (#707)

Food rotting in a band's larder, and food eaten after it had been kept a while, teach the faction **`storage`** (`spoilage::STORAGE_KNOWLEDGE`,
discovery `STORAGE_DISCOVERY_ID` = 2018), on the knowledge ledger and in the ladder's practice
currency (`intensification.md` → "A LESSON COSTS PRACTICE"). Design of record:
`docs/plan_civilization_steps.md` §Step 5, "Rot teaches storage — one signal, not two".

```text
full_turn     = need × storage_lesson_rot_turns
rot_practice  = learn_rate × min(1, rotted / full_turn)                        // per band, per turn
kept_practice = learn_rate × storage_kept_weight × min(1, kept / full_turn)
practice      = min(rot_practice + kept_practice, learn_rate)                  // spoilage::storage_practice
credit        = practice / lesson_costs["storage"]                             // LadderKnowledge::ledger_credit
```

- **Larder rot is surplus by definition.** A lot rots only when it has gone uneaten for its whole
  shelf life, so "food lost to rot while a surplus sat" needs no second test. A band with no excess
  rots nothing and learns nothing. A band whose excess rots learns at full pace.
- **Measured against the band's own need** (`last_food_need`, struck by the meal immediately before),
  so band size cancels. Sixty people rotting half a turn's food learn exactly as fast as thirty
  people rotting half of theirs. This is the lesson's version of "learning must not scale with hands".
- **Capped at one full turn of practice per band per turn.** Rot of `storage_lesson_rot_turns` turns
  of need (1.0) is a full turn. More rot does not teach faster: a mammoth expiring whole is one bad
  turn, not a year of practice. That makes the lesson the ladder's ~40 turns at full rate, the same
  as `cultivation` and `herding`, which open the rung-2 step on their branches as `storage` opens the
  drying rack.
- **Kept food teaches too, at `storage_kept_weight` (0.25) of rot's pace.** `kept` is the food the
  band's meal ate from lots that had sat in the band's own larder at least `storage_kept_age_turns`
  (2) turns. A lot carries two clocks (`FoodBatch`): `age`, the spoilage clock, which a caravan
  pack's walk has already advanced when it lands, and `stored`, the larder clock, which starts at 0
  when the lot enters the larder (a home harvest and a landing pack alike) and advances one per rot
  pass. Kept reads `stored`, never `age`, so far-hunt meat is fresh at its first meal however long
  it walked. Lots merge only when both clocks match; a merge, a proportional split and the save
  carry both. `simulate_population` measures it as it eats (`FoodMix::eat_measuring_kept`,
  parked on `PopulationCohort::last_food_kept`) and `rot_band_larders` pays it beside the rot, so
  storage practice is computed in one place (`spoilage::storage_practice`). The meal comes before
  the rot pass that advances a lot's clocks, so a lot landed on turn *T* has `stored` 0 at meal
  *T+1* (fresh) and 1 at meal *T+2* (kept at the shipped threshold): `spoilage::kept_from_stored`
  maps the threshold to a larder time, `storage_kept_age_turns - 1`. The weight is validated at most
  1, so kept food never teaches faster than rot, and the rot + kept total is capped at one full turn.
  Only the band's own larder meal counts: a caravan pack and a detached party's own meals do not.
  The opening reserve is eaten after it has sat, so it pays kept practice too: at most
  `food_reserve_days x weight` practice units in all (about a quarter of the lesson on the shipped
  numbers). Levers: `knowledge.storage_kept_age_turns` / `storage_kept_weight` in
  `intensification_ladder.json`, both PLAYTEST DIALS.
- **Transit rot never teaches.** `rot_band_larders` credits before the labor pass adds a caravan
  pack's transit rot to `last_food_spoiled`. A pack lost on a long walk is distance, and the band
  that lost it may have had no excess at all.
- **A band is the source.** Each band credits its own larder once per turn, as each worked source
  credits a rung lesson once per turn.
- **Priced and checked like every other lesson.** `lesson_costs.storage` (40) is required by
  `validate_lesson_cost_coverage` beside the rung and craft names. `storage` is also a contact tag in
  `start_profile_knowledge_tags.json`, so a people can learn it from a tied people who knows it. No
  start profile grants it.
- **On the knowledge wire as a step.** No rung teaches `storage`, so the ladder files it under
  `standalone_knowledges` (branch `stores`, area `food`); it gates the drying rack and the storage
  pit, so it is a step on `ladderKnowledge` and its progress rides `intensificationKnowledge`
  (`intensification.md` → "Knowledge no rung teaches").

> #### THE WIRE CARRIES WHOLE PEOPLE — the fraction is an accumulator, and it stays sim-side
>
> A bracket is fixed-point because it is a **growth accumulator**: `births = working × fertility` is
> a fraction of a person per turn on a thirty-person band, and a bracket that rounded every turn
> would either invent a birth or never record one (the same reasoning as
> `DemographicFlowAccumulator` in `event-feed.md`). That fraction is not a fact about people, and it
> has exactly **one** correct resolution into people — so the resolution belongs to the sim and the
> raw Scalars do not cross.
>
> `PopulationCohortState` therefore carries no raw `children` / `working` / `elders` (the `i64`s
> survive on the Rust struct — `food_demand`, the fission split and the JSON map export all read
> masses). What a client reads is the whole triple **`childrenCount` / `workingAge`
> / `eldersCount`**, with `childrenCount + workingAge + eldersCount == size` guaranteed because
> `size` is *written* as that sum.
>
> **One derivation, `snapshot::population::whole_age_brackets`, used per band and summed for the
> faction.** Workers are the floored `available_workers` every command already clamps against
> (`BandWorkforce::pool`); dependents are `size − workers`, split between children and elders in
> proportion to their masses, round-half on children with elders taking the remainder so the two sum
> exactly. `snapshot_demographics` adds up the **bands' own published triples**, so the faction page
> cannot disagree with the panels it aggregates.
>
> **A cohort with no dependent mass has no dependents**, and the published head count is its workers.
> With `children == elders == 0` and `working == 16.6` the cached `size` is 17 while 16 people can be
> staffed; splitting that leftover by mass has no basis to split by, and banking it in `elders`
> invented an elder who ate nothing and could never die. The symptom that made this visible was the
> other half of the same rounding: the PEOPLE bar read "17" beside "0 idle of 16" in the WORKFORCE
> header of the same panel, because the client rounded the raws for itself.

#### Founding lines — the relatedness proxy, carried as a SET

Design: `docs/plan_civilization_steps.md` §"The mechanism: an isolated people cannot grow past
its lines". The sim has no individuals, sexes or kinship, so relatedness is proxied by **founding
lines** — the unrelated families a band descends from. `PopulationCohort.founding_lines`
(`lineage::FoundingLines`) is a `BTreeSet<LineId>`, and `LineId` is
`{ origin_band: u64, index: u16 }`.

- **A set of identities, not a count.** A population's union of lines, and a line several
  separate populations of one people hold, are set operations two numbers cannot answer. The
  **count** is what the wire carries: `PopulationCohortState.foundingLines`.
- **A band's own set changes only by a split.** Nothing adds a line to a band and nothing decays
  one; another people's lines are read, never copied ("Another people's lines count only while in
  touch" below).
- **No allocator.** Lines are minted in exactly one place — `spawn_population_entity` in
  `systems/worldgen.rs`, `FoundingLines::founded(band_id, L)` — on a starting band whose `BandId`
  is already unique, so `(origin_band, index)` is globally unique by construction. Nothing else
  mints. The id is allocated before the cohort is built for this reason.
- **A split PARTITIONS** (`split_band_from_parent`, via `FoundingLines::split_off_share`): the child
  takes `round(len × share)` (the fixed-point `Scalar::to_u32`, which rounds half up) on the same
  people share every other quantity divides on, clamped so both halves keep at least
  `MIN_BAND_LINES` (1). The lines taken are the **highest** ids in set order, so the partition is
  deterministic. They leave the parent. **A one-line parent cannot partition**: both halves hold
  that same line.
- **The share is a worker share.** `asked ÷ working` — a split of 5 *workers* off a 30-person band
  holding ~18 workers is a share of ~0.28 and takes ~8 people with it, so it takes **2** of 8
  lines, not 1. The plan's "five of thirty takes one or two" counts *people*.
- **A detached expedition carries a clone of its home band's set.** It is those same people walking
  somewhere, mints nothing, and folds back into the band it came from.
- **Checkpointed with the cohort** (`BandRecord::cohort`).
- **Redacted on a foreign row** — `foundingLines` is not on the redaction allow-list, so a rival's
  band publishes `0`. A band the viewer owns never publishes `0`.

Pinned by `core_sim/tests/founding_lines.rs` (starting bands of both factions, the split share and
its clamp, the one-line case, save/load and restore, the count off the encoded envelope).

#### The breeding ceiling — births stop at the union's `Σ K / holders`, and nobody is removed by it

Design: `docs/plan_civilization_steps.md` §"The mechanism: an isolated people cannot grow past its
lines" (#688, #691). An isolated people grows only to `|its lines| × K`; touch with another people
adds that people's lines while the touch lasts, and a population that reaches
`lineage.free_breeding_at` people is free for good.

- **The capped unit is a people's tie-joined group** (`lineage::tie_joined_groups`): its resident
  bands with a `BandId`, joined wherever `ConnectionLedger::tie_is_live(a, b)` holds (either
  direction), read off the ledger as the previous Visibility stage left it. It is the same
  function independence reads for a people's heart — one notion of "a people's bands in touch".
  A band with no `BandId` is its own population. Only resident bands count: a detached expedition
  is absent from the head-count and holds no lines of its own. A band of the same people out of
  sight stays in the group until its tie parks (~50 quiet turns), exactly as a stranger would.
- **The union is the members' OWN line sets, plus** the own sets of every band of a different
  people holding a live tie with a member (below). It is a union: a line two members share (a
  one-line split) counts once.
- **Ceiling = `lineage::shared_breeding_ceiling`** — `floor(Σ K / holders(line))` over the union,
  summed in fixed point. `holders` counts, per `(FactionId, LineId)`, the distinct populations of
  that people holding the line **in their members' own sets**: two unlinked halves of a one-line
  band get `floor(19 / 2)` = 9 each, relinked they are one holder and get 19. A line **borrowed**
  from another people counts whole (`holders` = 1) in the borrower's sum — the lender's own copy
  does not divide it, or a merged 8 + 8 pair would stay at `16 × 19 / 2` = 152, no higher than
  before they met. A breakaway people holding the same `LineId`s as the people it left is a
  different faction: the union dedups them and nobody divides. With every line held once it is
  plain `|union| × K`.
- **The lift is a HEAD-COUNT, latched per people.** `FreeBreedingPeoples` (checkpoint state,
  `SimState::free_breeding`) holds every people that has latched; it is set in the pre-pass,
  never removed, and inherited by a people born from it (`grow_faction_roster`'s `parent`). A
  people latches in the same turn's pre-pass, before any factor, when one of its breeding
  populations either opens the turn at `free_breeding_at` whole people, or has a shared ceiling
  of at least `free_breeding_at` (so its effective ceiling is the free size) and its opening
  head-count plus its uncapped would-be births reaches `free_breeding_at`. The births only count
  where the ceiling would let them carry the population there: a population whose ceiling fell
  below the free size (its foreign tie parked) bears nobody past that ceiling and does not
  latch. The latching turn's births are uncapped, so the head-count can pass `free_breeding_at`
  on it. A latched people's every population has factor `1` and publishes `breedingCeiling` `0`
  (`lineage::NO_INBREEDING_CEILING`). An unlatched population's ceiling is
  `lineage::effective_breeding_ceiling` — `min(shared, free_breeding_at)`. ~500 is the forager
  mating-network size (Birdsell's dialect tribe; Wobst's 175–475) at which a people finds mates
  without outside contact.
- **Births only, through a pre-pass factor.** `simulate_population` first resolves per population:
  the opening head-count, the headroom `max(0, ceiling − opening)`, and each member's
  **would-be births** — priced by `meal_and_births`, the same pure function `advance_demographics`
  prices them with, so the pre-pass and the resolve cannot diverge. The factor is
  `ceiling_factor(headroom, Σ would-be births)`: `1` when they fit (or nobody would be born),
  `headroom / Σ` when they do not, `0` at or above the ceiling. Every member takes the same factor,
  and `advance_demographics` multiplies its would-be births by it. Fixed point truncates toward
  zero, so `Σ births × factor ≤ headroom` exactly and `opening − deaths + births ≤ ceiling` holds
  with no epsilon. Deaths, maturation, aging and the bracket floors are untouched: **the ceiling
  never kills**, and a population above it (its tie bled out) bears nobody. What it does with the
  excess is "Shedding above the ceiling" below.
- **It is the fourth fertility factor.** `FertilityFactors.ceiling` sits beside `hunger`, `reserve`
  and `trend` and is in `multiplier()`, so `last_fertility_factors` attributes a withheld birth to
  the ceiling exactly as it attributes a hungry one to `hunger`. `food_multiplier()` is the three
  food factors alone — what the would-be births are priced on. `flows.births` (and so the `born`
  feed line) is the post-ceiling count; the `population_cap` clamp after it is still the aggregate
  safety net.
- **Parked for publication** on `PopulationCohort::last_breeding` (`lineage::BreedingReading`):
  the population's **post-turn** head-count (members' fixed-point totals summed, rounded once —
  the same rounding as `size`), its effective ceiling, `capped` (the factor was below `1`: the
  ceiling cut this turn's births; `false` when latched free, when every birth fit or when nobody
  would be born; Telling-only, not on the wire; the `lineage.breeding_capped` signal reads it), and
  the `members` / `peoples` rows below,
  the same on every member. Rewritten every turn; reset to the default on a fresh splinter.
- **On the wire**, appended to `PopulationCohortState`: `fertilityCeiling:long` (fixed point,
  neutral at 1e6, in the zero-reserve not-projected sentinel with its three siblings),
  `breedingPopulation:uint`, `breedingCeiling:uint`, then `breedingMembers:[BreedingMemberState]`
  — one `{ bandId, lines, people, fading }` row per own-people band in the population, self
  included, `BandId` order, `lines` the band's own count, `fading` = no edge between that band and
  any OTHER member carried contact in the last Visibility pass (always false for a lone band) —
  and `breedingPeoples:[BreedingPeopleState]` — one `{ faction, lines, fading }` row per OTHER
  people contributing lines, faction order, **no head-count**: `lines` counts union lines that
  came only from that people's in-touch bands (a line two foreign peoples share is credited to the
  lower faction id) and `fading` = none of its in-touch bands carried contact with a member in
  that pass. "Contact in that pass" is `last_contact_turn == tick − 1`: `advance_tick` runs in the
  Snapshot stage, after the Visibility pass that stamps contact. None of it is on the redaction
  allow-list, so a rival's row publishes zeros and empties. The world constants the client's split
  preview needs ride `CampaignSection.lineagePeoplePerLine` / `lineageFreeBreedingAt`, read off the
  live `DemographicsConfigHandle` at capture (`LineageConstantsState`, diffed whole). Checkpointed:
  the cohort carries the reading and `SimState` carries the latch; `SAVE_FORMAT_VERSION` 30.

#### Shedding above the ceiling — the leak, and the break-off (#690)

A population can sit ABOVE its ceiling when a lifter lapses (a foreign tie bled out, a relink dropped
a shared line's `K`). Births stop; this is what moves the excess. `systems::breeding_shed`
(`shed_breeding_excess`, then the exclusive `break_off_breeding_excess`) runs in the Population chain
**after `advance_population_migration`**, not straight after `simulate_population`: migration writes
every band's `last_emigrated` / `last_immigrated` unconditionally, so a shed booked before it would be
overwritten. The ceiling is still this turn's — it is the reading `simulate_population`'s pre-pass
parked on each cohort (`last_breeding`: the group's lowest member id, its effective ceiling), not a
second computation; the head-count is live, summed over the group's members when the shed runs.

- **A stale reading is never trusted.** `BreedingReading.faction` records the people the pre-pass
  grouped the band as; a band whose cohort faction differs (a remnant flipped in migration earlier this
  turn) is skipped as source and destination until the next pre-pass regroups it.
- **Trigger.** A group whose people is not in `FreeBreedingPeoples`, with a live head-count above its
  ceiling. `E = head-count − ceiling`.
- **The leak.** The group sheds `lineage.shed_share × E` a turn (`demographics_config.json`, **0.25**,
  validated in `(0, 1]` — a PLAYTEST DIAL). Each member band carries its share of the head-count; within
  a band the people are apportioned across brackets by migration's own weighting
  (`labor::weighted_leavers`: working `1.0`, children and elders `migration.dependent_weight`).
  Moves are instant, computed from one pre-move snapshot and applied together. **Shed people carry no
  founding lines**, exactly as migrants carry none.
- **Where they may go** is migration's predicate, factored into `labor::walkable_destination` and
  shared by both: within `WalkReach` (a road widens it); the source's own people, or another people's
  band only with a live band-to-band tie **and** open borders. Two more conditions: the destination is
  **not in the source's own breeding group**, and **its group has headroom** (`ceiling − head-count >
  0`; a latched people has none to run out of). Own people first, then the highest morale. No morale
  pull is asked: these people leave because the group is too big, not because they are unhappy.
- **Headroom is spent as the turn allocates.** A destination group takes no more than it has left and
  the shed spills to the next eligible band; whatever cannot be placed stays and is tried again next
  turn. A group is never pushed over its own ceiling by the leak.
- **Booked through migration's readouts and feed** — `last_emigrated` / `last_immigrated` and
  `push_migration_events`, one line per destination people. Neither carries a cause, and none was
  added. A shed move to another people carries knowledge exactly as migration's does
  (`labor::carry_knowledge_across`, `credit_migrated_knowledge`, `merge_migrated_knowledge`: the source's
  fragments scaled by `migration_fragment_scaling` and the share of the band that left, merged into the
  destination band, credited to the destination people, with the same "via migration" telemetry and
  diffusion events).
- **A group that cannot carry its excess stays.** If the parent band holds fewer lines than
  `lines_to_hold` of the planned break-off (its workers asked, with the dependants that follow by
  share), nobody breaks off: births stop and the group shrinks by ordinary deaths — people leave only
  when there is somewhere to go. The check is made before the split, so nothing is split and undone.
  There is no lever for it; the line count is the viability.
- **The break-off.** A group over its ceiling with **no eligible destination for any member** (not
  merely none with room left this turn) breaks the excess off as one group and a people of its own.
  The member with the most workers is the parent and sends `round(E × working ÷ total)` workers, so
  about `E` people leave once the split's share carries the children and elders. That is the ordinary
  split (`fission::split_band_from_parent_with`), so its floors apply: below
  `min_founding_workers`, or leaving the parent under `parent_min_workers`, it refuses and nobody
  moves (the excess is tried again next turn). The child then takes the independence break-away
  (`independence.md`: `break_away_as_new_people`, then `follow_the_band_to_its_new_people`) under
  `cause=breeding`.
- **The lines are COPIED, enough to hold the child's people, and the parent keeps every one of its
  own.** The child holds `max(1, ceil(child people ÷ K))` lines (`lineage::lines_to_hold`), the
  highest ids (`FoundingLines::copy_to_hold`), counted on the people the split actually moves after
  the worker rounding — so its own ceiling `n × K` is at least its head-count at birth. A new people
  needs enough founding families to be viable; a proportional share of the parent's lines left it born
  over its own ceiling, where it broke off again, in a chain. Two DIFFERENT peoples each count a shared line whole; only
  holders within one people divide its `K`. **While the two stay in touch the choice changes
  nothing**: the split's full tie puts each side's lines in the other's union ("Another people's
  lines count only while in touch"), so parent and child both read the whole set, ~`L × K`. It
  decides what happens **once the tie bleeds out**. Divided, the parent would fall to its remaining
  lines — its ceiling down by about `E · c / t` while its head-count is already at `c` — and would
  shed or break off again. Copied, the parent keeps its whole ceiling; the child falls back to its
  copied lines, which held its people at birth — if it grew past them on the parent's lines while in
  touch, it sheds that excess like any group, or stays and dwindles when it holds too few lines to
  carry it. The copy adds no line to the union of any population, so it is no exploit.
- **The child is the next turn's destination.** It is another people (outside the parent's group),
  fully tied and standing on the same tile, its borders open by default, and its group's ceiling
  counts the parent's lines while in touch, so it has headroom. The parent's later excess (including
  the residue the split's worker rounding leaves) therefore leaks into it, and a second break-off
  waits until no band anywhere can take them.
- **A split nobody commanded.** The dowry, the culture layer, the full tie both ways and the inherited
  heart reading are right as they are. The outfitting window is the player's chance to revise a split
  they made, so `StartingLoadout::close` shuts the child's the moment the split returns; the goods the
  split moved stay moved.
- **Derived queue.** `BreedingBreakOffs` is filled by the shed and drained by the break-off in the same
  chain, so it is empty at the end of every turn (`sim_state_coverage.rs` → `DERIVED_RESOURCES`). The
  break-off is exclusive (it spawns a band), which conflicts with every system, so
  `publish_trade_telemetry` is ordered after it.

Pinned by `core_sim/tests/breeding_shed.rs`: the leak moves `shed_share × E` to a neighbour with room
and moves no line; a destination takes no more than its headroom; nothing moves under the ceiling,
for a free-breeding people, to a band of the same group, behind closed borders or out of reach; a
stranded group founds exactly one new band in a new people with enough copied lines to hold its
people, the parent at its
ceiling and no second break-off the next turn; an excess too small to found a band stays put.

#### Another people's lines count only while in touch (#691)

A population's union is its members' own lines plus the **own** line sets of every resident band
of a **different** people that holds a live tie (`tie_is_live`, either direction) with any member.
Nothing is copied: a band's own `founding_lines` never change except by split, so when the tie
bleeds out (~50 quiet turns) those lines leave the union and the ceiling falls back — births stop
if the population is above it. **Not transitive**: you get the in-touch band's own lines, never
lines it is itself borrowing, because there is no borrowing state. Contact with a band of your own
people adds nothing either — the group already counts it. The pre-pass walks `ConnectionLedger::iter`
once for the foreign edges; the faction check lives there, so `connections.rs` stays faction-blind.

Pinned by `core_sim/tests/lineage_contact.rs` (two peoples in touch each reach `(own L + their L) ×
K` with their own sets unchanged; the tie bleeds out and the ceiling falls back; a quiet live tie
reads `fading`; A–B–C is not transitive; a line both peoples hold counts once; own bands out of
sight are one `fading` population until the tie parks, then two sharing a line's `K`; the head-count
latch grows free and survives the tie bleeding out, a people whose births fall short stays capped, a
population whose foreign tie parked below the free size does not latch on its births, the
latch survives save/load and a breakaway inherits it; the rows and constants off the encoded
envelope), `core_sim/tests/breeding_ceiling.rs` (a lone band grows to and holds at `L × K`; a tied
pair shares the union's one ceiling; an out-of-touch splinter caps at its own lines; a band above
its ceiling bears nobody and loses no one; the fields off the encoded envelope; the head-count
latch; the per-line share and the scatter bound), `lineage::tests` (the per-line share) and
`systems::population::breeding_ceiling_tests` (the factor's math, the effective ceiling, and a
capped turn's attribution).

### Supply Network (logistics from turn 0)

> **L1 (#1075) RETIRED PER-CAPITA POOLING.** `balance_supply_networks` only forms links and membership
> and opens the books now; goods move by delivery (`logistics.md`). Every passage below that describes
> pooling, the pooled crossing, the steady pooling runway term (`poolingSteadyNet`) or the
> `throughput_per_turn` / `friction` / `min_transfer_fraction` levers describes the retired behaviour;
> the link, reach and membership rules still hold.
Bands are small logistics nodes: `balance_supply_networks` (`supply.rs`, `TurnStage::Logistics`,
before Population consumes) joins **linked bands of one people** into **supply networks** (union-find
connected components) and each turn moves every commodity toward a **population-weighted per-capita
balance** across the network. Transfers are **throughput-limited** (`throughput_per_turn` per node)
and lose `friction` in transit; moves below the dead-band are dropped. So a gatherer band
automatically feeds a scout band it's near (you can specialize labor), while a band beyond reach, one
nobody has met, or one belonging to another people lives off its own larder. Throughput decides *how fast*, friction the leak — "free neighbor
sharing" is just the high-throughput/low-friction limit. The per-commodity math is the pure,
unit-tested `balance_commodity`. Config: `supply_network_config.json`.

> #### The link is a rider on a CONNECTION, and both halves of the rule are load-bearing
>
> **The pair test is ONE function, `supply::bands_link`** (same people, `link_holds`, a live tie), called by
> `balance_supply_networks` for pooling and by `city::Linker` for a city's ward set, so what pools and
> what a ward may share cannot drift apart. The caller passes the pair's free reach
> (`SupplyNetworkConfig::local_range`); pooling's behaviour is unchanged.
>
> **An undirected logistics link exists between two resident bands iff both hold** (`supply::tie_is_live`,
> arc #527 §Q4):
>
> 1. `hex_distance_wrapped(a, b) <= max(reach_tiles, path_reach_tiles(roads, trace_path(a, b, ..)))`
>    — the geometry, **widened by whatever road runs between them** (`supply::link_holds`; the payoff
>    and its weakest-tile reading belong to `routes.md`); and
> 2. `ConnectionLedger` holds a live tie (`strength > NO_TIE`) between their `BandId`s in **at least
>    one direction**.
>
> **Rule 1's free reach is per people** (`docs/plan_far_kin.md` §3): `reach_tiles` (3), or
> `reach_tiles_with_messengers` (4) for a pair of a people that knows `messengers`
> (`SupplyNetworkConfig::pooling_reach`; links are same-people gated, so both nodes of a pair share
> the answer). **Only `balance_supply_networks`' link test reads it.** `WalkReach`, the work party's
> local range, the ferry reach and the road bonus (`free_pooling_reach_tiles − reach_tiles`) keep the
> shipped `reach_tiles`, so learning messengers never shrinks what a road does for a walker. Loading
> requires `reach_tiles <= reach_tiles_with_messengers` and `build_headless_app` panics unless
> `reach_tiles_with_messengers <` the trail rung's `holds_link_to_tiles`.
>
> **A pair of bands in one tribe links out further still** (#862): `reach_tiles_in_tribe` (**5**) is the free
> reach of a same-tribe pair, `max(that pair's free reach otherwise, reach_tiles_in_tribe)`, and roads widen
> it as they widen the others. `balance_supply_networks`' link test is its only reader (not the walk,
> migration or belief). Loading requires `reach_tiles_with_messengers <= reach_tiles_in_tribe` and boot
> requires `reach_tiles_in_tribe <` the trail's `holds_link_to_tiles`; the bins are sized by it. See
> `leadership.md` -> "A tribe levies its bands".
>
> **Rule 1 is measured in hex steps, which widened pooling at the diagonals.** It was
> `wrapped_distance_sq(a, b) <= reach_tiles²` — squared Euclidean on odd-r *offset* coordinates —
> making the supply network the only reach in the sim not measured the way `band_work_range`, the
> hunt leash and a predator's prey-sensing disk are. Euclidean on offset coords is **stricter than
> it reads**: two camps at `(53,15)` and `(56,14)` are exactly 3 hex steps apart, but score
> `3² + 1² = 10` against a threshold of `9`, so at the shipped `reach_tiles: 3` they were excluded
> by one unit — no pooling, no supply-link line, and (because the automatic pooling link is the only
> road traffic that exists) no road could ever form between them. Moving to hex distance is a
> **gameplay change**, not a refactor: every band's pooling reach grows at the diagonals and
> `reach_tiles: 3` finally means three hexes.
>
> **The spatial-hash neighbourhood is unchanged by the metric.** The union bins nodes into
> `cell_size`-wide cells and compares only against neighbouring cells (±1 in y, ±2 in x across the
> wrap seam). That is a superset under either metric for the same reason `hex_range_tiles` may scan
> a bounding box: every hex step changes the offset column and row by at most 1
> (`HEX_NEIGHBOR_OFFSETS`), so a tile `reach` steps away is within `reach` columns and rows — the
> same offset box `dx² + dy² <= reach²` implies.
>
> ⛔ **BUT THE CELL IS SIZED BY THE WIDEST DISTANCE THE TEST ACCEPTS, NOT BY `reach_tiles`.**
> `cell_size = max(reach_tiles, reach_tiles_with_messengers, routes::max_route_reach_tiles(ladder))`, because rule 1 now accepts a
> routed pair out to a paved road's reach. Sizing it by `reach_tiles` alone would drop long routed
> pairs **silently** — it fails as *some long roads just don't work*, with nothing erroring anywhere.
> The seam is what keeps the neighbourhood following a retuned rung with no call site moving.
>
> The edge used to be derived from proximity alone, which made this a second independent
> implementation of *"goods move between two bands"* beside a trade shipment's tie gate
> (`connections.md` → "The first rider exists"). It is now the same object, which is what gives the
> route ladder something to attach a route to.
>
> **`reach_tiles` stopped meaning "who shares" and now means "the distance at which a link holds
> itself for free".** It has to stay: without it two bands that once met would pool across the whole
> map, which is exactly the distant-splinter case a shipment exists to serve. **Beyond it, a road is
> what holds the link open** — and that is purely additive: a pair inside `reach_tiles` pools exactly
> as it always did.
>
> **Either direction, not both.** A connection is directed — *who found whom* — and whether a rider
> requires mutuality is the rider's business. Pooling is one undirected mechanism, and requiring both
> edges would make the commonest traffic in the game depend on two independent sight sweeps agreeing
> on the same turn.
>
> **A parked tie does not pool**: `strength == NO_TIE` is the keystone's *"at zero nothing flows"*.
> **A cohort with no `BandId` is never even a node** — it has no identity to tie, so it cannot be an
> endpoint.
>
> **The LINK is faction-blind; the POOLING POLICY is same-faction** (`supply::pools_freely`). Whether
> two bands have a logistics link asks nothing about faction — that is the arc's edge, and the
> connection primitive's *"no faction on the edge"* discipline governs it. What the balancer does
> over that link is this rider's own policy, and free per-capita equalization is a same-faction
> affordance: a parent band feeding the splinter it just calved has one interest at both ends, while
> the same move between two peoples is your larder draining into a stranger's because they camped
> nearby. Cross-faction exchange is a **shipment** (#517) or a **priced exchange** (#546) — never free
> equalization, which would otherwise become an accidental default the day #513 lands.
>
> **The faction test gates the UNION, not a post-hoc partition of a built component**, and that is
> the non-obvious part. Partitioning components afterwards would let bands A and C of one people —
> each within reach of a foreign band B, neither within reach of the other — share a component and
> pool *through* B, relaying goods across a stranger's camp. Gating the union reproduces exactly the
> pairing the proximity-only network had. The spatial bins stay keyed on **position alone**: they are
> geometry, and a foreign neighbour merely widens the candidate net.
>
> **The ledger is read one stage EARLY, and that is accepted.** `advance_connections` runs later the
> same turn in `TurnStage::Visibility`, so the pass sees the previous turn's contacts, and on the
> world's first turn the ledger is empty and nothing pools at all. It is self-correcting: bands open
> with `startup.food_reserve_days` of their own food, and two bands inside `reach_tiles` see each
> other every turn, pinning the tie at `FULL_TIE` from turn 2 on. The stages are not reordered and
> supply does not seed the ledger — a second producer of contact that no sight sweep agrees with is
> the drift `connections.md` exists to prevent.
>
> The pre-refactor pooling numbers are pinned as literals by
> `supply_network::a_connected_network_moves_exactly_what_the_proximity_network_moved`, paired with a
> liveness assertion because "two runs agree" is also what a dead mechanism reports.

> #### The dead-band is RELATIVE, because one balancer serves food and a bone pile
>
> `min_transfer_fraction` (0.0025) drops a move smaller than **that fraction of the node's own
> per-capita fair share** of that commodity. It is not a quantity, and the distinction is the whole
> of the lever.
>
> ⛔ **THE DENOMINATOR IS THE FAIR SHARE, NOT THE NETWORK'S TOTAL, AND THAT IS NOT A DETAIL.** The
> threshold is compared against a **per-node** move, so denominating it in `Σ stores` made it grow
> linearly with member count while a node's share stayed put: two camps holding 200 food each
> resolved `0.4`, twelve camps holding 200 each resolved `2.4`, and a band `2.0` short of its share
> was zeroed out of both `sends` and `wants` and got nothing — worse than the absolute floor it
> replaced, on exactly the large networks the relative form exists to serve. Against the fair share
> both cases resolve `0.5`, by construction.
>
> The dial was an absolute `min_transfer: 0.5` from the food-only original and never moved; when
> materials were given to the same balancer they inherited it unexamined. **Food is held in the
> hundreds**, where `0.5` is the noise floor it was chosen to be. **A material is held in single
> units and pools per `(material, rating)`** — bone is rated on `density` × `length`, and the shipped
> fauna roster spreads it over **eight distinct rating piles**, so a band holding three bone from four
> species holds four piles of under one unit each, balanced independently.
>
> On a pile of `0.75` an absolute `0.5` floor is not a dead-band, it is a **wall**: per-capita
> equalization computes a `0.375` move and the floor drops it, every turn, in silence. The symptom
> from play was a band blocked on bone for hoes while the camp three hexes away held some — and
> because materials then had no transfer account at all, nothing on the glass could say so. They
> have one now, per rating: see "The cause key and the crossings list".
>
> **`0.0025` is calibrated to leave food where it was**, not as a fresh tuning judgement: two camps
> holding 400 food between them have a fair share of 200, and `200 × 0.0025` is exactly the retired
> `0.5`. On a `0.75` bone pile the same dial resolves `0.00094` — **some 400× smaller than the
> `0.375` move it would have to block**, so it cannot wall one, and it rises with the pile, which is
> the point. (It is emphatically *not* "below the `Scalar` quantum": `Scalar::SCALE` is `1_000_000`,
> so `0.00094` is ~940 quanta and a perfectly live comparison.) All three halves are pinned —
> `supply::tests::the_shipped_fraction_still_damps_churn_at_food_scale`,
> `a_sub_unit_material_pile_pools_where_the_absolute_floor_walled_it` (which asserts the same stores
> under both dials, so the claim stays comparative) and the member-count case above.
>
> ⛔ **EQUALIZING A MATERIAL CAN TAKE A BAND *BELOW* A RECIPE THRESHOLD IT WAS ABOVE**, and the
> retired floor was hiding that by accident. A recipe's gate is `pass_is_affordable`
> (`systems/crafting.rs`), which reads `LocalStore::material_total` — **summed across every rating
> batch**, so fragmentation across the eight bone piles never blocked a craft and a `0.375` arrival
> genuinely can be what makes a pass affordable. What *can* block one is the equalization itself:
> band A holding `1.2` bone beside band B holding `0.3` used to keep its `1.2`, because the `0.45`
> move fell under the absolute floor; now it ships, both land near `0.74`, and **neither can make the
> hoe either of them could have made**. Concentration is what a whole-unit recipe needs and pooling
> is what destroys it.
>
> **That is a consequence to know, not a bug to engineer around.** It is inherent to per-capita
> equalization; the floor only masked it inside a `0`–`0.5` window, and re-introducing a
> craftability guard would make the balancer read a recipe's demand. Getting a whole bone to a
> particular band is a **shipment** (#517) — an explicit act — and the decision the shipment exists
> to be is exactly what a demand-aware balancer would delete.

Each turn the same pass also records **network membership** in the `SupplyNetworkMembership`
resource (`entity → id`, cleared and rebuilt every turn): each connected component with ≥ 2 bands
gets a stable id (`1, 2, …` in the BTreeMap's sorted-root order), singletons get none. The capture
reads it into each cohort's snapshot field `supplyNetworkId:uint` (`0` = not in a multi-band
network, `>= 1` = shared id) so the client can draw supply links between co-networked bands. It is
rebuilt every turn yet **checkpointed per band** (`BandRecord::supply`), because a restored world is
captured before any turn runs and must publish the links the world it restored did — see
`checkpoints.md`.

The cohort snapshot also carries two derived per-band food-readout fields the client renders:
`turnsOfFood:float` — **the honest larder runway: TURNS until the larder is empty, income
included** — and `activity:string` (`idle | forage | hunt | scout | warrior`, the target-kind
with the most workers in the band's `LaborAllocation`). Both are computed at capture in
`population_state`.

> #### `turnsOfFood` is `larder / net drain` — ONE formula for a band and an expedition
>
> **`runway = larder / (consumption − income)`.** An expedition has no labor income, so it reduces
> to `provisions / consumption` — **exactly** the historical reading, unchanged (pinned by `snapshot::population::tests::an_expedition_reports_provisions_over_consumption`).
> A resident band with real income gets the honest number instead of the old `larder / demand`, which
> **assumed the band stops gathering and hunting** and so read badly pessimistic — a header saying "4"
> above a FOOD OUTLOOK chart showing ~9. Do not special-case the two actors.
>
> It is resolved the way that chart resolves it (`snapshot::population::larder_runway_turns`), so
> they cannot disagree by a turn or two on the same panel: (0) **the meal comes before the take**
> (`MealOrder::BeforeIncome`, `meal_first_runway`) — `simulate_population` eats `min(need, larder)`
> after pooling has settled (Logistics) and before `advance_labor_allocation` credits the turn's
> income, and the answer is **the meals the store covers before the first it cannot, plus the
> fraction of that one it can** (`k + available_k / need`), so a store that cannot cover the next
> meal even after pooling reads under one turn; (1) walk the larder forward over the **merged
> per-source `arrivals` schedules** in that order — pooled net, meal check, arrival; (2) it survives
> the horizon (or **no
> source was projected at all** — an empty schedule is *no data*, never a famine): fall back to the
> smooth arm on the **steady** income (Σ per-source `realized`, computed locally at capture — see
> the retirement note below) — **meal first here too**: with `net = need − income − pooled` the
> first short meal is `k = ⌊(larder + pooled − need) / net⌋ + 1`, not `larder / net`, and it is
> pinned against a brute-force walk (`snapshot::population::tests::{the_smooth_arm_counts_meals_eaten_before_the_income_lands,
> pooling_feeds_the_next_meal_before_the_runway_calls_it_short}`) — capped at the sentinel; (3)
> `net_drain <= 0` (net-positive): the `999.0` **not-food-limited** sentinel, which the client
> renders as ∞.
>
> **Income includes the STEADY POOLING term, not this turn's pooled crossing**
> (`snapshot::population::pooling_steady_nets`, published as `PopulationCohortState.poolingSteadyNet`,
> native key `pooling_steady_net`). Pooling keeps per-capita larders level across a supply network, so
> in steady state each band lives on its **share** of the network's net rather than on its own:
>
> ```text
> pooling_steady = share x network_net - own_net
> share          = the band's balancing weight (cohort.total(), what balance_supply_networks weights by)
>                  / the sum of the network's members' weights
> net            = steady income (the runway's Σ realized over standing_yields, need rows left out) - demand
> ```
>
> It is clamped in magnitude to `supply_network_config.throughput_per_turn` and an inflow is cut by
> `friction` (the receiver gets `1 - friction` of what is shipped). It enters both arms as a standing
> per-turn rate - added to every turn of the arrival walk and to the steady income in the smooth arm -
> signed and otherwise unclamped, so a band that feeds its neighbours drains faster, a band they feed
> lasts longer, and income plus the term covering demand is the sentinel as before. A band in no
> network has no entry and reads `0`.
>
> **Why not this turn's crossing** (the earlier basis, `pooled_food_net`): a neighbour's whole-animal
> kill swings one turn's pooling by several food while the network's drain is steady - a band read a
> 4-turn runway after pooling out 4.59 in one turn, when the whole network was losing about 1.3 a
> turn. A band fed by its neighbours (own income below demand, network in surplus) still reads fed,
> because its term is the share of a surplus. **Membership is a per-turn resource**
> (`SupplyNetworkMembership`), so the term is a capture pre-pass over every member of a network (the
> share needs the other members' nets), computed from the same per-band terms the runway uses; a
> recapture republishes the same value. The hunting need clock (`kill_turns_of_food`,
> `hunt_by_need`) reads the same steady term — `systems::labor` runs the `pooling_steady_nets`
> pre-pass for it — so the clock and the runway agree on one basis. The fodder runway keeps its own
> reading (`local_net()` folded into its income). **A dowry is still not a term** (a split's one-off). Pinned by
> `snapshot::population::tests::{the_steady_pooling_term_shortens_the_runway_out_and_lengthens_it_in,
> a_turns_pooled_crossing_does_not_move_the_runway, a_band_fed_by_its_pool_reports_the_not_food_limited_sentinel}`
> and, on the encoded frame, `integration_tests/tests/pooling_steady_runway.rs` (a neighbour's lumpy
> turn moves no runway and the three bands agree; a band fed by its neighbours reads the sentinel; a
> lone band reads `0`).
>
> **The drain is NEED — the forward `food_demand`** (what the people must eat), never
> `last_food_consumption`: the actual debit is `0` before a band's first turn and falls short of
> need exactly when the larder ran out at meal time, and a band cannot be "not draining" because it
> had nothing left to draw.
>
> **⛔ THE MEAL-BEFORE-TAKE ORDER IS WHY A HAND-TO-MOUTH BAND READ `999`.** Found in a live
> playtest's run record: a band holding ~3–6 food against a need of ~3.6, with a steady income
> above its need, lost people every lumpy low-income turn while the runway read the sentinel. A walk
> that let each turn's arrival land before the meal saw the larder refill in time; the sim feeds
> the meal from what the store held when it began. Pinned on the encoded frame by
> `food_shortfall::a_band_whose_larder_is_short_at_meal_time_publishes_its_hunger_and_a_real_runway`,
> with `a_well_stocked_band_publishes_no_shortfall_and_eats_what_it_needs` as its control. The
> **hay** runway keeps `MealOrder::WithIncome`: a pen's feed settles inside the labor pass beside
> the Fields' harvest.
>
> **Consequence, intended:** a band with strong income now reads healthier and **stops tripping
> starvation alerts it should never have tripped** (the map food dot, the turn-orb `starving`
> producer and `_food_is_concerning` all key off this field). Measured on a fed 30-person forage
> band: **4 turns → ∞**. A genuinely starving band is unchanged to within the walk's ±1 clamp. The
> UI thresholds (`band_status_config.json` warn 10 / critical 5) are now measured against a runway
> that is *income-inclusive*, so they fire later by construction — retune there if red arrives too
> late to act on.

Alongside them the snapshot exports `laborAssignments`/`idleWorkers`/`workingAge`,
plus `workRange` (from `labor_config.json` `band_work_range`, global config today, surfaced per-band
for the work-range ring) and `watchedRadius` (the watched ground's edge:
`visibility_systems::watched_radius(reach_tiles, scouting_reach)` = `reach_tiles + scouting_reach`,
`0` with no reach — the same function that keeps wild predators out, so the client's map border marks
the edge they stay behind; where the vantages stand is `scout_vantage_posting_distance`, which only
the sight sweep reads). The cohort also carries `scoutingRangeMax` (`labor_config.scout.range_past_local_max`, the
stepper's ceiling); the local range is `moveFerryReachTiles`.

**Per-source food-income breakdown (retained yield telemetry).** `advance_labor_allocation` rebuilds
`LaborAllocation.last_yields` each turn — one `SourceYield { actual, sustainable, wasted, workers_needed, overdraws, realized }`
(f32 provisions + a worker count)
per assignment, **in the same index order** as `assignments` (so the snapshot zips by index — every
`LaborAllocation` mutator keeps the two aligned; see "Assign-time yield seeding"). It is **excluded
from `LaborAllocation`'s equality** (manual `PartialEq` compares assignments only) so per-turn
telemetry can't perturb a comparison of two allocations' intent. A row is also written **at assign time**, seeded from the source's
pre-commit forecast, so a brand-new assignment shows its expected yield instead of `+0.00` before the
turn resolves (see "Assign-time yield seeding (the `+0.00` fix)" under Pre-commit Yield Forecast). Definitions: **`actual`** = the provisions the source produced this turn
(the value added to the larder); **`sustainable`** = what it could yield without drawing down its
stock. As of §0-ii **forage is depletable too**, so a forage `sustainable =
sustainable_yield(biomass_before, carrying_capacity, forage.ecology) × forage.provisions_per_biomass ×
output_multiplier`** (**MSY** — regrowth at the most-productive biomass K/2, so a *full* patch still
reads a positive sustainable harvest, no longer 0) — the plant mirror of the
**hunt `sustainable = sustainable_yield(biomass_before, carrying_capacity, ecology) ×
hunt.provisions_per_biomass × output_multiplier`** (MSY at the *pre-take* biomass). `sustainable_yield`
is shared by hunt + forage (`fauna.rs`); `net_biomass_delta` remains the **actual** per-turn biomass
evolution used by `regrow_biomass`/`advance_herds` (0 at K — correct there, unchanged).
A Sustain gather/hunt reads `actual ≈ sustainable`; an over-draw reads `actual > sustainable` (the
overdraw ⚠). Scout/Warrior push `{0,0,0}`. **`workers_needed`** is the parallel **overstaffing**
signal — and it has **two shapes, because the two webs' products differ**:
- **Forage (continuous)** — the *minimum* assigned workers that would have produced the same take:
  `ceil(take_biomass / per_worker_capacity)` clamped into `[1, assigned]` when anything was taken, else
  `0`, via the shared `workers_needed_for_take` helper (capacity = `forage.per_worker_biomass_capacity ×
  seasonal_weight`, matching `forage_take`'s worker cap so a low-season labor-bound patch isn't falsely
  flagged).
- **Hunt (whole animals)** — the **crew for the meat the ceiling allows, as a rate**
  (`fauna::hunt_haul_workers`,
  `ceil(ceiling / hunt.per_worker_biomass_capacity)`, with the crew curve's plateau (`fauna::CrewCurve`) beside it - see `fauna.md`), off the stance's
  `hunt_escapement_ceiling`), **NOT** the lumpy `workers_needed_for_take(take.carried, …)`.
  A slow breeder whose room above its floor is lighter than one body drops **0** animals on a wait
  turn, so inverting `carried` would collapse `workers_needed` (to `0`, or the herder count for a
  managed herd) and **contradict the same row's `wasted_yield`** on that turn. Taking the crew on the
  same ceiling the take is bounded by makes the two agree by construction, and it equals the client
  compose panel's `_max_useful_workers` cap. A managed herd wraps it in
  `max(herders_needed, hunt_haul_workers)`; a wild herd (`herders_needed == 0`) reports it directly. See
  "Herding is standing labor" for the full note.
**Every rung derives it** (slice 7 — a managed source used to be fixed at `1`, which asserted that one
worker could carry home whatever the land offered). When the binding constraint on a source's take is **not** labor
(policy ceiling / biomass / regrowth), `workers_needed < assigned` → the source is overstaffed and the
extra workers were idle. The snapshot surfaces all of this: each `LaborAssignment` row
carries `actualYield`/`sustainableYield`/**`workersNeeded`** (client accessor `workersNeeded()`), and
each `PopulationCohortState` carries band-level
`foodIncome` (Σ per-source `actual`) + `foodConsumption` (the food the people **actually ate** this
turn — `PopulationCohort::last_food_consumption`, the real `stores` debit at the turn's *opening*
brackets, **not** a `food_demand` re-derived at capture on the post-turn brackets; the same turn's
births would inflate that and break the larder ledger identity by exactly the growth. `turnsOfFood`
drains by the post-turn `food_demand` instead — a forward "turns I can last", a different question;
see the runway callout above). Beside it ride **`foodNeed`** (`PopulationCohort::last_food_need` —
the `food_demand` the meal was measured against, returned by `advance_demographics` itself so need
and meal are one number) and **`foodShortfall`** (`need − eaten`, never negative; `0` on a fed
turn) — **this turn's hunger**, the thing starvation deaths are made of. The two differ from
`foodConsumption` exactly when the larder was short at meal time, which a band living hand-to-mouth
hits on every low-income turn because the meal comes before the take lands; `foodIncome −
foodConsumption` alone reads such a band as healthy. `foodConsumption` itself stays **eaten**: it
is the larder identity's term.
All derived at capture (0 on a band no turn has resolved yet). **The client
consumes these next** (allocation-panel rows + tooltip + ledger footer, a follow-up PR): a per-turn
`actual > sustainable` is the client-derived **overhunting signal** — a *leading* flow indicator,
distinct from the stock-based `ecology_phase` — and `workers > workersNeeded` is the **overstaffing**
indicator (flag the wasted labor on the source row + the forage biomass/cap tile-card row).

**The steady headline — `realized` / `realizedYield`.** The lumpy per-source
`actual` makes the band panel's "Food /turn" **swing** turn-to-turn (a whole-animal hunt pays 0 for
~6 turns then a spike). So each `SourceYield` also carries **`realized`** — a **FORWARD PROJECTION**:
the average food/turn the source will deliver over the next `labor_config.yield_average_horizon_turns`
(default **40**) turns, computed by simulating the herd/patch forward from its CURRENT state under the
assignment's policy + worker count (`fauna::project_realized_hunt` / `forage::project_realized_forage`,
mirroring the real turn order Logistics-regrow → Population-take, exactly as
`systems::expeditions::denial_forecast` does). It is a **pure function of state** — no history, no
persistence. The seed and the resolved row are **not** bit-identical: the seed projects from
before the next regrowth, the in-turn row from the source this turn already regrew
(`ProjectionStart`), and the whole-animal take inside the window re-phases by a body as it slides —
`resolved_hunt_realized_equals_the_seeded_realized` bounds that as "no lurch", not equality. Each
projected step averages the kill over the retreat's outcomes and lands it in whole animals through
the fight's wound ledger, or carries the fraction at a pen (`KillCarry`; see `yield-forecast.md`).
**Why
not the instantaneous rate** (the bug this replaced): the instantaneous steady rate is
`sustainable_yield(current biomass)`, and biomass *sawtooths* every time a whole animal is killed
(drops one body, regrows between), so an instantaneous reading tracks that sawtooth — the projection's
N-turn average does not. **A food-peak projection sits ABOVE `sustainable` on a source standing over its
floor**, because the first projected turn draws the accumulated surplus down to `K/2` and the rest of
the horizon pays the regrowth; that is honest, not an overdraw. It **uses the assignment's actual
floor**, so dragging the floor re-projects (a herd settled at the food peak reads flat ≈ MSY over the
full horizon; one held below it declines within the window and the average honestly reflects it). A
**self-terminating** floor — `0`, which strips the herd and is the ONLY extinction case
(`fauna.md`: any floor above `0` strips to it and stops) — **breaks the loop early and divides by
the turns ACTUALLY simulated** (not the full cap), so it reads the high strip-rate it delivers *while
the source lasts* instead of a horizon-diluted average (`REALIZED_PROJECTION_TAKE_EPSILON` is the
negligible-take floor that ends the loop). Reuses the shared model helpers (`regrow_biomass`,
`hunt_escapement_ceiling`, `pen_yield_biomass`, `HuntYield::apply`, `forage_take`,
`herd_ecology`/`herd_capacity`) — no second copy of the ecology or take math. On the wire, `LaborAssignment.realizedYield` is appended
(append-only). **The `actual` value and the ledger identity are unchanged — `realized` is a parallel
steady value, never a replacement.** `PopulationCohortState.foodIncome` = Σ `actual` stays exactly as
it is: it is the real arrivals and is load-bearing for the
`larder_delta == foodIncome − foodConsumption − foodSpoiled − foodLeftBehind + transferReceived −
transferSent − foodIntoStore + foodFromStore` ledger identity.

> **`transferReceived` / `transferSent` are the food that CROSSED BETWEEN BANDS** —
> `PopulationCohortState.transferReceived` / `transferSent`
> (the summed `received()` / `sent()` of `LaborAllocation::last_food_transfers`, arc #527). Every other term is
> about *this* band: what its own workers produced, what its own people ate, what its own raid cost
> it. Food that **moves between larders** therefore fits nowhere in it, and three
> things move food between larders: `balance_supply_networks`, every turn since turn one; a **trade
> expedition** carrying a shipment (`.claude/rules/core_sim/expeditions.md` → "A shipment is a party
> that walks it"); and a **band split** handing the new band its share of the parent's stores
> (`.claude/rules/core_sim/fission.md` → "The dowry is a transfer, and it is booked as one").
>
> **The supply-network half was a pre-existing hole, and it is measured rather than asserted.** The
> two sibling ledger tests each stand up a *single* band, so no network forms
> (`MIN_NETWORK_MEMBERS` is 2) and the identity was never exercised against a transfer at all;
> `transfer_food_ledger::the_pre_transfer_identity_is_short_by_exactly_the_move` reproduces the gap
> and shows it is exactly the move, on both bands, in opposite directions.
>
> **One pair of terms for every producer, not one pair per producer.** A supply-network move, a
> shipment landing, an expedition's launch draw and a party's pack coming home are one fact — *food
> that crossed between bands outside income and consumption* — and minting a term per mechanism is
> how a ledger acquires five fields that answer one question. **Two named magnitudes rather than one
> signed net**: a band that both sends and receives in
> one turn is doing something, and a signed net would render that as nothing happening.
>
> **BUT THE PLAYER ASKS ONE QUESTION FINER THAN THAT — *what moved it*** (issue #548). The split is
> `TransferLink`, two arms and no third: **`local`** is bands standing together with nothing
> travelling (`balance_supply_networks`, and a fission's dowry), **`route`** is an expedition party
> carrying it (a shipment's launch draw and its delivery, a hunt's drop-off, a fold-back on the way
> home). The link names the **vehicle, not the errand**, which is why a hunting party's homecoming is
> `route`. Published per turn as `transfer{Local,Route}{Received,Sent}Turn`, and **exhaustive by
> construction**: every writer books through one `TransferLedger` that has no unclassified arm, so
> `local + route` is exactly the pair above in each direction — pinned by
> `transfer_food_ledger::both_accounts_state_which_link_moved_the_goods`, on a turn where one band
> both pools and takes delivery. There are deliberately no accumulating twins of the eight: the
> identity is closed by the summed pair, and the split is a readout.
>
> **The window is the SNAPSHOT window, not the turn.** Unlike the other four terms this pair has
> writers *outside* `run_turn` — a `send_trade_expedition` (or `send_expedition`) command debits the
> larder when it is applied, between two published frames. So every writer **adds** and exactly one
> system clears: `systems::reset_transfer_ledger`, in the Snapshot stage **after**
> `capture_snapshot`. Clearing at the top of the turn instead would drop every command-time draw and
> leave the identity short by exactly the shipments the player sent. **The identity therefore
> reconciles turn frame to turn frame**, over exactly that window.
>
> **A RESETTING term is blank on a refreshed frame, which is why the pair a client renders is a
> second one.** `snapshot::recapture_snapshot_in_place` re-runs the capture against live components
> after **every dispatched command**, so the frame a client is holding is more often a refreshed one
> than the turn's. The other four terms are per-turn values on `PopulationCohort` and re-read
> unchanged there; this pair had been cleared by then, so a refreshed frame published `0.0` for both
> and overwrote the correct turn-end frame — one command after a turn blanked the ⇄ rows on the band
> panel. The per-turn twins live on `PopulationCohort::last_turn_food_transfers`
> (wire: `transferReceivedTurn` / `transferSentTurn`, and the four
> `transfer{Local,Route}{Received,Sent}Turn` arms beside them) and are copied off the accumulator by
> `systems::publish_turn_transfers`, in the Snapshot stage between `advance_tick` and
> `capture_snapshot` — the turn path only — so a recapture republishes them intact. **On a turn frame
> the two pairs are equal by construction**, being one counter read a moment apart; they diverge only
> on a refreshed frame. A client renders the per-turn pair and reconciles the identity with the
> accumulating one, between two turn frames. Pinned by
> `transfer_food_ledger::a_recapture_still_publishes_the_turns_transfers`, which drives the recapture
> path itself — a second `capture_snapshot` does not reproduce it.
>
> **Food only — for the IDENTITY.** Materials cross between bands too — the network pools them per
> rating, a shipment carries them — and there is deliberately **no materials identity** and no
> material ledger arm: a scalar total of hide and bone is the retired trade axis under a new name.
> What materials do have is **crossings**, one row per rating — see the callout below.
>
> **FODDER KEEPS THE SAME FOUR ARMS AND CLOSES NOTHING** (`LaborAllocation::last_fodder_transfers`,
> wire `fodderTransfer{Local,Route}{Received,Sent}Turn`). Hay pools exactly as grain does — the
> balancer walks a band's whole store — and until #548 nothing counted it, so a receiving band's
> `fodderStore` rose with only *grown* and *eaten* to explain it. What the account buys is the rows
> that name the **link kind** the hay crossed — `⇄ Local exchange` / `⇄ Trade route` — and the
> **runway**, which nets the **`local`** arm in and deliberately not
> the `route` one (`yield-forecast.md` → "Local crossings are a rate and count; route crossings are
> events and do not"); it is not a second reconciliation identity. **Its `route` arm is live**: a
> shipment's manifest takes a `fodder` line (issue #590), so a party carries bales between camps.
>
> #### The cause key and the crossings list — WHY it crossed, beneath the four arms (issue #731)
>
> The link names the vehicle; a player also asks *what happened*, and the two diverge exactly where
> it matters — a hunt's drop-off and a neighbour's shipment are both `route`, and only one is trade.
> So every writer books a **`TransferCause`** (`components.rs`), and each cause has exactly one link
> (`TransferCause::link`), so a crossing's link is derived rather than chosen:
>
> | Cause | Link | Counterparty | Writer |
> |---|---|---|---|
> | `Pooled` | local | **none** | retired (L1, #1075) — nothing writes it; old saves and the wire keep the code |
> | `Delivered` (code 12) | local | the other band | `logistics_pass::advance_logistics` — a delivery, booked on both bands |
> | `DowryOut` / `DowryIn` | local | the other half of the split | `systems::fission` (`fission.md`) |
> | `ShipmentOut` | route | the destination | the trade launch — **the cargo only** (`expeditions.md`) |
> | `ShipmentIn` | route | the sender (the party's home band) | a shipment landing |
> | `PartyHome` | route | none — names the party (a work party has no `BandId`, so it names none) | a party's **own pack**: a hunt's drop-off, the `Returning` fold-back, a cancel in camp, and a **work party's caravan** landing as each stood-down walk home arrives (`systems::labor::bring_the_party_home`, `work-party.md`) |
> | `PartyProvisions` | route | none — names the party | a party's launch larder (a scout's, a shipment party's) |
> | `ShipmentReturned` | route | the destination — names the party | a trade party's **undelivered cargo**: the `Returning` fold-back, a cancel in camp |
>
> **Nine writer sites, eight causes.** The work party's settle step is the ninth, booking `PartyHome`. The cancel-in-camp fold-back (`cancel_party_standing_in_camp`
> in `bin/server.rs`) is the eighth site and books the same causes as the `Returning` arm, through the
> same `FoldBack::book_home`: the pack as `PartyHome`, the cargo as `ShipmentReturned`. A returned
> shipment names the counterparty and party its launch's `ShipmentOut` named, both read off
> `ExpeditionMission::consignee`, so the two rows net against each other.
>
> **The ledger is unchanged and remains the ledger; the cause detail is ADDITIVE.** Each crossing is a
> `TransferCrossing` row on `LaborAllocation::last_transfer_crossings` — `{commodity, rating, readings,
> direction, link, cause, counterparty, party, amount}` — and **`LaborAllocation::book_crossing` is the
> one way either is written**: for `FOOD` / `FODDER` it credits or debits the ledger arm *and* merges
> the row, in one call, so the rows summed per `(link, direction)` equal the arms by construction. A
> material has no arm and books its row alone. Pinned on real turns off the encoded envelope by
> `transfer_food_ledger::the_crossings_add_up_to_the_ledger_on_a_pooling_and_shipping_turn` and its
> dowry and recapture siblings.
>
> **The food runway reads the rows**: its income term includes this turn's `Pooled` food net, and no
> other cause (see "`turnsOfFood` is `larder / net drain`").
>
> **Rows merge by key** — everything but the amount (a material row's exact reading blends on the
> store's own amount-weighted rule) — so a band that pools every turn holds one `Pooled` row per good
> and direction, not one per pass. The window, the reset (`reset_transfer_ledger`) and the per-turn
> twin (`PopulationCohort::last_turn_transfer_crossings`, copied by `publish_turn_transfers`) are the
> ledger's own, for the ledger's reason: a recapture must not blank the rows.
>
> ⛔ **A `Pooled` ROW NEVER NAMES A COUNTERPARTY — AN INVARIANT, NOT AN OMISSION.** The balancer moves
> each commodity toward one per-capita share across the whole component, so a receiver is paid out
> of a pot every surplus member put into: there is no "who gave it" to name, and naming one would
> invent a pairing the balancer never made. Pinned by
> `supply_network::pooled_material_crossings_are_booked_per_rating_and_never_name_a_counterparty`.
>
> **Materials pool per rating, and are booked per rating.** The pooling loop's material branch books
> each member's signed delta per `(material, rating)` as its own row — a send at the sender's own
> batch reading, an arrival at the senders' blended one — never summed across ratings or materials.
>
> **`party` is the carrying party's `BandId`** — the id that party's own cohort row publishes while it
> is on the map, and the key a client groups one shipment's goods under. Two parties from one band
> landing in one turn are two ids.
>
> **The counterparty carries its faction, fixed at booking**, because a shipment's other end may be a
> foreign band the viewer has no row for, or one that has since died. Its **name** is resolved at
> capture off every live band (`snapshot::population::BandNameLookup`); an unresolvable one publishes
> empty, which a client renders as its `Band #<id>` fallback.
>
> On the wire as `PopulationCohortState.transferCrossings` (`TransferCrossingState`; the direction,
> link and cause codes are documented in `snapshot.fbs`). Food's `commodity` is the store key,
> `"provisions"`. Serialized with the allocation and the cohort, so a save round-trips
> (`SAVE_FORMAT_VERSION` 12).

> #### A band's own pooling links, and the span its network formed at
>
> `balance_supply_networks` reads each link **once** off the tiles between its camps (`trace_path`):
> the friction its roads buy, which the component's friction still takes the best of, and the
> **rung holding the run** — `routes::path_lesson_rung`, the weakest tile and `None` where any tile has
> no kept road, the same reading a connection's lesson takes. Every link is recorded from **both**
> ends on `SupplyNetworkMembership` (`pooling_links_of`), so each band publishes its own direct links
> — a chain is not a clique — as `PopulationCohortState.poolingLinks` (`{bandId, distanceTiles,
> rungId}`, `rungId` the `LadderRungState.rungKey`, `""` for none). What a rung buys is on the rung
> table and is not repeated per link.
>
> **`supplyNetworkSpanTiles` is the longest link in the band's component** — the same figure at every
> member, `0` in no network (and for a network whose camps share one tile, which `supplyNetworkId`
> tells apart). It is the distance the links actually formed at, free reach and road-held reach
> alike, and deliberately **not** `reach_tiles`. Both live on the per-turn membership resource, so a
> recapture re-reads them. Pinned by `supply_network::pooling_links_are_per_band_and_the_span_is_the_networks_longest_link`
> and, for the rung, `route_traffic::a_pooling_link_names_the_weakest_rung_on_its_run`.

> Pinned by `integration_tests/tests/transfer_food_ledger.rs` against real turns and the real
> exported snapshot, over every producer. **A producer that fires between two captures needs a case
> that fires it between two captures**: the split half of that file survived a real hole because the
> other fixtures split while *building* themselves and then overwrote both larders, which erases the
> move being measured. `the_food_ledger_reconciles_when_a_band_splits_mid_window` splits after the
> first published frame and touches nothing afterwards, and the shared fixture now publishes one
> frame between its split and its forced larders so the counters it clears describe what happened.

> **A raid costs people, not food.** The identity is
> `larder_delta == foodIncome − foodConsumption − foodSpoiled − foodLeftBehind` (+ the transfer pair above;
> `foodSpoiled` is "Food spoils by keeping class" below). There is no raid term: a battle at a camp takes
> lives and never debits the larder, so nothing in a battle turn moves it. Human food is not animal feed
> either: a pen eats grass and hay, so no pen term exists. **The runway** (`turnsOfFood`) drains only by
> `consumption`; see the runway callout above.

> **RETIRED: the band-level `PopulationCohortState.foodIncomeAverage` (= Σ `realized`).** The client
> sums the Food line's income half **itself**, from the per-source `realizedYield` of the breakdown
> rows it renders, so the headline equals the Gathered + Hunted rows it sits above **by construction**
> rather than being a second, independently-computed total that could drift from them. That made a
> band-level duplicate redundant, and it was read by nobody, so it is off the wire. **Do not re-add
> it**: if a band-level steady income is ever wanted again, sum the rows.
> The Σ `realized` value still exists as a *local* in `snapshot::population`, because
> `larder_runway_turns` needs a steady income term; it is simply not exported.

**WHEN the food lands — `arrivals` / `arrivalSchedule`.** The discrete twin of `realized`, from the
**same** forward simulation run **WITH** the kill-credit bank (`fauna::project_arrivals_hunt` /
`forage::project_arrivals_forage`) — because the two answer opposite halves of one question: the bank
decides *when* a whole animal lands and never *how much* lands over the window, so `realized` drops it
to get the smooth average and this keeps it to get the timing. `SourceYield.arrivals[i]` is the food
delivered `i + 1` turns from now, `labor_config.arrivals_horizon_turns` (**20**) entries long, `0.0` on
a turn nothing lands. A big-game Sustain hunt reads genuinely lumpy (zeros between hauls); a forage
patch — or fast game whose MSY clears a body every turn — is positive in **every** slot, a *continuous*
source the client renders as a solid run, with no special case in the projection. Their totals agree by
construction: `Σ arrivals ≈ realized × horizon`, to within the partial body still banked at the end.
- **It starts from the herd's REAL `hunt_credit`, never zero**, and it is projected from the source's
  **POST-take** state — so slot 0 is genuinely the *next* delivery, not the one this turn already paid.
  Both are load-bearing and both are pinned: zeroing the bank, or projecting pre-take, shifts the
  **first** arrival — the one the player cares most about — and
  `labor_allocation::the_arrival_schedule_matches_a_real_driven_hunt` fails on the exact turn index.
- **Pinned to real behaviour, not to another forecast** (the ~34-vs-~6-turn lesson): that test reads
  the schedule published on turn 0, then drives the **real** systems forward `horizon` turns and
  asserts the sim delivered on exactly the named turns in exactly the named amounts.
- Reuses the shared take helpers verbatim (`regrow_biomass`, `hunt_escapement_ceiling`,
  `quantise_animal_take`, `pen_yield_biomass`, `HuntYield::apply`,
  `forage_take`, `herd_ecology`/`herd_capacity`) — **no second copy of the take math** — and simulates
  on a clone, never the live source. Unlike the `realized` projection it does **not** break on a
  zero take: there a zero means *spent* and would dilute an average; here it is a **wait** turn, which
  is the entire mechanic. Only the extinction floor ends a hunt schedule early.
- **`arrivals_horizon_turns` is its OWN lever** (`labor_config.json`, default **20**, validated `> 0`),
  deliberately separate from `yield_average_horizon_turns` (40): this is a *display span* the client
  charts turn-by-turn, that one is a *smoothing window*.
- On the wire: `LaborAssignment.arrivalSchedule:[float]` (append-only, after `realizedYield`), on both
  `WorldSnapshot` and `WorldDelta`. A flat `[float]` rather than a vector of `{turn, amount}` tables is
  deliberate — **the index IS the turn offset**, so it needs no per-entry table and stays compact. An
  **empty** vector means *not projected* (Scout/Warrior, or an unresolved `SourceYield::ZERO`), which the
  client must read as "no data", never as famine. **Client follow-up:** nothing renders it yet; the
  merged per-band larder projection is the client's to compose from these plus consumption — the sim
  owns the model (when + how much), walking the larder is presentation.

**The understaffing mirror — `wastedYield`** (slice 7, appended to `LaborAssignment`). `workersNeeded`
only ever answered *"are there too many workers here?"*; nothing answered *"too few?"*. `SourceYield.wasted`
= `production − actual` — what the source **offered that the crew could not collect**, where *production*
is what it hands over this turn (the policy ceiling on a wild/tended source, the managed rate on a
Field/pen) and *collection* is `workers × per-worker throughput`. The pair now answers both halves:
`workers > workersNeeded` ⇒ drop some, `wastedYield > 0` ⇒ add some. On a **Field or a pen** it is
genuinely food left standing (the crop rots / the meat stays on the hoof); on the **drawn-down rungs** it
simply stays in the stock and regrows. **Client follow-up:** nothing renders it yet.

All of the above is **post-hoc** (it reports what a committed turn produced). Its **pre-commit** twin —
the per-source `perWorkerYield` + policy ceilings the client uses to show an expected yield and cap the
worker stepper *before* the player commits — is the "Pre-commit Yield Forecast" section below, which
shares the take path's yield helpers so forecast == actual.

This is the general mechanism the arc scales: raise reach/throughput for settlements/cities. The
cross-faction half is no longer a "trade policy on the supply network" — that framing died with the
`TradeLink` slice it assumed. `docs/plan_contact_and_logistics.md` §Q4 **re-founded this network on
the primitive**: proximity produces a *connection*, a logistics link is a *rider* on one, and over a
short distance it is cheap enough to hold itself — so two bands standing near each other behave
exactly as they did before, by construction (the pre-refactor numbers are pinned as literals). The
cross-faction half is a **shipment or a priced exchange**, because what a rider *does* over a link is
its own policy and free equalization is a same-faction one. What holds a link open *beyond*
`reach_tiles` is a **route** (`routes::path_reach_tiles`, read by `supply::link_holds`), and that
state belongs to the route ladder — there is deliberately no `LogisticsLink` component or resource. See "The link is a rider on a CONNECTION" above. A storage pit is deliberately NOT a node here ("A storage pit is its band's second
larder"): with population as the balancing weight a peopleless node's fair share is zero. The
connected-components pass does not define a settlement: a settlement is a tribe or a lone band ("Settlements: derived clusters" below).

### Books — writing caps how much a people can keep track of (#712)

Design: `docs/plan_civilization_steps.md` → "Writing". Engine: `core_sim/src/writing.rs` (`FactionBooks`,
`BooksReading`, `credit_writing_practice`), the opening in `supply::open_books`, the granary deposit
loss in `fixed_store.rs`. Config: `supply_network_config.json` → `management`: `books_room` (**3**),
`books_room_with_writing` (**9**, a value not a bonus), `miscount_share` (**0.25**), `books_from_rung`
(**`food_stores:granary`**, a ladder rung id checked at boot by `validate_against_ladder`).

- **On the books**: each fixed store of the faction whose held rung is at or above `books_from_rung`
  (a pit is not), plus every pooling link of a supply network that shipped a nonzero amount of any
  commodity this turn. The count is per network, not per link: the balancer pays receivers from a
  shared pot, so which link carried the goods is not known, and a link whose two camps traded
  nothing still counts when its network shipped.
  A work party's haul is not on the books. `FactionBooks` is rebuilt each turn but is checkpoint state (`SimState::books`): the snapshot publishes it and a save load publishes its first frame with no turn in between, so filed as derived a world over its books loaded reading all zeros. `readings` and `on_books` ride; the within-turn `touched` scratch restores empty (cleared by `begin_turn`, read only by `credit_writing_practice` after the deposits). Guard: `tests/books_restore.rs`.
- **Miscount**: `kept = granaries + routes`; `miscount_fraction = miscount_share × max(0, kept − room) / kept`,
  room 3, or 9 once the people knows `writing`. Food only: the sender loses the fraction on a pooled
  shipment, a granary deposit stores the rest (`last_food_miscounted`). Pit deposits never lose.
- **The lesson**: `writing` (standalone, branch `records`, area `lore`, discovery id 2027) is practised
  once per people per turn by traffic through the books, faster while over room. The Telling's
  `written` medium gates on it (`telling.md`).
- **Wire**: `PopulationCohortState.foodMiscounted` (own bands only); `SedentarizationState.booksKept`,
  `booksRoom`, `booksGranaries`, `booksRoutes`, `booksMiscountShare`.

### Sedentarization
The emergent per-faction "pressure to root in place" — the first slice of the pastoral→
settlement chain, and the consumer of Phase E's domestication seam.

`sedentarization_tick` (`sedentarization.rs`, `TurnStage::Population` after
`advance_labor_allocation`) computes a per-faction 0–100 **`SedentarizationScore`** each turn as
a config-weighted blend of normalized inputs, then **EMA-smooths** it (`smoothing`):
- **domestication** = `(HerdRegistry::domesticated_count(faction) +
  ForageRegistry::cultivated_count(faction)) / references.domesticated_herds` (the Phase E seam +
  the Phase 1a cultivation fold-in — plant + animal domestication share one driver; see "Cultivation"),
- **surplus** = (Σ band `stores` food larders + Σ the faction's storage pits' contents, wherever its
  bands stand) / `references.surplus`,
- **resource density** = `HerdDensityMap::normalized_average()` (map-wide game richness — a v1
  baseline; per-faction-local density is a future refinement),
- **population** = Σ cohort size / `references.population`,
- **belief** = the population-weighted mean over the faction's resident bands of
  `clamp(BeliefRegistry::get(band's standing tile) / references.belief, 0, 1)` — the tile the band
  STANDS on (`current_tile`), never its home. The ancestors are a reason to stay (see `belief.md` →
  "Belief feeds the tether").

Weights (sum `1.0`): domestication `0.35`, surplus `0.30`, population `0.15`, resource density
`0.10`, belief `0.10`; `references.belief` is `20` dead-equivalents. `resource_density` fell from
`0.20` to fund the belief input — it is the map-wide baseline, identical across factions, so it
differentiates them least.

The score **gates nothing and prompts nothing**: it is a readout of accumulated tether. The soft and
hard settle prompts, `SedentarizationStage` and `CommandEventKind::SedentarizationPrompt` are
retired, and so is `SedentarizationState.stage` on the wire. It is exported per-faction in the
snapshot (`SedentarizationState`, mirroring `factionInventory`) and shown as a HUD meter. Tunables
live in `data/sedentarization_config.json` (`sedentarization_config.rs`).

**The score is itemized on the wire.** `sedentarization_tick` computes each input's raw points
once (`100 x weight x norm`, pre-EMA) and builds the raw score as their sum, so the published parts
add up to it by construction. `SedentarizationEntry` keeps all five (`domestication_points`,
`surplus_points`, `land_points` for the resource-density term, `population_points`,
`belief_points`) and `SedentarizationState` publishes them as `domesticationPoints`,
`surplusPoints`, `landPoints`, `populationPoints` and `beliefPoints` (each appended last, default
`0`). On a faction's first reading the smoothed `score` is `(1 - smoothing) x` the sum of the five.
The entry is checkpoint state (`SimState::sedentarization`, `SAVE_FORMAT_VERSION` 43). Pinned by
`belief_culture::the_tethers_input_points_sum_to_the_raw_score_on_the_encoded_snapshot`.

> **Reframed by the Settlement & Population Economy arc** (`docs/plan_settlement_population.md`):
> settlements are *derived* (there is no discrete founding), and `SedentarizationScore` is an
> emergent readout of accumulated *tether* rather than a gate.

### Settlements: derived clusters (#176)

Design: `docs/plan_settlement_population.md` -> "Settlements — derived clusters, never founded".
Engine: `core_sim/src/settlement.rs`, `settlement_stage_config.rs`, `data/settlement_stage_config.json`.

**A settlement is a tribe (`tribe.rs`), or a lone band in none.** Each turn `advance_settlements`
(Population stage, `.after(advance_tribes)`) resolves every settlement's stage with
`resolve_settlement_stage`: the highest row of the ordered ladder whose criteria all hold, so a
settlement that loses one drops back. `StageCriteria` takes four inputs, each optional but `min_size`:

| Criterion | Input (`SettlementStageInputs`) | Reads |
|---|---|---|
| `min_size` | `size` | head-count summed over the settlement's resident bands |
| `min_store_rung` | `store` | the highest `keeping.fixed_stores` rung any member's OWNED store holds, compared by the ladder's `order` on the branch (`LadderConfig::at_or_above`), so the granary satisfies a pit row |
| `min_food` | `food` | members' larders plus the contents of their owned fixed stores |
| `min_belief` | `belief` | `BeliefRegistry` on the first member's `belief_anchor` (a tribe's members share one urn; a lone band reads its own) |

Opening ladder (`settlement_stage_config.json`, every threshold a PLAYTEST DIAL): nomadic 0, camp 50,
village 100, town 300 + a storage pit, city 1000 + a granary + 1500 stored food + 30 belief. The row's
`announce` flag (city) says its first newly-reached turn is told; `pull_from_stage` (`village`) names
the row from which a tribe pulls bands. `resolve_settlement_stage` takes the ladder so the store rung
compares by order, never by name.

**State and readers.** `SettlementStages` (checkpoint state, `SimState::settlement_stages`,
`SAVE_FORMAT_VERSION` 72) holds each band's OWN stage (read over itself) and each tribe's. It is the
edge gate of the event, and what these read: `advance_tribes` reads the tribe stage for the settlement
pull, and the capture publishes both. `advance_leadership` does not read it: it credits a leaderless
band's `credit_stages` from the band's OWN stage resolved inline this turn (a band in a tribe has the
tribe's leader, so the tribe's stage feeds no chief credit), through the same `read_bands` /
`band_stage` functions `advance_settlements` calls, so the two share one definition of a band's
reading. Readers of `SettlementStages` that run before `advance_settlements` see the previous turn's
stages.

**The city row counts the would-be wards** (#865). A tribe whose members as a whole reach the city row
(`settlement_stage_config.json` -> `city_stage`) is re-checked over each **linked group** of its members
(the food-sharing link test, herd-followers left out, a chiefed band required): with no city standing it
reads the highest row below the city row unless a group passes, and the largest passing group founds the
city (`SettlementStages::city_candidates`). A tribe with a city reads the row over the city's wards, and
the stage-reached line is not re-fired while the city stands. Village and town are unchanged.
`leadership.md` -> "A city grows out of a tribe" has the layer.

**The progress toward the next stage is published** (`PopulationCohortState.settlementProgress`, native key `settlement_progress`, a `SettlementProgressState` dict). `advance_settlements` parks a `StageProgress` per settlement in `SettlementStages` (`progress_tribes`, `progress_bands`, checkpoint state, `SAVE_FORMAT_VERSION` 90): the settlement the band wears the stage of (its tribe, else the lone band) read toward the row AFTER its current resolved stage, through the same `inputs_over` the resolution reads (people, store rung by ladder order, food = larders + owned stores, belief at the first member's anchor), so the readout cannot disagree with the stage. It is empty (`stageId == ""`) at the top row, for a tribe with a city standing (a ward reads the city's own `cityShortOf` line), for a foreign band (off the redaction allow-list) and for a party. A `*Need` of 0 means the row does not ask that criterion; `storeNeedRung` is `""` when it asks no store. `peopleLinked` is the people of the largest linked group (`city::linked_groups`, the grouping `city_candidates` uses, ties broken as `city_candidates` breaks them) on the city row and equals `people` on every other row. **On the city row the store, food and belief are read over that same largest linked group** (a city forms only from a linked group that meets the whole row, so a granary or food held by an unlinked member must not read as met), while `people` stays the whole tribe's so the client can say how many are in bands not linked yet; every row below the city row reads all members. `storeMet` follows `LadderConfig::at_or_above`; `storeHaveLabel` names the highest store rung held; `storeBuildFraction` is, while the store is unmet, the best `TileImprovement::build_fraction` among member-owned improvements on the needed rung's branch that are raising a rung. It is parked, not recomputed at capture, because the linked groups need the pair tester (`LinkWorld`) a capture has no access to; it rides the checkpoint so a restored world publishes it before a turn runs, and `finish_scenario` runs `advance_settlements` once more so a scenario's load frame reads the finished world (tribes, held rungs and builds are applied after the build turn's pass).

**Reaching city is the trigger.** The first turn a settlement newly reaches an `announce` stage pushes
a `CommandEventKind::SettlementStageReached` (`settlement_stage_reached`): label "The Reedwater tribe
becomes a city" / "Band 4 becomes a city", detail `stage=<id> tribe=<id>` or `stage=<id> band=<id>`,
filed against the tribe leader's band (else a resident member) or the lone band. Edge-gated on the
stored stage, so it fires once per rising crossing. A tribe with no stored stage (formed this turn) takes as its previous stage the highest stored stage among its member bands, so a stage a band already announced is not announced again for the tribe, and a tribe that resolves above its members' highest does announce. (#865 makes the tribe a city's ruler off this
turn; the Telling's `settlement.city_reached` beat tells the climb in the narrator's voice.)

**The granary is the store branch's third rung** (`food_stores:granary`, order 3, requires
`storage_pit`, verb `store`, unlock `granaries`, build `work_cost` 120, `max_builders` 4, upkeep 1.0
per `source_load` with the pit's meter decay and grace, `partial_credit: on_completion`). Practising
the pit teaches `granaries` (`storage_pit.earns_knowledge`; `lesson_costs.granaries` 80; discovery id
2026 in `start_profile_knowledge_tags.json`). `demographics_config.json`: `keeping.fixed_stores` gains
`food_stores:granary` capacity **2000** (the pit's 400) and `keeping.preservation` gains
`food_stores:granary` dry **240** (the pit's 120); `KeepingConfig::store_spec` picks the highest rung
held, so a granary holder is a store at the higher capacity. All OPENING VALUES.

**The settlement pull** is the tribe closeness input `CloseInputs::settlement`: for a local pair, the
larger of the two bands' tribe stage readings (`SettlementStageConfig::pull_strength`: the stage's
place on the ladder, `index / last index`, and `0` below `pull_from_stage`), weighted by
`leadership_config.json` -> `tribe_weight_settlement` (**2.0**, PLAYTEST DIAL). It only adds to the
rate, so a pair still banks only while one side has a chief (`leadership.md`).

**Wire.** `PopulationCohortState.settlementStage` is the band's own stage (the resolved one, or the
stage its people alone reach before any turn has resolved it); `tribeSettlementStage` (appended last)
is the tribe's, empty in no tribe; `TribeClosenessState.settlement` (appended last) is the new weight
/ contribution. A foreign band's redacted row publishes the stage its **people alone** reach
(`SettlementStageConfig::people_only_index`): from a ridge you see how many there are, never what they
store or bury, so a town or a city is only read from the inside.

### Mobility
The roaming counterpart of the Sedentarization Score: a per-faction 0-100 readout of how roaming a
people is. `mobility_tick` (`mobility.rs`, `TurnStage::Population`, after `advance_culture_splits`
and so after `advance_band_movement`; unordered against `sedentarization_tick`) computes a **`MobilityScore`** each turn from two normalized inputs, then
**EMA-smooths** it exactly as sedentarization does (`smoothing` weighs the previous score; a
faction's first reading starts from zero). There are no stages, thresholds or prompts.

- **skills** = the mean over `roaming_skills::ROAMING_SKILLS` (herd lore, travois, drives) of
  `clamp(ledger progress / ladder.knowledge.completion_threshold, 0, 1)` for the faction. Partial
  progress counts; progress past the bar is capped at known.
- **distance** = the population-weighted mean over the faction's resident bands of
  `clamp(hexes stepped this turn / references.hexes_per_turn, 0, 1)`. A band that did not step while
  following a herd counts as 0. The hexes are every one a resident band steps in
  `advance_band_movement` while following a herd (`LaborAllocation::followed_herd`), whatever the
  herd's roam state. Herd lore is stricter: the same step teaches it only when the herd is on a
  `Migrate` leg (`roaming_skills::walks_beside_a_migration`). Distance is not gated that way
  because a herd loiters 12-22 turns at each ground and the band still walks after it. They are recorded per `BandId` in `HerdFollowSteps`, which `mobility_tick` drains, so it is
  empty at the end of every turn (derived, not checkpointed).

`raw = 100 x (weights.skills x skills_norm + weights.distance x distance_norm)`; the two raw point
components (`skills_points`, `distance_points`, pre-EMA) ride beside the score, as `belief_points`
rides sedentarization's.

**Distance is a rate, not a lifetime total.** A people that stops roaming stops earning it and the
EMA lets the score fall - the mirror of sedentarization, which a people loses by moving. The high
`smoothing` (0.95) is for the same reason: migration alternates long loiters with walking legs, and
the score must remember the legs.

**On the wire and in the checkpoint.** `SubsistenceSection.mobility:[MobilityState]` (`faction`,
`score`, `skillsPoints`, `distancePoints`; appended last, whole-vector on snapshot and delta),
**viewer-scoped** like `sedentarization` (the viewer's row only). `MobilityScore` is checkpoint state
(`SimState::mobility`, `SAVE_FORMAT_VERSION` 42).

Pinned by `tests/mobility_score.rs` (each claim beside a control: a band stepping after a followed
herd earns distance whether the herd migrates or loiters, and only the migrating step teaches herd
lore; a band standing in its herd and a band under a plain move order earn none; the published row
against the resource and a rival's absent) and `tests/mobility_override_takes_effect.rs` (a staged `mobility` override reaches
the new world's `MobilityConfigHandle`).

### Civilization Wellbeing (Morale → Discontent → Consequences)
The three-layer spine **factors → morale → discontent → consequences** (Phase 1). Authoritative
design: `docs/plan_civ_wellbeing.md`. Config: `wellbeing_config.rs` / `data/wellbeing_config.json`.
Extension seams are present and empty — future factors/consequences slot in without a rewrite.

- **Layer 1 — factors → morale.** `simulate_population` builds `MoraleContributions` (see morale
  attribution above); morale trends by their signed sum. Adding a factor = a new `MoraleFactor`
  variant + one field. The contributor set doubles as the client's itemized morale breakdown.
- **Layer 2 — discontent state (productivity only).** Each turn the cohort's `discontent_fraction =
  clamp((content_morale − morale) / (content_morale − floor_morale), 0, 1)` (0 at ≥`content_morale`
  0.6, 1 at ≤`floor_morale` 0.1). This drives **productivity only** — migration has its own onset
  (Layer 3b). A `grievance` accumulator (severity × duration) rises by `grievance_gain ×
  discontent_fraction` (× `trapped_multiplier` when *trapped* — below the migration threshold with no
  reachable destination) and decays by `grievance_decay` while content. **Its one consequence is
  independence**: a cut-off group whose people-weighted grievance reaches
  `independence.grievance_threshold` breaks away as its own people (`independence.md`); it rides the
  client wire as `PopulationCohortState.grievance` (like `age_turns`) so the HUD can show brewing unrest.
- **Layer 3a — productivity modifier stack.** `output_multiplier(cohort, cfg) = Π(modifiers)`
  (`systems.rs`). Phase 1 has one entry, `discontent_output_modifier = max(floor_mult, 1 −
  discontent_fraction × discontent_weight)` (floor 0.5, weight 1.0). Applied at **payout** at every
  yield site via a single `output_multiplier` call — forage + hunt take (`advance_labor_allocation`),
  husbandry (`advance_husbandry`, `fauna.rs`). Adding
  an education/tech/government modifier is one line in `output_multiplier`, not per-site edits.
- **Layer 3b — tech-gated migration (own morale onset).** `advance_population_migration`
  (`systems.rs`, `TurnStage::Population`, **after** demographics + this turn's payouts).
  **Decoupled from `discontent_fraction`** — migration has its own morale-scaled onset at
  `migration.morale_threshold` (0.25): each band sheds `total × move_fraction`, where
  `move_fraction = max_rate × clamp((morale_threshold − morale) / morale_threshold, 0, 1)` — 0 at
  morale ≥ 0.25, 7.5% at 0.125, up to `max_rate` (0.15) at rock-bottom (gentle at onset, ramping to
  the cap). The total is split across brackets ∝ `bracket_size × weight` (working = 1.0, dependents
  = `dependent_weight` 0.4), so leavers are mostly workers while the headline fraction stays exact.
  They seek the **highest-morale eligible band within reach**, their own people's first. **Reach
  is `hex_distance − road_bonus <= base_reach`** (4 hex steps), tested by `supply::WalkReach` — the
  one road-aware walk test, shared with the culture morale term (`belief.md`): the road bonus is
  `supply::free_pooling_reach_tiles − supply_network_config.reach_tiles`, the one seam the work
  party's walk (`work-party.md` → "The walk") and band pooling already read, so a road between two
  camps brings them into each other's reach exactly as it shortens a caravan's walk. Roads are the
  sim's only distance-shortener; there is no movement-tech factor. The path is traced only for a pair
  past plain reach and within `base_reach + (max_route_reach_tiles − reach_tiles)`, so a game with no
  roads traces nothing. Eligible = `morale ≥ attractive_morale` (0.5) AND
  `morale > source + min_morale_gap` (0.05). Found → **relocate** (source shrinks, destination
  grows; `last_emigrated`/`last_immigrated` recorded); none reachable → **stay** (grievance accrues
  faster via the trapped bonus). **Another people's band is a destination only when none of the
  source's own qualifies**, and only when it is tied to the source band by a live contact and its
  people keep Open Borders — that is **defection**, and its rules (the knowledge share, the remnant
  that goes over, the party that goes whole) are `factions.md` → "Defection is the unhappy trickle
  with the same-people filter lifted". Population is conserved across the move; a people loses
  population to morale only by losing it to another people. Destinations are chosen from one
  pre-migration snapshot and all moves are computed before any is applied, so relocation is
  order-independent.
- **Snapshot.** `PopulationCohortState` gains `outputMultiplier`, `discontentFraction`, `grievance`,
  `lastEmigrated`/`lastImmigrated`, and the four itemized contributions
  `moraleSettling/Terrain/Climate/Unrest`, plus `moraleCulture` appended at the end of the table
  (surfaced so the client can render the breakdown) with the band's belief anchor and its reach
  region beside it (`hasBeliefAnchor`, `beliefAnchorX/Y`, `beliefReachX/Y`, and the kin relay
  `beliefRelayHops` / `beliefRelayReachX/Y` — `belief.md` → "On the wire and in the checkpoint").
  All
  fixed-point except the two head-counts; all derived per-turn except `grievance` (persisted). The
  birth path's parallel trio `fertilityHunger/Reserve/Trend` rides beside them — see "Fertility is
  stock **and** flow" for why its neutral point is 1.0 and its sentinel is a zero reserve.

### Capability Flags
`CapabilityFlags` bitflags: `AlwaysOn`, `Construction`, `IndustryT1/T2`, `Power`, `NavalOps`, `AirOps`, `EspionageT2`, `Megaprojects`. Systems are inert until corresponding flag is set.

### Victory Engine
`VictoryState` with per-mode progress meters. Modes: Hegemony, Ascension, Economic, Diplomatic, Stewardship, Survival. `victory_tick` runs after end-of-turn accounting.

#### Victory is evaluated PER FACTION

`VictoryState.modes` is a `BTreeMap<FactionId, Vec<VictoryModeState>>`, and `victory_tick` walks the
`FactionRegistry` scoring each people against **its own** metrics. Before that it was a single list
scored from the world's totals with the winner hard-coded `FactionId(0)`, which on a map with rivals
meant three wrong answers at once: their people counted toward your hegemony, their misery dragged
your morale score, and whoever actually crossed the line the win was recorded as the player's.

**The walk order is load-bearing and is therefore stated rather than inherited.** Factions in
**registry id order**, modes in **config order**, first achiever takes the win — so two peoples
crossing on the same tick break to the **lower id**, and a replay of one world always names one
winner. `FactionRegistry::factions()` is id-ordered by construction; the loop says so.

##### Which inputs are scoped, and which are honestly world-level

| Term | Scope | Why |
|---|---|---|
| population, morale | **faction** | `SimulationMetrics.population_by_faction`, accumulated in the **same cohort pass** as the world totals (`collect_metrics`), so the two can never describe different sets of bands |
| great discoveries | **faction** | `great_discoveries_by_faction`, counted off the same ledger `great_discoveries_total` counts — a rival's breakthrough is not your ascension. Its own field rather than one on `FactionMetrics`, because it has its own owner: `export_great_discovery_metrics` is the only system that can see the ledger, and it runs a stage *before* `collect_metrics` rebuilds the cohort map |
| grid stress, surplus margin | **world** | `PowerGridState` is one grid for the map and carries no faction; there is no per-faction figure to scope to |
| the crisis gauges (`GridStressPct`, `R0`) | **world** | a crisis is an event on the map, and `ActiveCrisisLedger` is not keyed by faction |
| the turn number | **world** | it is the clock |

⛔ **A world-level input is still measured PER FACTION.** Two peoples can live through the same
plague, and the achiever is whoever meets the bar while doing so. What changed is never an input's
scope — only whose threshold it is scored against.

##### Consequence to expect: a multi-faction game is harder to win at the same threshold

Thresholds now measure **one** people where they used to measure the combined map, so on a
two-faction world every score is roughly halved against an unchanged bar. **That is the correct
reading, not a regression** — "control a dominant share of population" was never a claim about
everybody's population added together — but it means `victory_config.json`'s thresholds were
calibrated against the old, larger number. Retune there if wins arrive too late; do not read it as a
tuning bug.

The world figures (`population_total`, `population_morale_avg`, `great_discoveries_total`) **stay
where they are**: several readers legitimately want *"how many people are alive on this map"*, and a
world metric read by the sim is not a client disclosure. What changed is which of the two victory
reads. The published `victory.modes[]` are the **viewer's** rows and `victory.winner` stays public —
see `.claude/rules/core_sim/factions.md` → "Which frame sections are viewer-scoped".

---

