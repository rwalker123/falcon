//! **The order-of-battle commands' bodies** - `unit_draft`, `unit_resize`, `unit_disband`,
//! `unit_rename`, `unit_orders`, `unit_request` and `unit_move`
//! (`.claude/rules/core_sim/battles.md` -> "The order of battle").
//!
//! Each body syncs the tree to the bands first (a command issued before the turn's own sync still
//! sees units for the bands it names), resolves the unit among the **commanding faction's own**
//! units, refuses on the `battle_round` feed channel and changes nothing when it refuses. The server's
//! handlers only report the refusal or write the feed line; all of them are replayable.

use std::collections::BTreeMap;

use bevy::prelude::World;

use super::system::sync_order_of_battle_world;
use super::{OrderOfBattle, Unit, UnitId, UnitKind, UnitOrders};
use crate::battle::orders::{front_word, parse_front, pursuit_of};
use crate::command_seam::CommandRefusal;
use crate::components::{BandId, LaborAllocation, LaborTarget, ResidentBand};
use crate::equipment_config::{EquipmentConfigHandle, KitJob};
use crate::labor_commands::{refused, select_starting_band};
use crate::leader_names::{LeaderNameCatalog, LeaderNameCatalogHandle};
use crate::orders::FactionId;
use crate::resources::{CommandEventKind, SimulationConfig};

/// The longest a player-given unit name may be, in characters.
pub const MAX_UNIT_NAME_CHARS: usize = 40;

/// What a unit command leaves for the caller's feed line.
#[derive(Debug, Clone, PartialEq)]
pub struct UnitApplied {
    /// The unit the command acted on (the new unit for a draft).
    pub unit: UnitId,
    pub band: Option<BandId>,
    /// The feed line's text.
    pub summary: String,
}

pub(super) fn kind() -> CommandEventKind {
    CommandEventKind::BattleRound
}

/// The Warrior row's count of every resident band.
pub fn band_warriors(world: &mut World) -> BTreeMap<BandId, u32> {
    world
        .query_filtered::<(&BandId, &LaborAllocation), bevy::prelude::With<ResidentBand>>()
        .iter(world)
        .map(|(band, allocation)| (*band, allocation.workers_on(&LaborTarget::Warrior)))
        .collect()
}

pub(super) fn battle_config(world: &World) -> crate::combat_config::BattleConfig {
    world
        .resource::<crate::combat_config::CombatConfigHandle>()
        .get()
        .battle
        .clone()
}

/// **Sync, then find `unit` among `faction`'s own units.**
pub(super) fn own_unit(
    world: &mut World,
    faction: FactionId,
    unit: u64,
) -> Result<Unit, CommandRefusal> {
    sync_order_of_battle_world(world);
    world
        .resource::<OrderOfBattle>()
        .get(UnitId(unit))
        .filter(|found| found.faction == faction)
        .cloned()
        .ok_or_else(|| refused(kind(), format!("Unit {unit} is not a unit of your army.")))
}

fn describe(world: &World, id: UnitId) -> String {
    let oob = world.resource::<OrderOfBattle>();
    let army = world
        .get_resource::<crate::army_config::ArmyConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_default();
    let bands = world
        .iter_entities()
        .filter_map(|entity| {
            let band = world.get::<BandId>(entity.id())?;
            let name = world.get::<crate::components::BandName>(entity.id())?;
            Some((*band, name.0.clone()))
        })
        .collect();
    let names = super::ArmyNames::new(
        &army,
        world.get_resource::<crate::faction_names::FactionNames>(),
        bands,
    );
    oob.unit_name(id, &names)
}

pub(super) fn applied(world: &World, id: UnitId, verb: &str) -> UnitApplied {
    let oob = world.resource::<OrderOfBattle>();
    UnitApplied {
        unit: id,
        band: oob.get(id).and_then(|unit| unit.band),
        summary: format!("{}: {verb}", describe(world, id)),
    }
}

fn leaders(world: &World) -> (std::sync::Arc<LeaderNameCatalog>, u64) {
    let catalog = world
        .get_resource::<LeaderNameCatalogHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(LeaderNameCatalog::builtin);
    let seed = world
        .get_resource::<SimulationConfig>()
        .map_or(0, |config| config.map_seed);
    (catalog, seed)
}

fn require_drafted(unit: &Unit, verb: &str) -> Result<(), CommandRefusal> {
    if unit.kind == UnitKind::Drafted {
        Ok(())
    } else {
        Err(refused(
            kind(),
            format!("{verb} works on a drafted unit; the army, a band's unit and its home guard are made by the bands themselves."),
        ))
    }
}

/// **An away unit cannot be reorganised** - its warriors are a party on the road.
fn require_at_home(unit: &Unit, verb: &str) -> Result<(), CommandRefusal> {
    if unit.is_away() {
        Err(refused(
            kind(),
            format!("{verb}: that unit is away; recall it first."),
        ))
    } else {
        Ok(())
    }
}

/// **DRAFT A UNIT** - `unit_draft <faction> <band> <warriors> [name=<text>]`: `warriors` of the
/// band's home guard become a Drafted unit under the band's unit. Refused when the band is not the
/// faction's, `warriors` is 0 or more than the home guard holds.
pub fn apply_unit_draft(
    world: &mut World,
    faction: FactionId,
    band: u64,
    warriors: u32,
    name: Option<&str>,
) -> Result<UnitApplied, CommandRefusal> {
    if warriors == 0 {
        return Err(refused(kind(), "A unit needs at least one warrior."));
    }
    let name = clean_name(name)?;
    let selected = select_starting_band(world, faction, Some(band), "unit_draft")
        .map_err(|reason| refused(kind(), reason))?;
    let Some(band_id) = selected.id else {
        return Err(refused(
            kind(),
            format!("{} has no camp id.", selected.label),
        ));
    };
    sync_order_of_battle_world(world);
    let held = band_warriors(world);
    let (catalog, seed) = leaders(world);
    let mut oob = world.resource_mut::<OrderOfBattle>();
    let home = oob.home_warriors(band_id, &held);
    if warriors > home {
        return Err(refused(
            kind(),
            format!(
                "{} has {home} warriors in its home guard; {warriors} cannot be drafted.",
                selected.label
            ),
        ));
    }
    let Some(band_unit) = oob.band_unit(band_id, UnitKind::Band) else {
        return Err(refused(
            kind(),
            format!("{} has no unit in the army.", selected.label),
        ));
    };
    let id = oob.create(
        faction,
        Some(band_unit),
        UnitKind::Drafted,
        Some(band_id),
        &|unit| catalog.name_for_unit(seed, unit),
    );
    if let Some(unit) = oob.units.get_mut(&id) {
        unit.warriors = warriors;
        unit.name = name;
    }
    Ok(applied(
        world,
        id,
        &format!("drafted with {warriors} warriors"),
    ))
}

/// **RESIZE A DRAFTED UNIT** - `unit_resize <faction> <unit> <warriors>`: the home guard gives or takes
/// the difference. Refused past what home holds, or at 0 (that is `unit_disband`).
pub fn apply_unit_resize(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    warriors: u32,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    require_drafted(&found, "unit_resize")?;
    require_at_home(&found, "unit_resize")?;
    if warriors == 0 {
        return Err(refused(
            kind(),
            "A unit of 0 warriors is no unit; use unit_disband.",
        ));
    }
    let Some(band) = found.band else {
        return Err(refused(kind(), "That unit holds no band."));
    };
    let held = band_warriors(world);
    let mut oob = world.resource_mut::<OrderOfBattle>();
    let home = oob.home_warriors(band, &held);
    if warriors > found.warriors && warriors - found.warriors > home {
        return Err(refused(
            kind(),
            format!(
                "The home guard holds {home} warriors; the unit cannot grow from {} to {warriors}.",
                found.warriors
            ),
        ));
    }
    if let Some(unit) = oob.units.get_mut(&found.id) {
        unit.warriors = warriors;
    }
    Ok(applied(
        world,
        found.id,
        &format!("resized to {warriors} warriors"),
    ))
}

/// **DISBAND A DRAFTED UNIT** - `unit_disband <faction> <unit>`: its warriors return to the home
/// guard and its drafted units move up to its parent.
pub fn apply_unit_disband(
    world: &mut World,
    faction: FactionId,
    unit: u64,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    require_drafted(&found, "unit_disband")?;
    require_at_home(&found, "unit_disband")?;
    let summary = applied(world, found.id, "disbanded");
    world
        .resource_mut::<OrderOfBattle>()
        .remove_drafted(found.id);
    Ok(summary)
}

fn clean_name(name: Option<&str>) -> Result<Option<String>, CommandRefusal> {
    let Some(name) = name else {
        return Ok(None);
    };
    let name = name.trim();
    if name.chars().count() > MAX_UNIT_NAME_CHARS {
        return Err(refused(
            kind(),
            format!("A unit's name is at most {MAX_UNIT_NAME_CHARS} characters."),
        ));
    }
    Ok((!name.is_empty()).then(|| name.to_string()))
}

/// **RENAME A UNIT** - `unit_rename <faction> <unit> <name>`: any unit but the home guard; an empty
/// name clears it back to the derived one.
pub fn apply_unit_rename(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    name: &str,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    if found.kind == UnitKind::Home {
        return Err(refused(kind(), "The home guard keeps its name."));
    }
    let name = clean_name(Some(name))?;
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&found.id)
    {
        unit.name = name;
    }
    Ok(applied(world, found.id, "renamed"))
}

/// **GIVE A UNIT ORDERS, OR TAKE THEM BACK** -
/// `unit_orders <faction> <unit> (follow | [defence=<0..1>] [front=...] [pursue=on|off])`.
/// Any setting gives the unit its own set, starting from the one it follows now; `follow` drops it
/// (refused on the root, which has nobody to follow).
pub fn apply_unit_orders(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    follow: bool,
    defence_share: Option<f32>,
    front: Option<&str>,
    pursue: Option<bool>,
) -> Result<UnitApplied, CommandRefusal> {
    let any_setting = defence_share.is_some() || front.is_some() || pursue.is_some();
    if follow && any_setting {
        return Err(refused(
            kind(),
            "unit_orders either follows or sets orders, not both.",
        ));
    }
    if !follow && !any_setting {
        return Err(refused(
            kind(),
            "unit_orders names nothing to set (follow, defence, front or pursue).",
        ));
    }
    let front = match front {
        None => None,
        Some(word) => Some(
            parse_front(word)
                .ok_or_else(|| refused(kind(), format!("'{word}' is not a front order.")))?,
        ),
    };
    if let Some(share) = defence_share {
        if !share.is_finite() || !(0.0..=1.0).contains(&share) {
            return Err(refused(
                kind(),
                format!("The defence share is {share}; it must be between 0 and 1."),
            ));
        }
    }
    let found = own_unit(world, faction, unit)?;
    let battle = battle_config(world);
    let mut oob = world.resource_mut::<OrderOfBattle>();
    if follow {
        if found.parent.is_none() {
            return Err(refused(
                kind(),
                "The army's root has nobody above it to follow.",
            ));
        }
        if let Some(unit) = oob.units.get_mut(&found.id) {
            unit.orders = None;
        }
    } else {
        let mut set = oob.effective_orders(found.id, &battle).0;
        write_orders(&mut set, defence_share, front, pursue);
        if let Some(unit) = oob.units.get_mut(&found.id) {
            unit.orders = Some(set);
        }
    }
    Ok(applied(
        world,
        found.id,
        if follow {
            "follows its leader's orders"
        } else {
            "has its own orders"
        },
    ))
}

/// Overlay the named settings on a set.
pub fn write_orders(
    set: &mut UnitOrders,
    defence_share: Option<f32>,
    front: Option<crate::battle::FrontOrder>,
    pursue: Option<bool>,
) {
    if let Some(share) = defence_share {
        set.defence_share = share;
    }
    if let Some(front) = front {
        set.front = front;
    }
    if let Some(on) = pursue {
        set.pursue = pursuit_of(on);
    }
}

/// **SET OR CLEAR ONE ITEM OF A UNIT'S REQUEST** - `unit_request <faction> <unit> <item> (<count>|default)`.
/// Home and Drafted units only; the item must be one warriors may wield.
pub fn apply_unit_request(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    item: &str,
    count: Option<u32>,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    if !matches!(found.kind, UnitKind::Home | UnitKind::Drafted) {
        return Err(refused(
            kind(),
            "Only a drafted unit or a home guard holds its own request.",
        ));
    }
    require_at_home(&found, "unit_request")?;
    let equipment = world
        .get_resource::<EquipmentConfigHandle>()
        .map(|handle| handle.get())
        .unwrap_or_else(crate::equipment_config::EquipmentConfig::builtin);
    if equipment.item(item).is_none() {
        return Err(refused(kind(), format!("'{item}' is not an item.")));
    }
    if !equipment.weapons_for(KitJob::Warrior).contains(&item) {
        return Err(refused(kind(), format!("Warriors cannot wield '{item}'.")));
    }
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&found.id)
    {
        match count {
            Some(count) => {
                unit.requested.insert(item.to_string(), count);
            }
            None => {
                unit.requested.remove(item);
            }
        }
    }
    Ok(applied(
        world,
        found.id,
        &match count {
            Some(count) => format!("asks for {count} {item}"),
            None => format!("asks for the default {item}"),
        },
    ))
}

/// **MOVE A DRAFTED UNIT UNDER ANOTHER LEADER** - `unit_move <faction> <unit> <new_parent>`: another
/// drafted unit of the same band, or the band's own unit; never under its own descendant.
pub fn apply_unit_move(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    new_parent: u64,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    require_drafted(&found, "unit_move")?;
    require_at_home(&found, "unit_move")?;
    let target = own_unit(world, faction, new_parent)?;
    if !matches!(target.kind, UnitKind::Drafted | UnitKind::Band) || target.band != found.band {
        return Err(refused(
            kind(),
            "A unit moves under another drafted unit or the band's own unit, in the same band.",
        ));
    }
    let mut oob = world.resource_mut::<OrderOfBattle>();
    if oob.is_within(target.id, found.id) {
        return Err(refused(kind(), "A unit cannot be moved under itself."));
    }
    if let Some(unit) = oob.units.get_mut(&found.id) {
        unit.parent = Some(target.id);
    }
    Ok(applied(world, found.id, "moved"))
}

/// The wire word of a unit's front order (re-exported for the snapshot).
pub fn front_word_of(order: crate::battle::FrontOrder) -> &'static str {
    front_word(order)
}
