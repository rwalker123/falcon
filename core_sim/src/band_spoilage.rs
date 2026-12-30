//! **THE BAND'S SPOILAGE FORECAST, AND WHAT STORAGE WOULD SAVE** — the food a band's larder and
//! stores spoil a turn at its steady income, per keeping class, and per storage rung the band does
//! not hold what holding it would save.
//!
//! Surplus spoilage belongs to the BAND and its storage, never to a hunt row: a hunt row carries only
//! the rot of its own walk (`work_party::TransitRot`). The band reads it on the wire
//! (`PopulationCohortState.spoilAhead` / `storageSaves`); a chief with a food order builds the
//! rung (`food_orders`), and a rival's food specialist reads the same rows.
//!
//! **Data-driven**: no rung or class id is named here — every row comes off the keeping table's
//! `preservation` entries and the ladder.

use std::collections::BTreeMap;

use bevy::math::UVec2;

use crate::components::{
    BandId, BuildSource, LaborAllocation, LaborTarget, PopulationCohort, TakeSelection,
};
use crate::demographics_config::KeepingConfig;
use crate::fauna_config::FaunaConfig;
use crate::intensification::{LadderConfig, SourceKind, RUNG_COST_UNSCALED};
use crate::spoilage::{self, HeldPreservation, IncomeByClass};
use crate::tile_improvement::TileImprovementRegistry;

/// The class shares (summing to one) of the basket a crew takes from the patch at a tile.
pub type PatchShares<'a> = dyn Fn(UVec2, &TakeSelection) -> Vec<(String, f32)> + 'a;

/// What a band's rows land per class: a hunt row by its herd's class, a forage row by the shares of
/// its basket.
pub struct IncomeSources<'a> {
    pub keeping: &'a KeepingConfig,
    pub fauna: &'a FaunaConfig,
    /// The species of the herd with this id, if it is still on the map.
    pub herd_species: &'a dyn Fn(&str) -> Option<String>,
    /// The class shares (summing to one) of the basket a crew takes from the patch at a tile.
    pub patch_shares: &'a PatchShares<'a>,
}

/// **THE BAND'S STEADY INCOME BY KEEPING CLASS** — each food row's `realized` (a need row at its
/// `sustainable`, as `band_food_flow` reads it) split by the class it lands in.
pub fn income_by_class(allocation: &LaborAllocation, sources: &IncomeSources<'_>) -> IncomeByClass {
    income_by_class_where(allocation, sources, |_| true)
}

/// [`income_by_class`] over the rows `keep` accepts.
pub fn income_by_class_where(
    allocation: &LaborAllocation,
    sources: &IncomeSources<'_>,
    keep: impl Fn(&crate::components::LaborAssignment) -> bool,
) -> IncomeByClass {
    let mut income = IncomeByClass::new();
    for (row, yields) in allocation.assignments.iter().zip(&allocation.last_yields) {
        if !keep(row) {
            continue;
        }
        let amount = if row.is_need_row() {
            yields.sustainable
        } else {
            yields.realized
        };
        if amount <= 0.0 {
            continue;
        }
        match &row.target {
            LaborTarget::Hunt { fauna_id, .. } => {
                let class = (sources.herd_species)(fauna_id)
                    .and_then(|species| sources.fauna.keeping_for(&species).map(str::to_string))
                    .unwrap_or_else(|| sources.keeping.kill_fallback_class.clone());
                *income.entry(class).or_insert(0.0) += amount;
            }
            LaborTarget::Forage {
                tile, take_species, ..
            } => {
                let shares = (sources.patch_shares)(*tile, take_species);
                if shares.is_empty() {
                    *income
                        .entry(sources.keeping.plant_fallback_class.clone())
                        .or_insert(0.0) += amount;
                } else {
                    for (class, share) in shares {
                        *income.entry(class).or_insert(0.0) += amount * share;
                    }
                }
            }
            _ => {}
        }
    }
    income
}

/// Everything the forecast reads about one band.
pub struct SpoilScene<'a> {
    pub cohort: &'a PopulationCohort,
    pub allocation: &'a LaborAllocation,
    pub band: Option<BandId>,
    /// Where the band stands (the pit is built on its tile).
    pub at: Option<UVec2>,
    pub keeping: &'a KeepingConfig,
    pub ladder: &'a LadderConfig,
    pub improvements: &'a TileImprovementRegistry,
    pub held: &'a HeldPreservation,
    pub stores: &'a crate::fixed_store::ReachableStores,
    pub income: &'a IncomeByClass,
    /// The share of [`Self::income`] landed by the rows the band's chief lists under his orders.
    pub chief_income: &'a IncomeByClass,
    /// The food on hand (larder plus stores in reach) at which the band's chief-owned food order is
    /// at its target, so he stops gathering extra; `None` without a chief-owned food order.
    pub chief_stops_at: Option<f32>,
    /// The meal the band eats a turn.
    pub need: f32,
    /// `band_orders.storage_build_min_saved`.
    pub build_min_saved: f32,
    /// `band_orders.storehouse_build_min_saved`.
    pub storehouse_min_saved: f32,
    /// What the weather did to the band's goods this turn, by good (`GoodsWeather::lines_of`).
    pub weather: &'a BTreeMap<String, crate::weathering::WeatherLine>,
    /// What the shelter order reads to price one good.
    pub shelter: &'a crate::weathering::ShelterTerms<'a>,
    /// `labor_config.yield_average_horizon_turns`.
    pub horizon: u32,
    /// Does the band's faction know the discovery with this id?
    pub knows: &'a dyn Fn(u32) -> bool,
}

/// The two published readings.
#[derive(Debug, Clone, Default)]
pub struct BandSpoilage {
    /// Per class, in the keeping table's order, non-zero classes only.
    pub spoil_ahead: Vec<sim_schema::KeepingSpoilState>,
    pub storage_saves: Vec<sim_schema::StorageSaveState>,
    /// `band_orders.storage_build_min_saved`, echoed so a rival reads the chief's own threshold.
    pub storage_build_min_saved: f32,
    /// `band_orders.storehouse_build_min_saved`, echoed likewise.
    pub storehouse_build_min_saved: f32,
    /// Every preservation rung the band holds now.
    pub held_stores: Vec<sim_schema::HeldStoreState>,
    /// **What each store RUNG would save, every class it preserves held at once** (wire key -> food a
    /// turn). A rung that keeps two classes (the drying rack: meat and greens) has one
    /// `storage_saves` row per class, each priced alone; this is the joint figure, the one a build
    /// proposal is ranked and gated on. Not published: the rows are.
    pub rung_food_saved: BTreeMap<String, f32>,
    /// **The goods a new storehouse would shelter**, lower-case display names, most weight lost
    /// first (the walk behind the storehouse row's `goodsSaved`). Not published.
    pub storehouse_goods: Vec<String>,
    /// **The storehouse row as if the band's tile held none** (#1077): what one more goods store
    /// would stop wearing out of the goods still lying in the open after every shelter. A tribe's
    /// leader reads it for a member whose camp already holds a full store. Not published.
    pub storehouse_anywhere: Option<sim_schema::StorageSaveState>,
}

impl BandSpoilage {
    /// The saves a chief or an AI may act on: lesson known, nothing declared, saving at least
    /// `min_saved` a turn.
    pub fn actionable(
        &self,
        min_saved: f32,
    ) -> impl Iterator<Item = &sim_schema::StorageSaveState> {
        self.storage_saves.iter().filter(move |save| {
            save.goods_saved <= 0.0
                && save.lesson_known
                && !save.declared
                && save.food_saved >= min_saved
        })
    }

    /// The goods-store row a chief or an AI may act on: lesson known, nothing declared, stopping at
    /// least `min_saved` carry weight of wear a turn.
    pub fn actionable_goods(&self, min_saved: f32) -> Option<&sim_schema::StorageSaveState> {
        self.storage_saves.iter().find(|save| {
            save.goods_saved > 0.0
                && save.lesson_known
                && !save.declared
                && save.goods_saved >= min_saved
        })
    }
}

fn total(per_class: &BTreeMap<String, f32>) -> f32 {
    per_class.values().sum()
}

/// **THE FORECAST** — see the module documentation.
///
/// `foodSaved` for a rung is the total spoil rate now less the same projection with that rung's
/// class held at its `shelf_life_turns`. **An approximation for a tile store** (the pit): its food
/// sits in the pit at the pit's life, which is not the larder's; treating its class as held in the
/// larder prices the same lengthening without modelling the deposit.
pub fn band_spoilage(scene: &SpoilScene<'_>) -> BandSpoilage {
    let walk = |held: &HeldPreservation| {
        spoilage::spoilage_ahead(
            scene.cohort.stores.food(),
            &scene.stores.food,
            scene.income,
            scene.chief_income,
            scene.need,
            scene.horizon,
            scene.keeping,
            held,
            &scene.stores.held,
            scene.chief_stops_at,
        )
    };
    let now = walk(scene.held);
    let held_stores = scene
        .keeping
        .preservation
        .iter()
        .filter(|entry| {
            let held_at_or_above =
                |held: crate::intensification::RungId| scene.ladder.at_or_above(held, entry.rung);
            match scene.ladder.source_kind(entry.rung.branch) {
                Some(SourceKind::Band) => scene.band.is_some_and(|band| {
                    scene
                        .improvements
                        .bands()
                        .get(band, entry.rung.branch)
                        .is_some_and(|held| held_at_or_above(held.held_rung()))
                }),
                Some(SourceKind::Tile) => scene.at.is_some_and(|tile| {
                    scene
                        .improvements
                        .get(tile, entry.rung.branch)
                        .is_some_and(|held| held_at_or_above(held.held_rung()))
                }),
                _ => false,
            }
        })
        .map(|entry| sim_schema::HeldStoreState {
            rung: scene.ladder.rung(entry.rung).wire_key(),
            keeping: entry.class.clone(),
            shelf_life_turns: entry.shelf_life_turns,
        })
        .collect();
    let spoil_ahead = scene
        .keeping
        .classes
        .iter()
        .filter_map(|class| {
            now.get(&class.id)
                .map(|food| sim_schema::KeepingSpoilState {
                    keeping: class.id.clone(),
                    food: *food,
                })
        })
        .collect();
    let now_total = total(&now);
    let mut storage_saves = Vec::new();
    // Per rung, every class it preserves that the band does not already hold, raised together.
    let mut rung_held: BTreeMap<String, HeldPreservation> = BTreeMap::new();
    for entry in &scene.keeping.preservation {
        let holds = |lives: &HeldPreservation| {
            lives
                .life_of(&entry.class)
                .is_some_and(|life| life >= entry.shelf_life_turns)
        };
        if holds(scene.held) || holds(&scene.stores.held) {
            continue;
        }
        let rung = scene.ladder.rung(entry.rung);
        rung_held
            .entry(rung.wire_key())
            .or_insert_with(|| scene.held.clone())
            .raise(&entry.class, entry.shelf_life_turns);
        let mut with = scene.held.clone();
        with.raise(&entry.class, entry.shelf_life_turns);
        let food_saved = (now_total - total(&walk(&with))).max(0.0);
        let declared = match scene.ladder.source_kind(entry.rung.branch) {
            Some(SourceKind::Band) => scene.band.is_some_and(|band| {
                scene.allocation.has_build(&BuildSource::Band {
                    band,
                    branch: entry.rung.branch,
                })
            }),
            Some(SourceKind::Tile) => scene.at.is_some_and(|tile| {
                scene.allocation.has_build(&BuildSource::Tile {
                    tile,
                    branch: entry.rung.branch,
                })
            }),
            _ => false,
        };
        let (material_id, material_needed) = rung
            .build_materials()
            .next()
            .map(|(id, amount)| (id.to_string(), amount))
            .unwrap_or_default();
        let material_on_hand = if material_id.is_empty() {
            0.0
        } else {
            scene
                .ladder
                .on_hand_for_want(&scene.cohort.stores, &material_id, true)
        };
        storage_saves.push(sim_schema::StorageSaveState {
            rung: rung.wire_key(),
            keeping: entry.class.clone(),
            food_saved,
            lesson_known: rung
                .unlock_discovery_id()
                .is_none_or(|id| (scene.knows)(id)),
            declared,
            material_id,
            material_needed,
            material_on_hand,
            tile_kept: scene.ladder.source_kind(entry.rung.branch) == Some(SourceKind::Tile),
            goods_saved: 0.0,
            build_work: rung.build_cost(RUNG_COST_UNSCALED).unwrap_or_default(),
            upkeep_work: rung.upkeep_demand(crate::band_improvement::BAND_KEEPING_LOAD),
        });
    }
    let mut storehouse_goods = Vec::new();
    let mut storehouse_anywhere = None;
    if let Some((row, goods, held_here)) = storehouse_save(scene) {
        if !held_here {
            storage_saves.push(row.clone());
            storehouse_goods = goods;
        }
        storehouse_anywhere = Some(row);
    }
    let rung_food_saved = rung_held
        .into_iter()
        .map(|(rung, with)| (rung, (now_total - total(&walk(&with))).max(0.0)))
        .collect();
    BandSpoilage {
        spoil_ahead,
        storage_saves,
        storage_build_min_saved: scene.build_min_saved,
        storehouse_build_min_saved: scene.storehouse_min_saved,
        held_stores,
        rung_food_saved,
        storehouse_goods,
        storehouse_anywhere,
    }
}

/// **THE STOREHOUSE ROW** (#1077): the goods store the band does not yet hold on its tile, priced in
/// the carry weight a turn one of its own would stop the weather wearing out of the band's spare goods
/// (`goodsSaved`), after the shelter it already has. `None` for a band with nothing wearing or one that
/// stands nowhere; the flag is `true` when the tile already holds the rung (no row is published then).
fn storehouse_save(
    scene: &SpoilScene<'_>,
) -> Option<(sim_schema::StorageSaveState, Vec<String>, bool)> {
    let store = scene
        .keeping
        .fixed_stores
        .iter()
        .find(|store| store.holds == crate::demographics_config::StoreHolds::Goods)?;
    let rung = scene.ladder.rung(store.rung);
    let tile = scene.at?;
    let held_here = scene
        .improvements
        .get(tile, store.rung.branch)
        .is_some_and(|held| scene.ladder.at_or_above(held.held_rung(), store.rung));
    let sheltered = crate::weathering::goods_a_new_store_would_shelter(
        scene.weather,
        store.capacity,
        scene.shelter,
    );
    let goods_saved: f32 = sheltered.iter().map(|(_, saved)| saved).sum();
    if goods_saved <= 0.0 {
        return None;
    }
    let (material_id, material_needed) = rung
        .build_materials()
        .next()
        .map(|(id, amount)| (id.to_string(), amount))
        .unwrap_or_default();
    let material_on_hand = if material_id.is_empty() {
        0.0
    } else {
        scene
            .ladder
            .on_hand_for_want(&scene.cohort.stores, &material_id, true)
    };
    let names = sheltered
        .iter()
        .map(|(good, _)| good_display_name(scene.shelter.equipment, good))
        .collect();
    let row = sim_schema::StorageSaveState {
        rung: rung.wire_key(),
        keeping: String::new(),
        food_saved: 0.0,
        lesson_known: rung
            .unlock_discovery_id()
            .is_none_or(|id| (scene.knows)(id)),
        declared: scene.allocation.has_build(&BuildSource::Tile {
            tile,
            branch: store.rung.branch,
        }),
        material_id,
        material_needed,
        material_on_hand,
        tile_kept: true,
        goods_saved,
        build_work: rung.build_cost(RUNG_COST_UNSCALED).unwrap_or_default(),
        upkeep_work: rung.upkeep_demand(crate::tile_improvement::TILE_KEEPING_LOAD),
    };
    Some((row, names, held_here))
}

/// **WHAT A READOUT CALLS A GOOD**, lower case: an equipment item's own display name, else the
/// material id with its underscores read as spaces (the materials roster carries no display label).
fn good_display_name(equipment: &crate::equipment_config::EquipmentConfig, good: &str) -> String {
    match equipment.item(good) {
        Some(item) => item.display_name.to_lowercase(),
        None => good.replace('_', " "),
    }
}

/// **EVERYTHING ONE BAND'S SPOILAGE READS**, off the world — shared by the capture (which publishes
/// it) and the chief's storage pass (which acts on it), so the two cannot read different numbers.
pub struct BandSpoilInputs<'a> {
    pub cohort: &'a PopulationCohort,
    pub allocation: &'a LaborAllocation,
    pub band: Option<BandId>,
    pub at: Option<UVec2>,
    pub demographics: &'a crate::demographics_config::DemographicsConfig,
    pub fauna: &'a FaunaConfig,
    pub flora: &'a crate::flora_config::FloraConfig,
    pub labor: &'a crate::labor_config::LaborConfig,
    pub herds: &'a crate::fauna::HerdRegistry,
    pub forage: &'a crate::forage::ForageRegistry,
    /// The flora basket realised on the tile of a patch.
    pub composition: &'a dyn Fn(UVec2) -> Option<Vec<crate::flora_config::FloraShare>>,
    pub ladder: &'a LadderConfig,
    pub improvements: &'a TileImprovementRegistry,
    pub held: &'a HeldPreservation,
    pub stores: &'a crate::fixed_store::ReachableStores,
    /// Whether the band has a leader (a chief-owned order is run only by a band that does).
    pub has_leader: bool,
    /// What the weather did to the band's goods this turn, by good.
    pub weather: &'a BTreeMap<String, crate::weathering::WeatherLine>,
    /// What the shelter order reads to price one good.
    pub shelter: &'a crate::weathering::ShelterTerms<'a>,
    pub knows: &'a dyn Fn(u32) -> bool,
}

/// **ONE BAND'S SPOILAGE AND ITS STORAGE SAVES** — [`income_by_class`] then [`band_spoilage`].
pub fn band_spoilage_of(inputs: &BandSpoilInputs<'_>) -> BandSpoilage {
    let keeping = &inputs.demographics.keeping;
    let sources = IncomeSources {
        keeping,
        fauna: inputs.fauna,
        herd_species: &|id| inputs.herds.find(id).map(|herd| herd.species.clone()),
        patch_shares: &|tile, take| {
            let (Some(patch), Some(composition)) =
                (inputs.forage.patch(tile), (inputs.composition)(tile))
            else {
                return Vec::new();
            };
            let mix = crate::forage::patch_food_mix(
                patch,
                &composition,
                inputs.flora,
                &inputs.labor.forage,
                take,
                crate::scalar::scalar_one(),
                keeping,
            );
            let sum = mix.total().to_f32();
            if sum <= 0.0 {
                return Vec::new();
            }
            mix.lots()
                .into_iter()
                .map(|(class, lot)| (class, lot.amount.to_f32() / sum))
                .collect()
        },
    };
    let income = income_by_class(inputs.allocation, &sources);
    // The rows the chief lists are the only ones he stops at the target.
    let chief_income = income_by_class_where(inputs.allocation, &sources, |row| {
        inputs.allocation.row_order(&row.target).is_some()
    });
    let cohort = inputs.cohort;
    let need = crate::systems::food_demand(
        cohort.children,
        cohort.working + cohort.fed_party_workers,
        cohort.elders,
        &inputs.demographics.consumption,
    )
    .to_f32();
    band_spoilage(&SpoilScene {
        cohort,
        allocation: inputs.allocation,
        band: inputs.band,
        at: inputs.at,
        keeping,
        ladder: inputs.ladder,
        improvements: inputs.improvements,
        held: inputs.held,
        stores: inputs.stores,
        income: &income,
        chief_income: &chief_income,
        chief_stops_at: (inputs.has_leader
            && inputs.allocation.chief_owns(crate::keep_on_hand::FOOD_KIND))
        .then(|| inputs.allocation.order_for(crate::keep_on_hand::FOOD_KIND))
        .flatten()
        .map(|order| order.target as f32 * need),
        need,
        build_min_saved: inputs.labor.band_orders.storage_build_min_saved,
        storehouse_min_saved: inputs.labor.band_orders.storehouse_build_min_saved,
        weather: inputs.weather,
        shelter: inputs.shelter,
        horizon: inputs.labor.yield_average_horizon_turns,
        knows: inputs.knows,
    })
}
