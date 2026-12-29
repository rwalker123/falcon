//! **Where a guard's Squads stand.** A Squad's *home* band pays for it (its levy row) and feeds it;
//! its *station* is the band whose camp it defends. A station is changed by `unit_station`, is walked
//! to a turn at a time like any other move (`crate::travel`), and a unit on the road defends no camp.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use super::system::{best_home, BandFacts, TribeFacts};
use super::{OrderOfBattle, StationWalk, UnitId};
use crate::components::{BandId, PopulationCohort, ResidentBand, Tile};
use crate::movement::{NO_WAY_REASON, NO_WAY_THROUGH};
use crate::movement_config::MovementConfig;
use crate::orders::FactionId;
use crate::resources::{CommandEventEntry, CommandEventKind};
use crate::travel::{walk_one_turn, Goal, Travel, TravelProgress, Traveller, WalkOutcome};

/// **Where each band's camp stands**, which a sync reads to start and land walks.
#[derive(Debug, Clone, Default)]
pub struct StationPlan {
    pub tiles: BTreeMap<BandId, UVec2>,
    /// Headquarters people by unit level (`command_config.json`), what a sync gives each new
    /// headquarters its want from.
    pub headquarters_people: Vec<u32>,
}

impl StationPlan {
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
        Self {
            tiles,
            headquarters_people: crate::leader_help::config_of_world(world)
                .headquarters_people
                .clone(),
        }
    }

    /// The hex `unit` is on: where its walk has got to, else the camp it stands in.
    pub fn stands_on(&self, unit: &super::Unit) -> Option<UVec2> {
        match &unit.station_walk {
            Some(walk) => Some(walk.at),
            None => self.tiles.get(&unit.station_or_home()?).copied(),
        }
    }
}

/// The feed line of `unit`'s people when `who` ("The unit", "The headquarters") found no way through
/// and turned for home.
pub(crate) fn turned_back_entry(
    tick: u64,
    faction: FactionId,
    unit: UnitId,
    who: &str,
) -> CommandEventEntry {
    CommandEventEntry::new(
        tick,
        CommandEventKind::CancelOrder,
        faction,
        format!("{NO_WAY_THROUGH} {who} is heading home."),
        Some(format!(
            "status=returning reason={NO_WAY_REASON} unit={}",
            unit.0
        )),
    )
}

impl StationWalk {
    /// A walk setting out from `at`, keeping whatever travel time and memory `progress` holds.
    pub fn new(from: BandId, to: BandId, at: UVec2, progress: TravelProgress) -> Self {
        Self {
            from,
            to,
            at,
            progress,
            moved_turn: None,
        }
    }
}

impl OrderOfBattle {
    /// **Land the walks that have arrived, and re-point the units whose station is gone.**
    ///
    /// - A walk standing on its target's camp lands: the unit's station is the band it walked to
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
            if let Some(walk) = &unit.station_walk {
                if valid(walk.to) {
                    if plan.tiles.get(&walk.to) == Some(&walk.at) {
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
            let walking = unit.station_walk.take();
            let from = match unit.station {
                Some(station) if valid(station) => station,
                _ => {
                    unit.station = None;
                    home
                }
            };
            if walking.is_none() && best == from {
                continue;
            }
            // Where it is: on the road, or at the camp it stands in.
            let (at, progress) = match walking {
                Some(walk) => (Some(walk.at), walk.progress),
                None => (plan.tiles.get(&from).copied(), TravelProgress::default()),
            };
            match at {
                Some(at) if plan.tiles.get(&best) != Some(&at) => {
                    unit.station_walk = Some(StationWalk::new(from, best, at, progress));
                }
                _ => unit.station = (best != home).then_some(best),
            }
        }
    }

    /// **Walk every unit on the road one turn**, once per `tick` however often it is called, and
    /// land those that reach the camp they were sent to. A unit with no way there turns for home,
    /// and is returned so its people can be told once.
    pub fn step_station_walks(
        &mut self,
        tick: u64,
        plan: &StationPlan,
        movement: &MovementConfig,
        travel: &mut Travel,
    ) -> Vec<(FactionId, UnitId)> {
        let mut turned_back = Vec::new();
        let pace = Traveller::StationedUnit.pace(movement);
        for unit in self.units.values_mut() {
            let Some(walk) = unit.station_walk.as_mut() else {
                continue;
            };
            let Some(&target) = plan.tiles.get(&walk.to) else {
                continue;
            };
            if walk.moved_turn == Some(tick) {
                continue;
            }
            walk.moved_turn = Some(tick);
            let ground = travel.ground(unit.faction, Traveller::StationedUnit.class());
            let turn = walk_one_turn(
                &ground,
                walk.at,
                Goal::Reach(target),
                pace,
                &mut walk.progress,
            );
            if let Some(entered) = turn.hexes.last() {
                walk.at = entered.tile;
            }
            if crate::movement::at_target(&ground, walk.at, target) {
                unit.station = (Some(walk.to) != unit.band).then_some(walk.to);
                unit.station_walk = None;
            } else if matches!(turn.outcome, WalkOutcome::NoWayThrough { .. }) {
                if let Some(home) = unit.band.filter(|home| *home != walk.to) {
                    walk.to = home;
                    turned_back.push((unit.faction, unit.id));
                }
            }
        }
        turned_back
    }
}
