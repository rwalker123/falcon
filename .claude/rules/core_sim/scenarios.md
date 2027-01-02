---
paths:
  - "core_sim/src/scenario/**"
  - "core_sim/src/command_seam.rs"
  - "core_sim/scenarios/**"
  - "core_sim/tests/scenario_loader.rs"
  - "core_sim/tests/public_scenarios.rs"
  - "core_sim/build.rs"
  - "core_sim/tests/scenario_schema.rs"
  - "core_sim/tests/scenario_rungs.rs"
  - "core_sim/tests/scenario_labor_tiles.rs"
  - "core_sim/tests/scenario_export.rs"
  - "core_sim/tests/scenario_config.rs"
  - "core_sim/tests/city_playtest_scenario.rs"
  - "core_sim/tests/war_tribe_playtest_scenario.rs"
  - "core_sim/tests/warn_off_playtest_scenario.rs"
  - "core_sim/tests/war_city_playtest_scenario.rs"
  - "core_sim/tests/leaders_playtest_scenario.rs"
  - "core_sim/tests/army_leaders_playtest_scenario.rs"
  - "core_sim/tests/common/war_playtest.rs"
  - "core_sim/tests/common/warn_off_play.rs"
  - "core_sim/src/labor_commands.rs"
  - "core_sim/src/source_holders.rs"
  - "xtask/src/main.rs"
  - "scripts/run_stack.sh"
---

# Scenarios: the loader, the apply order, the refusal contract

A scenario is a **recipe for a world, not a world**: a seed plus setup entries, replayed onto a
freshly generated world by the current code, so the file never goes stale the way a save does. The
design is `docs/plan_scenarios.md`. This file owns the loader. **A section's key table lives in the
rule of the arc that owns it**, under `## Scenario section`. The bands section's table is in
`campaign.md`, the labor section's is in `work-party.md`, the tiles section's is in `worldgen.md`,
the rungs section's is in `intensification.md`, the herds section's is in `fauna.md`, the pens
section's is in `husbandry.md`, the deposits section's is in `extraction.md`, the roads
section's is in `routes.md`, the bench section's is in `crafting.md`.

## Where things are

| piece | where |
|---|---|
| File shape, pass 1, `ScenarioRefusal`, `build_scenario_world`, `finish_scenario` | `core_sim/src/scenario/mod.rs` |
| The profile and roster steps every world build runs (`apply_start_profile`, `seed_faction_roster`) | `core_sim/src/world_roster.rs` |
| One module per section | `core_sim/src/scenario/bands.rs`, `labor.rs`, `tiles.rs`, `rungs.rs`, `herds.rs`, `pens.rs`, `deposits.rs`, `roads.rs`, `bench.rs`, `rivals.rs` |
| Replayed verbs that **return** their refusal | `core_sim/src/command_seam.rs` (the labor verbs' bodies are in `labor_commands.rs`) |
| The verb and its reply | `handle_load_scenario` in `bin/server.rs`; `LoadScenarioCommand` = CommandEnvelope **101**, `ScenarioOpReply` = QueryReplyEnvelope **14** |
| The editor verbs | `handle_list_scenarios` / `handle_read_scenario` / `handle_write_scenario` in `bin/server.rs`; `ListScenariosCommand` = CommandEnvelope **103**, `ReadScenarioCommand` = **104**, `WriteScenarioCommand` = **105**, all answered on `ScenarioOpReply` (`files` = 5, `text` = 6, `schema` = 7, appended after export's `notes` = 4; empty when not that verb's answer). Rust: `CommandPayload::{ListScenarios, ReadScenario, WriteScenario}`; text forms `list_scenarios` and `read_scenario <path>` (`write_scenario` carries a whole file and has none) |
| The editor's path policy, the file list, the schema | `resolve_scenario_path`, `list_scenario_files`, `scenario_schema`, `SCENARIO_DIR` in `core_sim/src/scenario/mod.rs` |
| Checked-in scenarios | `core_sim/scenarios/<name>.json` (reviewed fixtures, not watched): `breeding_ceiling_150.json`, `growth_stalled_playtest.json` (one isolated band of 146 under a 152 ceiling with six held farms, every food lesson and a chief food order of 80 turns so income stays above need; `guidance.growth_needs_other_peoples` lands on the second turn after load, pinned by `tests/telling_growth_stalled.rs`), `kept_roads.json` and the `*_playtest.json` files, among them `tribe_forming_playtest.json` (the town file's three chief bands and belief with no `tribes` entry, no pit and no labor row: the tribe forms on turn 18 and the leader's storage offer appears that turn, the monument behind it; `tests/settlement_scenarios.rs` pins it), `settlement_town_playtest.json` and `settlement_city_playtest.json` (a village a pit short of a town, a town a granary short of a city; `tests/settlement_scenarios.rs` pins each crossing). Both hold only chief bands (3 and 10, 150 people each, `leader: true`, `auto_craft: true`, three tiles apart) and a knowledge list of every early-game and food tag (the city adds `selective_breeding`); every band opens with a `stock` (kits sized to the work its band does at load so none works bare-handed, one each of `loom`, `tanning_frame`, `bone_awl`, `billet`, a few `axe`/`wedges`, and a bone/fibre/hide/wood/stone reserve for auto craft); every band's elders keep the food order the load gives a led band (no `band_order` and no forage or hunt row is stated; the elders pick the sites and the `herds` entries are the game around the camps), and only the home band states a labor row, the tile row that crews the build with its own hands (the chief food order deals the build its first builder before its hold crews and the build's cap before its refill, so the build holds its full crew). The build's `progress` (town pit 25 of 40, city granary 105 of 120) sets the crossing at about turn 5 and turn 4: a tile build takes at most its rung's `max_builders` heads, so the pace is set by `progress`, not by the head count. `stores_playtest.json` is the storage pit's tile card and work list line: one chief band holding two pits (`held` rungs), one at its camp and one five tiles out, past `reach_tiles`, so its `storeInReach` reads false from turn 1; a tile row of 2 keeps each pit, since an unkept pit fills in within a few turns. The camp pit takes its first dry food about turn 6, when the elders' forage parties land their first packs (`scenario_loader::the_stores_playtest_opens_with_one_pit_in_reach_and_one_out_and_fills_the_near_one`). Nothing spoils in a pit on a playtest's scale: a lot rots whole at the pit's 120-turn life, so `storeSpoiled` reads 0 there until a pit falls in |
| Checked-in scenario, writing | `core_sim/scenarios/writing_books_playtest.json` (#712): four chief bands of 120 in one tribe, three tiles apart, three held granaries (each kept by two hands of the band beside it) and no `writing`. Home and east open with 900 dry, fareast and south with 60, so the short bands' asks are filled by deliveries along the links: the 3 granaries plus the links a delivery crossed put the people over its room of 3, delivered food is miscounted, and the traffic teaches writing, after which the room reads 9 (`scenario_loader::the_writing_playtest_goes_over_its_books_and_learns_writing`) |
| Checked-in scenario, tribe bench | `core_sim/scenarios/tribe_bench_playtest.json`: three chief bands (`home`, `east` with `auto_craft`, `south`) in one tribe whose `works` grade three trails, pave a dirt road and dig a pit, with no road or builder tools in any stock, so Make next marks the road kit "for the tribe" (#864; `tests/tribe_bench_scenario.rs`). A storage pit asks for no tool, so it marks nothing |
| Checked-in scenario, made materials | `core_sim/scenarios/made_materials_playtest.json`: one chief band (100 people, `opening: false` with an empty `outfit`, so it opens mid-game with no outfitting window and none of the profile's fresh gear) holding a loom, tanning frame, bone awl and billet but no carpenter's bench, hide / fibre / wood in graded batches, plain sleds and traps worn to 80 of 100, six held farms, a held sheep pen being extended and forage and hunt rows that keep every hand busy. Pins in `tests/made_materials_scenario.rs`: each claim of its `note` (copied readings and the ceilings of hand, frame, loom and bench; the 140-against-100 tiers), the opening economy, and the two stock forms below |
| Checked-in scenario, tribe granary | `core_sim/scenarios/tribe_granary_playtest.json` (#1136): the tribe bench's three chief bands with one tribe work, a storage pit at `south`'s camp (13, 14), and `granaries` known. The pit is a `build_rung` `dig` at 39 of 40 work, not a `held` rung: `tribe_work` refuses a target already built, so the tribe finishes it on the first turn. `south` holds 1500 `fresh_plant` beside its dry larder, so food spoils and its elders propose a granary on that tile. The playtest sets the tribe's Levy to None by hand (a `tribes` entry has no levy key), approves the granary, and watches the band's own hands crew it |
| Checked-in scenario, city | `core_sim/scenarios/city_playtest.json`: the file to playtest the city layer (wards, the Mayor, ward focus, the join offer, decay) as a working economy. Its `config` lowers the settlement ladder (`settlement_stage`: town 150 people + a pit, city 300 people + a granary + 600 food + 30 belief; shipped 300 / 1000 / 1500 / 30). Four chief bands (`home` (13, 11) 100 people, `east` 100, `south` 100, `west` 60; three tiles apart, one `tribes` entry, belief 40 on the gathering place) are the wards and a fifth, `outlier` (60 people), stands at (23, 11), seven tiles east and past the free link reach, in no tribe. **Every band opens with no idle hand, no bare-handed row and food income above need, and the file states its work itself**: each band's `food` order is released (`band_order release`, after one row has restaffed the band so the order exists) and its farms (`plant:farm`, 3 to 7 held, crewed by `assign_labor forage` rows with a Max of 12) and corralled herds (`animal:pen` aurochs and boar, and a sheep pen for `outlier`, worked by `hunt` rows) are `work_priority high` rows; the chief's `wood` and `stone` orders are raised to 5000 at **Low** priority (`band_order set`), so the hands that are left quarry and fell, never idle, and a build the player queues (Normal) is crewed ahead of them: at Normal the two orders took every spare hand and a queued drying rack never got a builder (`a_drying_rack_queued_in_every_band_is_crewed_on_the_next_turn`). A held `food_stores:granary` at (13, 10) is kept by a four-hand tile row of `home`; unkept it falls back to a pit and the city loses its granary row. Each band holds a 500 dry larder and a `stock` of kits sized to its work (80 gathering, 20 big_game, 6 trapping, 80 sledding, 60 stonework, 40 woodcutting, 15 tillage, 15 hurdling), one each of `loom` / `tanning_frame` / `bone_awl` / `billet`, `axe` / `wedges` and a material reserve; `knowledge` lists every tag `start_profile_knowledge_tags.json` carries. **The pens are fully fed and fully kept for the whole 60 turns, and three things make that so.** (1) Every band's `stock.materials` holds 20 `hurdles`: the `animal:pen` rung's upkeep eats 0.05 hurdles per keeper-load a turn (about 0.01 a turn on an aurochs pen, 0.045 on a boar pen), so a band with none is short of the material from turn 1, `neglect_turns` passes the rung's 6-turn grace on turn 7 and the pen sheds a quarter of its animals at a time until its row pays 0 (measured: home aurochs 2017 to 177 biomass by turn 60). (2) Each pen is a single prairie tile (graze capacity 240) that the pen chooser picked, and no wild herd stands on it: a wild sheep on (11, 11), a boar spawned on (11, 9) that walks (11, 10), a rabbit warren on (23, 10) and a sheep on (13, 15) grazed those tiles down to the 78 reseed floor, where a pen's draw is 0 and `penFedFraction` is 0, so each is removed by a `gone: true` worldgen entry in `herds`. (3) A pen's keepers need hands: `outlier` (46 working hands) holds three farms (`plant:farm` at (23, 12), (23, 13) and (24, 12)) beside its three pens, because with eight farm rows its boar and sheep rows were staffed at 0 from turn 2. Where the pen goes is the game's choice, not the file's: `pen_site_in_world` picks the best-grazing free tile within `band_work_range` (2) of the band nearest the herd, in rung order, so a herd's `at` decides whose range its pen lands in (`south_aurochs` stands at (13, 15), which pens it at (12, 15) beside `south_boar` at (13, 15)). No hay field is held: the grass feeds every pen. The farm tiles were picked by their measured yield (a placeable farm with no crop pays 0) and the first farm row of a band is stated twice because the first row after a restaff is crewed at one hand. `tests/city_playtest_scenario.rs` reads the PUBLISHED snapshot on the load frame and turns 1, 3 and 60 (no band with `idleWorkers`, no row with `bareStaffed`, no `kitNeeds` shortage, `foodIncome >= foodNeed`; and for the 11 pens, each with an owner, `penFedFraction` at least 0.999, `penFodderShortfall` within a rounding crumb of 0, and from turn 1 on `upkeepShortfall` 0) and over the run no `HerdUnderHerded` line after turn 1, no pen starving (`status=starving`) and no pen lost (`status=escaped`); it runs the 60 turns with no command: the city forms on turn 1, never falls, no ward dies of hunger and the ward head-count never drops below 95% of its value at formation |
| Checked-in scenario, city forming | `core_sim/scenarios/city_forming_playtest.json`: `city_playtest.json`'s working economy (every hand at work, every job kitted, food income over need) with its city made not yet true, so the settlement progress readout (`campaign.md` -> "Settlements: derived clusters") has three rows visibly filling and the city forms on about turn 15. Its `config` sets the city row to 480 people + a granary + 3500 food + 30 belief; the four ward bands open at 360 people, the granary at (13, 10) is a held pit with the granary 70 of 120 work done (Rushford's 8-hand tile row raises it; the pit is the held rung and the `build_rung` entry follows the labor rows) and the larders (2000 plus the farms' surplus) climb about 150 a turn. Belief reads 40+ against the row's 30, so belief is the one row already met. Measured: the food row fills on turn 11, the granary on turn 13, people on turn 14, the city forms on turn 15. `tests/city_forming_scenario.rs` reads the published frame: the table names the city at load with the people, store and food rows short and the build fraction strictly between 0 and 1, the economy faults of `city_playtest_scenario` are absent at load and turns 1 and 3, the city forms inside 25 turns and every ward then publishes an empty table; a lone band of 60 publishes the village row with only `peopleNeed` |
| Checked-in scenario, leaders | `core_sim/scenarios/leaders_playtest.json` (#956): `city_forming_playtest.json`'s economy with every band led and experienced, five leaders in the pool and two bands' next leader paid or nearly paid (keys: `leadership.md` -> "Scenario section"). `tests/leaders_playtest_scenario.rs` reads the pool, the acting leader's settling and the published economy on the load frame and turns 1, 3, 6 and 8 |
| Checked-in scenario, army leaders | `core_sim/scenarios/army_leaders_playtest.json` (#956): `war_city_playtest.json` with three Military Leaders (`leader_pool[].kind: "military"`) and one Civic in the player's pool and every unit post empty. `tests/army_leaders_playtest_scenario.rs` reads the waiting leaders, the guard's headquarters and its people, and the published economy on the load frame and turns 1 and 3 |
| Checked-in scenario, wonders | `core_sim/scenarios/wonders_playtest.json`: `city_playtest.json`'s four working bands with no tribe or city, placed around the natural wonders of seed 41733: a Great Peak at (9, 10) with a reindeer herd on it at load, Verdant Basins at (16, 15) under a camp, (12, 14) under a farm, and (13, 8) and (7, 17) in open country. Worldgen places wonders and a scenario cannot, so the bands go to them. The east band holds farms only, because the pen chooser fences its camp's own hex. `tests/wonders_playtest_scenario.rs` pins each wonder, its company and the economy |
| Checked-in scenario, battles | `core_sim/scenarios/battles_playtest.json`: one band (80 people, a militia of 12, 10 clubs and 3 spears, six held farms plus forage and hunt rows so no hand idles and income stays above need) with a wolf pack placed on its camp (a turn-1 battle) and a second pack five hexes north-west that follows the prey in and fights about turn 7 (`tests/battles_playtest_scenario.rs`). A placed pack's `stock` is a share of the prey-derived K, so keep it above `collapse_fraction` (0.15) of that K or the pack shrinks 20% a turn |
| Checked-in scenario, small militia | `core_sim/scenarios/small_militia_playtest.json` (#1028): one band of 8 (5 working, a militia of 2 with 2 clubs, no soldiers, one held farm its 5 forage) with `near_pack` (a wolf pack of 6, `raid_target` `home`) on its camp. At shipped levers no blow lands on turn 1, one of the militia is wounded on turn 2 and it fights on (`battle.break_min_losses` 2), and on turn 3 both are down and the battle ends `camp_taken`, the pack's take-nothing win. `tests/small_militia_scenario.rs` follows the battle to its end on the encoded frame |
| Checked-in scenario, storehouses | `core_sim/scenarios/storehouses_playtest.json` (#1077): one people, `opening: false`, no rivals, four working camps with every row kitted and every band fed on the first frame. Three chief bands in one tribe (`home` 100 at (13,11), `south` 60 at (13,14), `east` 60 at (17,11)) and one leaderless band `lone` (40 at (7,12)) in no tribe. A tribe storehouse at (13,12) is the tribe's through a `tribes[].works` entry with no `target_rung`, holds 50 of its 200 weight, and takes what the members spare over the next turns. A storehouse at (11,11) (15 hide, 8 spears) and a pit at (12,10) (200 dry food) are `left_behind`, open to `home` and still holding their goods on turn 15 (`turnsUntilLost` reads 33 and 23 on turn 1); the chiefs' wood and stone orders are 200 at Low, the smallest round goal that leaves no idle hand through turn 15 (100 and 150 idle `home` by turn 6 and 11); the opening is asserted on the shipped equipment config, not the stocked test fixture, and `lone` is the one band allowed to dip under its need, on turn 1 (its farm at (9,11) is past `band_work_range`, so it posts a work party whose first pack lands on turn 3); `east` is more than three tiles from every store with room and its chief proposes a storehouse by turn 1; `lone` has spare goods in the open and a pit of its own. Pinned by `scenario_loader::the_storehouses_playtest_opens_six_points_and_stays_a_working_economy` |
| Checked-in scenario, tribe chiefs | `core_sim/scenarios/tribe_chiefs_playtest.json`: one chief band `home` (Rushford, 60 people) and two leaderless bands `east` (Millstone) and `south` (Duskmere), 25 people each, three tiles apart on the gathering place, no tribe at load, and `config.leadership.tribe_score_threshold` 16 (shipped 100) so the tribe forms on turn 5 (as the orb counts; the world opens on turn 1). Every band opens as a working economy (no idle hand, every row kitted, food income over need, no band smaller at turn 25 than at load): each small band holds one farm crewed by 5 hands and has two Cultivates of 6 hands ordered (`east` on (18, 12) and (18, 14), `south` on (14, 14) and (12, 13); the `build_rung` entries name no band, its keepers being the crews already on the tile); `home` holds three farms and has its food order released and wood and stone orders at Low priority, as `city_playtest.json` does. Each small band reads 5 practice from joining the tribe on turn 5, 8 when its first Cultivate finishes on turn 13, and 11 with its second, which gives Millstone its chief on turn 14 and Duskmere its chief on turn 15. `tests/tribe_chiefs_scenario.rs` pins those turns, the once-ever credit, the economy on the load frame and turns 1 to 3, no band shrinking over 25 turns, the lever at 0 and 6 + 5 making a chief |
| Checked-in scenario, war | `core_sim/scenarios/war_playtest.json`: a human band of 24 (a militia of 4, 3 held farms, a boar hunt) and a rover rival band of 27 (a militia of 16, 12 clubs and 6 spears, 3 held farms, a fowl hunt) four hexes east, both opening with no idle hand and income above need. The rival's War specialist drafts, marches, and a battle opens at the human camp on the fourth turn after the load (`tests/war_playtest_scenario.rs`, real `server` + `sim_ai`). The human band (24) stays under the party's reach, `round(16 x 0.6) x 5 = 50` |
| Checked-in scenario, a people's word | `core_sim/scenarios/peoples_word_playtest.json` (#1062): `war_playtest.json`'s map and camps with a peaceful rival (`forager`, `hard`, never raids, splits or roams) and `config.diplomacy.word.kept_per_turn` 0.02 (shipped 0.004), so a treaty reads trusted in about six turns. Each people is two bands in one tribe, since only tribes make treaties: `home` with `home_two` (6 people) and `rival` with `rival_two` (6), each second band the chief, stocked with wood and stone and working its own farm, and a belief tile at (13, 11) founds the tribes at load. The human `home` (60 people, five held farms, boar and sheep hunts, 80 stone, 80 wood, 60 hide, 60 fibre, 30 bone) and `rival` (40 people, five held farms, fowl and rabbit hunts, no materials) open with no idle hand, every row kitted and income over need, and keep it for 45 turns: every row is a `workers: 0` row, so a trade party takes its hands from a sim-staffed row and never from idle ones. A kept `dirt_road` (`home` keeps it, `roadbuilding` known by both, a `roadwork` row and a `roadbuilding` kit) lies on all five tiles from (13, 11) to (17, 11), the camps included, so `standing_link_min_rung` is met every turn. `leadership.practice_threshold` is raised so no chief emerges mid-run. `opening` is false. The six steps of its `note` are walked over the real sockets by `tests/peoples_word_scenario.rs` (port block 45950): offer hide, fibre and bone (a return is named), one gift of 4 stone and 4 wood takes goodwill past 0.2 and the treaty is accepted, both words read trusted a few turns on, ending it reads our word doubted at once, the same offer names a smaller return, and two gifts bring goodwill back over 0.2 while the proposal is refused on the word (`decisions.jsonl` reason `word ... < threshold`). The gifts are stone and wood so the rival never holds the trade cargo, which would discount its worth and blur the step 1 against step 5 comparison. A second test holds both bands' economy for 45 turns in process |
| Checked-in scenario, tribe war | `core_sim/scenarios/war_tribe_playtest.json` (#968): the player is a TRIBE. Three chief bands in one `tribes` entry (`home` Rushford 100 at (13, 11), `east` Millstone 60 at (16, 11), `west` Duskmere 60 at (10, 11); belief 40 on the gathering place; shipped settlement thresholds, so it stays a tribe), `home` with `soldiers: 10` (the guard's Squad lives at the tribe's biggest band, so only `home` can state it) and a militia in every band, 30 clubs and 12 spears at `home` and 14 and 6 elsewhere. The rival, faction 1 (`rover`, `hard`), is a tribe too: `rival` Rookhollow 90 at (23, 11) with `soldiers: 16` and `rival2` Mudbank 60 at (20, 13), the land ends at x 23, so the rival stands seven hexes east of Millstone. Every band opens with no idle hand, no bare-handed row (the Warrior row has no kit by design), every kit covered and food income over need, on the city file's economy (3 to 4 held farms and an aurochs and a boar pen a band, kitted and fed from fenced grass, a food order released and wood and stone orders at Low); the rival's Squad matches `16 x 5 = 80` people, over Millstone (60, 62 a turn later). The rival's War specialist marches its Squad at Millstone and a battle opens at its camp on the fourth turn after the load (`tests/war_tribe_playtest_scenario.rs`: the working economy, pens and standing guard on the load frame and turns 1, 3 and 8, then the real `server` + `sim_ai` run; the `soldiers` refusals and the 7-asked-7-stand case) |
| Checked-in scenario, warn off | `core_sim/scenarios/warn_off_playtest.json` (#844): THREE peoples on `war_tribe_playtest.json`'s map (`world.archetypes.major` 2, so both rivals are seated). The player is a tribe (`home` Rushford 100 at (13, 11) with a guard of 10 soldiers, `east` Millstone 40 at (16, 11), `west` Duskmere 60 at (10, 11); stone 150, wood 120, hide 120 at home to pay a stay with). Faction 1 `forager` `hard`, Rookhollow 40 at (7, 11): a farm at (8, 10) that is about a quarter of its food (answered with an offer to pay to stay) and one at (7, 9) that is under the minor share (left). Faction 2 `garrison` `hard`, Snowreach 44 at (20, 11), militia 36: its farm at (18, 12) is a share of its food over `demand_want_share` and Millstone forages the same patch with 6 hands at High priority (at Normal the closest-first deal leaves it no hands there, and the rival has nothing to demand of), so it demands the player leave on its own on turn 1 and holds the patch with soldiers if refused. No `config` override of any warn-off, war or diplomacy lever. `tests/warn_off_playtest_scenario.rs` checks the player's economy, pens and guard on the load frame and turns 1, 3 and 8 in process, and every step the file's `note` states over real sockets (a built `server`, two `sim_ai` on the shipped profiles, the test as seat 0; the harness is `tests/common/warn_off_play.rs`, ports 46200-46280). Rival economies are checked on each rival's own seat load frame because the player's frame hides other peoples' bands. A `take` on chief-run Duskmere needs no help from the test: the take hands over that one row if the chief keeps it, and the test asserts Duskmere has hands on the farm within `TICKS_TAKEN_FARM_WORKED` turns of the take. |
| Checked-in scenario, wounded unit | `core_sim/scenarios/wounded_unit_playtest.json` (#1052): `war_tribe_playtest.json` with Rushford's guard Squad (10 soldiers) all wounded for 12 turns (`wounded_soldiers` `{ count: 10, turns: 12 }`), everything else the same: when Rookhollow's army is sighted the guard cannot be sent at it (attack mode dims it "All wounded", `unit_attack` is refused "every soldier in that unit is wounded") and its order-of-battle box reads empty. `tests/wounded_unit_scenario.rs`: the guard reads 10 wounded of 10 on the load frame and turn 3 with the economy checks passing, and the key's refusals |
| Checked-in scenario, city war | `core_sim/scenarios/war_city_playtest.json` (#968): the player is a CITY that already stands on the first frame. `city_playtest.json`'s `config` (city 300 people + a granary + 600 food + 30 belief) and four wards (`home` Rushford 100, `south` Foxhollow 100, `east` Millstone 60, `west` Duskmere 60, the granary at (13, 10) kept by a four-hand tile row of `home`), minus the outlier. The tribe entry carries `city: true` (the city forms at load through `advance_cities`, with its wards, seat and Mayor) and the faction `army_sizes_learned: 1` (the people knows the Hundred), so the guard, named `<city> City Guard` after the city's own minted name, is a Hundred of two Squads: `home` `soldiers: 10` and `east` (Millstone, the ward the rival attacks) `soldiers: 6`; every ward has a militia, with clubs and spears sized as the tribe file. The 16 soldiers need no population or militia change: the economy checks hold on the load frame and turns 1, 3 and 8. The rival is the tribe file's (Rookhollow `soldiers: 16`, Mudbank). A battle opens at Millstone on the fourth turn after the load (`tests/war_city_playtest_scenario.rs`: the city and both Squads on the load frame, the economy, pens and guard on turns 1, 3 and 8, the `city` / `army_sizes_learned` / second-Squad refusals, then the real `server` + `sim_ai` run) |
| Public (shipped) scenarios | `core_sim/scenarios/public/*.json`, built into the server by `core_sim/build.rs` (which generates `$OUT_DIR/public_scenarios.rs`, a sorted `&[(file name, include_str!)]`), exposed as `scenario::public_scenarios()`. A shipped server has no repo on disk, so these are the scenarios a player build lists and loads; `public/` holds none today. The dev listing (`list_scenario_files`) is non-recursive, so `public/` never appears in `files` |
| The `public:` path form | `public:<file>.json` is a scheme, never a filesystem path: `load_scenario` takes its text from the built-in table (`resolve_public_scenario`, table passed as a parameter) and never reads the disk; an unknown name is refused at `<file>` ("no built-in scenario '<name>'"). Everything after the text is the ordinary load (`build_scenario_candidate`). Public scenarios are not editable: `read_scenario` and `write_scenario` refuse the scheme |
| The Load Game listing | `ScenarioOpReply.listings` (field **8**, `list_scenarios` only; `ScenarioListing { path, name, note, public }`): public entries first in table order, then exactly the entries of `files` in `files` order (fixtures, then exports). `name` / `note` are the file's top-level keys through a lenient `serde_json::Value` peek (`scenario_label`; the strict-loading rules belong to load); a file that does not parse is listed under its file stem with no note. `files` and `schema` are unchanged (the Workbench editor's). Guard: `core_sim/tests/public_scenarios.rs` runs pass 1 over every built-in entry |
| Sending one | `cargo xtask command load_scenario <path>` · `scripts/run_stack.sh --scenario <path>` |
| Exporting one | `scenario::export_scenario` (each section module's `export`); `handle_export_scenario` in `bin/server.rs`; `ExportScenarioCommand` = CommandEnvelope **102**, answered on `ScenarioOpReply` (**14**); `cargo xtask command export_scenario <path>` |

## Two passes, and nothing is built on a typo

1. **Parse and resolve names** (`parse_scenario`), with no world built. Every struct is
   `deny_unknown_fields`, there are no serde defaults, and a key is optional only where the
   command it replays has an `Option` (a band's `outfit`, `leader`, `leader_experience`, `leadership_practice`, `militia`, `soldiers`, `auto_craft` and `stock`; a labor entry's target,
   kit, species, floor; a tile's `terrain`, `flora` and `belief` / `belief_gatherings` / `belief_monument` (one stock per source), of which one is required; a road's
   `keeper`, which a trail has none of). Every other section key is required (`[]` for none). Names are
   checked against the live
   app's config handles (presets, profiles, archetypes, knowledge tags, keeping classes, kits,
   materials, labor roles, terrains, the flora roster). **Every refusal is collected**, so one load lists all of a
   file's faults. A serde error has no field path, so it reports `line L, column C`.
   **A repeat is refused, never last-wins**: a knowledge tag twice in one faction's `knowledge`
   (`factions[i].knowledge[k]`, "listed twice"), a larder class or band id twice, and a repeated
   key in the JSON objects `outfit.kits`, `outfit.materials` and `world.archetypes` (a serde error,
   so `line L, column C`; `bands::unique_keys` is the deserializer, serde_json's own map keeps the
   last key silently).
2. **Build a candidate, fit, apply.** The server's `prepare_world_app` builds the candidate app with
   **no snapshot sink attached and the shared `world_epoch` not advanced**, and the live world is
   never touched. `build_scenario_candidate` in `bin/server.rs` is the one body that takes scenario
   TEXT to a built candidate (pass 1, then `prepare_world_app`, then the build below), and
   `handle_load_scenario` and `handle_write_scenario` both run it: load swaps the candidate in,
   write drops it. **`scenario::build_scenario_world` is the one body that does the rest** and is what
   `build_scenario_candidate` and `tests/scenario_loader.rs` both call: the `world` section's grid,
   preset and seed into the config, `apply_start_profile` for the profile the file names,
   `seed_faction_roster` from `world.archetypes` (requested counts clamped by
   `granted_archetype_counts` to what the grid seats), the `ScenarioSetup` inserted before Startup,
   the build turn, then `finish_scenario`. Only the swap-in (epoch, sink, `publish_loaded_world`,
   command-log re-base) is server-only. Fit
   refusals found during Startup (band on water or off the map, absent faction, an archetype with no
   `starting_units`, a tile override that does not fit its tile) are recorded on `ScenarioSetup`. `finish_scenario` then replays the command
   entries.

**Fail closed and whole.** Any refusal drops the candidate. The previous world stays, and an idle
server stays idle. The reply and the server log both carry the full list. On success the server
retires the old publisher, advances and stamps the epoch, attaches the sink, publishes a fresh full
frame (`publish_loaded_world`), and **re-bases the command log after setup**, so a rollback can
never undo the scenario.

## The `config` section: tuners for one world

`config` (a **required** top-level key, `{}` for none) maps a `ConfigOverrideKind` name (its
`as_str()`: `settlement_stage`, `leadership`, `simulation`, ...) to a **sparse patch** object, the shape
`set_config_override` takes. It lets a playtest file carry its own tuning (the town and city thresholds
lowered, say) instead of telling the designer to edit config by hand.

- **Pass 1** (`check_config`): an unknown kind, a patch that is not an object, or a merge the kind's own
  `from_json_str` refuses is a refusal at `config.<kind>`, collected with the rest. A repeated kind is a
  serde error (`unique_config_kinds`). The merge-and-validate body is
  `config_override::merge_and_validate`, the one `install_config_override` (the Workbench) also runs:
  the patch is deep-merged into the kind's **current effective** JSON (a Workbench-staged override
  underneath still counts; a merge patch **replaces arrays**, so restate a whole `stages` list), then
  validated. The validated texts ride the `ScenarioPlan` (`config_layers`).
- **Precedence**: scenario layer, then the staged registry, then `*_CONFIG_PATH`, then the default file,
  then the builtin. The layer is `config_load::enter_scenario_layer`, a **thread-local** map consulted
  first by `override_path_for`, so `load_config_from_env` (and with it the `simulation` kind's
  `load_simulation_config_for_new_world`, and the config fingerprint, which records the bytes that
  loaded) picks it up with no per-kind code. Each merged text is written under
  `std::env::temp_dir()` (a `.partial` file, then a rename) and removed when the guard drops.
- **Scope**: `ScenarioPlan::with_config_layer(|| build)` wraps the WHOLE candidate build. The server's
  `build_scenario_candidate` runs `load_simulation_config_for_new_world`, `prepare_world_app` and
  `build_scenario_world` inside it; a test builds `build_headless_app` / `build_test_app` and
  `build_scenario_world` inside it too. Because it is thread-local and ends with the closure, a parallel
  test cannot see another's layer and a later `new_game` boots on the shipped or Workbench config.
  `build_scenario_world` refuses (`config`) a plan that sets config when no layer is live, rather than
  silently ignoring the tuning. The pass-1 context app is built outside the layer, so it holds the
  shipped config; only the candidate gets the patches.
- **What it does not do**: a `new_game`, or a `load_game` of a save of that world, boots on the
  shipped or Workbench config, since a save never carries config, only its fingerprint (the drift
  warning then fires). `reload_config` reloads the watched shipped file into the running world and drops
  the layer's numbers from it.
- **Export**: `ScenarioConfigPatches` (a resource set by `build_scenario_world`, not part of
  `SimState`) remembers the patches; `export_scenario` writes them back as `config`, and a world not
  built from a scenario writes `{}`. The round trip converges.
- **Schema**: `config` is `{ type: object, additionalProperties: { type: object, additionalProperties: true } }`:
  a map keyed by kind name whose values are free-form objects. `tests/scenario_schema.rs` accepts
  `additionalProperties: true` as "any keys" and leaves the contents to the kind's own `from_json_str`.

## The apply order uses the game's own turn-1 machinery

There is no scenario special case after Startup. `ScenarioSetup` is inserted **before** Startup:

- `apply_scenario_tile_overrides` swaps the listed tiles' terrain and flora after the last pass that
  paints terrain and before `reconcile_food_modules`, so everything derived from a tile reads the
  override (`worldgen.md` → "Scenario section").
- `spawn_initial_world` spawns a listed faction's bands, in file order, **instead of** its
  archetype's `starting_units`, and **ahead of** the profile branches. The first listed band
  therefore holds the faction's lowest `BandId`, which is the band `stamp_starting_loadout` opens the
  outfitting window on.
- `apply_starting_inventory_effects` seeds a scenario band from its `ages` and its exact larder. The
  three shares are **divided by their sum** first (`Ages::normalised`), so a file whose shares sum to
  `0.99` within `AGES_SUM_TOLERANCE` opens at the same head-count as one that sums to `1.0`.
- **`finish_scenario` stamps each band's `size`, `ages` and `larder` again**, first thing, through
  the same `systems::seed_scenario_band` the Startup seeding calls: the build turn fed, aged and
  buried the bands, and a band opens at **exactly what the file says** (before the outfit replay,
  because the larder counts against carry).
- A faction's listed `knowledge` tags are seeded at **full progress** (`SCENARIO_KNOWN_PROGRESS`,
  `1.0`) into the same discovery ledger the game reads, replacing the archetype's own grant of the
  same tag, so `knows_messengers` and every other `progress >= completion_threshold` gate answer
  yes on turn one.
- The default outfit is fitted on the world-build pass against the band the scenario built, and only for each faction's FIRST listed band (the one `stamp_starting_loadout` opens the outfitting window on). A later band opens with no gear under shipped config (`start_stock_fraction` `0.0`) unless the file gives it `stock`, which is how a later band is equipped.
- `finish_scenario` applies the **setters** first: the herd and deposit fits are collected
  together and any refusal stops the load before either is applied, then the herds, the deposit
  stocks, the held rungs (each rung of the climb through the build gate), and the held roads
  (`routes.md` → "Scenario section"). A deposit's stock and
  a held working's rung both open the working through `DepositRegistry::open`, so they compose in
  either order. Setter refusals are all collected, and any one stops the load before a command is
  replayed.
- **A held rung opens KEPT.** `write_completion` stamps the seated patch, herd, store or working's
  `upkeep_supplied` at its keeping basis, so the first Logistics pass counts no shortfall turn before a turn has run
  (a farm whose keeper walks out past `band_work_range` on turn 1 otherwise slipped on turn 2 under a grace of 1).
  A save carries the registry whole, and a rung finished in play resets its `neglect_turns`, so neither needs it.
  Pinned by `scenario_loader::a_farm_a_scenario_seats_opens_kept_and_does_not_slip_while_its_keeper_walks_out`.
- **`finish_scenario` resets a `leader: true` band's build-turn leadership** (a band of about a hundred banks
  the practice for a chief on the build turn, and that chief's pass would list sources the file's labor rows
  hold): the leadership record is defaulted and the chief's orders and the rows they listed are dropped. A
  band without the key keeps what the build turn gave it, which the checked-in fixtures rely on.
- **`finish_scenario` then gives each `leader: true` band its leader** (`bands::apply_leaders`, through the
  `raise_first_band_leader` body emergence runs; `leadership.md` → "Scenario section") **after the outfit and
  auto-craft replays and immediately before labor**: each of those restaffs its band, and a led band's
  restaff runs its chief's managing pass. A `band_order` entry needs the leader. The waiting leaders
  of `leader_pool` are minted right after (`apply_leader_pool`), and `leadership_practice` is written
  last, on the finished world (`apply_leadership_practice`).
- **`finish_scenario` then founds each faction's `tribes`** (`tribes::apply`, `leadership.md` → "Scenario
  section") immediately after the leaders (a tribe needs a chief among its members) and before the labor replay.
- **`finish_scenario` then stands the cities and teaches the army, then seeds each band's `soldiers`** (#968). A `tribes` entry with `city: true` runs the game's own `advance_cities` once right after the tribes are founded and their stages resolved (`tribes::stand_cities`), so the city exists on the load frame; a flagged tribe whose wards do not meet the city row is refused at `factions[i].tribes[k].city`. A faction's `army_sizes_learned: n` (`bands::apply_army_learning`) registers `n x army.battles_per_size` battles through `OrderOfBattle::register_battle` and re-syncs the tree, so the guard grows to the learned size under its government's cap. Then `bands::apply_soldiers`: a band's Squad is asked for `soldiers: n` through `apply_unit_resize` (the verb's own body) and the tribe's pass is re-run and every member restaffed (`tribe_levy::rerun_and_restaff`), so the Squad **opens already holding `n` soldiers** instead of waiting turns for the levy. `soldiers` is valid only on a band listed in a `tribes` entry (else `factions[i].bands[j].soldiers`, pass 1) and with `n >= 1`. A guard that has learned no size beyond the first is itself ONE Squad, homed at the member with the most working hands (ties: the lowest id), so a band that homes no Squad is refused at load; a grown guard holds many Squads, and a band with none gets a new one through `apply_unit_new` re-homed at the band the file names. `army_sizes_learned` of `0`, or on a faction with no `tribes` entry, is refused (`factions[i].army_sizes_learned`, pass 1). The levy ceiling caps the heads (`normal`: half the band's pool). The export does not write `soldiers`, `city` or `army_sizes_learned` (it writes no `tribes` either; the note says so). Right after, `bands::apply_wounded_soldiers` wounds `wounded_soldiers.count` of a band's Warrior-row soldiers for `turns` turns through `PopulationCohort::apply_wounded` (#1052; `campaign.md` -> "Scenario section"), so it needs the soldiers dealt first and is refused for `0`, or more than the band stands, at `factions[i].bands[j].wounded_soldiers`.
- **A chief's pass during the load leaves every source the file's labor rows name alone.** Just
  before `apply_leaders`, `finish_scenario` inserts `ScenarioLaborReservations`
  (`source_holders.rs`): each forage, hunt and extract `assign_labor` row's source → its band and
  faction (a hunt by runtime herd id). Only the chief's managing passes read it, through
  `SourceHolders::with_reservations` where `staffing.rs` builds their holders, and a reservation
  counts as a player row of the reserving band. So appointing a chief, or any restaff before a
  later band's row is replayed, cannot list that row's source and get the row refused "X already
  hunts the Y.", whatever order the rows come in and however many bands are led. The resource is
  removed when the labor replay ends, on every exit, so play never sees it. The export still writes
  unled bands' rows first (`work-party.md` → Export).
- **Every band that states an `outfit` has a window to state it in.** The game opens one Grant window
  per faction, on its lowest band. Before the outfit replay `finish_scenario` opens a window of the
  same kind (`LoadoutWindow::opened(LoadoutSupply::Grant { carry_budget: None })`: the band's own carry,
  read live) on each outfitted scenario band that has no open one. A band with no `outfit` gets none.
  The carry gate is the window's own, so `OverCarry` refuses a second band at
  `factions[i].bands[j].outfit` as it does a first.
- `finish_scenario` then replays `outfit` as `SetStartingLoadout` through `command_seam`, which
  **replaces** the default while the opening window is still open.
- **`opening` (optional top-level bool, default `true`) says whether the scenario opens like a new game.**
  `false` opens it mid-game: `build_scenario_world` retires every beat the Telling catalog marks
  `opening` (`BeatLedger::retire_opening_beats`, before the build turn, since the Telling runs on it;
  a `once` ledger entry also holds across a save), and after `finish_scenario` closes every outfitting
  window through `StartingLoadout::close_all` (the body `close_opening_window` runs), leaving
  the outfit the band set out with: the default the world-build pass committed, or, where the file
  states a band `outfit`, exactly that (the replay runs while the window is still open, so `{}`
  means nothing from the profile's default). The export omits the key when `true`. Both settlement playtest scenarios set it
  `false`.
- `finish_scenario` then writes each band's `stock` (`bands::apply_stock`) straight into its
  inventory after the outfit replay, so it lands with `opening` true or false, outside the carry cap, on top of whatever the band holds.
- `finish_scenario` then writes each band's optional `militia` count onto its labor allocation (`bands::apply_militia`, as `warrior_settings militia=<n>`; soldiers themselves are a tribe's, so a scenario with no `tribes` entry has a militia and no Squads).
- `finish_scenario` then replays each band's `auto_craft: true` through
  `command_seam::apply_set_auto_craft` (after the outfit, before labor). A refusal stops the load at
  `factions[i].bands[j].auto_craft`.
- `finish_scenario` then replays every faction's `labor` entries, in file order, through
  `apply_assign_labor` / `apply_work_priority` / `apply_band_order`. Labor runs only when no outfit was refused, and the
  first refused entry stops the load. A replayed entry writes the same success line to the feed a
  player's command would.
- `finish_scenario` then replays the `build_rung` entries through `command_seam::apply_build_rung`,
  after labor (plan §2.8), so a build finds the band labor put on its source; a tile build's optional
  `progress` (work already done, `intensification.md` → "Scenario section") is banked right after its
  declaration. A refused build stops the load at that entry.
- `finish_scenario` then replays every faction's `pens` entries through
  `command_seam::apply_extend_pen` / `apply_set_herd_output`, after the builds (plan §2.8). A herd is
  named by its scenario id in every section, mapped through `ScenarioApplied.herds`. A refused entry
  stops the load at that entry.
- `finish_scenario` then replays every faction's `bench` entries, in file order, through
  `command_seam::apply_bench_enqueue` / `apply_bench_enqueue_kit`, after the
  pens (plan §2.8: outfit, labor, builds, pens, bench, splits). A refused entry stops the load at
  `factions[i].bench[k]`.
- `ScenarioSetup` is removed in `finish_scenario`. It is never part of `SimState`, a save or a
  snapshot.

## The command seam

`command_seam.rs` holds the replayed verbs as functions that return
`Result<(), CommandRefusal>`. `CommandRefusal`'s `Display` is the reason text the event feed shows.
The server's handler converts the wire, calls the same function, and on `Err` still writes the warn
and the feed event, **so the scenario path and the player's path are one body.** A section that
replays a new verb adds a function and a `CommandRefusal` variant there, never a copy of a
handler. `BuildRung` lives there whole (`apply_build_rung`, every source kind, with
`queue_build_on_working_bands` and the pen helpers), and its refusal carries the feed channel the
server writes the failure on. The yield re-quote those verbs need lives in `core_sim/src/yield_seed.rs` for the same
reason.

**The two bench queue verbs** (`apply_bench_enqueue`, `apply_bench_enqueue_kit`) return an
outcome struct carrying what the server's success feed line names (display name, queue position,
crew, kit order id), so the server writes the same line it always did. Each has a
`BandId` form (the scenario path, resolved through `resolve_band`, refused `NoSuchBand` rather than
panicking) and an `_on` form taking the `Entity` that holds the body (the server path, after its own
`select_starting_band`). A bench refusal is `CommandRefusal::Bench(String)`, the handler's sentence
verbatim. The server now resolves the band **before** it judges the recipe, kit or count, so a
command with both a bad band and a bad recipe reports the band.

## Not replayable, and dev-only

`LoadScenario` is in `is_replayable`'s exclusion list beside `new_game` and `load_game`, because
setters are not commands and a log that began before them could not reproduce them. The three editor
verbs sit beside it: they read or write a file and build a world that is dropped. Nothing in
`start_profiles.json`, the New Game screen or the main menu names it.

## The editor verbs: list, read, write

Three dev verbs for the Workbench's scenario editor, answered on the asking connection exactly as
`load_scenario` is (`answer_scenario_op`, the same `request_id`), and in `is_replayable`'s exclusion
list beside `LoadScenario`. None of them touches a world.

- **Path policy (read and write).** The write path is read against the server's working directory
  (`SCENARIO_BASE_DIR`, `.`; `run_stack.sh` runs the server from the repo root), folded lexically
  (`.` and `..` removed without touching the disk), and must be a file **directly inside**
  `SCENARIO_DIR` (`core_sim/scenarios`) ending in `.json`. A `..` that climbs out, a subdirectory, a
  wrong extension or an absolute path outside the directory is refused at `FILE_REFUSAL_PATH` with a
  sentence saying why. `load_scenario`'s own path handling is unchanged: xtask and `run_stack.sh`
  pass absolute paths.
- **Read and list also see the export directory; write does not.** `export_scenario` writes under
  `SIM_SCENARIO_DIR` (`scenario_export_dir()` in `bin/server.rs`, default `./scenarios`), so
  `list_scenarios` and `read_scenario` take a `*.json` directly inside **either** directory, by the
  same lexical no-escape rule (`resolve_scenario_read_path`; the export directory may be absolute).
  `write_scenario` takes `resolve_scenario_path` alone, fixture directory only: an export is opened,
  trimmed in the editor and **saved as a reviewed fixture** in `core_sim/scenarios` (plan §2.10), never
  rewritten in place, so the editor never overwrites what the exporter produced.
- **`list_scenarios`** answers `files` (the fixture directory's `*.json` sorted, spelled
  `core_sim/scenarios/<name>.json`, then the export directory's sorted, spelled `<export dir>/<name>.json`;
  each is a path `read_scenario` accepts, and a missing export directory adds nothing) and `schema`.
- **`read_scenario`** answers `text`, the file verbatim; a read failure is a refusal at `<file>`.
- **`write_scenario` writes only a file that would load, and the check is a trial build.** The text
  goes through `build_scenario_candidate` (pass 1 against the live app's configs, then
  `prepare_world_app` and `build_scenario_world`, the body `load_scenario` runs), and the candidate is
  then **dropped**. The handler borrows the live app shared and takes neither `world_active`,
  `world_epoch`, the snapshot sink nor the command log, so none can be touched. **Why a full build:**
  a scenario builds its OWN seed, so checking it against the live world would miss every fit refusal
  (a band on this seed's water, a tile override that does not fit); only the trial build means "this
  file would load". It works with no world active, as load does. Zero refusals writes `text` byte for
  byte (a `.partial` temp file in the same directory, then a rename); any refusal writes nothing and
  the reply carries the full `<path in the file>: <reason>` list unchanged. Begin, refusals and
  completion log on `shadow_scale::scenario`.

## The scenario file's schema

`scenario_schema()` is generated with `schemars` from the exact structs `parse_scenario`
deserializes (`ScenarioFile` and every section module), so a key added to any section appears in the
Workbench form with no client edit. It is never hand-written.

- Subschemas are inlined (no `$ref`); every object is `additionalProperties: false`
  (`deny_unknown_fields`); the `unique_keys` maps carry `#[schemars(with = "BTreeMap<String, u32>")]`.
- **`required` is what the loader requires.** serde makes an `Option` field optional, so an `Option`
  key (`type: [T, "null"]`) is **not** in `required`: the loader accepts it omitted or `null`, and
  the shipped scenarios omit them.
- An externally tagged enum (a labor, rung, pen or bench entry) is a `oneOf` of single-key objects;
  `HerdOrigin` is a `oneOf` of `const` strings.
- **Pick annotations**, as schema extensions on the field (`#[schemars(extend(...))]`):
  `"x-pick": "tile"` on every `[x, y]` array (bands, herds, tiles, deposits, roads, a held rung's
  `at`); `"x-pick-tile": ["target_x", "target_y"]` on the objects whose tile is a key pair
  (`assign_labor`, `work_priority`, `band_order`, `build_rung`); `"x-pick": "band"` on `band` (labor,
  bench, `build_rung`) and a road's `keeper`; `"x-pick": "herd"` on `herd_id`, `fauna_id`, a held
  rung's `herd` and a pen entry's `herd`. A new field of that kind must carry the same annotation.
- **Guard: `core_sim/tests/scenario_schema.rs`** walks every checked-in `core_sim/scenarios/*.json`
  against the schema: an object's keys must be within its properties and cover its `required`, each
  `oneOf` value matches exactly one variant, every `x-pick: tile` holds a two-integer array, every
  `x-pick: band | herd` names an id the file declares, and a two-element array or a `band` /
  `keeper` / `herd` / `herd_id` / `fauna_id` key with no annotation is itself a failure.

## The client takes a world it did not ask for

The landing screen polls the faction-free `WorldStatus` query (answered before the `world_active`
gate) and leaves for a world that becomes active under it. `run_stack.sh --scenario` loads the
scenario **before** launching the client and sets `FALCON_ATTACH_WORLD=1`, so the client attaches to
the running world instead of starting one. The client side is
`.claude/rules/client/` → the boot and menu scripts.

## Scenario section: `rivals`

The seats a dev launcher plays with an AI (`core_sim/src/scenario/rivals.rs`). **The sim does not know AI
profiles exist**: pass 1 checks only the seat, nothing is applied to the world, and an export writes
`"rivals": []`. A top-level key, required (`[]` for none) like `tiles`, `herds` and `deposits`.
`scripts/run_stack.sh --scenario` is the only reader: after the load it starts one `sim_ai --brain utility
--profile P --difficulty D --faction F --log-dir <run dir>/seat_F` per entry (the packaged launcher never
reads the section), stops them with the stack, and stops the stack when `sim_ai` exits at once (an
unknown profile).

**When the rivals start.** With a client, `run_stack.sh` starts them only once the client has claimed the human
seat (faction 0): `wait_for_human_seat` polls the teed server output (`$TMPDIR/run_stack_server_<pid>.log`) for the
server's `seat.claimed ... faction=0` line (`answer_seat_claim`), from a background watcher while the client runs in
the foreground, and fails loudly with the log path on a dead server or after `CLIENT_SEAT_TIMEOUT_SECONDS` (300). A
rival started earlier would be the only occupied seat, a vacant seat is auto-submitted (`factions.md` -> "A vacant seat
never holds the turn"), and every turn would resolve at once while the client builds and boots (a playtest once
opened at turn 58). **`sim_ai` is built before anything starts**, beside the server's foreground build
(`start_server`, for a file whose `rivals` is not empty): built at the claim instead, the rival's seat stayed vacant
while it compiled (about 50 s), and every turn the player ended in that window resolved without it. The packaged game cannot hit this: its client builds the world and is seated first. With
`--server-only` there is no client to wait for, so the rivals start at once, the script says so, and the world runs
ahead until a client claims seat 0. Measured with a stand-in client that booted for 20 s before claiming seat 0: the
world stayed at its load tick for the whole wait and the rival started 0.4 s after the claim.

| Key | Meaning |
|---|---|
| `faction` | A faction the file seats (`factions[].faction`), never `0`, listed once (`rivals[i].faction`) |
| `profile` | A `sim_ai` profile id (`forager`, `rover`); opaque to the sim, refused by `sim_ai` |
| `difficulty` | A `sim_ai` difficulty id (`easy`, `normal`, `hard`); opaque to the sim |

`tests/war_playtest_scenario.rs` holds the refusals (the human's seat, an unseated faction, a repeat; all
collected).

## Carry decides what a shipped scenario can hold

A band's fixed larder counts against its carry (`starting-loadout.md`), so a large larder leaves
nothing for the outfit. At 150 people (90 working × 12.0 = 1080 carry since #1074; 630 at the old 7.0), a larder past the
carry leaves an allowance of 0 and any outfit is refused `OverCarry`. `breeding_ceiling_150.json` ships
450, which fits either way.

## Export: the live world written out as a scenario

`export_scenario <path>` (`CommandEnvelope` field **102**, dev-only, answered on `ScenarioOpReply`
with its `request_id`) walks the live world and writes the file that rebuilds it. It changes no world,
so it is not replayable (excluded beside the save and scenario verbs). `<path>` is required: a relative
one resolves under **`SIM_SCENARIO_DIR`** (default `./scenarios`, under the server's working directory,
which `run_stack.sh` sets to the repo root; `/scenarios/` is gitignored, `core_sim/scenarios/` is the
tracked fixture dir), an absolute one is used as it is; the directory is created. `world.name` is the
path's file stem.

**The reply.** `ok` is true once the file is written. `path` is where it landed, `notes` is one line
per thing the live world holds that the file cannot say (each line also goes to the server log, and the
same lines joined are the file's `note`), and `refusals` is what the file's own **pass 1**
(`parse_scenario` on the text just serialized) refused: the file is written regardless, because an
export the dev trims by hand is still the thing they want. A failed write is `ok: false` with one
refusal.

**Shape.** Each section module has a free `export` beside its `check` and `apply`;
`scenario::export_scenario(world, name)` calls them in turn. Every file and entry type is `Serialize`
(`deny_unknown_fields` kept, no defaults; an `Option` that is `None` is absent), so the output
reparses strictly. A float is rounded through `round_export` to `EXPORT_FLOAT_DECIMALS` places (one
constant), so an exported value is already at the precision the file holds it at.

**Ids are positional.** A band is `f<faction>_band<n>`, `n` its index among that faction's bands in
ascending `BandId` order (a reload spawns in file order, so the lowest id comes back first and holds the
opening outfit window). A herd is `herd<n>` in the export order: worldgen herds by runtime id, then every
other herd by `(species key, y, x, id)`. A worldgen herd that has died out keeps its slot as a
`gone` entry, so the ids after it do not shift. Every section that names a band or a herd uses these ids.

**A set-off pack is a herd key.** A `placed` herd may carry `"raid_target": "<band id>"` (a band id from
`factions[].bands`, the same ids every other section names a band by; `x-pick: "band"` in the schema). The
loader sets `Herd::raid_target` to that band's runtime id, so the pack has already set off for the camp and
opens its battle there (`fauna.md` -> "Emergent raids") with no roll. Pass 1 refuses a name that is no band,
a species that is not a carnivore with `aggression > 0`, and a `worldgen` entry; the fit refuses a band the
file did not spawn. The export writes the key back from the live `raid_target`, so a set-off pack reloads
set off. `battles_playtest.json` sets it on `near_pack` (`"home"`), which is what opens its turn-1 battle
(`tests/battles_playtest_scenario.rs`; the key's refusals are pinned in `tests/scenario_loader.rs`).

**A worldgen herd that died out stays dead.** The loader leaves a worldgen herd the file does not name
as worldgen made it, so the export names the dead ones. `spawn_initial_herds` records each herd it
spawns in `WorldgenHerdRoster` (`fauna.rs`: id, species, spawn tile; not part of `SimState`). The
export writes `{"origin": "worldgen", "at": <spawn tile>, "stock": 1.0, "gone": true}` for every
roster herd no longer in the registry, and for a worldgen herd at zero stock. The loader despawns
the matched herd. A herd the build turn already dispersed is accepted, because the roster still
names it. Pass 1 refuses `gone` on a placed herd, `gone` with a stock other than 1.0, and
`gone: false`. A world restored from a save has no roster: the export notes that a dead worldgen
herd will respawn on reload.

**What a section writes.** The per-arc tables (`campaign.md`, `work-party.md`, ...) carry each
section's export line. Out of every section: a faction with no band, or one the world gained after it
was built (it cannot be named by `world.archetypes`), is noted and left out; a part-learned knowledge
tag, worn gear, hay, a leader's derived name and kind, a tribe's settled leader, a pool leader with no band home, a pen's rings, parties in the field, pending dealings, treaties,
goodwill and tile or band improvements are noted. `tiles` is always `[]` with the line "tile overrides
are not exported". A band whose larder plus outfit exceeds its carry is exported anyway and noted
("will be refused OverCarry on load; trim by hand").

**The round-trip contract** is export -> load -> export giving the same file
(`tests/scenario_export.rs`, every checked-in scenario run three turns first). Every key converges
**except `note`, which is not compared**: it describes the live world the file was exported from (a
herd that wandered, a party out), so a reload, which has not lived, has less to note.

**What export adapts so the file loads.** A worldgen herd is written at its spawn tile (`route[0]`), and
the herd fit matches the spawn tile first, else the tile the herd stands on after the build turn; a
`game_` immigrant past the build turn is written as `placed`. A placed herd whose current tile fails
the placement predicate is written at the nearest tile that passes (hex distance, then `(y, x)`) with a
note. An outfit lists only the materials the human archetype's pick list names; any other material a
band holds, and any gear no kit is made of, is written as the band's `stock`. Every band's kits are written as its own `outfit`. A held rung is replayed through the build gate, so a faction must know the
lesson it needs, which only `knowledge` tags the start profile names can say.

## The two stock forms (`stock.items` and `stock.materials`)

A key's value is either a bare number (the original form) or a richer one; both load through the same
paths, and `unique_keys` refuses a repeated id in either.

- `stock.materials.<id>`: a number deposits that many units at `OPENING_MATERIAL_READING` (0.5) on every
  axis; an array of `{ "units": N, "readings": { "<axis>": v } }` deposits each batch on its own through
  `deposit_material` and `band_key`, so batches merge by band as crafted ones do (two `good` lots become one
  batch at the weighted average). Axes left out keep the opening reading. Pass 1 refuses an axis the material
  does not declare (`...materials.hide[0].readings.hue`), a reading outside `[READING_MIN, READING_MAX]` and
  `units` of 0.
- `stock.items.<id>`: a number mints fresh units at the default tier; `{ "count": N, "tier": "<id>", "wear": w }`
  mints `N` units of that tier with `w` already spent on the unit in hand (`BandEquipment::stock_worn`; the
  config's 0-100 condition scale). Pass 1 refuses a tier the item does not declare (`...items.sled.tier`) and a
  wear below 0 or at or above that tier's `starting_durability` (`...items.sled.wear`).
- Export still writes bare numbers; wear and graded readings are not exported.
- A first band under `opening: false` with no stated `outfit` still gets the profile's default outfit (fresh
  sleds, traps, hide). A file that needs an exact stock sets `outfit: { kits: {}, materials: {} }`; under
  `opening: false` that outfit is exactly what the band carries and no window stays open.
