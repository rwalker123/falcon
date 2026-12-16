//! **Strength and Readiness** — what a force is worth, as one number every reader shares
//! (`docs/plan_battles.md` -> "Decided: Strength, Readiness and the force card"). Pure: weapons,
//! headcounts and tuning in, numbers out; nothing read from the world.
//!
//! - A soldier's **worth** is the damage he does per blow over the damage a bare-handed person does
//!   to him, so a bare person is exactly `1.0` and a better weapon is worth more ([`soldier_worth`]).
//! - **Strength** is the sum of the worths of a force's soldiers, armed best-first from the weapons
//!   on hand, the rest bare-handed ([`strength`]). Skill is not counted.
//! - **Readiness** is the Strength of the fit soldiers over the Strength of the whole roll, times
//!   the fatigue multiplier ([`readiness`]); the word is [`readiness_word`].

use crate::battle::fatigue_multiplier;
use crate::battle::muster::Weapon;
use crate::combat::{expected_damage_per_blow, CombatStats, CombatTuning};
use crate::combat_config::WarConfig;
use crate::equipment_config::WieldProfile;

/// The worth of a bare-handed person: the unit every other worth is measured in.
pub const BARE_WORTH: f32 = 1.0;

/// Readiness of a force with nothing on its roll (nothing is missing from it).
pub const FULL_READINESS: f32 = 1.0;

/// The words a Readiness reads as.
pub const READINESS_FRESH: &str = "fresh";
pub const READINESS_WORN: &str = "worn";
pub const READINESS_BATTERED: &str = "battered";

/// Which wield profile a force's soldiers use.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Wielder {
    /// A warrior's profile: the army, a unit, a Squad.
    Warrior,
    /// The militia's profile.
    Militia,
}

impl Wielder {
    fn profile(self, weapon: &Weapon) -> Option<WieldProfile> {
        match self {
            Wielder::Warrior => weapon.warrior,
            Wielder::Militia => weapon.militia,
        }
    }
}

/// **What one soldier with `stats` is worth**: the expected damage per blow he deals a bare-handed
/// person over the expected damage that person deals him. `person` is the bare-handed `person` row
/// (durability included), so a soldier who *is* the bare person is worth exactly [`BARE_WORTH`].
pub fn soldier_worth(stats: &CombatStats, person: &CombatStats, tuning: &CombatTuning) -> f32 {
    let dealt = expected_damage_per_blow(stats, 1.0, person, tuning);
    let taken = expected_damage_per_blow(person, 1.0, stats, tuning);
    if taken <= 0.0 {
        return BARE_WORTH;
    }
    dealt / taken
}

/// **What a battle group's standing soldiers are worth**: each contingent's `standing` at the
/// `attack` and `defense` it was mustered with, on `body` (the people's `person` row, or a pack's
/// species `combat` profile), priced against the bare `person` like every other worth. Skill is not
/// counted. `blocks` is `(standing, attack, defense)` per contingent.
pub fn blocks_strength(
    blocks: impl IntoIterator<Item = (f32, f32, f32)>,
    body: &CombatStats,
    person: &CombatStats,
    tuning: &CombatTuning,
) -> f32 {
    blocks
        .into_iter()
        .map(|(standing, attack, defense)| {
            let stats = CombatStats {
                attack,
                defense,
                ..*body
            };
            standing.max(0.0) * soldier_worth(&stats, person, tuning)
        })
        .sum()
}

/// The stats a person fights at with `profile` in hand.
fn armed_stats(profile: &WieldProfile, person: &CombatStats) -> CombatStats {
    CombatStats {
        attack: profile.attack,
        defense: profile.defense,
        full_strength: profile.full_strength,
        crowd_falloff: profile.crowd_falloff,
        ..*person
    }
}

/// One stock of a weapon, priced: its worth in a soldier's hand and how many whole units remain.
#[derive(Debug, Clone)]
struct Stock<'a> {
    weapon: &'a Weapon,
    worth: f32,
    left: u32,
}

/// The weapons a `wielder` may hold, best worth first (ties by item then tier).
fn stocks<'a>(
    weapons: &'a [Weapon],
    wielder: Wielder,
    person: &CombatStats,
    tuning: &CombatTuning,
) -> Vec<Stock<'a>> {
    let mut out: Vec<Stock<'a>> = weapons
        .iter()
        .filter_map(|weapon| {
            let profile = wielder.profile(weapon)?;
            let worth = soldier_worth(&armed_stats(&profile, person), person, tuning);
            // A soldier never takes up a weapon that makes him worth less than his bare hands.
            (worth >= BARE_WORTH).then(|| Stock {
                weapon,
                worth,
                left: weapon.count.max(0.0).floor() as u32,
            })
        })
        .collect();
    out.sort_by(|a, b| {
        b.worth
            .total_cmp(&a.worth)
            .then_with(|| (&a.weapon.item, &a.weapon.tier).cmp(&(&b.weapon.item, &b.weapon.tier)))
    });
    out
}

/// Arm `soldiers` best-first from `stocks` (spending their counts); the rest are bare-handed.
fn arm(soldiers: u32, stocks: &mut [Stock<'_>]) -> f32 {
    let mut left = soldiers;
    let mut total = 0.0;
    for stock in stocks.iter_mut() {
        let take = left.min(stock.left);
        total += take as f32 * stock.worth;
        stock.left -= take;
        left -= take;
    }
    total + left as f32 * BARE_WORTH
}

/// **THE Strength function** — `soldiers` armed best-first from `weapons` (whole counts), as
/// `wielder` holds them, the rest bare-handed; the sum of their worths. Every reader calls this one:
/// an own unit, a camp, an enemy's low and high.
pub fn strength(
    soldiers: u32,
    weapons: &[Weapon],
    wielder: Wielder,
    person: &CombatStats,
    tuning: &CombatTuning,
) -> f32 {
    let mut stocks = stocks(weapons, wielder, person, tuning);
    arm(soldiers, &mut stocks)
}

/// **A camp's Strength**: the warriors arm first from the shelf at their profiles, then the militia
/// takes what is left at the militia's.
pub fn camp_strength(
    warriors: u32,
    militia: u32,
    weapons: &[Weapon],
    person: &CombatStats,
    tuning: &CombatTuning,
) -> f32 {
    let mut army = stocks(weapons, Wielder::Warrior, person, tuning);
    let army_total = arm(warriors, &mut army);
    // What the warriors left on the shelf, by position in `weapons`.
    let mut remaining: Vec<Weapon> = weapons.to_vec();
    for stock in &army {
        if let Some(slot) = remaining
            .iter_mut()
            .find(|w| w.item == stock.weapon.item && w.tier == stock.weapon.tier)
        {
            slot.count = stock.left as f32;
        }
    }
    army_total + strength(militia, &remaining, Wielder::Militia, person, tuning)
}

/// **Readiness**: the fit soldiers' Strength over the whole roll's, times the fatigue multiplier of
/// the force's mean tiredness. A force with no Strength is fully ready.
pub fn readiness(
    roll_strength: f32,
    fit_strength: f32,
    tiredness: f32,
    tiredness_floor: f32,
) -> f32 {
    if roll_strength <= 0.0 {
        return FULL_READINESS;
    }
    ((fit_strength / roll_strength) * fatigue_multiplier(tiredness, tiredness_floor))
        .clamp(0.0, FULL_READINESS)
}

/// **A roster's reading**: its Strength and its Readiness.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Reading {
    pub strength: f32,
    pub readiness: f32,
}

/// **The own-unit reading of a roster**: `roll` soldiers on the roll (the wounded included), of whom
/// `wounded` are out of the fight, armed best-first from `weapons` as warriors. Readiness is the fit
/// soldiers' Strength over the roll's, times the fatigue multiplier of `tiredness`. The one function
/// an own unit and a sighted enemy's true roster are both read through.
pub fn roster_reading(
    roll: u32,
    wounded: u32,
    weapons: &[Weapon],
    person: &CombatStats,
    tuning: &CombatTuning,
    tiredness: f32,
    tiredness_floor: f32,
) -> Reading {
    let on_roll = strength(roll, weapons, Wielder::Warrior, person, tuning);
    let fit = strength(
        roll.saturating_sub(wounded),
        weapons,
        Wielder::Warrior,
        person,
        tuning,
    );
    Reading {
        strength: on_roll,
        readiness: readiness(on_roll, fit, tiredness, tiredness_floor),
    }
}

/// **A container's reading**: Strengths sum, Readiness is the strength-weighted mean of its parts
/// (fully ready with no Strength).
pub fn merge_readings(parts: &[Reading]) -> Reading {
    let total: f32 = parts.iter().map(|part| part.strength).sum();
    if total <= 0.0 {
        return Reading {
            strength: 0.0,
            readiness: FULL_READINESS,
        };
    }
    Reading {
        strength: total,
        readiness: parts
            .iter()
            .map(|part| part.strength * part.readiness)
            .sum::<f32>()
            / total,
    }
}

/// What a weapon is worth in a warrior's hand (`None` when warriors may not wield it).
pub fn weapon_worth(weapon: &Weapon, person: &CombatStats, tuning: &CombatTuning) -> Option<f32> {
    let profile = Wielder::Warrior.profile(weapon)?;
    Some(soldier_worth(
        &armed_stats(&profile, person),
        person,
        tuning,
    ))
}

/// The word a Readiness reads as: `fresh` at `war.readiness_fresh_at`, `worn` at
/// `war.readiness_worn_at`, else `battered`. The one function every reader calls.
pub fn readiness_word(value: f32, war: &WarConfig) -> &'static str {
    if value >= war.readiness_fresh_at {
        READINESS_FRESH
    } else if value >= war.readiness_worn_at {
        READINESS_WORN
    } else {
        READINESS_BATTERED
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn person() -> CombatStats {
        crate::creatures_config::CreaturesConfig::builtin().person()
    }

    fn tuning() -> CombatTuning {
        crate::combat_config::CombatConfig::builtin().tuning()
    }

    fn weapon(item: &str, attack: f32, count: f32) -> Weapon {
        let profile = WieldProfile {
            attack,
            defense: person().defense,
            full_strength: 2.0,
            crowd_falloff: 0.3,
        };
        Weapon {
            item: item.to_string(),
            tier: "t".to_string(),
            count,
            warrior: Some(profile),
            militia: Some(profile),
        }
    }

    #[test]
    fn a_bare_person_is_worth_exactly_one() {
        assert_eq!(soldier_worth(&person(), &person(), &tuning()), BARE_WORTH);
    }

    #[test]
    fn a_better_weapon_is_worth_more() {
        let (p, t) = (person(), tuning());
        let small = weapon("a", p.attack * 2.0, 1.0);
        let big = weapon("b", p.attack * 6.0, 1.0);
        let s = strength(1, &[small], Wielder::Warrior, &p, &t);
        let b = strength(1, &[big], Wielder::Warrior, &p, &t);
        assert!(s > BARE_WORTH && b > s, "{s} {b}");
    }

    #[test]
    fn the_best_weapons_arm_first_and_the_rest_go_bare() {
        let (p, t) = (person(), tuning());
        let weapons = [
            weapon("a", p.attack * 2.0, 1.0),
            weapon("b", p.attack * 6.0, 1.0),
        ];
        let best = strength(1, &weapons[1..], Wielder::Warrior, &p, &t);
        let one = strength(1, &weapons, Wielder::Warrior, &p, &t);
        assert_eq!(one, best);
        let three = strength(3, &weapons, Wielder::Warrior, &p, &t);
        let both = strength(2, &weapons, Wielder::Warrior, &p, &t);
        assert_eq!(three, both + BARE_WORTH);
    }

    #[test]
    fn list_order_never_changes_the_answer() {
        let (p, t) = (person(), tuning());
        let a = weapon("a", p.attack * 3.0, 2.0);
        let b = weapon("b", p.attack * 3.0, 2.0);
        let forward = strength(3, &[a.clone(), b.clone()], Wielder::Warrior, &p, &t);
        let backward = strength(3, &[b, a], Wielder::Warrior, &p, &t);
        assert_eq!(forward, backward);
    }

    #[test]
    fn the_camp_arms_its_warriors_before_its_militia() {
        let (p, t) = (person(), tuning());
        let weapons = [weapon("a", p.attack * 4.0, 1.0)];
        let one_each = camp_strength(1, 1, &weapons, &p, &t);
        let armed = strength(1, &weapons, Wielder::Warrior, &p, &t);
        assert_eq!(one_each, armed + BARE_WORTH);
    }

    #[test]
    fn readiness_falls_with_the_wounded_and_with_tiredness() {
        assert_eq!(readiness(10.0, 10.0, 0.0, 0.4), 1.0);
        assert!(readiness(10.0, 5.0, 0.0, 0.4) < 1.0);
        assert!(readiness(10.0, 10.0, 0.5, 0.4) < 1.0);
        assert_eq!(readiness(0.0, 0.0, 0.9, 0.4), FULL_READINESS);
    }
}
