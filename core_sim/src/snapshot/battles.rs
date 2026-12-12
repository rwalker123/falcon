//! **The battles section and the Warrior card's muster readout** (`docs/plan_battles.md`).
//!
//! Both are read straight off the sim: the section off the [`Battles`] resource (the battles at the
//! viewer's camps), the card's toe off [`crate::battle::camp_preview`], the very muster a battle would open with.

use std::collections::BTreeSet;

use sim_runtime::{BattleContingentState, BattleGroupState, BattleState, BattleToeRowState};

use crate::battle::muster::Muster;
use crate::battle::orders::front_word;
use crate::battle::round::break_point;
use crate::battle::{
    Battle, BattleGroup, BattleOutcome, Battles, Contingent, GroupKind, GroupOrder, MilitiaCall,
    Pursuit, SkillTier, Stance,
};
use crate::combat_config::BattleConfig;
use crate::components::BandId;
use crate::fauna::HerdRegistry;

/// What a battle that is still being fought publishes as its outcome.
const UNSETTLED: &str = "";

/// The wire word for a group's kind.
fn kind_word(kind: GroupKind) -> &'static str {
    match kind {
        GroupKind::Army => "army",
        GroupKind::Militia => "militia",
        GroupKind::Pack => "pack",
        GroupKind::Unit => "unit",
    }
}

/// The wire word for a stance.
fn stance_word(stance: Stance) -> &'static str {
    match stance {
        Stance::Defence => "defence",
        Stance::Attack => "attack",
    }
}

/// The wire word for a group's standing order.
fn order_word(order: GroupOrder) -> &'static str {
    match order {
        GroupOrder::Hold => "hold",
        GroupOrder::Regroup => "regroup",
        GroupOrder::Retreat => "retreat",
    }
}

/// The wire word for an outcome; [`UNSETTLED`] while the fighting goes on.
fn outcome_word(outcome: Option<BattleOutcome>) -> &'static str {
    match outcome {
        None => UNSETTLED,
        Some(BattleOutcome::CampHeld) => "camp_held",
        Some(BattleOutcome::CampTaken) => "camp_taken",
        Some(BattleOutcome::Spared) => "spared",
    }
}

/// The wire word for the militia call.
pub(crate) fn militia_call_word(call: MilitiaCall) -> &'static str {
    match call {
        MilitiaCall::None => "none",
        MilitiaCall::Half => "half",
        MilitiaCall::All => "all",
    }
}

fn group_state(group: &BattleGroup, config: &BattleConfig) -> BattleGroupState {
    BattleGroupState {
        kind: kind_word(group.kind).to_string(),
        start_count: group.start_count,
        standing: group.standing(),
        killed: group.killed,
        wounded: group.wounded,
        broken: group.broken,
        order: order_word(group.order).to_string(),
        pursue: group.pursuit == Pursuit::Pursue,
        break_point: break_point(group, config),
        front_order: front_word(group.front).to_string(),
        tiredness: group.mean_tiredness(),
        skill: group.skill,
        skill_tier: SkillTier::of(group.skill, config).word().to_string(),
        contingents: group
            .contingents
            .iter()
            .map(|c| BattleContingentState {
                weapon: c.weapon.clone().unwrap_or_default(),
                tier: c.tier.clone().unwrap_or_default(),
                stance: stance_word(c.stance).to_string(),
                standing: c.standing(),
                attack: c.attack,
                defense: c.defense,
                tiredness: if c.standing() > 0.0 {
                    c.tiredness_sum() / c.standing()
                } else {
                    0.0
                },
            })
            .collect(),
    }
}

fn battle_state(
    battle: &Battle,
    herds: Option<&HerdRegistry>,
    config: &BattleConfig,
) -> BattleState {
    BattleState {
        id: battle.id.0,
        camp: battle.camp.0,
        attacker: battle.attacker.label(),
        species: herds
            .and_then(|registry| {
                registry
                    .herds
                    .iter()
                    .find(|h| Some(h.id.as_str()) == battle.attacker.herd())
            })
            .map(|herd| herd.species.clone())
            .unwrap_or_default(),
        started_turn: battle.started_turn,
        rounds_fought: battle.rounds_fought,
        outcome: outcome_word(battle.outcome).to_string(),
        groups: battle
            .groups
            .iter()
            .map(|group| group_state(group, config))
            .collect(),
        surprised_defence: battle.surprise.defence,
        surprised_attack: battle.surprise.attack,
    }
}

/// **The battles at the viewer's own camps**, in id order. Another people's camps are theirs to know.
pub(crate) fn battle_states(
    battles: &Battles,
    herds: Option<&HerdRegistry>,
    own_bands: &BTreeSet<BandId>,
    config: &BattleConfig,
) -> Vec<BattleState> {
    battles
        .by_id
        .values()
        .filter(|battle| own_bands.contains(&battle.camp))
        .map(|battle| battle_state(battle, herds, config))
        .collect()
}

/// A group's contingents as toe rows, bare hands as an empty `item`.
fn toe_rows(group: &BattleGroup) -> Vec<BattleToeRowState> {
    group
        .contingents
        .iter()
        .filter(|c| c.standing() > 0.0)
        .map(|c| BattleToeRowState {
            stance: stance_word(c.stance).to_string(),
            item: c.weapon.clone().unwrap_or_default(),
            count: c.standing(),
            attack: c.attack,
            defense: c.defense,
        })
        .collect()
}

/// **The Warrior card's readout**, off one muster.
pub(crate) struct WarriorCard {
    pub army_toe: Vec<BattleToeRowState>,
    pub militia_toe: Vec<BattleToeRowState>,
    /// People who would fight holding a weapon.
    pub armed_count: f32,
    /// Bare-handed warriors plus workers the call asked for that no weapon could arm.
    pub armed_short: f32,
    /// Of [`Self::armed_short`], the workers the call asked for that no weapon could arm.
    pub militia_short: f32,
}

impl WarriorCard {
    pub(crate) fn of(muster: &Muster) -> Self {
        let armed = |group: &BattleGroup| -> f32 {
            group
                .contingents
                .iter()
                .filter(|c| c.weapon.is_some())
                .map(Contingent::standing)
                .sum()
        };
        let bare_army = muster.army.standing() - armed(&muster.army);
        Self {
            army_toe: toe_rows(&muster.army),
            militia_toe: toe_rows(&muster.militia),
            armed_count: armed(&muster.army) + armed(&muster.militia),
            armed_short: bare_army.max(0.0) + muster.militia_short,
            militia_short: muster.militia_short,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::combat::DamageLedger;

    fn group(kind: GroupKind, weapon: Option<&str>, standing: f32) -> BattleGroup {
        BattleGroup {
            kind,
            start_count: standing,
            contingents: vec![Contingent::fresh(
                weapon.map(str::to_string),
                None,
                Stance::Defence,
                standing,
                2.0,
                1.0,
            )],
            killed: 1.0,
            wounded: 0.5,
            order: GroupOrder::Hold,
            pursuit: Pursuit::Pursue,
            broken: false,
            ledger: DamageLedger::default(),
            break_point: None,
            front: Default::default(),
            skill: 0.0,
            unit: None,
        }
    }

    /// The section carries the viewer's own camps and never another people's.
    #[test]
    fn the_section_publishes_only_the_viewers_camps() {
        let mut battles = Battles::default();
        battles.begin(
            BandId(1),
            "herd-a".into(),
            3,
            vec![group(GroupKind::Army, Some("club"), 4.0)],
        );
        battles.begin(
            BandId(2),
            "herd-b".into(),
            3,
            vec![group(GroupKind::Army, None, 4.0)],
        );
        let own: BTreeSet<BandId> = [BandId(1)].into_iter().collect();
        let states = battle_states(
            &battles,
            None,
            &own,
            &crate::combat_config::CombatConfig::builtin().battle,
        );
        assert_eq!(states.len(), 1, "the other people's camp is theirs to know");
        assert_eq!(states[0].camp, 1);
        assert_eq!(states[0].attacker, "herd-a");
        assert_eq!(states[0].outcome, "", "unsettled while it is fought");
        assert_eq!(states[0].groups[0].kind, "army");
        assert!(states[0].groups[0].pursue);
        assert_eq!(states[0].groups[0].contingents[0].weapon, "club");

        let nobody = BTreeSet::new();
        assert!(battle_states(
            &battles,
            None,
            &nobody,
            &crate::combat_config::CombatConfig::builtin().battle
        )
        .is_empty());
    }

    /// The card's armed and short counts come off the same muster a battle would field.
    #[test]
    fn the_card_counts_armed_and_bare_warriors() {
        let muster = Muster {
            army: group(GroupKind::Army, None, 3.0),
            militia: group(GroupKind::Militia, Some("club"), 5.0),
            militia_called: 7.0,
            militia_short: 2.0,
        };
        let card = WarriorCard::of(&muster);
        assert_eq!(card.armed_count, 5.0);
        assert_eq!(card.armed_short, 3.0 + 2.0);
        assert_eq!(card.army_toe[0].item, "", "bare hands read as no item");
        assert_eq!(card.militia_toe[0].item, "club");
    }
}
