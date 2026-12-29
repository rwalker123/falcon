//! **The deposit, the source, and the take** — the producer `wood` and `stone` never had
//! (`docs/plan_extraction.md`, issue #583).
//!
//! Every work site in the game before this one is a **food** site: a species declares a material on
//! its yield edge and you get `B × per_biomass` of it out of the biomass you took *to eat*. Neither
//! of these two materials can be produced that way — timber in proportion to how many acorns you ate
//! is not how a wood works, and a cliff pays no food at all, so the fraction has no `B` to multiply.
//! So they are one problem, not two: **go to a place, spend work, get a material, get no food.**
//!
//! # The one idea
//!
//! > **A deposit is a stock with a capacity and a regrowth rate, and rock's rate is zero.**
//!
//! There is no `is_finite` flag, no finite-deposit branch and no special case: with
//! `regrowth_rate: 0.0` [`deposit_regrowth`] returns nothing, so *a quarry only ever goes down* is
//! arithmetic. And the forestry rungs' [`RungExtractionPayoff::regrowth_multiplier`] multiplies
//! **the deposit's own** rate, so `0 × anything` is still `0` — one payoff block serves both
//! branches and nothing in this module asks which one a rung is on.
//!
//! # What is state and what is not
//!
//! | | where it lives |
//! |---|---|
//! | **capacity** | a pure function of the tile ([`tile_deposit_capacity`]) — `extraction.json`, never saved |
//! | **regrowth rate** | the same, per terrain ([`tile_deposit_regrowth`]) |
//! | **characteristics** | the same, per terrain ([`tile_deposit_characteristics`]) |
//! | **the stock** | [`DepositSource::stock`] — the **only** saved thing, and it starts at capacity |
//! | **the ladder position** | [`DepositSource`] too, like a patch's |
//!
//! A source is therefore **created lazily, the first time a band puts a crew on it**
//! ([`DepositRegistry::open`]): a deposit nobody has ever worked stands at exactly its capacity, and
//! recording that for every tile on the map twice over would be storing a derivation.
//!
//! # The turn: regrow, then take
//!
//! ```text
//! Logistics  (once per working, `advance_deposits`)
//!   stock    += regrowth(stock, capacity, regrowth_rate(terrain) × regrowth_multiplier(position))
//! Population (once per band row on it)
//!   rung      = (1 − recovery_fraction(position)) × capacity
//!   floor     = if regrowth_rate(terrain) > 0 { max(rung, escapement × capacity) } else { rung }
//!   reachable = max(0, stock − floor)
//!   take      = min(workers × yield_per_worker_turn(position), reachable)
//!   stock    -= take
//! ```
//!
//! **The rung's floor and the crew's are ONE floor, taken as a MAXIMUM** ([`deposit_effective_floor`],
//! issue #650). Both are *an amount left standing* — the first is what this rung's reach cannot get
//! at, the second is what the player told the crew to leave — so you stop at whichever is higher.
//! Summing them, or clamping twice, would double-count on every rung.
//!
//! **…and the crew's half participates ONLY WHERE THE DEPOSIT RENEWS.** An escapement floor exists
//! to protect *regrowth*; on a body at [`NEVER_RENEWS`] the stock it holds back is never taken at
//! all, so it is not a conservation choice and does not bind. Without the condition the omitted-token
//! default of `0.5` bound **above** `extraction:quarry`'s own 0.15 floor and a quarry crew stopped at
//! half the rock body the readouts promised it.
//!
//! **The growth term runs once per working and the take once per row**, which is the plant web's
//! split and is load-bearing rather than tidy: renewal inside the take ran `K` times on a working
//! `K` bands shared and never at all on one nobody held — see [`take_from_deposit`].
//!
//! **Over-cutting is POSSIBLE and that is the point** — the take is not clamped to the sustainable
//! rate, because the whole of the renewable half is that you can ruin a wood. The warning is a
//! readout, not a guard.
//!
//! **These sources pay NO food and NO fodder.** Not a zero-valued food term; no food term at all. A
//! woodcutter is a mouth that is not gathering, and *that* is what wood costs.

use std::collections::BTreeMap;

use bevy::prelude::{Res, ResMut, Resource};
use glam::UVec2;
use serde::{Deserialize, Serialize};

use crate::{
    components::Tile,
    extraction_config::{ExtractionConfig, NEVER_RENEWS, NO_DEPOSIT},
    intensification::{
        build_fraction, interpolate, neglect_grace_remaining, rung_span, rung_work_done, BuildGate,
        BuildTurns, LadderConfig, RungDef, RungExtractionPayoff, RungId, RungStanding, SourceKind,
        NEGLECT_NONE, NO_CREW_ON_THIS_ACTIVITY, NO_UPKEEP_DEMAND, PER_WORKER_OUTPUT,
        RUNG_COST_UNSCALED, RUNG_UNSTARTED,
    },
    ladder_ids::BranchId,
};

/// **WOODCRAFT** — what gathering deadfall teaches, and the gate on `fell`. Discovery ids 2011 (the
/// retired `trailcraft`) and everything below are spoken for; the two extraction branches take the
/// next three (`.claude/rules/core_sim/intensification.md`).
pub const WOODCRAFT_DISCOVERY_ID: u32 = 2014;
/// **CONSERVATIONISM** — what *felling* teaches, and the gate on `coppice`. It is the forestry
/// branch's own knowledge (`docs/plan_extraction.md` §3): **the skill of taking from a wood without
/// ruining it**, learned by being in a position to ruin one.
pub const CONSERVATIONISM_DISCOVERY_ID: u32 = 2015;
/// **QUARRYING** — what picking loose stone teaches, and the gate on `quarry`. **The minerals arc's
/// `mine` will sit above it on this same branch**, which is the whole reason stone and metal share a
/// ladder: quarrying and mining are one skill and only the material in the deposit differs.
pub const QUARRYING_DISCOVERY_ID: u32 = 2016;

/// **A DEPOSIT THAT HAS BEEN TAKEN TO NOTHING** — the stock's floor, and what a wood cut clean sits
/// at until [`deposit_regrowth`] seeds it back.
pub const DEPOSIT_EMPTY: f32 = 0.0;

/// **NOBODY IS WORKING THIS DEPOSIT** — a crew of no hands, which takes nothing and teaches nothing.
pub const NO_CREW_ON_THE_DEPOSIT: u32 = 0;

/// **NO HANDS ARE CUTTING** — [`NO_CREW_ON_THE_DEPOSIT`] on the rate side, where the take crew is a
/// fractional hand count (`docs/plan_site_crews.md` §2.1): a working's crew keeps it first and cuts
/// with what is left.
pub const NO_HANDS_ON_THE_DEPOSIT: f32 = 0.0;

// **RETIRED: `cutting_share` / `CrewLift::of_the_cutters`** — a whole crew's lift scaled back by
// `take_hands ÷ crew`, because the kit used to be spread over the keepers too. A take kit is carried
// by the take hands now (`docs/plan_site_crews.md` §2.3): every coverage is struck over the cutters,
// so their tools and their carry are already theirs and there is nothing to scale.

/// **NOBODY CUT THIS WORKING THIS TURN** — the reset value of [`DepositSource::last_take`], and the
/// reading that makes the runway *"there is no rate to project"* rather than a division by zero.
pub const NO_TAKE_THIS_TURN: f32 = 0.0;

/// **NO CREW NAMED A FLOOR ON THIS WORKING THIS TURN** — the reset value of
/// [`DepositSource::last_floor`], and its `opening` state. Named rather than written as a bare
/// `None` at three sites so the pair with [`NO_TAKE_THIS_TURN`] is visible: the two clear together,
/// because each is a statement about the turn just resolved.
pub const NOBODY_ASKED_FOR_A_FLOOR: Option<f32> = None;

/// **A CREW CARRYING NOTHING THAT LIFTS THIS TAKE** — the neutral of
/// [`crate::equipment_config::EquipmentStat::DepositTake`], and the `gear_take` a bare crew, a test
/// fixture or a probe with no band behind it passes to [`deposit_take`]. Additive, so its neutral is
/// `0`: a crew with no axe cuts at the rung's own bare rate and nothing more.
pub const NO_DEPOSIT_GEAR: f32 = 0.0;

/// **A CREW WITH NO CARRY TO CAP IT** — [`CrewLift::carry`]'s reading for a take that is priced on
/// its cut alone: a pure take-math fixture, where no band and no kit stand behind the crew. Every
/// band-backed take states a real carry ([`DepositCarry`]).
pub const NO_CARRY_CAP: f32 = f32::INFINITY;

/// ⛔ **WHAT A CREW BRINGS TO A CUT BESIDES ITS BARE HANDS** — the two band-side terms of the take,
/// struck by the caller off the crew's own kit coverage (the kit is the band's, not the deposit's):
///
/// - **`tools`** — the summed `deposit_take` its equipped workers add
///   ([`crate::equipment_config::EquipmentConfig::deposit_gear`]), on the rungs each tool names;
/// - **`carry`** — the most the crew can carry off, in the material's own units: its
///   coverage-weighted haul carry × head count ÷ the material's `weight` ([`DepositCarry`]). It is
///   the hunt's own carry bound, read in material units — a sledded crew hauls more than a bare one,
///   and a heavy material caps a crew sooner than a light one.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CrewLift {
    pub tools: f32,
    pub carry: f32,
}

impl CrewLift {
    /// **Tools and no carry cap** — the take priced on its cut alone. See [`NO_CARRY_CAP`].
    pub fn tools_only(tools: f32) -> Self {
        Self {
            tools,
            carry: NO_CARRY_CAP,
        }
    }
}

/// **THE TERMS THAT TURN A CREW'S KIT COVERAGE INTO A CARRY IN MATERIAL UNITS** — the faction's
/// carrier table (the porter a bare worker is, the sled a held sled makes) and the material's
/// `weight` (biomass-equivalent mass per unit).
///
/// **The carry is the hunt's own**: the same [`crate::carry::worker_lift`] resolution, weighted over
/// the same coverage a hunt row's carry is, divided by one number on the material. Nothing here
/// knows wood from stone.
#[derive(Debug, Clone)]
pub struct DepositCarry {
    pub carry: crate::carry::CarryConfig,
    pub weight: f32,
}

impl DepositCarry {
    /// The carry terms for `material`, or `None` for a material the table does not carry.
    pub fn of(
        carry: &crate::carry::CarryConfig,
        materials: &crate::materials_config::MaterialsConfig,
        material: &str,
    ) -> Option<Self> {
        Some(Self {
            carry: carry.clone(),
            weight: materials.material(material)?.weight,
        })
    }

    /// **The crew's carry in material units** from its per-worker haul (biomass) and head count —
    /// the form the turn uses, which already holds the coverage-weighted haul its hunt arm reads.
    pub fn crew_carry(&self, haul_per_worker: f32, workers: f32) -> f32 {
        haul_per_worker * workers / self.weight
    }

    /// **The whole lift off a crew's coverage** — its tools' `deposit_take` and its carry,
    /// through the same resolutions the turn reads, for the surfaces that price a prospective crew.
    pub fn lift(
        &self,
        equipment: &crate::equipment_config::EquipmentConfig,
        coverage: &crate::equipment_config::KitCoverage,
        wear: &crate::components::BandEquipment,
        tools: f32,
    ) -> CrewLift {
        let haul = coverage.weighted_rate(|kit| {
            equipment.hunt_per_worker_biomass_capacity(&self.carry, kit, wear)
        });
        CrewLift {
            tools,
            carry: self.crew_carry(haul, coverage.workers()),
        }
    }
}

/// **WHAT A DEPOSIT'S RUNGS COST THIS SOURCE** — the ladder's own price, unscaled.
///
/// It is stated rather than left implicit because [`RungStanding::at`] takes a per-source price list
/// and both food webs supply a real one (a species' `taming_cost_multiplier`, a patch's
/// `field_cost_multiplier`). **A deposit has no such multiplier and deliberately gets none**: the
/// thing that varies between two woods is the *capacity*, which is already the terrain's, and a
/// second per-source price would be a second way for the same ground to be dearer.
const DEPOSIT_RUNG_PRICE: f32 = RUNG_COST_UNSCALED;

/// **A LIVE WORKING ON A DEPOSIT** — the source a band's `extract` row names, and the twin of
/// `ForagePatch` / `Herd` on the two deposit branches.
///
/// It carries **the stock and the ladder position, and nothing else that could be derived**: the
/// capacity, the rate and the material's characteristics are all read fresh off the tile every turn
/// through this module's three seams, so retuning `extraction.json` reaches every working already on
/// the map and a saved source cannot carry stale terrain figures.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DepositSource {
    /// The tile this working stands on — half of its registry key.
    pub tile: UVec2,
    /// The `extraction.json` deposit being worked — the other half. **One tile can hold two**, and
    /// working the timber is not working the rock.
    pub material: String,
    /// **The standing stock**, drawn down by [`take_from_deposit`] and put back by
    /// [`deposit_regrowth`]. The only saved thing about a deposit, and it opens at the tile's
    /// capacity.
    pub stock: f32,
    /// **HOW FAR UP ITS BRANCH THIS WORKING HAS BEEN RAISED, in cumulative work units** — the
    /// deposit branches' one meter (`docs/plan_standing_upkeep.md` §2.8), exactly as a patch's.
    ///
    /// ⛔ **PRIVATE, for [`crate::forage::ForagePatch`]'s reason**: [`Self::standing`] is derived
    /// from it and is what every rate seam reads, so a public field would let a caller move one
    /// without the other. [`Self::set_ladder_position`] is the only way to move it and it writes
    /// both.
    ladder_position: f32,
    /// **WHERE THIS WORKING STANDS — DERIVED, AND RE-STAMPED ON EVERY WRITE TO
    /// [`Self::ladder_position`]**. Stored rather than resolved on demand because the readers hold
    /// no ladder.
    standing: RungStanding,
    /// **THIS TURN'S BILL, STAMPED ONCE** — what holding this working was judged to cost, struck by
    /// [`advance_deposits`] at the post-decay position and read by everything downstream.
    ///
    /// ⛔ **STAMPED, NOT RE-DERIVED, for `ForagePatch::upkeep_demanded`'s reason**: the demand
    /// interpolates on the position and the build arm moves the position inside the same turn, so a
    /// bill struck on one side of the accrual and a payment on the other are two readings of two
    /// different workings — and `demand − supplied == shortfall` goes false. `None` is *"nobody has
    /// judged it this turn"*, which is a working opened part-way through a Population stage and is
    /// forgiven exactly as an unbilled road is.
    #[serde(default)]
    pub upkeep_demanded: Option<f32>,
    /// **WHAT THIS TURN'S KEEPERS PUT ON IT**, in work units. Accumulates (`+=`) across the bands
    /// working the source — §2.5's rule, kept even though a working has one row per band — and is
    /// cleared once per turn by [`advance_deposits`].
    #[serde(default)]
    pub upkeep_supplied: f32,
    /// **THE CREW HANDS SPENT KEEPING THIS SOURCE THIS TURN** — fractional, summed across the bands
    /// whose crews keep it (`docs/plan_site_crews.md` §2.1): each crew keeps its share first and
    /// collects with the rest, so this is what the row's `keeps N of M` reads and what the take was
    /// struck less. Published as `upkeepHands`. Accumulates beside [`Self::upkeep_supplied`] and is
    /// cleared on its cycle.
    pub upkeep_hands: f32,
    /// **WHICH KEEPING TOOLS THE CREWS KEEPING THIS SOURCE WERE SHORT OF, BY NAME** — one
    /// [`crate::components::KeepingToolLine`] per `(faction, tool)` claimed, summed over that
    /// people's crews. Published as `upkeepToe`, a viewer's own lines only, and the row's
    /// `upkeepToolsShort` is read off them; cleared on `upkeep_supplied`'s cycle.
    pub upkeep_toe: Vec<crate::components::KeepingToolLine>,
    /// **CONSECUTIVE TURNS THE KEEPING WENT UNMET.** Reset outright by any turn it was met, so it is
    /// a run rather than a lifetime budget. The bleed applies only while it **exceeds** the at-risk
    /// rung's `upkeep.grace_turns` — a crew re-tasked for a season does not cost the working.
    #[serde(default)]
    pub neglect_turns: u16,
    /// **THE HIGHEST RUNG ACHIEVED SINCE THE POSITION LAST STOOD AT ITS BASE** — raised the turn a
    /// rung completes, lowered when that rung is lost. A loss is announced only for a rung at or
    /// below it: a part-built meter rotting to empty was never had, so it is not "lost"
    /// (`intensification::settle_achieved_losses`). `None` = nothing above the branch's root.
    pub peak_rung: Option<crate::intensification::RungId>,
    /// **WHAT EVERY CREW TOOK OUT OF THIS WORKING THIS TURN**, in the material's own units.
    ///
    /// Accumulates (`+=`) across the bands cutting it — [`Self::upkeep_supplied`]'s rule, and for
    /// its reason: a shared working is drawn down **sequentially**, so the row-by-row takes are the
    /// only place the total exists — and is cleared once per turn by [`advance_deposits`].
    ///
    /// ⛔ **IT IS THE RATE THE RUNWAY IS PROJECTED FORWARD ON, NEVER A TRAILING AVERAGE.** The
    /// arrivals rule: `turns_remaining` is *this turn's* take carried forward, so it moves the turn
    /// the crew does. A working nobody cut reads [`NO_TAKE_THIS_TURN`], which is the honest *"there
    /// is no rate to project"* rather than a zero the projection would divide by.
    #[serde(default)]
    pub last_take: f32,
    /// **THE DEEPEST ESCAPEMENT FLOOR ANY CREW WORKED THIS WORKING TO**, as a fraction of capacity —
    /// [`Self::last_take`]'s twin, cleared once per turn by [`advance_deposits`] beside it.
    ///
    /// ⛔ **THE MINIMUM ACROSS THE BANDS CUTTING IT, WHERE THE TAKE IS THE SUM.** A floor is not an
    /// amount to add up: two bands on one wood each stop at their own, so the stock comes to rest at
    /// the **lowest** of them and that is the one every published reading is about. Summing floors
    /// would be meaningless and taking the last writer's would make the row depend on band order.
    ///
    /// `None` is *"nobody cut this working this turn"* — [`NO_TAKE_THIS_TURN`]'s reading one field
    /// over — and [`Self::escapement_floor`] answers it as [`crate::components::STRIP_IT_BARE`],
    /// which is the **identity** of the `max` in [`deposit_effective_floor`]: an unworked deposit
    /// therefore publishes exactly the rung's own reach, as it did before this field existed.
    ///
    /// ⛔ **WHAT DECIDES THAT IS THE CREW, NOT THE TAKE** ([`take_from_deposit`]). A working raised
    /// above its free floor keeps its row through an unstaffing, so the take seam runs every turn on
    /// a **held but idle** working and stamping there would publish a floor no crew ever made. A
    /// crew told to leave the whole stand, on the other hand, takes nothing and *is* working the
    /// deposit at its own floor, and stamps.
    #[serde(default)]
    pub last_floor: Option<f32>,
    /// **WHY THE POOL IS STUCK ON THIS WORKING** — [`BuildGate::Open`] when it is not stuck, which
    /// is also what a working nobody has queued reads. `routes::Road::build_blocked_reason`'s twin,
    /// stamped by the labour pass's `Extract` arm where the quote is struck and **cleared at the top
    /// of every turn** by [`advance_deposits`], so a cause is a statement about *this* turn.
    #[serde(default)]
    pub build_blocked_reason: BuildGate,
    /// **HOW MANY TURNS UNTIL THIS WORKING REACHES WHERE ITS ENTRY IS SENDING IT** — the chained
    /// countdown, and the exact twin of `routes::Road::build_turns_remaining`.
    ///
    /// ⛔ **IT CAN ONLY BE STAMPED BY THE CHAIN PASS**, because it is a fact about the **queue**: an
    /// entry is dated as everything above it plus its own span, which no per-source seam can see. A
    /// working nobody has queued keeps `None` — the honest *no estimate*, never a `0` that would
    /// render as a finished build.
    #[serde(default)]
    pub build_turns_remaining: Option<BuildTurns>,
    /// **THE ESTIMATE-PASS STAMP FOR THIS WORKING'S BUILD**, or
    /// [`crate::intensification::NOT_IN_ANY_BUILD_QUEUE`] when no pass has dated it.
    ///
    /// **Scratch, not published**: its one reader is the countdown's *"has an estimate pass ever run
    /// for this entry"* test, which is what separates a build declared a second ago from one that is
    /// genuinely stalled — both sit at `0%`. Cleared every turn with the pair above, which is what
    /// makes *"declared and still cleared"* mean *"declared since the last pass"*.
    #[serde(default = "not_in_any_build_queue")]
    pub build_queue_position: i32,
    /// **THE RUNG IN FLIGHT, AS A PACE** — the in-flight leg of the entry that dated this working,
    /// stamped beside the countdown by the chain pass and cleared with it. What the keeping line's
    /// forecast walks the meter along ([`crate::intensification::keeping_forecast`]); a working
    /// carries no leg list, so this is the one leg the forecast needs.
    #[serde(default)]
    pub build_pace: Option<crate::intensification::BuildPace>,
}

/// The serde default of [`DepositSource::build_queue_position`] — *"no pass has placed this
/// working"*, which is a different fact from *"it is at the head"* that a derived `0` would give.
fn not_in_any_build_queue() -> i32 {
    crate::intensification::NOT_IN_ANY_BUILD_QUEUE
}

impl DepositSource {
    /// **A FRESH WORKING ON UNTOUCHED GROUND** — full stock, standing on its branch's free floor.
    ///
    /// `root` is the standing at the root of the deposit's ladder
    /// ([`RungStanding::unstarted_on`] of [`crate::extraction_config::DepositDef::branch`]),
    /// because the free floor differs by ladder and only the config knows which one this material is
    /// worked by.
    pub fn opening(tile: UVec2, material: &str, capacity: f32, root: RungStanding) -> Self {
        Self {
            tile,
            material: material.to_string(),
            stock: capacity.max(DEPOSIT_EMPTY),
            ladder_position: RUNG_UNSTARTED,
            standing: root,
            upkeep_demanded: None,
            upkeep_supplied: NO_UPKEEP_DEMAND,
            upkeep_hands: NO_HANDS_ON_THE_DEPOSIT,
            upkeep_toe: Vec::new(),
            neglect_turns: NEGLECT_NONE,
            peak_rung: None,
            last_take: NO_TAKE_THIS_TURN,
            last_floor: NOBODY_ASKED_FOR_A_FLOOR,
            build_blocked_reason: BuildGate::Open,
            build_turns_remaining: None,
            build_queue_position: crate::intensification::NOT_IN_ANY_BUILD_QUEUE,
            build_pace: None,
        }
    }

    /// The work banked into this working, in cumulative units.
    pub fn ladder_position(&self) -> f32 {
        self.ladder_position
    }

    /// **THE ESCAPEMENT FLOOR EVERY PUBLISHED READING OF THIS WORKING IS TAKEN AT** — what this
    /// turn's crews left standing ([`DepositSource::last_floor`]), or
    /// [`crate::components::STRIP_IT_BARE`] where nobody cut it.
    ///
    /// The fallback is the **identity** of [`deposit_effective_floor`]'s `max`, not a policy: a
    /// working no band is on is described exactly by its rung's own reach, which is what its row
    /// said before a player floor existed.
    ///
    /// **On a working at [`NEVER_RENEWS`] this is stored, published and inert** — a floor guards
    /// regrowth, and a rock body has none for it to guard, so [`deposit_effective_floor`] drops it
    /// there. The reading stays honest about what the crews asked for; it simply changes nothing.
    pub fn escapement_floor(&self) -> f32 {
        self.last_floor.unwrap_or(crate::components::STRIP_IT_BARE)
    }

    /// **RECORD THE FLOOR THIS TURN'S CREW WORKED TO**, keeping the deepest — see
    /// [`DepositSource::last_floor`] for why the aggregate is a minimum where the take's is a sum.
    pub(crate) fn note_escapement_floor(&mut self, escapement: f32) {
        self.last_floor = Some(match self.last_floor {
            Some(deepest) => deepest.min(escapement),
            None => escapement,
        });
    }

    /// **WHERE IT STANDS** — the one verdict every per-rung quantity is read off.
    pub fn standing(&self) -> &RungStanding {
        &self.standing
    }

    /// **THE RUNG THIS WORKING HOLDS IN FULL** — what a lesson is read off and what a readout names.
    pub fn rung(&self) -> RungId {
        self.standing.held
    }

    /// **THE ONE WRITER OF THE POSITION**, which re-stamps the standing with it.
    pub fn set_ladder_position(
        &mut self,
        position: f32,
        ladder: &LadderConfig,
        branch: impl Into<BranchId>,
    ) {
        let was = self.standing.held;
        let branch = branch.into();
        self.ladder_position =
            crate::intensification::snap_to_rung_boundary(ladder, branch, position, |rung| {
                rung.build
                    .as_ref()
                    .map(|build| build.work_cost * DEPOSIT_RUNG_PRICE)
            });
        self.standing = deposit_standing(self.ladder_position, ladder, branch);
        // **A FINISHED RUNG STARTS WITH ITS FULL GRACE** ([`crate::intensification::rung_rose`]).
        if crate::intensification::rung_rose(ladder, was, self.standing.held) {
            self.neglect_turns = crate::intensification::NEGLECT_NONE;
            crate::intensification::raise_peak(ladder, &mut self.peak_rung, self.standing.held);
        }
    }
}

impl DepositSource {
    /// **WHAT A REAL COMPLETION OF `rung` LEAVES ON THIS WORKING**: the position seated at the rung's
    /// top on the deposit branches' flat price through the one mutator (grace reset, peak raised). A
    /// working has no owner and no crop, so that is the whole of it.
    pub fn complete_rung_as_built(&mut self, rung: RungId, ladder: &LadderConfig) {
        let (base, width) = deposit_rung_span(rung, ladder);
        self.set_ladder_position(base + width, ladder, rung.branch);
    }
}

/// **WHERE A POSITION PUTS A WORKING ON ITS BRANCH** — [`RungStanding::at`] at the deposit branches'
/// flat price ([`DEPOSIT_RUNG_PRICE`]).
pub fn deposit_standing(
    position: f32,
    ladder: &LadderConfig,
    branch: impl Into<BranchId>,
) -> RungStanding {
    RungStanding::at(ladder, branch.into(), position, |rung| {
        rung.build
            .as_ref()
            .map(|build| build.work_cost * DEPOSIT_RUNG_PRICE)
    })
}

/// **THE BASE AND WIDTH OF ONE DEPOSIT RUNG**, in cumulative work units — [`deposit_standing`]'s
/// twin, for a caller that needs to know where a rung's leg starts.
pub fn deposit_rung_span(rung: RungId, ladder: &LadderConfig) -> (f32, f32) {
    rung_span(ladder, ladder.rung(rung), &|def: &RungDef| {
        def.build
            .as_ref()
            .map(|build| build.work_cost * DEPOSIT_RUNG_PRICE)
    })
}

/// **EVERY RUNG THE DEPOSIT BRANCHES DECLARE, GROUPED BY BRANCH AND CLIMBING WITHIN IT** — the
/// branches' catalog, read straight off the config records. `routes::route_rungs_in_climb_order` is
/// the precedent, one branch wider.
///
/// ⛔ **IT WALKS `ladder.rungs` AND NOT a coded rung list, DELIBERATELY.** The key enum names the
/// rungs a *system* reasons about; this answers *what does the config hold*, so a rung added to
/// `intensification_ladder.json` is in the catalog — and therefore on the wire and in the client's
/// ladder — with no code edit. That is not hypothetical here: the minerals arc's `mine` is already
/// reserved above `extraction:quarry` on this same branch.
///
/// Sorted by the record's own `order` within each branch, which the ladder validates as a dense
/// climb from `1`; the branches themselves come in the config's own order
/// ([`LadderConfig::branches_of`]) — wood first, then stone, because that is the order the file lists them.
pub fn deposit_rungs_in_climb_order(ladder: &LadderConfig) -> Vec<&RungDef> {
    let mut rungs: Vec<&RungDef> = Vec::new();
    for branch in ladder.branches_of(SourceKind::Deposit) {
        rungs.append(&mut ladder.rungs_of(branch));
    }
    rungs
}

/// **WHAT THIS WORKING'S POSITION BUYS** — the rung payoff [`interpolate`]d over the standing, the
/// general rule (`docs/plan_standing_upkeep.md` §2.8). All three terms are **rates and shares**, so
/// all three blend; nothing here is a classifier whose cut points would have to step.
pub fn deposit_payoff(standing: &RungStanding, ladder: &LadderConfig) -> RungExtractionPayoff {
    let term = |pick: fn(&RungExtractionPayoff) -> f32| {
        interpolate(standing, |rung| {
            pick(
                ladder
                    .rung(rung.id)
                    .extraction_payoff
                    .as_ref()
                    .expect("validate requires an extraction_payoff on every deposit rung"),
            )
        })
    };
    RungExtractionPayoff {
        yield_per_worker_turn: term(|payoff| payoff.yield_per_worker_turn),
        recovery_fraction: term(|payoff| payoff.recovery_fraction),
        regrowth_multiplier: term(|payoff| payoff.regrowth_multiplier),
    }
}

/// **THE DEPOSIT-CAPACITY OF A TILE — the single source the opening path, the site rule and any
/// future wire path all read**, so what seeds a working and what a refusal is struck against can
/// never drift. `forage::tile_forage_capacity`'s exact discipline, one material over.
///
/// [`NO_DEPOSIT`] where the terrain carries no row, which is what makes *absence is the answer* a
/// reading: there is nothing here, so nothing can be opened here and the verb is refused here.
///
/// ⛔ **IT READS `tile.terrain`, NEVER `resource_terrain()`**, and so do its two siblings below. A
/// deposit is a thing on the ground of the hex, so a navigable river does **not** inherit the timber
/// of the valley it cut — which is exactly where `forage::tile_forage_capacity`'s underlay reading
/// *does* belong, because a fishery is a property of the water standing over that valley.
pub fn tile_deposit_capacity(config: &ExtractionConfig, material: &str, tile: &Tile) -> f32 {
    config
        .deposit(material)
        .and_then(|deposit| deposit.terrain(tile.terrain))
        .map(|ground| ground.capacity)
        .unwrap_or(NO_DEPOSIT)
}

/// **DOES THIS GROUND HOLD ANY DEPOSIT AT ALL** — the pre-filter the snapshot's tile sweep picks
/// the deposit-bearing ground out with, so the wire pass walks the tiles that can carry a row
/// rather than the whole map twice over.
///
/// It reads through [`tile_deposit_capacity`], so the set it selects and the rows
/// `snapshot::deposits::deposit_states` builds off that set cannot disagree about which ground
/// holds something: `false` here is exactly *"every material answered [`NO_DEPOSIT`]"*.
pub fn tile_holds_a_deposit(config: &ExtractionConfig, tile: &Tile) -> bool {
    config
        .deposits()
        .any(|(material, _)| tile_deposit_capacity(config, material, tile) > NO_DEPOSIT)
}

/// **THE GROUND'S OWN RENEWAL RATE** — [`NEVER_RENEWS`] on every rock body and on any terrain with
/// no deposit at all. The rung's `regrowth_multiplier` multiplies *this*, which is what makes
/// *stone's rate is zero* survive as arithmetic.
pub fn tile_deposit_regrowth(config: &ExtractionConfig, material: &str, tile: &Tile) -> f32 {
    config
        .deposit(material)
        .and_then(|deposit| deposit.terrain(tile.terrain))
        .map(|ground| ground.regrowth_rate)
        .unwrap_or(NEVER_RENEWS)
}

/// **WHAT THIS GROUND'S MATERIAL IS LIKE** — the vector that rides every unit into the band's store,
/// so a streambed pays knappable flint and a quarry pays building block out of one generic material.
/// Empty for a terrain with no deposit, which no arrival can reach.
pub fn tile_deposit_characteristics(
    config: &ExtractionConfig,
    material: &str,
    tile: &Tile,
) -> BTreeMap<String, f32> {
    config
        .deposit(material)
        .and_then(|deposit| deposit.terrain(tile.terrain))
        .map(|ground| ground.characteristics.clone())
        .unwrap_or_default()
}

/// **THE LADDER THIS MATERIAL IS WORKED BY** — `forestry` for wood, `extraction` for stone and every
/// metal after it. `None` for a material no deposit yields.
pub fn deposit_branch(config: &ExtractionConfig, material: &str) -> Option<BranchId> {
    config.deposit(material).map(|deposit| deposit.branch)
}

// **RETIRED BEFORE IT HAD A CALLER: `terrain_deposits`** — *"every material this terrain holds"*,
// in the config's own id order.
//
// It answers a **tile-card** question — *what does this ground offer a band that walks onto it* —
// and nothing about a deposit reaches the client yet (`docs/plan_extraction.md` §7). A `pub fn` with
// no caller is either a seam with a stated future reader or it is dead, and this one had no reader
// named. `ExtractionConfig::deposits()` plus `DepositDef::terrain` is the whole of it, so the
// readout slice re-adds it in four lines rather than inheriting a guess at its signature.

/// **WHAT THIS RUNG MAY NOT DRAW BELOW** — `(1 − recovery_fraction) × capacity`, the fauna escapement
/// floor upside down (`docs/plan_extraction.md` §4b).
///
/// ⛔ **IT CAN ONLY EVER MOVE DOWN, and that is the §6 floor trap's guard.** `capacity` is the
/// terrain's and no rung may raise it, so climbing the ladder strictly *lowers* this — where the trap
/// was a rung raising a herd's `K`, dragging `floor_fraction × K` up under a tame already standing on
/// it and making that build uncompletable at any crew size.
pub fn deposit_floor(capacity: f32, payoff: &RungExtractionPayoff) -> f32 {
    ((1.0 - payoff.recovery_fraction) * capacity).max(DEPOSIT_EMPTY)
}

/// **THE RUNG'S OWN FLOOR AS A FRACTION OF CAPACITY** — [`deposit_floor`] divided by the `capacity`
/// it is a fraction of, which is `1 − recovery_fraction` and needs no `capacity` to say so.
///
/// It exists because the **player's** floor ([`crate::components::LaborTarget::Extract::floor`]) is
/// stated in exactly these units, so the two are comparable numbers rather than two readings that
/// have to be converted before they can be composed. It is what the wire publishes for a client
/// drawing the escapement chart, whose whole x-axis is fractions of `K`.
pub fn deposit_floor_fraction(payoff: &RungExtractionPayoff) -> f32 {
    (1.0 - payoff.recovery_fraction).clamp(DEPOSIT_EMPTY, WHOLE_DEPOSIT_STANDING)
}

/// **A FLOOR OF THE WHOLE DEPOSIT** — [`deposit_floor_fraction`]'s ceiling, and what a rung that
/// recovers nothing leaves standing. Named because a bare `1.0` in a clamp reads as a normalisation
/// constant rather than as *"the crew may take none of it"*.
const WHOLE_DEPOSIT_STANDING: f32 = 1.0;

/// **THE ONE FLOOR A CREW ACTUALLY STOPS AT** — the greater of what the **rung** cannot reach and
/// what the **player** told the crew to leave standing (`docs/plan_harvest_floor.md` §1, issue #650).
///
/// ⛔ **THE TWO FLOORS COMPOSE AS A MAXIMUM — NEVER AS TWO CLAMPS, AND NEVER AS A SUM.** They are
/// the same kind of quantity: *an amount left standing*. [`deposit_floor`] is the remainder this
/// rung's reach cannot get at (gathering recovers `0.15`, so it strands 85% of a seam);
/// `escapement × capacity` is the remainder the player asked for. You leave whichever is greater, so
/// a player floor **below** the rung's changes nothing and one **above** it binds. Adding them would
/// double-count on every rung — a gathering crew told to leave half a seam would be refused 135% of
/// it — and clamping twice is the same arithmetic written out longer.
///
/// `escapement` is a fraction of `capacity` (`components::floor_is_valid`'s `0.0..=1.0`, enforced at
/// the command boundary), which is why it is multiplied by the capacity here rather than compared
/// against a stock.
///
/// ⛔ **THE PLAYER'S FLOOR PARTICIPATES ONLY WHERE THE DEPOSIT RENEWS, AND THAT IS WHAT AN
/// ESCAPEMENT FLOOR *IS*.** A floor protects **regrowth**: stock left standing on a renewing deposit
/// is next year's harvest, so leaving it is a conservation choice with a return. On a body at
/// [`NEVER_RENEWS`] the stock left standing is simply never taken — it protects a future that does
/// not exist — so the crew's floor is not a conservation choice at all and must not bind. The rung's
/// own unreachable remainder is the only floor a quarry has.
///
/// **The rate is the GROUND's, un-scaled by [`RungExtractionPayoff::regrowth_multiplier`]**, which
/// is [`deposit_runway`]'s own reading of *"is this working finite"*: a rung scales a rate, it does
/// not make the ground finite, so a wood whose current rung happens to multiply by nothing is still
/// a wood whose standing stock comes back.
///
/// ⛔ **THE CONDITION LIVES HERE AND NOWHERE ELSE.** It is deliberately not a refusal at the command
/// boundary and deliberately not the client declining to send a floor: the same
/// `assign_labor … extract … 0.5 3` can come from a script or a raw command line, and a grammar that
/// refused the token on one branch would make the two branches' commands differ in shape for a value
/// that simply has no effect. The row keeps carrying whatever was sent and
/// [`DepositSource::last_floor`] keeps stamping it — **stored, published, and inert on a finite
/// working** — because the sim knows the rate and the rule belongs with the fact.
///
/// ⛔ **AND IT STAYS EVEN THOUGH AN ABSENT TOKEN NOW RESOLVES TO ZERO THERE.**
/// `server::unnamed_deposit_floor` answers *silence* on finite ground with
/// [`crate::components::STRIP_IT_BARE`] so no reader is handed a `0.5` nobody chose, but an
/// **explicit** floor is still stored as sent on a rock body, so `escapement` reaching here can
/// still be nonzero on a working at [`NEVER_RENEWS`]. This fork is what makes it inert; deleting it
/// as redundant would re-open the take bug on the one path the command boundary cannot see.
pub fn deposit_effective_floor(
    capacity: f32,
    regrowth_rate: f32,
    payoff: &RungExtractionPayoff,
    escapement: f32,
) -> f32 {
    let rung_floor = deposit_floor(capacity, payoff);
    if regrowth_rate <= NEVER_RENEWS {
        return rung_floor;
    }
    rung_floor.max((escapement * capacity).max(DEPOSIT_EMPTY))
}

/// **THE FLOOR A WORKING'S LESSON IS PRICED AT** — the crew's own dial where the escapement
/// participates, and [`crate::intensification::PRACTICE_AT_THE_PLAIN_RATE`] where it does not
/// (issue #650).
///
/// `intensification::learn_multiplier` prices *what a crew left standing* against *what it learned*.
/// On a renewing deposit that is the same trade a Forage row makes, so the row's own `escapement`
/// paces the lesson and a crew told to leave more of a wood standing learns conservationism faster.
/// On a body at [`NEVER_RENEWS`] it is not a trade at all: [`deposit_effective_floor`] drops the
/// crew's half of the composed floor there, so the dial the row carries changed nothing about the
/// take, and paying a bonus for it would price a choice nobody made.
///
/// ⛔ **THE CONDITION IS [`deposit_effective_floor`]'S, VERBATIM.** *Which floor the take stopped at*
/// and *which floor the lesson is paced by* are the same question about the same dial, so the two
/// must fork on one reading of the ground's rate — un-scaled by
/// [`RungExtractionPayoff::regrowth_multiplier`], because a rung scales a rate and does not make the
/// ground finite.
///
/// ⛔ **AND IT IS NOT THE COMPOSED FLOOR.** Handing the lesson what the take actually stopped at
/// would pay the **rung's** own unreachable remainder as though it were restraint:
/// `extraction:gathering` recovers `0.15`, so its rung floor is `0.85` and every gathering crew on
/// renewing ground would collect a permanent `×1.7` regardless of its dial — on precisely the rung
/// that teaches `quarrying`. See [`crate::intensification::PRACTICE_AT_THE_PLAIN_RATE`].
///
/// ⛔ **BOTH EARN SITES MUST GO THROUGH IT.** The live credit in `systems::labor`'s `Extract` arm and
/// `systems::labor::source_is_still_teaching` in the shedding order answer *"what is this working
/// teaching"* one turn apart; a working that taught at one rate and reported at another would thin a
/// row it was still paying.
///
/// ⛔ **AND IT STAYS EVEN THOUGH AN ABSENT TOKEN NOW RESOLVES TO ZERO THERE**, for
/// [`deposit_effective_floor`]'s reason one account over: `server::unnamed_deposit_floor` closes the
/// *silence* case, not the explicit one, so a rock body's row can still arrive here carrying a real
/// escapement and the lesson would price restraint that changed nothing.
pub fn deposit_lesson_floor(regrowth_rate: f32, escapement: f32) -> f32 {
    if regrowth_rate <= NEVER_RENEWS {
        return crate::intensification::PRACTICE_AT_THE_PLAIN_RATE;
    }
    escapement
}

/// **WHAT IS LEFT ABOVE THE FLOOR FOR THIS CREW TO TAKE** — the deposit's twin of
/// `forage::patch_take_room`, and what the take is capped by.
///
/// ⛔ **IT IS THE SINGLE PLACE THE TWO FLOORS ARE COMPOSED** ([`deposit_effective_floor`]), so the
/// take, the runway, the row's `reachable` and the lesson's work predicate all move together. A
/// consumer that subtracted a floor of its own would be a second answer to one question — including
/// the *"only where it renews"* condition [`deposit_effective_floor`] puts on the crew's half.
pub fn deposit_reachable(
    stock: f32,
    capacity: f32,
    regrowth_rate: f32,
    payoff: &RungExtractionPayoff,
    escapement: f32,
) -> f32 {
    (stock - deposit_effective_floor(capacity, regrowth_rate, payoff, escapement))
        .max(DEPOSIT_EMPTY)
}

/// **WHAT A CREW OF `workers` TAKES THIS TURN** — `min(what the hands can lift, what the crew is
/// allowed to reach)`, the second term being [`deposit_reachable`] at the composed floor.
///
/// ⛔ **IT IS NOT CLAMPED TO THE SUSTAINABLE RATE, ON PURPOSE.** Over-cutting has to be *possible* or
/// the renewable half of this model buys nothing: the whole point of a wood is that you can ruin it.
/// What warns the player is a readout (`docs/plan_extraction.md` §7 — the existing
/// sustainable-versus-actual breakdown pointed at a new source), never a guard here.
///
/// **THE KIT TERM IS AN ADDITION, `lift.tools`** — the summed
/// [`crate::equipment_config::EquipmentStat::DepositTake`] of the crew's equipped workers
/// ([`crate::equipment_config::EquipmentConfig::deposit_gear`]), added on top of the bare
/// `workers × yield_per_worker_turn`. It never replaces the rung's rate — that rate is interpolated
/// per rung, and an absolute gear rate would erase the climb — and it never touches the reach:
/// `min(labor, reachable)` caps a geared crew exactly where it caps a bare one.
///
/// **AND THE CREW'S CARRY CAPS IT, like a hunt's** ([`CrewLift::carry`]): what a crew cuts it has
/// to carry off, so the cut is `min(workers × rate + tools, carry)` before the reach — the hunt's
/// per-hunter haul bound, in the material's own units.
///
/// ⛔ **THE FLOOR RUNGS STAY BARE-WORKABLE** (`docs/plan_extraction.md` §4d). The one tool bound to
/// `forestry:deadfall` and `extraction:gathering` is the sled, an addition above the bare rate that
/// costs no wood, so a band with no kit at all can still start the material economy. Pass
/// [`NO_DEPOSIT_GEAR`] where no band stands behind the take.
pub fn deposit_take(
    workers: f32,
    lift: CrewLift,
    stock: f32,
    capacity: f32,
    regrowth_rate: f32,
    payoff: &RungExtractionPayoff,
    escapement: f32,
) -> f32 {
    let labor = deposit_crew_throughput(workers, lift, payoff);
    labor.max(DEPOSIT_EMPTY).min(deposit_reachable(
        stock,
        capacity,
        regrowth_rate,
        payoff,
        escapement,
    ))
}

/// **THE KIT A CREW ON THIS WORKING IS SENT WITH WHEN NOBODY NAMES ONE** — the one function the
/// `assign_labor` command (which stores it on the row, so the turn prices with it), the assign-time
/// seed and the published `DepositState.defaultKitId` all resolve a working's default through, so
/// the picker's `(default)` mark and the kit the turn arms are one answer.
///
/// Derived from the roster for the rung the working **holds**
/// ([`crate::equipment_config::EquipmentConfig::deposit_kit_for`]) — the tightest offered kit, as a
/// herd's default follows its quarry: `sledding` on deadfall and gathering, `woodcutting` on
/// felling and coppice, `stonework` on the quarry. A row keeps the kit it was sent with when its
/// working climbs.
pub fn working_default_kit(
    equipment: &crate::equipment_config::EquipmentConfig,
    source: &DepositSource,
) -> crate::equipment_config::KitChoice {
    let rung = source.rung();
    equipment.extract_default_kit(rung.branch, &rung.wire_key())
}

/// **THE `extract` KITS A CREW ON THIS WORKING MAY BE SENT WITH** — the roster's take kits for its
/// branch ([`crate::equipment_config::EquipmentConfig::deposit_kits_for`]), published as
/// `DepositState.offeredKitIds` so the picker lists exactly these beside `none`.
pub fn working_offered_kits(
    equipment: &crate::equipment_config::EquipmentConfig,
    source: &DepositSource,
) -> Vec<crate::equipment_config::KitChoice> {
    equipment.deposit_kits_for(source.rung().branch)
}

/// **THE GEAR A PROSPECTIVE CREW WORKS `rung` WITH** — the one ration every deposit quote is armed
/// from (#663). `kit` is the row's kit as stored or picked, claimed **whole** like every job's, and
/// the crew is cut from its share of each item as a **prospective row**: competing with the band's
/// other rows ([`crate::components::LaborAllocation::rows_excluding_source`]) and less what the
/// standing pools were issued. For a committed row that is arithmetically the turn's own budget,
/// which is why a quote agrees with the take it predicts. Each item's `deposit_take` applies on the
/// rungs it names (ordinary effect resolution), and the crew's carry comes off the same coverage.
///
/// It answers the crew's [`CrewLift`] — internal to the take math — and its **whole-kit count**
/// ([`crate::equipment_config::KitCoverage::workers_holding_whole_kit`], the scarcest of the kit's
/// items), the very figure a committed row publishes as `kitWorkersHolding`.
///
/// ⛔ **THE RESERVATION STRIKES THIS WORKING'S OWN KEEPING AT THIS CREW, NOT ITS LAST ISSUE**
/// (`docs/plan_site_crews.md` §2.3). The working's crew keeps it first, and its keeping tools can be
/// its take kit's too (the axe serves `forestry` keeping and the `woodcutting` take): the
/// settlement issues the keeping first and the take is budgeted the rest. So the budget is struck
/// less every other claimant's issue ([`crate::components::LaborAllocation::issued_excluding_site`])
/// and less `keeping` — the units this crew's keeping would be issued at the working's own bill
/// (`crate::systems::prospective_keeping_issue`), which is what lets a quote for a crew nobody has
/// committed yet agree with the turn that commits it.
///
/// ⛔ **THE KIT IS SPREAD OVER `take_hands`**, the crew less its keeping, and the crew claims it for
/// `claim` hands — its take hands that would cut something with it (`docs/plan_site_crews.md`
/// §2.3). `claims` is every committed row's claim ([`crate::take_claims::row_claims`]).
#[allow(clippy::too_many_arguments)] // the ration's own inputs: roster, rows, crew, rung, carry
pub fn prospective_deposit_gear(
    equipment: &crate::equipment_config::EquipmentConfig,
    allocation: &crate::components::LaborAllocation,
    claims: &[f32],
    target: &crate::components::LaborTarget,
    kit: &crate::equipment_config::KitChoice,
    take_hands: f32,
    claim: f32,
    band_kit: &crate::components::BandEquipment,
    rung: RungId,
    carry: &DepositCarry,
    keeping: &[(String, f32)],
) -> ProspectiveCrew {
    let key = rung.wire_key();
    let other_rows = allocation.rows_excluding_source(equipment, target, claims);
    let site = crate::components::BuildSource::of(target);
    let issued: Vec<(&str, f32)> = match site.as_ref() {
        Some(site) => allocation.issued_excluding_site(site).collect(),
        None => allocation.pool_issued().collect(),
    };
    let budget = crate::equipment_config::BandItemBudget::with_prospective_row(
        other_rows,
        kit,
        claim,
        allocation.priority_on(target),
    )
    .reserving(issued)
    .reserving(keeping.iter().map(|(item, units)| (item.as_str(), *units)));
    let coverage = equipment.coverage_from_units(
        kit,
        take_hands,
        band_kit,
        budget.share_for_prospective(band_kit, equipment),
    );
    let gear = equipment.deposit_gear(&coverage, band_kit, rung.branch, Some(&key));
    ProspectiveCrew {
        lift: carry.lift(equipment, &coverage, band_kit, gear.take),
        kit_workers_holding: coverage.workers_holding_whole_kit(),
    }
}

/// ⛔ **THE TAKE HANDS THAT WOULD TAKE SOMETHING WITH THE KIT ON THIS WORKING** — the room the
/// row's floor leaves above the composed floor ([`deposit_reachable`]), over what one fully equipped
/// cutter lifts: its hands, its tools on the held rung, capped by its carry
/// (`docs/plan_site_crews.md` §2.3).
#[allow(clippy::too_many_arguments)] // the take's own inputs, at one equipped hand
pub fn deposit_useful_take_hands(
    equipment: &crate::equipment_config::EquipmentConfig,
    band_kit: &crate::components::BandEquipment,
    kit: &crate::equipment_config::KitChoice,
    working: &DepositSource,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
    carry: Option<&DepositCarry>,
    floor: f32,
) -> f32 {
    let payoff = deposit_payoff(working.standing(), ladder);
    let room = deposit_reachable(
        working.stock,
        tile_deposit_capacity(config, &working.material, ground),
        tile_deposit_regrowth(config, &working.material, ground),
        &payoff,
        floor,
    );
    let hand = equipment.one_equipped_hand(kit, band_kit);
    let held = working.standing().held;
    let tools = equipment
        .deposit_gear(&hand, band_kit, held.branch, Some(&held.wire_key()))
        .take;
    let lift = carry.map_or_else(
        || CrewLift::tools_only(tools),
        |carry| carry.lift(equipment, &hand, band_kit, tools),
    );
    crate::equipment_config::hands_to_reach(
        room,
        deposit_crew_throughput(crate::equipment_config::ONE_EQUIPPED_HAND, lift, &payoff),
    )
}

/// **A PROSPECTIVE CREW, PRICED** — [`prospective_deposit_gear`]'s answer.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ProspectiveCrew {
    /// What its tools add and what it can carry off — the take's own term.
    pub lift: CrewLift,
    /// **How many of the crew hold the whole kit** — the scarcest of the kit's items, the count a
    /// committed row publishes as `kitWorkersHolding`. The crew's head count for a kit carrying
    /// nothing (`none`): there is nothing to be short of.
    pub kit_workers_holding: f32,
}

/// **THE KEEPING TOOLS A CREW OF `workers` WOULD BE ISSUED ON THIS WORKING** — its own bill's
/// uncontended claim ([`crate::systems::prospective_keeping_issue`]), none on a rung that owes
/// nothing. What [`prospective_deposit_gear`] strikes the take budget less.
#[allow(clippy::too_many_arguments)] // the ration's inputs plus the working and its ground
pub fn crew_keeping_issue(
    equipment: &crate::equipment_config::EquipmentConfig,
    band_kit: &crate::components::BandEquipment,
    working: &DepositSource,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
    workers: u32,
) -> Vec<(String, f32)> {
    // The LIVE bill at the state the next turn will find, never the stamp (`fauna::herd_crew_keeping`).
    let demand = deposit_upkeep_demand(working, deposit_measure(working, ground, config), ladder);
    if demand <= NO_UPKEEP_DEMAND {
        return Vec::new();
    }
    crate::systems::prospective_keeping_issue(equipment, band_kit, working.rung(), demand, workers)
}

/// **THE HANDS A CREW OF `workers` SPENDS KEEPING THIS WORKING FIRST** (`docs/plan_site_crews.md`
/// §2.5) — the prospective reading every deposit quote cuts on the rest of, through the one seam
/// the assign-time seed reads ([`crate::systems::prospective_keep_hands`]). None on a rung that owes
/// nothing: the free floors (`extraction:gathering`, `forestry:deadfall`) declare no upkeep, so
/// their whole crew cuts.
#[allow(clippy::too_many_arguments)] // the ration's inputs plus the working and its ground
pub fn crew_keep_hands(
    equipment: &crate::equipment_config::EquipmentConfig,
    band_kit: &crate::components::BandEquipment,
    working: &DepositSource,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
    workers: u32,
) -> f32 {
    crate::fauna::crew_keep_hands(
        crew_keeping(working, ground, config, ladder),
        equipment,
        band_kit,
        workers,
    )
}

/// **WHAT KEEPING ONE WORKING OWES** - its held rung and the LIVE bill at the state the next turn
/// will find, never the stamp (`fauna::herd_crew_keeping`). `None` where the rung declares no upkeep.
pub fn crew_keeping(
    working: &DepositSource,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
) -> Option<crate::fauna::CrewKeeping> {
    let demand = deposit_upkeep_demand(working, deposit_measure(working, ground, config), ladder);
    (demand > NO_UPKEEP_DEMAND).then(|| crate::fauna::CrewKeeping {
        rung: working.rung(),
        demand,
    })
}

/// **WHAT A CREW WOULD CUT A TURN ONCE `held` IS RAISED ONE RUNG** — the next rung's own bare rate ×
/// the hands its keeping leaves, plus the cutters' share of the next rung's tool
/// ([`prospective_deposit_gear`]), before the reach caps it: [`deposit_crew_throughput`] at the next
/// rung's payoff, the take's own function. The keeping is the **raised** working's: a working seated
/// at the next rung's top owes that rung's bill. `NO_TAKE_THIS_TURN` at the top of a branch or for an
/// empty crew.
#[allow(clippy::too_many_arguments)] // the ration's inputs plus the ladder, the working and ground
pub fn next_rung_take_for(
    equipment: &crate::equipment_config::EquipmentConfig,
    ladder: &LadderConfig,
    config: &ExtractionConfig,
    allocation: &crate::components::LaborAllocation,
    claims: &[f32],
    target: &crate::components::LaborTarget,
    kit: &crate::equipment_config::KitChoice,
    workers: u32,
    band_kit: &crate::components::BandEquipment,
    working: &DepositSource,
    ground: &Tile,
    carry: &DepositCarry,
) -> f32 {
    if workers == NO_CREW_ON_THE_DEPOSIT {
        return NO_TAKE_THIS_TURN;
    }
    let Some(next) = ladder.above_id(working.rung()) else {
        return NO_TAKE_THIS_TURN;
    };
    let Some(payoff) = ladder.rung(next).extraction_payoff else {
        return NO_TAKE_THIS_TURN;
    };
    let mut raised = working.clone();
    let (base, width) = deposit_rung_span(next, ladder);
    raised.set_ladder_position(base + width, ladder, next.branch);
    raised.upkeep_demanded = None;
    let keeping = crew_keeping_issue(
        equipment, band_kit, &raised, ground, config, ladder, workers,
    );
    let take_hands = (workers as f32
        - crew_keep_hands(
            equipment, band_kit, &raised, ground, config, ladder, workers,
        ))
    .max(NO_HANDS_ON_THE_DEPOSIT);
    let claim = take_hands.min(deposit_useful_take_hands(
        equipment,
        band_kit,
        kit,
        &raised,
        ground,
        config,
        ladder,
        Some(carry),
        target_floor(target),
    ));
    let crew = prospective_deposit_gear(
        equipment, allocation, claims, target, kit, take_hands, claim, band_kit, next, carry,
        &keeping,
    );
    deposit_crew_throughput(take_hands, crew.lift, &payoff)
}

/// The floor an `extract` target names, or the whole stand for any other.
fn target_floor(target: &crate::components::LaborTarget) -> f32 {
    match target {
        crate::components::LaborTarget::Extract { floor, .. } => *floor,
        _ => crate::components::STRIP_IT_BARE,
    }
}

/// **NO USEFUL-CUTTERS ANSWER** — a row that is not `extract`, or has no crew pool to price.
pub const NO_USEFUL_CUTTERS: u32 = 0;

/// **A WORKING WHOSE CURVE PAYS NOTHING CAPS AT ONE HAND, NOT NONE** — the client's
/// `CUTTERS_BARREN`: a cap of nobody would pin the stepper at zero on exactly the ground a player
/// must crew to climb out of it.
pub const USEFUL_CUTTERS_BARREN: u32 = 1;

/// ⛔ **THE ROW'S WHOLE NEEDED CREW ON A WORKING — ITS `+` CAP** (`docs/plan_site_crews.md` §4),
/// the forage and hunt rule on the deposit web: the fewest take hands whose capacity, at the units
/// the row was settled plus the units still on the shelf, reaches `room`
/// ([`crate::equipment_config::KitCoverage::hands_to_reach`], best-equipped first), plus its keep
/// hands, rounded up **once**. A hand's capacity is its cut — the rung's bare rate plus its tools'
/// `deposit_take` on the held rung — capped by what it can carry off ([`DepositCarry`]).
///
/// It does not move with the crew, and a crew short of the room reads above itself: another cutter
/// would cut more.
#[allow(clippy::too_many_arguments)] // the room, the rung, the coverage and the two rate sources
pub fn deposit_crew_needed(
    room: f32,
    held: RungId,
    payoff: &RungExtractionPayoff,
    reach: &crate::equipment_config::KitCoverage,
    equipment: &crate::equipment_config::EquipmentConfig,
    band_kit: &crate::components::BandEquipment,
    carry: Option<&DepositCarry>,
    keep_hands: f32,
) -> u32 {
    let held_key = held.wire_key();
    let per_hand = |kit: &crate::equipment_config::KitChoice| {
        let cut = payoff.yield_per_worker_turn
            + equipment.deposit_take_per_worker(kit, band_kit, held.branch, Some(&held_key));
        carry.map_or(cut, |carry| {
            cut.min(carry.crew_carry(
                equipment.hunt_per_worker_biomass_capacity(&carry.carry, kit, band_kit),
                crate::equipment_config::ONE_EQUIPPED_HAND,
            ))
        })
    };
    let bare = per_hand(&equipment.no_kit());
    (reach.hands_to_reach(room, per_hand, bare) + keep_hands.max(NO_HANDS_ON_THE_DEPOSIT)).ceil()
        as u32
}

/// **HOW MANY CUTTERS THIS `extract` ROW'S WORKING CAN USE, GEAR INCLUDED** (#663) — published as
/// `LaborAssignment.usefulCutters`, the row's `+` cap.
///
/// ⛔ **IT IS [`deposit_crew_needed`], CREW-INDEPENDENT — NOT A PLATEAU OVER THE BAND'S POOL.** It
/// was the smallest crew in `1..=pool` (the row's hands plus the band's idle ones) whose quote
/// reached the curve's best, so a band with no idle hand published its own crew whatever more
/// cutters would cut: a deadfall at 585.6 of 600, floored at half, worked by one sledded cutter at
/// `+0.6` a turn, read `usefulCutters 1` and greyed the `+` while the compose sheet said a second
/// forester would draw it down. It is now the crew whose capacity reaches the room above the row's
/// floor, off the working as the next turn finds it ([`renew_deposit`] on a clone), at the units the
/// row's claim settles plus the spare ones, after its keep hands at its crew — the same rule the
/// forage and hunt rows' `workersNeeded` follow. The [`deposit_crew_quote`] curve rises up to it,
/// one hand at a time, and that is the agreement. A working with no room answers
/// [`USEFUL_CUTTERS_BARREN`].
#[allow(clippy::too_many_arguments)] // the working's inputs, the rows' claims and the ground
pub fn useful_cutters(
    equipment: &crate::equipment_config::EquipmentConfig,
    ladder: &LadderConfig,
    config: &ExtractionConfig,
    deposits: &DepositRegistry,
    allocation: &crate::components::LaborAllocation,
    claims: &[f32],
    assignment: &crate::components::LaborAssignment,
    band_kit: &crate::components::BandEquipment,
    ground: &Tile,
    carry: &DepositCarry,
) -> u32 {
    let crate::components::LaborTarget::Extract {
        tile,
        material,
        floor,
    } = &assignment.target
    else {
        return NO_USEFUL_CUTTERS;
    };
    let capacity = tile_deposit_capacity(config, material, ground);
    let Some(branch) = deposit_branch(config, material) else {
        return NO_USEFUL_CUTTERS;
    };
    if capacity <= NO_DEPOSIT {
        return NO_USEFUL_CUTTERS;
    }
    let mut working = deposits
        .source(*tile, material)
        .cloned()
        .unwrap_or_else(|| {
            DepositSource::opening(
                *tile,
                material,
                capacity,
                RungStanding::unstarted_on(ladder, branch),
            )
        });
    renew_deposit(&mut working, ground, config, ladder);
    let payoff = deposit_payoff(working.standing(), ladder);
    let room = deposit_reachable(
        working.stock,
        capacity,
        tile_deposit_regrowth(config, material, ground),
        &payoff,
        *floor,
    );
    if room <= DEPOSIT_EMPTY {
        return USEFUL_CUTTERS_BARREN;
    }
    let crew = allocation.hands_present_on(assignment);
    let keep_hands = crew_keep_hands(equipment, band_kit, &working, ground, config, ladder, crew);
    let reach = allocation
        .item_budget(equipment, claims)
        .reach_coverage_for_source(
            &assignment.target,
            &assignment.kit_choice(equipment),
            (crew as f32 - keep_hands).max(NO_HANDS_ON_THE_DEPOSIT),
            band_kit,
            equipment,
        );
    deposit_crew_needed(
        room,
        working.rung(),
        &payoff,
        &reach,
        equipment,
        band_kit,
        Some(carry),
        keep_hands,
    )
    .max(USEFUL_CUTTERS_BARREN)
}

/// **ONE CREW SIZE'S QUOTE ON THE DEPOSIT COMPOSE SHEET** — [`deposit_crew_quote`]'s answer.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DepositCrewQuote {
    /// This turn's cut at the held rung, geared, carry-capped and reach-capped ([`deposit_take`]).
    pub take: f32,
    /// **How many of the crew hold the whole kit** — [`ProspectiveCrew::kit_workers_holding`], the
    /// count a committed row publishes as `kitWorkersHolding`.
    pub armed_workers: f32,
    /// The cut once the working is raised one rung ([`next_rung_take_for`]).
    pub next_rung_take: f32,
    /// **The hands this crew spends keeping the working**, fractional — the split the take is
    /// struck on ([`crew_keep_hands`]).
    pub keep_hands: f32,
}

/// **WHAT A PROSPECTIVE CREW OF `workers` CUTS OFF THIS WORKING WITH THIS KIT** (#663) — the deposit
/// compose sheet's row, through the functions the turn cuts with: the held rung's gear off
/// [`prospective_deposit_gear`], the take off [`deposit_take`] at the working's own payoff, reach and
/// the row's floor, and the next rung off [`next_rung_take_for`].
///
/// `working` is the working **as the next turn will find it** — renewed first
/// ([`renew_deposit`] on a clone), the rule the assign-time seed follows — so committing this crew
/// and resolving pays [`DepositCrewQuote::take`].
#[allow(clippy::too_many_arguments)] // the ration's inputs plus the working and its ground
pub fn deposit_crew_quote(
    equipment: &crate::equipment_config::EquipmentConfig,
    ladder: &LadderConfig,
    config: &ExtractionConfig,
    allocation: &crate::components::LaborAllocation,
    claims: &[f32],
    target: &crate::components::LaborTarget,
    kit: &crate::equipment_config::KitChoice,
    workers: u32,
    band_kit: &crate::components::BandEquipment,
    working: &DepositSource,
    ground: &Tile,
    carry: &DepositCarry,
) -> DepositCrewQuote {
    let floor = target_floor(target);
    let held_rung = working.rung();
    let keeping = crew_keeping_issue(
        equipment, band_kit, working, ground, config, ladder, workers,
    );
    let capacity = tile_deposit_capacity(config, &working.material, ground);
    let regrowth_rate = tile_deposit_regrowth(config, &working.material, ground);
    let payoff = deposit_payoff(working.standing(), ladder);
    // **The crew keeps the working first** (`docs/plan_site_crews.md` §2.5) and cuts with the rest,
    // exactly as the turn does.
    let keep_hands = crew_keep_hands(
        equipment, band_kit, working, ground, config, ladder, workers,
    );
    let take_hands = (workers as f32 - keep_hands).max(NO_HANDS_ON_THE_DEPOSIT);
    // **And claims its kit for the cutters that would cut something with it** — never its head
    // count (`docs/plan_site_crews.md` §2.3).
    let claim = take_hands.min(deposit_useful_take_hands(
        equipment,
        band_kit,
        kit,
        working,
        ground,
        config,
        ladder,
        Some(carry),
        floor,
    ));
    let crew = prospective_deposit_gear(
        equipment, allocation, claims, target, kit, take_hands, claim, band_kit, held_rung, carry,
        &keeping,
    );
    DepositCrewQuote {
        take: deposit_take(
            take_hands,
            crew.lift,
            working.stock,
            capacity,
            regrowth_rate,
            &payoff,
            floor,
        ),
        armed_workers: crew.kit_workers_holding,
        next_rung_take: next_rung_take_for(
            equipment, ladder, config, allocation, claims, target, kit, workers, band_kit, working,
            ground, carry,
        ),
        keep_hands,
    }
}

/// **WHAT THE CREW'S HANDS AND TOOLS CAN LIFT THIS TURN** — the reach-unclamped half of
/// [`deposit_take`]: `min(workers × yield_per_worker_turn + lift.tools, lift.carry)`, the cut capped
/// by what the crew can carry off. Read by the take, by [`deposit_take_overdraws`]' ability half and
/// by the row's staffing inversion, so the three agree on one throughput.
pub fn deposit_crew_throughput(workers: f32, lift: CrewLift, payoff: &RungExtractionPayoff) -> f32 {
    deposit_cut_rate(workers, lift.tools, payoff).min(lift.carry.max(DEPOSIT_EMPTY))
}

/// **THE CUT BEFORE THE CARRY** — `workers × yield_per_worker_turn + tools`, the hands' and tools'
/// rate alone; [`deposit_geared_units`] splits it between holders and bare hands.
fn deposit_cut_rate(workers: f32, tools: f32, payoff: &RungExtractionPayoff) -> f32 {
    workers * payoff.yield_per_worker_turn + tools.max(NO_DEPOSIT_GEAR)
}

/// **THE UNITS OF THIS TAKE THE TOOL-HOLDERS CUT** — what
/// [`crate::equipment_config::WearQuantum::DepositTaken`] is charged on.
///
/// `taken × equipped_labor / labor`, where `equipped_labor` is what the equipped workers could lift
/// (`equipped × bare + gear_take`) and `labor` is the whole crew's
/// ([`deposit_crew_throughput`]). **The holders' share of the throughput, applied to what was
/// actually taken**, so a take capped by the reach bills the tools for the part they did and a
/// bare crew bills nothing: the partly-equipped party's attribution, the one [`WearQuantum::Strike`]
/// makes for a weapon.
///
/// [`WearQuantum::Strike`]: crate::equipment_config::WearQuantum::Strike
pub fn deposit_geared_units(
    taken: f32,
    workers: f32,
    equipped_workers: f32,
    gear_take: f32,
    payoff: &RungExtractionPayoff,
) -> f32 {
    let labor = deposit_cut_rate(workers, gear_take, payoff);
    if labor <= DEPOSIT_EMPTY || taken <= DEPOSIT_EMPTY {
        return DEPOSIT_EMPTY;
    }
    let equipped_labor = equipped_workers.clamp(0.0, workers) * payoff.yield_per_worker_turn
        + gear_take.max(NO_DEPOSIT_GEAR);
    taken * (equipped_labor / labor).min(WHOLE_TAKE)
}

/// **THE WHOLE OF A TAKE** — the ceiling on the tool-holders' share in [`deposit_geared_units`].
const WHOLE_TAKE: f32 = 1.0;

/// **ONE TURN OF RENEWAL** — the logistic curve every stock in this game grows on, evaluated at a
/// **seeded** reading so a deposit taken to nothing can come back.
///
/// ⛔ **THE SEED IS THE POINT THE CURVE IS READ AT, NOT A LIFT ON THE STOCK.**
/// `forage::regrow_patch` lifts the biomass itself to `reseed_floor_fraction × K` before growing it,
/// and doing that here would raise a **quarry** off zero — the one thing this whole model exists to
/// make impossible. Reading the curve at `max(stock, seed)` and adding the *delta* to the real stock
/// means the seed is multiplied by the deposit's own rate, so a rate of [`NEVER_RENEWS`] seeds
/// exactly nothing and rock stays monotonically non-increasing by arithmetic rather than by a branch.
///
/// **`max`, not `+`.** An additive seed would hold the curve's zero-crossing `seed × capacity`
/// *below* capacity, so a wood would stall a couple of percent short of full for ever — a stated
/// ceiling nothing ever reaches. Taking the larger of the two leaves a healthy stock untouched,
/// which is `reseeding_logistic_regrowth`'s own reasoning about its `max()`.
///
/// The result is clamped to `capacity`: renewal fills a deposit, it never overfills one.
pub fn deposit_regrowth(stock: f32, capacity: f32, rate: f32, seed_fraction: f32) -> f32 {
    if capacity <= NO_DEPOSIT {
        return stock.max(DEPOSIT_EMPTY);
    }
    let stock = stock.max(DEPOSIT_EMPTY);
    let seeded = stock.max(seed_fraction * capacity);
    let delta = (rate * seeded * (1.0 - seeded / capacity)).max(0.0);
    (stock + delta).min(capacity)
}

/// **HOW BIG A WORKING THIS IS, IN KEEPER-LOADS** — the [`crate::intensification::UpkeepScale::SourceLoad`] measure the
/// two deposit rungs quote their `work_per_turn` per, and the third branch reading of one primitive.
///
/// It is **the deposit's own capacity over the material's `capacity_per_keeper`** — a great wood
/// takes more holding than a few stands along a draw, and a mountain quarry more than a hillside
/// one. That is the plant web's shape exactly (`forage::patch_tender_loads`, the tile's own `K` over
/// `cultivation.capacity_per_tender`) and the route branch's (`road_upkeep_measure`, the tile's own
/// `infrastructure_cost`): **all three shipped branches measure the PLACE, never the activity**, and
/// a fourth reading here would be a departure with nothing behind it.
///
/// ⛔ **IT IS POSITION-FREE, AND THAT IS NOT A SIMPLIFICATION — IT IS `capacity_per_tender`'s TRAP
/// AVOIDED.** The obvious alternative — *how much of the deposit this rung can reach*,
/// `recovery_fraction × capacity` — interpolates on the position, and `upkeep.work_per_turn`
/// interpolates on the position too, so the two would **compound**: a quarry would owe the rung's
/// climb twice over, which is exactly the 10× a Field landed at when the plant measure briefly read
/// the boosted `carrying_capacity` instead of the tile's own `K`. Capacity is the terrain's and no
/// rung may raise it (`no_rung_on_either_branch_may_raise_capacity`), so this measure provably
/// cannot compound with the rate that rides it.
///
/// **The ratio belongs to the MATERIAL and the rate to the RUNG**, which is `animals_per_herder`'s
/// division: 600 units of wood and 600 units of stone are not the same size of job, so one global
/// divisor would make the two branches' bills incomparable for a reason that is about units rather
/// than about workings.
pub fn deposit_keeper_loads(capacity: f32, per_keeper: f32) -> f32 {
    if per_keeper <= NO_KEEPER_RATIO {
        return NO_UPKEEP_DEMAND;
    }
    (capacity / per_keeper).max(NO_UPKEEP_DEMAND)
}

/// **A DIVISOR THAT WOULD DIVIDE BY ZERO** — [`deposit_keeper_loads`]'s guard. `validate` rejects a
/// `capacity_per_keeper` at or below it, so this is the arithmetic's own backstop rather than a
/// live path.
const NO_KEEPER_RATIO: f32 = 0.0;

/// **THIS WORKING'S KEEPER-LOAD**, resolved off the tile it stands on. `NO_UPKEEP_DEMAND` for ground
/// that holds none of the material, which no live working can be standing on.
pub fn deposit_measure(source: &DepositSource, ground: &Tile, config: &ExtractionConfig) -> f32 {
    let Some(deposit) = config.deposit(&source.material) else {
        return NO_UPKEEP_DEMAND;
    };
    deposit_keeper_loads(
        tile_deposit_capacity(config, &source.material, ground),
        deposit.capacity_per_keeper,
    )
}

/// **WHAT HOLDING THIS WORKING COSTS PER TURN**, in work units — the rung's `work_per_turn`
/// [`interpolate`]d over the standing and scaled by [`deposit_measure`], the shape every branch's
/// demand takes.
///
/// **Both free floors declare no `upkeep` at all**, so a working that has never been raised owes
/// exactly nothing — `plant:wild` and `route:path`'s own reading, and what makes the floor free.
pub fn deposit_upkeep_demand(source: &DepositSource, measure: f32, ladder: &LadderConfig) -> f32 {
    interpolate(&source.standing, |rung| {
        ladder.rung(rung.id).upkeep_demand(measure)
    })
}

/// **THE BILL THIS TURN'S SHARE WAS STRUCK AGAINST** — the stamp where [`advance_deposits`] has made
/// one, the live demand where it has not. `routes::road_keeping_basis`'s rule, and the reason both
/// halves of `demand − supplied == shortfall` describe one position.
pub fn deposit_keeping_basis(source: &DepositSource, measure: f32, ladder: &LadderConfig) -> f32 {
    source
        .upkeep_demanded
        .unwrap_or_else(|| deposit_upkeep_demand(source, measure, ladder))
}

/// **THE RUNG AT RISK ON THIS WORKING** — the newest rung carrying work, which is the rung a decay
/// eats and whose grace and rot rate govern. `routes::road_at_risk_rung`'s twin, and one helper for
/// the same reason: the bill, the grace and the bleed must not read different rungs.
pub fn deposit_at_risk_rung(standing: &RungStanding) -> RungId {
    standing
        .raising
        .filter(|_| standing.banked > crate::intensification::NO_RUNG_WORK_BANKED)
        .unwrap_or(standing.held)
}

/// **WHAT THIS WORKING'S METER WILL LOSE ON THE NEXT DECAY PASS**, in work units — the term a build
/// countdown nets its supply against, resolved through the same seams [`advance_deposits`] bleeds
/// through so a quote cannot promise a rung will finish while the pass takes more off it.
///
/// **One currency, because a working owes no material RATE.** `validate` refuses an
/// `upkeep.materials` on either deposit branch, so the work pair is the whole of *how short* here —
/// see that check for why the alternative was a dial that reads live and bills nothing.
pub fn deposit_meter_rot(source: &DepositSource, measure: f32, ladder: &LadderConfig) -> f32 {
    let rung = ladder.rung(deposit_at_risk_rung(&source.standing));
    if rung.upkeep.is_none() {
        return crate::intensification::NO_UPKEEP_DECAY;
    }
    rung.meter_rot_at_fraction(
        crate::intensification::upkeep_shortfall_fraction(
            deposit_keeping_basis(source, measure, ladder),
            source.upkeep_supplied,
        ),
        source.neglect_turns,
    )
}

/// **HOW MANY MORE TURNS OF SHORTFALL THIS WORKING CAN ABSORB BEFORE IT SLIDES** — the countdown,
/// not the counter, through [`neglect_grace_remaining`] so all four branches and the wire mean one
/// thing by a grace.
///
/// **`None` = THERE IS NOTHING AT RISK HERE**, which is a working on either free floor: neither
/// `forestry:deadfall` nor `extraction:gathering` declares an `upkeep`, so there is no meter to
/// lose. `routes::road_neglect_grace_remaining`'s twin, and the field the wire's `hasNeglectGrace`
/// is read off — a client must check the bool first, because the number reuses the *"biting now"*
/// `0` rather than inventing a sentinel.
pub fn deposit_neglect_grace_remaining(
    source: &DepositSource,
    ladder: &LadderConfig,
) -> Option<u32> {
    let rung = ladder.rung(deposit_at_risk_rung(&source.standing));
    rung.upkeep.as_ref()?;
    Some(neglect_grace_remaining(
        source.neglect_turns,
        rung.upkeep_grace_turns(),
    ))
}

/// **HOW MANY WHOLE `quarrywork` KEEPERS THIS WORKING'S BILL WANTS** — `ceil(basis /
/// PER_WORKER_OUTPUT)`, the deposit twin of `routes::road_upkeep_workers_needed`.
///
/// It reads the **stamped** basis, exactly as the published demand beside it does, so *"wants 2, you
/// have 0"* and the shortfall on the same row describe one bill.
pub fn deposit_upkeep_workers_needed(
    source: &DepositSource,
    measure: f32,
    ladder: &LadderConfig,
) -> u32 {
    let demand = deposit_keeping_basis(source, measure, ladder);
    if demand <= NO_UPKEEP_DEMAND {
        return NO_CREW_ON_THIS_ACTIVITY;
    }
    (demand / PER_WORKER_OUTPUT).ceil() as u32
}

/// **THE METER ON THE RUNG THIS WORKING IS ACTUALLY RAISING**, `0..=1` — the deposit branches' twin
/// of `road_build_fraction` / `cultivationProgress`, and what the wire's `buildFraction` publishes.
///
/// ⛔ **IT GOES THROUGH [`rung_work_done`], NEVER THROUGH A SUBTRACTION.** That seam answers a rung
/// the standing already holds with the rung's full `width` by construction rather than with
/// `fl(base + width) − base`, which is the rounding that published a completed Field at *"99%"*.
pub fn deposit_build_fraction(source: &DepositSource, ladder: &LadderConfig) -> f32 {
    let standing = source.standing();
    let at_risk = deposit_at_risk_rung(standing);
    let span = deposit_rung_span(at_risk, ladder);
    build_fraction(
        rung_work_done(
            *standing,
            ladder.rung(at_risk),
            source.ladder_position(),
            span,
        ),
        span.1,
    )
}

/// **WHAT A CREW COULD TAKE EVERY TURN FOR EVER AND STILL HAVE A WOOD** — the deposit reading of
/// `sustainable_yield` (`docs/plan_intensification.md`), and half of the over-cut pair on the wire.
///
/// ⛔ **IT IS THE MSY READING OF THE GROWTH TERM, NOT THE GROWTH AT TODAY'S STOCK** — the curve is
/// evaluated at `min(stock, MSY_BIOMASS_FRACTION × capacity)`, which is
/// [`crate::fauna::sustainable_yield`]'s own expression with the deposit's curve substituted for the
/// food web's. **The instantaneous reading is not a sustainable rate, it is the rate at one point**,
/// and taking it literally made the ⚠ fire on correct play and never clear (issue #650): a full
/// stand has `(1 − S/K) = 0`, so *any* take out-cut it, and the stock then converges on the
/// stock where growth equals the take from above — an asymptote, so `actual > sustainable` stayed
/// true for ever. A wood at 600 wood and `r = 0.03` sustains `r·K/4 = 4.5` a turn; one cutter takes
/// `0.3`. The honest answer is that this is fifteen times inside the wood's means.
///
/// ⛔ **A QUARRY STILL READS ZERO, AND STILL BY ARITHMETIC.** Rock's rate is [`NEVER_RENEWS`], so
/// [`deposit_regrowth`] returns its argument unchanged at *any* reading point and the difference is
/// exactly `0` — *stone sustains no take* needs no finite branch here either. What a finite working
/// publishes instead is [`deposit_runway`].
///
/// It reads through [`renew_deposit`]'s own terms — the ground's rate scaled by what the rung
/// bought, at the seeded reading — so the only thing separating it from the growth the next
/// Logistics pass applies is *where on the curve it is taken*, which is the whole of the MSY idea.
pub fn deposit_sustainable_take(
    source: &DepositSource,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
) -> f32 {
    let capacity = tile_deposit_capacity(config, &source.material, ground);
    let payoff = deposit_payoff(&source.standing, ladder);
    let rate = tile_deposit_regrowth(config, &source.material, ground) * payoff.regrowth_multiplier;
    let at_the_peak = source
        .stock
        .min(crate::fauna::MSY_BIOMASS_FRACTION * capacity);
    (deposit_regrowth(at_the_peak, capacity, rate, config.seed_fraction) - at_the_peak)
        .max(DEPOSIT_EMPTY)
}

/// **Can a crew of `workers` cutters draw THIS working to its floor, and is that floor below the
/// food peak?** — the deposit web's producer of [`crate::components::SourceYield::overdraws`], and
/// the only thing the `Extract` arm publishes that flag through. The twins are
/// [`crate::forage::forage_take_overdraws`] and [`crate::fauna::hunt_take_overdraws`]; the predicate
/// all three share is [`crate::components::take_overdraws`].
///
/// `stock` is the working's **pre-take** stock — what this turn's crew is facing, the same term
/// [`deposit_sustainable_take`] on the row beside it is computed at.
///
/// **The floor it asks about is the COMPOSED one** ([`deposit_effective_floor`]), as a fraction of
/// capacity: the crew stops at whichever of the rung's reach and the player's dial is higher, so
/// that — not the row's raw `escapement` — is the floor the intent half is a question about. A
/// gathering crew strands 85% of a seam whatever its dial says, and is not over-cutting anything.
///
/// **The crew's throughput is the unclamped [`deposit_crew_throughput`]** — hands plus the
/// `gear_take` the tools add, the "what the crew can lift" half of [`deposit_take`] — the plant web's
/// `crew_biomass_per_turn` exactly, and
/// deliberately not the take the turn landed: a first cut of a stocked working is its accumulated
/// stock and exceeds one turn's regrowth under every floor, which is the mis-fire
/// [`crate::components::floor_overdraws`] records.
///
/// ⛔ **A WORKING AT [`NEVER_RENEWS`] NEVER PUBLISHES THE ⚠, AND THAT IS §7's FORK** — the one place
/// this predicate parts company with the two food webs, whose sources all regrow. Rock's growth term
/// is exactly `0` at every reading point, so the ability half would be true of *any* take and every
/// quarry crew in the game would carry a permanent over-cut mark; what a finite working warns with
/// instead is [`deposit_runway`]. It is the ground's rate, un-scaled by
/// [`RungExtractionPayoff::regrowth_multiplier`], [`deposit_effective_floor`]'s own reading: a rung
/// scales a rate, it does not make the ground finite.
#[allow(clippy::too_many_arguments)] // the take's own inputs, plus the ground and the two configs
pub fn deposit_take_overdraws(
    source: &DepositSource,
    workers: f32,
    lift: CrewLift,
    stock: f32,
    escapement: f32,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
) -> bool {
    let capacity = tile_deposit_capacity(config, &source.material, ground);
    if capacity <= NO_DEPOSIT {
        return false;
    }
    let regrowth_rate = tile_deposit_regrowth(config, &source.material, ground);
    if regrowth_rate <= NEVER_RENEWS {
        return false;
    }
    let payoff = deposit_payoff(&source.standing, ladder);
    // The composed floor as a **fraction**, which is the unit `take_overdraws`' intent half and
    // `floor_reach_band` both read (`components::floor_is_valid`'s `0.0..=1.0`).
    let floor = deposit_effective_floor(capacity, regrowth_rate, &payoff, escapement) / capacity;
    let rate = regrowth_rate * payoff.regrowth_multiplier;
    let (low, high) = crate::fauna::floor_reach_band(floor, stock, capacity);
    crate::components::take_overdraws(
        floor,
        deposit_crew_throughput(workers, lift, &payoff),
        // **THE WORKING'S OWN CURVE** — the rung's scaled rate at the seeded reading, which is the
        // seam [`renew_deposit`] grows the stock with, so the ⚠ is answered against the growth the
        // next Logistics pass will really apply.
        crate::fauna::peak_regrowth_between(capacity, low, high, |stock| {
            deposit_regrowth(stock, capacity, rate, config.seed_fraction) - stock
        }),
    )
}

/// **HOW MANY TURNS THIS WORKING LASTS AT THE CURRENT TAKE** — `floor(reachable / take)`, and the
/// other half of the §7 fork.
///
/// ⛔ **A FORWARD PROJECTION, NEVER A TRAILING AVERAGE AND NEVER AN EMA** (the food-arrivals rule):
/// the numerator is what this rung can reach *now* and the denominator is what the crews took *this*
/// turn, so the answer moves the turn the crew does rather than lagging it.
///
/// ⛔ **WHICH READOUT A WORKING GETS IS DECIDED BY THE RATE, NEVER BY THE BRANCH**
/// (`docs/plan_extraction.md` §7). A renewing deposit does not run out, so it answers
/// [`sim_schema::DEPOSIT_RUNWAY_NOT_APPLICABLE`] and its warning is the over-cut pair instead — and
/// a flint scatter and a quarry are both `extraction` and land on opposite sides of this test. A
/// finite working nobody is cutting answers [`sim_schema::DEPOSIT_RUNWAY_NO_TAKE`]: it *will* run
/// out, just not while it stands idle.
pub fn deposit_runway(
    source: &DepositSource,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
) -> i32 {
    let regrowth_rate = tile_deposit_regrowth(config, &source.material, ground);
    if regrowth_rate > NEVER_RENEWS {
        return sim_schema::DEPOSIT_RUNWAY_NOT_APPLICABLE;
    }
    if source.last_take <= NO_TAKE_THIS_TURN {
        return sim_schema::DEPOSIT_RUNWAY_NO_TAKE;
    }
    let capacity = tile_deposit_capacity(config, &source.material, ground);
    let payoff = deposit_payoff(&source.standing, ladder);
    // **The runway picks the crew's floor up through `deposit_reachable`, not beside it** — so it
    // inherits [`deposit_effective_floor`]'s *"only where it renews"* condition too, and a floor sent
    // to a finite working shortens no runway because it shortens no take. The rate is handed down
    // rather than short-circuited here: one place decides what a floor does.
    let reachable = deposit_reachable(
        source.stock,
        capacity,
        regrowth_rate,
        &payoff,
        source.escapement_floor(),
    );
    (reachable / source.last_take).floor() as i32
}

/// **EVERY LIVE WORKING**, keyed by the pair that names one — the deposit branches' twin of
/// `ForageRegistry` / `HerdRegistry`.
///
/// A `BTreeMap` rather than a `HashMap`: the turn's take walks it and a checkpoint records it, so the
/// order has to be an order and not an accident.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct DepositRegistry {
    /// Live workings, keyed `(tile, material)`.
    pub sources: BTreeMap<(u32, u32, String), DepositSource>,
}

impl DepositRegistry {
    /// **CLEAR EVERY SOURCE'S PER-TURN BUILD SCRATCH - what a restore does so a load never republishes
    /// a stale date.** The scratch is stamped by the labor pass and cleared by the decay pass each
    /// turn, yet the checkpoint carries it, so a loaded world's first frame repeated the last
    /// turn's stamp (a pre-fix 2,101,109-turn date outlived the fix that removed it). Cleared here
    /// the frame reads "not yet estimated" until the first turn restamps it.
    pub(crate) fn clear_build_scratch(&mut self) {
        for source in self.sources.values_mut() {
            source.build_turns_remaining = None;
            source.build_queue_position = crate::intensification::NOT_IN_ANY_BUILD_QUEUE;
            source.build_blocked_reason = BuildGate::Open;
            source.build_pace = None;
        }
    }

    fn key(tile: UVec2, material: &str) -> (u32, u32, String) {
        (tile.x, tile.y, material.to_string())
    }

    pub fn source(&self, tile: UVec2, material: &str) -> Option<&DepositSource> {
        self.sources.get(&Self::key(tile, material))
    }

    pub fn source_mut(&mut self, tile: UVec2, material: &str) -> Option<&mut DepositSource> {
        self.sources.get_mut(&Self::key(tile, material))
    }

    pub fn is_empty(&self) -> bool {
        self.sources.is_empty()
    }

    pub fn len(&self) -> usize {
        self.sources.len()
    }

    /// **OPEN A WORKING ON THIS GROUND, or hand back the one already standing there** — the lazy
    /// seeding this module uses instead of a worldgen sweep.
    ///
    /// A deposit nobody has ever worked stands at exactly the tile's capacity, which is a pure
    /// function of the tile — so recording one per land tile per material would be storing a
    /// derivation, twice over, for the whole map.
    ///
    /// `None` where **the ground holds none of this material**, which is the one refusal: absence is
    /// the answer, so there is nothing to open and nothing to work.
    pub fn open(
        &mut self,
        tile: UVec2,
        material: &str,
        ground: &Tile,
        config: &ExtractionConfig,
        ladder: &LadderConfig,
    ) -> Option<&mut DepositSource> {
        let capacity = tile_deposit_capacity(config, material, ground);
        if capacity <= NO_DEPOSIT {
            return None;
        }
        let branch = deposit_branch(config, material)?;
        Some(
            self.sources
                .entry(Self::key(tile, material))
                .or_insert_with(|| {
                    DepositSource::opening(
                        tile,
                        material,
                        capacity,
                        RungStanding::unstarted_on(ladder, branch),
                    )
                }),
        )
    }

    /// Drop a working outright — the seam a restore and a test fixture use.
    pub fn remove(&mut self, tile: UVec2, material: &str) -> Option<DepositSource> {
        self.sources.remove(&Self::key(tile, material))
    }

    /// Insert a working wholesale — the checkpoint restore's seam.
    pub fn insert(&mut self, source: DepositSource) {
        let key = Self::key(source.tile, &source.material);
        self.sources.insert(key, source);
    }
}

/// **WHAT ONE TURN'S WORK ON ONE DEPOSIT PRODUCED** — what [`take_from_deposit`] hands back, so the
/// caller can pay it out and say so.
#[derive(Debug, Clone, PartialEq)]
pub struct DepositTake {
    /// The units taken, in the material's own units. [`DEPOSIT_EMPTY`] when the crew hit the rung's
    /// floor with nothing above it.
    pub taken: f32,
    /// **WHAT THE RUNG COULD STILL HAVE REACHED before this take** — the room the crew was working
    /// in, which is what says whether the source is workable at all.
    pub reachable_before: f32,
    /// The stock as the take left it — what the source now carries. **Renewal has already happened
    /// this turn**, a whole stage earlier ([`renew_deposit`]), so this is the low-water mark the
    /// next turn's growth term will start from.
    pub stock: f32,
}

/// **THE TAKE, THE DRAW-DOWN AND THE RENEWAL, IN THAT ORDER** — one turn of one working, resolved as
/// a pure function of the source, the ground and the ladder so the turn's system and any projection
/// read one model.
///
/// # ⛔ IT DOES NOT RENEW, AND THAT IS THE ONE THING THIS SEAM MUST NOT DO
///
/// **Renewal is [`renew_deposit`]'s, called once per working per turn by [`advance_deposits`]** —
/// the plant web's arrangement exactly (`advance_forage_regrowth` in Logistics, the gather in
/// Population), so the turn's order is **regrow → take**.
///
/// It ran here for one slice, and *"a deposit has no forecast riding a pre-regrowth reading, so
/// there is nothing for the split to serve"* was the wrong reading of what the split is for. **The
/// split is about how often the growth term runs.** This function is called **once per band-row**,
/// so renewal inside it failed in both directions at once:
///
/// - **two bands holding a row on one wood ran the growth term twice in a turn** — `K` bands, `K`×
///   renewal — which undercut *"over-cutting is possible and must stay so"* in exact proportion to
///   how many bands shared a deposit;
/// - **a working no band held a row on never renewed at all**, so an abandoned over-cut wood was
///   frozen at its low-water mark for ever — against the arc's own headline that a wood recovers and
///   rock does not.
///
/// What survives of the old reading is [`DepositTake::reachable_before`], which is still *"the room
/// this turn's crew actually found"* — it is simply found after the pass has grown the stand rather
/// than before.
pub fn take_from_deposit(
    source: &mut DepositSource,
    workers: f32,
    // **What the crew's tools add and what it can carry off** ([`CrewLift`]) — struck by the caller
    // off the crew's own coverage, because the kit and the ledger are the band's and not the
    // deposit's.
    lift: CrewLift,
    escapement: f32,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
) -> DepositTake {
    let capacity = tile_deposit_capacity(config, &source.material, ground);
    let payoff = deposit_payoff(&source.standing, ladder);
    // The ground's own rate, because [`deposit_effective_floor`] lets the crew's floor bind only
    // where the deposit renews.
    let regrowth_rate = tile_deposit_regrowth(config, &source.material, ground);
    let reachable_before =
        deposit_reachable(source.stock, capacity, regrowth_rate, &payoff, escapement);
    let taken = deposit_take(
        workers,
        lift,
        source.stock,
        capacity,
        regrowth_rate,
        &payoff,
        escapement,
    );
    source.stock = (source.stock - taken).max(DEPOSIT_EMPTY);
    // **The floor this row worked to, kept at the deepest across the bands cutting this working** —
    // stamped here rather than by the caller so the take and the reading every readout is composed
    // at can never come from different floors.
    //
    // ⛔ **A CREW OF NOBODY STAMPS NOTHING.** [`DepositSource::last_floor`]'s `None` means *"nobody
    // cut this working this turn"*, and a working raised above its free floor keeps its row through
    // an unstaffing (`source_has_a_meter_at_risk`) — so this seam is reached every turn for a
    // **held but idle** working. Stamping there published a floor no crew ever made, and a
    // `reachable` reduced by it, on a row the player has taken the hands off.
    //
    // **The test is the CREW, not the take.** A crew told to leave the whole stand takes exactly
    // nothing and is nonetheless working the deposit at the floor it was sent with — that is the
    // dial doing its job — so a `taken > 0` guard would drop the one stamp the escapement lever
    // exists to make.
    if workers > NO_HANDS_ON_THE_DEPOSIT {
        source.note_escapement_floor(escapement);
    }
    // **The turn's take, accumulated across the bands cutting this working** — the wire's
    // `actualTake` and the denominator of its runway. `+=` for `upkeep_supplied`'s reason: a shared
    // working is drawn down sequentially, so this is the only place the total exists.
    source.last_take += taken;
    DepositTake {
        taken,
        reachable_before,
        stock: source.stock,
    }
}

/// **ONE TURN OF RENEWAL ON ONE WORKING** — the deposit branches' `forage::regrow_patch`, and the
/// one seam [`advance_deposits`] and any projection share.
///
/// **The ground's own rate, scaled by what the rung bought.** Rock's rate is `0`, so a forestry
/// rung's `regrowth_multiplier` cannot make a quarry renew however it is tuned — the arc's whole
/// arithmetic, applied at the one place the stock grows.
///
/// **It reads the POST-DECAY position**, because `advance_deposits` bleeds before it grows: a
/// working that has slumped off its coppice rung renews at the rate it now stands on, which is what
/// makes an unkept managed wood fall back to an ordinary one rather than keeping its management for
/// free.
pub fn renew_deposit(
    source: &mut DepositSource,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
) {
    let capacity = tile_deposit_capacity(config, &source.material, ground);
    let payoff = deposit_payoff(&source.standing, ladder);
    let rate = tile_deposit_regrowth(config, &source.material, ground) * payoff.regrowth_multiplier;
    source.stock = deposit_regrowth(source.stock, capacity, rate, config.seed_fraction);
}

// **RETIRED: `share_of_take` and the `DepositCrews` alias** — a per-band split of one summed take,
// and the sweep that would have summed the crews.
//
// **The sweep was never built and must not be.** Each band's row takes from the shared stock
// **sequentially**, drawing it down as it goes, which is exactly how `forage_take` divides a patch
// two bands gather: the total can never exceed what the rung could reach, because every take is
// capped by the stock it actually finds. A summed-crew sweep would be a second way to divide one
// number, and the one thing that genuinely had to be per-working — the **growth term** — is
// `advance_deposits`' now (see [`take_from_deposit`]).

/// **THE WORKING A FORECAST STARTS FROM** — the live one when a band has cut it, else one
/// **derived** at the tile's capacity on its branch's free floor, which is `snapshot::deposits`' own
/// rule and what gives a crew put on fresh ground a figure at all. `None` for ground that holds none
/// of the material.
///
/// The one construction the assign-time seed and the compose-sheet query both read, so the two
/// cannot start a projection from different workings.
pub fn projected_working(
    registry: &DepositRegistry,
    tile: UVec2,
    material: &str,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
) -> Option<DepositSource> {
    let capacity = tile_deposit_capacity(config, material, ground);
    if capacity <= NO_DEPOSIT {
        return None;
    }
    let branch = deposit_branch(config, material)?;
    Some(registry.source(tile, material).cloned().unwrap_or_else(|| {
        DepositSource::opening(
            tile,
            material,
            capacity,
            RungStanding::unstarted_on(ladder, branch),
        )
    }))
}

/// ⛔ **ONE WORKING, STEPPED FORWARD A TURN AT A TIME — REGROW FIRST, THEN TAKE.** The deposit web's
/// projection, and the one take formula every forward reading of a working goes through: the
/// assign-time seed's first turn, the local row's steady rate
/// ([`project_realized_deposit`]) and a far working's caravan forecast
/// (`crate::work_party::forecast_extract_caravan`).
///
/// **The turn's own order and the turn's own seams**: [`renew_deposit`] (`advance_deposits`' phase
/// 4, a whole stage before the take) and then [`take_from_deposit`], on a **clone**, so nothing here
/// moves the registry. A forecast is read between turns, when the live stock is the one this turn's
/// take already drew down, so its first step regrows before it takes (`yield-forecast.md` → "A
/// FORECAST REGROWS FIRST").
///
/// The decay pass is not stepped: a projection prices the rung the working stands on today.
#[derive(Debug, Clone)]
pub struct DepositProjection {
    working: DepositSource,
}

impl DepositProjection {
    pub fn new(working: &DepositSource) -> Self {
        Self {
            working: working.clone(),
        }
    }

    /// **One turn at `workers` and `floor`, with the crew's `lift`** — the units taken, or `None`
    /// once the working is **spent**: nothing left to reach on ground that will never renew. A
    /// renewing working is never spent, and a crew of nobody takes nothing while the stand goes on
    /// growing. `lift` is [`take_from_deposit`]'s own term.
    pub fn step(
        &mut self,
        workers: f32,
        lift: CrewLift,
        floor: f32,
        ground: &Tile,
        config: &ExtractionConfig,
        ladder: &LadderConfig,
    ) -> Option<f32> {
        renew_deposit(&mut self.working, ground, config, ladder);
        let outcome = take_from_deposit(
            &mut self.working,
            workers,
            lift,
            floor,
            ground,
            config,
            ladder,
        );
        let renews = tile_deposit_regrowth(config, &self.working.material, ground) > NEVER_RENEWS;
        if !renews && outcome.reachable_before <= DEPOSIT_EMPTY {
            return None;
        }
        Some(outcome.taken)
    }
}

/// **A LOCAL WORKING'S STEADY RATE** — the mean take per turn over `horizon` turns of
/// [`DepositProjection`], at the whole crew, averaged over the turns actually stepped so a quarry
/// worked out inside the horizon is not diluted by dead turns after it is gone (the smooth headline's
/// own rule, `forage::project_realized_forage`). What the compose-sheet query answers for a working
/// inside the apron, where no party is posted. `lift` is the whole crew's, each turn.
#[allow(clippy::too_many_arguments)] // the take's full context
pub fn project_realized_deposit(
    working: &DepositSource,
    workers: f32,
    lift: CrewLift,
    floor: f32,
    ground: &Tile,
    config: &ExtractionConfig,
    ladder: &LadderConfig,
    horizon: u32,
) -> f32 {
    let mut projection = DepositProjection::new(working);
    let takes: Vec<f32> = (0..horizon)
        .map_while(|_| projection.step(workers, lift, floor, ground, config, ladder))
        .collect();
    if takes.is_empty() {
        return DEPOSIT_EMPTY;
    }
    takes.iter().sum::<f32>() / takes.len() as f32
}

/// **THE WORKINGS' DECAY AND THIS TURN'S BILL** — the deposit branches' `routes::advance_roads`,
/// and the half of the standing upkeep that makes neglect **self-limiting**.
///
/// # ⛔ WHY AN UNKEPT WORKING HAS TO SLIDE
///
/// Without it a working's position never falls, so **a quarry is free to hold for ever** — and an
/// improvement that costs nothing to hold cannot weigh on move-or-stay, which is the whole of
/// `docs/plan_standing_upkeep.md`. What the slide buys is that the penalty **shrinks itself**: the
/// position falls, the interpolated demand falls with it, and an abandoned working decays toward
/// costing nothing rather than bleeding a band's roster for ever (§2.7).
///
/// # The three phases, in the order `advance_roads` runs them
///
/// 1. **How short**, off the **stamped** bill — a working nobody billed reads
///    [`crate::intensification::FULLY_SUPPLIED`] and is forgiven — and the neglect run steps or
///    resets on that same reading, so there is no second dial free to disagree with the first.
/// 2. **The bleed**, at the at-risk rung's own rate and past that rung's own grace.
///    `upkeep_decay` owns the `>` that decides whether the penalty is biting.
/// 3. **Clear the payment and re-stamp the bill**, at the **post-decay** position, so the turn that
///    is about to run judges the working as this pass left it.
/// 4. **Renew the stock** ([`renew_deposit`]), at that same post-decay position.
///
/// # ⛔ PHASE 4 IS WHY THE GROWTH TERM IS HERE AND NOT IN THE TAKE
///
/// This pass sweeps **every working exactly once**; the take runs **once per band-row**. Renewal
/// inside the take therefore ran `K` times on a working `K` bands shared, and **never** on one no
/// band held a row on — an abandoned over-cut wood frozen at its low-water mark for ever, against
/// the arc's own headline. It is the plant web's arrangement now, for the plant web's reason.
///
/// # ⛔ IT RUNS ON EVERY WORKING, KEPT OR NOT
///
/// This is the load-bearing half, and it is `bill_and_stock_roads`' lesson: a pass that billed only
/// the workings some band still has a row on would leave an **abandoned** working reading as kept
/// for ever — never arming its counter, never decaying. A working whose band walked out of range is
/// exactly the case the branch's move-or-stay pressure is made of, so it is exactly the case that
/// must decay.
///
/// **It stamps rather than paying**, and the payment is a whole stage later
/// (the `Extract` arm's keeping, inside the labour pass, because the head count it divides is
/// the one the shedding order left). Logistics runs before Population, so the stamp this pass writes
/// is the bill that turn's keepers pay against, and the next Logistics pass judges that pair.
#[allow(clippy::too_many_arguments)] // a Bevy system: one parameter per resource it reads or writes
pub fn advance_deposits(
    mut registry: ResMut<DepositRegistry>,
    ladder: Res<crate::intensification::LadderConfigHandle>,
    extraction: Res<crate::extraction_config::ExtractionConfigHandle>,
    tile_registry: Res<crate::resources::TileRegistry>,
    tiles: bevy::prelude::Query<&Tile>,
    // **WHO HEARS A WORKING SLIP OR GO** — every people with a band holding an `extract` row on it
    // (a working has no owner; its keepers are whoever works it). Optional, like the feed.
    bands: bevy::prelude::Query<(
        &crate::components::BandId,
        &crate::components::PopulationCohort,
        &crate::components::LaborAllocation,
    )>,
    mut event_log: Option<ResMut<crate::resources::CommandEventLog>>,
    tick: Option<Res<crate::resources::SimulationTick>>,
) {
    let ladder = ladder.get();
    let config = extraction.get();
    for source in registry.sources.values_mut() {
        // A working whose tile has gone from the map keeps whatever it was — the same forgiveness
        // `advance_forage_regrowth` gives a synthetic off-map patch, and the only way a harness can
        // build one.
        let Some(ground) = tile_registry
            .index(source.tile.x, source.tile.y)
            .and_then(|entity| tiles.get(entity).ok())
        else {
            continue;
        };
        let measure = deposit_measure(source, ground, &config);
        let basis = deposit_keeping_basis(source, measure, &ladder);
        // ## 1 — how short, and the run of turns it has been short for.
        let shortfall_fraction =
            crate::intensification::upkeep_shortfall_fraction(basis, source.upkeep_supplied);
        if crate::intensification::upkeep_shortfall(basis, source.upkeep_supplied)
            > NO_UPKEEP_DEMAND
        {
            source.neglect_turns = source.neglect_turns.saturating_add(1);
        } else {
            source.neglect_turns = NEGLECT_NONE;
        }
        // ## 2 — the bleed.
        let branch = source.standing.held.branch;
        let at_risk = deposit_at_risk_rung(&source.standing);
        let decay = ladder
            .rung(at_risk)
            .upkeep_decay(shortfall_fraction, source.neglect_turns);
        if decay > crate::intensification::NO_UPKEEP_DECAY {
            let was = source.ladder_position();
            let bled = was - decay;
            source.set_ladder_position(bled, &ladder, branch);
            // **TWO EDGES, TWO IMPORTANCES** (`intensification::rung_decay_edges`).
            let mut edges = crate::intensification::rung_decay_edges(
                &ladder,
                branch,
                was,
                source.ladder_position(),
                |rung| deposit_rung_span(rung.rung_id(), &ladder),
            );
            crate::intensification::settle_achieved_losses(
                &ladder,
                &mut edges,
                &mut source.peak_rung,
            );
            if let Some(log) = event_log.as_deref_mut() {
                if !edges.is_empty() {
                    let candidates: Vec<_> = bands
                        .iter()
                        .filter_map(|(band, cohort, allocation)| {
                            let crew: u32 = allocation
                                .assignments
                                .iter()
                                .filter(|row| {
                                    matches!(
                                        &row.target,
                                        crate::components::LaborTarget::Extract { tile, material, .. }
                                            if *tile == source.tile && *material == source.material
                                    )
                                })
                                .map(|row| row.workers)
                                .sum();
                            let on_the_site = allocation.assignments.iter().any(|row| {
                                matches!(
                                    &row.target,
                                    crate::components::LaborTarget::Extract { tile, material, .. }
                                        if *tile == source.tile && *material == source.material
                                )
                            });
                            on_the_site.then_some((cohort.faction, *band, crew))
                        })
                        .collect();
                    let mut factions: Vec<crate::orders::FactionId> =
                        candidates.iter().map(|(faction, _, _)| *faction).collect();
                    factions.sort_unstable();
                    factions.dedup();
                    for faction in factions {
                        crate::intensification::announce_rung_decay(
                            log,
                            tick.as_deref().map_or(0, |tick| tick.0),
                            faction,
                            crate::intensification::site_band_for(&candidates, faction),
                            &ladder,
                            source.tile,
                            source.ladder_position(),
                            &edges,
                        );
                    }
                }
            }
        }
        // ## 3 — clear the payment and re-stamp, at the position the bleed left. **This turn's
        // take, the blocked cause and the countdown clear with it**, and for the same reason: each
        // is a statement about the turn just resolved, and a stale one would leave an idle working
        // still quoting a runway off a crew that has gone. The countdown and its place in the line
        // clear **together**, which is what makes *"live-queued and still cleared"* mean *"queued
        // since the last pass"*.
        source.upkeep_supplied = NO_UPKEEP_DEMAND;
        source.upkeep_hands = NO_HANDS_ON_THE_DEPOSIT;
        source.upkeep_toe.clear();
        source.last_take = NO_TAKE_THIS_TURN;
        source.last_floor = NOBODY_ASKED_FOR_A_FLOOR;
        source.build_blocked_reason = BuildGate::Open;
        source.build_turns_remaining = None;
        source.build_queue_position = crate::intensification::NOT_IN_ANY_BUILD_QUEUE;
        source.build_pace = None;
        let measure = deposit_measure(source, ground, &config);
        source.upkeep_demanded = Some(deposit_upkeep_demand(source, measure, &ladder));
        // ## 4 — the renewal, once per working, at that same post-decay position.
        renew_deposit(source, ground, &config, &ladder);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::intensification::{NO_DEPOSIT_REACHED, REGROWTH_UNCHANGED, WHOLE_DEPOSIT_REACHED};

    /// **NOBODY TOLD THE CREW TO LEAVE ANYTHING** — the identity of the composed floor's `max`, so a
    /// test about the RUNG's floor alone reads the same arithmetic it read before a player floor
    /// existed. Named rather than written `0.0`, because a bare zero in that argument reads as
    /// *"strip it"* rather than as *"this test is not about the dial"*.
    const NO_CREW_FLOOR: f32 = crate::components::STRIP_IT_BARE;

    /// **THIS DEPOSIT COMES BACK** — the rate a test passes when what it is asserting about is the
    /// crew's floor, which [`deposit_effective_floor`] lets bind only on renewing ground. It is
    /// mixed woodland's shipped rate, named rather than written `0.03` for `NO_CREW_FLOOR`'s reason:
    /// in that argument a bare number reads as tuning rather than as *"and this one regrows"*.
    const A_RENEWING_RATE: f32 = 0.03;

    /// A payoff stated inline, so each test says exactly what rung shape it is asserting about.
    fn payoff(
        yield_per_worker_turn: f32,
        recovery_fraction: f32,
        regrowth_multiplier: f32,
    ) -> RungExtractionPayoff {
        RungExtractionPayoff {
            yield_per_worker_turn,
            recovery_fraction,
            regrowth_multiplier,
        }
    }

    /// A capacity big enough that a single turn's take is a small share of it — the shape a real
    /// rock body has, so the arithmetic under test is not dominated by the floor.
    const A_ROCK_BODY: f32 = 1000.0;
    /// The seed fraction the shipped table uses; stated here so the tests are not reading config.
    const A_SEED: f32 = 0.02;

    /// ⛔ **THE ONE IDEA.** A deposit whose rate is zero never gains a unit, whatever multiplier a
    /// rung applies to it — `0 × anything` is still `0`, and there is no branch anywhere that
    /// checks.
    #[test]
    fn a_rate_of_zero_renews_nothing_at_any_multiplier() {
        for multiplier in [REGROWTH_UNCHANGED, 2.0, 100.0] {
            let grown = deposit_regrowth(
                A_ROCK_BODY / 2.0,
                A_ROCK_BODY,
                NEVER_RENEWS * multiplier,
                A_SEED,
            );
            assert_eq!(
                grown,
                A_ROCK_BODY / 2.0,
                "a quarry must not renew at multiplier {multiplier}"
            );
        }
    }

    /// **A wood recovers, and never past capacity.**
    #[test]
    fn a_wood_climbs_back_and_stops_at_capacity() {
        let capacity = 600.0;
        let mut stock = capacity * 0.25;
        for _ in 0..500 {
            let grown = deposit_regrowth(stock, capacity, 0.03, A_SEED);
            assert!(grown >= stock, "renewal must never take a wood backwards");
            assert!(grown <= capacity, "renewal must never overfill a deposit");
            stock = grown;
        }
        assert!(
            stock > capacity * 0.99,
            "five hundred turns of renewal must refill a wood, reached {stock}"
        );
    }

    /// **A wood cut clean comes back** — the seed term's whole job, and the reason it is inside the
    /// growth term rather than a lift on the stock.
    #[test]
    fn a_wood_taken_to_nothing_still_seeds_itself() {
        let grown = deposit_regrowth(DEPOSIT_EMPTY, 600.0, 0.03, A_SEED);
        assert!(
            grown > DEPOSIT_EMPTY,
            "a cleared wood must regrow from its seed, got {grown}"
        );
    }

    /// **The rung lowers the floor, and that is what raises the reach.**
    #[test]
    fn a_higher_rung_reaches_deeper_into_the_same_deposit() {
        let shallow = payoff(0.4, 0.15, REGROWTH_UNCHANGED);
        let deep = payoff(2.2, 0.85, REGROWTH_UNCHANGED);
        assert!(deposit_floor(A_ROCK_BODY, &deep) < deposit_floor(A_ROCK_BODY, &shallow));
        assert!(
            deposit_reachable(A_ROCK_BODY, A_ROCK_BODY, NEVER_RENEWS, &deep, NO_CREW_FLOOR)
                > deposit_reachable(
                    A_ROCK_BODY,
                    A_ROCK_BODY,
                    NEVER_RENEWS,
                    &shallow,
                    NO_CREW_FLOOR
                )
        );
    }

    /// **The take is capped by the reach, not by the hands** — pile on enough workers to outrun the
    /// rung's whole reach and the take stops at the floor.
    ///
    /// The crew is stated well past the crossing (`1000 × 0.4 = 400` against a reach of `150`)
    /// rather than at it, so the assertion is about the **cap** and not about a boundary a retune of
    /// the shallow rung's rate would move.
    #[test]
    fn the_take_stops_at_the_rungs_floor_however_many_hands_are_on_it() {
        let shallow = payoff(0.4, 0.15, REGROWTH_UNCHANGED);
        let reach = deposit_reachable(
            A_ROCK_BODY,
            A_ROCK_BODY,
            NEVER_RENEWS,
            &shallow,
            NO_CREW_FLOOR,
        );
        assert!(
            1000.0 * shallow.yield_per_worker_turn > reach,
            "fixture: the crew must outrun the reach, or this asserts nothing"
        );
        assert_eq!(
            deposit_take(
                1000.0,
                CrewLift::tools_only(NO_DEPOSIT_GEAR),
                A_ROCK_BODY,
                A_ROCK_BODY,
                NEVER_RENEWS,
                &shallow,
                NO_CREW_FLOOR
            ),
            reach,
            "the rung's floor is the cap, not the crew"
        );
    }

    /// **Over-cutting is reachable** — a wood at its ceiling with the whole deposit in reach loses
    /// stock turn on turn when the crew outpaces the renewal. If this ever fails the renewable half
    /// of the model has quietly become a guarantee.
    #[test]
    fn enough_hands_drive_a_wood_down_turn_on_turn() {
        let capacity = 600.0;
        let felling = payoff(2.0, WHOLE_DEPOSIT_REACHED, REGROWTH_UNCHANGED);
        let mut stock = capacity;
        let mut previous = stock;
        for _ in 0..20 {
            let taken = deposit_take(
                10.0,
                CrewLift::tools_only(NO_DEPOSIT_GEAR),
                stock,
                capacity,
                A_RENEWING_RATE,
                &felling,
                NO_CREW_FLOOR,
            );
            let after = (stock - taken).max(DEPOSIT_EMPTY);
            stock = deposit_regrowth(after, capacity, 0.03 * felling.regrowth_multiplier, A_SEED);
            assert!(stock < previous, "a wood being over-cut must fall");
            previous = stock;
        }
    }

    /// ⛔ **THE RUNG'S FLOOR AND THE CREW'S COMPOSE AS A MAXIMUM — NEVER AS A SUM, NEVER AS TWO
    /// CLAMPS** (issue #650). The one line a future reader is most likely to re-derive wrongly, so
    /// it is asserted from both sides and against the sum.
    ///
    /// `shallow` recovers 0.15, so its own floor strands 85% of the body: a crew told to leave
    /// *half* changes nothing there, and a crew told to leave nearly all of it binds. `deep`
    /// recovers 0.9 and strands a tenth, so the same half-the-body order binds immediately. One
    /// payoff would have shown only one of those.
    ///
    /// It is asserted on **renewing** ground throughout, because that is where the crew's half
    /// participates at all — see [`the_crews_floor_is_dropped_on_a_deposit_that_never_renews`].
    #[test]
    fn the_rungs_floor_and_the_crews_compose_as_a_maximum() {
        let shallow = payoff(0.4, 0.15, REGROWTH_UNCHANGED);
        let deep = payoff(2.2, 0.9, REGROWTH_UNCHANGED);

        // **Below the rung's own floor the dial does nothing** — `max(0.85, 0.5) == 0.85`.
        assert_eq!(
            deposit_effective_floor(A_RENEWING_BODY, A_RENEWING_RATE, &shallow, HALF_THE_BODY),
            deposit_floor(A_RENEWING_BODY, &shallow),
            "a crew asked to leave less than the rung already cannot reach leaves the rung's floor"
        );
        assert_eq!(
            deposit_reachable(
                A_RENEWING_BODY,
                A_RENEWING_BODY,
                A_RENEWING_RATE,
                &shallow,
                HALF_THE_BODY
            ),
            deposit_reachable(
                A_RENEWING_BODY,
                A_RENEWING_BODY,
                A_RENEWING_RATE,
                &shallow,
                NO_CREW_FLOOR
            ),
            "…so the reach is the same number it was before anyone touched the dial"
        );

        // **Above it the crew's binds** — on a rung that reaches nearly the whole body.
        let unbid = deposit_reachable(
            A_RENEWING_BODY,
            A_RENEWING_BODY,
            A_RENEWING_RATE,
            &deep,
            NO_CREW_FLOOR,
        );
        let bid = deposit_reachable(
            A_RENEWING_BODY,
            A_RENEWING_BODY,
            A_RENEWING_RATE,
            &deep,
            HALF_THE_BODY,
        );
        assert!(
            bid < unbid,
            "a crew asked to leave half a body it could nearly all reach must reach less: \
             {bid} against {unbid}"
        );
        assert!(
            bid > DEPOSIT_EMPTY,
            "**LIVENESS**: and it must still reach SOMETHING, or the ordering above would hold \
             for a floor that simply broke the take"
        );

        // ⛔ **AND IT IS NOT A SUM.** `0.85 + 0.5` of a body is 135% of it, which would strand the
        // whole seam on the shallow rung and read as a working nobody can cut.
        assert!(
            deposit_effective_floor(A_RENEWING_BODY, A_RENEWING_RATE, &shallow, HALF_THE_BODY)
                < deposit_floor(A_RENEWING_BODY, &shallow) + HALF_THE_BODY * A_RENEWING_BODY,
            "the two floors must not add"
        );
    }

    /// ⛔ **A FLOOR SENT TO A DEPOSIT THAT NEVER RENEWS DOES NOT BIND** (issue #650) — the arm the
    /// `max` above must NOT take, stated on both branches so the fix's narrowness is the assertion
    /// rather than a claim beside it.
    ///
    /// The escapement floor's job is to protect **regrowth**; a rock body has none, so what the dial
    /// would hold back is stock nobody ever takes. The defect was invisible on
    /// `extraction:gathering`, whose own 0.85 floor swallows the omitted-token default of `0.5` —
    /// and on `extraction:quarry`, whose floor is 0.15, that default **bound above the rung** and
    /// stopped a quarry crew at half a body the readouts had promised 85% of.
    #[test]
    fn the_crews_floor_is_dropped_on_a_deposit_that_never_renews() {
        // The two shipped `extraction` rungs, at their config recovery fractions.
        let gathering = payoff(0.4, 0.15, REGROWTH_UNCHANGED);
        let quarry = payoff(2.2, 0.85, REGROWTH_UNCHANGED);

        // **THE REGRESSION.** A quarry reaches its own 85% whatever the row carried.
        assert_eq!(
            deposit_reachable(
                A_ROCK_BODY,
                A_ROCK_BODY,
                NEVER_RENEWS,
                &quarry,
                DEFAULT_ESCAPEMENT_FLOOR
            ),
            deposit_reachable(
                A_ROCK_BODY,
                A_ROCK_BODY,
                NEVER_RENEWS,
                &quarry,
                NO_CREW_FLOOR
            ),
            "a floor on rock must not bind: the quarry's own 0.15 remainder is its only floor"
        );
        assert!(
            (deposit_effective_floor(A_ROCK_BODY, NEVER_RENEWS, &quarry, DEFAULT_ESCAPEMENT_FLOOR)
                - deposit_floor(A_ROCK_BODY, &quarry))
            .abs()
                < A_ROUNDING,
            "…which is `(1 − 0.85) × capacity`, not `0.5 × capacity`"
        );

        // **AND THE ARM THAT ALWAYS LOOKED RIGHT still does** — gathering's own floor was already
        // higher, so nothing there moves either way and the defect hid behind it.
        assert_eq!(
            deposit_reachable(
                A_ROCK_BODY,
                A_ROCK_BODY,
                NEVER_RENEWS,
                &gathering,
                DEFAULT_ESCAPEMENT_FLOOR
            ),
            deposit_reachable(
                A_ROCK_BODY,
                A_ROCK_BODY,
                NEVER_RENEWS,
                &gathering,
                NO_CREW_FLOOR
            ),
            "a gathering crew was never affected by this floor and still is not"
        );

        // ⛔ **THE BRANCH THE FLOOR WAS BUILT FOR IS UNTOUCHED.** The same order on the same body at
        // a renewing rate still stops the crew at half of it.
        let renewing = deposit_effective_floor(
            A_RENEWING_BODY,
            A_RENEWING_RATE,
            &quarry,
            DEFAULT_ESCAPEMENT_FLOOR,
        );
        assert!(
            (renewing - DEFAULT_ESCAPEMENT_FLOOR * A_RENEWING_BODY).abs() < A_ROUNDING,
            "a wood must still hold back exactly what the crew was told to leave: {renewing}"
        );
    }

    /// The floor an `extract` row carries when the command omitted the token — the value that
    /// exposed the defect, read from the command layer rather than transcribed.
    const DEFAULT_ESCAPEMENT_FLOOR: f32 = crate::components::DEFAULT_ESCAPEMENT_FLOOR;

    /// **Half the body left standing** — a floor below `shallow`'s own (0.85) and above `deep`'s
    /// (0.10), which is what lets one number assert both directions of the maximum.
    const HALF_THE_BODY: f32 = 0.5;

    /// **A BODY OF THE SAME SIZE AS [`A_ROCK_BODY`] THAT COMES BACK** — so the renewing/finite pair
    /// swaps the **rate** and nothing else, which is what makes the difference between them the
    /// assertion.
    const A_RENEWING_BODY: f32 = A_ROCK_BODY;

    /// **A CREW AT A FLOOR DRAWS DOWN TO IT AND THEN TAKES ONLY WHAT GROWS BACK** — the behaviour
    /// the whole feature exists for, walked far enough that the settling is a fact rather than a
    /// first-turn coincidence.
    ///
    /// The crew is stated well past the crossing (`10 × 2.0 = 20` a turn against a room that runs
    /// out in fifteen), so the assertion is about the **floor** and not about a rate a retune would
    /// move.
    #[test]
    fn a_crew_at_a_floor_settles_on_it_and_then_takes_the_regrowth() {
        const CAPACITY: f32 = 600.0;
        const RATE: f32 = 0.03;
        const CREW: u32 = 10;
        let felling = payoff(2.0, WHOLE_DEPOSIT_REACHED, REGROWTH_UNCHANGED);
        let floor_stock = HALF_THE_BODY * CAPACITY;

        let mut stock = CAPACITY;
        let mut last_take = 0.0;
        for turn in 0..60 {
            stock = deposit_regrowth(stock, CAPACITY, RATE, A_SEED);
            let taken = deposit_take(
                CREW as f32,
                CrewLift::tools_only(NO_DEPOSIT_GEAR),
                stock,
                CAPACITY,
                RATE,
                &felling,
                HALF_THE_BODY,
            );
            stock = (stock - taken).max(DEPOSIT_EMPTY);
            assert!(
                stock >= floor_stock - A_ROUNDING,
                "turn {turn}: the crew must never draw below the floor it was given: {stock}"
            );
            last_take = taken;
        }
        assert!(
            (stock - floor_stock).abs() < A_ROUNDING,
            "the stand settles ON the floor rather than above it: {stock} against {floor_stock}"
        );
        // At rest the take IS the regrowth at the floor — `r·fK·(1 − f)`, the sustained yield §2 of
        // `docs/plan_harvest_floor.md` derives, written out rather than borrowed from the code.
        let sustained = RATE * floor_stock * (1.0 - HALF_THE_BODY);
        assert!(
            (last_take - sustained).abs() < A_ROUNDING,
            "…and thereafter it takes exactly what grew back: {last_take} against {sustained}"
        );
        assert!(
            last_take > DEPOSIT_EMPTY,
            "**LIVENESS**: which is a positive number, not a crew that stopped cutting"
        );
    }

    /// These are single-precision products of three config numbers walked sixty times over, so an
    /// exact `==` would be a statement about float layout rather than about the curve.
    const A_ROUNDING: f32 = 1e-2;

    /// **A rung that reaches nothing takes nothing** — the floor's degenerate end, stated so the
    /// arithmetic is pinned at both ends of the interval the config is bounded to.
    #[test]
    fn a_rung_that_reaches_none_of_the_deposit_takes_none_of_it() {
        let none = payoff(5.0, NO_DEPOSIT_REACHED, REGROWTH_UNCHANGED);
        assert_eq!(deposit_floor(A_ROCK_BODY, &none), A_ROCK_BODY);
        assert_eq!(
            deposit_take(
                50.0,
                CrewLift::tools_only(NO_DEPOSIT_GEAR),
                A_ROCK_BODY,
                A_ROCK_BODY,
                NEVER_RENEWS,
                &none,
                NO_CREW_FLOOR
            ),
            DEPOSIT_EMPTY
        );
    }

    /// **A SHARED WORKING IS DRAWN DOWN SEQUENTIALLY, AND THE TOTAL CANNOT EXCEED THE REACH.**
    ///
    /// This replaced `a_shared_working_splits_its_take_by_hands`, which asserted a per-band split of
    /// one summed take. That model was never built and must not be: each band's row takes from the
    /// stock it actually finds, drawing it down as it goes, which is how `forage_take` divides a
    /// patch two bands gather. The invariant that matters is not *"the shares sum to the take"* but
    /// *"the takes cannot sum past what the rung could reach"*, and that falls out of the
    /// arithmetic rather than out of a divider.
    #[test]
    fn the_takes_of_several_bands_cannot_sum_past_what_the_rung_can_reach() {
        let felling = payoff(2.0, WHOLE_DEPOSIT_REACHED, REGROWTH_UNCHANGED);
        let capacity = 30.0;
        let mut stock = capacity;
        let reach = deposit_reachable(stock, capacity, A_RENEWING_RATE, &felling, NO_CREW_FLOOR);
        // Four bands of five, one after another: `4 x 5 x 2.0 = 40` against a reach of 30.
        let mut total = 0.0;
        for _ in 0..4 {
            let taken = deposit_take(
                5.0,
                CrewLift::tools_only(NO_DEPOSIT_GEAR),
                stock,
                capacity,
                A_RENEWING_RATE,
                &felling,
                NO_CREW_FLOOR,
            );
            total += taken;
            stock = (stock - taken).max(DEPOSIT_EMPTY);
        }
        assert!(
            total <= reach + 1e-4,
            "four bands drawing sequentially took {total} of a reach of {reach}"
        );
        assert!(
            total > 0.0 && stock < capacity,
            "**LIVENESS**: they must actually have taken something"
        );
    }

    /// **TAKE GEAR IS AN ADDITION ON TOP OF THE RUNG'S BARE RATE, AND THE REACH STILL CAPS IT**
    /// (#663). Three arms on one felling payoff: a bare crew cuts `workers × rate` exactly as it did
    /// before the term existed; the same crew with two axes' worth of gear cuts that **plus** the
    /// gear and nothing else (never a replacement rate); and a geared crew against a stand with
    /// less reachable than its hands can lift cuts the reach — no more — because the tool never
    /// moves the floor.
    #[test]
    fn take_gear_adds_on_top_of_the_bare_rate_and_the_reach_still_caps_it() {
        const CREW: u32 = 5;
        /// Two equipped workers at the flint axe's `+1.0`.
        const TWO_AXES: f32 = 2.0;
        let felling = payoff(2.0, WHOLE_DEPOSIT_REACHED, REGROWTH_UNCHANGED);
        let capacity = 600.0;
        let bare = deposit_take(
            CREW as f32,
            CrewLift::tools_only(NO_DEPOSIT_GEAR),
            capacity,
            capacity,
            A_RENEWING_RATE,
            &felling,
            NO_CREW_FLOOR,
        );
        assert_eq!(
            bare,
            CREW as f32 * felling.yield_per_worker_turn,
            "zero gear is the bare take, unchanged"
        );
        let geared = deposit_take(
            CREW as f32,
            CrewLift::tools_only(TWO_AXES),
            capacity,
            capacity,
            A_RENEWING_RATE,
            &felling,
            NO_CREW_FLOOR,
        );
        assert_eq!(
            geared,
            bare + TWO_AXES,
            "the gear is added on top, and only it"
        );

        // A stand drawn down to a sliver above its floor: the hands alone out-lift what is left.
        let thin_stock = bare / 2.0;
        let reach = deposit_reachable(
            thin_stock,
            capacity,
            A_RENEWING_RATE,
            &felling,
            NO_CREW_FLOOR,
        );
        assert!(
            reach < bare,
            "fixture: the reach must bind below the bare hands, or this asserts nothing"
        );
        assert_eq!(
            deposit_take(
                CREW as f32,
                CrewLift::tools_only(TWO_AXES),
                thin_stock,
                capacity,
                A_RENEWING_RATE,
                &felling,
                NO_CREW_FLOOR,
            ),
            reach,
            "a tool never reaches past the floor: the geared take is the reach"
        );
    }

    /// **THE TOOLS ARE BILLED FOR THE UNITS THEIR HOLDERS CUT** — `taken × equipped_labor / labor`.
    /// A bare crew bills nothing; a fully equipped crew bills the whole take; a half-axed crew bills
    /// exactly the holders' share of the throughput; and a take capped by the reach is billed the
    /// same share of the smaller number rather than the uncapped one.
    #[test]
    fn the_take_tools_wear_on_the_share_their_holders_cut() {
        const CREW: u32 = 4;
        const AXE: f32 = 1.0;
        let felling = payoff(2.0, WHOLE_DEPOSIT_REACHED, REGROWTH_UNCHANGED);
        let bare_labor = CREW as f32 * felling.yield_per_worker_turn;
        assert_eq!(
            deposit_geared_units(bare_labor, CREW as f32, 0.0, NO_DEPOSIT_GEAR, &felling),
            DEPOSIT_EMPTY,
            "a crew holding nothing wears nothing"
        );
        let full_gear = CREW as f32 * AXE;
        let full_take = bare_labor + full_gear;
        assert!(
            (deposit_geared_units(full_take, CREW as f32, CREW as f32, full_gear, &felling)
                - full_take)
                .abs()
                < 1e-5,
            "a fully equipped crew is billed the whole take"
        );
        // Two of four hold an axe: they lift 2 × (2.0 + 1.0) = 6 of the crew's 8 + 2 = 10.
        let half_gear = 2.0 * AXE;
        let half_take = bare_labor + half_gear;
        let billed = deposit_geared_units(half_take, CREW as f32, 2.0, half_gear, &felling);
        assert!(
            (billed - 6.0).abs() < 1e-5,
            "the holders' share of the throughput: {billed}"
        );
        let capped = deposit_geared_units(half_take / 2.0, CREW as f32, 2.0, half_gear, &felling);
        assert!(
            (capped - billed / 2.0).abs() < 1e-5,
            "a capped take bills the same share of what was actually cut: {capped}"
        );
    }
}
