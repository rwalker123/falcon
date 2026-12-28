---
paths:
  - "core_sim/src/{equipment_config,creatures_config}.rs"
  - "core_sim/src/visibility_systems.rs"
  - "clients/godot_thin_client/src/scripts/ui/hud/KitRoster.gd"
  - "core_sim/src/data/{equipment,creatures}.json"
  - "integration_tests/tests/equipment_toe.rs"
  - "core_sim/tests/kit_selection.rs"
  - "core_sim/tests/pool_toe.rs"
  - "core_sim/tests/builders_toe_head.rs"
  - "core_sim/src/take_claims.rs"
  - "core_sim/tests/take_kit_claims.rs"
---

# TOE — the band's consumable equipment

**A TOE is the equipment set that lifts a ROLE from its *unequipped* to its *equipped* tier.**
Authoritative design: `docs/plan_early_game_labor.md` → "Equipment / TOE" (slice 5 of that arc);
`docs/plan_hunt_through_combat.md` §4.8 says why a *minimal* subset had to land before the hunt
resolves through combat — a bare-handed hunter's `attack` is `1`, below every megafauna's `defense`,
so without a spear the fight's roll `attack / (attack + defense)` lands rarely on megafauna and the crowd cap keeps a bare crowd off it.

## Two nouns, and they are not the same

An **ITEM** is a piece of equipment. It owns what it does (its `effects`), how long it lasts
(`starting_durability`) and **every quantum that wears it** — `wear` is a **list**, because one item
may do more than one job (see "An item may wear on SEVERAL quanta"). A **KIT** is a roster entry that
*lists* the items a party is sent out with.

The items used to be named `hunting_kit` / `sled_kit` / `basket_kit` while the kits were
`big_game` / `gathering` / `none` — one word for two concepts, which made a kit look like a leaf and
cost a whole design conversation to unpick. **"Kit" now means only the roster entry.**

| item | declares | its use quantum |
|---|---|---|
| **`spears`** | `attack` **20** (equipped) | per **landed blow** |
| **`sled`** — travois, drag harness | **`hunt_carry`** on the `plain` tier (**40**), graded by the recipe (poor 30 / fair 34 / good 40 / excellent 46): a worker holding an intact sled lifts that number, named by the `sled` **carrier row** (`expedition_config.json` `carry.carriers`, `needs_item: "sled"`); the sledless **12** is the `porter` row. **A PEN IS COLLECTED ON THIS SAME LIFT** — see "Carry is carry"; its tier declares only the `deposit_take` effects | per **biomass hauled home from a hunt**, **and** per **biomass BUTCHERED off a pen** — the one item on two quanta |
| **`baskets`** | `forage_carry` **8** and `forage_hold` **40** (both equipped, on its **tier**; `forage_hold` is the `baskets` carrier row's lift, and a gatherer with no basket walks home with the porter's **12**) | per **biomass gathered** |
| **`traps`** — the passive device (snares, nets, weirs) | `attack` **20** bounded to `max_body_mass` **1.0**, `dispersion` **0**, `exposure` **0** | per **landed blow** |
| **`crook`** — a long bone staff, plus the halters and butchering stone a keeper works a beast with | `build_work` **+0.5 per worker per turn** on branch **`animal`** (equipped, on its **tier**), and `upkeep_work` beside it | per **unit of build progress accrued**, **and** per **unit of keeping work supplied** |
| **`hoes`** — a bone blade hafted with fibre | `build_work` **+0.5 per worker per turn** on branch **`plant`** (equipped, on its **tier**) | per **unit of build progress accrued**, and nothing else — the first item whose **headline** quantum is the build |
| **`wayfinding`** — tallies, marked staves, a fire-drill | **TWO** sight stats, both unequipped: `scout_vantage_range` **1** (the posted vantage's bare reach; the equipped `2` is `labor_config`'s) and `expedition_sight_range` **6** (a detached party's; the equipped `9` is `expedition_config`'s `observe_sight_range`) — see "Two sight stats, one item" | per **tile revealed for the FIRST time**, from a posted vantage **or** from a ranging party's march |
| **`clubs`** | `attack` **6** (equipped) | per **landed blow** |
| **`tanning_frame`** — a BENCH TOOL, bounds the `tanning` craft (hide, leather) | `craft_speed` **2.0**, `craft_quality_ceiling` **0.90**, `craft_material_efficiency` **0.80**, all equipped | per **item completed at the bench** |
| **`loom`** — bounds `weaving` (fibre, cordage) | `craft_speed` **2.0**, ceiling **0.95**, efficiency **0.85** | likewise |
| **`bone_awl`** — bounds `bone_working` | `craft_speed` **1.6**, ceiling **0.85**, efficiency **0.70** | likewise |
| **`carpenters_bench`** — bounds `woodworking` (wood, timber); knapped, never made of wood | `craft_speed` **1.8**, ceiling **0.88**, efficiency **0.90** | likewise |
| **`billet`** — an antler billet; bounds `knapping` (stone) | `craft_speed` **1.8**, ceiling **0.88**, efficiency **0.95** — the *highest* of the tools bar the bench, because stone is the least scarce thing a bench works | likewise |
| **`axe`** — knapped, `flint` tier only | `deposit_take` **+1.0** per equipped worker on `forestry:felling` and `forestry:coppice`, and `build_work` **+0.5** on `forestry` — see "The take axis" | per **deposit unit cut by its holders**, **and** `build_progress` / `upkeep_work` at the hoes' 0.16 |
| **`wedges`** — quarrying wedges, `flint` only | `deposit_take` **+1.0** per equipped worker on `extraction:quarry` | per **deposit unit cut by its holders** |

The **`sled`** also declares `deposit_take` on its `plain` tier — **+0.3** on `forestry:deadfall` and
**+0.4** on `extraction:gathering` — and wears `deposit_taken` **1.0** per unit its holders cut,
appended after its two biomass quanta so its gauge still leads with `biomass_hauled`.

Shipped kits: **`sledding`** (`sled`), **`woodcutting`** (`sled` + `axe`) and **`stonework`** (`sled` + `wedges`), the three `extract` kits, **`big_game`** (`spears` + `sled`), **`trapping`** (`traps` + `sled`),
**`gathering`** (`baskets`), **`hurdling`** (`crook`), **`tillage`** (`hoes`),
**`wayfinding`** (`wayfinding`), **`warrior`** (`clubs`),
**`ranging`** (`spears` + `sled` + `baskets` + `wayfinding`), **`none`** (nothing).

> ### ⛔ THE `husbandry` KIT IS GONE; THE `husbandry` JOB IS LOAD-BEARING AND STAYS
>
> The kit was a **weaponless hunt bundle** — a sled and nothing else — for a rung that resolved no
> fight, and §4.9 item 12b deleted it on the grounds that a pen had started resolving the ordinary
> fight. **A pen slaughters again**, so that grounds no longer holds; what keeps the kit retired is the
> reason below, which never depended on it — `big_game` is a strict superset, so the bundle was
> *dominated* rather than merely mis-tuned.
>
> **Nothing moved when it went.** `big_game` is a strict superset — spears *plus* the same sled — so
> `kit_supplying(Hunt, HuntCarry)` still answers `big_game` (it was already the earliest hunt kit in
> file order carrying a sled), a penned herd's derived `defaultKitId` is unchanged, and the sledless
> tier is `none`, which is where a bare-handed keeper always stood. **The animal web's two hunt kits
> are `big_game` and `trapping`** — a decisive pair, rather than a real kit and a dominated one.
>
> **The JOB survives and deleting it would break the animal web silently**: `KitJob::Husbandry` is
> the keeping job `keeping_kit_for_branch` maps the `animal` branch to, the `hurdling` kit lists
> it, and `default_kits.husbandry` is `none`. It is vocabulary only: the `husbandry` LABOR row retired
> with `docs/plan_site_crews.md`, and a herd is kept by its own hunt row.

> ### ⛔ `hurdles` LEFT THE ROSTER — THEY ARE A MATERIAL NOW
>
> **The test is whether the thing comes home with you** (`docs/plan_standing_upkeep.md` §2.7). A hoe
> goes to the next field, so it is kit: it wears with use and its absence makes the work *dearer*,
> never impossible. A fence **stays in the ground**, so it is material: it is spent, and no number of
> hands replaces it. So `hurdles` are a `materials.json` row the `animal:pen` rung eats on **both** its
> build pile and its upkeep rate, and the item is gone.
>
> **What replaced it on the roster is the `crook`**, which takes over every dial the item carried —
> wear `0.16` on both quanta, `build_work 0.5` on the `animal` branch, `starting_durability 100` —
> **unchanged**, so the reclassification is pacing-neutral on gear: an animal build is geared exactly
> as it was, and a keeper wears exactly what a keeper wore. `hurdling` uses it; the retired
> `husbandry` kit was **sled-only**.
>
> **AND `pen_carry` MOVED TO THE SLED, BOTH SIDES OF IT** — the sled already owned the *equipped* side
> through a `shares_equipped_rate_with` link, so this put one stat's two sides on one item, and the
> `biomass_collected` quantum went with it (**appended**, so the sled's headline stays
> `biomass_hauled` and its gauge reads exactly what it read).
>
> ⛔ **THAT WAS THE MOVE THAT KILLED THE STAT.** *"A band that corrals a herd and leaves the
> assignment on `big_game` collects at 12 rather than 40"* — the mistake this roster was built to
> punish — stopped being a mistake the moment both sides sat on the sled: every kit carrying one
> collected a pen at the equipped rate, so `big_game` and `trapping` read alike there and the only
> thing `pen_carry` still separated was the *sledless* crew — which `hunt_carry` separates too, at the
> same two numbers. Two names for one number, and the deletion is recorded under **"Carry is carry"**
> below. `EquipmentConfig::kit_supplying(Hunt, HuntCarry)` — which a corralled herd's `defaultKitId`
> resolves through — answers **`big_game`**, the earliest hunt kit in file order carrying a sled.
> That left the `husbandry` kit strictly dominated by `big_game`, and §4.9 item 12b deleted it rather
> than finding it something of its own (see above).
>
> **The crook's gauge reads in the BUILD's unit**, because `build_progress` is written first: *"≈12
> gardens' worth"*, the same reading the hoes get. That is a changed reading for a **new** item and
> not for an existing one — the retired `hurdles` led with `biomass_collected` and read *"≈2500
> biomass butchered"*, and the crook does no butchering at all. **No shipped item's life meter changed
> units.**

> **THE TWO BUILDERS KITS CARRY NO CARRY GEAR.** Nothing is hauled during a build and the sled does
> not even wear on `build_progress`, so it was inert baggage on the builders' bundle; `hurdling` and
> `tillage` are one tool each. (The retired `husbandry` kit gave up `builders` first, because one
> build-capable kit had to serve both ladders and that is how an animal-handling bundle came to be
> offered for a Cultivate.) See "THE BUILDERS' KIT IS DERIVED PER QUEUE ENTRY" below.

> **The five tools are in NO kit, and `validate` enforces that.** A tool serves the *bench*, not a
> party: no take path reads a craft stat and no take site charges `item_crafted`, so a kit naming one
> would carry it onto the range to grant nothing and never wear. Its live predicate is **ownership +
> condition** rather than a kit mask — `EquipmentConfig::live_bench_tool`, which is also the only
> reader of `BandEquipment::owns`. See `crafting.md` → "A BENCH TOOL's ownership is a real question".

## The two band-wide roles have a kit axis now, and that was the shape change

`KitJob` was `hunt` / `forage`; `LaborTarget::kit_job` answered **`None`** for Scout and Warrior, so
`LaborAssignment.kitId` published `""` on those rows and neither role had a tier to step down from.
The stated reason — *they consume no component* — was a fact about **this file**, not about the sim:
scouts have posted forward-observer vantages in `calculate_visibility` and warriors have been the
band's defending contingent in `advance_predator_raids` for some time. It stopped being true the
moment the roster carried gear for them.

So `KitJob` has four members, `kit_job()` is infallible, `LaborAssignment::kit_choice` is infallible,
`default_kits` names four kits, and `assign_labor … scout 3 kit none` is a real selection rather than
a token ignored the way `species` and `floor` are on those rows. **`no_kit()` survives** — it is still
what a crew resolves to when nothing is named at a site with no assignment to read.

### Each new kit's USE QUANTUM, which is the one genuinely new decision per kit

`WearQuantum` gained `biomass_collected` and `tile_revealed` (and, briefly, `fight` — retired into
`strike`, below). Still no `turn` variant — that is `docs/plan_denial_raid.md` §1.2 enforced by the
type — and no JOB's gear is charged on another job's use, pinned by
`each_kit_wears_on_a_use_quantum_of_its_own_job`. **Two weapons DO share `strike`**, and the kit mask
is what keeps a hunt from blunting the camp's clubs; that test asserts it directly.

- **`tile_revealed` means FIRST-EVER revealed, and it has TWO charge sites.** A parked band re-sees
  the same ring every turn and its own centre reveals new ground whenever it walks, so charging per
  tile *seen* — or, for a resident band, for any reveal rather than a **posted vantage's** — would be
  a turn clock in a per-use costume. The second site is a **detached party's march**
  (`expeditions.md` → "A party's reach is its KIT's"), which is the same statement one observer over:
  it is charged at observe time, and only for tiles neither already in its own buffer nor already on
  its faction map. `FactionVisibilityMap::mark_active` returns whether it lifted an `Unexplored` tile, because
  that is a **transition**: by the time a caller could look, the tile reads `Active` either way. The
  `sources` vec carries the band a vantage belongs to as a fifth field, `None` on every other kind.
  Pinned from both ends — `wear_is_charged_for_work_not_for_turns_elapsed` asserts the gear really
  runs down, `only_a_staffed_scout_wears_the_wayfinding_kit` asserts a band with nobody on Scout
  spends none of it over the same span while revealing fog throughout.
- ~~**`fight` is one ENGAGEMENT, not one casualty inflicted.**~~ **Retired into `strike`** — see
  "Wear follows the work actually done". Its reasoning survives one level down: pricing gear on the
  *casualties* it caused would charge the band that is losing the least, and a blow is not a casualty
  either. What it got wrong is the other end — one engagement charged the **whole warrior line** for
  a raid most of it may never have swung in, which is the same pretence `kill` made on the hunt.
- **`build_progress` is the handling gear's SECOND quantum** — see "An item may wear on several
  quanta" and "The build axis" below.
- **`biomass_collected` is the pen's, and a pen charges it and `biomass_hauled` over DIFFERENT
  numbers.** The sled is charged for what it **hauled** — what a *posted* pen's
  packs seat (`take.carried`), and nothing for a camp slaughter, which hauls nothing
  (`systems::labor::biomass_hauled`); the handling gear is charged for what it **butchered**
  (`take.killed_biomass()`). Hurdles, halters, a butchering stone and vessels are worked on the whole
  beast brought out of the pen and killed, not on the fraction a pack seats — and the gap is
  reachable: a Wild Aurochs (`body_mass 120`, pennable, one required keeper) at the equipped carry
  of 40 is killed whole (120) against 40 seated, so a single basis would under-charge the gear
  threefold on the animal it did the most work on.

  **Two quanta rather than one is a SECOND, independent reason** and is worth keeping distinct from
  the basis question: it is what lets a band that only keeps pens leave a sled it never took onto the
  range untouched, and what lets either life be retuned without moving the other. The first cut
  charged both over `take.carried` on the strength of that reason alone — which is exactly how a
  physical claim goes unexamined behind a correct-but-different one.

### Carriers and the hold — what a far party's porter walks home

**There is no `pack_lift` stat** (retired in #1074); `hunt_carry` stays, and stays graded (poor 30 / fair 34 /
good 40 / excellent 46 on `sled` and `sled_framed`). What a worker lifts is a **carrier row**
(`expedition_config.json` `carry.carriers`, `band-carry.md`): the `porter` (**12.0**, a person's back) or the
`sled` row, which carries no number of its own - its lift is the held sled's `hunt_carry` at the batch's grade
(`needs_item: "sled"`). A worker with a sled lifts that whole figure, never 12 plus it. `carry::worker_lift(carry, equipment, kit, wear)` is the one
function: the best row whose item the worker holds **intact** (the same coverage and wear machinery as any kit item),
else the porter. `EquipmentConfig::hunt_per_worker_biomass_capacity(carry, kit, wear)` is that lift
coverage-weighted. It is both a hunter's haul rate and the far pack, on the hunt and the deposit webs.

**The gather pack is a carrier row too** (`baskets`, `needs_item: "baskets"`, `lift_stat: forage_hold`): a worker
holding an intact basket lifts its `forage_hold` (**40**, ungraded), a gatherer with none walks home with the
porter's **12** (`labor_config` `forage.hold_per_worker_biomass_capacity` was deleted). `worker_lift` is the same
function for the hunt, deposit and gather packs. The picking rate (`forage_carry`, **8** equipped, **1.6** bare) is a
separate stat that fills the pack: a faster hand fills it sooner without making it bigger. **Knowing travois lifts
the held sled and basket x1.5 and never the porter** (`band-carry.md`).

### Carry is carry — a pen and a range are collected on ONE rate

**There is exactly one carry stat per food web, and `EquipmentStat::PenCarry` was deleted to make
that true** (issue #543). The rule the issue states:

> *No source may participate in deciding carry capacity, at any rung, on either food web. What one
> worker can carry is a fact about the people and their gear, asked once, answered from the band's
> kit, and completely blind to what it is standing on.*

So `advance_labor_allocation`'s Hunt arm resolves `hunt_per_worker_biomass` **once**, and a corralled
herd and a wild one read the same local. The `is_corralled()` fork that used to choose between two
rates is gone from the sim arm and from the assign-time seed (`seed_source_yield`) alike — the seed
and the resolved row must stay exactly-equal or `yield-forecast.md`'s forecast-equals-actual
invariant is broken on the one surface a player commits from.

> #### ⛔ THE SPLIT WAS REAL ONCE, AND THE DEAD CLAIM IS QUOTED HERE SO IT IS NOT RE-DERIVED
>
> This section used to read **"A pen is collected on `pen_carry`, and bringing a sled to it costs
> you"**, and argued: *"`PenCarry` is a separate stat from `HuntCarry`, and that is the physical claim
> 'one item, one job' already makes twice. A sled drags a carcass in off the range; a pen stands at the
> camp, and what bounds a slaughter there is handling gear… a band that corrals a herd and leaves the
> assignment on `big_game` is working its pen with a drag harness and no handling gear, and collects at
> 12 rather than 40."*
>
> **It was true while `hurdles` were an ITEM.** The stat's *unequipped* side lived on them, so the
> two kits genuinely priced a pen differently — a real distinction between two tools. `hurdles` became
> a **MATERIAL** (`docs/plan_standing_upkeep.md` §4.9 item 12, see "`hurdles` LEFT THE ROSTER"), the
> item was deleted, and **both** sides of the pair landed on the **sled**, which already owned the
> equipped side. **The discriminating item was gone; only the two names survived it.**
>
> **What the deletion actually moved: nothing.** For every shipped kit the two stats already answered
> the same number — a crew with a sled read `40` on both (`pen_carry`'s `Unequipped` arm resolved the
> equipped side off `hunt_carry`'s tier), a crew without one read `12` on both (the sled's item-level
> `Unequipped(12)` against `labor_config.hunt.per_worker_biomass_capacity`, which is the same `12`; that key is gone since #1074, the bare hand being the porter's lift `carry::per_worker_carry`) —
> and both call sites passed the same `baseline_haul_rate`.
>
> ⛔ **ONE THING DID MOVE, AND IT IS AN IMPROVEMENT RATHER THAN A RETUNE.** `pen_carry` had no
> **grade** declaration, so its equipped side resolved through `equipped_reference` to the item
> table's *default tier* — a flat `40` whatever a crafted sled was actually made at. `hunt_carry` is
> graded (`recipes.json`: poor 30 / fair 34 / good 40 / excellent 46). So a band working a pen with a
> **poor** sled now collects `30` where it collected `40`, and with an **excellent** one `46`. A
> beautifully-made sled used to buy nothing at a pen, which is the very fault #543 names; it does now.
> A spawn stocks ungraded batches, so **turn-one behaviour is unchanged** and only crafted gear moves.
>
> Pinned end-to-end by `equipment_toe::a_pen_is_not_carry_bound_while_a_posted_hunt_still_is`, which
> runs the turn on four worlds ({penned, wild} × {sledded, sledless}). ⛔ **It used to assert that the
> two sledless arms collect the SAME amount, and that consequence is SUPERSEDED**: `pen_is_a_larder`
> removed carry as a *bound* on a pen, so the pen arms are blind to the sled and waste nothing while
> the posted range arms are not blind to it (their packs bound the kill and their porters' loads
> are the haul); a camp kill is blind to it too. **What #543 actually said survives and is still asserted there**: the
> published per-worker rate is the band's one number on both grounds — no source participates in
> deciding carry capacity, a pen simply does not *apply* it.

**A pen's `is_corralled()` predicate did not go away, and the two surviving readers are about
something else.** Neither picks a rate:

- **`fauna::hunt_crew_take_curve`** uses it to decide *whether the curve carries a carry bound at
  all* — **and it asks `herd_collection` beside it**, because `husbandry.pen_is_a_larder` retires the
  bound at a pen outright. The curve is a **staffing plan, not this turn's need** — a posted party's pack is what bounds
  a kill (the kill-stop), a camp kill has no carry cap, and the curve keeps its carriers because a herd
  near camp today may be beyond reach tomorrow; a pen has no haul ceiling at all. It is a statement
  about **where** the bound is applied, and the rate inside it is the band's `hunt_carry`.
  **A bare `is_corralled()` here was a divergence** and shipped one: the flag is one infinity at
  `herd_collection` and this curve was composing its own carry instead, so a penned row published a
  `huntUsefulWorkers` plateaued on a ceiling the take does not apply — the Work board's `+` gate
  offered keepers against the sled, at a rung where the sled binds nothing, and the number moved with
  the band's kit on a take that reads none.
- **`fauna::herd_default_hunt_kit`** uses it to pick the kit the compose sheet **opens on**. A pen has
  no fight stage, so the range scorer hands back a winner whose contribution at a pen is nil; the
  structural answer is `kit_supplying(Hunt, HuntCarry)`. It is a **suggestion the player overrides**,
  not the sim deciding carry — whichever kit they send is resolved through the one band-wide rate.

### The take axis — `deposit_take`, the build axis's twin on a deposit (#663)

**`EquipmentStat::DepositTake` is the extra deposit units ONE EQUIPPED WORKER takes per turn**,
**added** to the rung's bare `yield_per_worker_turn` (`extraction::deposit_take`'s `gear_take`) —
`build_work`'s shape exactly: additive, per equipped worker, neutral **`0.0`**
(`extraction::NO_DEPOSIT_GEAR`), resolved as the max of the live items' declarations, and summed over
the crew through the row's own coverage (`EquipmentConfig::deposit_gear`). **It is not a
`rate_tier` absolute like `forage_carry`**: the bare rate is interpolated per rung (felling 2.0,
coppice 2.5, quarry 2.2), and a replacement would erase that climb.

- **Rung-scoped like `build_work`** — `EquipmentStat::is_rung_scoped` names the pair, `validate`
  **requires** a `branch` on both (an unqualified take tool would let an axe cut stone) and allows a
  `rung`, and both filter on `EquipmentEffect::serves_build`. `LiveItem::scoped_entries` is the
  layer sweep both read, so the axe may declare felling **and** coppice in one tier.
- **The floor rungs stay bare-WORKABLE** (`docs/plan_extraction.md` §4d): their one tool is the
  **sled**, which costs hide and fibre and no wood, so it is an addition above a rate the bare hand
  already has and never a prerequisite for the wood the rest of the chain needs.
- **Three take kits, each claimed whole like every job's** — `sledding` (sled), `woodcutting` (sled
  + axe) and `stonework` (sled + wedges). **`sledding` is the floors' kit**: deadfall is picked up
  and loose stone is gathered, so nobody on a floor rung cuts and an axe or wedges would only ride
  along. **The kit is stored on the row** at assignment and a working climbs, so a row keeps the kit
  it was sent with — a crew sent on `sledding` to a deadfall working is still on `sledding` after
  it is raised to felling, and the player re-sends the row to hand it axes. **The row claims every
  item its kit uses, on every rung** (an extract row's kit is claimed whole; a hunt row's is whole only past
  the apron - a camp-kill hunt claims just the kill-bearing items, `work-party.md` -> "A camp-kill hunt row
  is held to the kit items that bind a kill"), through
  the one claim / coverage / budget path a hunt row's kit goes through — `LaborAllocation::item_budget`
  counts its sleds and its axes against the band's stock, and `kitWorkersHolding` is the whole-kit
  count (the scarcer item). **Which tool lifts the cut is effect resolution**: the sled's
  `deposit_take` names the floors and the axe's / wedges' name the rungs above, so each applies on
  the rungs it names, and the sled's `hunt_carry` caps the cut and is a far party's pack on every
  rung (`extraction.md` → "THE CUT IS CAPPED BY WHAT THE CREW CAN CARRY").
- **The turn reads a take's tool effects at the rung the working held before this turn's build** —
  a working raised mid-walk (`deadfall` → `felling`, `gathering` → `quarry`) is cut at its old rung's
  effects that once, and its new rung's the next turn; the seed, `DepositCrewTakeQuery` and
  `usefulCutters`, which read the registry between turns, price at exactly the rung the next turn
  cuts at. `extraction::a_working_raised_this_turn_arms_no_more_people_than_there_are_axes` pins
  that the axes armed never exceed the axes owned across the fellers and the keepers.
- **A working's OFFERED kits and its DEFAULT are DERIVED, not authored**, both scanned off the
  roster at every tier (`ItemDefinition::declares_deposit_take_on`), never the ledger.
  - **Offered** — `EquipmentConfig::deposit_kits_for`: every `extract` kit whose items EACH declare
    a `deposit_take` on the working's branch. A wood offers `sledding` + `woodcutting`, a stone
    working `sledding` + `stonework`; `stonework` is not offered on wood, because its wedges lift
    nothing there. `extraction::working_offered_kits` publishes it as `DepositState.offeredKitIds`.
  - **Default** — `EquipmentConfig::deposit_kit_for`: the tightest offered kit for the **held
    rung**, the way a herd's default follows its quarry. Of the offered kits with at least one item
    whose `deposit_take` names that rung, the one carrying the fewest items that do not; only where
    exactly one kit holds that fit. So `sledding` on `deadfall` / `gathering`, `woodcutting` on
    `felling` / `coppice`, `stonework` on `quarry`. `extraction::working_default_kit` is the one
    function behind the kit `assign_labor extract` stores on a no-kit row, the seed that prices it,
    and `DepositState.defaultKitId`. `default_kits.extract` is **`none`**, the fall-back for no
    working in hand or a tie.
- **Every pre-commit figure comes off one geared curve** — `DepositCrewTakeQuery`
  (`extraction::deposit_crew_quote`: a prospective-row ration of the stored or picked kit, whole,
  beside the band's other rows, less the pools' issue, capped by the crew's carry), and the committed row's
  `usefulCutters` is the crew whose capacity reaches the room, which the curve rises up to
  (`extraction.md` → "The useful-crew cap is on the row").
- **Wear is `WearQuantum::DepositTaken`, on the units the holders cut** —
  `extraction::deposit_geared_units` = `taken ×` the equipped workers' share of the crew's
  throughput, `Strike`'s attribution applied to a continuous take. Gauge noun *"units cut"*.
- **The axe is the first item on both a take kit and a pool's rung requirement** (its `build_work`
  on `forestry`), so one stock of axes feeds both — and one axe arms one person per turn: the pools
  settle first and the take rows split what they left (see "AND THE POOLS LEFT THE PRO-RATA ITEM
  BUDGET").

Pinned by `extraction::tests::take_gear_adds_on_top_of_the_bare_rate_and_the_reach_still_caps_it`,
`equipment_config::tests::each_take_tool_serves_only_its_own_rung_and_the_floors_stay_bare`,
`equipment_config::tests::a_workings_default_kit_is_the_tightest_offered_kit_for_its_held_rung`,
`equipment_config::tests::a_working_offers_the_take_kits_whose_items_all_serve_its_branch`,
`equipment_config::tests::two_kits_fitting_one_rung_equally_fall_back_to_the_job_default`,
`tests/extraction.rs::a_sled_lifts_the_deadfall_take_and_nothing_above_it`,
`server::tests::a_wood_crews_complete_kit_count_is_its_whole_kit_on_every_rung`,
`server::tests::the_deposit_curves_kit_count_is_the_committed_rows_kit_workers_holding` (its two
`sledding` arms: a deadfall crew with sleds and no axes holds a whole Sled kit as far as its sleds
reach),
`server::tests::a_no_kit_extract_row_is_sent_with_the_kit_the_wire_publishes_for_that_working`,
`server::tests::the_deposit_crew_curves_next_rung_is_what_the_turn_pays_once_raised`,
`tests/extraction.rs::a_crew_with_axes_cuts_more_off_a_felling_working_and_wears_only_the_axes`
(the shipped turn) and `server::tests::a_deposit_crew_with_axes_is_seeded_the_cut_the_turn_pays`
(the seed agrees with the turn).

### The build axis — the handling kit earns its job across the whole ladder

**`EquipmentStat::BuildWork` is the EXTRA WORK ONE EQUIPPED WORKER DELIVERS PER TURN** over its bare
hands (issue #515, reshaped by `docs/plan_unit_costed_work.md` §6, and again by
`docs/plan_standing_upkeep.md` **§4.8**). Neutral at **`0.0`**; **`plain` hoes are +0.5 on the `plant`
branch and the `plain` crook +0.5 on `animal`** (the knapped `flint` hoes are +0.7), so an equipped worker banks `PER_WORKER_OUTPUT + 0.5 =
1.5` where a bare one banks 1.0. It feeds `intensification::pool_work_supply`, which **both** the
build and the upkeep read.

> #### ⛔ IT USED TO LAND ON THE JOB, AND THAT WAS RETIRED — WITH ITS MAGNITUDE
>
> The retired form was `effective_build_cost(cost, gear) = cost − workers × gear`, **and the stat
> shipped at `8.5`** in those units — *work taken off the job, per worker*. **Both the model and the
> number are gone**, and the pair is why a stale reading here is unrecoverable: someone who trusts the
> old text reads today's `0.5` as half a unit off a 50-unit job rather than a 50% uplift on the worker.
>
> ```text
> RETIRED:  effective_cost = cost − workers × gear      saving = t / cost
> SHIPPED:  supply = workers × (PER_WORKER_OUTPUT + gear)     turns = ceil(cost / supply)
> ```
>
> **Two reasons, and neither is the degenerate case.** The subtraction granted the kit's help as a
> **lump, once, against the target**, however long the job ran — where a tool is used every turn it is
> held. And it has **nothing to subtract from on an UPKEEP**, which is a rate rather than a pile, so
> gear could only ever touch builds; one supply expression now feeds both accounts. **Do NOT argue it
> from "a tool could drive a job to zero"** — a gear value large enough to swamp a job is a config
> problem, not a mechanism one.
>
> **THE CONVERSION IS AN EXACT ROUND TRIP.** The `8.5` was itself minted from a still earlier
> `BuildRate` **×1.5** multiplier on the crew's output, converted at a reference crew on a 50-unit job.
> This model is a per-worker output term again, so inverting needs no reference crew and no reference
> job: `PER_WORKER_OUTPUT + build_work = 1.5` → **`0.5`**. The tool is the same tool it always was.
>
> **WHAT IT GIVES UP, STATED HONESTLY:** scale-sensitivity. A multiple saves the same *percentage* of
> turns on a garden, a field and a farm alike, so the intuition that a hoe is real on a garden plot and
> noise on a farm is no longer reachable from the stat — it has to come from the **rungs' own costs**.
> That was the reason the subtraction was chosen in the first place, and it is the price of the two
> gains above. **The fade on a farm is CONFIG's job** — rung 4 is born at ~300 units precisely so the
> hand tools of the era are noise against it. A dial to tune, **not** a property to build into the
> resolution rule.
>
> **Every number here is provisional until the arc's tuning spread** (`plan_standing_upkeep.md`
> §4.14): `0.5` is `8.5` re-expressed in the new units, not a value anybody balanced.

**The defect it closes.** The animal-handling gear only paid off *once a pen existed* — its other
stat was read on a corralled herd and nowhere else — so the gear did nothing across the entire climb
that produces the pen. That is backwards for what the gear physically is: halters, a staff and a
butchering stone are **animal-handling** tools, and `Tame` and `Corral` are exactly the turns a band
spends handling animals. (The item that carried both stats has since split: the pen's collection rate
went to the **sled** and `build_work` to the **crook** — see "`hurdles` LEFT THE ROSTER" — and the
collection rate was then deleted outright, see "Carry is carry". The defect and its fix are unmoved.)

- **NOT a two-tier rate, and that is what lets a second item declare it.** The `TWO_TIER` stats
  find their other side by searching the whole item table and taking the first match, so each may be
  declared by exactly one item or the answer resolves alphabetically. `hoes` are a second declarer,
  and legal by construction. So the stat is the kind a kit resolves as the **max of what
  its live items declare** (`KitChoice::best_declared` — `dispersion` and `exposure`'s shape), and a
  spent item stops contributing it. **The neutral it steps back to is `0.0`, not `1.0`** — the two
  live on `EquipmentStat::neutral`, so reading one as the other is not something a call site can do.
- **NOT named for husbandry, and the WEB IS NOW A QUALIFIER ON THE EFFECT.** Both webs' rungs read
  the one build seam, so a stat keyed to the animal branch would have needed renaming the day a hoe
  shipped. What is animal-only is the *content*, and it says so: the `crook` declares
  `"branch": "animal"` and `hoes` declare `"branch": "plant"`, and outside its branch an effect
  contributes the neutral **`0.0`** (`NO_BUILD_GEAR`). Reading that neutral as `1.0` would hand every
  ungeared crew a free work unit per worker off every job, which is exactly the wrong-neutral
  confusion `EquipmentStat::neutral` exists to make impossible.

  > #### ⛔ A `build_work` EFFECT **MUST** DECLARE ITS `branch`, AND NOTHING ELSE MAY DECLARE ONE
  >
  > Two builders kits cannot coexist without the model knowing which builds each serves. Without it
  > a hoe would speed a `Tame`, and a kit bundling both tools would **double-count** — `build_work`
  > is a per-worker **sum**, so `0.5 + 0.5` ADDED to a plant builder's own output.
  >
  > **It reuses an existing idiom rather than inventing one.** `traps` already declares
  > `{"stat": "attack", "equipped": 20.0, "max_body_mass": 1.0}` — an effect carrying a bound on
  > *when it applies*. `branch` is that, for builds, and it is resolved the same way: there is no
  > *"this tool is not for that"* refusal anywhere, only a term that resolves to the neutral.
  >
  > Values are the ladder's own branch ids (`"plant"` / `"animal"`). `validate` rejects an
  > **absent** branch on a `build_work` effect — an unqualified tool would apply to *both* webs
  > silently, `config-loading.md`'s "looks live but isn't" in its most reassuring direction — and a
  > **present** one on any other stat, the twin of the mass-bound rule, since nothing else is
  > resolved against a web. Pinned by `validate_rejects_a_build_work_effect_with_no_branch` and
  > `validate_rejects_a_branch_on_a_stat_no_build_resolves`, with the resolution itself pinned in
  > both directions **and with the bundle** by
  > `a_build_tool_serves_its_own_web_and_two_of_them_do_not_compound`.
- **IT IS COVERAGE-WEIGHTED, like the carries — and THIS ANSWERS THE QUESTION `BuildRate` LEFT
  OPEN.** *"Whether a digging tool wants the covered reading instead"*: **yes**. The old stat was
  uncovered only because averaging a **multiplier** says *bring fewer keepers and the pen goes up
  faster* — measured, one set of hurdles among ten keepers resolved **×1.05** against the ×1.5
  declared, and every un-geared hand added made the build *slower*. A per-worker contribution off the
  **cost** is a **SUM**, not an average: an un-geared hand adds zero rather than diluting.
  - **`t = Σ over the crew`, and `KitCoverage::weighted_rate × head count` is exactly that sum** —
    the partly-equipped-party seam the carries already run on. Five hoed workers and five bare answer
    `5 × worth`, the same shape as five sledded hunters and five sledless hauling `5 × 40 + 5 × 12`.
  - **The tool is WIELDED.** A worker holding one contributes its worth; a worker without one does
    not. `labor.rs` resolves it as
    `crew_coverage.weighted_rate(|kit| equipment_cfg.build_work_per_worker(kit, &band_kit))`, and the
    labor arm sums it with `intensification::build_work_from_gear`.
  - **A start-stocked band holds ONE set of hurdles**, so ten keepers take *one worker's worth* off
    the job — pinned by
    `labor::labor_yield_tests::the_handling_kit_takes_work_off_the_job_rather_than_speeding_the_crew`,
    which also asserts the two arms' per-turn **accrual is identical**. A half-geared build is
    honestly slower now, which it was not before.
- **CALIBRATION — a fully-geared animal build is UNMOVED.** The retired `build_rate` ×1.5 on a
  50-unit `Tame` at the reference keeper crew of **2** saved 8.33 of 25 turns, i.e. it was worth
  **≈17 units of the job** at that crew and job — which is where the retired `8.5` came from. **§4.8
  inverted that mint with no reference crew and no reference job at all**: the tier declares **+0.5 per
  worker per turn**, i.e. `PER_WORKER_OUTPUT + 0.5 = 1.5`, the same ×1.5 restored. Two fully-equipped
  keepers therefore still finish in **17 turns**, exactly where the multiplier left it
  (`intensification::tests::a_fully_geared_reference_crew_tames_in_the_turns_the_retired_multiplier_gave`),
  and one equipped keeper of the two now takes **21** — honestly slower, where the uncovered
  multiplier gave that crew the whole ×1.5.
- **It moves the JOB'S BAR and NOT THE UPKEEP** — the same treatment `floor` gets, and for a reason
  that outlived the mechanism it was written about: what an unkept improvement loses is the work its
  **keepers** did not supply (`docs/plan_standing_upkeep.md` §2.4), which is a fact about a crew and a
  rung rather than about tools. Better tools make a build arrive sooner; they do not make an
  unmaintained one forget more slowly. (The per-source **cost multiplier** prices the *job* and does
  not reach the upkeep either — see `intensification.md`.)
- **The stored companion cost stays the RAW job, and the meter JUMPS on completion.** The bar the
  crew must reach moves with the kit; the cost `is_cultivated()` and its three siblings compare
  against does not, or a tool wearing out mid-build would *un*-complete a rung. So crossing the
  effective bar sets the meter to the raw cost (`forage::banked_or_paid_off`) — the jump is the units
  the tool pre-paid, and it is honest: they were worked, they were simply worked by the tool.
- **Evaluated live each turn** off the crew's current kit, so gaining or wearing out a tool mid-build
  takes effect immediately and **no state records "this build was geared"**. What is published is a
  per-turn scratch reading (`buildWorkFromGear`), not a stored property of the build.
- **It does NOT touch `yield_fraction_while_building`.** The payoff already compounds — a faster
  build pays the dip for fewer turns — and a second lever on the same turns would be a rate axis with
  nothing asking for one.
- **THE DECISION IS WHICH TOOLS TO HOLD, NOT THE DURABILITY.** A build's tools are the **rung's**
  (`docs/plan_pool_toe.md`), and each declares its own branch and — where it has one — its own rung:
  a band that wants both webs' builds has to hold both webs' tools, and a band paving roads has to
  hold the chisel as well as the earthmoving gear. That trade — and not the gear's life — is what the
  axis exists to create. It was *"a kit is chosen per QUEUE ENTRY"* until the requirement replaced
  the choice; the trade is unmoved and the lever is gone.
- **The ring reads it too.** `ExtendPen`'s accrual moved *inside* the band loop to get it, so a
  keeper who brought hurdles raises a ring as they build the original pen.

> #### ⛔ A STANDING POOL HAS NO KIT — ITS TOOLS FOLLOW FROM THE RUNG EACH SITE STANDS ON
>
> **The standing pools — Roadwork and Builders — each work many sites out of one band-wide stock,
> and each used to resolve ONE kit.** (`docs/plan_site_crews.md` retired the Agriculture, Husbandry
> and Quarrywork pools: a patch's, a herd's and a working's keeping is its own crew's.) The two
> callouts below record the one-kit model, and it is superseded: a pool's gear is a **requirement
> per site**, and a pool's TOE is the sum of those requirements (`docs/plan_pool_toe.md`, slice 1).
>
> **A site crew's keeping claims beside the pools, in the same settlement.** Its planned keeping
> hands (`keep_hands` at `fully_equipped_keeper_rate`) claim the rung's requirement as a
> `ToolClaimStage::Keeping` claim at the site row's own priority, each site its own group
> (`ToolCrew::Site`), settled by the one `settle_scarce_tools` pass the pools go through — see
> `intensification.md` → "KEEPING IS THE SITE'S OWN CREW'S FIRST JOB". A site needs no step-5
> top-up: its `keep_hands` are re-struck from the rate its settled tools deliver.
>
> **One kit per pool has no right answer, and on one branch it already had a wrong one.** `Roadwork`
> keeps dirt roads *and* paved roads — `earthmoving` on `route:dirt_road`, `stone_dressing` on
> `route:paved_road` — so whichever entry the lookup picked, the other road's keepers went out with
> a tool that serves nothing.
>
> ⛔ **AND A RUNG-TIED TOOL FAILED SILENTLY, WHICH IS THE REASON THE FIX IS STRUCTURAL.**
> `EquipmentConfig::work_kit_for` scans `kits_for_job(job)` for one whose `build_work` serves the
> branch, and a **role row stands on no rung** — so
> [`EquipmentEffect::serves_build`]'s `(Some(_), None)` arm refused every rung-bound tool, the pool
> resolved `none`, registered **no demand** for the very items it was out with, and nothing flagged
> it. A hoe hides that today by serving every plant rung; the first plough would not have.
>
> **What answers instead is `EquipmentConfig::pool_toe(branch, rung)`** — *every item whose
> `build_work` serves this build*, as a `PoolToe` carrying three readings: the items as a synthetic
> [`KitChoice`] (id [`POOL_TOE_KIT_ID`], deliberately **empty** — a derived requirement names no
> roster entry), a per-item `workers_per_unit` divisor, and the fresh-tier worth. It is built on the
> **same** `serves_build` predicate, so the refusal arm is the thing being fixed rather than worked
> around, and a build nothing serves requires nothing and is worked bare-handed.
>
> ```text
> required[item] += hands_at_site / workers_per_unit(item)      // §2.1, per site, at the site's rung
> ```
>
> **Two roster facts stop being gates on a pool's gear**, and both were silent:
> - **a kit's `jobs` list.** `paving` offers `builders` and `roadwork`, so a **quarry**'s keeping
>   was bare-handed however many chisels the band owned — `stone_dressing` declares
>   `extraction:quarry` and no kit offers `quarrywork`. It is geared now, off the rung requirement,
>   which is a real pacing move on that branch and is the arc's point rather than a side effect.
> - **a per-site / per-build SELECTION.** No row or declaration carries a kit choice and no
>   `upkeep_kit` / `build_kit` verb exists (proto fields **60** and **63** reserved). The lever is
>   absent by design: there is no way to keep a site or a job bare on purpose to spare the band's
>   tools. A site marked **Low** is served last when tools run short, and so is a build on a site
>   marked **Low** (`docs/plan_site_crews.md` §2.4).
>
> #### THE ORDER, AND WHICH FOUR OF ITS STEPS KEEP IT FROM BEING A LOOP
>
> How many hands a site gets depends on how fast they work; how fast they work depends on the tools;
> how many tools a site needs depends on its hands. `systems::labor::plan_pool_tools` resolves it in
> one pass, once per band, **before any pool is paid**:
>
> 1. **Hands, as if fully equipped** — the roadwork pool's head count split across its roads by the
>    band's own `UpkeepFundMode`, through the existing `distribute_upkeep_pool`, and each site
>    crew's `keep_hands` (`min(crew, bill ÷ rate)`), both in worker-need units at
>    `fully_equipped_keeper_rate`. That rate is **uncovered**: it reads the band's ledger for the
>    tools' tier and condition and applies no coverage, because the requirement is struck *from* the
>    hands it produces.
> 2. **Requirement**, per the expression above.
> 3. **Fill**, band-wide per tool, in **two stages**: whole units across `(pool, priority tier)`
>    groups through `settle_scarce_tools` — `High` in full, then `Normal`, then `Low`; within a tier
>    every keeping claim (the roadwork pool's and each site's) before the builders; by largest
>    remainder within a `(tier, stage)` cell the stock cannot cover — then each group's allocation
>    split pro-rata across its own sites. **Stone-dressing wanted by Roadwork and by a quarry's own
>    keeping goes into ONE settlement**, because a per-claimant one would issue a shared stock
>    twice; each claimant's TOE is its own share of it.
> 4. **Rates from what was filled** — `coverage_from_units` over the settled units, then
>    `weighted_rate` as before. **Hands are NOT re-split**: a site the settlement left short works
>    its own hands slower rather than handing them to a site that was served.
> 5. **The hands nobody took go to the work still owed** — `bare_hand_top_up`, over the deficit
>    step 4 leaves. See the callout below. ⛔ **It is NOT one of the four.** *"The four-step order"*
>    names steps 1–4 throughout `systems::labor`, and that name is the loop-cutting claim: step 5
>    sits deliberately **outside** the cycle, because a top-up hand claims no tool and so cannot
>    feed back into the requirement step 2 struck.
>
> #### ⛔ STEP 5 — A SITE OWING N UNITS OF WORK IS OWED N UNITS OF WORK
>
> Steps 1–4 plan a pool's hands at the rate their tools *would* buy and then never ask whether the
> work arrived. `distribute_upkeep_pool` caps each site's share at its own need, so a pool whose
> sites want fewer hands than it has leaves the remainder standing — and a site the band-wide
> settlement reached with nothing worked below its planned rate and fell short beside them. Measured
> on one (since retired) `Quarrywork` pool of **3** keepers holding **one** chisel against a `High`
> and a `Low` quarry each owing `2.1`: the plan wanted `1.4` hands, the Low working was supplied
> **`0.7`**, and **`1.6` keepers did nothing**. It is not a hoe-specific fault and not a fault in
> the settlement — the pool simply stopped at the hands its plan wanted.
>
> **`systems::labor::bare_hand_top_up` is the one helper and `pool_rates` is the one seam**, so the
> roadwork pool gets it from the same place `spare_keepers_the_band_can_arm` reads. Per pool:
> `deficit = demand − hands × rate`, `idle = keepers − Σ need`, and the idle hands split across
> `deficit ÷ bare_rate` by the **same** `distribute_upkeep_pool` under the **same**
> `UpkeepFundMode`, over the same claim order the first split used. That last clause is load-bearing
> rather than tidy: it keeps *"the fund mode decides where hands go, the priority decides where
> tools go"* true of the top-up as well.
>
> ⛔ **THE IDLE COUNT IS STRUCK AGAINST THE NEEDS, NEVER AGAINST THE HANDS HANDED OUT.**
> `keepers − Σ ToeFill::need`, not `keepers − Σ hands`. The two agree whenever anything is genuinely
> idle, because that is exactly when `distribute_upkeep_pool`'s coverage clamps at `1.0` and each
> share **is** its need. Taken against the shares instead, a **fully committed** `Spread` pool's
> shares sum to its head count only to within float error, so it reports ~`1.2e-7` of a spare keeper
> and step 5 spends it — which moved
> `forage_cultivation::upkeep_kit_per_site_is_pacing_neutral_on_the_shipped_roster` by one ULP.
> Against the needs it is negative there and clamps to none, exactly, with no tolerance to tune.
>
> **A site participates only where a bare hand delivers something** — `bare_keeper_rate()`
> (`build_work_per_worker_turn(NO_BUILD_GEAR)`) above `NO_KEEPING_RATE`. On the shipped roster that
> is always `PER_WORKER_OUTPUT`, so the gate is **inert today**; it is written because *"only send
> the idle keeper if it can actually contribute with no kit"* is the rule, not because the case
> ships.
>
> ⛔ **IT IS NOT THE RE-SPLIT STEP 4 REFUSES.** Step 4's refusal is untouched — **no site loses a
> hand** — and step 5 assigns only hands the split never assigned to anybody, so every site's supply
> is `>=` what step 4 alone paid it. It is monotonic. **And a top-up hand claims no tool**, so it
> cannot move the requirement the settlement was struck from: the loop the four-step order cuts is
> *hands → tools → hands*, and a bare hand is outside it. There is no fixed point to converge on.
>
> ⛔ **THE PUBLISHED `poolToe.required` DOES NOT GROW BY IT**, for the same reason — `required` is
> the TOOL requirement, and a bare hand is not a claimant on one.
>
> ⛔ **WEAR IS BILLED ON THE GEARED HALF ALONE**, and that is the one way this could silently break
> the equipment ledger. `KeepingPayment::supplied()` is what a road is credited; `::geared()` is
> what its wear is charged on, so the charge site cannot re-derive either. A top-up hand was issued
> no tool and wears none.
>
> **A BUILD'S CREW HAS NO SUCH CAP AND IS UNTOUCHED.** Staffing deals each declared build its
> builders up to the rung's `max_builders` (§2.5) — there is no `distribute_upkeep_pool` and no
> per-site need to be capped at — so no builder is ever left standing by a plan that wanted fewer.
> What a builder's meter clamps at completion is pre-payment for the rung's jump, not an idle hand.
>
> Pinned by `pool_toe::two_roads_sharing_one_tool_close_their_shortfall_from_the_idle_hands` (both
> `0.32` shortfalls closed out of `1.68` idle hands) and its control
> `::a_pool_with_idle_hands_and_nothing_owed_supplies_exactly_the_bill`.
>
> #### ⛔ WHAT STEP 5 COULD NOT PLACE IS PUBLISHED, AND IT IS STRUCK AT THE SAME SEAM
>
> `PopulationCohortState.poolCrew` states, for the roadwork pool (the one keeping pool left), **how
> many of its assigned keepers the turn's bill did not consume** — the number a *"step this pool
> down"* mark is drawn off (issue #715). It is `idle − Σ bare_hands`, clamped at none: the hands the
> plan left standing, less the part of them step 5 just put onto the sites still short.
>
> ⛔ **THE POST-TOP-UP FIGURE, NEVER THE RAW `idle`.** Reporting what the plan left over would offer
> up keepers the sim has **working** — issue #714's own defect, arriving through the readout instead
> of through the split. `pool_toe::the_hands_step_five_spent_are_not_published_as_standing` is the
> assertion that fails if someone later publishes the pre-top-up figure: three keepers over two
> short-haul roads leave `1.68` standing and publish `1.04`, because step 5 spent `0.64` closing the
> pair.
>
> ⛔ **ONE EXPRESSION, AT THE SEAM THAT HOLDS BOTH TERMS.** `bare_hand_top_up` is the only place that
> knows `idle` *and* what it spent, so it returns `PoolTopUp { bare_hands, idle_keepers }` and
> `pool_rates` returns `PoolRates { payments, idle_keepers }`. A caller re-deriving it from `fills`
> and the payments would be a second answer free to disagree with the one step 5 actually ran —
> `last_pool_toe`'s *"reported, never recomputed"* discipline, one field over. The capture is written
> at [`LaborAllocation::record_pool_crew`] from the roadwork pool's paying seat and read straight
> out at `snapshot::population`, exactly as `last_pool_toe` is.
>
> #### THE BUILDERS' TOOLS ARE PUBLISHED PER BUILD, SO NO LINE CAN NAME THE WRONG JOB
>
> A build's tools are not a `poolToe` line. `LaborAllocation::last_build_toe` carries one
> `BuildToeLine { source, item, required, filled }` per declared build, struck at the settlement from
> that build's own builders and rung, and the wire publishes it as `buildToe` on the build's own
> site row. A completion therefore drops that build's lines with the build, and no other build's
> lines move; there is no stamp to compare because the lines name their job.
>
> #### ⛔ THE IDLE FIGURE IS MEANINGLESS WITHOUT THE HEAD COUNT IT WAS STRUCK AGAINST
>
> A `PoolCrewLine` is a **pair**: `idleKeepers` and the `keepers` the turn settled the pool at. The
> second is not decoration — without it the first has no basis, because the two halves of the line
> are written at different moments than the band's own labor row is.
>
> **`assign_labor` moves the row immediately, outside the turn** (`handle_assign_labor`, the server
> binary); the crew account is stamped only where the turn settles the pool. So from a stepper press
> until the next turn resolution the published row already carries the new head count while
> `idleKeepers` still describes the old one. A reader projecting the pending edit takes
> `idleKeepers + (the row's current head count − keepers)`, floored at zero — the added hand is
> **bare** (§2.3 step 5), which is exactly what lets a client price the *change* while remaining
> unable to price the absolute.
>
> Publishing the row's live head count as `keepers` makes that difference `0` on precisely the frame
> the player is deciding from, collapsing the projection onto a turn-old figure: three `roadwork`
> keepers put on a pool with no roads on turn 1 report **none** idle. That is the defect the pair
> closes, and it is pinned by
> `pool_toe::the_published_head_count_is_the_one_the_turn_settled_not_the_row_as_it_stands_now` —
> which fails if the capture ever reaches for `workers_on_job` instead of the line's own term.
>
> ⛔ **THE TWO TERMS ARE WRITTEN TOGETHER OR NOT AT ALL.** `PoolRates` carries `pool_rates`' own
> `keepers` argument beside the idle figure and `PoolRates::crew` is the single place a
> `PoolCrewLine` is built; `record_pool_crew` takes the whole line and replaces it whole. There is
> no seam that can set one term without the other, which is the only guard against the pair coming
> from two different moments. **In keepers and a float**, like every other hand quantity on this
> wire, so the subtraction a reader makes against it casts nothing.
>
> `idleKeepers == keepers` exactly for a pool with no claims — the invariant
> `a_pool_with_no_claims_reports_every_keeper_it_was_struck_with` pins, and the one that catches the
> two being stamped from different turns.
>
> ⛔ **AN EMPTY CLAIM LIST REACHES `pool_rates`, and making it do so is half the change.**
> A pool with a head count and **no sites** has every keeper standing — three on `roadwork` with no
> roads kept is three idle keepers, and it is the commonest shape there is. `settle_bands_roadwork`
> used to return early on `claims.is_empty()` / zero keepers, and those returns are gone.
> Neither did any work: an empty claim list sums to the `NO_*_LEDGER` the demand was just cleared to,
> and a pool of nobody settles zero hands on every claim, which pays `0` into each site and wears
> nothing (`BandEquipment::wear_item` charges nothing for no work).
>
> ⛔ **AND THE ROADWORK LINE IS STAMPED ABOVE THE SOURCE-ASSIGNMENT GUARDS, WHICH IS THE OTHER
> HALF.** `settle_bands_roadwork` sits above the assignment loop's two `continue`s —
> `allocation.assignments.is_empty()` and the `tiles.get(cohort.current_tile)` lookup — because
> `allocation.assignments` is the band's *per-source* list, not its pool head counts, so a band that
> guard skips is precisely a band whose keepers have nothing to do: the stamp would go missing in
> the one case the figure exists to report.
> `pool_toe::a_band_with_no_assignments_at_all_publishes_the_roadwork_crew_line_alone` crosses it,
> with `::the_first_keeper_put_on_an_unworked_pool_reads_as_idle_on_the_frame_of_the_press` holding
> the player-facing half.

> ⛔ **AND THE BAND'S LEDGER IS BORROWED THERE, NOT CLONED** — which is what makes falling through
> free. Both seats used to snapshot it with `as_deref().cloned()`, and that clone was answering a
> borrow conflict that does not exist: every read of the ledger (`pool_or_plan`, then `pool_rates`)
> completes **above** the payment loop and only the loop charges wear, so an immutable reborrow that
> dies at [`pool_rates`] is all either needs. The owned value is built on the absent-component path
> alone. **The one-snapshot rule survives as a property of the BORROW** — a kit that expires
> part-way through the loop still cannot pay two rates in one turn, because the ledger is read
> before a single unit is worn, and now the compiler is what says so.
>
> ⛔ **ONE KEEPING POOL, AND BUILDERS ARE NOT IT.** Builders are not a keeping pool: staffing deals
> each build its crew up to the rung's `max_builders` (§2.4), so no builder is ever left standing by
> a plan that wanted fewer, and builders never reach `pool_rates` at all.
>
> **In keepers, and fractional** — a pool's share arithmetic is continuous, so `1.04` keepers left
> standing is an ordinary reading. Keepers rather than work units because the control the player
> presses is a stepper in keepers; a client wanting work multiplies by a rate it already publishes.
> A line exists for the keeping pool, filled or not, unlike `poolToe`'s — a pool that employed
> every hand says so with `0`, and dropping that row would be indistinguishable from a pool the band
> does not staff.
>
> **`SAVE_FORMAT_VERSION` went to 10** with `LaborAllocation::last_pool_crew`, on the row-9 rule: the
> allocation rides `BandRecord::labor`, so a version-9 blob has no such field and must be refused by
> the version gate rather than by a decoder running off the end of a record. **Version 10's shape is
> the pair**, `keepers` included: a version number names a shape some build could have written, and
> the one-term line existed only between two commits of the branch that introduced 10.
>
> The rest is pinned by the four cases beside that one, all off the **encoded** frame: the issue's
> own case (a bill one geared keeper covers, a second keeper assigned, `1.34` published), the
> bare-handed control (two keepers on one road with no tool free **nobody**, because neither can be
> spared), a pool with a head count and no roads publishing all of it, and a fully committed pool
> publishing exactly `0` with no tolerance.
>
> **A claim carries a `SourcePriority` now** (`KeepingClaim::priority`): the site row's own on a
> site crew's keeping, the head **entry's** mark (`BuildQueueEntry::priority`,
> `docs/plan_site_crews.md` §2.4) for the builders' single claim, and
> **`SourcePriority::default()` for a road** — there is no per-road labor row to carry a rank, and a
> road's *materials* already bid exactly this for exactly that reason.
>
> **When a band is not short of tools nothing moves by a bit.** Step 1's rate *is* the rate the
> retired per-site split already used on a fully equipped pool, and the split is the same
> `distribute_upkeep_pool` in the same units — pinned against the retired `keeping_kit_for` +
> `coverage` seam itself by
> `pool_toe::a_roadwork_pool_that_is_not_short_of_tools_splits_exactly_as_the_retired_one_did`, both
> fund modes, `assert_eq!`. **"Not short" is `Σ ceil(pool's bid) <= units held`**, summed per pool
> and not per site — see the whole-unit rule below.
>
> #### ⛔ THE UNIT OF A TOOL IS A **PERSON** — whole units BETWEEN pools, continuous WITHIN one
>
> **Nobody holds 0.567 of a hoe.** Band Teasel, turn 32: a plant site mid-Cultivate bid `0.7906`
> hoes and the builders bid `2.0`, both at `Normal`, against a stock of **two**. Split pro-rata the
> band's own gear came out `0.5666` and `1.4334` — and because `coverage_from_units` arms a
> **prefix** of a site's hands, the plant site then worked at 72% cover with its ground slipping, off
> a stock that could have armed it outright. A site's keepers and the builders are **different
> people** and cannot pass one hoe between them; in whole units each takes one and the plant site is
> covered.
>
> **But one pool's hands are one CREW moving between that pool's own sites.** A roadwork keeper
> funding two dirt roads carries a single hoe to both, so a fractional unit *at a site* is the honest
> statement *"this hand works here part of the time and brings its tool"*. `settle_pool_tools` is
> therefore two stages:
>
> 1. **Whole units between `(pool, priority tier)` groups** — one bid per group, summed over that
>    group's sites, served by `settle_scarce_tools`.
> 2. **Continuous within a group** — its whole allocation split across its own claims pro-rata by
>    each site's `required`, summing to exactly what stage 1 issued it.
>
> **The group key is `(pool, tier)` and never the pool alone.** A pool's sites carry their **own**
> `SourcePriority`, so one bid per pool would throw the per-site rank away and break *"priority
> decides where tools go"* at the site level.
>
> ⛔ **A PER-SITE `ceil` WAS BUILT AND REVERTED, and the roadwork case is why.** Struck per site, one
> keeper funding two roads bids `0.5` on each, each `ceil`s to a whole tool, the pair wants **two**,
> and a band holding one arms one road and sends the other out bare — billing two hoes for one pair
> of hands. It fails
> `pool_toe::a_roadwork_pool_that_is_not_short_of_tools_splits_exactly_as_the_retired_one_did`, which
> is the fixture that named the error. `pool_toe::one_pools_two_sites_share_the_whole_tool_between_them`
> pins the shipped rule directly: the two roads are kept at the **same** rate off one tool, and
> strictly better than the same band holding none.
>
> **`settle_scarce_store` was NOT changed, and must not be.** Its three other callers ration
> genuinely continuous quantities — pen hay out of the `FODDER` store, material upkeep, and a build's
> materials — and fixed-point fodder is not a countable object. So the tools got a **sibling**
> function rather than a flag: one rule per kind of quantity, and neither can be retuned into the
> other. `BandEquipment::live_units` already answers in `u32`, and that `u32` now reaches the
> settlement rather than being cast to `f32` at the call site — the one place a tool count used to
> become fractional.
>
> **Stage 1's rule, per tier in `SERVED_FIRST_TO_LAST` order and, inside a tier, per
> `ToolClaimStage` — `Keeping` then `Building`:** a group wants `ceil(its bid)`; a `(tier, stage)`
> cell the remainder covers is paid every want in full; a cell it cannot is apportioned by **largest
> remainder on the RAW bid**, each group capped at its own want, ties to the earlier group, and the
> cell consumes everything. A group's stage is `ToolCrew::stage` — the builders are `Building`, the
> roadwork pool and every site's keeping are `Keeping`.
>
> ⛔ **Within one tier, keeping is served before building — and only within one tier.** A keeping
> site that goes short loses something already built; a build that goes short is finished later.
> Largest remainder on the raw bid alone ranked the other way: a build bids a whole tool per builder
> and a keeping site the fraction of a hand its bill needs, so a tied tier's single tool went to the
> build every time. Keeping above **every** tier was rejected because it overrides a `High` mark the
> player put on a build, so a `High` build still outranks a `Normal` keeping site. Pinned by
> `pool_toe::within_one_tier_the_keeping_site_is_armed_before_the_build` and
> `pool_toe::a_high_build_still_outranks_a_normal_keeping_site`, and through a real turn by a
> one-hoe fixture with a build and a keeping site at one priority.
>
> Both halves of the largest-remainder rule are load-bearing:
>
> - **Proportional to the raw bid, never to the ceil.** Bids of `0.2` and `2.0` both ceil to a whole
>   tool, so a ranking on the want lets the trivial pool tie with the large one for the single unit
>   on the shelf.
> - **Largest remainder, never greedy in group order.** The group order is the claim vector's —
>   roadwork, each site's keeping, then the builders — so a greedy walk would arm roadwork first on
>   every band at equal priority.
>
> **The published `filled` line moves and the RATES do not.** A pool wanting `0.79` hoes and holding
> one publishes `filled 1.0` against `required 0.7906`; the client clamps `filled` to `required`
> before testing shortness, so an over-filled line reads as covered. Coverage arms a prefix of the
> hands, so a site holding at least `hands ÷ workers_per_unit` units is fully covered either way and
> the `KeepingRate` it works at is unmoved.
>
> **AND THE SHEDDING ORDER ASKS THE SAME REQUIREMENT ONE STAGE EARLIER.** A pool that cannot arm the
> hands it already has reports **no spare keepers** at step 3, because the bill those keepers are
> struck against is quoted at the fully equipped rate — `yield-forecast.md` → "STEP 3 IS GATED ON THE
> TOOLS". It reads the band's **ledger** rather than a settlement: the shed runs before
> `plan_pool_tools`, so at that point nothing has been settled.
>

> **AND THE POOLS LEFT THE PRO-RATA ITEM BUDGET.** `LaborAllocation::kitted_rows` filters every
> `LaborTarget::is_standing_pool` row out, so `BandItemBudget` sees take crews and the two band-wide
> roles only. The two settlements must not both ration one stock: the budget settles **take gear**
> and the pool settlement **pool and keeping tools**, each by priority.
>
> ⛔ **ONE UNIT ARMS ONE PERSON PER TURN, ACROSS BOTH ACCOUNTS — AND THE POOLS SETTLE FIRST.** An item
> can sit in a take kit *and* in a keeping or build requirement (the `axe`: `woodcutting` on the
> `extract` row, `build_work` on `forestry` for the builders and a working's own keeping), and two
> allocations that never saw each other armed a feller and a keeper off one axe. So
> `LaborAllocation::item_budget` is struck **less the units the pools and the site keeping were
> issued** (`BandItemBudget::reserving`, read off `LaborAllocation::last_pool_toe`'s `filled` and
> `last_keeping_issued`), and the take rows are settled out of the remainder, by Priority (see
> "ONE BAND, ONE SET OF GEAR").
>
> **The pools win, because that is the order the turn already runs in**: `plan_pool_tools` settles
> every pool's tools above the take-row loop in `advance_labor_allocation`, and the turn parks the
> result on `last_pool_toe` right after — before the loop builds its budget. Reversing it would move
> the settlement below the take rows, which is a schedule change. Deterministic: the settlement is,
> and the reservation is a subtraction off it. A pool issued a whole unit for a fractional need
> reserves the whole unit — a tool is carried by a person.
>
> **The seed, the capture and the warrior line read the same remainder**, because each builds its
> budget through `item_budget` from the same parked lines — so a seeded take still equals the turn's.
> The prospective hunt/forage budgets (`with_prospective_row`: the forecast query, the crew-take
> curve, the caravan pricing) do not reserve, and need not on this roster: no pool requires a spear,
> sled, basket or trap. Pinned by `extraction::two_axes_arm_exactly_two_people_across_the_fellers_and_the_keepers`
> (two axes, two fellers, two keepers — exactly two people armed) and
> `server::tests::a_seed_beside_a_pool_holding_axes_quotes_the_cut_the_turn_pays`.
>
> #### ON THE WIRE: `poolToe`, AND THE THREE FIELDS IT RETIRES
>
> `PopulationCohortState.poolToe` is the readout of the settlement above — one `PoolToeLine` per
> `(pool, item)`, carrying `required` and `filled`, appended last on `PopulationCohortState` with the
> table appended last in `snapshot.fbs`. The `pool` token is `KitJob::as_str()`, which is the same
> spelling `LaborAssignment.kind` publishes for the row, so a client joins a line to its pool card
> without a table of its own.
>
> **It is REPORTED, never re-derived at capture.** `PoolToolPlan::toe_lines` reads the fills the turn
> settled and `advance_labor_allocation` parks them on `LaborAllocation::last_pool_toe`, cleared
> ahead of the shed's early exits like every other per-turn ledger. The capture holds no claim lists
> and could only strike a second answer, free to disagree with the tools the work was priced at.
>
> ⛔ **A TOOL CRAFTED THIS TURN REACHES THE LEDGER AND THE SETTLEMENT ON THE SAME TURN — THE NEXT
> ONE.** `advance_crafting` runs after `advance_labor_allocation` in the Population chain, so a unit
> the bench finishes cannot be issued until the following turn's settlement. It is therefore **parked
> on the bench** (`BandBench::finished`) rather than stocked, and `deliver_bench_output` stocks it
> before that turn's first stage (`crafting.md` → "What a completed craft delivers"). Stocking it at
> completion — the old seam — published a frame reading two hoes in `kitItemConditions.count` beside
> a builders line filled `0` of `1`, because `poolToe` (and every site's `upkeepToolsShort`) was
> struck against the stock before the hoe existed. Now the craft turn shows the new unit in neither,
> and the turn after shows it in both. `bench_delivery::a_tool_finished_this_turn_is_stocked_and_issued_on_the_next`
> pins both turns off the encoded `poolToe`.
>
> ⛔ **A LINE EXISTS ONLY WHERE `required > 0`, AND A FILLED LINE KEEPS ITS ROW.** A pool that wants
> nothing of an item has no row at all; a pool whose requirement was met keeps its row with
> `filled == required`. The distinction is the readout: a surface shows no tool line when every line
> is filled, and it cannot tell *satisfied* from *not applicable* off an absent row.
>
> **Two fields publish a neutral reading on a POOL row** — both stay live on every other row, which
> is why they are not deleted:
>
> | field | now publishes | because |
> |---|---|---|
> | a **pool row's** `LaborAssignment.kitId` | `""` | the capture resolves `EquipmentConfig::no_kit` for a `LaborTarget::is_standing_pool` row. One kit id has room for one tool, and a Roadwork pool keeping a dirt road and a paved road wants two |
> | a **pool row's** `kitWorkersHolding` | `== workers` | the *nothing to be short of* reading, and it **falls out** of the empty kit rather than being special-cased: `KitCoverage::workers_holding_whole_kit` folds a `min` over the kit's items and an empty kit has none. No existing reader sees a shortfall on a pool row; the shortfall is `poolToe`'s |
>
> **No patch, herd or working carries a per-site build or keeping kit.** A site's tools follow from
> its own rung, so there is no per-site answer left to state.
>
> **The two capture-side indexes lost their values and kept their MEMBERSHIP.** `BuildKitIds` and
> `UpkeepKitIds` were maps from a source to a kit id; they are `QueuedBuildSources` and
> `WorkedSources` now, sets answering *"is this source in somebody's live queue"* and *"does one of
> the viewer's bands work it"*. Those two questions were never about the kit — they are the
> `queued_live` term of the build countdown and the pair `factions.md`'s rule ② gates a rival's build
> scratch on — and they are still read live off the bands' queues and rows rather than off the
> turn-written scratch. The claims arbitration went with the kit: it existed only to pick *whose* kit
> a source several bands share should publish, and a set has no such question.
>
> **`LaborAllocation::row_kit` is retired with them.** Its five pool arms were wire-facing only once
> the pools left the item budget, and with the pool row publishing the empty kit there is no caller
> left: every other row's kit is `LaborAssignment::kit_choice`, called directly.
>
> **`SAVE_FORMAT_VERSION` went to 9** with `last_pool_toe` (it is at **10** since `last_pool_crew`
> joined it — see "WHAT STEP 5 COULD NOT PLACE IS PUBLISHED" above). A band's whole `LaborAllocation`
> rides `BandRecord::labor`, so a field added to it changes the bincode shape and the older blob has
> to be refused by the version gate rather than by a decoder running off the end of a record.
>
> **A FIXTURE HOLDS THE GEAR AXIS ON THE LEDGER NOW, NOT ON THE ENTRY.** `bare_builders()` on a
> `BuildQueueEntry` held nothing the moment the entry's kit stopped pricing; `core_sim::disarm_the_builders`
> is the replacement, and it strips **this rung's tools only** — an empty ledger disarms the take
> crews beside the build, and an *absent* one is filled in by the labour pass at the band's own head
> count.
> #### RETIRED: the per-entry builders' kit and the per-site keeping kit
>
> ⛔ **THE POOL HAS NO KIT AT ALL** — see "A STANDING POOL HAS NO KIT" above. A build's tools and a
> site's keeping tools follow from the rung, so the two overrides that used to pick them —
> `BuildQueueEntry::kit` (set by `build_kit`) and `LaborAssignment::upkeep_kit` (set by
> `upkeep_kit`) — are gone with their commands, their resolvers and their proto fields (60 and 63,
> reserved; `command_text` refuses both verbs), and so are the wire fields that published them.
>
> **The arguments they made are still live one level down**: *a queue item is one job*, *a single
> stored id per band cannot be right for both webs*, and *wear follows the work actually done* —
> `charge_build_wear` is handed `EquipmentConfig::build_gear_kit`, the kit holding only the items
> whose `build_work` served this branch. **A kit on a standing pool's row is still not an input**,
> and `assign_labor` refuses one by name, because a pool is *how many hands* and never *what they
> carry*. `EquipmentConfig::keeping_kit_for(branch, rung)` survives as the roster's answer for a web,
> with no site override to consult.
>
> **THE SHIPPED OPENING MOVES HERE, deliberately.** `default_kits.builders` was `none` and *meant*
> it, so every build in the game was bare-handed unless the player named a kit; the derivation makes
> a start-stocked band's builders geared from turn one on both webs. A **global** configurable
> "default builders kit" was considered and rejected — the per-entry derivation is right per web
> automatically, so a configured default would be a coarser second answer competing with a working
> one, and `default_kits.builders` already exists for the blunt version. A band holds
> `ceil(workers × start_stock_fraction)` of each tool, so a pool of `n` **delivers `n × 1.5` a turn
> instead of `n × 1.0`** until the units run out — which on the shipped 50- and 90-unit rungs is a large pacing move and is
> the point of the slice rather than a side effect.

**The use quantum is `WearQuantum::BuildProgress`, charged over the accrual.** A build has no
discrete event — a kill, a hauled unit and a finished craft either happened or did not — so the
meter's own increment is what a use *is*, the same treatment the two biomass quanta give a take.
**Still not a clock**: a stalled build moves the meter by zero and pays zero, and a crew building at
a shallow floor halves its accrual and pays proportionally less gear for the same turns.

> #### THE QUANTUM IS SIZE-SENSITIVE NOW, and it cost nothing to make it so
>
> The meter's increment is in **work units** since `docs/plan_unit_costed_work.md`, so
> **a bigger job eats more gear, with no per-improvement authoring** — the thing this section used to
> record as impossible ("a build costs a fixed amount of gear whatever else is true of it"; a Steppe
> Runner's `Tame` and a rabbit's burned identical hurdles). A 90-unit Sow burns 1.8× what a 50-unit
> Cultivate does, and a Steppe Runner's 250-unit `Tame` burns 5× a rabbit's, because the species'
> `taming_cost_multiplier` prices the *job* rather than slowing the crew.
>
> **The declared amount was divided by 50 to keep that free** — the hurdles' `build_progress`
> **8.0 → 0.16**, where 50 is the reference job (`plant:tended`'s `work_cost`). Gear life per
> reference build is therefore *exactly* unchanged: `100 / 0.16 = 625` work units ≈ **12.5 gardens'
> worth**, the same 12.5 builds the old dial bought.
>
> **THE CHARGE INCLUDES THE UNITS THE TOOL PRE-PAID**, and the arithmetic is what makes that exact:
> the meter jumps to the raw cost on the turn it completes, so the before/after delta over a
> fully-geared 50-unit build sums to the whole 50 (33 worked, 17 pre-paid) — `50 × 0.16 = 8.0`
> durability, precisely what a build cost before any of this. The tool did that work and wears for
> it.
>
> **A LIFE READOUT QUOTES THE BUILD QUANTUM AGAINST THE REFERENCE JOB** — `WearQuantum::BuildProgress`'s
> noun is *"gardens' worth"* and `snapshot::crafting::quantum_units_per_noun` divides by the reference
> job's `work_cost`, so a gauge reads **"12 gardens' worth left"** rather than "625 builds left": a
> work unit means nothing to a player holding a hoe. **The reference is the LADDER's**
> (`intensification::REFERENCE_BUILD_RUNG`), resolved per capture rather than carried as a literal, so
> a retune of the rung moves the readout with it — and the conversion lives at the readout because
> `WearQuantum` knows nothing about rungs.
>
> **`hoes` ARE THE FIRST ITEM TO HEADLINE THE BUILD QUANTUM**, so theirs is the first gauge that
> reads *"≈12 gardens' worth left"* — they wear on `build_progress` and on nothing else, which is
> what the conversion was written for. The **hurdles** beside them declare `biomass_collected`
> **first**, and `headline_wear` is `wear[0]`, so their gauge reads *"≈2500 biomass butchered"* and is
> **unchanged** by pricing improvements in work. That ordering stays, for two reasons: a keeper's gear
> is worked on the beast far more turns than on a fence, and *"gardens' worth"* names the **plant**
> reference job, so headlining the build there would quote animal handling gear in the other web's
> unit. (`docs/plan_unit_costed_work.md` §6.3 reads *"one readout has to
> change"* on the premise that this gauge said *"≈12.5 builds"*; it never did.) What the work-priced
> quantum genuinely bought is on the **charge** side — a bigger job eats more gear — and that is live.

**It is charged for the progress the METER TOOK, not the progress the RUNG OFFERED.** Each build arm
reads its source's meter before the accrual and hands `systems::labor::charge_build_wear` the
*delta*, because a rung's accrual is an offer the source may decline: the accrue helpers
(`Herd::accrue_domestication` / `accrue_corral`, `ForagePatch::accrue_cultivation` / `accrue_field`)
own the `owner is None || owner == faction` rule, deliberately absent from each arm's `eligible`. A
band whose `Tame` outlived another faction claiming the herd is the reachable case — it clears every
gate the arm checks, banks nothing, and never has its verb cleared, because
`hunt_rung_already_built(Tame)` reads `is_domesticated()` — so billing the offer bled its handling
gear dry against a meter that never moved, forever. The delta makes *"a refused build spends
nothing"* a property of the arithmetic rather than a rule each call site must remember, and it makes
the fixed total **exact**: the completing turn pays for the sliver it banked, not for a full turn's
offer the meter clamped away. Guard:
`labor::labor_yield_tests::a_build_the_source_refuses_spends_no_gear`.

**A ring is raised by the KEEPERS on the tending assignment.** `ExtendPen` is command-driven rather
than assignment-driven, so it has no crew of its own; it used to be handed a named
`PEN_EXTEND_CREW` of **one**, on the reasoning that the crew factor was the identity whatever was
passed. That reasoning expired with the crew cap — the crew is the build's throughput now — so the
constant is **deleted** and the arm passes the assignment's own `workers`, or every ring would be a
one-hand job beside a pen raised by the whole crew.

**`ExtendPen` is the one arm that still bills the offer**, for two reasons that hold only there: a
ring is raised around a herd the faction already owns, so there is no owner-lock to refuse it; and
`Herd::accrue_pen_extension` **resets** `pen_extend_progress` to zero when a ring completes, so a
before/after delta would read *negative* on precisely the turn the crew worked hardest.

### An item may wear on SEVERAL quanta, and the handling gear is why

`ItemDefinition::wear` is a **`Vec<WearConfig>`**. It was a single entry on the reasoning that one
item does one job — a claim about the *stats* an item lifts, which survives untouched. What it never
covered is an item lifting **one** stat that two different sites read.

The handling gear is that item: worked on the beast at a slaughter (`biomass_collected`) *and* on the
animals being gentled during a `Tame` or fenced during a `Corral` (`build_progress`). With one slot
the second was unbillable, and leaving it uncharged would let a band tame every herd on the map for
free — the whole thing *wear follows the work actually done* exists to prevent.

- **The rejected alternative was a second roster item**, which obeys *one item, one job* literally
  while splitting one physical bundle in two — on a roster issue #519 already says does not scale.
- **A charge site names its quantum and gets that entry or nothing**
  (`ItemDefinition::wear_for` → `BandEquipment::wear_kit`), so two items on different quanta still
  cannot cross-charge and `wear_item` takes the quantum as an argument rather than reading a single
  rate off the definition.
- **`validate` gained three checks**: at least one entry (an item nothing wears is not consumable), a
  positive amount **per entry** (a second entry silently costing nothing is the new failure the list
  makes possible), and **no quantum twice** (`wear_for` answers the first match, so a duplicate is
  dead config) — `tiers`' unique-id rule one field over. A **bench tool** may carry exactly one entry
  and it must be `item_crafted`.
- **A LIFE READOUT QUOTES THE FIRST ENTRY** (`ItemDefinition::headline_wear`), and the order is the
  model, exactly as `tiers[0]` declares the default tier. A fuel gauge reads in one unit, so an item
  on several quanta has to pick one: `≈12 gardens' worth` and `≈2500 biomass butchered` are the same
  condition counted two ways, and stating both would need the readout to know the usage mix it exists
  to let the player choose. **The handling gear declares the slaughter first**, so that is what its
  gauge says — see "THE QUANTUM IS SIZE-SENSITIVE NOW" above for why the build reading waits for an
  item that leads with it. **The gauge is therefore accurate under one usage assumption** — a band
  splitting its gear between a pen and a `Tame` runs out sooner than the butchering-only count says. A
  per-quantum row is a wire and readout change this slice deliberately does not make.

### The warrior kit reuses `attack`, and a band-wide kit may carry no mass bound

**One stat for both roles rather than a `warrior_attack` of its own**, because `attack` is already
*"what this person hits with"* and a second stat would be a second authority over the number the
resolver reads. What keeps a club out of a hunt and a spear out of a raid is the kit's `jobs` list.
`EquipmentConfig::warrior_profile` is the seam, composing onto the same `person` roster row
`hunter_profile_*` does — and only the **warrior contingent** is armed: the exposed populace stays at
`attack 0` whatever the band carries, which is the whole reason it is a separate contingent.

Equipped **6** against the bare hand's **1**, well under the spear's 20: a raid is people fighting
animals at the camp with whatever is by the fire, not a hunting party that chose its ground. **This is
the one place the shipped opening improves** — a start-kitted band defends a predator raid at 6 where
it used to defend at 1 — and Predators Phase 1b is explicitly a placeholder resolver, so the raid
tuning is the right place to absorb it.

> **A mass-bounded weapon in a Scout or Warrior kit is REJECTED at validate.** `warrior_profile`
> resolves at `Quarry::Any`, so a bounded weapon would count *everywhere* — a snare rated to hold a
> hare would arm the camp against a wolf pack. That is `config-loading.md`'s "looks live but isn't" in
> its worst direction: the bound parses, validates, and is then ignored by the one resolver that reads
> it. The twin of the hunt default's own quarry-blindness check, and pinned by
> `a_band_wide_kit_may_not_carry_a_mass_bounded_weapon`.

**An EFFECT names the value a stat TAKES — never a delta, never a multiplier stacking on something
else.** `EquipmentEffect` has no representation for a taper, which is what makes "flat until expiry,
then a step down" structural rather than a rule someone has to remember.

**Which SIDE an effect declares is one-home-per-fact showing through**, not free choice: the other
side already had a home and keeps it. `spears` declares the **equipped** `attack` because the bare
hand's `1.0` is `creatures.json`'s `person` row; `hurdles` and `wayfinding` declare the
**unequipped** side because their equipped values live elsewhere (the sled's tier and
`labor_config.scout.vantage_range`). **The two CARRIES flipped when quality tiers landed** — see
"Quality tiers" below.

## Quality tiers — what the MATERIAL bought

An item's `effects` and `starting_durability` moved under a **`tiers`** list. **What is SHARED stays
on the item** (`wear`, `dispersion`, `exposure`, the unequipped side of a rate, `bounds_craft`);
**what the MATERIAL buys sits on the tier** (`starting_durability`, `attack`, the carry rates, a
tool's craft stats).

- **A tier is an AGE, and the vocabulary is shared across items.** Every item's opening tier is
  **`plain`** — the bone, hide and fibre gear a band starts with — and the ages stack beside it in
  order: **`flint`** today on the three items stone can make, `bronze` the day metal lands, so the
  ladder is gated once (*"bronze needs Smithing"*) rather than per item.
- **`tiers[0]` is the default** — what a spawn stocks, what every reference rate resolves through,
  and the one tier `validate` forbids a `requires_knowledge` on. **The ORDER is the model**: the list
  is a `Vec`, not a map.
- ⛔ **WHICH TIER A CRAFT MAKES IS THE RECIPE'S TO SAY** (`RecipeOutput::tier`,
  `crafting.md` → "A RECIPE NAMES THE TIER IT MAKES"), and `validate_against` makes the declaration
  **mandatory** on any item with more than one tier. `ItemDefinition::craftable_tier` — *the best
  tier the faction knows* — survives as the fallback for a single-tier item and as the mechanism a
  knowledge-gated tier will need; it is not what resolves `spears` any more.
- **`plain` WAS CALLED `flint` UNTIL ISSUE #736, and NOT ONE VALUE MOVED.** The old name was a
  naming lie — every one of those tiers is made of bone, hide or fibre — and it became unusable the
  moment a real knapped tier existed. Grep it in tests and fixtures, not only in config.
- **THE FLINT TIER IS HARDER-HITTING AND BRITTLE, and the brittleness is the point.** `spears` 26
  attack against `plain`'s 20, `clubs` 9 against 6, `hoes` 0.7 `build_work` against 0.5 — all at
  `starting_durability` **70** against 100, so a flint spear takes 175 strikes where a plain one
  takes 250. **This is the first use of *"durability and performance are ORTHOGONAL axes"***: a
  straight upgrade retires the bone path one rung up, and a brittle one keeps both alive permanently.
  The two **road tools** deliberately gained no second tier — only their recipe's working end changed
  from bone to stone.
- **Still no bronze row.** An unreachable tier is dead content
  `SubsistenceSection.equipmentConfigJson` publishes to the Workbench, and metal has no producer;
  `flint` ships because stone has one *and* the book carries a recipe that makes it. A
  **knowledge-gated** tier is still covered by a **fixture** only
  (`a_tier_switches_an_items_attack_without_touching_its_shared_effects`), the same treatment
  `materials.json`'s `varieties` get — nothing shipped declares `requires_knowledge`, because the
  stone path is open on turn one and *doing* it is what teaches Knapping.
- **A mass bound rides with the effect it bounds**, so `traps`' `max_body_mass` sits on its tier's
  `attack` rather than on the item. The design lists the bounds as shared, and this is the deliberate
  departure: an effect with a bound but **no value** is not representable — an effect names the value
  a stat takes — so a second tier of the passive device restates its bound, and `validate_mass_bounds`
  still checks it. A **grade** that replaces such an effect must restate the bounds verbatim
  (`recipes_config::validate_grades_against_item`), or an excellent snare would quietly become a mammoth
  trap.

### THE EQUIPPED CARRY RATES CAME OUT OF `labor_config.json` — the number moved, the key did not

`labor_config.json`'s `forage.per_worker_biomass_capacity` is the forage **no-equipment baseline**
now (`1.6`, the value the baskets used to declare as their `unequipped` side); the hunt's (`12.0`)
was `hunt.per_worker_biomass_capacity` until #1074 deleted it, and is now the porter carrier's lift
(`carry::per_worker_carry`, `band-carry.md`); the sled's and the baskets' own `plain` tiers declare the equipped `40.0`
and `8.0`. The keys' **role** changed and their names did not, deliberately: every caller hands them
to `EquipmentConfig::{hunt,forage}_per_worker_biomass_capacity`, whose argument is the fallback
either way, so a rename would churn ~40 call sites to say the same thing.

> **The trap is a READOUT quoting `labor_config`'s number as "what a worker collects".** It is `12`
> where the game collects `40`. Every surface with **no band to resolve a tier against** must go
> through **`EquipmentConfig::equipped_reference(stat, baseline)`**, which reads the item table's
> default tier. The re-pointed readers are:
>
> | reader | now resolves |
> |---|---|
> | `snapshot/subsistence.rs` — a herd row's `hunt_forecast` and `HerdTelemetryState::per_worker_biomass` | `equipped_reference(HuntCarry)`, threaded in as `HerdSnapshotInputs::equipped_haul_rate` (the struct's `labor` field is **gone**, so nothing there can reach the baseline by accident) |
> | `snapshot/subsistence.rs` — a `ForagePatchState`'s forecast and `per_worker_biomass` | `equipped_reference(ForageCarry)`, threaded into `snapshot_forage_patches` |
> | ~~`systems/labor.rs` — a rung-3 **Field**'s managed collection cap~~ | **RETIRED, and the row is corrected rather than deleted so the claim is not re-derived.** It read *"`managed_per_worker_yield` / `_fodder` / `_trade`, `field_harvest_biomass` → `equipped_reference(ForageCarry)`"*. The whole rung-3 managed harvest went with `docs/plan_standing_upkeep.md` §4.10 (`forage.rs` → "RETIRED: `managed_per_worker_yield`"); **a Field is worker-capped through the ordinary `forage_take` path**, band-resolved like every other rung, so there is no band-less cap left to thread |
> | `systems/expeditions.rs` — `hunt_per_worker_provisions`, the expedition **outfit** lever on `PopulationCohortState` | `equipped_reference(HuntCarry)`, resolved at the capture site |
> | `systems/expeditions.rs` — `expedition_take_provisions` | takes a **resolved** haul tier rather than a `LaborConfig`, so it cannot reach for the key at all |
>
> Everything else was already passing the argument into an `EquipmentConfig` resolver, so it needed
> **no change** — it was handed the equipped rate and is now handed the baseline, and the resolver's
> answer is the same either way.

**A pen reads the hunt haul's rate — because it reads the hunt haul's STAT.** This paragraph used to
say *"`pen_carry` still shares the hunt haul's rate… `EquipmentStat::shares_equipped_rate_with` links
`PenCarry → HuntCarry`"*. `PenCarry` was the mechanism's only user and both went with issue #543: a
pen is collected on `HuntCarry` itself, so there is no second stat to keep in step and
`equipped_reference` resolves each stat against its own declaration. See "Carry is carry" above.

## One item, one job

The pairing is **physical**, which is the whole of §4.8's correction:

**A carcass is one lumpy object you drag out whole**, so a container does not help you move a deer —
a sled does. **Berries are the opposite**: loose, divisible, bounded entirely by what you can hold,
which is exactly what a basket fixes. The minimal TOE shipped with *one* carry kit, called baskets,
raising the **hunt's** haul — backwards on the physics, and it left `forage.per_worker_biomass_capacity`
untouched by any kit at all. The three-kit split is that correction, not new scope.

**The two carries want different SHAPES.** Forage is **containment**-bound — a handful against a
basketful — so its ratio is large (the baskets' tier `8.0` against the `1.6` baseline, exactly a
fifth). The hunt is **transport**-bound — a sledless party can always drag *something* — so its ratio
is smaller (the sled's tier `40.0` against `12.0`, under a third). Pinned as an ordering *between the ratios* by
`losing_your_baskets_costs_proportionally_more_than_losing_your_sled`.

## The `expedition` job — one kit, EVERY way a ranging party keeps itself going

`KitJob::Expedition` is the ninth job, and the shipped `ranging` kit is the only roster entry that
carries gear for more than one activity at a time: `spears`, `sled`, `baskets` **and** `wayfinding` —
the two ways it feeds itself, plus the reach it does its actual job with.

**That is not a hole in "one item, one job" above.** Every item still declares exactly one stat and
serves exactly one activity — the sled cannot reach `forage_carry` and the baskets cannot reach
`hunt_carry`. What differs is **who is holding them**. A resident band's hunters and gatherers are
different people on different labour rows, so one kit per row is the honest split. A *detached
provisioned party* is **one crew** that gathers off a stand on one turn and takes a passing animal on
the next, and the two things it can do to feed itself are not two crews to equip separately.

**Which parties are on this job.** The **provisioned** missions — `ExpeditionMission::Scout` and
`Trade`. They walk out with a larder, drain `provision_upkeep_per_worker` every turn, and are the only
parties in the game that must replace what they eat while out of contact with their band
(`expeditions.md` → "Gather first, then hunt"). **A raid is not**: `Hunt` and denial parties live off
their kills, pay no upkeep, and resolve their kit off the **quarry's** derived default
(`fauna::quarry_default_hunt_kit`), so they stay on `KitJob::Hunt`.

**It is not a "does everything" kit, because coverage arms each item independently.** A party of ten
carrying four sleds and six baskets hauls at the sled tier on four crews and by hand on six, and
gathers at the basket tier on six and by hand on four ("The partly-equipped party"). A partly
equipped ranging party is therefore a real, modelled and ordinary state rather than a boolean, and the
four items wear on four different quanta — `strike`, `biomass_hauled`, `biomass_gathered`,
`tile_revealed` — so each runs down only for the work it actually did.

### `wayfinding` IS the fourth item, and it had to earn the place

It was **left out** when this kit was created, and that was right at the time: an expedition's
observation radius was the flat `expedition_config.json` → `observe_sight_range` and read no kit at
all, so the item would have been a thing in the party's hands that does nothing —
`config-loading.md`'s "looks live but isn't" in the one place a player would most reasonably expect it
to work.

**Making the radius kit-aware is what earned it the slot.** `observe_sight_range` is now the
*equipped* tier of `EquipmentStat::ExpeditionSightRange` and ships `9`; the item declares the bare
`6.0`, which is what that lever used to be flatly. So the fourth item buys **three tiles of reach**
and pays for them in durability, and a bare party sees exactly what it always saw — **nothing
regresses; it is pure upside for carrying the gear.** The full rationale, the charge site and the
turn-clock guard are in `expeditions.md` → "A party's reach is its KIT's".

### Two sight stats, one item — and they must not be collapsed

`wayfinding` declares `scout_vantage_range` **and** `expedition_sight_range`, which is legal (the
at-most-one-*item*-per-two-sided-stat rule is per stat) and necessary. The next reader will want to
collapse them; here is why that cannot work.

`rate_tier` takes the **equipped** side from the caller's baseline and the **unequipped** side from
the item, and an item declares **one** unequipped side per stat. Reusing `ScoutVantageRange` for a
party would therefore drag a bare-handed *party* down to the vantage's bare `1.0`. That is wrong:
`observe_sight_range`'s own doc says it matches the band base sight, and **a band standing still sees
that far with no gear at all**. The party is the same people with the same eyes — what the gear buys
is reach *beyond* unaided sight, never the ability to see at all.

A posted vantage (one or two people on a hilltop, equipped range 2) and a whole ranging party are two
different observers with two different **bare** values. Two observers, two bare values, two stats.

### A ranging kit MAY carry a mass-bounded weapon — and the band-wide rejection must not grow

`validate_warrior_kits_have_no_quarry` rejects a mass-bounded `attack` in a **Warrior or Scout** kit
because those roles resolve at `Quarry::Any`: there is nothing on the other side of that fight with a
`body_mass` to test the bound against, so the bound would be written, validated and then ignored.

**`KitJob::Expedition` is not in that list and must not be added.** A ranging party's roadside kill
resolves `PartyResolution::party_against(Quarry::Mass(..))` off the herd it actually met, exactly as a
hunt row does — so a snare in a ranging kit resolves *correctly* rather than counting everywhere. The
call site carries the same note, because the natural next edit is to "fix" the omission.

## Dispersion, exposure and reach — the three multipliers

All three are **neutral at `1.0`**, so an item declaring none of them is priced exactly as it was
before the effects model existed.

> **`1` has to be spelled out THREE TIMES on the wire, once per defaulting mechanism, and they have
> no compiler relationship to each other.** `KitOptionState`'s `dispersion` / `exposure` and
> `HerdTelemetryState`'s `stay_fraction` are each reachable through the FlatBuffers schema's `= 1`,
> `serde`'s missing-field default, and the Rust `Default` impl — and a bare `#[serde(default)]` or a
> `#[derive(Default)]` answers **`0`**, which on two of them is wrong *in the reassuring direction*:
> `dispersion 0` says the party scares nothing and `exposure 0` says nobody can be hurt, i.e. a field
> that failed to arrive would hand every kit the passive device's entire advantage. Hence the named
> `multiplier_neutral()` helper and the hand-written `Default` impls in
> `sim_schema/src/state/subsistence.rs`, and
> `the_retreat_and_hazard_multipliers_are_neutral_at_one_on_every_defaulting_path`, which pins all
> three doors and is sabotage-verified to fail on each alone.
>
> **`attack_min_body_mass` / `attack_max_body_mass` are the deliberate exception**: `0` is their
> *sentinel* for "unbounded", it is their schema default too, and it is what every weapon but the
> passive device ships. A sweep that "fixed" them to `1.0` would silently bound every weapon at 1 kg,
> so the same test pins them at `0`.

- **`dispersion` multiplies the QUARRY'S OWN `wariness`** at the retreat:
  `effective_wariness = clamp(wariness × dispersion, 0, 1)`, and `stayers = engaged × (1 −
  effective_wariness)`. A trap ships `0` — nothing breaks off at contact.

  **A multiplier rather than a subtraction, so the SPECIES decides how much a noisy approach costs.**
  At `wariness 0.85` a gazelle loses almost its whole engagement to one; at `0.10` a mammoth barely
  notices. That is what lets a single spear line scatter a warren and *contain* a mammoth with no
  per-target authoring — **and it is why equipment needs no size-class or "targets" axis at all**.
  `wariness 0` is already an exact identity in the retreat (no draw is made), so `dispersion 0` lands
  in a regime the sim has always had.

  **Every retreat resolves through `fauna::HuntingParty::stayers` (drawn) or
  `HuntingParty::stay_fraction` (closed), never the bare `fauna::animals_that_stay` /
  `fauna::stay_fraction` with a species' `wariness`** — that pair is the primitive the party methods
  are built on, and calling it directly is how the kit's `dispersion` gets dropped. It was dropped, on
  both take paths at once (`systems::hunt_take` and `systems::expeditions::expedition_take_biomass`),
  which charged a trapping party the full retreat while the forecast beside it
  (`fauna::forecast_production_and_take_at`) and the kit picker
  (`fauna::per_hunter_take_biomass`, which is how a Rabbit Warren publishes `trapping` as its default)
  both kept the trap's stand-off. The whole ~4× advantage this section describes was quoted and never
  paid. Since the retreat also sizes the crew (`fauna.md` → "THE RETREAT PRICES THE CREW"), a
  bare-wariness take now puts three readouts at odds instead of two.
- **`engage_multiplier` multiplies the species' `engage_rate`** — how many animals one hunter reaches.
  **This is the term that binds on light game**, where `attack` buys nothing because there is no
  `defense` to clear, and it is why a trap raises reach rather than damage.
- **`exposure` multiplies the hunt's baseline injury hazard** (`fauna::hunt_injuries`). `0` is a
  stand-off instrument: it wears out **instead of** its user getting hurt, which is the trade rather
  than a free lunch.

### Snares, nets and weirs are ONE item, and it wins by not being seen

**At this game's abstraction they are one thing**: something you set down, walk away from, and come
back to. Whether a device holds one animal or a whole run, and whether it is discriminate, is detail
the game never surfaces — and two items separated by numbers that mean nothing would be worse than
one honest one. So `traps` is *the passive device*, and a "net" is not a second item.

**Its whole advantage is `dispersion 0`.** It is not there to be seen, so nothing bolts and the party
keeps everything it reaches. Against a Rabbit Warren at `wariness 0.75` a spear party loses three
animals in four to the retreat and this loses none — that *is* the 50 → 200 gap, measured.

**Its `attack` is the spear's own number, and that is the point.** At 0.13–0.67 kg the weapon is not
what is scarce, so the device must not win by hitting harder. `max_body_mass` is what keeps it off
everything else.

**There is no reach multiplier, and its removal was measured rather than assumed.** A `×4` was
authored on this item and turned out inert: the fight binds before reach does on every small-game row
(reach per worker `engage_rate × mult` against fight per worker `attack / durability` is 40 vs 10 on a
rabbit, 60 vs 10 on a catfish), so it changed no outcome anywhere. **`EquipmentStat::EngageMultiplier`
was deleted outright** rather than shipped neutral — a lever with no reader is what `fauna.md` already
flags for removal on the `follow.*` keys.

**It was invented for a premise that turned out false** — *"small game has no `defense`, so `attack`
buys nothing and reach must be what binds"* — and both halves are wrong: at `defense 0` the gate *is*
the attack, and reach never binds there anyway. **It is not a combined-arms mechanism.** The thing it
superficially resembles — an archer loosing at quarry it cannot close with — is `RangeBand` on the
combat resolver, already reserved for the ranged pre-phase (#501). Re-add a reach stat the day
something genuinely raises reach (dogs, a drive), with its own justification and its own test.

Measured per turn at 20 hunters, and pinned across **every** small-game row by
`hunt_fight::the_passive_device_beats_spears_on_every_small_game_row_and_takes_no_large_game`:

| quarry | body mass | `big_game` | `trapping` |
|---|---|---|---|
| Wild Fowl | 0.13 | 70 | **200** |
| Rabbit Warren | 0.27 | 50 | **200** |
| Forest Grouse | 0.47 | 64 | **133** |
| Snow Hare Warren | 0.60 | 50 | **133** |
| Silt Catfish | 0.67 | 180 | **200** |
| Desert Gazelle and everything above | ≥ 3.3 | wins | **0** |

**Silt Catfish is the row that found the tuning bug.** `engage_rate 15` and `wariness 0.40` make it
the easiest small game to spear, so it is where a device tuned only against rabbits quietly comes
second — which is why the test sweeps all five rather than one.

### An effect can be bounded by the quarry's BODY MASS

**`dispersion` alone does not make traps small-game-only, and believing it did shipped a bug.**
Dispersion answers *does the animal bolt before you reach it*; it says nothing about *what a snare can
physically hold*. Traps shipped with a flat `attack 8`, which cleared a Red Deer's `defense 1` exactly
as it cleared a rabbit's `0`, and a trap line quietly became a universal upgrade.

An effect may therefore carry **`min_body_mass` / `max_body_mass`**, and `traps` ships `max 1.0`.
Above the bound the item grants **nothing**, the party falls back to the bare hand's `attack 1`, and
`max(0, 1 − defense)` is the **existing gate** refusing the hunt — there is no "you cannot trap that"
branch anywhere.

**It reads `body_mass`, which the roster already authors — not a size CATEGORY.** A `size_class` here
would be a second authority to drift from the masses, exactly as `dispersion` reads `wariness` rather
than a "jumpy" flag. The roster separates cleanly, which is why one number does it: every `defense 0`
row is `0.13..=0.67` and the next species up is a Desert Gazelle at `3.3`, so **any** ceiling in that
gap behaves identically.

`min_body_mass` is the same field's other end — a bow is poor against something small and fast — and
is reserved for #501. Nothing ships one.

**Only `attack` is resolved against a quarry, and a bound on any other stat is REJECTED at validate**
rather than silently ignored (`config-loading.md`'s "looks live but isn't").

**Two named resolvers, so a take path cannot get the display answer by leaving an argument off:**
`hunter_profile_against(…, body_mass)` is the only form a take or forecast may use;
`hunter_profile_unbounded` is *"the best this kit can do against something"* and is for surfaces with
no target — the published kit roster and a band's own `hunterAttack` row.

**And a third resolver answers WHICH ITEM the attack came from**: `EquipmentConfig::attack_item_id`,
the same best-of-the-live-items fold kept to the id rather than the value (`"spears"` on `big_game`,
`"traps"` on `trapping`, `None` when nothing live in the kit declares one). It exists because a
readout that has to **name** the weapon cannot work it out downstream — a kit is a set of item ids
and nothing in it says which of `{spears, sled}` is the thing you kill with, which is precisely the
knowledge the effects table keeps out of call sites, and `KitRoster.gd` is forbidden to re-derive.
Its one consumer is the crew-take reply's `weapon_item_id` (`fauna.md` → "AND THE REPLY SAYS WHICH OF
THE TWO STOPPED IT"). It is asked **unbounded**, so a trapping party still names `traps` against an
aurochs: *which item is the weapon* is a fact about the kit, and *whether it reaches this quarry* is
the party's own resolved attack, answered separately by `fauna::hunt_armed_crew`.

> **The hunt job's DEFAULT kit must carry no mass-bounded attack, and `validate` enforces it.**
> `default_kits.hunt` is what this file answers wherever there is **no quarry to test a bound
> against**: a band's own `hunterAttack` row, `HuntingParty::builtin_equipped`, and a herd whose
> species the roster cannot resolve, all of which go through `hunter_profile_unbounded`. A bounded
> weapon there would be counted *everywhere* — the twin of the band-wide-kit check above, and
> `config-loading.md`'s "looks live but isn't" in its most reassuring direction.
>
> **A bounded kit may still be a QUARRY's default**, because that resolution passes the animal's own
> `body_mass` — which is exactly what makes `trapping` legal there and illegal here. The check's
> *original* reason was narrower and is retired: `snapshot/capture.rs` used to build one unbounded
> party for every herd, and it now resolves per species (see "Which kit a QUARRY wants is DERIVED").
>
> **The forecast query does not need this guarantee and does not rely on it either**: it has a quarry,
> so it resolves `hunter_profile_against(.., herd.body_mass)` and a trapping party sent after a
> mammoth is quoted the bare hand's attack — the gate refusing the raid, which is the same answer the
> take will give.

### A kit resolves a multiplier as the MAX of what its LIVE items DECLARE

Two clauses, both load-bearing, both in `KitChoice::multiplier`:

1. **Only declared values participate.** An item that says nothing about a stat contributes nothing —
   *not* the neutral `1.0`. Without that clause a **sled**, carry gear nobody approaches an animal
   with, would drag a trapping party's dispersion back to `1.0` simply by being in the kit, and traps
   would never work.
2. **The MAXIMUM, not the minimum**, for the stats that describe *how the party hunts*. If you are
   also running up and throwing spears you are scaring the herd and you are in reach of it, however
   many traps you also set.

**This is why `spears` declares `dispersion 1.0` and `exposure 1.0` explicitly although both are the
neutral value.** The declaration is what makes a hypothetical spears-and-traps kit resolve to *loud
and exposed* instead of inheriting the trap's stand-off for free. Nothing shipped pairs them today;
the declaration keeps the answer right the day something does.

**Combined arms — two weapons genuinely in play at once — is NOT this.** It is issue **#501** under
the **#500** Combat engine arc, and it needs the resolver's reserved ranged pre-phase, wound-driven
degradation and per-item hit chance. None of it is required for anything above.

**The sledless hunt needs no new mechanic.** The sled raises a **posted** party's carry — its
kill-stop (`fauna::animals_the_pack_seats`) and its haul — so a sledless posted party kills and
ferries less. A **camp kill** (within `band_work_range`) hauls nothing: no carry cap on its count, no
sled wear, and every hunt keeps its whole kill — see "A camp kill is not carry-bound" below.

## Weapons are wielded by a role — the `wield` block (battles, `docs/plan_battles.md`)

An item may carry a **`wield`** block, keyed by wielder (`KitJob::WIELDERS` = `warrior`, `militia`),
each `{ attack, defense }`. **Absent = no weapon in a battle.** It is what a weapon is worth in that
wielder's hands (a spear is full strength to an army fighter and `12` to a militiaman), so the number
lives with the weapon and nothing in code names one; `EquipmentConfig::weapons_for(wielder)` lists the
weapons a wielder may hold. `EquipmentStat::Defense` names the stat a wielder blocks with (no neutral,
no unequipped side - the bare hand's defence is the `person` roster row's, like `attack`).

- `KitJob::Militia` is a wielder, not a labor row: `default_kits.militia` is `none`, and `none` lists it.
- **A tier may carry its own `wield` block** (`EquipmentTier.wield`), so a flint club can differ from a bone one in a
  wielder's hands; the item-level block is the fallback. The muster reads it through one function,
  `EquipmentConfig::wield_profile(item, tier, wielder)`. Shipped tiers repeat the item values.
- Shipped: spears warrior `20 / 2.8`, militia `12 / 2.8`; clubs warrior `6 / 2.0`, militia `3 / 1.5`. Defences
  stay under the wolf's attack `3` so wolves can still hurt defenders. Opening values, playtest levers.
- `validate` rejects a `wield` job outside `KitJob::WIELDERS` and a non-finite or negative value; an unknown
  job token fails at parse.
- **The Warrior row names no kit**: `assign_labor` refuses one by name. The warrior kit (`clubs`),
  `KitJob::Warrior` and `default_kits.warrior` stay until the battle system replaces the predator-raid
  resolver that still reads them.

## Config files

| File | Purpose |
|---|---|
| `src/data/equipment.json` | **The TOE** (loader `equipment_config.rs`, env override `EQUIPMENT_CONFIG_PATH`, validated inside `from_json_str` so every load path is covered). Two blocks plus one scalar. **`items`** — a map of id → `{ display_name, wear: { per, amount }, effects: [...], bounds_craft?, tiers: [...] }`. **`singular_name` / `plural_name` are the item's two counted forms** (`spear` / `spears`, `carpenter's bench` / `carpenter's benches`), required and non-blank, hand-written per item because the roster's headings mix plural and singular and some plurals are irregular, so a sentence that counts the item ("Short 2 sleds") cannot derive them; they ride to the client inside `equipment_config_json`. **`display_name` is the item's player-facing name** (`Spears`, `Antler billet`) and is required — it is the name every recipe for the item shares, read through `EquipmentConfig::item_display_name` (`crafting.md` → "AN ITEM OWNS ITS NAME"); a tier carries none. **What is SHARED sits on the item and what the MATERIAL bought sits on a TIER** — `effects` here carries the multipliers and the *unequipped* side of a rate; each **tier** is `{ id, starting_durability, requires_knowledge?, effects }` and carries `attack` (with its mass bounds), the carry rates and a tool's craft stats. `stat` is one of `attack` / `hunt_carry` / `forage_carry` / `forage_hold` / `build_work` / `deposit_take` / `scout_vantage_range` / `expedition_sight_range` / `dispersion` / `exposure` / `craft_speed` / `craft_quality_ceiling` / `craft_material_efficiency`; a **`build_work`** or **`deposit_take`** effect additionally carries **`branch`** (a ladder branch id) and an optional **`rung`**, REQUIRED (the branch) there and rejected everywhere else; `per` is `strike` / `biomass_hauled` / `biomass_gathered` / `biomass_collected` / `tile_revealed` / `item_crafted` / `build_progress` / `upkeep_work` / `deposit_taken` — **there is no `turn` variant, and that is `docs/plan_denial_raid.md` §1.2 enforced by the type**. An item may also carry **`bounds_craft`**, which makes it a **bench tool** (`crafting.md`), and **`workers_per_unit`** (serde default **1**, `validate` rejects `0`) — how many people one unit of it takes to use, the divisor `coverage` arms a party with. **Every item's opening tier is `plain`, and `spears` / `clubs` / `hoes` carry a knapped `flint` beside it** (attack 26 / attack 9 / `build_work` 0.7, all at `starting_durability` **70** — see "Quality tiers"). The `plain` durabilities are the ones the game has always had: `spears` (100, 0.4/**blow** → 250 blows, `attack 20`), `sled` (100, 0.02/biomass hauled → 5000, `hunt_carry 40` — **which is what a PEN is collected on too**, see "Carry is carry" — **and** 0.04/biomass **butchered** off a pen → 2500, appended so the haul stays its headline; halved from the 0.08 the collected-equals-carried basis shipped with, because `killed_biomass ≥ carried` always), `baskets` (100, 0.04/biomass → 2500, `forage_carry 8`), `traps` (100, 0.2/**blow** → 500 — twice the spear's life per blow because a trap is *worked* rather than thrown, and on the **same quantum** so a trapping party cannot hunt for free), `crook` (100, 0.16/work unit built → 625 units ≈ **12.5 gardens**, **and** 0.16/work unit of keeping supplied — every dial carried across unchanged from the retired `hurdles` item, so the reclassification is pacing-neutral on gear), `hoes` (100, 0.16/work unit built → 625 units ≈ **12.5 gardens**, the crook's build rate mirrored), `wayfinding` (100, 0.05/tile first-seen → 2000 — charged from a posted vantage **and** from a ranging party's march, on the same quantum and the same 2000-tile life), `clubs` (100, 2.0/**blow** → 50 blows — the number is unretuned from its per-raid days and is the largest of the unretuned wear gaps), and the five **bench tools** `tanning_frame` / `loom` / `bone_awl` / `billet` / `carpenters_bench` (100, 4.0/item crafted → **25 items** each; each bounds a CRAFT and serves every material of it (`tanning_frame` tanning, `loom` weaving, `bone_awl` bone_working, `billet` knapping, `carpenters_bench` woodworking); the `billet` buys `craft_speed 1.8`, `craft_quality_ceiling 0.88` and `craft_material_efficiency` **0.95** — the *highest* of the four, because stone is the least scarce thing a bench works and the awl's 0.70 is what saving an order-of-magnitude scarcer bone is worth). The `carpenters_bench` buys `craft_speed` **1.8**, `craft_quality_ceiling` **0.88** and `craft_material_efficiency` **0.90**, with `starting_durability` 100. **Two tiers carry made materials**: `sled` `leather` and `traps` `corded`, each identical to `plain` except `starting_durability` **140** (made by `sled_leather` / `traps_cord`; the older recipes name `tier: "plain"`). **`kits`** — `{ id, display_name, jobs, uses }`, where `uses` names items and `jobs` is `hunt` / `forage` / `scout` / `warrior` / `agriculture` / `husbandry` / `builders` / `roadwork` / `expedition` / `extract` / `quarrywork`; plus `default_kits`, which names one per job, **`quarry_default_kit_margin`** (**0.25**) — how decisively a kit must beat `default_kits.hunt` on a species before it replaces it as that *quarry's* published default. Required, like every other key here. **`start_stock_fraction`** (**ships `0.0` — A SPAWNING BAND OWNS NOTHING**, see that section) — the multiple of a party's WORKER head count a spawn stocks of each item, `ceil(workers x this / workers_per_unit)`, **floored at one unit only where the fraction is positive**. `1.5` was the shipped value and is the one to restore to give equipment back: `1.0` arms exactly everybody and lets the **first break** disarm someone, so the half-again was the opening reserve. Required, no serde default. `validate` rejects non-finite or **negative** (it was `<= 0` until zero became a state somebody chose). And **`life_readout`** `{ warn_fraction 0.34, danger_fraction 0.10 }` — the two colour seams of the published `lifeSeverity`, as **fractions of one fresh unit's** quanta rather than absolute counts, because a spear's 250 blows and a sled's 5000 biomass are not comparable and one absolute would colour one of them permanently red. **Presentation only**: nothing in the sim branches on it (`crafting.md` → "the life meter is a fuel gauge"). And **`wear_forecast`** `{ window_turns 10 }` - how many turns of recorded wear the "coming up" craft suggestions average a rate over (`crafting.md` -> "Coming up"); required, `validate` rejects `0`. Nothing but the suggestion list reads it, and a longer window averages a hunt's lumpy strikes more honestly while lagging a change of staffing longer. **`validate` rejects**: an empty item table; **an item with a blank `display_name`**; a non-finite or `<= 0` wear amount or tier durability; an item with **no effects on itself or any tier** (it would wear out doing nothing); **an item with no tiers** (no durability — born dry); a **duplicate tier id**; a **knowledge gate on the first tier** (that one is what a spawn stocks and every reference rate resolves through, so it must ship known); a stat declared **twice within one layer** (`effect_entry` takes the first match, so the second is silently dead); a stat declared on **both the item and one of its tiers** (the tier wins, so the shared line would be dead config); an **`unequipped` side on a tier** (an unequipped value is what you get when the item is *not* there, which is true of every tier at once); a negative or non-finite effect value; a mass bound on any stat but `attack`, or an inverted one; **a `build_work` effect with no `branch`** (an unqualified build tool would serve BOTH food webs, so a hoe would speed a `Tame` and a bundle carrying both tools would double-count) **or a `branch` on any other stat** (nothing else is resolved against a web, so the qualifier would be silently ignored); **a mass-bounded `attack` on an item a Scout or Warrior kit uses**; **two items declaring the same two-sided rate** anywhere across their item and tier effects (`declared_tier` and `equipped_reference` both take the first match, so it would resolve alphabetically); a duplicate kit id; a kit listing no jobs; a default naming no roster entry or not covering its own job; a non-finite or negative `quarry_default_kit_margin`; a non-finite or **negative** `start_stock_fraction` (**`0.0` is accepted and is the shipped value** — it was `<= 0` until an unarmed spawn became a state somebody chose); a **`workers_per_unit` of `0`** (a unit no worker has to hold covers everyone, which is a division with no meaning); a **`life_readout`** seam outside `0..=1` or a `danger_fraction` not strictly below `warn_fraction` (the warn band would be unreachable, so one colour would simply never appear); and **a `uses` entry naming an item the table does not carry**. That last one is a DEBT, not a nicety — see below. **The bench tool's own rejections** (`validate_bench_tools`, every one of which is otherwise silent at runtime): a craft stat on an item with no `bounds_craft`; a craft stat declaring an `unequipped` side; two items bounding one craft; a tool that does not wear per `item_crafted`, **or a non-tool that does**; a tool declaring no craft stat at all; and **a kit naming a bench tool**. Plus, at the composition seam, `validate_against_materials` rejects a `bounds_craft` no material declares, **and a tier `requires_knowledge` naming a craft no material declares** — an authored tier that could never be earned is the `UnknownItem` debt in its most expensive direction. |
| `src/data/creatures.json` | The creatures roster — intrinsic `CombatStats` for non-fauna units. `person.combat.attack` (**1.0**) is the hunting kit's **unequipped** tier. See `combat.md` for the roster's role in the fight. |

### `UnknownItem` pays back a guarantee the model used to get for free

The retired `KitComponent` enum's three variants **were** the JSON block keys, so a roster naming a
component with no block **could not deserialize** — the invariant was carried by the type, at no
cost, on every load path. An item id is a `String`, so nothing stops a config naming `spearz`, and
the only thing between that file and a running sim is now `validate`'s `UnknownItem` check. A kit
that silently granted nothing and wore nothing is exactly the failure §4.8 corrects, so
`a_kit_using_an_item_that_does_not_exist_is_rejected` must not be deleted.

**Every number lives exactly once, and which file holds it follows from what it describes.** The
bare hand's `attack 1` is `creatures.json`'s `person` row; the **no-equipment** carry baselines
(`12` / `1.6`) are the porter carrier's lift (`expedition_config.json` `carry.carriers`, since #1074) and
`labor_config.json`'s `forage.per_worker_biomass_capacity`; the *equipped* rates
(`40` / `8`) and every `starting_durability` are on the item's own **tier**, because those are what
the material bought. A pen's rate is not a third carry number at all — it **is** `hunt_carry`, read
off the same tier by the same resolver ("Carry is carry").

**The BASKET is on `plan_early_game_labor`'s ~15–20-turn kit-duration clock; the two HUNT kits
overshoot it by ~3×.** Against the shipped ~17-worker band, gathering reaches 17 × 8 = 136 biomass a
turn, so 2500/136 ≈ **18.5 turns of baskets** — on target. Hunting Red Deer the band *engages* 17
animals a turn, but engaged is not killed: Red Deer ship `combat.wariness 0.65`, so the retreat leaves
**~5.95** of them (`~89` biomass) and the kits last 250/5.95 ≈ **42 turns of spears**, 5000/89 ≈ **56
turns of sled**. Both hunt figures are on the roster's authored wariness; computed at `wariness 0`
they read ≈15 / ≈20 instead, which is the term the retreat adds.

**The wear rates are NOT retuned for it.** Closing a 3× gap is a balance change against numbers the
hunt arc is still moving, and no balance pass has made it; `equipment.json`'s
`_comment_durability` says so at the dials.

## The three rules

1. **Two tiers, never a taper.** Performance is **flat until expiry**, then the role **steps down**.
   Durability and performance are deliberately **orthogonal axes** so the crafting economy can tune
   them independently, and nothing may scale a readout by remaining condition. Pinned by
   `the_durability_cliff_is_a_step_not_a_taper`, which sweeps wear across all three kits' lives at
   once and asserts each exported tier is *the same number* at every point below expiry. **Quality
   tier and craft grade are discrete and fixed at craft time**, so neither reintroduces one: a batch's
   tier decides what it grants and its wear decides only *whether* it still does.
2. **Wear is charged for USE, never for turns elapsed** (`docs/plan_denial_raid.md` §1.2 depends on
   it: a turn clock charges an idle march the same as a slaughter, which makes denial free). **Each
   JOB has its own quantum** (table above), and the **kit mask** is what keeps two jobs' gear apart
   where they share one (`strike`). Pinned by `wear_is_charged_for_work_not_for_turns_elapsed` —
   same world, same turn count, a scouting band loses exactly zero — by
   `the_sled_and_the_baskets_wear_on_different_quanta`, and by
   `each_kit_wears_on_a_use_quantum_of_its_own_job`, which asserts no hunt kit can reach the clubs.
3. **Start-stocked, and craftable since the bench landed.** Running dry was a one-way door for
   exactly as long as nothing could make a second spear; it is now the pull into a replenishment loop
   (`crafting.md`). **`BandEquipment::stock` is the one seam in the sim that ADDS condition**, and it
   is called from two kinds of place — a spawn, and `systems::deliver_bench_output`, which stocks at
   the top of the next turn what `systems::advance_crafting` parked on `BandBench::finished`. Every unequipped tier is still **absorbing on its own** (`a_kit_run_dry_stays_dry`,
   `baskets_run_dry_on_their_own_quantum_and_stay_dry`, both of which run worlds with an empty
   bench): nothing *decays* wear, nothing repairs a batch, and a band that makes nothing stays dry.

## ⛔ THE SPAWN GRANTS NOTHING — `start_stock_fraction` ships `0.0`, AND SO DOES THE STORE

Not fewer units: **none**, of every item some kit names — and **no material either**. The
per-material `start_stock` that used to seed `wood` and `stone` beside the kit is deleted, mechanism
and all (`crafting.md` → "Nothing is stocked at spawn").

**The outfitting window is the ONE source of opening gear and material** (`starting_loadout.rs`),
and there is no automatic grant of either anywhere in the sim.

> ### ⛔ A BAND IS STILL NEVER BARE-HANDED — THE WINDOW'S DEFAULT IS APPLIED AT CREATION
>
> This section read *"a spawning band owns nothing"*, and as a statement about what the **band
> holds** that is no longer true: `starting_loadout::outfit_band_with_defaults` commits the
> campaign's `kit_defaults` / `material_defaults` on every band the moment it exists — the opening
> band at Startup, a grant splinter at its split — through the same path a player's accepted order
> takes. A default that existed only as a client-side suggestion was lost the moment a player did not
> press *Set out* (`.claude/rules/core_sim/starting-loadout.md` → "A default is applied, never
> suggested"). What is unchanged is the **spawn**: no code path here grants anything, and the dial
> below still means *none*.
>
> ⛔ **AND AN APPLY IS A REPLACEMENT, SO THE DEFAULT OVERWRITES A STOCKED SPAWN.** On shipped config
> that is invisible — the fraction is `0.0`, so there is nothing to overwrite. Under
> `for_a_stocked_fixture` (below) it is not: the default rebuilds the ledger from the profile's three
> kits and clears the material store, so **a fixture whose subject is some other item has to declare
> its gear again after the world is built** rather than relying on the spawn. Several do, through a
> local `restock_the_fixture_band` helper over `BandEquipment::start_stocked_owned`.

**Setting the fraction to zero was not sufficient on its own, and that is the trap worth recording.**
`start_stock_units` ended `.max(1.0) as u32).max(1)` — a floor documented *"for the degenerate party
— a fixture with no workers still owns the item"* — so a `0.0` fraction still handed out **one unit
of every item**. The dial **read "none" and behaved "one of everything"**, which is a config that
lies in the direction nobody checks. The floor is gone, `validate` relaxed from `> 0` to `>= 0`, and
`BandEquipment::stock` already early-returns on a `count` of `0`, so a zero simply adds no batch.

**What did NOT change, deliberately:**

- **`BandEquipment::start_stocked`** still stocks `ONE_UNIT` of each item. It is the **reference
  ledger** — *which* kit supplies a stat, for `quarry_default_hunt_kit`, `kit_supplying` and the
  published roster — and that is a property of the roster, not of what a band happens to own. It must
  not move as a band wears its gear down, which is the same reason it was split from
  `start_stocked_owned` in the first place.
- **`start_stocked_items`** still lists the roster. The question *"which items could a spawn stock"*
  has not changed; only the count has.
- **`EquipmentConfig::for_a_stocked_fixture()`** and the `build_test_app` install of it — see below.
  Disarming the spawn is what a hundred fixtures had been silently inheriting, and that seam is what
  made them say so.

**What DID change beside the fraction: the material store.** It used to arrive holding a per-worker
pile of `wood` and `stone` seeded by `worldgen::start_stocked_materials`, off a `start_stock` block on
the material's own roster row. Both the block and the function are gone. Neither material has a
producer, so **the opening allocation is the only way a band ever holds either** — a paved tile
(20 stone) and a pen (6 hurdles = wood 24 + hide 3) are reachable exactly insofar as the player spent
points on them. That is a stated consequence of shipping the consumers ahead of forest foraging and
quarrying (issue #583), not an accident.

### The consequence is the design, not a side effect

A bare-handed party is the `creatures.json` `person` row's intrinsic **`attack 1`** against every
quarry's `defense`, so **hunting yields nothing at any crew size until a spear is crafted**. Gathering
still pays, at `labor_config`'s bare `per_worker_biomass_capacity` rather than a basket's — measured,
a wild whole-basket gather drops from `0.4617` to `0.0923` food/worker/turn.

**A pen is untouched by any of it**, and structurally: `animal:pen` has no fight stage
(`herd_fight_stage` → `None`) and `pen_is_a_larder` means carry does not bind, so a penned herd's take
reads neither `attack` nor a carry tier. The seven pens measure **bit-identical** armed and unarmed —
which is what makes a pen the one animal source an unequipped band can actually work.

**Do not soften it, add a fallback, or special-case the opening turns.** Earning the first kit is the
early game.

### A FIXTURE DECLARES THE GEAR IT NEEDS — `EquipmentConfig::for_a_stocked_fixture`

Disarming the spawn broke **113 tests at once**, and what that measured is not the change: it is that
each of those fixtures was **silently inheriting `start_stock_fraction` from shipped config**. A test
that means *"a band with working gear"* said so by saying **nothing**, so a tuning dial nobody thought
was a test input could move a hundred expected values. That is the defect the count exposed.

`EquipmentConfig::for_a_stocked_fixture()` is the declaration: the builtin roster at
[`FIXTURE_START_STOCK_FRACTION`] `1.5`, which reproduces the pre-change spawn **exactly** —
`ceil(workers × 1.5 / workers_per_unit)`, including the one-unit floor for the degenerate party of no
workers. `EquipmentConfigHandle::for_a_stocked_fixture()` is the same thing shaped for a test `App`.

- **`build_test_app` installs it**, exactly as it pins `HARNESS_MAP_SEED` and for the reason that pin
  already states: *when a test fails on the shipped world, the test was resting on luck.* One line in
  the shared builder fixed the majority; the rest are fixtures that hand-roll a `BandEquipment` and
  now name this config when they do.
- **It is not `#[cfg(test)]`, and cannot be.** The in-crate `#[cfg(test)]` modules and the `tests/`
  integration binaries both need it, and a `#[cfg(test)]` item is invisible to the second. One home
  beats two copies that drift. **Nothing in the sim calls it.**
- **Not one assertion or expected value moved.** A fixture stocking the gear it used to stock
  produces the number it used to produce, which is the whole test of whether the seam is faithful.

**The exception is a fixture whose SUBJECT is the shipped opening**, and there is exactly one:
`save_round_trip.rs`'s world builder inserts `EquipmentConfigHandle::default()` back, because a reload
goes through `build_headless_app` and loads what `equipment.json` ships — a stocked live world would
differ from its own reload in `equipment_config_json` and nothing else, which is a statement about the
two builders rather than about the save.

> **The floor is now a property of a POSITIVE fraction**, not of the arithmetic:
> `start_stock_units` short-circuits to `0` at or below `0.0` and floors at one unit above it. `ceil`
> already answers `1` for every positive product, so the only reading the old unconditional floor was
> load-bearing for is `workers == 0` — the degenerate party its own comment named. That is what lets
> the dial mean *none* at zero without changing what it meant anywhere in between.

## The band carries BATCHES, and an ABSENT ENTRY IS NOT OWNED

`components::BandEquipment` is a **`BTreeMap<String, Vec<EquipmentBatch>>`**, where an
`EquipmentBatch` is `{ count, tier, grade, wear }`. `BTreeMap` rather than `HashMap` so the checkpoint
and the wire serialize in a stable order — a rollback that reordered this would diff as a change
every frame — and a `Vec` inside it because batch order is insertion order, which is what makes
*"the most worn first, earliest batch on a tie"* a deterministic rule.

> ### THE ABSENT-ENTRY INVARIANT IS INVERTED. It used to read as a FULL item; it reads as NOT OWNED.
>
> That was correct for exactly as long as nothing could make a second spear. **Crafting can introduce
> an item a band has never had**, which the old reading made unrepresentable — so ownership is now
> the ordinary question, and *"does the band have one"* and *"has it any condition left"* are the
> single reading `has_condition` gives. `EquipmentConfig::live_bench_tool` used to be the one place
> that asked ownership honestly (nothing stocks a tool at spawn); this **generalises** it, and
> `BandEquipment::owns` is gone with the special case.
>
> **Every insert path therefore states the stock**, and this is the flip's load-bearing surface:
> `spawn_profile_population` (`systems/worldgen.rs`) and `sim_state.rs`'s restore. **A detached party
> is NOT an insert path any more**: its ledger is what `server::issue_party_kit` took off its home
> band (`band-carry.md`), so it never states a stock of its own. The restore, which carries `BandRecord::equipment`
> verbatim. All of them go through **`BandEquipment::start_stocked(config)`** — one unworn unit of
> every item some kit `uses` (`EquipmentConfig::start_stocked_items`; a bench tool can never appear
> there, because `validate` rejects a kit that names one). Pinned by
> `a_band_with_no_entry_for_an_item_resolves_the_unequipped_tier`, which asserts the empty ledger's
> bare tiers **and** the start-stocked ledger's equipped ones, so a sim that stopped resolving
> equipment at all could not pass it.
>
> **An absent COMPONENT is a different question and still reads as start-stocked.** `Default` is
> *owns nothing*; a band with no `BandEquipment` component at all has no ledger rather than an empty
> one, which is a hand-rolled fixture, and `advance_labor_allocation` / `advance_expeditions` /
> `snapshot/capture.rs` / **`snapshot/population.rs`** fall back to `start_stocked` there.
>
> **The publish site is on that list for a reason a reader will otherwise miss.** It is the only one
> of the four whose fallback is *observable* rather than arithmetic: a `Default` there publishes
> `kitItemConditions` at `count 0 / remaining 0`, every `equipmentBatches` row as `Never made` and
> bare-handed carry tiers, **while `advance_labor_allocation` pays that same band the equipped
> rate**. The four sites are one fact; a fifth reader must take the same fallback.

**A SPAWN STOCKS A PARTY'S WORTH — `ceil(workers × start_stock_fraction / workers_per_unit)`, never
below one unit.** A unit arms `workers_per_unit` people (see "The partly-equipped party" below), so
the `count: 1` this used to stock would arm exactly **one** hunter of the shipped ~17-worker band and
send sixteen out bare-handed. **The half-again is the opening reserve**: coverage counts units in
*usable condition*, so at a flat `1.0` the turn a spear retires the party goes out one hunter short —
the reserve is what buys the band the turns between its first break and its bench.

**One unit is still one item's `starting_durability`** — the life the game has always had, and
untouched by this: a batch of `count` holds `count × starting_durability`, so what a party's worth
buys is *people armed*, not a longer-lived spear. `BandEquipment::start_stocked` — the **fresh
reference ledger** every quarry-scoring and roster-quoting surface prices against — still stocks one
unit each and takes no head count, because those surfaces read liveness and a count there would be
noise. The three seams, and which question each answers:

| seam | stocks | who calls it |
|---|---|---|
| `start_stocked(config)` | one unit each, ungraded | the reference ledger: `kit_supplying`, `quarry_default_hunt_kit`, the published kit roster, a launch forecast |
| `start_stocked_for(config, workers)` | a party's worth, ungraded | **the absent-COMPONENT fallback** — `advance_labor_allocation`, `advance_expeditions`, `snapshot/capture.rs`; "no ledger" means *outfitted*, and one unit no longer says that |
| `start_stocked_owned(config, recipes, materials, workers)` | a party's worth, stamped with the anchor grade | a **spawn**: `spawn_profile_population` and both expedition-outfitting paths |

Pinned by `the_reference_ledger_is_one_unit_and_the_shipped_lives_are_unchanged` (the lives, against
the literal use counts this file records) and `a_spawned_band_arms_every_worker_and_keeps_a_reserve`
(coverage is uniform at the band's own head count, with strictly more units than people behind it).

**Ten spears made together wear together, and the stock runs out ONE BATCH AT A TIME.** A batch
carries one `wear` number, spending the unit currently in hand; crossing the tier's durability retires
that unit (`count -= 1`) and carries the remainder onto the next, so a batch of `count` holds
`count × starting_durability` of life. `wear_item` charges the **serving batch** — the most worn one
still live, earliest on a tie — and that is the same batch `EquipmentConfig::live_item` prices the
party at, so *what the party is priced at is what the party is spending*. A batch that runs out of
units is **removed**, which is what makes crafting a replenishment loop and *"turns left"* a real
readout rather than an average.

**A RETIRED UNIT LEAVES A TALLY BEHIND, and it is a readout, not gameplay.** `BandEquipment::retired`
counts the units of each item this band has worn out, incremented by `wear_item` — the one seam that
destroys a unit. It exists because an emptied batch is *removed*, so *"the sled broke"* and *"we have
never had a sled"* are the same empty ledger and are not the same sentence to a player
(`crafting.md` → "`Worn out` and `Never made` both read `count 0`"). **Nothing in the sim branches on
it and nothing may** — it must not become a repair discount. The checkpoint carries it for free,
because `BandRecord::equipment` clones the whole component.

**IDLE STOCK WEARS ONLY IN THE OPEN.** Use charges a batch only when it goes out. A unit nobody
holds this turn lies spare and **weathers**: `durability / gear_open_life_turns` of condition a
turn, at the durability of the tier lying spare (`BandEquipment::weather_open`, from the tail of the
issue order, the most worn issued first), not through the wear window, so the wear rate a forecast
reads never sees it. A unit under a storehouse's roof does not weather, so stockpiling ahead of a
hard season costs a roof (`logistics.md` -> "Goods left in the open wear out"). Pinned by
`wear_runs_the_stock_out_one_batch_at_a_time_and_idle_stock_does_not_rot` (use does not decay a
batch that did not go out) and `core_sim/tests/goods_weathering.rs`.

## The partly-equipped party — ten spears arm ten hunters, and the eleventh goes bare

**A party is no longer priced off the serving batch alone.** `EquipmentConfig::coverage(kit, workers,
wear)` is the one seam that divides a party's people by the gear it holds, and every unevenly-equipped
consumer reads it — the hunt, the raid, the haul, the assign-time seed and the in-flight ETA.

- **`ItemDefinition::workers_per_unit`** (serde default `1`, `validate` rejects `0`) is the item's own
  statement of how many people one unit takes. Every shipped item is `1`; the axis exists because a
  four-worker net is the first thing that is not, and **a unit needs its FULL crew** — ten workers and
  three four-worker nets crew two nets with eight people and leave two unequipped, never a third of a
  net. A **one-worker** item is exact rather than floored, deliberately: a forecast counts hunters in
  fractions (`hunt_engage_workers`), and flooring the common case would put the projection a whole
  person away from the take it is projecting.
- **The partition is by ITEM SET, and the shortfall is PER ITEM.** Each item covers a prefix of the
  party, so sorting the coverages and cutting at each distinct boundary yields runs holding identical
  gear: ten hunters with five spears and ten sleds is **two crews**, five on `{spears, sled}` and five
  on `{sled}`. A `Crew` carries the party's own `KitChoice` **narrowed to what that run holds** — the
  same kit with fewer things in it — which is what lets `hunter_profile_against`,
  `hunt_per_worker_biomass_capacity`, `exposure`, `dispersion` and `multiplier` all answer for a crew
  with **no new arm**.
- **A dead unit covers nobody** (`BandEquipment::live_units`), so the durability cliff now arrives one
  person at a time. That graded disarmament falls out of the counts rather than being laid on top.
- **`KitCoverage` never hands back an empty list for a party that exists** — a wholly bare party is
  one crew holding nothing — so no consumer needs a "no crews" branch. A party of *nobody* has no
  crews, and `KitCoverage::weighted_rate` answers such a coverage at the chosen kit's own rate, which
  is what every rate site answered before coverage existed and what keeps the crew inversions from
  dividing by zero.

### ⛔ ONE BAND, ONE SET OF GEAR — a row is cut from its SHARE of the ledger, not from the ledger

`coverage` reads the band's **whole** `BandEquipment`, so asking it once per work row hands every row
a full copy of the band's things. Reported from play: a band outfitted with 4 stalking + 4 trapping +
9 harvesting kits staffed two hunt rows, a Rabbit Warren and a Wild Fowl, both under the trap's
`max_body_mass` and so both resolving `trapping` — and **four traps armed four hunters on each row**.
Eight equipped hunters off four traps, nothing lost, and nothing anywhere saying the band was short.

**`EquipmentConfig::coverage_from_units(kit, workers, wear, units)` is the one implementation of the
crew cut**, and `coverage` is now `coverage_from_units` over the ledger — so the whole-ledger read is
the *special case* for a caller holding one party, not a second copy of the partition. The condition
predicate stays inside it, so a budget naming units of a worn-out item still arms nobody.

**The budget is per ITEM, and deliberately not per kit id.** The upkeep side groups its claims by kit
id (`keeping_rates`, `docs/plan_standing_upkeep.md` §2.7 — **both retired**; the pools group their
claims by `(pool, priority tier)` and settle per item now), which was enough there because no two
kits on one web share an item. The hunt roster is not so lucky: `big_game` and `trapping` both carry the
**sled**, so a kit-id grouping would still sled a full crew on each of two rows off one stock.

```text
need(row, item)  = row.claim ÷ workers_per_unit(item)       over the rows whose RESOLVED kit uses it
left             = floor(live_units(item) − reserved(item))
for tier in High, Normal, Low:
    if left >= Σ need over the tier: each row takes its need; left −= that sum
    else: quota = left × need ÷ Σ need; each row takes floor(quota), the units left go one each
          to the largest remainders (ties to the earlier row); left = 0
```

> #### ⛔ A ROW CLAIMS ONLY THE TAKE HANDS THAT WOULD TAKE SOMETHING WITH THE KIT
>
> `row.claim` is **not the head count** (`docs/plan_site_crews.md` §2.3,
> `core_sim/src/take_claims.rs`):
>
> ```text
> claim(row) = min(crew − planned_keep_hands(crew),  useful_take_hands(site, kit))
> ```
>
> - **`useful_take_hands`** is planned **as if equipped**, the keeping claim's step 1 on the take:
>   the room the row's floor leaves, over what ONE fully equipped hand takes of it
>   (`EquipmentConfig::one_equipped_hand`). Each web's own function answers it —
>   `forage::forage_useful_take_hands` (the patch's take room over one basketed gatherer's carry
>   this season), `fauna::hunt_useful_take_hands` (the take crew's carry and reach **and the
>   fight**: a spear fells `expected_damage_per_blow × lethality ÷ durability` bodies a
>   turn, and a party that cannot wound the quarry claims nothing) and
>   `extraction::deposit_useful_take_hands` (the reachable room over one equipped cutter's lift).
>   It reads the site and the band's gear, **never the crew**, which is what holds a claim — and
>   so the split — still while the player steps the crew.
> - **`planned_keep_hands`** is the prospective keeping split every quote already strikes
>   (`crew_keep_hands` / `extraction::crew_keep_hands`). A keeper carries the keeping tools.
>
> Played on a saved band: four baskets, a wild row of 2 and a kept row of 3 on a thin stand. By
> head count the raise to 4 moved a basket (`4 × 2 ÷ 6` floors the wild row to one) and lit its
> shortage mark; on claims the kept row asks for **1.8** baskets at every crew and the wild row keeps
> its 2. Pinned by
> `take_kit_claims::raising_a_row_past_its_sites_yield_moves_no_kit_off_the_row_beside_it`, which
> fails on the head-count claim.
>
> **ONE FUNCTION OF STATE, STRUCK BY EVERYONE — NO CACHE.** `take_claims::row_claims` is called by
> the turn before its settlement (`ProjectionStart::AfterRegrowth`) and by every between-turns
> surface regrow-first (`with_world_sources`, `BeforeRegrowth`): the capture, the assign-time seed,
> the compose-sheet query, the raid's warrior line. `item_budget` and `rows_excluding_source` take
> the claims as an argument, so no surface can settle on a head count. A brand-new row is settled on
> its real claim on the frame it is staffed. The prospective rows strike the asked crew's claim the
> same way: the hunt crew curve per crew size off its regrown quarry, the caravan pricing at the
> staffed crew, the extraction quote per crew. **A detached party** (the trip and denial sheets)
> claims its whole party: it takes the standing surplus until it is spent, so every raider is useful.
>
> **AND THE TAKE KIT IS SPREAD OVER THE TAKE HANDS.** Every take coverage — the turn's
> `crew_coverage`, the seed's, the curves', the caravan's, the extraction quote's, the capture's
> `kitWorkersHolding` — is struck over `crew − keep_hands`, never the whole crew. Spread over the
> keepers too, a kept row holding a kit for every take hand handed part of each to its keepers and
> took below the equipped rate. The extraction take's `cutting_share` scaling that compensated for it
> is retired. A felling crew of four keeping 0.67 hands now publishes `kitWorkersHolding` **3.33** with
> six sleds and six axes — the keepers hold none of the take kit.
>
> **On the wire, by item:** `LaborAssignment.kitToe[]{itemId, required, filled}` — per item, the units
> the row claimed beside the units it was settled. Short is `filled < required`; an absent list is a
> row that claims nothing. `kitWorkersHolding < workers` no longer means short, because unclaimed hands
> work bare by design. The builders' and Roadwork's per-item twin is `poolToe`; a site's
> **keeping** tools ride its own source row as `upkeepToe` (`intensification.md` → "The standing
> upkeep on the wire").

- **BY PRIORITY, then whole units by largest remainder** (`docs/plan_site_crews.md` §2.3,
  `BandItemBudget::settle`). A take kit's items settle **High rows in full first, then Normal, then
  Low** — the row's own `SourcePriority`, the mark its keeping claims and a pool's tools already
  settle at, so *"when something runs short, the band spends it on high priority first"* is one rule
  across every tool a band holds. Within a tier the stock cannot cover, whole units go by largest
  remainder on the rows' **claims** — the pro-rata rule, now in whole items, per tier, and on the
  hands that would use the kit.

  ⛔ **It was pro-rata by head count across every row, and the playtest is why it is not.** A High
  boar hunt of 4 and a Normal sheep hunt of 2 on the stalking kit, over five kits, read *"3 of 4"*
  on the boar and a fully kitted sheep hunt — the player's mark bought nothing. Settled by rank it
  reads **4 of 4** and **1 of 2**. The old argument — *"`SourcePriority` decides who sheds a worker;
  making it decide who gets the spears as well would be a lever nobody has asked for"* — was
  answered by the player asking for it. Pinned by
  `equipment_config::tests::a_take_kits_items_settle_high_first_whichever_row_comes_first` (both row
  orders), `::a_short_tier_splits_whole_units_by_largest_remainder` (the in-tier rule and its tie),
  and `kit_selection::a_high_row_is_armed_in_full_before_a_normal_row_whichever_comes_first` (the
  turn and the encoded `kitWorkersHolding`, both row orders).
- **Whole units, because a tool is carried by a person.** The live stock less what the pools were
  issued is floored before it is settled; the reservation is whole on the shipped settlement.
- **Each row is found by its SOURCE**, not by the head count it is asked with
  (`BandItemBudget::share_for_source` / `row_of`): a far row asked at the hunters present still reads
  the units its staffed crew was settled, and coverage clamps them against the people there.
- **Every row counts, the band-wide roles included — and the STANDING POOLS deliberately do
  NOT.** A Scout or Warrior row is an ordinary assignment holding ordinary head count, and its gear
  is as much the band's as the hunters' spears. A `builders` / `roadwork` row is filtered out
  entirely (`LaborTarget::is_standing_pool`), because a pool's tools are rationed by **its own
  settlement** (`settle_pool_tools`, `docs/plan_pool_toe.md` §2.2) rather than out of this budget.
  **A site crew's keeping is settled there too** (`docs/plan_site_crews.md` §2.3), and what it was
  issued is reserved off this budget before the take rows split it
  (`LaborAllocation::last_keeping_issued`).

  > ⛔ **PUTTING THEM BACK RATIONS ONE STOCK TWICE.** This bullet read *"and the STANDING POOLS
  > too"* for one arc, over `LaborAllocation::row_kit` — a seam that registered each pool's demand
  > here so the budget and the pool could not over-issue. Both are **retired**: the pools left this
  > budget and took their claims to the per-tool settlement, which is the one place a band's tools
  > are now divided. A row re-added here would be counted in the budget **and** bid in the
  > settlement, and six hoes would arm six builders and six keepers again — the exact defect that
  > seam existed to close, reopened from the other side.
- **An item nothing asks for is not rationed.** `demand == 0` means no budgeted row carries it, so
  the caller asking is the only claimant and gets the whole live stock. That is what keeps a detached
  **party** (empty allocation) reading exactly what the ledger-wide `coverage` gave it. See "A STANDING POOL'S KIT IS NOT
  STORED ON ITS ROW".
- **A band that is NOT short is bit-identical to the old reading**, because its every row's share
  still exceeds what its own people can hold and `min(from_units, from_people)` clamps it. That is
  the property `a_band_that_is_not_short_takes_exactly_what_each_row_would_take_alone` pins, paired
  with the scarce arm, since "two readings agree" is also what a dead mechanism reports.

`LaborAllocation::item_budget` builds it, and **every site holding the band's allocation cuts from
it**: `advance_labor_allocation`'s source-row loop (once per band, beside `band_kit`, for the same
reason — a row that read all of the ledger would arm its own crew off gear the row beside it is
already holding), `advance_predator_raids`' warrior line, and the capture's per-row coverages.

⛔ **THE STANDING POOLS AND THE SITE KEEPING ARE NOT ON THAT LIST, AND `keeping_rates` IS RETIRED.**
The builders' gear (`BuildersGear::for_source`) and the retired keeping pools (`keeping_rates`,
cutting per kit group) both used to draw here. Their tools — and each site crew's keeping tools —
come out of the one settlement now, one per item across every claim at once, so they neither
register demand against this budget nor cut a take from it. They are in one allocation or the other
and never both.

#### ⛔ A PROSPECTIVE ROW COMPETES EXACTLY AS A COMMITTED ONE DOES — THREE MORE READERS

The formula above prices a row that is *already staffed*, and the numbers a player decides on are
quoted before that. Every surface quoting a crew therefore cuts from the same share, or a band whose
two hunt rows reach for one stock of traps is promised a crew the turn cannot arm:

```text
rows(w) = the band's assignments EXCLUDING any existing one on THIS source,
          then the asked-about crew of `w` appended last at the source row's own Priority
units(w, item) = the appended row's settlement of `item` over rows(w)      (the rule above)
```

**The prospective row's rank is its source row's** (`LaborAllocation::priority_on`, the default
where the band works no row there), so the compose sheet quotes a High row armed ahead of the
Normal rows beside it. **A detached party's forecast** (the trip and denial sheets) carries no mark
and is settled at the default.

**The exclusion is the whole of it.** A forecast, a seed and a take all describe one crew on one
source, so leaving that source's own row in would count its head twice — once as itself, once as the
ask — and quote short of the take it predicts. `other_demand == 0` falls through to the whole live
stock, which is the *"an item nothing asks for is not rationed"* rule above and not a second one.
`LaborAllocation::rows_excluding_source` produces the other rows and
`BandItemBudget::with_prospective_row` chains the ask onto them, so there is one arithmetic and the
committed and prospective forms cannot drift; `kitted_rows` is the single spelling of *"a row's
resolved kit and its head count"* both budgets are built from.

| Reader | What it quotes | How the share reaches it |
|---|---|---|
| `bin/server.rs`'s `seed_source_yield` — **both** arms, forage and hunt | the row the assign command just committed | `set_assignment` has already landed the row, so the band's `LaborAllocation` *is* the post-assignment truth: plain `item_budget` + `share_for(workers, ..)`, the identical denominator next turn divides by |
| `forecast_query::resolve_ask` — the trip and denial sheets | a party nobody has committed | the queried source may or may not hold a row, so it is excluded and the asked-for party added |
| `fauna::hunt_crew_take_curve` / `hunt_armed_crew` | one row **per crew size** | `HuntCrewCurveInputs::other_rows` carries the rows and `curve_coverage` strikes the budget per crew |

**A CURVE RECOMPUTES THE SHARE PER CREW SIZE, AND THAT IS WHY IT TAKES ROWS RATHER THAN A BUDGET.**
At crew `w` the appended row's settlement depends on `w` beside the other rows' claims, and `w`
moves on every row of the curve — a budget struck once at one crew would misprice every other. `hunt_armed_crew` goes through the same
`curve_coverage`, because the plateau and the count that explains it are read at the same crew size
off the same share and a second spelling there is how *"max N workers useful"* comes to name a number
no row of the curve was built from. `snapshot::population`'s `assigned_hunt_useful_crew` is that same
producer on the Work board's `+` gate, so it hands over the band's allocation (`HuntCrewGear`) for the
rows beside the one it is pricing.

**A DETACHED EXPEDITION IS DELIBERATELY OUTSIDE ALL OF IT.** A launched party carries its own wear
ledger and works no source rows, so it is not a resident band's row and is not rationed against one —
the empty-allocation case the third rule above already answers.

The invariant the three surfaces are held to is that a row rationed to half a shared ledger reads
**exactly** what a band owning only that half reads, which is the one claim their three different
units can all state: `bin/server.rs`'s
`a_forecast_a_seed_and_a_take_are_cut_from_one_share_of_the_bands_gear` (seed, take and crew-take
curve) and `a_trip_forecast_is_priced_at_the_asking_partys_share_of_the_gear` (the launch sheet's
fill time, which is where a `pack_full`-bound trip shows the shortfall). Each pairs that with a
scarce arm whose numbers **fall** and an abundant arm that is bit-identical to the same row standing
alone — three surfaces that agree is also what three equally-broken surfaces report.

**ONE COVERAGE IS OUTSIDE IT — the scout vantage** in `visibility_systems`, which runs at its own
point in the turn against a pool of its own. **The overlap there is vacuous rather than absent**,
which is a different claim and the only one this file should make: no shipped kit outside the
expedition roster carries `wayfinding`, so the Scout row's demand is its own and its share is the
whole stock either way. That is a property of today's roster, not of the seam — a second
scout-capable kit would end it.

> #### ⛔ THE BUILDERS' GEAR AND `keeping_rates` WERE OUTSIDE IT TOO, AND THE BOUNDARY IS RETIRED
>
> This paragraph used to read **"Three coverages are deliberately outside it, and this is a boundary
> rather than an oversight"**, naming the **builders'** gear (`BuildersGear::for_source`) and
> **`keeping_rates`** beside the scout vantage, on the grounds that *"folding them into one band-wide
> allocation is a change to **when** each pool is resolved, not a spelling correction."* A first
> correction under it retired the claim that the boundary cost nothing — *"Nothing shipped puts one
> item in a take kit and one of those, so no stock is over-issued today"* — and left the over-issue
> standing as a named consequence.
>
> **The boundary is gone now, both ends together.** Four shipped kits serve `builders` **and** a role
> job — `tillage` (hoes) `["builders", "agriculture"]`, `hurdling` (crook)
> `["builders", "husbandry"]`, `roadbuilding` and `paving` `["builders", "roadwork"]` — so the pools
> and the budgeted rows really did reach for one stock, and six hoes armed six builders **and** six
> keepers. `LaborAllocation::row_kit` registers each standing pool's demand and the pool cuts its
> take from that row's share; the "when" objection never bit, because every one of those pools is
> resolved inside `advance_labor_allocation` (`settle_bands_roadwork` and `settle_bands_extraction`
> are called from it, not scheduled beside it).
>
> ⛔ **A CORRECTION UNDER THAT CORRECTION, because it was load-bearing and false**: the retirement
> note claimed each of those items was reachable *"from a role row that names it through
> `kits_for_job` — which the role kit picker and the `assign_labor <role> <n> kit <id>` grammar both
> expose."* **No role row can name one.** The four jobs those kits serve are exactly the four
> standing pools, and `assign_labor` refuses a `kit` token on every one of them
> (`staffing_a_standing_pool`), so their stored kit is always `None` and `kit_choice` always answers
> `default_kits.<job>`, which is `none` for all four. The over-issue was therefore **pool against
> pool**, not pool against row — which is why closing the builders' end alone would have been
> cosmetic, and why `keeping_rates` had to move in the same breath.

#### ⛔ RETIRED — `LaborAllocation::row_kit`, AND EVERYTHING BELOW IT IS HISTORY

**`row_kit` no longer exists, and neither does the problem it solved.** It is kept because the
reasoning is the argument for the settlement that replaced it, and because a reader who finds only
its absence is one step from rebuilding it.

**What it was for:** `kitted_rows` asked `LaborAssignment::kit_choice` for every row — *"the kit
stored on this row, else the job's default"* — which for a standing pool is always the job default,
always `none`, and always wrong, so the row put **no demand** on the very items its pool was out
with. `row_kit` registered that demand so the budget and the pool could not over-issue.

**What replaced it:** a pool's tools are not a row's kit at all. They are derived **per site, at that
site's own rung** (`EquipmentConfig::pool_toe`) and settled band-wide per item across every pool's
claims together (`settle_pool_tools`) — which is what lets one Roadwork pool hold a dirt road and a
paved road at two different tools, something one kit id per row structurally could not express. The
pools are filtered out of `BandItemBudget` entirely now; see the ⛔ under "Every row counts" above
for why re-adding them rations one stock twice.

**The table below is the retired resolution**, preserved for its third row's reasoning — which is
still true of the roster and is why those two pools could never have been served by a row kit:

| row | resolves | why |
|---|---|---|
| `builders` | `LaborAllocation::builders_kit` — the **head entry's** kit | **all hands go on the head** (`build_workers` is `builders` only for the head and `0` for everything below it), so at any instant the pool funds **one** queue entry. Its demand is `builders` workers on that entry's kit, registered **once** |
| `agriculture` / `husbandry` | `keeping_kit_for(None, branch, None)` — `tillage` / `hurdling` | the *selection* is still per work site; what the row states is the derivation every site departs from |
| `roadwork` / `quarrywork` | `kit_choice`, i.e. `none` | **a property of the roster, not of the seam**: every tool serving those webs declares a `rung` (`earthmoving` on `route:dirt_road`, `stone_dressing` on `route:paved_road` / `extraction:quarry`), a role row stands on no rung, and `EquipmentEffect::serves_build` refuses a rung-bound tool where none was named. Their pools are still **cut** from the budget; what they cannot do is register against it |

> ⛔ **ONE READING PER BRANCH WOULD DOUBLE-COUNT THE SAME PEOPLE.** `BuildersGear::for_source` is
> called once per source the band works — the Forage arm, the Herd arm, the deposit arm and the road
> arm each ask it — and on the two food webs those resolve *different* kits. Registering `builders`
> once per branch would put the whole pool's head count behind two tools at once, which is the error
> this arc exists to remove, reintroduced on the demand side. The head is what makes "registered
> once" well-defined: everything below it banks nothing and is only **dated**.

**The take is cut from that same row's share**, and the two ends had to move together or neither
should have: registering the demand without cutting the take starves every row beside the pool while
builders still arm in full; cutting the take without registering the demand under-arms the pool
against a denominator that never counted it. `for_source` builds
`BandItemBudget::with_prospective_row(rows_excluding_source(Builders), kit, builders)` — the *"a
prospective row competes exactly as a committed one does"* seam, one level over. On the **head**,
whose kit is the one the row registered, that is arithmetically the committed budget, so **the wire
and the take state one number**; an entry further down the queue, which banks nothing, is dated at
what it *would* be armed with when the pool reaches it.

**`keeping_rates` cuts the same way, per kit group.** Grouping by kit id keeps one pool's sites from
double-counting each other and says nothing about the pools beside it, so each group's coverage is
now struck against the band's budget with the group's own `(kit, hands)` chained onto the band's
other rows. With one group and no per-site override that is exactly the committed budget, which is
what keeps an unshort band bit-identical.

> **What the capture lost is an arm, not a rule.** `snapshot::population`'s `row_gear` carried a
> `match` whose `Builders` arm kitted the row from outside any row and covered it off the **whole** ledger,
> precisely because the take did. Kit and share are one resolution now, so every row goes through one
> expression — and the defect that `match` was written to prevent (the row kitted one way and
> budgeted another) is closed at the source instead of guarded at the readout.

**What a short band now publishes**: the pool's claim *is* in the budget, so a role row saturating
the stock beside a staffed pool no longer puts more hands on a tool than the band owns — six hoes
read `workersHolding 6`, split pro-rata by head count, where they read `12` before.
Three fixtures pin it. One asserts on the **take** from both ends (`buildWorkFromGear` inverted to
hands, and `upkeepSupplied` inverted through the keeping rate, with the keepers held short of their
bill so that number is the rate and not the capped demand). One keeps wire equals take for a build
and a keeping row sharing one tool, and asserts the shared number **falls** when a keeping row
competes. One is the abundant control, where each claimant takes exactly what it would take
standing alone.

**Still outside all of it: a DETACHED EXPEDITION**, unchanged — a launched party carries its own wear
ledger and works no source rows, so it is the empty-allocation case the *"an item nothing asks for is
not rationed"* rule already answers.

### `HuntingParty` carries its composition, in SHARES

`HuntingParty` is `{ crews: Vec<HuntCrew>, tuning }` and is **Clone, not Copy**;
`HuntCrew` is `{ share, kit, hunter, dispersion, injury_damage_per_animal }`. **There is no party-level
dispersion** - it is a crew's, see below.

> **`share` is a FRACTION of the party, never a head count** — that is what keeps the struct
> **scale-free**, exactly as the single-profile form was. Every call site still passes its own
> `hunters` count, and a sub-party that engages (`hunt_engage_workers` returning fewer than were
> assigned, or a build dip shrinking the crew) carries the *same mix* rather than an arbitrary prefix
> of it. Baking a head count in would make the party disagree with every caller that scales it.

- **`HuntingParty::uniform(...)`** is the shape a fully-covered party, a fixture, or a
  reference quote resolves to — one crew at `share 1.0`.
- **`PartyResolution::party_against(quarry)`** is the live seam: equipment ⊕ coverage ⊕ ledger ⊕ the
  intrinsic `person` row ⊕ the resolver dials, with the quarry held back as a **late** argument
  because a mass-bounded weapon cannot be resolved before the target is known. That is the
  `party_for = |body_mass| …` factory `advance_labor_allocation` and `advance_expeditions` already
  used, given a name so the coverage behind it is resolved once per party per turn.
- **`dispersion` is PER CREW, and each crew retreats on its own** (`HuntCrew::dispersion`,
  `HuntingParty::contacts`). A hunter's gear decides what THAT hunter keeps: a crew reaches
  `reach x share` animals and those animals break off at `clamp(wariness x crew.dispersion, 0, 1)`.
  The party's stayers are the sum of the crews' own binomials, then the fight and the room clamp run
  on the total exactly as before. Forage and extraction crews already worked this way (each crew's
  rate is its own, summed through `KitCoverage::weighted_rate`); the hunt was the one job where a
  crew's gear could change another crew's outcome.
  > **WHY THE PARTY MAX WAS RETIRED (playtest).** The retreat used to read one party-wide dispersion,
  > the MAX across the crews ("if part of your party is running up and throwing spears the herd is
  > scared - the trap line the other half set does not un-scare it"). On a Wild Fowl herd with one
  > Trapping kit held, one trapper took `10` a turn and adding a **bare** second hunter cut it to
  > `6.95`: the bare hand made the trapper loud too and every animal reached broke off at `0.65`.
  > At worst another hunter must add nothing. The trapper still keeps every animal the trap line
  > reaches (`dispersion 0`); the bare hand keeps its own 35% of what it reaches.
  >
  > **What did not change:** a single hunter holding spears AND traps is still loud
  > (`KitChoice::best_declared` is the MAX over that hunter's own items, and `spears` still declare
  > `dispersion 1.0` so the trap's stand-off is not inherited for free) - that clause is about one
  > person's kit and stands.
  - **Where the room binds, the quietest crews fill it first.** `Contact { reach, engaged }` carries
    the party's unclamped reach beside the room-clamped engagement; crews take their `reach x share`
    in ascending effective wariness until `engaged` is spent. So an extra hunter's reach beyond the
    room adds nothing rather than displacing a quieter crew's animals - the take is non-decreasing
    in the party (`forecast_query::another_hunter_never_lowers_the_take`).
  - **Crews at the same effective wariness merge into one binomial** (spears and bare hands are both
    `1.0`), so a party whose crews do not differ in dispersion resolves byte-identically to the
    single-profile retreat. Different runs are summed: the live draw uses each run's own seed
    (`seed + run x stride`), the distribution is the convolution over body counts
    (`retreat_outcomes_runs`), and a quantile edge adds means and variances once rather than
    widening per run - so the curve's `low`/`likely`/`high` come out of the same per-crew binomials
    the turn samples.
  - **`HuntingParty::stay_fraction`** (the closed form `hunt_engage_workers` sizes a crew with) is the
    share-weighted mean of the crews' own `1 - wariness x dispersion`. Exact wherever the room does not
    bind; where it does the take keeps at least this much.
- **`injury_damage_per_animal` is per CREW**, because `exposure` is a kit's: the half holding the
  stand-off device takes the stand-off's hazard. `hunt_injuries` gives each crew `stayed × share` of
  the engagement and caps it at that crew's own people, so a **uniformly** exposed party is
  arithmetically identical to the single-profile form it replaced.

### The two adapters build one contingent per crew

**`fauna::resolve_hunt_fight`** emits one `Contingent` per crew (`count = hunters × share`, profile =
that crew's hunter, id `person#<index>`), and **the resolver is untouched**: `combat::resolve_fight`
already gates every attacker/target pair on the attacker's own `attack`, so a bare-handed run inside a
speared party lands *exactly zero* on a defence it cannot clear. One averaged profile would have let
it borrow the spears. The one-sided fast path sums over the crews for the same reason, and the
casualty loop already summed every non-quarry result.

### EVERY per-worker rate is `Σ share × per-crew rate` — both webs, both carries

`KitCoverage::weighted_rate` is the one inversion, and **`advance_labor_allocation` resolves ONE
coverage per assignment and reads all three terms through it** (the hunt haul, the gather, and the
party itself), because the crew, its kit and the band's ledger are the same three things for every
stat. The assign-time seed (`seed_source_yield`), the live raid, the forecast query and the
in-flight ETA each resolve the same coverage for the same reason.

> This heading read **"all three carries"** and the sentence **"reads all four terms through it (the
> hunt haul, *the pen collection*, the gather, and the party itself)"**. The pen collection was
> `EquipmentStat::PenCarry`, deleted by issue #543 — a pen is collected on the hunt haul's own term
> now, so it is not a term of its own to be covered separately. See "Carry is carry" above. **The
> claim is unmoved**: the coverage that reads the haul is the coverage a pen reads.

- **The mean is CREW-WEIGHTED, and that is what makes the cap correct.** Five sledded hunters and
  five sledless haul `5 × 40 + 5 × 12`, quoted as a rate of `26` — so `workers × rate` is the party's
  real total and the inversions (`hunt_haul_workers`, the gather's `workers_needed`) invert that same
  product. A per-crew carry would need both to grow a crew loop for an answer identical to this one.
- **The plant web is not an exception, and it was one for exactly one slice.** *"Gear covers people,
  not jobs"* is the whole model: a band with five baskets and sixteen gatherers gathers with five
  baskets. Pinned by
  `a_band_short_of_baskets_gathers_between_the_bare_and_the_basketed` (strictly between bare hands
  and a full set, on real turns) and `a_crew_short_of_sleds_carries_between_the_bare_and_the_geared`
  (the same shape on the haul, plus the weighted-mean identity).
- **The REFERENCE surfaces stay uniform** — a herd row's quote, the published kit roster, a launch
  forecast, and `snapshot/population.rs`'s per-cohort tiers. Each describes *what a kit buys*, priced
  against the one-unit reference ledger; how much of it a band owns is a different question, and the
  band's own take answers it.

**`hunt_carry` and `forage_carry` — the whole carry surface, a pen included — are therefore
crew-weighted; a third rate must be too**, or it becomes the one stat a shortfall cannot reach.

### ⛔ A CARRY TIER IS PER EQUIPPED WORKER, AND THE WIRE HAS TO SAY SO — the saturating crew

`huntCarryPerWorkerBiomass` / `forageCarryPerWorkerBiomass` are what an **equipped** worker achieves,
and a tier steps at the **first** unit, which is what a tier means. So a band holding **one** basket
publishes `8.0` and a band holding nine publishes `8.0`, and a consumer with no coverage term applies
that to the whole crew. Measured, nine gatherers at `per_worker_yield 0.20`:

| baskets owned | published tier | a coverage-blind per-worker reading |
|---|---|---|
| 0 | 1.60 | 0.0400 |
| 1 | 8.00 | **0.2000** |
| 9 | 8.00 | **0.2000** |

**The sim is not wrong** — it pays `Σ share × rate` through `coverage`, so one basket among nine
really does deliver `1 × 8 + 8 × 1.6`. What was missing is the term a consumer needs to reproduce
that against a crew the player is *proposing*, and it was **invisible until the opening loadout**:
`start_stock_fraction` was `1.5`, so a band always held more units than people and coverage was
always 100 %. Partial coverage is the ordinary case now.

**`EquipmentConfig::carry_saturating_crew(stat, kit, wear)` is that term**, and it is
`build_work_saturating_crew`'s twin in shape and in home — both are facts about the units the band
**owns**, answered **per offered kit**, so both ride `kitTiers[]`. It publishes as
`huntCarrySaturatingCrew` / `forageCarrySaturatingCrew`, `NO_SATURATING_CREW` (`0`) where nothing
live in the kit lifts the axis.

```text
carry(w) = min(w, units) × equipped + max(0, w − units) × bare
         = w × bare + min(w, saturating_crew) × (equipped − bare)
```

— a baseline every worker gets, plus a gear bonus capped by a saturating crew. **The build term has
no `bare` half only because a builder with no tool contributes `NO_BUILD_GEAR`**; a gatherer with no
basket still gathers, so the carry form carries one more term than the build form does.

**The bare rate rides the row too** (`huntCarryBarePerWorkerBiomass` /
`forageCarryBarePerWorkerBiomass`, from `EquipmentConfig::unequipped_reference`), rather than being
left to the client as *"just use `labor_config`'s `per_worker_biomass_capacity`"*. Those are equal —
`12.0` and `1.6` — only because **no shipped item declares an unequipped side for either carry**
(the two flipped to declaring the *equipped* side when quality tiers landed, see "THE EQUIPPED CARRY
RATES CAME OUT OF `labor_config.json`"). That is a property of today's item table, not of the model,
and a client holding the raw config lever would price the unequipped crew wrong on the day it
changes with nothing saying so.

> **A MARGINAL WORKER PAST SATURATION CONTRIBUTES THE BARE RATE, NOT ZERO**, which is where a
> `max_useful_workers` inversion goes wrong if it keeps the flat-rate shape. Solving *"how many
> workers before a ceiling binds"* has to invert the two-term form: below saturation the crew grows
> the take at `equipped` a head, above it at `bare` a head, so a band short of gear needs a **larger**
> crew to reach the same ceiling than `ceiling / equipped` says. The flat form under-counts it.

**Two conditions the closed form assumes, and the test is what makes the day either breaks a
decision.** `the_carry_saturating_crew_reproduces_the_coverage_sum_at_every_crew_size` sweeps the
form against `coverage`'s own sum at `w = 0`, below the units held, exactly at it, and above —
because below saturation the two agree for the trivial reason that neither is capped, and it is only
above it that the coverage-blind reading diverges (at 4 gatherers over 3 baskets: `32` against
`25.6`). It fails if either assumption stops holding:

- **One item per axis per kit.** The saturating crew counts the items declaring the kit's *best* rate
  for the axis (`KitChoice::declared_by_live_item` takes the max), so a second, weaker carry item on
  the same axis that reached further would carry more than the form credits.
- **`workers_per_unit: 1` on every carry item.** `coverage` floors a multi-worker item to **whole
  crews** and `min(w, sat)` does not, so a four-worker net would diverge at every crew size that is
  not a multiple of four.

**`advance_predator_raids`** builds the warrior line the same way: `coverage(&warrior_kit,
warrior_count, wear)`, one contingent per crew off `warrior_profile`. The **`exposed` non-combatant
contingent is untouched**, hand-zeroed `attack` and all — it is the people holding nothing, which is
the whole reason it is separate.

> **The band's own raid casualties do not move, and that is the placeholder resolver rather than this
> change.** `resolve_fight` sizes a side's losses from the *enemy's* power over its own **head
> count**; a defender's `attack` reaches only the enemy's losses (which the raid discards) and
> `force_power`. So what a partly-clubbed line changes today is what the pack takes, not what the camp
> loses. `a_band_short_of_clubs_stands_up_an_armed_line_and_a_bare_one` pins the composition and says
> so.

**`has_condition` keeps its meaning for every existing caller** (*the band owns at least one unit with
condition*) — coverage asks the *count* question through `live_units` beside it, so the liveness
predicate did not have to change.

**Every charge goes through `wear_item`**, which floors a non-finite or negative `uses` at zero, so no
item can grow a private flooring rule: a degenerate take must never *restore* a kit.

**`wear_kit` names the QUANTUM, not the items.** A wear site says *"this party just landed N blows"*
and every item in its kit that wears per blow is charged — so **an item added to a kit is charged with
no call-site edit**, and an item the kit does not carry is never charged at all. That last clause is what
makes the bare-handed comparison free to run: otherwise running the comparison would consume the very
kit it is being compared against.

> **`wear_kit` also gates on CONDITION, and that is not redundant with the mask.** A spent item is
> already paying its cost — the role has stepped down — so charging it again would let a ledger run
> arbitrarily far past its own durability, and any future crafting would have to buy back that
> invisible overdraft before the item came back at all. Caught by
> `kit_selection::a_kitted_partys_own_wear_still_steps_it_down` when the quantum refactor first
> dropped the gate.

Inserted by `spawn_profile_population` (`systems/worldgen.rs`), by both expedition-outfitting paths
in `bin/server.rs`, and restored by `sim_state.rs` (`BandRecord::equipment`, carried unconditionally
— a checkpoint that forgot how worn your spears were would silently re-stock them on rollback).

## Where the tiers are consumed

- **`advance_labor_allocation`** resolves **both** carry tiers **once per band per turn**, *before*
  the assignment loop, so a kit that expires part-way through cannot pay two different rates to two
  sources in one turn.
  - `hunt_per_worker_biomass` (the **sled's**) feeds every hunt-arm site: `hunt_take`, the pen's
    `collection`, `project_realized_hunt` / `project_arrivals_hunt`, `hunt_take_workers` and
    `hunt_haul_workers`.
  - `forage_per_worker_capacity` (the **basket's**) feeds every gather site: `forage_take`,
    `forage_forecast`, `project_realized_forage` / `project_arrivals_forage`, and the
    `workers_needed` inversion.

  - `dispersion` (the **trap's**, and the spear's explicit neutral) rides each `HuntCrew` of the
    `HuntingParty` the arm builds, so it reaches all three of the retreat's readers at once: the drawn take (`hunt_take`),
    the closed-form take (`per_hunter_take_biomass`) and the **crew** (`hunt_engage_workers`, via
    `HuntingParty::stay_fraction` — `fauna.md` → "THE RETREAT PRICES THE CREW").

  Wear is charged **after** the take on both webs (the same accrue-after-take ordering every rung's
  build meter uses), so the turn is paid at the tier it was priced with and the cliff lands on the
  next turn.
- **The assign-time seed** (`seed_source_yield` in `bin/server.rs`) resolves the band's own tier on
  *both* arms, through the same two `EquipmentConfig` seams. It has to: the forecast-equals-actual
  invariant (`yield-forecast.md`) would otherwise promise a dry band a kitted haul or a bare-handed
  crew a basketful.
- **A pen harvest wears TWO quanta, and the WEAPON IS NOT ONE OF THEM.** The sled per biomass
  **hauled** and the handling gear per biomass **butchered** are charged on **different numbers**
  (see "`biomass_collected` is the pen's" above). ⛔ **The weapon was briefly a third**: §4.9 item 12b
  gave the pen the ordinary fight, so `HuntFight::charge_strike_wear` was called from the pen arm too
  — *"the keepers are swinging"*. **That reversed back.** A pen has no fight stage
  (`fauna::herd_fight_stage` → `None`), so a slaughter lands no `Strike` and there is no spear to
  blunt and no keeper for the animal to take with it, which is what the original comment said and is
  the shipped rule again. Pinned by
  `hunt_useful_crew_on_the_wire::a_pens_take_neither_blunts_the_spear_nor_costs_the_keepers`, whose
  second arm sends the *same band, same species, same crew, same kit* out on the range and requires
  both costs to land there — so the two identities are about the fence and not about a dead path.
- **A RAID never touches baskets; a PROVISIONED PARTY does.** The two halves of
  `advance_expeditions` diverge here. A raid (`Hunt` / the denial verb) lives off its kills, so it
  resolves the sled and the hunting kit and nothing else. A **provisioned** party (`Scout` / `Trade`,
  on [`KitJob::Expedition`]) has to replace what it eats out of contact with its band, so it gathers
  off a stand in reach before it hunts what it meets — `systems/expeditions.rs` resolves
  `forage_per_worker_biomass_capacity` through the party's own coverage and charges
  `WearQuantum::BiomassGathered` on the baskets for what it took. See "The `expedition` job" below.
  > ⛔ **This bullet read *"an expedition never touches baskets"* and was true until the ranging kit
  > existed.** Do not restore it from the `ExpeditionMission`-has-no-gather-verb argument: the gather
  > is not a mission verb, it is how a provisioned party of *any* verb feeds itself on the march.

**`forage_per_worker_biomass(capacity, seasonal)` takes a RESOLVED tier, not a config handle.** That
is the seam the basket tier rides; sites with no band to resolve against (the patch telemetry in
`snapshot/subsistence.rs`) pass
`EquipmentConfig::equipped_reference(ForageCarry, ..)` — the item table's default tier, **not**
`labor_config`'s key, which is the bare-handed baseline. Same on the animal web for
`HerdTelemetryState::per_worker_biomass`. See "THE EQUIPPED CARRY RATES CAME OUT OF
`labor_config.json`".

## A camp kill is not carry-bound, and every hunt keeps its whole kill

`AnimalTake::wasted` is a raid's and an expedition's loss; a hunt or pen slaughter keeps
`killed_biomass()`. **Where the pack matters is a POSTED hunt** (a herd past `band_work_range`): the
sled raises the party's carry, which is its kill-stop (`fauna::animals_the_pack_seats`) and what its
porters ferry, so a sledless posted party kills and lands less
(`both_hunt_carry_tiers_are_live_and_a_sledless_party_hauls_less`). **A camp kill hauls nothing**:
`fauna::kill_carry_rate` hands the quantiser no carry bound, the sled tier moves neither the count nor
the yield (`a_camp_kill_is_not_capped_by_the_sled`), and no sled wear is charged
(`systems::labor::biomass_hauled`). A sledless camp party keeps the whole body it cannot seat
(`a_sledless_party_keeps_the_whole_kill_it_cannot_seat`). The decision is per kill, off where the herd
stands that turn.

## What is NOT wired yet, deliberately

- ~~The Crafter role and replenishment/upgrade are out of scope.~~ ~~What remains of #494 is the
  **count** and the quality **tier**.~~ **All three are wired**: replenishment (`crafting.md` → "The
  bench"), counts (batches, above) and tiers. **There is no Crafter role** — crafting always has a
  subject, so `bench_enqueue` staffs it like a worked source rather than like a standing role. What
  remains of the arc is the **panel** (§7). ~~Nothing publishes a batch's count, tier or grade to a
  client yet.~~ **The wire is landed**: `PopulationCohortState.equipmentBatches` carries the count,
  the tier, the grade and the life wording, and `crafting.md` → "On the wire" is its rationale.
- ~~The partly-equipped party is #520 and is deliberately still open.~~ **Landed** — see "The
  partly-equipped party" above. What is **not** covered, and is the honest list:
  - ~~Nothing on the wire says *"10 of 16 armed"*.~~ **Landed** — `huntCrews` and
    `KitItemCondition.workersHolding`, below. What stays uniform is the per-cohort **carry** tiers
    (`huntCarryPerWorkerBiomass` / `forageCarryPerWorkerBiomass`):
    those are liveness readouts saying *what the kit buys*, and only the **hunt gate** — the thing
    that decides whether a species can be taken at all — was worth a per-crew wire shape.
  - ⛔ **The CARRY coverage is published and NOT YET CONSUMED.** `huntCarrySaturatingCrew` /
    `forageCarrySaturatingCrew` and the two bare rates ride `kitTiers[]` (see "A CARRY TIER IS PER
    EQUIPPED WORKER" above); a client still pricing a proposed crew at `workers × tier` reads one
    basket as nine. The `max_useful_workers` inversion is the second half of the same consumption.
  - ~~The Godot client does not read either field yet.~~ **Wired** — the decoder maps both, the hunt
    compose sheets state the split beside the combat gate, and the Gear row and its popover state a
    shortfall (`.claude/rules/client/labor-ui.md` → "…AND A CLEARED GATE IS THE REASSURING HALF OF A
    SPLIT PARTY" and `band-readouts.md` → "A partly-armed band must stop reading as a fully-armed
    one"). ~~**What stays unwired is the non-hunt jobs' coverage**: only the HUNT publishes a head
    count to divide `workersHolding` by, so a basket's or a club's shortfall is not stated.~~
    **Closed** — every row carries its own denominator now (`workersOnQuotedJob`, below), so a
    shortfall on any job is one subtraction with no head count to hunt for, **and the client renders
    all four through one path**: `DetailFormat.kit_coverage` reads the published pair and the hunt's
    old `Σ huntCrews.workers` private path is gone (`band-readouts.md`, same section).
  - **`force_power` / `victor` / the kill-wound split are untouched.** A bare-handed hunter's
    intrinsic `attack 1` still contributes to `victor`, which is a separate question.
- ~~The compose sheets offer no kit picker on a Scout or Warrior row.~~ **Wired.** The Band panel's
  WORKFORCE zone mounts the picker on each role CARD, over a line stating what the kit buys and the
  condition of the item behind it, and the card emits `assign_labor … <role> <n> kit <id>` on the
  pick — `.claude/rules/client/band-city-panel.md` → "The role cards carry the band's OTHER two kits".
- ~~**NO PLANT ITEM DECLARES `build_rate` yet.**~~ **`hoes` ship**, in a `tillage` kit of their own,
  and the question that bullet left open — *which kit pays for one* — was answered by giving each web
  its own **builders** kit rather than by loading a digging tool onto the gathering kit. What a
  builders kit gives up is the whole of the rest of the roster: the pool that carries it carries
  nothing else, and a band that wants both webs' tools has to hold both.
- ~~**A Field's (rung-3) managed collection cap stays on the equipped reference rate.**~~
  **CORRECTED — every clause of it was false, and it is quoted rather than deleted because this is the
  paragraph issue #543 was filed on.** It read: *"Rung 3's harvest is quoted per account
  (`managed_per_worker_yield` / `_fodder` / `_trade`) and draws no biomass down, so it has no single
  biomass quantum to charge a basket against."* The whole rung-3 managed harvest was retired with
  `docs/plan_standing_upkeep.md` §4.10 — **a Field is drawn down through the ordinary `forage_take`
  path, band-resolved at the ordinary per-gatherer throughput, exactly as rungs 1–2 are.** There is no
  Field arm, no managed rate, and no band-less cap. **Every rung on the plant web is
  basket-resolved.**

## The attack tier went live with the fight

`docs/plan_hunt_through_combat.md` slice 4 moved the kill into `combat::resolve_fight`, so
`EquipmentConfig::hunter_profile` is now read on **every** take and forecast path (through
`fauna::HuntingParty`) and the hunting kit is the difference between eating and not:

- **`max(0, attack − defense)` is the gate**, so a dry-speared band drops to `attack 1` and can hurt
  only quarry with **no `defense` at all** — rabbit, fowl, grouse, snow hare, catfish. Everything from
  a gazelle upward becomes untouchable, at any headcount. `the_attack_tier_decides_the_take`
  (`integration_tests/tests/equipment_toe.rs`) pins both halves: the kitted band takes Red Deer and
  wears its kit; the bare-handed one takes **exactly zero** and wears nothing.
- **A detached party resolves and wears its own kit.** `advance_expeditions` queries
  `&mut BandEquipment`, resolves the attack tier via `hunter_profile` and the haul tier via
  `hunt_per_worker_biomass_capacity`, and charges the weapon **per blow its crews landed** + the sled
  per biomass hauled — the same use quanta a resident band pays. Before slice 4 a raid ran on free,
  immortal equipment, which is the cost model `docs/plan_denial_raid.md` §1.2 depends on.
- **The sled only decides a take where the fight leaves it room.** §4.6's per-hunter-turn ceiling is
  `min(engage_rate, expected_damage_per_blow / durability) × body_mass`; the sled is a lever only where that
  sits between the two haul rates (12 and 40). A Red Deer's is `11.4` — under both, so neither tier
  binds on deer — while a Wild Horse's is `20.0`, which is why
  `both_hunt_carry_tiers_are_live_and_a_sledless_party_hauls_less` measures horses.

## A kit is a MASK over the item table — nothing else

A party is **sent out with a named kit** from the roster rather than implicitly using whatever the
band owns. The whole mechanism is one line:

```text
item_live(item) = kit_uses(item) AND band_has_condition(item)
```

- **`big_game`** uses `spears` + `sled` — the pair every hunt path used to consult unconditionally,
  so it is **bit-identical** to the pre-roster game.
- **`gathering`** uses `baskets` — likewise for every gather path.
- **`trapping`** uses `traps` + `sled`. It is the first kit that is **not** a subset of the old
  behaviour: traps clear no `defense`, so a trapper falls back to the bare hand's `attack 1` and can
  take **only quarry with no defence at all** — rabbit, fowl, grouse, snow hare, catfish. On exactly
  that quarry it is the better instrument, because reach and not damage is what binds there. It
  carries the sled too: a trapper still has to get the catch home.
- **`none`** uses nothing, so every predicate reads false and the party runs at every *unequipped*
  tier throughout.

`KitChoice` (`equipment_config.rs`) is the id plus that mask, and **`item_live` is the only way
anything asks the question**: `BandEquipment::has_condition` is `pub(crate)`, so the *condition* half
cannot be read alone by a caller that has forgotten to consult the mask — which is exactly the
reading that silently re-arms a party sent out bare.

**`EquipmentConfig::no_kit()` is SYNTHETIC, not a lookup of the roster's `none`.** The roster is
config and a file is free to drop that entry, but "this crew carries no kit" is a state the sim
reaches on its own, and resolving it through the roster would let a config edit panic the labor loop.

**What it is FOR changed when the band-wide roles gained a kit axis**, and the old justification is
worth stating so it is not quietly restored: it used to be *"a Scout or Warrior row has no kit to
resolve"*, and those rows now resolve their own job's default like every other. What survives is a
band **with no `LaborAllocation` component at all** — the fallback in `calculate_visibility`'s two
scout seams — and `HuntingParty::builtin_unequipped`, which wants every unequipped tier and every
neutral multiplier to come from the *same* resolution a live bare-handed party runs rather than from
a hand-built profile that could drift.

**An unstaffed singleton role is NOT one of those cases.** `LaborAllocation::kit_on` falls back to
the **job's default**, not to the empty kit, so a zero-worker Warrior row answers the same tier the
same row with one worker on it does. Both its consumers gate on the head-count first, so the choice
costs nothing — what it buys is that the two readings cannot differ.

**Nothing resolves a stat by naming an item.** `hunter_profile` asks the kit for the best *equipped*
`attack` among its live items; the carries ask whether any live item *supplies* their stat and fall
back to what the table declares. So a future bow is a config row, not a code change — and the only
place an item id is spelled in the sim is a test fixture.

**`none` is an ORDINARY roster member, not a sentinel.** Nothing branches on its id anywhere; it is a
kit whose `uses` list is empty, and every behaviour attributed to it falls out of that. A future
`fishing` kit with an empty `uses` would behave identically, which is the test of whether it has been
special-cased.

## Wear follows the work actually done — the `strike` quantum

**A weapon is charged for the blows it landed in a body, and for nothing else.** `WearQuantum::Kill`
and `WearQuantum::Fight` are **both retired into `WearQuantum::Strike`**, because both charged gear
that did no work:

- **`kill` billed the whole party for a body one part of it brought down.** Ray's case: *ten hunters
  bring down five deer, two hunters per deer, but only two deer are available — only four hunters'
  spears should be charged.*
- **`fight` billed the whole warrior line for an engagement most of it may never have swung in.** A
  band with three clubs and eight warriors paid one use of its clubs whatever happened.

### The rule

```text
charged strikes = strikes_landed × (damage_absorbed / damage_dealt)
```

- **`strikes_landed` is the STRIKER'S**, not the target's — `combat::ContingentResult::strikes_landed`
  is *"how many blows this contingent landed on the enemy"*, deliberately facing the other way from
  the `killed` / `wounded` / `damage_dealt` beside it, because wear happens on the swing. The
  resolver already drew the number (`landed_strikes`); it simply used to discard it.
- **A gated pairing lands NOTHING.** `combat::resolve_fight` skips an attacker whose `attack` does not
  clear the target's `defense` before a strike is drawn, so a bare-handed run inside a speared party
  is charged a hard zero — and holds no weapon to charge anyway. **The two halves are separate
  guarantees and are asserted separately**
  (`a_bare_handed_crew_is_charged_no_strikes`).
- **`damage_absorbed` is `min(dealt, standing × durability)`** — `combat::damage_absorbed`, the one
  home of the clamp `DamageLedger::strike` was already applying and the raid needs without a ledger.
  The hunt reads it back off the ledger (`DamageLedger::strike_blow`) rather than recomputing it, so
  `standing` has one authority.
- **Charged PER CREW, through each crew's own narrowed kit** — `fauna::StrikeCharge` rides out on
  `HuntFight::strike_charges` and every take path calls the one seam
  `HuntFight::charge_strike_wear`, so a wear site says *"this party just fought"* and each crew pays
  for its own swing. A party built through `HuntingParty::uniform` carries no kit and is charged
  nothing: a fixture or a launch quote has no ledger behind it, which is a different statement from
  *"it swung and wore nothing out"*.
- Ray's arithmetic is the test, not an illustration:
  `the_strike_charge_is_the_share_of_the_blow_the_bodies_could_absorb` runs ten hunters at ten damage
  a blow against two standing twenty-durability bodies — `2/5` absorbed, `10 × 0.4 = 4` charged — on
  **both** the one-sided fast path and the full resolver, because a charge that differed between them
  would be a second wear model.

> **Where the party OVERKILLS, the charge collapses to a clean identity**: with `absorbed = kills ×
> durability` and `dealt = strikes × per_strike`, the charge is exactly
> `kills × (durability / per_strike)` — **the blows it took to put those bodies down**. Where the
> party *under*-kills (everything it dealt went into a live animal) the ratio is `1` and every strike
> is charged, which is the honest reading of a party that swung at animals still standing.

### The cost, measured — and NOT retuned

The spears' `wear[0].amount` was authored against kills and is deliberately untouched; the retune is **issue #495**,
and `report_the_strike_wear_the_shipped_opening_pays` (an `#[ignore]`d, assert-free harness in
`integration_tests/tests/equipment_toe.rs`, the `fauna_migratory_representation` precedent) is its
input. Measured on the **shipped** opening — the ~17-worker band, Red Deer at the default `0.50`
floor, the roster's authored `wariness 0.65`, its own spawn stock of 26 spears:

| | per turn | per spear UNIT |
|---|---|---|
| kills (the retired `kill` quantum) | ~6.0 | ~42 turns |
| **charged blows (`strike`)** | **~7.9** | **~31.7 turns** |

**A ~1.3× faster burn, and the factor is not a coincidence**: it is `durability / per-strike damage`
= `25 / (20 − 1)` on this quarry, the identity above. It is *not* the naive `strikes = hunters` (17 a
turn, ~15 turns) — the absorbed clamp is what keeps overkill against a wary, thinned herd from being
billed as work. A quarry with a lower `durability : damage` ratio burns gear proportionally slower;
one that soaks many blows per body burns it faster, which is the retune's whole shape.

### Wear rides the SAME predicate that chose the tier

Every wear site is gated on the effective predicate its own tier came from. **There are ten, and
this list is the one an audit checks against** — the ones in `systems/expeditions.rs`,
`visibility_systems.rs` and `systems/crafting.rs` are outside `systems/labor.rs`'s assignment loop
entirely, which is exactly how a site gets missed:

| where | charges | gated on |
|---|---|---|
| `systems/labor.rs` — the gather | baskets, per biomass gathered | the crew's kit supplies `forage_carry` |
| `systems/labor.rs` — a pen harvest | the sled per biomass **hauled**, the handling gear per biomass **butchered**, and **no weapon** — a pen slaughters, so no `Strike` is landed to charge one for | each item's own live predicate |
| `systems/labor.rs` — a wild hunt | spears/traps **per blow landed, per crew** (`HuntFight::charge_strike_wear`), the sled per biomass hauled | the crew's own narrowed kit for the weapon; the assignment's kit for the sled |
| `systems/expeditions.rs` — the raid's take | the weapon per blow landed, per crew; the sled per biomass hauled | the party's launch-time kit, narrowed per crew for the weapon |
| `systems/expeditions.rs` — the scout's roadside kill | likewise | likewise |
| `systems/expeditions.rs` — a provisioned party's gather | baskets, per biomass gathered off the stand | the party's launch-time kit supplies `forage_carry` — a party sent out on `none` gathers by hand and wears nothing |
| `visibility_systems.rs` — `calculate_visibility` | wayfinding, per tile first revealed | only a **scout vantage's** first sightings, and only for the band that posted it |
| `systems/expeditions.rs` — a party's observe pass | wayfinding, per tile first revealed | tiles neither already in the party's own `pending_reveal` buffer nor already `Discovered`/`Active` on its faction map — charged **at observe**, never at the comm flush |
| `systems/labor.rs` — `advance_predator_raids` | clubs, **per blow landed, per warrior line** | the line landed something — a bare line cannot clear the pack's `defense`, and a band nobody raided pays zero |
| `systems/crafting.rs` — `advance_crafting` | the bench tool, per **item completed** | the tool was live for this draw (`live_bench_tool`) — a bare-handed bench wears nothing, and it is the **only** site that charges `item_crafted` |

So a party using no component spends no durability on any of them.

**The bench's is the one charge that goes through `wear_item` rather than `wear_kit`**, and that is
not an inconsistency: `wear_kit` names a *quantum* and charges every item in a **kit** that wears on
it, and a bench has no kit. The tool is resolved from the **material** instead, so the pairing that
makes `wear_kit` safe — charge only what is actually serving — is kept by
`live_bench_tool` returning `None` for a tool the band does not own or has worn out.

**This pairing is the whole reason the bare-handed option is usable.** If it were not gated, running
the comparison would consume the very kit it is being compared against — the player would pay for the
experiment they ran in order to decide *not* to. A kitted party's charges are still independent of
each other: a kit with spears but no sled blunts spears only.

### Resolved ONCE for a party, per turn for a crew

An `Expedition` stores its `KitChoice` at launch and prices its whole life from it, **never
re-resolving against the home band's current stock** — a party sent with `none` would otherwise
silently re-arm the moment the band's spears were counted again. Its own `BandEquipment` wear still
moves it, so a `big_game` party still steps down when its spears run out; what is fixed is *which
components it reaches for*.

A `LaborAssignment` carries `kit: Option<KitChoice>` and re-resolves from **there** each turn, not
from the band. `None` reads as the job's default, **on all four roles** — Scout and Warrior included
now that each has a job to default through. `assign_labor` stores the *resolved* choice, so a
replayed command lands on the kit it named rather than on whatever the default is today.

The **wear** snapshot is still taken once per band per turn (`advance_labor_allocation`'s
`band_kit`), so a kit that expires part-way through the assignment loop cannot pay two different
rates to two herds in the same turn; only the *mask* varies per assignment.

### The commands, and how they fail

| verb | grammar |
|---|---|
| `assign_labor` | `… forage <x> <y> [floor] [species] <workers> [kit <id>]` / `… hunt <herd> [floor] <workers> [kit <id>]` |
| `send_denial_raid` | `… <party_workers> <fauna_id> [kit <id>]` |

**`kit <id>` is a NAMED token, order-independent within the tail.** Named rather than positional
because `assign_labor`'s per-role tails already carry optional positionals (`hunt <herd> [floor]
<workers>`) and another would make one of them un-omittable; the space-separated `name value` shape is the repo's existing one
(`queue_espionage_mission … owner 1 target 2 tier 2`, `counterintel_budget … reserve 40`) rather than
an invented `kit=<id>`. It is also **the one token the denial raid's otherwise closed grammar
admits** — a kit is a property of the *party*, not of the mission, so it is the only order a raid
carrying no floor still has to give.

**An unknown id, or one whose `jobs` does not cover the verb, is a command failure with a reason.**
Never a silent fall back to the default: naming a kit is how the player *compares* tiers, so a quiet
substitution answers a different question than the one asked and looks exactly like an answer. Absent
is the job's default, which is the pre-roster behaviour.

### Every pre-launch forecast is priced at the player's OWN kit and wear

There is no surface left that quotes one kit to everybody. The forecast query
(`core_sim/src/forecast_query.rs`) takes `kit_id` as an **argument** and resolves the party against
the **asking band's live `BandEquipment`**, so a band whose spears have run dry is quoted the attack
it actually has — intrinsic `1`, which against a Red Deer's `defense 1.0` is an effective **zero** and
no party of any size works. The launch feed line (`launch_forecast_party` + `launch_forecast_haul`),
the in-flight delivery ETA and both assign-time compose seeds (`hunt_source_yield_preview` /
`forage_source_yield_preview`) were already priced at the chosen kit.

**`defaultKitId` still rides that per-species quote, and it is what is left of the two retired
tables' machinery.** `snapshot/capture.rs` resolves one `QuotedParty` per *species × source axis*
(range / pen), memoized, so a herd row's published fight tier and the kit id it names are the same
answer by construction. What went with the tables is the two id fields that used to disclaim them —
the query takes the kit as an argument and echoes it on every row, so there is nothing left to
disclaim.

**This section used to say the opposite**, and the reason it could is worth keeping: the two per-herd
estimate tables were quoted at the hunt job's default kit over a *fresh* component set, published
`huntTripEstimatesKitId` / `denialEstimatesKitId` so a client could **refuse** to present them for
another selection, and were ~95% of snapshot capture — so a kit axis multiplied a cost that was
already dominant. Retiring the tables in favour of an on-demand query removed the cost and the
disclaimer together: measured, capture went from **49.51 ms to 3.15 ms** and the herd pass from
**46.22 ms to 0.06 ms** (`expeditions.md` → "What the query replaced, and what it cost"). A
disclaimer is what you publish when you cannot answer the question; the answer is better.

## Which kit a QUARRY wants is DERIVED, never authored

`default_kits.hunt` is one id for the whole job, and that could not express *"which kit this quarry
wants"*. A Rabbit Warren's compose sheet therefore opened on the **Stalking kit** — which works on a
rabbit and is **~4× worse** than `trapping`, because a rabbit's `wariness 0.75` loses a spear party
three animals in four to the retreat while the trap's `dispersion 0` keeps all of them. The player
was defaulted onto the wrong tool on exactly the quarry the roster has a right one for.

**`fauna::quarry_default_hunt_kit` scores the roster against the species** and publishes the winner
per herd (`HerdTelemetryState.defaultKitId`). It is reached through `fauna::herd_default_hunt_kit`,
which answers the **source axis** first — a corralled herd never reaches the score, see "A PEN is not
a scoring question" below. The score is §4.6's own per-hunter-turn ceiling,
`fauna::per_hunter_take_biomass`:

```text
min(engage_rate, expected_damage_per_blow / durability) × (1 − clamp(wariness × dispersion, 0, 1)) × body_mass
```

composed from the resolver's own `combat::blows_struck` / `combat::units_brought_down` and the
retreat's own `fauna::stay_fraction`, so it is the take model read as a rate rather than a second
copy of it. It sees **no** carry tier, crew size, escapement floor or quantiser — every term it drops
is a property of the *band* or the *herd* rather than of the kit, which is what makes it a fair
comparison between two kits against one quarry.

> **A CONFIG PREDICATE (`mass < X && wariness > Y`) WAS REJECTED.** Those facts already exist twice —
> the trap declares `max_body_mass 1.0` and `dispersion 0`, the species declares `body_mass`,
> `wariness` and `defense` — and a third copy would drift on the first retune. It is the same mistake
> this file already records rejecting twice: `dispersion` multiplies the species' own `wariness`
> rather than reading a "jumpy" flag, and `max_body_mass` reads `body_mass` rather than a
> `size_class`, both explicitly to avoid a second authority. A mass/wariness threshold would also be
> **silently wrong on `defense`**, which is what actually zeroes a trap party on a Marsh Grazer.

### Scored at the FRESH tier — wear must not enter

Every kit is scored against `BandEquipment::default()`, so a herd's default is a property of
**quarry × roster**: a per-world constant per herd, which cannot reshuffle under the player as their
spears wear down. Scoring live would do exactly that — a dry `big_game` party falls to the bare
hand's `attack 1`, a 20× cut on a `defense 0` warren, enough to flip any margin. It is the same rule
the picker's greying follows. Pinned by
`kit_selection::a_herds_default_kit_does_not_move_when_the_band_wears_its_kit_to_dry`.

### A near-tie keeps the job default — `quarry_default_kit_margin`

The winner replaces `default_kits.hunt` only when it scores more than
`(1 + quarry_default_kit_margin) ×` the default's own score. Without a margin the published default
flips on a trivial retune and the player watches their sheet move for reasons they cannot see. **A
default that scores `0` is beaten by anything positive** — "better than nothing" needs no margin, and
a margin cannot be expressed against zero. Ties resolve to the **earliest roster entry**, because the
fold keeps only a strictly greater score.

Measured against the shipped roster at `0.25`, the whole outcome is a clean split at the trap's
`max_body_mass`:

| quarry | body mass | job default | best | ratio | published default |
|---|---|---|---|---|---|
| Wild Fowl | 0.13 | 0.455 | 1.300 | 2.86 | **`trapping`** |
| Rabbit Warren | 0.27 | 0.675 | 2.700 | 4.00 | **`trapping`** |
| Forest Grouse | 0.47 | 1.253 | 3.133 | 2.50 | **`trapping`** |
| Snow Hare Warren | 0.60 | 1.000 | 4.000 | 4.00 | **`trapping`** |
| Silt Catfish | 0.67 | 4.020 | 6.700 | 1.67 | **`trapping`** |
| Desert Gazelle and everything above | ≥ 3.3 | — | ties | 1.00 | `big_game` |

**Nothing is near the line.** The narrowest genuine win is the Silt Catfish's `1.67×`, well clear of
`1.25`; every large-game row is an exact tie, because a trap grants no attack past its bound and
`none` carries no weapon at all, so both score exactly what the bare hand does.
`kit_selection::a_narrow_win_keeps_the_job_default_until_the_margin_lets_it_through` sweeps the
lever against the roster's *own* narrowest win rather than against a literal, so a retune moves the
threshold with the game.

### A PEN is not a scoring question — the source axis answers first

`fauna::herd_default_hunt_kit` is the one seam every no-kit-named surface resolves through, and it
puts a **source-axis** test in front of the score:

> A corralled herd's default is the kit that supplies `EquipmentStat::HuntCarry`; every other herd's
> is the score's winner.

**The scorer answers the wrong question for a pen.** `per_hunter_take_biomass` prices a *stalking*
take — reach against the species' own `engage_rate`, at the wild retreat — so it scored a corralled
Rabbit Warren exactly as it scored one on the range and published `trapping`, whose contribution at a
pen is nil. A pen has no fight for the scorer to price, so the one axis it can still be scored on is
the **carry**, and the earliest hunt kit supplying `HuntCarry` is `big_game` (see "Carry is carry" —
this picks a kit to OPEN ON and never a rate). That is the same axis the picker's greying and
`KitRoster.priced_source` already read off the source (`.claude/rules/client/labor-ui.md`), so it is
one rule with three readers rather than a special case beside the score.

> **⛔ It is NOT that a pen resolves no fight.** It does, at the species' own `defense`, since §4.9
> item 12b (`husbandry.md` → "THE TAKE RUNS ITS THREE STAGES AT EVERY RUNG"). What the *scorer* cannot
> price is the stalking approach a pen never makes — `per_hunter_take_biomass` reaches against
> `engage_rate` at the wild retreat, and there is neither at a pen. The source-axis rule stands on the
> **carry** being the one axis left to compare kits on, not on an exemption from fighting.

**The kit is DERIVED, not named** — `EquipmentConfig::kit_supplying(job, stat)` returns the earliest
hunt kit, in file order, whose live items declare the stat at the fresh tier. *"Nothing resolves a
stat by naming an item"* applies to kits too: no kit id is spelled in the sim, only in a test
fixture, so a roster that moves the sled to another kit moves the pen's default with it. **No such kit ⇒ fall through to the score**, which is the honest answer: nothing on this roster
can work a pen properly, so the herd keeps whatever the range comparison chose rather than
publishing an empty selection.

**Wear does not enter here either.** `kit_supplying` resolves against `BandEquipment::default()`,
because *which* kit supplies a stat is a property of quarry × roster, not of how worn one band's
gear is — the same rule the score follows and the picker's greying follows.

Capture-side this is a **second per-species quote table** (`penned_parties` beside `quoted_parties`
in `snapshot/capture.rs`), not a per-herd resolution: the axis is a property of the herd but the
quote is a property of the species, so each map is still one memo per species and a herd row is
still one probe.

### It is resolved SIM-side, and every command boundary agrees with the wire

`handle_assign_labor`'s **no-kit-named** path resolves the *herd's* default for a `LaborTarget::Hunt`
(`default_kit_for_target` → `EquipmentConfig::resolve_kit_or`). If the client picked a display
default while the command still resolved `default_kits.hunt`, the sheet would open on Trapping and
the command would run Stalking — the same silent substitution *"an unknown id … is a command
failure, never a silent fall back"* exists to prevent, arriving through the **absent-token** door.
The named path is untouched and is still the only validated one. `LaborAssignment` stores the
*resolved* choice, so a replayed command is unaffected.

**The raiding verb resolves through the SAME seam** — `resolve_raid_kit` builds a
`LaborTarget::Hunt` naming the raid's herd and hands it to `default_kit_for_target`, rather than
carrying a second resolution. A raid that took `default_kits.hunt` on the absent token while the herd
published its own is the launch-sheet form of the same defect: the client's sheet reads
`defaultKitId` and asks its forecast at that id, so the forecast the player committed from would
**not** be the one the party went out on. The
kit is still resolved before the party is drawn off the band, so a bad id refuses the launch outright.

`Expedition` stores the *resolved* choice and prices its whole life from it, so a raid launched on
the herd's default keeps that kit even after the herd is penned or the roster is retuned.

**`default_kits.hunt` stays the fallback and the answer for every surface with no quarry**: a
Forage / Scout / Warrior row, a herd id the registry does not carry, a species the roster cannot
resolve, a band's own `hunterAttack`, and `HuntingParty::builtin_equipped`. That is now the stated
reason `validate` rejects a mass-bounded attack in it — see the callout above, whose old reason
(*"the capture builds one party for every herd"*) the per-herd resolution retired.

The shipped surfaces are pinned end to end, each against the **published** id rather than against a
re-derivation, because the claim is that two surfaces agree and a re-derivation agrees with itself:

| test | pins |
|---|---|
| `kit_selection::a_warren_defaults_to_the_trap_and_a_deer_to_the_spear_on_the_wire` | the score, off the **encoded** envelope, with an `assert_ne!` liveness half |
| `kit_selection::a_corralled_herd_defaults_to_the_pen_kit_and_a_wild_one_of_the_same_species_does_not` | the source axis — the same species, penned and ranging, compared **to each other**, so a constant fails |
| `server::tests::a_hunt_row_with_no_kit_named_stores_the_kit_the_wire_published_for_that_herd` | `assign_labor`'s absent-token path |
| `server::tests::a_raid_with_no_kit_named_launches_on_the_kit_the_wire_published_for_that_herd` | `send_denial_raid`'s, with the same `assert_ne!` against the job default |

## On the wire

`PopulationCohortState` carries seven append-only kit fields (`sim_schema/schemas/snapshot.fbs`,
captured in `snapshot/population.rs` through the `BandKitLevers` bundle so the resolution happens in
one place):

| Field | Meaning |
|---|---|
| `kitItemConditions:[KitItemCondition]` | **One row per item the config carries** — `itemId` + `remaining` on the 0–100 scale, `0` = dry. It replaced three fixed floats (`huntingKitDurability` / `sledKitDurability` / `basketKitDurability`), which are off the wire. **Driven by the CONFIG's item table, not the band's sparse ledger**, so an item is never missing from the list — but since the count slice an item the band does not **own** reads `0`, not full, and `remaining` is the condition left on the **serving batch** (the most-worn live one), which is what makes it a fuel gauge for the unit actually in hand. **`count` rides beside it** since the crafting wire stage, and it is what stops a client inferring ownership from a condition of zero: `remaining == 0` means *owns none*, never *"owns one that is dry"* — a batch with no units left is removed. Which of *worn out* / *never made* a zero is, is `equipmentBatches`' answer (`crafting.md` → "On the wire"). **`workersHolding` / `workersOnQuotedJob` ride beside both** since the partly-equipped slice, and they are ONE SENTENCE — *"`workersHolding` of `workersOnQuotedJob`"*. `count` is UNITS owned, the numerator is PEOPLE reached (the two differ whenever the band is short or holds the spawn's reserve), and the denominator is the head count of the rows the item is quoted over. **Quoted over every assignment whose resolved kit carries it**, summed — see below |
| `equipmentBatches:[EquipmentBatchState]` | **One row per BATCH**, plus one `count: 0` row per config item the band owns none of — `itemId`, `tierId`, `grade`, `count`, `remaining`, and the **life wording in use quanta, never percent**. It is the crafting arc's field; the rationale, the `Worn out` / `Never made` split and the `BandEquipment::retired` tally it needed are in `crafting.md` → "On the wire" |
| `hunterAttack:float` | The band's resolved per-hunter `attack` (1 bare / 20 kitted) — the numerator of the roll's landing chance against a herd's `HerdTelemetryState.defense`. **It is the BEST-EQUIPPED crew's tier, not the whole band's**, and `huntCrews` is the rest of the party — see below |
| `huntCrews:[BandKitCrew]` | **How this band's gear divides its HUNT workers** — `workers` + that run's own `hunterAttack` + the `itemIds` it holds, best-equipped first, `Σ workers ==` the hunt head count. **Never empty**: a uniform band is one row |
| `huntCarryPerWorkerBiomass:float` | The band's resolved per-worker **hunt** haul rate (40 sledded / 12 sledless) |
| `forageCarryPerWorkerBiomass:float` | The band's resolved per-**gatherer** throughput, *before* the tile's seasonal weight (8 with baskets / 1.6 bare-handed) |
| `kitTiers:[BandKitTiers]` | **What EVERY offered kit would grant this band, at its live wear** — one row per roster kit (`kitId` + **eight** of the tiers `KitOption` carries: `attack`, the two mass bounds, `huntCarryPerWorkerBiomass`, `forageCarryPerWorkerBiomass`, `scoutVantageRange`, `dispersion`, `exposure`), **plus the build trio and the carry coverage pair** — the two things that are facts about the band's LEDGER rather than about the kit, so `KitOption` cannot carry them. See below: it is the resolved answer, and a client must not re-derive it. **`expeditionSightRange` is the one `KitOption` tier that has no twin here**: it describes what a *detached party* observes at, resolved against that party's own kit and its own wear, so a resident band's live-ledger row has no reading of it to give |
| ~~`penCarryPerWorkerBiomass:float`~~ | **REMOVED FROM THE WIRE, on all three tables** (issue #543). It read *"the band's resolved per-**keeper** pen collection rate (40 with a sled / 12 without)… resolves through `EquipmentStat::PenCarry`, so a Hunt row on the stalking kit works the pen at the bare rate"*. **A keeper's rate IS `huntCarryPerWorkerBiomass`** — see "Carry is carry" — so the field could only republish that one under a second name, which is the second-producer shape this wire keeps deleting. The slots were **deleted rather than `(deprecated)`**: rollback replays an in-memory `CommandLog` (origin `SimState` + ordered commands), nothing writes a snapshot buffer to disk, and the only on-disk FlatBuffers are `xtask decode-guard`'s gitignored, regenerated fixtures — so no persisted buffer could be renumbered by the removal |
| `scoutVantageRange:float` | The sight range each posted vantage reveals at (2 with wayfinding gear / 1 without). **How far the vantages are posted is not a kit axis** — it follows from the scouting range and this sight — and `calculate_visibility` rounds this to whole tiles |
| `warriorAttack:float` | The band's resolved per-**warrior** `attack` (1 bare / 6 with clubs) — the defending contingent's side of `advance_predator_raids`. The same stat and the same seam `hunterAttack` resolves through, quoted at a different kit |

**They are separate fields on purpose.** A band can be out of baskets with its sled untouched, and it
fights raids with clubs while it hunts with spears; a client that rendered any of them on another's
row would be repeating the defect the three-kit split corrected.
`HerdTelemetryState.perWorkerBiomass` and `ForagePatchState.perWorkerBiomass` both stay the *equipped
reference* rate: neither a herd nor a patch has a band to resolve a tier against.

**The last two were published per KIT before they were published per BAND**, and that gap is what
they close: `KitOption` has carried `scoutVantageRange` / `attack` since the roster expanded, so the
picker could quote a fresh kit's numbers while no readout could state a scout's actual reach, a
warrior's actual tier, or the cliff when either runs dry.


The kit selection adds the fields below, all append-only. `HerdTelemetryState` carries no
`huntTripEstimatesKitId` / `denialEstimatesKitId`: such fields would only disclaim the estimate
tables, which are gone.

| Field | Meaning |
|---|---|
| `SubsistenceSection.kits:[KitOption]` | **The roster, once per world** — `id`, `displayName`, `jobs`, `itemIds`, and the tiers each kit grants a party whose components are **fresh** (`attack`, `huntCarryPerWorkerBiomass`, `forageCarryPerWorkerBiomass`, plus the appended `scoutVantageRange` and `expeditionSightRange`), so the picker renders real numbers without a second copy of the TOE table. **The two sight fields are not one number read twice** — a posted vantage and a ranging party are different observers with different *bare* readings (1 tile against 6), so a launch sheet quoting the vantage's would understate a bare party's reach sixfold |
| `SubsistenceSection.defaultHuntKitId` / `defaultForageKitId` / `defaultScoutKitId:string` | What each verb runs on when the player names none — **and, for Hunt, only where there is no quarry to score against**; a herd names its own below. The last two arrived with the expanded roster; before it the band-wide roles had no kit axis and so no default to name |
| `PopulationCohortState.kitId:string` | Which kit the row's **hunt-job** tiers are quoted at — an in-flight party's **own** kit (one kit, so it covers *every* tier on that party's row), a resident band's **hunt job default** (a band has one kit per assignment and this row is per cohort). See "One choice per JOB" below for the three tiers it deliberately does **not** answer for on a resident band |
| `LaborAssignment.kitId:string` | The kit that row's yields are priced at, **resolved** — never "unspecified" and never `""`: a band-wide role publishes its own job's default now |
| `LaborAssignment.kitWorkersHolding:float` | **Workers on THIS row holding a complete `kitId` kit**, over the `workers` already on the row — *"2 of 4 outfitted"*. Before it a work row structurally could not say it was short: it named its kit and nothing about how far that kit went. It is the **`min` over the kit's items** of that row's `workers_holding`, because three spears and no sled field *zero* stalking kits rather than three; the per-item reading is `KitItemCondition.workersHolding`, which is where a readout goes to name *which* thing is missing. **`== workers` when the kit carries nothing** — `none` has nothing to be short of, and a `0` there would read as *everybody short* |
| `KitOption.itemIds:[string]` | **Which items the kit carries** — its `equipment.json` `uses` list verbatim, in config order (`big_game` → `["spears", "sled"]`). The tiers beside it are numbers and name no item, so without this a durability readout has to guess which component produced them — and the guess was `attack → "spears"`, which quoted a Trapping party the spears' condition. An **empty** list is a real answer (`none` carries nothing), never "unknown" |
| `HerdTelemetryState.defaultKitId:string` | **The kit THIS HERD wants** — what the hunt compose sheet opens on, and what `assign_labor … hunt <herd> <n>` **and both raiding verbs** resolve with no `kit` token. Derived at the fresh tier from the take score against the species, *except* for a **corralled** herd, which takes the kit supplying `EquipmentStat::HuntCarry` (a pen has no stalk to score — see "A PEN is not a scoring question"). **It names the kit the sheet OPENS ON, never a rate**. Empty only for a species the roster cannot resolve, which falls back to `defaultHuntKitId`. See "Which kit a QUARRY wants is DERIVED" |

### `huntCrews` — the composed party, because ONE tier per band says the reassuring half

`hunterAttack` publishes one resolved number per band, and a client is forbidden from re-deriving a
step-down for itself (see `kitTiers` below). For a **partly-equipped** band that one number is the
*best-equipped* answer for everybody — wrong in the reassuring direction, which is the failure #520
names.

**The player-facing fact that matters is the GATE.** `max(0, hunterAttack − defense)` decides whether
a species can be taken *at all*, so the honest answer for a mixed party is *"ten of your seventeen
hunters can take this; seven cannot"*. `huntCrews` is that sentence: one `BandKitCrew` per run, with
that run's own **flat** tier and the items it holds, best-equipped first, workers summing to the hunt
head count.

- **`hunterAttack` keeps its meaning and stays**, documented in the schema as the best crew's tier
  with a pointer to `huntCrews` beside it. It is **read off `hunt_crews[0]`** in
  `snapshot/population.rs` rather than resolved a second time, so the schema's promise is true by
  construction and the two cannot drift.
- **Never empty**, the same rule `KitCoverage` follows sim-side: a client must not have to tell *"no
  crews"* from *"one crew holding nothing"*. A band with **nobody on the hunt job** publishes one row
  at `workers 0` carrying the tier one hunter *would* be at — which is the number `hunterAttack`
  states for that band, so the two agree there too.
- **Resolved off the band's live ledger through `coverage`**, the same seam the take runs through —
  not a second path to the same answer.
- **An in-flight party's head count is its own workers**, because a party carries one kit and works
  no sources: its `LaborAllocation` is empty, and reading a `0` off that would publish an outfitted
  raid as holding nothing.

**`KitItemCondition.workersHolding` / `workersOnQuotedJob` are the same fact one level down, and
they are ONE SENTENCE** — *"spears 87 · **10 of 17**"*, with no client dividing anything (it could
not: `workers_per_unit` and which job is staffed are both sim-side). `count` is UNITS, the numerator
is PEOPLE, and the two differ whenever the band is short **or** holds the spawn's reserve.

**The denominator is not optional garnish.** Without it only the hunt is renderable, because
`Σ huntCrews.workers` is the only job head count on the wire — so a *spears* shortfall could be
stated and a **basket's, club's or wayfinding's could not**, which is the quiet half of the same
reassuring-direction failure `huntCrews` exists to remove.

**Both are folded out of ONE set of per-row coverages — every assignment whose RESOLVED kit carries
the item**, so the pair can never describe two different sets of rows, and the per-item readout and
the per-row `kitWorkersHolding` beside it are the same coverages read twice. They are the very
coverages the take was armed from, off the one band-wide item budget, so the wire and the take cannot
disagree by construction. An item **no** assignment carries reads `0` on both.

> ⛔ **THE RULE IT REPLACED QUOTED EACH ITEM AT `default_kits.<job>`, and on a band running anything
> else it lied in both directions at once.** The reported band staffed two `trapping` rows, eight
> hunters between them, against four traps. It published `spears 4 of 8` — a shortfall on gear **no
> row was using**, denominated in the whole hunt job's head count — while `traps`, the thing the band
> was actually short of, published `0 of 0`, which the schema defines as *"nobody is staffed, do not
> warn"*. The one readout that could have spoken was silent about the real problem and wrong about a
> fake one.

A **detached party** carries one kit across every job, so its rows are quoted at that kit over the
whole party head count — unchanged, and the case the *"empty allocation"* arm above exists for.

The **tie-break is gone with the rule**: summing over every carrying row leaves no tie for
`PopulationCohortState.kitId` to break, which is why that sentence no longer appears on either field.

> **TWO ZEROS A READER MUST NOT CONFUSE.** `workersOnQuotedJob == 0` is *nobody is staffed on that
> job* — *"0 of 0"*, nothing was needed, not a warning, and nothing may divide by it. A **positive**
> denominator with `workersHolding == 0` is the real shortfall: the job is staffed and every worker
> on it is at the unequipped tier. (A third `0/0` is an item no quoted kit carries — a bench tool —
> and `count` beside it is what separates that from *"the band owns none"*.)

All of it is pinned **off the encoded envelope**, in pairs, because each claim alone passes on a
dead field:

| test | pins | its pair |
|---|---|---|
| `a_band_short_of_spears_publishes_one_hunt_crew_per_run` | two crews, the workers summing to the head count, the armed row equipped and the bare row intrinsic | `::a_fully_armed_band_publishes_exactly_one_hunt_crew` — *"exactly one row"* alone would pass on a sim that had stopped dividing anything |
| `a_gear_row_publishes_the_head_count_of_the_job_it_is_quoted_at` | a **gathering** band short of baskets reads *"2 of 4"* at the FORAGE head count, which the hunt's says nothing about | the same band's spear row reads `0 of 0` in the same frame |
| `a_job_nobody_is_staffed_on_publishes_a_zero_denominator_rather_than_an_absent_row` | `0 of 0` on two unstaffed jobs, with the row still present, and the baskets zero proven to be about the STAFFING (the band owns some) | the hunt row it is staffed on reads `4 of 4` in the same frame — a sim publishing zeros everywhere would pass every other assertion |
| `a_gear_row_is_quoted_over_the_rows_whose_kit_carries_it` | the reported band exactly — two `trapping` rows, eight hunters, four traps: `traps` reads `4 of 8` | `spears` reads `0 of 0` in the same frame **and** the band is shown to own spears, so the zero is about the rows and not the stock |
| `two_hunt_rows_naming_one_kit_cannot_arm_more_hunters_than_the_band_owns` | the published reach sums to the traps owned, two of four on each row, and the take falls | the same fixture stocked one trap per hunter arms every row in full and takes more |
| `two_rows_on_different_kits_cannot_each_sled_a_full_crew` | the sled is quoted over BOTH rows that carry it and reaches four of eight — the case a kit-id grouping would have missed | the per-row reach is the `min` over the kit's items, so each row reads 2 |

### `kitTiers` — the resolved per-band answer, because the derivation is impossible on the wire

`PopulationCohortState.kitTiers` publishes, per band, what **each** roster kit would grant it *right
now*. The world-level `SubsistenceSection.kits` stays — it is the picker's list and the fresh-kit
reference — and this is the same nine numbers resolved against the band's own `BandEquipment`.

**A client must not step a tier down for itself**, and this is the field that makes that unnecessary.
It is also the field that makes it *possible* to be right, because stepping down cannot be done from
the wire at all:

> Stepping a tier down needs the **axis → item** mapping, and that mapping is **per kit**: `big_game`
> supplies `attack` from `spears`, `trapping` supplies it from `traps`. `KitOption.itemIds` names
> what a kit carries but not what each item is *for*, and no rule over that list recovers it —
> set-cover and positional order both mis-assign, *"any item live"* keeps a kit at full tier with its
> weapon dry, and *"all items dry"* keeps it at full tier with only the sled left.

The live symptom of guessing: a band with **fresh traps and dry spears** repriced to the bare hand
under `trapping`. Same root cause as the pre-launch estimate tables this arc retired — a fact the sim
knows that the wire does not carry — and the same fix.

**One arithmetic, three call sites.** `EquipmentConfig::resolve_kit_tiers` is the single resolver:
`snapshot::kit_roster_states` calls it per kit over a **fresh** ledger, `snapshot::population_state`
calls it per kit over the **band's** ledger, and `forecast_query` resolves the same seams for the
party it prices. It was extracted rather than copied precisely because this field would otherwise
have been a third transcription of the same nine calls.

> **A kit axis that is resolved BESIDE that call is an axis one of the readings will lose.** The pen
> and the vantage were: `kit_roster_states` open-coded
> `pen_per_worker_biomass_capacity` / `scout_vantage_range` next to the resolver, and the per-band rows
> — built from the resolver's output alone — therefore went to the wire without them. A picker asking
> what the kit *under the cursor* would grant fell back to the roster's **fresh** tier for exactly
> those two, so a pen compose sheet read **40 per keeper** while the sim collected **12** with the
> handling gear dry, and a Scout role card read **2 tiles** of sight while `calculate_visibility`
> revealed at **1** with the wayfinding gear dry. Both wrong in the *reassuring* direction. Both are
> inside `ResolvedKitTiers` now, and both call sites read them from there.
>
> **`warriorAttack` is deliberately not a tenth number**: it is the same `attack` the row already
> carries, read through a different *kit*, so the warrior kit's own row answers it.

Size is bands × kits — a handful each — and it diffs out between frames when nothing wears.

Pinned by `kit_selection::a_bands_published_tiers_step_down_per_kit_by_which_item_that_kit_actually_uses`,
which wears one band's spears to the cliff, leaves its traps untouched, and asserts **both** that
`trapping` keeps its attack and that `big_game` loses it — the pairing, because asserting only the
first would pass on a sim that had stopped stepping tiers down at all. It also asserts the shared
**sled**'s haul tier is unchanged on both kits, which is what a naive "any item in this kit is dry"
rule would break.

Its twin
`::a_bands_published_pen_and_vantage_tiers_step_down_per_kit_at_the_item_that_supplies_them` does the
same for the two appended axes — the **sled** and the wayfinding gear worn to the cliff, `big_game`'s
pen rate and `wayfinding`'s reach each falling to the bare tier while `gathering` (which supplies
neither) is unmoved and `big_game`'s **spears** keep their attack tier. **Every assertion is paired against
the same row read BEFORE the wear**, because *"the pen rate is 12"* passes on a table that publishes
12 for everything and *"it is unmoved"* passes on a table that never moved.

### One choice per JOB, not one per tier — and `kitId` names only one of them

A resident band holds **one kit per assignment**, so a cohort row that carries six resolved tiers is
quoting **four** different kits at once. `population_state`'s `job_choice(job)` is the single seam:
an in-flight party's own kit if it has one, otherwise that **job's** default.

| tier | resolved through | rides the wire as |
|---|---|---|
| `hunterAttack`, `huntCarryPerWorkerBiomass` | the **hunt** default | `PopulationCohortState.kitId` |
| `forageCarryPerWorkerBiomass` | the **forage** default | `SubsistenceSection.defaultForageKitId` |
| `scoutVantageRange` | the **scout** default | `SubsistenceSection.defaultScoutKitId` |
| `warriorAttack` | the best weapon in camp the army may wield (`battles.md`); there is no warrior kit | `PopulationCohortState.warriorAttack` |

**A PEN IS ON THE HUNT ROW and needs no field of its own** — a pen is worked from a Hunt assignment
*and on the Hunt row's own carry* (issue #543), so `huntCarryPerWorkerBiomass` answers for it and
`kitId` answers for that.

**Pairing any of the other three with `kitId` reads the wrong kit's tier**, and each mis-pairing is a
concrete wrong number: a gathering rate off `big_game`, which carries no basket component; a vantage
off a kit with no wayfinding gear; a warrior's `attack` off the hunt kit's spears (20 instead of the
club's 6). There is deliberately **no** second per-cohort `*_kit_id` field — each of those three
defaults already rides the wire once per world, and the per-crew truth is the assignment row's own
`LaborAssignment.kitId`, so a per-cohort copy would be a third home for a fact that has two.

**These five answer at the JOB DEFAULT, and that is a different question from the one `kitTiers`
answers.** A readout with **no kit selected** — the band's gear line, a role card's own tier — wants
this band's tier at the kit it would actually use, which is what the flat fields are. A picker wants
what the kit **under the cursor** would grant, which is that kit's `kitTiers` row. Both are per band
and both are resolved sim-side; neither is derivable from the other, because the job default is one
kit and the picker offers all of them. `scoutVantageRange` rides **both tables** for exactly that
reason, and the flat field is not redundant with the rows beside it.

Pinned by `kit_selection::a_resident_bands_published_kit_answers_for_the_hunt_tiers_only` and its
twin `::a_resident_bands_appended_tiers_each_answer_for_their_own_jobs_default`, which compare the
numbers a client would actually mis-pair rather than the wording. The party side —
`::an_in_flight_partys_appended_tiers_are_all_quoted_at_the_kit_it_was_sent_with` — sends the party
out with the **stalking** kit, whose appended tiers all differ from the job default each would
otherwise resolve to, so a resolution reaching for a default fails every one.

### `SubsistenceSection.equipmentConfigJson` — the designer catalogue, and the one blob on this wire

The whole effective `EquipmentConfig`, `serde_json`-serialized into a single string. It exists so the
Workbench's designer pages can print the TOE configuration **as it is**, key by key: a dial added to
`equipment.json` appears with no client edit and no schema edit, which is exactly what a typed field
per key cannot do.

**Only the Workbench may consume it.** It is a read-only catalogue with **no gameplay consumer** —
nothing in the HUD or the sim reads it back, and nothing branches on it. A gameplay readout that
wants one of these numbers gets a **typed field of its own**; reaching into this string to dodge a
schema change is how a blob becomes a second, untyped wire contract.

**The STRUCT is serialized, never the file** (`snapshot/capture.rs::serialize_equipment_config`), and
that decides two things at once: it publishes what the sim is actually *running*, so an
`EQUIPMENT_CONFIG_PATH` override is reflected; and `equipment.json`'s `_comment*` keys are not struct
fields, so the prose never reaches the wire. A serialization failure publishes `""` and warns — a
designer page must not be able to fail a frame.

A per-world constant, so it is a `Whole<String>` baseline like the roster and is re-sent only on a
world rebuild. Pinned by
`kit_selection::the_published_equipment_config_json_round_trips_to_the_config_the_sim_runs`, which
reads the string **off the encoded envelope** and feeds it back through
`EquipmentConfig::from_json_str` — the failure it exists to catch is a field that serializes under a
different name than it deserializes, which no compiler and no check against the live struct sees.

## Balance

The shipped opening is **unchanged** — a start-kitted band hunts and gathers at exactly the numbers it
always did. What is new is the state below each cliff. Measured on the shipped ~17-worker starting
band (a 30-person band at `initial_distribution`'s 59.3% working), one turn:

| hunt (Red Deer, `engage_rate 1`, `body_mass 15`, `wariness 0.65`, fat herd) | sledded | sledless |
|---|---|---|
| per-worker haul rate | 40.0 | 12.0 |
| animals engaged → animals that stay | 17 → ~5.95 | 17 → ~5.95 |
| whole animals the pack can seat | 45 | 13 |
| biomass hauled home | ~89 | ~89 |
| food income (`hunt.provisions_per_biomass 0.02`, the rate this table was measured at; it is 0.06 now) | ~1.79 | ~1.79 |

**On THIS species at THIS party size the sled cliff does not bite, and the retreat is why.** The
sledless pack seats 13 whole deer and the retreat leaves ~5.95, so both tiers haul the same take —
where at `wariness 0` all 17 would stay and the sledless pack would bind at 13, a 255 / 195 split.
The cliff still bites wherever the stayers outnumber the sledless seat: a bigger party,
a lighter body, or a species the roster made less wary. **Not compensated here** — same reason, same
issue (**#491**).

| gather (the starting band's own patch, floor `0.0`) | with baskets | bare-handed |
|---|---|---|
| per-worker gather rate | 8.0 | 1.6 |
| biomass gathered | 136 | 27.2 |
| food income (at the patch's ~0.066 provisions/biomass) | ~9.0 | ~1.8 |

**The gather food income is the one figure here that is not config × workers.** A patch converts
biomass to provisions at the weighted `provisions_per_biomass` of the species the map *realized* on
it (the roster spans 0.04–0.08), so the conversion above is a property of the patch this was rolled
on and moves with the map seed. Every other cell is the worker count times a number in
`equipment.json` or `fauna_config.json`.

**A known config skew, not a model problem:** a per-kill charge is species-blind, so a party on
`Wild Fowl` (10 engaged per hunter → 170 engaged, `wariness 0.65` → ~59.5 kills a turn) burns the
same hunting kit in **~4 turns** where the deer party gets ~42 — an order of magnitude, whatever the
absolute figures settle at. The lever if that proves to wreck pacing is a per-species use cost, never
a turn clock.

**The roster is a per-world constant**, so it diffs out on every frame after the first
(`Whole<Vec<KitOptionState>>` in `snapshot/capture.rs`) and is re-sent only when the world is rebuilt
on new tuning.

See Also: `combat.md` (the resolver and the `person` roster row the attack tier composes onto),
`yield-forecast.md` (the forecast-equals-actual invariant both seed arms preserve),
`docs/plan_early_game_labor.md`, `docs/plan_hunt_through_combat.md` §4.8.


## The Warrior row has no kit (battles)

The `warrior` kit, `default_kits.warrior` and `EquipmentConfig::warrior_profile` are gone; `assign_labor` refuses a
kit on `warrior`. `KitJob::Warrior` survives as a **wielder** (`ItemDefinition::wield`, `KitJob::WIELDERS`), and the
Warrior and militia jobs both read `default_kits.militia` (`none`). The army is armed from the shelf by each weapon's
`wield` block (`battles.md`). `army_weapon` (top-level key in `equipment.json`, `clubs`, validated to name an item
whose `wield` lists `warrior`) is the item the Warrior row's `kitToe` line asks for, so auto-craft keeps making it
for the camp; clubs wear per blow struck. Anywhere this file above describes the warrior kit, the Warrior row's clubs
claim or `advance_predator_raids`' warrior line, read it as this section. `warriorAttack` on the wire is the best
warrior `attack` among the weapons in camp (the `person` attack when none).

## Made-material tiers (sled `leather`, traps `corded`)

`sled` gains tier `leather` and `traps` tier `corded`: identical stats to `plain` except `starting_durability` **140** (opening value). Each is made by its own recipe from made materials (`sled_leather`, `traps_cord`); the plain recipes name `tier: "plain"`.
