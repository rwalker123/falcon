//! **The battles section and the Warrior card's muster readout** (`docs/plan_battles.md`).
//!
//! Both are read straight off the sim: the section off the [`Battles`] resource (the battles at the
//! viewer's camps), the card's toe off [`crate::battle::camp_preview`], the very muster a battle would open with.

use bevy::prelude::UVec2;
use std::collections::BTreeSet;

use std::collections::BTreeMap;

use sim_runtime::{
    BattleContingentState, BattleGroupState, BattleRoundGroupState, BattleRoundState, BattleState,
    BattleToeRowState,
};

use crate::army::{ArmyNames, OrderOfBattle, UnitId};
use crate::battle::muster::Muster;
use crate::battle::orders::front_word;
use crate::battle::round::{break_point, Bodies};
use crate::battle::strength::blocks_strength;
use crate::battle::{
    Attacker, Battle, BattleGroup, BattleOutcome, BattleSite, Battles, Contingent, GroupKind,
    GroupOrder, Pursuit, SkillTier, Stance,
};
use crate::combat::{CombatStats, CombatTuning};
use crate::combat_config::BattleConfig;
use crate::components::BandId;
use crate::fauna::HerdRegistry;
use crate::fauna_config::FaunaConfig;
use crate::orders::FactionId;

/// The wire word of a pack attacker.
const ATTACKER_PACK: &str = "pack";
/// The wire word of a marching-unit attacker.
const ATTACKER_UNIT: &str = "unit";
/// A unit out of battle is at full morale.
pub(crate) const STEADY_MORALE: f32 = 1.0;

/// What a unit in a battle reads on the army section: the battle, its morale, its tiredness, whether
/// its group broke.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct UnitInBattle {
    pub battle: u64,
    pub morale: f32,
    pub fatigue: f32,
    pub routed: bool,
    /// What the unit fielded in this battle and how many of them have died in it, so far.
    pub fielded: u32,
    pub fallen: u32,
}

/// **Each unit's reading of the battle it fights in**, keyed by unit. Morale is `1 - loss share / break
/// point` (the engine's own `break_point`), clamped to `0..=1`. A unit defending the camp it stands in
/// has no group of its own: it reads the camp's Army group, which its soldiers are part of, until the
/// battle has settled and been published once.
pub(crate) fn unit_battle_readings(
    battles: &Battles,
    oob: &OrderOfBattle,
    config: &BattleConfig,
) -> BTreeMap<UnitId, UnitInBattle> {
    let mut out = BTreeMap::new();
    for battle in battles.by_id.values() {
        let reading = |group: &BattleGroup, fielded: u32, fallen: u32| {
            let point = break_point(group, config);
            let morale = if point > 0.0 {
                (STEADY_MORALE - group.loss_share() / point).clamp(0.0, STEADY_MORALE)
            } else {
                STEADY_MORALE
            };
            UnitInBattle {
                battle: battle.id.0,
                morale,
                fatigue: group.mean_tiredness(),
                routed: group.broken,
                fielded,
                fallen,
            }
        };
        for group in &battle.groups {
            let Some(unit) = group.unit else { continue };
            let fielded = group.start_count.round() as u32;
            out.insert(unit, reading(group, fielded, group.killed.round() as u32));
        }
        if battle.carried {
            continue;
        }
        if let Some(army) = battle.group(GroupKind::Army) {
            for defender in battle.defending_units(oob) {
                out.insert(
                    defender.unit,
                    reading(army, defender.fielded, defender.fallen),
                );
            }
        }
    }
    out
}

/// The resolved names of every unit with a group in a battle, whichever people it belongs to.
pub(crate) fn attacker_names(
    battles: &Battles,
    oob: &OrderOfBattle,
    names: &ArmyNames<'_>,
) -> BTreeMap<UnitId, String> {
    battles
        .by_id
        .values()
        .flat_map(|battle| {
            let attacker = match &battle.attacker {
                Attacker::Unit { unit, .. } => Some(*unit),
                Attacker::Pack { .. } => None,
            };
            attacker
                .into_iter()
                .chain(battle.groups.iter().filter_map(|group| group.unit))
        })
        .map(|unit| (unit, oob.unit_name(unit, names)))
        .collect()
}

/// **Who a battle is published to**: the camp's people, every people with a unit in it, and any
/// people whose map shows the battle's site tile `Active` (an onlooker). The participating peoples
/// are read off the groups' units through the order of battle, and the attacker's own.
fn reaches(battle: &Battle, viewer: &BattleViewer<'_>) -> bool {
    let (faction, own_bands, oob) = (viewer.faction, viewer.own_bands, viewer.oob);
    if participates(battle, faction, own_bands, oob) {
        return true;
    }
    // An onlooker: a people with no part in the battle sees it when its site tile is in sight.
    site_tile(battle, viewer.camps).is_some_and(|tile| (viewer.visible)(tile))
}

/// **The tile a battle is fought on**: a camp's own tile, or the field hex. The wire's onlooker test
/// and the feed's witness line ([`crate::battle::witness`]) both ask it, so they cannot disagree.
pub(crate) fn site_tile(battle: &Battle, camps: &BTreeMap<BandId, CampInfo>) -> Option<UVec2> {
    match battle.site {
        BattleSite::Camp(camp) => camps.get(&camp).and_then(|info| info.tile),
        BattleSite::Field { tile } => Some(tile),
    }
}

/// Whether the viewer's people has a part in the battle: its camp, its attacking unit or a unit group.
pub(crate) fn participates(
    battle: &Battle,
    viewer: FactionId,
    own_bands: &BTreeSet<BandId>,
    oob: Option<&OrderOfBattle>,
) -> bool {
    if battle
        .site
        .camp()
        .is_some_and(|camp| own_bands.contains(&camp))
    {
        return true;
    }
    if let Attacker::Unit { faction, .. } = &battle.attacker {
        if *faction == viewer {
            return true;
        }
    }
    oob.is_some_and(|oob| {
        battle
            .groups
            .iter()
            .filter_map(|group| group.unit)
            .any(|unit| oob.units.get(&unit).is_some_and(|u| u.faction == viewer))
    })
}

/// The wire word for a battle at a camp.
const SITE_CAMP: &str = "camp";
/// The wire word for a battle in the open.
const SITE_FIELD: &str = "field";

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

fn group_state(
    group: &BattleGroup,
    config: &BattleConfig,
    unit_names: &BTreeMap<UnitId, String>,
    oob: Option<&OrderOfBattle>,
    viewer: &BattleViewer<'_>,
    bodies: &Bodies,
) -> BattleGroupState {
    BattleGroupState {
        strength: blocks_strength(
            group
                .contingents
                .iter()
                .map(|c| (c.standing(), c.attack, c.defense)),
            &bodies.of(group.kind),
            &viewer.person,
            viewer.tuning,
        )
        .round() as u32,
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
        unit_id: group.unit.map_or(0, |unit| unit.0),
        unit_name: group
            .unit
            .and_then(|unit| unit_names.get(&unit).cloned())
            .unwrap_or_default(),
        unit_faction: group
            .unit
            .and_then(|unit| oob?.units.get(&unit))
            .map_or(0, |unit| unit.faction.0),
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
    viewer: &BattleViewer<'_>,
    config: &BattleConfig,
) -> BattleState {
    let (unit_names, oob) = (viewer.unit_names, viewer.oob);
    let camp = battle.site.camp().and_then(|band| viewer.camps.get(&band));
    let species = herds
        .and_then(|registry| {
            registry
                .herds
                .iter()
                .find(|h| Some(h.id.as_str()) == battle.attacker.herd())
        })
        .map(|herd| herd.species.clone())
        .unwrap_or_default();
    // The pack's soldier: its species' combat profile (people's groups fight on the `person` row).
    let bodies = Bodies {
        people: viewer.person,
        pack: viewer
            .fauna
            .and_then(|fauna| fauna.species_by_display(&species))
            .map_or(viewer.person, |def| def.combat),
    };
    let (animal, animals) = match &battle.attacker {
        Attacker::Pack { .. } => viewer
            .fauna
            .and_then(|fauna| fauna.species_by_display(&species))
            .map(|def| {
                (
                    def.animal_name_or().to_string(),
                    def.animal_plural_or().to_string(),
                )
            })
            .unwrap_or_default(),
        Attacker::Unit { .. } => Default::default(),
    };
    let (attacker_kind, faction, unit, attacker_name) = match &battle.attacker {
        Attacker::Pack { .. } => (ATTACKER_PACK, None, 0, species.clone()),
        Attacker::Unit { faction, unit } => (
            ATTACKER_UNIT,
            Some(faction.0),
            unit.0,
            unit_names.get(unit).cloned().unwrap_or_default(),
        ),
    };
    let (site_kind, field) = match battle.site {
        BattleSite::Camp(_) => (SITE_CAMP, UVec2::ZERO),
        BattleSite::Field { tile } => (SITE_FIELD, tile),
    };
    BattleState {
        attacker_kind: attacker_kind.to_string(),
        attacker_faction: faction.unwrap_or(0),
        has_attacker_faction: faction.is_some(),
        attacker_unit: unit,
        attacker_name,
        id: battle.id.0,
        camp: battle.site.camp().map_or(0, |camp| camp.0),
        site_kind: site_kind.to_string(),
        field_x: field.x,
        field_y: field.y,
        attacker: battle.attacker.label(),
        species,
        started_turn: battle.started_turn,
        rounds_fought: battle.rounds_fought,
        outcome: outcome_word(battle.outcome).to_string(),
        groups: battle
            .groups
            .iter()
            .map(|group| group_state(group, config, unit_names, oob, viewer, &bodies))
            .collect(),
        surprised_defence: battle.surprise.defence,
        surprised_attack: battle.surprise.attack,
        round_log: battle
            .round_log
            .iter()
            .map(|round| BattleRoundState {
                round: round.round,
                turn: round.turn,
                groups: round
                    .groups
                    .iter()
                    .map(|group| BattleRoundGroupState {
                        standing: group.standing,
                        killed: group.killed,
                        wounded: group.wounded,
                        broken: group.broken,
                    })
                    .collect(),
                hidden_killed: round.hidden_killed,
                hidden_wounded: round.hidden_wounded,
            })
            .collect(),
        hidden_killed: battle.hidden_killed,
        hidden_wounded: battle.hidden_wounded,
        camp_faction: camp.map_or(0, |info| info.faction.0),
        has_camp_faction: camp.is_some(),
        camp_name: camp.map(|info| info.name.clone()).unwrap_or_default(),
        camp_x: camp.and_then(|info| info.tile).map_or(0, |tile| tile.x),
        camp_y: camp.and_then(|info| info.tile).map_or(0, |tile| tile.y),
        attacker_animal: animal,
        attacker_animals: animals,
    }
}

/// What the section needs of a camp band to name the camp side of a battle and place it.
#[derive(Debug, Clone)]
pub(crate) struct CampInfo {
    pub faction: FactionId,
    pub name: String,
    pub tile: Option<UVec2>,
}

/// The viewer's side of the section: who is looking, which bands are theirs, and the order of battle
/// that names the peoples of a battle's units.
pub(crate) struct BattleViewer<'a> {
    pub faction: FactionId,
    pub own_bands: &'a BTreeSet<BandId>,
    /// Every camp band's people, name and tile, whichever people it belongs to.
    pub camps: &'a BTreeMap<BandId, CampInfo>,
    /// Whether the viewer's map shows a tile `Active` (`fog_enabled` off sees everything).
    pub visible: &'a dyn Fn(UVec2) -> bool,
    pub oob: Option<&'a OrderOfBattle>,
    pub unit_names: &'a BTreeMap<UnitId, String>,
    /// The bare-handed `person` row: the body of a people's group and the yardstick of every worth.
    pub person: CombatStats,
    pub tuning: &'a CombatTuning,
    /// Where a pack group's species `combat` profile is read from.
    pub fauna: Option<&'a FaunaConfig>,
}

/// **The battles the viewer is in or can see**, in id order. A battle reaches the camp's people, every
/// people with a unit group in it, and any other people whose map shows its site tile `Active`.
pub(crate) fn battle_states(
    battles: &Battles,
    herds: Option<&HerdRegistry>,
    viewer: &BattleViewer<'_>,
    config: &BattleConfig,
) -> Vec<BattleState> {
    battles
        .by_id
        .values()
        .filter(|battle| reaches(battle, viewer))
        .map(|battle| battle_state(battle, herds, viewer, config))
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
    /// The workers the militia call would bring in now: the muster's own called count, so the card
    /// and a battle cannot disagree.
    pub militia_called: f32,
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
            militia_called: muster.militia_called,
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
            killed_carry: 0.0,
            order: GroupOrder::Hold,
            pursuit: Pursuit::Pursue,
            broken: false,
            ledger: DamageLedger::default(),
            lead: Default::default(),
            break_point: None,
            front: Default::default(),
            skill: 0.0,
            unit: None,
            holds_side: false,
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
        let names = BTreeMap::new();
        let mut camps = BTreeMap::new();
        for band in [BandId(1), BandId(2)] {
            camps.insert(
                band,
                CampInfo {
                    faction: FactionId(band.0 as u32 - 1),
                    name: format!("Camp {}", band.0),
                    tile: Some(UVec2::new(band.0 as u32, 0)),
                },
            );
        }
        let blind = |_: UVec2| false;
        let tuning = crate::combat_config::CombatConfig::builtin().tuning();
        let viewer = BattleViewer {
            faction: FactionId(0),
            own_bands: &own,
            camps: &camps,
            visible: &blind,
            oob: None,
            unit_names: &names,
            person: CombatStats::default(),
            tuning: &tuning,
            fauna: None,
        };
        let states = battle_states(
            &battles,
            None,
            &viewer,
            &crate::combat_config::CombatConfig::builtin().battle,
        );
        assert_eq!(states.len(), 1, "the other people's camp is theirs to know");
        assert_eq!(states[0].camp, 1);
        assert_eq!(states[0].attacker, "herd-a");
        assert_eq!(states[0].outcome, "", "unsettled while it is fought");
        assert_eq!(states[0].groups[0].kind, "army");
        assert!(states[0].groups[0].pursue);
        assert_eq!(states[0].groups[0].contingents[0].weapon, "club");
        assert!(states[0].has_camp_faction && states[0].camp_faction == 0);
        assert_eq!(states[0].camp_name, "Camp 1");
        assert_eq!((states[0].camp_x, states[0].camp_y), (1, 0));

        let nobody = BTreeSet::new();
        let viewer = BattleViewer {
            own_bands: &nobody,
            ..viewer
        };
        assert!(battle_states(
            &battles,
            None,
            &viewer,
            &crate::combat_config::CombatConfig::builtin().battle
        )
        .is_empty());

        // An onlooker whose sight holds a camp's tile gets that camp's battle and no other.
        let sees_camp_two = |tile: UVec2| tile == UVec2::new(2, 0);
        let viewer = BattleViewer {
            visible: &sees_camp_two,
            ..viewer
        };
        let seen = battle_states(
            &battles,
            None,
            &viewer,
            &crate::combat_config::CombatConfig::builtin().battle,
        );
        assert_eq!(seen.len(), 1);
        assert_eq!((seen[0].camp, seen[0].camp_faction), (2, 1));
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
