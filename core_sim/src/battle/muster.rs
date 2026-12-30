//! **The muster** — who stands in a camp's defence, with which weapon. Pure: weapons and headcounts
//! in, two [`BattleGroup`]s out, nothing read from the world.
//!
//! The rules (`docs/plan_battles.md` → "The militia musters only with a weapon it can wield", "Each
//! fighter takes a stance"):
//!
//! - **The army arms before the militia.** Within the army the two stances draw in the slider's
//!   ratio, so neither takes every scarce weapon.
//! - **Each fighter takes the best weapon on hand for its stance** among the weapons its wielder may
//!   use: the highest declared `defense` for a defender, the highest `attack` for an attacker.
//!   "Best" reads the weapons' declared values ([`Weapon`]), never a name.
//! - **A warrior with no weapon fights bare-handed; a worker with none does not muster.**
//! - **The militia is always on defence**, and is capped by the spare weapons it can wield.

use crate::battle::{BattleGroup, Contingent, FrontOrder, GroupKind, GroupOrder, Pursuit, Stance};
use crate::combat::{CombatStats, DamageLedger};
use crate::combat_config::BattleConfig;
use crate::equipment_config::{EquipmentConfig, KitJob, WieldProfile};

/// **One stock of a weapon in camp** — `count` units of `item` at `tier`, priced for each wielder
/// that may hold it. A wielder absent from the pair cannot use it. Weapons held by a posted party
/// are not in this list: the caller leaves them out.
#[derive(Debug, Clone, PartialEq)]
pub struct Weapon {
    pub item: String,
    pub tier: String,
    pub count: f32,
    pub warrior: Option<WieldProfile>,
    pub militia: Option<WieldProfile>,
}

impl Weapon {
    /// A stock priced from the equipment config — the one place a weapon's battle values are read
    /// ([`EquipmentConfig::wield_profile`], which resolves per-tier before per-item).
    pub fn from_config(config: &EquipmentConfig, item: &str, tier: &str, count: f32) -> Self {
        Self {
            item: item.to_string(),
            tier: tier.to_string(),
            count,
            warrior: config.wield_profile(item, tier, KitJob::Warrior),
            militia: config.wield_profile(item, tier, KitJob::Militia),
        }
    }

    /// What this weapon is worth in `kind`'s hands, if `kind` may hold it.
    fn profile_for(&self, kind: GroupKind) -> Option<WieldProfile> {
        match kind {
            GroupKind::Army => self.warrior,
            GroupKind::Militia => self.militia,
            GroupKind::Pack => None,
            // A marching unit wields what an army's warriors do.
            GroupKind::Unit => self.warrior,
        }
    }
}

/// A fighter's stats with no weapon in hand — the `person` creature row's `attack` and `defense`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Bare {
    pub attack: f32,
    pub defense: f32,
}

/// Everything the muster reads.
#[derive(Debug, Clone)]
pub struct MusterInput<'a> {
    /// The band's Warrior count — a standing force, never put to work.
    pub warriors: f32,
    /// Share of the army on defence (the Warrior card's slider), in `[0, 1]`.
    pub defence_share: f32,
    /// Workers in camp — those not in a posted party.
    pub workers_in_camp: f32,
    /// How many of the camp's workers answer the call (the band's militia count); clamped to
    /// the workers in camp.
    pub militia: f32,
    /// Weapons in camp, excluding what posted parties hold.
    pub weapons: &'a [Weapon],
    pub bare: Bare,
    /// Standing answers the Warrior card carries for the battle's first round.
    pub army_order: GroupOrder,
    pub pursuit: Pursuit,
    /// The Warrior card's front order, carried by both groups the muster raises.
    pub front: FrontOrder,
    pub battle: &'a BattleConfig,
}

/// What the muster produced.
#[derive(Debug, Clone, PartialEq)]
pub struct Muster {
    pub army: BattleGroup,
    pub militia: BattleGroup,
    /// Workers the call asked for.
    pub militia_called: f32,
    /// Workers called who had no weapon to take, so stayed out.
    pub militia_short: f32,
}

impl Muster {
    /// The groups, army first — the order a battle's groups are kept in.
    pub fn into_groups(self) -> Vec<BattleGroup> {
        vec![self.army, self.militia]
    }
}

/// **THE ITEMS A MILITIAMAN MAY HOLD, best first**: the order [`arm`] picks the militia's weapon in
/// (highest defence worth of the item's default tier, ties by item id), never a second ranking. An
/// item no militiaman may hold is left out.
pub fn militia_weapon_order<'a>(
    config: &EquipmentConfig,
    items: impl IntoIterator<Item = &'a str>,
) -> Vec<String> {
    let mut ranked: Vec<(String, f32)> = items
        .into_iter()
        .filter_map(|item| {
            let tier = config.item(item)?.default_tier().id.clone();
            let weapon = Weapon::from_config(config, item, &tier, 1.0);
            let profile = weapon.profile_for(GroupKind::Militia)?;
            Some((item.to_string(), worth(profile, Stance::Defence)))
        })
        .collect();
    ranked.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    ranked.into_iter().map(|(item, _)| item).collect()
}

/// Muster the camp's two groups.
pub fn muster(input: &MusterInput) -> Muster {
    // A stable order makes "the best weapon" a pure function of the declared values: ties break by
    // item then tier, never by the order the caller happened to list them.
    let mut order: Vec<usize> = (0..input.weapons.len()).collect();
    order.sort_by(|&a, &b| {
        (&input.weapons[a].item, &input.weapons[a].tier)
            .cmp(&(&input.weapons[b].item, &input.weapons[b].tier))
    });
    let mut left: Vec<f32> = input
        .weapons
        .iter()
        .map(|w| w.count.max(0.0).floor())
        .collect();

    // **Whole soldiers only**: a head count that is not whole is floored here, where the group is
    // built, and the defence share splits it into two whole stances.
    let warriors = input.warriors.max(0.0).floor();
    let defence_share = input.defence_share.clamp(0.0, 1.0);
    let defending = (warriors * defence_share).round();
    let mut army_demand = [
        (Stance::Defence, defending),
        (Stance::Attack, warriors - defending),
    ];
    let mut army_contingents = arm(
        input.weapons,
        &order,
        &mut left,
        GroupKind::Army,
        &mut army_demand,
    );
    for (stance, unarmed) in army_demand {
        if unarmed > 0.0 {
            army_contingents.push(Contingent::fresh(
                None,
                None,
                stance,
                unarmed,
                input.bare.attack,
                input.bare.defense,
            ));
        }
    }

    let called = input
        .militia
        .max(0.0)
        .min(input.workers_in_camp.max(0.0))
        .floor();
    let mut militia_demand = [(Stance::Defence, called)];
    let militia_contingents = arm(
        input.weapons,
        &order,
        &mut left,
        GroupKind::Militia,
        &mut militia_demand,
    );
    // Whatever demand is left found no weapon it could wield: no weapon, no muster.
    let short = militia_demand[0].1;

    Muster {
        army: group(
            GroupKind::Army,
            warriors,
            army_contingents,
            input.army_order,
            input.pursuit,
            input.front,
        ),
        militia: group(
            GroupKind::Militia,
            called - short,
            militia_contingents,
            GroupOrder::Hold,
            input.pursuit,
            input.front,
        ),
        militia_called: called,
        militia_short: short,
    }
}

fn group(
    kind: GroupKind,
    start_count: f32,
    contingents: Vec<Contingent>,
    order: GroupOrder,
    pursuit: Pursuit,
    front: FrontOrder,
) -> BattleGroup {
    BattleGroup {
        kind,
        start_count,
        contingents,
        killed: 0.0,
        wounded: 0.0,
        killed_carry: 0.0,
        order,
        pursuit,
        broken: false,
        ledger: DamageLedger::default(),
        break_point: None,
        front,
        skill: 0.0,
        lead: Default::default(),
        unit: None,
        holds_side: false,
    }
}

/// **The attacking pack as a group** — `count` bodies at their species' full `combat` profile, on
/// the attack, never armed from the camp's weapons.
pub fn pack_group(count: f32, body: CombatStats) -> BattleGroup {
    // A pack is whole animals: a fractional body count is floored where the group is built.
    let count = count.floor();
    group(
        GroupKind::Pack,
        count,
        vec![Contingent::fresh(
            None,
            None,
            Stance::Attack,
            count,
            body.attack,
            body.defense,
        )],
        GroupOrder::Hold,
        Pursuit::default(),
        FrontOrder::default(),
    )
}

/// How well a weapon serves `stance` for `kind`: the declared value that stance reads.
fn worth(profile: WieldProfile, stance: Stance) -> f32 {
    match stance {
        Stance::Defence => profile.defense,
        Stance::Attack => profile.attack,
    }
}

/// **Share a whole `stock` over whole `demands` in their ratio** (largest remainder): every share is
/// whole, no share exceeds its demand, and the shares add up to `stock` (the stock being less than
/// the demands' sum).
fn share_whole(stock: f32, demands: &[f32]) -> Vec<f32> {
    let total: f32 = demands.iter().sum();
    let quotas: Vec<f32> = demands.iter().map(|d| stock * d / total).collect();
    let mut shares: Vec<f32> = quotas.iter().map(|q| q.floor()).collect();
    let mut order: Vec<usize> = (0..demands.len()).collect();
    order.sort_by(|&a, &b| (quotas[b] - shares[b]).total_cmp(&(quotas[a] - shares[a])));
    let mut left = stock - shares.iter().sum::<f32>();
    for i in order {
        if left < 1.0 {
            break;
        }
        if shares[i] < demands[i] {
            shares[i] += 1.0;
            left -= 1.0;
        }
    }
    shares
}

/// **Draw weapons for `demand`** (one entry per stance, headcounts still unarmed) from `left`,
/// returning one contingent per `(weapon, stance)` actually armed and leaving each demand at what
/// found no weapon.
///
/// Each pass every stance with demand points at its best weapon that still has units; stances
/// pointing at the same weapon split it **in the ratio of their demands**, which is what keeps one
/// stance from taking every scarce weapon. A pass either exhausts a weapon or satisfies every stance
/// pointing at it, so the loop ends.
fn arm(
    weapons: &[Weapon],
    order: &[usize],
    left: &mut [f32],
    kind: GroupKind,
    demand: &mut [(Stance, f32)],
) -> Vec<Contingent> {
    let mut armed: Vec<(usize, Stance, f32)> = Vec::new();
    loop {
        // Each stance's pick this pass: the first weapon in stable order with the highest worth.
        let picks: Vec<Option<usize>> = demand
            .iter()
            .map(|&(stance, wanted)| {
                if wanted <= 0.0 {
                    return None;
                }
                let mut best: Option<(usize, f32)> = None;
                for &i in order {
                    if left[i] <= 0.0 {
                        continue;
                    }
                    let Some(profile) = weapons[i].profile_for(kind) else {
                        continue;
                    };
                    let value = worth(profile, stance);
                    if best.is_none_or(|(_, held)| value > held) {
                        best = Some((i, value));
                    }
                }
                best.map(|(i, _)| i)
            })
            .collect();
        if picks.iter().all(Option::is_none) {
            break;
        }
        for (weapon, stock) in left.iter_mut().enumerate() {
            let wanting: f32 = picks
                .iter()
                .zip(demand.iter())
                .filter(|(pick, _)| **pick == Some(weapon))
                .map(|(_, &(_, wanted))| wanted)
                .sum();
            if wanting <= 0.0 {
                continue;
            }
            let slots: Vec<usize> = picks
                .iter()
                .enumerate()
                .filter(|(_, pick)| **pick == Some(weapon))
                .map(|(slot, _)| slot)
                .collect();
            let enough = *stock >= wanting;
            let takes: Vec<f32> = if enough {
                slots.iter().map(|&slot| demand[slot].1).collect()
            } else {
                // A scarce weapon is shared by largest remainder, so the whole takes add up to the
                // stock exactly: no weapon is lost to a floor.
                let demands: Vec<f32> = slots.iter().map(|&slot| demand[slot].1).collect();
                share_whole(*stock, &demands)
            };
            for (&slot, &take) in slots.iter().zip(&takes) {
                if take > 0.0 {
                    armed.push((weapon, demand[slot].0, take));
                }
                demand[slot].1 -= take;
            }
            *stock = if enough { *stock - wanting } else { 0.0 };
        }
    }
    // One contingent per (weapon, stance), however many passes fed it.
    let mut out: Vec<Contingent> = Vec::new();
    for (weapon, stance, count) in armed {
        if let Some(existing) = out.iter_mut().find(|c| {
            c.stance == stance
                && c.weapon.as_deref() == Some(weapons[weapon].item.as_str())
                && c.tier.as_deref() == Some(weapons[weapon].tier.as_str())
        }) {
            existing.cohorts[0].standing += count;
            continue;
        }
        let Some(profile) = weapons[weapon].profile_for(kind) else {
            continue;
        };
        out.push(Contingent::fresh(
            Some(weapons[weapon].item.clone()),
            Some(weapons[weapon].tier.clone()),
            stance,
            count,
            profile.attack,
            profile.defense,
        ));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::combat_config::CombatConfig;

    /// How far a split headcount may sit from the exact ratio (`f32` division, not a tuning).
    const SHARE_TOLERANCE: f32 = 1e-4;

    fn weapon(
        item: &str,
        count: f32,
        warrior: Option<(f32, f32)>,
        militia: Option<(f32, f32)>,
    ) -> Weapon {
        let profile = |(attack, defense)| WieldProfile {
            attack,
            defense,
            full_strength: 2.0,
            crowd_falloff: 0.3,
        };
        Weapon {
            item: item.to_string(),
            tier: "plain".to_string(),
            count,
            warrior: warrior.map(profile),
            militia: militia.map(profile),
        }
    }

    fn club(count: f32) -> Weapon {
        weapon("club", count, Some((6.0, 2.0)), Some((3.0, 1.5)))
    }

    fn spear(count: f32) -> Weapon {
        weapon("spear", count, Some((20.0, 2.8)), Some((12.0, 2.8)))
    }

    fn input<'a>(weapons: &'a [Weapon], battle: &'a BattleConfig) -> MusterInput<'a> {
        MusterInput {
            warriors: 0.0,
            defence_share: 1.0,
            workers_in_camp: 0.0,
            militia: 0.0,
            weapons,
            bare: Bare {
                attack: 1.0,
                defense: 1.0,
            },
            army_order: GroupOrder::Hold,
            front: FrontOrder::default(),
            pursuit: Pursuit::Pursue,
            battle,
        }
    }

    fn battle_config() -> BattleConfig {
        CombatConfig::builtin().battle.clone()
    }

    fn standing_with(group: &BattleGroup, item: &str, stance: Stance) -> f32 {
        group
            .contingents
            .iter()
            .filter(|c| c.weapon.as_deref() == Some(item) && c.stance == stance)
            .map(Contingent::standing)
            .sum()
    }

    fn bare_standing(group: &BattleGroup) -> f32 {
        group
            .contingents
            .iter()
            .filter(|c| c.weapon.is_none())
            .map(Contingent::standing)
            .sum()
    }

    /// Warriors, split evenly over defence and attack, against a scarce stock of one weapon: every
    /// spear is carried (none is lost to a floor), nobody is counted twice, and no contingent is
    /// empty.
    fn scarce_split(spears: f32, warriors: f32) -> Muster {
        let battle = battle_config();
        let weapons = [spear(spears)];
        let mut i = input(&weapons, &battle);
        i.warriors = warriors;
        i.defence_share = 0.5;
        muster(&i)
    }

    #[test]
    fn one_spear_shared_by_two_stances_is_carried_not_lost() {
        let m = scarce_split(1.0, 6.0);
        let armed: f32 = [Stance::Defence, Stance::Attack]
            .iter()
            .map(|&s| standing_with(&m.army, "spear", s))
            .sum();
        assert_eq!(armed, 1.0, "the one spear is carried");
        assert_eq!(bare_standing(&m.army), 5.0, "the rest fight bare-handed");
        assert!(
            m.army.contingents.iter().all(|c| c.standing() > 0.0),
            "no empty contingent"
        );
    }

    #[test]
    fn three_spears_over_demands_of_five_and_five_are_all_carried() {
        let m = scarce_split(3.0, 10.0);
        let armed: f32 = [Stance::Defence, Stance::Attack]
            .iter()
            .map(|&s| standing_with(&m.army, "spear", s))
            .sum();
        assert_eq!(armed, 3.0, "all three spears are carried");
        assert_eq!(bare_standing(&m.army), 7.0);
        assert!(m.army.contingents.iter().all(|c| c.standing() > 0.0));
    }

    #[test]
    fn the_army_arms_before_the_militia() {
        let battle = battle_config();
        let weapons = [club(5.0)];
        let mut i = input(&weapons, &battle);
        i.warriors = 5.0;
        i.workers_in_camp = 10.0;
        i.militia = i.workers_in_camp;
        let m = muster(&i);
        assert_eq!(m.army.standing(), 5.0);
        assert_eq!(bare_standing(&m.army), 0.0, "every warrior took a club");
        assert_eq!(m.militia.standing(), 0.0, "no spare club is left");
        assert_eq!(m.militia_short, 10.0);
    }

    #[test]
    fn no_weapon_no_muster_but_a_warrior_still_fights_bare_handed() {
        let battle = battle_config();
        let mut i = input(&[], &battle);
        i.warriors = 4.0;
        i.workers_in_camp = 6.0;
        i.militia = i.workers_in_camp;
        let m = muster(&i);
        assert_eq!(m.militia.standing(), 0.0);
        assert_eq!(m.militia_short, 6.0);
        assert_eq!(bare_standing(&m.army), 4.0);
        assert_eq!(m.army.contingents[0].attack, 1.0);
    }

    #[test]
    fn a_weapon_only_warriors_may_wield_never_arms_the_militia() {
        let battle = battle_config();
        let weapons = [weapon("halberd", 10.0, Some((30.0, 3.0)), None)];
        let mut i = input(&weapons, &battle);
        i.workers_in_camp = 10.0;
        i.militia = i.workers_in_camp;
        let m = muster(&i);
        assert_eq!(m.militia.standing(), 0.0);
        assert_eq!(m.militia_short, 10.0);
    }

    #[test]
    fn the_militia_is_the_count_clamped_to_the_workers_in_camp_and_then_to_the_weapons() {
        let battle = battle_config();
        let weapons = [club(3.0)];
        let mut i = input(&weapons, &battle);
        i.workers_in_camp = 10.0;
        i.militia = 6.0;
        let called = muster(&i);
        assert_eq!(called.militia_called, 6.0);
        assert_eq!(
            called.militia.standing(),
            3.0,
            "six answer the call, the clubs arm three"
        );
        assert_eq!(called.militia_short, 3.0);
        i.militia = 40.0;
        assert_eq!(
            muster(&i).militia_called,
            10.0,
            "a count past the workers in camp is clamped"
        );
        i.militia = 0.0;
        assert_eq!(muster(&i).militia.standing(), 0.0);
    }

    #[test]
    fn a_militiaman_holds_the_weapon_at_its_militia_value() {
        let battle = battle_config();
        let weapons = [spear(2.0)];
        let mut i = input(&weapons, &battle);
        i.workers_in_camp = 2.0;
        i.militia = i.workers_in_camp;
        let m = muster(&i);
        let c = &m.militia.contingents[0];
        assert_eq!((c.attack, c.defense), (12.0, 2.8));
        assert_eq!(
            c.stance,
            Stance::Defence,
            "the militia is always on defence"
        );
    }

    #[test]
    fn the_stance_picks_the_weapon_by_its_declared_values() {
        let battle = battle_config();
        // A shield guards best, a spear strikes best, and nothing here is named by the muster.
        let weapons = [weapon("shield", 10.0, Some((1.0, 5.0)), None), spear(10.0)];
        let mut i = input(&weapons, &battle);
        i.warriors = 10.0;
        i.defence_share = 0.5;
        let m = muster(&i);
        assert_eq!(standing_with(&m.army, "shield", Stance::Defence), 5.0);
        assert_eq!(standing_with(&m.army, "spear", Stance::Attack), 5.0);
        assert_eq!(standing_with(&m.army, "spear", Stance::Defence), 0.0);
        assert_eq!(standing_with(&m.army, "shield", Stance::Attack), 0.0);
    }

    #[test]
    fn a_scarce_weapon_is_shared_between_stances_in_the_sliders_ratio() {
        let battle = battle_config();
        let weapons = [spear(5.0)];
        let mut i = input(&weapons, &battle);
        i.warriors = 10.0;
        i.defence_share = 0.8;
        let m = muster(&i);
        let near = |a: f32, b: f32| (a - b).abs() < SHARE_TOLERANCE;
        assert!(near(standing_with(&m.army, "spear", Stance::Defence), 4.0));
        assert!(near(standing_with(&m.army, "spear", Stance::Attack), 1.0));
        assert!(near(bare_standing(&m.army), 5.0));
        assert_eq!(m.army.standing(), 10.0);
    }

    #[test]
    fn a_stance_falls_back_to_whatever_else_is_on_hand() {
        let battle = battle_config();
        let weapons = [spear(2.0), club(10.0)];
        let mut i = input(&weapons, &battle);
        i.warriors = 6.0;
        i.defence_share = 1.0;
        let m = muster(&i);
        assert_eq!(standing_with(&m.army, "spear", Stance::Defence), 2.0);
        assert_eq!(standing_with(&m.army, "club", Stance::Defence), 4.0);
        assert_eq!(bare_standing(&m.army), 0.0);
    }

    #[test]
    fn the_muster_does_not_depend_on_the_order_weapons_are_listed() {
        let battle = battle_config();
        let forward = [club(3.0), spear(3.0)];
        let backward = [spear(3.0), club(3.0)];
        let mut a = input(&forward, &battle);
        a.warriors = 4.0;
        a.defence_share = 0.5;
        let mut b = input(&backward, &battle);
        b.warriors = 4.0;
        b.defence_share = 0.5;
        let (ma, mb) = (muster(&a), muster(&b));
        for item in ["club", "spear"] {
            for stance in [Stance::Defence, Stance::Attack] {
                assert_eq!(
                    standing_with(&ma.army, item, stance),
                    standing_with(&mb.army, item, stance)
                );
            }
        }
    }
}
