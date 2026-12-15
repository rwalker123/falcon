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

/// **What a sync reads to time a walk**: the turn, where each band's camp stands and the map and
/// pace the distance is measured on.
#[derive(Debug, Clone, Default)]
pub struct StationPlan {
    pub tick: u64,
    pub tiles: BTreeMap<BandId, UVec2>,
    pub grid_width: u32,
    pub wrap: bool,
    pub tiles_per_turn: u32,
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
                    to: best,
                    arrives_turn: plan.tick + u64::from(turns),
                });
            }
        }
    }
}
