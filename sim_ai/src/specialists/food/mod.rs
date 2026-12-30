//! **`Food`** — the food loop (`docs/plan_ai_driver.md` §4). Owns `runway_turns`; alarms
//! `FoodShort` when the minimum own-band runway is below the profile's `food.runway_floor_turns`.
//!
//! Eight rules ([`rules`]), each a pure function of one band, the view, the plan's goals and the
//! memory, each producing at most one proposal per band whose `reason` names the rule and its
//! subject — the §4 table, as shipped, in `propose` order:
//!
//! - *negative income* — income below consumption, or idle hands, reassigns to the sources with
//!   the highest take per crew; a row that is overused, dead, or no crew is useful on is the row
//!   emptied first.
//! - *feed while moving* — a band with a move in force works what will fall *outside* its new
//!   range before it leaves; never a freshly split band, which must not strip the parent's ground.
//! - *split to feed* — after reassignment the band is still short and a smaller band could work a
//!   site just out of reach: split toward it, and walk the child there when it appears.
//! - *spare hands into hunts* — income at or near the goal puts the surplus onto a herd, which is
//!   what opens penning.
//! - *hold the ground* — an owned patch whose standing upkeep reads short has its own forage row
//!   raised by the hands its keeping is missing (`upkeepWorkersNeeded − upkeepHands`): a site's crew
//!   keeps it first and gathers with the rest. On a completed rung it is a standing bill.
//! - *upgrade the ground* — the rung known and a worked patch below it: declare the climb and
//!   staff the builders, priced by the projection ledger ([`ledger`]).
//! - *make room for the build* — a band with a climb in flight that holds its reserve (its steady
//!   income projected over the horizon ends at or above the runway goal) places no free hand on food (rules 1, 3 and 4 are silent) and, while
//!   the build reads under its builder cap, pauses its lowest-paying forage row other than the
//!   build's own (floor 1.0: the row keeps its keepers, the build gets the rest); every paused row
//!   harvests again once the build stands or the band no longer holds its reserve.
//! - *draw down to survive* — the plan in force troughs at or below zero: lower a worked forage
//!   row's harvest floor to the highest that survives, and put it back to Best once the runway
//!   clears.
//!
//! **The goal gap is the score.** Every rule projects the band's book under its change and scores
//! the progress that projection makes toward the plan's goals ([`ledger::goal_progress`]) — the
//! arbiter then weighs it by the plan's priority, so it ranks by goal gap closed, and a rule that needs a goal
//! and is handed none (the pass-through plan) proposes nothing.
//!
//! **Sources are ranked by the crew's expected take, not the per-worker rate** ([`sources`]). A
//! patch: the frame's `per_worker_yield` is a rate; what a crew of `n` takes is `min(n × rate,
//! ceiling)`, and the ceiling is composed from terms on the wire — `biomass ×
//! provisions_per_biomass`, the take at a zero escapement floor (`ForagePatchState::per_worker_yield`
//! docs). The sim's default floor is not published, so this is an upper bound; a herd of a few
//! animals still ranks below a stand the whole band can gather, which is the failure a per-worker
//! ranking walked into. A herd: **the sim's own crew-take curve** ([`crate::oracle`]), asked
//! through the link and cached in `SeatMemory` — its `per_worker_yield` on the wire is the kit's
//! carry, not a kill rate, and a herd the sim has not answered for is not a source.
//!
//! Every assignment is `assign_labor` with the kit left to the frame's default (`None` means the
//! job's default on the wire) — a specialist names no number the sim already owns. The floor is
//! the default too, except where *draw down to survive* states one, and a rule re-issuing a worked
//! row carries that row's floor ([`Food::assign`]).

pub mod ledger;
mod rules;
mod sources;

pub(crate) use rules::{Climb, NoSplit, ParentOutlook, SplitOption, HOE_BUILD_WORK_PER_WORKER};

use sim_runtime::{
    CommandPayload, HerdTelemetryState, LaborAssignmentState, PopulationCohortState,
    FIXED_POINT_SCALE, FOOD_CARGO_KEY,
};
use tracing::debug;

use super::{Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_FOOD};
use crate::geometry::Tile;
use crate::ground::GroundReadings;
use crate::orchestrator::{Alarm, AlarmKind, Plan};
use crate::profile::FoodFloors;
use crate::view::{band_tile, row_key, SeatMemory, SeatView, WORKED_DEAD_AT_ONCE};
use ledger::{Book, Reassignment, BEST_FLOOR};

/// **THE BAND'S STEADY FOOD INCOME** - every row's [`eaten_realized`] summed: the long-run average
/// of what its rows take and the band can eat. `food_income` is what landed THIS turn, and a hunt
/// row lands in lumps (nothing on a wait turn, a whole animal on a kill turn), so a reading of the
/// band's earning that rests on it flickers from turn to turn. The one place the sum is stated.
pub(crate) fn steady_income(band: &PopulationCohortState) -> f32 {
    band.labor_assignments.iter().map(eaten_realized).sum()
}

/// **Is the band's food income below its need?** The trigger of the income search (*negative
/// income*), and the reading a store order must not pass: the one place it is stated. It compares
/// the band's [`steady_income`] with `food_need`, never the turn's landing, so one lean hunt turn
/// is not a band earning less than it eats.
pub(crate) fn income_below_need(band: &PopulationCohortState) -> bool {
    steady_income(band) < band.food_need
}

/// The food in `band`'s larder: `stores[FOOD_CARGO_KEY]`, the wire's fixed-point divided out as
/// the scoreboard does.
pub(crate) fn food_on_hand(band: &PopulationCohortState) -> f32 {
    let raw: i64 = band
        .stores
        .iter()
        .filter(|store| store.item == FOOD_CARGO_KEY)
        .map(|store| store.quantity)
        .sum();
    raw as f32 / FIXED_POINT_SCALE as f32
}

/// **Is the band short of food?** The reading the `FoodShort` alarm and the storage rule share,
/// and `Craft` too: the band's runway is below the profile's `food.runway_floor_turns`.
pub(crate) fn short_of_food(band: &PopulationCohortState, runway_floor_turns: f32) -> bool {
    band.turns_of_food < runway_floor_turns
}

pub(crate) use sources::{
    barred_by_warn_off, best_sustained_cluster_within, cluster_sites, cluster_take,
    cluster_take_sustained, eaten_realized, foreign_band_at, herd_kit_id, herd_streams,
    honest_ceiling, is_food_site, is_walkable, kit_units_held, patch_per_worker_yield,
    source_closed_to, sustained_hands, workable_patch_at, ClusterTake, HerdStream, IsDead,
    SourceKey, PATCH_FIRST_FOOD_TURNS,
};
use sources::{hunting_kits_held, Source};

/// The `assign_labor` roles this specialist staffs — the `kind` vocabulary of
/// `LaborAssignmentState` (`sim_runtime/src/command_text.rs`).
pub const ROLE_FORAGE: &str = "forage";
/// Also the kit job a herd is worked under — `KitOptionState::jobs` names the verbs by the same
/// words as the labor roles (*"any of `"hunt"`, `"forage"`, `"scout"`, `"warrior"`"*).
pub const ROLE_HUNT: &str = "hunt";
/// **NO MAX** on a staffed row's `assign_labor` (#871): the count is the player's cap and `0` means the
/// sim staffs as many hands as help. The AI never caps a forage or hunt row.
pub(crate) const NO_MAX: u32 = 0;

/// The intent kinds, one per rule (*split to feed* has two: the split, then the child's settle).
pub const INTENT_ASSIGN: &str = "assign";
pub const INTENT_FEED_MOVE: &str = "feed_move";
pub const INTENT_SPLIT: &str = "split";
pub const INTENT_SETTLE: &str = "settle";
/// The intent of ordering a storage build (a drying rack, a pit) that saves spoiling food.
pub const INTENT_STORAGE: &str = "storage";
/// The intent of stopping the keeping of a store that has become a loss.
pub const INTENT_DROP_STORE: &str = "drop_store";
/// The intent of answering a chief's build proposal (approve or "Not now").
pub const INTENT_PROPOSAL: &str = "proposal";
/// The intent of approving the tribe leader's storage proposal for this band.
pub const INTENT_TRIBE_STORE: &str = "tribe_store";
pub const INTENT_HUNT: &str = "hunt";
pub const INTENT_UPGRADE: &str = "upgrade";
pub const INTENT_DRAWDOWN: &str = "drawdown";
pub const INTENT_HOLD: &str = "hold";
pub const INTENT_ROOM: &str = "room";

pub struct Food {
    faction: u32,
    floors: FoodFloors,
}

impl Food {
    pub fn new(faction: u32, floors: FoodFloors) -> Self {
        Self { faction, floors }
    }

    /// Whether `band`'s row on `key` is **dead**: its window has run and it realized under
    /// `poor_yield_fraction` of what it was forecast over it (`Realized::dead_under` in
    /// `view.rs` — the window is the turns one kill takes at the row's crew,
    /// `food.dead_row_turns` on a patch) — or the sim
    /// has said no crew is useful on it (`WORKED_DEAD_AT_ONCE`).
    ///
    /// ⛔ **A dead patch is dead while it stands at its floor.** A patch pays nothing for a turn
    /// when it has been stripped to the Best floor and its regrowth is a hair — the frame's own
    /// word, `biomass ≤ BEST_FLOOR × carrying_capacity` — and that is what the verdict says;
    /// once the stand has regrown above the floor there is food to take again and the record no
    /// longer condemns it. Kept for good, the verdict blacklisted every stripped patch in reach
    /// one by one (seed 50: 60,9 at t7 and t9), rule 1 fell silent from t14 to t45 with income
    /// under consumption, and the band starved from a larder of 54. A herd's verdict stands as
    /// long as its record does: its forecast is the curve, not the stand.
    fn is_dead(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
        key: &SourceKey,
    ) -> bool {
        let poor = memory
            .realized(&key.row_key(band.band_id))
            .is_some_and(|realized| realized.dead_under(self.floors.poor_yield_fraction));
        match key {
            SourceKey::Patch(tile) => {
                poor && view
                    .patch_at(*tile)
                    .is_none_or(|patch| patch.biomass <= BEST_FLOOR * patch.carrying_capacity)
            }
            SourceKey::Herd(_) => poor,
        }
    }

    /// The row's accounting for a reason (`took R of E expected over W turns`), when the band
    /// has a record of it.
    fn accounting(memory: &SeatMemory, band: &PopulationCohortState, key: &SourceKey) -> String {
        memory
            .realized(&key.row_key(band.band_id))
            .map(|realized| realized.accounting())
            .unwrap_or_default()
    }

    /// The rate to rank a **patch** under `key` on: what the band realized **on that source**;
    /// else what the seat has realized across that web; else `forecast`. **A herd is ranked on
    /// the sim's crew-take curve, never on what it realized** — a hunt pays in whole animals, so
    /// a zero turn is a turn before the kill, not a rate — and this answers `forecast` for one.
    ///
    /// ⛔ **The web's prior may weigh a source down, never veto it.** `best_source` drops anything a
    /// crew would take nothing from, so a prior of `0.0` would strike out every source of its kind —
    /// one species' bad turn condemning the whole web, permanently, since the mean does not decay.
    /// A prior that is not positive therefore says nothing, and the source falls back to its own
    /// forecast. (A row nobody was useful on no longer reaches the prior at all: it is not folded in
    /// as a measurement, [`SeatMemory::observe`].)
    pub(crate) fn rate(
        memory: &SeatMemory,
        band: &PopulationCohortState,
        key: &SourceKey,
        forecast: f32,
    ) -> f32 {
        if matches!(key, SourceKey::Herd(_)) {
            return forecast;
        }
        memory
            .realized(&key.row_key(band.band_id))
            .and_then(|realized| realized.per_worker)
            .or_else(|| {
                memory
                    .realized_for_kind(key.role())
                    .filter(|prior| *prior > 0.0)
            })
            .unwrap_or(forecast)
    }

    /// **What a worked `row` pays this band per worker today** — the income a hand leaving it
    /// costs, and the figure a row is "lowest" by. A **patch** row: the frame's own
    /// `actual_yield` over the crew. A **hunt** row pays in whole animals, so its turn's take is
    /// not a rate: while its window runs (`worked_turns < window`, [`crate::view::Realized`]) it
    /// is priced at its forecast — the curve's likely at its crew, per hand — and once the window
    /// has run at what it realized over it (`realized_sum / worked_turns`, per hand); a row
    /// nobody was useful on (`WORKED_DEAD_AT_ONCE`), or one with no curve, at its `actual_yield`
    /// like a patch. Not [`Food::rate`], which is what a *next* assignment is expected to take.
    /// Priced per turn, seed 54's one hunter read as the lowest row on every zero turn and was
    /// bounced onto a full patch and back every other turn from t26 to t45, each bounce the
    /// band's one order, so the upgrade it should have made was `conflict` for twenty turns.
    fn row_rate(
        memory: &SeatMemory,
        band: &PopulationCohortState,
        row: &LaborAssignmentState,
    ) -> f32 {
        if row.workers == 0 {
            return 0.0;
        }
        let crew = row.workers as f32;
        if row.kind == ROLE_HUNT {
            let record = memory.realized(&Self::row_key_of(band.band_id, row));
            let curve = memory.crew_take(band.band_id, &row.fauna_id);
            if let (Some(record), Some(curve)) = (record, curve) {
                if record.worked_turns != WORKED_DEAD_AT_ONCE && record.window > 0 {
                    return if record.worked_turns < record.window {
                        curve.likely(row.workers) / crew
                    } else {
                        record.realized_sum / record.worked_turns as f32 / crew
                    };
                }
            }
        }
        row.actual_yield / crew
    }

    /// The sources within `band`'s reach that the seat has discovered and has not found dead.
    fn reachable_sources(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
    ) -> Vec<Source> {
        let grid = view.grid();
        let here = band_tile(band);
        let mut sources: Vec<Source> = view
            .snapshot
            .forage_patches
            .iter()
            .filter(|patch| patch.per_worker_yield > 0.0)
            .filter(|patch| {
                let tile = Tile::new(patch.x, patch.y);
                view.is_discovered(tile)
                    && is_food_site(view, tile)
                    && grid.distance(here, tile) <= band.work_range
                    && !sources::source_closed_to(view, band, &SourceKey::Patch(tile))
            })
            .map(|patch| Source {
                key: SourceKey::Patch(Tile::new(patch.x, patch.y)),
                tile: Tile::new(patch.x, patch.y),
                per_worker_yield: patch_per_worker_yield(memory, band, patch),
                ceiling: honest_ceiling(patch),
                crew_cap: None,
                curve: None,
                eat_cap: sources::NO_EAT_CAP,
                realization: sources::NO_RECORD_YET,
            })
            .filter(|source| !self.is_dead(view, memory, band, &source.key))
            .collect();
        // A herd is a source only for a band holding a unit of the kit that herd is hunted
        // under ([`herd_kit_id`], [`kit_units_held`]) **and only once the sim has answered for
        // it**: a herd's forecast is the crew-take curve in memory (`SeatMemory::crew_take`),
        // never the row's `per_worker_yield` - that is the kit's carry (0.8 on every herd in
        // view), and ranked on it five hunters read 4.0 a turn off a boar that paid 0.24 (seed
        // 54). No curve, no source, this turn. **The crew it credits is the curve's plateau**:
        // the sim prices each crew size from its own share of the band's gear, the units other
        // rows hold already netted (`HuntCrewCurveInputs::other_rows`), and the unarmed hands
        // the quarry lets beat for the armed ones are in its rows. The seat never re-caps that
        // crew by the kit units held - that capped a beater's hand at nothing, so a 4-hand
        // band with 3 spears priced a boar at 3 hands while the sim staffs and takes with 4.
        let kits_held = hunting_kits_held(view, band);
        let committed_elsewhere = |herd: &HerdTelemetryState, kit: &str| -> u32 {
            sources::committed_elsewhere(view, band, herd, kit)
        };
        sources.extend(
            view.snapshot
                .herds
                .iter()
                .filter(|herd| herd.huntable && herd.per_worker_yield > 0.0)
                .filter(|herd| {
                    grid.distance(here, Tile::new(herd.x, herd.y)) <= memory.hunt_reach(band)
                })
                .filter(|herd| {
                    !sources::source_closed_to(view, band, &SourceKey::Herd(herd.id.clone()))
                })
                .filter_map(|herd| {
                    let kit = herd_kit_id(view, herd);
                    let units = kit_units_held(view, band, kit)
                        .map(|units| units.saturating_sub(committed_elsewhere(herd, kit)));
                    if units == Some(0) {
                        return None;
                    }
                    let curve = memory.crew_take(band.band_id, &herd.id)?.clone();
                    let plateau = curve.plateau();
                    let key = SourceKey::Herd(herd.id.clone());
                    Some(Source {
                        per_worker_yield: curve.likely(1),
                        key,
                        tile: Tile::new(herd.x, herd.y),
                        ceiling: herd.biomass * herd.provisions_per_biomass,
                        crew_cap: Some(plateau),
                        curve: Some(curve),
                        eat_cap: sources::net_eat_rate(band, Some(&herd.id)),
                        realization: memory
                            .herd_realization(band.band_id, &herd.id)
                            .unwrap_or(sources::NO_RECORD_YET),
                    })
                })
                .filter(|source| !self.is_dead(view, memory, band, &source.key)),
        );
        debug!(
            band = band.band_id,
            at = ?here,
            work_range = band.work_range,
            hunt_reach = memory.hunt_reach(band),
            hunting_kits_held = kits_held,
            patches_in_frame = view.snapshot.forage_patches.len(),
            visibility_here = view.visibility(here),
            sources = ?sources
                .iter()
                .map(|source| (source.key.describe(), source.per_worker_yield, source.ceiling, source.crew_cap))
                .collect::<Vec<_>>(),
            rows = ?band
                .labor_assignments
                .iter()
                .map(|row| (row.kind.clone(), row.workers, row.actual_yield, row.sustainable_yield, row.hunt_useful_workers))
                .collect::<Vec<_>>(),
            "sources in reach"
        );
        sources
    }

    /// The source a crew of `hands` takes the most from, other than any in `except` (the rows
    /// the crew is leaving); none when nothing in reach would pay.
    fn best_source<'s>(
        sources: &'s [Source],
        hands: u32,
        except: &[SourceKey],
    ) -> Option<&'s Source> {
        sources
            .iter()
            .filter(|source| !except.contains(&source.key))
            .filter(|source| source.expected(hands) > 0.0)
            .max_by(|a, b| a.expected(hands).total_cmp(&b.expected(hands)))
    }

    /// **Ask for a source, and let the sim staff it** (#871). The forage and hunt rows are staffed by
    /// the sim from the row's floor, kit and priority, so the AI sends **no Max** (`0`): `workers`
    /// is the crew the rule PLANNED - the number its ledger projection priced - and is deliberately
    /// not on the wire. The sim's crew for the row reads back as the row's `workers` next frame.
    fn assign(
        &self,
        band: &PopulationCohortState,
        key: &SourceKey,
        _planned_workers: u32,
    ) -> CommandPayload {
        let workers = NO_MAX;
        let (role, target_x, target_y, fauna_id) = match key {
            SourceKey::Patch(tile) => (ROLE_FORAGE, Some(tile.x), Some(tile.y), None),
            SourceKey::Herd(id) => (ROLE_HUNT, None, None, Some(id.clone())),
        };
        // ⛔ **A WORKED ROW'S FLOOR RIDES ALONG.** `floor: None` is the wire default, Best — so a
        // rule re-issuing a row it is reducing or topping up would silently undo *draw down to
        // survive* (bench seed 23: the t32 upgrade's `assign_labor forage 47,5 2` put the row it
        // had drawn down at t31 back to Best, and t34 drew it down again). A row the band does
        // not work yet has no floor to keep and takes the default.
        let floor = band
            .labor_assignments
            .iter()
            .find(|row| SourceKey::of_row(row).as_ref() == Some(key))
            .map(|row| row.floor);
        self.assign_role(band, role, workers, target_x, target_y, fauna_id, floor)
    }

    /// Whether `command` opens, staffs or builds on a source barred by a promise or a hold
    /// ([`barred_by_warn_off`]); a stop or a release is never one.
    fn names_barred_source(view: &SeatView, faction: u32, command: &CommandPayload) -> bool {
        let key = match command {
            CommandPayload::AssignLabor {
                role,
                target_x: Some(x),
                target_y: Some(y),
                ..
            } if role == ROLE_FORAGE => SourceKey::Patch(Tile::new(*x, *y)),
            CommandPayload::AssignLabor {
                role,
                fauna_id: Some(id),
                ..
            } if role == ROLE_HUNT => SourceKey::Herd(id.clone()),
            CommandPayload::BuildRung {
                target_x: Some(x),
                target_y: Some(y),
                ..
            } => SourceKey::Patch(Tile::new(*x, *y)),
            CommandPayload::BuildRung {
                herd_id: Some(id), ..
            } => SourceKey::Herd(id.clone()),
            _ => return false,
        };
        barred_by_warn_off(view, faction, &key)
    }

    /// Whether the band already holds a row on `key` (staffed or not).
    fn holds_row(band: &PopulationCohortState, key: &SourceKey) -> bool {
        band.labor_assignments
            .iter()
            .any(|row| SourceKey::of_row(row).as_ref() == Some(key))
    }

    /// **Open a source the band does not work yet** (#871). An `assign_labor` with no Max onto a row
    /// the band already holds changes nothing - the sim staffs that row from the pool whatever the
    /// AI says - so only a NEW source is a command; for a held row this answers nothing and the hands
    /// simply stay in the pool for the sim to staff.
    fn open(
        &self,
        band: &PopulationCohortState,
        key: &SourceKey,
        planned_workers: u32,
    ) -> Option<CommandPayload> {
        (!Self::holds_row(band, key)).then(|| self.assign(band, key, planned_workers))
    }

    /// **Give a source up** (#871): a rule that empties a row stops it - `assign_labor … 0` is "no
    /// Max" now, never an unassign. A rule that only THINS a row (`left > 0`) sends nothing: the
    /// sim staffs every row from the pool the others leave, so there is no donor to reduce.
    fn release(
        &self,
        band: &PopulationCohortState,
        key: &SourceKey,
        left: u32,
    ) -> Option<CommandPayload> {
        if left > 0 {
            return None;
        }
        let (target_x, target_y, herd_id) = match key {
            SourceKey::Patch(tile) => (Some(tile.x), Some(tile.y), None),
            SourceKey::Herd(id) => (None, None, Some(id.clone())),
        };
        Some(CommandPayload::StopLabor {
            faction_id: self.faction,
            band_id: band.band_id,
            target_x,
            target_y,
            herd_id,
            material: None,
            branch: None,
            roadwork: false,
        })
    }

    /// `assign_labor` on a forage patch **at a stated harvest floor** — *draw down to survive*'s
    /// command; `None` is the wire default, Best.
    fn assign_at_floor(
        &self,
        band: &PopulationCohortState,
        tile: Tile,
        workers: u32,
        floor: Option<f32>,
    ) -> CommandPayload {
        self.assign_role(
            band,
            ROLE_FORAGE,
            workers,
            Some(tile.x),
            Some(tile.y),
            None,
            floor,
        )
    }

    /// `policy` is left `None`: the field is **retired** — *"a labor assignment carries a `floor`,
    /// not a stance … the server ignores it"* (`CommandPayload::AssignLabor::policy`); the balanced
    /// take is the sim's default floor, which `floor: None` selects — every rule but *draw down to
    /// survive* leaves it so.
    #[allow(clippy::too_many_arguments)]
    fn assign_role(
        &self,
        band: &PopulationCohortState,
        role: &str,
        workers: u32,
        target_x: Option<u32>,
        target_y: Option<u32>,
        fauna_id: Option<String>,
        floor: Option<f32>,
    ) -> CommandPayload {
        CommandPayload::AssignLabor {
            faction_id: self.faction,
            band_id: Some(band.band_id),
            role: role.to_owned(),
            // A forage or hunt row is staffed by the sim: no Max (#871). A band-wide role still
            // carries the player's (here the AI's) count.
            workers: if role == ROLE_FORAGE || role == ROLE_HUNT {
                NO_MAX
            } else {
                workers
            },
            target_x,
            target_y,
            fauna_id,
            policy: None,
            species: None,
            floor,
            kit_id: None,
            take_species: Vec::new(),
            move_with_herd: false,
            leave_kill: false,
        }
    }

    /// The memory key of `row` on `band_id` ([`row_key`]).
    fn row_key_of(band_id: u64, row: &LaborAssignmentState) -> String {
        row_key(
            band_id,
            &row.kind,
            row.target_x,
            row.target_y,
            &row.fauna_id,
        )
    }

    /// Workers already on `key`'s row, if the band works it.
    fn workers_on(band: &PopulationCohortState, key: &SourceKey) -> u32 {
        band.labor_assignments
            .iter()
            .find(|row| SourceKey::of_row(row).as_ref() == Some(key))
            .map_or(0, |row| row.workers)
    }

    /// **This specialist's slice of the plan**: the workers its share of the seat's working-age
    /// pool comes to this turn — the same arithmetic the arbiter charges, so a proposal sized to
    /// it is never `over_budget`. A specialist reads its budget, never the profile.
    fn budget_workers(&self, view: &SeatView, plan: &Plan) -> u32 {
        let pool: u32 = view
            .own_bands(self.faction)
            .map(|band| band.working_age)
            .sum();
        (plan.worker_share(SPECIALIST_FOOD) * pool as f32).floor() as u32
    }

    /// The band's food book off the frame: the larder ([`food_on_hand`]), its income and its
    /// consumption.
    fn book(band: &PopulationCohortState) -> Book {
        Book {
            stock: food_on_hand(band),
            income: band.food_income,
            // What the people MUST eat, never what they managed to: a band whose larder was short at
            // meal time eats less than it needs, and a book built on that reads a starving band as
            // breaking even.
            consumption: band.food_need,
        }
    }

    /// The alarm: the minimum own-band runway is below the floor.
    pub fn alarm(&self, view: &SeatView) -> Option<Alarm> {
        let short = view
            .own_bands(self.faction)
            .any(|band| band.turns_of_food < self.floors.runway_floor_turns);
        short.then_some(Alarm {
            specialist: SPECIALIST_FOOD,
            kind: AlarmKind::FoodShort,
            since_tick: view.tick(),
        })
    }
}

impl Specialist for Food {
    fn id(&self) -> SpecialistId {
        SPECIALIST_FOOD
    }

    /// The eight rules per own band, in the table's order. Each yields at most one proposal per
    /// band; the arbiter, ranking by goal gap closed, keeps every one whose claims — the labor
    /// rows it sets, the band's move, its split (`Cost::claimed`) — no higher-ranked proposal has
    /// taken. `ground` is the turn's land reading per band (`ground::read_all`); only the outfit's
    /// hoe estimate reads it — the rules do not consume it.
    fn propose(
        &mut self,
        view: &SeatView,
        plan: &Plan,
        memory: &SeatMemory,
        ground: &GroundReadings,
    ) -> Proposals {
        let mut out = Proposals {
            proposals: Vec::new(),
            alarm: self.alarm(view),
            demands: Vec::new(),
            searches: Vec::new(),
        };
        for band in view.own_bands(self.faction) {
            out.demands
                .extend(self.outfit_demands(view, memory, band, ground.get(&band.band_id)));
            // **The plan in force**: the band's book plus every change rules 1–5 propose this
            // turn, which is what *draw down to survive* projects.
            let (assign, carried, ended, fired) =
                self.assess_income_searched(view, plan, memory, band);
            out.searches.push(crate::specialists::IncomeSearch {
                band: band.band_id,
                fired,
                ended,
            });
            out.proposals.extend(assign);
            out.proposals.extend(self.settle(view, plan, memory, band));
            // *Hold the ground* comes before *upgrade the ground*: holding what the band has
            // beats declaring the next rung.
            let ruled: [Option<(Proposal, Reassignment)>; 6] = [
                self.feed_while_moving_change(view, plan, memory, band),
                self.split_to_feed_change(view, plan, memory, band, &carried),
                self.spare_hands_into_hunts_change(view, plan, memory, band, &carried),
                self.hold_the_ground_change(view, plan, memory, band, &carried),
                self.upgrade_the_ground_change(view, plan, memory, band, &carried),
                self.make_room_change(view, plan, memory, band),
            ];
            let mut in_force = vec![carried];
            for (proposal, change) in ruled.into_iter().flatten() {
                out.proposals.push(proposal);
                in_force.push(change);
            }
            out.proposals
                .extend(self.draw_down_to_survive(view, plan, memory, band, &in_force));
            out.proposals.extend(self.build_storage(memory, band));
            out.proposals.extend(self.answer_proposal(memory, band));
            out.proposals
                .extend(self.answer_tribe_proposal(memory, band));
            out.proposals
                .extend(self.drop_lossy_store(band, &view.snapshot));
        }
        // **No rule opens, restaffs or builds on a source this people promised to leave or that is
        // held against it** (`docs/plan_warn_off.md` §2, §3). The source lists already leave one
        // out; this is the belt for a rule that re-issues a row it already holds.
        out.proposals.retain(|proposal| {
            !proposal
                .commands
                .iter()
                .any(|command| Self::names_barred_source(view, self.faction, command))
        });
        out
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::orchestrator::{FoodGoals, Goals, GroundRung};
    use crate::profile::{AiProfiles, NO_MEMORY_DECAY};
    use crate::view::{VISIBILITY_ACTIVE, VISIBILITY_DISCOVERED};
    use sim_runtime::{
        BandKitTiersState, CohortStoreState, EquipmentBatchState, ForagePatchState,
        HerdTelemetryState, KitOptionState, MaterialDefState, WorldSnapshot,
    };

    pub const FACTION: u32 = 3;
    pub const BAND: u64 = 7001;
    pub const TICK: u64 = 41;
    /// The band stands here; the raster is 8×6, wrapped, everything discovered.
    pub const HERE: Tile = Tile::new(3, 2);
    pub const WORK_RANGE: u32 = 2;
    /// The shipped pace on foot, in hexes a turn (`movement_config.json` → `pace.on_foot`).
    pub const FIXTURE_PACE: f32 = 1.5;
    pub const NEAR_PATCH: Tile = Tile::new(4, 2);
    pub const RICH_PATCH: Tile = Tile::new(2, 3);
    pub const FAR_PATCH: Tile = Tile::new(7, 5);
    pub const HERD_ID: &str = "herd_9";
    pub const HERD_AT: Tile = Tile::new(5, 4);
    /// The band's book: fourteen turns in the larder at what thirty people eat, earning nothing
    /// yet — the runway the fixture's `turns_of_food` states.
    pub const CONSUMPTION: f32 = 6.0;
    pub const STOCK: f32 = 84.0;
    /// The turns a pending split waits for its child in these tests.
    pub const SETTLE: u32 = 3;
    /// The sim's split floors as the band echoes them (`expedition_config.json` → `settle`):
    /// the working-age the child must clear, and what the parent must keep.
    pub const FOUNDING_FLOOR: u32 = 4;
    pub const PARENT_FLOOR: u32 = 6;
    /// The roster's hunting kit and the weapon it carries (`equipment.json` → `big_game`); the
    /// fixture band's tier under it is a fresh spear's ([`hunting_kits_held`]), and it holds
    /// [`HUNT_KIT_UNITS`] of the weapon, so the herd is a source for a crew that size
    /// ([`kit_units_held`]).
    pub const HUNT_KIT: &str = "big_game";
    pub const HUNT_KIT_ITEM: &str = "spears";
    /// Spears enough for the whole band: the fixture's herd is bounded by its animals, not its
    /// gear, unless a test says otherwise.
    pub const HUNT_KIT_UNITS: u32 = 17;
    /// The roster's gathering kit — a kit whose items are not hunting gear.
    pub const FORAGE_KIT: &str = "gathering";
    /// The fixture's item load weight — the shipped `item_carry_weight`.
    pub const FIXTURE_CARRY_WEIGHT: f32 = 1.0;
    /// A 17-hand band's carry at an 8.0 pack — a fixture budget, not the shipped dial.
    pub const FIXTURE_BAND_CARRY: f32 = 136.0;
    pub const FORAGE_KIT_ITEM: &str = "baskets";
    /// The roster's item-less kit, offered on every job — the bare hand's reading.
    pub const BARE_KIT: &str = "none";
    /// The `creatures.json` `person` row's attack, which every kit resolves to with nothing live
    /// in it; and what a fresh spear grants (`PopulationCohortState::hunter_attack`'s two readings).
    pub const BARE_ATTACK: f32 = 1.0;
    pub const ARMED_ATTACK: f32 = 20.0;

    /// What `kit` grants the fixture band: `attack` and nothing else.
    pub fn kit_tier(kit: &str, attack: f32) -> BandKitTiersState {
        BandKitTiersState {
            kit_id: kit.to_owned(),
            attack,
            ..Default::default()
        }
    }

    /// The forager's `food.dead_row_turns`, the window a patch row is judged over.
    pub const PATCH_WINDOW: u32 = 4;

    pub fn memory() -> SeatMemory {
        SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW)
    }

    /// One animal of the fixture's herd is one food: a kill window of one turn at any crew
    /// that takes a whole food.
    pub const FIXTURE_BODY_FOOD: f32 = 1.0;

    /// **A memory the sim has answered for every herd in `view`** — with the curve the linear
    /// model read before the oracle existed: `min(n × per_worker_yield, biomass ×
    /// provisions_per_biomass)` for `n` in `1..=HUNT_KIT_UNITS`. The fixture's herd (1.5 a hand,
    /// a ceiling of its biomass) keeps its arithmetic, with the curve in place of the rate.
    pub fn memory_forecasting(view: &SeatView) -> SeatMemory {
        let mut memory = memory();
        for herd in &view.snapshot.herds {
            let ceiling = herd.biomass * herd.provisions_per_biomass;
            let points: Vec<(u32, f32)> = (1..=HUNT_KIT_UNITS)
                .map(|n| (n, (n as f32 * herd.per_worker_yield).min(ceiling)))
                .collect();
            memory.remember_crew_take(
                BAND,
                &herd.id,
                crate::oracle::curve_of(&points, FIXTURE_BODY_FOOD),
            );
            memory.remember_outfit_take(
                BAND,
                &herd.id,
                crate::oracle::curve_of(&points, FIXTURE_BODY_FOOD),
            );
        }
        memory
    }

    /// The most hands the fixture's plant rungs take at once - well above any crew a test frees.
    pub const RUNG_BUILDER_CAP: u32 = 12;

    /// The raster the fixture world is: 8 wide, 6 high, wrapped.
    pub const RASTER_WIDTH: u32 = 8;
    pub const RASTER_HEIGHT: u32 = 6;

    /// The saturated fixture, pinned: one own band with idle hands, three patches (near, rich,
    /// out of reach) and one huntable herd, the raster all discovered and all dry land.
    pub fn a_view() -> SeatView {
        let mut snapshot: WorldSnapshot =
            sim_runtime::fixture::saturated_snapshot().expect("the fixture builds");
        snapshot.header.tick = TICK;
        snapshot.header.wrap_horizontal = true;
        // The two plant rungs the upgrade rule climbs, each able to take `RUNG_BUILDER_CAP` hands.
        snapshot.ladder_rungs = [crate::rungs::PLANT_TENDED, crate::rungs::PLANT_FARM]
            .into_iter()
            .map(|rung_key| sim_runtime::LadderRungState {
                rung_key: rung_key.to_owned(),
                max_builders: RUNG_BUILDER_CAP,
                ..Default::default()
            })
            .collect();
        snapshot.visibility_raster.width = RASTER_WIDTH;
        snapshot.visibility_raster.height = RASTER_HEIGHT;
        snapshot.visibility_raster.samples =
            vec![VISIBILITY_DISCOVERED; (RASTER_WIDTH * RASTER_HEIGHT) as usize];
        // Every tile a walkable row: a band may stand anywhere on the fixture.
        let land = snapshot.tiles[0].clone();
        snapshot.tiles = (0..RASTER_WIDTH * RASTER_HEIGHT)
            .map(|index| sim_runtime::TileState {
                x: index % RASTER_WIDTH,
                y: index / RASTER_WIDTH,
                terrain_tags: sim_runtime::TerrainTags::empty(),
                ..land.clone()
            })
            .collect();
        snapshot.visibility_raster.samples[(HERE.y * 8 + HERE.x) as usize] = VISIBILITY_ACTIVE;
        snapshot.populations = vec![PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            current_x: HERE.x,
            current_y: HERE.y,
            size: 30,
            working_age: 17,
            idle_workers: 17,
            work_range: WORK_RANGE,
            band_move_tiles_per_turn: FIXTURE_PACE,
            turns_of_food: 14.0,
            food_income: 0.0,
            food_consumption: CONSUMPTION,
            food_need: CONSUMPTION,
            stores: vec![CohortStoreState {
                item: FOOD_CARGO_KEY.to_owned(),
                quantity: (STOCK * FIXED_POINT_SCALE as f32) as i64,
            }],
            is_traveling: false,
            is_expedition: false,
            labor_assignments: Vec::new(),
            founding_min_workers: FOUNDING_FLOOR,
            founding_parent_min_workers: PARENT_FLOOR,
            kit_tiers: vec![
                kit_tier(HUNT_KIT, ARMED_ATTACK),
                kit_tier(FORAGE_KIT, BARE_ATTACK),
                kit_tier(BARE_KIT, BARE_ATTACK),
            ],
            equipment_batches: vec![EquipmentBatchState {
                item_id: HUNT_KIT_ITEM.to_owned(),
                count: HUNT_KIT_UNITS,
                ..Default::default()
            }],
            ..Default::default()
        }];
        let kit = |id: &str, jobs: &[&str], items: &[&str], attack: f32| KitOptionState {
            id: id.to_owned(),
            jobs: jobs.iter().map(|job| (*job).to_owned()).collect(),
            item_ids: items.iter().map(|item| (*item).to_owned()).collect(),
            attack,
            ..Default::default()
        };
        // The shipped item load weight: an item weighs one food unit.
        snapshot.opening_loadout.item_carry_weight = FIXTURE_CARRY_WEIGHT;
        // And the material catalog's per-material weights (`materials.json` `weight`), one food unit
        // each for the fixture's materials so a unit is a unit of load.
        snapshot.materials = ["bone", "fibre", "hide", "stone", "wood"]
            .iter()
            .map(|id| MaterialDefState {
                id: (*id).to_owned(),
                carry_weight: FIXTURE_CARRY_WEIGHT,
                ..Default::default()
            })
            .collect();
        snapshot.kits = vec![
            kit(HUNT_KIT, &[ROLE_HUNT], &[HUNT_KIT_ITEM], ARMED_ATTACK),
            kit(FORAGE_KIT, &[ROLE_FORAGE], &[FORAGE_KIT_ITEM], BARE_ATTACK),
            kit(BARE_KIT, &[ROLE_HUNT, ROLE_FORAGE], &[], BARE_ATTACK),
        ];
        // Each stand is 1.5× its capacity, so its honest ceiling (the room above the Best floor,
        // `biomass − 0.5 × K`, plus a regrowth of nothing — no curve is sent) is its capacity: a
        // 17-hand crew is capped at 20 on the near patch and takes its full 34 on the rich one.
        let patch = |tile: Tile, per_worker_yield: f32, carrying_capacity: f32| ForagePatchState {
            x: tile.x,
            y: tile.y,
            owner: None,
            per_worker_yield,
            carrying_capacity,
            biomass: carrying_capacity * 1.5,
            provisions_per_biomass: 1.0,
            ..Default::default()
        };
        snapshot.forage_patches = vec![
            patch(NEAR_PATCH, 1.0, 20.0),
            patch(RICH_PATCH, 2.0, 40.0),
            patch(FAR_PATCH, 9.0, 90.0),
        ];
        snapshot.food_modules = [NEAR_PATCH, RICH_PATCH, FAR_PATCH]
            .iter()
            .map(|tile| sim_runtime::FoodModuleState {
                x: tile.x,
                y: tile.y,
                ..snapshot.food_modules[0].clone()
            })
            .collect();
        snapshot.herds = vec![HerdTelemetryState {
            id: HERD_ID.to_owned(),
            x: HERD_AT.x,
            y: HERD_AT.y,
            huntable: true,
            default_kit_id: HUNT_KIT.to_owned(),
            per_worker_yield: 1.5,
            // A few animals: the best per-worker rate in reach, and a ceiling of 2.
            biomass: 2.0,
            provisions_per_biomass: 1.0,
            ..snapshot.herds[0].clone()
        }];
        // No faction has learned anything: the fixture's saturated rows are for nobody.
        snapshot.intensification_knowledge.clear();
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    /// The forager's goals, as the fixture plans carry them.
    pub fn goals() -> FoodGoals {
        FoodGoals::from_purpose(
            &crate::profile::builtin_tuning().purposes.growth,
            AiProfiles::builtin()
                .profile("forager")
                .unwrap()
                .modifiers
                .reserve_turns,
        )
    }

    /// A plan funding Food at `share` of the pool, priority 1, with the forager's goals.
    pub fn plan_with_food_share(share: f32) -> Plan {
        Plan {
            stances: vec![crate::orchestrator::Stance::Growth],
            triggers: Vec::new(),
            budgets: std::collections::BTreeMap::from([(
                SPECIALIST_FOOD,
                crate::orchestrator::Budget {
                    worker_share: share,
                },
            )]),
            priorities: std::collections::BTreeMap::from([(SPECIALIST_FOOD, 1.0)]),
            goals: std::collections::BTreeMap::from([(SPECIALIST_FOOD, Goals::Food(goals()))]),
            since_turn: TICK,
            reason: String::new(),
            source: crate::orchestrator::SOURCE_RULES,
        }
    }

    /// `plan_with_food_share`, toward `rung`.
    pub fn plan_toward(share: f32, rung: GroundRung) -> Plan {
        let mut plan = plan_with_food_share(share);
        plan.goals.insert(
            SPECIALIST_FOOD,
            Goals::Food(FoodGoals {
                ground_rung: rung,
                ..goals()
            }),
        );
        plan
    }

    pub fn food() -> Food {
        let profile = AiProfiles::builtin().profile("forager").unwrap().clone();
        Food::new(FACTION, profile.food)
    }

    /// A store's build and keeping work small enough that the fixture band's saves pay it back.
    const CHEAP_BUILD_WORK: f32 = 10.0;
    const CHEAP_UPKEEP_WORK: f32 = 0.1;

    /// The fixture band, fed: its income twice its need, so no store order is held back by income.
    /// A band fed twice over: this turn's landing and its rows' steady income both read twice the
    /// need. The steady figure is a row of no kind that only states its `realized_yield`
    /// ([`with_steady_income`]).
    fn fed(mut band: PopulationCohortState) -> PopulationCohortState {
        let fed_twice = band.food_need * 2.0;
        band.food_income = fed_twice;
        with_steady_income(band, fed_twice)
    }

    /// `band` with its rows' steady income ([`steady_income`]) read as `income`: one row of no
    /// kind, so no rule works it, stating the `realized_yield` alone.
    fn with_steady_income(mut band: PopulationCohortState, income: f32) -> PopulationCohortState {
        band.labor_assignments.push(LaborAssignmentState {
            realized_yield: income,
            ..Default::default()
        });
        band
    }

    pub fn own_band(view: &SeatView) -> &PopulationCohortState {
        view.own_bands(FACTION).next().unwrap()
    }

    #[test]
    fn the_alarm_is_the_runway_floor() {
        let mut view = a_view();
        view.snapshot.populations[0].turns_of_food = 2.0;
        assert_eq!(
            food().alarm(&view).map(|alarm| alarm.kind),
            Some(AlarmKind::FoodShort)
        );
        view.snapshot.populations[0].turns_of_food = 20.0;
        assert!(food().alarm(&view).is_none());
    }

    #[test]
    fn the_book_is_read_off_the_frame_in_the_scoreboards_units() {
        let view = a_view();
        let book = Food::book(own_band(&view));
        assert_eq!(book.stock, STOCK);
        assert_eq!(book.consumption, CONSUMPTION);
        assert_eq!(book.income, 0.0);
    }

    /// Under the pass-through plan — no budget, no goals — no rule proposes anything: the scripted
    /// brain that plan serves has no `Food` specialist, and a goal-less rule has nothing to score.
    #[test]
    fn the_pass_through_plan_proposes_nothing_from_any_rule() {
        let mut view = a_view();
        view.snapshot.populations[0].turns_of_food = 2.0;
        let proposals = food().propose(
            &view,
            &Plan::pass_through(TICK),
            &memory(),
            &GroundReadings::default(),
        );
        assert!(proposals.proposals.is_empty(), "{:?}", proposals.proposals);
        // Budget without goals is the same silence.
        let mut plan = plan_with_food_share(1.0);
        plan.goals.clear();
        let proposals = food().propose(&view, &plan, &memory(), &GroundReadings::default());
        assert!(proposals.proposals.is_empty(), "{:?}", proposals.proposals);
    }
    /// **A band with no chief on its food order orders the storage that saves spoiling food** - the
    /// same command the player sends - once the lesson is known, nothing is declared, the save
    /// clears the sim's echoed threshold and the band holds the material; each condition alone
    /// withholds it; a band with a chief is offered a proposal instead, and a band short of food builds none.
    #[test]
    fn a_band_without_a_chief_orders_storage_that_saves_enough_and_only_then() {
        use sim_runtime::StorageSaveState;
        const THRESHOLD: f32 = 0.2;
        let ready = StorageSaveState {
            rung: "camp_stores:drying_rack".to_string(),
            keeping: "flesh".to_string(),
            food_saved: THRESHOLD * 2.0,
            lesson_known: true,
            declared: false,
            material_id: "wood".to_string(),
            material_needed: 4.0,
            material_on_hand: 4.0,
            tile_kept: false,
            goods_saved: 0.0,
            build_work: CHEAP_BUILD_WORK,
            upkeep_work: CHEAP_UPKEEP_WORK,
        };
        let band = |save: StorageSaveState, chief: bool| {
            let mut band = fed(own_band(&a_view()).clone());
            band.storage_build_min_saved = THRESHOLD;
            band.storage_saves = vec![save];
            if chief {
                band.leader_kind = 1;
            }
            band
        };
        let proposal = food()
            .build_storage(&memory(), &band(ready.clone(), false))
            .expect("liveness: the ready save is ordered");
        assert!(matches!(
            &proposal.commands[0],
            CommandPayload::AssignLabor { role, species, .. }
                if role == "band" && species.as_deref() == Some("camp_stores")
        ));
        let withheld = |change: fn(&mut StorageSaveState)| {
            let mut save = ready.clone();
            change(&mut save);
            food()
                .build_storage(&memory(), &band(save, false))
                .is_none()
        };
        assert!(withheld(|s| s.lesson_known = false));
        assert!(withheld(|s| s.declared = true));
        assert!(withheld(|s| s.food_saved = THRESHOLD / 2.0));
        assert!(withheld(|s| s.material_on_hand = 0.0));
        assert!(
            food()
                .build_storage(&memory(), &band(ready.clone(), true))
                .is_none(),
            "a band with a chief is offered the build as a proposal, not declared for"
        );
        // A band short of food builds no storage.
        let mut short = band(ready, false);
        short.turns_of_food = 0.0;
        assert!(food().build_storage(&memory(), &short).is_none());
    }

    /// **A tribe member leaves its tile stores to its tribe** (#1077): a leaderless member orders no
    /// pit or storehouse itself (its drying rack stays its own), and approves the tribe leader's
    /// storage proposal when it names that band.
    #[test]
    fn a_tribe_member_leaves_tile_stores_to_the_tribe_and_approves_its_proposal() {
        use sim_runtime::StorageSaveState;
        const THRESHOLD: f32 = 0.2;
        let save = |rung: &str, tile_kept: bool| StorageSaveState {
            rung: rung.to_string(),
            keeping: "grain".to_string(),
            food_saved: THRESHOLD * 2.0,
            lesson_known: true,
            declared: false,
            material_id: "wood".to_string(),
            material_needed: 4.0,
            material_on_hand: 4.0,
            tile_kept,
            goods_saved: 0.0,
            build_work: CHEAP_BUILD_WORK,
            upkeep_work: CHEAP_UPKEEP_WORK,
        };
        let member = |save: StorageSaveState, tribe: &str| {
            let mut band = fed(own_band(&a_view()).clone());
            band.storage_build_min_saved = THRESHOLD;
            band.storage_saves = vec![save];
            band.tribe_name = tribe.to_string();
            band
        };
        let pit = save("food_stores:storage_pit", true);
        assert!(food()
            .build_storage(&memory(), &member(pit.clone(), ""))
            .is_some());
        assert!(food()
            .build_storage(&memory(), &member(pit.clone(), "Reed tribe"))
            .is_none());
        assert!(food()
            .build_storage(
                &memory(),
                &member(save("camp_stores:drying_rack", false), "Reed tribe")
            )
            .is_some());
        let mut band = member(pit, "Reed tribe");
        band.tribe_proposal = sim_runtime::TribeProposalState {
            key: "storage:food_stores:storage_pit@3,4".to_string(),
            kind: "storage".to_string(),
            for_band: band.band_id,
            ..sim_runtime::TribeProposalState::default()
        };
        let answer = food()
            .answer_tribe_proposal(&memory(), &band)
            .expect("the proposal names this band");
        assert!(matches!(
            &answer.commands[0],
            CommandPayload::TribeOrder {
                action: sim_runtime::TribeOrderAction::ApproveProposal { key },
                ..
            } if key == "storage:food_stores:storage_pit@3,4"
        ));
        band.tribe_proposal.for_band += 1;
        assert!(food().answer_tribe_proposal(&memory(), &band).is_none());
    }

    /// **The seat answers a chief's proposal as a player would**: approve a storage build that saves
    /// enough, put it off ("Not now") when it saves too little or the band is short of food.
    #[test]
    fn a_proposal_is_approved_or_put_off_by_the_same_judgement_as_building_storage() {
        use sim_runtime::{ChiefProposalState, StorageSaveState};
        const THRESHOLD: f32 = 0.2;
        let save = StorageSaveState {
            rung: "camp_stores:drying_rack".to_string(),
            keeping: "flesh".to_string(),
            food_saved: THRESHOLD * 2.0,
            lesson_known: true,
            build_work: CHEAP_BUILD_WORK,
            upkeep_work: CHEAP_UPKEEP_WORK,
            ..Default::default()
        };
        let band = |saved: f32, turns_of_food: f32| {
            let mut band = fed(own_band(&a_view()).clone());
            band.storage_build_min_saved = THRESHOLD;
            band.leader_kind = 1;
            band.turns_of_food = turns_of_food;
            band.storage_saves = vec![save.clone()];
            band.chief_proposals = vec![ChiefProposalState {
                build_key: "camp_stores:drying_rack".to_string(),
                rung: "camp_stores:drying_rack".to_string(),
                food_saved: saved,
                ..Default::default()
            }];
            band
        };
        let answer = |band: &PopulationCohortState| {
            food()
                .answer_proposal(&memory(), band)
                .expect("a proposal is answered")
                .commands
                .remove(0)
        };
        assert!(matches!(
            answer(&band(THRESHOLD * 2.0, 40.0)),
            CommandPayload::ApproveProposal { .. }
        ));
        assert!(matches!(
            answer(&band(THRESHOLD / 2.0, 40.0)),
            CommandPayload::DeferProposal { .. }
        ));
        assert!(
            matches!(
                answer(&band(THRESHOLD * 2.0, 0.0)),
                CommandPayload::DeferProposal { .. }
            ),
            "a band short of food puts the build off"
        );
        // A plant climb costs hands, not food: a short band still approves one that adds food.
        let mut cultivate = band(THRESHOLD * 2.0, 0.0);
        cultivate.chief_proposals[0].build_key = "plant:tended@3,4".to_string();
        cultivate.chief_proposals[0].rung = "plant:tended".to_string();
        assert!(matches!(
            answer(&cultivate),
            CommandPayload::ApproveProposal { .. }
        ));
        cultivate.chief_proposals[0].food_saved = 0.0;
        assert!(matches!(
            answer(&cultivate),
            CommandPayload::DeferProposal { .. }
        ));
        let mut none = band(THRESHOLD, 40.0);
        none.chief_proposals.clear();
        assert!(food().answer_proposal(&memory(), &none).is_none());
    }

    /// **A storehouse is ordered (leaderless) or approved (led) on its own lever, after food storage**:
    /// at `storehouseBuildMinSaved` it goes, a hair under it it does not, a food build that qualifies
    /// goes first, a declared one is never ordered twice, and a band short of food builds neither.
    #[test]
    fn a_storehouse_is_built_on_its_own_lever_and_after_food_storage() {
        use sim_runtime::{ChiefProposalState, StorageSaveState};
        const GOODS_MIN: f32 = 0.5;
        const FOOD_MIN: f32 = 0.2;
        let house = |goods_saved: f32| StorageSaveState {
            rung: "goods_stores:storehouse".to_string(),
            goods_saved,
            lesson_known: true,
            tile_kept: true,
            build_work: CHEAP_BUILD_WORK,
            upkeep_work: CHEAP_UPKEEP_WORK,
            ..Default::default()
        };
        let rack = StorageSaveState {
            rung: "camp_stores:drying_rack".to_string(),
            keeping: "flesh".to_string(),
            food_saved: FOOD_MIN * 2.0,
            lesson_known: true,
            build_work: CHEAP_BUILD_WORK,
            upkeep_work: CHEAP_UPKEEP_WORK,
            ..Default::default()
        };
        let band = |saves: Vec<StorageSaveState>| {
            let mut band = fed(own_band(&a_view()).clone());
            band.storage_build_min_saved = FOOD_MIN;
            band.storehouse_build_min_saved = GOODS_MIN;
            band.storage_saves = saves;
            band
        };
        let branch_of = |proposal: Proposal| match &proposal.commands[0] {
            CommandPayload::AssignLabor { species, .. } => species.clone().unwrap(),
            other => panic!("{other:?}"),
        };
        assert_eq!(
            branch_of(
                food()
                    .build_storage(&memory(), &band(vec![house(GOODS_MIN)]))
                    .expect("at the lever")
            ),
            "goods_stores"
        );
        assert!(food()
            .build_storage(&memory(), &band(vec![house(GOODS_MIN - 0.01)]))
            .is_none());
        assert_eq!(
            branch_of(
                food()
                    .build_storage(&memory(), &band(vec![house(GOODS_MIN * 2.0), rack]))
                    .expect("both qualify")
            ),
            "camp_stores",
            "food storage first"
        );
        let mut declared = house(GOODS_MIN * 2.0);
        declared.declared = true;
        assert!(food()
            .build_storage(&memory(), &band(vec![declared]))
            .is_none());
        let mut short = band(vec![house(GOODS_MIN)]);
        short.turns_of_food = 0.0;
        assert!(food().build_storage(&memory(), &short).is_none());
        // Once a storehouse stands with room, `goodsSaved` publishes no row: nothing is ordered.
        assert!(food().build_storage(&memory(), &band(Vec::new())).is_none());
        // A led band's proposal is judged on the same lever.
        let led = |goods_saved: f32| {
            let mut band = band(vec![house(goods_saved)]);
            band.leader_kind = 1;
            band.chief_proposals = vec![ChiefProposalState {
                build_key: "goods_stores:storehouse@1,1".to_string(),
                rung: "goods_stores:storehouse".to_string(),
                ..Default::default()
            }];
            band
        };
        assert!(matches!(
            food()
                .answer_proposal(&memory(), &led(GOODS_MIN))
                .unwrap()
                .commands[0],
            CommandPayload::ApproveProposal { .. }
        ));
        assert!(matches!(
            food()
                .answer_proposal(&memory(), &led(GOODS_MIN - 0.01))
                .unwrap()
                .commands[0],
            CommandPayload::DeferProposal { .. }
        ));
    }

    /// The storehouse row of a band, priced so that it pays back at the fixture's cost.
    fn paying_house(goods_saved: f32) -> sim_runtime::StorageSaveState {
        sim_runtime::StorageSaveState {
            rung: "goods_stores:storehouse".to_string(),
            goods_saved,
            lesson_known: true,
            tile_kept: true,
            build_work: CHEAP_BUILD_WORK,
            upkeep_work: CHEAP_UPKEEP_WORK,
            ..Default::default()
        }
    }

    fn band_with(save: sim_runtime::StorageSaveState) -> PopulationCohortState {
        let mut band = fed(own_band(&a_view()).clone());
        band.storage_build_min_saved = 0.0;
        band.storehouse_build_min_saved = 0.0;
        band.storage_saves = vec![save];
        band
    }

    /// **A store is not ordered by a band whose food income is below its need**, by the reading the
    /// income search fires on.
    #[test]
    fn no_store_is_ordered_while_food_income_is_below_need() {
        let mut band = band_with(paying_house(1.0));
        assert!(food().build_storage(&memory(), &band).is_some(), "liveness");
        band.labor_assignments.last_mut().unwrap().realized_yield = band.food_need - 0.01;
        assert!(food().build_storage(&memory(), &band).is_none());
        // A led band's proposal is put off on the same reading.
        let mut led = band_with(paying_house(1.0));
        led.leader_kind = 1;
        led.chief_proposals = vec![sim_runtime::ChiefProposalState {
            build_key: "goods_stores:storehouse@1,1".to_string(),
            rung: "goods_stores:storehouse".to_string(),
            ..Default::default()
        }];
        assert!(matches!(
            food().answer_proposal(&memory(), &led).unwrap().commands[0],
            CommandPayload::ApproveProposal { .. }
        ));
        led.labor_assignments.last_mut().unwrap().realized_yield = led.food_need - 0.01;
        assert!(matches!(
            food().answer_proposal(&memory(), &led).unwrap().commands[0],
            CommandPayload::DeferProposal { .. }
        ));
    }

    /// **One lean hunt turn is not a band earning less than it eats.** The reading is the rows'
    /// steady income: a band whose rows cover its need but whose turn landed little is not under
    /// its need by the income search's own reading and still orders a paying store, and a band
    /// whose rows
    /// fall short fires on a turn a kill landed.
    #[test]
    fn a_lean_turn_is_not_a_shortfall_and_a_fat_one_does_not_hide_one() {
        let lean_turn = |band: &mut PopulationCohortState| band.food_income = 0.1;
        let mut covered = band_with(paying_house(1.0));
        lean_turn(&mut covered);
        covered.idle_workers = 0;
        assert!(!income_below_need(&covered));
        assert!(food().build_storage(&memory(), &covered).is_some());
        // The same band whose rows fall short fires, even on a turn a kill landed.
        let mut short = band_with(paying_house(1.0));
        short.food_income = short.food_need * 3.0;
        short.idle_workers = 0;
        short.labor_assignments.last_mut().unwrap().realized_yield = short.food_need - 0.01;
        assert!(income_below_need(&short));
        assert!(food().build_storage(&memory(), &short).is_none());
    }

    /// **No store is ordered while a camp move is planned or under way.**
    #[test]
    fn no_store_is_ordered_while_a_move_is_planned() {
        use crate::specialists::Memo;
        let band = band_with(paying_house(1.0));
        assert!(food().build_storage(&memory(), &band).is_some(), "liveness");
        let mut moving = memory();
        moving.record_choices(
            TICK,
            [(
                "land:move".to_string(),
                Some(Memo::Move {
                    band: band.band_id,
                    target: FAR_PATCH,
                    from: HERE,
                }),
            )]
            .into_iter(),
        );
        assert!(food().build_storage(&moving, &band).is_none());
        let mut travelling = band.clone();
        travelling.is_traveling = true;
        assert!(food().build_storage(&memory(), &travelling).is_none());
    }

    /// **A store is ordered only when it pays back**: over the horizon what it saves must exceed the
    /// build work plus the keeping work, priced in the band's own food per hand.
    #[test]
    fn a_store_is_ordered_only_when_it_pays_back() {
        let floors = &food().floors;
        let horizon = floors.storage_payback_turns as f32;
        // A storehouse: break-even goods weight a turn is (build + upkeep x horizon) / (weight work x horizon).
        let even =
            (CHEAP_BUILD_WORK + CHEAP_UPKEEP_WORK * horizon) / (floors.goods_weight_work * horizon);
        assert!(food()
            .build_storage(&memory(), &band_with(paying_house(even * 1.1)))
            .is_some());
        assert!(food()
            .build_storage(&memory(), &band_with(paying_house(even * 0.9)))
            .is_none());
        // A costlier build (the ladder's numbers ride the row) moves the break-even.
        let mut dear = paying_house(even * 1.1);
        dear.build_work *= 2.0;
        assert!(food().build_storage(&memory(), &band_with(dear)).is_none());
        // Food storage: the same test, in food a turn.
        let rack = |food_saved: f32| sim_runtime::StorageSaveState {
            rung: "food_stores:storage_pit".to_string(),
            keeping: "dry".to_string(),
            food_saved,
            lesson_known: true,
            tile_kept: true,
            build_work: CHEAP_BUILD_WORK,
            upkeep_work: CHEAP_UPKEEP_WORK,
            ..Default::default()
        };
        let band = band_with(rack(0.0));
        let per_hand = steady_income(&band) / band.working_age as f32;
        let even_food = (CHEAP_BUILD_WORK + CHEAP_UPKEEP_WORK * horizon) * per_hand / horizon;
        assert!(food()
            .build_storage(&memory(), &band_with(rack(even_food * 1.1)))
            .is_some());
        assert!(food()
            .build_storage(&memory(), &band_with(rack(even_food * 0.9)))
            .is_none());
        // A band with no income prices nothing as worth the work.
        let mut broke = band_with(paying_house(100.0));
        broke.food_income = 0.0;
        broke.labor_assignments.clear();
        broke.food_need = 0.0;
        assert!(food().build_storage(&memory(), &broke).is_none());
    }

    fn keeping_band(
        in_reach: bool,
        turns_of_food: f32,
    ) -> (PopulationCohortState, sim_runtime::WorldSnapshot) {
        use sim_runtime::{LaborAssignmentState, TileImprovementState};
        let mut view = a_view();
        let mut band = fed(own_band(&view).clone());
        band.turns_of_food = turns_of_food;
        band.labor_assignments.push(LaborAssignmentState {
            kind: "tile".to_string(),
            workers: 1,
            target_x: 9,
            target_y: 9,
            branch: "goods_stores".to_string(),
            ..Default::default()
        });
        view.snapshot.tile_improvements = vec![TileImprovementState {
            tile_x: 9,
            tile_y: 9,
            branch: "goods_stores".to_string(),
            store_capacity: 200.0,
            has_store_owner: true,
            store_owner_band: band.band_id,
            store_in_reach: in_reach,
            ..Default::default()
        }];
        (band, view.snapshot)
    }

    /// **A store that has become a loss is dropped**: the keeping row is stopped when the band is
    /// short of food or its camp is out of reach of the store, and never otherwise.
    #[test]
    fn a_store_that_has_become_a_loss_is_dropped() {
        let (kept, snapshot) = keeping_band(true, 40.0);
        assert!(food().drop_lossy_store(&kept, &snapshot).is_none());
        let (short, snapshot) = keeping_band(true, 0.0);
        let stop = food()
            .drop_lossy_store(&short, &snapshot)
            .expect("short of food");
        assert!(matches!(
            &stop.commands[0],
            CommandPayload::StopLabor { target_x: Some(9), target_y: Some(9), branch: Some(b), .. }
                if b == "goods_stores"
        ));
        let (away, snapshot) = keeping_band(false, 40.0);
        assert!(food().drop_lossy_store(&away, &snapshot).is_some());
        // Another band's store is not this band's to drop.
        let (mut other, mut snapshot) = keeping_band(false, 0.0);
        snapshot.tile_improvements[0].store_owner_band = other.band_id + 1;
        assert!(food().drop_lossy_store(&other, &snapshot).is_none());
        // Once the row is stopped there is nothing left to drop: no drop-and-take-up loop.
        other.labor_assignments.retain(|row| row.kind != "tile");
        snapshot.tile_improvements[0].store_owner_band = other.band_id;
        assert!(food().drop_lossy_store(&other, &snapshot).is_none());
    }
}
