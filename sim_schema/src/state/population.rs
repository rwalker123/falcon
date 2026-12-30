//! Population-section state: cohorts, demographics, labor assignments, and tasks.

use crate::state::campaign::{OpeningKitDefaultState, OpeningMaterialDefaultState};
use crate::state::economy::KnownTechFragment;
use crate::state::subsistence::MaterialPayoff;
use serde::{Deserialize, Serialize};

/// Per-faction age structure aggregated over the faction's population cohorts. The client
/// derives the dependency ratio `(children + elders) / working` for its HUD readout.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct PopulationDemographicsState {
    pub faction: u32,
    #[serde(default)]
    pub children: u32,
    #[serde(default)]
    pub working: u32,
    #[serde(default)]
    pub elders: u32,
}

/// One commodity entry in a band's local goods store (fixed-point raw quantity).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct CohortStoreState {
    pub item: String,
    pub quantity: i64,
}

/// One staffed labor demand in a band's allocation (Early-Game Labor, slice 3a). `kind` is the role
/// (`"forage" | "hunt" | "scout" | "warrior"`); `target_x`/`target_y` locate a Forage tile or a
/// Hunt herd's position readout; `fauna_id` names the Hunt target and `floor` the depth its take
/// stops at. Doubles as the client's allocation readout and the rollback-persisted staffing.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LaborAssignmentState {
    pub kind: String,
    pub workers: u32,
    #[serde(default)]
    pub target_x: u32,
    #[serde(default)]
    pub target_y: u32,
    #[serde(default)]
    pub fauna_id: String,
    /// **WHERE THIS CREW STOPS, as a fraction of the source's `K`** — the whole of what the player
    /// decides about pressure (`docs/plan_harvest_floor.md` §1), and the sole dial for it since the
    /// four harvest stances were deleted. `0.5` holds a source on its most productive biomass; `0`
    /// takes everything. `0.0` on a band-wide role (Scout/Warrior), which carries no source to stop
    /// short of. Appended (append-only).
    #[serde(default)]
    pub floor: f32,
    /// **Which named plant a Forage assignment asks a `Cultivate`/`Sow` to commit its patch to**
    /// (Flora Roster S1) — a `flora_config.json` species key, or `""` for *"pick the tile's
    /// dominant legal plant for me"*. Persisted intent, exactly like [`Self::floor`]: it rides the
    /// rollback record so a rewind restores the selection the player made, not a re-picked one.
    /// Empty on every non-Forage row. Appended (append-only).
    #[serde(default)]
    pub species: String,
    /// **WHICH PLANTS THIS FORAGE CREW CARRIES HOME** — the take selection (the selective gather),
    /// or an **empty** list for *"take the whole basket"*, which is the default and is byte-identical
    /// to every assignment sent before the field existed. Naming plants leaves the rest of the stand
    /// standing: only their summed share of the biomass is available, only their rows are converted,
    /// and only what was taken is drawn down.
    ///
    /// **It is not [`Self::species`]**, which is the *commit* crop a `Cultivate`/`Sow` names and
    /// which is inert until an improvement completes; this one is live at rung 1, on the take.
    /// Persisted intent, exactly like [`Self::species`]: it rides the rollback record.
    ///
    /// Sorted and deduplicated at the source (a `BTreeSet` on the assignment), so the order here is
    /// the keys' own ascending order and is stable frame to frame. Empty on every non-Forage row.
    /// Appended (append-only).
    #[serde(default)]
    pub take_species: Vec<String>,
    /// Provisions this source actually produced this turn (per-source food-income breakdown). Derived
    /// per-turn at capture (0.0 on a row no turn has resolved yet). Appended (append-only).
    #[serde(default)]
    pub actual_yield: f32,
    /// Provisions this source could yield without drawing down its stock this turn (forage: ≡
    /// `actual`; hunt: the herd's net regrowth). `actual > sustainable` is the overhunting signal.
    /// Derived per-turn at capture. Appended (append-only).
    #[serde(default)]
    pub sustainable_yield: f32,
    /// Minimum workers that would have produced this turn's take, **plus the hands the row's site
    /// kept with** (`upkeepHands`, rounded up — `docs/plan_site_crews.md` §4: the row is one crew
    /// that keeps first) — the **overstaffing** signal. `workers > workers_needed` ⇒ the binding constraint was not labor, so the extra workers were
    /// idle. `0` when the source produced nothing. **Derived at every rung** since the intensification
    /// ladder's slice 7 — a tended patch / Field / corralled herd used to report a hardcoded `1`,
    /// which claimed one worker could carry home whatever the land offered. Derived per-turn at
    /// capture. Appended (append-only).
    #[serde(default)]
    pub workers_needed: u32,
    /// Provisions this source **offered that the crew could not collect** — the **understaffing**
    /// signal, and the exact mirror of [`Self::workers_needed`]'s overstaffing one:
    /// `production − actual_yield`, where *production* is what the source hands over this turn (the
    /// policy ceiling on a wild/tended source, the managed rate on a Field/pen) and *collection* is
    /// `workers × per-worker throughput`. Together the pair answers both halves of "is this source
    /// correctly staffed?": `workers > workers_needed` ⇒ drop some, `wasted_yield > 0` ⇒ add some.
    /// On a Field or a pen it is genuinely food left standing; on the drawn-down rungs it stays in the
    /// stock and regrows. Derived per-turn at capture. Appended (append-only).
    #[serde(default)]
    pub wasted_yield: f32,
    /// **THE MEAT HALF of [`Self::actual_yield`]** — provisions this source produced by *killing
    /// something* (`docs/plan_pen_standing_yield.md`).
    ///
    /// **One row per herd, split on the row.** A kept herd pays both ways at once from one source
    /// and they do **not** arrive as two rows: a herd is one source, and a second row would
    /// double-count in `food_income`, which is `Σ actual_yield`. So `actual_yield` stays the total
    /// and this pair says what it is made of — `meat_yield + standing_yield == actual_yield`.
    ///
    /// **Published, not subtracted**: a client renders the two as lines and must not derive one
    /// from the other. Appended (append-only).
    #[serde(default)]
    pub meat_yield: f32,
    /// **THE STANDING HALF of [`Self::actual_yield`]** — provisions produced **without anything
    /// being killed**: milk and eggs, at the species' per-head rates times the herd's committed
    /// fraction times its rung's share.
    ///
    /// `0.0` on every plant row and every wild hunt row — nothing but a *kept* herd can pay this
    /// way — and on a **pre-commit** row even for a committed herd, which resolves the take in
    /// currency space and holds no head count. Render the line only when it is `> 0`, the rule the
    /// fodder and material lines already use. Appended (append-only).
    #[serde(default)]
    pub standing_yield: f32,
    /// **THE overhunting ⚠, answered by the sim** — core_sim's `components::take_overdraws`: does
    /// this take draw the stock below what it sustains? **Intent AND ability** — the floor is below
    /// the food peak *and* this crew's per-turn throughput out-takes the biggest one-turn regrowth
    /// between that floor and the stock standing today. A crew that settles above the floor and
    /// holds there reads `false`, whatever the dial says.
    ///
    /// It replaces the client-derived `actual_yield > sustainable_yield` test, which mis-fires on a
    /// hunt's lumpy per-turn take (a kill turn cashes a whole banked animal, spiking `actual` above
    /// the steady sustainable rate even under Sustain). `false` for every managed rung-3 source (a
    /// Field, a pen) whatever the floor and the crew.
    ///
    /// **Every surface that says "overdrawing" reads THIS field** — the mark, the tooltip's word,
    /// the map badge, the compose sheet's verdict. Do not re-derive it and do not gate it: one
    /// question, one answer.
    ///
    /// A row with no yield (Scout/Warrior, or an unresolved `SourceYield::ZERO`) is `false`.
    /// Derived per-turn at capture. Appended (append-only).
    #[serde(default)]
    pub overdraws: bool,
    /// **The steady per-turn income this source realizes** — the honest long-run average of the lumpy
    /// [`Self::actual_yield`]: `min(workers × per-worker throughput, this policy's steady per-turn
    /// ceiling)`, the pre-quantization rate. On a whole-animal (hunt)
    /// source `actual_yield` pulses (0 on wait turns, spikes on kills) while this holds steady at
    /// ~`MSY`; on a continuous forage/Field source the two are equal. The client's headline "Food
    /// /turn" reads this instead of the jumpy `actual_yield`. Derived per-turn at capture (0 on a row
    /// no turn has resolved yet). Appended (append-only).
    #[serde(default)]
    pub realized_yield: f32,
    /// **WHEN the food actually lands** — the discrete twin of [`Self::realized_yield`], from the
    /// *same* forward simulation read per turn, whole animals and all. `arrival_schedule[i]` is the
    /// food delivered `i + 1` turns from now; the length is `labor_config.arrivals_horizon_turns`
    /// (20), and `0.0` marks a turn on which nothing lands. A big-game Sustain hunt reads lumpy —
    /// zeros between hauls, totalling ≈ `realized_yield × horizon`, because quantising moves the
    /// *timing* and not the total — while a forage patch or fast game is positive in every slot, a
    /// continuous source the client draws as a solid run. **Empty** on a row that was never
    /// projected (Scout/Warrior, or an unresolved `SourceYield::ZERO`): read that as *no data*,
    /// never as famine. Derived per-turn at capture from the source's **post-take** state, so slot
    /// 0 is the *next* delivery. Appended (append-only).
    #[serde(default)]
    pub arrival_schedule: Vec<f32>,
    // **RETIRED: `trade_yield` / `realized_trade_yield`** (arc #527), with the trade-goods axis they
    // reported. Neither is on the wire.
    /// **Fodder this source produced this turn** — the second account beside [`Self::actual_yield`]
    /// (issue #449), and exactly the `min(production, collection)` the
    /// band's `FODDER` store was credited with, the wild credit; a row
    /// reports `0.0` only when its basket yields no fodder. Reported, never
    /// recomputed.
    ///
    /// **Plant-only, structurally rather than by omission**: no animal pays fodder, so every hunt row
    /// is an honest `0.0`. What it exists for is the opposite case — a sown **hay Field**
    /// (`flora_config.json`'s `hay_grass`: no provisions, positive fodder) whose compact
    /// readout said `+0.00` while it fed the band's herds every turn.
    ///
    /// **NOT food income**: `food_income` stays `Σ actual_yield`; fodder credits the band's `FODDER`
    /// store and never touches the larder.
    ///
    /// There is deliberately no `realized_fodder_yield` twin — fodder is paid by the *plant* web
    /// alone, whose forward projection is food-only, so a projected-fodder field would be a constant
    /// zero on the only web that can pay it. Read this actual. Appended (append-only).
    #[serde(default)]
    pub fodder_yield: f32,
    /// **The band [`Self::actual_yield`] sits in the middle of** — *"6–11, likely 9"*
    /// (`docs/plan_hunt_through_combat.md` §6.4).
    ///
    /// A hunt has two stochastic stages (the quarry's retreat, the fight's per-unit attack rolls), so
    /// a **pre-commit** row states an expectation rather than a promise, and this is the band the sim
    /// will pay inside. `forecast == actual` is restated accordingly: `actual_yield` is the take's
    /// **expectation** over the seed, and the take lies within `[low, high]`. **Where nothing is
    /// stochastic the range is a point** — `low == actual_yield == high`, bit-for-bit — which is the
    /// plant web, a pen, and every resolved row. A **wild hunt** is not one of them: the roster's
    /// `wariness` is authored, so an animal-web pre-commit row carries a real band. Render one number
    /// when the two agree, a range only when they differ — one rule, covering both.
    ///
    /// A **resolved** row reports the point it paid: the take happened, so there is no distribution
    /// left. Appended (append-only).
    #[serde(default)]
    pub actual_yield_low: f32,
    /// The optimistic bound — see [`Self::actual_yield_low`].
    #[serde(default)]
    pub actual_yield_high: f32,
    // **RETIRED: `trade_yield_low` / `trade_yield_high`** (arc #527). Neither is on the wire.
    /// **What this crew is BUILDING on the source** — the second, independent axis of an assignment
    /// (issue #442, `docs/plan_investment_rung_toggle.md`): `""` | `"cultivate"` | `"sow"` |
    /// `"tame"` | `"corral"`.
    ///
    /// The harvest axis is [`Self::floor`], and it is **never rewritten by the sim**. The four
    /// build verbs used to be values of the retired `policy` stance dial, so committing to an
    /// improvement vacated the player's stated stance and completion had to hand one back; with the
    /// axes split, completion clears **this** field and leaves the floor alone.
    ///
    /// Persisted intent, like [`Self::floor`] and [`Self::species`]: it rides the rollback record,
    /// so a rewind restores a half-finished build's verb rather than dropping it.
    #[serde(default)]
    pub improvement: String,
    /// **The `equipment.json` roster id this crew is working under** — what the player named on
    /// `assign_labor`, or the job's default when they named none, **resolved**: the sim never
    /// publishes "unspecified", so a forage/hunt row always names a real roster entry and the row's
    /// yields are priced at exactly it.
    ///
    /// `""` on a band-wide role (scout / warrior), which consumes no kit component and therefore has
    /// no kit axis — *"no selection to make"*, not *"no kit"*. Appended last.
    #[serde(default)]
    pub kit_id: String,
    /// **The MATERIALS this assignment credited this turn**, one entry per material id (arc #527) —
    /// the third account beside [`Self::actual_yield`] and [`Self::fodder_yield`], and the **only**
    /// one a cash Field or an inedible quarry pays into at all. Without it a wolf hunt's row and a
    /// cotton Field's row both publish their whole product as `+0.00`.
    ///
    /// **Reported, never recomputed** — exactly what `credit_material_yield` deposited at the take
    /// site, the discipline [`Self::fodder_yield`] already carries.
    ///
    /// **Empty is "no row", never zero.** Most sources pay no material. **Never summed** into one
    /// figure, and never into `food_income`, which stays `Σ actual_yield`.
    ///
    /// A **pre-commit** row publishes an empty list even where the turn will pay — see the schema
    /// comment. Appended (append-only).
    #[serde(default)]
    pub material_yield: Vec<MaterialPayoff>,
    /// **WHAT THIS ROW'S SOURCE WAS BILLED IN GOODS**, per material id — the good-side twin of the
    /// work shortfall the source tables carry (`docs/plan_standing_upkeep.md` §2.7). Empty on every
    /// rung that eats no material, which is every one on the shipped ladder but `animal:pen`.
    ///
    /// Published **beside** [`Self::material_upkeep_supplied`] rather than as their difference, on
    /// the work trio's own rule: the sim states both terms and the client renders. It is what lets a
    /// work-row note name the missing **good** — *"raise this band's Agriculture role"* is wrong
    /// advice the moment the missing thing is stone.
    ///
    /// ⛔ **NEVER ADDED TO THE WORK FIGURES.** The amounts stay separate so a full store cannot paper
    /// over missing hands; the decay rides the *worst* of the two fractions.
    #[serde(default)]
    pub material_upkeep_demand: Vec<MaterialPayoff>,
    /// **WHAT THE BAND'S STORE ACTUALLY PAID** toward [`Self::material_upkeep_demand`], per material.
    #[serde(default)]
    pub material_upkeep_supplied: Vec<MaterialPayoff>,
    // **RETIRED: `improvement_workers`** — the per-source BUILD crew, the twin of the keeper crew
    // below and retired one slice after it (`docs/plan_standing_upkeep.md` §2.5).
    //
    // **The build left the tile too.** A verb names no crew now — it appends an entry to the band's
    // ordered **build queue** — and the hands stand on the band-level `builders` role, which arrives
    // as an ordinary **row in this very list** with its head count in [`Self::workers`], exactly as
    // `agriculture` and `husbandry` do. `improvementWorkers` is off the wire.
    //
    // What survives per source is [`Self::improvement`], which the sim **derives** from that band's
    // queue entry at capture — so a client still reads *what is being raised here* off the row, and
    // still does no arithmetic to get it.
    // **RETIRED: `maintain_workers`** — the per-source keeper crew. **Maintenance left the tile**
    // (`docs/plan_standing_upkeep.md` §2.5): it is a band-level standing role now
    // (`agriculture` / `husbandry`), which arrives as an ordinary **row in this very list** with its
    // hands in [`Self::workers`], so a client reads it exactly as it reads Scout and Warrior. The
    // wire field `maintainWorkers` is gone.
    //
    // What survives per source is the *readout* — `upkeepDemand` / `upkeepSupplied` /
    // `upkeepShortfall` — whose `supplied` is now this source's **share of the pool**. It stopped
    // answering *"did you staff this one"* and started answering *"where is my pooled shortfall
    // landing"*.
    /// **THE CREW BEYOND WHICH MORE HANDS ADD NOTHING** — the sim's answer to the Work board's `+`
    /// gate and to its *"max N workers useful here"* note, on a **hunt** row.
    ///
    /// It is the crew at which this quarry's per-crew take curve stops rising, and it is *the same
    /// number the crew-take query's rows plateau at*: both come out of core_sim's
    /// `fauna::hunt_crew_take_curve`, one shipped as rows and one as this scalar, so the compose
    /// sheet and the worked row cannot quote two ceilings for one herd.
    ///
    /// # ⛔ It answers for the way this quarry is ACTUALLY worked, and the client must not ask which
    ///
    /// A roaming herd is **stalked**, so its curve carries the engagement, the retreat and the
    /// fight. A **corralled** herd is **collected** — core_sim's Hunt arm resolves a pen in its own
    /// tend branch, which `continue`s before `hunt_take` and has no engagement stage at all — so its
    /// curve is the pen's own bounds: the stock above the floor, the keepers' *husbandry*-tier
    /// throughput, and the species' handling rate with the pen's gain
    /// (`fauna::pen_crew_take_curve`). Both are real ceilings in animals a turn, and the sim picks
    /// the right one off `corralled`.
    ///
    /// **A client may not gate this field on `corralled`, or on an engagement-stage test of its
    /// own.** That is the client deciding when to disbelieve a published number, and it is the
    /// shape this field being sim-resolved exists to remove. It was briefly necessary — the field
    /// shipped resolved from a *stalking* curve for every hunt row, so a penned quarry whose
    /// `defense` bare hands could not clear published `0` and shut the `+` gate on a row whose
    /// keepers were collecting perfectly well — and the fix went in on the **sim** side.
    ///
    /// **The client cannot derive it.** A stalked take is bounded by the room above the escapement
    /// floor, by what the crew can haul, and by **what the party can bring down in a fight**
    /// (`damage ÷ durability`); the third needs `combat_config.hit_chance`, which is deliberately
    /// unpublished. A client-side quotient therefore divides by the fightless engagement reach and
    /// reads high — 2.3× on a Wild Aurochs. **Read this field; do not re-derive it.**
    ///
    /// **It counts the crew's keeping hands** (`docs/plan_site_crews.md` §2.2): each crew size on the
    /// curve hunts with the hands its keeping leaves, so the plateau is the whole crew — add nothing
    /// for keeping.
    ///
    /// **The domain is this source's own crew pool** — the hands already on the row plus the band's
    /// idle ones, the same domain the compose sheet asks its curve over. A curve still rising at the
    /// top of that pool reports the pool itself: *every hand this band has is still buying take*.
    ///
    /// `0` means **no crew is useful here**, and it means exactly that on *every* hunt row: a
    /// bare-handed party against a `defense` it cannot clear lands zero however many people it
    /// sends, and a pen with nothing above its floor hands over nothing to however many keepers
    /// stand in it (core_sim's `fauna::NO_USEFUL_CREW`). **It never means "this row has no such
    /// answer"** — a hunt row always has one, which is why the pen branch exists rather than a
    /// sentinel. It is also the value on every **non-hunt** row, which has no quarry at all:
    /// hunt-only structurally, the way [`Self::fodder_yield`] is plant-only. Derived per-turn at
    /// capture. Appended last (append-only).
    #[serde(default)]
    pub hunt_useful_workers: u32,
    /// **WHERE THE PLAYER PUT THIS ROW WHEN THE BAND RUNS SHORT** — the outermost level of every
    /// scarcity handler's ordering (`docs/plan_standing_upkeep.md` §4.9 item 9b).
    ///
    /// **It is a stated value on the row and never a place in this list.** core_sim's
    /// `set_assignment` re-pushes an edited row to the *end* of its vector, so a rank read off an
    /// index would reset itself on the very `−`/`+` the player just pressed. Send the mark with
    /// `work_priority <faction> <band> <source…> high|normal|low`; never infer one from the order
    /// these rows arrive in.
    ///
    /// **What it does, so a readout can say so.** The shedding walk still chooses its *step* exactly
    /// as before — a spare scout before a spare builder, an unimproved source before an improved one
    /// — and then takes the hand off the **lowest-ranked candidate within that step**. A rank orders
    /// candidates and never creates or removes one, so a `High` mark does not lift a row out of the
    /// step it belongs to and the last hand still comes off the last row. The band's pen feed reads
    /// it too: a short `FODDER` store and then a short larder serve `High` pens in full, then
    /// `Normal`, then `Low`, and pens on the same rank split what is left in proportion to demand.
    ///
    /// [`SourcePriorityState::Normal`] on every unmarked row and on every band-wide role, which is
    /// not a worked source and has no rank to state. Captured live from the allocation. Appended
    /// last (append-only).
    #[serde(default)]
    pub priority: SourcePriorityState,
    /// **WHICH DEPOSIT THIS CREW IS WORKING** — the other half of a working's registry key.
    ///
    /// ⛔ **ONE TILE CAN HOLD TWO WORKINGS** — a wooded highland holds timber *and* rock — so
    /// [`Self::target_x`]/[`Self::target_y`] alone cannot tell a felling crew from a quarrying crew
    /// standing on the same hex, and a client joining this row to its
    /// [`crate::state::subsistence::DepositState`] needs both halves.
    ///
    /// `""` on every row that is not `extract`: nothing else names a material. Appended last
    /// (append-only).
    #[serde(default)]
    pub material: String,
    /// **WORKERS ON THIS ROW HOLDING A COMPLETE [`Self::kit_id`] KIT** — how far this row's gear
    /// actually reaches, over the denominator already on the row ([`Self::workers`]).
    ///
    /// Before it a work row structurally could not say it was short: it named its kit and nothing
    /// about how far that kit went, so a band with four traps and eight hunters staffed across two
    /// `trapping` rows was told nothing, anywhere, and all eight were priced as if armed.
    ///
    /// **A COMPLETE OUTFIT, not a per-item count** — the `min` over the kit's items of the workers
    /// holding each, because three spears and no sled field *zero* stalking kits rather than three.
    /// The per-item reading is [`KitItemConditionState::workers_holding`] on the cohort, which is
    /// where a readout goes to name *which* thing is missing.
    ///
    /// ⛔ **One band, one set of gear.** Every row is cut from the band's ledger once, pro-rata by
    /// head count over the rows that reach for each item — so two rows naming `trapping` against
    /// four traps read `2` each, not `4` each, and rows sharing an item (the sled is in both
    /// `big_game` and `trapping`) share its scarcity however they named it.
    ///
    /// **`== workers` when the kit carries nothing** — the `none` kit has nothing to be short of,
    /// and a `0` there would read as *everybody short*. Derived per-turn at capture. Appended last
    /// (append-only).
    #[serde(default)]
    pub kit_workers_holding: f32,
    /// **THE TILE THIS ROW'S WORKERS ARE STANDING ON** — the source's own position, when the source
    /// is past the band's work range. See [`Self::party_workers`], which is the field that says
    /// whether there is a party at all.
    #[serde(default)]
    pub party_x: u32,
    /// The `y` half of [`Self::party_x`].
    #[serde(default)]
    pub party_y: u32,
    /// **EVERY HAND THIS POSTING HOLDS**, and the field that says a posting exists: `0` is the
    /// ordinary local row, where every party field beside it reads `0` too.
    ///
    /// A Hunt or Forage row whose source is past the band's work range posts a **work party**
    /// (`docs/plan_civilization_steps.md` §One work party) that walks its take home a pack at a
    /// time. It is not an entity and not a second band: the row that staffed it reports it.
    #[serde(default)]
    pub party_workers: u32,
    /// **HUNTERS ON THE ROAD, THIS TURN — LIVE.** Out with a pack or walking back without one; it
    /// moves `0, 1, 1, 0, 2…` as packs fill and hunters rejoin, which is the honest reading.
    /// `party_workers − hunters_on_the_road` is who is working the source (nobody while walking
    /// out).
    #[serde(default)]
    pub hunters_on_the_road: u32,
    /// **THE ONE-WAY WALK, IN TILES** — `max(0, hex_distance − band_work_range − road_bonus)`,
    /// measured from the apron. A road between band and source shortens it; one covering the whole
    /// run takes it to `0`.
    #[serde(default)]
    pub walk_tiles: u32,
    /// **TURNS OF THE WALK OUT STILL TO GO** — `> 0` while the whole party has not reached the
    /// source, `0` for the rest of the posting's life. Never re-raised.
    #[serde(default)]
    pub walk_out_remaining: u32,
    /// **TURNS UNTIL THE SOONEST PACK ON THE ROAD REACHES HOME.** `0` means nobody is carrying a
    /// load home — a hunter walking back empty does not count — and is the signal to drop the line
    /// rather than render a countdown at zero.
    #[serde(default)]
    pub next_load_home_in: u32,
    /// **THE PER-TURN RATE ARRIVING AT THE HOME BAND AND KEEPING** — the caravan stepped forward
    /// over `yield_average_horizon_turns` from this state: every pack that lands, per turn, net of
    /// transit rot (#706) — the take, delayed by the walk, less what spoiled on it.
    /// The number the work row prints.
    #[serde(default)]
    pub net_rate_home: f32,
    /// **HOW MANY CUTTERS THIS WORKING CAN USE, GEAR INCLUDED** (#663) — the crew whose capacity
    /// reaches the room above the row's floor: take hands at the units the row's claim settles plus
    /// the spare ones, best-equipped first, **plus its keep hands**, rounded once
    /// (`docs/plan_site_crews.md` §4). Crew-independent and not capped by the band's pool. **`1`**
    /// where nothing is reachable, **`0`** on a non-extract row. Derived at capture.
    #[serde(default)]
    pub useful_cutters: u32,
    /// **WHICH OF THIS ROW'S KIT ITEMS ARE SHORT, BY NAME** (`docs/plan_site_crews.md` §2.3) — one
    /// [`KitToeLineState`] per item the row's kit carries, wherever the row claims any of it. An
    /// item is short where `filled < required`. Empty = the row claims nothing. The builders' and
    /// Roadwork's twin is [`PopulationCohortState::pool_toe`]. Appended last (append-only).
    #[serde(default)]
    pub kit_toe: Vec<KitToeLineState>,
    /// **THIS ROW'S OWN KEEPING HANDS** — the fractional hands this row's crew spent keeping its
    /// site this turn, its own share of the bill (the source's `upkeep_hands` sums every band
    /// keeping the site). `0` on a row that keeps nothing. Appended last (append-only).
    #[serde(default)]
    pub keep_hands: f32,
    /// **What a far party's packs lose on the walk home, per turn** (#706) — transit rot over the
    /// same forecast as [`Self::net_rate_home`], which is net of it. Appended last.
    #[serde(default)]
    pub spoiled_rate_home: f32,
    /// **The shortest shelf life among this row's cargo classes that rot on this walk**, in turns;
    /// `0` when nothing rots. Appended last.
    #[serde(default)]
    pub transit_keeps_turns: f32,
    /// **A far forage row's fodder per turn arriving home** (#706) — `net_rate_home`'s twin,
    /// smoothed off the same forecast. `0` on a local row. Appended last.
    #[serde(default)]
    pub fodder_rate_home: f32,
    /// **A far row's materials per turn arriving home** — a basket's, or a hunt's or pen's hide,
    /// bone and sinew — one row per material id. Appended last.
    #[serde(default)]
    pub materials_rate_home: Vec<MaterialPayoff>,
    /// **Hands from this row still walking home** — the band's homeward walks whose source is this
    /// row's; the band's `homeward_workers` is the total. Appended last.
    #[serde(default)]
    pub homeward_workers: u32,
    /// Turns until the last of those hands is back; `0` = none. Appended last.
    #[serde(default)]
    pub homeward_all_home_in: u32,
    /// The food they carry, gross of the walk's rot. Appended last.
    #[serde(default)]
    pub homeward_food: f32,
    /// **Migration mode** — a hunt row only: the band's camp moves with the herd this row hunts.
    /// Appended last.
    #[serde(default)]
    pub move_with_herd: bool,
    /// **Hunting by need** (#798) — the hands this NEED ROW sends next turn; `0` = waiting and on
    /// every non-need row. Appended last.
    #[serde(default)]
    pub muster_crew: u32,
    /// On a DONOR source row, the hands it gives up next turn (the one muster function the turn
    /// applies). Appended last.
    #[serde(default)]
    pub lent_to_hunt: u32,
    /// On a WAITING need row, turns until a crew goes out if nothing changes (floor 1);
    /// `u32::MAX` when it never will. `0` on a sending row and every non-need row. Appended last.
    #[serde(default)]
    pub turns_until_hunt: u32,
    /// At the planned crew, turns until the animal is down, counting current wounds; `0` when no
    /// crew can be raised. Appended last.
    #[serde(default)]
    pub turns_to_kill: u32,
    /// The herd's banked wounds over the body's durability, in `[0, 1)`. Appended last.
    #[serde(default)]
    pub kill_progress: f32,
    /// On a NEED row, turns the food the kill replaces will last — the meat on hand against the
    /// band's net eating, the figure `turns_until_hunt` counts down from (`0` on every other row).
    /// Appended last.
    #[serde(default)]
    pub need_runway: f32,
    /// **Hands of this row walking back to it** - already inside `workers`, not at the source until
    /// they land (the row's take is priced on `workers - rejoining_workers`). Appended last.
    #[serde(default)]
    pub rejoining_workers: u32,
    /// Turns until the last of those hands is back; `0` = none. Appended last.
    #[serde(default)]
    pub rejoining_all_home_in: u32,
    /// The food they carry, gross of the walk's rot. Appended last.
    #[serde(default)]
    pub rejoining_food: f32,
    /// The tile-kind branch id on a `tile` row, `""` on every other (`snapshot.fbs`'s
    /// `LaborAssignment.branch`).
    #[serde(default)]
    pub branch: String,
    /// **The player's Max on a staffed row** (#871), `0` = none. Appended last.
    #[serde(default)]
    pub max_workers: u32,
    /// Hands needed to HOLD the source at the floor; `0` where nothing regrows. Appended last.
    #[serde(default)]
    pub hold_crew: u32,
    /// Hands needed to REACH the floor; `0` at or under it. Appended last.
    #[serde(default)]
    pub reach_crew: u32,
    /// The crew past which the take stops rising - pass 3's ceiling. Appended last.
    #[serde(default)]
    pub useful_crew: u32,
    /// The band order whose chief works this row (`"food"`, `"fodder"`, or the material a dig row is
    /// kept for); empty for a player-crewed row. Appended last (#860).
    #[serde(default)]
    pub order_kind: String,
    /// Whether the chief works this row (`order_kind` is not empty). Appended last (#860).
    #[serde(default)]
    pub chief_owned: bool,
    /// The share of `realized_yield` (and `arrival_schedule`) the home band cannot eat before it
    /// spoils; `0` = all of it is eaten. `realized_yield` is the walk's rot alone. Appended last.
    #[serde(default)]
    pub eaten_shortfall: f32,
    /// Of `workers`: keepers. `keepers + kitted + bare == workers` on a staffed row. Appended last.
    #[serde(default)]
    pub keepers_staffed: u32,
    /// Of `workers`: hands holding a whole kit. Appended last.
    #[serde(default)]
    pub kitted_staffed: u32,
    /// Of `workers`: bare hands. Appended last.
    #[serde(default)]
    pub bare_staffed: u32,
    /// Units of the row's material in the party's load at the source, not yet sent home. Appended last.
    pub load_units: f32,
    /// Units of that material one pack carries; `0` on a row with no party. Appended last.
    pub pack_units: f32,
    /// Turns until the next landing, the wait for a pack to fill included; `0` = none within the
    /// forecast horizon. Appended last.
    pub load_home_in: u32,
    /// The Scout row's range: tiles past the band's local range the player asked to see. `0` on
    /// every other row. Appended last.
    #[serde(default)]
    pub scouting_range: u32,
    /// Tiles past the local range the staffed scouts actually reach. `0` on every other row.
    /// Appended last.
    #[serde(default)]
    pub scouting_reach: u32,
    /// **A TRIBE'S LEVY ROW**, or the Scout row carrying the tribe's range. Appended last.
    #[serde(default)]
    pub for_tribe: bool,
    /// On a tribe member's Scout row, its share of the tribe's scouting edge (1 = a lone band's
    /// ring). Appended last.
    #[serde(default)]
    pub scouting_stretch: f32,
    /// On the Scout row, scout heads (inside `workers`) working other tribe members' sides. Appended
    /// last.
    #[serde(default)]
    pub scouts_lent: u32,
    /// On the Scout row, scout heads from other tribe members working this row's side. Appended last.
    #[serde(default)]
    pub scouts_borrowed: u32,
    /// An unarmed hand adds nothing on this take row (`StaffedCrew::bare_idle`). Appended last.
    #[serde(default)]
    pub bare_idle: bool,
    /// Hands this row's hold crew gave up to High bench orders this turn, named by the sim
    /// (`"1 to the Spears order, 1 to the Baskets order"`). Empty = none. Appended last.
    #[serde(default)]
    pub hands_to_bench: String,
    /// **Leave the kill** - a hunt row only: the player's box. Appended last.
    #[serde(default)]
    pub leave_kill: bool,
}

/// **ONE LINE OF ONE TAKE ROW'S TABLE OF EQUIPMENT** — a row of [`LaborAssignmentState::kit_toe`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KitToeLineState {
    /// The `equipment.json` item id. The client resolves it to the roster's display name; no item
    /// is spelled in client code.
    pub item_id: String,
    /// **Units the row claimed** — its take hands that would take something with the kit, over the
    /// item's `workers_per_unit`. ⛔ **Never `0`**: a line exists only where something is claimed.
    pub required: f32,
    /// **Units the band's take-gear settlement handed the row.** Exactly `required` where the row's
    /// priority tier was covered; whole units where its tier was short. **Short is
    /// `filled < required`.**
    pub filled: f32,
}

/// **THE THREE RANKS A WORKED ROW CAN CARRY** — the wire twin of core_sim's `SourcePriority`, and
/// `snapshot.fbs`'s `SourcePriority` enum.
///
/// **`Normal` is the default and is wire value 0**, because most rows sit there and a FlatBuffers
/// scalar equal to its default costs no bytes. The numbering is therefore *not* the shedding order
/// (which runs `Low`, then `Normal`, then `High`); the codec maps the two rather than casting.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
pub enum SourcePriorityState {
    /// The default: this row takes its turn like every other.
    #[default]
    Normal,
    /// Served first, and the last thing a short band takes a hand off.
    High,
    /// The first thing given up.
    Low,
}

/// **One item's remaining condition in a band's TOE** — a row of
/// [`PopulationCohortState::kit_item_conditions`].
///
/// `item_id` is `equipment.json`'s item key (`"spears"`, `"sled"`, `"baskets"`, `"traps"`), which is
/// also what a kit's `uses` list names. A client should render whatever rows arrive rather than
/// looking for a fixed set: the roster is config, and an item added there appears here with no
/// schema change.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KitItemConditionState {
    pub item_id: String,
    /// Remaining condition on `equipment.json`'s 0–100 scale, clamped at `0`. Never a performance
    /// reading — see the field's docs.
    ///
    /// **`0` means the band OWNS NONE**, not *"owns one that is dry"*. A batch that runs out of
    /// units is removed from the ledger, so a dry item and one the band never had both read `0`
    /// here; [`Self::count`] is what says whether it owns any, and
    /// [`EquipmentBatchState::life`] is what tells *worn out* from *never made*.
    pub remaining: f32,
    /// **Whole units the band owns**, across every batch. The explicit ownership statement, so no
    /// client has to infer ownership from a condition of zero.
    #[serde(default)]
    pub count: u32,
    /// **Workers this item actually reaches** — what a *"spears 87 · 10 of 17"* row counts.
    ///
    /// A unit arms `workers_per_unit` people, so [`Self::count`] (units owned) and this (people
    /// reached) differ whenever the band is short — or holds the reserve above its head count that a
    /// spawn stocks. Resolved through `EquipmentConfig::coverage`, the same seam the take runs
    /// through; a client cannot compute it, because `workers_per_unit` and which job is staffed are
    /// both sim-side.
    ///
    /// **Quoted over every assignment whose resolved kit carries the item**, summed — not at a
    /// job's default kit. The per-row terms are the very coverages
    /// [`LaborAssignmentState::kit_workers_holding`] publishes, off the one band-wide item budget
    /// the sim armed those crews from, so this row and the take cannot disagree. An item **no**
    /// assignment carries reads `0` — a bench tool, and `spears` on a band with no big-game row.
    ///
    /// A detached **party** carries one kit across every job, so its rows are quoted at that kit
    /// over the whole party head count.
    #[serde(default)]
    pub workers_holding: f32,
    /// **The denominator of [`Self::workers_holding`]** — the head count of the rows this item is
    /// quoted over, so the two are one sentence: *"`workers_holding` of `workers_on_quoted_job`"*.
    ///
    /// Published rather than re-derived, and it is the very number the resolving pass divided
    /// against — only the hunt has a head count on the wire otherwise
    /// ([`PopulationCohortState::hunt_crews`]), so a spears shortfall could be stated and a basket's
    /// or a club's could not. Both halves are folded out of **one** set of per-row coverages, so
    /// they cannot describe two different sets of rows.
    ///
    /// **Two zeros a reader must not confuse.** `0` here means **nobody is staffed** on a row
    /// carrying the item — *"0 of 0"* is not a shortfall, and nothing may divide by it. A positive
    /// value with `workers_holding == 0` is the real one: those rows are staffed and every worker
    /// on them is at the unequipped tier.
    #[serde(default)]
    pub workers_on_quoted_job: f32,
}

/// **What one kit would grant THIS band, at its current wear** — a row of
/// [`PopulationCohortState::kit_tiers`], one per kit the roster offers.
///
/// # This is the RESOLVED answer. A client must not re-derive it.
///
/// The numbers here are the sim's, resolved through the same `equipment.*` seams the take path
/// reads — so the tier a picker shows is the tier a party sent with that kit actually fights and
/// hauls at. **Do not step a tier down from [`crate::world::WorldSnapshot::kits`] by looking at
/// [`PopulationCohortState::kit_item_conditions`]**: that is the derivation this field exists to
/// stop, and it cannot be done correctly from the wire.
///
/// **Why it cannot**: stepping a tier down needs to know *which item supplies which axis*, and that
/// mapping is per kit — `big_game` supplies `attack` from `spears`, `trapping` supplies it from
/// `traps`. A kit's `item_ids` names what it carries but not what each item is *for*, and no rule
/// over that list recovers it: set-cover and positional order both mis-assign, "any item live" keeps
/// a kit at full tier with its weapon dry, and "all items dry" keeps it at full tier with only the
/// sled left. The live symptom of guessing was a band with **fresh traps and dry spears** being
/// repriced to the bare hand under `trapping` — a fact the sim knew that the wire did not carry.
///
/// Empty for a cohort captured before the roster resolved (never in practice: the roster is config
/// and always present), which reads as "no per-band tiers published" rather than "every tier is
/// zero" — a consumer must fall back to the world roster's fresh-kit numbers, not to `0`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct BandKitTiersState {
    /// The `equipment.json` roster id these tiers are for — pairs with
    /// [`crate::world::WorldSnapshot::kits`].
    pub kit_id: String,
    /// This band's hunter `attack` under this kit. **Unbounded**; the mass window is beside it.
    pub attack: f32,
    /// This band's per-hunter HUNT haul rate (biomass/turn) under this kit.
    pub hunt_carry_per_worker_biomass: f32,
    /// This band's per-gatherer throughput (biomass/turn, **before** the tile's seasonal weight).
    pub forage_carry_per_worker_biomass: f32,
    /// **The range of quarry [`Self::attack`] applies to.** `0` on either end is unbounded. It rides
    /// per band because a spent item contributes no bound either — a kit whose mass-bounded weapon
    /// has run dry has no window, and the party is on the bare hand everywhere.
    #[serde(default)]
    pub attack_min_body_mass: f32,
    /// See [`Self::attack_min_body_mass`].
    #[serde(default)]
    pub attack_max_body_mass: f32,
    /// What this kit multiplies the quarry's own `wariness` by, at this band's wear. Neutral `1.0`.
    #[serde(default = "kit_multiplier_neutral")]
    pub dispersion: f32,
    /// What this kit multiplies the hunt's injury hazard by, at this band's wear. Neutral `1.0`.
    #[serde(default = "kit_multiplier_neutral")]
    pub exposure: f32,
    /// **The sight range each posted vantage reveals at under this kit.** How far the vantages are
    /// *posted* is not a kit axis (three `labor_config.scout.*` dials); this is only how far each one
    /// sees, and the reveal path rounds it to whole tiles.
    #[serde(default)]
    pub scout_vantage_range: f32,
    /// **RETIRED — it publishes [`RETIRED_BUILD_RATE`] and nothing else.** It carried a *multiplier*
    /// on the crew's build output; the stat is now an **additive per-worker contribution off the
    /// job** ([`Self::build_work_per_worker`] beside it), because a multiplier cancels the job's cost
    /// and so saves the same *percentage* of turns whatever the job's size.
    ///
    /// The field is held at its neutral rather than removed because a client still calls its
    /// accessor. A consumer rendering a build axis must
    /// switch to the successor.
    ///
    /// **There is still no flat [`PopulationCohortState`] twin, deliberately.** The flat per-band
    /// fields answer for a readout with *no* kit selected, and a build always has one (its job's
    /// default), so a reader wanting this band's own reading takes the row whose `kit_id` matches.
    #[serde(default = "kit_multiplier_neutral")]
    pub build_rate: f32,
    /// **The extra work ONE EQUIPPED WORKER of this band delivers per turn on a build**, at its live
    /// wear (`docs/plan_standing_upkeep.md` §4.8). Neutral `0.0`; **hoes are `+0.5` per worker per
    /// turn on the plant web and hurdles `+0.5` on the animal one**.
    ///
    /// **It supersedes [`Self::build_rate`]**, which is retired and now publishes only its neutral —
    /// that stat was a multiplier on the crew's output and this is an addend on the same account.
    /// `0` here means *this crew's tools add nothing to what it delivers*, which is the honest
    /// reading for every kit but the two builders kits on the shipped roster.
    ///
    /// ⛔ **THE UNITS CHANGED.** It shipped as *"work units taken **off the job**"* at `8.5`
    /// (`docs/plan_unit_costed_work.md` §6); a job's work requirement never changes now, so this is a
    /// rate on the crew and the two numbers are not comparable.
    #[serde(default)]
    pub build_work_per_worker: f32,
    /// **How many workers this kit can actually equip for a build out of what this band holds** —
    /// the head count at or **above** which extra hands add no further gear work. `0` = the
    /// kit carries nothing live that helps, which is every row but the two builders kits' today.
    ///
    /// **It is the other half of the gear term**, and it is what makes that term a closed form a
    /// client can evaluate against a crew the player is *proposing*:
    ///
    /// ```text
    /// gear(w) = min(w, build_work_saturating_crew) × build_work_per_worker
    /// ```
    ///
    /// Coverage arms a **prefix** of a party — each item reaches `live units × workers_per_unit`
    /// people — so the contribution rises with the crew until every unit is in somebody's hands and
    /// then stops.
    ///
    /// **It rides the KIT row rather than a source row**, because both terms behind it are facts
    /// about the band's ledger: a quote for a rung nobody has started still has one, and picking a
    /// different kit re-prices the whole estimate off that kit's row. A source's own
    /// `build_work_from_gear` is the **resolved** contribution for the crew that worked it this
    /// turn — a different question, and not one a stepper can move. Appended (append-only).
    #[serde(default)]
    pub build_work_saturating_crew: u32,
    /// **WHICH FOOD WEB [`Self::build_work_per_worker`] IS FOR** — `"plant"` or `"animal"`, and
    /// **`""`** when this kit carries no build tool at all (in which case the worth beside it is the
    /// neutral `0`).
    ///
    /// **The three build fields are ONE reading, and a consumer that takes the worth without this is
    /// wrong.** Hoes add `+0.5` per worker per turn to a Cultivate and *nothing* to a `Tame`;
    /// hurdles do the reverse.
    /// A sheet pricing a build must compare this against the branch of the rung the entry names and
    /// treat a mismatch as `0` — the same discipline `attack_min_body_mass` imposes on `attack`.
    ///
    /// **A free-form string** on the `species` / `ecology_phase` convention, so a third web needs no
    /// schema change. Appended (append-only).
    #[serde(default)]
    pub build_work_branch: String,
    /// **WHICH RUNG OF THAT WEB [`Self::build_work_per_worker`] IS FOR** — a `"<branch>:<id>"` rung
    /// key such as `"route:paved_road"`, and `""` when the kit's build tool serves **every** rung on
    /// its branch, which is every kit that ships today but the two road tools.
    ///
    /// **The third term of the same one reading**, and a consumer that takes the worth without it is
    /// wrong in the generous direction. A branch was enough while a web's rungs all wanted the same
    /// tool; the route ladder is the first where they do not — an earthmoving tool is worth its
    /// offset on a `grade` and nothing on the `pave` above it, and the stone-dressing tool is the
    /// exact reverse.
    ///
    /// **Empty means "bound to no rung", not "bound to no build"**: it matches every rung on
    /// `build_work_branch`. Appended (append-only).
    #[serde(default)]
    pub build_work_rung: String,
    /// **How many workers this kit can actually equip for a HUNT haul out of what this band holds** —
    /// the head count at or **above** which extra hands haul only at the bare rate. `0` = nothing
    /// live in the kit lifts the axis.
    ///
    /// **It is the missing half of the two rates above**, and it is what makes them a closed form a
    /// client can evaluate against a crew the player is *proposing*:
    ///
    /// ```text
    /// carry(w) = w × bare + min(w, saturating_crew) × (equipped − bare)
    /// ```
    ///
    /// ⛔ **Without it a tier is applied to people who do not hold the gear.** A carry tier is per
    /// *equipped* worker and steps at the **first** unit, so
    /// [`Self::forage_carry_per_worker_biomass`] reads `8.0` for a band holding one basket and `8.0`
    /// for a band holding nine — and a consumer with no coverage term prices nine gatherers off that
    /// single basket. Coverage arms a **prefix** of the party and the rest work bare, which is where
    /// the two terms come from. The build pair has no `bare` half only because a builder with no tool
    /// contributes nothing; a gatherer with no basket still gathers.
    #[serde(default)]
    pub hunt_carry_saturating_crew: u32,
    /// The gather twin of [`Self::hunt_carry_saturating_crew`].
    #[serde(default)]
    pub forage_carry_saturating_crew: u32,
    /// **What a hunter holding none of this kit's gear hauls** — the `bare` term of the form on
    /// [`Self::hunt_carry_saturating_crew`].
    ///
    /// ⛔ **Do not substitute `labor_config`'s `per_worker_biomass_capacity` for it.** The two are
    /// equal only while no item declares an unequipped side for the axis, which is a property of
    /// today's item table rather than of the model.
    #[serde(default)]
    pub hunt_carry_bare_per_worker_biomass: f32,
    /// The gather twin of [`Self::hunt_carry_bare_per_worker_biomass`].
    #[serde(default)]
    pub forage_carry_bare_per_worker_biomass: f32,
}

/// The neutral value of [`BandKitTiersState`]'s three multipliers — `1.0`, never `0`.
///
/// Same reason `KitOptionState` spells its own out: `0` is the *reassuring* wrong answer. A
/// `dispersion 0` says nothing breaks off at contact and an `exposure 0` says nobody can be hurt, so
/// a field that failed to arrive would hand every band the passive device's whole advantage.
///
fn kit_multiplier_neutral() -> f32 {
    1.0
}

/// **WHAT THE RETIRED `build_rate` SLOT PUBLISHES** — its own neutral, on both kit tables.
///
/// The stat it carried was a **multiplier on the crew's build output** and is gone
/// (`docs/plan_unit_costed_work.md` §6): a multiplier cancels the job's cost, so it saved the same
/// *percentage* of turns on a garden and on a farm alike, which is the defect the arc exists to
/// close. Its successor is `build_work_per_worker` beside it — extra work **delivered per equipped
/// worker per turn** (`docs/plan_standing_upkeep.md` §4.8 re-cut it out of the retired subtraction).
///
/// **The field is held at the neutral rather than removed**, because the client's native reader
/// still calls `buildRate()`. Publishing the
/// successor's number under the old name would be worse than publishing nothing: the client renders
/// it as a factor, so the successor's `0.5` would read as *"×0.5 build speed"* — a kit that HALVED
/// the crew's output.
pub const RETIRED_BUILD_RATE: f32 = 1.0;

/// Hand-written for the reason [`crate::state::subsistence::KitOptionState`]'s is: two of these
/// fields are multipliers whose neutral is `1`, and a derived `Default` would answer `0`.
impl Default for BandKitTiersState {
    fn default() -> Self {
        Self {
            kit_id: String::new(),
            attack: 0.0,
            hunt_carry_per_worker_biomass: 0.0,
            forage_carry_per_worker_biomass: 0.0,
            attack_min_body_mass: 0.0,
            attack_max_body_mass: 0.0,
            dispersion: kit_multiplier_neutral(),
            exposure: kit_multiplier_neutral(),
            scout_vantage_range: 0.0,
            build_rate: kit_multiplier_neutral(),
            build_work_per_worker: 0.0,
            build_work_saturating_crew: 0,
            // `0` on both pairs is the honest reading of a band holding nothing: no worker is
            // equipped, and the bare rate is whatever the caller's baseline turns out to be.
            hunt_carry_saturating_crew: 0,
            forage_carry_saturating_crew: 0,
            hunt_carry_bare_per_worker_biomass: 0.0,
            forage_carry_bare_per_worker_biomass: 0.0,
            // An empty branch is the honest reading of a kit with no build tool, and the safe one:
            // naming a web here would price a build off gear the kit does not hold.
            build_work_branch: String::new(),
            // Empty is *"this tool is not bound to a rung"*, which is what every kit but the two
            // road tools declares — so the default is also the shipped answer nearly everywhere.
            build_work_rung: String::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct PopulationCohortState {
    pub entity: u64,
    /// The band's durable identity — the handle a client sends back in a command.
    ///
    /// `entity` beside it is an ECS handle and is renumbered by every rollback, so it names a band
    /// only until the next one. Commands address bands by this.
    #[serde(default)]
    pub band_id: u64,
    pub home: u64,
    #[serde(default)]
    pub current_x: u32,
    #[serde(default)]
    pub current_y: u32,
    #[serde(default)]
    pub is_traveling: bool,
    pub size: u32,
    /// Age brackets (fixed-point raw, `Scalar::SCALE` = 1.0) — persisted so a rollback restores
    /// the exact demographic structure. `children + working + elders` rounds to `size`.
    ///
    /// **Sim-internal: these three do NOT cross the wire** — they have no FlatBuffers field. What a
    /// client reads is the whole-people triple
    /// [`Self::children_count`] / [`Self::working_age`] / [`Self::elders_count`]. The fraction is a
    /// growth accumulator, and a client rounding it for itself disagreed with the sim's rounding.
    #[serde(default)]
    pub children: i64,
    #[serde(default)]
    pub working: i64,
    #[serde(default)]
    pub elders: i64,
    /// The band's local goods store — one entry per commodity (food under `"provisions"`),
    /// fixed-point raw quantities. Persisted so a rollback restores the exact larder.
    #[serde(default)]
    pub stores: Vec<CohortStoreState>,
    /// Turns this band has been simulated (settled duration). Gates knowledge-migration so a
    /// freshly-spawned band can't emigrate immediately; persisted so rollback preserves the gate.
    #[serde(default)]
    pub age_turns: u32,
    /// **TURNS until the larder is empty, income included** — the honest runway
    /// `larder / (consumption + pen_feed − income)`, resolved turn-by-turn off the sources'
    /// arrival schedules so it agrees with the client's FOOD OUTLOOK chart. `999.0` means "not
    /// food-limited" (no demand at all, or income that meets the drain). An expedition has no
    /// income, so it reduces to `provisions / consumption`. Computed at capture; see
    /// `core_sim::snapshot::population::larder_runway_turns`.
    #[serde(default)]
    pub turns_of_food: f32,
    /// The command the band is running: one of `idle | harvest | hunt | follow | scout`.
    #[serde(default)]
    pub activity: String,
    /// The band's per-source labor allocation (Early-Game Labor, slice 3a): one entry per staffed
    /// Forage tile / Hunt herd / Scout / Warrior demand. Doubles as the client readout and the
    /// rollback-persisted staffing.
    #[serde(default)]
    pub labor_assignments: Vec<LaborAssignmentState>,
    /// Whole working-age workers left unassigned (idle — they eat but produce nothing). Derived.
    #[serde(default)]
    pub idle_workers: u32,
    /// Whole assignable working-age workers this band supplies (the Σ-invariant ceiling). Derived.
    #[serde(default)]
    pub working_age: u32,
    /// The band's Chebyshev work radius (`LaborConfig.band_work_range`). Global labor config today
    /// (identical for every band); surfaced per-band so the client reads it off the selected band
    /// to draw the work-range ring. Sourced from `labor_config.json` at capture.
    #[serde(default)]
    pub work_range: u32,
    /// The band's **watched radius** in tiles: local range + scouting reach, the edge wild
    /// predators stay behind (`visibility_systems::watched_radius`). `0` with no scouts reaching
    /// past the local range. Derived per-band at capture.
    #[serde(default)]
    pub watched_radius: u32,
    /// Expedition discriminators (`docs/plan_exploration_and_sites.md` §2). `false`/`""`/empty for a
    /// normal band; a detached scouting party sets `is_expedition` and carries its mission/phase.
    /// Client-facing (distinct marker glyph/label, awaiting-orders state, Recall affordance).
    #[serde(default)]
    pub is_expedition: bool,
    /// `"scout"` | `"trade"` | `"envoy"` | `"station"` | `"attack"`; empty for normal bands.
    #[serde(default)]
    pub expedition_mission: String,
    /// `"outbound"` | `"awaiting"` | `"returning"`; empty for normal bands.
    #[serde(default)]
    pub expedition_phase: String,
    /// The `BandTravel` destination tile while traveling (`is_traveling` gates it; `0,0` otherwise).
    /// Lets the client draw a destination hex + line from a selected band/expedition. Appended last
    /// in the FlatBuffers table (append-only wire discipline).
    #[serde(default)]
    pub travel_target_x: u32,
    #[serde(default)]
    pub travel_target_y: u32,
    /// Persistence-only: the real band (entity bits) that outfitted this party — a rollback
    /// re-attaches the expedition and resolves its home band from this.
    #[serde(default)]
    pub home_band_entity: u64,
    /// Persistence-only: whether the arrival ("awaiting orders") feed line has fired for the current
    /// `AwaitingOrders` latch.
    #[serde(default)]
    pub expedition_announced: bool,
    /// Persistence-only: observed-but-unreported tile coordinates (zipped `x`/`y`) — the expedition's
    /// comm-range-gated pending-reveal buffer, so a rollback preserves unreported findings.
    #[serde(default)]
    pub pending_reveal_x: Vec<u32>,
    #[serde(default)]
    pub pending_reveal_y: Vec<u32>,
    // **RETIRED: `expedition_carried_trade`** (arc #527). It was persistence-only — the scalar the
    // party banked its pelts on between kills — and a raid's non-food haul is now **material
    // batches** in the party's own `stores`, which the checkpoint carries whole. There is nothing
    // left for a rollback to silently zero.
    /// This party's pack: `party_workers ×` the per-worker carry of the pack its mission fills (a
    /// raid's or a shipment's carry, resolved by `core_sim::carry_capacity` at the porter lift).
    /// Capture-only, `0` for scouts + normal bands. Lets the client render carried/cap + a FULL state.
    #[serde(default)]
    pub expedition_carry_cap: f32,
    /// Which supply network this band belongs to this turn: `0` = not in a multi-band network,
    /// `>= 1` = a per-snapshot id shared by all bands in the same connected component. Derived and
    /// recomputed every turn (not persisted for rollback).
    #[serde(default)]
    pub supply_network_id: u32,
    /// This turn's signed morale delta (fixed-point raw, `Scalar::SCALE` = 1.0). The client renders
    /// it as a rising/falling trend arrow. Recomputed each turn by `simulate_population`
    /// (`PopulationCohort::last_morale_delta`).
    #[serde(default)]
    pub morale_delta: i64,
    /// Dominant negative morale driver this turn: `0 = None, 1 = Terrain, 2 = Cold, 3 = Unrest,
    /// 4 = Culture, 5 = Cohesion, 6 = Leadership`.
    /// Names *why* morale is falling. Recomputed each turn alongside [`Self::morale_delta`].
    #[serde(default)]
    pub morale_cause: u8,
    /// Civilization Wellbeing (`docs/plan_civ_wellbeing.md`). Productivity modifier-stack result
    /// (`output = base × Π(modifiers)`), fixed-point raw (`Scalar::SCALE` = 100% output). Derived.
    #[serde(default = "default_output_multiplier")]
    pub output_multiplier: i64,
    /// Discontented share of the band this turn, fixed-point raw 0..1 (`Scalar::SCALE` = fully
    /// discontented). Derived at capture.
    #[serde(default)]
    pub discontent_fraction: i64,
    /// People who emigrated from / immigrated into this band last turn (discontent-driven
    /// migration). Derived at capture.
    #[serde(default)]
    pub last_emigrated: u32,
    #[serde(default)]
    pub last_immigrated: u32,
    /// Severity × duration grievance accumulator, fixed-point raw. Reserved for a future revolution
    /// consequence (Phase 1 only surfaces it). **Persisted** for rollback (unlike the other derived
    /// wellbeing fields here) so brewing unrest survives a rewind.
    #[serde(default)]
    pub grievance: i64,
    /// Layer-1 named morale contributions whose signed sum IS `morale_delta` — the itemized
    /// breakdown (with [`Self::morale_culture`], appended last). Fixed-point raw. Derived at capture.
    #[serde(default)]
    pub morale_settling: i64,
    #[serde(default)]
    pub morale_terrain: i64,
    #[serde(default)]
    pub morale_climate: i64,
    #[serde(default)]
    pub morale_unrest: i64,
    pub morale: i64,
    pub generation: u16,
    pub faction: u32,
    pub knowledge_fragments: Vec<KnownTechFragment>,
    #[serde(default)]
    pub harvest_task: Option<HarvestTaskState>,
    #[serde(default)]
    pub scout_task: Option<ScoutTaskState>,
    #[serde(default)]
    pub accessible_stockpile: Option<AccessibleStockpileState>,
    /// The band's resolved settlement-progression stage (data-driven; resolved in the sim from the
    /// ordered `settlement_stage_config.json` list against the band's `size`). Pure presentation
    /// pass-through — the client draws `icon` and shows `label`. Appended last (append-only schema
    /// discipline); a pre-stage snapshot decodes to the empty default.
    #[serde(default)]
    pub settlement_stage: SettlementStageViewState,
    /// Band-level food income this turn = Σ of every worked source's `actual_yield` (the per-source
    /// breakdown summed). Derived per-turn at capture (0.0 on a band no turn has resolved yet).
    /// Appended last (append-only schema discipline). Lets the client draw a food ledger
    /// footer without re-summing the assignment rows.
    #[serde(default)]
    pub food_income: f32,
    /// The food the band's people **actually ate** this turn — `min(need, larder)` at meal time, the
    /// consumption term of the larder identity. **Not what they needed**: short of it exactly when
    /// the larder was short at meal time — see [`Self::food_need`] / [`Self::food_shortfall`].
    #[serde(default)]
    pub food_consumption: f32,
    /// Hunt lever — global config echoed per-cohort, populated for **every** cohort, since the hunt
    /// UI lives on the resident-band panel. One hunter's per-turn provisions throughput
    /// (the bare carrier lift `× fauna_config.hunt.provisions_per_biomass`).
    ///
    /// **SPECIES-BLIND — never use it for a per-herd preview** (#337). It is a per-cohort echo of the
    /// GLOBAL `hunt.provisions_per_biomass`; the cohort has no herd, so there is no species to resolve
    /// a hunt-yield vector from. A wolf's per-policy ceilings are all `0` food, and quoting a positive
    /// per-hunter food rate against them is a contradiction. The per-herd, species-aware rates are
    /// `HerdTelemetryState::per_worker_yield` / `per_worker_trade` — clamp a band preview with THOSE.
    #[serde(default)]
    pub hunt_per_worker_provisions: f32,
    // **RETIRED: `pen_feed_upkeep`** — the food a band's pens drew from its larder in a turn, drawn
    // by the client as its own negative row ("my people ate X, my animals ate Y"). **Human food is not
    // animal feed**: a pen eats the grass its fenced footprint grows and the hay its keeper carries in,
    // so no such debit exists and the identity loses a term —
    //
    // ```text
    // larder_delta == food_income − food_consumption
    // ```
    //
    // pinned by `core_sim/tests/fauna_husbandry.rs` and `integration_tests/tests/pen_food_ledger.rs`.
    // `penFeedUpkeep` is off the wire.
    /// This band's own pace, in open-ground hexes a turn (`movement_config.json` → `pace`). An
    /// estimate from distance over this is approximate: closed ground and roads change a walk's
    /// time.
    #[serde(default)]
    pub band_move_tiles_per_turn: f32,
    /// The band's FODDER larder — the hay it has stored (Flora Roster F3). A second commodity key on
    /// the same `LocalStore` as provisions; a hay Field harvests into it, every pen and tamed herd the band keeps
    /// draws it, and it never converts to provisions.
    #[serde(default)]
    pub fodder_store: f32,
    /// The three named fertility factors behind this turn's births — the `birth_rate` multiplier
    /// `fertility = birth_rate × hunger × reserve × trend`
    /// (`docs/plan_population_growth_model.md`), the birth path's equivalent of the four
    /// `morale_*` contributions above. Fixed-point raw (`Scalar::SCALE`), **neutral at 1.0, not at
    /// 0** — these are multiplicative factors, not signed contributions.
    ///
    /// Derived per-turn: a cohort that has not yet been through a turn publishes the all-zero
    /// default. **Zero `fertility_reserve` is the NOT-PROJECTED sentinel**: a
    /// computed `reserve` is ≥ 1 by construction, while `hunger` and `trend` both legitimately
    /// reach 0. Appended (append-only schema discipline).
    #[serde(default)]
    pub fertility_hunger: i64,
    #[serde(default)]
    pub fertility_reserve: i64,
    #[serde(default)]
    pub fertility_trend: i64,
    /// **Remaining condition on each item in the band's TOE**, one row per item the config carries
    /// (`docs/plan_hunt_through_combat.md` §4.8, `docs/plan_early_game_labor.md`). On
    /// `equipment.json`'s 0–100 scale; **`0` = dry**, at which point any role resolving through that
    /// item has stepped down to its unequipped tier and **stays there** (nothing replenishes an item
    /// in this slice — running dry is the intended pressure).
    ///
    /// **Performance is FLAT until expiry**: durability and performance are deliberately orthogonal
    /// axes, so **no readout may be scaled by these numbers** — they say how much life is left, never
    /// how well the item is working.
    ///
    /// **A list rather than one field per item**, which is what the three named
    /// `hunting`/`sled`/`basket` floats here used to be. Each item runs down on its **own quantum**
    /// (§4.8, "one item, one job"), so a band can be out of baskets with its sled untouched — and a
    /// fixed field set could not carry the traps the trapping kit added without a schema edit per
    /// item. **Driven by the CONFIG's item table, not by the band's ledger**, whose absent entries
    /// mean *no wear* — so an item the band has never used reads as full rather than going missing.
    #[serde(default)]
    pub kit_item_conditions: Vec<KitItemConditionState>,
    /// **What every offered kit would grant THIS band right now** — one row per roster kit,
    /// resolved against this band's live wear. See [`BandKitTiersState`]: it is the resolved answer,
    /// and a client must not re-derive a tier from the roster plus
    /// [`Self::kit_item_conditions`].
    ///
    /// Small by construction (bands × kits, a handful each) and it diffs out between frames when
    /// nothing wears.
    #[serde(default)]
    pub kit_tiers: Vec<BandKitTiersState>,
    /// **This band's per-hunter combat `attack`**, kit resolved in — `1.0` bare-handed (the
    /// `creatures.json` `person` row) and `20.0` with the hunting kit
    /// (`equipment.json` `hunting_kit.equipped_attack`).
    ///
    /// It is the left-hand side of the fight's gate, `max(0, attack − defense)`, against a herd's
    /// [`crate::state::HerdTelemetryState::defense`] — **below a species' `defense` that species
    /// cannot be hunted at all**, which is why the TOE had to land before the hunt resolves through
    /// combat. **Published and inert in the fight itself**: the resolver still fields the intrinsic
    /// `person` profile until the slice that moves the kill into `combat::resolve_fight`. Appended
    /// (append-only).
    #[serde(default)]
    pub hunter_attack: f32,
    /// **This band's per-worker HUNT haul rate** (biomass/turn), sled resolved in — the term every
    /// hunt take, crew-size figure and hunt forecast is capped by. Equipped it is the sled's
    /// carrier row in `expedition_config.json` (`carry.carriers`, 40); sledless it is the porter
    /// row (12), the **no-equipment baseline**.
    ///
    /// **A PEN IS COLLECTED ON THIS FIELD TOO** (issue #543). A `pen_carry_per_worker_biomass` rode
    /// beside it saying *"not a second reading of this — a sled drags a carcass in off the range and
    /// a pen stands at the camp, so a band on the stalking kit collects a pen at the bare rate"*.
    /// **That is false**: carry is a fact about the people and their gear, blind to whether the
    /// animal is penned or wild, so the field was deleted rather than left to republish this one
    /// under a second name.
    ///
    /// **Band-scoped, unlike [`crate::state::HerdTelemetryState::per_worker_biomass`]**, which stays
    /// the *equipped reference* rate because a herd has no band to resolve a tier against. Appended
    /// (append-only).
    #[serde(default)]
    pub hunt_carry_per_worker_biomass: f32,
    /// **This band's per-gatherer FORAGE throughput** (biomass/turn *before* the tile's seasonal
    /// weight), baskets resolved in — the term every gather take and gather forecast is capped by.
    /// Equipped it is `labor_config.json`'s `forage.per_worker_biomass_capacity`; bare-handed it is
    /// `equipment.json`'s `basket_kit.unequipped_per_worker_biomass_capacity`.
    ///
    /// **The forage web's own number, and before §4.8 there was none** — the field beside it answers
    /// only for the hunt, and the client must not render one as the other. Band-scoped for the same
    /// reason: `ForagePatchState::per_worker_biomass` stays the equipped reference rate because a
    /// patch has no band. Appended (append-only).
    #[serde(default)]
    pub forage_carry_per_worker_biomass: f32,
    /// **The `equipment.json` roster id the three kit tiers above are resolved through.**
    ///
    /// For an **in-flight party** it is the kit it was *sent out with*, decided at launch and carried
    /// for the party's whole life — the drawer's answer to *"what did I send them with?"*, and the
    /// tier it really fights and hauls at. For a **resident band** it is the job's **default**,
    /// because a band holds one kit per assignment and this row is per cohort; the per-crew truth is
    /// [`LaborAssignmentState::kit_id`] beside that row's own yields. Never empty. Appended last.
    #[serde(default)]
    pub kit_id: String,
    /// **How far the finish forecast of a hunt that leaves its kill is simulated before it gives
    /// up** (`labor_config.finish_forecast_horizon_turns`). Global config echoed per-cohort — the
    /// idiom of [`Self::hunt_per_worker_provisions`] — and populated for **every** cohort.
    ///
    /// It is the scale for the work-party forecast reply's "never" sentinel
    /// (`finish_turns_* == 0`), which does not carry the horizon. Turns count from now, the walk out
    /// included. Appended last (append-only).
    #[serde(default)]
    pub expedition_forecast_horizon_turns: u32,
    /// **The sight range each of this band's posted scout vantages reveals at**, wayfinding gear
    /// resolved in. Equipped it is `labor_config.json`'s `scout.vantage_range`; bare it is
    /// `equipment.json`'s `wayfinding` unequipped tier. **How far the vantages are *posted* is not a
    /// kit axis** — that is three separate `labor_config` dials — and the sim rounds this to whole
    /// tiles when it reveals.
    ///
    /// Quoted at the **scout** job's default, *not* at [`Self::kit_id`]. Appended last
    /// (append-only).
    #[serde(default)]
    pub scout_vantage_range: f32,
    /// **This band's per-warrior combat `attack`**, clubs resolved in — the defending contingent's
    /// side of a predator raid (`1.0` bare-handed, `6.0` with the warrior kit).
    ///
    /// The *same* `attack` stat and the same seam [`Self::hunter_attack`] resolves through — what
    /// keeps a spear out of a raid is the kit's `jobs` list, not the stat — so the two are different
    /// numbers on the same band and a readout must not render one as the other. Quoted at the
    /// **warrior** job's default, *not* at [`Self::kit_id`]. Appended last (append-only).
    #[serde(default)]
    pub warrior_attack: f32,
    /// **`settle.min_founding_workers`** — the working-age floor the **new** band must clear when a
    /// band splits. A global config lever echoed onto *every* cohort, the same idiom as
    /// [`Self::expedition_forecast_horizon_turns`], so the compose sheet can state the number
    /// without keeping a second copy of the config. Appended last (append-only).
    #[serde(default)]
    pub founding_min_workers: u32,
    /// **`settle.parent_min_workers`** — the workers the **parent** must still hold after the split.
    ///
    /// **The two floors cross the wire; the verdict does not.** The split sheet moves a stepper, so
    /// publishing an answer would mean one field per possible composition. What crosses is the pair
    /// of thresholds the sim owns — the same shape as the per-source forecast, which publishes rates
    /// rather than an answer per party size. Appended last (append-only).
    #[serde(default)]
    pub founding_parent_min_workers: u32,
    /// **What this band HAS, per rating** — one row per (material, band key) batch it holds. Empty
    /// for a band that has banked no material at all, which is a real answer.
    #[serde(default)]
    pub material_batches: Vec<MaterialBatchState>,
    /// **What is on this band's bench** - every order with its own crew, rate and pile
    /// ([`BenchOrderState`]); an order that is not moving says why in
    /// [`BenchOrderState::blocked_reason`].
    #[serde(default)]
    pub bench: BenchState,
    /// **One row per recipe, always** — with the refusal already resolved into words. See
    /// [`CraftOfferState`]: `reason`/`severity` are the contract, not `available`.
    #[serde(default)]
    pub craft_offers: Vec<CraftOfferState>,
    /// **What this band owns of each item, and how much life is in it** — one row per batch, plus
    /// one `count: 0` row for every config item it owns none of, so the ledger is never missing a
    /// row. See [`EquipmentBatchState`] for why the life wording is in use quanta and not percent.
    #[serde(default)]
    pub equipment_batches: Vec<EquipmentBatchState>,
    /// **Whole children**, the derived half of the published age triple.
    ///
    /// **The wire carries whole people.** The fractional brackets above are an internal *growth
    /// accumulator* — they exist so a slow birth rate does not round to zero every turn — with
    /// exactly one correct reading, which is the sim's; they are no longer serialized. Together with
    /// [`Self::working_age`] (the whole workers, already shipped) and [`Self::elders_count`] this
    /// satisfies `children_count + working_age + elders_count == size`, by construction: `size` is
    /// written as that sum. Derived by `core_sim::snapshot::population::whole_age_brackets`.
    #[serde(default)]
    pub children_count: u32,
    /// **Whole elders** — the remainder of the dependents after [`Self::children_count`] takes its
    /// round-half share, so the triple sums exactly. A cohort with no dependent *mass* has no
    /// dependents at all: an elder rounded into existence is not a person.
    #[serde(default)]
    pub elders_count: u32,
    /// **How this band's gear divides its HUNT workers** — best-equipped first, `Σ workers ==` the
    /// hunt head count, and **never empty**: a uniformly-equipped band publishes exactly one row.
    /// See [`BandKitCrewState`].
    #[serde(default)]
    pub hunt_crews: Vec<BandKitCrewState>,
    /// **The band a trade party's shipment is bound for** — the `BandId` every command addresses it
    /// by, and a key the player never sees. `0` for every other mission and for a resident band.
    ///
    /// Its display twin is [`Self::expedition_destination_name`]: the party outlives its target's
    /// presence in the viewer's world, so the name is resolved at launch and carried rather than
    /// joined against a live list.
    ///
    /// **There is no faction beside it.** Faction is a property of the endpoint, never a branch, so
    /// a shipment to your own splinter and a shipment to another people are the same row.
    #[serde(default)]
    pub expedition_destination_band: u64,
    /// **The destination band's display name**, resolved at launch — and **empty today, because
    /// bands have no names in this game.** Empty for every non-trade party too.
    ///
    /// **Empty means "no name", not "unknown"** — the *"empty is no row, never a zero"* contract
    /// this arc's material readouts use. The sim declines to guess, and a client renders whatever it
    /// already calls that band, joined on [`Self::expedition_destination_band`].
    ///
    /// It was briefly filled from the sending path's `StartingUnit.kind` — the unit *archetype*
    /// (`"BandForager"`), the same string for every seeded band — which made every in-flight row
    /// read *"Bound for BandForager"* and disagree with the label the rest of the HUD gives that
    /// same band. A wrong name is worse than none: none has a fallback.
    ///
    /// The field is not cosmetic. When a second faction lands (#513) a foreign band's name has to
    /// come from the sim, the client holding no roster to resolve one from; filling it means
    /// designing a band naming scheme, which is its own piece of work.
    #[serde(default)]
    pub expedition_destination_name: String,
    /// **The FOOD the shipment holds.** It is a *separate* store from the party's own pack (which
    /// rides `stores`), because a hungry party must not be able to eat the shipment it is hauling.
    ///
    /// One of **three** cargo accounts, with [`Self::expedition_cargo_fodder`] and
    /// [`Self::expedition_cargo_materials`]. Food and hay never convert.
    #[serde(default)]
    pub expedition_cargo_food: f32,
    /// **The shipment's materials, one row per material id.** Reuses [`MaterialPayoff`] rather than
    /// minting a second table, and carries the same three contracts as every material readout in
    /// this arc: **never summed**, **empty is "no row" not zero**, **key always present**.
    ///
    /// The per-material amount is the total over the batches the party holds; the *ratings* are not
    /// flattened here — they ride the batches themselves, which move into the receiving band's store
    /// unaveraged.
    #[serde(default)]
    pub expedition_cargo_materials: Vec<MaterialPayoff>,
    /// **Food this band received from another band this turn** — supply-network balancing, a trade
    /// shipment landing, or an expedition of its own handing its pack back.
    ///
    /// With [`Self::transfer_sent`] it completes the food-ledger identity
    ///
    /// ```text
    /// larder_delta == food_income − food_consumption − food_spoiled − food_left_behind
    ///                 + transfer_received − transfer_sent
    /// ```
    ///
    /// Food crossing between larders passes through neither `food_income` (what *this* band's
    /// workers produced) nor `food_consumption` (what its people ate). **One pair for every producer**,
    /// because they are all one fact; **two magnitudes rather than a signed net**, because a band
    /// that both sends and receives in one turn is doing something.
    #[serde(default)]
    pub transfer_received: f32,
    /// **Food this band gave up to another band this turn** — the other half of
    /// [`Self::transfer_received`]. Its window is the *snapshot* window rather than the turn: a
    /// `send_trade_expedition` command debits the larder between two published frames.
    #[serde(default)]
    pub transfer_sent: f32,
    /// **What one worker carries, RESOLVED BY THE SIM, for every carrier** — a shipment, a split, a
    /// long move — the sim's own answer after everything carry depends on has been applied
    /// (`core_sim::per_worker_carry`), not a config lever quoted onto the wire. Echoed onto
    /// every cohort in the `hunt_per_worker_provisions` idiom.
    ///
    /// **The client multiplies it by the party and does nothing else**: `cap = party_workers ×
    /// this`. So when carry grows a carrier-side model — a cart kit's `trade_carry` stat, a tech
    /// factor, a road grade — this number changes and no client edit is needed.
    ///
    /// **This is the one the outfit UI needs**, because the player prices a manifest for a party
    /// that does not exist yet, and `party_workers` is what the stepper is choosing. A party already
    /// on the map publishes its own pack as [`Self::expedition_carry_cap`] — the same resolved
    /// carry, already multiplied out.
    ///
    /// **It is every mover's pack**: a split, a long move and a shipment all resolve
    /// through the one carry model at the porter lift (a launched raid publishes its own total as
    /// [`Self::expedition_carry_cap`]).
    ///
    /// **Always positive** — an invariant of the resolved value, not merely of the lever under it.
    /// The porter lift is validated `> 0` at load and every future term has to preserve that, because a
    /// `0` would let a client render a zero cap and refuse every manifest.
    #[serde(default)]
    pub carry_per_worker: f32,
    /// **Food this band received from another band ON THIS TURN** — the per-turn twin of
    /// [`Self::transfer_received`], and **the reading a panel renders**.
    ///
    /// The two answer different questions. [`Self::transfer_received`] covers the whole publication
    /// window (command-time draws included) and is **cleared once the turn's capture reads it**,
    /// which is the window the ledger identity closes over. This one is per-turn state on the cohort
    /// and is not cleared, so it survives a **recapture** — the sim re-runs its capture against live
    /// components after every dispatched command, and on such a refreshed frame the accumulating
    /// pair reads `0.0` while the sibling terms (`food_income`, `food_consumption`)
    /// re-read unchanged.
    ///
    /// **On a turn frame the two agree** — the copy is taken immediately before that capture, off
    /// the same counter.
    #[serde(default)]
    pub transfer_received_turn: f32,
    /// **Food this band gave up to another band on this turn** — the sent half of
    /// [`Self::transfer_received_turn`], on the same copy and for the same reason.
    #[serde(default)]
    pub transfer_sent_turn: f32,
    /// **HOW THIS BAND SPLITS A MAINTENANCE POOL IT CANNOT STRETCH** — `"spread"` or `"priority"`
    /// (`docs/plan_standing_upkeep.md` §2.5), the player's own choice between *everything degrades a
    /// little* and *the biggest investments stay whole*.
    ///
    /// A **string** for the reason the take policy is one: a third mode needs no schema change.
    /// Empty is only ever a frame the sim did not write; read it as `"spread"`. Appended
    /// (append-only).
    #[serde(default)]
    pub upkeep_fund_mode: String,
    /// **THE HAY THIS BAND'S PENS ARE SHORT, PER TURN** — summed over every pen it keeps, in fodder
    /// units. A pen's own share is not published: what a pen row states is how much MORE it needs
    /// ([`HerdTelemetryState::pen_fodder_shortfall`](crate::state::subsistence::HerdTelemetryState::pen_fodder_shortfall)),
    /// which is this quantity less the hay the keeper actually carried in.
    ///
    /// **The GAP, not the gross demand**: pasture is free, hay is farmed. `0` for a band keeping no
    /// pens. It is the gap the range leaves
    /// for every pen and tamed herd the band keeps, not what the store paid.
    ///
    /// ⛔ **The sim sums it and a client must not.** Herd rows are fog-filtered, so a pen out of
    /// sight would silently drop out of a client-side total the band certainly still owes.
    /// Appended last (append-only).
    #[serde(default)]
    pub fodder_need: f32,
    /// **THE HAY THIS BAND GREW THIS TURN, PER TURN** — what its fodder Fields harvested into
    /// [`Self::fodder_store`]. The **raw** harvest of the Fields.
    /// Rendered against [`Self::fodder_need`] as *"need 6.0/turn · growing 5.0/turn"*. Appended last.
    #[serde(default)]
    pub fodder_income: f32,
    /// **TURNS UNTIL THE HAY RUNS OUT** — [`Self::fodder_store`] over the pens' **drain** less
    /// [`Self::fodder_income`], through the **same** function and the **same no-drain sentinel** as
    /// [`Self::turns_of_food`] (`core_sim::snapshot::population::larder_runway_turns`;
    /// `NOT_FOOD_LIMITED_TURNS` = `999` reads as ∞ and is what a band with nothing draining
    /// publishes, a band with no pens included). One phrasing for one concept — a client must not
    /// have a second way to say *"turns of buffer left"*, nor branch two ways.
    ///
    /// ⛔ **The drain is not [`Self::fodder_need`].** The drain is what the pens
    /// and tamed herds ask of the store, the need the gap the land leaves; a band with no hay empties
    /// nothing — it publishes the sentinel while `fodder_need` states what its herds are missing. The
    /// need carries the alarm; this answers only *"how long does this store last"*, and a store
    /// nothing draws lasts forever. Appended last.
    #[serde(default)]
    pub turns_of_fodder: f32,
    /// **THE STANDING MATERIAL BILL — what this band's holdings swallow per turn**, per material id
    /// (`docs/plan_standing_upkeep.md` §2.7). The material twin of [`Self::fodder_need`], summed
    /// across both webs.
    ///
    /// ⛔ **THE SIM SUMS IT AND A CLIENT MUST NOT**, for [`Self::fodder_need`]'s own reason: herd rows
    /// are **fog-filtered**, so a client-side total silently drops a pen out of sight the band still
    /// owes for.
    ///
    /// **Empty is "no row", never zero.** Published whether or not the band can pay — it is the
    /// alarm, and a need zeroed because the store is empty would blank the case it exists for.
    #[serde(default)]
    pub material_upkeep_need: Vec<MaterialPayoff>,
    /// **THE RATE THE SAME GOODS ARRIVE AT** — what this band's own sources credited this turn plus
    /// what its bench finished, per material. The material twin of [`Self::fodder_income`].
    ///
    /// ⛔ **A RATE, NOT A TRAILING AVERAGE AND NOT AN EMA** — the same shape `fodder_income` carries,
    /// which is this turn's harvest read as a per-turn flow.
    #[serde(default)]
    pub material_upkeep_income: Vec<MaterialPayoff>,
    /// **WHAT THE BAND HOLDS RIGHT NOW**, summed over its batches, per material — a **stock**, read
    /// against the two rates above rather than added to them. [`Self::material_batches`] beside it
    /// carries the per-rating breakdown; this is the total the bill is judged against.
    #[serde(default)]
    pub material_store: Vec<MaterialPayoff>,
    /// **WHAT THE ROADS THIS BAND STANDS ON COST IT THIS TURN**, in work units per turn — summed
    /// over the roads under the band's **own tile** (the route arc's rule 2; the road's path is the
    /// catchment and there is no radius).
    ///
    /// ⛔ **The sim sums it and a client must not** — [`Self::fodder_need`]'s own rule, and
    /// load-bearing for its own reason: **route rows are fog-filtered**, so a road out of sight
    /// would silently drop out of a client-side total while the band certainly still owes its
    /// keeping.
    ///
    /// The demand is the summed **stamped** bill, published whether or not the band can pay it —
    /// it is the alarm. The supplied is what *this* band's `roadwork` keepers paid into those roads,
    /// not the roads' totals: several bands may stand on one road and each pays a part.
    /// `demand − supplied == shortfall` holds verbatim, as it does on the `RouteState` row.
    #[serde(default)]
    pub roadwork_demand: f32,
    #[serde(default)]
    pub roadwork_supplied: f32,
    #[serde(default)]
    pub roadwork_shortfall: f32,
    /// **FOOD THAT CROSSED IN FROM A BAND STANDING ALONGSIDE, THIS TURN** — a logistics delivery
    /// (`core_sim::logistics_pass::advance_logistics`; the retired supply-network pooling wrote this arm too) and the dowry a fission hands its splinter.
    /// Nothing travelled: the goods were simply on the other side of the camp.
    ///
    /// One of **eight** figures that split [`Self::transfer_received_turn`] /
    /// [`Self::transfer_sent_turn`] by *what carried the goods*, across the food and fodder accounts
    /// (issue #548). `local` and `route` are **exhaustive** — `local + route == the total`, in each
    /// direction, because every sim writer books through one ledger with no third arm — so a client
    /// may render the two and trust nothing is missing.
    ///
    /// **Per-turn state, not an accumulator**, exactly like the pair it refines: a row read off an
    /// accumulator blanks on the first frame a dispatched command refreshes (issue #517). Appended
    /// last (append-only), as one contiguous block.
    #[serde(default)]
    pub transfer_local_received_turn: f32,
    /// **Food this band gave up to a band standing alongside, this turn** — the sent half of
    /// [`Self::transfer_local_received_turn`].
    #[serde(default)]
    pub transfer_local_sent_turn: f32,
    /// **FOOD AN EXPEDITION PARTY CARRIED IN, THIS TURN** — a shipment delivered on arrival, a
    /// hunting party's drop-off, the pack a party folded back on its way home.
    ///
    /// **The party is the vehicle, whatever its errand**, which is why a hunt's homecoming is a
    /// `route` crossing and not a third kind. See [`Self::transfer_local_received_turn`] for the
    /// split's rules.
    #[serde(default)]
    pub transfer_route_received_turn: f32,
    /// **Food an expedition party carried away, this turn** — a shipment's cargo and the party's own
    /// provisions, both drawn at launch. The sent half of [`Self::transfer_route_received_turn`].
    #[serde(default)]
    pub transfer_route_sent_turn: f32,
    /// **HAY THAT CROSSED IN FROM A BAND STANDING ALONGSIDE, THIS TURN**, in fodder units — the
    /// fodder twin of [`Self::transfer_local_received_turn`], on the same split and the same
    /// per-turn basis.
    ///
    /// **Hay crosses like grain**: a delivery moves any commodity in the store and fodder is an ordinary
    /// key in it (the retired pooling walked the whole store the same way). Until these four nothing counted it, so [`Self::fodder_store`] rose on a receiving
    /// band with only *grown* and *eaten* to explain it. [`Self::turns_of_fodder`] nets **this pair**
    /// in — a local crossing is a standing rate two camps keep up every turn — and deliberately not
    /// the route pair below, which is a one-off event.
    #[serde(default)]
    pub fodder_transfer_local_received_turn: f32,
    /// **Hay this band gave up to a band standing alongside, this turn** — the sent half of
    /// [`Self::fodder_transfer_local_received_turn`].
    #[serde(default)]
    pub fodder_transfer_local_sent_turn: f32,
    /// **HAY AN EXPEDITION PARTY CARRIED IN, THIS TURN** — the fodder twin of
    /// [`Self::transfer_route_received_turn`], and **live**: `send_trade_expedition` takes a
    /// `fodder <amount>` line beside its food and material ones, so a party really does walk bales
    /// from one camp to another. Credited when a shipment lands, and credited on the *sending*
    /// band's own row if an undelivered one comes home.
    ///
    /// **It closes no identity**, deliberately: the ledger identity is the food one, over the food
    /// larder, which a bale never enters. A shipment's hay is booked here and **nowhere** in
    /// [`Self::transfer_sent`] / [`Self::transfer_received`].
    #[serde(default)]
    pub fodder_transfer_route_received_turn: f32,
    /// **Hay an expedition party carried away, this turn** — the sent half of
    /// [`Self::fodder_transfer_route_received_turn`], debited at the moment a shipment launches.
    #[serde(default)]
    pub fodder_transfer_route_sent_turn: f32,
    /// **THE HAY AN IN-FLIGHT PARTY IS CARRYING** — the fodder twin of
    /// [`Self::expedition_cargo_food`], and the third of a shipment's three cargo accounts.
    ///
    /// Read off the party's *cargo*, never its pack: a pack is a walking larder for people, and hay
    /// is not people food. `0` for every other mission and for a resident band — a real reading
    /// ("this shipment carries no hay"), never an absent one.
    #[serde(default)]
    pub expedition_cargo_fodder: f32,
    /// **What one unit of HAY costs in shipment pack space, relative to one unit of food** —
    /// `expedition_config.carry.fodder_carry_weight`, the third term of a shipment's mass and the
    /// same every-cohort lever echo as `carry_per_worker`.
    ///
    /// **It ships for the identical reason**: without it a cargo picker cannot evaluate the cap rule
    /// the sim refuses on, and a client that leaves the hay term out under-prices every manifest
    /// with a bale in it.
    ///
    /// The shipped value is priced in *turns of keep* against food's person-turns; see the lever's
    /// own comment in `core_sim/src/data/expedition_config.json`. It is a playtest dial, so a client
    /// reads it rather than hardcoding it.
    ///
    /// **Finite and `>= 0`, not positive** — `0` is a legitimate setting ("hay is weightless").
    #[serde(default)]
    pub expedition_trade_fodder_carry_weight: f32,
    /// **THE BAND'S NAME — the sim owns it, and a client must never fall back to counting.**
    ///
    /// Minted once at founding from a per-faction permutation of a curated pool and never derived
    /// positionally, so it does not change when another band dies. That is the whole of why it is
    /// here: a client fabricating `Band N` from a row index gave two screens two different answers
    /// for one band (they counted different rows), and renamed every band after a death.
    ///
    /// **An expedition party publishes its HOME BAND's name**, identical string and all — a party
    /// is those same people walking somewhere, not a second identity.
    ///
    /// Empty means the sim has no name for this cohort, which is only reachable from a hand-built
    /// fixture; a client renders that as its `Band #<id>` fallback.
    #[serde(default)]
    pub name: String,
    /// **This band's outfitting window** — see [`BandLoadoutWindowState`]. Every band gets one; a
    /// `None` (or a closed one) means there is nothing to outfit right now and the picker draws
    /// nothing.
    ///
    /// It rides the cohort rather than the campaign section because the two things a picker draws
    /// beside it — [`Self::equipment_batches`] and [`Self::material_batches`] — are already here.
    #[serde(default)]
    pub loadout_window: Option<BandLoadoutWindowState>,
    /// **WHAT EACH STANDING POOL'S OWN SITES REQUIRE THIS TURN, AND WHAT THE BAND GAVE THEM** —
    /// one row per `(pool, item)` (`docs/plan_pool_toe.md` §4), for **`roadwork` and `builders`
    /// only** (`docs/plan_site_crews.md` §4): a site crew is not a pool, and its keeping-tool claim is
    /// stated on its own source row as `upkeep_tools_short`.
    ///
    /// ⛔ **IT REPLACES A POOL ROW'S [`LaborAssignmentState::kit_id`]**, which had room for one tool
    /// where a pool needs as many as it has kinds of site: a Roadwork pool keeping a dirt road and a
    /// paved road wants earthmoving gear *and* stone-dressing gear at once. A pool row therefore
    /// publishes an empty `kit_id` and a [`LaborAssignmentState::kit_workers_holding`] equal to its
    /// `workers` — *nothing to be short of* — and its gear is stated here instead.
    ///
    /// **A row exists only where `required > 0`**, and a met requirement **keeps** its row with
    /// `filled >= required` — ⛔ *covering* it rather than equalling it, because tools are issued in
    /// whole units. See [`PoolToeLineState::filled`]. Appended last (append-only).
    #[serde(default)]
    pub pool_toe: Vec<PoolToeLineState>,
    /// **HOW MANY OF EACH KEEPING POOL'S ASSIGNED KEEPERS THE TURN'S BILL DID NOT CONSUME**
    /// (issue #715) — one row per keeping pool, and the number a *"step this pool down"* mark is
    /// drawn off.
    ///
    /// ⛔ **THE SIM SAYS IT AND A CLIENT MUST NOT WORK IT OUT.** A client projecting a pool's
    /// supply off a *notional* kit knows neither which tools the band's settlement actually handed
    /// this pool, nor that the hands the plan left standing are put back onto sites still carrying
    /// a deficit (`docs/plan_pool_toe.md` §2.3 step 5). A client-side *"this keeper is idle"* is
    /// wrong in exactly the cases that top-up exists for — the sim has that keeper working.
    ///
    /// ⛔ **ONE POOL, `roadwork`, AND `builders` IS NOT ONE** (`docs/plan_site_crews.md` §1): a
    /// patch, herd or working is kept by its own crew, whose keeping hands ride its source row as
    /// `upkeep_hands`. The builders are not a keeping pool: the whole head count goes on the build
    /// queue's head (§2.4), so no builder is ever left standing by a plan that wanted fewer.
    ///
    /// **A band states the line whether or not it keeps a road** — a pool with a head count and no
    /// roads is all idle. A cohort with no band id keeps no roads, because a road's keeper *is* a
    /// band, and states no line; an absent row reads *"this cohort has no such pool"*.
    /// Appended last (append-only).
    #[serde(default)]
    pub pool_crew: Vec<PoolCrewLineState>,
    /// **WHAT CROSSED THIS BAND'S STORE THIS TURN, BY CAUSE** — the detail beneath the eight
    /// `transfer_*_turn` / `fodder_transfer_*_turn` arms, one row per `(good, rating, direction,
    /// cause, counterparty, party)`. For provisions and fodder the rows summed per `(link,
    /// direction)` equal those arms exactly; for a material they are its only transfer account, one
    /// row per rating. See [`TransferCrossingState`]. Appended last (append-only).
    #[serde(default)]
    pub transfer_crossings: Vec<TransferCrossingState>,
    /// **This band's own supply-network links this turn** — its direct links, not every member of
    /// its network. Empty for a band in no network. Appended last (append-only).
    #[serde(default)]
    pub pooling_links: Vec<PoolingLinkState>,
    /// **The span this band's network formed at** — the longest hex distance among its network's
    /// links this turn, `0` in no network. The distance the links actually reached, not the
    /// `reach_tiles` lever. Appended last (append-only).
    #[serde(default)]
    pub supply_network_span_tiles: u32,
    /// **What the people NEEDED to eat this turn** — the `food_demand` the meal was measured
    /// against. Appended last (append-only).
    #[serde(default)]
    pub food_need: f32,
    /// **This turn's hunger** — `food_need − food_consumption`, never negative; `0` on a fed turn.
    /// The meal comes before the turn's take lands, so a band whose larder is below its need at meal
    /// time goes short even when its income beats its need on average. Appended last.
    #[serde(default)]
    pub food_shortfall: f32,
    /// **How many founding lines this band descends from** — the unrelated families that are the
    /// sim's relatedness proxy. A starting band holds `lineage.founding_lines`; a split takes a
    /// proportional share and the parent keeps the rest. Appended last (append-only).
    #[serde(default)]
    pub founding_lines: u32,
    /// **The food that rotted this turn** (#706) — the larder rot plus any caravan pack's transit
    /// rot; one term of the larder ledger identity (`snapshot.fbs` → `foodSpoiled`). Appended last.
    #[serde(default)]
    pub food_spoiled: f32,
    /// **Hands of a stood-down party still walking home** (#706) — on no row, not idle, back the
    /// turn they arrive. Appended last.
    #[serde(default)]
    pub homeward_workers: u32,
    /// The food they carry home, gross of the walk's rot. Appended last.
    #[serde(default)]
    pub homeward_food: f32,
    /// Of [`Self::homeward_food`], what will rot before it lands. Appended last.
    #[serde(default)]
    pub homeward_food_spoils: f32,
    /// Turns until the soonest homeward load lands; `0` = none. Appended last.
    #[serde(default)]
    pub homeward_next_load_in: u32,
    /// Turns until the last homeward hand is back; `0` = nobody walking home. Appended last.
    #[serde(default)]
    pub homeward_all_home_in: u32,
    /// **How far a move keeps everything**, in hex steps — echoed per cohort. A move farther than
    /// this sheds the band down to what its workers can carry. Appended last.
    #[serde(default)]
    pub move_ferry_reach_tiles: u32,
    /// **What a long move would leave behind right now**: food. Computed by the shedding function the
    /// move itself runs. `0` when the band fits, and on a detached party. Appended last.
    #[serde(default)]
    pub long_move_leaves_food: f32,
    /// What a long move would leave behind: whole item units (the most worn). Appended last.
    #[serde(default)]
    pub long_move_leaves_items: u32,
    /// What a long move would leave behind: material units. Appended last.
    #[serde(default)]
    pub long_move_leaves_materials: f32,
    /// Of the long move's shed, the food units the stores in reach of the band's tile would take (#1077).
    pub long_move_stores_food: f32,
    /// Whole item units those stores would take.
    pub long_move_stores_items: u32,
    /// Material units those stores would take.
    pub long_move_stores_materials: f32,
    /// Carry weight of goods the weather wore out this turn (own bands only; #1077).
    pub goods_weathering: f32,
    /// `band_orders.storehouse_build_min_saved`, echoed (own bands; #1077). Appended last.
    pub storehouse_build_min_saved: f32,
    /// **The open stores this band may fetch from**, nearest first (own bands; #1077). Appended last.
    pub open_stores: Vec<OpenStoreRefState>,
    /// The load the band can still bring home this turn, in carry weight (own bands; #1077).
    pub fetch_room: f32,
    /// **The food this band left behind on a long move** since the last turn frame — one term of the
    /// larder ledger identity (`snapshot.fbs` → `foodLeftBehind`). Appended last.
    #[serde(default)]
    pub food_left_behind: f32,
    /// **WHAT TO MAKE NEXT, RANKED BY WHO IS GOING WITHOUT** — the crafting panel's suggestion list
    /// (`docs/plan_crafting_and_materials.md` §7 "Suggestions"), computed in `core_sim` so the AI
    /// reads the same list the panel does. Ranked by [`CraftSuggestionState::workers_without`]
    /// descending, ties by item id. Numbers only — the client owns the words, as with
    /// [`Self::craft_offers`], and joins on the item id for makeability. Empty on a detached party.
    /// Appended last.
    #[serde(default)]
    pub craft_suggestions: Vec<CraftSuggestionState>,
    /// **The fourth fertility factor** (#688) — the share of this turn's would-be births the band's
    /// breeding population had room for under its inbreeding ceiling. Fixed-point raw
    /// (`Scalar::SCALE`), **neutral at 1.0** like its three siblings; `0` on a cohort that has not
    /// ticked. Appended last.
    #[serde(default)]
    pub fertility_ceiling: i64,
    /// **The band's breeding population, in whole people** — every band in its people's tie-joined
    /// group, or the band alone, after this turn's demographics. Appended last.
    #[serde(default)]
    pub breeding_population: u32,
    /// **The breeding population's ceiling, in people** — the effective ceiling
    /// `min(shared ceiling, lineage.free_breeding_at)`; **`0` means no inbreeding ceiling** (its
    /// people has reached `lineage.free_breeding_at` people). Appended last.
    #[serde(default)]
    pub breeding_ceiling: u32,
    /// Layer-1 **culture** morale contribution — near (+) / far (−) from the band's ancestors
    /// (`snapshot.fbs` → `moraleCulture`), part of the `morale_*` breakdown whose signed sum IS
    /// `morale_delta`. Fixed-point raw. Derived at capture. Appended last.
    #[serde(default)]
    pub morale_culture: i64,
    /// Whether the band has a belief anchor — gates [`Self::belief_anchor_x`] /
    /// [`Self::belief_anchor_y`] (`0,0` without one). Derived at capture.
    #[serde(default)]
    pub has_belief_anchor: bool,
    #[serde(default)]
    pub belief_anchor_x: u32,
    #[serde(default)]
    pub belief_anchor_y: u32,
    /// The anchor's reach region (zipped `x`/`y`, row-major): every tile a band could stand on and
    /// still count as near its anchor. Empty with no anchor. Derived at capture.
    #[serde(default)]
    pub belief_reach_x: Vec<u32>,
    #[serde(default)]
    pub belief_reach_y: Vec<u32>,
    /// How many hops of kin tie the band to its anchor: `0` direct (or no anchor), `n` through `n`
    /// bands of its own people, [`BELIEF_RELAY_UNREACHED`] when an anchor is held and nothing reaches
    /// it. Derived at capture.
    #[serde(default)]
    pub belief_relay_hops: u8,
    /// The relayed region (zipped `x`/`y`, row-major): tiles outside [`Self::belief_reach_x`] from
    /// which this band would be tied in through its OTHER kin bands. Empty with no anchor. Derived at
    /// capture.
    #[serde(default)]
    pub belief_relay_reach_x: Vec<u32>,
    #[serde(default)]
    pub belief_relay_reach_y: Vec<u32>,
    /// **Cut off from the heart of its people** — no live contact tie, in either direction, to any
    /// band of the group that holds the most of its people (`snapshot.fbs` → `cutOff`, #284).
    /// Appended last.
    #[serde(default)]
    pub cut_off: bool,
    /// The strongest tie between this band and any other band of its people's heart, `0..1`; a band
    /// that is the whole heart reads `1.0`. Appended last.
    #[serde(default)]
    pub heart_bond: f32,
    /// The latest turn a tie between this band and its heart was refreshed by contact, or
    /// [`NO_HEART_CONTACT`] where none joins them. Appended last.
    #[serde(default)]
    pub heart_last_contact_turn: i64,
    /// Echo of `independence.grievance_threshold` — the grievance a cut-off group breaks away at.
    /// Appended last.
    #[serde(default)]
    pub independence_grievance_threshold: f32,
    /// The band's own culture layer's resolved values, one per `CultureTraitAxis` in `index()`
    /// order (15). Empty when the band has no layer; a foreign row defaults. Appended last.
    #[serde(default)]
    pub culture_traits: Vec<f32>,
    /// The ancestor pull the last culture reconcile applied to the band: `tie × ancestor_pull[axis]`
    /// per axis, `culture_traits` order. Empty when the band took no pull. Appended last.
    #[serde(default)]
    pub culture_ancestor_pull: Vec<f32>,
    /// **The own-people bands of this band's breeding population**, self included, in `band_id`
    /// order (issue #691). Own bands only; a foreign row defaults. Appended last.
    #[serde(default)]
    pub breeding_members: Vec<BreedingMemberState>,
    /// **The other peoples contributing lines to this band's breeding population**, in faction
    /// order, with no head-count. Empty when none. Appended last.
    #[serde(default)]
    pub breeding_peoples: Vec<BreedingPeopleState>,
    /// **The band this band's strongest contact pull drifted it toward** (issue #702); `0` = no
    /// pull this turn (`BandId(0)` is "unset"). Own bands only. Appended last.
    #[serde(default)]
    pub culture_drift_source_band: u64,
    /// The trait axis (`CultureTraitAxis` index, `culture_traits` order) that pull moved most.
    /// Appended last.
    #[serde(default)]
    pub culture_drift_axis: u8,
    /// That axis's signed delta this turn. Appended last.
    #[serde(default)]
    pub culture_drift_delta: f32,
    /// The band may break away over its culture (issue #702). Own bands only. Appended last.
    #[serde(default)]
    pub culture_break_away_risk: bool,
    /// **Hunting by need** (#798) — the idle hands the muster takes next turn for the band's need
    /// row. Appended last.
    #[serde(default)]
    pub idle_mustered: u32,
    /// **Hunting by need** (#798) — the meal a hunt is sized to for each configured keeping class, in
    /// `keeping.classes` order. Appended last.
    #[serde(default)]
    pub hunt_meals: Vec<KeepingMealState>,
    /// **The band's spoilage** — per keeping class, food a turn that spoils. Appended last.
    #[serde(default)]
    pub spoil_ahead: Vec<KeepingSpoilState>,
    /// **The storage the band could hold** — one row per unheld preservation rung. Appended last.
    #[serde(default)]
    pub storage_saves: Vec<StorageSaveState>,
    /// `band_orders.storage_build_min_saved`, echoed (own bands). Appended last.
    #[serde(default)]
    pub storage_build_min_saved: f32,
    /// **The preservation rungs the band holds.** Appended last.
    #[serde(default)]
    pub held_stores: Vec<HeldStoreState>,
    /// **The chief's build proposal** (zero or one row, own bands only). Appended last.
    #[serde(default)]
    pub chief_proposals: Vec<ChiefProposalState>,
    /// The stage of the tribe the band belongs to (#176), read over all its members; empty in no
    /// tribe. `settlement_stage` stays the band's own. Appended last.
    #[serde(default)]
    pub tribe_settlement_stage: SettlementStageViewState,
    /// **The messenger reach**, in tiles (`ExpeditionConfig::effective_comm_range`) — a stationed
    /// party's report lands the turn it leaves inside it. Global config echoed per cohort. Appended last.
    #[serde(default)]
    pub comm_range_tiles: u32,
    /// **Every orderable kit's standing with the band** (#780) — one row per roster kit that carries
    /// something, in config order. The terms the client's *Make a whole kit* picker does its
    /// arithmetic over. Appended last.
    #[serde(default)]
    pub kit_needs: Vec<KitNeedState>,
    /// **The material stock left after every queued order's claims**, one row per material the band
    /// holds or any recipe reads — what a picker's summed recipe inputs are compared with. Appended
    /// last.
    #[serde(default)]
    pub materials_free: Vec<MaterialAmountState>,
    /// **Culture pressure** (#820) — one row per people pulling this band, pressure descending then
    /// faction ascending. Own bands only; a foreign row defaults to empty. Appended last.
    #[serde(default)]
    pub culture_pressures: Vec<CulturePressureState>,
    /// **The terms an envoy party will post on arrival** (`expeditionMission` `"envoy"`;
    /// `docs/plan_early_diplomacy.md` §3). Empty on every other row. Appended last.
    #[serde(default)]
    pub envoy_terms: crate::state::treaties::TreatyTermsState,
    /// **The leader a band accepted** (`core_sim::leadership`, #859): the chief's name, or the
    /// speaker's for a council; empty with no leader. Own bands only. Appended last.
    #[serde(default)]
    pub leader_name: String,
    /// `0` no leader, `1` chief, `2` elders' council. Appended last.
    #[serde(default)]
    pub leader_kind: u8,
    /// Practice banked toward a leader. Appended last.
    #[serde(default)]
    pub leadership_practice: f32,
    /// The practice a leader emerges at, so a client can say "N of M". Appended last.
    #[serde(default)]
    pub leadership_threshold: f32,
    /// `leadership_practice` from finished Cultivate, Sow, Tame and Corral builds. Appended last.
    #[serde(default)]
    pub leadership_from_builds: f32,
    /// ...from commanded band splits. Appended last.
    #[serde(default)]
    pub leadership_from_splits: f32,
    /// ...from hexes walked following a herd. Appended last.
    #[serde(default)]
    pub leadership_from_herd: f32,
    /// ...from settlement stages reached. Appended last.
    #[serde(default)]
    pub leadership_from_stages: f32,
    /// **The improvements this band holds at its camp** (#708) — one row per band-kind branch, in
    /// branch order. Own bands only; a foreign row defaults to empty. Appended last.
    #[serde(default)]
    pub band_improvements: Vec<BandImprovementState>,
    /// The banked points at which a pair is close (`tribe_score_threshold`). Appended last.
    #[serde(default)]
    pub tribe_threshold: f32,
    /// The six weights: the most points per turn each input can add to a pair. Appended last.
    #[serde(default)]
    pub tribe_weights: TribeClosenessState,
    /// One row per partner band of this band's people, partner id ascending. Appended last.
    #[serde(default)]
    pub tribe_pairs: Vec<TribePairState>,
    /// The tribe the band belongs to ("" in none), whether or not the band has a leader. Appended
    /// last.
    #[serde(default)]
    pub tribe_name: String,
    /// Every member band's name, largest band first, ties by band id; empty in no tribe. Appended
    /// last.
    #[serde(default)]
    pub tribe_member_names: Vec<String>,
    /// The tribe leader's name ("" in no tribe). Appended last.
    #[serde(default)]
    pub tribe_leader_name: String,
    /// The tribe leader's kind (`TRIBE_LEADER_*`). Appended last.
    #[serde(default)]
    pub tribe_leader_kind: u8,
    /// The most tiles past the local range a scouting range may name. Appended last.
    #[serde(default)]
    pub scouting_range_max: u32,
    /// The wild predator packs this band's watched ring kept off this turn. Appended last.
    #[serde(default)]
    pub predators_kept_off: u32,
    /// People the band's own leader runs well (0 when it has no leader). Appended last.
    #[serde(default)]
    pub leader_reach: f32,
    /// People the band's own leader actually runs (0 when it has no leader). Appended last.
    #[serde(default)]
    pub leader_load: f32,
    /// Member bands the tribe leader runs well (0 in no tribe). Appended last.
    #[serde(default)]
    pub tribe_leader_reach: f32,
    /// Member bands the tribe leader actually runs (0 in no tribe). Appended last.
    #[serde(default)]
    pub tribe_leader_load: f32,
    /// The share of the band's orders that arrive, `(0, 1]` (0 with no leader and no tribe).
    /// Appended last.
    #[serde(default)]
    pub orders_carried_out: f32,
    /// The anchor's saturating weight `b / (b + belief_half_saturation)` in `[0, 1)`; 0 with no
    /// anchor. Derived at capture. Appended last.
    #[serde(default)]
    pub belief_anchor_weight: f32,
    /// The band's own leader's orders-carried-out factor (`LeaderReach::orders_carried_out`), in
    /// `(0, 1]`; 0 with no leader of its own, whether or not the band is in a tribe. Own bands
    /// only. Appended last.
    #[serde(default)]
    pub leader_orders_carried_out: f32,
    /// The cohesion morale contribution (`snapshot.fbs` → `moraleCohesion`), part of the `morale_*`
    /// breakdown whose signed sum IS `morale_delta`. Fixed-point raw. Derived at capture. Appended
    /// last.
    #[serde(default)]
    pub morale_cohesion: i64,
    /// The band's opening head-count the cohesion term was priced from. Appended last.
    #[serde(default)]
    pub cohesion_headcount: u32,
    /// The cohesion ceiling the cohesion term was priced against, in whole people. Appended last.
    #[serde(default)]
    pub cohesion_ceiling: u32,
    /// The fresh-water morale contribution (`snapshot.fbs` -> `moraleFreshWater`, >= 0), part of the
    /// `morale_*` breakdown whose signed sum IS `morale_delta`. Fixed-point raw. Appended last.
    #[serde(default)]
    pub morale_fresh_water: i64,
    /// The war morale contribution (`moraleWar`, <= 0, fixed-point raw): the shock of a camp taken or
    /// warriors lost. `morale_cause` 7 names it. Appended last.
    #[serde(default)]
    pub morale_war: i64,
    /// **Food this band's larder gave its own stores this turn** (#709) - the ledger identity's
    /// `into_store` term. Appended last.
    #[serde(default)]
    pub food_into_store: f32,
    /// **Food this band's meal drew from its own stores this turn** (#709) - the identity's
    /// `from_store` term. Appended last.
    #[serde(default)]
    pub food_from_store: f32,
    /// **Food in the stores this band owns within reach** (#709), counted in its runway and its
    /// fertility reserve beside the larder. Appended last.
    #[serde(default)]
    pub food_in_stores_in_reach: f32,
    /// **Keep-on-hand orders** (#874): one row per mined material this people has discovered any
    /// deposit of or holds a nonzero target for. Own bands only. Appended last.
    #[serde(default)]
    pub band_orders: Vec<BandOrderState>,
    /// The leadership morale contribution (`snapshot.fbs` -> `moraleLeadership`, signed), part of the
    /// `morale_*` breakdown whose signed sum IS `morale_delta`. Fixed-point raw. Appended last.
    #[serde(default)]
    pub morale_leadership: i64,
    /// The tribe's levy ceiling (`TRIBE_LEVY_*`; `0` = the band is in no tribe). Own member bands
    /// only. Appended last.
    #[serde(default)]
    pub tribe_levy_ceiling: u8,
    /// The tribe's scouting range, in tiles past the local range. Appended last.
    #[serde(default)]
    pub tribe_scouting_range: u32,
    /// The tribe's works, in the order they were added. Appended last.
    #[serde(default)]
    pub tribe_works: Vec<TribeWorkState>,
    /// The tribe's durable id (`0` = in no tribe). Own member bands only. Appended last.
    #[serde(default)]
    pub tribe_id: u64,
    /// The member bands' ids, parallel to `tribe_member_names`. Appended last.
    #[serde(default)]
    pub tribe_member_bands: Vec<u64>,
    /// What the tribe leader proposes now (empty `key` = nothing). Appended last.
    #[serde(default)]
    pub tribe_proposal: TribeProposalState,
    /// The city this band is a ward of (`0` = not a ward). Own bands only. Appended last.
    #[serde(default)]
    pub city_id: u64,
    /// The city's name. Appended last.
    #[serde(default)]
    pub city_name: String,
    /// The city's ward bands, parallel to `city_ward_names`, in sim order. Appended last.
    #[serde(default)]
    pub city_ward_bands: Vec<u64>,
    /// The ward bands' names, parallel to `city_ward_bands`. Appended last.
    #[serde(default)]
    pub city_ward_names: Vec<String>,
    /// The Mayor's (or the city assembly's speaker's) name. Appended last.
    #[serde(default)]
    pub city_mayor_name: String,
    /// `CITY_LEADER_*`. Appended last.
    #[serde(default)]
    pub city_mayor_kind: u8,
    /// The city's stage over its wards. Appended last.
    #[serde(default)]
    pub city_stage: SettlementStageViewState,
    /// Turns the wards have missed the city row (the decay clock). Appended last.
    #[serde(default)]
    pub city_failing_turns: u32,
    /// The decay clock's limit (`city_decay_grace_turns`); `0` for a band that is not a ward.
    #[serde(default)]
    pub city_grace_turns: u32,
    /// `CITY_SHORT_*` bits of the city-row criteria the wards miss. Appended last.
    #[serde(default)]
    pub city_short_of: u8,
    /// Turns this band has been on a city's join clock (`0` = none). Appended last.
    #[serde(default)]
    pub city_join_turns: u32,
    /// Whether the join is on offer now. Appended last.
    #[serde(default)]
    pub city_join_offer: bool,
    /// The city the join clock is aimed at (`0` = none). Appended last.
    #[serde(default)]
    pub city_join_target: u64,
    /// `WARD_FOCUS_*`: the focus the city set on this ward. Appended last.
    #[serde(default)]
    pub ward_focus: u8,
    /// The name of the city the join clock is aimed at (empty = no clock). Appended last.
    #[serde(default)]
    pub city_join_target_name: String,
    /// Turns until the band joins on its own (`0` = no clock). Appended last.
    #[serde(default)]
    pub city_join_turns_left: u32,
    /// The settlement's progress toward its next stage; empty `stage_id` = nothing to show. Appended last.
    #[serde(default)]
    pub settlement_progress: SettlementProgressState,
    /// **Food lost to the miscount this turn** (#712): the last term of the larder identity. Own
    /// bands only. Appended last.
    #[serde(default)]
    pub food_miscounted: f32,
    /// **The militia** (`docs/plan_battles.md`), own bands only: how many of the band's workers answer
    /// the call (a count, clamped to the working-age workers in camp at use). Appended last.
    #[serde(default)]
    pub militia: u32,
    /// The soldiers this band's tribe or city levies from it (its staffed guard row). Appended last.
    #[serde(default)]
    pub levied_soldiers: u32,
    /// The name of the guard that levies them (empty in no tribe). Appended last.
    #[serde(default)]
    pub levy_government: String,
    /// What the army would fight with if the pack came now, one row per (stance, weapon). Appended last.
    #[serde(default)]
    pub army_toe: Vec<crate::state::battles::BattleToeRowState>,
    /// The same for the militia the call raises. Appended last.
    #[serde(default)]
    pub militia_toe: Vec<crate::state::battles::BattleToeRowState>,
    /// People who would fight holding a weapon. Appended last.
    #[serde(default)]
    pub armed_count: f32,
    /// People who would fight without one: bare-handed warriors plus workers called to the militia that
    /// no weapon could arm. Appended last.
    #[serde(default)]
    pub armed_short: f32,
    /// Of [`Self::armed_short`], the workers the militia call asked for that no weapon could arm.
    /// Appended last.
    #[serde(default)]
    pub militia_short: f32,
    /// The army's skill level. Appended last.
    #[serde(default)]
    pub army_skill: f32,
    /// The army's tier word: `"raw"`, `"trained"`, `"seasoned"` or `"veteran"`. Appended last.
    #[serde(default)]
    pub army_skill_tier: String,
    /// The militia's skill level. Appended last.
    #[serde(default)]
    pub militia_skill: f32,
    /// The militia's tier word. Appended last.
    #[serde(default)]
    pub militia_skill_tier: String,
    /// People out of work and fighting while they heal. Appended last.
    #[serde(default)]
    pub wounded: u32,
    /// Healed people who will never fight again. Appended last.
    #[serde(default)]
    pub unfit_to_fight: u32,
    /// Healed people who can never work again. Appended last.
    #[serde(default)]
    pub unable_to_work: u32,
    /// The army a recon party is following (0 = not following). Appended last.
    #[serde(default)]
    pub expedition_follow_unit: u64,
    /// The most a war party from this band can take this turn: `min(militia, workers to spare)`.
    /// Appended last.
    #[serde(default)]
    pub war_party_max: u32,
    /// Working-age workers not already soldiers: the bound on a recon follow party. Appended last.
    #[serde(default)]
    pub spare_workers: u32,
    /// Strength of the camp's home guard plus the militia it would call. Own bands only. Appended last.
    #[serde(default)]
    pub camp_strength: u32,
    /// Strength of the camp's home Squads alone (no militia). Own bands only. Appended last.
    #[serde(default)]
    pub guard_strength: u32,
    /// The fighting soldiers standing in this band's camp, wherever their home band is (own
    /// resident bands only). Appended last.
    #[serde(default)]
    pub stationed_soldiers: u32,
    /// The band's last camp battle (#975); `false` until one was fought. Appended last.
    #[serde(default)]
    pub has_last_battle: bool,
    #[serde(default)]
    pub last_battle_id: u32,
    #[serde(default)]
    pub last_battle_turn: u32,
    #[serde(default)]
    pub last_battle_killed: u32,
    #[serde(default)]
    pub last_battle_wounded: u32,
    #[serde(default)]
    pub last_battle_militia_killed: u32,
    #[serde(default)]
    pub last_battle_militia_wounded: u32,
    #[serde(default)]
    pub last_battle_heal_turn: u32,
    /// The militia the camp would call to a battle now. Appended last.
    #[serde(default)]
    pub militia_can_answer: u32,
    /// Wild packs this band's people has sighted within `predators.pursuit_radius` of this camp. Own
    /// resident bands only. Appended last.
    #[serde(default)]
    pub packs_in_sight: u32,
    /// A sighted pack has set off for this camp. Own resident bands only. Appended last.
    #[serde(default)]
    pub pack_closing: bool,
    /// Of the packs [`Self::packs_in_sight`] counts, the nearest that has set off for another camp of
    /// this band's people: that camp's band id, `0` for none. Own resident bands only.
    #[serde(default)]
    pub pack_heading_for_band: u64,
    /// What the band holds of each material a rung counts by quality, in standard panels counted on
    /// the axis a BUILD counts it by. Counted materials only; `material_store` is the raw total.
    #[serde(default)]
    pub material_store_panels_build: Vec<MaterialPayoff>,
    /// The same, counted on the axis the standing UPKEEP counts the material by.
    #[serde(default)]
    pub material_store_panels_upkeep: Vec<MaterialPayoff>,
    /// **Logistics (L1, #1075)**: one row per good the band holds or wants, forecast. Own bands only.
    #[serde(default)]
    pub store_rows: Vec<StoreRowState>,
    /// A leader band's asks the pass could not fill this turn. Own bands only.
    #[serde(default)]
    pub open_asks: Vec<OpenAskState>,
    /// ...from becoming a member of a tribe, paid once ever. Appended last.
    #[serde(default)]
    pub leadership_from_tribe: f32,
    /// The holder of this band's post (`0` none). Own bands only. Appended last.
    #[serde(default)]
    pub leader_id: u64,
    /// How many leaders the band has earned. Appended last.
    #[serde(default)]
    pub leaders_earned: u32,
    /// Who leads the band's tribe (`0` in no tribe). Appended last.
    #[serde(default)]
    pub tribe_leader_id: u64,
    /// Whether that is a member-band leader standing in. Appended last.
    #[serde(default)]
    pub tribe_leader_acting: bool,
    /// Turns before the stand-in is made leader for good (`0` with a settled leader). Appended last.
    #[serde(default)]
    pub tribe_leader_acting_turns_left: u32,
    /// The tribe's own leadership bank. Appended last.
    #[serde(default)]
    pub tribe_leadership_practice: f32,
    /// The price of the tribe's next leader. Appended last.
    #[serde(default)]
    pub tribe_leadership_threshold: f32,
    /// The band's bank of each kind of leader, Civic included. Appended last.
    pub leader_banks: Vec<LeaderBankState>,
    /// Its tribe's, the same way. Appended last.
    pub tribe_leader_banks: Vec<LeaderBankState>,
    /// What the leaders over the band give its work, kinds above `0`. Appended last.
    pub leader_help: Vec<LeaderHelpState>,
}

/// **One kind's leader bank** at a band or a tribe (`snapshot.fbs` `LeaderBankState`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LeaderBankState {
    pub specialty: String,
    /// How the specialty is said ("Civic Leader").
    pub specialty_word: String,
    /// Points banked toward the next leader of the kind.
    pub practice: f32,
    /// That leader's price.
    pub threshold: f32,
}

/// **One kind of help the leaders over a band give its work** (`snapshot.fbs` `LeaderHelpState`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct LeaderHelpState {
    pub specialty: String,
    pub specialty_word: String,
    /// The band's figure, a share added.
    pub help: f32,
    pub from_band_leader: f32,
    pub from_tribe_leader: f32,
}

/// **ONE GOOD AT ONE BAND, FORECAST** (`snapshot.fbs` `StoreRowState`) - a row of
/// [`PopulationCohortState::store_rows`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct StoreRowState {
    pub good: String,
    /// `"food"`, `"material"` or `"kit"`.
    pub group: String,
    pub stock: f32,
    pub use_per_turn: f32,
    pub net: f32,
    pub forecast: f32,
    /// Turns until it runs out while falling; `-1` = not falling.
    pub runout: f32,
    /// A leader band's goal in units; `0` = none.
    pub goal: f32,
    pub goal_turns: bool,
    pub goal_value: u32,
    pub hands: f32,
    pub short: u32,
    pub status: u8,
    pub urgency: u8,
    pub give_hungry: u32,
    pub give_slipping: u32,
    pub give_routine: u32,
    pub people_without: f32,
    /// Material units the band's lined-up bench orders and declared builds will still draw, beyond the per-turn use; `0` for every other good.
    pub committed: f32,
    /// Units a neighbour's bench is making for this band, and whose (`BandId`); `0` / `0` for none.
    pub making: u32,
    pub maker_band: u64,
    /// Units the viewer's own queued moves will bring this band / take from it when the turn resolves; both gross-`short` figures stay un-netted.
    pub coming: u32,
    pub leaving: u32,
    /// Units short if the band's own bench made nothing (a kit: the shortfall before its coming units; any other good: equal to `short`). Never below `short`.
    pub short_before_bench: u32,
    /// What makes the good each turn, by source; sums with `used` to `net`.
    pub made: Vec<GoodFlowState>,
    /// What uses the good each turn, by source; sums to `use_per_turn`.
    pub used: Vec<GoodFlowState>,
    /// Units (an item) or amount (a material) of the good lying spare under a goods store's roof (#1077).
    pub sheltered: f32,
    /// Units or amount of the good lying spare in the open, weathering.
    pub open: f32,
    /// Units or amount of the good held in open stores this band may fetch from (#1077).
    pub in_stores: f32,
}

/// **ONE SOURCE'S PART** of a good's per-turn made or used figure (`snapshot.fbs` `GoodFlowState`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct GoodFlowState {
    pub source: String,
    pub amount: f32,
}

/// **ONE OPEN ASK** (`snapshot.fbs` `OpenAskState`) - a row of [`PopulationCohortState::open_asks`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct OpenAskState {
    pub good: String,
    pub want: u32,
    pub urgency: u8,
    /// Turns until it runs out while falling; `-1` = not falling.
    pub runout: f32,
    /// The turn a "Not now" hides it until; `-1` = not snoozed.
    pub snoozed_until: i64,
}

/// **A settlement's progress toward its NEXT stage** (`snapshot.fbs`'s `SettlementProgressState`).
/// A `*_need` of `0` means the stage does not ask that criterion.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct SettlementProgressState {
    pub stage_id: String,
    pub stage_label: String,
    pub stage_icon: String,
    pub people: u32,
    pub people_need: u32,
    pub people_linked: u32,
    pub store_need_rung: String,
    pub store_need_label: String,
    pub store_have_label: String,
    pub store_met: bool,
    pub store_build_fraction: f32,
    pub food: f32,
    pub food_need: f32,
    pub belief: f32,
    pub belief_need: f32,
}

/// **THE TRIBE LEADER'S PROPOSAL** - [`PopulationCohortState::tribe_proposal`]. See `snapshot.fbs`'s
/// `TribeProposalState`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct TribeProposalState {
    pub key: String,
    pub kind: String,
    pub text: String,
    pub tile_x: u32,
    pub tile_y: u32,
    pub for_band: u64,
    /// What is offered (the rung's name, or "Road"). Appended last.
    pub title: String,
    /// What it is for. Appended last.
    pub purpose: String,
}

/// **ONE WORK THE TRIBE OWNS** - a row of [`PopulationCohortState::tribe_works`]. See
/// `snapshot.fbs`'s `TribeWorkState`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct TribeWorkState {
    pub x: u32,
    pub y: u32,
    pub branch: String,
    /// The rung the tribe wants it raised to (`<branch>:<id>`); empty keeps what stands.
    pub target_rung: String,
    pub priority: SourcePriorityState,
    /// The bands carrying a levy row for it this turn, nearest first.
    pub bands: Vec<u32>,
    /// The heads on those rows.
    pub workers: u32,
}

/// `PopulationCohortState::tribe_levy_ceiling`: the band is in no tribe.
pub const TRIBE_LEVY_NOT_IN_A_TRIBE: u8 = 0;
/// `PopulationCohortState::tribe_levy_ceiling`: the tribe levies nothing.
pub const TRIBE_LEVY_NONE: u8 = 1;
/// `PopulationCohortState::tribe_levy_ceiling`: a low ceiling.
pub const TRIBE_LEVY_LOW: u8 = 2;
/// `PopulationCohortState::tribe_levy_ceiling`: a normal ceiling.
pub const TRIBE_LEVY_NORMAL: u8 = 3;
/// `PopulationCohortState::tribe_levy_ceiling`: a high ceiling.
pub const TRIBE_LEVY_HIGH: u8 = 4;

/// `PopulationCohortState::tribe_leader_kind`: the band is in no tribe.
pub const TRIBE_LEADER_NONE: u8 = 0;
/// `PopulationCohortState::tribe_leader_kind`: a member band's chief, promoted.
pub const TRIBE_LEADER_PARAMOUNT_CHIEF: u8 = 1;
/// `PopulationCohortState::tribe_leader_kind`: a member band's elders' council, promoted.
pub const TRIBE_LEADER_COUNCIL_OF_CHIEFS: u8 = 2;

/// `PopulationCohortState::city_mayor_kind`: the band is not a ward.
pub const CITY_LEADER_NONE: u8 = 0;
/// `PopulationCohortState::city_mayor_kind`: the seat ward's chief, promoted.
pub const CITY_LEADER_MAYOR: u8 = 1;
/// `PopulationCohortState::city_mayor_kind`: the seat ward's elders' council, promoted.
pub const CITY_LEADER_ASSEMBLY: u8 = 2;

/// `PopulationCohortState::ward_focus`: the city set nothing on the ward.
pub const WARD_FOCUS_NONE: u8 = 0;
/// `PopulationCohortState::ward_focus`: spare workers go toward food.
pub const WARD_FOCUS_FOOD: u8 = 1;
/// `PopulationCohortState::ward_focus`: spare workers go toward crafts.
pub const WARD_FOCUS_CRAFTS: u8 = 2;
/// `PopulationCohortState::ward_focus`: spare workers go toward learning.
pub const WARD_FOCUS_LEARNING: u8 = 3;
/// `PopulationCohortState::ward_focus`: spare workers go toward belief.
pub const WARD_FOCUS_BELIEF: u8 = 4;

/// `PopulationCohortState::city_short_of` bit: the wards miss the city row's people.
pub const CITY_SHORT_PEOPLE: u8 = 1 << 0;
/// `PopulationCohortState::city_short_of` bit: the wards hold no store of the city row's rung.
pub const CITY_SHORT_GRANARY: u8 = 1 << 1;
/// `PopulationCohortState::city_short_of` bit: the wards miss the city row's stored food.
pub const CITY_SHORT_FOOD: u8 = 1 << 2;
/// `PopulationCohortState::city_short_of` bit: the gathering place misses the city row's belief.
pub const CITY_SHORT_BELIEF: u8 = 1 << 3;

/// **THE SEVEN INPUTS TO A TRIBE'S POINTS RATE** — the weights, or one pair's inputs times them.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Default)]
pub struct TribeClosenessState {
    pub origin: f32,
    pub likeness: f32,
    pub tie: f32,
    pub belief: f32,
    pub monument: f32,
    pub acting: f32,
    /// The settlement-pull input (#176). Appended last.
    pub settlement: f32,
}

/// **ONE PARTNER BAND AND HOW CLOSE THE TWO ARE** — a row of
/// [`PopulationCohortState::tribe_pairs`]. See `snapshot.fbs`'s `TribePairState`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct TribePairState {
    pub partner_band: u64,
    pub partner_name: String,
    /// Points banked toward a tribe (same scale as `tribe_threshold`).
    pub points: f32,
    pub contribution: TribeClosenessState,
    /// Whether the partner has a leader of its own. Appended last.
    #[serde(default)]
    pub partner_has_leader: bool,
}

/// **ONE IMPROVEMENT A BAND HOLDS ON A BAND-KIND BRANCH** — a row of
/// [`PopulationCohortState::band_improvements`], [`crate::TileImprovementState`]'s shape with the
/// tile taken away (the band is the key). See `snapshot.fbs`'s `BandImprovementState` for each
/// field's contract.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct BandImprovementState {
    /// The band-kind branch id.
    pub branch: String,
    /// The rung held, `<branch>:<id>`.
    pub current_rung: String,
    /// The rung the head build is raising it to, `""` where nothing is queued.
    pub build_destination_rung: String,
    /// The legs still to lay, in climb order.
    pub build_legs: Vec<crate::state::subsistence::BuildLegState>,
    /// The head build's countdown (`NO_BUILD_TURNS_ESTIMATE` where there is none).
    #[serde(default = "no_build_turns_estimate")]
    pub build_turns_remaining: i32,
    /// Why the head build is stuck, `""` when it is not.
    pub build_blocked_reason: String,
    pub upkeep_demand: f32,
    pub upkeep_supplied: f32,
    pub upkeep_shortfall: f32,
    pub neglect_turns: u32,
    pub has_neglect_grace: bool,
    pub neglect_grace_remaining: u32,
    /// Whole hands the stamped bill calls for at the bare rate.
    pub upkeep_workers_needed: u32,
    /// How many of the crew's hands the keeping took this turn.
    pub upkeep_hands: f32,
    /// Whether the keeping crew's tool claim was filled less than in full.
    pub upkeep_tools_short: bool,
    /// The keeping tools, one line per item the crew claimed.
    pub upkeep_toe: Vec<KitToeLineState>,
    /// The builders on this improvement's declared build (see
    /// [`crate::state::subsistence::ForagePatchState::builders_staffed`]).
    pub builders_staffed: u32,
    /// Of those, the ones holding the rung's build kit.
    pub builders_kitted: u32,
    /// The most builders the build could take this turn.
    pub builders_cap: u32,
    /// The tools the build's builders asked for and what they were given.
    pub build_toe: Vec<PoolToeLineState>,
    /// Whether this band has a build declared on this improvement.
    pub is_queued: bool,
    /// The meter on the rung being raised, `0..=1`. Appended last.
    pub build_fraction: f32,
    /// Whether the declared build here is a repair the sim declared again for a slipped rung (appended last).
    pub is_repair: bool,
}

impl Default for BandImprovementState {
    fn default() -> Self {
        Self {
            branch: String::new(),
            current_rung: String::new(),
            build_destination_rung: String::new(),
            build_legs: Vec::new(),
            build_turns_remaining: no_build_turns_estimate(),
            build_blocked_reason: String::new(),
            upkeep_demand: 0.0,
            upkeep_supplied: 0.0,
            upkeep_shortfall: 0.0,
            neglect_turns: 0,
            has_neglect_grace: false,
            neglect_grace_remaining: 0,
            upkeep_workers_needed: 0,
            upkeep_hands: 0.0,
            upkeep_tools_short: false,
            upkeep_toe: Vec::new(),
            builders_staffed: 0,
            builders_kitted: 0,
            builders_cap: 0,
            build_toe: Vec::new(),
            is_queued: false,
            build_fraction: 0.0,
            is_repair: false,
        }
    }
}

/// The serde default of [`BandImprovementState::build_turns_remaining`] — the *no estimate*
/// sentinel, so a row decoded from a document that predates the field reads *"the sim has no
/// number"* rather than the `0` a derived default would give, which renders as a finished build.
fn no_build_turns_estimate() -> i32 {
    crate::NO_BUILD_TURNS_ESTIMATE
}

/// **An amount of one material** — a recipe input per pass ([`KitNeedRecipeState::inputs`], the
/// bench's material efficiency already applied) or a free stock
/// ([`PopulationCohortState::materials_free`]).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct MaterialAmountState {
    pub material_id: String,
    pub amount: f32,
}

/// **One orderable kit's standing** (#780) — a row of [`PopulationCohortState::kit_needs`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KitNeedState {
    pub kit_id: String,
    pub display_name: String,
    /// The job tokens the kit is sent on, config order.
    pub jobs: Vec<String>,
    /// People on those jobs.
    pub people: u32,
    pub items: Vec<KitNeedItemState>,
}

/// **One item of a kit** — `have` counts only units that serve the kit's own jobs (plus spare units
/// nobody holds); `queued` is what the bench already owes.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KitNeedItemState {
    pub item_id: String,
    pub workers_per_unit: u32,
    pub have: u32,
    pub queued: u32,
    /// One per recipe that outputs the item, book order.
    pub recipes: Vec<KitNeedRecipeState>,
    /// Units the claims on this kit asked for (0 when no row chose it).
    pub claimed: f32,
    /// Whole units still missing on those claims, before the bench's queue nets them.
    pub short: u32,
    /// Whole units parked on the bench's finished list (stocked next turn); `queued` includes them.
    pub finished: u32,
}

/// **One recipe that makes a kit item** — its output per pass and its per-pass inputs.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KitNeedRecipeState {
    pub recipe_id: String,
    pub output_per_pass: f32,
    pub inputs: Vec<MaterialAmountState>,
}

/// **One whole-kit order on the bench's queue** (#780) — a row of [`BenchState::kit_orders`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BenchKitOrderState {
    pub id: u32,
    pub kit_id: String,
    pub kits: u32,
    /// Items its finished parts made.
    pub done: u32,
    /// Whole kits made: the lowest `made` across its parts, finished ones included.
    #[serde(default)]
    pub kits_made: u32,
}

/// **ONE PEOPLE PULLING ONE BAND** — a row of [`PopulationCohortState::culture_pressures`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct CulturePressureState {
    /// The pulling people.
    pub faction: u32,
    pub pressure: f32,
    /// `0` none, `1` pulled, `2` asked, `3` forced.
    pub phase: u8,
    /// The band's culture is close to that people's average.
    pub close: bool,
    /// Turns left on the clock toward the next phase; `0` when that clock is not running.
    pub turns_to_next: u16,
}

/// **A BAND'S ORDER FOR ONE KIND** (#860) - a row of [`PopulationCohortState::band_orders`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BandOrderState {
    /// `"food"`, `"fodder"` or a material id.
    pub kind: String,
    /// The stock the band wants kept (units for a material, turns for food and fodder); never `0`.
    pub target: u32,
    pub priority: SourcePriorityState,
    /// Whether the chief works the kind (`false`: the player crews it).
    pub chief_owned: bool,
    /// The band's per-turn draw on the kind (upkeep, road keeping, builds).
    pub draw: f32,
    /// What the band holds of the kind now.
    pub on_hand: f32,
    /// Whether the game picked a site to dig at; `site_x` / `site_y` are meaningful only then.
    pub has_site: bool,
    pub site_x: u32,
    pub site_y: u32,
    /// Whether the order has anything to keep up with (false for fodder while no pen eats hay).
    pub has_consumers: bool,
    /// Heads staffed on the order's keep-up crew this turn (pass 1), across all its rows.
    pub hold_heads: u32,
    /// Heads the keep-up crew wanted.
    pub hold_wanted: u32,
    /// Heads staffed toward the refill (pass 2).
    pub refill_heads: u32,
    /// Heads the refill wanted; `0` at or above the target.
    pub refill_wanted: u32,
    /// What the band brings in of the kind over all its rows, in the order's units a turn: the steady
    /// income for food, last turn's landing for hay and materials.
    pub take: f32,
    /// What the order's candidate sites give a turn at its floor without being drawn down; never
    /// below `draw` for a deposit that does not regrow.
    pub sustainable: f32,
    /// What holds the order up: `""` (no hands short), `"land"`, `"kit"` or `"hands"` - see
    /// `snapshot.fbs`.
    pub limit: String,
    /// The kit item the order's rows are short of when `limit` is `"kit"`.
    pub limit_item: String,
    /// When `limit` is `"land"`: what the order's candidate sites could give a turn at most.
    pub land_gives: f32,
    /// When `limit` is `"kit"`: the units of `limit_item` the order's listed rows lack.
    pub limit_count: u32,
}

/// **ONE KEEPING CLASS'S SPOILAGE PER TURN** — a row of [`PopulationCohortState::spoil_ahead`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KeepingSpoilState {
    /// The keeping class id.
    pub keeping: String,
    /// Food a turn that class spoils in the band's larder and stores.
    pub food: f32,
}

/// **A MATERIAL KEEP ORDER A PROPOSAL RAISES** — a row of [`ChiefProposalState::keep_raises`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KeepRaiseState {
    pub material: String,
    /// The keep target before and after the raise.
    pub from: u32,
    pub to: u32,
}

/// **A CHIEF'S BUILD PROPOSAL** — the row of [`PopulationCohortState::chief_proposals`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct ChiefProposalState {
    /// What `defer_proposal` names.
    pub build_key: String,
    /// The rung's wire key (`branch:rung`), its branch and its verb.
    pub rung: String,
    pub branch: String,
    pub verb: String,
    /// "dig a storage pit".
    pub phrase: String,
    pub has_tile: bool,
    pub tile_x: u32,
    pub tile_y: u32,
    /// "0.4 food a turn spoiling"; empty without a food figure.
    pub reason: String,
    pub food_saved: f32,
    pub idle: u32,
    pub idle_turns: u32,
    /// 0 idle, 1 noticed, 2 wasted.
    pub escalation: u32,
    pub keep_raises: Vec<KeepRaiseState>,
    /// The fully resolved sentence.
    pub text: String,
    /// What raised the proposal: `"idle"` or `"food_falling"`. Appended last.
    #[serde(default)]
    pub trigger: String,
    /// For the chief's land warning (`trigger == "land_shortfall"`): how many of the band the land
    /// inside his reach, improved as far as the band knows how, can feed. Zero on a build offer. Appended last.
    #[serde(default)]
    pub feedable: u32,
    /// For the land warning: how many mouths the band has (`N` of "feeds about F of our N"). Zero on a
    /// build offer. Appended last.
    #[serde(default)]
    pub mouths: u32,
}

/// **ONE PRESERVATION RUNG THE BAND HOLDS** — a row of [`PopulationCohortState::held_stores`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct HeldStoreState {
    /// The rung's wire key (`branch:rung`).
    pub rung: String,
    /// The keeping class it lengthens.
    pub keeping: String,
    /// The shelf life, in turns, the class has while it is held.
    pub shelf_life_turns: f32,
}

/// **ONE STORAGE RUNG THE BAND DOES NOT HOLD** — a row of [`PopulationCohortState::storage_saves`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct StorageSaveState {
    /// The rung's wire key (`branch:rung`).
    pub rung: String,
    /// The keeping class the preservation entry lengthens.
    pub keeping: String,
    /// Food a turn the band would save by holding it.
    pub food_saved: f32,
    /// Does the band's faction know the rung's lesson?
    pub lesson_known: bool,
    /// Is a build of the rung already declared for the band?
    pub declared: bool,
    /// The build's material (empty when it draws none), what the bill needs, what the band holds.
    pub material_id: String,
    pub material_needed: f32,
    pub material_on_hand: f32,
    /// A tile improvement on the band's own tile (a store) rather than a band improvement.
    pub tile_kept: bool,
    /// A goods store's row: the carry weight a turn that one storehouse on the band's tile would stop
    /// the weather wearing out (#1077). `0` on a food row.
    pub goods_saved: f32,
    /// The rung's build cost in work units, and what holding it owes a turn in the same unit.
    pub build_work: f32,
    pub upkeep_work: f32,
}

/// **ONE OPEN STORE A BAND MAY FETCH FROM** — a row of [`PopulationCohortState::open_stores`] (#1077).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct OpenStoreRefState {
    pub x: u32,
    pub y: u32,
    /// The store's branch id (`food_stores`, `goods_stores`).
    pub branch: String,
}

/// **ONE KEEPING CLASS'S HUNTING MEAL** — a row of [`PopulationCohortState::hunt_meals`]: the food
/// the band cannot cover otherwise before a kill landing in `keeping` spoils.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct KeepingMealState {
    /// The keeping class id.
    pub keeping: String,
    /// Food the meal calls for.
    pub food: f32,
}

/// **ONE OWN-PEOPLE BAND IN A BREEDING POPULATION** — a row of
/// [`PopulationCohortState::breeding_members`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BreedingMemberState {
    pub band_id: u64,
    /// How many founding lines the band itself holds.
    pub lines: u32,
    /// Whole people in the band after this turn.
    pub people: u32,
    /// In touch with the rest only through a tie that is bleeding (no contact in the last
    /// Visibility pass on any edge to another member). `false` for a lone band.
    pub fading: bool,
}

/// **ONE OTHER PEOPLE CONTRIBUTING LINES TO A BREEDING POPULATION** — a row of
/// [`PopulationCohortState::breeding_peoples`]. Carries no head-count.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BreedingPeopleState {
    pub faction: u32,
    /// Union lines that came only from this people's in-touch bands.
    pub lines: u32,
    /// No in-touch band of this people carried contact with any member in the last Visibility pass.
    pub fading: bool,
}

/// `PopulationCohortState::belief_relay_hops` for a band that holds an anchor no chain of its own
/// people reaches — fully away.
pub const BELIEF_RELAY_UNREACHED: u8 = u8::MAX;
/// The longest relay chain the wire can state; a longer one publishes this.
pub const BELIEF_RELAY_MAX_HOPS: u8 = BELIEF_RELAY_UNREACHED - 1;

/// `PopulationCohortState.heartLastContactTurn` when no tie joins the band to its people's heart.
pub const NO_HEART_CONTACT: i64 = -1;

/// **ONE GOOD THAT CROSSED A BAND'S STORE, BY CAUSE** — a row of
/// [`PopulationCohortState::transfer_crossings`]. The code tables are in `snapshot.fbs`'s
/// `TransferCrossingState`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct TransferCrossingState {
    /// The store key — `"provisions"`, `"fodder"`, or a `materials.json` material id.
    pub commodity: String,
    /// A material's exact reading of what crossed, per axis in the material's declared order.
    /// Empty for provisions and fodder.
    pub readings: Vec<CharacteristicReadingState>,
    /// `0` = in, `1` = out.
    pub direction: u8,
    /// `0` = local, `1` = route — always the cause's own link.
    pub link: u8,
    /// `0` pooled (retired, L1 #1075: nothing writes it), `1` dowry_out, `2` dowry_in, `3` shipment_out, `4` shipment_in, `5` party_home,
    /// `6` party_provisions, `7` shipment_returned (a shipment's undelivered cargo coming home,
    /// naming the destination its `shipment_out` named), `8` party_defected (another people's party
    /// joined this band with what it carried, naming the band it was sent out from), `9` exchange_out,
    /// `10` exchange_in, `11` plunder (a winning unit's raid out of the camp it won). ⛔ A pooled row
    /// (old saves only) never names a counterparty; a `delivered` row (code 12) names both ends.
    pub cause: u8,
    /// The other band's `band_id`, `0` = none.
    pub counterparty_band_id: u64,
    /// Its name; empty = the sim can no longer name it (render the `Band #<id>` fallback).
    pub counterparty_name: String,
    /// Its faction — meaningful only when [`Self::counterparty_band_id`] is non-zero.
    pub counterparty_faction: u32,
    /// The carrying party's `band_id`, `0` = no party. The key one shipment's goods group under.
    pub party_id: u64,
    /// The store tile the goods crossed through (#1077); meaningful only when `has_store`.
    pub has_store: bool,
    pub store_x: u32,
    pub store_y: u32,
    /// A positive magnitude; [`Self::direction`] carries the sign.
    pub amount: f32,
}

/// **ONE SUPPLY-NETWORK LINK OF ONE BAND** — a row of [`PopulationCohortState::pooling_links`] (name kept from the retired pooling).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct PoolingLinkState {
    /// The band at the other end.
    pub band_id: u64,
    /// Hex distance between the two camps this turn.
    pub distance_tiles: u32,
    /// The rung holding the run, as a `RouteRungState.rung_key` (`"route:trail"`); `""` where any
    /// tile on the path has no kept road.
    pub rung_id: String,
}

/// **ONE LINE OF ONE STANDING POOL'S TABLE OF EQUIPMENT** — a row of
/// [`PopulationCohortState::pool_toe`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct PoolToeLineState {
    /// Which pool, in the [`LaborAssignmentState::kind`] vocabulary — `"roadwork"` or `"builders"`.
    pub pool: String,
    /// The `equipment.json` item id this line is about.
    pub item_id: String,
    /// **Units the pool's sites require this turn** — one per hand standing on a site the tool
    /// serves, divided by the item's `workers_per_unit`. ⛔ **Never `0`**: a line exists only where
    /// something is required, so a reader may divide by it.
    pub required: f32,
    /// **Units the band's settlement actually handed this pool.**
    ///
    /// ⛔ **IT IS IN WHOLE UNITS AND MAY EXCEED [`Self::required`]**, so the satisfied test is
    /// `filled >= required` and a shortfall is `(required - filled).max(0.0)` — **never**
    /// `filled == required`, and never a bare subtraction, which goes negative. A tool is a
    /// countable object carried by a **person**, so the settlement pays each `(pool, tier)` group
    /// `ceil` of its bid in whole tools: a pool whose hands come to a fraction of a unit — one
    /// keeper spending part of a turn on a dirt road requires `0.136` of the earthmoving gear — is
    /// handed the one whole tool that keeper carries, and the line reads `filled 1.0` against
    /// `required 0.136`. That is the **common** case, not an edge one, because a pool's hands come
    /// out of a continuous split.
    ///
    /// `0` is a pool the settlement reached with nothing (its sites work bare on this line); a
    /// positive `filled` short of `required` is the part-served share of a priority tier the stock
    /// could not cover. Tools are settled **band-wide per item**, so two pools reaching for one
    /// stock divide it here.
    pub filled: f32,
}

/// **ONE KEEPING POOL'S CREW ACCOUNT** — a row of [`PopulationCohortState::pool_crew`], where the
/// rules that govern the vector are stated.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct PoolCrewLineState {
    /// Which pool, in the [`LaborAssignmentState::kind`] vocabulary — `"roadwork"`, the one keeping
    /// pool left. ⛔ **Never `"builders"`.**
    pub pool: String,
    /// **Keepers this pool employed on nothing at all this turn.**
    ///
    /// ⛔ **IN KEEPERS, AND MAY BE FRACTIONAL** — a pool's share arithmetic is continuous, so
    /// `1.68` keepers left standing is an ordinary reading rather than a rounding artefact. Keepers
    /// rather than work units deliberately: the control the player presses is a stepper in
    /// *keepers*, and a client wanting work multiplies by a rate it already publishes.
    ///
    /// ⛔ **STRUCK AFTER THE BARE-HAND TOP-UP, NOT BEFORE IT.** The plan leaves hands standing,
    /// then step 5 (`docs/plan_pool_toe.md` §2.3) puts as many of them as it can onto the sites
    /// still short, bare. What is published is what step 5 could **not** place — so it means
    /// *"these people did nothing at all this turn"* and not *"the geared plan had no use for
    /// them"*. `0` is a pool that employed every hand it was given.
    ///
    /// ⛔ **IT MEANS NOTHING WITHOUT [`Self::keepers`]** — it was struck against *that* head count,
    /// which is the one the turn settled and not necessarily the one the band's row carries now.
    pub idle_keepers: f32,
    /// **THE HEAD COUNT [`Self::idle_keepers`] WAS STRUCK AGAINST** — the keepers this pool held
    /// when the turn settled it.
    ///
    /// ⛔ **A READER THAT IGNORES IT IS READING A FIGURE WHOSE BASIS HAS ALREADY MOVED.** A labor
    /// row is edited the instant the player presses the stepper, outside the turn, while this line
    /// is stamped only when the turn settles the pool — so between a press and the next turn
    /// resolution the row carries the new head count and `idle_keepers` still describes the old
    /// one. A reader projecting a live edit takes `idle_keepers + (its own current head count −
    /// keepers)`, floored at zero; the added hand is **bare** (`docs/plan_pool_toe.md` §2.3 step
    /// 5), which is what lets a client price the *change* without being able to price the absolute.
    ///
    /// In keepers and a float like every other hand quantity on this wire, so the subtraction above
    /// casts nothing.
    pub keepers: f32,
}

/// **One run of a band's hunt workers holding the same gear** — a row of
/// [`PopulationCohortState::hunt_crews`], and the sim's own answer rather than an input to a
/// client-side derivation.
///
/// # The hunt gate is why one number per band is not enough
///
/// `max(0, hunter_attack − defense)` decides whether a species can be taken **at all**. A band with
/// ten spears and seventeen hunters takes a Red Deer with ten of them and not with the other seven,
/// and [`PopulationCohortState::hunter_attack`] — the *best-equipped* crew's tier — says only the
/// reassuring half of that. This is the division `EquipmentConfig::coverage` already resolved for
/// the take.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BandKitCrewState {
    /// How many of the band's hunters are in this run. Fractional, because a forecast's head counts
    /// are.
    pub workers: f32,
    /// This run's own `attack` tier — **flat, never a blend of two tiers**.
    pub hunter_attack: f32,
    /// What this run is holding, by `equipment.json` item id. Empty for a bare-handed run, which is
    /// an ordinary crew and not a sentinel.
    pub item_ids: Vec<String>,
}

/// **One axis of one batch — the exact reading AND the band it falls in.**
///
/// Both, deliberately. The band is the merge key and the panel's word; the **exact** value is what
/// crafting reads, so two `good` hides are not interchangeable and a client with only the band could
/// not explain why one pile made a fine sled and another a standard one.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct CharacteristicReadingState {
    /// The material's own axis id — `toughness`, `suppleness`, `fineness`, …
    pub axis: String,
    /// The batch's **exact** amount-weighted average on this axis, `0..1`.
    pub value: f32,
    /// The `characteristic_bands` rung [`Self::value`] falls in — `poor` / `fair` / `good` /
    /// `excellent`. **It rates the AXIS, not the material.**
    pub band_name: String,
}

/// **One pile of one material at one rating** — a row of
/// [`PopulationCohortState::material_batches`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct MaterialBatchState {
    /// The `materials.json` id. **Generic** — `hide`, never `deer_hide`.
    pub material_id: String,
    pub amount: f32,
    pub readings: Vec<CharacteristicReadingState>,
    /// The nearest declared **variety** of this material, or `""` when it declares none — which is
    /// every shipped material. Varieties are naming, not materials.
    pub variety_name: String,
}

/// **What a draw is short, as a number.** The panel says *"Short 4.9 bone"*, never *"cannot craft"*,
/// so the arithmetic is done sim-side and never re-derived.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct MaterialShortfallState {
    pub material_id: String,
    /// The recipe's stated amount **after** the bench tool's material efficiency.
    pub required: f32,
    /// What the band's store holds, summed over its batches.
    pub held: f32,
    /// `required − held`. Always `> 0` on a published row.
    pub short: f32,
}

/// **What is on a band's bench** - the queue of orders, **all worked at once** and staffed by the
/// sim (#873). Everything about an order rides its [`BenchOrderState`]; this row carries only what
/// is the bench's.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BenchState {
    /// **Every crafter the sim staffed on the bench** - the sum of the orders' crews (before any
    /// muster loan).
    pub workers: u32,
    /// **THE QUEUE, in queue order.** Empty on an idle bench. An order's index here is the `order`
    /// the queue verbs address.
    #[serde(default)]
    pub orders: Vec<BenchOrderState>,
    /// **Auto-craft is on for this bench** - one order is added whenever crafters are free.
    #[serde(default)]
    pub auto: bool,
    /// **The item ids the player skipped** while auto-craft waited on them, sorted.
    #[serde(default)]
    pub auto_skipped: Vec<String>,
    /// **The hands the bench lends to a hunting-by-need crew next turn** - the sum of the orders'
    /// [`BenchOrderState::lent_to_hunt`]. `0` when nothing is lent.
    #[serde(default)]
    pub lent_to_hunt: u32,
    /// **The live whole-kit orders**, oldest first (#780).
    #[serde(default)]
    pub kit_orders: Vec<BenchKitOrderState>,
    /// **What the bench has set aside, per material** - the sum over every order's items in flight.
    #[serde(default)]
    pub set_aside: Vec<DrawnInputState>,
    /// **Why auto-craft has not started the top suggestion**, resolved sim-side by the pick the fill
    /// uses (`"No idle hands to start Spears"`, `"Spears: Short 0.4 bone"`). Empty when not waiting,
    /// auto is off, or there is nothing to make.
    #[serde(default)]
    pub auto_wait_reason: String,
}

/// **One order on a bench's queue** - `recipe x count` and everything the sim decided about it, a
/// row of [`BenchState::orders`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BenchOrderState {
    pub recipe_id: String,
    /// Items the order asks for - always `>= 1`.
    pub count: u32,
    /// Items it has finished. The order leaves the queue when this reaches [`Self::count`].
    pub made: u32,
    /// Worker-turns accrued across every item of the order in flight.
    pub progress: f32,
    /// The order holds at least one item in flight.
    pub drawn: bool,
    /// **Why this order is not moving**, in the craft-offer vocabulary: `"Short 4.9 bone"` (an input
    /// short with nothing in flight, `danger`) or `"No spare hands this turn"` (workable, no crafter,
    /// `neutral`). `""` for an order with a crew.
    #[serde(default)]
    pub blocked_reason: String,
    /// `danger` | `neutral` | `""`.
    #[serde(default)]
    pub blocked_severity: String,
    /// **What the stock on hand cannot cover of this order's whole run** - a forecast, not a block.
    #[serde(default)]
    pub short_to_finish: Vec<MaterialShortfallState>,
    /// The band's own sims queued this order rather than the player: auto-craft or the chief.
    #[serde(default)]
    pub auto: bool,
    /// The chief queued this order (always with `auto`), not the Auto switch.
    #[serde(default)]
    pub by_chief: bool,
    /// Why the chief queued it: `0` ordinary, `1` neighbour, `2` spare (`ChiefOrderPurpose`).
    pub purpose: u8,
    /// The asking bands this order's owed units are made for, in the order they are served.
    pub for_bands: Vec<BenchOrderForState>,
    /// [`Self::blocked_reason`] one reason an entry, in the order it joins them; empty when nothing
    /// blocks.
    pub blocked_reasons: Vec<String>,
    /// **The kit order this order is a part of** ([`BenchKitOrderState::id`]); `0` for a plain
    /// order. A kit order's parts are contiguous in [`BenchState::orders`].
    #[serde(default)]
    pub kit_order: u32,
    /// **The order's own priority** - the same [`SourcePriorityState`] a worked row carries. A kit
    /// order's parts share one.
    #[serde(default)]
    pub priority: SourcePriorityState,
    /// **The staffed crew**, before any muster loan: crafters holding the bench tool.
    #[serde(default)]
    pub crew_at_tool: u32,
    /// The staffed crafters working by hand.
    #[serde(default)]
    pub crew_by_hand: u32,
    /// **The cap the staffing used** - `crafters_per_item x items it could work`.
    #[serde(default)]
    pub crew_cap: u32,
    /// The recipe's `crafters_per_item`.
    #[serde(default)]
    pub crew_per_item: u32,
    /// Items set aside and being worked.
    #[serde(default)]
    pub items_in_flight: u32,
    /// The recipe's display name.
    #[serde(default)]
    pub display_name: String,
    /// The craft id one finished item credits.
    #[serde(default)]
    pub teaches: String,
    /// Worker-turns one item of this recipe costs.
    #[serde(default)]
    pub work: f32,
    /// **What this order accrues next turn** over every item it works, net of lent hands - the one
    /// rate authority; a client must not re-derive it.
    #[serde(default)]
    pub rate_per_turn: f32,
    /// The grade of the oldest item in flight; `""` when none or the recipe resolves no grade.
    #[serde(default)]
    pub output_grade: String,
    /// The bench tool item id the recipe's material uses; `""` = it has none.
    #[serde(default)]
    pub bench_tool: String,
    /// What was set aside across this order's items in flight, one row per material.
    #[serde(default)]
    pub drawn_inputs: Vec<DrawnInputState>,
    /// **This order's share of next turn's muster.**
    #[serde(default)]
    pub lent_to_hunt: u32,
    /// **The items of this order still to make that are for the tribe** (levy rows' units): the
    /// queue meets the band's own demand first, then the tribe's. Derived each turn.
    #[serde(default)]
    pub for_tribe: u32,
}

/// **One craft suggestion** — an item the band's consumers went without, and how many to make. A row
/// of [`PopulationCohortState::craft_suggestions`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct CraftSuggestionState {
    /// The `equipment.json` item id.
    pub item_id: String,
    /// Units to make — the whole shortfall less what is already queued, always `>= 1`.
    pub count: u32,
    /// **The score** — workers whose job needs the item and who went without it, summed over
    /// [`Self::sources`].
    pub workers_without: f32,
    /// Work a turn the missing units would add back, summed over [`Self::sources`]; `0` for gear
    /// that adds no build or keeping work.
    pub work_per_turn: f32,
    pub sources: Vec<CraftSuggestionSourceState>,
    /// What the whole [`Self::count`] would need that the stock left after the queue cannot cover;
    /// empty when covered or when no recipe makes the item.
    #[serde(default)]
    pub shortfalls: Vec<MaterialShortfallState>,
    /// **The share of [`Self::count`] that is a forecast** (#778): units that will wear out before
    /// the bench could replace them. `count - upcoming_count` is what is short today.
    pub upcoming_count: u32,
    /// Turns until the unit in hand wears out at the recent wear rate; `0` with no forecast.
    pub expires_in_turns: f32,
    /// The bench's lead time for one more unit, in whole turns (`>= 1`); `0` with no forecast.
    pub lead_turns: u32,
    /// What the suggestion is called - an item's name or a material's title; never the raw id.
    #[serde(default)]
    pub display_name: String,
    /// Why, when it is not a kit going without: `for Corral Wild Boar` on a build-material
    /// suggestion; empty for a kit suggestion.
    #[serde(default)]
    pub reason: String,
    /// Crew-free bench turns a suggested bench tool saves on the work lined up for the material it
    /// bounds; `0` on every other suggestion.
    #[serde(default)]
    pub bench_turns_saved: f32,
    /// The same tool's cost in the same crew-free bench turns; `0` on every other suggestion.
    #[serde(default)]
    pub bench_build_turns: f32,
    /// **The units of [`Self::count`] owed to levy rows**, the band's own demand being met first by
    /// the queue; never above `count`.
    #[serde(default)]
    pub for_tribe_count: u32,
}

/// **One consumer going without a suggested item** — a row of [`CraftSuggestionState::sources`].
/// The `kind` / `job` / target keys are spelled as `snapshot.fbs`'s `CraftSuggestionSource` states.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct CraftSuggestionSourceState {
    /// `"pool"` | `"site"` | `"take"` | `"build"` | `"bench"` | `"asked"`.
    pub kind: String,
    /// The pool token, or the labor row's kind.
    pub job: String,
    pub target_x: u32,
    pub target_y: u32,
    pub fauna_id: String,
    pub material: String,
    /// `(required − filled)`, never below zero, in units of the item.
    pub missing_units: f32,
    /// `missing_units × workers_per_unit`.
    pub workers_without: f32,
    /// `workers_without × build_work` on a pool, site or queued build; `0` on a take row.
    pub work_per_turn: f32,
    /// The consumer is a levy row (a tribe's work on this band's list), or a declared build whose
    /// builders are one.
    #[serde(default)]
    pub for_tribe: bool,
    /// The asking band's durable id on a `"asked"` line; `0` on every other kind.
    pub asked_band: u64,
}

/// **One asking band's units on a bench order** (`snapshot.fbs` `BenchOrderFor`) - a row of [`BenchOrderState::for_bands`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BenchOrderForState {
    /// The asker's durable `BandId`.
    pub band_id: u64,
    pub units: u32,
}

/// **One material of the pile a bench has already withdrawn** for the items in flight - a row of
/// [`BenchOrderState::drawn_inputs`] and of [`BenchState::set_aside`].
///
/// It is the **withdrawn** amount, not the recipe's stated input and not a shortfall's `required`:
/// those differ once a bench tool's material efficiency applies, and the readout's whole job is to
/// name what will really be lost when the job is cleared.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct DrawnInputState {
    /// The `materials.json` id. **Generic** — `hide`, never `deer_hide`.
    pub material_id: String,
    pub amount: f32,
}

/// **One recipe, offered or refused** — a row of [`PopulationCohortState::craft_offers`], and there
/// is one for **every** recipe in the book, always.
///
/// # `reason` and `severity` are the contract, not `available`
///
/// *"Not needed yet"* is a **shrug** and a shortage is a **problem**. They are different strings and
/// different severities on this wire precisely because a client deriving both from a boolean cannot
/// tell them apart. Render [`Self::reason`] verbatim; never substitute *"cannot craft"*, and never
/// re-derive a reason, a shortfall or a grade.
///
/// # Several offers can be ONE ledger row
///
/// An item may have more than one recipe (a spear pointed with bone, a spear knapped from stone), so
/// several offers share an [`Self::output_item_id`]. The ledger shows one row per item; the last five
/// fields are what its recipe popup and Make-picker read, all resolved sim-side.
///
/// **`Default` is written by hand** because [`Self::owned_at_tier`]'s default is
/// [`OWNED_AT_TIER_UNATTRIBUTED`] (`-1`), not `0`: the FlatBuffers schema says `= -1`, and a derived
/// `Default` would answer `0` — *"owns none at this tier"*, a real count — on every row a fixture
/// builds with `..Default::default()`. Serde takes no default for it: a missing field fails to
/// deserialize like every other field here.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CraftOfferState {
    pub recipe_id: String,
    /// **The row's name, not the recipe's** — the output item's own `display_name`, or the material's
    /// title for a stock recipe. Two offers for one item carry the same string; [`Self::recipe_label`]
    /// tells them apart.
    pub display_name: String,
    /// `kit` (a party carries it) | `tool` (it bounds one material at the bench) | `stock` (it makes
    /// a material) — the three groups the design's ledger is drawn in.
    pub group: String,
    /// The equipment id this recipe makes, `""` for a material recipe. The join key from an offer
    /// row to its [`EquipmentBatchState`] rows.
    pub output_item_id: String,
    /// Would a pass make progress **right now**: the craft is known, the bench rate is non-zero, and
    /// the pile is there.
    pub available: bool,
    /// The resolved refusal or invitation. See the type docs.
    pub reason: String,
    /// `danger` | `neutral` | `good`.
    pub severity: String,
    pub shortfalls: Vec<MaterialShortfallState>,
    /// **The grade the draw would select** out of the band's stock right now, after the tool's
    /// quality ceiling. It is a `characteristic_bands` **name** — `poor` / `fair` / `good` /
    /// `excellent` — because there is one quality ladder for the whole game. `""` on a recipe that
    /// reads no characteristic.
    pub output_grade: String,
    /// This recipe is the running job — the row's button is spent (*"On the bench"*).
    pub on_bench: bool,
    /// **The recipe's own short name among its siblings** — *Bone*, *Flint*, *Withy*. `""` on a
    /// recipe that is the only one making its output.
    pub recipe_label: String,
    /// **What this recipe would make, from this band's store right now** — one resolved headline,
    /// `26 attack`, `8 carry`, `+0.7 build work`, `2 tile vantage`. The grade effect at
    /// [`Self::output_grade`] for a graded recipe, the output tier's own effect otherwise. `""` for a
    /// material output and for a bench tool.
    pub makes: String,
    /// **How long one fresh unit at this recipe's tier lasts**, in the item's headline wear quantum
    /// and the wording [`EquipmentBatchState::life`] counts in — `175 blows`,
    /// `2500 biomass gathered`. `""` for a material output.
    pub lasts: String,
    /// **The recipe this row suggests** — exactly one offer per row is `true`, a row being every
    /// offer that makes the same item or, for a stock recipe, the same material. The offer that is
    /// [`Self::on_bench`] if any, else the recipe this band last started for the row if it is
    /// available now, else the first available in book order, else the last started, else the
    /// first in book order.
    pub suggested: bool,
    /// **Units of this item the band owns at this recipe's tier**, or [`OWNED_AT_TIER_UNATTRIBUTED`]
    /// when every recipe making the item makes the **same** tier — the ledger never recorded which
    /// recipe made a unit, so a count per recipe there would be invented. `0` is a real count.
    pub owned_at_tier: i32,
    /// **May this recipe be queued** — every craft it requires is known; the Make button's gate.
    /// Materials and tools do not gate it (`available` is "a pass can run now").
    pub queueable: bool,
    /// The material id a stock recipe makes (`hurdles`), empty for an equipment recipe - the join
    /// key onto a craft suggestion that names a material.
    pub output_material_id: String,
}

/// **What [`CraftOfferState::owned_at_tier`] publishes when a per-recipe count would be invented** —
/// every recipe making the item makes the same tier, so there is nothing to attribute a unit to.
/// Matches the schema's `ownedAtTier:int = -1`.
pub const OWNED_AT_TIER_UNATTRIBUTED: i32 = -1;

impl Default for CraftOfferState {
    fn default() -> Self {
        Self {
            recipe_id: String::new(),
            display_name: String::new(),
            group: String::new(),
            output_item_id: String::new(),
            available: false,
            reason: String::new(),
            severity: String::new(),
            shortfalls: Vec::new(),
            output_grade: String::new(),
            on_bench: false,
            recipe_label: String::new(),
            makes: String::new(),
            lasts: String::new(),
            suggested: false,
            owned_at_tier: OWNED_AT_TIER_UNATTRIBUTED,
            queueable: false,
            output_material_id: String::new(),
        }
    }
}

/// **One batch of one item a band owns**, plus a `count: 0` row for every config item it owns none
/// of — so the ledger always has a row and an item can never simply go missing from it.
///
/// # The life meter is a fuel gauge, not a performance meter
///
/// A spear at 34% is exactly as deadly as one at 100%, so [`Self::life`] reads in the item's **own
/// use quanta** and never in percent — a single percentage bar would draw a taper this model does
/// not have. The quantum's noun is resolved sim-side off `wear.per`; **the client must not map
/// quanta to English**.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct EquipmentBatchState {
    pub item_id: String,
    /// The `EquipmentTier` these units were made at; `""` when the band owns none.
    pub tier_id: String,
    /// The craft grade; `""` for a start-stocked unit — a shipped kit has a tier but was never on
    /// anyone's bench.
    pub grade: String,
    /// Whole units in this batch. **`0` = the band owns none of this item at all.**
    pub count: u32,
    /// Condition left on the unit **in hand**, `0..100`. `0` when [`Self::count`] is `0`.
    pub remaining: f32,
    /// Uses of this item's own quantum this batch still has in it.
    pub quanta_left: f32,
    /// The plural noun [`Self::quanta_left`] is counted in — `kills`, `raids`, `biomass hauled`, …
    pub quantum_noun: String,
    /// The row's wording, resolved: `Untouched` | `48 raids left` | `~1 raid left` | `Worn out` |
    /// `Never made`. **`Worn out` and `Never made` are different states** and this is where they are
    /// told apart — both read `count 0`, because a batch that runs out of units is removed.
    pub life: String,
    /// `healthy` | `warn` | `danger`.
    pub life_severity: String,
}

/// Presentation view of a band's resolved settlement stage (mirror of the `SettlementStageView`
/// FlatBuffers sub-table). All three fields are opaque strings the sim never interprets: `id` is a
/// stable stage key, `label` a tooltip name, `icon` a presentation token (emoji now, asset key
/// later). Adding a stage is a pure `settlement_stage_config.json` edit — no code change here.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct SettlementStageViewState {
    #[serde(default)]
    pub id: String,
    #[serde(default)]
    pub label: String,
    #[serde(default)]
    pub icon: String,
}

fn default_harvest_task_kind() -> String {
    "harvest".to_string()
}

/// Fixed-point 100% output (`Scalar::SCALE` = 1e6) — the neutral productivity multiplier a snapshot
/// without a `output_multiplier` field (pre-wellbeing) decodes to.
fn default_output_multiplier() -> i64 {
    1_000_000
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct HarvestTaskState {
    #[serde(default = "default_harvest_task_kind")]
    pub kind: String,
    pub module: String,
    pub band_label: String,
    pub target_tile: u64,
    pub target_x: u32,
    pub target_y: u32,
    pub travel_remaining: u32,
    pub travel_total: u32,
    pub gather_remaining: u32,
    pub gather_total: u32,
    pub provisions_reward: i64,
    pub trade_goods_reward: i64,
    pub started_tick: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct ScoutTaskState {
    pub band_label: String,
    pub target_tile: u64,
    pub target_x: u32,
    pub target_y: u32,
    pub travel_remaining: u32,
    pub travel_total: u32,
    pub reveal_radius: u32,
    pub reveal_duration: u64,
    pub morale_gain: f32,
    pub started_tick: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct AccessibleStockpileEntryState {
    pub item: String,
    pub quantity: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct AccessibleStockpileState {
    pub radius: u32,
    #[serde(default)]
    pub entries: Vec<AccessibleStockpileEntryState>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct GenerationState {
    pub id: u16,
    pub name: String,
    pub bias_knowledge: i64,
    pub bias_trust: i64,
    pub bias_equity: i64,
    pub bias_agency: i64,
}

/// **One band's outfitting window** — [`PopulationCohortState::loadout_window`].
///
/// Every band gets one: the spawned band's opens at world build, and a band that splits hands its
/// splinter a window of its own. A window stays open until the turn is finalized, so a pick is
/// revised as often as the player likes; committing a loadout never closes one.
///
/// # The two supplies are mutually exclusive, and [`Self::parent_band_id`] says which
///
/// - **`0` — a GRANT window.** The picks *mint* gear, capped by [`Self::carry_capacity`]. This is
///   the spawned band's window, and a splinter's when it split off a band whose own grant was still
///   unspent — that splinter's slice was deducted from the parent's, so no load unit is minted twice
///   or lost.
/// - **non-zero — a TAKE on that band.** The picks *move* gear and material out of the parent's
///   ledger, capped by [`Self::parent_item_supply`] / [`Self::parent_material_supply`] **and** by
///   [`Self::carry_capacity`].
///
/// **One carry rule on both arms**: an order's load is `item_carry_weight × Σ expanded items +
/// Σ (units × the material's `MaterialDefState::carry_weight`)` (the weights ride
/// [`super::OpeningLoadoutState`]), and it must not exceed [`Self::carry_capacity`].
///
/// **A kit row cannot be capped on its own.** The roster maps kits to items almost one-to-one, but
/// `sled` is used by both `big_game` and `trapping`, so what the sim validates is the **expanded
/// item list**, whole — a client drawing a take's cap has to expand the same way.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct BandLoadoutWindowState {
    /// False once this band's window has shut. It shuts on the turn advance and on nothing else.
    pub open: bool,
    /// **The accepted allocation** — the kit rows this band's last accepted `set_starting_loadout`
    /// named. Empty only for a window nobody has ordered against yet; **a fresh splinter's is not
    /// empty**, because the default take a split hands over is denominated in kits and published
    /// here, so re-sending these rows untouched is an exact no-op. An empty tail is a real order —
    /// *take nothing* — which on a splinter would hand the whole dowry back.
    #[serde(default)]
    pub kits: Vec<OpeningKitDefaultState>,
    /// The material half of the accepted allocation, the twin of [`Self::kits`].
    #[serde(default)]
    pub materials: Vec<OpeningMaterialDefaultState>,
    /// The band this take is drawn from, `0` for a grant window. See the type doc.
    #[serde(default)]
    pub parent_band_id: u64,
    /// **A take's cap, per item**: what the parent still holds *plus* what this take already moved.
    /// The standing take is priced as available on purpose — otherwise raising a take from 3 to 5
    /// would be refused for the 3 already here. Empty for a grant window.
    #[serde(default)]
    pub parent_item_supply: Vec<BandLoadoutSupplyRowState>,
    /// The material twin of [`Self::parent_item_supply`], in whole units.
    #[serde(default)]
    pub parent_material_supply: Vec<BandLoadoutSupplyRowState>,
    /// **The band's whole carry**, goods and food together, in food-unit load. The goods allowance
    /// an order is checked against is `carry_capacity − food_carried` when [`Self::food_fixed`], and
    /// `carry_capacity` otherwise. Appended last.
    #[serde(default)]
    pub carry_capacity: f32,
    /// **The band's food share**, in load. On a splinter, the most food it may take — goods load
    /// first and food fills `min(food_share, carry_capacity − goods load)`. On a fixed larder, the
    /// larder's mass. Appended last.
    #[serde(default)]
    pub food_share: f32,
    /// The food load the band holds now, as the server resolved it. Appended last.
    #[serde(default)]
    pub food_carried: f32,
    /// **Whether the band's food is FIXED** — its larder counts against the carry and does not yield
    /// to goods (the opening band, a granting parent). `false` on a splinter. Appended last.
    #[serde(default)]
    pub food_fixed: bool,
    /// **The outfit this band's work wants**, in kits: what the sim's staffing passes would arm
    /// against an unlimited shelf. It does not move as the player picks an outfit. High to Low
    /// priority, then nearest wanting row first, then kit id. Appended last.
    #[serde(default)]
    pub work_kit_wants: Vec<WorkKitWantState>,
    /// **The PARENT band's own work wants**, in kits, on a take window (`parent_band_id != 0`): what
    /// the band the take is drawn from needs for its own work, so a client can draw it beside how many
    /// kits the parent keeps after the take. Empty on a grant window. Appended last.
    #[serde(default)]
    pub parent_work_kit_wants: Vec<WorkKitWantState>,
    /// **The goods allowance the server refuses an order above** (`OverCarry`), in food-unit load:
    /// a turn-one band's opening allowance, or a take's whole carry. The one figure a client draws
    /// its goods room and gates a `+` on. Appended last.
    #[serde(default)]
    pub goods_allowance: f32,
}

/// One row of [`BandLoadoutWindowState::work_kit_wants`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct WorkKitWantState {
    /// The `equipment.json` kit id the outfit picker orders in.
    pub kit: String,
    /// Whole kits the rows using it would arm.
    pub count: u32,
    /// The highest rank among the rows wanting it.
    pub priority: SourcePriorityState,
}

/// One cap row of [`BandLoadoutWindowState`]: how many units of `id` this take may claim.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
pub struct BandLoadoutSupplyRowState {
    pub id: String,
    pub units: u32,
}
