//! **War between peoples - the march's per-turn rule** (`docs/plan_battles.md`;
//! `.claude/rules/core_sim/battles.md` -> "War between peoples").
//!
//! [`advance_war`] walks every party carrying an away unit ([`ExpeditionMission::Attack`]): it eats,
//! steps toward the target band's CURRENT tile, halts within `war.assault_radius`, turns home when
//! the target is gone or has become the marching people, loses warriors to desertion when it has no
//! food, and, once a returning party has folded back into its band, gives the unit's survivors back
//! to the Warrior row and clears the unit's `march`. The commands that start and end a march are in
//! `army::march`.

use std::collections::BTreeMap;

use bevy::prelude::*;

use crate::army::march::send_home;
use crate::army::system::sync_order_of_battle_world;
use crate::army::victory::{resolve_victory, VictoryOrder};
use crate::army::{MarchPhase, MarchTarget, OrderOfBattle, UnitId};
use crate::combat_config::CombatConfigHandle;
use crate::components::{
    available_workers, BandId, Expedition, ExpeditionMission, ExpeditionPhase, LaborAllocation,
    LaborTarget, PopulationCohort, ResidentBand, Tile,
};
use crate::demographics_config::DemographicsConfigHandle;
use crate::expedition_config::ExpeditionConfigHandle;
use crate::grid_utils::hex_distance_wrapped;
use crate::movement::{hexes_this_turn, MovementGrid, Mover};
use crate::orders::FactionId;
use crate::resources::{SimulationConfig, TileRegistry};
use crate::scalar::Scalar;
use crate::spoilage;
use crate::systems::step_toward;

/// A marching party holds no preservation and its meals teach no storage (the scout's rule).
const PARTY_MEAL_TEACHES_NO_STORAGE: u32 = u32::MAX;

/// **The walks `advance_band_movement` made this turn**, by party: where each started, where it was
/// heading and how many hexes it could cover. Rewritten every turn before the war system reads it;
/// [`stop_at_contact`] replays a returning party's walk from it.
#[derive(Resource, Debug, Clone, Default)]
pub struct PartyMoves(pub BTreeMap<Entity, (UVec2, UVec2, u32)>);

/// One away unit's party, read once per turn.
struct Party {
    entity: Entity,
    unit: UnitId,
    target: MarchTarget,
    faction: FactionId,
    home: Entity,
    phase: ExpeditionPhase,
}

/// **Advance every march one turn.** An exclusive system: it reads and writes the order of battle,
/// the parties and their home bands together.
pub fn advance_war(world: &mut World) {
    sync_order_of_battle_world(world);
    let battle = world.resource::<CombatConfigHandle>().get();
    let upkeep = world
        .resource::<ExpeditionConfigHandle>()
        .get()
        .provision_upkeep_per_worker;
    let keeping = world
        .get_resource::<DemographicsConfigHandle>()
        .map_or_else(
            crate::demographics_config::DemographicsConfig::builtin,
            DemographicsConfigHandle::get,
        );
    let sim = world.resource::<SimulationConfig>();
    let grid = MovementGrid {
        width: sim.grid_size.x,
        wrap: sim.map_topology.wrap_horizontal,
    };

    let parties: Vec<Party> = {
        let mut query = world.query::<(Entity, &Expedition, &PopulationCohort)>();
        let mut found: Vec<Party> = query
            .iter(world)
            .filter_map(|(entity, expedition, cohort)| match &expedition.mission {
                ExpeditionMission::Attack { target, unit, .. } => Some(Party {
                    entity,
                    unit: *unit,
                    target: *target,
                    faction: cohort.faction,
                    home: expedition.home_band,
                    phase: expedition.phase,
                }),
                _ => None,
            })
            .collect();
        found.sort_by_key(|party| party.unit);
        found
    };

    let mut live: BTreeMap<UnitId, ()> = BTreeMap::new();
    let mut steps: Vec<Step> = Vec::new();
    for party in &parties {
        live.insert(party.unit, ());
        steps.extend(step_party(
            world,
            party,
            &battle.war,
            battle.battle.movement_tuning(),
            grid,
            upkeep,
            &keeping.keeping,
        ));
    }
    // A returning party was walked by `advance_band_movement` before this system ran.
    if let Some(moves) = world.get_resource::<PartyMoves>() {
        for party in &parties {
            if let Some((start, target, hexes)) = moves.0.get(&party.entity) {
                if !steps.iter().any(|s| s.unit == party.unit) {
                    steps.push(Step {
                        unit: party.unit,
                        start: *start,
                        target: *target,
                        hexes: *hexes,
                    });
                }
            }
        }
    }
    stop_at_contact(world, &parties, &steps, &battle.war, grid);
    settle_folded_units(world, &live);
}

/// **Where a march's target stands now**, if it is still an enemy: the camp's tile for a band, the
/// party's tile for a chased army (gone once its unit is no longer away, or has changed people).
fn target_position(world: &mut World, party: &Party) -> Option<UVec2> {
    match party.target {
        MarchTarget::Band(band) => target_band(world, band)
            .filter(|(faction, _)| *faction != party.faction)
            .map(|(_, pos)| pos),
        MarchTarget::Army { faction, unit } => {
            let enemy = world.resource::<OrderOfBattle>().units.get(&unit)?.clone();
            if enemy.faction != faction || faction == party.faction || !enemy.is_away() {
                return None;
            }
            let entity = crate::army::march::find_party(world, unit)?;
            let tile = world.get::<PopulationCohort>(entity)?.current_tile;
            world.get::<Tile>(tile).map(|t| t.position)
        }
    }
}

/// The target band's faction and current tile, among resident bands.
fn target_band(world: &mut World, target: BandId) -> Option<(FactionId, UVec2)> {
    let mut query = world.query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>();
    let (faction, tile) = query
        .iter(world)
        .find(|(id, _)| **id == target)
        .map(|(_, cohort)| (cohort.faction, cohort.current_tile))?;
    world.get::<Tile>(tile).map(|t| (faction, t.position))
}

/// One march step a party took this turn: where it started, where it was heading and how many
/// hexes it could walk. Position after `k` hexes is `step_toward(start, target, k)`.
struct Step {
    unit: UnitId,
    start: UVec2,
    target: UVec2,
    hexes: u32,
}

/// **Armies do not pass through each other** (`docs/plan_battles.md` -> "Armies that meet on the
/// way"). The turn's marches are replayed in lockstep, one hex at a time, both sides moving at
/// once: at the first hex at which two units of different peoples are within `war.contact_radius`
/// (or swap places) both stop there, and the battle opens from where they stand
/// (`battle::field`). A unit stopped short of its target is `Marching` again, not `Arrived`.
/// A returning party's walk is replayed from [`PartyMoves`]; a halted party stands where it is.
fn stop_at_contact(
    world: &mut World,
    parties: &[Party],
    steps: &[Step],
    war: &crate::combat_config::WarConfig,
    grid: MovementGrid,
) {
    struct Walker {
        unit: UnitId,
        faction: FactionId,
        entity: Entity,
        end: UVec2,
        step: Option<usize>,
        returning: bool,
    }
    let mut walkers: Vec<Walker> = Vec::new();
    for party in parties {
        let march = world
            .resource::<OrderOfBattle>()
            .units
            .get(&party.unit)
            .and_then(|u| u.march.as_ref())
            .map(|m| m.phase);
        let eligible = matches!(march, Some(MarchPhase::Marching | MarchPhase::Returning));
        let Some(cohort) = world.get::<PopulationCohort>(party.entity) else {
            continue;
        };
        if !eligible || available_workers(cohort.working) == 0 {
            continue;
        }
        let Some(end) = world.get::<Tile>(cohort.current_tile).map(|t| t.position) else {
            continue;
        };
        walkers.push(Walker {
            unit: party.unit,
            faction: party.faction,
            entity: party.entity,
            end,
            step: steps.iter().position(|s| s.unit == party.unit),
            returning: march == Some(MarchPhase::Returning),
        });
    }
    let longest = steps.iter().map(|s| s.hexes).max().unwrap_or(0);
    let mut stopped: BTreeMap<UnitId, UVec2> = BTreeMap::new();
    let at = |w: &Walker, k: u32, stopped: &BTreeMap<UnitId, UVec2>| -> UVec2 {
        if let Some(pos) = stopped.get(&w.unit) {
            return *pos;
        }
        match w.step {
            Some(i) => step_toward(
                steps[i].start,
                steps[i].target,
                k.min(steps[i].hexes),
                grid.width,
                grid.wrap,
            ),
            None => w.end,
        }
    };
    for k in 1..=longest {
        let mut meeting: Vec<(UnitId, UVec2)> = Vec::new();
        for (i, a) in walkers.iter().enumerate() {
            for b in &walkers[i + 1..] {
                if a.faction == b.faction || (a.step.is_none() && b.step.is_none()) {
                    continue;
                }
                let (pa, pb) = (at(a, k, &stopped), at(b, k, &stopped));
                let (qa, qb) = (at(a, k - 1, &stopped), at(b, k - 1, &stopped));
                let near =
                    hex_distance_wrapped(pa, pb, grid.width, grid.wrap) <= war.contact_radius;
                let swapped = pa == qb && pb == qa && pa != pb;
                if near {
                    meeting.push((a.unit, pa));
                    meeting.push((b.unit, pb));
                } else if swapped {
                    meeting.push((a.unit, qa));
                    meeting.push((b.unit, qb));
                }
            }
        }
        for (unit, pos) in meeting {
            stopped.entry(unit).or_insert(pos);
        }
    }
    for walker in &walkers {
        let (Some(pos), Some(i)) = (stopped.get(&walker.unit), walker.step) else {
            continue;
        };
        if *pos == walker.end {
            continue;
        }
        let Some(tile) = world.resource::<TileRegistry>().index(pos.x, pos.y) else {
            continue;
        };
        if let Some(mut cohort) = world.get_mut::<PopulationCohort>(walker.entity) {
            cohort.current_tile = tile;
            cohort.home = tile;
        }
        // Halted short of the target, it has not arrived at it.
        let target = steps[i].target;
        if !walker.returning
            && hex_distance_wrapped(*pos, target, grid.width, grid.wrap) > war.assault_radius
        {
            if let Some(party) = parties.iter().find(|p| p.unit == walker.unit) {
                set_phase(
                    world,
                    party,
                    ExpeditionPhase::Outbound,
                    MarchPhase::Marching,
                );
            }
        }
    }
}

fn step_party(
    world: &mut World,
    party: &Party,
    war: &crate::combat_config::WarConfig,
    tuning: crate::movement::MovementTuning,
    grid: MovementGrid,
    upkeep_per_worker: f32,
    keeping: &crate::demographics_config::KeepingConfig,
) -> Option<Step> {
    // Eat, in every phase; remember whether there was anything to eat.
    let (workers, fed) = {
        let mut cohort = world.get_mut::<PopulationCohort>(party.entity)?;
        let workers = available_workers(cohort.working);
        let need = Scalar::from_f32(workers as f32 * upkeep_per_worker);
        let held = cohort.stores.get(crate::components::FOOD);
        let fed = held > Scalar::zero() || need <= Scalar::zero();
        if need > Scalar::zero() {
            spoilage::eat_least_time_left(
                &mut cohort.stores,
                need,
                keeping,
                &spoilage::HeldPreservation::none(),
                PARTY_MEAL_TEACHES_NO_STORAGE,
            );
        }
        (workers, fed)
    };
    // The unit's head count follows the party.
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&party.unit)
    {
        // Captives raise the party's head count and are not warriors.
        unit.warriors = unit.warriors.min(workers);
    }
    // A unit another winner's order (or its own) sent home since the party list was read.
    let march_phase = world
        .resource::<OrderOfBattle>()
        .units
        .get(&party.unit)
        .and_then(|u| u.march.as_ref())
        .map(|m| m.phase);
    if march_phase == Some(MarchPhase::Returning) && party.phase != ExpeditionPhase::Returning {
        return None;
    }
    // **The default victory order**: waiting past the limit, a winning unit Raids.
    if let Some(MarchPhase::AwaitingVictory { since_turn }) = march_phase {
        let tick = world.resource::<crate::resources::SimulationTick>().0;
        if tick >= since_turn + u64::from(war.victory_order_wait_turns) {
            resolve_victory(world, party.unit, VictoryOrder::Raid, tick);
            return None;
        }
    }
    if matches!(march_phase, Some(MarchPhase::Meeting { .. })) {
        // Fighting in the open: the party stays where it stands, and goes hungry like any other.
        if !fed && workers > 0 {
            let deserters =
                ((workers as f32 * war.starving_desertion_share).ceil() as u32).min(workers);
            desert(world, party, deserters);
        }
        return None;
    }
    if party.phase == ExpeditionPhase::Returning {
        // A party turned home by `recall_expedition` is as returning as one the unit recalled.
        set_phase(
            world,
            party,
            ExpeditionPhase::Returning,
            MarchPhase::Returning,
        );
        return None;
    }

    // Where is the target now, and is it still an enemy?
    let Some(target_pos) = target_position(world, party) else {
        send_home(world, party.unit);
        return None;
    };

    let cur_tile = world
        .get::<PopulationCohort>(party.entity)
        .map(|c| c.current_tile);
    let cur = cur_tile
        .and_then(|t| world.get::<Tile>(t))
        .map(|t| t.position)?;
    let distance = hex_distance_wrapped(cur, target_pos, grid.width, grid.wrap);
    let mut step = None;
    let holding = world
        .resource::<OrderOfBattle>()
        .units
        .get(&party.unit)
        .and_then(|unit| unit.march.as_ref())
        .is_some_and(|march| march.phase.is_holding());
    if holding {
        // Fighting at the camp, or waiting on the victory order: the party stays where it stands.
    } else if distance <= war.assault_radius {
        set_phase(
            world,
            party,
            ExpeditionPhase::AwaitingOrders,
            MarchPhase::Arrived,
        );
    } else {
        let hexes = hexes_this_turn(Mover::People, cur, target_pos, tuning, grid);
        step = Some(Step {
            unit: party.unit,
            start: cur,
            target: target_pos,
            hexes,
        });
        let next = step_toward(cur, target_pos, hexes, grid.width, grid.wrap);
        let tile = world.resource::<TileRegistry>().index(next.x, next.y);
        if let Some(tile) = tile {
            if let Some(mut cohort) = world.get_mut::<PopulationCohort>(party.entity) {
                cohort.current_tile = tile;
                cohort.home = tile;
            }
        }
        let arrived =
            hex_distance_wrapped(next, target_pos, grid.width, grid.wrap) <= war.assault_radius;
        if arrived {
            set_phase(
                world,
                party,
                ExpeditionPhase::AwaitingOrders,
                MarchPhase::Arrived,
            );
        } else {
            set_phase(
                world,
                party,
                ExpeditionPhase::Outbound,
                MarchPhase::Marching,
            );
        }
    }

    // A party with nothing to eat loses a share of its warriors a turn; the deserters go home.
    if !fed && workers > 0 {
        let deserters =
            ((workers as f32 * war.starving_desertion_share).ceil() as u32).min(workers);
        desert(world, party, deserters);
    }
    step
}

fn set_phase(world: &mut World, party: &Party, phase: ExpeditionPhase, march: MarchPhase) {
    if let Some(mut expedition) = world.get_mut::<Expedition>(party.entity) {
        expedition.phase = phase;
    }
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&party.unit)
    {
        if let Some(state) = unit.march.as_mut() {
            state.phase = march;
        }
    }
}

/// Move `count` warriors from the party back to the home band's cohort and Warrior row.
fn desert(world: &mut World, party: &Party, count: u32) {
    if count == 0 {
        return;
    }
    let amount = Scalar::from_u32(count);
    if let Some(mut cohort) = world.get_mut::<PopulationCohort>(party.entity) {
        cohort.working = (cohort.working - amount).max(Scalar::zero());
        cohort.sync_size();
    }
    let remaining = world
        .get::<PopulationCohort>(party.entity)
        .map(|c| available_workers(c.working))
        .unwrap_or(0);
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&party.unit)
    {
        unit.warriors = unit.warriors.min(remaining);
    }
    return_to_band(world, party.home, count);
}

/// Hand warriors back to a band: its cohort's working pool and its Warrior row.
fn return_to_band(world: &mut World, band: Entity, count: u32) {
    let Some(mut cohort) = world.get_mut::<PopulationCohort>(band) else {
        return;
    };
    cohort.working += Scalar::from_u32(count);
    cohort.sync_size();
    let available = available_workers(cohort.working);
    if let Some(mut allocation) = world.get_mut::<LaborAllocation>(band) {
        let row = allocation.workers_on(&LaborTarget::Warrior);
        allocation.set_assignment(LaborTarget::Warrior, row + count, available, None);
    }
}

/// A unit marked away whose party no longer exists has been folded home: its people are already in
/// the band's cohort, so the Warrior row takes them back, the mark clears and an empty unit goes.
fn settle_folded_units(world: &mut World, live: &BTreeMap<UnitId, ()>) {
    let folded: Vec<(UnitId, Option<BandId>, u32)> = world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .filter(|unit| unit.is_away() && !live.contains_key(&unit.id))
        .map(|unit| (unit.id, unit.band, unit.warriors))
        .collect();
    for (id, band, warriors) in folded {
        if let Some(band) = band {
            let entity = {
                let mut query = world.query_filtered::<(Entity, &BandId), With<ResidentBand>>();
                query.iter(world).find(|(_, b)| **b == band).map(|(e, _)| e)
            };
            if let Some(entity) = entity {
                // The fold-back put the people back in the cohort's working pool; only the row waits.
                let available = world
                    .get::<PopulationCohort>(entity)
                    .map(|c| available_workers(c.working))
                    .unwrap_or(0);
                if let Some(mut allocation) = world.get_mut::<LaborAllocation>(entity) {
                    let row = allocation.workers_on(&LaborTarget::Warrior);
                    allocation.set_assignment(
                        LaborTarget::Warrior,
                        row + warriors,
                        available,
                        None,
                    );
                }
            }
        }
        let mut oob = world.resource_mut::<OrderOfBattle>();
        let mut sally = false;
        if let Some(unit) = oob.units.get_mut(&id) {
            unit.march = None;
            sally = unit.sally;
        }
        // A sally's warriors are back on the Warrior row, which is the home guard's: the unit goes.
        if warriors == 0 || sally {
            oob.remove_drafted(id);
        }
    }
}
