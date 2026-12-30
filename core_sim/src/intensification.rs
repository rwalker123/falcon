//! **The intensification ladder** — one grammar for both food webs
//! (`docs/plan_intensification_ladder.md`, authoritative spec: `core_sim/CLAUDE.md` → "The
//! Intensification Ladder").
//!
//! Plants and animals climb the *same* three-rung ladder — rung 1 you take what's there, rung 2 you
//! manage the wild source in place, rung 3 you control its reproduction — and every rung-transition
//! is the same **Cultivate-shaped verb**: pick it → the source pays a *reduced* yield while the crew
//! prepares rather than harvests → a **per-source build meter** climbs → it decays if you walk away →
//! at the job's declared cost the source steps up a rung.
//!
//! **AN IMPROVEMENT COSTS WORK, NOT TURNS** (`docs/plan_unit_costed_work.md`). A rung declares a fixed
//! [`RungBuild::work_cost`] in work units; a builder produces [`PER_WORKER_OUTPUT`] per turn bare and
//! more with a kit ([`build_work_per_worker_turn`]); **turns are the output**. That is what lets a
//! rung up the ladder be a *bigger job* than the one below it, and what makes a build finish sooner as
//! the faction improves. **A KIT NEVER CHANGES THE JOB'S SIZE**
//! (`docs/plan_standing_upkeep.md` §4.8) — a 50-work Cultivate costs 50 work with hoes, without hoes
//! and with any tool that ever ships.
//!
//! **THE PLAYER SPLITS THE BAND, and the sim splits nothing** (`docs/plan_standing_upkeep.md` §2.2).
//! A source carries a **take** crew and a **build** crew, each a number the player typed, and the
//! keeping is a band-level pool beside them; all three draw on one finite band, so the competition
//! between them is visible in the allocation rather than derived from a fraction. That is what
//! **dissolved the investment dip** — `yield_fraction_while_building` said *"this crew is preparing
//! ground, not gathering"*, which is true of a **shared** crew and of nothing else.
//!
//! **The build's own output is net of nothing.** The rung's standing [`RungUpkeep`] is owed every
//! turn, while building and while holding alike — but it is owed by the site's **own crew**, for
//! every meter carrying work at any fullness (`docs/plan_standing_upkeep.md` §4.6a), so a build
//! crew's whole output is progress and the pace is `work_cost / crew`. What can still eat a build is
//! the **rot**: what the keeping failed to cover, bleeding off the very meter the builders are
//! raising ([`RungDef::meter_rot`]).
//!
//! This module is the **data + the seam**, not a second copy of the rules:
//! - [`LadderConfig`] (`data/intensification_ladder.json`) holds one [`RungDef`] record per rung —
//!   the links (verb, unlock/earns knowledge, previous rung, husbandry ceiling) and the build dials.
//!   Adding a rung that recombines existing primitives is a one-record edit.
//! - [`RungDef::build_accrual`] / [`RungDef::build_cost`] are **the**
//!   build seam, and [`RungDef::upkeep_demand`] / [`RungDef::upkeep_decay`] the **standing-cost**
//!   one beside it. Both tracks call them instead of reaching for their own bespoke
//!   accrue/cost/decay levers, so the plant and animal ladders can never drift apart numerically.
//!   The per-source *state* stays where it lives (`ForagePatch::cultivation_progress`,
//!   `Herd::domestication_progress`, `Herd::corral_progress`, each beside a stored companion **cost**)
//!   — the engine supplies the amounts, the source owns its meter and the side-effects of completing
//!   it (ownership, `corralled_at`, …).
//! - [`knows`] is the one knowledge gate. It retires the inlined
//!   `ledger.get_progress(faction, ID) >= threshold` checks that used to sit in the labor arms and
//!   the command handlers.
//!
//! **The config describes what the sim does TODAY**, deliberately — a later slice changes behaviour
//! by *editing the JSON*, which is the whole point of extracting it. Slice 3a proved that: giving
//! animal `pastoral` its `tame` verb + `herding` gate + build dials was (on the config side) a
//! one-record edit. The engine simply **does not drive** a rung with no verb — which is all the
//! `wild` rungs are now.
//!
//! **Behavior primitives are parsed and validated, but nothing reads them yet** ([`RungBehavior`]).
//! They are the bounded coded set §5 calls for: a future rung that recombines them is pure config; a
//! rung needing a *new* primitive codes that one primitive once, after which it too is config.

use std::{
    borrow::Cow,
    collections::{BTreeMap, HashSet},
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

use bevy::prelude::Resource;
use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::belief::NO_BELIEF;
use crate::config_load::{load_config_from_env, ConfigLoadError};
use crate::equipment_config::KitJob;
pub use crate::ladder_ids::{BranchId, RungId, VerbId};
use crate::{
    flora_config::{sort_basket, FloraShare},
    forage::NO_SHARE,
    labor_config::NO_FORAGE_CAPACITY,
    orders::FactionId,
    resources::DiscoveryProgressLedger,
    scalar::scalar_from_f32,
    // The two settlement boundaries, borrowed rather than restated: a material draw of nothing is
    // exactly `settle_scarce_store`'s "this claim asks for nothing", and a leg share of one is
    // exactly its "the whole of a claim's demand". Two spellings of either would be twins free to
    // drift.
    systems::labor::{FULLY_SERVED, NOTHING_DEMANDED},
};

pub const BUILTIN_INTENSIFICATION_LADDER: &str = include_str!("data/intensification_ladder.json");

/// **WHAT ONE WORKER PRODUCES IN ONE TURN** — the unit every `work_cost` on the ladder is quoted in
/// (`docs/plan_unit_costed_work.md` §1.1): *one worker-turn at the food peak, with no gear*. So a
/// `work_cost` of `50` reads itself — "fifty worker-turns at the food peak" — and the config needs no
/// second dial to be interpreted.
///
/// **It is deliberately NOT a config lever.** A tunable worker output would give two authorities over
/// the same pacing, and the cost side is the one this arc exists to expose: a rung becomes a bigger
/// job by *declaring a bigger job*, never by making the crew worse at it.
pub const PER_WORKER_OUTPUT: f32 = 1.0;

/// **An untouched build meter** — zero work units banked. Named because the distinction *"has any
/// progress been banked here at all"* is a real question with real consequences (ownership is set on
/// the first accrual, and the plant web unwinds *newest rung first*, so
/// `forage::patch_unwinding_rung` asks it of both meters), so the threshold deserves one home rather
/// than a bare literal at each site that asks.
///
/// It is also the **unstamped** value of a meter's companion cost field: a source with cost
/// [`RUNG_UNSTARTED`] has never been worked at this rung, which is why every completion predicate
/// asks `cost > RUNG_UNSTARTED && progress >= cost` rather than `progress >= cost` alone (`0 >= 0`
/// would read every wild source as finished).
pub const RUNG_UNSTARTED: f32 = 0.0;

/// **The cost of a source a FIXTURE fabricated as already finished** — one worker-turn, the smallest
/// job that can be complete.
///
/// A test that wants a tamed herd or a tended patch runs the **real** accrual against this nominal
/// job (`Herd::tame_outright`, `ForagePatch::complete_cultivation`) rather than writing the meter, so
/// the husbandry ceiling and the owner-lock still hold — you cannot fabricate a domesticated `wild`
/// herd. The job's *size* cannot affect any predicate (they all read `progress >= cost`), and stating
/// it as one worker-turn keeps the fabricated state readable — *one hand, one turn* — instead of
/// pretending to a price the ladder never quoted.
pub const FABRICATED_BUILD_COST: f32 = PER_WORKER_OUTPUT;

/// **The grace of a rung there is nothing to neglect on** — a source standing on a rung with no
/// standing upkeep (either `wild` rung). Zero rather than "infinite" because it is never *used* as a
/// grace: both webs consult [`RungDef::upkeep_grace_turns`] only for a rung whose meter or flock is
/// actually at risk, and a value that silently forgave everything would be the more dangerous default
/// if that ever stopped being true.
///
/// **It is also what [`RungDef::neglect_grace_turns`] answers for every shipped rung**, since none
/// declares a `build.grace_turns` — the un-worked-build trigger both webs retired in favour of the
/// upkeep's shortfall. A live reader of the build grace is therefore reading a constant zero.
pub const NO_NEGLECT_GRACE: u32 = 0;

// **RETIRED: `source_crew_needed(standing_crew, take_workers)`** — `max(standing, take)`, the one
// blended head count a source published.
//
// It existed because one crew did every job on a source, so *"how many people does this want"* had
// to reconcile a herding count, a hauling count and a build's staffing floor into a single number,
// and reporting only one half made the UI contradict itself (`workersNeeded: 1` beside
// `wastedYield: 0.80` — *drop workers* and *add workers*, on the same row).
//
// **The player states each activity's crew now** (`docs/plan_standing_upkeep.md` §2.2), so the
// question is asked per activity and each answer is in its own unit: hands to meet the upkeep
// (`ceil(upkeep_demand / PER_WORKER_OUTPUT)`), hands to haul the offer (`fauna::hunt_take_workers` /
// `workers_needed_for_take`). A `max` across units was always the compromise a single allocation
// forced.

/// **How many more turns of neglect this source can absorb before the penalty bites** —
/// `(grace_turns + 1) - neglect_turns`, floored at zero, and THE one place that arithmetic lives so
/// the two webs (and the wire) cannot disagree about what a grace means.
///
/// The `+ 1` is what makes the published number readable without any client-side subtraction: the
/// penalty applies while `neglect_turns > grace_turns`, so at `neglect_turns == grace_turns` the very
/// next un-worked turn bites and this reads **`1`** ("one turn left"), while **`0`** means the penalty
/// is biting *now*. A source being worked reads `grace_turns + 1` — *"walk away and you have this
/// long"*, which is a true and useful reading rather than a state that has to be special-cased.
pub fn neglect_grace_remaining(neglect_turns: u16, grace_turns: u32) -> u32 {
    (grace_turns + 1).saturating_sub(u32::from(neglect_turns))
}

/// **A source nobody has neglected** — the reset value of `ForagePatch::neglect_turns` /
/// `Herd::neglect_turns`, written every turn the source's upkeep requirement is met (a crew worked
/// the patch; the herd's keepers can hold its animals).
pub const NEGLECT_NONE: u16 = 0;

/// **WHAT A DECAY CROSSED** — the two edges a falling position can cross on each rung of its branch,
/// newest rung first (the order the unwind runs in).
///
/// - **`slipped`** — the position left the rung's TOP: the rung is no longer achieved, and it pays
///   a fading share of itself. Announced at [`DECAY_SLIP_STATUS`] (the feed's lowest importance).
/// - **`lost`** — the position fell to (or below) the rung's BASE, the top of the rung beneath it:
///   every unit of work put into the rung is gone. Announced at [`DECAY_LOST_STATUS`] (Alert).
///
/// A rung crossing both edges in one decay is reported **lost only**: an investment gone subsumes it
/// slipping on the way. Each is an EDGE, so a position that stays below re-announces nothing, and a
/// rung that recovers to its top and slips again is announced again.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct RungDecayEdges {
    pub slipped: Vec<(RungId, (f32, f32))>,
    pub lost: Vec<(RungId, (f32, f32))>,
}

impl RungDecayEdges {
    pub fn is_empty(&self) -> bool {
        self.slipped.is_empty() && self.lost.is_empty()
    }
}

/// **RECORD A COMPLETED RUNG AS ACHIEVED** — `peak` rises to `held` where `held` is above it (see
/// `ForagePatch::peak_rung`).
pub fn raise_peak(ladder: &LadderConfig, peak: &mut Option<RungId>, held: RungId) {
    if peak.is_none_or(|peak| held != peak && ladder.at_or_above(held, peak)) {
        *peak = Some(held);
    }
}

/// **A LOSS IS ONLY A LOSS OF SOMETHING HAD** — drop from `edges.lost` every rung above `peak` (a
/// part-built meter rotting to empty: its work is gone, but the rung was never achieved, and the row
/// already reads *losing ground*), and lower `peak` beneath every loss kept, so the rung must be
/// achieved again before it can be lost again.
pub fn settle_achieved_losses(
    ladder: &LadderConfig,
    edges: &mut RungDecayEdges,
    peak: &mut Option<RungId>,
) {
    edges
        .lost
        .retain(|(rung, _)| peak.is_some_and(|peak| ladder.at_or_above(peak, *rung)));
    // Newest first, so the last write is the lowest rung lost.
    for (rung, _) in &edges.lost {
        *peak = ladder.below_id(*rung);
    }
}

/// **THE BAND A DECAY LINE LINKS TO, FOR ONE PEOPLE** — of `faction`'s bands with a row on the
/// site (`candidates`: `(faction, band, crew on the site)`), the one with the largest crew, ties to
/// the lowest `BandId`. `None` where no band of that people works the site.
pub fn site_band_for(
    candidates: &[(FactionId, crate::components::BandId, u32)],
    faction: FactionId,
) -> Option<crate::components::BandId> {
    candidates
        .iter()
        .filter(|(owner, _, _)| *owner == faction)
        .max_by(|(_, a_band, a_crew), (_, b_band, b_crew)| {
            a_crew.cmp(b_crew).then_with(|| b_band.0.cmp(&a_band.0))
        })
        .map(|(_, band, _)| *band)
}

/// **The `status=` token a slip announces with** — the event dock's lowest importance rung.
pub const DECAY_SLIP_STATUS: &str = "slipping";
/// **The `status=` token a loss announces with** — the dock's Alert (`status=feral`), the token a
/// lost plant rung has always carried, so every branch's loss reads on one rule.
pub const DECAY_LOST_STATUS: &str = "feral";
/// The percentage a meter is stated in on a slip line.
const PERCENT: f32 = 100.0;
/// The highest percentage a slipped rung can read — it is by definition short of full.
const SLIPPED_PERCENT_MAX: u32 = 99;

/// **THE EDGES A DECAY FROM `was` TO `now` CROSSED ON `branch`** — see [`RungDecayEdges`].
/// `span_of` is each rung's `(base, width)` on the source's own price list **as it stood before the
/// decay** (a plant patch's Field price lapses with its meter, so a span read after would move the
/// top the slip is measured against). A rung of no width (a branch's root) has nothing to lose.
pub fn rung_decay_edges(
    ladder: &LadderConfig,
    branch: BranchId,
    was: f32,
    now: f32,
    span_of: impl Fn(&RungDef) -> (f32, f32),
) -> RungDecayEdges {
    let mut edges = RungDecayEdges::default();
    if now >= was {
        return edges;
    }
    for rung in ladder.rungs_of(branch).into_iter().rev() {
        let (base, width) = span_of(rung);
        if width <= NO_RUNG_WIDTH {
            continue;
        }
        let top = base + width;
        if was > base && now <= base {
            edges.lost.push((rung.rung_id(), (base, width)));
        } else if was >= top && now < top {
            edges.slipped.push((rung.rung_id(), (base, width)));
        }
    }
    edges
}

/// **THE WHOLE PERCENT A SLIPPING RUNG HAS LEFT**, `(now - base) / width`, floored and capped one
/// short of full - a slip is by definition a rung that is not full. The one expression every decay
/// announcement spells its `progress=` with.
pub fn slip_percent(now: f32, base: f32, width: f32) -> u32 {
    (((now - base) / width) * PERCENT)
        .floor()
        .clamp(0.0, SLIPPED_PERCENT_MAX as f32) as u32
}

/// **ANNOUNCE A DECAY'S EDGES** to `faction`'s feed, on `kind`'s channel — one Info line per slip
/// (`Field at (44, 24) is slipping — 94%`) and one Alert line per loss (`Field at (44, 24) lost —
/// back to a tended patch`). Tokens: `status=` ([`DECAY_SLIP_STATUS`] / [`DECAY_LOST_STATUS`]),
/// `rung=` (the wire key), `x=` / `y=`, and on a slip `progress=` (whole percent of the rung's own
/// meter). Every value is one word; the prose lives in the label.
#[allow(clippy::too_many_arguments)] // one feed line's whole context: whom, which band, which channel, where, and what
pub fn announce_rung_decay(
    event_log: &mut crate::resources::CommandEventLog,
    tick: u64,
    faction: FactionId,
    band: Option<crate::components::BandId>,
    ladder: &LadderConfig,
    tile: bevy::math::UVec2,
    now: f32,
    edges: &RungDecayEdges,
) {
    let (x, y) = (tile.x, tile.y);
    // **`band=` links the line to the Work row** that works or keeps the site
    // ([`site_band_for`]); absent where no band of the people told has a row on it.
    let band_token = band.map_or(String::new(), |band| format!(" band={}", band.0));
    for (rung, _) in &edges.lost {
        let record = ladder.rung(*rung);
        let back_to = &ladder
            .rung(ladder.below_id(*rung).unwrap_or(*rung))
            .label_fallback;
        event_log.push(crate::resources::CommandEventEntry::new(
            tick,
            record
                .feed_channel_kind()
                .expect("validate requires a feed channel on every built rung"),
            faction,
            format!("{} at ({x}, {y}) lost — back to {back_to}", record.label),
            Some(format!(
                "status={DECAY_LOST_STATUS} reason=untended rung={} x={x} y={y}{band_token}",
                rung.wire_key()
            )),
        ));
    }
    for (rung, (base, width)) in &edges.slipped {
        let percent = slip_percent(now, *base, *width);
        let record = ladder.rung(*rung);
        event_log.push(crate::resources::CommandEventEntry::new(
            tick,
            record
                .feed_channel_kind()
                .expect("validate requires a feed channel on every built rung"),
            faction,
            format!("{} at ({x}, {y}) is slipping — {percent}%", record.label),
            Some(format!(
                "status={DECAY_SLIP_STATUS} rung={} x={x} y={y} progress={percent}{band_token}",
                rung.wire_key()
            )),
        ));
    }
}

/// **DID THE HELD RUNG JUST RISE?** — `now` is a higher rung than `was` on the same branch: a build
/// completed. Every branch's one position mutator asks this and, on `true`, resets the source's
/// neglect counter to [`NEGLECT_NONE`], so **a just-finished rung starts with its full grace**
/// rather than inheriting the shortfall turns its build ran up (the maintainer's decision: a Field
/// completed by a crew short of its bill was revoked the very next turn, its one grace turn spent
/// while it was still being sown). A fall, or no move, answers `false`.
pub fn rung_rose(ladder: &LadderConfig, was: RungId, now: RungId) -> bool {
    now != was && ladder.at_or_above(now, was)
}

/// **HOW FAST A CREW WORKING A SOURCE AT `floor` LEARNS AND BUILDS** — `floor / MSY_BIOMASS_FRACTION`,
/// normalised so the **food peak is ×1.0** (`docs/plan_harvest_floor.md` §3).
///
/// One rate replaced three gates that were each wrong differently. Restraint is no longer a
/// *predicate* — "does this teach?" — but a *rate*: a crew that leaves more standing learns and builds
/// faster, in proportion. The normalisation is what makes that free of a balance reset: `0.5` is the
/// floor a fresh assignment gets and the one a player is most likely to hold, so today's 25-turn
/// Cultivate is still 25 turns there.
///
/// # THE SHAPE IS A SEAM, and that is why it is a function
///
/// Linear is what the plan specifies and the standing answer to its §10 Q1. The alternative — a
/// **knee**, so knowledge reads as a *commitment* rather than a dividend: little below the food peak,
/// steep above — is a change to **this function and nothing else**. Neither call site knows the shape.
///
/// # IT IS NOT A TIMESCALE — it scales ACCRUAL ONLY
///
/// [`RungDef::build_accrual`] and [`RungDef::upkeep_decay`] move the **same** meter in opposite
/// directions, so the reflex here is to scale both. **Do not.** Decay happens on turns *nobody
/// works the source* — there is no assignment in that state, so there is no floor. Multiplying
/// decay by `learn_multiplier` would be scaling by a number that does not exist where the decay is
/// applied, and the caller would have to invent one (whose? the last crew's? the default?). The
/// floor scales what a working crew earns; neglect is not a rate the crew set.
///
/// # BOTH ENDS ARE NON-DEGENERATE, and the top end is deliberate
///
/// - `floor = 0` strips the source and returns `0`: **stripping teaches nothing.**
/// - `floor = 1.0` leaves the whole source standing, so nothing is above the floor and the caller's
///   `eligible` (`systems::labor::crew_is_working_the_source`) is false: **watching teaches
///   nothing.**
///
/// A floor just *under* `1.0` on a full source therefore learns at nearly **×2 while taking almost
/// nothing** — every calorie given up for maximum learning. That is the trade this dial exists to
/// offer, taken to its limit, and it **self-limits**: the source has to actually stand above the
/// floor for a take to exist at all, so the herd or patch must already be near capacity. It is not a
/// defect and must not be "fixed" into a clamp.
pub fn learn_multiplier(floor: f32) -> f32 {
    (floor / crate::fauna::MSY_BIOMASS_FRACTION).max(0.0)
}

/// **THE FLOOR AT WHICH PRACTICE IS WORTH EXACTLY ITS `learn_rate`** — [`learn_multiplier`]'s fixed
/// point, and what a source **whose escapement dial does not participate** passes.
///
/// The floor-scales-learning trade prices *what you left standing* against *what you learned*, so it
/// is only a trade where leaving stock standing buys something. On a deposit at
/// [`crate::extraction_config::NEVER_RENEWS`] it buys nothing —
/// [`crate::extraction::deposit_effective_floor`] drops the crew's half of the composed floor there,
/// because stock held back on a body that does not grow is simply never taken. So the dial on such a
/// row is stored, published and **inert**, and pacing its lesson off it would pay a crew a learning
/// bonus calibrated to a choice that changed nothing. [`crate::extraction::deposit_lesson_floor`] is
/// the one seam that decides which of the two a working's lesson is priced at.
///
/// ⛔ **AND IT IS NOT THE COMPOSED FLOOR EITHER.** The obvious alternative — price the lesson off
/// whatever the take actually stopped at — reads the **rung's** own unreachable remainder as though
/// the player had asked for it: `extraction:gathering` recovers `0.15`, so its rung floor is `0.85`
/// and every gathering crew would collect a permanent `×1.7` whatever it chose. That makes the dial
/// irrelevant to learning on the one rung that teaches `quarrying`. A rung's reach is not a
/// conservation choice, so it may not be paid for as one.
///
/// Named rather than passed as a bare `0.5`, because a literal there would read as a tuning value on
/// the deposit branches when it is the identity.
pub const PRACTICE_AT_THE_PLAIN_RATE: f32 = crate::fauna::MSY_BIOMASS_FRACTION;

/// **WHAT ONE WORKER BANKS ON A BUILD IN ONE TURN AT THE FOOD PEAK** — its bare output
/// ([`PER_WORKER_OUTPUT`]) **plus what its kit delivers**, and **the sum of terms** the model is
/// written as (`docs/plan_unit_costed_work.md` §5, as amended by `docs/plan_standing_upkeep.md`
/// §4.8).
///
/// # A KIT RAISES THE WORKER, IT NEVER SHRINKS THE JOB
///
/// `gear_per_worker` is [`crate::equipment_config::EquipmentConfig::build_work_per_worker`] resolved
/// through the pool's coverage — *extra work delivered, per worker, per turn*. A job's
/// [`RungBuild::work_cost`] is the same pile bare-handed and fully equipped; gear only changes how
/// fast that pile is worked off. **Bare hands still deliver [`PER_WORKER_OUTPUT`]**, which is what
/// keeps a kitless pool building at all.
///
/// **It is a function rather than [`PER_WORKER_OUTPUT`] read directly, because it is PUBLISHED**
/// (`ForagePatchState.buildWorkPerWorkerTurn` / `HerdTelemetryState.buildWorkPerWorkerTurn`). The
/// compose sheet evaluates the turn estimate against a crew the player is *proposing*, so it needs
/// this rate rather than the sim's answer for the committed crew.
///
/// Floored at [`NO_BUILD_GEAR`] so a config that somehow named a negative contribution cannot make a
/// worker worse than bare-handed — `EquipmentConfig::validate` rejects one, and this is the
/// arithmetic's own guard.
pub fn build_work_per_worker_turn(gear_per_worker: f32) -> f32 {
    PER_WORKER_OUTPUT + gear_per_worker.max(NO_BUILD_GEAR)
}

/// **WHAT A BUILD POOL SUPPLIES IN ONE TURN** — `workers × `[`build_work_per_worker_turn`], and THE
/// one expression a build's pace is divided by (`docs/plan_standing_upkeep.md` §4.8).
///
/// **The tool is WIELDED, and the coverage seam is what makes that true of a part-equipped pool**:
/// `gear_per_worker` comes from [`crate::equipment_config::KitCoverage::weighted_rate`], which arms a
/// **prefix** of the pool, so ten sets of hurdles among twenty keepers raise ten of them and the
/// other ten still bring their hands. Multiplying the *weighted* rate by the head count is therefore
/// the sum of what the pool actually carries, not an average that would let a kitless hand dilute a
/// geared one.
///
/// **`workers` IS THE BUILD'S OWN CREW**, never the band's crew on the source
/// (`docs/plan_standing_upkeep.md` §2.2) — the pool standing on the head of the band's queue.
pub fn pool_work_supply(workers: u32, gear_per_worker: f32) -> f32 {
    workers as f32 * build_work_per_worker_turn(gear_per_worker)
}

/// **WHAT THE POOL'S KITS ADD TO ITS OUTPUT THIS TURN** — `workers × gear_per_worker`, the gear-only
/// remainder of [`pool_work_supply`], published as `buildWorkFromGear` so a readout can say *"your
/// hoes: +9 work a turn"* beside a `workCost` that does not move under the crew's kit.
///
/// **It is a READOUT and nothing divides by it.** The pace is [`pool_work_supply`], of which this is
/// one addend; quoting it apart is what lets a surface separate *what these people can do* from
/// *what their tools are worth*.
///
// **RETIRED: `build_work_from_gear(per_worker, workers)`** — the same arithmetic under the reading
// *"what the crew's tools TAKE OFF the job"*, which was subtracted from a rung's `work_cost` through
// the retired `LadderConfig::effective_build_cost`.
//
// **A KIT RAISES WORKER PRODUCTIVITY; A JOB'S WORK REQUIREMENT NEVER CHANGES**
// (`docs/plan_standing_upkeep.md` §4.8). Two things decided it:
//
// 1. **A LUMP AGAINST THE TARGET, WHERE A TOOL IS A RATE.** `cost − workers × gear` granted the
//    kit's help **once**, against the pile, however long the job ran; a tool is used every turn it
//    is held, so productivity pays it **every turn**. The subtraction's bonus was
//    duration-independent, which is what made it a different quantity from the thing it modelled.
// 2. **SUBTRACTION CANNOT EXPRESS AN UPKEEP.** A standing cost is a *rate*, and a rate has nothing
//    to subtract from — so the shipped model needed a second mechanism for the other half of the
//    same question, while **one supply expression feeds both**: a build divides a pile by it, an
//    upkeep compares a demand against it.
//
// What the change gives up is scale-sensitivity: a productivity multiple saves the same *percentage*
// of turns on a garden and on a farm alike, where a lump off the cost was a larger share of a small
// job.
pub fn gear_work_supply(per_worker: f32, workers: u32) -> f32 {
    (workers as f32 * per_worker).max(NO_BUILD_GEAR)
}

/// **THE `0..1` FRACTION THE WIRE PUBLISHES** — `done / cost`, so the meter can store absolute work
/// units while `cultivationProgress` / `fieldProgress` / `corralProgress` / `domestication` keep the
/// type, meaning and range every shipped readout already renders. **The sim divides at capture**; the
/// client does no arithmetic (`docs/plan_unit_costed_work.md` §8).
///
/// **It divides by the SOURCE'S OWN stamped cost, not the ladder's live one** — a later retune moves
/// the *price* on the wire (`workCost`) without contradicting the rung the player has already paid
/// for. `RUNG_UNSTARTED` on a source nobody has started, where the ratio is `0/0`.
///
/// # ⛔ THE DENOMINATOR WAS NEVER WHAT MADE A FINISHED SOURCE READ `1.0`
///
/// This said the stamped cost *"is what makes a finished source read exactly `1.0` beside an
/// `is_cultivated()` that is already `true`"*. **It did not, and a completed Field shipped reading
/// `0.99999994`.** Matching the denominator to the source's own price is necessary and was never
/// sufficient: the *numerator* was a second reading of the same question — `position − base` against
/// a completion test of `position >= base + width` — and in `f32` the two disagree by a ULP.
///
/// What makes a finished source read `1.0` is [`rung_work_done`], which publishes `width` for a rung
/// the standing **holds** rather than subtracting toward it. This does the division and nothing
/// else.
pub fn build_fraction(done: f32, cost: f32) -> f32 {
    if cost <= RUNG_UNSTARTED {
        return RUNG_UNSTARTED;
    }
    (done / cost).clamp(0.0, 1.0)
}

/// **HOW MANY TURNS A JOB NEEDS AT A STATED CREW, FLOOR AND KIT** — `ceil((cost − done) /
/// work_this_turn)`, and THE one place that arithmetic lives so the wire's `buildTurnsRemaining`
/// cannot drift from the meter it describes.
///
/// Two callers, one expression. The **live** one passes the crew that just worked the source and its
/// meter (the build in flight); the **projection** ([`LadderConfig::projected_build_turns`]) passes
/// the same crew against the rung it would climb next, which is what lets the compose sheet quote a
/// job before the player commits to it.
///
/// `None` = **no estimate**, and it means exactly ONE thing, which the wire renders as
/// [`sim_schema::NO_BUILD_TURNS_ESTIMATE`]: the crew produced nothing this turn, so the build is
/// **stalled** — a stall has no finite answer, and quoting a huge one would read as a promise. (The
/// callers add the other no-answer cases before they ever reach here: no crew on the source, the
/// top of the ladder, a gate that refuses.)
///
/// **A cost the meter is already at or past is [`BUILD_FINISHES_IN_ONE_TURN`], not "no answer"** —
/// the work is already banked, so there is nothing left to wait for. It is an answer, and collapsing
/// it into *"no estimate"* would publish silence about a build that is finished.
///
/// **The bar it is measured against is the job's own cost**, always: gear is a term of
/// [`pool_work_supply`] and never of the pile (§4.8), so a pool reaches this by banking the work,
/// exactly as fifty bare hands do.
///
/// **The sim answers it because the client cannot**: the client holds neither the crew's output, nor
/// the floor multiplier, nor the kit's build rate — the same division of labour as `penFeedUpkeep`
/// and the yield forecast.
pub fn build_turns_remaining(cost: f32, done: f32, work_this_turn: f32) -> Option<u32> {
    if work_this_turn <= 0.0 {
        return None;
    }
    let remaining = cost - done;
    if remaining <= 0.0 {
        return Some(BUILD_FINISHES_IN_ONE_TURN);
    }
    Some((remaining / work_this_turn).ceil() as u32)
}

/// **WHAT A SOURCE'S BUILD COUNTDOWN SAYS — FIVE ANSWERS, NOT TWO.**
///
/// [`build_turns_remaining`] is the arithmetic and answers `Option<u32>`; this is what the *source*
/// stores and the wire publishes, because *"there is no answer"*, *"the meter is standing still"*
/// and *"the meter is going backwards"* are different facts and were being collapsed into one
/// sentinel — first all three into `-1`, then the last two into `-2`.
///
/// | this enum | wire | what it means |
/// |---|---|---|
/// | `Some(Turns(n))` | `n` | a real finish date |
/// | `Some(Holding)` | [`sim_schema::BUILD_METER_HOLDS`] | **the meter holds exactly where it is** |
/// | `Some(Rotting)` | [`sim_schema::BUILD_METER_ROTS`] | **the meter is going backwards** |
/// | `Some(Blocked)` | [`sim_schema::BUILD_QUEUE_BLOCKED`] | **the head of a staffed queue is refused by its own gate** |
/// | `None` | [`sim_schema::NO_BUILD_TURNS_ESTIMATE`] | there is genuinely no answer |
///
/// # WHY THE TWO NON-FINISHING STATES ARE NOT ONE
///
/// **THE ROT IS THE DENOMINATOR** (`docs/plan_standing_upkeep.md` §4.6a). A build crew supplies
/// nothing toward the maintenance rate — the site's own crew owes that for every meter carrying
/// work, at any fullness — so what eats a build is the **rot**: what the keeping failed to cover,
/// bleeding off the very meter the builders are raising ([`RungDef::meter_rot`]). Builders raising
/// a meter more slowly than it bleeds are losing work already bought.
///
/// That the two non-finishing states are **actionable and permanent** — standing facts about a
/// staffing the player has already committed — is what separates them from the no-answer state,
/// which is a transient absence of information; folded into one sentinel they rendered as *no line
/// at all* on the tile card and the herd drawer.
///
/// **And "never finishes" is itself two pieces of news**, costing the player differently: exactly at
/// the rot the meter **holds** and the turn is merely wasted; **below** it the decay pass takes back
/// more than the builders banked. *grows / holds / rots* is the vocabulary this enum reuses.
///
/// **While the grace still forgives the shortfall the rot is zero**, so a build publishes a real
/// count and then flips to losing on the last grace turn — one turn *before* the meter first moves,
/// because by then the bleed is already determined ([`RungDef::meter_rot`]). That is what the grace
/// means; it is not smoothed.
///
/// **The animal web cannot reach [`BuildTurns::Rotting`], and that is not an omission**: neither
/// animal rung declares a `meter_decay` (their penalty is the shed), so their rot is always
/// [`NO_UPKEEP_DECAY`] and an animal build with any crew on it publishes a real count.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BuildTurns {
    /// `ceil((cost − done) / (build_work − rot))` at the crew that is on it.
    Turns(u32),
    /// **A build banking exactly what its meter bleeds** — the ground stands still.
    ///
    /// **It is not only a failure state.** With **no builders and the keeping met** the balance is
    /// exactly zero, and that is a player **parking a half-built improvement**: the keeping pool
    /// holds it indefinitely, at no risk, until they come back to it — which is the case
    /// `docs/plan_standing_upkeep.md` §2.4 exists to make possible. A reader that renders this as a
    /// warning is telling the player something is wrong with a decision they made deliberately;
    /// [`BuildTurns::Rotting`] beside it is the one that is unambiguously bad.
    Holding,
    /// **A build banking LESS than its meter bleeds** — the ground is going backwards under it, so
    /// work already bought is being lost. Unambiguously bad, and the remedy is the keeping.
    Rotting,
    /// **THE QUEUE IS BLOCKED HERE** — the band's builders are staffed and standing on this entry,
    /// and the rung's own gate refuses it, so nothing banks and nothing behind it moves
    /// (`docs/plan_standing_upkeep.md` §4.6b).
    ///
    /// **It is not [`build_turns_estimate`]'s to return.** That function answers for one build's
    /// arithmetic and cannot see a queue; this variant is stamped by the band's chain pass, which is
    /// the only place that knows a refusing gate is sitting at the **head** of a staffed pool rather
    /// than merely waiting its turn.
    ///
    /// **The remedy is off the build line entirely.** The measured case is a half-tamed herd with an
    /// empty keeping: the flock stands on its floor, the unmet keeping
    /// suppresses its regrowth, and the `Tame`'s own escapement gate never reopens. What fixes it is
    /// `assign_labor <faction> <band> husbandry <n>`.
    Blocked,
}

/// **THE COUNTDOWN A SOURCE PUBLISHES** — [`build_turns_remaining`]'s arithmetic, with the two states
/// it cannot see folded in: whether this build has **promised** anything, and which side of the
/// **rot** its balance falls on.
///
/// `balance` is the **signed** twin of the accrual ([`RungDef::build_balance`] = `build_work −
/// rot`), not the raw accrual a meter is handed: a meter may only ever be *added* to, and the rot is
/// the decay pass's to take off the same meter, so the accrual alone maps *holding* and *rotting*
/// onto the same reading.
///
/// # THE BOUNDARY IS WORK BANKED, NOT HANDS ON THE JOB
///
/// | state | answer |
/// |---|---|
/// | no build in flight, or the rung's own gate refuses it (`!gate_holds`) | `None` |
/// | a build in flight, meter at **zero**, no builders | `None` — nobody has promised anything yet |
/// | otherwise | the sign of `balance` |
///
/// **A meter carrying work has promised something — the player paid for it.** The rule used to be
/// *"an unstaffed source reads `None`, because nobody has promised anything"*, which was written when
/// unstaffed meant *nobody has declared anything*. Since §4.6a a half-built meter with nobody on it is
/// exactly *the meter holds* (the keeping covers it) or *the meter is losing ground* (it does not) —
/// which is what the two sentinels mean, so hiding them there hid the states from the case that
/// reaches them **most often on the shipped ladder**: both plant rot rates are below one worker-turn,
/// so a *staffed* plant build always out-runs its own rot.
///
/// `builders` is the crew on the verb, or the crew a projection is being quoted at.
pub fn build_turns_estimate(
    cost: f32,
    done: f32,
    balance: f32,
    gate_holds: bool,
    builders: u32,
) -> Option<BuildTurns> {
    // Work already banked promises as much as a crew does — see the table above.
    let promised = gate_holds && (builders > NO_CREW_ON_THIS_ACTIVITY || done > RUNG_UNSTARTED);
    match build_turns_remaining(cost, done, balance) {
        Some(turns) => Some(BuildTurns::Turns(turns)),
        None if !promised => None,
        None if balance < BUILD_BALANCE_HOLDS => Some(BuildTurns::Rotting),
        None => Some(BuildTurns::Holding),
    }
}

/// **WHICH CONJUNCT OF A RUNG'S OWN GATE REFUSED** — the cause behind a [`BuildTurns::Blocked`]
/// head, so a stuck queue can say *why* instead of only *that* (`docs/plan_standing_upkeep.md`
/// §4.6b).
///
/// **It REPLACES the `gate_holds: bool` a quote used to carry rather than sitting beside it.** One
/// stored fact cannot disagree with itself, and a second producer of one verdict is the failure this
/// arc keeps repeating — [`Self::holds`] is the boolean the countdown arithmetic reads, and it is
/// derived from the same value the wire states.
///
/// **THE CLIENT MUST NOT RE-DERIVE THIS.** The sim decides `eligible`, so the sim says why: a
/// blocked build with no cause is the state a playtest sat on for turns, fixing the one thing a
/// surface happened to name while the real refusal went unmentioned.
///
/// **A conjunction reports its FIRST failing term**, in the order the arm writes them
/// ([`Self::first_refusal`]) — deterministic, and the reading order of the code it describes.
///
/// **Each variant is a CAUSE, not a sentence.** [`Self::key`] is a short lowercase token on the
/// free-form-string convention `species` / `ecologyPhase` / `sowSiteRefusal` already use; the client
/// owns the wording.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum BuildGate {
    /// Every conjunct held. The wire key is `""` — *"this entry is not blocked"* — which is what a
    /// finishing, holding or rotting build publishes too.
    #[default]
    Open,
    /// The faction does not know the rung's `unlock_knowledge` ([`RungDef::unlock_discovery_id`]).
    /// Every built rung on both webs carries this term.
    Knowledge,
    /// **Nothing stands above the crew's escapement floor**
    /// ([`crate::systems::labor`]'s `crew_is_working_the_source`). Carried by the two rung-2 arms —
    /// plant `Cultivate` and animal `Tame` — and never by rung 3, where bare ground stands below
    /// every floor by construction.
    ///
    /// **This is the animal web's escapement stall**, whose remedy is the herd's own crew rather
    /// than anything on the build line (`.claude/rules/core_sim/husbandry.md` → "THE REGROWTH
    /// SUPPRESSION CLOSES A LOOP").
    Escapement,
    /// **The herd's take room is empty BECAUSE PREDATORS ATE ITS GROWTH** — the same empty room that
    /// refuses as [`Self::Escapement`], told apart by `Herd::predator_eaten_this_turn > 0`
    /// (`fauna::advance_predation` stamps it between the regrowth stamp and the band's gate).
    /// `Escapement` blames the player's floor; with wolves in range the floor is not what emptied
    /// the room, and the remedy is not on the build line either. Animal `Tame` only — nothing preys
    /// on a patch. See [`crate::systems::labor`]'s `herd_room_gate`.
    PredatorsAteGrowth,
    /// **Nothing here climbs** — the patch carries no committed plant (`Cultivate`), or the tile's
    /// whole basket stops below the quoted rung (a projection's `resolve_committed_species`).
    NoCrop,
    /// The species' `husbandry_ceiling` stops below this rung — `Herd::can_domesticate` for a
    /// `Tame`, `Herd::can_pen` for a `Corral`. One key for both, because it is one fact about the
    /// animal and the player's response to it is the same: this beast climbs no further.
    SpeciesCeiling,
    /// **The rung below is not built** — a `Corral` on a herd that is not domesticated yet.
    RungBelow,
    /// Another faction holds the source.
    ///
    /// ⛔ **IT MEANS SOMEBODY ELSE HOLDS IT, AND NEVER *NOBODY DOES*** — see [`Self::NoKeeper`],
    /// which exists for exactly that distinction.
    OwnedByOther,
    /// **NOBODY HOLDS THIS SOURCE AT ALL** — the route branch's `routes::Road::keeper` is `None`, so
    /// there is no band whose job the tile is and no pool that will ever put work on it.
    ///
    /// ⛔ **IT IS NOT [`Self::OwnedByOther`], AND COLLAPSING THE TWO PUBLISHES A FALSE SENTENCE.**
    /// *"Another band owns this road"* said of a road **nobody** keeps sends the player looking for
    /// a rival that does not exist. The two states have different remedies and that is the whole
    /// reason this variant is here: an owned source is a negotiation or a dead end, an **unkept** one
    /// is a job going begging — re-issue `grade` / `pave` and the band adopts it, which is why the
    /// route branch ships no separate adoption verb.
    ///
    /// **A road loses its keeper without anybody deciding to drop it**: `Road::set_position` releases
    /// the keeper the moment decay or disuse takes the tile back below `traffic_ceiling`, so this is
    /// the ordinary end of a road nobody walked, not an edge case.
    NoKeeper,
    /// The ground does not admit the rung ([`RungSiteRequirement`]) — `Sow`'s fresh-water and
    /// gathering-site rule, and the same term in a projection's gate. The other three rung arms
    /// carry no site term: rungs 1–2 are already standing on ground a crew was allowed onto.
    Site,
    /// **The band's declared build does not name the rung its meter is on** — `Sow`'s
    /// `declared == Some(the `sow` verb)` term. Reachable where a patch's newest meter derives a
    /// rung the entry never declared, and the remedy is to re-queue the job the ground is actually
    /// half-way through.
    Undeclared,
    /// **The extension ring is not running** (`Herd::pen_extending`) —
    /// [`crate::components::BuildJob::ExtendPen`]'s whole gate, and the one entry kind with no rung
    /// meter of its own.
    RingIdle,
    /// **The source produced no quote this turn** — not a conjunct of any rung's `eligible` but a
    /// real and different state, minted by the band's chain pass. The labor loop never reached this
    /// source (the row lapsed, the patch or herd left its registry), so there is no gate to report
    /// on and the honest cause is that nobody worked it.
    Unworked,
    /// **THE STORE COULD NOT COVER A SINGLE UNIT OF WHAT THIS RUNG EATS**
    /// (`docs/plan_standing_upkeep.md` §2.7 / §4.9 item 12).
    ///
    /// ⛔ **IT IS NOT A CONJUNCT OF ANY RUNG'S `eligible`, AND MUST NEVER BECOME ONE.** There is no
    /// affordability gate on a build — §2.5 retired the five verbs' own, and a build the store cannot
    /// cover **queues and stalls** rather than being refused. So this is minted by the *countdown*
    /// ([`BuildQuote::blocking_gate`]) off a coverage of zero, and the rung's own gate beside it is
    /// still `Open`: the arm runs, banks `0 × accrual`, and wastes the crew's turn exactly as §2.5
    /// says an indivisible supplier does.
    ///
    /// **The remedy is off the build line entirely**, like [`Self::Escapement`]'s: it is the bench,
    /// or a trade. Naming the *good* is the whole point — *"raise this band's Builders role"* is
    /// wrong advice the moment the missing thing is stone.
    Materials,
    /// **THE BAND IS FEEDING ITSELF FIRST** - the staffing's food-first look-ahead
    /// (`labor_config.food_first_window_turns`) found a meal short within the window with the
    /// builders working, so every source row was dealt before any build and this one got no hands.
    /// Not a conjunct of any rung's `eligible`: it is minted by the staffing, and it clears the turn
    /// the larder no longer needs the hands.
    FeedingFirst,
}

impl BuildGate {
    /// **Does the rung's own gate hold?** The boolean [`build_turns_estimate`] takes, so the
    /// arithmetic and the published cause are one value read two ways.
    pub fn holds(self) -> bool {
        matches!(self, BuildGate::Open)
    }

    /// Stable wire key ([`SiteRefusal::as_str`]'s convention), `""` for [`BuildGate::Open`] — the
    /// wire's *"not blocked"*, and what every entry that is not a blocked head publishes.
    pub fn key(self) -> &'static str {
        match self {
            BuildGate::Open => BUILD_GATE_OPEN,
            BuildGate::Knowledge => "knowledge",
            BuildGate::Escapement => "escapement",
            BuildGate::PredatorsAteGrowth => "predators_ate_growth",
            BuildGate::NoCrop => "no_crop",
            BuildGate::SpeciesCeiling => "species_ceiling",
            BuildGate::RungBelow => "rung_below",
            BuildGate::OwnedByOther => "owned_by_other",
            BuildGate::NoKeeper => "no_keeper",
            BuildGate::Site => "site",
            BuildGate::Undeclared => "undeclared",
            BuildGate::RingIdle => "ring_idle",
            BuildGate::Unworked => "unworked",
            BuildGate::Materials => "materials",
            BuildGate::FeedingFirst => "feeding_first",
        }
    }

    /// **The first term that refused, in the order the arm states them** — an arm's `eligible`
    /// conjunction, written as its terms so the *cause* survives the `&&` that would otherwise
    /// collapse it to a bit.
    ///
    /// The terms are evaluated eagerly by the caller rather than short-circuited, which every arm's
    /// conjuncts already permit: each is a registry field read or a ledger lookup, none has a side
    /// effect, and stating them as a list is what keeps the published cause and the gate the sim
    /// acts on the same expression.
    pub fn first_refusal(terms: &[(bool, BuildGate)]) -> BuildGate {
        terms
            .iter()
            .find(|(holds, _)| !*holds)
            .map_or(BuildGate::Open, |(_, cause)| *cause)
    }
}

/// The wire key for **"this entry is not blocked"** — [`BuildGate::Open`]'s key, and the neutral a
/// source carries between turns. Named for [`SITE_ACCEPTED`]'s reason: `""` at a call site says
/// nothing about what it means.
pub const BUILD_GATE_OPEN: &str = "";

/// **THE FOUR NUMBERS A BUILD'S COUNTDOWN IS STRUCK FROM, at one crew** — the job's cost, what is
/// banked on it, the signed supply, and whether the rung's own gate holds at all.
///
/// It exists because the countdown stopped being a per-source question
/// (`docs/plan_standing_upkeep.md` §4.6b). A band's builders fund the **head** of its queue and
/// everything below it is dated by **chaining** — *the sum of everything above it plus its own span
/// at the full pool* — so the band's chain pass has to hold each entry's inputs and evaluate them in
/// **queue order**, which is not the order the labor loop visits sources in. Each arm records one of
/// these as it goes; nothing else moved.
///
/// **Every entry is quoted at the FULL POOL**, waiting ones included — that is what *all hands on the
/// head* means for everything below it, and it is why `balance` is the balance at `builders` rather
/// than at whatever this source is funded at this turn.
#[derive(Debug, Clone, PartialEq)]
pub struct BuildQuote {
    /// **The job, whole** — [`RungDef::build_cost`] at this source's own multiplier, and the bar the
    /// meter must reach whatever the pool is carrying. **A kit never moves it** (§4.8): gear is a
    /// term of `balance` below, so a better-equipped pool reaches the same number sooner.
    //
    // **RETIRED: the `bar` this replaced** — `cost − what the pool's gear took off it`, struck
    // through `LadderConfig::effective_build_cost`. See [`gear_work_supply`] for the two reasons
    // the subtraction went.
    pub cost: f32,
    /// The work already on this rung's meter.
    pub banked: f32,
    /// `build_supply(at the full pool) − meter_rot` ([`RungDef::build_balance`]).
    pub balance: f32,
    /// The rung's own composed gate — knowledge, site, species, ownership, escapement room —
    /// **and which conjunct refused** ([`BuildGate`]). Anything but [`BuildGate::Open`] is *"there
    /// is no answer"*, and at the head of a staffed queue it is [`BuildTurns::Blocked`] carrying
    /// this cause.
    pub gate: BuildGate,
    /// **THE LEGS THIS ENTRY STILL HAS TO LAY**, in climb order, first-incomplete first
    /// ([`BuildLeg`]). One entry for a job that climbs one rung; several for a `sow` ordered on
    /// untended ground, which lays the tended rung and then the Field.
    ///
    /// **Empty means the destination is already reached** — nothing left to climb.
    pub legs: Vec<BuildLeg>,
    /// **THE SHARE OF THIS TURN'S MATERIAL PILE THE BAND'S STORE COULD PAY FOR**
    /// (`docs/plan_standing_upkeep.md` §2.7) — the `s` that scales the accrual, carried here so the
    /// **countdown scales with it too**.
    ///
    /// ⛔ **A FORECAST AND A TAKE MUST NOT DISAGREE.** The accrual has always been scaled; leaving
    /// the countdown unscaled published *"≈20 turns"* for a build banking a quarter of its turn —
    /// and it defeated the readout this slice exists to add, since the `⌃` track promises *"it will
    /// stall at about a third"* and the queue then counted down as though it would not. So
    /// [`Self::balance`] is struck at `supply × this − rot`: **a half-covered build honestly reads
    /// about twice the turns**, with no new dial.
    ///
    /// **Zero publishes the existing blocked sentinel**, not a number — see
    /// [`Self::blocking_gate`]. [`FULLY_SERVED`] for every rung that declares no material (which is
    /// every one on the shipped ladder but `animal:pen`) and for every entry that is **not the
    /// head**: a waiting entry's store draw is not decided until it is funded, and a quote for one
    /// is a quote at the **full pool** by the same convention.
    ///
    /// **It is the coverage the settlement HANDED this entry**, never a fresh availability probe:
    /// the store is settled once per turn, and a second read is a second answer free to disagree.
    pub material_coverage: f32,
}

/// **ONE STEP OF A DECLARED BUILD'S CLIMB** — a rung the entry has still to raise, and what it owes on
/// it *from where the source stands now* (`docs/plan_standing_upkeep.md` §2.8).
///
/// # ⛔ THE WORK IS REMAINING, NOT THE RUNG'S SPAN
///
/// A patch already 30 units into a Cultivate owes **20** on that leg, not 50. That is the whole of
/// *"a previous improvement is a receipt, not a discount"*: the player is never asked to buy work
/// they have already paid for, and never given work they have not.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct BuildLeg {
    /// The rung this leg raises.
    pub rung: RungId,
    /// Work units still owed on it, from the source's current position.
    pub work_remaining: f32,
}

/// **A LEG AS THE WIRE CARRIES IT** — a [`BuildLeg`] with the **chained** countdown the publish pass
/// stamps on it.
///
/// The chain is within one build: a leg's turns are everything above it in the climb
/// plus its own span at the build's crew, so the last leg's number equals the build's
/// `buildTurnsRemaining`. It is separate from `BuildLeg` because the work is a fact about the
/// *source* while the date is a fact about the *crew*, and only the publish pass can see the latter.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct PublishedBuildLeg {
    pub leg: BuildLeg,
    /// `None` is the wire's *"no estimate"*, exactly as the entry's own countdown uses it.
    pub turns: Option<BuildTurns>,
    /// **Turns before this leg starts banking** — everything above it on the climb's running sum,
    /// the same sum [`Self::turns`] ends on. `None` where the leg cannot be dated.
    pub starts_after: Option<u32>,
    /// **Work this leg banks per turn once it starts** — the entry's `balance` at the full pool
    /// ([`BuildQuote::balance`]), the pace its countdown was struck at.
    pub work_per_turn: f32,
}

/// **THE RUNG IN FLIGHT, AS A PACE** — the first leg with work left, when the queue can date it:
/// the rung, the work it still owes, when it starts and how fast it banks. What the keeping
/// forecast projects the meter along ([`keeping_forecast`]), so it moves at exactly the pace
/// `buildTurnsRemaining` was struck at.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct BuildPace {
    pub rung: RungId,
    pub work: f32,
    pub starts_after: u32,
    pub work_per_turn: f32,
}

impl BuildPace {
    /// The in-flight leg of a dated leg list, or `None` where nothing is in flight or the leg the
    /// source is on cannot be dated (a stalled, rotting or blocked entry).
    pub fn in_flight(legs: &[PublishedBuildLeg]) -> Option<BuildPace> {
        let leg = legs
            .iter()
            .find(|published| published.leg.work_remaining > LEG_ALREADY_PAID)?;
        Some(BuildPace {
            rung: leg.leg.rung,
            work: leg.leg.work_remaining,
            starts_after: leg.starts_after?,
            work_per_turn: leg.work_per_turn,
        })
    }
}

/// **THE KEEPING LINE'S TWO FORECASTS, IN WHOLE WORKERS** (`docs/plan_site_crews.md`) — what the
/// site's keeping will take once the rung in flight is finished, and the first turn from now it
/// needs one more whole worker than it does now. Both are `ceil(demand ÷ PER_WORKER_OUTPUT)`, the
/// unit `upkeepWorkersNeeded` is quoted in, so the three read as one line.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KeepingForecast {
    /// Whole workers once the in-flight rung completes; equal to now where nothing is in flight.
    pub workers_at_completion: u32,
    /// Turns from now until the turn whose keeping bill first takes one more whole worker than now,
    /// or `None` where it does not within the build (nothing in flight, or no whole-worker step
    /// before completion). A bill is struck in Logistics off the position the previous turn's
    /// accrual left, so this is one more than the accruals it takes to reach the step.
    pub turns_to_next_worker: Option<u32>,
}

/// Whole workers a keeping bill of `demand` takes — [`PER_WORKER_OUTPUT`] per hand, the rate
/// `upkeepWorkersNeeded` is quoted at.
pub fn keeping_workers(demand: f32) -> u32 {
    if demand <= NO_UPKEEP_DEMAND {
        return 0;
    }
    (demand / PER_WORKER_OUTPUT).ceil() as u32
}

/// **PROJECT THE KEEPING ALONG THE BUILD'S OWN PACE** — `demand_now` is the site's current bill,
/// `position_now` its ladder position, and `demand_at(position)` the bill the same site would owe
/// standing at `position` (the caller's keeping basis on a clone). The meter is walked at
/// `pace.work_per_turn` from turn `pace.starts_after`, capped at the in-flight rung's top — the
/// countdown's own arithmetic, so the two forecasts agree with `buildTurnsRemaining`.
///
/// **The bill never falls as a rung is climbed**, so the first whole-worker step is found by
/// bisection over the turns to completion.
pub fn keeping_forecast(
    demand_now: f32,
    position_now: f32,
    pace: Option<BuildPace>,
    demand_at: impl Fn(f32) -> f32,
) -> KeepingForecast {
    let now = keeping_workers(demand_now);
    let Some(pace) = pace else {
        return KeepingForecast {
            workers_at_completion: now,
            turns_to_next_worker: None,
        };
    };
    let workers_at_completion = keeping_workers(demand_at(position_now + pace.work));
    if pace.work_per_turn <= BUILD_BALANCE_HOLDS || workers_at_completion <= now {
        return KeepingForecast {
            workers_at_completion,
            turns_to_next_worker: None,
        };
    }
    let banked_by = |turn: u32| {
        let working = turn.saturating_sub(pace.starts_after) as f32;
        (pace.work_per_turn * working).min(pace.work)
    };
    let finished = pace
        .starts_after
        .saturating_add((pace.work / pace.work_per_turn).ceil() as u32);
    // The fewest further turns of accrual after which the meter's bill takes more whole workers
    // than now — `0` is possible, because a turn's bill is struck in Logistics off the position the
    // PREVIOUS turn's accrual left, so the meter can already stand past a step the bill has not yet
    // been struck at.
    let (mut low, mut high) = (NO_FURTHER_ACCRUAL, finished);
    while low < high {
        let mid = low + (high - low) / 2;
        if keeping_workers(demand_at(position_now + banked_by(mid))) > now {
            high = mid;
        } else {
            low = mid + 1;
        }
    }
    // …and the bill that reads it is struck on the turn AFTER that accrual.
    KeepingForecast {
        workers_at_completion,
        turns_to_next_worker: Some(low + BILL_STRUCK_NEXT_TURN),
    }
}

/// No further turn of accrual — the meter as it stands.
const NO_FURTHER_ACCRUAL: u32 = 0;

/// A turn's keeping bill is struck off the position the turn before it left.
const BILL_STRUCK_NEXT_TURN: u32 = 1;

/// **A LEG WITH NOTHING LEFT TO PAY** — the `work_remaining` of a rung the source has already
/// covered. Named because a leg list is built by clamping every rung's span against the position,
/// and a zero-width leg is *"already yours"* rather than *"free"*.
pub const LEG_ALREADY_PAID: f32 = 0.0;

impl BuildQuote {
    /// This entry's **own span**, before any chaining — [`build_turns_estimate`] over the four.
    ///
    /// **It is quoted over the WHOLE climb**, `Σ legs`, not over the rung in flight: an entry names a
    /// destination, so *"how long until this is done"* is how long until the source arrives there. A
    /// `sow` on untended ground therefore quotes both legs from the first turn, which is the number
    /// the player is deciding against.
    pub fn turns(&self, builders: u32) -> Option<BuildTurns> {
        if self.material_coverage <= NOTHING_DEMANDED && self.gate.holds() {
            return Some(BuildTurns::Blocked);
        }
        // ⛔ **A BUILD THAT CANNOT DRAW A SINGLE UNIT OF WHAT IT EATS IS BLOCKED**, and it publishes
        // the sentinel a head refused by its own gate publishes (`docs/plan_standing_upkeep.md`
        // §4.6b / §2.7): nothing banks, so there is no finite date and a number would be a promise.
        // Everything behind it chains off this exactly as it does off any other stall.
        //
        // **It is stated here rather than left to the arithmetic** because a zero-coverage balance
        // is `−rot`, which reads `Holding` on the animal web (neither animal rung declares a
        // `meter_decay`) and `Rotting` on the plant web — two different wrong answers for one state,
        // and neither of them *"the store is empty"*.

        // **THE BANKED WORK STAYS IN THE PAIR, and the bar moves out to cover the whole climb.**
        // `build_turns_estimate` distinguishes *"nothing started"* from *"a meter carrying work"* by
        // `done`, and that is what mints `Holding` / `Rotting` — a meter the player has paid into has
        // promised something. Passing a bare remainder against a zero `done` would erase that and
        // publish "no estimate" for every stalled build.
        build_turns_estimate(
            self.banked + self.work_remaining(),
            self.banked,
            self.balance,
            self.gate.holds(),
            builders,
        )
    }

    /// **WHY THIS ENTRY IS BLOCKED, IF IT IS** — the rung's own refusing conjunct where there is
    /// one, and [`BuildGate::Materials`] where the rung's gate **holds** and the store is what
    /// stopped it.
    ///
    /// **A blocked head must say WHY, down the whole queue.** That invariant is why this exists
    /// rather than the chain pass reading [`Self::gate`] directly: a store-blocked head's rung gate
    /// is `Open`, so reading it would publish a block with no cause — the exact silence that field
    /// was added to end.
    pub fn blocking_gate(&self) -> BuildGate {
        if self.material_coverage <= NOTHING_DEMANDED && self.gate.holds() {
            return BuildGate::Materials;
        }
        self.gate
    }

    /// Work still owed on the whole climb — `Σ legs`, or the rung's own remainder for a job whose
    /// web still carries per-rung meters.
    pub fn work_remaining(&self) -> f32 {
        if self.legs.is_empty() {
            return (self.cost - self.banked).max(LEG_ALREADY_PAID);
        }
        self.legs.iter().map(|leg| leg.work_remaining).sum()
    }
}

/// **NO ESTIMATE PASS HAS DATED A BUILD HERE** — the neutral of a source's `build_queue_position`
/// scratch stamp (`docs/plan_standing_upkeep.md` §4.6b); the pass writes `ESTIMATE_PASS_RAN` over
/// it, so the sentinel sits outside the stamped value the same way the countdown's negatives do.
pub const NOT_IN_ANY_BUILD_QUEUE: i32 = -1;

/// **THE BALANCE AT WHICH A METER NEITHER GROWS NOR ROTS** — a crew banking exactly what the meter
/// bleeds, so `build_work − rot` is exactly this.
///
/// It is the boundary [`BuildTurns::Holding`] and [`BuildTurns::Rotting`] are split on, and it is
/// named separately from [`NO_BUILD_PROGRESS`] — which is the same number — because the two are
/// different statements about it: that one is a **floor** on what a meter may add, this one is the
/// **cut point** between two published answers. A reader that borrowed the floor's name here would
/// be asserting the rot case away.
pub const BUILD_BALANCE_HOLDS: f32 = 0.0;

/// **THE ANSWER FOR A BAR A WORKING CREW IS ALREADY AT OR PAST** — one turn, because a build with no
/// work left to do completes on the first turn anybody works it.
///
/// Named rather than a bare `1` at the one site that returns it, so the *reason* travels with the
/// value: this is *"there is nothing left to wait for"*, which is a real answer, and deliberately
/// **not** [`sim_schema::NO_BUILD_TURNS_ESTIMATE`], which means *"there is no answer"*.
pub const BUILD_FINISHES_IN_ONE_TURN: u32 = 1;

/// **The cost multiplier of a source that costs exactly what its rung declares.** Passed by every
/// caller with no per-source multiplier to apply (the plant `tended` patch, the plant `field`, the
/// animal `pen` and its `ExtendPen` rings) — the rung's `work_cost` *is* the price there.
///
/// The multiplier exists because rung 2 of the animal ladder is **not** one-size-fits-all: a species
/// declares its own `taming_cost_multiplier` (`fauna_config`), and the honest statement is that the
/// animal is *more work*, not that the crew is worse at their job. See [`RungDef::build_cost`].
pub const RUNG_COST_UNSCALED: f32 = 1.0;

/// **The work a crew carrying no gear that helps ADDS to its own output** — nothing. The neutral
/// `0.0` a kit resolves to when none of its live items declares
/// [`crate::equipment_config::EquipmentStat::BuildWork`].
///
/// **It is `0.0` and not `1.0`, because the stat is an ADDEND on the worker's output**
/// (`docs/plan_standing_upkeep.md` §4.8): a bare hand delivers [`PER_WORKER_OUTPUT`] and this adds
/// nothing on top, where a `1.0` would silently double every kitless builder. It was never a
/// multiplier's neutral — the retired `BuildRate` multiplier is what §6 of the work-cost plan
/// escaped, and the additive reading survived that change by moving from the **job** to the
/// **worker**. A neutral read as the wrong one of these is a build either free or unbuildable, which
/// is why the two live on the stat ([`crate::equipment_config::EquipmentStat::neutral`]) rather than
/// at the call sites.
///
/// It is [`crate::equipment_config::EquipmentConfig::build_work_per_worker`]'s answer for a crew
/// that went out bare **and for one carrying the other web's tool** — a hoe takes nothing off a
/// `Tame` and hurdles take nothing off a Cultivate, because a `build_work` effect names the branch
/// it serves ([`crate::equipment_config::EquipmentEffect::branch`]). Named rather than a bare `0.0`
/// at the call sites
/// that have no band to resolve a kit against — a forecast probe, a test fixture — so *"this crew
/// brought nothing"* reads as a stated fact rather than an unexplained literal.
pub const NO_BUILD_GEAR: f32 = 0.0;

/// **The crew the grace bound measures a build against** — one worker, which is the **longest**
/// that build can take and therefore the loosest the bound can be. A guard that catches a grace
/// swallowing its own build must err toward permitting, not toward rejecting a config nobody could
/// have known was wrong.
pub const SOLE_BUILDER: u32 = 1;

/// **A rung that declares no standing upkeep** — what its `upkeep_demand` answers, and what a crew
/// with no maintenance allocation supplies. On the shipped ladder that is the two **wild** rungs and
/// nothing else: land nobody improved costs nobody anything to hold. All four managed rungs declare
/// an upkeep.
pub const NO_UPKEEP_DEMAND: f32 = 0.0;

/// **NO VERB IS FILLING A METER ON THIS SOURCE RIGHT NOW** — what the keeping seams
/// (`forage::patch_keeping_meter` / `fauna::herd_keeping_meter`) are handed by every caller that
/// asks the question **outside** the labor arm: the decay pass, the snapshot, the wire's countdowns.
///
/// Named rather than written `None` at those sites because the answer turns on it. With a verb the
/// seams resolve *progress OR the meter that verb is filling*; without one they resolve progress
/// alone — which is the honest reading **after** the turn's accrual has landed, and the wrong one
/// before it. A bare `None` reads as "there is no improvement here" when what it says is "this
/// caller cannot see the band's queue".
pub const NOTHING_IN_FLIGHT: Option<crate::components::VerbId> = None;

/// **A shortfall that costs the meter nothing** — what [`RungDef::upkeep_decay`] answers for a rung
/// with no upkeep, and for one still inside its grace. Named for the same reason
/// [`NO_NEGLECT_GRACE`] is: a bare `0.0` at a decay site reads as *"the meter is fine"* when the
/// question asked was *"how much did neglect cost it"*.
pub const NO_UPKEEP_DECAY: f32 = 0.0;

/// **A SOURCE THAT IS FULLY STAFFED** — the shortfall fraction of a demand that is entirely met, and
/// of a rung that demands nothing at all. Named because [`upkeep_shortfall_fraction`]'s `0` is a
/// *statement* ("these hands are all there") rather than the absence of an answer.
pub const FULLY_SUPPLIED: f32 = 0.0;

/// **A SOURCE NOBODY IS HOLDING** — the shortfall fraction of a demand nothing was supplied against,
/// and therefore the multiplier at which a rung bleeds its whole [`RungMeterDecay::per_turn`].
pub const WHOLLY_UNSUPPLIED: f32 = 1.0;

/// **NOBODY IS ON THIS ACTIVITY** — an unstaffed crew or pool, and the head count of a standing role
/// the player has switched off. It is how they say *"stop"*: there is no toggle, there is a
/// **number**, and zero is the whole of what "off" means — for the take on one source
/// (`assign_labor … 0`), and for a whole band-level role (`… builders 0`).
pub const NO_CREW_ON_THIS_ACTIVITY: u32 = 0;

/// **THE WORK A BARE-HANDED CREW ON ONE ACTIVITY PRODUCES IN ONE TURN** — `workers ×
/// PER_WORKER_OUTPUT`, and the arithmetic that replaced the retired one-pool work budget
/// (`docs/plan_standing_upkeep.md` §2.2).
///
/// **THE BUILD POOL IS NOT ONE OF ITS CALLERS ANY MORE** — a build reads [`pool_work_supply`],
/// which is this plus what the pool's kits deliver (§4.8). What is left here is the **keeping**
/// pools and the knowledge sites, where no kit has ever contributed; routing an upkeep's supply
/// through the same gear-aware expression is §4.8's other half and is deliberately not built yet, so
/// the two spellings say exactly what each account reads today.
///
/// # THE PLAYER STATES THE SPLIT — there is nothing to derive
///
/// A source carries a **take** crew and a **build** crew (`assign_labor` and the improvement verb),
/// and its keeping is a share of the band's own pool (§2.5). They draw on the same finite band, so
/// competing for hands is the opportunity cost, and it is **visible in the numbers the player typed**
/// rather than buried in a fraction or in a priority order they cannot see:
///
/// ```text
/// upkeep_supplied  = this source's share of the band's keeping POOL — at ANY meter fullness
/// upkeep_shortfall = max(0, upkeep_demand − upkeep_supplied)   // → the rot, past grace
/// build_work       = build_workers × (PER_WORKER_OUTPUT + the kit's own delivery)
/// net              = build_work − rot                          // what the COUNTDOWN reads
/// take             = min(take_workers × per_worker_capacity, source_offer)
/// ```
///
/// **There is no cap on any of them**, exactly as there is none on a build's crew: fifty hands may
/// keep a pen and fifty more may widen it, and the constraint is what those hands are not doing
/// elsewhere.
///
/// # What this retired, and why the retirement is a simplification
///
/// The predecessor was one pool per crew-turn with a fixed priority order (upkeep → build →
/// production) and a derived take. It bought the dip's retirement, which **stands** — but it also
/// had to answer *"what share of one crew's turn reaches the take"*, and that question has a
/// degenerate `0/0` answer at a floor of zero (`learn_multiplier(0.0)` is `0`), plus a hard-coded
/// ordering the player could neither see nor state. Three allocations answer it by not asking.
pub fn activity_work(workers: u32) -> f32 {
    workers as f32 * PER_WORKER_OUTPUT
}

// **RETIRED: `net_build_supply(supply, maintenance_rate)`** — `max(0, supply − rate)`, the
// maintenance rate netted off a build crew's output (`docs/plan_standing_upkeep.md` §4.6a).
//
// **A BUILD CREW SUPPLIES NOTHING TOWARD THE RATE; ITS WHOLE OUTPUT IS PROGRESS.** The rate is owed
// by the site's own crew for **every** meter carrying work, at any fullness (§2.4), so there is
// nothing left for a build's accrual to subtract. What eats a build now is the **rot** — what the
// keeping failed to cover, bleeding off the same meter the builders are raising — and that is a
// signed term on [`RungDef::build_balance`] rather than a floor on the accrual.

/// **A BUILD THAT BANKS NOTHING THIS TURN** — the answer for a rung this crew is not building at
/// all: it has nothing to build, its gates refuse, or the verb names another rung. Named because a
/// bare `0.0` at [`RungDef::build_accrual`]'s no-build arm reads as *"the crew produced nothing"*
/// when what it says is *"there is no build here"*.
pub const NO_BUILD_PROGRESS: f32 = 0.0;

/// **NOTHING IS IN PLAY ON THIS RUNG** — [`RungDef::build_balance`]'s answer where the crew is not
/// building this rung at all: it has nothing to build, its gates refuse, or the verb names another
/// rung. Neither growing nor rotting, because there is no build to describe.
///
/// Distinct from [`BUILD_BALANCE_HOLDS`], which is a real crew banking exactly what the meter
/// bleeds. Nothing acts on it — every caller reaching a non-positive balance is already gated by
/// `staffed` — and it is named so that absence cannot be misread as the holding case if one ever
/// does.
pub const NO_BUILD_BALANCE: f32 = 0.0;

/// **WHAT THE RUNG'S STANDING DEMAND LEAVES UNMET**, in work units — `max(0, demand − supplied)`,
/// and therefore exactly what [`RungDef::upkeep_decay`] bleeds off the meter past the grace
/// (`docs/plan_standing_upkeep.md` §2.4).
///
/// Stated here rather than at the two webs' call sites so *"shortfall is the decay"* is one
/// subtraction with one home — the same discipline [`RungDef::build_cost`] and
/// [`RungDef::upkeep_decay`] already follow.
pub fn upkeep_shortfall(demand: f32, supplied: f32) -> f32 {
    (demand - supplied).max(NO_UPKEEP_DEMAND)
}

/// **HOW SHORT YOU ARE, AS A FRACTION OF WHAT WAS ASKED** — `shortfall / demand`, clamped to
/// `0..=1`. [`FULLY_SUPPLIED`] with every hand on it, [`WHOLLY_UNSUPPLIED`] with none.
///
/// # THE DECAY RIDES THIS, NOT THE SHORTFALL ITSELF
///
/// *Shortfall was the decay* welded two questions together — **how much work does holding this
/// want** and **how fast does it rot when you stop** — so raising a demand made the thing rot faster
/// in exact proportion and neither number could be retuned without moving the other. A rung states
/// them separately now: the demand is [`RungUpkeep::work_per_turn`], the rate is
/// [`RungMeterDecay::per_turn`], and *this* is what couples them —
///
/// ```text
/// decay_this_turn = shortfall_fraction × decay_per_turn      // past the grace
/// ```
///
/// **It is the shape the animal web already had.** A herd's shed is `shortfall_in_loads ×
/// animals_per_herder`, which is exactly this fraction times the head count, taken at the species'
/// own escape fraction — so the fraction is stated once here and each web supplies its own rate.
///
/// A demand of nothing is [`FULLY_SUPPLIED`]: a rung with no upkeep is not "wholly unheld", it is
/// unbilled.
pub fn upkeep_shortfall_fraction(demand: f32, supplied: f32) -> f32 {
    if demand <= NO_UPKEEP_DEMAND {
        return FULLY_SUPPLIED;
    }
    (upkeep_shortfall(demand, supplied) / demand).clamp(FULLY_SUPPLIED, WHOLLY_UNSUPPLIED)
}

/// **HOW A BAND SPLITS ITS MAINTENANCE POOL WHEN IT CANNOT COVER EVERYTHING** — a per-band player
/// option (`docs/plan_standing_upkeep.md` §2.5), because the two answers are both defensible and the
/// choice between them is a real one.
///
/// It rides [`crate::components::LaborAllocation`], so it is `SimState` and a checkpoint restores
/// the allocation it produced.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum UpkeepFundMode {
    /// **Everything degrades a little** — each source is funded in proportion to its demand, so a
    /// band at 60% of its total holds every source at 60%. The default, because it is what an
    /// unstated policy means: nobody is singled out.
    #[default]
    Spread,
    /// **Fund sources completely until the pool runs out, most-invested first** — the biggest
    /// investments stay whole and the marginal ones rot. Ordering is the caller's
    /// ([`distribute_upkeep_pool`] funds in slice order) and is total and deterministic, so a
    /// checkpoint restores the same allocation.
    Priority,
}

impl UpkeepFundMode {
    /// Stable config/command/wire token — the `BranchId::as_str` convention.
    pub fn as_str(self) -> &'static str {
        match self {
            UpkeepFundMode::Spread => "spread",
            UpkeepFundMode::Priority => "priority",
        }
    }

    /// Parse a command/wire token. `None` for anything else, which the caller reports rather than
    /// guessing at — the `maintain`-grammar discipline that an unknown token fails loudly.
    pub fn from_token(token: &str) -> Option<Self> {
        match token {
            "spread" => Some(UpkeepFundMode::Spread),
            "priority" => Some(UpkeepFundMode::Priority),
            _ => None,
        }
    }
}

/// **WHAT EACH SOURCE GETS OUT OF THE BAND'S POOL** — one share per demand, in the order given, and
/// **never more than the pool** (`docs/plan_standing_upkeep.md` §2.5).
///
/// # A POOL HAS NO LEFTOVER BY CONSTRUCTION
///
/// The predecessor was a per-source keeper crew, and an indivisible supplier meeting a per-source
/// demand **wastes whatever it does not spend**: a demand of `1.5` staffed by two hands throws half
/// a worker away, and the waste grows as gear makes a hand worth more. One pool against the summed
/// demand cannot waste anything — every unit either meets a demand or is still in the pool.
///
/// **The two modes are the player's** ([`UpkeepFundMode`]):
/// - [`UpkeepFundMode::Spread`] scales every demand by the same `pool / total` coverage.
/// - [`UpkeepFundMode::Priority`] walks the slice in order, paying each demand **in full** until the
///   pool runs out. The **caller owns the order** — most-invested first, tie-broken on a stable
///   per-web key — because "most invested" is a per-web reading (a patch's stamped meter cost, a
///   herd's) and the ladder has no business knowing either. What the ladder owns is that the order it
///   is handed is the order it funds.
pub fn distribute_upkeep_pool(pool: f32, demands: &[f32], mode: UpkeepFundMode) -> Vec<f32> {
    let pool = pool.max(NO_UPKEEP_DEMAND);
    match mode {
        UpkeepFundMode::Spread => {
            let total: f32 = demands
                .iter()
                .map(|demand| demand.max(NO_UPKEEP_DEMAND))
                .sum();
            if total <= NO_UPKEEP_DEMAND {
                return vec![NO_UPKEEP_DEMAND; demands.len()];
            }
            let coverage = (pool / total).min(WHOLLY_UNSUPPLIED);
            demands
                .iter()
                .map(|demand| demand.max(NO_UPKEEP_DEMAND) * coverage)
                .collect()
        }
        UpkeepFundMode::Priority => {
            let mut left = pool;
            demands
                .iter()
                .map(|demand| {
                    let share = demand.max(NO_UPKEEP_DEMAND).min(left);
                    left -= share;
                    share
                })
                .collect()
        }
    }
}

/// **THE FEED CHANNELS A RUNG MAY RIDE** - the `CommandEventKind`s a build's events are filed under.
/// A rung's `feed_channel` token must be one of these (`LadderConfig::validate`). It is the bounded
/// coded set the config is data over: a channel is a kind the client has a style for.
pub const RUNG_FEED_CHANNELS: [crate::resources::CommandEventKind; 6] = [
    crate::resources::CommandEventKind::Cultivate,
    crate::resources::CommandEventKind::Sow,
    crate::resources::CommandEventKind::Tame,
    crate::resources::CommandEventKind::Corral,
    crate::resources::CommandEventKind::Road,
    crate::resources::CommandEventKind::Extraction,
];

/// **The channel a `feed_channel` token names**, or `None` for a token no rung may ride.
pub fn feed_channel_from_token(token: &str) -> Option<crate::resources::CommandEventKind> {
    RUNG_FEED_CHANNELS
        .into_iter()
        .find(|kind| kind.as_str() == token)
}

/// **NO FRACTION OF A RUNG IN FLIGHT IS CREDITED** — [`RungStanding::credit`]'s neutral, and it means
/// two things that are the same thing: a standing that is raising nothing (the source stands at the
/// top of its branch) has no step to be part-way up, and an [`RungPartialCredit::OnCompletion`] rung
/// short of full is worth exactly the rung below it however much work is banked on it.
pub const NO_RUNG_CREDIT: f32 = 0.0;

/// **WHERE A SOURCE STANDS ON ITS BRANCH — THE ONE PRODUCER OF THIS VERDICT.** A source has a single
/// position, in cumulative work units, and every per-rung quantity is read off it
/// (`docs/plan_standing_upkeep.md` §2.8). **No call site may re-derive this from a meter**: two seams
/// answering one question is the shape that has produced three defects in this arc already, so the
/// resolution lives here and nowhere else.
///
/// A source part-way up a rung is entitled to everything below it **in full**, plus its fraction of
/// the step it is on — see [`interpolate`], which is the only thing that reads [`Self::credit`].
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct RungStanding {
    /// **The highest rung whose meter is FULL** — what the source is entitled to in full. Never
    /// absent: a position of zero already holds its branch's order-1 rung, which costs nothing to
    /// reach. A config identity, so a branch the code has never heard of has a standing too.
    pub held: RungId,
    /// **THE HELD RUNG'S `order`** on its branch, stamped so "is this source at or above rung N" is a
    /// comparison and not a lookup — a standing is `Copy` and read on paths that hold no config.
    pub held_order: u8,
    /// **WHAT A SOURCE HOLDING THIS RUNG *IS*** — the held rung's [`RungTrait`]s, stamped from its
    /// config record. `is_cultivated` / `is_field` / `is_domesticated` / `is_corralled` read this and
    /// never a rung's name.
    pub traits: RungTraits,
    /// **The rung currently being raised**, if any. `None` at the top of a branch — there is nothing
    /// left to climb, which is the honest answer rather than a rung quoted out of the other web.
    pub raising: Option<RungId>,
    /// **THE RAISING RUNG'S TRAITS**, stamped beside [`Self::traits`] so a per-rung quantity can be
    /// interpolated toward the rung above without a ladder in hand ([`interpolate`]): the payoff a
    /// rung pays is a function of what it *is*, and what it is travels with the standing.
    pub raising_traits: RungTraits,
    /// **How far into [`Self::raising`]**, `0.0..=1.0` — and a full rung is never reported here:
    /// the walk moves it into [`Self::held`] and starts the next one at [`NO_RUNG_CREDIT`], which
    /// is what makes *"the rung below is at 100%"* a statement about `held` rather than a float
    /// comparison at some call site. **ALREADY forced to [`NO_RUNG_CREDIT`]
    /// for an [`RungPartialCredit::OnCompletion`] rung in flight** — which is the whole reason this
    /// field exists rather than a `(position, cost)` pair. The flag is honoured here, **once**, so
    /// that no call site tests `partial_credit` and no two call sites can come to disagree about
    /// what a half-built rung is worth.
    pub credit: f32,
    /// **THE WORK BANKED INTO [`Self::raising`]**, in work units — `position − the rung's base`, and
    /// [`NO_RUNG_WORK_BANKED`] where nothing is being raised.
    ///
    /// # ⛔ IT IS NOT [`Self::credit`], AND THE DIFFERENCE IS AN `on_completion` RUNG
    ///
    /// `credit` is what a part-raised rung is **worth**, which
    /// [`RungPartialCredit::OnCompletion`] pins to [`NO_RUNG_CREDIT`] by construction: half a fence
    /// is no fence. This is what has been **put into** it, which is a fact about the meter and is
    /// positive from the first work banked whatever the rung's partial-credit mode says.
    ///
    /// **A caller asking *"is this rung being built"* wants this one.** `fauna::herd_build_verb`
    /// asked `credit > 0` of `animal:pen` — a test that mode makes permanently false — so a herd
    /// with real work banked on a fence and no live declaration derived **no verb at all**, and the
    /// arm written to keep *"a pen with work on it governs"* was unreachable. Anything asking what a
    /// rung is *worth* still reads `credit`; [`interpolate`] is its only consumer.
    pub banked: f32,
    /// **HOW MUCH OF THE RAISING RUNG'S JOB IS BUILT**, `0.0..=1.0` — `banked ÷ the rung's width`,
    /// whatever the rung's partial-credit mode says it is *worth*.
    ///
    /// # ⛔ IT IS NOT [`Self::credit`] EITHER, AND THE DIFFERENCE IS AGAIN AN `on_completion` RUNG
    ///
    /// `credit` is what a part-raised rung is worth to the payouts that wait for completion — the
    /// pen's `K`, hay, fixed movement and unbounded carry — and is pinned to [`NO_RUNG_CREDIT`] for
    /// such a rung. `built` is the fraction of the job done, which is positive from the first work
    /// banked. A herd's handling terms (reach, retreat, the share of the take that is slaughtered
    /// rather than fought) grow with it on both animal rungs, so a half-built fence has half the herd
    /// penned for handling and the payouts that need a closed fence still wait. For a `continuous`
    /// rung it equals `credit`. Held in the standing, with its job's width, because the handling
    /// readers hold no ladder.
    pub built: f32,
}

/// **A RUNG BEING RAISED THAT CARRIES NO WORK YET** — [`RungStanding::banked`]'s neutral, and what a
/// standing with nothing being raised answers. Named rather than a bare `0.0` because the predicate
/// *"has any work been banked here"* is exactly the comparison against it.
pub const NO_RUNG_WORK_BANKED: f32 = 0.0;

/// **NOTHING OF THE RAISING RUNG IS BUILT** — [`RungStanding::built`]'s neutral.
pub const NO_RUNG_BUILT: f32 = 0.0;
/// **THE RAISING RUNG'S JOB IS ALL BUILT** — the ceiling of [`RungStanding::built`].
const WHOLE_RUNG_BUILT: f32 = 1.0;

impl RungStanding {
    /// **STAMP A STANDING FROM THE RECORDS IT NAMES** — the one place the held rung's id, order and
    /// traits are copied out of the config, so the three can never come from different rungs.
    fn stamped(
        held: &RungDef,
        raising: Option<&RungDef>,
        credit: f32,
        banked: f32,
        built: f32,
    ) -> Self {
        Self {
            held: held.rung_id(),
            held_order: u8::try_from(held.order)
                .expect("validate bounds every rung's order to a byte"),
            traits: held.trait_set(),
            raising: raising.map(RungDef::rung_id),
            raising_traits: raising.map_or(RungTraits::NONE, RungDef::trait_set),
            credit,
            banked,
            built,
        }
    }

    /// **RESOLVE A POSITION INTO A STANDING** — walk `branch`'s rungs in the config's own `order`,
    /// accumulating each one's [`RungBuild::work_cost`], and stop at the first rung the position does
    /// not cover. The walk reads the **config**, not a coded climb: a branch the code has never heard
    /// of is walked exactly as `plant` is.
    ///
    /// **`cost_at` is THIS SOURCE'S price for a rung, not the ladder's** — `build_cost` at whatever
    /// multiplier the source carries ([`CostScale`] names which measure a rung is priced by). A
    /// ladder-wide reading would put every herd's `animal:pastoral` boundary at 50 units when a
    /// Steppe Runner's is 250, so the resolver is the caller's rather than a lookup in here.
    ///
    /// A rung with **no `build`** answers `None`, costs nothing to raise, and is stepped straight
    /// over: the two wild rungs are the floor, not a step, so a position of `RUNG_UNSTARTED` holds
    /// `wild` and is raising the rung above it at [`NO_RUNG_CREDIT`]. A position past the top of the
    /// branch holds the top rung and raises nothing; a negative one is read as zero.
    pub fn at<F: Fn(&RungDef) -> Option<f32>>(
        ladder: &LadderConfig,
        branch: impl Into<BranchId>,
        position: f32,
        cost_at: F,
    ) -> Self {
        let branch = branch.into();
        let position = position.max(RUNG_UNSTARTED);
        let rungs = ladder.rungs_of(branch);
        let mut held = *rungs.first().unwrap_or_else(|| {
            panic!(
                "branch '{}' has no rungs — validate requires an order-1 rung on every branch",
                branch.as_str()
            )
        });
        let mut base = RUNG_UNSTARTED;
        for next in rungs.iter().skip(1).copied() {
            let width = cost_at(next).unwrap_or(NO_RUNG_WIDTH);
            if position >= base + width {
                held = next;
                base += width;
                continue;
            }
            let credit = if width <= NO_RUNG_WIDTH {
                NO_RUNG_CREDIT
            } else {
                match next.partial_credit_mode() {
                    RungPartialCredit::Continuous => (position - base) / width,
                    RungPartialCredit::OnCompletion => NO_RUNG_CREDIT,
                }
            };
            // **What has been PUT INTO the rung**, whatever the partial-credit mode says it is
            // worth — see [`Self::banked`].
            let banked = (position - base).max(NO_RUNG_WORK_BANKED);
            let built = if width <= NO_RUNG_WIDTH {
                NO_RUNG_BUILT
            } else {
                (banked / width).clamp(NO_RUNG_BUILT, WHOLE_RUNG_BUILT)
            };
            return Self::stamped(held, Some(next), credit, banked, built);
        }
        Self::stamped(
            held,
            None,
            NO_RUNG_CREDIT,
            NO_RUNG_WORK_BANKED,
            NO_RUNG_BUILT,
        )
    }

    /// **A SOURCE NOBODY HAS WORKED, resolved against the config** — the standing of a position of
    /// [`RUNG_UNSTARTED`]: it holds the branch's order-1 rung and is raising whatever sits above it,
    /// at no credit. The one thing it assumes — that the rung above the root is an investment rather
    /// than another zero-width step — is pinned against the shipped ladder by
    /// `an_unstarted_standing_is_the_walks_own_answer`.
    pub fn unstarted_on(ladder: &LadderConfig, branch: impl Into<BranchId>) -> Self {
        let branch = branch.into();
        let root = ladder.root_of(branch).unwrap_or_else(|| {
            panic!(
                "branch '{}' has no order-1 rung — validate requires one on every branch",
                branch.as_str()
            )
        });
        Self::stamped(
            root,
            ladder.above_rung(root),
            NO_RUNG_CREDIT,
            NO_RUNG_WORK_BANKED,
            NO_RUNG_BUILT,
        )
    }

    /// **A SOURCE THAT HAS ARRIVED AT `rung`** — the standing of a position sitting exactly on that
    /// rung's top: the rung held in full, raising whatever sits above it at no credit.
    ///
    /// It is what a **destination** reading is struck at (`forage::patch_destination_capacity`,
    /// `fauna::herd_destination_capacity`): a declared build names the rung its climb ends on, and
    /// every per-rung quantity is [`interpolate`]d, which at [`NO_RUNG_CREDIT`] answers exactly
    /// `value_at(rung)`. So the destination figure and the live one are **one expression at two
    /// standings**, never two formulas that agree today.
    pub fn arrived_at(ladder: &LadderConfig, rung: impl Into<RungId>) -> Self {
        let rung = rung.into();
        let held = ladder
            .rung_by_id(rung)
            .unwrap_or_else(|| panic!("rung '{rung}' is not defined by the ladder"));
        Self::stamped(
            held,
            ladder.above_rung(held),
            NO_RUNG_CREDIT,
            NO_RUNG_WORK_BANKED,
            NO_RUNG_BUILT,
        )
    }

    /// **THE RUNG WHOSE LESSON THIS SOURCE TEACHES WHEN IT IS WORKED** - the one producer of that
    /// verdict, read by every `earns_knowledge` call site and by the shedding order's *"is this row
    /// still teaching"* test, so none of them can name a different lesson than the turn credits.
    ///
    /// **A source with work banked on the rung it is raising teaches THAT rung's lesson; otherwise it
    /// teaches the rung it holds.** A herd mid-`Tame` teaches Penning while its crew works it (not
    /// only once the Tame is finished), a patch mid-`Cultivate` teaches Seed Selection, a working
    /// mid-climb teaches the next lesson. Nothing is lost by it: a rung can only be raised once its
    /// `unlock_knowledge` is known, and that is exactly what the held rung teaches.
    ///
    /// **It asks [`Self::banked`], never [`Self::credit`]**: `credit` is pinned to
    /// [`NO_RUNG_CREDIT`] on an `on_completion` rung (`animal:pen`), so it cannot answer *"is there
    /// work on this rung"* - see [`Self::banked`].
    pub fn lesson_rung(&self) -> RungId {
        match self.raising {
            Some(raising) if self.banked > NO_RUNG_WORK_BANKED => raising,
            _ => self.held,
        }
    }

    /// The held rung as a [`RungMark`] - its identity and what it is.
    pub fn held_mark(&self) -> RungMark {
        RungMark {
            id: self.held,
            traits: self.traits,
        }
    }

    /// The rung being raised as a [`RungMark`], or `None` at the top of the branch.
    pub fn raising_mark(&self) -> Option<RungMark> {
        self.raising.map(|id| RungMark {
            id,
            traits: self.raising_traits,
        })
    }

    /// Does the held rung carry `trait_`? — the question `is_cultivated` and its siblings ask.
    pub fn has(&self, trait_: RungTrait) -> bool {
        self.traits.has(trait_)
    }

    /// **Does the source hold `rung`, or stand above it, on the same branch?** The ladder-free
    /// ordering test: a rung of another branch is neither above nor below.
    pub fn holds_at_or_above(&self, rung: &RungDef) -> bool {
        self.held.branch == rung.branch && u32::from(self.held_order) >= rung.order
    }
}

/// **A RUNG AS A PER-RUNG QUANTITY IS READ OFF IT** - the identity and the traits, which is every
/// fact a payoff table is keyed by. [`interpolate`]'s closures take one, so a table dispatches on
/// what a rung *is* and never on which rung it is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RungMark {
    /// The rung's config identity.
    pub id: RungId,
    /// What a source standing on it is.
    pub traits: RungTraits,
}

/// **A RUNG THERE IS NOTHING TO BUILD** — the width of a rung with no `build` block, and the width
/// [`rung_span`] answers for a branch's root. It is a **step of no size**: a position steps over it
/// without ever being part-way up it, which is what makes the two wild rungs the ladder's floor
/// rather than its first job.
pub const NO_RUNG_WIDTH: f32 = 0.0;

/// **WHERE A RUNG STARTS AND HOW WIDE IT IS**, in cumulative work units on its branch — `(base,
/// width)`, so the rung runs `base..=base + width` and is **complete** at the top of that span.
///
/// The one definition of a rung's place on the ladder: [`RungStanding::at`] walks it, and every
/// per-rung readout that has to state a meter in the wire's old two-meter shape divides by it. A
/// second spelling of *"where does `plant:farm` begin"* is the drift this arc has already paid for
/// three times.
///
/// `cost_at` is the source's own resolver, exactly as [`RungStanding::at`] takes it. A branch's root
/// answers `(RUNG_UNSTARTED, NO_RUNG_WIDTH)` — it is where the ladder starts and costs nothing.
pub fn rung_span<F: Fn(&RungDef) -> Option<f32>>(
    ladder: &LadderConfig,
    rung: &RungDef,
    cost_at: &F,
) -> (f32, f32) {
    let mut base = RUNG_UNSTARTED;
    // The branch's order-1 rung is where the ladder starts: no width, and nothing beneath it.
    if rung.order == FIRST_RUNG_ORDER {
        return (base, NO_RUNG_WIDTH);
    }
    for below in ladder.rungs_of(rung.branch).into_iter().skip(1) {
        let width = cost_at(below).unwrap_or(NO_RUNG_WIDTH);
        if below.order == rung.order {
            return (base, width);
        }
        base += width;
    }
    (base, NO_RUNG_WIDTH)
}

/// **HOW MANY ULPs OF A RUNG BOUNDARY A POSITION MAY SIT FROM IT AND STILL BE THE BOUNDARY.**
///
/// A position is one `f32` that accruals add to and decays subtract from, a turn at a time, so by
/// the time a long bleed reaches a rung's top it carries the round-off of every step: one step
/// errs by at most half an ULP of the running value, and a Field's whole lapse is ~100 steps of
/// which a few dozen land near the top. Measured on the shipped ladder, a 50-turn bleed through a
/// 45-unit Field landed 7 ULPs of its 50-unit boundary short. **16 ULPs** clears that twice over
/// and is still tiny: at the dearest shipped boundary (about 140 units) it is under
/// `2.7e-4` of a work unit, against a smallest REAL per-turn change ten times that — see
/// `SMALLEST_REAL_BLEED_FRACTION` (the tests' name for it).
pub const BOUNDARY_ROUND_OFF_ULPS: f32 = 16.0;

/// **SNAP A POSITION ONTO A RUNG BOUNDARY IT IS WITHIN `f32` ROUND-OFF OF** — the one seam both
/// webs' position mutators (`ForagePatch`, `Herd`, `WorkingSource`) pass a candidate through before
/// deriving the standing.
///
/// A rung is held at `position >= base + width` ([`RungStanding::at`]), so a Field rotted back down
/// to the tended top by arithmetic that does not divide the span evenly can land a hair UNDER it and
/// flip `is_cultivated()` / the herd's held rung (firing a spurious loss) or a hair OVER it and
/// leave a stray sliver of the rung above. Within [`BOUNDARY_ROUND_OFF_ULPS`] of a boundary
/// (`boundary × f32::EPSILON × ULPs`, so the window scales with the value round-off scales with) the
/// position is returned AS the boundary, accumulated exactly as [`RungStanding::at`] accumulates it
/// so the two agree to the bit. Anywhere else it is returned unchanged, and never below
/// [`RUNG_UNSTARTED`]. `cost_at` is the source's own price list, as in [`RungStanding::at`].
pub fn snap_to_rung_boundary<F: Fn(&RungDef) -> Option<f32>>(
    ladder: &LadderConfig,
    branch: impl Into<BranchId>,
    position: f32,
    cost_at: F,
) -> f32 {
    let position = position.max(RUNG_UNSTARTED);
    let mut boundary = RUNG_UNSTARTED;
    for rung in ladder.rungs_of(branch.into()).into_iter().skip(1) {
        let width = cost_at(rung).unwrap_or(NO_RUNG_WIDTH);
        if width <= NO_RUNG_WIDTH {
            continue;
        }
        boundary += width;
        if (position - boundary).abs() <= boundary * f32::EPSILON * BOUNDARY_ROUND_OFF_ULPS {
            return boundary;
        }
    }
    position
}

/// **WHAT A SOURCE'S `rung` METER READS, IN WORK UNITS — A *PUBLICATION* OF THE STANDING, NEVER A
/// SECOND READING OF IT.** `span` is that rung's `(base, width)` on **this source's own** price list
/// ([`rung_span`]), `position` the source's cumulative work.
///
/// A rung the standing already **holds** (or stands above) reads its full `width`, full stop. Below
/// that it is how far into the rung's own span the position has come. Both webs' meters
/// (`forage::patch_rung_work_done`, `fauna::Herd::rung_work_done`) — and therefore every `0..1`
/// fraction [`build_fraction`] divides out of them — are this one expression.
///
/// # ⛔ THE SUBTRACTION ALONE IS NOT THE VERDICT, AND IN `f32` IT CONTRADICTS IT
///
/// The accrual caps the position at `base + width` and [`RungStanding::at`] tests completion against
/// that same sum — but `fl(base + width) − base` is **not** `width` whenever that addition rounds,
/// and on the shipped ladder it rounds for **most** Field prices: a completed Field published
/// `0.99999994`, the client floored it, and a finished Field's card read *"Field 99%"* beside a
/// `⌃` mark offering to build the Field it was already standing on. The error runs both ways — the
/// same rounding can put `fl(base + width) − base` **above** `width` — so no one-sided epsilon is
/// the fix either. **Asking `held` is**: the meter then says what the completion test said, by
/// construction rather than to within a tolerance somebody has to keep in sync.
///
/// It bites exactly on the rungs whose `base` is non-zero and whose price is scaled — `plant:farm`
/// (its base is the tended rung's width, its width the patch's quoted Sow price) and `animal:pen`
/// (its base is the herd's taming price). A branch's first investment rung has `base == 0`, where
/// `fl(0 + width) − 0` is `width` exactly and the two readings never parted.
pub fn rung_work_done(
    standing: RungStanding,
    rung: &RungDef,
    position: f32,
    span: (f32, f32),
) -> f32 {
    let (base, width) = span;
    if standing.holds_at_or_above(rung) {
        return width;
    }
    (position - base).clamp(RUNG_UNSTARTED, width)
}

/// **A PER-RUNG QUANTITY AT A SOURCE'S STANDING — THE DELTA FORM, STATED ONCE.** `value_at` answers
/// the **absolute** the config declares for a rung (*a Field pays 3.50, a Tended patch 1.20*); the
/// delta between them is derived here and nowhere else, so the numbers in the config stay readable
/// and nothing has to be restated in a second form.
///
/// ```text
/// held + credit × (value_at(raising) − value_at(held))
/// ```
///
/// **The result is deliberately NOT clamped to the held rung's value.** That ordering is wanted for
/// payouts and upkeep demands, and it is enforced in [`LadderConfig::validate`] where a violation is
/// a *config* fault — but some interpolated quantities are better when **lower** (the animal escape
/// fraction runs pen `0.10` below pastoral `0.25`), and a runtime clamp would silently break those.
/// **HOW SHORT A SOURCE'S KEEPING WAS THIS TURN, ACROSS BOTH CURRENCIES** — the fraction the decay
/// rides, and it is the **WORST** of the work shortfall and each material's own
/// (`docs/plan_standing_upkeep.md` §4.9 item 12).
///
/// ```text
/// fraction = max( shortfall_fraction(work),  max over declared i of shortfall_fraction(materialᵢ) )
/// ```
///
/// # ⛔ THE AMOUNTS ARE NEVER SUMMED, AND THE WORST IS WHY
///
/// Summing the two demands into one pair is exactly the papering-over item 12 forbids: a full store
/// of hurdles would cover a band's missing hands and a fully-staffed keeping would cover an empty
/// store. Taking the worst keeps the two separate and needs **no new dial** — fully staffed with no
/// hurdles rots at the hurdles' rate, hurdles in hand with no hands rots at the hands' rate, short of
/// both rots at the worse of the two.
///
/// **A material the bill does not name contributes nothing**, so a rung eating no material answers
/// exactly the work fraction and every shipped plant rung is byte-identical.
pub fn keeping_shortfall_fraction(
    work_demand: f32,
    work_supplied: f32,
    material_demands: &BTreeMap<String, f32>,
    material_supplied: &BTreeMap<String, f32>,
) -> f32 {
    let mut worst = upkeep_shortfall_fraction(work_demand, work_supplied);
    for (id, demand) in material_demands {
        let paid = material_supplied.get(id).copied().unwrap_or(FULLY_SUPPLIED);
        worst = worst.max(upkeep_shortfall_fraction(*demand, paid));
    }
    worst
}

/// **IS ANY PART OF THIS SOURCE'S KEEPING UNMET** — the predicate the **single** neglect counter and
/// the **single** `upkeep.grace_turns` ride (`docs/plan_standing_upkeep.md` §4.9 item 12).
///
/// A shortfall of *either* kind trips the rung's existing grace: the counter increments if **any** of
/// them is short and resets only when **all** are met. There is deliberately no second counter and no
/// second grace — a second dial is one free to disagree with the first.
pub fn keeping_is_short(
    work_demand: f32,
    work_supplied: f32,
    material_demands: &BTreeMap<String, f32>,
    material_supplied: &BTreeMap<String, f32>,
) -> bool {
    if upkeep_shortfall(work_demand, work_supplied) > NO_UPKEEP_DEMAND {
        return true;
    }
    material_demands.iter().any(|(id, demand)| {
        let paid = material_supplied.get(id).copied().unwrap_or(FULLY_SUPPLIED);
        upkeep_shortfall(*demand, paid) > NO_UPKEEP_DEMAND
    })
}

/// **EVERY MATERIAL A SOURCE AT THIS STANDING CAN BE BILLED FOR** — the union of the ids named by the
/// rung it **holds** and the rung it is **raising**, in id order.
///
/// ⛔ **BOTH ENDPOINTS, because [`interpolate`] reads both.** A demand is
/// `held + credit × (raising − held)`, so an id named by only the *raising* rung is owed
/// `credit × rate` and an id named by only the *held* rung is owed `(1 − credit) × rate`. A walk over
/// one endpoint silently drops half the bill.
///
/// **On the shipped ladder `animal:pen` is the only declarer**, and the keepers' bill is interpolated
/// on the work built ([`interpolate_built`]), so a herd part-way up the fence owes the RAISING
/// endpoint's hurdles in proportion from its first panel. Once `animal:pen` is **held**, its hurdles
/// are the held endpoint's and a raising-only walk would drop them; a held-only walk would drop the
/// raising endpoint's share. Hence the union.
///
/// It is the id list only; what each is owed comes from [`RungDef::upkeep_material_demand`] through
/// [`interpolate`], so there is one arithmetic and this is one enumeration.
pub fn standing_material_ids(standing: &RungStanding, ladder: &LadderConfig) -> Vec<String> {
    let mut ids: Vec<String> = ladder
        .rung(standing.held)
        .upkeep_materials()
        .map(|(id, _)| id.to_string())
        .collect();
    if let Some(raising) = standing.raising {
        for (id, _) in ladder.rung(raising).upkeep_materials() {
            if !ids.iter().any(|held| held == id) {
                ids.push(id.to_string());
            }
        }
    }
    ids.sort();
    ids
}

pub fn interpolate<F: Fn(RungMark) -> f32>(standing: &RungStanding, value_at: F) -> f32 {
    let held = value_at(standing.held_mark());
    match standing.raising_mark() {
        Some(raising) => held + standing.credit * (value_at(raising) - held),
        None => held,
    }
}

/// **[`interpolate`] BY THE JOB BUILT RATHER THAN THE CREDIT EARNED - the seam a standing COST rides.**
///
/// A rung's payout waits for [`RungStanding::credit`], which an `on_completion` rung pins to zero
/// until it is whole. A keeper's bill does not wait for it: the hands are working the job from the
/// first work banked, and the plant rungs (continuous, so `built == credit`) have always billed that
/// way. Reading the bill off [`RungStanding::built`] gives every rung that same rule - `held +
/// built x (raising - held)` - and for a continuous rung it is [`interpolate`] to the bit. The
/// animal ladder's pen is the only rung where the two differ, and there it is what stops a
/// half-built fence paying the benefit of handling it better while billing the cost of not having
/// started.
pub fn interpolate_built<F: Fn(RungMark) -> f32>(standing: &RungStanding, value_at: F) -> f32 {
    let held = value_at(standing.held_mark());
    match standing.raising_mark() {
        Some(raising) => held + standing.built * (value_at(raising) - held),
        None => held,
    }
}

/// **A PER-RUNG *BASKET* AT A SOURCE'S STANDING — [`interpolate`]'s VECTOR TWIN.** `composition_at`
/// answers the species mix a rung would make of the source; the mix a part-raised source actually
/// stands in is the two blended **per species** at [`RungStanding::credit`], over the union of their
/// keys:
///
/// ```text
/// shareᵢ(held) + credit × (shareᵢ(raising) − shareᵢ(held))
/// ```
///
/// # A BASKET *CAN* BE BLENDED — WHEN ONE IS A REWEIGHTING OF THE OTHER
///
/// `forage::patch_composition` used to resolve at [`RungStanding::held`] alone, on the argument that
/// mixing two baskets invents shares of plants that are not growing there. **That argument does not
/// hold for the plant rungs, which is why this exists.** A tended basket is a reweighting of the
/// tile's own mix and a sown one a reweighting of that: every species in the later basket is already
/// in the earlier one, so the blend only raises the favored share and lowers the others — it names
/// no plant the ground was not already growing. It is the *shares* that move, and shares are exactly
/// what a rate-style lerp is for.
///
/// **The rung's partial-credit mode is honoured by reading `credit`, and nowhere else.**
/// [`RungPartialCredit::OnCompletion`] is already pinned to [`NO_RUNG_CREDIT`] in
/// [`RungStanding::at`], so an all-or-nothing rung's mix steps at completion for free and no call
/// site tests the flag — [`interpolate`]'s discipline, unchanged.
///
/// **The result is re-sorted into the wire's total order** ([`sort_basket`]) and entries blended
/// away to nothing are dropped. Both matter: a blend reorders shares, and `default_species_for_rung`
/// reads the first entry of a basket as its dominant plant.
///
/// The `held` basket is returned **borrowed and untouched** wherever there is nothing to blend
/// toward — the top of a branch, or no credit banked — which is the >99% case and the reason the
/// closure hands back a [`Cow`] rather than a `Vec`.
///
/// Quadratic in the basket's length, deliberately: a realized tile mix is a handful of species, and
/// a key-indexed map here would cost an allocation on every call to avoid a dozen comparisons.
pub fn interpolate_composition<'a, F>(
    standing: &RungStanding,
    composition_at: F,
) -> Cow<'a, [FloraShare]>
where
    F: Fn(RungMark) -> Cow<'a, [FloraShare]>,
{
    let held = composition_at(standing.held_mark());
    let Some(raising) = standing.raising_mark() else {
        return held;
    };
    if standing.credit <= NO_RUNG_CREDIT {
        return held;
    }
    let toward = composition_at(raising);
    let share_in = |basket: &[FloraShare], species: &str| {
        basket
            .iter()
            .find(|entry| entry.species == species)
            .map_or(NO_SHARE, |entry| entry.share)
    };
    let mut blended: Vec<FloraShare> = held
        .iter()
        .map(|entry| FloraShare {
            species: entry.species.clone(),
            share: entry.share
                + standing.credit * (share_in(&toward, &entry.species) - entry.share),
        })
        // A member of the raising basket the held one does not name — a crop sown onto ground that
        // was not growing it — enters from nothing at the same fraction.
        .chain(
            toward
                .iter()
                .filter(|entry| share_in(&held, &entry.species) <= NO_SHARE)
                .map(|entry| FloraShare {
                    species: entry.species.clone(),
                    share: standing.credit * entry.share,
                }),
        )
        .filter(|entry| entry.share > NO_SHARE)
        .collect();
    sort_basket(&mut blended);
    Cow::Owned(blended)
}

/// How a source at this rung moves — **the proximity spine, far → near → fixed**
/// (`docs/plan_intensification_ladder.md` §3, dial 4). A bounded coded primitive (§5), and the
/// **first one the engine actually applies**: `fauna::advance_herds` dispatches a herd's movement off
/// the rung it stands on, so a rung that recombines these is pure config.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RungMovement {
    /// Pinned to one place: a forage patch, a penned herd's fence.
    Fixed,
    /// Roams its own range — you go to it.
    Roam,
    /// **Drifts toward its owner's nearest band** and stays near it: less chasing, and it *reads* as
    /// domesticated. Composes with (never replaces) the roam's own barren-avoidance / graze
    /// preference — see `fauna::advance_herd_roam`. A source with no owner, or an owner with no
    /// bands, simply roams.
    DriftToOwner,
    /// **Steps toward the nearest prey it can eat** — the carnivore transpose of `drift_to_owner`,
    /// over the same shared attractor path (`fauna::relocate_toward_resource`), with clearable prey
    /// positions as the attractor tiles instead of owner camps. Resolved **diet-aware** in
    /// `fauna::advance_herds` (a wild carnivore selects it) rather than assigned from a rung record:
    /// the husbandry rungs are diet-orthogonal (`animal:wild` is one rung shared by a deer and a
    /// wolf), so a carnivore's food-seeking movement can't be a husbandry-rung record today.
    Pursue,
}

// **RETIRED: `RungBehavior::feeding` (`RungFeeding`) and `RungBehavior::harvest` (`RungHarvest`)** —
// two bounded coded primitives (`photosynthesis` / `forage` / `self_graze`, and `worker_take` /
// `worker_tend` / `passive`) declared on every rung, parsed, variant-validated, and read by nothing.
//
// They were deleted rather than deprecated because a declared, validated field **reads like a live
// lever**: `harvest` sits exactly where someone debugging the animal draw looks for the answer, and
// cost an hour of a husbandry investigation before its lack of consumers surfaced. The defence that
// `movement` also sat dead until slice 3b used it does not carry over — `movement` waiting was free
// because nothing was looking to it to explain a behaviour. What each rung actually feeds on and how
// its take comes off live in the systems that resolve them (`fauna::advance_herds`,
// `fauna::pen_yield_biomass`, `forage::field_harvest_biomass`), which is the one place they can be
// read without being believed twice.

/// The behavior primitives a rung recombines. Bounded enums over coded behavior, per §5 — a rung
/// that recombines existing primitives is pure config. **`movement` is the only member**, and it is
/// read: `fauna::advance_herds` dispatches a herd's movement off the rung it stands on.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
pub struct RungBehavior {
    pub movement: RungMovement,
}

/// **What the LAND must be for a rung to be placed on it** — the plant branch's twin of
/// [`RungDef::ceiling_required`], keyed on the ground rather than on the species
/// (`docs/plan_intensification_ladder.md` §2).
///
/// **THE WHOLE PLANT BRANCH IS SITE-BOUND UNTIL RUNG 4.** Rungs 1–3 (gather, Cultivate, Sow) all
/// require a **gathering site** — the curated `FoodSiteRegistry` entry — and differ only in what they
/// add on top: Cultivate adds nothing (it improves the output of a site you already work), Sow adds
/// fresh water (you may move seed, but not water). **Rung 4 (Farm) is the first rung that drops the
/// site requirement**, which is precisely what it is *for*: planting one of the things that grows on
/// fertile ground you are not already gathering from. Rung 5 (Irrigation) then relaxes the water term
/// to "fresh water, or connected to it".
///
/// **Scarcity is the point, not a side effect**: few gathering sites ⇒ *which* tile matters ⇒ a band
/// may have to **move** to eat at all, and the early game's real decision is which site to sit on.
/// That friction is the design pillar the requirement exists to create, so every dial is a lever
/// rather than a constant — and rung 4's identity is a **config edit** to this record, which is the
/// arc's config-driven thesis paying out.
///
/// `None` on a rung that may be built anywhere its source already is — i.e. every animal rung, which
/// needs no such record because a herd carries its own site with it.
#[derive(Debug, Clone, Copy, Deserialize)]
pub struct RungSiteRequirement {
    /// **The site rule**: the tile must be a curated **gathering site** (`FoodSiteRegistry`), the
    /// ground the player can actually work. `false` on rung 4 and above — that is the whole of what
    /// Farm unlocks.
    ///
    /// It is deliberately NOT "the tile has a food module": a `FoodModuleTag` sits on ~every land
    /// tile, so a module test admits nearly the whole map and would make this rule vacuous.
    pub requires_gathering_site: bool,
    /// **The fertility floor**: the tile's own human-food carrying capacity
    /// (`forage.capacity_by_biome`, via `forage::tile_forage_capacity` — the *same* number that sizes
    /// a wild patch, never a rung-specific table) must reach this for the rung to be placed there.
    /// `0` = no floor.
    ///
    /// **`0` on every rung today.** It carried rung 3's scarcity (a floor of 195, admitting only the
    /// river-deposit class) until the gathering-site rule above took that job: stacking both made Sow
    /// need a curated site that *also* landed on one of three biomes, which is scarcity twice over.
    /// It stays a live dial because rung 4 is where it earns its keep — Farm has no site rule, so
    /// fertility is the only thing standing between it and planting a glacier.
    pub min_forage_capacity: f32,
    /// **The water rule**: the tile must be on or beside **fresh** water — a river along one of its
    /// sides, fresh-water ground, or a lake/channel/marsh next door (`forage::tile_is_fresh_watered`).
    /// A salt coast is **not** water for this purpose; you do not plant a field in the sea spray.
    pub requires_fresh_water: bool,
    /// **THE DEPOSIT FLOOR — what makes *"you cannot quarry just anywhere"* true with no second
    /// mechanism** (`docs/plan_extraction.md` §5a). The tile's own capacity for **this source's
    /// material** (`extraction::tile_deposit_capacity` — the same number that seeds the source, never
    /// a rung-specific table) must reach this for the rung to be placed there.
    ///
    /// [`NO_DEPOSIT_FLOOR`] = no floor, which is every rung on every other branch and both extraction
    /// **free floors**: gathering is available wherever a scatter exists at all, and what refuses it
    /// on bare ground is the absence of a deposit, not a threshold.
    ///
    /// **`extraction:quarry` sets it in the gap the deposits table leaves between its two
    /// populations** — the smallest **finite** rock body against the largest **renewing** scatter —
    /// so the split is a capacity reading rather than a list of terrains anybody has to maintain,
    /// and a placed ore body falls on the right side of it for free.
    ///
    /// ⛔ **A THRESHOLD ABOVE A RATE-0 ROW IS A DEAD WORK SITE THAT STILL ACCEPTS A CREW**, which is
    /// what this dial shipped as: a band on such ground can only ever work the free floor, takes its
    /// `recovery_fraction` of the body once, and then reaches nothing for the rest of the game —
    /// the stock never returns and the rung that would reach deeper is refused for ever.
    /// `the_quarry_threshold_splits_the_finite_rows_from_the_renewing_ones` walks the shipped table
    /// and fails if any rate-0 row falls below the threshold, or any renewing row above it.
    ///
    /// **Absent ⇒ [`NO_DEPOSIT_FLOOR`]**, so every shipped record on the other three branches stays
    /// byte-identical — a rung that asks nothing of a deposit is not a rung with a deposit rule of
    /// zero, it is a rung that has never heard of deposits.
    #[serde(default)]
    pub min_deposit_capacity: f32,
    /// **THE BELIEF FLOOR - "a gathering ground is a tile that holds belief"** (#692). The belief
    /// standing on the tile (`BeliefRegistry::get`) must reach this for the rung to be placed there,
    /// judged through the same [`Self::refusal`] seam as every other site term. [`NO_BELIEF`] = no
    /// floor, which is every rung but a belief branch's; **absent => [`NO_BELIEF`]**, so every other
    /// shipped record stays byte-identical.
    #[serde(default)]
    pub min_belief: f32,
}

/// **ONE SIZE TIER OF AN ENCLOSED RUNG** ([`RungDef::size_tiers`]): a derived standing, read off how
/// many rings the fence has been extended to.
#[derive(Debug, Clone, Deserialize)]
pub struct SizeTier {
    /// The tier's id (`ranch`), published beside the herd so a client names the tier without a roster.
    pub id: String,
    /// What the feed and the panels call a source in this tier, capitalised.
    pub label: String,
    /// The lower-case phrase with its article ("a ranch").
    pub label_fallback: String,
    /// The fewest extension rings (`Herd::pen_radius`) the footprint must have reached. Strictly
    /// ascending across a rung's tiers and at least 1 (ring 0 is the pen itself).
    pub min_rings: u32,
    /// **How many times more head one keeper minds in this tier** - the herd's keeper load, for the
    /// WORK term of its keeping, is divided by this. The fence-mending (material) term is NOT: a
    /// fence needs mending in proportion to the herd it holds however few hands tend it.
    pub keeper_ratio_gain: f32,
    /// The lesson **keeping a source in this tier teaches**, beside the rung's own. `None` = none.
    #[serde(default)]
    pub earns_knowledge: Option<String>,
}

/// **A LESSON'S EFFECT ON THE HERDS OF THE PEOPLE THAT HOLDS IT** ([`RungDef::knowledge_gains`]).
#[derive(Debug, Clone, Deserialize)]
pub struct KnowledgeGain {
    /// The knowledge whose holder gets the gain.
    pub knowledge: String,
    /// The multiplier on the herd's managed regrowth rate `r` (on top of the per-species pen gain
    /// and capped by `husbandry_regrowth_cap`, as the pen gain is).
    pub regrowth_gain: f32,
}

/// **ONE KNOWLEDGE-KEYED SITE RULE** ([`RungDef::site_relaxations`]): the lesson, and the rule a
/// faction holding it is judged by.
#[derive(Debug, Clone, Deserialize)]
pub struct SiteRelaxation {
    /// The knowledge (a tag in `start_profile_knowledge_tags.json`) that selects this rule.
    pub knowledge: String,
    /// The rule that replaces the rung's own for a faction holding [`Self::knowledge`].
    pub site_requirement: RungSiteRequirement,
}

/// **A RUNG THAT ASKS NOTHING OF A DEPOSIT** — [`RungSiteRequirement::min_deposit_capacity`]'s
/// neutral, and the reading every plant, animal and route rung takes. Named because the predicate
/// *"does this rung care about rock at all"* is exactly the comparison against it.
pub const NO_DEPOSIT_FLOOR: f32 = 0.0;

/// **Why the land refuses a rung** — the shape of [`RungSiteRequirement::refusal`], so the *rung*
/// says what is wrong with the ground and the caller only phrases it. The fertility and water
/// failures are real and distinct (rich-but-dry upland vs. watered-but-thin scrub), and a tile can
/// fail both at once.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SiteRefusal {
    /// **Nobody gathers here** — the tile is not a curated gathering site, so no plant rung below 4
    /// can stand on it. It **supersedes** the two ground readings rather than joining them: whether
    /// such a tile is also thin or dry is moot while there is no way to work it at all, and a refusal
    /// naming three faults teaches the player two they cannot act on.
    NotGatheringSite,
    /// **THERE IS NOT ENOUGH HERE TO WORK** — the tile's deposit of this source's material falls
    /// short of the rung's [`RungSiteRequirement::min_deposit_capacity`], which on the shipped ladder
    /// means *you cannot open a quarry in a scatter of field flint*.
    ///
    /// It **supersedes** the two ground readings, exactly as [`Self::NotGatheringSite`] does and for
    /// the same reason: whether the rock you have not got is also on thin or dry ground is moot, and
    /// a refusal naming three faults teaches the player two they cannot act on. The two never
    /// collide in practice — a deposit rung asks nothing of fertility or water, and a plant rung asks
    /// nothing of rock — but the order is stated rather than left to whichever check runs first.
    NoDeposit,
    /// **THE TILE HOLDS TOO LITTLE BELIEF** - the belief standing on it falls short of the rung's
    /// [`RungSiteRequirement::min_belief`]: nobody has gathered, buried or prayed here enough for a
    /// monument. Ranked beside [`Self::NoDeposit`], ahead of the two ground readings.
    NoBelief,
    /// The ground is watered, but too thin to take a crop without fertilization.
    TooPoor,
    /// The ground is rich, but too dry to farm without irrigation.
    TooDry,
    /// Both.
    TooPoorAndTooDry,
    /// **A LESSON THE FACTION DOES NOT YET HOLD WOULD ADMIT THIS GROUND** - the rung's own rule
    /// refuses the tile, but a [`RungDef::site_relaxations`] rule the faction has not learned would
    /// not. It supersedes the ordinary refusal: the useful answer is what to LEARN, not what is
    /// wrong with the ground. A tile no lesson would admit keeps its ordinary refusal.
    NeedsLesson,
    /// **ANOTHER BAND HOLDS THIS HERD'S CORRAL IN ITS QUEUE** - a herd can be penned in one place
    /// only, so a second band may not queue the same pen. Unlike the ground refusals above this is
    /// a fact about the queue, not the land: it is raised on a herd's `enclosed` rung quote while
    /// the viewer's own bands have that climb queued, and a client lifts it for the one band that
    /// holds the entry.
    PenTaken,
}

impl SiteRefusal {
    /// Stable wire/config key (`ForagePatchState.sowSiteRefusal`) — the `EcologyPhase::as_str`
    /// convention: the live enum stays serde-free and crosses as a string, so a future refusal is a
    /// new key rather than a schema change. **"" is not a variant** — the empty string is the wire's
    /// "this ground takes seed", i.e. `Option::None`.
    pub fn as_str(self) -> &'static str {
        match self {
            SiteRefusal::NotGatheringSite => "not_gathering_site",
            SiteRefusal::NoDeposit => "no_deposit",
            SiteRefusal::NoBelief => "no_belief",
            SiteRefusal::TooPoor => "too_poor",
            SiteRefusal::TooDry => "too_dry",
            SiteRefusal::TooPoorAndTooDry => "too_poor_and_too_dry",
            SiteRefusal::NeedsLesson => "needs_lesson",
            SiteRefusal::PenTaken => "pen_taken",
        }
    }
}

/// The wire key for **"the land takes seed"** — the empty `sowSiteRefusal`, the `Option::None` of
/// [`SiteRefusal::as_str`]. Named because both the capture and its tests state it, and "" is exactly
/// the kind of literal that means nothing at a call site.
pub const SITE_ACCEPTED: &str = "";

impl SizeTier {
    /// **THE TIER'S OWN EARN SEAM** - [`RungDef::knowledge_accrual`] for the lesson a tier teaches:
    /// `(discovery id, ledger credit)` at the pace `floor` earns, `None` for a tier that teaches
    /// nothing, an ineligible turn, or a floor that earns no practice.
    pub fn knowledge_accrual(
        &self,
        floor: f32,
        eligible: bool,
        knowledge: &LadderKnowledge,
    ) -> Option<(u32, f32)> {
        if !eligible {
            return None;
        }
        let practice = knowledge.learn_rate * learn_multiplier(floor);
        if practice <= 0.0 {
            return None;
        }
        let name = self.earns_knowledge.as_deref()?;
        let amount = knowledge
            .ledger_credit(name, practice)
            .expect("validate requires a lesson cost for every knowledge a tier teaches");
        discovery_id_for(name).map(|lesson| (lesson, amount))
    }
}

impl RungSiteRequirement {
    /// **THE site seam** — the twin of [`RungDef::build_accrual`]: the rung states the rule, the
    /// caller supplies the two readings it judges and phrases the answer. Pure (no ECS, no config
    /// lookup), so the `sow` command's rejection and the labor arm's placement gate resolve the *same*
    /// rule and can never drift into disagreeing about which ground is farmable.
    ///
    /// `None` = the land permits it.
    ///
    /// **The gathering-site and deposit tests short-circuit** — see
    /// [`SiteRefusal::NotGatheringSite`] and [`SiteRefusal::NoDeposit`].
    ///
    /// `deposit_capacity` is the tile's capacity for **this source's own material**
    /// (`extraction::tile_deposit_capacity`), and is [`NO_DEPOSIT_FLOOR`] for a caller with no
    /// deposit in play — which is every plant and animal caller, all of whose rungs leave
    /// [`Self::min_deposit_capacity`] at its neutral, so the term cannot refuse them.
    pub fn refusal(
        &self,
        gathering_site: bool,
        forage_capacity: f32,
        fresh_water: bool,
        deposit_capacity: f32,
        belief: f32,
    ) -> Option<SiteRefusal> {
        if self.requires_gathering_site && !gathering_site {
            return Some(SiteRefusal::NotGatheringSite);
        }
        if deposit_capacity < self.min_deposit_capacity {
            return Some(SiteRefusal::NoDeposit);
        }
        if belief < self.min_belief {
            return Some(SiteRefusal::NoBelief);
        }
        let too_poor = forage_capacity < self.min_forage_capacity;
        let too_dry = self.requires_fresh_water && !fresh_water;
        match (too_poor, too_dry) {
            (false, false) => None,
            (true, false) => Some(SiteRefusal::TooPoor),
            (false, true) => Some(SiteRefusal::TooDry),
            (true, true) => Some(SiteRefusal::TooPoorAndTooDry),
        }
    }
}

/// The **per-source build meter** dials of one rung: what it costs to climb it, in labor and in
/// materials.
///
/// # ⛔ NOT `Copy`, and that is [`Self::materials`]'s doing
///
/// A `BTreeMap` field cannot be `Copy`, and the material pile is not an optional extra a derive may
/// veto: work was never the whole price of a rung (`docs/plan_standing_upkeep.md` §2.7), so the pile
/// belongs beside [`Self::work_cost`] and the `Copy` bound goes.
#[derive(Debug, Clone, Deserialize)]
pub struct RungBuild {
    /// **WHAT THIS RUNG COSTS, IN WORK UNITS** — the fixed size of the job
    /// (`docs/plan_unit_costed_work.md` §1). One unit is one worker-turn at the food peak with no
    /// gear ([`PER_WORKER_OUTPUT`]), so `50` reads as *"fifty bare worker-turns"* and the number
    /// needs no second dial to interpret. **Turns are the OUTPUT**: `work_cost / (workers × output)`
    /// is how long it takes, and that falls as the faction puts more hands or better tools on the
    /// same fixed job.
    ///
    /// **NOTHING SHRINKS IT** (`docs/plan_standing_upkeep.md` §4.8). A kit raises the *worker*
    /// ([`build_work_per_worker_turn`]); this is the pile, and the pile is the same for a crew
    /// holding the best tool on the roster as for one holding nothing.
    ///
    /// It replaced a `progress_per_turn` rate against a normalized `1.0` meter, under which every
    /// improvement on both webs was literally the same 25-turn job and a rung could only become
    /// *bigger* by declaring the crew *worse*. Validated finite and `> 0` — a zero would silently
    /// make the rung free.
    pub work_cost: f32,
    /// **HOW MANY HANDS CAN WORK THIS RUNG AT ONCE** (`docs/plan_labor_at_scale.md` → "Builds join the
    /// site's crew"). A farm takes up to four sowers; a build never takes more, however much work is
    /// left, so a big job is a long one rather than a crowd. Required on every rung with a `build`
    /// block — there is no default, because a cap nobody chose is a number nobody can find the dial
    /// for. Validated `> 0`: a zero would make the rung unbuildable while reading like a live dial.
    pub max_builders: u32,
    /// **The neglect GRACE — the UN-WORKED-BUILD trigger, which is now the ANIMAL branch's alone.**
    /// How many consecutive turns a source may go un-worked before this rung's neglect penalty
    /// starts. The penalty applies only while the source's `neglect_turns` counter is **strictly
    /// greater** than this, so `0` restores the old no-grace behaviour and `n` forgives exactly `n`
    /// unworked turns. An animal rung sheds animals over its labor capacity
    /// (`fauna::advance_husbandry`); the rung the source stands on owns the number, which is the
    /// point of it being per-rung — *a fence stands for years*, so `animal:pastoral` and `animal:pen`
    /// want different answers.
    ///
    /// **`None` = this rung's neglect is not counted in un-worked turns**, which is the whole plant
    /// branch: a plant rung's penalty is its **upkeep shortfall**
    /// (`docs/plan_standing_upkeep.md` §2.4), so its grace is [`RungUpkeep::grace_turns`] and a
    /// second number here would be a dial nothing reads. Absent states that, exactly as the retired
    /// `decay_fraction_per_turn` did — a parked value reads like a live dial.
    ///
    /// Validated when present: `< work_cost / PER_WORKER_OUTPUT` — the grace may not outlast the
    /// build itself. A longer grace makes neglect free over the whole span it took to raise the rung,
    /// which is how a penalty evaporates silently (the `site_requirement`-that-requires-nothing
    /// failure, in the time axis).
    #[serde(default)]
    pub grace_turns: Option<u32>,
    /// **THE MATERIAL PILE — what raising this rung SWALLOWS**, by material id, in that material's
    /// own units (`docs/plan_standing_upkeep.md` §2.7). A fence panel goes into the ground and stays
    /// there; work is never the whole price.
    ///
    /// **It tracks the position exactly as [`Self::work_cost`] does** — the pile is drawn **in
    /// proportion to the work banked**, not on completion, so a rung 30% raised has swallowed 30% of
    /// every amount named here ([`RungDef::build_material_draw`]).
    ///
    /// **ABSENT ⇒ EMPTY, and an empty map and a missing key mean the same thing.** The overwhelming
    /// majority of rungs declare no material at all, which is a statement rather than an omission —
    /// there is no `null` spelling and no parked `0.0`. Every declared amount is validated finite and
    /// `> 0` for the reason every rate on this record is: a `0.0` reads like a live dial while
    /// meaning *"none"*, and the config already says *"none"* by saying nothing.
    ///
    /// A `BTreeMap` so the draw order — and therefore any published bill — is stable.
    #[serde(default)]
    pub materials: BTreeMap<String, f32>,

    /// **WHICH CHARACTERISTIC AXIS COUNTS A MATERIAL** — material id → axis name. A material named here
    /// is owed and drawn in *standard panels*: one unit of reading `r` covers
    /// `max(r, floor_reading) / standard_reading` panels of the amount in [`Self::materials`]
    /// ([`MaterialCounting`]). **ABSENT ⇒ a plain count**, one unit per unit, so a rung that names
    /// nothing here plays exactly as before. Validated against the materials table (the id must be
    /// one this block's `materials` names and the axis one the material declares).
    #[serde(default)]
    pub counts_by: BTreeMap<String, String>,
}

// **RETIRED: `RungBuild::decay_fraction_per_turn`** — the fraction of a rung's own cost bled per turn
// nobody worked the source (`0.01` on both plant rungs, `null` on both animal ones).
//
// **SHORTFALL IS THE DECAY** (`docs/plan_standing_upkeep.md` §2.4): what an improvement loses is
// exactly the work nobody supplied toward its [`RungUpkeep`], so a second dial saying *how fast it
// forgets* is a second answer to a question the upkeep already answers. Two numbers described one
// mechanic, and they could disagree — a rung could bleed faster than its own upkeep cost to hold,
// which is a source you are better off abandoning than keeping. [`RungDef::build_decay`] went with
// it; the plant branch's two call sites now read [`RungDef::upkeep_decay`].

// **RETIRED: `RungBuild::crew_needed`** — a per-rung staffing *floor* on the source's published
// `workers_needed`.
//
// It existed because a source's worker cap was inverted out of its **take**, and a crew building
// paid a dipped take, so committing to a 25-turn Cultivate made the panel ask for *one* forager
// where the same wild patch asks for two. **The player states each activity's crew now**
// (`docs/plan_standing_upkeep.md` §2.2): there is no blended head count left for a floor to raise,
// and `workers_needed` is answered per activity from the work model — hands to meet the upkeep,
// hands to haul the offer. A rung-level constant would be a number nothing reads.

/// **What SCALES a rung's standing upkeep** — the bounded coded set
/// `docs/plan_standing_upkeep.md` §2.6 calls for, and the same "config over coded primitives" idiom
/// [`RungBehavior`] already uses for `movement`.
///
/// An upkeep cannot be a flat per-rung number, because what makes a thing expensive to *hold* differs
/// by what it is: a pen scales with the herd it holds, a farm with the area it works, a route with
/// its length and the terrain it crosses. So a rung declares a **rate** plus **what scales it**,
/// chosen from here — adding a primitive is coding one thing once, after which using it is a config
/// edit.
///
/// ⛔ **ONE PRIMITIVE WITH A PER-BRANCH READING, AND THE SECOND VARIANT RETIRED INTO IT.** §4.11's
/// stated preference — *"one primitive with a per-branch reading beat a second variant"* — and the
/// route branch is what tested it. `RouteSpan` existed to express a road's `length × terrain`; with a
/// road a **per-tile** improvement there is no length term left, and what remains is the same shape
/// the plant web already reads: one tile's own ground. Both arms of `factor` were the same
/// expression, so the variant was a second name for one measure.
///
/// The **other** retired variant was `flat`, the rate as declared: it survived only on the two plant
/// rungs, on the reading that "a patch is one tile, so there is no count for the rate to ride", and
/// that reading was wrong — a tile's own `K` *is* the count.
///
/// The `scaled_by` key stays in the config: it is what a future primitive that genuinely reads a
/// different quantity would be declared through, and a rung stating its measure is what makes the
/// rung-monotonicity check's *"compare only adjacent rungs sharing a `scaled_by`"* meaningful.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UpkeepScale {
    /// **× THE IMPROVEMENT'S OWN LOAD READING, in whatever unit the rung quotes its rate in — one
    /// primitive, THREE branch readings.** The
    /// animal rungs quote **per keeper-load** — `head count / animals_per_herder` — which is what
    /// lets one rate say *a shepherd minds 300 sheep and a cowherd 80 cattle*: the species owns the
    /// ratio, the rung owns the rate. The plant rungs quote **per tender-load** — the tile's own `K`
    /// over `cultivation.capacity_per_tender` — which is what makes rich ground dearer to hold than
    /// thin ground. Linear in the source either way, which is the pen's shape: twice the animals,
    /// twice the keeping.
    ///
    /// **It is deliberately NOT "head count".** A per-*head* rate would say "one keeper per 100 fowl
    /// but one per 2 boar" and invent a 45-herder steppe megaherd that is a pure artifact of the
    /// unit — the measurement error `animals_per_herder` exists to prevent, restated one level up.
    /// **The ROUTE branch's reading is the tile's own ground** — `infrastructure_cost × remoteness`
    /// (`routes::road_upkeep_measure`), which is why a mountain road is dear to hold and a valley
    /// road is cheap, and why a road far from the band that keeps it costs more than the same road
    /// beside it. It is the plant web's shape exactly, with `infrastructure_cost` where `K` is.
    ///
    /// The caller supplies the reading (`fauna::herd_keeper_loads` / `forage::patch_tender_loads` /
    /// `routes::road_upkeep_measure`), so each web's own ratio is folded in before the ladder ever
    /// sees it and there is still exactly one definition of each.
    SourceLoad,
}

impl UpkeepScale {
    /// Stable config key, used in validation messages — the `BranchId::as_str` convention.
    pub fn as_str(self) -> &'static str {
        match self {
            UpkeepScale::SourceLoad => "source_load",
        }
    }

    /// **The scale term this primitive reads**, given the improvement's own measure. Floored at
    /// zero, so an improvement presenting nothing owes nothing.
    pub fn factor(self, source_measure: f32) -> f32 {
        match self {
            UpkeepScale::SourceLoad => source_measure.max(0.0),
        }
    }
}

/// **WHAT IT COSTS TO HOLD THIS RUNG** — the *rate* half of the ladder, beside `build`'s *pile*
/// (`docs/plan_standing_upkeep.md` §2.1). Both are in work units; the build is a fixed job you finish
/// once, this is work you must supply **every turn** or the improvement slides back down.
///
/// **`upkeep: null` means this rung has no standing cost** — the two **wild** rungs on the shipped
/// ladder, where there is nothing built to hold. The whole block is optional for the same reason
/// the retired `RungBuild::decay_fraction_per_turn` was: a parked `0` says "no upkeep" while
/// reading like a live dial, so the config states the absence by being absent.
/// **⛔ NOT `Copy`** — [`Self::materials`] is a map, exactly as [`RungBuild::materials`] is; that
/// record's own note carries the reasoning.
#[derive(Debug, Clone, Deserialize)]
pub struct RungUpkeep {
    /// **THE STANDING DEMAND, IN WORK UNITS PER TURN**, before [`Self::scaled_by`] scales it. One
    /// unit is one worker-turn at the food peak with no gear ([`PER_WORKER_OUTPUT`]) — the same
    /// currency [`RungBuild::work_cost`] is quoted in, deliberately, so *"what does it cost to hold
    /// this"* has one answer in one unit whichever rung is asked.
    ///
    /// Validated finite and `> 0` when the block is present. A parked `0` is rejected for exactly the
    /// reason a parked `decay_fraction_per_turn: 0` is: it means *"no upkeep"* while reading like a
    /// live dial, and the config already has a way to say that — `upkeep: null`.
    pub work_per_turn: f32,
    /// **What multiplies the rate** ([`UpkeepScale`]) — the generic piece, so a rung that recombines
    /// existing primitives is pure config.
    pub scaled_by: UpkeepScale,
    /// **WHAT AN UNMET DEMAND DOES TO THIS RUNG'S METER** ([`RungMeterDecay`]) — the rate it rots at
    /// and the point below which the rung is revoked.
    ///
    /// **`null` means this rung's penalty is not a meter bleed**, which is both animal rungs: an
    /// under-kept flock **sheds animals** at the husbandry config's own
    /// `pen_escape_fraction` / `pastoral_escape_fraction`, and a second rate here would be a
    /// duplicate of those — two numbers for one mechanic, free to disagree. The shortfall *fraction*
    /// is shared ([`upkeep_shortfall_fraction`]); only the rate each web applies it at differs.
    #[serde(default)]
    pub meter_decay: Option<RungMeterDecay>,
    /// **The upkeep GRACE** — consecutive turns of shortfall forgiven before decay begins. Exactly
    /// [`RungBuild::grace_turns`]'s meaning, on the upkeep's own trigger: the penalty applies while
    /// the source's shortfall counter is **strictly greater** than this.
    ///
    /// It is the rung's own number rather than a reading of the build's because the two answer
    /// different questions — *how long may a build sit un-worked* and *how long may a standing cost go
    /// unpaid* — and a rung is free to be forgiving about one and strict about the other.
    pub grace_turns: u32,
    /// **THE MATERIAL RATE — what HOLDING this rung swallows every turn**, by material id
    /// (`docs/plan_standing_upkeep.md` §2.7). A road washes out and wants stone; a fence frays and
    /// wants hurdles. The work half of the same bill is [`Self::work_per_turn`].
    ///
    /// **It reads the SAME [`Self::scaled_by`] the work term does** — one rule, two currencies. A pen
    /// holding twice the herd mends twice the fence, exactly as it takes twice the hands
    /// ([`RungDef::upkeep_material_demand`]), and it interpolates over the source's standing like
    /// every other rung quantity.
    ///
    /// **ABSENT ⇒ EMPTY**, on [`RungBuild::materials`]'s own terms: no `null` spelling, no parked
    /// `0.0`, every declared amount validated finite and `> 0`, and — like `work_per_turn` — at least
    /// the rung below's for each id, since the demand interpolates as a delta and a negative delta is
    /// a rung that is *cheaper* half-raised than the finished rung under it.
    #[serde(default)]
    pub materials: BTreeMap<String, f32>,

    /// **WHICH CHARACTERISTIC AXIS COUNTS A MATERIAL** — material id → axis name. A material named here
    /// is owed and drawn in *standard panels*: one unit of reading `r` covers
    /// `max(r, floor_reading) / standard_reading` panels of the amount in [`Self::materials`]
    /// ([`MaterialCounting`]). **ABSENT ⇒ a plain count**, one unit per unit, so a rung that names
    /// nothing here plays exactly as before. Validated against the materials table (the id must be
    /// one this block's `materials` names and the axis one the material declares).
    #[serde(default)]
    pub counts_by: BTreeMap<String, String>,
}

/// **WHAT AN UNMET DEMAND COSTS A RUNG WHOSE PENALTY IS A METER BLEED** — the third and fourth
/// dials of the standing upkeep, beside the demand and the grace
/// (`docs/plan_standing_upkeep.md` §2.4).
///
/// # THE RATE IS NOT THE DEMAND
///
/// *Shortfall was the decay*: a patch short by `0.75` work lost `0.75` off its meter. That welded
/// **how much work holding this wants** to **how fast it rots when you stop**, so the demand could
/// never be retuned — raising it made the improvement rot faster in exact proportion, and lowering
/// it made neglect cheaper. Splitting them is what lets `plant:farm` ask for four hands a turn and
/// still rot at the three-quarters of a work unit it always rotted at.
///
/// # ⛔ AND `retain_fraction` IS **DELETED**, NOT RETUNED
///
/// It was a *threshold*: a stamped bar below a rung's own cost, at which the rung was revoked, added
/// because a completed meter sits exactly at its cost and the first bleed of any size therefore took
/// the rung away. **The one-position ladder removes the cliff it was patching**
/// (`docs/plan_standing_upkeep.md` §2.8/§4.10): a rung is achieved at `position >= its top` and lost
/// the moment it dips below, and there is no bar — **which is safe only because the payout now
/// interpolates.** A patch at 49.99 of the tended rung's 50 pays 99.98% of a tended patch, so the
/// predicate flipping there is no longer a value cliff; it only changes which job the next-rung offer
/// names. Do not re-add a bar without first re-adding the cliff.
#[derive(Debug, Clone, Copy, Deserialize)]
pub struct RungMeterDecay {
    /// **WHAT A WHOLLY UNMAINTAINED RUNG LOSES EVERY TURN**, in work units — the rate the shortfall
    /// fraction scales. A rung staffed at half its demand loses half this.
    ///
    /// Validated finite and `> 0`: a rate of zero says *"this rung never rots"*, which the config
    /// already says by declaring no `meter_decay` at all.
    pub per_turn: f32,
}

/// **WHETHER A RUNG IS WORTH ANYTHING BEFORE IT IS FINISHED** — a bounded coded primitive on the
/// `behavior` idiom, and the one dial [`RungStanding::credit`] reads
/// (`docs/plan_standing_upkeep.md` §2.8/§4.10).
///
/// It is a property of the **rung**, not of any one shipped record: a rung is all-or-nothing when
/// the thing it buys does not exist until it is whole, and the config states which of its rungs are
/// like that. Nothing in the engine may ask *"is this the pen rung"*.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RungPartialCredit {
    /// **The rung's benefit and cost accrue smoothly as its meter fills** — a source half-way up it
    /// pays half the step's extra and owes half the step's extra. **The default**, which is why an
    /// absent `partial_credit` key means this: smoothing is what the arc is for, and the exception
    /// has to be argued for in the config rather than fallen into.
    #[default]
    Continuous,
    /// **All-or-nothing: the rung pays and costs exactly the rung below until its meter is full.**
    /// [`RungStanding::at`] reports [`NO_RUNG_CREDIT`] for it at every position short of full, so no
    /// consumer of a standing ever learns that this rung is different.
    OnCompletion,
}

/// **One rung of one ladder** — the record §5 promises: the links and the dials, no logic.
#[derive(Debug, Clone, Deserialize)]
pub struct RungDef {
    /// Rung name, unique within its branch (`wild`, `tended`, `pastoral`, `pen`, …).
    pub id: String,
    /// Which branch this rung belongs to — a config identity, whose [`SourceKind`] is
    /// [`LadderConfig::source_kind`].
    pub branch: BranchId,
    /// Position on its branch's ladder, `1` = the wild source. Unique within the branch; the ladder
    /// is strictly sequential (see `requires_rung`).
    pub order: u32,
    /// The a build verb whose verb fills this rung's build meter. `None` = **this rung is not
    /// driven by a verb today** — the engine skips it (both wild rungs, which are nothing to build).
    pub verb: Option<String>,
    /// The knowledge a faction must hold before it may select `verb`. `None` = ungated today.
    pub unlock_knowledge: Option<String>,
    /// The knowledge **practising this rung** teaches the faction (§4 — "practice rung N unlocks rung
    /// N+1"). `None` = this rung teaches nothing today.
    pub earns_knowledge: Option<String>,
    /// **The rung directly below this one on the ladder** — a statement about the ladder's *shape*,
    /// asserted by [`LadderConfig::validate_sequence`] (same branch, `order - 1`; `None` iff
    /// `order == 1`). It is what makes the ladder a sequence rather than a bag of rungs.
    ///
    /// **It is deliberately NOT a per-source precondition, and nothing reads it as one.** Whether
    /// *this* source may start *this* rung is a coded gate the rung's own verb owns (`corral` refuses
    /// a herd that isn't pastoral; `cultivate` refuses a patch that is already tended), because the
    /// rule genuinely differs per branch: `Corral` needs a herd you already tamed, while **`Sow`
    /// needs no prior *patch*** — it places a source on a tile that grew none, so it starts from
    /// ground rather than from a source. Both facts are true at once: `plant:farm` still sits
    /// directly above `plant:tended` on the ladder, and sowing an unpatched tile skips no *step of
    /// the ladder*.
    ///
    /// **§2's "seed travels, so rung 3 can create a source where none existed" was reversed by the
    /// gathering-site arc** and now belongs to rung 4 (Farm). Rung 3 may still sow a tile carrying no
    /// patch, but only a tile its people already **gather** — see
    /// [`RungSiteRequirement::requires_gathering_site`]. That is a `site_requirement` fact, not a
    /// `requires_rung` one, which is exactly why the two fields stay separate.
    pub requires_rung: Option<String>,
    /// The per-species `husbandry_ceiling` a herd needs to reach this rung (Grazing 2d-δ). Animal
    /// branch only — a plant has no species ceiling.
    pub ceiling_required: Option<RungId>,
    /// **What the LAND must be** for this rung to be placed on a tile ([`RungSiteRequirement`]) — the
    /// plant twin of `ceiling_required`, keyed on the ground instead of the species. `None` = the rung
    /// asks nothing of the site.
    ///
    /// **Today that is the animal rungs only: all three plant rungs state one**, each requiring a
    /// gathering site (`every_plant_rung_is_bound_to_a_gathering_site` asserts it). It used to read
    /// "every rung but `plant:farm`" — the gathering-site arc pushed the requirement down the whole
    /// plant branch, so a new plant rung without a `site_requirement` is now the anomaly rather than
    /// the norm. **Rung 4 (Farm) differs from rungs 1–3, not from rung 3 alone**: it is the first to
    /// set `requires_gathering_site: false`, and puts a fertility floor back in its place.
    pub site_requirement: Option<RungSiteRequirement>,
    /// **LESSONS THAT LOOSEN THIS RUNG'S SITE RULE** - each names a knowledge and the rule a faction
    /// that holds it is judged by instead of [`Self::site_requirement`]. **The effective rule for a
    /// faction is the LAST listed relaxation whose knowledge it holds**, else the rung's own
    /// ([`Self::effective_site_requirement`]); every gate resolves it through the one
    /// `forage::rung_site_refusal` seam, which therefore needs the acting faction. Empty = the rung's
    /// rule is the same for everyone. Knowledge names are validated at load like `unlock_knowledge`.
    ///
    /// This is how "Worked Land opens fertile ground that is not a gathering site" is config: the
    /// plant branch ends at the Farm, and the lesson - not another step - widens where it may stand.
    #[serde(default)]
    pub site_relaxations: Vec<SiteRelaxation>,
    /// **SIZE TIERS OF AN `enclosed` RUNG** - derived standings of a source that holds the rung, read
    /// off the footprint (`rings`) and never built as a rung of their own. The highest tier whose
    /// `min_rings` the footprint meets applies ([`Self::size_tier_for`]). A tier may loosen the
    /// keeping (`keeper_ratio_gain`) and teach a lesson of its own (`earns_knowledge`); the rung's
    /// own lesson keeps being taught beside it. Enclosed rungs only (refused at load elsewhere).
    #[serde(default)]
    pub size_tiers: Vec<SizeTier>,
    /// **WHAT KNOWING A LESSON DOES TO A SOURCE THAT HOLDS THIS RUNG OR HIGHER** - each entry names a
    /// knowledge and the multiplier its holder's herds' managed regrowth rate takes on top of the
    /// per-species pen gain ([`KnowledgeGain`]). Herd rungs only. Empty = none.
    #[serde(default)]
    pub knowledge_gains: Vec<KnowledgeGain>,
    /// The build meter's dials, or `None` for a rung with nothing to build.
    pub build: Option<RungBuild>,
    /// **WHETHER THIS RUNG IS WORTH ANYTHING BEFORE IT IS FINISHED** ([`RungPartialCredit`]).
    /// **`None` = absent = [`RungPartialCredit::Continuous`]**, read through
    /// [`RungDef::partial_credit_mode`] — the `Option` is kept so `validate` can tell *"the config
    /// said continuous"* from *"the config said nothing"*, which is what lets it reject the key on a
    /// rung there is nothing to be partial about.
    ///
    /// `on_completion` must therefore be an **explicit statement**: it is the exception, and a rung
    /// that falls into it by silence is one nobody chose.
    #[serde(default)]
    pub partial_credit: Option<RungPartialCredit>,
    /// **What it costs to HOLD this rung, per turn** ([`RungUpkeep`]). `None` = this rung has no
    /// standing cost — the two **wild** rungs, and only those: all four managed rungs declare one.
    #[serde(default)]
    pub upkeep: Option<RungUpkeep>,
    /// The coded primitives this rung recombines ([`RungBehavior`] — `movement`, which
    /// `fauna::advance_herds` reads).
    pub behavior: RungBehavior,
    /// **WHAT THIS RUNG BUYS**, on the route branch ([`RungRoutePayoff`]).
    ///
    /// **`Some` on every `route` rung and `None` on every other**, enforced at load — the payoff is
    /// meaningless on a patch or a herd, and a route rung without one would be a rung that costs and
    /// gives nothing, which is the *"a tax, not a ladder"* failure this branch exists to avoid.
    #[serde(default)]
    pub route_payoff: Option<RungRoutePayoff>,
    /// **WHAT THIS RUNG BUYS**, on the two extraction branches ([`RungExtractionPayoff`]).
    ///
    /// **`Some` on every `forestry` and `extraction` rung and `None` on every other**, enforced at
    /// load for [`Self::route_payoff`]'s reason — a rung that costs and gives nothing is a tax
    /// rather than a ladder, and a key that parses and does nothing reads as the seam that would
    /// carry a fix.
    ///
    /// ⛔ **ONE BLOCK SERVES BOTH BRANCHES, AND THERE IS DELIBERATELY NO BRANCH CHECK ANYWHERE**
    /// (`docs/plan_extraction.md` §4c) — see the type's own doc.
    #[serde(default)]
    pub extraction_payoff: Option<RungExtractionPayoff>,
    /// **WHAT A SOURCE STANDING HERE *IS*** — the [`RungTrait`]s a source holding this rung carries,
    /// stamped onto its [`RungStanding`] so `is_cultivated` / `is_field` / `is_domesticated` /
    /// `is_corralled` read a property instead of a rung's name. Absent ⇒ none (every wild rung).
    #[serde(default)]
    pub traits: Vec<RungTrait>,
    /// **WHICH MEASURE OF THE SOURCE THIS RUNG'S PRICE IS MULTIPLIED BY** ([`CostScale`]). Absent ⇒
    /// [`CostScale::Unscaled`]. Validated against the branch's [`SourceKind`]: a scale whose measure
    /// the kind does not have would price every source at the unscaled cost without saying so.
    #[serde(default)]
    pub cost_scale: CostScale,
    /// **WHETHER FINISHING THIS RUNG'S BUILD COUNTS AS DIRECTED WORK THAT SUCCEEDED** - the band
    /// that raises it adds `practice_per_directed_build` to its leadership practice
    /// (`crate::leadership`). A flag on the rung rather than a test of its identity, so which
    /// builds teach a band to follow a chief is config. Absent = `false`.
    #[serde(default)]
    pub directed_work: bool,
    /// **THE RUNG'S GATE WANTS ROOM TO WORK** — something must stand above the crew's floor
    /// (`systems::labor::crew_is_working_the_source`) for the build to bank. The Cultivate and Tame
    /// gates carry it; Sow and Corral deliberately do not (bare ground stands below every floor, and
    /// a fence goes up around a flock already drawn down to its keeper's floor).
    #[serde(default)]
    pub requires_work_room: bool,
    /// **THE RUNG'S GATE WANTS A CROP** — the source must have a committed species, or the selection
    /// must resolve to one that climbs here. A patch with nothing sowable on it has nothing to raise.
    #[serde(default)]
    pub requires_crop: bool,
    /// **THE RUNG'S GATE WANTS THE RUNG BELOW HELD** — the source must already stand on the rung
    /// directly beneath (`Corral` demands a herd you already tamed). The ladder's *shape* is
    /// `requires_rung`; this is the per-source precondition `requires_rung` deliberately is not.
    #[serde(default)]
    pub requires_held_rung_below: bool,
    /// **THE RUNG'S GATE REFUSES A SOURCE ANOTHER PEOPLE HOLD** — the owner (or, on a road, the
    /// keeper) must be the faction raising it, or nobody.
    #[serde(default)]
    pub requires_ownership: bool,
    /// **RAISING THIS RUNG CAN CREATE THE SOURCE** — a Sow on a gathering site that carries no patch
    /// places one. Without it the verb refuses ground with nothing on it.
    #[serde(default)]
    pub places_source: bool,
    /// **WHAT THE FEED CALLS A SOURCE STANDING ON THIS RUNG**, capitalised to lead a line — the
    /// subject of a slip or a loss (`Field at (44, 24) is slipping — 94%`).
    pub label: String,
    /// **WHICH FEED CHANNEL THIS RUNG'S EVENTS RIDE** - a `CommandEventKind` token, so a rung's whole
    /// life (the command, the completion, the decay) reads on one line. It lives on the RUNG and not
    /// on the branch because a branch can run several channels: plant rides `cultivate` and `sow`,
    /// animal `tame` and `corral`. **Required on every rung with a `build`** (a rung that can be
    /// raised or lost has events to put somewhere) and refused on one without, and validated at load
    /// against the channels a rung may ride ([`RUNG_FEED_CHANNELS`]).
    #[serde(default)]
    pub feed_channel: Option<String>,
    /// **THE FEED LINE A COMPLETED BUILD OF THIS RUNG POSTS**, with `{x}` / `{y}` (the source's tile),
    /// `{species}` (a herd's species) and `{id}` (a herd's id) filled in - `Cultivated patch at ({x},
    /// {y})`, `Tamed the {species} herd`. Required on a patch or herd rung with a `build` (the two
    /// kinds whose completion the build arms announce); `RungDef::completion_line` fills it.
    #[serde(default)]
    pub completed_line: Option<String>,
    /// **WHAT A LOSS LEAVES BEHIND, IN THE FEED'S WORDS** — the rung a source falls *back to*
    /// (`… lost — back to a tended patch`). The article is part of the config: "a tended patch" but
    /// "wild ground", and no rule derives one from the other.
    pub label_fallback: String,
    /// **THE PHRASE A CHIEF'S BUILD PROPOSAL NAMES THIS RUNG BY** - "dig a storage pit", "build a
    /// drying rack" ([`crate::chief_proposals`]). Absent: the verb and the rung's `label_fallback`.
    #[serde(default)]
    pub proposal_phrase: Option<String>,
}

/// **WHAT AN EXTRACTION OR FORESTRY RUNG BUYS** (`docs/plan_extraction.md` §4c), on
/// [`RungRoutePayoff`]'s precedent. All three terms interpolate on the source's ladder position, the
/// general rule (`docs/plan_standing_upkeep.md` §2.8) — a rate is a payout and blends, where a
/// classifier's cut points step (`fauna.rs`'s `herd_ecology`).
///
/// # ⛔ ONE BLOCK FOR BOTH BRANCHES, AND THAT IS WHAT MAKES THE ZERO HOLD BY ARITHMETIC
///
/// A **forestry** rung raises [`Self::regrowth_multiplier`] and leaves [`Self::recovery_fraction`]
/// at its ceiling; an **extraction** rung raises the recovery and leaves the multiplier at
/// [`REGROWTH_UNCHANGED`]. There is no second block and no branch check, because the multiplier
/// scales *the deposit's own* rate and rock's rate is `0`: `0 × anything` is still `0`, so
/// **stone's rate is zero** survives as arithmetic rather than as a rule someone has to remember.
/// A branch-keyed payoff would have made that rule breakable by a config edit.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct RungExtractionPayoff {
    /// **WHAT ONE WORKER TAKES IN A TURN, in the deposit's material's own units**, before the
    /// reachable stock caps it.
    ///
    /// **The free floor's value is a real bare-handed rate, not a zero** — `materials.json`'s
    /// `hand_working` argument, one account over: a zero would be a refusal branch the sim does not
    /// have, and the whole material economy bootstraps through these two rungs (a felling kit wants a
    /// haft, a haft is wood, and wood comes from felling — §4d). Validated finite and `> 0`.
    pub yield_per_worker_turn: f32,
    /// **HOW MUCH OF THE DEPOSIT THIS RUNG CAN EVER REACH**, `0.0..=1.0`. It is the fauna escapement
    /// floor upside down: `floor = (1 − recovery_fraction) × capacity`, and a rung **lowers** the
    /// floor rather than raising a ceiling.
    ///
    /// ⛔ **THIS IS THE §6 FLOOR TRAP'S SAFE DIRECTION, AND IT IS SAFE ONLY BECAUSE CAPACITY IS
    /// FIXED.** A rung that raised `capacity` would drag the floor up under a working already
    /// standing on it — the trap that made a Tame begun on its floor uncompletable at any crew size.
    /// Capacity comes from the terrain table and nothing else
    /// (`extraction_config::DepositTerrain::capacity`), so the floor can only ever move down.
    ///
    /// [`WHOLE_DEPOSIT_REACHED`] is the ceiling and is what every **forestry** rung declares: a wood
    /// can be cut to nothing, which is exactly what makes over-cutting possible.
    pub recovery_fraction: f32,
    /// **WHAT THIS RUNG MULTIPLIES THE DEPOSIT'S OWN `regrowth_rate` BY.**
    /// [`REGROWTH_UNCHANGED`] = no help, which is what every **extraction** rung declares.
    ///
    /// Validated finite and `>= REGROWTH_UNCHANGED`: below it a rung would make the ground renew
    /// *worse* than leaving it alone, which is not a rung on either of these ladders.
    pub regrowth_multiplier: f32,
}

/// **A RUNG THAT LEAVES THE GROUND'S OWN RENEWAL ALONE** —
/// [`RungExtractionPayoff::regrowth_multiplier`]'s neutral and its floor.
pub const REGROWTH_UNCHANGED: f32 = 1.0;
/// **A RUNG THAT CAN TAKE THE WHOLE DEPOSIT** — [`RungExtractionPayoff::recovery_fraction`]'s
/// ceiling, and the forestry branch's live reading rather than a parked dial: a wood you can cut to
/// nothing is the point of the renewable half.
pub const WHOLE_DEPOSIT_REACHED: f32 = 1.0;
/// **A RUNG THAT REACHES NONE OF IT** — the recovery fraction's floor. Never shipped (a rung that
/// reaches nothing is not a rung), but it is the bottom of the interval the dial is bounded to.
pub const NO_DEPOSIT_REACHED: f32 = 0.0;

/// **WHAT A ROUTE RUNG BUYS** (`docs/plan_standing_upkeep.md` §4.13). The *cheaper to travel* half of
/// the ladder's claim, against `RungUpkeep`'s *dearer to keep*.
///
/// **Both terms are purely additive**, which is what preserves §Q4's "no early-game regression, by
/// construction" guarantee: a rung can only widen the set of links and lower a loss, never the
/// reverse. The third payoff — `Seen` along a kept road — is not here because it is not a number: it
/// is `routes::Route::grants_sight`, a yes/no that the **path** answers no to.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct RungRoutePayoff {
    /// **HOW FAR THIS ROAD HOLDS A SUPPLY LINK OPEN, in tiles** (field name kept from the retired pooling). A logistics link forms within
    /// `SupplyNetworkConfig::reach_tiles` **or** where a road of this rung spans it.
    ///
    /// **A capability, not a discount** — and the top rungs' whole point. Without a road two bands six
    /// tiles apart cannot link at all; with a dirt road they can. `reach_tiles`' own shipped doc says
    /// so: *"beyond it a link needs a route to hold it open"*.
    ///
    /// **`0` on the path is a live reading, not a parked dial**: a path holds nothing open, which is
    /// exactly what makes that rung free.
    pub holds_link_to_tiles: u32,
    /// **RETIRED: WHAT FRACTION OF THE BASE FRICTION A ROUTED LINK PAYS.** Still parsed and
    /// validated, but nothing multiplies a friction by it: the friction it scaled
    /// (`SupplyNetworkConfig::friction`) went with the per-capita pooling (L1, #1075) and a delivery
    /// loses nothing in transit. `1.0` = no help.
    ///
    /// It was there because [`Self::holds_link_to_tiles`] pays **nothing** to a road between two
    /// neighbours already inside `reach_tiles` — the commonest road in the game, worn in by the
    /// deliveries between them — and a road that buys nothing is not a rung.
    ///
    /// Validated finite and in `0.0..=1.0`: above `1.0` a road would make a haul *worse*, which is not
    /// a rung on this ladder.
    pub friction_multiplier: f32,
    /// **What the road does to travel time**: entering a hex with a kept road of this rung costs
    /// the terrain's time times this (`docs/plan_terrain_movement.md` §3). `1.0` = no help.
    /// Validated finite, above `0.0` and at most `1.0`, and never higher than the rung below.
    pub travel_multiplier: f32,
}

impl RungDef {
    /// **THIS RECORD'S NAME ON THE WIRE** — `"<branch>:<id>"`, the same spelling
    /// `RungId::wire_key` produces and every validation message already uses.
    ///
    /// It is asked of the **record** rather than of the key so a reading built from the config —
    /// the route branch's published rung catalog is the one — names a rung the coded
    /// the retired coded rung key enum has never heard of. A rung added to `intensification_ladder.json` therefore
    /// reaches the wire without a code edit; `RungId::wire_key` answers for the rungs a system
    /// *names*, and the two agree by construction.
    pub fn wire_key(&self) -> String {
        self.rung_id().wire_key()
    }

    /// **THIS RECORD'S IDENTITY** — the interned `branch:id`.
    pub fn rung_id(&self) -> RungId {
        RungId::new(self.branch, &self.id)
    }

    /// **THE VERB THAT RAISES THIS RUNG, as an identity** — `None` for a rung no verb drives. A verb is
    /// a config identity, so a branch added by config carries one the code has never heard of.
    pub fn verb_id(&self) -> Option<VerbId> {
        self.verb.as_deref().map(VerbId::new)
    }

    /// **THE FEED CHANNEL THIS RUNG'S EVENTS RIDE**, parsed. `None` only on a rung with no `build`
    /// (validated), which has no events of its own.
    pub fn feed_channel_kind(&self) -> Option<crate::resources::CommandEventKind> {
        self.feed_channel
            .as_deref()
            .and_then(feed_channel_from_token)
    }

    /// **THE FEED LINE FOR THIS RUNG'S COMPLETION** with the source's particulars filled in - see
    /// [`Self::completed_line`]. Empty for a rung that declares none.
    pub fn completion_line(&self, x: u32, y: u32, species: &str, id: &str) -> String {
        self.completed_line
            .as_deref()
            .unwrap_or_default()
            .replace("{x}", &x.to_string())
            .replace("{y}", &y.to_string())
            .replace("{species}", species)
            .replace("{id}", id)
    }

    /// **THE TRAITS A SOURCE STANDING ON THIS RUNG CARRIES**, as the set a [`RungStanding`] stamps.
    pub fn trait_set(&self) -> RungTraits {
        RungTraits::of(&self.traits)
    }

    /// **THE WIRE KEY OF THE RUNG DIRECTLY BENEATH THIS ONE** — `requires_rung` is a bare id within
    /// the *same* branch, so this is the qualified spelling of it. `None` at a branch's floor, which
    /// requires nothing.
    pub fn requires_rung_wire_key(&self) -> Option<String> {
        self.requires_rung
            .as_deref()
            .map(|below| format!("{}:{}", self.branch.as_str(), below))
    }

    /// **THIS RUNG'S PARTIAL-CREDIT SHAPE, WITH THE ABSENCE RESOLVED** — an unstated
    /// `partial_credit` is [`RungPartialCredit::Continuous`]. [`RungStanding::at`] is its only
    /// caller, deliberately: the flag is honoured once, at the seam that produces the standing.
    pub fn partial_credit_mode(&self) -> RungPartialCredit {
        self.partial_credit.unwrap_or_default()
    }

    /// **THE SITE RULE A FACTION IS JUDGED BY** - the last [`Self::site_relaxations`] entry whose
    /// knowledge `knows` reports held, else [`Self::site_requirement`]. `None` = the rung asks
    /// nothing of the site (a relaxation without a base rule is refused at load).
    pub fn effective_site_requirement(
        &self,
        knows: &dyn Fn(&str) -> bool,
    ) -> Option<&RungSiteRequirement> {
        self.site_relaxations
            .iter()
            .rev()
            .find(|relaxation| knows(&relaxation.knowledge))
            .map(|relaxation| &relaxation.site_requirement)
            .or(self.site_requirement.as_ref())
    }

    /// **THE LESSON THAT WOULD ADMIT THIS GROUND** - the first relaxation the faction does not hold
    /// whose rule leaves `refusal` empty for the same four readings. What turns an ordinary refusal
    /// into [`SiteRefusal::NeedsLesson`] and names what to learn.
    pub fn lesson_that_would_admit(
        &self,
        knows: &dyn Fn(&str) -> bool,
        gathering_site: bool,
        forage_capacity: f32,
        fresh_water: bool,
        deposit_capacity: f32,
        belief: f32,
    ) -> Option<&str> {
        self.site_relaxations
            .iter()
            .filter(|relaxation| !knows(&relaxation.knowledge))
            .find(|relaxation| {
                relaxation
                    .site_requirement
                    .refusal(
                        gathering_site,
                        forage_capacity,
                        fresh_water,
                        deposit_capacity,
                        belief,
                    )
                    .is_none()
            })
            .map(|relaxation| relaxation.knowledge.as_str())
    }

    /// **THE SIZE TIER A FOOTPRINT OF `rings` REACHES** - the highest tier whose `min_rings` it meets,
    /// `None` below the first (or on a rung that declares none).
    pub fn size_tier_for(&self, rings: u32) -> Option<&SizeTier> {
        self.size_tiers
            .iter()
            .rev()
            .find(|tier| rings >= tier.min_rings)
    }

    /// **EVERY LESSON PRACTISING THIS RUNG CAN TEACH** - its own `earns_knowledge`, then each size
    /// tier's. The one place "what does this rung teach" is spelled, so the roster, the lesson-cost
    /// check and the knowledge-tag check all walk the same list.
    pub fn taught_lessons(&self) -> impl Iterator<Item = &str> {
        self.earns_knowledge.as_deref().into_iter().chain(
            self.size_tiers
                .iter()
                .filter_map(|tier| tier.earns_knowledge.as_deref()),
        )
    }

    /// The discovery gating this rung's verb. `None` for an ungated rung. (Validated at load.)
    pub fn unlock_discovery_id(&self) -> Option<u32> {
        self.unlock_knowledge
            .as_deref()
            .map(|name| discovery_id_for(name).expect("validated at load"))
    }

    /// The discovery practising this rung teaches. `None` for a rung that teaches nothing.
    /// (Validated at load.)
    pub fn earns_discovery_id(&self) -> Option<u32> {
        self.earns_knowledge
            .as_deref()
            .map(|name| discovery_id_for(name).expect("validated at load"))
    }

    /// **THE earn seam — "practice rung N unlocks rung N+1"** (`docs/plan_intensification_ladder.md`
    /// §4), the exact twin of [`RungDef::build_accrual`]: the rung says *what* is learned and *how
    /// much*, the caller applies it to the ledger it owns.
    ///
    /// `self` is **the rung the source currently stands on** — *not* the rung whose verb is being
    /// used. That distinction is the whole model: you learn **herding** by managing **wild** herds and
    /// **penning** by managing **tamed** ones, so a hunt teaches Herding on a wild herd and
    /// **Penning** on a pastoral one — same crew, different rung, different lesson. Callers resolve
    /// the rung with [`crate::fauna::herd_rung`] / [`crate::forage::patch_rung_key`].
    ///
    /// # It answers "how much of what", not "is this earned"
    ///
    /// It was `knowledge_earned(floor, eligible) -> Option<u32>` while restraint was a **predicate**
    /// (`floor_teaches` — teach at or above the food peak, nothing below). The harvest floor made
    /// restraint a **rate**, so the amount is now part of the answer and the rename says so.
    ///
    /// # The amount is PRACTICE over the lesson's own COST
    ///
    /// ```text
    /// practice = learn_rate × learn_multiplier(floor)     // per SOURCE per turn, NOT per worker
    /// amount   = practice / lesson_cost(this rung's knowledge)
    /// ```
    ///
    /// **`workers` is deliberately not a parameter here, and that asymmetry with
    /// [`RungDef::build_accrual`] is the model** — see [`LadderKnowledge`]: work is earned by a
    /// worker-turn and scales with hands, practice is earned by a *turn the source is worked* and
    /// must not, or a faction would learn ten times faster by piling hands onto one patch.
    ///
    /// Returns `(discovery, amount)`, or `None` when:
    /// - `eligible` is false — the caller's composed gate. It carries the rung's own terms **and the
    ///   work predicate** (`systems::labor::crew_is_working_the_source`: is anything standing above
    ///   this assignment's floor?). That replaced the `EcologyPhase::Thriving` term both earn sites
    ///   used to carry, which was a gate where the model now wants a rate. It is deliberately the
    ///   escapement **room** and not the take — see the predicate for why `killed == 0` is a
    ///   quantisation fact rather than a fact about work.
    /// - the rung simply teaches nothing (`earns_knowledge: null` — today the `plant:farm` rung, whose
    ///   `irrigation`/`rotation` is a future rung's business; the `animal:pen` rung teaches nothing).
    ///
    /// A zero amount is returned as `None` rather than as `Some(id, 0.0)`: at `floor = 0` there is no
    /// lesson, and a caller crediting `0` to a ledger is a write that says nothing.
    ///
    /// **The two webs cannot cross-teach** (§4.2) and it costs no code to guarantee: the lesson is
    /// read off the *source's own rung*, and a rung belongs to exactly one [`BranchId`], so a hunt
    /// can only ever reach an `animal` rung's `earns_knowledge` and a forage a `plant` one's. A master
    /// rancher isn't automatically a farmer.
    ///
    /// The rung names the lesson; the ladder prices it ([`LadderKnowledge::lesson_costs`]) and the
    /// floor scales the practice that pays for it.
    pub fn knowledge_accrual(
        &self,
        floor: f32,
        eligible: bool,
        knowledge: &LadderKnowledge,
    ) -> Option<(u32, f32)> {
        if !eligible {
            return None;
        }
        let practice = knowledge.learn_rate * learn_multiplier(floor);
        if practice <= 0.0 {
            return None;
        }
        let name = self.earns_knowledge.as_deref()?;
        let amount = knowledge
            .ledger_credit(name, practice)
            .expect("validate requires a lesson cost for every knowledge a rung teaches");
        self.earns_discovery_id().map(|lesson| (lesson, amount))
    }

    /// **THE ROUTE BRANCH'S OWN earn seam — WHAT A STANDING CONNECTION TEACHES, PER TURN IT
    /// STANDS.** The sibling of [`RungDef::knowledge_accrual`], read by
    /// `crate::routes::credit_route_lessons`.
    ///
    /// `self` is the rung the **connection** stands at — its weakest tile
    /// (`crate::routes::path_lesson_rung`), because one path hex in the middle of a paved road means
    /// what you travel is the gap.
    ///
    /// ```text
    /// practice = learn_rate × tiles          // per CONNECTION per turn, NOT per worker
    /// amount   = practice / lesson_cost(this rung's knowledge)
    /// ```
    ///
    /// # ⛔ IT IS A SIBLING, NOT A CALL TO `knowledge_accrual` WITH A FAKED FLOOR
    ///
    /// The multiplier is the same currency read the branch's own way. On the food webs
    /// [`learn_multiplier`] is *how hard you are pressing the source*; on the route branch it is
    /// **how far the connection runs** — a longer connection is a bigger lesson, in proportion,
    /// which is what makes a short local delivery teach roadbuilding slowly and a long haul teach it fast.
    /// Passing a floor this branch does not have would be inventing a number nobody chose, exactly
    /// as `systems::labor::credit_managed_rung_lesson` states its own reading rather than
    /// pretending to have one.
    ///
    /// # ⛔ IT TAKES NO WORKER COUNT, for the reason `knowledge_accrual` refuses one
    ///
    /// Practice is earned by *a turn the thing is used*, never by hands, or a faction would learn
    /// roadbuilding faster by parking people on the road.
    ///
    /// # THE LENGTH IS IN TILES, AND THAT IS THE CONNECTION'S OWN LENGTH
    ///
    /// It is `path.len()` — the tiles of one connection — and **not** a count of roads on the map, so
    /// a wider map does not teach roadbuilding faster for a reason no player caused. That is the
    /// scaling bug a per-tile credit would have shipped.
    ///
    /// `None` when the rung teaches nothing (`earns_knowledge: null` — which is how *"a path does not
    /// count"* falls out of the config rather than out of a branch), or when the practice is zero.
    pub fn route_knowledge_accrual(
        &self,
        tiles: u32,
        knowledge: &LadderKnowledge,
    ) -> Option<(u32, f32)> {
        let practice = knowledge.learn_rate * tiles as f32;
        if practice <= 0.0 {
            return None;
        }
        let name = self.earns_knowledge.as_deref()?;
        let amount = knowledge
            .ledger_credit(name, practice)
            .expect("validate requires a lesson cost for every knowledge a rung teaches");
        self.earns_discovery_id().map(|lesson| (lesson, amount))
    }

    /// **The build seam — the accrual side. THE WORK UNITS THIS BUILD CREW PRODUCES THIS TURN**, not
    /// a fraction of anything and net of nothing: [`pool_work_supply`]`(workers, gear_per_worker)`
    /// when `improvement` **is** the rung's verb *and* the caller's rung-specific gates hold
    /// (`eligible` — knows the unlock knowledge, the species' ceiling allows it, the faction owns
    /// it), otherwise [`NO_BUILD_PROGRESS`].
    ///
    /// # THE MAINTENANCE RATE IS NOT A TAX ON BUILDING — `work_cost / supply` IS the pace
    ///
    /// **A build crew supplies nothing toward the rate; its whole output is progress**
    /// (`docs/plan_standing_upkeep.md` §4.6a). The band's keeping pool owes the rate for every meter
    /// carrying work, at **any** fullness, so there is nothing here to subtract:
    ///
    /// ```text
    /// build_work = builders × (PER_WORKER_OUTPUT + gear_per_worker)
    /// turns      = work_cost / build_work            // …less whatever the meter is bleeding
    /// ```
    ///
    /// **A build can still fail to finish, but the term that eats it is the ROT** — what the keeping
    /// failed to cover, bleeding off the very meter the builders are raising. That is a *signed*
    /// reading and belongs to the countdown, not to a meter that may only be added to, so it lives on
    /// [`build_balance`](Self::build_balance) and this seam stays the crew's own output.
    ///
    /// The caller adds it to the source's own meter and completes the rung when the meter reaches
    /// [`RungDef::build_cost`]. **Turns are the output, not an input** — the same fixed job finishes
    /// sooner as the faction puts more hands or better tools on it, which is the progression
    /// statement the normalized meter could not make.
    ///
    /// # `workers` is the BAND'S BUILD CREW, and there is no cap
    ///
    /// `LaborAllocation::workers_on(&LaborTarget::Builders)` — **not** the take crew this build
    /// rides beside, and the whole of it, because the pool funds only the **head** of the band's
    /// queue (`docs/plan_standing_upkeep.md` §2.5). A bare-handed worker is worth
    /// [`PER_WORKER_OUTPUT`], so `n` of them produce `n` units a turn and a Cultivate staffed at
    /// fifty finishes in a turn. That is allowed: the constraint is opportunity cost across systems,
    /// not a rule forbidding a play style (`docs/plan_unit_costed_work.md` §1.2).
    ///
    /// A rung with **no verb** (`verb: null`) or **no build** is never driven: it returns `0` — which
    /// is what keeps the `wild` rungs (nothing to build) out of the engine.
    ///
    /// # THE FLOOR IS NOT HERE ANY MORE, and its removal is the point of the separate crew
    ///
    /// [`learn_multiplier`] used to scale this, on the rule *"a crew pulling hard on the source it is
    /// improving builds slowly"*. **That rule was written when ONE crew did both jobs.** The builders
    /// are a crew of their own now and are not pulling
    /// on anything — and a crew raising a source nobody is harvesting has **no floor to read at
    /// all**, so the term would have to be invented from a default nobody chose. The floor stays where it still means something:
    /// [`RungDef::knowledge_accrual`], where *how much you leave standing shapes what you learn*.
    ///
    /// **The shipped pace is unchanged**, because `learn_multiplier` is exactly `×1.0` at the food
    /// peak, which is the floor a fresh assignment gets. Only sub-peak floors build faster now
    /// (`the_food_peak_preserves_every_rungs_stated_build_length` is the proof).
    ///
    /// # THE GEAR IS HERE, AND IT RAISES THE WORKER — it does NOT shrink the job
    ///
    /// `gear_per_worker` is what each equipped builder's kit **delivers** per turn
    /// ([`build_work_per_worker_turn`]), so this seam is `workers × (bare + kit)`. The rung's
    /// [`Self::build_cost`] is untouched by any tool that ever ships.
    ///
    // **RETIRED: the gear's old home** — `LadderConfig::effective_build_cost`, which took the crew's
    // tools off the **cost** (`cost − Σ over the crew`) and left this seam the bare head count. It
    // was chosen because a *multiplier* on the crew cancels the cost (`turns_geared / turns_bare =
    // w / (w + h)` for any job) and so saves the same percentage of turns on a garden and on a farm
    // alike. That invariance is back and is accepted; what bought it is the pair of reasons on
    // [`gear_work_supply`] — a lump granted once cannot model a tool used every turn, and it has
    // nothing to subtract from on an upkeep.
    pub fn build_accrual(
        &self,
        improvement: Option<VerbId>,
        eligible: bool,
        workers: u32,
        gear_per_worker: f32,
    ) -> f32 {
        self.build_supply(improvement, eligible, workers, gear_per_worker)
            .unwrap_or(NO_BUILD_PROGRESS)
    }

    /// **THE SIGNED TWIN THE COUNTDOWN READS** — `build_work − rot_this_turn`, the same crew output
    /// [`build_accrual`](Self::build_accrual) hands a meter, less what the Logistics decay pass will
    /// bleed off that meter (`docs/plan_standing_upkeep.md` §4.6a).
    ///
    /// # THE ROT IS THE DENOMINATOR, AND IT DOES NOT VARY WITH THE BUILD CREW
    ///
    /// A meter must never be handed a negative amount to add, and the bleed is the decay pass's to
    /// apply — so the accrual is the crew's output and this is where the two accounts meet. A crew
    /// banking exactly what the meter bleeds is [`BuildTurns::Holding`]; one banking less is
    /// [`BuildTurns::Rotting`], losing work already bought.
    ///
    /// `rot_this_turn` comes from [`Self::meter_rot`] — the one seam, so the published countdown
    /// cannot drift from the `meterRotPerTurn` the wire quotes beside it. It is a **constant with
    /// respect to the crew**, which is what lets a compose sheet re-evaluate the estimate for a crew
    /// the player is merely proposing.
    ///
    /// **The two terms describe the same turn**, which is what makes the subtraction mean anything:
    /// the accrual is what this crew banks over the coming turn and the rot is what the next decay
    /// pass takes off the same meter ([`Self::meter_rot`]). Reading the rot backwards would have made
    /// the countdown's halves describe different turns, and would have published
    /// [`BuildTurns::Holding`] on the last grace turn — a meter about to start losing.
    ///
    /// [`NO_BUILD_BALANCE`] for a rung this crew is not building at all — nothing is in play, and
    /// every caller that could act on the value is already gated by `staffed`.
    pub fn build_balance(
        &self,
        improvement: Option<VerbId>,
        eligible: bool,
        workers: u32,
        gear_per_worker: f32,
        rot_this_turn: f32,
        material_coverage: f32,
    ) -> f32 {
        self.build_supply(improvement, eligible, workers, gear_per_worker)
            .map_or(NO_BUILD_BALANCE, |supply| {
                supply * material_coverage.clamp(NOTHING_DEMANDED, FULLY_SERVED) - rot_this_turn
            })
    }

    /// **WHAT THIS BUILD CREW SUPPLIES THIS TURN** — or `None` when this rung is not the one this
    /// crew is building: it has nothing to build, the caller's gates refuse it, or the assignment's
    /// verb names a different rung.
    ///
    /// One gate for the two readings above, so [`build_accrual`](Self::build_accrual) and
    /// [`build_balance`](Self::build_balance) cannot come to disagree about *whether* a build is
    /// running while agreeing about its arithmetic.
    fn build_supply(
        &self,
        improvement: Option<VerbId>,
        eligible: bool,
        workers: u32,
        gear_per_worker: f32,
    ) -> Option<f32> {
        self.build.as_ref()?;
        if !eligible || improvement.is_none() || self.verb_id() != improvement {
            return None;
        }
        Some(pool_work_supply(workers, gear_per_worker))
    }

    /// **The build seam — the cost side. WHAT THIS JOB COSTS ON THIS SOURCE**, in work units:
    /// `work_cost × cost_multiplier`. `None` for a rung with nothing to build.
    ///
    /// `cost_multiplier` is the source's own nature — today only a species'
    /// `taming_cost_multiplier` on `animal:pastoral` (a Steppe Runner is five times the work of a
    /// rabbit); every other caller passes [`RUNG_COST_UNSCALED`]. The honest statement is that *the
    /// animal costs more work*, where the retired `taming_rate` said *your people are worse at this*.
    pub fn build_cost(&self, cost_multiplier: f32) -> Option<f32> {
        self.build
            .as_ref()
            .map(|build| build.work_cost * cost_multiplier)
    }

    /// **The build seam — the MATERIAL side. Every material this rung's pile names**, with the whole
    /// amount raising it swallows (`docs/plan_standing_upkeep.md` §2.7). Empty for a rung with
    /// nothing to build and for the overwhelming majority that build with work alone.
    ///
    /// **It carries NO `cost_multiplier`.** A species' `taming_cost_multiplier` prices the *job* —
    /// a Steppe Runner is five times the gentling — and there is no reading under which it is five
    /// times the fence panels. The pile is the pile.
    pub fn build_materials(&self) -> impl Iterator<Item = (&str, f32)> {
        self.build
            .as_ref()
            .into_iter()
            .flat_map(|build| build.materials.iter())
            .map(|(id, amount)| (id.as_str(), *amount))
    }

    /// **WHAT A LEG OF THIS BUILD DRAWS OF ONE MATERIAL** — the pile times the share of the leg this
    /// turn's accrual covers:
    ///
    /// ```text
    /// wanted = pile × (accrual_within_this_leg / leg_width)
    /// ```
    ///
    /// **The pile is spent as the meter climbs, never on completion** (§2.7): a road 30% raised has
    /// swallowed 12 of its 40 stone. [`crate::routes::NO_MATERIAL_DRAWN`] for a rung that declares
    /// nothing, for a material it does not name, and for a degenerate leg — a `leg_width` of zero
    /// is a rung with no span left to buy, so there is nothing to draw against.
    ///
    /// **`leg_width` is THIS SOURCE'S priced width**, the same number `forage::patch_build_legs`
    /// computes, so a Field leg quoted at a share multiplier draws its pile over that width rather
    /// than the ladder's declared one. A declared build spanning two legs asks each leg's own rung.
    pub fn build_material_draw(&self, material: &str, accrual: f32, leg_width: f32) -> f32 {
        if leg_width <= 0.0 || accrual <= 0.0 {
            return NOTHING_DEMANDED;
        }
        let Some(build) = self.build.as_ref() else {
            return NOTHING_DEMANDED;
        };
        let Some(pile) = build.materials.get(material) else {
            return NOTHING_DEMANDED;
        };
        pile * (accrual / leg_width).clamp(NOTHING_DEMANDED, FULLY_SERVED)
    }

    /// **The build seam — the neglect grace.** How many consecutive un-worked turns this rung
    /// forgives before its neglect penalty starts biting ([`RungBuild::grace_turns`]).
    /// [`NO_NEGLECT_GRACE`] for a rung with no build, and for one that counts no un-worked turns at
    /// all — the whole plant branch, whose penalty is an upkeep shortfall and whose grace is
    /// therefore [`Self::upkeep_grace_turns`].
    ///
    /// Unlike the accrual this takes **no `timescale`**: the grace is a count of *turns a crew was
    /// absent*, not an amount of progress, and a species that is slow to tame is not thereby slower
    /// to notice its keepers have gone.
    pub fn neglect_grace_turns(&self) -> u32 {
        self.build
            .as_ref()
            .and_then(|build| build.grace_turns)
            .unwrap_or(NO_NEGLECT_GRACE)
    }

    /// **The upkeep seam — the crew that MEETS the demand**, in whole workers:
    /// `ceil(upkeep_demand / PER_WORKER_OUTPUT)`. This is the `workers_needed` the maintain activity
    /// publishes (`docs/plan_standing_upkeep.md` §2.2) — *"hands to keep this standing"*, in its own
    /// unit, beside the take's *"hands to haul the offer"*.
    ///
    /// `0` for a rung that declares no upkeep — the two **wild** rungs: nobody is needed to hold
    /// something that costs nothing to hold.
    ///
    /// # ⛔ IT IS THE BARE-HANDED COUNT, AND THAT IS A CEILING RATHER THAN A LIE
    ///
    /// A keeper's supply reads the pool's kit now ([`pool_work_supply`], §4.8), so an *equipped*
    /// pool of this size over-covers the demand — which is the whole point of the change. This
    /// still divides by [`PER_WORKER_OUTPUT`] because it is published **per source**
    /// (`upkeepWorkersNeeded`) and a source holds no band, so there is no pool here whose coverage
    /// could be read. Answering bare is the safe direction: *"send this many and you are covered
    /// whatever they are carrying"* is true at every kit, where a gear-aware count would under-ask
    /// the moment a tool wore out.
    pub fn upkeep_crew_needed(&self, source_measure: f32) -> u32 {
        let demand = self.upkeep_demand(source_measure);
        if demand <= NO_UPKEEP_DEMAND {
            return NO_CREW_ON_THIS_ACTIVITY;
        }
        (demand / PER_WORKER_OUTPUT).ceil() as u32
    }

    // **RETIRED: `yield_fraction_while_building()`** — the investment dip, `0.50` on all four rungs
    // that declared a build. It said *"this crew is preparing ground, not gathering"*, which is true
    // of a **shared** crew and of nothing else; the player staffs the band's `builders` pool now
    // (`docs/plan_standing_upkeep.md` §2.2), so what a build costs is the people who are clearing
    // instead and the gatherers beside them are untouched. Four magic numbers retired with it, along
    // with a term nobody ever chose — the plant web sat at `0.25` for years purely because that was
    // the pre-move constant's value.

    /// **The upkeep seam — WHAT THIS RUNG DEMANDS EVERY TURN**, in work units:
    /// `work_per_turn × scaled_by(source_measure)`. [`NO_UPKEEP_DEMAND`] for a rung that declares
    /// none — the two **wild** rungs, where a crew's whole output reaches its take because there is
    /// nothing standing on the ground to hold. On the four managed rungs the term is live, and it is
    /// charged **while building as well as while holding** — but always to the band's **keeping
    /// pool** (§4.6a). The builders pay none of it, so a lone builder banks a whole worker-turn on
    /// the dearest rung on the ladder.
    ///
    /// `source_measure` is the source's own scale reading — a herd's keeper-loads
    /// (`fauna::herd_keeper_loads`) or a patch's tender-loads (`forage::patch_tender_loads`), each
    /// resolved by the web that owns the ratio. It is the exact twin of [`Self::build_cost`]'s
    /// `cost_multiplier`: the rung owns the mechanic, the source is priced.
    pub fn upkeep_demand(&self, source_measure: f32) -> f32 {
        self.upkeep.as_ref().map_or(NO_UPKEEP_DEMAND, |upkeep| {
            upkeep.work_per_turn * upkeep.scaled_by.factor(source_measure)
        })
    }

    /// **The upkeep seam, IN A SECOND CURRENCY — what holding this rung swallows of ONE MATERIAL per
    /// turn**: `rate × scaled_by(source_measure)` (`docs/plan_standing_upkeep.md` §2.7).
    ///
    /// ⛔ **IT READS THE SAME [`RungUpkeep::scaled_by`] THE WORK TERM READS.** A pen holding twice
    /// the herd mends twice the fence, exactly as it takes twice the hands — that is the whole of
    /// §2.7's *"the work half's own behaviour, restated in a second currency"*, and it is what keeps
    /// the two terms from needing two scale primitives that could disagree.
    ///
    /// [`NO_UPKEEP_DEMAND`] for a rung that declares no upkeep at all, and for one whose upkeep does
    /// not name this material — which is every rung on the shipped ladder but `animal:pen`.
    pub fn upkeep_material_demand(&self, material: &str, source_measure: f32) -> f32 {
        self.upkeep.as_ref().map_or(NO_UPKEEP_DEMAND, |upkeep| {
            upkeep
                .materials
                .get(material)
                .map_or(NO_UPKEEP_DEMAND, |rate| {
                    rate * upkeep.scaled_by.factor(source_measure)
                })
        })
    }

    /// **The axis this rung's build counts `material` by**, `None` for a plain count
    /// ([`RungBuild::counts_by`]).
    pub fn build_count_axis(&self, material: &str) -> Option<&str> {
        self.build
            .as_ref()
            .and_then(|build| build.counts_by.get(material))
            .map(String::as_str)
    }

    /// **The axis this rung's standing upkeep counts `material` by**, `None` for a plain count
    /// ([`RungUpkeep::counts_by`]).
    pub fn upkeep_count_axis(&self, material: &str) -> Option<&str> {
        self.upkeep
            .as_ref()
            .and_then(|upkeep| upkeep.counts_by.get(material))
            .map(String::as_str)
    }

    /// **Every material this rung's standing upkeep names**, with its per-turn rate *before*
    /// [`RungUpkeep::scaled_by`] scales it — the id list a caller walks to ask
    /// [`Self::upkeep_material_demand`] one material at a time. Empty for a rung with no upkeep.
    pub fn upkeep_materials(&self) -> impl Iterator<Item = (&str, f32)> {
        self.upkeep
            .as_ref()
            .into_iter()
            .flat_map(|upkeep| upkeep.materials.iter())
            .map(|(id, rate)| (id.as_str(), *rate))
    }

    /// **Does this rung cost anything to HOLD?** — the predicate the ladder's own validation and the
    /// keeping-pool seams read, and **nothing forks on it at completion any more**.
    ///
    /// It used to be the question the build's completion hand-off asked: a finished rung that
    /// declared an upkeep kept the crew that raised it, and one that declared none freed them. **That
    /// hand-off is retired** (`docs/plan_standing_upkeep.md` §2.3), and twice over — the keeping bill
    /// starts at the **first work banked** rather than at completion (§4.6a), and the builders never
    /// stood on the source to be handed anywhere (§2.5). What completion does now is **end the
    /// declaration**, which lets staffing deal those hands elsewhere.
    ///
    /// **`true` on all four managed rungs** — `plant:tended`, `plant:farm`, `animal:pastoral` and
    /// `animal:pen` each declare one. Only the two `wild` rungs answer `false`, and nothing is ever
    /// *built* on those.
    pub fn declares_upkeep(&self) -> bool {
        self.upkeep.is_some()
    }

    /// **The upkeep seam — the grace.** Consecutive turns of shortfall this rung forgives before its
    /// decay starts ([`RungUpkeep::grace_turns`]). [`NO_NEGLECT_GRACE`] for a rung with no upkeep —
    /// there is no unmet demand to forgive.
    pub fn upkeep_grace_turns(&self) -> u32 {
        self.upkeep
            .as_ref()
            .map_or(NO_NEGLECT_GRACE, |upkeep| upkeep.grace_turns)
    }

    /// **THE UPKEEP SEAM — THE DECAY IS PROPORTIONAL TO HOW SHORT YOU ARE, AT THIS RUNG'S OWN
    /// RATE** (`docs/plan_standing_upkeep.md` §2.4):
    ///
    /// ```text
    /// decay_this_turn = shortfall_fraction × meter_decay.per_turn
    /// ```
    ///
    /// once the shortfall has outlasted this rung's own [`RungUpkeep::grace_turns`].
    ///
    /// **It is continuous, and that is the whole point.** Half the hands a source needs means it
    /// slides at half rate — not at the full neglect rate and not at nothing. The binary *"is this
    /// source worked"* flag could not express that, which is why a crew half the size a source needed
    /// used to count as fully worked.
    ///
    /// **The RATE is the rung's, not the demand's.** *Shortfall was the decay* until this arc, which
    /// meant the demand and the rot rate were one number wearing two hats: retuning the demand
    /// silently retuned the rot. They are separate dials now, and the plant demands moved from
    /// `0.5`/`0.75` to `2`/`4` with the rot rate held exactly where it was
    /// ([`upkeep_shortfall_fraction`]).
    ///
    /// `shortfall_turns` is the source's **consecutive** unmet-demand counter, read on the same
    /// convention as [`neglect_grace_remaining`]: the decay applies while it is **strictly greater**
    /// than the grace, so `grace_turns: 0` bleeds on the first unmet turn.
    ///
    /// [`NO_UPKEEP_DECAY`] for a rung with no upkeep, for one whose penalty is not a meter bleed
    /// (both animal rungs — their flock sheds instead), and for one still inside its grace.
    pub fn upkeep_decay(&self, shortfall_fraction: f32, shortfall_turns: u16) -> f32 {
        let Some(upkeep) = self.upkeep.as_ref() else {
            return NO_UPKEEP_DECAY;
        };
        let Some(decay) = upkeep.meter_decay.as_ref() else {
            return NO_UPKEEP_DECAY;
        };
        if u32::from(shortfall_turns) <= upkeep.grace_turns {
            return NO_UPKEEP_DECAY;
        }
        (shortfall_fraction.clamp(FULLY_SUPPLIED, WHOLLY_UNSUPPLIED) * decay.per_turn)
            .max(NO_UPKEEP_DECAY)
    }

    /// **WHAT THIS METER WILL LOSE ON THE NEXT DECAY PASS**, in work units — [`Self::upkeep_decay`]
    /// evaluated at the live shortfall against the count that pass will judge at, and **the one seam**
    /// three readers share: the build countdown's denominator ([`Self::build_balance`]), the wire's
    /// `meterRotPerTurn`, and the compose sheet that re-derives the countdown from it.
    ///
    /// ```text
    /// rot = upkeep_decay(upkeep_shortfall_fraction(upkeep_demand(measure), supplied), neglect_turns + 1)
    /// ```
    ///
    /// It is [`NO_UPKEEP_DECAY`] when the keeping covers the demand, while the grace still forgives the
    /// shortfall, and when the rung declares no `meter_decay` at all — **which is both animal rungs**,
    /// whose penalty is the shed rather than a meter bleed. An animal source therefore always reads
    /// `0` here, and that is the model rather than a gap: nothing eats an animal build.
    ///
    /// # ⛔ IT ADVANCES THE COUNT BY ONE, and that is not an off-by-one — it is the phase
    ///
    /// **State the ordering before touching this.** Logistics runs before Population, so within one
    /// turn `T`:
    ///
    /// ```text
    /// Logistics(T):   bleeds  decay(fraction(supplied(T−1)), neglect(T−1) + 1)   ← LAST turn's supply
    /// Population(T):  stamps  supplied(T);  publishes  decay(fraction(supplied(T)), neglect(T) + 1)
    /// ```
    ///
    /// The two lines are **the same expression one turn apart**, so what is published at `T` is
    /// exactly what `Logistics(T+1)` will bleed. The supply term was always shared; advancing the
    /// count is what makes the seam whole.
    ///
    /// **THE BLEED IS ALREADY DETERMINED WHEN THIS IS PUBLISHED, which is why forecasting it is not
    /// speculation.** The next pass judges the supply *this* turn has just stamped — so a shortfall
    /// standing here cannot be undone by anything the player does next turn, and reading the count
    /// backwards **withheld a fact** rather than declining to predict one. That is the non-obvious
    /// part, and it is what a future reader will re-derive incorrectly: it looks like the safe
    /// reading is the backward one.
    ///
    /// **It cannot over-warn.** A positive rot here requires a shortfall in the supply just stamped,
    /// which is precisely the condition the next pass tests — so there is no state in which this
    /// promises a bleed that does not arrive. Restore the keeping and the fraction is `0` and so is
    /// this, on the same turn.
    ///
    /// **What it gives up**, measured and deliberate: it is no longer *"what the meter just did"*. On
    /// a turn the keeping is **restored**, the meter still loses the previous turn's shortfall while
    /// this reads `0` — correctly, because that loss is already spent and the next pass will take
    /// nothing. A surface wanting *"what did this turn cost me"* must read the meter, not this.
    ///
    /// `shortfall_turns` is the source's own consecutive-shortfall counter (`neglect_turns`) **as it
    /// stands**; this seam advances it, because the pass it describes will.
    pub fn meter_rot(&self, source_measure: f32, supplied: f32, shortfall_turns: u16) -> f32 {
        self.meter_rot_against(
            self.upkeep_demand(source_measure),
            supplied,
            shortfall_turns,
        )
    }

    /// **[`Self::meter_rot`] AGAINST A DEMAND THE CALLER RESOLVED** — the form a web whose demand is
    /// **interpolated** must use, because this rung's own `work_per_turn` is not what such a source
    /// was billed (`docs/plan_standing_upkeep.md` §2.8).
    ///
    /// ⛔ **THE SUPPLY AND THE DEMAND MUST BE THE SAME BILL.** Reading the rung's rate here while the
    /// keeping paid a share of an interpolated one makes a fully-staffed source read permanently
    /// short — see `ForagePatch::upkeep_demanded`, which is the plant web's record of the bill its
    /// keepers were actually handed.
    pub fn meter_rot_against(&self, demand: f32, supplied: f32, shortfall_turns: u16) -> f32 {
        self.meter_rot_at_fraction(upkeep_shortfall_fraction(demand, supplied), shortfall_turns)
    }

    /// **[`Self::meter_rot`] AT A SHORTFALL FRACTION THE CALLER RESOLVED** — the form a web whose
    /// keeping is billed in **more than one currency** must use, because
    /// [`keeping_shortfall_fraction`]'s worst-of-both reading cannot be reconstructed from a single
    /// work pair.
    ///
    /// ⛔ **THE QUOTE AND THE DECAY PASS MUST RIDE ONE FRACTION.** A source whose rung declares both
    /// a `meter_decay` and an `upkeep.materials` — `route:paved_road` is the first — bleeds at the
    /// worst of the work shortfall and each material's own, so a forecast resolved off the work pair
    /// alone promises a meter *holds* while the pass is taking the material's rot off it. That is not
    /// a rounding difference: fully staffed with an empty store, the work term is `0` and the
    /// material term is the **entire** bleed.
    ///
    /// The count advance and the grace comparison are [`Self::meter_rot`]'s, unchanged — this is the
    /// same expression with the fraction supplied rather than derived.
    pub fn meter_rot_at_fraction(&self, shortfall_fraction: f32, shortfall_turns: u16) -> f32 {
        self.upkeep_decay(
            shortfall_fraction,
            // **The count the NEXT pass will judge at.** It increments the counter before comparing it
            // to the grace, so a seam describing that pass has to increment it too — see the ordering
            // block above. Saturating because a counter at `u16::MAX` is a source neglected for longer
            // than any grace could forgive, where one more turn changes nothing.
            shortfall_turns.saturating_add(1),
        )
    }

    // **RETIRED: `meter_raising_demand`** — "what an unfinished meter is owed", as distinct from what
    // holding the finished rung costs.
    //
    // **There was never a second demand.** The maintenance rate is owed *always*, while building and
    // while held alike (`docs/plan_standing_upkeep.md` §2.4); what the meter decides is only **who
    // supplies it** — the build crew below its cost, the site's own crew at it. A second concept
    // for the same rate could only ever drift from the first, and the per-web split it carried (a
    // plant meter owed its rot rate, an animal one owed its whole keeping) was an exception with no
    // fact under it: *you cannot be billed to hold something you have not finished building* is
    // answered by who pays, not by discounting the bill.

    // **RETIRED: `retention_bar(cost)`** — `retain_fraction × cost`, the stamped point a meter could
    // erode to before its rung was revoked. It patched a **cliff**: a completed meter sits exactly at
    // its cost, so the first bleed of any size flipped `is_cultivated()` and the patch lost a rung it
    // had fully paid for.
    //
    // **The one-position ladder removes the cliff** (`docs/plan_standing_upkeep.md` §2.8/§4.10). The
    // payout interpolates on the source's [`RungStanding`], so a patch at 49.99 of a 50-unit rung
    // pays 99.98% of that rung and the predicate flipping there costs it 0.02% rather than the whole
    // rung's worth. A rung is achieved at `position >= its top`, lost the instant it dips, and the
    // stamped bar, the four stamp sites and the `retain_fraction` dial all retire together.
}

/// **How fast the ladder is learned** — what a turn of practice is worth, what each lesson costs, and
/// the bar at which a faction may act on one.
///
/// These dials used to be **duplicated, at identical values, in both webs** (`labor_config`'s
/// `forage.cultivation` and `fauna_config`'s `husbandry`) because each web had its own hard-coded earn
/// site. Slice 4 made the earn path **one rung-driven seam**
/// ([`RungDef::knowledge_accrual`]), so two per-web copies became a pure DRY hazard — nothing but
/// discipline kept "20 turns to learn Herding" and "20 turns to learn Cultivation" the same
/// statement. They live here for the same reason the build dials do: the two ladders must climb on
/// the same numbers, and the ladder is where a number that describes *both* webs belongs.
///
/// # A LESSON COSTS PRACTICE — and practice is NOT work
///
/// The build half prices a job in **work units** and a crew's hands are its throughput
/// ([`RungBuild::work_cost`]). The lesson half is the same inversion in a **deliberately separate
/// currency** (`docs/plan_unit_costed_work.md` §2), and **naming them apart is what stops anyone
/// adding them**:
///
/// | | **work units** | **practice units** |
/// |---|---|---|
/// | earned by | a **worker-turn** on the source | a **turn** the source is worked |
/// | scales with hands? | **yes** — that is what the build arc is for | **no** |
/// | scaled by the floor? | yes ([`learn_multiplier`]) | yes ([`learn_multiplier`]) |
/// | tools contribute? | yes | no |
/// | spent on | a per-source build meter | the faction knowledge ledger |
///
/// **LEARNING MUST NOT SCALE WITH HANDS.** Knowledge is faction-level and credited **once per source
/// per turn** (`systems::labor::credit_rung_lesson`), so a per-worker rate would let a faction learn
/// ten times faster by piling hands onto one patch — the build arc's no-cap decision without the
/// opportunity-cost brake that justifies it, since a second lesson costs nothing extra. *You learn by
/// watching the practice, not by counting the hands doing it.*
#[derive(Debug, Clone, Deserialize)]
pub struct LadderKnowledge {
    /// **What ONE TURN of practice at the food peak is worth, in practice units** — charged once per
    /// source per turn a crew works a rung that teaches, scaled by the assignment's floor
    /// ([`learn_multiplier`], food peak = ×1.0). It is `1.0`, so a [`Self::lesson_costs`] entry reads
    /// itself: a cost of `40` means *forty worked turns at the food peak*, and a crew leaving more
    /// standing learns it faster in proportion.
    ///
    /// It replaced a `progress_per_turn` of `0.05` — a rate straight into a normalized ledger, under
    /// which **every lesson on both webs took the same ~20 turns** and a knowledge could only be
    /// dearer by making the crew worse at learning it. Validated finite and `> 0` — a zero would make
    /// every knowledge unlearnable, silently freezing the ladder at rung 1.
    pub learn_rate: f32,
    /// Ledger progress at which a faction **knows** a discovery and may select the verb it gates
    /// ([`knows`]). Validated `0 < t <= 1`: at `0` every knowledge would be known before it was
    /// learned (every gate open from turn 1); above `1` no gate could **ever** open, since
    /// `DiscoveryProgressLedger` clamps accrual to `1.0`.
    pub completion_threshold: f32,
    /// **WHAT EACH LESSON COSTS, IN PRACTICE UNITS**, keyed by the knowledge's name — the same names
    /// a rung's `earns_knowledge` spells and [`discovery_id_for`] resolves. `40` is forty worked
    /// turns at the food peak.
    ///
    /// **Keyed by the KNOWLEDGE, not by the rung that teaches it**, because that is whose property
    /// the cost is: a knowledge can in principle be taught by more than one rung (and a craft is
    /// taught by no rung at all), so hanging the number off a rung record would make the same lesson
    /// cost two different things depending on where it was practised. It lives in this file for the
    /// reason [`Self::craft_lesson_per_item`] does — **every knowledge pace in the game is tuned in
    /// one place**.
    ///
    /// **Every name the ladder can teach must have an entry**, and `validate` insists on it for the
    /// rungs' `earns_knowledge` *and* for every craft: a missing entry would make the pace whatever
    /// a fallback happened to be, which is the parked-`0` failure in a new costume.
    ///
    /// The costs are spread by position in a row: a branch's first lesson is **40**, its second
    /// **80**, its third **160**. Every craft lesson is 40, `messengers` is 80, and the route
    /// lessons are priced in tile-turns (`roadbuilding` 200, `paving` 400).
    pub lesson_costs: BTreeMap<String, f32>,
    /// **What one item finished at a bench is worth, in PRACTICE UNITS** — the craft twin of
    /// [`Self::learn_rate`] (`docs/plan_crafting_and_materials.md` §5). At `4.0` against a craft's
    /// cost of `40`, a craft is learned in **10 items**.
    ///
    /// **It is a sibling of [`Self::learn_rate`] rather than a reading of it, because the quantum
    /// differs.** A ladder lesson is charged per *turn worked* and scaled by the crew's floor; a
    /// craft lesson is charged **per item completed**, on the same quantum as the bench tool's wear,
    /// so the thing that consumes the tool and the thing that teaches the craft cannot drift. There
    /// is no floor to scale it by and no turn to charge it on.
    ///
    /// **It moved with the currency rather than being left alone**: it was `lesson_per_crafted_item`
    /// `0.2`, a fraction of a normalized threshold, and leaving it that way while its sibling became
    /// a cost is precisely the drift the slice-4 consolidation existed to prevent. `4.0` against the then cost of 20 was
    /// the same 5 items; against today's 40 it is 10.
    ///
    /// **The crafts pace themselves off the land, which is the point.** Weaving is learned quickly
    /// by a gathering band (fibre is everywhere) and Bone-working slowly by anyone (bone is the
    /// scarcest yield on the roster), with no per-craft dial saying so.
    pub craft_lesson_per_item: f32,
    /// **What one GATHERING is worth toward the ritual lesson, in PRACTICE UNITS** (#692) - the
    /// gathering twin of [`Self::craft_lesson_per_item`]: a gathering (two bands meeting after no
    /// live tie) pays this much practice, through [`Self::ledger_credit`], to the people of EACH
    /// band in the pair (a pair of one people pays it once). At `4.0` against a `ritual` cost of
    /// `40`, the lesson is learned in **10 gatherings**. A sibling of `learn_rate` rather than a
    /// reading of it because the quantum differs: a gathering is a discrete event, not a worked turn
    /// with a floor to scale by. PLAYTEST DIAL; validated finite and `> 0`.
    pub ritual_lesson_per_gathering: f32,
    /// **What living near your dead is worth toward the ritual lesson, per turn, in PRACTICE
    /// UNITS** - the slow second way to learn `ritual` for a people whose gatherings have dried up.
    /// Each turn a people is credited this times the strongest ancestor tie
    /// (`CultureConfig::ancestor_tie`, `0..1`) among its RESIDENT bands - the MAX, never the sum,
    /// so parking more bands by one grave does not multiply it - through [`Self::ledger_credit`].
    /// At `0.4`, ten dead at the anchor with the band standing on it (tie `0.5`) pays `0.2` a turn.
    /// `0` switches the trickle off. PLAYTEST DIAL; validated finite and `>= 0`.
    pub ritual_lesson_per_turn_at_full_tie: f32,
    /// **What keeping far kin in touch is worth toward the messengers lesson, per turn, in PRACTICE
    /// UNITS** (`docs/plan_far_kin.md` §3): each turn a people has ANY resident band holding a live
    /// two-way tie with a same-people resident band standing farther than
    /// `supply_network_config.reach_tiles`, it is credited this much through [`Self::ledger_credit`],
    /// once per people per turn and never per pair. At `0.25` against a `messengers` cost of `80`
    /// contact alone takes 320 turns. `0` switches it off. PLAYTEST DIAL; validated finite and
    /// `>= 0`.
    pub messengers_lesson_per_turn: f32,
    /// **What a delivery between kin is worth toward the messengers lesson, per TILE walked, in
    /// PRACTICE UNITS**: a Trade shipment or envoy arriving at a destination band of the SAME people
    /// as its home band is credited this times the hex distance from the party's launch tile to its
    /// arrival tile, so a longer trip teaches more. At `0.5` a ten-tile delivery is worth 5 of the
    /// 80. `0` switches it off. PLAYTEST DIAL; validated finite and `>= 0`.
    pub messengers_lesson_per_tile: f32,
    /// **What each thing on the books that carried traffic this turn is worth toward the writing
    /// lesson, in PRACTICE UNITS** (`writing.rs`): a supply link a delivery crossed, or a granary
    /// on the books with a deposit or a draw. Credited once per people per turn through
    /// [`Self::ledger_credit`]. At `0.5` against a `writing` cost of `40`, two things in use take
    /// 40 turns. `0` switches it off. PLAYTEST DIAL; validated finite and `>= 0`.
    pub writing_lesson_per_thing: f32,
    /// **How much faster writing is learned while the books are over room** (kept > room): the
    /// turn's practice is multiplied by this. `1` makes the overrun teach nothing extra. PLAYTEST
    /// DIAL; validated finite and `>= 1`.
    pub writing_lesson_over_room_multiplier: f32,
    /// **How much rot is one full turn of STORAGE practice** (#707), in turns of the band's OWN
    /// need: food rotting in one turn equal to this many turns of need counts as one full turn of
    /// practice (`learn_rate` worth). A sibling of [`Self::learn_rate`] because the quantum differs;
    /// crew-blind because rot is measured against the band's own need, so band size cancels.
    /// See `spoilage::storage_practice`.
    pub storage_lesson_rot_turns: f32,
    /// **How long food must have been KEPT before eating it teaches storage** (#708): the turns
    /// since a lot landed in the larder, counting the turn it lands as turn zero, at the meal that
    /// eats it. A lot landing on turn `T` is eaten fresh at meal `T+1` and kept from meal `T+2` at
    /// the shipped `2`. At least [`MIN_STORAGE_KEPT_AGE_TURNS`]. A playtest dial.
    pub storage_kept_age_turns: u32,
    /// **How much of rot's practice a full turn of KEPT food pays** (#708): kept practice is
    /// `learn_rate x storage_kept_weight x min(kept / full_turn, 1)` against the same `full_turn` as
    /// rot, and the two are summed and capped at one full turn. Finite, `> 0` and at most
    /// [`MAX_STORAGE_KEPT_WEIGHT`], so kept food never teaches faster than rot. A playtest dial.
    pub storage_kept_weight: f32,
    /// **HOW MANY FOOD UNITS OF STORAGE PRACTICE ONE UNIT OF CARRY WEIGHT OF GOODS LOST IS WORTH**
    /// (#1077): a spear, a hide or a pile of fibre lost to the open air (or left behind on a long
    /// move) weighs against the band's need as that many units of rot, so a people with no food
    /// rotting still learns `storage` from idle gear alone. Added to the rot term of
    /// `spoilage::storage_practice`; the per-band per-turn cap stays. Finite and `>= 0` (`0`
    /// switches goods teaching off). A playtest dial.
    pub storage_lesson_goods_weight: f32,
}

/// The shortest kept age that is not "eaten the moment it landed" - a threshold of zero would count
/// every meal as kept.
pub const MIN_STORAGE_KEPT_AGE_TURNS: u32 = 1;

/// The ceiling on [`LadderKnowledge::storage_kept_weight`]: kept food teaches at most as fast as rot.
pub const MAX_STORAGE_KEPT_WEIGHT: f32 = 1.0;

impl LadderKnowledge {
    /// **THE one place practice units become LEDGER progress** — `practice / lesson_cost` — so the
    /// two teachers (a rung's [`RungDef::knowledge_accrual`] and a bench's craft lesson) cannot
    /// divide by different things.
    ///
    /// **The ledger stays normalized and this is the divisor at the seam.**
    /// `DiscoveryProgressLedger::add_progress` clamps to `1.0` and is shared with great discoveries,
    /// espionage and the start profiles, so widening its unit would be a large blast radius for no
    /// gain; [`Self::completion_threshold`] stays the ledger bar, the wire's
    /// `IntensificationKnowledgeState` fields stay `0..1`, and the per-knowledge cost lives here
    /// instead.
    ///
    /// `None` for a knowledge the ladder does not price — unreachable for anything the sim teaches,
    /// since `validate` requires an entry for every rung lesson and every craft.
    pub fn ledger_credit(&self, knowledge: &str, practice: f32) -> Option<f32> {
        self.lesson_cost(knowledge).map(|cost| practice / cost)
    }

    /// What `knowledge` costs in practice units ([`Self::lesson_costs`]).
    pub fn lesson_cost(&self, knowledge: &str) -> Option<f32> {
        self.lesson_costs.get(knowledge).copied()
    }
}

/// **HOW FAST TRAFFIC WEARS A ROAD IN** — the route branch's build pace
/// (`docs/plan_standing_upkeep.md` §4.13).
///
/// **It lives on the LADDER rather than in a config file of its own**, for the reason the knowledge
/// pacing does: *"every knowledge pace in the game is tuned in ONE file"*, and this is the same kind
/// of number one branch over. A route's build is advanced by traffic exactly as a patch's is advanced
/// by a crew, so *how fast does this branch climb* belongs beside the rungs it climbs.
#[derive(Debug, Clone, Deserialize)]
pub struct RouteTraffic {
    /// **WHAT ONE TURN OF A LINK A DELIVERY CROSSED BANKS, PER TILE OF ROAD**, in the same work units
    /// `RungBuild::work_cost` is quoted in. (`logistics_pass::advance_logistics` records it once per
    /// link per turn a delivery crosses; a link no goods cross banks nothing. Field name kept from
    /// the retired pooling.)
    ///
    /// ⛔ **IT IS THE LINK, NOT THE TONNAGE — and that is a correction to the design.** §4.13 first
    /// specified this as **mass-tiles**, quantity moved × distance. That is wrong for the commonest
    /// road in the game: a mass-driven rate would have two neighbouring camps whose deliveries
    /// are small wear **almost no path at all** — precisely the case #532 says must not be the one
    /// that produces no trail. A trail between two camps forms because they are neighbours who walk
    /// to each other, not because of what they happened to be carrying. (The link is a link only on
    /// a turn a delivery crosses it; the rate does not scale with what the delivery carried.)
    ///
    /// **Per tile**, so a longer link banks proportionally more work into the longer road it needs —
    /// which keeps the pace of a road roughly independent of its length, in the same way the span
    /// keeps the *cost* proportional to it.
    ///
    /// Validated finite and `> 0`: a rate of zero means *"traffic never wears a road in"*, which
    /// would leave the whole branch permanently at its floor while reading like a live dial.
    pub work_per_link_tile_per_turn: f32,

    /// **WHAT PEOPLE ON THE MOVE WEAR IN, PER TILE CROSSED, PER WORKER** — the same work units, one
    /// kind of traffic over.
    ///
    /// ⛔ **ONE LEVER PER KIND OF THING THAT MOVES** (§4.13: *"goods and people are the only two
    /// things that move, and a shipment is people"* — and, since issue #215, migratory herds).
    /// [`Self::work_per_link_tile_per_turn`] is the **link** lever, this is the **people** lever and
    /// [`Self::work_per_herd_tile`] is the **herd** lever: a link is not a headcount — two camps
    /// delivering to each other are a *standing fact*, so its rate is per link per turn — while a march
    /// **is** people, so its rate is per worker.
    ///
    /// **There is no lever for shipments and there must not be.** A trade shipment is a
    /// `PopulationCohort` carrying a `BandTravel` exactly as a band, a scout and a hunt party are, and
    /// `crate::systems::advance_band_movement` is the single system that steps all of them — so one
    /// hook fills both of §4.13's remaining traffic rows. **And no mass term**:
    /// a mass-driven rate is the error §4.13a ① already corrected.
    ///
    /// Validated finite and `> 0`, beside its sibling. **Opening value chosen for shape, not
    /// balance** — a 10-worker band's single pass puts `0.5` on a tile against a link a delivery crossed
    /// at `0.35` a turn. **PLAYTEST DIAL, step 13e owns it.**
    pub work_per_worker_tile: f32,

    /// **WHAT A MIGRATORY HERD WEARS IN, PER TILE CROSSED ON A `Migrate` LEG, PER HERD** — the same
    /// work units, the third kind of traffic (issue #215). The first roads were game trails: mass
    /// herds walking the same corridor between their grounds cycle after cycle.
    ///
    /// ⛔ **PER HERD, NEVER SCALED BY BIOMASS.** A herd is not a headcount — its biomass is a food
    /// stock, not a number of hooves — and a mass-driven rate is the error §4.13a ① already corrected
    /// for the link lever. Only a `Migrate` leg banks it: a graze-wandering game group and a
    /// loitering herd mill about their ground and wear no line into it.
    ///
    /// It is ordinary traffic once recorded: capped at `routes::traffic_ceiling` like every other
    /// journey, so a herd can wear at most a **trail**, never a billed road; and it resets a road's
    /// idle count, so a herd that returns each cycle keeps its trail alive.
    ///
    /// Validated finite and `> 0`, beside its siblings. **PLAYTEST DIAL.**
    pub work_per_herd_tile: f32,

    /// **HOW MANY CONSECUTIVE IDLE TURNS A FREE ROAD FORGIVES** before it starts losing what
    /// traffic put into it — the free floor's own `upkeep.grace_turns`, and it lives here rather
    /// than on a rung for the reason the rate above does: it is a fact about *traffic*, which is
    /// this block's subject, and the free rungs declare no `upkeep` block to hang it on.
    ///
    /// ⛔ **THE FREE FLOOR CANNOT BE SHORT, SO IT CANNOT DECAY ON A SHORTFALL**
    /// (`docs/plan_standing_upkeep.md` §4.13a rule 3). `route:path` and `route:trail` declare
    /// no `upkeep` at all, so their demand is [`NO_UPKEEP_DEMAND`], their shortfall is always zero
    /// and the built rungs' decay path can never reach them. What takes a free road back is the
    /// thing that made it — **disuse** — which is `plan_contact_and_logistics.md` §Q4's own *"an
    /// unused road reverts"*, restored to its own trigger after 13a collapsed it into the shortfall
    /// path.
    ///
    /// **The two triggers do not overlap**: this one applies only while a road's position sits
    /// inside the free floor's span, and the unpaid-keeping decay only above it. A dirt road nobody
    /// stands on is already lost because nobody *pays* for it, which is rule 3 for the built half.
    ///
    /// **§4.14 owns the number.** Validated finite only — a grace of `0` is the meaningful *"a road
    /// starts fading the turn its traffic stops"* and must stay expressible.
    pub disuse_grace_turns: u32,

    /// **HOW LONG A GAME TRAIL WAITS FOR ITS HERD** — consecutive turns since a migratory herd last
    /// crossed a tile before the disuse loss may take it (issue #215). The loss needs **both** this
    /// and [`Self::disuse_grace_turns`] to have run out, so a tile a herd still comes back to holds
    /// its wear through the gap between passes.
    ///
    /// **Why a second grace at all**: a herd returns to a corridor tile a median ~160 turns later
    /// (p90 ~270, measured on the standard map), while a worn trail is gone ~44 turns after people
    /// stop using it. Under the people grace alone a herd's wear never outlived the gap, so no
    /// corridor ever became a trail. A tile no herd has crossed never reads this.
    ///
    /// Validated `>= disuse_grace_turns`: a herd trail may be longer-lived than a people trail, never
    /// more fragile.
    pub herd_disuse_grace_turns: u32,

    /// **WHAT AN IDLE FREE ROAD LOSES EACH TURN, past [`Self::disuse_grace_turns`]**, in the same
    /// work units the position is banked in — the free floor's `upkeep.meter_decay.per_turn`.
    ///
    /// **Flat, not proportional.** The built rungs' bleed is `shortfall_fraction × per_turn` because
    /// a bill can be *partly* paid; traffic is a yes/no — a road either carried a link this turn or
    /// it did not — so there is no fraction to scale by and inventing one would be a dial nothing
    /// could move.
    ///
    /// It is also what keeps the ledger bounded: a road bled to [`RUNG_UNSTARTED`] is pruned by
    /// [`crate::routes::advance_roads`], and without a loss on the free floor an abandoned trail
    /// would sit in the ledger for ever answering `RoadRegistry::road`.
    ///
    /// Validated finite and `> 0`: at zero a trail nobody has walked in a thousand turns is still a
    /// trail, and the dial that says otherwise reads live.
    pub disuse_loss_per_turn: f32,
}

/// **HOW A QUALITY-COUNTED MATERIAL IS MEASURED** — the two readings every `counts_by` rung shares
/// (`.claude/rules/core_sim/intensification.md` -> "Counting a material by its quality").
///
/// A drawn unit reading `r` on the counted axis covers `max(r, floor_reading) / standard_reading`
/// standard panels. The standard is the reading the declared amounts were priced at, so a store of
/// units that all read it costs exactly the declared amount.
#[derive(Debug, Clone, Deserialize)]
pub struct MaterialCounting {
    /// **THE REFERENCE READING** a declared amount is priced at. Validated finite and `> 0`.
    pub standard_reading: f32,
    /// **THE LOWEST READING A UNIT COUNTS AT** — a poor unit costs many to cover a panel, never
    /// infinitely many. Validated finite, `> 0` and `<= standard_reading`.
    pub floor_reading: f32,
}

impl MaterialCounting {
    /// **STANDARD PANELS ONE UNIT READING `reading` COVERS** — `max(reading, floor) / standard`.
    pub fn panels_per_unit(&self, reading: f32) -> f32 {
        reading.max(self.floor_reading) / self.standard_reading
    }
}

/// The shipped reference reading (a hide hurdle's fixed 0.6).
const DEFAULT_STANDARD_READING: f32 = 0.6;
/// The shipped floor: the bottom of the materials table's poor band.
const DEFAULT_FLOOR_READING: f32 = 0.05;

impl Default for MaterialCounting {
    fn default() -> Self {
        Self {
            standard_reading: DEFAULT_STANDARD_READING,
            floor_reading: DEFAULT_FLOOR_READING,
        }
    }
}

/// ⛔ **HOW FAR A BAND KEEPS A ROAD AT THE RUNG'S OWN PRICE** — the route branch's distance dial
/// (`docs/plan_standing_upkeep.md` §4.13b).
///
/// **Read it through `routes::road_keeping_range` and never as a field.** Ray: *"make it a function
/// that can expand over time, don't just create a hardcoded constant. You can have a configuration
/// item for the 'base' range, but still make a function accessor for it so we can calculate it
/// later."* This block is the **base**; the seam is the answer, and the day the range grows with
/// knowledge or a central authority (issue #598) one function body changes and no call site moves.
#[derive(Debug, Clone, Deserialize)]
pub struct RouteRange {
    /// **THE BASE RANGE, in tiles**, measured from the keeper band to the road tile at the moment it
    /// took the road on. Inside it a road costs exactly what the rung says.
    ///
    /// ⛔ **IT IS A COST THRESHOLD AND NOT A WORK RANGE.** Nothing is refused beyond it — Ray:
    /// *"already forage and hunting have different work ranges, expeditions are even farther. I
    /// don't think it makes sense to restrict it."* A fourth arbitrary radius would say nothing;
    /// what bounds a distant road is that it is dearer to hold and slower to build.
    ///
    /// Validated `> 0`: a base of zero would price **every** road as remote, which is a threshold
    /// that has stopped being one.
    pub base_tiles: u32,

    /// **WHAT A ROAD OUTSIDE THE BASE RANGE COSTS**, as a multiple of the rung's own price — applied
    /// to **both** the build pile (`routes::road_rung_cost`) and the standing upkeep
    /// (`routes::road_upkeep_measure`), so a far road is slower to raise *and* dearer to hold.
    ///
    /// **A threshold, not a curve**, which is what Ray asked for and is simpler to tune than a
    /// sliding function.
    ///
    /// Validated finite and `>= 1.0`: below one, distance would make a road *cheaper*, which
    /// inverts the whole term.
    pub remote_cost_multiplier: f32,
}

/// **A BRANCH THAT NAMES NO SUBJECT AREA** — what [`LadderConfig::branch_area`] answers for a
/// branch with no descriptor. It is a *fallback*, not a failure: the client draws the domain under
/// its own fallback heading rather than dropping it.
pub const NO_SUBJECT_AREA: &str = "";

/// **WHAT A BRANCH ITSELF IS** — the first record a branch has ever had
/// (`docs/plan_knowledge_rows.md` §5). Until this table, `branch` was a string repeated on each
/// rung and nothing anywhere described the branch.
///
/// It is a **record rather than a bare area string** on purpose: a second per-branch fact then
/// needs no second table beside this one.
#[derive(Debug, Clone, Deserialize)]
pub struct BranchDef {
    /// **THE SUBJECT AREA THIS BRANCH SITS UNDER** — `"food"`, `"making"`, `"works"`. Which
    /// *heading* the knowledge screen files the branch's domain under, one level above the branch
    /// itself.
    ///
    /// **A string, not a coded enum.** An enum would force a code edit for every area added, which
    /// is the hard-coded-client-table bug (`LADDER_DOMAINS`) one level up. `validate` requires it
    /// to name a member of [`LadderConfig::areas`], which is what catches the typo an enum would
    /// have caught, without pinning the vocabulary in Rust.
    ///
    /// **Wire vocabulary, never player copy**: the client spells `food` as *Food*.
    pub area: String,
    /// **WHAT KIND OF THING STANDS ON THIS BRANCH** — the one coded primitive a branch declares
    /// ([`SourceKind`]). Code owns the kinds because each one is a source with its own state, its
    /// own registry and its own turn arm; the config owns everything else about the ladder, so a
    /// branch that recombines an existing kind is a JSON edit and nothing more.
    pub source: SourceKind,
    /// **THE KEEPING ROLE THIS BRANCH'S SITES ARE HELD BY** — the [`KitJob`] whose roster entries
    /// equip a keeper here (`agriculture`, `husbandry`, `roadwork`, `quarrywork`). It replaces the
    /// branch-keyed `match` in the equipment seams: a branch declares its keeping job rather than
    /// being recognised by name.
    pub keeping_job: KitJob,
    /// **THE BRANCH'S NAME IN PLAYER COPY** — a heading the client puts over the branch's rungs.
    /// Presentation only: nothing reads it to decide a rule.
    pub label: String,
}

/// **WHAT KIND OF SOURCE A BRANCH'S RUNGS ARE RAISED ON** — the bounded coded set the ladder is
/// "data over" (`docs/plan_intensification_ladder.md` §5).
///
/// ⛔ **THE KIND IS CODE AND THE BRANCH IS CONFIG.** A source kind is a thing the simulation can
/// hold — it has state, a registry, a turn arm and a command grammar — so a new kind is a coded
/// change, once. A branch merely *declares* which kind it is, which is why the validation counts
/// kinds ([`LadderConfig::validate`]) rather than recognising branch names.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SourceKind {
    /// A forage patch (`forage.rs`) — worked by a Forage row.
    Patch,
    /// A herd (`fauna.rs`) — worked by a Hunt row.
    Herd,
    /// A road on one tile (`routes.rs`) — kept by a band's roadwork pool, owned by nobody's row.
    Road,
    /// A deposit (`extraction.rs`) — worked by an Extract row, named by a material.
    Deposit,
    /// An improvement on one tile (`TileImprovementRegistry`) — the road's shape for a thing that is
    /// not a road: a standing, a keeper, an upkeep and a grace, with no crew row.
    Tile,
    /// **An improvement a BAND holds at its camp, and carries with it** (`BandImprovementRegistry`,
    /// `crate::band_improvement`) — the tile kind's twin, keyed by the band instead of a tile. A
    /// standing, a bill, a neglect clock and a grace, kept by a crew row
    /// ([`crate::components::LaborTarget::Band`]) with distance always zero.
    Band,
}

impl SourceKind {
    /// Every kind, in declaration order.
    pub const ALL: [SourceKind; 6] = [
        SourceKind::Patch,
        SourceKind::Herd,
        SourceKind::Road,
        SourceKind::Deposit,
        SourceKind::Tile,
        SourceKind::Band,
    ];

    /// The kind's config / wire token.
    pub fn as_str(self) -> &'static str {
        match self {
            SourceKind::Patch => "patch",
            SourceKind::Herd => "herd",
            SourceKind::Road => "road",
            SourceKind::Deposit => "deposit",
            SourceKind::Tile => "tile",
            SourceKind::Band => "band",
        }
    }

    /// **HOW MANY BRANCHES OF THIS KIND A LADDER MUST DECLARE, at least** — and, for the three
    /// singleton kinds, at most. A patch, a herd and a road each have exactly one ladder because
    /// the sim holds one registry of each; a deposit ladder is named by every `extraction.json`
    /// row (so there is at least one); a tile or band ladder is optional and unbounded.
    pub fn branch_count_bounds(self) -> (usize, Option<usize>) {
        match self {
            SourceKind::Patch | SourceKind::Herd | SourceKind::Road => (1, Some(1)),
            SourceKind::Deposit => (1, None),
            SourceKind::Tile | SourceKind::Band => (0, None),
        }
    }
}

/// **A PROPERTY OF THE RUNG A SOURCE STANDS ON** — what a source *is*, as opposed to which rung it
/// stands on. Code asks `standing.has(RungTrait::Domesticated)`, never *"is this `animal:pastoral`
/// or above"*, so a new branch's rung is a domesticated one by declaring it.
///
/// Bounded and coded: each trait is a predicate the sim already has call sites for
/// (`ForagePatch::is_cultivated`, `is_field`, `Herd::is_domesticated`, `is_corralled`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RungTrait {
    /// The source is worked in place by people — a tended patch, a Field, a tamed or penned herd.
    Managed,
    /// Seed was put in the ground — a Field.
    Sown,
    /// Its reproduction is under human control — a tamed or penned herd.
    Domesticated,
    /// It stands behind a fence — a penned herd.
    Enclosed,
}

impl RungTrait {
    /// The trait's config / wire name.
    pub fn as_str(self) -> &'static str {
        match self {
            RungTrait::Managed => "managed",
            RungTrait::Sown => "sown",
            RungTrait::Domesticated => "domesticated",
            RungTrait::Enclosed => "enclosed",
        }
    }

    /// Every trait, in declaration order.
    pub const ALL: [RungTrait; 4] = [
        RungTrait::Managed,
        RungTrait::Sown,
        RungTrait::Domesticated,
        RungTrait::Enclosed,
    ];

    fn bit(self) -> u8 {
        1 << RungTrait::ALL
            .iter()
            .position(|trait_| *trait_ == self)
            .expect("ALL lists every trait")
    }
}

/// **A SET OF [`RungTrait`]s**, one bit each. `Copy`, so a [`RungStanding`] that carries it stays
/// `Copy`; serialised as the list of trait names, so a save never carries a bit position.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub struct RungTraits(u8);

impl RungTraits {
    /// The empty set — a rung that is none of the above (every wild rung).
    pub const NONE: RungTraits = RungTraits(0);

    /// The set holding exactly `traits`.
    pub fn of(traits: &[RungTrait]) -> Self {
        RungTraits(traits.iter().fold(0, |bits, trait_| bits | trait_.bit()))
    }

    /// Does the set hold `trait_`?
    pub fn has(self, trait_: RungTrait) -> bool {
        self.0 & trait_.bit() != 0
    }

    /// The members, in [`RungTrait::ALL`] order.
    pub fn members(self) -> impl Iterator<Item = RungTrait> {
        RungTrait::ALL
            .into_iter()
            .filter(move |trait_| self.has(*trait_))
    }
}

impl Serialize for RungTraits {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.collect_seq(self.members())
    }
}

impl<'de> Deserialize<'de> for RungTraits {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let traits = Vec::<RungTrait>::deserialize(deserializer)?;
        Ok(RungTraits::of(&traits))
    }
}

/// **WHAT A RUNG'S PRICE IS MULTIPLIED BY, PER SOURCE** — the one place a build's cost depends on
/// the source it is raised on. A bounded coded primitive on the `behavior` idiom: the *measure* of
/// each is coded beside the source kind that has it, and the rung declares which one it takes.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CostScale {
    /// The ladder's declared `work_cost`, whoever the source is. The default — pricing a rung by
    /// its source is the exception that has to be argued for in the config.
    #[default]
    Unscaled,
    /// The species' own `taming_cost_multiplier` (`FaunaConfig::taming_cost_multiplier_for`) — a
    /// Steppe Runner is five times the work to tame. Herds only.
    SpeciesTaming,
    /// How much of the tile the crop still has to displace
    /// (`forage::field_cost_multiplier_at_share`) — sowing a crop that holds most of the ground is
    /// tidying, sowing one that holds a tenth is replacing the tile. Patches only.
    ReplacedShare,
    /// How far the site is from the band that keeps it (`routes::remoteness_multiplier`,
    /// `route_range.remote_cost_multiplier`). Roads only.
    Remoteness,
}

impl CostScale {
    /// The source kind whose measure this scale reads, or `None` for [`CostScale::Unscaled`].
    pub fn source_kind(self) -> Option<SourceKind> {
        match self {
            CostScale::Unscaled => None,
            CostScale::SpeciesTaming => Some(SourceKind::Herd),
            CostScale::ReplacedShare => Some(SourceKind::Patch),
            CostScale::Remoteness => Some(SourceKind::Road),
        }
    }

    /// The scale's config token.
    pub fn as_str(self) -> &'static str {
        match self {
            CostScale::Unscaled => "unscaled",
            CostScale::SpeciesTaming => "species_taming",
            CostScale::ReplacedShare => "replaced_share",
            CostScale::Remoteness => "remoteness",
        }
    }
}

/// **A KNOWLEDGE NO RUNG TEACHES, FILED UNDER A BRANCH OF ITS OWN** — the roaming skills (#799:
/// `herd_lore`, `travois`, `drives`). A rung-taught knowledge is placed by the rung that earns it;
/// these are earned by a practice signal coded beside the system that teaches it, so the config
/// states the placement itself. `branch` is a **string token, not a [`BranchId`]**: no rung sits
/// on it, so it needs no ladder machinery and no enum variant to be drawn as a column.
#[derive(Debug, Clone, Deserialize)]
pub struct StandaloneKnowledge {
    /// The knowledge name — a key of `knowledge.lesson_costs` and of the sim's name→id lookup.
    pub knowledge: String,
    /// The wire branch token (`"roam"`): WHICH COLUMN. Wire vocabulary, never player copy.
    pub branch: String,
    /// The subject area it sits under; must be a member of [`LadderConfig::areas`].
    pub area: String,
    /// The position in the column, bottom first.
    pub order: u32,
}

/// **One knowledge the ladder teaches, with the two facts that place it** — see
/// [`LadderConfig::knowledge_roster`], which is the only producer of these.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LadderKnowledgeEntry<'a> {
    /// The config's own knowledge id (`"cultivation"`, `"roadbuilding"`, …).
    pub knowledge: &'a str,
    /// The wire token of the branch that teaches it: a rung's `BranchId::as_str`, or — for a
    /// knowledge no rung teaches — the [`StandaloneKnowledge::branch`] the config files it under.
    pub branch: &'a str,
    /// **The subject area of the branch that teaches it** — [`BranchDef::area`], read through
    /// [`LadderConfig::branch_area`]. `""` when the branch names none, which a client draws under a
    /// fallback heading rather than dropping the row.
    pub area: &'a str,
    /// …and that rung's `order`.
    pub order: u32,
    /// Whether some rung's `unlock_knowledge` names it — a *step* rather than a *capability*.
    pub is_step: bool,
    /// The [`DiscoveryProgressLedger`] row it is stored under, resolved once here so no caller
    /// re-runs the name lookup.
    pub discovery_id: u32,
}

/// **A KNOWLEDGE ID AS A PLAYER SHOULD READ IT** — `"seed_selection"` → `"Seed Selection"`.
///
/// It is NOT [`crate::crafting::title_from_id`], which hyphenates (`"Bone-working"`): that spelling
/// is the crafts' own and a hyphen in *"Seed-selection"* would read as a compound word rather than
/// as two. Resolved sim-side, beside the id it names, so no client authors a second spelling.
pub fn knowledge_title_from_id(id: &str) -> String {
    id.split('_')
        .filter(|word| !word.is_empty())
        .map(|word| {
            let mut chars = word.chars();
            match chars.next() {
                Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
                None => String::new(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// The whole ladder: every rung of both branches, plus the pace they are learned at
/// (`data/intensification_ladder.json`).
#[derive(Debug, Clone, Deserialize)]
pub struct LadderConfig {
    /// The knowledge dials shared by **both** webs — see [`LadderKnowledge`].
    pub knowledge: LadderKnowledge,
    /// **THE BRANCH DESCRIPTORS**, keyed by the branch token itself — see [`BranchDef`].
    ///
    /// Keyed by the branch's config identity ([`BranchId`]) and iterated alphabetically — an
    /// interner's numbering is not deterministic, so the map's order is the string's. **Every
    /// branch a rung names must have an entry**, because the entry is where the branch declares its
    /// [`SourceKind`]: the ladder is data over the coded kinds, and a branch with no kind is a
    /// ladder nothing can drive. Read the area through [`Self::branch_area`].
    ///
    /// **Required, with no `#[serde(default)]`.** A config that omits it is a broken override, and
    /// the boot loader refuses it; a serde default would instead silently publish a screen with no
    /// areas on it.
    pub branches: BTreeMap<BranchId, BranchDef>,
    /// **THE SUBJECT AREAS, IN DISPLAY ORDER** — `["food", "making", "works", …]`.
    ///
    /// The order is **not optional**: areas are peers, so first-seen order read off the rungs would
    /// reshuffle the whole knowledge screen whenever a rung was added — the same defect that made
    /// column order unstable before the roster carried it. Areas with no branch are listed anyway,
    /// because the order must already be right on the day a branch lands in one, and an area with no
    /// domains is never drawn.
    ///
    /// **Required for the same reason [`Self::branches`] is.**
    pub areas: Vec<String>,
    /// **KNOWLEDGES NO RUNG TEACHES**, each filed under a branch and area by the config — see
    /// [`StandaloneKnowledge`]. They ride the knowledge roster after the rung-taught ones.
    /// **Required**, like [`Self::branches`].
    pub standalone_knowledges: Vec<StandaloneKnowledge>,
    /// How fast traffic raises the **route** branch — see [`RouteTraffic`].
    pub route_traffic: RouteTraffic,
    /// How far a band keeps a road at the rung's own price — see [`RouteRange`], and read it through
    /// `routes::road_keeping_range` rather than from here.
    pub route_range: RouteRange,
    /// How a `counts_by` material is measured — see [`MaterialCounting`].
    #[serde(default)]
    pub material_counting: MaterialCounting,
    pub rungs: Vec<RungDef>,
}

impl LadderConfig {
    /// **WHAT `store` HOLDS OF `material`, IN THE CURRENCY THE LADDER STATES ITS WANT IN** — standard
    /// panels for a counted material (`build` true counts by the build axis, false by the upkeep
    /// axis), plain units otherwise. Every comparison of a store against a rung's wanted amount goes
    /// through here ([`crate::components::LocalStore::material_on_hand`]).
    pub fn on_hand_for_want(
        &self,
        store: &crate::components::LocalStore,
        material: &str,
        build: bool,
    ) -> f32 {
        let axis = if build {
            self.build_count_axis_of(material)
        } else {
            self.upkeep_count_axis_of(material)
        };
        store
            .material_on_hand(
                material,
                axis,
                self.material_counting.standard_reading,
                self.material_counting.floor_reading,
            )
            .to_f32()
    }

    /// **The axis the ladder counts `material` by when it is HELD up**, read off the first rung whose
    /// upkeep declares one. `None` is a plain count.
    pub fn upkeep_count_axis_of(&self, material: &str) -> Option<&str> {
        self.rungs
            .iter()
            .find_map(|rung| rung.upkeep_count_axis(material))
    }

    /// **The axis the ladder counts `material` by when it is BUILT with**, read off the first rung
    /// whose build declares one. `None` is a plain count.
    pub fn build_count_axis_of(&self, material: &str) -> Option<&str> {
        self.rungs
            .iter()
            .find_map(|rung| rung.build_count_axis(material))
    }

    /// **THIS LADDER WITH `rung`'s KEEPING RATE SCALED BY `factor`** — the one way to state a
    /// source's bill now that every quote prices the LIVE bill rather than a stamp: a fixture that
    /// wants a bill of `B` scales the rung its source holds by `B ÷ live`. A rung declaring no
    /// `upkeep` is returned unchanged.
    pub fn with_upkeep_scaled(&self, rung: RungId, factor: f32) -> LadderConfig {
        let mut scaled = self.clone();
        if let Some(upkeep) = scaled
            .rungs
            .iter_mut()
            .find(|def| def.rung_id() == rung)
            .and_then(|def| def.upkeep.as_mut())
        {
            upkeep.work_per_turn *= factor;
        }
        scaled
    }

    pub fn builtin() -> Arc<Self> {
        Arc::new(
            LadderConfig::from_json_str(BUILTIN_INTENSIFICATION_LADDER)
                .expect("builtin intensification ladder should parse and validate"),
        )
    }

    /// Parse **and validate** (the `fauna_config.rs` / `labor_config.rs` convention, so *every* load
    /// path — builtin, default file, `INTENSIFICATION_LADDER_PATH` override — is covered and a
    /// broken ladder can never be silently accepted).
    pub fn from_json_str(json: &str) -> Result<Self, LadderConfigError> {
        let config: LadderConfig = serde_json::from_str(json)?;
        config.validate()?;
        Ok(config)
    }

    pub fn from_file(path: &Path) -> Result<Self, LadderConfigError> {
        let contents = fs::read_to_string(path).map_err(|source| LadderConfigError::Read {
            path: path.to_path_buf(),
            source,
        })?;
        LadderConfig::from_json_str(&contents)
    }

    /// A rung of this ladder by identity. Infallible for an id that came from the ladder itself - a
    /// standing's `held` / `raising`, a declared build's `Climb`, a record's `rung_id()` - and a
    /// fault in the caller for one that did not (an id a config no longer defines).
    pub fn rung(&self, id: RungId) -> &RungDef {
        self.rung_by_id(id)
            .unwrap_or_else(|| panic!("rung '{id}' is not defined by the ladder"))
    }

    /// **IS `held` AT OR ABOVE `floor` ON THE SAME BRANCH?** The ordering test by the config's own
    /// `order`; `false` across branches, always (two ladders share no rung).
    pub fn at_or_above(&self, held: RungId, floor: RungId) -> bool {
        held.branch == floor.branch
            && match (self.rung_by_id(held), self.rung_by_id(floor)) {
                (Some(held), Some(floor)) => held.order >= floor.order,
                _ => false,
            }
    }

    /// The rung directly above `id` on its branch.
    pub fn above_id(&self, id: RungId) -> Option<RungId> {
        self.above_rung(self.rung(id)).map(RungDef::rung_id)
    }

    /// The rung directly below `id` on its branch; `None` at the branch's root.
    pub fn below_id(&self, id: RungId) -> Option<RungId> {
        let order = self.rung(id).order;
        self.rungs_of(id.branch)
            .into_iter()
            .rfind(|candidate| candidate.order < order)
            .map(RungDef::rung_id)
    }

    /// **THE LOWEST RUNG OF `kind`'s BRANCH THAT CARRIES `trait_`** - how the engine names "the
    /// tended rung" or "the pen" without naming either: it asks for the first rung a source is
    /// `managed`, `sown`, `domesticated` or `enclosed` on. `validate` requires the traits the
    /// engine's payoff tables are keyed by, so this is infallible for those.
    pub fn first_rung_with(&self, kind: SourceKind, trait_: RungTrait) -> &RungDef {
        self.rungs_of(self.branch_of_kind(kind))
            .into_iter()
            .find(|rung| rung.trait_set().has(trait_))
            .unwrap_or_else(|| {
                panic!("validate requires a {kind:?} rung carrying the {trait_:?} trait")
            })
    }

    /// **THE LOWEST RUNG OF `kind`'S BRANCH PRICED BY `scale`** - how the engine finds "the rung whose
    /// price is quoted per source" (`replaced_share` on the patch branch) without naming it.
    pub fn first_rung_scaled(&self, kind: SourceKind, scale: CostScale) -> Option<&RungDef> {
        self.rungs_of(self.branch_of_kind(kind))
            .into_iter()
            .find(|rung| rung.cost_scale == scale)
    }

    /// **THE RUNGS STRICTLY ABOVE `floor`, UP TO AND INCLUDING `ceiling`** on their branch, in climb
    /// order; empty when the two are the same or on different branches.
    pub fn rungs_between(&self, floor: RungId, ceiling: RungId) -> Vec<RungId> {
        if floor == ceiling || floor.branch != ceiling.branch {
            return Vec::new();
        }
        let (floor_order, ceiling_order) = (self.rung(floor).order, self.rung(ceiling).order);
        self.rungs_of(floor.branch)
            .into_iter()
            .filter(|rung| rung.order > floor_order && rung.order <= ceiling_order)
            .map(RungDef::rung_id)
            .collect()
    }

    /// **DOES A SPECIES WITH THIS CEILING REACH `rung`?** - `None` is the whole ladder (a ceiling the
    /// config omitted), `Some(rung)` is the highest rung the species can be taken to.
    pub fn ceiling_reaches(&self, ceiling: Option<RungId>, rung: RungId) -> bool {
        ceiling.is_none_or(|ceiling| self.at_or_above(ceiling, rung))
    }

    /// **A SPECIES' CEILING AS THE WIRE STATES IT** - the id (within its branch) of the rung it tops
    /// out on, which for an omitted ceiling is the top rung of the kind's branch. The strings are the
    /// rung ids themselves (`wild` | `pastoral` | `pen` on the animal ladder).
    pub fn ceiling_wire_id(&self, ceiling: Option<RungId>, kind: SourceKind) -> &'static str {
        match ceiling {
            Some(rung) => rung.id_str(),
            None => self
                .rungs_of(self.branch_of_kind(kind))
                .last()
                .map_or("", |top| top.rung_id().id_str()),
        }
    }

    /// **The first `managed` rung of the patch ladder** - the rung the wire's `tended*` fields and
    /// the tended payoff block describe, named by what it IS rather than by its id.
    pub fn managed_patch_rung(&self) -> &RungDef {
        self.first_rung_with(SourceKind::Patch, RungTrait::Managed)
    }

    /// **The first `sown` rung of the patch ladder** - what the wire's `field*` fields describe.
    pub fn sown_patch_rung(&self) -> &RungDef {
        self.first_rung_with(SourceKind::Patch, RungTrait::Sown)
    }

    /// **The first `domesticated` rung of the herd ladder** - what the wire's `domestication` fields
    /// describe.
    pub fn domesticated_herd_rung(&self) -> &RungDef {
        self.first_rung_with(SourceKind::Herd, RungTrait::Domesticated)
    }

    /// **The first `enclosed` rung of the herd ladder** - what the wire's `corral*` fields describe.
    pub fn enclosed_herd_rung(&self) -> &RungDef {
        self.first_rung_with(SourceKind::Herd, RungTrait::Enclosed)
    }

    /// **The rung a source of `kind` is raised from** - the root of its kind's branch.
    pub fn kind_root(&self, kind: SourceKind) -> &RungDef {
        self.root_of(self.branch_of_kind(kind))
            .expect("validate requires an order-1 rung on every branch")
    }

    /// **THE RUNG A SOURCE-KIND'S `capability` TRAIT FIRST APPEARS ON, as the reference build** the
    /// readouts quote against: the plant branch's first `managed` rung.
    pub fn reference_build_rung(&self) -> &RungDef {
        self.first_rung_with(SourceKind::Patch, RungTrait::Managed)
    }

    // **RETIRED: `effective_build_cost(cost, gear_work)`** — `cost − t`, the bar a geared crew's
    // meter had to reach, with `t` the retired `build_work_from_gear` summed over the pool.
    //
    // **THE BAR IS THE JOB'S OWN [`RungDef::build_cost`], ALWAYS** — a kit raises what a worker
    // delivers per turn and never shrinks the pile (`docs/plan_standing_upkeep.md` §4.8). The two
    // reasons the subtraction went are on [`gear_work_supply`]: it granted the kit's help as a
    // **lump against the target** where a tool is used every turn, and it has nothing to subtract
    // from on an **upkeep**, which is a rate — so one supply expression now feeds both accounts.
    //
    // **Two things went with it.** `forage::banked_or_paid_off` — the *"crossing the effective bar
    // sets the meter to the RAW cost"* jump, which existed only to reconcile a bar the completion
    // predicates did not share — and every caller that passed a reduced bar into an accrue helper.
    // Completion is `progress >= work_cost`, full stop.

    /// **HOW MANY TURNS THIS CREW WOULD NEED TO CLIMB `rung`** — the *projection* half of the wire's
    /// `buildTurnsRemaining`, assembled from exactly the calls the in-flight stamp makes
    /// ([`RungDef::build_cost`], [`RungDef::build_balance`], then [`build_turns_remaining`]) so a
    /// quote for a job nobody has started cannot be arithmetic the running build would disagree
    /// with.
    ///
    /// **It exists because "nothing is being built" is the state the compose sheet is looking at**
    /// (`docs/plan_unit_costed_work.md` §11). `workCost` answers *what does this job cost*; this
    /// answers *what would my people take to finish it*, which is the half that makes the arc's
    /// thesis legible — put more hands on it and watch the number fall. The client cannot derive it:
    /// it holds neither the crew's output, nor the floor multiplier, nor the kit's contribution. Same
    /// division of labour, and the same "always meaningful, never zero-because-not-started" rule, as
    /// `HerdTelemetryState.penUpkeep`.
    ///
    /// `banked` is the work already on **that rung's** meter — [`RUNG_UNSTARTED`] for the ordinary
    /// pre-commit case, and the real figure for a build the player walked away from, so the quote
    /// agrees with the `workDone` / `workCost` pair published beside it.
    ///
    /// `gate` is the caller's composed gate, exactly as [`RungDef::build_accrual`] takes its
    /// `eligible`: the web supplies the rung's own site / ceiling / knowledge / ownership terms,
    /// **and which of them refused** ([`BuildGate::first_refusal`]). **A projection must never quote
    /// a rung the gates would refuse**, so a caller that cannot answer one of them passes that
    /// term's cause and the wire says "no estimate" instead of naming a job the player cannot take.
    ///
    /// `None` — no estimate — for a rung with nothing to build, a gate that refuses, or a crew that
    /// produces nothing. A meter already at or past the job's cost is [`BUILD_FINISHES_IN_ONE_TURN`],
    /// not `None`: it is an answer.
    // The rung, its per-source price, its meter, and the two things a build crew brings (hands, kit)
    // are all genuinely inputs — the same list `build_cost` + `build_balance` take between them. The
    // **floor** left this list with the floor's term in `build_accrual`: a build crew is not pulling
    // on the source, so there is nothing for it to read.
    #[allow(clippy::too_many_arguments)]
    pub fn projected_build_turns(
        &self,
        rung: &RungDef,
        cost_multiplier: f32,
        banked: f32,
        workers: u32,
        gear_per_worker: f32,
        gate: BuildGate,
        rot_this_turn: f32,
    ) -> Option<BuildTurns> {
        self.projected_build_quote(
            rung,
            cost_multiplier,
            banked,
            workers,
            gear_per_worker,
            gate,
            rot_this_turn,
        )
        .and_then(|quote| quote.turns(workers))
    }

    /// **The same projection, kept as its four terms** — what a band's build chain records so a
    /// source can be dated at its place in the queue rather than on its own
    /// (`docs/plan_standing_upkeep.md` §4.6b). [`Self::projected_build_turns`] is this plus
    /// [`BuildQuote::turns`], so the quote a chain publishes and the quote a lone source publishes
    /// cannot be different arithmetic.
    #[allow(clippy::too_many_arguments)] // the same list its `_turns` twin takes
    pub fn projected_build_quote(
        &self,
        rung: &RungDef,
        cost_multiplier: f32,
        banked: f32,
        workers: u32,
        gear_per_worker: f32,
        gate: BuildGate,
        rot_this_turn: f32,
    ) -> Option<BuildQuote> {
        // **THE JOB, WHOLE** — the kit is a term of the `balance` below and never of this
        // (`docs/plan_standing_upkeep.md` §4.8).
        let cost = rung.build_cost(cost_multiplier)?;
        // **Quoted NET OF THE ROT, exactly as the live stamp is** — never net of the maintenance
        // rate, which the site's own crew owes whatever this crew does. `rot_this_turn` is the
        // **source's** live bleed ([`RungDef::meter_rot`] on the meter at risk), so a quote and the
        // card beside it describe one number. On ground nobody has started there is nothing banked
        // and therefore nothing to rot, so the answer is `work_cost / the pool's supply`.
        // **A PROJECTION IS QUOTED AT FULL MATERIAL COVERAGE**, deliberately: it answers *"what
        // would it cost to start"* for a rung this source is **not** building, so no settlement has
        // handed it a share and there is none to read. The compose sheet's own material line is the
        // `⌃` track's `buildMaterialCost` read against the band's `materialStore`, which is the
        // surface that says *"you have 12 hurdles; it will stall at about a third"*.
        let balance = rung.build_balance(
            rung.verb_id(),
            gate.holds(),
            workers,
            gear_per_worker,
            rot_this_turn,
            FULLY_SERVED,
        );
        // **A quoted crew that cannot out-raise the rot never gets there** — the same standing fact
        // a running build states, so a projection says so rather than withholding the line. And a
        // quote for a rung with **work already banked on it** answers even at a crew of zero: the
        // player paid for that work, so *"it holds"* / *"it is losing ground"* is the news.
        Some(BuildQuote {
            cost,
            banked,
            balance,
            gate,
            // **A projection quotes ONE rung** — the one this source would climb next — so it lays no
            // legs and `work_remaining` falls back to this rung's own remainder. It is a *"what would
            // it cost to start"* answer, and the player has declared no destination for it to chain to.
            legs: Vec::new(),
            material_coverage: FULLY_SERVED,
        })
    }

    /// **The reference job every build-quantum readout is quoted against**, in work units — the
    /// [`LadderConfig::reference_build_rung`]'s own `work_cost`: the number is the ladder's rather
    /// than the readout's, so a retune of the rung moves every readout with it.
    pub fn reference_build_cost(&self) -> f32 {
        self.reference_build_rung()
            .build_cost(RUNG_COST_UNSCALED)
            .expect("the reference rung is an investment — it has a build meter")
    }

    /// **WHAT THERE IS TO LEARN, DERIVED FROM THE LADDER AND NOTHING ELSE** — one entry per
    /// knowledge a rung *teaches*, in the rungs' own declaration order.
    ///
    /// ⛔ **NOTHING HERE IS AUTHORED; ALL OF IT FALLS OUT OF `earns_knowledge` / `unlock_knowledge`.**
    /// A knowledge belongs to the branch of the rung that teaches it and sits at that rung's `order`
    /// — which is the only pair of facts a reader needs to place it in a column and in that column's
    /// chain — and it is a STEP exactly when some rung's `unlock_knowledge` names it. That last one
    /// is what makes a knowledge that gates no rung hang off the bottom of its branch rather than sit in its
    /// chain, and it *falls out* rather than being declared, so a knowledge that stops gating a rung
    /// stops being a step with no second table to remember.
    ///
    /// **The crafts are deliberately absent.** No rung teaches one — a bench does, per item finished
    /// — so they carry no branch and no order, and they ride their own `CraftKnowledgeState` list.
    ///
    /// The first rung that teaches a knowledge wins, which is the honest reading of *"the step that
    /// teaches it"* for a knowledge two rungs could earn; the ladder ships none such today.
    pub fn knowledge_roster(&self) -> Vec<LadderKnowledgeEntry<'_>> {
        let mut roster: Vec<LadderKnowledgeEntry<'_>> = Vec::new();
        for rung in &self.rungs {
            for name in rung.taught_lessons() {
                if roster.iter().any(|entry| entry.knowledge == name) {
                    continue;
                }
                roster.push(LadderKnowledgeEntry {
                    knowledge: name,
                    branch: rung.branch.as_str(),
                    area: self.branch_area(rung.branch),
                    order: rung.order,
                    is_step: self.knowledge_gates_a_rung(name),
                    discovery_id: discovery_id_for(name)
                        .expect("a taught knowledge resolves to a discovery (validated at load)"),
                });
            }
        }
        // The knowledges no rung teaches but the config files under a branch of their own — the
        // roaming skills and the rot-taught `storage`. Appended after the rung-taught ones, in the
        // config's declared order; a step exactly when a rung waits on it, as above.
        for standalone in &self.standalone_knowledges {
            roster.push(LadderKnowledgeEntry {
                knowledge: standalone.knowledge.as_str(),
                branch: standalone.branch.as_str(),
                area: standalone.area.as_str(),
                order: standalone.order,
                is_step: self.knowledge_gates_a_rung(&standalone.knowledge),
                discovery_id: discovery_id_for(&standalone.knowledge)
                    .expect("a standalone knowledge resolves to a discovery (validated at load)"),
            });
        }
        roster
    }

    /// **Does any rung wait on this knowledge?** The whole of the step-vs-capability distinction,
    /// asked of the config rather than of a list beside it.
    fn knowledge_gates_a_rung(&self, knowledge: &str) -> bool {
        self.rungs
            .iter()
            .any(|rung| rung.unlock_knowledge.as_deref() == Some(knowledge))
    }

    /// **THE RUNG THIS ONE'S LESSON OPENS** — the rung on the **same branch** whose
    /// `unlock_knowledge` names what `rung` teaches. The ladder lookup behind *you learn a rung by
    /// practising where that rung could be built*: a caller that wants to know whether a lesson is
    /// worth anything on this ground asks the ladder which rung the lesson buys, and then asks
    /// [`crate::forage::rung_site_refusal`] whether the ground takes it.
    ///
    /// **Branch-scoped, unlike [`Self::knowledge_gates_a_rung`]**, which asks the whole ladder
    /// whether a name is a *step* at all. Here the question is which rung the practitioner is
    /// climbing towards, and a rung belongs to exactly one [`BranchId`] — the same fact
    /// [`RungDef::knowledge_accrual`] leans on for *"the two webs cannot cross-teach"*. Two branches
    /// that ever shared a knowledge name would otherwise hand back the wrong ladder's rung.
    ///
    /// `None` when the rung teaches nothing (`earns_knowledge: null`) or when nothing on its branch
    /// waits on the lesson — a **capability**, learned for its own sake. Both readings mean *there
    /// is no rung for the ground to refuse*, so a caller composing a site gate treats `None` as
    /// permissive.
    pub fn rung_unlocked_by_lesson(&self, rung: &RungDef) -> Option<&RungDef> {
        let lesson = rung.earns_knowledge.as_deref()?;
        self.rungs.iter().find(|other| {
            other.branch == rung.branch && other.unlock_knowledge.as_deref() == Some(lesson)
        })
    }

    /// **THE SUBJECT AREA A BRANCH SITS UNDER** — the one accessor every reader goes through, so
    /// the day an area is *derived* rather tha declared only this body changes.
    ///
    /// `""` when the branch has no descriptor, or one naming no area. That is a **live fallback and
    /// not an error**: the knowledge still draws, under the client's fallback heading
    /// (`docs/plan_knowledge_rows.md` §5). A knowledge that vanishes because a config edit was
    /// incomplete is the worst failure this screen has, and it is one it has shipped once.
    pub fn branch_area(&self, branch: impl Into<BranchId>) -> &str {
        self.branches
            .get(&branch.into())
            .map(|def| def.area.as_str())
            .unwrap_or(NO_SUBJECT_AREA)
    }

    /// A rung by branch + id, if it exists.
    pub fn find(&self, branch: impl Into<BranchId>, id: &str) -> Option<&RungDef> {
        let branch = branch.into();
        self.rungs
            .iter()
            .find(|rung| rung.branch == branch && rung.id == id)
    }

    /// **A rung by its identity**, if the config defines it.
    pub fn rung_by_id(&self, rung: RungId) -> Option<&RungDef> {
        self.find(rung.branch, rung.id_str())
    }

    /// **THE BRANCH'S DESCRIPTOR**, if the config declares one.
    pub fn branch_def(&self, branch: impl Into<BranchId>) -> Option<&BranchDef> {
        self.branches.get(&branch.into())
    }

    /// **WHAT KIND OF SOURCE A BRANCH'S RUNGS ARE RAISED ON** — `None` for a branch the config does
    /// not declare.
    pub fn source_kind(&self, branch: impl Into<BranchId>) -> Option<SourceKind> {
        self.branch_def(branch).map(|def| def.source)
    }

    /// **EVERY BRANCH OF ONE KIND**, in the config's own order ([`Self::branches_in_config_order`]).
    pub fn branches_of(&self, kind: SourceKind) -> impl Iterator<Item = BranchId> + '_ {
        self.branches_in_config_order()
            .into_iter()
            .filter(move |branch| self.source_kind(*branch) == Some(kind))
    }

    /// **THE ONE BRANCH OF A SINGLETON KIND** — `patch`, `herd` and `road` each have exactly one
    /// (validated), so a source of that kind names its ladder without anyone spelling the branch.
    /// For `deposit` and `tile`, where there may be several, it answers the first the config lists;
    /// a caller that knows which one it means asks for it by id.
    pub fn branch_of_kind(&self, kind: SourceKind) -> BranchId {
        self.branches_of(kind)
            .next()
            .unwrap_or_else(|| panic!("the ladder declares no `{}` branch", kind.as_str()))
    }

    /// **EVERY DECLARED BRANCH, IN THE ORDER THE CONFIG'S RUNG LIST FIRST NAMES IT** — the config's
    /// own position, which is the order a published catalog must keep (the interner's numbering is
    /// not deterministic, and the descriptor map is alphabetical). A declared branch no rung names
    /// follows, alphabetically; [`Self::validate`] refuses one, so that tail is empty on any loaded
    /// ladder.
    pub fn branches_in_config_order(&self) -> Vec<BranchId> {
        let mut ordered: Vec<BranchId> = Vec::new();
        for rung in &self.rungs {
            if !ordered.contains(&rung.branch) {
                ordered.push(rung.branch);
            }
        }
        for branch in self.branches.keys() {
            if !ordered.contains(branch) {
                ordered.push(*branch);
            }
        }
        ordered
    }

    /// **A BRANCH'S RUNGS IN LADDER ORDER**, bottom first — the config's own `order`, never the
    /// order the records happen to be listed in.
    pub fn rungs_of(&self, branch: impl Into<BranchId>) -> Vec<&RungDef> {
        let branch = branch.into();
        let mut rungs: Vec<&RungDef> = self
            .rungs
            .iter()
            .filter(|rung| rung.branch == branch)
            .collect();
        rungs.sort_by_key(|rung| rung.order);
        rungs
    }

    /// **THE RUNG A BRANCH STANDS ON BEFORE ANY WORK IS DONE** — the order-1 record, which
    /// [`Self::validate`] guarantees exists exactly once per branch.
    pub fn root_of(&self, branch: impl Into<BranchId>) -> Option<&RungDef> {
        let branch = branch.into();
        self.rungs
            .iter()
            .find(|rung| rung.branch == branch && rung.order == FIRST_RUNG_ORDER)
    }

    /// **THE RUNG DIRECTLY ABOVE `rung` ON ITS BRANCH** — `None` at the top. The ladder is strictly
    /// sequential (`order + 1`), so this is a lookup by order, not a walk of `requires_rung`.
    pub fn above_rung(&self, rung: &RungDef) -> Option<&RungDef> {
        self.rungs
            .iter()
            .find(|other| other.branch == rung.branch && other.order == rung.order + 1)
    }

    /// **WHAT KIND OF SOURCE `verb` BUILDS ON** - the branch's declared [`SourceKind`], which is the
    /// whole of what the retired the retired coded validators /
    /// `valid_for_extract` exhaustive matches said, now read from the config.
    pub fn verb_source_kind(&self, verb: VerbId) -> Option<SourceKind> {
        self.rung_for_verb(verb)
            .and_then(|rung| self.source_kind(rung.branch))
    }

    /// **THE RUNG THAT `verb` BUILDS** — verbs are globally unique ([`Self::validate`]), so a verb
    /// names exactly one rung of exactly one branch.
    pub fn rung_for_verb(&self, verb: VerbId) -> Option<&RungDef> {
        self.rungs
            .iter()
            .find(|rung| rung.verb.as_deref() == Some(verb.as_str()))
    }

    /// Invariants a ladder must satisfy to be drivable. A ladder that breaks one doesn't crash — it
    /// quietly stops a rung being reachable, or reads a rung's dial off the wrong record, which is
    /// exactly the failure mode config validation exists to catch.
    pub fn validate(&self) -> Result<(), LadderConfigError> {
        validate_knowledge(&self.knowledge)?;
        self.validate_areas()?;
        if !self.route_traffic.work_per_link_tile_per_turn.is_finite()
            || self.route_traffic.work_per_link_tile_per_turn <= 0.0
        {
            return Err(LadderConfigError::Invalid {
                field: "route_traffic.work_per_link_tile_per_turn".to_string(),
                constraint: "wear a road in at a finite, positive rate — at zero, traffic never \
                             raises a route and the whole branch sits at its floor for ever, while \
                             the dial still reads live"
                    .to_string(),
                value: self.route_traffic.work_per_link_tile_per_turn.to_string(),
            });
        }
        if !self.route_traffic.work_per_worker_tile.is_finite()
            || self.route_traffic.work_per_worker_tile <= 0.0
        {
            return Err(LadderConfigError::Invalid {
                field: "route_traffic.work_per_worker_tile".to_string(),
                constraint: "wear a road in under marching people at a finite, positive rate — at \
                             zero every band, scout, hunt party and trade shipment in the game \
                             crosses the ground without leaving a mark on it, while the dial still \
                             reads live"
                    .to_string(),
                value: self.route_traffic.work_per_worker_tile.to_string(),
            });
        }
        if !self.route_traffic.work_per_herd_tile.is_finite()
            || self.route_traffic.work_per_herd_tile <= 0.0
        {
            return Err(LadderConfigError::Invalid {
                field: "route_traffic.work_per_herd_tile".to_string(),
                constraint:
                    "wear a game trail in under migrating herds at a finite, positive rate \
                             — at zero every herd walks its corridor cycle after cycle without \
                             leaving a mark on the ground, while the dial still reads live"
                        .to_string(),
                value: self.route_traffic.work_per_herd_tile.to_string(),
            });
        }
        let mut counted_by: BTreeMap<(&str, &str), &str> = BTreeMap::new();
        for rung in &self.rungs {
            let sides = [
                ("build", rung.build.as_ref().map(|b| &b.counts_by)),
                ("upkeep", rung.upkeep.as_ref().map(|u| &u.counts_by)),
            ];
            for (side, counts_by) in sides {
                for (id, axis) in counts_by.into_iter().flatten() {
                    let first = *counted_by.entry((side, id.as_str())).or_insert(axis);
                    if first != axis {
                        return Err(LadderConfigError::Invalid {
                            field: format!(
                                "rungs[{}:{}].{side}.counts_by[{id}]",
                                rung.branch.as_str(),
                                rung.id
                            ),
                            constraint: format!(
                                "agree with every other rung counting `{id}` on its {side} side \
                                 (already counted by `{first}`): one material has one counting axis"
                            ),
                            value: axis.clone(),
                        });
                    }
                }
            }
        }
        let counting = &self.material_counting;
        if !counting.standard_reading.is_finite() || counting.standard_reading <= 0.0 {
            return Err(LadderConfigError::Invalid {
                field: "material_counting.standard_reading".to_string(),
                constraint:
                    "be finite and > 0 — it is the divisor every counted unit is read against"
                        .to_string(),
                value: counting.standard_reading.to_string(),
            });
        }
        if !counting.floor_reading.is_finite()
            || counting.floor_reading <= 0.0
            || counting.floor_reading > counting.standard_reading
        {
            return Err(LadderConfigError::Invalid {
                field: "material_counting.floor_reading".to_string(),
                constraint: "be finite, > 0 and <= standard_reading — a zero floor would let a \
                             worthless unit cost infinitely many"
                    .to_string(),
                value: counting.floor_reading.to_string(),
            });
        }
        if self.route_range.base_tiles == 0 {
            return Err(LadderConfigError::Invalid {
                field: "route_range.base_tiles".to_string(),
                constraint:
                    "hold a base range of at least one tile — at zero every road is priced \
                             as remote, which is a threshold that has stopped being one"
                        .to_string(),
                value: self.route_range.base_tiles.to_string(),
            });
        }
        if !self.route_range.remote_cost_multiplier.is_finite()
            || self.route_range.remote_cost_multiplier < 1.0
        {
            return Err(LadderConfigError::Invalid {
                field: "route_range.remote_cost_multiplier".to_string(),
                constraint: "cost a remote road at least what the rung says — below one, distance \
                             would make a far road CHEAPER than the same road beside its keeper, \
                             which inverts the whole term"
                    .to_string(),
                value: self.route_range.remote_cost_multiplier.to_string(),
            });
        }
        if self.route_traffic.herd_disuse_grace_turns < self.route_traffic.disuse_grace_turns {
            return Err(LadderConfigError::Invalid {
                field: "route_traffic.herd_disuse_grace_turns".to_string(),
                constraint: format!(
                    "forgive at least as many idle turns as a people trail does ({}) — a game \
                     trail may outlast a road people wore, never fade faster than one",
                    self.route_traffic.disuse_grace_turns
                ),
                value: self.route_traffic.herd_disuse_grace_turns.to_string(),
            });
        }
        if !self.route_traffic.disuse_loss_per_turn.is_finite()
            || self.route_traffic.disuse_loss_per_turn <= 0.0
        {
            return Err(LadderConfigError::Invalid {
                field: "route_traffic.disuse_loss_per_turn".to_string(),
                constraint:
                    "give up a finite, positive amount of a free road every idle turn — at \
                             zero a trail nobody has walked in a thousand turns is still a trail, \
                             the ledger keeps every one it ever laid, and the dial that says \
                             otherwise still reads live"
                        .to_string(),
                value: self.route_traffic.disuse_loss_per_turn.to_string(),
            });
        }

        self.validate_branches()?;

        let mut seen_ids: HashSet<(BranchId, &str)> = HashSet::new();
        let mut seen_orders: HashSet<(BranchId, u32)> = HashSet::new();
        let mut seen_verbs: HashSet<&str> = HashSet::new();

        for rung in &self.rungs {
            let where_ = format!("rungs[{}:{}]", rung.branch.as_str(), rung.id);
            // `validate_branches` has already required a descriptor for every branch a rung names,
            // so the kind is always present here.
            let source = self
                .source_kind(rung.branch)
                .expect("validate_branches requires every rung's branch to be declared");

            if !seen_ids.insert((rung.branch, rung.id.as_str())) {
                return Err(LadderConfigError::Invalid {
                    field: where_,
                    constraint: "name each rung of a branch exactly once — a duplicate id makes \
                                 every by-name lookup ambiguous"
                        .to_string(),
                    value: format!("id '{}' appears twice", rung.id),
                });
            }
            if u8::try_from(rung.order).is_err() {
                return Err(LadderConfigError::Invalid {
                    field: where_,
                    constraint: format!(
                        "keep a rung's order within {} — a standing stamps the held rung's order \
                         in a byte",
                        u8::MAX
                    ),
                    value: format!("order {}", rung.order),
                });
            }
            if !seen_orders.insert((rung.branch, rung.order)) {
                return Err(LadderConfigError::Invalid {
                    field: where_,
                    constraint: "give each rung of a branch its own order — two rungs on one step \
                                 have no defined sequence"
                        .to_string(),
                    value: format!("order {} appears twice", rung.order),
                });
            }
            if let Some(verb) = rung.verb.as_deref() {
                if !seen_verbs.insert(verb) {
                    return Err(LadderConfigError::Invalid {
                        field: where_,
                        constraint: "give each verb to exactly one rung across the whole ladder — \
                                     a verb names the rung it builds, so two rungs sharing one \
                                     make every command that types it ambiguous"
                            .to_string(),
                        value: format!("verb '{verb}' appears twice"),
                    });
                }
            }
            self.validate_sequence(rung, &where_)?;
            validate_links(rung, &where_)?;
            validate_build(rung, &where_)?;
            validate_tile_rung_is_work_only(rung, source, &where_)?;
            validate_upkeep(rung, source, &where_)?;
            self.validate_upkeep_climbs(rung, &where_)?;
            validate_partial_credit(rung, &where_)?;
            validate_site_requirement(rung, &where_)?;
            validate_route_payoff(rung, source, &where_)?;
            self.validate_route_payoff_climbs(rung, &where_)?;
            validate_extraction_payoff(rung, source, &where_)?;
            self.validate_extraction_payoff_climbs(rung, &where_)?;
            validate_rung_properties(rung, source, &where_)?;
        }

        // Every branch has exactly one order-1 rung — the wild source every ladder starts from. It
        // walks the DECLARED branches, not a coded list: a list literal here is what once left a
        // newly added branch's root rung unchecked.
        for branch in self.branches.keys() {
            let roots = self
                .rungs
                .iter()
                .filter(|rung| rung.branch == *branch && rung.order == FIRST_RUNG_ORDER)
                .count();
            if roots != 1 {
                return Err(LadderConfigError::Invalid {
                    field: format!("rungs[{}]", branch.as_str()),
                    constraint: format!(
                        "give the branch exactly one order-{FIRST_RUNG_ORDER} rung — the wild \
                         source every ladder starts from"
                    ),
                    value: format!("{roots} rungs at order {FIRST_RUNG_ORDER}"),
                });
            }
        }

        // **Every lesson the sim can teach must be PRICED.** Run after the rung loop, so the names
        // are already known to resolve to real discoveries.
        self.validate_lesson_cost_coverage()?;

        for rung in &self.rungs {
            let announced = matches!(
                self.source_kind(rung.branch),
                Some(SourceKind::Patch | SourceKind::Herd)
            );
            if announced && rung.build.is_some() && rung.completed_line.is_none() {
                return Err(LadderConfigError::Invalid {
                    field: format!("rungs[{}:{}].completed_line", rung.branch.as_str(), rung.id),
                    constraint: "word the feed line a completed build posts - the patch and herd \
                                 build arms announce it"
                        .to_string(),
                    value: "missing".to_string(),
                });
            }
            if let Some(required) = rung.ceiling_required {
                if required.branch != rung.branch || self.rung_by_id(required).is_none() {
                    return Err(LadderConfigError::Invalid {
                        field: format!(
                            "rungs[{}:{}].ceiling_required",
                            rung.branch.as_str(),
                            rung.id
                        ),
                        constraint: "name a rung of the same branch".to_string(),
                        value: required.to_string(),
                    });
                }
            }
        }

        // **The traits the engine's payoff tables are keyed by must exist on the kind that uses
        // them**, so `first_rung_with` is infallible: a patch ladder has a `managed` and a `sown`
        // rung (the tended and field blocks), a herd ladder a `managed`, a `domesticated` and an
        // `enclosed` one (the husbandry blocks).
        for (kind, required) in [
            (
                SourceKind::Patch,
                &[RungTrait::Managed, RungTrait::Sown][..],
            ),
            (
                SourceKind::Herd,
                &[
                    RungTrait::Managed,
                    RungTrait::Domesticated,
                    RungTrait::Enclosed,
                ][..],
            ),
            (SourceKind::Road, &[RungTrait::Managed][..]),
        ] {
            let branch = self.branch_of_kind(kind);
            for trait_ in required {
                if !self
                    .rungs_of(branch)
                    .into_iter()
                    .any(|rung| rung.trait_set().has(*trait_))
                {
                    return Err(LadderConfigError::Invalid {
                        field: format!("rungs[{}]", branch.as_str()),
                        constraint: format!(
                            "give the {} branch a rung carrying the `{trait_:?}` trait - the \
                             simulation's payoff tables for that kind are keyed by it",
                            branch.as_str()
                        ),
                        value: "missing".to_string(),
                    });
                }
            }
        }
        // **Every priced lesson must be PLACED on the knowledge roster.** Last, so a structural
        // fault (a missing rung) is reported as itself rather than as the knowledge it orphans.
        self.validate_priced_lessons_are_placed()?;
        Ok(())
    }

    /// **THE BRANCH TABLE IS KIND-LEVEL: every branch declares a [`SourceKind`], and the kinds are
    /// counted.** A patch, a herd and a road each have exactly one ladder (the sim holds one
    /// registry of each); a deposit ladder is at least one (every `extraction.json` row names one);
    /// a tile ladder is optional and unbounded.
    ///
    /// ⛔ **THIS COUNTS KINDS AND NEVER RECOGNISES A NAME.** It replaced a `[plant, animal, route,
    /// forestry, extraction]` literal, which is the shape that let a newly added branch go
    /// unchecked. A rung naming a branch with no descriptor is refused here, because the descriptor
    /// is where the branch says what kind of thing stands on it.
    fn validate_branches(&self) -> Result<(), LadderConfigError> {
        for rung in &self.rungs {
            if !self.branches.contains_key(&rung.branch) {
                return Err(LadderConfigError::Invalid {
                    field: format!("rungs[{}:{}]", rung.branch.as_str(), rung.id),
                    constraint: "name a branch declared in `branches` — the descriptor is where \
                                 the branch says what kind of source its rungs are raised on"
                        .to_string(),
                    value: format!("branch '{}' has no descriptor", rung.branch.as_str()),
                });
            }
        }
        for (branch, def) in &self.branches {
            if def.label.trim().is_empty() {
                return Err(LadderConfigError::Invalid {
                    field: format!("branches[{}].label", branch.as_str()),
                    constraint: "give the branch a player-facing label — the client heads its \
                                 rungs with it"
                        .to_string(),
                    value: "empty".to_string(),
                });
            }
        }
        for kind in SourceKind::ALL {
            let count = self.branches_of(kind).count();
            let (at_least, at_most) = kind.branch_count_bounds();
            if count < at_least || at_most.is_some_and(|most| count > most) {
                let bound = match at_most {
                    Some(most) if most == at_least => format!("exactly {at_least}"),
                    Some(most) => format!("{at_least} to {most}"),
                    None => format!("at least {at_least}"),
                };
                return Err(LadderConfigError::Invalid {
                    field: format!("branches[*].source = {}", kind.as_str()),
                    constraint: format!(
                        "declare {bound} `{}` branch(es) — the simulation holds that many \
                         registries of the kind",
                        kind.as_str()
                    ),
                    value: format!("{count} declared"),
                });
            }
        }
        Ok(())
    }

    /// **EVERY DEPOSIT THE EXTRACTION TABLE NAMES MUST BE WORKED BY A `deposit` BRANCH** — the
    /// cross-file half of the kind-level rule, run at boot where both configs are in scope (on
    /// [`Self::validate_against_materials`]' pattern: `validate` runs inside `from_json_str` and a
    /// `LadderConfig` holds no extraction table).
    pub fn validate_against_extraction(
        &self,
        extraction: &crate::extraction_config::ExtractionConfig,
    ) -> Result<(), LadderConfigError> {
        for (material, def) in extraction.deposits() {
            if self.source_kind(def.branch) != Some(SourceKind::Deposit) {
                return Err(LadderConfigError::Invalid {
                    field: format!("extraction.deposits.{material}.branch"),
                    constraint: "be worked by a ladder branch declared `source: deposit` — a \
                                 deposit on a food web's branch would be a source that pays no \
                                 food standing on a ladder whose every rung is about food"
                        .to_string(),
                    value: def.branch.as_str().to_string(),
                });
            }
        }
        Ok(())
    }

    /// **The display order is a real list, and every branch's area has a place in it.**
    ///
    /// ⛔ **A BRANCH IS NOT REQUIRED TO HAVE A DESCRIPTOR.** A branch that names no area is a *live
    /// fallback* — it draws under the client's fallback heading — so requiring an entry here would
    /// turn that fallback into dead code. The realistic typo is a misspelt **key**, and serde
    /// already catches that at the parse by keying the map on [`BranchId`]; what is left for this
    /// to catch is an area that has nowhere to be drawn.
    fn validate_areas(&self) -> Result<(), LadderConfigError> {
        if self.areas.is_empty() {
            return Err(LadderConfigError::Invalid {
                field: "areas".to_string(),
                constraint: "name at least one subject area — an empty list leaves every branch's \
                             area with nowhere to be drawn, and the whole knowledge screen with no \
                             heading to hang a domain under"
                    .to_string(),
                value: "empty".to_string(),
            });
        }
        let mut seen_areas: HashSet<&str> = HashSet::new();
        for area in &self.areas {
            if area.is_empty() {
                return Err(LadderConfigError::Invalid {
                    field: "areas".to_string(),
                    constraint:
                        "give every subject area a name — the empty token is what a branch \
                                 with NO area reads as, so listing it would make the fallback \
                                 indistinguishable from a declared heading"
                            .to_string(),
                    value: "empty entry".to_string(),
                });
            }
            if !seen_areas.insert(area.as_str()) {
                return Err(LadderConfigError::Invalid {
                    field: "areas".to_string(),
                    constraint: "list each subject area exactly once — a duplicate would draw the \
                                 same heading twice and split its domains between the two"
                        .to_string(),
                    value: format!("'{area}' appears twice"),
                });
            }
        }
        for standalone in &self.standalone_knowledges {
            let where_ = format!("standalone_knowledges[{}]", standalone.knowledge);
            if discovery_id_for(&standalone.knowledge).is_none() {
                return Err(LadderConfigError::Invalid {
                    field: where_,
                    constraint: "name a knowledge the sim resolves to a discovery id — a name \
                                 with no id could never be credited or published"
                        .to_string(),
                    value: standalone.knowledge.clone(),
                });
            }
            if standalone.branch.is_empty() || !seen_areas.contains(standalone.area.as_str()) {
                return Err(LadderConfigError::Invalid {
                    field: where_,
                    constraint: "name a branch token and an area that `areas` gives a position to"
                        .to_string(),
                    value: format!("branch '{}', area '{}'", standalone.branch, standalone.area),
                });
            }
        }
        for (branch, def) in &self.branches {
            let where_ = format!("branches[{}].area", branch.as_str());
            if def.area.is_empty() {
                return Err(LadderConfigError::Invalid {
                    field: where_,
                    constraint: "name the subject area the branch sits under, or declare no \
                                 descriptor at all — an empty area declared is the fallback \
                                 written out longhand, which reads as a choice nobody made"
                        .to_string(),
                    value: "empty".to_string(),
                });
            }
            if !seen_areas.contains(def.area.as_str()) {
                return Err(LadderConfigError::Invalid {
                    field: where_,
                    constraint: "name a subject area that `areas` gives a position to — an area \
                                 with no place in the display order has nowhere to be drawn"
                        .to_string(),
                    value: def.area.clone(),
                });
            }
        }
        Ok(())
    }

    /// **Every knowledge the sim teaches has a price** — each rung's `earns_knowledge` and each of
    /// the crafts ([`crate::crafting::CRAFTS_WITH_A_DISCOVERY`], the coded set a bench can teach).
    ///
    /// **A missing entry is a load failure, not a silent default.** A defaulted lesson would be paced
    /// by whatever the fallback happened to be — a number nobody chose, on a knowledge nobody could
    /// find the dial for — which is the parked-`0` failure mode in a new costume. `knowledge_accrual`
    /// and `credit_craft_lesson` therefore both read the map as total.
    fn validate_lesson_cost_coverage(&self) -> Result<(), LadderConfigError> {
        let taught = self.rungs.iter().flat_map(|rung| rung.taught_lessons());
        let rot_taught = std::iter::once(crate::spoilage::STORAGE_KNOWLEDGE);
        let roaming = crate::roaming_skills::ROAMING_SKILLS.iter().copied();
        let gathering_taught = [
            crate::belief::RITUAL_KNOWLEDGE,
            crate::messengers::MESSENGERS_KNOWLEDGE,
            crate::writing::WRITING_KNOWLEDGE,
        ];
        for name in taught
            .chain(crate::crafting::CRAFTS_WITH_A_DISCOVERY.iter().copied())
            .chain(rot_taught)
            .chain(roaming)
            .chain(gathering_taught)
        {
            if self.knowledge.lesson_cost(name).is_none() {
                return Err(LadderConfigError::Invalid {
                    field: format!("knowledge.lesson_costs[{name}]"),
                    constraint: "price every knowledge the sim can teach — a rung's \
                                 `earns_knowledge` and every craft. A missing cost would pace the \
                                 lesson off a default nobody chose"
                        .to_string(),
                    value: "missing".to_string(),
                });
            }
        }
        Ok(())
    }

    /// **Every knowledge priced in `knowledge.lesson_costs` is PLACED on the roster** - some rung's
    /// taught lessons name it, or a `standalone_knowledges` entry lists it. The crafts
    /// ([`crate::crafting::CRAFTS_WITH_A_DISCOVERY`]) are the one exemption: they ride their own
    /// `CraftKnowledgeState` list.
    ///
    /// **A priced but unplaced knowledge is learnable and invisible**: `storage` was priced and gated
    /// two rungs, but rot teaches it, so no rung's `earns_knowledge` named it and it never reached
    /// [`Self::knowledge_roster`] - the knowledge panel could not show it. A load failure here names
    /// the knowledge rather than shipping a lesson nobody can see.
    fn validate_priced_lessons_are_placed(&self) -> Result<(), LadderConfigError> {
        for name in self.knowledge.lesson_costs.keys() {
            let name = name.as_str();
            let placed = self
                .rungs
                .iter()
                .flat_map(|rung| rung.taught_lessons())
                .any(|taught| taught == name)
                || self
                    .standalone_knowledges
                    .iter()
                    .any(|standalone| standalone.knowledge == name)
                || crate::crafting::CRAFTS_WITH_A_DISCOVERY.contains(&name);
            if !placed {
                return Err(LadderConfigError::Invalid {
                    field: format!("knowledge.lesson_costs[{name}]"),
                    constraint: "place every priced knowledge on the roster - a rung's \
                                 `earns_knowledge`, or a `standalone_knowledges` entry. A priced \
                                 knowledge nobody places is learnable and invisible on the \
                                 knowledge panel"
                        .to_string(),
                    value: "unplaced".to_string(),
                });
            }
        }
        Ok(())
    }

    /// The ladder is strictly sequential: rung 1 requires nothing, and every rung above it names the
    /// rung directly below it (same branch, `order - 1`). A ladder with a hole in it — or with a rung
    /// pointing at something two steps down — is not a ladder (`plan_intensification_ladder.md` §4).
    /// See [`RungDef::requires_rung`] for why this is a claim about the *ladder's shape* and not a
    /// per-source precondition (which is each verb's own coded gate — and which `Sow` deliberately
    /// does not have).
    fn validate_sequence(&self, rung: &RungDef, where_: &str) -> Result<(), LadderConfigError> {
        match (rung.order, rung.requires_rung.as_deref()) {
            (FIRST_RUNG_ORDER, None) => Ok(()),
            (FIRST_RUNG_ORDER, Some(requires)) => Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: format!(
                    "leave `requires_rung` null on the order-{FIRST_RUNG_ORDER} rung — the wild \
                     source sits on nothing"
                ),
                value: format!("requires_rung = '{requires}'"),
            }),
            (_, None) => Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "name the rung below it in `requires_rung` — the ladder is sequential"
                    .to_string(),
                value: format!("order {} with requires_rung = null", rung.order),
            }),
            (order, Some(requires)) => {
                let below = self.find(rung.branch, requires);
                match below {
                    Some(below) if below.order == order - 1 => Ok(()),
                    Some(below) => Err(LadderConfigError::Invalid {
                        field: where_.to_string(),
                        constraint: "require the rung directly below it (order - 1) — the ladder \
                                     has no skipped steps"
                            .to_string(),
                        value: format!(
                            "order {order} requires '{requires}' at order {}",
                            below.order
                        ),
                    }),
                    None => Err(LadderConfigError::Invalid {
                        field: where_.to_string(),
                        constraint: "require a rung that exists on the same branch".to_string(),
                        value: format!("requires_rung = '{requires}'"),
                    }),
                }
            }
        }
    }

    /// **THE UPKEEP LADDER MUST CLIMB — a rung costs at least as much to hold as the rung under it.**
    /// The demand a source owes is [`interpolate`]d over its [`RungStanding`], so a rung declaring
    /// *less* than the one below gives a **negative derived delta**: a half-raised rung would be
    /// cheaper to hold than the finished rung beneath it, and a player would be paid to start a job
    /// they never intend to finish (`docs/plan_standing_upkeep.md` §2.8).
    ///
    /// **The comparison is only made between rungs sharing a [`UpkeepScale`].** Two rungs quoting
    /// their rates in different units would be compared as bare numbers and would report a fault that
    /// is not one, so a branch that mixes scales across a step is **not checked here** rather than
    /// checked wrongly — the ordering it needs is between the *scaled* demands, which are per-source
    /// facts this validator cannot see. **Every shipped step is checked today**, because
    /// `source_load` is the only variant: plant `2.0 → 4.0` and animal `1.0 → 1.0` both climb.
    ///
    /// A rung with **no upkeep** costs [`NO_UPKEEP_DEMAND`] to hold, which nothing can be below, so
    /// the two wild rungs pass by construction.
    /// **A ROUTE RUNG MAY NEVER BUY LESS THAN THE RUNG BELOW IT** — the payoff twin of
    /// [`Self::validate_upkeep_climbs`], and what keeps the *cheaper to travel* half of the ladder's
    /// claim honest.
    ///
    /// Both terms are checked in the direction that makes a rung better:
    /// [`RungRoutePayoff::holds_link_to_tiles`] must not fall, and
    /// [`RungRoutePayoff::friction_multiplier`] must not rise. A rung that cost more per turn and
    /// held a shorter link would be **strictly worse** than the road under it — a rung nobody could
    /// ever have a reason to raise — and the upkeep check would wave it straight through, since
    /// costing more is exactly what *that* check demands. The two guards are opposite halves of one
    /// claim and neither is redundant.
    ///
    /// Cross-branch pairs cannot arise: `requires_rung` resolves within a branch, and only route
    /// rungs carry a payoff at all.
    fn validate_route_payoff_climbs(
        &self,
        rung: &RungDef,
        where_: &str,
    ) -> Result<(), LadderConfigError> {
        let (Some(payoff), Some(requires)) =
            (rung.route_payoff.as_ref(), rung.requires_rung.as_deref())
        else {
            return Ok(());
        };
        let Some(below) = self
            .find(rung.branch, requires)
            .and_then(|below| below.route_payoff.as_ref())
        else {
            return Ok(());
        };
        if payoff.holds_link_to_tiles < below.holds_link_to_tiles {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "hold a link at least as far as the rung below it — a dearer road \
                             reaching less far would be strictly worse than the one under it, and \
                             nothing would ever raise it"
                    .to_string(),
                value: format!(
                    "holds_link_to_tiles {} below {}'s {}",
                    payoff.holds_link_to_tiles, requires, below.holds_link_to_tiles
                ),
            });
        }
        if payoff.friction_multiplier > below.friction_multiplier {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "lose no more in transit than the rung below it — a dearer road \
                             spilling more of what crossed it would be strictly worse than the one \
                             under it"
                    .to_string(),
                value: format!(
                    "friction_multiplier {} above {}'s {}",
                    payoff.friction_multiplier, requires, below.friction_multiplier
                ),
            });
        }
        if payoff.travel_multiplier > below.travel_multiplier {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "be no slower to travel than the rung below it".to_string(),
                value: format!(
                    "travel_multiplier {} above {}'s {}",
                    payoff.travel_multiplier, requires, below.travel_multiplier
                ),
            });
        }
        Ok(())
    }

    /// **A RUNG NEVER REACHES LESS, RENEWS SLOWER OR PAYS A WORKER LESS THAN THE RUNG BELOW IT** —
    /// [`Self::validate_route_payoff_climbs`]'s twin on the two extraction branches, and the same
    /// claim: a rung that costs work to raise, costs work every turn to hold, and buys *less* is a
    /// rung nobody could have a reason to climb, and the upkeep monotonicity check would wave it
    /// straight through because costing more is exactly what that check demands.
    ///
    /// All three terms are checked in the direction that makes a rung better. Two of them are
    /// deliberately allowed to stand still, which is the branch split expressed as a bound rather
    /// than as a rule: a forestry rung holds its recovery at
    /// [`WHOLE_DEPOSIT_REACHED`] while raising the multiplier, and an extraction rung holds the
    /// multiplier at [`REGROWTH_UNCHANGED`] while raising the recovery.
    ///
    /// ⛔ **THERE IS NO `capacity` TERM HERE AND THERE MUST NEVER BE ONE.** Capacity is the terrain's
    /// (`extraction_config::DepositTerrain::capacity`), so the floor `(1 − recovery) × capacity` can
    /// only ever move **down** — see [`RungExtractionPayoff::recovery_fraction`] for the §6 trap this
    /// is the guard against, and `no_rung_on_either_branch_may_raise_capacity` for the test that
    /// pins it.
    fn validate_extraction_payoff_climbs(
        &self,
        rung: &RungDef,
        where_: &str,
    ) -> Result<(), LadderConfigError> {
        let (Some(payoff), Some(requires)) = (
            rung.extraction_payoff.as_ref(),
            rung.requires_rung.as_deref(),
        ) else {
            return Ok(());
        };
        let Some(below) = self
            .find(rung.branch, requires)
            .and_then(|below| below.extraction_payoff.as_ref())
        else {
            return Ok(());
        };
        for (term, above, under) in [
            (
                "yield_per_worker_turn",
                payoff.yield_per_worker_turn,
                below.yield_per_worker_turn,
            ),
            (
                "recovery_fraction",
                payoff.recovery_fraction,
                below.recovery_fraction,
            ),
            (
                "regrowth_multiplier",
                payoff.regrowth_multiplier,
                below.regrowth_multiplier,
            ),
        ] {
            if above < under {
                return Err(LadderConfigError::Invalid {
                    field: format!("{where_}.extraction_payoff.{term}"),
                    constraint: "buy at least as much as the rung below it on every term — a rung \
                                 that costs work to raise and work to hold while paying less, \
                                 reaching less or renewing slower is one nobody could have a reason \
                                 to climb"
                        .to_string(),
                    value: format!("{above} below {requires}'s {under}"),
                });
            }
        }
        Ok(())
    }

    fn validate_upkeep_climbs(
        &self,
        rung: &RungDef,
        where_: &str,
    ) -> Result<(), LadderConfigError> {
        let (Some(upkeep), Some(requires)) = (rung.upkeep.as_ref(), rung.requires_rung.as_deref())
        else {
            return Ok(());
        };
        let Some(below) = self
            .find(rung.branch, requires)
            .and_then(|below| below.upkeep.as_ref())
        else {
            return Ok(());
        };
        if below.scaled_by != upkeep.scaled_by {
            return Ok(());
        }
        if upkeep.work_per_turn < below.work_per_turn {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "cost at least as much per turn as the rung below it — a rung that \
                             holds for less makes the derived delta negative, so a half-raised \
                             rung would be CHEAPER to hold than the finished rung under it"
                    .to_string(),
                value: format!(
                    "upkeep.work_per_turn = {} against '{requires}' at {}",
                    upkeep.work_per_turn, below.work_per_turn
                ),
            });
        }
        // **THE SAME RULE, PER MATERIAL ID** — the material rate interpolates over the standing on
        // exactly the shape the work rate does, so a rung naming *less* of a good than the rung
        // under it gives the identical negative derived delta. **An absent id is `0.0`**, which is
        // what makes the rule total: a rung that stops eating hurdles is claiming a negative
        // remainder for the half-raised positions between the two.
        for (id, rate) in &upkeep.materials {
            let beneath = below.materials.get(id).copied().unwrap_or(NO_UPKEEP_DEMAND);
            if *rate < beneath {
                return Err(LadderConfigError::Invalid {
                    field: where_.to_string(),
                    constraint: "swallow at least as much of each material per turn as the rung \
                                 below it — a rung that holds for less makes the derived delta \
                                 negative, exactly as it does on the work term"
                        .to_string(),
                    value: format!(
                        "upkeep.materials[{id}] = {rate} against '{requires}' at {beneath}"
                    ),
                });
            }
        }
        // And the other direction: an id the rung BELOW names and this one does not is that same
        // negative delta written by omission, which the loop above cannot see.
        for (id, beneath) in &below.materials {
            if !upkeep.materials.contains_key(id) {
                return Err(LadderConfigError::Invalid {
                    field: where_.to_string(),
                    constraint: "name every material the rung below it swallows — dropping an id \
                                 states a rate of zero against a positive one beneath, which is \
                                 the negative delta stated by omission"
                        .to_string(),
                    value: format!(
                        "upkeep.materials[{id}] absent against '{requires}' at {beneath}"
                    ),
                });
            }
        }
        Ok(())
    }

    /// **EVERY KNOWLEDGE NAME THE LADDER USES IS A TAG, WITH THE ID THE LADDER RESOLVES IT TO** - the
    /// cross-file check run at boot against the tag table that actually loaded. A rung gating on a
    /// knowledge the table has never heard of could never be unlocked; one the table maps to a
    /// different id than the ladder resolved would read one ledger row and teach another.
    pub fn validate_against_knowledge_tags(
        &self,
        tags: &crate::start_profile::StartProfileKnowledgeTags,
    ) -> Result<(), LadderConfigError> {
        let rung_names = self.rungs.iter().flat_map(|rung| {
            [
                ("unlock_knowledge", rung.unlock_knowledge.as_deref()),
                ("earns_knowledge", rung.earns_knowledge.as_deref()),
            ]
            .into_iter()
            .chain(
                rung.site_relaxations
                    .iter()
                    .map(|relaxation| ("site_relaxations", Some(relaxation.knowledge.as_str()))),
            )
            .chain(rung.size_tiers.iter().map(|tier| {
                (
                    "size_tiers.earns_knowledge",
                    tier.earns_knowledge.as_deref(),
                )
            }))
            .chain(
                rung.knowledge_gains
                    .iter()
                    .map(|gain| ("knowledge_gains", Some(gain.knowledge.as_str()))),
            )
            .filter_map(|(field, name)| name.map(|name| (field, name)))
        });
        let standalone = self
            .standalone_knowledges
            .iter()
            .map(|entry| ("standalone_knowledges", entry.knowledge.as_str()));
        for (field, name) in rung_names.chain(standalone) {
            let loaded = tags.get(name).map(|tag| tag.discovery_id());
            if loaded.is_none() || loaded != discovery_id_for(name) {
                return Err(LadderConfigError::Invalid {
                    field: format!("{field} '{name}'"),
                    constraint: "name a knowledge `start_profile_knowledge_tags.json` declares, \
                                 mapped to the discovery id the ladder resolves it to"
                        .to_string(),
                    value: format!("tag table says {loaded:?}"),
                });
            }
        }
        Ok(())
    }

    /// **EVERY MATERIAL THE LADDER NAMES MUST EXIST** — the cross-config reconciliation, run at boot
    /// where the ladder and the materials table are both in scope (`core_sim/src/lib.rs`), on
    /// `EquipmentConfig::validate_against_materials`' own pattern.
    ///
    /// It cannot live in [`Self::validate`]: that runs inside `from_json_str`, on every load path,
    /// and a `LadderConfig` holds no materials table. A rung naming `hurdels` would otherwise parse,
    /// validate, and then draw nothing forever — the improvement raised for free and held for free,
    /// silently, which is the exact failure every bound in this module guards against.
    pub fn validate_against_materials(
        &self,
        materials: &crate::materials_config::MaterialsConfig,
    ) -> Result<(), LadderConfigError> {
        for rung in &self.rungs {
            let where_ = format!("rungs[{}:{}]", rung.branch.as_str(), rung.id);
            let named = rung
                .build_materials()
                .map(|(id, _)| ("build.materials", id))
                .chain(
                    rung.upkeep_materials()
                        .map(|(id, _)| ("upkeep.materials", id)),
                );
            let counted = rung
                .build
                .iter()
                .flat_map(|build| build.counts_by.iter().map(|(id, axis)| ("build", id, axis)))
                .chain(rung.upkeep.iter().flat_map(|upkeep| {
                    upkeep
                        .counts_by
                        .iter()
                        .map(|(id, axis)| ("upkeep", id, axis))
                }));
            for (block, id, axis) in counted {
                let declared = match block {
                    "build" => rung.build_materials().any(|(m, _)| m == id),
                    _ => rung.upkeep_materials().any(|(m, _)| m == id),
                };
                let has_axis = materials
                    .material(id)
                    .is_some_and(|def| def.characteristics.iter().any(|a| a == axis));
                if !declared || !has_axis {
                    return Err(LadderConfigError::Invalid {
                        field: format!("{where_}.{block}.counts_by[{id}]"),
                        constraint: "name a material this block's `materials` declares, counted \
                                     by an axis the materials table gives it"
                            .to_string(),
                        value: axis.clone(),
                    });
                }
            }
            for (block, id) in named {
                if materials.material(id).is_none() {
                    return Err(LadderConfigError::Invalid {
                        field: format!("{where_}.{block}[{id}]"),
                        constraint: "name a material the materials table declares — a rung that \
                                     eats a material nobody defines draws nothing, for ever, with \
                                     no fault reported anywhere"
                            .to_string(),
                        value: "unknown material".to_string(),
                    });
                }
            }
        }
        Ok(())
    }
}

/// The order of the wild rung every branch starts from.
pub const FIRST_RUNG_ORDER: u32 = 1;

/// **A KNOWLEDGE NAME'S DISCOVERY ID, READ FROM `start_profile_knowledge_tags.json`** - the table
/// that maps every knowledge tag to its id. It used to be a coded `match` over the names the sim
/// teaches, which meant a rung teaching a new knowledge needed a Rust edit; the tag table is data,
/// so a new lesson is a row there and a `lesson_costs` entry here.
///
/// This reads the **builtin** table, because `validate` runs inside `from_json_str` where no loaded
/// table is in scope. [`LadderConfig::validate_against_knowledge_tags`] is the boot check that the
/// table actually loaded (an override may replace the file) agrees with it on every name the ladder
/// uses, so the two cannot drift.
fn discovery_id_for(name: &str) -> Option<u32> {
    static BUILTIN_TAGS: std::sync::OnceLock<
        std::sync::Arc<crate::start_profile::StartProfileKnowledgeTags>,
    > = std::sync::OnceLock::new();
    BUILTIN_TAGS
        .get_or_init(crate::start_profile::StartProfileKnowledgeTags::builtin)
        .get(name)
        .map(|tag| tag.discovery_id())
}

/// Bound the ladder's knowledge dials. Both failure modes are silent rather than loud — the ladder
/// parses, and then either every gate is open from turn 1 or none can ever open — which is exactly
/// what config validation is for (the `FaunaConfig::validate` discipline these bounds were moved from,
/// where each web asserted its own copy of them).
fn validate_knowledge(knowledge: &LadderKnowledge) -> Result<(), LadderConfigError> {
    if !knowledge.learn_rate.is_finite() || knowledge.learn_rate <= 0.0 {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "pay a positive amount of practice per worked turn — at `learn_rate <= 0` \
                         no knowledge is ever learned and the whole ladder silently freezes at \
                         rung 1"
                .to_string(),
            value: format!("learn_rate = {}", knowledge.learn_rate),
        });
    }
    for (name, cost) in &knowledge.lesson_costs {
        if !cost.is_finite() || *cost <= 0.0 {
            return Err(LadderConfigError::Invalid {
                field: format!("knowledge.lesson_costs[{name}]"),
                constraint:
                    "cost a positive amount of practice — a free lesson is known before it \
                             is learned, so every gate it holds is open on turn 1"
                        .to_string(),
                value: format!("{cost}"),
            });
        }
    }
    if !knowledge.completion_threshold.is_finite()
        || knowledge.completion_threshold <= 0.0
        || knowledge.completion_threshold > 1.0
    {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "complete at a threshold in (0, 1] — at 0 every knowledge is known before \
                         it is learned, and above 1 no gate can ever open (the ledger clamps \
                         accrual to 1.0)"
                .to_string(),
            value: format!("completion_threshold = {}", knowledge.completion_threshold),
        });
    }
    if !knowledge.craft_lesson_per_item.is_finite() || knowledge.craft_lesson_per_item <= 0.0 {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "pay a positive amount of practice per item crafted — at \
                         `craft_lesson_per_item <= 0` no craft is ever learned and every tool stays \
                         permanently unreachable"
                .to_string(),
            value: format!(
                "craft_lesson_per_item = {}",
                knowledge.craft_lesson_per_item
            ),
        });
    }
    if !knowledge.ritual_lesson_per_gathering.is_finite()
        || knowledge.ritual_lesson_per_gathering <= 0.0
    {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "pay a positive amount of practice per gathering - at \
                         `ritual_lesson_per_gathering <= 0` no gathering ever teaches ritual and \
                         the monument stays permanently unreachable"
                .to_string(),
            value: format!(
                "ritual_lesson_per_gathering = {}",
                knowledge.ritual_lesson_per_gathering
            ),
        });
    }
    if !knowledge.ritual_lesson_per_turn_at_full_tie.is_finite()
        || knowledge.ritual_lesson_per_turn_at_full_tie < 0.0
    {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "pay a finite, non-negative amount of practice per turn at full ancestor \
                         tie - `0` switches the trickle off, a negative rate would unlearn ritual"
                .to_string(),
            value: format!(
                "ritual_lesson_per_turn_at_full_tie = {}",
                knowledge.ritual_lesson_per_turn_at_full_tie
            ),
        });
    }
    for (field, value) in [
        (
            "messengers_lesson_per_turn",
            knowledge.messengers_lesson_per_turn,
        ),
        (
            "messengers_lesson_per_tile",
            knowledge.messengers_lesson_per_tile,
        ),
        (
            "writing_lesson_per_thing",
            knowledge.writing_lesson_per_thing,
        ),
    ] {
        if !value.is_finite() || value < 0.0 {
            return Err(LadderConfigError::Invalid {
                field: "knowledge".to_string(),
                constraint: "pay a finite, non-negative amount of messengers practice - `0` \
                             switches the source off, a negative rate would unlearn it"
                    .to_string(),
                value: format!("{field} = {value}"),
            });
        }
    }
    if !knowledge.writing_lesson_over_room_multiplier.is_finite()
        || knowledge.writing_lesson_over_room_multiplier < 1.0
    {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "multiply the writing practice by a finite factor of at least `1` - a \
                         factor below it would slow the lesson exactly when the books overrun"
                .to_string(),
            value: format!(
                "writing_lesson_over_room_multiplier = {}",
                knowledge.writing_lesson_over_room_multiplier
            ),
        });
    }
    if !knowledge.storage_lesson_rot_turns.is_finite() || knowledge.storage_lesson_rot_turns <= 0.0
    {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "count a positive number of turns of need as one full turn of storage \
                         practice — at `storage_lesson_rot_turns <= 0` the rot ratio is undefined \
                         and storage is never learned"
                .to_string(),
            value: format!(
                "storage_lesson_rot_turns = {}",
                knowledge.storage_lesson_rot_turns
            ),
        });
    }
    if knowledge.storage_kept_age_turns < MIN_STORAGE_KEPT_AGE_TURNS {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: format!(
                "make food count as kept only after at least {MIN_STORAGE_KEPT_AGE_TURNS} turn(s) \
                 in the larder - at 0 every meal would teach storage"
            ),
            value: format!(
                "storage_kept_age_turns = {}",
                knowledge.storage_kept_age_turns
            ),
        });
    }
    if !knowledge.storage_kept_weight.is_finite()
        || knowledge.storage_kept_weight <= 0.0
        || knowledge.storage_kept_weight > MAX_STORAGE_KEPT_WEIGHT
    {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: format!(
                "weigh kept food above 0 and at most {MAX_STORAGE_KEPT_WEIGHT} of rot's practice \
                 - kept food must never teach faster than rot"
            ),
            value: format!("storage_kept_weight = {}", knowledge.storage_kept_weight),
        });
    }
    if !knowledge.storage_lesson_goods_weight.is_finite()
        || knowledge.storage_lesson_goods_weight < 0.0
    {
        return Err(LadderConfigError::Invalid {
            field: "knowledge".to_string(),
            constraint: "weigh goods lost to the open at a finite number of food units a unit of \
                         carry weight, zero or more"
                .to_string(),
            value: format!(
                "storage_lesson_goods_weight = {}",
                knowledge.storage_lesson_goods_weight
            ),
        });
    }
    Ok(())
}

/// The knowledge links (when named) have to be real discoveries — otherwise the rung is unreachable
/// in a way nothing on the map would explain.
///
/// **A VERB IS NO LONGER REQUIRED TO BE ONE THE CODE KNOWS.** It used to have to parse as an
/// a build verb, which made a branch added by config impossible; a verb is an identity now
/// ([`VerbId`]), unique across the ladder, and the coded rungs' verbs are pinned against their
/// a coded verb table in [`LadderConfig::validate`] instead — so a typo on a shipped rung
/// still fails the load, and a new rung's verb is free.
fn validate_links(rung: &RungDef, where_: &str) -> Result<(), LadderConfigError> {
    for (field, knowledge) in [
        ("unlock_knowledge", rung.unlock_knowledge.as_deref()),
        ("earns_knowledge", rung.earns_knowledge.as_deref()),
    ] {
        let Some(knowledge) = knowledge else { continue };
        if discovery_id_for(knowledge).is_none() {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: format!(
                    "name a knowledge the sim has a discovery for in `{field}` (see \
                     `discovery_id_for`)"
                ),
                value: format!("{field} = '{knowledge}'"),
            });
        }
    }
    Ok(())
}

/// Bound the site requirement, in the same spirit as the build dials: its failure modes are **silent**
/// — the rung parses, and then either it can be placed on ground it was meant to refuse, or on none at
/// all. Since scarcity is the whole point of the rule, a requirement that quietly stops constraining is
/// exactly the bug this catches.
/// **A `route_payoff` on every route rung, and on nothing else.**
///
/// The presence rule is the important half. A route rung *without* one is a rung that costs work
/// every turn and buys nothing — **a tax, not a ladder**, which is the exact failure the whole branch
/// was designed around (`docs/plan_standing_upkeep.md` §4.13: `infrastructure_cost` sat authored and
/// unread for 37 terrains precisely because nothing consumed the payoff). Making its absence a load
/// failure is what stops that being re-introduced by a config edit.
///
/// The converse — a payoff on a patch or a herd — is rejected rather than ignored, on
/// `partial_credit`'s rule: a key that parses and does nothing reads to a designer as the seam that
/// would carry a fix.
fn validate_route_payoff(
    rung: &RungDef,
    source: SourceKind,
    where_: &str,
) -> Result<(), LadderConfigError> {
    let is_route = source == SourceKind::Road;
    let Some(payoff) = rung.route_payoff.as_ref() else {
        if is_route {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "state what this route rung BUYS (`route_payoff`) — a rung with a \
                             standing cost and no payoff is a tax rather than a ladder, which is \
                             the failure the route branch exists to avoid"
                    .to_string(),
                value: "missing".to_string(),
            });
        }
        return Ok(());
    };
    if !is_route {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: "declare `route_payoff` on the rungs of a `road` branch only — reach and \
                         friction are properties of a road, and a key that parses and does nothing \
                         reads as the seam that would carry a fix"
                .to_string(),
            value: format!("branch '{}' ({})", rung.branch.as_str(), source.as_str()),
        });
    }
    if !payoff.friction_multiplier.is_finite()
        || !(NO_FRICTION_LEFT..=FRICTION_UNCHANGED).contains(&payoff.friction_multiplier)
    {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.route_payoff.friction_multiplier"),
            constraint: format!(
                "keep the friction multiplier finite and within \
                 {NO_FRICTION_LEFT}..={FRICTION_UNCHANGED} — above {FRICTION_UNCHANGED} a road \
                 would make a haul WORSE than no road, which is not a rung on this ladder"
            ),
            value: payoff.friction_multiplier.to_string(),
        });
    }
    if !(payoff.travel_multiplier > 0.0 && payoff.travel_multiplier <= TRAVEL_UNCHANGED) {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.route_payoff.travel_multiplier"),
            constraint: format!(
                "keep the travel multiplier above 0 and at most {TRAVEL_UNCHANGED}"
            ),
            value: payoff.travel_multiplier.to_string(),
        });
    }
    Ok(())
}

/// **A TILE OR BAND RUNG IS KEPT WITH WORK ALONE, AND THE REFUSAL IS THE POINT.** A tile improvement's
/// keeping is paid by its crew row, which settles work only, so a standing material RATE on either
/// kind would parse, validate, publish a demand and be paid by nobody - the *"looks live but isn't"*
/// failure this file is written against. A BUILD pile is another matter: the build settlement is
/// source-kind blind (the building band's builders draw the pile from that band's own store as the
/// meter climbs, the pen's hurdles exactly), so a tile or band rung may carry one.
fn validate_tile_rung_is_work_only(
    rung: &RungDef,
    source: SourceKind,
    where_: &str,
) -> Result<(), LadderConfigError> {
    if !matches!(source, SourceKind::Tile | SourceKind::Band) {
        return Ok(());
    }
    let upkeep_materials = rung
        .upkeep
        .as_ref()
        .map_or(0, |upkeep| upkeep.materials.len());
    if upkeep_materials > 0 {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.upkeep.materials"),
            constraint:
                "keep a tile improvement with WORK alone - the keeping crew settles no material, \
                 so a standing rate here would publish a demand that nothing ever pays (a BUILD \
                 pile is allowed: the builders draw it)"
                    .to_string(),
            value: format!("{upkeep_materials} material(s)"),
        });
    }
    Ok(())
}

/// **AN `extraction_payoff` ON EVERY FORESTRY AND EXTRACTION RUNG, AND ON NOTHING ELSE** —
/// [`validate_route_payoff`]'s twin, with the same presence rule and the same argument for it: a
/// rung on either of these branches without one is a rung that costs and buys nothing, and a payoff
/// on a patch, a herd or a road is a key that parses and does nothing, which reads to a designer as
/// the seam that would carry a fix.
///
/// **One rule, both branches** — the whole point of §4c is that nothing in the engine asks *which*
/// of the two a rung is on.
fn validate_extraction_payoff(
    rung: &RungDef,
    source: SourceKind,
    where_: &str,
) -> Result<(), LadderConfigError> {
    let works_a_deposit = source == SourceKind::Deposit;
    let Some(payoff) = rung.extraction_payoff.as_ref() else {
        if works_a_deposit {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "state what this rung BUYS (`extraction_payoff`) — a rung with a \
                             standing cost and no payoff is a tax rather than a ladder"
                    .to_string(),
                value: "missing".to_string(),
            });
        }
        return Ok(());
    };
    if !works_a_deposit {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: "declare `extraction_payoff` on the rungs of a `deposit` branch only — a \
                         take rate, a reach and a regrowth multiplier are properties of a deposit, \
                         and a key that parses and does nothing reads as the seam that would carry \
                         a fix"
                .to_string(),
            value: format!("branch '{}' ({})", rung.branch.as_str(), source.as_str()),
        });
    }
    if !payoff.yield_per_worker_turn.is_finite() || payoff.yield_per_worker_turn <= 0.0 {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.extraction_payoff.yield_per_worker_turn"),
            constraint: "pay a finite, positive amount per worker-turn — a zero is a refusal \
                         branch the sim does not have, and the free floor of both branches has to \
                         be workable BARE-HANDED or the material economy can never start"
                .to_string(),
            value: payoff.yield_per_worker_turn.to_string(),
        });
    }
    if !payoff.recovery_fraction.is_finite()
        || !(NO_DEPOSIT_REACHED..=WHOLE_DEPOSIT_REACHED).contains(&payoff.recovery_fraction)
    {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.extraction_payoff.recovery_fraction"),
            constraint: format!(
                "keep the reach finite and within \
                 {NO_DEPOSIT_REACHED}..={WHOLE_DEPOSIT_REACHED} — it is the share of the deposit \
                 this rung can ever get out, and the floor it sets is \
                 (1 - it) x the terrain's capacity"
            ),
            value: payoff.recovery_fraction.to_string(),
        });
    }
    if !payoff.regrowth_multiplier.is_finite() || payoff.regrowth_multiplier < REGROWTH_UNCHANGED {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.extraction_payoff.regrowth_multiplier"),
            constraint: format!(
                "keep the multiplier finite and at least {REGROWTH_UNCHANGED} — below it a rung \
                 would make the ground renew WORSE than leaving it alone, which is not a rung on \
                 either of these ladders"
            ),
            value: payoff.regrowth_multiplier.to_string(),
        });
    }
    Ok(())
}

/// **THE RUNG'S OWN PROPERTIES ARE CONSISTENT WITH ITS BRANCH'S KIND.** Each is a lever the engine
/// reads for one kind of source, and a lever on a rung where nothing reads it is the "parses and does
/// nothing" shape this file refuses everywhere else.
fn validate_rung_properties(
    rung: &RungDef,
    source: SourceKind,
    where_: &str,
) -> Result<(), LadderConfigError> {
    validate_size_tiers_and_gains(rung, source, where_)?;
    for (field, text) in [
        ("label", &rung.label),
        ("label_fallback", &rung.label_fallback),
    ] {
        if text.trim().is_empty() {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.{field}"),
                constraint: "word the rung for the feed — a slip or a loss line is built from it"
                    .to_string(),
                value: "empty".to_string(),
            });
        }
    }
    match (rung.build.is_some(), rung.feed_channel.as_deref()) {
        (true, None) => {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.feed_channel"),
                constraint:
                    "name the feed channel a raised or lost rung's events ride - a rung with \
                             a `build` has events to put somewhere"
                        .to_string(),
                value: "missing".to_string(),
            });
        }
        (false, Some(channel)) => {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.feed_channel"),
                constraint:
                    "declare a feed channel only on a rung with a `build` - a rung nothing \
                             raises or loses has no events of its own"
                        .to_string(),
                value: channel.to_string(),
            });
        }
        (true, Some(channel)) if feed_channel_from_token(channel).is_none() => {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.feed_channel"),
                constraint: format!(
                    "ride one of the channels a build may use ({})",
                    RUNG_FEED_CHANNELS
                        .iter()
                        .map(|kind| kind.as_str())
                        .collect::<Vec<_>>()
                        .join(", ")
                ),
                value: channel.to_string(),
            });
        }
        _ => {}
    }
    let mut seen: HashSet<RungTrait> = HashSet::new();
    for trait_ in &rung.traits {
        if !seen.insert(*trait_) {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.traits"),
                constraint: "list each trait once".to_string(),
                value: format!("{trait_:?} appears twice"),
            });
        }
    }
    let gates = [
        ("requires_work_room", rung.requires_work_room),
        ("requires_crop", rung.requires_crop),
        ("requires_held_rung_below", rung.requires_held_rung_below),
        ("requires_ownership", rung.requires_ownership),
        ("places_source", rung.places_source),
    ];
    if rung.verb.is_none() {
        if let Some((field, _)) = gates.iter().find(|(_, set)| *set) {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.{field}"),
                constraint: "state a gate only on a rung a verb raises — a gate is the refusal \
                             that verb is judged by, and a rung with no `verb` is never judged"
                    .to_string(),
                value: "true on a rung with `verb: null`".to_string(),
            });
        }
        if rung.cost_scale != CostScale::Unscaled {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.cost_scale"),
                constraint: "scale the price of a rung a verb raises — a rung with no `verb` is \
                             not priced per source"
                    .to_string(),
                value: rung.cost_scale.as_str().to_string(),
            });
        }
    }
    if let Some(needs) = rung.cost_scale.source_kind() {
        if needs != source {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.cost_scale"),
                constraint: format!(
                    "use a scale whose measure the branch's source has — `{}` reads a {}, and \
                     this branch holds a {}",
                    rung.cost_scale.as_str(),
                    needs.as_str(),
                    source.as_str()
                ),
                value: rung.cost_scale.as_str().to_string(),
            });
        }
    }
    for (field, set) in [
        ("requires_crop", rung.requires_crop),
        ("places_source", rung.places_source),
    ] {
        if set && source != SourceKind::Patch {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.{field}"),
                constraint:
                    "declare this on a `patch` branch only — a crop is a patch's, and only \
                             a patch can be placed by sowing"
                        .to_string(),
                value: format!("branch source is {}", source.as_str()),
            });
        }
    }
    Ok(())
}

/// A road that spills nothing in transit — [`RungRoutePayoff::friction_multiplier`]'s floor.
pub const NO_FRICTION_LEFT: f32 = 0.0;
/// A road that takes nothing off the base friction — the multiplier's ceiling, and the **game
/// trail**'s live reading rather than a parked dial.
pub const FRICTION_UNCHANGED: f32 = 1.0;
/// Travel no faster than over the bare terrain: the multiplier of no road, and the ceiling of any.
pub const TRAVEL_UNCHANGED: f32 = 1.0;

/// **SIZE TIERS AND KNOWLEDGE GAINS ARE ENCLOSED-HERD CONFIG, VALIDATED AT BOOT** - a tier reads a
/// fence's rings, so only an `enclosed` rung can declare one; gains are positive finite multipliers
/// on a herd's regrowth rate; every lesson named resolves to a discovery.
fn validate_size_tiers_and_gains(
    rung: &RungDef,
    source: SourceKind,
    where_: &str,
) -> Result<(), LadderConfigError> {
    if !rung.size_tiers.is_empty() && !rung.trait_set().has(RungTrait::Enclosed) {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.size_tiers"),
            constraint: "sit on an `enclosed` rung - a size tier reads how far the fence has been \
                         extended"
                .to_string(),
            value: format!("{} tier(s)", rung.size_tiers.len()),
        });
    }
    let mut last_rings = 0;
    for (index, tier) in rung.size_tiers.iter().enumerate() {
        let at = format!("{where_}.size_tiers[{index}]");
        if tier.id.trim().is_empty()
            || tier.label.trim().is_empty()
            || tier.label_fallback.trim().is_empty()
        {
            return Err(LadderConfigError::Invalid {
                field: at,
                constraint: "name the tier (`id`, `label`, `label_fallback`) - the feed and the \
                             panels are worded from them"
                    .to_string(),
                value: "empty".to_string(),
            });
        }
        if tier.min_rings <= last_rings {
            return Err(LadderConfigError::Invalid {
                field: at,
                constraint:
                    "list tiers with `min_rings` strictly ascending from at least 1 - ring \
                             0 is the pen itself, and two tiers on one footprint are one tier"
                        .to_string(),
                value: format!("min_rings = {}", tier.min_rings),
            });
        }
        last_rings = tier.min_rings;
        if !tier.keeper_ratio_gain.is_finite() || tier.keeper_ratio_gain <= 0.0 {
            return Err(LadderConfigError::Invalid {
                field: at,
                constraint: "set a finite `keeper_ratio_gain` above 0 - it divides the keeper load"
                    .to_string(),
                value: format!("keeper_ratio_gain = {}", tier.keeper_ratio_gain),
            });
        }
        if let Some(name) = tier.earns_knowledge.as_deref() {
            if discovery_id_for(name).is_none() {
                return Err(LadderConfigError::Invalid {
                    field: format!("{at}.earns_knowledge"),
                    constraint: "name a knowledge the sim has a discovery for (see \
                                 `discovery_id_for`)"
                        .to_string(),
                    value: format!("earns_knowledge = '{name}'"),
                });
            }
        }
    }
    if !rung.knowledge_gains.is_empty() && source != SourceKind::Herd {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.knowledge_gains"),
            constraint: "sit on a herd rung - a gain scales a herd's regrowth rate".to_string(),
            value: format!("{} gain(s)", rung.knowledge_gains.len()),
        });
    }
    for (index, gain) in rung.knowledge_gains.iter().enumerate() {
        let at = format!("{where_}.knowledge_gains[{index}]");
        if discovery_id_for(&gain.knowledge).is_none() {
            return Err(LadderConfigError::Invalid {
                field: format!("{at}.knowledge"),
                constraint: "name a knowledge the sim has a discovery for (see `discovery_id_for`)"
                    .to_string(),
                value: format!("knowledge = '{}'", gain.knowledge),
            });
        }
        if !gain.regrowth_gain.is_finite() || gain.regrowth_gain <= 0.0 {
            return Err(LadderConfigError::Invalid {
                field: at,
                constraint: "set a finite `regrowth_gain` above 0 - it multiplies the herd's \
                             regrowth rate"
                    .to_string(),
                value: format!("regrowth_gain = {}", gain.regrowth_gain),
            });
        }
    }
    Ok(())
}

fn validate_site_requirement(rung: &RungDef, where_: &str) -> Result<(), LadderConfigError> {
    if rung.site_requirement.is_none() && !rung.site_relaxations.is_empty() {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.site_relaxations"),
            constraint:
                "relax a site rule the rung has - a rung with `site_requirement: null` asks \
                         nothing of the site, so there is nothing for a lesson to loosen"
                    .to_string(),
            value: format!("{} relaxation(s)", rung.site_relaxations.len()),
        });
    }
    for (index, relaxation) in rung.site_relaxations.iter().enumerate() {
        if discovery_id_for(&relaxation.knowledge).is_none() {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.site_relaxations[{index}].knowledge"),
                constraint: "name a knowledge the sim has a discovery for (see `discovery_id_for`)"
                    .to_string(),
                value: format!("knowledge = '{}'", relaxation.knowledge),
            });
        }
        validate_one_site_requirement(
            &relaxation.site_requirement,
            &format!("{where_}.site_relaxations[{index}]"),
        )?;
    }
    match rung.site_requirement.as_ref() {
        Some(site) => validate_one_site_requirement(site, where_),
        None => Ok(()),
    }
}

fn validate_one_site_requirement(
    site: &RungSiteRequirement,
    where_: &str,
) -> Result<(), LadderConfigError> {
    if !site.min_forage_capacity.is_finite() || site.min_forage_capacity < NO_FORAGE_CAPACITY {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: format!(
                "set a finite fertility floor of at least {NO_FORAGE_CAPACITY} — the floor is                  compared against a tile's `forage.capacity_by_biome`, which is never negative"
            ),
            value: format!("min_forage_capacity = {}", site.min_forage_capacity),
        });
    }
    if !site.min_deposit_capacity.is_finite() || site.min_deposit_capacity < NO_DEPOSIT_FLOOR {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: format!(
                "set a finite deposit floor of at least {NO_DEPOSIT_FLOOR} — the floor is compared \
                 against a tile's `extraction.json` capacity for this source's own material, which \
                 is never negative"
            ),
            value: format!("min_deposit_capacity = {}", site.min_deposit_capacity),
        });
    }
    if !site.min_belief.is_finite() || site.min_belief < NO_BELIEF {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: format!(
                "set a finite belief floor of at least {NO_BELIEF} - the floor is compared against \
                 the belief standing on the tile, which is never negative"
            ),
            value: format!("min_belief = {}", site.min_belief),
        });
    }
    if site.min_forage_capacity <= NO_FORAGE_CAPACITY
        && site.min_deposit_capacity <= NO_DEPOSIT_FLOOR
        && site.min_belief <= NO_BELIEF
        && !site.requires_fresh_water
        && !site.requires_gathering_site
    {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: "require SOMETHING of the site, or state `site_requirement: null` — a                          requirement that admits every tile reads as a placement rule while being                          none, which is how a rung's scarcity silently evaporates"
                .to_string(),
            value: "min_forage_capacity = 0, min_deposit_capacity = 0 and min_belief = 0 with \
                    requires_fresh_water = false and requires_gathering_site = false"
                .to_string(),
        });
    }
    Ok(())
}

/// Bound the build dials whose `0`/inverted value would silently disable the rung rather than fail
/// loudly (the `FaunaConfig::validate` discipline).
fn validate_build(rung: &RungDef, where_: &str) -> Result<(), LadderConfigError> {
    let Some(build) = rung.build.as_ref() else {
        return Ok(());
    };
    if build.max_builders == 0 {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: "take at least one builder at once — a zero `max_builders` makes the rung \
                         unbuildable while reading like a live dial"
                .to_string(),
            value: format!("max_builders = {}", build.max_builders),
        });
    }
    if !build.work_cost.is_finite() || build.work_cost <= 0.0 {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: "cost a positive amount of work — a zero/negative `work_cost` makes the \
                         rung free the turn any crew touches it, silently"
                .to_string(),
            value: format!("work_cost = {}", build.work_cost),
        });
    }
    // The grace may not outlast the build itself: forgive neglect for longer than it took to raise
    // the rung and the penalty never fires within the span anyone would notice — the mechanic
    // evaporates without a word, which is the failure every bound in this function guards against.
    //
    // **The reference build is ONE WORKER.** Turns are an output, so "how long does this rung take"
    // has no single answer — it depends on the hands put on it — and a bound needs one anyway. A
    // single worker is the **most forgiving** reading (the longest possible build, so the loosest
    // possible bound), which is the safe direction for a guard whose job is to catch a grace that
    // swallows the whole build. It read `crew_needed.unwrap_or(1)` until the rung stopped declaring a
    // crew at all (`docs/plan_standing_upkeep.md` §2.2); the bound loosened and every shipped rung
    // still clears it by an order of magnitude (`the_shipped_graces_clear_the_loosened_bound`).
    let reference_output = SOLE_BUILDER as f32 * PER_WORKER_OUTPUT;
    let build_turns = build.work_cost / reference_output;
    if let Some(grace) = build.grace_turns {
        if (grace as f32) >= build_turns {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "forgive fewer turns of neglect than the rung takes to build at its \
                             own crew — a grace that outlasts its own build makes walking away \
                             free, silently"
                    .to_string(),
                value: format!(
                    "grace_turns = {grace} against a {build_turns}-turn build (work_cost = {} at a \
                     reference output of {reference_output}/turn)",
                    build.work_cost
                ),
            });
        }
    }
    validate_material_amounts(&build.materials, where_, "build.materials")
}

/// **THE MATERIAL AMOUNTS ON A PILE OR A RATE, bounded exactly as the work terms beside them are.**
/// One function for both blocks, because the rule is the same and a second copy could only drift.
///
/// Finite and `> 0` per entry: a parked `0.0` reads like a live dial while meaning *"none"*, and the
/// config already says *"none"* by leaving the id out entirely — the same statement
/// [`RungUpkeep::work_per_turn`]'s own bound makes, and the retired `decay_fraction_per_turn`'s
/// before it. **The id itself is resolved against the materials table**, which this validator cannot
/// see — that is [`LadderConfig::validate_against_materials`].
fn validate_material_amounts(
    materials: &BTreeMap<String, f32>,
    where_: &str,
    field: &str,
) -> Result<(), LadderConfigError> {
    for (id, amount) in materials {
        if !amount.is_finite() || *amount <= 0.0 {
            return Err(LadderConfigError::Invalid {
                field: format!("{where_}.{field}[{id}]"),
                constraint: "swallow a positive, finite amount — a rung that eats none of a \
                             material says so by not naming it, rather than with a `0` that reads \
                             like a live dial"
                    .to_string(),
                value: format!("{amount}"),
            });
        }
    }
    Ok(())
}

/// **A RUNG THAT IS NEVER RAISED HAS NO CREDIT TO BE PARTIAL ABOUT.** `partial_credit` describes
/// what a *part-filled meter* is worth, so on a rung with no `build` it is a dial nothing can read —
/// the silent failure mode every bound in this module guards against, and the one that would make a
/// reader believe a shape had been chosen where none applies.
///
/// The check is on the field's **presence**, which is why [`RungDef::partial_credit`] is an
/// `Option`: `"continuous"` stated on the wild rung is as meaningless as `"on_completion"` is.
fn validate_partial_credit(rung: &RungDef, where_: &str) -> Result<(), LadderConfigError> {
    let Some(stated) = rung.partial_credit else {
        return Ok(());
    };
    if rung.build.is_none() {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: "state `partial_credit` only on a rung there is something to build — a \
                         rung that is never raised has no part-filled meter for it to describe"
                .to_string(),
            value: format!("partial_credit = {stated:?} with build = null"),
        });
    }
    Ok(())
}

/// **The upkeep block's bounds** — stated here, beside the build's, because
/// [`LadderConfig::validate`] already owns every ladder bound and a rate that describes both webs
/// belongs to the ladder.
fn validate_upkeep(
    rung: &RungDef,
    source: SourceKind,
    where_: &str,
) -> Result<(), LadderConfigError> {
    let Some(upkeep) = rung.upkeep.as_ref() else {
        return Ok(());
    };
    if !upkeep.work_per_turn.is_finite() || upkeep.work_per_turn <= 0.0 {
        return Err(LadderConfigError::Invalid {
            field: where_.to_string(),
            constraint: "demand a positive, finite amount of work per turn — a rung that costs \
                         nothing to hold says so with `upkeep: null` rather than a `0` that reads \
                         like a live dial, exactly as `decay_fraction_per_turn` does"
                .to_string(),
            value: format!("upkeep.work_per_turn = {}", upkeep.work_per_turn),
        });
    }
    if let Some(decay) = upkeep.meter_decay.as_ref() {
        if !decay.per_turn.is_finite() || decay.per_turn <= 0.0 {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "rot at a positive, finite rate — a rung that never rots says so by \
                             declaring no `meter_decay` at all, rather than with a `0` that reads \
                             like a live dial"
                    .to_string(),
                value: format!("upkeep.meter_decay.per_turn = {}", decay.per_turn),
            });
        }
    }
    // **The upkeep's grace may not outlast the rung's own build either**, and for the identical
    // reason the build's bound exists: forgive shortfall for longer than it took to raise the rung
    // and holding it is free over the whole span anyone would notice. The reference build is again
    // [`SOLE_BUILDER`], the most forgiving reading. A rung with an upkeep and no build (a route, in a
    // later slice) has no span to compare against, so it is unbounded here.
    if let Some(build) = rung.build.as_ref() {
        let build_turns = build.work_cost / (SOLE_BUILDER as f32 * PER_WORKER_OUTPUT);
        if (upkeep.grace_turns as f32) >= build_turns {
            return Err(LadderConfigError::Invalid {
                field: where_.to_string(),
                constraint: "forgive fewer turns of shortfall than the rung takes to build — an \
                             upkeep grace that outlasts its own build makes holding the rung free, \
                             silently"
                    .to_string(),
                value: format!(
                    "upkeep.grace_turns = {} against a {build_turns}-turn build",
                    upkeep.grace_turns
                ),
            });
        }
    }
    // ⛔ **NO DEPOSIT RUNG MAY DECLARE A STANDING MATERIAL RATE, AND THE REFUSAL IS THE POINT.**
    // The two deposit branches settle the **work** half of their keeping
    // (the `Extract` arm's keeping) and have no settle pass for a material one — so a rate
    // here would parse, validate, publish a demand, and be paid by nobody: the *"looks live but
    // isn't"* failure this whole file is written against, and exactly what
    // `routes::road_meter_rot` reports having shipped for one slice when `route:paved_road`
    // declared an `upkeep.materials` its rot term could not see.
    //
    // **It is not a claim that a working owes no material** — `extraction:quarry`'s 8 wood is real,
    // and it is a **build pile**: props and ramps timbered once as the face is opened go *into* the
    // working and stay there, which is `docs/plan_standing_upkeep.md` §2.7's own pile-versus-rate
    // distinction. Giving one branch a standing rate means building the settle pass first, and then
    // deleting this check deliberately rather than discovering it was never enforced.
    if source == SourceKind::Deposit && !upkeep.materials.is_empty() {
        return Err(LadderConfigError::Invalid {
            field: format!("{where_}.upkeep.materials"),
            constraint: "hold a deposit working with WORK alone — the two extraction branches                          settle no standing material, so a rate here would publish a demand that                          nothing ever pays. A material that goes INTO the working belongs on                          `build.materials`"
                .to_string(),
            value: format!("{} material(s)", upkeep.materials.len()),
        });
    }
    validate_material_amounts(&upkeep.materials, where_, "upkeep.materials")
}

/// **THE knowledge gate.** Does `faction` know `discovery` well enough to act on it — i.e. has its
/// ledger progress reached the completion `threshold`? The single source of the check that used to
/// sit inlined at five call sites (both labor arms, the `cultivate`/`corral` assignment validators,
/// and `extend_pen`), each spelling `get_progress(..) >= threshold` for itself.
///
/// `threshold` stays a **parameter** (rather than being read off the ladder in here) to keep the
/// helper a pure comparison with no config lookup of its own — but there is now exactly **one** value
/// any caller passes: [`LadderKnowledge::completion_threshold`]. The per-web copies it used to
/// reconcile (`labor_config`'s `forage.cultivation`, `fauna_config`'s `husbandry`) are **gone** —
/// slice 4 moved them onto the ladder when the earn path became one rung-driven seam.
pub fn knows(
    ledger: &DiscoveryProgressLedger,
    faction: FactionId,
    discovery: u32,
    threshold: f32,
) -> bool {
    ledger.get_progress(faction, discovery) >= scalar_from_f32(threshold)
}

/// **DOES `faction` HOLD THE LESSON CALLED `name`?** - [`knows`] keyed by the knowledge's config name
/// (`worked_land`), the question a rung's `site_relaxations` ask. A name the tag table does not map
/// is never held (a ladder naming one is refused at load).
pub fn knows_lesson(
    ledger: &DiscoveryProgressLedger,
    faction: FactionId,
    name: &str,
    threshold: f32,
) -> bool {
    discovery_id_for(name).is_some_and(|id| knows(ledger, faction, id, threshold))
}

#[derive(Debug, Error)]
pub enum LadderConfigError {
    #[error("failed to read intensification ladder from {path:?}: {source}")]
    Read {
        path: PathBuf,
        #[source]
        source: io::Error,
    },
    #[error("failed to parse intensification ladder: {0}")]
    Parse(#[from] serde_json::Error),
    #[error("invalid intensification ladder: {field} must {constraint} (was {value})")]
    Invalid {
        field: String,
        constraint: String,
        value: String,
    },
}

impl ConfigLoadError for LadderConfigError {
    /// Only a genuinely absent file is a benign absence; every other variant is a file that is
    /// there and wrong, which the boot loader refuses to paper over with the builtin.
    fn is_not_found(&self) -> bool {
        matches!(self, Self::Read { source, .. } if source.kind() == io::ErrorKind::NotFound)
    }
}

/// Handle for accessing the intensification ladder.
#[derive(Resource, Debug, Clone)]
pub struct LadderConfigHandle(pub Arc<LadderConfig>);

impl LadderConfigHandle {
    pub fn new(config: Arc<LadderConfig>) -> Self {
        Self(config)
    }

    pub fn get(&self) -> Arc<LadderConfig> {
        Arc::clone(&self.0)
    }

    pub fn replace(&mut self, config: Arc<LadderConfig>) {
        self.0 = config;
    }
}

impl Default for LadderConfigHandle {
    fn default() -> Self {
        Self(LadderConfig::builtin())
    }
}

/// Metadata about the intensification ladder source.
#[derive(Resource, Debug, Clone, Default)]
pub struct LadderConfigMetadata {
    path: Option<PathBuf>,
}

impl LadderConfigMetadata {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { path }
    }

    pub fn path(&self) -> Option<&PathBuf> {
        self.path.as_ref()
    }

    pub fn set_path(&mut self, path: Option<PathBuf>) {
        self.path = path;
    }
}

/// Load the ladder from environment (`INTENSIFICATION_LADDER_PATH`) or the default data path. The
/// ladder is **validated** on load, and a broken invariant is as fatal as a parse error.
/// Only an absent *default* path falls back to the builtin; a present-but-broken file, or a
/// `INTENSIFICATION_LADDER_PATH` that names a missing or broken file, is a boot panic — see
/// [`crate::config_load::resolve_config`].
pub fn load_intensification_ladder_from_env() -> (Arc<LadderConfig>, LadderConfigMetadata) {
    let (config, source) = load_config_from_env(
        "INTENSIFICATION_LADDER_PATH",
        "intensification_ladder",
        "src/data/intensification_ladder.json",
        LadderConfig::builtin,
        LadderConfig::from_file,
    );
    (config, LadderConfigMetadata::new(source))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fauna::{HERDING_DISCOVERY_ID, PENNING_DISCOVERY_ID};
    use crate::forage::{CULTIVATION_DISCOVERY_ID, SEED_SELECTION_DISCOVERY_ID};
    use crate::ladder_ids::shipped;
    use serde_json::Value;

    /// A two-rung standing part-way up, for the basket blend below.
    fn part_way_up(credit: f32) -> RungStanding {
        RungStanding {
            held: shipped::plant_wild(),
            held_order: 1,
            traits: RungTraits::NONE,
            raising: Some(shipped::plant_tended()),
            raising_traits: RungTraits::NONE,
            credit,
            banked: 1.0,
            built: credit,
        }
    }

    fn basket(entries: &[(&str, f32)]) -> Vec<FloraShare> {
        let mut shares: Vec<FloraShare> = entries
            .iter()
            .map(|(species, share)| FloraShare {
                species: (*species).to_string(),
                share: *share,
            })
            .collect();
        sort_basket(&mut shares);
        shares
    }

    /// **A BLENDED BASKET IS RE-SORTED, STILL WHOLE, AND STILL A SET OF PLANTS THAT GROW THERE.**
    ///
    /// The re-sort is the trap this test exists for: the blend reorders shares, and
    /// `forage::default_species_for_rung` reads a basket's **first entry** as its dominant plant
    /// without a second sort. A blend that came back in the held basket's order would silently
    /// change which plant a commitment falls to.
    #[test]
    fn a_blended_basket_is_re_sorted_and_still_sums_to_one() {
        // `flax` starts dominant and `emmer` overtakes it part-way up, so the order genuinely
        // has to change rather than merely being allowed to.
        let held = basket(&[("flax", 0.6), ("emmer", 0.3), ("kelp", 0.1)]);
        let toward = basket(&[("emmer", 0.9), ("kelp", 0.1)]);
        let at = |credit: f32| {
            interpolate_composition(&part_way_up(credit), |mark| {
                if mark.id == shipped::plant_wild() {
                    Cow::Borrowed(held.as_slice())
                } else {
                    Cow::Borrowed(toward.as_slice())
                }
            })
            .into_owned()
        };

        for credit in [0.25_f32, 0.5, 0.75, 0.9] {
            let blend = at(credit);
            let total: f32 = blend.iter().map(|entry| entry.share).sum();
            assert!(
                (total - 1.0).abs() <= 1e-5,
                "a blend at {credit} must still be a whole basket, not {total}"
            );
            for pair in blend.windows(2) {
                assert!(
                    pair[0].share > pair[1].share
                        || (pair[0].share == pair[1].share && pair[0].species < pair[1].species),
                    "a blend at {credit} must come back sorted: {:?} before {:?}",
                    pair[0],
                    pair[1]
                );
            }
            // The blend invents nothing: every member is in one of the two baskets.
            for entry in &blend {
                assert!(
                    held.iter()
                        .chain(toward.iter())
                        .any(|other| other.species == entry.species),
                    "the blend named {}, which neither basket grows",
                    entry.species
                );
            }
        }

        // The order really did flip, which is what makes the sort assertion above load-bearing.
        assert_eq!(at(0.25)[0].species, "flax");
        assert_eq!(at(0.9)[0].species, "emmer");
        // A plant only the raising basket names would enter from nothing; a plant only the held one
        // names fades toward it. `flax` is the latter.
        assert!(
            at(0.9)
                .iter()
                .find(|entry| entry.species == "flax")
                .expect("flax has not vanished at 90%")
                .share
                < 0.1
        );
    }

    /// **NO CREDIT MEANS THE HELD BASKET, UNTOUCHED AND UNALLOCATED** — which is how an
    /// [`RungPartialCredit::OnCompletion`] rung gets its all-or-nothing mix for free.
    /// [`RungStanding::at`] has already pinned such a rung's credit to [`NO_RUNG_CREDIT`], so this
    /// seam never tests the flag and no two call sites can come to disagree about it.
    #[test]
    fn a_basket_with_no_credit_banked_is_the_held_one_verbatim() {
        let held = basket(&[("flax", 0.6), ("emmer", 0.4)]);
        let toward = basket(&[("emmer", 1.0)]);
        let resolve = |standing: &RungStanding| {
            interpolate_composition(standing, |mark| {
                if mark.id == shipped::plant_wild() {
                    Cow::Borrowed(held.as_slice())
                } else {
                    Cow::Borrowed(toward.as_slice())
                }
            })
        };

        let none_banked = resolve(&part_way_up(NO_RUNG_CREDIT));
        assert_eq!(none_banked.as_ref(), held.as_slice());
        assert!(
            matches!(none_banked, Cow::Borrowed(_)),
            "and it is not copied"
        );

        // The top of a branch raises nothing, so there is nothing to blend toward.
        let topped_out = resolve(&RungStanding {
            held: shipped::plant_wild(),
            held_order: 1,
            traits: RungTraits::NONE,
            raising: None,
            raising_traits: RungTraits::NONE,
            credit: 0.5,
            banked: NO_RUNG_WORK_BANKED,
            built: NO_RUNG_BUILT,
        });
        assert_eq!(topped_out.as_ref(), held.as_slice());
    }

    /// **The floor at which [`learn_multiplier`] is exactly ×1.0** — the food peak. Every accrual
    /// assertion that is *not about the floor* passes it, so the call reads the crew's own output
    /// rather than a floor's fraction of it. That is the normalisation's whole point: the 25-turn
    /// Cultivate is still 25 turns here.
    const FOOD_PEAK_FLOOR: f32 = crate::fauna::MSY_BIOMASS_FRACTION;

    /// **Two hands** — the shipped `plant:tended` crew, and the crew every budget assertion that is
    /// *not about the head count* passes, so a share reads as a share rather than as a rounding of
    /// one worker.
    const A_CREW_OF_TWO: u32 = 2;

    /// **ONE LOAD OF WHATEVER THE RUNG'S OWN WEB MEASURES** — the reference every rung's
    /// `upkeep.work_per_turn` is quoted at, so a ladder-level assertion can ask for *"the rate as
    /// declared"* without naming a web. Both webs' identity constants read back the same number by
    /// construction: [`crate::fauna::ONE_KEEPER_LOAD`] is a herd of exactly `animals_per_herder`
    /// head, and `forage::ONE_TENDER_LOAD` a tile of exactly `capacity_per_tender`. Stated through
    /// the animal one rather than as a bare literal so it names a real measure.
    const ONE_SOURCE_LOAD: f32 = crate::fauna::ONE_KEEPER_LOAD;

    /// **THE STAFFING EVERY ACCRUAL ASSERTION BELOW USES** — the rung's keeper count plus a hand,
    /// held at that number only so the readings recorded against it stay comparable.
    ///
    /// **The rate is no longer a tax on building** (`docs/plan_standing_upkeep.md` §4.6a): a build
    /// crew supplies nothing toward it, so a lone worker banks its whole [`PER_WORKER_OUTPUT`] on
    /// every managed rung and this crew banks exactly `workers × PER_WORKER_OUTPUT`.
    fn reference_crew(rung: &RungDef) -> u32 {
        rung.upkeep_crew_needed(ONE_SOURCE_LOAD)
            .saturating_add(SOLE_BUILDER)
    }

    /// **WHAT A CREW OF `workers` ACTUALLY BANKS ON THIS RUNG** — its whole output, which is what
    /// `build_accrual` answers now that the rate is nobody's tax but the site crew's
    /// (`docs/plan_standing_upkeep.md` §4.6a). Stated once here so every assertion below reads the
    /// model rather than restating the arithmetic.
    fn expected_net(_rung: &RungDef, workers: u32) -> f32 {
        activity_work(workers)
    }

    /// **What one turn of the reference crew at the food peak with no gear produces** — the accrual
    /// every build-length assertion divides the rung's cost by.
    fn reference_accrual(rung: &RungDef) -> f32 {
        rung.build_accrual(rung.verb_id(), true, reference_crew(rung), NO_BUILD_GEAR)
    }

    /// Mutate the builtin ladder JSON and expect `validate` (inside `from_json_str`) to reject it —
    /// the `FaunaConfig::validate` rejection-test convention, one case per bound.
    fn reject(mutate: impl FnOnce(&mut Value)) -> LadderConfigError {
        let mut json: Value =
            serde_json::from_str(BUILTIN_INTENSIFICATION_LADDER).expect("builtin parses as json");
        mutate(&mut json);
        LadderConfig::from_json_str(&json.to_string())
            .expect_err("mutated ladder should be rejected")
    }

    fn assert_rejects(err: LadderConfigError, expect_field: &str) {
        match err {
            LadderConfigError::Invalid { field, .. } => assert!(
                field.contains(expect_field),
                "expected a rejection naming '{expect_field}', got '{field}'"
            ),
            other => panic!("expected an Invalid rejection, got {other:?}"),
        }
    }

    /// Index of a rung record in the builtin's `rungs` array.
    fn rung_index(json: &Value, branch: &str, id: &str) -> usize {
        json["rungs"]
            .as_array()
            .expect("rungs is an array")
            .iter()
            .position(|rung| rung["branch"] == branch && rung["id"] == id)
            .unwrap_or_else(|| panic!("builtin defines the {branch}:{id} rung"))
    }

    #[test]
    fn builtin_ladder_parses_and_validates() {
        let ladder = LadderConfig::builtin();
        // Both branches, all five coded rungs.
        for key in ladder.rungs.iter().map(RungDef::rung_id) {
            let rung = ladder.rung(key);
            assert_eq!(rung.branch, key.branch);
            assert_eq!(rung.id, key.id_str());
        }
    }

    /// **A KNOWLEDGE'S SUBJECT AREA IS ITS BRANCH'S, AND IT COMES OFF THE CONFIG** — the whole
    /// point of the descriptor table. A branch added to `intensification_ladder.json` reaches the
    /// knowledge screen's headings with no code edit and no client edit, which a coded area enum
    /// could not do.
    #[test]
    fn the_roster_carries_each_knowledge_the_area_of_its_branch() {
        let ladder = LadderConfig::builtin();
        let roster = ladder.knowledge_roster();
        assert!(!roster.is_empty(), "the builtin ladder teaches knowledges");

        for entry in &roster {
            if let Some(rung) = ladder
                .rungs
                .iter()
                .find(|rung| rung.earns_knowledge.as_deref() == Some(entry.knowledge))
            {
                assert_eq!(
                    entry.area,
                    ladder.branch_area(rung.branch),
                    "{}'s area is read off its branch's descriptor and nowhere else",
                    entry.knowledge
                );
            }
            assert!(
                ladder.areas.iter().any(|area| area == entry.area),
                "{}'s area '{}' has a position in the display order",
                entry.knowledge,
                entry.area
            );
        }

        let seed = roster
            .iter()
            .find(|entry| entry.knowledge == "seed_selection")
            .expect("seed_selection is taught");
        assert_eq!(seed.area, "food", "the plant branch is a food domain");
        let road = roster
            .iter()
            .find(|entry| entry.knowledge == "roadbuilding")
            .expect("roadbuilding is taught");
        assert_eq!(road.area, "works", "the route branch is a works domain");
    }

    /// **A BRANCH THE LADDER DOES NOT DECLARE NAMES NO AREA** — `branch_area` still answers the
    /// fallback for it, so a lookup never panics. A *rung* naming such a branch is a different
    /// matter and is refused (`a_rung_on_an_undeclared_branch_is_rejected`): the descriptor is where
    /// the branch declares what kind of source it is.
    #[test]
    fn an_undeclared_branch_reports_no_subject_area() {
        let ladder = LadderConfig::builtin();
        assert_eq!(
            ladder.branch_area(BranchId::new("no_such_branch")),
            NO_SUBJECT_AREA
        );
        assert_eq!(
            ladder.branch_area(shipped::plant()),
            "food",
            "the declared branches answer their own area"
        );
    }

    /// **EVERY BRANCH A RUNG NAMES MUST BE DECLARED** — the descriptor carries the branch's
    /// `source`, so a branch without one is a ladder nothing can drive. This is the rule that
    /// replaced *"a branch with no descriptor is a legal fallback"*, which required no source.
    #[test]
    fn a_rung_on_an_undeclared_branch_is_rejected() {
        let err = reject(|json| {
            json["branches"]
                .as_object_mut()
                .expect("branches is a table")
                .remove("route")
                .expect("the builtin describes the route branch");
        });
        assert_rejects(err, "rungs[route:");
    }

    /// **AN AREA WITH NO POSITION IN THE DISPLAY ORDER HAS NOWHERE TO BE DRAWN.**
    #[test]
    fn a_branch_area_outside_the_display_order_is_rejected() {
        let err = reject(|json| {
            json["branches"]["plant"]["area"] = Value::String("husbandry".to_string());
        });
        assert_rejects(err, "branches[plant].area");
    }

    /// **A DUPLICATE HEADING WOULD BE DRAWN TWICE AND SPLIT ITS DOMAINS BETWEEN THE TWO.**
    #[test]
    fn a_duplicated_subject_area_is_rejected() {
        let err = reject(|json| {
            json["areas"] = Value::Array(vec![
                Value::String("food".to_string()),
                Value::String("making".to_string()),
                Value::String("works".to_string()),
                Value::String("food".to_string()),
            ]);
        });
        assert_rejects(err, "areas");
    }

    /// **AN EMPTY DISPLAY ORDER LEAVES EVERY DOMAIN WITHOUT A HEADING.** It is the shape a
    /// `#[serde(default)]` on the field would have produced silently, which is why the field has
    /// none.
    #[test]
    fn an_empty_subject_area_list_is_rejected() {
        let err = reject(|json| {
            json["areas"] = Value::Array(Vec::new());
        });
        assert_rejects(err, "areas");
    }

    /// **AN AREA DECLARED EMPTY IS THE FALLBACK WRITTEN OUT LONGHAND** — indistinguishable from a
    /// branch that declared no descriptor at all, so it reads as a choice nobody made.
    #[test]
    fn an_empty_area_string_on_a_branch_is_rejected() {
        let err = reject(|json| {
            json["branches"]["animal"]["area"] = Value::String(String::new());
        });
        assert_rejects(err, "branches[animal].area");
    }

    /// **A MISSPELT BRANCH KEY IS REFUSED, BY VALIDATION RATHER THAN BY THE PARSE.** Branches are
    /// config identities now, so `"plnat"` parses as a branch. What refuses it is that the plant
    /// rungs then name a branch with no descriptor, and that the ladder is left with no `patch`
    /// branch at all — the typo that used to fail the parse still cannot load, and it cannot turn
    /// every plant knowledge into one filed under the fallback heading.
    #[test]
    fn rejects_a_misspelt_branch_key() {
        let err = reject(|json| {
            let branches = json["branches"]
                .as_object_mut()
                .expect("branches is a table");
            let plant = branches
                .remove("plant")
                .expect("the builtin describes the plant branch");
            branches.insert("plnat".to_string(), plant);
        });
        assert!(
            matches!(err, LadderConfigError::Invalid { .. }),
            "a misspelled branch key must fail validation: {err:?}"
        );
    }

    /// **AN UNKNOWN SOURCE KIND FAILS THE PARSE** — the kinds are the coded set the ladder is data
    /// over, and a typo must not resolve to a default nobody chose.
    #[test]
    fn rejects_an_unknown_source_kind() {
        let err = reject(|json| {
            json["branches"]["plant"]["source"] = Value::String("orchard".to_string());
        });
        assert!(
            matches!(err, LadderConfigError::Parse(_)),
            "an unknown source kind must fail the PARSE: {err:?}"
        );
    }

    /// **THE KINDS ARE COUNTED, NEVER THE NAMES.** One patch, one herd, one road; at least one
    /// deposit; any number of tile branches.
    #[test]
    fn the_source_kinds_are_counted_and_not_named() {
        // A second patch branch: refused.
        let err = reject(|json| {
            json["branches"]["animal"]["source"] = Value::String("patch".to_string());
        });
        assert_rejects(err, "branches[*].source = patch");
        // No herd branch left: refused.
        let err = reject(|json| {
            json["branches"]["animal"]["source"] = Value::String("tile".to_string());
        });
        assert_rejects(err, "branches[*].source = herd");
        // No deposit branch at all: refused.
        let err = reject(|json| {
            for branch in ["forestry", "extraction"] {
                json["branches"][branch]["source"] = Value::String("tile".to_string());
            }
        });
        assert_rejects(err, "branches[*].source");
    }

    /// **A SECOND DEPOSIT BRANCH IS FINE** — the count is `at least one`, which is what lets the
    /// minerals arc add a branch without a code edit. This is the same branch re-declared under
    /// another kind's quota: it must still obey the deposit-only payoff rules.
    #[test]
    fn a_deposit_branch_obeys_the_deposit_rules_whatever_its_name() {
        // `forestry` re-declared as a road: its rungs now carry an `extraction_payoff` on a road
        // branch, and no `route_payoff` — both refused.
        let err = reject(|json| {
            json["branches"]["forestry"]["source"] = Value::String("road".to_string());
        });
        assert!(matches!(err, LadderConfigError::Invalid { .. }), "{err:?}");
    }

    /// **A COST SCALE NAMES A MEASURE THE BRANCH'S SOURCE HAS.** A `species_taming` scale on a
    /// patch would price every patch at the unscaled cost without saying so.
    #[test]
    fn a_cost_scale_must_belong_to_the_branchs_source_kind() {
        let err = reject(|json| {
            let index = rung_index(json, "plant", "tended");
            json["rungs"][index]["cost_scale"] = Value::String("species_taming".to_string());
        });
        assert_rejects(err, "plant:tended].cost_scale");
    }

    /// **A GATE ON A RUNG NO VERB RAISES IS DEAD** — the refusal a verb is judged by has nothing to
    /// judge. `crop` and `places_source` are patch-only, because only a patch has a crop to be
    /// committed and only a patch can be placed by sowing.
    #[test]
    fn a_gate_is_stated_only_where_a_verb_is_judged_by_it() {
        let err = reject(|json| {
            let index = rung_index(json, "plant", "wild");
            json["rungs"][index]["requires_work_room"] = Value::Bool(true);
        });
        assert_rejects(err, "plant:wild].requires_work_room");
        let err = reject(|json| {
            let index = rung_index(json, "animal", "pastoral");
            json["rungs"][index]["requires_crop"] = Value::Bool(true);
        });
        assert_rejects(err, "animal:pastoral].requires_crop");
        let err = reject(|json| {
            let index = rung_index(json, "animal", "pen");
            json["rungs"][index]["places_source"] = Value::Bool(true);
        });
        assert_rejects(err, "animal:pen].places_source");
    }

    /// **A VERB NAMES EXACTLY ONE RUNG** across the whole ladder.
    #[test]
    fn a_verb_is_unique_across_the_ladder() {
        let err = reject(|json| {
            let index = rung_index(json, "plant", "farm");
            json["rungs"][index]["verb"] = Value::String("cultivate".to_string());
        });
        assert_rejects(err, "plant:farm");
    }

    /// **THE SHIPPED LADDER'S PROPERTIES ARE WHAT THE ENGINE'S IDENTITY TESTS USED TO BE.** Each
    /// assertion here is a rung identity a call site tests today, restated as the property the
    /// config now carries — so the property sites that replace them have something true to read.
    #[test]
    fn the_shipped_properties_state_what_the_identity_sites_assume() {
        let ladder = LadderConfig::builtin();
        let rung = |branch: &str, id: &str| {
            ladder
                .find(BranchId::new(branch), id)
                .unwrap_or_else(|| panic!("{branch}:{id} is shipped"))
        };
        let tended = rung("plant", "tended");
        let field = rung("plant", "farm");
        let pastoral = rung("animal", "pastoral");
        let pen = rung("animal", "pen");
        assert_eq!(tended.trait_set(), RungTraits::of(&[RungTrait::Managed]));
        assert_eq!(
            field.trait_set(),
            RungTraits::of(&[RungTrait::Managed, RungTrait::Sown])
        );
        assert!(pastoral.trait_set().has(RungTrait::Domesticated));
        assert!(!pastoral.trait_set().has(RungTrait::Enclosed));
        assert!(pen.trait_set().has(RungTrait::Enclosed));
        assert_eq!(pastoral.cost_scale, CostScale::SpeciesTaming);
        assert_eq!(field.cost_scale, CostScale::ReplacedShare);
        assert_eq!(rung("route", "dirt_road").cost_scale, CostScale::Remoteness);
        assert_eq!(tended.cost_scale, CostScale::Unscaled);
        // The Cultivate and Tame gates carry a work predicate; Sow and Corral deliberately do not.
        assert!(tended.requires_work_room && pastoral.requires_work_room);
        assert!(!field.requires_work_room && !pen.requires_work_room);
        assert!(tended.requires_crop && field.requires_crop);
        assert!(field.places_source && !tended.places_source);
        assert!(pen.requires_held_rung_below && !pastoral.requires_held_rung_below);
        // Every shipped rung carries the words the feed is built from - pinned as literals, since
        // the retired a coded feed name were the only other statement of them.
        let words = [
            ("plant:wild", "Wild ground", "wild ground"),
            ("plant:tended", "Tended patch", "a tended patch"),
            ("plant:farm", "Farm", "a farm"),
            ("animal:wild", "Wild herd", "a wild herd"),
            ("animal:pastoral", "Tamed herd", "a tamed herd"),
            ("animal:pen", "Pen", "a pen"),
            ("route:path", "Path", "a path"),
            ("route:trail", "Trail", "a trail"),
            ("route:dirt_road", "Road", "a road"),
            ("route:paved_road", "Paved road", "a paved road"),
            ("forestry:deadfall", "Deadfall", "deadfall"),
            ("forestry:felling", "Felling", "a felled wood"),
            ("forestry:coppice", "Coppice", "a coppice"),
            (
                "extraction:gathering",
                "Surface gathering",
                "surface gathering",
            ),
            ("extraction:quarry", "Quarry", "a quarry"),
            ("camp_stores:carried", "Carried", "carried"),
            ("camp_stores:drying_rack", "Drying rack", "a drying rack"),
            ("food_stores:unstored", "No store", "no store"),
            ("food_stores:storage_pit", "Storage pit", "a storage pit"),
            ("food_stores:granary", "Granary", "a granary"),
            ("goods_stores:unhoused", "No roof", "no roof"),
            ("goods_stores:storehouse", "Storehouse", "a storehouse"),
            (
                "belief:gathering_ground",
                "Gathering ground",
                "a gathering ground",
            ),
            ("belief:monument", "Monument", "a monument"),
        ];
        assert_eq!(words.len(), ladder.rungs.len());
        for (key, label, fallback) in words {
            let rung = ladder
                .rung_by_id(key.parse().expect("a rung id"))
                .expect("shipped");
            assert_eq!(
                (rung.label.as_str(), rung.label_fallback.as_str()),
                (label, fallback),
                "{key}"
            );
        }
        // And the branches declare the kinds and keeping jobs the equipment seams match by name.
        for branch in ladder.branches_in_config_order() {
            let def = ladder.branch_def(branch).expect("every shipped branch");
            assert_eq!(
                def.keeping_job,
                crate::equipment_config::EquipmentConfig::keeping_job(&ladder, branch),
                "{}",
                branch.as_str()
            );
        }
        assert_eq!(
            ladder.source_kind(shipped::plant()),
            Some(SourceKind::Patch)
        );
        assert_eq!(
            ladder.source_kind(shipped::animal()),
            Some(SourceKind::Herd)
        );
        assert_eq!(ladder.source_kind(shipped::route()), Some(SourceKind::Road));
        assert_eq!(
            ladder.source_kind(shipped::forestry()),
            Some(SourceKind::Deposit)
        );
        assert_eq!(
            ladder.source_kind(shipped::extraction()),
            Some(SourceKind::Deposit)
        );
    }

    /// **THE SHIPPED LADDER PLUS A TWO-RUNG `tile` BRANCH THE CODE HAS NEVER HEARD OF**, built by
    /// appending JSON records to the builtin's own — so what is under test is what a config file
    /// would produce, not a hand-built `LadderConfig` that could disagree with one. Its verb
    /// (`graft`) and its branch (`orchard`) are in no enum.
    fn ladder_with_orchard() -> LadderConfig {
        let mut json: Value =
            serde_json::from_str(BUILTIN_INTENSIFICATION_LADDER).expect("builtin parses as json");
        json["branches"]["orchard"] = serde_json::json!({
            "area": "food", "source": "tile", "keeping_job": "agriculture", "label": "Orchards"
        });
        let mut root = json["rungs"][rung_index(&json, "plant", "wild")].clone();
        root["branch"] = Value::String("orchard".to_string());
        root["id"] = Value::String("bare_ground".to_string());
        root["earns_knowledge"] = Value::Null;
        root["site_requirement"] = Value::Null;
        root["label"] = Value::String("Bare ground".to_string());
        root["label_fallback"] = Value::String("bare ground".to_string());
        let mut grafted = json["rungs"][rung_index(&json, "plant", "tended")].clone();
        grafted["branch"] = Value::String("orchard".to_string());
        grafted["id"] = Value::String("grafted".to_string());
        grafted["order"] = Value::from(2);
        grafted["verb"] = Value::String("graft".to_string());
        grafted["requires_rung"] = Value::String("bare_ground".to_string());
        grafted["unlock_knowledge"] = Value::Null;
        grafted["earns_knowledge"] = Value::Null;
        grafted["site_requirement"] = Value::Null;
        // The cloned Tended rung carries a `worked_land` relaxation; a rung with no site rule has
        // nothing for a lesson to loosen.
        grafted["site_relaxations"] = serde_json::json!([]);
        grafted["requires_crop"] = Value::Bool(false);
        grafted["traits"] = serde_json::json!(["managed"]);
        grafted["label"] = Value::String("Grafted orchard".to_string());
        grafted["label_fallback"] = Value::String("a grafted orchard".to_string());
        let rungs = json["rungs"].as_array_mut().expect("rungs is an array");
        rungs.push(root);
        rungs.push(grafted);
        LadderConfig::from_json_str(&json.to_string())
            .expect("a tile branch recombining existing primitives is a pure config edit")
    }

    /// **A NEW BRANCH IS A JSON EDIT.** A two-rung `tile` branch with a verb the code has never
    /// heard of loads, validates, resolves by identity and is walked by `rungs_of` — nothing in
    /// `intensification.rs` names it. (It is the shape slice 8's tile registry stands on.)
    #[test]
    fn a_tile_branch_with_a_novel_verb_loads_from_json_alone() {
        let ladder = ladder_with_orchard();
        let orchard = BranchId::new("orchard");
        assert_eq!(ladder.source_kind(orchard), Some(SourceKind::Tile));
        assert_eq!(
            ladder
                .rungs_of(orchard)
                .iter()
                .map(|rung| rung.id.as_str())
                .collect::<Vec<_>>(),
            ["bare_ground", "grafted"]
        );
        let graft = ladder
            .rung_for_verb(VerbId::new("graft"))
            .expect("the novel verb names its rung");
        assert_eq!(graft.rung_id(), RungId::new(orchard, "grafted"));
        assert_eq!(graft.verb_id(), Some(VerbId::new("graft")));
        let above_root = ladder
            .above_rung(ladder.root_of(orchard).expect("a root"))
            .map(RungDef::rung_id);
        assert_eq!(above_root, Some(graft.rung_id()));
        assert!(graft.trait_set().has(RungTrait::Managed));
        // The shipped `food_stores`, `goods_stores` and `belief` branches are tile branches too; the
        // novel one joins them.
        assert_eq!(
            ladder.branches_of(SourceKind::Tile).collect::<Vec<_>>(),
            [
                BranchId::new("food_stores"),
                BranchId::new("goods_stores"),
                BranchId::new("belief"),
                orchard
            ]
        );
    }

    /// **THE STANDING WALK READS THE CONFIG, NOT A CODED CLIMB** — it resolves a position on a
    /// branch no enum names, stamps the held rung's id, order and traits, and agrees with itself
    /// across `at`, `unstarted_on`, `arrived_at` and `rung_span`.
    #[test]
    fn the_standing_walk_follows_the_configs_order_on_a_branch_the_code_never_named() {
        let ladder = ladder_with_orchard();
        let orchard = BranchId::new("orchard");
        let graft_cost = ladder
            .rung_for_verb(VerbId::new("graft"))
            .and_then(|rung| rung.build_cost(RUNG_COST_UNSCALED))
            .expect("grafting is a job");
        let price = |rung: &RungDef| rung.build_cost(RUNG_COST_UNSCALED);

        let bare = RungStanding::at(&ladder, orchard, RUNG_UNSTARTED, price);
        assert_eq!(bare.held, RungId::new(orchard, "bare_ground"));
        assert_eq!(bare.held_order, 1);
        assert_eq!(bare.traits, RungTraits::NONE);
        assert_eq!(bare.raising, Some(RungId::new(orchard, "grafted")));
        assert_eq!(bare, RungStanding::unstarted_on(&ladder, orchard));

        let half = RungStanding::at(&ladder, orchard, graft_cost * 0.5, price);
        assert_eq!(half.held, bare.held, "half a rung holds the rung below");
        assert!((half.credit - 0.5).abs() < 1e-6);
        assert!((half.banked - graft_cost * 0.5).abs() < 1e-4);

        let done = RungStanding::at(&ladder, orchard, graft_cost, price);
        assert_eq!(done.held, RungId::new(orchard, "grafted"));
        assert_eq!(done.held_order, 2);
        assert!(
            done.has(RungTrait::Managed),
            "the held rung's traits are stamped"
        );
        assert_eq!(
            done.raising, None,
            "nothing sits above the top of the branch"
        );
        assert_eq!(
            done,
            RungStanding::arrived_at(&ladder, RungId::new(orchard, "grafted"))
        );

        let graft = ladder.rung_by_id(done.held).expect("defined");
        assert_eq!(rung_span(&ladder, graft, &price), (0.0, graft_cost));
        assert!(done.holds_at_or_above(graft));
        assert!(!bare.holds_at_or_above(graft));
        let plant_tended = ladder.rung(shipped::plant_tended());
        assert!(
            !done.holds_at_or_above(plant_tended),
            "a rung of another branch is neither above nor below"
        );
    }

    /// **THE UNSTARTED STANDING IS THE WALK'S OWN ANSWER** for every branch - `unstarted_on` is what
    /// the constructors that fabricate a fresh source are handed, and it must be exactly where
    /// `RungStanding::at` puts a position of zero.
    #[test]
    fn an_unstarted_standing_is_the_walks_own_answer() {
        let ladder = LadderConfig::builtin();
        for branch in ladder.branches_in_config_order() {
            let walked = RungStanding::at(&ladder, branch, RUNG_UNSTARTED, |rung| {
                rung.build_cost(RUNG_COST_UNSCALED)
            });
            assert_eq!(
                walked,
                RungStanding::unstarted_on(&ladder, branch),
                "{}",
                branch.as_str()
            );
        }
    }

    /// **A SOURCE WITH WORK BANKED ON THE RUNG IT IS RAISING TEACHES THAT RUNG'S LESSON; OTHERWISE
    /// ITS HELD RUNG'S** - on both webs, asked of the shipped ladder. A herd mid-`Tame` teaches
    /// Penning (not Herding), a patch mid-`Cultivate` teaches Seed Selection (not Cultivation), and
    /// a source with nothing banked still teaches what it holds. `animal:pen` is `on_completion`, so
    /// its credit is pinned at zero while work is banked - the lesson must follow `banked`.
    #[test]
    fn a_source_teaches_the_lesson_of_the_rung_it_is_raising_once_work_is_banked() {
        /// One work unit banked on the rung being raised — the least work that changes the lesson.
        const ONE_UNIT_BANKED: f32 = 1.0;
        let ladder = LadderConfig::builtin();
        let price = |rung: &RungDef| rung.build_cost(RUNG_COST_UNSCALED);
        let tame_cost = price(ladder.rung(shipped::animal_pastoral()))
            .expect("the shipped pastoral rung has a build");
        let lesson = |standing: RungStanding| {
            ladder
                .rung(standing.lesson_rung())
                .earns_knowledge
                .clone()
                .unwrap_or_default()
        };
        for (branch, held_lesson, raising_lesson) in [
            ("animal", "herding", "penning"),
            ("plant", "cultivation", "seed_selection"),
        ] {
            let at = |position: f32| RungStanding::at(&ladder, branch, position, price);
            assert_eq!(
                lesson(at(RUNG_UNSTARTED)),
                held_lesson,
                "{branch}: nothing banked"
            );
            assert_eq!(
                lesson(at(ONE_UNIT_BANKED)),
                raising_lesson,
                "{branch}: mid-first-build"
            );
        }
        // The pen is `on_completion`: work on it is banked but worth nothing, and still teaches.
        let pastoral_top = RungStanding::at(&ladder, "animal", f32::MAX, price);
        assert!(pastoral_top.raising.is_none());
        let tamed = RungStanding::at(&ladder, "animal", tame_cost + ONE_UNIT_BANKED, price);
        assert_eq!(
            tamed.credit, NO_RUNG_CREDIT,
            "the pen rung is on_completion"
        );
        assert!(tamed.banked > NO_RUNG_WORK_BANKED);
        // The shipped pen earns no knowledge (Foddering retired, #860), so its lesson is its own
        // declaration rather than a literal.
        let pen_lesson = ladder
            .rung(shipped::animal_pen())
            .earns_knowledge
            .clone()
            .unwrap_or_default();
        assert_eq!(
            lesson(tamed),
            pen_lesson,
            "mid-Corral teaches the pen's lesson"
        );
        let tamed_exactly = RungStanding::at(&ladder, "animal", tame_cost, price);
        assert_eq!(
            lesson(tamed_exactly),
            "penning",
            "tamed, nothing banked on the pen yet"
        );
    }

    /// **`rung_span` ON THE CONFIG'S ORDER IS THE CODED CLIMB'S SPAN, rung for rung** — including a
    /// branch's root, which starts the ladder at zero with no width. (A root that fell through the
    /// walk answered the sum of the whole branch, and seated every fixture at the top.)
    #[test]
    fn rung_span_follows_the_config_to_the_same_spans_the_coded_climb_gave() {
        let ladder = LadderConfig::builtin();
        let price = |rung: &RungDef| rung.build_cost(RUNG_COST_UNSCALED);
        for branch in ladder.branches_in_config_order() {
            let mut expected_base = RUNG_UNSTARTED;
            for (index, rung) in ladder.rungs_of(branch).into_iter().enumerate() {
                let expected_width = if index == 0 {
                    NO_RUNG_WIDTH
                } else {
                    price(rung).unwrap_or(NO_RUNG_WIDTH)
                };
                assert_eq!(
                    rung_span(&ladder, rung, &price),
                    (expected_base, expected_width),
                    "{}",
                    rung.wire_key()
                );
                if index > 0 {
                    expected_base += expected_width;
                }
            }
        }
    }

    /// **THE TAG TABLE IS THE ONE PLACE A KNOWLEDGE NAME BECOMES AN ID**, and it agrees with every
    /// constant the systems that teach each lesson still carry - the pin that replaced the coded
    /// `match` the name lookup used to be.
    #[test]
    fn every_knowledge_name_resolves_through_the_tag_table_to_its_coded_id() {
        let coded: [(&str, u32); 16] = [
            (
                crate::writing::WRITING_KNOWLEDGE,
                crate::writing::WRITING_DISCOVERY_ID,
            ),
            (
                crate::belief::RITUAL_KNOWLEDGE,
                crate::belief::RITUAL_DISCOVERY_ID,
            ),
            (
                crate::messengers::MESSENGERS_KNOWLEDGE,
                crate::messengers::MESSENGERS_DISCOVERY_ID,
            ),
            ("cultivation", crate::forage::CULTIVATION_DISCOVERY_ID),
            ("herding", crate::fauna::HERDING_DISCOVERY_ID),
            ("seed_selection", crate::forage::SEED_SELECTION_DISCOVERY_ID),
            ("penning", crate::fauna::PENNING_DISCOVERY_ID),
            ("storage", crate::spoilage::STORAGE_DISCOVERY_ID),
            ("roadbuilding", crate::routes::ROADBUILDING_DISCOVERY_ID),
            ("paving", crate::routes::PAVING_DISCOVERY_ID),
            ("woodcraft", crate::extraction::WOODCRAFT_DISCOVERY_ID),
            (
                "conservationism",
                crate::extraction::CONSERVATIONISM_DISCOVERY_ID,
            ),
            ("quarrying", crate::extraction::QUARRYING_DISCOVERY_ID),
            (
                crate::roaming_skills::HERD_LORE,
                crate::roaming_skills::HERD_LORE_DISCOVERY_ID,
            ),
            (
                crate::roaming_skills::TRAVOIS,
                crate::roaming_skills::TRAVOIS_DISCOVERY_ID,
            ),
            (
                crate::roaming_skills::DRIVES,
                crate::roaming_skills::DRIVES_DISCOVERY_ID,
            ),
        ];
        for (name, id) in coded {
            assert_eq!(discovery_id_for(name), Some(id), "{name}");
        }
        for craft in crate::crafting::CRAFTS_WITH_A_DISCOVERY {
            assert_eq!(
                discovery_id_for(craft),
                crate::crafting::craft_discovery_id(craft),
                "{craft}"
            );
        }
        assert_eq!(discovery_id_for("no_such_knowledge"), None);
        let tags = crate::start_profile::StartProfileKnowledgeTags::builtin();
        LadderConfig::builtin()
            .validate_against_knowledge_tags(&tags)
            .expect("the shipped ladder's knowledge names are all tags");
    }

    /// **A STANDING'S TRAITS ARE THE HELD RUNG'S, AND ONLY THE HELD RUNG'S.** A half-sown Field is
    /// still a tended patch to everything that asks what it *is*; it becomes sown when the rung is
    /// whole.
    #[test]
    fn the_shipped_standings_carry_the_traits_of_the_rung_they_hold() {
        let ladder = LadderConfig::builtin();
        let price = |rung: &RungDef| rung.build_cost(RUNG_COST_UNSCALED);
        let tended = raise_cost(&ladder, shipped::plant_tended());
        let field = raise_cost(&ladder, shipped::plant_farm());
        let at = |position| RungStanding::at(&ladder, shipped::plant(), position, price);
        assert_eq!(at(RUNG_UNSTARTED).traits, RungTraits::NONE);
        let tended_done = at(tended);
        assert!(tended_done.has(RungTrait::Managed) && !tended_done.has(RungTrait::Sown));
        let half_field = at(tended + field * 0.5);
        assert!(half_field.has(RungTrait::Managed) && !half_field.has(RungTrait::Sown));
        let field_done = at(tended + field);
        assert!(field_done.has(RungTrait::Managed) && field_done.has(RungTrait::Sown));

        let pastoral = raise_cost(&ladder, shipped::animal_pastoral());
        let pen = raise_cost(&ladder, shipped::animal_pen());
        let animal = |position| RungStanding::at(&ladder, shipped::animal(), position, price);
        assert!(animal(pastoral).has(RungTrait::Domesticated));
        assert!(!animal(pastoral).has(RungTrait::Enclosed));
        assert!(!animal(pastoral + pen * 0.99).has(RungTrait::Enclosed));
        assert!(animal(pastoral + pen).has(RungTrait::Enclosed));
    }

    /// **A STANDING SURVIVES A SAVE AS NAMES**, so a blob written by one process reads in another
    /// whose interner was filled in a different order.
    #[test]
    fn a_standing_round_trips_through_serde_as_names() {
        let ladder = ladder_with_orchard();
        let orchard = BranchId::new("orchard");
        let done = RungStanding::at(&ladder, orchard, 1_000.0, |rung| {
            rung.build_cost(RUNG_COST_UNSCALED)
        });
        let json = serde_json::to_string(&done).expect("a standing serialises");
        assert!(json.contains("orchard:grafted"), "{json}");
        assert!(json.contains("managed"), "{json}");
        let back: RungStanding = serde_json::from_str(&json).expect("and reads back");
        assert_eq!(back, done);
    }

    /// **THE CONFIG'S BRANCH ORDER IS THE ORDER THE FILE LISTS THEM**, not alphabetical and not
    /// interning order — wood before stone, because the published catalog has always read that way.
    #[test]
    fn deposit_branches_come_in_the_configs_own_order() {
        let ladder = LadderConfig::builtin();
        let deposit: Vec<&str> = ladder
            .branches_of(SourceKind::Deposit)
            .map(BranchId::as_str)
            .collect();
        assert_eq!(deposit, ["forestry", "extraction"]);
    }

    /// **THE EXTRACTION TABLE IS RECONCILED AGAINST THE KINDS.** A deposit naming a food web's
    /// branch is refused at boot, as is one naming a branch the ladder does not declare.
    #[test]
    fn a_deposit_must_name_a_deposit_branch() {
        let ladder = LadderConfig::builtin();
        let mut extraction = (*crate::extraction_config::ExtractionConfig::builtin()).clone();
        ladder
            .validate_against_extraction(&extraction)
            .expect("the shipped deposits name deposit branches");
        extraction
            .deposits
            .get_mut("wood")
            .expect("wood is shipped")
            .branch = shipped::plant();
        let err = ladder
            .validate_against_extraction(&extraction)
            .expect_err("a deposit on a food web's branch is refused");
        assert_rejects(err, "extraction.deposits.wood.branch");
        extraction
            .deposits
            .get_mut("wood")
            .expect("wood is shipped")
            .branch = BranchId::new("no_such_branch");
        assert!(ladder.validate_against_extraction(&extraction).is_err());
    }

    /// The ladder must describe **what the sim does today**, not the target model — later slices
    /// change behaviour by editing it. Pin the current truth so a drifting edit is caught here.
    /// **EVERY KEY A RUNG'S `behavior` BLOCK DECLARES IS ONE A SYSTEM READS.** `feeding` and
    /// `harvest` were declared on all six rungs, parsed, variant-validated — and read by nothing, so
    /// they read like live levers while explaining no behaviour at all. Deleting the fields alone
    /// would not have kept them out: `RungBehavior` has no `deny_unknown_fields`, so a re-added key
    /// parses silently and is dropped on the floor, which is the same trap wearing a config hat.
    ///
    /// The assertion is on the **shipped JSON's own key set**, not on the struct — a struct field
    /// nothing reads is exactly what this guards against, so asking the struct would ask the defect
    /// to report itself. `movement` is the whole set today because `fauna::advance_herds` is the
    /// whole readership; a new primitive belongs here the turn a system reads it, and not before.
    #[test]
    fn every_behavior_key_on_every_rung_is_one_the_engine_reads() {
        const KEYS_A_SYSTEM_READS: [&str; 1] = ["movement"];

        let json: Value =
            serde_json::from_str(BUILTIN_INTENSIFICATION_LADDER).expect("builtin parses as json");
        let rungs = json["rungs"].as_array().expect("rungs is an array");
        assert!(!rungs.is_empty(), "the builtin ladder ships rungs");

        for rung in rungs {
            let branch = rung["branch"].as_str().expect("every rung names a branch");
            let id = rung["id"].as_str().expect("every rung names an id");
            let behavior = rung["behavior"]
                .as_object()
                .unwrap_or_else(|| panic!("{branch}:{id} declares a behavior block"));

            for key in behavior.keys() {
                assert!(
                    KEYS_A_SYSTEM_READS.contains(&key.as_str()),
                    "{branch}:{id} declares behavior.{key}, which no system reads — a declared, \
                     validated key that explains no behaviour costs the next reader an hour. \
                     Add it back when a system reads it, and add it to KEYS_A_SYSTEM_READS then."
                );
            }
            for key in KEYS_A_SYSTEM_READS {
                assert!(
                    behavior.contains_key(key),
                    "{branch}:{id} omits behavior.{key}, which the engine does read"
                );
            }
        }
    }

    #[test]
    fn builtin_ladder_describes_todays_rungs() {
        let ladder = LadderConfig::builtin();

        // Rung 1 already teaches (§0: practice-earns-knowledge is shipped on both tracks) but is
        // driven by no verb — you don't *build* a wild source.
        let plant_wild = ladder.rung(shipped::plant_wild());
        assert_eq!(plant_wild.verb_id(), None);
        assert_eq!(
            plant_wild.earns_discovery_id(),
            Some(CULTIVATION_DISCOVERY_ID)
        );
        let animal_wild = ladder.rung(shipped::animal_wild());
        assert_eq!(animal_wild.verb_id(), None);
        assert_eq!(animal_wild.earns_discovery_id(), Some(HERDING_DISCOVERY_ID));

        // Plant rung 2 — the shipped Cultivate investment, gated on Cultivation, and (slice 4)
        // **teaching Seed Selection**: practise the tended patch, learn to select seed.
        let tended = ladder.rung(shipped::plant_tended());
        assert_eq!(tended.verb_id(), Some(shipped::cultivate()));
        assert_eq!(tended.unlock_discovery_id(), Some(CULTIVATION_DISCOVERY_ID));
        assert_eq!(
            tended.earns_discovery_id(),
            Some(SEED_SELECTION_DISCOVERY_ID)
        );

        // Animal rung 2 — the `Tame` investment: an explicit, Herding-gated, *paid* verb. This is
        // the conflation fix (§4.1): the rung is driven by its own verb, not by a Sustain harvest.
        // Slice 4: practising it **teaches Penning**, the gate on rung 3.
        let pastoral = ladder.rung(shipped::animal_pastoral());
        assert_eq!(pastoral.verb_id(), Some(shipped::tame()));
        assert_eq!(pastoral.unlock_discovery_id(), Some(HERDING_DISCOVERY_ID));
        assert_eq!(pastoral.earns_discovery_id(), Some(PENNING_DISCOVERY_ID));
        assert_eq!(pastoral.ceiling_required, Some(shipped::animal_pastoral()));
        // Taming still costs hands, like every other rung — the `domesticate` early-claim that let
        // a player skip this investment is gone. It costs them **outright** now rather than through a
        // declared dip: the `tame` verb takes a crew, and those hands are not hunting.
        assert!(
            pastoral.build.is_some(),
            "the pastoral rung is an investment — it has a build meter to staff"
        );
        assert_eq!(
            pastoral.build_accrual(Some(shipped::tame()), true, A_CREW_OF_TWO, NO_BUILD_GEAR,),
            expected_net(pastoral, A_CREW_OF_TWO),
            "…and its crew's output goes into that meter, less the maintenance rate it is also \
             paying — the rate is owed while building too"
        );

        // Animal rung 3 — the shipped Corral investment, fenced only by a `pen`-ceiling species and,
        // since the §4.3 reshuffle (slice 4), gated on **Penning** rather than Herding: one
        // knowledge per transition. A plain pen teaches nothing (the Ranch size tier teaches
        // `selective_breeding`).
        let pen = ladder.rung(shipped::animal_pen());
        assert_eq!(pen.verb_id(), Some(shipped::corral()));
        assert_eq!(pen.unlock_discovery_id(), Some(PENNING_DISCOVERY_ID));
        assert_eq!(pen.earns_discovery_id(), None);
        assert_eq!(pen.ceiling_required, Some(shipped::animal_pen()));

        // **The §4.3 invariant, stated as one assertion: every transition has its OWN knowledge.**
        // Herding gating both `tame` and `corral` was the pre-slice-4 defect; a future rung that
        // re-used a gate would be the same defect returning, and this catches it.
        //
        // **Per BRANCH**: the defect was two transitions of ONE ladder sharing a gate. The two
        // storage branches' built rungs both unlock on `storage` (the one lesson rot teaches), and
        // they are different branches' only transition each, so the gate is shared by design.
        let mut unlocks: Vec<(BranchId, u32)> = ladder
            .rungs
            .iter()
            .filter_map(|rung| Some((rung.branch, rung.unlock_discovery_id()?)))
            .collect();
        let total = unlocks.len();
        unlocks.sort_unstable_by_key(|(branch, id)| (branch.as_str().to_string(), *id));
        unlocks.dedup();
        assert_eq!(
            total,
            unlocks.len(),
            "one knowledge per transition — no two rungs of one branch may share an unlock gate"
        );
    }

    /// The engine drives a rung only through its own verb, and only when the caller's gates hold.
    #[test]
    fn build_accrual_is_driven_by_the_rungs_own_verb() {
        let ladder = LadderConfig::builtin();
        let tended = ladder.rung(shipped::plant_tended());
        let build = tended.build.as_ref().expect("tended rung builds");

        // The crew IS the throughput, with nothing netted off it: the maintenance rate is the
        // site crew's whatever the builders do (`docs/plan_standing_upkeep.md` §4.6a).
        let crew = A_CREW_OF_TWO;
        assert_eq!(
            tended.build_accrual(Some(shipped::cultivate()), true, crew, NO_BUILD_GEAR),
            expected_net(tended, crew)
        );
        // Wrong verb → nothing, even though the crew is working the patch.
        assert_eq!(
            tended.build_accrual(Some(shipped::sow()), true, crew, NO_BUILD_GEAR),
            0.0
        );
        // No improvement at all → nothing. A crew that is only harvesting builds nothing, whatever
        // its stance.
        assert_eq!(tended.build_accrual(None, true, crew, NO_BUILD_GEAR), 0.0);
        // Right verb, gate lapsed → nothing accrues (progress is neither lost nor advanced).
        assert_eq!(
            tended.build_accrual(Some(shipped::cultivate()), false, crew, NO_BUILD_GEAR),
            0.0
        );
        // The cost is the job, in absolute units.
        assert_eq!(tended.build_cost(RUNG_COST_UNSCALED), Some(build.work_cost));
        // **The rung declares a standing upkeep**, and it is what a fully unmaintained patch bleeds:
        // shortfall IS the decay (`docs/plan_standing_upkeep.md` §2.4), so there is no second dial.
        assert!(tended.upkeep_demand(ONE_SOURCE_LOAD) > NO_UPKEEP_DEMAND);
        // **Its neglect is counted in SHORTFALL turns, not un-worked ones**, so the build's own
        // grace is absent rather than parked at a value nothing reads.
        assert_eq!(build.grace_turns, None);
        assert!(tended.upkeep_grace_turns() > NO_NEGLECT_GRACE);
    }

    /// **A bigger crew finishes the same job sooner, with no cap** — the arc's whole claim at the
    /// seam (`docs/plan_unit_costed_work.md` §1.2). The retired `crew_scale` capped the accrual at
    /// the rung's stated rate, so over-crewing bought nothing; it now buys turns, on **every** rung
    /// including the two animal ones that were crew-*blind*.
    #[test]
    fn a_bigger_crew_finishes_the_same_job_sooner_on_every_rung() {
        let ladder = LadderConfig::builtin();
        for key in [
            shipped::plant_tended(),
            shipped::plant_farm(),
            shipped::animal_pastoral(),
            shipped::animal_pen(),
        ] {
            let rung = ladder.rung(key);
            let work = |workers| rung.build_accrual(rung.verb_id(), true, workers, NO_BUILD_GEAR);
            assert_eq!(work(0), 0.0, "{key:?}: nobody working, nothing built");
            // **THERE IS NO MINIMUM VIABLE CREW ANY MORE** (`docs/plan_standing_upkeep.md` §4.6a).
            // The maintenance rate used to be netted off here, so a crew at or below it banked
            // nothing; the site's own crew owes that rate whatever the builders do, so **one hand
            // banks one worker-turn on every rung**, however dear the rung is to hold.
            assert_eq!(
                work(SOLE_BUILDER),
                PER_WORKER_OUTPUT,
                "{key:?}: a lone builder is worth one worker-turn — the rate is not its bill"
            );
            assert_eq!(
                work(20),
                expected_net(rung, 20),
                "{key:?}: twenty hands produce twenty units — there is no crew cap"
            );
            // Turns are the OUTPUT: the same fixed cost, twice the crew, half the turns.
            let cost = rung
                .build_cost(RUNG_COST_UNSCALED)
                .expect("the rung builds");
            assert_eq!(
                build_turns_remaining(cost, RUNG_UNSTARTED, work(A_CREW_OF_TWO)),
                build_turns_remaining(cost, RUNG_UNSTARTED, work(SOLE_BUILDER))
                    .map(|turns| turns.div_ceil(2)),
                "{key:?}: doubling the crew halves the turns — `work_cost / crew` is the pace again"
            );
            // **Only an EMPTY crew has no estimate**, never a small one: what a build can fail to
            // out-run is the meter's rot, and that is the countdown's business
            // ([`RungDef::build_balance`]), not the accrual's.
            assert_eq!(
                build_turns_remaining(cost, RUNG_UNSTARTED, work(0)),
                None,
                "{key:?}: nobody on the job has no finish date"
            );
        }
    }

    // **RETIRED: `a_tools_saving_shrinks_as_the_job_grows`** — it pinned `(cost − 17) / cost` being a
    // third of a 50-unit garden and a seventeenth of a 300-unit farm, i.e. that a lump off the cost
    // is scale-sensitive where a multiplier on the crew is not.
    //
    // **That property is exactly what §4.8 gives up, deliberately.** A kit raises what a worker
    // delivers per turn, so `turns_geared / turns_bare` is `1 / (1 + gear)` on a garden and on a
    // farm alike. What a job's size decides is the number of turns it takes at that ratio. The pair
    // that replaced it is [`gear_shortens_the_build_and_never_the_job`], which asserts the half the
    // model does still guarantee — and the half that matters more.

    /// **⛔ THE PAIR: GEAR DOES SOMETHING, AND GEAR DOES NOT SHRINK THE JOB.**
    ///
    /// Ray's rule, verbatim: *"The build kits increase workers productivity ONLY, that is workers can
    /// now do more work. A jobs work requirement NEVER changes."* Both halves are asserted here
    /// because **either alone is satisfied by a broken model**: *"the work required is identical"*
    /// passes for a kit that does nothing at all, and *"the equipped pool finishes sooner"* passes
    /// for the retired subtraction, which finished sooner by shrinking the pile.
    ///
    /// **The work-required half is measured as the work the pool actually BANKED**, not as the
    /// stamped cost — the stamped cost never moved even under the subtraction, because
    /// `LadderConfig::effective_build_cost` shrank a *bar* the meter was compared against and the
    /// retired `forage::banked_or_paid_off` then jumped the meter up to the raw cost. So a test
    /// asserting on the cost field would have passed against the very model this replaced. What the
    /// subtraction genuinely changed is how much work the crew had to produce: `cost − workers ×
    /// gear`, strictly less than the job.
    #[test]
    fn gear_shortens_the_build_and_never_the_job() {
        let ladder = LadderConfig::builtin();
        // The tool each web ships is read off the roster rather than transcribed, so a retune moves
        // the fixture with the game.
        let equipped = crate::equipment_config::EquipmentConfig::builtin();
        let fresh = crate::components::BandEquipment::start_stocked(&equipped);

        /// A pool big enough that the shipped rungs finish in a handful of turns — the third
        /// sample, so the pair is asserted across the whole crew axis rather than at a thin one.
        const A_CREW_THAT_OUT_PRODUCES_A_RUNG: u32 = 12;

        for key in [
            shipped::plant_tended(),
            shipped::plant_farm(),
            shipped::animal_pen(),
        ] {
            let rung = ladder.rung(key);
            let cost = rung
                .build_cost(RUNG_COST_UNSCALED)
                .expect("a rung the climb names has a build meter");
            // **Asked at the rung under test**, which is the pair every pricing seam resolves
            // at: a tool bound to another rung must not lend this one its offset.
            let rung_key = key.wire_key();
            let per_worker = equipped
                .build_kit_for_branch(key.branch, Some(&rung_key))
                .map(|kit| {
                    equipped.build_work_per_worker(&kit, &fresh, key.branch, Some(&rung_key))
                })
                .expect("the shipped roster serves both webs");
            assert!(
                per_worker > NO_BUILD_GEAR,
                "fixture: {key:?}'s web must have a tool, or both arms are the same arm"
            );

            for pool in [SOLE_BUILDER, A_CREW_OF_TWO, A_CREW_THAT_OUT_PRODUCES_A_RUNG] {
                let bare = raise_to_completion(rung, cost, pool, NO_BUILD_GEAR);
                let geared = raise_to_completion(rung, cost, pool, per_worker);

                // **(a) THE JOB IS THE SAME SIZE.** Neither pool finished for less work than the
                // rung declares — which is what *"a job's work requirement never changes"* means
                // when it is stated about the crew rather than about a field.
                assert!(
                    bare.banked >= cost && geared.banked >= cost,
                    "{key:?} at {pool}: a build must be worked off in full — bare banked {} and \
                     equipped banked {} against a job of {cost}",
                    bare.banked,
                    geared.banked
                );
                // And neither over-runs it by more than the last turn's supply, so the pair above is
                // a real bracket rather than a one-sided inequality anything could pass.
                assert!(
                    bare.banked < cost + bare.supply && geared.banked < cost + geared.supply,
                    "{key:?} at {pool}: a build must not be worked past its own cost by more than \
                     one turn's supply — bare {} / equipped {} against {cost}",
                    bare.banked,
                    geared.banked
                );

                // **(b) AND THE GEAR STILL DOES SOMETHING.** Strictly sooner, at the same head
                // count, on the same job.
                assert!(
                    geared.turns < bare.turns,
                    "{key:?} at {pool}: the equipped pool must finish sooner — {} turns against {}",
                    geared.turns,
                    bare.turns
                );
            }
        }
    }

    /// What one pool's run at one rung came to: how long it took, what it banked getting there, and
    /// the per-turn supply that bracket is measured against.
    struct RaisedBuild {
        turns: u32,
        banked: f32,
        supply: f32,
    }

    /// Drive a rung's real accrual seam to completion and report the three. **The completion test is
    /// the shipped one** — `progress >= cost`, the same comparison every source's predicate makes —
    /// so a change to what "finished" means moves this with it.
    fn raise_to_completion(
        rung: &RungDef,
        cost: f32,
        pool: u32,
        gear_per_worker: f32,
    ) -> RaisedBuild {
        /// A build that has not finished by here is a fixture fault, not a slow build: the slowest
        /// arm above is a lone bare-handed builder on the dearest shipped rung, which is 90 turns.
        const A_RUN_LONGER_THAN_ANY_SHIPPED_BUILD: u32 = 10_000;
        let supply = rung.build_accrual(rung.verb_id(), true, pool, gear_per_worker);
        assert!(
            supply > NO_BUILD_PROGRESS,
            "fixture: a staffed pool must produce something"
        );
        let mut banked = RUNG_UNSTARTED;
        for turn in 1..=A_RUN_LONGER_THAN_ANY_SHIPPED_BUILD {
            banked += supply;
            if banked >= cost {
                return RaisedBuild {
                    turns: turn,
                    banked,
                    supply,
                };
            }
        }
        panic!("fixture: a staffed build must finish");
    }

    /// **THE GEAR IS A SUM OVER THE CREW, NEVER AN AVERAGE** (§6.2) — the partly-equipped-party rule
    /// the carries already run on. The coverage seam arms a **prefix** of the pool, so the weighted
    /// rate × head count is what the pool actually carries; an un-geared hand still brings its own
    /// [`PER_WORKER_OUTPUT`] and neither dilutes the equipped one nor multiplies it.
    #[test]
    fn the_gear_contribution_sums_over_the_crew_and_floors_at_neutral() {
        const PER_WORKER: f32 = 0.5;
        assert_eq!(gear_work_supply(PER_WORKER, 0), NO_BUILD_GEAR);
        assert_eq!(gear_work_supply(PER_WORKER, 2), 2.0 * PER_WORKER);
        assert_eq!(gear_work_supply(PER_WORKER, 20), 20.0 * PER_WORKER);
        assert_eq!(
            gear_work_supply(NO_BUILD_GEAR, 20),
            NO_BUILD_GEAR,
            "a crew carrying nothing that helps delivers nothing, however many of them there are"
        );
        // A negative contribution cannot make a worker worse than bare-handed —
        // `EquipmentConfig::validate` rejects one, and this is the arithmetic's own guard.
        assert_eq!(gear_work_supply(-5.0, 2), NO_BUILD_GEAR);
        assert_eq!(
            build_work_per_worker_turn(-5.0),
            PER_WORKER_OUTPUT,
            "and the per-worker rate floors at bare hands rather than below them"
        );
    }

    /// **A KITLESS POOL STILL BUILDS** — bare hands deliver [`PER_WORKER_OUTPUT`], so `build_work` is
    /// an **addend** rather than the whole rate. The neutral read as a multiplier's `1.0` would
    /// double every un-geared builder; read as this model's `0.0` it changes nothing, which is what
    /// [`NO_BUILD_GEAR`] states.
    #[test]
    fn bare_hands_deliver_the_worker_output_and_a_kit_adds_to_it() {
        assert_eq!(build_work_per_worker_turn(NO_BUILD_GEAR), PER_WORKER_OUTPUT);
        const A_KIT: f32 = 0.5;
        assert_eq!(
            build_work_per_worker_turn(A_KIT),
            PER_WORKER_OUTPUT + A_KIT,
            "a kit is worth its own delivery ON TOP of the hands holding it"
        );
        assert_eq!(
            pool_work_supply(A_CREW_OF_TWO, NO_BUILD_GEAR),
            activity_work(A_CREW_OF_TWO),
            "and a bare build pool is exactly what any other bare pool of that size supplies"
        );
    }

    /// **A FULLY-GEARED ANIMAL BUILD IS UNMOVED, AND THE CONVERSION IS A ROUND TRIP.**
    ///
    /// `build_work` shipped at `8.5` meaning *units taken off the job, per worker*, and that `8.5`
    /// was itself **minted** from a still earlier `build_rate` **multiplier of ×1.5 on the crew's
    /// output**, converted at the reference keeper crew of 2 on a 50-unit `Tame` (×1.5 saved 8.33 of
    /// 25 turns, i.e. ≈17 units of the job, i.e. 8.5 per worker).
    ///
    /// §4.8 makes the stat a per-worker output term again, so inverting that mint needs **no
    /// reference crew and no reference job**: `PER_WORKER_OUTPUT + build_work = 1.5` gives `0.5`, and
    /// the tool is the same tool it always was. This asserts the round trip lands on the same turn
    /// count the multiplier gave — which is what makes `0.5` a **unit conversion** rather than a
    /// tuning choice. (Every number here is provisional until the arc's tuning spread, §4.14.)
    #[test]
    fn a_fully_geared_reference_crew_tames_in_the_turns_the_retired_multiplier_gave() {
        let ladder = LadderConfig::builtin();
        let pastoral = ladder.rung(shipped::animal_pastoral());
        /// The reference keeper crew the animal costs were priced against — see
        /// `the_food_peak_preserves_every_rungs_stated_build_length`.
        const KEEPERS: u32 = 2;
        /// What the retired ×1.5 multiplier bought at this crew: `ceil(50 / (2 × 1.5))`.
        const GEARED_TURNS: u32 = 17;

        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        let fresh = crate::components::BandEquipment::start_stocked(&equipment);
        let per_worker = equipment
            .build_kit_for_branch(shipped::animal(), None)
            .map(|kit| equipment.build_work_per_worker(&kit, &fresh, shipped::animal(), None))
            .expect("the shipped roster carries an animal build tool");
        assert_eq!(
            build_work_per_worker_turn(per_worker),
            THE_RETIRED_BUILD_RATE_MULTIPLIER,
            "the shipped `build_work` must be the retired multiplier re-expressed, or this is a \
             tuning change wearing a conversion's clothes"
        );

        let cost = pastoral
            .build_cost(RUNG_COST_UNSCALED)
            .expect("the pastoral rung builds");
        let accrual = pastoral.build_accrual(pastoral.verb_id(), true, KEEPERS, per_worker);
        assert_eq!(
            build_turns_remaining(cost, RUNG_UNSTARTED, accrual),
            Some(GEARED_TURNS),
            "a fully-geared reference keeper crew must finish where the multiplier left it"
        );
        // And a HALF-geared crew is honestly slower, which it was not under the uncovered
        // multiplier: one set of hurdles among the crew bought the whole ×1.5 there.
        let half = pastoral.build_accrual(
            pastoral.verb_id(),
            true,
            KEEPERS,
            per_worker / KEEPERS as f32,
        );
        let half_turns =
            build_turns_remaining(cost, RUNG_UNSTARTED, half).expect("a staffed build finishes");
        assert!(
            half_turns > GEARED_TURNS,
            "half the crew equipped must take longer than all of it: {half_turns} vs \
             {GEARED_TURNS}"
        );
    }

    /// **What one equipped worker was worth before any of this** — the `build_rate` multiplier on the
    /// crew's output that `build_work` was minted from, and the number the shipped `build_work` must
    /// re-express now that the stat is a per-worker output term again.
    const THE_RETIRED_BUILD_RATE_MULTIPLIER: f32 = 1.5;

    /// **The turns estimate is `ceil(remaining / this turn's work)`, and a STALL has no estimate.**
    /// `None` is the wire's [`sim_schema::NO_BUILD_TURNS_ESTIMATE`], and a stall is the only thing
    /// that earns it: a build nobody is advancing cannot be quoted a finish date, and a huge number
    /// would read as a promise.
    ///
    /// **A cost already at or below the meter is `1`, NOT `None`** — the work is banked, so the job
    /// finishes the first turn anybody works it, and conflating that with *"no answer"* is what made
    /// the estimate vanish as hands were added.
    #[test]
    fn the_turns_estimate_rounds_up_and_declines_to_quote_a_stall() {
        const COST: f32 = 50.0;
        assert_eq!(build_turns_remaining(COST, RUNG_UNSTARTED, 2.0), Some(25));
        assert_eq!(build_turns_remaining(COST, 40.0, 3.0), Some(4), "rounds up");
        assert_eq!(
            build_turns_remaining(COST, 49.9, 2.0),
            Some(1),
            "the last sliver is still a turn"
        );
        assert_eq!(
            build_turns_remaining(COST, COST, 2.0),
            Some(BUILD_FINISHES_IN_ONE_TURN),
            "a job whose work is already banked finishes on the next worked turn"
        );
        assert_eq!(
            build_turns_remaining(-1.0, RUNG_UNSTARTED, 2.0),
            Some(BUILD_FINISHES_IN_ONE_TURN),
            "and so does a bar already below zero, which is an ANSWER rather than a stall. **No \
             KIT can reach this state since §4.8** — gear is an addend on the pool's supply, not a \
             subtraction from the job — so what it guards is a caller handing this seam a negative \
             remainder, never an over-geared crew"
        );
        assert_eq!(
            build_turns_remaining(COST, 10.0, 0.0),
            None,
            "a stalled build has no finite estimate"
        );
    }

    /// **AN OVER-GEARED CREW IS QUOTED ONE TURN, NOT "NO ESTIMATE"** — the projection half, on the
    /// shipped roster and at a crew a real band can staff, because that is where the defect was
    /// visible: the compose sheet is by definition looking at a rung nobody has started.
    ///
    /// **⛔ ONE TURN IS REACHED BY OUT-PRODUCING THE JOB, NEVER BY ARITHMETIC — and this test used
    /// to assert the opposite.**
    ///
    /// It read: *"six keepers each holding a set of handling gear take `6 × 8.5 = 51` work units off
    /// a 50-unit `Tame`, so the unfloored `effective_build_cost` hands `build_turns_remaining` a bar
    /// below zero — the quote must fall to `1`"*. That fixture **encoded the defect §4.8 corrected**:
    /// the build completed on its first worked turn whatever the crew did, so past six keepers the
    /// crew axis meant nothing at all.
    ///
    /// So it is re-aimed rather than deleted, and it now pins both sides of the claim:
    ///
    /// - the crew that used to finish by arithmetic is quoted an **honest span**;
    /// - [`BUILD_FINISHES_IN_ONE_TURN`] is still **reachable and still an answer** — by a pool whose
    ///   supply covers the whole job in one turn, which is the same no-cap outcome fifty bare hands
    ///   reach and is allowed for that reason.
    #[test]
    fn one_turn_is_reached_by_out_producing_the_job_not_by_the_gear_paying_it_off() {
        /// The `taming_cost_multiplier` of a species that costs exactly the rung's own price — the
        /// regime the shipped roster's rabbit, fowl, crag goat, wild sheep and snow hare are all in.
        const UNSCALED_SPECIES: f32 = RUNG_COST_UNSCALED;
        let ladder = LadderConfig::builtin();
        let pastoral = ladder.rung(shipped::animal_pastoral());
        let cost = pastoral
            .build_cost(UNSCALED_SPECIES)
            .expect("the pastoral rung builds");
        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        let fresh = crate::components::BandEquipment::start_stocked(&equipment);
        let per_worker = equipment
            .build_kit_for_branch(shipped::animal(), None)
            .map(|kit| equipment.build_work_per_worker(&kit, &fresh, shipped::animal(), None))
            .expect("the shipped roster carries an animal build tool");

        let quote = |keepers: u32| {
            ladder.projected_build_turns(
                pastoral,
                UNSCALED_SPECIES,
                RUNG_UNSTARTED,
                keepers,
                per_worker,
                BuildGate::Open,
                ONE_SOURCE_LOAD,
            )
        };

        // **The span is struck from the BALANCE, not the raw supply** — a projection is quoted net
        // of the rot exactly as the live stamp is, so the expectation reads the same seam.
        let balance = |keepers: u32| {
            pastoral.build_balance(
                pastoral.verb_id(),
                true,
                keepers,
                per_worker,
                ONE_SOURCE_LOAD,
                // This fixture is about the GEAR term; the store is not what it varies.
                FULLY_SERVED,
            )
        };

        /// The crew the retired subtraction finished this job by arithmetic at — `6 × 8.5 = 51`
        /// against a 50-unit `Tame`. Named so the re-aiming is legible: it is the same fixture.
        const THE_CREW_THE_SUBTRACTION_PAID_THE_JOB_OFF_AT: u32 = 6;
        let honest = quote(THE_CREW_THE_SUBTRACTION_PAID_THE_JOB_OFF_AT)
            .expect("a staffed crew on an open gate has an answer");
        assert_eq!(
            Some(honest),
            build_turns_remaining(
                cost,
                RUNG_UNSTARTED,
                balance(THE_CREW_THE_SUBTRACTION_PAID_THE_JOB_OFF_AT)
            )
            .map(BuildTurns::Turns),
            "the crew that used to finish by arithmetic must be quoted the span it actually works"
        );
        assert!(
            !matches!(honest, BuildTurns::Turns(BUILD_FINISHES_IN_ONE_TURN)),
            "and that span must not still be one turn, or the fixture proves nothing"
        );

        // **The one-turn answer is still reachable, and still an ANSWER rather than silence** — by
        // a pool that genuinely banks the whole job in a turn, net of what the meter bleeds.
        let out_producing = (1..)
            .find(|keepers| balance(*keepers) >= cost)
            .expect("some pool out-produces a 50-unit job");
        assert!(
            out_producing > THE_CREW_THE_SUBTRACTION_PAID_THE_JOB_OFF_AT,
            "fixture: out-producing the job must take strictly more hands than the subtraction \
             needed, or the two arms are the same arm"
        );
        assert_eq!(
            quote(out_producing),
            Some(BuildTurns::Turns(BUILD_FINISHES_IN_ONE_TURN)),
            "a pool that banks the whole job in a turn finishes it in a turn"
        );
        // **And a crew EXACTLY at the maintenance rate is quoted HOLDING, not silence** — a
        // projection states the same standing fact a running build does. The *rotting* half is
        // unreachable on this rung with whole hands (its demand is `1.0`, so the only staffing
        // under the rate is no staffing at all, which is `None` by design); the plant web's
        // demand of `2.0` is where that arm is pinned — `build_turns_on_the_wire.rs`.
        //
        // **Asked of a BARE pool, because `upkeep_crew_needed` is the bare-handed count** (§4.8):
        // an equipped keeper out-produces the rate this rung asks of it, so the crew that exactly
        // pays it is a crew carrying nothing — which is the state that reading has always
        // described. That is the change working, not a hole in it.
        assert_eq!(
            ladder.projected_build_turns(
                pastoral,
                UNSCALED_SPECIES,
                RUNG_UNSTARTED,
                pastoral.upkeep_crew_needed(ONE_SOURCE_LOAD),
                NO_BUILD_GEAR,
                BuildGate::Open,
                ONE_SOURCE_LOAD,
            ),
            Some(BuildTurns::Holding),
            "a quoted bare crew that exactly pays the rate holds the meter — and says so"
        );

        // And the quote is monotone into that floor rather than falling off it: each added hand
        // shortens the job until it cannot be shortened further. **Measured from the first crew
        // that clears the maintenance rate** — below it there is no finite quote at all, by design.
        let finite = |keepers: u32| -> u32 {
            match quote(keepers) {
                Some(BuildTurns::Turns(turns)) => turns,
                other => panic!("a crew of {keepers} above the rate must quote a count: {other:?}"),
            }
        };
        let first = (1..)
            .find(|keepers| matches!(quote(*keepers), Some(BuildTurns::Turns(_))))
            .expect("some pool out-raises this rung's rot");
        let mut previous = finite(first);
        for keepers in (first + 1)..=out_producing {
            let turns = finite(keepers);
            assert!(
                turns <= previous,
                "adding a hand must never lengthen the quote: {turns} at {keepers} vs {previous}"
            );
            previous = turns;
        }
    }

    /// A rung with **no verb** is never driven — the `wild` rungs, which are nothing to *build*:
    /// you take what is there. (Retargeted from `pastoral`, which used to be the verbless example
    /// because taming accrued implicitly off a Sustain hunt; it now has the `tame` verb, so `wild`
    /// is what is left to make this point with.)
    #[test]
    fn a_verbless_rung_is_never_driven() {
        let ladder = LadderConfig::builtin();
        for key in [shipped::animal_wild(), shipped::plant_wild()] {
            let wild = ladder.rung(key);
            for improvement in [
                None,
                Some(shipped::cultivate()),
                Some(shipped::sow()),
                Some(shipped::tame()),
                Some(shipped::corral()),
            ] {
                assert_eq!(
                    wild.build_accrual(improvement, true, reference_crew(wild), NO_BUILD_GEAR),
                    0.0
                );
            }
            assert_eq!(wild.build_cost(RUNG_COST_UNSCALED), None);
            assert_eq!(wild.upkeep_demand(ONE_SOURCE_LOAD), NO_UPKEEP_DEMAND);
        }
    }

    /// **Sustain is not a taming verb** — the §4.1 de-conflation, asserted at the engine seam: the
    /// `pastoral` rung's meter advances under `Tame` and under nothing else. The sim-level twin of
    /// this (a Sustain hunt leaves `domestication_progress` at zero) lives in the labor tests.
    #[test]
    fn the_pastoral_rung_is_driven_by_tame_and_only_by_tame() {
        let ladder = LadderConfig::builtin();
        let pastoral = ladder.rung(shipped::animal_pastoral());
        let build = pastoral.build.as_ref().expect("the pastoral rung builds");

        assert_eq!(
            pastoral.build_accrual(
                Some(shipped::tame()),
                true,
                reference_crew(pastoral),
                NO_BUILD_GEAR,
            ),
            expected_net(pastoral, reference_crew(pastoral))
        );
        assert_eq!(
            pastoral.build_cost(RUNG_COST_UNSCALED),
            Some(build.work_cost)
        );
        for improvement in [
            None,
            Some(shipped::cultivate()),
            Some(shipped::sow()),
            Some(shipped::corral()),
        ] {
            assert_eq!(
                pastoral.build_accrual(improvement, true, reference_crew(pastoral), NO_BUILD_GEAR,),
                0.0,
                "{improvement:?} must not tame a herd — only Tame does"
            );
        }
        // Right verb, gate lapsed → nothing accrues (progress is neither lost nor advanced).
        assert_eq!(
            pastoral.build_accrual(
                Some(shipped::tame()),
                false,
                reference_crew(pastoral),
                NO_BUILD_GEAR,
            ),
            0.0
        );
    }

    /// **Every rung that can be neglected declares a grace, and the two webs are not monotone in the
    /// same direction** — which is the whole reason the dial is per-rung rather than global. On
    /// plants the *newest* rung is the most fragile (a standing crop wants hands every turn; the
    /// cleared ground under it keeps its clearing longer); on animals the *highest* is the most
    /// forgiving (the fence does the holding). Asserted as the two orderings, not as four literals,
    /// so a retune moves the numbers without moving the claim.
    #[test]
    fn the_neglect_grace_is_per_rung_and_the_two_webs_disagree_about_its_direction() {
        let ladder = LadderConfig::builtin();
        // **Every branch is asked on the one trigger there is** — consecutive turns of unmet
        // upkeep (`docs/plan_standing_upkeep.md` §2.4). The penalties still differ in kind (a plant
        // meter bleeds, an animal flock sheds); the grace that gates them does not.
        let tended = ladder.rung(shipped::plant_tended()).upkeep_grace_turns();
        let field = ladder.rung(shipped::plant_farm()).upkeep_grace_turns();
        let pastoral = ladder.rung(shipped::animal_pastoral()).upkeep_grace_turns();
        let pen = ladder.rung(shipped::animal_pen()).upkeep_grace_turns();

        assert!(
            field < tended,
            "a standing crop is more fragile than the cleared ground under it: {field} vs {tended}"
        );
        assert!(
            pastoral < pen,
            "the fence buys TURNS as well as a slower rate: {pastoral} vs {pen}"
        );
        for grace in [tended, field, pastoral, pen] {
            assert!(
                grace > NO_NEGLECT_GRACE,
                "every buildable rung forgives something"
            );
        }
        // A rung with nothing built on it has nothing to forgive, on either trigger.
        for key in [shipped::plant_wild(), shipped::animal_wild()] {
            assert_eq!(ladder.rung(key).neglect_grace_turns(), NO_NEGLECT_GRACE);
            assert_eq!(ladder.rung(key).upkeep_grace_turns(), NO_NEGLECT_GRACE);
        }
        // **No shipped rung counts un-worked BUILD turns any more** — the trigger the plant branch
        // retired in slice 3 and the animal branch in slice 4.
        for key in ladder.rungs.iter().map(RungDef::rung_id) {
            assert_eq!(
                ladder.rung(key).neglect_grace_turns(),
                NO_NEGLECT_GRACE,
                "{}:{} still declares a build grace",
                key.branch.as_str(),
                key.id_str()
            );
        }
    }

    /// **EVERY BUILT RUNG COSTS WORK TO HOLD, and every one counts SHORTFALL turns**
    /// (`docs/plan_standing_upkeep.md` §2.4). The two halves are one statement: a rung with a
    /// standing cost is one whose neglect is measured as unmet demand, so `build.grace_turns` — the
    /// *un-worked-build* trigger — is `null` on all four and the live grace is the upkeep's.
    ///
    /// The two webs pay the penalty in different currencies (a plant meter bleeds, an animal flock
    /// sheds) and quote the rate in different units (`flat` per patch, `source_load` per keeper-load),
    /// which is exactly what the scale term exists to express — but *what* is owed, and *when* it
    /// starts costing, is now one mechanism for both.
    ///
    /// Its predecessor asserted a split about the retired `decay_fraction_per_turn`, which the upkeep
    /// replaced outright: two dials described one mechanic and could disagree, giving a rung that
    /// bled faster than it cost to hold.
    #[test]
    fn every_built_rung_declares_a_standing_upkeep_and_none_counts_unworked_turns() {
        let ladder = LadderConfig::builtin();
        for key in [
            shipped::plant_tended(),
            shipped::plant_farm(),
            shipped::animal_pastoral(),
            shipped::animal_pen(),
        ] {
            let rung = ladder.rung(key);
            assert!(
                rung.declares_upkeep()
                    && rung.upkeep_demand(A_TWENTY_HEAD_FLOCK) > NO_UPKEEP_DEMAND,
                "{}:{} costs work to hold",
                key.branch.as_str(),
                key.id_str()
            );
            assert!(
                rung.upkeep_grace_turns() > NO_NEGLECT_GRACE,
                "{}:{} forgives some shortfall before the penalty bites",
                key.branch.as_str(),
                key.id_str()
            );
            assert_eq!(
                rung.build.as_ref().and_then(|build| build.grace_turns),
                None,
                "{}:{} counts shortfall turns, so the build's own grace would be a second number \
                 nothing reads",
                key.branch.as_str(),
                key.id_str()
            );
        }
        // **BOTH WEBS SCALE, AND EACH SUPPLIES ITS OWN MEASURE** — a herd is as many keeper-loads
        // as it has animals, a patch as many tender-loads as its tile's `K` is worth. `flat` is
        // retired: the plant rungs carried it on the reading that a patch is one tile and so has
        // nothing for the rate to ride, and a tile's own `K` is exactly that count.
        assert_eq!(
            ladder
                .rung(shipped::plant_tended())
                .upkeep
                .as_ref()
                .map(|upkeep| upkeep.scaled_by),
            Some(UpkeepScale::SourceLoad)
        );
        assert_eq!(
            ladder
                .rung(shipped::animal_pen())
                .upkeep
                .as_ref()
                .map(|upkeep| upkeep.scaled_by),
            Some(UpkeepScale::SourceLoad)
        );
    }

    // **RETIRED: `the_plant_rungs_declare_a_build_crew_and_the_animal_rungs_do_not`** — the two
    // plant rungs declared a `crew_needed` and the two animal ones did not, because a herd's crew
    // came from its size. **No rung declares one now** (`docs/plan_standing_upkeep.md` §2.2): the
    // player states a build's staffing, so there is no rung-level number left to be asymmetric
    // about.

    /// **The published countdown reads without any subtraction**: `0` means the penalty is biting
    /// *now*, `N > 0` means it starts in `N` more un-worked turns, and a source nobody has neglected
    /// reads the full grace plus one ("walk away and you have this long").
    #[test]
    fn the_neglect_countdown_is_zero_exactly_when_the_penalty_bites() {
        const GRACE: u32 = 2;
        assert_eq!(neglect_grace_remaining(0, GRACE), GRACE + 1);
        assert_eq!(neglect_grace_remaining(1, GRACE), GRACE);
        // The last forgiven turn: one turn left, and nothing has been lost yet.
        assert_eq!(neglect_grace_remaining(GRACE as u16, GRACE), 1);
        // The first turn the penalty applies (`neglect > grace`) — and every turn after it.
        assert_eq!(neglect_grace_remaining(GRACE as u16 + 1, GRACE), 0);
        assert_eq!(neglect_grace_remaining(u16::MAX, GRACE), 0);
    }

    /// A grace that outlasts its own build makes walking away free for longer than it took to build
    /// — the penalty evaporating silently, which is the failure every bound in `validate_build`
    /// guards against.
    #[test]
    fn rejects_a_grace_that_outlasts_its_own_build() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "tended");
            // The reference build is one builder against a 50-unit job — 50 turns — since the rung
            // stopped declaring a crew to measure it at (`docs/plan_standing_upkeep.md` §2.2). The
            // bound loosened; a grace of 50 still swallows the whole build.
            json["rungs"][idx]["build"]["grace_turns"] = (50).into();
        });
        assert_rejects(err, "plant:tended");
    }

    /// **The shipped rungs clear the grace bound**, and that is worth pinning positively: the bound
    /// moved from `1 / progress_per_turn` to `work_cost / reference_output`, so retuning a cost
    /// silently changes what a grace is allowed to be.
    ///
    /// **It reads the UPKEEP's grace, which is the live one** ([`RungDef::upkeep_grace_turns`]). It
    /// asked [`RungDef::neglect_grace_turns`] until the build trigger retired off every rung, after
    /// which it compared a constant [`NO_NEGLECT_GRACE`] against a positive turn count — an assertion
    /// that passed because the thing it measured had moved, which reads as coverage while guarding
    /// nothing. The invariant itself is unchanged: *a grace that outlasts its own build makes walking
    /// away free*, on whichever trigger the rung actually counts.
    #[test]
    fn every_shipped_grace_is_shorter_than_its_own_reference_build() {
        let ladder = LadderConfig::builtin();
        for key in [
            shipped::plant_tended(),
            shipped::plant_farm(),
            shipped::animal_pastoral(),
            shipped::animal_pen(),
        ] {
            let rung = ladder.rung(key);
            let turns = build_turns_remaining(
                rung.build_cost(RUNG_COST_UNSCALED)
                    .expect("the rung builds"),
                RUNG_UNSTARTED,
                reference_accrual(rung),
            )
            .expect("a staffed build finishes");
            // **The bound is only a bound on a grace that EXISTS** — a rung forgiving nothing is
            // trivially inside it, which is exactly how this test came to pass while measuring a
            // constant. Its sibling
            // (`the_neglect_grace_is_per_rung_and_the_two_webs_disagree_about_its_direction`) owns
            // the orderings; this restates only the liveness the bound needs.
            let grace = rung.upkeep_grace_turns();
            assert!(
                grace > NO_NEGLECT_GRACE,
                "{key:?}: a buildable rung must declare the grace this bound is about"
            );
            assert!(
                grace < turns,
                "{key:?}: grace {grace} must be shorter than its {turns}-turn reference build"
            );
        }
    }

    // **RETIRED: `rejects_a_build_crew_of_nobody`** — the bound on `crew_needed`, which retired with
    // the field (`docs/plan_standing_upkeep.md` §2.2): the player states a build's staffing, so there
    // is no rung-level floor left to be zero.

    // **RETIRED with the dial they bounded: `rejects_a_decay_that_bleeds_the_whole_job_in_a_turn`,
    // `rejects_a_zero_build_decay_in_favour_of_null` and `rejects_negative_decay`** — all three
    // guarded `RungBuild::decay_fraction_per_turn`, which the upkeep replaced outright
    // (`docs/plan_standing_upkeep.md` §2.4). What an improvement loses is now what its keepers did
    // not supply, so the guards that matter are the upkeep's own: a positive finite rate
    // (`rejects_an_upkeep_of_nothing`) and a grace that cannot outlast the build
    // (`rejects_an_upkeep_grace_that_outlasts_its_own_build`).

    #[test]
    fn rejects_a_duplicate_rung_id() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "tended");
            json["rungs"][idx]["id"] = "wild".into();
        });
        assert_rejects(err, "plant:wild");
    }

    #[test]
    fn rejects_a_duplicate_rung_order() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["order"] = (2).into();
        });
        assert_rejects(err, "animal:pen");
    }

    /// Every branch needs its wild source. (A branch that merely *renumbers* its rungs is caught
    /// earlier and more precisely by the sequential check; this guard is what's left — a branch with
    /// no ladder at all, which would otherwise read as "this food web cannot be intensified" with
    /// nothing on the map to explain it.)
    #[test]
    fn rejects_a_branch_without_exactly_one_first_rung() {
        let err = reject(|json| {
            let rungs = json["rungs"].as_array_mut().expect("array");
            rungs.retain(|rung| rung["branch"] != "plant");
        });
        assert_rejects(err, "rungs[plant]");
    }

    #[test]
    fn rejects_a_first_rung_that_requires_something() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "wild");
            json["rungs"][idx]["requires_rung"] = "pastoral".into();
        });
        assert_rejects(err, "animal:wild");
    }

    #[test]
    fn rejects_a_rung_that_requires_nothing_below_it() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "tended");
            json["rungs"][idx]["requires_rung"] = Value::Null;
        });
        assert_rejects(err, "plant:tended");
    }

    #[test]
    fn rejects_a_rung_that_skips_a_step() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["requires_rung"] = "wild".into();
        });
        assert_rejects(err, "animal:pen");
    }

    #[test]
    fn rejects_a_rung_requiring_a_rung_that_does_not_exist() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["requires_rung"] = "paddock".into();
        });
        assert_rejects(err, "animal:pen");
    }

    /// **A VERB THE CODE HAS NEVER HEARD OF IS A VALID VERB** - verbs are config identities, so a
    /// rung renamed to `plough` loads (it is the command text that must then say `build plough`).
    #[test]
    fn a_verb_the_code_has_never_heard_of_loads() {
        let mut json: Value =
            serde_json::from_str(BUILTIN_INTENSIFICATION_LADDER).expect("builtin parses as json");
        let idx = rung_index(&json, "plant", "tended");
        json["rungs"][idx]["verb"] = "plough".into();
        let ladder = LadderConfig::from_json_str(&json.to_string())
            .expect("a configured verb is as good as a shipped one");
        assert_eq!(
            ladder
                .rung_for_verb(VerbId::new("plough"))
                .map(RungDef::rung_id),
            Some(shipped::plant_tended())
        );
    }

    // Both knowledge-link rejection tests used to reach for `penning` / `seed_selection` as their
    // *unknown* name. Slice 4 coded both, so they need a name that is still genuinely unmapped -
    // `animal_magnetism` (a name no discovery maps).
    #[test]
    fn rejects_an_unknown_unlock_knowledge() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["unlock_knowledge"] = "animal_magnetism".into();
        });
        assert_rejects(err, "animal:pen");
    }

    /// **A SITE RELAXATION NAMES A LESSON THE SIM HAS.** The boot check is the same one
    /// `unlock_knowledge` gets, so a typo cannot ship a rule no faction can ever select.
    #[test]
    fn rejects_a_site_relaxation_naming_an_unknown_lesson() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "farm");
            json["rungs"][idx]["site_relaxations"][0]["knowledge"] = "irrigation".into();
        });
        assert_rejects(err, "site_relaxations[0].knowledge");
    }

    /// **A SIZE TIER IS CONFIG THE BOOT CHECKS**: a non-positive keeper gain, rings that do not ascend
    /// from 1, a tier on a rung that is not enclosed and an unknown taught lesson are all refused.
    #[test]
    fn rejects_a_malformed_size_tier() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["size_tiers"][0]["keeper_ratio_gain"] = 0.0.into();
        });
        assert_rejects(err, "size_tiers[0]");
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["size_tiers"][0]["min_rings"] = 0.into();
        });
        assert_rejects(err, "size_tiers[0]");
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pastoral");
            let tiers = json["rungs"][rung_index(json, "animal", "pen")]["size_tiers"].clone();
            json["rungs"][idx]["size_tiers"] = tiers;
        });
        assert_rejects(err, "size_tiers");
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["size_tiers"][0]["earns_knowledge"] = "animal_magnetism".into();
        });
        assert_rejects(err, "earns_knowledge");
    }

    /// **A KNOWLEDGE GAIN IS A POSITIVE MULTIPLIER ON A KNOWN LESSON**, on a herd rung only.
    #[test]
    fn rejects_a_malformed_knowledge_gain() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["knowledge_gains"][0]["regrowth_gain"] = (-1.0).into();
        });
        assert_rejects(err, "knowledge_gains[0]");
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["knowledge_gains"][0]["knowledge"] = "animal_magnetism".into();
        });
        assert_rejects(err, "knowledge_gains[0].knowledge");
    }

    /// **THE RANCH IS A TIER OF THE PEN AND ITS LESSON IS ON THE ROSTER**: the shipped pen's tier is
    /// found by rings, a ring short of it is no tier, and the roster carries the lesson the tier teaches.
    #[test]
    fn the_shipped_pen_declares_a_ranch_whose_lesson_is_on_the_roster() {
        let ladder = LadderConfig::builtin();
        let pen = ladder.rung(shipped::animal_pen());
        let tier = pen.size_tiers.first().expect("the pen declares a tier");
        assert_eq!(
            pen.size_tier_for(tier.min_rings).map(|t| t.id.as_str()),
            Some("ranch")
        );
        assert!(pen.size_tier_for(tier.min_rings - 1).is_none());
        assert!(ladder
            .knowledge_roster()
            .iter()
            .any(|entry| entry.knowledge == "selective_breeding"));
    }

    /// **A RELAXATION LOOSENS A RULE THE RUNG HAS**: on a rung with `site_requirement: null` there is
    /// nothing to loosen, and the load says so.
    #[test]
    fn rejects_a_site_relaxation_on_a_rung_that_asks_nothing_of_the_site() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "farm");
            json["rungs"][idx]["site_requirement"] = Value::Null;
        });
        assert_rejects(err, "site_relaxations");
    }

    /// **THE EFFECTIVE RULE IS THE LAST RELAXATION THE FACTION HOLDS**, else the rung's own - the
    /// shipped Farm's own rule needs a gathering site; Seed Selection drops it and keeps the water
    /// rule; Worked Land drops it and the water rule too; a people holding both is judged by the
    /// looser Worked Land rule.
    #[test]
    fn the_effective_site_rule_is_the_last_held_relaxation() {
        let ladder = LadderConfig::builtin();
        for rung in [shipped::plant_tended(), shipped::plant_farm()] {
            let rung = ladder.rung(rung);
            let own = rung
                .effective_site_requirement(&|_| false)
                .expect("the rung asks something of the site");
            assert!(own.requires_gathering_site);
            let seeded = rung
                .effective_site_requirement(&|name| name == "seed_selection")
                .expect("the relaxation still asks something");
            assert!(!seeded.requires_gathering_site);
            assert!(
                seeded.requires_fresh_water,
                "Seed Selection keeps the water rule"
            );
            assert!(seeded.min_forage_capacity > own.min_forage_capacity);
            let worked = rung
                .effective_site_requirement(&|name| name == "worked_land")
                .expect("the relaxation still asks something");
            assert!(!worked.requires_gathering_site);
            assert!(!worked.requires_fresh_water, "Worked Land asks no water");
            assert!(worked.min_forage_capacity > own.min_forage_capacity);
            let both = rung
                .effective_site_requirement(&|_| true)
                .expect("the relaxation still asks something");
            assert!(
                !both.requires_fresh_water,
                "holding both lessons judges by the looser Worked Land rule"
            );
        }
        let wild = ladder.rung(shipped::plant_wild());
        assert!(
            wild.site_relaxations.is_empty(),
            "foraging is site-bound: no lesson relaxes the wild rung"
        );
    }

    #[test]
    fn rejects_an_unknown_earns_knowledge() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "wild");
            json["rungs"][idx]["earns_knowledge"] = "irrigation".into();
        });
        assert_rejects(err, "plant:wild");
    }

    /// A rung that costs nothing is free the turn any crew touches it — the silent-disable failure
    /// mode, one axis over from a rate of zero.
    #[test]
    fn rejects_a_free_rung() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "tended");
            json["rungs"][idx]["build"]["work_cost"] = (0.0).into();
        });
        assert_rejects(err, "plant:tended");
    }

    /// **The herd lever rejects zero** — at zero every migratory herd walks its corridor without
    /// wearing a trail while the dial reads live (issue #215).
    #[test]
    fn rejects_a_herd_traffic_rate_of_zero() {
        let err = reject(|json| {
            json["route_traffic"]["work_per_herd_tile"] = (0.0).into();
        });
        assert_rejects(err, "route_traffic.work_per_herd_tile");
    }

    /// **…and a non-finite rate**, which JSON cannot spell, so the struct is mutated directly and
    /// handed to the same `validate` every load path runs.
    #[test]
    fn rejects_a_non_finite_herd_traffic_rate() {
        for bad in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
            let mut ladder = (*LadderConfig::builtin()).clone();
            ladder.route_traffic.work_per_herd_tile = bad;
            let err = ladder
                .validate()
                .expect_err("a non-finite herd traffic rate should be rejected");
            assert_rejects(err, "route_traffic.work_per_herd_tile");
        }
    }

    /// **THE COUNTING LEVERS ARE REFUSED WHEN THEY CANNOT DIVIDE**: a standard that is zero or a
    /// floor that is zero or above the standard.
    #[test]
    fn rejects_a_malformed_material_counting() {
        for (key, bad) in [
            ("standard_reading", 0.0),
            ("floor_reading", 0.0),
            ("floor_reading", 0.9),
        ] {
            let err = reject(|json| {
                json["material_counting"][key] = bad.into();
            });
            assert_rejects(err, &format!("material_counting.{key}"));
        }
        for bad in [f32::NAN, f32::INFINITY] {
            let mut ladder = (*LadderConfig::builtin()).clone();
            ladder.material_counting.standard_reading = bad;
            assert_rejects(
                ladder.validate().expect_err("non-finite standard"),
                "material_counting.standard_reading",
            );
        }
    }

    /// **A `counts_by` must name an axis the material declares, and a material its block declares.**
    #[test]
    fn rejects_a_counts_by_naming_an_axis_the_material_lacks() {
        let materials = crate::materials_config::MaterialsConfig::builtin();
        LadderConfig::builtin()
            .validate_against_materials(&materials)
            .expect("the shipped counting validates");
        let mut ladder = (*LadderConfig::builtin()).clone();
        let pen = ladder
            .rungs
            .iter_mut()
            .find(|rung| rung.build_count_axis("hurdles").is_some())
            .expect("the pen counts its hurdles");
        pen.build
            .as_mut()
            .expect("build")
            .counts_by
            .insert("hurdles".to_string(), "no_such_axis".to_string());
        assert_rejects(
            ladder
                .validate_against_materials(&materials)
                .expect_err("an unknown axis"),
            "counts_by[hurdles]",
        );
    }

    /// **A STORE IS JUDGED AGAINST A WANT IN THE WANT'S OWN CURRENCY** — the same raw count of stout
    /// hurdles covers a bill poor ones fall short of, and a plain-count material is its raw count.
    #[test]
    fn on_hand_is_counted_in_panels_for_a_counted_material() {
        use crate::components::LocalStore;
        use crate::materials_config::BandKey;
        use crate::scalar::scalar_from_f32;
        let ladder = LadderConfig::builtin();
        let stocked = |reading: f32| {
            let mut store = LocalStore::new();
            let readings = BTreeMap::from([
                ("stoutness".to_string(), reading),
                ("span".to_string(), reading),
            ]);
            store.deposit_material(
                "hurdles",
                BandKey(vec![0, 0]),
                scalar_from_f32(10.0),
                &readings,
            );
            store
        };
        let bill = 8.0;
        let stout = ladder.on_hand_for_want(&stocked(0.9), "hurdles", false);
        let poor = ladder.on_hand_for_want(&stocked(0.3), "hurdles", false);
        let standard = ladder.on_hand_for_want(&stocked(0.6), "hurdles", false);
        assert!(stout >= bill, "ten stout hurdles cover {stout} panels");
        assert!(poor < bill, "ten poor hurdles cover {poor} panels");
        assert!(
            (standard - 10.0).abs() < 1e-4,
            "the standard is a plain count"
        );
        assert!((ladder.on_hand_for_want(&stocked(0.9), "stone", false) - 0.0).abs() < 1e-6);
    }

    /// **ONE MATERIAL HAS ONE COUNTING AXIS** — a second rung counting hurdles on the other axis is
    /// refused at load, since the accessor reads the first.
    #[test]
    fn rejects_two_rungs_counting_one_material_by_different_axes() {
        let mut ladder = (*LadderConfig::builtin()).clone();
        let other = ladder
            .rungs
            .iter_mut()
            .find(|rung| rung.upkeep.is_some() && rung.upkeep_count_axis("hurdles").is_none())
            .expect("a second rung with an upkeep");
        other
            .upkeep
            .as_mut()
            .expect("upkeep")
            .counts_by
            .insert("hurdles".to_string(), "span".to_string());
        assert_rejects(
            ladder.validate().expect_err("disagreeing axes"),
            "counts_by[hurdles]",
        );
    }

    /// The pen counts hurdles by span to build and stoutness to mend, at the 0.6 the hide hurdle reads.
    #[test]
    fn the_pen_counts_its_hurdles_by_quality() {
        let ladder = LadderConfig::builtin();
        assert_eq!(ladder.build_count_axis_of("hurdles"), Some("span"));
        assert_eq!(ladder.upkeep_count_axis_of("hurdles"), Some("stoutness"));
        assert_eq!(ladder.upkeep_count_axis_of("stone"), None);
        assert_eq!(ladder.material_counting.standard_reading, 0.6);
    }

    /// **A herd trail may never be more fragile than a people trail** — a herd grace below the
    /// people grace is rejected; equal is the floor and is accepted.
    #[test]
    fn rejects_a_herd_disuse_grace_below_the_people_grace() {
        let err = reject(|json| {
            let people = json["route_traffic"]["disuse_grace_turns"]
                .as_u64()
                .expect("the people grace is an integer");
            json["route_traffic"]["herd_disuse_grace_turns"] = (people - 1).into();
        });
        assert_rejects(err, "route_traffic.herd_disuse_grace_turns");

        let mut ladder = (*LadderConfig::builtin()).clone();
        ladder.route_traffic.herd_disuse_grace_turns = ladder.route_traffic.disuse_grace_turns;
        ladder
            .validate()
            .expect("a herd grace equal to the people grace is legal");
    }

    // **RETIRED: `rejects_a_free_investment` / `rejects_a_starving_investment`** — the two bounds on
    // `yield_fraction_while_building` (`0 < f < 1`). The dial is gone: an investment's cost is the
    // crew's whole turn now, which is neither free nor tunable, so there is no fraction left to bound.
    // What replaced them is the upkeep block's own bound below, guarding the same failure mode (a
    // number that reads like a live dial while meaning "no cost at all").

    /// **A parked `0` upkeep is rejected in favour of `null`** — the exact rule
    /// `decay_fraction_per_turn` follows, and for the exact reason: `work_per_turn: 0` means *"this
    /// rung costs nothing to hold"* while **reading** like a dial someone chose, which is how
    /// `animal:pastoral`'s dead `0.01` decay survived for slices documenting a mechanic the sim did
    /// not have.
    #[test]
    fn rejects_a_parked_zero_upkeep_in_favour_of_null() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["upkeep"] = serde_json::json!({
                "work_per_turn": 0.0,
                "scaled_by": "source_load",
                "grace_turns": 0,
            });
        });
        assert_rejects(err, "animal:pen");
    }

    /// **A negative upkeep would PAY the crew for holding the thing.** Same bound, other side.
    #[test]
    fn rejects_a_negative_upkeep() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["upkeep"] = serde_json::json!({
                "work_per_turn": -1.0,
                "scaled_by": "source_load",
                "grace_turns": 2,
            });
        });
        assert_rejects(err, "animal:pen");
    }

    /// **`scaled_by` must name a coded primitive** — the `behavior` idiom, where an unknown token is
    /// a parse failure rather than a silent default. A scale nobody coded would otherwise resolve to
    /// whatever `serde` fell back to, which is a demand nobody chose.
    #[test]
    fn rejects_an_unknown_upkeep_scale() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"][idx]["upkeep"] = serde_json::json!({
                "work_per_turn": 1.0,
                "scaled_by": "route_length",
                "grace_turns": 0,
            });
        });
        assert!(
            matches!(err, LadderConfigError::Parse(_)),
            "an unknown scale primitive must fail the PARSE, not resolve to a default: {err:?}"
        );
    }

    /// **A RUNG WITH NOTHING BUILT ON IT COSTS NOTHING TO HOLD**, on both webs — the honest zero
    /// rather than a sentinel. The two plant rungs are the only shipped records that declare an
    /// upkeep (`only_the_plant_rungs_declare_a_standing_upkeep` pins that split); what this asserts
    /// is the floor of the model, which no later slice may move: you cannot be billed for a wild
    /// stand or a wild herd.
    #[test]
    fn a_wild_rung_costs_nothing_to_hold() {
        let ladder = LadderConfig::builtin();
        for key in [shipped::plant_wild(), shipped::animal_wild()] {
            let rung = ladder.rung(key);
            assert!(
                rung.upkeep.is_none(),
                "{}:{} declares an upkeep — there is nothing built there to hold",
                key.branch.as_str(),
                key.id_str()
            );
            assert_eq!(
                rung.upkeep_demand(ONE_SOURCE_LOAD),
                NO_UPKEEP_DEMAND,
                "…so its demand is the honest zero"
            );
            assert_eq!(
                rung.upkeep_crew_needed(ONE_SOURCE_LOAD),
                NO_CREW_ON_THIS_ACTIVITY,
                "…and nobody is needed to keep it"
            );
        }
    }

    /// **AN UPKEEP GRACE MAY NOT OUTLAST THE RUNG'S OWN BUILD**, the twin of the build grace's bound
    /// and for the identical reason: forgive shortfall for longer than it took to raise the rung and
    /// holding it is free over the whole span anyone would notice. The reference is one builder, the
    /// most forgiving reading.
    #[test]
    fn rejects_an_upkeep_grace_that_outlasts_its_own_build() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "tended");
            // The tended rung is 50 work units, i.e. 50 turns at one builder.
            json["rungs"][idx]["upkeep"]["grace_turns"] = (50).into();
        });
        assert_rejects(err, "plant:tended");
    }

    // ---- The three allocations, and the work each produces -----------------------------------

    /// **A herd big enough to want real keeping**, in head — the scale term
    /// [`UpkeepScale::SourceLoad`] reads. Chosen well above one so a scaled demand cannot be mistaken
    /// for a flat one.
    const A_TWENTY_HEAD_FLOCK: f32 = 20.0;

    /// **A standing demand of one worker-turn**, so a crew of two covers it with a hand to spare and
    /// a crew of one covers it exactly — the two readings a shortfall test needs either side of.
    const A_DEMAND_OF_ONE_WORKER_TURN: f32 = 1.0;

    /// **THE PLAYER STATES THE SPLIT** (`docs/plan_standing_upkeep.md` §2.2). Each activity's crew
    /// produces its own work directly — no pool, no priority order, no derived share — so the three
    /// numbers are independent and each is exactly `workers × PER_WORKER_OUTPUT`.
    #[test]
    fn each_activitys_crew_produces_its_own_work() {
        assert_eq!(
            activity_work(A_CREW_OF_TWO),
            A_CREW_OF_TWO as f32 * PER_WORKER_OUTPUT
        );
        assert_eq!(
            activity_work(NO_CREW_ON_THIS_ACTIVITY),
            NO_UPKEEP_DEMAND,
            "nobody on an activity produces nothing for it — which is the whole of 'off'"
        );
        // **It does not read the floor**, and that is the change: a build crew is not pulling on the
        // source, and a source nobody is harvesting has no floor for them to read.
        let ladder = LadderConfig::builtin();
        let rung = ladder.rung(shipped::plant_tended());
        // Above the rung's maintenance rate, or the assertion would be that zero equals zero.
        let a_crew_above_the_rate = rung
            .upkeep_crew_needed(ONE_SOURCE_LOAD)
            .saturating_add(A_CREW_OF_TWO);
        #[allow(non_snake_case)]
        let A_CREW_ABOVE_THE_RATE = a_crew_above_the_rate;
        for floor in [STRIP_IT_BARE_FLOOR, 0.15, FOOD_PEAK_FLOOR, 0.8, 1.0] {
            assert_eq!(
                rung.build_accrual(
                    Some(shipped::cultivate()),
                    true,
                    A_CREW_ABOVE_THE_RATE,
                    NO_BUILD_GEAR,
                ),
                expected_net(rung, A_CREW_ABOVE_THE_RATE),
                "the build banks the same net whatever floor the gatherers hold ({floor})"
            );
        }
    }

    /// **THE FLOOR CAME OFF THE BUILD RATE, AND THE SHIPPED PACE IS UNCHANGED.** `learn_multiplier`
    /// is exactly `×1.0` at the food peak — the floor a fresh assignment gets — so every rung's
    /// stated build length is what it was; only sub-peak floors build faster now.
    ///
    /// **This is the slice's own proof**, and it is asserted against the retired arithmetic rather
    /// than against a remembered number: `crew × PER_WORKER_OUTPUT × learn_multiplier(peak)` is what
    /// the accrual used to be, and it must still equal what it is.
    #[test]
    fn taking_the_floor_off_the_build_rate_is_pacing_neutral_at_the_food_peak() {
        assert_eq!(
            learn_multiplier(FOOD_PEAK_FLOOR),
            1.0,
            "the premise: the food peak is the multiplier's identity"
        );
        let ladder = LadderConfig::builtin();
        for key in ladder.rungs.iter().map(RungDef::rung_id) {
            let rung = ladder.rung(key);
            let Some(verb) = rung.verb_id() else {
                continue;
            };
            for crew in [SOLE_BUILDER, A_CREW_OF_TWO, 10] {
                let now = rung.build_accrual(Some(verb), true, crew, NO_BUILD_GEAR);
                // The retired arithmetic, verbatim — and nothing is netted off it, because the
                // maintenance rate never was a term in a build's accrual once §4.6a deleted the
                // fullness test that made the builders supply it. What is compared is the floor's
                // term alone, which is what this proof is about.
                let before = crew as f32 * PER_WORKER_OUTPUT * learn_multiplier(FOOD_PEAK_FLOOR);
                assert_eq!(
                    now,
                    before,
                    "{}:{} at {crew} builders must bank what it banked at the food peak",
                    key.branch.as_str(),
                    key.id_str()
                );
            }
        }
    }

    /// **A crew that leaves nothing standing** — `learn_multiplier(0.0)` is `0`. It used to zero the
    /// build; it is now a knowledge term only, so a stripping *gatherer* beside a builder no longer
    /// stalls the build.
    const STRIP_IT_BARE_FLOOR: f32 = 0.0;

    /// **THE UPKEEP IS COVERED BY ITS OWN CREW, AND WHAT IS LEFT IS THE SHORTFALL** (§2.4). No
    /// ordering, no pool: `supplied = maintain_workers × PER_WORKER_OUTPUT`, and the rest goes unmet.
    #[test]
    fn the_maintain_crew_covers_the_demand_and_the_rest_is_shortfall() {
        // Two keepers against a one-worker-turn demand: covered, with a hand to spare.
        let supplied = activity_work(A_CREW_OF_TWO);
        assert_eq!(
            upkeep_shortfall(A_DEMAND_OF_ONE_WORKER_TURN, supplied),
            NO_UPKEEP_DEMAND,
            "a demand more than met leaves NOTHING short — never a negative, which would read as \
             the source paying its keepers"
        );
        // Nobody on the keeping: the whole demand goes unmet, which is the whole of "stop
        // maintaining this".
        assert_eq!(
            upkeep_shortfall(
                A_DEMAND_OF_ONE_WORKER_TURN,
                activity_work(NO_CREW_ON_THIS_ACTIVITY)
            ),
            A_DEMAND_OF_ONE_WORKER_TURN,
            "assigning zero keepers is how a player says 'let it go' — the demand still stands"
        );
        // Half-staffed: it slides at half rate, which is the continuity the retired binary
        // `tended_this_turn` flag could not express.
        const A_DEMAND_OF_TWO_WORKER_TURNS: f32 = 2.0;
        assert_eq!(
            upkeep_shortfall(A_DEMAND_OF_TWO_WORKER_TURNS, activity_work(SOLE_BUILDER)),
            A_DEMAND_OF_ONE_WORKER_TURN
        );
    }

    /// **THE THREE ALLOCATIONS ARE INDEPENDENT.** Staffing a build takes nothing from the take, and
    /// staffing the keeping takes nothing from either — the competition is for *hands*, which the
    /// band's own pool expresses, not for a share of one crew's turn.
    #[test]
    fn the_three_allocations_do_not_scale_one_another() {
        let ladder = LadderConfig::builtin();
        let rung = ladder.rung(shipped::plant_tended());
        const A_BIG_BUILD_CREW: u32 = 50;
        assert_eq!(
            rung.build_accrual(
                Some(shipped::cultivate()),
                true,
                A_BIG_BUILD_CREW, NO_BUILD_GEAR,),
            expected_net(rung, A_BIG_BUILD_CREW),
            "there is no cap on a build's crew: fifty hands finish a Cultivate in a turn, less the \
             rate they are also paying"
        );
        // And the upkeep's crew is priced by the same unit, so a reader can add the two and get the
        // band's real commitment to this source.
        assert_eq!(
            activity_work(A_BIG_BUILD_CREW) / A_BIG_BUILD_CREW as f32,
            PER_WORKER_OUTPUT,
            "one worker is worth one work unit on every activity — one currency, three claims"
        );
    }

    /// **HANDS TO MEET THE DEMAND** — the maintain activity's own `workers_needed`, and `0` for a
    /// rung that costs nothing to hold.
    ///
    /// **THE SHIPPED PLANT DEMANDS ARE WHOLE NUMBERS** (`2` and `4`), which is what the retune bought:
    /// a player can staff a tended patch *exactly*, where the retired sub-worker demands (`0.5` /
    /// `0.75`) rounded up to one hand and threw the rest of that hand away — the waste the band-level
    /// pool now has no way to create.
    #[test]
    fn the_upkeep_crew_needed_is_the_demand_in_whole_workers() {
        let ladder = LadderConfig::builtin();
        for key in ladder.rungs.iter().map(RungDef::rung_id) {
            let rung = ladder.rung(key);
            let demand = rung.upkeep_demand(ONE_SOURCE_LOAD);
            let expected = if rung.declares_upkeep() {
                demand.ceil() as u32
            } else {
                NO_CREW_ON_THIS_ACTIVITY
            };
            assert_eq!(
                rung.upkeep_crew_needed(ONE_SOURCE_LOAD),
                expected,
                "{}:{} — nobody is needed to hold something that costs nothing to hold, and a rung \
                 that does asks for its demand in whole hands",
                key.branch.as_str(),
                key.id_str()
            );
        }
        // A fractional demand still wants a whole worker — you cannot send half a keeper.
        const HALF_A_WORKER_TURN: f32 = 0.5;
        let rung = rung_with_upkeep(
            HALF_A_WORKER_TURN,
            UpkeepScale::SourceLoad,
            NO_NEGLECT_GRACE,
        );
        assert_eq!(rung.upkeep_crew_needed(ONE_SOURCE_LOAD), 1);
        let per_head = rung_with_upkeep(
            HALF_A_WORKER_TURN,
            UpkeepScale::SourceLoad,
            NO_NEGLECT_GRACE,
        );
        assert_eq!(per_head.upkeep_crew_needed(A_TWENTY_HEAD_FLOCK), 10);
    }

    /// **THE SHIPPED GRACES CLEAR THE LOOSENED BOUND.** `grace_turns < work_cost / reference_output`
    /// lost its `crew_needed` divisor when the rung stopped declaring a crew, so the reference is one
    /// builder and the bound got *looser*. Confirmed rather than assumed, and by an order of
    /// magnitude on every rung.
    #[test]
    fn the_shipped_graces_clear_the_loosened_bound() {
        let ladder = LadderConfig::builtin();
        for key in ladder.rungs.iter().map(RungDef::rung_id) {
            let rung = ladder.rung(key);
            let Some(build) = rung.build.as_ref() else {
                continue;
            };
            let turns_at_one_builder = build.work_cost / (SOLE_BUILDER as f32 * PER_WORKER_OUTPUT);
            // **Whichever trigger the rung counts on** — the build's un-worked turns (the animal
            // branch) or the upkeep's shortfall turns (the plant branch) — the bound is the same and
            // both are checked, so neither branch can grow a grace that outlasts its own build.
            for grace in [
                build.grace_turns,
                rung.upkeep.as_ref().map(|u| u.grace_turns),
            ]
            .into_iter()
            .flatten()
            {
                assert!(
                    (grace as f32) < turns_at_one_builder,
                    "{}:{} forgives {grace} turns against a {turns_at_one_builder}-turn \
                     one-builder job",
                    key.branch.as_str(),
                    key.id_str(),
                );
            }
        }
    }

    /// **THE DECAY IS THE SHORTFALL FRACTION AT THE RUNG'S OWN RATE, past the upkeep's own grace**
    /// (§2.4) — three dials answering three questions, where *shortfall was the decay* welded the
    /// demand to the rot rate and made either one unretunable.
    #[test]
    fn the_upkeep_decay_is_the_shortfall_fraction_at_the_rungs_own_rate() {
        const GRACE: u32 = 2;
        /// A rot rate deliberately unequal to the demand beside it — the whole point of the split is
        /// that the two are different numbers, and a fixture that made them equal would pass against
        /// the retired *shortfall is the decay* arithmetic too.
        const ROT_PER_TURN: f32 = 0.25;
        let rung = rung_with_meter_decay(
            A_DEMAND_OF_ONE_WORKER_TURN,
            UpkeepScale::SourceLoad,
            GRACE,
            ROT_PER_TURN,
        );
        for turns in 0..=GRACE as u16 {
            assert_eq!(
                rung.upkeep_decay(WHOLLY_UNSUPPLIED, turns),
                NO_UPKEEP_DECAY,
                "a grace of {GRACE} forgives turn {turns}"
            );
        }
        assert_eq!(
            rung.upkeep_decay(WHOLLY_UNSUPPLIED, GRACE as u16 + 1),
            ROT_PER_TURN,
            "…and the turn after it, a wholly unmaintained rung loses its own stated rate — never \
             the demand it went short by"
        );
        // **Proportional, which is the other half of the split**: half the hands, half the rot.
        assert_eq!(
            rung.upkeep_decay(WHOLLY_UNSUPPLIED / 2.0, GRACE as u16 + 1),
            ROT_PER_TURN / 2.0,
            "half short is half the rot"
        );
        assert_eq!(
            rung.upkeep_decay(FULLY_SUPPLIED, u16::MAX),
            NO_UPKEEP_DECAY,
            "and a fully staffed rung loses nothing however long it has been staffed"
        );
        // A rung with no upkeep has nothing to bleed, whatever it is handed.
        assert_eq!(
            LadderConfig::builtin()
                .rung(shipped::plant_wild())
                .upkeep_decay(WHOLLY_UNSUPPLIED, u16::MAX),
            NO_UPKEEP_DECAY
        );
        // **And neither does a rung whose penalty is not a meter bleed** — both animal rungs, whose
        // flock sheds at the husbandry config's own escape fractions instead. A second rate here
        // would be two numbers for one mechanic.
        for key in [shipped::animal_pastoral(), shipped::animal_pen()] {
            assert_eq!(
                LadderConfig::builtin()
                    .rung(key)
                    .upkeep_decay(WHOLLY_UNSUPPLIED, u16::MAX),
                NO_UPKEEP_DECAY,
                "{}:{} sheds animals rather than bleeding a meter",
                key.branch.as_str(),
                key.id_str()
            );
        }
    }

    // **RETIRED: `the_retention_bar_is_the_rungs_own_fraction_of_the_job`** — it pinned
    // `RungDef::retention_bar`, which is deleted with `retain_fraction` (see that field's
    // gravestone on `RungMeterDecay`). What it asserted has no successor because the mechanism has
    // none: a rung is achieved at the top of its span and lost the instant the position dips, and
    // what makes that safe is `interpolate`, whose own tests are below.

    /// **A POOL HAS NO LEFTOVER, UNDER EITHER MODE** (§2.5) — and that is the whole reason
    /// maintenance left the tile. An indivisible per-source supplier wastes whatever it does not
    /// spend, once per source, and the waste grows as gear makes a hand worth more.
    #[test]
    fn a_short_pool_is_spent_whole_under_both_modes() {
        /// Three demands that do not divide evenly into the pool, so a mode that rounded anywhere
        /// would leave a remainder this test can see.
        const DEMANDS: [f32; 3] = [2.0, 4.0, 1.0];
        /// Well under the `7.0` those demands total.
        const SHORT_POOL: f32 = 3.0;

        for mode in [UpkeepFundMode::Spread, UpkeepFundMode::Priority] {
            let shares = distribute_upkeep_pool(SHORT_POOL, &DEMANDS, mode);
            let spent: f32 = shares.iter().sum();
            assert!(
                (spent - SHORT_POOL).abs() < 1e-6,
                "{mode:?}: the whole pool is spent — {shares:?} sums to {spent}"
            );
            for (share, demand) in shares.iter().zip(DEMANDS) {
                assert!(
                    *share <= demand + 1e-6,
                    "{mode:?}: no source is funded past what it asked for — {share} against {demand}"
                );
            }
        }
    }

    /// **THE TWO MODES ANSWER DIFFERENTLY, and each answers what it is named for** (§2.5).
    #[test]
    fn spread_degrades_everything_and_priority_funds_in_order() {
        const DEMANDS: [f32; 3] = [2.0, 4.0, 1.0];
        /// Exactly half of the `7.0` total, so `spread`'s coverage is a clean one-half.
        const HALF_THE_TOTAL: f32 = 3.5;

        let spread = distribute_upkeep_pool(HALF_THE_TOTAL, &DEMANDS, UpkeepFundMode::Spread);
        for (share, demand) in spread.iter().zip(DEMANDS) {
            assert!(
                (share - demand / 2.0).abs() < 1e-6,
                "spread holds every source at the same coverage — {share} against {demand}"
            );
        }

        // **Priority funds in SLICE ORDER**, which is the caller's *most-invested first* ordering:
        // the ladder owns the arithmetic and the web owns the ranking, because "most invested" is a
        // per-web reading of a stamped meter cost.
        let priority = distribute_upkeep_pool(HALF_THE_TOTAL, &DEMANDS, UpkeepFundMode::Priority);
        assert_eq!(priority[0], DEMANDS[0], "the first claim is met in full");
        assert!(
            (priority[1] - (HALF_THE_TOTAL - DEMANDS[0])).abs() < 1e-6,
            "the second takes what is left — {}",
            priority[1]
        );
        assert_eq!(
            priority[2], 0.0,
            "and the marginal one rots, which is what the mode is for"
        );
    }

    /// **A pool that covers the total funds everything, and an EMPTY pool funds nothing** — the two
    /// ends, so neither mode can be right only in the middle.
    #[test]
    fn a_sufficient_pool_funds_every_source_and_an_empty_one_funds_none() {
        const DEMANDS: [f32; 3] = [2.0, 4.0, 1.0];
        const TOTAL: f32 = 7.0;

        for mode in [UpkeepFundMode::Spread, UpkeepFundMode::Priority] {
            let full = distribute_upkeep_pool(TOTAL, &DEMANDS, mode);
            for (share, demand) in full.iter().zip(DEMANDS) {
                assert!(
                    (share - demand).abs() < 1e-6,
                    "{mode:?}: a pool that covers the sum meets every demand"
                );
            }
            // And a pool bigger than the sum still funds no more than the sum — the leftover stays
            // in the pool rather than being poured into a source that did not ask for it.
            let ample = distribute_upkeep_pool(TOTAL * 2.0, &DEMANDS, mode);
            assert!(ample.iter().sum::<f32>() <= TOTAL + 1e-6);

            let empty = distribute_upkeep_pool(NO_UPKEEP_DEMAND, &DEMANDS, mode);
            assert!(
                empty.iter().all(|share| *share == NO_UPKEEP_DEMAND),
                "{mode:?}: nobody on the role means nobody is held"
            );
        }
    }

    /// **The mode round-trips its command/wire token, and an unknown one is refused rather than
    /// guessed at** — silently reading a typo as the default would leave a player believing they had
    /// protected their Field.
    #[test]
    fn the_fund_mode_round_trips_its_token_and_refuses_an_unknown_one() {
        for mode in [UpkeepFundMode::Spread, UpkeepFundMode::Priority] {
            assert_eq!(UpkeepFundMode::from_token(mode.as_str()), Some(mode));
        }
        assert_eq!(UpkeepFundMode::from_token("sideways"), None);
        assert_eq!(
            UpkeepFundMode::default(),
            UpkeepFundMode::Spread,
            "an unstated policy singles nobody out"
        );
    }

    /// **The scale term is the generic piece** (§2.6) — `source_load` multiplies the declared rate
    /// by the source's own size, and reads the rate back untouched at one load, which is the
    /// reference every rung is quoted at.
    #[test]
    fn the_upkeep_scale_reads_the_sources_own_measure() {
        let per_load = rung_with_upkeep(A_DEMAND_OF_ONE_WORKER_TURN, UpkeepScale::SourceLoad, 0);
        assert_eq!(
            per_load.upkeep_demand(ONE_SOURCE_LOAD),
            A_DEMAND_OF_ONE_WORKER_TURN,
            "at one load the rate is what the rung declares — that is what makes it the quote"
        );
        assert_eq!(
            per_load.upkeep_demand(A_TWENTY_HEAD_FLOCK),
            A_DEMAND_OF_ONE_WORKER_TURN * A_TWENTY_HEAD_FLOCK,
            "twice the animals, twice the keeping"
        );
    }

    /// The shipped `animal:pen` record with an `upkeep` block bolted on — the fixture the upkeep
    /// seam's tests judge, so they exercise a **parsed** record rather than a hand-built struct that
    /// could drift from the config's own shape.
    fn rung_with_upkeep(work_per_turn: f32, scaled_by: UpkeepScale, grace_turns: u32) -> RungDef {
        rung_with_optional_meter_decay(work_per_turn, scaled_by, grace_turns, None)
    }

    // **RETIRED: `A_HALF_FULL_RETENTION_BAR`** — the bar these fixtures used to hold a rung at.
    // `retain_fraction` is deleted (see `RungMeterDecay`'s gravestone), so there is no bar for a
    // fixture to author and no endpoint for one to be read as.

    /// The same fixture with a `meter_decay` block — a rung whose penalty *is* a meter bleed, which
    /// no animal rung is and which is therefore the shape the plant web ships.
    fn rung_with_meter_decay(
        work_per_turn: f32,
        scaled_by: UpkeepScale,
        grace_turns: u32,
        per_turn: f32,
    ) -> RungDef {
        rung_with_optional_meter_decay(
            work_per_turn,
            scaled_by,
            grace_turns,
            Some(serde_json::json!({ "per_turn": per_turn })),
        )
    }

    fn rung_with_optional_meter_decay(
        work_per_turn: f32,
        scaled_by: UpkeepScale,
        grace_turns: u32,
        meter_decay: Option<serde_json::Value>,
    ) -> RungDef {
        let mut json: serde_json::Value =
            serde_json::from_str(BUILTIN_INTENSIFICATION_LADDER).expect("the builtin parses");
        let idx = rung_index(&json, "animal", "pen");
        json["rungs"][idx]["upkeep"] = serde_json::json!({
            "work_per_turn": work_per_turn,
            "scaled_by": scaled_by.as_str(),
            "grace_turns": grace_turns,
            "meter_decay": meter_decay,
        });
        // **The rung below has to move with it, or the fixture is not a LADDER.** These fixtures
        // author one rung's dials in isolation, but `validate_upkeep_climbs` judges the *pair* — a
        // pen demanding less than the pastoral rung under it is a negative derived delta and is
        // rejected on every load path. Matching the demand (and its scale, so the two are in one
        // unit) keeps the ladder flat, which the rule admits; only the pen rung is read back.
        let below = rung_index(&json, "animal", "pastoral");
        json["rungs"][below]["upkeep"]["work_per_turn"] = work_per_turn.into();
        json["rungs"][below]["upkeep"]["scaled_by"] = scaled_by.as_str().into();
        let ladder = LadderConfig::from_json_str(&json.to_string()).expect("the fixture is valid");
        ladder.rung(shipped::animal_pen()).clone()
    }

    // --- The ladder's knowledge dials. These bounds (and their rejection tests) **moved here from
    // `fauna_config::validate`** in slice 4, along with the dials themselves: both webs kept an
    // identical copy back when each had its own hard-coded earn site, and the ladder now states each
    // bound **once, for both webs**.

    #[test]
    fn rejects_a_ladder_nobody_could_ever_learn() {
        let err = reject(|json| json["knowledge"]["learn_rate"] = (0.0).into());
        assert_rejects(err, "knowledge");
    }

    /// **A free lesson is known before it is learned**, so every gate it holds opens on turn 1 — the
    /// silent-disable failure the cost side inherits from the rate it replaced.
    #[test]
    fn rejects_a_free_lesson() {
        for bad in [0.0, -1.0] {
            let err = reject(|json| json["knowledge"]["lesson_costs"]["herding"] = (bad).into());
            assert_rejects(err, "knowledge.lesson_costs[herding]");
        }
    }

    /// **Every lesson the sim can teach must be PRICED — a rung's and a bench's alike.** A missing
    /// entry would pace the lesson off a default nobody chose, which is the parked-`0` failure in a
    /// new costume, so it is a load failure instead.
    #[test]
    fn rejects_a_ladder_that_leaves_a_lesson_unpriced() {
        // A rung's own lesson…
        let err = reject(|json| {
            json["knowledge"]["lesson_costs"]
                .as_object_mut()
                .expect("lesson_costs is a map")
                .remove("penning");
        });
        assert_rejects(err, "knowledge.lesson_costs[penning]");
        // …and a craft, which no rung teaches at all.
        let err = reject(|json| {
            json["knowledge"]["lesson_costs"]
                .as_object_mut()
                .expect("lesson_costs is a map")
                .remove("weaving");
        });
        assert_rejects(err, "knowledge.lesson_costs[weaving]");
        // …and storage, which neither a rung nor a bench teaches: rot does.
        let err = reject(|json| {
            json["knowledge"]["lesson_costs"]
                .as_object_mut()
                .expect("lesson_costs is a map")
                .remove(crate::spoilage::STORAGE_KNOWLEDGE);
        });
        assert_rejects(err, "knowledge.lesson_costs[storage]");
    }

    /// **Every PRICED knowledge must be PLACED on the roster** - a rung teaches it or the config
    /// files it as a standalone. The failure this closes: `storage` was priced and gated two rungs
    /// but never placed, so it was learnable and invisible on the knowledge panel.
    #[test]
    fn rejects_a_priced_knowledge_that_is_not_placed_on_the_roster() {
        // Priced, but the standalone entry that places it is removed.
        let err = reject(|json| {
            json["standalone_knowledges"]
                .as_array_mut()
                .expect("standalone_knowledges is a list")
                .retain(|entry| entry["knowledge"] != crate::spoilage::STORAGE_KNOWLEDGE);
        });
        assert_rejects(err, "knowledge.lesson_costs[storage]");
    }

    /// The shipped ladder places every knowledge it prices.
    #[test]
    fn the_shipped_ladder_places_every_priced_knowledge() {
        let ladder = LadderConfig::builtin();
        let roster = ladder.knowledge_roster();
        for name in ladder.knowledge.lesson_costs.keys() {
            assert!(
                roster.iter().any(|entry| entry.knowledge == name)
                    || crate::crafting::CRAFTS_WITH_A_DISCOVERY.contains(&name.as_str()),
                "{name} is priced but not on the roster"
            );
        }
    }

    /// **The rot that counts as a full turn of storage practice must be a positive, finite number
    /// of turns of need.** `0` divides by zero (infinite practice for any rot, NaN for none), a
    /// negative flips the sign, and a non-finite value poisons the ratio — each would silently
    /// break the lesson's pace. Checked on the struct because JSON cannot spell NaN or infinity.
    #[test]
    fn rejects_a_storage_lesson_that_cannot_be_paced() {
        /// A negative dial, to pin the sign check apart from the zero check.
        const NEGATIVE_ROT_TURNS: f32 = -1.0;
        for bad in [
            0.0,
            NEGATIVE_ROT_TURNS,
            f32::NAN,
            f32::INFINITY,
            f32::NEG_INFINITY,
        ] {
            let mut knowledge = LadderConfig::builtin().knowledge.clone();
            knowledge.storage_lesson_rot_turns = bad;
            let err = validate_knowledge(&knowledge).expect_err(&format!(
                "storage_lesson_rot_turns = {bad} must be rejected"
            ));
            assert!(
                err.to_string().contains("storage_lesson_rot_turns"),
                "{bad}: {err}"
            );
        }
    }

    /// **Kept food must never teach faster than rot, and must teach at all**: the weight is finite,
    /// above zero and at most one; the age is at least one turn.
    #[test]
    fn rejects_a_kept_food_lesson_that_could_outpace_rot_or_never_pay() {
        /// Just past the ceiling: kept food would teach faster than rot.
        const PAST_THE_CEILING: f32 = 1.0001;
        /// A negative weight, to pin the sign check apart from the zero check.
        const NEGATIVE_WEIGHT: f32 = -0.25;
        for bad in [
            0.0,
            NEGATIVE_WEIGHT,
            PAST_THE_CEILING,
            f32::NAN,
            f32::INFINITY,
        ] {
            let mut knowledge = LadderConfig::builtin().knowledge.clone();
            knowledge.storage_kept_weight = bad;
            let err = validate_knowledge(&knowledge)
                .expect_err(&format!("storage_kept_weight = {bad} must be rejected"));
            assert!(
                err.to_string().contains("storage_kept_weight"),
                "{bad}: {err}"
            );
        }
        // The ceiling itself is legal: kept food may teach exactly as fast as rot.
        let mut knowledge = LadderConfig::builtin().knowledge.clone();
        knowledge.storage_kept_weight = MAX_STORAGE_KEPT_WEIGHT;
        assert!(validate_knowledge(&knowledge).is_ok());

        let mut knowledge = LadderConfig::builtin().knowledge.clone();
        knowledge.storage_kept_age_turns = MIN_STORAGE_KEPT_AGE_TURNS - 1;
        let err = validate_knowledge(&knowledge).expect_err("a kept age of 0 must be rejected");
        assert!(err.to_string().contains("storage_kept_age_turns"), "{err}");
    }

    #[test]
    fn rejects_a_knowledge_gate_that_is_open_or_shut_from_the_start() {
        // `0` → every knowledge is "known" before it is learned: every gate open on turn 1.
        let err = reject(|json| json["knowledge"]["completion_threshold"] = (0.0).into());
        assert_rejects(err, "knowledge");
        // `> 1` → unreachable, since the ledger clamps accrual to 1.0: no gate could EVER open.
        let err = reject(|json| json["knowledge"]["completion_threshold"] = (1.5).into());
        assert_rejects(err, "knowledge");
    }

    /// The shipped pace: every priced lesson takes a whole number of practice turns, and **each
    /// step up a knowledge row takes twice the practice of the step before it** (#556: 40 / 80 /
    /// 160 turns). A cost keyed by knowledge could drift apart silently, so the sweep is over the
    /// whole map rather than over one exemplar.
    #[test]
    fn the_builtin_ladder_is_learned_at_one_spread_pace() {
        /// The turns of practice the first knowledge of a row takes (the #556 spread); the second
        /// and third are `ROW_STEP_MULTIPLIER` times the one before.
        const FIRST_LESSON_TURNS: f32 = 40.0;
        /// How much longer each step up a knowledge-screen row takes than the one before.
        const ROW_STEP_MULTIPLIER: f32 = 2.0;
        /// The connection length a road lesson is priced against: a standing connection is credited
        /// `learn_rate × its tiles` a turn, so a road lesson costs its row price in TILE-TURNS, and
        /// one connection this long learns it at a worked site's pace.
        const ROAD_LESSON_REFERENCE_TILES: f32 = 5.0;
        let ladder = LadderConfig::builtin();
        let knowledge = &ladder.knowledge;
        // The knowledges a road rung teaches, read off the rungs rather than named.
        let road_taught: std::collections::BTreeSet<&str> = ladder
            .rungs
            .iter()
            .filter(|rung| ladder.source_kind(rung.branch) == Some(SourceKind::Road))
            .filter_map(|rung| rung.earns_knowledge.as_deref())
            .collect();
        assert!(
            road_taught.contains("roadbuilding") && road_taught.contains("paving"),
            "precondition: the road rungs teach the two road lessons, got {road_taught:?}"
        );
        assert!(knowledge.learn_rate > 0.0);
        assert!(knowledge.completion_threshold > 0.0 && knowledge.completion_threshold <= 1.0);
        assert!(
            !knowledge.lesson_costs.is_empty(),
            "the ladder prices lessons"
        );
        let turns_for = |name: &str| {
            let cost = knowledge.lesson_costs[name];
            knowledge.completion_threshold / (knowledge.learn_rate / cost)
        };
        for (name, cost) in &knowledge.lesson_costs {
            let per_turn_units = if road_taught.contains(name.as_str()) {
                ROAD_LESSON_REFERENCE_TILES
            } else {
                1.0
            };
            let turns =
                knowledge.completion_threshold / (knowledge.learn_rate * per_turn_units / cost);
            let steps = (turns / FIRST_LESSON_TURNS).log2() / ROW_STEP_MULTIPLIER.log2();
            assert!(
                turns >= FIRST_LESSON_TURNS - 1e-3 && (steps - steps.round()).abs() < 1e-3,
                "{name} should take {FIRST_LESSON_TURNS} turns doubled per row step, got {turns}"
            );
        }
        // The relation, on one exemplar row: each step up costs twice the one before.
        assert!(
            (turns_for("seed_selection") - ROW_STEP_MULTIPLIER * turns_for("cultivation")).abs()
                < 1e-3
        );
        assert!(
            (turns_for("worked_land") - ROW_STEP_MULTIPLIER * turns_for("seed_selection")).abs()
                < 1e-3
        );
        // And a road lesson is its row price in tile-turns.
        assert!(
            (turns_for("roadbuilding") - ROAD_LESSON_REFERENCE_TILES * turns_for("cultivation"))
                .abs()
                < 1e-3
        );
        assert!(
            (turns_for("paving") - ROW_STEP_MULTIPLIER * turns_for("roadbuilding")).abs() < 1e-3
        );
    }

    /// **A craft costs the same number of items as the shipped lesson cost implies, and it reads
    /// off the SAME cost a turn-worked lesson does** — the two are one currency charged on two
    /// quanta (`docs/plan_unit_costed_work.md` §4), which is what stops the bench and the ladder
    /// drifting apart.
    #[test]
    fn a_craft_is_learned_in_ten_items_at_the_shared_lesson_cost() {
        /// The items a shipped craft takes: a first-in-row lesson costs 40 (the #556 spread), and
        /// `craft_lesson_per_item` is 4.0, so 40 / 4.
        const SHIPPED_CRAFT_ITEMS: f32 = 10.0;
        let ladder = LadderConfig::builtin();
        let knowledge = &ladder.knowledge;
        for craft in crate::crafting::CRAFTS_WITH_A_DISCOVERY {
            let per_item = knowledge
                .ledger_credit(craft, knowledge.craft_lesson_per_item)
                .expect("validate prices every craft");
            let items = knowledge.completion_threshold / per_item;
            assert!(
                (items - SHIPPED_CRAFT_ITEMS).abs() < 1e-3,
                "{craft} should be learned in ~{SHIPPED_CRAFT_ITEMS} items, got {items}"
            );
        }
    }

    /// **PRACTICE DOES NOT SCALE WITH HANDS, and work does** — the two-currency rule at the seam
    /// (`docs/plan_unit_costed_work.md` §2). A lesson is credited once per source per turn, so a
    /// per-worker rate would let a faction learn ten times faster by piling hands onto one patch.
    ///
    /// Asserted as the **asymmetry**, because either half alone reads like an oversight: the build
    /// seam takes `workers` and moves with it, the lesson seam does not take them at all.
    #[test]
    fn a_lesson_is_paid_per_worked_turn_while_a_build_is_paid_per_worker() {
        let ladder = LadderConfig::builtin();
        let tended = ladder.rung(shipped::plant_tended());

        let lesson = |_workers: u32| {
            tended
                .knowledge_accrual(FOOD_PEAK_FLOOR, true, &ladder.knowledge)
                .map(|(_, amount)| amount)
        };
        assert_eq!(
            lesson(1),
            lesson(50),
            "fifty hands on one patch learn exactly what one hand does — the seam has no worker \
             term to give them"
        );
        let build = |workers| tended.build_accrual(tended.verb_id(), true, workers, NO_BUILD_GEAR);
        assert!(
            build(50) > build(1),
            "…while the same fifty hands build fifty times as fast: {} vs {}",
            build(50),
            build(1)
        );
    }

    /// **The earn seam** (§4), asserted at the rung: the lesson is the rung's `earns_knowledge` and
    /// the **amount** is the floor's, normalised so the food peak is ×1.0
    /// (`docs/plan_harvest_floor.md` §3). The sim-level twin (which rung a real hunt/forage resolves
    /// to) lives in the labor tests.
    ///
    /// It replaced `knowledge_earned_is_the_rungs_lesson_gated_on_stewardship_and_health`, whose
    /// subject — a **step** at the food peak, teach above / nothing below — is gone: restraint is a
    /// rate now, so the question "does this floor teach" has no answer and the assertions are about
    /// *how much* instead.
    #[test]
    fn knowledge_accrual_is_the_rungs_lesson_paced_by_the_floor() {
        let ladder = LadderConfig::builtin();
        let base = ladder
            .knowledge
            .ledger_credit("herding", ladder.knowledge.learn_rate)
            .expect("the ladder prices herding");
        let wild = ladder.rung(shipped::animal_wild());

        // The normalisation, which is the whole reason the multiplier is divided by the peak: a crew
        // holding the default floor learns at exactly the ladder's stated pace.
        assert_eq!(
            wild.knowledge_accrual(FOOD_PEAK_FLOOR, true, &ladder.knowledge),
            Some((HERDING_DISCOVERY_ID, base)),
            "the food peak is ×1.0 — today's ~20-turn lesson is still ~20 turns there"
        );

        // Strictly increasing in the floor, with a liveness bound beside it: an ordering assertion
        // alone would pass on an accrual that returned the same number everywhere.
        let mut previous = 0.0_f32;
        for floor in [0.1_f32, 0.25, FOOD_PEAK_FLOOR, 0.75, 1.0] {
            let (lesson, amount) = wild
                .knowledge_accrual(floor, true, &ladder.knowledge)
                .expect("a positive floor on a teaching rung earns its lesson");
            assert_eq!(lesson, HERDING_DISCOVERY_ID);
            assert!(
                amount > previous,
                "floor {floor} must learn faster than the one below it ({amount} vs {previous})"
            );
            previous = amount;
        }
        assert!(
            previous > base,
            "and a floor above the peak out-learns it: {previous} vs {base}"
        );

        // **Both degenerate ends.** Stripping teaches nothing because the rate is zero; watching
        // teaches nothing because the caller's `eligible` asks whether anything stands above the
        // floor, and at `1.0` nothing does.
        assert_eq!(
            wild.knowledge_accrual(STRIP_IT_BARE, true, &ladder.knowledge),
            None,
            "stripping the source teaches nothing"
        );
        assert_eq!(
            wild.knowledge_accrual(1.0, false, &ladder.knowledge),
            None,
            "watching teaches nothing — `eligible` is the caller's work predicate"
        );

        // Rung 2 teaches the rung-3 gate — the arc's whole claim, at the seam.
        assert_eq!(
            ladder
                .rung(shipped::animal_pastoral())
                .knowledge_accrual(FOOD_PEAK_FLOOR, true, &ladder.knowledge)
                .map(|(lesson, _)| lesson),
            Some(PENNING_DISCOVERY_ID)
        );
        assert_eq!(
            ladder
                .rung(shipped::plant_tended())
                .knowledge_accrual(FOOD_PEAK_FLOOR, true, &ladder.knowledge)
                .map(|(lesson, _)| lesson),
            Some(SEED_SELECTION_DISCOVERY_ID)
        );
        // The `animal:pen` rung teaches nothing.
        assert_eq!(
            ladder
                .rung(shipped::animal_pen())
                .knowledge_accrual(FOOD_PEAK_FLOOR, true, &ladder.knowledge)
                .map(|(lesson, _)| lesson),
            None
        );
        // Working a Farm teaches **Worked Land**, the lesson that loosens the Farm's own site rule.
        assert_eq!(
            ladder
                .rung(shipped::plant_farm())
                .knowledge_accrual(FOOD_PEAK_FLOOR, true, &ladder.knowledge)
                .map(|(lesson, _)| lesson),
            Some(crate::forage::WORKED_LAND_DISCOVERY_ID)
        );
        // A rung that teaches nothing yields nothing even when everything else holds.
        assert_eq!(
            ladder.rung(shipped::plant_tended()).knowledge_accrual(
                FOOD_PEAK_FLOOR,
                false,
                &ladder.knowledge
            ),
            None
        );
    }

    /// *"Take everything"* — the floor-`0` end of the dial, named because `0.0` as a bare argument
    /// reads as an absent value rather than as the deliberate instruction it is.
    const STRIP_IT_BARE: f32 = 0.0;

    /// **THE NORMALISATION, PINNED BY NAME: a Cultivate at the food peak still takes 25 turns.**
    ///
    /// This is why [`learn_multiplier`] divides by [`crate::fauna::MSY_BIOMASS_FRACTION`] rather than
    /// being a bare `floor`. The floor a fresh assignment carries
    /// ([`crate::components::DEFAULT_ESCAPEMENT_FLOOR`]) is the peak, so the ladder's shipped build
    /// lengths are the ones a player who touches nothing gets — the whole arc costs no rebalance at
    /// the default. Asserted for **every** rung with a build, so a new one cannot opt out.
    ///
    /// **It is also this slice's own pacing proof.** The costs were chosen so that a rung's reference
    /// crew at the food peak takes exactly the turns it took before improvements were priced in work
    /// (`docs/plan_unit_costed_work.md` §3): 25 turns on every shipped rung.
    #[test]
    fn the_food_peak_preserves_every_rungs_stated_build_length() {
        let ladder = LadderConfig::builtin();
        /// The turns every shipped rung's reference crew takes at the food peak — the pacing this
        /// slice is neutral against.
        const REFERENCE_BUILD_TURNS: u32 = 25;
        /// The Field's reference-crew build after the #556 spread raised its `work_cost` 75 → 90
        /// (90 / 3 workers); every other rung stays on `REFERENCE_BUILD_TURNS`.
        const FIELD_BUILD_TURNS: u32 = 30;
        // **EVERY reference crew is a FIXTURE now, not a config reading.** No rung declares a crew
        // — the player states a build's staffing (`docs/plan_standing_upkeep.md` §2.2) — so this
        // test names the staffings the shipped `work_cost`s were priced against. `pastoral` takes 2
        // (the claim rung 2 makes on plants: "you manage the wild source in place") and `pen` 3,
        // matching the plant rung that also *places* a source. See `intensification_ladder.json`'s
        // `_comment_costs`.
        const PASTORAL_REFERENCE_CREW: u32 = 2;
        const PEN_REFERENCE_CREW: u32 = 3;
        /// The plant rungs' reference crews, the two that used to be the `crew_needed` the ladder
        /// declared: `tended` was priced against the two hands its patch's wild Sustain gather
        /// wants, `field` against three.
        const TENDED_REFERENCE_CREW: u32 = 2;
        const FIELD_REFERENCE_CREW: u32 = 3;
        for (key, crew) in [
            (shipped::plant_tended(), TENDED_REFERENCE_CREW),
            (shipped::plant_farm(), FIELD_REFERENCE_CREW),
            (shipped::animal_pastoral(), PASTORAL_REFERENCE_CREW),
            (shipped::animal_pen(), PEN_REFERENCE_CREW),
        ] {
            let rung = ladder.rung(key);
            let expected_turns = if key == shipped::plant_farm() {
                FIELD_BUILD_TURNS
            } else {
                REFERENCE_BUILD_TURNS
            };
            // **THE REFERENCE CREW IS THE REFERENCE CREW AGAIN** (`docs/plan_standing_upkeep.md`
            // §4.6a): the maintenance rate is not a tax on building, so the staffing that banks the
            // reference `crew` worker-turns of progress is exactly `crew` hands. It briefly had to be
            // `crew` **plus** the hands the rate took, which is the reading this slice deleted.
            let accrual = rung.build_accrual(rung.verb_id(), true, crew, NO_BUILD_GEAR);
            assert_eq!(
                accrual,
                crew as f32 * PER_WORKER_OUTPUT,
                "{key:?}: a crew at the food peak with no gear banks exactly its head count — the \
                 normalisation's whole point"
            );
            assert_eq!(
                build_turns_remaining(
                    rung.build_cost(RUNG_COST_UNSCALED)
                        .expect("the rung builds"),
                    RUNG_UNSTARTED,
                    accrual,
                ),
                Some(expected_turns),
                "{key:?}: the food peak preserves the shipped {expected_turns}-turn build \
                 at its reference crew of {crew}"
            );
        }
    }

    /// **THE SMALLEST SHORTFALL (as a fraction of an improvement's demand) WORTH CALLING A BLEED** —
    /// the rot a turn is `shortfall_fraction × meter_decay.per_turn`, so with the smallest shipped
    /// `per_turn` (`0.5`) a 1% shortfall costs `0.005` of a work unit a turn: an order of magnitude
    /// above [`BOUNDARY_ROUND_OFF_ULPS`] at any shipped boundary, which is what lets the snap never
    /// swallow a real loss. A test pins that ratio against the shipped ladder.
    const SMALLEST_REAL_BLEED_FRACTION: f32 = 0.01;

    /// **THE BOUNDARY SNAP: A POSITION WITHIN ROUND-OFF OF A RUNG'S TOP IS THAT TOP, AND A REAL
    /// BLEED IS NOT.** Both directions land on the boundary, a position one real bleed away does not
    /// move, and the tolerance sits an order of magnitude below the smallest real per-turn change on
    /// every shipped boundary — so it can never swallow a loss.
    #[test]
    fn a_position_within_round_off_of_a_boundary_snaps_onto_it_and_a_real_bleed_does_not() {
        let ladder = LadderConfig::builtin();
        let branch = ladder.branch_of_kind(SourceKind::Patch);
        let cost_at = |def: &RungDef| def.build_cost(RUNG_COST_UNSCALED);
        let tended_top = rung_span(&ladder, ladder.rung(shipped::plant_tended()), &cost_at).1;
        let window = tended_top * f32::EPSILON * BOUNDARY_ROUND_OFF_ULPS;
        let snap = |position: f32| snap_to_rung_boundary(&ladder, branch, position, cost_at);
        // A hair under and a hair over (half the window each) both become the boundary itself.
        assert_eq!(snap(tended_top - window / 2.0), tended_top);
        assert_eq!(snap(tended_top + window / 2.0), tended_top);
        assert_eq!(snap(tended_top), tended_top);
        // One real bleed away is left alone, in both directions.
        let smallest_rot = ladder
            .rungs_of(branch)
            .into_iter()
            .filter_map(|rung| {
                rung.upkeep
                    .as_ref()
                    .and_then(|u| u.meter_decay.map(|d| d.per_turn))
            })
            .fold(f32::MAX, f32::min);
        let real_bleed = smallest_rot * SMALLEST_REAL_BLEED_FRACTION;
        assert_eq!(snap(tended_top - real_bleed), tended_top - real_bleed);
        assert_eq!(snap(tended_top + real_bleed), tended_top + real_bleed);
        // Never below the start of the ladder.
        assert_eq!(snap(-1.0), RUNG_UNSTARTED);
        // The tolerance is an order of magnitude under the smallest real bleed at EVERY boundary.
        const ORDERS_BELOW: f32 = 10.0;
        let mut boundary = RUNG_UNSTARTED;
        for rung in ladder.rungs_of(branch).into_iter().skip(1) {
            boundary += cost_at(rung).unwrap_or(NO_RUNG_WIDTH);
            assert!(
                boundary * f32::EPSILON * BOUNDARY_ROUND_OFF_ULPS * ORDERS_BELOW <= real_bleed,
                "{:?}: the snap window must stay far below a real bleed ({real_bleed})",
                rung.rung_id()
            );
        }
    }

    /// **A BUILD DOES NOT READ THE FLOOR AT ALL** — the same crew banks the same work whatever the
    /// gatherers beside them are doing (`docs/plan_standing_upkeep.md` §2.2).
    ///
    /// It replaced `a_deeper_floor_builds_slower_and_stripping_builds_nothing`, which pinned
    /// `learn_multiplier` on the accrual — the rate that replaced the `EcologyPhase::Thriving` gate
    /// (`docs/plan_harvest_floor.md` §3.2) on the rule *"a crew pulling hard on the source it is
    /// improving builds slowly"*. **That rule was written when one crew did both jobs.** The
    /// builders are a band-level pool now and are not pulling on anything, and a pool raising a
    /// source nobody is harvesting has no floor to read. The rate survives on
    /// [`RungDef::knowledge_accrual`], where restraint still shapes what is learned.
    #[test]
    fn a_build_banks_the_same_work_at_every_floor() {
        let ladder = LadderConfig::builtin();
        for key in [
            shipped::plant_tended(),
            shipped::plant_farm(),
            shipped::animal_pastoral(),
            shipped::animal_pen(),
        ] {
            let rung = ladder.rung(key);
            let crew = reference_crew(rung);
            let banked = rung.build_accrual(rung.verb_id(), true, crew, NO_BUILD_GEAR);
            // Liveness first: an invariance sweep alone would pass on an accrual that returned zero
            // everywhere, which is exactly what a broken gate looks like.
            assert!(banked > 0.0, "{key:?} must actually build");
            assert_eq!(
                banked,
                expected_net(rung, crew),
                "{key:?}: the builders bank their whole head count — the site's own crew owes the \
                 rate, and a build supplies none of it (§4.6a)"
            );
            // **The floor cannot reach it: `build_accrual` does not take one.** What a *gatherer*
            // beside them holds is asserted end-to-end by
            // `a_build_in_flight_leaves_the_take_row_alone`; here the seam's own signature is the
            // guarantee, and the pacing it preserves is
            // `taking_the_floor_off_the_build_rate_is_pacing_neutral_at_the_food_peak`.
            //
            // The two ends the retired rate was degenerate at — `1.0` (watching) and `0`
            // (stripping) — are therefore no longer build states at all. `STRIP_IT_BARE` survives
            // as the knowledge path's degenerate end.
            let _ = STRIP_IT_BARE;
            // The **other** degenerate end is the caller's, not this seam's: at `floor = 1.0` the
            // rate is its highest but nothing stands above the floor, so the caller's `eligible` is
            // false and nothing is built. Asserted here as the seam's half of it — `eligible = false`
            // is always zero, whatever the floor.
            assert_eq!(
                rung.build_accrual(rung.verb_id(), false, reference_crew(rung), NO_BUILD_GEAR,),
                0.0,
                "{key:?}: watching a source builds nothing, however restrained the watching"
            );
        }
    }

    /// **THE DECAY DOES NOT READ THE SOURCE'S COST MULTIPLIER, AND SINCE §2.4 IT CANNOT.** A bleed
    /// used to be a fraction of the rung's own `work_cost`, so it rode `cost_multiplier` and a rung's
    /// build:decay ratio stayed invariant per source for free. Shortfall is the decay now: what an
    /// improvement loses is what its **keepers** did not supply, which is a fact about the crew and
    /// the rung, not about how big the job was. A Steppe Runner is five times the work to tame and
    /// forgets at whatever rate its own upkeep names — the two are simply different questions.
    #[test]
    fn the_cost_multiplier_prices_the_job_and_never_the_upkeep() {
        let ladder = LadderConfig::builtin();
        let tended = ladder.rung(shipped::plant_tended());
        let build = tended.build.as_ref().expect("the tended rung builds");
        const TWICE_THE_WORK: f32 = 2.0;
        assert_eq!(
            tended.build_cost(TWICE_THE_WORK),
            Some(build.work_cost * TWICE_THE_WORK),
            "the multiplier is the source's own nature, and it prices the JOB"
        );
        // **The upkeep seam takes a `source_measure`, which is a different quantity entirely** — a
        // reading of how big the SOURCE is, not of how big the JOB was. At one load it is the rate
        // the rung declares and nothing about `cost_multiplier` has reached it, which is the whole
        // claim: a Steppe Runner is five times the work to tame and is kept at its own load.
        let upkeep = tended.upkeep.as_ref().expect("the tended rung is held");
        assert_eq!(
            tended.upkeep_demand(ONE_SOURCE_LOAD),
            upkeep.work_per_turn,
            "at one load the bill is the rung's declared rate, whatever the job cost to raise"
        );
    }

    /// **[`learn_multiplier`] is the one shape, and it is a seam.** Pinned at the three points that
    /// carry the model — both ends and the normalising middle — rather than at a table of literals,
    /// so swapping the linear curve for a knee changes this test's *values* and nothing else's.
    #[test]
    fn the_learn_multiplier_is_normalised_on_the_food_peak() {
        assert_eq!(learn_multiplier(FOOD_PEAK_FLOOR), 1.0);
        assert_eq!(learn_multiplier(STRIP_IT_BARE), 0.0);
        assert!(
            (learn_multiplier(1.0) - 2.0).abs() < f32::EPSILON,
            "leaving the whole source standing learns at ×2 — the trade the dial exists to offer, \
             at its limit, and it self-limits because nothing above the floor means no take"
        );
        // A negative floor cannot reach here (`components::floor_is_valid` fails closed at the
        // command boundary), but the multiplier must not hand back a *negative rate* if one ever did.
        assert_eq!(learn_multiplier(-1.0), 0.0);
    }

    // --- The plant branch's SITE requirement (the twin of `ceiling_required`, keyed on the land):
    // the scarcity that makes *which ground you can reach* the early game's real decision.

    /// The shipped rule, pinned: **every plant rung is site-bound and no animal rung is** (a herd
    /// carries its own site with it), and rung 3 adds fresh water on top of what rungs 1–2 ask.
    #[test]
    fn every_plant_rung_is_bound_to_a_gathering_site() {
        let ladder = LadderConfig::builtin();
        for key in [
            shipped::plant_wild(),
            shipped::plant_tended(),
            shipped::plant_farm(),
        ] {
            let site = ladder
                .rung(key)
                .site_requirement
                .unwrap_or_else(|| panic!("{key:?} must state its site rule"));
            assert!(
                site.requires_gathering_site,
                "{key:?} must stand on ground the people already work — that is the plant \
                 branch's scarcity, and rung 4 is the first rung to drop it"
            );
        }
        assert!(
            !ladder
                .rung(shipped::plant_farm())
                .site_requirement
                .expect("rung 3 has a site requirement")
                .requires_fresh_water,
            "the farm's own rule asks a gathering site and no water: sites are already the rich \
             ground, and water is asked only of the new ground Worked Land opens"
        );
        for key in [
            shipped::animal_wild(),
            shipped::animal_pastoral(),
            shipped::animal_pen(),
        ] {
            assert!(
                ladder.rung(key).site_requirement.is_none(),
                "{key:?} must ask nothing of the site — a herd carries its own"
            );
        }
    }

    /// **The site seam**, asserted at the rung: the rung judges the three readings and names *which*
    /// way the ground fell short, so the caller only phrases it. They are different problems with
    /// different answers, and the gathering-site fault **supersedes** rather than joining the others
    /// — teaching a player two faults they cannot act on is worse than teaching them the one they can.
    #[test]
    fn the_site_requirement_names_which_way_the_land_refuses() {
        // A rule that asks a site AND water (the Worked Land relaxation's water term, minus its floor):
        // the farm's own rule no longer asks water, so the refusal vocabulary is exercised on this.
        let site = RungSiteRequirement {
            requires_gathering_site: true,
            min_forage_capacity: 0.0,
            requires_fresh_water: true,
            min_deposit_capacity: 0.0,
            min_belief: NO_BELIEF,
        };
        let farm_own = LadderConfig::builtin()
            .rung(shipped::plant_farm())
            .site_requirement
            .expect("rung 3 has a site requirement");
        assert_eq!(
            farm_own.refusal(true, 0.0, false, NO_DEPOSIT_FLOOR, NO_BELIEF),
            None,
            "a dry gathering site takes the Farm: water is asked only of new ground"
        );

        assert_eq!(
            site.refusal(true, 0.0, true, NO_DEPOSIT_FLOOR, NO_BELIEF),
            None,
            "a watered gathering site takes seed"
        );
        assert_eq!(
            site.refusal(true, 0.0, false, NO_DEPOSIT_FLOOR, NO_BELIEF),
            Some(SiteRefusal::TooDry),
            "a dry gathering site is refused on water alone"
        );
        assert_eq!(
            site.refusal(false, 0.0, true, NO_DEPOSIT_FLOOR, NO_BELIEF),
            Some(SiteRefusal::NotGatheringSite),
            "ground nobody gathers is refused before anything else is asked of it"
        );
        assert_eq!(
            site.refusal(false, 0.0, false, NO_DEPOSIT_FLOOR, NO_BELIEF),
            Some(SiteRefusal::NotGatheringSite),
            "the gathering-site fault SUPERSEDES the others — a tile that is also dry must not be \
             told two things it cannot act on"
        );

        // The fertility floor still works where a rung sets one — it is rung 4's dial, parked at 0
        // on every shipped rung.
        let farm = RungSiteRequirement {
            requires_gathering_site: false,
            min_forage_capacity: 40.0,
            requires_fresh_water: true,
            min_deposit_capacity: NO_DEPOSIT_FLOOR,
            min_belief: NO_BELIEF,
        };
        assert_eq!(
            farm.refusal(false, 39.0, true, NO_DEPOSIT_FLOOR, NO_BELIEF),
            Some(SiteRefusal::TooPoor)
        );
        assert_eq!(
            farm.refusal(false, 39.0, false, NO_DEPOSIT_FLOOR, NO_BELIEF),
            Some(SiteRefusal::TooPoorAndTooDry)
        );
    }

    /// **Rung 4 (Farm) is THIS RECORD with the site rule dropped and the fertility floor put back** —
    /// the arc's config-driven thesis, and the reason every dial is a lever rather than a constant.
    /// Nothing but this record has to change to add it.
    #[test]
    fn a_looser_site_requirement_is_a_pure_config_edit() {
        let farm = RungSiteRequirement {
            requires_gathering_site: false,
            min_forage_capacity: 40.0,
            requires_fresh_water: true,
            min_deposit_capacity: NO_DEPOSIT_FLOOR,
            min_belief: NO_BELIEF,
        };
        // Fertile, watered ground that simply is not a gathering site: refused at rung 3, farmable
        // at rung 4. That difference IS what Farm unlocks.
        assert_eq!(
            LadderConfig::builtin()
                .rung(shipped::plant_farm())
                .site_requirement
                .expect("rung 3 has a site requirement")
                .refusal(false, 195.0, true, NO_DEPOSIT_FLOOR, NO_BELIEF),
            Some(SiteRefusal::NotGatheringSite)
        );
        assert_eq!(
            farm.refusal(false, 195.0, true, NO_DEPOSIT_FLOOR, NO_BELIEF),
            None
        );
    }

    #[test]
    fn rejects_a_negative_fertility_floor() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "farm");
            json["rungs"][idx]["site_requirement"]["min_forage_capacity"] = (-1.0).into();
        });
        assert_rejects(err, "plant:farm");
    }

    /// A `site_requirement` that admits every tile is a placement rule that places no rule — say
    /// `null` instead. This is the bound that stops the rung's scarcity evaporating silently.
    #[test]
    fn rejects_a_site_requirement_that_requires_nothing() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "farm");
            json["rungs"][idx]["site_requirement"]["requires_gathering_site"] = false.into();
            json["rungs"][idx]["site_requirement"]["min_forage_capacity"] = (0.0).into();
            json["rungs"][idx]["site_requirement"]["requires_fresh_water"] = false.into();
        });
        assert_rejects(err, "plant:farm");
    }

    /// **A LADDER MISSING THE TRAIT A PAYOFF TABLE IS KEYED BY IS REFUSED** - the herd ladder's
    /// pen block is read for an `enclosed` rung, so a herd ladder with none cannot load.
    #[test]
    fn rejects_a_ladder_missing_a_trait_the_engine_pays_by() {
        let err = reject(|json| {
            let idx = rung_index(json, "animal", "pen");
            json["rungs"].as_array_mut().expect("array").remove(idx);
        });
        assert_rejects(err, "rungs[animal]");
    }

    /// **Half-way up a rung** — where the delta form and a flat fraction of the rung's own value
    /// visibly differ, which is why every interpolation assertion below is taken here.
    const HALF_WAY_UP: f32 = 0.5;

    /// **A rung all but finished** — a hundredth short, so an `on_completion` rung's refusal to pay
    /// anything cannot be mistaken for float slack.
    const ALL_BUT_FINISHED: f32 = 0.99;

    /// **What a tended patch pays, as the config would state it** — an ABSOLUTE, never a delta.
    const TENDED_PAYS: f32 = 2.0;

    /// **What a Field pays** — likewise absolute, so the step between them is `FIELD_PAYS −
    /// TENDED_PAYS` and the fixture states neither difference itself.
    const FIELD_PAYS: f32 = 4.0;

    /// The work a rung costs to raise on the shipped ladder, read off the record rather than
    /// transcribed — a retune must move these fixtures with it, not silently invalidate them.
    fn raise_cost(ladder: &LadderConfig, key: RungId) -> f32 {
        ladder
            .rung(key)
            .build_cost(RUNG_COST_UNSCALED)
            .expect("every rung above wild is an investment")
    }

    /// **THE WALK, AT EVERY POINT ITS ANSWER CHANGES SHAPE.** A position of zero holds the wild rung
    /// (there is nothing to build on it), a position exactly at a rung's cost has **held** it rather
    /// than being 100% into it — which is what makes *"a rung is offered only when the one below is
    /// at 100%"* a statement about `held` — and a position at the top of the branch raises nothing.
    #[test]
    fn a_position_resolves_to_one_place_on_the_plant_branch() {
        let ladder = LadderConfig::builtin();
        let tended = raise_cost(&ladder, shipped::plant_tended());
        let field = raise_cost(&ladder, shipped::plant_farm());

        let unstarted = RungStanding::at(&ladder, shipped::plant(), RUNG_UNSTARTED, |key| {
            key.build_cost(RUNG_COST_UNSCALED)
        });
        assert_eq!(unstarted.held, shipped::plant_wild());
        assert_eq!(unstarted.raising, Some(shipped::plant_tended()));
        assert!((unstarted.credit - NO_RUNG_CREDIT).abs() < 1e-6);

        let mid_tended = RungStanding::at(&ladder, shipped::plant(), tended * HALF_WAY_UP, |key| {
            key.build_cost(RUNG_COST_UNSCALED)
        });
        assert_eq!(mid_tended.held, shipped::plant_wild());
        assert_eq!(mid_tended.raising, Some(shipped::plant_tended()));
        assert!((mid_tended.credit - HALF_WAY_UP).abs() < 1e-6);

        let tended_done = RungStanding::at(&ladder, shipped::plant(), tended, |key| {
            key.build_cost(RUNG_COST_UNSCALED)
        });
        assert_eq!(tended_done.held, shipped::plant_tended());
        assert_eq!(tended_done.raising, Some(shipped::plant_farm()));
        assert!((tended_done.credit - NO_RUNG_CREDIT).abs() < 1e-6);

        let mid_field = RungStanding::at(
            &ladder,
            shipped::plant(),
            tended + field * HALF_WAY_UP,
            |rung| rung.build_cost(RUNG_COST_UNSCALED),
        );
        assert_eq!(mid_field.held, shipped::plant_tended());
        assert_eq!(mid_field.raising, Some(shipped::plant_farm()));
        assert!((mid_field.credit - HALF_WAY_UP).abs() < 1e-6);

        let topped_out = RungStanding::at(&ladder, shipped::plant(), tended + field, |key| {
            key.build_cost(RUNG_COST_UNSCALED)
        });
        assert_eq!(topped_out.held, shipped::plant_farm());
        assert_eq!(topped_out.raising, None);
    }

    /// **THE DELTA FORM: a Field half-raised pays a whole Tended patch plus half the Field's extra.**
    /// The fixture states only the two **absolutes** the config would declare — the `3.0` is the
    /// derivation, and a flat fraction of the Field's own value would answer `2.0`.
    #[test]
    fn a_half_raised_rung_pays_the_rung_below_in_full_plus_its_share_of_the_step() {
        let ladder = LadderConfig::builtin();
        let tended = raise_cost(&ladder, shipped::plant_tended());
        let field = raise_cost(&ladder, shipped::plant_farm());
        let value_at = |mark: RungMark| {
            if mark.id == shipped::plant_farm() {
                FIELD_PAYS
            } else {
                TENDED_PAYS
            }
        };

        let standing = RungStanding::at(
            &ladder,
            shipped::plant(),
            tended + field * HALF_WAY_UP,
            |rung| rung.build_cost(RUNG_COST_UNSCALED),
        );
        let paid = interpolate(&standing, value_at);
        assert!(
            (paid - (TENDED_PAYS + HALF_WAY_UP * (FIELD_PAYS - TENDED_PAYS))).abs() < 1e-6,
            "a Field at 50% pays {paid}, not the tended patch plus half the step"
        );

        let held_outright = RungStanding::at(&ladder, shipped::plant(), tended + field, |key| {
            key.build_cost(RUNG_COST_UNSCALED)
        });
        assert!(
            (interpolate(&held_outright, value_at) - FIELD_PAYS).abs() < 1e-6,
            "a finished Field pays its own absolute"
        );
    }

    /// **AN `on_completion` RUNG IS WORTH THE RUNG BELOW UNTIL IT IS WHOLE** — and the standing says
    /// so with [`NO_RUNG_CREDIT`], so no call site has to test `partial_credit` to get this right.
    /// Asserted at 99% *and* at 100%: a rung that never paid its own value would satisfy the first
    /// half alone.
    #[test]
    fn an_on_completion_rung_credits_nothing_until_its_meter_is_full() {
        let ladder = LadderConfig::builtin();
        assert_eq!(
            ladder.rung(shipped::animal_pen()).partial_credit_mode(),
            RungPartialCredit::OnCompletion,
            "the shipped pen rung is the all-or-nothing one this test is about"
        );
        let pastoral = raise_cost(&ladder, shipped::animal_pastoral());
        let pen = raise_cost(&ladder, shipped::animal_pen());
        let value_at = |mark: RungMark| {
            if mark.id == shipped::animal_pen() {
                FIELD_PAYS
            } else {
                TENDED_PAYS
            }
        };

        let nearly = RungStanding::at(
            &ladder,
            shipped::animal(),
            pastoral + pen * ALL_BUT_FINISHED,
            |rung| rung.build_cost(RUNG_COST_UNSCALED),
        );
        assert_eq!(nearly.raising, Some(shipped::animal_pen()));
        assert!((nearly.credit - NO_RUNG_CREDIT).abs() < 1e-6);
        assert!(
            (interpolate(&nearly, value_at) - TENDED_PAYS).abs() < 1e-6,
            "a pen at 99% is worth exactly the pastoral rung under it"
        );

        let fenced = RungStanding::at(&ladder, shipped::animal(), pastoral + pen, |key| {
            key.build_cost(RUNG_COST_UNSCALED)
        });
        assert_eq!(fenced.held, shipped::animal_pen());
        assert_eq!(fenced.raising, None);
        assert!(
            (interpolate(&fenced, value_at) - FIELD_PAYS).abs() < 1e-6,
            "a finished pen is worth the pen"
        );

        // The liveness half: a `continuous` rung at the same fraction really does credit it, so the
        // assertions above are about the flag rather than about the walk answering zero everywhere.
        let mid_tame =
            RungStanding::at(&ladder, shipped::animal(), pastoral * HALF_WAY_UP, |key| {
                key.build_cost(RUNG_COST_UNSCALED)
            });
        assert!((mid_tame.credit - HALF_WAY_UP).abs() < 1e-6);
    }

    /// **A DECREASING UPKEEP LADDER IS A NEGATIVE DELTA** — a half-raised Field would be cheaper to
    /// hold than the tended ground under it. Rejected at load rather than clamped at runtime, since
    /// some interpolated quantities are legitimately better when lower.
    #[test]
    fn rejects_an_upkeep_that_costs_less_than_the_rung_below() {
        let err = reject(|json| {
            let tended = rung_index(json, "plant", "tended");
            let cheaper = json["rungs"][tended]["upkeep"]["work_per_turn"]
                .as_f64()
                .expect("the tended rung declares a demand")
                / 2.0;
            let field = rung_index(json, "plant", "farm");
            json["rungs"][field]["upkeep"]["work_per_turn"] = cheaper.into();
        });
        assert_rejects(err, "plant:farm");
    }

    /// A rung with nothing to build has no part-filled meter, so it has no shape to declare — and
    /// the rejection is on the key's PRESENCE, `continuous` included.
    #[test]
    fn rejects_partial_credit_on_a_rung_with_nothing_to_build() {
        let err = reject(|json| {
            let idx = rung_index(json, "plant", "wild");
            json["rungs"][idx]["partial_credit"] = "continuous".into();
        });
        assert_rejects(err, "plant:wild");
    }
}
