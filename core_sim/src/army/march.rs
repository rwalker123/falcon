//! **Sending a unit - the march** (`docs/plan_battles.md` -> "Sending a unit, and what it carries";
//! `.claude/rules/core_sim/battles.md` -> "War between peoples").
//!
//! A Squad (or a war party drawn from a band's militia) sent against another people's band leaves
//! its band as a detached party ([`ExpeditionMission::Attack`]): its soldiers come out of the band's
//! cohort and levy row, its
//! requested weapons out of the band's equipment, its food out of the band's larder, all carried
//! under the one carry (`band-carry.md`). The unit stays in the order of battle, marked away
//! ([`super::UnitMarch`]). This module holds the two command bodies, [`unit_supply`] (the one seam
//! every reader of a unit's food and weapons asks) and the party lookup; the walking and the hunger
//! are `crate::war`.

use std::collections::BTreeMap;

use bevy::prelude::*;

use super::orders::{applied, kind, levy_rows, own_unit, UnitApplied};
use super::requested::default_requested;
use super::system::sync_order_of_battle_world;
use super::{MarchPhase, MarchTarget, OrderOfBattle, UnitId, UnitKind, UnitMarch};
use crate::carry::carry_capacity;
use crate::combat_config::CombatConfigHandle;
use crate::command_seam::CommandRefusal;
use crate::components::{
    BandEquipment, BandId, BandName, Expedition, ExpeditionMission, ExpeditionPhase,
    LaborAllocation, LaborTarget, PopulationCohort, ResidentBand, StartingUnit, Tile,
};
use crate::dealings::{check_destination, pack_of};
use crate::equipment_config::{EquipmentConfig, EquipmentConfigHandle, KitJob};
use crate::expedition_config::ExpeditionConfigHandle;
use crate::labor_commands::refused;
use crate::movement::{group_pace, known_sealed, NO_WAY_THROUGH};
use crate::movement_config::MovementConfigHandle;
use crate::orders::FactionId;
use crate::resources::{BandIdAllocator, SimulationConfig};
use crate::scalar::Scalar;
use crate::travel::{Goal, TravelGrounds, Traveller};

/// The id of the item-less kit a marching party carries as its `Expedition::kit`: its weapons are
/// the unit's own requested items, not a kit's.
const NO_KIT_ID: &str = "none";

/// **What a unit carries and how long it lasts** - the one seam the muster, the wire and the AI read.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct UnitSupply {
    /// Turns of food the unit holds at its people's upkeep.
    pub food_turns: f32,
    /// Whether the unit has any food at all (`food_turns > 0`).
    pub in_supply: bool,
    /// Whole units of the weapons warriors may wield that the unit holds.
    pub weapons: u32,
}

/// **A unit's supply, from what it holds.** `need_per_turn` is the unit's people's upkeep a turn; a
/// unit with no people (or no need) reads no turns and is not in supply.
pub fn unit_supply(food: f32, need_per_turn: f32, weapons: u32) -> UnitSupply {
    let food_turns = if need_per_turn > 0.0 {
        (food / need_per_turn).max(0.0)
    } else {
        0.0
    };
    UnitSupply {
        food_turns,
        in_supply: food_turns > 0.0,
        weapons,
    }
}

/// **The weapons warriors may wield that a ledger holds**, whole units over every such item.
pub fn weapons_held(equipment: &EquipmentConfig, gear: &BandEquipment) -> u32 {
    equipment
        .weapons_for(KitJob::Warrior)
        .into_iter()
        .map(|item| gear.count_of(item))
        .sum()
}

/// **A party's food upkeep a turn** for `people` - the one rate every detached party eats at.
pub fn party_need_per_turn(people: f32, upkeep_per_worker: f32) -> f32 {
    people * upkeep_per_worker
}

/// **The party that carries an away unit**, found by its mission.
pub fn find_party(world: &mut World, unit: UnitId) -> Option<Entity> {
    let mut query = world.query::<(Entity, &Expedition)>();
    query
        .iter(world)
        .find(|(_, expedition)| {
            matches!(&expedition.mission, ExpeditionMission::Attack { unit: id, .. } if *id == unit)
        })
        .map(|(entity, _)| entity)
}

pub(crate) fn band_entity(world: &mut World, band: BandId) -> Option<Entity> {
    let mut query = world.query_filtered::<(Entity, &BandId), With<ResidentBand>>();
    query
        .iter(world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
}

fn tile_position(world: &World, cohort: &PopulationCohort) -> Option<UVec2> {
    world.get::<Tile>(cohort.current_tile).map(|t| t.position)
}

/// The warriors each item request asks for: the default set, then the unit's own overrides.
fn wanted_items(
    equipment: &EquipmentConfig,
    warriors: u32,
    defence_share: f32,
    overrides: &BTreeMap<String, u32>,
) -> BTreeMap<String, u32> {
    let mut wanted = default_requested(equipment, warriors, defence_share);
    for (item, count) in overrides {
        wanted.insert(item.clone(), *count);
    }
    wanted
}

/// A Squad's soldiers at home: its share of its band's staffed levy row.
fn squad_soldiers(world: &mut World, unit: UnitId) -> u32 {
    let rows = levy_rows(world);
    world
        .resource::<OrderOfBattle>()
        .squad_actuals(&rows)
        .get(&unit)
        .copied()
        .unwrap_or(0)
}

/// A home Squad's soldiers fit to fight: its share of the band's staffed levy row, less its share
/// of the band's wounded warriors (`OrderOfBattle::deal_wounded`, as the snapshot deals them).
fn squad_fit_soldiers(world: &mut World, unit: UnitId, band: Option<BandId>) -> u32 {
    let rows = levy_rows(world);
    let actuals = world.resource::<OrderOfBattle>().squad_actuals(&rows);
    let heads = actuals.get(&unit).copied().unwrap_or(0);
    let Some(band) = band else {
        return heads;
    };
    let wounded = band_entity(world, band)
        .and_then(|entity| world.get::<PopulationCohort>(entity))
        .map_or(0, |cohort| {
            crate::wounds::whole_people(cohort.wounds.wounded_warriors())
        });
    let row = rows.get(&band).copied().unwrap_or(0);
    let dealt = world
        .resource::<OrderOfBattle>()
        .deal_wounded(band, wounded, row, &actuals);
    let hurt = dealt
        .iter()
        .find(|(squad, _)| *squad == unit)
        .map_or(0, |(_, hurt)| *hurt);
    heads.saturating_sub(hurt)
}

/// **The muster hex an order names**, refused when it is off the map.
fn muster_hex(
    world: &World,
    muster: Option<(u32, u32)>,
    verb: &str,
) -> Result<Option<UVec2>, CommandRefusal> {
    let Some((x, y)) = muster else {
        return Ok(None);
    };
    let grid = world.resource::<SimulationConfig>().grid_size;
    if x >= grid.x || y >= grid.y {
        return Err(refused(
            kind(),
            format!("{verb}: the muster hex ({x}, {y}) is off the map."),
        ));
    }
    Ok(Some(UVec2::new(x, y)))
}

/// **SEND A SQUAD AGAINST A BAND** - `unit_march <faction> <unit> <target_band> [food=<turns>]
/// [muster=<x>,<y>]`.
///
/// Refused when the unit is not the faction's, is not a Squad, is away already or holds no soldiers
/// now; when the target is not a band this people knows (judged like a trade shipment's
/// destination) or is of this people. Nothing is taken until every refusal has been passed.
pub fn apply_unit_march(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    target_band: u64,
    food_turns: Option<u32>,
    muster: Option<(u32, u32)>,
) -> Result<UnitApplied, CommandRefusal> {
    apply_unit_march_on(world, faction, unit, target_band, None, food_turns, muster)
}

/// [`apply_unit_march`] with the source form: `source` names a tile or herd of the people the target
/// band belongs to, and the march is at that source (`docs/plan_warn_off.md` §3).
pub fn apply_unit_march_on(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    target_band: u64,
    source: Option<crate::warn_off::SourceRef>,
    food_turns: Option<u32>,
    muster: Option<(u32, u32)>,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "unit_march";
    let found = own_unit(world, faction, unit)?;
    let muster_tile = muster_hex(world, muster, VERB)?;
    if !(found.holds_soldiers() || (found.kind == super::UnitKind::WarParty && found.is_away())) {
        return Err(refused(
            kind(),
            format!("{VERB}: only a Squad can be sent; march a bigger unit by sending each of its Squads."),
        ));
    }
    if let Some(source) = source {
        return march_on_source(
            world,
            faction,
            &found,
            target_band,
            source,
            food_turns,
            muster_tile,
            VERB,
        );
    }
    let (band_entity, heads) = check_launchable(world, &found, VERB)?;
    let (gate, target_name) = check_target(world, faction, band_entity, target_band, VERB)?;
    let from = launch_from(world, &found, band_entity);
    check_way(world, faction, from, muster_tile, gate.aim)?;
    Ok(launch_party(
        world,
        faction,
        &found,
        heads,
        band_entity,
        MarchTarget::Band(BandId(target_band)),
        &target_name,
        gate.aim,
        food_turns,
        muster_tile,
    ))
}

/// Refuse an order whose legs (`from` through the muster hex to the target) this people knows to
/// have no way through.
fn check_way(
    world: &World,
    faction: FactionId,
    from: Option<UVec2>,
    muster: Option<UVec2>,
    target: UVec2,
) -> Result<(), CommandRefusal> {
    let Some(from) = from else {
        return Ok(());
    };
    let mut at = from;
    // The muster hex is one the player picked; the target is a thing to get to.
    let legs = muster
        .map(Goal::Hex)
        .into_iter()
        .chain([Goal::Reach(target)]);
    for leg in legs {
        if known_sealed(world, faction, Traveller::FightingParty, at, leg) {
            return Err(refused(kind(), NO_WAY_THROUGH.to_string()));
        }
        at = leg.tile();
    }
    Ok(())
}

/// Where a unit at home or at its station would set out from.
fn launch_from(world: &mut World, unit: &super::Unit, band_entity: Entity) -> Option<UVec2> {
    let tile = set_out_tile(world, unit).or_else(|| {
        world
            .get::<PopulationCohort>(band_entity)
            .map(|cohort| cohort.current_tile)
    })?;
    world.get::<Tile>(tile).map(|tile| tile.position)
}

/// **Send a unit at a source** (`unit_march ... tile|herd ...`): the people is the one the named
/// band belongs to, the gate is [`crate::warn_soldiers::gate_source_order`]. A unit already away is
/// retargeted in place.
#[allow(clippy::too_many_arguments)] // the verb's own words
fn march_on_source(
    world: &mut World,
    faction: FactionId,
    found: &super::Unit,
    target_band: u64,
    source: crate::warn_off::SourceRef,
    food_turns: Option<u32>,
    muster: Option<UVec2>,
    verb: &str,
) -> Result<UnitApplied, CommandRefusal> {
    let names = crate::warn_off::HerdNames::of(world);
    if found.is_away() {
        let Some(entity) = band_entity(world, found.band.unwrap_or(BandId(target_band))) else {
            return Err(refused(
                kind(),
                format!("{verb}: that unit has no home band."),
            ));
        };
        let (people, tile) =
            check_source_target(world, faction, entity, target_band, &source, verb)?;
        let from = find_party(world, found.id)
            .and_then(|party| world.get::<PopulationCohort>(party))
            .and_then(|cohort| tile_position(world, cohort));
        check_way(world, faction, from, muster, tile)?;
        let target = MarchTarget::Source {
            faction: people,
            source: source.clone(),
        };
        return retarget(world, found, target, &source.describe(&names), muster, verb);
    }
    let (band_entity, heads) = check_launchable(world, found, verb)?;
    let (people, tile) =
        check_source_target(world, faction, band_entity, target_band, &source, verb)?;
    let from = launch_from(world, found, band_entity);
    check_way(world, faction, from, muster, tile)?;
    Ok(launch_party(
        world,
        faction,
        found,
        heads,
        band_entity,
        MarchTarget::Source {
            faction: people,
            source: source.clone(),
        },
        &source.describe(&names),
        tile,
        food_turns,
        muster,
    ))
}

/// The people the named band belongs to, and the gated source's tile.
fn check_source_target(
    world: &mut World,
    faction: FactionId,
    band_entity: Entity,
    target_band: u64,
    source: &crate::warn_off::SourceRef,
    verb: &str,
) -> Result<(FactionId, UVec2), CommandRefusal> {
    let gate = check_destination(world, faction, band_entity, target_band, verb)
        .map_err(|reason| refused(kind(), reason))?;
    let tile = crate::warn_soldiers::gate_source_order(
        world,
        faction,
        gate.destination_faction,
        source,
        verb,
    )
    .map_err(|reason| refused(kind(), reason))?;
    Ok((gate.destination_faction, tile))
}

/// The refusals every march on a band shares: the target must be a band this people has met and not
/// its own. Returns the gate and the target's name.
fn check_target(
    world: &mut World,
    faction: FactionId,
    band_entity: Entity,
    target_band: u64,
    verb: &str,
) -> Result<(crate::dealings::ShipmentGate, String), CommandRefusal> {
    let gate = check_destination(world, faction, band_entity, target_band, verb)
        .map_err(|reason| refused(kind(), reason))?;
    if gate.destination_faction == faction {
        return Err(refused(
            kind(),
            format!("{verb}: band {target_band} is of your own people."),
        ));
    }
    let target_name = {
        let mut query = world.query::<(&BandId, &BandName)>();
        query
            .iter(world)
            .find(|(id, _)| id.0 == target_band)
            .map(|(_, name)| name.0.clone())
            .unwrap_or_default()
    };
    Ok((gate, target_name))
}

/// **The most a war party can take from one band**, both bounds: the band's militia and its
/// working-age workers not already soldiers ("workers to spare"). The refusals and the published
/// `warPartyMax` both read it, so the card and the order cannot disagree.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct WarPartyLimit {
    pub militia: u32,
    pub spare: u32,
}

impl WarPartyLimit {
    /// The most a war party can take now: the lower of the two bounds.
    pub fn max(self) -> u32 {
        self.militia.min(self.spare)
    }
}

/// [`WarPartyLimit`] from a band's labor card and cohort (the form the snapshot has in hand).
pub fn war_party_limit_of(
    allocation: &LaborAllocation,
    cohort: &PopulationCohort,
) -> WarPartyLimit {
    let soldiers = allocation.workers_on(&LaborTarget::Warrior);
    WarPartyLimit {
        militia: allocation.militia,
        spare: cohort.work_pool().saturating_sub(soldiers),
    }
}

/// [`war_party_limit_of`] for a band entity in the world (`0` / `0` for a band with no card).
pub fn war_party_limit(world: &World, band_entity: Entity) -> WarPartyLimit {
    match (
        world.get::<LaborAllocation>(band_entity),
        world.get::<PopulationCohort>(band_entity),
    ) {
        (Some(allocation), Some(cohort)) => war_party_limit_of(allocation, cohort),
        _ => WarPartyLimit {
            militia: 0,
            spare: 0,
        },
    }
}

/// **SEND A WAR PARTY** - `war_party <faction> <band> <count> <target_band | unit=<enemy>> [food=<turns>]`: `count`
/// of the band's militia go out as a temporary unit, armed from the band's spare weapons, and march
/// exactly as a Squad does. Refused for 0, for more than the band's militia or its working-age
/// workers not already soldiers, and on every refusal a march has. When it folds home it is
/// removed and its survivors are workers again.
pub fn apply_war_party(
    world: &mut World,
    faction: FactionId,
    band: u64,
    count: u32,
    target_band: u64,
    target_unit: u64,
    food_turns: Option<u32>,
) -> Result<UnitApplied, CommandRefusal> {
    apply_war_party_on(
        world,
        faction,
        band,
        count,
        target_band,
        target_unit,
        None,
        food_turns,
    )
}

/// [`apply_war_party`] with the source form (`war_party <f> <band> <count> <target band> tile|herd ...`).
#[allow(clippy::too_many_arguments)] // the verb's own words
pub fn apply_war_party_on(
    world: &mut World,
    faction: FactionId,
    band: u64,
    count: u32,
    target_band: u64,
    target_unit: u64,
    source: Option<crate::warn_off::SourceRef>,
    food_turns: Option<u32>,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "war_party";
    if (target_band == 0) == (target_unit == 0) {
        return Err(refused(
            kind(),
            format!("{VERB}: name exactly one target, a band or an enemy unit."),
        ));
    }
    if count == 0 {
        return Err(refused(
            kind(),
            format!("{VERB}: a war party needs at least one person."),
        ));
    }
    sync_order_of_battle_world(world);
    let selected = crate::labor_commands::select_starting_band(world, faction, Some(band), VERB)
        .map_err(|reason| refused(kind(), reason))?;
    let Some(band_id) = selected.id else {
        return Err(refused(
            kind(),
            format!("{} has no camp id.", selected.label),
        ));
    };
    let band_entity = selected.entity;
    let WarPartyLimit {
        militia,
        spare: workers,
    } = war_party_limit(world, band_entity);
    if count > militia {
        return Err(refused(
            kind(),
            format!(
                "{VERB}: {} has a militia of {militia}; {count} cannot be sent.",
                selected.label
            ),
        ));
    }
    if count > workers {
        return Err(refused(
            kind(),
            format!(
                "{VERB}: {} has {workers} workers to spare; {count} cannot be sent.",
                selected.label
            ),
        ));
    }
    let (target, target_name, aim) = if target_unit != 0 {
        let sighted = resolve_army_target(world, faction, target_unit, VERB)?;
        (sighted.target, sighted.name, sighted.tile)
    } else if let Some(source) = source {
        let names = crate::warn_off::HerdNames::of(world);
        let (people, tile) =
            check_source_target(world, faction, band_entity, target_band, &source, VERB)?;
        let name = source.describe(&names);
        (
            MarchTarget::Source {
                faction: people,
                source,
            },
            name,
            tile,
        )
    } else {
        let (gate, target_name) = check_target(world, faction, band_entity, target_band, VERB)?;
        (
            MarchTarget::Band(BandId(target_band)),
            target_name,
            gate.aim,
        )
    };
    let from = world
        .get::<PopulationCohort>(band_entity)
        .and_then(|cohort| tile_position(world, cohort));
    check_way(world, faction, from, None, aim)?;
    let party = {
        let mut oob = world.resource_mut::<OrderOfBattle>();
        let Some(root) = oob.root_of(faction) else {
            return Err(refused(
                kind(),
                format!("{VERB}: your people has no army root."),
            ));
        };
        let id = oob.create(faction, Some(root), UnitKind::WarParty, 0, Some(band_id));
        if let Some(unit) = oob.units.get_mut(&id) {
            unit.warriors = count;
        }
        oob.get(id)
            .cloned()
            .expect("the war party was just created")
    };
    Ok(launch_party(
        world,
        faction,
        &party,
        count,
        band_entity,
        target,
        &target_name,
        aim,
        food_turns,
        None,
    ))
}

/// A sighted enemy army resolved into a march target (`resolve_army_target`).
struct ArmyTarget {
    target: MarchTarget,
    name: String,
    tile: UVec2,
}

/// The gate every order at a sighted army shares (`unit_attack`, `war_party unit=`): the enemy must
/// not be the sender's own (`own_unit`), must be in the sender's sighted set now (`not_sighted`),
/// and becomes a `Recon` target when it is a scouting party, an `Army` target otherwise.
fn resolve_army_target(
    world: &World,
    faction: FactionId,
    enemy_unit: u64,
    verb: &str,
) -> Result<ArmyTarget, CommandRefusal> {
    let enemy_id = UnitId(enemy_unit);
    if world
        .resource::<OrderOfBattle>()
        .get(enemy_id)
        .is_some_and(|enemy| enemy.faction == faction)
    {
        return Err(refused(
            kind(),
            format!("{verb}: own_unit: unit {enemy_unit} is one of your own."),
        ));
    }
    let Some(sighted) = world
        .get_resource::<super::sighting::SightedArmies>()
        .and_then(|set| set.get(faction, enemy_id))
        .cloned()
    else {
        return Err(refused(
            kind(),
            format!("{verb}: not_sighted: unit {enemy_unit} is not in sight of your people now."),
        ));
    };
    let target = match super::sighting::recon_party_of(enemy_id) {
        Some(party) if sighted.kind == super::sighting::SightKind::Scouts => MarchTarget::Recon {
            faction: sighted.faction,
            party,
        },
        _ => match super::sighting::hq_unit_of(enemy_id) {
            Some(unit) => MarchTarget::Headquarters {
                faction: sighted.faction,
                unit,
            },
            None => MarchTarget::Army {
                faction: sighted.faction,
                unit: enemy_id,
            },
        },
    };
    Ok(ArmyTarget {
        target,
        name: sighted.name,
        tile: sighted.tile,
    })
}

/// **SEND A UNIT AT A SIGHTED ARMY** - `unit_attack <faction> <unit> <enemy_unit> [muster=<x>,<y>]`
/// (`.claude/rules/core_sim/battles.md` -> "Sighting is a decision").
///
/// The enemy unit must be in the faction's sighted set now and be another people's. A Squad at home
/// launches exactly as `unit_march` does (the same kit and food rules); a Squad or war party already
/// away is retargeted and walks on from where it stands. Nothing is changed until every refusal is
/// passed.
pub fn apply_unit_attack(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    enemy_unit: u64,
    muster: Option<(u32, u32)>,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "unit_attack";
    let found = own_unit(world, faction, unit)?;
    let muster_tile = muster_hex(world, muster, VERB)?;
    let sighted = resolve_army_target(world, faction, enemy_unit, VERB)?;
    let target = sighted.target;
    if !found.can_be_sent_at_army() {
        return Err(refused(
            kind(),
            format!("{VERB}: only a Squad or a war party can be sent."),
        ));
    }
    if found.is_away() {
        let from = find_party(world, found.id)
            .and_then(|party| world.get::<PopulationCohort>(party))
            .and_then(|cohort| tile_position(world, cohort));
        check_way(world, faction, from, muster_tile, sighted.tile)?;
        return retarget(world, &found, target, &sighted.name, muster_tile, VERB);
    }
    let (band_entity, heads) = check_launchable(world, &found, VERB)?;
    let from = launch_from(world, &found, band_entity);
    check_way(world, faction, from, muster_tile, sighted.tile)?;
    Ok(launch_party(
        world,
        faction,
        &found,
        heads,
        band_entity,
        target,
        &sighted.name,
        sighted.tile,
        None,
        muster_tile,
    ))
}

/// Point an away unit at a sighted army: it walks on from where it stands, chasing the target's
/// current tile. A unit in a fight or waiting on a victory order is refused.
fn retarget(
    world: &mut World,
    found: &super::Unit,
    target: MarchTarget,
    target_name: &str,
    muster: Option<UVec2>,
    verb: &str,
) -> Result<UnitApplied, CommandRefusal> {
    let phase = found.march.as_ref().map(|march| march.phase);
    if !phase.is_some_and(MarchPhase::can_be_retargeted) {
        return Err(refused(
            kind(),
            format!("{verb}: that unit is fighting or waiting on a victory order; it cannot be retargeted now."),
        ));
    }
    let assembling = matches!(phase, Some(MarchPhase::Assembling { .. }));
    let party_entity = find_party(world, found.id);
    if party_entity
        .and_then(|party| world.get::<PopulationCohort>(party))
        .is_some_and(|cohort| cohort.fight_pool() == 0)
    {
        return Err(refused(
            kind(),
            format!("{verb}: every soldier in that unit is wounded."),
        ));
    }
    let mut held_leftover = None;
    // A hold sent elsewhere ends here, and both peoples are told before its phase changes.
    crate::warn_soldiers::tell_hold_ended_by_order(
        world,
        found.id,
        crate::warn_soldiers::REASON_ORDERED,
        Some(&target),
    );
    if let Some(party) = party_entity {
        if let Some(mut expedition) = world.get_mut::<Expedition>(party) {
            if let ExpeditionMission::Attack {
                target: party_target,
                target_name: party_name,
                ..
            } = &mut expedition.mission
            {
                *party_target = target.clone();
                *party_name = target_name.to_string();
            }
            // An assembling unit keeps assembling: the new target is taken without restarting it.
            if !assembling {
                expedition.phase = ExpeditionPhase::Outbound;
            }
        }
        held_leftover = world
            .get::<crate::components::BandTravel>(party)
            .map(|travel| travel.progress.leftover);
        world
            .entity_mut(party)
            .remove::<crate::components::BandTravel>();
    }
    if let Some(march) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&found.id)
        .and_then(|unit| unit.march.as_mut())
    {
        // Turned aside from a camp to chase: the camp is remembered. A chase turned on another chase
        // keeps what it remembered; a new camp order replaces the old one.
        march.resume = match (&march.target, &target) {
            (_, MarchTarget::Band(_) | MarchTarget::Source { .. }) => None,
            // A unit already turned for home has no march to resume. A march on a source is
            // remembered exactly as a march on a camp is.
            (MarchTarget::Band(_) | MarchTarget::Source { .. }, _)
                if march.phase != MarchPhase::Returning =>
            {
                Some((march.target.clone(), march.target_name.clone()))
            }
            _ => march.resume.take(),
        };
        march.target = target;
        march.target_name = target_name.to_string();
        // A new order replaces the old gathering: the unit leaves its group, and joins the new
        // one when the order names a hex.
        march.muster = muster;
        march.by_report = false;
        // A fresh order keeps the travel time in hand and forgets what the old one met.
        march.progress.leftover = held_leftover.unwrap_or(march.progress.leftover);
        march.progress.met_closed.clear();
        march.crew = None;
        if !assembling {
            march.phase = MarchPhase::Marching;
        }
    }
    Ok(applied(
        world,
        found.id,
        &format!("turns to attack {target_name}"),
    ))
}

/// **Where a unit sets out from**, the one answer the launch and its food sizing share. A walking
/// unit stands where its walk has got to (the hex its row publishes); a
/// stationed unit stands at its station band's camp, not its home's. `None` for a unit at home
/// (the home band's own tile). The party still belongs to its home band: it walks home to fold back.
fn set_out_tile(world: &mut World, unit: &super::Unit) -> Option<Entity> {
    if let Some(walk) = &unit.station_walk {
        let at = walk.at;
        return world
            .resource::<crate::resources::TileRegistry>()
            .index(at.x, at.y);
    }
    unit.station
        .and_then(|station| self::band_entity(world, station))
        .and_then(|entity| world.get::<PopulationCohort>(entity))
        .map(|station| station.current_tile)
}

/// **A unit is ready to leave**: at home, a Squad with soldiers now and a live band. Returns the
/// band's entity and the soldiers it would send. Nothing is changed.
pub(crate) fn check_launchable(
    world: &mut World,
    found: &super::Unit,
    verb: &str,
) -> Result<(Entity, u32), CommandRefusal> {
    if found.is_away() {
        return Err(refused(
            kind(),
            format!("{verb}: that unit is already away."),
        ));
    }
    let heads = squad_soldiers(world, found.id);
    if heads == 0 {
        return Err(refused(
            kind(),
            format!("{verb}: that unit holds no soldiers."),
        ));
    }
    // Only the fit soldiers leave: the wounded keep their place on the home band's Warrior row and
    // in its wound ledger, and heal there.
    let fit = squad_fit_soldiers(world, found.id, found.band);
    if fit == 0 {
        return Err(refused(
            kind(),
            format!("{verb}: every soldier in that unit is wounded."),
        ));
    }
    let Some(band) = found.band else {
        return Err(refused(kind(), format!("{verb}: that unit holds no band.")));
    };
    let entity = band_entity(world, band)
        .ok_or_else(|| refused(kind(), format!("{verb}: its band is gone.")))?;
    Ok((entity, fit))
}

/// **Take a unit's party out of its band and send it** - the one launch `unit_march`, `unit_attack`
/// and `war_party` end in. A Squad's `heads` come off the band's levy row; a war party's are
/// workers, so no row changes. Every refusal has been passed; this debits the band.
#[allow(clippy::too_many_arguments)]
pub(crate) fn launch_party(
    world: &mut World,
    faction: FactionId,
    found: &super::Unit,
    heads: u32,
    band_entity: Entity,
    target: MarchTarget,
    target_name: &str,
    aim_tile: UVec2,
    food_turns: Option<u32>,
    muster: Option<UVec2>,
) -> UnitApplied {
    let target_name = target_name.to_string();
    // ---- resolved; from here the band is debited ---------------------------------------------
    let equipment = world.resource::<EquipmentConfigHandle>().get();
    let expedition_cfg = world.resource::<ExpeditionConfigHandle>().get();
    let pack = pack_of(world, faction);
    let battle = world.resource::<CombatConfigHandle>().get();
    // **A march or attack order replaces a station walk**: the walk is cancelled (the unit keeps
    // the station it set out from) and the party sets out from where the walk had got to.
    let station_tile = set_out_tile(world, found);
    if found.station_walk.is_some() {
        if let Some(unit) = world
            .resource_mut::<OrderOfBattle>()
            .units
            .get_mut(&found.id)
        {
            unit.station_walk = None;
        }
    }
    let (band_pos, cohort_template) = {
        let mut cohort = world
            .get::<PopulationCohort>(band_entity)
            .expect("the launch checked the band has people")
            .clone();
        if let Some(tile) = station_tile {
            cohort.current_tile = tile;
        }
        (tile_position(world, &cohort), cohort)
    };
    let from = band_pos.unwrap_or(aim_tile);
    let warriors = heads;
    let from_levy = found.kind != UnitKind::WarParty;
    let left_behind = if from_levy {
        squad_soldiers(world, found.id).saturating_sub(heads)
    } else {
        0
    };
    let orders = world
        .resource::<OrderOfBattle>()
        .effective_orders(found.id, &battle.battle)
        .0;

    // Detach the warriors from the band's cohort and the Warrior row.
    let party_workers = Scalar::from_u32(warriors);
    {
        let mut cohort = world
            .get_mut::<PopulationCohort>(band_entity)
            .expect("the launch checked the band has people");
        cohort.working = (cohort.working - party_workers).max(Scalar::zero());
        cohort.sync_size();
    }
    let available_after = world
        .get::<PopulationCohort>(band_entity)
        .map(|cohort| cohort.work_pool())
        .unwrap_or(0);
    if let Some(mut allocation) = world
        .get_mut::<LaborAllocation>(band_entity)
        .filter(|_| from_levy)
    {
        let row = allocation.workers_on(&LaborTarget::Warrior);
        allocation.set_assignment(
            LaborTarget::Warrior,
            row.saturating_sub(warriors),
            available_after,
            None,
        );
    }

    // The unit's requested weapons, freshest first, short stays short.
    let wanted = wanted_items(&equipment, warriors, orders.defence_share, &found.requested);
    let mut party_gear = BandEquipment::default();
    let mut weapon_units = 0u32;
    if let Some(mut gear) = world.get_mut::<BandEquipment>(band_entity) {
        for (item, count) in &wanted {
            weapon_units += gear.issue_item_to(item, *count, &mut party_gear);
        }
    }

    // A mustering unit walks camp -> muster hex -> target, at the pace its own weapons allow.
    let pace = group_pace(
        Traveller::FightingParty,
        &world.resource::<MovementConfigHandle>().get(),
        &equipment,
        Some(&party_gear),
        warriors,
    );
    let walk_turns = {
        let mut travel = TravelGrounds::in_world(world);
        let mut leg_turns = |from: UVec2, goal: Goal| {
            travel
                .turns(
                    faction,
                    Traveller::FightingParty.class(),
                    from,
                    goal,
                    pace,
                    0,
                )
                .unwrap_or(0) as f32
        };
        match muster {
            Some(hex) => leg_turns(from, Goal::Hex(hex)) + leg_turns(hex, Goal::Reach(aim_tile)),
            None => leg_turns(from, Goal::Reach(aim_tile)),
        }
    };
    // The default is the walk there and back, the turn spent assembling in camp (the party eats in
    // every phase), and the configured margin on top, so the margin is what is left on arrival home.
    // A march on a source also carries the turns it is to hold there.
    let hold_turns = if matches!(target, MarchTarget::Source { .. }) {
        battle.war.source_hold_turns
    } else {
        0.0
    };
    let wanted_turns = food_turns.map_or_else(
        || {
            2.0 * walk_turns
                + crate::war::ASSEMBLING_TURNS as f32
                + battle.war.food_margin_turns
                + hold_turns
        },
        |turns| turns as f32,
    );

    // Food, in the band's proportions, in the room the weapons leave in the one carry.
    let capacity = carry_capacity(warriors, &pack);
    let weapon_load = Scalar::from_f32(weapon_units as f32 * pack.item_carry_weight);
    let room = (capacity - weapon_load).max(Scalar::zero());
    let wanted_food = Scalar::from_f32(
        party_need_per_turn(warriors as f32, expedition_cfg.provision_upkeep_per_worker)
            * wanted_turns,
    );
    let carried_cap = if wanted_food < room {
        wanted_food
    } else {
        room
    };
    let provisions = world
        .get_mut::<PopulationCohort>(band_entity)
        .map(|mut band| band.stores.take_food_mix(carried_cap))
        .unwrap_or_default();

    // The party: the band's people, retasked.
    let mut cohort = cohort_template;
    cohort.children = Scalar::zero();
    cohort.working = party_workers;
    cohort.elders = Scalar::zero();
    cohort.stores = crate::components::LocalStore::new();
    cohort.stores.add_food_mix(&provisions);
    cohort.age_turns = 0;
    cohort.grievance = Scalar::zero();
    cohort.wounds = Default::default();
    cohort.sync_size();
    let party_band_id = world.resource_mut::<BandIdAllocator>().allocate();
    let party_name = world
        .get::<BandName>(band_entity)
        .cloned()
        .unwrap_or_else(|| BandName(String::default()));
    let (unit_kind, unit_tags) = world
        .get::<StartingUnit>(band_entity)
        .map(|u| (u.kind.clone(), u.tags.clone()))
        .unwrap_or_else(|| ("expedition".to_string(), Vec::new()));
    let none_kit = equipment
        .kit(NO_KIT_ID)
        .expect("the roster ships the item-less `none` kit");
    let provisions_total = provisions.total().to_f32();
    let mission = ExpeditionMission::Attack {
        target: target.clone(),
        unit: found.id,
        target_name: target_name.clone(),
    };
    world.spawn((
        cohort,
        party_band_id,
        party_name,
        LaborAllocation::default(),
        party_gear,
        StartingUnit::new(unit_kind, unit_tags),
        Expedition {
            home_band: band_entity,
            mission,
            // Assembling in camp: nothing moves the party until `advance_war` sets it marching.
            phase: ExpeditionPhase::AwaitingOrders,
            announced: false,
            pending_reveal: Vec::new(),
            pending_contacts: Default::default(),
            kit: none_kit,
            cargo: Default::default(),
            defection_pull: Scalar::zero(),
            station_reports: Vec::new(),
            goodwill_news: Default::default(),
            exchange_return: Default::default(),
            unpaid_return: Default::default(),
            launch_tile: band_pos,
            scout_pack: Default::default(),
            aim: None,
        },
    ));
    crate::yield_seed::restaff_and_reseed(world, band_entity);

    let tick = world.resource::<crate::resources::SimulationTick>().0;
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&found.id)
    {
        unit.sent = heads;
        unit.left_behind = left_behind;
        unit.left_home_turn = tick;
        unit.march = Some(UnitMarch {
            target: target.clone(),
            target_name: target_name.clone(),
            phase: MarchPhase::Assembling { since_turn: tick },
            resume: None,
            muster,
            by_report: false,
            progress: Default::default(),
            crew: None,
        });
    }
    let need = party_need_per_turn(warriors as f32, expedition_cfg.provision_upkeep_per_worker);
    let supply = unit_supply(provisions_total, need, weapon_units);
    let short_food = if carried_cap < wanted_food {
        format!(
            " It could carry only {:.0} turns of the {:.0} it was given room for.",
            supply.food_turns, wanted_turns
        )
    } else {
        String::new()
    };
    let object = match &target {
        MarchTarget::Band(band) if target_name.is_empty() => format!("band {}", band.0),
        MarchTarget::Army { unit, .. } if target_name.is_empty() => format!("unit {}", unit.0),
        MarchTarget::Source { .. } => format!("the {target_name}"),
        _ => target_name,
    };
    applied(
        world,
        found.id,
        &format!(
            "marches on {object} with {warriors} warriors, {weapon_units} weapons and {:.0} turns of food.{short_food}",
            supply.food_turns,
        ),
    )
}

/// **RAZE OR TAKE WHAT STANDS ON THE SOURCE A UNIT HOLDS** - `unit_source <faction> <unit> raze` /
/// `take [band=<id>]` (`docs/plan_warn_off.md` §3). Refused unless the unit is the sender's and
/// holding a source. It acts only on what the scattered people owns there (or what stands unowned),
/// never a third people's; the unit keeps holding. Both are acts against that people but not a second
/// attack: no goodwill, only a refreshed `last_attack_turn`.
pub fn apply_unit_source(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    order: &str,
    band: Option<u64>,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "unit_source";
    const ORDER_RAZE: &str = "raze";
    const ORDER_TAKE: &str = "take";
    let found = own_unit(world, faction, unit)?;
    let target = found
        .march
        .as_ref()
        .filter(|march| march.phase.is_holding_source())
        .and_then(|march| march.target.source().map(|(p, s)| (p, s.clone())));
    let Some((against, source)) = target else {
        return Err(refused(
            kind(),
            format!("{VERB}: that unit is not holding a source."),
        ));
    };
    let tick = world.resource::<crate::resources::SimulationTick>().0;
    let token = crate::warn_soldiers::source_token(&source);
    let detail = |status: &str, extra: String| {
        format!(
            "status={status} unit={unit} source={token} faction={} against={}{extra}",
            faction.0, against.0
        )
    };
    let name = crate::warn_soldiers::unit_label(world, found.id);
    let names = crate::warn_off::HerdNames::of(world);
    match order {
        ORDER_RAZE => {
            let count = crate::warn_soldiers::raze_source(world, against, &source);
            if count == 0 {
                return Err(refused(kind(), format!("{VERB}: nothing is built there.")));
            }
            world
                .resource_mut::<crate::hostility::Hostilities>()
                .touch(faction, against, tick);
            crate::warn_soldiers::file_source_lines(
                world,
                crate::resources::CommandEventKind::SourceRazed,
                faction,
                against,
                format!("{name} razed what stood on {}", source.describe(&names)),
                format!(
                    "Soldiers of Faction {} razed what stood on {}",
                    faction.0,
                    source.describe(&names)
                ),
                detail("razed", format!(" count={count}")),
            );
            Ok(applied(
                world,
                found.id,
                &format!("razes what stands on {}", source.describe(&names)),
            ))
        }
        ORDER_TAKE => {
            let chosen = match band {
                Some(id) => {
                    let ok = crate::warn_soldiers::is_resident_band_of(world, faction, BandId(id));
                    if !ok {
                        return Err(refused(
                            kind(),
                            format!("{VERB}: band {id} is not one of your bands."),
                        ));
                    }
                    Some(BandId(id))
                }
                None => None,
            };
            let crew = found.march.as_ref().and_then(|march| march.crew.clone());
            let taken = crate::warn_soldiers::take_source(
                world,
                faction,
                against,
                &source,
                chosen,
                crew.as_ref(),
            );
            if taken.transferred == 0 && taken.band.is_none() {
                return Err(refused(
                    kind(),
                    format!(
                        "{VERB}: {}.",
                        taken
                            .refusal
                            .unwrap_or_else(|| "there is nothing there to take".to_string())
                    ),
                ));
            }
            world
                .resource_mut::<crate::hostility::Hostilities>()
                .touch(faction, against, tick);
            let by = taken
                .band
                .map_or(String::new(), |b| format!(" band={}", b.0));
            crate::warn_soldiers::file_source_lines(
                world,
                crate::resources::CommandEventKind::SourceTaken,
                faction,
                against,
                format!("{name} took {}", source.describe(&names)),
                format!(
                    "Soldiers of Faction {} took {}",
                    faction.0,
                    source.describe(&names)
                ),
                detail(
                    "taken",
                    format!(" count={}{by} opened={}", taken.transferred, taken.opened),
                ),
            );
            // A take that changed hands but opened no row says why nobody is working it.
            let unworked = match (&taken.band, &taken.refusal) {
                (None, Some(reason)) => format!("; nobody is working it: {reason}"),
                _ => String::new(),
            };
            Ok(applied(
                world,
                found.id,
                &format!("takes {}{unworked}", source.describe(&names)),
            ))
        }
        other => Err(refused(
            kind(),
            format!("{VERB}: '{other}' is not raze or take."),
        )),
    }
}

/// **TURN AN AWAY UNIT HOME** - `unit_recall <faction> <unit>`. The party walks home as any
/// returning party does and folds back into its band; its survivors are the band's workers again
/// (the levy takes a Squad's back as soldiers). Refused when the unit is not the faction's or is not away.
pub fn apply_unit_recall(
    world: &mut World,
    faction: FactionId,
    unit: u64,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    if !found.is_away() {
        return Err(refused(kind(), "unit_recall: that unit is not away."));
    }
    crate::warn_soldiers::tell_hold_ended_by_order(
        world,
        found.id,
        crate::warn_soldiers::REASON_RECALLED,
        None,
    );
    send_home(world, found.id);
    Ok(applied(world, found.id, "is recalled and turns for home"))
}

/// Turn a unit's party for home, and mark the unit returning.
pub fn send_home(world: &mut World, unit: UnitId) {
    if let Some(march) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&unit)
        .and_then(|u| u.march.as_mut())
    {
        march.resume = None;
        // Turned for home: it gathers no more and leaves its muster group.
        march.muster = None;
        march.by_report = false;
    }
    if let Some(party) = find_party(world, unit) {
        if let Some(mut expedition) = world.get_mut::<Expedition>(party) {
            expedition.phase = ExpeditionPhase::Returning;
        }
        // A party already on its way home keeps the travel time it holds.
        if let Some(travel) = world.get::<crate::components::BandTravel>(party) {
            let progress = travel.progress.clone();
            if let Some(march) = world
                .resource_mut::<OrderOfBattle>()
                .units
                .get_mut(&unit)
                .and_then(|u| u.march.as_mut())
            {
                march.progress = progress;
            }
        }
        world
            .entity_mut(party)
            .remove::<crate::components::BandTravel>();
    }
    if let Some(march) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&unit)
        .and_then(|u| u.march.as_mut())
    {
        march.phase = MarchPhase::Returning;
    }
}

/// Re-sync the tree first (a hand-built world with no tree gets one); used by the war system.
pub fn sync(world: &mut World) {
    sync_order_of_battle_world(world);
}
