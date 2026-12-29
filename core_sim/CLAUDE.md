# core_sim - Simulation Engine

<!-- HUB BANNER — source of truth: scripts/hub_banner_core_sim.md, emitted into
     core_sim/CLAUDE.md right after the H1 by scripts/split_claude_md.sh.
     Edit the source file; an edit made only in the hub is reverted by the next
     re-run. Verify the two agree with: scripts/split_claude_md.sh --check -->

> ## ⛔ THIS IS A HUB FILE — rationale does NOT go here
>
> Before adding a paragraph, section, callout, or config row **anywhere in this file**, ask:
> **is this true of *all* `core_sim` work?**
>
> - **No** — it explains one arc's system, one config's keys, one bug's mechanism, one as-built
>   note → it belongs in the **rule file that owns the arc** (`.claude/rules/core_sim/*.md`, routing
>   table below). That is also what keeps two concurrent worktrees off the same file.
> - **Yes** — a build command, an environment override, a boot-config row, a genuinely
>   subsystem-wide invariant, or a **new row in the routing table** → here.
>
> This file loads into **every session in this repo**; a rule file loads only when you touch the
> code it describes, so a hub paragraph is paid for by every session forever. **If the owning
> rule's `paths:` already cover the code you changed, a hub copy is pure duplication** — the reader
> who could break the invariant loads the rule anyway. Root `CLAUDE.md` → "The hub files are not
> where rationale goes" has the long form.

Bevy-based ECS headless simulation that resolves turns via `run_turn`. Systems execute in `TurnStage` order (`src/lib.rs`): Influence → Logistics → Knowledge → GreatDiscovery → Population → Visibility → Crisis → Telling → Finalize → Victory → Snapshot.

<!-- HUB ROUTING BLURB — source of truth: scripts/hub_blurb_core_sim.md, appended into
     core_sim/CLAUDE.md by scripts/split_claude_md.sh. Edit the source file; an
     edit made only in the hub is reverted by the next re-run.
     Verify the two agree with: scripts/split_claude_md.sh --check -->

## Where the rest of this document lives

This file is the **hub**: build commands, global config layout, the shared
food-module vocabulary, and the turn loop — the things true of *all* `core_sim`
work. The per-arc engineering rationale lives in `.claude/rules/core_sim/`,
scoped with `paths:` frontmatter so a file loads only when you touch the code it
describes.

**The heavy config rows went with them.** A per-config-file description belongs
with the arc that owns that config, so the big ones — `fauna_config.json`,
`flora_config.json`, `labor_config.json`, `intensification_ladder.json`,
`expedition_config.json`, `combat_config.json`, the beat and campaign configs —
now ride in their rule file's `## Config files` table. What stays below is the
global/boot set (`simulation_config.json`, `turn_pipeline_config.json`,
`start_profiles.json`, the ECS-subsystem configs) plus hot reload and the
environment overrides. A new config's row goes in its arc's rule, not here.

| Rule file | Covers | Loads when you touch |
|---|---|---|
| `worldgen.md` | Pipeline stages, elevation authority, rivers & drainage, fluvial erosion, rain shadow, temperature/climate authority, map presets | `mapgen.rs`, `hydrology.rs`, `climate.rs`, `heightfield.rs`, `map_presets.json` |
| `fauna.md` | Wild game, ecology & depensation, herd movement, hunting policy | `fauna*.rs`, `tests/fauna_*.rs` |
| `husbandry.md` | The husbandry yield ladder, the `Tame` verb, Corral | `fauna.rs`, `tests/fauna_husbandry.rs` |
| `intensification.md` | The 3-rung ladder engine, the knowledge pattern, behavior primitives | `intensification.rs`, `intensification_ladder.json` |
| `flora.md` | Depletable forage, the flora roster, per-tile realization, fodder, cash crops | `flora_config.rs`, `forage.rs`, `tests/flora_*.rs` |
| `cultivation.md` | Cultivation, the `Sow` verb, the Field | `forage.rs`, `tests/forage_*.rs` |
| `graze.md` | The pasture layer, the two food webs, ecological carrying capacity, the pen economy | `graze.rs`, `tests/grazing_*.rs` |
| `combat.md` | Combat & casualties, predation | `combat/`, `tests/predators.rs` |
| `battles.md` | The brawl at one camp — a battle wraps `combat::resolve_fight`, groups and the Warrior card's settings, `is_fighting_group` as the seam, the `battle` config block, the order of battle (units, orders, requested, the `unit_*` commands and the army wire) | `battle/`, `army/`, `army_config.rs`, `movement.rs`, `tests/battle*.rs`, `tests/order_of_battle.rs` |
| `equipment.md` | The minimal TOE — the spear / sled / basket kits, the two-tier rule, the durability cliff, the named-kit roster a party is sent out with | `equipment_config.rs`, `creatures_config.rs`, `data/equipment.json`, `tests/kit_selection.rs` |
| `crafting.md` | Materials and the bench — the characteristic vector, the band merge rule, the batch store, the yield edges, recipes and grades, the crafts as knowledge, bench tools, and the crafting wire (batches, the bench, the reasoned craft offers, equipment life) | `materials_config.rs`, `recipes_config.rs`, `crafting.rs`, `systems/crafting.rs`, `snapshot/crafting.rs`, `data/{materials,recipes}.json`, `tests/{materials,crafting,crafting_wire}.rs` |
| `yield-forecast.md` | Pre-commit per-source yield forecast, assign-time seeding | `labor_config.rs`, `snapshot/`, `orders.rs` |
| `telling.md` | The narrative beat engine, `when` grammar, stance, fork tier, memory threads | `telling/`, `tests/telling*.rs` |
| `expeditions.md` | Wondrous sites, scouting expeditions, detached parties & shipments | `sites.rs`, `expedition_config.rs` |
| `fission.md` | Band fission — a band splits in two where it stands, the worker share, the two floors | `systems/fission.rs`, `tests/band_fission.rs` |
| `independence.md` | Independence — a people's heart is its largest tie-joined group of bands; a cut-off, aggrieved group breaks away as one new AI people, the roster grows at runtime through one function, the lost-touch edge, the heart fields on the wire | `systems/independence.rs`, `tests/band_independence.rs`, `wellbeing_config.rs` |
| `starting-loadout.md` | The outfitting window — one per BAND, the grant/take supplies, freshest-first take_units, the onward-take refusal | `starting_loadout.rs`, `systems/fission.rs`, `tests/{starting_loadout,split_loadout}.rs` |
| `band-carry.md` | ONE carry system for every reason goods move — `workers × per_worker_carry` in one load currency; it caps the TRANSFER never the storage; a split's proportional default (kits, then food, then materials); detached parties count on the outfit card and take their kit from the band; a move past the ferry reach leaves behind what the band cannot carry | `carry.rs`, `expedition_config.rs`, `starting_loadout.rs`, `systems/fission.rs`, `bin/server.rs` |
| `band-names.md` | A band's name and a faction's name are identity, not a row number — the per-faction band permutation and the one-per-world faction permutation (one shared shuffle), the four founding sites (mint at two, inherit at two), faction names minted by worldgen and carried by the save, the wire fields | `band_names.rs`, `faction_names.rs`, `components.rs`, `data/{band,faction}_names.json`, the founding sites `systems/worldgen.rs`, `systems/fission.rs`, `bin/server.rs`, `tests/band_names.rs` |
| `leadership.md` | One pool of leaders and the band and tribe posts they hold — per-source points banked from a finished Cultivate, Farm, Tame, Corral, store or monument, a commanded band split (both bands), hexes walked following a herd and each settlement stage reached, a price that rises with each leader earned, the acting and settled tribe leader, `assign_leader`, the five kinds and the work that earns each, a bank per kind, what a leader gives a band, tribe or city, Military leaders earned by fighting, unit posts, death in battle and what a leader gives, the kind fixed by the sign of the band's own hierarchical/egalitarian axis (chief or elders' council), the named person from a salted permutation, the save, wire and Telling hooks | `leadership*.rs`, `leaders.rs`, `leader_names.rs`, `data/{leadership_config,leader_names}.json`, `leader_help.rs`, `leader_work.rs`, `command_config.rs`, `tests/{leadership,leaders,military_leaders}.rs` |
| `connections.md` | Contact and the connection primitive — range is the observing band's sight, the three clocks, the keystone (a connection grants `Discovered`, never `Seen`); the knowledge rider (a people learns what a tied people knows, max over channels); a large group is seen from further away (a per-target sight bonus) and `detection_modifier` is the terrain sight term | `connections*.rs`, `knowledge_contact*.rs`, `snapshot/connections.rs`, `visibility_systems.rs`, `visibility_config.rs`, `data/start_profile_knowledge_tags.json`, `tests/{connections,knowledge_contact,large_group_detection}.rs` |
| `diplomacy.md` | Early diplomacy — a shipment not covered by a standing answer becomes a pending DEALING addressed to the receiver's people and answered by command (silence refuses), the "accept gifts from my own people" standing answer, the answer verb's fail-closed checks, the return riding the party home, the four exchange stages (a scout's pack for strangers, haggling over a STANDING LINK — a kept road on every tile, `routes::standing_link`); **goodwill** — one people's opinion of another, stored as fading per-source components whose sum is the total, a gift's worth judged against what the receiver holds, and what another people thinks of you arriving only as carried news; **treaties** — road rights (a foreigner reads a built road at a share, `routes::road_reach_for`), hospitality through one `admits()`, agreed-trade bundles settled on arrival, proposed by envoy or along a standing link, and ending one is a breach; the viewer-scoped dealings, goodwill and treaty wire | `dealings.rs`, `goodwill.rs`, `treaties.rs`, `diplomacy_config.rs`, `data/diplomacy_config.json`, `snapshot/{dealings,goodwill,treaties}.rs`, `tests/{dealings,goodwill,stages,treaties}.rs` |
| `warn-off.md` | Warn off a source (#844) — the three books (refused demands, leave promises, pay-to-stay contracts) and `works_source`, hostility and who attacked, cooling, the demand / stay-offer / peace dealings and their answers, how a player order breaks a promise, the one `source_holders` seam that keeps automatic paths off a promised source, soldiers sent at a source (scatter, hold, raze, take), the viewer-scoped warn-off wire | `warn_off.rs`, `warn_dealings.rs`, `warn_soldiers.rs`, `hostility.rs`, `source_holders.rs`, `snapshot/warn_off.rs`, `tests/warn_off_*.rs` |
| `belief.md` | Belief on a tile — a per-PLACE stock that never decays, the one `add` seam every source writes through, deaths credited where the band STANDS (not its home), which casualties count | `belief*.rs`, `data/belief_config.json`, `systems/population.rs`, `systems/labor.rs`, `tests/belief.rs` |
| `campaign.md` | Start flow, population & demographics, supply network, sedentarization, wellbeing, victory | `supply.rs`, `demographics_config.rs`, `sedentarization*.rs`, `mobility*.rs` |
| `logistics.md` | Goods move by delivery, not pooling — the forecast/short/urgency/giveable figures, the one `band_goods` function the pass and the stores rows share, the pass order, `Delivered` crossings, goals, the four `supply_*`/`band_goal` verbs, the AI `Supply` duty | `logistics*.rs`, `data/logistics_config.json`, `sim_ai/src/specialists/supply.rs` |
| `factions.md` | Who plays the world — the roster as **one human plus the N AI factions the new game asked for**, the map-derived ceiling and default (and the query the client learns them through), positional faction ids, human/AI control, the four command-authorization gates (a QUESTION is seat-gated too), **seats** (a connection claims the faction it drives, and the turn waits for the occupied ones), per-faction placement and its separation lever, the per-faction `StartLocation`, one opening-loadout window per faction, **defection** (the unhappy trickle across peoples, the remnant that goes over, the party that goes whole, Hospitality), **which frame sections are viewer-scoped and which are world-visible** (the three-tier band filter, why a derived aggregate is faction-keyed data, the three exemptions, why fog is not a disclosure switch), the save-wins-over-config rule, and the single-faction assumptions still live | `orders.rs`, `seats.rs`, `start_profile.rs`, `data/start_profiles.json`, `data/simulation_config.json`, `metrics.rs`, `victory.rs`, `bin/server.rs`, `systems/mod.rs`, `systems/worldgen.rs`, `systems/population.rs`, `starting_loadout.rs`, `snapshot/`, `great_discovery.rs`, `knowledge_ledger.rs` |
| `routes.md` | Roads as the ladder's third branch — a road is a TILE improvement with one keeper, traffic wears the free floor in and `grade`/`pave` build above it, distance is a cost, and what a rung buys | `routes.rs`, `intensification_ladder.json`, `supply.rs`, `tests/route_traffic.rs` |
| `travel.md` | Travel time and the one path search: what a hex costs, closed hexes, roads and river crossings, a people's known ground, the turn's walk and its leftover, the derived ground cache, and how bands, parties and armies move on it | `travel/`, `movement.rs`, `tests/movers.rs`, `movement_config.rs`, `data/movement_config.json`, `tests/travel_*.rs`, `tests/movement_override_takes_effect.rs` |
| `extraction.md` | Wood and stone get a producer — a deposit is a stock with a capacity and a regrowth rate and rock's rate is zero, the forestry/extraction branches, the take that pays a material and no food | `extraction.rs`, `extraction_config.rs`, `data/extraction.json`, `tests/extraction.rs` |
| `work-party.md` | The work party — hunt, forage and extraction are one model: a far row posts a party instead of lapsing, distance is paid in WALKING (a caravan: one worker walks each full pack home and back; the pack is the haul carry, a material pack being carry ÷ the material's weight), the walk is measured from the apron and a road shortens it, the take flows HOME always, the home band feeds its party through ordinary consumption so the whole take walks home, and one forecast function serves the turn, the seed and the query | `work_party.rs`, `systems/labor.rs`, `supply.rs`, `labor_config.rs`, `forecast_query.rs`, `tests/labor_allocation.rs`, `tests/work_party_caravan.rs`, `systems/expeditions.rs`, `tests/migration_mode.rs` |
| `ecs-systems.md` | Power, crisis, culture, knowledge & espionage, great discovery, fog of war, knowledge diffusion | `power.rs`, `crisis.rs`, `culture.rs`, `visibility*.rs` |
| `turn-profiling.md` | Where a turn's time goes (the sim is ~5%, publishing is ~94%), the `turn.profile` event, which snapshot encodes are load-bearing | `turn_profile.rs`, `snapshot/capture.rs`, `network.rs`, `sim_schema/world.rs` |
| `schedule-parallelism.md` | How systems are ordered (declare edges, don't chain), the ambiguity gate, which stages are serial by data, what the multi-threaded executor costs | `lib.rs`, `Cargo.toml`, `tests/schedule_parallelism.rs` |
| `checkpoints.md` | Why rollback restores `SimState` and not `WorldSnapshot`, the three construction rules (no `Entity`, no config, pure capture), when "derived" is unsafe, how omission is made to fail a test | `sim_state.rs`, `snapshot/capture.rs`, `tests/sim_state_coverage.rs`, `integration_tests/tests/replay_determinism.rs` |
| `save-game.md` | The save blob (magic + header + gzipped payload), the four wire verbs, slot files and header-only listing, what a load owes beyond restoring the world, the config-drift warning, the autosave cadence | `save.rs`, `save_store.rs`, `config_fingerprint.rs`, `server.rs`, `command.proto` |
| `scenarios.md` | The scenario loader — the two passes and collect-every-refusal, the candidate world built beside the live one, the turn-1 apply order through the game's own spawn and outfitting window, the command seam replayed verbs return their refusal through, `load_scenario` (not replayable, re-bases after setup) | `scenario/`, `command_seam.rs`, `core_sim/scenarios/`, `tests/scenario_loader.rs`, `run_stack.sh` |
| `ports.md` | Port-block allocation, the handshake file, client discovery precedence (**spans both halves**) | `port_alloc.rs`, `server.rs`, `ServerPortsFile.gd`, `run_stack.sh` |
| `launcher.md` | The packaged game's supervisor — one process per locally-hosted seat (the host's human included, and no in-process fast path for it), the seat supervisor that starts one `sim_ai` per rival the server's `seats.roster` event names and reaps the departed, the human's client as the session window, the readiness gate, and every child reaped by the `Drop` guard plus the Windows job object | `launcher/src/main.rs`, `launcher/Cargo.toml` |
| `ai-driver.md` | The AI player process — the claim · greet · hold · reconnect · resync wire sequence and the constants it restates, `SeatView` and the chain-break resync, the turn loop's always-`ready` rule and decide budget, the scripted brain's line format and substitutions, the `seats.roster` launcher contract, the three instruments (`scoreboard.jsonl`, `decisions.jsonl`, `observations.jsonl`) and the `sim_ai bench` harness — its measures, `--compare`/`--check`, and the all-Pass baseline ratchet — the run viewer page, the server's run record (`SIM_RECORD_DIR`) and `sim_ai import-record`, and the real-sockets scenario, bench and record tests | `sim_ai/**`, `record.rs`, `tests/ai_seat_scenario.rs`, `tests/ai_bench.rs`, `tests/ai_record_import.rs`, `tests/common/ai_process.rs`, `tests/common/seat_harness.rs` |
| `ai-coverage.md` | When a PR adds a command verb or snapshot data: the `AI:` line CI asks for in the PR body, what to weigh (an engine default to switch on, the owning specialist, an LLM choice), and the audit of player verbs the AI does not send | `sim_runtime/src/command_text.rs`, `sim_runtime/src/commands.rs`, `sim_schema/schemas/*.fbs`, `scripts/check_ai_coverage.sh` |
| `world-handoff.md` | Which world a snapshot frame belongs to: no frame replay on connect, the reveal gate, retry-until-answered, per-world client caches (**spans both halves**) | `network.rs`, `Main.gd`, `GameLaunch.gd` |
| `snapshot-socket.md` | Staying alive when a client stops reading: accept split from broadcast, the write timeout and why a timed-out client must be dropped, the bounded frame queue | `network.rs`, `tests/snapshot_socket.rs` |
| `event-feed.md` | The `CommandEventLog` turn window, the event sequence, the append-only `diff_appended` delta, the demographic flow accumulator | `resources.rs`, `systems/population.rs`, `snapshot/mod.rs`, `decode_fixture.rs` |
| `config-loading.md` | The strict boot-loader rule (absent default = builtin, present-but-broken = panic), the `config_load.rs` seam, why hot reload is the opposite | `config_load.rs`, `*_config.rs`, `resources.rs`, `server.rs` |
| `borders.md` | Control, how firmly a people holds each hex — the five-term formula (presence, reach, use, force, watch; each a max over its sources), where each input is read, why the map is derived and unsaved, the `control` config levers | `control.rs`, `control_config.rs`, `data/control_config.json`, `tests/control.rs` |

**Cross-reference convention.** A quoted phrase like `see "The knowledge pattern"`
names a *section heading*, not a file. Resolve it with
`grep -rn '^#* The knowledge pattern' .claude/rules/core_sim/`. Directional words
("below"/"above") are only reliable *within* one file.

**Adding to these docs.** Per-arc rationale goes in the rule file that owns the
arc; a new arc gets a **row above**, not a section here. See the hub banner at
the top of this file for the test.

## Configuration Files

| File | Purpose |
|------|---------|
| `src/data/simulation_config.json` | Grid size, environmental tuning, power/corruption multipliers, TCP bind addresses (see `SIM_PORT_BASE` under Environment Overrides for per-checkout port shifting) |
| `src/data/map_presets.json` | World generation tuning parameters |
| `src/data/start_profiles.json` | Campaign initialization (units, inventory, knowledge tags) |
| `src/data/victory_config.json` | Victory mode thresholds and `continue_after_win` flag |
| `src/data/turn_pipeline_config.json` | Per-phase clamps for population and power |
| `src/data/knowledge_ledger_config.json` | Leak timers, suspicion decay, countermeasure scaling |
| `src/data/espionage_agents.json` | Agent archetypes and generator templates |
| `src/data/espionage_missions.json` | Mission templates with success/fidelity bands |
| `src/data/espionage_config.json` | Security posture penalties, probe resolution tuning |
| `src/data/crisis_archetypes.json` | Plague, Replicator, AI Sovereign definitions |
| `src/data/crisis_modifiers.json` | Shared modifier definitions with decay models |
| `src/data/crisis_telemetry_config.json` | Gauge thresholds, EMA alpha, trend windows |
| `src/data/great_discovery_definitions.json` | First-wave constellation catalog |
| `src/data/culture_corruption_config.json` | Culture propagation, divergence thresholds, corruption penalties |
| `src/data/influencer_config.json` | Roster caps, decay factors, scope thresholds |
| `src/data/snapshot_overlays_config.json` | Overlay normalization weights |
| `src/data/visibility_config.json` | Fog of War sight ranges, decay, terrain modifiers |
Hot reload: `reload_config [path]` or `reload_config turn|overlay|crisis_archetypes|crisis_modifiers|visibility [path]`

### Environment Overrides

| Var | Effect |
|-----|--------|
| `SIM_CONFIG_PATH` | Load an alternate `simulation_config.json` instead of the baked-in default. |
| `SIM_PORT_BASE` | Shift the server's TCP listen ports to a fresh block so multiple checkouts/worktrees don't collide (`command=base+1`, `snapshot_flat=base+2`, `log=base+3`; **`base+0` is reserved and never bound** — it carried the bincode snapshot socket retired in #388, and the block was left in place so the other three keep their numbers; `base=41000` is the historical block). `scripts/run_stack.sh` derives a per-checkout base automatically and forwards the matching `STREAM_PORT`/`COMMAND_PORT`/`LOG_PORT` to the Godot client; `cargo xtask command …` still defaults to `127.0.0.1:41001`, so pass `--port <base+1>` when targeting a shifted server. **Setting this var also makes the base *explicit*, which disables the auto-bump.** |
| `SIM_PORTS_FILE` | Full path (not a directory) of the ports handshake file, overriding the per-user default. Used by tests and by any launcher that wants the handshake somewhere specific. |
| `SIM_SAVE_DIR` | Where save slots are read and written. Defaults to `./saves`, relative to the server's working directory. |
| `SIM_SCENARIO_DIR` | Where a relative `export_scenario <path>` is written. Defaults to `./scenarios`, relative to the server's working directory (`/scenarios/` is gitignored; `core_sim/scenarios/` is the tracked fixture dir). An absolute path is used as it is. See `.claude/rules/core_sim/scenarios.md`. |
| `SIM_RECORD_DIR` | Record the session for the run viewer: every frame published to every seat and every logged command, written under this directory by a dedicated thread that never holds the turn or the publisher. The launcher sets it to `<data_dir>/runs/<run_id>/record`; `scripts/run_stack.sh` sets it by default to `<checkout>/runs/run-<start secs>-<pid>/record` (same `run-` naming, newest 5 runs kept, `/runs/` gitignored) so `sim_ai viewer <run dir>` finds `record/` where it looks, points `runs/current-run` at that run, and prints the `import-record` / `viewer` lines for the human seat (faction 0) when the game ends — the client's exit (a `--client-only` terminal reads the pointer) or a `--server-only` Ctrl-C; `--no-record` opts out and removes the pointer; unset, nothing is recorded. The format and the reader (`sim_ai import-record`) are `.claude/rules/core_sim/ai-driver.md`. |
| `SIM_AI_BRAIN` | Read by the **launcher**, not the server: the `--brain` it names on every `sim_ai` rival it spawns (`pass`, `scripted`, `utility`). Overrides the launcher's `utility` default for one run, so rivals change brain without a rebuild; empty or unset keeps the default. `sim_ai`'s own default is `pass`, the bench's control arm, which is why the launcher always names one — see `.claude/rules/core_sim/launcher.md`. |

Each `*_CONFIG_PATH` var in the tables above overrides its specific config file; those are noted
per-row. **A var naming a missing or broken file is a boot panic, never a silent fallback to the
builtin** — if you are overriding a config, a typo in the path stops the server rather than quietly
running different numbers.

**Port allocation, the handshake file, and how the client discovers a bumped block** are one
two-sided contract — see `.claude/rules/core_sim/ports.md`, which loads on `port_alloc.rs`,
`server.rs`, `ServerPortsFile.gd` and `run_stack.sh`.

---

## Ecosystem Food Modules

Pre-agricultural survival modules mapping to worldgen tags, snapshot payloads, and client affordances.

| Module | Primary Inputs | Storage Hooks |
|--------|----------------|---------------|
| Coastal Littoral | Shellfish, tidal fish, kelp | Fish racks, shell middens |
| Riverine / Delta | Freshwater fish, cattail gardens | Smokehouses, tuber pits |
| Savanna Grassland | Herd shadowing, wild yams | Jerky racks, nut caches |
| Temperate Forest | Oak/chestnut groves, berries | Clay-lined nut pits |
| Boreal / Arctic | River/ice fishing, seals | Permafrost pits, pemmican |
| Montane / Highland | Alpine tubers, marmots | Sun-dried meat, stone caches |
| Wetland / Swamp | Cattail rhizomes, amphibians | Mud storage, smoke curing |
| Semi-Arid Scrub | Drought tubers, cactus fruits | Roasting pits, seed cakes |

**Implementation**: `FoodModuleTag` components with tile entity, module id, seasonal weight. `ForageSiteLedger` tracks capacity. Commands: `gather_roots`, `harvest_shellfish`, `dry_fish`, `follow_herd`.

> **A lake is freshwater fishing water, not a coastal upwelling.** `classify_food_module_from_traits`
> routes **`InlandSea` → `RiverineDelta`**, alongside `NavigableRiver` and for the same reason: an
> inland sea is landlocked `WATER | FRESHWATER`. **`CoastalUpwelling` is `ContinentalShelf` alone** —
> upwelling is a deep-ocean nutrient column, and the client accordingly draws that module as a
> *shrimp* labelled "Coastal Upwelling". No client change was needed for the re-route:
> `FoodIcons.for_site` splits `riverine_delta` into reeds vs fish by `terrain_id`, and only
> `alluvial_plain`/`floodplain` take reeds, so a lake resolves to the fish glyph automatically.

> **Wild game is an overlay, not a tile flag.** Game used to overwrite a food
> tile's gather kind with `FoodSiteKind::GameTrail` (×0.75 weight), but food-site
> curation sorts by weight **descending** so game trails never survived (0 on live
> maps). That upgrade + the `wild_game_*` config + `GameTrail` are **retired**;
> wild game now lives in the fauna herd layer (below), so a tile offers **both**
> gathering and hunting. See "Fauna & Wild Game" and
> `docs/plan_wildlife_hunting_overlay.md`.

---

## Turn Loop

```
per-faction orders -> command server -> turn queue -> run_turn -> snapshot -> broadcaster -> clients
```

### Phases
1. **Collect** - `TurnQueue` awaits faction submissions
2. **Resolve** - Apply directives, execute `run_turn`, capture metrics, broadcast delta
3. **Advance** - Reset queue for next turn

---

## Snapshot History & Rollback

`rollback <tick>` rebuilds the world from a `SimState` checkpoint and replays the command log forward to that tick. `SnapshotHistory` holds **one** entry — the client view is derived, not archived. See `.claude/rules/core_sim/checkpoints.md` for what a checkpoint carries and why it is not the snapshot.

**Map export**: the `export_map [path]` command (`write_map_export` in `bin/server.rs`) writes the latest `SnapshotHistory.last_snapshot` plus the resolved `SimulationConfig.map_seed`/`map_preset_id` to disk as a `sim_schema::MapExport` JSON (default `exports/map-tick<t>-seed<s>.json`, gitignored). No new protocol — it rides the existing one-way command channel; the seed makes the dumped map reproducible, and the JSON doubles as an offline-inspectable, test-loadable fixture. **It exports the player's view** — `snapshot.herds` is the fog-filtered display list — so anything offline that wants ground truth needs a checkpoint, not an export.

---

## See Also

- `docs/architecture.md` - System-wide data flow and extensibility
- `sim_schema/README.md` - FlatBuffers schema contracts
- `sim_runtime/README.md` - Shared runtime utilities
- `shadow_scale_strategy_game_concept_technical_plan_v_0.md` - Design document (intended systems; the player manual is `clients/godot_thin_client/manual/`)
