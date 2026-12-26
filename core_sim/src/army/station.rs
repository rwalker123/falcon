//! **Where a guard's Squads stand.** A Squad's *home* band pays for it (its levy row) and feeds it;
//! its *station* is the band whose camp it defends. A station is changed by `unit_station`, takes
//! a walk of `station_walk_turns`, and a unit on the road defends no camp.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use super::system::{best_home, BandFacts, TribeFacts};
use super::{OrderOfBattle, StationWalk, UnitId};
use crate::components::{BandId, PopulationCohort, ResidentBand, Tile};
use crate::resources::{SimulationConfig, SimulationTick};

/// **The walk between two camps, in turns**: `work_party::walk_turns` of the hex distance at the
/// band walking pace. The one function the command, the wire's `stationWalks` table and the sync's
/// re-pointing all read; `0` means the unit is there at once.
pub fn station_walk_turns(
    from: UVec2,
    to: UVec2,
    grid_width: u32,
    wrap: bool,
    tiles_per_turn: u32,
) -> u32 {
    let distance = crate::grid_utils::hex_distance_wrapped(from, to, grid_width, wrap);
    crate::work_party::walk_turns(distance, tiles_per_turn)
}

/// **The walk from a unit's tile to a sighted army's tile, in turns**: `station_walk_turns` at the
/// band walking pace. The one function the wire's `attackWalks` table (and any later reader of "how
/// long to reach that army") asks. **An estimate: the army moves**, so the real chase can run longer
/// or shorter; `0` means the unit stands on the army's hex.
pub fn attack_walk_turns(
    unit_at: UVec2,
    army_at: UVec2,
    grid_width: u32,
    wrap: bool,
    tiles_per_turn: u32,
) -> u32 {
    station_walk_turns(unit_at, army_at, grid_width, wrap, tiles_per_turn)
}

/// **What a sync reads to time a walk**: the turn, where each band's camp stands and the map and
/// pace the distance is measured on.
#[derive(Debug, Clone, Default)]
pub struct StationPlan {
    pub tick: u64,
    pub tiles: BTreeMap<BandId, UVec2>,
    pub grid_width: u32,
    pub wrap: bool,
    pub tiles_per_turn: u32,
    /// Headquarters people by unit level (`command_config.json`), what a sync gives each new
    /// headquarters its want from.
    pub headquarters_people: Vec<u32>,
}

impl StationPlan {
    /// The walk from `from`'s camp to `to`'s, in turns; `0` when either camp's tile is unknown.
    pub fn turns(&self, from: BandId, to: BandId) -> u32 {
        match (self.tiles.get(&from), self.tiles.get(&to)) {
            (Some(&a), Some(&b)) => {
                station_walk_turns(a, b, self.grid_width, self.wrap, self.tiles_per_turn)
            }
            _ => 0,
        }
    }

    /// **Where a walking unit has got to**: `min(distance, (tick - since_turn) x pace)` hexes along
    /// the route from the walk's `from` camp toward the `to` camp's CURRENT tile, stepped by
    /// [`crate::systems::step_toward`], the step a band's own move takes. At or past its arrival
    /// turn it stands on the `to` camp's tile. `None` when the `to` camp's tile is unknown.
    pub fn walk_position(&self, walk: &StationWalk) -> Option<UVec2> {
        let to = *self.tiles.get(&walk.to)?;
        if self.tick >= walk.arrives_turn {
            return Some(to);
        }
        let from = self.tiles.get(&walk.from).copied().unwrap_or(to);
        let distance =
            crate::grid_utils::hex_distance_wrapped(from, to, self.grid_width, self.wrap);
        let covered = self
            .tick
            .saturating_sub(walk.since_turn)
            .saturating_mul(u64::from(self.tiles_per_turn))
            .min(u64::from(distance));
        let hexes = u32::try_from(covered).unwrap_or(distance);
        Some(crate::systems::step_toward(
            from,
            to,
            hexes,
            self.grid_width,
            self.wrap,
        ))
    }

    /// Read the plan off a bare world.
    pub fn of_world(world: &mut World) -> Self {
        let cohorts: Vec<(BandId, Entity)> = world
            .query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>()
            .iter(world)
            .map(|(band, cohort)| (*band, cohort.current_tile))
            .collect();
        let tiles = cohorts
            .into_iter()
            .filter_map(|(band, tile)| world.get::<Tile>(tile).map(|t| (band, t.position)))
            .collect();
        let (grid_width, wrap) = world
            .get_resource::<SimulationConfig>()
            .map_or((0, false), |sim| {
                (sim.grid_size.x, sim.map_topology.wrap_horizontal)
            });
        Self {
            tick: world
                .get_resource::<SimulationTick>()
                .map_or(0, |tick| tick.0),
            tiles,
            grid_width,
            wrap,
            tiles_per_turn: world
                .get_resource::<crate::labor_config::LaborConfigHandle>()
                .map_or(1, |handle| handle.get().band_move_tiles_per_turn),
            headquarters_people: crate::leader_help::config_of_world(world)
                .headquarters_people
                .clone(),
        }
    }
}

impl OrderOfBattle {
    /// **Land the walks that have arrived, and re-point the units whose station is gone.**
    ///
    /// - A walk with `arrives_turn <= tick` lands: the unit's station is the band it walked to
    ///   (`None` when that is its home band).
    /// - A unit whose station, or whose walk's target, is no longer a member band of its guard's
    ///   tribe walks to the tribe's `best_home` from its home band's camp.
    pub(crate) fn advance_stations(
        &mut self,
        live: &BTreeMap<BandId, &BandFacts>,
        tribes: &BTreeMap<crate::tribe::TribeId, &TribeFacts>,
        plan: &StationPlan,
    ) {
        let ids: Vec<UnitId> = self
            .units
            .values()
            .filter(|unit| unit.holds_soldiers())
            .map(|unit| unit.id)
            .collect();
        for id in ids {
            let members: BTreeSet<BandId> = self
                .guard_above(id)
                .and_then(|guard| self.units.get(&guard))
                .and_then(|guard| guard.tribe)
                .and_then(|tribe| tribes.get(&tribe))
                .map(|tribe| tribe.members.clone())
                .unwrap_or_default();
            let tribe_best = self
                .guard_above(id)
                .and_then(|guard| self.units.get(&guard))
                .and_then(|guard| guard.tribe)
                .and_then(|tribe| tribes.get(&tribe))
                .and_then(|tribe| best_home(tribe, live));
            let Some(unit) = self.units.get_mut(&id) else {
                continue;
            };
            let valid = |band: BandId| members.contains(&band) && live.contains_key(&band);
            if let Some(walk) = unit.station_walk {
                if valid(walk.to) {
                    if walk.arrives_turn <= plan.tick {
                        unit.station = (Some(walk.to) != unit.band).then_some(walk.to);
                        unit.station_walk = None;
                    }
                    continue;
                }
            } else if unit.station.is_none_or(valid) {
                continue;
            }
            // The station (or the walk's target) is gone: walk to the best home, from the station
            // when it still stands, else from the home band's camp.
            let (Some(home), Some(best)) = (unit.band, tribe_best) else {
                unit.station = None;
                unit.station_walk = None;
                continue;
            };
            unit.station_walk = None;
            let from = match unit.station {
                Some(station) if valid(station) => station,
                _ => {
                    unit.station = None;
                    home
                }
            };
            if best == from {
                continue;
            }
            let turns = plan.turns(from, best);
            if turns == 0 {
                unit.station = (best != home).then_some(best);
            } else {
                unit.station_walk = Some(StationWalk {
                    from,
                    to: best,
                    since_turn: plan.tick,
                    arrives_turn: plan.tick + u64::from(turns),
                });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PACE: u32 = 1;
    const GRID_WIDTH: u32 = 40;
    const DISTANCE: u32 = 3;
    const START_TURN: u64 = 5;
    const FROM: BandId = BandId(1);
    const TO: BandId = BandId(2);

    fn plan_at(tick: u64, to_tile: UVec2) -> StationPlan {
        StationPlan {
            tick,
            tiles: BTreeMap::from([(FROM, UVec2::new(10, 10)), (TO, to_tile)]),
            grid_width: GRID_WIDTH,
            wrap: false,
            tiles_per_turn: PACE,
            headquarters_people: Vec::new(),
        }
    }

    fn walk() -> StationWalk {
        StationWalk {
            from: FROM,
            to: TO,
            since_turn: START_TURN,
            arrives_turn: START_TURN + u64::from(DISTANCE),
        }
    }

    #[test]
    fn a_three_tile_walk_reads_one_and_two_hexes_along_then_the_station() {
        let to = UVec2::new(10 + DISTANCE, 10);
        let at = |tick| plan_at(tick, to).walk_position(&walk()).unwrap();
        assert_eq!(at(START_TURN), UVec2::new(10, 10), "not yet set out");
        assert_eq!(at(START_TURN + 1), UVec2::new(11, 10));
        assert_eq!(at(START_TURN + 2), UVec2::new(12, 10));
        assert_eq!(at(START_TURN + 3), to, "arrival is the station's tile");
    }

    #[test]
    fn a_walk_aims_at_the_station_camps_current_tile() {
        let moved = UVec2::new(10, 10 + DISTANCE);
        let at = plan_at(START_TURN + 1, moved)
            .walk_position(&walk())
            .unwrap();
        assert_eq!(at, UVec2::new(10, 11));
    }

    #[test]
    fn an_attack_walk_is_the_hex_distance_over_the_pace_rounded_up() {
        let from = UVec2::new(10, 10);
        let there = UVec2::new(10 + DISTANCE, 10);
        assert_eq!(
            attack_walk_turns(from, there, GRID_WIDTH, false, PACE),
            DISTANCE
        );
        assert_eq!(attack_walk_turns(from, there, GRID_WIDTH, false, 2), 2);
        assert_eq!(attack_walk_turns(from, from, GRID_WIDTH, false, PACE), 0);
    }
}
