//! **THE STORAGE PIT IS ITS BAND'S SECOND LARDER** (#709,
//! `docs/plan_civilization_steps.md` -> "The storage pit is its band's second larder").
//!
//! A tile improvement on a `food_stores`-style branch whose held rung has a `keeping.fixed_stores`
//! entry is a **store**: it holds food as the same aged lots a larder holds ([`FoodMix`]) and it has
//! one **owner**, the band whose crew placed it. A store is not a supply-network node and nothing
//! pools into it: only its owner puts food in and takes food out, and only while the owner stands
//! within `supply_network_config.reach_tiles` of it.
//!
//! # The three systems, in the Population stage
//!
//! | system | when | what |
//! |---|---|---|
//! | [`draw_from_stores`] | before `simulate_population` | the lots this turn's meal will eat - chosen across the larder and the owner's stores in reach by least shelf life left where each is kept - move out of the stores into the larder, keeping their ages |
//! | [`rot_store_contents`] | beside `rot_band_larders` | every store's lots age; a lot at its in-store shelf life rots whole; a store that is no longer one loses its contents |
//! | [`deposit_into_stores`] | after `advance_labor_allocation` | owners are settled (a gone owner clears; the next crewing band adopts), then the larder lots of a stored class that entered the larder THIS turn move into the owner's stores in reach, up to each store's room |
//!
//! "THIS turn" is the larder clock: a lot enters a larder with `stored == JUST_STORED` and the rot pass
//! (which runs before the labor pass lands the turn's takes) advances every older lot, so at deposit
//! time `stored == 0` selects exactly what landed after the rot - takes, landed packs - and never the
//! opening reserve or earlier delivered food (a delivery lands before the meal, and the rot pass then ages
//! it).
//!
//! Store rot is the store's own: it goes on no band's `foodSpoiled`, it does not teach storage, and
//! the ledger carries the moves as `foodIntoStore` / `foodFromStore`.

use bevy::ecs::system::SystemParam;
use bevy::prelude::{Entity, Query, Res, ResMut, UVec2, With, Without};
use std::collections::{BTreeMap, BTreeSet};

use crate::components::{
    BandId, Expedition, FoodMix, LaborAllocation, LaborTarget, PopulationCohort, ResidentBand,
    Tile, JUST_STORED,
};
use crate::demographics_config::{DemographicsConfigHandle, KeepingConfig, StoreHolds, StoreSpec};
use crate::intensification::{BranchId, LadderConfig, LadderConfigHandle};
use crate::ladder_ids::RungId;
use crate::orders::FactionId;
use crate::resources::{SimulationConfig, TileRegistry};
use crate::scalar::{scalar_from_f32, scalar_zero, Scalar};
use crate::spoilage::{HeldPreservation, PreservationScene};
use crate::supply_network_config::SupplyNetworkConfigHandle;
use crate::tile_improvement::{StoreOwner, TileImprovementRegistry};
use crate::writing::{FactionBooks, StoreKey};

/// **THE GRANARIES ON EACH PEOPLE'S BOOKS** (#712): every fixed store of the people whose held rung
/// is at or above `books_from_rung` on its branch, owned or not, in reach or not. A storage pit
/// sits below the rung and is never on the books. Keyed `(x, y, branch)`, the key
/// [`FactionBooks`] names a store by.
pub fn granaries_on_the_books(
    improvements: &TileImprovementRegistry,
    keeping: &KeepingConfig,
    ladder: &LadderConfig,
    books_from_rung: RungId,
) -> BTreeMap<FactionId, BTreeSet<StoreKey>> {
    let mut on_books: BTreeMap<FactionId, BTreeSet<StoreKey>> = BTreeMap::new();
    for improvement in improvements.iter() {
        let held = improvement.held_rung();
        if keeping.store_spec(ladder, held).is_none() || !ladder.at_or_above(held, books_from_rung)
        {
            continue;
        }
        on_books.entry(improvement.faction).or_default().insert((
            improvement.tile.x,
            improvement.tile.y,
            improvement.branch,
        ));
    }
    on_books
}

/// **HOW AN IMPROVEMENT STANDS AS A STORE** (#1077).
///
/// - **Standing**: it holds a store rung. It takes new goods, shelters its owner's and serves.
/// - **Falling**: it once held one and has slipped below the branch's lowest store rung without
///   reaching its base. **It keeps what it holds until it has fully fallen in** - its position above
///   the base of that rung - and then all of it is lost. It takes nothing new and shelters nothing,
///   its food keeps the in-store life of the rung whose span it still stands in (the lowest store
///   rung's), and its owner in reach may still draw from it.
///
/// `None` is not a store, or one that has fully fallen in.
#[derive(Debug, Clone)]
pub struct StoreView {
    /// The store rung that sets the capacity and the lives: the highest held, or the lowest while
    /// falling.
    pub spec: StoreSpec,
    /// `false` while it is falling in.
    pub standing: bool,
}

/// **THE LOWEST STORE RUNG ON `improvement`'s BRANCH** - the rung whose base is where a falling
/// store has fully fallen in.
fn lowest_store_rung(
    keeping: &KeepingConfig,
    ladder: &LadderConfig,
    branch: BranchId,
) -> Option<RungId> {
    keeping
        .fixed_stores
        .iter()
        .filter(|store| store.rung.branch == branch)
        .filter_map(|store| Some((ladder.rung_by_id(store.rung)?.order, store.rung)))
        .min_by_key(|(order, _)| *order)
        .map(|(_, rung)| rung)
}

/// **THE STORE `improvement` IS RIGHT NOW** ([`StoreView`]).
pub fn store_view(
    keeping: &KeepingConfig,
    ladder: &LadderConfig,
    improvement: &crate::tile_improvement::TileImprovement,
) -> Option<StoreView> {
    if let Some(spec) = keeping.store_spec(ladder, improvement.held_rung()) {
        return Some(StoreView {
            spec,
            standing: true,
        });
    }
    let lowest = lowest_store_rung(keeping, ladder, improvement.branch)?;
    let once_a_store = improvement
        .peak_rung
        .is_some_and(|peak| ladder.at_or_above(peak, lowest));
    let (base, _) = crate::tile_improvement::tile_rung_span(lowest, ladder);
    if !once_a_store || improvement.position() <= base {
        return None;
    }
    keeping.store_spec(ladder, lowest).map(|spec| StoreView {
        spec,
        standing: false,
    })
}

/// **THE MOST TURNS A LOSS COUNTDOWN IS WALKED** - a rung with no decay never loses its contents.
const MAX_COUNTDOWN_TURNS: u32 = 10_000;

/// **TURNS UNTIL A STORE LOSES EVERYTHING IT HOLDS** (#1077), counted from the first unkept turn:
/// the neglect grace still to run, then the decay down through each rung's own span (a granary
/// bleeds its own span first, each rung at its own decay) to the base of the lowest store rung -
/// the turn [`rot_store_contents`] finds it fully fallen in. It is walked on a copy of the
/// improvement through the same decay step the real one takes ([`advance_tile_improvements`]
/// `upkeep_decay` and the rung edges), at the shortfall it stands at now, so the figure counts down
/// by one a turn to the real loss. `None` while the keeping covers the demand, when the store is
/// empty, is not one, or has fully fallen in, and when no rung on the way declares a decay.
///
/// [`advance_tile_improvements`]: crate::tile_improvement::advance_tile_improvements
pub fn turns_until_lost(
    keeping: &KeepingConfig,
    ladder: &LadderConfig,
    improvement: &crate::tile_improvement::TileImprovement,
) -> Option<u32> {
    if improvement.contents.is_empty() && !improvement.holds_goods() {
        return None;
    }
    store_view(keeping, ladder, improvement)?;
    let basis = improvement
        .upkeep_demanded
        .unwrap_or(crate::intensification::NO_UPKEEP_DEMAND);
    let supplied = improvement.upkeep_supplied;
    let none = std::collections::BTreeMap::new();
    if !crate::intensification::keeping_is_short(basis, supplied, &none, &none) {
        return None;
    }
    let fraction =
        crate::intensification::keeping_shortfall_fraction(basis, supplied, &none, &none);
    turns_to_fall(ladder, improvement, fraction, |walked| {
        store_view(keeping, ladder, walked).is_none()
    })
}

/// **HOW MUCH OF ITS LIFE A FALLING-IN STORE HAS LEFT**, `0..=1`, measured by **position**, not by
/// turns spent: the turns the store would last from where it stands, wholly unkept and past its neglect
/// grace, over the turns the same walk lasts from whole at the rung its fall began from
/// (`TileImprovement::fell_from`, else its peak rung). Both walks are made at the whole bill unpaid, so
/// the shortfall it really has cancels out, and a store kept for a turn and abandoned again reads where
/// it stood instead of starting over. One measure for a granary that falls through its own rung and
/// then the pit's, where `buildFraction` runs down twice. It reads `1` for a whole store and falls
/// monotonically to `0` as the store is lost. `None` wherever [`turns_until_lost`] is `None` (kept,
/// empty, not a store).
pub fn store_life_left(
    keeping: &KeepingConfig,
    ladder: &LadderConfig,
    improvement: &crate::tile_improvement::TileImprovement,
) -> Option<f32> {
    turns_until_lost(keeping, ladder, improvement)?;
    let basis = improvement.keeping_basis(ladder);
    if basis <= crate::intensification::NO_UPKEEP_DEMAND {
        return None;
    }
    let none = std::collections::BTreeMap::new();
    let unpaid = crate::intensification::keeping_shortfall_fraction(
        basis,
        crate::intensification::NO_UPKEEP_DEMAND,
        &none,
        &none,
    );
    let walk = |start: &crate::tile_improvement::TileImprovement| {
        let mut walked = start.clone();
        walked.neglect_turns =
            u16::try_from(ladder.rung(walked.at_risk_rung()).upkeep_grace_turns())
                .unwrap_or(u16::MAX);
        turns_to_fall(ladder, &walked, unpaid, |fallen| {
            store_view(keeping, ladder, fallen).is_none()
        })
    };
    let remaining = walk(improvement)?;
    let origin = improvement
        .fell_from
        .or(improvement.peak_rung)
        .unwrap_or(improvement.held_rung());
    let (base, width) = crate::tile_improvement::tile_rung_span(origin, ladder);
    let mut whole = improvement.clone();
    whole.set_position(base + width, ladder);
    let lasts = walk(&whole)?;
    (lasts > NO_TURNS).then(|| (remaining as f32 / lasts as f32).clamp(0.0, 1.0))
}

/// No turns: a store that falls in at once has no life to measure.
const NO_TURNS: u32 = 0;

/// **THE TURNS A KEPT IMPROVEMENT WOULD LAST IF NOBODY LOOKED AFTER IT FROM NOW** (#1077): the same
/// walk [`turns_until_lost`] makes - the neglect grace still to run, then the decay through each rung's
/// own span - at the whole bill unpaid, until the improvement has fully fallen in (a store: no longer
/// a store; any other: back to the branch's root rung). `None` for one that owes no keeping, or that
/// never falls (no rung on the way declares a decay).
pub fn turns_if_unkept(
    keeping: &KeepingConfig,
    ladder: &LadderConfig,
    improvement: &crate::tile_improvement::TileImprovement,
) -> Option<u32> {
    let basis = improvement.keeping_basis(ladder);
    if basis <= crate::intensification::NO_UPKEEP_DEMAND {
        return None;
    }
    let none = std::collections::BTreeMap::new();
    let fraction = crate::intensification::keeping_shortfall_fraction(
        basis,
        crate::intensification::NO_UPKEEP_DEMAND,
        &none,
        &none,
    );
    let root = ladder
        .root_of(improvement.branch)
        .map(|root| root.rung_id());
    turns_to_fall(ladder, improvement, fraction, |walked| {
        if store_view(keeping, ladder, walked).is_some() {
            return false;
        }
        // A store that has fully fallen in is lost; anything else is lost at the root rung.
        lowest_store_rung(keeping, ladder, walked.branch).is_some()
            || Some(walked.held_rung()) == root
    })
}

/// Walk `improvement` forward one turn at a time through the decay step the real one takes, at the
/// bill's unpaid `fraction`, and return the turn `fallen` first holds.
fn turns_to_fall(
    ladder: &LadderConfig,
    improvement: &crate::tile_improvement::TileImprovement,
    fraction: f32,
    fallen: impl Fn(&crate::tile_improvement::TileImprovement) -> bool,
) -> Option<u32> {
    let mut walked = improvement.clone();
    for turn in 1..=MAX_COUNTDOWN_TURNS {
        walked.neglect_turns = walked.neglect_turns.saturating_add(1);
        let decay = ladder
            .rung(walked.at_risk_rung())
            .upkeep_decay(fraction, walked.neglect_turns);
        if decay > crate::intensification::NO_UPKEEP_DECAY {
            let was = walked.position();
            walked.set_position(was - decay, ladder);
            let mut edges = crate::intensification::rung_decay_edges(
                ladder,
                walked.branch,
                was,
                walked.position(),
                |rung| crate::tile_improvement::tile_rung_span(rung.rung_id(), ladder),
            );
            crate::intensification::settle_achieved_losses(
                ladder,
                &mut edges,
                &mut walked.peak_rung,
            );
        }
        if fallen(&walked) {
            return Some(turn);
        }
    }
    None
}

/// **ONE STORE A BAND OWNS AND CAN REACH**, with what its held rung makes of it.
#[derive(Debug, Clone)]
pub struct StoreSite {
    pub tile: UVec2,
    pub branch: BranchId,
    /// Hex steps from the band to the store.
    pub distance: u32,
    pub spec: StoreSpec,
    /// `false` while the store is falling in ([`StoreView`]): the owner may draw from it and
    /// nothing else.
    pub standing: bool,
}

/// **THE STORES `band` MAY USE WITHIN REACH OF `at`**, own first then a city's, each nearest first
/// (ties in tile order, row-major, then branch). A store belongs to the band whose id is its `owner`
/// AND whose people are the improvement's `faction`; an improvement holding no fixed-store rung is
/// not a store.
///
/// **A ward uses every city store** (#865): a store owned by another ward of its city, standing
/// within `reach_tiles` of that owner ward, comes after the ward's own, ordered by distance from `at`.
/// A band outside a city uses only what it owns. Every reach reader (the meal's draw, the deposit,
/// the runway, the `storeInReach` flag) goes through here, so they cannot disagree.
pub fn owned_stores_in_reach(
    scene: &PreservationScene,
    band: BandId,
    faction: FactionId,
    at: UVec2,
) -> Vec<StoreSite> {
    let (width, wrap) = scene.grid;
    let city = scene.cities.and_then(|cities| cities.city_of(band));
    let mut sites: Vec<(bool, StoreSite)> = scene
        .improvements
        .iter()
        .filter(|improvement| improvement.faction == faction)
        .filter_map(|improvement| {
            let owner = improvement.owner_band()?;
            let (shared, from) = if owner == band {
                (false, at)
            } else {
                let city = city?;
                let owner_at = city.ward_tiles.get(&owner).copied()?;
                if !city.wards.contains(&owner) {
                    return None;
                }
                (true, owner_at)
            };
            let view = store_view(scene.keeping, scene.ladder, improvement)?;
            let from_owner =
                crate::grid_utils::hex_distance_wrapped(from, improvement.tile, width, wrap);
            if from_owner > scene.reach_tiles {
                return None;
            }
            let distance =
                crate::grid_utils::hex_distance_wrapped(at, improvement.tile, width, wrap);
            Some((
                shared,
                StoreSite {
                    tile: improvement.tile,
                    branch: improvement.branch,
                    distance,
                    spec: view.spec,
                    standing: view.standing,
                },
            ))
        })
        .collect();
    // The registry iterates row-major, so a stable sort leaves ties in tile order.
    sites.sort_by_key(|(shared, site)| (*shared, site.distance));
    sites.into_iter().map(|(_, site)| site).collect()
}

/// **THE FOOD A BAND CAN REACH IN ITS OWN STORES** - every lot, and the in-store shelf life of each
/// class as a [`HeldPreservation`] (the longest any reachable store gives it). What the runway and
/// the fertility reserve count beside the larder.
#[derive(Debug, Clone, Default)]
pub struct ReachableStores {
    pub food: FoodMix,
    pub held: HeldPreservation,
}

impl ReachableStores {
    /// Nothing reachable.
    pub fn none() -> Self {
        Self::default()
    }

    /// The reachable food, every class and age.
    pub fn total(&self) -> Scalar {
        self.food.total()
    }
}

/// **THE STORES EACH OF `bands` OWNS AND CAN REACH**, as `(x, y, branch)` keys - the source of the
/// published `storeInReach` flag. Each `(band, faction, position)` goes through
/// [`owned_stores_in_reach`], the one reach rule the meal, the deposit and the runway read, so the
/// flag and the meal cannot disagree.
pub fn stores_in_reach_of(
    scene: &PreservationScene,
    bands: impl IntoIterator<Item = (BandId, FactionId, UVec2)>,
) -> BTreeSet<(u32, u32, BranchId)> {
    let mut reached = BTreeSet::new();
    for (band, faction, at) in bands {
        for site in owned_stores_in_reach(scene, band, faction, at) {
            reached.insert((site.tile.x, site.tile.y, site.branch));
        }
    }
    reached
}

/// **[`ReachableStores`] for one band** - `band`/`at` absent (a party, a hand-built row) reach
/// nothing. The one helper the runway and the fertility reserve both call.
///
/// **A ward READS a head-count share of the city's stores**, not the whole granary: every ward's
/// chief counts the same granary otherwise and every food order undershoots (#865). The meal still
/// DRAWS from the whole, in `BandId` order ([`draw_from_stores`]).
pub fn reachable_stores(
    scene: &PreservationScene,
    band: Option<BandId>,
    faction: FactionId,
    at: Option<UVec2>,
) -> ReachableStores {
    let (Some(band), Some(at)) = (band, at) else {
        return ReachableStores::none();
    };
    let mut reachable = ReachableStores::none();
    for site in owned_stores_in_reach(scene, band, faction, at) {
        let Some(improvement) = scene.improvements.get(site.tile, site.branch) else {
            continue;
        };
        reachable.food.merge(&improvement.contents);
        for (class, life) in &site.spec.lives {
            reachable.held.raise(class, *life);
        }
    }
    if let Some(city) = scene.cities.and_then(|cities| cities.city_of(band)) {
        let share = city.share_of(band);
        if share < 1.0 {
            let total = reachable.food.total();
            reachable.food = reachable
                .food
                .proportional(total * scalar_from_f32(share as f32));
        }
    }
    reachable
}

/// **THE FOOD `band` CAN REACH IN ITS OWN STORES**, in units: [`reachable_stores`]'s total. The one
/// reading the chief's food order adds to the larder.
pub fn reachable_food(
    scene: &PreservationScene,
    band: Option<BandId>,
    faction: FactionId,
    at: Option<UVec2>,
) -> f32 {
    reachable_stores(scene, band, faction, at).total().to_f32()
}

/// **[`reachable_food`] READ OFF THE WORLD** for the band on `entity`: `0` for an entity with no cohort
/// or band id, or a world missing a resource the lookup reads (a hand-built world reaches no store).
pub fn reachable_food_in_world(world: &bevy::prelude::World, entity: Entity) -> f32 {
    let (Some(cohort), Some(band)) = (
        world.get::<PopulationCohort>(entity),
        world.get::<BandId>(entity).copied(),
    ) else {
        return 0.0;
    };
    let (Some(demographics), Some(ladder), Some(supply), Some(improvements), Some(registry)) = (
        world.get_resource::<DemographicsConfigHandle>(),
        world.get_resource::<LadderConfigHandle>(),
        world.get_resource::<SupplyNetworkConfigHandle>(),
        world.get_resource::<TileImprovementRegistry>(),
        world.get_resource::<TileRegistry>(),
    ) else {
        return 0.0;
    };
    let Some(at) = world
        .get::<Tile>(cohort.current_tile)
        .map(|tile| tile.position)
    else {
        return 0.0;
    };
    let wrap = world
        .get_resource::<SimulationConfig>()
        .is_some_and(|config| config.map_topology.wrap_horizontal);
    let demographics = demographics.get();
    let scene = PreservationScene {
        keeping: &demographics.keeping,
        ladder: &ladder.get(),
        improvements,
        reach_tiles: supply.get().reach_tiles,
        grid: (registry.width, wrap),
        cities: world.get_resource::<crate::city::CityRegistry>(),
    };
    reachable_food(&scene, Some(band), cohort.faction, Some(at))
}

/// **EVERY STORE THE BAND ON `entity` CAN USE**, standing or falling, read off the world
/// ([`owned_stores_in_reach`]); empty for a world missing a resource the lookup reads. The goods
/// systems' one reach reading (#1077).
pub fn store_sites_in_world(world: &bevy::prelude::World, entity: Entity) -> Vec<StoreSite> {
    let (Some(cohort), Some(band)) = (
        world.get::<PopulationCohort>(entity),
        world.get::<BandId>(entity).copied(),
    ) else {
        return Vec::new();
    };
    let (Some(demographics), Some(ladder), Some(supply), Some(improvements), Some(registry)) = (
        world.get_resource::<DemographicsConfigHandle>(),
        world.get_resource::<LadderConfigHandle>(),
        world.get_resource::<SupplyNetworkConfigHandle>(),
        world.get_resource::<TileImprovementRegistry>(),
        world.get_resource::<TileRegistry>(),
    ) else {
        return Vec::new();
    };
    let Some(at) = world
        .get::<Tile>(cohort.current_tile)
        .map(|tile| tile.position)
    else {
        return Vec::new();
    };
    let wrap = world
        .get_resource::<SimulationConfig>()
        .is_some_and(|config| config.map_topology.wrap_horizontal);
    let demographics = demographics.get();
    let scene = PreservationScene {
        keeping: &demographics.keeping,
        ladder: &ladder.get(),
        improvements,
        reach_tiles: supply.get().reach_tiles,
        grid: (registry.width, wrap),
        cities: world.get_resource::<crate::city::CityRegistry>(),
    };
    owned_stores_in_reach(&scene, band, cohort.faction, at)
}

/// **A STORE NOBODY WITH RIGHTS IS NEAR, OR A TRIBE'S** (#1077 stage 2): one a short band may fetch
/// goods from before any neighbour is asked. `held` is what it holds, per good, in units (food under
/// `FOOD`, a material under its id, an item under its id).
#[derive(Debug, Clone)]
pub struct OpenStore {
    pub tile: UVec2,
    pub branch: BranchId,
    pub faction: FactionId,
    /// The owning tribe when the store serves that tribe's members alone; `None` serves every band of
    /// `faction`.
    pub tribe: Option<crate::tribe::TribeId>,
    pub held: BTreeMap<String, f32>,
}

/// **WHAT A STORE HOLDS, per good, in units**: food under `FOOD`, a material under its id, an item
/// under its id. A good it holds none of is absent.
pub fn held_units(improvement: &crate::tile_improvement::TileImprovement) -> BTreeMap<String, f32> {
    let mut held: BTreeMap<String, f32> = BTreeMap::new();
    let food = improvement.contents.total().to_f32();
    if food > 0.0 {
        held.insert(crate::components::FOOD.to_string(), food);
    }
    for (material, _) in improvement.goods_materials.materials() {
        let amount = improvement
            .goods_materials
            .material_total(material)
            .to_f32();
        if amount > 0.0 {
            held.insert(material.to_string(), amount);
        }
    }
    for (item, _) in improvement.goods_items.batches() {
        let units = improvement.goods_items.count_of(item);
        if units > 0 {
            held.insert(item.to_string(), units as f32);
        }
    }
    held
}

/// **A TRIBE'S STANDING STORE, AS ITS MEMBERS FILL IT** (#1077 stage 2): empty or not, one that still
/// takes goods. `room` is the capacity left, in food units (a food store) or carry weight (a goods
/// store); `goals` the most of each good the store takes (`TileImprovement::store_goals`).
#[derive(Debug, Clone)]
pub struct TribeStoreSite {
    pub tile: UVec2,
    pub branch: BranchId,
    pub faction: FactionId,
    pub tribe: crate::tribe::TribeId,
    pub members: Vec<BandId>,
    pub spec: crate::demographics_config::StoreSpec,
    pub goals: BTreeMap<String, u32>,
    pub held: BTreeMap<String, f32>,
    pub room: f32,
}

/// The room one unit of food takes in a store: a food unit is one unit of room.
pub const FOOD_UNIT_ROOM: f32 = 1.0;

/// **THE ROOM A STORE OF `holds` MUST HAVE LEFT FOR A PUT-IN TO FIT**: units go in whole
/// (`logistics_pass::pack_fit`), so a store with a sliver of room under one unit takes nothing. Food
/// is one unit; a goods store, the lightest unit of load any good it could take weighs for `faction`'s
/// pack (a kit item, or the lightest material on the roster).
pub fn room_for_one_unit(
    world: &bevy::prelude::World,
    faction: FactionId,
    holds: crate::demographics_config::StoreHolds,
) -> f32 {
    use crate::demographics_config::StoreHolds;
    use crate::logistics::GoodGroup;
    match holds {
        StoreHolds::Food => FOOD_UNIT_ROOM,
        StoreHolds::Goods => {
            let carry = crate::dealings::pack_of(world, faction);
            let materials = world
                .get_resource::<crate::materials_config::MaterialsConfigHandle>()
                .map_or_else(crate::materials_config::MaterialsConfig::builtin, |h| {
                    h.get()
                });
            let kit = crate::logistics_pass::unit_load(GoodGroup::Kit, "", &carry, &materials);
            materials
                .materials()
                .map(|(id, _)| {
                    crate::logistics_pass::unit_load(GoodGroup::Material, id, &carry, &materials)
                })
                .fold(kit, f32::min)
        }
    }
}

/// **EVERY STANDING STORE OF A STANDING TRIBE**, in `(y, x, branch)` order. A falling store takes
/// nothing and is left out.
pub fn tribe_store_sites_in_world(world: &bevy::prelude::World) -> Vec<TribeStoreSite> {
    let (Some(demographics), Some(ladder), Some(improvements), Some(tribes)) = (
        world.get_resource::<DemographicsConfigHandle>(),
        world.get_resource::<LadderConfigHandle>(),
        world.get_resource::<TileImprovementRegistry>(),
        world.get_resource::<crate::tribe::TribeRegistry>(),
    ) else {
        return Vec::new();
    };
    let materials = world
        .get_resource::<crate::materials_config::MaterialsConfigHandle>()
        .map_or_else(crate::materials_config::MaterialsConfig::builtin, |h| {
            h.get()
        });
    let (demographics, ladder) = (demographics.get(), ladder.get());
    let mut sites = Vec::new();
    for improvement in improvements.iter() {
        let Some(tribe) = improvement
            .owner_tribe()
            .and_then(|id| tribes.get(id))
            .filter(|tribe| tribe.faction == improvement.faction)
        else {
            continue;
        };
        let Some(view) = store_view(&demographics.keeping, &ladder, improvement) else {
            continue;
        };
        if !view.standing {
            continue;
        }
        let used = match view.spec.holds {
            StoreHolds::Food => improvement.contents.total().to_f32(),
            StoreHolds::Goods => {
                let carry = crate::dealings::pack_of(world, improvement.faction);
                improvement.goods_weight(&carry, &materials).to_f32()
            }
        };
        sites.push(TribeStoreSite {
            tile: improvement.tile,
            branch: improvement.branch,
            faction: improvement.faction,
            tribe: tribe.id,
            members: tribe.members.iter().copied().collect(),
            goals: improvement.store_goals.clone(),
            held: held_units(improvement),
            room: (view.spec.capacity - used).max(0.0),
            spec: view.spec,
        });
    }
    sites.sort_by_key(|site| (site.tile.y, site.tile.x, site.branch));
    sites
}

/// **EVERY OPEN STORE IN THE WORLD**, in `(y, x, branch)` order, read off the world for the bands
/// `residents` (`(band, faction, camp)`).
///
/// A store that holds something is open when
/// - a tribe owns it, that tribe still stands and is of the store's people: it serves that tribe's
///   members alone, whoever is near; or
/// - nobody owns it (or its owner is gone, or its tribe has dissolved): it serves every band of its
///   people; or
/// - a band owns it and neither that band nor a ward of its city has a camp within
///   `reach_tiles` of the store.
///
/// A falling store is open as a standing one is; one that has fallen in is no store and holds nothing.
pub fn open_stores_in_world(
    world: &bevy::prelude::World,
    residents: &[(BandId, FactionId, UVec2)],
) -> Vec<OpenStore> {
    let (Some(demographics), Some(ladder), Some(supply), Some(improvements), Some(registry)) = (
        world.get_resource::<DemographicsConfigHandle>(),
        world.get_resource::<LadderConfigHandle>(),
        world.get_resource::<SupplyNetworkConfigHandle>(),
        world.get_resource::<TileImprovementRegistry>(),
        world.get_resource::<TileRegistry>(),
    ) else {
        return Vec::new();
    };
    let wrap = world
        .get_resource::<SimulationConfig>()
        .is_some_and(|config| config.map_topology.wrap_horizontal);
    let demographics = demographics.get();
    let ladder = ladder.get();
    let scene = PreservationScene {
        keeping: &demographics.keeping,
        ladder: &ladder,
        improvements,
        reach_tiles: supply.get().reach_tiles,
        grid: (registry.width, wrap),
        cities: world.get_resource::<crate::city::CityRegistry>(),
    };
    open_stores_over(
        &scene,
        world.get_resource::<crate::tribe::TribeRegistry>(),
        residents,
    )
}

/// **[`open_stores_in_world`] over a scene already in hand** (the capture reads it the same way).
pub fn open_stores_over(
    scene: &PreservationScene,
    tribes: Option<&crate::tribe::TribeRegistry>,
    residents: &[(BandId, FactionId, UVec2)],
) -> Vec<OpenStore> {
    let reach = scene.reach_tiles;
    let (width, wrap) = scene.grid;
    let near = |band_at: UVec2, tile: UVec2| {
        crate::grid_utils::hex_distance_wrapped(band_at, tile, width, wrap) <= reach
    };
    let mut open = Vec::new();
    for improvement in scene.improvements.iter() {
        if store_view(scene.keeping, scene.ladder, improvement).is_none() {
            continue;
        }
        let held = held_units(improvement);
        if held.is_empty() {
            continue;
        }
        let standing_tribe = improvement
            .owner_tribe()
            .and_then(|id| tribes?.get(id))
            .filter(|tribe| tribe.faction == improvement.faction)
            .map(|tribe| tribe.id);
        let tribe = if improvement.owner_tribe().is_some() {
            standing_tribe
        } else {
            None
        };
        let is_open = if tribe.is_some() {
            true
        } else if let Some(owner) = improvement.owner_band() {
            let owner_alive = residents
                .iter()
                .any(|(band, faction, _)| *band == owner && *faction == improvement.faction);
            let wards = scene.cities.and_then(|cities| cities.city_of(owner));
            !owner_alive
                || !residents.iter().any(|(band, faction, at)| {
                    *faction == improvement.faction
                        && (*band == owner || wards.is_some_and(|city| city.wards.contains(band)))
                        && near(*at, improvement.tile)
                })
        } else {
            true
        };
        if is_open {
            open.push(OpenStore {
                tile: improvement.tile,
                branch: improvement.branch,
                faction: improvement.faction,
                tribe,
                held,
            });
        }
    }
    open.sort_by_key(|store| (store.tile.y, store.tile.x, store.branch));
    open
}

/// **HOW FAR A STORE SERVES A BAND - the ONE answer** every reader of a store's reach asks. A tribe's
/// own store serves a member of that tribe at `tribe` (`SupplyNetworkConfig::tribe_store_reach`, the
/// reach two bands of a tribe link at); every other store (a band's own, a city ward's, one a
/// non-member or a walked-away owner's people use) serves at `band` (`reach_tiles`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StoreReach {
    /// `supply_network_config.reach_tiles`.
    pub band: u32,
    /// The tribe-store reach for a member of the owning tribe.
    pub tribe: u32,
}

impl StoreReach {
    /// The two reaches off the supply config.
    pub fn of(supply: &crate::supply_network_config::SupplyNetworkConfig) -> Self {
        Self {
            band: supply.reach_tiles,
            tribe: supply.tribe_store_reach(),
        }
    }

    /// The reach of a store: the tribe's for one a standing tribe owns (`tribe_owned`), else the band's.
    /// Whether the band asking is a member is the caller's own check.
    pub fn serving(&self, tribe_owned: bool) -> u32 {
        if tribe_owned {
            self.tribe
        } else {
            self.band
        }
    }
}

/// **MAY the band at `at` (band `band`, people `faction`) FETCH FROM `store`**: of the store's
/// people, its camp within reach of the store, and a member of the store's tribe where a tribe owns it.
pub fn may_fetch_from(
    world: &bevy::prelude::World,
    store: &OpenStore,
    band: BandId,
    faction: FactionId,
    at: UVec2,
) -> Option<u32> {
    let width = world.get_resource::<TileRegistry>()?.width;
    let wrap = world
        .get_resource::<SimulationConfig>()
        .is_some_and(|config| config.map_topology.wrap_horizontal);
    let reach = StoreReach::of(&world.get_resource::<SupplyNetworkConfigHandle>()?.get());
    may_fetch_over(
        world.get_resource::<crate::tribe::TribeRegistry>(),
        reach,
        (width, wrap),
        store,
        band,
        faction,
        at,
    )
}

/// **[`may_fetch_from`] over the figures already in hand**: the distance to the store when the band
/// may fetch from it.
pub fn may_fetch_over(
    tribes: Option<&crate::tribe::TribeRegistry>,
    reach: StoreReach,
    grid: (u32, bool),
    store: &OpenStore,
    band: BandId,
    faction: FactionId,
    at: UVec2,
) -> Option<u32> {
    if faction != store.faction {
        return None;
    }
    if let Some(tribe) = store.tribe {
        let member = tribes
            .and_then(|tribes| tribes.get(tribe))
            .is_some_and(|tribe| tribe.members.contains(&band));
        if !member {
            return None;
        }
    }
    let distance = crate::grid_utils::hex_distance_wrapped(at, store.tile, grid.0, grid.1);
    (distance <= reach.serving(store.tribe.is_some())).then_some(distance)
}

/// **THE OPEN STORES `band` MAY FETCH FROM, NEAREST FIRST** (distance, then tile row, then column): each
/// store [`may_fetch_over`] accepts, with its distance. The one list the capture publishes as
/// `openStores` and the fetch commands read, so a store listed is a store a fetch accepts.
pub fn fetchable_over<'a>(
    stores: &'a [OpenStore],
    tribes: Option<&crate::tribe::TribeRegistry>,
    reach: StoreReach,
    grid: (u32, bool),
    band: BandId,
    faction: FactionId,
    at: UVec2,
) -> Vec<(u32, &'a OpenStore)> {
    let mut found: Vec<(u32, &OpenStore)> = stores
        .iter()
        .filter_map(|store| {
            may_fetch_over(tribes, reach, grid, store, band, faction, at)
                .map(|distance| (distance, store))
        })
        .collect();
    found.sort_by_key(|(distance, store)| (*distance, store.tile.y, store.tile.x));
    found
}

/// **THE RESOURCES A STORE LOOKUP READS**, bundled so a system with a full parameter list can carry
/// them as one. Every one is optional: a hand-built world may lack any, and then no band reaches a
/// store.
#[derive(SystemParam)]
pub struct StoreContext<'w> {
    improvements: Option<Res<'w, TileImprovementRegistry>>,
    supply: Option<Res<'w, SupplyNetworkConfigHandle>>,
    tile_registry: Option<Res<'w, TileRegistry>>,
    sim_config: Option<Res<'w, SimulationConfig>>,
    ladder: Option<Res<'w, LadderConfigHandle>>,
    cities: Option<Res<'w, crate::city::CityRegistry>>,
}

impl StoreContext<'_> {
    /// The ladder, if the world has one.
    pub fn ladder(&self) -> Option<std::sync::Arc<LadderConfig>> {
        self.ladder.as_ref().map(|handle| handle.get())
    }

    /// Run `f` over a [`PreservationScene`] built from the bundle, or return `None` when a resource is
    /// missing.
    pub fn with_scene<R>(
        &self,
        keeping: &KeepingConfig,
        f: impl FnOnce(&PreservationScene) -> R,
    ) -> Option<R> {
        let ladder = self.ladder()?;
        let supply = self.supply.as_ref()?.get();
        let scene = PreservationScene {
            keeping,
            ladder: &ladder,
            improvements: self.improvements.as_deref()?,
            reach_tiles: supply.reach_tiles,
            grid: (
                self.tile_registry.as_deref()?.width,
                self.sim_config
                    .as_deref()
                    .is_some_and(|config| config.map_topology.wrap_horizontal),
            ),
            cities: self.cities.as_deref(),
        };
        Some(f(&scene))
    }
}

/// The scene over a registry the caller holds (possibly mutably, dropped before it mutates).
fn scene_over<'a>(
    keeping: &'a KeepingConfig,
    ladder: &'a LadderConfig,
    improvements: &'a TileImprovementRegistry,
    reach_tiles: u32,
    grid: (u32, bool),
    cities: Option<&'a crate::city::CityRegistry>,
) -> PreservationScene<'a> {
    PreservationScene {
        keeping,
        ladder,
        improvements,
        reach_tiles,
        grid,
        cities,
    }
}

/// The resources the three systems resolve the same way.
struct StoreWorld {
    reach_tiles: u32,
    grid: (u32, bool),
}

fn store_world(
    supply: Option<&SupplyNetworkConfigHandle>,
    tile_registry: Option<&TileRegistry>,
    sim_config: Option<&SimulationConfig>,
) -> Option<StoreWorld> {
    Some(StoreWorld {
        reach_tiles: supply?.get().reach_tiles,
        grid: (
            tile_registry?.width,
            sim_config.is_some_and(|config| config.map_topology.wrap_horizontal),
        ),
    })
}

/// **DRAW - before the meal, the lots the meal will eat are moved out of the stores they sit in.**
/// Across the band's larder and the stores it owns within reach, the food eaten this turn is chosen
/// by least shelf life LEFT where it is kept ([`crate::spoilage::plan_meal`]: the larder's life for a
/// larder lot, the store's in-store life for a store lot, less the lot's age), and the store-held
/// lots among them move into the larder keeping their ages, so the meal
/// (`simulate_population`, which eats by the same key) eats exactly them, in full. Nothing else
/// leaves a store: no store food is moved out to make room, and a store lot that is not eaten stays.
/// Also resets the turn's `into`/`from` ledger terms.
#[allow(clippy::too_many_arguments)] // a Bevy system: one parameter per resource it reads
pub fn draw_from_stores(
    demographics: Res<DemographicsConfigHandle>,
    ladder: Option<Res<LadderConfigHandle>>,
    supply: Option<Res<SupplyNetworkConfigHandle>>,
    tile_registry: Option<Res<TileRegistry>>,
    sim_config: Option<Res<SimulationConfig>>,
    cities: Option<Res<crate::city::CityRegistry>>,
    improvements: Option<ResMut<TileImprovementRegistry>>,
    mut books: Option<ResMut<FactionBooks>>,
    tiles: Query<&Tile>,
    parties: Query<(&PopulationCohort, &Expedition), Without<ResidentBand>>,
    mut cohorts: Query<(Entity, &mut PopulationCohort, Option<&BandId>), With<ResidentBand>>,
) {
    for (_, mut cohort, _) in cohorts.iter_mut() {
        cohort.last_food_into_store = 0.0;
        cohort.last_food_from_store = 0.0;
    }
    let (Some(ladder), Some(mut improvements)) = (ladder, improvements) else {
        return;
    };
    let Some(world) = store_world(
        supply.as_deref(),
        tile_registry.as_deref(),
        sim_config.as_deref(),
    ) else {
        return;
    };
    let config = demographics.get();
    let ladder = ladder.get();
    let party_working = crate::systems::stationed_party_workers(&parties);
    for (entity, mut cohort, band_id) in cohorts.iter_mut() {
        let (Some(band_id), Ok(tile)) = (band_id, tiles.get(cohort.current_tile)) else {
            continue;
        };
        let (sites, held) = {
            let scene = scene_over(
                &config.keeping,
                &ladder,
                &improvements,
                world.reach_tiles,
                world.grid,
                cities.as_deref(),
            );
            (
                owned_stores_in_reach(&scene, *band_id, cohort.faction, tile.position),
                scene.held_by(Some(*band_id)),
            )
        };
        // Every lot the meal may eat, each with the time it has left where it sits.
        let mut lots =
            crate::spoilage::meal_lots(cohort.stores.food(), None, &config.keeping, &held);
        let mut in_stores = scalar_zero();
        for (index, site) in sites.iter().enumerate() {
            let Some(improvement) = improvements.get(site.tile, site.branch) else {
                continue;
            };
            for (class, lot) in improvement.contents.lots() {
                // A class the store does not hold cannot be in it (the rot pass clears it).
                let Some(life) = site.spec.life_of(&class) else {
                    continue;
                };
                in_stores += lot.amount;
                lots.push(crate::spoilage::MealLot {
                    source: Some(index),
                    left: life - lot.age as f32,
                    class,
                    lot,
                });
            }
        }
        if in_stores <= scalar_zero() {
            continue;
        }
        // The same demand the meal is measured against (`meal_and_births`): the opening brackets
        // and the parties the band feeds. The meal eats `min(demand, what the larder then holds)`.
        let demand = crate::systems::food_demand(
            cohort.children,
            cohort.working + party_working.get(&entity).copied().unwrap_or_default(),
            cohort.elders,
            &config.consumption,
        );
        let meal = std::cmp::min(
            demand,
            cohort.stores.get(crate::components::FOOD) + in_stores,
        );
        let mut drawn = scalar_zero();
        for (meal_lot, part) in crate::spoilage::plan_meal(lots, meal, &config.keeping.eat_order())
        {
            let Some(index) = meal_lot.source else {
                continue;
            };
            let site = &sites[index];
            let Some(improvement) = improvements.get_mut(site.tile, site.branch) else {
                continue;
            };
            let taken = improvement.contents.take_exact_lot(
                &meal_lot.class,
                meal_lot.lot.age,
                meal_lot.lot.stored,
                part,
            );
            drawn += taken.total();
            if taken.total() > scalar_zero() {
                if let Some(books) = books.as_deref_mut() {
                    books.touch((site.tile.x, site.tile.y, site.branch));
                }
            }
            cohort.stores.add_food_mix(&taken);
        }
        cohort.last_food_from_store = drawn.to_f32();
    }
}

/// **ROT IN STORES - once a turn, beside the larder rot.** Every store's lots age a turn and a lot
/// reaching its class's in-store shelf life rots whole. A class the store does not hold cannot be in
/// it and is lost, and everything that went counts in `spoiled_this_turn`.
///
/// **A STORE KEEPS WHAT IT HOLDS UNTIL IT HAS FULLY FALLEN IN** (#1077, [`store_view`]): an unkept
/// improvement that slips below its branch's lowest store rung still holds its food and goods while
/// its position stands above that rung's base, its food aging at the in-store life of the rung whose
/// span it stands in, and loses ALL of them the turn it reaches the base. The loss is the owner's
/// feed line, naming the store and roughly what went. A full pit left unkept loses its food on turn
/// `grace + meter / decay` (3 + 20 at the opening rates).
#[allow(clippy::too_many_arguments)] // a Bevy system: one parameter per resource it reads
pub fn rot_store_contents(
    demographics: Res<DemographicsConfigHandle>,
    ladder: Option<Res<LadderConfigHandle>>,
    improvements: Option<ResMut<TileImprovementRegistry>>,
    expedition: Option<Res<crate::expedition_config::ExpeditionConfigHandle>>,
    materials: Option<Res<crate::materials_config::MaterialsConfigHandle>>,
    mut event_log: Option<ResMut<crate::resources::CommandEventLog>>,
    tick: Option<Res<crate::resources::SimulationTick>>,
) {
    let (Some(ladder), Some(mut improvements)) = (ladder, improvements) else {
        return;
    };
    let config = demographics.get();
    let ladder = ladder.get();
    let carry = expedition.map(|handle| handle.get().carry.clone());
    let materials = materials.map(|handle| handle.get());
    for improvement in improvements.iter_mut() {
        improvement.spoiled_this_turn = crate::tile_improvement::NO_FOOD_SPOILED;
        if improvement.contents.is_empty() && !improvement.holds_goods() {
            continue;
        }
        let Some(view) = store_view(&config.keeping, &ladder, improvement) else {
            // Fully fallen in (or never a store): everything in it is lost.
            let food = improvement.contents.total().to_f32();
            let goods = match (&carry, &materials) {
                (Some(carry), Some(materials)) => {
                    improvement.goods_weight(carry, materials).to_f32()
                }
                _ => 0.0,
            };
            improvement.spoiled_this_turn += food;
            improvement.contents = FoodMix::default();
            improvement.goods_materials = crate::components::LocalStore::new();
            improvement.goods_items = crate::components::BandEquipment::default();
            if let (Some(log), true) = (event_log.as_deref_mut(), food > 0.0 || goods > 0.0) {
                announce_store_lost(
                    log,
                    tick.as_deref().map_or(0, |tick| tick.0),
                    &ladder,
                    improvement,
                    food,
                    goods,
                );
            }
            continue;
        };
        let spec = view.spec;
        let lost = improvement
            .contents
            .retaining(|class| !spec.holds(class))
            .total();
        improvement.contents = improvement.contents.retaining(|class| spec.holds(class));
        let rotted = improvement
            .contents
            .age_and_expire(|class| spec.life_of(class));
        improvement.spoiled_this_turn += (lost + rotted).to_f32();
    }
}

/// **THE FEED LINE FOR A STORE THAT HAS FULLY FALLEN IN**, to its people, naming the store and
/// roughly what was lost (food in units, goods in carry weight).
fn announce_store_lost(
    log: &mut crate::resources::CommandEventLog,
    tick: u64,
    ladder: &LadderConfig,
    improvement: &crate::tile_improvement::TileImprovement,
    food: f32,
    goods: f32,
) {
    let (x, y) = (improvement.tile.x, improvement.tile.y);
    let label = lowest_store_label(ladder, improvement.branch);
    let kind = ladder
        .root_of(improvement.branch)
        .and_then(|root| ladder.above_rung(root))
        .and_then(|rung| rung.feed_channel_kind())
        .unwrap_or(crate::resources::CommandEventKind::Extraction);
    let band_token = improvement
        .owner_band()
        .map_or(String::new(), |band| format!(" band={}", band.0));
    let entry = crate::resources::CommandEventEntry::new(
        tick,
        kind,
        improvement.faction,
        format!(
            "The {label} at ({x}, {y}) has fallen in - {food:.0} food and {goods:.0} of goods in \
             it are lost"
        ),
        Some(format!(
            "status=store_lost x={x} y={y} food={food:.2} goods={goods:.2}{band_token}"
        )),
    );
    log.push(match improvement.owner_band() {
        Some(band) => entry.with_band(band),
        None => entry,
    });
}

/// The lowercase label of a branch's first built rung (the store a lost line names).
fn lowest_store_label(ladder: &LadderConfig, branch: BranchId) -> String {
    ladder
        .root_of(branch)
        .and_then(|root| ladder.above_rung(root))
        .map_or_else(|| "store".to_string(), |rung| rung.label.to_lowercase())
}

/// The bands the deposit pass walks: the larder it moves out of, the id that names its stores, and the
/// labor rows that say who crews a store.
type DepositBands<'w, 's> = Query<
    'w,
    's,
    (
        &'static mut PopulationCohort,
        Option<&'static BandId>,
        Option<&'static LaborAllocation>,
    ),
    With<ResidentBand>,
>;

/// **SETTLE OWNERS, THEN DEPOSIT.** Owners first: a store's owner is invalid when no resident band
/// with that id exists or that band is not of the improvement's people, and is cleared; an unowned
/// store is adopted by the lowest `BandId` of its people with a `tile` labor row crewing it. Then
/// each band moves the larder lots that entered it this turn, of a class the store holds, into the
/// stores it owns in reach, nearest first, up to each store's room; the rest stays in the larder.
#[allow(clippy::too_many_arguments)] // a Bevy system: one parameter per resource it reads
pub fn deposit_into_stores(
    demographics: Res<DemographicsConfigHandle>,
    ladder: Option<Res<LadderConfigHandle>>,
    supply: Option<Res<SupplyNetworkConfigHandle>>,
    tile_registry: Option<Res<TileRegistry>>,
    sim_config: Option<Res<SimulationConfig>>,
    cities: Option<Res<crate::city::CityRegistry>>,
    tribes: Option<Res<crate::tribe::TribeRegistry>>,
    improvements: Option<ResMut<TileImprovementRegistry>>,
    mut books: Option<ResMut<FactionBooks>>,
    tiles: Query<&Tile>,
    mut cohorts: DepositBands,
) {
    let (Some(ladder), Some(mut improvements)) = (ladder, improvements) else {
        return;
    };
    let Some(world) = store_world(
        supply.as_deref(),
        tile_registry.as_deref(),
        sim_config.as_deref(),
    ) else {
        return;
    };
    let config = demographics.get();
    let ladder = ladder.get();

    // --- owners -------------------------------------------------------------------------------
    let bands: BTreeMap<BandId, FactionId> = cohorts
        .iter()
        .filter_map(|(cohort, id, _)| id.map(|id| (*id, cohort.faction)))
        .collect();
    let crews: BTreeSet<(BandId, u32, u32, BranchId)> = cohorts
        .iter()
        .filter_map(|(_, id, allocation)| Some((*id?, allocation?)))
        .flat_map(|(id, allocation)| {
            allocation
                .assignments
                .iter()
                .filter(|row| row.workers > 0)
                .filter_map(move |row| match &row.target {
                    LaborTarget::Tile { tile, branch } => Some((id, tile.y, tile.x, *branch)),
                    _ => None,
                })
        })
        .collect();
    for improvement in improvements.iter_mut() {
        if store_view(&config.keeping, &ladder, improvement).is_none() {
            continue;
        }
        // A band owner that is gone, or of another people, is no owner; so is a tribe that is
        // gone (a dissolved tribe's store opens to its people) or of another people.
        let valid = match improvement.owner {
            Some(StoreOwner::Band(owner)) => bands.get(&owner) == Some(&improvement.faction),
            Some(StoreOwner::Tribe(id)) => tribes
                .as_deref()
                .and_then(|registry| registry.get(id))
                .is_some_and(|tribe| tribe.faction == improvement.faction),
            None => true,
        };
        if !valid {
            improvement.set_owner(None);
        }
        if improvement.owner.is_none() {
            let adopted = bands
                .iter()
                .filter(|(_, faction)| **faction == improvement.faction)
                .map(|(id, _)| *id)
                .find(|id| {
                    crews.contains(&(
                        *id,
                        improvement.tile.y,
                        improvement.tile.x,
                        improvement.branch,
                    ))
                })
                .map(StoreOwner::Band);
            improvement.set_owner(adopted);
        }
    }

    // --- deposits -----------------------------------------------------------------------------
    for (mut cohort, band_id, _) in cohorts.iter_mut() {
        let (Some(band_id), Ok(tile)) = (band_id, tiles.get(cohort.current_tile)) else {
            continue;
        };
        let sites = owned_stores_in_reach(
            &scene_over(
                &config.keeping,
                &ladder,
                &improvements,
                world.reach_tiles,
                world.grid,
                cities.as_deref(),
            ),
            *band_id,
            cohort.faction,
            tile.position,
        );
        let mut deposited = scalar_zero();
        let mut miscounted = scalar_zero();
        for site in sites.into_iter().filter(|site| site.standing) {
            let Some(improvement) = improvements.get_mut(site.tile, site.branch) else {
                continue;
            };
            let room = scalar_from_f32(site.spec.capacity) - improvement.contents.total();
            if room <= scalar_zero() {
                continue;
            }
            let moved = cohort.stores.take_food_lots_where(
                |class, lot| lot.stored == JUST_STORED && site.spec.holds(class),
                room,
            );
            if moved.total() <= scalar_zero() {
                continue;
            }
            let key: StoreKey = (site.tile.x, site.tile.y, site.branch);
            // **THE BOOKS MISCOUNT WHAT GOES INTO A GRANARY ON THEM** (#712): the store receives
            // the rest, a storage pit's deposit never loses, and the loss is the band's own
            // `foodMiscounted` term (the larder gave up all of `moved`).
            let moved_total = moved.total();
            let arrived = match books.as_deref_mut() {
                Some(books) => {
                    books.touch(key);
                    if books.is_on_books(cohort.faction, key) {
                        let kept = scalar_from_f32(1.0 - books.miscount_fraction(cohort.faction));
                        moved.proportional(moved_total * kept)
                    } else {
                        moved
                    }
                }
                None => moved,
            };
            deposited += arrived.total();
            miscounted += moved_total - arrived.total();
            improvement.contents.merge(&arrived);
        }
        cohort.last_food_into_store += deposited.to_f32();
        cohort.last_food_miscounted += miscounted.to_f32();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::demographics_config::StoreHolds;

    /// **A GOODS STORE'S ONE UNIT OF ROOM** is the lightest unit of load any good it could take weighs:
    /// positive, and no heavier than any material or a kit item; food's is one food unit.
    #[test]
    fn a_goods_stores_whole_unit_of_room_is_the_lightest_load() {
        let app = crate::build_test_app();
        let faction = FactionId(0);
        let goods = room_for_one_unit(&app.world, faction, StoreHolds::Goods);
        assert!(goods > 0.0, "a goods unit weighs something: {goods}");
        let materials = crate::materials_config::MaterialsConfig::builtin();
        for (id, _) in materials.materials() {
            let weight = crate::carry::material_weight(&materials, id).to_f32();
            assert!(goods <= weight, "{id} weighs {weight}, under {goods}");
        }
        assert_eq!(
            room_for_one_unit(&app.world, faction, StoreHolds::Food),
            FOOD_UNIT_ROOM
        );
    }
}
