//! **Battles** — the brawl at one camp (`docs/plan_battles.md`, `.claude/rules/core_sim/battles.md`).
//!
//! A battle wraps [`crate::combat::resolve_fight`] and never reshapes it: it decides *who stands on
//! which side with which weapon*, calls the resolver once per round, and carries the result between
//! rounds and turns. Nothing here holds a tunable — every number is a lever in
//! `combat_config.json` → `battle` ([`crate::combat_config::BattleConfig`]) or a species field — and
//! nothing here knows how far anyone can walk: that is [`crate::movement`], reached through
//! [`is_fighting_group`] and `movement::hexes_this_turn`.
//!
//! **State holds no `Entity`.** A battle names its camp by [`BandId`] and its attacker by herd id, so
//! the [`Battles`] resource rides a checkpoint and a save as it stands.

pub mod muster;
pub mod orders;
pub mod round;
pub mod system;

use std::collections::BTreeMap;

use bevy::prelude::Resource;
use serde::{Deserialize, Serialize};

pub use system::{
    camp_preview, camp_weapons, muster_carried_battles, pack_pursuit, resolve_battles,
    BattleConfigs,
};

use crate::combat::DamageLedger;
use crate::components::BandId;

/// A battle's identity. Never `0`, so a zero on the wire reads as "no battle".
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct BattleId(pub u64);

/// The first id [`Battles::begin`] hands out.
const FIRST_BATTLE_ID: u64 = 1;

/// Which side-and-role a group is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum GroupKind {
    /// The camp's Warriors — a set-count standing force.
    Army,
    /// Workers called off their work to defend the camp. Always on defence.
    Militia,
    /// The attacking pack.
    Pack,
}

impl GroupKind {
    /// Whether this group is on the camp's side of the fight.
    pub fn defends(self) -> bool {
        matches!(self, Self::Army | Self::Militia)
    }
}

/// What a fighter is trying to do with its weapon. It picks the weapon (highest declared `defense` on
/// defence, highest `attack` on attack) and the point at which the group breaks.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum Stance {
    Defence,
    Attack,
}

/// What a group is ordered to do this round.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum GroupOrder {
    /// Stand and fight at full blows. The standing answer.
    #[default]
    Hold,
    /// Fall back: take a reduced share of the blows (`battle.regroup_blow_share`).
    Regroup,
    /// Army only — give up the camp. The attacker wins it.
    Retreat,
}

/// **How much of the workers in camp the militia call raises** (the Warrior card's setting).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum MilitiaCall {
    /// No one is called. The opening answer: a camp's workers keep working.
    #[default]
    None,
    /// `battle.militia_half_share` of the workers in camp.
    Half,
    /// Every worker in camp the weapons can arm.
    All,
}

/// **Whether a group chases a broken enemy** (the Warrior card's setting, and a per-battle order).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum Pursuit {
    /// Strike a fleeing group — if it can be caught ([`crate::movement::outpaces`]). The opening
    /// answer.
    #[default]
    Pursue,
    /// Let it go.
    Hold,
}

/// **One block of fighters with one weapon and one stance.** `weapon` is `None` for bare hands (or a
/// beast's own body). `attack` / `defense` are the per-unit values the muster priced it at, stored so
/// a round resolves, and the wire reads, exactly what was mustered.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Contingent {
    pub weapon: Option<String>,
    pub tier: Option<String>,
    pub stance: Stance,
    /// Fighters still standing in this block (fractional, like every headcount in the sim).
    pub standing: f32,
    pub attack: f32,
    pub defense: f32,
}

/// **One side's group in a battle**: its contingents, what it has lost, and what it has been told.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BattleGroup {
    pub kind: GroupKind,
    /// Headcount when the battle began (or the group joined) — the base a break point is a share of.
    pub start_count: f32,
    pub contingents: Vec<Contingent>,
    pub killed: f32,
    pub wounded: f32,
    pub order: GroupOrder,
    pub pursuit: Pursuit,
    /// A broken group is out of the fight.
    pub broken: bool,
    /// Damage dealt to this group that has not yet finished a body — carried between rounds and
    /// turns ([`DamageLedger`]).
    pub ledger: DamageLedger,
    /// **This group's own break point** — the loss share of `start_count` at which it breaks,
    /// replacing the stances' weighted points. `None` = the stances' points
    /// ([`crate::battle::round::break_point`]). Only a pack carries one: a species that holds
    /// differently from the global attack break point authors `break_point` in its fauna row.
    pub break_point: Option<f32>,
}

impl BattleGroup {
    /// Fighters still standing across every contingent.
    pub fn standing(&self) -> f32 {
        self.contingents.iter().map(|c| c.standing).sum()
    }

    /// Losses (killed and wounded) as a share of the start headcount; `0` for an empty group.
    pub fn loss_share(&self) -> f32 {
        if self.start_count <= 0.0 {
            0.0
        } else {
            (self.killed + self.wounded) / self.start_count
        }
    }
}

/// **Whether a group is on the front this round.** The one question "who is in the fight" is asked
/// through. In the brawl every group that is still standing and has not broken is fighting — the camp
/// is one position — but a battle that spreads over hexes will answer it from where the group is and
/// how far it can march, so no caller reads a group's fields to decide it.
pub fn is_fighting_group(group: &BattleGroup) -> bool {
    !group.broken && group.standing() > 0.0
}

/// How a battle ended.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BattleOutcome {
    /// The attacker broke or was destroyed: the camp held.
    CampHeld,
    /// The defence broke, was destroyed or retreated: the attacker took the field.
    CampTaken,
    /// Both sides broke in the same round: the camp is spared and the fighting ends.
    Spared,
}

/// **One battle**: the camp, the attacker, and the groups between them.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Battle {
    pub id: BattleId,
    /// The camp under attack.
    pub camp: BandId,
    /// The attacking herd's id.
    pub attacker: String,
    /// The turn the battle began on.
    pub started_turn: u64,
    /// Rounds fought so far, across every turn.
    pub rounds_fought: u32,
    pub groups: Vec<BattleGroup>,
    /// `None` while the fighting goes on.
    pub outcome: Option<BattleOutcome>,
}

impl Battle {
    /// The group of `kind`, if the battle has one.
    pub fn group(&self, kind: GroupKind) -> Option<&BattleGroup> {
        self.groups.iter().find(|g| g.kind == kind)
    }

    /// The mutable group of `kind`, if the battle has one.
    pub fn group_mut(&mut self, kind: GroupKind) -> Option<&mut BattleGroup> {
        self.groups.iter_mut().find(|g| g.kind == kind)
    }
}

/// **Every battle in the world, and the counter the next id comes from.** `SimState`: a battle in
/// flight carries damage and orders no rebuild can recover, and a restore that dropped the counter
/// would re-issue an id a client still holds.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Battles {
    next_id: u64,
    pub by_id: BTreeMap<BattleId, Battle>,
}

impl Battles {
    /// Open a battle at `camp` against `attacker`, returning its id.
    pub fn begin(
        &mut self,
        camp: BandId,
        attacker: String,
        started_turn: u64,
        groups: Vec<BattleGroup>,
    ) -> BattleId {
        let id = BattleId(self.next_id.max(FIRST_BATTLE_ID));
        self.next_id = id.0 + 1;
        self.by_id.insert(
            id,
            Battle {
                id,
                camp,
                attacker,
                started_turn,
                rounds_fought: 0,
                groups,
                outcome: None,
            },
        );
        id
    }

    /// The unsettled battle at `camp`, if any.
    pub fn at_camp(&self, camp: BandId) -> Option<&Battle> {
        self.by_id
            .values()
            .find(|b| b.camp == camp && b.outcome.is_none())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn group(kind: GroupKind, standing: f32) -> BattleGroup {
        BattleGroup {
            kind,
            start_count: standing,
            contingents: vec![Contingent {
                weapon: None,
                tier: None,
                stance: Stance::Defence,
                standing,
                attack: 1.0,
                defense: 1.0,
            }],
            killed: 0.0,
            wounded: 0.0,
            order: GroupOrder::default(),
            pursuit: Pursuit::default(),
            broken: false,
            ledger: DamageLedger::default(),
            break_point: None,
        }
    }

    #[test]
    fn a_standing_unbroken_group_fights_and_a_broken_or_empty_one_does_not() {
        let mut g = group(GroupKind::Army, 5.0);
        assert!(is_fighting_group(&g));
        g.broken = true;
        assert!(!is_fighting_group(&g));
        assert!(!is_fighting_group(&group(GroupKind::Pack, 0.0)));
    }

    #[test]
    fn ids_are_never_zero_and_never_reissued() {
        let mut battles = Battles::default();
        let a = battles.begin(
            BandId(1),
            "wolf_1".into(),
            3,
            vec![group(GroupKind::Pack, 4.0)],
        );
        let b = battles.begin(BandId(2), "wolf_2".into(), 3, vec![]);
        assert_eq!(a, BattleId(1));
        assert_eq!(b, BattleId(2));
        assert_eq!(battles.at_camp(BandId(2)).map(|x| x.id), Some(b));
        battles.by_id.remove(&a);
        let c = battles.begin(BandId(3), "wolf_3".into(), 4, vec![]);
        assert_eq!(c, BattleId(3));
    }

    #[test]
    fn loss_share_is_a_share_of_the_start_headcount() {
        let mut g = group(GroupKind::Militia, 10.0);
        g.killed = 2.0;
        g.wounded = 1.0;
        assert!((g.loss_share() - 0.3).abs() < 1e-6);
        assert!(GroupKind::Militia.defends() && !GroupKind::Pack.defends());
    }
}
