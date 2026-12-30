//! **What to make next, ranked by who is going without** (`docs/plan_crafting_and_materials.md` §7,
//! "Suggestions").
//!
//! A pure function over a band's own state — the tool lines its consumers settled this turn, its
//! bench queue, and the two configs — so the crafting panel, the AI's Craft specialist and auto-craft
//! read **one** list rather than each deriving their own.
//!
//! # The score is workers going without
//!
//! A missing hoe costs a gardener work; a missing spear costs a hunter attack and carry, which is
//! food. No single unit of *output* can rank those against each other, but a worker without the
//! tool their job needs means the same thing for both — so that is the score. Ties break by item id,
//! so the order is stable.
//!
//! # The sources are the consumers that draw on the band's stock each turn
//!
//! - **the standing pools** — [`LaborAllocation::last_pool_toe`] (`poolToe` on the wire);
//! - **the site crews** — [`LaborAllocation::last_keeping_issued`], each line carrying its claim
//!   beside what the settlement issued (`upkeepToe` on the wire);
//! - **the take rows** — each row's kit lines (`kitToe` on the wire), handed in by the capture that
//!   settles them;
//! - **the declared builds** — [`LaborAllocation::last_build_toe`]: what each build's builders asked
//!   of the band's tools this turn beside what the settlement gave them (`buildToe` on the wire). A
//!   bare-handed builder is a tool the build is short of. A line is a [`SupplySource::Build`]
//!   carrying the build's source.
//!
//! # The order
//!
//! 1. every **non-build** shortage (a pool, a site crew, a take row), by workers going without;
//! 2. then the **builds** — an item short only for builds, by builders going without, ties by item
//!    id.
//!
//! An item short in both places is **one** suggestion: its count is the total and it ranks with the
//! non-build shortages.
//!
//! **A detached party is not a source**: it carries the kit it left with and is never resupplied, so
//! nothing crafted now reaches it. Its cohort works no rows, and the capture publishes it no list.
//!
//! **A spent unit counts; a worn one does not.** Every line reads `required − filled`, and `filled`
//! is what the settlement issued from **stock** — a unit that expired is gone from stock and so was
//! not issued, while a worn unit performs at full strength until it expires and is issued like any
//! other. Nothing here reads condition.
//!
//! # The count is the WHOLE shortfall, less what is already queued
//!
//! Never capped by what the band can afford to make now — the shortfall is what later becomes *"go
//! and fetch wood"*, and capping it to today's stock would hide exactly that gap. What is already on
//! the bench's queue for the item is netted out, and a suggestion netted to zero is dropped, so a
//! click does not keep re-offering the same spears. Whether the item can be made at all is the craft
//! offer's question, not this one's: an item no recipe makes is still suggested.

use std::collections::BTreeMap;

use crate::components::BandId;
use crate::logistics_config::{Purpose, PurposeTiers};

use sim_schema::CraftOfferState;

use crate::{
    components::{BandBench, BandEquipment, BuildSource, LaborAllocation, LaborTarget},
    equipment_config::{
        EffectTier, EquipmentConfig, EquipmentEffect, EquipmentStat, ItemDefinition, KitJob,
    },
    intensification::NO_BUILD_GEAR,
    materials_config::MaterialsConfig,
    recipes_config::{RecipeDef, RecipesConfig},
    systems::{bench_tiers, rate_per_turn},
};

/// **WHO WENT WITHOUT** — the consumer a [`ToolShortfallLine`] belongs to, keyed so a reader can join
/// it to the row it renders.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SupplySource {
    /// A standing pool — Roadwork — by its job.
    Pool(KitJob),
    /// A site crew keeping its source.
    Site(BuildSource),
    /// A take row. `job` is [`LaborTarget::kind`]; `source` is the source it works, `None` for a
    /// band-wide role (scout, warrior).
    Take {
        job: &'static str,
        source: Option<BuildSource>,
        /// The id of the kit the row CHOSE (its own pick, else its job's default) - what attributes
        /// the row's lines to one kit when several share a job and an item (`sled`).
        kit: String,
    },
    /// **A declared build**, by its source: its builders' tool claim this turn.
    Build { source: BuildSource },
    /// **The bench's own lined-up work on a material** - the reason a bench tool is suggested: making
    /// it pays for itself in bench time on the work queued or suggested against `craft`.
    Bench { craft: String },
    /// **A neighbour chief's request** that this band's bench make `item` for him (#1079, part F): the asking band's
    /// durable id, and the purpose the request ranks at.
    Asked { band: BandId, purpose: Purpose },
    /// **The band's militia** (#1077): one weapon per militiaman. Not a labor row, so it has no take
    /// row of its own; its line is struck from [`crate::battle::MilitiaNeed`].
    Militia,
}

impl SupplySource {
    /// The take-row key for a labor row.
    pub fn take_row(target: &LaborTarget, kit: &str) -> Self {
        SupplySource::Take {
            job: target.kind(),
            source: BuildSource::of(target),
            kit: kit.to_string(),
        }
    }

    /// **Whether this line is a declared build's claim** rather than a pool's, a site crew's or a
    /// take row's.
    pub(crate) fn is_build(&self) -> bool {
        matches!(self, SupplySource::Build { .. })
    }

    /// **WHY this consumer wants the item**: a declared build's line is a [`Purpose::Build`], the
    /// warrior take row's the army's, every other consumer's work gear.
    pub(crate) fn purpose(&self) -> Purpose {
        match self {
            SupplySource::Build { .. } => Purpose::Build,
            SupplySource::Take { job, .. } if *job == WARRIOR_JOB => Purpose::ArmyGear,
            SupplySource::Asked { purpose, .. } => *purpose,
            SupplySource::Militia => Purpose::MilitiaGear,
            _ => Purpose::WorkGear,
        }
    }

    /// **Whether a missing unit here costs build or keeping WORK.** The pools build and keep; a site
    /// crew keeps. A take row's kit buys attack, carry or reach — food, not work.
    fn adds_work(&self) -> bool {
        match self {
            SupplySource::Pool(_) | SupplySource::Site(_) | SupplySource::Build { .. } => true,
            SupplySource::Take { .. }
            | SupplySource::Bench { .. }
            | SupplySource::Asked { .. }
            | SupplySource::Militia => false,
        }
    }

    /// **Whether this line is a neighbour's request** rather than this band's own going without.
    pub fn is_asked(&self) -> bool {
        matches!(self, SupplySource::Asked { .. })
    }

    /// **Whether this line is the band's militia's** (#1077): the weapons they draw.
    pub fn is_militia(&self) -> bool {
        matches!(self, SupplySource::Militia)
    }
}

/// **ONE CONSUMER'S CLAIM ON ONE ITEM, AS THE TURN SETTLED IT** — the scorer's input.
#[derive(Debug, Clone, PartialEq)]
pub struct ToolShortfallLine {
    pub source: SupplySource,
    /// The `equipment.json` item id.
    pub item: String,
    /// Units the consumer's hands required.
    pub required: f32,
    /// Units the settlement handed it. Whole units, so it may exceed [`Self::required`]; a shortfall
    /// is `(required − filled).max(0)`, never a bare subtraction.
    pub filled: f32,
    /// **Whether the consumer is a levy row** - a labor row (or a declared build whose builders are
    /// one) carrying `for_tribe`. A tribe's work has no bench of its own: the member band's bench
    /// marks the units it makes for it. Never part of [`SupplySource`], which is a key. Always `false`
    /// on a pool, a site crew and the bench's own line.
    pub for_tribe: bool,
}

/// The take row key of the warriors' row ([`LaborTarget::kind`]).
const WARRIOR_JOB: &str = "warrior";

/// **ONE CONSUMER GOING WITHOUT A SUGGESTED ITEM** — a row of [`CraftSuggestion::sources`].
#[derive(Debug, Clone, PartialEq)]
pub struct SuggestionSourceLine {
    pub source: SupplySource,
    /// `(required − filled)`, in units of the item.
    pub missing_units: f32,
    /// `missing_units × workers_per_unit` — the people who went without.
    pub workers_without: f32,
    /// `workers_without × build_work` where the consumer builds or keeps
    /// ([`SupplySource::adds_work`]), else [`NO_WORK_RECOVERED`].
    pub work_per_turn: f32,
    /// [`ToolShortfallLine::for_tribe`] of the line this came from.
    pub for_tribe: bool,
}

/// **ONE SUGGESTION** — an item, how many to make, and who is going without it.
#[derive(Debug, Clone, PartialEq)]
pub struct CraftSuggestion {
    /// The `equipment.json` item id.
    pub item: String,
    /// Units to make: the whole shortfall, less what the queue already owes. Always `>= 1`.
    pub count: u32,
    /// The score — [`SuggestionSourceLine::workers_without`] summed over [`Self::sources`].
    pub workers_without: f32,
    /// [`SuggestionSourceLine::work_per_turn`] summed over [`Self::sources`].
    pub work_per_turn: f32,
    /// Every consumer short of the item, in the order the lines arrived. **Empty for an item that is
    /// only coming up** (see [`Self::upcoming_count`]).
    pub sources: Vec<SuggestionSourceLine>,
    /// **The share of [`Self::count`] that is a forecast** (#778): units that will wear out before
    /// the bench could replace them, netted against the queue after the current shortfall is.
    /// `count - upcoming_count` is what is short today.
    pub upcoming_count: u32,
    /// Turns until the first forecast shortage starts (fractional): when the loss that leaves a
    /// consumer without lands, not when the unit in hand runs out. `0` with no forecast.
    pub expires_in_turns: f32,
    /// The bench's lead time for one more unit, in whole turns (`>= 1`). `0` with no forecast.
    pub lead_turns: u32,
    /// **What the suggestion is called** - an item's own name, a material's title. Resolved by the
    /// capture; empty off it.
    pub display_name: String,
    /// **Why it is suggested, when the reason is not a kit going without** - a build-material
    /// suggestion states the job it feeds (`for Corral Wild Boar`). Empty for a kit suggestion, whose
    /// reason is its sources' `workers_without`.
    pub reason: String,
    /// **Bench turns a bench tool saves on the work lined up for the material it bounds**
    /// ([`bench_tool_suggestions`]), crew-free: `W x (1/r_bare - 1/r_tool)`. `0` on every other
    /// suggestion.
    pub bench_turns_saved: f32,
    /// **What the same tool costs to make, in the same crew-free bench turns**: its recipe's work over
    /// the rate the bench would work it at. `0` on every other suggestion.
    pub bench_build_turns: f32,
    /// **The units of [`Self::count`] owed to levy rows** (see [`TribeDemand`]): the band's own
    /// demand is met first by the queue, the tribe's second.
    pub for_tribe_count: u32,
}

/// **A LINE THAT IS NOT SHORT** — the boundary at and below which a consumer went without nothing.
const NOTHING_MISSING: f32 = 0.0;

/// **WHAT A CONSUMER THAT ADDS NO WORK RECOVERS** — a take row's kit, or an item declaring no
/// `build_work`.
pub const NO_WORK_RECOVERED: f32 = 0.0;

/// **THE `workers_per_unit` OF AN ITEM THE TABLE DOES NOT CARRY** — the item definition's own
/// default (one person holds one unit), for a line naming an id a config edit has since dropped.
const ONE_WORKER_PER_UNIT: u32 = 1;

/// **HOW FAR ABOVE A WHOLE NUMBER A SUMMED SHORTFALL MAY SIT AND STILL BE THAT NUMBER** — the summed
/// `f32` lines carry rounding, and `ceil(1.000001)` would ask for a second tool nobody is short of.
/// A thousandth of a unit is far below any requirement a hand can generate.
const WHOLE_UNIT_TOLERANCE: f32 = 1e-3;

/// **THE BENCH-TURN FIELDS OF A SUGGESTION THAT IS NOT A BENCH TOOL.**
const NO_BENCH_TURNS: f32 = 0.0;

/// **HOW FAR TURNS SAVED MUST EXCEED THE TOOL'S COST** to suggest it - `f32` noise must not flip a
/// tie, so equal turns saved and spent suggest nothing.
const BENCH_TURNS_TOLERANCE: f32 = 1e-3;

/// **NOTHING LEFT TO SUGGEST** — a netted count at or below this drops the suggestion.
const NOTHING_TO_MAKE: f32 = 0.0;

/// **THE LINES A BAND'S OWN CONSUMERS SETTLED THIS TURN** — the pools and the site crews off the
/// band's allocation, and the take rows' kit lines the caller hands in as
/// `(row index, item, required, filled)` (the capture settles those; the allocation does not carry
/// them).
///
/// **Call it only for a resident band.** A detached party is not a source — see the module docs.
pub fn band_tool_shortfall_lines<'a>(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    take_rows: impl IntoIterator<Item = (usize, &'a str, f32, f32)>,
    equipment: &EquipmentConfig,
    militia: &crate::battle::MilitiaNeed,
) -> Vec<ToolShortfallLine> {
    let pools = allocation
        .last_pool_toe
        .iter()
        .map(|line| ToolShortfallLine {
            source: SupplySource::Pool(line.pool),
            item: line.item.clone(),
            required: line.required,
            filled: line.filled,
            for_tribe: false,
        });
    let sites = allocation
        .last_keeping_issued
        .iter()
        .map(|issue| ToolShortfallLine {
            source: SupplySource::Site(issue.source.clone()),
            item: issue.item.clone(),
            required: issue.required,
            filled: issue.units,
            for_tribe: false,
        });
    let takes = take_rows
        .into_iter()
        .filter_map(|(row, item, required, filled)| {
            let assignment = allocation.assignments.get(row)?;
            Some(ToolShortfallLine {
                source: SupplySource::take_row(
                    &assignment.target,
                    assignment.kit_choice(equipment).id(),
                ),
                item: item.to_string(),
                required,
                filled,
                for_tribe: assignment.for_tribe.is_some(),
            })
        });
    let mut lines: Vec<ToolShortfallLine> = pools.chain(sites).chain(takes).collect();
    lines.extend(build_lines(allocation, levied));
    lines.extend(militia_line(equipment, militia));
    lines
}

/// **THE MILITIA'S LINE** (#1077): `army_weapon`, `required` the militiamen no weapon arms plus the
/// clubs the militia already draw, `filled` those clubs. `None` where nothing is short, and where no
/// army weapon is named. What the militia draw of any other item is a unit the muster holds from the
/// shelf, kept by [`crate::battle::MilitiaNeed::floor`] rather than asked for.
fn militia_line(
    equipment: &EquipmentConfig,
    militia: &crate::battle::MilitiaNeed,
) -> Option<ToolShortfallLine> {
    let item = equipment.army_weapon.as_deref()?;
    if militia.short == 0 {
        return None;
    }
    let drawn = militia.draw.get(item).copied().unwrap_or(0) as f32;
    Some(ToolShortfallLine {
        source: SupplySource::Militia,
        item: item.to_string(),
        required: militia.short as f32 + drawn,
        filled: drawn,
        for_tribe: false,
    })
}

/// **THE KEEPING JOBS A SITE CREW KEEPS ITS SOURCE UNDER** — a site's tools are the keeping kits'
/// (`tillage` for a patch, `hurdling` for a herd, the road kits for a road, the deposit branches'
/// for a working), so a [`SupplySource::Site`] line is attributed to a kit through its source's
/// keeping job rather than through a labor row (a keeping job has no row of its own).
fn site_keeping_jobs(source: &BuildSource) -> &'static [KitJob] {
    match source {
        BuildSource::Patch(_) => &[KitJob::Agriculture],
        BuildSource::Herd(_) => &[KitJob::Husbandry],
        BuildSource::Road(_) | BuildSource::Tile { .. } | BuildSource::Band { .. } => {
            &[KitJob::Roadwork]
        }
        BuildSource::Deposit { .. } => &[KitJob::Quarrywork, KitJob::Extraction],
    }
}

impl SupplySource {
    /// **WHETHER THIS CONSUMER IS ONE OF A KIT'S JOBS** — the attribution [`band_kit_needs`] counts a
    /// unit by. A declared build is a forecast of a later job's claim, never a consumer holding a unit
    /// today, so it serves no job.
    fn serves_any(&self, jobs: &[KitJob]) -> bool {
        match self {
            SupplySource::Pool(job) => jobs.contains(job),
            SupplySource::Take { job, .. } => jobs.iter().any(|kit_job| kit_job.as_str() == *job),
            SupplySource::Site(source) => site_keeping_jobs(source)
                .iter()
                .any(|job| jobs.contains(job)),
            SupplySource::Build { .. }
            | SupplySource::Bench { .. }
            | SupplySource::Asked { .. }
            | SupplySource::Militia => false,
        }
    }
}

impl SupplySource {
    /// **WHETHER THIS CLAIM IS ON A KIT** - the attribution [`KitNeedItem::claimed`] and
    /// [`KitNeedItem::short`] count by. A take row is on the kit it CHOSE; a pool and a site crew are
    /// on a kit through their job (a site through its keeping job); a declared build is on the kit of
    /// the builders' job that carries its item. The caller has already matched the line's item to the
    /// kit's `uses`.
    fn is_on_kit(&self, kit: &crate::equipment_config::KitDefinition) -> bool {
        match self {
            SupplySource::Take { kit: chosen, .. } => *chosen == kit.id,
            SupplySource::Build { .. } => kit.jobs.contains(&KitJob::Builders),
            other => other.serves_any(&kit.jobs),
        }
    }
}

/// **ONE ITEM OF A KIT, AS THE BAND STANDS ON IT** — a row of [`KitNeed::items`].
#[derive(Debug, Clone, PartialEq)]
pub struct KitNeedItem {
    /// The `equipment.json` item id.
    pub item: String,
    /// How many people one unit equips (the item definition's own).
    pub workers_per_unit: u32,
    /// Units that serve THIS kit's jobs: the units the settlement issued to those jobs' consumers,
    /// plus the spare units nobody holds. A unit another job holds never counts.
    pub have: u32,
    /// Units the bench's queue already owes (and the finished ones parked for delivery).
    pub queued: u32,
    /// Whole units of this item parked on the bench's finished list (made this turn, stocked at
    /// the top of the next). A pure readout: `queued` already includes them.
    pub finished: u32,
    /// Units the claims ON THIS KIT asked for: `Σ required` over the shortfall lines
    /// [`SupplySource::is_on_kit`] attributes to it (a kit nobody's row chose claims `0`).
    pub claimed: f32,
    /// Whole units still missing on those lines BEFORE the bench's queue nets them - the figure
    /// Make Next starts from ([`whole_shortfall`] over the same lines), so the ledger and the
    /// suggestion cannot disagree. The reader nets `queued`.
    pub short: u32,
}

/// **ONE KIT'S STANDING WITH THE BAND** — the facts the client's *Make a whole kit* picker is
/// computed from. See [`band_kit_needs`].
#[derive(Debug, Clone, PartialEq)]
pub struct KitNeed {
    pub kit_id: String,
    pub display_name: String,
    pub jobs: Vec<KitJob>,
    /// People currently on the kit's jobs ([`LaborAllocation::workers_on_job`] summed over them).
    pub people: u32,
    pub items: Vec<KitNeedItem>,
}

/// **A SUMMED `f32` LINE READ AS WHOLE UNITS** — the settlement issues whole units, so a sum is a
/// whole number up to rounding; [`WHOLE_UNIT_TOLERANCE`] keeps `1.9999` from reading as one.
pub fn whole_units(units: f32) -> u32 {
    (units.max(NOTHING_MISSING) + WHOLE_UNIT_TOLERANCE).floor() as u32
}

/// **A SUMMED MISSING-UNIT FIGURE AS THE WHOLE UNITS TO MAKE** - `ceil(missing - tolerance)`, floored
/// at zero. The ONE formula under both Make Next's count (before the queue nets it) and the kit
/// ledger's `short`.
fn whole_shortfall(missing: f32) -> f32 {
    (missing - WHOLE_UNIT_TOLERANCE).ceil().max(NOTHING_TO_MAKE)
}

/// **EVERY ORDERABLE KIT'S STANDING, from the lines the turn settled** — one [`KitNeed`] per roster
/// kit that carries something (the shipped `none` carries nothing and is not orderable), in config
/// order.
///
/// - `people` is the head count on the kit's jobs.
/// - `have` per item is the units issued to **this kit's jobs' consumers** (`Σ filled` over the
///   lines [`SupplySource::serves_any`] attributes to them) **plus the spare units** — owned live
///   units less everything the settlement issued to anyone, floored at zero. **A unit held by
///   another job never counts**: a sled in a woodcutter's hands does not equip a hunter, so counting
///   it would tell the picker nobody needs a sled while the hunters walk without one. A queued
///   build's line is a forecast, so it never counts as a unit held (though it is still part of what
///   is spoken for when the spare is struck).
/// - `queued` is the one [`queued_units`] the suggestions net by.
pub fn band_kit_needs(
    allocation: &LaborAllocation,
    lines: &[ToolShortfallLine],
    hunt_turn: Option<&[ToolShortfallLine]>,
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    equipment: &EquipmentConfig,
    wear: &BandEquipment,
) -> Vec<KitNeed> {
    equipment
        .kits()
        .iter()
        .filter(|kit| !kit.uses.is_empty())
        .map(|kit| {
            let items = kit
                .uses
                .iter()
                .map(|item| {
                    let to_these_jobs: f32 = lines
                        .iter()
                        .filter(|line| line.item == *item && line.source.serves_any(&kit.jobs))
                        .map(|line| line.filled)
                        .sum();
                    let to_anyone: f32 = lines
                        .iter()
                        .filter(|line| line.item == *item)
                        .map(|line| line.filled)
                        .sum();
                    let spare = wear
                        .live_units(item, equipment)
                        .saturating_sub(whole_units(to_anyone));
                    // **Claimed and short, off the passes Make Next reads**: per pass the lines on
                    // this kit for this item; the pass with the larger shortfall wins, ties to the
                    // earlier (`suggestions_over`'s rule).
                    let (claimed, missing) = std::iter::once(lines)
                        .chain(hunt_turn)
                        .map(|pass| {
                            let on_kit = || {
                                pass.iter()
                                    .filter(|line| line.item == *item && line.source.is_on_kit(kit))
                            };
                            let claimed: f32 = on_kit().map(|line| line.required).sum();
                            let missing: f32 = on_kit()
                                .map(|line| (line.required - line.filled).max(NOTHING_MISSING))
                                .sum();
                            (claimed, missing)
                        })
                        .fold(None::<(f32, f32)>, |best, next| match best {
                            Some(held) if held.1 >= next.1 => Some(held),
                            _ => Some(next),
                        })
                        .unwrap_or((NOTHING_MISSING, NOTHING_MISSING));
                    KitNeedItem {
                        claimed,
                        short: whole_shortfall(missing) as u32,
                        item: item.clone(),
                        workers_per_unit: equipment
                            .item(item)
                            .map_or(ONE_WORKER_PER_UNIT, |def| def.workers_per_unit),
                        have: whole_units(to_these_jobs).saturating_add(spare),
                        queued: whole_units(queued_units(bench, recipes, item)),
                        finished: whole_units(parked_units(bench, item)),
                    }
                })
                .collect();
            KitNeed {
                kit_id: kit.id.clone(),
                display_name: kit.display_name.clone(),
                jobs: kit.jobs.clone(),
                people: kit
                    .jobs
                    .iter()
                    .map(|job| allocation.workers_on_job(*job))
                    .sum(),
                items,
            }
        })
        .collect()
}

/// **A ROW THAT CLAIMS NONE OF AN ITEM WRITES NO KIT LINE FOR IT** — `required` is never `0` on the
/// wire, so a reader may divide by it.
const NOTHING_CLAIMED: f32 = 0.0;

/// **ONE TAKE ROW'S CLAIM ON ONE KIT ITEM** — units `required` against the units the settlement
/// handed the row (`filled`). The wire's `kitToe` line, before it is worded.
#[derive(Debug, Clone, PartialEq)]
pub struct KitToeLine {
    pub item_id: String,
    pub required: f32,
    pub filled: f32,
}

/// **ONE TAKE ROW'S GEAR, SETTLED** — the kit it carries, how far the band's units cover it, and its
/// per-item claim lines (a standing pool writes none: its tools are settled with the keeping).
#[derive(Debug, Clone)]
pub struct TakeRowGear {
    pub kit: crate::equipment_config::KitChoice,
    pub coverage: crate::equipment_config::KitCoverage,
    pub toe: Vec<KitToeLine>,
}

/// **EVERY ROW'S GEAR, struck once for the snapshot and for auto-craft alike** — index-aligned with
/// `allocation.assignments`. The kit is spread over the take hands (a keeper carries the keeping
/// tools, never the take kit, `docs/plan_site_crews.md` §2.3) and cut from the band's share of the
/// ledger ([`LaborAllocation::item_budget`]), settled on `claims`.
pub fn take_row_gear(
    config: &EquipmentConfig,
    allocation: &LaborAllocation,
    claims: &crate::take_claims::RowClaims,
    kit: &crate::components::BandEquipment,
) -> Vec<TakeRowGear> {
    let budget = allocation.item_budget(config, &claims.claims);
    allocation
        .assignments
        .iter()
        .enumerate()
        .map(|(i, assignment)| {
            let workers = crate::take_claims::take_hands(
                allocation.hands_present_on(assignment) as f32,
                claims.keep_hands[i],
            );
            let row_kit = if assignment.target.is_standing_pool() {
                config.no_kit()
            } else {
                assignment.binding_kit(config)
            };
            let share = budget.share_for_source(&assignment.target, kit, config);
            let coverage = config.coverage_from_units(&row_kit, workers, kit, &share);
            // **WHICH OF THE KIT'S ITEMS ARE SHORT, BY NAME** — per item, the units the row
            // claimed (its take hands that would take something with the kit, never its head
            // count) beside the units the settlement handed it. A row that claims nothing writes
            // no line.
            // **`required` is the ask, `filled` what the passes granted** (#871).
            let claim = claims.asks.get(i).copied().unwrap_or(claims.claims[i]);
            let granted_claim = claims.claims[i];
            let toe = row_kit
                .uses()
                .filter_map(|item| {
                    let per_unit = config
                        .item(item)
                        .map_or(ONE_WORKER_PER_UNIT, |def| def.workers_per_unit)
                        as f32;
                    let required = claim / per_unit;
                    // **THE DENIED PART OF THE ASK IS COVERED BY THE SHELF** - the hands the
                    // passes left out of the row's grant ask for units, and a unit still unclaimed
                    // after the whole band's settlement is not a unit the band lacks. So `filled`
                    // is the grant plus the free units, up to the denied part: short reads only
                    // for kit the band really does not hold. (Approximation: two starved rows
                    // can both count the same free unit, so a suggestion may undercount by the
                    // units they share.) The grant itself is untouched.
                    let denied = (required - granted_claim / per_unit).max(NOTHING_CLAIMED);
                    let free = if denied > NOTHING_CLAIMED {
                        budget
                            .unclaimed_units(item, kit, config)
                            .min(denied)
                            .max(NOTHING_CLAIMED)
                    } else {
                        NOTHING_CLAIMED
                    };
                    (required > NOTHING_CLAIMED).then(|| KitToeLine {
                        item_id: item.to_string(),
                        required,
                        filled: share(item) + free,
                    })
                })
                .collect();
            // **The Warrior row carries no kit**, so the claim machinery above asks for nothing on
            // it. What the army is armed with comes off the shelf, and the shelf is stocked by the
            // bench: the row asks for `army_weapon` (one unit per `workers_per_unit` warriors), the
            // line auto-craft and the suggestions read, so the camp keeps getting clubs.
            let toe = if matches!(assignment.target, crate::components::LaborTarget::Warrior) {
                army_weapon_line(config, kit, workers).into_iter().collect()
            } else {
                toe
            };
            TakeRowGear {
                kit: row_kit,
                coverage,
                toe,
            }
        })
        .collect()
}

/// **THE ARMY'S ASK OF THE SHELF** - `army_weapon` units for every `workers_per_unit` warriors,
/// against the live units the band holds. `None` where no weapon is named or nobody is a warrior.
fn army_weapon_line(
    config: &EquipmentConfig,
    kit: &crate::components::BandEquipment,
    warriors: f32,
) -> Option<KitToeLine> {
    let item = config.army_weapon.as_deref()?;
    let per_unit = config
        .item(item)
        .map_or(ONE_WORKER_PER_UNIT, |def| def.workers_per_unit) as f32;
    let required = warriors / per_unit;
    (required > NOTHING_CLAIMED).then(|| KitToeLine {
        item_id: item.to_string(),
        required,
        filled: kit.live_units(item, config) as f32,
    })
}

/// **THE DECLARED BUILDS' LINES** — each build's tool claim as the turn settled it
/// ([`LaborAllocation::last_build_toe`]): what all its builders would need of an item beside what the
/// settlement gave the builders staffing armed. Nothing here re-derives the settlement.
fn build_lines(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
) -> Vec<ToolShortfallLine> {
    allocation
        .last_build_toe
        .iter()
        .map(|line| ToolShortfallLine {
            source: SupplySource::Build {
                source: line.source.clone(),
            },
            item: line.item.clone(),
            required: line.required,
            filled: line.filled,
            for_tribe: crate::tribe_levy::build_is_levied(levied, allocation, &line.source),
        })
        .collect()
}

/// **A BAND'S RANKED SUGGESTIONS, from its settled gear** — the one function the snapshot's
/// `craftSuggestions` and auto-craft both call, so the list the panel shows and the list auto-craft
/// works down cannot differ. `take_rows` are `(row, item, required, filled)` off [`TakeRowGear::toe`].
///
/// `hunt_turn` is the second reading of the band's take rows, on the turn a hunting-by-need crew goes
/// out (`snapshot::population::hunt_turn_lines`): a need row stands at zero hands, so only the
/// mustered pass sees the kit its crew would claim. Each item's shortfall is the larger of the two
/// readings ([`craft_suggestions_over`]), so a kit a hunt crew is short of is suggested - and
/// auto-craft, reading this same list, queues it. `None` is a band with no hunt going out.
#[allow(clippy::too_many_arguments)]
pub fn band_suggestions<'a>(
    allocation: &LaborAllocation,
    levied: &crate::tribe_levy::LeviedBuilds,
    take_rows: impl IntoIterator<Item = (usize, &'a str, f32, f32)>,
    hunt_turn: Option<&[ToolShortfallLine]>,
    bench: Option<&BandBench>,
    configs: SuggestionConfigs<'_>,
    wear: &BandEquipment,
    forecast: Option<ForecastInputs<'_>>,
) -> Vec<CraftSuggestion> {
    let SuggestionConfigs {
        recipes,
        equipment,
        tiers,
        spares,
        asked,
        militia,
    } = configs;
    let lines = band_tool_shortfall_lines(allocation, levied, take_rows, equipment, militia);
    let passes: Vec<&[ToolShortfallLine]> =
        std::iter::once(lines.as_slice()).chain(hunt_turn).collect();
    let upcoming = forecast.map_or_else(BTreeMap::new, |inputs| {
        wear_forecast(
            &item_needs(&passes),
            bench,
            recipes,
            equipment,
            wear,
            &inputs,
        )
    });
    suggestions_over(
        &passes, bench, recipes, equipment, &upcoming, tiers, spares, asked,
    )
}

/// **RANK WHAT TO MAKE NEXT** - see the module docs for every rule.
///
/// `bench` is the band's bench, whose queue nets the counts; `None` nets nothing. This is the list
/// of what is short **today**; [`band_suggestions`] adds what is coming up.
pub fn craft_suggestions(
    lines: &[ToolShortfallLine],
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    equipment: &EquipmentConfig,
    tiers: &PurposeTiers,
) -> Vec<CraftSuggestion> {
    craft_suggestions_over(&[lines], bench, recipes, equipment, tiers)
}

/// **RANK WHAT TO MAKE NEXT OVER SEVERAL READINGS OF THE SAME BAND** - the standing turn's lines and
/// the turn the hunt goes out (`hunt_by_need`: a need row stands at zero hands, so only a mustered
/// pass sees the kit its crew would claim). **Each item's shortfall is the larger of the passes, never
/// their sum**: they describe one band on two different days, and the tools made serve both. The
/// sources of the pass that wins are the ones listed. Ties go to the earlier pass.
pub fn craft_suggestions_over(
    passes: &[&[ToolShortfallLine]],
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    equipment: &EquipmentConfig,
    tiers: &PurposeTiers,
) -> Vec<CraftSuggestion> {
    suggestions_over(
        passes,
        bench,
        recipes,
        equipment,
        &BTreeMap::new(),
        tiers,
        &BTreeMap::new(),
        &[],
    )
}

#[allow(clippy::too_many_arguments)]
fn suggestions_over(
    passes: &[&[ToolShortfallLine]],
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    equipment: &EquipmentConfig,
    upcoming: &WearForecast,
    tiers: &PurposeTiers,
    spares: &BTreeMap<String, u32>,
    asked: &[AskedLine],
) -> Vec<CraftSuggestion> {
    let mut by_item = winning_sources(passes, equipment);
    // A neighbour's request is one more consumer short of the item.
    for line in asked.iter().filter(|line| line.units > line.filled) {
        by_item
            .entry(line.item.as_str())
            .or_default()
            .push(line.source_line());
    }
    suggestions_from(by_item, bench, recipes, upcoming, tiers, spares)
}

/// **EACH ITEM'S SOURCE LINES, off the pass whose shortfall is the larger** - the rule
/// [`craft_suggestions_over`] states: never the sum, ties to the earlier pass.
fn winning_sources<'a>(
    passes: &[&'a [ToolShortfallLine]],
    equipment: &EquipmentConfig,
) -> BTreeMap<&'a str, Vec<SuggestionSourceLine>> {
    let mut by_item: BTreeMap<&str, Vec<SuggestionSourceLine>> = BTreeMap::new();
    for pass in passes {
        for (item, sources) in group_missing(pass, equipment) {
            let missing = |lines: &[SuggestionSourceLine]| -> f32 {
                lines.iter().map(|line| line.missing_units).sum()
            };
            match by_item.get(item) {
                Some(held) if missing(held) >= missing(&sources) => {}
                _ => {
                    by_item.insert(item, sources);
                }
            }
        }
    }
    by_item
}

/// **THE FOR-THE-TRIBE SPLIT OF ONE ITEM'S DEMAND** (derived every turn, never saved).
///
/// `total` is the item's whole shortfall `S` ([`whole_shortfall`] over every source line). The band's
/// own demand `B` is the same formula over the lines whose consumer is not a levy row, clipped to `S`,
/// and the tribe's is `T = S - B`: missing units are fractional, so the band's own part is rounded up
/// first and the rounding unit is the band's, never the tribe's. **The queue meets the band's own demand first, then the tribe's**: of `Q`
/// units still to make, `clamp(Q - B, 0, T)` are covered tribe units.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TribeDemand {
    pub total: f32,
    pub tribe: f32,
}

/// **NO TRIBE UNITS** - the `for_tribe_count` of a suggestion with no levy consumer.
const NO_TRIBE_UNITS: u32 = 0;

impl TribeDemand {
    /// The split over one item's source lines.
    pub fn of(sources: &[SuggestionSourceLine]) -> Self {
        let sum = |is_tribe_line: Option<bool>| -> f32 {
            sources
                .iter()
                .filter(|line| is_tribe_line.is_none_or(|tribe| line.for_tribe == tribe))
                .map(|line| line.missing_units)
                .sum()
        };
        let total = whole_shortfall(sum(None));
        let own = whole_shortfall(sum(Some(false))).min(total);
        let tribe = total - own;
        Self { total, tribe }
    }

    /// The band's own units, `B = S - T`.
    pub fn own(&self) -> f32 {
        self.total - self.tribe
    }

    /// Tribe units the queue already covers, `clamp(Q - B, 0, T)`.
    pub fn tribe_covered(&self, queued: f32) -> f32 {
        (queued - self.own()).clamp(NOTHING_TO_MAKE, self.tribe)
    }

    /// Tribe units still owed once the queue has made what it owes, `T - covered`.
    pub fn owed_after_queue(&self, queued: f32) -> f32 {
        self.tribe - self.tribe_covered(queued)
    }
}

/// **THE FOR-THE-TRIBE SPLIT PER ITEM**, struck over the same passes and the same winning pass Make
/// next ranks by, so the bench's order rows and the suggestions cannot disagree. Items nobody is
/// short of are absent.
pub fn tribe_demands(
    passes: &[&[ToolShortfallLine]],
    equipment: &EquipmentConfig,
) -> BTreeMap<String, TribeDemand> {
    winning_sources(passes, equipment)
        .into_iter()
        .map(|(item, sources)| (item.to_string(), TribeDemand::of(&sources)))
        .collect()
}

/// One pass's missing units per item, as source lines.
fn group_missing<'a>(
    lines: &'a [ToolShortfallLine],
    equipment: &EquipmentConfig,
) -> BTreeMap<&'a str, Vec<SuggestionSourceLine>> {
    let mut by_item: BTreeMap<&str, Vec<SuggestionSourceLine>> = BTreeMap::new();
    for line in lines {
        let missing_units = (line.required - line.filled).max(NOTHING_MISSING);
        if missing_units <= NOTHING_MISSING {
            continue;
        }
        let def = equipment.item(&line.item);
        let per_unit = def.map_or(ONE_WORKER_PER_UNIT, |def| def.workers_per_unit) as f32;
        let workers_without = missing_units * per_unit;
        let work_per_turn = if line.source.adds_work() {
            workers_without * def.map_or(NO_BUILD_GEAR, build_work_per_worker)
        } else {
            NO_WORK_RECOVERED
        };
        by_item
            .entry(line.item.as_str())
            .or_default()
            .push(SuggestionSourceLine {
                source: line.source.clone(),
                missing_units,
                workers_without,
                work_per_turn,
                for_tribe: line.for_tribe,
            });
    }

    by_item
}

/// Net each item's shortfall - and what is coming up - against the queue and rank the survivors.
///
/// **One suggestion per item.** Its count is today's whole shortfall plus the forecast's units, the
/// queue struck from the shortfall first and what is left of it from the forecast.
fn suggestions_from(
    shortages: BTreeMap<&str, Vec<SuggestionSourceLine>>,
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    upcoming: &WearForecast,
    tiers: &PurposeTiers,
    spares: &BTreeMap<String, u32>,
) -> Vec<CraftSuggestion> {
    let mut items: BTreeMap<&str, Vec<SuggestionSourceLine>> = BTreeMap::new();
    for (item, forecast) in upcoming {
        if forecast.units > 0 {
            items.entry(item.as_str()).or_default();
        }
    }
    items.extend(shortages);
    let mut suggestions: Vec<CraftSuggestion> = items
        .into_iter()
        .filter_map(|(item, sources)| {
            let missing: f32 = sources.iter().map(|line| line.missing_units).sum();
            let whole_shortfall = whole_shortfall(missing);
            // A spare a neighbour would give counts like a unit already coming from the bench.
            let queued = queued_units(bench, recipes, item)
                + spares.get(item).copied().unwrap_or_default() as f32;
            let current = (whole_shortfall - queued).ceil().max(NOTHING_TO_MAKE);
            let forecast = upcoming.get(item);
            let coming = forecast.map_or(NOTHING_TO_MAKE, |forecast| forecast.units as f32);
            // What the queue owes beyond today's shortfall serves the forecast.
            let spare_queue = (queued - whole_shortfall).max(NOTHING_TO_MAKE);
            let coming = (coming - spare_queue).ceil().max(NOTHING_TO_MAKE);
            let count = current + coming;
            if count <= NOTHING_TO_MAKE {
                return None;
            }
            let demand = TribeDemand::of(&sources);
            let for_tribe_count = demand.owed_after_queue(queued).min(count) as u32;
            Some(CraftSuggestion {
                item: item.to_string(),
                count: count as u32,
                workers_without: sources.iter().map(|line| line.workers_without).sum(),
                work_per_turn: sources.iter().map(|line| line.work_per_turn).sum(),
                sources,
                upcoming_count: coming as u32,
                expires_in_turns: forecast.map_or(NO_FORECAST_TURNS, |f| f.expires_in_turns),
                lead_turns: forecast.map_or(NO_FORECAST_LEAD, |f| f.lead_turns),
                display_name: String::new(),
                reason: String::new(),
                bench_turns_saved: NO_BENCH_TURNS,
                bench_build_turns: NO_BENCH_TURNS,
                for_tribe_count,
            })
        })
        .collect();
    // **The order** (module docs): every non-build shortage first, by workers going without; then
    // the build - the head's builders line as position 0, the queued jobs behind it in queue order;
    // then what is only coming up, soonest to run out first. An item short in both places ranks at
    // its earliest position. Ties by item id, which the `BTreeMap` walk already put in order - a
    // stable sort keeps it.
    sort_by_rank(&mut suggestions, tiers);
    suggestions
}

/// **WHERE A SUGGESTION RANKS** - `(tier, key)`, smaller first. A line's tier is its
/// [`SupplySource::purpose`]'s tier ([`PurposeTiers`]); a suggestion ranks at the **smallest** tier
/// among its lines, keyed by the people going without it over the lines AT that tier (negated, so
/// more first). A suggestion with no line is only coming up: the coming-up tier, keyed by the turns
/// until the unit in hand runs out. With the shipped tiers work and army gear are tier 0, a declared
/// build's tier 1 and coming up tier 2, so an item short in both places ranks with the non-build lines.
fn rank_of(suggestion: &CraftSuggestion, tiers: &PurposeTiers) -> (u8, f32) {
    if suggestion.sources.is_empty() {
        return (tiers.of(Purpose::ComingUp), suggestion.expires_in_turns);
    }
    let tier_of = |line: &SuggestionSourceLine| tiers.of(line.source.purpose());
    let tier = suggestion
        .sources
        .iter()
        .map(tier_of)
        .min()
        .unwrap_or_else(|| tiers.of(Purpose::ComingUp));
    let people: f32 = suggestion
        .sources
        .iter()
        .filter(|line| tier_of(line) == tier)
        .map(|line| line.workers_without)
        .sum();
    (tier, -people)
}

/// Sort a suggestion list by [`rank_of`]; a stable sort keeps the item-id order ties arrived in.
fn sort_by_rank(suggestions: &mut [CraftSuggestion], tiers: &PurposeTiers) {
    // **A suggestion only a neighbour asked for never outranks this band's own at the same tier.**
    let only_asked = |suggestion: &CraftSuggestion| {
        !suggestion.sources.is_empty()
            && suggestion.sources.iter().all(|line| line.source.is_asked())
    };
    // The order is tier, then own before only-asked, then people: the same as before when nothing is asked.
    suggestions.sort_by(|a, b| {
        let ((tier_a, people_a), (tier_b, people_b)) = (rank_of(a, tiers), rank_of(b, tiers));
        tier_a
            .cmp(&tier_b)
            .then_with(|| only_asked(a).cmp(&only_asked(b)))
            .then_with(|| {
                people_a
                    .partial_cmp(&people_b)
                    .unwrap_or(std::cmp::Ordering::Equal)
            })
    });
}

/// The `expiresInTurns` of an item with no wear forecast.
const NO_FORECAST_TURNS: f32 = 0.0;
/// The `leadTurns` of an item with no wear forecast.
const NO_FORECAST_LEAD: u32 = 0;

/// **UNITS OF `item` ALREADY COMING FROM THE BENCH** — what the queue still owes, `(count − made) ×
/// the output amount` over every order whose recipe makes the item, **plus** what the bench has
/// already made and parked on [`BandBench::finished`] for delivery at the top of the next turn.
///
/// ⛔ **The parked units count because the shortfall lines do not yet know about them.** The labor
/// pass settles the band's tools *before* the bench runs, so on the turn an item is finished the
/// lines still read it missing while the order has already counted it as made — netting the queue
/// alone would raise the suggestion by exactly the item just made (and keep it there when the order
/// popped). Next turn the item is in the store, issued, and gone from both.
///
/// An order whose recipe the book no longer carries makes nothing and nets nothing.
pub fn queued_units(bench: Option<&BandBench>, recipes: &RecipesConfig, item: &str) -> f32 {
    let Some(bench) = bench else {
        return NOTHING_TO_MAKE;
    };
    let owed: f32 = bench
        .orders
        .iter()
        .filter_map(|order| {
            let recipe = recipes.recipe(&order.recipe_id)?;
            let per_pass: f32 = recipe
                .outputs
                .iter()
                .filter(|output| output.equipment_id() == Some(item))
                .map(|output| output.amount)
                .sum();
            Some(order.remaining() as f32 * per_pass)
        })
        .sum();
    owed + parked_units(Some(bench), item)
}

/// **EACH BENCH ORDER'S ITEMS THAT ARE FOR THE TRIBE**, index-aligned with [`BandBench::orders`]
/// (items still to make, `count - made`, so a recipe making several per pass is counted in items).
///
/// For one item the queue is a line of units: the parked finished ones first, then every order's
/// remaining units in queue order. The first `B` places of the line are the band's own demand, the
/// next `clamp(Q - B, 0, T)` the tribe's ([`TribeDemand`]); an order's share is where its units
/// overlap the tribe's places. Derived every turn from the lines - nothing is saved.
pub fn bench_orders_for_tribe(
    bench: &BandBench,
    recipes: &RecipesConfig,
    demands: &BTreeMap<String, TribeDemand>,
) -> Vec<u32> {
    let mut walked: BTreeMap<&str, f32> = BTreeMap::new();
    bench
        .orders
        .iter()
        .map(|order| {
            let Some(recipe) = recipes.recipe(&order.recipe_id) else {
                return NO_TRIBE_UNITS;
            };
            let Some((item, per_pass)) = recipe
                .outputs
                .iter()
                .find_map(|output| output.equipment_id().map(|item| (item, output.amount)))
            else {
                return NO_TRIBE_UNITS;
            };
            let Some(demand) = demands.get(item) else {
                return NO_TRIBE_UNITS;
            };
            let queued = queued_units(Some(bench), recipes, item);
            let covered = demand.tribe_covered(queued);
            let tribe_from = demand.own();
            let tribe_to = tribe_from + covered;
            let start = *walked
                .entry(item)
                .or_insert_with(|| parked_units(Some(bench), item));
            let units = order.remaining() as f32 * per_pass;
            walked.insert(item, start + units);
            let overlap = (start + units).min(tribe_to) - start.max(tribe_from);
            (overlap.max(NOTHING_TO_MAKE) / per_pass).ceil() as u32
        })
        .collect()
}

/// **WHICH ASKING BANDS EACH ORDER'S UNITS ARE MADE FOR** (#1079, part F), the sibling of [`bench_orders_for_tribe`] over the
/// same line of units: the band's own demand first, then the tribe's, then the askers (`requests`, in request order), each up to
/// the units it asked of the item. One entry per order, `(asking band, units)` in the order they are served; the tribe split's
/// results are unchanged.
pub fn bench_orders_for_askers(
    bench: &BandBench,
    recipes: &RecipesConfig,
    demands: &BTreeMap<String, TribeDemand>,
    requests: &[crate::logistics::MakeRequest],
) -> Vec<Vec<(BandId, u32)>> {
    let mut walked: BTreeMap<&str, f32> = BTreeMap::new();
    bench
        .orders
        .iter()
        .map(|order| {
            let Some(recipe) = recipes.recipe(&order.recipe_id) else {
                return Vec::new();
            };
            let Some((item, per_pass)) = recipe
                .outputs
                .iter()
                .find_map(|output| output.equipment_id().map(|item| (item, output.amount)))
            else {
                return Vec::new();
            };
            let start = *walked
                .entry(item)
                .or_insert_with(|| parked_units(Some(bench), item));
            let units = order.remaining() as f32 * per_pass;
            walked.insert(item, start + units);
            // Where the askers' places begin: after the band's own demand and the tribe's, whole.
            // On a Neighbour order every unit is an asker's: the band's own demand takes no places on it.
            let mut place = if order.purpose == crate::components::ChiefOrderPurpose::Neighbour {
                start
            } else {
                demands
                    .get(item)
                    .map_or(NOTHING_TO_MAKE, |demand| demand.total)
            };
            let mut served = Vec::new();
            for request in requests.iter().filter(|request| request.item == item) {
                let from = place;
                place += request.units as f32;
                let overlap = (start + units).min(place) - start.max(from);
                if overlap > NOTHING_TO_MAKE {
                    served.push((request.for_band, (overlap / per_pass).ceil() as u32));
                }
            }
            served
        })
        .collect()
}

/// **UNITS OF `item` ALREADY BEING MADE**: the items in flight on the bench's orders (each owes its
/// recipe's output amount of the item) plus the finished units parked for delivery
/// ([`parked_units`]). What a chief's stock ask counts as already his.
pub fn units_in_flight(bench: Option<&BandBench>, recipes: &RecipesConfig, item: &str) -> f32 {
    let started: f32 = bench.map_or(NOTHING_TO_MAKE, |bench| {
        bench
            .orders
            .iter()
            .filter_map(|order| {
                let recipe = recipes.recipe(&order.recipe_id)?;
                let per_pass: f32 = recipe
                    .outputs
                    .iter()
                    .filter(|output| output.equipment_id() == Some(item))
                    .map(|output| output.amount)
                    .sum();
                Some(order.items.len() as f32 * per_pass)
            })
            .sum()
    });
    started + parked_units(bench, item)
}

/// **UNITS OF `item` THE BENCH HAS FINISHED AND PARKED** on [`BandBench::finished`], stocked at the
/// top of the next turn. The one sum [`queued_units`] adds to what the queue owes and the readout
/// [`KitNeedItem::finished`] publishes, so the two cannot drift.
pub fn parked_units(bench: Option<&BandBench>, item: &str) -> f32 {
    bench.map_or(NOTHING_TO_MAKE, |bench| {
        bench
            .finished
            .iter()
            .filter(|batch| batch.item == item)
            .map(|batch| batch.count as f32)
            .sum()
    })
}

/// **WHAT THE CAPTURE KNOWS ABOUT A DECLARED BUILD THAT THIS MODULE CANNOT** - the goods it still has to
/// draw (the registries hold the source's progress) and the words naming the job.
pub struct BuildPileView<'a> {
    /// The goods the entry has **still to draw**, per material: the pile times the share of the climb
    /// left, so a build 64% done owes 36% of it.
    pub remaining: &'a dyn Fn(&crate::components::BuildDeclaration) -> BTreeMap<String, f32>,
    /// The job in words, `Corral Wild Boar` - the suggestion's reason reads `for {label}`.
    pub label: &'a dyn Fn(&crate::components::BuildDeclaration) -> String,
    /// What the store holds of a material **in the currency the pile is stated in** — standard panels
    /// for a counted material ([`crate::intensification::LadderConfig::on_hand_for_want`]), so stout
    /// hurdles are not suggested for a pile they already cover.
    pub held: &'a dyn Fn(&crate::components::LocalStore, &str) -> f32,
}

/// **THE STOCK MATERIAL A DECLARED BUILD DRAWS, SUGGESTED AS WHAT TO MAKE NEXT.** A declared build eats
/// goods as its work goes in (hurdles for a pen or a ring); a band short of them stalls, and "Make
/// next" has to say so. The declared builds are walked in order against the store: each build's **remaining**
/// pile (`view.remaining`) is added to a running need and the part of it the stock does not cover is
/// that entry's shortfall, so a later job is short only of what the earlier ones leave. Every line is
/// a [`SupplySource::Build`] carrying its source, which
/// is what lets a reader name the job - and the suggestion's `reason` is the first short entry's
/// `for {job}`. Only a material some recipe makes is suggested - a raw one is fetched, not made - and
/// the count is whole **passes** of that recipe (`ceil(short / output per pass) x output per pass`),
/// less what the bench's queue already owes. A holding under
/// [`crate::components::MATERIAL_DUST_UNITS`] is nothing. The suggestions merge into the kit list in
/// [`merge_build_material_suggestions`], which keeps the module's one ranking.
pub fn build_material_suggestions(
    allocation: &LaborAllocation,
    store: &crate::components::LocalStore,
    recipes: &RecipesConfig,
    bench: Option<&BandBench>,
    view: &BuildPileView<'_>,
) -> Vec<CraftSuggestion> {
    use crate::components::MATERIAL_DUST_UNITS;
    let mut need: BTreeMap<String, f32> = BTreeMap::new();
    let mut counted: BTreeMap<String, f32> = BTreeMap::new();
    let mut lines: BTreeMap<String, Vec<SuggestionSourceLine>> = BTreeMap::new();
    let mut reasons: BTreeMap<String, String> = BTreeMap::new();
    for entry in allocation.builds.iter() {
        for (material, pile) in (view.remaining)(entry) {
            let running = need.entry(material.clone()).or_insert(NOTHING_MISSING);
            *running += pile;
            let held = (view.held)(store, &material);
            let held = if held < MATERIAL_DUST_UNITS {
                NOTHING_MISSING
            } else {
                held
            };
            let short_through = (*running - held).max(NOTHING_MISSING);
            let already = counted
                .insert(material.clone(), short_through)
                .unwrap_or(NOTHING_MISSING);
            let missing_units = short_through - already;
            if missing_units <= NOTHING_MISSING {
                continue;
            }
            reasons
                .entry(material.clone())
                .or_insert_with(|| format!("for {}", (view.label)(entry)));
            lines
                .entry(material)
                .or_default()
                .push(SuggestionSourceLine {
                    source: SupplySource::Build {
                        source: entry.source.clone(),
                    },
                    missing_units,
                    workers_without: NOTHING_MISSING,
                    work_per_turn: NO_WORK_RECOVERED,
                    for_tribe: false,
                });
        }
    }
    lines
        .into_iter()
        .filter_map(|(material, sources)| {
            let per_pass: f32 = recipes
                .recipes()
                .filter(|(_, recipe)| recipe.row_key() == Some(material.as_str()))
                .find_map(|(_, recipe)| {
                    let amount: f32 = recipe
                        .outputs
                        .iter()
                        .filter(|output| output.material_id() == Some(material.as_str()))
                        .map(|output| output.amount)
                        .sum();
                    (amount > NOTHING_TO_MAKE).then_some(amount)
                })?;
            let missing: f32 = sources.iter().map(|line| line.missing_units).sum();
            let passes = ((missing - WHOLE_UNIT_TOLERANCE) / per_pass)
                .ceil()
                .max(NOTHING_TO_MAKE);
            let count = (passes * per_pass - queued_material_units(bench, recipes, &material))
                .ceil()
                .max(NOTHING_TO_MAKE);
            (count > NOTHING_TO_MAKE).then(|| CraftSuggestion {
                reason: reasons.get(&material).cloned().unwrap_or_default(),
                item: material,
                count: count as u32,
                workers_without: NOTHING_MISSING,
                work_per_turn: NO_WORK_RECOVERED,
                sources,
                upcoming_count: 0,
                expires_in_turns: NO_FORECAST_TURNS,
                lead_turns: NO_FORECAST_LEAD,
                display_name: String::new(),
                bench_turns_saved: NO_BENCH_TURNS,
                bench_build_turns: NO_BENCH_TURNS,
                for_tribe_count: NO_TRIBE_UNITS,
            })
        })
        .collect()
}

/// **THE BUILD-MATERIAL SUGGESTIONS FOR A BAND, off the world's claim sources** - the one wrapper the
/// snapshot and auto-craft both call, so the list the panel shows and the list auto-craft works down
/// cannot differ. Supplies the view ([`BuildPileView`]) `build_material_suggestions` needs: each
/// entry's remaining pile and the words naming the job.
pub fn build_material_suggestions_in_world(
    allocation: &LaborAllocation,
    store: &crate::components::LocalStore,
    recipes: &RecipesConfig,
    bench: Option<&BandBench>,
    sources: &crate::take_claims::ClaimSources<'_>,
    roads: &crate::routes::RoadRegistry,
    tile_improvements: &crate::tile_improvement::TileImprovementRegistry,
) -> Vec<CraftSuggestion> {
    build_material_suggestions(
        allocation,
        store,
        recipes,
        bench,
        &BuildPileView {
            held: &|store, material| sources.ladder.on_hand_for_want(store, material, true),
            remaining: &|entry| {
                crate::systems::remaining_build_materials(
                    entry,
                    sources.forage,
                    sources.herds,
                    roads,
                    tile_improvements,
                    sources.deposits,
                    sources.ladder,
                )
            },
            label: &|entry| {
                let job = match &entry.declared {
                    crate::components::BuildJob::Climb(rung) => sources
                        .ladder
                        .rung(*rung)
                        .verb
                        .as_deref()
                        .map(crate::crafting::title_from_id)
                        .unwrap_or_default(),
                    crate::components::BuildJob::ExtendPen => "Extend pen".to_string(),
                    crate::components::BuildJob::SetHerdOutput(_) => "Set herd output".to_string(),
                };
                let target = match &entry.source {
                    BuildSource::Herd(id) => sources
                        .herds
                        .find(id)
                        .map(|herd| herd.species.clone())
                        .unwrap_or_default(),
                    BuildSource::Patch(tile) => format!("({}, {})", tile.x, tile.y),
                    _ => String::new(),
                };
                format!("{job} {target}").trim().to_string()
            },
        },
    )
}

/// **THE GOODS EVERY DECLARED BUILD STILL HAS TO DRAW, summed per material** - the piles
/// [`build_material_suggestions_in_world`] reads, gross of stock.
pub fn declared_build_piles(
    allocation: &LaborAllocation,
    forage: &crate::forage::ForageRegistry,
    herds: &crate::fauna::HerdRegistry,
    roads: &crate::routes::RoadRegistry,
    tile_improvements: &crate::tile_improvement::TileImprovementRegistry,
    deposits: &crate::extraction::DepositRegistry,
    ladder: &crate::intensification::LadderConfig,
) -> BTreeMap<String, f32> {
    let mut piles: BTreeMap<String, f32> = BTreeMap::new();
    for entry in allocation.builds.iter() {
        for (material, pile) in crate::systems::remaining_build_materials(
            entry,
            forage,
            herds,
            roads,
            tile_improvements,
            deposits,
            ladder,
        ) {
            *piles.entry(material).or_default() += pile;
        }
    }
    piles
}

/// **WHAT THE BENCH'S QUEUE STILL OWES OF A MATERIAL** - `remaining × the recipe's output amount`,
/// over the orders whose recipe makes it. The material twin of [`queued_units`].
pub fn queued_material_units(
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    material: &str,
) -> f32 {
    let Some(bench) = bench else {
        return NOTHING_TO_MAKE;
    };
    bench
        .orders
        .iter()
        .filter_map(|order| {
            let recipe = recipes.recipe(&order.recipe_id)?;
            let per_pass: f32 = recipe
                .outputs
                .iter()
                .filter(|output| output.material_id() == Some(material))
                .map(|output| output.amount)
                .sum();
            Some(order.remaining() as f32 * per_pass)
        })
        .sum()
}

/// **MERGE THE BUILD-MATERIAL SUGGESTIONS INTO A KIT LIST** and re-rank, so the module has one order.
pub fn merge_build_material_suggestions(
    suggestions: &mut Vec<CraftSuggestion>,
    extra: Vec<CraftSuggestion>,
    tiers: &PurposeTiers,
) {
    suggestions.extend(extra);
    sort_by_rank(suggestions, tiers);
}

/// **WHAT THE BENCH-TOOL RULE READS BEYOND THE LIST** - the band's bench and ledger, the three
/// configs, and the offers (the recipe each item's row marks `suggested`; `None` falls back to the
/// first recipe in book order making the item).
#[derive(Clone, Copy)]
pub struct BenchToolInputs<'a> {
    pub bench: Option<&'a BandBench>,
    pub wear: &'a BandEquipment,
    pub recipes: &'a RecipesConfig,
    pub equipment: &'a EquipmentConfig,
    pub materials: &'a MaterialsConfig,
    pub offers: Option<&'a [CraftOfferState]>,
}

/// **THE RECIPE A SUGGESTED ITEM (OR MATERIAL) IS MADE BY** - the one its ledger row marks
/// `suggested`, else the first in book order.
fn suggested_recipe<'a>(item: &str, inputs: &BenchToolInputs<'a>) -> Option<&'a RecipeDef> {
    inputs
        .offers
        .and_then(|offers| {
            offers.iter().find(|offer| {
                offer.suggested
                    && (offer.output_item_id == item || offer.output_material_id == item)
            })
        })
        .and_then(|offer| inputs.recipes.recipe(&offer.recipe_id))
        .or_else(|| {
            inputs
                .recipes
                .recipes()
                .find(|(_, recipe)| recipe.row_key() == Some(item))
                .map(|(_, recipe)| recipe)
        })
}

/// **BENCH TOOLS THAT PAY FOR THEMSELVES, SUGGESTED** - added to `suggestions` in place.
///
/// For each bench tool `T` bounding a material `M` that the band holds no live unit of and has not
/// queued (or parked): `W` is the bench work lined up on recipes that READ `M` - the remaining work
/// of the queued orders plus, for every suggestion already in the list whose suggested recipe reads
/// `M`, that recipe's work times the passes the count needs. With `r_bare` the material's
/// `hand_working.rate` and `r_tool` the tool's `craft_speed` at the tier its recipe makes, the tool
/// saves `S = W x (1/r_bare - 1/r_tool)` bench turns (crew-free: the crew and
/// `progress_per_worker_turn` scale both sides alike) and costs `C = work / rate` to make, the rate
/// being the one the bench would work `T`'s own recipe at (its read material's live tool, else that
/// material's bare hand). `T` is suggested iff `S > C`, once, with a `bench` source naming `M`.
///
/// **Placement:** directly ahead of the highest-ranked suggestion whose recipe reads `M`; when none
/// does (the work is all queued), at the end of the list. The list is not re-sorted.
///
/// **Knowledge is not filtered here**, as it is not for any other suggestion: a gated tool is
/// published and the offer says `Needs X`; auto-craft passes over an unqueueable one.
pub fn bench_tool_suggestions(
    suggestions: &mut Vec<CraftSuggestion>,
    inputs: &BenchToolInputs<'_>,
) {
    let BenchToolInputs {
        bench,
        wear,
        recipes,
        equipment,
        materials,
        ..
    } = *inputs;
    // The work each suggestion lines up, fixed before any tool is added so one tool's own recipe
    // cannot make another look worthwhile.
    let lined_up: Vec<(String, f32)> = suggestions
        .iter()
        .filter_map(|suggestion| {
            let recipe = suggested_recipe(&suggestion.item, inputs)?;
            let material = recipe.bench_material()?;
            let per_pass: f32 = recipe
                .outputs
                .iter()
                .filter(|output| {
                    output.equipment_id() == Some(suggestion.item.as_str())
                        || output.material_id() == Some(suggestion.item.as_str())
                })
                .map(|output| output.amount)
                .sum();
            if per_pass <= NOTHING_TO_MAKE {
                return None;
            }
            let passes = ((suggestion.count as f32 - WHOLE_UNIT_TOLERANCE) / per_pass)
                .ceil()
                .max(NOTHING_TO_MAKE);
            Some((material.to_string(), recipe.work * passes))
        })
        .collect();
    // The queued orders' remaining work, by the material each reads.
    let queued: Vec<(String, f32)> = bench.map_or_else(Vec::new, |bench| {
        bench
            .orders
            .iter()
            .filter_map(|order| {
                let recipe = recipes.recipe(&order.recipe_id)?;
                let material = recipe.bench_material()?;
                Some((
                    material.to_string(),
                    (order.remaining() as f32 * recipe.work - order.progress_total().to_f32())
                        .max(NOTHING_TO_MAKE),
                ))
            })
            .collect()
    });
    let tools: Vec<(&str, &ItemDefinition, &str)> = equipment
        .items()
        .filter_map(|(id, def)| def.bounds_craft().map(|craft| (id, def, craft)))
        .collect();
    for (tool_id, tool_def, craft) in tools {
        if equipment.live_bench_tool(craft, wear).is_some()
            || queued_units(bench, recipes, tool_id) > NOTHING_TO_MAKE
        {
            continue;
        }
        let Some(tool_recipe) = suggested_recipe(tool_id, inputs) else {
            continue;
        };
        let tier = tool_recipe.output_tier_id().map_or_else(
            || tool_def.default_tier(),
            |id| tool_def.tier_or_default(id),
        );
        let Some(with_tool) = tool_def.tier_craft_stat(tier, EquipmentStat::CraftSpeed) else {
            continue;
        };
        let Some(tool_material) = tool_recipe.bench_material() else {
            continue;
        };
        // The leaders' help on the bench speeds the tool's saving and its cost alike.
        let work_rate = bench.map_or(1.0, BandBench::work_rate);
        let tool_rate = bench_tiers(tool_material, materials, equipment, wear).speed * work_rate;
        let per_pass: f32 = tool_recipe
            .outputs
            .iter()
            .filter(|output| output.equipment_id() == Some(tool_id))
            .map(|output| output.amount)
            .sum();
        if tool_rate <= 0.0 || per_pass <= NOTHING_TO_MAKE {
            continue;
        }
        // Every material of this craft the tool serves, each at its own bare-hand rate.
        let saved: f32 = queued
            .iter()
            .chain(lined_up.iter())
            .filter(|(material, _)| materials.craft_of(material) == Some(craft))
            .filter_map(|(material, work)| {
                let bare = materials
                    .material(material)
                    .and_then(|def| def.hand_working)
                    .map(|hand| hand.rate)
                    .filter(|rate| *rate > 0.0 && with_tool > *rate)?;
                Some(work * (1.0 / bare - 1.0 / with_tool) / work_rate)
            })
            .sum();
        let cost = tool_recipe.work / per_pass / tool_rate;
        if saved - cost <= BENCH_TURNS_TOLERANCE {
            continue;
        }
        let ahead_of = suggestions.iter().position(|suggestion| {
            !suggestion
                .sources
                .iter()
                .any(|line| matches!(line.source, SupplySource::Bench { .. }))
                && suggested_recipe(&suggestion.item, inputs)
                    .and_then(RecipeDef::bench_material)
                    .and_then(|material| materials.craft_of(material))
                    == Some(craft)
        });
        let suggestion = CraftSuggestion {
            item: tool_id.to_string(),
            count: 1,
            workers_without: NOTHING_MISSING,
            work_per_turn: NO_WORK_RECOVERED,
            sources: vec![SuggestionSourceLine {
                source: SupplySource::Bench {
                    craft: craft.to_string(),
                },
                missing_units: 1.0,
                workers_without: NOTHING_MISSING,
                work_per_turn: NO_WORK_RECOVERED,
                for_tribe: false,
            }],
            upcoming_count: 0,
            expires_in_turns: NO_FORECAST_TURNS,
            lead_turns: NO_FORECAST_LEAD,
            display_name: String::new(),
            reason: String::new(),
            bench_turns_saved: saved,
            bench_build_turns: cost,
            for_tribe_count: NO_TRIBE_UNITS,
        };
        match ahead_of {
            Some(index) => suggestions.insert(index, suggestion),
            None => suggestions.push(suggestion),
        }
    }
}

/// **THE TWO CONFIGS A SUGGESTION LIST IS RANKED AND NETTED WITH.**
#[derive(Clone, Copy)]
pub struct SuggestionConfigs<'a> {
    pub recipes: &'a RecipesConfig,
    pub equipment: &'a EquipmentConfig,
    /// The tier each purpose ranks at (`logistics_config.json` `purpose_tiers`).
    pub tiers: &'a PurposeTiers,
    /// **Kit units others in reach would give a chief band** (`BenchBrief::spares`): netted like
    /// queued units, so his bench does not make what a neighbour is about to hand him. Empty for a
    /// leaderless band.
    pub spares: &'a BTreeMap<String, u32>,
    /// **Neighbours' requests this band's bench make kit for them** (`BenchBrief::make_for`), as [`asked_lines`] reads
    /// them: one [`SupplySource::Asked`] line each. Empty for a band nobody asked.
    pub asked: &'a [AskedLine],
    /// **The band's militia's weapon need** (#1077): the [`SupplySource::Militia`] line.
    pub militia: &'a crate::battle::MilitiaNeed,
}

/// **ONE NEIGHBOUR'S REQUEST, AS A SOURCE LINE** (see [`SupplySource::Asked`]).
#[derive(Debug, Clone, PartialEq)]
pub struct AskedLine {
    pub band: BandId,
    pub item: String,
    /// Units asked.
    pub units: u32,
    /// Units this band already holds beyond what its own hands keep: `min(units, max(0, live - hands))`.
    pub filled: u32,
    pub people_without: f32,
    pub purpose: Purpose,
}

impl AskedLine {
    fn source_line(&self) -> SuggestionSourceLine {
        let missing = (self.units - self.filled) as f32;
        SuggestionSourceLine {
            source: SupplySource::Asked {
                band: self.band,
                purpose: self.purpose,
            },
            missing_units: missing,
            workers_without: if self.units == 0 {
                NOTHING_MISSING
            } else {
                self.people_without * missing / self.units as f32
            },
            work_per_turn: NO_WORK_RECOVERED,
            for_tribe: false,
        }
    }
}

/// **A BRIEF'S REQUESTS AS [`AskedLine`]s**: each held against `live` (what the band holds of an item, whole units) less the
/// `keep` the brief says its own people hold back.
pub fn asked_lines(
    brief: &crate::logistics::BenchBrief,
    live: impl Fn(&str) -> u32,
) -> Vec<AskedLine> {
    brief
        .make_for
        .iter()
        .map(|request| {
            // What the band keeps for its own people (`keep`, the figure the delivery gives down to): a unit above it is the
            // asker's already, so it is neither delivered nor made again.
            let keep = brief.keep.get(&request.item).copied().unwrap_or_default();
            AskedLine {
                band: request.for_band,
                item: request.item.clone(),
                units: request.units,
                filled: request.units.min(live(&request.item).saturating_sub(keep)),
                people_without: request.people_without,
                purpose: request.purpose,
            }
        })
        .collect()
}

/// **WHAT A SUGGESTION'S FORECAST NEEDS BEYOND THE LINES** - the offers (the recipe the ledger marks
/// `suggested` for each item) and the materials table (to resolve the bench's rate per recipe).
#[derive(Clone, Copy)]
pub struct ForecastInputs<'a> {
    pub offers: &'a [CraftOfferState],
    pub materials: &'a MaterialsConfig,
}

/// **ONE ITEM'S WEAR FORECAST** (#778).
#[derive(Debug, Clone, PartialEq)]
pub struct UpcomingWear {
    /// Units that will wear out within the lead time and are not covered by a spare: the whole units
    /// short after the lead minus the whole units short now.
    pub units: u32,
    /// Turns until the first forecast shortage starts: the (fractional) turn the loss that leaves a
    /// consumer without lands, not when the unit in hand runs out - a spare absorbs that.
    pub expires_in_turns: f32,
    /// The bench's lead time for one more unit of the item, in whole turns.
    pub lead_turns: u32,
}

/// The forecast for every item that has one, by item id.
pub type WearForecast = BTreeMap<String, UpcomingWear>;

/// **THE CREW A LEAD TIME IS QUOTED AT WHEN NOBODY IS AT THE BENCH** - one crafter, not never. The
/// player staffs the bench and the sim never picks the crew, so an unstaffed bench is quoted at the
/// smallest crew that could make progress.
const UNSTAFFED_BENCH_QUOTE_CREW: u32 = 1;

/// **THE SHORTEST LEAD TIME** - a turn. Whatever the bench's rate, a unit is not made inside the
/// turn it was asked for.
const MIN_LEAD_TURNS: f32 = 1.0;

/// **EACH ITEM'S NEED: THE UNITS ITS CONSUMERS REQUIRE** - `Σ required` over its lines, the larger of
/// the passes (the same two readings [`craft_suggestions_over`] takes the larger of).
fn item_needs<'a>(passes: &[&'a [ToolShortfallLine]]) -> BTreeMap<&'a str, f32> {
    let mut needs: BTreeMap<&str, f32> = BTreeMap::new();
    for pass in passes {
        let mut sums: BTreeMap<&str, f32> = BTreeMap::new();
        for line in pass.iter() {
            *sums.entry(line.item.as_str()).or_default() += line.required;
        }
        for (item, sum) in sums {
            let held = needs.entry(item).or_default();
            *held = held.max(sum);
        }
    }
    needs
}

/// **THE BENCH'S RATE ON A RECIPE** - [`rate_per_turn`] at the bench's crew (one crafter when it has
/// none) through the recipe's bench material. `0` when no tool and no bare hand can work the
/// material, or the recipe has no bench material.
fn quoted_rate(
    bench: Option<&BandBench>,
    recipe: &RecipeDef,
    recipes: &RecipesConfig,
    inputs: &ForecastInputs<'_>,
    equipment: &EquipmentConfig,
    wear: &BandEquipment,
) -> f32 {
    let Some(material) = recipe.bench_material() else {
        return 0.0;
    };
    let crew = bench
        .map(crate::components::BandBench::crew_total)
        .filter(|workers| *workers > 0)
        .unwrap_or(UNSTAFFED_BENCH_QUOTE_CREW);
    let tiers = bench_tiers(material, inputs.materials, equipment, wear);
    rate_per_turn(0, crew, &recipes.crafting, tiers.speed, tiers.speed)
        * bench.map_or(1.0, BandBench::work_rate)
}

/// **TURNS THE BENCH NEEDS TO FINISH THE WORK ALREADY QUEUED** - each order's remaining passes times
/// its recipe's work, less the progress banked on the pass in flight, over that order's rate. An
/// order the bench cannot advance (rate `0`) adds nothing.
fn queued_lead_turns(
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    inputs: &ForecastInputs<'_>,
    equipment: &EquipmentConfig,
    wear: &BandEquipment,
) -> f32 {
    let Some(bench) = bench else {
        return 0.0;
    };
    bench
        .orders
        .iter()
        .filter_map(|order| {
            let recipe = recipes.recipe(&order.recipe_id)?;
            let rate = quoted_rate(Some(bench), recipe, recipes, inputs, equipment, wear);
            if rate <= 0.0 {
                return None;
            }
            let work = order.remaining() as f32 * recipe.work - order.progress_total().to_f32();
            Some(work.max(0.0) / rate)
        })
        .sum()
}

/// **THE WEAR FORECAST** (`docs/plan_crafting_and_materials.md` -> "Coming up"): for every item some
/// consumer needs, the units that will wear out before the bench could replace one.
///
/// The rate is the condition the band was charged per turn over its wear window
/// ([`BandEquipment::wear_rate`]); the horizon is the bench's lead time for one more unit; the loss
/// is struck by the ledger's own consumption step on a **clone** of it, a turn at a time, so the
/// forecast spends units in the order the turns will and the real ledger is never touched.
fn wear_forecast(
    needs: &BTreeMap<&str, f32>,
    bench: Option<&BandBench>,
    recipes: &RecipesConfig,
    equipment: &EquipmentConfig,
    wear: &BandEquipment,
    inputs: &ForecastInputs<'_>,
) -> WearForecast {
    let queued_lead = queued_lead_turns(bench, recipes, inputs, equipment, wear);
    let mut forecast = WearForecast::new();
    for (&item, &need) in needs {
        let rate = wear.wear_rate(item);
        if need <= NOTHING_MISSING || rate <= 0.0 {
            continue;
        }
        let Some(recipe) = inputs
            .offers
            .iter()
            .find(|offer| offer.suggested && offer.output_item_id == item)
            .and_then(|offer| recipes.recipe(&offer.recipe_id))
        else {
            continue;
        };
        let per_pass: f32 = recipe
            .outputs
            .iter()
            .filter(|output| output.equipment_id() == Some(item))
            .map(|output| output.amount)
            .sum();
        let crafting_rate = quoted_rate(bench, recipe, recipes, inputs, equipment, wear);
        if per_pass <= 0.0 || crafting_rate <= 0.0 {
            continue;
        }
        let lead = queued_lead + recipe.work / per_pass / crafting_rate;
        let lead_turns = (lead - WHOLE_UNIT_TOLERANCE).ceil().max(MIN_LEAD_TURNS);
        let short = |live: u32| {
            (need - live as f32 - WHOLE_UNIT_TOLERANCE)
                .ceil()
                .max(NOTHING_MISSING)
        };
        let short_now = short(wear.live_units(item, equipment));
        let mut after = wear.clone();
        // **The turn the shortage really starts**, as a fractional turn: the first turn of the
        // clone's walk whose loss leaves more of `need` unheld than today, counted from the turns
        // before it plus the share of that turn the serving unit lasted.
        let mut shortage_starts: Option<f32> = None;
        for turn in 0..lead_turns as u32 {
            let left_in_hand = after.remaining(item, equipment);
            after.charge_condition(equipment, item, rate);
            let live = after.live_units(item, equipment);
            if shortage_starts.is_none() && short(live) > short_now {
                shortage_starts = Some(turn as f32 + (left_in_hand / rate).min(1.0));
            }
            // **Nothing further can change the result** once no live unit is left; the queue ahead
            // has no cap, so the walk must not run its whole length.
            if live == 0 {
                break;
            }
        }
        let units = short(after.live_units(item, equipment)) - short_now;
        let Some(expires_in_turns) = shortage_starts.filter(|_| units > NOTHING_MISSING) else {
            continue;
        };
        forecast.insert(
            item.to_string(),
            UpcomingWear {
                units: units as u32,
                expires_in_turns,
                lead_turns: lead_turns as u32,
            },
        );
    }
    forecast
}

/// **THE WORK ONE HOLDER OF THIS ITEM ADDS** — the `build_work` `equipped` value at the item's
/// default tier (the tier every reference rate resolves through), falling back to the item's shared
/// effects when the tier declares none: the tier layer beats the item layer, as everywhere else.
/// The largest across the branches it serves; [`NO_BUILD_GEAR`] for an item that declares none.
fn build_work_per_worker(def: &ItemDefinition) -> f32 {
    let is_build_work = |effect: &&EquipmentEffect| effect.stat == EquipmentStat::BuildWork;
    let tier = &def.default_tier().effects;
    let layer = if tier.iter().any(|effect| is_build_work(&effect)) {
        tier
    } else {
        &def.effects
    };
    layer
        .iter()
        .filter(is_build_work)
        .filter_map(|effect| match effect.tier {
            EffectTier::Equipped(value) => Some(value),
            EffectTier::Unequipped(_) => None,
        })
        .fold(NO_BUILD_GEAR, f32::max)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::components::BenchOrder;
    use bevy::math::UVec2;

    const HOES: &str = "hoes";
    const SPEARS: &str = "spears";
    const CLUBS: &str = "clubs";
    const CLUBS_RECIPE: &str = "clubs";
    const HOES_RECIPE: &str = "hoes";
    const SLED_RECIPE: &str = "sled";
    const PATCH: UVec2 = UVec2::new(3, 4);

    fn configs() -> (
        std::sync::Arc<RecipesConfig>,
        std::sync::Arc<EquipmentConfig>,
    ) {
        (RecipesConfig::builtin(), EquipmentConfig::builtin())
    }

    fn line(source: SupplySource, item: &str, required: f32, filled: f32) -> ToolShortfallLine {
        ToolShortfallLine {
            source,
            item: item.to_string(),
            required,
            filled,
            for_tribe: false,
        }
    }

    fn take(fauna: &str) -> SupplySource {
        SupplySource::Take {
            job: "hunt",
            source: Some(BuildSource::Herd(fauna.to_string())),
            kit: "big_game".to_string(),
        }
    }

    fn warrior_take() -> SupplySource {
        SupplySource::Take {
            job: WARRIOR_JOB,
            source: None,
            kit: String::new(),
        }
    }

    /// Work gear short by 3, the warriors' clubs short by 4 and a declared build's gear short by 5.
    fn work_army_and_build_lines() -> Vec<ToolShortfallLine> {
        vec![
            line(take("deer"), SPEARS, 3.0, 0.0),
            line(warrior_take(), "clubs", 4.0, 0.0),
            line(
                SupplySource::Build {
                    source: BuildSource::Patch(PATCH),
                },
                HOES,
                5.0,
                0.0,
            ),
        ]
    }

    fn ranked_items(tiers: &PurposeTiers) -> Vec<String> {
        let (recipes, equipment) = configs();
        craft_suggestions(
            &work_army_and_build_lines(),
            None,
            &recipes,
            &equipment,
            tiers,
        )
        .into_iter()
        .map(|suggestion| suggestion.item)
        .collect()
    }

    /// **With the shipped tiers the order is today's**: work and army gear share a tier and rank by the
    /// people going without (the clubs, 4 short, ahead of the spears, 3), and the build's gear follows
    /// however many hands it lacks.
    #[test]
    fn shipped_tiers_rank_as_the_three_constants_did() {
        assert_eq!(
            ranked_items(&PurposeTiers::default()),
            vec!["clubs", SPEARS, HOES]
        );
    }

    /// **Raising the army's tier moves the clubs behind work gear** - the lever the tiers exist for.
    #[test]
    fn raising_the_army_gear_tier_moves_the_clubs_behind_work_gear() {
        let tiers = PurposeTiers {
            army_gear: 1,
            build: 2,
            coming_up: 3,
            ..PurposeTiers::default()
        };
        assert_eq!(ranked_items(&tiers), vec![SPEARS, "clubs", HOES]);
        let behind_builds = PurposeTiers {
            army_gear: 2,
            ..PurposeTiers::default()
        };
        assert_eq!(ranked_items(&behind_builds), vec![SPEARS, HOES, "clubs"]);
    }

    /// **More people going without ranks first, whatever the item** — and a tie goes to the item id.
    #[test]
    fn ranks_by_workers_going_without_then_by_item_id() {
        let (recipes, equipment) = configs();
        let lines = [
            line(
                SupplySource::Site(BuildSource::Patch(PATCH)),
                HOES,
                2.0,
                0.0,
            ),
            line(take("deer"), SPEARS, 3.0, 0.0),
            line(
                SupplySource::Pool(KitJob::Roadwork),
                "earthmoving",
                3.0,
                0.0,
            ),
        ];
        let ranked =
            craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default());
        let order: Vec<&str> = ranked.iter().map(|s| s.item.as_str()).collect();
        assert_eq!(
            order,
            vec!["earthmoving", SPEARS, HOES],
            "three short beats two, and the 3–3 tie goes to the earlier id"
        );
        assert_eq!(ranked[2].count, 2, "the whole shortfall, in units");
    }

    /// **TWO READINGS OF ONE BAND TAKE THE LARGER SHORTFALL PER ITEM, NEVER THE SUM** - the standing
    /// turn and the turn the hunt goes out are the same people on different days, and a tool made
    /// serves both.
    #[test]
    fn the_larger_of_two_passes_wins_per_item_and_they_are_never_summed() {
        let (recipes, equipment) = configs();
        let standing = [line(take("boar"), SPEARS, 4.0, 2.0)];
        let hunt_turn = [
            line(take("boar"), SPEARS, 1.0, 0.0),
            line(take("mammoth"), SPEARS, 5.0, 2.0),
        ];
        let ranked = craft_suggestions_over(
            &[&standing, &hunt_turn],
            None,
            &recipes,
            &equipment,
            &PurposeTiers::default(),
        );
        assert_eq!(ranked.len(), 1);
        assert_eq!(ranked[0].count, 4, "max(2, 1 + 3), not 2 + 4");
        assert_eq!(
            ranked[0].sources.len(),
            2,
            "the winning pass's sources are the ones listed"
        );

        let alone = craft_suggestions_over(
            &[&standing],
            None,
            &recipes,
            &equipment,
            &PurposeTiers::default(),
        );
        assert_eq!(alone[0].count, 2, "control: the standing pass alone");
    }

    /// **Work a turn is stated only where the gear adds build or keeping work** — a spear's cost is
    /// food, so its row reads the people, not a work figure.
    #[test]
    fn work_recovered_is_build_work_on_pools_and_sites_and_nothing_on_a_take_row() {
        let (recipes, equipment) = configs();
        let hoe_work = build_work_per_worker(equipment.item(HOES).expect("shipped item"));
        assert!(hoe_work > NO_BUILD_GEAR, "the shipped hoe adds build work");
        let lines = [
            line(
                SupplySource::Site(BuildSource::Patch(PATCH)),
                HOES,
                2.0,
                0.0,
            ),
            line(take("deer"), SPEARS, 1.0, 0.0),
        ];
        let ranked =
            craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default());
        let hoes = ranked
            .iter()
            .find(|s| s.item == HOES)
            .expect("hoes suggested");
        let spears = ranked
            .iter()
            .find(|s| s.item == SPEARS)
            .expect("spears suggested");
        assert!((hoes.work_per_turn - 2.0 * hoe_work).abs() < f32::EPSILON);
        assert_eq!(spears.work_per_turn, NO_WORK_RECOVERED);
    }

    /// **What the queue already owes is netted, and a suggestion netted to zero drops off.** Paired:
    /// the same lines with nothing queued DO suggest, so a scorer that never suggested passes neither.
    #[test]
    fn the_queue_nets_the_count_and_a_netted_zero_drops() {
        let (recipes, equipment) = configs();
        let lines = [
            line(
                SupplySource::Site(BuildSource::Patch(PATCH)),
                HOES,
                2.0,
                0.0,
            ),
            line(
                SupplySource::Site(BuildSource::Patch(UVec2::new(5, 5))),
                HOES,
                1.0,
                0.0,
            ),
        ];
        let unqueued =
            craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default());
        assert_eq!(unqueued[0].count, 3, "nothing queued: the whole shortfall");

        let mut bench = BandBench::default();
        let mut started = BenchOrder::new(HOES_RECIPE, 3);
        started.made = 1;
        bench.orders.push(started);
        let netted = craft_suggestions(
            &lines,
            Some(&bench),
            &recipes,
            &equipment,
            &PurposeTiers::default(),
        );
        assert_eq!(netted[0].count, 1, "two still owed by the queue: 3 − 2");

        bench.enqueue(HOES_RECIPE, 1);
        let covered = craft_suggestions(
            &lines,
            Some(&bench),
            &recipes,
            &equipment,
            &PurposeTiers::default(),
        );
        assert!(
            covered.is_empty(),
            "the queue owes all three — nothing to suggest"
        );
    }

    /// **The count is the whole shortfall, never re-asked for float noise**, and an over-filled line
    /// (whole units may exceed a fractional claim) is not short at all.
    #[test]
    fn a_fractional_shortfall_rounds_up_and_an_over_filled_line_is_not_short() {
        let (recipes, equipment) = configs();
        let lines = [
            line(
                SupplySource::Pool(KitJob::Roadwork),
                "earthmoving",
                0.3,
                0.0,
            ),
            line(
                SupplySource::Pool(KitJob::Builders),
                "earthmoving",
                0.7,
                0.0,
            ),
            line(SupplySource::Pool(KitJob::Builders), HOES, 0.136, 1.0),
        ];
        let ranked =
            craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default());
        assert_eq!(ranked.len(), 1, "the over-filled hoe line is not short");
        assert_eq!(ranked[0].count, 1, "0.3 + 0.7 is one tool, not two");
        assert_eq!(ranked[0].sources.len(), 2, "both pools are named");
    }

    // ---- the declared builds ---------------------------------------------------------------

    use crate::components::BuildToeLine;

    const CROOK: &str = "crook";

    fn herd(id: &str) -> BuildSource {
        BuildSource::Herd(id.to_string())
    }

    /// One declared build's settled tool line.
    fn build_toe(source: BuildSource, item: &str, required: f32, filled: f32) -> BuildToeLine {
        BuildToeLine {
            source,
            item: item.to_string(),
            required,
            filled,
        }
    }

    fn suggest(
        allocation: &LaborAllocation,
        take_rows: Vec<(usize, &str, f32, f32)>,
    ) -> Vec<CraftSuggestion> {
        let (recipes, equipment) = configs();
        let lines = band_tool_shortfall_lines(
            allocation,
            &crate::tribe_levy::LeviedBuilds::default(),
            take_rows,
            &equipment,
            &Default::default(),
        );
        craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default())
    }

    /// **A BUILD SHORT OF ITS TOOL IS A SUGGESTION NAMING THE BUILD.** Each declared build's line is
    /// its own settled claim (required 2, filled 0), so the suggestion is the whole shortfall and its
    /// one source is that build.
    #[test]
    fn a_build_short_of_its_tool_is_a_suggestion_naming_the_build() {
        let allocation = LaborAllocation {
            last_build_toe: vec![build_toe(herd("boar"), CROOK, 2.0, 0.0)],
            ..Default::default()
        };
        let ranked = suggest(&allocation, Vec::new());
        assert_eq!(ranked.len(), 1, "{ranked:?}");
        assert_eq!((ranked[0].item.as_str(), ranked[0].count), (CROOK, 2));
        assert!(matches!(
            ranked[0].sources[0].source,
            SupplySource::Build { .. }
        ));
        assert_eq!(ranked[0].sources[0].workers_without, 2.0);
    }

    /// **A COVERED BUILD SUGGESTS NOTHING**, and two builds each short of the same tool are one
    /// suggestion of the total, both named.
    #[test]
    fn covered_builds_suggest_nothing_and_short_ones_share_one_suggestion() {
        let covered = LaborAllocation {
            last_build_toe: vec![build_toe(herd("boar"), CROOK, 2.0, 2.0)],
            ..Default::default()
        };
        assert!(suggest(&covered, Vec::new()).is_empty());

        let two_short = LaborAllocation {
            last_build_toe: vec![
                build_toe(herd("boar"), CROOK, 2.0, 0.0),
                build_toe(herd("deer"), CROOK, 1.0, 0.0),
            ],
            ..Default::default()
        };
        let ranked = suggest(&two_short, Vec::new());
        assert_eq!(ranked.len(), 1);
        assert_eq!(ranked[0].count, 3, "2 + 1");
        assert_eq!(ranked[0].sources.len(), 2, "both builds are named");
    }

    /// **A NON-BUILD SHORTAGE OUTRANKS EVERY BUILD ONE** even when a build has more people going
    /// without; the build-only items then rank by the builders going without.
    #[test]
    fn non_build_shortages_rank_above_build_ones() {
        let (recipes, equipment) = configs();
        let lines = [
            line(
                SupplySource::Build {
                    source: BuildSource::Patch(PATCH),
                },
                HOES,
                9.0,
                0.0,
            ),
            line(SupplySource::Pool(KitJob::Roadwork), CROOK, 5.0, 0.0),
            line(take("deer"), SPEARS, 1.0, 0.0),
        ];
        let ranked =
            craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default());
        let order: Vec<&str> = ranked.iter().map(|s| s.item.as_str()).collect();
        assert_eq!(
            order,
            vec![CROOK, SPEARS, HOES],
            "the non-build shortages rank by people without, then the build-only item, even though \
             that build is 9 short"
        );
    }

    /// **AN ITEM SHORT NOW AND FOR A DECLARED BUILD IS ONE SUGGESTION**: the total count, ranked with
    /// the non-build shortages (ahead of a build-only item).
    #[test]
    fn an_item_short_at_a_site_and_a_build_is_one_suggestion_at_its_earliest_rank() {
        let allocation = LaborAllocation {
            last_keeping_issued: vec![crate::components::KeepingIssue {
                source: BuildSource::Patch(PATCH),
                item: HOES.to_string(),
                units: 0.0,
                required: 1.0,
            }],
            last_build_toe: vec![
                build_toe(BuildSource::Patch(UVec2::new(8, 8)), HOES, 2.0, 0.0),
                build_toe(herd("boar"), CROOK, 3.0, 0.0),
            ],
            ..Default::default()
        };
        let ranked = suggest(&allocation, Vec::new());
        let order: Vec<(&str, u32)> = ranked.iter().map(|s| (s.item.as_str(), s.count)).collect();
        assert_eq!(
            order,
            vec![(HOES, 3), (CROOK, 3)],
            "hoes: 1 at the site + 2 for the build = one suggestion of 3, ahead of the build-only \
             crooks even though the crooks have more people without"
        );
        assert_eq!(
            ranked[0].sources.len(),
            2,
            "both lines ride the one suggestion"
        );
    }

    // ---- KitNeed (#780) ------------------------------------------------------------------

    const STALKING_KIT: &str = "big_game";
    const SLED: &str = "sled";
    const HUNTERS: u32 = 6;

    fn extract(tile: UVec2) -> SupplySource {
        SupplySource::Take {
            job: "extract",
            source: Some(BuildSource::Deposit {
                tile,
                material: "wood".to_string(),
            }),
            kit: "woodcutting".to_string(),
        }
    }

    /// A band of six hunters.
    fn hunting_band() -> LaborAllocation {
        let mut allocation = LaborAllocation::default();
        allocation.set_assignment(
            LaborTarget::Hunt {
                fauna_id: "deer".to_string(),
                floor: 0.5,
                move_with_herd: false,
                leave_kill: false,
            },
            HUNTERS,
            HUNTERS,
            None,
        );
        allocation
    }

    /// A ledger holding `count` live units of `item`.
    fn holding(equipment: &EquipmentConfig, items: &[(&str, u32)]) -> BandEquipment {
        let mut wear = BandEquipment::default();
        for (item, count) in items {
            let tier = equipment.item(item).expect("a shipped item").default_tier();
            wear.stock(item, *count, &tier.id, None);
        }
        wear
    }

    fn stalking(needs: &[KitNeed]) -> &KitNeed {
        needs
            .iter()
            .find(|need| need.kit_id == STALKING_KIT)
            .expect("the stalking kit is orderable")
    }

    fn item_of<'a>(need: &'a KitNeed, item: &str) -> &'a KitNeedItem {
        need.items
            .iter()
            .find(|row| row.item == item)
            .expect("the kit uses the item")
    }

    /// **A sled in a woodcutter's hands does not equip a hunter.** Six hunters, six spears, one sled
    /// used by the hunters and one held by a woodcutter: the stalking kit's spears are all six, its
    /// sled count is the hunters' one - the woodcutter's is another job's.
    #[test]
    fn another_jobs_unit_never_counts_towards_a_kit() {
        let (recipes, equipment) = configs();
        let wear = holding(&equipment, &[(SPEARS, 6), (SLED, 2)]);
        let lines = [
            line(take("deer"), SPEARS, 6.0, 6.0),
            line(take("deer"), SLED, 1.0, 1.0),
            line(extract(PATCH), SLED, 1.0, 1.0),
        ];
        let needs = band_kit_needs(
            &hunting_band(),
            &lines,
            None,
            None,
            &recipes,
            &equipment,
            &wear,
        );
        let kit = stalking(&needs);
        assert_eq!(kit.people, HUNTERS, "the hunters are the kit's people");
        assert_eq!(
            item_of(kit, SPEARS).have,
            6,
            "six spears issued to the six hunters"
        );
        assert_eq!(
            item_of(kit, SLED).have,
            1,
            "the woodcutter's sled is not the hunters' (and no unit is spare)"
        );
        assert_eq!(
            item_of(kit, SLED).workers_per_unit,
            equipment.item(SLED).unwrap().workers_per_unit
        );
    }

    /// **A spare unit nobody holds counts; a declared build's forecast line never counts as held.**
    #[test]
    fn a_spare_unit_counts_and_a_queued_build_line_does_not() {
        let (recipes, equipment) = configs();
        let wear = holding(&equipment, &[(SLED, 3)]);
        let lines = [
            line(take("deer"), SLED, 1.0, 1.0),
            line(extract(PATCH), SLED, 1.0, 1.0),
            line(
                SupplySource::Build {
                    source: BuildSource::Patch(PATCH),
                },
                SLED,
                1.0,
                1.0,
            ),
        ];
        let needs = band_kit_needs(
            &hunting_band(),
            &lines,
            None,
            None,
            &recipes,
            &equipment,
            &wear,
        );
        // Three live sleds, all three spoken for (hunt, extract, the declared build's forecast).
        assert_eq!(item_of(stalking(&needs), SLED).have, 1);

        let spare = holding(&equipment, &[(SLED, 4)]);
        let needs = band_kit_needs(
            &hunting_band(),
            &lines,
            None,
            None,
            &recipes,
            &equipment,
            &spare,
        );
        assert_eq!(
            item_of(stalking(&needs), SLED).have,
            2,
            "the hunters' one plus the one spare sled"
        );
    }

    /// **`queued` is the one `queued_units` the suggestions net by, and `none` is not orderable.**
    #[test]
    fn queued_is_the_benchs_owed_units_and_the_empty_kit_is_not_listed() {
        let (recipes, equipment) = configs();
        let mut bench = BandBench::default();
        bench.enqueue(SLED_RECIPE, 3);
        let needs = band_kit_needs(
            &hunting_band(),
            &[],
            None,
            Some(&bench),
            &recipes,
            &equipment,
            &BandEquipment::default(),
        );
        assert_eq!(item_of(stalking(&needs), SLED).queued, 3);
        assert!(
            needs.iter().all(|need| need.kit_id != "none"),
            "a kit that carries nothing is not orderable"
        );
    }

    // ----- bench tools that pay for themselves -----

    const FRAME: &str = "tanning_frame";
    const FRAME_RECIPE: &str = "tanning_frame";

    /// Run the bench-tool rule over `suggestions` for a band with `bench` and `wear`.
    fn with_bench_tools(
        mut suggestions: Vec<CraftSuggestion>,
        bench: &BandBench,
        wear: &BandEquipment,
    ) -> Vec<CraftSuggestion> {
        let (recipes, equipment) = configs();
        let materials = MaterialsConfig::builtin();
        bench_tool_suggestions(
            &mut suggestions,
            &BenchToolInputs {
                bench: Some(bench),
                wear,
                recipes: &recipes,
                equipment: &equipment,
                materials: &materials,
                offers: None,
            },
        );
        suggestions
    }

    fn frame_of(suggestions: &[CraftSuggestion]) -> Option<&CraftSuggestion> {
        suggestions.iter().find(|s| s.item == FRAME)
    }

    fn sleds_queued(count: u32) -> BandBench {
        let mut bench = BandBench::default();
        bench.enqueue(SLED_RECIPE, count);
        bench
    }

    /// **S > C suggests**, and carries both numbers and the `bench` source naming the material. The
    /// frame bounds hide (bare 0.5, frame 2.0) and is itself made at the fibre bare rate: three sleds
    /// are 24 work, `24 x (2 - 0.5) = 36` turns saved against `12 / 0.5 = 24` to build.
    #[test]
    fn a_tool_whose_turns_saved_exceed_its_cost_is_suggested() {
        let out = with_bench_tools(vec![], &sleds_queued(3), &BandEquipment::default());
        let frame = frame_of(&out).expect("the frame pays for itself on three sleds");
        assert_eq!(frame.count, 1);
        assert!((frame.bench_turns_saved - 36.0).abs() < 1e-3, "{frame:?}");
        assert!((frame.bench_build_turns - 24.0).abs() < 1e-3, "{frame:?}");
        assert!(matches!(
            &frame.sources[..],
            [SuggestionSourceLine { source: SupplySource::Bench { craft }, .. }] if craft == "tanning"
        ));
    }

    /// **S <= C does not**, including the exact tie: one sled saves 12, two save exactly the 24 the
    /// frame costs.
    #[test]
    fn a_tool_that_does_not_pay_for_itself_is_not_suggested() {
        for sleds in [1, 2] {
            let out = with_bench_tools(vec![], &sleds_queued(sleds), &BandEquipment::default());
            assert!(frame_of(&out).is_none(), "{sleds} sled(s): {out:?}");
        }
        let out = with_bench_tools(vec![], &BandBench::default(), &BandEquipment::default());
        assert!(out.is_empty(), "no work lined up, no tool");
    }

    /// **Suggested work counts like queued work**: one queued sled plus a suggested sled-and-a-bit
    /// crosses the line that the queue alone does not.
    #[test]
    fn suggested_work_on_the_material_counts_beside_the_queue() {
        let (recipes, equipment) = configs();
        let lines = [line(take("deer"), "sled", 3.0, 0.0)];
        let suggestions =
            craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default());
        assert_eq!(suggestions[0].count, 3);
        let out = with_bench_tools(
            suggestions,
            &BandBench::default(),
            &BandEquipment::default(),
        );
        assert!(
            frame_of(&out).is_some(),
            "three suggested sleds are three sleds' work"
        );
        let one = craft_suggestions(
            &[line(take("deer"), "sled", 1.0, 0.0)],
            None,
            &recipes,
            &equipment,
            &PurposeTiers::default(),
        );
        let out = with_bench_tools(one, &BandBench::default(), &BandEquipment::default());
        assert!(frame_of(&out).is_none(), "control: one sled does not");
    }

    /// **A band holding a live tool gets none**, and one that has the tool queued (or parked) gets
    /// none either - paired with the plain case that does suggest.
    #[test]
    fn a_held_or_queued_tool_is_not_suggested_again() {
        let (_, equipment) = configs();
        let held = holding(&equipment, &[(FRAME, 1)]);
        let out = with_bench_tools(vec![], &sleds_queued(3), &held);
        assert!(frame_of(&out).is_none(), "a live frame: nothing to buy");

        let mut queued = sleds_queued(3);
        queued.enqueue(FRAME_RECIPE, 1);
        let out = with_bench_tools(vec![], &queued, &BandEquipment::default());
        assert!(frame_of(&out).is_none(), "already on the queue");

        let out = with_bench_tools(vec![], &sleds_queued(3), &BandEquipment::default());
        assert!(frame_of(&out).is_some(), "control: neither held nor queued");
    }

    /// **Placement: directly ahead of the highest-ranked suggestion reading the material** (the sled
    /// reads hide), behind one that reads another material (spears read bone) - and at the end when
    /// the work is all queued.
    #[test]
    fn the_tool_sits_ahead_of_the_first_suggestion_reading_its_material() {
        let (recipes, equipment) = configs();
        let lines = [
            line(take("deer"), SPEARS, 3.0, 0.0),
            line(take("deer"), "sled", 1.0, 0.0),
        ];
        let suggestions =
            craft_suggestions(&lines, None, &recipes, &equipment, &PurposeTiers::default());
        let order: Vec<&str> = suggestions.iter().map(|s| s.item.as_str()).collect();
        assert_eq!(
            order,
            vec![SPEARS, "sled"],
            "premise: spears outrank the sled"
        );
        let out = with_bench_tools(suggestions, &sleds_queued(2), &BandEquipment::default());
        // The bone awl (bone is what spears read) pays for itself on the same list and sits ahead
        // of the spears, which is the same rule applied to its own material.
        let order: Vec<&str> = out.iter().map(|s| s.item.as_str()).collect();
        assert_eq!(order, vec!["bone_awl", SPEARS, FRAME, "sled"]);

        let queue_only = with_bench_tools(vec![], &sleds_queued(3), &BandEquipment::default());
        assert_eq!(
            queue_only.len(),
            1,
            "queue-only work: the tool ends the list"
        );
    }

    /// **A neighbour's request is one more consumer short of the item** (part F): it is a suggestion with an `Asked` line,
    /// held against what the band has beyond its own hands, ranked after the band's own at the same rank, and a band
    /// nobody asked sees exactly the list it saw before.
    #[test]
    fn a_neighbours_request_is_an_asked_line_and_no_request_changes_nothing() {
        let (recipes, equipment) = (RecipesConfig::builtin(), EquipmentConfig::builtin());
        let tiers = crate::logistics_config::LogisticsConfig::builtin().purpose_tiers;
        let own = vec![line(take("deer"), SPEARS, 3.0, 0.0)];
        let run = |asked: &[AskedLine]| {
            suggestions_over(
                &[own.as_slice()],
                None,
                &recipes,
                &equipment,
                &BTreeMap::new(),
                &tiers,
                &BTreeMap::new(),
                asked,
            )
        };
        let baseline = craft_suggestions(&own, None, &recipes, &equipment, &tiers);
        assert_eq!(run(&[]), baseline, "no request: the list is untouched");
        let mut brief = crate::logistics::BenchBrief::default();
        brief.hands.insert(CLUBS.to_string(), 2);
        brief.keep.insert(CLUBS.to_string(), 2);
        brief.make_for.push(crate::logistics::MakeRequest {
            for_band: BandId(7),
            item: CLUBS.to_string(),
            units: 4,
            people_without: 8.0,
            purpose: Purpose::WorkGear,
            accepted: true,
        });
        // Holding 3 clubs with 2 kept for its own people, the band has 1 beyond them.
        let asked = asked_lines(&brief, |_| 3);
        assert_eq!(asked[0].filled, 1);
        let out = run(&asked);
        let clubs = out
            .iter()
            .find(|s| s.item == CLUBS)
            .expect("the request is suggested");
        assert_eq!(
            clubs.count, 3,
            "4 asked less the 1 already held beyond its hands"
        );
        assert!(matches!(
            clubs.sources[..],
            [SuggestionSourceLine {
                source: SupplySource::Asked {
                    band: BandId(7),
                    ..
                },
                ..
            }]
        ));
        assert!(
            out.iter().any(|s| s.item == SPEARS),
            "the band's own going without is still there"
        );
    }

    /// **A unit between `hands` and `keep` is not the asker's** (fix 1): the delivery gives down to `keep`, so a unit the band
    /// holds that is still inside `keep` (hands + breaking) is neither delivered nor counted as filled.
    #[test]
    fn a_unit_inside_keep_is_not_counted_as_held_for_the_asker() {
        let mut brief = crate::logistics::BenchBrief::default();
        brief.hands.insert(CLUBS.to_string(), 2);
        brief.keep.insert(CLUBS.to_string(), 3);
        brief.make_for.push(crate::logistics::MakeRequest {
            for_band: BandId(7),
            item: CLUBS.to_string(),
            units: 4,
            people_without: 8.0,
            purpose: Purpose::WorkGear,
            accepted: true,
        });
        assert_eq!(asked_lines(&brief, |_| 3)[0].filled, 0, "3 held, 3 kept");
        assert_eq!(asked_lines(&brief, |_| 4)[0].filled, 1, "one beyond keep");
    }

    /// **Own before only-asked, then people** (fix 3): a neighbour's 8 people never outrank the band's own 2 at one tier.
    #[test]
    fn an_only_asked_suggestion_ranks_behind_the_bands_own_whatever_the_people() {
        let (recipes, equipment) = (RecipesConfig::builtin(), EquipmentConfig::builtin());
        let tiers = crate::logistics_config::LogisticsConfig::builtin().purpose_tiers;
        let own = vec![line(take("deer"), SPEARS, 0.5, 0.0)];
        let asked = [AskedLine {
            band: BandId(7),
            item: CLUBS.to_string(),
            units: 4,
            filled: 0,
            people_without: 8.0,
            purpose: Purpose::WorkGear,
        }];
        let out = suggestions_over(
            &[own.as_slice()],
            None,
            &recipes,
            &equipment,
            &BTreeMap::new(),
            &tiers,
            &BTreeMap::new(),
            &asked,
        );
        let at = |item: &str| out.iter().position(|s| s.item == item).unwrap();
        assert!(at(SPEARS) < at(CLUBS), "{out:?}");
    }

    /// **On a Neighbour order every unit is an asker's** (fix 5): the band's own demand takes no places on it.
    #[test]
    fn a_neighbour_order_serves_only_askers_whatever_the_bands_own_demand() {
        let recipes = RecipesConfig::builtin();
        let mut bench = BandBench::default();
        bench.enqueue(CLUBS_RECIPE, 3);
        bench.orders[0].purpose = crate::components::ChiefOrderPurpose::Neighbour;
        let demands = BTreeMap::from([(
            CLUBS.to_string(),
            TribeDemand {
                total: 2.0,
                tribe: 0.0,
            },
        )]);
        let request = crate::logistics::MakeRequest {
            for_band: BandId(7),
            item: CLUBS.to_string(),
            units: 3,
            people_without: 1.0,
            purpose: Purpose::WorkGear,
            accepted: true,
        };
        let served = bench_orders_for_askers(&bench, &recipes, &demands, &[request]);
        assert_eq!(served, vec![vec![(BandId(7), 3)]]);
    }

    /// **The order's units are shared out own demand first, then the tribe's, then the askers in request order.**
    #[test]
    fn an_orders_units_are_served_to_askers_after_the_bands_own() {
        let recipes = RecipesConfig::builtin();
        let mut bench = BandBench::default();
        bench.enqueue(CLUBS_RECIPE, 5);
        let demands = BTreeMap::from([(
            CLUBS.to_string(),
            TribeDemand {
                total: 2.0,
                tribe: 0.0,
            },
        )]);
        let ask = |band, units| crate::logistics::MakeRequest {
            for_band: BandId(band),
            item: CLUBS.to_string(),
            units,
            people_without: 1.0,
            purpose: Purpose::WorkGear,
            accepted: true,
        };
        let served = bench_orders_for_askers(&bench, &recipes, &demands, &[ask(7, 2), ask(8, 5)]);
        assert_eq!(
            served,
            vec![vec![(BandId(7), 2), (BandId(8), 1)]],
            "2 for the band itself, then 2 for the first asker, the last unit for the second"
        );
    }
}
