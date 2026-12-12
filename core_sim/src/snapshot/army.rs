//! **The army section** (`docs/plan_battles.md`, "rival bands"): the viewer's own army as a flat list
//! of units in id order, read straight off the [`OrderOfBattle`]. Another people's army is theirs to
//! know, so only the viewer's own faction's units ride the frame.

use std::collections::BTreeMap;

use bevy::math::UVec2;
use sim_runtime::{OccupationState, UnitItemState, UnitState};

use crate::army::march::UnitSupply;
use crate::army::requested::{requested_rows, RequestedRow};
use crate::army::{ArmyNames, MarchPhase, OrderOfBattle, UnitId, UnitKind};
use crate::army_config::ArmyConfig;
use crate::battle::orders::front_word;
use crate::battle::Pursuit;
use crate::combat_config::BattleConfig;
use crate::components::BandId;
use crate::equipment_config::EquipmentConfig;
use crate::faction_names::FactionNames;
use crate::orders::FactionId;
use crate::snapshot::battles::{UnitInBattle, STEADY_MORALE};

/// The wire word of a unit at home.
pub(crate) const HOME_STATUS: &str = "home";

/// What the section reads of one of the viewer's own resident bands.
pub(crate) struct OwnBand {
    pub name: String,
    /// The Warrior row's count.
    pub warriors: u32,
    /// The camp's weapons per item (`battle::camp_weapons`, summed over tiers).
    pub stock: BTreeMap<String, u32>,
    /// The hex the camp stands on.
    pub at: UVec2,
    /// Warriors of the band out of the fight while they heal (`WoundLedger::wounded_warriors`).
    pub wounded: u32,
}

/// The wire word of a unit's kind.
fn kind_word(kind: UnitKind) -> &'static str {
    match kind {
        UnitKind::Army => "army",
        UnitKind::Band => "band",
        UnitKind::Home => "home",
        UnitKind::Drafted => "drafted",
    }
}

fn item_state(row: &RequestedRow) -> UnitItemState {
    UnitItemState {
        item: row.item.clone(),
        requested: row.requested,
        is_default: row.is_default,
        has: row.has,
    }
}

/// The configs and per-turn readings the section is built against.
pub(crate) struct ArmyInputs<'a> {
    pub config: &'a ArmyConfig,
    pub faction_names: Option<&'a FactionNames>,
    pub battle: &'a BattleConfig,
    pub equipment: &'a EquipmentConfig,
    /// Each away unit's supply (`army::march::unit_supply`), by unit.
    pub supplies: &'a BTreeMap<UnitId, UnitSupply>,
    /// Each unit's reading of the battle it is in (`snapshot::battles::unit_battle_readings`).
    pub in_battle: &'a BTreeMap<UnitId, UnitInBattle>,
    /// The hex each away unit's party stands on (a unit at home stands at its band's camp).
    pub away_at: &'a BTreeMap<UnitId, UVec2>,
    /// The warriors of each away unit's party out of the fight while they heal.
    pub away_wounded: &'a BTreeMap<UnitId, u32>,
}

/// **The viewer's camps held by an enemy unit** awaiting its victory order, in unit-id order. A unit
/// raids by itself `victory_order_wait_turns` after it took the camp (`since_turn`).
pub(crate) fn occupation_states(
    oob: &OrderOfBattle,
    own_bands: &std::collections::BTreeSet<BandId>,
    band_names: &BTreeMap<BandId, String>,
    names: &ArmyNames<'_>,
    wait_turns: u64,
) -> Vec<OccupationState> {
    oob.units
        .values()
        .filter_map(|unit| {
            let march = unit.march.as_ref()?;
            let MarchPhase::AwaitingVictory { since_turn } = march.phase else {
                return None;
            };
            let band = march
                .target
                .band()
                .filter(|band| own_bands.contains(band))?;
            Some(OccupationState {
                band: band.0,
                band_name: band_names.get(&band).cloned().unwrap_or_default(),
                faction: unit.faction.0,
                unit: unit.id.0,
                unit_name: oob.unit_name(unit.id, names),
                people_name: names.faction_name(unit.faction),
                since_turn,
                decide_by_turn: since_turn + wait_turns,
            })
        })
        .collect()
}

/// **The viewer's own units**, in id order.
pub(crate) fn unit_states(
    oob: &OrderOfBattle,
    viewer: FactionId,
    bands: &BTreeMap<BandId, OwnBand>,
    inputs: &ArmyInputs<'_>,
) -> Vec<UnitState> {
    let ArmyInputs {
        config,
        faction_names,
        battle,
        equipment,
        supplies,
        in_battle,
        away_at,
        away_wounded,
    } = *inputs;
    let names = ArmyNames::new(
        config,
        faction_names,
        bands
            .iter()
            .map(|(id, band)| (*id, band.name.clone()))
            .collect(),
    );
    let camp_at: BTreeMap<BandId, UVec2> = bands.iter().map(|(id, b)| (*id, b.at)).collect();
    let warriors: BTreeMap<BandId, u32> = bands.iter().map(|(id, b)| (*id, b.warriors)).collect();
    let stock: BTreeMap<BandId, BTreeMap<String, u32>> = bands
        .iter()
        .map(|(id, band)| (*id, band.stock.clone()))
        .collect();
    let rows = requested_rows(oob, &warriors, &stock, battle, equipment);
    oob.units
        .values()
        .filter(|unit| unit.faction == viewer)
        .map(|unit| {
            let (orders, from) = oob.effective_orders(unit.id, battle);
            let supply = supplies.get(&unit.id);
            let fight = in_battle.get(&unit.id);
            let at = away_at
                .get(&unit.id)
                .or_else(|| unit.band.and_then(|band| camp_at.get(&band)))
                .copied()
                .unwrap_or_default();
            UnitState {
                id: unit.id.0,
                parent: unit.parent.map_or(0, |parent| parent.0),
                kind: kind_word(unit.kind).to_string(),
                level: oob.level_of(unit.id),
                level_word: oob.level_word(unit.id, config).to_string(),
                name: oob.unit_name(unit.id, &names),
                leader: unit.leader.clone(),
                band: unit.band.map_or(0, |band| band.0),
                has_band: unit.band.is_some(),
                warriors: oob.warriors_of(unit.id, &warriors),
                own_orders: unit.orders.is_some(),
                orders_from: from.0,
                defence_share: orders.defence_share,
                front_order: front_word(orders.front).to_string(),
                pursue: orders.pursue == Pursuit::Pursue,
                requested: rows
                    .get(&unit.id)
                    .map(|rows| rows.iter().map(item_state).collect())
                    .unwrap_or_default(),
                status: unit
                    .march
                    .as_ref()
                    .map_or(HOME_STATUS, |march| march.phase.as_str())
                    .to_string(),
                target_band: unit
                    .march
                    .as_ref()
                    .and_then(|march| march.target.band())
                    .map_or(0, |band| band.0),
                target_unit: unit
                    .march
                    .as_ref()
                    .and_then(|march| {
                        march.target.army_unit().or_else(|| {
                            march
                                .target
                                .recon_party()
                                .map(crate::army::sighting::recon_key)
                        })
                    })
                    .map_or(0, |enemy| enemy.0),
                target_name: unit
                    .march
                    .as_ref()
                    .map(|march| march.target_name.clone())
                    .unwrap_or_default(),
                food_turns: supply.map_or(0.0, |s| s.food_turns),
                in_supply: supply.is_some_and(|s| s.in_supply),
                battle: fight.map_or(0, |f| f.battle),
                morale: fight.map_or(STEADY_MORALE, |f| f.morale),
                fatigue: fight.map_or(0.0, |f| f.fatigue),
                routed: fight.is_some_and(|f| f.routed),
                x: at.x,
                y: at.y,
                full_strength: match unit.kind {
                    UnitKind::Drafted => {
                        unit.full_strength.max(oob.warriors_of(unit.id, &warriors))
                    }
                    _ => oob.warriors_of(unit.id, &warriors),
                },
                fallen_last_battle: unit.last_battle.map_or(0, |last| last.fallen),
                last_battle_turn: unit.last_battle.map_or(0, |last| last.turn),
                has_battle: unit.last_battle.is_some(),
                break_point: orders.defence_share * battle.break_point_defence
                    + (1.0 - orders.defence_share) * battle.break_point_attack,
                // The home guard's wounded are its band's; a drafted unit's are its party's.
                wounded: match unit.kind {
                    UnitKind::Home => unit
                        .band
                        .and_then(|band| bands.get(&band))
                        .map_or(0, |band| band.wounded),
                    UnitKind::Drafted => away_wounded.get(&unit.id).copied().unwrap_or(0),
                    UnitKind::Army | UnitKind::Band => 0,
                },
            }
        })
        .collect()
}
