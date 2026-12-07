---
paths:
  - "core_sim/src/work_party.rs"
  - "core_sim/src/chief_proposals.rs"
  - "core_sim/src/build_gates.rs"
  - "core_sim/src/staffing.rs"
  - "core_sim/src/keep_on_hand.rs"
  - "core_sim/src/staffing_preview.rs"
  - "core_sim/tests/staffing_preview.rs"
  - "core_sim/src/take_claims.rs"
  - "core_sim/src/source_holders.rs"
  - "core_sim/tests/one_band_per_source.rs"
  - "core_sim/src/systems/labor.rs"
  - "core_sim/src/supply.rs"
  - "core_sim/src/labor_config.rs"
  - "core_sim/src/data/labor_config.json"
  - "core_sim/src/demographics_config.rs"
  - "core_sim/src/forecast_query.rs"
  - "core_sim/tests/labor_allocation.rs"
  - "core_sim/tests/work_party_caravan.rs"
  - "core_sim/src/systems/expeditions.rs"
  - "core_sim/tests/migration_mode.rs"
  - "core_sim/src/hunt_by_need.rs"
  - "core_sim/tests/hunt_by_need.rs"
  - "core_sim/src/roaming_skills.rs"
  - "core_sim/tests/roaming_skills.rs"
  - "core_sim/src/labor_commands.rs"
  - "core_sim/src/scenario/labor.rs"
  - "core_sim/tests/scenario_labor_tiles.rs"
---

# The work party — hunt, forage and extract are one model, and distance is a caravan

Design: `docs/plan_civilization_steps.md` §One work party. Engine: `core_sim/src/work_party.rs` (the
caravan's state and per-turn rule, the walk, the forecast, the pricing) plus the posting seam in
`core_sim/src/systems/labor.rs`, the assign-time seed in `bin/server.rs` and the compose-sheet query
in `forecast_query.rs`. **A deposit (wood, stone) posts a party by exactly the rule a patch does** —
see "The deposit web: the cargo is the material".

**A tile improvement's crew (`LaborTarget::Tile`, `intensification.md` -> "The tile kind") is the
fourth row kind and posts a party by the same rule**: `party_source_position` names its tile, a far
crew is a party, and the party carries no cargo (the row takes nothing; it only keeps). Nothing forks
for it.

## The labor verbs live in the lib, not the server

`assign_labor`, `work_priority` and `band_order` have their bodies in `core_sim/src/labor_commands.rs`
(`apply_assign_labor`, `apply_work_priority`, `apply_band_order`, re-exported by `command_seam.rs`;
the server's `handle_band_order` is the thin wrapper, and `apply_band_order` writes the success feed
line and restaffs the band itself). They return
`CommandRefusal::Refused { kind, reason }`. The server's `handle_assign_labor` and
`handle_work_priority` are thin wrappers: they convert the wire, call the body, and on `Err` write the
feed line on the kind the body returns. A scenario's `labor` section calls the same body, so a rule
added to either verb reaches both paths. `LaborRole::from_token` is the one role parser.

## Scenario section

The **labor** section of a scenario file (`core_sim/src/scenario/labor.rs`; the loader is
`scenarios.md`). `factions[].labor` is required (`[]` assigns nothing). Each entry is one replayed
command, externally tagged, keys named as on the wire, with `band` (the file's band id) in place of
`band_id`. Entries replay in file order after every outfit, through the seam above, so **fit is the
verb's own**: a refused entry stops the load at `factions[i].labor[k]` with the verb's text.
`forage_tile` is not an entry (a retired verb; `assign_labor` with role `forage` replaces it), and the
retired `policy` key is refused. **`fauna_id` and `herd_id` are scenario herd ids** (the `herds`
section's `id`), mapped to the runtime id before the verb runs.

| entry | keys | pass-1 refusals |
|---|---|---|
| `assign_labor` | required `band`, `role`, `workers`, `take_species`, `move_with_herd`; optional `target_x`, `target_y`, `fauna_id`, `species`, `floor`, `kit_id` | a band not of this faction; a target off the map, or naming one coordinate without the other; an unknown role; a kit not on the equipment roster; a `take_species` entry, or a forage row's `species`, not on the flora roster; a `fauna_id` the file's `herds` section does not declare (`labor[k].assign_labor.fauna_id`) |
| `work_priority` | required `band`, `level`; optional `target_x`, `target_y`, `herd_id`, `material`, `branch` | a band not of this faction; a target off the map; a level other than `high`, `normal`, `low`; a `herd_id` the file's `herds` section does not declare (`labor[k].work_priority.herd_id`) |
| `band_order` | required `band`, `kind`, `action` (`set`, `release` or `claim`); optional `target`, `priority` (a `set`'s two wire fields), `target_x` + `target_y` or `herd_id` (the one row a `release` or `claim` moves, a scenario herd id) | a band not of this faction; an action other than `set`, `release`, `claim`; a `set` missing `target` or `priority`, or naming a priority other than `high`, `normal`, `low`, or naming a row; a `release` or `claim` naming a `target` or `priority`, naming one coordinate without the other, naming a tile and a herd, or a `herd_id` the file's `herds` section does not declare (`labor[k].band_order.herd_id`) |

`band_order` is how a file hands one of the leader's rows to the player before assigning it: a
band with a leader holds a chief-owned food order that lists the rows it works, and `assign_labor` on a
listed row is refused ("<Band>'s elders keep food on hand ..."), so a file releases the row first
(`{ "band_order": { "band": "home", "kind": "food", "action": "release", "herd_id": "flock" } }`)
and the `assign_labor` after it is accepted. A release or claim of a row the chief does not list is
refused by the verb's own text and stops the load at `factions[i].labor[k]`.

A pool role names no tile: `{ "assign_labor": { "band": "home", "role": "roadwork", "workers": 3,
"take_species": [], "move_with_herd": false } }` is the keepers of every road the band keeps
(`RoadRegistry::kept_by`). A kit on a pool row is refused by the verb, as on
the server.

**Export** writes each band's rows in `BandId` order: an `assign_labor` per row (a staffed row's `workers` is its Max, `0` for none; a scouting row's is its range; floor, kit, committed species and `take_species` as stored; herds by scenario id), then a `work_priority` per row ranked off Normal. A band's orders are written as a `band_order set` (and a whole-kind `release` where the player crews the kind), a player row under a leader-owned kind is preceded by its row `release`, and the rows a leader lists are left out and noted. **The entries are ordered in two phases**: every band without a leader first (`BandId` order), then each led band's whole sequence (orders, releases, its own rows). Any command on a led band restaffs it and runs its chief's managing pass, which lists every source no band of its people holds yet. During the load that pass skips every source a file row names (`ScenarioLaborReservations`, `scenarios.md` → "The apply order uses the game's own turn-1 machinery"), so neither the order nor the number of led bands can get a row refused "already hunts". The two phases keep the file readable in replay order.

## The sim staffs every source from the player's floor (#871)

Design: `docs/plan_labor_at_scale.md` ("Decided"). Engine: `core_sim/src/staffing.rs`, applied at the
head of each band's labor pass in `systems/labor.rs`, restated by the command path through
`staffing::restaff_band`.

**A band whose hands come free during the turn is restaffed at the end of it.** A build that
completes or a bench order retired with its crew (`advance_crafting`) frees hands after the labor
pass staffed them, so `systems::restaff_freed_hands` runs first in the `Snapshot` stage, ahead of
the capture, and restaffs every resident band whose published idle (`BandWorkforce::idle`) is above
zero through the command path's staffing (`staffing::restaff_band_end_of_turn`). A band with no idle
hand cannot have had one freed and is skipped. The published `idleWorkers` is therefore what the
passes leave over the hands the band ends the turn with. The end-of-turn restaff skips the managing
passes (`manage_dig_rows`, `manage_food_orders`): they may drop a managed row, which would take the
turn's published yield with it, and the next turn's labor pass runs them at its head. It writes only
rows' crews, build crews and bench crews, so the turn's takes, yields and crafting do not move.

**A forage, hunt (not a need row), extraction, tile-improvement, band-improvement or Roadwork row's
`workers` is the sim's answer**, not the player's. The player states a **Max** (`LaborAssignment::max_workers`;
`None` = no Max) and the **floor** the row already carries; each turn the sim zeroes those rows'
hands and refills them. `LaborTarget::is_staffed` names the kinds. Warrior and a need row keep the
player's count; **the Scout row is the sim's too, from a range rather than a Max**
(`LaborTarget::is_sim_staffed`, "Scouting is a range" below).

**The pool** is `staffable_pool`: the working people less the hands still walking home and every crew
the player set by hand (the rows that are not sim-staffed: Warrior and a need row's muster). **The crafting
bench is inside the staffing, not netted out of it** (#873): each workable bench order is a site at distance 0
(`StaffRowInput::is_bench`), crewed with its group's builds ahead of the group's farther sources (`crafting.md` -> "Staffing - orders join the deal like builds").
Rows are grouped by
`SourcePriority`, High to Low.

### Closest site first, each fully funded - and "full" is STEADY (the whole deal)

**This is the staffing of a band WITH a leader** (`staffing.rs`). A band with no leader is dealt by main's passes (`leaderless_staffing.rs`, "The staffing of a band with no leader" below) and its hex is bound by `tile_worker_cap`; the leader's deal reads no cap (`staffing::UNBOUNDED_TILE_HANDS`).

> "Fully fund the entire work site before moving on, starting from closest."
>
> "'steady' state is what full means. Not spend all hands at once to get a big bang. Are you trying to over harvest?"
>
> "you aren't measuring bare handed forage. You are measuring with baskets, if you don't have enough baskets, then you
> start crafting them. Then for sites you are already harvesting, the next priority is builds. We want to get to the
> high yielding builds."
>
> "I would allocate the hands, but if, without a kit, they can't provide any food, specifically hunts, they move to
> crafting, then back when they are done."

This is how a band's hands are handed out, every turn and on every restaff and preview: ONE function,
`staffing::deal_closest_first` (`staff_band` is its pure entry), reached through `staff_rows_settled` from the
labor pass, `restaff_band` and the preview's copy. Nothing else decides who gets hands.

**Scouts and the tribe levy** are dealt ahead of everything (a lone band's scouts off the top of the pool; a tribe
member's scouts and levy rows from the levy budget `floor(share x factor x pool)`, at least one head while the ceiling
allows). Then, inside each player priority group (High, Normal, Low), the sites in tiers (`staffing::tier_of`),
each tier closest first (wrap-aware hex distance from camp, `StaffRowInput::distance`), ties by row order.

> "when you do a food site, it is ALL of it, including gear."

**A food site's slot is its kit's crafters, then its steady crew.** A food site is a forage or hunt row
(`StaffRowInput::food_site`). When the deal reaches it, it first seats the crafters of the kit its steady crew lacks
(`staffing::deal_gear_slices`): for each item of the row's kit (`kit_wants`, live or not) the units its steady crew
wants armed (`units_for(hold_crew, people per unit)`) less what the shelf still holds after the sites dealt before it,
times the recipe's `crafters_per_item`, taken from the bench orders making that item (`gear_makes`), each up to its crew
cap, kitted then bare. Then the site's own crew is dealt (below). Gear is not a tier ahead of every site, and inside a
site it still comes before the bare hands, so a site's crafters may come off the bare gatherers it would otherwise have
had. The chief sizes the gear order to the whole lack of his listed rows and builds (`committed_gear_lacks`); the deal
attributes that lack site by site, closest first, and what an order's crew holds past the sites' lacks (the gear a
declared build wants, a player's surplus) is dealt as the order's own site, last. A bench order that makes no food site's
kit (a loom, a bone awl, a build's tool) and a store (a keep-on-hand extract row) are not food sites.

**A band not short of food** deals, in this order: (1) the worked sites, closest first - food sites carrying their kit's
crafters, stores, tile and band improvements, and the bench orders that kit no food site at camp - ; (2) builds; (3) new
food sites.

**A band short of food** (`LaborAllocation::food_short`, set by `manage_food_orders`: the food order reads Falling, or the
food want exceeds what the rows the band already works brought in last turn) deals: (1) the worked food sites, closest
first, each whole; (2) the new food sites, closest first, each whole; (3) everything else - stores, non-food bench orders,
improvements - closest first; (4) builds.

A site in the worked tier:

- **Steady crews.** A source row's full crew is its hold crew struck as if every head held
   the row's kit (`staffing::steady_heads` = `hold_heads(row, EVERY_HEAD_ARMED)`, keepers included) under the player's Max
   and the tile's room. A hand-crewed seam's count (`ReachTarget::Heads`) is the player's own crew and is its steady
   crew. Kitted heads while the shelf arms one, then bare heads **where a bare hand takes something**; the crew count does
   not grow because heads are bare. **Where a bare hand takes nothing** (`bare_can_work == false`, a hunt with no
   spears) no bare head is placed on the site: those hands are the crafters of the bench order making the kit (dealt in that site's slot,
   up to its crew cap), and once the kit exists the next deal puts them on the site armed. No site takes extra hands to
   draw its stock down (there is no reach or useful crew in the deal); the published `reach_crew` / `useful_crew`
   state the steady crew.
- **Builds**, each to its builder cap (kitted then bare); a build that cannot progress has a cap of nothing and takes
  nobody. A build on a worked hex is just a build: the harvest row sits in the worked tier, its build in the builds tier, and with
  no tile cap on a led band both are funded in full.
- **New food sites**: a food row the chief lists that had no crew and no party last turn and holds no build
  (`StaffRowInput::new_site`).

**The player's floor sets what "full" is.** At Best or higher (every chief row, every player row at Best or above) a row's
full crew is the steady crew above. A row the player set **below Best on purpose** (Deplete, Eradicate, a lower floor;
`StaffRowInput::draws_down`, set for a forage or hunt row and an extract row the chief does not list, whose floor is under
`DEFAULT_ESCAPEMENT_FLOOR`) is funded to the crew that draws the stock down to THAT floor (`staffing::drawdown_heads`: the
hands whose take reaches the room above the floor, keepers included, never under the hold crew), still under the player's
Max and the tile's room and struck the same way: kitted heads first, bare only where `bare_can_work`, unarmed hunt hands to
the kit order. It sits in the worked tier like any worked row. The chief never sets a floor below Best, so he never over-harvests;
floor 0 (Eradicate) is the crew that strips the stock, never a crew of nobody. The published `hold_crew` / `reach_crew` /
`useful_crew` state that crew.

**Leftover hands stay idle** (published `idleWorkers`, the chief's proposal trigger); no tier takes them past a steady
crew. When the hands run out the last tier's farthest work goes without. A tile holds `tile_worker_cap` hands across
every band's keepers, harvesters and builders; the leader's deal reads `staffing::UNBOUNDED_TILE_HANDS`, so the hex limit never binds it (it is
for armies and cities, not a band's crews); `tile_worker_cap` (**12**) bounds a band with no leader. A fixture that wants a crowded hex for a band with no leader sets `LaborConfig::tile_worker_cap`. A
source's own steady crew, never the cap, bounds its row; nothing iterates per head up to the cap, and the kit-coverage
head count a probe prices a row at is `food_orders::probe_crew(cap, hands)` = `min(cap, max(hands, 1))`.

**Kit**: within a site, kitted hands first while the shelf can arm one. One shelf per item, shared.

**The fence: the chief only picks sites inside the band's local range.** The range is
`supply_network_config.reach_tiles` (**3**), widened to `reach_tiles_with_messengers` for a people that knows
`messengers` and to `reach_tiles_in_tribe` for a band in a tribe
(`SupplyNetworkConfig::local_range`, read by `staffing::chief_fence_tiles`; no lever of its own), carried
to the managing passes as `keep_on_hand::DigSiteInputs::fence_tiles`. It bounds the chief's food listing
(`manage_food_orders` candidates), his stores' dig sites (`manage_dig_rows`) and the sites of his build
proposals (`chief_proposals::candidates`: a worked source's rung upgrade and the new-ground Cultivate).
**A player's row or order is never fenced.** Inside the fence the order is closest first with an
eligibility check per purpose; there is no scoring. **Nothing eligible inside the fence leaves the want
unmet**: he does not walk farther, and the chief's land warning (`leadership.md`) is what says so.
> "once we let the distance grow, your algorithm started going 20 tiles away" - the fence is the fix.

**A store (keep-on-hand stone or wood) is crewed for what it draws and a share of what it lacks.** The
crew is the steady crew of the order's site in the worked tier, ahead of builds (a store is not a food site: while the band is short of food it is dealt after every food site): last turn's draw plus
`deficit x store_refill_aggressiveness` (below the target), under the player's Max, kitted heads first and
bare heads where a bare hand takes something. **The site is the closest site inside the fence that can hold
the branch's working rung**: its tile's deposit capacity must reach the largest `min_deposit_capacity` any
rung of the branch asks of the ground (`keep_on_hand::store_site_floor`: the quarry's **100** on the
extraction branch, the coppice's **70** on forestry; none where the branch asks nothing, so any deposit
serves). A small loose scatter is therefore never a store's site (it stays usable for a player's row). The
closest eligible site is filled to the store's ask before a second (the second only when the first's
reachable stock or the player's Max cannot cover it), and the chief then offers the quarry or felling
build on it by the normal proposal path.

**The chief picks his food sites closest first** (`food_orders::manage_food_orders`): candidates rank by distance from
camp, ties by richer net food per hand, then the most the source gives, then the key, and are listed until the want is
covered or the hands run out. A source whose food rots on the walk, or that a crew cannot take anything from, is no
candidate; one band takes a source (the nearest); a gathering site's season rule stands. A row a closer candidate
displaces is dropped like any unlisted row (a party already out walks home by the usual return rules; `source_pinned`
cargo rules stand).
**A row whose crew cannot be armed covers no want**: a candidate whose bare crew takes nothing
(`SourceProbe::bare_can_work` false) and for which the shelf, as the listing has drawn it down, holds fewer kit units
than its hold crew needs (`GearBill::leaves_the_crew_unarmed`) is listed (its gear order is queued) but lands no food
next turn, so the want is not reduced by it and the next site a bare crew can work is listed.
**The chief queues gear for his own jobs only**: `staffing::committed_gear_lacks` sums the kit his listed food rows
and the band's declared builds lack at their kitted steady crews, and a build the tribe levies is the tribe's (its gear
is suggested, marked for the tribe, and queued only by auto-craft), so it adds nothing to the chief's queue.
**A cut crew keeps the site's keepers**: `WorkParty::cut_crew` takes the hands at the source above
`keep_heads` first, then porters on the road, and reaches the keepers only when the cut goes below them.

**The settle trim** (`staffing::trim_one_hand`) runs when the hands committed (rows, bench, walkers) exceed the people:
it takes the other end of the same order, the lowest priority group's FARTHEST site's hand first (a levy head before the
band's own, a bench crafter before a source row's hand and a builder after it at equal distance), never a row below the
party it stands on.

**The hands an offer is crewed from are the hands left after the bench and every steady crew**,
plus the hands of the rows the offer itself retires (`retirement_for`); a band whose steady crews hold every
hand is offered nothing. **A builder freed by a finished build goes to the next job in the deal order that has
room, else it is idle** (`systems::restaff_freed_hands`): a forage row is funded to its steady crew and no
further, so only a waiting build or another site short of its crew takes the hand.

**The chief's offer gate is the deal** (`staffing::builds_held_in_full`): it runs the approval's own restaff and the
turn's labor pass after it (the managing passes, then `staff_rows_settled`, the first's bench carried into the second)
over the allocation with the offered build declared, and refuses unless every declared build that can progress holds
its full builder cap. A build the deal would leave short is farther than the sites the hands were spent on, so the
offer is not made. The second deal is dealt `systems::expected_working_next_turn` hands, the sim's own demographic
forecast, so a build offered stays crewed through the coming turn (a starving larder shrinks that forecast, and the
farthest site, the new build, is the one the hands run out before). **The gate reads what the approval writes before its
restaff**: `yield_seed::seed_new_builds` re-seeds the declared build's source row on the gate's copy of the allocation
(`yield_seed::forecast_source_seed`, the read-only half of `seed_source_yield`), because the chief's food listing nets
what the band already brings in off those rows. **An offer is gated
again on the staffing the turn leaves** (`chief_proposals::regate_chief_proposals`, after `restaff_freed_hands` in the
Snapshot chain), so the offer on the frame is one the deal holds, not one judged before the turn's last restaff moved
hands.
**The gate reads the stores as the world holds them**, so it cannot see supply pooling move a store between bands on the
coming turn (the network equalizes stores per hand): a band whose hands were restated alone ships wood and stone out on its
first turn, a store's refill crew is sized on the deficit that opens, and a build the gate held in full can read short for
a turn or two. A settled band's stocks are already balanced, so the gate and the turn agree
(`tests/chief_retires_poor_sites.rs::the_crew_the_gate_promised_is_the_crew_the_next_real_turn_deals`, which gives every
band the same hands for that reason).

Pinned by `tests/closest_site_first.rs`.

**No hand is committed twice** (`staffing::staff_rows_settled`, used by the turn and by
`restaff_band`). A staffed row that loses hands to the staffing hands them to its party
(`cut_crew` / `walk_home`), so they land on `homeward` after the pool was struck, and a walking hand
is not free for the row that was just given it. The crews are applied to a copy and, while the
hands committed (rows, bench, walkers) exceed the people the band has, one hand comes off the farthest site of the lowest priority group (a row cannot be shrunk below its party without cutting more hands loose; see the settle trim above).
`work_party_caravan::a_far_party_the_staffing_shrinks_walks_its_cut_hands_home_and_commits_no_hand_twice`.

**Sim-staffed crews never block a player-set order.** They are what is left after the player's own
orders, so every ceiling a player-set crew clamps against counts them as available:
`LaborAllocation::set_assignment` nets only the other **player-set** rows (Warrior, a need row) out of
the headroom. `assignable` (the pool less the walkers) and the published `idleWorkers` (what the deal left
over, the bench's crew counted in the committed hands) keep their meaning. Every `assign_labor` and every
bench command restaffs the band, so the sources give up the hands at once.
The party verbs (`send_scout`, `send_expedition`, `send_denial_raid`, `station_expedition`,
`send_trade_expedition`) draw from `BandWorkforce::partyable` (pool less the player-set crews and the
walkers) and restaff the band after the launch. A hunting-by-need muster is unchanged.

**A band-improvement row (`LaborTarget::Band`, the drying rack) is staffed exactly as a tile row is**:
its keepers come from the record's bill (`staffing::band_keepers`, the tile kind's reading off the
band's own `BandImprovementRegistry`), it is dealt at distance 0 (it stands at the camp and never
posts a party), the count on `assign_labor ... band <branch> <n>` is its Max, and the first crew
places it at the branch's root. A rack at its root owes no bill and so stands at zero hands; one on
its rung is staffed with the hands that keep it, under the Max.
Pinned by `server::tests::a_band_improvements_crew_is_the_keepers_the_sim_staffs_under_the_players_max`.

**The deal runs in this order, each capped by the row's Max:** the band's scouts off the top of the pool and shelf (a tribe member's, and its levy rows, from the levy budget first), then the sites, closest first, each in full (above).

**Every offer runs the deal gate, a tile or band improvement included.** `chief_proposals::offered_allocation` stages the row and declares the build for a patch, herd, deposit, tile or band candidate alike; an improvement the registry does not hold yet is placed at its branch's root on a copy of the registry (`staffing::staged_improvements`, the placement `commit_approval` makes), so the keepers its record owes are read by the one keeper code (`tile_keepers`, `band_keepers`) in both of the gate's deals. No offer reads `band_hands_are_spoken_for` any more.
**The gate prices a tile or band improvement's keepers at its live `upkeep_demand`, not the stamped bill** (`staffing::keeping_bill`, `commit_floor` only): a rung that completes during a turn leaves the stamp one turn stale, and the labor pass after it reads the bill the billing pass re-stamps, so the gate counts the keepers the completed rung will owe.
**The gate prices bench seats at the caps the store's inputs give now, exactly as the labor pass does** (`systems::bench_plan`, no lift): an order the store cannot start holds no crafter in the gate's deal, so the gate and the next real turn run one deal on one input.

**A crew's heads round once.** `StaffRowInput::keep_hands` is the keeping, FRACTIONAL
(`planned_keep_hands`, unceiled), and every target is `ceil(keep_hands + gather hands)`
(`staffing::{hold_heads, drawdown_heads}`): in the turn a keeper keeps first and gathers with what is
left (`SiteKeeping`'s split is fractional, `crew - keep_hands`), so the keeping's fraction costs no
head of its own. A hunt row's take hands arrive as a WHOLE crew (`fauna::hunt_crew_for_take` ceils haul, reach and fight; `StaffRowInput::whole_hands`), whose last head has slack by construction, so only `floor(keep_hands)` whole keepers add heads and the fraction rides in the hunters' slack (a tame warren's 0.0046 keeping on one hunter is one head, not `ceil(1.0046)` = two). A row with no take to make still gets `ceil(keep_hands)`. `keepersStaffed` is the
heads whose turn is entirely keeping (`floor(keep_hands)`, plus one when the fraction has no
gatherer to ride with); the remainder is inside a kitted or bare head, so `keepersStaffed +
kittedStaffed + bareStaffed == workers` still holds, and `take_claims::row_claims`' keeping
remainder (`keepers - keep_hands`, floored at zero) reads zero for it because the gatherer's head is
already counted in `kitted`. Pinned by `staffing::tests::{keeping_and_gathering_round_once,
a_keeping_only_row_gets_a_whole_keeper_for_a_fraction}`.

**A hunt row's three targets (hold, reach, useful) are sized by `fauna::hunt_crew_for_take`**, the
one crew function `workers_needed` also reads: haul, reach and fight against a take RATE, capped at
what the take can reach (`room x stay`), never against a whole animal felled in one turn
(`fauna.md` -> "A hunt crew is sized on a RATE"). A Wild Aurochs herd regrowing a third of an animal
a turn holds with four hunters, where the whole-animal sizing named eleven and starved the forage and
stone rows of hands.

A kitted hand holds the whole of its row's live kit items, drawn from one shelf per item shared by
every row (so two rows cannot arm one spear twice).

**A camp-kill hunt row is held to the kit items that bind a kill, not the whole kit.** A hunt whose
herd stands within `band_work_range` of camp (`work_party::party_begins_past`, read at the herd's
current tile by `staffing::is_camp_kill`) posts no party: it hauls nothing and charges no sled wear.
Its kit is `EquipmentConfig::camp_kill_kit` - the kit narrowed to `kill_bearing_items`, the items
declaring `attack`, `dispersion` or `exposure` (`EquipmentStat::bears_on_a_kill`; the same list the
need crew's cap and shortfall read), never an item id. The staffing stamps the verdict on the row
(`StaffedCrew::camp_kill`) and **`LaborAssignment::binding_kit` is the one seam** every reader of
"which items this row needs, claims and asks for" goes through: the staffing's kitted heads
(`live_kit_items` / `kitted_capacity` / `arm`), the budget's rows (`LaborAllocation::kitted_rows`, so
`item_budget` / `rows_excluding_source`), the published `kitToe` / `kitWorkersHolding`
(`craft_suggestions::take_row_gear`) and `hunt_by_need::row_carried_hands`. **The wear follows the same kit**: a local pen's `biomass_collected` / `biomass_hauled` charge is
struck against `camp_kill_kit(crew_kit)`, so a camp-kill pen leaves the sled's life untouched, and a
posted pen wears it (`pen_standing_yield::a_local_pen_wears_no_sled_and_a_far_pen_still_does`). So a
camp kill neither needs, claims nor asks for a sled, and a
sled the wood row holds is not also reserved for the hunt. **A mustered need row is a camp kill by the same predicate**: `apply_muster` gates on `hunt_by_need::camp_kill_hunt` (the staffing's own) and stamps `StaffedCrew::camp_kill` on the crewed row for the turn (`restore_muster` clears it), and `mustered_take_gear` stamps its clone the same way, so the settlement, the wear and the published `kitToe` all narrow it; a need row past the apron is never mustered, so no need row ever holds a sled claim for a posting (`hunt_by_need::{a_mustered_need_row_claims_no_sled_and_the_wood_row_keeps_its, the_wood_row_cuts_with_its_sleds_on_a_turn_the_need_row_musters}`). A hunt past the apron keeps the whole kit
(its sled is the haul carry). `take_claims::useful_take_hands` still prices a claim over the
row's full kit (`kit_choice`), and so do the take's pricing and the crew curves, so no yield, forecast or
`workersNeeded` figure moves; only which items the budget, the staffing and the published lines
count does. **Hold crew** is the hands that take the
regrowth at the floor - the steady crew the deal funds a worked row to. The crew that draws the
stock down toward the floor (hands whose take is strictly above the peak regrowth between the floor
and today's stock, `REACH_STRICTLY_ABOVE_PEAK`) is dealt only to a row the player set below Best
(`drawdown_heads`). **A hunt row's hold crew is sized on the regrowth at the floor, not on this turn's room.** `hold_take` is bounded by the room above the floor now, which can be under what the herd regrows each turn (a penned herd standing near its floor); the keeping's fraction rides in a hunter's slack only where the slack, with the keeping taken out of the hunter's work, reaches that regrowth. `StaffRowInput::sustained` carries the regrowth and a hands closure with the room bound lifted for exactly that fit test (`staffing::hold_heads`; `hunt_input` sets it where `hold > room` **and the row keeps something** - a wild herd keeps nobody and takes its room this turn, so sizing it on a regrowth its room cannot yield dealt it bare hands as a useful-crew head, six of a band's eight on a boar herd with a 0.00 take: AI bench seed 37, pinned by `pen_hold_crew::a_wild_herd_at_its_floor_does_not_draw_hands_off_a_herd_with_room`), and the reach and useful crews are never under the hold crew. A pen whose regrowth one hand's slack covers stays at one head. Pinned by `staffing::tests::a_pens_hold_crew_is_sized_on_the_regrowth_its_slack_must_reach` and, through the command restaff on a penned herd, `tests/pen_hold_crew.rs`. **A forage row on ground that refuses gathering is dealt no gatherers**: `forage_input` reads the gather season (`forage::gather_season`, zero for wild ground off a gathering site), and at a zero season the row's hold, reach and useful takes stay at nothing, so staffing deals only its keepers and any build on the patch (a build's builders are dealt as builds). Pinned on the encoded frame by `food_orders::a_forage_row_on_ground_that_refuses_gathering_is_dealt_no_gatherers`. A hand-crewed seam that never renews takes `ReachTarget::Heads(Max - keepers)`; a material a chief keeps on hand is staffed from its deficit instead ("A chief keeps an ordered material on hand" below). A source
already at or under its floor staffs its keepers only. Each web builds its own take-per-hand
(`forage_input`, `hunt_input`, `extract_input`; a tile improvement and Roadwork size by their
keeping bill alone) and at least one hand is asked of a take that rounds to nothing
(`AT_LEAST_ONE_HAND`).

**The published reach and useful crews state the steady crew the deal funds** (`reach_crew == useful_crew == hold_crew` after the Max and the tile's room), so the food order's `holdHeads` is the crew the site holds and its `refillHeads` is nothing. Pinned on the encoded frame by `food_orders::a_forage_row_on_ground_that_refuses_gathering_is_dealt_no_gatherers`.

**A row's crew targets never exceed what its tile can hold.** `hold_crew`, `reach_crew` and
`useful_crew` are capped at the room the row's tile has left for this band (`tile_worker_cap` less the
hands every other band holds there; an untiled row is unbounded), on top of the Max. The heads the
cap cut off ride the row as `StaffedCrew::tile_short` = the uncapped aim (the larger of hold and
reach, after the Max) less the capped reach crew; `> 0` means the row's site is full. It is outside
`LaborAssignment`'s equality with the rest of `staffing`, rides the save (`SAVE_FORMAT_VERSION` 64)
and has no wire field of its own: the capture reads it into `BandOrderState.limit` (below). Pinned by
`staffing::tests::a_rows_targets_are_capped_at_its_tile_room_and_tile_short_is_the_excess`.

**What is written on the row** is `workers` plus `StaffedCrew { keepers, kitted, bare, hold_crew,
reach_crew, useful_crew, tile_short }` (`staffing`), applied by `LaborAllocation::apply_staffing(staffed, lost_people)`. A far
row that loses hands hands them to its party (`cut_crew` / `walk_home`); hands lost to people the band
no longer has are discarded where they stand (`discard_lost_hands`), not walked home, so the loss is
not counted against next turn's pool and cut again.

**Kit claims follow the staffing.** `take_claims::row_claims` settles a staffed row on exactly the
hands the passes armed (plus the keeping remainder: the leftover fraction of a keeper the bill asks
for), so the band's item budget grants a staffed row its `kitted` units and no more. `RowClaims::asks`
keeps the ask beside the granted `claims`. A staffed row's ask is struck at the crew it was DENIED
(`take_claims::wanted_ask_crew`, mirroring the client's short-crew warning, `HudWorkVocab.crew_shortfall`):
a row with a Max asks at `min(Max, useful_crew)`; a **player** row with no Max that got nobody asks at
one head (a row the player made is a row they want worked); a no-Max row where an unarmed hand adds
nothing (`StaffedCrew::bare_idle`, the staffing's `bare_can_work == false` on a take row: a quarry
bare hands cannot wound) asks at `max(hands present, hold_crew)`, the crew that holds the source at
its floor, so the shortage of the kit that crew needs is stated even though no bare
heads are added; any other row asks at the hands present (a no-Max `useful_crew` is the take curve's ceiling,
never a crew the band would field).
**A chief's row (one `order_rows` lists, `row_order` non-empty) asks only for the hands it has, plus
the hands he would have sent had the kit been there**: staffed, it asks at the hands present; staffed
to nobody, it asks one head only while the band has idle hands the staffing left unused (the published
`idleWorkers`), which `row_claims_with_idle` deals out one per unstaffed chief row in the staffing's
own row order (priority High to Low, ties by row index), so at most `idle` such rows ask, and with no
idle hand it asks nothing - a reserve site the chief cannot staff never inflates the kit the band is
told it lacks, while a chief's hunt row nobody can staff for want of spears still asks for one spear
whenever a hand is idle. `row_claims` (the grants alone: item budget, competing rows) strikes no idle;
the readers of `RowClaims::asks` - the capture's `kitToe`, auto-craft's suggestions and
`mustered_take_gear` (idle less the hands the muster takes) - call `row_claims_with_idle`. Pinned by
`work_party_caravan::{a_chiefs_unstaffed_reserve_rows_with_no_idle_hand_ask_for_no_kit,
idle_hands_deal_one_asking_head_each_to_the_unstaffed_chief_rows}`. Read only while the stamp is current (`staffing.total() == workers`; a
muster-cut donor row falls back to its hands present, so a lent hand's kit is not asked for twice),
and it still counts only take hands that would take something with the kit. A row's published `kitToe`
states `required` from the ask and `filled` from the grant, so a row the pool starved of every head
(the deal ran out of hands before it reached the row) still reads `required` > 0,
`filled` 0 for the kit it lacked. **The denied part of the ask is covered by the shelf**: `craft_suggestions::take_row_gear` publishes `filled` = the grant + the band's units still unclaimed after the whole settlement (`BandItemBudget::unclaimed_units`), up to the denied part (`required` less the granted claim in the item's units), so a row short of hands but not of kit reads `filled == required` and only genuinely missing kit reads short. The grant (`claims`, `item_budget`) is unchanged. Approximation: two starved rows can both count the same free unit, so a suggestion may undercount by the units they share. Craft suggestions and auto-craft read the same lines, so they ask
for that kit too.

**Commands.** For a staffed kind the count on `assign_labor` is the **Max** (`0` = no Max, never an
unassign); `stop_labor <faction> <band> <source>` ends the row
(`x y` | `herd_id` | `x y material` | `branch x y` | `roadwork`, `StopLaborCommand`, proto field 95).
Both restaff the band immediately (`staffing::restaff_band`, then the assign-time seed), so the row
reads its staffed crew before the next turn. `render_command_line` writes `stop_labor` in the
parser's own shapes (a seat's `decisions.jsonl` / `commands.jsonl` line parses back), and the AI's
`Cost::claimed` gives a stop the row key of the `assign_labor` that sets the same row, so a stop and
an assign on one row cannot both pass arbitration in a turn.

## The staffing of a band with no leader: main's passes, kept as they were (`leaderless_staffing.rs`)

**A band with no leader (`BandLeadership::leader` is `None`; a chief and an elders' council both count as a leader) is dealt its hands by the passes below, exactly as they were before the closest-site-first deal.** They live, frozen, in `core_sim/src/leaderless_staffing.rs` (`staff_band`, `staff_rows_settled`, `deal_band_food_first`, the kit step, the round-robin, the tile pairing and the food-first look-ahead); the module's header says so. One switch at each per-band entry picks the staffing: the turn's labor pass, `staffing::restaff_band*` (the command restaff and `systems::restaff_freed_hands` at the end of a turn), and the staffing preview (`staffing::staff_allocation_copy`). Everything this section says about hold crews, reach, bare hands where they help, the kit step, the food-first window (`labor_config.food_first_window_turns`, **5**) and the tile room (`labor_config.tile_worker_cap`, **12**) is true of a band with no leader and of no band with one. Where a shared helper changed for the leader's deal (the keeping bill, the settle trim, the build gate's regrown read of a patch, a party's keepers staying at the site, the chief's gear queue and bench room, the one-builder-band rule of a declared build), a band with no leader reads the original. `BuildCrew::fed_first`, `BandBench::first_call` / `hold_losses` and `BuildGate::FeedingFirst` are written by these passes alone. The staffing of a band WITH a leader is "Closest site first" above.


Design: `docs/plan_labor_at_scale.md` ("Decided"). Engine: `core_sim/src/staffing.rs`, applied at the
head of each band's labor pass in `systems/labor.rs`, restated by the command path through
`staffing::restaff_band`.

**A band whose hands come free during the turn is restaffed at the end of it.** A build that
completes or a bench order retired with its crew (`advance_crafting`) frees hands after the labor
pass staffed them, so `systems::restaff_freed_hands` runs first in the `Snapshot` stage, ahead of
the capture, and restaffs every resident band whose published idle (`BandWorkforce::idle`) is above
zero through the command path's staffing (`staffing::restaff_band_end_of_turn`). A band with no idle
hand cannot have had one freed and is skipped. The published `idleWorkers` is therefore what the
passes leave over the hands the band ends the turn with. The end-of-turn restaff skips the managing
passes (`manage_dig_rows`, `manage_food_orders`): they may drop a managed row, which would take the
turn's published yield with it, and the next turn's labor pass runs them at its head. It writes only
rows' crews, build crews and bench crews, so the turn's takes, yields and crafting do not move.

**A forage, hunt (not a need row), extraction, tile-improvement, band-improvement or Roadwork row's
`workers` is the sim's answer**, not the player's. The player states a **Max** (`LaborAssignment::max_workers`;
`None` = no Max) and the **floor** the row already carries; each turn the sim zeroes those rows'
hands and refills them. `LaborTarget::is_staffed` names the kinds. Warrior and a need row keep the
player's count; **the Scout row is the sim's too, from a range rather than a Max**
(`LaborTarget::is_sim_staffed`, "Scouting is a range" below).

**The pool** is `staffable_pool`: the working people less the hands still walking home and every crew
the player set by hand (the rows that are not sim-staffed: Warrior and a need row's muster). **The crafting
bench is inside the staffing, not netted out of it** (#873): each workable bench order is a pass input
(`StaffRowInput::is_bench`) dealt with its group's builds; only a High order's first crafter is a pass-1 head, and pass 2 opens with one crafter on every workable order that has none (`crafting.md` -> "Staffing - orders join the passes like builds").
Rows are grouped by
`SourcePriority`, High to Low.

**No hand is committed twice** (`staffing::staff_rows_settled`, used by the turn and by
`restaff_band`). A staffed row that loses hands to the staffing hands them to its party
(`cut_crew` / `walk_home`), so they land on `homeward` after the pool was struck, and a walking hand
is not free for the row that was just given it. The crews are applied to a copy and, while the
hands committed (rows, bench, walkers) exceed the people the band has, one hand comes off the
lowest-priority row whose crew is above the party already standing (a row cannot be shrunk below its
party without cutting more hands loose). A build ranks by its site's Priority through `staffing::build_site_priority` (a road build at the Roadwork row's), the same reading the passes and the labor pass use. At equal priority the rows' surplus goes before a build's builders (the passes deal a group's builds their first head before its hold crews, so the trim runs in reverse), **except that a levy head of a tribe member (a levy row's or a levy build's builder) goes before any of the band's own heads of either kind**; within one kind the later index goes first. Pinned also by `staffing::tests::at_equal_priority_a_levy_builder_is_trimmed_before_an_own_row_hand`. Pinned by `staffing::tests::{a_high_roadwork_build_is_trimmed_after_a_normal_row, a_low_roadwork_build_is_trimmed_before_a_normal_row, at_equal_priority_a_row_is_trimmed_before_the_build}`. The near row waits for the walkers to arrive. Pinned by
`work_party_caravan::a_far_party_the_staffing_shrinks_walks_its_cut_hands_home_and_commits_no_hand_twice`.

**Within a priority group every pass deals ONE head at a time, round-robin**, across the group's rows
that still want a head in that pass, until no row in the group wants one, the pool is empty or (for a
kitted head) the shelf cannot arm one more; only then does the next lower group get that pass. Pass 1
runs over every group before pass 2 starts, and pass 2 before pass 3, so kitted heads still come
before bare ones across priorities. A round deals **nearest row to camp first** (hex distance from
the band's tile to the row's site, a hunt row's herd at its current tile, `StaffRowInput::distance`;
Roadwork has no single site and reads 0), ties to the earlier row; distance orders a round and never
excludes or demotes a row, so a far row is dealt every round just after the nearer ones. Two
equal-priority bare rows with 4 heads staff 2 / 2, and with 3 heads the nearer row gets the odd one.
Each step re-reads the row's want against the live shelf and armed count, so a row stops taking once
one more head would pass its target; keepers are dealt round-robin before that group's kitted hold
heads, and pass 3 deals the group's unspent-kit heads before its bare heads.

**Sim-staffed crews never block a player-set order.** They are what is left after the player's own
orders, so every ceiling a player-set crew clamps against counts them as available:
`LaborAllocation::set_assignment` nets only the other **player-set** rows (Warrior, a need row) out of
the headroom. `assignable` (the pool less the walkers) and the published `idleWorkers` (what pass 3 left
over, the bench's crew counted in the committed hands) keep their meaning. Every `assign_labor` and every
bench command restaffs the band, so the sources give up the hands at once.
The party verbs (`send_scout`, `send_expedition`, `send_denial_raid`, `station_expedition`,
`send_trade_expedition`) draw from `BandWorkforce::partyable` (pool less the player-set crews and the
walkers) and restaff the band after the launch. A hunting-by-need muster is unchanged.

**A band-improvement row (`LaborTarget::Band`, the drying rack) is staffed exactly as a tile row is**:
its keepers come from the record's bill (`staffing::band_keepers`, the tile kind's reading off the
band's own `BandImprovementRegistry`), it is dealt at distance 0 (it stands at the camp and never
posts a party), the count on `assign_labor ... band <branch> <n>` is its Max, and the first crew
places it at the branch's root. A rack at its root owes no bill and so stands at zero hands; one on
its rung is staffed with the hands that keep it, under the Max.
Pinned by `server::tests::a_band_improvements_crew_is_the_keepers_the_sim_staffs_under_the_players_max`.

**Three passes**, each capped by the row's Max:

| pass | what it hands out |
|---|---|
| 0 | the band's **scouts** (below), off the top of the pool and shelf, before any row |
| levy | **a tribe member only** (`leadership.md` -> "A tribe levies its bands"), after pass 1 and before pass 2: a budget `floor(share x factor x hands_left)` (at least one head while the ceiling allows any) is struck over the hands pass 1 left; the member's **scouts** are dealt first, then per priority group the **levy rows'** (`StaffRowInput::levy`, the rows the tribe pass put on the list) keepers, first builder and kitted hold crew, every head counted against the budget. Levy rows and scouts are skipped in passes 0 and 1, and passes 2 and 3 deal a levy row like any other but stop when the budget is spent. A band in no tribe has no levy step |
| 1a | the site's **keepers** on every row at every priority, High to Low: `floor(keep_hands)` whole-keeper heads round-robin, then, for a row with a fraction of a hand of keeping left, one head that carries it (a kitted gatherer if the shelf can arm one, else a bare one where a bare hand works, else a keeper; a row with no hold take gives it a keeper's head so the improvement is kept) |
| 1b | per priority group High to Low: the group's **builds'** first builder (kitted if the shelf can arm one, else bare), dealt only to a build the **fill gate** admits ("Builds are filled one at a time" below): while the first build in the fill order is under its cap no other own build gets one; then - in the High group only - each **High bench order's first crafter** (queue order; ahead of every hold crew, since the High group is dealt first), then the group's **kitted** hands up to the row's **hold crew** |
| kit step | **after 1b, before 1c**, every band: a bench order that makes an equipment item some **source row** (forage, hunt, extract; not a levy row, build or scout) is **short of** is crewed before any bare hold head. A row is short of item X when its **reach crew** at full kit (`max(hold, reach)`, the crew pass 2 arms; under its Max and its tile's room; not the useful crew, which pass 3 fills bare) holds more heads than the units of X the band's kitted heads and the shelf still arm at this point; **the step only takes hands the shelf cannot arm**: per item `min(units left on the shelf, units still wanted armed) x people per unit` heads are reserved, and crafters are dealt only out of `pool_left - reserved`, so every shelf unit a row wants has a hand left to arm it in pass 2; `staffing::kit_lacks` sums the lacked units per item over the rows (read off `StaffRowInput::kit_wants`, every item of the row's chosen kit **live or not**, so a band whose baskets have all worn out, or that never had any, is short of them with nothing held; arming still reads the live `kit_items` only. A dead item cannot be priced through the row's coverage, so the row is taken to want its bare useful crew in it, at least one head where the row has any take, which keeps a hunt bare hands cannot wound short of spears). A **kit order** is a workable order whose recipe outputs such an item (crafters up to `crafters_per_item x units lacked`, under its cap) or whose output is the **bench tool** that bounds the bench material of a recipe making such an item (crafters up to its own cap: a tool nobody holds lengthens the wait). Orders go in bench rank order; each head is kitted (holding the bench tool) where the shelf can arm one, else bare where a bare hand works - `deal_bench_head`, the head the openers use. Pass 2's opener then skips them as usual. The crafters count in `first_call.crafting` (the reason word reads `crafting`, no longer `High crafting`) and so come off the tribe levy budget. `systems::BenchOrderPlan::kit` (`BenchKit`: the items made, the items a tool order serves, `crafters_per_item`, the credit below) is what `bench_plan` states and `bench_inputs` carries onto `StaffRowInput::bench_kit` |
| 1c | a **chief's FOOD order** only (`LaborAllocation::keeps_food_up`: a forage or hunt row `order_rows` lists under `food` while the chief owns the kind): per priority group High to Low, round-robin nearest first, hands up to the row's hold crew under its Max, each **kitted** (arming the row's live kit items from the shelf exactly as `deal_kitted` does) while the shelf can arm one more and **bare** past it, only where a bare hand takes something (`deal_food_head`). After every group's pass 1b, before any row's pass 2 |
| 2 | per priority group High to Low: the group's **builds'** kitted heads up to their cap, through the fill gate; then a chief's FOOD order's rows (same `keeps_food_up` rows) get hands up to their **reach crew** (hold + refill), round-robin nearest first, each kitted while the shelf can arm one and bare past it, only where a bare hand takes something; then the group's **kitted** hands up to the row's **reach crew**. A High stone refill therefore goes before a Normal food refill, and a Normal food refill before a Normal stone refill; player rows, a released food row, fodder and the materials keep kitted-first |
| 3 | every build up to its cap (kitted units first, then bare hands, through the fill gate) and every row up to its **useful crew** (the room above the floor, clear-it-now; the crew past which the take stops rising): the kit's units still unspent first, then **bare** hands, only on a web where a bare hand takes something (never on a hunt that needs a weapon) |

**Builds are filled one at a time.** The band's own builds (not a levy build, which the levy step deals)
are put in one fill order: priority group High to Low, then the least work still owed on the climb
(`StaffRowInput::build_work_left`, the legs' `work_remaining` the build's turn estimate is struck from,
`systems::declared_build_work_remaining`), then nearest to camp, then row index. **The fill gate**
(`Ledger::deal_head`): in every pass that deals builders (1b, 2, 3 and the food-first guard's builds-last
deal) a build is dealt a head only when every build before it in that order is **full** - at its cap (its
`max_builders` less what it holds, and its tile with no room left) or unable to take any (a cap of nothing: a
refusing gate, a materials stall, a finished climb). Two Normal builds with hands for four staff 3 and 1 (rung
cap 3), with hands for three 3 and 0; the build closest to done fills first whatever its row index; a High build
fills before a Normal build starts; a build whose tile has no room left lets the next start. The settle trim
(`trim_one_hand`) runs the order in reverse: at equal priority the build holding the fewest builders gives its
hand first (the build filled last), then the later index. A build's published `buildersCap` is its rung cap cut
by the room its tile has left after the passes.

**The reason for the order is what each head protects.** Only keepers guard the ground the band
already has; a hold crew is a food take, so a Normal row's hold crew does not beat a High build, and
a Low build still gets its builder before the Low hold crews but after the High and Normal ones.
Pinned by `staffing::tests::{a_high_build_gets_its_builder_before_a_normal_rows_hold_crew,
a_build_ranks_by_its_groups_priority_against_hold_crews}`.

**A crew's heads round once.** `StaffRowInput::keep_hands` is the keeping, FRACTIONAL
(`planned_keep_hands`, unceiled), and every target is `ceil(keep_hands + gather hands)`
(`staffing::{hold,reach,useful}_heads`): in the turn a keeper keeps first and gathers with what is
left (`SiteKeeping`'s split is fractional, `crew - keep_hands`), so the keeping's fraction costs no
head of its own. A hunt row's take hands arrive as a WHOLE crew (`fauna::hunt_crew_for_take` ceils haul, reach and fight; `StaffRowInput::whole_hands`), whose last head has slack by construction, so only `floor(keep_hands)` whole keepers add heads and the fraction rides in the hunters' slack (a tame warren's 0.0046 keeping on one hunter is one head, not `ceil(1.0046)` = two). A row with no take to make still gets `ceil(keep_hands)`. `keepersStaffed` is the
heads whose turn is entirely keeping (`floor(keep_hands)`, plus one when the fraction has no
gatherer to ride with); the remainder is inside a kitted or bare head, so `keepersStaffed +
kittedStaffed + bareStaffed == workers` still holds, and `take_claims::row_claims`' keeping
remainder (`keepers - keep_hands`, floored at zero) reads zero for it because the gatherer's head is
already counted in `kitted`. Pinned by `staffing::tests::{keeping_and_gathering_round_once,
a_keeping_only_row_gets_a_whole_keeper_for_a_fraction}`.

**A band that would go hungry feeds itself before it builds** (`staffing::staff_band_food_first`, the one deal the turn, the command restaff and the preview all run). The passes deal as above (a group's builds ahead of its hold crews). Then `staffing::band_runs_short` walks the larder forward `labor_config.food_first_window_turns` (**5**; `0` is off) turns at the crews that deal produced, in the runway's own order: each turn the meal is checked and eaten first, then the income lands. The terms (`staffing::FoodLedger`, `food_ledger_of`): the larder (`stores.get(FOOD)`); **this turn's meal demand** (`food_demand` over the cohort's current brackets and the party it feeds, not last turn's `last_food_need`; the turn path and the command path both have it); the **standing income** that is not a staffed row, which is the band's steady pooling net (`snapshot::pooling_steady_nets`, the term the published runway adds; the turn reads the pre-pass map, the command path recomputes it over the world) plus each **need row at its `sustainable`** rate (as `FoodFlow` reads it); and each staffed food row's take at its crew (`crew_take_capacity`: the row's own `hands` closure bisected, capped at the room above the floor, the regrowth at the floor refilling it, priced at `food_per_take`). From the turn after it completes at the builders it was dealt, a finishing build adds its rung's food gain (`BuildFinish`): a **patch** build is `forage::rung_payoff` at the destination rung less the held one, over `patch_build_legs`' remaining work; a **herd** build is `fauna::herd_msy_biomass_at` (the one sustained-MSY expression behind the forecast's `managed_yield` / `pastoral_yield` and the wire's `rungQuotes[].foodYield`) at the destination block less the held block, at the species' `hunt_yield`, over the destination rung's price on this species less the work the herd has banked; both at one bare builder's `PER_WORKER_OUTPUT` a turn. A deposit, road, tile or band build yields no food and adds none. **Rot is not in the walk** (a lot spoiling before it is eaten would shorten the runway further; leaving it out errs toward keeping the builders). **The guard deals up to three times** (`deal_band_food_first`): **A** with the kit step on and builds in turn; if builders were dealt and A runs short, **B** with the kit step on and builds last; if the last deal tried seated any kit crafter and still runs short, **C** with the kit step OFF and builds last (the crafters go behind the food crews); otherwise the last deal tried is returned. **`band_runs_short` credits the kit**: a kit order (an order making equipment, not a bench tool, which earns nothing) with its dealt crew finishes its remaining units at turn `ceil(work remaining / per-turn progress)` - per-turn progress is the bench's own order rate, `kitted x tool-crafter rate + bare x hand rate` with `craft speed x progress_per_worker_turn` per crafter (`systems::KitCredit`) - and from that turn the food rows whose whole kit is that item take as if that many more of their heads were armed (High priority and nearest first, never above the crew dealt; `crew_take_capacity` re-struck on the raised `kitted`). If any meal in the window comes up short and some build holds builders, the band is re-dealt with every source row before any build: the sources get the whole pool and shelf, the builds only what is left (their tile room less what the sources took), and the keepers (pass 1a) and the chief's food order (1c) are unchanged. A hunt row's take hands are WHOLE crews, so `crew_take_capacity` takes only the whole keepers off the crew and lets the keeping's fraction ride in the hunters' slack where it fits (`keeping_fraction_fits`, the rule `crew_heads` deals by); pricing it at `crew - keep_hands` fractional hands made every target need more than the crew had and read a one-rabbit-hunter warren as no food. A build left with no builders by this carries `BuildCrew::fed_first` **only if it would have held builders in the builds-first deal** (its row's Max above nobody, i.e. a cap and a climb that can progress), and `publish_build_chain` gives it `BuildTurns::Blocked` with `BuildGate::FeedingFirst`, wire `buildBlockedReason` **`feeding_first`** - **after** a Materials stall and a refusing gate, which outrank it (a build that could not progress anyway says why). Pinned also by `staffing::tests::a_hunt_with_a_sliver_of_keeping_counts_its_take_and_the_builder_stays` and `labor_yield_tests::a_materials_stalled_build_publishes_materials_on_a_food_first_turn`. Pinned by `staffing::tests::{a_band_that_would_starve_is_restaffed_builds_last, a_band_that_survives_the_window_keeps_its_builder, a_build_finishing_in_the_window_counts_its_gain, a_herd_build_finishing_in_the_window_keeps_its_builder, a_band_fed_by_its_network_keeps_its_builder, food_first_is_stable}` and `fauna::tests::a_rungs_msy_biomass_is_the_forecasts_and_orders_the_ladder`.

**A hunt row's three targets (hold, reach, useful) are sized by `fauna::hunt_crew_for_take`**, the
one crew function `workers_needed` also reads: haul, reach and fight against a take RATE, capped at
what the take can reach (`room x stay`), never against a whole animal felled in one turn
(`fauna.md` -> "A hunt crew is sized on a RATE"). A Wild Aurochs herd regrowing a third of an animal
a turn holds with four hunters, where the whole-animal sizing named eleven and starved the forage and
stone rows of hands.

A kitted hand holds the whole of its row's live kit items, drawn from one shelf per item shared by
every row (so two rows cannot arm one spear twice).

**A camp-kill hunt row is held to the kit items that bind a kill, not the whole kit.** A hunt whose
herd stands within `band_work_range` of camp (`work_party::party_begins_past`, read at the herd's
current tile by `staffing::is_camp_kill`) posts no party: it hauls nothing and charges no sled wear.
Its kit is `EquipmentConfig::camp_kill_kit` - the kit narrowed to `kill_bearing_items`, the items
declaring `attack`, `dispersion` or `exposure` (`EquipmentStat::bears_on_a_kill`; the same list the
need crew's cap and shortfall read), never an item id. The staffing stamps the verdict on the row
(`StaffedCrew::camp_kill`) and **`LaborAssignment::binding_kit` is the one seam** every reader of
"which items this row needs, claims and asks for" goes through: the staffing's kitted heads
(`live_kit_items` / `kitted_capacity` / `arm`), the budget's rows (`LaborAllocation::kitted_rows`, so
`item_budget` / `rows_excluding_source`), the published `kitToe` / `kitWorkersHolding`
(`craft_suggestions::take_row_gear`) and `hunt_by_need::row_carried_hands`. **The wear follows the same kit**: a local pen's `biomass_collected` / `biomass_hauled` charge is
struck against `camp_kill_kit(crew_kit)`, so a camp-kill pen leaves the sled's life untouched, and a
posted pen wears it (`pen_standing_yield::a_local_pen_wears_no_sled_and_a_far_pen_still_does`). So a
camp kill neither needs, claims nor asks for a sled, and a
sled the wood row holds is not also reserved for the hunt. **A mustered need row is a camp kill by the same predicate**: `apply_muster` gates on `hunt_by_need::camp_kill_hunt` (the staffing's own) and stamps `StaffedCrew::camp_kill` on the crewed row for the turn (`restore_muster` clears it), and `mustered_take_gear` stamps its clone the same way, so the settlement, the wear and the published `kitToe` all narrow it; a need row past the apron is never mustered, so no need row ever holds a sled claim for a posting (`hunt_by_need::{a_mustered_need_row_claims_no_sled_and_the_wood_row_keeps_its, the_wood_row_cuts_with_its_sleds_on_a_turn_the_need_row_musters}`). A hunt past the apron keeps the whole kit
(its sled is the haul carry). `take_claims::useful_take_hands` still prices a claim over the
row's full kit (`kit_choice`), and so do the take's pricing and the crew curves, so no yield, forecast or
`workersNeeded` figure moves; only which items the budget, the staffing and the published lines
count does. **Hold crew** is the hands that take the
regrowth at the floor; **reach crew** is the hands whose take is strictly above the peak regrowth
between the floor and today's stock (`REACH_STRICTLY_ABOVE_PEAK`), so they draw the stock down
toward the floor. **A hunt row's hold crew is sized on the regrowth at the floor, not on this turn's room.** `hold_take` is bounded by the room above the floor now, which can be under what the herd regrows each turn (a penned herd standing near its floor); the keeping's fraction rides in a hunter's slack only where the slack, with the keeping taken out of the hunter's work, reaches that regrowth. `StaffRowInput::sustained` carries the regrowth and a hands closure with the room bound lifted for exactly that fit test (`staffing::hold_heads`; `hunt_input` sets it where `hold > room` **and the row keeps something** - a wild herd keeps nobody and takes its room this turn, so sizing it on a regrowth its room cannot yield dealt it bare hands in pass 3, six of a band's eight on a boar herd with a 0.00 take: AI bench seed 37, pinned by `pen_hold_crew::a_wild_herd_at_its_floor_does_not_draw_hands_off_a_herd_with_room`), and the reach and useful crews are never under the hold crew. A pen whose regrowth one hand's slack covers stays at one head. Pinned by `staffing::tests::a_pens_hold_crew_is_sized_on_the_regrowth_its_slack_must_reach` and, through the command restaff on a penned herd, `tests/pen_hold_crew.rs`. **A forage row on ground that refuses gathering is dealt no gatherers**: `forage_input` reads the gather season (`forage::gather_season`, zero for wild ground off a gathering site), and at a zero season the row's hold, reach and useful takes stay at nothing, so staffing deals only its keepers and any build on the patch (a build's builders are dealt as builds). Pinned on the encoded frame by `food_orders::a_forage_row_on_ground_that_refuses_gathering_is_dealt_no_gatherers`. A hand-crewed seam that never renews takes `ReachTarget::Heads(Max - keepers)`; a material a chief keeps on hand is staffed from its deficit instead ("A chief keeps an ordered material on hand" below). A source
already at or under its floor staffs its keepers only. Each web builds its own take-per-hand
(`forage_input`, `hunt_input`, `extract_input`; a tile improvement and Roadwork size by their
keeping bill alone) and at least one hand is asked of a take that rounds to nothing
(`AT_LEAST_ONE_HAND`).

**The published reach and useful crews state the crew actually dealt.** The targets are struck at the best kit the shelf could arm, but pass 3 deals bare hands (about a fifth as effective as a basket) past the kit's supply, so a row can be dealt more heads than its kitted aim named. After pass 3 the staffing raises each row's `reach_crew` to at least the heads it was dealt and `useful_crew` to at least `reach_crew`; the deal itself is not capped. So a chief row's published `useful_crew` covers its hands, and the food order's `holdHeads + refillHeads` equals the hands staffed on its rows. A build left with no builders by `feeding_first` stays so; this changes no crew. Pinned on the encoded frame by `food_orders::a_forage_row_on_ground_that_refuses_gathering_is_dealt_no_gatherers`.

**A row's crew targets never exceed what its tile can hold.** `hold_crew`, `reach_crew` and
`useful_crew` are capped at the room the row's tile has left for this band (`tile_worker_cap` less the
hands every other band holds there; an untiled row is unbounded), on top of the Max. The heads the
cap cut off ride the row as `StaffedCrew::tile_short` = the uncapped aim (the larger of hold and
reach, after the Max) less the capped reach crew; `> 0` means the row's site is full. It is outside
`LaborAssignment`'s equality with the rest of `staffing`, rides the save (`SAVE_FORMAT_VERSION` 64)
and has no wire field of its own: the capture reads it into `BandOrderState.limit` (below). Pinned by
`staffing::tests::a_rows_targets_are_capped_at_its_tile_room_and_tile_short_is_the_excess`.

**What is written on the row** is `workers` plus `StaffedCrew { keepers, kitted, bare, hold_crew,
reach_crew, useful_crew, tile_short }` (`staffing`), applied by `LaborAllocation::apply_staffing(staffed, lost_people)`. A far
row that loses hands hands them to its party (`cut_crew` / `walk_home`); hands lost to people the band
no longer has are discarded where they stand (`discard_lost_hands`), not walked home, so the loss is
not counted against next turn's pool and cut again.

**Kit claims follow the staffing.** `take_claims::row_claims` settles a staffed row on exactly the
hands the passes armed (plus the keeping remainder: the leftover fraction of a keeper the bill asks
for), so the band's item budget grants a staffed row its `kitted` units and no more. `RowClaims::asks`
keeps the ask beside the granted `claims`. A staffed row's ask is struck at the crew it was DENIED
(`take_claims::wanted_ask_crew`, mirroring the client's short-crew warning, `HudWorkVocab.crew_shortfall`):
a row with a Max asks at `min(Max, useful_crew)`; a **player** row with no Max that got nobody asks at
one head (a row the player made is a row they want worked); a no-Max row where an unarmed hand adds
nothing (`StaffedCrew::bare_idle`, the staffing's `bare_can_work == false` on a take row: a quarry
bare hands cannot wound) asks at `max(hands present, hold_crew)`, the crew that holds the source at
its floor, so the shortage of the kit that crew needs is stated even though pass 3 adds no bare
heads; any other row asks at the hands present (a no-Max `useful_crew` is the take curve's ceiling,
never a crew the band would field).
**A chief's row (one `order_rows` lists, `row_order` non-empty) asks only for the hands it has, plus
the hands he would have sent had the kit been there**: staffed, it asks at the hands present; staffed
to nobody, it asks one head only while the band has idle hands the staffing left unused (the published
`idleWorkers`), which `row_claims_with_idle` deals out one per unstaffed chief row in the staffing's
own row order (priority High to Low, ties by row index), so at most `idle` such rows ask, and with no
idle hand it asks nothing - a reserve site the chief cannot staff never inflates the kit the band is
told it lacks, while a chief's hunt row nobody can staff for want of spears still asks for one spear
whenever a hand is idle. `row_claims` (the grants alone: item budget, competing rows) strikes no idle;
the readers of `RowClaims::asks` - the capture's `kitToe`, auto-craft's suggestions and
`mustered_take_gear` (idle less the hands the muster takes) - call `row_claims_with_idle`. Pinned by
`work_party_caravan::{a_chiefs_unstaffed_reserve_rows_with_no_idle_hand_ask_for_no_kit,
idle_hands_deal_one_asking_head_each_to_the_unstaffed_chief_rows}`. Read only while the stamp is current (`staffing.total() == workers`; a
muster-cut donor row falls back to its hands present, so a lent hand's kit is not asked for twice),
and it still counts only take hands that would take something with the kit. A row's published `kitToe`
states `required` from the ask and `filled` from the grant, so a row the pool starved of every head
(passes 1b/2 deal every row's kitted heads before any bare head) still reads `required` > 0,
`filled` 0 for the kit it lacked. **The denied part of the ask is covered by the shelf**: `craft_suggestions::take_row_gear` publishes `filled` = the grant + the band's units still unclaimed after the whole settlement (`BandItemBudget::unclaimed_units`), up to the denied part (`required` less the granted claim in the item's units), so a row short of hands but not of kit reads `filled == required` and only genuinely missing kit reads short. The grant (`claims`, `item_budget`) is unchanged. Approximation: two starved rows can both count the same free unit, so a suggestion may undercount by the units they share. Craft suggestions and auto-craft read the same lines, so they ask
for that kit too.

**Commands.** For a staffed kind the count on `assign_labor` is the **Max** (`0` = no Max, never an
unassign); `stop_labor <faction> <band> <source>` ends the row
(`x y` | `herd_id` | `x y material` | `branch x y` | `roadwork`, `StopLaborCommand`, proto field 95).
Both restaff the band immediately (`staffing::restaff_band`, then the assign-time seed), so the row
reads its staffed crew before the next turn. `render_command_line` writes `stop_labor` in the
parser's own shapes (a seat's `decisions.jsonl` / `commands.jsonl` line parses back), and the AI's
`Cost::claimed` gives a stop the row key of the `assign_labor` that sets the same row, so a stop and
an assign on one row cannot both pass arbitration in a turn.


## A chief keeps an ordered material on hand; before a chief, or once released, the player crews it (#860, #874)

Design: `docs/plan_labor_at_scale.md` "Band orders - the chief" and "Two interfaces: what grows back, and
what is mined". Engine: `core_sim/src/keep_on_hand.rs` (the site, the three order transitions, the
refusals, the arrival line), the `extract_input` branch in `staffing.rs`, the orders on
`LaborAllocation::orders`.

**Before leaders the player crews work directly; a target is an ORDER, and orders belong to a band that
has a leader** (`BandLeadership::leader.is_some()` - a chief and an elders' council both count). The
order model is a map from a **kind id** (`"food"`, `"fodder"` or a material id) to
`BandOrder { target, priority, owner }` (`LaborAllocation::orders`, intent, inside the allocation's
equality, saved). `target` is units for a material and turns for food and fodder. **There is no
"none"**: a target is always above zero, and who works the kind is the `owner` - `OrderOwner::Chief` or
`OrderOwner::Player`. Three states per band and ordered material:

| band | stone is |
|---|---|
| no leader | crewed **by hand**, per site: player-made `Extract` rows, the Max is the crew (`ReachTarget::Heads`), a dig with no count refused (`never_renewing_dig_without_a_count`), `assign_labor` / `stop_labor` / `work_priority` accepted |
| a leader and a `Player`-owned order | the same: crewed by hand exactly as a leaderless band crews it; the managing pass leaves its rows alone |
| a leader and a `Chief`-owned order | **the chief's, stand by stand**: the rows `order_rows` lists under the material (`d:<material>:<x>,<y>`) are his and refuse hand commands; any other stand of the material is the player's (see "Stands are listed one by one" below) |

**Which kinds take an order is config** - `labor_config.json` -> `band_orders.ordered_kinds` (shipped
`["stone", "wood", "food", "fodder"]`), with `starting_target` per kind (`stone` 30, `wood` 30, `food` 20,
`fodder` 10; food and fodder in turns). The engine names neither "stone" nor a branch
(`ladder_ids::tests::no_non_test_source_names_the_shipped_ladder` forbids it); `extraction.json` has no
mined-branch key. A kind that is not a deposit material (`food`, `fodder`) is carried by the map and
published but placed by no dig pass.

**The chief takes over everything when he arrives.** The first managing pass that sees a band with a
leader (`manage_dig_rows`, the turn's labor pass or any command restaff) gives it an order - owner
`Chief`, `starting_target[kind]`, priority Normal - for every ordered kind it holds none for, and
queues the kinds on `LaborAllocation::unannounced_takeover` (saved). `leadership::advance_leadership`
drains that queue into **one `Extraction`-kind feed line per band** (`announce_chief_takeover`):
*"Orrin is chief of Bitterbrook — he takes over the band's work: he keeps 20 turns of food, 30 stone and 30 wood on hand."* (food and fodder read as turns, a material as an amount, the turns first; **fodder is left out while no tamed or penned herd the band keeps needs hay**, `last_fodder_need == 0`), or for a
council *"Bitterbrook's elders take over the band's work: they keep 20 turns of food, 30 stone and 30 wood on hand."* (not a
`LeaderEmerged` row: the turn orb reads that kind's `kind=`/`name=` detail as a new leader). The band's
existing dig rows of the kind are listed under the order (`adopt_pending`). An order the player released stays the player's - arrival
only creates missing orders.

**The three transitions** (`band_order <faction> <band> <kind> set <target> <priority>` | `release` |
`claim`, `BandOrderCommand`, proto field 97; each restaffs at once):

- **`set`** stores target and priority (an existing order keeps its owner; a kind with none starts as the
  chief's). Refused for a target of 0 (*"A stone order needs a target above zero - choose Crew it
  yourself to work it by hand."*) and for a kind not in `ordered_kinds` (*"wood takes no order - it is
  crewed by hand with assign_labor."*).
- **`release`** (*Crew it yourself*, `release_order`): owner becomes `Player`. Every row the order lists
  is unlisted (`release_row`) and **stays where it is**: its `max_workers` is the crew it was staffed with
  (at least 1, so a never-renewing dig keeps the count the hand-crew rule needs), its priority kept. No
  row is removed, so the cargo rule is not involved. `release <x> <y>` unlists ONE stand the same way
  and the order stays the chief's.
- **`claim`** (*Hand it to the chief*, `claim_order`): owner becomes `Chief` at the order's current target
  (the kind's `starting_target` if it never had one); the next managing pass lists every dig row of the
  kind (`adopt_pending`, as arrival does). `claim <x> <y>` lists ONE player stand (`claim_row`); the
  next pass clears its Max and applies the chief's floor rules.

Every one is refused for a band with no leader (*"<Band> has no leader yet - crew stone by hand."*).

**A hand command on a row the chief LISTS** (`assign_labor extract`, `stop_labor`, `work_priority`) is
refused naming the keeper (`keep_on_hand::order_refusal`, `Keeper::of`, asked of `row_order(target)`):
*"Orrin keeps stone on hand - choose Crew it yourself to work it by hand."*, and for a council
*"Bitterbrook's elders keep stone on hand - ..."*. The band's own name is used (`BandName`), its
`Band <id>` label only where it has none. The same commands on an unlisted stand, or on a site with no
row (which creates a player row, never listed), are accepted. The staffing preview refuses a listed
row with `material_is_kept_on_hand` and nothing else. The never-renewing-dig-with-no-count rule applies
to a player stand as before. `abandon` of a working and the `quarry` build verb are unchanged.

### Stands are listed one by one (#860)

`LaborAllocation::order_rows` holds the chief's roster for every order: `source_key` is `f:<x>,<y>` for
a forage patch, `h:<herd id>` for a herd and **`d:<material>:<x>,<y>`** for a working
(`keep_on_hand::dig_key`). A row not listed is the player's whoever owns the order - `row_order` /
`order_of_row` answer `None` for it, so `order_crew` and `order_take` count the chief's rows only, the
wire's `orderKind` is empty and `chiefOwned` false (as for a player food row under a chief-owned food
order).

- **`manage_dig_rows` only creates, moves, retires and staffs LISTED rows.** A row it creates is listed
  on creation. It never touches a player stand's floor, Max or existence, and a site the player crews is
  not a candidate (one row per site per material). The old "a hand-made row on a set site is taken over
  (Max cleared)" rule is gone: a hand row becomes the chief's only by arrival, a whole-kind `claim`
  (both through `adopt_pending`) or a row `claim <x> <y>`.
- **The want counts the player's stands.** What the player's stands of the material brought in last
  turn (`last_yields` material amount, the reading `order_take` uses) is subtracted from the want before
  the chief's sites are dealt, as food subtracts every non-chief row; the published `sustainable` adds
  it back. `order_take` stays the chief's rows' take, as food's does.
- **`band_order <f> <b> <material> release|claim <x> <y>`** moves one stand. Refused (*"<Band> has no
  <kind> row there for the chief to hand over / take back."*) when the order is not the chief's, the band
  has no row at that address, or the row is already on the asked side. A herd id is no stand of a
  material. `set_order` on a kind with no order starts it as the chief's and adopts the existing rows,
  as arrival does. **A row the player hands over one at a time is never retired by the chief's pass**
  (`LaborAllocation::handed_rows`, set by `claim_row`, cleared by `release_row`, saved, inside equality):
  outside his chosen set (a stand ranked below it or assigned to the other
  order) it stays listed at zero hands, in reserve, and a row he listed himself is still retired when he
  drops it.
- **Wire for the client**: a player stand under a chief-owned material reads `orderKind` "" and
  `chiefOwned` false, a listed stand `orderKind` = the material and `chiefOwned` true; the order's own
  `BandOrderState` is unchanged.

- **on hand** = `LocalStore::material_total` (the store only - not a load at the site or on the road;
  overshooting by a pack is accepted). **deficit** = target - on hand.
- **draw** = `LaborAllocation::material_draw(m)`: the sum of three seams, each last turn's figure -
  `last_material_need` (the holdings' upkeep), `last_road_material_bill` (written by
  `bill_and_stock_roads` from the roads the band keeps) and `last_build_material_draw` (written by
  `advance_labor_allocation` from the funded builds' wants). Published as `BandOrderState.draw`.
- **the want** = last turn's draw (the steady take: every draw on the store, builds included) plus,
  while below the target, `deficit x store_refill_aggressiveness` (**0.25**, validated in `[0, 1]`, a
  playtest dial; `0` = the baseline alone, `1` = the whole deficit in one turn); at or above the target the
  draw alone. The managing pass splits it across the sites (below) and staffing reads each row's part.
- **staffing** (`extract_input`, for a row a `Chief`-owned order lists): the row reads its **share**
  (`LaborAllocation::keep_share(kind, tile)`, written by `manage_dig_rows` before every staffing). Share
  zero (no draw and at or above the target) -> take 0, reach `Nothing`, nobody digs, **the row's keepers
  still come** (`keep_hands`). Otherwise the row's STEADY crew is its whole share: `hold_take =
  useful_take = share.take`, `ReachTarget::Take(share.take)` (the baseline and the catch-up are both the worked tier,
  ahead of builds), capped by the room (`deposit_crew_needed`'s own sizing). A row with no
  share (a pinned row off the set) is staffed to nobody. The order's priority ranks the rows.

**The game picks the sites and owns the rows it lists while the chief holds the order**
(`keep_on_hand::manage_dig_rows`, run at the head of the labor pass before staffing and by every command
restaff, `staffing::managed_dig_allocation`; a band that crews by hand is not touched, nor is a stand the player crews). Candidates are
the faction's discovered tiles holding the material (the `deposit_states` fog gate) with something
reachable above `DEPOSIT_EMPTY`; opened or not (`ClaimSources::working` derives the unopened one).
Candidates are filtered to the chief's fence and to ground that can hold the branch's working rung
("Closest site first"), then ordered **nearest to camp first** (`DigSiteInputs::distance`); only among equally
near sites does `SiteRank` break the tie: most **net per hand** - what one hand brings HOME a turn: `per_hand` (`yield_per_worker_turn` of the working's ladder position plus the best `deposit_take_per_worker` among kits whose items the band holds live) run through the work-party caravan forecast (`work_party::forecast_caravan`, one hand posted over `resolve_walk`'s walk from the apron with the road bonus, the pack `material_pack(haul carry, weight)` at the best live kit's haul carry) - then **the most the tile can give a turn** (`gives`), then tile order. Pinned by `tests/keep_on_hand.rs::{a_site_that_can_hold_a_quarry_beats_a_nearer_scatter_and_a_tie_goes_to_the_nearer, a_thin_stand_nearer_than_a_big_forest_is_never_the_stores_site, a_far_face_past_the_fence_is_never_picked_whatever_the_kit, a_scatter_too_thin_for_a_quarry_is_never_a_store_site}`.

**As many rows as the want needs.** Walking the ranking, each site gets a share of the want: up to its
**cap** - what it gives a turn at the order's floor without drawing it down (for a site that regrows,
`deposit_regrowth(floor_stock) - floor_stock`, the same figure `extract_input` calls the hold) **plus its
stock above the floor spread over `keep_on_hand_refill_turns`** (`max(0, stock - floor_stock) / refill`; no new
lever), and never more than a full tile crew takes (`per_hand x tile_worker_cap`). The floor stays the floor:
the chief never draws a stand below `deposit_effective_floor`. A deposit that never regrows
(`NEVER_RENEWS`) is **unbounded**, as before. The walk stops when the want is covered. So a full stand is asked
for its stock, and the hands stack on rich stands instead of one head per stand: the want is not split into
slivers each rounding up to a head. The best site is always in the set, so a band at target keeps its row
(staffed to nobody); stone's unbounded share means stone ends with one row; wood takes the nearest stands
until their caps cover the want. The hold part of the draw is dealt down the same ranking. One `Extract { tile, material }` row per set site: a row on a set site stays (the set's order
changing moves nothing), a site that lacks one gets one (`max_workers = None`, the working's default kit
for its rung, priority = the order's), a row on any other site is retired - all under the cargo rule
below.

**The chief never overdraws.** Every row of his carries the Best floor on a material that regrows
(`DEFAULT_ESCAPEMENT_FLOOR`, **0.5** - the `MSY_BIOMASS_FRACTION` the client's *Best* preset sends) and the
strip-it-bare floor on one that never does (rock has no regrowth to protect); a row adopted from the
player keeps a higher floor if it had one and is never worked below the site's. When every candidate's
regrowth together is below the draw he still works every site at Best and the pile runs down: the order
publishes the shortfall as `BandOrderState.sustainable` (`LaborAllocation::keep_sustainable[kind]`, the
total the candidate sites give a turn at the floor; for a material that never regrows the larger of the
want and the draw, so it never reads short). The client warns when `sustainable < draw`. **`sustainable` is
regrowth only**: the stock above the floor that a site's cap adds is not folded into it.

> **The cargo rule.** A row is *pinned* (`row_is_pinned`) while its party is out
> (`LaborAssignment::party`), a walk of that source is on `homeward`, or a build is declared on its
> site. A pinned row neither moves nor goes - a takeover waits for it: it is staffed to nobody once the
> order says so, its party walks home through the ordinary cut path, and the first pass that finds it
> unpinned moves or removes it. No stand-down code runs in the manager, so no path can strand a load.
> A release removes no row.
>
> **A declared build never loses its band.** Every path that retires or moves a chief's row reads the pin
> (`source_pinned`: the manager, `retire_listed_row`, the nearest-band backstop, the dig manager), so a band
> keeps a patch or herd until its build is finished or cancelled; a pinned row is staffed by the ordinary deal.
> **One band of the people declares a source's build**: `labor_commands::the_band_that_holds_the_source` gives
> `queue_build_on_working_bands` the band that already declares it, else the nearest working band (ties to the
> lower `BandId`) - a build declared on every working band pinned both rows, so neither could retire and two
> crews were asked for one patch. And a chief never proposes a build on a source another band of his people
> declares one on (`chief_proposals::candidates`). Pinned by
> `tests/chief_builds_crewed.rs::a_declared_build_never_loses_its_band_and_is_never_declared_twice`.

**Wire** (`PopulationCohortState.bandOrders`, appended): one `BandOrderState { kind, target, priority,
chiefOwned, draw, onHand, hasSite, siteX, siteY, sustainable }` per order the allocation holds, **published only for
a band with a leader** (own bands only). `onHand` is the band's material store total of the kind (`0`
for `food`/`fodder` until their kinds are ordered); `hasSite` / `siteX` / `siteY` the best site the
managing pass ranked first this turn; `sustainable` the total its candidate sites give a turn at the order's floor (above). Every row of the kind is an ordinary `LaborAssignment`; the dig rows is an ordinary `LaborAssignment` (`kind` extract) on the site.
Native decode key `band_orders` (one dict per order, `priority` the lowercase word). `SAVE_FORMAT_VERSION`
64.

**What holds an order up** (`BandOrderState.limit` / `limitItem` / `limitCount` / `landGives`,
appended; derived in `snapshot::population::apply_order_limits` once the band's rows are published).
The hands wanted are `refillWanted` (the listed rows' refill crew plus the unlisted sources' heads,
counted at what a worker with the band's kit takes: a dig row's `per_hand` includes the best live
kit, a food probe's per-hand rate is struck by `forage_input` / `hunt_input` over the band's own kit
coverage); the hands short are the hold crew's shortfall (`holdWanted - holdHeads`) plus the refill's
(`refillWanted - refillHeads`). `limit` is exactly one of, **decided in this order**:

| `limit` | when | other fields |
|---|---|---|
| `"kit"` (full tile) | a row the order lists has a full tile (`StaffedCrew::tile_short > 0`) **and** a full row reads a `kitToe` line with `required > filled` - whether or not any hands are short | `limitItem` is that line's item id; `limitCount` is the units of it the order's listed rows lack, `ceil(sum of (required - filled))` over every listed row's lines for the item |
| `"full"` | a listed row's tile is full and no full row is short of kit: the site holds no more hands | |
| `"land"` | the hands wanted exceed the band's staffable pool (`LaborAllocation::order_pool`, `staffing::staffable_pool` as the last managing pass read it), **or** every candidate site's cap summed (`LaborAllocation::keep_reach[kind].gives`) is below the order's want net of what the player's own rows bring in | `refillWanted` is capped at the pool (never a hand count larger than the band); `landGives` is the sum of the caps (`0` where a never-renewing deposit makes the land unbounded) |
| `"kit"` (idle hands) | hands short, the band's idle hands (`idleWorkers`, what the deal left unused) number at least the heads short, and a row the order lists reads a `kitToe` line with `required > filled` | `limitItem` and `limitCount` as above |
| `"hands"` | hands short, nothing above | |
| `""` | no hands short | |

The full-tile rows come first because a full tile is why the take falls short even with nobody short
of hands: the client reads the take against the draw to say whether the order is falling and uses
`limit` / `limitItem` / `limitCount` to say why. Pinned by `snapshot::population::order_limit_tests`.

`keep_reach` and `order_pool` are derived allocation fields written by the managing pass (outside equality,
saved with the allocation). The sites' caps include stock above the floor, so an order the land can give is
not called land-bound for want of regrowth.

### The food and fodder orders (#860)

Engine: `core_sim/src/food_orders.rs` (`manage_food_orders`, run right after `manage_dig_rows` by the
labor pass and by every command restaff), `staffing::probe_source`, `staffing::apply_chief_share`.

- **Currency.** `target` and `onHand` are in **turns**; `draw` is units a turn. Food: `onHand` = the
  larder (`stores.get(FOOD)`) **plus the food in the stores the band owns within reach**
  (`fixed_store::reachable_stores`, the helper the runway reads; `OrderReadings::of` is the one place
  the figure is built, from `fixed_store::reachable_food` / `reachable_food_in_world`) over
  `PopulationCohort::last_food_need` (what the meal was measured against
  - the sim's own need figure, not a second one); fodder: the `FODDER` store over
  `LaborAllocation::last_fodder_need` (what the tamed and penned herds need beyond their grazing). `hasConsumers` is false
  for fodder while `last_fodder_need` is 0, and the order then wants nothing and runs no rows. Every
  reader of the food order's on-hand sees the larder-plus-stores figure: the managing pass's want, the
  wire's `onHand` and the order limit, `food_order_is_falling` (the proposal trigger) and
  `leadership::judge_leader`'s met / falling. A pit out of reach is not counted.
- **The want** = the draw plus the deficit (`(target - turns) * draw`) over `keep_on_hand_refill_turns`
  below the target, and **the draw itself at or above it** (the band eats every turn, so the keep-up crew
  still works - unlike a material, where nobody works at the target).
- **Sources.** Every known forage patch and every visible herbivore herd, not range-gated: past the apron the row posts a party and the walk lowers its net per hand, and a source whose food would rot on the way home is no candidate (below),
  probed through the staffing's own reading (`probe_source` runs `forage_input` / `hunt_input` on a
  hypothetical row), so a herd the band's kit cannot wound is no candidate. **A patch the band's crew
  would take nothing from is no candidate either**: the probe's gather season is `forage::gather_season`,
  which is zero for a patch still at the wild rung on ground the wild rung refuses (off a gathering site;
  `intensification.md` -> "Site relaxations"), so the probe finds no useful take. A Tended or Farm patch
  the band holds off-site keeps its season and stays a candidate. A chief row on ground that has become
  ineligible is retired by the ordinary retirement and cargo rules. Ranked by the order's
  net product per hand (the product per hand at the floor, kitted as the band is, run through the work-party caravan forecast over the walk past the apron at the best live kit's carry: baskets for a gather, the sled's pack for a hunt; `keep_on_hand::caravan_net_per_hand`, the helper the dig sites share), then the most the source gives a turn at the floor (`cap_units`), then the source key. There is no "shortest walk" key; distance acts only through the net figure. Candidates are not range-gated: a source past the apron is a candidate whose net per hand the walk lowers, exactly as for a dig site, **except that a food source is priced net of the walk's transit rot** (`work_party::TransitRot`, built by `TransitRot::of_herd` / `TransitRot::of_patch`, the constructors the hunt and forage caravan forecasts use: a herd's one keeping class, a patch's basket shares, against the keeping table). A pack whose walk is at least its class's shelf life lands none of it (flesh keeps 4 turns), so a source whose net per hand is nothing is **no candidate**: it is never listed and never counts toward `keep_reach` / `land_gives`. That is the range bound, with no distance lever of its own. A fodder candidate carries no rot (hay has no keeping class) and dig sites pass `NO_TRANSIT_ROT` (a material keeps). The band's eat-in-time cap (`TransitRot::eaten_at`) is not applied. Pinned by `food_orders::inside_the_apron_a_bigger_patch_is_ranked_over_a_nearer_thin_one`.
  Each is given a share up to its cap (what it gives at the floor without being drawn down plus its stock
  above the floor over `keep_on_hand_refill_turns`, never more than `tile_worker_cap` hands take;
  `staffing::SourceProbe::cap`), best first, until the want is covered; the share is written as a `KeepShare` (`hold`/`take` in biomass, `herd` set for a hunt
  row) that `apply_chief_share` turns into the row's hold, reach and useful takes.
- **The order a source belongs to is re-read every pass, and a fodder order with no hay eaters feeds
  nothing.** Each pass moves a listed row to the order `food_orders::product_kind` names for its source now
  (food unless it gives strictly more fodder than food per hand), so a row stamped under the other order (an
  approval's stamp, a crop since changed) is not capped at its old order's one head. **Where nothing draws on
  hay** (`last_fodder_need == 0`, or the fodder order is not the chief's: `fodder_wanted` in
  `manage_food_orders`) **a source that gives ANY food is the food order's whatever it gives of fodder**, and a
  hay-only source is no candidate: a gathering site whose basket is richer in hay than in food was filed under a
  fodder order with no want and left idle (the town scenario's third band had 83 idle hands three turns in).
- **A forageable site with a build is one site** (`Candidate::build_site`: a declared build on the patch). It is
  listed ahead of the net-per-hand ranking and takes the **full harvest crew** the land gives at the floor (the
  probe's `cap`, which honours the order's floor and draws the stock above it only over `keep_on_hand_refill_turns`),
  whatever the want says (every listed row's hold is its full share, build site or not - see "A listed row's steady crew
  is its whole share" below - so the deal dog-piles the site's harvest crew with its builders); the heads are written to `LaborAllocation::keep_build_sites`
  (listed or not) for the proposals' wait. **The figure is capped at what the deal can seat**: the staffing's apply
  (`LaborAllocation::cap_keep_build_sites`) limits each entry to its row's `StaffedCrew::reach_crew` (after the row's
  Max, the tile's room and the land's cap), so `band_has_a_build_short_of_builders` compares against the crew the deal targets and never waits for one it cannot give. A patch nothing can be gathered from (off a gathering site, still wild) is no candidate, so
  its build gets builders and no harvest row. When the improvement completes the ordinary ranking fills the
  site, since an improved tile yields more per hand.
- **The listing keeps what it has posted.** A build site's crew is extra to the want (it takes none of it), so each build
  the chief lists no longer covers the want sooner and pushes a lower-ranked row off the list; the rows with a standing
  party are listed ahead of the net-per-hand ranking (their hands are away for the whole walk, so dropping one costs the
  pool those hands for turns); and a row the deal already staffs is budgeted at the crew the deal gave it (its last
  `reach_crew`, never more than the estimate), where the per-hand estimate overshot a hunt's whole-hunter crew and the
  surplus budget pushed far parties off the list.
- **The chief lists only as many sources as his hands cover.** Listing stops when the want is covered
  OR the heads the listed set takes reach his head budget, so the staffing's one-head-per-row round
  robin never spreads a few hands over many weak patches. A listed source takes `ceil(share units /
  units per hand at the floor)` heads, at least one (`MIN_HEADS_PER_SOURCE`; the share's `take` is
  biomass, not hands); the source that crosses the budget is still listed, the rest are not and retire
  like any unlisted chief row. **A listed source costs the hands the deal will seat on it plus the crafters of the gear they lack**: the heads the shelf can arm are struck at the kitted rate and the rest of the take is worked bare at the bare rate (`Candidate::bare_units_per_hand`, a probe over an empty shelf; a source nobody can work bare takes the heads the shelf arms), so the listing never budgets fewer hands than the hold crew the deal funds. The gear itself
  (`food_orders::GearBill`): per item of the source's default kit (`staffing::source_gear_wants`, the baskets of a
  forage row, the spears and sled of a hunt) the units the live shelf cannot arm - the shelf consumed in listing
  order - times the `crafters_per_item` of the first recipe the band knows that makes the item (`GearCrafters`; none
  known: nobody counted), so the basket order auto-craft queues is sized to the patches actually listed and grows
  patch by patch. Build-site candidates are listed first and
  pay the same. **An order making that gear is not charged a second time**: the claim of the orders
  making any item a candidate's crew wants comes back to the pool (`bench_hands` less `GearCrafters::claimed_for`),
  the listing's own bill standing for it;
  build-tool orders and every other order keep their claim off it. A row-gear order therefore never makes the listing retire a
  row he works: the order is sized from the listed rows' own gear lack, and the listing already holds back its crafters. The budget is `FoodInputs::pool` (`staffing::staffable_pool`: working
  hands less the walkers and every hand-set crew) **less `FoodInputs::bench_hands`** (the bench's claim:
  `BandBench::claimed_total`, the sum of the crews the deal seated on the orders - the staffing's own figure, no second formula
  and no lever; `LaborAllocation::order_pool` carries the same net pool, so a want the bench left no hands
  for reads `limit: hands`) less the last staffing
  (`StaffedCrew::total`) of the dig rows, the builders, and the chief's improvement and pinned rows of
  the order that no candidate stands for. A player's forage or hunt row is not subtracted: staffing
  deals every forage and hunt row from the one pool, so its last crew is a result, not a claim - and
  subtracting it left the chief a zero budget behind a crew the player had stacked on one patch. The
  budget is shared across the orders in fill order (Priority, food first on a tie), so fodder gets what
  food left. The heads the unlisted sources would have asked for are
  `LaborAllocation::keep_unlisted_heads`, added to `refillWanted` in `band_order_rows`, so the order
  line keeps reading the full want ("N hands short"). Pinned by `food_orders::a_chief_lists_only_as_many_sources_as_his_hands_cover_so_the_best_one_gets_a_crew` and, so the chief leaves the bench its room, `food_orders::the_chiefs_head_budget_leaves_the_hands_a_build_tool_order_claims`, `food_orders::each_listed_source_pays_the_crafters_of_the_gear_its_harvesters_lack`, `food_orders::a_row_gear_order_is_priced_by_the_listing_and_a_build_tool_order_is_netted_off_the_pool`, `food_orders::a_build_sites_share_is_held_in_full_and_a_plain_rows_is_capped_by_the_draw`, `tests/chief_food_dog_pile.rs` and `tests/bench_and_far_rows.rs::a_basket_order_never_walks_the_chiefs_food_rows_home` and `tests/bench_and_far_rows.rs::a_listed_food_row_is_crewed_to_its_hold_crew_on_every_turn_the_bench_has_crafters`. The order is first queued by auto-craft AFTER the labor pass, so that turn's listing prices its gear from the recipe book rather than from an order: the staffing keeps the posted parties whole (next section) and the next turn's listing reads the order's stamped claim as the crafters already covered.
- **Floors.** Best (`DEFAULT_ESCAPEMENT_FLOOR`) below the target, `band_orders.learning_floor` at or
  above it; never lower than Best. A chief's forage row carries the whole basket.
- **One patch, one order.** A candidate belongs to the order whose product it gives more of per hand
  (fodder only when strictly more). Orders are filled in Priority order, food first on a tie; what every
  row that is not this order's chief row brings in of this order's product (the player's rows, the
  other order's rows - at their site's sustainable take) is subtracted from the want first.
- **Rows are listed one by one.** `LaborAllocation::order_rows` (source key `f:<x>,<y>` / `h:<herd id>`
  / `d:<material>:<x>,<y>` -> order kind) is the chief's roster. A row not in it is the player's whoever owns the kind: the chief
  never changes its floor, Max, selection or existence, hand commands on it work, and its take counts
  toward the order. `band_order <f> <b> food|fodder release|claim [<x> <y> | <herd id>]` moves one row
  (a released row's Max is its last crew, at least 1, floor and selection kept); without a row it moves
  the whole kind. Arrival and a whole-kind claim adopt every existing forage and hunt row
  (`adopt_pending`) under the order its product belongs to. Hand commands on a listed row are refused
  with the step-1 sentence.
- **The chief's food rows are ordinary sites.** They are funded in the closest-first order ("Closest site first, each fully funded"), kitted heads where the shelf can arm one (the baskets of a gathering row, the sled of a hauling one) and bare past it; the chief lists his food sites closest first too, so a near site is never displaced by a far one. `order_crew` counts every head in `holdHeads` / `refillHeads`.
- **Hunting herds move.** Each pass re-ranks. A hunt row whose herd is still a candidate stays; one
  whose herd is gone, out of sight or no longer huntable is retired and the next best herd takes its
  share - unless the row is pinned (`food_orders::source_pinned`: a party out, a walk of its cargo home,
  or a build declared on its source), in which case it stays at no share until the pass that finds it
  unpinned. **A row on an improvement** (a tended patch or Field, a tamed herd or a pen) is never retired
  by the chief, even at a zero share, so its keepers keep coming; he never starts a build.
- **A listed row's steady crew is its whole share, struck with every head armed.** `KeepShare::hold` equals `take` on
  every row the chief lists (the order's draw no longer splits a plain row into a hold part and a refill part), so the
  crew the listing prices (`price_food_row` over `hold_heads(row, EVERY_HEAD_ARMED)`), the gear order is sized to
  (`committed_gear_lacks`) and the deal funds (the worked tier) are one number: the published `reach_crew == useful_crew ==
  hold_crew`, and `refillHeads` / `refillWanted` read nothing. What falls at the target is the steady crew itself (the
  want is the draw alone, no deficit on top). Pinned by `food_orders::{a_listed_rows_steady_crew_is_its_whole_share_a_build_site_or_not,
  with_larder_and_pit_at_the_target_the_chief_stops_refilling}`.
- **Gear first inside the site, and the order is sized to the kit actually missing.** The order the chief queues for
  his jobs' kit (`queue_chief_gear_orders` -> `auto_craft::ensure_gear_order`) owes exactly `lack` items, `lack` = kitted
  steady heads (his listed food rows' `hold_heads` at `EVERY_HEAD_ARMED` and his declared builds' builder caps) less the
  kit live on the shelf, times `crafters_per_item` crafters; it is cut as well as grown (never under the items already in
  flight), and an auto order whose item nobody lacks any more is cut to what is in flight, so no crafter is held for kit
  nobody needs. Its crafters are dealt in the slot of the food site whose crew lacks the kit, ahead of that site's own crew, and may
  take that site's bare gatherers: a bare hand is hardly useful beyond the first forage sites. Pinned by `chief_food_dog_pile::the_basket_order_is_sized_to_the_patches_listed_and_baskets_get_made`.
- **The order's crew and take** (`BandOrderState.holdHeads` / `holdWanted` / `refillHeads` /
  `refillWanted` / `take`, for every kind): the staffing's own numbers, not a re-derivation.
  `LaborAllocation::order_crew(kind)` sums over the order's rows (`order_of_row`: the forage, hunt and dig rows `order_rows` lists) each row's `StaffedCrew`: the
  `hold_crew` is the keep-up heads wanted, `reach_crew - hold_crew` the refill heads wanted
  (zero when the share has no refill, at or above the target), and the heads staffed
  (`total()`) fill the hold crew first and then the refill, so `holdHeads = min(staffed, hold_wanted)` and
  `refillHeads = min(staffed - holdHeads, refill_wanted)`. A short band therefore staffs a High
  order's keep-up crew in full and a Low order's short (`holdHeads < holdWanted`). `take` is
  `order_take(kind)`: what the order's rows brought in LAST turn (`last_yields`: `actual` for food,
  `fodder` for hay, the material's amount for a material), in the order's units a turn. The client's
  "back to the target in about T turns" is `(target - onHand) * draw / (take - draw)` for food and
  fodder (turns times a per-turn draw) and `(target - onHand) / (take - draw)` for a material.
- **Wire.** `BandOrderState.hasConsumers`; `LaborAssignmentState.orderKind` (the order that lists the
  row, empty for a player-crewed row; a listed dig row names the material) and
  `chiefOwned`. Every store a row fills is already on the row: `actualYield` (food), `fodderYield`,
  `materialYield` (fibre, hide, bone).

Pinned by `tests/keep_on_hand.rs` (arrival at the starting target and the one feed line, staffing below
and at target, the ranking, the cargo rule, arrival listing a hand row, a player stand under a chief-owned order staying the player's across
turns and shrinking the want, one stand released and claimed back, release keeping the row with
its crew as the Max, claim clearing it, a player-owned kind crewed by hand under a chief, a leaderless
band untouched) and `server::tests::{one_stand_can_be_crewed_by_hand_while_the_material_stays_the_chiefs,
a_band_order_needs_a_leader_and_the_chief_owns_the_material_until_it_is_released,
an_elders_council_is_named_in_the_refusal, a_never_renewing_dig_with_no_count_is_refused_and_a_count_is_not}`.

**Wire** (`LaborAssignment`, appended): `maxWorkers` (`0` = no Max), `holdCrew`, `reachCrew`,
`usefulCrew` (the steady crew the deal funds a site to, keepers included, after the Max), `keepersStaffed`, `kittedStaffed`, `bareStaffed` (the last three sum to `workers` on a staffed row).
`SAVE_FORMAT_VERSION` 52 (the staffing), 53 (the dig load).

**Approximations to know.** The command-time restaff reads the world before the coming turn's
regrowth, while the turn staffs after it, so a row's crew can move by a hand between the seed and the
turn. The herd it reads is `fauna::next_turns_quarry`: regrown, then less the predation the herd
suffered last turn (`Herd::predator_eaten_this_turn`, held at the predation escapement floor), so a
warren a pack eats back to its floor every turn is not staffed for a regrowth the turn will not hand
over (`predated_restaff`). `HuntProjection::step`'s first between-turns step (`ProjectionStart::BeforeRegrowth`)
takes the same predation through the same helper, so the row's published `realized` / arrivals and the
crew curve read one stock; later projected steps carry none (the stamp resets on the clone), and an
`AfterRegrowth` start reads the turn's real post-predation stock (`fauna::tests::a_between_turns_projection_takes_the_predation_the_curve_takes`). Several bands of DIFFERENT peoples working one source each staff their share of the keeping bill (within one people a take source has one band, "One band of a people per source"). A band's gear that
the turn settles after staffing (the pools' and the keeping's issue) is not in the staffing's shelf.

Pinned by `staffing::tests` (the passes, in order, against a shelf), `labor_allocation` (the
re-staff on a smaller pool and the turn's staffed rows), `shedding_order::a_smaller_pool_restaffs_the_rows_and_sheds_nothing`,
`take_kit_claims` (granted claims against asks) and `server::tests` (`stop_labor`, the Max on
`assign_labor`).

### A chief proposes a build; the player approves it (#911)

Engine: `core_sim/src/chief_proposals.rs` (the pass, `approve_proposal`, `defer_proposal`), the gates in
`core_sim/src/build_gates.rs`, the state in `ChiefProposalBook` (`SimState`, `SAVE_FORMAT_VERSION` 71).
**The chief never declares a build.** Whenever a band has a leader and `BandWorkforce::idle() > 0`,
`advance_chief_proposals` (an exclusive system in the Population chain, after `deposit_into_stores` and
before `advance_leadership`) offers **one** build and the player answers it. A leaderless band gets none
and works as it did.

- **Candidates are every build the band could declare now**: the next rung above what the band holds on
  each band-kind branch (the rack) and, on the band's own tile, each tile-kind branch (the pit, a
  monument); plus every verb rung on a source the band **already works** - a forage patch, a herd or a
  deposit it holds a crew row on (`LaborAssignment` that is staffed or has hands), because the row exists.
  He never proposes starting work on a source the band has no row on. Eligibility is the one gate set
  `build <verb>` runs (`build_gates::{validate_band_verb, validate_tile_verb, validate_improvement}`, which
  `bin/server.rs` wraps through `build_gates::with_scene`), so a proposal can never be one the command would
  refuse, and `!LaborAllocation::has_build` on the source. Road builds are not candidates.
  Build keys: `branch:rung` (band), `branch:rung@x,y` (tile or patch), `branch:rung@<herd id>` (herd),
  `branch:rung@x,y:<material>` (deposit).
- **Rank**: a build that adds or saves food first, most food first (a storage rung's value is its
  `storageSaves.foodSaved`, gated by `band_orders.storage_build_min_saved`; a storage rung below the lever
  is not a candidate; a patch rung's value is `forage::rung_payoff` at the destination less the held rung, a
  herd rung's the sustained MSY at the destination block less the held block at the species' hunt yield -
  the figures `chief_proposals::source_food_gain` reads; a deposit rung has none), then builds with no food figure in ladder order (branch order, rung order), then
  the build key.
- **A material shortfall rides the proposal.** A rung whose `build.materials` the band does not hold is
  still eligible when the material is an ordered kind (`band_orders.ordered_kinds`) and its order is not
  the player's; the proposal carries `KeepRaise { material, from, to }` with `from` the order's target
  (`starting_target` where there is none) and `to = from + ceil(pile)`. A material that cannot be gathered
  makes the build ineligible.
- **The chief waits until the builds underway are full.** Before any trigger offers anything,
  `refresh_proposals` asks `staffing::band_has_a_build_short_of_builders`: a declared build of the band's own
  (not a levy row's) whose last-staffed `BuildCrew` holds fewer builders than its cap, **or, on a forageable patch,
  whose chief row holds fewer heads than the full harvest crew the food order asked for there
  (`LaborAllocation::keep_build_sites`)**, and which can make progress
  (`build_can_progress`: no refusing gate, no materials stall) holds the offer back for that refresh. A build that can progress and holds fewer builders than its cap is short; a stalled one does not. A build is planned as if it gets its
  maximum builders, and the next one is offered once the builds underway have them and their sites their harvesters.
  **The chief offers a build only if the deal would crew it in full** (`staffing::builds_held_in_full`, above): the offer is judged by the closest-first deal with the build declared, so repeated approvals in one turn stop when the hands run out.
The earlier check alone
  passed 24 times for Millstone because it read the crews of the approval's own restaff, where the band still had
  idle hands and no bench order: it looked full while the turn's deal then spent the hands on the other rows and the
  bench. **The chief's own listing counts the same builds**: `FoodInputs::build_heads` is
  `LaborAllocation::builders_wanted` (every build's published cap), read by the labor pass BEFORE it clears the
  crews for the turn's staffing (it used to read the cleared crews, so the listing spent the whole pool on rows and
  the builds starved); it is held back from the NEW food sites' share of the head budget, never from a worked row's: a site the band already works (a crew or a party out last turn) keeps its steady crew before any build gets a hand, the deal's own order, so the builders get what the worked rows leave. Pinned by
  `tests/chief_builds_crewed.rs::{every_approved_build_is_crewed_on_the_turns_after_the_approvals,
  the_offers_stop_when_the_hands_run_out_and_every_approved_build_is_crewed}` and
  `tests/food_orders.rs::the_chiefs_head_budget_leaves_the_builders_the_declared_builds_ask_for`.
  **A declared build is not exempt from the bench's claim**: the bench stands at camp and is crewed first, so a build's crew is the deal's; the bench's own claim stays (a pen ring or a works is built
  from what the bench makes, `scenario_loader::{the_herds_and_pens_playtest_file_places_thins_extends_and_recommits,
  the_playtest_ring_is_built_only_because_the_band_crafts_hurdles}`).
  **The chief works one site at a time** (see "A forageable site with a build is one site" under the food order).
- **The next build site is ranked by what it brings home after the walk.** `Candidate::landed` is the
  candidate's food gain times `food_orders::patch_landed_share` (the food order's own caravan forecast for a hand
  on that patch: the walk past the apron, the road bonus, the basket's transit rot; read through
  `staffing::with_dig_site_inputs`), and `rank` sorts on it ahead of the raw `food_saved`. A far patch loses to a
  near one of similar land; inside the apron and for a build that is not on a patch the two are equal.
- **Idle streak and the words.** `BandProposals::idle_turns` counts consecutive turns of idle hands (the
  turn's pass only). The escalation rung is 0 under `band_orders.proposal_idle_turns_notice` (**3**), 1 from
  it, 2 from `band_orders.proposal_idle_turns_wasted` (**8**). The proposal's text is resolved in the sim:
  `3 idle hands · Orrin proposes: dig a storage pit` / `3 hands idle 4 turns · ...` / `3 hands wasted for 9
  turns · ...`, then ` - 0.4 food a turn spoiling` where there is a food figure and ` (raises wood keep to
  13)` where there is a raise; a council reads `<Band>'s elders propose`. The phrase is the rung's
  `proposal_phrase` (`intensification_ladder.json`; absent: the verb and `label_fallback`).
- **Approve** (`approve_proposal <faction> <band>`): `chief_proposals::prepare_approval` re-runs the
  candidates (the offer may be stale) and refuses if the chosen build is gone. A band or tile build is then
  placed, and a forage patch's new row staged (`set_staffed_row`) and declared
  (`BuildJob::Climb(rung)`) by `commit_approval`; **a new forage row is listed under the chief's order of the kind it serves when he owns that order** (`keep_on_hand::claim_row`, as "Hand it to <leader>": in `order_rows` and `handed_rows`, so his pass never retires it and outside his chosen set it stays listed at zero hands; the kind is `food_orders::product_kind` over the probe's per-hand products, food unless the patch gives strictly more fodder), and stays the player's row when the player owns that order. The published row then reads `chiefOwned` true and `orderKind` `food`. A build on a worked source leaves that row's owner as it is; a build on a worked source is declared
  through `queue_build_on_working_bands`, the path a player's `build <verb>` on that source takes, and
  `commit_approval(.., declared = true)` follows. Both raise each keep order through
  `keep_on_hand::set_order` (priority kept), then the band is restaffed and reseeded. **That whole sequence is ONE
  library function, `chief_proposals::approve_proposal`**: the server's `approve_proposal` command handler only
  parses, selects the band and reports its `Err`, and the tests call the same function, so a test approves exactly as
  the player's click does. A stale offer comes back as `Err("That build is no longer possible.")`; a test helper checks
  the error rather than discarding it. The build is tracked on
  `BandProposals::approved` (completion: the improvement, patch or herd standing at or above the rung; a
  deposit build earns no order-met credit).
- **A rival seat answers the same way a player does** (`ai-driver.md` -> "Storage"): it reads
  `chiefProposals` off the wire and sends `approve_proposal` / `defer_proposal`. Nothing in the server knows
  which seat sent a command.
- **Not now** (`defer_proposal <faction> <band> <build_key>`): the key is hidden until `tick +
  band_orders.proposal_not_now_turns` (**20**); the next candidate is offered meanwhile. The build key is
  the rung's wire key, with `@x,y` for a tile build (`food_stores:storage_pit@4,9`).
- **New ground (Cultivate on a patch the band does not work).** Beside the worked-source verb rungs, the
  pass lists a Cultivate candidate on every in-range forage patch the band holds no row on, through the
  same gates as the player's `build cultivate`; a patch owned by another faction or worked by another band
  is skipped. Its food figure is the Tended payoff less the current payoff (0 on an off-site wild patch,
  which gives nothing today, so the figure is the whole Tended payoff). Approving it stages the forage
  row on the patch (the chief's when he owns the food order, the player's otherwise) and declares Tended in one step. Key `plant:tended@x,y`.
  **A new-ground offer may retire the poorest chief food sites to free its crew** (`chief_proposals::retirement_for`), from any trigger, and only new ground (a storage pit or a rung on a worked source is still refused when the free hands do not cover it). Where the gate refuses a new-ground offer only because the committed jobs spend the pool, the chief retires whole chief food rows - the forage and hunt rows listed under the food order, never a player's row, a row with a party out or cargo walking home or a build on its source (`food_orders::source_pinned`), nor a build site's harvest row - lowest `SourceYield::sustainable` first, the fewest whose freed hands (their dealt heads and the gear crafters dealt for them) let the gate's deal hold the build in full. Only rows no farther from camp than the farthest build the gate holds in full (the offered build and the chief's earlier ones) are candidates, because the deal funds closest first and a farther row holds no hand any of those builds is owed (`retirable_food_rows`' bound). Only rows whose summed sustainable yield is below the field's expected yield (`Candidate::food_saved`, the "+N food a turn once tended" the offer states) may go; where those rows cannot free enough hands the offer stays refused. The set rides the offer (`BandProposals::retires`, saved, not on the wire), the gate deals the allocation without those rows, `prepare_approval` carries the set and `commit_approval` removes the rows from the allocation and the chief's roster before the build is taken on, so the AI seat gets the same behavior. The offer's `reason` (and so its text) ends `replaces forage at 18,32 and 22,33`. The chief's listing may take a retired source up again afterwards, as a job newer than the build. A row on an improvement (`food_orders::row_is_improvement`) is never retired. **The new-ground candidate list skips a patch with no room above the learning floor** (`forage::patch_take_room`), because the build gate would refuse it (`BuildGate::Escapement`) and the offer could never be crewed; and **the build gate reads a patch regrown first where the staffing reads between turns** (`head_rung_gate`'s `patch_read_regrown_first`, set from `ProjectionStart::BeforeRegrowth`), so a command's restaff and the turn agree on a patch held at its floor. Pinned by `tests/chief_retires_poor_sites.rs`.
- **Second trigger: the food order is Falling.** A leaderful band whose food order reads Falling
  (`food_orders::food_order_is_falling`, the `OrderReadings::figures` verdict) is offered a proposal even
  with 0 idle hands. A Falling-only proposal offers only builds with a positive food figure. Text:
  `Food falling · <Keeper> proposes: cultivate the patch at (x, y) - +N food a turn once tended`; escalation
  2. When both triggers hold the idle wording wins. `trigger` records which fired.
- **Third trigger: hands working for almost nothing.** A led band with no idle hand and food not Falling is
  offered a proposal when its **low-yield hands** are above zero (`chief_proposals::low_yield_hands`): the take
  heads (kitted plus bare, never a whole keeper) summed over the rows the chief lists under the FOOD order
  (`order_rows` -> `food`; a player's row and another order's rows are not counted, nor a row with no take head)
  whose food per take head - the row's `last_yields[i].realized`, the forward projection, so a hunt between kills
  is not misread - is below `band_orders.proposal_low_yield_share` of one person's meal (`last_food_need` over the
  headcount; a band with no headcount or no need counts nothing). A row whose yield record is still empty
  (`SourceYield::ZERO`: no turn has worked it and no seed priced it, e.g. a row a command's restaff just listed)
  is not judged, since its `0` says nothing about its hands. **Precedence: idle hands, then Falling, then
  low-yield hands.** It offers **new ground only** (`Candidate::new_ground`, the off-site Cultivate), ranked as the
  other triggers rank, and no new-ground candidate means no proposal from it. Text `3 hands working for almost
  nothing · Orrin proposes: cultivate the patch at (x, y) - +0.4 food a turn once tended` (`1 hand` for one),
  escalation rung 1 (`LOW_YIELD_ESCALATION`), `ChiefProposalState.idle` the true idle count (0), trigger token
  `low_yield` (`TRIGGER_LOW_YIELD`).
- **Wire**: `ChiefProposal.trigger` (`"idle"`, `"food_falling"` or `"low_yield"`, appended to the table), native key
  `trigger`. The client's "Food falling" attention entry reads it. A rival seat approves a plant climb even
  when short of food (it costs hands, not food).
- **Leadership**: an approved build that completes counts once as an order met (`leadership.md`).
- **Wire**: `PopulationCohortState.chiefProposals` (zero or one `ChiefProposal`, own bands only), native key
  `chief_proposals`. The offer is refreshed by the turn's pass and by both commands, so a recapture after a
  command shows the new offer.

Pinned off the encoded frame by `tests/storage_branches.rs::{a_chief_with_idle_hands_proposes_storage_and_declares_nothing,
the_ranking_puts_food_first, the_material_keep_raise_is_carried, the_escalation_rungs_follow_the_levers,
a_completed_approved_build_counts_once_as_an_order_met}` and, through the real parser,
`server::tests::{a_chief_with_idle_hands_proposes_a_build_and_the_frame_carries_it,
approving_declares_the_build_and_raises_the_keep, not_now_hides_the_build_for_the_levers_turns_and_then_it_returns,
approving_with_no_proposal_is_refused}`.

### A food row's crew is priced ONCE, and the deal places what it prices

- **One arithmetic.** `staffing::price_food_row(heads, kit_wants, shelf_left, crafters_per_item)` is the only place a
  food row's gear is priced: the units a crew's heads want, the units the shelf arms and the crafters of the rest
  (`FoodRowPrice`; the caller draws the shelf down in commit order). The chief's listing (`GearBill::add`), the offer
  gate's listing all call it. A row is priced at its KITTED hold crew
  (`hold_heads(row, EVERY_HEAD_ARMED)`, carried to the listing as `SourceProbe::hold_crew`, floored by the standing party's
  hands) plus the crafters of the kits that crew lacks after the shelf; a bare crew is never a second price on the same hands.
  **The last row reached may cross the budget**: the listing lists it priced at the hands left.
- **The chief queues his jobs' gear orders before the deal.** When a build or a food row he took on has a crew lacking
  gear, `staffing::queue_chief_gear_orders` puts the bench order for it on the bench BEFORE `staff_rows_settled`
  (the labor pass after `manage_food_orders`, `restaff_band`, and each deal of the offer gate), whether or not auto-craft
  is on, because the job is his. `staffing::committed_gear_lacks` reads the whole lack (the kit items his listed food rows and declared builds want at their kitted steady crews, a row's hold crew under its Max and the tile's room, a build's builder cap, less the shelf's live units, per item) and
  `auto_craft::ensure_gear_order` queues it through `enqueue_auto` or grows the band's own auto order to still owe it
  (a player's order or a kit part is never touched); an item no known recipe makes queues nothing and is priced at
  no crafters. In the offer gate the gate queues its gear orders through the same `queue_chief_gear_orders` over a copy of the band's bench and
  carries the bench the first deal wrote into the second, and prices seats exactly as the turn does. The gate's rivals are
  the world's rows for the approval's restaff and the rows `settle_chief_sources` leaves (`settled_chief_allocations`) for
  the labor pass's deal.
- **A build that cannot progress is never "short".** `StaffedBand::stalled_builds` lists the declared builds whose Max is nobody on input; the offer gate (`builds_held_in_full`) skips them, so one lingering stalled build never holds every offer behind it.
- **Task tests**: `tests/chief_food_dog_pile.rs::{the_hands_reserved_for_the_chiefs_jobs_are_the_hands_the_turn_fields,
  no_band_holds_a_crowd_of_idle_hands_for_long}` (both runs, every band-turn); the offer gate's contract is
  `server::tests::a_chief_offers_nothing_while_a_build_is_short_of_builders` (the offer stands if and only if the deal
  holds it in full).

## One band of a people per source

> **A SITE TWO OF THE PLAYER'S BANDS WANT GOES TO THE BAND WHOSE CAMP IS CLOSER**, and the other band's chief lists his
> next-closest site. This holds for the chief's proposals as well as his listing: `chief_proposals::closer_chief_wants`
> drops a new-ground patch from a band's candidates when another band of the faction with a leader has a camp strictly
> closer (a tie goes to the lower `BandId`) and the patch inside its own apron and fence, so which band's offer is
> approved first never decides. Pinned by `closest_site_first::in_the_town_no_site_has_hands_while_a_closer_one_is_short`
> (Duskmere works (12,13) by turn 5).
>
> **THE NEAREST BAND TAKES IT.** A forage patch or herd that two chiefs of one people could both work goes to the
> band **nearest to it**: wrap-aware hex distance from the band's camp to the source's tile (a herd's current
> tile), `grid_utils::hex_distance_wrapped`, the distance the levy and the road carrier read; ties to the lower
> `BandId`. `source_holders::OtherBands::{blocks_candidate, outranks_my_listed_row}` carry it: a farther band's
> chief row does NOT block a nearer band's candidacy, and that row retires once the nearer band lists the source;
> a nearer band that does not list it (want covered, out of hands) leaves it to the next band, so land nobody
> nearer works is never locked out. **It is settled in one pass, whatever the band numbers.**
> `staffing::settle_chief_sources` (an exclusive system right before the labor pass) runs every led band's
> managing passes against the holdings of the round before, all bands at once, retires the rows the rule takes
> away and lets the loser fall through to its next candidate, repeating until no listing moves (one round per led
> band at most); the rows it settles are written back, so the labor pass finds them where it would put them.
> Where the labor pass still differs (a band settled earlier in band order sees a nearer band list a source
> late), the nearer band names the rows to retire (`OtherBands::trailing_holders`) and the pass retires them once
> every band has run, before anything is published (`food_orders::retire_listed_row`): a party still walking out
> has taken nothing and is stood down, while a row with cargo on the road or a build on it stays until the
> cargo rule releases it. So no frame carries two bands of a people on one source, and swapping two band
> numbers moves nothing except a tie in distance. **Unchanged:** the player's rows, a row with a build or a
> party on it (`Holder::protected`) and an improved source (a tended patch, a Field, a pen, a tamed herd, a
> working holding a rung: `keep_on_hand::working_is_improved`) keep the first-holder rule below; an unimproved
> deposit working follows the nearest rule like a patch. Levy rows and road carriers use their
> own nearest rule (`leadership.md`). Pinned by `source_holders::tests` and `tests/town_scenario_near_forage.rs::{no_source_is_worked_by_two_bands_on_any_published_frame, the_nearest_band_takes_a_source_whatever_the_band_numbers, a_band_whose_hands_sit_idle_is_held_by_the_land_not_by_the_nearest_rule}` (the second swaps two bands' numbers) and `tests/tribe_bench_scenario.rs::no_source_is_worked_by_two_bands_on_any_published_frame`.

Engine: `core_sim/src/source_holders.rs`. **Within one people a take source is worked by ONE band.**
The labor pass settles bands in `BandId` order and every take draws the source down at that band's
own floor, so two bands of one people on one patch left the lower-numbered band its full share and
the other nothing, and with different floors one band's floor was always overridden. The rule covers
the three take sources, keyed by `keep_on_hand::source_key` (`f:x,y`, `h:<herd id>`,
`d:<material>:x,y`; the same identity as `LaborTarget::same_source`): a forage patch, a herd and a
deposit working. A tile improvement (the tribe's works, a storage pit, a monument), a band
improvement, Roadwork, Scout, Warrior and an expedition are not take sources: several bands may
build one tile improvement together. **Across peoples nothing changes**: bands of different peoples
on one source are still settled in `BandId` order.

- **The seam.** `SourceHolders` is every band's holdings on the take sources (`Holder { band, faction,
  listed }`, `listed` = the row is in `order_rows`, the chief's; otherwise the player's). The turn's
  labor pass builds it from every band's allocation before the per-band loop and refreshes a band's
  entries after that band's managing passes, so a band later in band order sees the rows an earlier
  band's chief just made; the command restaff (`staffing::managed_dig_allocation`) builds it from the
  world (`SourceHolders::from_world`). `SourceHolders::for_band` is that map as one band sees it,
  `OtherBands`: the OTHER bands of its people only.
- **The command.** `assign_labor` (forage, hunt, extract, a `follow` need row included) for a band with
  no row on the source, where another band of its faction holds one, is refused and changes nothing,
  with a failure line on the source's channel naming the other band by its `BandName` (`Band <id>`
  where it has none): `Ashfell already works (44, 27).`, `Ashfell already hunts the <species>.`,
  `Ashfell already works the stone at (44, 27).` (`server::another_band_refusal`, through
  `source_holders::other_band_working`). Editing a row the band already holds is never refused
  (an old save's duplicate included), and a band of another faction on the source refuses nothing.
- **The staffing preview** refuses the same case with `query_error` token `worked_by_another_band`
  (`sim_runtime::query_error::WORKED_BY_ANOTHER_BAND`).
- **The chief** (`food_orders::manage_food_orders`, fodder included, and `keep_on_hand::manage_dig_rows`):
  a source another band of his people holds a row on, the player's or a chief's, is no candidate; and
  a chief-listed row of his on a source another band of his people holds is retired when that other
  row is the player's, or is chief-listed and that band's `BandId` is the lower (`OtherBands::
  outranks_my_listed_row`). Between two chief rows the higher `BandId` retires and the lower keeps the
  ground; two player rows are left alone. A retired duplicate goes whatever the row is: an
  improvement row (a tended patch) and a row handed to him one at a time (`handed_rows`) do not save
  it. The cargo rule still holds (`row_is_pinned` / `source_pinned`): a pinned duplicate is staffed to
  nobody and retired by the first pass that finds it unpinned. The chief proposals' new-ground
  Cultivate candidate keeps its own `forage_rows` reading of "worked by another band of the faction".
- **The AI seat** (`sim_ai`, `ai-driver.md` -> "Food") reads the same rule off the frame's own bands'
  `labor_assignments`.

Pinned by `server::tests::{a_forage_row_on_a_patch_another_band_of_the_people_works_is_refused,
a_hunt_row_on_a_herd_another_band_of_the_people_hunts_is_refused,
an_extract_row_on_a_working_another_band_of_the_people_works_is_refused,
a_band_of_another_people_is_not_refused_the_patch}` (the encoded frame, the refusal wording, the
preview token), `tests/one_band_per_source.rs` (the chief's skip, the player and the chief duplicate,
a tended patch, a pinned duplicate, another people) and `tests/keep_on_hand.rs::a_chief_never_lists_a_working_another_band_of_his_people_holds`.

### Scouting is a range, not a count (#875)

Design: `docs/plan_labor_at_scale.md` "Scouts: a range, not a count". The player states a **scouting
range** `N` — tiles **past the band's local range** (`supply_network_config.reach_tiles`, 3) — with
`assign_labor <faction> <band> scout <N> [kit <k>]`, and the sim staffs the scouts that reach it.
`N` is clamped to `labor_config.scout.range_past_local_max` (**9**, the stepper's ceiling) with a
clamp note on the feed line; `scout 0` drops the row. The Scout row exists exactly while `N > 0` and
**persists with no scouts staffed** when the band is short of people.

- **Storage**: `LaborAssignment::scouting_range` (intent, in the row's equality) and
  `scouting_reach` (tiles the staffed scouts actually reach this staffing, outside it, on the save);
  `0` on every other row. `kitted_staffed` / `bareStaffed` carry the scouts' split, `workers` the
  scouts placed.
- **What a scout adds** is its vantage sight, resolved through the one
  `EquipmentConfig::scout_vantage_range`: a kitted scout the row's kit at its equipped tier
  (`labor_config.scout.vantage_range`, 2), a bare scout the bare tier (1, `KitChoice` none). The
  tiers are plain values on `staffing::ScoutPlan`.
- **The scouts come off the top** (`staffing::deal_closest_first`, `deal_scouts`): the range is
  an explicit player order, so it is dealt before any site, out of the whole pool and
  shelf, and the sites then staff from what is left (a band too small for everything staffs the
  full range and a keeper, hold or reach crew goes short). Kitted first — `min(wayfinding heads the shelf can arm for
  the row's kit, ceil(N / kitted_tiles), pool)`, so kit `none` arms no one — then bare for what is
  left of `N`; `reach = kitted × kitted_tiles + bare × bare_tiles`, every tile the crew sees: less
  than `N` when people run out, and past `N` when the last scout's sight overshoots it (range +1 with
  one wayfinding scout reaches 2, so the band watches local range + 2). A tier that rounds to no tiles contributes nobody. Scouts are one row per band and do not
  go through priority groups; their kit units come off the same shelf as every row's (`arm`), and
  the `Steady` run (`work_kit_plan`) places them too and adds the kit they want to the wants.
- **One staffing, three callers**: the turn (`staff_rows_settled`), the command restaff and the
  preview's copy all end in `StaffedBand::apply_to`, which writes the rows, the Scout row
  (`LaborAllocation::apply_scouting`) and the builds, so the panel's preview agrees with the turn.
  The scout crew is kept apart from `StaffedBand::rows` so the settle trim, which takes hands off
  source rows and builds, can never leave `scouting_reach` describing scouts it removed.
- **It is zeroed before the shed and refilled after it**, like a staffed row, so `ShedStep::Scout`
  (step 1) is gone: a scout is never a hand the shed gives. The steps keep their numbers (there is
  no step 1).
- **A tribe member's range is the tribe's, and each band scouts its stretch** (#862): the Scout row
  carries the tribe's range N and `LaborAssignment::scouting_stretch` (the member's share of the tribe's
  scouting edge, `1.0` for a band in no tribe); the scouts are dealt ahead of the sites, within the
  levy budget, the stretch needing `ceil(stretch x N)` scout-tiles and `scouting_reach` being
  `N + (seen - needed)` once `seen >= needed` and `floor(seen / stretch)` short of it (a zero stretch deals no scouts). `assign_labor ... scout` on a member is refused
  `scouting_set_by_tribe` when it names a range other than the band's current one (the kit picker's restatement of the current range applies the kit); the tribe sets the range with `tribe_scout`. `leadership.md` -> "A tribe levies
  its bands" has the geometry and the wire.
- **Visibility**: with `scouting_reach > 0`, vantages are posted at
  `visibility_systems::scout_vantage_posting_distance(reach_tiles, scouting_reach, sight)` =
  `max(1, reach_tiles + scouting_reach − sight)`, so the farthest tile seen is
  `reach_tiles + scouting_reach` from camp. `sight` is the band's tier for the row's kit (a mixed
  kitted/bare crew posts at the kit's tier). The snapshot's `watchedRadius` is not this: it is the watched radius below.
- **The payoff - predators keep off the watched ground**: with `scouting_reach > 0` the band's ring
  (`visibility_systems::watched_radius` = `reach_tiles + scouting_reach`, `0` with no reach; the
  snapshot's `PopulationCohortState.watchedRadius`, which the client draws as the map border) pushes wild carnivores out and keeps them from
  stepping in or chasing prey inside (`fauna.md`), so a pack never reaches `raid_radius`;
  `PopulationCohort::predators_kept_off` counts the packs it moved this turn.
- **Wire**: `LaborAssignment.scoutingRange` / `scoutingReach`, `PopulationCohortState.scoutingRangeMax`
  (the local range is `moveFerryReachTiles`) and `predatorsKeptOff`. `SAVE_FORMAT_VERSION` 57.

Pinned by `staffing::tests` (kitted before bare, kit none all bare, range 0 nobody, reach short when
people run out, scouts before keepers and before hold and reach crews),
`visibility_systems::tests::the_vantage_edge_is_the_local_range_plus_the_scouting_reach`, and
`server::tests::a_scouting_range_clamps_to_the_cap_and_zero_drops_the_row`.

### The staffing preview — one staffing, two callers

`QueryPayload::StaffingPreview` (`sim_runtime`, proto query field **10**, reply field **13**; answered by
`staffing_preview::answer_staffing_preview`, seat-gated like the other faction-bearing questions)
is the compose sheet's dry run: *if this band added (or re-stated) this row at this Priority / Max /
floor / kit, what crew would the staffing give it, and which rows lose hands?* A sheet that quoted
the crew from the idle hands alone read `0` where the command gives a crew, because the command
restaffs the whole band by Priority and can take hands from lower rows.

**The ask**: `faction_id`, `band_id`, one source (`Hunt { herd_id }`, `Forage { x, y, take_species }` or
`Extract { x, y, material }`, the work-party forecast's own source messages), `kit_id` (empty = the
default `assign_labor` resolves for that row), `floor`, `priority` (`high` | `normal` | `low`, empty =
normal) and `max_workers` (`0` = no Max). **The reply**: `workers` with its `keepers` / `kitted` /
`bare` split, `idle_before` / `idle_after` (the published `idleWorkers` meaning: hands the deal left
unused, without and with the row) and `losses`: one `{ kind, x, y, herd_id, material, branch, before,
after, order_name }` per row whose crew falls, High priority first then row order, declared builds
next (`kind` is `build:<kind>` for their builders), bench orders last (`kind` is `bench`,
`STAFFING_LOSS_KIND_BENCH`, ranked High first then queue order). A bench row is named by
`order_name`, the made item's row name (`RecipeDef::row_name`), the name the Crafting panel gives the
order; the field is empty on every other kind. The bench is staffed in the same passes as the rows
(`crafting.md`), so a previewed row can take a crafter off an order.

**One staffing, two callers.** The row is built by the helpers `assign_labor` shares
(`staffing_preview::{default_kit_for_target, working_as_it_stands,
never_renewing_dig_without_a_count}`) and written onto a COPY of the band's allocation with
`set_staffed_row` and `set_source_priority`; an existing row on that source is overwritten in place.
The copy is staffed by `staffing::staff_allocation_copy` (`with_band_staffing_over` →
`staff_rows_settled` with nobody lost → `apply_staffing` + `apply_build_crews`, returning the bench
orders' crews beside the rows), the staffing `restaff_band` runs, and the UNMODIFIED allocation is staffed the
same way for the "before" figures, so a loss compares like with like and never against stale
stored crews. The reply therefore equals the crew the row gets after the matching `assign_labor`.
The take selection is passed as sent (the command's prune-to-the-current-basket repair is not
run). Nothing is written to the world.

**Refusals** (`query_error` tokens): `unknown_band`, `unknown_herd`, `unknown_patch`,
`unknown_deposit`, `unknown_kit`, `kit_wrong_job`, `invalid_floor`, `invalid_priority`,
`worked_by_another_band` (a new row on a take source another band of the asking band's people already
works, "One band of a people per source"), and
`never_renewing_dig_without_a_count` (an extract row on ground that never renews with
`max_workers` 0, the row `assign_labor` refuses by the same predicate) and `material_is_kept_on_hand`
(a row on a material the band's leader keeps on hand). A hunt `follow` box has no
field.

Pinned by `tests/staffing_preview.rs` (a new Normal row takes from the Low row and equals the
command's restaff; a Low row leaves the Normal row alone; idle hands first with no losses; the
allocation unchanged after the query; the refusal tokens; a High row taking crafters off a Low bench
order names that order and equals the command's restaff), the cross-seat refusal over the socket
in `query_seat_gate.rs`, and `sim_runtime`'s `the_staffing_preview_round_trips`.

## Config files

| File | Purpose |
|------|---------|
| `src/data/labor_config.json` | `band_work_range` (**2**) is the apron: past it every job posts a party, and the walk is measured from it. `band_move_tiles_per_turn` (**1**) is read a second time as the party's walking speed — the walk out and every porter's walk home — and is validated `>= 1` for that reason. **No lever of this arc's own exists**: the share of a party on the road falls out of carry, take rate and distance |
| `src/data/labor_config.json` (a band with no leader) | `tile_worker_cap` (**12**, validated `>= 1`, playtest dial): the most hands one tile holds across every band, read by `leaderless_staffing` alone - a band with a leader is dealt with no cap (`staffing::UNBOUNDED_TILE_HANDS`). `food_first_window_turns` (**5**, `0` = off, playtest dial): how many turns ahead `leaderless_staffing` looks for a meal the band would miss with its builders working; both are Workbench rows |
| `src/data/labor_config.json` (keep-on-hand) | `store_refill_aggressiveness` (**0.25**, validated in `[0, 1]`, playtest dial): the share of a below-target store's deficit asked of it each turn, on top of last turn's draw. `keep_on_hand_refill_turns` (**10**, validated `>= 1`, playtest dial) is the turns a site's stock above its floor is spread over for its cap, and the turns the food order's deficit is spread over |
| `src/data/labor_config.json` (`band_orders`) | `ordered_kinds` (**`["stone", "wood", "food", "fodder"]`**, playtest lever): the kinds a chief takes orders for - `food`, `fodder` or a material id; each listed kind needs a `starting_target` above zero. `starting_target` (**stone 30, wood 30, food 20, fodder 10**, playtest levers): the target a chief opens each kind at when he arrives, and a claim falls back to - units for a material, turns for food and fodder. `learning_floor` (**0.8**, validated in `(0.5, 1.0]`, playtest dial): the floor the chief works his food and fodder rows at while the order is at or above its target; it **must equal the client's Learning preset**, `SourceForecast.FLOOR_PRESET_VALUES[FLOOR_PRESET_LEARN]` (`0.80`, `clients/godot_thin_client/src/scripts/ui/hud/SourceForecast.gd`) - pinned by `food_orders::the_shipped_learning_floor_is_the_clients_learning_preset`, which reads the client file. Below the target he works Best. The `starting_target` values are Workbench rows (`/band_orders/starting_target/*`). `storage_build_min_saved` (**0.2**) gates a storage rung as a proposal candidate. `proposal_idle_turns_notice` (**3**, `>= 1`), `proposal_idle_turns_wasted` (**8**, `>=` the notice) and `proposal_not_now_turns` (**20**, `>= 1`), and `proposal_low_yield_share` (**0.5**, finite and `> 0`: the share of one person's meal a chief food row's take head must reach not to count as low-yield) are the chief's build proposal levers ("A chief proposes a build"), all Workbench rows and playtest dials |
| `src/data/labor_config.json` (`forage.hold_per_worker_biomass_capacity`) | **12.0**, PROVISIONAL: what a bare-handed gatherer's load holds, in biomass — the far forage party's pack without a basket. The basket's tier supplies `forage_hold` **40.0** in `equipment.json`. Separate from `forage.per_worker_biomass_capacity` (**1.6**), the per-turn picking rate |
| `src/data/supply_network_config.json` | Read, not written: `reach_tiles` is subtracted from `supply::free_pooling_reach_tiles` to give the **road bonus** — how much of a walk a road takes away. `friction` is **not** read: distance is paid in walking |
| `src/data/materials.json` | Read, not written: every material's required **`weight`** — biomass-equivalent mass per unit, validated positive and finite — is what a deposit's pack is divided by (wood **2.4**, stone **3.0**; every value PROVISIONAL, stated in the file's `_comment_weight`) |
| `src/data/equipment.json` | Read, not written: the extract kits `sledding` (`sled`), `woodcutting` (`sled` + `axe`) and `stonework` (`sled` + `wedges`), claimed whole like every job's kit, so a far working's porters haul on the sled on every rung |

## A party is state ON the labor assignment, not an entity

`LaborAssignment::party: Option<WorkParty>`. There is no second cohort, no `ResidentBand`-less
entity and no merge verb, because **the workers never stopped being the band's** — the whole
architectural difference from an expedition (`expeditions.md`). What falls out of it:

- **The row that staffed the party is the row that reports it**, so a work board has one place to
  look for every work item, near or far. The capture needs nothing handed in.
- **`None` is what every command constructs.** A party is posted by the *turn*, from geometry — it
  is never ordered, and there is no haul command, no chosen destination and no launch gate.
- **It is outside `LaborAssignment`'s equality** (a hand-written `PartialEq`): a rank is intent, a
  party is a fact about the world restamped every turn, and a derived `PartialEq` would have made the
  command no-op guard and the rollback record report *nothing changed* as a change every turn.
- **`set_assignment` carries the whole caravan across the re-push** — walk out, load and road —
  because a `−`/`+` press is not an order to teleport the walkers home or restart the walk out.

## ⛔ The local identity is the point

A source the band's own hands reach takes **no party at all**, and every number on that row is what
it was before any of this existed. Far work *falls out of* one model instead of sitting beside it
only while that holds.

**A work party IS its row — no near/far distinction beyond the physics of the walk** (carry, porters
on the road, the keeping paid only by the hands present). Every feature a local crew has, a party
has, **Priority included**: its take-kit claim is settled at its row's own rank
(`BandItemBudget`, `docs/plan_site_crews.md` §2.3), and every forecast that prices a party — the
caravan (`CaravanPricing`), the trip and denial sheets, the compose query — ranks it at that row's
Priority, or at the default a new row is given where no row exists yet. Pinned by
`kit_selection::a_high_party_beats_a_normal_local_row_for_a_scarce_kit`.

`work_party::party_begins_past` is the one place the threshold lives, and it is **`band_work_range`
for every job**. Hunt gets no longer apron than forage: a party that follows its herd never roams out
of range, so there is no hunt-only reach, on the wire or in config.

Pinned by `labor_allocation::a_local_row_takes_no_party_and_its_whole_take_reaches_the_larder`
(the published `actual` against the larder credit in **fixed point**, with a liveness assertion) and
`::a_hunt_just_past_the_apron_posts_a_party_on_the_same_apron_as_forage`, which stages a herd two
tiles past `band_work_range` — where a hunt-only threshold would have called it an ordinary local row.

> **The only threshold a caravan has is `band_work_range`.** A client that refuses a source past the
> work range, or routes a far herd anywhere but the ordinary `assign_labor … hunt` row, is exactly
> the defect the first playtest of this arc found: the work party was unreachable from the map.

## What distance costs — walking, and nothing else

**The party hunts as any hunt does. When the take fills one hunter's pack, that hunter walks it
home, delivers it, walks back and rejoins.** The others keep working meanwhile. So the share of the
party on the road *falls out* of carry, take rate and distance: with a per-hunter take rate `r`, one
pack `L` and a one-way walk of `w` turns, the steady fraction working is

```text
L / (L + 2·w·r)
```

A slow-filling hunt loses almost nobody to walking; a fast-filling one loses a lot; more hunters land
the first load sooner, because the first pack fills at the whole party's rate.

> ### ⛔ THIS REPLACED A PORTER FRACTION AND A FRICTION TERM, AND NEITHER MAY COME BACK
>
> The first cut charged distance as `porter_fraction_per_travel_tile` (**0.12**, a number somebody
> picked) of the party carrying, plus the supply network's `friction` compounded over the tiles
> walked. The porter share got the economics wrong on the axis that matters — it charged a boar hunt
> that fills a pack every thirteen turns the same share as one that fills a pack every turn — and the
> friction then charged the walk **a second time**: distance paid in walking already is the cost, and
> a loss in transit on top counts it twice. Both are deleted, and the lever with them. **Friction
> still governs band-to-band pooling in `balance_supply_networks`, untouched.** Meat going off on a
> long walk is a different cost — a property of the *food*, not a fraction of the walk — and it is
> the one below.

### A pack rots by its walk (#706)

**Every pack carries the keeping classes of the food in it, and a class whose shelf life is no longer
than the porter's walk is lost on the way — entirely, not as a share** (`spoilage::rots_in_transit`;
the classes and their shelf lives are `campaign.md` → "Food spoils by keeping class"). So the same
walk costs a meat hunt everything and a nut gather nothing: a boar is `flesh`, which keeps four
turns, so a herd eight hexes out (a six-turn walk) lands nothing it keeps, and one five hexes out
(three turns) loses nothing; a walk of exactly four turns is lost too, the same as a camp kill
of that age (the larder expires a lot at `age >= shelf`). That is the natural range a far hunt has, and a longer shelf life —
drying — is what extends it.

- **The composition rides the caravan beside its scalar cargo.** `WorkParty::load_classes` and each
  `Walker::classes` are cargo per class (`work_party::CargoClasses`), split off the load in the same
  proportion as the cargo every time a pack leaves; the caravan's arithmetic still runs on the scalar
  `cargo`. A take site hands its take's classes
  in with `WorkParty::close_turn_classed`; `open_turn` hands each landed pack back as a
  `LandedPack { walk_turns, cargo, classes }`. The deposit web's cargo is a material and carries no
  classes.
- **One spoilage term, booked at the landing.** `systems::labor`'s `land_food_home` is the one place a
  take's food enters the larder: the whole delivery is **credited as income** (by class), then every
  class of every pack whose walk exceeded that class's shelf life is **debited the same turn** and
  added to `PopulationCohort::last_food_spoiled`. Income therefore stays the row's `actual` (what
  *lands*), and the loss is the ledger identity's single `spoiled` term. A pack landed without a walk
  (a local row) never rots. **A pack that survives its walk lands aged by it**: the delivery is
  split across (class, walk) lots (`FoodMix::from_aged_weights`), so its shelf life counts from the
  kill and a walk-*W* pack expires *W* turns sooner than a camp kill.
- **The forecast strikes the same rot on every landing pack, so `netRateHome` is what arrives AND
  keeps.** `forecast_caravan` takes a `TransitRot` — the row's cargo shares by class (a herd's one
  class; a basket's `forage::patch_food_mix` shares) plus the keeping table — and each projected pack
  keeps `TransitRot::kept_of_pack(walk, cargo)` of its cargo: a class whose shelf life is no longer
  than the walk is lost whole, and **every other class lands whole**. **The row carries the walk's
  rot and nothing else**: what the band cannot eat of a surplus before it spoils is the BAND's
  spoilage (`spoilage::spoilage_ahead`, `campaign.md` -> "The band's spoilage"), never the hunt row's.
  **DISPLAY AND VALUE ARE TWO FIGURES.** The row's published figures (`netRateHome`, `realizedYield`, the
  arrival schedule) are the walk's rot alone, so the hunt is never blamed for storage rot. What a band can
  actually EAT of a far hunt's aged packs is the same forecast run again with the pack capped at
  `meals_per_turn x (shelf - walk)` (`TransitRot::eaten_at`; `meals_per_turn` is `snapshot::net_eat_without`,
  the band's demand less its other rows' eaten yield). It rides beside the display figure as
  `CaravanForecast::eaten_fraction` -> `SourceYield::eaten_fraction` (wire `LaborAssignment.eatenShortfall`
  = `1 - eaten_fraction`, native key `eaten_shortfall`; the crew curve's
  `HuntCrewTakeRow.home_eaten_animals_likely` and `WorkPartyForecastReply.eaten_fraction`). Everything that
  VALUES a source reads `SourceYield::eaten_realized` / `eaten_arrival`: the runway and its arrival walk, the
  need clock, `band_food_flow`, the shed order, and a seat's herd pricing (`sim_ai`'s `eaten_realized` and
  `CrewTakeCurve::from_reply`). The band's own spoilage forecast (`spoilAhead`) reads the display figure,
  because it computes the surplus rot itself. Pinned by
  `work_party_caravan::{a_hunt_row_publishes_the_walks_rot_and_a_separate_eaten_shortfall,
  the_forecast_keeps_only_the_meals_left_after_the_walk}` and
  `snapshot::population::tests::the_runway_reads_the_income_the_band_can_eat`. The seat still applies its own
  eat-share to what it prices (`ai-driver.md` -> "The stream keep").
  `home_animals_likely` reads this one seam. Pinned by
  `work_party::tests::a_pack_that_survives_its_walk_lands_whole` and
  `work_party_caravan::the_forecast_is_the_walks_rot_alone_whatever_the_band_eats` (the home rate is
  the same for a band that eats the packs in time and one that cannot, and is zero where the walk
  outlasts flesh). `rate_home`, the arrival schedule and
  `realized` are therefore the larder's real gain, and the loss rides `spoiled_rate_home`; the
  shortest shelf life that rots on the walk is `transit_keeps_turns` (`0` when nothing does). The
  deposit web passes no rot (`NO_TRANSIT_ROT`). The turn, the seed and the query all step this one
  function, so the row and the compose-sheet quote state the same three numbers — the hunt panel can
  say *before the order is committed* that a far take will spoil.
- **A posting that ENDS rots by the same rule.** Its packs and load walk home
  (`WorkParty::walk_home`, below) and land through `bring_the_party_home`, which credits the route
  arm and then strikes every class whose shelf life is no longer than the walk the cargo was carried
  over — the porter's own walk, or the whole walk for the load the source hands carry.

Pinned by `work_party::tests::a_pack_carries_its_loads_classes_home_with_its_walk` (the composition
and the walk ride the pack), `systems::labor::transit_rot_tests` (the landing rule), and
`work_party_caravan::a_walk_longer_than_flesh_keeps_loses_the_pack_and_a_shorter_one_does_not` (a real
far hunt at both distances, each with a liveness assertion that food landed).

### A site's keepers are never porters

**No porter leaves while the hands present at the source are no more than the row's keeping heads**
(`WorkParty::keep_heads`, checked in `close_turn_classed` on every departure, the early-leave path
included). Keeping is paid only by the hands present (`SiteKeeping::at_the_source`), so a keeper
walking a load home on a 7-10 turn round trip left the improvement unkept until its grace ran out and
the rung reverted. The rule is general: any row with keeping, chief-run or player-run, and the
unit of "keeping" is the row's own figure, never a second formula.

- **`keep_heads` is `ceil(keep_hands)`** (`WorkParty::keeping_heads_of`): the row's fractional keeping
  hands rounded up, so a sliver of keeping still holds one hand at the site. `0` is a row that keeps
  nothing, and it sends porters exactly as before. It is transient (`serde(skip)`), restamped every
  turn like the geometry.
- **Where it is stamped.** The labor pass stamps it in `post_a_party` from the row's
  `SiteKeeping::keep_hands` (the keeping planned over the whole crew, before `at_the_source` caps it).
  The three caravan forecasts (`forecast_hunt_caravan`, `forecast_forage_caravan`,
  `forecast_extract_caravan`) re-stamp the party they step from their own `keep_hands` argument
  (`WorkParty::keeping`), so the turn, the assign-time seed and the compose query apply the same cap
  from the same figure and the forecast follows the turn.
- **A walk of no length sends nobody**, so the cap does not apply there: a pack lands the turn it
  fills.
- **The take of a keeper-only party waits at the source.** It waits for a gatherer to carry it, or it
  spoils at the source under the rot-at-the-source rule below; there is no special case.
  `netRateHome` and `loadHomeIn` read `0` for such a row.
- **A walk out is still unkept.** The whole party walks out before anyone is at the source, so a far
  patch's keeping starts only when the walk out ends.

Pinned by `work_party::tests::{a_keeper_only_party_sends_no_porter_and_the_keeper_stays_present,
gatherers_walk_loads_home_and_the_keeper_never_leaves, a_row_with_no_keeping_sends_every_hand_as_before,
the_forecast_for_a_keeper_only_row_lands_no_load}` and, on the published frame of the town scenario
with a far patch held tended, `tests/keepers_stay_at_site.rs`.

### Food ages at the source, and a porter leaves before it spoils

**The load is FIFO lots by the turn they were taken** (`work_party::Lot { age, cargo, bulk, classes,
goods }`, `WorkParty::load`). Each turn the party's walk is above nothing, every lot in the load
keeps one more turn (`open_turn`). A pack takes the **oldest lots first** (`take_pack`), and each
slice of a pack carries the age its food had kept when its porter set out (`AgedCargo`, on
`Walker::lots`, `LandedPack::aged` and `HomewardWalk::aged`). A walk of no length ages nothing and
lands at once.

- **Landing.** A class is lost whole when `shelf <= age_at_departure + walk`
  (`spoilage::rots_in_transit` on that sum; `work_party::lost_on_landing`), and a surviving slice
  lands aged by `age + walk` (`FoodMix::from_aged_weights`, `systems::labor::land_food_home`), so its
  shelf life counts from the take. `TransitRot::kept_of_landed` strikes the same rule per slice, the
  eaten cap included (`meals_per_turn x (shelf - age - walk)`).
- **Early departure.** While a hand is present, a porter leaves with a part-full pack (the oldest
  lots, up to one pack) when waiting one more turn would lose the oldest food lot on landing
  (`shelf > age + walk` and `shelf <= age + 1 + walk` for some class in it). Otherwise it waits for
  a full pack. Materials and fodder never rot and never trigger it. Fresh plant keeps 8 turns: on a
  6-turn walk a porter leaves the turn the lot has kept 1 turn.
- **Rot at the source.** Food in the load that can no longer be saved (`shelf <= age + walk`, e.g.
  no hand was present) rots where it lies and leaves the load (`WorkParty::rot_the_load`). It was
  never income, so no ledger term answers for it, exactly as an abandoned load; the forecast counts
  it in its spoiled figure (`WorkParty::rotted_at_source`, transient, taken by
  `forecast_caravan_carrying`).
- **One rule everywhere.** `close_turn_classed` takes the food webs' `KeepingConfig`
  (`NO_KEEPING` on the deposit web) and is called by the turn's take site, the foot-of-pass
  settlement and `forecast_caravan_carrying`, which hands each projected take its classes from the
  row's `TransitRot` shares. So the turn, the assign-time seed, the compose query and the chief's
  ranking (`keep_on_hand::caravan_net_per_hand`) step the same rule. Homeward walks (`walk_home`,
  `cut_crew`, `bring_the_party_home`) carry the ages the same way. `SAVE_FORMAT_VERSION` 74.

Pinned by `work_party::tests::{a_baskets_pack_is_its_hold_and_a_faster_hand_fills_it_sooner_not_bigger,
a_porter_leaves_with_a_part_full_pack_before_the_food_spoils}` and
`forage_cultivation::a_far_forage_rows_published_rate_home_is_the_rate_the_query_quotes`.

### No individual hunters

Nobody is simulated as a unit and nothing moves on the map. It is the codebase's ordinary pattern
for a fractional flow: **a running total that fires an event each time it crosses a whole unit** (the
load, crossing a pack), plus **a short queue of the hunters currently on the road**, bounded by the
party. Each walker carries its own walk length, fixed when it left: a herd that drifts further
changes the *next* porter's walk, never the one already on the road.

### The walk

```text
walk_tiles = max(0, hex_distance − band_work_range − road_bonus)
road_bonus = supply::free_pooling_reach_tiles(..) − supply_network_config.reach_tiles
walk_turns = ceil(walk_tiles / band_move_tiles_per_turn)
```

**Measured from the apron, never from `reach_tiles`.** An 8-hex source walks `8 − 2 = 6` each way, 12
for the round trip — Ray's `(hexes × 2) − (localRange × 2)`. The hunt he playtested was quoted 16 by
the old expedition sheet, which is the defect this formula replaces.

**A road shortens the walk through the seam two camps pool through**, so what a road does for a
caravan and what it does for pooling are one reading of one road — the weakest-tile rule included. A
road covering the whole run takes the walk to zero: every pack lands the turn it fills and nobody is
ever absent. That is the promotion path the design turns on. A road raising a porter's *carry* is not
modelled.

`work_party::resolve_walk` is the one resolver; the turn, the seed and the query all read it.

## The caravan, per turn — one rule, two halves

`WorkParty::open_turn` is steps 1–2 and `WorkParty::close_turn` steps 4–5; the turn runs them around
its own inline take, the forecast around a projected one (`forecast_caravan`). Order:

1. **Advance the road.** Each walker takes a step; one reaching home hands over its pack; one back
   from the whole round trip rejoins (absent for exactly `2 · w` takes).
2. **Walking out → no take.** A new party walks out once, `walk_turns` turns with nobody at the
   source, never re-raised.
3. **Keep, then take, with the hunters PRESENT** (`workers − on the road`) through the **ordinary
   take path** — every arm the resident take runs. There is no caravan-specific take formula. A kept
   site's keeping comes out of the hands present first and is capped at them
   (`SiteKeeping::at_the_source`, `docs/plan_site_crews.md`): a party still walking out keeps nothing.
   The forecast steps the same split (`work_party::take_hands_present`) off the keeping planned at
   the staffed crew, so a far kept site's `netRateHome` is what lands after keeping.
4. **The whole take goes into the load.** Nothing is eaten out of it at the source — see below.
5. **Fill and dispatch.** While the load holds one pack and a hunter is present, one hunter leaves
   with one pack. Departures therefore never exceed the hunters present.

### ⛔ The home band feeds its party — nothing about feeding is modelled at the source

**The home band feeds its party through its ordinary consumption; supplies ride the porters' return
leg, so nothing about feeding is modelled at the source.** The party's people never left the home
band's cohort, and `simulate_population` already charges the whole `working` bracket wherever those
workers stand. A porter walking a pack home walks supplies back out on the way to rejoin, so the
feeding needs no mechanism of its own. The whole take walks home, and a party cannot be short of food
separately from its band: if the larder runs dry, the band starves by the ordinary demographic rules,
and its party with it.

A **stationed party** (`expeditions.md` → "A stationed party") is the same rule for a detached party:
it carries no larder, and its workers are charged to the home band's meal from launch until fold-back;
if the larder cannot cover them the band bears the shortfall and the post stands.

> #### RETIRED: an eat-first rule
>
> The first caravan had the party eat its upkeep out of its own take before anything was loaded,
> crediting the eaten share home. It was bookkeeping — it changed nothing physical except *which*
> food walked — and it produced a deficit, a supply gate that folded an "unsupplied" posting back
> (`status=recalled reason=unsupplied`), and four readouts (`partyAte`, `partyDeficit` on the row,
> `deficit` on the query reply, the recalled feed line) to explain the gate. All of it is deleted.
> Do not reintroduce a per-party food account: the band's consumption is the one place its people
> eat.

**One pack is what one hand's container holds, seated by the web's own rule.** The pack is the
container's HOLD, a fact about the container, and it is separate from the rate a hand fills it at
(Ray: *a container's hold capacity is separate from the harvest rate; picking will get faster in
future, but that does not change what a basket holds*). Gear that makes a hand faster fills the pack
sooner and never makes it bigger.

| web | the pack (bulk) | the per-turn rate it is filled at | where each is resolved |
|---|---|---|---|
| gather | `CaravanPricing::forage_hold` — the basket's `forage_hold` stat (**40** equipped, `equipment.json`, on the `plain` tier) or `labor_config.forage.hold_per_worker_biomass_capacity` (**12**, bare hands), coverage-weighted | `CaravanPricing::forage_carry` — the `forage_carry` stat (**8** basketed, **1.6** bare), the projection's crew term only | `EquipmentConfig::forage_hold_per_worker_biomass` beside `forage_per_worker_biomass_capacity` |
| hunt | `fauna::one_pack_biomass(herd_carry_rate(haul_carry), body_mass)` — whole animals, **rounded down** | `haul_carry` bounds a kill per turn too | `CaravanPricing::haul_carry` (sled `hunt_carry` **40**, bare **12**) |
| deposit | `material_pack(haul_carry, weight)` — the sled's hold over the material's weight | the same, `CrewLift.carry` bounds a turn's cut | `CaravanPricing::haul_carry` |

The sled's hold and its per-turn haul are one stat today (`hunt_carry`); the basket's are two
(`forage_hold`, `forage_carry`). **`forage_hold` 40 / 12 are PROVISIONAL playtest values**, set equal
to the sled's and the bare haul so the two webs open alike; the equipped value is an item stat (not a
Workbench row) and the bare baseline is a `labor_config.json` key. Every reader of the gather pack
takes the hold: the turn's `deliver_take_home`, `forecast_forage_caravan`'s `hold` argument (its
`carry_per_worker` stays the picking rate), the assign-time seed, the compose query and the chief's
`food_orders` candidate ranking (`caravan_net_per_hand`). Before this a basket's pack was its
per-turn picking rate, so it "filled" every turn (8 biomass is about 0.45 food at a 0.056
provisions-per-biomass patch) and the gatherer walked home after every turn of picking; now it picks
for `hold / rate` turns first.

It is deliberately **not** `fauna::animals_the_pack_seats`, which rounds **up** because it answers
the kill-stop question — the animal the pack cannot seat whole is still killed whole.
**Nothing is walked away from**: a carcass too big for one pack goes a pack's worth at a time and
the remainder stays in the load for the next porter. Every hunt — a far posting and a camp kill
within `band_work_range` alike — keeps `take.killed_biomass()`, not `take.carried`, and its row's
`wasted` is `0`; a camp kill differs in that its walk is zero, it charges no sled wear and its kill count has no carry cap (only a posted kill is stopped by what its pack seats). An unbounded carry (a pen that is a larder) takes
the whole load in one pack.

**A pack is filled by BULK — everything the crew cut — and lands whatever it is worth as food.** A
basket of a cash or fodder crop (tobacco, cotton, hay: `provisions_per_biomass == 0`) cuts biomass
every turn and walks it home in packs exactly as a food basket does; its packs carry zero food
cargo. Two readings had to say so: `forage::ForageProjection::step` calls the stand spent only when
**no biomass** was taken (`REALIZED_PROJECTION_BIOMASS_EPSILON`), not when the take was worth no
food — read off provisions alone it ended every no-food projection on its first turn — and
`forecast_caravan`'s `first_load_turn` is the first turn a **pack** lands, not the first turn food
does. Together they made a far no-food basket quote the `0` sentinel, and the compose sheet drop its
*first load home in N turns* clause. Pinned by
`forage_cultivation::a_far_basket_with_no_food_quotes_its_first_load_turn` (one harvester, six
tiles out: first load turn 14).

**A far FORAGE row's fodder and materials ride the packs with its food** (#706). The take site packs
them instead of crediting them: the fodder at the credit's own gate (`fodder_permitted`) and each
material through `materials_config::material_yield_batches` — the batches `credit_material_yield`
deposits, so a far pack carries exactly what a local take would have credited. They join the load
as `WorkParty::load_goods` (`work_party::CarriedGoods`: fodder plus `CarriedMaterial`s at their exact
reading and band key), leave in every pack in the bulk's proportion (`CarriedGoods::take_share`, the
food classes' split), and land when the pack does — fodder into the `FODDER` store, each material
through `LocalStore::deposit_material`, the one deposit a caravan's material makes. **They do not
rot**; the transit rot strikes food classes only.

- **On a live row they are that turn's income at landing** (`land_delivered_goods`): the row's
  `fodder` and `materials` read what landed, and `fodderInflow` is the hay that arrived — so
  `Δ FODDER == fodderInflow + Δ received − draws` closes with the delay.
- **Off a live row they land on the route arm** (`land_goods_off_the_row`): a stood-down walk, a
  lapsing row's last packs and an arm that never reached its take site book the fodder on the fodder
  ledger and each material as its own `PartyHome` crossing.
- A homeward walk carries the same mix, and **a load abandoned with nobody at the source abandons
  all of it**.
- **The forecast carries them as bulk**: `CaravanForecast::bulk_rate_home` is the bulk landing per
  turn, and `forecast_forage_caravan` turns it into `CaravanForecast::fodder_rate_home` /
  `materials_rate_home` through the basket's own per-biomass rates, at the credit's own rate
  (passed in as `fodder_credited`; `forecast_query::forage_fodder_credited` for the seed and the
  query). The turn writes them onto the party beside `net_rate_home`, so the row publishes
  `fodderRateHome` / `materialsRateHome` — **the smoothed rates the work row prints**, because its
  per-turn `fodderYield` / `materialYield` are lumpy on a far row. The work-party reply carries the
  same two as `fodder_rate_home` / `materials_rate_home` (proto 11 / 12). `0` / empty inside the
  apron, where the take-site figures apply. Pinned on the encoded row by
  `work_party_caravan::a_far_hay_row_publishes_smoothed_fodder_and_materials_rates_home` (non-zero on
  turns no pack landed).
- **A local row is unchanged**: it credits its fodder and materials the turn it cuts them.

**A far HUNT's or PEN's by-products ride the packs by the same rule** (#706). At the kill a far row
packs every material its carcass yields — off `loaded`, the whole carcass the party keeps, through
the species' `hunt_materials_for` rows — plus a pen's standing rows (fleece) off the head count
(`systems::labor::hunt_goods_cut`, the same `material_yield_batches` → `CarriedGoods` path the forage
arm takes), instead of crediting them; they land with the pack through the same landings above. A
hunt yields no fodder. A pen can be far: it stands where its herd does, so it posts a party like any
other row. A local hunt or pen still credits at the kill, off the whole kill (`killed_biomass`). The deposit web's
material is not a side good but the cargo itself (below).

**A far pen's standing yield walks home and is in its forecast.** Its milk or eggs ride the pack's
food cargo (the pen arm loads meat and standing food as one delivery, in the herd's one keeping
class, so they rot by the walk as its flesh does) and its fleece rides the goods. Both now carry
**bulk** (`work_party::standing_stream`): the milk's biomass-equivalent at the herd's own meat rate,
each fleece at its material's `weight`. The pen and hunt arms load it beside the carcass, so a pen
that culls nothing still fills packs — without it, its milk and fleece sat in the load and never
left. `forecast_hunt_caravan` steps the same thing through `forecast_caravan_carrying`: each
projected turn's food is `HuntProjection::step`'s (which already counts the standing food at the
projected head count), its bulk adds the stream's, and its goods are the carcass rows off the cull
plus the fleece — the stream read off `HuntProjection::herd`, so fleece follows the projected head
count as milk does. So `netRateHome` / `rate_home` carry the milk net of the walk's rot (and
`spoiledRateHome` / `transitKeepsTurns` when the walk outlasts its class), and `materialsRateHome` /
`materials_rate_home` carry the hides and the fleece, averaged over what lands. Pinned by
`pen_standing_yield::a_far_pens_milk_and_fleece_are_in_its_caravan_forecast` (a culling-free sheep
pen at 5 and 8 hexes, on the encoded row and the compose reply: the milk carried is at least half the
standing stream and spoils on the long walk, the fleece likewise, and the reply quotes the row).
Pinned for the carcass by
`work_party_caravan::a_far_hunt_lands_its_hides_with_its_packs_and_prints_a_smoothed_rate_home`
(on the encoded row: hide lands exactly on the turns food does, none before the first pack, and a
no-landing turn prints a non-zero hide `materialsRateHome` the compose reply quotes too), and for
the forage web by `forage_cultivation::a_far_hay_row_lands_its_fodder_and_fibre_only_when_a_pack_lands` (nothing lands
before the walk allows; the fodder ledger closes every turn) and
`work_party::tests::a_pack_carries_its_share_of_the_loads_goods`.

**On the deposit web the material IS the cargo** — see below.

**A crew at the source is what earns a lesson** (`crew_at_the_source`, the hunters present), while
the holding test asks what the player **staffed** (`take_crew_present`). Read the holding test off the
hunters present and a party with every hand on the road would retire its own row silently; read the
lesson off the staffed crew and a party walking out would learn at a source it has not reached.

### ⛔ The take flows HOME, always

To the band that owns the row, **never** to whichever band the party is standing beside. A party is an
*extension of its home band*, not a peer node in the supply network, in **either** direction:
`balance_supply_networks` has no party awareness at all, and a party's position never enters the
union-find. Cost and benefit have one owner — the home band feeds its party and receives its take.
Making the party a network node "so it can be fed" re-introduces the bug the take's rule forbids, one
direction over.

Pinned by `labor_allocation::a_partys_take_is_credited_to_its_home_band_not_to_the_band_beside_it`.

## The deposit web: the cargo is the material

**A far working posts a party exactly as a far patch does** — `party_source_position` answers the
deposit's own tile, and the Extract arm's out-of-range lapse (`status=lapsed reason=out_of_range`) is
deleted. There is **nothing special about wood or stone**: no code path in the arc names a material.
What a quarry the band has moved away from costs it is paid in walking, as a far patch's is.

**Cargo and bulk.** The caravan does not know what it carries. `WorkParty`'s load and every walker's
pack are **cargo** (what lands at home) measured in **bulk** (what a pack is measured in): food and
biomass on the two food webs, and on the deposit web **both are the material's own units** — one
number, so the caravan arithmetic is unchanged.

**⛔ ONE PACK IS THE HUNT'S OWN HAUL CARRY OVER THE MATERIAL'S WEIGHT.** `work_party::material_pack`
is `CaravanPricing::haul_carry / weight`: the bare `labor.hunt.per_worker_biomass_capacity` (**12**),
or the sled's `hunt_carry` (**40**) under the coverage and wear of the kit the row **claims** — the
same carry a hunter's pack is struck from. So a bare porter carries `12 / 2.4 = 5` wood and a sledded one
`40 / 2.4 ≈ 16.7`. The whole difference between two materials is the one `weight` on each; a
per-material branch, or an extraction-only carry lever, would be the defect.

**A slow far working lands nothing until its first pack fills, and the stone is in the load, not
lost.** A porter leaves only with a full pack (`WorkParty::close_turn`), so a lone hand at 0.8 a turn
against a sledded stone pack of `40 / 3 = 13.3` digs for 17 turns before the first landing, with the
deposit's stock falling, the store holding no stone, `materialYield` empty and `nextLoadHomeIn` `0`.
The load is published on an extract row: `loadUnits` (`WorkParty::load_cargo`, the material's
units cut and not yet sent), `packUnits` (the pack in the same units, stamped by the extract arm; `0`
with no party) and `loadHomeIn` (the caravan forecast's `first_load_turn` - turns until the next
landing, the wait for a pack to fill included; `0` = none within the horizon, `NO_LOAD_WITHIN_HORIZON`).
`nextLoadHomeIn` keeps its meaning (a pack already on the road). `loadHomeIn` is published on every
party row; `loadUnits` / `packUnits` only on an extract row, the one web whose load is in the row's
own units (a food web's is biomass). Pinned by
`work_party_caravan::a_slow_stone_dig_is_conserved_and_lands_only_when_a_pack_fills` (stock removed ==
store + load + porters' cargo every turn; the wire's load climbs, the pack matches, and
`loadHomeIn` counts down to the turn the stone actually lands).

**The haul carry is read off the row's kit, claimed whole like every job's.** `CaravanPricing` is
resolved over the row's stored kit — the same claim `LaborAllocation::item_budget` rations the band's
gear with — and every take kit (`sledding`, `woodcutting`, `stonework`) carries the sled, so a
kitted crew hauls on its sleds on every rung, felling and quarry included. The pricing's crew-weighted `deposit_take` per worker
(`CaravanPricing::deposit_gear_per_worker`) is the tool term the forecast adds to each turn's cut,
`present ×` that rate, and one pack per present hand is its carry: **the same carry caps the cut,
near and far** (`extraction::CrewLift`), as a hunter's haul bounds a kill. The sled is **charged
`biomass_hauled` over every extract take, in the carry's unit** (units × weight), against the row's
kit, at the take and after it — the hunt's own haul quantum and ordering.

**The take site** routes `outcome.taken` through `deliver_take_home` like every other arm. What
lands this turn — walkers' deliveries plus any pack landed now — is what is deposited through
`LocalStore::deposit_material` at the ground's characteristics and reported in the row's
`materials`; while the party walks out nothing is deposited. `actual` stays zero. **A local working
never enters the seam**: `deliver_take_home` speaks the food ledger's fixed-point `Scalar`, and the
round trip moves an `f32` take by an ulp, which is the local identity broken on the one row with no
party to explain it.

**One projection.** `extraction::DepositProjection` is regrow-then-take on a clone
(`renew_deposit` → `take_from_deposit`), and it is the only forward take formula on the deposit web:
`forecast_extract_caravan` steps it for a far working, the seed's local arm reads its first step, and
`extraction::project_realized_deposit` averages it for the query's local answer. A working is **spent**
only when nothing is reachable on ground that never renews; a crew of nobody takes nothing while the
stand regrows.

**Where it lands is `systems::CargoHome`**, resolved from the row's target in one place
(`CargoHome::of`): the larder for a food web, the material store — at the deposit ground's
characteristics and `materials_cfg.band_key` — for a deposit. Every settlement reads it: the foot of
the pass and every homeward walk's arrival (`bring_the_party_home`, off the walk's own `target`).
**The row's food projections are not written for a material cargo** (`CargoHome::is_food` gates
`publish_caravan_projection`): its rate home rides `netRateHome` alone, in material units per turn.

## ⛔ One function, stepped — shared by the turn, the seed and the query

`work_party::forecast_caravan` steps a party forward `yield_average_horizon_turns` from a state,
through `open_turn` → a projected take at whatever crew is present → `close_turn` each turn. The projected
take is the smooth headline's own step — `fauna::HuntProjection::step` and
`forage::ForageProjection::step`, which `project_realized_hunt` / `project_realized_forage` are loops
over — so the forecast runs the hunt's and the gather's own projection, not a second copy.
`forecast_hunt_caravan` / `forecast_forage_caravan` / `forecast_extract_caravan` are the three web
adapters, the last over `extraction::DepositProjection`. The run stops once the source is spent
**and** nothing is on the road or in the load, and averages over the turns stepped.

It is read in three places, and must stay one function:

| reader | where | what it publishes |
|---|---|---|
| the turn | the take site, from the state the turn leaves | the row's `netRateHome`, `realized` and arrival schedule (`publish_caravan_projection`) |
| the assign-time seed | `bin/server.rs::seed_source_yield` | the same three, plus `actual` = what lands next turn (`0` while walking out) |
| the compose-sheet query | `forecast_query::answer_work_party_forecast` | `rate_home`, the walk, the mean hunters on the road, the first landing |

**The row's projections are what arrives home, not what is taken.** `realized` is the headline the
food runway and the work board read, so a far row publishing what it takes this turn would promise
a larder food that is still walking home. The published split `meat + standing == actual`
is kept by scaling the two parts onto the row's `actual` in their own proportion.

**Priced at the row's STAFFED crew** (`work_party::CaravanPricing`), not at the hunters present this
turn: the forecast steps a crew that moves every turn, and neither the seed nor the query knows who is
on the road now, so the row's own head count off the band's share of its gear
(`BandItemBudget::with_prospective_row` beside its other rows) is the one input all three resolve
identically. The turn's *take* is still priced at the hunters present. **The kit is spread over the
staffed crew's take hands and settled on its claim** (`CaravanPricing::resolve(take_hands, claim,
…)`, `equipment.md` → "A ROW CLAIMS ONLY THE TAKE HANDS"), struck by the same `take_claims` function
in all three, so a party's carry is what its cutters and gatherers hold.

**The seed and the query step the band's STANDING party when it has one**, restamped for the crew
asked about — a stepper press on a live posting re-seeds that posting, not a fresh one that would
re-promise a walk out. With none, they step a party posted now. **Inside the apron the query answers
the ordinary local row's steady rate** with `posts_a_party: false` and every walk field `0`. The seed
declines no far row on any web, and its Hunt gate reads no hunt-only distance. A far
Extract row seeds `materials` with what lands next turn (nothing while walking out) and no food field.

Pinned by `work_party_caravan::the_query_quotes_exactly_the_rate_the_row_publishes`, which asks the
socket after a turn that has put somebody on the road and compares with the row's `netRateHome` read
off the **encoded** snapshot — exact equality, because both are one function from one state.

## The wire

Every party field on `LaborAssignment` (`snapshot.fbs`) reads `0` on a local row, and `partyWorkers ==
0` is the test for *"no party"*:

| field | what it is |
|---|---|
| `partyX` / `partyY` | the tile the workers stand on — the source's own position |
| `partyWorkers` | every hand the posting holds |
| `huntersOnTheRoad` | **live**, this turn: out with a pack or walking back. It moves `0, 1, 1, 0, 2…` and that is honest |
| `walkTiles` | the one-way walk, from the apron, shortened by any road |
| `walkOutRemaining` | `> 0` while the whole party is still walking out; `0` for the rest of the posting |
| `nextLoadHomeIn` | turns until the soonest pack lands; `0` = nobody is carrying a load home |
| `loadHomeIn` | turns until the next landing counting the wait for a pack to fill; `0` = none within the forecast horizon |
| `loadUnits` / `packUnits` | extract rows only: material units in the load at the source / units one pack carries |
| `netRateHome` | cargo per turn arriving home **and keeping** — net of transit rot — the number the row prints: food on a hunt or forage row, the material's own units on an extract row (the row's `kind` says which) |
| `spoiledRateHome` | cargo per turn lost on the walk home to transit rot, over the same forecast (#706); `netRateHome + spoiledRateHome` is what the porters carry in. `0` on a local row, an extract row and any walk every class survives |
| `transitKeepsTurns` | the shortest shelf life among the row's cargo classes that rot on this walk, in turns; `0` when nothing rots |
| `fodderRateHome` | a far forage row's fodder per turn arriving home (a hunt yields none) — `netRateHome`'s twin, smoothed off the same forecast, where the row's `fodderYield` reads only what landed that turn; the credited figure. `0` on a local row, a hunt and an extract row |
| `materialsRateHome` | a far forage row's, hunt's or pen's materials per turn arriving home (a hunt's hide, bone and sinew), one `MaterialPayoff` per material id, never summed; absent on a local row and an extract row. `materialYield` beside it reads only what landed |

The query is `QueryPayload::WorkPartyForecast` (`sim_runtime`, proto query field 7, reply field 10),
seat-gated like the other faction-bearing questions: band, `Hunt { herd_id }`, `Forage { x, y,
take_species }` or `Extract { x, y, material }` (proto oneof field 8), kit (named, never defaulted),
crew and floor. It is refused with a `query_error` token for an unknown band, herd (`unknown_herd`),
patch (`unknown_patch`) or deposit (`unknown_deposit` — ground holding none of that material), an
unknown or wrong-job kit, an invalid floor or an oversized crew. A deposit's `rate_home` is material
units per turn.

**The reply** is `posts_a_party`, `rate_home`, `walk_tiles`, `walk_turns`, `hunters_on_the_road` (a
mean, so a float) and `first_load_turn` (1-based, `0` = none within the horizon) — every walk field
reads `0` inside the apron — plus **`take_next_turn`** (next turn's take AT THE SOURCE by the asked
crew, struck on the hands its keeping leaves, before any walk) and **`keep_hands`** (the fractional
hands it spends keeping), appended (proto 7 / 8), and **`spoiled_rate_home`** / **`transit_keeps_turns`**
(proto 9 / 10) — the row's `spoiledRateHome` / `transitKeepsTurns`, answered by the same forecast, so
`rate_home` is net of transit rot. Pinned on the encoded row and the answer together by
`work_party_caravan::a_far_hunt_publishes_and_quotes_the_take_its_walk_spoils`. They are what the compose sheet previews a crew of
`n` on every web, rather than pricing every worker as a taker; pinned on a patch by
`forage_cultivation::a_kept_patchs_next_turn_take_is_quoted_on_the_hands_its_keeping_leaves`.

**`ForageCrewTake`** (proto query **9**, reply **12**) is the patch's whole crew curve in one round
trip — the hunt and deposit curves' shape: one `ForageCrewTakeRow{workers, take, keep_hands}` per
crew `1..=max_workers`, each row **the work-party forecast's own `take_next_turn` / `keep_hands` at
that crew** (`forecast_query::answer_forage_crew_take` asks it per crew), so the stepper and a
one-crew quote are one arithmetic. Seat-gated like the other faction-bearing questions. Pinned by
`forage_cultivation::a_patchs_crew_curve_is_the_single_crew_answer_at_every_size`.

**Each row also carries `next_rung_take` / `next_rung_keep_hands`** (proto 4 / 5): the same crew on
the patch once the rung in flight is finished — the next rung up where nothing is in flight — with
**that rung's keeping netted** (`forecast_query::patch_once_raised`: the meter seated at the rung's
top on a clone, `K` re-struck at the rung's gain, the bill re-struck at the finished rung). `0` at the
top of the branch. It is the compose sheet's *once sown / once tended* figure.
`rungQuotes[plant:farm].foodYield` / `rungQuotes[plant:tended].foodYield` are **not** that figure and must not stand in for it:
they are the rung's crew-blind payoff (`forage::rung_payoff`), so a crew too small to keep a Field
read `12.48` beside a sheet whose own keeping left it nothing. Pinned beside the next-turn quote by
`server::tests::a_lapsed_fields_quote_is_what_the_turn_pays_and_once_sown_nets_the_fields_keeping`.

**The next-rung half states every account and is priced for a CROP.** Each row also carries
`next_rung_fodder` (proto 6) and `next_rung_materials:[MaterialPayoff]` (proto 7) — the same take's
fodder and per-material vector, off one projected turn's biomass through the patch's own rates, as
the labor arm credits them. Fodder is the **credited** figure: `0` only where the basket yields none; the
commitment is to a fodder-bearing plant (`systems::committed_to_a_fodder_crop`, the credit site's own
gate). Materials are one row per material and never summed. The ask carries `crop` (proto 9): an
**uncommitted** patch is priced as committed to it when it grows in the tile's basket, else to
`forage::default_species_for_rung` for that rung; a committed patch ignores it. Pinned by
`server::tests::an_uncommitted_patchs_once_tended_is_priced_for_the_picked_crop_in_every_account`.

## Every exit walks everything home, through ONE stand-down step

**A caravan that ends early loses nothing on the road, and hands nothing over at once** (#706).
`systems::stand_down_party` is the one stand-down step: it turns the party into the band's
`HomewardWalk`s (`WorkParty::walk_home`) on `LaborAllocation::homeward`, which outlives the row —

- **a porter carrying a pack** finishes its walk (`walk_turns − turns_out` turns) and lands it;
- **a porter heading back out empty** turns round and walks back the way it came
  (`turns_out − walk_turns` turns);
- **the hands at the source** carry the load over the whole walk. **When nobody is at the source**
  (every porter on the road) **the leftover load is left behind** — no group walks without a hand, so
  it never lands. It was never income nor in the larder, so no ledger term or spoilage answers for it;
- **a party still walking out** walks back the turns it has covered, carrying nothing;
- a group already home (a porter that landed that very turn, a party stood down before its first
  step) is not listed.

**Each walk takes one step at the top of its band's labor pass** (before the starvation shed, so a
group arriving this turn is back in the pool the shed reads), and lands when `turns_left` reaches
zero through `bring_the_party_home` — the route arm, then the transit rot by its walk, added to
`last_food_spoiled`. A stand-down in the command window (unassign, abandon, `cancel_order`) is
stepped first on the next turn, so a porter one turn out lands then, as it would have on the live
row. A stand-down the labor pass makes **before** the party's turn opened (the shed, the unposted
sweep) goes through `stand_down_unopened_party`, which takes the party's step for this turn first
(`open_turn`, landing whatever it lands) — without it those walkers would lose a turn the
command-window paths do not cost.

**A player's cut walks its dropped hands home FROM THE COMMAND** — `LaborAllocation::set_assignment`,
the one place a crew is cut: a far row cut short of zero through `WorkParty::cut_crew`, one held at
zero through `WorkParty::walk_home`, onto `homeward` in the command itself (as `abandon`'s
`bring_the_dropped_party_home` already did). `walking_home` therefore covers them at once, so
`idleWorkers` and `BandWorkforce::assignable` never offer a hand still days from home, and a second
`assign_labor` cannot give them to another row. In `cut_crew` the hands at the source go first and
walk the whole walk carrying nothing — the load stays with those who remain; past them, porters on
the road nearest home first: one carrying a pack finishes its walk and lands it (rotting by its walk)
but does not walk back out, one heading back out empty turns round. A party still walking out sends
the dropped hands back the turns it has covered. A raise cuts nothing: new hands are at the source
at once, as they always were. Pinned by
`work_party_caravan::cutting_a_far_crew_walks_the_dropped_hands_home` (before any turn: the four on
the wire as walking home, `idleWorkers` unchanged, `assignable` without them, a second row refused
them; they rejoin only as they arrive) and `work_party::tests::a_deep_cut_turns_porters_round_nearest_home_first`.

> #### ⛔ THE STARVATION SHED'S HANDS LEAVE WITHOUT WALKING HOME
>
> The shed (`LaborAllocation::normalize`) drives the band's committed hands — `walking_home`
> included — down to the people it still has, so every hand it removes is one the band **no longer
> has**. Sending those hands home would list them on `homeward`, count them against the pool next
> turn and fire the shed again on the hands it had just shed: a far row of six losing two people
> would go 6 → 4 → 2 → 0. **Each hand the shed takes settles only the row it came off**
> (`settle_rejoining_on`): a staffed row is zeroed ahead of the shed, so a sweep over every source
> would read its rejoining walkers as excess and discard them, cargo and all, for a hand taken off a
> scout. **A staffed row is not shed at all** (#871): its hands are zeroed before the
> shed walks and refilled from the smaller pool after it, so only the hand-set crews (Warrior, a need row's
> muster) are trimmed; the hands a staffed row's party loses to the smaller pool
> are discarded the same way (`apply_staffing`'s `lost_people`), **including the rejoining hands a staffing cut flips off a row** (`LaborAllocation::settle_rejoining_discarding`: only the hands beyond the people lost walk home). So a row the shed **trims** reaches `post_a_party` below its party's crew
> (the only way it can, a player's cut having already matched them), and the party sheds the
> difference through `cut_crew`'s own order — the hands at the source first, then porters nearest
> home, whose packs go with them — with its walks discarded. A row the shed **drops** goes through
> `shed_unopened_party`: the party takes this turn's step (what lands now lands) and nothing walks
> home. Pinned by `work_party_caravan::a_far_row_the_shed_trims_sheds_once_and_nobody_walks_home`.

**The hands are away until they arrive.** `LaborAllocation::walking_home` sums the **plain** walks'
workers (a walk that [rejoins its row](#a-re-entered-rows-walkers-rejoin-it-and-are-counted-once) is
inside that row's `workers` already); `BandWorkforce::walking_home` nets it out of `idle` and `assignable`, and
`LaborAllocation::normalize` counts it beside the bench in the total it drives down (nothing in the
shed can shed a walker, so a pool below them strips every row and stops). It rides `SimState` with
the allocation (save v18) and sits outside the allocation's intent `PartialEq`, as a row's party
does.

Every path that ends a posting routes through the one step:

- **A lapsing row** — a holding with nothing left to hold; the row ends with `status=lapsed`. The
  packs its turn already landed land off the row (rotting by their walk), and its caravan is stood
  down before the row is removed.
- **A source that stopped posting** — the herd drifted back inside `band_work_range` (or the band
  moved up to it), or the herd **left the registry** (`status=lapsed reason=herd_gone`). Neither turn
  posts a party, so neither reaches the per-posting settlement; the foot of the pass sweeps every row
  still carrying a party that posted nothing this turn, stands it down, and clears `party` — **before**
  the `lapsed` removal, which would otherwise drop the row with its caravan on the road. A re-entered
  row is plainly local afterwards and publishes no party field. **Its walkers stay on the row**: the
  sweep marks every walk `rejoins_row` (below); a row the same pass lapses (`herd_gone`) flips them to
  plain walks as it goes.
- **Unassign** — `set_assignment` at zero stands the party down in the command (above); the row
  survives as a holding if it holds anything, with no party. A row the shed trims to zero walks
  home whatever its shed left.
- **Abandon / a zero-crew drop** — `LaborAllocation::drop_source_row` returns the row it removed, and
  `systems::bring_the_dropped_party_home` stands its party down.
- **The starvation shed** is the one exit that does **not** walk its hands home — see the callout
  above.
- **`cancel_order`** — `clear_kinds` drops rows with their parties too, so `handle_cancel_order` reads
  the rows it is about to clear and stands each one's party down through
  `bring_the_dropped_party_home`.

**The band carries the total; each row carries its own share.** A walk outlives its row, so the
band's fields (`PopulationCohortState`, appended) count every walk:

| field | what it is |
|---|---|
| `homewardWorkers` | **plain** walkers only — hands walking home, not idle, on no row; `idleWorkers` already excludes them. Hands walking back to a surviving row are in that row's `workers` and are not counted here |
| `homewardFood` | the food they carry, gross of the walk's rot (a deposit's material is not counted) |
| `homewardFoodSpoils` | of `homewardFood`, what rots before it lands (`HomewardWalk::food_that_rots`) |
| `homewardNextLoadIn` | turns until the soonest homeward load lands; `0` = none — the row's `nextLoadHomeIn`, carried past the row's end |
| `homewardAllHomeIn` | turns until the last plain walker is back; `0` = nobody walking home |

A row still on the board (`LaborAssignment`, appended) carries the walks whose `target` is its own
source, by `LaborTarget::same_source` — the identity a row keeps across a floor or crew edit — so a
cut or unassigned far row can say *"3 walking home"* under itself:

| field | what it is |
|---|---|
| `homewardWorkers` | **plain** walkers from this row — hands that LEFT the row (a cut, an unassign) walking home |
| `homewardAllHomeIn` | turns until the last of those hands is back; `0` = none |
| `homewardFood` | the food they carry, gross of the walk's rot |
| `rejoiningWorkers` | hands of this row walking back to it — already inside `workers`, not at the source until they land |
| `rejoiningAllHomeIn` | turns until the last of those hands is back; `0` = none |
| `rejoiningFood` | the food they carry, gross of the walk's rot (a deposit's material is not counted) |

**Both readings are one summation** (`work_party::HomewardTotals::of`, the row's through
`HomewardTotals::for_source`; the rejoining fields through `HomewardTotals::rejoining_for_source`), so
they cannot disagree. A walk whose row is gone (abandoned, lapsed,
cancelled) matches no row and appears on the band only, so the rows' `homewardWorkers` sum to at most
the band's. Pinned off the encoded row by
`work_party_caravan::{a_far_row_unassigned_to_zero_publishes_the_hands_walking_home_from_it,
a_partly_cut_far_row_shows_its_crew_and_its_walkers_until_they_arrive,
an_abandoned_rows_walkers_appear_on_the_band_only}`.

> #### ⛔ CARGO A STOOD-DOWN PARTY BRINGS HOME GOES ON THE LEDGER'S ROUTE ARM
>
> It is not any live row's income — a walk outlives its row, so no telemetry counts it in — and food
> that reached the larder through neither `food_income` nor a transfer would break the pinned identity
> `larder_delta == food_income − food_consumption − raid_forfeit − spoiled − left_behind + transfer_received −
> transfer_sent − into_store + from_store`.
> A party carrying goods home is exactly what `TransferLink::Route` is for, so `bring_the_party_home`
> books it there — through `LaborAllocation::book_crossing` as `TransferCause::PartyHome`, the one way
> a crossing is written, so the route arm and the cause-keyed crossings row agree and the band's own
> caravan never reads as trade (`campaign.md` → "The cause key and the crossings list"). Food a
> **live** posting lands (a delivered pack) goes through the row's `actual` like any other take.
>
> **A deposit party's cargo is MATERIAL and never touches the food ledger.** It is deposited into the
> store at the ground's characteristics and booked as a `TransferCrossing::material` crossing with
> the same `PartyHome` cause — the material route arm, which is the crossings list itself. Which of
> the two a party's cargo is comes from `CargoHome::of`, never from a check at the settle site.

Pinned by `work_party_caravan::a_cancelled_far_hunt_walks_every_pack_home_and_rots_it_by_its_walk`,
`::a_herd_back_inside_the_apron_walks_its_caravan_home_once` and
`::a_vanished_herd_walks_its_caravan_home_as_the_row_lapses`, each on the route arm.

## A re-entered row's walkers REJOIN it, and are counted ONCE

A herd that drifts back inside `band_work_range` sends the party home (above), and the row survives as
a local row at the crew the player set. Its walkers are **that crew's hands on the road**, not a
second set of hands, so they are counted on the row and nowhere else:

- **`HomewardWalk::rejoins_row`** is set on every walk the unposted sweep makes for a row that
  survives the pass (`stand_down_party(.., WALKS_BACK_TO_ITS_ROW)`). Every other stand-down
  (`bring_the_dropped_party_home`, a row held at zero, a row lapsing under its party) walks **plain**
  (`WALKS_PLAIN`).
- **Counting.** `LaborAllocation::walking_home` — and so `BandWorkforce::idle / assignable` and `normalize`'s total — counts **plain walks only**; `assigned_total` counts the row's
  `workers`, rejoining hands included. A band of eleven holding rows of four and four with three
  hands on the road home reads idle **3**, not 0: forage 4 + hunt 4 are committed and nothing is
  counted twice.
- **Hands present** (`LaborAllocation::hands_present_on` / `hands_present`) = the row's `workers`
  less its rejoining walkers (`rejoining_to`, matched by `LaborTarget::same_source`). A local row with
  three of four away takes with one. The crew a row's **take, keeping, kit claims, lessons and
  caravan posting** are priced on is the hands present; `assignment.workers` still answers "is this
  row held". The readers of it:
  - `systems::labor::advance_labor_allocation` — the row walk's `present_hands` (the party's crew,
    the take crew, the lesson test, the caravan forecasts' keeping hands);
  - `SiteCrews::of`, `site_keeping_claims` and the keeping asks — a site's keeping is paid by the
    hands there;
  - `take_claims::row_claims` (and so `LaborAllocation::item_budget`, the capture's kit lines and the
    craft suggestions' `take_row_gear`), `LaborAllocation::workers_on_job`;
  - `extraction::deposit_crew_needed` — the useful-cutters count;
  - the need-row muster — `MusterKit`, `muster_donors`, `musterable_pool`, `donor_order` and
    `MusterPricing::other_rows_at` lend only hands that are present.
- **Landing.** A rejoining walk lands exactly as a plain one does (the route arm, the transit rot by
  its walk) and changes no head count: the hand is on the row already and is present from then on.
- **The row goes far again while hands are still walking back.** The party posts with the hands
  present or arriving as its crew. A rejoining hand that lands on a turn the row posts a party joins
  it as a `Walker` heading back out empty with the whole walk ahead (`turns_out == walk_turns`, the
  state a porter is in the moment its pack lands): it is in the party's `workers` and not among
  `hunters_present` until its walk ends (`post_a_party`'s `returning`).
- **Every exit routes through ONE helper**, `LaborAllocation::settle_rejoining(ExcessRejoining)`,
  which restores the invariant *a source's rejoining hands never exceed its row's `workers`* (a source
  with no row holds none), settling the excess the most `turns_left` first:
  - `WalkHomePlain` — an unassign, a cut below the rejoining count (`set_assignment` cuts the present
    hands first, then flips the excess), `abandon` / a zero-crew drop (`drop_source_row`),
    `cancel_order` (`clear`, `clear_kinds`), a lapse (the removal at the foot of the labor pass) and
    the sweep's own zero-crew rows: the excess hands become ordinary walkers going home, counted in
    `walking_home` and landing into idle (`HomewardWalk::split_off` divides a group's cargo with its
    hands);
  - `Discard` — the starvation shed (`normalize`) trims a row's `workers` present-first and then
    rejoining, discarding the excess without walking home, as every hand the shed removes leaves.
- **Which turn's take is priced on the present hands.** The sweep runs at the foot of the pass, so the
  turn the herd comes back in is still priced as a local row at the full crew (as it always was); the
  next pass is the first at which the row's hands present are fewer than its crew.

Pinned off the encoded frame by `work_party_caravan::{a_herd_back_inside_the_apron_does_not_count_its_walkers_twice,
a_rejoining_rows_hands_are_counted_once_every_turn_until_they_land,
a_re_entered_rows_take_is_priced_on_the_hands_present,
a_cut_below_the_rejoining_count_flips_the_excess_to_plain_walkers,
an_unassign_flips_every_rejoining_walk_to_plain, a_lapse_flips_every_rejoining_walk_to_plain,
the_shed_discards_the_rejoining_walkers_it_trims,
a_rejoining_hand_landing_on_a_re_posted_party_walks_back_out_the_whole_walk}`. `SAVE_FORMAT_VERSION`
37 (the flag rides `LaborAllocation::homeward`).

## `BandReach` no longer asks about distance

It used to carry the band's position and the two lapse distances, because the arms abandoned an
out-of-reach row on the same `continue` every keeping draw and material spend sat beneath. Nothing
lapses for distance now, so the only thing left that makes an arm skip is a herd the registry no
longer carries. The type survives rather than collapsing into a bare `registry.find`, because *"will
the arm reach this row"* is the question the settlements must go on asking.

## Migration mode — the band's camp moves with a migratory herd (#797)

Design: `docs/plan_roaming_bands.md` §Migration mode. This section is the as-built rationale.

**It is a box on the hunt row, not an order.** `LaborTarget::Hunt::move_with_herd` (wire:
`AssignLaborCommand.move_with_herd`, text token `follow`, snapshot `LaborAssignment.moveWithHerd`).
`same_source` keys a hunt row on the herd id alone, so the flag is a mutable property of the row, as
the floor is: re-sending the row without `follow` turns it off.

**`follow_hunted_herds` issues the movement the band already has.** It lives beside
`advance_band_movement` (`systems/expeditions.rs`) and is registered in the Population chain
**immediately before it**. The herds have already moved this turn (`advance_herds`, Logistics), so
the band re-aims at where its herd now stands and steps right after it: a band camped in the herd
stays on the herd's tile through loiter and migration, and every kill is a camp kill. No work-party,
porter or kill code changed. A band that turns the mode on while far away hunts nothing until it has
caught up (see "Hunting by need" below: the row is a need row and only a camp kill is ever mustered).
A resident band only (never a detached party). `LaborAllocation::followed_herd` follows a row with
the flag **whatever its head count** — a need row holds no standing workers. If the band already
stands on the herd's tile any `BandTravel` is removed; the herd gone from the registry does nothing.

### ⛔ Re-aiming keeps `departed`

A band that already carries a `BandTravel` has its `target` updated **in place**. A fresh
`BandTravel::to()` is `departed: false`, and `advance_band_movement` re-runs the long-move carry shed
(`.claude/rules/core_sim/band-carry.md`) on the first step of a not-yet-departed order that starts
beyond `carry::move_ferry_reach_tiles` — so replacing the order every turn would shed the packs again
on every step of a far catch-up. Only a band with no order gets a fresh one, and a far start sheds
once, as any long move does. `migration_mode::a_far_start_…` refills the larder each turn and counts
the `left_behind` lines; swapping in a fresh `BandTravel::to()` makes it fail on turn 2.

### Two rules clear the flag

- **One herd at a time.** `handle_assign_labor` setting `move_with_herd` on a hunt row clears it on
  the band's other hunt rows (`LaborAllocation::clear_move_with_herd_except`).
- **A `move_band` order ends it.** `handle_move_band` clears it on every hunt row of that band;
  otherwise next turn's follow would pull the band back to the herd it was told to leave.

### Only a migratory herd can be followed

`validate_labor_policy`'s hunt arm (which runs only when workers > 0, so an unassign is never
refused) rejects the flag unless the herd's `size_class` is `SizeClass::Migratory`, with a reason on
the hunt channel. A resident herd never leaves its few tiles, so there is nothing to relocate for.

Tests: `tests/migration_mode.rs` (loiter and migrate camps, the far start, the wire) and, for the
command boundary, `bin/server.rs` `migration_mode_*`; the `follow` token round-trips in
`sim_runtime::command_text`.

### Hunting by need (#798)

Design: `docs/plan_roaming_bands.md` §Hunting by need. Engine: `core_sim/src/hunt_by_need.rs`
(`assess_need`), the muster in `components.rs` (`LaborAllocation::muster_donors`) and its
application in `systems/labor.rs` (`apply_muster` / `restore_muster`), the wire in
`snapshot/population.rs`.

**A hunt row with `move_with_herd` is a *need row*, and it holds no standing workers** (`workers ==
0` always). `set_assignment` forces it to zero whatever count a command names (the hands go back to
idle) and keeps it by its flag: `handle_assign_labor` never drops it at zero, the Hunt arm's holding
lapse (`!row_is_held && !is_need_row()`) passes it, and `validate_labor_policy`'s migratory check
runs at zero too. `assign_labor … hunt <n>` **without** `follow` on a need row is an ordinary hunt of
`n` again (zero drops the row as it always did); `move_band` clears the flag and the next labor pass
retires the empty row.

**The plan is `LaborAssignment::muster_crew`** — the hands the row sends next turn, `0` = waiting.
Like `party` it is outside `LaborAssignment`'s `PartialEq` (a fact the turn restamps), and it rides
the save (`SAVE_FORMAT_VERSION` 34). The donors are never stored. **Beside it rides
`LaborAssignment::planned_crew`** - the meal-sized crew `assess_need` priced at the same decision,
whether or not the row sends (`0` when no crew can be raised, the herd is gone or out of camp
range): a waiting row has `muster_crew == 0` and a planned crew, and the craft suggestions equip that
crew ahead of the hunt (`crafting.md` -> "Craft suggestions"). Also outside the `PartialEq`, and on the
save.

**`planned_crew` is the crew the hunt WANTS** (`NeedAssessment::wanted_crew`): the meal-sized crew
before the equipment cap, so where bare hands cannot wound the quarry a band short of spears sends the
few it can equip, or nobody, and where they can it sends the whole wanted crew; the craft suggestions
ask for the spears the wanted crew needs. **A band holding none of the kit on such a quarry** raises
no useful crew over its own gear, so nothing is sent (`muster_crew` 0, `turnsToKill` 0,
`turnsUntilHunt` `NO_HUNT_NEEDED`) - but `wanted_crew` (and so `planned_crew`) is sized from the
curve priced as if every hand held the whole take kit (`hunt_by_need::unarmed_assessment`: a
`fully_equipped_ledger` of the kit's items unworn at their default tier, no competing rows, no
muster), by the same meal sizing; `0` when even that curve finds no useful crew. `muster_crew` is
the capped crew that goes out; the wire's `musterCrew`, `turnsToKill` and `turnsUntilHunt` are read
off the same capped assessment the turn makes.

**The decision, at the foot of the band's labor pass for next turn** (`assess_need`):

| step | rule |
|---|---|
| herd gone, or beyond `band_work_range` of the band | `muster_crew = 0` — **only a camp kill is mustered**; a one-turn crew cannot run a caravan, so a need row never posts a party and a band still catching up hunts nothing |
| crew | **sized to the meal** (below): the smallest row of `hunt_crew_take_curve(..)` landing the animals the meal calls for, never above `hunt_useful_crew`, priced with `max_workers` = the musterable pool (idle + every donor row's hands) |
| no crew | `0` |
| equipment cap | the crew is capped at **the hands the band can fully equip with the kit items that bind a camp kill** (`MusterPricing::equippable_crew`): per such item, the units no row claims (`unclaimed_units x workers_per_unit`, floored) plus the hands the lendable donor rows' settled units would arm (each row capped at the hands it has present), and the least over those items. **The items that bind a camp kill** (`hunt_by_need::kill_bearing_items`, one list for the cap and for `muster_kit`'s shortfall) are the kit's items declaring a stat the kill reads - `attack`, `dispersion` or `exposure` (`EquipmentStat::bears_on_a_kill`), on the item or any tier - never an item id; the sled (`hunt_carry`, `deposit_take`) is not one, because a need crew is only mustered inside `band_work_range`, where nothing is hauled and the sled wears nothing. **Never caps (`NO_KIT_CAP`)** when no item of the kit binds a camp kill, or when the bare hunter already wounds the quarry (`combat::strike_damage(inputs.intrinsic.attack, defense) > 0` against the quarry the hunt curve prices): the gate is cleared bare-handed, so a kit shortage does not stop the hunt. `crew = min(meal-sized, cap)`; a cap of `0` sends nobody (`muster_crew` 0, `turnsToKill` 0, `turnsUntilHunt` `NO_HUNT_NEEDED`, even mid-hunt) |
| a hunt in progress | the crew was out this turn, the herd has `wounds.pending() > 0` and **no kill landed** → send, whatever the larder says |
| otherwise | send iff `runway <= turns_to_kill + follow.need_margin_turns` (default **1**); `turns_to_kill` is the first non-zero slot of `fauna::project_arrivals_hunt` at that crew (`fauna::hunt_crew_turns_to_kill`), `runway` is the **need clock's** (`snapshot::kill_turns_of_food`, below) and the `NOT_FOOD_LIMITED_TURNS` sentinel never triggers |

**Growth's trend reads a need row at its `sustainable`, not its `realized`.** `band_food_flow`
(`systems/population.rs`) zips `assignments` with `last_yields`; a need row's `realized` is the
take at the hands present this turn, so it is 0 on every waiting turn and lumpy on a crew turn, and a
fully fed following band would read as earning nothing and take the deficit penalty on the birth
trend. The need row contributes the herd's long-run `SourceYield::sustainable` instead; every other
row still contributes `realized`. The need clock (`snapshot::food_terms_over` / `standing_yields`)
still excludes the need row, because the hunt counting itself as income would stop it ever
triggering. Pinned by `need_row_contributes_sustainable_to_steady_income`.

### The clock counts only the food the kill replaces

`snapshot::band_turns_of_food` (the wire's `turnsOfFood`) counts the whole larder, and a trigger read
off it let a band burn a dried reserve to its last turn before its first hunt (a band with 66 food,
mostly 60-turn `dry`, reading "hunt goes out in 22 turns · food lasts 25"), and then, after each
kill, eat the meat and go back to burning the reserve. So the need clock reads the larder the kill
stands in for:

- **The larder it counts is the classes that keep no longer than this herd's kill does**
  (`spoilage::keeps_no_longer_than`, through `band_shelf_life` for the kill's class and for each stored
  class). A class that keeps longer is a reserve. `snapshot::kill_food_terms` /
  `kill_turns_of_food` are `band_food_terms` / `band_turns_of_food` over that subset
  (`FoodMix::retaining`), with `rot_ahead` applied to the subset; **net eating (demand less steady
  income) is unchanged**, and `turnsOfFood` is untouched. **The pooling term is the band's STEADY
  one** (`snapshot::pooling_steady_nets`, the published runway's own, `campaign.md` -> "`turnsOfFood`
  is `larder / net drain`"), struck for the labor pass over every networked band before any band is
  paid and passed to `need_clock` / `kill_turns_of_food`: a neighbour's lumpy whole-animal turn
  neither fires nor delays a hunt. The term is a share of the network's net (demand less income),
  which the larder-class subset does not touch, so it applies to the kill-class larder unchanged.
- **Both the trigger's runway and the meal's usable larder read it** (`hunt_by_need::need_clock`,
  one call per herd for the turn and the capture). Today only `flesh` counts, so a band arriving with
  no meat has a runway near nothing and the first hunt goes out at once; after a kill the next goes
  out as the meat runs low. When drying (#708) lengthens the kill's shelf life the longer classes
  join the count through `band_shelf_life` — no lever.
- **On the wire:** `LaborAssignment.needRunway` (decode key `need_runway`) — on a need row, the turns
  the meat on hand lasts, the figure `turnsUntilHunt` counts down from (`999` = not food-limited,
  `0` off a need row). A row reading "food lasts N" beside "goes out in M" reads this, not the
  band-wide `turnsOfFood`.

Pinned by `hunt_by_need::{a_dried_reserve_with_no_meat_sends_a_crew_at_once,
with_meat_on_hand_the_band_waits_and_hunts_as_the_meat_runs_low,
a_kill_that_keeps_as_long_as_the_reserve_counts_the_reserve}`.

### The crew is sized to the meal

The useful crew is where the take curve stops rising, and for small easy game that is enormous:
Marsh Grazers (47 a head, ≈ 2.8 food an animal, 37 animals of room) priced a crew of 131 on a camp of
200, which would kill dozens of animals in a turn that mostly rot within `flesh`'s four. So
`assess_need` sizes the crew to **what the band can eat of one kill before it spoils**:

```text
net_eat = max(0, food_demand − Σ realized)          // band_turns_of_food's own terms
keeps   = spoilage::band_shelf_life(keeping, held, class) // the class the herd's meat lands in
meal    = max(0, net_eat × keeps − usable_larder)   // usable = larder − rot_ahead, as the runway
animals = max(1, ceil(meal / food_per_animal))      // food_per_animal = body_mass × provisions_per_biomass
crew    = smallest curve row with likely ≥ animals  // CREW_TAKE_RISE_TOLERANCE slack; else the useful crew
```

- **One whole animal is the floor** (an animal is indivisible), and the crew never exceeds
  `hunt_useful_crew`. A mammoth is unchanged: no row of its curve lands one in a turn, so the crew is
  the useful one.
- **The terms are shared, not copied.** `snapshot::band_food_terms` (`BandFoodTerms`: demand, steady
  income, usable larder) is what `band_turns_of_food` and the meal both read;
  `hunt_by_need::herd_meal` builds the `NeedMeal` for one herd (class via `FaunaConfig::keeping_for`,
  falling back to `kill_fallback_class`; food per animal via `fauna::herd_food_per_animal`, the
  figure behind the wire's `foodPerAnimal`). The turn (labor pass) and the capture both call it, so
  the wire's `musterCrew` is what the turn musters. The `finishing` path sizes the crew the same way.
- **Preservation moves the meal through `spoilage::band_shelf_life`** — the one place a band's shelf
  life is read (`campaign.md` → "Food spoils by keeping class" and "What a store buys"). A band
  holding a drying rack keeps its `flesh` longer (`held`, resolved once per band per capture or
  turn), which lengthens the rot rule and the meal together: a bigger meal, a bigger crew, a bigger
  haul. A pack walking home is away from the rack and keeps only the base life.

The meal's `usable_larder` is the same kill-class larder as the clock's (above), not the whole store.

**Wire** (appended): `PopulationCohortState.huntMeals:[KeepingMeal{keeping, food}]` — the meal for
every configured keeping class, in the keeping table's order, each at that class's shelf life — and
`HerdTelemetryState.keeping` — the class the herd's meat lands in (empty only for a species the table
cannot resolve). A compose sheet sizing a crew before the row exists reads the `huntMeals` entry
named by the herd's `keeping`, divides by the herd's `foodPerAnimal`, floors at one animal, and takes
the first crew-take row reaching it (never above the useful crew). Native decode keys: `hunt_meals`
(array of `{keeping, food}`) on the band dict, `keeping` on the herd dict. Pinned by
`tests/hunt_by_need.rs` (`a_crew_is_the_smallest_that_lands_the_meal_far_below_the_useful_crew`,
`a_mammoth_is_still_sent_the_useful_crew`, `a_bigger_larder_sends_a_smaller_crew`,
`a_meal_of_nothing_still_calls_for_one_whole_animal`, `a_longer_shelf_life_sends_a_bigger_crew`,
`the_wire_carries_the_meal_per_keeping_class_and_the_herds_class`), each against an oracle built from
the fixture's own numbers and the compose sheet's crew-take query.

### ⛔ "Wounds pending" is a hunt in progress, not `pending > 0`

A crew that kills a mammoth deals more damage than the body holds and the excess banks toward the
**next** animal (`DamageLedger::strike`), so a herd carries a small `pending` after almost every
kill. Read as *"the animal is partly down"* that remainder sent a full crew after the next mammoth
every time, whatever the larder said, for ever. The rule is therefore *the crew was out this turn,
the animal took damage and is not down*; Pinned by
`hunt_by_need::wounds_keep_the_crew_going_until_the_animal_is_down_and_the_carcass_lands_whole`,
which refills the larder every turn so only the wound can keep the crew out, and asserts the remainder
after the kill sends nobody.

**Applied in `advance_labor_allocation`, after the starvation shed and before the pools, the site
keeping and the row claims**: for each need row with `muster_crew > 0` whose herd is inside
`band_work_range`, `muster_donors(idle, need_idx, crew, ..)` is clamped to what the donors hold now,
the donor rows' `workers` (and the bench's crew) are cut and the need row's set to the crew. Everything downstream reads those
numbers; kits come through the ordinary claims at the need row's own Priority. After the row walk
`restore_muster` hands every donor its hands back and the need row returns to zero.

- **Donors**: idle first, then source rows (forage, hunt, extract) with no party posted, not a need
  row and **whose source is within `band_work_range` of the band** — decided by geometry
  (`hunt_by_need::source_is_local`, on `work_party::party_begins_past`, the threshold `post_a_party`
  posts past), never by "a party exists yet", so a brand-new far row can't lend. Order is `Low` →
  `Normal` → `High`, the later row first within a tier. Role rows and road keepers never lend. It
  may come up short. The turn and the capture pass the same predicate to `muster_donors`.
- **Idle hands give way to the kit when it is short.** With the take kit short
  (`MusterKit::shortfall > 0`) `muster_donors` takes idle hands only for `crew - shortfall` first,
  then the kit-carrying donors up to the shortfall, then the rest of the idle hands, then the ordinary
  donor order - so a bare idle hand never takes the place of a hand carrying a spear. With no
  shortfall the order is idle, then Priority alone. `MusterPlan::from_idle` is the total idle taken.
  The shortfall is struck over the same kill-binding items as the cap (a sled shortage reorders no
  donor). On a quarry bare hands cannot wound the curve prices only the hands the kit arms, so the
  crew is the free kit's hands and the crafting bench is reached only by a crew the kit fully arms - a
  band short of spears does not strip its bench of the crafters who would make them; on a quarry
  bare hands wound the shortage caps nothing and the whole wanted crew goes, bare hands included.
  Pinned by
  `hunt_by_need::{a_band_short_of_the_kit_sends_only_the_hands_it_can_equip_and_leaves_the_bench_alone,
  a_band_with_no_kit_sends_nobody_on_a_quarry_bare_hands_cannot_wound,
  a_band_with_no_kit_hunts_bare_where_bare_hands_wound_and_still_asks_for_spears,
  a_band_with_spears_and_no_sleds_sends_the_speared_crew,
  a_kit_shortage_binds_only_where_bare_hands_cannot_wound,
  a_short_kit_is_lent_by_its_donor_before_any_idle_hand_goes}` and
  `components::tests::a_short_kit_holds_the_idle_back_until_the_donors_holding_it_have_lent`.
- **The crafting bench lends like a row, per order.** It is not a `LaborTarget`, so `muster_donors` takes it
  as a `MusterBench` (`MusterBench::of`; `None` for a bench nobody is at) beside the allocation, one
  candidate per staffed order (`orders: [(index, the order's priority, its crew)]`). Each order joins the donor order
  ranked by its own mark among the source rows, and **within a tier it lends before that tier's
  rows** (a bench pays into no account — the famine shed's own tie-break, `yield-forecast.md` →
  "The crafting bench is a candidate in the walk"). It stands at camp, so it is always local, and it
  carries no hunt take kit, so it only joins the ordinary-order pass, never the kit-carrying one.
  `MusterPlan::from_bench_orders` is each order's share (`from_bench` is the sum, `total()` includes it) and
  `musterable_pool` counts every order's crew. `MusterPricing::bench`, `HuntCrewGear::bench` and the forecast query's `MusterScene` carry
  it to every reader, so the board, the turn, the crew pricing and the craft suggestions agree.
- **Applying the bench's loan is non-destructive** (`apply_muster`): each order's loan is written to
  `BenchOrder::lent_to_hunt` and the crew itself stays - never `remove_order`, so the queue, every order's
  items and made count and the last grade all stay. `advance_crafting` works `crew − lent_to_hunt` per
  order and clears it. That is what makes this turn's craft progress reflect the lent hands, and a fully lent
  order bank nothing and set nothing aside. The field is `0` at every turn boundary.
- **Kit-aware order** (`MusterKit`, struck by `hunt_by_need::muster_kit` from the band's own
  `BandItemBudget` on the rows' standing claims): an item of the need row's kit is *short* when the
  units no row claims (`BandItemBudget::unclaimed_units`) arm fewer hands than the crew. When one is,
  the donors that carry a short item and were settled units of it lend **first** (Priority order
  among them), only as far as the shortfall in kitted hands; then everyone in the ordinary order from
  what each still holds. Otherwise the order is Priority alone. Without it a harvest donor lent its
  hands and the crew claimed stalking kits off the shared budget, stripping boar hunters who kept
  their hands but lost their gear. `muster_donors` is still the one function the turn
  (`apply_muster`, claims struck before any hand is lent), the capture and the craft suggestions
  call. Pinned by `hunt_by_need::{when_the_hunts_kit_is_short_the_donor_holding_it_lends_first,
  when_the_kit_is_not_short_the_lowest_priority_lends_first, the_turn_lends_the_donors_the_board_named}`
  and `components::tests::a_short_kit_puts_the_donors_holding_it_first_up_to_the_shortfall`.
- **A going-out crew's kit shortage shows on the rows.** `apply_muster` crews the need row ahead of
  the turn's kit settlement, so while `muster_crew > 0` each take row's published `kitToe` is read
  off the mustered gear (`mustered_take_gear`, shared with the hunt-turn craft lines —
  `crafting.md` → "Craft suggestions"), and so is `kitWorkersHolding` (the same pass's coverage), so
  the two agree; a waiting row keeps the standing reading for both. Pinned by
  `hunt_by_need::a_crew_going_out_publishes_the_shortage_on_the_rows_and_a_waiting_row_does_not`.
- **A donor emptied for the turn is not lapsed**: the holding test asks `row_is_held` (hands before
  the loan), while the lesson test still asks who is actually there.
- **Priced over the gear the muster brings** (`hunt_by_need::MusterPricing`): a need row holds no
  hands, so a curve priced over the **free** units alone arms nobody on a band whose stalking kits
  are all claimed by its boar-hunt rows - and a quarry bare hands cannot wound (Marsh Grazers,
  defense 3) prices at useful crew 0, the hunt never goes out, and the kit-aware donor order is
  moot. A hunter lent from a boar row brings his kit, so `HuntCrewCurveInputs::muster` re-strikes the
  competing rows **at every crew size**: `MusterPricing::plan_at(c)` is `muster_kit` +
  `muster_donors` (idle first, kit-carrying donors first up to the shortfall), and
  `other_rows_at(c)` scales each lent row's claim by the share of its hands that stayed. The plan is a
  function of the crew and the *standing* claims alone - the reduced claims are derived from it, not
  fed back - so there is no fixed point. **One function, four readers**: the labor decision
  (`assess_need`: useful crew, meal-sized crew, `turns_to_kill`), the capture (`with_hunt_curve` for
  a need row, so `huntUsefulWorkers`/`musterCrew`/`turnsToKill` are the turn's), the hunt-turn craft
  pass (`hunt_turn_shortfall_lines`) and `apply_muster` (the donors actually lent) all call
  `MusterPricing`, so they cannot disagree about the gear. Ordinary rows leave `muster` `None` and
  price over their own claims as before. Pinned by
  `hunt_by_need::{a_quarry_bare_hands_cannot_wound_is_hunted_with_the_kit_the_donors_bring,
  the_sheet_prices_a_need_row_over_the_muster_when_it_asks_with_follow}` (both fail with the muster
  pricing switched off).
- **The Assign hunters sheet asks with `follow`** (`HuntCrewTakeQuery.follow`, proto field 7):
  the same curve for the same row. Without it the query prices an *ordinary* hunt row, which
  competes for gear at its Priority; a client composing a `follow` (need) row sends `follow = true`
  and `max_workers` = the musterable pool (`huntUsefulWorkers` is already priced over it), and the
  "Sends N" figure is then the row's own `musterCrew`.
- **`HuntCrewTakeQuery.assume_kit_held`** (proto field 8) prices the kit as if the band held it:
  the band's wear and its competing rows are replaced by `max_workers` fresh units of every item of
  the asked kit and no other row, so the answer equals the ordinary curve of a band that really
  holds them (`forecast_query::an_assumed_kit_prices_the_curve_a_band_holding_it_reads`). It is the
  AI's outfitting window's question (`ai-driver.md` → "The demand board"); the sheets send `false`.

- **`HuntCrewTakeRow.home_animals_likely` / `home_first_load_turn`** (proto 8 / 9) are what each crew
  LANDS at home: `forecast_query::answer_hunt_crew_take` asks `work_party_forecast` (the function
  behind `WorkPartyForecastReply::rate_home`, so the turn, the seed and the query agree) once per crew
  size and divides the food rate by the herd's food per animal. `animals_likely` stays the take AT THE
  SOURCE and is the same at every distance; the home row falls with the walk, the porters and the rot
  and equals it inside the apron (no party), and on a `follow` ask (a camp kill). With
  `assume_kit_held` the per-crew forecast is struck for the same hypothetical ledger. Pinned by
  `work_party_caravan::the_crew_curves_home_rate_is_what_the_row_lands_at_every_distance` (1, 3 and 5
  hexes, the curve's home row against the live landed take over 20 turns).

**The wire** (`LaborAssignment`, appended after `moveWithHerd`; `PopulationCohortState`):

| field | meaning |
|---|---|
| `musterCrew` | the hands this need row sends next turn (`0` = waiting) |
| `lentToHunt` | on a donor row, the hands it gives up next turn (same `muster_donors` call) |
| `BenchState.lentToHunt` / `BenchOrder.lentToHunt` | the hands the crafting bench gives up next turn — the sum of, and each order's share of, that same call (`MusterPlan::from_bench_orders`); an order's `crewAtTool` / `crewByHand` stay the crew the staffing dealt. Pinned on the encoded frame by `hunt_by_need::{the_bench_lends_by_its_mark_and_before_the_rows_of_its_tier, this_turns_craft_progress_reflects_the_lent_hands, a_lent_bench_keeps_its_order_progress_and_drawn_pile}` |
| `needRunway` | on a need row, the turns the meat on hand lasts (the need clock above); `0` elsewhere |
| `turnsUntilHunt` | on a waiting need row, `ceil(runway - turns_to_kill - margin)`, floor 1; `NO_HUNT_NEEDED` (`u32::MAX`) when the larder is not food-limited, no crew can be raised or the herd is out of camp range; `0` on a sending row |
| `turnsToKill` | turns until the animal is down at the planned crew, counting wounds; `0` when no crew can be raised |
| `killProgress` | `wounds.pending() / durability`, in `[0, 1)` |
| `PopulationCohortState.idleMustered` | the idle hands the muster takes next turn |

For a need row `huntUsefulWorkers` is priced over the musterable pool, not idle only. The native
decode keys are the snake_case of each (`muster_crew`, `lent_to_hunt`, `need_runway`, `turns_until_hunt`,
`turns_to_kill`, `kill_progress`, `idle_mustered`).

Tests: `tests/hunt_by_need.rs` (the full and the lean larder, the muster order and exactly what the
turn took against the published plan, the small band, the wound rule and the whole carcass, the far
herd, the save and the wire both ways), `components::tests` (the donor order and exclusions), and
`bin/server.rs` `a_follow_order_creates_the_need_row_at_zero_…` / `unfollowing_…` /
`a_move_order_ends_a_need_row`.

## The roaming skills — herd lore, travois, drives (#799)

Design: `docs/plan_roaming_bands.md` §"The roaming skills — decided". Three **faction knowledges** on
the discovery ledger, owned by `core_sim/src/roaming_skills.rs`. They are not ladder rungs — nothing
is built or held — so each has its **own practice signal**, the way `storage` is taught by rot, and
each is priced in `intensification_ladder.json` → `knowledge.lesson_costs` (all **20**, like every
lesson) and credited through `LadderKnowledge::ledger_credit` (practice ÷ cost), the one seam that
turns practice into ledger progress. Ids continue the sequence (2011 is retired, 2018 is storage):
`herd_lore` **2019**, `travois` **2020**, `drives` **2021**, resolved by `discovery_id_for` and
mirrored in `start_profile_knowledge_tags.json` (which grants none of them at the start).

| Skill | Taught by (quantum) | Effect |
|---|---|---|
| `herd_lore` | each hex a **resident** band steps in `advance_band_movement` while the herd its hunt row follows (`LaborAllocation::followed_herd`) is on a `RoamState::Migrate` leg — `learn_rate` per hex. A herd that loiters teaches nothing; a band under a plain move order is not following | `HerdTelemetryState.nextGroundX/Y` — see below |
| `travois` | a departure's long-move shed: `learn_rate × shed share`, share = shed load ÷ held load (`carry::shed_share`, both measured by `CarryLoad::load`), clamped `0..=1`, **once per departure** (the `!departed` branch). A move that sheds nothing teaches nothing | `carry.travois_carry_multiplier` on `per_worker_carry` — see `band-carry.md` |
| `drives` | each turn a crew works the herd its band follows (`move_with_herd`) **as a camp kill** — the same `crew_at_the_source && working_the_herd` gate as the hunt lesson, and the herd inside `band_work_range` (`work_party::party_begins_past`), not a posting. `learn_rate` per source per turn, never scaled by the crew | `hunt.drive_engage_gain` / `hunt.drive_full_head_count` on `herd_engage_rate` |

**Herd lore's field is the grounds the herd goes to next, in both phases.** `step_index` is the anchor
the herd is AT while it loiters and the anchor it LEFT while it migrates (arrival advances it), so
`route[(step_index + 1) % len]` ([`roaming_skills::next_ground`]) is the ground it leaves for after
the current loiter and, mid-leg, the destination it is already walking to. `nextX`/`nextY` stay the
leg's next single hex. The pair is `-1` unless the viewer's people know herd lore, and always `-1` for
a graze-wandering herd or a route of fewer than two anchors. It rides the herd row, so the row's own
fog gate (`herd_is_visible`) is the visibility gate; **the ground tile is deliberately not
fog-checked** — seeing past the fog to where a herd is going is the lesson. `HerdSnapshotInputs
.herd_lore_known` is resolved once per capture off the ledger.

**Drives is one multiplier on one seam.** `fauna::herd_engage_rate(herd, fauna, drives_known)` takes a
wild herd's rate × `1 + drive_engage_gain × min(head_count / drive_full_head_count, 1)`
(`roaming_skills::drive_engage_multiplier`; head count = `biomass / body_mass`). It is the wild arm
alone — a pen and a halter have their own reach gains. The flag travels on the party:
`HuntingParty::drives_known`, set from `PartyResolution::drives_known` (a **required** field, so a new
construction site must answer), and on `HuntCrewCurveInputs` / `HuntCrewLevers` / `ClaimSources` where
no party exists yet. `resolve_hunt_engagement`, `engagement_reach`, `hunt_useful_take_hands`,
`hunt_crew_needed`, the projections and `forecast_source_yield`'s `engage_rate` therefore read one
value; every construction site resolves it for ITS faction (`labor.rs` per band, `advance_expeditions`
off the home people, `forecast_query` / `seed_source_yield` off the asking band,
`take_claims::with_world_sources(world, faction, ..)`). The shipped `drive_full_head_count` **100** is
in heads: a migratory herd is 1,600–12,000 biomass (mammoth 8,000–12,000, the others 1,600–4,000), which at the light roster's body masses
(reindeer 20 … steppe runner 53) is roughly 34–180 head, so 100 is the top of a horse-sized herd, while a mammoth herd (5–15 head) gains almost
nothing.

**The roster carries them as a branch of their own.** `LadderConfig::standalone_knowledges` (required)
files a knowledge no rung teaches under a wire `branch` token and an `area` (here `roam` / `reach`,
orders 1–3); `knowledge_roster()` appends them after the rung-taught ones with `is_step` read off
the rungs (false for these, since no rung waits on them), so `ladderKnowledge` and `intensificationKnowledge` publish them with no client list. See
`intensification.md` → "Knowledge no rung teaches".

## The tests that carry the arc

| test | claim |
|---|---|
| `work_party::tests::an_eight_hex_source_walks_six_each_way`, `work_party_caravan::a_source_eight_hexes_out_walks_six_each_way` | Ray's formula, in the arithmetic and on the wire |
| `work_party::tests::the_steady_share_at_the_source_is_pack_over_pack_plus_the_round_trip` | `L / (L + 2·w·r)` within tolerance, with a liveness conjunct |
| `work_party::tests::more_hunters_land_the_first_load_sooner` | the first pack fills at the whole party's rate |
| `work_party::tests::a_road_shortens_the_walk_and_one_covering_the_run_takes_it_to_zero` | over a real road registry, through `free_pooling_reach_tiles` |
| `work_party::tests::departures_never_exceed_the_hunters_present` | a take wanting more packs than hunters leaves the rest in the load |
| `work_party::tests::a_carcass_heavier_than_one_pack_goes_home_over_several_porters` | the big carcass: nothing wasted |
| `work_party::tests::a_stood_down_party_walks_every_pack_and_the_load_home`, `…::a_party_walking_out_walks_back_what_it_covered` | `walk_home`'s groups: each porter's remaining walk, the load on the whole walk, and a load nobody is at the source to carry left behind |
| `work_party_caravan::a_cancelled_far_hunt_walks_every_pack_home_and_rots_it_by_its_walk` | the cancel lands nothing; the wire's homeward fields; hands rejoin `idleWorkers` only as their group arrives; last home after the whole walk; a 3-turn walk keeps, a 6-turn walk rots every flesh pack into `spoiled` |
| `work_party_caravan::a_herd_back_inside_the_apron_walks_its_caravan_home_once` | a re-entered source stands its caravan down once, clears `party`, publishes none on the row and the walk on the band |
| `work_party_caravan::a_vanished_herd_walks_its_caravan_home_as_the_row_lapses` | the row lapses that turn; its caravan outlives it and lands over the walk, booked `PartyHome`, once |
| `work_party_caravan::the_query_quotes_exactly_the_rate_the_row_publishes` | forecast == actual on the encoded snapshot |
| `work_party_caravan::a_far_kept_herds_caravan_forecast_is_what_its_party_lands_after_keeping` | a far kept herd: query == `netRateHome`, what lands over the horizon is that rate to within one landing, and the unkept price overshoots |
| `work_party_caravan::a_deposit_eight_hexes_out_posts_a_party_that_walks_six_each_way` | a far working posts a party on the wire, and nothing lands while it walks out |
| `work_party_caravan::a_local_working_takes_no_party_and_its_numbers_are_unchanged` | the deposit web's local identity: the take seam's own figure |
| `work_party_caravan::the_query_quotes_exactly_the_rate_an_extract_row_publishes` | forecast == actual on the deposit web, in material units |
| `work_party_caravan::unassigning_a_deposit_caravan_mid_walk_walks_every_pack_home_as_material` | every pack walks home into the store as wood, booked `PartyHome`; nothing on the larder, the food route arm or `homewardFood` |
| `work_party_caravan::a_woodcutting_crew_on_the_deadfall_floor_carries_a_larger_pack_than_bare_hands` | the first porter's pack is the pricing's haul carry over the weight — larger than bare hands |
| `work_party_caravan::a_far_felling_crew_with_the_woodcutting_kit_carries_the_sled_pack` | the kit is claimed whole, so a felling party's pack is the sled's haul over the weight, larger than bare |
| `work_party_caravan::a_local_extract_take_is_capped_by_carry_over_weight` | on a material heavy enough, a bare crew's cut is exactly its carry over the weight, and the sled raises it |
| `work_party_caravan::a_pack_is_the_haul_carry_over_the_materials_weight` | twice the weight, half the units per pack — the material's one number is the whole difference |
| `roaming_skills::walking_beside_a_migrating_herd_teaches_herd_lore_a_hex_at_a_time` and its two negatives (`following_a_loitering_herd_…`, `a_band_that_is_not_following_the_herd_…`) | herd lore: one `learn_rate` per hex stepped beside a `Migrate` herd, nothing for a loitering herd or an unfollowing band |
| `roaming_skills::a_departure_that_sheds_teaches_travois_once`, `a_long_move_that_sheds_nothing_teaches_no_travois`, `knowing_travois_sheds_less_and_lifts_the_published_pack` | travois: credited once per departure in proportion to the share shed, not at all when nothing is shed; a knowing band walks off with `travois_carry_multiplier` times the pack and the wire's `carryPerWorker` echoes it |
| `roaming_skills::camp_kills_on_a_followed_herd_teach_drives_a_turn_at_a_time` and its two negatives (`a_camp_kill_on_a_herd_nobody_follows_…`, `a_band_still_catching_up_to_the_herd_…`) | drives: one `learn_rate` per worked camp-kill turn on a followed herd; not on an unfollowed herd, not beyond `band_work_range` |
| `roaming_skills::the_next_ground_is_published_only_with_herd_lore_and_is_the_next_anchor_in_both_phases`, `…_wraps_the_route`, `a_graze_wandering_herd_…`, `a_herd_in_the_fog_…` | the encoded `nextGroundX/Y`: `-1` without the lesson, the next anchor with it in both phases, wrapping, absent for a graze-wanderer, no row in the fog |
| `roaming_skills::the_roaming_skills_ride_the_roster_as_a_branch_in_the_reach_area` | the three on the encoded roster as branch `roam`, area `reach`, `is_step` false, progress riding `intensificationKnowledge` |
| `fauna::tests::a_drive_scales_the_wild_reach_with_head_count_and_caps` | the engage gain is the identity unknown, scales with head count, caps at `drive_full_head_count`, and reaches `resolve_hunt_engagement` through the party |
