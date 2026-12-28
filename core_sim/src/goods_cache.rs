//! **A LONG MOVE STORES WHAT IT CAN BEFORE IT LOSES THE REST** (#1077, `docs/plan_logistics.md` 5.2).
//!
//! A band that walks past its ferry reach sheds down to what its workers carry
//! ([`crate::carry::plan_long_move_shed`]). Before #1077 everything shed was lost. Now the shed goes
//! first into the stores the band may use in reach of the tile it LEAVES - its own nearest first
//! ([`crate::fixed_store::owned_stores_in_reach`]) - each good only where the store holds its kind:
//! food into a food store by keeping class, gear and materials into a goods store (a storehouse),
//! hay nowhere. What a store has no room for is lost, as before.
//!
//! **One pure plan, [`plan_cache`], serves the departure AND the snapshot's forecast** (the
//! `longMoveStores*` fields), so the number a player reads before sending the band is the one the
//! departure then does. [`apply_cache`] carries it out on the real larder, ledger and stores.
//!
//! Goods put away this way are the improvement's real contents (`goods_items`, `goods_materials`):
//! they keep their tier, wear and readings, and come back to the owner's stock the turn it is in
//! reach of the store again ([`return_cached_items`], [`return_cached_materials`]).

use std::collections::BTreeMap;

use bevy::math::UVec2;

use crate::carry::{material_weight, CarryConfig, LongMoveShed};
use crate::components::{BandEquipment, EquipmentBatch, FoodMix, LocalStore, MaterialDraw};
use crate::demographics_config::{StoreHolds, StoreSpec};
use crate::intensification::BranchId;
use crate::materials_config::MaterialsConfig;
use crate::scalar::{scalar_from_f32, scalar_zero, Scalar};
use crate::tile_improvement::TileImprovementRegistry;

/// One store a long move may cache into, with the room it has left.
#[derive(Debug, Clone)]
pub struct CacheRoom {
    pub tile: UVec2,
    pub branch: BranchId,
    pub spec: StoreSpec,
    /// Food units (a food store) or carry weight (a goods store) still free.
    pub room: f32,
}

/// What one store takes from the shed.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct SiteFill {
    /// Index into the rooms the plan was struck over.
    pub site: usize,
    pub food_by_class: BTreeMap<String, f32>,
    pub items: BTreeMap<String, u32>,
    pub materials: BTreeMap<String, f32>,
}

/// **WHAT A LONG MOVE PUTS AWAY**, store by store.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct CachePlan {
    pub fills: Vec<SiteFill>,
}

impl CachePlan {
    /// Food units put away, over every store.
    pub fn food(&self) -> f32 {
        self.fills
            .iter()
            .flat_map(|fill| fill.food_by_class.values())
            .sum()
    }

    /// Whole item units put away.
    pub fn item_units(&self) -> u32 {
        self.fills.iter().flat_map(|fill| fill.items.values()).sum()
    }

    /// Material units put away.
    pub fn material_units(&self) -> f32 {
        self.fills
            .iter()
            .flat_map(|fill| fill.materials.values())
            .sum()
    }

    /// The units of `item` put away.
    pub fn items_of(&self, item: &str) -> u32 {
        self.fills
            .iter()
            .map(|fill| fill.items.get(item).copied().unwrap_or(0))
            .sum()
    }

    /// The amount of `material` put away.
    pub fn material_of(&self, material: &str) -> f32 {
        self.fills
            .iter()
            .map(|fill| fill.materials.get(material).copied().unwrap_or(0.0))
            .sum()
    }
}

/// **THE PLAN**, pure: what of `shed` each of `rooms` takes, in order. Food goes by the larder's
/// class mix (`stores`), gear and materials whole-unit and by id.
pub fn plan_cache(
    shed: &LongMoveShed,
    stores: &LocalStore,
    rooms: &[CacheRoom],
    carry: &CarryConfig,
    materials: &MaterialsConfig,
    weathering: &crate::logistics_config::WeatheringConfig,
) -> CachePlan {
    let mut plan = CachePlan::default();
    let larder_total = stores.food().total().to_f32();
    let mut food_left: BTreeMap<String, f32> = if larder_total > 0.0 && shed.food > scalar_zero() {
        let share = shed.food.to_f32() / larder_total;
        stores
            .food()
            .iter()
            .map(|(class, amount)| (class.to_string(), amount.to_f32() * share))
            .collect()
    } else {
        BTreeMap::new()
    };
    let mut items_left: BTreeMap<String, u32> = shed.items.clone();
    let mut materials_left: BTreeMap<String, f32> = shed
        .materials
        .iter()
        .map(|(id, amount)| (id.clone(), amount.to_f32()))
        .collect();
    for (index, room) in rooms.iter().enumerate() {
        let mut fill = SiteFill {
            site: index,
            ..SiteFill::default()
        };
        let mut free = room.room.max(0.0);
        match room.spec.holds {
            StoreHolds::Food => {
                for (class, left) in food_left.iter_mut() {
                    if *left <= 0.0 || !room.spec.holds(class) {
                        continue;
                    }
                    let put = left.min(free);
                    if put > 0.0 {
                        fill.food_by_class.insert(class.to_string(), put);
                        *left -= put;
                        free -= put;
                    }
                }
            }
            StoreHolds::Goods => {
                // **The same order the shelter keeps** (`weathering::weather_goods`): the goods that
                // wear fastest first (shortest open life, then id), gear and materials together;
                // a good that never wears goes last, and takes room here, being real contents.
                let mut order: Vec<(f32, String, bool)> = items_left
                    .keys()
                    .map(|item| (weathering.gear_open_life_turns, item.clone(), true))
                    .chain(materials_left.keys().map(|material| {
                        (
                            weathering.material_life(material).unwrap_or(0.0),
                            material.clone(),
                            false,
                        )
                    }))
                    .collect();
                let rank = |life: f32| if life > 0.0 { life } else { f32::INFINITY };
                order.sort_by(|a, b| rank(a.0).total_cmp(&rank(b.0)).then_with(|| a.1.cmp(&b.1)));
                for (_, id, is_item) in order {
                    if is_item {
                        let weight = carry.item_carry_weight;
                        let Some(left) = items_left.get_mut(&id) else {
                            continue;
                        };
                        let fits = if weight > 0.0 {
                            (free / weight).floor() as u32
                        } else {
                            *left
                        };
                        let put = (*left).min(fits);
                        if put > 0 {
                            fill.items.insert(id.clone(), put);
                            *left -= put;
                            free -= put as f32 * weight;
                        }
                    } else {
                        let weight = material_weight(materials, &id).to_f32();
                        let Some(left) = materials_left.get_mut(&id) else {
                            continue;
                        };
                        // Whole units, as the shed's own plan keeps them.
                        let fits = if weight > 0.0 {
                            (free / weight).floor()
                        } else {
                            left.floor()
                        };
                        let put = left.floor().min(fits);
                        if put > 0.0 {
                            fill.materials.insert(id.clone(), put);
                            *left -= put;
                            free -= put * weight;
                        }
                    }
                }
            }
        }
        if !fill.food_by_class.is_empty() || !fill.items.is_empty() || !fill.materials.is_empty() {
            plan.fills.push(fill);
        }
    }
    plan
}

/// **THE ROOM EACH OF `sites` HAS LEFT**, read off the registry: a food store's capacity less the
/// food in it, a goods store's less the weight of its real contents.
pub fn rooms_of(
    sites: &[crate::fixed_store::StoreSite],
    improvements: &TileImprovementRegistry,
    carry: &CarryConfig,
    materials: &MaterialsConfig,
) -> Vec<CacheRoom> {
    sites
        .iter()
        .filter(|site| site.standing)
        .filter_map(|site| {
            let improvement = improvements.get(site.tile, site.branch)?;
            let held = match site.spec.holds {
                StoreHolds::Food => improvement.contents.total().to_f32(),
                StoreHolds::Goods => improvement.goods_weight(carry, materials).to_f32(),
            };
            Some(CacheRoom {
                tile: site.tile,
                branch: site.branch,
                spec: site.spec.clone(),
                room: (site.spec.capacity - held).max(0.0),
            })
        })
        .collect()
}

/// What the real shed took, kept whole so the part that fits can be put away.
#[derive(Debug, Default)]
pub struct Taken {
    pub food: FoodMix,
    pub items: BTreeMap<String, Vec<EquipmentBatch>>,
    pub materials: BTreeMap<String, Vec<MaterialDraw>>,
}

/// **TAKE THE SHED OFF THE BAND** ([`crate::carry::shed_for_long_move`]'s body, keeping what it took).
pub fn take_shed(
    stores: &mut LocalStore,
    equipment: Option<&mut BandEquipment>,
    shed: &LongMoveShed,
) -> Taken {
    let mut taken = Taken {
        food: stores.take_food_mix(shed.food),
        ..Taken::default()
    };
    if shed.fodder > scalar_zero() {
        stores.take(crate::components::FODDER, shed.fodder);
    }
    if let Some(ledger) = equipment {
        for (item, units) in &shed.items {
            taken
                .items
                .insert(item.clone(), ledger.shed_units(item, *units));
        }
    }
    for (material, amount) in &shed.materials {
        taken.materials.insert(
            material.clone(),
            stores.take_material_batches(material, *amount),
        );
    }
    taken
}

/// **PUT AWAY WHAT THE PLAN SAYS** from `taken` into the stores' real contents; what is not put away
/// stays in `taken` (and is lost). Returns the food put away, in the ledger's fixed point.
pub fn apply_cache(
    plan: &CachePlan,
    rooms: &[CacheRoom],
    taken: &mut Taken,
    improvements: &mut TileImprovementRegistry,
) -> (Scalar, Vec<crate::components::TransferCrossing>) {
    use crate::components::{TransferCause, TransferCrossing, TransferDirection};
    let mut food_put = scalar_zero();
    let mut crossings: Vec<TransferCrossing> = Vec::new();
    for fill in &plan.fills {
        let Some(room) = rooms.get(fill.site) else {
            continue;
        };
        let Some(improvement) = improvements.get_mut(room.tile, room.branch) else {
            continue;
        };
        for (class, amount) in &fill.food_by_class {
            let from_class = taken.food.retaining(|c| c == class);
            let part = from_class.proportional(scalar_from_f32(*amount));
            for (c, qty) in part.iter() {
                taken.food.remove(c, qty);
            }
            food_put += part.total();
            improvement.contents.merge(&part);
        }
        for (item, units) in &fill.items {
            let Some(batches) = taken.items.get_mut(item) else {
                continue;
            };
            let put = split_batches(batches, *units);
            let moved: u32 = put.iter().map(|batch| batch.count).sum();
            improvement.goods_items.place_batches(item, put);
            crossings.push(
                TransferCrossing::goods(
                    item,
                    TransferDirection::Out,
                    TransferCause::IntoStore,
                    moved as f32,
                )
                .with_store(room.tile),
            );
        }
        for (material, amount) in &fill.materials {
            let Some(draws) = taken.materials.get_mut(material) else {
                continue;
            };
            let mut want = scalar_from_f32(*amount);
            for draw in draws.iter_mut() {
                if want <= scalar_zero() {
                    break;
                }
                let part = want.min(draw.amount);
                if part <= scalar_zero() {
                    continue;
                }
                draw.amount -= part;
                want -= part;
                improvement.goods_materials.deposit_material(
                    material,
                    draw.band.clone(),
                    part,
                    &draw.characteristics,
                );
                crossings.push(
                    TransferCrossing::material(
                        material,
                        draw.band.clone(),
                        draw.characteristics.clone(),
                        TransferDirection::Out,
                        TransferCause::IntoStore,
                        part.to_f32(),
                    )
                    .with_store(room.tile),
                );
            }
        }
    }
    (food_put, crossings)
}

/// Split `units` whole units off `batches` (front first), leaving the rest.
fn split_batches(batches: &mut Vec<EquipmentBatch>, units: u32) -> Vec<EquipmentBatch> {
    let mut out = Vec::new();
    let mut want = units;
    for batch in batches.iter_mut() {
        if want == 0 {
            break;
        }
        let part = want.min(batch.count);
        if part == 0 {
            continue;
        }
        let mut piece = batch.clone();
        piece.count = part;
        batch.count -= part;
        want -= part;
        out.push(piece);
    }
    batches.retain(|batch| batch.count > 0);
    out
}

/// **THE ITEMS A STORE HOLDS COME HOME**: every real item in `improvement`'s goods store moves to
/// the owner's ledger, tier and wear intact. Returns the crossings to book on the band.
pub fn return_cached_items(
    improvement: &mut crate::tile_improvement::TileImprovement,
    equipment: &mut BandEquipment,
) -> Vec<crate::components::TransferCrossing> {
    use crate::components::{TransferCause, TransferCrossing, TransferDirection};
    let items: Vec<String> = improvement
        .goods_items
        .batches()
        .map(|(item, _)| item.to_string())
        .collect();
    let mut crossings = Vec::new();
    for item in items {
        let units = improvement.goods_items.count_of(&item);
        let batches = improvement.goods_items.shed_units(&item, units);
        let moved: u32 = batches.iter().map(|batch| batch.count).sum();
        equipment.place_batches(&item, batches);
        crossings.push(
            TransferCrossing::goods(
                &item,
                TransferDirection::In,
                TransferCause::FromStore,
                moved as f32,
            )
            .with_store(improvement.tile),
        );
    }
    crossings
}

/// **THE MATERIALS A STORE HOLDS COME HOME**: every real material moves to the owner's stock, each
/// batch at its own reading. Returns the crossings to book on the band, one per rating.
pub fn return_cached_materials(
    improvement: &mut crate::tile_improvement::TileImprovement,
    stores: &mut LocalStore,
) -> Vec<crate::components::TransferCrossing> {
    use crate::components::{TransferCause, TransferCrossing, TransferDirection};
    let material_ids: Vec<String> = improvement
        .goods_materials
        .materials()
        .map(|(id, _)| id.to_string())
        .collect();
    let mut crossings = Vec::new();
    for material in material_ids {
        let amount = improvement.goods_materials.material_total(&material);
        for draw in improvement
            .goods_materials
            .take_material_batches(&material, amount)
        {
            crossings.push(
                TransferCrossing::material(
                    &material,
                    draw.band.clone(),
                    draw.characteristics.clone(),
                    TransferDirection::In,
                    TransferCause::FromStore,
                    draw.amount.to_f32(),
                )
                .with_store(improvement.tile),
            );
            stores.deposit_material(&material, draw.band, draw.amount, &draw.characteristics);
        }
    }
    crossings
}
