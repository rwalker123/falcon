//! **War between peoples - the march's per-turn rule** (`docs/plan_battles.md`;
//! `.claude/rules/core_sim/battles.md` -> "War between peoples").
//!
//! [`advance_war`] walks every party carrying an away unit ([`ExpeditionMission::Attack`]): it eats,
//! steps toward the target band's CURRENT tile, halts within `war.assault_radius`, turns home when
//! the target is gone or has become the marching people, loses warriors to desertion when it has no
//! food, and, once a returning party has folded back into its band, gives the unit's survivors back
//! to the Warrior row and clears the unit's `march`. The commands that start and end a march are in
//! `army::march`.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use crate::army::march::send_home;
use crate::army::system::sync_order_of_battle_world;
use crate::army::victory::{resolve_victory, VictoryOrder};
use crate::army::{MarchPhase, MarchTarget, OrderOfBattle, UnitId};
use crate::combat_config::CombatConfigHandle;
use crate::components::{
    BandId, Expedition, ExpeditionMission, ExpeditionPhase, PopulationCohort, ResidentBand, Tile,
};
use crate::demographics_config::DemographicsConfigHandle;
use crate::expedition_config::ExpeditionConfigHandle;
use crate::grid_utils::hex_distance_wrapped;
use crate::leader_help::Standing;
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

/// **The units that walked this turn**, rewritten by every [`advance_war`]. A unit that spent its turn
/// walking does not also attack a recon party (`battle::recon`). Derived within the turn, never saved.
#[derive(Resource, Debug, Clone, Default)]
pub struct MarchedThisTurn(pub std::collections::BTreeSet<UnitId>);

/// **How near a march halts to its target**: a march on a camp halts `war.standoff_radius` hexes
/// from it (the larger of that and `assault_radius`) when `war.standoff_turns > 0`; a chase of a recon
/// party halts within `contact_radius`, where it can attack without walking; a chase of an army, or a
/// march with no standoff, halts at `assault_radius`. The `bool` is whether the halt is at the gates.
fn halt_at(war: &crate::combat_config::WarConfig, target: &MarchTarget) -> (u32, bool) {
    if matches!(target, MarchTarget::Source { .. }) {
        // Soldiers sent at a source stand ON it: no gates, no standoff.
        (0, false)
    } else if target.band().is_some() && war.standoff_turns > 0 {
        (war.standoff_radius.max(war.assault_radius), true)
    } else if matches!(
        target,
        MarchTarget::Recon { .. } | MarchTarget::Headquarters { .. }
    ) {
        (war.contact_radius.max(war.assault_radius), false)
    } else {
        (war.assault_radius, false)
    }
}

/// **Turns a raised unit stands assembling in its own camp** before it takes its first step (#969).
/// Raised between turns N-1 and N, it is still on its camp's tile at the end of turn N and one
/// stride out at the end of turn N+1; the camp's people get that turn to see it. Counted in the
/// resource's own ticks, which lag a resolving turn by one.
pub const ASSEMBLING_TURNS: u64 = 1;

/// **The pace people on foot walk**, read once from the labor config (`band_move_tiles_per_turn`).
fn movement_tuning(world: &World) -> crate::movement::MovementTuning {
    crate::movement::MovementTuning::from_labor(
        &world
            .resource::<crate::labor_config::LaborConfigHandle>()
            .get(),
    )
}

/// One away unit's party, read once per turn.
#[derive(Clone)]
struct Party {
    entity: Entity,
    unit: UnitId,
    target: MarchTarget,
    faction: FactionId,
    home: Entity,
    phase: ExpeditionPhase,
}

/// How many times the ring a watch tile may be pushed out before the search gives up (the map edge).
const RING_SEARCH_FACTOR: u32 = 4;
/// The nearest a recon party keeps to the army it shadows, whatever its sight: never adjacent.
const MIN_RECON_DISTANCE: u32 = 2;

/// **Where a follower stands to watch**: at its own sight range (`war.unit_sight_tiles`, never
/// nearer than [`MIN_RECON_DISTANCE`]) from the army, on its own side of it, so it sees the army
/// and, by the concealment rule, is not seen back. A follower already at or past that range holds
/// the line on the way in and is aimed at the ring tile on the line from the army through itself.
pub fn watch_tile(army: UVec2, follower: UVec2, sight: u32, width: u32, wrap: bool) -> UVec2 {
    let ring = sight.max(MIN_RECON_DISTANCE);
    let dx = crate::grid_utils::shortest_delta_x(army.x, follower.x, width, wrap);
    let dy = follower.y as i32 - army.y as i32;
    let reach = dx.abs().max(dy.abs());
    // On the army itself there is no side: the east ring tile.
    let (dx, dy, reach) = if reach == 0 {
        (1, 0, 1)
    } else {
        (dx, dy, reach)
    };
    // The follower's own line from the army, pushed out until the tile is `ring` hexes away.
    for scale in ring..=ring * RING_SEARCH_FACTOR {
        let x = crate::grid_utils::wrap_x(
            army.x as i32 + (dx as f32 * scale as f32 / reach as f32).round() as i32,
            width,
            wrap,
        );
        let y = (army.y as f32 + dy as f32 * scale as f32 / reach as f32)
            .round()
            .max(0.0) as u32;
        let tile = UVec2::new(x, y);
        if hex_distance_wrapped(tile, army, width, wrap) >= ring {
            return tile;
        }
    }
    follower
}

/// **Scouts shadowing an army** (`ScoutPack::follow`, a *recon* party). Before movement, each
/// follower is aimed at a watching tile (`watch_tile`) around where its people last saw the army
/// (never at its true tile, so an army that slips out of sight is not tracked by magic). The recon
/// party turns home when the army is destroyed or has gone home, its people have no record of it, it
/// has been out of sight for `war.scout_follow_lose_turns` turns, or its provisions no longer cover
/// the walk home.
pub fn follow_armies(world: &mut World) {
    use crate::army::sighting::SightedArmies;
    let (lose_after, sight) = {
        let combat = world.resource::<CombatConfigHandle>().get();
        (
            combat.war.scout_follow_lose_turns,
            combat.war.unit_sight_tiles,
        )
    };
    let (upkeep, tuning) = (
        world
            .resource::<ExpeditionConfigHandle>()
            .get()
            .provision_upkeep_per_worker,
        movement_tuning(world),
    );
    let (width, wrap) = {
        let config = world.resource::<SimulationConfig>();
        (config.grid_size.x, config.map_topology.wrap_horizontal)
    };
    let grid = MovementGrid { width, wrap };
    // Armies still out on a march (not walking home), by unit.
    let out: std::collections::BTreeSet<UnitId> = world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .filter(|unit| {
            unit.march
                .as_ref()
                .is_some_and(|march| march.phase != MarchPhase::Returning)
        })
        .map(|unit| unit.id)
        .collect();
    struct Follower {
        entity: Entity,
        people: FactionId,
        follow: crate::components::ScoutFollow,
        at: UVec2,
        home: UVec2,
        food: f32,
        workers: f32,
    }
    let followers: Vec<Follower> = {
        let mut query = world.query::<(Entity, &Expedition, &PopulationCohort)>();
        let found: Vec<(
            Entity,
            FactionId,
            crate::components::ScoutFollow,
            Entity,
            UVec2,
            f32,
            f32,
        )> = query
            .iter(world)
            .filter_map(|(entity, expedition, cohort)| {
                let at = world.get::<Tile>(cohort.current_tile)?.position;
                Some((
                    entity,
                    cohort.faction,
                    expedition.scout_pack.follow?,
                    expedition.home_band,
                    at,
                    cohort.stores.get(crate::FOOD).to_f32(),
                    cohort.work_pool() as f32,
                ))
            })
            .collect();
        found
            .into_iter()
            .map(
                |(entity, people, follow, home, at, food, workers)| Follower {
                    entity,
                    people,
                    follow,
                    at,
                    home: world
                        .get::<PopulationCohort>(home)
                        .and_then(|c| world.get::<Tile>(c.current_tile))
                        .map_or(at, |t| t.position),
                    food,
                    workers,
                },
            )
            .collect()
    };
    for Follower {
        entity,
        people,
        mut follow,
        at,
        home,
        food,
        workers,
    } in followers
    {
        let seen = world.resource::<SightedArmies>();
        let in_sight = seen.get(people, follow.unit).is_some();
        let known_at = seen.entry(people, follow.unit).map(|army| army.tile);
        if in_sight {
            follow.lost_turns = 0;
        } else {
            follow.lost_turns += 1;
        }
        // Provisions must cover the walk home (at the party's own stride) with one turn to spare.
        let stride = hexes_this_turn(&[Mover::People], at, home, tuning, grid).max(1);
        let turns_home = hex_distance_wrapped(at, home, width, wrap).div_ceil(stride);
        let fed = food >= workers * upkeep * (turns_home + 1) as f32;
        let keep = out.contains(&follow.unit) && follow.lost_turns < lose_after && fed;
        let Some(tile) = known_at.filter(|_| keep) else {
            send_recon_home(world, entity);
            continue;
        };
        let watch = watch_tile(tile, at, sight, width, wrap);
        if let Some(mut expedition) = world.get_mut::<Expedition>(entity) {
            expedition.scout_pack.follow = Some(follow);
            expedition.phase = ExpeditionPhase::Outbound;
        }
        if watch == at {
            world
                .entity_mut(entity)
                .remove::<crate::components::BandTravel>();
        } else {
            world
                .entity_mut(entity)
                .insert(crate::components::BandTravel::to(watch));
        }
    }
}

/// **A unit sent home walks on the very next movement step.** Every way a march turns for home
/// (a broken group, a settled battle, a recall, a gone target) leaves the party `Returning` with no
/// travel toward its home band, and `advance_expeditions` aims it only AFTER `advance_band_movement`
/// has run, so the first returning turn would stand still. This runs before the movement and aims
/// every returning `Attack` party at its home band's tile, so no turn-home site has to remember to.
pub fn aim_returning_parties(world: &mut World) {
    let aims: Vec<(Entity, UVec2)> = {
        let mut query = world.query::<(Entity, &Expedition, &PopulationCohort)>();
        query
            .iter(world)
            .filter(|(_, expedition, _)| {
                matches!(expedition.mission, ExpeditionMission::Attack { .. })
                    && expedition.phase == ExpeditionPhase::Returning
            })
            .filter_map(|(entity, expedition, cohort)| {
                let at = world.get::<Tile>(cohort.current_tile)?.position;
                let home = world
                    .get::<PopulationCohort>(expedition.home_band)
                    .and_then(|c| world.get::<Tile>(c.current_tile))?
                    .position;
                let aimed = world
                    .get::<crate::components::BandTravel>(entity)
                    .is_some_and(|travel| travel.target == home);
                (at != home && !aimed).then_some((entity, home))
            })
            .collect()
    };
    for (entity, home) in aims {
        world
            .entity_mut(entity)
            .insert(crate::components::BandTravel::to(home));
    }
}

/// End a recon party's follow and turn it for home (lost contact, army gone, low provisions, routed).
pub fn send_recon_home(world: &mut World, entity: Entity) {
    if let Some(mut expedition) = world.get_mut::<Expedition>(entity) {
        expedition.scout_pack.follow = None;
        expedition.phase = ExpeditionPhase::Returning;
    }
    world
        .entity_mut(entity)
        .remove::<crate::components::BandTravel>();
}

/// **A muster group sets off once every member stands on its hex** (`army::muster`): all of them drop
/// the muster the same turn and step toward the target in this turn's marches. A target army that is
/// out of its people's sight then is headed for where it was last reported
/// (`UnitMarch::by_report`); one in sight is chased as ever. A group of one sets off the turn after it
/// arrives.
fn release_musters(world: &mut World) {
    let groups = crate::army::muster::groups(world.resource::<OrderOfBattle>());
    if groups.is_empty() {
        return;
    }
    let tiles = crate::army::muster::party_tiles(world);
    for (hex, members) in groups {
        if !members.iter().all(|unit| tiles.get(unit) == Some(&hex)) {
            continue;
        }
        for unit in members {
            let Some((faction, target)) = world
                .resource::<OrderOfBattle>()
                .units
                .get(&unit)
                .and_then(|u| {
                    u.march
                        .as_ref()
                        .map(|march| (u.faction, march.target.clone()))
                })
            else {
                continue;
            };
            let in_sight = target.army_unit().is_some_and(|enemy| {
                world
                    .get_resource::<crate::army::sighting::SightedArmies>()
                    .is_some_and(|set| set.get(faction, enemy).is_some())
            });
            if let Some(march) = world
                .resource_mut::<OrderOfBattle>()
                .units
                .get_mut(&unit)
                .and_then(|u| u.march.as_mut())
            {
                march.muster = None;
                march.by_report = target.army_unit().is_some() && !in_sight;
            }
        }
    }
}

/// **Advance every march one turn.** An exclusive system: it reads and writes the order of battle,
/// the parties and their home bands together.
pub fn advance_war(world: &mut World) {
    sync_order_of_battle_world(world);
    release_musters(world);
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

    let mut parties: Vec<Party> = {
        let mut query = world.query::<(Entity, &Expedition, &PopulationCohort)>();
        let mut found: Vec<Party> = query
            .iter(world)
            .filter_map(|(entity, expedition, cohort)| match &expedition.mission {
                ExpeditionMission::Attack { target, unit, .. } => Some(Party {
                    entity,
                    unit: *unit,
                    target: target.clone(),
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

    let tuning = movement_tuning(world);
    let mut live: BTreeMap<UnitId, ()> = BTreeMap::new();
    let mut steps: Vec<Step> = Vec::new();
    for party in &mut parties {
        live.insert(party.unit, ());
        steps.extend(step_party(
            world,
            party,
            &battle.war,
            tuning,
            grid,
            upkeep,
            &keeping.keeping,
        ));
        // A chase that took its camp back this turn marches on that target: contact is judged on it.
        if let Some(march) = world
            .resource::<OrderOfBattle>()
            .units
            .get(&party.unit)
            .and_then(|u| u.march.as_ref())
        {
            party.target = march.target.clone();
        }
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
    let in_contact = stop_at_contact(world, &parties, &steps, &battle.war, grid);
    world.insert_resource(MarchedThisTurn(
        steps
            .iter()
            .filter(|step| step.hexes > 0)
            .map(|step| step.unit)
            .collect(),
    ));
    let tick = world.resource::<crate::resources::SimulationTick>().0;
    announce_at_gates(world, &parties, tick);
    arrive_at_sources(world, &parties, &in_contact, tick);
    settle_folded_units(world, &live);
    crate::army::headquarters::walk_headquarters(world);
}

/// **Where a march's target stands now**, if it is still an enemy: the camp's tile for a band, the
/// party's tile for a chased army (gone once its unit is no longer away, or has changed people).
fn target_position(world: &mut World, party: &Party) -> Option<UVec2> {
    match &party.target {
        MarchTarget::Source { faction, source } => {
            if *faction == party.faction {
                return None;
            }
            let tile = crate::warn_soldiers::source_tile(world, source)?;
            // A herd that walked onto a camp of that people is no longer a source to scatter.
            if matches!(source, crate::warn_off::SourceRef::Herd { .. })
                && crate::warn_soldiers::camp_of_people_at(world, *faction, tile)
            {
                return None;
            }
            Some(tile)
        }
        MarchTarget::Band(band) => target_band(world, *band)
            .filter(|(faction, _)| *faction != party.faction)
            .map(|(_, pos)| pos),
        MarchTarget::Army { faction, unit } => {
            let (faction, unit) = (*faction, *unit);
            let enemy = world.resource::<OrderOfBattle>().units.get(&unit)?.clone();
            if enemy.faction != faction || faction == party.faction || !enemy.is_away() {
                return None;
            }
            let entity = crate::army::march::find_party(world, unit)?;
            let tile = world.get::<PopulationCohort>(entity)?.current_tile;
            world.get::<Tile>(tile).map(|t| t.position)
        }
        MarchTarget::Headquarters { faction, unit } => {
            let enemy = world.resource::<OrderOfBattle>().units.get(unit)?;
            if enemy.faction != *faction || *faction == party.faction {
                return None;
            }
            let tile = enemy.headquarters?.tile;
            // One back in a camp of its people is out of reach, like an army that went home.
            (!Standing::of_world(world).is_camp_of(*faction, tile)).then_some(tile)
        }
        MarchTarget::Recon { faction, party: id } => {
            let (faction, id) = (*faction, *id);
            let mut query = world.query::<(&Expedition, &BandId, &PopulationCohort)>();
            let tile = query
                .iter(world)
                .find(|(expedition, band, cohort)| {
                    **band == id
                        && cohort.faction == faction
                        && faction != party.faction
                        && expedition.scout_pack.follow.is_some()
                })
                .map(|(_, _, cohort)| cohort.current_tile)?;
            world.get::<Tile>(tile).map(|t| t.position)
        }
    }
}

/// How far from a herd sheltering at a camp of its hunters' people a unit sent at it waits: beside
/// the camp, never on it.
const SHELTERED_HERD_HALT: u32 = 1;

/// **The tile of a herd sheltering at a camp of the people the unit scatters**: a herd that wandered
/// onto one of their camps cannot be scattered there, but it is no reason to give up. The unit
/// closes to [`SHELTERED_HERD_HALT`] and waits for the herd to move off.
fn sheltered_herd_tile(world: &mut World, party: &Party) -> Option<UVec2> {
    let MarchTarget::Source { faction, source } = &party.target else {
        return None;
    };
    if *faction == party.faction || !matches!(source, crate::warn_off::SourceRef::Herd { .. }) {
        return None;
    }
    let tile = crate::warn_soldiers::source_tile(world, source)?;
    crate::warn_soldiers::camp_of_people_at(world, *faction, tile).then_some(tile)
}

/// The tile of the camp `party` defends: the camp besieged by the army it chases, when that camp
/// is of the party's own people.
fn defended_camp_tile(world: &mut World, party: &Party) -> Option<UVec2> {
    let band = world
        .resource::<OrderOfBattle>()
        .camp_besieged_by_target_of(party.unit)?;
    let (faction, pos) = target_band(world, band)?;
    (faction == party.faction).then_some(pos)
}

/// **A chase whose target is gone takes its camp back**: a unit that turned aside from a camp
/// (`UnitMarch::resume`) marches on to it when it is still an enemy's, and steps this same turn.
/// Returns the camp target and its tile; `None` (the unit goes home) when it remembered no camp or
/// the camp is gone or now the marching people's own.
fn resume_march(world: &mut World, party: &Party) -> Option<(MarchTarget, UVec2)> {
    let (target, name) = world
        .resource::<OrderOfBattle>()
        .units
        .get(&party.unit)
        .and_then(|unit| unit.march.as_ref())
        .and_then(|march| march.resume.clone())?;
    let resumed = Party {
        target: target.clone(),
        ..party.clone()
    };
    let pos = target_position(world, &resumed)?;
    if let Some(march) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&party.unit)
        .and_then(|unit| unit.march.as_mut())
    {
        march.target = target.clone();
        march.target_name = name.clone();
        march.resume = None;
        march.phase = MarchPhase::Marching;
    }
    if let Some(mut expedition) = world.get_mut::<Expedition>(party.entity) {
        if let ExpeditionMission::Attack {
            target: mission_target,
            target_name: mission_name,
            ..
        } = &mut expedition.mission
        {
            *mission_target = target.clone();
            *mission_name = name;
        }
        expedition.phase = ExpeditionPhase::Outbound;
    }
    Some((target, pos))
}

/// **A chase whose target is gone ends, and its people are told**: the unit takes its camp back
/// ([`resume_march`]) or goes home, exactly as it always did, and a chase of an army files one
/// `army_got_away` line to the chaser's people first. Returns the camp target and
/// its tile when the unit resumed one; `None` when it is turned home. Both callers - the same-turn
/// [`tell_chases_lost`] and [`step_party`] - end a chase here, so it is told once and never ends in
/// silence.
fn end_lost_chase(world: &mut World, party: &Party) -> Option<(MarchTarget, UVec2)> {
    let lost = match &party.target {
        MarchTarget::Army { faction, unit } => Some(LostChase::read(world, party, *faction, *unit)),
        _ => None,
    };
    let resumed = resume_march(world, party);
    if resumed.is_none() {
        send_home(world, party.unit);
    }
    if let Some(lost) = lost {
        let next = match &resumed {
            Some((MarchTarget::Band(camp), _)) => format!("next=camp camp={}", camp.0),
            Some(_) => "next=camp".to_string(),
            None => "next=home".to_string(),
        };
        lost.tell(world, party, &next);
    }
    resumed
}

/// What a chaser knows of the army that got away, read before its chase ends.
struct LostChase {
    enemy_faction: FactionId,
    enemy_unit: UnitId,
    fell_back: bool,
    enemy_name: String,
}

impl LostChase {
    fn read(world: &World, party: &Party, enemy_faction: FactionId, enemy_unit: UnitId) -> Self {
        let order = world.resource::<OrderOfBattle>();
        let fell_back = order.units.get(&enemy_unit).is_some_and(|enemy| {
            enemy.faction == enemy_faction
                && enemy
                    .march
                    .as_ref()
                    .is_some_and(|march| march.phase == MarchPhase::Returning)
        });
        // A unit already out of the tree (a war party deleted on its return) is named by what the
        // chase was sent after.
        let in_tree = crate::warn_soldiers::unit_label(world, enemy_unit);
        let enemy_name = if in_tree.is_empty() {
            order
                .units
                .get(&party.unit)
                .and_then(|unit| unit.march.as_ref())
                .map(|march| march.target_name.clone())
                .unwrap_or_default()
        } else {
            in_tree
        };
        Self {
            enemy_faction,
            enemy_unit,
            fell_back,
            enemy_name,
        }
    }

    /// File the line to the chaser's people: `next` is `next=home` or `next=camp camp=<id>`.
    fn tell(&self, world: &mut World, party: &Party, next: &str) {
        let (fought, name) = {
            let unit = world.resource::<OrderOfBattle>().units.get(&party.unit);
            let fought = unit.is_some_and(|unit| {
                unit.last_battle
                    .as_ref()
                    .is_some_and(|battle| battle.turn >= unit.left_home_turn)
            });
            (fought, crate::warn_soldiers::unit_label(world, party.unit))
        };
        let at = world
            .get::<PopulationCohort>(party.entity)
            .and_then(|cohort| world.get::<Tile>(cohort.current_tile))
            .map_or(UVec2::ZERO, |tile| tile.position);
        let (status, label) = if self.fell_back {
            (
                "fell_back",
                format!(
                    "{} of Faction {} fell back before {name}",
                    self.enemy_name, self.enemy_faction.0
                ),
            )
        } else {
            (
                "gone",
                format!(
                    "{} of Faction {} is gone; {name} gives up the chase",
                    self.enemy_name, self.enemy_faction.0
                ),
            )
        };
        let detail = format!(
            "status={status} unit={} enemy_unit={} against={} fought={} {next} x={} y={} \
             enemy_name={} unit_name={}",
            party.unit.0,
            self.enemy_unit.0,
            self.enemy_faction.0,
            u8::from(fought),
            at.x,
            at.y,
            self.enemy_name.replace(' ', "_"),
            name.replace(' ', "_"),
        );
        let tick = world.resource::<crate::resources::SimulationTick>().0;
        world
            .resource_mut::<crate::resources::CommandEventLog>()
            .push(crate::resources::CommandEventEntry::new(
                tick,
                crate::resources::CommandEventKind::ArmyGotAway,
                party.faction,
                label,
                Some(detail),
            ));
    }
}

/// **A chased army that got away is told the same turn it did** (`docs/plan_battles.md`; an exclusive
/// system right after `advance_expeditions`, which folds a returning party). For each unit chasing an
/// army (not returning, not fighting, not waiting on a victory order) whose target has no live party
/// any more, the chase ends through [`end_lost_chase`]: one line to the chaser's people, then its
/// camp back or home. Only orders change; the walk starts next turn. The enemy unit is still in the
/// tree here (`settle_folded_units` removes it next turn), so its name still reads.
pub fn tell_chases_lost(world: &mut World) {
    let mut chasers: Vec<Party> = {
        let mut query = world.query::<(Entity, &Expedition, &PopulationCohort)>();
        let units = world.resource::<OrderOfBattle>();
        query
            .iter(world)
            .filter_map(|(entity, expedition, cohort)| {
                let ExpeditionMission::Attack { target, unit, .. } = &expedition.mission else {
                    return None;
                };
                let chasing = matches!(target, MarchTarget::Army { .. })
                    && units
                        .units
                        .get(unit)
                        .and_then(|found| found.march.as_ref())
                        .is_some_and(|march| {
                            matches!(
                                march.phase,
                                MarchPhase::Marching
                                    | MarchPhase::Arrived
                                    | MarchPhase::AtGates { .. }
                            )
                        });
                chasing.then(|| Party {
                    entity,
                    unit: *unit,
                    target: target.clone(),
                    faction: cohort.faction,
                    home: expedition.home_band,
                    phase: expedition.phase,
                })
            })
            .collect()
    };
    chasers.sort_by_key(|party| party.unit);
    for party in &chasers {
        if party.phase != ExpeditionPhase::Returning && target_position(world, party).is_none() {
            end_lost_chase(world, party);
        }
    }
}

/// **The target of `unit`'s march is gone from under it**: it takes back the camp it turned aside
/// from, else goes home.
pub(crate) fn leave_target(world: &mut World, unit: UnitId) {
    let found = {
        let mut query = world.query::<(Entity, &Expedition, &PopulationCohort)>();
        query
            .iter(world)
            .find_map(|(entity, expedition, cohort)| match &expedition.mission {
                ExpeditionMission::Attack {
                    target,
                    unit: carried,
                    ..
                } if *carried == unit => Some(Party {
                    entity,
                    unit,
                    target: target.clone(),
                    faction: cohort.faction,
                    home: expedition.home_band,
                    phase: expedition.phase,
                }),
                _ => None,
            })
    };
    if found.is_none_or(|party| resume_march(world, &party).is_none()) {
        send_home(world, unit);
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
/// both stop there, or, when the step swaps their hexes, both stop where they stood before it; the
/// battle opens from where they stand (`battle::field`). A unit stopped short of its target is `Marching` again, not `Arrived`.
/// A returning party's walk is replayed from [`PartyMoves`]; a halted party stands where it is.
fn stop_at_contact(
    world: &mut World,
    parties: &[Party],
    steps: &[Step],
    war: &crate::combat_config::WarConfig,
    grid: MovementGrid,
) -> BTreeSet<UnitId> {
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
        let eligible = matches!(
            march,
            Some(
                MarchPhase::Marching
                    | MarchPhase::AtGates { .. }
                    | MarchPhase::Returning
                    | MarchPhase::HoldingSource { .. }
            )
        );
        let Some(cohort) = world.get::<PopulationCohort>(party.entity) else {
            continue;
        };
        if !eligible || cohort.work_pool() == 0 {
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
                // **A swap is judged before contact**: two units that swap hexes are within any
                // radius of 1 or more at the hexes they swap to, so halting there would leave them
                // already past each other. They stop where they stood before the step.
                if swapped {
                    meeting.push((a.unit, qa));
                    meeting.push((b.unit, qb));
                } else if near {
                    meeting.push((a.unit, pa));
                    meeting.push((b.unit, pb));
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
        let party_of_walker = parties.iter().find(|p| p.unit == walker.unit);
        let halt = party_of_walker.map_or(war.assault_radius, |p| halt_at(war, &p.target).0);
        if !walker.returning && hex_distance_wrapped(*pos, target, grid.width, grid.wrap) > halt {
            if let Some(party) = party_of_walker {
                set_phase(
                    world,
                    party,
                    ExpeditionPhase::Outbound,
                    MarchPhase::Marching,
                );
            }
        }
    }
    stopped.keys().copied().collect()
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
    let (workers, fed, unit_cap) = {
        let mut cohort = world.get_mut::<PopulationCohort>(party.entity)?;
        let workers = cohort.work_pool();
        let unit_cap = cohort.warrior_row_cap();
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
        (workers, fed, unit_cap)
    };
    // The unit's head count follows the party.
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&party.unit)
    {
        // Captives raise the party's head count and are not warriors.
        // The unfit leave the unit; its wounded stay in it (they eat and heal with the party).
        unit.sent = unit.sent.min(workers).min(unit_cap);
    }
    // A unit another winner's order (or its own) sent home since the party list was read.
    let mut march_phase = world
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
    // **Every soldier wounded**: a unit whose party has none fit to fight ends its march and goes
    // home. A party with nobody left at all is `end_empty_parties`'.
    if workers > 0
        && party.phase != ExpeditionPhase::Returning
        && march_phase.is_some_and(|phase| phase != MarchPhase::Returning && !phase.is_holding())
        && world
            .get::<PopulationCohort>(party.entity)
            .is_some_and(|cohort| cohort.fight_pool() == 0)
    {
        send_home(world, party.unit);
        return None;
    }
    // **Assembling**: the unit stands in its own camp for its first turn, eating; then it sets out
    // and takes its first step this same turn.
    if let Some(MarchPhase::Assembling { since_turn }) = march_phase {
        let tick = world.resource::<crate::resources::SimulationTick>().0;
        // The tick is still the last finished turn's while a turn resolves, so a unit raised at tick
        // T stays through the turn that resolves at T (and promotes on the next).
        if tick < since_turn + ASSEMBLING_TURNS {
            if !fed && workers > 0 {
                let deserters =
                    ((workers as f32 * war.starving_desertion_share).ceil() as u32).min(workers);
                desert(world, party, deserters);
            }
            return None;
        }
        set_phase(
            world,
            party,
            ExpeditionPhase::Outbound,
            MarchPhase::Marching,
        );
        march_phase = Some(MarchPhase::Marching);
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

    // **A unit holding a source** stays on it, eating, until its food no longer covers the walk home
    // (it turns home by itself), the source is gone, or the herd it follows has moved off.
    let mut holding_since = None;
    if let Some(MarchPhase::HoldingSource { since_turn }) = march_phase {
        if !hold_source(world, party, tuning, grid, upkeep_per_worker) {
            return None;
        }
        holding_since = Some(since_turn);
    }

    // A herd sheltering at their camp is waited for beside it, while the food lasts.
    let sheltered = sheltered_herd_tile(world, party);
    if sheltered.is_some()
        && !food_covers_the_walk_home(world, party, tuning, grid, upkeep_per_worker)
    {
        send_home(world, party.unit);
        return None;
    }

    // Where is the target now, and is it still an enemy?
    let resumed;
    let (party, target_pos) = match target_position(world, party).or(sheltered) {
        Some(pos) => (party, pos),
        None => match end_lost_chase(world, party) {
            Some((target, pos)) => {
                resumed = Party { target, ..*party };
                (&resumed, pos)
            }
            None => return None,
        },
    };

    // **A chaser of an army at the gates of its own camp goes to that camp** and waits there, held
    // for the army: the camp battle opens with it on the defending side. Anywhere else it chases
    // the army's tile.
    let target_pos = defended_camp_tile(world, party).unwrap_or(target_pos);

    let cur_tile = world
        .get::<PopulationCohort>(party.entity)
        .map(|c| c.current_tile);
    let cur = cur_tile
        .and_then(|t| world.get::<Tile>(t))
        .map(|t| t.position)?;
    let mut step = None;
    let holding = world
        .resource::<OrderOfBattle>()
        .units
        .get(&party.unit)
        .and_then(|unit| unit.march.as_ref())
        .is_some_and(|march| march.phase.is_holding());
    let (mut halt, mut at_the_gates) = halt_at(war, &party.target);
    if sheltered.is_some() {
        halt = SHELTERED_HERD_HALT;
    }
    let tick = world.resource::<crate::resources::SimulationTick>().0;
    // **Gathering**: the unit walks to its muster hex and waits there, never arriving at its target.
    // **Heading for a report**: a mustered group sent at an army out of sight walks to where the
    // army was last reported, and takes up the chase the turn it sees it again.
    let (mustering, by_report) = world
        .resource::<OrderOfBattle>()
        .units
        .get(&party.unit)
        .and_then(|unit| unit.march.as_ref())
        .map_or((None, false), |march| (march.muster, march.by_report));
    let mut target_pos = target_pos;
    if let Some(hex) = mustering {
        target_pos = hex;
        halt = 0;
        at_the_gates = false;
    } else if by_report {
        let enemy = party.target.army_unit();
        let reported = enemy.and_then(|enemy| {
            let sighted = world.get_resource::<crate::army::sighting::SightedArmies>()?;
            sighted
                .get(party.faction, enemy)
                .is_none()
                .then(|| sighted.last_reported_tile(party.faction, enemy))
        });
        match reported {
            // Out of sight: on to the last report, or hold where it stands when none is left.
            Some(report) => target_pos = report.unwrap_or(cur),
            // In sight again (or no army to follow): the ordinary chase.
            None => {
                if let Some(march) = world
                    .resource_mut::<OrderOfBattle>()
                    .units
                    .get_mut(&party.unit)
                    .and_then(|unit| unit.march.as_mut())
                {
                    march.by_report = false;
                }
            }
        }
    }
    let distance = hex_distance_wrapped(cur, target_pos, grid.width, grid.wrap);
    if holding {
        // Fighting at the camp, or waiting on the victory order: the party stays where it stands.
    } else if mustering.is_some() && distance <= halt {
        // Standing on the muster hex: wait for the rest of the group.
        set_phase(
            world,
            party,
            ExpeditionPhase::Outbound,
            MarchPhase::Marching,
        );
    } else if distance <= halt && matches!(party.target, MarchTarget::Source { .. }) {
        // Already on the source: [`arrive_at_sources`] scatters once the turn's contact is known.
        set_phase(
            world,
            party,
            ExpeditionPhase::Outbound,
            MarchPhase::Marching,
        );
    } else if distance <= halt {
        if at_the_gates {
            // Standing at the gates: the battle opens once the standoff has run its turns.
            match march_phase {
                Some(MarchPhase::AtGates { since_turn }) => {
                    if tick >= since_turn + u64::from(war.standoff_turns) {
                        set_phase(
                            world,
                            party,
                            ExpeditionPhase::AwaitingOrders,
                            MarchPhase::Arrived,
                        );
                    }
                }
                Some(MarchPhase::Marching) | None => halt_at_gates(world, party, tick),
                // Already arrived (or otherwise settled): the gates are behind it.
                Some(_) => {}
            }
        } else {
            set_phase(
                world,
                party,
                ExpeditionPhase::AwaitingOrders,
                MarchPhase::Arrived,
            );
        }
    } else {
        // Never past the halt distance: a march on a camp stops at the gates, not on the camp.
        let hexes =
            hexes_this_turn(&[Mover::People], cur, target_pos, tuning, grid).min(distance - halt);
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
        let arrived = hex_distance_wrapped(next, target_pos, grid.width, grid.wrap) <= halt;
        if mustering.is_some() {
            set_phase(
                world,
                party,
                ExpeditionPhase::Outbound,
                MarchPhase::Marching,
            );
        } else if arrived && matches!(party.target, MarchTarget::Source { .. }) {
            // On the source after this step. A holder that followed its herd stays holding with
            // the same `since_turn`; any other unit is scattered by [`arrive_at_sources`] once the
            // turn's contact halts are known (a halt short of the source moves it back first).
            match holding_since {
                Some(since_turn) => set_phase(
                    world,
                    party,
                    ExpeditionPhase::AwaitingOrders,
                    MarchPhase::HoldingSource { since_turn },
                ),
                None => set_phase(
                    world,
                    party,
                    ExpeditionPhase::Outbound,
                    MarchPhase::Marching,
                ),
            }
        } else if arrived && at_the_gates {
            halt_at_gates(world, party, tick);
        } else if arrived {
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

/// **A unit standing on its source with the reason asked again**: the crew is scattered
/// ([`crate::warn_soldiers::scatter`]) and the unit holds ([`MarchPhase::HoldingSource`]). The reason
/// gone, or a camp of that people standing on the tile, it goes home and nothing happens.
fn arrive_at_source(world: &mut World, party: &Party, tick: u64) {
    let MarchTarget::Source { faction, source } = &party.target else {
        return;
    };
    // **The reason gone, or a camp of that people now standing on the tile**, and the unit goes
    // home without scattering or holding: a camp is not a source, it is marched on as a camp (a herd
    // beside a camp is waited for instead, `sheltered_herd_tile`).
    let camp_on_tile = matches!(source, crate::warn_off::SourceRef::Tile { .. })
        && crate::warn_soldiers::source_tile(world, source)
            .is_some_and(|tile| crate::warn_soldiers::camp_of_people_at(world, *faction, tile));
    if camp_on_tile
        || crate::warn_soldiers::scatter_reason(world, party.faction, *faction, source).is_none()
    {
        send_home(world, party.unit);
        return;
    }
    crate::warn_soldiers::scatter(world, party.unit, party.faction, *faction, source);
    set_phase(
        world,
        party,
        ExpeditionPhase::AwaitingOrders,
        MarchPhase::HoldingSource { since_turn: tick },
    );
}

/// **Every unit marching on a source that now stands on it is scattered and holds**, after the
/// turn's steps and contact halts: a roaming herd is caught the turn the unit reaches it. A unit
/// halted by contact this turn waits for a later turn, the field fight comes first.
fn arrive_at_sources(
    world: &mut World,
    parties: &[Party],
    in_contact: &BTreeSet<UnitId>,
    tick: u64,
) {
    for party in parties {
        if in_contact.contains(&party.unit) {
            continue;
        }
        let Some(march) = world
            .resource::<OrderOfBattle>()
            .units
            .get(&party.unit)
            .and_then(|u| u.march.clone())
        else {
            continue;
        };
        if march.phase != MarchPhase::Marching
            || march.muster.is_some()
            || !matches!(march.target, MarchTarget::Source { .. })
        {
            continue;
        }
        let current = Party {
            target: march.target,
            ..*party
        };
        let Some(source_tile) = target_position(world, &current) else {
            continue;
        };
        let stands = world
            .get::<PopulationCohort>(party.entity)
            .and_then(|c| world.get::<Tile>(c.current_tile))
            .is_some_and(|t| t.position == source_tile);
        if stands {
            arrive_at_source(world, &current, tick);
        }
    }
}

/// **One turn of holding.** Returns `true` when the unit must walk after its herd (it stays holding
/// when the step ends on the herd, else it is `Marching` once more); `false` when it stays put or has turned home.
/// A holding unit turns home by itself the turn its food no longer covers the walk home, the same
/// shape `follow_armies` gives a scout, so holding never starves anyone.
fn hold_source(
    world: &mut World,
    party: &Party,
    tuning: crate::movement::MovementTuning,
    grid: MovementGrid,
    upkeep_per_worker: f32,
) -> bool {
    let MarchTarget::Source { faction, source } = &party.target else {
        return false;
    };
    let sheltered = sheltered_herd_tile(world, party);
    let Some(target_pos) = target_position(world, party).or(sheltered) else {
        // The source is gone (a dead herd): home.
        crate::warn_soldiers::tell_hold_ended(
            world,
            party.unit,
            party.faction,
            *faction,
            source,
            crate::warn_soldiers::REASON_GONE,
        );
        send_home(world, party.unit);
        return false;
    };
    if !food_covers_the_walk_home(world, party, tuning, grid, upkeep_per_worker) {
        crate::warn_soldiers::tell_hold_ended(
            world,
            party.unit,
            party.faction,
            *faction,
            source,
            crate::warn_soldiers::REASON_FOOD,
        );
        send_home(world, party.unit);
        return false;
    }
    // The herd moved: the hold follows it (the phase stays until the step shows whether it caught
    // up). A herd sheltering at their camp is followed only as far as beside it.
    let halt = if sheltered.is_some() {
        SHELTERED_HERD_HALT
    } else {
        0
    };
    party_position(world, party)
        .is_some_and(|at| hex_distance_wrapped(at, target_pos, grid.width, grid.wrap) > halt)
}

/// Where the party stands.
fn party_position(world: &World, party: &Party) -> Option<UVec2> {
    let tile = world.get::<PopulationCohort>(party.entity)?.current_tile;
    world.get::<Tile>(tile).map(|t| t.position)
}

/// Whether what the party carries feeds it home from where it stands and one turn more.
fn food_covers_the_walk_home(
    world: &World,
    party: &Party,
    tuning: crate::movement::MovementTuning,
    grid: MovementGrid,
    upkeep_per_worker: f32,
) -> bool {
    let Some(cohort) = world.get::<PopulationCohort>(party.entity) else {
        return false;
    };
    let (workers, food) = (
        cohort.work_pool() as f32,
        cohort.stores.get(crate::FOOD).to_f32(),
    );
    let Some(at) = party_position(world, party) else {
        return false;
    };
    let home = world
        .get::<PopulationCohort>(party.home)
        .and_then(|c| world.get::<Tile>(c.current_tile))
        .map_or(at, |t| t.position);
    let stride = hexes_this_turn(&[Mover::People], at, home, tuning, grid).max(1);
    let turns_home = hex_distance_wrapped(at, home, grid.width, grid.wrap).div_ceil(stride);
    food >= workers * upkeep_per_worker * (turns_home + 1) as f32
}

/// **A unit halts at the camp's gates**: phase `AtGates`, the party waits (`AwaitingOrders`). The
/// alert is filed by [`announce_at_gates`] once the turn's contact halts are known.
fn halt_at_gates(world: &mut World, party: &Party, tick: u64) {
    set_phase(
        world,
        party,
        ExpeditionPhase::AwaitingOrders,
        MarchPhase::AtGates { since_turn: tick },
    );
}

/// **The camp's people and the unit's own are told once** (`army_at_gates`, the Alert rung) that a
/// unit stands at the gates. It runs after [`stop_at_contact`], for the units still `AtGates` since
/// this tick: a unit that met an army on its last step was halted short of the gates and set
/// `Marching` again, so it is not at them and no alert says it is.
fn announce_at_gates(world: &mut World, parties: &[Party], tick: u64) {
    for party in parties {
        let at_gates_now = world
            .resource::<OrderOfBattle>()
            .units
            .get(&party.unit)
            .and_then(|u| u.march.as_ref())
            .is_some_and(|m| m.phase == MarchPhase::AtGates { since_turn: tick });
        if at_gates_now {
            file_at_gates(world, party, tick);
        }
    }
}

fn file_at_gates(world: &mut World, party: &Party, tick: u64) {
    let Some(band) = party.target.band() else {
        return;
    };
    let camp = {
        let mut query = world.query_filtered::<(
            &BandId,
            &PopulationCohort,
            Option<&crate::components::BandName>,
        ), With<crate::components::ResidentBand>>();
        query
            .iter(world)
            .find(|(id, ..)| **id == band)
            .map(|(id, cohort, name)| {
                (
                    *id,
                    cohort.faction,
                    name.map_or_else(|| crate::band_label(*id), |n| n.0.clone()),
                )
            })
    };
    let Some((band_id, camp_faction, camp_name)) = camp else {
        return;
    };
    let unit_name = crate::warn_soldiers::unit_label(world, party.unit);
    let turns = world
        .resource::<CombatConfigHandle>()
        .get()
        .war
        .standoff_turns;
    let detail = format!(
        "unit={} faction={} band={} standoff_turns={turns}",
        party.unit.0, party.faction.0, band_id.0
    );
    let mut log = world.resource_mut::<crate::resources::CommandEventLog>();
    log.push(crate::resources::CommandEventEntry::new(
        tick,
        crate::resources::CommandEventKind::ArmyAtGates,
        camp_faction,
        format!("{unit_name} stands at the gates of {camp_name}"),
        Some(detail.clone()),
    ));
    log.push(crate::resources::CommandEventEntry::new(
        tick,
        crate::resources::CommandEventKind::ArmyAtGates,
        party.faction,
        format!("{unit_name} stands at the gates of {camp_name}"),
        Some(detail),
    ));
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
        .map(|c| c.work_pool())
        .unwrap_or(0);
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&party.unit)
    {
        unit.sent = unit.sent.min(remaining);
    }
    return_to_band(world, party.home, count);
}

/// Hand people back to a band's cohort working pool. Its Warrior row is the sim's, restaffed from the
/// levy each turn, so nothing is written to it here.
fn return_to_band(world: &mut World, band: Entity, count: u32) {
    let Some(mut cohort) = world.get_mut::<PopulationCohort>(band) else {
        return;
    };
    cohort.working += Scalar::from_u32(count);
    cohort.sync_size();
}

/// **A PARTY WITH NO ONE LEFT ENDS WHERE IT STANDS.** After the turn's battles, an away unit whose
/// party cohort holds no one (its working bracket is 0: a battle kills and wounds whole soldiers
/// and a party's head count is whole from the launch, so it reaches 0 exactly; the wounded are
/// inside that bracket, so a party with wounded still has people and walks home) has nobody to
/// walk home, so it is
/// folded into its home band at once by the same seam the walk home ends in
/// ([`crate::systems::fold_party_into_band`]: the gear goes back on the home shelf, worn as it is,
/// and the pack, cargo and materials land in the home store) and the party is despawned; then
/// [`settle_folded_units`] clears the unit's march and `sent`, so a Squad counts as home this turn
/// and the tribe pass rewrites its levy row from its want. A party with survivors is untouched and
/// still walks home.
pub fn end_empty_parties(world: &mut World) {
    let mut query = world.query::<(Entity, &Expedition, &PopulationCohort)>();
    let mut empty: Vec<Entity> = Vec::new();
    let mut live: BTreeMap<UnitId, ()> = BTreeMap::new();
    for (entity, expedition, cohort) in query.iter(world) {
        if let ExpeditionMission::Attack { unit, .. } = &expedition.mission {
            if cohort.working <= Scalar::zero() {
                empty.push(entity);
            } else {
                live.insert(*unit, ());
            }
        }
    }
    if empty.is_empty() {
        return;
    }
    for entity in empty {
        fold_empty_party(world, entity);
    }
    settle_folded_units(world, &live);
}

/// Hand an emptied party's gear, pack and cargo to its home band and despawn it.
fn fold_empty_party(world: &mut World, party: Entity) {
    let (Some(mut cohort), Some(mut expedition)) = (
        world.get::<PopulationCohort>(party).cloned(),
        world.get::<Expedition>(party).cloned(),
    ) else {
        return;
    };
    let mut party_gear = world.get::<crate::BandEquipment>(party).cloned();
    let party_band = world.get::<BandId>(party).copied();
    let home = expedition.home_band;
    let mut exchange = std::mem::take(&mut expedition.exchange_return);
    let mut unpaid = std::mem::take(&mut expedition.unpaid_return);
    if let Some(mut home_cohort) = world.get::<PopulationCohort>(home).cloned() {
        let mut home_gear = world.get::<crate::BandEquipment>(home).cloned();
        let fold = crate::systems::fold_party_into_band(
            &mut cohort,
            &mut expedition.cargo,
            &mut exchange,
            &mut unpaid,
            &mut home_cohort,
            crate::systems::PartyGear {
                party: party_gear.as_mut(),
                home: home_gear.as_mut(),
            },
        );
        if let Some(mut live) = world.get_mut::<PopulationCohort>(home) {
            *live = home_cohort;
        }
        if let (Some(mut live), Some(gear)) =
            (world.get_mut::<crate::BandEquipment>(home), home_gear)
        {
            *live = gear;
        }
        if let Some(mut allocation) = world.get_mut::<crate::LaborAllocation>(home) {
            fold.book_home(
                &mut allocation,
                party_band,
                expedition.cargo_counterparty(),
                expedition.returning_cargo_cause(),
            );
        }
    }
    world.despawn(party);
}

/// A unit marked away whose party no longer exists has been folded home: its people are already in
/// the band's cohort as workers (the levy restaffs a Squad's row from its want), so the mark clears;
/// a war party is removed.
fn settle_folded_units(world: &mut World, live: &BTreeMap<UnitId, ()>) {
    let folded: Vec<UnitId> = world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .filter(|unit| unit.is_away() && !live.contains_key(&unit.id))
        .map(|unit| unit.id)
        .collect();
    for id in folded {
        let mut oob = world.resource_mut::<OrderOfBattle>();
        let mut war_party = false;
        if let Some(unit) = oob.units.get_mut(&id) {
            unit.march = None;
            unit.sent = 0;
            war_party = unit.kind == crate::army::UnitKind::WarParty;
        }
        if war_party {
            oob.remove_subtree(id);
        }
    }
}
