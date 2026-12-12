//! **A unit's Equipment tab**: what it asks for (`requested`), whether each figure is the default,
//! and what it holds (`has`).
//!
//! **Requested is a need, not stock.** The default is one weapon per fighter, the best weapon for
//! each fighter's stance: `round(warriors x defence_share)` fighters on defence take the item with
//! the highest `defense` a warrior may wield, the rest the item with the highest `attack` - picked
//! over the whole equipment roster, whatever the band holds. The player's overrides are the only
//! thing stored.
//!
//! **Has is interim** until the logistics network (#955): the units at a camp share the camp's
//! weapons in unit-id order, Drafted before Home, each taking `min(requested, what is left)` of an
//! item. A larger unit shows the totals of the units below it.

use std::collections::BTreeMap;

use super::{OrderOfBattle, UnitId, UnitKind};
use crate::battle::muster::Weapon;
use crate::battle::Stance;
use crate::combat_config::BattleConfig;
use crate::components::BandId;
use crate::equipment_config::{EquipmentConfig, KitJob};

/// One item row of a unit's Equipment tab.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RequestedRow {
    pub item: String,
    pub requested: u32,
    /// The figure is the stance default, not a player override.
    pub is_default: bool,
    pub has: u32,
}

/// The weapon a warrior fighting in `stance` should carry: the item with the highest declared value
/// for that stance among every item warriors may wield. Ties go to the first item id.
pub fn best_weapon(equipment: &EquipmentConfig, stance: Stance) -> Option<String> {
    let mut items = equipment.weapons_for(KitJob::Warrior);
    items.sort_unstable();
    let mut best: Option<(&str, f32)> = None;
    for item in items {
        let Some(definition) = equipment.item(item) else {
            continue;
        };
        let Some(profile) =
            equipment.wield_profile(item, &definition.default_tier().id, KitJob::Warrior)
        else {
            continue;
        };
        let value = match stance {
            Stance::Defence => profile.defense,
            Stance::Attack => profile.attack,
        };
        if best.is_none_or(|(_, held)| value > held) {
            best = Some((item, value));
        }
    }
    best.map(|(item, _)| item.to_string())
}

/// **The default request**: one best weapon per fighter by stance.
pub fn default_requested(
    equipment: &EquipmentConfig,
    warriors: u32,
    defence_share: f32,
) -> BTreeMap<String, u32> {
    let defenders = ((warriors as f32) * defence_share.clamp(0.0, 1.0)).round() as u32;
    let defenders = defenders.min(warriors);
    let attackers = warriors - defenders;
    let mut wanted = BTreeMap::new();
    for (stance, count) in [(Stance::Defence, defenders), (Stance::Attack, attackers)] {
        if count == 0 {
            continue;
        }
        if let Some(item) = best_weapon(equipment, stance) {
            *wanted.entry(item).or_default() += count;
        }
    }
    wanted
}

/// **The camp's weapons as units per item**, summed over tiers - the stock a band's units share.
pub fn stock_by_item(weapons: &[Weapon]) -> BTreeMap<String, u32> {
    let mut stock: BTreeMap<String, u32> = BTreeMap::new();
    for weapon in weapons {
        *stock.entry(weapon.item.clone()).or_default() += weapon.count.max(0.0) as u32;
    }
    stock
}

type Totals = BTreeMap<String, (u32, bool, u32)>;

/// **Every unit's Equipment rows.** `stock` is each band's camp weapons; `band_warriors` the Warrior
/// rows' counts. Rows are listed for every item with a request or a holding above zero.
pub fn requested_rows(
    oob: &OrderOfBattle,
    band_warriors: &BTreeMap<BandId, u32>,
    stock: &BTreeMap<BandId, BTreeMap<String, u32>>,
    battle: &BattleConfig,
    equipment: &EquipmentConfig,
) -> BTreeMap<UnitId, Vec<RequestedRow>> {
    // The leaf-kinds' own figures, band by band.
    let mut own: BTreeMap<UnitId, Totals> = BTreeMap::new();
    let bands: std::collections::BTreeSet<BandId> =
        oob.units.values().filter_map(|unit| unit.band).collect();
    for band in bands {
        let mut left = stock.get(&band).cloned().unwrap_or_default();
        let mut order = oob.drafted_home_of(band);
        order.extend(oob.band_unit(band, UnitKind::Home));
        for id in order {
            let Some(unit) = oob.get(id) else { continue };
            let held = match unit.kind {
                UnitKind::Home => oob.home_warriors(band, band_warriors),
                _ => unit.warriors,
            };
            let share = oob.effective_orders(id, battle).0.defence_share;
            let mut figures: BTreeMap<String, (u32, bool)> =
                default_requested(equipment, held, share)
                    .into_iter()
                    .map(|(item, count)| (item, (count, true)))
                    .collect();
            for (item, count) in &unit.requested {
                figures.insert(item.clone(), (*count, false));
            }
            let mut totals = Totals::new();
            for (item, (requested, is_default)) in figures {
                let available = left.entry(item.clone()).or_default();
                let has = requested.min(*available);
                *available -= has;
                totals.insert(item, (requested, is_default, has));
            }
            own.insert(id, totals);
        }
    }
    let mut rows = BTreeMap::new();
    for id in oob.units.keys() {
        let totals = total_of(oob, *id, &own);
        let list = totals
            .into_iter()
            .filter(|(_, (requested, _, has))| *requested > 0 || *has > 0)
            .map(|(item, (requested, is_default, has))| RequestedRow {
                item,
                requested,
                is_default,
                has,
            })
            .collect();
        rows.insert(*id, list);
    }
    rows
}

/// A unit's own figures plus every unit below it.
fn total_of(oob: &OrderOfBattle, id: UnitId, own: &BTreeMap<UnitId, Totals>) -> Totals {
    let mut totals = own.get(&id).cloned().unwrap_or_default();
    for child in oob.children(id) {
        for (item, (requested, is_default, has)) in total_of(oob, child, own) {
            let entry = totals.entry(item).or_insert((0, true, 0));
            entry.0 += requested;
            entry.1 &= is_default;
            entry.2 += has;
        }
    }
    totals
}
