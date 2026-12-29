//! **Muster points and the muster group** (`docs/plan_battles.md` -> "Decided: sending several units,
//! and muster points (#987)"; `.claude/rules/core_sim/battles.md` -> "Muster points").
//!
//! A **muster point** is a hex a people names and keeps in a list, saved with the order of battle
//! ([`OrderOfBattle::muster`]). The four verbs here edit that list. **The order carries the hex, not
//! the point**: `unit_attack ... muster=<x>,<y>` stores the hex on the unit's march
//! ([`super::UnitMarch::muster`]), so removing or renaming a point changes no order already given.
//!
//! A **muster group** is every unit of one people whose order has the same hex and the same target.
//! [`group_of`] names it; `war::release_musters` lets it set off once every member stands on the hex.

use bevy::math::UVec2;
use bevy::prelude::World;
use serde::{Deserialize, Serialize};

use super::orders::{kind, UnitApplied};
use super::system::sync_order_of_battle_world;
use super::{MarchPhase, OrderOfBattle, UnitId};
use crate::command_seam::CommandRefusal;
use crate::components::Tile;
use crate::labor_commands::refused;
use crate::orders::FactionId;
use crate::resources::SimulationConfig;

/// **One muster point**: a named hex. `id` is faction-unique and never reused.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MusterPoint {
    pub id: u32,
    pub name: String,
    pub tile: UVec2,
}

/// **One people's muster points** and the one it starts the send bar on. Empty by default: with no
/// default, mustering is off.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct MusterBook {
    /// The last id handed out. Ids count up from 1 and are never reused, so a removed point's id can
    /// never name a later one.
    pub last_id: u32,
    /// The points, in id order.
    pub points: Vec<MusterPoint>,
    /// The point the send bar starts on, when the player set one.
    pub default: Option<u32>,
}

impl MusterBook {
    /// The point `id`, if the people has one.
    pub fn get(&self, id: u32) -> Option<&MusterPoint> {
        self.points.iter().find(|point| point.id == id)
    }

    /// Whether `id` is the default point.
    pub fn is_default(&self, id: u32) -> bool {
        self.default == Some(id)
    }
}

/// **The units of `unit`'s muster group**, itself included, in id order: every unit of the same people
/// whose march has the same muster hex and the same target and has not been turned home. Empty when
/// the unit is not mustering. A unit whose order changes (a recall, a new order) or that is destroyed
/// has no muster, so it is in no group.
pub fn group_of(oob: &OrderOfBattle, unit: UnitId) -> Vec<UnitId> {
    let Some(unit) = oob.units.get(&unit) else {
        return Vec::new();
    };
    let Some(mine) = unit.march.as_ref().filter(|march| gathering(march)) else {
        return Vec::new();
    };
    oob.units
        .values()
        .filter(|other| {
            other.faction == unit.faction
                && other.march.as_ref().is_some_and(|march| {
                    gathering(march) && march.muster == mine.muster && march.target == mine.target
                })
        })
        .map(|other| other.id)
        .collect()
}

/// Whether a march is still gathering: it has a muster hex and has not been turned for home.
fn gathering(march: &super::UnitMarch) -> bool {
    march.muster.is_some() && march.phase != MarchPhase::Returning
}

/// **Every muster group of the world**, each as `(hex, members)`, in the order of its lowest unit id.
pub fn groups(oob: &OrderOfBattle) -> Vec<(UVec2, Vec<UnitId>)> {
    let mut seen: std::collections::BTreeSet<UnitId> = std::collections::BTreeSet::new();
    let mut out = Vec::new();
    for id in oob.units.keys() {
        if seen.contains(id) {
            continue;
        }
        let members = group_of(oob, *id);
        let Some(hex) = oob
            .units
            .get(id)
            .and_then(|unit| unit.march.as_ref())
            .and_then(|march| march.muster)
        else {
            continue;
        };
        if members.is_empty() {
            continue;
        }
        seen.extend(members.iter().copied());
        out.push((hex, members));
    }
    out
}

/// **Where each away unit's party stands**, for the units asked about.
pub fn party_tiles(world: &mut World) -> std::collections::BTreeMap<UnitId, UVec2> {
    let mut query = world.query::<(
        &crate::components::Expedition,
        &crate::components::PopulationCohort,
    )>();
    let mut tiles = std::collections::BTreeMap::new();
    for (expedition, cohort) in query.iter(world) {
        if let crate::components::ExpeditionMission::Attack { unit, .. } = &expedition.mission {
            if let Some(tile) = world.get::<Tile>(cohort.current_tile) {
                tiles.insert(*unit, tile.position);
            }
        }
    }
    tiles
}

/// The root unit a muster verb's feed line is filed under, after a sync.
fn root_unit(world: &mut World, faction: FactionId, verb: &str) -> Result<UnitId, CommandRefusal> {
    sync_order_of_battle_world(world);
    world
        .resource::<OrderOfBattle>()
        .root_of(faction)
        .ok_or_else(|| refused(kind(), format!("{verb}: your people has no army yet.")))
}

fn feed(world: &World, root: UnitId, summary: String) -> UnitApplied {
    UnitApplied {
        unit: root,
        band: world
            .resource::<OrderOfBattle>()
            .get(root)
            .and_then(|unit| unit.band),
        summary,
    }
}

/// Trim a muster point's name and refuse a blank or over-long one.
fn checked_name(world: &World, name: &str, verb: &str) -> Result<String, CommandRefusal> {
    let name = name.trim();
    let max = world
        .get_resource::<crate::army_config::ArmyConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_default()
        .muster_name_max_chars as usize;
    if name.is_empty() {
        return Err(refused(
            kind(),
            format!("{verb}: a muster point needs a name."),
        ));
    }
    if name.chars().count() > max {
        return Err(refused(
            kind(),
            format!("{verb}: a muster point's name is at most {max} characters."),
        ));
    }
    Ok(name.to_string())
}

/// **ADD A MUSTER POINT** - `muster_add <faction> <x> <y> <name...>`. Refused for a hex off the map,
/// a blank or over-long name, and a people already at its cap.
pub fn apply_muster_add(
    world: &mut World,
    faction: FactionId,
    x: u32,
    y: u32,
    name: &str,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "muster_add";
    let root = root_unit(world, faction, VERB)?;
    let name = checked_name(world, name, VERB)?;
    let grid = world.resource::<SimulationConfig>().grid_size;
    if x >= grid.x || y >= grid.y {
        return Err(refused(
            kind(),
            format!("{VERB}: ({x}, {y}) is off the map."),
        ));
    }
    let max = world
        .get_resource::<crate::army_config::ArmyConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_default()
        .muster_points_max as usize;
    let mut oob = world.resource_mut::<OrderOfBattle>();
    let book = oob.muster.entry(faction).or_default();
    if book.points.len() >= max {
        return Err(refused(
            kind(),
            format!("{VERB}: your people keeps at most {max} muster points; remove one first."),
        ));
    }
    book.last_id += 1;
    let id = book.last_id;
    book.points.push(MusterPoint {
        id,
        name: name.clone(),
        tile: UVec2::new(x, y),
    });
    Ok(feed(
        world,
        root,
        format!("muster point {name} added at ({x}, {y})"),
    ))
}

/// **RENAME A MUSTER POINT** - `muster_rename <faction> <id> <name...>`. An order already given keeps
/// its hex.
pub fn apply_muster_rename(
    world: &mut World,
    faction: FactionId,
    id: u32,
    name: &str,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "muster_rename";
    let root = root_unit(world, faction, VERB)?;
    let name = checked_name(world, name, VERB)?;
    let mut oob = world.resource_mut::<OrderOfBattle>();
    let Some(point) = oob
        .muster
        .get_mut(&faction)
        .and_then(|book| book.points.iter_mut().find(|point| point.id == id))
    else {
        return Err(no_such_point(VERB, id));
    };
    point.name = name.clone();
    Ok(feed(
        world,
        root,
        format!("muster point {id} renamed {name}"),
    ))
}

/// **REMOVE A MUSTER POINT** - `muster_remove <faction> <id>`. Removing the default clears the
/// default; an order already given keeps its hex.
pub fn apply_muster_remove(
    world: &mut World,
    faction: FactionId,
    id: u32,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "muster_remove";
    let root = root_unit(world, faction, VERB)?;
    let mut oob = world.resource_mut::<OrderOfBattle>();
    let Some(book) = oob.muster.get_mut(&faction) else {
        return Err(no_such_point(VERB, id));
    };
    let Some(at) = book.points.iter().position(|point| point.id == id) else {
        return Err(no_such_point(VERB, id));
    };
    let gone = book.points.remove(at);
    if book.default == Some(id) {
        book.default = None;
    }
    Ok(feed(
        world,
        root,
        format!("muster point {} removed", gone.name),
    ))
}

/// **SET OR CLEAR THE DEFAULT MUSTER POINT** - `muster_default <faction> <id|none>`.
pub fn apply_muster_default(
    world: &mut World,
    faction: FactionId,
    id: Option<u32>,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "muster_default";
    let root = root_unit(world, faction, VERB)?;
    let mut oob = world.resource_mut::<OrderOfBattle>();
    if let Some(id) = id {
        if oob
            .muster
            .get(&faction)
            .and_then(|book| book.get(id))
            .is_none()
        {
            return Err(no_such_point(VERB, id));
        }
    }
    oob.muster.entry(faction).or_default().default = id;
    let summary = match id {
        Some(id) => format!("muster point {id} is now the default"),
        None => "no default muster point".to_string(),
    };
    Ok(feed(world, root, summary))
}

fn no_such_point(verb: &str, id: u32) -> CommandRefusal {
    refused(
        kind(),
        format!("{verb}: your people has no muster point {id}."),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::army::{MarchTarget, Unit, UnitKind, UnitMarch};
    use crate::tribe::TribeId;

    const PEOPLE: FactionId = FactionId(0);
    const OTHER_PEOPLE: FactionId = FactionId(1);
    const HEX: UVec2 = UVec2::new(4, 4);
    const OTHER_HEX: UVec2 = UVec2::new(5, 4);
    const ENEMY: u64 = 90;
    const OTHER_ENEMY: u64 = 91;

    fn unit(id: u64, faction: FactionId, hex: Option<UVec2>, enemy: u64) -> Unit {
        Unit {
            id: UnitId(id),
            faction,
            parent: None,
            kind: UnitKind::Squad,
            level: 0,
            band: None,
            tribe: None::<TribeId>,
            title: String::new(),
            city: false,
            name: None,
            warriors: 0,
            sent: 0,
            orders: None,
            requested: Default::default(),
            march: Some(UnitMarch {
                target: MarchTarget::Army {
                    faction: OTHER_PEOPLE,
                    unit: UnitId(enemy),
                },
                target_name: String::new(),
                phase: MarchPhase::Marching,
                resume: None,
                muster: hex,
                by_report: false,
                progress: Default::default(),
                crew: None,
            }),
            last_battle: None,
            left_home_turn: 0,
            station: None,
            station_walk: None,
            headquarters: None,
            military_points: 0.0,
            deeds: Default::default(),
            military_leaders: 0,
            left_behind: 0,
            lost_leader: false,
        }
    }

    fn tree(units: Vec<Unit>) -> OrderOfBattle {
        let mut oob = OrderOfBattle::default();
        for unit in units {
            oob.units.insert(unit.id, unit);
        }
        oob
    }

    #[test]
    fn a_group_is_the_units_with_the_same_hex_and_the_same_target() {
        let oob = tree(vec![
            unit(1, PEOPLE, Some(HEX), ENEMY),
            unit(2, PEOPLE, Some(HEX), ENEMY),
            unit(3, PEOPLE, Some(OTHER_HEX), ENEMY),
            unit(4, PEOPLE, Some(HEX), OTHER_ENEMY),
            unit(5, PEOPLE, None, ENEMY),
        ]);
        assert_eq!(group_of(&oob, UnitId(1)), vec![UnitId(1), UnitId(2)]);
        assert_eq!(group_of(&oob, UnitId(3)), vec![UnitId(3)]);
        assert!(group_of(&oob, UnitId(5)).is_empty(), "no muster, no group");
        assert_eq!(groups(&oob).len(), 3);
    }

    #[test]
    fn a_unit_turned_home_leaves_its_group() {
        let mut oob = tree(vec![
            unit(1, PEOPLE, Some(HEX), ENEMY),
            unit(2, PEOPLE, Some(HEX), ENEMY),
        ]);
        oob.units
            .get_mut(&UnitId(2))
            .unwrap()
            .march
            .as_mut()
            .unwrap()
            .phase = MarchPhase::Returning;
        assert_eq!(group_of(&oob, UnitId(1)), vec![UnitId(1)]);
    }
}
