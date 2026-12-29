//! **The army section** (`docs/plan_battles.md`, "rival bands"): the viewer's own army as a flat list
//! of units in id order, read straight off the [`OrderOfBattle`]. Another people's army is theirs to
//! know, so only the viewer's own faction's units ride the frame.

use std::collections::BTreeMap;

use bevy::math::UVec2;
use sim_runtime::{
    ArmyLearningState, AttackWalkState, MusterPointState, MusterWalkState, OccupationState,
    SightedArmyState, StationWalkState, UnitItemState, UnitState,
};

use crate::army::march::UnitSupply;
use crate::army::requested::{requested_rows, RequestedRow};
use crate::army::{
    ArmyNames, MarchPhase, OrderOfBattle, UnitId, UnitKind, GOVERNMENT_CITY, GOVERNMENT_TRIBE,
};
use crate::army_config::ArmyConfig;
use crate::battle::muster::Weapon;
use crate::battle::orders::front_word;
use crate::battle::round::floored_break_point;
use crate::battle::strength::{
    merge_readings, readiness_word, roster_reading, weapon_worth, Reading,
};
use crate::battle::Pursuit;
use crate::combat::{CombatStats, CombatTuning};
use crate::combat_config::{BattleConfig, WarConfig};
use crate::components::BandId;
use crate::equipment_config::EquipmentConfig;
use crate::faction_names::FactionNames;
use crate::movement::MovementGrid;
use crate::orders::FactionId;
use crate::snapshot::battles::{UnitInBattle, STEADY_MORALE};
use crate::travel::Goal;
use crate::travel::Traveller;

/// The wire word of a unit at home.
pub(crate) const HOME_STATUS: &str = "home";

/// What the section reads of one of the viewer's own resident bands.
pub(crate) struct OwnBand {
    pub name: String,
    /// The Warrior row's count.
    pub warriors: u32,
    /// The camp's weapons per item (`battle::camp_weapons`, summed over tiers).
    pub stock: BTreeMap<String, u32>,
    /// The camp's weapons by tier (`battle::camp_weapons`) - the shelf its home Squads are armed from.
    pub weapons: Vec<Weapon>,
    /// The hex the camp stands on.
    pub at: UVec2,
    /// Warriors of the band out of the fight while they heal (`WoundLedger::wounded_warriors`).
    pub wounded: u32,
    /// The sources the band holds a row on, for the default band a `take` opens its row for.
    pub rows: Vec<crate::warn_soldiers::HeldRow>,
}

/// The wire word of a unit's kind.
fn kind_word(kind: UnitKind) -> &'static str {
    match kind {
        UnitKind::Root => "root",
        UnitKind::Guard => "guard",
        UnitKind::Unit => "unit",
        UnitKind::Squad => "squad",
        UnitKind::WarParty => "war_party",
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
    /// The weapons each away unit's party holds (`battle::weapons_on_hand` over its own pack).
    pub away_weapons: &'a BTreeMap<UnitId, Vec<Weapon>>,
    /// The bare-handed `person` row and the combat tuning a soldier's worth is priced at.
    pub person: &'a CombatStats,
    pub tuning: &'a CombatTuning,
    /// The `war` levers: the Readiness words and the near-breaking line.
    pub war: &'a WarConfig,
    /// Turns each walking unit has left to its new station.
    pub walk_turns_left: &'a BTreeMap<UnitId, u32>,
    /// The map a hold's distance to the camps is measured on.
    pub grid: MovementGrid,
    /// Each unit that holds a source: whether something of the scattered people's stands there
    /// (`warn_soldiers::built_on`, so `unit_source raze` would be accepted) and the tile the source
    /// stands on now (`None` once a herd is gone).
    pub holds: &'a BTreeMap<UnitId, HeldReading>,
}

/// What the capture reads off the registries about a source a unit holds.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct HeldReading {
    pub can_raze: bool,
    pub tile: Option<UVec2>,
    /// The work a take would open there (`warn_soldiers::wanted_work`).
    pub wanted: Option<crate::warn_soldiers::WorkKind>,
}

/// **The turns a walk takes over the ground the viewer knows**: the unit walking (for an away
/// party's own pace and travel time in hand), what it walks as, and the two hexes. `None` when
/// there is no way through, and such a walk has no row.
pub(crate) type WalkTurns<'a> =
    dyn FnMut(Option<UnitId>, Traveller, UVec2, Goal) -> Option<u32> + 'a;

/// **Every walk a guard's Squads can take**: each ordered pair of distinct member bands of every
/// guard the viewer owns, timed by the path between the camps. `members` is a tribe's
/// member bands by tribe id.
pub(crate) fn station_walk_states(
    oob: &OrderOfBattle,
    viewer: FactionId,
    members: &BTreeMap<crate::tribe::TribeId, std::collections::BTreeSet<BandId>>,
    camps: &BTreeMap<BandId, UVec2>,
    walk_turns: &mut WalkTurns<'_>,
) -> Vec<StationWalkState> {
    let mut seen = std::collections::BTreeSet::new();
    let mut rows = Vec::new();
    for guard in oob
        .units
        .values()
        .filter(|unit| unit.faction == viewer && unit.kind == UnitKind::Guard)
    {
        let Some(tribe) = guard.tribe.filter(|tribe| seen.insert(*tribe)) else {
            continue;
        };
        let Some(bands) = members.get(&tribe) else {
            continue;
        };
        for from in bands.iter().filter(|band| camps.contains_key(band)) {
            for to in bands
                .iter()
                .filter(|band| *band != from && camps.contains_key(band))
            {
                let Some(turns) = walk_turns(
                    None,
                    Traveller::StationedUnit,
                    camps[from],
                    Goal::Reach(camps[to]),
                ) else {
                    continue;
                };
                rows.push(StationWalkState {
                    from_band: from.0,
                    to_band: to.0,
                    turns,
                });
            }
        }
    }
    rows
}

/// Whether a published unit row is one `unit_attack` can be sent for: a level-0 unit that holds a
/// fit soldier (warriors above its wounded) and is in no battle away from home. A unit defending its
/// camp may be sent, as `unit_attack` accepts it.
fn is_sender(unit: &UnitState) -> bool {
    unit.level == 0
        && unit.kind != kind_word(UnitKind::Root)
        && unit.warriors > unit.wounded
        && (unit.battle == 0 || unit.status == HOME_STATUS)
}

/// **Every walk from one of the viewer's units to one army in sight now.** `units` are the viewer's own
/// published rows, so a unit's tile is the one the map draws (its party's tile away, its walk's
/// position walking, its station camp at home). A row per level-0 unit that holds soldiers and is in no
/// battle (exactly the units `unit_attack` can be sent for) by every sighted army `in_sight` (the set
/// `unit_attack` accepts), timed by the path to where the army is now. An estimate: the army moves.
pub(crate) fn attack_walk_states(
    units: &[UnitState],
    sighted: &[SightedArmyState],
    walk_turns: &mut WalkTurns<'_>,
) -> Vec<AttackWalkState> {
    let mut rows = Vec::new();
    for unit in units.iter().filter(|unit| is_sender(unit)) {
        let from = UVec2::new(unit.x, unit.y);
        for army in sighted.iter().filter(|army| army.in_sight) {
            let Some(turns) = walk_turns(
                Some(UnitId(unit.id)),
                Traveller::FightingParty,
                from,
                Goal::Reach(UVec2::new(army.x, army.y)),
            ) else {
                continue;
            };
            rows.push(AttackWalkState {
                unit: unit.id,
                enemy_unit: army.unit,
                turns,
            });
        }
    }
    rows
}

/// **The weapons each home Squad holds**: the camp's shelf dealt out as `requested_rows` deals its
/// `has` figures (Squads in unit-id order share the camp, ahead of the militia), each item's units
/// taken from its tiers best worth first.
fn squad_weapons(
    oob: &OrderOfBattle,
    bands: &BTreeMap<BandId, OwnBand>,
    rows: &BTreeMap<UnitId, Vec<RequestedRow>>,
    person: &CombatStats,
    tuning: &CombatTuning,
) -> BTreeMap<UnitId, Vec<Weapon>> {
    let mut out = BTreeMap::new();
    for (band, own) in bands {
        let mut shelf = own.weapons.clone();
        for squad in oob.home_squads(*band) {
            let mut held = Vec::new();
            for row in rows.get(&squad).into_iter().flatten().filter(|r| r.has > 0) {
                let mut tiers: Vec<usize> = (0..shelf.len())
                    .filter(|&i| shelf[i].item == row.item)
                    .collect();
                tiers.sort_by(|&a, &b| {
                    let worth = |w: &Weapon| weapon_worth(w, person, tuning).unwrap_or(0.0);
                    worth(&shelf[b])
                        .total_cmp(&worth(&shelf[a]))
                        .then_with(|| shelf[a].tier.cmp(&shelf[b].tier))
                });
                let mut left = row.has as f32;
                for index in tiers {
                    let take = left.min(shelf[index].count.max(0.0).floor());
                    if take <= 0.0 {
                        continue;
                    }
                    let mut weapon = shelf[index].clone();
                    weapon.count = take;
                    shelf[index].count -= take;
                    left -= take;
                    held.push(weapon);
                }
            }
            out.insert(squad, held);
        }
    }
    out
}

/// **One unit's own reading** (Strength and Readiness), aggregated over what is below it.
#[allow(clippy::too_many_arguments)]
fn unit_reading(
    oob: &OrderOfBattle,
    id: UnitId,
    actuals: &BTreeMap<UnitId, u32>,
    wounded: &BTreeMap<UnitId, u32>,
    weapons: &BTreeMap<UnitId, Vec<Weapon>>,
    in_battle: &BTreeMap<UnitId, UnitInBattle>,
    inputs: &ArmyInputs<'_>,
) -> Reading {
    let mut parts = Vec::new();
    if let Some(roll) = actuals.get(&id) {
        parts.push(roster_reading(
            *roll,
            wounded.get(&id).copied().unwrap_or(0),
            weapons.get(&id).map_or(&[][..], Vec::as_slice),
            inputs.person,
            inputs.tuning,
            in_battle.get(&id).map_or(0.0, |f| f.fatigue),
            inputs.battle.tiredness_floor,
        ));
    }
    for child in oob.children(id) {
        parts.push(unit_reading(
            oob, child, actuals, wounded, weapons, in_battle, inputs,
        ));
    }
    merge_readings(&parts)
}

/// **The occupations the viewer is party to** awaiting a victory order, in unit-id order: a camp
/// of the viewer's own held by an enemy unit (the occupied people) AND a camp held by the viewer's
/// own unit (the occupier, who is the one choosing Raid / Raze / Conquer). Each occupation is one
/// row, however many ways the viewer is party to it. A unit raids by itself
/// `victory_order_wait_turns` after it took the camp (`since_turn`).
pub(crate) fn occupation_states(
    oob: &OrderOfBattle,
    viewer: FactionId,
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
            let band = march.target.band()?;
            if unit.faction != viewer && !own_bands.contains(&band) {
                return None;
            }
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
        away_weapons,
        person,
        tuning,
        war,
        walk_turns_left,
        grid,
        holds,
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
    let soldiers: BTreeMap<BandId, u32> = bands.iter().map(|(id, b)| (*id, b.warriors)).collect();
    let actuals = oob.squad_actuals(&soldiers);
    // The band's wounded dealt to its home Squads in unit-id order, each up to its soldiers.
    let mut wounded: BTreeMap<UnitId, u32> = away_wounded.clone();
    for (band, own) in bands {
        wounded.extend(oob.deal_wounded(*band, own.wounded, own.warriors, &actuals));
    }
    let stock: BTreeMap<BandId, BTreeMap<String, u32>> = bands
        .iter()
        .map(|(id, band)| (*id, band.stock.clone()))
        .collect();
    let rows = requested_rows(oob, &actuals, &stock, battle, equipment);
    let mut held = squad_weapons(oob, bands, &rows, person, tuning);
    held.extend(away_weapons.iter().map(|(unit, w)| (*unit, w.clone())));
    let mut states: Vec<UnitState> = oob
        .units
        .values()
        .filter(|unit| unit.faction == viewer)
        .map(|unit| {
            let (orders, from) = oob.effective_orders(unit.id, battle);
            let supply = supplies.get(&unit.id);
            let fight = in_battle.get(&unit.id);
            let reading = unit_reading(oob, unit.id, &actuals, &wounded, &held, in_battle, inputs);
            // A soldier-holding unit stands at its station (its home when it has none), and is
            // counted walking while a walk is under way.
            let station = unit
                .holds_soldiers()
                .then(|| unit.station_or_home())
                .flatten();
            let walking_at = unit.station_walk.as_ref().map(|walk| walk.at);
            let at = away_at
                .get(&unit.id)
                .or(walking_at.as_ref())
                .or_else(|| station.and_then(|band| camp_at.get(&band)))
                .or_else(|| unit.band.and_then(|band| camp_at.get(&band)))
                .copied()
                .unwrap_or_default();
            UnitState {
                hq_units: 0,
                hq_units_limit: 0,
                id: unit.id.0,
                parent: unit.parent.map_or(0, |parent| parent.0),
                kind: kind_word(unit.kind).to_string(),
                level: u32::from(unit.level),
                level_word: oob.level_word(unit.id, config).to_string(),
                name: oob.unit_name(unit.id, &names),
                leader: String::new(),
                home_band: unit.band.map_or(0, |band| band.0),
                has_home_band: unit.band.is_some(),
                warriors: oob.soldiers_of(unit.id, &actuals),
                soldiers_want: oob.want_of(unit.id),
                tribe: unit.tribe.map_or(0, |tribe| tribe.0),
                has_tribe: unit.tribe.is_some(),
                government: match (unit.kind, unit.city) {
                    (UnitKind::Guard, true) => GOVERNMENT_CITY.to_string(),
                    (UnitKind::Guard, false) => GOVERNMENT_TRIBE.to_string(),
                    _ => String::new(),
                },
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
                    .map_or(HOME_STATUS, |march| march.status_word())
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
                        march
                            .target
                            .army_unit()
                            .or_else(|| {
                                march
                                    .target
                                    .recon_party()
                                    .map(crate::army::sighting::recon_key)
                            })
                            .or_else(|| match march.target {
                                crate::army::MarchTarget::Headquarters { unit, .. } => {
                                    Some(crate::army::sighting::hq_key(unit))
                                }
                                _ => None,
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
                fallen_last_battle: fight.map_or_else(
                    || unit.last_battle.map_or(0, |last| last.fallen),
                    |f| f.fallen,
                ),
                last_battle_turn: unit.last_battle.map_or(0, |last| last.turn),
                left_home_turn: unit.left_home_turn,
                has_battle: unit.last_battle.is_some(),
                strength_last_battle: fight.map_or_else(
                    || unit.last_battle.map_or(0, |last| last.strength),
                    |f| f.fielded,
                ),
                break_point: card_break_point(
                    orders.defence_share,
                    oob.soldiers_of(unit.id, &actuals) as f32,
                    battle,
                    NO_HOLD,
                ),
                wounded: oob.soldiers_of(unit.id, &wounded),
                strength: reading.strength.round() as u32,
                readiness: reading.readiness,
                readiness_word: readiness_word(reading.readiness, war).to_string(),
                near_breaking: fight.is_some_and(|f| f.morale < war.near_breaking_morale),
                station_band: station.map_or(0, |band| band.0),
                walking_to: unit.station_walk.as_ref().map_or(0, |walk| walk.to.0),
                walk_turns_left: walk_turns_left.get(&unit.id).copied().unwrap_or(0),
                has_station: station.is_some(),
                has_muster: unit
                    .march
                    .as_ref()
                    .is_some_and(|march| march.muster.is_some()),
                muster_x: unit
                    .march
                    .as_ref()
                    .and_then(|march| march.muster)
                    .map_or(0, |hex| hex.x),
                muster_y: unit
                    .march
                    .as_ref()
                    .and_then(|march| march.muster)
                    .map_or(0, |hex| hex.y),
                muster_in: 0,
                muster_of: 0,
                // The command fields are filled by `snapshot::command::fill_command`.
                leader_id: 0,
                leader_points: 0.0,
                leader_price: 0.0,
                help_percent: 0.0,
                helpers: Vec::new(),
                shaken: false,
                has_headquarters: false,
                hq_people: 0,
                hq_want: 0,
                hq_x: 0,
                hq_y: 0,
                hq_goal_kind: String::new(),
                hq_goal_band: 0,
                hq_goal_unit: 0,
                hq_goal_x: 0,
                hq_goal_y: 0,
                hq_turns_left: 0,
                command_range: 0,
                command_medium: String::new(),
                hq_exposed: false,
                hq_enemy_distance: 0,
                lost_leader: false,
                hq_enemy_near: false,
                target_source: unit
                    .march
                    .as_ref()
                    .and_then(|march| march.target.source())
                    .map_or_else(crate::snapshot::warn_off::no_source, |(_, source)| {
                        crate::snapshot::warn_off::source_state(source)
                    }),
                target_source_faction: unit
                    .march
                    .as_ref()
                    .and_then(|march| march.target.source())
                    .map_or(0, |(faction, _)| faction.0),
                has_target_source_faction: unit
                    .march
                    .as_ref()
                    .is_some_and(|march| march.target.source().is_some()),
                can_raze: holds.get(&unit.id).is_some_and(|reading| reading.can_raze),
                can_take: holds.contains_key(&unit.id),
                // The band the verb would open the row for (`warn_soldiers::pick_take_band`).
                take_band: unit
                    .march
                    .as_ref()
                    .and_then(|march| march.target.source())
                    .zip(holds.get(&unit.id).and_then(|reading| reading.tile))
                    .and_then(|((_, source), tile)| {
                        let reading = holds.get(&unit.id);
                        crate::warn_soldiers::pick_take_band(
                            bands.iter().map(|(id, band)| {
                                (
                                    *id,
                                    band.at,
                                    crate::warn_soldiers::works_what_a_take_opens(
                                        &band.rows,
                                        source,
                                        reading.and_then(|r| r.wanted.as_ref()),
                                    ),
                                )
                            }),
                            tile,
                            grid.width,
                            grid.wrap,
                        )
                    })
                    .map_or(0, |band| band.0),
            }
        })
        .collect();
    fill_muster_counts(oob, &mut states);
    states
}

/// **How many of its muster group stand on the hex, and how many it has**, for every unit gathering:
/// read off the published rows, so the count is of the tiles the map draws.
fn fill_muster_counts(oob: &OrderOfBattle, states: &mut [UnitState]) {
    let at: BTreeMap<u64, (u32, u32)> = states.iter().map(|s| (s.id, (s.x, s.y))).collect();
    for state in states.iter_mut().filter(|state| state.has_muster) {
        let group = crate::army::muster::group_of(oob, UnitId(state.id));
        state.muster_of = u32::try_from(group.len()).unwrap_or(u32::MAX);
        state.muster_in = u32::try_from(
            group
                .iter()
                .filter(|id| at.get(&id.0) == Some(&(state.muster_x, state.muster_y)))
                .count(),
        )
        .unwrap_or(u32::MAX);
    }
}

/// **The viewer's muster points**, in id order, the default marked.
pub(crate) fn muster_point_states(oob: &OrderOfBattle, viewer: FactionId) -> Vec<MusterPointState> {
    let Some(book) = oob.muster.get(&viewer) else {
        return Vec::new();
    };
    book.points
        .iter()
        .map(|point| MusterPointState {
            id: point.id,
            name: point.name.clone(),
            x: point.tile.x,
            y: point.tile.y,
            is_default: book.is_default(point.id),
        })
        .collect()
}

/// **Every walk from one of the viewer's units to one of its muster points**: a row per level-0 unit
/// that holds soldiers and is in no battle (the units `attack_walk_states` times) by every point,
/// from the unit's published tile, timed by the path there.
pub(crate) fn muster_walk_states(
    units: &[UnitState],
    points: &[MusterPointState],
    walk_turns: &mut WalkTurns<'_>,
) -> Vec<MusterWalkState> {
    let mut rows = Vec::new();
    for unit in units.iter().filter(|unit| is_sender(unit)) {
        let from = UVec2::new(unit.x, unit.y);
        for point in points {
            let Some(turns) = walk_turns(
                Some(UnitId(unit.id)),
                Traveller::FightingParty,
                from,
                Goal::Hex(UVec2::new(point.x, point.y)),
            ) else {
                continue;
            };
            rows.push(MusterWalkState {
                unit: unit.id,
                point: point.id,
                turns,
            });
        }
    }
    rows
}

/// **What the viewer's people has learned of unit sizes** and how far it is from the next.
pub(crate) fn learning_state(
    oob: &OrderOfBattle,
    viewer: FactionId,
    config: &ArmyConfig,
    war: &crate::combat_config::WarConfig,
) -> ArmyLearningState {
    let ladder = oob.ladders.get(&viewer).map_or("", String::as_str);
    let learned = oob.learned.get(&viewer).copied().unwrap_or(0);
    let fought = oob.battles_fought.get(&viewer).copied().unwrap_or(0);
    let at_top = learned >= config.top_level(ladder);
    ArmyLearningState {
        learned_level: u32::from(learned),
        learned_word: config.level_word(ladder, u32::from(learned)).to_string(),
        next_word: if at_top {
            String::new()
        } else {
            config
                .level_word(ladder, u32::from(learned) + 1)
                .to_string()
        },
        battles_fought: fought,
        battles_to_next: if at_top {
            0
        } else {
            config.battles_per_size - fought % config.battles_per_size
        },
        guard_cap_tribe: u32::from(config.guard_cap(ladder, false)),
        guard_cap_city: u32::from(config.guard_cap(ladder, true)),
        ladder: config.ladder_words(ladder),
        battles_per_size: config.battles_per_size,
        intel_weapons_tiles: war.intel_weapons_tiles,
        intel_wounded_tiles: war.intel_wounded_tiles,
        readiness_fresh_at: war.readiness_fresh_at,
        readiness_worn_at: war.readiness_worn_at,
        near_breaking_morale: war.near_breaking_morale,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn learning_carries_the_configured_guard_caps() {
        let config = ArmyConfig::default();
        let oob = OrderOfBattle::default();
        let learning = learning_state(
            &oob,
            FactionId(0),
            &config,
            &crate::combat_config::CombatConfig::builtin().war,
        );
        let ladder = oob.ladders.get(&FactionId(0)).map_or("", String::as_str);
        assert_eq!(
            learning.guard_cap_tribe,
            u32::from(config.guard_cap(ladder, false))
        );
        assert_eq!(
            learning.guard_cap_city,
            u32::from(config.guard_cap(ladder, true))
        );
        assert!(learning.guard_cap_city >= learning.guard_cap_tribe);
        assert_eq!(learning.battles_per_size, config.battles_per_size);
        assert_eq!(learning.ladder, config.ladder_words(ladder));
        assert_eq!(learning.ladder[0], learning.learned_word);
    }

    const GRID_WIDTH: u32 = 40;
    const OUR_ORIGIN: (u32, u32) = (10, 10);
    const NEAR_ARMY: (u32, u32) = (13, 10);
    const FAR_ARMY: (u32, u32) = (30, 30);
    const OUR_SQUAD: u64 = 7;
    const OUR_CONTAINER: u64 = 8;
    const NEAR_ARMY_ID: u64 = 90;
    const FAR_ARMY_ID: u64 = 91;
    const NEAR_TURNS: u32 = 3;

    fn own_unit(id: u64, level: u32) -> UnitState {
        UnitState {
            id,
            level,
            kind: "squad".to_string(),
            warriors: 5,
            x: OUR_ORIGIN.0,
            y: OUR_ORIGIN.1,
            ..UnitState::default()
        }
    }

    /// One hex a turn over an open map.
    fn open_ground_turns(_: Option<UnitId>, _: Traveller, from: UVec2, to: Goal) -> Option<u32> {
        Some(crate::grid_utils::hex_distance_wrapped(
            from,
            to.tile(),
            GRID_WIDTH,
            false,
        ))
    }

    fn sighted(unit: u64, at: (u32, u32), in_sight: bool) -> SightedArmyState {
        SightedArmyState {
            unit,
            x: at.0,
            y: at.1,
            in_sight,
            ..SightedArmyState::default()
        }
    }

    #[test]
    fn attack_walks_cover_each_squad_and_each_army_in_sight_only() {
        let mut walk_turns = open_ground_turns;
        let units = [own_unit(OUR_SQUAD, 0), own_unit(OUR_CONTAINER, 1)];
        let armies = [
            sighted(NEAR_ARMY_ID, NEAR_ARMY, true),
            sighted(FAR_ARMY_ID, FAR_ARMY, false),
        ];
        let rows = attack_walk_states(&units, &armies, &mut walk_turns);
        assert_eq!(
            rows,
            vec![AttackWalkState {
                unit: OUR_SQUAD,
                enemy_unit: NEAR_ARMY_ID,
                turns: NEAR_TURNS,
            }],
            "the container and the out-of-sight army get no row"
        );
    }

    #[test]
    fn a_unit_in_a_battle_or_with_no_fit_soldier_has_no_attack_walk() {
        let mut walk_turns = open_ground_turns;
        let mut fighting = own_unit(OUR_SQUAD, 0);
        fighting.battle = 1;
        let mut empty = own_unit(OUR_CONTAINER, 0);
        empty.warriors = 0;
        let armies = [sighted(NEAR_ARMY_ID, NEAR_ARMY, true)];
        let mut hurt = own_unit(OUR_SQUAD, 0);
        hurt.wounded = hurt.warriors;
        assert!(attack_walk_states(&[fighting, empty, hurt], &armies, &mut walk_turns).is_empty());
    }
}

/// The peacetime card's break point: the stances' blend by the army's defence share, floored to
/// `battle.break_min_losses` of its own `soldiers` by the battle's floor statement: the unit's break
/// point as if it fought alone, raised by its leaders' `hold`. A camp battle merges the camp's Squads into one Army group counted by
/// fit soldiers, so a small garrison's battle floor can be lower than this.
pub(crate) fn card_break_point(
    defence_share: f32,
    soldiers: f32,
    battle: &BattleConfig,
    hold: f32,
) -> f32 {
    let blend = defence_share * battle.break_point_defence
        + (1.0 - defence_share) * battle.break_point_attack;
    floored_break_point(blend * (1.0 + hold), soldiers, battle)
}

/// The card before its leaders are read (`snapshot::command::fill_command` raises it).
const NO_HOLD: f32 = 0.0;

#[cfg(test)]
mod break_point_tests {
    use super::*;
    use crate::combat_config::CombatConfig;

    #[test]
    fn a_leaders_hold_raises_the_cards_break_point_before_the_floor() {
        let battle = &CombatConfig::builtin().battle;
        let plain = card_break_point(0.5, 100.0, battle, NO_HOLD);
        let held = card_break_point(0.5, 100.0, battle, 0.5);
        assert!((held - plain * 1.5).abs() < 1e-6);
    }

    #[test]
    fn a_tiny_squads_card_break_point_is_floored_and_a_big_one_is_not() {
        let battle = &CombatConfig::builtin().battle;
        let blend = battle.break_point_defence;
        assert_eq!(card_break_point(1.0, 2.0, battle, NO_HOLD), 1.0);
        assert_eq!(
            card_break_point(1.0, 4.0, battle, NO_HOLD),
            battle.break_min_losses / 4.0
        );
        assert_eq!(card_break_point(1.0, 100.0, battle, NO_HOLD), blend);
        assert_eq!(
            card_break_point(1.0, 0.0, battle, NO_HOLD),
            blend,
            "no soldiers: raw blend"
        );
    }
}
