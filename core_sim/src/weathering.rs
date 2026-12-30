//! **GOODS LEFT IN THE OPEN WEAR OUT** (#1077, `docs/plan_logistics.md` section 5.1).
//!
//! A camp has no storage limit, and what lies about wears: every turn a band's SPARE goods - the gear
//! no worker, crafter, warrior or builder holds, and the materials it has not drawn - weather at the
//! pace `logistics_config.json` -> `weathering` states. A storehouse
//! (`keeping.fixed_stores`, `holds: goods`) has a capacity in carry weight, and what is sheltered
//! under its roof does not wear: **the gear wearing out is what teaches stores**
//! ([`crate::spoilage::rot_band_larders`] reads the weight lost, `knowledge.storage_lesson_goods_weight`).
//!
//! **One pass, [`weather_goods`], once a turn.** Per band, in `BandId` order:
//! 1. *What is spare.* An item: its live units less the units really ISSUED this turn
//!    ([`crate::logistics_pass::KitHands::issued`] - the settled lines of the take rows, the pools,
//!    the keepers and the builds, warriors and scouts among the rows), and less the bench tools a
//!    seated crafter holds (one unit per crafter on an order whose craft the tool bounds). **What
//!    the plan would LIKE hands to hold is not in use**: gear nobody holds weathers. A bench tool no
//!    crafter holds is spare too. A material: its whole stock. A travelling band is no exception,
//!    but it has no shelter unless a store of its own lies in reach where it stands.
//! 2. *What is sheltered.* Into the standing goods stores the band owns in reach, nearest first
//!    ([`crate::fixed_store::store_sites_in_world`]), by the room each has left (its capacity less its
//!    real contents and what earlier bands sheltered this turn): the goods that wear fastest first
//!    (shortest open life, then id), whole units of gear, any amount of a material. **A good that
//!    never wears (life `0`, stone) takes no room.** Sheltered goods stay in the band's own stock -
//!    the shelter is a ledger line, not a move.
//! 3. *What wears.* The open rest: gear loses `durability / gear_open_life_turns` per unit, at the
//!    durability of the tier really lying spare - the tail of the ledger's issue order
//!    ([`BandEquipment::weather_open`], which keeps the readout's `retired` memory and leaves the
//!    wear window alone: weather is no work); a material loses
//!    `open / life` off its batches in proportion ([`crate::components::LocalStore::weather_material`]).
//!
//! The result is [`GoodsWeather`]: per band, per good, what was sheltered, what lay open, and what
//! was lost - the stores row's `weather` flow and the knowledge teaching read it.

use std::collections::BTreeMap;

use bevy::prelude::*;
use serde::{Deserialize, Serialize};

use crate::components::{BandEquipment, BandId, PopulationCohort, ResidentBand};
use crate::demographics_config::StoreHolds;
use crate::grid_utils::hex_distance_wrapped;
use crate::tile_improvement::TileImprovementKey;

/// What one good did in the weather this turn, for one band.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct WeatherLine {
    /// Units (an item) or amount (a material) under a goods store's roof.
    pub sheltered: f32,
    /// Units or amount lying spare in the open: the part that weathers.
    pub open: f32,
    /// Units or amount lost to the weather this turn (an item's is the fraction of a unit its
    /// condition lost).
    pub lost: f32,
}

/// **THIS TURN'S WEATHER**, beside each band's own `LaborAllocation::last_weather`. Rebuilt every turn by [`weather_goods`]; checkpoint
/// state because a restored world publishes its first frame before any turn runs.
#[derive(Resource, Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct GoodsWeather {
    /// Per band, the carry weight lost to the weather this turn: what teaches storage.
    pub lost_weight: BTreeMap<BandId, f32>,
    /// Per band, per good, what the weather did this turn - the stores rows' `weather` flow and
    /// `sheltered` / `open` figures. Saved with the checkpoint: a restored world publishes its
    /// first frame before any turn runs.
    pub lines: BTreeMap<BandId, BTreeMap<String, WeatherLine>>,
    /// Per band, what a long move REALLY lost (the shed no store took): the food units and the
    /// goods' carry weight. Written at the departure, AFTER this turn's
    /// [`crate::spoilage::rot_band_larders`] has run, so [`weather_goods`] carries it into the
    /// rebuilt resource and the NEXT turn's rot pass credits it to `storage` and empties it: once,
    /// and saved with the checkpoint in between. Food and goods put away in a store are not in it
    /// and teach nothing.
    pub moved: BTreeMap<BandId, MoveLoss>,
    /// Per goods store `(y, x, branch)`, the goods sheltered in it this turn, by good.
    pub stores: BTreeMap<TileImprovementKey, BTreeMap<String, f32>>,
}

/// What one band's long move lost this turn.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct MoveLoss {
    /// Food units left behind.
    pub food: f32,
    /// Carry weight of the gear and materials left behind.
    pub goods_weight: f32,
}

/// A band the pass has no lines for: every figure reads empty.
static NO_LINES: BTreeMap<String, WeatherLine> = BTreeMap::new();

impl GoodsWeather {
    /// What the weather did to `band`'s goods this turn, by good.
    pub fn lines_of(&self, band: BandId) -> &BTreeMap<String, WeatherLine> {
        self.lines.get(&band).unwrap_or(&NO_LINES)
    }

    /// The carry weight `band` lost to the weather this turn.
    pub fn lost_weight_of(&self, band: BandId) -> f32 {
        self.lost_weight.get(&band).copied().unwrap_or(0.0)
    }
}

/// The order goods are sheltered in: the shortest open life first, a good that never wears (life 0)
/// last. Ties break on the good's id at the call sites.
fn wear_rank(life: f32) -> f32 {
    if life > 0.0 {
        life
    } else {
        f32::INFINITY
    }
}

/// **HOW MUCH OF A GOOD A STORE WITH `room` LEFT TAKES** when `want` of it is waiting: as much as
/// fits by weight, an item in whole units only, a material in any amount.
fn shelter_take(room: f32, want: f32, weight: f32, is_item: bool) -> f32 {
    let fits = if weight > 0.0 { room / weight } else { want };
    if is_item {
        want.min(fits.floor())
    } else {
        want.min(fits)
    }
}

/// What the shelter order reads of the config to price one good.
pub struct ShelterTerms<'a> {
    pub equipment: &'a crate::equipment_config::EquipmentConfig,
    pub materials: &'a crate::materials_config::MaterialsConfig,
    pub weathering: &'a crate::logistics_config::WeatheringConfig,
    /// The carry weight of one item.
    pub item_weight: f32,
}

/// **THE CARRY WEIGHT A TURN A NEW GOODS STORE OF `capacity` WOULD STOP WEARING OUT** (#1077): the
/// goods still lying in the open after this turn's shelter (`lines`' `open` and `lost`), placed into
/// the new store in the pass's own order (shortest open life first, then id, an item in whole units)
/// and each placed share's loss priced at its weight. The same arithmetic as [`weather_goods`], so a
/// band whose existing storehouse has room reads 0.
pub fn goods_a_new_store_would_save(
    lines: &BTreeMap<String, WeatherLine>,
    capacity: f32,
    terms: &ShelterTerms<'_>,
) -> f32 {
    goods_a_new_store_would_shelter(lines, capacity, terms)
        .iter()
        .map(|(_, saved)| saved)
        .sum()
}

/// **WHICH GOODS A NEW STORE WOULD SHELTER, AND WHAT EACH SAVES** (good id, carry weight a turn),
/// the walk [`goods_a_new_store_would_save`] sums, most saved first then id. A good the store takes
/// none of is not listed.
pub fn goods_a_new_store_would_shelter(
    lines: &BTreeMap<String, WeatherLine>,
    capacity: f32,
    terms: &ShelterTerms<'_>,
) -> Vec<(String, f32)> {
    struct Wearing {
        good: String,
        is_item: bool,
        open: f32,
        lost: f32,
        weight: f32,
        life: f32,
    }
    let mut wearing: Vec<Wearing> = lines
        .iter()
        .filter(|(_, line)| line.open > 0.0 && line.lost > 0.0)
        .filter_map(|(good, line)| {
            // A storehouse does not roof a bench tool, so it would save none.
            if terms.equipment.is_bench_tool(good) {
                return None;
            }
            let (is_item, weight, life) = if terms.equipment.item(good).is_some() {
                (
                    true,
                    terms.item_weight,
                    terms.weathering.gear_open_life_turns,
                )
            } else if terms.materials.material(good).is_some() {
                (
                    false,
                    crate::carry::material_weight(terms.materials, good).to_f32(),
                    terms.weathering.material_life(good).unwrap_or(0.0),
                )
            } else {
                return None;
            };
            (life > 0.0).then(|| Wearing {
                good: good.clone(),
                is_item,
                open: line.open,
                lost: line.lost,
                weight,
                life,
            })
        })
        .collect();
    wearing.sort_by(|a, b| {
        wear_rank(a.life)
            .total_cmp(&wear_rank(b.life))
            .then_with(|| a.good.cmp(&b.good))
    });
    let mut room = capacity.max(0.0);
    let mut sheltered: Vec<(String, f32)> = Vec::new();
    for good in &wearing {
        let take = shelter_take(room, good.open, good.weight, good.is_item);
        if take <= 0.0 {
            continue;
        }
        room -= take * good.weight;
        sheltered.push((
            good.good.clone(),
            good.lost * (take / good.open) * good.weight,
        ));
    }
    sheltered.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    sheltered
}

/// One good the pass is placing: what is spare of it, what a unit weighs and how long it lasts.
struct Spare {
    good: String,
    is_item: bool,
    amount: f32,
    weight: f32,
    life: f32,
    /// A bench tool: it wears at its own life and no storehouse roofs it.
    bench_tool: bool,
}

/// **WEATHER EVERY BAND'S SPARE GOODS** - see the module docs. An exclusive system: the hands it
/// reads are struck off the whole world ([`crate::logistics_pass::world_hands`]).
pub fn weather_goods(world: &mut World) {
    let (Some(logistics), Some(equipment), Some(expedition), Some(materials)) = (
        world.get_resource::<crate::LogisticsConfigHandle>(),
        world.get_resource::<crate::equipment_config::EquipmentConfigHandle>(),
        world.get_resource::<crate::expedition_config::ExpeditionConfigHandle>(),
        world.get_resource::<crate::materials_config::MaterialsConfigHandle>(),
    ) else {
        return;
    };
    let weathering = logistics.get().weathering.clone();
    let equipment = equipment.get();
    let carry = expedition.get().carry.clone();
    let materials = materials.get();

    let mut bands: Vec<(BandId, Entity)> = world
        .query_filtered::<(&BandId, Entity), With<ResidentBand>>()
        .iter(world)
        .map(|(id, entity)| (*id, entity))
        .collect();
    bands.sort();

    let mut weather = GoodsWeather {
        // The losses of this turn's long moves wait here for the next rot pass (see `moved`).
        moved: world
            .get_resource_mut::<GoodsWeather>()
            .map(|mut old| std::mem::take(&mut old.moved))
            .unwrap_or_default(),
        ..GoodsWeather::default()
    };
    // The weight each goods store already holds: its real contents, then what bands shelter in it.
    let mut used: BTreeMap<TileImprovementKey, f32> = BTreeMap::new();

    // Phase 1: each band's own stores shelter first (a band uses its own store, then its tribe's).
    let mut pending: Vec<Pending> = Vec::new();
    for (id, entity) in bands {
        // **Only a band that is not travelling takes its cached goods home**, so a departure and the
        // return can never bounce the cache straight back to a band that has just left. A
        // travelling band's spare goods still wear.
        if world.get::<crate::components::BandTravel>(entity).is_none() {
            bring_cached_goods_home(world, entity, id);
        }
        let Some(mut spare) = spare_goods(
            world,
            entity,
            &equipment,
            &materials,
            &weathering,
            carry.item_carry_weight,
        ) else {
            continue;
        };
        // Wearing fastest first: the shortest open life, then the id. A good that never wears
        // (life 0) sorts last and takes no room.
        spare.sort_by(|a, b| {
            wear_rank(a.life)
                .total_cmp(&wear_rank(b.life))
                .then_with(|| a.good.cmp(&b.good))
        });

        let sites: Vec<crate::fixed_store::StoreSite> =
            crate::fixed_store::store_sites_in_world(world, entity)
                .into_iter()
                .filter(|site| site.standing && site.spec.holds == StoreHolds::Goods)
                .collect();
        // Seed each site's used weight from its real contents the first time it is seen.
        for site in &sites {
            let key = (site.tile.y, site.tile.x, site.branch);
            used.entry(key).or_insert_with(|| {
                world
                    .resource::<crate::tile_improvement::TileImprovementRegistry>()
                    .get(site.tile, site.branch)
                    .map_or(0.0, |improvement| {
                        improvement.goods_weight(&carry, &materials).to_f32()
                    })
            });
        }

        let mut sheltered_by_good = Vec::with_capacity(spare.len());
        for good in &spare {
            let mut sheltered = 0.0_f32;
            if good.life > 0.0 && !good.bench_tool {
                for site in &sites {
                    let key = (site.tile.y, site.tile.x, site.branch);
                    let held = used.get(&key).copied().unwrap_or(0.0);
                    let room = (site.spec.capacity - held).max(0.0);
                    let want = good.amount - sheltered;
                    if want <= 0.0 {
                        break;
                    }
                    let take = shelter_take(room, want, good.weight, good.is_item);
                    if take <= 0.0 {
                        continue;
                    }
                    *used.entry(key).or_default() += take * good.weight;
                    *weather
                        .stores
                        .entry(key)
                        .or_default()
                        .entry(good.good.clone())
                        .or_default() += take;
                    sheltered += take;
                }
            }
            sheltered_by_good.push(sheltered);
        }
        pending.push(Pending {
            id,
            entity,
            at: band_position(world, entity),
            spare,
            sheltered: sheltered_by_good,
        });
    }

    // Phase 2: what is still in the open goes under a standing tribe store in reach.
    shelter_in_tribe_stores(world, &mut pending, &mut weather);

    // Phase 3: what lies in the open wears.
    for band in pending {
        let mut lines: BTreeMap<String, WeatherLine> = BTreeMap::new();
        let mut lost_weight = 0.0_f32;
        for (good, sheltered) in band.spare.iter().zip(band.sheltered) {
            let open = (good.amount - sheltered).max(0.0);
            let lost = if good.life > 0.0 && open > 0.0 {
                weather_open(world, band.entity, good, open, &equipment)
            } else {
                0.0
            };
            // A storehouse would not save a bench tool, so its wear teaches nothing about stores.
            if !good.bench_tool {
                lost_weight += lost * good.weight;
            }
            lines.insert(
                good.good.clone(),
                WeatherLine {
                    sheltered,
                    open,
                    lost,
                },
            );
        }
        weather.lost_weight.insert(band.id, lost_weight);
        weather.lines.insert(band.id, lines);
    }
    world.insert_resource(weather);
}

/// One band's goods between the shelter and the weather: what is spare (`spare`, wearing-first order)
/// and how much of each good a store has taken already (`sheltered`, parallel to `spare`).
struct Pending {
    id: BandId,
    entity: Entity,
    /// Where the band stands, `None` when its tile cannot be read.
    at: Option<UVec2>,
    spare: Vec<Spare>,
    sheltered: Vec<f32>,
}

/// The tile a band stands on.
fn band_position(world: &World, entity: Entity) -> Option<UVec2> {
    let cohort = world.get::<PopulationCohort>(entity)?;
    world
        .get::<crate::components::Tile>(cohort.current_tile)
        .map(|tile| tile.position)
}

/// **A TRIBE'S GOODS STORE ALSO SHELTERS ITS MEMBERS' OWN IDLE GOODS** (#1077, after each band's own
/// stores). For each standing goods store of a standing tribe (`(y, x, branch)` order), the members of
/// that tribe with a camp within the tribe-store reach (`fixed_store::StoreReach`) of it share what room it has left - its capacity less
/// its real contents, what was put into it having the room first - in one order: the shortest open life
/// first, then the member nearest the store, then band id, then good id. Whole units of gear; a good
/// that never wears takes no room. The goods stay in the band's own stock (a ledger line); the store's
/// row in [`GoodsWeather::stores`] shows them.
fn shelter_in_tribe_stores(world: &World, pending: &mut [Pending], weather: &mut GoodsWeather) {
    let sites: Vec<crate::fixed_store::TribeStoreSite> =
        crate::fixed_store::tribe_store_sites_in_world(world)
            .into_iter()
            .filter(|site| site.spec.holds == StoreHolds::Goods)
            .collect();
    if sites.is_empty() {
        return;
    }
    let (Some(registry), Some(supply), Some(sim)) = (
        world.get_resource::<crate::resources::TileRegistry>(),
        world.get_resource::<crate::SupplyNetworkConfigHandle>(),
        world.get_resource::<crate::resources::SimulationConfig>(),
    ) else {
        return;
    };
    let (width, wrap) = (registry.width, sim.map_topology.wrap_horizontal);
    let reach = crate::fixed_store::StoreReach::of(&supply.get()).serving(true);
    for site in sites {
        let mut room = site.room;
        let key = (site.tile.y, site.tile.x, site.branch);
        // (open life rank, hex steps to the store, band, good, band index, spare index)
        let mut queue: Vec<(f32, u32, BandId, &str, usize, usize)> = Vec::new();
        for (b, band) in pending.iter().enumerate() {
            let Some(at) = band.at else { continue };
            let faction = world
                .get::<PopulationCohort>(band.entity)
                .map(|cohort| cohort.faction);
            if faction != Some(site.faction) || !site.members.contains(&band.id) {
                continue;
            }
            let distance = hex_distance_wrapped(at, site.tile, width, wrap);
            if distance > reach {
                continue;
            }
            for (g, good) in band.spare.iter().enumerate() {
                if good.life > 0.0 && !good.bench_tool && good.amount - band.sheltered[g] > 0.0 {
                    queue.push((wear_rank(good.life), distance, band.id, &good.good, b, g));
                }
            }
        }
        queue.sort_by(|a, b| {
            a.0.total_cmp(&b.0)
                .then(a.1.cmp(&b.1))
                .then(a.2.cmp(&b.2))
                .then_with(|| a.3.cmp(b.3))
        });
        let placements: Vec<(usize, usize)> = queue.iter().map(|q| (q.4, q.5)).collect();
        for (b, g) in placements {
            let good = &pending[b].spare[g];
            let want = good.amount - pending[b].sheltered[g];
            let take = shelter_take(room, want, good.weight, good.is_item);
            if take <= 0.0 {
                continue;
            }
            room -= take * good.weight;
            *weather
                .stores
                .entry(key)
                .or_default()
                .entry(good.good.clone())
                .or_default() += take;
            pending[b].sheltered[g] += take;
        }
    }
}

/// **A band back within reach of a store of its own takes its goods home** (#1077): every real
/// item and material a long move left in a goods store it owns returns to the band's stock, readings
/// and wear intact (the store keeps them whether it stands or is falling in).
fn bring_cached_goods_home(world: &mut World, entity: Entity, band: BandId) {
    let sites: Vec<crate::fixed_store::StoreSite> =
        crate::fixed_store::store_sites_in_world(world, entity)
            .into_iter()
            .filter(|site| site.spec.holds == StoreHolds::Goods)
            .collect();
    if sites.is_empty() {
        return;
    }
    world.resource_scope(
        |world, mut registry: Mut<crate::tile_improvement::TileImprovementRegistry>| {
            for site in &sites {
                let Some(improvement) = registry.get_mut(site.tile, site.branch) else {
                    continue;
                };
                // **Only the store's owner takes its goods home**: a city's shared ward stores are
                // in reach of every band of the ward, and one band must not empty what another
                // left.
                if improvement.owner_band() != Some(band) || !improvement.holds_goods() {
                    continue;
                }
                let mut crossings = Vec::new();
                if let Some(mut equipment) = world.get_mut::<BandEquipment>(entity) {
                    crossings.extend(crate::goods_cache::return_cached_items(
                        improvement,
                        &mut equipment,
                    ));
                }
                if let Some(mut cohort) = world.get_mut::<PopulationCohort>(entity) {
                    crossings.extend(crate::goods_cache::return_cached_materials(
                        improvement,
                        &mut cohort.stores,
                    ));
                }
                if let Some(mut allocation) =
                    world.get_mut::<crate::components::LaborAllocation>(entity)
                {
                    for crossing in crossings {
                        allocation.book_crossing(crossing);
                    }
                }
            }
        },
    );
}

/// Wear `good`'s `open` units or amount on `entity` and return what was lost (units of an item, as
/// the fraction of a unit its condition lost; amount of a material).
fn weather_open(
    world: &mut World,
    entity: Entity,
    good: &Spare,
    open: f32,
    equipment: &crate::equipment_config::EquipmentConfig,
) -> f32 {
    if good.is_item {
        if equipment.item(&good.good).is_none() {
            return 0.0;
        }
        let Some(mut wear) = world.get_mut::<BandEquipment>(entity) else {
            return 0.0;
        };
        wear.weather_open(equipment, &good.good, open.round() as u32, good.life)
    } else {
        let Some(mut cohort) = world.get_mut::<PopulationCohort>(entity) else {
            return 0.0;
        };
        cohort.stores.weather_material(&good.good, open / good.life)
    }
}

/// **WHAT A BAND HAS LYING SPARE** ([`Spare`]), `None` for a band the pass cannot read.
fn spare_goods(
    world: &World,
    entity: Entity,
    equipment: &crate::equipment_config::EquipmentConfig,
    materials: &crate::materials_config::MaterialsConfig,
    weathering: &crate::logistics_config::WeatheringConfig,
    item_weight: f32,
) -> Option<Vec<Spare>> {
    let cohort = world.get::<PopulationCohort>(entity)?;
    let wear = world.get::<BandEquipment>(entity)?;
    let issued = crate::logistics_pass::world_hands(world, entity, equipment).issued;
    let seats = bench_seats(world, entity, equipment, materials);
    let mut spare = Vec::new();
    for (item, _) in wear.batches() {
        let Some(def) = equipment.item(item) else {
            continue;
        };
        let live = wear.live_units(item, equipment);
        // In use: the units really issued, and a bench tool a seated crafter holds.
        let held = issued.get(item).copied().unwrap_or(0)
            + def
                .bounds_craft()
                .and_then(|craft| seats.get(craft).copied())
                .unwrap_or(0);
        let amount = live.saturating_sub(held) as f32;
        if amount > 0.0 {
            let bench_tool = equipment.is_bench_tool(item);
            spare.push(Spare {
                good: item.to_string(),
                is_item: true,
                amount,
                weight: item_weight,
                life: if bench_tool {
                    weathering.bench_tool_open_life_turns
                } else {
                    weathering.gear_open_life_turns
                },
                bench_tool,
            });
        }
    }
    for (material, _) in cohort.stores.materials() {
        let amount = cohort.stores.material_total(material).to_f32();
        if amount <= 0.0 {
            continue;
        }
        spare.push(Spare {
            good: material.to_string(),
            is_item: false,
            amount,
            weight: crate::carry::material_weight(materials, material).to_f32(),
            life: weathering.material_life(material).unwrap_or(0.0),
            bench_tool: false,
        });
    }
    Some(spare)
}

/// **THE CRAFTERS SEATED AT A BAND'S BENCH, per craft**: each holds one unit of the tool the craft's
/// bench tool bounds ([`crate::equipment_config::EquipmentConfig::bench_tool_for`]), so a seated
/// crafter's tool is in use and an idle one lies spare.
fn bench_seats(
    world: &World,
    entity: Entity,
    equipment: &crate::equipment_config::EquipmentConfig,
    materials: &crate::materials_config::MaterialsConfig,
) -> BTreeMap<String, u32> {
    let mut seats: BTreeMap<String, u32> = BTreeMap::new();
    let (Some(bench), Some(recipes)) = (
        world.get::<crate::components::BandBench>(entity),
        world.get_resource::<crate::recipes_config::RecipesConfigHandle>(),
    ) else {
        return seats;
    };
    let recipes = recipes.get();
    for order in &bench.orders {
        let crew = order.crew.total();
        let Some(craft) = recipes
            .recipe(&order.recipe_id)
            .and_then(|recipe| recipe.bench_material())
            .and_then(|material| materials.craft_of(material))
        else {
            continue;
        };
        if crew > 0 && equipment.bench_tool_for(craft).is_some() {
            *seats.entry(craft.to_string()).or_default() += crew;
        }
    }
    seats
}

#[cfg(test)]
mod storehouse_tests {
    use super::*;

    /// A new store saves the weight of what it would shelter that is wearing out, shortest life
    /// first, and nothing once its room is spent; a good that never wears takes no room.
    #[test]
    fn a_new_store_saves_what_its_room_shelters_of_what_wears_out() {
        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        let materials = crate::materials_config::MaterialsConfig::builtin();
        let logistics = crate::logistics_config::LogisticsConfig::builtin();
        let terms = ShelterTerms {
            equipment: &equipment,
            materials: &materials,
            weathering: &logistics.weathering,
            item_weight: 1.0,
        };
        let (good, life) = logistics
            .weathering
            .material_open_life_turns
            .iter()
            .find(|(id, life)| **life > 0.0 && materials.material(id.as_str()).is_some())
            .map(|(id, life)| (id.clone(), *life))
            .expect("the shipped roster has a material that wears");
        let weight = crate::carry::material_weight(&materials, &good).to_f32();
        let open = 10.0;
        let lost = open / life;
        let lines: BTreeMap<String, WeatherLine> = [(
            good,
            WeatherLine {
                sheltered: 0.0,
                open,
                lost,
            },
        )]
        .into();
        let all = goods_a_new_store_would_save(&lines, open * weight * 2.0, &terms);
        assert!((all - lost * weight).abs() < 1e-4, "{all}");
        let half = goods_a_new_store_would_save(&lines, open * weight / 2.0, &terms);
        assert!((half - lost * weight / 2.0).abs() < 1e-4, "{half}");
        assert_eq!(goods_a_new_store_would_save(&lines, 0.0, &terms), 0.0);
        assert_eq!(
            goods_a_new_store_would_save(&BTreeMap::new(), 100.0, &terms),
            0.0
        );
    }

    /// A storehouse would not save a bench tool, so wearing tools alone make no storehouse worth building.
    #[test]
    fn a_new_store_saves_nothing_of_a_bench_tool() {
        let equipment = crate::equipment_config::EquipmentConfig::builtin();
        let materials = crate::materials_config::MaterialsConfig::builtin();
        let logistics = crate::logistics_config::LogisticsConfig::builtin();
        let terms = ShelterTerms {
            equipment: &equipment,
            materials: &materials,
            weathering: &logistics.weathering,
            item_weight: 1.0,
        };
        let tool = "bone_awl";
        assert!(
            equipment.is_bench_tool(tool),
            "liveness: it is a bench tool"
        );
        let wearing = |good: &str| -> BTreeMap<String, WeatherLine> {
            [(
                good.to_string(),
                WeatherLine {
                    sheltered: 0.0,
                    open: 5.0,
                    lost: 0.5,
                },
            )]
            .into()
        };
        assert_eq!(
            goods_a_new_store_would_save(&wearing(tool), 100.0, &terms),
            0.0
        );
        let gear = equipment
            .items()
            .map(|(id, _)| id.to_string())
            .find(|id| !equipment.is_bench_tool(id))
            .expect("the roster has ordinary gear");
        assert!(goods_a_new_store_would_save(&wearing(&gear), 100.0, &terms) > 0.0);
    }
}
