//! **A marching unit fights a rival camp** — the war half of [`super::resolve_battles`]
//! (`.claude/rules/core_sim/battles.md` -> "War between peoples").
//!
//! [`resolve_unit_battles`] runs first in the system, per camp in `BandId` order: it opens a battle
//! where a unit of another people has arrived and none is unsettled, fights the turn's rounds of every
//! camp whose battle has a marching attacker, and settles what the end of the battle means for each
//! unit (home, or waiting for the victory order). A pack battle is left to the rest of the system.

use std::collections::BTreeMap;

use bevy::prelude::*;

use super::muster::{muster, Bare, MusterInput};
use super::round::{fight_turn, rest_overnight, Bodies, RoundContext};
use super::surprise::{is_surprised, WorldView};
use super::system::{
    army_skill_mix, battle_seed, camp_muster, credit_army_skill, end_battle, garrison_of, line,
    raised_row, record_last_camp_battle, round_tally, scaled_skill_change, settle_camp,
    weapons_on_hand, BattleConfigs, Camp, CampParts, HqHeads, Settle, TurnTotals,
};
use super::{
    Attacker, Battle, BattleGroup, BattleId, BattleOutcome, Battles, GroupKind, GroupOrder,
};
use crate::army::{MarchPhase, OrderOfBattle, UnitId};
use crate::belief::BeliefRegistry;
use crate::components::{
    BandEquipment, BandId, Expedition, ExpeditionMission, ExpeditionPhase, PopulationCohort,
    ResidentBand, Tile,
};
use crate::equipment_config::WearQuantum;
use crate::grid_utils::hex_distance_wrapped;
use crate::movement::at_target_tiles;
use crate::movement::MovementGrid;
use crate::orders::FactionId;
use crate::resources::{CommandEventEntry, CommandEventKind, CommandEventLog};
use crate::scalar::scalar_from_f32;

/// What the system reads and writes of one marching party. It has no [`ResidentBand`], which keeps
/// the query disjoint from the bands'.
pub(super) type PartyParts = (
    Entity,
    &'static mut Expedition,
    &'static mut PopulationCohort,
    Option<&'static mut BandEquipment>,
);

/// What the pass needs besides the world's queries.
pub(super) struct UnitPass<'a> {
    pub configs: &'a BattleConfigs<'a>,
    pub grid: MovementGrid,
    pub map_seed: u64,
    pub tick: u64,
    pub visibility: Option<&'a crate::visibility::VisibilityLedger>,
    /// Every detached party by its durable id (a recon party is chased by it).
    pub recon_parties: &'a BTreeMap<BandId, Entity>,
    /// The units that walked this turn (`war::MarchedThisTurn`): they attack no recon party.
    pub marched: &'a std::collections::BTreeSet<UnitId>,
    /// What leaders add to each unit this turn.
    pub leads: &'a crate::leader_help::Leads,
    /// **Skirmishes this pass fought**, for the hostility system to read (the pass has no world).
    pub skirmishes: &'a std::cell::RefCell<Vec<crate::hostility::SkirmishTrigger>>,
}

/// A feed line for the attacking people, who do not own the camp's band.
pub(super) fn attacker_line(
    tick: u64,
    kind: CommandEventKind,
    faction: FactionId,
    label: String,
    detail: String,
) -> CommandEventEntry {
    CommandEventEntry::new(tick, kind, faction, label, Some(detail))
}

/// Turn a unit's party for home from inside a system (the exclusive `send_home` needs a `World`).
pub(super) fn send_home_here(
    unit: UnitId,
    oob: &mut OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
) {
    if let Some(party) = party_of.get(&unit) {
        if let Ok((_, mut expedition, ..)) = parties.get_mut(*party) {
            expedition.phase = ExpeditionPhase::Returning;
        }
    }
    if let Some(march) = oob.units.get_mut(&unit).and_then(|u| u.march.as_mut()) {
        march.phase = MarchPhase::Returning;
    }
}

/// Whether the unit's party has a soldier fit to fight (`fight_pool`, wounded left out).
pub(super) fn has_fit_soldier(
    party: Option<&Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
) -> bool {
    party
        .and_then(|party| parties.get_mut(*party).ok())
        .is_some_and(|(_, _, cohort, _)| cohort.fight_pool() > 0)
}

/// Open and fight every battle with a marching attacker. See the module docs.
#[allow(clippy::too_many_arguments)]
pub(super) fn resolve_unit_battles(
    pass: &UnitPass,
    battles: &mut Battles,
    oob: &mut OrderOfBattle,
    bands: &mut Query<CampParts, With<ResidentBand>>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
    belief: &mut BeliefRegistry,
    event_log: &mut CommandEventLog,
) {
    let combat = pass.configs.combat.get();
    let person = pass.configs.creatures.get().person();
    let equipment = pass.configs.equipment.get();
    let belief_cfg = pass.configs.belief.get();
    let tuning = combat.tuning();
    let tick = pass.tick;

    let party_of: BTreeMap<UnitId, Entity> = parties
        .iter()
        .filter_map(|(entity, expedition, ..)| match &expedition.mission {
            ExpeditionMission::Attack { unit, .. } => Some((*unit, entity)),
            _ => None,
        })
        .collect();
    let mut camps: Vec<(BandId, Entity)> = bands
        .iter()
        .map(|(entity, band_id, ..)| (*band_id, entity))
        .collect();
    camps.sort();

    super::field::resolve_field_battles(
        pass, battles, oob, bands, parties, tiles, belief, event_log,
    );

    for (camp_id, camp_entity) in camps {
        // ---- Opening ----
        if battles.at_camp(camp_id).is_none() {
            let force = garrison_of(camp_id, Some(&*oob), bands, &equipment);
            let Ok((_, _, cohort, alloc, _)) = bands.get_mut(camp_entity) else {
                continue;
            };
            let camp_faction = cohort.faction;
            let camp_tile = cohort.current_tile;
            let hq = HqHeads::of(
                Some(&*oob),
                camp_id,
                alloc.workers_on(&crate::LaborTarget::Warrior),
                tiles.get(camp_tile).ok().map(|t| t.position),
            );
            let camp = Camp::of(&cohort, &alloc, hq).garrisoned(&force);
            if camp.working <= 0.0 {
                continue;
            }
            let mut arrived: Vec<(UnitId, FactionId)> = oob
                .units
                .values()
                .filter(|unit| {
                    unit.faction != camp_faction
                        && party_of.contains_key(&unit.id)
                        && unit.march.as_ref().is_some_and(|march| {
                            march.target.band() == Some(camp_id)
                                && march.phase == MarchPhase::Arrived
                        })
                })
                .map(|unit| (unit.id, unit.faction))
                .collect();
            // A unit with no fit soldier never joins; a camp with none joining opens nothing.
            arrived.retain(|(id, _)| has_fit_soldier(party_of.get(id), parties));
            // The people of the lowest unit id opens; the rest of its units there join, the other
            // peoples' units wait.
            let Some(&(opener, people)) = arrived.first() else {
                continue;
            };
            let joining: Vec<UnitId> = arrived
                .iter()
                .filter(|(_, faction)| *faction == people)
                .map(|(id, _)| *id)
                .collect();

            let weapons = force.weapons.clone();
            let mustered = camp_muster(
                &camp,
                &alloc,
                oob.camp_orders(camp_id, &combat.battle),
                &weapons,
                Bare {
                    attack: person.attack,
                    defense: person.defense,
                },
                &combat.battle,
            );
            let militia_short = mustered.militia_short;
            let mut groups = mustered.into_groups();
            let mut party_tiles = Vec::new();
            for unit in &joining {
                let Ok((_, _, party_cohort, party_gear)) = parties.get_mut(party_of[unit]) else {
                    continue;
                };
                let weapons = party_gear
                    .as_deref()
                    .map(|wear| weapons_on_hand(&equipment, wear, &BTreeMap::new()))
                    .unwrap_or_default();
                let orders = oob.effective_orders(*unit, &combat.battle).0;
                let mut group = muster(&MusterInput {
                    warriors: party_cohort.fight_pool() as f32,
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
                group.unit = Some(*unit);
                groups.push(group);
                if let Ok(tile) = tiles.get(party_cohort.current_tile) {
                    party_tiles.push(tile.position);
                }
            }
            // **The camp's own people's units in place at the camp for this army** (they walked
            // there to defend it, `war::advance_war`) stand with the camp from the first round, each
            // as its own Unit group on the defending side.
            let camp_at = tiles.get(camp_tile).map(|t| t.position).ok();
            let assault_radius = combat.war.assault_radius;
            let movement = pass.configs.movement.get();
            let reliefs: Vec<UnitId> = oob
                .units
                .values()
                .filter(|unit| unit.faction == camp_faction && party_of.contains_key(&unit.id))
                .filter(|unit| {
                    unit.march
                        .as_ref()
                        .is_some_and(|march| march.phase == MarchPhase::Arrived)
                        && oob.camp_besieged_by_target_of(unit.id) == Some(camp_id)
                        && unit
                            .march
                            .as_ref()
                            .and_then(|march| march.target.army_unit())
                            .is_some_and(|target| joining.contains(&target))
                })
                .filter(|unit| {
                    if !has_fit_soldier(party_of.get(&unit.id), parties) {
                        return false;
                    }
                    let at = parties
                        .get_mut(party_of[&unit.id])
                        .ok()
                        .and_then(|(_, _, cohort, _)| tiles.get(cohort.current_tile).ok());
                    at.zip(tiles.get(camp_tile).ok()).is_some_and(|(at, camp)| {
                        hex_distance_wrapped(
                            at.position,
                            camp.position,
                            pass.grid.width,
                            pass.grid.wrap,
                        ) <= assault_radius
                            || at_target_tiles(&movement, pass.grid, at, camp)
                    })
                })
                .map(|unit| unit.id)
                .collect();
            for unit in &reliefs {
                let Ok((_, _, party_cohort, party_gear)) = parties.get_mut(party_of[unit]) else {
                    continue;
                };
                let weapons = party_gear
                    .as_deref()
                    .map(|wear| weapons_on_hand(&equipment, wear, &BTreeMap::new()))
                    .unwrap_or_default();
                let orders = oob.effective_orders(*unit, &combat.battle).0;
                let mut group = muster(&MusterInput {
                    warriors: party_cohort.fight_pool() as f32,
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
                group.unit = Some(*unit);
                group.holds_side = true;
                groups.push(group);
            }
            // A marching party has no turn-before position: it is unseen unless the camp's people
            // had one of its tiles in sight.
            let surprised = is_surprised(
                &WorldView {
                    visibility: pass.visibility,
                },
                camp_faction,
                &party_tiles,
            );
            let id = battles.begin_with(
                camp_id,
                Attacker::Unit {
                    faction: people,
                    unit: opener,
                },
                tick,
                groups,
            );
            if let Some(opened) = battles.by_id.get_mut(&id) {
                opened.surprise.defence = surprised;
                opened.defenders = force.units.clone();
            }
            for unit in joining.iter().chain(&reliefs) {
                if let Some(march) = oob.units.get_mut(unit).and_then(|u| u.march.as_mut()) {
                    march.phase = MarchPhase::Engaged;
                }
            }
            if !reliefs.is_empty() {
                if let Some(at) = camp_at {
                    super::field::announce(
                        tick,
                        event_log,
                        oob,
                        id,
                        at,
                        &reliefs,
                        "A relieving force stands with the camp from the first round",
                    );
                }
            }
            let detail = format!(
                "band={} battle={} units={}",
                camp_id.0,
                id.0,
                joining
                    .iter()
                    .map(|u| u.0.to_string())
                    .collect::<Vec<_>>()
                    .join(",")
            );
            event_log.push(line(
                tick,
                CommandEventKind::BattleStarted,
                camp_faction,
                camp_id,
                "A marching force attacks the camp".to_string(),
                detail.clone(),
            ));
            event_log.push(attacker_line(
                tick,
                CommandEventKind::BattleStarted,
                people,
                "The march reaches the camp and the fighting begins".to_string(),
                detail,
            ));
            if militia_short > 0.0 {
                event_log.push(line(
                    tick,
                    CommandEventKind::MilitiaShort,
                    camp_faction,
                    camp_id,
                    "Some of the militia have no weapon".to_string(),
                    format!(
                        "band={} battle={} short={:.3}",
                        camp_id.0, id.0, militia_short
                    ),
                ));
            }
        }

        // ---- Fighting ----
        let Some(battle_id) = battles
            .at_camp(camp_id)
            .filter(|battle| matches!(battle.attacker, Attacker::Unit { .. }))
            .map(|battle| battle.id)
        else {
            continue;
        };
        fight_camp(
            pass,
            battle_id,
            camp_id,
            camp_entity,
            battles,
            oob,
            &party_of,
            bands,
            parties,
            tiles,
            belief,
            event_log,
            (&combat, &tuning, &equipment, &belief_cfg, person),
        );
    }
}

/// Which unit groups are on which party, and which are still in the fight.
struct Fielded {
    index: usize,
    unit: UnitId,
    party: Entity,
}

#[allow(clippy::too_many_arguments)]
fn fight_camp(
    pass: &UnitPass,
    battle_id: BattleId,
    camp_id: BandId,
    camp_entity: Entity,
    battles: &mut Battles,
    oob: &mut OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    bands: &mut Query<CampParts, With<ResidentBand>>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
    belief: &mut BeliefRegistry,
    event_log: &mut CommandEventLog,
    (combat, tuning, equipment, belief_cfg, person): (
        &crate::combat_config::CombatConfig,
        &crate::combat::CombatTuning,
        &crate::equipment_config::EquipmentConfig,
        &crate::belief_config::BeliefConfig,
        crate::combat::CombatStats,
    ),
) {
    let tick = pass.tick;
    let Some(battle) = battles.by_id.get_mut(&battle_id) else {
        return;
    };
    let Attacker::Unit {
        faction: people, ..
    } = battle.attacker.clone()
    else {
        return;
    };
    // A group whose unit is no longer engaged (recalled, or its party gone) leaves the field.
    let mut fielded: Vec<Fielded> = Vec::new();
    for (index, group) in battle.groups.iter_mut().enumerate() {
        let Some(unit) = group.unit.filter(|_| group.kind == GroupKind::Unit) else {
            continue;
        };
        let engaged = oob
            .units
            .get(&unit)
            .and_then(|u| u.march.as_ref())
            .is_some_and(|march| march.phase == MarchPhase::Engaged);
        match party_of.get(&unit).filter(|_| engaged) {
            Some(party) => fielded.push(Fielded {
                index,
                unit,
                party: *party,
            }),
            None => group.broken = true,
        }
    }
    let force = garrison_of(camp_id, Some(&*oob), bands, equipment);
    let (camp_faction, camp_pos, camp) = {
        let Ok((_, _, cohort, alloc, _)) = bands.get_mut(camp_entity) else {
            return;
        };
        let Ok(pos) = tiles.get(cohort.current_tile).map(|t| t.position) else {
            return;
        };
        let hq = HqHeads::of(
            Some(&*oob),
            camp_id,
            alloc.workers_on(&crate::LaborTarget::Warrior),
            Some(pos),
        );
        (
            cohort.faction,
            pos,
            Camp::of(&cohort, &alloc, hq).garrisoned(&force),
        )
    };
    let attackers_fighting = battle
        .groups
        .iter()
        .any(|g| g.kind == GroupKind::Unit && !g.holds_side && super::is_fighting_group(g));
    if !attackers_fighting {
        end_battle(
            battle,
            BattleOutcome::CampHeld,
            "The attackers are gone",
            tick,
            camp_faction,
            camp_id,
            event_log,
        );
        record_defenders_battle(tick, battle, oob);
        return;
    }
    let militia_standing = battle
        .group(GroupKind::Militia)
        .map_or(0.0, BattleGroup::standing);
    let ctx = RoundContext {
        bodies: Bodies {
            people: person,
            pack: person,
        },
        combat: tuning,
        battle: &combat.battle,
        movement: crate::movement::MovementTuning::from_config(&pass.configs.movement.get()),
        camp: camp_pos,
        pack_speed: 0.0,
        hidden: (camp.in_camp() - militia_standing).max(0.0),
        seed: battle_seed(pass.map_seed, tick, battle_id),
        turn: tick,
        people_tire_rate: pass.configs.creatures.get().person_tire_rate(),
        pack_tire_rate: pass.configs.creatures.get().person_tire_rate(),
    };
    if battle.started_turn < tick {
        rest_overnight(battle, &combat.battle);
    }
    // Skill in: each Unit group works on a copy of its home band's army skill.
    let homes: Vec<Entity> = fielded
        .iter()
        .map(|f| {
            parties
                .get_mut(f.party)
                .map_or(camp_entity, |(_, expedition, ..)| expedition.home_band)
        })
        .collect();
    let unit_before: Vec<f32> = fielded
        .iter()
        .zip(&homes)
        .map(|(f, home)| {
            let skill = bands
                .get_mut(*home)
                .map_or(0.0, |(_, _, _, alloc, _)| alloc.skill.army);
            battle.groups[f.index].skill = skill;
            battle.groups[f.index].lead = pass.leads.unit(f.unit);
            skill
        })
        .collect();
    // The camp side: skill in, the rounds, casualties and weapon wear.
    let army_before = army_skill_mix(bands, camp_id, &force);
    let reports;
    let camp_totals;
    {
        let Ok((_, _, _, mut alloc, _)) = bands.get_mut(camp_entity) else {
            return;
        };
        for group in &mut battle.groups {
            if group.kind == GroupKind::Army {
                group.lead = pass.leads.group(&force.units);
            }
            match group.kind {
                GroupKind::Army => group.skill = army_before,
                GroupKind::Militia => group.skill = alloc.skill.militia,
                GroupKind::Pack | GroupKind::Unit => {}
            }
        }
        reports = fight_turn(battle, &ctx);
        let mut army_after = army_before;
        for group in &battle.groups {
            match group.kind {
                GroupKind::Army => army_after = group.skill,
                GroupKind::Militia => alloc.skill.militia = group.skill,
                GroupKind::Pack | GroupKind::Unit => {}
            }
        }
        credit_army_skill(
            bands,
            camp_id,
            &force,
            army_after - army_before,
            combat.battle.skill_max,
            Some(&*oob),
        );
        let totals = TurnTotals::of(&reports);
        // Warriors lost at the camp shake the band (`war.warrior_lost_morale_shock` each).
        let warriors_lost: f32 = reports
            .iter()
            .flat_map(|report| &report.losses)
            .filter(|loss| loss.kind == GroupKind::Army)
            .map(|loss| loss.killed)
            .sum();
        if let Ok((_, _, mut cohort, _, _)) = bands.get_mut(camp_entity) {
            cohort.pending_war_shock +=
                scalar_from_f32(warriors_lost * combat.war.warrior_lost_morale_shock);
        }
        settle_camp(
            bands,
            camp_id,
            &force,
            &reports,
            &totals,
            &Settle {
                equipment,
                belief: belief_cfg,
                wound_turns: combat.war.wound_heal_turns,
                camp_pos,
            },
            belief,
        );
        // Record the camp's last battle on its own cohort (#975), after the casualties settle.
        if let Ok((_, _, mut cohort, _, _)) = bands.get_mut(camp_entity) {
            record_last_camp_battle(
                &mut cohort,
                battle,
                tick,
                totals.people_wounded > 0.0,
                &combat.war,
            );
        }
        event_log.push(line(
            tick,
            CommandEventKind::BattleRound,
            camp_faction,
            camp_id,
            format!(
                "{} lives lost at the camp",
                totals.people_killed.round() as u32
            ),
            format!(
                "band={} battle={} rounds={} {}",
                camp_id.0,
                battle_id.0,
                reports.len(),
                round_tally(totals.people_killed, totals.people_wounded, totals.theirs()),
            ),
        ));
        camp_totals = totals;
    }
    // Skill out, and each unit group's dead and worn weapons come off its own party.
    // One line per attacking people, summing its groups: (killed, wounded) by people.
    let mut march_losses: BTreeMap<FactionId, (f32, f32)> = BTreeMap::new();
    for ((f, home), before) in fielded.iter().zip(&homes).zip(&unit_before) {
        // Only the party fought: its band's skill moves by the party's share of the band's army.
        if let Ok((_, band, cohort, mut alloc, _)) = bands.get_mut(*home) {
            let raised = cohort.fighting_warriors(raised_row(Some(&*oob), *band, &alloc));
            let change = battle.groups[f.index].skill - *before;
            let share = scaled_skill_change(change, battle.groups[f.index].start_count, raised);
            alloc.skill.army = (*before + share).clamp(0.0, combat.battle.skill_max);
        }
        let killed: f32 = reports
            .iter()
            .map(|report| report.losses[f.index].killed)
            .sum();
        let party_pos = parties
            .get_mut(f.party)
            .ok()
            .and_then(|(_, _, cohort, _)| tiles.get(cohort.current_tile).ok().map(|t| t.position));
        let Ok((_, _, mut cohort, mut gear)) = parties.get_mut(f.party) else {
            continue;
        };
        let died = cohort.apply_combat_casualties(scalar_from_f32(killed));
        // A marching party is all warriors: its wounded stay in the unit and do not fight.
        let hurt: f32 = reports
            .iter()
            .map(|report| report.losses[f.index].wounded)
            .sum();
        cohort.apply_wounded(
            scalar_from_f32(hurt),
            scalar_from_f32(hurt),
            crate::wounds::wound_clock(combat.war.wound_heal_turns),
        );
        if let Some(pos) = party_pos {
            belief.credit_deaths(pos, died.to_f32(), belief_cfg);
        }
        if let Some(unit) = oob.units.get_mut(&f.unit) {
            unit.sent = cohort.work_pool();
        }
        if let Some(wear) = gear.as_mut() {
            for tally in reports
                .iter()
                .flat_map(|report| &report.strikes)
                .filter(|t| t.index == f.index)
            {
                if let Some(item) = tally.weapon.as_deref() {
                    wear.wear_item_in_battle(equipment, item, WearQuantum::Strike, tally.strikes);
                }
            }
        }
        let own_people = oob.units.get(&f.unit).map_or(people, |u| u.faction);
        let entry = march_losses.entry(own_people).or_default();
        entry.0 += killed;
        entry.1 += hurt;
    }
    for (own_people, (killed, wounded)) in march_losses {
        event_log.push(attacker_line(
            tick,
            CommandEventKind::BattleRound,
            own_people,
            format!("{} of the march fell at the camp", killed.round() as u32),
            format!(
                "band={} battle={} rounds={} {}",
                camp_id.0,
                battle_id.0,
                reports.len(),
                round_tally(
                    killed,
                    wounded,
                    (camp_totals.people_killed, camp_totals.people_wounded)
                )
            ),
        ));
    }
    for report in &reports {
        for (gi, loss) in report.losses.iter().enumerate().filter(|(_, l)| l.broke) {
            let who = match loss.kind {
                GroupKind::Army => "The warriors broke",
                GroupKind::Militia => "The militia broke",
                GroupKind::Pack => "The pack fled",
                GroupKind::Unit => "The attackers broke",
            };
            let detail = format!(
                "band={} battle={} group={:?} index={gi}",
                camp_id.0, battle_id.0, loss.kind
            );
            event_log.push(line(
                tick,
                CommandEventKind::BattleGroupBroke,
                camp_faction,
                camp_id,
                who.to_string(),
                detail.clone(),
            ));
            event_log.push(attacker_line(
                tick,
                CommandEventKind::BattleGroupBroke,
                people,
                who.to_string(),
                detail,
            ));
        }
    }

    // A unit whose group broke, or was ordered off the field, goes home at once.
    let leaving: Vec<UnitId> = battle
        .groups
        .iter()
        .filter(|g| g.kind == GroupKind::Unit && g.broken)
        .filter_map(|g| g.unit)
        .collect();
    for unit in leaving {
        let engaged = oob
            .units
            .get(&unit)
            .and_then(|u| u.march.as_ref())
            .is_some_and(|march| march.phase == MarchPhase::Engaged);
        if engaged {
            send_home_here(unit, oob, party_of, parties);
        }
    }

    let Some(outcome) = reports.iter().rev().find_map(|report| report.outcome) else {
        return;
    };
    let label = match outcome {
        BattleOutcome::CampHeld => "The camp held",
        BattleOutcome::CampTaken => "The camp fell to the march",
        BattleOutcome::Spared => "Both sides broke; the camp is spared",
    };
    end_battle(
        battle,
        outcome,
        label,
        tick,
        camp_faction,
        camp_id,
        event_log,
    );
    event_log.push(attacker_line(
        tick,
        CommandEventKind::BattleEnded,
        people,
        label.to_string(),
        format!(
            "band={} battle={} outcome={:?} rounds={}",
            camp_id.0, battle_id.0, outcome, battle.rounds_fought
        ),
    ));
    if outcome == BattleOutcome::CampTaken {
        if let Ok((_, _, mut cohort, _, _)) = bands.get_mut(camp_entity) {
            cohort.pending_war_shock += scalar_from_f32(combat.war.camp_taken_morale_shock);
        }
    }
    record_last_battle(tick, battle, oob);
    settle_units(tick, outcome, battle, oob, party_of, parties);
}

/// **Stamp each unit's last-battle record** off its group's ledger once the battle has settled.
pub(super) fn record_last_battle(tick: u64, battle: &Battle, oob: &mut OrderOfBattle) {
    for group in &battle.groups {
        let Some(unit) = group.unit.and_then(|id| oob.units.get_mut(&id)) else {
            continue;
        };
        unit.last_battle = Some(crate::army::LastBattle {
            turn: tick,
            fallen: group.killed.round() as u32,
            strength: group.start_count.round() as u32,
        });
    }
    record_defenders_battle(tick, battle, oob);
}

/// **The same record for each unit that defended the camp from its station**: the camp's Army group
/// pools their soldiers, so each takes its share ([`Battle::defending_units`]).
pub(super) fn record_defenders_battle(tick: u64, battle: &Battle, oob: &mut OrderOfBattle) {
    for defender in battle.defending_units(oob) {
        if let Some(unit) = oob.units.get_mut(&defender.unit) {
            unit.last_battle = Some(crate::army::LastBattle {
                turn: tick,
                fallen: defender.fallen,
                strength: defender.fielded,
            });
        }
    }
}

/// **What a battle's end means for each unit.** The camp held (or both broke): every unit still
/// engaged turns for home. The camp was taken: a unit still standing waits at the camp for the
/// victory order, one that broke goes home.
fn settle_units(
    tick: u64,
    outcome: BattleOutcome,
    battle: &Battle,
    oob: &mut OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
) {
    for group in battle.groups.iter().filter(|g| g.kind == GroupKind::Unit) {
        let Some(unit) = group.unit else {
            continue;
        };
        let engaged = oob
            .units
            .get(&unit)
            .and_then(|u| u.march.as_ref())
            .is_some_and(|march| march.phase == MarchPhase::Engaged);
        if !engaged {
            continue;
        }
        if group.holds_side && !group.broken {
            // A relieving force that stood walks on toward the army it chased.
            super::field::resume(oob, parties, party_of, unit, false);
        } else if outcome == BattleOutcome::CampTaken && !group.broken && !group.holds_side {
            if let Some(march) = oob.units.get_mut(&unit).and_then(|u| u.march.as_mut()) {
                march.phase = MarchPhase::AwaitingVictory { since_turn: tick };
            }
        } else {
            send_home_here(unit, oob, party_of, parties);
        }
    }
}
