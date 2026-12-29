//! **`Land`** — where the people are (`docs/plan_ai_driver.md` §4). Owns `patches_owned`; alarms
//! `LandShort` when a band's ground cannot feed it and nothing better is in view.
//!
//! - *blind* — fewer than `land.known_tiles_floor` known tiles within `land.horizon_tiles` of a
//!   band asks to see `land.scout_range` tiles past its local range (`assign_labor … scout <tiles>`). **The `scout <x> <y>`
//!   verb is retired server-side** (`command.retired=ignored`, `core_sim/src/bin/server.rs`);
//!   scouting is the standing scout role, which posts vantage points around the band.
//! - *better ground* — **positions by the cluster, not the patch** (§4): a standing tile is
//!   ranked by what the band's whole crew would take from **every** workable site within its
//!   `work_range` of that tile ([`cluster_take`], the hands dealt to the best rate first up to each
//!   site's plateau), against the same reading of the tile the band stands on. While the runway
//!   is falling, the discovered, walkable, unoccupied tile within the horizon whose cluster clears
//!   the band's own by the profile's margin proposes `move_band`, with an intent that **persists
//!   until arrival**. One rich patch loses to a tile that reaches four; a band standing beside
//!   the ground it could work is not moved onto it. The rate under the reading is `Food::rate` —
//!   the crew's take, never `carrying_capacity` — and the sites are the ones `Food` will work
//!   (`food::workable_patch_at`), so the two specialists cannot disagree about ground.
//!   **Or the land reading's move-everyone target** (`ground.rs`): when the band's reading names
//!   a `move_target` and its near-ring covering does not feed the population, the move is toward
//!   that target, scored above any in-view gain, whatever the runway is doing — the whole band
//!   walks to ground that feeds it rather than splitting toward ground that does not.
//! - *rejoin* — an own band short of food with no pooling link (nobody in logistics reach) walks to
//!   the nearest discovered, walkable, unoccupied tile within the link reach of the nearest fed own
//!   band, scored at [`MOVE_ALL_SCORE`] so it outranks *better ground*; it persists until arrival
//!   while the band is still unlinked. See [`Land::rejoin`].
//! - *room* — under `Expand`, a band above `land.split_size` on ground the faction owns proposes
//!   `split_band` with half its workers.

use sim_runtime::{CommandPayload, PopulationCohortState};

use super::food::{
    cluster_sites, cluster_take, cluster_take_sustained, food_on_hand, foreign_band_at,
    herd_streams, income_below_need, is_walkable, short_of_food, ClusterTake, HerdStream, IsDead,
    PATCH_FIRST_FOOD_TURNS,
};
use super::{
    intent_key, Cost, Memo, Proposal, Proposals, Specialist, SpecialistId, SPECIALIST_LAND,
};
use crate::board::{Demand, Resource};
use crate::geometry::Tile;
use crate::ground::{BandGround, GroundReadings, StartKind};
use crate::orchestrator::{Alarm, AlarmKind, Plan};
use crate::profile::LandFloors;
use crate::view::{band_tile, turns_to_walk, SeatMemory, SeatView};

/// The standing scout role (`assign_labor <faction> <band> scout <tiles>`: a range past the local range).
pub const ROLE_SCOUT: &str = "scout";
/// No scouting range: no scout row.
const NO_SCOUTING_RANGE: u32 = 0;
/// **The turn added to a walk priced by hex distance**: the frame publishes no terrain cost, so
/// [`turns_to_walk`] reads every hex as open ground and a real walk runs over it.
const UNSEEN_GROUND_SLACK_TURNS: u32 = 1;
/// The least a kitted scout adds to the range, in tiles - the divisor floor when the roster does
/// not publish the kit's tier.
const MIN_TILES_PER_SCOUT: u32 = 1;
pub const INTENT_SCOUT: &str = "scout";
pub const INTENT_MOVE: &str = "move";
pub const INTENT_SPLIT: &str = "split";
const REASON_BLIND: &str = "few known tiles";
const REASON_BETTER_GROUND: &str = "better ground in view";
const REASON_MOVE_ALL: &str = "move everyone";
const REASON_ROOM: &str = "room to split";
const REASON_REJOIN: &str = "rejoin";
/// **The logistics link reach, in hex steps** (`supply_network_config.json` → `reach_tiles`): two
/// bands within it pool and can be filled from one another. The snapshot echoes only the span a
/// network actually formed at, never the lever, and this crate cannot link the server's config, so
/// it is restated here and pinned to the shipped file by `config_pins`. The free reach, not the
/// messenger or tribe reach: a walk that ends inside it is linked whatever the people know.
const LINK_REACH_TILES: u32 = 3;
/// **The score of the reading's move-everyone move**: *better ground*'s own
/// score is the gain as a fraction of the target's take, always under one, so a whole-band move
/// the reading asked for outranks any in-view gain.
const MOVE_ALL_SCORE: f32 = 1.0;
/// A split gives the new band this share of the parent's workers.
const SPLIT_SHARE_DIVISOR: u32 = 2;
/// **A scout's kit, after food**: a blind band sees farther with it and nothing eats it, so it
/// ranks under both of `Food`'s asks at the board.
const DEMAND_PRIORITY_SCOUT: f32 = 0.5;
/// The roster's scout kit (`equipment.json` → `wayfinding`, jobs `scout`).
const SCOUT_KIT_ID: &str = "wayfinding";

/// **`Land` passes no dead-row judgement** — that is `Food`'s lever (`food.poor_yield_fraction`
/// over the row's window), and a dead patch already reads its realized rate, which is what made
/// it dead, so the cluster weighs it down without a verdict.
const NEVER_DEAD: &IsDead<'static> = &|_| false;

pub struct Land {
    faction: u32,
    floors: LandFloors,
    /// `modifiers.expansionist`: only an expansionist people splits a large band onto new ground
    /// (*room*).
    expansionist: bool,
    /// `food.runway_floor_turns`: a band under it is short of food (`short_of_food`), the reading
    /// *rejoin* fires on.
    runway_floor_turns: f32,
}

impl Land {
    pub fn new(
        faction: u32,
        floors: LandFloors,
        expansionist: bool,
        runway_floor_turns: f32,
    ) -> Self {
        Self {
            faction,
            floors,
            expansionist,
            runway_floor_turns,
        }
    }

    /// Whether `tile` is somewhere a band may be walked to: discovered, walkable, under no
    /// foreign band — *better ground*'s own exclusions.
    fn standable(&self, view: &SeatView, tile: Tile) -> bool {
        view.is_discovered(tile)
            && is_walkable(view, tile)
            && !foreign_band_at(view, self.faction, tile)
    }

    /// **Rejoin**: a short band with no pooling link walks back within logistics reach of help.
    /// The helper is the nearest other own resident band that is not short of food (ties to the
    /// lower id); the target is the standable tile nearest the band within [`LINK_REACH_TILES`]
    /// of the helper's tile (ties to the lower `(x, y)`).
    ///
    /// **A new walk starts only when all hold**: the band is short of food with no link; its
    /// food income is under its need (a positive net is recovering); the ground it stands on
    /// cannot feed it at the sustained take (`cluster_take_sustained(here, working_age)` under
    /// `food_need`); and the walk, at its own pace ([`turns_to_walk`]), is no longer than its
    /// `turns_of_food` (a walking band earns nothing). **Once started** a target the memory holds
    /// *under a rejoin* ([`SeatMemory::is_rejoining`]) is kept, with none of the last three
    /// re-checked, while the band is still unlinked and short, the target still standable and
    /// within reach of a fed own band. Scored at [`MOVE_ALL_SCORE`]; silent with no fed own band.
    pub fn rejoin(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
    ) -> Option<Proposal> {
        if !band.pooling_links.is_empty() || !short_of_food(band, self.runway_floor_turns) {
            return None;
        }
        let grid = view.grid();
        let here = band_tile(band);
        let fed: Vec<&PopulationCohortState> = view
            .own_bands(self.faction)
            .filter(|other| {
                other.band_id != band.band_id && !short_of_food(other, self.runway_floor_turns)
            })
            .collect();
        let beside = |tile: Tile| {
            fed.iter()
                .filter(|other| grid.distance(band_tile(other), tile) <= LINK_REACH_TILES)
                .min_by_key(|other| (grid.distance(band_tile(other), tile), other.band_id))
                .map(|other| other.band_id)
        };
        let held = memory
            .is_rejoining(band.band_id)
            .then(|| memory.move_target(band.band_id))
            .flatten()
            .filter(|target| self.standable(view, *target))
            .and_then(|target| beside(target).map(|helper| (target, helper)));
        let (target, helper) = match held {
            Some(held) => held,
            None => {
                if !income_below_need(band) {
                    return None;
                }
                let sustained = cluster_take_sustained(view, memory, band, here, band.working_age);
                if sustained.total >= band.food_need {
                    return None;
                }
                let helper = fed
                    .iter()
                    .min_by_key(|other| (grid.distance(here, band_tile(other)), other.band_id))?;
                let target = grid
                    .disk(band_tile(helper), LINK_REACH_TILES)
                    .into_iter()
                    .filter(|tile| *tile != here && self.standable(view, *tile))
                    .min_by_key(|tile| (grid.distance(here, *tile), tile.y, tile.x))?;
                let walk = turns_to_walk(band, grid.distance(here, target));
                if walk as f32 > band.turns_of_food {
                    return None;
                }
                (target, helper.band_id)
            }
        };
        let commands = vec![CommandPayload::MoveBand {
            faction_id: self.faction,
            band_id: Some(band.band_id),
            target_x: target.x,
            target_y: target.y,
        }];
        Some(Proposal {
            cost: Cost::claimed(0, band.band_id, &commands),
            commands,
            intent: intent_key(SPECIALIST_LAND, INTENT_MOVE, band.band_id),
            score: MOVE_ALL_SCORE,
            reason: format!(
                "{REASON_REJOIN}: no band in reach and food short; walking to {},{} beside band {helper}",
                target.x, target.y
            ),
            memo: Some(Memo::Rejoin {
                band: band.band_id,
                target,
                from: here,
            }),
            standing: false,
        })
    }

    /// **What the band would take standing on `tile`**: its whole working-age crew dealt across
    /// every workable site within `work_range` of it ([`cluster_take`]).
    fn cluster_at(
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
        tile: Tile,
    ) -> ClusterTake {
        cluster_take(view, memory, band, tile, band.working_age, NEVER_DEAD)
    }

    /// The best standing tile within the horizon, and its cluster reading — the tile whose
    /// cluster clears `own` by `land.better_ground_gain_fraction` of itself, and which is not the
    /// tile the band stands on, not the tile it most recently left ([`SeatMemory::left_from`]),
    /// is walkable ([`is_walkable`]) and under no foreign band. Ties: nearer first, then the
    /// lower `(x, y)`.
    ///
    /// ⛔ **Two guards, because the margin alone did not stop the oscillation.** On bench seed 11
    /// the band walked 20,8 → 18,8 → 20,8 → 18,8, dropping its rows on every arrival: the rate it
    /// ranks on is the *realized* one where it has worked (`patch_per_worker_yield`), and a patch
    /// it has just stripped realizes little, while the tile it left is rated on its last realized
    /// figure — or, once that record thins, the frame's fresh forecast — so the ground behind it
    /// always looked better than the ground under it. The margin refuses a move that buys nearly
    /// nothing; the departure memory refuses the one move the margin cannot judge, back onto the
    /// tile whose reading is a forecast rather than the rate the band is realizing now.
    fn better_clusters(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
        own: f32,
    ) -> Vec<(Tile, ClusterTake)> {
        let grid = view.grid();
        let here = band_tile(band);
        let left = memory.left_from(band.band_id);
        let margin = self.floors.better_ground_gain_fraction;
        grid.disk(here, self.floors.horizon_tiles)
            .into_iter()
            .filter(|tile| {
                *tile != here
                    && left != Some(*tile)
                    && view.is_discovered(*tile)
                    && is_walkable(view, *tile)
                    && !foreign_band_at(view, self.faction, *tile)
            })
            .map(|tile| (tile, Self::cluster_at(view, memory, band, tile)))
            .filter(|(_, cluster)| {
                cluster.total > own && cluster.total - own >= margin * cluster.total
            })
            .collect()
    }

    /// The one of `candidates` that takes the most, ties nearer first, then the lower `(x, y)`.
    fn best_cluster(
        view: &SeatView,
        band: &PopulationCohortState,
        candidates: Vec<(Tile, ClusterTake)>,
    ) -> Option<(Tile, ClusterTake)> {
        let grid = view.grid();
        let here = band_tile(band);
        candidates
            .into_iter()
            .max_by(|(a, a_cluster), (b, b_cluster)| {
                a_cluster
                    .total
                    .total_cmp(&b_cluster.total)
                    .then_with(|| grid.distance(here, *b).cmp(&grid.distance(here, *a)))
                    .then_with(|| (b.x, b.y).cmp(&(a.x, a.y)))
            })
    }

    /// The one of `candidates` with the shortest walk, ties the richer, then the lower `(x, y)`.
    fn nearest_cluster(
        view: &SeatView,
        band: &PopulationCohortState,
        candidates: &[(Tile, ClusterTake)],
    ) -> Option<(Tile, ClusterTake)> {
        let grid = view.grid();
        let here = band_tile(band);
        candidates
            .iter()
            .min_by(|(a, a_cluster), (b, b_cluster)| {
                grid.distance(here, *a)
                    .cmp(&grid.distance(here, *b))
                    .then_with(|| b_cluster.total.total_cmp(&a_cluster.total))
                    .then_with(|| (a.x, a.y).cmp(&(b.x, b.y)))
            })
            .cloned()
    }

    /// **Whether the larder feeds the band until ground at `target` pays it**: the walk
    /// ([`turns_to_walk`], plus [`UNSEEN_GROUND_SLACK_TURNS`]) and then the turns until the first
    /// food lands there — a patch the turn it is worked, else the quickest herd's first kill.
    fn affords_the_walk(
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
        target: Tile,
    ) -> bool {
        let first_food = if cluster_sites(view, memory, band, target, NEVER_DEAD).is_empty() {
            herd_streams(view, memory, band, target, NEVER_DEAD)
                .iter()
                .filter_map(HerdStream::first_food_turns)
                .min()
        } else {
            Some(PATCH_FIRST_FOOD_TURNS)
        };
        let walk = turns_to_walk(band, view.grid().distance(band_tile(band), target))
            .saturating_add(UNSEEN_GROUND_SLACK_TURNS);
        first_food.is_some_and(|first| {
            food_on_hand(band) >= band.food_need * walk.saturating_add(first) as f32
        })
    }

    /// The scouting range the band already asks for, in tiles past its local range.
    fn scouting_range_posted(band: &PopulationCohortState) -> u32 {
        band.labor_assignments
            .iter()
            .filter(|row| row.kind == ROLE_SCOUT)
            .map(|row| row.scouting_range)
            .max()
            .unwrap_or(NO_SCOUTING_RANGE)
    }

    /// **How many scout kits the range needs**: one per scout, and a kitted scout adds the
    /// wayfinding kit's published vantage tier (`KitOptionState::scout_vantage_range`) to the
    /// range. A roster that does not list the kit (or lists it at under a tile) counts one tile a
    /// scout, so the demand never divides by nothing.
    fn kits_for_range(view: &SeatView, range: u32) -> u32 {
        let tier = view
            .snapshot
            .kits
            .iter()
            .find(|kit| kit.id == SCOUT_KIT_ID)
            .map_or(MIN_TILES_PER_SCOUT, |kit| {
                (kit.scout_vantage_range.round() as u32).max(MIN_TILES_PER_SCOUT)
            });
        range.div_ceil(tier)
    }

    /// The known tiles within the horizon of `band`, and *blind*'s floor.
    fn known_and_floor(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
    ) -> (u32, u32) {
        let known = memory.known_tiles_within(
            view,
            band_tile(band),
            self.floors.horizon_tiles,
            view.tick(),
        ) as u32;
        (known, self.floors.known_tiles_floor)
    }

    /// **What `Land` asks the board for when `band`'s outfitting window is open**: a scout kit
    /// per scout *blind* would post, when the band is blind (`board.rs`).
    pub fn outfit_demands(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
    ) -> Vec<Demand> {
        let open = band
            .loadout_window
            .as_ref()
            .is_some_and(|window| window.open);
        let (known, floor) = self.known_and_floor(view, memory, band);
        if !open || known >= floor {
            return Vec::new();
        }
        vec![Demand {
            requester: SPECIALIST_LAND,
            band: band.band_id,
            resource: Resource::Kit(SCOUT_KIT_ID.to_owned()),
            amount: Self::kits_for_range(view, self.floors.scout_range),
            by_tick: view.tick(),
            priority: DEMAND_PRIORITY_SCOUT,
        }]
    }

    /// *Blind*: too few known tiles around the band posts scouts, once.
    pub fn blind(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
    ) -> Option<Proposal> {
        // A tribe member's scouting range is the tribe's: the server refuses `assign_labor ... scout`
        // for it (`scouting_set_by_tribe`), so the seat does not ask.
        if !band.tribe_name.is_empty() {
            return None;
        }
        let (known, floor) = self.known_and_floor(view, memory, band);
        if known >= floor || Self::scouting_range_posted(band) >= self.floors.scout_range {
            return None;
        }
        let commands = vec![CommandPayload::AssignLabor {
            faction_id: self.faction,
            band_id: Some(band.band_id),
            role: ROLE_SCOUT.to_owned(),
            workers: self.floors.scout_range,
            target_x: None,
            target_y: None,
            fauna_id: None,
            policy: None,
            species: None,
            floor: None,
            kit_id: None,
            take_species: Vec::new(),
            move_with_herd: false,
            leave_kill: false,
        }];
        Some(Proposal {
            cost: Cost::claimed(self.floors.scout_range, band.band_id, &commands),
            commands,
            intent: intent_key(SPECIALIST_LAND, INTENT_SCOUT, band.band_id),
            score: (floor - known) as f32 / floor as f32,
            reason: REASON_BLIND.to_owned(),
            memo: None,
            standing: false,
        })
    }

    /// **The reading's move-everyone target**, when the reading's kind is `MoveAll` — the far
    /// covering names a hex, the near ring does not feed the population, and the covering around
    /// the target does: the whole band walks there. `None` otherwise, or when a foreign band
    /// stands on the target. Gated on the kind rather than on "a target exists and the near ring
    /// is short" alone: that looser reading fired once on the eight Standard bench seeds, on a
    /// band of two at t54 of seed 3 toward ground that fed nobody.
    fn move_all_target(&self, view: &SeatView, ground: Option<&BandGround>) -> Option<Tile> {
        ground
            .filter(|ground| ground.classified.kind == StartKind::MoveAll)
            .and_then(|ground| ground.classified.move_target_tile())
            .filter(|target| !foreign_band_at(view, self.faction, *target))
    }

    /// *Better ground*: a tile whose cluster out-takes the band's own while the runway falls —
    /// or the target the band is already walking to, while its cluster still out-takes the
    /// band's own. **Or the reading's move-everyone target** ([`Self::move_all_target`]), scored
    /// at [`MOVE_ALL_SCORE`] and persisting while the reading still names it.
    pub fn better_ground(
        &self,
        view: &SeatView,
        memory: &SeatMemory,
        band: &PopulationCohortState,
        ground: Option<&BandGround>,
    ) -> Option<Proposal> {
        let here = band_tile(band);
        let own = Self::cluster_at(view, memory, band, here).total;
        let move_all = self.move_all_target(view, ground);
        // A new walk is started only on food that lasts it; one already under way is kept.
        let affords = |target: Tile| Self::affords_the_walk(view, memory, band, target);
        let (target, score, reason) = match memory.move_target(band.band_id) {
            // Persist until arrival, while the ground is still worth it — or while the reading
            // still says everyone should go.
            Some(target) => {
                if foreign_band_at(view, self.faction, target) {
                    return None;
                }
                if move_all == Some(target) {
                    (
                        target,
                        MOVE_ALL_SCORE,
                        Self::move_all_reason(ground, target),
                    )
                } else {
                    let cluster = Self::cluster_at(view, memory, band, target);
                    if cluster.total <= own {
                        return None;
                    }
                    let score = (cluster.total - own) / cluster.total;
                    let reason = Self::better_ground_reason(&cluster, target, own);
                    (target, score, reason)
                }
            }
            None => match move_all.filter(|target| affords(*target)) {
                Some(target) => (
                    target,
                    MOVE_ALL_SCORE,
                    Self::move_all_reason(ground, target),
                ),
                None => {
                    if !memory.runway_falling(band.band_id, band.turns_of_food) {
                        return None;
                    }
                    let mut candidates = self.better_clusters(view, memory, band, own);
                    let nearest = Self::nearest_cluster(view, band, &candidates);
                    candidates.retain(|(tile, _)| affords(*tile));
                    // Ground that yields nothing is certain hunger: walk the shortest way out.
                    let (target, cluster) = Self::best_cluster(view, band, candidates)
                        .or_else(|| nearest.filter(|_| own <= 0.0))?;
                    let score = (cluster.total - own) / cluster.total;
                    let reason = Self::better_ground_reason(&cluster, target, own);
                    (target, score, reason)
                }
            },
        };
        let commands = vec![CommandPayload::MoveBand {
            faction_id: self.faction,
            band_id: Some(band.band_id),
            target_x: target.x,
            target_y: target.y,
        }];
        Some(Proposal {
            cost: Cost::claimed(0, band.band_id, &commands),
            commands,
            intent: intent_key(SPECIALIST_LAND, INTENT_MOVE, band.band_id),
            score,
            reason,
            memo: Some(Memo::Move {
                band: band.band_id,
                target,
                from: here,
            }),
            standing: false,
        })
    }

    fn better_ground_reason(cluster: &ClusterTake, target: Tile, own: f32) -> String {
        format!(
            "{REASON_BETTER_GROUND}: {} sites at {},{} take {:.1}/turn vs {own:.1} here",
            cluster.sites.len(),
            target.x,
            target.y,
            cluster.total
        )
    }

    /// `"move everyone: to 12,7 — the far ring feeds 30 of 30 people, the near ring 18"`.
    fn move_all_reason(ground: Option<&BandGround>, target: Tile) -> String {
        let (far, local, population) = ground.map_or((0.0, 0.0, 0), |ground| {
            (
                ground
                    .classified
                    .around_target
                    .as_ref()
                    .map_or(0.0, |around| around.people_fed),
                ground.classified.local.people_fed,
                ground.reading.population,
            )
        });
        format!(
            "{REASON_MOVE_ALL}: to {},{} — the ground around it feeds {far:.0} of {population} people, the near ring {local:.0}",
            target.x, target.y
        )
    }

    /// *Room*: for an expansionist people, a large band on owned ground splits.
    pub fn room(
        &self,
        view: &SeatView,
        _plan: &Plan,
        band: &PopulationCohortState,
    ) -> Option<Proposal> {
        if !self.expansionist || band.size <= self.floors.split_size || band.is_traveling {
            return None;
        }
        let owned = view
            .patch_at(band_tile(band))
            .is_some_and(|patch| patch.owner == Some(self.faction));
        if !owned {
            return None;
        }
        let workers = band.working_age / SPLIT_SHARE_DIVISOR;
        if workers == 0 {
            return None;
        }
        let commands = vec![CommandPayload::SplitBand {
            faction_id: self.faction,
            band_id: Some(band.band_id),
            workers,
        }];
        Some(Proposal {
            cost: Cost::claimed(workers, band.band_id, &commands),
            commands,
            intent: intent_key(SPECIALIST_LAND, INTENT_SPLIT, band.band_id),
            score: (band.size - self.floors.split_size) as f32 / band.size as f32,
            reason: REASON_ROOM.to_owned(),
            memo: None,
            standing: false,
        })
    }

    /// The alarm: a band's ground cannot feed it and nothing better is in view — both read as
    /// the cluster the band's crew would work from where it stands.
    ///
    /// ⛔ **A rate against a rate.** What the band takes here is provisions *per turn* and
    /// `food_need` is what it must eat *per turn* (never `food_consumption`, what it managed to eat,
    /// which a starving band under-reports); the stock this used to read —
    /// `carrying_capacity`, the standing biomass — is neither, and being two orders of magnitude
    /// larger than a band's appetite it meant the alarm could essentially never fire.
    pub fn alarm(&self, view: &SeatView, memory: &SeatMemory) -> Option<Alarm> {
        let short = view.own_bands(self.faction).any(|band| {
            let own = Self::cluster_at(view, memory, band, band_tile(band)).total;
            own < band.food_need && self.better_clusters(view, memory, band, own).is_empty()
        });
        short.then_some(Alarm {
            specialist: SPECIALIST_LAND,
            kind: AlarmKind::LandShort,
            since_tick: view.tick(),
        })
    }
}

impl Specialist for Land {
    fn id(&self) -> SpecialistId {
        SPECIALIST_LAND
    }

    fn propose(
        &mut self,
        view: &SeatView,
        plan: &Plan,
        memory: &SeatMemory,
        ground: &GroundReadings,
    ) -> Proposals {
        let mut out = Proposals {
            proposals: Vec::new(),
            alarm: self.alarm(view, memory),
            demands: Vec::new(),
            searches: Vec::new(),
        };
        for band in view.own_bands(self.faction) {
            out.demands.extend(self.outfit_demands(view, memory, band));
            out.proposals.extend(self.blind(view, memory, band));
            // Rejoin outranks *better ground* and shares its intent: while it fires, only it goes out.
            match self.rejoin(view, memory, band) {
                Some(rejoin) => out.proposals.push(rejoin),
                None => out.proposals.extend(self.better_ground(
                    view,
                    memory,
                    band,
                    ground.get(&band.band_id),
                )),
            }
            out.proposals.extend(self.room(view, plan, band));
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::orchestrator::Budget;
    use crate::profile::{AiProfiles, NO_MEMORY_DECAY};
    use crate::specialists::food::tests::{
        a_view, BAND, FACTION, FAR_PATCH, HERE, PATCH_WINDOW, RICH_PATCH, SETTLE, TICK, WORK_RANGE,
    };
    use sim_runtime::{CohortStoreState, ForagePatchState, TerrainTags};
    use sim_runtime::{FIXED_POINT_SCALE, FOOD_CARGO_KEY};
    use std::collections::BTreeMap;

    fn land(profile: &str) -> Land {
        let profile = AiProfiles::builtin().profile(profile).unwrap().clone();
        Land::new(
            FACTION,
            profile.land,
            profile.modifiers.expansionist,
            profile.food.runway_floor_turns,
        )
    }

    fn plan() -> Plan {
        Plan {
            stances: vec![crate::orchestrator::Stance::Growth],
            triggers: Vec::new(),
            budgets: BTreeMap::from([(SPECIALIST_LAND, Budget { worker_share: 1.0 })]),
            priorities: BTreeMap::from([(SPECIALIST_LAND, 1.0)]),
            goals: BTreeMap::new(),
            since_turn: TICK,
            reason: String::new(),
            source: crate::orchestrator::SOURCE_RULES,
        }
    }

    fn own_band(view: &SeatView) -> &PopulationCohortState {
        view.own_bands(FACTION).next().unwrap()
    }

    /// Put a food module on `tile`, so a crew sent there is not refused *"nobody gathers here"* —
    /// the eligibility `Food` and `Land` both read (`is_food_site`).
    fn make_a_gathering_site(view: &mut SeatView, tile: Tile) {
        let site = sim_runtime::FoodModuleState {
            x: tile.x,
            y: tile.y,
            ..view
                .snapshot
                .food_modules
                .first()
                .cloned()
                .unwrap_or_default()
        };
        view.snapshot.food_modules.push(site);
    }

    /// A workable patch on `tile` paying `rate` a worker with a take ceiling of `ceiling`
    /// (`biomass × provisions_per_biomass`), so its plateau is `ceil(ceiling / rate)` hands.
    fn add_site(view: &mut SeatView, tile: Tile, rate: f32, ceiling: f32) {
        view.snapshot.forage_patches.push(ForagePatchState {
            x: tile.x,
            y: tile.y,
            owner: None,
            per_worker_yield: rate,
            carrying_capacity: ceiling,
            biomass: ceiling,
            provisions_per_biomass: 1.0,
            ..Default::default()
        });
        make_a_gathering_site(view, tile);
    }

    /// The fixture with none of its patches: bare ground everywhere, the band on `HERE`.
    fn bare() -> SeatView {
        let mut view = a_view();
        view.snapshot.forage_patches.clear();
        view.snapshot.food_modules.clear();
        view
    }

    /// A memory in which the band's runway fell since last turn.
    fn falling(view: &SeatView) -> SeatMemory {
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.observe(view, FACTION);
        let mut before = SeatView {
            snapshot: view.snapshot.clone(),
            last_acted_tick: None,
        };
        before.snapshot.populations[0].turns_of_food += 1.0;
        memory.remember_runways(&before, FACTION);
        memory
    }

    fn move_target(proposal: &Proposal) -> Tile {
        match proposal.commands[0] {
            CommandPayload::MoveBand {
                target_x, target_y, ..
            } => Tile::new(target_x, target_y),
            ref other => panic!("not a move: {other:?}"),
        }
    }

    /// **The spec's fixture.** One rich patch three tiles off — a plateau of five hands paying
    /// 15 — and three poorer patches on the row three tiles the other way, each a plateau of six
    /// paying 1.5 a hand, all of them outside the band's `work_range` of 2 from `HERE`. The
    /// three are spread so that **only** the cluster tile reaches all of them (a nearer tile
    /// reaches two), and the rich patch sits on the far row so no tile reaches it and any of
    /// them: the two readings never mix. (`EAST` is three steps from `HERE` on the raster's
    /// top row; `NORTH` three on its bottom row.)
    const EAST: Tile = Tile::new(5, 0);
    const NORTH: Tile = Tile::new(3, 5);
    const NORTH_SITES: [Tile; 3] = [Tile::new(1, 5), Tile::new(3, 5), Tile::new(5, 5)];

    fn a_cluster_north_and_a_rich_patch_east() -> SeatView {
        let mut view = bare();
        add_site(&mut view, EAST, 3.0, 15.0);
        for site in NORTH_SITES {
            add_site(&mut view, site, 1.5, 9.0);
        }
        let grid = view.grid();
        for site in NORTH_SITES.iter().chain([EAST].iter()) {
            assert!(
                grid.distance(HERE, *site) > WORK_RANGE,
                "{site:?} is out of reach"
            );
        }
        for site in NORTH_SITES {
            assert!(grid.distance(NORTH, site) <= WORK_RANGE);
        }
        view
    }

    #[test]
    fn a_tribe_member_does_not_ask_to_scout() {
        let mut view = a_view();
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(
            land("forager")
                .blind(&view, &memory, own_band(&view))
                .is_some(),
            "a blind band in no tribe posts scouts (the control)"
        );
        let band_id = own_band(&view).band_id;
        for cohort in view
            .snapshot
            .populations
            .iter_mut()
            .filter(|cohort| cohort.band_id == band_id)
        {
            cohort.tribe_name = "Reedwater tribe".to_owned();
        }
        assert!(
            land("forager")
                .blind(&view, &memory, own_band(&view))
                .is_none(),
            "the server refuses a tribe member's scout command, so the seat never sends it"
        );
    }

    #[test]
    fn a_blind_band_posts_scouts_and_a_seeing_one_does_not() {
        let view = a_view();
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        // Nothing observed yet: every tile is unknown.
        let proposal = land("forager")
            .blind(&view, &memory, own_band(&view))
            .expect("blind");
        assert_eq!(proposal.intent, "land:scout:7001");
        assert!((proposal.score - 1.0).abs() < 1e-6, "the full shortfall");
        assert!(
            matches!(&proposal.commands[0], CommandPayload::AssignLabor { role, workers: 2, .. } if role == ROLE_SCOUT)
        );
        // The whole raster is discovered: a radius-3 disk of 37 tiles is well past the floor of 12.
        memory.observe(&view, FACTION);
        assert!(land("forager")
            .blind(&view, &memory, own_band(&view))
            .is_none());
        // The rover's floor of 30 within radius 5 (91 tiles on a 48-tile map: 48 known) is met too.
        assert!(land("rover")
            .blind(&view, &memory, own_band(&view))
            .is_none());
    }

    /// The wayfinding kit's published vantage tier in the fixture roster.
    const PUBLISHED_SCOUT_TIER: f32 = 2.0;

    /// A blind band with its window open asks the board for a scout kit per scout *blind*
    /// posts; a seeing band, or a closed window, asks for nothing.
    #[test]
    fn a_blind_band_asks_the_board_for_a_scout_kit_and_a_seeing_one_does_not() {
        let mut view = a_view();
        view.snapshot.populations[0].loadout_window = Some(sim_runtime::BandLoadoutWindowState {
            open: true,
            carry_capacity: crate::specialists::food::tests::FIXTURE_BAND_CARRY,
            ..Default::default()
        });
        // The roster publishes the wayfinding kit at its equipped 2-tile vantage tier.
        view.snapshot.kits.push(sim_runtime::KitOptionState {
            id: SCOUT_KIT_ID.to_owned(),
            scout_vantage_range: PUBLISHED_SCOUT_TIER,
            ..Default::default()
        });
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let demands = land("forager").outfit_demands(&view, &memory, own_band(&view));
        assert_eq!(demands.len(), 1);
        assert_eq!(demands[0].resource, Resource::Kit("wayfinding".to_owned()));
        assert_eq!(
            demands[0].amount, 1,
            "a forager range of 2 at the published 2-tile kit tier needs one kit"
        );
        assert_eq!(demands[0].requester, SPECIALIST_LAND);
        assert_eq!(demands[0].by_tick, TICK);
        assert_eq!(demands[0].priority, DEMAND_PRIORITY_SCOUT);
        memory.observe(&view, FACTION);
        assert!(land("forager")
            .outfit_demands(&view, &memory, own_band(&view))
            .is_empty());
        view.snapshot.populations[0].loadout_window = None;
        let blind = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(land("forager")
            .outfit_demands(&view, &blind, own_band(&view))
            .is_empty());
    }

    #[test]
    fn scouts_already_posted_are_not_posted_again() {
        let mut view = a_view();
        view.snapshot.populations[0].labor_assignments = vec![sim_runtime::LaborAssignmentState {
            kind: ROLE_SCOUT.into(),
            scouting_range: 2,
            workers: 1,
            ..Default::default()
        }];
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(land("forager")
            .blind(&view, &memory, own_band(&view))
            .is_none());
    }

    /// §4: *"One rich patch two tiles from three poor ones loses to a tile that reaches all
    /// four."* Seventeen hands on the east patch plateau at five for 15 a turn; on the north tile
    /// they spread 6/6/5 over three sites for 25.5. Without the three, the east patch is the
    /// cluster, and the band walks to the nearest tile that reaches it; standing on the north
    /// tile, nothing in view beats where it stands.
    #[test]
    fn better_ground_is_the_tile_whose_cluster_takes_the_most_not_the_richest_patch() {
        let view = a_cluster_north_and_a_rich_patch_east();
        let specialist = land("forager");
        let proposal = specialist
            .better_ground(&view, &falling(&view), own_band(&view), None)
            .expect("the cluster");
        assert_eq!(move_target(&proposal), NORTH, "{}", proposal.reason);
        assert_eq!(
            proposal.reason,
            "better ground in view: 3 sites at 3,5 take 25.5/turn vs 0.0 here"
        );
        assert_eq!(proposal.intent, "land:move:7001");
        assert_eq!(
            proposal.memo,
            Some(Memo::Move {
                band: BAND,
                target: NORTH,
                from: HERE
            })
        );
        // The three poorer patches gone: the east patch is the only ground, reached from the
        // nearest tile within two of it.
        let mut only_east = view.clone_view();
        only_east
            .snapshot
            .forage_patches
            .retain(|patch| Tile::new(patch.x, patch.y) == EAST);
        let proposal = specialist
            .better_ground(&only_east, &falling(&only_east), own_band(&only_east), None)
            .expect("the east patch");
        let target = move_target(&proposal);
        let grid = only_east.grid();
        assert!(
            grid.distance(target, EAST) <= WORK_RANGE && grid.distance(HERE, target) == 1,
            "the nearest tile reaching it: {target:?} ({})",
            proposal.reason
        );
        assert!(
            proposal
                .reason
                .starts_with("better ground in view: 1 sites at"),
            "{}",
            proposal.reason
        );
        // Standing on the north tile: the cluster is the band's own, and nothing beats it.
        let mut standing = view.clone_view();
        standing.snapshot.populations[0].current_x = NORTH.x;
        standing.snapshot.populations[0].current_y = NORTH.y;
        assert!(specialist
            .better_ground(&standing, &falling(&standing), own_band(&standing), None)
            .is_none());
    }

    /// **A band moves its camp toward a herd** (`herd_streams`, the herds `cluster_take` counts
    /// beside the patches): poor patches under the band and a rich herd four hexes out - past the
    /// work range, so hunting it from here is a walk - make the tile a camp kill reaches the better
    /// ground. With no herd, or a herd the sim has priced nothing for, the band stays: a herd with no
    /// curve contributes nothing, never a guess.
    #[test]
    fn a_band_with_poor_patches_moves_its_camp_toward_a_rich_herd() {
        use crate::specialists::food::tests::HERD_ID;
        const HERD_AT: Tile = Tile::new(7, 2);
        // A regrowth curve whose Best-floor reading is 5 food a turn: the herd's sustained take.
        const REGROWTH: [f32; 5] = [0.0, 4.0, 5.0, 4.0, 0.0];
        const FOOD_PER_ANIMAL: f32 = 1.0;
        let mut view = bare();
        add_site(&mut view, HERE, 0.2, 2.0);
        {
            let herd = &mut view.snapshot.herds[0];
            herd.x = HERD_AT.x;
            herd.y = HERD_AT.y;
            herd.biomass = 500.0;
            herd.carrying_capacity = 1000.0;
            herd.provisions_per_biomass = 1.0;
            herd.regrowth_samples = REGROWTH.to_vec();
        }
        let grid = view.grid();
        assert!(
            grid.distance(HERE, HERD_AT) > WORK_RANGE,
            "fixture: the herd is a walk away from the camp"
        );
        let specialist = land("forager");
        // The sim's curve for this band: a crew of n takes 1.5 n a turn at the source, and from
        // here, four hexes out, lands a fifth of that home (the walk, the porters and the rot).
        const HOME_SHARE: f32 = 0.2;
        let at_source = [1.5, 3.0, 4.5, 6.0, 6.0];
        let curve = crate::oracle::CrewTakeCurve {
            rows: at_source
                .iter()
                .enumerate()
                .map(|(index, take)| crate::oracle::CrewTakeRow {
                    crew: index as u32 + 1,
                    low: take * HOME_SHARE,
                    likely: take * HOME_SHARE,
                    high: take * HOME_SHARE,
                    first_load: 3,
                    source_likely: *take,
                })
                .collect(),
            armed_crew: at_source.len() as u32,
            body_food: FOOD_PER_ANIMAL,
        };
        // The memory with the sim's curve cached and, optionally, the row's record of what the herd
        // has landed over a completed window.
        let priced_with = |record: Option<crate::view::Realized>| {
            let mut memory = falling(&view);
            memory.remember_crew_take(BAND, HERD_ID, curve.clone());
            if let Some(record) = record {
                memory
                    .remember_realized(&crate::view::row_key(BAND, "hunt", 0, 0, HERD_ID), record);
            }
            memory
        };
        let landed = |realized_sum: f32| crate::view::Realized {
            per_worker: None,
            worked_turns: 4,
            crew: 3,
            expected_sum: 9.0,
            realized_sum,
            window: 4,
        };
        let priced = priced_with(None);
        let proposal = specialist
            .better_ground(&view, &priced, own_band(&view), None)
            .expect("the herd's ground out-takes the poor patches");
        let target = move_target(&proposal);
        assert!(
            grid.distance(target, HERD_AT) <= WORK_RANGE,
            "a tile whose camp kills the herd: {target:?} ({})",
            proposal.reason
        );
        assert!(
            grid.distance(target, HERD_AT) < grid.distance(HERE, HERD_AT),
            "toward it: {}",
            proposal.reason
        );
        // No herd in view: nothing out-takes the poor patches, and the band stays.
        let mut no_herd = view.clone_view();
        no_herd.snapshot.herds.clear();
        assert!(specialist
            .better_ground(&no_herd, &falling(&no_herd), own_band(&no_herd), None)
            .is_none());
        // A herd the sim has not priced contributes nothing.
        assert!(specialist
            .better_ground(&view, &falling(&view), own_band(&view), None)
            .is_none());
        // A herd whose completed window landed nothing is dead while the record is remembered:
        // `Land` passes no dead-row judgement of its own, so the move reading drops it.
        let dead = priced_with(Some(landed(0.0)));
        assert!(specialist
            .better_ground(&view, &dead, own_band(&view), None)
            .is_none());
        // And a herd that landed half of what was forecast still draws the camp, but is worth
        // half: the same ground reads a smaller take.
        let half = priced_with(Some(landed(4.5)));
        let full = specialist
            .better_ground(&view, &priced, own_band(&view), None)
            .expect("priced at the forecast");
        let halved = specialist
            .better_ground(&view, &half, own_band(&view), None)
            .expect("still better ground at half the forecast");
        assert_ne!(
            full.reason, halved.reason,
            "the take read is the measured one"
        );
    }

    /// Seed 3, band 2 at turns 40-44: 2.3 turns of food at a need of 2.03, its ground taking a
    /// little, better ground two hexes off. The walk (two turns, one more for the ground) and the
    /// turn the new patch pays need four.
    #[test]
    fn a_band_does_not_walk_farther_than_its_food_lasts() {
        const NEED: f32 = 2.03;
        const TWO_OFF: Tile = Tile::new(7, 2);
        let with_food = |turns: f32, here_rate: f32| {
            let mut view = bare();
            if here_rate > 0.0 {
                add_site(&mut view, HERE, here_rate, here_rate * 17.0);
            }
            add_site(&mut view, TWO_OFF, 3.0, 30.0);
            let band = &mut view.snapshot.populations[0];
            band.band_move_tiles_per_turn = 1.0;
            band.food_need = NEED;
            band.turns_of_food = turns;
            band.stores = vec![CohortStoreState {
                item: FOOD_CARGO_KEY.to_owned(),
                quantity: (turns * NEED * FIXED_POINT_SCALE as f32) as i64,
            }];
            view
        };
        let moved = |view: &SeatView| {
            land("forager").better_ground(view, &falling(view), own_band(view), None)
        };
        // The nearest tile that works the far patch is two steps short of it less the range.
        assert!(moved(&with_food(2.3, 0.1)).is_none());
        assert!(moved(&with_food(20.0, 0.1)).is_some());
        // Ground that yields nothing: staying is certain hunger, so the shortest walk is taken.
        let starving = with_food(0.5, 0.0);
        let proposal = moved(&starving).expect("nothing to stay for");
        let grid = starving.grid();
        let target = move_target(&proposal);
        assert_eq!(
            grid.distance(HERE, target),
            grid.distance(HERE, TWO_OFF) - WORK_RANGE,
            "{}",
            proposal.reason
        );
    }

    /// ⛔ **Better ground must out-take the band's own by the profile's margin, and is never the
    /// tile the band just left.** On bench seed 11 the band walked 20,8 ↔ 18,8 four times in
    /// eight turns, dropping its rows on every arrival: the ground it stood on was rated on what
    /// it had just stripped, the ground it had left on a forecast, so each always out-paid the
    /// other by a hair.
    #[test]
    fn better_ground_needs_the_margin_and_never_walks_back_to_the_tile_just_left() {
        // The band's own cluster: one site under it paying 17 hands 17. The rich patch is
        // reachable only from a tile the band would have to walk to — one step toward it, from
        // where the band's own site is still in reach for the hands the rich patch does not need.
        let view_with_east = |ceiling: f32| {
            let mut view = bare();
            add_site(&mut view, HERE, 1.0, 17.0);
            add_site(&mut view, EAST, 3.0, ceiling);
            view
        };
        let specialist = land("forager");
        // East pays 6 to two hands and the other fifteen take 15 here: 21 against 17 is 19% of
        // the target — under the forager's quarter.
        let close = view_with_east(6.0);
        assert!(
            specialist
                .better_ground(&close, &falling(&close), own_band(&close), None)
                .is_none(),
            "distinctness is not improvement"
        );
        // East pays 30 to ten hands and the other seven take 7 here: 37 against 17 clears it.
        let clear = view_with_east(30.0);
        let proposal = specialist
            .better_ground(&clear, &falling(&clear), own_band(&clear), None)
            .expect("a margin's worth better");
        let target = move_target(&proposal);
        let grid = clear.grid();
        assert!(
            grid.distance(HERE, target) == 1 && grid.distance(target, EAST) <= WORK_RANGE,
            "{}",
            proposal.reason
        );
        assert!(
            proposal
                .reason
                .starts_with("better ground in view: 2 sites at")
                && proposal.reason.ends_with("take 37.0/turn vs 17.0 here"),
            "{}",
            proposal.reason
        );
        assert_eq!(
            proposal.memo,
            Some(Memo::Move {
                band: BAND,
                target,
                from: HERE
            })
        );
        // The band moved 4,2 → here last turn; 4,2 still out-takes here by any margin, and is
        // not offered — the tile it just left is the one reading it cannot trust — so the next
        // tile that reaches the east patch is.
        let mut just_left = falling(&clear);
        just_left.record_choices(
            TICK - 1,
            [(
                "land:move:7001".to_owned(),
                Some(Memo::Move {
                    band: BAND,
                    target: HERE,
                    from: target,
                }),
            )]
            .into_iter(),
        );
        // The next frame: the band stands on the tile it moved to, so the move is done and only
        // the departure is remembered.
        just_left.observe(&clear, FACTION);
        let elsewhere = specialist
            .better_ground(&clear, &just_left, own_band(&clear), None)
            .expect("another tile reaches the east patch");
        assert_ne!(move_target(&elsewhere), target, "{}", elsewhere.reason);
        assert!(
            specialist
                .better_ground(&clear, &falling(&clear), own_band(&clear), None)
                .is_some(),
            "with no departure remembered, the same ground is offered"
        );
    }

    #[test]
    fn better_ground_needs_a_falling_runway_and_then_persists_until_arrival() {
        let view = a_cluster_north_and_a_rich_patch_east();
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.observe(&view, FACTION);
        let specialist = land("forager");
        assert!(
            specialist
                .better_ground(&view, &memory, own_band(&view), None)
                .is_none(),
            "no runway remembered, so it is not falling"
        );
        memory.remember_runways(&view, FACTION);
        let mut later = view.clone_view();
        later.snapshot.populations[0].turns_of_food -= 1.0;
        let proposal = specialist
            .better_ground(&later, &memory, own_band(&later), None)
            .expect("a cluster in view");
        assert_eq!(proposal.intent, "land:move:7001");
        assert_eq!(proposal.cost.moves, vec![BAND]);
        assert!(proposal.cost.rows.is_empty());
        assert_eq!(move_target(&proposal), NORTH, "{}", proposal.reason);
        // Accepted: the memory learns the target and the intent persists, runway or no runway.
        memory.record_choices(TICK, [(proposal.intent.clone(), proposal.memo)].into_iter());
        let again = specialist
            .better_ground(&view, &memory, own_band(&view), None)
            .expect("persists");
        assert_eq!(again.intent, proposal.intent);
        assert_eq!(again.commands, proposal.commands);
        // Arrived: the target clears and nothing is proposed.
        let mut arrived = view.clone_view();
        arrived.snapshot.populations[0].current_x = NORTH.x;
        arrived.snapshot.populations[0].current_y = NORTH.y;
        memory.observe(&arrived, FACTION);
        assert!(specialist
            .better_ground(&arrived, &memory, own_band(&arrived), None)
            .is_none());
    }

    /// A band may not stand on water (`ensure_land_tile` refuses a `move_band` onto a
    /// `WATER`-tagged tile), and the frame says which tiles are: the north tile flooded, the
    /// best dry tile reaches two of the three sites — 18 a turn, still ahead of the east patch.
    #[test]
    fn better_ground_never_stands_a_band_on_water() {
        let mut view = a_cluster_north_and_a_rich_patch_east();
        for row in &mut view.snapshot.tiles {
            if Tile::new(row.x, row.y) == NORTH {
                row.terrain_tags = TerrainTags::WATER;
            }
        }
        let proposal = land("forager")
            .better_ground(&view, &falling(&view), own_band(&view), None)
            .expect("a dry tile reaching the cluster");
        let target = move_target(&proposal);
        assert_ne!(target, NORTH, "{}", proposal.reason);
        assert!(
            proposal
                .reason
                .starts_with("better ground in view: 2 sites at")
                && proposal.reason.contains("take 18.0/turn"),
            "{}",
            proposal.reason
        );
    }

    /// The reading for the band with no sites, whose far covering names `target` as the
    /// move-everyone hex and whose near ring feeds `local_feeds` people.
    fn move_all_ground(view: &SeatView, target: Tile, local_feeds: f32) -> BandGround {
        use crate::ground::{Classified, Reading, Shape};
        let band = own_band(view);
        let reading = Reading::from_sites(
            view.grid(),
            band_tile(band),
            band.size,
            band.working_age,
            (band.founding_min_workers, band.founding_parent_min_workers),
            band.food_need / band.size.max(1) as f32,
            Vec::new(),
            Vec::new(),
        );
        let empty = Shape {
            bands: Vec::new(),
            people_fed: 0.0,
            people_fed_tended: 0.0,
            people_fed_field: 0.0,
            people_uncovered: band.size,
            move_target: None,
        };
        let classified = Classified {
            kind: StartKind::MoveAll,
            stay: empty.clone(),
            local: Shape {
                people_fed: local_feeds,
                ..empty.clone()
            },
            far: Shape {
                move_target: Some((target.x, target.y)),
                ..empty.clone()
            },
            visible: empty.clone(),
            move_target: Some((target.x, target.y)),
            around_target: Some(Shape {
                people_fed: band.size as f32,
                ..empty
            }),
        };
        BandGround {
            reading,
            classified,
        }
    }

    /// **The reading's move-everyone target is `Land`'s move.** With the near ring unable to
    /// feed the band and the far covering naming a hex, the band is walked there — runway
    /// falling or not, at the whole-band score — and the intent persists while the reading
    /// still says so; a near ring that feeds everyone leaves the usual rule in charge, which has
    /// nothing to say here.
    #[test]
    fn a_shape_with_a_move_target_and_a_short_near_ring_moves_everyone() {
        let mut view = bare();
        add_site(&mut view, EAST, 3.0, 15.0);
        let specialist = land("forager");
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.observe(&view, FACTION);
        let short = move_all_ground(&view, EAST, 10.0);
        let proposal = specialist
            .better_ground(&view, &memory, own_band(&view), Some(&short))
            .expect("the whole band moves");
        assert_eq!(move_target(&proposal), EAST);
        assert_eq!(proposal.intent, "land:move:7001");
        assert!(
            (proposal.score - MOVE_ALL_SCORE).abs() < 1e-6,
            "{}",
            proposal.score
        );
        assert_eq!(
            proposal.reason,
            "move everyone: to 5,0 — the ground around it feeds 30 of 30 people, the near ring 10"
        );
        assert_eq!(proposal.cost.moves, vec![BAND]);
        // Accepted: the intent persists while the reading still names the target.
        memory.record_choices(TICK, [(proposal.intent.clone(), proposal.memo)].into_iter());
        let again = specialist
            .better_ground(&view, &memory, own_band(&view), Some(&short))
            .expect("persists");
        assert_eq!(again.commands, proposal.commands);
        // The near ring feeds everyone — the reading's kind is not `MoveAll` — so no
        // move-everyone, and with the runway not falling the usual rule proposes nothing.
        let mut fed = move_all_ground(&view, EAST, 30.0);
        fed.classified.kind = StartKind::SplitLocal;
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(specialist
            .better_ground(&view, &memory, own_band(&view), Some(&fed))
            .is_none());
    }

    #[test]
    fn room_splits_a_large_band_on_owned_ground_under_expand_only() {
        let mut view = a_view();
        let specialist = land("rover");
        view.snapshot.populations[0].size = 30;
        view.snapshot.populations[0].working_age = 17;
        assert!(
            specialist.room(&view, &plan(), own_band(&view)).is_none(),
            "standing on no owned patch"
        );
        view.snapshot.forage_patches.push(ForagePatchState {
            x: HERE.x,
            y: HERE.y,
            owner: Some(FACTION),
            carrying_capacity: 30.0,
            ..Default::default()
        });
        let proposal = specialist
            .room(&view, &plan(), own_band(&view))
            .expect("room");
        assert_eq!(proposal.intent, "land:split:7001");
        assert!(matches!(
            proposal.commands[0],
            CommandPayload::SplitBand { workers: 8, .. }
        ));
        assert_eq!(proposal.cost.workers, 8);
        assert!(
            Land::new(
                FACTION,
                specialist.floors,
                false,
                specialist.runway_floor_turns
            )
            .room(&view, &plan(), own_band(&view))
            .is_none(),
            "a people that holds what it has does not split for room"
        );
        assert!(
            land("forager")
                .room(&view, &plan(), own_band(&view))
                .is_none(),
            "below the forager's split size of 40"
        );
    }

    /// The alarm reads the cluster from where the band stands: the fixture's near and rich
    /// patches are both in reach, so 17 hands take 34 there without moving. A band eating more
    /// than any tile in view offers is short; a rival standing on the rich patch takes it off
    /// the table; ground the rival owns is nobody's cluster. (The fixture's far patch is out of
    /// this world: through the horizontal wrap a tile three steps off reaches it.)
    #[test]
    fn the_alarm_is_ground_that_cannot_feed_the_band_with_nothing_better_in_view() {
        let mut view = a_view();
        view.snapshot
            .forage_patches
            .retain(|patch| Tile::new(patch.x, patch.y) != FAR_PATCH);
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        view.snapshot.populations[0].food_need = 30.0;
        assert!(
            land("forager").alarm(&view, &memory).is_none(),
            "34 a turn from where it stands covers 30"
        );
        view.snapshot.populations[0].food_need = 100.0;
        assert_eq!(
            land("forager")
                .alarm(&view, &memory)
                .map(|alarm| alarm.kind),
            Some(AlarmKind::LandShort),
            "nothing in view feeds a hundred"
        );
        // A rival standing on the rich patch takes it off the table: 17 on the near patch is 17.
        view.snapshot.populations[0].food_need = 30.0;
        view.snapshot.populations.push(PopulationCohortState {
            faction: FACTION + 1,
            band_id: BAND + 1,
            current_x: RICH_PATCH.x,
            current_y: RICH_PATCH.y,
            ..Default::default()
        });
        assert_eq!(
            land("forager")
                .alarm(&view, &memory)
                .map(|alarm| alarm.kind),
            Some(AlarmKind::LandShort)
        );
        view.snapshot.populations[0].food_need = 17.0;
        assert!(
            land("forager").alarm(&view, &memory).is_none(),
            "the near patch (1.0 a worker) still feeds seventeen"
        );
        for patch in &mut view.snapshot.forage_patches {
            patch.owner = Some(FACTION + 1);
        }
        assert_eq!(
            land("forager")
                .alarm(&view, &memory)
                .map(|alarm| alarm.kind),
            Some(AlarmKind::LandShort),
            "the rival's ground is not the band's cluster"
        );
    }

    /// ⛔ **GROUND `Food` CANNOT WORK IS NOT BETTER GROUND.** `assign_labor … forage` is refused
    /// *"nobody gathers here"* off a food module, so a rich patch that carries none is ground the
    /// band would stand beside and be refused every assignment on. It fails twice over: *better
    /// ground* walks the band there, and the same patch, counted as "something better in view",
    /// is what suppresses the `land_short` alarm that would have moved it somewhere it could eat.
    #[test]
    fn a_rich_patch_that_is_no_gathering_site_neither_attracts_a_move_nor_suppresses_the_alarm() {
        let mut view = bare();
        // Only one patch in the world, three steps away, paying far more than the bare ground
        // here — and carrying no food module.
        view.snapshot.forage_patches = vec![ForagePatchState {
            x: EAST.x,
            y: EAST.y,
            owner: None,
            per_worker_yield: 9.0,
            carrying_capacity: 90.0,
            biomass: 135.0,
            provisions_per_biomass: 1.0,
            ..Default::default()
        }];
        view.snapshot.populations[0].food_need = 4.0;

        let specialist = land("forager");
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.observe(&view, FACTION);
        memory.remember_runways(&view, FACTION);
        view.snapshot.populations[0].turns_of_food -= 1.0;
        assert!(
            specialist
                .better_ground(&view, &memory, own_band(&view), None)
                .is_none(),
            "a falling runway, and still nowhere the band could gather"
        );
        assert_eq!(
            specialist.alarm(&view, &memory).map(|alarm| alarm.kind),
            Some(AlarmKind::LandShort),
            "nothing workable in view is the alarm, not a reason to stay quiet"
        );

        // The same patch, now a gathering site: both answers flip.
        make_a_gathering_site(&mut view, EAST);
        let proposal = specialist
            .better_ground(&view, &memory, own_band(&view), None)
            .expect("a workable patch is better ground");
        assert!(
            view.grid().distance(move_target(&proposal), EAST) <= WORK_RANGE,
            "{}",
            proposal.reason
        );
        assert!(specialist.alarm(&view, &memory).is_none());
    }

    /// ⛔ **The alarm compares a rate to a rate.** Against `carrying_capacity` — a standing biomass
    /// two orders of magnitude larger than a band's appetite — it could essentially never fire.
    #[test]
    fn the_alarm_weighs_what_the_crew_harvests_per_turn_not_the_biomass_standing_here() {
        let mut view = bare();
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        // The band's own ground: a great deal of biomass standing, paying a worker almost nothing.
        // Nothing else is on the table, so only this ground answers the question.
        view.snapshot.forage_patches = vec![ForagePatchState {
            x: HERE.x,
            y: HERE.y,
            owner: None,
            per_worker_yield: 0.05,
            carrying_capacity: 195.0,
            biomass: 292.5,
            provisions_per_biomass: 1.0,
            ..Default::default()
        }];
        make_a_gathering_site(&mut view, HERE);
        let band = &mut view.snapshot.populations[0];
        band.working_age = 17;
        band.food_need = 4.0;
        assert_eq!(
            land("forager")
                .alarm(&view, &memory)
                .map(|alarm| alarm.kind),
            Some(AlarmKind::LandShort),
            "17 hands × 0.05 = 0.85 a turn against 4.0 eaten a turn"
        );
        // The same 195 of standing biomass, now paying a worker enough to feed the band.
        view.snapshot.forage_patches[0].per_worker_yield = 1.0;
        assert!(
            land("forager").alarm(&view, &memory).is_none(),
            "17 hands × 1.0 covers the 4.0 eaten, and the biomass never moved"
        );
    }

    /// ⛔ **Better ground is the ground that pays a worker more, not the ground carrying the most
    /// biomass.** On the bench's seed 23 the band's own tile held the most `carrying_capacity` in
    /// its neighbourhood and the worst `per_worker_yield` in it — so ranking on capacity found
    /// nothing better than where it stood, and the band sat there and starved. Under the cluster
    /// reading the rate is what the hands are dealt to: two patches out of reach in opposite
    /// directions, the band walks toward the one paying a worker more, however little it holds.
    #[test]
    fn better_ground_follows_the_per_worker_yield_and_not_the_carrying_capacity() {
        let mut view = bare();
        // Here: the richest stand in reach, and the worst rate in it.
        add_site(&mut view, HERE, 0.25, 292.5);
        // Three steps east: less biomass standing, more of it reaching a worker. Three steps
        // west: a great deal standing, and a poor rate.
        let west = Tile::new(0, 2);
        add_site(&mut view, EAST, 0.56, 105.0);
        add_site(&mut view, west, 0.30, 225.0);
        let proposal = land("forager")
            .better_ground(&view, &falling(&view), own_band(&view), None)
            .expect("two tiles in reach pay a worker more than this one does");
        let target = move_target(&proposal);
        let grid = view.grid();
        assert!(
            grid.distance(target, EAST) <= WORK_RANGE && grid.distance(target, west) > WORK_RANGE,
            "the best rate, not the most biomass: {}",
            proposal.reason
        );
    }

    /// **The *rejoin* fixture**: a 24-wide wrapped raster, everything discovered and walkable, the
    /// fixture band `HERE` short of food with no link, and a fed own band `HELPER_GAP` hexes east
    /// on the same row.
    const HELPER_GAP: u32 = 7;
    const HELPER: u64 = 7002;
    const WIDE: u32 = 24;

    fn rejoin_view(with_link: bool, helper_fed: bool, helper_present: bool) -> SeatView {
        let mut view = bare();
        let template = view.snapshot.tiles[0].clone();
        view.snapshot.visibility_raster.width = WIDE;
        view.snapshot.visibility_raster.samples = vec![
            crate::view::VISIBILITY_DISCOVERED;
            (WIDE * view.snapshot.visibility_raster.height)
                as usize
        ];
        view.snapshot.tiles = (0..WIDE * view.snapshot.visibility_raster.height)
            .map(|index| sim_runtime::TileState {
                x: index % WIDE,
                y: index / WIDE,
                terrain_tags: TerrainTags::empty(),
                ..template.clone()
            })
            .collect();
        let floor = AiProfiles::builtin()
            .profile("forager")
            .unwrap()
            .food
            .runway_floor_turns;
        // One hex a turn, so a walk in turns reads as its distance.
        view.snapshot.populations[0].band_move_tiles_per_turn = 1.0;
        view.snapshot.populations[0].turns_of_food = floor - 1.0;
        if with_link {
            view.snapshot.populations[0].pooling_links = vec![sim_runtime::PoolingLinkState {
                band_id: HELPER,
                distance_tiles: 1,
                rung_id: String::new(),
            }];
        }
        if helper_present {
            let mut helper = view.snapshot.populations[0].clone();
            helper.band_id = HELPER;
            helper.current_x = HERE.x + HELPER_GAP;
            helper.turns_of_food = if helper_fed { floor + 1.0 } else { floor - 1.0 };
            helper.pooling_links = Vec::new();
            view.snapshot.populations.push(helper);
        }
        view
    }

    fn rejoin_of(view: &SeatView, memory: &SeatMemory) -> Option<Proposal> {
        land("forager").rejoin(view, memory, own_band(view))
    }

    #[test]
    fn a_short_unlinked_band_walks_to_within_reach_of_a_fed_band() {
        let view = rejoin_view(false, true, true);
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        let proposal = rejoin_of(&view, &memory).expect("rejoin fires");
        let target = move_target(&proposal);
        let grid = view.grid();
        let helper_at = Tile::new(HERE.x + HELPER_GAP, HERE.y);
        assert!(grid.distance(target, helper_at) <= LINK_REACH_TILES);
        assert_eq!(
            grid.distance(HERE, target),
            HELPER_GAP - LINK_REACH_TILES,
            "the nearest tile to the hungry band that is in reach"
        );
        assert_eq!(proposal.intent, "land:move:7001");
        assert!((proposal.score - MOVE_ALL_SCORE).abs() < 1e-6);
        assert!(proposal
            .reason
            .starts_with("rejoin: no band in reach and food short; walking to"));
        assert!(proposal.reason.ends_with("beside band 7002"));
        // Only one land:move goes out for the band, and it is the rejoin.
        let out = land("forager").propose(
            &view,
            &plan(),
            &memory,
            &crate::ground::GroundReadings::new(),
        );
        let moves: Vec<&Proposal> = out
            .proposals
            .iter()
            .filter(|p| p.intent == "land:move:7001")
            .collect();
        assert_eq!(moves.len(), 1);
        assert!(moves[0].reason.starts_with("rejoin"));
    }

    #[test]
    fn a_band_with_a_positive_net_stays_where_it_is() {
        let mut view = rejoin_view(false, true, true);
        steady_row(&mut view, 1.0);
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(rejoin_of(&view, &memory).is_none());
    }

    /// One lean hunt turn lands nothing, but the rows' steady income covers the need: the band is
    /// not earning less than it eats, so no walk starts; and a fat kill turn does not hide a steady
    /// shortfall.
    #[test]
    fn one_lean_turn_does_not_start_a_rejoin_and_one_fat_turn_does_not_block_it() {
        let mut view = rejoin_view(false, true, true);
        steady_row(&mut view, 1.0);
        view.snapshot.populations[0].food_income = 0.0;
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(rejoin_of(&view, &memory).is_none());

        steady_row(&mut view, 0.0);
        let band = &mut view.snapshot.populations[0];
        band.food_income = band.food_need * 2.0;
        assert!(rejoin_of(&view, &memory).is_some());
    }

    /// Replaces the band's rows with one whose steady income is `share` of its need.
    fn steady_row(view: &mut SeatView, share: f32) {
        let band = &mut view.snapshot.populations[0];
        band.labor_assignments = vec![sim_runtime::LaborAssignmentState {
            realized_yield: band.food_need * share,
            ..Default::default()
        }];
    }

    #[test]
    fn a_band_whose_ground_feeds_it_sustained_stays_where_it_is() {
        let mut view = rejoin_view(false, true, true);
        add_site(&mut view, HERE, 10.0, 100.0);
        view.snapshot
            .forage_patches
            .last_mut()
            .unwrap()
            .regrowth_samples = vec![100.0];
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(rejoin_of(&view, &memory).is_none());
    }

    #[test]
    fn a_band_that_cannot_eat_for_the_whole_walk_stays_where_it_is() {
        let mut view = rejoin_view(false, true, true);
        let band = &mut view.snapshot.populations[0];
        band.turns_of_food = (HELPER_GAP - LINK_REACH_TILES) as f32 - 1.0;
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(rejoin_of(&view, &memory).is_none());
        view.snapshot.populations[0].turns_of_food = (HELPER_GAP - LINK_REACH_TILES) as f32;
        assert!(
            rejoin_of(&view, &memory).is_some(),
            "exactly the walk is enough"
        );
    }

    /// A walk once started goes on without the three gates (the runway falls as it walks), but
    /// only a target the memory holds under a rejoin; a better-ground target is not continued.
    #[test]
    fn a_started_rejoin_continues_but_a_better_ground_target_is_not_one() {
        let mut view = rejoin_view(false, true, true);
        let started = rejoin_of(
            &view,
            &SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW),
        )
        .expect("rejoin starts");
        let target = move_target(&started);
        // The walk is under way: the band is now positive-net and cannot feed the whole walk.
        view.snapshot.populations[0].food_income = view.snapshot.populations[0].food_need;
        view.snapshot.populations[0].turns_of_food = 1.0;
        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.record_choices(TICK, [(started.intent.clone(), started.memo)].into_iter());
        assert!(memory.is_rejoining(BAND));
        let continued = rejoin_of(&view, &memory).expect("a started walk goes on");
        assert_eq!(move_target(&continued), target);

        let mut memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        memory.record_choices(
            TICK,
            [(
                started.intent.clone(),
                Some(Memo::Move {
                    band: BAND,
                    target,
                    from: HERE,
                }),
            )]
            .into_iter(),
        );
        assert!(!memory.is_rejoining(BAND));
        assert!(
            rejoin_of(&view, &memory).is_none(),
            "a better-ground target within reach is not continued as a rejoin"
        );
    }

    #[test]
    fn a_linked_band_does_not_rejoin() {
        let view = rejoin_view(true, true, true);
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(rejoin_of(&view, &memory).is_none());
    }

    #[test]
    fn a_fed_isolated_band_does_not_rejoin() {
        let mut view = rejoin_view(false, true, true);
        view.snapshot.populations[0].turns_of_food = 1000.0;
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(rejoin_of(&view, &memory).is_none());
    }

    #[test]
    fn with_no_fed_own_band_there_is_no_rejoin() {
        let memory = SeatMemory::new(NO_MEMORY_DECAY, SETTLE, PATCH_WINDOW);
        assert!(rejoin_of(&rejoin_view(false, true, false), &memory).is_none());
        assert!(rejoin_of(&rejoin_view(false, false, true), &memory).is_none());
    }

    /// The reach restated here is the server's shipped `reach_tiles`.
    #[test]
    fn the_link_reach_matches_the_shipped_config() {
        const SUPPLY_NETWORK: &str =
            include_str!("../../../core_sim/src/data/supply_network_config.json");
        let parsed: serde_json::Value = serde_json::from_str(SUPPLY_NETWORK).expect("parses");
        assert_eq!(
            parsed["reach_tiles"].as_u64(),
            Some(u64::from(LINK_REACH_TILES)),
            "supply_network_config.json `reach_tiles`"
        );
    }

    /// The test-only clone a fixture view needs: `SeatView` is not `Clone`.
    trait CloneView {
        fn clone_view(&self) -> SeatView;
    }

    impl CloneView for SeatView {
        fn clone_view(&self) -> SeatView {
            SeatView {
                snapshot: self.snapshot.clone(),
                last_acted_tick: self.last_acted_tick,
            }
        }
    }
}
