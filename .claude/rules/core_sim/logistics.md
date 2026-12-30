---
paths:
  - "core_sim/src/logistics.rs"
  - "core_sim/src/logistics_pass.rs"
  - "core_sim/src/logistics_commands.rs"
  - "core_sim/src/logistics_config.rs"
  - "core_sim/src/data/logistics_config.json"
  - "sim_ai/src/specialists/supply.rs"
---

# Logistics L1 (#1075) — holders, asks and gives; pooling retired

Design: `docs/plan_logistics.md`. Goods move between bands only by **delivery** — a leader band asks,
a giver gives — never by per-capita pooling. `balance_supply_networks` (`supply.rs`) now only forms
links and membership and opens the books; the exclusive system `logistics_pass::advance_logistics`
moves goods.

## The figures (`logistics.rs`, pure)

- **Enough is judged at two decimals, everywhere** (Ray's rule; `logistics.rs`, the one home:
  `GOODS_STEPS_PER_UNIT` 100, `round_goods`, `has_enough(have, need)`, `lack_units`, `lack_amount`, `lack_text`,
  `spare_units`, `passes_for`). Only the FINAL have and need of a comparison are rounded to a hundredth; the stock
  itself, a rate, wear and every term on the way stay exact (a pile of 0.3 wood in the open still wears). `lack_units`
  is 0 exactly when `has_enough`, so the shortfall and the bench's draw (`pass_is_affordable`) can never disagree.
  Readers: `shortfall`, `shortfall_before_bench`, `giveable`, `purpose_of`, the goal checks, `craft_suggestions`
  (whole shortfalls, passes, coming up), Auto's wait, `run_needs`, the offer's `shortfalls_for` and its `Short n`
  text (a shown lack is at least 0.01, printed at two decimals when under 0.1), a declared build's settlement, and the
  whole-unit clamps of put-in, fetch, queued moves and `supply_move`/`supply_fill` (`spare_units`). Not this question,
  left exact: food eaten, upkeep paid as a share, combat and wear. The draw takes `min(have, need)` and never leaves a
  pile below zero; under half a hundredth left after a draw may stay. Pinned by
  `logistics::tests::{the_shortfall_is_zero_exactly_when_the_draw_succeeds, two_decimals_judge_the_edges}`,
  `bench_parallel_orders::{a_queued_order_draws_at_two_decimals, auto_starts_at_two_decimals_*}`,
  `labor::material_settlement_tests` and `goods_weathering::a_pile_under_a_unit_in_the_open_still_wears`.
- `forecast = stock + net x look_ahead_turns`; `short = ceil(use x safety - forecast)` on the raw
  (possibly negative) forecast. A kit is short `ceil(needed_now - forecast)` (`needed_now` is
  `hands` for a band with a leader; see `kit_needed_now` below), but its forecast is **not**
  `net x look`: it is stock, less the whole items that BREAK within the look-ahead
  (`BandEquipment::breaking_within` - the ledger's own wear step run on a clone, one turn's wear at a
  time, so a worn item is still in hand until its durability runs out), plus what its own bench
  finishes by the look-ahead's end. `GoodInputs.breaking` and `GoodInputs.coming` carry them; the stores
  row's `forecast` and a kit's `giveable` burn use them. `runout` stays on the fractional `net`.
- **`coming` is the units the bench still owes, not the per-turn rate run on** (`logistics_pass::coming_units`):
  `min(own per-turn output x look, own units still owed)`. Per-turn output (`bench_output_per_turn`,
  `BenchOutput`) caps one turn only, so one crewed order for 1 spear that takes 2 turns would add
  0.5 x look and hide a shortage. Units on orders for other bands are not this band's own: a Neighbour
  order's units, and the units an agreed request takes off any other order (`BandFacts.for_others`, the
  brief's accepted requests via `BenchBrief::made_for_others_by_item`), are left out; units on a
  tribe-row order stay the band's own. `net` (row display, runout) keeps the per-turn rate over every
  order. The shortfall, the stores row's forecast and `want_stock` read `coming`; `giveable` and the
  chief's sizing read stock and `breaking` only.
- **Finished kit waiting on the bench is not short** (`GoodInputs.parked`, from `craft_suggestions::parked_units`):
  a finished unit sits on `BandBench::finished` until `deliver_bench_output` stocks it at the top of the next turn,
  so the published frame holds it in neither the stock nor `coming`. The shortfall, `short_before_bench` and the
  forecast count it as stock, less the units agreed for other bands (which come off the parked units first); the
  stock shown stays the real stock. A material has no such gap: its output goes straight into the store. Pinned by
  `core_sim/tests/logistics_split_links_and_kit_need.rs::a_unit_finished_this_turn_and_parked_still_covers_the_short`.
- **`short_before_bench`** (`shortfall_before_bench`): for a kit `ceil(needed_now - (stock - breaking + parked))`
  on the same two-decimal rule as `short`, floored at `short`; for any other good equal to `short`
  (a material's bench output is netted through `committed`). Always `>= short`.
- Urgency: Hungry (food runout <= `starving_turns`, or stock under a turn's use), Slipping, Routine.
- Status, first match wins: Hungry, Short, BelowGoal, HelpsGrowth, Spare, Unused, Falling, KeptUp (wire codes 0 to 7: HelpsGrowth is 7, appended).
- `giveable`: a leader keeps its goal (a kit `max(goal, hands)`) plus `max(0, -net x look)`; to a Hungry
  asker a leader keeps only `use x safety`. A leaderless giver keeps `(kit ? hands : use x safety) + burn`.
- The pass re-caps every queued move at carry time (`QueuedMove.kind`, `QueuedKind::{Fill, Move}`) by `giveable` (at the receiver's urgency) of the stock the Book then holds: a fill for every giver, a move only from a leader giver, so two queued gives from one giver cannot take more than it can spare. A move from a leaderless giver stays capped by stock alone.
- `apply_supply_move` / `apply_supply_fill` clamp at queue time too, so a figure shown as coming is what arrives: the giver's stock
  less what is already queued out of it (the stock handed to `giveable`), and its pack (`band_carry_capacity` less the `unit_load`
  of everything already queued out, `queued_pack_load`) through `pack_fit`, the arithmetic `Plan::plan` also uses. A move that
  fits no more answers `Band N can carry no more this turn.`; a fill nets `coming` off `short` first and refuses when the need
  is already on its way.
- Asks are ordered Hungry first, then by purpose tier (`purpose_tiers`, "Committed inputs and purposes" below),
  then people going without, then urgency, runout, camp position, band id (a band number never decides who is
  served: two camps swapping numbers serve alike).
- `band_goods` (`logistics_pass.rs`) is the one function the pass AND the snapshot's `storeRows` read:
  food use is the forward demand (`snapshot::population::band_food_rates`), fodder use is
  `max(need, drain)`, material use is `material_draw` plus the bench's intake, kit use is wear /
  starting durability ("Made and used, by source" below). A kit's
  hands come from `kit_hands`: **what the band's work would use against an unlimited shelf** — the
  per-item units of `staffing::work_kit_plan(..).item_units` (the leader plan, or the leaderless plan for a
  band with no leader, picked by `staffing::band_work_kit_need`, the one function the outfitting window's
  `refresh_band_work_kit_wants` also reads) — not the crews the deal seats at the current kit. The keepers' tool (hoes for a tilled patch, from the rung's `pool_toe`) is in the plan too
  (`staffing::keeping_tool_units`, over a shelf `stock_keeping_tools` stocks), so the first pass, before the turn has struck
  any keeping bill, already holds those units back from `giveable` and from a tribe store's put-in. The settled
  take/keeping tool lines stay as a per-item floor (`max`), and a declared build's line (levied builds
  included) is added, since the plan stages no builders. The pass strikes the plan once per band per turn
  and stores it in `WorkKitHands` (derived, not saved; refreshed at every recapture) for the snapshot's
  `storeRows`, so the row and the ask read one figure.
  **A band with no leader is short of kit only for people really going without** (`GoodInputs.needed_now`,
  struck by `logistics_pass::kit_needed_now`, which `world_hands_over` and the snapshot's stores rows both
  call). The plan deals the whole pool to the rows, so it counts builders, crafters and people who would
  have to leave a job; `needed_now` is, per item and never above the plan: the tool lines of people at
  work now (a pool's, a site's and a declared build's `required` whole, a build with no builder seated
  counting nothing; a take row's `min(required, units for the hands present on the row)`, since
  `required` is struck at the crew the row was denied; the warriors' weapon line as it stands), plus the
  idle people (`BandWorkforce::idle`) who would work a job if they had the kit - the part of the plan
  still unmet, item by item in item-id order, each unit taking `workers_per_unit` of the idle people
  left so no idle person counts for two rival kits. `shortfall`, `purpose_of` and so `people_without`
  read `needed_now` (`build_hands` is then the counted builds); `giveable`, goals, the published
  `StoreRowState.hands`, the chief's sizing and the outfitting window keep reading the plan, and a leader
  band's figures are unchanged. Forecast, breaking and bench output are untouched, so gear about to break
  and gear being made still count.
  Pinned by the `logistics_pass::tests` leaderless-kit tests and
  `logistics_split_links_and_kit_need::a_leaderless_bands_kit_short_is_what_its_work_would_use_not_what_is_seated`
  (that band is all idle, so its short stays the whole plan).
  The larder has two names: its good is `components::FOOD` ("provisions", the `StoreRowState.good` and the
  `band_goal` token the client sends) and its order is filed under `keep_on_hand::FOOD_KIND` ("food"). The
  materials set takes the order keys that are not `keep_on_hand::is_row_kind` (food, fodder), so the food
  order is never a material row; `allocation.goals` holds only goods with no order, `band_goal` routing
  `provisions`/`food`/`fodder` to the order (`logistics_commands::good_key`, `order_kind`).

## Committed inputs and purposes (#1079)

- `GoodInputs.committed` (a material only): `max(0, bench draw + declared builds' remaining piles -
  what the queue itself makes)`. The bench draw is `systems::queue_material_needs` (the walk
  `queue_material_shortfalls` uses, gross of stock); the piles are `craft_suggestions::declared_build_piles`
  over `systems::remaining_build_materials`, which reads the world's real road and tile-improvement
  registries so a half-laid road owes only the rest. A non-kit shortage is `asked_use x safety + committed`;
  `giveable` holds `committed` back; a material with `committed > 0` has a row and is never `unused`.
- **Fodder is short only when a pen goes without it.** The labor pass stamps `LaborAllocation.last_pen_fodder_need`
  (the penned part of `last_fodder_need`, which also counts tamed herds). A tamed herd is never starved by its gap
  (`pen_fed_fraction` is not written for it), so with no pen gap the fodder row's `asked_use` is 0: never short, never
  asked for, no fill target, and it does not hold back `giveable`; its shown use/net/runout are unchanged and its status
  reads `HelpsGrowth` (food group, shown use > 0, asked use 0), ahead of Spare and Unused: a herd is eating the stock, so it never reads spare, though `giveable` still holds nothing back and a neighbour's pen can be supplied from it. With any pen gap the whole need counts as before.
- **Shown vs asked.** `use_per_turn` / `net` are what the row SHOWS (the builds' last draw and the bench
  included); `asked_use` / `asked_net` are what shortfall, giveable, urgency and the default goal read,
  without the builds' draw (`last_build_material_draw` holds only `allocation.builds` entries, levied ones
  included) and without the bench, since `committed` carries both needs whole once. A rate would ask
  past the end of a queue. The ask's runout reads a third figure, `GoodInputs.ask_runout_net`: work less
  the standing draw, the builds' draw included, the bench left out.
- **Purposes.** `Purpose { WorkGear, ArmyGear, Build, ComingUp, MilitiaGear }` and `purpose_tiers` order both the craft
  suggestions (`craft_suggestions::rank_of`: a suggestion ranks at the smallest tier among its lines, keyed by
  the people going without over the lines at that tier) and the asks (`priority_order`: hungry floor, tier,
  people going without). `SupplySource::purpose` names a line's purpose. A kit row short for the militia and
  for work (or the army) alike ranks at the smaller of the two tiers (`purpose_of` reads
  `GoodInputs.militia_hands`); short for the militia alone it is `MilitiaGear`.
- **The militia's weapons are the band's need** (#1077). A band's militia is a setting, not a labor row, so
  `battle::militia_weapon_need` strikes its need by the muster itself (`muster` over `camp_weapons`, never a
  second copy of the rule): `draw` (units per item the militia draw: the muster with the militia less the
  muster with none), `short` (militiamen no weapon arms, equal to the published `militiaShort` for a band
  with no garrison) and `floor` (units away with posted parties + the army's draw + the militia's draw, per
  item). `kit_hands` makes `hands` at least `floor` by `max` (never a sum with the work's hands) and adds
  `short` on `army_weapon`; `kit_needed_now` does the same for a band with no leader, so `giveable`, the
  tribe-store put-in, the asks and the rows follow with no special case: a band never gives away or stores
  a weapon its militia needs. The militia's own part is `KitHands.militia` (`militia_hands`), kept apart as
  `army` is. `KitHands.issued` does not include it (weathering is unchanged: militia weapons are spare and
  wear in the open). The need reaches the lists as `SupplySource::Militia` (one line: `army_weapon`,
  `required` = short + clubs drawn, `filled` = clubs drawn), skipped by `kit_hands` and `kit_needed_now`
  so it is counted once. Militia 0 is no need; lowering it frees the weapons on the next pass. A mustered
  hunt-turn pass carries no militia line (the standing pass's is kept by the larger-of-passes rule).
  Missing weapons come from open stores first ("Open stores give first" below).

## Made and used, by source (#1156)

`GoodInputs.made` / `used` (`Vec<GoodFlow { source, amount }>`) split the shown figures; only sources
above `NO_FLOW` are listed, in the order below. On every row `sum(used) = use_per_turn` and
`sum(made) - sum(used) = net` (`core_sim/tests/goods_flow_wire.rs`).

| Good | `made` | `used` |
|---|---|---|
| Food | `work` (steady income) | `people` (forward demand) |
| Fodder | `work` (last hay inflow) | `herds` |
| Material | `work` (`last_yields`), `bench` (`bench_made_rate`) | `bench` (`bench_input_rate`), `upkeep` (`last_material_need`), `roads` (`last_road_material_bill`), `builds` (`last_build_material_draw`), `weather` (`GoodsWeather` line, last) |
| Kit | `bench` (`BenchOutput.shown_per_turn`) | `work`, `fighting`, `weather` (last) |

- A kit's `fighting` is `BandEquipment::battle_wear_rate` over the durability and `work` the rest of its
  wear (`crafting.md`, the wear window). Hunting spends the same strike quantum and is `work`.
- A material only the bench makes or takes has a row. It asks for, gives and moves nothing
  (`asked_use` and `committed` are 0 for it); a leader band's default goal for it is 1, as for any
  material row with no use.
- The shown bench flows leave out the hands each order lends to a hunt (`BandFacts.bench_lent`, the
  snapshot's muster plan; empty in the pass and the command path, which act on no shown figure): the
  material rates, and a kit's `made`, `net` and shown runout (`BenchOutput.shown_per_turn`, at the
  order's `ratePerTurn`). A kit's `coming` and asked figures count the stamped crew.

## Stock warning levers

`stock_warning` (`danger_turns`, `warn_turns`, `ring_turns`, in turns of run-out) is published once per
world as `SubsistenceSection.stockWarning` for the client to mark rows with. Shown only: no sim rule
reads it. Required in the file, finite, above 0 and strictly ascending.

## Make requests (#1079 part F)

- After steps 3/4 the pass routes each chief's unfilled kit ask (`route_requests`): `left = want - got` (a unit
  delivered this pass is already in `got`), capped so stock + left never passes an explicit goal. ONE maker per
  (asker, item) per pass: last turn's maker while it still has an order for the item or can draw one (room not
  required), then benches that start by themselves (a chief's, or auto-craft on), then closest, camp position, band
  id. A new maker is a chief band or a leaderless one (a human people's too), with a known recipe, an item
  drawable from its own stock, `bench_has_room`, an idle hand (published idle + `spare_crew_total`) not already
  spoken for this pass, and not short of the item for its own people. A hand is spoken for by each of last pass's
  requests on the maker's brief still being asked (`hands_spoken_for`), so reusing the sticky maker adds nothing.
- The request is a `MakeRequest` on the maker's `BenchBrief.make_for`; `hands` / `keep` are filled for every
  requested item. A request to a self-starting bench (a chief's, or an AI people's leaderless one with auto on) comes
  off the open ask the player sees; one to an AI people's leaderless bench with auto off does not. Last pass's
  `make_for` is read before it is replaced (sticky maker, delivery).
- **A human people's leaderless bench never gives or starts anything by itself** (`leaderless_bands_answer`: an AI
  people's leaderless bands answer chiefs' asks, a human people's do not - one fact read off `FactionRegistry`, no
  setting, no verb). Such a bench is still a candidate maker, ranked after self-starting benches, but its request
  carries `MakeRequest.accepted`: true only while its bench holds an order whose units `bench_orders_for_askers` shares
  to that asker (the player's order, split over last pass's requests as the snapshot split them), or it agreed last pass
  and the unit waits parked or on the shelf above `keep` (`Agreements`). Every other maker's requests are accepted.
  Only an accepted request comes off the open ask, shows as `making` / `makerBand`, holds a hand (`hands_spoken_for`),
  counts in `made_for_others`, is delivered (`Plan.making`; step 4's `GiveFrom::MadeToOrder` delivers only those units,
  never the band's other spares) and is sticky; an unaccepted one only puts an Asked line on that bench's Make next. Auto
  never queues for an asked line there (`band_suggestions_and_offers` reads no asked lines for such a band); the player's
  own order for the item is worked by the normal rules and published `forBands`.
- Delivery: `fill_ask` lets the maker give an item it was making for the asker down to `keep` for those units,
  ignoring its own spare goal (`Plan.making`).
- **A chief's gear need is the committed lack alone** (`chief_gear_sizings`): the lack his jobs have, less the spares
  neighbours would give, capped at an explicit goal. Hands the unlimited-shelf plan would like to equip beyond that
  lack are `spare` (`max(kit goal, brief hands) - live`), made only when nothing is needed or asked for. Counted as
  need, they put orders on the bench for crews the deal never seats (sleds for wood sites with nobody on them), and
  those orders move hands between rows until the band is over-committed and the settle trim takes the levy's guards.
  Pinned over 20 turns by `core_sim/tests/war.rs::a_camp_battle_at_home_leaves_the_guards_row_at_its_want`.
- Maker side: a chief's bench sizes a Neighbour order from the request (`chief_gear_sizings`); a leaderless bench
  gets a `SupplySource::Asked` line (ranked by the request's purpose and people, after its own at the same rank), so
  Make next shows it and, for an AI people's bench, auto-craft queues it at Low (spare-hands-only). A line's `filled` is what the band holds
  beyond `keep` (the figure delivery gives down to, never `hands`). `auto_craft::sync_neighbour_orders` sizes that
  order to the live request, less the parked units and the units on the shelf beyond `keep` (never under the items
  in flight), and removes it when nothing is asked or in flight; the band's own going without turns it into a Need
  order at Normal.
- `making` / `makerBand` on the asker's stores row are read off every band's brief by `making_for`.
- `coming` / `leaving` on a stores row are the viewer's OWN queued moves into / out of that band (`queued_figures`, stamped in the
  capture only for a band of the viewer's faction), so they show at once on the recapture after the command and read 0 once the
  pass drains the queue. A receiver with no row for the good gets a name-and-group row (`arriving_row_state`). `short`, `status`,
  `give*` and the open asks stay gross: the client nets `coming`. `LogisticsState.queued` was already saved, so the save format is unchanged.

## Links

`supply::form_links` is the one link rule: `balance_supply_networks` calls it each turn, and
`supply::rebuild_supply_links` calls it off the world at the end of `split_band_from_parent_with`, so a
band split off this turn (same hex, a full tie) is linked to its parent before End Turn — the capture
publishes the link and `supply_move` / `supply_fill` accept it. The rebuild writes the membership only: no
`last_food_miscounted` reset, no books.

## The pass

Order inside `advance_logistics`: queued moves, open-store fetches (below), chiefs' asks (closest chief giver first), an AI people's
leaderless bands' fills (a human people's leaderless bands deliver only the kit made to order), open asks with snoozes, route counting and the books, then deliveries.
It runs after the fauna/graze systems (exclusive-system ambiguity edges) and before `advance_roads`.
Deliveries go only between same-faction bands in reach, carried by the sender's porters
(`carry::band_carry_capacity`), each unit weighed by `logistics_pass::unit_load` (a material at its
roster weight, `carry::material_weight`; a kit item at `item_carry_weight`); each books
`TransferCause::Delivered` (wire code 12) on both bands with the counterparty named. Equipment
books a crossing keyed by its item id with no rating (its condition rides its batches); like a
material it has no food/fodder ledger arm. `Pooled` stays in the enum for the wire
and old saves; nothing writes it.

## Goals, commands, save

Goals live in `LaborAllocation.goals` (units) or a `BandOrder.target` (turns, food/fodder); leader bands
only. Verbs: `supply_move`, `supply_fill`, `supply_not_now`, `band_goal`, and `store_goal` (a tribe store's goal, below)
(`logistics_commands.rs`). `SimState.logistics`
carries the snoozes, queued moves and the open asks. The battle wear window behind `fighting` is saved
on the equipment ledger (`SAVE_FORMAT_VERSION` 126; the weather lines took it to 138).

## Wire

`PopulationCohortState.storeRows` / `openAsks` (own bands only). The `supply_answer_for_me`
verb is retired (command field 113 is reserved).
Appended by #1079: `StoreRowState.committed`, `making`, `makerBand`, `coming`, `leaving` (that order), `BenchOrder.purpose` and
`forBands` (`BenchOrderFor { bandId, units }`), and `CraftSuggestionSource.askedBand` with kind word `asked`.
`StoreRowState.shortBeforeBench` is appended after `leaving` (the units short if the band's own bench made
nothing; derived, not saved).
`StoreRowState.made` / `used` (`[GoodFlowState { source, amount }]`) are appended after
`shortBeforeBench` (native keys `made` / `used`, each `[{source, amount}]`), and
`SubsistenceSection.stockWarning` (`StockWarningState { dangerTurns, warnTurns, ringTurns }`, a
once-per-world baseline like `characteristicBands`; native key `stock_warning`) at the section's end.
`poolingSteadyNet` is retired (`deprecated` in the schema); the food runway has no pooling term.

## AI

`sim_ai` `Supply` duty: each own leaderless band with a short good **and at least one pooling link** gets one `supply_fill` per turn, most
urgent first (`apply_supply_fill` refuses a band with no link: "no band is within reach"). Chiefs' asks need no code (an AI people's leaderless bands answer them in the engine). The same duty **levels
food per head** (stands in for the retired pooling, `supply.level_food_per_head`): per network of directly
linked own bands, each band's target is `network food x its people / network people`; receivers (any band,
largest per-head deficit first) are filled by directly linked leaderless givers (nearest, then lowest id)
with whole-unit `supply_move`s of at least `supply.level_min_units`. One standing proposal per receiver,
intent `supply:level:<to_band>`.

## Config files

| File | Keys |
|---|---|
| `src/data/logistics_config.json` | `look_ahead_turns`, `starving_turns`, `safety_turns` (food, fodder, material), `default_goal_turns_material`, `kit_wear_per_turn`, `bench_lead_turns`, `not_now_turns`, `stock_warning` (`danger_turns` 2, `warn_turns` 6, `ring_turns` 12), `purpose_tiers` (`work_gear` 0, `army_gear` 0, `build` 1, `militia_gear` 2, `coming_up` 3: smaller is served first), `weathering` (`gear_open_life_turns` 60, `material_open_life_turns` per material, 0 = never). Workbench kind `logistics`, env `LOGISTICS_CONFIG_PATH`. |

`supply_network_config.json`'s `throughput_per_turn`, `friction` and `min_transfer_fraction` fed the
retired pooling and are removed; the file now holds the link reaches and the books. The rung field
`friction_multiplier` (`intensification.rs`) is still parsed but nothing multiplies a friction by it.

## Goods left in the open wear out (#1077)

Design: `docs/plan_logistics.md` §5.1/§5.2. `weathering::weather_goods` (exclusive, Population stage,
after `battle::resolve_battles`) wears a band's idle goods. Ray's rule: the gear that isn't being
used and not stored, wears out.

- **In use is what is really issued this turn**, never what the unlimited-shelf plan would like.
  Spare gear is the live units less `KitHands.issued` (the settled `filled` of every take row, pool,
  keeper and build line, warriors and scouts being rows) and less the bench tools a seated crafter
  holds (one unit per seated crafter on an order whose craft the tool bounds); an idle bench tool is
  spare like any other. **A soldier's weapon is in use, whichever weapon it is**: the Warrior row's
  own line (it asks for `army_weapon` and reads every live unit as filled) is left out of the issue,
  and `battle::army_weapons_in_use` stands in for it - the muster's own draw (warriors first, best
  weapon first) over `camp_weapons` with no militia - taken from the units no work row holds, so a
  unit is never counted twice. **The militia are not in use**: they pick a weapon up only in a fight,
  so weapons kept for them are spare and wear in the open, though the band still never gives them away
  or puts them into a tribe's store (they are in `hands`, not in `issued`). Stationed garrisons carry their own
  weapons and are not read from the camp's shelf. Spare materials are the whole stock. A band with idle people, spears on the
  shelf and nobody hunting weathers those spears. A travelling band is no exception: what it carries
  unused wears, and it has no shelter unless a store of its own lies in reach where it stands.
- **Shelter.** A standing goods store (`goods_stores:storehouse`, `holds: goods`) the band may use
  within reach takes goods up to its `capacity` (carry weight), the shortest open life first, then
  id, gear and materials together; whole units of gear; a good that never wears (life 0, stone)
  takes no room. Sheltered goods stay in the band's own stock (a ledger line, not a move). What does
  not fit weathers: gear loses `open x durability / life` condition a turn, charged to the tail of
  the issue order at that batch's own tier durability, so a 140-point tier lasts as long as a
  100-point one; a material loses `open / life` of its stock.
- **A bench tool stays with its band** (#1077): an item that bounds a craft line (`EquipmentConfig::
  is_bench_tool`: loom, tanning frame, bone awl, billet, carpenter's bench - read off the roster, no
  list of names). `giveable` reads 0 at every urgency (`GoodInputs.bench_tool`), so the pass never puts
  one into a tribe store nor gives one to a neighbour; a player's own `supply_move` of one still works
  (the clamp is the stock). No storehouse shelters one, the band's own included, and it takes no room;
  it wears idle in the open at `weathering.bench_tool_open_life_turns` (**120**) while one in use at the
  bench wears by its work. `store_goal` for one is refused ("A storehouse does not take bench tools.";
  `clear` still clears an old goal). The storehouse saving (`goods_a_new_store_would_shelter`) and the
  storage lesson's lost weight leave bench tools out, so tools alone make no storehouse proposal. What a
  long move cannot carry still goes into stores (`goods_cache`).
- **Lives** are config: `logistics_config.json` -> `weathering` (`gear_open_life_turns` **60**, `bench_tool_open_life_turns` **120**,
  `material_open_life_turns` per material: hide, fibre, cordage, leather and the crops 60, wood,
  timber, hurdles and bone 240, stone 0 = never; every material is named, validated at boot against
  `materials.json`). Opening values, playtest dials, all Workbench rows. Ten idle spears lose one unit
  every six turns at the shipped values.
- **One record, saved.** `GoodsWeather` (resource, in `SimState`, `SAVE_FORMAT_VERSION` 138) holds
  per band the weather lines (`lines`: sheltered, open, lost per good), the weight lost
  (`lost_weight`), what each store sheltered (`stores`) and what a long move really lost
  (`moved`: written at the departure after that turn's rot pass, carried through `weather_goods`,
  credited to `storage` and emptied by the NEXT turn's rot pass, so once). The stores row's `weather` flow, `sheltered`
  and `open` and the wire's `goodsWeathering` read it, so a loaded world's first frame equals the
  saved one's.
- **Wire.** `FlowSource::Weather` (word `weather`) is the last `used` source of a material or kit
  row. Weather is in the shown use and net but not in the asked figures, never makes a good short,
  never counts toward `unused`, and does not shorten the runout (it takes a share, so it never
  empties a stock); it is never in `band_wear` or the breaking forecast.
- **Teaching.** `storage_practice` is fed the rot, plus the food a long move really lost, plus the
  weight lost to the weather and to a long move times `knowledge.storage_lesson_goods_weight`
  (**5.0**, `intensification_ladder.json`), under the same per-turn cap. Food and goods put into a
  store teach nothing.
- **The storehouse** is the `goods_stores` tile branch (verb `stow`, unlock `storage`, build work
  60, upkeep 0.5 work per turn, decay 2 a turn after 3 grace turns).
  `demographics_config.json` -> `keeping.fixed_stores` gains `holds` (`food` | `goods`); a goods
  store has no preservation entry, capacity **200**. Pit and granary criteria (settlement, tribe
  proposals) read `food_store_spec` so a storehouse never counts.
- **A store that is not kept falls in, and keeps its contents until it has.** `TileImprovement::
  upkeep_demand` reads the bill by the job built (`interpolate_built`), not the credit earned: an
  `on_completion` rung (pit, granary, storehouse, monument) that has slipped below its top still owes
  its keeping, so it keeps falling to the base of its rung instead of stalling half-fallen. A
  `food_stores`/`goods_stores` store keeps all it holds (food and goods) through the fall, takes
  nothing new and shelters nothing, its owner in reach may still eat from it, and when fully fallen
  in all of it is lost with one `store_lost` feed line. `TileImprovementState.turnsUntilLost` counts
  from the first unkept turn (grace left plus decay through each rung's own span); a pit left on its
  first unkept turn reads 3 + 20 = 23 and counts down by one a turn to the real loss; `-1` when kept,
  empty or not the viewer's. `TileImprovementState.slipped` (appended last, every viewer who sees the row,
  `repair::is_slipped` off `peak_rung`) is true for an improvement finished once and holding less now,
  so an empty falling-in store is told from one being built.
- **A long move puts its shed into stores first** (`goods_cache::plan_cache`, one pure plan read by
  the departure and by the `longMoveStores*` forecast; `band-carry.md`). Food put away books
  `foodIntoStore`, real goods book `into_store` / `from_store` crossings (wire causes 13 / 14).
  Only the store's owner takes its goods home (a ward's shared stores are not another ward's), and
  only a band that is not travelling, so a departure never bounces its cache back.

## Who owns a store (#1077 stage 2)

- `TileImprovement.owner` is `Option<StoreOwner>`, `StoreOwner::{Band(BandId), Tribe(TribeId)}`
  (`tile_improvement.rs`); `owner_band()` and `owner_tribe()` read it. `store_goals` (good to
  units) sits beside it, empty until a tribe sets one. **`TileImprovement::set_owner` is the one
  place an owner changes**: when the owning tribe changes or goes (another tribe, a band, none, the
  sweep that drops a gone tribe's claim, a capture) the goals are cleared with it; the same tribe
  keeps them.
- A store a tribe levy row places is the tribe's from its first work. A tribe work added on a
  member's existing store of the same people makes it the tribe's, goods staying in it. Stopping
  the work leaves it the tribe's.
- A tribe-owned store is no band's second larder: `owned_stores_in_reach`, the settlement
  stage and food readings, `store_build_fraction`, the weathering shelter, the deposit, the
  goods-home return and the published `hasStoreOwner` / `storeOwnerBand` / `storeInReach` all read
  `owner_band()`, so they skip it.
- `deposit_into_stores` clears an owner that is gone or of another people (a band no longer
  resident, a tribe no longer in `TribeRegistry`), then an ownerless store is taken by the lowest
  `BandId` of its people crewing it.

## Open stores give first (#1077 stage 2)

- **A store is open** when it holds something and no one with a claim is near: a tribe-owned store
  of a standing tribe of the same people (it serves that tribe's members only); an ownerless store, or
  one whose tribe no longer stands (every band of its people); a band-owned store whose owner is gone,
  or whose owner and city wards have no camp within `reach_tiles` of it. A store its owner (or a ward of
  its city) is near is closed to everyone else. One function reads it everywhere:
  `fixed_store::open_stores_over` (the pass reads it through `open_stores_in_world`, the capture through
  the scene it already built), and `may_fetch_over` is the one test of who may draw: same people, member
  of the tribe for a tribe store, camp within the store's reach of it.
- **A store's reach is `fixed_store::StoreReach::serving`, the one answer** to "how far does this store
  serve this band". A tribe's own store serves a member of that tribe at `reach_tiles_in_tribe` (5,
  `SupplyNetworkConfig::tribe_store_reach`, no road or messenger widening); every other store (a band's
  own, a city ward's, one a non-member or a walked-away owner's people use) serves at `reach_tiles` (3).
  Read for a tribe store by `may_fetch_over` / `fetchable_over` (and so `openStores`, the fetch commands
  and `supply_move ... store`), `put_into_tribe_stores`, `weathering::shelter_in_tribe_stores` (and with
  it the storehouse saving and the storage lesson that count that shelter), and the tribe's offers
  (`tribe_proposals::tribe_store_with_room_in_reach` and `tribe_store_under_way`). It stays `reach_tiles`
  for a band's own store (`owned_stores_in_reach`: pits' preservation, the long move's cache), a city's
  ward stores, where a new store may be sited for a member (`store_site`), who may work on or keep a tribe
  work (`tribe_levy`), and `settlement::tribe_store_credit`. A put-in or fetch carries no cost for
  distance: it is paid in the carrier's pack load, so one at 5 tiles costs what the same move between
  two members 5 tiles apart costs. Members share a store nearest first, whatever the reach.
- **`storeLifeLeft`** (`TileImprovementState`, native `store_life_left`) is how much of its life a falling-in
  store has left, `0..1`, measured by **position, not turns spent**: `fixed_store::store_life_left` = the turns the store
  would last from where it stands, wholly unkept and past its neglect grace, over the same walk from whole at
  the rung its fall began from. Both walks use the whole bill unpaid, so the shortfall cancels and a store kept
  for a turn (its `neglect_turns` resets) and abandoned again reads where it stood. It reads 1 for a whole
  store and falls monotonically to 0. One measure where `buildFraction` runs down twice for a granary. The
  origin is `TileImprovement.fell_from`, set to `peak_rung` when the improvement first slips below its top,
  kept while lost rungs lower the peak, and cleared when it stands whole at its peak again (a repair or a
  build finishing); it is saved with the improvement (`SAVE_FORMAT_VERSION` 142). -1 wherever
  `turnsUntilLost` is -1 (kept, empty, another people's).
- **Step 2b of the pass** (`fetch_from_open_stores`, after queued moves, before any ask): each band
  short of a good takes it from the open stores in its reach, nearest first, before a neighbour is
  asked. The draw is carried by the fetcher (the pack comes off its carry like a delivery), takes the
  store's real batches with tier, wear, readings and food ages kept, and books
  `TransferCause::FromStore` on the fetcher's ledger with the store tile on the crossing
  (`TransferCrossing.store`). Food crossings close the larder identity as `transferReceived`. A
  neighbour's stock is left alone for what the store covered.
- **A short militia is armed from the open stores first** (`arm_militia_from_open_stores`, the first
  part of step 2b). Any weapon a militiaman may hold arms one, so a band whose militia is short
  (`MilitiaNeed.short`, one weapon per militiaman the shelf does not arm) takes up to that many units
  of ANY such weapon before its ordinary shortages: the best for the militia first
  (`battle::militia_weapon_order`, the muster's own pick: highest defence worth of the item's default
  tier, ties by item id), the nearest store first, within the fetcher's carry. Each unit fetched
  comes off the band's `army_weapon` (club) shortage and its stock ask, so nothing is asked for or
  fetched twice. A unit fetched this way is `Book.kept` for the pass: never given to a neighbour
  and never put into a tribe store the same turn; the next turn's muster arms it, so no ping-pong.
  A weapon the player's queued move or fetch delivers in step 2 counts the same way
  (`Plan::count_toward_militia`: off `militia_short`, the club shortage and the stock ask, and kept),
  except what covers a work shortage of its own item. Neighbours are still asked for clubs only.
  `supply_fill` does the same before its own store draw (`world_militia_fit` gives the short and the
  order) and first subtracts the militia weapons already queued to the band, so pressing it twice
  queues nothing twice. Pinned by `logistics_open_stores.rs` and
  `logistics_tribe_stores.rs`.
- **`supply_move` names a store as the source**: `supply_move <faction_id> store <x> <y> <branch>
  <to_band> <good> <amount>` (`SupplyMoveCommand.store`, `SupplyStoreSource { x, y, branch }`; the band
  form is unchanged). The move queues as `QueuedMove.store`, is clamped at queue time to what the store
  holds and the taker's pack, shows as `coming` at once, and is executed in step 2 by
  `deliver_from_store`. Refused in words when: no store of that branch stands on the tile, it holds none
  of the good, it is not open to the taker (the text says someone with a claim is near or it holds
  nothing), the taker is not the viewer's, or the amount is nothing.
- A fetch's `held` is net of the fetches already queued out of that store (as `open_stores_for`
  reads it): two fetches are never promised the same goods, and the second is refused with "holds no".
- **`supply_fill`** draws open stores first, then neighbours, for the rest of the shortage.
- **Settlement stage credit.** A tribe-owned store counts for the ONE member band in reach whose camp
  is nearest to it (ties: lower band id); a band-owned store counts for its owner as before
  (`settlement::tribe_store_credit`, read by the stage, city and leadership readings).
- **Wire** (append-only): `TileImprovementState.openToPeople`, `hasOwnerTribe` / `ownerTribe` (own
  people only); `StoreRowState.inStores` (what open stores in reach hold of the good for that band);
  `TransferCrossingState.hasStore` / `storeX` / `storeY`. Native keys are the snake_case.
- **Save**: `QueuedMove.store` and `TransferCrossing.store` ride the checkpoint (`SAVE_FORMAT_VERSION`
  138).
- Pinned by `integration_tests/tests/logistics_open_stores.rs` and
  `core_sim/tests/settlement.rs` (the nearest-member credit).

## A tribe's store takes what its members spare (#1077 stage 2)

Design: `docs/plan_logistics.md` §5.2. The mirror image of the open-store fetch, at the end of the pass.

- **Step 6b of the pass** (`put_into_tribe_stores`, after the open asks are struck and before the books and
  deliveries): for each standing store of a standing tribe of the same people
  (`fixed_store::tribe_store_sites_in_world`, empty or not; a falling store is left out and takes
  nothing), the members whose camp is within the tribe's store reach (`StoreReach`, 5) of it put in what
  they can spare. The
  planner is a pure read of the plan's books; `PlannedMove.put` names the store and the goods move
  in step 7 (`deliver_into_store`).
- **Order**: goods whose open life is shortest first (gear is `weathering.gear_open_life_turns`, a
  material its own life; a good that never wears goes last; ties by id), then members nearest the store, then band
  id. A food store has the one good, `provisions`. The member's own pack carries (`carry_left`).
- **What a member keeps**: a member with a chief keeps his goal (`giveable` at the routine urgency); a
  leaderless member keeps the default chief food goal in turns (`labor_config.band_orders.starting_target`
  for the food kind, times the band's asked use) and for goods what `giveable` leaves it. It also never puts
  in so much that the good would read short next turn (the same `forecast_good` the row is struck from,
  searched for the most stock that can leave).
- **Food** moves only in the classes the store keeps (`StoreSpec::holds`), the oldest lots first
  (`LocalStore::take_food_lots_where`), ages kept, and joins the store's contents. It is booked
  `TransferCause::IntoStore` out of the giver's larder with the store tile, so the larder identity closes
  through `transferSent` (the mirror of `FromStore` closing through `transferReceived`).
  Materials and gear leave the member's stock and ledger as their own batches, readings, tier and wear kept.
- **A store's goals**: `TileImprovement.store_goals` (good to units; food in units). Unset takes whatever fits;
  set is the most of that good the store holds (what the pass puts in is held plus put, never past it); 0 takes none.
- **No ping-pong**: a member puts in no good it was short of as the pass opened, asked for, was given or fetched
  this turn (the book's stock moved), and everything drawn this turn is already planned when the put-ins are,
  so a unit put in is never drawn the same turn. Pinned over 20 turns in
  `integration_tests/tests/logistics_tribe_stores.rs`.
- **`store_goal <faction_id> <x> <y> <branch> <good> <n|clear>`** (`logistics_commands::apply_store_goal`;
  proto `StoreGoalCommand` field 121, `CommandPayload::StoreGoal`, `value: None` for `clear`; logged and replayed as
  its text line). `good` is `provisions` (or `food`), a material or an equipment id. Refused in words for: no store
  of that branch on the tile; a store of another people; a store that is not a tribe's; a tribe that is gone; a tribe
  with no leader, acting or settled (`leaders::tribe_post_stands`, the tribe's own post, not its seat
  band's: a settled leader leaves the band's post empty); setting a goal for a good this kind of store cannot hold (a food store takes
  `provisions`/`food`; a goods store takes any material or equipment id in the rosters; the refusal says it "cannot
  hold" it); clearing a good that has no goal.
- **Wire** (append-only): `TileImprovementState.storeGoals` (`[StoreGoalState { good, value }]`, own people only;
  native key `store_goals`, each entry `{good, value}`).
- **Save**: `store_goals` rides the improvement (`SAVE_FORMAT_VERSION` 138).
- **Which stores a band may fetch from** is published, not re-derived by the client:
  `PopulationCohortState.openStores` (`[OpenStoreRef { x, y, branch }]`, own resident bands, nearest first; native key
  `open_stores`) is `fixed_store::fetchable_over`, the same `may_fetch_over` test `supply_move ... store` applies, and
  `fetchRoom` (native `fetch_room`) is the band's pack room for a fetch, `logistics_pass::fetch_room`: carry capacity less
  every queued good weighed by its own group (`group_of_good`), clamped at 0, the one function the command's clamp
  also uses. A store in `openStores` is accepted by the verb; one not listed is refused.
- A world with no tribe store has no site, so the step returns before it reads anything.
- **A tribe's goods store also shelters its members' own idle goods** (`weathering::shelter_in_tribe_stores`,
  inside `weather_goods`, after each band's own stores: a band uses its own store first, then its tribe's).
  The goods stay in the band's stock and stay its own (a ledger line). The room for them is the store's
  capacity less its real contents (`TribeStoreSite.room`), so **what was put in has the room first** and
  sheltered goods never stop a put-in. Members of the owning tribe with a camp within the tribe's store reach (5) of a
  standing store share it in one order: the shortest open life first, then the member nearest the store,
  then band id, then good id; whole units of gear; a good that never wears takes no room. A store falling
  in shelters nothing. The result is `GoodsWeather.stores` for the tribe store's key.
- **Wire**: `TileImprovementState.shelteredWeight` (appended, own people, a goods store) is the carry
  weight of what is sheltered there now; `storedWeight` counts it with the real contents, so what was put in
  is `storedWeight - shelteredWeight`. `turnsIfUnkept` (`fixed_store::turns_if_unkept`, the same walk
  `turnsUntilLost` counts down, at the whole bill unpaid; 33 a storehouse, 23 a pit) and `ownPeople`
  (the improvement is the viewer's people's) are appended likewise. A saved world needs no new field: the
  shelter rides `GoodsWeather.stores`.
- **No tile store of a member's own**: a member of a standing tribe proposes no pit, granary or storehouse
  through its chief or elders (and a leaderless AI member orders none, `sim_ai` `Food::build_storage`); the
  tribe leader proposes the next one (`leadership.md`). `sim_ai` approves the storage proposal that names its
  band (`Food::answer_tribe_proposal`, intent `tribe_store`).
- **Food in a member's larder is not sheltered by the tribe's pit**: the spoilage pass reads a band's own
  stores only (`owned_stores_in_reach`), so a member's larder rots at its own class rates; what it puts in
  the pit keeps at the pit's life.
