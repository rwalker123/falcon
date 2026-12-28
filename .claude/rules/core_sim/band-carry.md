---
paths:
  - "core_sim/src/carry.rs"
  - "core_sim/src/expedition_config.rs"
  - "core_sim/src/starting_loadout.rs"
  - "core_sim/src/systems/fission.rs"
  - "core_sim/src/bin/server.rs"
  - "core_sim/src/systems/expeditions.rs"
  - "core_sim/src/data/expedition_config.json"
---

# A band's carry — what a band can take when it walks away (#732)

**Carry is a fact about the people.** A band carries `workers × per_worker_carry` load
(`carry::carry_capacity`). Workers carry; children and elders add nothing, so
splitting off elders buys no cargo space.

> ### ⛔ ONE WORKER COUNT FOR A BAND'S CARRY — the actual working-age value, never floored
>
> Carry is continuous, so a standing band's carry is priced on `cohort.working` as it is, through
> one helper. A split prices on `asked` (exactly the workers who cross) and the opening grant on
> `party_workers` (a budget struck once at spawn). **What this closed:** the long move floored
> `working` while the split did not, so one turn of demographic drift (4.0 → 3.99) cut a fresh
> splinter's carry from 32 to 24, its first long move dropped 2 of its 3 baskets, and the band
> starved on a third of its forage (AI bench seed 37, 2 hunger deaths).

## ONE currency, and it is the trade party's

**There is ONE carry model for every reason goods move** — a band's split, a long move, a trade
shipment, and any future carrier. Ray: *"We need one system regardless of what the reason is that the
material is moving"*, so that a cart or a truck benefits every mover through one seam. `carry.rs` is
its one home: `CarryConfig` (the `carry` block of `expedition_config.json`), `per_worker_carry(cfg)`
(the single seam a carrier-side model attaches to), `carry_capacity(workers, cfg)` (the one capacity
function — there is no separate band or shipment cap), and `CarryLoad`, the one load formula. Nobody
re-spells it; a shipment is priced through it with `items: 0`.

```text
load = food + fodder_carry_weight × fodder + item_carry_weight × item units + Σ (material units × that material's weight)
```

**A material weighs what `materials.json` says it weighs** (`weight`, in food units = biomass units, the one
material weight table). `carry::material_load` prices a load from units-by-id and the `MaterialsConfig`;
there is no flat fallback, and an id the roster does not carry **panics** naming the id (boot validates ids and every stored batch comes from the roster, so a miss is a bug). The AI process (`sim_ai`) reads the same weight off the frame's catalog and, on a miss, logs a warning and prices it 0 rather than crash a seat. A proportional cut of the
material tier cuts by load, in whole units. Every mover reads it: a split, a long move, a shipment, a
work party's deposit pack.

A kit weighs the items it expands to (`expand_kits`): `big_game` is a spear and a sled, so 2.
`item_carry_weight` is the lever this arc added. Per-item weights are a strict refinement later,
defaulting to this flat number until someone authors otherwise. **Gear raises a worker's lift only
where the worker holds it** (`carry::worker_lift`, below): a work party's far pack. A band's carry,
a split, a long move, a trade party and a raid are priced at the porter's bare lift, because the
gear is part of the load: on turn one you would need the sled in hand to carry the sled.

## ⛔ IT CAPS THE TRANSFER, NEVER THE STORAGE

Ten people can haul `X` out the door, and nothing stops a band owning more than `X` afterwards.
Without this line the feature becomes an inventory-limit game. So the cap is evaluated only where
goods leave with people:

| where | what the cap bounds |
|---|---|
| the opening band's grant (turn one) | what it may **mint**: an ALLOWANCE (`carry.opening_goods_per_worker × workers`; a turn-one SPLINTER is capped by the same rule for its own workers and holds a fixed share of its parent's larder, like the parent; the opening band's is also capped by its carry **less its larder**) - game start is not a carry (`starting-loadout.md`). Pre-#1074 figures: its carry **less its larder**. The larder is **fixed** — there is nowhere to leave it — so it does not yield to goods: on the shipped 30-person band 17.85 × 7.0 ≈ 125 of carry, ≈ 77.7 of it larder, ≈ 47 for kits and materials — the old system's opening total (17 kit slots + 30 material points) |
| a split | what the splinter walks out with. **Goods first, then food in the room left** — see below. `.claude/rules/core_sim/starting-loadout.md` owns the window arithmetic |
| a long move | what the band keeps. See below |

## A split loads GOODS first, and food fills the room left

The splinter's kits and materials load first, and food fills what is left, up to its full
proportional larder share `F`: food carried = `min(F, C − goods load)`. **Taking fewer tools brings
more food — that is the player's dial, and there is no food row.** The card draws the food as a
segment of its carry bar with the legend *"Food N of M · fewer tools leave room for more"*, in quiet
ink. Every accepted order re-resolves the food and moves only the delta, booked as dowry on the food
ledger.

> **Food-first was tried and REVERSED.** With food loading first and no food dial, a turn-one
> splinter's share of the larder filled ~75% of its packs, it walked out with **0 kits**, and the AI
> bench's hunger deaths rose (seed 3: 3 → 16). The player had no way to trade food for tools, so the
> sim made the choice for them. The pack rose from 6.0 for the same reason — at 6.0 a small
> splinter could carry its food *or* its tools, not both — and settled at **7.0**, then **12.0** from #1074 (see Config files).

**A split's default is ONE proportional rule — kits, then food, then materials**
(`starting_loadout::split_default_outfit`, both arms):

1. **Kits:** the splinter's proportional share of the source's kits,
   `floor(source kits × asked ÷ the source band's WHOLE working hands)`, spread across the rows by
   largest remainder in the source's mix. A parent with a kit for every hand gives a kit for every
   splinter hand (17 kits on 17 hands, split 6 → **6**); a short parent shares the shortage (12 on 17
   → **4**, and it keeps 8); a parent with spares shares those too (20 on 17 → **7**). The
   denominator is **whole** hands: dividing by the fractional working value (17.85) would floor the
   playtest's 6 to 5.
2. **Food:** the splinter's full larder share `F`, or what the carry leaves after the kits.
3. **Materials** fill the room left, in the source's mix, floored and capped by the source.

When the carry cannot hold it all, the cut runs in reverse: materials, then food, kits last. **The
parent keeps what is left** — on BOTH arms. On the take arm the goods physically move; on the grant
arm the splinter mints its share and **exactly those rows are deducted from the parent's standing
allocation** (`rebalance_partitioned_grant`, `MintedRows`), so the pair holds precisely the parent's
outfit (playtest: 5/5/7 split 6 → splinter 2/2/2, parent 3/3/5). The parent is then cut with
`fit_to_carry`'s staging only if it is still over its own goods allowance.

> ⛔ **A grant split that deducted nothing was a duplication**: the parent kept all 17 kits while the
> splinter minted 6 on top — 23 kits from a 17-kit outfit, each band "within its own carry". Pinned on
> the pair by `split_loadout::a_grant_split_conserves_the_parents_outfit_across_the_pair`.

> **Why one rule, not "one kit per worker".** The playtest ask was *"match the number of kits to
> workers"* for a fully kitted parent, and proportional gives exactly that there. A per-worker target
> instead hands the whole shortage to the parent when it is short of kits (a later split of a band
> that has worn tools out) — the bench showed it. The earlier default (scale goods and food together by
> `C ÷ (F + goods)`) left a 6-worker splinter 12 kits and 18 of its 26 food, and re-fitted the parent
> to 14 kits and no materials; both read wrong in play.

**A long move is still food first** (below): a band moving on its own keeps eating.

> ### ⛔ ON THE OUTFITTING CARD, A BAND'S DETACHED PARTIES ARE STILL PART OF THE BAND
>
> `starting_loadout::window_people` = the band plus every `Expedition` whose home band it is: the
> window's carry is `carry_capacity(band working + Σ party working)` and its fixed larder is the
> band's larder plus every party's carried provisions. So detaching or recalling a party leaves the
> card's carry, food and free room unchanged (`long_move_tests::a_detached_party_leaves_the_outfitting_window_unchanged`).
>
> **What it closes** (Ray, playtest): a scout takes one pack of carry AND `workers × distance ×
> provision_draw_per_worker_per_tile` of food, so a long trip FREED room on a turn-one grant card —
> send a scout, mint more kits, recall it — and a short trip pushed the band over.
>
> **The card only.** The band's own carry (`carry::band_carry_capacity`), the band panel and the
> long-move shed count the people PRESENT — a party does not walk with its band.

## A party's kit comes OUT of its band, and goes back

`server::issue_party_kit` — the one seam every detached launch goes through (scout, denial raid,
trade shipment) — **takes** the party's kit from its home band's `BandEquipment` with `take_units`
(freshest first), `ceil(party_workers ÷ workers_per_unit)` of each item the chosen kit uses. A band
short of an item sends what it has; nothing is minted. The launch forecast prices the same issued
counts, so the quote and the party agree. **A trade party takes no kit unless the command names one** (`none` is its default, `expeditions.md` → "A trade party carries no kit"); the ranging default is the scout's.

**The party takes its full issue even from gear the band's staffed rows are using** (Ray, 2026-10-04:
keep it). People leaving take their tools; the home crews feel the shortage on their own rows until
the party returns. The raid quote once priced a *rationed share* (after `BandItemBudget` served the
rows) — that disagreed with the party that actually left, so it quotes the issue now. Do not make the
launch respect the rows' claims without reopening this.

**It comes back** on every fold-back (`fold_party_into_band` takes a `PartyGear`, so a return path
that forgot it would not compile): the party's batches are placed into the receiving ledger with
their wear — the home band on a homecoming or an in-camp cancel, the band it joins on a defection. A
party that dies, or whose home band is gone, loses its gear.

**The turn-one card counts it as the band's**: a grant apply rebuilds the ledger from empty, so
`mint_loadout` mints `allocation − party_held_items` per item — otherwise a revision after a scout
left would re-mint the scout's kit.

> **What this replaced.** `outfitted_party_equipment` stocked a party from `start_stock_units`,
> which is **0** at the shipped `start_stock_fraction 0.0` — so in shipped play every party left
> bare-handed, and only stocked fixtures saw a (free, unworn) kit. Parties now carry real gear, and
> their band is short of it while they are out.

> ### ⛔ A STATIONARY BAND IS NEVER WARNED THAT IT IS OVER ITS CARRY
>
> A band can end up holding more than it could carry without anybody ordering it: a splinter's
> revision hands food back to its turn-one parent (whose larder is fixed and counts), a scout party
> leaves and takes a pack of carry with it, the working value drifts. **Nothing re-fits or refuses
> that** (Ray, 2026-10-04: *"leave it"*), and — Ray, the same day — **"if a band isn't moving, it
> should never give the warning it is over its carry limit."** The cap limits what walks away, not
> what a band owns, so the ONE place over-carry is stated is the long-move targeting warning (the
> published `longMoveLeaves*`). The outfit card prints `0 / C carry left` in normal ink, the turn orb
> has no over-carry item, and the band panel has no Carry row at all.
>
> **`OverCarry` bounds what is ADDED.** It refuses an order only if its goods load is above the
> allowance **and** above what the band already holds, so a band over its carry can still step its
> way back down one removal at a time — refusing every order that leaves it over would trap it.
> Silently trimming a band's gear, or refusing one band's order over another's choices, stays out.

## A long move leaves behind what the band cannot carry

`handle_move_band` only places the order (`BandTravel`, `departed: false`); the shed is applied at
**departure** — the order's first step in `systems::advance_band_movement`, when the turn advances —
for a resident band (never an `Expedition`, whose packs have their own rules):

- **Within `carry::move_ferry_reach_tiles` the band keeps everything.** It can ferry its goods
  across in trips. The base is `supply_network_config.json` `reach_tiles` (3), the radius within
  which same-faction bands already pool for free, so it needs no lever of its own.
- **Past it, the band sheds down to its carry as it departs**, measured from the tile it stands on
  then to that order's target. What it drops goes **first into the stores of its own in reach of the
  tile it leaves** (`goods_cache::plan_cache`: food by keeping class into a pit or granary, gear and
  materials into a storehouse, shortest open life first, a good that never wears last) and only what
  no store has room for is **lost**. An order cancelled or replaced before the turn advances sheds
  nothing; a replacement is measured afresh (every new `BandTravel` starts undeparted). The pending
  flag rides the order (`BandRecord::travel`), so a save between the order and the turn keeps the
  shed pending. Goods put away are real contents of the store and return to the band that owns it
  when it is back in reach and not travelling (`goods_cache::return_cached_*`, crossings
  `into_store` / `from_store`, wire causes 13 / 14). What is really lost teaches `storage` once, in
  the turn it is lost: the food at 1 and the goods by carry weight times
  `knowledge.storage_lesson_goods_weight`.
- **Food first, then tools before materials.** If the food tier alone overfills the packs, food and
  hay scale down to fit and every item and material is left. Otherwise, in the room left: if the
  items alone fit, every item is kept and the materials are cut (proportional, floored); if not, the
  materials are dropped and the items scale down, floored to whole units. It is `fit_to_carry`'s
  staging — **one rule for every fit that has to cut: tools feed a band, materials can be gathered
  again.** The units left behind are the **most worn** (`BandEquipment::shed_units`), so the band
  carries its best gear. Bench tools weigh like anything else.
- **An overage smaller than one whole unit comes off the food.** A band at exactly full carry can
  drift a hair over it (a fresh splinter at 4.0 workers reads 3.99 a turn later: 27.93 of carry
  against a 28 load), and dropping a whole tool for 0.07 is a punishment for rounding, not a choice.
  So a sub-unit overage is taken from the continuous food tier and every item and material stays; a
  real overage keeps the order above, whole units apportioned by largest remainder.
- **A long move never closes an outfitting window.** Ordering one on turn one leaves the band's
  window open for the rest of that turn — it has not left yet, and its card may still change what it
  takes. Every window shuts on the first turn advance (`starting_loadout::close_opening_window`,
  registered before `TurnStage::Influence`), and the departure shed runs in `TurnStage::Population`,
  so by the time a band sheds its window is already gone and a grant cannot re-mint what was left
  behind. `server::long_move_tests::a_turn_one_split_band_on_a_long_move_keeps_its_window_until_it_departs`
  pins it off the encoded frame, with a probe system ordered after the close and before the movement
  (a reversed order would be a schedule cycle); `::a_cancelled_long_move_sheds_nothing` and
  `::a_short_move_keeps_everything` pin the two no-shed cases. *(The window used to be shut the
  moment the order was accepted — the outfit tab vanished from a band that had not moved.)*
- **Distance is measured per order.** A band that crosses the map in reach-sized hops keeps
  everything. That reads as ferrying in relays and is accepted, not an exploit to close.

> ### ⛔ `move_ferry_reach_tiles` IS A FUNCTION SEAM — NOBODY READS `reach_tiles` FOR IT
>
> `routes::road_keeping_range`'s discipline: the config holds a base, every caller (the move and the
> published forecast) asks the function, so a reach that later grows with roads, pack animals or a
> cart is one body changing and no call site moving.

**One function plans the shed** (`carry::plan_long_move_shed`). The departure applies its plan and
the snapshot publishes the same plan as the band's long-move forecast
(`PopulationCohortState.longMoveLeavesFood` / `longMoveLeavesItems` / `longMoveLeavesMaterials`).
So the warning the client shows before a move and what the move then drops cannot disagree, and the
client mirrors none of the rule.

**The food put away is a ledger term too**, `foodIntoStore`; the forecast `longMoveStores*` (food,
whole items, materials) is the same pure plan the departure applies, and `longMoveLeaves*` /
`foodLeftBehind` mean only what is lost.

**The dropped food is a ledger term**, `foodLeftBehind` (`campaign.md` → the food identity), with a
`status=left_behind` feed line naming what was dropped. Dropped hay is simply gone, because the fodder
ledger has no spoil term.

## On the wire

`PopulationCohortState`: `carryPerWorker` /
`carryFodderWeight` (the pack echo, renamed from `expeditionTrade*`),
`moveFerryReachTiles` (echoed per cohort, the `bandMoveTilesPerTurn` idiom), the three
`longMoveLeaves*` fields (all 0 when the band fits) and `foodLeftBehind`. The outfitting window's
own cap and the weights a client prices an order with are in `starting-loadout.md` → On the wire.
**The cohort publishes no carry capacity and no held load**: the band panel's Carry row is gone, and
the long-move forecast above (with the ferry reach) is the only carry statement a band row makes. The
sim still computes both (`band_carry_capacity`, `held_load`) for the shed and the window.

## Travois lifts what a worker holds, never bare hands (#799, Ray 2026-12-18)

`carry.travois_carry_multiplier` (**1.5**, validated finite and `>= 1.0`) multiplies the lift of every
carrier row marked `travois_lifts` for a faction that has learned `travois` (`roaming_skills.rs`; still
taught by what a long move sheds, see `work-party.md` -> "The roaming skills"). **Knowledge lifts items:
the `sled` and `baskets` rows are `travois_lifts: true`, the `porter` (an empty-handed worker, 12) is
`false`.** So a band move, a split, a trade party, a raid and a bare far trip carry 12 with or without
travois, and a held sled lifts its graded value x 1.5 (plain 60) and a held basket 40 x 1.5 (60). It reaches the
seam by **`CarryConfig::for_faction(travois_known)`** - a copy of the config whose lifted rows carry
`lift_scale` (and, for a row with a `lift_per_worker`, the lifted number) - rather than a flag threaded
through `per_worker_carry` / `carry_capacity` / `worker_lift`: the seam reads whatever config it is handed,
so every reader handed the faction's copy agrees. Callers that know whose back is under the load hand it
over: `advance_band_movement`, the split (`systems/fission.rs`), the outfitting window
(`starting_loadout::faction_carry`), the trade-shipment launch cap in `bin/server.rs`, the work-party
pricing, and the snapshot (`viewer_carry` in `capture.rs`: the long-move forecast, the shipment cap, the
window cap and the `carryPerWorker` echo - a foreign band's row is redacted before any of it). The
`carryPerWorker` echo and every band-level capacity are the porter's 12 whatever the people knows. A caller
with no faction in hand (a unit fixture) reads the bare config.

A work party's far hunt, gather and deposit pack is the **worker's carrier lift** (`carry::worker_lift`): the
best carrier row whose `needs_item` the worker holds intact, else the porter. An item row carries NO number
of its own: its lift is the held unit's own `lift_stat` (`hunt_carry` for the sled, graded: **40** plain,
poor 30 .. excellent 46; `forage_hold` for the basket, **40**, ungraded). **A person lifts 12, a worker
holding a sled lifts the sled's number, and a worker holding a basket lifts the basket's** - never 12 plus
it. The picking rate (`forage_carry`) is a separate stat and unchanged.

`carry::shed_share(stores, equipment, plan, carry, materials)` is the practice quantum: the plan's shed load over
the load held, both through `CarryLoad::load`. It is struck before the shed is applied and against the
faction's own pack, which is the porter's 12 for every people (travois no longer lifts it), so travois does not change the share a move sheds; it is still learned from that share.

## Config files

| File | Key | Purpose |
|---|---|---|
| `src/data/expedition_config.json` | `carry.carriers` (three rows: `porter` — `lift_per_worker` **12.0**, `travois_lifts` `false`, no `needs_item`; `sled` — NO `lift_per_worker` (its lift is the sled's graded `hunt_carry`, 40 plain), `travois_lifts` `true`, `needs_item` `"sled"`, `lift_stat` `hunt_carry`; `baskets` — no `lift_per_worker`, `travois_lifts` `true`, `needs_item` `"baskets"`, `lift_stat` `forage_hold`; all `mode` `foot`, `eats` `food`) | The carrier table. Ids unique, exactly one `porter`, the porter's lift positive and finite (`validate_carriers`). `needs_item` and `lift_stat` are absent on the porter and present on every other row, which carries no `lift_per_worker`, and are checked at boot against the equipment roster (the item must exist and declare the `lift_stat`) (`CarryConfig::validate_against_equipment`). `carry::per_worker_carry(cfg)` is the porter's lift (band capacity, splits, shipments, raids); `carry::worker_lift` resolves a worker's row; a later carrier (cart, pack animal) is one more row; `CarryConfig::for_faction` lifts every `travois_lifts` row by `travois_carry_multiplier` (the sled and basket, not the porter). One worker's pack, in food units — THE pack for every carrier (was `trade.per_worker_carry` 6.0). History: 6.0 left a splinter its food *or* its tools; 8.0 gave the opening band ≈ 65 of goods room against the old ≈ 47, and with one currency all of it could become kits (playtest: 17 spare baskets on 17 workers); 7.0 put the opening room back at the old total; **12.0 since #1074** (the bare haul every hunt yield was balanced against; bands, splits, trade parties and raids carry more, while the turn-one outfit room stays about 47 by `carry.opening_goods_per_worker`) |
| | `carry.opening_goods_per_worker` (**2.6**, finite and `>= 0`) | What a band may START with in goods load, per worker: a Grant window mints at most this x its workers (and never above carry less the fixed larder). 2.6 x ~17.8 = ~46, the opening room the game was balanced on. Not a carry: takes ignore it. PLAYTEST DIAL |
| | `carry.item_carry_weight` (**1.0**) | Load of one item unit relative to one food unit |
| | `carry.fodder_carry_weight` (0.5) | Load of a unit of hay. A material's load is its `materials.json` `weight` (bone 1.5, cordage 0.3, fibre 0.4, grape 1.0, hide 1.0, hurdles 10.1, leather 0.8, stone 3.0, tea 0.3, timber 2.0, tobacco 0.3, wood 2.4) |
| | `carry.travois_carry_multiplier` (**1.5**) | The multiplier on every `travois_lifts` carrier row for a faction that knows `travois`; finite and `>= 1.0`. Playtest dial |
| `src/data/supply_network_config.json` | `reach_tiles` (3) | The base of `move_ferry_reach_tiles` |
