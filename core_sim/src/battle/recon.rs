//! **A recon party that an army catches** (`docs/plan_battles.md` -> "Scouts and wounds";
//! `.claude/rules/core_sim/battles.md` -> "Recon parties"). A scout party following an army is a
//! small bare-handed group that does not stand: when a unit marching on it (a `MarchTarget::Recon`)
//! stands within `war.contact_radius` **without having walked this turn**, the two fight one turn's rounds on a transient battle that is
//! never stored. The party breaks at `war.scout_break_share` of its start headcount; a broken party
//! turns home and its follow ends. Deaths and wounds land on both cohorts as in any field battle.

use std::collections::{BTreeMap, BTreeSet};

use bevy::prelude::*;

use super::muster::{muster, Bare, MusterInput};
use super::round::{fight_turn, Bodies, RoundContext};
use super::system::battle_seed;
use super::unit_battle::{attacker_line, send_home_here, PartyParts, UnitPass};
use super::{Attacker, Battle, BattleGroup, BattleId, BattleSite, GroupKind, GroupOrder, Surprise};
use crate::army::{MarchTarget, OrderOfBattle, UnitId};
use crate::components::{ExpeditionPhase, ResidentBand, Tile};
use crate::grid_utils::hex_distance_wrapped;
use crate::orders::FactionId;
use crate::resources::{CommandEventKind, CommandEventLog};
use crate::scalar::scalar_from_f32;

/// A unit chasing a recon party, and where it stands.
pub(super) struct Chaser {
    pub unit: UnitId,
    pub faction: FactionId,
    pub tile: UVec2,
}

/// The chaser's own group, built by the field module's `unit_group`.
pub(super) type GroupOf<'f> = &'f dyn Fn(
    UnitId,
    &OrderOfBattle,
    &mut Query<PartyParts, Without<ResidentBand>>,
) -> Option<BattleGroup>;

/// Fight every skirmish between a chaser and the recon party it marches on. Returns the chasers
/// that fought (they take no other contact this turn).
#[allow(clippy::too_many_arguments)]
pub(super) fn resolve_recon_skirmishes(
    pass: &UnitPass,
    oob: &mut OrderOfBattle,
    party_of: &BTreeMap<UnitId, Entity>,
    parties: &mut Query<PartyParts, Without<ResidentBand>>,
    tiles: &Query<&Tile>,
    chasers: &[Chaser],
    event_log: &mut CommandEventLog,
    group_of: GroupOf,
) -> BTreeSet<UnitId> {
    let combat = pass.configs.combat.get();
    let person = pass.configs.creatures.get().person();
    let radius = combat.war.contact_radius;
    let mut placed = BTreeSet::new();
    for chaser in chasers {
        // Walking up to the party was the unit's turn: the party gets its own step first.
        if pass.marched.contains(&chaser.unit) {
            continue;
        }
        let Some(MarchTarget::Recon { party: id, .. }) = oob
            .units
            .get(&chaser.unit)
            .and_then(|u| u.march.as_ref())
            .map(|m| m.target.clone())
        else {
            continue;
        };
        let Some(&recon) = pass.recon_parties.get(&id) else {
            continue;
        };
        let (recon_faction, recon_tile, scouts, followed) = {
            let Ok((_, expedition, cohort, _)) = parties.get_mut(recon) else {
                continue;
            };
            let Some(follow) = expedition.scout_pack.follow.as_ref() else {
                continue;
            };
            let followed = follow.unit;
            let Ok(tile) = tiles.get(cohort.current_tile) else {
                continue;
            };
            (
                cohort.faction,
                tile.position,
                cohort.fight_pool() as f32,
                followed,
            )
        };
        if recon_faction == chaser.faction
            || hex_distance_wrapped(recon_tile, chaser.tile, pass.grid.width, pass.grid.wrap)
                > radius
        {
            continue;
        }
        let Some(own) = group_of(chaser.unit, oob, parties) else {
            continue;
        };
        // The recon party is a small bare-handed group that breaks early.
        let mut theirs = muster(&MusterInput {
            warriors: scouts,
            defence_share: 0.0,
            workers_in_camp: 0.0,
            militia: 0.0,
            weapons: &[],
            bare: Bare {
                attack: person.attack,
                defense: person.defense,
            },
            army_order: GroupOrder::Hold,
            front: Default::default(),
            pursuit: super::Pursuit::Hold,
            battle: &combat.battle,
        })
        .army;
        theirs.kind = GroupKind::Unit;
        let own = BattleGroup {
            lead: pass.leads.unit(chaser.unit),
            ..own
        };
        theirs.holds_side = true;
        theirs.break_point = Some(combat.war.scout_break_share);
        pass.skirmishes
            .borrow_mut()
            .push(crate::hostility::SkirmishTrigger {
                attacker: chaser.faction,
                victim: recon_faction,
                unit: chaser.unit,
            });
        let mut battle = Battle {
            id: BattleId(chaser.unit.0),
            site: BattleSite::Field { tile: chaser.tile },
            attacker: Attacker::Unit {
                faction: chaser.faction,
                unit: chaser.unit,
            },
            started_turn: pass.tick,
            rounds_fought: 0,
            groups: vec![
                BattleGroup {
                    holds_side: false,
                    ..own
                },
                theirs,
            ],
            outcome: None,
            surprise: Surprise::default(),
            round_log: Vec::new(),
            hidden_killed_carry: 0.0,
            hidden_wounded_carry: 0.0,
            hidden_killed: 0.0,
            hidden_wounded: 0.0,
            hidden_lost_this_turn: 0.0,
            carried: false,
            defenders: Vec::new(),
            shaken: Default::default(),
        };
        let ctx = RoundContext {
            bodies: Bodies {
                people: person,
                pack: person,
            },
            combat: &combat.tuning(),
            battle: &combat.battle,
            movement: crate::movement::MovementTuning::from_labor(&pass.configs.labor.get()),
            grid: pass.grid,
            camp: chaser.tile,
            pack_speed: 0.0,
            hidden: 0.0,
            seed: battle_seed(pass.map_seed, pass.tick, battle.id),
            turn: pass.tick,
            people_tire_rate: pass.configs.creatures.get().person_tire_rate(),
            pack_tire_rate: pass.configs.creatures.get().person_tire_rate(),
        };
        let reports = fight_turn(&mut battle, &ctx);
        let wound_turns = crate::wounds::wound_clock(combat.war.wound_heal_turns);
        for (index, entity) in [
            (0usize, party_of.get(&chaser.unit).copied()),
            (1usize, Some(recon)),
        ] {
            let Some(entity) = entity else { continue };
            let killed: f32 = reports.iter().map(|r| r.losses[index].killed).sum();
            let hurt: f32 = reports.iter().map(|r| r.losses[index].wounded).sum();
            if let Ok((_, _, mut cohort, _)) = parties.get_mut(entity) {
                cohort.apply_combat_casualties(scalar_from_f32(killed));
                cohort.apply_wounded(scalar_from_f32(hurt), scalar_from_f32(hurt), wound_turns);
                if index == 0 {
                    if let Some(found) = oob.units.get_mut(&chaser.unit) {
                        found.sent = cohort.work_pool();
                    }
                }
            }
        }
        let scattered = battle.groups[1].broken || battle.groups[1].standing() <= 0.0;
        if scattered {
            if let Ok((_, mut expedition, ..)) = parties.get_mut(recon) {
                expedition.scout_pack.follow = None;
                expedition.phase = ExpeditionPhase::Returning;
            }
        }
        if battle.groups[0].broken {
            send_home_here(chaser.unit, oob, party_of, parties);
        }
        let (own_line, their_line) = if scattered {
            (
                "Your army scattered a recon party",
                "An army caught your recon party and scattered it",
            )
        } else {
            (
                "Your army fought a recon party that stood",
                "Your recon party was caught by an army and fought it off",
            )
        };
        // Only the recon party's own people are told which army it was following.
        for (people, label, told) in [
            (chaser.faction, own_line, String::new()),
            (
                recon_faction,
                their_line,
                format!(" followed={}", followed.0),
            ),
        ] {
            event_log.push(attacker_line(
                pass.tick,
                CommandEventKind::BattleEnded,
                people,
                label.to_string(),
                format!(
                    "recon=1 unit={} field={},{} scattered={}{told}",
                    chaser.unit.0, chaser.tile.x, chaser.tile.y, scattered as u8
                ),
            ));
        }
        placed.insert(chaser.unit);
    }
    placed
}
