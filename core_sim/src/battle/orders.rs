//! **The two battle commands' bodies** — `warrior_settings` and `battle_order`
//! (`.claude/rules/core_sim/battles.md` → "The commands").
//!
//! Both resolve the band among the faction's own resident bands (the `labor_commands` pattern), report a
//! refusal on the [`CommandEventKind::BattleRound`] channel, and return what the caller needs to
//! write the feed line. The words they take are the wire's: `snapshot/battles.rs` writes the same
//! tokens back out.

use bevy::prelude::World;

use super::{Battles, FrontOrder, GroupKind, GroupOrder, Pursuit};
use crate::command_seam::CommandRefusal;
use crate::labor_commands::{refused, select_starting_band};
use crate::orders::FactionId;
use crate::resources::CommandEventKind;
use crate::LaborAllocation;

/// The wire word for [`FrontOrder::StrikeHard`].
pub const FRONT_STRIKE_HARD: &str = "strike_hard";
/// The wire word for [`FrontOrder::WearThemDown`].
pub const FRONT_WEAR_DOWN: &str = "wear_down";
/// The wire word for [`GroupKind::Army`].
const GROUP_ARMY: &str = "army";
/// The wire word for [`GroupKind::Militia`].
const GROUP_MILITIA: &str = "militia";
/// The wire word for [`GroupOrder::Hold`].
const ORDER_HOLD: &str = "hold";
/// The wire word for [`GroupOrder::Regroup`].
const ORDER_REGROUP: &str = "regroup";
/// The wire word for [`GroupOrder::Retreat`].
const ORDER_RETREAT: &str = "retreat";

/// What a `warrior_settings` leaves for the caller's feed line.
#[derive(Debug, Clone, PartialEq)]
pub struct WarriorSettingsApplied {
    pub band_label: String,
    pub band_id: Option<crate::components::BandId>,
    /// The card as it now stands: the camp's effective defence share, militia count, pursue.
    pub defence_share: f32,
    pub militia: u32,
    pub pursue: Pursuit,
    pub front: FrontOrder,
    /// [`Self::front`] as the wire spells it.
    pub front_word: &'static str,
}

/// What a `battle_order` leaves for the caller's feed line.
#[derive(Debug, Clone, PartialEq)]
pub struct BattleOrderApplied {
    pub band_label: String,
    pub band_id: Option<crate::components::BandId>,
    pub group: GroupKind,
    pub order: GroupOrder,
    pub pursue: Pursuit,
    pub front: FrontOrder,
}

/// The wire word of a front order.
pub fn front_word(front: FrontOrder) -> &'static str {
    match front {
        FrontOrder::StrikeHard => FRONT_STRIKE_HARD,
        FrontOrder::WearThemDown => FRONT_WEAR_DOWN,
    }
}

pub(crate) fn parse_front(word: &str) -> Option<FrontOrder> {
    match word {
        FRONT_STRIKE_HARD => Some(FrontOrder::StrikeHard),
        FRONT_WEAR_DOWN => Some(FrontOrder::WearThemDown),
        _ => None,
    }
}

pub(crate) fn pursuit_of(on: bool) -> Pursuit {
    if on {
        Pursuit::Pursue
    } else {
        Pursuit::Hold
    }
}

/// **A new band's militia**: `battle.militia_opening_share` of its working-age workers, rounded.
/// The one function the opening bands and a splinter both open their militia through.
pub fn opening_militia(working: f32, opening_share: f32) -> u32 {
    (working * opening_share).round().max(0.0) as u32
}

/// **SET THE WARRIOR CARD** — the body of `warrior_settings <faction> <band> [defence=] [militia=<n>]
/// [pursue=] [front=]`. `militia` is a count of workers; `defence`, `pursue` and `front` are the
/// orders of the unit the camp musters its home Squads under. A setting left `None` stands as it was; at least one must be given. The card is
/// standing intent, read when the next battle opens ([`super::camp_preview`] reads it for the
/// cohort's numbers); a battle under way keeps the groups it opened with.
pub fn apply_warrior_settings(
    world: &mut World,
    faction: FactionId,
    band: u64,
    defence_share: Option<f32>,
    militia: Option<u32>,
    pursue: Option<bool>,
    front: Option<&str>,
) -> Result<WarriorSettingsApplied, CommandRefusal> {
    let kind = CommandEventKind::BattleRound;
    if defence_share.is_none() && militia.is_none() && pursue.is_none() && front.is_none() {
        return Err(refused(
            kind,
            "warrior_settings names nothing to set (defence, militia, pursue or front).",
        ));
    }
    let front = match front {
        None => None,
        Some(word) => Some(parse_front(word).ok_or_else(|| {
            refused(
                kind,
                format!(
                    "'{word}' is not a front order; use {FRONT_STRIKE_HARD} or {FRONT_WEAR_DOWN}."
                ),
            )
        })?),
    };
    if let Some(share) = defence_share {
        if !share.is_finite() || !(0.0..=1.0).contains(&share) {
            return Err(refused(
                kind,
                format!("The army's defence share is {share}; it must be between 0 and 1."),
            ));
        }
    }
    let selected = select_starting_band(world, faction, Some(band), "warrior_settings")
        .map_err(|reason| refused(kind, reason))?;
    let Some(band_id) = selected.id else {
        return Err(refused(kind, format!("{} has no camp id.", selected.label)));
    };
    if world.get::<LaborAllocation>(selected.entity).is_none() {
        return Err(refused(
            kind,
            format!("{} has no labor card to set.", selected.label),
        ));
    }
    // **Stance, front line and pursuit are the orders of the unit the camp's home Squads muster
    // under**, started from the set it follows now; the militia count stays on the labor card.
    crate::army::sync_order_of_battle_world(world);
    let battle = world
        .resource::<crate::combat_config::CombatConfigHandle>()
        .get()
        .battle
        .clone();
    let mut oob = world.resource_mut::<crate::army::OrderOfBattle>();
    let camp_unit = oob.camp_unit(band_id);
    let mut set = camp_unit.map_or_else(
        || crate::army::UnitOrders::opening(&battle),
        |unit| oob.effective_orders(unit, &battle).0,
    );
    if defence_share.is_some() || front.is_some() || pursue.is_some() {
        let Some(unit) = camp_unit else {
            return Err(refused(
                kind,
                format!(
                    "{} has no soldiers at home to give orders to; set them on a unit of the guard.",
                    selected.label
                ),
            ));
        };
        crate::army::orders::write_orders(&mut set, defence_share, front, pursue);
        if let Some(unit) = oob.units.get_mut(&unit) {
            unit.orders = Some(set);
        }
    }
    let mut allocation = world
        .get_mut::<LaborAllocation>(selected.entity)
        .expect("checked above");
    if let Some(militia) = militia {
        allocation.militia = militia;
    }
    let militia = allocation.militia;
    Ok(WarriorSettingsApplied {
        band_label: selected.label,
        band_id: selected.id,
        defence_share: set.defence_share,
        militia,
        pursue: set.pursue,
        front: set.front,
        front_word: front_word(set.front),
    })
}

/// **ORDER ONE GROUP OF THE BATTLE AT A CAMP** — the body of `battle_order <faction> <band>
/// army|militia hold|regroup|retreat [pursue=] [front=]`. Read by the next round. Refused when no battle is
/// under way at the camp, the group is not in it or has broken, or the order is not one the group
/// can give (the militia has no camp to give up, so it cannot retreat).
pub fn apply_battle_order(
    world: &mut World,
    faction: FactionId,
    band: u64,
    group: &str,
    order: &str,
    pursue: Option<bool>,
    front: Option<&str>,
) -> Result<BattleOrderApplied, CommandRefusal> {
    let kind = CommandEventKind::BattleRound;
    let front = match front {
        None => None,
        Some(word) => Some(parse_front(word).ok_or_else(|| {
            refused(
                kind,
                format!(
                    "'{word}' is not a front order; use {FRONT_STRIKE_HARD} or {FRONT_WEAR_DOWN}."
                ),
            )
        })?),
    };
    let group_kind = match group {
        GROUP_ARMY => GroupKind::Army,
        GROUP_MILITIA => GroupKind::Militia,
        other => {
            return Err(refused(
                kind,
                format!("'{other}' cannot be ordered; use {GROUP_ARMY} or {GROUP_MILITIA}."),
            ))
        }
    };
    let group_order = match order {
        ORDER_HOLD => GroupOrder::Hold,
        ORDER_REGROUP => GroupOrder::Regroup,
        ORDER_RETREAT => GroupOrder::Retreat,
        other => {
            return Err(refused(
                kind,
                format!(
                    "'{other}' is not a battle order; use {ORDER_HOLD}, {ORDER_REGROUP} or {ORDER_RETREAT}."
                ),
            ))
        }
    };
    if group_kind == GroupKind::Militia && group_order == GroupOrder::Retreat {
        return Err(refused(
            kind,
            "The militia has no camp to give up and cannot retreat; use hold or regroup.",
        ));
    }
    let selected = select_starting_band(world, faction, Some(band), "battle_order")
        .map_err(|reason| refused(kind, reason))?;
    let Some(camp) = selected.id else {
        return Err(refused(kind, format!("{} has no camp id.", selected.label)));
    };
    let mut battles = world.resource_mut::<Battles>();
    let Some(battle_id) = battles.at_camp(camp).map(|b| b.id) else {
        return Err(refused(
            kind,
            format!("No battle is under way at {}.", selected.label),
        ));
    };
    let battle = battles
        .by_id
        .get_mut(&battle_id)
        .expect("the battle at_camp just named");
    let Some(target) = battle.group_mut(group_kind) else {
        return Err(refused(
            kind,
            format!("The battle at {} has no {group} to order.", selected.label),
        ));
    };
    if target.broken {
        return Err(refused(
            kind,
            format!(
                "The {group} at {} has broken and takes no orders.",
                selected.label
            ),
        ));
    }
    target.order = group_order;
    if let Some(on) = pursue {
        target.pursuit = pursuit_of(on);
    }
    if let Some(front) = front {
        target.front = front;
    }
    Ok(BattleOrderApplied {
        band_label: selected.label,
        band_id: selected.id,
        group: group_kind,
        order: group_order,
        pursue: target.pursuit,
        front: target.front,
    })
}

/// **Order a marching unit's group in the battle at a camp** — `battle_order <faction> <band> unit=<id>
/// hold|regroup|retreat [pursue=] [front=]`. The unit is the **sender's** (the camp's own people
/// cannot order it); `band` is the camp it fights at, whoever owns it. Refused when the unit is not the
/// sender's, no band has that id, no unsettled battle is at the camp, the unit has no group in it or
/// its group has broken. A Unit group may retreat: it alone leaves the field.
pub fn apply_unit_battle_order(
    world: &mut World,
    faction: FactionId,
    band: u64,
    unit: u64,
    order: &str,
    pursue: Option<bool>,
    front: Option<&str>,
) -> Result<BattleOrderApplied, CommandRefusal> {
    use crate::army::{OrderOfBattle, UnitId};
    let kind = CommandEventKind::BattleRound;
    let front = match front {
        None => None,
        Some(word) => Some(parse_front(word).ok_or_else(|| {
            refused(
                kind,
                format!(
                    "'{word}' is not a front order; use {FRONT_STRIKE_HARD} or {FRONT_WEAR_DOWN}."
                ),
            )
        })?),
    };
    let group_order = match order {
        ORDER_HOLD => GroupOrder::Hold,
        ORDER_REGROUP => GroupOrder::Regroup,
        ORDER_RETREAT => GroupOrder::Retreat,
        other => {
            return Err(refused(
                kind,
                format!(
                    "'{other}' is not a battle order; use {ORDER_HOLD}, {ORDER_REGROUP} or {ORDER_RETREAT}."
                ),
            ))
        }
    };
    let id = UnitId(unit);
    let owned = world
        .get_resource::<OrderOfBattle>()
        .and_then(|tree| tree.get(id))
        .is_some_and(|found| found.faction == faction);
    if !owned {
        return Err(refused(
            kind,
            format!("Unit {unit} is not a unit of your army."),
        ));
    }
    let camp = crate::components::BandId(band);
    let label = {
        let mut query = world.query::<(
            &crate::components::BandId,
            Option<&crate::components::BandName>,
        )>();
        query
            .iter(world)
            .find(|(id, _)| **id == camp)
            .map(|(_, name)| name.map_or_else(|| format!("band {band}"), |n| n.0.clone()))
    };
    let Some(label) = label else {
        return Err(refused(kind, format!("No camp {band} is known.")));
    };
    let mut battles = world.resource_mut::<Battles>();
    // The camp's battle, else a battle in the open the unit fights in.
    let battle_id = battles
        .at_camp(camp)
        .filter(|b| b.groups.iter().any(|g| g.unit == Some(id)))
        .or_else(|| {
            battles
                .of_unit(id)
                .filter(|b| matches!(b.site, super::BattleSite::Field { .. }))
        })
        .map(|b| b.id);
    let Some(battle_id) = battle_id else {
        return Err(refused(kind, format!("No battle is under way at {label}.")));
    };
    let battle = battles
        .by_id
        .get_mut(&battle_id)
        .expect("the battle just named");
    let Some(target) = battle
        .groups
        .iter_mut()
        .find(|g| g.kind == GroupKind::Unit && g.unit == Some(id))
    else {
        return Err(refused(
            kind,
            format!("Unit {unit} is not in the battle at {label}."),
        ));
    };
    if target.broken {
        return Err(refused(
            kind,
            format!("Unit {unit} has broken and takes no orders."),
        ));
    }
    target.order = group_order;
    if let Some(on) = pursue {
        target.pursuit = pursuit_of(on);
    }
    if let Some(front) = front {
        target.front = front;
    }
    Ok(BattleOrderApplied {
        band_label: label,
        band_id: Some(camp),
        group: GroupKind::Unit,
        order: group_order,
        pursue: target.pursuit,
        front: target.front,
    })
}
