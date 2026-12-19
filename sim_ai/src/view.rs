//! **Perception** — the frame is the view (`docs/plan_ai_driver.md` §2).
//!
//! [`SeatView`] is the decoded `WorldSnapshot` this seat was sent, kept current by applying each
//! `WorldDelta` as it arrives. There is no second representation of "what I can see": fog is a
//! property of the bytes, and a tile the seat has not seen reads as unexplored in the visibility
//! raster.
//!
//! A delta that does not name the frame the view holds (`ApplyDeltaError`) means the chain broke —
//! a dropped frame, a world rebuild — and the only honest answer is to ask for a full frame and
//! ignore deltas until it arrives. The event feed is append-only, so applying anything else would
//! lose history silently.
//!
//! [`SeatMemory`] is what the frame no longer says: the last tick each tile was seen (decayed by
//! the difficulty's horizon), last turn's chosen intents (the commitment key), the alarms raised,
//! the move targets a band is still walking toward, the splits ordered and the children they
//! produced, and last turn's runway per band. A full frame (resync, rollback) drops every entry
//! stamped later than the new tick — nothing is patched.

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::time::{Duration, Instant};

use sim_runtime::{
    decode_frame_flatbuffer, ApplyDeltaError, DecodeError, ForagePatchState, FramePayload,
    HerdTelemetryState, LaborAssignmentState, PopulationCohortState, SnapshotHeader, WorldSnapshot,
    FIXED_POINT_SCALE,
};
use tracing::{debug, info, warn};

use crate::geometry::{Grid, Tile};
use crate::oracle::{CrewTakeAsk, CrewTakeCurve, CrewTakeOracle};
use crate::orchestrator::Alarm;
use crate::profile::NO_MEMORY_DECAY;
use crate::specialists::food::ledger::BEST_FLOOR;
use crate::specialists::food::{
    herd_kit_id, honest_ceiling, kit_units_held, Food, ROLE_FORAGE, ROLE_HUNT,
};
use crate::specialists::Memo;

/// **The visibility raster's values.** Restated from `core_sim::visibility::VisibilityState`
/// (`Unexplored = 0`, `Discovered = 1`, `Active = 2`), **published fixed-point** by
/// `visibility_raster_from_ledger` (`core_sim/src/snapshot/vision.rs`): `Active` is `Scalar::SCALE`
/// (1.0), `Discovered` is half of it (0.5), `Unexplored` is 0; the server's are the authority.
pub const VISIBILITY_DISCOVERED: i64 = FIXED_POINT_SCALE / 2;
pub const VISIBILITY_ACTIVE: i64 = FIXED_POINT_SCALE;

/// The fewest bands that make a linked group ([`SeatView::runway_of`]).
const MIN_GROUP_BANDS: usize = 2;
/// `StoreRowState::good` of the larder.
const FOOD_GOOD: &str = "provisions";
/// The runway the sim publishes for a band that is not food-limited.
const NOT_FOOD_LIMITED_TURNS: f32 = 999.0;

/// What this seat holds, and the last tick it acted on.
pub struct SeatView {
    pub snapshot: WorldSnapshot,
    /// The tick the brain last decided on. A mid-turn recapture re-sends the same tick and must
    /// not be acted on twice.
    pub last_acted_tick: Option<u64>,
}

impl SeatView {
    pub fn tick(&self) -> u64 {
        self.snapshot.header.tick
    }

    /// The grid every map-sized raster is laid out on.
    pub fn grid(&self) -> Grid {
        let raster = &self.snapshot.visibility_raster;
        Grid {
            width: raster.width,
            height: raster.height,
            wrap_horizontal: self.snapshot.header.wrap_horizontal,
        }
    }

    /// **A band's runway as the retired pooling read it**: a band linked to other own bands reads
    /// the runway of the whole linked group — the food the group holds over what it falls short of
    /// each turn — because the sim used to level those bands every turn and the seat's plans (move,
    /// split, craft) were tuned to a runway that did not swing with where the food happened to sit.
    /// A band with no link reads its own `turns_of_food`.
    pub fn runway_of(&self, band: &PopulationCohortState) -> f32 {
        let own: BTreeMap<u64, &PopulationCohortState> = self
            .own_bands(band.faction)
            .map(|cohort| (cohort.band_id, cohort))
            .collect();
        let mut group: BTreeSet<u64> = BTreeSet::from([band.band_id]);
        let mut frontier = vec![band];
        while let Some(next) = frontier.pop() {
            for link in &next.pooling_links {
                if let Some(other) = own.get(&link.band_id) {
                    if group.insert(other.band_id) {
                        frontier.push(other);
                    }
                }
            }
        }
        if group.len() < MIN_GROUP_BANDS {
            return band.turns_of_food;
        }
        let (stock, net) = group
            .iter()
            .filter_map(|id| own.get(id))
            .filter_map(|cohort| cohort.store_rows.iter().find(|row| row.good == FOOD_GOOD))
            .fold((0.0_f32, 0.0_f32), |(stock, net), row| {
                (stock + row.stock, net + row.net)
            });
        if net >= 0.0 {
            NOT_FOOD_LIMITED_TURNS
        } else {
            (stock / -net).min(NOT_FOOD_LIMITED_TURNS)
        }
    }

    /// The raw visibility sample at `tile`; unexplored when the raster does not cover it.
    pub fn visibility(&self, tile: Tile) -> i64 {
        self.grid()
            .index(tile)
            .and_then(|index| self.snapshot.visibility_raster.samples.get(index))
            .copied()
            .unwrap_or_default()
    }

    pub fn is_discovered(&self, tile: Tile) -> bool {
        self.visibility(tile) >= VISIBILITY_DISCOVERED
    }

    /// This faction's resident bands — not its detached parties.
    pub fn own_bands(&self, faction: u32) -> impl Iterator<Item = &PopulationCohortState> {
        self.snapshot
            .populations
            .iter()
            .filter(move |cohort| cohort.faction == faction && !cohort.is_expedition)
    }

    pub fn band(&self, band_id: u64) -> Option<&PopulationCohortState> {
        self.snapshot
            .populations
            .iter()
            .find(|cohort| cohort.band_id == band_id)
    }

    pub fn patch_at(&self, tile: Tile) -> Option<&ForagePatchState> {
        self.snapshot
            .forage_patches
            .iter()
            .find(|patch| patch.x == tile.x && patch.y == tile.y)
    }
}

/// Where a band stands.
pub fn band_tile(cohort: &PopulationCohortState) -> Tile {
    Tile::new(cohort.current_x, cohort.current_y)
}

/// **The key a worked row is remembered under**: `<band>:<kind>:<x>,<y>` for a tile source,
/// `<band>:<kind>:<fauna_id>` for a herd — the same shape `Food` builds for a source it is about to
/// propose, so the two meet in [`SeatMemory::realized`].
pub fn row_key(band_id: u64, kind: &str, x: u32, y: u32, fauna_id: &str) -> String {
    if fauna_id.is_empty() {
        format!("{band_id}:{kind}:{x},{y}")
    } else {
        format!("{band_id}:{kind}:{fauna_id}")
    }
}

/// The key a herd's crew-take curve is cached under for `band` ([`CrewTakeKey`]).
fn crew_take_key(
    view: &SeatView,
    band: &PopulationCohortState,
    herd: &HerdTelemetryState,
) -> CrewTakeKey {
    let kit_id = herd_kit_id(view, herd);
    let attack = band
        .kit_tiers
        .iter()
        .find(|tier| tier.kit_id == kit_id)
        .map_or(0.0, |tier| tier.attack);
    let bucket = if herd.carrying_capacity > 0.0 {
        (herd.biomass / (CREW_TAKE_BIOMASS_BUCKET * herd.carrying_capacity)).floor() as u32
    } else {
        0
    };
    CrewTakeKey {
        kit_id: kit_id.to_owned(),
        attack_bits: attack.to_bits(),
        units: kit_units_held(view, band, kit_id),
        bucket,
    }
}

fn key_of_row(band_id: u64, row: &LaborAssignmentState) -> String {
    row_key(
        band_id,
        &row.kind,
        row.target_x,
        row.target_y,
        &row.fauna_id,
    )
}

/// The `worked_turns` a row the sim marks `hunt_useful_workers == 0` jumps to: dead at once,
/// whatever its window. **It is not permanent** — the next turn the sim reports a useful crew on
/// that row clears it back to [`WORKED_ONCE`] ([`SeatMemory::observe`]).
pub const WORKED_DEAD_AT_ONCE: u32 = u32::MAX;

/// The `worked_turns` of a row's first measured turn — the first turn at its current crew, and
/// the first turn after a [`WORKED_DEAD_AT_ONCE`] marking is cleared, since the record before it
/// measured nothing.
const WORKED_ONCE: u32 = 1;

/// **How many crew-take questions a tick may ask** ([`SeatMemory::refresh_crew_takes`]). Each is
/// a round trip to the server, answered on its main loop; the herds still waiting are asked next
/// tick, nearest first, so the decide budget is never spent on questions.
pub const CREW_TAKE_ASKS_PER_TICK: u32 = 8;

/// **How far a band walks in a turn**, restated from `core_sim/src/data/labor_config.json` →
/// `band_move_tiles_per_turn` (`1`), which is also a work party's walking speed: the seat cannot
/// read the sim's config, and a split's travel and a party's walk are priced in turns. The
/// server's value is the authority.
pub(crate) const BAND_MOVE_TILES_PER_TURN: u32 = 1;

/// A work party's pack walks the posting's distance twice before it counts: out with the crew,
/// home with the load.
const PARTY_LEGS: u32 = 2;

/// **How many hypothetical-kit crew-take questions an outfitting window may ask**
/// ([`SeatMemory::refresh_outfit_takes`]). The window is one frame, so the herds cannot wait for
/// next tick the way [`CREW_TAKE_ASKS_PER_TICK`]'s do: a band asks about every herd in reach a
/// roster kit clears, nearest first, and this bounds the frame's round trips (a fresh band has
/// about thirteen herds in reach).
pub const OUTFIT_CREW_TAKE_ASKS: u32 = 32;

/// **How many turns a cached crew-take curve stands** before it is asked again with the same key:
/// the sim's answer moves with the herd's wounds and the band's wear, which the key does not
/// carry, so a curve is refreshed on this cadence even when nothing the key reads has changed.
pub const CREW_TAKE_REFRESH_TURNS: u64 = 5;

/// **The herd-biomass bucket a curve is keyed on**, as a fraction of the herd's `K`: a herd whose
/// biomass crosses a quarter of its capacity is asked about again, one that drifts within it is
/// not (the curve's escapement-room term moves with the animals in the herd).
pub const CREW_TAKE_BIOMASS_BUCKET: f32 = 0.25;

/// The floor a crew-take curve is asked at — [`BEST_FLOOR`], the wire default every assignment
/// gets with `floor: None` (`HuntCrewTakeQuery::floor` is a term of the answer, so the curve is
/// asked at the floor the rows are worked at).
const CREW_TAKE_FLOOR: f32 = BEST_FLOOR;

/// **The denominator of a yield-per-worker observation**: the workers whose work the sim counted.
///
/// On a **hunt** row that is `hunt_useful_workers`, and `0` there is the sim saying *no crew is
/// useful here* (`LaborAssignmentState::hunt_useful_workers`) — the hunt did not happen, so the
/// row's `actual_yield` of `0.0` measures nothing about the quarry. Every other row is measured on
/// the crew itself: `hunt_useful_workers` is `0` on a non-hunt row by construction, so it must
/// never be read as one there, and [`SeatMemory::observe`] only folds rows that carry workers.
fn useful_workers(row: &LaborAssignmentState) -> u32 {
    if row.kind == ROLE_HUNT {
        row.hunt_useful_workers
    } else {
        row.workers
    }
}

/// What a worked row has actually paid — the measurement a forecast is held against, **accounted
/// over a window**: since the row was last staffed at its current crew, what it was forecast to
/// take and what it took, summed, and how many turns that is. A hunt pays in whole animals, so a
/// turn of nothing is not a verdict until a kill was due ([`Self::window`]).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Realized {
    /// Last turn's `actual_yield / useful_workers` — **`None` when the row was not a measurement
    /// at all**,
    /// which is a row no worker was useful on ([`useful_workers`]). A zero-denominator observation
    /// is not evidence: folded in as a `0.0` it says "this source pays nothing", which is a claim
    /// the turn never tested. What the viewer shows; a patch is ranked on it (`Food::rate`), a herd
    /// is not.
    pub per_worker: Option<f32>,
    /// Consecutive turns the row has been worked **at [`Self::crew`]** — reset by a crew change;
    /// kept when the row is emptied, so the source it named is judged on its record rather than
    /// picked afresh the moment it is free.
    pub worked_turns: u32,
    /// The crew the sums were kept at.
    pub crew: u32,
    /// Σ over those turns of what the row was forecast to take: a hunt row's is the cached
    /// crew-take curve's `likely` at its crew (`0` with no curve), a patch row's is the hands the
    /// sim counted × `per_worker_yield`.
    pub expected_sum: f32,
    /// Σ over those turns of the row's `actual_yield`.
    pub realized_sum: f32,
    /// **The turns the forecast is trusted for before it is judged**: the turns one kill takes
    /// at this crew, `ceil(body_food / likely)`, on a hunt row; the profile's
    /// `food.dead_row_turns` on a patch; `0` where the forecast is nothing (a hunt row with no
    /// curve, or a crew the curve says takes nothing) — a row forecast nothing is never a *poor*
    /// row.
    pub window: u32,
}

impl Realized {
    /// **Whether the row is dead**: the sim said no crew was useful on it, or its window has
    /// run and it realized under `fraction` of what it was forecast over that window.
    pub fn dead_under(&self, fraction: f32) -> bool {
        self.worked_turns == WORKED_DEAD_AT_ONCE
            || (self.window > 0
                && self.worked_turns >= self.window
                && self.realized_sum < fraction * self.expected_sum)
    }

    /// The accounting as a reason reads it: `took R of E expected over W turns`.
    pub fn accounting(&self) -> String {
        let turns = if self.worked_turns == WORKED_DEAD_AT_ONCE {
            0
        } else {
            self.worked_turns
        };
        format!(
            "took {:.2} of {:.2} expected over {turns} turns",
            self.realized_sum, self.expected_sum
        )
    }
}

/// What a cached crew-take curve was asked under — a change in any of it is a new question.
#[derive(Debug, Clone, PartialEq)]
struct CrewTakeKey {
    /// The kit the herd is hunted under.
    kit_id: String,
    /// The band's resolved `attack` under that kit (`BandKitTiersState::attack`, the tier the
    /// sim fights at), as bits so the key compares exactly.
    attack_bits: u32,
    /// The units of the kit the band holds (`None` for a kit that carries nothing).
    units: Option<u32>,
    /// The herd's biomass in [`CREW_TAKE_BIOMASS_BUCKET`]s of its `K`.
    bucket: u32,
}

/// One herd's cached crew-take answer for one band.
#[derive(Debug, Clone, PartialEq)]
struct CrewTakeEntry {
    key: CrewTakeKey,
    asked_tick: u64,
    /// `None` when the oracle had no answer — kept so the question is not repeated every tick,
    /// re-asked when the key changes or the refresh cadence passes.
    curve: Option<CrewTakeCurve>,
}

/// What one tick's [`SeatMemory::refresh_crew_takes`] did.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct CrewTakeAsks {
    /// Questions asked this tick.
    pub asked: u32,
    /// Herds due a question that the budget left for next tick.
    pub waiting: u32,
    /// Time spent asking, over all of them.
    pub elapsed: Duration,
    /// The slowest single answer.
    pub slowest: Duration,
}

/// **A split ordered and not yet seen to happen**: the parent band, the site the child is for,
/// and the crew asked for. The sim spawns the child on the parent's tile next turn
/// (`split_band_from_parent`, `core_sim/src/systems/fission.rs`); an entry the next frames never
/// match is a split the sim refused, and it is dropped after the profile's `split_settle_turns`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SplitPending {
    pub tick: u64,
    pub target: Tile,
    pub workers: u32,
}

/// **A band this seat split off**, and the site it was split toward — dropped when it arrives
/// there, or when the memory horizon passes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SplitBirth {
    pub tick: u64,
    pub target: Tile,
}

/// **The seat's hunting search radius beyond a band's work range** — `tuning.hunt_search_beyond_work_range`
/// (`data/ai_profiles.json`). Its default is the shipped lever, so a memory built without a profile
/// searches as a seat does.
#[derive(Debug, Clone, Copy)]
struct HuntSearch(u32);

impl Default for HuntSearch {
    fn default() -> Self {
        Self(crate::profile::builtin_tuning().hunt_search_beyond_work_range)
    }
}

/// What the frame no longer says (module docs).
#[derive(Debug, Default)]
pub struct SeatMemory {
    /// The difficulty's `memory_horizon_turns`; [`NO_MEMORY_DECAY`] never forgets.
    horizon: u64,
    /// The profile file's `tuning.hunt_search_beyond_work_range` ([`Self::hunt_reach`]).
    hunt_search: HuntSearch,
    /// The profile's `food.split_settle_turns`: how long a pending split waits for its child.
    split_settle_turns: u32,
    /// The profile's `food.dead_row_turns`: the window a patch row is judged over
    /// ([`Realized::window`]).
    patch_window_turns: u32,
    /// The intents chosen on the last acted tick, and that tick.
    chosen: Option<(u64, BTreeSet<String>)>,
    /// The last tick each tile was in active sight — or first known of, for ground discovered
    /// before this process was watching.
    last_seen: HashMap<Tile, u64>,
    /// Alarms raised since the orchestrator last planned.
    alarms: Vec<Alarm>,
    /// Bands still walking toward a move target, and the intent the move was accepted under —
    /// whichever specialist proposed it ([`Memo::Move`]).
    move_targets: BTreeMap<u64, (Tile, String)>,
    /// The own bands the last observed frame carried, so a band not among them is *new*.
    known_bands: BTreeSet<u64>,
    /// Splits accepted and not yet matched to a child, by parent band — **several per parent**
    /// when the shape split it several ways in one turn, in the order they were accepted, which
    /// is the order the sim founds the children in (each `split_band` applies as it arrives).
    pending_splits: BTreeMap<u64, Vec<SplitPending>>,
    /// Children this seat split off and their sites, by child band.
    born_by_split: BTreeMap<u64, SplitBirth>,
    /// **The working-age a band had when the sim refused to split it.** The sim's floors
    /// (`founding_min_workers`, `founding_parent_min_workers`) are on every cohort, and *split to
    /// feed* sizes its crew by them; this is the belt behind them — a split can be refused for a
    /// reason the floors do not state, and what the frame then teaches is that a band of *this*
    /// size cannot split, so a split is asked for again only once the band has grown. Kept across
    /// the horizon: a refusal is a fact about the sim, not a sighting.
    split_refused: BTreeMap<u64, u32>,
    /// **Per band, the tile it last departed from on an accepted move, and when.** *Better
    /// ground* will not walk a band back onto it while it is remembered (decayed by the horizon).
    left_from: BTreeMap<u64, (Tile, u64)>,
    /// Last turn's `turns_of_food` per band, so "falling" is answerable.
    previous_runway: BTreeMap<u64, f32>,
    /// What each worked row ([`row_key`]) has realized.
    realized: BTreeMap<String, Realized>,
    /// What every worked row of each `kind` (`forage`, `hunt`, …) has realized per worker, summed,
    /// and over how many row-turns — the seat's experience of a whole web, the prior for a source
    /// of that web it has not worked.
    realized_by_kind: BTreeMap<String, (f32, u32)>,
    /// **The sim's crew-take curves**, per `(band, herd)` — the forecast every herd is ranked
    /// on ([`Self::crew_take`]), asked through the oracle and refreshed by key and cadence
    /// ([`Self::refresh_crew_takes`]).
    crew_takes: BTreeMap<(u64, String), CrewTakeEntry>,
    /// **The hypothetical-kit curves of an open outfitting window**, per `(band, herd)`
    /// ([`Self::refresh_outfit_takes`]). Apart from `crew_takes` so a curve priced for a kit not
    /// yet held never stands in for the held-kit curve a herd is ranked on as a source.
    outfit_takes: BTreeMap<(u64, String), CrewTakeCurve>,
}

impl SeatMemory {
    /// `horizon` is the difficulty's `memory_horizon_turns`; `split_settle_turns` and
    /// `patch_window_turns` the profile's `food.split_settle_turns` and `food.dead_row_turns` —
    /// passed here rather than to every `observe`, because they are facts about this seat and
    /// not about a frame.
    pub fn new(horizon: u64, split_settle_turns: u32, patch_window_turns: u32) -> Self {
        Self {
            horizon,
            split_settle_turns,
            patch_window_turns,
            ..Default::default()
        }
    }

    /// The memory searching `tiles` beyond each band's work range for herds — the profile file's
    /// `tuning.hunt_search_beyond_work_range`.
    pub fn with_hunt_search(mut self, tiles: u32) -> Self {
        self.hunt_search = HuntSearch(tiles);
        self
    }

    /// **How far from `band` a herd is one this seat hunts**: its work range plus the seat's own
    /// search radius beyond it. The seat's horizon, not a sim rule — past the work range the sim
    /// posts a work party that follows the herd anywhere.
    pub fn hunt_reach(&self, band: &PopulationCohortState) -> u32 {
        band.work_range + self.hunt_search.0
    }

    /// Fold one frame in: sightings, arrivals at move targets, the children of accepted splits,
    /// and `faction`'s rows that paid.
    pub fn observe(&mut self, view: &SeatView, faction: u32) {
        let tick = view.tick();
        self.observe_births(view, faction, tick);
        for band in view.own_bands(faction) {
            for row in band.labor_assignments.iter().filter(|row| row.workers > 0) {
                let key = key_of_row(band.band_id, row);
                let useful = useful_workers(row);
                let previous = self.realized.get(&key).copied();
                let (expected, window) = self.forecast_of_row(view, band.band_id, row);
                // ⛔ **THE SIM'S VERDICT IS PER TURN, SO THE MARK IT LEAVES MUST BE TOO.** A turn
                // the sim reports a useful crew is a turn the row is alive, whatever it was
                // yesterday — a bare-handed band's failed hunt must not blacklist the herd for the
                // rest of the run once the band has a kit. The count starts afresh, so the row is
                // judged on the record it has since made. **And the sums are the current crew's**:
                // a crew change restarts them, since the forecast being held to account is the
                // one this crew was staffed against.
                let (worked_turns, expected_sum, realized_sum) = match (useful, previous) {
                    (0, _) => (WORKED_DEAD_AT_ONCE, 0.0, 0.0),
                    (_, Some(previous))
                        if previous.worked_turns != WORKED_DEAD_AT_ONCE
                            && previous.crew == row.workers =>
                    {
                        (
                            previous.worked_turns + 1,
                            previous.expected_sum + expected,
                            previous.realized_sum + row.actual_yield,
                        )
                    }
                    _ => (WORKED_ONCE, expected, row.actual_yield),
                };
                // ⛔ **DIVIDED BY THE CREW THE SIM COUNTED, NOT THE CREW ASSIGNED.** On a hunt row
                // `useful_workers` is the crew-take plateau (`hunt_useful_workers`), and
                // `per_worker_yield` is a rate *up to* it: twelve hands on a plateau of two bring
                // home what two bring home, so dividing the take by twelve reads as a sixth of the
                // forecast and declares a perfectly good herd dead.
                let per_worker = (useful > 0).then(|| row.actual_yield / useful as f32);
                self.realized.insert(
                    key,
                    Realized {
                        per_worker,
                        worked_turns,
                        crew: row.workers,
                        expected_sum,
                        realized_sum,
                        window,
                    },
                );
                // Only a measurement joins the web's mean: a row nobody was useful on would
                // otherwise fold a `0.0` into every *other* source of its kind, for good.
                if let Some(per_worker) = per_worker {
                    let (sum, count) = self
                        .realized_by_kind
                        .entry(row.kind.clone())
                        .or_insert((0.0, 0));
                    *sum += per_worker;
                    *count += 1;
                }
            }
        }
        let grid = view.grid();
        for (index, sample) in view.snapshot.visibility_raster.samples.iter().enumerate() {
            if grid.width == 0 {
                break;
            }
            let tile = Tile::new(index as u32 % grid.width, index as u32 / grid.width);
            if *sample >= VISIBILITY_ACTIVE {
                self.last_seen.insert(tile, tick);
            } else if *sample >= VISIBILITY_DISCOVERED {
                self.last_seen.entry(tile).or_insert(tick);
            }
        }
        self.move_targets.retain(|band_id, (target, _)| {
            view.band(*band_id)
                .is_some_and(|cohort| band_tile(cohort) != *target)
        });
    }

    /// **What `row` was forecast to take this turn, and the window that forecast is trusted
    /// for.** A hunt row: the cached curve's `likely` (the rate that lands HOME) at the row's crew, and
    /// the turns until its first pack lands plus the turns one kill takes at that rate
    /// (`first_load + ceil(body_food / likely)`); `(0, 0)` with no curve or a crew the curve
    /// says takes nothing. A patch row: the hands the sim counted × `per_worker_yield` off the
    /// frame, capped by what the ground can give this turn, over the profile's
    /// `food.dead_row_turns`. Any other row (a pool, a scout) forecasts nothing.
    fn forecast_of_row(
        &self,
        view: &SeatView,
        band_id: u64,
        row: &LaborAssignmentState,
    ) -> (f32, u32) {
        match row.kind.as_str() {
            ROLE_HUNT => {
                let Some(curve) = self.crew_take(band_id, &row.fauna_id) else {
                    return (0.0, 0);
                };
                let likely = curve.likely(row.workers);
                if likely <= 0.0 {
                    return (0.0, 0);
                }
                // **The turns until the first pack lands, then the turns one kill takes at the rate
                // that lands home.** A herd past the work range is a party: it walks out and a pack
                // has to fill and walk back before anything is credited, so a row is not judged
                // before then (it read dead on the at-source kill window alone, its hands were
                // moved and the walk restarted).
                //
                // ⛔ **THE CURVE WAS PRICED WHERE THE HERD STOOD WHEN IT WAS ASKED; THE ROW
                // RESOLVES WHERE THE HERD STANDS NOW.** A herd steps before the labor pass runs, so
                // one on the apron's edge (a boar shuttling between two tiles, seed 37 t6) is priced
                // inside the apron, `first_load` 0, and then resolves one tile out: the crew spends
                // the turn walking, takes nothing, and a one-turn window calls the row dead. The
                // row's own `walk_tiles` is the distance the sim is actually walking it (`0` on a
                // local row), so the pack cannot land before the party has been out and back.
                let curve_first_load = curve
                    .row(row.workers)
                    .map_or(0, |at_crew| at_crew.first_load);
                let first_load = curve_first_load
                    .max(PARTY_LEGS * row.walk_tiles.div_ceil(BAND_MOVE_TILES_PER_TURN));
                (
                    likely,
                    first_load + (curve.body_food / likely).ceil().max(1.0) as u32,
                )
            }
            ROLE_FORAGE => {
                let Some(patch) = view.patch_at(Tile::new(row.target_x, row.target_y)) else {
                    return (0.0, 0);
                };
                let rate = patch.per_worker_yield;
                // ⛔ **THE HANDS THE SIM COUNTED, NOT THE HANDS ASSIGNED.** `workers_needed` is
                // the sim's *"minimum workers that would have produced this turn's take"*: the
                // hands above it were idle by the sim's own reading, and their idleness is the
                // surplus signal rule 1 reads, not a verdict on the ground. Forecast at the
                // whole crew, a patch stripped to its floor under fifteen hands read a tenth of
                // its forecast and was dead in one turn — every patch in seed 54's reach was
                // dead by t10, rule 1 fell silent with nine surplus hands, and the band split
                // twice and starved. A row the sim counted nobody on (it produced nothing) is
                // forecast at its whole crew, and is honestly poor.
                let counted = if row.workers_needed > 0 {
                    row.workers.min(row.workers_needed)
                } else {
                    row.workers
                };
                // ⛔ **CAPPED BY WHAT THE GROUND CAN GIVE THIS TURN**: the room above the Best
                // floor plus the floor's regrowth, in provisions. A patch standing at its floor
                // expects only its regrowth — which is what it pays — so the accounting cannot
                // call it poor for being at the floor; it is poor only when it pays under what
                // its stand could give.
                let ground = honest_ceiling(patch);
                ((counted as f32 * rate).min(ground), self.patch_window_turns)
            }
            _ => (0.0, 0),
        }
    }

    /// **Ask the oracle for the crew-take curve of every herd an own band could hunt**, within
    /// the tick's budget. A herd within [`Self::hunt_reach`] of a band is due a question when the band
    /// has no curve for it, when its key ([`CrewTakeKey`]: the kit, the band's attack under it,
    /// the units held, the biomass bucket) has changed, or when the one it has is
    /// [`CREW_TAKE_REFRESH_TURNS`] old. The herds never asked about come first, then the nearest;
    /// at most [`CREW_TAKE_ASKS_PER_TICK`] are asked and the rest wait for next tick. A herd
    /// whose animals are worth no food is never asked about.
    pub fn refresh_crew_takes(
        &mut self,
        view: &SeatView,
        faction: u32,
        oracle: &mut dyn CrewTakeOracle,
    ) -> CrewTakeAsks {
        let tick = view.tick();
        let grid = view.grid();
        // (never asked, distance, herd id, band id, key, ask)
        let mut due: Vec<(bool, u32, String, u64, CrewTakeKey, CrewTakeAsk)> = Vec::new();
        for band in view.own_bands(faction) {
            if band.working_age == 0 {
                continue;
            }
            for herd in view
                .snapshot
                .herds
                .iter()
                .filter(|herd| herd.huntable && herd.food_per_animal > 0.0)
            {
                let distance = grid.distance(band_tile(band), Tile::new(herd.x, herd.y));
                if distance > self.hunt_reach(band) {
                    continue;
                }
                let key = crew_take_key(view, band, herd);
                let entry = self.crew_takes.get(&(band.band_id, herd.id.clone()));
                let fresh = entry.is_some_and(|entry| {
                    entry.key == key && tick < entry.asked_tick + CREW_TAKE_REFRESH_TURNS
                });
                if fresh {
                    continue;
                }
                due.push((
                    entry.is_none(),
                    distance,
                    herd.id.clone(),
                    band.band_id,
                    key.clone(),
                    CrewTakeAsk {
                        faction,
                        band_id: band.band_id,
                        herd_id: herd.id.clone(),
                        kit_id: key.kit_id.clone(),
                        floor: CREW_TAKE_FLOOR,
                        max_workers: band.working_age,
                        food_per_animal: herd.food_per_animal,
                        assume_kit_held: false,
                    },
                ));
            }
        }
        due.sort_by(|a, b| {
            b.0.cmp(&a.0)
                .then_with(|| a.1.cmp(&b.1))
                .then_with(|| a.2.cmp(&b.2))
                .then_with(|| a.3.cmp(&b.3))
        });
        let mut asks = CrewTakeAsks {
            waiting: due.len().saturating_sub(CREW_TAKE_ASKS_PER_TICK as usize) as u32,
            ..Default::default()
        };
        for (_, _, herd_id, band_id, key, ask) in
            due.into_iter().take(CREW_TAKE_ASKS_PER_TICK as usize)
        {
            let started = Instant::now();
            let curve = oracle.crew_take(&ask);
            let took = started.elapsed();
            asks.asked += 1;
            asks.elapsed += took;
            asks.slowest = asks.slowest.max(took);
            debug!(
                tick,
                band = band_id,
                herd = %herd_id,
                answered = curve.is_some(),
                elapsed_ms = took.as_millis(),
                curve = ?curve.as_ref().map(|curve| curve.rows.iter().map(|row| row.likely).collect::<Vec<_>>()),
                "crew take asked"
            );
            self.crew_takes.insert(
                (band_id, herd_id),
                CrewTakeEntry {
                    key,
                    asked_tick: tick,
                    curve,
                },
            );
        }
        asks
    }

    /// **Ask the oracle what each herd a roster kit clears would give an outfitted band**, for
    /// every own band whose loadout window is open: the `HuntCrewTake` priced with
    /// `assume_kit_held`, under the kit the herd is hunted under (else the best clearing kit),
    /// for the whole working-age pool. Nearest herds first, at most [`OUTFIT_CREW_TAKE_ASKS`]
    /// across the seat; a band's earlier answers are dropped first, since a window is one frame
    /// and the curve is read only inside it. Returns the questions asked.
    pub fn refresh_outfit_takes(
        &mut self,
        view: &SeatView,
        faction: u32,
        oracle: &mut dyn CrewTakeOracle,
    ) -> u32 {
        let grid = view.grid();
        self.outfit_takes.clear();
        let mut due: Vec<(u32, String, u64, CrewTakeAsk)> = Vec::new();
        for band in view.own_bands(faction) {
            let open = band
                .loadout_window
                .as_ref()
                .is_some_and(|window| window.open);
            if !open || band.working_age == 0 {
                continue;
            }
            for herd in view
                .snapshot
                .herds
                .iter()
                .filter(|herd| herd.huntable && herd.food_per_animal > 0.0)
            {
                let distance = grid.distance(band_tile(band), Tile::new(herd.x, herd.y));
                if distance > self.hunt_reach(band) {
                    continue;
                }
                let Some(kit_id) = Food::outfit_kit_for(view, herd) else {
                    continue;
                };
                due.push((
                    distance,
                    herd.id.clone(),
                    band.band_id,
                    CrewTakeAsk {
                        faction,
                        band_id: band.band_id,
                        herd_id: herd.id.clone(),
                        kit_id,
                        floor: CREW_TAKE_FLOOR,
                        max_workers: band.working_age,
                        food_per_animal: herd.food_per_animal,
                        assume_kit_held: true,
                    },
                ));
            }
        }
        due.sort_by(|a, b| {
            a.0.cmp(&b.0)
                .then_with(|| a.1.cmp(&b.1))
                .then_with(|| a.2.cmp(&b.2))
        });
        let mut asked = 0;
        for (_, herd_id, band_id, ask) in due.into_iter().take(OUTFIT_CREW_TAKE_ASKS as usize) {
            asked += 1;
            if let Some(curve) = oracle.crew_take(&ask) {
                self.outfit_takes.insert((band_id, herd_id), curve);
            }
        }
        asked
    }

    /// The hypothetical-kit curve for `herd_id` as `band_id` would hunt it outfitted, when its
    /// window was open this tick and the oracle answered.
    pub fn outfit_take(&self, band_id: u64, herd_id: &str) -> Option<&CrewTakeCurve> {
        self.outfit_takes.get(&(band_id, herd_id.to_owned()))
    }

    /// Put a hypothetical-kit curve in the cache directly — the tests' short cut around the ask.
    #[cfg(test)]
    pub fn remember_outfit_take(&mut self, band_id: u64, herd_id: &str, curve: CrewTakeCurve) {
        self.outfit_takes
            .insert((band_id, herd_id.to_owned()), curve);
    }

    /// The cached crew-take curve for `herd_id` as `band_id` would hunt it, if the oracle has
    /// answered — a herd with none is not a source, and reads `unforecast` in the land reading.
    pub fn crew_take(&self, band_id: u64, herd_id: &str) -> Option<&CrewTakeCurve> {
        self.crew_takes
            .get(&(band_id, herd_id.to_owned()))
            .and_then(|entry| entry.curve.as_ref())
    }

    /// Put a row's accounting in the memory directly, as if the row had been worked - the tests'
    /// short cut around the turns.
    #[cfg(test)]
    pub fn remember_realized(&mut self, key: &str, record: Realized) {
        self.realized.insert(key.to_owned(), record);
    }

    /// Put a curve in the cache directly, as if the oracle had answered it this tick — the
    /// tests' short cut around the ask.
    #[cfg(test)]
    pub fn remember_crew_take(&mut self, band_id: u64, herd_id: &str, curve: CrewTakeCurve) {
        self.crew_takes.insert(
            (band_id, herd_id.to_owned()),
            CrewTakeEntry {
                key: CrewTakeKey {
                    kit_id: String::new(),
                    attack_bits: 0,
                    units: None,
                    bucket: 0,
                },
                asked_tick: 0,
                curve: Some(curve),
            },
        );
    }

    /// **A new own band standing where a parent with a pending split stands — and which is not
    /// that parent — is that split's child**, matched to the parent's **earliest** pending entry:
    /// the sim spawns children on the parent's tile the turn after the orders
    /// (`split_band_from_parent`), one per `split_band` in the order they arrived, and new bands
    /// are walked in the frame's (ascending id) order. A pending entry no child has matched
    /// within `split_settle_turns` is a refused split and is dropped. A child is remembered until
    /// it reaches its site, or the horizon passes.
    fn observe_births(&mut self, view: &SeatView, faction: u32, tick: u64) {
        let own: Vec<&PopulationCohortState> = view.own_bands(faction).collect();
        for child in own
            .iter()
            .filter(|band| !self.known_bands.contains(&band.band_id))
        {
            // ⛔ **A BAND IS NEVER ITS OWN CHILD.** `forget_after` clears `known_bands` and keeps
            // a pending split stamped at or before the rewind, so on the next `observe` every own
            // band reads as new — and the parent stands on its own split tile.
            let parent = self
                .pending_splits
                .iter()
                .filter(|(_, pending)| !pending.is_empty())
                .find(|(parent_id, _)| {
                    **parent_id != child.band_id
                        && view
                            .band(**parent_id)
                            .is_some_and(|parent| band_tile(parent) == band_tile(child))
                })
                .map(|(id, _)| *id);
            if let Some(parent_id) = parent {
                let pending = self
                    .pending_splits
                    .get_mut(&parent_id)
                    .map(|list| list.remove(0))
                    .expect("a non-empty list was found");
                if self
                    .pending_splits
                    .get(&parent_id)
                    .is_some_and(Vec::is_empty)
                {
                    self.pending_splits.remove(&parent_id);
                }
                self.born_by_split.insert(
                    child.band_id,
                    SplitBirth {
                        tick,
                        target: pending.target,
                    },
                );
            }
        }
        let settle = u64::from(self.split_settle_turns);
        let mut refused: Vec<u64> = Vec::new();
        for (parent, list) in self.pending_splits.iter_mut() {
            let before = list.len();
            list.retain(|pending| tick.saturating_sub(pending.tick) <= settle);
            if list.len() < before {
                refused.push(*parent);
            }
        }
        self.pending_splits.retain(|_, list| !list.is_empty());
        for parent in refused {
            // No child came: the sim refused the split. What it refused is a band of *this*
            // size, so the size is what is remembered.
            if let Some(band) = view.band(parent) {
                self.split_refused.insert(parent, band.working_age);
            }
        }
        let horizon = self.horizon;
        self.left_from.retain(|_, (_, left_at)| {
            horizon == NO_MEMORY_DECAY || tick.saturating_sub(*left_at) <= horizon
        });
        self.born_by_split.retain(|band_id, birth| {
            let unexpired =
                horizon == NO_MEMORY_DECAY || tick.saturating_sub(birth.tick) <= horizon;
            unexpired
                && view
                    .band(*band_id)
                    .is_some_and(|child| band_tile(child) != birth.target)
        });
        self.known_bands = own.iter().map(|band| band.band_id).collect();
    }

    /// The splits accepted on `band_id` that no child has yet appeared for, in the order they
    /// were accepted; empty when none is pending.
    pub fn pending_splits(&self, band_id: u64) -> &[SplitPending] {
        self.pending_splits.get(&band_id).map_or(&[], Vec::as_slice)
    }

    /// The earliest split accepted on `band_id` that no child has yet appeared for.
    pub fn pending_split(&self, band_id: u64) -> Option<&SplitPending> {
        self.pending_splits(band_id).first()
    }

    /// The birth record of `band_id`, if this seat split it off and it has not reached its site.
    pub fn born_by_split(&self, band_id: u64) -> Option<&SplitBirth> {
        self.born_by_split.get(&band_id)
    }

    /// The working-age `band_id` had when the sim last refused to split it, if it ever did.
    pub fn split_refused_at(&self, band_id: u64) -> Option<u32> {
        self.split_refused.get(&band_id).copied()
    }

    /// The tile `band_id` most recently departed on an accepted move, while remembered.
    pub fn left_from(&self, band_id: u64) -> Option<Tile> {
        self.left_from.get(&band_id).map(|(tile, _)| *tile)
    }

    /// The last tick `tile` was in active sight (or was first known of), undecayed — what the
    /// observation record reports so a viewer can say how stale a tile's reading is.
    pub fn last_seen(&self, tile: Tile) -> Option<u64> {
        self.last_seen.get(&tile).copied()
    }

    /// The alarms raised since the orchestrator last planned — what the next plan will weigh.
    pub fn pending_alarms(&self) -> &[Alarm] {
        &self.alarms
    }

    /// Whether `tile` counts as known at `now`: seen, and not longer ago than the horizon.
    pub fn is_known(&self, tile: Tile, now: u64) -> bool {
        match self.last_seen.get(&tile) {
            None => false,
            Some(_) if self.horizon == NO_MEMORY_DECAY => true,
            Some(seen) => now.saturating_sub(*seen) <= self.horizon,
        }
    }

    /// How many tiles within `radius` of `center` are known at `now`.
    pub fn known_tiles_within(
        &self,
        view: &SeatView,
        center: Tile,
        radius: u32,
        now: u64,
    ) -> usize {
        view.grid()
            .disk(center, radius)
            .into_iter()
            .filter(|tile| self.is_known(*tile, now))
            .count()
    }

    /// Whether `intent` was among last turn's choices.
    pub fn chosen_last_turn(&self, intent: &str) -> bool {
        self.chosen
            .as_ref()
            .is_some_and(|(_, intents)| intents.contains(intent))
    }

    /// Record this turn's accepted intents and what their memos say to remember: a move target
    /// (under the intent it was accepted with), or a split awaiting its child.
    pub fn record_choices(
        &mut self,
        tick: u64,
        choices: impl Iterator<Item = (String, Option<Memo>)>,
    ) {
        let mut intents = BTreeSet::new();
        for (intent, memo) in choices {
            match memo {
                Some(Memo::Move { band, target, from }) => {
                    self.move_targets.insert(band, (target, intent.clone()));
                    self.left_from.insert(band, (from, tick));
                }
                Some(Memo::Split {
                    band,
                    target,
                    workers,
                }) => {
                    self.pending_splits
                        .entry(band)
                        .or_default()
                        .push(SplitPending {
                            tick,
                            target,
                            workers,
                        });
                }
                None => {}
            }
            intents.insert(intent);
        }
        self.chosen = Some((tick, intents));
    }

    /// What the row under `key` has realized, if it has ever been worked.
    pub fn realized(&self, key: &str) -> Option<Realized> {
        self.realized.get(key).copied()
    }

    /// **WHAT THIS SEAT HAS MEASURED A HERD LANDING, AS A SHARE OF WHAT IT WAS FORECAST** - the hunt
    /// row's `realized_sum / expected_sum` once a window has run (`worked_turns >= window`, the
    /// first-load wait plus the turns one kill takes), `0` to `1`: a forecast is never raised by a
    /// lucky window, only cut by an unlucky one. `None` before the row has a completed window (no
    /// record yet: the forecast stands) and where the forecast was nothing. `Some(0.0)` is a window
    /// in which nothing landed - the dead row.
    pub fn herd_realization(&self, band_id: u64, herd_id: &str) -> Option<f32> {
        let record = self.realized(&row_key(band_id, "hunt", 0, 0, herd_id))?;
        (record.window > 0 && record.worked_turns >= record.window && record.expected_sum > 0.0)
            .then(|| (record.realized_sum / record.expected_sum).clamp(0.0, 1.0))
    }

    /// The mean per-worker take this seat has realized across every **measured** row of `kind`, if
    /// it has worked any — a weak prior for a source of that web it has not tried, and never a
    /// verdict on one: a source with its own observation, or absent one its own forecast, outranks
    /// it (`Food::rate`).
    pub fn realized_for_kind(&self, kind: &str) -> Option<f32> {
        self.realized_by_kind
            .get(kind)
            .filter(|(_, count)| *count > 0)
            .map(|(sum, count)| sum / *count as f32)
    }

    pub fn move_target(&self, band_id: u64) -> Option<Tile> {
        self.move_targets.get(&band_id).map(|(target, _)| *target)
    }

    /// The intent the band's standing move was accepted under (`land:move:<band>`,
    /// `food:settle:<band>`) — the commitment the arbiter will reward while it walks.
    pub fn move_intent(&self, band_id: u64) -> Option<&str> {
        self.move_targets
            .get(&band_id)
            .map(|(_, intent)| intent.as_str())
    }

    /// Whether `band`'s runway is below what it was last turn.
    pub fn runway_falling(&self, band_id: u64, runway_now: f32) -> bool {
        self.previous_runway
            .get(&band_id)
            .is_some_and(|previous| runway_now < *previous)
    }

    /// Remember this turn's runways for next turn's "falling".
    pub fn remember_runways(&mut self, view: &SeatView, faction: u32) {
        self.previous_runway = view
            .own_bands(faction)
            .map(|cohort| (cohort.band_id, view.runway_of(cohort)))
            .collect();
    }

    pub fn push_alarm(&mut self, alarm: Alarm) {
        self.alarms.push(alarm);
    }

    /// The alarms raised since the last plan, handed over once.
    pub fn take_alarms(&mut self) -> Vec<Alarm> {
        std::mem::take(&mut self.alarms)
    }

    /// A full frame at `tick` replaced the view: everything stamped later than it is gone, and
    /// the per-turn carry (runways, targets) is unknown again.
    pub fn forget_after(&mut self, tick: u64) {
        self.last_seen.retain(|_, seen| *seen <= tick);
        if self.chosen.as_ref().is_some_and(|(at, _)| *at > tick) {
            self.chosen = None;
        }
        self.alarms.retain(|alarm| alarm.since_tick <= tick);
        self.move_targets.clear();
        self.previous_runway.clear();
        self.realized.clear();
        self.realized_by_kind.clear();
        // The curves were answers about a world that is gone; the next tick asks afresh.
        self.crew_takes.clear();
        self.outfit_takes.clear();
        for list in self.pending_splits.values_mut() {
            list.retain(|pending| pending.tick <= tick);
        }
        self.pending_splits.retain(|_, list| !list.is_empty());
        self.born_by_split.retain(|_, birth| birth.tick <= tick);
        self.known_bands.clear();
        self.split_refused.clear();
        self.left_from.clear();
    }
}

/// What ingesting one frame did.
#[derive(Debug)]
pub enum FrameOutcome {
    /// A full frame replaced the view; `rewound` says whether it moved the world under the seat
    /// ([`rewinds`]) — the only case the brain is told to forget.
    Replaced { rewound: bool },
    /// A delta merged into the view.
    Applied,
    /// A delta did not name the frame held: the view is stale until a full frame arrives, and the
    /// caller should ask for one.
    ChainBroken(ApplyDeltaError),
    /// A delta arrived while a full frame was already being waited for; dropped.
    AwaitingFullFrame,
    /// The bytes were not a frame this build understands.
    Undecodable(DecodeError),
}

/// ⛔ **THE TICK ALREADY ACTED ON BELONGS TO ONE WORLD.** What a full frame may keep from the view
/// it replaces: the held `last_acted_tick`, but only while the incoming frame is the **same
/// world's** and no older than that tick.
///
/// A `new_game` or a load from the client's menu rebuilds the world under a live seat — the
/// launcher keeps this process (its faction is still in the roster) and `retain_claimed_seats`
/// keeps the claim — so the next full frame is tick 0 of a **new `world_epoch`**. Carrying the old
/// world's tick across it makes the turn loop's `tick <= acted` skip both `decide` and the
/// `Orders { Ready }` that follows it, for every turn up to the old world's last: the seat is
/// occupied and silent, and each of those turns waits out the server's `seat_turn_timeout_seconds`
/// before it is auto-submitted. A frame older than the acted tick is the same rebuild seen a
/// second way (or a rollback), and reads the same.
fn carried_acted_tick(held: &SeatView, incoming: &SnapshotHeader) -> Option<u64> {
    let acted = held.last_acted_tick?;
    let same_world = held.snapshot.header.world_epoch == incoming.world_epoch;
    (same_world && incoming.tick >= acted).then_some(acted)
}

/// **Whether a full frame moves the world under the seat** — a new `world_epoch` (a New Game,
/// a Load) or a tick behind the one held (a rollback). A full frame of the same epoch at the
/// held tick or later is the world the seat already stands in, republished: a `Resync` answered
/// after the world's own broadcast, a mid-turn recapture. Only a rewind is a reason to forget.
///
/// ⛔ **Forgetting on the republished frame was the tick-2 divergence.** The link asks `Resync`
/// on connect; when the world was built before the ask, the server answers with a second full
/// frame of tick 1 (`resync.published`), which lands after the seat has acted on the first. The
/// brain's `on_full_frame` then cleared `known_bands` (and the move targets, realized rates and
/// departure memory), so at tick 2 every band read as newborn and the pending split's birth was
/// pinned on the *parent* — which re-split, walked to settle itself, and the run parted from one
/// where the ask reached the server first (`resync.no_world`) for good: five of sixty seeds in
/// two sweeps of one build, seed 9 reading 0 working / 26 hunger deaths one time and 15 / 8 the
/// next.
fn rewinds(held: &SeatView, incoming: &SnapshotHeader) -> bool {
    held.snapshot.header.world_epoch != incoming.world_epoch
        || incoming.tick < held.snapshot.header.tick
}

/// The view plus the one piece of state the chain needs: whether a full frame is owed.
#[derive(Default)]
pub struct Perception {
    view: Option<SeatView>,
    awaiting_full_frame: bool,
}

impl Perception {
    pub fn view_mut(&mut self) -> Option<&mut SeatView> {
        self.view.as_mut()
    }

    /// Whether a resync has been requested and its full frame has not yet arrived.
    #[cfg(test)]
    fn awaiting_full_frame(&self) -> bool {
        self.awaiting_full_frame
    }

    /// Note that a full frame has been asked for, so deltas are dropped until it lands.
    pub fn expect_full_frame(&mut self) {
        self.awaiting_full_frame = true;
    }

    /// Fold one stream frame into the view.
    pub fn ingest(&mut self, bytes: &[u8]) -> FrameOutcome {
        match decode_frame_flatbuffer(bytes) {
            Ok(FramePayload::Snapshot(snapshot)) => {
                info!(
                    world_epoch = snapshot.header.world_epoch,
                    frame_seq = snapshot.header.frame_seq,
                    tick = snapshot.header.tick,
                    "full frame replaced the view"
                );
                let rewound = self
                    .view
                    .as_ref()
                    .is_some_and(|held| rewinds(held, &snapshot.header));
                let last_acted_tick = self
                    .view
                    .as_ref()
                    .and_then(|held| carried_acted_tick(held, &snapshot.header));
                self.view = Some(SeatView {
                    snapshot,
                    last_acted_tick,
                });
                self.awaiting_full_frame = false;
                FrameOutcome::Replaced { rewound }
            }
            Ok(FramePayload::Delta(delta)) => {
                if self.awaiting_full_frame {
                    return FrameOutcome::AwaitingFullFrame;
                }
                let Some(view) = self.view.as_mut() else {
                    // A delta before any full frame: the chain never started.
                    self.awaiting_full_frame = true;
                    return FrameOutcome::ChainBroken(ApplyDeltaError::BaseMismatch {
                        expected: 0,
                        got: delta.header.base_frame_seq,
                    });
                };
                match view.snapshot.apply_delta(&delta) {
                    Ok(()) => FrameOutcome::Applied,
                    Err(err) => {
                        warn!(%err, "delta chain broke; requesting a full frame");
                        self.awaiting_full_frame = true;
                        FrameOutcome::ChainBroken(err)
                    }
                }
            }
            Err(err) => FrameOutcome::Undecodable(err),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::orchestrator::AlarmKind;
    use crate::specialists::SPECIALIST_FOOD;
    use sim_runtime::{encode_delta_flatbuffer, encode_snapshot_flatbuffer, WorldDelta};

    const FIRST_FRAME: u64 = 3;
    const WIDTH: u32 = 4;
    const HEIGHT: u32 = 3;
    const HORIZON: u64 = 2;
    /// The turns a pending split waits for its child in these tests.
    const SETTLE: u32 = 3;
    /// The patch window these tests judge over: one turn, so a patch's accounting is read off
    /// one fold.
    const PATCH_WINDOW: u32 = 1;

    fn a_full_frame() -> Vec<u8> {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.frame_seq = FIRST_FRAME;
        encode_snapshot_flatbuffer(&snapshot)
    }

    /// A full frame of the world `epoch`, at `tick`.
    fn a_full_frame_of(epoch: u32, tick: u64) -> Vec<u8> {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.frame_seq = FIRST_FRAME;
        snapshot.header.world_epoch = epoch;
        snapshot.header.tick = tick;
        encode_snapshot_flatbuffer(&snapshot)
    }

    fn a_delta_on(base: u64) -> Vec<u8> {
        let mut delta = WorldDelta::default();
        delta.header.base_frame_seq = base;
        delta.header.frame_seq = base + 1;
        encode_delta_flatbuffer(&delta)
    }

    /// A view at `tick` whose raster has tile (1, 0) active, (2, 0) discovered, the rest unexplored.
    fn a_view_at(tick: u64) -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.header.tick = tick;
        snapshot.visibility_raster.width = WIDTH;
        snapshot.visibility_raster.height = HEIGHT;
        snapshot.visibility_raster.samples = vec![0; (WIDTH * HEIGHT) as usize];
        snapshot.visibility_raster.samples[1] = VISIBILITY_ACTIVE;
        snapshot.visibility_raster.samples[2] = VISIBILITY_DISCOVERED;
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    #[test]
    fn a_full_frame_replaces_and_a_chained_delta_applies() {
        let mut perception = Perception::default();
        assert!(matches!(
            perception.ingest(&a_full_frame()),
            FrameOutcome::Replaced { rewound: false }
        ));
        assert!(matches!(
            perception.ingest(&a_delta_on(FIRST_FRAME)),
            FrameOutcome::Applied
        ));
        assert_eq!(
            perception
                .view_mut()
                .expect("a view")
                .snapshot
                .header
                .frame_seq,
            FIRST_FRAME + 1
        );
    }

    /// ⛔ **A REBUILT WORLD IS NOT A MID-TURN RECAPTURE.** `new_game` and a load rebuild the world
    /// under a live seat, and the frame that follows is tick 0 of a new epoch. If the tick already
    /// acted on carried across it, the turn loop would skip `decide` — and the `Orders { Ready }`
    /// that follows it — for every turn up to the old world's last, and each of them would wait out
    /// the server's seat turn timeout with the seat occupied and silent.
    #[test]
    fn a_rebuilt_world_clears_the_tick_already_acted_on() {
        const OLD_EPOCH: u32 = 1;
        const NEW_EPOCH: u32 = 2;
        const ACTED_TICK: u64 = 40;
        const REBUILT_TICK: u64 = 0;

        let mut perception = Perception::default();
        perception.ingest(&a_full_frame_of(OLD_EPOCH, ACTED_TICK));
        perception.view_mut().expect("a view").last_acted_tick = Some(ACTED_TICK);

        // A mid-turn recapture of the same world: the same tick, already acted on, is not acted on
        // twice.
        perception.ingest(&a_full_frame_of(OLD_EPOCH, ACTED_TICK));
        assert_eq!(
            perception.view_mut().expect("a view").last_acted_tick,
            Some(ACTED_TICK)
        );

        // The rebuild: a new epoch at tick 0. The brain must act on it.
        perception.ingest(&a_full_frame_of(NEW_EPOCH, REBUILT_TICK));
        let view = perception.view_mut().expect("a view");
        assert_eq!(
            view.last_acted_tick, None,
            "the new world was never acted on"
        );
        // The turn loop's own guard (`main.rs`: `tick <= acted` skips the turn), inverted.
        assert!(
            view.last_acted_tick.is_none_or(|acted| view.tick() > acted),
            "the turn loop would skip this tick"
        );

        // A rebuild the epoch did not catch: time ran backwards, which reads the same.
        perception.view_mut().expect("a view").last_acted_tick = Some(ACTED_TICK);
        perception.ingest(&a_full_frame_of(NEW_EPOCH, REBUILT_TICK));
        assert_eq!(perception.view_mut().expect("a view").last_acted_tick, None);
    }

    #[test]
    fn a_delta_off_the_chain_breaks_it_and_deltas_are_dropped_until_a_full_frame() {
        let mut perception = Perception::default();
        perception.ingest(&a_full_frame());
        assert!(matches!(
            perception.ingest(&a_delta_on(FIRST_FRAME + 5)),
            FrameOutcome::ChainBroken(_)
        ));
        assert!(perception.awaiting_full_frame());
        assert!(matches!(
            perception.ingest(&a_delta_on(FIRST_FRAME)),
            FrameOutcome::AwaitingFullFrame
        ));
        assert!(matches!(
            perception.ingest(&a_full_frame()),
            FrameOutcome::Replaced { rewound: false }
        ));
        assert!(!perception.awaiting_full_frame());
    }

    /// The republished world is not a rewind: a second full frame of the same epoch at the same
    /// tick (a `Resync` answered after the broadcast) or a later one (a mid-turn recapture) keeps
    /// what the brain remembers; a lower tick or a new epoch is a rewind and forgets.
    #[test]
    fn only_a_new_epoch_or_an_earlier_tick_rewinds_the_seat() {
        const EPOCH: u32 = 1;
        const TICK: u64 = 7;
        let mut perception = Perception::default();
        perception.ingest(&a_full_frame_of(EPOCH, TICK));
        assert!(matches!(
            perception.ingest(&a_full_frame_of(EPOCH, TICK)),
            FrameOutcome::Replaced { rewound: false }
        ));
        assert!(matches!(
            perception.ingest(&a_full_frame_of(EPOCH, TICK + 1)),
            FrameOutcome::Replaced { rewound: false }
        ));
        assert!(matches!(
            perception.ingest(&a_full_frame_of(EPOCH, TICK)),
            FrameOutcome::Replaced { rewound: true }
        ));
        assert!(matches!(
            perception.ingest(&a_full_frame_of(EPOCH + 1, TICK + 5)),
            FrameOutcome::Replaced { rewound: true }
        ));
    }

    #[test]
    fn a_delta_before_any_full_frame_is_a_broken_chain() {
        let mut perception = Perception::default();
        assert!(matches!(
            perception.ingest(&a_delta_on(FIRST_FRAME)),
            FrameOutcome::ChainBroken(_)
        ));
    }

    #[test]
    fn sightings_decay_past_the_horizon_unless_it_is_zero() {
        let mut memory = SeatMemory::new(HORIZON, SETTLE, PATCH_WINDOW);
        memory.observe(&a_view_at(10), 1);
        let active = Tile::new(1, 0);
        let discovered = Tile::new(2, 0);
        let unexplored = Tile::new(3, 0);
        assert!(memory.is_known(active, 10));
        assert!(
            memory.is_known(discovered, 10),
            "discovered ground is known, dated now"
        );
        assert!(!memory.is_known(unexplored, 10));
        assert!(memory.is_known(active, 10 + HORIZON));
        assert!(
            !memory.is_known(active, 10 + HORIZON + 1),
            "older than the horizon"
        );
        assert_eq!(
            memory.known_tiles_within(&a_view_at(10), Tile::new(1, 0), 1, 10),
            2
        );
        let mut forever = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        forever.observe(&a_view_at(10), 1);
        assert!(forever.is_known(active, 10_000));
    }

    #[test]
    fn a_full_frame_forgets_what_was_stamped_after_it() {
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.observe(&a_view_at(10), 1);
        memory.record_choices(
            10,
            [
                ("food:assign:1".to_owned(), None),
                (
                    "land:move:7".to_owned(),
                    Some(Memo::Move {
                        band: 7,
                        target: Tile::new(2, 2),
                        from: Tile::new(1, 1),
                    }),
                ),
                (
                    "food:split:8".to_owned(),
                    Some(Memo::Split {
                        band: 8,
                        target: Tile::new(3, 1),
                        workers: 5,
                    }),
                ),
            ]
            .into_iter(),
        );
        memory.push_alarm(Alarm {
            specialist: SPECIALIST_FOOD,
            kind: AlarmKind::FoodShort,
            since_tick: 10,
        });
        assert!(memory.chosen_last_turn("food:assign:1"));
        assert_eq!(memory.move_target(7), Some(Tile::new(2, 2)));
        assert_eq!(memory.move_intent(7), Some("land:move:7"));
        assert!(memory.pending_split(8).is_some());
        memory.forget_after(9);
        assert!(!memory.is_known(Tile::new(1, 0), 9));
        assert!(!memory.chosen_last_turn("food:assign:1"));
        assert_eq!(memory.move_target(7), None);
        assert_eq!(memory.pending_split(8), None);
        assert!(memory.take_alarms().is_empty());
    }

    /// The split bookkeeping: an accepted `food:split` is pending on the parent; the next frame's
    /// new own band on the parent's tile is its child, remembered with the site until it arrives;
    /// a pending entry no child answers within `split_settle_turns` is a refused split, dropped.
    #[test]
    fn a_pending_split_becomes_a_birth_on_the_next_frames_new_band_and_expires_unanswered() {
        const FACTION: u32 = 1;
        const PARENT: u64 = 7;
        const CHILD: u64 = 8;
        let site = Tile::new(3, 1);
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: PARENT,
            current_x: 1,
            current_y: 1,
            ..Default::default()
        });
        memory.observe(&view, FACTION);
        memory.record_choices(
            10,
            [(
                "food:split:7".to_owned(),
                Some(Memo::Split {
                    band: PARENT,
                    target: site,
                    workers: 5,
                }),
            )]
            .into_iter(),
        );
        assert_eq!(
            memory.pending_split(PARENT),
            Some(&SplitPending {
                tick: 10,
                target: site,
                workers: 5
            })
        );
        // Next frame: the child stands on the parent's tile.
        view.snapshot.header.tick = 11;
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: CHILD,
            current_x: 1,
            current_y: 1,
            ..Default::default()
        });
        memory.observe(&view, FACTION);
        assert_eq!(memory.pending_split(PARENT), None, "answered");
        assert_eq!(
            memory.born_by_split(CHILD),
            Some(&SplitBirth {
                tick: 11,
                target: site
            })
        );
        assert_eq!(memory.born_by_split(PARENT), None);
        // The child arrives at its site: the birth record is done.
        view.snapshot.header.tick = 14;
        let child = &mut view.snapshot.populations[1];
        child.current_x = site.x;
        child.current_y = site.y;
        memory.observe(&view, FACTION);
        assert_eq!(memory.born_by_split(CHILD), None, "arrived");

        // A split the sim refused: no new band ever appears, and the entry expires.
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut view = a_view_at(20);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: PARENT,
            working_age: 10,
            ..Default::default()
        });
        memory.observe(&view, FACTION);
        assert_eq!(memory.split_refused_at(PARENT), None);
        memory.record_choices(
            20,
            [(
                "food:split:7".to_owned(),
                Some(Memo::Split {
                    band: PARENT,
                    target: site,
                    workers: 5,
                }),
            )]
            .into_iter(),
        );
        view.snapshot.header.tick = 20 + u64::from(SETTLE);
        memory.observe(&view, FACTION);
        assert!(memory.pending_split(PARENT).is_some(), "still waiting");
        view.snapshot.header.tick = 20 + u64::from(SETTLE) + 1;
        memory.observe(&view, FACTION);
        assert_eq!(memory.pending_split(PARENT), None, "refused, forgotten");
        // …and what was refused — a band of ten — is remembered, across the horizon.
        assert_eq!(memory.split_refused_at(PARENT), Some(10));
        view.snapshot.header.tick = 200;
        memory.observe(&view, FACTION);
        assert_eq!(
            memory.split_refused_at(PARENT),
            Some(10),
            "a fact, not a sighting"
        );
        memory.forget_after(19);
        assert_eq!(memory.split_refused_at(PARENT), None);
    }

    /// **A rewind never makes a parent its own child.** `forget_after` keeps a pending split
    /// stamped at or before the rewind and clears `known_bands`, so the next `observe` reads every
    /// own band as new — the parent included, standing on its own split tile. It is not matched;
    /// a genuine child on that tile still is.
    #[test]
    fn after_a_rewind_the_parent_is_not_matched_as_its_own_split_child() {
        const FACTION: u32 = 1;
        const PARENT: u64 = 7;
        const CHILD: u64 = 8;
        const SPLIT_TICK: u64 = 10;
        let site = Tile::new(3, 1);
        let band_at = |band_id: u64| PopulationCohortState {
            faction: FACTION,
            band_id,
            current_x: 1,
            current_y: 1,
            ..Default::default()
        };
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut view = a_view_at(SPLIT_TICK);
        view.snapshot.populations.push(band_at(PARENT));
        memory.observe(&view, FACTION);
        memory.record_choices(
            SPLIT_TICK,
            [(
                "food:split:7".to_owned(),
                Some(Memo::Split {
                    band: PARENT,
                    target: site,
                    workers: 5,
                }),
            )]
            .into_iter(),
        );
        // The world republished at the split's tick: only the parent, which reads as new.
        memory.forget_after(SPLIT_TICK);
        memory.observe(&view, FACTION);
        assert_eq!(memory.born_by_split(PARENT), None, "not its own child");
        assert!(memory.pending_split(PARENT).is_some(), "still waiting");
        // Rewound again, and the next frame carries the child: both read as new, the child
        // alone is the birth.
        memory.forget_after(SPLIT_TICK);
        view.snapshot.header.tick = SPLIT_TICK + 1;
        view.snapshot.populations.push(band_at(CHILD));
        memory.observe(&view, FACTION);
        assert_eq!(memory.born_by_split(PARENT), None);
        assert_eq!(
            memory.born_by_split(CHILD),
            Some(&SplitBirth {
                tick: SPLIT_TICK + 1,
                target: site
            })
        );
        assert_eq!(memory.pending_split(PARENT), None, "answered");
    }

    /// The tile a band departed on an accepted move is remembered for the horizon, so *better
    /// ground* cannot walk it straight back; a full frame forgets it.
    #[test]
    fn the_tile_a_band_left_is_remembered_for_the_horizon_and_forgotten_by_a_full_frame() {
        const BAND: u64 = 7;
        let from = Tile::new(1, 1);
        let mut memory = SeatMemory::new(HORIZON, SETTLE, PATCH_WINDOW);
        memory.record_choices(
            10,
            [(
                "land:move:7".to_owned(),
                Some(Memo::Move {
                    band: BAND,
                    target: Tile::new(2, 2),
                    from,
                }),
            )]
            .into_iter(),
        );
        assert_eq!(memory.left_from(BAND), Some(from));
        memory.observe(&a_view_at(10 + HORIZON), 1);
        assert_eq!(memory.left_from(BAND), Some(from), "within the horizon");
        memory.observe(&a_view_at(10 + HORIZON + 1), 1);
        assert_eq!(memory.left_from(BAND), None, "older than the horizon");
        let mut forever = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        forever.record_choices(
            10,
            [(
                "land:move:7".to_owned(),
                Some(Memo::Move {
                    band: BAND,
                    target: Tile::new(2, 2),
                    from,
                }),
            )]
            .into_iter(),
        );
        forever.observe(&a_view_at(10_000), 1);
        assert_eq!(forever.left_from(BAND), Some(from));
        forever.forget_after(9);
        assert_eq!(forever.left_from(BAND), None);
    }

    #[test]
    fn a_runway_is_falling_only_against_a_remembered_one_and_a_target_clears_on_arrival() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(!memory.runway_falling(BAND, 5.0), "nothing remembered yet");
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            turns_of_food: 8.0,
            current_x: 2,
            current_y: 2,
            ..Default::default()
        });
        memory.remember_runways(&view, FACTION);
        assert!(memory.runway_falling(BAND, 7.0));
        assert!(!memory.runway_falling(BAND, 8.0));
        memory.record_choices(
            10,
            [(
                "land:move:7".to_owned(),
                Some(Memo::Move {
                    band: BAND,
                    target: Tile::new(2, 2),
                    from: Tile::new(2, 2),
                }),
            )]
            .into_iter(),
        );
        memory.observe(&view, FACTION);
        assert_eq!(
            memory.move_target(BAND),
            None,
            "the band stands on its target"
        );
    }

    #[test]
    fn a_worked_row_is_measured_and_a_useless_hunt_crew_is_dead_at_once() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            labor_assignments: vec![
                LaborAssignmentState {
                    kind: "forage".into(),
                    target_x: 4,
                    target_y: 2,
                    workers: 3,
                    actual_yield: 0.6,
                    ..Default::default()
                },
                LaborAssignmentState {
                    kind: "hunt".into(),
                    fauna_id: "herd_9".into(),
                    workers: 5,
                    actual_yield: 0.0,
                    hunt_useful_workers: 0,
                    ..Default::default()
                },
            ],
            ..Default::default()
        });
        let patch = row_key(BAND, "forage", 4, 2, "");
        let herd = row_key(BAND, "hunt", 0, 0, "herd_9");
        assert_eq!(memory.realized(&patch), None, "never worked");
        memory.observe(&view, FACTION);
        memory.observe(&view, FACTION);
        assert_eq!(
            memory.realized(&patch),
            Some(Realized {
                per_worker: Some(0.2),
                worked_turns: 2,
                crew: 3,
                // The fixture carries no patch row at 4,2: the forecast is nothing, and a row
                // forecast nothing has no window to be judged over.
                expected_sum: 0.0,
                realized_sum: 1.2,
                window: 0,
            })
        );
        assert_eq!(
            memory.realized(&herd),
            Some(Realized {
                // ⛔ Not `Some(0.0)`: no crew was useful, so the turn measured nothing.
                per_worker: None,
                worked_turns: WORKED_DEAD_AT_ONCE,
                crew: 5,
                expected_sum: 0.0,
                realized_sum: 0.0,
                window: 0,
            })
        );
        assert_eq!(
            memory.realized_for_kind("hunt"),
            None,
            "a row nobody was useful on is not folded into the web's mean"
        );
        view.snapshot.populations[0].labor_assignments.clear();
        memory.observe(&view, FACTION);
        assert_eq!(
            memory.realized(&herd).map(|r| r.worked_turns),
            Some(WORKED_DEAD_AT_ONCE),
            "an emptied row keeps its record"
        );
        assert_eq!(
            memory.realized_for_kind("forage"),
            Some(0.2),
            "the web's mean over its row-turns"
        );
        assert_eq!(memory.realized_for_kind("scout"), None);
        memory.forget_after(9);
        assert_eq!(memory.realized(&herd), None);
        assert_eq!(memory.realized_for_kind("forage"), None);
    }

    /// ⛔ **A yield-per-worker observation with a zero denominator is not evidence.** A hunt the
    /// sim marks `hunt_useful_workers == 0` did not happen; folding its `0.0` into the web's mean
    /// once said "hunting pays nothing" about every other herd, for the rest of the run.
    #[test]
    fn a_useless_hunt_row_is_no_evidence_about_the_web_it_belongs_to() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            labor_assignments: vec![LaborAssignmentState {
                kind: "hunt".into(),
                fauna_id: "herd_9".into(),
                workers: 12,
                actual_yield: 0.0,
                hunt_useful_workers: 0,
                ..Default::default()
            }],
            ..Default::default()
        });
        memory.observe(&view, FACTION);
        assert_eq!(memory.realized_for_kind("hunt"), None);
        // A hunt a crew *was* useful on is a measurement, and the only one the mean holds.
        view.snapshot.populations[0]
            .labor_assignments
            .push(LaborAssignmentState {
                kind: "hunt".into(),
                fauna_id: "herd_11".into(),
                workers: 4,
                actual_yield: 0.8,
                hunt_useful_workers: 4,
                ..Default::default()
            });
        memory.observe(&view, FACTION);
        assert_eq!(memory.realized_for_kind("hunt"), Some(0.2));
    }

    /// ⛔ **THE PLATEAU IS THE DENOMINATOR, NOT THE HEADCOUNT.** A hunt row's `per_worker_yield` is
    /// a rate up to `hunt_useful_workers` — the crew-take plateau (`core_sim/src/fauna.rs`) — so an
    /// over-staffed row takes what the plateau takes. Divided by the twelve hands assigned it reads
    /// as a sixth of what the sim forecast, which is under every profile's `poor_yield_fraction`,
    /// and the herd is declared dead and blacklisted. `Food::idle_hands` staffs rows without
    /// consulting the plateau, so the brain manufactures exactly this row.
    #[test]
    fn a_hunt_row_is_measured_against_its_useful_crew_not_its_headcount() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        const ASSIGNED: u32 = 12;
        const PLATEAU: u32 = 2;
        const TAKE: f32 = 3.0;
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            labor_assignments: vec![LaborAssignmentState {
                kind: "hunt".into(),
                fauna_id: "herd_9".into(),
                workers: ASSIGNED,
                actual_yield: TAKE,
                hunt_useful_workers: PLATEAU,
                ..Default::default()
            }],
            ..Default::default()
        });
        memory.observe(&view, FACTION);
        assert_eq!(
            memory
                .realized(&row_key(BAND, "hunt", 0, 0, "herd_9"))
                .and_then(|realized| realized.per_worker),
            Some(TAKE / PLATEAU as f32),
            "the take divided by the crew the sim counted"
        );
        assert_eq!(
            memory.realized_for_kind("hunt"),
            Some(TAKE / PLATEAU as f32)
        );
    }

    /// ⛔ **A DEAD ROW IS DEAD FOR THAT TURN, NOT FOR THE RUN.** `hunt_useful_workers` is a
    /// per-turn verdict: a bare-handed band cannot work a defended herd, and the same band with a
    /// kit can. Carrying the marking forward struck the herd off `reachable_sources` for the rest
    /// of the run — the row-level twin of the web-level veto `realized_for_kind` already guards.
    #[test]
    fn a_row_the_sim_reports_a_useful_crew_on_again_is_no_longer_dead() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            labor_assignments: vec![LaborAssignmentState {
                kind: "hunt".into(),
                fauna_id: "herd_9".into(),
                workers: 4,
                actual_yield: 0.0,
                hunt_useful_workers: 0,
                ..Default::default()
            }],
            ..Default::default()
        });
        let herd = row_key(BAND, "hunt", 0, 0, "herd_9");
        memory.observe(&view, FACTION);
        assert_eq!(
            memory.realized(&herd).map(|realized| realized.worked_turns),
            Some(WORKED_DEAD_AT_ONCE)
        );
        // The band has a kit now, and the sim counts the crew.
        let row = &mut view.snapshot.populations[0].labor_assignments[0];
        row.hunt_useful_workers = 4;
        row.actual_yield = 2.0;
        memory.observe(&view, FACTION);
        assert_eq!(
            memory.realized(&herd),
            Some(Realized {
                per_worker: Some(0.5),
                worked_turns: WORKED_ONCE,
                crew: 4,
                // No curve for the herd: the forecast is nothing and the row is never poor.
                expected_sum: 0.0,
                realized_sum: 2.0,
                window: 0,
            }),
            "the marking is cleared and the record starts from this turn"
        );
        assert!(!memory.realized(&herd).unwrap().dead_under(0.25));
    }

    /// **A patch is forecast at the hands the sim counted.** Fifteen hands on a stripped patch
    /// the sim says needed six take six hands' worth: forecast at fifteen that is a tenth and
    /// the patch is dead in one turn; forecast at six it is exactly what was expected. A row
    /// the sim counted nobody on — it produced nothing — is forecast at its whole crew and dead.
    #[test]
    fn a_patch_row_is_forecast_at_the_hands_the_sim_counted() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        const RATE: f32 = 0.6;
        let patch = row_key(BAND, "forage", 4, 2, "");
        let mut view = a_view_at(10);
        // A stand well above its floor: room 50 and a regrowth of 1, so the ground's cap of 51
        // is not what bounds these crews.
        view.snapshot.forage_patches.push(ForagePatchState {
            x: 4,
            y: 2,
            per_worker_yield: RATE,
            biomass: 100.0,
            carrying_capacity: 100.0,
            provisions_per_biomass: 1.0,
            regrowth_samples: vec![1.0, 1.0],
            ..Default::default()
        });
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            labor_assignments: vec![LaborAssignmentState {
                kind: "forage".into(),
                target_x: 4,
                target_y: 2,
                workers: 15,
                workers_needed: 6,
                actual_yield: 6.0 * RATE,
                ..Default::default()
            }],
            ..Default::default()
        });
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.observe(&view, FACTION);
        let stripped = memory.realized(&patch).unwrap();
        assert_eq!(stripped.expected_sum, 6.0 * RATE);
        assert!(
            !stripped.dead_under(0.25),
            "the crew was wrong, not the ground"
        );
        let row = &mut view.snapshot.populations[0].labor_assignments[0];
        row.workers_needed = 0;
        row.actual_yield = 0.0;
        let mut barren = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        barren.observe(&view, FACTION);
        let nothing = barren.realized(&patch).unwrap();
        assert_eq!(nothing.expected_sum, 15.0 * RATE);
        assert!(nothing.dead_under(0.25), "it produced nothing for fifteen");
    }

    /// **A patch's expectation is capped by what the ground can give.** A full crew on a patch
    /// standing at its Best floor is forecast the floor's regrowth and nothing more — which is
    /// what the patch pays — so it is never dead for standing at the floor; and the window is
    /// the profile's `food.dead_row_turns`, so a patch paying nothing is judged only once that
    /// many turns at its crew have run.
    #[test]
    fn a_patch_at_its_floor_paying_its_regrowth_is_never_dead_and_the_window_is_the_lever() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        const REGROWTH: f32 = 0.8;
        const WINDOW: u32 = 3;
        let patch = row_key(BAND, "forage", 4, 2, "");
        let mut view = a_view_at(10);
        view.snapshot.forage_patches.push(ForagePatchState {
            x: 4,
            y: 2,
            per_worker_yield: 0.6,
            biomass: 50.0,
            carrying_capacity: 100.0,
            provisions_per_biomass: 1.0,
            regrowth_samples: vec![REGROWTH, REGROWTH],
            ..Default::default()
        });
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            labor_assignments: vec![LaborAssignmentState {
                kind: "forage".into(),
                target_x: 4,
                target_y: 2,
                workers: 12,
                workers_needed: 12,
                actual_yield: REGROWTH,
                ..Default::default()
            }],
            ..Default::default()
        });
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, WINDOW);
        for turn in 1..=6 {
            memory.observe(&view, FACTION);
            let record = memory.realized(&patch).unwrap();
            assert_eq!(record.window, WINDOW);
            assert_eq!(record.expected_sum, REGROWTH * turn as f32);
            assert!(
                !record.dead_under(0.25),
                "turn {turn}: it pays what its stand gives"
            );
        }
        // The same stand paying nothing: poor, but not judged before the window has run.
        view.snapshot.populations[0].labor_assignments[0].actual_yield = 0.0;
        let mut barren = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, WINDOW);
        for turn in 1..=WINDOW {
            barren.observe(&view, FACTION);
            let record = barren.realized(&patch).unwrap();
            assert_eq!(record.dead_under(0.25), turn == WINDOW, "turn {turn}");
        }
    }

    /// A hunt row `crew` hunters on `herd_9` of band [`BAND`] paying `actual_yield` this turn.
    fn a_hunt_of(view: &mut SeatView, crew: u32, actual_yield: f32) {
        let band = &mut view.snapshot.populations[0];
        band.labor_assignments = vec![LaborAssignmentState {
            kind: "hunt".into(),
            fauna_id: "herd_9".into(),
            workers: crew,
            actual_yield,
            hunt_useful_workers: crew,
            ..Default::default()
        }];
    }

    /// **A far row is judged only once its first pack could have landed**: its window is the
    /// turns until that pack (`first_load`: the walk out and the pack filling) plus the turns one
    /// kill takes at the rate that lands home. The same row read dead after the kill window alone
    /// and its hands were moved before anything could have been credited.
    #[test]
    fn a_far_hunt_row_is_not_judged_before_its_first_pack_lands() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        const CREW: u32 = 5;
        const LIKELY: f32 = 0.3;
        const BODY_FOOD: f32 = 0.8;
        const FIRST_LOAD: u32 = 4;
        const KILL_WINDOW: u32 = 3;
        const FRACTION: f32 = 0.25;
        let herd = row_key(BAND, "hunt", 0, 0, "herd_9");
        let mut curve = crate::oracle::curve_of(&[(1, 0.1), (5, LIKELY)], BODY_FOOD);
        for row in &mut curve.rows {
            row.first_load = FIRST_LOAD;
        }
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.remember_crew_take(BAND, "herd_9", curve);
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            ..Default::default()
        });
        a_hunt_of(&mut view, CREW, 0.0);
        for turn in 1..=(FIRST_LOAD + KILL_WINDOW) {
            memory.observe(&view, FACTION);
            let record = memory.realized(&herd).unwrap();
            assert_eq!(record.window, FIRST_LOAD + KILL_WINDOW);
            assert_eq!(record.worked_turns, turn);
            assert_eq!(
                record.dead_under(FRACTION),
                turn >= FIRST_LOAD + KILL_WINDOW,
                "turn {turn}: nothing has landed, and the row is dead only once the window ran"
            );
        }
    }

    /// ⛔ **A HERD ON THE APRON'S EDGE STEPS OUT BEFORE THE ROW RESOLVES.** The curve was asked
    /// with the herd inside the work range (`first_load` 0, a one-turn kill window); the labor pass
    /// runs after the herd moves, so the row resolves as a party one tile out, spends its first turn
    /// walking and takes nothing. Judged on the stale curve it read dead after that one turn (seed
    /// 37, band 4, t7: "took 0.00 of 2.34 expected over 1 turns"). The row's own `walk_tiles` is the
    /// distance it is really walking, so the window waits out the walk out and back.
    #[test]
    fn a_row_that_resolved_a_tile_past_the_apron_is_not_dead_after_its_walk_out_turn() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        const CREW: u32 = 5;
        const LIKELY: f32 = 2.34;
        const BODY_FOOD: f32 = 2.0;
        const WALK_TILES: u32 = 1;
        const KILL_WINDOW: u32 = 1;
        const FRACTION: f32 = 0.25;
        let herd = row_key(BAND, "hunt", 0, 0, "herd_9");
        // Priced inside the apron: first_load 0.
        let curve = crate::oracle::curve_of(&[(1, 0.5), (5, LIKELY)], BODY_FOOD);
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.remember_crew_take(BAND, "herd_9", curve);
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            ..Default::default()
        });
        a_hunt_of(&mut view, CREW, 0.0);
        view.snapshot.populations[0].labor_assignments[0].walk_tiles = WALK_TILES;
        let window = PARTY_LEGS * WALK_TILES.div_ceil(BAND_MOVE_TILES_PER_TURN) + KILL_WINDOW;
        for turn in 1..=window {
            memory.observe(&view, FACTION);
            let record = memory.realized(&herd).unwrap();
            assert_eq!(record.window, window);
            assert_eq!(
                record.dead_under(FRACTION),
                turn >= window,
                "turn {turn}: a party's first turn is the walk, and the row is dead only once \
                 the pack could have landed"
            );
        }
    }

    /// ⛔ **A HUNT IS JUDGED OVER THE TURNS ONE KILL TAKES, NOT PER TURN.** Five hunters the sim
    /// says likely bring home 0.3 a turn off a herd whose animals are 0.8 food each are due a
    /// kill every third turn (`ceil(0.8 / 0.3)`): two turns of nothing are not yet a verdict,
    /// three are — unless the third lands the animal, which is the whole of what was forecast.
    /// Per-turn, seed 54's boar row read poor on its first zero turn and was emptied before the
    /// kill it was three turns from.
    #[test]
    fn a_hunt_row_is_accounted_over_its_kill_window() {
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        const CREW: u32 = 5;
        const LIKELY: f32 = 0.3;
        const BODY_FOOD: f32 = 0.8;
        const FRACTION: f32 = 0.25;
        let herd = row_key(BAND, "hunt", 0, 0, "herd_9");
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.remember_crew_take(
            BAND,
            "herd_9",
            crate::oracle::curve_of(&[(1, 0.1), (5, LIKELY)], BODY_FOOD),
        );
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            ..Default::default()
        });
        a_hunt_of(&mut view, CREW, 0.0);
        memory.observe(&view, FACTION);
        let first = memory.realized(&herd).unwrap();
        assert_eq!((first.crew, first.window, first.worked_turns), (CREW, 3, 1));
        assert_eq!(first.expected_sum, LIKELY);
        assert!(!first.dead_under(FRACTION), "turn 1: the kill is not due");
        memory.observe(&view, FACTION);
        let second = memory.realized(&herd).unwrap();
        assert_eq!(second.worked_turns, 2);
        assert!(!second.dead_under(FRACTION), "turn 2: still not due");
        // The same record, forked: a third zero turn is dead; a third turn landing the animal
        // is not.
        let mut starved = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        starved.remember_crew_take(
            BAND,
            "herd_9",
            crate::oracle::curve_of(&[(1, 0.1), (5, LIKELY)], BODY_FOOD),
        );
        for _ in 0..3 {
            starved.observe(&view, FACTION);
        }
        let third = starved.realized(&herd).unwrap();
        assert_eq!(third.worked_turns, 3);
        assert!(third.dead_under(FRACTION), "turn 3 with nothing: dead");
        assert_eq!(
            third.accounting(),
            "took 0.00 of 0.90 expected over 3 turns"
        );
        a_hunt_of(&mut view, CREW, BODY_FOOD);
        memory.observe(&view, FACTION);
        let landed = memory.realized(&herd).unwrap();
        assert_eq!(landed.worked_turns, 3);
        assert_eq!(landed.realized_sum, BODY_FOOD);
        assert!(!landed.dead_under(FRACTION), "the kill landed on turn 3");
        // A crew change restarts the accounting.
        a_hunt_of(&mut view, CREW + 1, 0.0);
        memory.observe(&view, FACTION);
        let restaffed = memory.realized(&herd).unwrap();
        assert_eq!((restaffed.crew, restaffed.worked_turns), (CREW + 1, 1));
        assert_eq!(restaffed.realized_sum, 0.0);
    }

    /// **An open outfitting window asks the hypothetical-kit curve of every herd a roster kit
    /// clears**, nearest first, within [`OUTFIT_CREW_TAKE_ASKS`] and with `assume_kit_held`; a
    /// band whose window is shut asks nothing; the answers sit apart from the held-kit curves.
    #[test]
    fn an_open_window_asks_the_hypothetical_curve_of_every_herd_a_kit_clears() {
        use crate::oracle::{curve_of, Canned};
        use sim_runtime::{HerdTelemetryState, KitOptionState};
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        let mut view = a_view_at(10);
        view.snapshot.kits.push(KitOptionState {
            id: "big_game".into(),
            jobs: vec!["hunt".into()],
            attack: 20.0,
            ..Default::default()
        });
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            current_x: 4,
            current_y: 4,
            working_age: 12,
            loadout_window: Some(sim_runtime::BandLoadoutWindowState {
                open: true,
                ..Default::default()
            }),
            ..Default::default()
        });
        let herd = |id: &str, x: u32, defense: f32| HerdTelemetryState {
            id: id.into(),
            x,
            y: 4,
            huntable: true,
            food_per_animal: 0.24,
            biomass: 50.0,
            carrying_capacity: 100.0,
            default_kit_id: "big_game".into(),
            defense,
            ..Default::default()
        };
        // Two in reach, one beyond it, one no kit clears.
        view.snapshot.herds = vec![
            herd("near", 4, 0.0),
            herd("next", 5, 0.0),
            herd("far", 20, 0.0),
            herd("armoured", 6, 99.0),
        ];
        let mut oracle = Canned::new()
            .with("near", curve_of(&[(1, 0.3)], 0.24))
            .with("next", curve_of(&[(1, 0.4)], 0.24));
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let asked = memory.refresh_outfit_takes(&view, FACTION, &mut oracle);
        assert_eq!(asked, 2);
        assert!(oracle.asked.iter().all(|ask| ask.assume_kit_held));
        assert_eq!(oracle.asked[0].herd_id, "near");
        assert_eq!(oracle.asked[0].max_workers, 12);
        assert_eq!(
            memory.outfit_take(BAND, "near").map(|c| c.likely(1)),
            Some(0.3)
        );
        assert!(memory.outfit_take(BAND, "armoured").is_none());
        // Apart from the held-kit cache.
        assert!(memory.crew_take(BAND, "near").is_none());
        // A shut window asks nothing and drops the answers.
        view.snapshot.populations[0].loadout_window = None;
        let mut oracle = Canned::new();
        assert_eq!(memory.refresh_outfit_takes(&view, FACTION, &mut oracle), 0);
        assert!(oracle.asked.is_empty());
        assert!(memory.outfit_take(BAND, "near").is_none());
    }

    /// The oracle is asked once per herd in reach per band, nearest first, within the tick's
    /// budget; a curve stands until its key changes or the cadence passes; a herd out of reach is
    /// never asked about.
    #[test]
    fn crew_takes_are_asked_within_the_budget_and_cached_by_key() {
        use crate::oracle::{curve_of, Canned};
        use sim_runtime::HerdTelemetryState;
        const FACTION: u32 = 1;
        const BAND: u64 = 7;
        let mut view = a_view_at(10);
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION,
            band_id: BAND,
            current_x: 4,
            current_y: 4,
            working_age: 12,
            ..Default::default()
        });
        let herd = |id: &str, x: u32, biomass: f32| HerdTelemetryState {
            id: id.into(),
            x,
            y: 4,
            huntable: true,
            food_per_animal: 0.24,
            biomass,
            carrying_capacity: 100.0,
            default_kit_id: "big_game".into(),
            ..Default::default()
        };
        // Ten herds in reach, one beyond it, one inedible.
        let mut herds: Vec<HerdTelemetryState> = (0..10)
            .map(|i| herd(&format!("herd_{i}"), 4 + (i % 4), 50.0))
            .collect();
        herds.push(herd("far", 20, 50.0));
        herds.push(HerdTelemetryState {
            food_per_animal: 0.0,
            ..herd("inedible", 5, 50.0)
        });
        view.snapshot.herds = herds;
        let mut oracle = Canned::new().with("herd_0", curve_of(&[(1, 0.3)], 0.24));
        let asks = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW).refresh_crew_takes(
            &view,
            FACTION,
            &mut oracle,
        );
        assert_eq!(asks.asked, CREW_TAKE_ASKS_PER_TICK);
        assert_eq!(asks.waiting, 10 - CREW_TAKE_ASKS_PER_TICK);
        assert!(oracle.asked.iter().all(|ask| ask.herd_id != "far"));
        assert!(oracle.asked.iter().all(|ask| ask.herd_id != "inedible"));
        assert_eq!(oracle.asked[0].max_workers, 12);
        assert_eq!(oracle.asked[0].kit_id, "big_game");
        assert_eq!(oracle.asked[0].floor, BEST_FLOOR);
        // The nearest herds came first: herd_0, herd_4, herd_8 stand on the band's own hex.
        assert_eq!(oracle.asked[0].herd_id, "herd_0");

        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let mut oracle = Canned::new().with("herd_0", curve_of(&[(1, 0.3)], 0.24));
        memory.refresh_crew_takes(&view, FACTION, &mut oracle);
        assert_eq!(
            memory.crew_take(BAND, "herd_0").map(|c| c.likely(1)),
            Some(0.3)
        );
        assert_eq!(memory.crew_take(BAND, "herd_1"), None, "asked, unanswered");
        // Next tick: the two left waiting are asked; nothing already asked is asked again.
        view.snapshot.header.tick = 11;
        let asks = memory.refresh_crew_takes(&view, FACTION, &mut oracle);
        assert_eq!((asks.asked, asks.waiting), (2, 0));
        view.snapshot.header.tick = 12;
        let asks = memory.refresh_crew_takes(&view, FACTION, &mut oracle);
        assert_eq!(asks.asked, 0, "every curve is fresh");
        // A biomass bucket crossed is a new key: that herd alone is asked again.
        view.snapshot.herds[0].biomass = 24.0;
        let before = oracle.asked.len();
        let asks = memory.refresh_crew_takes(&view, FACTION, &mut oracle);
        assert_eq!(asks.asked, 1);
        assert_eq!(oracle.asked[before].herd_id, "herd_0");
        // The cadence passing re-asks everything asked at ticks 10 and 11 (nine herds; herd_0
        // was re-asked at tick 12 and stands), budget permitting.
        view.snapshot.header.tick = 11 + CREW_TAKE_REFRESH_TURNS;
        let asks = memory.refresh_crew_takes(&view, FACTION, &mut oracle);
        assert_eq!((asks.asked, asks.waiting), (CREW_TAKE_ASKS_PER_TICK, 1));
        // A rewind forgets the answers.
        memory.forget_after(5);
        assert_eq!(memory.crew_take(BAND, "herd_0"), None);
    }

    #[test]
    fn a_linked_band_reads_the_runway_of_its_whole_group() {
        use sim_runtime::{PoolingLinkState, StoreRowState};
        let row = |stock: f32, net: f32| StoreRowState {
            good: FOOD_GOOD.to_owned(),
            stock,
            net,
            ..Default::default()
        };
        let band =
            |id: u64, link: Option<u64>, runway: f32, stock: f32, net: f32| PopulationCohortState {
                band_id: id,
                faction: 1,
                turns_of_food: runway,
                store_rows: vec![row(stock, net)],
                pooling_links: link
                    .map(|band_id| PoolingLinkState {
                        band_id,
                        ..Default::default()
                    })
                    .into_iter()
                    .collect(),
                ..Default::default()
            };
        let view = SeatView {
            snapshot: WorldSnapshot {
                populations: vec![
                    band(1, Some(2), 4.0, 8.0, -2.0),
                    band(2, Some(1), 50.0, 100.0, -2.0),
                    band(3, None, 7.0, 7.0, -1.0),
                ],
                ..Default::default()
            },
            last_acted_tick: None,
        };
        let group = (8.0 + 100.0) / 4.0;
        assert_eq!(view.runway_of(&view.snapshot.populations[0]), group);
        assert_eq!(view.runway_of(&view.snapshot.populations[1]), group);
        assert_eq!(view.runway_of(&view.snapshot.populations[2]), 7.0);
    }
}
