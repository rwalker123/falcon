//! **A camp's garrison** — who a camp fields when soldiers can be stationed away from the band that
//! pays for them (`.claude/rules/core_sim/battles.md` -> "The order of battle").
//!
//! A Squad's soldiers are dealt from its HOME band's Warrior row, but they STAND at the Squad's
//! station. A camp therefore fields the fighting soldiers of every unit standing there, wherever
//! their home is, armed from their home shelves, and their dead and wounded come off their home
//! cohorts as whole people. The battle muster, the opening of a marching attack, the carried
//! rounds and the Warrior card's preview all ask this one module, so they cannot disagree.

use std::collections::BTreeMap;

use super::muster::Weapon;
use super::GroupKind;
use crate::army::{OrderOfBattle, UnitId};
use crate::components::BandId;

/// Every band's Warrior row and the part of it able to fight (wounded warriors are out).
#[derive(Debug, Default, Clone)]
pub struct Homes {
    /// The whole staffed Warrior row per band, its headquarters people included.
    pub row: BTreeMap<BandId, u32>,
    /// The whole fighting soldiers of that row, headquarters people left out.
    pub fighting: BTreeMap<BandId, u32>,
}

impl Homes {
    /// Record one band: its Warrior row and its fighting warriors.
    pub fn push(&mut self, band: BandId, row: u32, fighting: f32) {
        self.row.insert(band, row);
        self.fighting.insert(band, fighting.max(0.0).floor() as u32);
    }
}

/// `camp -> [(home band, heads standing there)]`, homes in band order. A walking unit stands in no
/// camp, so its heads are in no list.
pub type Deployment = BTreeMap<BandId, Vec<(BandId, u32)>>;

/// **Where every band's fighting soldiers stand.** With no order of battle (or a band with no home
/// Squad) a band's soldiers stand in its own camp. Otherwise its fighting heads are dealt to its
/// home Squads in unit-id order, each up to what it stands, and each Squad's share stands where the
/// Squad does.
pub fn deployment(oob: Option<&OrderOfBattle>, homes: &Homes) -> Deployment {
    let mut out: Deployment = BTreeMap::new();
    let actuals = oob.map(|tree| tree.squad_actuals(&homes.row));
    for (&home, &fighting) in &homes.fighting {
        if fighting == 0 {
            continue;
        }
        let squads = oob.map(|tree| tree.home_squads(home)).unwrap_or_default();
        let (Some(tree), Some(actuals)) = (oob, actuals.as_ref()) else {
            out.entry(home).or_default().push((home, fighting));
            continue;
        };
        if squads.is_empty() {
            out.entry(home).or_default().push((home, fighting));
            continue;
        }
        let mut at: BTreeMap<BandId, u32> = BTreeMap::new();
        for (id, dealt) in deal_fighting(&squads, actuals, fighting) {
            if let Some(station) = tree.get(id).and_then(|unit| unit.stands_at()) {
                *at.entry(station).or_default() += dealt;
            }
        }
        for (camp, heads) in at.into_iter().filter(|(_, heads)| *heads > 0) {
            out.entry(camp).or_default().push((home, heads));
        }
    }
    out
}

/// A home band's `fighting` soldiers dealt to its `squads` in order, each up to what it stands.
fn deal_fighting(
    squads: &[UnitId],
    actuals: &BTreeMap<UnitId, u32>,
    fighting: u32,
) -> Vec<(UnitId, u32)> {
    let mut left = fighting;
    squads
        .iter()
        .map(|id| {
            let dealt = actuals.get(id).copied().unwrap_or(0).min(left);
            left -= dealt;
            (*id, dealt)
        })
        .collect()
}

/// **The units standing in `camp` and the fighting heads each brings**, in unit-id order: the same
/// deal [`deployment`] sums by home. A unit with nobody fit is not listed.
pub fn units_at(camp: BandId, oob: Option<&OrderOfBattle>, homes: &Homes) -> Vec<(UnitId, u32)> {
    let Some(tree) = oob else {
        return Vec::new();
    };
    let actuals = tree.squad_actuals(&homes.row);
    let mut units: Vec<(UnitId, u32)> = homes
        .fighting
        .iter()
        .flat_map(|(home, fighting)| deal_fighting(&tree.home_squads(*home), &actuals, *fighting))
        .filter(|(id, heads)| {
            *heads > 0 && tree.get(*id).and_then(|unit| unit.stands_at()) == Some(camp)
        })
        .collect();
    units.sort_unstable();
    units
}

/// **What one camp fields**: the soldiers standing there, the weapons they carry from their home
/// shelves, and which shelf each item came off (so wear lands on the right gear).
#[derive(Debug, Default, Clone, PartialEq)]
pub struct Force {
    /// `(home band, heads)` of every contributor, homes in band order.
    pub parts: Vec<(BandId, u32)>,
    /// The fighting soldiers standing in the camp.
    pub warriors: f32,
    /// The weapons they are armed from, merged per item and tier.
    pub weapons: Vec<Weapon>,
    /// Item -> `(source band, units)` over every tier.
    pub origin: BTreeMap<String, Vec<(BandId, f32)>>,
    /// The units those soldiers belong to and the heads each brings ([`units_at`]); empty for a camp
    /// whose soldiers are in no unit.
    pub units: Vec<(UnitId, u32)>,
}

/// Take `take` whole units off `list` after skipping `skip`, in list order.
fn slice(list: &[Weapon], mut skip: u32, mut take: u32) -> Vec<Weapon> {
    let mut out = Vec::new();
    for weapon in list {
        let units = weapon.count.max(0.0).floor() as u32;
        let skipped = skip.min(units);
        skip -= skipped;
        let got = take.min(units - skipped);
        take -= got;
        if got > 0 {
            let mut piece = weapon.clone();
            piece.count = got as f32;
            out.push(piece);
        }
    }
    out
}

/// The units `list` holds, whole.
fn units_in(list: &[Weapon]) -> u32 {
    list.iter().map(|w| w.count.max(0.0).floor() as u32).sum()
}

/// **The force `camp` fields.** `weapons_of(band)` is that band's camp weapons off its own shelf.
/// Foreign destinations, in band order, take whole units off the front of a home's list for the
/// heads it sends them; the home's own camp keeps the remainder.
pub fn force_at(
    camp: BandId,
    deployment: &Deployment,
    weapons_of: &dyn Fn(BandId) -> Vec<Weapon>,
) -> Force {
    let parts = deployment.get(&camp).cloned().unwrap_or_default();
    let mut lists: Vec<(BandId, Vec<Weapon>)> = Vec::new();
    // What this camp's own shelf keeps: the home's list less what it sent to other camps.
    let sent_from = |home: BandId, before: Option<BandId>| -> u32 {
        deployment
            .iter()
            .filter(|(other, _)| **other != home && before.is_none_or(|limit| **other < limit))
            .flat_map(|(_, list)| list.iter())
            .filter(|(from, _)| *from == home)
            .map(|(_, heads)| *heads)
            .sum()
    };
    let own = weapons_of(camp);
    let sent = sent_from(camp, None);
    let kept = units_in(&own).saturating_sub(sent);
    lists.push((camp, slice(&own, sent, kept)));
    for &(home, heads) in parts.iter().filter(|(home, _)| *home != camp) {
        let list = weapons_of(home);
        lists.push((home, slice(&list, sent_from(home, Some(camp)), heads)));
    }
    let mut merged: BTreeMap<(String, String), Weapon> = BTreeMap::new();
    let mut origin: BTreeMap<String, Vec<(BandId, f32)>> = BTreeMap::new();
    for (source, list) in lists {
        for weapon in list {
            origin
                .entry(weapon.item.clone())
                .or_default()
                .push((source, weapon.count));
            merged
                .entry((weapon.item.clone(), weapon.tier.clone()))
                .and_modify(|held| held.count += weapon.count)
                .or_insert(weapon);
        }
    }
    Force {
        warriors: parts.iter().map(|(_, heads)| *heads as f32).sum(),
        parts,
        weapons: merged.into_values().collect(),
        origin,
        units: Vec::new(),
    }
}

impl Force {
    /// **Where a group's strikes wear**: the army's are split across the shelves it was armed from
    /// ([`Force::wear_shares`]); the militia took up what the camp holds, so its strikes wear the
    /// camp's own shelf only.
    pub fn strike_wear(
        &self,
        camp: BandId,
        group: GroupKind,
        item: &str,
        strikes: f32,
    ) -> Vec<(BandId, f32)> {
        if group == GroupKind::Army {
            self.wear_shares(camp, item, strikes)
        } else {
            vec![(camp, strikes)]
        }
    }

    /// **Split `strikes` of wear on `item` across the shelves it was drawn from**, by units.
    /// An item with no recorded source wears the camp's own.
    pub fn wear_shares(&self, camp: BandId, item: &str, strikes: f32) -> Vec<(BandId, f32)> {
        let Some(sources) = self.origin.get(item) else {
            return vec![(camp, strikes)];
        };
        let total: f32 = sources.iter().map(|(_, units)| *units).sum();
        if total <= 0.0 {
            return vec![(camp, strikes)];
        }
        sources
            .iter()
            .map(|(band, units)| (*band, strikes * units / total))
            .collect()
    }

    /// **Split a battle's whole losses over the homes that fielded the army**, by heads and by
    /// largest remainder, each capped at its heads. Returns the camp's own share (the rest) and
    /// each foreign home's `(home, killed, wounded)`.
    pub fn split_losses(
        &self,
        camp: BandId,
        killed: u32,
        wounded: u32,
    ) -> (u32, u32, Vec<(BandId, u32, u32)>) {
        let caps: Vec<u32> = self.parts.iter().map(|(_, heads)| *heads).collect();
        let dead = split_whole(killed, &caps);
        let hurt = split_whole(wounded, &caps);
        let mut own = (killed, wounded);
        let mut foreign = Vec::new();
        for (index, (home, _)) in self.parts.iter().enumerate() {
            if *home == camp {
                continue;
            }
            own.0 -= dead[index];
            own.1 -= hurt[index];
            if dead[index] + hurt[index] > 0 {
                foreign.push((*home, dead[index], hurt[index]));
            }
        }
        (own.0, own.1, foreign)
    }
}

/// **Share `total` whole people over `caps` by largest remainder**, each share at most its cap.
/// The shares sum to `min(total, sum of caps)`.
pub fn split_whole(total: u32, caps: &[u32]) -> Vec<u32> {
    let weight: u64 = caps.iter().map(|c| u64::from(*c)).sum();
    if weight == 0 {
        return vec![0; caps.len()];
    }
    let total = u64::from(total).min(weight);
    let mut shares: Vec<u64> = caps
        .iter()
        .map(|cap| total * u64::from(*cap) / weight)
        .collect();
    let mut order: Vec<usize> = (0..caps.len()).collect();
    order.sort_by_key(|&index| {
        let remainder = total * u64::from(caps[index]) % weight;
        (std::cmp::Reverse(remainder), index)
    });
    let mut left = total - shares.iter().sum::<u64>();
    for index in order {
        if left == 0 {
            break;
        }
        if shares[index] < u64::from(caps[index]) {
            shares[index] += 1;
            left -= 1;
        }
    }
    shares.into_iter().map(|share| share as u32).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn weapon(item: &str, count: f32) -> Weapon {
        Weapon {
            item: item.to_string(),
            tier: "basic".to_string(),
            count,
            warrior: None,
            militia: None,
        }
    }

    #[test]
    fn whole_shares_sum_and_respect_caps() {
        assert_eq!(split_whole(5, &[10, 10, 10]), vec![2, 2, 1]);
        assert_eq!(split_whole(7, &[1, 9]), vec![1, 6]);
        assert_eq!(split_whole(9, &[2, 2]), vec![2, 2]);
        assert_eq!(split_whole(3, &[0, 0]), vec![0, 0]);
    }

    #[test]
    fn a_band_with_no_tree_fields_itself() {
        let mut homes = Homes::default();
        homes.push(BandId(1), 4, 4.0);
        let deploy = deployment(None, &homes);
        assert_eq!(deploy[&BandId(1)], vec![(BandId(1), 4)]);
    }

    #[test]
    fn foreign_camps_take_off_the_front_and_the_home_keeps_the_rest() {
        let mut deploy: Deployment = BTreeMap::new();
        deploy.insert(BandId(1), vec![(BandId(1), 2)]);
        deploy.insert(BandId(2), vec![(BandId(1), 3)]);
        let shelf = |band: BandId| {
            if band == BandId(1) {
                vec![weapon("spears", 10.0)]
            } else {
                Vec::new()
            }
        };
        let home = force_at(BandId(1), &deploy, &shelf);
        assert_eq!(home.weapons[0].count, 7.0);
        let away = force_at(BandId(2), &deploy, &shelf);
        assert_eq!(away.warriors, 3.0);
        assert_eq!(away.weapons[0].count, 3.0);
        assert_eq!(away.origin["spears"], vec![(BandId(1), 3.0)]);
    }

    #[test]
    fn only_the_armys_strikes_wear_foreign_shelves() {
        let force = Force {
            parts: vec![(BandId(1), 3), (BandId(2), 3)],
            warriors: 6.0,
            origin: BTreeMap::from([(
                "spears".to_string(),
                vec![(BandId(1), 3.0), (BandId(2), 3.0)],
            )]),
            ..Force::default()
        };
        let army = force.strike_wear(BandId(2), GroupKind::Army, "spears", 4.0);
        assert_eq!(army, vec![(BandId(1), 2.0), (BandId(2), 2.0)]);
        let militia = force.strike_wear(BandId(2), GroupKind::Militia, "spears", 4.0);
        assert_eq!(
            militia,
            vec![(BandId(2), 4.0)],
            "the militia wears the camp's own"
        );
    }

    #[test]
    fn losses_come_off_the_homes_that_fielded_them_in_whole_people() {
        let force = Force {
            parts: vec![(BandId(1), 3), (BandId(2), 3)],
            warriors: 6.0,
            ..Force::default()
        };
        let (own_dead, own_hurt, foreign) = force.split_losses(BandId(2), 3, 1);
        assert_eq!(own_dead + foreign.iter().map(|f| f.1).sum::<u32>(), 3);
        assert_eq!(own_hurt + foreign.iter().map(|f| f.2).sum::<u32>(), 1);
    }
}
