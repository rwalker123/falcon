//! **Armies that meet on the way** — a battle in the open (`docs/plan_battles.md` -> "Armies that
//! meet on the way"; `.claude/rules/core_sim/battles.md` -> "The march fights").
//!
//! [`resolve_field_battles`] runs inside the unit pass, before the camps. Two away units of
//! different peoples that are out of camp (`Marching`, `Returning`, or `Arrived` on an army it chases) and within
//! `war.contact_radius` hexes of each other open a battle with a [`BattleSite::Field`] site: only
//! Unit groups, no Army or Militia, no camp to forfeit income, no victory order. The unit of the
//! lower id is the attacking side (determinism); the other people's units stand on the side
//! [`BattleGroup::defends`] names. A third unit in contact with a fighter of the other people joins
//! its own people's side. When the battle settles every unit of the losing side goes home; the
//! winning side's units resume the march they broke off.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use super::muster::{muster, Bare, MusterInput};
use super::round::{fight_turn, rest_overnight, Bodies, RoundContext};
use super::system::{battle_seed, weapons_on_hand, CampParts};
use super::unit_battle::{attacker_line, send_home_here, PartyParts, UnitPass};
use super::{
    Attacker, Battle, BattleGroup, BattleId, BattleOutcome, BattleSite, Battles, GroupKind,
    GroupOrder,
};
use crate::army::{MarchPhase, MarchTarget, OrderOfBattle, UnitId};
use crate::belief::BeliefRegistry;
use crate::components::{BandId, ExpeditionMission, ExpeditionPhase, ResidentBand, Tile};
use crate::equipment_config::WearQuantum;
use crate::grid_utils::hex_distance_wrapped;
use crate::orders::FactionId;
use crate::resources::{CommandEventKind, CommandEventLog};
use crate::scalar::scalar_from_f32;

/// One away unit that could meet another.
struct Roamer {
    unit: UnitId,
    faction: FactionId,
    tile: UVec2,
    returning: bool,
}

/// Open the battles contact makes, then fight every battle in the open. See the module docs.
#[allow(clippy::too_many_arguments)]
pub(super) fn resolve_field_battles(
    pass: &UnitPass,
    battles: &mut Battles,
    oob: &mut OrderOfBattle,
    bands: &mut Query<CampParts, With<ResidentBand>>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
    belief: &mut BeliefRegistry,
    event_log: &mut CommandEventLog,
) {
    let party_of: BTreeMap<UnitId, Entity> = parties
        .iter()
        .filter_map(|(entity, expedition, ..)| match &expedition.mission {
            ExpeditionMission::Attack { unit, .. } => Some((*unit, entity)),
            _ => None,
        })
        .collect();
    open_field_battles(
        pass, battles, oob, &party_of, bands, parties, tiles, event_log,
    );
    let ids: Vec<BattleId> = battles
        .by_id
        .values()
        .filter(|b| matches!(b.site, BattleSite::Field { .. }) && b.outcome.is_none())
        .map(|b| b.id)
        .collect();
    for id in ids {
        fight_field(
            pass, id, battles, oob, &party_of, bands, parties, belief, event_log,
        );
    }
}

/// Every unit that is away, out of camp and not in a battle, with the hex its party stands on.
fn roamers(
    oob: &OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
) -> Vec<Roamer> {
    let mut out = Vec::new();
    for (id, unit) in &oob.units {
        let Some(march) = unit.march.as_ref() else {
            continue;
        };
        let returning = match march.phase {
            MarchPhase::Marching
            | MarchPhase::AtGates { .. }
            | MarchPhase::HoldingSource { .. } => false,
            MarchPhase::Returning => true,
            // A chaser that has walked up to what it follows halts `Arrived`; it is still in
            // contact with it.
            MarchPhase::Arrived
                if matches!(
                    march.target,
                    MarchTarget::Army { .. }
                        | MarchTarget::Recon { .. }
                        | MarchTarget::Headquarters { .. }
                ) =>
            {
                false
            }
            _ => continue,
        };
        let Some(party) = party_of.get(id) else {
            continue;
        };
        let Ok((_, _, cohort, _)) = parties.get_mut(*party) else {
            continue;
        };
        if cohort.fight_pool() == 0 {
            continue;
        }
        let Ok(tile) = tiles.get(cohort.current_tile) else {
            continue;
        };
        out.push(Roamer {
            unit: *id,
            faction: unit.faction,
            tile: tile.position,
            returning,
        });
    }
    out
}

/// **Who is in contact with whom.** Pair the lowest unit id first; units in contact with a fighter
/// of the other people join that fight on their own people's side.
#[allow(clippy::too_many_arguments)]
fn open_field_battles(
    pass: &UnitPass,
    battles: &mut Battles,
    oob: &mut OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    bands: &mut Query<CampParts, With<ResidentBand>>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
    event_log: &mut CommandEventLog,
) {
    let combat = pass.configs.combat.get();
    let radius = combat.war.contact_radius;
    let (width, wrap) = (pass.grid.width, pass.grid.wrap);
    let near = |a: UVec2, b: UVec2| hex_distance_wrapped(a, b, width, wrap) <= radius;
    let mut free = roamers(oob, party_of, parties, tiles);
    // A chaser of an army at the gates of its own people's camp is on its way to defend that camp
    // (`war::advance_war`): it is no roamer, and the camp battle takes it in on the defending side.
    let camp_owner: BTreeMap<BandId, FactionId> = bands
        .iter()
        .map(|(_, id, cohort, ..)| (*id, cohort.faction))
        .collect();
    free.retain(|r| {
        !oob.camp_besieged_by_target_of(r.unit)
            .is_some_and(|band| camp_owner.get(&band) == Some(&r.faction))
    });
    let tile_of: BTreeMap<UnitId, UVec2> = free.iter().map(|r| (r.unit, r.tile)).collect();
    let position = |unit: UnitId| tile_of.get(&unit).copied();

    // A chaser that reaches a recon party skirmishes with it for the turn.
    let chasers: Vec<super::recon::Chaser> = free
        .iter()
        .map(|r| super::recon::Chaser {
            unit: r.unit,
            faction: r.faction,
            tile: r.tile,
        })
        .collect();
    let skirmished = super::recon::resolve_recon_skirmishes(
        pass,
        oob,
        party_of,
        parties,
        tiles,
        &chasers,
        event_log,
        &|unit, oob, parties| {
            let combat = pass.configs.combat.get();
            let person = pass.configs.creatures.get().person();
            let equipment = pass.configs.equipment.get();
            let (_, _, cohort, gear) = parties.get_mut(*party_of.get(&unit)?).ok()?;
            let weapons = gear
                .as_deref()
                .map(|wear| weapons_on_hand(&equipment, wear, &BTreeMap::new()))
                .unwrap_or_default();
            let orders = oob.effective_orders(unit, &combat.battle).0;
            let mut group = muster(&MusterInput {
                warriors: cohort.fight_pool() as f32,
                defence_share: orders.defence_share,
                workers_in_camp: 0.0,
                militia: 0.0,
                weapons: &weapons,
                bare: Bare {
                    attack: person.attack,
                    defense: person.defense,
                },
                army_order: GroupOrder::Hold,
                front: orders.front,
                pursuit: orders.pursue,
                battle: &combat.battle,
            })
            .army;
            group.kind = GroupKind::Unit;
            group.unit = Some(unit);
            Some(group)
        },
    );
    free.retain(|r| !skirmished.contains(&r.unit));
    // A chaser that reaches its target fights it whatever the target is doing.
    let chasing = chase_contacts(
        pass, battles, oob, party_of, bands, parties, tiles, &free, event_log,
    );
    free.retain(|r| !chasing.contains(&r.unit));

    // A unit in contact with a fighter of the other people joins a battle already under way.
    let mut joined: Vec<(BattleId, UnitId)> = Vec::new();
    for roamer in &free {
        let found = battles.by_id.values().find(|battle| {
            matches!(battle.site, BattleSite::Field { .. })
                && battle.outcome.is_none()
                && side_of(battle, oob, roamer.faction).is_some()
                && battle.groups.iter().any(|group| {
                    group.unit.is_some_and(|u| {
                        oob.units
                            .get(&u)
                            .is_some_and(|o| o.faction != roamer.faction)
                            && fighter_tile(u, party_of, parties, tiles)
                                .is_some_and(|tile| near(tile, roamer.tile))
                    })
                })
        });
        if let Some(battle) = found {
            joined.push((battle.id, roamer.unit));
        }
    }
    let in_a_battle: BTreeSet<UnitId> = joined.iter().map(|(_, u)| *u).collect();
    for (battle_id, unit) in joined {
        let Some(roamer) = free.iter().find(|r| r.unit == unit) else {
            continue;
        };
        let (faction, tile, returning) = (roamer.faction, roamer.tile, roamer.returning);
        let Some(group) = unit_group(pass, oob, party_of, parties, unit) else {
            continue;
        };
        let Some(battle) = battles.by_id.get_mut(&battle_id) else {
            continue;
        };
        let holds_side = side_of(battle, oob, faction).unwrap_or(false);
        battle.groups.push(BattleGroup {
            holds_side,
            ..group
        });
        meet(oob, parties, party_of, unit, returning);
        announce(
            pass.tick,
            event_log,
            oob,
            battle.id,
            tile,
            &[unit],
            "A force joins the fighting in the open",
        );
    }
    free.retain(|r| !in_a_battle.contains(&r.unit));

    // The rest pair off, lowest id first.
    let mut placed: BTreeSet<UnitId> = BTreeSet::new();
    let order: Vec<UnitId> = free.iter().map(|r| r.unit).collect();
    for opener in order {
        if placed.contains(&opener) {
            continue;
        }
        let Some(first) = free.iter().find(|r| r.unit == opener) else {
            continue;
        };
        let opener_faction = first.faction;
        let opener_tile = first.tile;
        let Some(rival) = free.iter().find(|r| {
            r.unit != opener
                && r.faction != opener_faction
                && !placed.contains(&r.unit)
                && near(r.tile, opener_tile)
        }) else {
            continue;
        };
        let rival_faction = rival.faction;
        let mut side_a = vec![opener];
        let mut side_b = vec![rival.unit];
        placed.insert(opener);
        placed.insert(rival.unit);
        // Others in contact with the other people's fighters join their own people's side.
        loop {
            let mut grew = false;
            for r in &free {
                if placed.contains(&r.unit) {
                    continue;
                }
                let (own, other) = if r.faction == opener_faction {
                    (&mut side_a, &side_b)
                } else if r.faction == rival_faction {
                    (&mut side_b, &side_a)
                } else {
                    continue;
                };
                let in_contact = other
                    .iter()
                    .any(|u| position(*u).is_some_and(|tile| near(tile, r.tile)));
                if in_contact {
                    own.push(r.unit);
                    placed.insert(r.unit);
                    grew = true;
                }
            }
            if !grew {
                break;
            }
        }
        let mut groups = Vec::new();
        let mut members = Vec::new();
        for (unit, holds_side) in side_a
            .iter()
            .map(|u| (*u, false))
            .chain(side_b.iter().map(|u| (*u, true)))
        {
            let Some(group) = unit_group(pass, oob, party_of, parties, unit) else {
                continue;
            };
            groups.push(BattleGroup {
                holds_side,
                ..group
            });
            members.push(unit);
        }
        if !groups.iter().any(|g| !g.holds_side) || !groups.iter().any(|g| g.holds_side) {
            continue;
        }
        let id = battles.begin_at(
            BattleSite::Field { tile: opener_tile },
            Attacker::Unit {
                faction: opener_faction,
                unit: opener,
            },
            pass.tick,
            groups,
        );
        for unit in &members {
            let returning = free
                .iter()
                .find(|r| r.unit == *unit)
                .is_some_and(|r| r.returning);
            meet(oob, parties, party_of, *unit, returning);
        }
        announce(
            pass.tick,
            event_log,
            oob,
            id,
            opener_tile,
            &members,
            "Marching forces meet in the open and the fighting begins",
        );
    }
}

/// The hex a fighting unit's party stands on.
fn fighter_tile(
    unit: UnitId,
    party_of: &BTreeMap<UnitId, Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
) -> Option<UVec2> {
    let party = party_of.get(&unit)?;
    let (_, _, cohort, _) = parties.get_mut(*party).ok()?;
    tiles.get(cohort.current_tile).ok().map(|t| t.position)
}

/// Which side of a field battle `faction` is on: `Some(false)` the attacking people's, `Some(true)`
/// the other's, `None` a third people (it has no side to join).
fn side_of(battle: &Battle, oob: &OrderOfBattle, faction: FactionId) -> Option<bool> {
    battle
        .groups
        .iter()
        .filter_map(|g| g.unit.map(|u| (u, g.holds_side)))
        .find_map(|(u, holds_side)| {
            oob.units
                .get(&u)
                .filter(|o| o.faction == faction)
                .map(|_| holds_side)
        })
}

/// Muster the unit's party as a Unit group.
fn unit_group(
    pass: &UnitPass,
    oob: &OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    unit: UnitId,
) -> Option<BattleGroup> {
    let combat = pass.configs.combat.get();
    let person = pass.configs.creatures.get().person();
    let equipment = pass.configs.equipment.get();
    let (_, _, cohort, gear) = parties.get_mut(*party_of.get(&unit)?).ok()?;
    if cohort.fight_pool() == 0 {
        return None;
    }
    let weapons = gear
        .as_deref()
        .map(|wear| weapons_on_hand(&equipment, wear, &BTreeMap::new()))
        .unwrap_or_default();
    let orders = oob.effective_orders(unit, &combat.battle).0;
    let mut group = muster(&MusterInput {
        warriors: cohort.fight_pool() as f32,
        defence_share: orders.defence_share,
        workers_in_camp: 0.0,
        militia: 0.0,
        weapons: &weapons,
        bare: Bare {
            attack: person.attack,
            defense: person.defense,
        },
        army_order: GroupOrder::Hold,
        front: orders.front,
        pursuit: orders.pursue,
        battle: &combat.battle,
    })
    .army;
    group.kind = GroupKind::Unit;
    group.unit = Some(unit);
    Some(group)
}

/// Hold a unit and its party where they stand: the party waits as the camp assault's does.
fn meet(
    oob: &mut OrderOfBattle,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    party_of: &BTreeMap<UnitId, Entity>,
    unit: UnitId,
    returning: bool,
) {
    if let Some(march) = oob.units.get_mut(&unit).and_then(|u| u.march.as_mut()) {
        march.phase = MarchPhase::Meeting { returning };
    }
    if let Some(party) = party_of.get(&unit) {
        if let Ok((_, mut expedition, ..)) = parties.get_mut(*party) {
            expedition.phase = ExpeditionPhase::AwaitingOrders;
        }
    }
}

/// A feed line to every people with a unit in `units`.
pub(super) fn announce(
    tick: u64,
    event_log: &mut CommandEventLog,
    oob: &OrderOfBattle,
    battle: BattleId,
    tile: UVec2,
    units: &[UnitId],
    label: &str,
) {
    let peoples: BTreeSet<FactionId> = units
        .iter()
        .filter_map(|u| oob.units.get(u).map(|o| o.faction))
        .collect();
    let list = units
        .iter()
        .map(|u| u.0.to_string())
        .collect::<Vec<_>>()
        .join(",");
    for people in peoples {
        event_log.push(attacker_line(
            tick,
            CommandEventKind::BattleStarted,
            people,
            label.to_string(),
            format!(
                "battle={} field={},{} units={}",
                battle.0, tile.x, tile.y, list
            ),
        ));
    }
}

/// Fight one battle in the open for the turn, apply the losses, and settle it if it ended.
#[allow(clippy::too_many_arguments)]
fn fight_field(
    pass: &UnitPass,
    battle_id: BattleId,
    battles: &mut Battles,
    oob: &mut OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    bands: &mut Query<CampParts, With<ResidentBand>>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    belief: &mut BeliefRegistry,
    event_log: &mut CommandEventLog,
) {
    let tick = pass.tick;
    let combat = pass.configs.combat.get();
    let person = pass.configs.creatures.get().person();
    let equipment = pass.configs.equipment.get();
    let belief_cfg = pass.configs.belief.get();
    let Some(battle) = battles.by_id.get_mut(&battle_id) else {
        return;
    };
    let BattleSite::Field { tile: site } = battle.site else {
        return;
    };
    // A group whose unit is no longer in the meeting (recalled, or its party gone) leaves the field.
    let mut fielded: Vec<(usize, UnitId, Entity)> = Vec::new();
    for (index, group) in battle.groups.iter_mut().enumerate() {
        let Some(unit) = group.unit else { continue };
        let meeting = oob
            .units
            .get(&unit)
            .and_then(|u| u.march.as_ref())
            .is_some_and(|march| matches!(march.phase, MarchPhase::Meeting { .. }));
        match party_of.get(&unit).filter(|_| meeting) {
            Some(party) => fielded.push((index, unit, *party)),
            None => group.broken = true,
        }
    }
    let ctx = RoundContext {
        bodies: Bodies {
            people: person,
            pack: person,
        },
        combat: &combat.tuning(),
        battle: &combat.battle,
        movement: crate::movement::MovementTuning::from_labor(&pass.configs.labor.get()),
        grid: pass.grid,
        camp: site,
        pack_speed: 0.0,
        hidden: 0.0,
        seed: battle_seed(pass.map_seed, tick, battle_id),
        turn: tick,
        people_tire_rate: pass.configs.creatures.get().person_tire_rate(),
        pack_tire_rate: pass.configs.creatures.get().person_tire_rate(),
    };
    if battle.started_turn < tick {
        rest_overnight(battle, &combat.battle);
    }
    // Skill in: each group works on a copy of its home band's army skill.
    let homes: Vec<Option<Entity>> = fielded
        .iter()
        .map(|(_, _, party)| {
            parties
                .get_mut(*party)
                .ok()
                .map(|(_, expedition, ..)| expedition.home_band)
        })
        .collect();
    for ((index, ..), home) in fielded.iter().zip(&homes) {
        battle.groups[*index].skill = home
            .and_then(|h| bands.get_mut(h).ok())
            .map_or(0.0, |(_, _, _, alloc, _)| alloc.skill.army);
    }
    for (index, unit, _) in &fielded {
        battle.groups[*index].lead = pass.leads.unit(*unit);
    }
    let reports = fight_turn(battle, &ctx);
    // One line per people, summing its groups: (killed, wounded) by people.
    let mut losses: BTreeMap<FactionId, (f32, f32)> = BTreeMap::new();
    for ((index, unit, party), home) in fielded.iter().zip(&homes) {
        if let Some((_, _, _, mut alloc, _)) = home.and_then(|h| bands.get_mut(h).ok()) {
            alloc.skill.army = battle.groups[*index].skill;
        }
        let killed: f32 = reports.iter().map(|r| r.losses[*index].killed).sum();
        let Ok((_, _, mut cohort, mut gear)) = parties.get_mut(*party) else {
            continue;
        };
        let died = cohort.apply_combat_casualties(scalar_from_f32(killed));
        let hurt: f32 = reports.iter().map(|r| r.losses[*index].wounded).sum();
        cohort.apply_wounded(
            scalar_from_f32(hurt),
            scalar_from_f32(hurt),
            crate::wounds::wound_clock(combat.war.wound_heal_turns),
        );
        belief.credit_deaths(site, died.to_f32(), &belief_cfg);
        if let Some(found) = oob.units.get_mut(unit) {
            found.sent = cohort.work_pool();
        }
        if let Some(wear) = gear.as_mut() {
            for tally in reports
                .iter()
                .flat_map(|report| &report.strikes)
                .filter(|t| t.index == *index)
            {
                if let Some(item) = tally.weapon.as_deref() {
                    wear.wear_item_in_battle(&equipment, item, WearQuantum::Strike, tally.strikes);
                }
            }
        }
        if let Some(people) = oob.units.get(unit).map(|u| u.faction) {
            let entry = losses.entry(people).or_default();
            entry.0 += killed;
            entry.1 += hurt;
        }
    }
    // Each people's other side is every other people's groups (a meeting has two).
    let total: (f32, f32) = losses
        .values()
        .fold((0.0, 0.0), |a, b| (a.0 + b.0, a.1 + b.1));
    for (people, (killed, wounded)) in &losses {
        event_log.push(attacker_line(
            tick,
            CommandEventKind::BattleRound,
            *people,
            format!("{} of the march fell in the open", killed.round() as u32),
            format!(
                "battle={} field={},{} rounds={} {}",
                battle_id.0,
                site.x,
                site.y,
                reports.len(),
                super::system::round_tally(
                    *killed,
                    *wounded,
                    (total.0 - killed, total.1 - wounded)
                )
            ),
        ));
    }
    let peoples: BTreeSet<FactionId> = battle
        .groups
        .iter()
        .filter_map(|g| g.unit)
        .filter_map(|u| oob.units.get(&u).map(|o| o.faction))
        .collect();
    for report in &reports {
        for (gi, _) in report.losses.iter().enumerate().filter(|(_, l)| l.broke) {
            for people in &peoples {
                event_log.push(attacker_line(
                    tick,
                    CommandEventKind::BattleGroupBroke,
                    *people,
                    "A force broke in the open".to_string(),
                    format!(
                        "battle={} field={},{} index={gi}",
                        battle_id.0, site.x, site.y
                    ),
                ));
            }
        }
    }
    // A unit whose group broke, or was ordered off the field, goes home at once.
    let leaving: Vec<UnitId> = battle
        .groups
        .iter()
        .filter(|g| g.broken)
        .filter_map(|g| g.unit)
        .collect();
    for unit in leaving {
        if is_meeting(oob, unit) {
            send_home_here(unit, oob, party_of, parties);
        }
    }
    let Some(outcome) = reports.iter().rev().find_map(|report| report.outcome) else {
        return;
    };
    battle.outcome = Some(outcome);
    let label = match outcome {
        BattleOutcome::CampTaken => "The attacking force held the field",
        BattleOutcome::CampHeld => "The other force held the field",
        BattleOutcome::Spared => "Both forces broke; the field is left",
    };
    for people in &peoples {
        event_log.push(attacker_line(
            tick,
            CommandEventKind::BattleEnded,
            *people,
            label.to_string(),
            format!(
                "battle={} field={},{} outcome={:?} rounds={}",
                battle_id.0, site.x, site.y, outcome, battle.rounds_fought
            ),
        ));
    }
    super::unit_battle::record_last_battle(tick, battle, oob);
    // Whoever still stands resumes the march it broke off.
    for group in &battle.groups {
        let Some(unit) = group.unit else { continue };
        let Some(MarchPhase::Meeting { returning }) = oob
            .units
            .get(&unit)
            .and_then(|u| u.march.as_ref())
            .map(|m| m.phase)
        else {
            continue;
        };
        if group.broken {
            send_home_here(unit, oob, party_of, parties);
        } else {
            resume(oob, parties, party_of, unit, returning);
        }
    }
}

fn is_meeting(oob: &OrderOfBattle, unit: UnitId) -> bool {
    oob.units
        .get(&unit)
        .and_then(|u| u.march.as_ref())
        .is_some_and(|m| matches!(m.phase, MarchPhase::Meeting { .. }))
}

/// A winner walks on: toward its target, or home if it was already walking home.
pub(super) fn resume(
    oob: &mut OrderOfBattle,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    party_of: &BTreeMap<UnitId, Entity>,
    unit: UnitId,
    returning: bool,
) {
    let (march, expedition) = if returning {
        (MarchPhase::Returning, ExpeditionPhase::Returning)
    } else {
        (MarchPhase::Marching, ExpeditionPhase::Outbound)
    };
    if let Some(state) = oob.units.get_mut(&unit).and_then(|u| u.march.as_mut()) {
        state.phase = march;
    }
    if let Some(party) = party_of.get(&unit) {
        if let Ok((_, mut exp, ..)) = parties.get_mut(*party) {
            exp.phase = expedition;
        }
    }
}

/// The away soldier unit that guards `unit`'s headquarters: the lowest-id one of its people with a
/// fit soldier on the headquarters' hex.
fn headquarters_guard(
    oob: &OrderOfBattle,
    unit: UnitId,
    party_of: &BTreeMap<UnitId, Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
) -> Option<UnitId> {
    let served = oob.units.get(&unit)?;
    let at = served.headquarters?.tile;
    oob.units
        .iter()
        .find(|(id, guard)| {
            guard.faction == served.faction
                && guard.holds_soldiers()
                && guard.march.is_some()
                && fighter_tile(**id, party_of, parties, tiles) == Some(at)
                && party_of
                    .get(id)
                    .and_then(|party| parties.get_mut(*party).ok())
                    .is_some_and(|(_, _, cohort, _)| cohort.fight_pool() > 0)
        })
        .map(|(id, _)| *id)
}

/// **A chaser reaches its target.** A unit whose march targets an enemy army (or a headquarters,
/// whose guard is then the army) and that stands within
/// `war.contact_radius` of it fights it in whatever phase the target is in (a target that is itself
/// marching or returning is paired by the ordinary contact pass):
/// - the target is in an unsettled battle, or waits at a camp where one is under way: in the open
///   the chaser joins the side opposite the target's; at a camp of the chaser's own people it joins
///   the defending side (a relief); at any other camp it keeps its distance;
/// - the target waits at one of the chaser's own camps and no battle is under way there yet: the
///   chaser waits, the camp pass opens the battle this turn and the chaser joins it next;
/// - otherwise (halted anywhere, or waiting on a victory order) the two fight a field battle with
///   the chaser attacking.
///
/// Returns the units that were placed.
#[allow(clippy::too_many_arguments)]
fn chase_contacts(
    pass: &UnitPass,
    battles: &mut Battles,
    oob: &mut OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    bands: &mut Query<CampParts, With<ResidentBand>>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
    free: &[Roamer],
    event_log: &mut CommandEventLog,
) -> BTreeSet<UnitId> {
    let radius = pass.configs.combat.get().war.contact_radius;
    let (width, wrap) = (pass.grid.width, pass.grid.wrap);
    let mut placed = BTreeSet::new();
    for chaser in free {
        if placed.contains(&chaser.unit) {
            continue;
        }
        let target = match oob
            .units
            .get(&chaser.unit)
            .and_then(|u| u.march.as_ref())
            .map(|m| m.target.clone())
        {
            Some(MarchTarget::Army { unit, .. }) => Some(unit),
            Some(MarchTarget::Headquarters { unit, .. }) => {
                headquarters_guard(oob, unit, party_of, parties, tiles)
            }
            _ => None,
        };
        let Some(target) = target else {
            continue;
        };
        let Some(target_march) = oob.units.get(&target).and_then(|u| u.march.clone()) else {
            continue;
        };
        if matches!(
            target_march.phase,
            MarchPhase::Marching | MarchPhase::AtGates { .. } | MarchPhase::Returning
        ) {
            continue;
        }
        let near = fighter_tile(target, party_of, parties, tiles)
            .is_some_and(|tile| hex_distance_wrapped(tile, chaser.tile, width, wrap) <= radius);
        if !near {
            continue;
        }
        let camp_owner = |band: BandId| {
            bands
                .iter()
                .find(|(_, id, ..)| **id == band)
                .map(|(_, _, cohort, ..)| cohort.faction)
        };
        let waiting_at = target_march
            .target
            .band()
            .filter(|_| target_march.phase == MarchPhase::Arrived);
        let battle_id = battles.of_unit(target).map(|b| b.id).or_else(|| {
            waiting_at.and_then(|band| {
                battles
                    .at_camp(band)
                    .filter(|b| b.outcome.is_none())
                    .map(|b| b.id)
            })
        });
        let Some(battle_id) = battle_id else {
            if waiting_at.and_then(camp_owner) == Some(chaser.faction) {
                continue;
            }
            // No battle to join: a field battle, the chaser attacking.
            let (Some(own), Some(theirs)) = (
                unit_group(pass, oob, party_of, parties, chaser.unit),
                unit_group(pass, oob, party_of, parties, target),
            ) else {
                continue;
            };
            let id = battles.begin_at(
                BattleSite::Field { tile: chaser.tile },
                Attacker::Unit {
                    faction: chaser.faction,
                    unit: chaser.unit,
                },
                pass.tick,
                vec![
                    BattleGroup {
                        holds_side: false,
                        ..own
                    },
                    BattleGroup {
                        holds_side: true,
                        ..theirs
                    },
                ],
            );
            meet(oob, parties, party_of, chaser.unit, chaser.returning);
            meet(oob, parties, party_of, target, false);
            announce(
                pass.tick,
                event_log,
                oob,
                id,
                chaser.tile,
                &[chaser.unit, target],
                "A force overtakes the army it chased and the fighting begins",
            );
            placed.insert(chaser.unit);
            continue;
        };
        let Some(battle) = battles.by_id.get(&battle_id) else {
            continue;
        };
        let target_holds = battle
            .groups
            .iter()
            .find(|g| g.unit == Some(target))
            .is_some_and(|g| g.holds_side);
        let camp = battle.site.camp();
        let announce_at = match battle.site {
            BattleSite::Field { tile } => tile,
            BattleSite::Camp(_) => chaser.tile,
        };
        let (holds_side, label) = match camp {
            None => (!target_holds, "A force joins the fighting in the open"),
            Some(band) if camp_owner(band) == Some(chaser.faction) => {
                (true, "A relieving force joins the defence of the camp")
            }
            Some(_) => continue,
        };
        let Some(group) = unit_group(pass, oob, party_of, parties, chaser.unit) else {
            continue;
        };
        if let Some(battle) = battles.by_id.get_mut(&battle_id) {
            battle.groups.push(BattleGroup {
                holds_side,
                ..group
            });
        }
        if camp.is_some() {
            engage(oob, parties, party_of, chaser.unit);
        } else {
            meet(oob, parties, party_of, chaser.unit, chaser.returning);
        }
        announce(
            pass.tick,
            event_log,
            oob,
            battle_id,
            announce_at,
            &[chaser.unit],
            label,
        );
        placed.insert(chaser.unit);
    }
    placed
}

/// Hold a unit and its party where they stand as a fighter in a camp's battle.
fn engage(
    oob: &mut OrderOfBattle,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    party_of: &BTreeMap<UnitId, Entity>,
    unit: UnitId,
) {
    if let Some(march) = oob.units.get_mut(&unit).and_then(|u| u.march.as_mut()) {
        march.phase = MarchPhase::Engaged;
    }
    if let Some(party) = party_of.get(&unit) {
        if let Ok((_, mut expedition, ..)) = parties.get_mut(*party) {
            expedition.phase = ExpeditionPhase::AwaitingOrders;
        }
    }
}
