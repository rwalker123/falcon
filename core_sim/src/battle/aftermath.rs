//! **What a turn's fighting means for leaders and headquarters** (`.claude/rules/core_sim/
//! leadership.md` -> "Military leaders"; `battles.md` -> "Headquarters"). Runs right after
//! [`super::resolve_battles`], over the battles it left:
//!
//! 1. a unit that lost people this turn may lose its leader, and is then shaken;
//! 2. every battle that ENDED banks military points and pays the leaders who were in it;
//! 3. a headquarters left open is overrun ([`overrun_headquarters`]).

use std::collections::BTreeMap;

use bevy::prelude::*;

use super::garrison::split_whole;
use super::system::battle_seed;
use super::{Attacker, Battle, BattleOutcome, BattleSite, Battles, GroupKind};
use crate::army::headquarters::{overrun_headquarters, FallenGuard};
use crate::army::{OrderOfBattle, UnitId, UnitKind};
use crate::command_config::CommandConfig;
use crate::components::{BandId, PopulationCohort, ResidentBand};
use crate::culture::CultureManager;
use crate::leader_help::{config_of_world, view_of_world, Standing};
use crate::leader_names::LeaderNameCatalogHandle;
use crate::leaders::{
    self, Deeds, LeaderClock, LeaderHome, LeaderMaking, LeaderPost, LeaderRegistry,
    LeaderSpecialty, NewLeader,
};
use crate::leadership::{
    leader_axis, leader_threshold, raise_from_bank, raised_entry, BandLeadership,
};
use crate::leadership_config::LeadershipConfigHandle;
use crate::orders::FactionId;
use crate::resources::{
    CommandEventEntry, CommandEventKind, CommandEventLog, SimulationConfig, SimulationTick,
};

/// **The turn's aftermath**, in the order the module names.
pub fn advance_command_aftermath(world: &mut World) {
    if !world.contains_resource::<LeaderRegistry>() || !world.contains_resource::<OrderOfBattle>() {
        return;
    }
    let config = config_of_world(world);
    let tick = world.resource::<SimulationTick>().0;
    let battles: Vec<Battle> = world
        .get_resource::<Battles>()
        .map(|battles| {
            battles
                .by_id
                .values()
                .filter(|battle| !battle.carried)
                .cloned()
                .collect()
        })
        .unwrap_or_default();
    leader_deaths(world, &config, &battles, tick);
    bank_points(world, &config, &battles, tick);
    let fallen = fallen_guards(world, &battles, tick);
    overrun_headquarters(world, &fallen);
}

/// One unit's losses in a turn's rounds: those standing before them and those killed in them.
#[derive(Debug, Clone, Copy)]
struct TurnLoss {
    unit: UnitId,
    standing_before: u32,
    killed: u32,
}

/// What each unit of `battle` lost in this turn's rounds (the pooled Army group's split over its
/// defenders by heads).
fn turn_losses(battle: &Battle, tick: u64) -> Vec<TurnLoss> {
    let Some(last) = battle.round_log.last().filter(|entry| entry.turn == tick) else {
        return Vec::new();
    };
    let before = battle
        .round_log
        .iter()
        .rev()
        .find(|entry| entry.turn < tick);
    let mut out = Vec::new();
    for (index, group) in battle.groups.iter().enumerate() {
        let Some(now) = last.groups.get(index) else {
            continue;
        };
        let was = before.and_then(|entry| entry.groups.get(index));
        let killed = (now.killed - was.map_or(0.0, |g| g.killed))
            .round()
            .max(0.0) as u32;
        if killed == 0 {
            continue;
        }
        let standing = was.map_or(group.start_count, |g| g.standing).round() as u32;
        match (group.kind, group.unit) {
            (GroupKind::Unit, Some(unit)) => out.push(TurnLoss {
                unit,
                standing_before: standing,
                killed,
            }),
            (GroupKind::Army, _) => {
                let heads: Vec<u32> = battle.defenders.iter().map(|(_, heads)| *heads).collect();
                let stood = split_whole(standing, &heads);
                let dead = split_whole(killed, &heads);
                for (((unit, _), standing_before), killed) in
                    battle.defenders.iter().zip(stood).zip(dead)
                {
                    out.push(TurnLoss {
                        unit: *unit,
                        standing_before,
                        killed,
                    });
                }
            }
            _ => {}
        }
    }
    out
}

/// **Death in battle**: a unit that lost people loses its leader with probability (killed this turn /
/// standing before) x `leader_exposure`, always when every one of them was killed, and is shaken for the
/// rest of that battle.
fn leader_deaths(world: &mut World, config: &CommandConfig, battles: &[Battle], tick: u64) {
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    for battle in battles {
        let seed = battle_seed(map_seed, tick, battle.id);
        for loss in turn_losses(battle, tick) {
            if loss.standing_before == 0 || loss.killed == 0 {
                continue;
            }
            let wiped_out = loss.killed >= loss.standing_before;
            let chance = loss.killed as f32 / loss.standing_before as f32 * config.leader_exposure;
            let Some(leader) = world
                .resource::<LeaderRegistry>()
                .iter()
                .find(|leader| leader.post == Some(LeaderPost::Unit(loss.unit)))
                .map(|leader| leader.id)
            else {
                continue;
            };
            if !wiped_out && leaders::death_draw(seed, leader) >= chance {
                continue;
            }
            let unit_name = crate::army::orders::describe(world, loss.unit);
            let hex = Standing::of_world(world)
                .unit_tile(world.resource::<OrderOfBattle>(), loss.unit)
                .map(|at| format!("hex={},{} ", at.x, at.y))
                .unwrap_or_default();
            let Some(dead) = world.resource_mut::<LeaderRegistry>().die(leader) else {
                continue;
            };
            world
                .resource_mut::<OrderOfBattle>()
                .mark_lost_leader(loss.unit, true);
            if let Some(held) = world.resource_mut::<Battles>().by_id.get_mut(&battle.id) {
                held.shaken.insert(loss.unit);
            }
            world
                .resource_mut::<CommandEventLog>()
                .push(CommandEventEntry::new(
                    tick,
                    CommandEventKind::LeaderDied,
                    dead.faction,
                    format!("{}, who led {unit_name}, has died in battle", dead.name),
                    Some(format!(
                        "{hex}leader={} name={} cause=battle unit={} unit_name={unit_name}",
                        dead.id.0, dead.name, loss.unit.0
                    )),
                ));
        }
    }
}

/// Who a battle's points go to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Bank {
    Unit(UnitId),
    /// The militia's or a war party's band.
    Band(BandId),
}

/// The points one side earns: its group broke, or its side won, or it lost and held together.
fn points_for(config: &CommandConfig, broken: bool, defends: bool, outcome: BattleOutcome) -> f64 {
    let won = match outcome {
        BattleOutcome::CampHeld => defends,
        BattleOutcome::CampTaken => !defends,
        BattleOutcome::Spared => return config.military_points_broke,
    };
    if broken {
        config.military_points_broke
    } else if won {
        config.military_points_won
    } else {
        config.military_points_lost
    }
}

/// Points for one bank, and the side that earned them.
struct Earning {
    bank: Bank,
    faction: FactionId,
    points: f64,
    defends: bool,
}

/// What one settled battle banks, and the people each bank is.
fn earnings(
    oob: &OrderOfBattle,
    standing: &Standing,
    config: &CommandConfig,
    battle: &Battle,
) -> Vec<Earning> {
    let Some(outcome) = battle.outcome else {
        return Vec::new();
    };
    if battle.rounds_fought == 0 {
        return Vec::new();
    }
    let camp = battle.site.camp();
    let camp_people = camp.and_then(|camp| standing.camps.get(&camp).map(|(people, _)| *people));
    let mut out = Vec::new();
    for group in &battle.groups {
        let points = points_for(config, group.broken, group.defends(), outcome);
        match (group.kind, group.unit) {
            (GroupKind::Unit, Some(unit)) => {
                let Some(found) = oob.get(unit) else { continue };
                let bank = match (found.kind, found.band) {
                    (UnitKind::WarParty, Some(band)) => Bank::Band(band),
                    (UnitKind::WarParty, None) => continue,
                    _ => Bank::Unit(unit),
                };
                out.push(Earning {
                    bank,
                    faction: found.faction,
                    points,
                    defends: group.defends(),
                });
            }
            (GroupKind::Army, _) => {
                for defender in battle.defending_units(oob) {
                    if let Some(found) = oob.get(defender.unit) {
                        out.push(Earning {
                            bank: Bank::Unit(defender.unit),
                            faction: found.faction,
                            points,
                            defends: group.defends(),
                        });
                    }
                }
            }
            (GroupKind::Militia, _) => {
                if let (Some(camp), Some(people)) = (camp, camp_people) {
                    out.push(Earning {
                        bank: Bank::Band(camp),
                        faction: people,
                        points,
                        defends: group.defends(),
                    });
                }
            }
            _ => {}
        }
    }
    out
}

/// **Bank the points of every battle that ended this turn**, raise the leaders they buy, and give
/// the leaders who were in it their experience.
fn bank_points(world: &mut World, config: &CommandConfig, battles: &[Battle], tick: u64) {
    let standing = Standing::of_world(world);
    let mut banked: Vec<Earning> = Vec::new();
    // What each posted leader gains, and what of it they did, read before anyone new rises.
    let mut gains: BTreeMap<leaders::LeaderId, (f64, Deeds)> = BTreeMap::new();
    for battle in battles.iter().filter(|battle| battle.outcome.is_some()) {
        let oob = world.resource::<OrderOfBattle>();
        let earned = earnings(oob, &standing, config, battle);
        if earned.is_empty() {
            continue;
        }
        let points: BTreeMap<UnitId, (f64, bool)> = earned
            .iter()
            .filter_map(|earning| match earning.bank {
                Bank::Unit(unit) => Some((unit, (earning.points, earning.defends))),
                Bank::Band(_) => None,
            })
            .collect();
        if let Some(view) = view_of_world(world, config) {
            for unit in view.oob.units.values() {
                let Some(leader) = view.leader_of(unit.id) else {
                    continue;
                };
                let gain = if unit.holds_soldiers() {
                    points
                        .get(&unit.id)
                        .map(|(p, defends)| (*p, Deeds::fought(*p, *defends)))
                } else {
                    points
                        .iter()
                        .filter(|(under, _)| view.oob.is_within(**under, unit.id))
                        .filter(|(under, _)| {
                            view.headquarters_reach(unit.id, leader, **under) > 0.0
                        })
                        .map(|(under, (p, _))| {
                            let below = view.oob.get(*under).map_or(0, |u| u.level);
                            *p * f64::from(config.level_share)
                                .powi(i32::from(unit.level.saturating_sub(below)))
                        })
                        .max_by(f64::total_cmp)
                        .map(|gain| (gain, Deeds::commanding(gain)))
                };
                if let Some((gain, deeds)) = gain {
                    let held = gains.entry(leader.id).or_default();
                    held.0 += gain;
                    held.1.add(deeds);
                }
            }
        }
        banked.extend(earned);
    }
    for (leader, (gain, deeds)) in gains {
        let mut registry = world.resource_mut::<LeaderRegistry>();
        registry.add_experience(leader, LeaderSpecialty::Military, gain);
        registry.add_deeds(leader, deeds);
    }

    let mut per_bank: BTreeMap<Bank, (FactionId, f64, Deeds)> = BTreeMap::new();
    for earning in banked {
        let held = per_bank
            .entry(earning.bank)
            .or_insert((earning.faction, 0.0, Deeds::default()));
        held.1 += earning.points;
        held.2.add(Deeds::fought(earning.points, earning.defends));
    }
    let Some(leadership) = world
        .get_resource::<LeadershipConfigHandle>()
        .map(|handle| handle.get())
    else {
        return;
    };
    for (bank, (faction, points, deeds)) in per_bank {
        match bank {
            Bank::Unit(unit) => {
                let (price, taken) = {
                    let mut oob = world.resource_mut::<OrderOfBattle>();
                    let Some(found) = oob.units.get_mut(&unit) else {
                        continue;
                    };
                    found.military_points += points;
                    found.deeds.add(deeds);
                    let price = leader_threshold(&leadership, found.military_leaders);
                    if found.military_points < price {
                        continue;
                    }
                    let taken = found.deeds.take_share(price / found.military_points);
                    found.military_points -= price;
                    found.military_leaders += 1;
                    (price, taken)
                };
                let place = crate::army::orders::describe(world, unit);
                // Only a soldier unit banks, and a soldier unit has a home band.
                let Some(band) = world
                    .resource::<OrderOfBattle>()
                    .get(unit)
                    .and_then(|u| u.band)
                else {
                    continue;
                };
                raise_to_pool(
                    world,
                    faction,
                    LeaderHome::Unit(unit),
                    price,
                    taken,
                    tick,
                    &place,
                    band,
                    format!("unit={}", unit.0),
                );
            }
            Bank::Band(band) => bank_to_band(world, band, faction, points, deeds, tick),
        }
    }
}

/// A new Military leader waiting in the pool, and its feed line.
#[allow(clippy::too_many_arguments)]
fn raise_to_pool(
    world: &mut World,
    faction: FactionId,
    home: LeaderHome,
    experience: f64,
    deeds: Deeds,
    tick: u64,
    place: &str,
    band: BandId,
    origin: String,
) {
    let Some(names) = world
        .get_resource::<LeaderNameCatalogHandle>()
        .map(|h| h.get())
    else {
        return;
    };
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    let Some(clock) = LeaderClock::of_world(world) else {
        return;
    };
    let entry = {
        let mut registry = world.resource_mut::<LeaderRegistry>();
        let id = registry.mint(
            LeaderMaking {
                catalog: &names,
                map_seed,
                clock,
            },
            NewLeader {
                faction,
                specialty: LeaderSpecialty::Military,
                home,
                experience,
                turn: tick,
            },
        );
        registry.add_deeds(id, deeds);
        registry
            .get(id)
            .map(|leader| leaders::risen_entry(tick, leader, place, band, origin))
    };
    if let Some(entry) = entry {
        world.resource_mut::<CommandEventLog>().push(entry);
    }
    leaders::reconcile_units_world(world);
}

/// **The militia's and war parties' bank**: a band with no leader yet seats its first one, exactly as
/// a first Civic leader; later ones join the pool.
fn bank_to_band(
    world: &mut World,
    band: BandId,
    faction: FactionId,
    points: f64,
    deeds: Deeds,
    tick: u64,
) {
    let Some(config) = world
        .get_resource::<LeadershipConfigHandle>()
        .map(|handle| handle.get())
    else {
        return;
    };
    let Some(entity) = world
        .query_filtered::<(Entity, &BandId), (With<ResidentBand>, With<PopulationCohort>)>()
        .iter(world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
    else {
        return;
    };
    let Some(mut leadership) = world.get::<BandLeadership>(entity).cloned() else {
        return;
    };
    leadership.bank_points(LeaderSpecialty::Military, points);
    leadership.military_deeds.add(deeds);
    let culture = world.get_resource::<CultureManager>();
    let axis = culture.and_then(|culture| leader_axis(culture, band));
    let names = world
        .get_resource::<LeaderNameCatalogHandle>()
        .map(|h| h.get());
    let Some(names) = names else {
        world.entity_mut(entity).insert(leadership);
        return;
    };
    let map_seed = world.resource::<SimulationConfig>().map_seed;
    let Some(clock) = LeaderClock::of_world(world) else {
        world.entity_mut(entity).insert(leadership);
        return;
    };
    let raised = raise_from_bank(
        &mut world.resource_mut::<LeaderRegistry>(),
        LeaderMaking {
            catalog: &names,
            map_seed,
            clock,
        },
        &config,
        &mut leadership,
        band,
        faction,
        LeaderSpecialty::Military,
        || axis,
        tick,
    );
    world.entity_mut(entity).insert(leadership);
    let Some(raised) = raised else {
        return;
    };
    let city = world
        .get_resource::<crate::city::CityRegistry>()
        .and_then(|cities| cities.city_of(band).map(|city| city.id));
    let entry = raised_entry(
        tick,
        world.resource::<LeaderRegistry>(),
        &raised,
        faction,
        band,
        city,
    );
    if let Some(entry) = entry {
        world.resource_mut::<CommandEventLog>().push(entry);
    }
    leaders::reconcile_units_world(world);
}

/// **The guard that fell this turn**: a camp a people took, and every place a soldier unit broke.
fn fallen_guards(world: &mut World, battles: &[Battle], tick: u64) -> Vec<FallenGuard> {
    let standing = Standing::of_world(world);
    let oob = world.resource::<OrderOfBattle>();
    let mut out = Vec::new();
    for battle in battles {
        let tile = match battle.site {
            BattleSite::Field { tile } => Some(tile),
            BattleSite::Camp(camp) => standing.camps.get(&camp).map(|(_, at)| *at),
        };
        let Some(tile) = tile else { continue };
        let attacker = match battle.attacker {
            Attacker::Unit { faction, .. } => Some(faction),
            Attacker::Pack { .. } => None,
        };
        let camp_people = battle
            .site
            .camp()
            .and_then(|camp| standing.camps.get(&camp).map(|(people, _)| *people));
        let settled_now = battle.round_log.last().is_some_and(|e| e.turn == tick);
        if settled_now && battle.outcome == Some(BattleOutcome::CampTaken) {
            if let (Some(people), Some(enemy)) = (camp_people, attacker) {
                out.push(FallenGuard {
                    faction: people,
                    tile,
                    enemy,
                    camp_taken: true,
                });
            }
        }
        let Some(last) = battle.round_log.last().filter(|e| e.turn == tick) else {
            continue;
        };
        let before = battle.round_log.iter().rev().find(|e| e.turn < tick);
        for (index, group) in battle.groups.iter().enumerate() {
            let broke_now = last.groups.get(index).is_some_and(|g| g.broken)
                && !before
                    .and_then(|e| e.groups.get(index))
                    .is_some_and(|g| g.broken);
            if !broke_now {
                continue;
            }
            let faction = match (group.kind, group.unit) {
                (GroupKind::Unit, Some(unit)) => oob.get(unit).map(|u| u.faction),
                (GroupKind::Army, _) => camp_people,
                _ => None,
            };
            let Some(faction) = faction else { continue };
            // The other side's people: the attacker's, else the camp's.
            let enemy = attacker
                .filter(|a| *a != faction)
                .or(camp_people.filter(|c| *c != faction));
            if let Some(enemy) = enemy {
                out.push(FallenGuard {
                    faction,
                    tile,
                    enemy,
                    camp_taken: false,
                });
            }
        }
    }
    out
}
