//! **Headquarters** - where the leader of every unit above Squad size is, and the people with them
//! (`.claude/rules/core_sim/battles.md` -> "Headquarters").
//!
//! The state is [`Headquarters`] on the container [`super::Unit`]. Its people are not stored: they
//! are the heads of the home band's levy row past its Squads' wants
//! ([`OrderOfBattle::headquarters_people`]), so they come and go with the levy.

use std::collections::{BTreeMap, BTreeSet};

use bevy::math::UVec2;
use bevy::prelude::*;
use serde::{Deserialize, Serialize};
use sim_runtime::TerrainTags;

use super::system::TribeFacts;
use super::{MarchTarget, OrderOfBattle, StationPlan, UnitId, UnitKind};
use crate::army::orders::{applied, kind, own_unit, UnitApplied};
use crate::battle::Battles;
use crate::belief::BeliefRegistry;
use crate::belief_config::BeliefConfigHandle;
use crate::command_seam::CommandRefusal;
use crate::components::{
    BandId, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand, Tile,
};
use crate::grid_utils::hex_distance_wrapped;
use crate::labor_commands::refused;
use crate::leader_help::{config_of_world, Standing};
use crate::leaders::{LeaderPost, LeaderRegistry};
use crate::movement::{at_target, known_sealed, NO_WAY_THROUGH};
use crate::movement_config::MovementConfigHandle;
use crate::orders::FactionId;
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
    TileRegistry,
};
use crate::scalar::{scalar_from_f32, Scalar};
use crate::travel::{walk_one_turn, Goal, TravelGrounds, TravelProgress, Traveller, WalkOutcome};

const VERB: &str = "unit_headquarters";

/// The `side=` of an overrun line: whether its reader lost the headquarters or took it.
const SIDE_OWNER: &str = "owner";
const SIDE_ATTACKER: &str = "attacker";

/// Where a headquarters is making for.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum HeadquartersGoal {
    /// A member band's camp; it follows the camp.
    Camp(BandId),
    /// A hex.
    Hex(UVec2),
    /// A soldier unit under it; it follows the unit's party or station.
    With(UnitId),
}

impl HeadquartersGoal {
    /// The wire word.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Camp(_) => "camp",
            Self::Hex(_) => "hex",
            Self::With(_) => "with",
        }
    }

    /// What the path search is asked: a picked hex is stood on, a camp or a unit is got to.
    pub fn travel_goal(self, tile: UVec2) -> Goal {
        match self {
            Self::Hex(_) => Goal::Hex(tile),
            Self::Camp(_) | Self::With(_) => Goal::Reach(tile),
        }
    }
}

/// **A container unit's headquarters.**
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Headquarters {
    /// Its home band (its first Squad's home): where its people come from.
    pub band: BandId,
    /// The hex it is on.
    pub tile: UVec2,
    pub goal: HeadquartersGoal,
    /// The people it asks the levy for, besides the leader.
    pub want: u32,
    /// The travel time and remembered closed hexes of its walk.
    pub progress: TravelProgress,
}

impl Headquarters {
    /// Set a goal. A new one keeps the travel time in hand and forgets what the old walk met.
    fn make_for(&mut self, goal: HeadquartersGoal) {
        if self.goal != goal {
            self.goal = goal;
            self.progress.met_closed.clear();
        }
    }
}

impl OrderOfBattle {
    /// Note that `unit`'s leader died in the post, or that somebody took it since.
    pub fn mark_lost_leader(&mut self, unit: UnitId, lost: bool) {
        if let Some(unit) = self.units.get_mut(&unit) {
            unit.lost_leader = lost;
        }
    }

    /// The headquarters people asked of `band`'s levy row.
    pub fn headquarters_want_at(&self, band: BandId) -> u32 {
        self.units
            .values()
            .filter_map(|unit| unit.headquarters.as_ref())
            .filter(|headquarters| headquarters.band == band)
            .map(|headquarters| headquarters.want)
            .sum()
    }

    /// The heads of `band`'s levy row that can staff a headquarters: all but the soldiers its away
    /// Squads left home.
    fn row_for_headquarters(&self, band: BandId, row: u32) -> u32 {
        row.saturating_sub(self.left_at_home(band))
    }

    /// **The soldiers of a band's levy row**: the row less the heads that are headquarters people,
    /// who are dealt before the Squads.
    pub fn soldier_row(&self, band: BandId, row: u32) -> u32 {
        row - self
            .row_for_headquarters(band, row)
            .min(self.headquarters_want_at(band))
    }

    /// **The people a headquarters holds**: its home band's row (`rows`), dealt to the headquarters
    /// homed there in unit-id order, each up to its want, before any Squad.
    pub fn headquarters_people(&self, unit: UnitId, rows: &BTreeMap<BandId, u32>) -> u32 {
        let Some(band) = self
            .get(unit)
            .and_then(|u| u.headquarters.as_ref())
            .map(|h| h.band)
        else {
            return 0;
        };
        let mut left = self.row_for_headquarters(band, rows.get(&band).copied().unwrap_or(0));
        for other in self.units.values() {
            let Some(headquarters) = other.headquarters.as_ref().filter(|h| h.band == band) else {
                continue;
            };
            let dealt = headquarters.want.min(left);
            left -= dealt;
            if other.id == unit {
                return dealt;
            }
        }
        0
    }

    /// **Give every unit above Squad size its headquarters** (opening in its home camp) and keep
    /// each one's home, want and goal true to the tree.
    pub(crate) fn sync_headquarters(
        &mut self,
        tribes: &BTreeMap<crate::tribe::TribeId, &TribeFacts>,
        plan: &StationPlan,
    ) {
        let containers: Vec<(UnitId, u8)> = self
            .units
            .values()
            .filter(|unit| unit.level > 0 && matches!(unit.kind, UnitKind::Guard | UnitKind::Unit))
            .map(|unit| (unit.id, unit.level))
            .collect();
        for (id, level) in containers {
            let Some(home) = self
                .soldier_units_under(id)
                .first()
                .and_then(|squad| self.get(*squad))
                .and_then(|squad| squad.band)
            else {
                continue;
            };
            let want = usize::from(level)
                .checked_sub(1)
                .and_then(|index| {
                    plan.headquarters_people
                        .get(index)
                        .or(plan.headquarters_people.last())
                })
                .copied()
                .unwrap_or(0);
            let members = self
                .guard_above(id)
                .and_then(|guard| self.get(guard))
                .and_then(|guard| guard.tribe)
                .and_then(|tribe| tribes.get(&tribe))
                .map(|tribe| &tribe.members);
            let next = match self.get(id).and_then(|unit| unit.headquarters.clone()) {
                Some(mut held) => {
                    let goal_stands = match held.goal {
                        HeadquartersGoal::Camp(band) => {
                            members.is_some_and(|members| members.contains(&band))
                        }
                        HeadquartersGoal::With(unit) => {
                            self.get(unit).is_some_and(|u| u.holds_soldiers())
                                && self.is_within(unit, id)
                        }
                        HeadquartersGoal::Hex(_) => true,
                    };
                    held.band = home;
                    held.want = want;
                    if !goal_stands {
                        held.make_for(HeadquartersGoal::Camp(home));
                    }
                    Some(held)
                }
                None => plan.tiles.get(&home).map(|tile| Headquarters {
                    band: home,
                    tile: *tile,
                    goal: HeadquartersGoal::Camp(home),
                    want,
                    progress: TravelProgress::default(),
                }),
            };
            if let Some(unit) = self.units.get_mut(&id) {
                unit.headquarters = next;
            }
        }
    }
}

/// Where a headquarters is making for, as a hex.
pub fn goal_tile(
    oob: &OrderOfBattle,
    standing: &Standing,
    headquarters: &Headquarters,
) -> Option<UVec2> {
    match headquarters.goal {
        HeadquartersGoal::Camp(band) => standing.camps.get(&band).map(|(_, at)| *at),
        HeadquartersGoal::Hex(hex) => Some(hex),
        HeadquartersGoal::With(unit) => standing.unit_tile(oob, unit),
    }
}

fn is_water(world: &World, at: UVec2) -> bool {
    world
        .get_resource::<TileRegistry>()
        .and_then(|registry| registry.index(at.x, at.y))
        .and_then(|entity| world.get::<Tile>(entity))
        .is_some_and(|tile| tile.terrain_tags.contains(TerrainTags::WATER))
}

/// **A headquarters that has got to a camp stands in it**, as a station does: beside a camp nobody
/// can stand on, it moves onto the camp's own tile. Returns whether that moved it.
fn join_camp(held: &mut Headquarters, camp: UVec2) -> bool {
    let joins = matches!(held.goal, HeadquartersGoal::Camp(_)) && held.tile != camp;
    if joins {
        held.tile = camp;
    }
    joins
}

/// **Walk every headquarters one turn toward its goal**, by the path search every other walk uses.
/// One with no way there makes for its home camp instead, and its people are told once.
pub fn walk_headquarters(world: &mut World) {
    let Some(pace) = world
        .get_resource::<MovementConfigHandle>()
        .map(|movement| Traveller::StationedUnit.pace(&movement.get()))
    else {
        return;
    };
    let standing = Standing::of_world(world);
    let Some(oob) = world.get_resource::<OrderOfBattle>() else {
        return;
    };
    let mut walked: Vec<(UnitId, Headquarters)> = Vec::new();
    let mut turned_back: Vec<(FactionId, UnitId)> = Vec::new();
    {
        let mut travel = TravelGrounds::in_world(world);
        for unit in oob.units.values() {
            let Some(mut held) = unit.headquarters.clone() else {
                continue;
            };
            let Some(target) = goal_tile(oob, &standing, &held) else {
                continue;
            };
            let ground = travel.ground(unit.faction, Traveller::StationedUnit.class());
            let goal = held.goal.travel_goal(target);
            // A picked hex is stood on; a camp or a unit counts from the shore beside it.
            let there = match goal {
                Goal::Hex(hex) => held.tile == hex,
                _ => at_target(&ground, held.tile, target),
            };
            if there {
                if join_camp(&mut held, target) || held.progress != TravelProgress::default() {
                    held.progress = TravelProgress::default();
                    walked.push((unit.id, held));
                }
                continue;
            }
            let turn = walk_one_turn(&ground, held.tile, goal, pace, &mut held.progress);
            if let Some(entered) = turn.hexes.last() {
                held.tile = entered.tile;
            }
            if at_target(&ground, held.tile, target) {
                join_camp(&mut held, target);
            }
            let home = HeadquartersGoal::Camp(held.band);
            if matches!(turn.outcome, WalkOutcome::NoWayThrough { .. }) && held.goal != home {
                held.make_for(home);
                turned_back.push((unit.faction, unit.id));
            }
            walked.push((unit.id, held));
        }
    }
    let mut oob = world.resource_mut::<OrderOfBattle>();
    for (unit, held) in walked {
        if let Some(unit) = oob.units.get_mut(&unit) {
            unit.headquarters = Some(held);
        }
    }
    let tick = world
        .get_resource::<SimulationTick>()
        .map_or(0, |tick| tick.0);
    if let Some(mut events) = world.get_resource_mut::<CommandEventLog>() {
        for (faction, unit) in turned_back {
            events.push(super::station::turned_back_entry(
                tick,
                faction,
                unit,
                "The headquarters",
            ));
        }
    }
}

/// **What `unit_headquarters` asks for.**
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HeadquartersOrder {
    At(UVec2),
    Band(BandId),
    With(UnitId),
}

/// Whether an unsettled battle is being fought on `hex`.
pub fn battle_on_hex(world: &World, standing: &Standing, hex: UVec2) -> bool {
    world.get_resource::<Battles>().is_some_and(|battles| {
        battles
            .by_id
            .values()
            .filter(|battle| battle.outcome.is_none())
            .any(|battle| match battle.site {
                crate::battle::BattleSite::Field { tile } => tile == hex,
                crate::battle::BattleSite::Camp(band) => {
                    standing.camps.get(&band).is_some_and(|(_, at)| *at == hex)
                }
            })
    })
}

/// **`unit_headquarters <faction> <unit> at=<x>,<y> | band=<band> | with=<unit>`.**
pub fn apply_unit_headquarters(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    order: HeadquartersOrder,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    let refuse = |message: &str| Err(refused(kind(), format!("{VERB}: {message}")));
    let Some(headquarters) = found.headquarters else {
        return refuse("that unit has no headquarters.");
    };
    let standing = Standing::of_world(world);
    if battle_on_hex(world, &standing, headquarters.tile) {
        return refuse("there is a battle where its headquarters stands.");
    }
    let (goal, summary) = match order {
        HeadquartersOrder::At(hex) => {
            let on_map = world
                .get_resource::<TileRegistry>()
                .is_some_and(|registry| registry.index(hex.x, hex.y).is_some());
            if !on_map {
                return refuse("that hex is off the map.");
            }
            if is_water(world, hex) {
                return refuse("a headquarters cannot stand on water.");
            }
            (
                HeadquartersGoal::Hex(hex),
                format!("moves its headquarters to {}, {}", hex.x, hex.y),
            )
        }
        HeadquartersOrder::Band(band) => {
            let oob = world.resource::<OrderOfBattle>();
            let tribe = oob
                .guard_above(found.id)
                .and_then(|guard| oob.get(guard))
                .and_then(|guard| guard.tribe);
            let member = tribe
                .and_then(|tribe| {
                    world
                        .get_resource::<crate::tribe::TribeRegistry>()?
                        .get(tribe)
                })
                .is_some_and(|tribe| tribe.members.contains(&band));
            if !member || standing.camps.get(&band).map(|(people, _)| *people) != Some(faction) {
                return refuse("that band is not one this unit's guard serves.");
            }
            (
                HeadquartersGoal::Camp(band),
                "moves its headquarters to a camp".to_string(),
            )
        }
        HeadquartersOrder::With(other) => {
            let oob = world.resource::<OrderOfBattle>();
            if !oob.get(other).is_some_and(|u| u.holds_soldiers())
                || !oob.is_within(other, found.id)
            {
                return refuse("that is not a soldier unit under it.");
            }
            (
                HeadquartersGoal::With(other),
                "moves its headquarters with one of its units".to_string(),
            )
        }
    };
    let known_goal = goal_tile(
        world.resource::<OrderOfBattle>(),
        &standing,
        &Headquarters {
            goal,
            ..headquarters.clone()
        },
    );
    if known_goal.is_some_and(|to| {
        known_sealed(
            world,
            faction,
            Traveller::StationedUnit,
            headquarters.tile,
            goal.travel_goal(to),
        )
    }) {
        return refuse(NO_WAY_THROUGH);
    }
    if let Some(held) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&found.id)
        .and_then(|u| u.headquarters.as_mut())
    {
        held.make_for(goal);
    }
    Ok(applied(world, found.id, &summary))
}

/// Every marching unit that can overrun: its id, its people and its party's hex.
fn fit_enemies(world: &mut World) -> Vec<(UnitId, FactionId, UVec2)> {
    let mut query = world.query::<(&crate::components::Expedition, &PopulationCohort)>();
    let found: Vec<(UnitId, FactionId, Entity)> = query
        .iter(world)
        .filter(|(_, cohort)| cohort.fight_pool() > 0)
        .filter_map(|(expedition, cohort)| match expedition.mission {
            crate::components::ExpeditionMission::Attack { unit, .. } => {
                Some((unit, cohort.faction, cohort.current_tile))
            }
            _ => None,
        })
        .collect();
    found
        .into_iter()
        .filter_map(|(unit, faction, tile)| {
            world.get::<Tile>(tile).map(|t| (unit, faction, t.position))
        })
        .collect()
}

/// The hexes each people's soldier units stand on (a unit with nobody protects nothing).
pub fn soldier_hexes(oob: &OrderOfBattle, standing: &Standing) -> BTreeSet<(FactionId, u32, u32)> {
    let actuals = standing.soldier_actuals(oob);
    oob.units
        .values()
        .filter(|unit| {
            unit.holds_soldiers() && actuals.get(&unit.id).is_some_and(|heads| *heads > 0)
        })
        .filter_map(|unit| {
            let at = standing.unit_tile(oob, unit.id)?;
            Some((unit.faction, at.x, at.y))
        })
        .collect()
}

/// **Whether a headquarters is guarded** where it is: in a camp of its people, or on the hex of one
/// of its people's soldier units.
pub fn is_guarded(
    standing: &Standing,
    guards: &BTreeSet<(FactionId, u32, u32)>,
    faction: FactionId,
    tile: UVec2,
) -> bool {
    standing.is_camp_of(faction, tile) || guards.contains(&(faction, tile.x, tile.y))
}

/// Protection that fell this turn: a camp taken, or a unit broken, under a headquarters.
#[derive(Debug, Clone, Copy)]
pub struct FallenGuard {
    pub faction: FactionId,
    pub tile: UVec2,
    /// The people that took it.
    pub enemy: FactionId,
    /// The camp itself was taken (else one of its units broke there).
    pub camp_taken: bool,
}

/// **Overrun every headquarters the turn's steps and battles left open**: those an enemy away unit
/// with a fit soldier has come within `war.contact_radius` of while unguarded, and those whose
/// guard fell (`fallen`).
pub fn overrun_headquarters(world: &mut World, fallen: &[FallenGuard]) {
    let Some(radius) = world
        .get_resource::<crate::combat_config::CombatConfigHandle>()
        .map(|handle| handle.get().war.contact_radius)
    else {
        return;
    };
    let Some((width, wrap)) = world
        .get_resource::<SimulationConfig>()
        .map(|sim| (sim.grid_size.x, sim.map_topology.wrap_horizontal))
    else {
        return;
    };
    let enemies = fit_enemies(world);
    let standing = Standing::of_world(world);
    let Some(oob) = world.get_resource::<OrderOfBattle>() else {
        return;
    };
    let guards = soldier_hexes(oob, &standing);
    let registry = world.get_resource::<LeaderRegistry>();
    let doomed: Vec<(UnitId, FactionId, FactionId, Option<UnitId>)> = oob
        .units
        .values()
        .filter_map(|unit| {
            let headquarters = unit.headquarters.as_ref()?;
            let led = registry.is_some_and(|registry| {
                registry
                    .iter()
                    .any(|l| l.post == Some(LeaderPost::Unit(unit.id)))
            });
            if !led && standing.headquarters_people(oob, unit.id) == 0 {
                return None;
            }
            let at = headquarters.tile;
            let by_fall = fallen.iter().find(|guard| {
                guard.faction == unit.faction
                    && guard.tile == at
                    && (guard.camp_taken || !standing.is_camp_of(unit.faction, at))
            });
            if let Some(guard) = by_fall {
                return Some((unit.id, unit.faction, guard.enemy, None));
            }
            if is_guarded(&standing, &guards, unit.faction, at) {
                return None;
            }
            // The nearest is credited, then the lowest unit id.
            enemies
                .iter()
                .filter(|(_, faction, _)| *faction != unit.faction)
                .map(|(enemy, faction, tile)| {
                    let distance = hex_distance_wrapped(*tile, at, width, wrap);
                    (distance, *enemy, *faction)
                })
                .filter(|(distance, ..)| *distance <= radius)
                .min_by_key(|(distance, enemy, _)| (*distance, *enemy))
                .map(|(_, by, faction)| (unit.id, unit.faction, faction, Some(by)))
        })
        .collect();
    for (unit, owner, enemy, by) in doomed {
        // An unguarded headquarters falls without a battle, so its people are attacked here.
        let war_leader = by.and_then(|by| {
            let oob = world.resource::<OrderOfBattle>().clone();
            crate::hostility::leader_of_unit(world, &oob, by)
        });
        crate::hostility::open_hostility(
            world,
            enemy,
            owner,
            war_leader,
            crate::hostility::HostilityCause::Field,
        );
        overrun(world, unit, enemy);
    }
}

fn band_entity(world: &mut World, band: BandId) -> Option<Entity> {
    world
        .query_filtered::<(Entity, &BandId), With<ResidentBand>>()
        .iter(world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
}

/// **A headquarters is overrun**: its leader dies, its people die where they stand, and it re-forms
/// in its home camp with no leader for the levy to fill. Whoever was sent at it marches on.
fn overrun(world: &mut World, unit: UnitId, enemy: FactionId) {
    let standing = Standing::of_world(world);
    let config = config_of_world(world);
    let tick = world.resource::<SimulationTick>().0;
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    let (faction, headquarters, people) = {
        let oob = world.resource::<OrderOfBattle>();
        let Some(found) = oob.get(unit) else { return };
        let Some(headquarters) = found.headquarters.clone() else {
            return;
        };
        (
            found.faction,
            headquarters,
            standing.headquarters_people(oob, unit),
        )
    };
    let name = crate::army::orders::describe(world, unit);

    // The leader.
    let mut fate = String::new();
    if let Some(mut registry) = world.get_resource_mut::<LeaderRegistry>() {
        let held = registry
            .iter()
            .find(|leader| leader.post == Some(LeaderPost::Unit(unit)))
            .map(|leader| (leader.id, leader.name.clone()));
        if let Some((id, leader)) = held {
            if crate::leaders::death_draw(map_seed ^ tick, id) < config.headquarters_leader_death {
                registry.die(id);
                world
                    .resource_mut::<OrderOfBattle>()
                    .mark_lost_leader(unit, true);
                fate = format!(" leader={} name={leader}", id.0);
            } else {
                registry.release(id);
            }
        }
    }

    // Its people.
    let home = band_entity(world, headquarters.band);
    if let Some(home) = home.filter(|_| people > 0) {
        let mut died = Scalar::zero();
        if let Some(mut cohort) = world.get_mut::<PopulationCohort>(home) {
            died = cohort.apply_combat_casualties(scalar_from_f32(people as f32));
        }
        let available = world
            .get::<PopulationCohort>(home)
            .map_or(0, PopulationCohort::work_pool);
        if let Some(mut allocation) = world.get_mut::<LaborAllocation>(home) {
            let row = allocation.workers_on(&LaborTarget::Warrior);
            allocation.set_assignment(
                LaborTarget::Warrior,
                row.saturating_sub(people),
                available,
                None,
            );
        }
        let belief = world
            .get_resource::<BeliefConfigHandle>()
            .map(|handle| handle.get());
        if let (Some(belief), Some(mut ledger)) =
            (belief, world.get_resource_mut::<BeliefRegistry>())
        {
            ledger.credit_deaths(headquarters.tile, died.to_f32(), &belief);
        }
    }

    // It re-forms at home.
    let camp = standing.camps.get(&headquarters.band).map(|(_, at)| *at);
    if let Some(held) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&unit)
        .and_then(|u| u.headquarters.as_mut())
    {
        held.tile = camp.unwrap_or(held.tile);
        held.goal = HeadquartersGoal::Camp(held.band);
        held.progress = TravelProgress::default();
    }

    // Whoever was sent at it marches on.
    let hunters: Vec<UnitId> = world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .filter(|u| {
            u.march.as_ref().is_some_and(
                |march| matches!(march.target, MarchTarget::Headquarters { unit: at, .. } if at == unit),
            )
        })
        .map(|u| u.id)
        .collect();
    for hunter in hunters {
        crate::war::leave_target(world, hunter);
    }

    let detail = format!(
        "unit={} unit_name={name} people={people} hex={},{}{fate}",
        unit.0, headquarters.tile.x, headquarters.tile.y
    );
    if let Some(mut events) = world.get_resource_mut::<CommandEventLog>() {
        for (people_of, side, label) in [
            (
                faction,
                SIDE_OWNER,
                format!("The headquarters of {name} is overrun"),
            ),
            (
                enemy,
                SIDE_ATTACKER,
                format!("The enemy headquarters of {name} is overrun"),
            ),
        ] {
            events.push(CommandEventEntry::new(
                tick,
                CommandEventKind::HeadquartersOverrun,
                people_of,
                label,
                Some(format!("side={side} {detail}")),
            ));
        }
    }
}
