//! **Battles** — the brawl at one camp (`docs/plan_battles.md`, `.claude/rules/core_sim/battles.md`).
//!
//! A battle wraps [`crate::combat::resolve_fight`] and never reshapes it: it decides *who stands on
//! which side with which weapon*, calls the resolver once per round, and carries the result between
//! rounds and turns. Nothing here holds a tunable — every number is a lever in
//! `combat_config.json` → `battle` ([`crate::combat_config::BattleConfig`]) or a species field — and
//! nothing here knows how far anyone can walk: that is [`crate::movement`], reached through
//! [`is_fighting_group`] and `movement::outpaces`.
//!
//! **State holds no `Entity`.** A battle names its camp by [`BandId`] and its attacker by herd id, so
//! the [`Battles`] resource rides a checkpoint and a save as it stands.

pub mod aftermath;
pub mod field;
pub mod front;
pub mod garrison;
pub mod muster;
pub mod orders;
mod recon;
pub mod round;
pub mod skill;
pub mod strength;
pub mod surprise;
pub mod system;
pub mod unit_battle;
pub mod witness;

use std::collections::BTreeMap;

use bevy::prelude::{Resource, UVec2};
use serde::{Deserialize, Serialize};

pub use muster::militia_weapon_order;
pub use skill::{BandSkill, SkillTier};
pub use surprise::{is_surprised, WorldView};
pub use system::{
    army_weapons_in_use, camp_preview, camp_strength_of, camp_weapons, guard_strength_of,
    militia_weapon_need, muster_carried_battles, pack_pursuit, record_last_camp_battle,
    resolve_battles, BattleConfigs, CampKit, HqHeads, MilitiaNeed,
};

use crate::army::{OrderOfBattle, UnitId};
use crate::combat::DamageLedger;
use crate::components::BandId;
use crate::orders::FactionId;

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
    /// **A marching unit of another people** attacking the camp (`army::march`): people on the
    /// attacking side, fighting under its own unit's orders.
    Unit,
}

impl GroupKind {
    /// Whether this group is on the camp's side of the fight.
    pub fn defends(self) -> bool {
        matches!(self, Self::Army | Self::Militia)
    }

    /// Whether the group is made of people (everything but a pack): their body, tire rate, stride
    /// and skill.
    pub fn is_people(self) -> bool {
        !matches!(self, Self::Pack)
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

/// **How a group ranks its fighters for the places at the front** (the Warrior card's setting, and a
/// per-battle order). One ranking with one setting changed (`battle/front.rs`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum FrontOrder {
    /// The most damage **this round** goes first. The standing answer.
    #[default]
    StrikeHard,
    /// The most damage **before they fall** goes first: how long a fighter lasts at the front times
    /// what it deals each round.
    WearThemDown,
}

/// Two cohorts of one block whose tiredness differs by less than this are merged after a round, so a
/// block's cohort list stays bounded. A structural constant, not a tuning lever: it only keeps the
/// list short, and at this gap the merge moves a fighter's tiredness by at most this much.
pub const COHORT_MERGE_GAP: f32 = 0.02;

/// A cohort that has none of its fighters left is dropped when the list is merged.
const EMPTY_COHORT: f32 = 0.0;

/// Tiredness of a fighter who has not fought.
pub const FRESH: f32 = 0.0;

/// **Fighters of one block who are equally tired.** Tiredness is in `[0, 1]`, `0` fresh.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Cohort {
    pub standing: f32,
    pub tiredness: f32,
}

/// **The multiplier a cohort fights at for its tiredness** - `max(floor, 1 - tiredness)`. It scales
/// the cohort's landing chance and its defence (a tired fighter lands less and is easier to hit).
pub fn fatigue_multiplier(tiredness: f32, floor: f32) -> f32 {
    (1.0 - tiredness).max(floor)
}

/// **One block of fighters with one weapon and one stance.** `weapon` is `None` for bare hands (or a
/// beast's own body). `attack` / `defense` are the per-unit values the muster priced it at, stored so
/// a round resolves, and the wire reads, exactly what was mustered. The block's fighters are kept as
/// a short list of [`Cohort`]s by tiredness.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Contingent {
    pub weapon: Option<String>,
    pub tier: Option<String>,
    pub stance: Stance,
    pub attack: f32,
    pub defense: f32,
    /// Fighters still standing in this block (fractional, like every headcount in the sim), by how
    /// tired they are. Never empty of meaning: a block with nobody left holds no cohort.
    pub cohorts: Vec<Cohort>,
}

impl Contingent {
    /// A block of `standing` fresh fighters.
    pub fn fresh(
        weapon: Option<String>,
        tier: Option<String>,
        stance: Stance,
        standing: f32,
        attack: f32,
        defense: f32,
    ) -> Self {
        Self {
            weapon,
            tier,
            stance,
            attack,
            defense,
            cohorts: vec![Cohort {
                standing,
                tiredness: FRESH,
            }],
        }
    }

    /// Fighters still standing in this block.
    pub fn standing(&self) -> f32 {
        self.cohorts.iter().map(|c| c.standing).sum()
    }

    /// The block's standing-weighted mean tiredness (`0` when nobody stands).
    pub fn tiredness_sum(&self) -> f32 {
        self.cohorts.iter().map(|c| c.standing * c.tiredness).sum()
    }

    /// Merge cohorts whose tiredness differs by less than [`COHORT_MERGE_GAP`] and drop the empty
    /// ones, so the list stays bounded however many rounds were fought.
    pub fn merge_cohorts(&mut self) {
        self.cohorts.retain(|c| c.standing > EMPTY_COHORT);
        self.cohorts
            .sort_by(|a, b| a.tiredness.total_cmp(&b.tiredness));
        let mut merged: Vec<Cohort> = Vec::with_capacity(self.cohorts.len());
        for cohort in self.cohorts.drain(..) {
            match merged.last_mut() {
                Some(last) if cohort.tiredness - last.tiredness < COHORT_MERGE_GAP => {
                    let total = last.standing + cohort.standing;
                    last.tiredness = (last.tiredness * last.standing
                        + cohort.tiredness * cohort.standing)
                        / total;
                    last.standing = total;
                }
                _ => merged.push(cohort),
            }
        }
        self.cohorts = merged;
    }

    /// Everyone recovers `amount` of tiredness, floored at fresh.
    pub fn recover(&mut self, amount: f32) {
        for cohort in &mut self.cohorts {
            cohort.tiredness = (cohort.tiredness - amount).max(FRESH);
        }
        self.merge_cohorts();
    }
}

/// **What leaders add to a group**, each a share; all `0` with no leader.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct Lead {
    /// Added to attack and defence: the general help.
    pub both: f32,
    /// Added to attack while the group is on the attacking side.
    pub attacking: f32,
    /// Added to defence while it defends.
    pub defending: f32,
    /// The share its break point is raised by.
    pub hold: f32,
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
    /// The fraction of a soldier's death carried to the next round: a round's whole losses are split
    /// killed / wounded in whole soldiers, and what the split cannot make into one waits here. Dropped
    /// with the group when the battle ends.
    pub killed_carry: f32,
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
    /// How this group ranks its fighters for the places at the front.
    pub front: FrontOrder,
    /// This group's skill level (`[0, skill_max]`): multiplies its people's attack and defence by
    /// `(1 + skill)`. A working copy of the band's [`BandSkill`], copied in before a turn's rounds
    /// and written back after; a pack's stays `0`.
    pub skill: f32,
    /// What its leaders add above its skill (`leader_help`). Set each turn from where everyone
    /// stands; all `0` with no leader.
    #[serde(default)]
    pub lead: Lead,
    /// The unit a [`GroupKind::Unit`] group is; `None` for every other kind.
    #[serde(default)]
    pub unit: Option<UnitId>,
    /// A Unit group of a field battle that stands on the side [`GroupKind::defends`] names for a camp
    /// battle (the unit of the higher id's people); `false` everywhere else.
    pub holds_side: bool,
}

impl BattleGroup {
    /// Whether the group is on the camp's side of the fight - or, in a field battle, the second
    /// people's. The one question every round asks of a group's side.
    pub fn defends(&self) -> bool {
        self.kind.defends() || self.holds_side
    }

    /// Fighters still standing across every contingent.
    pub fn standing(&self) -> f32 {
        self.contingents.iter().map(Contingent::standing).sum()
    }

    /// The standing-weighted mean tiredness of the group (`0` when nobody stands).
    pub fn mean_tiredness(&self) -> f32 {
        let standing = self.standing();
        if standing <= 0.0 {
            return FRESH;
        }
        self.contingents
            .iter()
            .map(Contingent::tiredness_sum)
            .sum::<f32>()
            / standing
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

/// **Who a battle's attacking side is.** A pack is one herd; a marching unit's battle may field
/// several Unit groups of the one people (`attacker` names the unit that opened it).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum Attacker {
    Pack { herd: String },
    Unit { faction: FactionId, unit: UnitId },
}

impl Attacker {
    /// The herd id of a pack attacker.
    pub fn herd(&self) -> Option<&str> {
        match self {
            Attacker::Pack { herd } => Some(herd),
            Attacker::Unit { .. } => None,
        }
    }

    /// A stable text label: the herd id, or `unit-<id>`.
    pub fn label(&self) -> String {
        match self {
            Attacker::Pack { herd } => herd.clone(),
            Attacker::Unit { unit, .. } => format!("unit-{}", unit.0),
        }
    }
}

/// **Where a battle is fought**: at a camp, or in the open where two marching units met.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BattleSite {
    /// The camp under attack.
    Camp(BandId),
    /// A field battle: no camp, only Unit groups, fought at the hex where the units made contact.
    Field { tile: UVec2 },
}

impl BattleSite {
    /// The camp, for a camp battle.
    pub fn camp(self) -> Option<BandId> {
        match self {
            BattleSite::Camp(camp) => Some(camp),
            BattleSite::Field { .. } => None,
        }
    }
}

/// **One battle**: the site, the attacker, and the groups between them.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Battle {
    pub id: BattleId,
    /// Where it is fought.
    pub site: BattleSite,
    /// Who attacks: a pack or a marching unit.
    pub attacker: Attacker,
    /// The turn the battle began on.
    pub started_turn: u64,
    /// Rounds fought so far, across every turn.
    pub rounds_fought: u32,
    pub groups: Vec<BattleGroup>,
    /// `None` while the fighting goes on.
    pub outcome: Option<BattleOutcome>,
    /// Which sides were caught unready when the battle opened ([`is_surprised`]).
    pub surprise: Surprise,
    /// **Every round of the battle, one entry each, oldest first** (appended by [`round::fight_turn`],
    /// never cleared): each group's ledger after the round, stamped with the turn it was fought on.
    /// Groups are only ever appended to a battle (reinforcements), so an earlier entry may hold
    /// fewer groups than a later one.
    pub round_log: Vec<RoundLogEntry>,
    /// The fraction of a hidden person's death the strays' blows have dealt and not yet finished,
    /// carried to the next round (whole people only fall). Dropped when the battle ends.
    pub hidden_killed_carry: f32,
    /// The same for the hidden people's wounds.
    pub hidden_wounded_carry: f32,
    /// Hidden people killed or wounded so far this turn (reset by [`round::fight_turn`]): the hidden
    /// count is fixed for a turn, so the rounds share one cap.
    pub hidden_lost_this_turn: f32,
    /// Hidden people killed over the battle's life (whole, cumulative): the dead no group's ledger
    /// carries. Always 0 off a camp battle.
    pub hidden_killed: f32,
    /// Hidden people wounded over the battle's life (whole, cumulative).
    pub hidden_wounded: f32,
    /// **Set once the battle has outlived its settling turn** (`system::battle_system` marks it at
    /// the next turn's start, after crediting the peoples that fought it). Only a settled camp battle
    /// whose camp is still occupied reaches that turn; a carried battle is published as it settled
    /// and nothing credits, witnesses or fights it again.
    pub carried: bool,
    /// **The units whose soldiers make up the camp's Army group**, with the heads each fielded when
    /// the battle opened. The group pools them, so this is the only record of who defended.
    pub defenders: Vec<(UnitId, u32)>,
    /// Units whose leader died in this battle: shaken until it ends.
    #[serde(default)]
    pub shaken: std::collections::BTreeSet<UnitId>,
}

/// One defending unit's part in a camp battle ([`Battle::defending_units`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DefendingUnit {
    pub unit: UnitId,
    /// Whole soldiers it fielded.
    pub fielded: u32,
    /// Its share of the Army group's dead, whole, by heads.
    pub fallen: u32,
}

/// One group's ledger after a round (a [`Battle::round_log`] row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RoundLogGroup {
    pub standing: f32,
    pub killed: f32,
    pub wounded: f32,
    pub broken: bool,
}

/// One round of a battle: its number (`rounds_fought` after it, cumulative across turns), the turn
/// it was fought on and every group's ledger, in [`Battle::groups`] order as they stood then (a
/// group that joined later is absent from earlier entries).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RoundLogEntry {
    pub round: u32,
    /// The tick the round was fought on, the clock [`Battle::started_turn`] uses.
    pub turn: u64,
    pub groups: Vec<RoundLogGroup>,
    /// [`Battle::hidden_killed`] after the round.
    pub hidden_killed: f32,
    /// [`Battle::hidden_wounded`] after the round.
    pub hidden_wounded: f32,
}

/// **Which sides of a battle are surprised.** Its effect is round 1 only
/// (`battle.surprise_ready_share`, `battle.surprise_landing`, and a surprised camp's militia arrives
/// a round late).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct Surprise {
    /// The camp's side (army and militia).
    pub defence: bool,
    /// The attacking side.
    pub attack: bool,
}

impl Surprise {
    /// Whether the side `defends` names is surprised.
    pub fn of_side(&self, defends: bool) -> bool {
        if defends {
            self.defence
        } else {
            self.attack
        }
    }
}

/// The round a battle's surprise bites in: its first.
pub const SURPRISE_ROUND: u32 = 1;

impl Battle {
    /// **Each unit defending the camp from its station**, with what it fielded and lost so far. A
    /// unit that has since left the camp is not listed; its share of the dead stays its own.
    pub fn defending_units(&self, oob: &OrderOfBattle) -> Vec<DefendingUnit> {
        let (Some(camp), Some(army)) = (self.site.camp(), self.group(GroupKind::Army)) else {
            return Vec::new();
        };
        let heads: Vec<u32> = self.defenders.iter().map(|(_, heads)| *heads).collect();
        let fallen = garrison::split_whole(army.killed.round() as u32, &heads);
        self.defenders
            .iter()
            .zip(fallen)
            .filter(|((unit, _), _)| {
                oob.get(*unit).and_then(|found| found.stands_at()) == Some(camp)
            })
            .map(|((unit, fielded), fallen)| DefendingUnit {
                unit: *unit,
                fielded: *fielded,
                fallen,
            })
            .collect()
    }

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
    /// Open a battle at `camp` against the pack `attacker` (a herd id), returning its id.
    pub fn begin(
        &mut self,
        camp: BandId,
        attacker: String,
        started_turn: u64,
        groups: Vec<BattleGroup>,
    ) -> BattleId {
        self.begin_with(
            camp,
            Attacker::Pack { herd: attacker },
            started_turn,
            groups,
        )
    }

    /// Open a battle at `camp` against any [`Attacker`], returning its id.
    pub fn begin_with(
        &mut self,
        camp: BandId,
        attacker: Attacker,
        started_turn: u64,
        groups: Vec<BattleGroup>,
    ) -> BattleId {
        self.begin_at(BattleSite::Camp(camp), attacker, started_turn, groups)
    }

    /// Open a battle at any [`BattleSite`], returning its id.
    pub fn begin_at(
        &mut self,
        site: BattleSite,
        attacker: Attacker,
        started_turn: u64,
        groups: Vec<BattleGroup>,
    ) -> BattleId {
        let id = BattleId(self.next_id.max(FIRST_BATTLE_ID));
        self.next_id = id.0 + 1;
        self.by_id.insert(
            id,
            Battle {
                id,
                site,
                attacker,
                started_turn,
                rounds_fought: 0,
                groups,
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
            },
        );
        id
    }

    /// The unsettled battle at `camp`, if any.
    pub fn at_camp(&self, camp: BandId) -> Option<&Battle> {
        self.by_id
            .values()
            .find(|b| b.site == BattleSite::Camp(camp) && b.outcome.is_none())
    }

    /// The unsettled battle `unit` has a group in, at a camp or in the field.
    pub fn of_unit(&self, unit: UnitId) -> Option<&Battle> {
        self.by_id
            .values()
            .find(|b| b.outcome.is_none() && b.groups.iter().any(|g| g.unit == Some(unit)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn group(kind: GroupKind, standing: f32) -> BattleGroup {
        BattleGroup {
            kind,
            start_count: standing,
            contingents: vec![Contingent::fresh(
                None,
                None,
                Stance::Defence,
                standing,
                1.0,
                1.0,
            )],
            killed: 0.0,
            wounded: 0.0,
            killed_carry: 0.0,
            order: GroupOrder::default(),
            pursuit: Pursuit::default(),
            broken: false,
            ledger: DamageLedger::default(),
            break_point: None,
            front: FrontOrder::default(),
            skill: 0.0,
            lead: Lead::default(),
            unit: None,
            holds_side: false,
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
