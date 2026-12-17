//! Depletable forage patches (Intensification §0-ii — "forage parity with hunting").
//!
//! Transposes the herd biomass / logistic-regrowth model (`fauna.rs`) onto worked forage tiles.
//! Every `FoodModuleTag` tile gains a live per-patch `{ biomass, carrying_capacity, ecology_phase }`
//! (`ForagePatch`) held in the authoritative `ForageRegistry` resource, keyed by tile coord.
//!
//! **This is the HUMAN food web** — seeds, nuts, tubers, fruit, shellfish — and its capacity is a
//! property of the **land**: `forage.capacity_by_biome`, a per-biome table over the 37 biomes
//! (`labor_config.json`). Its twin is the *animal* food web, `graze.capacity_by_biome`
//! (`fauna_config.json`, `graze.rs`), and **the two are meant to disagree**: a closed-canopy
//! woodland is rich in mast and poor in pasture, a prairie steppe is the reverse, a silt floodplain
//! is cropland rather than range. *Your best farm is not your best pasture*
//! (`docs/plan_grazing_foundation.md` §1). The `FoodModuleTag` still decides what **kind** of
//! gathering a tile offers (and its `seasonal_weight`); the table decides **how much** is there.
//! Foraging **draws the patch down** (`forage_take`), and `advance_forage_regrowth` regrows it each
//! turn toward `carrying_capacity`. The patch's state round-trips through rollback because the
//! checkpoint carries the whole `ForageRegistry` (`SimState::forage`) — the same way the
//! `HerdRegistry` persists.
//!
//! Unlike a wild herd, a patch uses **pure logistic regrowth** (no Allee / critical-depensation
//! crash) and **never despawns** — plants reseed, so a depleted (feral) patch always recovers. A
//! small **reseed floor** (`forage.reseed_floor_fraction × carrying_capacity`) lifts a fully-depleted
//! patch back to a seed stock before regrowth each turn, so even a patch driven to exactly `0`
//! (Eradicate / f32 underflow / a restored `biomass = 0`) recovers rather than sticking at `0`. The
//! Allee branch of `net_biomass_delta` (via `sustainable_yield`) still sizes the **Sustain** gather
//! ceiling (so a collapsed patch yields no sustainable surplus). Foraging honors the full policy axis
//! (Sustain/Surplus/Deplete/Eradicate — §0-iii, parity with hunting): the `LaborTarget::Forage`
//! policy flows through `advance_labor_allocation` into `forage_take`, and a Deplete gather sells its
//! take as trade goods.
//!
//! **Cultivation** (Phase 1a) is the plant mirror of `fauna.rs`'s corral — an *investment*, not a
//! by-product of gathering (authoritative spec: `core_sim/CLAUDE.md` → Cultivation):
//! - A **Sustain** forage on a **Thriving** patch earns the faction **Cultivation knowledge**
//!   (`CULTIVATION_DISCOVERY_ID`, in the `DiscoveryProgressLedger`) — the gate on the policy below.
//!   Sustain **never** accrues a patch's `cultivation_progress`.
//! - Taming a patch means **queueing the `Cultivate` and staffing the band's `builders` pool**: the
//!   whole pool banks work units toward the `plant:tended` rung's `work_cost` (read off the shared
//!   ladder, `crate::intensification`) while this patch is the **head** of that queue, and the
//!   gatherers beside them carry exactly what they always did — what a Cultivate costs is the people
//!   who are clearing instead (`docs/plan_standing_upkeep.md` §2.5). The `cultivate` command only
//!   **appends the entry** on bands already foraging the tile; it names no crew and claims nothing.
//! - A completed ("tended") patch pays only the band that **tends it** (a Forage assignment worked it
//!   this turn — place-local, in `advance_labor_allocation`) a higher-than-wild yield, **and it is
//!   drawn down while it pays it** — what the rung buys is a faster curve, not an exemption from the
//!   gather (`rung_capacity_gain` / `rung_regrowth_gain`); `advance_cultivation` takes an **untended**
//!   patch **feral** (the ladder position decays back below the tended rung, reverting it to a wild
//!   gather patch).
//!
//! **The Field** (rung 3, slice 5) is the same patch one rung up: `Sow` banks work on the
//! `plant:farm` rung of that same ladder position, and a completed Field is gathered through the
//! very same drawn-down `forage_take` — the tended patch's shape on a richer curve, never a flat
//! managed rate. It needs no *patch* below it: sowing a qualifying tile that spawned none *creates*
//! one (`ForagePatch::sown`), at that tile's own biome capacity.
//!
//! **Where it may be sown is SCARCE, and that is the mechanic** — the tile must be a **gathering
//! site** (the curated `FoodSiteRegistry`) *and* **near fresh water**: rung 3 can move seed but not
//! water, and does not yet work ground its people do not already gather. The `plant:farm` rung's
//! `site_requirement` states it; `rung_site_refusal` + `tile_is_fresh_watered` are the one seam the
//! command, the labor arm and the wire all judge through.
//!
//! **This reversed the earlier rule that Sow "needs no source below it — seed travels", under which
//! any sufficiently fertile, watered tile was a legal target (46 of 4160 on the standard map).** The
//! problem was reach: gathering is itself site-bound, so the only tiles a band works are gathering
//! sites, and ground that qualified on fertility alone could never be occupied to sow. "Seed travels"
//! is now rung 4 (Farm)'s identity — the first rung to drop the gathering-site term, with a fertility
//! floor back in its place. Design: `docs/plan_intensification_ladder.md` §2.

use serde::{Deserialize, Serialize};
use std::{
    borrow::Cow,
    collections::{BTreeMap, HashMap},
};

use bevy::prelude::*;

use crate::{
    components::{take_overdraws, SourceYield, TakeSelection, Tile, VerbId},
    fauna::{
        classify_ecology_phase, escapement_ceiling, floor_reach_band, forecast_source_yield,
        peak_regrowth_between, reseeding_logistic_regrowth, sustainable_yield, EcologyPhase,
        SourceYieldForecast, NO_PASTORAL_YIELD,
    },
    fauna_config::{EcologyConfig, YieldAccounts},
    flora_config::{FloraConfig, FloraShare},
    food::FoodModuleTag,
    intensification::{
        self, interpolate, rung_span, upkeep_shortfall, BuildLeg, CostScale, LadderConfig,
        LadderConfigHandle, RungDef, RungId, RungStanding, RungTrait, RungTraits, SiteRefusal,
        SourceKind, LEG_ALREADY_PAID, NEGLECT_NONE, NO_BUILD_GEAR, NO_CREW_ON_THIS_ACTIVITY,
        NO_RUNG_CREDIT, NO_UPKEEP_DECAY, NO_UPKEEP_DEMAND, RUNG_COST_UNSCALED, RUNG_UNSTARTED,
    },
    labor_config::{ForageLaborConfig, LaborConfigHandle, NO_FORAGE_CAPACITY},
    materials_config::MaterialPayoff,
    orders::FactionId,
    resources::{CommandEventLog, SimulationTick},
    scalar::{scalar_from_f32, Scalar},
};

/// Discovery id for the faction-level **Cultivation** knowledge (Intensification Rung 1b — the
/// earned-knowledge gate on the plant path, `docs/plan_intensification.md` §4b). Knowledge is
/// **earned by doing**: a band Sustain-foraging a Thriving patch accrues this discovery in the
/// per-faction `DiscoveryProgressLedger` (`advance_labor_allocation`), and a patch cannot become a
/// tended crop until the faction knows Cultivation. Declared as a start-profile knowledge tag
/// (`cultivation` → this id in `data/start_profile_knowledge_tags.json`) purely so it is mappable;
/// it is deliberately **not** listed in any start profile's `starting_knowledge_tags`, so no faction
/// starts knowing it. Ids 2001 and 2002 are unassigned.
pub const CULTIVATION_DISCOVERY_ID: u32 = 2003;

/// Discovery id for the faction-level **Seed Selection** knowledge — the plant ladder's **rung-3**
/// gate (`docs/plan_intensification_ladder.md` §2a/§4.3), and the twin of `fauna::PENNING_DISCOVERY_ID`.
///
/// **Earned by practising rung 2**: working a *tended* patch under a stewardship policy teaches it
/// (`RungDef::knowledge_earned`, driven by the `plant:tended` rung's `earns_knowledge`) — you learn
/// to select seed by *farming*, not by gathering wild stands. Like every other ladder knowledge it is
/// declared as a start-profile knowledge tag (`seed_selection` → this id in
/// `data/start_profile_knowledge_tags.json`) purely so it is mappable, and is deliberately **not**
/// listed in any start profile's `starting_knowledge_tags` — nothing on the ladder is start-granted.
///
/// **Its consumer landed in slice 5**: it gates the `Sow` verb (the `plant:farm` rung's
/// `unlock_knowledge`), so a faction may only place a Field once it has learned to select seed by
/// farming. Earned in slice 4, spent here — a knowledge you accumulate before its verb exists is
/// exactly the "practice paces the ladder" model. Next free id after `herding` (2004).
pub const SEED_SELECTION_DISCOVERY_ID: u32 = 2005;

/// **The discovery id of `worked_land`** (`start_profile_knowledge_tags.json`) - taught by working a
/// Farm, and the key of the Farm rung's `site_relaxations`: holding it lets a `sow` go on fertile,
/// watered ground that is not a gathering site.
pub const WORKED_LAND_DISCOVERY_ID: u32 = 2022;

/// **The gather season of a tile with no `FoodModuleTag`** — i.e. no wild gather at all: the season
/// scales a forager's *throughput* (`forage_per_worker_biomass`), so a zero here means no worker can
/// gather anything there, which is exactly right for ground the wild put no food site on.
///
/// It became a reachable reading in slice 5: `Sow` places a Field on any ground the `plant:farm`
/// rung's `site_requirement` accepts — module or not — so a patch may now stand on a tile with no
/// module. **A Field reads this weight like every rung beneath it**: §4.10 retired the seasonless
/// managed harvest (see the `MANAGED_HARVEST_SEASON` gravestone below), so a rung buys a richer
/// curve, never an exemption from the season. Shared by the Forage labor arm, the assign-time yield
/// seed and the snapshot forecast, so all three read the same "no season" answer.
pub const NO_FORAGE_SEASON: f32 = 0.0;

// **RETIRED: `MANAGED_HARVEST_SEASON`** — full weight, always, because a Field's crop stood where
// you planted it and its harvest was seasonless. It is gathered like every other plant rung now, so
// it reads the tile's own `seasonal_weight` with everything else.

/// A live depletable forage patch on a `FoodModuleTag` tile. Mirrors the herd biomass model's
/// ecology subset, including cultivation (`cultivation_progress`/`owner`) — the plant analog of a
/// herd's domestication (Phase 1a).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ForagePatch {
    /// Tile the patch sits on (its registry key).
    pub tile: UVec2,
    /// Live gatherable stock, drawn down by `forage_take`, regrown by `advance_forage_regrowth`.
    pub biomass: f32,
    /// Per-patch carrying cap that biomass regrows toward — **the tile's**, seeded from
    /// `forage.capacity_by_biome[terrain]` (the human food web's per-biome table), never a global
    /// constant. The exact counterpart of `GrazePatch::carrying_capacity`.
    pub carrying_capacity: f32,
    /// Coarse health band (Thriving/Stressed/Collapsing), recomputed each turn from biomass vs
    /// `carrying_capacity`. Lights the client over-forage readout the same way herds do.
    pub ecology_phase: EcologyPhase,
    /// **HOW FAR UP ITS BRANCH THIS PATCH HAS BEEN WORKED, in cumulative work units** — the plant
    /// web's **one** meter (`docs/plan_standing_upkeep.md` §2.8). `plant:tended` runs `0 → 50` and
    /// `plant:farm` `50 → 140`, each rung's span being its own `build.work_cost`, so a position of
    /// `60` is a whole tended patch plus a Field one ninetieth of the way up.
    ///
    /// # IT REPLACED TWO METERS, AND THE STATE THAT ALLOWED IS WHY
    ///
    /// `cultivation_progress` + `field_progress` were **independent**, so *"Field at 1% while
    /// Cultivation reads 99%"* was representable and had to be policed by rules that missed it. Here
    /// it cannot be written down: a Field's range begins where the tended rung's ends. **Decay eats
    /// from the top for free** — a Field at 10% decaying is this number falling `57.5 → 50`, reaching
    /// the tended rung's range only once the Field is wholly gone — which is *"if Sow is above 0%,
    /// cultivation can never decrease"* as arithmetic rather than as an invariant somebody enforces.
    ///
    /// # ⛔ PRIVATE, AND THAT IS THE MECHANISM RATHER THAN A STYLE CHOICE
    ///
    /// [`Self::standing`] is derived from it and is what the ladder-free predicates and every rate
    /// seam read. A public field would let a caller move one without the other, and this arc has
    /// already shipped three defects of exactly that shape. **The only way to move it is
    /// [`Self::set_ladder_position`]**, which takes the ladder and writes both together, so drift is
    /// unrepresentable rather than merely discouraged.
    ladder_position: f32,
    /// **WHERE THIS PATCH STANDS — DERIVED, AND RE-STAMPED ON EVERY WRITE TO
    /// [`Self::ladder_position`]** ([`RungStanding`]).
    ///
    /// **It is stored rather than resolved on demand because the readers hold no config.**
    /// `is_cultivated()` has ~a hundred call sites all over the plant web, and the rate seams run on
    /// paths that carry no `LadderConfig` — which is exactly why the retired `standing_rung` was
    /// written ladder-free in the first place. Stamping is what lets the predicates keep their
    /// signatures while the *boundaries* they test come from live config.
    ///
    /// It is not a cache anyone may refresh: there is one writer, and it writes the pair.
    standing: RungStanding,
    /// **WHAT THE `plant:farm` RUNG COSTS ON THIS GROUND**, as a multiple of the rung's declared
    /// `work_cost` — this patch's own entry in the ladder's one per-source price list
    /// ([`RungStanding::at`]'s `cost_at`), and the exact plant twin of `Herd::taming_cost_multiplier`
    /// (`docs/plan_standing_upkeep.md` §4.15). A Sow is priced by how much of the tile it has to
    /// **replace** ([`field_cost_multiplier_at_share`]).
    ///
    /// # ⛔ `None` IS "THE FIELD LEG HAS NOT STARTED", AND THE PRICE IS THEN A QUOTE
    ///
    /// It is stamped once, at the moment work first lands on the Field rung, and held for the whole
    /// of that leg ([`Self::price_field_rung`]); it is cleared again if the position ever falls back
    /// to the rung's base ([`Self::set_ladder_position`]). So `Some` ⟺ *this patch has Field work
    /// banked at a price somebody was quoted*, and while it is `None` the width of the Field rung
    /// cannot affect anything the patch derives — the position is at or below the rung's base, so
    /// [`Self::standing`] and [`patch_rung_work_done`] answer the same at any multiplier.
    ///
    /// **Every forward-looking quote resolves the live measure instead** ([`patch_field_cost_multiplier`]),
    /// which is what lets a compose sheet price a Sow before the player commits — and what makes a
    /// two-leg Sow re-quote its Field leg after the Cultivate leg has weeded the ground under it.
    ///
    /// # ⛔ AND IT IS MEASURED ONCE PER LEG RATHER THAN LIVE
    ///
    /// The basket **interpolates across the rung being raised** ([`patch_composition`]), so a Sow
    /// raises its own crop's share continuously as it proceeds: a live price would shrink the
    /// remaining work as the work was done — a self-accelerating job — and it would turn §4.6b's
    /// chained finish date from an exact construction into an estimate that drifts.
    field_cost_multiplier: Option<f32>,
    /// **How many more turns a build on this patch needs, at the crew, floor and kit that worked it
    /// this turn** — stamped by the labor arm and published as
    /// `ForagePatchState.buildTurnsRemaining`.
    ///
    /// **It is a PROJECTION when nothing is being built**, and that is the field's point: with a verb
    /// in flight it is [`crate::intensification::build_turns_remaining`] on the running meter, and
    /// with none it is [`crate::intensification::LadderConfig::projected_build_turns`] on the rung
    /// this patch would climb **next**, so the compose sheet can quote the job before the player
    /// commits. Same rule as `HerdTelemetryState.penUpkeep`: always meaningful, never
    /// zero-because-not-started.
    ///
    /// `None` = **no estimate**, and it means there genuinely is no answer: the patch is a Field (the
    /// top of the plant ladder, nothing left to build), the next rung's own site/knowledge/species
    /// gates refuse it for this faction, or the crew produced nothing this turn and a running build is
    /// stalled. **The client cannot compute any of it** (it holds neither the crew's output, nor the
    /// floor multiplier, nor the kit), which is why the sim answers — the `penFeedUpkeep` discipline.
    ///
    /// Transient per-turn scratch on the same one-turn cycle as [`Self::upkeep_supplied`]: written
    /// in Population, cleared by `advance_cultivation` in the *next* turn's Logistics, so the value
    /// the Snapshot stage captures is always the turn's own. `None` is the wire's
    /// [`sim_schema::NO_BUILD_TURNS_ESTIMATE`], [`crate::intensification::BuildTurns::Holding`] its
    /// [`sim_schema::BUILD_METER_HOLDS`] and [`crate::intensification::BuildTurns::Rotting`] its
    /// [`sim_schema::BUILD_METER_ROTS`] — three negatives, three facts, because *"there is no
    /// answer"*, *"the meter is standing still"* and *"the meter is going backwards"* are not the
    /// same thing to a player who has already committed a crew.
    pub build_turns_remaining: Option<crate::intensification::BuildTurns>,
    /// **What the crew's TOOLS ADD to this patch's running build, per turn**, in work units —
    /// [`crate::intensification::gear_work_supply`] over the pool, published as
    /// `ForagePatchState.buildWorkFromGear` so a readout can say *"your hoes: +9 work a turn"*
    /// against a price that does not move under it.
    ///
    /// **It is an ADDEND on the pool's output, never a deduction from the job**
    /// (`docs/plan_standing_upkeep.md` §4.8) — `work_cost` is the same pile with hoes and without.
    ///
    /// [`crate::intensification::NO_BUILD_GEAR`] when no build is in flight or the crew carries
    /// nothing that helps — a pool sent out bare, or one carrying the animal web's `hurdles`, whose
    /// `build_work` names the branch it serves. Transient per-turn scratch on
    /// [`Self::build_turns_remaining`]'s cycle, and for its reason: the kit is re-read every turn, so
    /// no state may record *"this build was geared"*.
    pub build_work_from_gear: f32,
    /// **THE ESTIMATE-PASS STAMP** — `ESTIMATE_PASS_RAN` (`systems::labor`) once the estimate
    /// pass has dated a declared build on this source this turn, else
    /// [`crate::intensification::NOT_IN_ANY_BUILD_QUEUE`] (`-1`, the neutral). It is what separates
    /// "no pass has run for this build yet" from "the pass ran and had no number"
    /// (`docs/plan_standing_upkeep.md` §4.6b).
    ///
    /// **It rides the same winner as [`Self::build_turns_remaining`] and
    /// [`Self::build_work_from_gear`]** — the three are read as one set, so a date from one band
    /// beside another band's stamp would be two answers pretending to be one.
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_queue_position: i32,
    /// **WHY THE BAND'S BUILDERS ARE STUCK ON THIS SOURCE** — the conjunct of the rung's own gate
    /// that refused ([`crate::intensification::BuildGate`]), or [`crate::intensification::BuildGate::Open`]
    /// (wire key `""`) whenever this source is not a blocked build
    /// (`docs/plan_standing_upkeep.md` §4.6b).
    ///
    /// **It exists because [`crate::intensification::BuildTurns::Blocked`] states only THAT the
    /// queue is stuck.** The measured playtest sat on a blocked Tame for turns, fixing the one cause
    /// a surface happened to name while the real refusal — the herd below its escapement floor —
    /// went unmentioned by every surface in the game. The sim decides `eligible`, so the sim says
    /// why; a client re-deriving it would be a second producer of one verdict.
    ///
    /// **It rides the same winner as [`Self::build_turns_remaining`]** and is **carried down the
    /// queue** with the sentinel: everything behind a blocked head is stuck for the head's reason.
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_blocked_reason: crate::intensification::BuildGate,
    /// **WHERE THE QUEUED ENTRY IS TAKING THIS SOURCE** — the destination rung, `None` when no band
    /// has queued it (`docs/plan_standing_upkeep.md` §2.8). The entry retires when the source reaches
    /// this rung's **top**, not when an intermediate rung fills.
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_destination: Option<crate::intensification::RungId>,
    /// **THE LEGS THE ENTRY STILL HAS TO LAY**, in climb order, first-incomplete first, each with its
    /// own **chained** turns ([`crate::intensification::BuildLeg`] plus the chain the publish pass
    /// stamps). Empty when the source is not queued, or has already arrived.
    ///
    /// Transient per-turn scratch on [`Self::build_turns_remaining`]'s cycle, and for its reason.
    pub build_legs: Vec<crate::intensification::PublishedBuildLeg>,

    /// **The named plant this patch is COMMITTED to** — a `flora_config.json` species key, or `None`
    /// for the **wild mixed basket** (`docs/plan_flora_roster.md` §4.2/§4.3). Stored as the config
    /// key rather than the display name because the key is what `FloraConfig::species` and
    /// `FloraShare::species` are keyed by; the animal side stores a display name on `Herd::species`
    /// only because *its* roster is looked up that way.
    ///
    /// **Set on the first turn a crew works this patch under `Cultivate` or `Sow`** (the assignment's
    /// selection, or the highest-share species in this tile's basket that the rung's
    /// `cultivation_ceiling` permits), and fixed from then on. **Cleared when both improvement meters
    /// lapse to zero** ([`ForagePatch::reconcile_owner`]) — a patch that has gone fully feral is a
    /// wild stand again, and a wild stand is the whole basket.
    ///
    /// What the commitment *does* is two things and only two ([`patch_composition`] /
    /// [`patch_provisions_per_biomass`]): it **reweights** the tile's basket toward this one plant
    /// (weeding at rung 2, planting at rung 3 — the tile's `K` never moves, because the land owns
    /// it), and it changes how well biomass **converts** in every account (the tended rung's
    /// `tended_conversion_gain`, on this species' term alone). **Both come on gradually**, at the
    /// fraction of the rung the crew has actually raised: half a sown field is half the crop's
    /// share, and the volunteers it displaces fade rather than vanish.
    pub species: Option<String>,
    /// Faction tending/owning this patch (`Some` iff either improvement meter is `> 0`).
    pub owner: Option<FactionId>,
    /// **The band whose work last advanced this patch's build meter** — set by the labor pass beside
    /// the owner, cleared with it ([`Self::reconcile_owner`]). The owner is a people; this is the band,
    /// so a foreign build can be named *"Netherford, Lothari cultivating"*.
    pub builder_band: Option<crate::components::BandId>,
    /// **How many consecutive turns this patch's standing upkeep has gone unmet** — the counter
    /// `advance_cultivation` gates the feral bleed on. Reset to [`NEGLECT_NONE`] on any turn the
    /// keepers met the demand ([`Self::upkeep_supplied`] covers the at-risk rung's
    /// [`RungDef::upkeep_demand`]); incremented on every turn they did not. The bleed applies only
    /// while this exceeds that rung's [`crate::intensification::RungUpkeep::grace_turns`], so a crew
    /// may be away for a few turns — re-tasked, raided, following a herd — without the patch starting
    /// to revert.
    ///
    /// **It counts SHORTFALL turns, not un-worked ones, and that is the behavioural headline of
    /// `docs/plan_standing_upkeep.md` §2.4.** The retired `tended_this_turn` flag was set by *any*
    /// crew on the tile, so a patch somebody was **gathering** was spared for free — holding an
    /// improvement cost nothing as long as you were taking from it. Holding is its own allocation
    /// now: a patch being gathered but not *maintained* has an unmet demand and does start to revert.
    ///
    /// **The requirement stays per-SOURCE, not per-band** (the keepers of every band on the tile sum
    /// into one [`Self::upkeep_supplied`]), but it is no longer **binary**: half the hands a patch
    /// needs is half a shortfall and bleeds at half rate, which is precisely what the flag could not
    /// express.
    ///
    /// Rides the checkpoint with the rest of the registry, so a rollback rewinds the grace along with
    /// the meter it protects — otherwise a restore could hand a patch a fresh grace it had already
    /// spent.
    pub neglect_turns: u16,
    /// **THE HIGHEST RUNG ACHIEVED SINCE THE POSITION LAST STOOD AT ITS BASE** — raised the turn a
    /// rung completes, lowered when that rung is lost. A loss is announced only for a rung at or
    /// below it: a part-built meter rotting to empty was never had, so it is not "lost"
    /// (`intensification::settle_achieved_losses`). `None` = nothing above the branch's root.
    pub peak_rung: Option<crate::intensification::RungId>,
    /// **WHAT THE AT-RISK METER'S OWN CREW SUPPLIED THIS TURN**, in work units — the **keepers**
    /// once that rung is built and the **builders** while it is not
    /// ([`patch_upkeep_supply`], `docs/plan_standing_upkeep.md` §2.4), stamped by the labor arm that
    /// resolved it.
    ///
    /// **It is the ONE stored fact of the upkeep**, and the reason is that it is the only one a crew
    /// authors: the demand is the at-risk rung's ([`patch_unwinding_rung`]) and the shortfall is the
    /// difference, so both are derived wherever they are needed rather than stored twice and left to
    /// drift. It rides the same one-turn cycle as [`Self::build_turns_remaining`] — written in
    /// Population, read and cleared by `advance_cultivation` in the *next* turn's Logistics — which
    /// is exactly the carry-across-turns signal the retired `tended_this_turn` flag was, and it
    /// survives a rollback for the same reason (the checkpoint clones the whole `ForageRegistry`), so
    /// the first post-restore decay pass does not bleed a patch whose keepers are still on it.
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
    /// **WHAT THE STAND WAS BEFORE THIS TURN'S REGROWTH** — the plant twin of
    /// `Herd::biomass_before_regrowth`, re-stamped at the top of every `regrow_patch` so it is never
    /// more than one turn old. Sim-side only; the take's growth-share backstop is its one reader.
    pub biomass_before_regrowth: f32,
    /// **THE BILL THIS PATCH'S KEEPERS WERE HANDED** — the demand [`patch_upkeep_demand`] answered
    /// when [`Self::upkeep_supplied`] was stamped, and `None` on a turn nobody answered for the
    /// source at all.
    ///
    /// # ⛔ IT EXISTS BECAUSE THE DEMAND MOVES NOW, AND A LAGGED SUPPLY AGAINST A MOVING BILL IS
    /// PERMANENTLY SHORT
    ///
    /// The supply is stamped in **Population** and judged by the **next** Logistics pass, and while
    /// the demand was the rung's flat rate that carry was exact. Interpolation makes it a moving
    /// target: a build banks work between the stamp and the judgement, so the demand the pass reads
    /// is always a little above the one the keepers were asked to cover. Measured on a three-entry
    /// build declared with its keeping fully staffed, that gap bled **~0.03 work a turn**
    /// off the very meter it was funding — a permanent shortfall on a correctly-played band, which
    /// also re-armed `neglect_turns` every turn and left the wire counting down a grace that could
    /// never reset.
    ///
    /// So the pass judges the **bill that was issued**, not the one that has since risen. `None`
    /// means no band answered for this source this turn — an abandoned patch — and the live demand
    /// is then the honest basis, because the whole of it went unmet.
    ///
    /// # ⛔ THE FIRST BAND TO REACH THE SOURCE WRITES IT, AND NOBODY OVERWRITES IT
    ///
    /// The demand is per-source, but that does **not** make it safe for every band to assign the
    /// same number: the position it interpolates on moves *between* band visits, because each
    /// band's build accrual runs inside its own arm. Every band's keeping share, meanwhile, was
    /// split from the pool **before** the loop, at the position as it stood then — so a later
    /// band's stamp is a bill nobody was handed, and two bands on one patch (one keeping it, one
    /// building it) judged a correctly-staffed keeping short in one of the two visit orders. The
    /// shares are struck at the pre-accrual position, so the bill is too.
    ///
    /// Transient per-turn scratch on [`Self::upkeep_supplied`]'s exact cycle, and for its reason.
    pub upkeep_demanded: Option<f32>,
    /// **THE MATERIAL HALF OF THE SAME STAMPED BILL**, per material id, in that material's own units
    /// per turn (`docs/plan_standing_upkeep.md` §2.7).
    ///
    /// ⛔ **IT NEEDS THE STAMP FOR EXACTLY [`Self::upkeep_demanded`]'S REASON.** The material demand
    /// interpolates on the same position the work demand does, and it is carried across the same
    /// Population→Logistics boundary, so a re-derived live value would judge the settled supply
    /// against a bill nobody was handed — the *"a fully-staffed band bleeds ~0.03 work/turn for
    /// ever while re-arming its grace every turn"* defect, restated in a second currency.
    ///
    /// **First write wins**, on the work stamp's own rule and for its own reason: several bands may
    /// answer for one source and every share was struck at the pre-accrual position.
    ///
    /// An **empty** map on a source that was answered for is a real reading — the rung eats no
    /// material — and is not the same as `upkeep_materials_demanded` being untouched, which is what
    /// [`Self::upkeep_demanded`]'s `None` says beside it.
    pub upkeep_materials_demanded: BTreeMap<String, f32>,
    /// **WHAT THE BAND'S STORE ACTUALLY PAID TOWARD THAT BILL**, per material id — the material twin
    /// of [`Self::upkeep_supplied`], stamped by the settlement in the labor pass and cleared by
    /// `advance_cultivation` on the same cycle.
    ///
    /// It **accumulates** across the bands working the source, exactly as the work supply does: the
    /// demand is per-source, so two bands may each pay part of it.
    pub upkeep_materials_supplied: BTreeMap<String, f32>,
    // **RETIRED before it shipped: `ForagePatch::repair_verb`** — a per-turn flag stamped on the edge a
    // completed meter fell below its cost, so the labor arm could re-stamp the rung's verb.
    //
    // **The verb is DERIVED from the meter now** ([`patch_build_verb`]), so there is no edge to catch and
    // nothing to re-stamp: a meter carrying progress *is* the declaration. An edge-triggered write would
    // have been a second authority beside the meter, and the two could disagree the moment anything else
    // touched a build.
}

// **RETIRED: `ForagePatch::maintain` / `Herd::maintain`** — a per-source boolean the player toggled
// to stop paying a standing upkeep.
//
// It answered *"is this being kept"* beside a crew that answered *"by how many hands"*, and the two
// could disagree: a source maintained by nobody and a source deliberately written off are the same
// state, said twice. **`LaborAssignment::maintain_workers == 0` is the whole of "stop maintaining
// this"** now (`docs/plan_standing_upkeep.md` §2.2), and it lives with the band that would have
// supplied the hands rather than on the ground they stand on.

/// **WHICH RUNG THIS PATCH IS BUILDING** — derived from its meters, with the player's declaration
/// answering only for a meter that is at zero.
///
/// # THE METER IS THE DECLARATION
///
/// | meter | state | who declares |
/// |---|---|---|
/// | **zero** | nothing in flight | **the player** — a wild patch could climb to tended *or* be sown, and the sim cannot guess |
/// | **between zero and its cost** | building that rung, **implied** | nobody — the progress banked on it *is* the answer |
/// | **at its cost** | maintaining | nobody |
///
/// **Per METER, not per source**: a completed tended patch the player wants to sow is still a
/// declaration, because its field meter is at zero.
///
/// # WHAT THIS FIXED
///
/// `RungDef::build_accrual` banks nothing unless the rung's verb is in flight, and completion cleared
/// the stored verb — so a completed rung that eroded back below its cost re-entered the *building*
/// state with nothing set, accrued nothing, and could not be repaired until the player re-issued
/// `cultivate`/`sow`. They never withdrew that intent. **A player who has paid for a rung and watched
/// it slip adds hands, not a command.**
///
/// # AND IT RETIRED `abandon_improvement`
///
/// That command existed to let a player walk away from a 25-turn commitment while the *verb* was the
/// commitment. A command that cleared a *derived* value would either do nothing or fight the
/// derivation, and there is no stored authority left for it to clear. **The undo is its own verb
/// now**: `unqueue <faction> <source…>` withdraws the declaration and leaves the row, the take crew,
/// the kit and the meter alone, and `abandon` puts the whole holding down
/// (`docs/plan_standing_upkeep.md` §2.5).
///
/// **The declaration is honoured only at a zero meter**, which is what makes a spent one inert: once
/// the first accrual lands, the meter answers and the stale declaration is filtered out here rather
/// than having to be cleaned up somewhere.
pub fn patch_build_rung(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    declared: Option<RungId>,
) -> Option<RungId> {
    // **THE RUNG BEING RAISED IS THE FLOOR OF THE ANSWER.** `None` at the top of the branch: a Field
    // has nothing above it, so a `Cultivate` declared on one is dead rather than stalled - the case
    // that used to need the retired "nothing left to build" test.
    let raising = patch.standing().raising?;

    // **A LIVE DECLARATION NAMES THE JOB, and it may name a rung ABOVE the one in flight.** A `sow`
    // on untended ground is the player asking for a Field: the crew works toward `plant:farm` and
    // the position climbs the tended rung's range on the way, so the Field's own work still cannot
    // exist without that ground under it (`docs/plan_standing_upkeep.md` §2.8, rule 1's *outcome*).
    //
    // **The kit is the SOW's, and that is the deliberate departure from rule 1's argument.** Rule 1
    // reasons that a Sow's work must not implicitly finish the clearing beneath, because the two jobs
    // want different tools. Deriving `Cultivate` there would honour the tool and **dead-end the rung**:
    // `Sow` is the create-from-nothing verb, its accrual deliberately carries no work predicate
    // (bare ground stands below every floor by construction), and the Cultivate arm's gate does carry
    // one - so a bare-ground Sow would bank nothing, for ever, with the declared build live. The whole
    // capability rung 3 exists for would go. The kit question is left open rather than answered by
    // making the verb unusable.
    //
    // A declaration **below** the rung in flight is dead - a `Cultivate` on ground already tended -
    // which is the state the retired two-meter form could not tell apart from a stalled one.
    if let Some(target) = declared {
        if ladder.at_or_above(target, raising) {
            return Some(target);
        }
    }

    // **WITH NO USABLE DECLARATION THE METER ANSWERS FOR ITSELF** - work banked on the rung in
    // flight *is* the statement that this rung is being raised, which is what lets a player who has
    // watched a rung slip add hands rather than a command. Nothing banked and nothing declared is a
    // live entry that has simply not started, and answers `None`.
    (patch.standing().credit > NO_RUNG_CREDIT).then_some(raising)
}

/// **THE VERB OF THE RUNG BEING RAISED** - [`patch_build_rung`] spelled as the verb the rung
/// declares, for the readouts that name it. `None` when no rung is in flight or the rung has no verb.
pub fn patch_build_verb(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    declared: Option<RungId>,
) -> Option<VerbId> {
    patch_build_rung(patch, ladder, declared).and_then(|rung| ladder.rung(rung).verb_id())
}

/// **IS THE RUNG THIS DECLARED BUILD DECLARED ALREADY STANDING?** - the test that retires a **dead**
/// entry (`docs/plan_standing_upkeep.md` §2.5), and the plant twin of
/// `fauna::herd_rung_already_built`.
///
/// # IT IS THE STANDING, AND THERE IS NO LONGER A SECOND READING TO DISAGREE WITH
///
/// It used to ask the *meter's fullness* while the player-facing gate asked the *retention bar*, and
/// the gap between them was a rung the builders were legitimately repairing. The bar is deleted
/// (`docs/plan_standing_upkeep.md` §2.8), so *achieved* and *its meter is full* are one fact again:
/// `held` is at or above the declared rung.
///
/// # AND IT IS EMPHATICALLY NOT "THE DERIVED VERB IS `None`"
///
/// [`patch_build_rung`] also answers `None` for a source with nothing banked and nothing declared -
/// a live entry that has simply not started - so retiring on that would drop an entry the turn the
/// player made it.
pub fn patch_rung_already_built(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    declared: RungId,
) -> bool {
    // A rung the animal web owns can never stand on ground; `at_or_above` answers `false` across
    // branches, so the cross-web case needs no arm of its own.
    ladder.at_or_above(patch.standing().held, declared)
}

/// **WHERE A BUILD METER LANDS THIS TURN** — what was banked plus what the crew produced, capped at
/// the job's own cost so a pool that out-produces the remainder finishes at exactly `1.0` rather than
/// overshooting it (`build_fraction` clamps for display, but a stored meter above its cost would make
/// the `*WorkDone` / `*WorkCost` pair on the wire read as more than the whole job).
///
// **RETIRED: `banked_or_paid_off(banked, cost, effective_cost)`** — *"crossing the **effective** bar
// sets the meter to the RAW cost"*, the jump that reconciled a tooled bar with the untooled cost the
// four completion predicates compare against.
//
// **A JOB'S WORK REQUIREMENT NEVER CHANGES** (`docs/plan_standing_upkeep.md` §4.8): a kit raises what
// a builder delivers per turn, so there is one bar, it is the stamped cost, and there is nothing to
// reconcile. The jump was honest under the old model — those units really were worked, by the tool —
// but it existed only because the tool was allowed to pre-pay part of the pile.
pub(crate) fn banked_up_to_cost(banked: f32, cost: f32) -> f32 {
    banked.min(cost)
}

impl ForagePatch {
    /// A fresh patch at full biomass (= carrying capacity). Phase is `Thriving` until refreshed
    /// against the ecology config.
    pub fn new(tile: UVec2, carrying_capacity: f32, root: RungStanding) -> Self {
        Self {
            tile,
            biomass: carrying_capacity,
            // A stand that has never regrown reads a sane pre-regrowth value, the herd's rule.
            biomass_before_regrowth: carrying_capacity,
            carrying_capacity,
            ecology_phase: EcologyPhase::Thriving,
            ladder_position: RUNG_UNSTARTED,
            // The pair is written together here as everywhere else - `root` is the walk's own
            // answer for a position of zero ([`RungStanding::unstarted_on`]), handed in by the code
            // that has the ladder.
            standing: root,
            // **Unquoted, which is not the same as unscaled**: the Field leg has not started, so
            // every forward-looking price is the live measure and nothing this patch derives can
            // depend on the Field rung's width yet.
            field_cost_multiplier: None,
            build_turns_remaining: None,
            build_work_from_gear: NO_BUILD_GEAR,
            build_queue_position: crate::intensification::NOT_IN_ANY_BUILD_QUEUE,
            build_blocked_reason: crate::intensification::BuildGate::Open,
            build_destination: None,
            build_legs: Vec::new(),
            species: None,
            owner: None,
            builder_band: None,
            neglect_turns: NEGLECT_NONE,
            peak_rung: None,
            upkeep_supplied: NO_UPKEEP_DEMAND,
            upkeep_hands: crate::fauna::NO_HANDS,
            upkeep_toe: Vec::new(),
            upkeep_demanded: None,
            upkeep_materials_demanded: BTreeMap::new(),
            upkeep_materials_supplied: BTreeMap::new(),
        }
    }

    /// **A patch a crew has just put seed into** — the plant rung-3 verb's create-from-nothing case
    /// (the `sow` verb on hospitable ground that carried no forage site at all,
    /// `docs/plan_intensification_ladder.md` §2). It is an ordinary patch from this moment on: same
    /// biomass model, same **tile** capacity (`tile_forage_capacity` — the *same* source a wild patch
    /// is seeded from, never a Field-specific table), same logistic regrowth.
    ///
    /// It starts at the **reseed floor**'s standing crop, not at capacity: sown ground is seed, and
    /// the floor is already this module's word for "the smallest stand plants recover from". So a new
    /// Field is worth nothing on the turn it is placed and grows into its yield — which is also why
    /// the `Sow` accrual is *not* gated on the patch being Thriving (see `advance_labor_allocation`):
    /// a freshly sown tile is Collapsing by construction, and gating it would make sowing bare ground
    /// impossible.
    pub(crate) fn sown(
        tile: UVec2,
        carrying_capacity: f32,
        reseed_floor_fraction: f32,
        root: RungStanding,
    ) -> Self {
        Self {
            biomass: carrying_capacity * reseed_floor_fraction,
            ..Self::new(tile, carrying_capacity, root)
        }
    }

    /// Recompute `ecology_phase` from the current biomass against the forage ecology config.
    pub(crate) fn refresh_ecology_phase(&mut self, ecology: &EcologyConfig) {
        self.ecology_phase = classify_ecology_phase(self.biomass, self.carrying_capacity, ecology);
    }

    /// **⛔ CLEAR THE PER-TURN BUILD SCRATCH — the ONE definition of what that scratch IS.**
    ///
    /// Six fields the labor arm stamps for whichever band worked this source and
    /// [`advance_cultivation`] clears again on the next turn's Logistics pass ([`Self::build_turns_remaining`]
    /// carries the cycle). They are read as **one set** — a date from one band's queue beside another
    /// band's position would be two answers pretending to be one — so they are cleared as one, here,
    /// rather than by two call sites that must remember the same six names.
    ///
    /// **The decay pass is not its only caller**, and that is the point: the snapshot withholds a
    /// rival's builder state through [`Self::without_build_estimate`], which spends this. A seventh
    /// scratch field added to the decay pass is therefore withheld from a foreign viewer by
    /// construction rather than by somebody noticing.
    pub(crate) fn clear_build_estimate(&mut self) {
        self.build_turns_remaining = None;
        self.build_work_from_gear = NO_BUILD_GEAR;
        self.build_queue_position = crate::intensification::NOT_IN_ANY_BUILD_QUEUE;
        self.build_blocked_reason = crate::intensification::BuildGate::Open;
        self.build_destination = None;
        self.build_legs = Vec::new();
    }

    /// **IS ANY OF THAT SCRATCH SET?** — asked so a redaction can skip the clone on the overwhelming
    /// majority of patches, which carry no build at all: the decay pass clears the set every turn and
    /// the labor arm re-stamps it only for sources some band actually worked or queued.
    pub(crate) fn has_build_estimate(&self) -> bool {
        self.build_turns_remaining.is_some()
            || self.build_work_from_gear != NO_BUILD_GEAR
            || self.build_queue_position != crate::intensification::NOT_IN_ANY_BUILD_QUEUE
            || self.build_blocked_reason != crate::intensification::BuildGate::Open
            || self.build_destination.is_some()
            || !self.build_legs.is_empty()
    }

    /// **THIS PATCH WITH SOMEBODY ELSE'S BUILD STATE WITHHELD** — the improvement standing on the
    /// ground is untouched; what goes is *who is raising it, with what, how far from done and where in
    /// their queue*. See `factions.md` → "The improvement follows the ground; the BUILDER'S state
    /// follows the builder".
    pub(crate) fn without_build_estimate(&self) -> Self {
        let mut withheld = self.clone();
        withheld.clear_build_estimate();
        withheld
    }

    /// **THIS PATCH AS WILD GROUND** — every term the improvement standing on it has moved, read back
    /// at the unimproved value: the ladder position, the standing, the committed species, the owner,
    /// the keeping bill, the build scratch, and the `carrying_capacity` the Field rung's gain has
    /// raised (`tile_capacity`, the land's own `K`).
    ///
    /// # ⛔ IT REDACTS THE **SOURCE**, WHICH IS WHY IT IS NOT A LIST OF FIELDS
    ///
    /// The snapshot's patch row derives ~40 published values from this struct, and five of them were
    /// gated by name while `carrying_capacity`, the two rung yields, the conversion rate and the
    /// basket were not — so `carrying_capacity != tile_capacity` was an exact test for *"this rival
    /// tile carries a standing improvement"*, published on the very row that denied one. A row built
    /// from a wild source cannot carry that pair, and neither can any field added to it later.
    ///
    /// **The ECOLOGY is what stays**: the standing biomass is what anyone looking at the ground can
    /// see, and it is re-classified here against the wild capacity so the published phase agrees with
    /// the published pair rather than with the capacity the row denies.
    pub(crate) fn as_wild_ground(
        &self,
        tile_capacity: f32,
        forage: &ForageLaborConfig,
        root: RungStanding,
    ) -> Self {
        let mut wild = Self {
            biomass: self.biomass,
            biomass_before_regrowth: self.biomass_before_regrowth,
            ..Self::new(self.tile, tile_capacity, root)
        };
        wild.refresh_ecology_phase(&patch_ecology(&wild, forage));
        wild
    }

    /// **WHERE THIS PATCH STANDS ON THE PLANT LADDER** — the derived verdict, re-stamped on every
    /// write to the position. Every rate seam interpolates on it and every predicate reads it, so
    /// there is exactly one answer to *"where is this source"*.
    pub fn standing(&self) -> RungStanding {
        self.standing
    }

    /// **HOW FAR UP ITS BRANCH THIS PATCH HAS BEEN WORKED**, in cumulative work units. Read-only:
    /// [`Self::set_ladder_position`] is the only writer, and it writes [`Self::standing`] with it.
    /// **WHAT THIS PATCH GREW THIS TURN**, in biomass — `biomass − biomass_before_regrowth`, floored
    /// at zero. The plant twin of [`crate::fauna::Herd::growth_this_turn`], and realized rather than
    /// projected for the same reason: Logistics regrows before Population gathers.
    pub fn growth_this_turn(&self) -> f32 {
        (self.biomass - self.biomass_before_regrowth).max(0.0)
    }

    pub fn ladder_position(&self) -> f32 {
        self.ladder_position
    }

    /// **⛔ THE ONE MUTATOR — it writes the position AND re-derives the standing, together.**
    ///
    /// Every accrual, every decay and every fixture completion funnels through here, floored at
    /// [`RUNG_UNSTARTED`] and capped at the top of the branch, because the pair must never be
    /// half-written: the standing is what a hundred ladder-free readers see, and a stale one would be
    /// a patch that pays a rung its position no longer reaches. Ownership lapses on the same call
    /// ([`Self::reconcile_owner`]) — a patch worked back to nothing is a wild stand again.
    ///
    /// **The Field rung's quoted price lapses on the same call.** A patch worked back down to the
    /// rung's base has nothing banked on it, so the price somebody was quoted is spent: the next Sow
    /// re-measures the ground as it now stands ([`Self::field_cost_multiplier`]). The base is the
    /// tended rung's top and is the ladder's own, never this patch's — the multiplier scales
    /// `plant:farm` alone, so nothing below it can move.
    pub fn set_ladder_position(&mut self, position: f32, ladder: &LadderConfig) {
        let was = self.standing.held;
        // **Snapped onto a rung boundary it is within `f32` round-off of**, so an arithmetic decay
        // that does not divide a span evenly cannot leave the patch a hair under a rung it paid for.
        let field_cost = self.field_cost_in_force();
        self.ladder_position = crate::intensification::snap_to_rung_boundary(
            ladder,
            ladder.branch_of_kind(SourceKind::Patch),
            position,
            |def| plant_rung_cost(def, field_cost),
        );
        if let Some(priced) = ladder.first_rung_scaled(SourceKind::Patch, CostScale::ReplacedShare)
        {
            if self.ladder_position <= plant_rung_span(priced.rung_id(), ladder).0 {
                self.field_cost_multiplier = None;
            }
        }
        self.standing = plant_standing(self.ladder_position, ladder, self.field_cost_in_force());
        // **A FINISHED RUNG STARTS WITH ITS FULL GRACE** ([`crate::intensification::rung_rose`]).
        if crate::intensification::rung_rose(ladder, was, self.standing.held) {
            self.neglect_turns = crate::intensification::NEGLECT_NONE;
            crate::intensification::raise_peak(ladder, &mut self.peak_rung, self.standing.held);
        }
        self.reconcile_owner();
    }

    /// **THE PRICE THIS PATCH'S FIELD LEG WAS QUOTED**, or `None` while that leg has not started —
    /// see [`Self::field_cost_multiplier`] the field.
    pub fn quoted_field_cost_multiplier(&self) -> Option<f32> {
        self.field_cost_multiplier
    }

    /// **THE FIELD RUNG'S PRICE AS THIS PATCH DERIVES AGAINST IT** — the stamp once the leg has
    /// started, [`RUNG_COST_UNSCALED`] before. The default is not a guess: with nothing banked on the
    /// rung the position sits at or below its base, where its width changes nothing this patch can
    /// answer.
    fn field_cost_in_force(&self) -> f32 {
        self.field_cost_multiplier.unwrap_or(RUNG_COST_UNSCALED)
    }

    /// **FIX THE FIELD LEG'S PRICE FOR THE WHOLE OF THE LEG** — called by the Sow arm on the turn it
    /// is about to bank work toward `plant:farm`, with the multiplier that arm quoted
    /// ([`patch_field_cost_multiplier`]).
    ///
    /// **Idempotent, exactly as [`Self::commit_species`] is, and for the same reason**: re-deciding
    /// the price every turn would make it live, and a live price on a rung whose own progress raises
    /// the crop's share is a job that accelerates itself. Returns whether *this* call is the quote.
    pub(crate) fn price_field_rung(&mut self, multiplier: f32, ladder: &LadderConfig) -> bool {
        if self.field_cost_multiplier.is_some() {
            return false;
        }
        self.field_cost_multiplier = Some(multiplier);
        // Re-derived rather than assumed unchanged: the standing is only *provably* unmoved while the
        // position is at or below the rung's base, and there is one seam that writes the pair.
        self.standing = plant_standing(self.ladder_position, ladder, self.field_cost_in_force());
        true
    }

    /// A fully-cultivated ("tended crop") patch: pays the band that tends it a higher-than-wild yield
    /// each turn (place-local, in `advance_labor_allocation`) and is not gather-drawn. The plant
    /// mirror of `Herd::is_domesticated`.
    ///
    /// **It is the STANDING, and it is still ladder-free** — `standing.held_key()` is the highest rung this
    /// patch's position has fully covered, so *"tended or better"* is one enum comparison and the ~100
    /// call sites that ask it are untouched.
    ///
    /// **A Field is tended too, and that is now true BY CONSTRUCTION** rather than by a rule: the
    /// Field's range begins where the tended rung's ends, so no position exists at which
    /// [`Self::is_field`] holds and this does not.
    pub fn is_cultivated(&self) -> bool {
        self.standing.has(RungTrait::Managed)
    }

    /// A fully-sown **Field** (the plant ladder's rung 3): pays the band that works it more than a
    /// tended patch does, and — like every rung beneath it — **is gather-drawn while it pays it**.
    /// What rung 3 buys is a richer curve (`rung_capacity_gain`, `rung_regrowth_gain`) and its own
    /// conversion (`cultivation.field_conversion_gain`), never an exemption from the draw: §4.10
    /// retired the flat managed harvest that made it one. The plant mirror of `Herd::is_corralled`.
    pub fn is_field(&self) -> bool {
        self.standing.has(RungTrait::Sown)
    }

    // **RETIRED: `cultivation_meter_full` / `field_meter_full`.** They asked whether a rung's own
    // meter had reached its own cost, as distinct from whether the rung was *achieved* — two facts
    // that came apart only because a rung was held at a **retention bar** below its cost, so a patch
    // could be tended and still have work left on the tended meter.
    //
    // **The bar is deleted with the cliff it patched** (`docs/plan_standing_upkeep.md` §2.8): a rung
    // is achieved exactly when the position reaches its top, which is exactly when its meter is full.
    // The two questions have one answer again, and it is `is_cultivated()` / `is_field()`.

    /// Is this patch a **completed improvement** — a Field or a tended patch? The single predicate
    /// for "this source is worked, not gathered": its harvest is biomass-based and never overdraws
    /// (`sustainable == actual`, no ⚠), and its crew is sized off its real throughput like every
    /// other rung's — the retired `fauna::TENDED_SOURCE_WORKERS_NEEDED = 1` claimed one worker
    /// could carry home whatever the land offered. Both the payout path and the forecast branch on
    /// it, so the two cannot disagree about which patches are managed.
    pub fn is_managed(&self) -> bool {
        self.is_cultivated()
    }

    /// **BANK WORK ON THE RUNG THIS PATCH IS RAISING** — the one accrual, in work units, capped at
    /// the top of that rung so a crew cannot spill past it.
    ///
    /// **THE CAP IS WHAT KEEPS EVERY UNIT OF WORK PRICED AT THE KIT THAT DID IT**
    /// (`docs/plan_standing_upkeep.md` §2.8, rule 1). It bites in both directions: a Cultivate crew's
    /// surplus may not run on into the Field above it — that would be doing Sow's work with
    /// Cultivate's tool — and a Sow crew cannot implicitly finish the tended ground beneath, which is
    /// the case the rule is written about. The position stops at the boundary and the *next* turn's
    /// derived verb names the job the player must then be raising.
    ///
    /// Sets ownership on the first work banked; only the owner makes progress. Returns **every rung
    /// this call completed**, in climb order — `accrue_corral`'s convention widened to a climb, and
    /// load-bearing for the feed line, since the verb commands declare on *every* band working the
    /// patch and a post-hoc `is_cultivated()` would announce once per band.
    pub fn accrue_rung(
        &mut self,
        faction: FactionId,
        amount: f32,
        ladder: &LadderConfig,
    ) -> Vec<RungId> {
        let Some(raising) = self.standing.raising else {
            // Top of the branch — there is nothing left to raise, so there is nothing to bank.
            return Vec::new();
        };
        self.accrue_toward(faction, amount, raising, ladder)
    }

    /// **BANK WORK TOWARD `target`, CAPPED AT ITS OWN TOP** — the verb-specific arm the two labor
    /// sites call.
    ///
    /// **`target` may sit ABOVE the rung currently in flight**, which is a `sow` on untended ground:
    /// the crew is working toward the Field and the position climbs the tended rung's range on the
    /// way, so a Field's work still cannot exist without that ground beneath it. What the cap
    /// forbids is the other direction — a `Cultivate` whose surplus ran on into the Field above it,
    /// or a verb whose rung the source has already passed banking anything at all.
    /// **BANK WORK TOWARD A DESTINATION, CROSSING EVERY RUNG BETWEEN HERE AND THERE** — the seam a
    /// declared build accrues through, returning every rung this call completed.
    ///
    /// ⛔ **THE CAP IS THE DESTINATION, NEVER THE LEG.** Capping each leg at its own top would throw
    /// away whatever a turn's work overshot a boundary by — a hidden tax of up to one turn per leg,
    /// paid exactly when a climb crosses a rung — and it would make the published legs a lie: they
    /// sum to what the climb costs, so the climb must cost their sum.
    pub fn accrue_to(
        &mut self,
        faction: FactionId,
        amount: f32,
        destination: RungId,
        ladder: &LadderConfig,
    ) -> Vec<RungId> {
        self.accrue_toward(faction, amount, destination, ladder)
    }

    fn accrue_toward(
        &mut self,
        faction: FactionId,
        amount: f32,
        target: RungId,
        ladder: &LadderConfig,
    ) -> Vec<RungId> {
        let Some(raising) = self.standing.raising else {
            return Vec::new();
        };
        if !ladder.at_or_above(target, raising) {
            return Vec::new();
        }
        if self.owner.is_none() {
            self.owner = Some(faction);
        }
        if self.owner != Some(faction) {
            return Vec::new();
        }
        let was = self.standing.held;
        // **THIS PATCH'S OWN TOP, not the ladder's** — the destination's span on the price list this
        // patch is climbing at, so a Sow quoted dear has more rung to cover and one quoted cheap has
        // less.
        let (base, width) = patch_rung_span(self, target, ladder);
        let top = base + width;
        self.set_ladder_position((self.ladder_position + amount).min(top), ladder);
        // **EVERY rung this call crossed, not just the destination.** A declared build names a
        // destination and lays every leg to it, so a `sow` on untended ground raises the tended rung
        // on the way — and *that* completion is news a player who ordered "take it to Field" wants
        // to see. The queue still retires only at the destination; only the announcement is per rung.
        ladder.rungs_between(was, self.standing.held)
    }

    // **RETIRED: `accrue_field`** — the `Sow` arm's own bool wrapper, *"did this call finish the
    // Field"*. A declared build names a **destination** now (`docs/plan_standing_upkeep.md` §2.8), so
    // the arm banks through [`Self::accrue_to`] and reads the rungs it crossed: on untended ground a
    // `sow` lays the tended rung on the way and that completion is its own feed line, which a bool
    // could not carry. [`Self::accrue_cultivation`] survives because the Cultivate arm's destination
    // *is* one rung, so a bool is still the whole answer there.

    /// **A fixture's already-tended patch** — the honest replacement for writing a meter to its cost.
    /// It moves the position to the top of the tended rung through the one mutator, so ownership, the
    /// standing and every predicate behave exactly as they do in play.
    ///
    /// **It takes the ladder** because the rung boundaries are live config now: there is no
    /// fabricated cost a patch could carry that would put it on a real rung.
    pub fn complete_cultivation(&mut self, faction: FactionId, ladder: &LadderConfig) -> bool {
        let rung = ladder
            .first_rung_with(SourceKind::Patch, RungTrait::Managed)
            .rung_id();
        self.complete_rung(faction, rung, ladder)
    }

    /// **A fixture's already-sown Field** - the rung-3 twin of [`Self::complete_cultivation`].
    pub fn complete_field(&mut self, faction: FactionId, ladder: &LadderConfig) -> bool {
        let rung = ladder
            .first_rung_with(SourceKind::Patch, RungTrait::Sown)
            .rung_id();
        self.complete_rung(faction, rung, ladder)
    }

    /// **WHAT A REAL COMPLETION OF `rung` LEAVES ON THIS PATCH** - the same writes the labor arm makes
    /// over the turns a build takes, in one call: the crop committed where the rung `requires_crop`
    /// (idempotent, as the arm's first-turn commitment is), the Field leg's price stamped where the
    /// rung's `cost_scale` says so ([`Self::price_field_rung`], at `field_cost_multiplier` - the
    /// caller reads it **after** the commitment, as the arm does), and the work banked through
    /// [`Self::accrue_to`] (owner set if none, position seated at the rung's top on this patch's own
    /// price list, grace reset and peak raised by [`Self::set_ladder_position`]).
    ///
    /// Returns whether the patch now holds `rung`. A patch another faction owns banks nothing.
    pub fn complete_rung_as_built(
        &mut self,
        faction: FactionId,
        rung: &crate::intensification::RungDef,
        crop: Option<&str>,
        field_cost_multiplier: f32,
        ladder: &LadderConfig,
    ) -> bool {
        if rung.requires_crop {
            if let Some(crop) = crop {
                self.commit_species(crop);
            }
        }
        if rung.cost_scale == CostScale::ReplacedShare {
            self.price_field_rung(field_cost_multiplier, ladder);
        }
        self.accrue_to(faction, f32::MAX, rung.rung_id(), ladder);
        ladder.at_or_above(self.standing.held, rung.rung_id())
    }

    /// Move the position to the top of `rung`, taking ownership as the real accrual would. Returns
    /// whether the patch now holds that rung.
    fn complete_rung(&mut self, faction: FactionId, rung: RungId, ladder: &LadderConfig) -> bool {
        if self.owner.is_none() {
            self.owner = Some(faction);
        }
        if self.owner != Some(faction) {
            return false;
        }
        let (base, width) = patch_rung_span(self, rung, ladder);
        self.set_ladder_position(base + width, ladder);
        ladder.at_or_above(self.standing.held, rung)
    }

    /// **DECAY EATS FROM THE TOP, FOR FREE** — the position simply falls by `amount`, floored at
    /// [`RUNG_UNSTARTED`]. A Field at 10% decaying is `57.5 → 50`; it reaches the tended rung's range
    /// only once the Field is wholly gone, so *"a lower rung is never below full while a higher one
    /// has progress"* is arithmetic rather than a rule the pass has to honour.
    ///
    /// **Returns EVERY rung this call took the patch out of, newest first** — empty if it still holds
    /// what it held. The mirror of [`Self::accrue_rung`]'s "did this call finish it", and the caller
    /// announces on those edges and nowhere else: a 25-turn investment's payoff has just been
    /// destroyed, and the feed says so once per rung rather than every turn of the long bleed.
    ///
    /// # ⛔ EVERY rung, because ONE BLEED CAN CROSS TWO BOUNDARIES
    ///
    /// It reported only the **top** rung lost, which is right for every bleed the shipped ladder can
    /// produce (a rot of `0.9` against spans of 50 and 90) and silently wrong the moment one is not:
    /// a decay large enough to carry the position from inside the Field's range down past the tended
    /// rung's floor would take **two** rungs and announce **one**, and the loss that went unannounced
    /// is the cheaper-to-notice half. A rung the player paid 25 turns for must never be lost in
    /// silence, so the seam reports the set rather than the maximum.
    ///
    /// Newest first, which is the order the unwind itself runs in: the Field goes before the ground
    /// beneath it, so the feed reads the way the loss happened.
    ///
    /// **There is no retention bar left to cross.** A rung ends where its span ends, which is safe
    /// only because the payout interpolates: at 49.99 of the tended rung's 50 the patch pays 99.98%
    /// of a tended patch, so the predicate flipping there is a rounding rather than a cliff.
    pub fn decay_ladder(&mut self, amount: f32, ladder: &LadderConfig) -> Vec<RungId> {
        let was = self.standing.held;
        self.set_ladder_position(self.ladder_position - amount, ladder);
        // Newest first, which is the order the unwind runs in: the Field goes before the ground
        // beneath it, so the feed reads the way the loss happened.
        let mut lost = ladder.rungs_between(self.standing.held, was);
        lost.reverse();
        lost
    }

    /// **Commit this patch to one named plant** — the first turn a crew works it under
    /// `Cultivate`/`Sow` (`docs/plan_flora_roster.md` §4.3). Idempotent and one-way: a patch already
    /// committed keeps its plant, because *"which crop is this ground"* is exactly the decision the
    /// rung exists to make and re-deciding it for free every turn would erase it. The commitment is
    /// released only by going fully feral ([`Self::reconcile_owner`]).
    ///
    /// **Returns whether THIS call is the commitment** — `false` on every later turn of the same
    /// build. The distinction is load-bearing rather than informational: the commitment is what
    /// repairs the crew's take selection
    /// ([`crate::components::TakeSelection::pruned_for_commitment`]), and repeating that repair
    /// every turn would go on quietly deleting names from the player's selection as the mix faded
    /// under it. So the edge is reported here, where it is known, instead of being re-derived from
    /// the field at a call site.
    pub(crate) fn commit_species(&mut self, species: &str) -> bool {
        if self.species.is_some() {
            return false;
        }
        self.species = Some(species.to_string());
        true
    }

    /// Hold the `owner is Some ⟺ some improvement remains` invariant: ownership lapses only once
    /// **both** meters are spent, so a decaying Field doesn't strand a stale owner (which would block
    /// another faction from ever working the tile) and doesn't drop its owner while its cultivation —
    /// or its own remaining progress — is still standing.
    ///
    /// **The species commitment lapses on exactly the same edge**, and for the same reason: once
    /// nothing is left of either improvement the ground is a wild stand again, and a wild stand is
    /// the tile's whole mixed basket rather than one plant somebody once chose. Re-committing then
    /// costs the full build again, at whatever the tile now favours.
    fn reconcile_owner(&mut self) {
        if self.ladder_position <= RUNG_UNSTARTED {
            self.owner = None;
            self.builder_band = None;
            self.species = None;
        }
    }
}

/// **A PLANT RUNG'S COST AT ONE PRICE LIST** — the resolver [`RungStanding::at`] and [`rung_span`]
/// take, bound to a Field multiplier.
///
/// `plant:tended` is **never** scaled: clearing wild ground is clearing wild ground, and Cultivate's
/// price is deliberately untouched by the Sow arc (`docs/plan_standing_upkeep.md` §4.15). It is a
/// named function rather than a closure at four call sites so *"only the Field is priced per patch"*
/// is stated once — the exact shape `Herd::standing_at` uses for `taming_cost_multiplier` on
/// `animal:pastoral`.
pub(crate) fn plant_rung_cost(rung: &RungDef, field_cost_multiplier: f32) -> Option<f32> {
    rung.build_cost(match rung.cost_scale {
        CostScale::ReplacedShare => field_cost_multiplier,
        _ => RUNG_COST_UNSCALED,
    })
}

/// **WHERE A PLANT RUNG STARTS AND HOW WIDE IT IS AT THE LADDER'S OWN PRICE**, in cumulative work
/// units — [`crate::intensification::rung_span`] at [`RUNG_COST_UNSCALED`]. `plant:tended` is
/// `(0, 50)` and `plant:farm` `(50, 90)` on the shipped ladder.
///
/// **This is the REFERENCE span, not any patch's.** A Sow's price varies with how much of the tile
/// it replaces, so a patch with a quoted Field leg is wider than this; ask [`patch_rung_span`] for
/// that patch's own. The tended rung is the same on both, always.
pub fn plant_rung_span(rung: RungId, ladder: &LadderConfig) -> (f32, f32) {
    plant_rung_span_at(rung, ladder, RUNG_COST_UNSCALED)
}

/// [`plant_rung_span`] at a named Field price.
fn plant_rung_span_at(
    rung: RungId,
    ladder: &LadderConfig,
    field_cost_multiplier: f32,
) -> (f32, f32) {
    rung_span(ladder, ladder.rung(rung), &|def| {
        plant_rung_cost(def, field_cost_multiplier)
    })
}

/// **WHERE A RUNG STARTS AND HOW WIDE IT IS ON THIS PATCH'S OWN PRICE LIST**, in cumulative work
/// units — the plant twin of `Herd::rung_span`, and what every reading of this patch's meters is
/// clamped into.
///
/// It differs from [`plant_rung_span`] only on `plant:farm`, and only once that leg has been quoted
/// ([`ForagePatch::quoted_field_cost_multiplier`]).
pub fn patch_rung_span(patch: &ForagePatch, rung: RungId, ladder: &LadderConfig) -> (f32, f32) {
    plant_rung_span_at(rung, ladder, patch.field_cost_in_force())
}

/// **RESOLVE A PLANT POSITION INTO A STANDING** — the one call
/// [`ForagePatch::set_ladder_position`] makes, so no other seam constructs a plant standing.
fn plant_standing(
    position: f32,
    ladder: &LadderConfig,
    field_cost_multiplier: f32,
) -> RungStanding {
    RungStanding::at(
        ladder,
        ladder.branch_of_kind(SourceKind::Patch),
        position,
        |def| plant_rung_cost(def, field_cost_multiplier),
    )
}

/// **THE LEGS A DECLARED BUILD STILL HAS TO LAY ON THIS PATCH** — every rung from where the position
/// stands up to and including `destination`, each carrying what it owes **from here**
/// (`docs/plan_standing_upkeep.md` §2.8).
///
/// A `sow` on untended ground is two legs (`plant:tended` 0→50, then `plant:farm` 50→140) and costs
/// the whole branch; the same order on a patch that already holds the tended rung is **one** leg
/// owing 90; and on a patch thirty units into its Cultivate it is two legs owing **20** and 90. That
/// last case is the one the shape exists for: a previous improvement is a **receipt, not a
/// discount**, so the player is never asked to buy work already paid for and never handed work they
/// have not.
///
/// **Empty when the destination is already held** — there is nothing left to climb, which is exactly
/// when the entry retires.
///
/// **A rung the player's order does not reach is not a leg**: `cultivate` on wild ground names
/// `plant:tended` and stops there, so the Field is absent rather than present at zero.
///
/// **`field_cost_multiplier` IS THE PRICE THE FIELD LEG IS QUOTED AT**, and the caller resolves it
/// through [`patch_field_cost_multiplier`] rather than this reading the patch's own stamp. That is the
/// whole of *"the quote must move with the charge"*: while the leg has not started there is no stamp
/// to read, and a leg list that fell back to the ladder's declared price would publish a work figure
/// and a chained date for a job the sim will charge something else for.
pub fn patch_build_legs(
    patch: &ForagePatch,
    destination: RungId,
    ladder: &LadderConfig,
    field_cost_multiplier: f32,
) -> Vec<BuildLeg> {
    if ladder.source_kind(destination.branch) != Some(SourceKind::Patch) {
        // A rung the animal web owns can never stand on ground.
        return Vec::new();
    }
    let position = patch.ladder_position();
    let mut legs = Vec::new();
    for rung in ladder
        .rungs_between(ladder.kind_root(SourceKind::Patch).rung_id(), destination)
        .into_iter()
    {
        let (base, width) = plant_rung_span_at(rung, ladder, field_cost_multiplier);
        // What is left of THIS rung from where the source stands: the whole of it when the position
        // has not reached its base, part of it mid-rung, none of it once the position is past its top.
        let owed = (base + width - position.max(base)).clamp(LEG_ALREADY_PAID, width);
        if owed > LEG_ALREADY_PAID {
            legs.push(BuildLeg {
                rung,
                work_remaining: owed,
            });
        }
    }
    legs
}

/// **THE WORK BANKED ON ONE RUNG**, in work units — this patch's position read into that rung's own
/// span **through its standing** ([`crate::intensification::rung_work_done`]). It is what lets the
/// **wire** keep publishing two per-rung meters off one position: `cultivationWorkDone` is this at
/// `plant:tended`, `fieldWorkDone` at `plant:farm`.
///
/// **A readout, not a second authority** — and that is why it asks [`ForagePatch::standing`] rather
/// than subtracting: a rung the patch *holds* reads full here because it is held, so the meter
/// cannot contradict `is_field()` by a rounding. Nothing in the sim branches on it; the position and
/// its standing decide everything, and this only restates them in the shape the client already reads.
pub fn patch_rung_work_done(patch: &ForagePatch, rung: RungId, ladder: &LadderConfig) -> f32 {
    crate::intensification::rung_work_done(
        patch.standing(),
        ladder.rung(rung),
        patch.ladder_position(),
        patch_rung_span(patch, rung, ladder),
    )
}

#[derive(Resource, Debug, Clone, Default, Serialize, Deserialize)]
pub struct ForageRegistry {
    /// Live patches keyed by tile coord. Iteration order is non-deterministic; the snapshot capture
    /// sorts by coord for a stable rollback record.
    pub patches: HashMap<UVec2, ForagePatch>,
}

impl ForageRegistry {
    /// **CLEAR EVERY SOURCE'S PER-TURN BUILD SCRATCH - what a restore does so a load never republishes
    /// a stale date.** The scratch is stamped by the labor pass and cleared by the decay pass each
    /// turn, yet the checkpoint carries it, so a loaded world's first frame repeated the last
    /// turn's stamp (a pre-fix 2,101,109-turn date outlived the fix that removed it). Cleared here
    /// the frame reads "not yet estimated" until the first turn restamps it.
    pub(crate) fn clear_build_scratch(&mut self) {
        for patch in self.patches.values_mut() {
            patch.clear_build_estimate();
        }
    }

    pub fn patch(&self, tile: UVec2) -> Option<&ForagePatch> {
        self.patches.get(&tile)
    }

    pub fn patch_mut(&mut self, tile: UVec2) -> Option<&mut ForagePatch> {
        self.patches.get_mut(&tile)
    }

    pub fn is_empty(&self) -> bool {
        self.patches.is_empty()
    }

    pub fn len(&self) -> usize {
        self.patches.len()
    }

    /// Number of **completed plant improvements** owned by `faction` — tended patches *and* sown
    /// Fields (`ForagePatch::is_managed`). Folded (with domesticated herds) into the sedentarization
    /// "domestication" signal — plant + animal domestication share one driver. The plant mirror of
    /// `HerdRegistry::domesticated_count`.
    ///
    /// It counts Fields deliberately: a Field is rung **3**, so reading it as *less* domesticated
    /// than the rung-2 patch below it would invert the signal.
    ///
    /// **RETIRED reasoning: *"a bare-ground Field carries no cultivation meter at all"*.** That was
    /// true of the two independent meters, where `Sow` on wild ground left `cultivation_progress` at
    /// zero forever. There is one position now and a Field's range begins where the tended rung's
    /// ends, so a Field *always* publishes a full `cultivationProgress` however it was reached
    /// ([`patch_rung_work_done`]) — the count is right for the reason above and no longer needs the
    /// second one.
    pub fn cultivated_count(&self, faction: FactionId) -> usize {
        self.patches
            .values()
            .filter(|patch| patch.is_managed() && patch.owner == Some(faction))
            .count()
    }
}

/// **Is this tile on or beside FRESH water?** — the water half of a rung's
/// [`crate::intensification::RungSiteRequirement`], and the reason rung 3 lands in river valleys.
///
/// Three ways to be watered, all read off **existing** hydrology seams (`hydrology.rs` — this
/// invents no adjacency concept of its own):
/// 1. **The tile is fresh-water ground** (`TerrainTags::FRESHWATER`) — a floodplain, a river delta,
///    an oasis basin, a marsh, a lake, a navigable channel.
/// 2. **A river runs along one of its six sides** (`Tile::has_any_river_edge`) — the riverbank. This
///    is *the* edge-river primitive, and `generate_hydrology` sets it on **both** hexes flanking every
///    traced edge, so "I am on the river" needs no neighbour lookup at all.
/// 3. **A fresh-water hex is next door** — the lake shore, the bank of a navigable trunk. Odd-r hex
///    adjacency (`hex_neighbors_wrapped`, wrap-aware), the same adjacency gameplay and the client use.
///
/// **A salt coast is NOT water for this purpose.** `ContinentalShelf`, `TidalFlat`, `MangroveSwamp`
/// and `CoralShelf` are `COASTAL` without `FRESHWATER`; you cannot farm on sea spray, and admitting
/// them would hand every shoreline the rung-3 gate the rule exists to withhold.
///
/// `neighbor_tags` resolves a coord to that tile's tags (`None` = off-map / no tile). A closure rather
/// than a `&TileRegistry` + query pair because the two callers reach tiles differently — the `sow`
/// command through `&App`, the labor arm through its `Query` — and the *rule* must live in one place
/// even though the lookup cannot.
pub fn tile_is_fresh_watered(
    tile: &Tile,
    grid_width: u32,
    grid_height: u32,
    wrap_horizontal: bool,
    neighbor_tags: impl Fn(UVec2) -> Option<sim_runtime::TerrainTags>,
) -> bool {
    if tile
        .terrain_tags
        .contains(sim_runtime::TerrainTags::FRESHWATER)
        || tile.has_any_river_edge()
    {
        return true;
    }
    crate::grid_utils::hex_neighbors_wrapped(
        tile.position.x,
        tile.position.y,
        grid_width,
        grid_height,
        wrap_horizontal,
    )
    .any(|(x, y)| {
        neighbor_tags(UVec2::new(x, y))
            .is_some_and(|tags| tags.contains(sim_runtime::TerrainTags::FRESHWATER))
    })
}

/// **Does `rung`'s site requirement admit this tile?** — the one place the three readings a
/// [`crate::intensification::RungSiteRequirement`] judges (whether the tile is a gathering site,
/// its own forage capacity, and whether it is fresh-watered) are gathered, so every gate on the
/// plant branch — the `assign_labor` Forage arm, `cultivate`, `sow`, and the wire's own refusal —
/// resolves the *same* rule and they cannot drift into disagreeing about which ground may be
/// worked.
///
/// `gathering_site` is the caller's `FoodSiteRegistry::is_site` reading; it is passed IN rather than
/// looked up here so this stays a pure function of the rung and the ground, like the other two.
///
/// `deposit_capacity` is the tile's capacity for the **source's own material**
/// (`crate::extraction::tile_deposit_capacity`), and is passed in for the same reason: this stays a
/// function of the rung and the ground, and only the caller knows which deposit is being worked. A
/// caller with no deposit in play passes [`crate::intensification::NO_DEPOSIT_FLOOR`], which cannot
/// refuse anything, because every plant, animal and route rung leaves `min_deposit_capacity` at its
/// neutral. **It stays in this one seam rather than gaining a sibling for the deposit branches**:
/// the plant web's `sow` and the extraction branch's `quarry` are asking one question — *does the
/// land admit this rung* — and two functions answering it is how a refusal comes to differ between
/// the command that rejects it and the labor arm that gates it.
///
/// `belief` is the belief standing on the tile (`crate::belief::BeliefRegistry::get`), passed in for
/// the same reason: only the caller holds the registry. A caller with no belief in play passes
/// [`crate::belief::NO_BELIEF`], which cannot refuse a rung that leaves `min_belief` at its neutral
/// (every rung off a belief branch). The belief branch's `monument` is refused on a tile that has
/// not gathered enough - through this one seam, so the command, the labor arm's gate and the wire
/// cannot disagree.
///
/// `knows` is the acting faction's lesson test ([`crate::intensification::knows_lesson`]): a rung's
/// `site_relaxations` loosen the rule for a faction that holds the lesson, so the seam needs the
/// faction and every gate passes the same one.
///
/// `None` = the rung asks nothing of the site, or the land permits it. `Some(refusal)` says **which**
/// way the ground fell short, so the caller can phrase each distinctly — they are different problems
/// with different answers (work a site instead, move, or wait for a rung that relaxes the dial).
#[allow(clippy::too_many_arguments)] // the rung, the tile, and every reading the site rule judges
pub fn rung_site_refusal(
    rung: &RungDef,
    tile: &Tile,
    forage: &ForageLaborConfig,
    gathering_site: bool,
    fresh_water: bool,
    deposit_capacity: f32,
    belief: f32,
    knows: &dyn Fn(&str) -> bool,
) -> Option<SiteRefusal> {
    rung_site_verdict(
        rung,
        tile,
        forage,
        gathering_site,
        fresh_water,
        deposit_capacity,
        belief,
        knows,
    )
    .map(|verdict| verdict.refusal)
}

/// **A SITE REFUSAL AND THE LESSON IT WAITS ON** - what [`rung_site_verdict`] answers. `lesson` is
/// `Some` exactly when `refusal` is [`SiteRefusal::NeedsLesson`], and is the lesson
/// [`RungDef::lesson_that_would_admit`] named for the gate.
#[derive(Debug, Clone, PartialEq)]
pub struct SiteVerdict {
    pub refusal: SiteRefusal,
    pub lesson: Option<String>,
}

/// **THE ONE SITE VERDICT** - [`rung_site_refusal`] with the lesson the gate picked beside it, so
/// the wire states the very lesson the command refuses on instead of the client guessing one.
#[allow(clippy::too_many_arguments)] // the rung, the tile, and every reading the site rule judges
pub fn rung_site_verdict(
    rung: &RungDef,
    tile: &Tile,
    forage: &ForageLaborConfig,
    gathering_site: bool,
    fresh_water: bool,
    deposit_capacity: f32,
    belief: f32,
    knows: &dyn Fn(&str) -> bool,
) -> Option<SiteVerdict> {
    // **THE RULE THE ACTING FACTION IS JUDGED BY** - the rung's own, or the last lesson-keyed
    // relaxation it holds ([`RungDef::effective_site_requirement`]). `knows` answers "does this
    // faction hold the lesson named X"; a caller with no faction in play passes `&|_| false`.
    let forage_capacity = tile_forage_capacity(forage, tile);
    // **A LESSON ONLY LOOSENS**: ground the rung's own rule admits stays admitted whatever is
    // learned (a relaxation may add a requirement the own rule lacks, such as water, and that must
    // never take a dry gathering site away from a people that learned Worked Land).
    if rung.site_requirement.as_ref().is_some_and(|own| {
        own.refusal(
            gathering_site,
            forage_capacity,
            fresh_water,
            deposit_capacity,
            belief,
        )
        .is_none()
    }) {
        return None;
    }
    let requirement = rung.effective_site_requirement(knows)?;
    let refusal = requirement.refusal(
        gathering_site,
        forage_capacity,
        fresh_water,
        deposit_capacity,
        belief,
    )?;
    // **A LESSON THE FACTION LACKS WOULD ADMIT THIS GROUND**: say what to learn, not what is wrong.
    if let Some(lesson) = rung.lesson_that_would_admit(
        knows,
        gathering_site,
        forage_capacity,
        fresh_water,
        deposit_capacity,
        belief,
    ) {
        return Some(SiteVerdict {
            refusal: SiteRefusal::NeedsLesson,
            lesson: Some(lesson.to_string()),
        });
    }
    Some(SiteVerdict {
        refusal,
        lesson: None,
    })
}

/// **DOES THE WILD RUNG'S OWN SITE RULE REFUSE THIS GROUND?** - the one question every gather arm,
/// forecast, seed and staffing take asks to decide whether a crew on WILD ground takes anything.
/// Foraging is site-bound (`plant:wild` asks a gathering site): a crew may stand on ground that is
/// not a site to BUILD, but while the patch stands at the wild rung it gathers nothing, so the
/// ground yields nothing until it is Tended. Asked through [`rung_site_refusal`], the same seam the
/// command and the wire use, on the branch's root rung (never a rung named in code).
///
/// The wild rung is the ladder's floor and carries no `site_relaxations`, so no lesson is asked.
/// It asks no fresh-water rule either (a gathering site is workable by definition); the water term
/// is therefore not consulted and is answered as met.
pub fn wild_ground_refuses_gathering(
    ladder: &LadderConfig,
    forage: &ForageLaborConfig,
    tile: &Tile,
    gathering_site: bool,
) -> bool {
    let Some(root) = ladder.root_of(ladder.branch_of_kind(SourceKind::Patch)) else {
        return false;
    };
    rung_site_refusal(
        root,
        tile,
        forage,
        gathering_site,
        true,
        intensification::NO_DEPOSIT_FLOOR,
        crate::belief::NO_BELIEF,
        &|_| false,
    )
    .is_some()
}

/// **THE GATHER SEASON OF A TILE, AFTER THE WILD RUNG'S SITE RULE** - `season` (the food module's
/// weight) unless the patch still stands at the wild rung on ground the wild rung refuses, in which
/// case [`NO_FORAGE_SEASON`]: a zero season is a zero per-worker throughput everywhere the take,
/// its forecast, its seed and the staffing read it, so they cannot disagree. A Tended or Farm
/// patch off a gathering site (ground the band opened with a lesson) keeps its season.
pub fn gather_season(season: f32, patch: Option<&ForagePatch>, wild_refused: bool) -> f32 {
    if wild_refused && !patch.is_some_and(ForagePatch::is_cultivated) {
        NO_FORAGE_SEASON
    } else {
        season
    }
}

/// THE forage-capacity of a tile — the single source the seeding path and the wire path both read,
/// so a navigable hex's seeded patch and its exported `forage_capacity` can never drift.
///
/// A `NavigableRiver` hex reads its **underlying** biome (`resource_terrain()`) plus the river
/// fishing bonus (`navigable_forage_capacity`, always `> 0` — a navigable river is always a fishery,
/// so it always seeds a patch even over a barren biome). Every other tile reads its own biome
/// (`resource_terrain()` == `terrain` there).
pub fn tile_forage_capacity(forage: &ForageLaborConfig, tile: &Tile) -> f32 {
    if tile.terrain == sim_runtime::TerrainType::NavigableRiver {
        forage.navigable_forage_capacity(tile.resource_terrain())
    } else {
        forage.capacity_for(tile.resource_terrain())
    }
}

/// THE named plants a tile's forage capacity is made of — the **flora twin of
/// [`tile_forage_capacity`]**, branching on exactly the same condition so the composition and the
/// capacity it decomposes can never disagree about a tile's shape.
///
/// A `NavigableRiver` hex has a **two-term** capacity (the valley it cut **plus** the fishery the
/// channel is), so it gets the blended basket ([`FloraConfig::realized_navigable_composition`]); every
/// other tile reads its own biome's basket. **The result is `Cow::Owned` on both arms** — since the
/// §10 realization addition each tile's basket is a freshly-built subset, so neither arm borrows.
///
/// Every caller (today: the snapshot capture) must go through this, never
/// [`FloraConfig::composition`] on a raw terrain: reading the underlying biome alone on a navigable
/// hex leaves that hex's fishery bonus **unnamed**, which breaks the decomposition ruling on a whole
/// class of tiles and is invisible to `validate_against_forage`.
/// **Now realizes per tile** (`docs/plan_flora_roster.md` §10): the affinity roster answers *what CAN
/// grow here*, and this seam answers *what IS growing here* — a seeded, deterministic subset keyed on
/// `(map_seed, tile)`, so two tiles of one biome carry different baskets. Every non-Sow-from-nothing
/// caller (display, wild gather, Cultivate, Sow-upgrade, and the wire `ForagePatchState.composition`)
/// reads the realized basket through this one function. Owned on both arms now, because realization
/// always produces a fresh subset.
pub fn tile_flora_composition<'a>(
    flora: &'a FloraConfig,
    forage: &ForageLaborConfig,
    tile: &Tile,
    map_seed: u64,
) -> Cow<'a, [FloraShare]> {
    // **A scenario's flora override replaces the seeded subset** (`Tile::flora_override`): the biome's
    // affinity rows restricted to the named species. A navigable hex still blends the channel term.
    if let Some(keys) = &tile.flora_override {
        return Cow::Owned(
            if tile.terrain == sim_runtime::TerrainType::NavigableRiver {
                flora.overridden_navigable_composition(tile.resource_terrain(), keys, forage)
            } else {
                flora.overridden_composition(tile.resource_terrain(), keys)
            },
        );
    }
    if tile.terrain == sim_runtime::TerrainType::NavigableRiver {
        Cow::Owned(flora.realized_navigable_composition(
            tile.resource_terrain(),
            forage,
            tile.position,
            map_seed,
        ))
    } else {
        Cow::Owned(flora.realized_composition(tile.resource_terrain(), tile.position, map_seed))
    }
}

/// **The whole of a tile's basket** — `1.0`. The ceiling weeding may push a favored crop to, and the
/// share a planted Field's single crop holds. Named rather than a bare `1.0` because at both sites it
/// states *which* whole the number is one of: **the land owns `K`**, so a rung may only change what
/// the tile's constant production is *made of*, never how much of it there is
/// (`docs/plan_flora_roster.md` §4.3).
pub const WHOLE_BASKET: f32 = 1.0;

/// **The conversion gain a species the patch is NOT committed to converts at** — the identity. The
/// volunteers still standing in a tended field are still wild, so only the favored term is multiplied
/// (see [`basket_rate`]).
const NO_CONVERSION_GAIN: f32 = 1.0;

/// **A remaining share this small is subtraction residue, not a plant.** `weeded` takes the whole of
/// an entry whenever this much or less would be left of it, so a favored crop weeded all the way to
/// the [`WHOLE_BASKET`] leaves a basket of exactly one species rather than one species plus ~1e-8 of
/// a ghost. Orders of magnitude below any realized share (the smallest in the shipped roster is a few
/// percent) and below the wire's own zero-share filter.
const VANISHED_SHARE: f32 = 1e-6;

/// **How far out of balance a weeded basket may land before it is a bug** — pure f32 slack. `weeded`
/// moves `delta` out of the other species and into the favored one, so both the "the others could
/// cover it" balance and the "still sums to 1" invariant are exact in real arithmetic and only ever
/// off by accumulated rounding here.
const WEEDING_BALANCE_EPSILON: f32 = 1e-3;

/// **THE effective-basket seam** — the plants a patch's biomass is ACTUALLY made of right now
/// (`docs/plan_flora_roster.md` §4.3). Every yield rate on the plant web is the share-weighted
/// average of this, at *every* rung including wild, which is what makes "a tile's production is
/// constant across rungs 1–3; a rung changes only which plants it is made of" a property of the code
/// rather than a claim about it.
///
/// - **wild** (uncommitted, or an improvement still building) — the tile's realized basket verbatim.
///   A patch still being cleared reads the tile basket for the same reason it always did: the crew
///   has not displaced anything yet, and both halves of a commitment switch on together at completion.
/// - **tended** (rung 2) — [`weeded`]: the favored crop's share rises to `min(1, share × gain)`, taken
///   from the least abundant remaining species first. That *is* weeding.
/// - **field** (rung 3) — [`planted`]: the crop takes the whole basket *less* whatever stands outside
///   the worked ground. You sowed it.
///
/// **Both reweights are bounded by what working the ground can actually clear**
/// ([`FloraConfig::stands_in_worked_ground`]), which is why this seam needs the roster and not just
/// the shares. A member that is not growing in the soil — a kelp bed, a mussel bed, a navigable
/// river's fish — is not displaced by tending the bank or sowing the field beside it.
///
/// Borrowed on the wild arm (`Cow`), because that arm is >99% of patches and this is resolved inside
/// the forward-projection loops — deep-copying a `String` per named plant per simulated turn is the
/// cost the memo in `snapshot/flora_quotes.rs` exists to avoid paying elsewhere.
pub fn patch_composition<'a>(
    patch: &ForagePatch,
    tile_composition: &'a [FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
) -> Cow<'a, [FloraShare]> {
    // **THE BASKET INTERPOLATES ACROSS THE RUNG BEING RAISED, exactly as every rate on this patch
    // does** ([`crate::intensification::interpolate_composition`]). A half-sown field is a field
    // half sown: the crop's share climbs and the volunteers' fall, turn by turn, and the ground goes
    // on paying what is still standing on it.
    //
    // **This reverses an explicit earlier ruling** that a basket "cannot be interpolated" because
    // mixing two baskets invents shares of plants that are not growing there. That objection is
    // sound for a material's characteristic vector (see [`patch_material_yields`]) and unsound here:
    // `planted` is a reweighting of `weeded`, which is a reweighting of the tile's own mix, so every
    // species in the later basket is already in the earlier one and a blend names no new plant. What
    // the old ruling cost is on the record: it leaned on the rates to carry the smoothing, and
    // across a Sow they do not — `favored_conversion_gain` is flat by design
    // (`tended_conversion_gain` == `field_conversion_gain`) and the capacity and regrowth gains land
    // on a take *ceiling* that sits above the worker cap on any normally-staffed row. So the mix was
    // the only term that moved, and it moved in one step: a tile committed to a cash crop went from
    // paying food and fibre to paying nothing at all on the turn its Sow completed.
    intensification::interpolate_composition(&patch.standing(), |mark| {
        composition_for_rung(
            patch,
            tile_composition,
            flora,
            forage,
            PlantPayoff::of(mark.traits),
        )
    })
}

/// **WHICH OF THE PLANT PAYOFF TABLES A RUNG SELECTS** - derived from what the rung *is* (its
/// traits), never from which rung it is. A rung carrying `sown` pays the Field block
/// (`field_*` gains, the planted basket); one that is `managed` and not `sown` pays the tended block;
/// anything below pays neither. A configured third plant rung with the right traits is paid with no
/// code edit, and the config's `tended_*` / `field_*` blocks keep their names because they are the
/// payoff *for* a trait, not a rung's identity.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlantPayoff {
    /// Nothing built: the wild stand.
    Wild,
    /// The `managed` block.
    Tended,
    /// The `sown` block.
    Field,
}

impl PlantPayoff {
    /// The block a rung with `traits` pays.
    pub fn of(traits: RungTraits) -> Self {
        if traits.has(RungTrait::Sown) {
            PlantPayoff::Field
        } else if traits.has(RungTrait::Managed) {
            PlantPayoff::Tended
        } else {
            PlantPayoff::Wild
        }
    }

    /// The block `rung` pays on `ladder`.
    pub fn of_rung(ladder: &LadderConfig, rung: RungId) -> Self {
        Self::of(ladder.rung(rung).trait_set())
    }
}

/// **A PER-RUNG QUANTITY AT THIS PATCH'S STANDING** — [`interpolate`] bound to the patch, so no rate
/// seam repeats the delta form or reaches for the standing itself.
///
/// `value_at` states the **absolute** each rung pays; a patch part-way up a rung gets everything
/// below it in full plus its fraction of the step it is on.
fn patch_interpolate(patch: &ForagePatch, value_at: impl Fn(PlantPayoff) -> f32) -> f32 {
    interpolate(&patch.standing(), |mark| {
        value_at(PlantPayoff::of(mark.traits))
    })
}

/// **The basket this patch's crop would make of the tile STANDING ON `rung`** — the seam every
/// *quote* reads, and the reason a rung's payoff can never be assembled out of another rung's
/// composition.
///
/// - `PlantField` → [`planted`]: the crop holds the basket less whatever stands outside the worked
///   ground.
/// - `PlantTended` → [`weeded`]: the favored share rises to `min(1, share × tended_weeding_gain)`, or
///   as far toward it as the clearable members can pay for.
/// - anything below → the tile's basket verbatim; there is nothing a rung-1 stand reweights.
///
/// **It answers the rung it is ASKED about, never the rung the patch happens to stand on**, and that
/// is load-bearing. `fieldYield` is published for *every* patch — including a tended one — so a Field
/// quote that read the asking patch's own rung would hand the rung-3 number rung 2's weeded basket
/// *and* its conversion gain, overstating it by roughly `tended_conversion_gain`: a published quote
/// disagreeing with what the sim would pay, which is exactly the class of bug
/// [`commit_yield_ratio`]'s history records. It is the same rule `hypothetical_patch`'s per-rung
/// standing crop and the forecast's separate `ceiling_cultivate`/`ceiling_sow` already encode — **two
/// investment rungs on one branch never share a number.**
///
/// [`patch_composition`] is this seam **interpolated across the rung the patch is raising**, which is
/// the *live* reading the take path and the wire's published basket want. That difference is the
/// whole reason both exist: a quote is about one rung, while the ground a crew is standing on is
/// part-way between two.
pub fn composition_for_rung<'a>(
    patch: &ForagePatch,
    tile_composition: &'a [FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    rung: PlantPayoff,
) -> Cow<'a, [FloraShare]> {
    let Some(favored) = patch.species.as_deref() else {
        return Cow::Borrowed(tile_composition);
    };
    match rung {
        PlantPayoff::Field => Cow::Owned(planted(tile_composition, favored, flora)),
        PlantPayoff::Tended => Cow::Owned(weeded(
            tile_composition,
            favored,
            forage.cultivation.tended_weeding_gain,
            flora,
        )),
        _ => Cow::Borrowed(tile_composition),
    }
}

/// **IS THIS PATCH BARE GROUND — nothing committed, nothing banked?**
///
/// The predicate the `forage_patches` readout gates its per-tile rate memo on
/// (`snapshot/flora_quotes.rs` → `WildGroundQuotes`), and **both halves are load-bearing**, which is
/// why it is one seam rather than two reads at a call site:
///
/// - **no committed species** ⇒ every basket seam on this patch answers the *tile's own* mix at
///   every rung. [`composition_for_rung`]'s first arm returns the tile basket unreweighted, and
///   [`basket_rate`] applies the favored-crop conversion gain to nothing, so the rate is
///   rung-**independent** and [`interpolate`] over it is the identity. That is what makes the whole
///   rate block a function of the ground rather than of where the patch stands.
/// - **nothing banked** ([`RUNG_UNSTARTED`]) ⇒ [`patch_field_cost_multiplier`] is still the live
///   measure of the ground rather than this patch's stamped price, and [`patch_composition`] is the
///   tile's basket **borrowed** rather than a blend (there is no credit to blend across).
///
/// A patch that fails either half derives live, which is the >0% case the memo deliberately does not
/// try to cover: a commitment is exactly what makes these numbers a property of the *patch*.
pub(crate) fn patch_is_wild_ground(patch: &ForagePatch) -> bool {
    patch.species.is_none() && patch.ladder_position() <= RUNG_UNSTARTED
}

/// **WHAT A SOW COSTS ON GROUND THE CROP ALREADY HOLDS `crop_share` OF**, as a multiple of the
/// `plant:farm` rung's declared `work_cost` (`docs/plan_standing_upkeep.md` §4.15).
///
/// ```text
/// replacement = 1 - crop_share
/// share_load  = replacement / (1 - field_reference_crop_share)
/// multiplier  = clamp(share_load, field_share_cost_floor, field_share_cost_ceiling)
/// ```
///
/// Sowing a crop that already holds most of the ground is **tidying**; sowing one that holds a tenth
/// is **replacing the tile**. That is the fact this prices, and until now the crop's share was
/// invisible except as the auto-picker's hidden criterion.
///
/// # ⛔ IT IS A RATIO AGAINST A REFERENCE, NOT A PENALTY
///
/// [`crate::labor_config::CultivationConfig::field_reference_crop_share`] is the reference basket's
/// own **weeded** share, so the shipped `plant:farm` price is what a Sow costs on ordinary sowable
/// ground and moving the anchor retunes the whole curve without touching the rung. A bare penalty
/// would make the ladder's declared 90 units the *cheapest* case and inflate the entire plant
/// branch; a bare discount would deflate it. Exactly `capacity_per_tender`'s argument, one account
/// over.
///
/// **Both clamps are load-bearing.** Without the floor, ground already wholly the crop is *free* to
/// sow — and you still lay the rows, still put the seed in, and still collect the Field's capacity
/// and regrowth gains. Without the ceiling a marginal crop's price is bounded only by the anchor.
pub fn field_cost_multiplier_at_share(
    crop_share: f32,
    cultivation: &crate::labor_config::CultivationConfig,
) -> f32 {
    let replacement = WHOLE_BASKET - crop_share.clamp(NO_SHARE, WHOLE_BASKET);
    // Non-zero by config rejection — the reference share is validated strictly below the whole
    // basket precisely because it is a denominator (`labor_config::validate`).
    let reference_replacement = WHOLE_BASKET - cultivation.field_reference_crop_share;
    (replacement / reference_replacement).clamp(
        cultivation.field_share_cost_floor,
        cultivation.field_share_cost_ceiling,
    )
}

/// **THE SHARE A FIELD LEG IS ABOUT TO REPLACE** — `crop`'s share of the basket the ground holds at
/// the rung **below** the Field, i.e. the weeded mix a completed Cultivate leaves behind.
///
/// # ⛔ THE RUNG BELOW'S BASKET, NEVER THE PATCH'S LIVE ONE
///
/// [`patch_composition`] **interpolates across the rung being raised**, so the instant a Sow banks
/// work its own crop's share has already climbed toward [`planted`]. A turn's accrual routinely
/// *overshoots* the rung boundary, so a live reading taken when the leg starts would be taken after
/// the build had already moved it — and the build would then be pricing itself. That is the trap
/// `capacity_per_tender`'s note records one account over (*"the measure reads the TILE's `K` and
/// never the patch's `carrying_capacity`, which has already been multiplied"*).
///
/// The rung below's basket is free of it and is also **exact**: a Field leg can only begin from a
/// full tended rung, and a full tended rung's mix is [`weeded`] by construction. So the quote struck
/// before a two-leg Sow starts and the price stamped when its Field leg finally begins are the same
/// number — which is what keeps §4.6b's chained date exact rather than an estimate that drifts.
fn field_replaced_share(
    tile_composition: &[FloraShare],
    crop: &str,
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
) -> f32 {
    weeded(
        tile_composition,
        crop,
        forage.cultivation.tended_weeding_gain,
        flora,
    )
    .iter()
    .find(|entry| entry.species == crop)
    .map_or(NO_SHARE, |entry| entry.share)
}

/// **WHAT THIS PATCH'S FIELD RUNG IS PRICED AT** — the stamp once the leg has started
/// ([`ForagePatch::quoted_field_cost_multiplier`]), the live measure before it.
///
/// **Every surface that states what a Sow will cost reads this one seam** — the arm that charges it,
/// the leg list, the chained date and the published `fieldWorkCost` — so the sheet cannot quote a
/// price the job does not charge.
///
/// The crop is the patch's commitment where it has one, and the rung's auto-pick where it has not
/// ([`default_species_for_rung`]) — the same plant a Sow ordered here would actually commit to, so a
/// patch nobody has worked still quotes the price it would really be sold at. **Ground where nothing
/// climbs to a Field** has no crop to measure and prices at [`RUNG_COST_UNSCALED`]: the rung is
/// unbuildable there, and the ladder's declared figure is the honest thing to publish.
pub fn patch_field_cost_multiplier(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    ladder: &LadderConfig,
) -> f32 {
    // **ONCE THE LEG HAS TAKEN WORK, THIS PATCH'S OWN PRICE LIST IS THE AUTHORITY** — whatever it
    // says. Not merely the stamp: the published `fieldWorkDone` is the position clamped into the
    // span the patch actually climbed ([`patch_rung_work_done`]), so a quote resolved from any other
    // number would state one meter from two denominators. A patch carrying Field work with no stamp
    // is a fixture that seated the position directly; it climbed at the ladder's own price and its
    // readout must divide by that.
    let sown = ladder
        .first_rung_with(SourceKind::Patch, RungTrait::Sown)
        .rung_id();
    if patch.ladder_position() > plant_rung_span(sown, ladder).0 {
        return patch.field_cost_in_force();
    }
    let crop = match patch.species.as_deref() {
        Some(committed) => Cow::Borrowed(committed),
        None => match default_species_for_rung(tile_composition, flora, ladder, sown) {
            Some(picked) => Cow::Owned(picked),
            None => return RUNG_COST_UNSCALED,
        },
    };
    field_cost_multiplier_for_crop(tile_composition, &crop, flora, forage)
}

/// **WHAT A SOW COMMITTING THIS GROUND TO `crop` WOULD BE CHARGED**, as a multiple of the
/// `plant:farm` rung's declared `work_cost` — the *per-crop* reading of the price
/// [`patch_field_cost_multiplier`] states once per patch (`docs/plan_standing_upkeep.md` §4.15).
///
/// **The crop picker is what it is for.** A patch prices exactly one crop — its commitment, or the
/// auto-pick where it has none — so a list of the crops a player could sow here showed the same work
/// figure against every one of them, and the true figure only appeared once the leg had started and
/// re-quoted. The picker exists to weigh work against payoff *before* committing, so the work half
/// has to answer per crop exactly as `commit_payoff` and its siblings do.
///
/// **[`None`] when `crop` cannot climb to a Field here** — the same [`species_climbs`] gate the
/// per-crop payoff quotes take, and it must render as *no row*, never as a `0`: a zero here would
/// read as a Sow that costs nothing. A patch's own [`patch_field_cost_multiplier`] still answers
/// [`RUNG_COST_UNSCALED`] in that case, because a published price has to state *something* and the
/// ladder's declared figure is the honest thing for ground the rung cannot be built on.
///
/// It is the **live** measure, which is what a quote for a job nobody has started should be; a patch
/// whose leg is already running holds its stamped price instead ([`patch_field_cost_multiplier`]'s
/// first arm), and the two coincide because both read the basket of the rung below.
pub fn crop_field_cost_multiplier(
    tile_composition: &[FloraShare],
    crop: &str,
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    ladder: &LadderConfig,
) -> Option<f32> {
    species_climbs(
        crop,
        share_of(tile_composition, crop),
        flora,
        ladder,
        ladder
            .first_rung_with(SourceKind::Patch, RungTrait::Sown)
            .rung_id(),
    )
    .then(|| field_cost_multiplier_for_crop(tile_composition, crop, flora, forage))
}

/// **The price expression itself, stated once** — the share this crop has to replace, priced by
/// [`field_cost_multiplier_at_share`]. Both the patch's price and the picker's per-crop quote go
/// through it, so the number a player is shown per crop and the number the job charges on the crop
/// they pick are one computation rather than two that agree today (`docs/plan_flora_roster.md`
/// §4.3's rule).
fn field_cost_multiplier_for_crop(
    tile_composition: &[FloraShare],
    crop: &str,
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
) -> f32 {
    field_cost_multiplier_at_share(
        field_replaced_share(tile_composition, crop, flora, forage),
        &forage.cultivation,
    )
}

/// **WHAT WORKING THIS GROUND CANNOT REMOVE** — the members of `composition` a Cultivate or a Sow
/// leaves standing, because they are not growing in the soil the crew is working
/// ([`crate::flora_config::FloraDef::stands_in_worked_ground`]). Stated once so [`weeded`] and
/// [`planted`] cannot come to
/// disagree about which members are protected.
///
/// **It is NOT `cultivation_ceiling: wild`, and the difference is six species wide.** Ten shipped
/// rows are gather-only, but you can genuinely clear acorns, pine nuts, mesquite pods, cloudberry,
/// rock tripe and arctic greens off ground you are tending — only the fisheries (kelp, shellfish,
/// river fish) are somewhere your hoe never reaches. Gating on the ceiling would shield all ten and
/// quietly make Cultivate much weaker on woodland and scrub.
fn stands_outside_worked_ground(entry: &FloraShare, flora: &FloraConfig) -> bool {
    !flora.stands_in_worked_ground(&entry.species)
}

/// **WEEDING, stated once** — the rung-2 reweight: the favored crop's share rises to
/// `min(WHOLE_BASKET, share × gain)` and the increase is taken from the **least abundant remaining
/// species first** (share ASC, ties by species key ASC), each giving up `min(its share, what is left
/// to take)`. Entries emptied to `0` drop out; the result comes back in the wire's total order
/// (share DESC, then species key ASC) and still sums to [`WHOLE_BASKET`].
///
/// **Least abundant first is deliberate, and it is NOT "lowest-yielding".** Ranking by yield would
/// mean comparing a food rate against a trade rate — an exchange rate this codebase does not have and
/// should not invent. Abundance is currency-free, deterministic from the composition alone, and
/// independent of which crop was favored. Do not "improve" this to a yield ranking.
///
/// **THE GAIN IS AN ASK, NOT A GUARANTEE — it is paid only out of what the crew can clear.**
/// Members standing outside the worked ground ([`stands_outside_worked_ground`]) are never touched,
/// and if what remains cannot cover `share × gain - share` the favored share rises by **only what
/// was there to take** rather than reaching into the protected members for the difference. On a
/// navigable hex that is the whole point: you cannot weed fish out of a river by tending the reeds
/// on its bank, and before this guard a Cultivate deleted the fishery wherever it happened to be the
/// least abundant member.
///
/// A `favored` the tile does not actually grow returns the basket verbatim: there is nothing to weed
/// toward.
fn weeded(
    composition: &[FloraShare],
    favored: &str,
    gain: f32,
    flora: &FloraConfig,
) -> Vec<FloraShare> {
    let Some(share) = composition
        .iter()
        .find(|entry| entry.species == favored)
        .map(|entry| entry.share)
        .filter(|share| *share > NO_SHARE)
    else {
        return composition.to_vec();
    };
    // **THE MEMBERS THE HOE REACHES, and they are the only ones this function may move.** Split off
    // before any target is computed, because the protected members bound the target itself.
    let (mut others, protected): (Vec<FloraShare>, Vec<FloraShare>) = composition
        .iter()
        .filter(|entry| entry.species != favored)
        .cloned()
        .partition(|entry| !stands_outside_worked_ground(entry, flora));
    // **THE ASK, CLAMPED TO WHAT THE CLEARABLE POOL CAN PAY.** `min` rather than a shortfall carried
    // into the protected members: weeding harder does not make a river's fish into reeds.
    let clearable: f32 = others.iter().map(|entry| entry.share).sum();
    let asked = (share * gain).min(WHOLE_BASKET) - share;
    let target = share + asked.min(clearable);
    let mut owed = target - share;
    // The others, LEAST ABUNDANT FIRST. Sorted before anything is summed — this output goes on the
    // wire, so a differently-ordered f32 addition is a snapshot-hash flake (`flora.md`).
    others.sort_by(|a, b| {
        a.share
            .total_cmp(&b.share)
            .then_with(|| a.species.cmp(&b.species))
    });
    for entry in others.iter_mut() {
        let wanted = owed.max(0.0);
        // Take the whole entry whenever what would be left of it is f32 residue rather than a
        // plant — otherwise a saturating weed leaves ~1e-8 of a species standing, and a basket
        // that is supposed to be one crop publishes two.
        let taken = if entry.share - wanted <= VANISHED_SHARE {
            entry.share
        } else {
            wanted
        };
        entry.share -= taken;
        owed -= taken;
    }
    // `owed <= clearable = Σ others` by the clamp above, so the clearable others can always cover it.
    debug_assert!(
        owed <= WEEDING_BALANCE_EPSILON,
        "weeding {favored} to {target} left {owed} unpaid — the basket did not sum to 1"
    );
    let mut weeded: Vec<FloraShare> = others
        .into_iter()
        .chain(protected)
        .filter(|entry| entry.share > NO_SHARE)
        .collect();
    weeded.push(FloraShare {
        species: favored.to_string(),
        share: target,
    });
    weeded.sort_by(|a, b| {
        b.share
            .total_cmp(&a.share)
            .then_with(|| a.species.cmp(&b.species))
    });
    debug_assert!(
        (weeded.iter().map(|entry| entry.share).sum::<f32>() - WHOLE_BASKET).abs()
            <= WEEDING_BALANCE_EPSILON,
        "a weeded basket must still be a whole basket"
    );
    weeded
}

/// **PLANTING, stated once** — the rung-3 reweight: the sown crop takes the [`WHOLE_BASKET`] **less
/// whatever stands outside the worked ground** ([`stands_outside_worked_ground`]), which those
/// members keep at their own shares. A Field has no volunteers; it does not have a drained river
/// either.
///
/// **This arm was the worse half of the bug the guard exists for.** It used to force the crop to
/// `1.0` and every other member to nothing, no ranking involved, so sowing a navigable hex deleted
/// the river's fishery outright — a strictly bigger loss than the weeding path's, and it would have
/// survived a fix to [`weeded`] alone.
///
/// The remainder cannot go negative in a valid config: a crop must itself stand in the worked ground
/// to be committed to ([`FloraConfig::validate`]), so its own share is not in the protected sum and
/// the protected members can at most take the rest of the basket. It is still clamped, because
/// `favored` need not be a member of `composition` at all (a crop the tile does not grow), and a
/// remainder of nothing is then the honest answer rather than a negative share on the wire.
fn planted(composition: &[FloraShare], favored: &str, flora: &FloraConfig) -> Vec<FloraShare> {
    let protected: Vec<FloraShare> = composition
        .iter()
        .filter(|entry| entry.species != favored && stands_outside_worked_ground(entry, flora))
        .cloned()
        .collect();
    let remainder =
        (WHOLE_BASKET - protected.iter().map(|entry| entry.share).sum::<f32>()).max(NO_SHARE);
    let mut planted: Vec<FloraShare> = protected;
    planted.push(FloraShare {
        species: favored.to_string(),
        share: remainder,
    });
    planted.retain(|entry| entry.share > NO_SHARE);
    // The wire's total order, exactly as [`weeded`] emits it — share DESC, then species key ASC.
    planted.sort_by(|a, b| {
        b.share
            .total_cmp(&a.share)
            .then_with(|| a.species.cmp(&b.species))
    });
    planted
}

/// **The multiplier the FAVORED species' yield vector carries on `rung`** —
/// `cultivation.tended_conversion_gain` at rung 2, `cultivation.field_conversion_gain` at rung 3, and
/// the identity everywhere else (a wild stand converts at nobody's gain).
///
/// **It applies to the favored term ONLY, and that is the whole point.** Tending is knowing *your*
/// crop; a blanket multiplier on the entire basket would make every commitment pay ~`gain` whatever
/// you favored, which erases the crop choice. On the favored term it *compounds* with weeding, so
/// favoring a dominant plant pays and favoring a marginal one barely moves. It multiplies the whole
/// vector — food, fodder and trade alike — so this stays commodity-generic with no `role` branch.
///
/// **THE SELECTIVE-GATHER SEAM — the basket a crew that named some plants actually works.**
///
/// Filters a resolved basket down to the crew's [`TakeSelection`] and **renormalizes the survivors**,
/// so a selection's members carry their shares *within the selection*. That is the whole of the
/// narrowing rule: how much is standing is the selected species' summed share of the tile
/// ([`selected_biomass_share`]); what a unit of that take converts to is this basket's own average.
///
/// **Applied AFTER the rung's own reweight, never before it.** Weeding and planting
/// ([`composition_for_rung`]) are properties of the ground and are computed on the whole basket that
/// is standing there; a crew choosing what to carry home cannot change what grew. Narrowing first
/// would hand [`weeded`] a basket that does not sum to the [`WHOLE_BASKET`].
///
/// Borrowed on the whole-basket arm, which is every assignment that names nothing — the default, and
/// the reason the neutrality bar costs nothing to hold.
///
/// An **empty** result is reachable and honest: a crew still asking for cotton on ground that has
/// since been sown to emmer finds none of it standing, takes nothing, and is told so by a `0` take.
fn narrowed<'a>(composition: &'a [FloraShare], take: &TakeSelection) -> Cow<'a, [FloraShare]> {
    if take.is_everything() {
        return Cow::Borrowed(composition);
    }
    let total = selected_biomass_share(composition, take);
    if total <= NO_SHARE {
        return Cow::Owned(Vec::new());
    }
    Cow::Owned(
        composition
            .iter()
            .filter(|entry| take.takes(&entry.species))
            .map(|entry| FloraShare {
                species: entry.species.clone(),
                share: entry.share / total,
            })
            .collect(),
    )
}

/// **HOW MUCH OF THIS STAND THE CREW IS HERE FOR** — the selected species' summed share of the
/// basket, and therefore the fraction of the escapement ceiling and of the standing crop they may
/// take (`max(0, B − floor·K) × this`).
///
/// [`WHOLE_BASKET`] for a crew that named nothing, which is what makes naming nothing byte-identical
/// to the take before selective gathering existed. Clamped to the whole basket because a share table
/// sums to `1` by construction and f32 addition is not exact.
pub fn selected_biomass_share(composition: &[FloraShare], take: &TakeSelection) -> f32 {
    if take.is_everything() {
        return WHOLE_BASKET;
    }
    composition
        .iter()
        .filter(|entry| take.takes(&entry.species))
        .map(|entry| entry.share)
        .sum::<f32>()
        .clamp(NO_SHARE, WHOLE_BASKET)
}

/// Keyed on the **rung being asked about**, exactly as [`composition_for_rung`] is, so the gain and
/// the basket it multiplies can never come from two different rungs.
fn favored_conversion_gain(rung: PlantPayoff, forage: &ForageLaborConfig) -> f32 {
    match rung {
        PlantPayoff::Tended => forage.cultivation.tended_conversion_gain,
        // **A FIELD KEEPS WHAT TENDING TAUGHT YOU.** This arm used to fall through to
        // [`NO_CONVERSION_GAIN`], so a Field converted each unit of biomass at *half* the tended
        // patch beneath it — a rung paying less than the rung it was built on, reported from play as
        // 2.00 food/turn dropping to 1.33 on the same tile with the same crew. Rung 3 was designed
        // with its own rate (`field_provisions_per_biomass`), that dial was retired with the
        // managed-harvest model, and nothing replaced it until `field_conversion_gain`.
        PlantPayoff::Field => forage.cultivation.field_conversion_gain,
        PlantPayoff::Wild => NO_CONVERSION_GAIN,
    }
}

/// **What one unit of this patch's biomass would convert at STANDING ON `rung`** — the basket that
/// rung would make of the tile, priced through that rung's own conversion gain. The single seam every
/// per-rung rate below is one line of, so no consumer can pair one rung's basket with another's gain.
///
/// **`take` narrows the basket to what the crew carries home** ([`narrowed`]) — the whole basket for
/// every quote and for every crew that named nothing, which is why the selective gather changes no
/// number it was not asked to.
#[allow(clippy::too_many_arguments)] // the patch, the basket, both configs, the rung, the selection and the accessor
fn rung_rate(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    rung: PlantPayoff,
    take: &TakeSelection,
    rate_of: impl Fn(&crate::flora_config::FloraDef) -> f32,
    fallback: f32,
) -> f32 {
    let standing = composition_for_rung(patch, tile_composition, flora, forage, rung);
    basket_rate(
        &narrowed(&standing, take),
        patch.species.as_deref(),
        favored_conversion_gain(rung, forage),
        flora,
        rate_of,
        fallback,
    )
}

/// **THE basket arithmetic**, stated once: `Σ shareᵢ × rate(speciesᵢ)`, with the **favored** species'
/// term multiplied by `favored_gain`. `fallback` when the basket is empty or names nothing the roster
/// knows — the only two ways a basket cannot be decomposed at all.
///
/// Commodity-generic by construction: `rate_of` picks the component (provisions / fodder / trade) off
/// the species' one yield vector, so all three accounts are priced through the same average and a
/// fourth costs a closure, not a branch.
fn basket_rate(
    composition: &[FloraShare],
    favored: Option<&str>,
    favored_gain: f32,
    flora: &FloraConfig,
    rate_of: impl Fn(&crate::flora_config::FloraDef) -> f32,
    fallback: f32,
) -> f32 {
    let mut named = NO_SHARE;
    let mut rate = 0.0_f32;
    // The composition is already in a total order (share DESC, species key ASC) wherever it is built,
    // so this sum is in a fixed order and nothing here reaches `HashMap` iteration order.
    for entry in composition {
        let Some(def) = flora.species.get(&entry.species) else {
            continue;
        };
        named += entry.share;
        let gain = if favored == Some(entry.species.as_str()) {
            favored_gain
        } else {
            NO_CONVERSION_GAIN
        };
        rate += entry.share * rate_of(def) * gain;
    }
    if named <= NO_SHARE {
        fallback
    } else {
        rate
    }
}

/// **The MATERIAL account of the same basket** — what a harvest of this patch is *made of*, per unit
/// of biomass (`docs/plan_crafting_and_materials.md` §2).
///
/// It cannot ride [`basket_rate`]'s closure the way the other three accounts do, and the reason is
/// the model rather than the plumbing: food, fodder and trade are interchangeable **scalars**, so a
/// basket averages them into one number, while a material carries a **characteristic vector** and
/// averaging two species' would invent a plant that is not growing there. So the basket is
/// *decomposed* instead of summed: one row per species per material, each keeping that species' own
/// exact reading and carrying its share in the rate. Rows that land in the same band merge in the
/// store, which is where merging belongs.
///
/// Reads the patch's **standing** rung and applies the same favored-crop conversion gain the other
/// three accounts get — tending is knowing your crop, whichever account it pays into.
pub fn patch_material_yields(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
) -> Vec<crate::materials_config::MaterialYieldDef> {
    patch_material_yields_taking(
        patch,
        tile_composition,
        flora,
        forage,
        &TakeSelection::EVERYTHING,
    )
}

/// [`patch_material_yields`] for a crew that named **which plants it carries home** — the material
/// account of the selective gather, decomposed over the selected subset exactly as the whole basket
/// is over all of it. Commodity-generic: the same [`narrowed`] basket routes food, fodder and every
/// material row, with no `role` branch anywhere.
pub fn patch_material_yields_taking(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    take: &TakeSelection,
) -> Vec<crate::materials_config::MaterialYieldDef> {
    // **THE BASKET AND THE GAIN BOTH INTERPOLATE** — the rows come off [`patch_composition`], the
    // patch's live mix, so a half-sown field's fibre row fades with the plant that pays it instead
    // of vanishing on the turn the meter fills.
    //
    // **What still cannot be blended is a material's characteristic vector**, and that is why this
    // account is *decomposed* rather than averaged: each row keeps its own species' exact reading
    // and carries that species' (now interpolated) share.
    rung_material_yields_at(
        patch,
        &patch_composition(patch, tile_composition, flora, forage),
        flora,
        patch_interpolate(patch, |rung| favored_conversion_gain(rung, forage)),
        take,
    )
}

/// **WHAT ONE UNIT OF EACH NAMED PLANT'S BIOMASS CONVERTS AT, ON THIS PATCH RIGHT NOW** — the
/// per-species scalar twin of [`patch_material_yields`], and the seam the selective gather's
/// pre-commit sheet is composed from.
///
/// One row per entry of [`patch_composition`], **in that basket's own order**, so a caller can pair
/// them by index with the shares it is already holding. Each row is the species' own
/// `provisions_per_biomass` / `fodder_per_biomass` with the favored crop's conversion gain applied
/// to *its* term only — the identical treatment [`basket_rate`] gives it, at the identical
/// interpolated gain, which is what makes the identity below exact rather than approximate:
///
/// ```text
/// Σ shareᵢ × provisionsᵢ  ==  patch_provisions_per_biomass(patch, …)
/// ```
///
/// **It is NOT scaled by share, and that is what makes it composable.** A sheet narrowing to a
/// subset `S` needs `Σ_S share × rate ÷ Σ_S share` — the rate *within* the selection — so a
/// share-scaled row would have to be un-scaled before it could be used and would silently be wrong
/// wherever it wasn't. The share is already on the wire beside it.
///
/// **A plant the roster no longer knows reads `0` in both accounts**, exactly as [`basket_rate`]
/// skips it: an unnamed plant contributes nothing to either side of the identity. (The one case the
/// identity does not cover is a basket in which *nothing* is named, where the whole-basket seam falls
/// back to `forage.provisions_per_biomass` — there are no rows to compose there either.)
pub fn patch_species_rates(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
) -> Vec<SpeciesRate> {
    // **THE BASKET AND THE GAIN BOTH INTERPOLATE** — `patch_material_yields`' rule, and for its
    // reason: the mix lerps across the rung being raised exactly as the rate on it does.
    let composition = patch_composition(patch, tile_composition, flora, forage);
    let favored_gain = patch_interpolate(patch, |rung| favored_conversion_gain(rung, forage));
    composition
        .iter()
        .map(|entry| {
            let gain = if patch.species.as_deref() == Some(entry.species.as_str()) {
                favored_gain
            } else {
                NO_CONVERSION_GAIN
            };
            let def = flora.species.get(&entry.species);
            SpeciesRate {
                species: entry.species.clone(),
                provisions_per_biomass: def.map_or(NO_UNCOMMITTED_YIELD_RATE, |def| {
                    def.yield_.provisions_per_biomass
                }) * gain,
                fodder_per_biomass: def.map_or(NO_UNCOMMITTED_YIELD_RATE, |def| {
                    def.yield_.fodder_per_biomass
                }) * gain,
                // **The MATERIAL account of the same plant** — its own rows at its own gain, merged
                // by material id **within this species** (a `BTreeMap`, so the order is the id's own
                // and stable). Merging stops at the species boundary on purpose: two plants' rows
                // are never added together here, because a characteristic reading belongs to the
                // batch a take creates and averaging two species' would invent a plant that is not
                // growing there. Empty for a plant that pays no material — *no row*, never a zero.
                materials: def.map(|def| material_rates_of(&def.yield_.materials, gain)),
            }
        })
        .collect()
}

/// One plant's own conversion rates on a patch — see [`patch_species_rates`]. A named record rather
/// than a pair of parallel `Vec`s at the seam, because *which* account a bare `f32` is cannot be read
/// off a call site; the **wire** splits them into index-aligned vectors, which is a different
/// trade (see `ForagePatchState`).
#[derive(Debug, Clone, PartialEq)]
pub struct SpeciesRate {
    /// The `flora_config.json` key — carried so a caller can assert its pairing rather than trust it.
    pub species: String,
    /// Food per unit of this plant's biomass, favored-crop gain included.
    pub provisions_per_biomass: f32,
    /// The fodder twin, `0` for a plant whose vector pays no hay — commodity-generic, no `role`
    /// branch, exactly as the basket-averaged seams are.
    pub fodder_per_biomass: f32,
    /// **What one unit of this plant's biomass is MADE OF** — its own material rows, one per material
    /// id, at the same gain the two scalars above carry and (like them) **not scaled by share**.
    ///
    /// **`None` is not the same as an empty list.** `None` means the roster does not name this plant
    /// at all — it contributes to no account and there is nothing to say; an empty `Some` is a plant
    /// that genuinely pays no material, which is *"no row"* and is how a grain says so. A `0`-valued
    /// row would read as a crop that pays badly.
    pub materials: Option<Vec<MaterialPayoff>>,
}

/// One plant's material rows, merged by id and ordered by it —
/// [`crate::materials_config::material_yield_totals`]'s merge at the **per-biomass** basis rather
/// than over a take, so the result is a *rate* a sheet can compose against any biomass it likes.
/// Split out so the seam above states one thing per line.
fn material_rates_of(
    rows: &[crate::materials_config::MaterialYieldDef],
    gain: f32,
) -> Vec<MaterialPayoff> {
    crate::materials_config::material_yield_totals(rows, crate::fauna::ONE_UNIT_OF_BIOMASS, gain)
}

/// **THE MATERIAL ROWS A PATCH WOULD PAY STANDING ON `rung`** — [`patch_material_yields`] asked
/// about a rung the patch may not stand on, at that rung's own basket and its own conversion gain.
///
/// It exists for [`composition_for_rung`]'s reason, stated for the fourth account:
/// `commit_material_payoff` quotes a *commitment at a named rung* against a hypothetical patch, and
/// reading the asking patch's own standing there would hand a rung-3 quote rung 2's weeded basket
/// and its gain.
pub fn rung_material_yields(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    rung: PlantPayoff,
) -> Vec<crate::materials_config::MaterialYieldDef> {
    rung_material_yields_at(
        patch,
        &composition_for_rung(patch, tile_composition, flora, forage, rung),
        flora,
        favored_conversion_gain(rung, forage),
        &TakeSelection::EVERYTHING,
    )
}

/// The decomposition itself: one row per species per material, at the **already resolved** `standing`
/// basket's shares and the stated `favored_gain`. Split out so the live reading (the patch's
/// interpolated mix and gain) and a per-rung quote (that rung's own mix and gain) cannot come to be
/// two decompositions — and it takes the basket rather than a rung precisely so neither caller can
/// pair one rung's mix with another's gain.
fn rung_material_yields_at(
    patch: &ForagePatch,
    standing: &[FloraShare],
    flora: &FloraConfig,
    favored_gain: f32,
    take: &TakeSelection,
) -> Vec<crate::materials_config::MaterialYieldDef> {
    let composition = narrowed(standing, take);
    let mut rows = Vec::new();
    for entry in composition.iter() {
        let Some(def) = flora.species.get(&entry.species) else {
            continue;
        };
        let gain = if patch.species.as_deref() == Some(entry.species.as_str()) {
            favored_gain
        } else {
            NO_CONVERSION_GAIN
        };
        for row in &def.yield_.materials {
            rows.push(crate::materials_config::MaterialYieldDef {
                material: row.material.clone(),
                per_biomass: entry.share * row.per_biomass * gain,
                characteristics: row.characteristics.clone(),
            });
        }
    }
    rows
}

/// **THE conversion seam** — how well one unit of this patch's biomass turns into food
/// (`docs/plan_flora_roster.md` §4.3): the share-weighted average of the patch's **effective** basket
/// ([`patch_composition`]), with the tended rung's conversion gain on the favored crop's term.
///
/// A **wild** patch therefore pays *its own tile's* basket rather than a map-wide constant — two tiles
/// of one biome with different realized baskets pay different rates, which is what makes the §10
/// realization visible in the economy. `forage.provisions_per_biomass` survives only as the
/// **empty-basket fallback** (and as the rung-3 quality normalization baseline).
///
/// Every biomass→provisions conversion on the plant web resolves the rate here; no call site may
/// reach for `forage.provisions_per_biomass` on a patch directly, for the reason `patch_ecology`
/// exists.
pub fn patch_provisions_per_biomass(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
) -> f32 {
    patch_provisions_per_biomass_taking(
        patch,
        tile_composition,
        flora,
        forage,
        &TakeSelection::EVERYTHING,
    )
}

/// [`patch_provisions_per_biomass`] for a crew that named **which plants it carries home** — the
/// share-weighted average over the selected subset alone, each member weighted *within* the
/// selection. Narrowing to the food species of a mixed stand therefore converts at that plant's own
/// rate rather than at the basket's, which is the whole point of choosing.
pub fn patch_provisions_per_biomass_taking(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    take: &TakeSelection,
) -> f32 {
    // **THE RATE INTERPOLATES ON THE PATCH'S POSITION** (`docs/plan_standing_upkeep.md` §2.8): a
    // Field 40% raised converts at a whole tended patch's rate plus 40% of the Field's extra, so the
    // payoff starts on turn one of a build instead of arriving all at once at the end. `rung_rate`
    // still answers each rung's own **absolute**; the delta is `interpolate`'s and nowhere else's.
    patch_interpolate(patch, |rung| {
        rung_rate(
            patch,
            tile_composition,
            flora,
            forage,
            rung,
            take,
            |def| def.yield_.provisions_per_biomass,
            forage.provisions_per_biomass,
        )
    })
}

/// A species whose food keeps as another class pays nothing into this one — the rate's value for
/// it, and the fallback for a basket that names nothing.
const NOT_THIS_CLASS: f32 = 0.0;

/// **What a gather of `provisions` off this patch IS, by keeping class** (#706) — the take's food
/// split across classes in proportion to each class's share of the basket's conversion rate: the
/// same [`rung_rate`] [`patch_provisions_per_biomass_taking`] resolves, with the rate restricted to
/// the species whose `keeping` names that class. So a riverbank basket of catfish and reeds lands as
/// flesh and greens in the proportions its food was made of, through the one basket arithmetic.
///
/// A basket the roster cannot decompose (empty, or naming no known species — the rate's own
/// fallback case) lands whole in `keeping.plant_fallback_class`.
pub fn patch_food_mix(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    take: &TakeSelection,
    provisions: crate::scalar::Scalar,
    keeping: &crate::demographics_config::KeepingConfig,
) -> crate::components::FoodMix {
    let weights: Vec<(&str, f32)> = keeping
        .classes
        .iter()
        .map(|class| {
            let weight = patch_interpolate(patch, |rung| {
                rung_rate(
                    patch,
                    tile_composition,
                    flora,
                    forage,
                    rung,
                    take,
                    |def| {
                        if def.keeping == class.id {
                            def.yield_.provisions_per_biomass
                        } else {
                            NOT_THIS_CLASS
                        }
                    },
                    NOT_THIS_CLASS,
                )
            });
            (class.id.as_str(), weight)
        })
        .collect();
    crate::components::FoodMix::from_weights(provisions, weights, &keeping.plant_fallback_class)
}

/// The conversion rate this patch's crop would reach **on `rung`** —
/// [`patch_provisions_per_biomass`] asked about a rung the patch may not stand on yet (or may
/// already have passed). Its two callers each name a rung: [`tended_provisions`] asks
/// `PlantTended` for the wire's `tendedYield`, and [`rung_payoff`] asks whichever rung *its* caller
/// named — which is how `PlantField` gets asked, for the wire's `fieldYield`
/// (`snapshot::subsistence`). No helper of its own stands between them and this one; the retired
/// `patch_species_quality` was the last that did (see the managed-harvest gravestone below).
fn rung_provisions_per_biomass(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    rung: PlantPayoff,
) -> f32 {
    rung_rate(
        patch,
        tile_composition,
        flora,
        forage,
        rung,
        &TakeSelection::EVERYTHING,
        |def| def.yield_.provisions_per_biomass,
        forage.provisions_per_biomass,
    )
}

/// **The wire quote `0` uses for "this plant cannot climb this rung".** Distinct from a real ratio of
/// `0`, which cannot occur: a species that appears in a tile's basket has `share > 0`, and
/// `FloraConfig::validate` pins every yield vector positive.
pub const CANNOT_CLIMB_RATIO: f32 = 0.0;

/// **Which plant a `Cultivate`/`Sow` on this tile may commit to** — the legality rule, stated once
/// (`docs/plan_flora_roster.md` §4.3) and read by both the `assign_labor` rejection and the labor
/// arm's commit.
///
/// A selection is legal iff the roster knows it, the rung's `cultivation_ceiling` permits it
/// (`allows_cultivate` for the tended rung, `allows_sow` for the Field), **and it is in this tile's
/// basket** — resolved through [`tile_flora_composition`], never `FloraConfig::composition` on a raw
/// terrain, so a navigable hex's two-term basket is judged the way it is actually made.
pub fn species_is_legal_here(
    species: &str,
    composition: &[FloraShare],
    flora: &FloraConfig,
    ladder: &LadderConfig,
    rung: RungId,
) -> bool {
    composition.iter().any(|entry| {
        entry.species == species && species_climbs(species, entry.share, flora, ladder, rung)
    })
}

/// **The share a species must exceed to count as present in a tile's basket.** A zero-share entry is
/// a plant that is named on the tile and takes none of it — nothing to commit to, nothing to gather,
/// and nothing to publish. Shared with `intensification::interpolate_composition`, which drops the
/// members a blend has faded away to nothing on exactly this bar.
pub(crate) const NO_SHARE: f32 = 0.0;

/// **IS THIS PLANT ACTUALLY STANDING IN THIS BASKET?** — named on it *and* holding more than
/// [`NO_SHARE`] of it. The one spelling of the test, so the command boundary's take-selection gate
/// ([`resolve_take_selection`]) and the commitment's prune of that same selection
/// ([`crate::components::TakeSelection::pruned_for_commitment`]) cannot come to disagree about what
/// "it grows there" means.
pub fn species_stands_in(composition: &[FloraShare], species: &str) -> bool {
    composition
        .iter()
        .any(|entry| entry.species == species && entry.share > NO_SHARE)
}

/// **The plant a commitment falls to when the player named none** — the highest-share species in this
/// tile's basket that the rung permits. The composition is already sorted share-DESC then key-ASC (a
/// *total* order), so this is deterministic without a second sort.
///
/// `None` = **this ground grows nothing that can climb this rung** — an open-water fishery, an alpine
/// peak, a MixedWoodland asked to be sown. That is the `cultivation_ceiling` ruling working ("not
/// every plant climbs"), not a gap, and the caller turns it into a refusal.
pub fn default_species_for_rung(
    composition: &[FloraShare],
    flora: &FloraConfig,
    ladder: &LadderConfig,
    rung: RungId,
) -> Option<String> {
    composition
        .iter()
        .find(|entry| species_is_legal_here(&entry.species, composition, flora, ladder, rung))
        .map(|entry| entry.species.clone())
}

/// **Why a Cultivate/Sow may not commit this patch to this plant** — the species-side twin of
/// [`SiteRefusal`], in the same style (a small enum with a stable string key, the live value staying
/// serde-free). They are deliberately *separate* enums because they judge different things:
/// `SiteRefusal` judges **the land** (and is therefore a property of the tile the wire can publish
/// per-tile), while this judges **a selection against a rung** and only exists in the context of one.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SpeciesRefusal {
    /// The named key is not in `flora_config.json` at all.
    Unknown,
    /// The species exists but its `cultivation_ceiling` stops below this rung — an oak's mast is a
    /// wild harvest forever.
    CeilingTooLow,
    /// The species exists and climbs, but it does not grow on this tile.
    NotHere,
    /// **Nothing** in this tile's basket can climb this rung, so there is nothing to commit to.
    NothingClimbsHere,
}

impl SpeciesRefusal {
    /// Stable string key — the [`SiteRefusal::as_str`] convention.
    pub fn as_str(self) -> &'static str {
        match self {
            SpeciesRefusal::Unknown => "unknown_species",
            SpeciesRefusal::CeilingTooLow => "species_ceiling_too_low",
            SpeciesRefusal::NotHere => "species_not_here",
            SpeciesRefusal::NothingClimbsHere => "nothing_climbs_here",
        }
    }
}

/// **Resolve what a Cultivate/Sow on this tile would commit to** — the one seam the `assign_labor`
/// rejection and the labor arm's commit both read, so a selection the command accepted can never be
/// one the turn then refuses.
///
/// `selection` is the assignment's species choice (`None` = "pick for me"). `Ok` carries the species
/// key that will be committed; `Err` names why nothing can be.
pub fn resolve_committed_species(
    selection: Option<&str>,
    composition: &[FloraShare],
    flora: &FloraConfig,
    ladder: &LadderConfig,
    rung: RungId,
) -> Result<String, SpeciesRefusal> {
    match selection {
        Some(species) => {
            if species_is_legal_here(species, composition, flora, ladder, rung) {
                return Ok(species.to_string());
            }
            let Some(def) = flora.species.get(species) else {
                return Err(SpeciesRefusal::Unknown);
            };
            let _ = def;
            let climbs = flora.can_reach(species, ladder, rung);
            Err(if climbs {
                SpeciesRefusal::NotHere
            } else {
                SpeciesRefusal::CeilingTooLow
            })
        }
        None => default_species_for_rung(composition, flora, ladder, rung)
            .ok_or(SpeciesRefusal::NothingClimbsHere),
    }
}

/// **WHICH OF THESE PLANTS IS THE GROUND STILL OFFERING?** — the take selection's seam, the
/// selective gather's twin of [`resolve_committed_species`].
///
/// A named species is gatherable iff the roster knows it **and it is standing in the basket it is
/// judged against** ([`species_stands_in`]). **There is no rung gate**: this says what a crew
/// carries home from the stand that is standing, not what the ground may be committed to, so a
/// `wild`-ceiling species (an oak's mast, a fishery) is a perfectly good choice.
///
/// # THE TWO WAYS A NAME CAN BE WRONG ARE NOT THE SAME MISTAKE
///
/// - **A plant no roster carries** is a typo. `Err(key)` — the caller refuses and names it, because
///   the player asked for something that does not exist and nothing can be inferred from it.
/// - **A plant that simply does not stand here** is `Ok`, in the returned list. It is not a typo:
///   the ground moved. A commitment reweights the mix out from under a selection the player made
///   *before* it, so the very names this returns are ones that were legal when they were typed —
///   and the caller **prunes** them ([`TakeSelection::pruned_to`]) rather than refusing.
///
/// **Refusing the absent case is what broke a Field's every crew edit.** The mix a take narrows is
/// the patch's rung-reweighted one, so a sown Field carries only what was sown; a stored selection
/// naming a plant the player's own Sow had weeded out then refused the whole `assign_labor` — worker
/// count included — and the player could not clear it, because a chip is only drawn for a plant the
/// current mix still has. `Ok` with the stale names is what lets the command land and repair itself.
///
/// The whole basket ([`TakeSelection::is_everything`]) names no plant to be wrong about, so it
/// answers with nothing to prune.
pub fn resolve_take_selection<'a>(
    take: &'a TakeSelection,
    composition: &[FloraShare],
    flora: &FloraConfig,
) -> Result<Vec<&'a str>, &'a str> {
    let mut absent = Vec::new();
    for species in take.keys() {
        if species_stands_in(composition, species) {
            continue;
        }
        if !flora.species.contains_key(species) {
            return Err(species);
        }
        absent.push(species);
    }
    Ok(absent)
}

/// **What a patch pays, standing on `rung`** — in provisions/turn, through the *same* helpers the sim
/// itself quotes and pays each rung with, never a re-derivation of their arithmetic:
///
/// - **wild / anything below rung 2** — its long-run sustainable yield (MSY) on the patch's own wild
///   ecology, converted at the patch's **basket** rate. **A rung PAYOFF, not a take ceiling**: since
///   the harvest floor the take is constant escapement (`forage_escapement_ceiling`), which is
///   `r`-independent and so cannot compare two rungs at all — `r` is exactly what a rung buys;
/// - **tended** — [`tended_provisions`], the rung-2 payoff quote (the wire's `tendedYield`), which
///   rides `tended_ecology` and therefore **carries `cultivation.tended_regrowth_gain`**;
/// - **field** — the same MSY skim on the rung-3 curve. The retired `field_provisions` paid a flat
///   managed rate there instead; **no rung changes the DRAW** now, so rung 3 is the same shape as the
///   two beneath it.
///
/// That third bullet is the whole reason this exists. The rungs are compared as MSY (`r · K / 4`),
/// where `r` **does not cancel** between wild and tended — tending changes `r`, that is its payoff
/// — so any comparison built on capacity alone silently drops the regrowth gain and understates
/// rung 2 by exactly it. Rung 3 used to be a flat rate on the standing crop and not even the same
/// *shape* of number. One function, one shape at every rung, so a quote can never be assembled out
/// of the wrong shape again.
///
/// `tile_composition` is the **tile's** realized basket — the rung derives the patch's effective one
/// from it ([`patch_composition`]), so a quote and the payout it quotes read the same reweight.
pub fn rung_payoff(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    output_multiplier: f32,
    rung: PlantPayoff,
) -> f32 {
    // **ONE SHAPE AT EVERY RUNG** — the MSY skim on that rung's own curve, priced through that
    // rung's own basket and conversion. **No rung changes the DRAW**: rung 3 used to branch here into
    // a flat managed rate on a crop that was never drawn down, which is the model this arc retired
    // (see the gravestone on the managed-harvest family). What a rung buys is the *curve and the
    // capacity* the skim is taken from.
    forage_provisions(
        rung_msy_take(patch, forage, rung),
        rung_provisions_per_biomass(patch, tile_composition, flora, forage, rung),
        output_multiplier,
    )
}

/// **The patch a tile WOULD carry, had this crop been committed and the rung finished** — the
/// hypothetical every per-species quote is taken against: the rung's meter complete, **the tile's own
/// `K`**, and the standing crop that rung settles at.
///
/// **Its capacity is the tile's at every rung** (#433): no rung below 4 raises `K` and none lowers
/// it, so the hypothetical differs from the wild counterfactual only in what the patch's biomass is
/// *made of* — which the rate seams derive from the commitment through [`patch_composition`]. The
/// retired concentration term used to shrink this capacity to `share × gain`, which is exactly the
/// bug that made a commitment cost production.
///
/// `species = None` builds the **wild** counterfactual, which is the denominator of
/// [`commit_yield_ratio`] and the reason both sides of that ratio come out of one construction rather
/// than two.
///
/// **The standing crop is where a running patch actually stands, and that is load-bearing.** Every
/// rung is drawn down, so every one of them is quoted at the same MSY operating point a food-peak
/// skim settles a patch at (`fauna::MSY_BIOMASS_FRACTION`, `K/2`) — a Field included, since §4.10
/// retired the never-drawn-down managed harvest that had it quoted at its whole standing crop (see
/// the `settled_biomass_fraction` / `FULL_STANDING_CROP` gravestone below). What rung 3 buys is the
/// capacity that point is a fraction *of*. For a rung already built, that is the number the shipped
/// `tendedYield`/`fieldYield` read too.
///
/// # ⛔ IT CARRIES NO METER AT ALL, AND THAT IS THE ONE-POSITION LADDER PAYING OUT
///
/// It used to fabricate the completed rung (`complete_field` / `complete_cultivation`) so that the
/// rate seams' `is_field()` / `is_cultivated()` reads would land on the right one. **Every seam this
/// construction reaches is rung-**parameterised** now** — [`rung_payoff`] dispatches on the `rung`
/// argument (it is the one seam both the shipped `tendedYield` and `fieldYield` come off), and
/// `rung_material_payoff` asks [`rung_material_yields`] — so the hypothetical's own standing is read
/// by nothing, and stamping a position on a quote nobody paid for would be inventing one.
///
/// **This is also what keeps the ladder out of the quote path.** The position→standing pair may only
/// be written together with a `LadderConfig` in hand, and these quotes are memoized per
/// `(terrain, resource_terrain)` in `snapshot/flora_quotes.rs` with no config in scope. A fabricated
/// standing beside a zero position would be exactly the drift the pair exists to forbid.
fn hypothetical_patch(
    tile: UVec2,
    tile_capacity: f32,
    species: Option<&str>,
    ladder: &LadderConfig,
) -> ForagePatch {
    // **The TILE's own capacity, and the operating point every rung now settles at.** A Field used to
    // be quoted at its FULL standing crop because it was never drawn down; it is drawn down like
    // everything else now, so it settles where a Sustain skim leaves it.
    //
    // **The rung's capacity gain is NOT applied here** — [`rung_msy_take`] re-bases onto the
    // asked-about rung, and it must be the only place that does, or a quote taken through this
    // construction would carry the gain twice.
    let mut patch = ForagePatch::new(
        tile,
        tile_capacity,
        RungStanding::unstarted_on(ladder, ladder.branch_of_kind(SourceKind::Patch)),
    );
    patch.biomass = tile_capacity * crate::fauna::MSY_BIOMASS_FRACTION;
    if let Some(key) = species {
        patch.species = Some(key.to_string());
    }
    patch
}

/// **This species' share of a tile's basket** — [`NO_SHARE`] when the tile does not grow it. The one
/// lookup the per-species quotes take against the composition they are handed, so a quote's legality
/// check and its payoff read the same number.
fn share_of(composition: &[FloraShare], species: &str) -> f32 {
    composition
        .iter()
        .find(|entry| entry.species == species)
        .map_or(NO_SHARE, |entry| entry.share)
}

// **RETIRED: `settled_biomass_fraction` / `FULL_STANDING_CROP`** — *"a Field is quoted at its whole
// capacity because it is never drawn down"*. Every plant rung is drawn down now, so every rung
// settles at the same operating point a Sustain skim leaves it at (`fauna::MSY_BIOMASS_FRACTION`),
// and what rung 3 buys is the capacity that point is a fraction *of*.

/// **What this tile would pay per turn once committed to THIS plant and worked up to `rung`** —
/// provisions/turn, in the same units and at the same `output_multiplier` convention as the shipped
/// per-patch forecast quotes (`tendedYield`/`fieldYield`), so the client can substitute one for the
/// other with no arithmetic of its own.
///
/// The point of it being *per species* is that the shipped quotes are species-**blind**: they read
/// whatever the patch is already committed to (usually nothing), so a player choosing between crops
/// in the compose sheet is shown one number for every option. [`CANNOT_CLIMB_RATIO`] when the plant
/// cannot climb `rung` here.
// A per-species quote needs the whole tile context (where, how much land, how much standing crop,
// which plant, how much of the basket it is) plus both config tables and the rung — the same shape
// `forage_source_yield_preview` already carries, and none of it is derivable from the rest.
#[allow(clippy::too_many_arguments)]
pub fn commit_payoff(
    tile: UVec2,
    tile_capacity: f32,
    species: &str,
    composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    output_multiplier: f32,
    ladder: &LadderConfig,
    rung: RungId,
) -> f32 {
    if !species_climbs(species, share_of(composition, species), flora, ladder, rung) {
        return CANNOT_CLIMB_RATIO;
    }
    let patch = hypothetical_patch(tile, tile_capacity, Some(species), ladder);
    rung_payoff(
        &patch,
        composition,
        forage,
        flora,
        output_multiplier,
        PlantPayoff::of_rung(ladder, rung),
    )
}

/// **The FODDER (hay) committing this tile to THIS plant would pay per turn, on `rung`** (Flora Roster
/// F3, §5, Part D) — the fodder twin of [`commit_payoff`], so the crop picker can show a hay crop's
/// real value instead of the bare `0×` its provisions ratio reads. Built through the *same*
/// `hypothetical_patch` construction and the *same* payoff functions the sim pays with (the §4.3
/// "assert the quote against the payoff function" rule), so the published number and the payout cannot
/// drift. `0.0` for a plant that pays no fodder or cannot climb `rung` here.
///
/// **It takes a `rung` for the reason [`commit_payoff`] does**, and it did not always: F3 quoted the
/// Field arm alone, so the Cultivate row of the picker had nothing to state but a *sown Field's* hay.
/// The two rungs pay different amounts off different baskets, so one number cannot answer both.
#[allow(clippy::too_many_arguments)]
pub fn commit_fodder_payoff(
    tile: UVec2,
    tile_capacity: f32,
    species: &str,
    composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    output_multiplier: f32,
    ladder: &LadderConfig,
    rung: RungId,
) -> f32 {
    if !species_climbs(species, share_of(composition, species), flora, ladder, rung) {
        return 0.0;
    }
    let patch = hypothetical_patch(tile, tile_capacity, Some(species), ladder);
    rung_fodder_payoff(
        &patch,
        composition,
        forage,
        flora,
        output_multiplier,
        PlantPayoff::of_rung(ladder, rung),
    )
}

/// **What a patch pays in FODDER, standing on `rung`** — the fodder arm of [`rung_payoff`],
/// dispatching to the *same* helper the sim pays each rung with — [`rung_msy_take`] on that rung's
/// own curve, converted at [`rung_fodder_per_biomass`], because **every** rung is drawn down. Rung
/// 1 pays no *committed* fodder quote — a wild gather's hay is not a commitment's payoff — so it is
/// `0`, the same "cannot climb this rung" sentinel the ratios use.
pub fn rung_fodder_payoff(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    output_multiplier: f32,
    rung: PlantPayoff,
) -> f32 {
    // The fodder twin of [`rung_payoff`], on the identical shape — one harvest, split by account.
    forage_provisions(
        rung_msy_take(patch, forage, rung),
        rung_fodder_per_biomass(patch, tile_composition, flora, forage, rung),
        output_multiplier,
    )
}

// **RETIRED: `commit_trade_payoff` / `rung_trade_payoff`** (arc #527), with the trade-goods axis
// they quoted. What a cash crop actually pays is **materials** — see `commit_material_payoff`
// below, which is the replacement rather than a restoration: it answers per material instead of
// flattening every one of them into a single number, which is the whole reason the scalar went.

/// **The MATERIALS committing this tile to THIS plant would pay per turn, on `rung`** — the
/// replacement for the retired `commit_trade_payoff` (arc #527), and the number the crop picker's
/// cash-crop row states.
///
/// **A VECTOR, not a scalar, and that is the whole difference.** The retired quote answered "how
/// much trade", which a market could total but a player could not act on; this answers "0.29 fibre"
/// or "0.21 tobacco", which is what a cash crop *is*. Totalling it back into one number would be the
/// retired axis under a new name.
///
/// Built through the *same* `hypothetical_patch` construction and the *same* per-rung harvest
/// expression the sim pays with — [`rung_msy_take`] on that rung's own curve, rung 3 included,
/// since every rung is drawn down — so the published number and the payout cannot drift (the §4.3
/// "assert the quote against the payoff function" rule). **Empty** for a plant that pays no
/// material or cannot climb `rung` here, which a client must render as *no row*, never as a zero.
///
/// **Rows are merged per material id, in id order.** A mixed rung-2 basket can name one material
/// twice (cotton fibre beside hay straw), and those land in *different* batches in the store because
/// their readings differ — but `LocalStore::material_total` sums exactly this way, which is what
/// makes the quote checkable against what the band ends up holding.
#[allow(clippy::too_many_arguments)]
pub fn commit_material_payoff(
    tile: UVec2,
    tile_capacity: f32,
    species: &str,
    composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    output_multiplier: f32,
    ladder: &LadderConfig,
    rung: RungId,
) -> Vec<MaterialPayoff> {
    if !species_climbs(species, share_of(composition, species), flora, ladder, rung) {
        return Vec::new();
    }
    let patch = hypothetical_patch(tile, tile_capacity, Some(species), ladder);
    rung_material_payoff(
        &patch,
        composition,
        forage,
        flora,
        output_multiplier,
        PlantPayoff::of_rung(ladder, rung),
    )
}

/// **What a patch pays in MATERIALS, standing on `rung`** — the material arm of [`rung_payoff`],
/// dispatching to the *same* harvest each rung is paid on: [`rung_msy_take`] on that rung's own
/// curve, rung 3 included, since every rung is drawn down. Rung 1 pays no *committed* quote — a
/// wild gather's fibre is not a commitment's payoff — so it is empty, the same "cannot climb this
/// rung" sentinel the ratios use.
fn rung_material_payoff(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    output_multiplier: f32,
    rung: PlantPayoff,
) -> Vec<MaterialPayoff> {
    // Rung 1 pays no *committed* quote - a wild gather's fibre is not a commitment's payoff.
    if rung == PlantPayoff::Wild {
        return Vec::new();
    }
    // **The same take the other three accounts are priced on**, at this rung's own curve.
    let harvest_biomass = rung_msy_take(patch, forage, rung);
    // **The same rows `credit_material_yield` is handed, through the same expression** — the quote is
    // the payout's own arithmetic rather than a re-derivation of it.
    //
    // **ASKED AT `rung`, NEVER AT THE PATCH'S OWN STANDING**, which is `composition_for_rung`'s rule
    // stated for the material account: this function already knows which rung it is quoting, and
    // reading the hypothetical's standing here would hand a rung-3 quote rung 2's weeded basket and
    // its conversion gain. It is also what lets `hypothetical_patch` stop fabricating a meter.
    crate::materials_config::material_yield_totals(
        &rung_material_yields(patch, tile_composition, flora, forage, rung),
        harvest_biomass,
        output_multiplier,
    )
}

/// **What this tile pays per turn left WILD** — the denominator of [`commit_yield_ratio`], and the
/// same Sustain skim `rung_payoff` gives any uncommitted patch.
///
/// It takes the **composition** rather than nothing because a wild gather is no longer priced at a
/// map-wide constant (#433): you gather the whole basket, so you get *this tile's* basket average.
pub fn wild_payoff(
    tile: UVec2,
    tile_capacity: f32,
    composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    output_multiplier: f32,
    ladder: &LadderConfig,
) -> f32 {
    let patch = hypothetical_patch(tile, tile_capacity, None, ladder);
    rung_payoff(
        &patch,
        composition,
        forage,
        flora,
        output_multiplier,
        PlantPayoff::Wild,
    )
}

/// Can this plant climb `rung` on a tile where it holds `share` of the basket? The ceiling half of
/// [`species_is_legal_here`], split out for the quote path, which already has the share in hand.
fn species_climbs(
    species: &str,
    share: f32,
    flora: &FloraConfig,
    ladder: &LadderConfig,
    rung: RungId,
) -> bool {
    flora.can_reach(species, ladder, rung) && share > NO_SHARE
}

/// **What committing THIS tile to THIS plant is worth, against just gathering it wild** — the single
/// number the crop-picker decision turns on (`docs/plan_flora_roster.md` §4.3).
///
/// **It is the two published payoffs, divided — not a formula that reproduces them.** Both arguments
/// come from [`commit_payoff`] / [`wild_payoff`], i.e. from the functions the sim itself quotes and
/// pays each rung with, so the ratio and the payoffs it relates are one computation and cannot
/// disagree. Taking a ratio of *arithmetic* instead of a ratio of *payoffs* is exactly the bug this
/// signature exists to make unrepresentable: the previous version divided
/// `concentration × rate ÷ base_rate`, a **capacity**-based basis in which the ecology's `r` cancels
/// — but rungs 1–2 pay **MSY** (`r · K / 4`) and tending's payoff *is* that it scales `r` by
/// `cultivation.tended_regrowth_gain`, so every Cultivate ratio shipped at exactly half its true
/// value and told the player that tending a good delta crop *lost*.
///
/// `> 1.0` committing beats gathering the whole basket; `< 1.0` it is a loss — **a legal one the
/// player stays free to choose**, which is the whole decision, so this is never clamped and a sub-1
/// crop is never refused. [`CANNOT_CLIMB_RATIO`] when the plant cannot climb the rung (`payoff` is
/// then the same sentinel) or when the tile pays nothing wild.
pub fn commit_yield_ratio(payoff: f32, wild: f32) -> f32 {
    if wild <= 0.0 {
        return CANNOT_CLIMB_RATIO;
    }
    payoff / wild
}

/// Seed a full patch on every `FoodModuleTag` tile at Startup (idempotent — a world that already
/// carries patches, e.g. after a rollback restore, is skipped). Runs in the Startup chain after
/// `spawn_initial_world` has stamped the food-module tags. Mirrors `spawn_initial_herds`.
///
/// **The patch's cap is the TILE's, not a constant** — `forage.capacity_by_biome[tile.terrain]`, the
/// human food web's per-biome table (the mirror of `graze.capacity_by_biome`). A food-module tile
/// whose biome carries nothing human-edible (`NO_FORAGE_CAPACITY` — a glacier, a salt pan, a
/// deep-sea vent field: the module classifier tags these off their *tags*, not off anything growing
/// there) is seeded **no patch at all**, exactly as a zero-graze tile holds no `GrazePatch`: "no food
/// here" is an *absent* reading, never a zero one, and a zero-cap patch would be a permanently
/// Collapsing source with a zero reseed floor.
pub fn spawn_initial_forage(
    mut registry: ResMut<ForageRegistry>,
    labor_config: Res<LaborConfigHandle>,
    tiles: Query<(&Tile, &FoodModuleTag)>,
    ladder_config: Res<LadderConfigHandle>,
) {
    if !registry.patches.is_empty() {
        return;
    }
    let labor = labor_config.get();
    let forage = &labor.forage;
    // **Every fresh patch starts at the plant ladder's root** - read from the ladder once, here.
    let ladder = ladder_config.get();
    let root = RungStanding::unstarted_on(&ladder, ladder.branch_of_kind(SourceKind::Patch));
    for (tile, _module) in tiles.iter() {
        let capacity = tile_forage_capacity(forage, tile);
        if capacity <= NO_FORAGE_CAPACITY {
            continue;
        }
        let mut patch = ForagePatch::new(tile.position, capacity, root);
        patch.refresh_ecology_phase(&forage.ecology);
        registry.patches.insert(tile.position, patch);
    }
}

/// Per-turn forage regrowth (`TurnStage::Logistics`, alongside `advance_herds`): regrow every patch
/// toward its carrying capacity and refresh its ecology phase. Patches never despawn.
pub fn advance_forage_regrowth(
    mut registry: ResMut<ForageRegistry>,
    labor_config: Res<LaborConfigHandle>,
    tile_registry: Res<crate::resources::TileRegistry>,
    tiles: Query<&Tile>,
) {
    let labor = labor_config.get();
    let forage = &labor.forage;
    for patch in registry.patches.values_mut() {
        // **THE LAND OWNS `K`, recomputed fresh from the tile every turn** — the plant twin of
        // `fauna::ecological_carrying_capacity`'s one write, and the **only** place a patch's
        // capacity is set.
        //
        // **A RUNG MAY RAISE IT AND MAY NEVER LOWER IT** (#433). Rung 3 raises it: a sown field is
        // planted densely with the competitors pulled out, so it holds more standing crop than the
        // same ground wild ([`patch_carrying_capacity`], interpolating on the position like every
        // other rung quantity). The retired concentration term *shrank* capacity to `share × gain`
        // and threw the remainder away, which made a commitment cost production — that direction is
        // now a config rejection, not a convention.
        //
        // **Idempotent**, because the gain multiplies the TILE's capacity rather than the patch's
        // own: nothing is read back into itself, a retuned `capacity_by_biome` still reaches patches
        // already on the map, and a lapsed Field hands the capacity straight back on the next pass. A
        // patch whose tile is absent from the map keeps whatever capacity it was seeded with — which
        // is what lets test harnesses build synthetic patches on tiles that do not exist.
        if let Some(tile) = tile_registry
            .index(patch.tile.x, patch.tile.y)
            .and_then(|entity| tiles.get(entity).ok())
        {
            patch.carrying_capacity =
                patch_carrying_capacity(tile_forage_capacity(forage, tile), patch, forage);
        }
        regrow_patch(patch, forage);
    }
}

/// Per-turn cultivation feral/decay pass (`TurnStage::Logistics`, alongside `advance_forage_regrowth`).
///
/// **SHORTFALL IS THE DECAY** (`docs/plan_standing_upkeep.md` §2.4). The tended-crop *food* is not
/// paid here (the old even-split across all the owner's bands is retired): it is paid **place-local**
/// in the labor arm (`advance_labor_allocation`, Population) to the band whose Forage assignment
/// actually gathers the patch. This pass handles **decay/feral**, and it asks exactly one question —
/// *did anybody hold this rung this turn?*:
/// - The at-risk rung's [`RungDef::upkeep_demand`] is what holding it costs, per turn, forever. The
///   keepers on the `maintain` allocation supply [`ForagePatch::upkeep_supplied`] against it, and
///   whatever is left over is the shortfall — which **is** the amount the meter loses
///   ([`RungDef::upkeep_decay`]).
/// - A **fully unmaintained** cultivated patch bleeds the rung's whole demand: it drops below its own
///   cost so the patch reverts to a wild depletable gather patch, and keeps decaying toward 0 (owner
///   clears at 0 — the investment is fully lost, and re-preparing must re-accrue from wherever
///   progress landed). At the shipped rates that is `0.5`/turn on `plant:tended` and `0.9` on
///   `plant:farm`, which is **exactly** what the retired `decay_fraction_per_turn` bled.
/// - A **partly** maintained one bleeds the difference, and that is the whole reason the term is a
///   rate rather than a flag: half the hands means it slides at half rate, where the retired
///   `tended_this_turn` boolean made a crew of one and a crew of ten equally sufficient.
/// - An **abandoned** part-prepared patch's partial accrual decays the same way (walk away
///   mid-investment and the cleared ground grows back over) — a meter with progress on it is a meter
///   at risk, whether or not it ever completed.
///
/// **WORKING A PATCH NO LONGER SPARES IT, and that is the behavioural headline of this pass.** The
/// retired flag was set by *any* crew on the tile, so a patch somebody was **gathering** never
/// decayed and holding an improvement was free as long as you were taking from it. Holding and taking
/// are separate allocations now (§2.2), so a gathered-but-unmaintained patch does revert — at the
/// shipped demands, one keeper covers either plant rung.
///
/// **A GRACE first.** Nothing decays on the first turn of shortfall. Each patch carries a
/// [`ForagePatch::neglect_turns`] counter — reset whenever the demand was met, incremented whenever
/// it was not — and the bleed applies only while it *exceeds* the at-risk rung's own
/// [`RungDef::upkeep_grace_turns`]. A crew re-tasked for a couple of turns, a band that walked to
/// answer a raid: none of those cost the investment. The animal twin is the same counter gating the
/// shed in [`crate::fauna::advance_husbandry`] — one trigger, two penalties.
///
/// **The unwind is NEWEST-FIRST: one meter at a time, the highest rung with progress on it.** The
/// least-established improvement is the most fragile, so a Field bleeds to nothing *before* the tended
/// ground beneath it loses anything, and `cultivation_progress` **cannot move while `field_progress >
/// RUNG_UNSTARTED`**. Bleeding both at once produced an unrecoverable state: a gap in a `Sow` knocked
/// cultivation to `0.99`, and once the crew came back the running `Sow` marked the patch worked every
/// turn, so the tended rung could neither decay further nor re-accrue (only `Cultivate` accrues it, and
/// at most one improvement is ever in flight). The patch was stranded one hundredth below a rung it had
/// already paid for, permanently. Ordering the unwind makes that state unreachable by construction.
///
/// It still does *not* step a lapsing Field down to a tended patch: rung 3 unwinding to zero reveals
/// whatever rung 2 the ground already had — which may be nothing — and never pays the deserter a rung
/// they did not build.
///
/// **A lost rung is ANNOUNCED.** Crossing back below its own cost destroys a 25-turn investment's
/// payoff, so each decay call reports that edge and this pass pushes the rung's own feed line
/// (`CommandEventKind::Cultivate` / `Sow`) — once, on the transition, the way the animal web has always
/// announced a lost pen (`fauna::announce_pen_lost`). The long bleed to zero that follows says nothing
/// further: the loss already happened.
///
/// **Stage ordering.** Logistics runs *before* Population, so the [`ForagePatch::upkeep_supplied`]
/// this pass reads was written by the labor arm **last** turn (a one-turn lag) — a deliberate
/// carry-across-turns signal, exactly as the flag it replaced was. Each patch's supply is cleared here
/// after it is read, so the labor arm re-stamps it next Population stage. Net effect: a patch whose
/// keepers meet the demand every turn never decays; a patch whose keepers leave starts counting toward
/// its rung's grace one turn later. The plant counterpart of `fauna::advance_husbandry`'s decay side.
/// **Which rung's meter is unwinding on this patch right now** — the *newest* improvement that still
/// has progress banked on it, because the plant web unwinds newest-first (see
/// [`advance_cultivation`]). `None` for a wild patch: nothing has been built here, so there is nothing
/// to lose and no grace to spend.
///
/// **It is also the rung whose UPKEEP is due**, and that is one fact rather than two: what a patch
/// costs to hold is what it costs to hold *the thing it would otherwise lose*
/// (`docs/plan_standing_upkeep.md` §2.4). So a patch standing on `plant:tended` with a half-built Sow
/// on it owes the **field** rung's demand and bleeds the **field** meter — the same rung on both
/// sides, which is what makes the shortfall the sim bleeds and the shortfall the wire shows the same
/// number.
///
/// **One seam, four readers**, and that is the point: `advance_cultivation` bleeds the rung this
/// returns, the labor arm stamps its shortfall, and `snapshot_forage_patches` publishes *that* rung's
/// demand and remaining grace. Deriving the at-risk rung twice is how the wire comes to count down a
/// grace on a rung the sim is not touching.
///
/// **It asks the two meter comparisons with no verb in flight**
/// ([`crate::intensification::NOTHING_IN_FLIGHT`]) — the reading the retired `patch_keeping_meter`
/// gave for that case — rather than a second copy of them. Every caller here is outside the labor
/// arm and genuinely cannot see the band's queue, so the progress-only reading is the honest one —
/// and stating it as *"the keeping meter, absent a verb"* is what stops the two spellings drifting
/// the way they did while the eligibility gate carried one of them by hand.
pub fn patch_unwinding_rung<'a>(
    patch: &ForagePatch,
    ladder: &'a LadderConfig,
) -> Option<&'a RungDef> {
    patch_unwinding_key(patch).map(|key| ladder.rung(key))
}

/// **THE RUNG THIS PATCH'S POSITION IS SITTING IN** — the topmost rung carrying any work, which is
/// the rung a decay eats and the rung whose grace and rot rate govern. `None` on a wild patch, which
/// has nothing at risk.
///
/// It is **one read of the standing**, and the newest-first unwind falls out of it rather than being
/// a rule: the position eats from the top, so the rung being *raised* is at risk while it has any
/// credit, and the rung *held* is at risk once the one above it is empty.
pub fn patch_unwinding_key(patch: &ForagePatch) -> Option<RungId> {
    let standing = patch.standing();
    if standing.credit > NO_RUNG_CREDIT {
        return standing.raising;
    }
    (u32::from(standing.held_order) > crate::intensification::FIRST_RUNG_ORDER)
        .then_some(standing.held)
}

/// **Turns of SHORTFALL this patch can still absorb before its feral bleed starts** — the wire's
/// countdown, resolved through [`patch_unwinding_rung`] so it always describes the rung
/// [`advance_cultivation`] would actually bleed. `None` = a wild patch, with nothing at risk.
///
/// It reads the **upkeep's** grace, not the build's: on the plant branch the neglect trigger is an
/// unmet standing demand rather than an un-worked build, so both plant rungs declare
/// `build.grace_turns: null` and the live number lives in their `upkeep` block.
pub fn patch_neglect_grace_remaining(patch: &ForagePatch, ladder: &LadderConfig) -> Option<u32> {
    patch_unwinding_rung(patch, ladder).map(|rung| {
        crate::intensification::neglect_grace_remaining(
            patch.neglect_turns,
            rung.upkeep_grace_turns(),
        )
    })
}

/// **WHAT IT COSTS TO HOLD THIS PATCH THIS TURN**, in work units — **interpolated on the patch's own
/// standing** (`docs/plan_standing_upkeep.md` §2.8): a whole tended patch plus this Field's share of
/// the extra a Field demands. [`NO_UPKEEP_DEMAND`] on wild ground, which has nothing built on it to
/// hold, and on a patch one work unit into a Cultivate it is one fiftieth of the tended rung's rate.
///
/// # THE COST MOVES WITH THE BENEFIT, OR NOT AT ALL
///
/// A patch 1% into a Cultivate used to owe the **whole** rung's rate to hold a hundredth of a thing,
/// which was reported from play three times in one session. The payout interpolates now, so the
/// demand does too — an interim with one scaled and the other flat is a worse asymmetry than the
/// flat rate was. A queued upgrade therefore raises the keeping bill before it pays anything back,
/// and goes on raising it as the meter climbs: that is what makes an upgrade a decision rather than
/// a free ratchet.
///
/// **THE one definition**, reached by the decay pass, the labor arm's stamp and the snapshot alike —
/// so the demand the sim bleeds against, the demand the player is billed for and the demand the wire
/// shows can never be three different answers.
///
/// # IT SCALES WITH THE SIZE OF THE LAND, and the measure is [`patch_tender_loads`]
///
/// Both plant rungs declare `scaled_by: source_load` and quote their rate **per tender-load**, so a
/// rich alluvial patch costs more to hold than a thin steppe one. One tile is exactly what the load
/// measures — the tile's own `K` over `forage.cultivation.capacity_per_tender` — which is why the
/// tile's capacity is a **parameter here** rather than something the caller pre-scales: no caller can
/// pass a bare `1.0` by habit and quietly re-flatten the bill.
///
/// **The measure applies ONCE, across the interpolation**, because it rides inside each endpoint's
/// own `upkeep_demand` and both endpoints carry the same load. A Field half-raised on a tile of
/// `loads` therefore owes `loads × (tended + 0.5 × (field − tended))`, never the factor twice.
///
/// **It takes no verb any more.** The verb term existed because the demand *stepped* when a `Sow`
/// started on finished tended ground — the claim side and the payment side had to agree which meter
/// they meant across the Population→Logistics carry. There is no step left to carry: at the boundary
/// the interpolated demand is exactly the tended rung's, and it rises continuously from there. What
/// the verb still decides — *does this source claim a share at all before it has banked anything* —
/// is [`patch_claims_keeping`].
pub fn patch_upkeep_demand(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> f32 {
    let loads = patch_tender_loads(tile_capacity, forage);
    interpolate(&patch.standing(), |rung| {
        ladder.rung(rung.id).upkeep_demand(loads)
    })
}

/// **THE PLANT WEB'S SCALE MEASURE** — how many *tender-loads* a tile presents, `tile_capacity /
/// forage.cultivation.capacity_per_tender`. The exact twin of [`crate::fauna::herd_keeper_loads`],
/// which divides a herd's head count by the species' `animals_per_herder`: the web owns the ratio,
/// the rung owns the rate.
///
/// # ⛔ IT TAKES THE **TILE'S** `K`, NEVER [`ForagePatch::carrying_capacity`]
///
/// [`patch_carrying_capacity`] has already multiplied the tile's `K` by
/// `cultivation.field_capacity_gain`, **interpolated on the very ladder position the upkeep demand
/// interpolates on**. Reading the patch would therefore bill the gain and the rate's own climb
/// together, landing a Field near ten times a tended patch — a cost nobody chose. **The tile's `K` is
/// the size of the place; the gain is the rung's payout.** Callers resolve it through
/// [`tile_forage_capacity`], the single source of truth for the land's `K`.
///
/// # It is a MEASURE, not a demand — the ladder turns it into one
///
/// Both plant rungs declare `work_per_turn × scaled_by: source_load`, so `upkeep_demand = rate ×
/// loads`. [`NO_TENDER_LOAD`] where either term is not positive — barren ground, or a patch whose
/// tile is off the map — which is the same *"there is nothing here to keep"* the animal web's
/// `NO_KEEPER_LOAD` states.
/// **THE SIZE OF THE LAND UNDER A PATCH** — the tile's own `K` where the map has one, and the
/// capacity the patch was **seeded** with where it does not. Every plant seam that needs a
/// tender-load basis goes through this, so an absent tile reads one way across the whole web.
///
/// # ⛔ AN ABSENT TILE IS THE HARNESS CASE, AND THE TWO PASSES USED TO READ IT OPPOSITE WAYS
///
/// [`advance_forage_regrowth`] deliberately leaves `carrying_capacity` alone when the coord is not in
/// the `TileRegistry` — *"a patch whose tile is absent from the map keeps whatever capacity it was
/// seeded with, which is what lets test harnesses build synthetic patches on tiles that do not
/// exist"*. [`advance_cultivation`] resolved the same absence to [`NO_FORAGE_CAPACITY`] while its
/// comment claimed it looked the tile up *"exactly as `advance_forage_regrowth` looks it up"*, so
/// such a patch presented [`NO_TENDER_LOAD`], owed nothing, was never short, and **kept a finished
/// Cultivate or Field for ever with nobody on it**.
///
/// # ⛔ AND `ForagePatch::carrying_capacity` IS THE RIGHT FALLBACK ONLY BECAUSE THE TILE IS ABSENT
///
/// [`patch_tender_loads`] forbids reading the patch's capacity in the ordinary case, and rightly:
/// [`patch_carrying_capacity`] has already multiplied the tile's `K` by the rung's capacity gain, so
/// billing off it would charge the gain and the rate's own climb together. **Off-map that
/// multiplication never happened** — `advance_forage_regrowth` is the only writer of the field and
/// it skips exactly these patches — so the seeded number *is* the land's `K`, ungained, for as long
/// as the coord stays off the map.
/// **WHAT A CREW ON THIS PATCH OWES FOR ITS KEEPING** — the herd twin is
/// [`crate::fauna::herd_crew_keeping`]: the rung the patch holds and its stamped bill at the tile's
/// own tender-load, or `None` when the patch claims no keeping. The one reading the seed and the
/// compose-sheet query strike a prospective crew's keeping hands from (`docs/plan_site_crews.md`
/// §2.1).
///
/// ⛔ **THE DEMAND IS THE LIVE ONE, AT THE STATE THE NEXT TURN WILL FIND** — never the stamped bill
/// (`upkeep_demanded`). The stamp is struck before a turn's build accrual and stands until the next
/// turn's Logistics clears it, so between turns it describes the position the LAST turn started
/// from: a Cultivate in flight, or a pen that has just completed, would be quoted the old rung's bill
/// while the next turn bills the risen one. A quote is always about the next turn.
pub fn patch_crew_keeping(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    forage: &ForageLaborConfig,
    tile_capacity: Option<f32>,
    declared: Option<RungId>,
) -> Option<crate::fauna::CrewKeeping> {
    patch_claims_keeping(patch, ladder, patch_build_verb(patch, ladder, declared)).then(|| {
        crate::fauna::CrewKeeping {
            rung: patch.standing().held,
            demand: patch_upkeep_demand(
                patch,
                ladder,
                patch_land_capacity(patch, tile_capacity),
                forage,
            ),
        }
    })
}

pub fn patch_land_capacity(patch: &ForagePatch, tile_capacity: Option<f32>) -> f32 {
    tile_capacity.unwrap_or(patch.carrying_capacity)
}

pub fn patch_tender_loads(tile_capacity: f32, forage: &ForageLaborConfig) -> f32 {
    // NaN-safe by construction: every guard is a positive test, so a NaN input falls through to `0`
    // (no load) rather than sneaking past a negated comparison.
    let sane = tile_capacity > 0.0 && forage.cultivation.capacity_per_tender > 0.0;
    if !sane {
        return NO_TENDER_LOAD;
    }
    tile_capacity / forage.cultivation.capacity_per_tender
}

/// **GROUND THAT PRESENTS NOTHING TO TEND** — a tile with no forage capacity at all, or one that is
/// not on the map. Named because a bare `0.0` in a load position reads as a missing value rather than
/// the deliberate *"there is nothing here to keep"* it is. The plant twin of
/// [`crate::fauna::NO_KEEPER_LOAD`].
pub const NO_TENDER_LOAD: f32 = 0.0;

/// **ONE tender-load** — the measure at which both plant rungs' `upkeep.work_per_turn` is quoted, so
/// `rung.upkeep_demand(ONE_TENDER_LOAD)` reads back *"the work one tender-load costs"*. The plant twin
/// of [`crate::fauna::ONE_KEEPER_LOAD`], and the reading the **reference tile** presents by
/// construction: `cultivation.capacity_per_tender` ships at that tile's own `K`.
pub const ONE_TENDER_LOAD: f32 = 1.0;

/// **DOES THIS SOURCE DRAW ON THE BAND'S KEEPING POOL AT ALL?** — the boolean the three keeping seams
/// share (`docs/plan_standing_upkeep.md` §2.5/§4.6a): there is work on the ladder to hold, **or** a
/// verb in flight that is about to bank some.
///
/// # ⛔ THE VERB TERM IS THE ONE-TURN CARRY, AND DROPPING IT REOPENS A SHIPPED BUG
///
/// `site_keeping_claims` runs **before** the turn's build accrual and the capture reads the patch
/// **after** it. On the turn a build banks its first work, a claim resolved on the position alone
/// reads zero, the share comes back zero, and the capture then publishes `supplied 0` against a live
/// demand on a **staffed** keeping. That is the defect `patch_keeping_meter`'s verb term
/// was added for, and it survives here in the only form the interpolated demand still needs.
///
/// **Exhaustive on the verb, on purpose** — a new plant verb falling through to `false` would leave
/// its first turn unclaimed, which is precisely that bug.
pub fn patch_claims_keeping(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    improvement: Option<VerbId>,
) -> bool {
    let by_position = patch.ladder_position() > RUNG_UNSTARTED;
    // A verb another branch owns can never be in flight on a patch: the verb's branch declares the
    // source kind it applies to.
    let by_verb =
        improvement.is_some_and(|verb| ladder.verb_source_kind(verb) == Some(SourceKind::Patch));
    by_position || by_verb
}

// **RETIRED: `patch_is_maintaining`** — *"is this patch building or maintaining"*, the meter's own
// **fullness**, which used to decide who supplies the maintenance rate: the build crew below the
// meter's cost, the site's own crew at it (`docs/plan_standing_upkeep.md` §4.6a).
//
// **NOTHING ABOUT HOW FULL A METER IS DECIDES WHO PAYS.** The site's own crew owes the rate for
// every meter carrying work, from the first work banked until the last, and a build crew supplies
// nothing toward it. §2.4's autopsy names the two states the fullness test made unreachable, both
// reported from ordinary play: a **half-built** meter whose builders left could not be held at all
// — it was billed to a crew that was not there and bled its full rate with keepers idle in the role
// and no command that could aim them at it — and a **held** rung eroding to 99% flipped into
// *building*, where the next slice's queue would have had it displace the build the player actually
// ordered, then dip again the moment it was topped up.
//
// **RETIRED WITH IT: `patch_keeping_meter(patch, improvement)`.** It answered *which* of the two
// meters this turn's keeping spoke for, and there is only one meter now. Its two remaining jobs
// split cleanly: *how much* is [`patch_upkeep_demand`], which interpolates and needs no verb, and
// *does this claim at all* is [`patch_claims_keeping`], which keeps the verb term for the one-turn
// carry.

/// **WHAT HAS BEEN SUNK INTO THIS PATCH** — its [`ForagePatch::ladder_position`], in work units, and
/// [`RUNG_UNSTARTED`] for a wild patch.
///
/// It is the ordering key of [`crate::intensification::UpkeepFundMode::Priority`]: *most-invested
/// first*, so a band that cannot cover its whole plant web funds the Field before the garden and
/// lets the marginal ground rot.
///
/// **The position IS "what did this cost me"**, which is what the retired stored-cost reading was
/// approximating. It used to read the at-risk meter's *stamped cost* rather than its progress,
/// deliberately, so a meter eroding under a shortfall would not slide down the priority order
/// exactly as it started to need the hands — that hazard is real and is accepted here: a source
/// really is worth less once it has rotted, and there is no stamped cost left to prefer.
pub fn patch_at_risk_cost(patch: &ForagePatch) -> f32 {
    patch.ladder_position()
}

/// **THE WORK THE AT-RISK METER WAS OWED THIS TURN, AND THE KEEPING POOL OWES ALL OF IT**
/// (`docs/plan_standing_upkeep.md` §2.4/§4.6a).
///
/// **A meter carrying work is billed to the patch's own crew at any fullness** — from the
/// first work banked until the last — and a build crew supplies nothing toward it. What a crew
/// mid-`Cultivate` owes is what a finished tended patch owes, and it is owed to the same hands. The
/// retired fullness test is what made a half-built meter unholdable and a dipped rung the builders'
/// business again; `patch_is_maintaining`'s gravestone above carries both autopsies.
///
/// `keeping_share` is this source's slice of that pool (`systems::labor::site_keeping_claims`) — a
/// work amount, not a crew, because a pool does not divide into whole people.
///
/// [`NO_UPKEEP_DEMAND`] where there is no work on the ladder and none being started: nothing is
/// owed, so nothing can be short.
pub fn patch_upkeep_supply(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    improvement: Option<VerbId>,
    keeping_share: f32,
) -> f32 {
    if patch_claims_keeping(patch, ladder, improvement) {
        keeping_share
    } else {
        NO_UPKEEP_DEMAND
    }
}

/// **THE BILL THE KEEPING IS JUDGED AGAINST** — [`ForagePatch::upkeep_demanded`] where a band
/// answered for this source, and the live [`patch_upkeep_demand`] where none did.
///
/// **One function, three readers** — the decay pass, the published shortfall and the published rot —
/// so what the sim bleeds, what the wire bills and what the wire forecasts cannot be three different
/// demands. The `None` arm is what keeps an **abandoned** patch honest: nobody was handed a bill, so
/// the whole of the live one went unmet and the ground reverts.
pub fn patch_keeping_basis(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> f32 {
    patch
        .upkeep_demanded
        .unwrap_or_else(|| patch_upkeep_demand(patch, ladder, tile_capacity, forage))
}

/// **WHAT HOLDING THIS PATCH SWALLOWS OF ONE MATERIAL, PER TURN** — the material twin of
/// [`patch_upkeep_demand`], interpolated over the same [`RungStanding`] and scaled by the same
/// tender-load, because the rung reads one `scaled_by` for both currencies
/// (`docs/plan_standing_upkeep.md` §2.7).
///
/// [`NO_UPKEEP_DEMAND`] for a rung that names no material — which is **every plant rung on the
/// shipped ladder**. The seam exists because the route branch and any future rung will name one, and
/// because a per-web asymmetry here would be a second model.
pub fn patch_upkeep_material_demand(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
    material: &str,
) -> f32 {
    let loads = patch_tender_loads(tile_capacity, forage);
    interpolate(&patch.standing(), |rung| {
        ladder.rung(rung.id).upkeep_material_demand(material, loads)
    })
}

/// **EVERY MATERIAL THIS PATCH'S KEEPING WILL BE BILLED FOR THIS TURN**, with the interpolated
/// per-turn amount — the settlement's claim list, and the map the labor pass stamps onto
/// [`ForagePatch::upkeep_materials_demanded`].
///
/// It walks the ids named by the rung the patch **holds** and the rung it is **raising**, because
/// [`interpolate`] reads both endpoints and an id named by only one of them still has a positive
/// interpolated demand. Amounts at or below [`NO_UPKEEP_DEMAND`] are dropped, so an empty map is the
/// honest *"this rung eats no material"*.
pub fn patch_upkeep_material_demands(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> BTreeMap<String, f32> {
    let standing = patch.standing();
    let mut demands = BTreeMap::new();
    for id in crate::intensification::standing_material_ids(&standing, ladder) {
        let amount = patch_upkeep_material_demand(patch, ladder, tile_capacity, forage, &id);
        if amount > NO_UPKEEP_DEMAND {
            demands.insert(id, amount);
        }
    }
    demands
}

/// **THE MATERIAL BILL THE KEEPING IS JUDGED AGAINST** — the stamped
/// [`ForagePatch::upkeep_materials_demanded`] where a band answered for this patch, and the live
/// [`patch_upkeep_material_demands`] where none did. [`patch_keeping_basis`]' own rule, in the second
/// currency, and for its reason: a demand that moves within the turn is only safe to read once.
pub fn patch_material_keeping_basis<'a>(
    patch: &'a ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> Cow<'a, BTreeMap<String, f32>> {
    if patch.upkeep_demanded.is_some() {
        Cow::Borrowed(&patch.upkeep_materials_demanded)
    } else {
        Cow::Owned(patch_upkeep_material_demands(
            patch,
            ladder,
            tile_capacity,
            forage,
        ))
    }
}

/// **WHAT THIS PATCH'S AT-RISK METER WILL LOSE ON THE NEXT DECAY PASS**, in work units — what
/// the **next** [`advance_cultivation`] will take off it, quoted through the rung's own
/// [`RungDef::meter_rot`] seam so the published number and the pass that applies it cannot use two
/// different rates.
///
/// **It is a forecast the sim can make exactly, not an estimate**: that pass judges the supply this
/// turn has just stamped, so the bleed is already determined — `RungDef::meter_rot` states the
/// ordering. It is `0` for as long as the grace forgives the shortfall.
///
/// **The build countdown's denominator and the wire's `meterRotPerTurn` are this one number**: what
/// eats a build is not the maintenance rate (the site's own crew owes that whatever the builders
/// do) but the ground going backwards under them.
///
/// [`NO_UPKEEP_DECAY`] on a wild patch, on one whose keeping covers its demand, and on one still
/// inside its rung's grace.
pub fn patch_meter_rot(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> f32 {
    patch_unwinding_rung(patch, ladder).map_or(NO_UPKEEP_DECAY, |rung| {
        // **Against the bill that was issued**, not the rung's own declared rate — the demand this
        // web owes is interpolated *and* scaled by the tile's tender-loads, so the rung's number is
        // not what these keepers were asked for.
        rung.meter_rot_against(
            patch_keeping_basis(patch, ladder, tile_capacity, forage),
            patch.upkeep_supplied,
            patch.neglect_turns,
        )
    })
}

/// **Does the sim's neglect counter tick on this patch's keeping as it stands right now?** — the
/// wire's `upkeepNeglected`. It is the `short` test [`advance_cultivation`] feeds
/// `ForagePatch::neglect_turns` (any unmet work, or any unmet material), lifted into one function so
/// the published flag and the counter cannot disagree.
pub fn patch_is_neglected_now(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> bool {
    crate::intensification::keeping_is_short(
        patch_keeping_basis(patch, ladder, tile_capacity, forage),
        patch.upkeep_supplied,
        &patch_material_keeping_basis(patch, ladder, tile_capacity, forage),
        &patch.upkeep_materials_supplied,
    )
}

/// **WHAT WENT UNMET THIS TURN**, in work units — [`patch_upkeep_demand`] less what the meter's own
/// crew supplied, floored at zero. Exactly what [`RungDef::upkeep_decay`] bleeds off the at-risk meter once
/// the shortfall has outlasted that rung's grace.
///
/// **It is DERIVED, never stored, and that is what keeps an unworked patch honest.** The labor arm
/// only visits sources some band is assigned to, so a stored shortfall would read a tidy `0` on
/// exactly the patches that are bleeding — a wire row saying *"demand 0.75, supplied 0, shortfall 0"*
/// while the sim reverts the ground underneath it.
pub fn patch_upkeep_shortfall(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> f32 {
    upkeep_shortfall(
        patch_keeping_basis(patch, ladder, tile_capacity, forage),
        patch.upkeep_supplied,
    )
}

/// **The MAINTAIN activity's own `workers_needed`** — whole keepers to meet
/// [`patch_upkeep_demand`], `0` on a wild patch. The plant twin of the herd row's, and the readout
/// that makes the standing cost legible: *"this wants 1, you have 0"*.
///
/// **IT IS PUBLISHED WHILE THE METER IS STILL BEING BUILT TOO**, and it means exactly the same thing
/// there: the site's own crew owes the rate from the first work banked, so these are the hands that
/// hold a half-built meter as much as a finished one. It is **not** a minimum viable build crew —
/// a build crew supplies nothing toward the rate (`docs/plan_standing_upkeep.md` §4.6a), so a lone
/// builder against a demand of `2.0` still banks its whole turn's work.
///
/// **IT IS `ceil` OF THE INTERPOLATED DEMAND, not of the at-risk rung's own rate.** Reading the
/// rung would say *"two hands"* about a patch one work unit into a Cultivate that is billed a
/// fiftieth of a hand — the readout and the bill describing different sources, which is exactly the
/// drift the demand seam exists to prevent. It rounds **up**, so any live demand at all asks for at
/// least one keeper: you cannot send a fiftieth of a person.
///
/// **AND IT IS `ceil` OF THE BILL, THE SAME [`patch_keeping_basis`] THE ROW'S OTHER TWO TERMS READ.**
/// The wire states the identity `upkeepWorkersNeeded == ceil(upkeepDemand / PER_WORKER_OUTPUT)` and
/// tells the client to do no arithmetic of its own, so a second reading here is a row that
/// contradicts itself: the bill is stamped *before* the turn's build accrual, so the live demand at
/// capture is already the higher number, and a patch mid-`Sow` published *"wants 3, you have 2"*
/// beside a shortfall of zero.
pub fn patch_upkeep_workers_needed(
    patch: &ForagePatch,
    ladder: &LadderConfig,
    tile_capacity: f32,
    forage: &ForageLaborConfig,
) -> u32 {
    let demand = patch_keeping_basis(patch, ladder, tile_capacity, forage);
    if demand <= NO_UPKEEP_DEMAND {
        return NO_CREW_ON_THIS_ACTIVITY;
    }
    (demand / crate::intensification::PER_WORKER_OUTPUT).ceil() as u32
}

#[allow(clippy::too_many_arguments)] // a Bevy system: one parameter per resource it reads or writes
pub fn advance_cultivation(
    mut registry: ResMut<ForageRegistry>,
    ladder_config: Res<LadderConfigHandle>,
    labor_config: Res<LaborConfigHandle>,
    tile_registry: Res<crate::resources::TileRegistry>,
    tiles: Query<&Tile>,
    mut event_log: ResMut<CommandEventLog>,
    tick: Res<SimulationTick>,
    // **The bands working each patch** — the `band=` a decay line links to.
    bands: Query<(
        &crate::components::BandId,
        &crate::components::PopulationCohort,
        &crate::components::LaborAllocation,
    )>,
) {
    let ladder = ladder_config.get();
    let labor = labor_config.get();
    let forage = &labor.forage;
    for patch in registry.patches.values_mut() {
        // **THE SIZE OF THE LAND UNDER THIS PATCH** ([`patch_land_capacity`]) — the tile's own `K`,
        // because the plant upkeep is quoted **per tender-load** (`patch_tender_loads`) and one tile
        // is what a load measures. A patch whose coord is **not on the map** keeps the capacity it
        // was seeded with, exactly as `advance_forage_regrowth` keeps it: that is the synthetic
        // off-map patch the regrowth pass documents as supported, and reading it as barren here left
        // it owing nothing and holding a finished rung for ever with nobody on it.
        let tile_capacity = patch_land_capacity(
            patch,
            tile_registry
                .index(patch.tile.x, patch.tile.y)
                .and_then(|entity| tiles.get(entity).ok())
                .map(|tile| tile_forage_capacity(forage, tile)),
        );
        // **Newest first, through the one seam the wire reads too.** Exactly one meter is ever at
        // risk — the Field while it has anything left, then the tended ground under it — and that
        // rung owns *both* halves of the question, because the grace sits inside the same `upkeep`
        // block as the demand it forgives. Every number here is the ladder's
        // (`crate::intensification`), so a rung can be retuned without this system knowing what it
        // says.
        let at_risk = patch_unwinding_rung(patch, &ladder);
        // **The shortfall is DERIVED here rather than read off the patch**, and that is what makes
        // an abandoned patch decay at all: the labor arm stamps a shortfall only on patches some
        // band is working, so a patch nobody works would otherwise report a tidy `0` unmet — the
        // exact state that must bleed. What the crew supplied is the one thing stored, because it is
        // the one thing a crew authors.
        //
        // **This pass cannot see a band's declared builds and does not need to** ([`NOTHING_IN_FLIGHT`]):
        // it runs a whole stage after the accrual that banked the turn's work, so any meter a verb
        // is filling already carries progress and answers on the progress term alone.
        // **THE BILL THE KEEPERS WERE HANDED, not the one that has since risen** — see
        // `ForagePatch::upkeep_demanded`. Judging the lagged supply against a demand that moved
        // under it makes a fully-staffed source permanently short the moment its meter climbs.
        let demand = patch_keeping_basis(patch, &ladder, tile_capacity, forage);
        // **AND THE MATERIAL HALF OF THE SAME BILL** — the stamped
        // `ForagePatch::upkeep_materials_demanded` where a band answered, the live interpolated
        // demand where none did. Empty on every plant rung the ladder ships, so everything below is
        // byte-identical for them.
        let material_demand = patch_material_keeping_basis(patch, &ladder, tile_capacity, forage);
        // **HOW SHORT, as a fraction of what was asked** — what the decay actually rides
        // (`crate::intensification::upkeep_shortfall_fraction`). The absolute shortfall still gates
        // the counter, because *any* unmet work is an unmet turn.
        //
        // **This covers a BUILD in flight as well as a held rung**, and it is the same subtraction
        // for both: the maintenance rate is owed either way, and only the supplier moved. A build
        // crew below the rate leaves a shortfall and the meter goes backwards; one exactly at it
        // holds; one above it banks the surplus (`RungDef::build_accrual`).
        // **THE WORST OF THE TWO CURRENCIES, and one counter for both**
        // (`docs/plan_standing_upkeep.md` §4.9 item 12). The amounts stay separate — a full store
        // must not paper over missing hands — so the fraction the decay rides is the `max` and the
        // grace is tripped by **either**. No new dial, and no second counter free to disagree.
        let shortfall_fraction = crate::intensification::keeping_shortfall_fraction(
            demand,
            patch.upkeep_supplied,
            &material_demand,
            &patch.upkeep_materials_supplied,
        );
        // **The one predicate the wire's `upkeepNeglected` reads too.**
        let short = patch_is_neglected_now(patch, &ladder, tile_capacity, forage);
        drop(material_demand);
        if !short {
            // The demand was met (or there was none to meet). Forgive whatever neglect had
            // accumulated, so the grace is about *consecutive* shortfall rather than a lifetime
            // budget.
            patch.neglect_turns = NEGLECT_NONE;
        } else {
            patch.neglect_turns = patch.neglect_turns.saturating_add(1);
            if let Some(rung) = at_risk {
                // **The decay is PROPORTIONAL to the shortfall, at the rung's own rate, past the
                // grace** — three dials answering three questions (how much work holding this wants,
                // how fast it rots when you stop, how long before it starts) where the shortfall
                // used to *be* the decay and the first two were welded together. `upkeep_decay` owns
                // both the rate and the grace comparison, so this system never restates the `>` that
                // decides whether the penalty is biting.
                let decay = rung.upkeep_decay(shortfall_fraction, patch.neglect_turns);
                if decay > NO_UPKEEP_DECAY {
                    // **ONE CALL, AND THE UNWIND IS ARITHMETIC.** The position falls; because a
                    // Field's range sits above the tended rung's, the Field is consumed first and
                    // the ground beneath it is untouched until the Field is wholly gone. The
                    // newest-first rule this pass used to spell out is now a property of the number
                    // — including the ORDER these announce in, which is the order they were lost.
                    //
                    // **TWO EDGES, TWO IMPORTANCES** (`intensification::rung_decay_edges`): a rung
                    // whose position leaves its top is SLIPPING (Info), and one whose position
                    // falls to the top of the rung beneath has LOST every unit of its work (Alert).
                    // The spans are read before the decay — the Field's price lapses with its meter.
                    let was = patch.ladder_position();
                    let before = patch.clone();
                    let owner = patch.owner;
                    patch.decay_ladder(decay, &ladder);
                    let mut edges = crate::intensification::rung_decay_edges(
                        &ladder,
                        ladder.branch_of_kind(SourceKind::Patch),
                        was,
                        patch.ladder_position(),
                        |rung| patch_rung_span(&before, rung.rung_id(), &ladder),
                    );
                    crate::intensification::settle_achieved_losses(
                        &ladder,
                        &mut edges,
                        &mut patch.peak_rung,
                    );
                    if let Some(owner) = owner.filter(|_| !edges.is_empty()) {
                        let tile = patch.tile;
                        let candidates: Vec<_> = bands
                            .iter()
                            .filter_map(|(band, cohort, allocation)| {
                                let crew: u32 = allocation
                                    .assignments
                                    .iter()
                                    .filter(|row| {
                                        matches!(
                                            row.target,
                                            crate::components::LaborTarget::Forage {
                                                tile: worked, ..
                                            } if worked == tile
                                        )
                                    })
                                    .map(|row| row.workers)
                                    .sum();
                                (crew > 0).then_some((cohort.faction, *band, crew))
                            })
                            .collect();
                        crate::intensification::announce_rung_decay(
                            &mut event_log,
                            tick.0,
                            owner,
                            crate::intensification::site_band_for(&candidates, owner),
                            &ladder,
                            patch.tile,
                            patch.ladder_position(),
                            &edges,
                        );
                    }
                }
            }
        }
        // **Losing ground needs no flag**: a meter below its cost derives its own rung's verb
        // ([`patch_build_verb`]), so the labor arm sees a build in flight next Population stage
        // without anything being stamped here.
        //
        // **The turns estimate**, on the one-turn cycle: a build the player abandoned must stop
        // publishing a finish date, and the labor arm re-stamps it this turn if a crew is still on it
        // (Logistics runs before Population).
        //
        // **Through [`ForagePatch::clear_build_estimate`]**, the one definition of what that scratch
        // is — shared with the snapshot's foreign-builder redaction, so the two cannot come to hold
        // different ideas of which fields the labor arm stamps.
        patch.clear_build_estimate();
        // **And this turn's supply**, on the same cycle and for the same reason: it describes the
        // keepers that held the patch, so a patch whose keepers have gone must stop reporting what
        // they paid. Clearing it is also what re-arms this pass — next turn's shortfall is the whole
        // demand again unless somebody restates it.
        patch.upkeep_supplied = NO_UPKEEP_DEMAND;
        patch.upkeep_hands = crate::fauna::NO_HANDS;
        patch.upkeep_toe.clear();
        patch.upkeep_demanded = None;
        // **The material half rides the same cycle**, and for the same reason: it is this turn's
        // bill and this turn's payment, so next turn's shortfall is the whole demand again unless a
        // band restates it.
        patch.upkeep_materials_demanded.clear();
        patch.upkeep_materials_supplied.clear();
    }
}

/// Apply one turn of **pure logistic** regrowth toward the patch's carrying capacity and refresh its
/// ecology phase. Unlike a wild herd (`fauna::regrow_biomass`, which crashes below the Allee
/// threshold and despawns), a patch has no critical-depensation crash — a depleted (feral) patch
/// always recovers, and patches never despawn.
///
/// **Reseed floor.** `logistic_regrowth` returns `0` at `biomass == 0`, so a patch driven to exactly
/// `0` (repeated Eradicate + f32 underflow, `take_fraction = 1.0`, or a restored snapshot carrying
/// `biomass = 0`) would otherwise be stuck at `0` forever — contradicting the "always recovers"
/// invariant. To model plants reseeding from surrounding vegetation, a depleted patch is first lifted
/// to a small standing crop (`reseed_floor_fraction × carrying_capacity`) before regrowth, so it
/// recovers from that floor via the normal logistic curve. The lift only touches patches below the
/// floor — a healthy patch is untouched — and the floor is small (below `collapse_fraction`), so
/// Eradicate still crashes a patch hard into the Collapsing band; it just can't hold it at `0`.
///
/// **The patch's OWN ecology** ([`patch_ecology`]), never `forage.ecology` reached for directly: a
/// tended patch regrows on the boosted `r` its rung bought, which is what makes its faster MSY a
/// harvest the land can actually sustain rather than a promise the stock cannot keep. The animal
/// mirror is `fauna::regrow_biomass`, which resolves `herd_ecology` for exactly this reason.
fn regrow_patch(patch: &mut ForagePatch, forage: &ForageLaborConfig) {
    // **What the stand WAS**, so the take's growth-share backstop has a realized growth to share
    // (`ForagePatch::growth_this_turn` — the plant twin of `Herd::biomass_before_regrowth`).
    // Logistics regrows before Population gathers, so by take time this is a measurement.
    patch.biomass_before_regrowth = patch.biomass;
    let ecology = patch_ecology(patch, forage);
    // The reseed lift + logistic step is the shared plant curve (`fauna::reseeding_logistic_regrowth`),
    // so the human-edible forage stock and the animal-edible graze stock can never drift apart.
    patch.biomass = reseeding_logistic_regrowth(
        patch.biomass,
        patch.carrying_capacity,
        ecology.regrowth_rate,
        forage.reseed_floor_fraction,
    );
    patch.refresh_ecology_phase(&ecology);
}

/// **THE STAND AS NEXT TURN'S TAKE WILL FIND IT** — a clone with one Logistics regrowth applied,
/// and the plant twin of [`crate::fauna::next_turns_quarry`]. Nothing here touches the caller's
/// patch.
///
/// It exists for the same reason its animal twin does: every consumer of a forecast resolves it
/// **after** the Population take, so `ForagePatch::growth_this_turn` read there has already been
/// drawn back down by the very gathering the growth-share backstop exists to pay. Projecting one
/// turn forward is [`project_realized_forage`]'s loop body stopped after its first step
/// (`regrow` → read the room), so *"a forecast regrows first"* is one expression on this web too.
///
/// **It does not gather, tend or bleed** — those need a world, and the projection makes the same
/// simplification, so the forecast and the steady rate the work board publishes stay two readings of
/// one model.
pub fn next_turns_stand(patch: &ForagePatch, forage: &ForageLaborConfig) -> ForagePatch {
    let mut stand = patch.clone();
    regrow_patch(&mut stand, forage);
    stand
}

/// **The rung a patch stands on, as a key** — the plant ladder resolved top-down for one patch (sown →
/// `plant:farm`, cultivated → `plant:tended`, else `plant:wild`), for the callers that want to walk the ladder from it (`LadderConfig::above_id`, and the
/// `RungId`-taking seams like [`resolve_committed_species`]) instead of reading a record's dials.
///
/// It exists so the "sown → field, cultivated → tended, else wild" test has exactly **one** home: a
/// projection that re-derived it from `is_cultivated()` at its own call site is the second copy this
/// seam was created to prevent.
pub(crate) fn patch_rung_key(patch: &ForagePatch) -> RungId {
    patch.standing().held
}

/// The forage counterpart of `fauna::hunt_take`: resolve the **escapement ceiling**, cap it by the
/// gathering crew's throughput (`workers × per_worker_biomass_capacity × seasonal`), clamp to the
/// patch's remaining biomass, and convert the take to provisions (× the caller's productivity
/// `output_multiplier`). Returns the provisions gathered.
///
/// **The two webs' take paths are the same expression** (`docs/plan_harvest_floor.md` §1):
/// `min(crew throughput, max(0, B − floor·K))`. The **floor** is a fraction of `K` the assignment
/// carries (`0.5` holds the patch on its most productive biomass, `0` strips it).
///
/// **`hands` is the TAKE crew and there is no build term in the expression at all**
/// (`docs/plan_standing_upkeep.md` §2.2). A build on this patch is its own allocation with its own
/// hands, so what the gatherers carry does not depend on what the builders beside them are doing.
///
/// ⛔ **IT IS A FRACTIONAL HAND COUNT** (`docs/plan_site_crews.md` §2.1): a site's crew keeps the
/// site first and collects with what is left, and `crew − keep_hands` is rarely whole. Rounding it
/// to people would throw the remainder away — the waste the site crew exists to remove — and the
/// take is linear in hands, so a fraction is exact.
///
/// The take resolves the patch's **conversion rate** off its own basket as well as its ecology, so
/// it carries the tile's composition and the flora table alongside the forage config — one extra
/// reference each, not one extra model.
///
/// **WHAT THE CREW IS HERE FOR is `take_species`** (the selective gather). Empty — the default —
/// takes the whole basket and is byte-identical to the take before the selection existed. Naming
/// plants scales the escapement ceiling by their summed share, converts at *their* basket average
/// ([`narrowed`]), and draws down **only what was taken**: gathering the wheat does not trample the
/// cotton, so the biomass hit is never scaled back up to the whole stand.
#[allow(clippy::too_many_arguments)]
pub(crate) fn forage_take(
    patch: &mut ForagePatch,
    tile_composition: &[FloraShare],
    hands: f32,
    floor: f32,
    // **Which plants this crew carries home** — empty is the whole basket.
    take_species: &TakeSelection,
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    output_multiplier: f32,
    // **This crew's resolved BASKET tier**, in biomass/worker before the season — see
    // `forage_per_worker_biomass`.
    per_worker_biomass_capacity: f32,
    seasonal: f32,
) -> Scalar {
    // The stance's escapement ceiling + the gather throughput, both from the shared helpers the
    // pre-commit forecast (`forage_forecast`) reads — the take and the forecast can never disagree.
    // The ceiling is `r`-independent, so unlike the retired MSY skim it does **not** vary with the
    // patch's rung: what a tended patch buys is a faster refill, which shows up next turn as more
    // stock standing above the floor. One call still serves rungs 1 and 2 alike.
    // **THE SELECTION SCALES THE OFFER, and nothing else about it.** Only the named plants' share of
    // the stand is standing there to be carried home, so the ceiling and the standing-crop clamp
    // below are both taken on that share. `WHOLE_BASKET` when the crew named nothing.
    let selected = selected_biomass_share(
        &patch_composition(patch, tile_composition, flora, forage),
        take_species,
    );
    // **THE ROOM *OR* THE GROWTH SHARE** ([`patch_take_room`]), not the raw escapement room: a stand
    // pushed below its own floor by the `K` its Sow raised still hands over the share of this turn's
    // growth the player's floor left takeable. At `floor = 1.0` the share is `× 0`, so "leave the
    // whole stand standing" is unchanged.
    let take_ceiling = patch_take_room(patch, floor) * selected;
    // **`workers` IS THE TAKE CREW, and it is the only crew in this expression**
    // (`docs/plan_standing_upkeep.md` §2.2). A build and a keeping on this same patch are their own
    // allocations with their own hands; nothing they do scales what these gatherers carry. The
    // retired `yield_fraction_while_building` multiplied this term to say *"the crew is clearing,
    // not gathering"* — which is a statement the player now makes by putting the hands where they
    // want them, rather than one the sim derives from a fraction.
    let worker_cap = hands * forage_per_worker_biomass(per_worker_biomass_capacity, seasonal);
    let take = worker_cap
        .min(take_ceiling)
        .max(0.0)
        // The selected species' own standing crop — belt-and-braces beside the ceiling, which is
        // already `≤ B × selected` for any floor `≥ 0`, and the honest bound either way: a crew
        // cannot carry home more wheat than there is wheat.
        .clamp(0.0, patch.biomass * selected);
    // The **conversion** half of the commit trade: every patch turns its biomass into food at its own
    // effective basket's share-weighted average, with the tended rung's gain on the favored crop.
    // Resolved before the take is applied so it reads the same patch state the ceiling did — and over
    // the **selected** subset, so what one unit of the take converts at is what the crew chose.
    let rate =
        patch_provisions_per_biomass_taking(patch, tile_composition, flora, forage, take_species);
    patch.biomass -= take;
    // FOOD income is fully fractional (a few foragers may gather < 1 provision/turn).
    scalar_from_f32(forage_provisions(take, rate, output_multiplier))
}

/// ⛔ **THE TAKE HANDS THAT WOULD TAKE SOMETHING WITH A BASKET ON THIS PATCH** — the room
/// [`forage_take`] may carry off at `floor`, over one fully equipped gatherer's carry this season
/// (`docs/plan_site_crews.md` §2.3). `equipped_capacity` is that gatherer's pre-season tier
/// ([`crate::equipment_config::EquipmentConfig::one_equipped_hand`]).
#[allow(clippy::too_many_arguments)] // the take's own inputs, at one equipped hand
pub fn forage_useful_take_hands(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    take_species: &TakeSelection,
    floor: f32,
    equipped_capacity: f32,
    seasonal: f32,
) -> f32 {
    crate::equipment_config::hands_to_reach(
        crew_take_room(patch, tile_composition, flora, forage, take_species, floor),
        forage_per_worker_biomass(equipped_capacity, seasonal),
    )
}

/// **WHAT A GATHERING CREW MAY CARRY OFF THIS PATCH AT `floor`** — [`forage_take`]'s own room: the
/// escapement room or the growth share, on the plants the crew is here for, never more than is
/// standing of them.
pub fn crew_take_room(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    take_species: &TakeSelection,
    floor: f32,
) -> f32 {
    let selected = selected_biomass_share(
        &patch_composition(patch, tile_composition, flora, forage),
        take_species,
    );
    (patch_take_room(patch, floor) * selected).min(patch.biomass * selected)
}

/// ⛔ **THE ROW'S WHOLE NEEDED CREW ON A PATCH — THE `+` CAP** (`docs/plan_site_crews.md` §2.3, §4):
/// the fewest take hands whose capacity at the units the row was settled reaches `room`
/// ([`crate::equipment_config::KitCoverage::hands_to_reach`], armed hands first, a hand past the
/// row's units bare), plus its keep hands, rounded up **once**.
///
/// It does not move with the crew: the units are settled on the row's claim, which stops growing
/// once the crew passes the hands that would take something, and the walk reads the units rather
/// than how thinly they are spread. A crew short of the room reads above itself — another hand would
/// take more.
pub fn forage_crew_needed(
    room: f32,
    coverage: &crate::equipment_config::KitCoverage,
    per_hand: impl Fn(&crate::equipment_config::KitChoice) -> f32,
    bare_per_hand: f32,
    keep_hands: f32,
) -> u32 {
    (coverage.hands_to_reach(room, per_hand, bare_per_hand)
        + keep_hands.max(crate::fauna::NO_HANDS))
    .ceil() as u32
}

/// The **biomass standing above the assignment's floor** at the patch's current stock — the single
/// source of the gather ceiling, shared by `forage_take` (the take path) and `forage_forecast` (the
/// pre-commit forecast), and the exact plant-web twin of `fauna::hunt_escapement_ceiling`:
///
/// ```text
/// max(0, B − floor·K)
/// ```
///
/// **Constant escapement replaced the four per-stance RATES** (`docs/plan_harvest_floor.md` §1): the
/// MSY skim, its `surplus_multiplier`, and the two fraction-of-stock draws (`market.take_fraction`,
/// `eradicate.take_fraction`) are all one expression parameterised by a floor, which the assignment
/// now carries directly ([`crate::components::LaborTarget::Forage`]). Not yet clamped to biomass —
/// callers do that alongside their own throughput cap, and it is belt-and-braces there
/// (`B − floor·K ≤ B` for any floor `≥ 0`).
///
/// **No `ecology`, no `ForageLaborConfig`, and that removal is the point.** An escapement ceiling is
/// `r`-INDEPENDENT, so a take path that cannot reach the growth curve cannot accidentally start
/// depending on it again. The rung-2 payoff is unchanged in substance and clearer in mechanism: a
/// tended patch regrows faster, so *next* turn it has more stock standing above the floor.
///
/// **NO BUILD TERM REACHES THIS CEILING, and none reaches the crew term beside it either**
/// (`docs/plan_standing_upkeep.md` §2.2). A rung's `yield_fraction_while_building` used to scale this
/// ceiling and then, briefly, the crew; it is retired on both webs. The build has its own crew now,
/// so *"these hands are clearing, not gathering"* is a fact about where the player put them rather
/// than a fraction the sim multiplies — and the price is the same statement at every staffing, where
/// the dip's depended on whether the patch's standing stock happened to be binding.
pub(crate) fn forage_escapement_ceiling(floor: f32, biomass: f32, carrying_capacity: f32) -> f32 {
    escapement_ceiling(floor, biomass, carrying_capacity)
}

/// **WHAT A GATHERING CREW MAY ACTUALLY TAKE FROM THIS PATCH THIS TURN** — the plant web's
/// [`crate::fauna::take_room`]: the escapement room, or the share of the turn's growth this floor
/// leaves takeable, whichever is larger.
///
/// # ⛔ THE SAME SPLIT THE ANIMAL WEB MAKES, AND FOR THE SAME REASON
///
/// A rung raises `K` — `cultivation.field_capacity_gain` is 2.53 — so `floor · K` climbs while the
/// stand does not, and a patch standing *exactly* on its floor when a `Sow` starts is pushed **below**
/// it by its own improvement. This bounds the take and gates the **build**;
/// [`forage_escapement_ceiling`] stays the pure escapement room and gates the **lesson**, where
/// `intensification::learn_multiplier`'s *"watching teaches nothing"* self-limit lives.
///
/// **The rule is why this is here, not the magnitude.** The backstop is global by construction — that
/// is the property that keeps it from being a rung changing the draw — and applying it to one web
/// only would give back exactly that. Measured, the plant squeeze costs one turn at zero room rather
/// than the animal web's permanent stall (`r` 0.25 against 0.09, and `field_regrowth_gain` lifts `r`
/// in step with `K`), so this is symmetry rather than a rescue.
pub fn forage_take_room(floor: f32, biomass: f32, carrying_capacity: f32, growth: f32) -> f32 {
    crate::fauna::take_room(floor, biomass, carrying_capacity, growth)
}

/// [`forage_take_room`] for a patch, reading its own realized growth — the form callers holding a
/// `&ForagePatch` should use so none of them re-derives the growth term.
pub fn patch_take_room(patch: &ForagePatch, floor: f32) -> f32 {
    forage_take_room(
        floor,
        patch.biomass,
        patch.carrying_capacity,
        patch.growth_this_turn(),
    )
}

/// **Can a crew of `workers` gatherers draw THIS patch to `floor`, and is that floor below the food
/// peak?** — the plant web's producer of [`SourceYield::overdraws`], and the only thing the Forage
/// arms (resolved and seeded) publish that flag through. The animal twin is
/// [`crate::fauna::hunt_take_overdraws`]; the predicate they share is
/// [`crate::components::take_overdraws`].
///
/// **The stock terms are the SELECTED share's**, exactly as the row's `sustainable` is: a crew
/// carrying one species out of a mixed stand is drawing down *that* stand, and the logistic curve is
/// homogeneous in `(B, K)`, so scaling both is the same patch seen at the size the crew is working.
/// `crew_biomass_per_turn` is **not** scaled — a gatherer carries what a gatherer carries, and the
/// take is `min(crew, ceiling × share)`.
///
/// **There is no engagement bound on this web** — nothing is stalked and nothing breaks off — so the
/// crew's throughput is simply what it can carry, which is where the animal twin's `min` comes from.
pub fn forage_take_overdraws(
    patch: &ForagePatch,
    forage: &ForageLaborConfig,
    biomass: f32,
    carrying_capacity: f32,
    crew_biomass_per_turn: f32,
    floor: f32,
) -> bool {
    let ecology = patch_ecology(patch, forage);
    let (low, high) = floor_reach_band(floor, biomass, carrying_capacity);
    take_overdraws(
        floor,
        crew_biomass_per_turn,
        peak_regrowth_between(carrying_capacity, low, high, |stock| {
            reseeding_logistic_regrowth(
                stock,
                carrying_capacity,
                ecology.regrowth_rate,
                forage.reseed_floor_fraction,
            ) - stock
        }),
    )
}

/// Biomass one forager can gather this turn (`per_worker_biomass_capacity × seasonal_weight`) — the
/// per-worker throughput `forage_take`'s worker cap multiplies by the head-count, shared with the
/// forecast. Hunting has no seasonal factor, so it has no counterpart helper.
///
/// **`per_worker_biomass_capacity` is a RESOLVED tier, not a config read** (`plan_hunt_through_combat`
/// §4.8): a band with baskets gathers at `labor_config.json`'s `forage.per_worker_biomass_capacity`
/// and a bare-handed one at `equipment.json`'s `basket_kit.unequipped_per_worker_biomass_capacity`,
/// resolved once per band per turn through
/// [`crate::equipment_config::EquipmentConfig::forage_per_worker_biomass_capacity`]. Sites with no
/// band to resolve against (a tile's telemetry) pass the shipped *equipped reference* rate, exactly
/// as `HerdTelemetryState::per_worker_biomass` does on the animal web.
///
/// ⛔ **A FIELD IS NOT ONE OF THEM, and this doc used to say it was** — *"a Field's managed collection
/// cap"* stood in that list. The rung-3 managed harvest was retired (see "RETIRED: the whole rung-3
/// MANAGED HARVEST" below): a Field is drawn down through the ordinary `forage_take` path, so it is
/// **band-resolved** like every other rung. Every plant rung is basket-resolved.
pub fn forage_per_worker_biomass(per_worker_biomass_capacity: f32, seasonal: f32) -> f32 {
    per_worker_biomass_capacity * seasonal.max(0.0)
}

/// Biomass → provisions for a gather take (× the caller's productivity multiplier) — the one
/// conversion `forage_take` pays, shared with the forecast. The plant mirror of
/// the animal web's `HuntYield::apply` (which retired the global `fauna::hunt_provisions`).
pub fn forage_provisions(
    biomass_take: f32,
    provisions_per_biomass: f32,
    output_multiplier: f32,
) -> f32 {
    biomass_take * provisions_per_biomass * output_multiplier
}

/// **What a patch would pay its gatherers as a TENDED patch**, in provisions — its Sustain (MSY)
/// ceiling on the *tended* curve ([`rung_ecology`] at `PlantTended`), clamped to the standing crop.
///
/// This is the plant ladder's **rung-2 payoff quote**, and slice 7 retargeted what it means. It used
/// to be `biomass × tended_provisions_per_biomass` — a *managed rate*, paid whatever the policy, never
/// drawing the patch down. But rung 2 is **still a wild stand**: what tending buys is a faster curve,
/// so the honest quote is "the best sustainable skim this patch will offer once tended", which is
/// exactly the number the tended patch's own `ceiling_sustain` then reads. Its consumer is the
/// forecast's `managed_yield` — the "then Y" of Cultivate's *"preparing X → then Y"* pair — and the
/// wire's `ForagePatchState.tendedYield`.
///
/// **Rung 3 went the same way, one slice later.** Its twin `field_provisions` was left a managed
/// rate here on the grounds that *"a Field is yours"*; `docs/plan_standing_upkeep.md` §4.10 retired
/// the whole rung-3 managed harvest, so a Field is drawn down through `forage_take` like every rung
/// beneath it and `rung_payoff` quotes all three from one expression.
pub(crate) fn tended_provisions(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    output_multiplier: f32,
) -> f32 {
    forage_provisions(
        rung_msy_take(patch, forage, PlantPayoff::Tended),
        // The rate this patch converts at **on the TENDED rung** — asked about rung 2 by name, so a
        // patch mid-Cultivate quotes the weeded basket it is planting rather than the one it is
        // still in, and a patch that has already climbed to a Field still answers what rung 2 pays
        // here rather than borrowing rung 3's.
        rung_provisions_per_biomass(patch, tile_composition, flora, forage, PlantPayoff::Tended),
        output_multiplier,
    )
}

/// **THE take a rung-2 quote is priced on** — the Sustain (MSY) skim on the *tended* curve, clamped
/// to the standing crop. Stated once because rung 2 pays **three** accounts off one take
/// ([`tended_provisions`], the fodder row `rung_fodder_payoff` quotes, and the material rows [`rung_material_payoff`]
/// prices), and a second copy of this expression is exactly how the food quote and the trade quote
/// would start describing different harvests — the `patch_ecology` lesson, applied to the take
/// instead of the curve.
///
/// It is the **quote's** take, not a policy's: worker-unconstrained and policy-blind, the same
/// convention `tendedYield` has always been published under. What the sim actually credits rides
/// `forage_take`'s policy ceiling and worker cap ([`tended_take_fodder`] /
/// and the material rows [`crate::materials_config::credit_material_yield`] deposits off the same
/// take), and at the food-peak floor the two coincide.
fn rung_msy_take(patch: &ForagePatch, forage: &ForageLaborConfig, rung: PlantPayoff) -> f32 {
    // **THE GROUND AS `rung` WOULD HAVE IT** — the patch's own capacity re-based onto the asked-about
    // rung's, and its standing crop with it. `fieldYield` is published for **every** patch including
    // a tended one, so a rung-3 quote taken on the patch's own `K` would quote rung 3's curve over
    // rung 2's land and read as though the Field bought only its regrowth gain.
    //
    // **It is a RATIO, so a patch already standing on `rung` re-bases by exactly `1.0`** — its stored
    // `K` already carries that rung's gain — which is what keeps the live reading and the quote one
    // number. `composition_for_rung`'s rule, applied to the land instead of the basket.
    let rebase = rung_capacity_gain(rung, forage)
        / patch_interpolate(patch, |held| rung_capacity_gain(held, forage));
    let capacity = patch.carrying_capacity * rebase;
    let biomass = patch.biomass * rebase;
    sustainable_yield(biomass, capacity, &rung_ecology(rung, forage)).clamp(0.0, biomass)
}

/// **WHAT A RUNG BUYS THE LAND — production, never draw.**
///
/// # ⛔ PRODUCTION AND DRAW ARE SEPARATE CONCERNS
///
/// A rung may change how much the tile **grows**. **No rung changes how it is drawn.** Every plant
/// rung is foraged through the same `forage_take` path — escapement floor live, worker-capped, drawn
/// down — so a Field **can be over-farmed** and the overdraw ⚠ fires on it, exactly as it does on a
/// tended patch and a wild stand.
///
/// Rung 3 used to break that: a flat managed rate on a crop that was never drawn down. It made the
/// harvest floor — the one pressure lever the player holds — do **nothing** at rung 3, and it is why
/// the rung's payout could not interpolate, being a different *kind* of harvest from the rung below.
///
/// **This is the animal web's shape**, which is the argument for it: a herd already gets a regrowth
/// multiplier and a density multiplier on the land's capacity at pastoral and again at pen.
///
/// The two gains **multiply** through `r × K / 4`; see
/// [`crate::labor_config::CultivationConfig::field_regrowth_gain`].
fn rung_regrowth_gain(rung: PlantPayoff, forage: &ForageLaborConfig) -> f32 {
    match rung {
        PlantPayoff::Tended => forage.cultivation.tended_regrowth_gain,
        PlantPayoff::Field => forage.cultivation.field_regrowth_gain,
        PlantPayoff::Wild => NO_GROWTH_GAIN,
    }
}

/// **THE CAPACITY GAIN A RUNG BUYS** — see [`rung_regrowth_gain`] for the model. Only rung 3 raises
/// `K` today: a tended patch is better-kept ground, not denser planting.
///
/// **A rung may RAISE `K` and may never LOWER it** (#433). A retired concentration term shrank
/// capacity to `share × gain` and threw the remainder away, which made a commitment cost production;
/// the config bound is `>= 1.0` so that cannot come back by a retune.
fn rung_capacity_gain(rung: PlantPayoff, forage: &ForageLaborConfig) -> f32 {
    match rung {
        PlantPayoff::Field => forage.cultivation.field_capacity_gain,
        PlantPayoff::Tended | PlantPayoff::Wild => NO_GROWTH_GAIN,
    }
}

/// **A RUNG THAT CHANGES NOTHING ABOUT HOW THE LAND GROWS** — the identity, and the neutral of both
/// gains above. Named rather than a bare `1.0` so *"this rung buys no growth"* reads as a statement.
const NO_GROWTH_GAIN: f32 = 1.0;

/// **THE CURVE A PATCH GROWS ON** — the wild ecology with its `regrowth_rate` scaled by the growth
/// gain the patch's **position** has bought, leaving the shared phase bands
/// (`collapse_fraction`/`stressed_fraction`/`extinction_floor`) intact. The exact shape
/// `fauna::pastoral_ecology_for` gives a tamed herd.
///
/// **It INTERPOLATES on the ladder position** like every other rung quantity
/// (`docs/plan_standing_upkeep.md` §2.8), so a Sow half-raised grows at half the step between the
/// tended curve and the Field's — the payoff of a build starts on turn one.
///
/// Every consumer of a patch's ecology — regrowth, the MSY/policy ceilings, the phase classification,
/// the forecast — resolves it *here*. **No call site may re-derive it**: a second copy of this
/// mapping is exactly how a forecast starts promising a number the take won't pay (the lesson
/// `herd_ecology` already paid for).
pub fn patch_ecology(patch: &ForagePatch, forage: &ForageLaborConfig) -> EcologyConfig {
    scaled_ecology(
        forage,
        patch_interpolate(patch, |rung| rung_regrowth_gain(rung, forage)),
    )
}

/// [`patch_ecology`] asked about a rung the patch may not stand on — the forecast's *"what will this
/// pay once cultivated?"*, and the per-rung quotes'.
fn rung_ecology(rung: PlantPayoff, forage: &ForageLaborConfig) -> EcologyConfig {
    scaled_ecology(forage, rung_regrowth_gain(rung, forage))
}

/// The wild curve with only its `regrowth_rate` scaled — stated once so the live reading and the
/// per-rung quote cannot become two curves.
fn scaled_ecology(forage: &ForageLaborConfig, gain: f32) -> EcologyConfig {
    EcologyConfig {
        regrowth_rate: forage.ecology.regrowth_rate * gain,
        ..forage.ecology
    }
}

/// **WHAT THIS PATCH'S GROUND HOLDS** — the tile's own capacity times the gain its position has
/// bought, interpolating like the curve above.
///
/// **The LAND still owns `K`**: this is a multiplier on `tile_forage_capacity`, applied at the one
/// write in [`advance_forage_regrowth`], which recomputes from the tile every turn. So it is
/// idempotent, a retuned `capacity_by_biome` still reaches patches already on the map, and a lapsed
/// Field hands the capacity straight back.
pub fn patch_carrying_capacity(
    tile_capacity: f32,
    patch: &ForagePatch,
    forage: &ForageLaborConfig,
) -> f32 {
    patch_capacity_at(tile_capacity, &patch.standing(), forage)
}

/// **THE PLANT WEB'S ONE CAPACITY EXPRESSION, ASKED AT A STANDING THE PATCH MAY NOT STAND ON** —
/// the tile's own `K` times the interpolated [`rung_capacity_gain`].
///
/// # ⛔ ONE PRODUCER, TWO STANDINGS
///
/// [`patch_carrying_capacity`] is this at the patch's **live** standing — the one write in
/// [`advance_forage_regrowth`] — and [`patch_destination_capacity`] is the very same expression at
/// the standing the patch's build is climbing toward. A destination figure assembled out of a second
/// formula would be a published quote that agrees with the sim only until one of them is retuned,
/// which is the drift `composition_for_rung` and `rung_msy_take` already record.
fn patch_capacity_at(
    tile_capacity: f32,
    standing: &RungStanding,
    forage: &ForageLaborConfig,
) -> f32 {
    tile_capacity
        * interpolate(standing, |mark| {
            rung_capacity_gain(PlantPayoff::of(mark.traits), forage)
        })
}

/// **THE CAPACITY THIS PATCH WILL HOLD AT THE RUNG ITS BUILD IS HEADING FOR** — `None` when no band
/// has queued it, because then there is **no destination to quote**, which is a different statement
/// from a capacity of zero (barren ground, which is a real reading a real patch can have).
///
/// **It is the DESTINATION's capacity, not next turn's.** Next turn's position depends on work that
/// has not been banked yet; the destination is exact — the declared build already names the rung its
/// climb ends on ([`ForagePatch::build_destination`]), so the gain at that rung is known today.
///
/// # WHY IT IS PUBLISHED AT ALL
///
/// The escapement floor a gather is held above is `floor_fraction × K`, and rung 3 **raises `K`**
/// (`cultivation.field_capacity_gain`). So while a `Sow` runs, the floor climbs every turn
/// underneath the player and their take falls — and with only the live `K` on the wire, that reads
/// as the patch being poor rather than as their own investment arriving. This is the number the
/// climb is heading toward.
pub fn patch_destination_capacity(
    tile_capacity: f32,
    patch: &ForagePatch,
    forage: &ForageLaborConfig,
    ladder: &LadderConfig,
) -> Option<f32> {
    let destination = patch.build_destination?;
    Some(patch_capacity_at(
        tile_capacity,
        &RungStanding::arrived_at(ladder, destination),
        forage,
    ))
}

// **RETIRED: `rung_carrying_capacity`** — the tile's capacity times a named rung's gain, for the
// per-rung quotes. [`rung_msy_take`] re-bases onto the asked-about rung itself, and it must be the
// only place that does or a quote taken through both would carry the gain twice.

// **RETIRED: the whole rung-3 MANAGED HARVEST** — `field_provisions`, `field_fodder`,
// `field_harvest_production`, `field_harvest_biomass`, `field_fodder_per_biomass`,
// `patch_species_quality`, `WILD_SPECIES_QUALITY`, `managed_per_worker_yield`,
// `managed_per_worker_fodder`, and the `cultivation.field_provisions_per_biomass` dial they all
// read.
//
// **A FIELD CHANGED HOW YOU HARVEST, WHEN ITS JOB IS TO CHANGE HOW MUCH THE TILE GROWS.** It paid a
// flat `biomass × rate` on a standing crop that was never drawn down — no escapement floor, no
// worker cap on the *production* term, no overdraw. Three things followed, and all three were wrong:
//
// 1. **The harvest floor did nothing at rung 3.** The one pressure lever the player holds was inert
//    on the rung the whole ladder climbs toward.
// 2. **The payout could not interpolate.** A managed rate and an MSY draw-down are different *kinds*
//    of harvest, not two values of one rate, so the tended↔Field boundary stayed a cliff while every
//    other rung quantity had become continuous (`docs/plan_standing_upkeep.md` §2.8).
// 3. **A Field could not be over-farmed**, which made rung 3 a strictly-better thing rather than a
//    commitment with a failure mode.
//
// **Production and draw are separate concerns. A rung may change production; no rung changes the
// draw.** A Field is now foraged through the ordinary `forage_take` path exactly as a tended patch
// and a wild stand are — floor-live, worker-capped, drawn down, `sustainable != actual` reachable and
// the ⚠ firing on it — and what rung 3 buys is [`rung_capacity_gain`] and [`rung_regrowth_gain`].
// **The animal web has had that shape all along**; plants were the odd web out.
//
// **`patch_species_quality` outlived them by one arc, and is now deleted too.** It existed to
// normalize the retired *rate dial* against the wild baseline — `field_provisions` was literally
// `biomass × field_provisions_per_biomass × patch_species_quality × output_multiplier` — so with
// that dial gone it had no term left to scale. It was kept on as a dimensionless `PlantField ÷
// wild` ratio and acquired no reader in that form: the wire's `fieldYield` it claimed to feed
// comes off [`rung_payoff`] at `PlantField` (`snapshot::subsistence`), which prices the Field's
// basket through [`rung_rate`] in the crop's own **absolute** units and never normalizes at all.
// A published-looking helper that nothing publishes is the shape a wrong quote grows back out of,
// so it went rather than waiting for a caller.
//
// **What went with it: the only division by a conversion rate on the plant food path.** Every
// account is now `Σ shareᵢ × rateᵢ × gain` ([`basket_rate`]) multiplied into a take
// ([`forage_provisions`]), so a species rate is a factor and never a denominator — which is what
// makes a cash crop's `provisions_per_biomass: 0.0` an exact zero rather than a `0/0` (see the
// `_comment` on cotton in `flora_config.json`).

// **RETIRED: `field_trade_per_biomass` / `field_trade_goods` / `managed_per_worker_trade`**
// (arc #527). A sown cash Field's product is its **materials** — cotton fibre, tobacco leaf — banked
// as batches by `credit_material_yield` off the same `field_harvest_biomass` these three converted,
// and it always was. The trade scalar beside them was the flattened duplicate.

/// **The rate a basket the roster cannot decompose pays in the non-food accounts** — nothing. It
/// is the [`basket_rate`] fallback for fodder, where the food account falls back to
/// `forage.provisions_per_biomass` instead: a stand nobody can name pays *some* food (it is food, that
/// is why the tile has a capacity at all) but no hay. Named rather than a bare `0.0`
/// because at these call sites the zero is a *statement about an undecomposable basket*, not an absent
/// value.
const NO_UNCOMMITTED_YIELD_RATE: f32 = 0.0;

/// **THE fodder conversion seam** — the fodder twin of [`patch_provisions_per_biomass`]: how well one
/// unit of *this* patch's biomass turns into hay, as the share-weighted average of its **effective**
/// basket. A wild tile that realizes `hay_grass` therefore pays hay on any harvest — the §3 spine is
/// unconditional — and a basket with no fodder crop in it pays [`NO_UNCOMMITTED_YIELD_RATE`], so a
/// tended grain patch credits no hay with no `role` branch.
///
/// **The wild credit's KNOWLEDGE gate is not here.** Whether a band may bank hay it did not commit to
/// is a question about the *faction*, and it lives at the credit site in `systems/labor.rs`
/// so this seam stays free of knowledge lookups and commodity-generic.
pub(crate) fn patch_fodder_per_biomass(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
) -> f32 {
    patch_fodder_per_biomass_taking(
        patch,
        tile_composition,
        flora,
        forage,
        &TakeSelection::EVERYTHING,
    )
}

/// [`patch_fodder_per_biomass`] for a crew that named **which plants it carries home** — the fodder
/// twin of [`patch_provisions_per_biomass_taking`], and the second of the three accounts the one
/// [`narrowed`] basket routes.
pub(crate) fn patch_fodder_per_biomass_taking(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    take: &TakeSelection,
) -> f32 {
    // The fodder twin of `patch_provisions_per_biomass`, interpolating on the same standing.
    patch_interpolate(patch, |rung| {
        rung_rate(
            patch,
            tile_composition,
            flora,
            forage,
            rung,
            take,
            |def| def.yield_.fodder_per_biomass,
            NO_UNCOMMITTED_YIELD_RATE,
        )
    })
}

/// The fodder rate this patch would convert at **standing on `rung`** — [`patch_fodder_per_biomass`]
/// asked about a rung by name, the fodder twin of [`rung_provisions_per_biomass`]. A *quote* must ask
/// by name: a patch mid-Cultivate has to be told what the rung it is building pays, not what the wild
/// stand it still is does.
fn rung_fodder_per_biomass(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    rung: PlantPayoff,
) -> f32 {
    rung_rate(
        patch,
        tile_composition,
        flora,
        forage,
        rung,
        &TakeSelection::EVERYTHING,
        |def| def.yield_.fodder_per_biomass,
        NO_UNCOMMITTED_YIELD_RATE,
    )
}

// **RETIRED: `patch_trade_per_biomass` / `rung_trade_per_biomass`** (arc #527) — the conversion
// seam for an account that no longer exists. A drawn-down patch's non-food product is the material
// rows its basket names, credited per species by `patch_material_yields` so a mixed tile's readings
// are never averaged into a plant that is not growing there.

/// **The FODDER a completed Tended Patch (rung 2) harvest pays** into the working band's `FODDER`
/// store — `take × the committed crop's fodder_per_biomass`, the fodder twin of the provisions
/// conversion [`forage_take`] itself performs, through the same [`forage_provisions`] arithmetic.
/// `0` for an uncommitted patch or a crop whose vector pays no fodder, so this is commodity-generic
/// with **no `role` branch** — a harvest of `B` biomass pays `B × yield.*` into all three accounts
/// (`docs/plan_flora_roster.md` §3), at every rung, not only at rung 3.
///
/// **Driven by the TAKE, not by a managed rate — the deliberate difference from the retired
/// `field_fodder`.** A Field used to be exempt from the drawdown, so its harvest collapsed the
/// policy axis and was quoted as a rate on the standing crop. A tended patch *is* drawn down by the
/// ordinary gather, so its non-food accounts must ride the same take the food account does:
/// `Deplete` on a tended hay patch earns more fodder than `Sustain` because it takes more, and
/// over-farming it shows up in the ⚠ exactly as it does for food. **The take is already
/// worker-capped** by `forage_take`'s `workers × per_worker_biomass` term, so there is deliberately
/// no second collection cap here — the crop the crew carries home is the take it made.
///
/// **`take` narrows it with the food account** — the crop the crew carries home decides both, so a
/// crew that named the grain alone banks no hay off a mixed stand.
pub fn tended_take_fodder(
    take_biomass: f32,
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    flora: &FloraConfig,
    forage: &ForageLaborConfig,
    output_multiplier: f32,
    take: &TakeSelection,
) -> f32 {
    forage_provisions(
        take_biomass,
        patch_fodder_per_biomass_taking(patch, tile_composition, flora, forage, take),
        output_multiplier,
    )
}

// **RETIRED: `tended_take_trade_goods`** (arc #527). #433 added it because a tended cash crop
// (`provisions_per_biomass: 0`) was being drawn down at full MSY and producing nothing in any
// currency — a real bug, fixed with the currency that existed at the time. The five cash crops are
// paid in **materials** now, credited off the same `forage_take` biomass by `credit_material_yield`
// at rungs 1, 2 and 3 alike, so the hole this closed stays closed without the scalar.

// **RETIRED: `field_yield_fraction_while_building`** — the `plant:farm` rung's dip, looked up here
// because two plant sites needed it and only one of them went through the shared ceiling helper. The
// dip itself is gone from both webs (`docs/plan_standing_upkeep.md` §2.2): a build is staffed in its
// own right, so there is no fraction left for any seam to hand out.

/// `SourceYieldForecast::body_mass_yield` for a plant source (slice 8) — `0` = *do not quantise*.
///
/// **A deliberate asymmetry with the animal web, and a principled one — do not "fix" it.** A hunt take
/// is rounded down to whole animals because you cannot half-kill a deer; a gather is not, because you
/// harvest grain by the handful. The two food webs quantise differently because *their products
/// differ* — the same reason seed travels and a herd doesn't (`docs/plan_intensification_ladder.md`).
const PLANTS_DO_NOT_QUANTISE: YieldAccounts = YieldAccounts::ZERO;

/// **The plant web's forecast FODDER component — a KNOWN GAP, not a claim that plants grow no hay**
/// (`docs/plan_hunt_yield_model.md` §8, issue #426).
///
/// A hay Field really does credit its band's `FODDER` store every turn, so a patch's honest fodder
/// forecast is **not** zero — the sim simply has not projected it yet. The client renders a fodder
/// line only when the component is `> 0`, so a patch shows *no* fodder line rather than a false
/// "0 fodder/turn". Do not let a reader treat this as "plants pay no fodder".
pub(crate) const PLANT_FODDER_FORECAST_NOT_YET_PROJECTED: f32 = 0.0;

/// A plant source's provisions-only forecast component: the food number the plant web computes, with
/// its fodder component the [`PLANT_FODDER_FORECAST_NOT_YET_PROJECTED`] gap.
///
/// **This helper is the remaining half of #426 and is meant to disappear.** Projecting the fodder
/// account needs it built from the rung's *biomass* ceiling times that rung's own rate
/// (`rung_provisions_per_biomass` / `rung_fodder_per_biomass`), which is a restructure of
/// [`forage_forecast`] rather than a wider return type here: this signature takes an
/// already-converted food number and so has nothing left to convert the other account *from*.
fn plant_food_only(provisions: f32) -> YieldAccounts {
    YieldAccounts {
        provisions,
        fodder: PLANT_FODDER_FORECAST_NOT_YET_PROJECTED,
    }
}

/// Pre-commit yield forecast for foraging `patch` at this tile's `seasonal` weight (its
/// `FoodModuleTag::seasonal_weight`). Mirrors `forage_take` exactly: same resolved ecology
/// ([`patch_ecology`]), same per-policy ceilings, same seasonal-folded per-worker throughput, same
/// biomass clamp, same biomass→provisions conversion — so the client's
/// `min(workers × per_worker_yield, ceiling[policy])` IS the take the sim pays. The plant mirror of
/// `fauna::hunt_forecast`.
///
/// **Two shapes, one per rung-kind** (slice 7 — this is where the plant ladder stopped collapsing a
/// rung early):
/// - A **Field** (rung 3) is *yours*: it pays a managed rate whatever the policy, so it forecasts
///   through [`SourceYieldForecast::managed_production`] — every ceiling is that rate, and
///   `per_worker_yield` is
///   the crew's real throughput, so `max_useful_workers` falls out as the honest
///   `ceil(production / per_worker)` rather than a hardcoded 1.
/// - A **wild or tended** patch (rungs 1–2) is a wild stand either way, so it takes the full
///   policy-live path below — the *same* code, differing only in the ecology `patch_ecology` hands
///   it. That is the whole rung-2 fix: a tended patch's Sustain/Surplus/Deplete/Eradicate are four
///   different numbers again, and it can be over-farmed.
#[allow(clippy::too_many_arguments)] // the patch, both configs, the ladder and two rates are inputs
pub(crate) fn forage_forecast(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    // **The crew's per-gatherer throughput for THIS turn, season already folded in**
    // (`forage_per_worker_biomass(resolved basket tier, seasonal)`). Taken pre-folded rather than as
    // the tier + the season, so this signature stays inside clippy's argument budget and there is
    // exactly one place the two multiply.
    per_worker_gather_biomass: f32,
    output_multiplier: f32,
    // **Which plants the crew this forecast is for carries home** — empty is the whole basket, and
    // every band-agnostic caller (a patch row on the wire) passes exactly that. A crew that named
    // some must be forecast against what it will actually take, or `forecast == actual` fails on
    // the very readout the selection exists to move.
    take_species: &TakeSelection,
) -> SourceYieldForecast {
    // The patch's IN-EFFECT conversion rate — the same one `forage_take` pays with, so every ceiling
    // the forecast composes is the number the sim will hand over.
    let rate =
        patch_provisions_per_biomass_taking(patch, tile_composition, flora, forage, take_species);
    forage_forecast_at_rate(
        patch,
        tile_composition,
        forage,
        flora,
        per_worker_gather_biomass,
        output_multiplier,
        take_species,
        rate,
    )
}

/// [`forage_forecast`] for a caller that **has already resolved the patch's conversion rate** and
/// publishes it beside the forecast.
///
/// It exists for one reason and it is a measured one: the `forage_patches` readout ships
/// `provisionsPerBiomass` on the same row, so letting the forecast derive it again meant
/// [`patch_provisions_per_biomass`] — a basket average over every named plant — was evaluated twice
/// per patch per turn from identical inputs (`.claude/rules/core_sim/turn-profiling.md`). The wrapper
/// above keeps the one-argument-fewer form for the six callers that have no such value in hand, so
/// the rate still has exactly one definition.
///
/// ⛔ **`rate` MUST be `patch_provisions_per_biomass_taking(patch, …, take_species)`** — the same
/// selection the forecast's own stock terms are narrowed by. Handing the whole basket's rate to a
/// forecast for a *narrowed* crew would price its take at plants it is not carrying home.
#[allow(clippy::too_many_arguments)] // the wrapper's inputs, plus the rate it no longer derives
pub(crate) fn forage_forecast_at_rate(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    per_worker_gather_biomass: f32,
    output_multiplier: f32,
    take_species: &TakeSelection,
    rate: f32,
) -> SourceYieldForecast {
    // **A Field takes the ORDINARY path.** It used to short-circuit into a managed, seasonless,
    // never-drawn-down harvest — the model this arc retired, because a rung may change production and
    // no rung changes the draw. So the forecast is one shape at every plant rung, which is also what
    // makes it interpolate.
    // **THE SELECTION RIDES THE TWO STOCK TERMS, which is what keeps the ceiling one expression.**
    // `ceiling_at` is `max(0, B − floor·K) × rate`, and scaling both `B` and `K` by the selected
    // share scales that room by exactly the share — the same number `forage_take` multiplies its
    // ceiling by. `WHOLE_BASKET` leaves both terms untouched.
    let selected = selected_biomass_share(
        &patch_composition(patch, tile_composition, flora, forage),
        take_species,
    );
    // **THE STAND AS NEXT TURN'S GATHER WILL FIND IT** — one Logistics regrowth on a private clone,
    // for the reason stated on the two stock terms below.
    let stand = next_turns_stand(patch, forage);
    SourceYieldForecast {
        // A plant is not stalked — the engagement stage is an animal-web concept, and so is the fight
        // it feeds. Nothing on the plant web is brought down.
        engage_rate: f32::INFINITY,
        fight: None,
        // A gather has no kill arm at all, so there is nothing for the pen's discriminator to say
        // here — `false` is *"not a slaughter"*, exactly as `fight: None` above is *"not a fight"*.
        slaughters: false,
        // And a stand is not a larder: a gather really is bounded by what the baskets hold, which is
        // why every plant row in the measurement harness reads 100% carry utilisation.
        larder: false,
        camp_kill: false,
        per_worker_yield: plant_food_only(forage_provisions(
            per_worker_gather_biomass,
            rate,
            output_multiplier,
        )),
        body_mass_yield: PLANTS_DO_NOT_QUANTISE,
        // **The TERMS of the take** — `ceiling_at(floor, improvement)` composes exactly what
        // `forage_take` computes, at any floor the player's dial can name, on the share of the stand
        // the crew is here for.
        // **⛔ BOTH STOCK TERMS ARE NEXT TURN'S** ([`SourceYieldForecast::growth`], and the animal
        // twin's note in `fauna::hunt_forecast`): every caller reads this **after** the Population
        // gather, so the raw patch is a turn stale in both terms `take_room` is made of. The
        // selection rides all three, because `take_room` is homogeneous in `(B, K, growth)` — the
        // same stand seen at the size the crew is working.
        biomass: stand.biomass * selected,
        carrying_capacity: patch.carrying_capacity * selected,
        growth: stand.growth_this_turn() * selected,
        // What one unit of this patch's standing crop is worth, at its own basket rate. Food-only:
        // the plant web's trade/fodder PROJECTION is a known gap (`plant_food_only`), while the
        // trade a gather actually earns is reported on the resolved row.
        per_biomass_yield: plant_food_only(forage_provisions(
            crate::fauna::ONE_UNIT_OF_BIOMASS,
            rate,
            output_multiplier,
        )),
        // A wild or tended patch IS drawn down — it is a wild stand either way, which is what makes
        // rungs 1 and 2 floor-live and rung 3 (a Field) not.
        managed_production: None,
        // **Cultivate's "then Y"** — what this patch will pay once tended, on the tended curve. On a
        // patch that is *already* tended this is simply its own `ceiling_sustain`, which is the truth:
        // the rung is built, and the number is what it pays. (Sow's "then Y" is the same
        // `rung_payoff` asked about `plant:farm`, exported beside this one as the wire's
        // `fieldYield` — two rungs, two payoff quotes, never one field doing both jobs.)
        managed_yield: plant_food_only(tended_provisions(
            patch,
            tile_composition,
            forage,
            flora,
            output_multiplier,
        )),
        // `Tame` is hunt-only — a patch has no pastoral rung — so it advertises no Tame payoff (the
        // plant twin of `ceiling_tame: 0`).
        pastoral_yield: NO_PASTORAL_YIELD,
        // **A PLANT IS NOT KEPT ALIVE AND MILKED** — a structural zero, not an unprojected gap: the
        // standing half of `docs/plan_pen_standing_yield.md` is an animal-web concept in the same
        // way `engage_rate` and `fight` above are, and there is nothing on this web that could ever
        // pay it.
        // A stand is never held back for milk, so the whole of its room is on offer — the same
        // neutral reading every uncommitted herd carries.
        standing_commitment: crate::fauna::NO_STANDING_COMMITMENT,
        standing_provisions: crate::fauna_config::NO_STANDING_YIELD,
        // **The plant web quotes no investment payoff in BIOMASS.** Rung 2's own harvest is
        // `rung_msy_take` and the crop picker prices its material quote on that directly
        // (`commit_material_payoff`), so nothing reads these here — and a patch offers no `Tame`
        // rung at all. Stated as the "no such rung" zero rather than a measurement.
        managed_yield_biomass: crate::fauna::NO_INVESTMENT_RUNG_BIOMASS,
        pastoral_yield_biomass: crate::fauna::NO_INVESTMENT_RUNG_BIOMASS,
    }
}

// **RETIRED: `managed_per_worker_yield`** — what one worker could carry home from a Field, the
// collection cap on its managed harvest. A Field is worker-capped through the ordinary
// `forage_take` path now, at the ordinary per-worker throughput, so there is nothing separate to cap.

/// **The negligible-take floor (in PROVISIONS) that ends a `realized` forward projection.** Below
/// this a patch is treated as *spent* — stripped to nothing — so the loop stops and the average
/// divides only by the turns that actually delivered.
///
/// **Provisions-space, which is why it is not `fauna::REALIZED_PROJECTION_TAKE_EPSILON`**:
/// the animal twin breaks on a *biomass* take, while this side is already converted (`forage_take`
/// pays in provisions), so the two thresholds justify their magnitudes on different scales and each
/// gets its own constant rather than sharing one whose doc only covers biomass.
///
/// The magnitude is deliberately far below any live patch's one-turn gather: the smallest is a wild
/// Sustain skim, `r·K/4 × provisions_per_biomass` — ~0.61 provisions on the measured K=195
/// AlluvialPlain stand (see `labor_config.json` → `cultivation`), and a Field pays several times
/// that. Four orders of magnitude of headroom, so a healthy patch never trips it and a dead one
/// always does.
const REALIZED_PROJECTION_PROVISIONS_EPSILON: f32 = 1e-4;

/// **Below this much biomass taken in a projected turn, the crew took nothing at all** — the
/// biomass-scale twin of [`REALIZED_PROJECTION_PROVISIONS_EPSILON`], for a basket that pays **no
/// food** (a cash or fodder crop: tobacco, cotton, hay). Such a take is worth zero provisions every
/// turn and is still a real cut the caravan walks home a pack at a time, so "spent" has to be read
/// off the biomass too. The same four orders of magnitude below a live patch's one-turn cut.
const REALIZED_PROJECTION_BIOMASS_EPSILON: f32 = 1e-4;

/// **The steady `realized` yield for a forage source — a FORWARD PROJECTION** (the plant twin of
/// `fauna::project_realized_hunt`). The average food/turn the patch delivers over the next `horizon`
/// turns, simulated forward from its CURRENT state under `policy` + `workers`, mirroring the real turn
/// order (Logistics regrow → Population take). A **pure function of the passed patch state**, so the
/// assign-time seed and the resolved row compute the identical number (exact forecast == actual).
///
/// Foraging was never lumpy — `forage_take` is already rate-based (no kill-credit bank) — so the
/// projection just reuses the *same* take path the real turn runs each simulated turn — **every
/// rung, a Field included**, pays `forage_take`'s drawn-down policy gather. (This read *"a Field
/// (rung 3) pays its managed `field_provisions` capped by the crew's throughput and never draws
/// down"* until §4.10 retired the rung-3 managed harvest.) So the projection is exactly the forward
/// average of what the source really pays, computed through one shared take path.
// The projection needs the full take context (source, config, ladder, season, multiplier, crew,
// policy, horizon) — the same shape `forage_source_yield_preview` already carries.
#[allow(clippy::too_many_arguments)]
pub fn project_realized_forage(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    per_worker_biomass_capacity: f32,
    seasonal: f32,
    output_multiplier: f32,
    hands: f32,
    floor: f32,
    // **What this crew carries home** — threaded so a projection runs the same take the turn will.
    take_species: &TakeSelection,
    horizon: u32,
    // **Where in the turn the patch is being read** — see `fauna::ProjectionStart`.
    start: crate::fauna::ProjectionStart,
) -> f32 {
    if horizon == 0 {
        return 0.0; // `LaborConfig::validate` pins `horizon > 0`; belt-and-braces against /0.
    }
    // **ONE PROJECTED TURN AT A TIME, through [`ForageProjection::step`]** — the step a work
    // party's caravan forecast drives with a crew that moves turn to turn
    // (`crate::work_party::forecast_caravan`). Here the crew is constant.
    let mut projection = ForageProjection::starting(patch, start);
    let mut total = 0.0_f32;
    // Turns actually simulated — the average divides by this, not the full `horizon`, so a
    // self-terminating gather (an Eradicate strip) reads the rate it delivers while the stand lasts
    // rather than being diluted by empty turns (the animal twin's rule). A patch reseeds, so in
    // practice it rarely trips the break — but the rule is uniform with `project_realized_hunt`.
    let mut turns = 0u32;
    for _ in 0..horizon {
        let Some(turn) = projection.step(
            tile_composition,
            forage,
            flora,
            per_worker_biomass_capacity,
            seasonal,
            output_multiplier,
            hands,
            floor,
            take_species,
        ) else {
            break; // the stand is spent — stop before diluting the average with empty turns.
        };
        total += turn.provisions;
        turns += 1;
    }
    if turns > 0 {
        total / turns as f32
    } else {
        0.0
    }
}

/// **ONE PROJECTED TURN OF A GATHER** — what [`ForageProjection::step`] hands back.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ProjectedForageTurn {
    /// Biomass the crew took off the stand this turn — the carry unit a work party's pack is
    /// measured in.
    pub biomass: f32,
    /// What that take is worth in food, through the one `forage_take` path.
    pub provisions: f32,
}

/// **A GATHER, PROJECTED FORWARD ONE TURN AT A TIME, AT WHATEVER CREW IS STANDING THERE** — the
/// plant twin of `fauna::HuntProjection`, and [`project_realized_forage`]'s loop body lifted out
/// whole so the smooth headline and a work party's caravan forecast run one projection.
pub struct ForageProjection {
    sim: ForagePatch,
    /// **Has this turn's regrowth already happened?** — the plant twin of the hunt projection's
    /// flag; see `fauna::ProjectionStart`.
    regrown: bool,
}

impl ForageProjection {
    /// Start a projection on a **private copy** of `patch`.
    pub fn new(patch: &ForagePatch) -> Self {
        Self {
            sim: patch.clone(),
            regrown: false,
        }
    }

    /// [`Self::new`], started at `start` in the turn — see `fauna::ProjectionStart`.
    pub fn starting(patch: &ForagePatch, start: crate::fauna::ProjectionStart) -> Self {
        Self {
            regrown: start == crate::fauna::ProjectionStart::AfterRegrowth,
            ..Self::new(patch)
        }
    }

    /// **Step one turn — the patch regrows, then `workers` gather through `forage_take`.** `None`
    /// is the loop's own `break`: the stand is spent.
    #[allow(clippy::too_many_arguments)] // the gather's full context, per turn
    pub fn step(
        &mut self,
        tile_composition: &[FloraShare],
        forage: &ForageLaborConfig,
        flora: &FloraConfig,
        per_worker_biomass_capacity: f32,
        seasonal: f32,
        output_multiplier: f32,
        hands: f32,
        floor: f32,
        take_species: &TakeSelection,
    ) -> Option<ProjectedForageTurn> {
        // Logistics: the patch regrows first, exactly as `advance_forage_regrowth` runs before the
        // Population stage's gather — unless this turn's regrowth already happened.
        if !std::mem::take(&mut self.regrown) {
            regrow_patch(&mut self.sim, forage);
        }
        let biomass_before = self.sim.biomass;
        // Population: **every** plant rung is the drawn-down policy gather through the shared
        // `forage_take` path — a Field included, since this arc retired its managed branch.
        let provisions = forage_take(
            &mut self.sim,
            tile_composition,
            hands,
            floor,
            take_species,
            forage,
            flora,
            output_multiplier,
            per_worker_biomass_capacity,
            seasonal,
        )
        .to_f32();
        let biomass = (biomass_before - self.sim.biomass).max(0.0);
        // ⛔ **SPENT MEANS NOTHING WAS TAKEN, NOT NOTHING EDIBLE.** Reading it off provisions alone
        // ended every projection of a no-food basket on its first turn, so its caravan forecast never
        // dispatched a pack and quoted no first load (and the query priced its other accounts off a
        // take of nothing).
        if provisions <= REALIZED_PROJECTION_PROVISIONS_EPSILON
            && biomass <= REALIZED_PROJECTION_BIOMASS_EPSILON
        {
            return None;
        }
        Some(ProjectedForageTurn {
            biomass,
            provisions,
        })
    }
}

/// **WHEN the food lands for a forage source** (the plant twin of `fauna::project_arrivals_hunt`) —
/// the discrete sibling of [`project_realized_forage`], run over the same forward simulation and
/// recording what is delivered on each projected turn. Returns exactly `horizon` entries: **index `i`
/// is the food delivered `i + 1` turns from now**.
///
/// **A gather is continuous, so a healthy patch is positive in EVERY slot** — and that is the correct
/// reading, not a degenerate one: `forage_take` has no kill-credit bank to quantise it, so the plant
/// web's schedule is a solid run where the animal web's is a pulse. The pair still exists for the
/// plant side because the *client* composes one larder projection out of every source's schedule, and
/// a continuous source has to contribute its own turns rather than be special-cased there.
///
/// Simulated on a private clone through the same take path the real turn runs, so the schedule is
/// what the sim will really pay. Unlike its animal twin there is no early completion test: a stripped
/// stand reseeds and regrows, so its remaining slots are genuinely small-but-positive rather than
/// "gone", and a truly dead source simply fills the schedule with zeros.
// Same shape as its `realized` sibling — the projection needs the full take context.
#[allow(clippy::too_many_arguments)]
pub fn project_arrivals_forage(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    per_worker_biomass_capacity: f32,
    seasonal: f32,
    output_multiplier: f32,
    hands: f32,
    floor: f32,
    // **What this crew carries home** — see [`project_realized_forage`].
    take_species: &TakeSelection,
    horizon: u32,
) -> Vec<f32> {
    // `LaborConfig::validate` pins `horizon > 0`; a zero horizon yields an empty schedule, which the
    // client reads as "no data" exactly like an unprojected row.
    let mut schedule = vec![0.0_f32; horizon as usize];
    let mut sim = patch.clone();
    for slot in schedule.iter_mut() {
        // Logistics: the patch regrows first, exactly as `advance_forage_regrowth` runs before the
        // Population stage's gather.
        regrow_patch(&mut sim, forage);
        // Population: the same one path `project_realized_forage` and the real Forage arm both take —
        // the drawn-down policy gather through the shared `forage_take`, at every plant rung.
        *slot = {
            forage_take(
                &mut sim,
                tile_composition,
                hands,
                floor,
                take_species,
                forage,
                flora,
                output_multiplier,
                per_worker_biomass_capacity,
                seasonal,
            )
            .to_f32()
        };
    }
    schedule
}

/// The assign-time yield telemetry seed for a **Forage** source: what staffing `patch` with `workers`
/// gatherers under `policy` will pay next turn, in the same shape the Forage arm of
/// `advance_labor_allocation` records after the take. Reuses `forage_forecast` (hence `forage_take`'s
/// own ceiling/conversion helpers) and the shared MSY `sustainable_yield`, so the seed is exactly the
/// number the turn then produces — no jump. The animal mirror is `fauna::hunt_source_yield_preview`.
// The seed composes the whole telemetry row, so it carries the full take context (see the sibling
// `project_realized_forage`).
#[allow(clippy::too_many_arguments)]
pub fn forage_source_yield_preview(
    patch: &ForagePatch,
    tile_composition: &[FloraShare],
    forage: &ForageLaborConfig,
    flora: &FloraConfig,
    per_worker_biomass_capacity: f32,
    seasonal: f32,
    output_multiplier: f32,
    workers: u32,
    // **The hands this crew spends keeping the patch first** (`docs/plan_site_crews.md` §2.1) —
    // [`crate::systems::prospective_keep_hands`] for a kept patch, [`crate::fauna::NO_HANDS`] for one
    // that owes nothing. The take is quoted on the rest.
    keep_hands: f32,
    floor: f32,
    // **What this crew carries home** — empty is the whole basket. The seed must price the selection
    // the command just stored, or the row a player reads before committing is not the row the turn
    // pays (the `forecast == actual` rule, one axis over from the floor).
    take_species: &TakeSelection,
    realized_horizon: u32,
    arrivals_horizon: u32,
    // `combat_config.forecast_range_sigmas`. **The plant web has no stochastic stage** — no
    // engagement, no retreat, no fight — so its band is always a point whatever this says; it is
    // threaded so both webs seed their row through the one `fauna::forecast_source_yield`.
    range_sigmas: f32,
) -> SourceYield {
    let take_hands = (workers as f32 - keep_hands).max(crate::fauna::NO_HANDS);
    let forecast = forage_forecast(
        patch,
        tile_composition,
        forage,
        flora,
        forage_per_worker_biomass(per_worker_biomass_capacity, seasonal),
        output_multiplier,
        take_species,
    );
    // The patch's OWN MSY (`patch_ecology`) — a tended patch's sustainable line sits on its boosted
    // curve, so a Sustain gather of it reads no ⚠ while a Surplus gather of it does. Reading
    // `forage.ecology` here would flag every tended Sustain as an overdraw.
    //
    // **The reference line narrows with the take it sits beside.** A crew gathering one species of a
    // mixed stand is comparing what it took against what *that* stand sustains, so both the stock
    // terms and the conversion read the selected subset — the same scaling the ceiling gets.
    let selected = selected_biomass_share(
        &patch_composition(patch, tile_composition, flora, forage),
        take_species,
    );
    let sustainable = forage_provisions(
        sustainable_yield(
            patch.biomass * selected,
            patch.carrying_capacity * selected,
            &patch_ecology(patch, forage),
        ),
        patch_provisions_per_biomass_taking(patch, tile_composition, flora, forage, take_species),
        output_multiplier,
    );
    // The steady headline is the forward projection from THIS patch state — the same computation the
    // resolved Forage arm runs. A seed is struck between turns, so its first step regrows; the
    // resolved arm reads the patch after that regrowth.
    let realized = project_realized_forage(
        patch,
        tile_composition,
        forage,
        flora,
        per_worker_biomass_capacity,
        seasonal,
        output_multiplier,
        take_hands,
        floor,
        take_species,
        realized_horizon,
        crate::fauna::ProjectionStart::BeforeRegrowth,
    );
    // The discrete twin, from the same patch state: what lands on each of the next
    // `arrivals_horizon` turns. A gather is continuous, so this is normally positive throughout.
    let arrivals = project_arrivals_forage(
        patch,
        tile_composition,
        forage,
        flora,
        per_worker_biomass_capacity,
        seasonal,
        output_multiplier,
        take_hands,
        floor,
        take_species,
        arrivals_horizon,
    );
    // **`managed` is rung 3 ONLY** (slice 7). It marks the sources whose harvest cannot overdraw —
    // and since rung 2 went back to being a drawn-down wild stand, a *tended* patch can be over-farmed
    // like any other, so it must keep its real sustainable line and its real ⚠.
    forecast_source_yield(
        &forecast,
        sustainable,
        patch.is_field(),
        workers,
        take_hands,
        floor,
        realized,
        arrivals,
        // The ⚠, off this patch's own curve and this crew's carry — see [`forage_take_overdraws`].
        forage_take_overdraws(
            patch,
            forage,
            patch.biomass * selected,
            patch.carrying_capacity * selected,
            take_hands * forage_per_worker_biomass(per_worker_biomass_capacity, seasonal),
            floor,
        ),
        range_sigmas,
    )
}

/// TEMPORARY measurement harness (`#[ignore]`d) for the harvest-stance design review — it drives the
/// shipped take/regrowth/build functions of **both** webs forward and prints the tables. Lives here
/// because the plant half needs this module's private `regrow_patch`. Delete with the review.
#[cfg(test)]
mod stance_probe;

#[cfg(test)]
mod tests {
    use crate::ladder_ids::shipped;
    /// **The shipped EQUIPPED gather rate** — what a kitted crew carries, off the baskets' own
    /// tier. `labor_config`'s `forage.per_worker_biomass_capacity` is the *bare-handed* baseline
    /// since quality tiers landed, so a fixture that wants "an ordinary band" asks the item table.
    fn equipped_gather_rate() -> f32 {
        crate::equipment_config::EquipmentConfig::builtin().equipped_reference(
            crate::equipment_config::EquipmentStat::ForageCarry,
            crate::labor_config::LaborConfig::builtin()
                .forage
                .per_worker_biomass_capacity,
        )
    }

    use super::*;
    use crate::intensification::RUNG_COST_UNSCALED;
    use crate::labor_config::LaborConfig;
    use sim_runtime::TerrainType;

    /// The **shipped** forage config (the per-biome capacity table lives only in the JSON — the
    /// struct default is deliberately empty, so `ForageLaborConfig::default()` would read every
    /// biome as barren). Mirrors `graze::tests::test_graze_config`.
    /// **⛔ A FIELD NEVER PAYS LESS PER UNIT THAN THE TENDED PATCH BENEATH IT** — the reported bug,
    /// at the staffing it was reported at.
    ///
    /// `favored_conversion_gain` fell through to the identity at `plant:farm`, so a Field converted
    /// each unit of biomass at **half** the rung below. Play saw a completed tended patch pay 2.00
    /// food/turn and the same tile sown to a Field pay 1.33, at the same two tenders.
    ///
    /// # THE CREW MUST BE CARRY-LIMITED, AND THAT IS ASSERTED
    ///
    /// The Field's compensating gains are capacity ×2.53 and regrowth ×2.53 — **both of which only
    /// pay if you can carry more**. On a crew whose take is bounded by the escapement floor rather
    /// than by its own arms, the bigger stand pays for the lost conversion and the inversion never
    /// shows. So the precondition is load-bearing: without it this passes on a fixture where the bug
    /// could not appear.
    #[test]
    fn a_field_never_pays_less_per_unit_than_a_tended_patch() {
        const TENDERS: u32 = 2;
        let forage = test_forage_config();
        let flora = crate::flora_config::FloraConfig::builtin();
        let ladder = LadderConfig::builtin();
        let cap = forage.capacity_for(TEST_BIOME);
        let composition = flora.realized_composition(TEST_BIOME, REF_TILE, REF_SEED);

        let seat_and_take = |rung: RungId| -> (f32, f32, f32) {
            let (base, width) = plant_rung_span(rung, &ladder);
            let mut patch =
                ForagePatch::new(REF_TILE, cap, shipped::root_standing(shipped::plant()));
            patch.set_ladder_position(base + width, &ladder);
            patch.commit_species(REF_CROP);
            patch.carrying_capacity = patch_carrying_capacity(cap, &patch, &forage);
            patch.biomass = patch.carrying_capacity;
            patch.biomass_before_regrowth = patch.biomass;
            let room = forage_escapement_ceiling(
                crate::fauna::MSY_BIOMASS_FRACTION,
                patch.biomass,
                patch.carrying_capacity,
            );
            let carry = TENDERS as f32 * forage.per_worker_biomass_capacity;
            let food = forage_take(
                &mut patch,
                &composition,
                TENDERS as f32,
                crate::fauna::MSY_BIOMASS_FRACTION,
                &TakeSelection::EVERYTHING,
                &forage,
                &flora,
                1.0,
                forage.per_worker_biomass_capacity,
                1.0,
            );
            (food.to_f32(), room, carry)
        };

        let (tended_food, tended_room, carry) = seat_and_take(shipped::plant_tended());
        let (field_food, field_room, _) = seat_and_take(shipped::plant_farm());

        // **THE PRECONDITION** — both crews are bounded by their ARMS, not by the ground. If the
        // floor were binding, the Field's bigger stand would pay for the lost conversion and this
        // test would pass on a fixture the bug could never have appeared in.
        assert!(
            carry < tended_room && carry < field_room,
            "PRECONDITION: the crew must be CARRY-limited on both rungs — carry {carry} against \
             rooms {tended_room} (tended) and {field_room} (field)"
        );
        assert!(
            tended_food > 0.0,
            "PRECONDITION: the tended patch must pay something, or the ratio is 0/0"
        );

        assert!(
            field_food >= tended_food,
            "a Field must never pay less than the tended patch beneath it: {field_food} against \
             {tended_food} at {TENDERS} tenders"
        );
    }

    /// **THE CONVERSION IS FLAT ACROSS THE TENDED→FIELD SPAN, NOT SLIDING.** Every rung quantity
    /// interpolates on the position, so with rung 3's gain missing the conversion *slid down* from
    /// 2.0 to 1.0 as a Sow was raised — the player watched their food fall while they built. With
    /// both rungs at 2.0 the interpolation is flat, which is what makes the fix continuous rather
    /// than a step at completion.
    ///
    /// Swept across the span rather than checked at the ends, because a slide is a *shape*: the two
    /// endpoints agree under the bug too.
    #[test]
    fn the_conversion_gain_is_flat_across_the_sow() {
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let (base, width) = plant_rung_span(shipped::plant_farm(), &ladder);
        let tended_gain = forage.cultivation.tended_conversion_gain;
        assert!(
            tended_gain > NO_CONVERSION_GAIN,
            "fixture: the tended rung must convert above the identity, or 'flat' is trivially true"
        );

        for step in 0..=10 {
            let fraction = step as f32 / 10.0;
            let mut patch = ForagePatch::new(
                REF_TILE,
                forage.capacity_for(TEST_BIOME),
                shipped::root_standing(shipped::plant()),
            );
            patch.set_ladder_position(base + width * fraction, &ladder);
            let gain = patch_interpolate(&patch, |rung| favored_conversion_gain(rung, &forage));
            assert!(
                (gain - tended_gain).abs() < 1e-4,
                "at {fraction} up the Sow the conversion is {gain}, not the flat {tended_gain} — a \
                 slide here is the player's food falling while they build"
            );
        }
    }

    /// **The reference basket every yield figure in this arc is quoted on** — `AlluvialPlain`,
    /// `K = 195`, tile `(0,0)` under the shipped `sweep_tiles` seed, staple `wild_emmer`.
    const REF_SEED: u64 = 0x_F10A_5EED_C011_0010;
    const REF_TILE: UVec2 = UVec2::new(0, 0);
    const REF_CROP: &str = "wild_emmer";

    /// **⛔ WHAT EACH RUNG PAYS, AND THE HUMAN'S OWN CASE** — one tile, two tenders, tended against
    /// Field. That comparison is the bug: a completed tended patch paid 2.00 food/turn and the same
    /// tile sown to a Field paid 1.33, a rung paying *less* than the rung beneath it.
    ///
    /// Run with `cargo test -p core_sim --lib probe_the_rung_yields -- --ignored --nocapture`.
    #[test]
    #[ignore = "measurement harness — run with --ignored --nocapture"]
    fn probe_the_rung_yields() {
        let forage = test_forage_config();
        let flora = crate::flora_config::FloraConfig::builtin();
        let ladder = LadderConfig::builtin();
        let cap = forage.capacity_for(TEST_BIOME);
        let composition = flora.realized_composition(TEST_BIOME, REF_TILE, REF_SEED);

        println!("\n=== REFERENCE BASKET: {TEST_BIOME:?}, K={cap}, crop {REF_CROP} ===");
        println!("  quote basis (unbounded crew), provisions/turn:");
        println!(
            "    wild   = {:.4}",
            wild_payoff(
                REF_TILE,
                cap,
                &composition,
                &flora,
                &forage,
                1.0,
                shipped::ladder()
            )
        );
        for (label, rung) in [
            ("tended", shipped::plant_tended()),
            ("field ", shipped::plant_farm()),
        ] {
            let paid = commit_payoff(
                REF_TILE,
                cap,
                REF_CROP,
                &composition,
                &flora,
                &forage,
                1.0,
                shipped::ladder(),
                rung,
            );
            println!("    {label} = {:.4}", paid);
        }

        // **THE REPORTED CASE.** A real patch on each rung, drawn by the same two tenders at the
        // same Sustain floor — carry-capped, which is why the Field's capacity gain cannot pay for
        // the conversion it lost.
        const TENDERS: u32 = 2;
        let carry = TENDERS as f32 * forage.per_worker_biomass_capacity;
        println!("\n  two tenders, carry-capped at {carry} biomass/turn:");
        for (label, rung) in [
            ("tended", shipped::plant_tended()),
            ("field ", shipped::plant_farm()),
        ] {
            let (base, width) = plant_rung_span(rung, &ladder);
            let mut patch =
                ForagePatch::new(REF_TILE, cap, shipped::root_standing(shipped::plant()));
            patch.set_ladder_position(base + width, &ladder);
            patch.commit_species(REF_CROP);
            patch.carrying_capacity = patch_carrying_capacity(cap, &patch, &forage);
            patch.biomass = patch.carrying_capacity;
            patch.biomass_before_regrowth = patch.biomass;
            let paid = forage_take(
                &mut patch,
                &composition,
                TENDERS as f32,
                crate::fauna::MSY_BIOMASS_FRACTION,
                &TakeSelection::EVERYTHING,
                &forage,
                &flora,
                1.0,
                forage.per_worker_biomass_capacity,
                1.0,
            );
            println!(
                "    {label}: K={:8.2}  conversion x{:.2}  food/turn = {:.4}",
                patch.carrying_capacity,
                favored_conversion_gain(
                    crate::forage::PlantPayoff::of_rung(shipped::ladder(), rung),
                    &forage
                ),
                paid.to_f32()
            );
        }
    }

    fn test_forage_config() -> ForageLaborConfig {
        LaborConfig::builtin().forage.clone()
    }

    // ---- A SOW IS PRICED BY WHAT IT REPLACES (`docs/plan_standing_upkeep.md` §4.15) ------------

    /// How close two work-unit figures have to be to be the same job. Pure f32 slack: the multiplier
    /// is a ratio of two subtractions and the cost is that times a config figure.
    const SAME_JOB: f32 = 1e-3;

    /// The reference basket resolved the one way this module resolves a basket.
    fn reference_basket() -> Vec<FloraShare> {
        crate::flora_config::FloraConfig::builtin()
            .realized_composition(TEST_BIOME, REF_TILE, REF_SEED)
    }

    /// A patch on the reference tile, committed to the reference crop and standing wherever the
    /// caller seats it — the fixture every price assertion below is struck on.
    fn reference_patch(position: f32, ladder: &LadderConfig) -> ForagePatch {
        let forage = test_forage_config();
        let mut patch = ForagePatch::new(
            REF_TILE,
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );
        patch.commit_species(REF_CROP);
        patch.set_ladder_position(position, ladder);
        patch
    }

    /// ⛔ **ORDINARY SOWABLE GROUND STILL COSTS EXACTLY WHAT IT COSTS TODAY.**
    ///
    /// This is the pacing-neutrality claim asserted rather than asserted in prose: the anchor
    /// (`field_reference_crop_share`) is the reference basket's own **weeded** share, so a Sow on the
    /// reference tile is the `plant:farm` rung's declared `work_cost` and nothing else. Move the
    /// anchor and this fails, which is the point of it — the shipped number means *"what a Sow costs
    /// on ordinary ground"*, and it stops meaning that silently otherwise.
    #[test]
    fn a_sow_on_the_reference_basket_costs_the_rungs_declared_price() {
        let forage = test_forage_config();
        let flora = crate::flora_config::FloraConfig::builtin();
        let ladder = LadderConfig::builtin();
        let composition = reference_basket();
        // **PRECONDITION** — the anchor really is this basket's weeded share, so the equality below
        // is the reference doing its job and not two arbitrary numbers meeting.
        let weeded_share = field_replaced_share(&composition, REF_CROP, &flora, &forage);
        assert!(
            (weeded_share - forage.cultivation.field_reference_crop_share).abs() < SAME_JOB,
            "PRECONDITION: the anchor {} must be the reference basket's own weeded share of \
             {REF_CROP} ({weeded_share}), or this test proves nothing about pacing",
            forage.cultivation.field_reference_crop_share
        );

        let patch = reference_patch(RUNG_UNSTARTED, &ladder);
        let multiplier =
            patch_field_cost_multiplier(&patch, &composition, &flora, &forage, &ladder);
        assert!(
            (multiplier - RUNG_COST_UNSCALED).abs() < SAME_JOB,
            "the reference basket must price a Sow at the ladder's own figure, got {multiplier}"
        );
        let declared = plant_rung_span(shipped::plant_farm(), &ladder).1;
        let here = plant_rung_span_at(shipped::plant_farm(), &ladder, multiplier).1;
        assert!(
            (here - declared).abs() < SAME_JOB,
            "and therefore the same span in work units: {here} against {declared}"
        );
    }

    /// **A METER IS FULL WHEN THE PATCH IS FULL, AND `1.0` IS THE ONLY FULL THERE IS.**
    const A_FULL_METER: f32 = 1.0;

    /// What a floor-to-integer percent readout prints for [`A_FULL_METER`] — the client's
    /// `HudFormat.progress_percent` **floors** deliberately, so this is the number the tile card
    /// shows and `99` is the defect.
    const A_FULL_METER_PERCENT: f32 = 100.0;

    /// **HOW MANY SOW PRICES THE SWEEP BELOW WALKS.** The whole legal span of
    /// `field_cost_multiplier_at_share` in even steps of the crop share that produces it: enough to
    /// straddle every `f32` rounding boundary in the span many times over (measured: ~38% of prices
    /// in the range round, in both directions), and cheap enough to be an ordinary unit test. The
    /// test asserts it actually caught some, so a sample that stopped covering them fails loudly
    /// rather than passing vacuously.
    const SOW_PRICE_SAMPLES: u32 = 512;

    /// **A CREW THAT FINISHES THE FIELD IN ONE CALL** — far more work than the dearest legal Sow, so
    /// the accrual lands on its cap, which is the state this test is about.
    const WORK_ENOUGH_FOR_ANY_FIELD: f32 = 10_000.0;

    /// ⛔ **A RUNG THE PATCH *HOLDS* PUBLISHES A FULL METER — AT EVERY PRICE THE GAME CAN QUOTE.**
    ///
    /// `is_field()` and `fieldProgress` answer the same question, so they may never disagree. They
    /// did: the accrual caps the position at `base + width`, `RungStanding::at` calls the rung
    /// complete at that same sum, and the meter was published as `position − base` — and
    /// `fl(base + width) − base` is **not** `width` whenever that addition rounds. On the shipped
    /// ladder it rounds for **most** Sow prices, so a finished Field published `0.99999994`, the
    /// client floored it, and the tile card read *"Field 99%"* beside a `⌃` mark offering to build
    /// the Field the patch was already standing on.
    ///
    /// # THE SWEEP IS THE TEST — ONE PRICE WOULD HAVE PASSED
    ///
    /// A hand-picked multiplier is exactly how this survived: roughly three prices in five are
    /// exact, and the defect is invisible at every one of them. So the claim is made over the whole
    /// legal span of the shipped price curve, walked through
    /// [`field_cost_multiplier_at_share`] — the game's own producer of the number — rather than off
    /// copied literals, and the rounding it is about is asserted to have actually occurred.
    ///
    /// **And it drives the real accrual.** `accrue_to` is the seam a Sow banks through, so the
    /// position under test is the one play produces, cap and all, rather than a figure written into
    /// the meter by the test.
    #[test]
    fn a_field_the_patch_holds_publishes_a_full_meter_at_every_legal_price() {
        let cultivation = &test_forage_config().cultivation;
        let ladder = LadderConfig::builtin();
        let faction = FactionId(1);
        let mut prices_that_round = 0_u32;

        for sample in 0..SOW_PRICE_SAMPLES {
            // The crop share is what the game varies; the multiplier is what it derives from it, and
            // sweeping the share end to end sweeps the multiplier across both its clamps.
            let share = sample as f32 / (SOW_PRICE_SAMPLES - 1) as f32;
            let multiplier = field_cost_multiplier_at_share(share, cultivation);

            let mut patch = reference_patch(RUNG_UNSTARTED, &ladder);
            patch.price_field_rung(multiplier, &ladder);
            let (base, width) = patch_rung_span(&patch, shipped::plant_farm(), &ladder);
            if base + width - base != width {
                prices_that_round += 1;
            }
            patch.accrue_to(
                faction,
                WORK_ENOUGH_FOR_ANY_FIELD,
                shipped::plant_farm(),
                &ladder,
            );

            assert!(
                patch.is_field(),
                "PRECONDITION at share {share}: a crew with {WORK_ENOUGH_FOR_ANY_FIELD} work \
                 must finish a Field costing {width}"
            );
            let done = patch_rung_work_done(&patch, shipped::plant_farm(), &ladder);
            let fraction = intensification::build_fraction(done, width);
            assert_eq!(
                fraction,
                A_FULL_METER,
                "a Field the patch HOLDS must publish a full meter: share {share} prices the \
                 rung at {width} work units, the position stands at {} and the meter read \
                 {done}",
                patch.ladder_position()
            );
            assert_eq!(
                (fraction * A_FULL_METER_PERCENT).floor(),
                A_FULL_METER_PERCENT,
                "and a floor-to-integer percent readout must print {A_FULL_METER_PERCENT}, not 99"
            );
        }

        assert!(
            prices_that_round > 0,
            "PRECONDITION: the sweep must contain prices where `fl(base + width) − base` is not \
             `width`, or it cannot tell the defect from the fix"
        );
    }

    /// **A CROP THAT ALREADY HOLDS THE GROUND IS CHEAP; ONE THAT BARELY STANDS THERE IS DEAR** — and
    /// both ends are clamped.
    ///
    /// The floor exists because ground already wholly the crop replaces **nothing**, so an unclamped
    /// ratio is exactly zero there — and you still lay the rows, still put the seed in, and still
    /// collect the Field's capacity and regrowth gains. The ceiling exists because a marginal crop's
    /// price would otherwise be bounded only by the anchor, which is a tuning dial.
    #[test]
    fn a_sows_price_rises_with_what_it_replaces_and_is_clamped_at_both_ends() {
        let cultivation = &test_forage_config().cultivation;
        let anchor = cultivation.field_reference_crop_share;

        let dominant = field_cost_multiplier_at_share((anchor + WHOLE_BASKET) / 2.0, cultivation);
        let marginal = field_cost_multiplier_at_share(anchor / 2.0, cultivation);
        assert!(
            dominant < RUNG_COST_UNSCALED,
            "a crop holding more than the reference is TIDYING and must cost less: {dominant}"
        );
        assert!(
            marginal > RUNG_COST_UNSCALED,
            "a crop holding less than the reference is REPLACING the tile and must cost more: \
             {marginal}"
        );

        // **PRECONDITION for the ceiling**: the unclamped ratio at a crop that stands nowhere on the
        // tile has to exceed the ceiling, or the clamp below is dead and this proves nothing.
        let unclamped_worst = WHOLE_BASKET / (WHOLE_BASKET - anchor);
        assert!(
            unclamped_worst > cultivation.field_share_cost_ceiling,
            "PRECONDITION: the ceiling {} must actually bind ({unclamped_worst} unclamped)",
            cultivation.field_share_cost_ceiling
        );
        assert!(
            (field_cost_multiplier_at_share(NO_SHARE, cultivation)
                - cultivation.field_share_cost_ceiling)
                .abs()
                < SAME_JOB,
            "a crop the tile does not grow is priced at the ceiling and no dearer"
        );
        assert!(
            (field_cost_multiplier_at_share(WHOLE_BASKET, cultivation)
                - cultivation.field_share_cost_floor)
                .abs()
                < SAME_JOB,
            "ground already wholly the crop is priced at the floor — never free"
        );
    }

    /// ⛔ **THE PRICE DOES NOT MOVE WHILE THE LEG IS BEING RAISED**, even though the mix underneath it
    /// is interpolating the whole time.
    ///
    /// This is the invariant the *measure once per leg* rule exists to protect, and it is the one a
    /// future change is most likely to break in silence. [`patch_composition`] interpolates across the
    /// rung being raised, so a Sow raises its own crop's share continuously as it proceeds: a live
    /// measure would shrink the remaining work as the work was done — a job that accelerates itself —
    /// and it would turn the chained finish date from an exact construction into a drifting estimate.
    #[test]
    fn a_running_sows_price_holds_while_the_mix_moves_under_it() {
        let forage = test_forage_config();
        let flora = crate::flora_config::FloraConfig::builtin();
        let ladder = LadderConfig::builtin();
        let composition = reference_basket();
        let field_base = plant_rung_span(shipped::plant_farm(), &ladder).0;

        // A Sow that began on ground the crop barely holds — priced dear, and stamped.
        const A_DEAR_SOW: f32 = 1.8;
        let mut patch = reference_patch(field_base, &ladder);
        assert!(
            patch.price_field_rung(A_DEAR_SOW, &ladder),
            "the first quote is the quote"
        );
        let quoted_span = patch_rung_span(&patch, shipped::plant_farm(), &ladder).1;

        let mut shares = Vec::new();
        let mut prices = Vec::new();
        for step in 1..=4 {
            patch.set_ladder_position(field_base + quoted_span * (step as f32 / 5.0), &ladder);
            shares.push(
                patch_composition(&patch, &composition, &flora, &forage)
                    .iter()
                    .find(|entry| entry.species == REF_CROP)
                    .map_or(NO_SHARE, |entry| entry.share),
            );
            prices.push(patch_field_cost_multiplier(
                &patch,
                &composition,
                &flora,
                &forage,
                &ladder,
            ));
        }
        // **PRECONDITION: the mix really is moving**, or a frozen price is frozen for no reason.
        assert!(
            shares.windows(2).any(|pair| pair[1] > pair[0] + 1e-4),
            "PRECONDITION: the crop's share must climb as the Sow proceeds — {shares:?}"
        );
        assert!(
            prices
                .iter()
                .all(|price| (price - A_DEAR_SOW).abs() < SAME_JOB),
            "the leg's price is fixed for the whole of the leg: {prices:?} against {A_DEAR_SOW}"
        );
        // …and re-quoting a leg already in flight is refused rather than silently honoured.
        assert!(
            !patch.price_field_rung(RUNG_COST_UNSCALED, &ladder),
            "a leg in flight cannot be re-priced"
        );
    }

    /// **THE PRICE LAPSES ONLY WHEN THE LEG DOES.** A Field bled back to the rung's base has nothing
    /// banked on it, so the quote it was sold at is spent and the next Sow measures the ground as it
    /// then stands — which is what makes the rule *"re-measure when the leg starts"* true of a
    /// re-attempt as well as of a first attempt.
    #[test]
    fn a_field_bled_back_to_its_base_is_re_quoted() {
        let ladder = LadderConfig::builtin();
        let field_base = plant_rung_span(shipped::plant_farm(), &ladder).0;
        const A_DEAR_SOW: f32 = 1.8;
        let mut patch = reference_patch(field_base, &ladder);
        patch.price_field_rung(A_DEAR_SOW, &ladder);
        patch.set_ladder_position(field_base + 1.0, &ladder);
        assert_eq!(
            patch.quoted_field_cost_multiplier(),
            Some(A_DEAR_SOW),
            "work banked on the leg holds its price"
        );
        patch.set_ladder_position(field_base, &ladder);
        assert_eq!(
            patch.quoted_field_cost_multiplier(),
            None,
            "a leg with nothing left on it is unquoted again"
        );
    }

    /// ⛔ **HOLDING A FIELD COSTS WHAT THE PLACE IS BIG, NEVER WHAT USED TO GROW ON IT.**
    ///
    /// `plant:farm`'s upkeep is `scaled_by: source_load`, which reads the **tile's** `K`. A Sow's own
    /// price is a second scale term, and billing the hold against both is exactly the failure
    /// `capacity_per_tender`'s note records one account over. So a Field that was dear to sow and one
    /// that was cheap owe the identical rate once they stand.
    #[test]
    fn the_field_upkeep_is_the_same_however_dear_the_sow_was() {
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let tile_capacity = test_tile_capacity();
        let field_base = plant_rung_span(shipped::plant_farm(), &ladder).0;

        let demands: Vec<f32> = [
            forage.cultivation.field_share_cost_floor,
            RUNG_COST_UNSCALED,
            forage.cultivation.field_share_cost_ceiling,
        ]
        .into_iter()
        .map(|multiplier| {
            let mut patch = reference_patch(field_base, &ladder);
            patch.price_field_rung(multiplier, &ladder);
            // Each one a FINISHED Field — its own top, at its own price.
            let (base, width) = patch_rung_span(&patch, shipped::plant_farm(), &ladder);
            patch.set_ladder_position(base + width, &ladder);
            assert!(
                patch.is_field(),
                "the fixture must actually stand on rung 3"
            );
            patch_upkeep_demand(&patch, &ladder, tile_capacity, &forage)
        })
        .collect();

        assert!(
            demands[0] > NO_UPKEEP_DEMAND,
            "PRECONDITION: a standing Field must owe something, or this compares zeroes: {demands:?}"
        );
        assert!(
            demands
                .windows(2)
                .all(|pair| (pair[0] - pair[1]).abs() < SAME_JOB),
            "the hold is the tile's size and nothing else: {demands:?}"
        );
    }

    /// The biome the patch-mechanics tests stand their patch on. Any positive-capacity biome works
    /// (the mechanics are cap-relative); `AlluvialPlain` is the richest common human ground and the
    /// one a `RiverineDelta` food module actually sits on.
    const TEST_BIOME: TerrainType = TerrainType::AlluvialPlain;

    /// **[`TEST_BIOME`] IS THE REFERENCE TILE**, and every upkeep assertion below leans on it: its
    /// own `K` (195) is exactly `forage.cultivation.capacity_per_tender`, so a patch standing on it
    /// presents [`ONE_TENDER_LOAD`] and owes precisely the rate its rung declares. A test that wants
    /// the *scaling* to show has to stand somewhere else — see
    /// [`a_rich_patch_costs_more_to_hold_than_a_thin_one`].
    fn test_tile_capacity() -> f32 {
        test_forage_config().capacity_for(TEST_BIOME)
    }

    /// **The basket of a patch standing on no tile at all** — empty, which is exactly what these
    /// mechanics tests want: they exercise biomass/regrowth/policy, not composition, and an empty
    /// basket makes every rate fall back to `forage.provisions_per_biomass`, the number the
    /// pre-basket assertions were written against. The basket's *own* behaviour is pinned in
    /// `tests/forage_basket_reweight.rs`.
    const NO_BASKET: &[FloraShare] = &[];

    /// A navigable river keeps the valley it cut: it stays mechanically `NavigableRiver`, but its
    /// RESOURCE reads route through the preserved underlying biome (`resource_terrain`), and it is
    /// always a fishery (forage gets the river bonus on top of the underlying; graze gets the plain
    /// underlying value — you don't pasture on the channel).
    #[test]
    fn navigable_hex_reads_underlying_biome_plus_river_forage_bonus() {
        use crate::fauna_config::FaunaConfig;
        use sim_runtime::{TerrainTags, TerrainType};

        let forage = test_forage_config();
        let graze = FaunaConfig::builtin().graze.clone();

        // A navigable hex cut through fertile grassland: mechanically water, underlying preserved.
        let underlying = TerrainType::PrairieSteppe;
        let navigable = Tile {
            terrain: TerrainType::NavigableRiver,
            terrain_tags: TerrainTags::WATER | TerrainTags::FRESHWATER,
            underlying_terrain: Some(underlying),
            ..Default::default()
        };

        // Terrain stays NavigableRiver (movement/naval unchanged); resources read the valley.
        assert_eq!(navigable.terrain, TerrainType::NavigableRiver);
        assert_eq!(navigable.resource_terrain(), underlying);

        // Forage = underlying + river fishing bonus (the seeded patch cap, via the SHARED helper).
        let expected_forage = forage.capacity_for(underlying) + forage.navigable_river_forage_bonus;
        assert_eq!(tile_forage_capacity(&forage, &navigable), expected_forage);
        assert!(expected_forage > forage.capacity_for(underlying)); // strictly richer than dry land

        // Graze = the underlying biome's pasture, no bonus.
        assert_eq!(
            graze.capacity_for(navigable.resource_terrain()),
            graze.capacity_for(underlying)
        );
        assert!(graze.capacity_for(navigable.resource_terrain()) > 0.0); // grassland grazes

        // Even over an otherwise-barren biome (no human food), a navigable hex STILL seeds a patch —
        // a navigable river is always a fishery — at just the bonus.
        let barren = TerrainType::Glacier;
        assert_eq!(forage.capacity_for(barren), NO_FORAGE_CAPACITY);
        let navigable_over_barren = Tile {
            terrain: TerrainType::NavigableRiver,
            underlying_terrain: Some(barren),
            ..Default::default()
        };
        assert_eq!(
            tile_forage_capacity(&forage, &navigable_over_barren),
            forage.navigable_river_forage_bonus
        );
        assert!(tile_forage_capacity(&forage, &navigable_over_barren) > NO_FORAGE_CAPACITY);
    }

    #[test]
    fn sustain_on_full_patch_yields_msy_and_draws_to_half_cap() {
        // Regression (Phase 0 bug): a patch AT carrying capacity used to yield 0 under Sustain
        // (logistic regrowth is 0 at K), so a full patch stayed stuck at 0 forever. The MSY-based
        // `sustainable_yield` ceiling skims regrowth at the most-productive biomass (K/2), so a
        // full patch yields a positive harvest and Sustain draws it DOWN toward K/2 and holds.
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let half_cap = cap * 0.5;
        let msy = sustainable_yield(cap, cap, &forage.ecology);
        assert!(
            msy > 0.0,
            "a full patch must be sustainably harvestable: {msy}"
        );

        // Seed FULL, exactly as real forage patches spawn.
        let mut patch = ForagePatch::new(
            UVec2::new(1, 1),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        patch.biomass = cap;
        patch.refresh_ecology_phase(&forage.ecology);
        assert_eq!(patch.ecology_phase, EcologyPhase::Thriving);

        // First Sustain gather off the full patch: **the standing surplus above `K/2`**, capped by
        // what the crew can carry. Under constant escapement the first harvest of an untouched patch
        // is the accumulated stock, not a rate — the crew empties the store the patch built up before
        // anyone worked it, and lands it exactly on its most productive biomass.
        let biomass_before = patch.biomass;
        let crew_cap = 20.0 * forage_per_worker_biomass(equipped_gather_rate(), 1.0);
        let expected_first = crew_cap.min(biomass_before - half_cap);
        let provisions = forage_take(
            &mut patch,
            NO_BASKET,
            20.0,
            0.5,
            &TakeSelection::EVERYTHING,
            &forage,
            &FloraConfig::builtin(),
            1.0,
            equipped_gather_rate(),
            1.0,
        );
        let take = biomass_before - patch.biomass;
        assert!(
            take > 0.0,
            "a full patch under Sustain must yield > 0: {take}"
        );
        assert!(
            (take - expected_first).abs() < 1e-3,
            "the first gather is the escapement surplus (crew permitting): {take} vs {expected_first}"
        );
        let actual = provisions.to_f32();
        assert!(
            (actual - take * forage.provisions_per_biomass).abs() < 1e-3,
            "the provisions paid are the take through the patch's own rate: {actual}"
        );
        assert!(
            patch.biomass >= half_cap - 1e-3,
            "Sustain never draws a patch below its escapement floor: {} vs {half_cap}",
            patch.biomass
        );

        // Over many take+regrowth turns Sustain draws the patch DOWN from full and then HOLDS: the
        // post-take biomass settles at the MSY point (K/2), so the stored biomass stabilizes just
        // above K/2 and the per-turn yield stays ≈ MSY (never falling back to 0).
        let mut prev = patch.biomass;
        let mut last_take = take;
        for turn in 0..200 {
            let before = patch.biomass;
            let _ = forage_take(
                &mut patch,
                NO_BASKET,
                20.0,
                0.5,
                &TakeSelection::EVERYTHING,
                &forage,
                &FloraConfig::builtin(),
                1.0,
                equipped_gather_rate(),
                1.0,
            );
            last_take = before - patch.biomass;
            regrow_patch(&mut patch, &forage);
            if turn >= 190 {
                assert!(
                    (patch.biomass - prev).abs() < 1.0,
                    "late turns: biomass has stabilized: {} vs {}",
                    patch.biomass,
                    prev
                );
            }
            prev = patch.biomass;
        }
        assert!(
            patch.biomass < cap,
            "Sustain drew the full patch down: {}",
            patch.biomass
        );
        assert!(
            patch.biomass > half_cap,
            "Sustain holds at/above the MSY point K/2: {} vs {}",
            patch.biomass,
            half_cap
        );
        assert!(
            (last_take - msy).abs() < 1e-3 && last_take > 0.0,
            "steady-state yield stays ≈ MSY: {last_take} vs {msy}"
        );
    }

    #[test]
    fn heavy_take_depletes_patch_and_drops_phase() {
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let mut patch = ForagePatch::new(
            UVec2::new(2, 3),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        patch.refresh_ecology_phase(&forage.ecology);
        assert_eq!(patch.ecology_phase, EcologyPhase::Thriving);

        // A heavier-than-sustainable draw (non-Sustain ceiling = throughput only) with enough
        // workers to out-pace regrowth drives biomass DOWN turn over turn and drops the phase.
        let mut last = patch.biomass;
        let mut saw_stressed = false;
        for _ in 0..40 {
            let _ = forage_take(
                &mut patch,
                NO_BASKET,
                3.0,
                0.0,
                &TakeSelection::EVERYTHING,
                &forage,
                &FloraConfig::builtin(),
                1.0,
                equipped_gather_rate(),
                1.0,
            );
            regrow_patch(&mut patch, &forage);
            assert!(patch.biomass < last + 1e-3, "biomass must trend downward");
            last = patch.biomass;
            if patch.ecology_phase == EcologyPhase::Stressed {
                saw_stressed = true;
            }
        }
        assert!(
            saw_stressed,
            "phase should pass through Stressed while depleting"
        );
        assert_eq!(patch.ecology_phase, EcologyPhase::Collapsing);
        assert!(patch.biomass < forage.ecology.collapse_fraction * cap);
    }

    /// The forage policy axis (parity with hunting): on an identical Thriving patch with ample
    /// workers (so the take is ceiling-bound, not throughput-bound), a **deeper floor** takes more —
    /// `Sustain ≤ Surplus < Deplete < Eradicate` — and the deeper floors deplete the patch faster
    /// (biomass drops more in a single turn).
    #[test]
    fn policy_ceilings_order_take_and_depletion() {
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let start = 0.8 * cap; // Thriving, clear positive net regrowth.
        let workers = 20; // worker_cap (20 × per_worker) far exceeds every policy ceiling.

        // One-turn take under each policy from the same starting biomass.
        let take_under = |policy: f32| -> (f32, f32) {
            let mut patch = ForagePatch::new(
                UVec2::new(1, 1),
                cap,
                shipped::root_standing(shipped::plant()),
            );
            patch.biomass = start;
            let provisions = forage_take(
                &mut patch,
                NO_BASKET,
                (workers) as f32,
                policy,
                &TakeSelection::EVERYTHING,
                &forage,
                &FloraConfig::builtin(),
                1.0,
                equipped_gather_rate(),
                1.0,
            );
            let take = start - patch.biomass;
            (take, provisions.to_f32())
        };

        let (sustain_take, _) = take_under(0.5);
        let (surplus_take, _) = take_under(0.3);
        let (deplete_take, _) = take_under(0.15);
        let (eradicate_take, _) = take_under(0.0);

        // Sustain is the regrowth skim; Surplus overdraws it; Deplete/Eradicate strip a share.
        assert!(sustain_take <= surplus_take + 1e-4, "Sustain ≤ Surplus");
        assert!(surplus_take < deplete_take, "Surplus < Deplete");
        assert!(deplete_take < eradicate_take, "Deplete < Eradicate");
        // Heavier policies deplete the patch faster (more biomass removed this turn).
        assert!(
            deplete_take > sustain_take,
            "Deplete depletes faster than Sustain"
        );
        assert!(
            eradicate_take > sustain_take,
            "Eradicate depletes faster than Sustain"
        );
        // Sustain takes exactly the stock standing above its escapement floor — `B − K/2` at
        // `B = 0.8·K` — and so leaves the patch **on** its most productive biomass, never below it.
        let expected_sustain = start - cap * crate::fauna::MSY_BIOMASS_FRACTION;
        assert!(
            (sustain_take - expected_sustain).abs() < 1e-3,
            "Sustain takes `B - K/2`: {sustain_take} vs {expected_sustain}"
        );
    }

    #[test]
    fn below_cap_patch_regrows_toward_cap() {
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let mut patch = ForagePatch::new(
            UVec2::new(0, 0),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        patch.biomass = 0.25 * cap;
        patch.refresh_ecology_phase(&forage.ecology);

        let mut prev = patch.biomass;
        for _ in 0..30 {
            regrow_patch(&mut patch, &forage);
            assert!(patch.biomass >= prev, "regrowth must be monotonic upward");
            prev = patch.biomass;
        }
        // Converges toward the cap.
        assert!(patch.biomass > 0.9 * cap);
        assert!(patch.biomass <= cap);
        assert_eq!(patch.ecology_phase, EcologyPhase::Thriving);
    }

    #[test]
    fn crashed_patch_recovers_no_extinction() {
        // Pure-logistic regrowth: a patch driven far below the Allee threshold still recovers
        // (plants have no critical-depensation crash / extinction floor).
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let mut patch = ForagePatch::new(
            UVec2::new(4, 4),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        patch.biomass = 0.02 * cap;
        patch.refresh_ecology_phase(&forage.ecology);
        assert_eq!(patch.ecology_phase, EcologyPhase::Collapsing);

        for _ in 0..80 {
            regrow_patch(&mut patch, &forage);
        }
        assert_eq!(patch.ecology_phase, EcologyPhase::Thriving);
        assert!(patch.biomass > forage.ecology.stressed_fraction * cap);
    }

    #[test]
    fn zero_biomass_patch_reseeds_and_recovers() {
        // Regression: a patch driven to *exactly* 0 (repeated Eradicate + f32 underflow,
        // `take_fraction = 1.0`, or a snapshot restore carrying biomass = 0) used to be stuck at 0
        // forever, because `logistic_regrowth(0, ..) == 0`. The reseed floor lifts a depleted patch
        // to a small standing crop each turn, so it recovers via normal regrowth — the "a feral
        // patch always recovers" invariant is now backed by code, not just the docstring.
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let floor = forage.reseed_floor_fraction * cap;
        assert!(floor > 0.0, "reseed floor must be a positive standing crop");

        let mut patch = ForagePatch::new(
            UVec2::new(5, 5),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        patch.biomass = 0.0;
        patch.refresh_ecology_phase(&forage.ecology);

        // One turn off dead-zero: reseeded to the floor and already regrowing above it (> 0).
        regrow_patch(&mut patch, &forage);
        assert!(
            patch.biomass > 0.0,
            "a 0-biomass patch must escape 0 via the reseed floor: {}",
            patch.biomass
        );
        assert!(patch.biomass >= floor);

        // Over subsequent turns it recovers toward a healthy level (Thriving), just like a patch
        // seeded a hair above 0 — no permanent stall at 0.
        for _ in 0..80 {
            regrow_patch(&mut patch, &forage);
        }
        assert_eq!(patch.ecology_phase, EcologyPhase::Thriving);
        assert!(patch.biomass > forage.ecology.stressed_fraction * cap);
    }

    #[test]
    fn continuous_eradicate_bottoms_at_floor_then_recovers() {
        // The floor is small enough that Eradicate still crashes the patch hard (into Collapsing),
        // but it can't drive it *permanently* to 0: the patch bottoms out at ~the reseed floor and
        // recovers once Eradicate stops.
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let floor = forage.reseed_floor_fraction * cap;
        let mut patch = ForagePatch::new(
            UVec2::new(6, 6),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        patch.refresh_ecology_phase(&forage.ecology);

        // Hammer with Eradicate + regrowth: biomass crashes but never sits at 0 — it floats at/above
        // the reseed floor while still reading Collapsing (a hard crash, not extinction).
        for _ in 0..60 {
            let _ = forage_take(
                &mut patch,
                NO_BASKET,
                50.0,
                0.0,
                &TakeSelection::EVERYTHING,
                &forage,
                &FloraConfig::builtin(),
                1.0,
                equipped_gather_rate(),
                1.0,
            );
            regrow_patch(&mut patch, &forage);
            assert!(
                patch.biomass > 0.0,
                "Eradicate must not permanently zero a patch"
            );
        }
        assert!(
            patch.biomass < cap * forage.ecology.collapse_fraction,
            "Eradicate still crashes the patch hard: {} vs {}",
            patch.biomass,
            cap * forage.ecology.collapse_fraction
        );
        assert_eq!(patch.ecology_phase, EcologyPhase::Collapsing);

        // Stop hunting: from the crashed floor the patch recovers all the way back to Thriving.
        for _ in 0..120 {
            regrow_patch(&mut patch, &forage);
        }
        assert_eq!(patch.ecology_phase, EcologyPhase::Thriving);
        assert!(patch.biomass >= floor);
    }

    #[test]
    fn reseed_floor_leaves_healthy_patch_regrowth_unchanged() {
        // A patch above the floor must regrow identically with or without the reseed lift (the floor
        // only reseeds depleted patches — a healthy patch is untouched).
        let forage = test_forage_config();
        // The "no reseed" baseline — the shipped config with only the lift switched off.
        let no_floor_forage = ForageLaborConfig {
            reseed_floor_fraction: 0.0,
            ..forage.clone()
        };
        let cap = forage.capacity_for(TEST_BIOME);
        let start = 0.5 * cap; // comfortably above reseed_floor_fraction × cap.

        let mut with_floor = ForagePatch::new(
            UVec2::new(7, 7),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        with_floor.biomass = start;
        let mut without_floor = ForagePatch::new(
            UVec2::new(8, 8),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        without_floor.biomass = start;

        for _ in 0..30 {
            regrow_patch(&mut with_floor, &forage);
            // A zero floor is the "no reseed" baseline.
            regrow_patch(&mut without_floor, &no_floor_forage);
        }
        assert!(
            (with_floor.biomass - without_floor.biomass).abs() < 1e-6,
            "reseed floor must not perturb a healthy patch's regrowth: {} vs {}",
            with_floor.biomass,
            without_floor.biomass
        );
    }

    #[test]
    fn sustainable_yield_is_zero_below_allee() {
        // A collapsing (sub-Allee) patch is not sustainably harvestable.
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let below_allee = forage.ecology.collapse_fraction * cap * 0.5;
        assert_eq!(
            sustainable_yield(below_allee, cap, &forage.ecology),
            0.0,
            "a collapsing patch has no sustainable yield"
        );
    }

    #[test]
    fn sustainable_yield_plateaus_at_msy_above_half_cap() {
        // For any healthy biomass (>= K/2) the MSY ceiling is flat at the K/2 peak.
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let msy = sustainable_yield(cap * 0.5, cap, &forage.ecology);
        assert!(msy > 0.0);
        for frac in [0.5_f32, 0.6, 0.75, 0.9, 1.0] {
            assert!(
                (sustainable_yield(cap * frac, cap, &forage.ecology) - msy).abs() < 1e-6,
                "flat MSY plateau at biomass = {frac}·K"
            );
        }
    }

    /// The Cultivate job every patch-level test below is priced against — the shipped `plant:tended`
    /// cost, so the arithmetic reads in the units the config states. Read off the ladder rather than
    /// transcribed: a retune must move these fixtures with it, not silently invalidate them.
    fn cultivate_cost(ladder: &LadderConfig) -> f32 {
        plant_rung_span(shipped::plant_tended(), ladder).1
    }

    /// The Sow job's own span, one rung up.
    fn field_cost(ladder: &LadderConfig) -> f32 {
        plant_rung_span(shipped::plant_farm(), ladder).1
    }

    #[test]
    fn cultivation_accrual_is_owner_locked_and_clamped() {
        let ladder = LadderConfig::builtin();
        let cost = cultivate_cost(&ladder);
        let mut patch = ForagePatch::new(
            UVec2::new(1, 1),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        // First accrual claims ownership for the acting faction.
        patch.accrue_to(FactionId(0), 15.0, shipped::plant_tended(), &ladder);
        assert_eq!(patch.owner, Some(FactionId(0)));
        assert!((patch.ladder_position() - 15.0).abs() < 1e-6);
        // A different faction cannot accrue on an already-owned patch.
        patch.accrue_to(FactionId(1), 25.0, shipped::plant_tended(), &ladder);
        assert_eq!(patch.owner, Some(FactionId(0)));
        assert!((patch.ladder_position() - 15.0).abs() < 1e-6);
        // Owner accrues; the position clamps at the RUNG'S OWN TOP and latches cultivated.
        patch.accrue_to(FactionId(0), 45.0, shipped::plant_tended(), &ladder);
        assert!(patch.is_cultivated());
        assert_eq!(patch.ladder_position(), cost);
        // **THE CAP IS THE RUNG, NOT THE PATCH.** A crew that out-produces what is left of the
        // tended rung banks nothing past it — a Cultivate's work may never implicitly finish the
        // Field above it, or the player would be doing Sow's work with Cultivate's tool
        // (`docs/plan_standing_upkeep.md` §2.8, rule 1).
        patch.accrue_to(FactionId(0), cost, shipped::plant_tended(), &ladder);
        assert_eq!(patch.ladder_position(), cost);
        assert!(patch.is_cultivated());
        assert!(!patch.is_field());
    }

    /// **An unstarted patch is not a finished one.** A wild stand sits at position zero, holding its
    /// branch's wild rung and raising the tended one at no credit.
    #[test]
    fn a_wild_patch_is_not_cultivated_even_though_its_position_reads_zero() {
        let patch = ForagePatch::new(
            UVec2::new(7, 7),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        assert_eq!(patch.ladder_position(), RUNG_UNSTARTED);
        assert_eq!(patch.standing().held, shipped::plant_wild());
        assert_eq!(patch.standing().raising, Some(shipped::plant_tended()));
        assert!(!patch.is_cultivated());
        assert!(!patch.is_field());
        assert!(!patch.is_managed());
    }

    /// **A FIELD AT 40% PAYS A WHOLE TENDED PATCH PLUS 40% OF THE FIELD'S EXTRA**
    /// (`docs/plan_standing_upkeep.md` §2.8) — the delta form, asserted against the **payout seam
    /// itself** at three standings rather than against a re-derivation of its arithmetic.
    ///
    /// That rule is `flora.md`'s own (*"assert a published quote against the payoff functions, never
    /// against a re-derivation of their arithmetic"*), and it is why the two endpoints are read back
    /// out of `patch_provisions_per_biomass` at completed rungs instead of being composed from
    /// `tended_conversion_gain` and `field_conversion_gain` by hand: a retune moves all three
    /// readings together and the test goes on describing the model.
    #[test]
    fn a_field_part_way_up_pays_the_tended_patch_in_full_plus_its_share_of_the_step() {
        /// How far up the Field's own span the patch under test stands.
        const PART_WAY_UP: f32 = 0.4;
        /// The tile's crop — a `field`-ceiling staple, so both rungs are legal on it.
        const CROP: &str = "wild_emmer";

        let forage = test_forage_config();
        let flora = FloraConfig::builtin();
        let ladder = LadderConfig::builtin();
        let cap = forage.capacity_for(TEST_BIOME);
        let composition = flora.composition(TEST_BIOME).to_vec();

        let rate_of = |patch: &ForagePatch| -> f32 {
            patch_provisions_per_biomass(patch, &composition, &flora, &forage)
        };
        let committed = |position: f32| -> ForagePatch {
            let mut patch = ForagePatch::new(
                UVec2::new(0, 0),
                cap,
                shipped::root_standing(shipped::plant()),
            );
            patch.species = Some(CROP.to_string());
            patch.set_ladder_position(position, &ladder);
            patch
        };

        let (tended_base, tended_width) = plant_rung_span(shipped::plant_tended(), &ladder);
        let (field_base, field_width) = plant_rung_span(shipped::plant_farm(), &ladder);
        let tended = rate_of(&committed(tended_base + tended_width));
        let field = rate_of(&committed(field_base + field_width));
        assert!(
            field > tended,
            "fixture: the ladder must climb, or there is no step to take a share of"
        );

        let part_way = rate_of(&committed(field_base + field_width * PART_WAY_UP));
        let expected = tended + PART_WAY_UP * (field - tended);
        assert!(
            (part_way - expected).abs() < 1e-4,
            "a Field {PART_WAY_UP} raised pays {expected}, not {part_way}"
        );
        // **The pair that makes it a slope rather than a step**: strictly between, at both ends.
        assert!(
            part_way > tended && part_way < field,
            "…and it is strictly between the two rungs: {tended} < {part_way} < {field}"
        );
    }

    /// **ONE WORK UNIT BANKED ALREADY PAYS MORE THAN WILD** — the discontinuity §4.10 exists to
    /// remove, stated at the smallest step there is: a build used to pay *nothing* for its whole
    /// span and then everything at once on the turn it completed.
    ///
    /// **The PAIR is what carries this, and so is the precondition.** *"More than wild"* alone
    /// passes for a rate that stepped straight to the tended value on the first work unit, and both
    /// halves pass vacuously if the two reference rates happen to coincide — so the fixture asserts
    /// that they differ before comparing anything against them.
    #[test]
    fn a_single_work_unit_pays_above_wild_and_below_tended() {
        /// One worker-turn on a fifty-unit rung — the smallest step the model has.
        const ONE_WORK_UNIT: f32 = 1.0;
        const CROP: &str = "wild_emmer";

        let forage = test_forage_config();
        let flora = FloraConfig::builtin();
        let ladder = LadderConfig::builtin();
        let cap = forage.capacity_for(TEST_BIOME);
        let composition = flora.composition(TEST_BIOME).to_vec();

        let rate_of = |patch: &ForagePatch| -> f32 {
            patch_provisions_per_biomass(patch, &composition, &flora, &forage)
        };
        let committed = |position: f32| -> ForagePatch {
            let mut patch = ForagePatch::new(
                UVec2::new(2, 2),
                cap,
                shipped::root_standing(shipped::plant()),
            );
            patch.species = Some(CROP.to_string());
            patch.set_ladder_position(position, &ladder);
            patch
        };

        // **The wild reference is an UNCOMMITTED patch** — a wild stand is the whole mixed basket,
        // and committing is what the rung buys.
        let wild = rate_of(&ForagePatch::new(
            UVec2::new(2, 2),
            cap,
            shipped::root_standing(shipped::plant()),
        ));
        let (_, tended_width) = plant_rung_span(shipped::plant_tended(), &ladder);
        let tended = rate_of(&committed(tended_width));
        assert!(
            tended > wild,
            "PRECONDITION: the two reference rates must differ, or both halves below pass by \
             collapsing onto one number ({wild} against {tended})"
        );

        let barely = rate_of(&committed(ONE_WORK_UNIT));
        assert!(
            barely > wild,
            "one work unit already pays above wild — the payoff starts on turn one ({barely} \
             against {wild})"
        );
        assert!(
            barely < tended,
            "…and well below tended, or the rate STEPPED instead of sliding ({barely} against \
             {tended})"
        );
    }

    /// **THE COST MOVES WITH THE BENEFIT** (`docs/plan_standing_upkeep.md` §2.8) — the upkeep demand
    /// interpolates on exactly the standing the payout does, so a Field half-raised owes a whole
    /// tended patch plus half of what a Field adds.
    ///
    /// Per tender-load that is `2.0 + 0.5 × (4.0 − 2.0) = 3.0`, and the **delta** form is what is
    /// asserted: a flat fraction of the Field's own rate would answer `2.0`, which is the reading
    /// §2.8's callout exists to rule out.
    ///
    /// # AND THE SCALE MEASURE APPLIES **ONCE**, ACROSS THE INTERPOLATION
    ///
    /// It is deliberately run on a **scaled** tile rather than the reference one, so `loads ≠ 1`
    /// and every wrong place to apply the factor gives a different number: once per endpoint would
    /// square it, once on the delta alone would leave the tended term unscaled. The measure rides
    /// inside each endpoint's own `upkeep_demand` and both endpoints carry the same load, so the
    /// interpolation is linear in it and the answer is `loads × (tended + f × (field − tended))`.
    #[test]
    fn a_half_raised_field_owes_the_tended_rate_in_full_plus_half_the_step() {
        const HALF_WAY_UP: f32 = 0.5;
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let (field_base, field_width) = plant_rung_span(shipped::plant_farm(), &ladder);
        let tended = ladder
            .rung(shipped::plant_tended())
            .upkeep_demand(ONE_TENDER_LOAD);
        let field = ladder
            .rung(shipped::plant_farm())
            .upkeep_demand(ONE_TENDER_LOAD);
        assert!(
            field > tended,
            "fixture: the demands must climb, or the delta is zero and the form is untestable"
        );

        // A tile deliberately NOT the reference one, so the measure is visible in the answer.
        let tile_capacity = forage.capacity_for(SCALED_TILE_BIOME);
        let loads = patch_tender_loads(tile_capacity, &forage);
        assert!(
            (loads - ONE_TENDER_LOAD).abs() > 1e-3,
            "fixture: the tile must NOT read one load, or applying the factor twice would be \
             invisible ({loads})"
        );

        let mut patch = ForagePatch::new(
            UVec2::new(4, 4),
            tile_capacity,
            shipped::root_standing(shipped::plant()),
        );
        patch.set_ladder_position(field_base + field_width * HALF_WAY_UP, &ladder);
        let owed = patch_upkeep_demand(&patch, &ladder, tile_capacity, &forage);
        let expected = loads * (tended + HALF_WAY_UP * (field - tended));
        assert!(
            (owed - expected).abs() < 1e-4,
            "a half-raised Field on {loads} tender-loads owes {expected}, not {owed}"
        );
        assert!(
            (owed - loads * loads * (tended + HALF_WAY_UP * (field - tended))).abs() > 1e-3,
            "…and the measure is applied ONCE, not once per endpoint — {owed} against the squared \
             reading {}",
            loads * loads * (tended + HALF_WAY_UP * (field - tended))
        );
        assert!(
            owed > loads * field * HALF_WAY_UP,
            "…and NOT a flat fraction of the Field's own rate, which is the reading §2.8 rules out \
             ({owed} against {})",
            loads * field * HALF_WAY_UP
        );
    }

    /// **A tile that is NOT the reference tile** — `RiverDelta`'s `K` of 210 against the reference
    /// 195, so a patch on it reads `210 / 195` tender-loads and any figure quoted per load shows the
    /// scaling instead of hiding behind a factor of one.
    const SCALED_TILE_BIOME: TerrainType = TerrainType::RiverDelta;

    /// **A THIN TILE** — `PrairieSteppe`'s `K` of 70, well under the reference 195, so a patch on it
    /// owes materially LESS than the rung's declared rate. The other end of the same claim.
    const THIN_TILE_BIOME: TerrainType = TerrainType::PrairieSteppe;

    // ---------------------------------------------------------------------------------------------
    // THE FLOOR SQUEEZE, PLANT SIDE — the same growth-share backstop, mirrored (section 4.14)
    // ---------------------------------------------------------------------------------------------

    /// A stand seated below its own floor and **grown one turn**, so its realized growth is a
    /// measurement rather than a guess — the fixture the tests below share.
    fn patch_below_its_floor() -> (ForagePatch, ForageLaborConfig) {
        const WELL_BELOW_CAPACITY: f32 = 0.4;
        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let mut patch = ForagePatch::new(
            UVec2::new(1, 1),
            cap,
            shipped::root_standing(shipped::plant()),
        );
        patch.biomass = cap * WELL_BELOW_CAPACITY;
        regrow_patch(&mut patch, &forage);
        (patch, forage)
    }

    /// **⛔ `floor = 1.0` TAKES NOTHING AND REFUSES THE BUILD, on the plant web too.** The escapement
    /// room reading `0` **by construction** is what makes *"leave the whole stand standing"* mean
    /// that, and a floor-blind share would have made it harvest every turn. `growth × (1 − floor)`
    /// preserves it with no special case.
    ///
    /// Run on a stand **below `K` and growing**, the only fixture that can tell a `× 0` from a
    /// `× anything`.
    #[test]
    fn a_full_floor_takes_nothing_from_a_patch_and_refuses_its_build() {
        const LEAVE_IT_ALL_STANDING: f32 = 1.0;
        let (patch, _forage) = patch_below_its_floor();
        assert!(
            patch.growth_this_turn() > 0.0,
            "fixture: the stand must be growing, or the whole point of the backstop is untested"
        );
        assert!(
            patch.biomass < patch.carrying_capacity,
            "fixture: which means it is below its own capacity"
        );
        assert_eq!(
            patch_take_room(&patch, LEAVE_IT_ALL_STANDING),
            0.0,
            "a floor that leaves the whole stand standing takes nothing — which is what it MEANS"
        );
    }

    /// **THE BACKSTOP PAYS WHERE THE ROOM CANNOT** — a stand pushed below its floor by the `K` its
    /// Sow raised still hands over the share of the turn's growth its floor left takeable.
    #[test]
    fn a_patch_below_its_climbing_floor_still_hands_over_the_growth_share() {
        const HALF_THE_STAND: f32 = 0.5;
        let (patch, _forage) = patch_below_its_floor();
        let room =
            forage_escapement_ceiling(HALF_THE_STAND, patch.biomass, patch.carrying_capacity);
        assert_eq!(
            room, 0.0,
            "fixture: the stand must be BELOW its floor, or the escapement room is what pays and \
             the backstop is untested ({room})"
        );
        let growth = patch.growth_this_turn();
        assert!(growth > 0.0, "fixture: and it must be growing");
        let take = patch_take_room(&patch, HALF_THE_STAND);
        assert!(
            (take - growth * HALF_THE_STAND).abs() < 1e-3,
            "it hands over the share of the growth the floor left takeable: {take} against {}",
            growth * HALF_THE_STAND
        );
    }

    /// **⛔ THE PLANT BUILD'S GATE WIDENED AND THE PLANT LESSON'S DID NOT** — the animal web's split,
    /// mirrored, and pinned the same way: this fails if the two are merged in **either** direction.
    #[test]
    fn the_plant_build_gate_widened_and_the_lessons_gate_did_not() {
        const HALF_THE_STAND: f32 = 0.5;
        let (patch, _forage) = patch_below_its_floor();
        assert!(
            patch.growth_this_turn() > 0.0,
            "fixture: the stand must be growing, or the two seams agree for a boring reason"
        );
        let lesson_seam =
            forage_escapement_ceiling(HALF_THE_STAND, patch.biomass, patch.carrying_capacity);
        let build_seam = patch_take_room(&patch, HALF_THE_STAND);
        assert_eq!(
            lesson_seam, 0.0,
            "the LESSON's gate stays the pure escapement room, and it is empty here"
        );
        assert!(
            build_seam > 0.0,
            "while the BUILD's gate reads what the take will pay ({build_seam})"
        );
    }

    /// **⛔ AND THE PUBLISHED ROW PAYS IT TOO** — the backstop the take applies has to reach the wire,
    /// or the two seams the previous test proves are one function still describe different turns.
    ///
    /// `SourceYieldForecast::ceiling_at` read the bare escapement room while `forage_take` read
    /// [`patch_take_room`], so on exactly this fixture — a stand below a floor its own Sow raised —
    /// the sim handed the crew `growth × (1 − floor)` while the row it published beside it read
    /// `actual 0`, `range 0` and **no useful crew**: a Field feeding a band, reported as a Field
    /// paying nothing.
    ///
    /// **Asserted against the take itself**, run through the shipped `forage_take` on the stand the
    /// row is about — one Logistics regrowth on ([`next_turns_stand`]), which is the turn a
    /// pre-commit row prices. A comparison against a re-derived formula would pass with both sides
    /// wrong in the same way.
    #[test]
    fn a_patch_below_its_climbing_floor_publishes_the_take_it_will_hand_over() {
        const HALF_THE_STAND: f32 = 0.5;
        /// Enough hands that the *stand*, not the crew's arms, is what bounds the take — the
        /// backstop is a property of the ground and a labor-bound fixture would never reach it.
        const GATHERERS: u32 = 20;
        /// A full season, so nothing about the weather is in the comparison.
        const FULL_SEASON: f32 = 1.0;
        /// A band at neutral productivity — the row ships at this multiplier by contract.
        const NEUTRAL_OUTPUT: f32 = 1.0;
        /// Horizons for the row's two projections. Any positive value works; the assertion is on
        /// `actual`, and these only have to be live.
        const SHORT_HORIZON: u32 = 4;
        /// The band the shipped `combat_config` reports at. The plant web has no stochastic stage,
        /// so it can only be a point — threaded because the seed takes it.
        const RANGE_SIGMAS: f32 = 1.0;

        /// **Deep enough under the floor to stay under it after regrowing.** The row prices the
        /// stand one turn on, so a fixture seated just below the floor climbs over it and the
        /// escapement room — not the backstop — is what answers.
        const WELL_UNDER_THE_FLOOR: f32 = 0.3;

        let forage = test_forage_config();
        let cap = forage.capacity_for(TEST_BIOME);
        let mut patch = ForagePatch::new(REF_TILE, cap, shipped::root_standing(shipped::plant()));
        patch.biomass = cap * WELL_UNDER_THE_FLOOR;
        patch.biomass_before_regrowth = patch.biomass;
        let patch = patch;
        let flora = crate::flora_config::FloraConfig::builtin();
        let composition = flora.realized_composition(TEST_BIOME, patch.tile, REF_SEED);

        // **THE PRECONDITION** — the room really is empty on the turn the row is about, so what the
        // row publishes can only have come from the growth share.
        let stand = next_turns_stand(&patch, &forage);
        let room =
            forage_escapement_ceiling(HALF_THE_STAND, stand.biomass, stand.carrying_capacity);
        assert_eq!(
            room, 0.0,
            "fixture: the stand must still be BELOW its floor after regrowing, or the escapement \
             room is what pays and the backstop is untested ({room})"
        );

        let published = forage_source_yield_preview(
            &patch,
            &composition,
            &forage,
            &flora,
            forage.per_worker_biomass_capacity,
            FULL_SEASON,
            NEUTRAL_OUTPUT,
            GATHERERS,
            crate::fauna::NO_HANDS,
            HALF_THE_STAND,
            &TakeSelection::EVERYTHING,
            SHORT_HORIZON,
            SHORT_HORIZON,
            RANGE_SIGMAS,
        );

        let handed_over = {
            let mut taking = stand.clone();
            forage_take(
                &mut taking,
                &composition,
                GATHERERS as f32,
                HALF_THE_STAND,
                &TakeSelection::EVERYTHING,
                &forage,
                &flora,
                NEUTRAL_OUTPUT,
                forage.per_worker_biomass_capacity,
                FULL_SEASON,
            )
            .to_f32()
        };

        assert!(
            handed_over > 0.0,
            "fixture: the take must hand over the growth share, or there is no disagreement to \
             catch"
        );
        assert!(
            (published.actual - handed_over).abs() < 1e-4,
            "the row publishes what the gatherers are handed: {} against {handed_over}",
            published.actual
        );
    }

    /// **A PATCH HELD AT ITS FLOOR PUBLISHES THE GATHER IT PAYS — the in-turn `realized` does not
    /// regrow the turn twice.**
    ///
    /// The resolved row projects from the patch as the gather finds it, which Logistics has already
    /// regrown. Stepping that state `regrow → take` credited this turn's growth a second time over
    /// the horizon, so a patch settled on its floor — paying exactly its regrowth, every turn —
    /// published `(H + 1) / H` of it: `0.94` against `0.92` at the shipped 40-turn window. Started
    /// at [`crate::fauna::ProjectionStart::AfterRegrowth`], the first projected turn **is** this
    /// turn's gather and the steady state is reproduced to the float.
    #[test]
    fn a_patch_held_at_its_floor_projects_the_gather_it_pays() {
        const HALF_THE_STAND: f32 = 0.5;
        /// Far more gatherers than the regrowth can feed, so the stand is held ON its floor.
        const GATHERERS: u32 = 20;
        const FULL_SEASON: f32 = 1.0;
        const NEUTRAL_OUTPUT: f32 = 1.0;
        /// The shipped `yield_average_horizon_turns`.
        const HORIZON: u32 = 40;
        /// Turns run before the reading — enough for the crew to draw a full stand to its floor.
        const SETTLE_TURNS: u32 = 20;
        /// Float slack on two sums of the same deterministic step.
        const STEADY_EPSILON: f32 = 1e-4;

        let forage = test_forage_config();
        let flora = crate::flora_config::FloraConfig::builtin();
        let mut patch = ForagePatch::new(
            REF_TILE,
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );
        let composition = flora.realized_composition(TEST_BIOME, patch.tile, REF_SEED);
        let gather = |patch: &mut ForagePatch| {
            forage_take(
                patch,
                &composition,
                GATHERERS as f32,
                HALF_THE_STAND,
                &TakeSelection::EVERYTHING,
                &forage,
                &flora,
                NEUTRAL_OUTPUT,
                forage.per_worker_biomass_capacity,
                FULL_SEASON,
            )
            .to_f32()
        };
        let project = |patch: &ForagePatch, start| {
            project_realized_forage(
                patch,
                &composition,
                &forage,
                &flora,
                forage.per_worker_biomass_capacity,
                FULL_SEASON,
                NEUTRAL_OUTPUT,
                GATHERERS as f32,
                HALF_THE_STAND,
                &TakeSelection::EVERYTHING,
                HORIZON,
                start,
            )
        };
        // The turn's own order: Logistics regrows, then Population gathers.
        for _ in 0..SETTLE_TURNS {
            regrow_patch(&mut patch, &forage);
            gather(&mut patch);
        }
        regrow_patch(&mut patch, &forage);
        let in_turn = project(&patch, crate::fauna::ProjectionStart::AfterRegrowth);
        let regrown_twice = project(&patch, crate::fauna::ProjectionStart::BeforeRegrowth);
        let paid = gather(&mut patch);

        assert!(
            paid > 0.0,
            "liveness: the settled stand still pays its regrowth ({paid})"
        );
        assert!(
            (in_turn - paid).abs() < STEADY_EPSILON,
            "a stand held at its floor must publish the gather it pays: realized {in_turn}, paid \
             {paid}"
        );
        assert!(
            regrown_twice > paid + STEADY_EPSILON,
            "the discriminator: projecting the in-turn stand as if its regrowth were still to come \
             must over-read it ({regrown_twice} against {paid}), or this test cannot see the defect"
        );
    }

    // **RETIRED BEFORE IT SHIPPED: `a_sow_begun_on_the_floor_completes_at_every_crew_size`** — the
    // plant twin of the animal web's floor regression, which **could not be made to fail**.
    //
    // At the shipped numbers the plant stand simply out-grows its own climbing floor: `r` is 0.25
    // against the aurochs' 0.09, `field_regrowth_gain` lifts `r` in step with `field_capacity_gain`,
    // and Logistics regrows before Population gathers — so a `Sow` begun exactly on the floor
    // completes at every crew size with zero starved turns **whether or not the backstop is there**.
    // Removing the backstop left it green, which makes it a test that cannot distinguish the defect
    // from the fix, and this arc has shipped five of those.
    //
    // What still pins the plant backstop is the pair below, both of which fail when it is removed:
    // `a_patch_below_its_climbing_floor_still_hands_over_the_growth_share` and
    // `the_plant_build_gate_widened_and_the_lessons_gate_did_not`. The plant web carries the backstop
    // for the **rule** — it is global by construction — not because a measurement demanded it.

    /// **THE BILL IS THE SIZE OF THE LAND** — two patches at the *same* ladder position on tiles of
    /// different `K` owe in exactly the ratio of those `K`s, because both plant rungs quote their rate
    /// per tender-load (`patch_tender_loads`). This is the whole of what `scaled_by: source_load`
    /// buys the plant web: a rich alluvial patch costs more to hold than a thin steppe one.
    #[test]
    fn a_rich_patch_costs_more_to_hold_than_a_thin_one() {
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let (base, width) = plant_rung_span(shipped::plant_tended(), &ladder);
        let held = base + width;

        let rich_capacity = forage.capacity_for(SCALED_TILE_BIOME);
        let thin_capacity = forage.capacity_for(THIN_TILE_BIOME);
        let mut rich = ForagePatch::new(
            UVec2::new(1, 1),
            rich_capacity,
            shipped::root_standing(shipped::plant()),
        );
        let mut thin = ForagePatch::new(
            UVec2::new(2, 2),
            thin_capacity,
            shipped::root_standing(shipped::plant()),
        );
        rich.set_ladder_position(held, &ladder);
        thin.set_ladder_position(held, &ladder);

        // **THE PRECONDITION: the two really are at the same position.** Without it the pair can pass
        // by both sides collapsing — two zeroes are in every ratio there is.
        assert_eq!(
            rich.ladder_position(),
            thin.ladder_position(),
            "PRECONDITION: the two patches must stand on the SAME rung, or this compares positions \
             and not ground"
        );
        assert!(
            rich_capacity > thin_capacity && thin_capacity > NO_FORAGE_CAPACITY,
            "PRECONDITION: the two tiles must differ in `K`, or the ratio below is 1 whatever the \
             mechanism ({rich_capacity} against {thin_capacity})"
        );

        let rich_bill = patch_upkeep_demand(&rich, &ladder, rich_capacity, &forage);
        let thin_bill = patch_upkeep_demand(&thin, &ladder, thin_capacity, &forage);
        assert!(
            thin_bill > NO_UPKEEP_DEMAND,
            "PRECONDITION: the thin patch must owe something, or the ratio is a division by zero"
        );
        assert!(
            (rich_bill / thin_bill - rich_capacity / thin_capacity).abs() < 1e-4,
            "the demand ratio IS the capacity ratio: {rich_bill}/{thin_bill} against \
             {rich_capacity}/{thin_capacity}"
        );
    }

    /// **⛔ THE TRAP: CLIMBING TO A FIELD MUST NOT COMPOUND THE CAPACITY GAIN.**
    ///
    /// [`patch_carrying_capacity`] multiplies the tile's `K` by `field_capacity_gain`, interpolated
    /// on the very ladder position the upkeep demand interpolates on. If the measure read the
    /// **patch's** capacity rather than the **tile's**, a finished Field would be billed
    /// `4.0 × gain × tile_K / capacity_per_tender` — the 2.53 gain stacked on top of the rate's own
    /// `2.0 → 4.0`, landing near ten times a tended patch's bill, a cost nobody chose.
    ///
    /// The tile's `K` is the size of the place; the gain is the rung's **payout**.
    #[test]
    fn climbing_to_field_does_not_compound_the_capacity_gain() {
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let (field_base, field_width) = plant_rung_span(shipped::plant_farm(), &ladder);

        // Deliberately NOT the reference tile, so `tile_K / capacity_per_tender ≠ 1` and the two
        // readings below are different numbers.
        let tile_capacity = forage.capacity_for(SCALED_TILE_BIOME);
        let mut patch = ForagePatch::new(
            UVec2::new(5, 5),
            tile_capacity,
            shipped::root_standing(shipped::plant()),
        );
        patch.set_ladder_position(field_base + field_width, &ladder);
        // The one write that sets a patch's capacity (`advance_forage_regrowth`), replayed here.
        patch.carrying_capacity = patch_carrying_capacity(tile_capacity, &patch, &forage);

        // **THE PRECONDITION: the gain really did apply.** Without it this test passes on any turn
        // the Field's capacity boost silently stops working, which is the failure it exists to catch.
        assert!(
            (patch.carrying_capacity - tile_capacity * forage.cultivation.field_capacity_gain)
                .abs()
                < 1e-3,
            "PRECONDITION: a standing Field holds `field_capacity_gain ×` the tile's own K — \
             {} against {tile_capacity} × {}",
            patch.carrying_capacity,
            forage.cultivation.field_capacity_gain
        );
        assert!(
            forage.cultivation.field_capacity_gain > NO_GROWTH_GAIN,
            "PRECONDITION: the gain must be a real multiplier, or there is nothing to compound"
        );

        let field_rate = ladder
            .rung(shipped::plant_farm())
            .upkeep_demand(ONE_TENDER_LOAD);
        let expected = field_rate * tile_capacity / forage.cultivation.capacity_per_tender;
        let owed = patch_upkeep_demand(&patch, &ladder, tile_capacity, &forage);
        assert!(
            (owed - expected).abs() < 1e-4,
            "a Field owes the rung's rate per tender-load of the TILE's K: {owed} against {expected}"
        );
        assert!(
            (owed - expected * forage.cultivation.field_capacity_gain).abs() > 1e-3,
            "…and emphatically NOT that times the capacity gain, which is the reading that lands a \
             Field near ten times a tended patch: {owed} against {}",
            expected * forage.cultivation.field_capacity_gain
        );
    }

    /// **THE PACING PIN: the reference tile owes exactly what it owed before the measure existed.**
    /// `cultivation.capacity_per_tender` ships at `AlluvialPlain`'s own `K`, so a patch there presents
    /// exactly [`ONE_TENDER_LOAD`] and the conversion from a flat rate to a per-load one is provably
    /// neutral: `2.0` tended and `4.0` on a Field, the rates the ladder already declared.
    #[test]
    fn the_reference_tile_owes_exactly_what_it_owed() {
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let reference = forage.capacity_for(TEST_BIOME);
        assert!(
            (patch_tender_loads(reference, &forage) - ONE_TENDER_LOAD).abs() < 1e-6,
            "PRECONDITION: `capacity_per_tender` ({}) is the reference tile's own K ({reference})",
            forage.cultivation.capacity_per_tender
        );

        for (key, expected) in [
            (shipped::plant_tended(), TENDED_RATE_BEFORE_THE_MEASURE),
            (shipped::plant_farm(), FIELD_RATE_BEFORE_THE_MEASURE),
        ] {
            let (base, width) = plant_rung_span(key, &ladder);
            let mut patch = ForagePatch::new(
                UVec2::new(0, 0),
                reference,
                shipped::root_standing(shipped::plant()),
            );
            patch.set_ladder_position(base + width, &ladder);
            let owed = patch_upkeep_demand(&patch, &ladder, reference, &forage);
            assert!(
                (owed - expected).abs() < 1e-5,
                "{key:?} on the reference tile owes {expected} — the number it owed while the rate \
                 was flat — got {owed}"
            );
        }
    }

    /// **The two plant rungs' shipped rates, restated at the point the conversion promised to hold
    /// them.** Named rather than read back off the ladder deliberately: reading the ladder would make
    /// [`the_reference_tile_owes_exactly_what_it_owed`] a tautology, and what it pins is that these
    /// two *numbers* survived the move from a flat rate to a per-tender-load one.
    const TENDED_RATE_BEFORE_THE_MEASURE: f32 = 0.7;
    const FIELD_RATE_BEFORE_THE_MEASURE: f32 = 0.85;

    /// **⛔ THE RUNG-ORDERING BUG IS UNREPRESENTABLE.** Ray built a Field on a tended patch and got
    /// *Field above 0% while Cultivation read 99%*; with two independent meters that state could be
    /// written down and had to be policed. Here the Field's range **begins** where the tended rung's
    /// ends, so there is no position at which [`ForagePatch::is_field`] holds and
    /// [`ForagePatch::is_cultivated`] does not.
    ///
    /// Swept across the whole branch rather than spot-checked, and past its top, because the bug was
    /// a *boundary* fault and a two-point test is exactly what missed it.
    #[test]
    fn no_position_makes_a_field_that_is_not_also_cultivated() {
        let ladder = LadderConfig::builtin();
        let top = cultivate_cost(&ladder) + field_cost(&ladder);
        const SWEEP_STEPS: u32 = 500;
        const PAST_THE_TOP: f32 = 1.25;
        let mut saw_field = false;
        let mut saw_bare = false;
        for step in 0..=SWEEP_STEPS {
            let position = top * PAST_THE_TOP * (step as f32 / SWEEP_STEPS as f32);
            let mut patch = ForagePatch::new(
                UVec2::new(0, 0),
                120.0,
                shipped::root_standing(shipped::plant()),
            );
            patch.set_ladder_position(position, &ladder);
            assert!(
                !patch.is_field() || patch.is_cultivated(),
                "a Field at position {position} read as not cultivated"
            );
            saw_field |= patch.is_field();
            saw_bare |= !patch.is_cultivated();
        }
        // The liveness half: a sweep that never reached a Field, or never left the wild rung, would
        // satisfy the implication vacuously.
        assert!(saw_field, "the sweep never reached a Field");
        assert!(saw_bare, "the sweep never saw untended ground");
    }

    /// **DECAY EATS FROM THE TOP, and the tended rung underneath does not move until the Field is
    /// gone** (`docs/plan_standing_upkeep.md` §2.8, rule 3). *"If Sow is above 0%, cultivation can
    /// never decrease"* is arithmetic here rather than an invariant somebody enforces.
    #[test]
    fn decay_from_mid_field_never_touches_the_tended_rung_until_the_field_is_spent() {
        let ladder = LadderConfig::builtin();
        let tended = cultivate_cost(&ladder);
        let field = field_cost(&ladder);
        const HALF_A_FIELD: f32 = 0.5;
        const BLEED_STEPS: u32 = 40;
        let mut patch = ForagePatch::new(
            UVec2::new(5, 5),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        patch.set_ladder_position(tended + field * HALF_A_FIELD, &ladder);
        assert!(patch.is_cultivated() && !patch.is_field());

        let bleed = (field * HALF_A_FIELD) / BLEED_STEPS as f32;
        for step in 1..=BLEED_STEPS {
            patch.decay_ladder(bleed, &ladder);
            assert!(
                crate::forage::patch_rung_work_done(&patch, shipped::plant_tended(), &ladder)
                    >= tended
                    || patch.ladder_position() < tended,
                "the tended meter moved at step {step} while Field progress remained"
            );
            if patch.ladder_position() > tended {
                assert!(
                    patch.is_cultivated(),
                    "the tended rung was lost at step {step} with the Field still standing"
                );
            }
        }
        // Only once the Field is spent does the ground below it start to go.
        assert!((patch.ladder_position() - tended).abs() < 1e-3);
        assert!(patch.is_cultivated());
        patch.decay_ladder(bleed, &ladder);
        assert!(!patch.is_cultivated(), "and then the tended rung does go");
    }

    #[test]
    fn cultivation_decay_clears_owner_at_zero_and_takes_cultivated_feral() {
        let ladder = LadderConfig::builtin();
        let cost = cultivate_cost(&ladder);
        let mut patch = ForagePatch::new(
            UVec2::new(2, 2),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        patch.accrue_to(FactionId(0), 2.5, shipped::plant_tended(), &ladder);
        patch.decay_ladder(1.0, &ladder);
        assert!((patch.ladder_position() - 1.5).abs() < 1e-6);
        assert_eq!(patch.owner, Some(FactionId(0)), "owner held above zero");
        // Decaying to zero clears ownership so another faction can later tend it.
        patch.decay_ladder(cost, &ladder);
        assert_eq!(patch.ladder_position(), RUNG_UNSTARTED);
        assert_eq!(patch.owner, None);
        // A completed rung is lost the moment the position drops below its top — there is no
        // retention bar left, which is safe because the payout fades continuously rather than
        // cliffing (see `RungMeterDecay`'s gravestone).
        patch.accrue_to(FactionId(1), cost, shipped::plant_tended(), &ladder);
        assert!(patch.is_cultivated());
        patch.decay_ladder(cost * 0.5, &ladder);
        assert!(
            !patch.is_cultivated(),
            "an untended tended patch reverts to wild"
        );
        assert!((patch.ladder_position() - cost * 0.5).abs() < 1e-4);
    }

    /// **The commitment is recorded once and released only by going fully feral** (Flora Roster S1).
    /// Re-deciding which crop a patch is every turn would erase the decision the rung exists to
    /// make; keeping it after the position lapses would leave a wild stand wearing one plant's name.
    #[test]
    fn a_species_commitment_is_one_way_and_lapses_only_when_the_patch_goes_fully_feral() {
        let ladder = LadderConfig::builtin();
        let mut patch = ForagePatch::new(
            UVec2::new(3, 4),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        patch.commit_species("wild_emmer");
        assert_eq!(patch.species.as_deref(), Some("wild_emmer"));
        // One-way while the ground is committed: a later assignment cannot re-crop it for free.
        patch.commit_species("wild_tubers");
        assert_eq!(patch.species.as_deref(), Some("wild_emmer"));

        // A patch with anything left on the ladder keeps its crop...
        patch.complete_field(FactionId(0), &ladder);
        patch.decay_ladder(field_cost(&ladder), &ladder);
        assert_eq!(
            patch.species.as_deref(),
            Some("wild_emmer"),
            "a lapsed Field over a standing tended patch is still that crop"
        );
        // ...and lapses only when the position reaches zero.
        patch.decay_ladder(cultivate_cost(&ladder), &ladder);
        assert_eq!(patch.ladder_position(), RUNG_UNSTARTED);
        assert_eq!(
            patch.species, None,
            "a fully feral patch is the wild basket again"
        );
        assert_eq!(patch.owner, None);
    }

    /// **THE PLANT ROT RATES ARE THE PACING-NEUTRAL INVERSION OF THE RETIRED
    /// `decay_fraction_per_turn`, ASSERTED AS ARITHMETIC** (`docs/plan_standing_upkeep.md` §2.4).
    ///
    /// Both plant rungs used to bleed `0.01 × their own work_cost` on every turn nobody worked the
    /// patch, and for one slice that product was also their **demand**, because shortfall *was* the
    /// decay. The two questions have separate dials now — `work_per_turn` is what holding costs,
    /// `meter_decay.per_turn` is how fast it rots — and this pins the half that must not have moved:
    /// a **wholly unmaintained** improvement still loses precisely what it always lost, so the
    /// demands could be retuned to whole numbers with the decay axis provably untouched.
    ///
    /// Stated against the retired fraction rather than against the two literals, so a future retune
    /// of either `work_cost` reads as a deliberate change of the bleed rather than as a silent one.
    ///
    /// The **spread** between the two rungs is deliberately *not* asserted: 0.75 > 0.5 is an artefact
    /// of inverting `0.01` against a bigger job, not a claim that a Field rots faster.
    #[test]
    fn the_plant_rot_rates_are_exactly_what_the_retired_decay_fraction_bled() {
        /// The fraction of its own `work_cost` each plant rung bled per un-worked turn, before
        /// shortfall became the decay. Restated here because the dial it named is gone: this test is
        /// the only remaining record of the number the rot rates were derived from.
        const RETIRED_DECAY_FRACTION_PER_TURN: f32 = 0.01;
        /// The turn a wholly unmaintained rung is on once every grace on the ladder is spent —
        /// larger than any shipped `grace_turns`, so the decay is certainly biting.
        const WELL_PAST_ANY_GRACE: u16 = 32;
        let ladder = LadderConfig::builtin();
        for key in [shipped::plant_tended(), shipped::plant_farm()] {
            let rung = ladder.rung(key);
            let cost = rung
                .build_cost(RUNG_COST_UNSCALED)
                .expect("both plant rungs build");
            // **The whole demand is what a patch with no keepers goes short by**, which is the step
            // that turns a staffing into a rot rate.
            let demand = rung.upkeep_demand(ONE_TENDER_LOAD);
            let fraction = crate::intensification::upkeep_shortfall_fraction(
                demand,
                crate::intensification::NO_UPKEEP_DEMAND,
            );
            assert_eq!(
                fraction,
                crate::intensification::WHOLLY_UNSUPPLIED,
                "{key:?}: nobody keeping it means the whole demand is unmet"
            );
            let bled = rung.upkeep_decay(fraction, WELL_PAST_ANY_GRACE);
            assert!(
                (bled - cost * RETIRED_DECAY_FRACTION_PER_TURN).abs() < 1e-6,
                "{key:?}: a wholly unmaintained improvement must bleed what it always bled — \
                 {bled} against {RETIRED_DECAY_FRACTION_PER_TURN} × cost {cost}"
            );
            // **And it is PROPORTIONAL**: half the demand met is half the rot, which is what makes
            // the demand retunable without touching the rot at all.
            let half_bled = rung.upkeep_decay(
                crate::intensification::upkeep_shortfall_fraction(demand, demand / 2.0),
                WELL_PAST_ANY_GRACE,
            );
            assert!(
                (half_bled - bled / 2.0).abs() < 1e-6,
                "{key:?}: half the hands means half the rot — {half_bled} against {bled}"
            );
        }
    }

    /// **THE KEEPING POOL HOLDS EVERY METER CARRYING WORK, AT ANY FULLNESS**
    /// (`docs/plan_standing_upkeep.md` §4.6a). One rung, one demand, **one** supplier — the
    /// fullness test that used to move a meter between two of them is deleted.
    ///
    /// The half-built rows are what it exists for: a meter mid-`Cultivate` was billed to a build
    /// crew, so taking the builders off it left keepers standing idle in the role with no command
    /// that could aim them at the ground they were staffed to hold.
    #[test]
    fn the_keeping_pool_holds_every_meter_at_any_fullness() {
        const A_KEEPERS_TURN: f32 = 1.0;
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let cost = ladder
            .rung(shipped::plant_tended())
            .build_cost(RUNG_COST_UNSCALED)
            .expect("the tended rung builds");
        let demand = ladder
            .rung(shipped::plant_tended())
            .upkeep_demand(ONE_TENDER_LOAD);

        const HALF_WAY_UP: f32 = 0.5;
        let mut patch = ForagePatch::new(
            UVec2::new(1, 1),
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );

        // --- Half-built: billed to the pool, at the INTERPOLATED rate. -------------------------
        patch.set_ladder_position(cost * HALF_WAY_UP, &ladder);
        assert_eq!(
            patch_upkeep_workers_needed(&patch, &ladder, test_tile_capacity(), &forage),
            (demand * HALF_WAY_UP).ceil() as u32,
            "hands to meet the rate the position actually owes"
        );
        assert_eq!(
            patch_upkeep_supply(
                &patch,
                shipped::ladder(),
                Some(shipped::cultivate()),
                A_KEEPERS_TURN
            ),
            A_KEEPERS_TURN,
            "a meter being raised is held by the pool like any other"
        );
        assert_eq!(
            patch_upkeep_supply(&patch, shipped::ladder(), None, A_KEEPERS_TURN),
            A_KEEPERS_TURN,
            "AND A HALF-BUILT METER NOBODY IS BUILDING CAN BE HELD — the defect the fullness test \
             made unreachable: the builders leave, the keepers stay, the ground holds"
        );
        // **A crew starting a Sow answers for the FIELD from its first turn**, even before that
        // meter has any progress on it — the verb says which meter their hands are on, and reading
        // only the progress would credit the keeping to the rung underneath and then let the next
        // turn's pass bleed the Field they had just started.
        assert_eq!(
            patch_upkeep_supply(
                &patch,
                shipped::ladder(),
                Some(shipped::sow()),
                A_KEEPERS_TURN
            ),
            A_KEEPERS_TURN,
            "a verb in flight claims, so a Sow's first turn is not billed against a share of zero"
        );

        // --- Finished: the same supplier, and now the rung's whole rate. ------------------------
        // There is no retention bar to stamp any more (`docs/plan_standing_upkeep.md` §2.8) — a rung
        // is achieved exactly at the top of its span, which is where the position now sits.
        patch.set_ladder_position(cost, &ladder);
        assert_eq!(
            patch_upkeep_workers_needed(&patch, &ladder, test_tile_capacity(), &forage),
            ladder
                .rung(shipped::plant_tended())
                .upkeep_crew_needed(ONE_TENDER_LOAD),
            "a held rung asks for the hands that hold it"
        );
        assert_eq!(
            patch_upkeep_supply(&patch, shipped::ladder(), Some(shipped::cultivate()), A_KEEPERS_TURN),
            A_KEEPERS_TURN,
            "a finished rung is held by the pool, whatever verb is still hanging off the assignment"
        );

        // --- A rung ERODED BELOW ITS COST is still the pool's, and that is the other autopsy. ---
        // It used to flip back into *building*, so a one-percent repair became the build crew's
        // business at the very moment the keeping needed to cover it.
        const ALL_BUT_FINISHED: f32 = 0.99;
        patch.set_ladder_position(cost * ALL_BUT_FINISHED, &ladder);
        assert_eq!(
            patch_upkeep_supply(&patch, shipped::ladder(), None, A_KEEPERS_TURN),
            A_KEEPERS_TURN,
            "a dipped rung does not stop being the keeping pool's when it starts needing it"
        );
        assert!(
            !patch.is_cultivated(),
            "fixture: it is no longer TENDED — the bar is gone, so the rung ends where its span \
             does. What makes that safe is the payout, which is still 99% of a tended patch's"
        );
        assert!(
            (patch_upkeep_demand(&patch, &ladder, test_tile_capacity(), &forage)
                - demand * ALL_BUT_FINISHED)
                .abs()
                < 1e-3,
            "and it owes 99% of the rate, which is the other half of the same statement"
        );

        // --- A crew doing something else no longer withholds the keeping. -----------------------
        // The meter answered for is the newest (the half-sown Field); the pool holds it whether or
        // not the hands on the row are the ones filling it.
        let mut half_sown = ForagePatch::new(
            UVec2::new(3, 3),
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );
        let field_cost = ladder
            .rung(shipped::plant_farm())
            .build_cost(RUNG_COST_UNSCALED)
            .expect("the field rung builds");
        half_sown.set_ladder_position(cost + field_cost * HALF_WAY_UP, &ladder);
        assert_eq!(
            patch_upkeep_supply(
                &half_sown,
                shipped::ladder(),
                Some(shipped::cultivate()),
                A_KEEPERS_TURN
            ),
            A_KEEPERS_TURN,
            "the pool holds the Field, whatever the crew standing on the tile is doing"
        );

        // --- A wild patch: nothing built, nothing owed, nobody wanted. -------------------------
        let wild = ForagePatch::new(
            UVec2::new(2, 2),
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );
        assert_eq!(
            patch_upkeep_demand(&wild, &ladder, test_tile_capacity(), &forage),
            NO_UPKEEP_DEMAND
        );
        assert_eq!(
            patch_upkeep_supply(&wild, shipped::ladder(), None, A_KEEPERS_TURN),
            NO_UPKEEP_DEMAND,
            "ground with nothing on it cannot be billed, so nothing can be short"
        );
        assert_eq!(
            patch_upkeep_workers_needed(&wild, &ladder, test_tile_capacity(), &forage),
            NO_CREW_ON_THIS_ACTIVITY
        );
        assert!(
            demand > NO_UPKEEP_DEMAND,
            "fixture: the rung does cost something to hold"
        );
    }

    /// **PARTIAL SUPPLY IS CONTINUOUS ON A METER BEING RAISED TOO** — half the pool's share on an
    /// unfinished meter is half a shortfall, exactly as it is on a finished one. Deleting the
    /// fullness test moved *who* answers for a meter; it did not make the arm a step function.
    ///
    /// Asserted at the seam rather than through the system because a build's *accrual* scales with
    /// the band's **build crew**, so a system-level comparison would confound the two.
    #[test]
    fn a_half_staffed_keeping_is_half_short_on_the_meter_it_is_raising() {
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let rung = ladder.rung(shipped::plant_tended());
        let cost = rung
            .build_cost(RUNG_COST_UNSCALED)
            .expect("the tended rung builds");
        // **THE DEMAND IS THE INTERPOLATED ONE NOW** — a meter half-way up the tended rung owes half
        // the tended rung's rate (`docs/plan_standing_upkeep.md` §2.8), where it used to owe the
        // whole of it. The pool that pays it is unchanged (§4.6a); what moved is the amount, and it
        // moved to match the payout, which interpolates on the same standing.
        const HALF_WAY_UP: f32 = 0.5;
        let mut patch = ForagePatch::new(
            UVec2::new(1, 1),
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );
        patch.set_ladder_position(cost * HALF_WAY_UP, &ladder);
        let demand = patch_upkeep_demand(&patch, &ladder, test_tile_capacity(), &forage);
        assert!(
            (demand - rung.upkeep_demand(ONE_TENDER_LOAD) * HALF_WAY_UP).abs() < 1e-4,
            "a half-raised tended rung owes half the tended rung's rate"
        );

        let short_at = |keeping_share: f32| -> f32 {
            let supplied = patch_upkeep_supply(
                &patch,
                shipped::ladder(),
                Some(shipped::cultivate()),
                keeping_share,
            );
            crate::intensification::upkeep_shortfall(
                patch_upkeep_demand(&patch, &ladder, test_tile_capacity(), &forage),
                supplied,
            )
        };

        assert_eq!(
            short_at(NO_UPKEEP_DEMAND),
            demand,
            "no keepers, whole demand short"
        );
        assert!(
            (short_at(demand / 2.0) - demand / 2.0).abs() < 1e-6,
            "half the pool's share, half short"
        );
        assert_eq!(
            short_at(demand),
            NO_UPKEEP_DEMAND,
            "the whole share, nothing short"
        );
    }

    /// Rung 1a feral mechanic at the patch level: a patch whose keepers meet the demand never
    /// decays; one with nobody on it goes feral — reverting to wild on the first bleeding turn and
    /// fully lapsing to `0` (owner cleared) over ~`cost/demand` turns. Replicates the system's
    /// `decay(upkeep_shortfall(demand, supplied))`, which is the whole of the new pass.
    #[test]
    fn a_kept_patch_is_spared_and_an_unkept_one_goes_feral() {
        let forage = test_forage_config();
        let ladder = LadderConfig::builtin();
        let tended_rung = ladder.rung(shipped::plant_tended());
        let demand = tended_rung.upkeep_demand(ONE_TENDER_LOAD);
        let cost = tended_rung
            .build_cost(RUNG_COST_UNSCALED)
            .expect("the tended rung builds");
        assert!(demand > 0.0, "the tended rung costs something to hold");

        // Kept every turn → the shortfall is zero, so nothing bleeds however long you wait.
        let mut kept = ForagePatch::new(
            UVec2::new(1, 1),
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );
        kept.accrue_to(FactionId(0), cost, shipped::plant_tended(), &ladder);
        for _ in 0..200 {
            kept.decay_ladder(
                crate::intensification::upkeep_shortfall(demand, demand),
                &ladder,
            );
        }
        assert!(kept.is_cultivated(), "a kept patch never decays");
        assert_eq!(kept.owner, Some(FactionId(0)));

        // Nobody keeping it → the whole demand is unmet, and that is the bleed.
        let unkept_bleed = crate::intensification::upkeep_shortfall(demand, NO_UPKEEP_DEMAND);
        let mut feral = ForagePatch::new(
            UVec2::new(2, 2),
            forage.capacity_for(TEST_BIOME),
            shipped::root_standing(shipped::plant()),
        );
        feral.accrue_to(FactionId(0), cost, shipped::plant_tended(), &ladder);
        feral.builder_band = Some(crate::components::BandId(7));
        feral.decay_ladder(unkept_bleed, &ladder);
        assert!(
            !feral.is_cultivated(),
            "one bleeding turn reverts a farm to wild"
        );
        // Over ~cost/demand further turns it fully decays and clears ownership.
        let turns_to_zero = (cost / unkept_bleed).ceil() as usize + 2;
        for _ in 0..turns_to_zero {
            feral.decay_ladder(unkept_bleed, &ladder);
        }
        assert_eq!(
            feral.ladder_position(),
            RUNG_UNSTARTED,
            "feral patch fully reverts"
        );
        assert_eq!(feral.owner, None, "ownership lapses once fully feral");
        assert_eq!(
            feral.builder_band, None,
            "and the builder band goes with the owner"
        );
    }

    /// **HALF THE HANDS IS HALF THE BLEED** — the property the retired binary flag could not express
    /// at all, and the reason the upkeep is a *rate* (`docs/plan_standing_upkeep.md` §2.4). A crew of
    /// one on a rung wanting two used to count as fully worked, so under-crewing cost exactly nothing
    /// until it reached zero.
    #[test]
    fn a_half_staffed_keeping_bleeds_at_half_rate() {
        let ladder = LadderConfig::builtin();
        let rung = ladder.rung(shipped::plant_tended());
        let demand = rung.upkeep_demand(ONE_TENDER_LOAD);
        let half = demand / 2.0;
        assert!(
            (crate::intensification::upkeep_shortfall(demand, half) - half).abs() < 1e-6,
            "half supplied is half short"
        );
        assert!(
            crate::intensification::upkeep_shortfall(demand, half)
                < crate::intensification::upkeep_shortfall(demand, NO_UPKEEP_DEMAND),
            "and strictly less than nobody at all — under-crewing has to cost something"
        );
        // Over-supplying is not a credit: the meter is not repaired by extra keepers.
        assert_eq!(
            crate::intensification::upkeep_shortfall(demand, demand * 2.0),
            NO_UPKEEP_DEMAND,
            "twice the hands is still zero short, never a negative bleed"
        );
    }

    #[test]
    fn cultivated_count_filters_by_owner() {
        let ladder = LadderConfig::builtin();
        let mut registry = ForageRegistry::default();
        let mut a = ForagePatch::new(
            UVec2::new(0, 0),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        a.complete_cultivation(FactionId(0), &ladder);
        let mut b = ForagePatch::new(
            UVec2::new(1, 0),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        b.complete_cultivation(FactionId(1), &ladder);
        let uncultivated = ForagePatch::new(
            UVec2::new(2, 0),
            120.0,
            shipped::root_standing(shipped::plant()),
        );
        registry.patches.insert(a.tile, a);
        registry.patches.insert(b.tile, b);
        registry.patches.insert(uncultivated.tile, uncultivated);
        assert_eq!(registry.cultivated_count(FactionId(0)), 1);
        assert_eq!(registry.cultivated_count(FactionId(1)), 1);
        assert_eq!(registry.cultivated_count(FactionId(2)), 0);
    }
}
