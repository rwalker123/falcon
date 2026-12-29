//! **Hostility between two peoples** (`docs/plan_warn_off.md` §5; `.claude/rules/core_sim/warn-off.md`).
//!
//! Two peoples are hostile from the turn one attacks the other until the hostility cools or a peace
//! is made. [`open_hostility`] is the ONE entry point: a camp attack, a field battle and (later) a
//! scatter all call it.
//!
//! While hostile, offers, trade proposals, treaty proposals, demands and stay offers between the two
//! are refused; gifts and peace are not ([`refusal_while_hostile`]).

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::army::{MarchTarget, OrderOfBattle, UnitKind};
use crate::battle::{Attacker, BattleSite, Battles};
use crate::components::{BandId, PopulationCohort, ResidentBand};
use crate::diplomacy_config::DiplomacyConfigHandle;
use crate::goodwill::{Goodwill, GoodwillSource, KnownGoodwill};
use crate::leaders::{LeaderId, LeaderRegistry};
use crate::leadership::BandLeadership;
use crate::orders::FactionId;
use crate::resources::{CommandEventEntry, CommandEventKind, CommandEventLog, SimulationTick};
use crate::treaties::{end_treaty, BreachCost, Treaties};
use crate::tribe::TribeRegistry;
use crate::warn_off::{LeavePromises, RefusedDemands, SourceRef, StayContracts, StayState};
use crate::word::PeoplesWord;

/// The person who commands the attack: whoever leads the attacking unit.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WarLeader {
    pub id: LeaderId,
    pub name: String,
}

/// One hostility, kept under the unordered pair of peoples.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Hostility {
    pub since_turn: u64,
    pub last_attack_turn: u64,
    pub started_by: FactionId,
    /// The leader who commanded the attack that began it; `None` when it had none.
    pub war_leader: Option<WarLeader>,
}

/// Why a hostility opened (or was struck again).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HostilityCause {
    /// An army attacked a camp: costs the victim's goodwill toward the attacker, once.
    CampAttack,
    /// Two armies met in the open, or a headquarters was overrun: no goodwill cost.
    Field,
    /// An army scattered a people's workers off a source: costs goodwill like a camp attack.
    Scatter,
}

impl HostilityCause {
    pub fn as_str(self) -> &'static str {
        match self {
            HostilityCause::CampAttack => "camp_attack",
            HostilityCause::Field => "field",
            HostilityCause::Scatter => "scatter",
        }
    }

    /// Whether the cause costs the victim's goodwill toward the attacker.
    pub fn costs_goodwill(self) -> bool {
        matches!(self, HostilityCause::CampAttack | HostilityCause::Scatter)
    }
}

/// **Every hostility in force**, keyed by the unordered pair of peoples, low id first.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Hostilities {
    entries: BTreeMap<(FactionId, FactionId), Hostility>,
}

fn pair(a: FactionId, b: FactionId) -> (FactionId, FactionId) {
    if a <= b {
        (a, b)
    } else {
        (b, a)
    }
}

impl Hostilities {
    pub fn get(&self, a: FactionId, b: FactionId) -> Option<&Hostility> {
        self.entries.get(&pair(a, b))
    }

    pub fn is_hostile(&self, a: FactionId, b: FactionId) -> bool {
        a != b && self.entries.contains_key(&pair(a, b))
    }

    pub fn insert(&mut self, a: FactionId, b: FactionId, hostility: Hostility) {
        self.entries.insert(pair(a, b), hostility);
    }

    pub fn end(&mut self, a: FactionId, b: FactionId) -> Option<Hostility> {
        self.entries.remove(&pair(a, b))
    }

    pub fn touch(&mut self, a: FactionId, b: FactionId, turn: u64) -> bool {
        match self.entries.get_mut(&pair(a, b)) {
            Some(found) => {
                found.last_attack_turn = turn;
                true
            }
            None => false,
        }
    }

    pub fn iter(&self) -> impl Iterator<Item = ((FactionId, FactionId), &Hostility)> {
        self.entries.iter().map(|(key, found)| (*key, found))
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

/// **Has the leader who started this hostility gone?** A hostility with no war leader never had one to
/// outlive, so it is gone. Gone is dead: a leader sent to the pool, or to another post, still began it.
pub fn war_leader_is_gone(hostility: &Hostility, leaders: &LeaderRegistry) -> bool {
    hostility
        .war_leader
        .as_ref()
        .is_none_or(|leader| leaders.get(leader.id).is_none())
}

/// The refusal text for a dealing proposed between two hostile peoples.
pub const HOSTILE_REFUSAL: &str =
    "your peoples are hostile; only a gift or an offer of peace will be heard.";

/// **The reason a dealing between these two peoples is refused for hostility**, `None` when it may
/// go on. Gifts and peace never call it.
pub fn refusal_while_hostile(world: &World, a: FactionId, b: FactionId) -> Option<&'static str> {
    world
        .get_resource::<Hostilities>()
        .is_some_and(|hostilities| hostilities.is_hostile(a, b))
        .then_some(HOSTILE_REFUSAL)
}

fn push_line(log: &mut CommandEventLog, tick: u64, told: FactionId, label: String, detail: String) {
    log.push(CommandEventEntry::new(
        tick,
        CommandEventKind::Hostility,
        told,
        label,
        Some(detail),
    ));
}

/// **Open (or strike again) a hostility.** The one entry point.
///
/// Not yet hostile: any treaty ends through [`end_treaty`] with the attacker as breaker, every
/// pending dealing between the two is withdrawn, promises and stay contracts between them are
/// dropped, and the hostility is recorded and told to both. Already hostile: only
/// `last_attack_turn` moves. Either way a camp attack or a scatter costs the victim's goodwill
/// toward the attacker `goodwill.attack`, once per call - a call is one attack.
pub fn open_hostility(
    world: &mut World,
    attacker: FactionId,
    victim: FactionId,
    war_leader: Option<WarLeader>,
    cause: HostilityCause,
) {
    if attacker == victim {
        return;
    }
    let tick = world.resource::<SimulationTick>().0;
    let config = world
        .get_resource::<DiplomacyConfigHandle>()
        .map(DiplomacyConfigHandle::get)
        .unwrap_or_else(crate::diplomacy_config::DiplomacyConfig::builtin);
    if cause.costs_goodwill() {
        if let Some(mut goodwill) = world.get_resource_mut::<Goodwill>() {
            goodwill.credit(
                victim,
                attacker,
                GoodwillSource::Attacked,
                -config.goodwill.attack,
            );
        }
    }
    let already = world
        .resource_mut::<Hostilities>()
        .touch(attacker, victim, tick);
    // A fresh attack withdraws an offer of peace that waits; hostility never withdraws one
    // otherwise (`dealings::withdraw_between` leaves peace alone).
    crate::warn_dealings::withdraw_peace_between(world, attacker, victim);
    if already {
        return;
    }
    // A treaty between them ends, the attacker the breaker.
    world.resource_scope(|world, mut treaties: Mut<Treaties>| {
        world.resource_scope(|world, mut goodwill: Mut<Goodwill>| {
            world.resource_scope(|world, mut word: Mut<PeoplesWord>| {
                world.resource_scope(|world, mut known: Mut<KnownGoodwill>| {
                    let mut log = world.resource_mut::<CommandEventLog>();
                    end_treaty(
                        &mut treaties,
                        &mut goodwill,
                        &mut word,
                        &mut known,
                        &mut log,
                        tick,
                        attacker,
                        victim,
                        BreachCost::of(&config),
                        "hostility",
                    );
                });
            });
        });
    });
    crate::dealings::withdraw_between(world, attacker, victim);
    world
        .resource_mut::<LeavePromises>()
        .retain(|promiser, to, _| {
            !((promiser == attacker && to == victim) || (promiser == victim && to == attacker))
        });
    world
        .resource_mut::<StayContracts>()
        .drop_between(attacker, victim);
    world.resource_mut::<Hostilities>().insert(
        attacker,
        victim,
        Hostility {
            since_turn: tick,
            last_attack_turn: tick,
            started_by: attacker,
            war_leader,
        },
    );
    let mut log = world.resource_mut::<CommandEventLog>();
    for (told, other) in [(attacker, victim), (victim, attacker)] {
        let label = if told == attacker {
            format!(
                "You have attacked Faction {}: your peoples are now hostile",
                other.0
            )
        } else {
            format!(
                "Faction {} has attacked you: your peoples are now hostile",
                other.0
            )
        };
        push_line(
            &mut log,
            tick,
            told,
            label,
            format!(
                "status=opened with={} started_by={} cause={}",
                other.0,
                attacker.0,
                cause.as_str()
            ),
        );
    }
}

/// **End a hostility by peace**: it and every refused demand between the two, both ways, are
/// cleared. Returns whether there was one to end.
pub fn make_peace(world: &mut World, a: FactionId, b: FactionId) -> bool {
    let tick = world.resource::<SimulationTick>().0;
    let ended = world.resource_mut::<Hostilities>().end(a, b).is_some();
    // Peace sends home every unit of either people marching on or holding a source of the other.
    crate::warn_soldiers::send_home_between(world, a, b);
    world
        .resource_mut::<RefusedDemands>()
        .retain(|demander, refuser, _| {
            !((demander == a && refuser == b) || (demander == b && refuser == a))
        });
    if ended {
        end_lines(world, tick, a, b, "peace");
    }
    ended
}

fn end_lines(world: &mut World, tick: u64, a: FactionId, b: FactionId, status: &str) {
    let mut log = world.resource_mut::<CommandEventLog>();
    for (told, other) in [(a, b), (b, a)] {
        let label = if status == "peace" {
            format!("You are at peace with Faction {}", other.0)
        } else {
            format!("Your people and Faction {} are no longer hostile", other.0)
        };
        push_line(
            &mut log,
            tick,
            told,
            label,
            format!("status={status} with={}", other.0),
        );
    }
}

/// The people each live resident band belongs to.
fn band_peoples(world: &mut World) -> BTreeMap<BandId, FactionId> {
    let mut bands = world.query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>();
    bands
        .iter(world)
        .map(|(band, cohort)| (*band, cohort.faction))
        .collect()
}

/// The war leader of `unit`: the leader posted to the unit itself (#956), else the nearest unit above
/// it in the order of battle that has one; failing both, a war party's is its home band's leader and
/// a guard's or Squad's the tribe's.
pub(crate) fn leader_of_unit(
    world: &mut World,
    oob: &OrderOfBattle,
    unit: crate::army::UnitId,
) -> Option<WarLeader> {
    if let Some(posted) = posted_leader(world, oob, unit) {
        return Some(posted);
    }
    let found = oob.units.get(&unit)?;
    let home = found.band?;
    if found.kind == UnitKind::WarParty {
        let mut bands = world.query_filtered::<(&BandId, &BandLeadership), With<ResidentBand>>();
        let (_, leadership) = bands.iter(world).find(|(band, _)| **band == home)?;
        let leader = leadership.leader.as_ref()?;
        return Some(WarLeader {
            id: leader.id,
            name: leader.name.clone(),
        });
    }
    let tribes = world.get_resource::<TribeRegistry>()?;
    let leader = &tribes.tribe_of(home)?.leader;
    Some(WarLeader {
        id: leader.id,
        name: leader.name.clone(),
    })
}

/// The leader posted to `unit`, else to the nearest unit above it (`parent`, upward), read from the
/// leader registry's posts (`leaders::holder_of`, the one source of who stands in a unit's post).
fn posted_leader(
    world: &World,
    oob: &OrderOfBattle,
    unit: crate::army::UnitId,
) -> Option<WarLeader> {
    let registry = world.get_resource::<LeaderRegistry>()?;
    let mut at = Some(unit);
    let mut seen = BTreeSet::new();
    while let Some(id) = at {
        if !seen.insert(id) {
            return None;
        }
        if let Some(leader) =
            crate::leaders::holder_of(registry, crate::leaders::LeaderPost::Unit(id))
                .and_then(|leader| registry.get(leader))
        {
            return Some(WarLeader {
                id: leader.id,
                name: leader.name.clone(),
            });
        }
        at = oob.units.get(&id).and_then(|found| found.parent);
    }
    None
}

/// One attack a battle shows this turn.
struct Attack {
    attacker: FactionId,
    victim: FactionId,
    unit: crate::army::UnitId,
    cause: HostilityCause,
    /// The battle opened this turn (a new attack), as against one that carries on.
    opened: bool,
}

/// **The attacker of a field battle**: the side whose march targets the other people's band, else
/// the side chasing the other's army or recon party, else the side the battle names.
pub fn field_attacker(
    battle: &crate::battle::Battle,
    oob: &OrderOfBattle,
    peoples: &BTreeMap<BandId, FactionId>,
) -> Option<(FactionId, FactionId, crate::army::UnitId)> {
    let units: Vec<(FactionId, crate::army::UnitId)> = battle
        .groups
        .iter()
        .filter_map(|group| group.unit)
        .filter_map(|unit| oob.units.get(&unit).map(|found| (found.faction, unit)))
        .collect();
    let factions: BTreeSet<FactionId> = units.iter().map(|(faction, _)| *faction).collect();
    if factions.len() < 2 {
        return None;
    }
    let score = |faction: FactionId| -> u8 {
        units
            .iter()
            .filter(|(owner, _)| *owner == faction)
            .filter_map(|(_, unit)| {
                oob.units
                    .get(unit)?
                    .march
                    .as_ref()
                    .map(|march| march.target.clone())
            })
            .map(|target| match target {
                MarchTarget::Band(band) => match peoples.get(&band) {
                    Some(other) if *other != faction && factions.contains(other) => 2,
                    _ => 0,
                },
                MarchTarget::Army { faction: other, .. }
                | MarchTarget::Recon { faction: other, .. } => {
                    u8::from(other != faction && factions.contains(&other))
                }
                // A side marching on (or holding) the other people's source, or marching on its
                // headquarters, is the attacker, as with a camp.
                MarchTarget::Source { faction: other, .. }
                | MarchTarget::Headquarters { faction: other, .. } => {
                    if other != faction && factions.contains(&other) {
                        2
                    } else {
                        0
                    }
                }
            })
            .max()
            .unwrap_or(0)
    };
    let named = match &battle.attacker {
        Attacker::Unit { faction, .. } => *faction,
        Attacker::Pack { .. } => *factions.iter().next()?,
    };
    let attacker = factions
        .iter()
        .copied()
        .max_by_key(|faction| (score(*faction), u8::from(*faction == named)))?;
    let victim = factions
        .iter()
        .copied()
        .find(|faction| *faction != attacker)?;
    let unit = units.iter().find(|(owner, _)| *owner == attacker)?.1;
    Some((attacker, victim, unit))
}

/// **Open or renew a hostility for every unit battle between two peoples** - an exclusive system,
/// after `resolve_battles`. A battle that opened this turn is a new attack; one carrying on only
/// renews `last_attack_turn`, so a battle that runs for turns costs goodwill once.
pub fn open_hostilities_from_battles(world: &mut World) {
    let tick = world.resource::<SimulationTick>().0;
    let peoples = band_peoples(world);
    let Some(oob) = world.get_resource::<OrderOfBattle>().cloned() else {
        return;
    };
    let mut attacks: Vec<Attack> = Vec::new();
    if let Some(battles) = world.get_resource::<Battles>() {
        for battle in battles.by_id.values().filter(|battle| !battle.carried) {
            let opened = battle.started_turn == tick;
            match battle.site {
                BattleSite::Camp(camp) => {
                    if let (Attacker::Unit { faction, unit }, Some(victim)) =
                        (&battle.attacker, peoples.get(&camp))
                    {
                        if faction != victim {
                            attacks.push(Attack {
                                attacker: *faction,
                                victim: *victim,
                                unit: *unit,
                                cause: HostilityCause::CampAttack,
                                opened,
                            });
                        }
                    }
                }
                BattleSite::Field { .. } => {
                    if let Some((attacker, victim, unit)) = field_attacker(battle, &oob, &peoples) {
                        attacks.push(Attack {
                            attacker,
                            victim,
                            unit,
                            cause: HostilityCause::Field,
                            opened,
                        });
                    }
                }
            }
        }
    }
    for attack in attacks {
        if attack.opened {
            let leader = leader_of_unit(world, &oob, attack.unit);
            open_hostility(world, attack.attacker, attack.victim, leader, attack.cause);
        } else {
            world
                .resource_mut::<Hostilities>()
                .touch(attack.attacker, attack.victim, tick);
        }
    }
}

/// One recon skirmish, queued by the battle pass (it has no world to call from).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SkirmishTrigger {
    pub attacker: FactionId,
    pub victim: FactionId,
    pub unit: crate::army::UnitId,
}

/// **Recon skirmishes this turn**, pushed by `battle::recon` and drained by [`open_hostilities_from_skirmishes`]
/// in the same turn. Transient: empty between turns, so it is not checkpointed.
#[derive(Resource, Debug, Clone, Default)]
pub struct SkirmishQueue(pub Vec<SkirmishTrigger>);

/// A chased recon party's people and its chaser's are in a fight: a field engagement, so no goodwill.
pub fn open_hostilities_from_skirmishes(world: &mut World) {
    let queued = std::mem::take(&mut world.resource_mut::<SkirmishQueue>().0);
    if queued.is_empty() {
        return;
    }
    let Some(oob) = world.get_resource::<OrderOfBattle>().cloned() else {
        return;
    };
    let tick = world.resource::<SimulationTick>().0;
    for trigger in queued {
        let touched =
            world
                .resource_mut::<Hostilities>()
                .touch(trigger.attacker, trigger.victim, tick);
        if !touched {
            let leader = leader_of_unit(world, &oob, trigger.unit);
            open_hostility(
                world,
                trigger.attacker,
                trigger.victim,
                leader,
                HostilityCause::Field,
            );
        }
    }
}

/// **Cool the hostilities and drop what no longer stands** - an exclusive system, once a turn.
///
/// - A hostility whose war leader is gone ([`war_leader_is_gone`]) and that has seen no attack for
///   `hostility.cool_turns` ends, told to both.
/// - A people that no longer exists (no resident band) drops out of every book, silently.
/// - A refused demand is dropped when the refuser no longer works anything on the source.
/// - A promise is dropped when its herd is gone.
/// - A running stay contract past its end turn is removed, told to both.
/// - A contract awaiting payment whose party is lost, recalled or never arrives is voided and the
///   payer's word drops as an unpaid trade does.
pub fn advance_warn_off(world: &mut World) {
    let tick = world.resource::<SimulationTick>().0;
    let cool_turns = u64::from(world.get_resource::<DiplomacyConfigHandle>().map_or_else(
        || {
            crate::diplomacy_config::DiplomacyConfig::builtin()
                .hostility
                .cool_turns
        },
        |handle| handle.get().hostility.cool_turns,
    ));
    let living: BTreeSet<FactionId> = band_peoples(world).into_values().collect();
    // Extinct peoples drop out of every book.
    let alive = |faction: FactionId| living.contains(&faction);
    {
        let mut hostilities = world.resource_mut::<Hostilities>();
        let gone: Vec<(FactionId, FactionId)> = hostilities
            .iter()
            .filter(|((a, b), _)| !alive(*a) || !alive(*b))
            .map(|(key, _)| key)
            .collect();
        for (a, b) in gone {
            hostilities.end(a, b);
        }
    }
    world
        .resource_mut::<RefusedDemands>()
        .retain(|demander, refuser, _| alive(demander) && alive(refuser));
    world
        .resource_mut::<LeavePromises>()
        .retain(|promiser, to, _| alive(promiser) && alive(to));
    let extinct_contracts: Vec<u64> = world
        .resource::<StayContracts>()
        .iter()
        .filter(|(_, contract)| !alive(contract.payer) || !alive(contract.demander))
        .map(|(id, _)| id)
        .collect();
    for id in extinct_contracts {
        world.resource_mut::<StayContracts>().remove(id);
    }
    // A payment party that is lost, recalled or never arrives voids its contract.
    crate::warn_dealings::void_lost_payments(world);
    // A demand stands only while the refuser still works the source.
    let demands: Vec<(FactionId, FactionId, SourceRef)> = world
        .resource::<RefusedDemands>()
        .iter()
        .map(|(demander, refuser, source, _)| (demander, refuser, source.clone()))
        .collect();
    for (demander, refuser, source) in demands {
        if !crate::warn_off::works_source(world, refuser, &source) {
            world
                .resource_mut::<RefusedDemands>()
                .retain(|d, r, s| !(d == demander && r == refuser && *s == source));
        }
    }
    // A promise about a herd that no longer exists has nothing left to keep.
    let herds: Option<BTreeSet<String>> = world
        .get_resource::<crate::fauna::HerdRegistry>()
        .map(|registry| registry.herds.iter().map(|herd| herd.id.clone()).collect());
    if let Some(herds) = herds {
        world
            .resource_mut::<LeavePromises>()
            .retain(|_, _, source| match source {
                SourceRef::Herd { id } => herds.contains(id),
                SourceRef::Tile { .. } => true,
            });
    }
    // Contracts that ran their course.
    let ended: Vec<(u64, FactionId, FactionId)> = world
        .resource::<StayContracts>()
        .iter()
        .filter_map(|(id, contract)| match contract.state {
            StayState::Running { ends_turn } if tick >= ends_turn => {
                Some((id, contract.payer, contract.demander))
            }
            _ => None,
        })
        .collect();
    for (id, payer, demander) in ended {
        world.resource_mut::<StayContracts>().remove(id);
        let mut log = world.resource_mut::<CommandEventLog>();
        for (told, other) in [(payer, demander), (demander, payer)] {
            push_line(
                &mut log,
                tick,
                told,
                format!("Your stay agreement with Faction {} has run out", other.0),
                format!("status=stay_ended with={}", other.0),
            );
        }
    }
    // Cooling.
    let leaders = world.resource::<LeaderRegistry>();
    let cooled: Vec<(FactionId, FactionId)> = world
        .resource::<Hostilities>()
        .iter()
        .filter(|(_, hostility)| {
            war_leader_is_gone(hostility, leaders)
                && tick.saturating_sub(hostility.last_attack_turn) >= cool_turns
        })
        .map(|(key, _)| key)
        .collect();
    for (a, b) in cooled {
        world.resource_mut::<Hostilities>().end(a, b);
        end_lines(world, tick, a, b, "cooled");
    }
    // No row of a people stands on a source it promised to leave or that soldiers hold against it.
    crate::warn_soldiers::end_rows_on_barred_sources(world);
}
