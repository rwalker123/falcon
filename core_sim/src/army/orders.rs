//! **The order-of-battle commands' bodies** - `unit_new`, `unit_resize`, `unit_disband`,
//! `unit_rename`, `unit_orders`, `unit_request`, `unit_move` and `unit_station`
//! (`.claude/rules/core_sim/battles.md` -> "The order of battle").
//!
//! Each body syncs the tree to the tribes first (a command issued before the turn's own sync still
//! sees the guard of a tribe that formed this turn), resolves the unit among the **commanding faction's own**
//! units, refuses on the `battle_round` feed channel and changes nothing when it refuses. The server's
//! handlers only report the refusal or write the feed line; all of them are replayable.

use std::collections::BTreeMap;

use bevy::prelude::World;

use super::system::sync_order_of_battle_world;
use super::system::{best_home, tribe_facts, BandFacts};
use super::{OrderOfBattle, Unit, UnitId, UnitKind, UnitOrders};
use crate::battle::orders::{front_word, parse_front, pursuit_of};
use crate::command_seam::CommandRefusal;
use crate::components::{BandId, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand};
use crate::equipment_config::{EquipmentConfigHandle, KitJob};
use crate::labor_commands::refused;
use crate::movement::{at_target_in, known_sealed, NO_WAY_THROUGH};
use crate::orders::FactionId;
use crate::resources::CommandEventKind;
use crate::travel::Goal;
use crate::travel::Traveller;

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

/// The Warrior (levy) row's staffed count of every resident band: its soldiers and the people of the
/// headquarters homed there.
pub fn levy_rows(world: &mut World) -> BTreeMap<BandId, u32> {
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

pub(crate) fn describe(world: &World, id: UnitId) -> String {
    crate::warn_soldiers::unit_label(world, id)
}

pub(super) fn applied(world: &World, id: UnitId, verb: &str) -> UnitApplied {
    let oob = world.resource::<OrderOfBattle>();
    UnitApplied {
        unit: id,
        band: oob.get(id).and_then(|unit| unit.band),
        summary: format!("{}: {verb}", describe(world, id)),
    }
}

/// **An away unit cannot be reorganised** - its soldiers are a party on the road.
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

/// **A new Squad's home band** under `guard`: the tribe's member with the most working-age workers.
fn home_band_for(world: &mut World, guard: &Unit) -> Option<BandId> {
    let tribe = guard.tribe?;
    let facts: Vec<BandFacts> = world
        .query_filtered::<(&BandId, &PopulationCohort), bevy::prelude::With<ResidentBand>>()
        .iter(world)
        .map(|(band, cohort)| BandFacts::of(*band, cohort))
        .collect();
    let live = facts.iter().map(|facts| (facts.band, facts)).collect();
    let registry = world.get_resource::<crate::tribe::TribeRegistry>()?;
    let tribes = tribe_facts(registry, world.get_resource::<crate::city::CityRegistry>());
    let tribe = tribes.into_iter().find(|candidate| candidate.id == tribe)?;
    best_home(&tribe, &live)
}

/// **NEW UNIT** - `unit_new <faction> <parent>`: an empty unit one size below `parent`, named
/// `<ordinal> <word>`; a new Squad is homed at the tribe's band with the most workers (a new unit
/// above Squad size holds one empty Squad, so it never stands empty). Refused on a Squad (nothing
/// is smaller), on the people's box, on a war party and on another people's unit.
pub fn apply_unit_new(
    world: &mut World,
    faction: FactionId,
    parent: u64,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, parent)?;
    if matches!(found.kind, UnitKind::Root | UnitKind::WarParty) {
        return Err(refused(
            kind(),
            "unit_new: units are made inside a guard's units, not in the people's box or a war party.",
        ));
    }
    if found.level == 0 {
        return Err(refused(
            kind(),
            "unit_new: a Squad holds soldiers, not units; there is no size below it.",
        ));
    }
    let guard = world
        .resource::<OrderOfBattle>()
        .guard_above(found.id)
        .and_then(|id| world.resource::<OrderOfBattle>().get(id).cloned())
        .ok_or_else(|| refused(kind(), "unit_new: that unit is in no guard."))?;
    let home = home_band_for(world, &guard);
    let mut oob = world.resource_mut::<OrderOfBattle>();
    let level = found.level - 1;
    let child_kind = if level == 0 {
        UnitKind::Squad
    } else {
        UnitKind::Unit
    };
    let id = oob.create(
        faction,
        Some(found.id),
        child_kind,
        level,
        if level == 0 { home } else { None },
    );
    oob.fill_chain(id, home);
    // A new Squad stands where its first soldier-holding sibling stands.
    if level == 0 {
        let sibling = oob
            .units
            .values()
            .find(|unit| unit.parent == Some(found.id) && unit.id != id && unit.holds_soldiers())
            .map(|unit| (unit.station_or_home(), unit.station_walk.clone()));
        if let Some((stands, walk)) = sibling {
            if let Some(unit) = oob.units.get_mut(&id) {
                unit.station = stands.filter(|band| Some(*band) != unit.band);
                unit.station_walk = walk;
            }
        }
    }
    Ok(applied(world, id, "raised"))
}

/// **SET A SQUAD'S SOLDIERS** - `unit_resize <faction> <squad> <soldiers>`: what the Squad asks of its
/// tribe's levy (the levy deals what the ceiling allows). Refused on anything but a Squad and on an
/// away one.
pub fn apply_unit_resize(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    soldiers: u32,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    if !found.holds_soldiers() {
        return Err(refused(
            kind(),
            "unit_resize: only a Squad holds soldiers; set the Squads under a bigger unit.",
        ));
    }
    require_at_home(&found, "unit_resize")?;
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&found.id)
    {
        unit.warriors = soldiers;
    }
    Ok(applied(
        world,
        found.id,
        &format!("asks for {soldiers} soldiers"),
    ))
}

/// **DISBAND A UNIT** - `unit_disband <faction> <unit>`: the unit and everything under it go, and
/// their soldiers go back to work. Refused on a guard, the people's box, a war party (recall it), a
/// unit that is its parent's only child, and a unit with anything away under it.
pub fn apply_unit_disband(
    world: &mut World,
    faction: FactionId,
    unit: u64,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    if matches!(
        found.kind,
        UnitKind::Root | UnitKind::Guard | UnitKind::WarParty
    ) {
        return Err(refused(
            kind(),
            "unit_disband: a guard stays while its tribe stands; a war party is recalled, not disbanded.",
        ));
    }
    let oob = world.resource::<OrderOfBattle>();
    if found
        .parent
        .is_some_and(|parent| oob.children(parent).len() <= 1)
    {
        return Err(refused(
            kind(),
            "unit_disband: that unit is its parent's only one.",
        ));
    }
    if oob
        .units
        .values()
        .any(|other| oob.is_within(other.id, found.id) && other.is_away())
    {
        return Err(refused(
            kind(),
            "unit_disband: that unit is away; recall it first.",
        ));
    }
    let summary = applied(world, found.id, "disbanded");
    world
        .resource_mut::<OrderOfBattle>()
        .remove_subtree(found.id);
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

/// **RENAME A UNIT** - `unit_rename <faction> <unit> <name>`: any unit; an empty
/// name clears it back to the derived one.
pub fn apply_unit_rename(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    name: &str,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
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
/// Squads only; the item must be one warriors may wield.
pub fn apply_unit_request(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    item: &str,
    count: Option<u32>,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    if !found.holds_soldiers() {
        return Err(refused(kind(), "Only a Squad holds its own request."));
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

/// **MOVE A UNIT UNDER ANOTHER** - `unit_move <faction> <unit> <new_parent>`: to a unit one size up in
/// the same guard, never under its own descendant, never leaving its old parent empty.
pub fn apply_unit_move(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    new_parent: u64,
) -> Result<UnitApplied, CommandRefusal> {
    let found = own_unit(world, faction, unit)?;
    if matches!(
        found.kind,
        UnitKind::Root | UnitKind::Guard | UnitKind::WarParty
    ) {
        return Err(refused(kind(), "unit_move: that unit cannot be moved."));
    }
    require_at_home(&found, "unit_move")?;
    let target = own_unit(world, faction, new_parent)?;
    let oob = world.resource::<OrderOfBattle>();
    if matches!(target.kind, UnitKind::Root | UnitKind::WarParty)
        || target.level != found.level + 1
        || oob.guard_above(target.id) != oob.guard_above(found.id)
    {
        return Err(refused(
            kind(),
            "unit_move: a unit moves under a unit one size up in the same guard.",
        ));
    }
    if oob.is_within(target.id, found.id) {
        return Err(refused(kind(), "A unit cannot be moved under itself."));
    }
    if found
        .parent
        .is_some_and(|old| old != target.id && oob.children(old).len() <= 1)
    {
        return Err(refused(
            kind(),
            "unit_move: that unit is its parent's only one.",
        ));
    }
    if let Some(unit) = world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&found.id)
    {
        unit.parent = Some(target.id);
    }
    Ok(applied(world, found.id, "moved"))
}

/// The wire word of a unit's front order (re-exported for the snapshot).
pub fn front_word_of(order: crate::battle::FrontOrder) -> &'static str {
    front_word(order)
}

/// **STATION A UNIT** - `unit_station <faction> <unit> <band>`: every soldier-holding unit at or under
/// `unit` walks to `band`'s camp and defends it; the band it was raised from keeps paying and
/// feeding it. `unit` may be a Squad, a size-0 guard or any container in a guard. Refused for the
/// root, a war party, a unit in no guard, a container with no soldiers' unit under it, an away unit
/// (or a container with one under it), and a band that is not a member of the guard's tribe.
///
/// Per soldier-holding unit: already standing at `band`, or already walking to it, is unchanged; a
/// unit standing on that camp's hex lands at once; otherwise it walks there from where it is.
pub fn apply_unit_station(
    world: &mut World,
    faction: FactionId,
    unit: u64,
    band: u64,
) -> Result<UnitApplied, CommandRefusal> {
    const VERB: &str = "unit_station";
    let found = own_unit(world, faction, unit)?;
    if matches!(found.kind, UnitKind::Root | UnitKind::WarParty) {
        return Err(refused(
            kind(),
            format!(
                "{VERB}: only a guard's units garrison a camp, not the people's box or a war party."
            ),
        ));
    }
    let (guard_tribe, soldiers) = {
        let oob = world.resource::<OrderOfBattle>();
        let tribe = oob
            .guard_above(found.id)
            .and_then(|guard| oob.get(guard))
            .and_then(|guard| guard.tribe);
        (tribe, oob.soldier_units_under(found.id))
    };
    let Some(tribe_id) = guard_tribe else {
        return Err(refused(
            kind(),
            format!("{VERB}: that unit is in no guard."),
        ));
    };
    if soldiers.is_empty() {
        return Err(refused(
            kind(),
            format!("{VERB}: no Squad under that unit holds soldiers."),
        ));
    }
    {
        let oob = world.resource::<OrderOfBattle>();
        if soldiers
            .iter()
            .any(|id| oob.get(*id).is_some_and(Unit::is_away))
        {
            return Err(refused(
                kind(),
                format!("{VERB}: that unit is away; recall it first."),
            ));
        }
    }
    let target = BandId(band);
    let (tribe_name, is_member) = world
        .get_resource::<crate::tribe::TribeRegistry>()
        .and_then(|registry| registry.get(tribe_id))
        .map(|tribe| (tribe.name.clone(), tribe.members.contains(&target)))
        .unwrap_or_default();
    if !is_member {
        let name = world
            .iter_entities()
            .find(|entity| world.get::<BandId>(entity.id()) == Some(&target))
            .and_then(|entity| world.get::<crate::components::BandName>(entity.id()))
            .map_or_else(|| crate::band_label(target), |name| name.0.clone());
        return Err(refused(
            kind(),
            format!("{VERB}: {name} is not a band of {tribe_name}."),
        ));
    }
    let plan = super::StationPlan::of_world(world);
    let Some(&target_tile) = plan.tiles.get(&target) else {
        return Err(refused(kind(), format!("{VERB}: that camp is gone.")));
    };
    // Refused before anything changes when any of them is known to have no way there.
    for id in &soldiers {
        let oob = world.resource::<OrderOfBattle>();
        let Some(squad) = oob.get(*id) else {
            continue;
        };
        let Some(at) = plan.stands_on(squad) else {
            continue;
        };
        if known_sealed(
            world,
            faction,
            Traveller::StationedUnit,
            at,
            Goal::Reach(target_tile),
        ) {
            return Err(refused(kind(), NO_WAY_THROUGH.to_string()));
        }
    }
    // Which of them already stand at the camp, on it or on the shore beside it.
    let there: std::collections::BTreeSet<UnitId> = {
        let oob = world.resource::<OrderOfBattle>();
        soldiers
            .iter()
            .filter(|id| {
                oob.get(**id)
                    .and_then(|squad| plan.stands_on(squad))
                    .is_some_and(|at| {
                        at_target_in(world, faction, Traveller::StationedUnit, at, target_tile)
                    })
            })
            .copied()
            .collect()
    };
    let mut oob = world.resource_mut::<OrderOfBattle>();
    for id in soldiers {
        let Some(squad) = oob.units.get_mut(&id) else {
            continue;
        };
        let Some(home) = squad.band else { continue };
        let from = squad.station_or_home().unwrap_or(home);
        if squad.station_walk.is_none() && from == target {
            continue;
        }
        if squad
            .station_walk
            .as_ref()
            .is_some_and(|walk| walk.to == target)
        {
            continue;
        }
        let Some(at) = plan.stands_on(squad) else {
            continue;
        };
        if there.contains(&id) {
            squad.station = (target != home).then_some(target);
            squad.station_walk = None;
        } else {
            // A new order keeps the travel time in hand and forgets what the old walk met.
            let mut progress = crate::travel::TravelProgress::default();
            let walking = squad.station_walk.take();
            progress.leftover = walking.as_ref().map_or(0, |walk| walk.progress.leftover);
            let mut walk = super::StationWalk::new(from, target, at, progress);
            walk.moved_turn = walking.and_then(|walk| walk.moved_turn);
            squad.station_walk = Some(walk);
        }
    }
    Ok(applied(world, found.id, "stationed"))
}
