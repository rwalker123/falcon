//! **THE STORAGE BRANCHES** (#708, `.claude/rules/core_sim/intensification.md` -> "The band kind",
//! `campaign.md` -> "Food spoils by keeping class"): a drying rack a BAND holds at its camp and a
//! storage pit a people digs on a TILE. What each buys is a shelf life - `demographics_config.json`
//! `keeping.preservation`: the rack through the one `spoilage::band_shelf_life` seam, the pit as the
//! life of the food INSIDE it (#709: the pit is its owner band's second larder, see `fixed_stores.rs`).
//!
//! Three halves, each driven through the real systems against the SHIPPED config:
//!
//! - **the payoff**: the larder rot (`rot_band_larders`) on a band holding a rack, a pit in reach,
//!   and every near miss (out of reach, another people's, half built);
//! - **the lifecycle**: the rack is gated on `storage`, eats its wood as the meter climbs, is kept by
//!   a crew and decays back to `carried` unkept; the pit is placed and kept by a tile crew;
//! - **the identity of a band improvement**: a split leaves it on the parent and a save
//!   carries it.

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::{Entity, With};

use core_sim::fixed_store::rot_store_contents;
use core_sim::spoilage::{
    band_shelf_life, base_shelf_life, rot_band_larders, rots_in_transit, HeldPreservation,
    STORAGE_DISCOVERY_ID,
};
use core_sim::{
    band_rung_span, build_test_app, scalar_from_f32, scalar_one, scalar_zero, simulate_population,
    tile_rung_span, BandEquipment, BandId, BranchId, BuildJob, BuildSource,
    DemographicsConfigHandle, DiscoveryProgressLedger, EquipmentConfig, FactionId, GenerationId,
    LaborAllocation, LaborTarget, LadderConfigHandle, LocalStore, MoraleCause, PopulationCohort,
    ResidentBand, RungId, SimulationConfig, SimulationTick, SnapshotHistory, Tile,
    TileImprovementRegistry, TileRegistry, ViewerFaction,
};

// ---------------------------------------------------------------------------------------------
// The payoff: a band's shelf life, through the real larder rot
// ---------------------------------------------------------------------------------------------

const BAND: u64 = 31;
/// A faction no opening band belongs to, so the ledger reads are this fixture's alone.
const FACTION: FactionId = FactionId(77);
/// A larder far past what a turn's meal eats, so the lot is certain to be left to age.
const SURPLUS: f32 = 100_000.0;
/// A dry tile on the harness map for the camp.
const CAMP: (u32, u32) = (17, 24);
const BAND_SIZE: u32 = 30;
const CREW: f32 = 6.0;
/// The share of a lot that has to be gone for the lot to count as rotted (the meal eats a sliver).
const MOST_OF_THE_LOT: f32 = SURPLUS / 2.0;

fn camp_stores() -> BranchId {
    BranchId::new("camp_stores")
}
fn drying_rack() -> RungId {
    RungId::new(camp_stores(), "drying_rack")
}
fn food_stores() -> BranchId {
    BranchId::new("food_stores")
}
fn storage_pit() -> RungId {
    RungId::new(food_stores(), "storage_pit")
}

fn spawn_band(app: &mut App) -> Entity {
    let camp = app
        .world
        .resource::<TileRegistry>()
        .index(CAMP.0, CAMP.1)
        .expect("the harness map carries the camp tile");
    app.world
        .spawn((
            ResidentBand,
            BandId(BAND),
            BandEquipment::start_stocked_for(&EquipmentConfig::for_a_stocked_fixture(), CREW),
            PopulationCohort {
                home: camp,
                current_tile: camp,
                size: BAND_SIZE,
                children: scalar_zero(),
                working: scalar_from_f32(CREW),
                elders: scalar_zero(),
                stores: LocalStore::new(),
                morale: scalar_one(),
                last_food_consumption: 0.0,
                last_food_need: 0.0,
                fed_party_workers: Default::default(),
                last_food_spoiled: 0.0,
                last_food_into_store: 0.0,
                last_food_miscounted: 0.0,
                last_food_from_store: 0.0,
                last_food_kept: 0.0,
                last_turn_food_transfers: Default::default(),
                last_turn_fodder_transfers: Default::default(),
                last_turn_transfer_crossings: Vec::new(),
                last_morale_delta: scalar_zero(),
                last_morale_cause: MoraleCause::None,
                last_morale_contributions: Default::default(),
                last_fertility_factors: Default::default(),
                last_breeding: Default::default(),
                discontent_fraction: scalar_zero(),
                grievance: scalar_zero(),
                last_emigrated: 0,
                last_immigrated: 0,
                age_turns: 0,
                generation: 0 as GenerationId,
                faction: FACTION,
                knowledge: Vec::new(),
                founding_lines: core_sim::FoundingLines::founded(
                    core_sim::BandId(0),
                    core_sim::MIN_BAND_LINES,
                ),
                belief_anchor: None,
                last_belief_relay_hops: 0,
                predators_kept_off: 0,
                last_cohesion: Default::default(),
                pending_war_shock: Default::default(),
                last_camp_battle: None,
                wounds: Default::default(),
                last_leadership: Default::default(),
            },
        ))
        .id()
}

fn rot_world() -> (App, Entity) {
    let mut app = build_test_app();
    app.update();
    let band = spawn_band(&mut app);
    (app, band)
}

/// Complete the rack the band holds: the meter at the top of the rung.
fn hold_the_rack(app: &mut App, band: BandId) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = band_rung_span(drying_rack(), &ladder);
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .bands_mut()
        .place(band, camp_stores(), &ladder)
        .set_position(base + width, &ladder);
}

/// Dig a pit on `tile` for `faction`, `fraction` of the way up its rung (`1.0` is a finished pit).
fn dig_a_pit(app: &mut App, tile: UVec2, faction: FactionId, fraction: f32) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = tile_rung_span(storage_pit(), &ladder);
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .place(tile, food_stores(), faction, &ladder)
        .set_position(base + width * fraction, &ladder);
}

fn camp() -> UVec2 {
    UVec2::new(CAMP.0, CAMP.1)
}

/// Seat one lot of `class` at `age` as the band's whole larder, run one turn's meal then rot - the
/// Population chain's order - and say how much of the lot rotted.
fn rotted_of_a_lot(app: &mut App, band: Entity, class: &str, age: u32) -> f32 {
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.stores = LocalStore::new();
        cohort
            .stores
            .add_food_aged(class, scalar_from_f32(SURPLUS), age);
    }
    app.world.resource_mut::<SimulationTick>().0 += 1;
    app.world.run_system_once(simulate_population);
    app.world.run_system_once(rot_band_larders);
    app.world
        .get::<PopulationCohort>(band)
        .unwrap()
        .last_food_spoiled
}

fn shelf_of(app: &App, class: &str) -> u32 {
    app.world
        .resource::<DemographicsConfigHandle>()
        .get()
        .keeping
        .shelf_life(class)
        .expect("the shipped table keeps the class") as u32
}

/// The shelf life a preservation names for `class`, off the shipped table.
fn preserved_shelf(app: &App, rung: RungId, class: &str) -> u32 {
    app.world
        .resource::<DemographicsConfigHandle>()
        .get()
        .keeping
        .preservation
        .iter()
        .find(|entry| entry.rung == rung && entry.class == class)
        .expect("the shipped table preserves this class on this rung")
        .shelf_life_turns as u32
}

/// **A DRYING RACK KEEPS A CLASS TO ITS OWN LIFE.** Without one a lot of the class rots when it reaches its
/// base shelf life; with one it survives past that and rots at the rack's. Each arm is read on both
/// sides of its boundary, so a rack that did nothing - or that kept meat for ever - fails.
fn the_rack_keeps_a_lot_of(class: &str) {
    let (mut app, band) = rot_world();
    let base = shelf_of(&app, class);
    let racked = preserved_shelf(&app, drying_rack(), class);
    assert!(racked > base, "fixture: the rack lengthens {class}");

    assert!(
        rotted_of_a_lot(&mut app, band, class, base - 1) > MOST_OF_THE_LOT,
        "without a rack a {class} lot rots when its age reaches {base}"
    );
    assert_eq!(
        rotted_of_a_lot(&mut app, band, class, base - 2),
        0.0,
        "control: one turn younger it keeps"
    );

    hold_the_rack(&mut app, BandId(BAND));
    assert_eq!(
        rotted_of_a_lot(&mut app, band, class, base - 1),
        0.0,
        "with a rack the lot that would have rotted at {base} keeps"
    );
    assert_eq!(
        rotted_of_a_lot(&mut app, band, class, racked - 2),
        0.0,
        "and keeps until the turn before the rack's life"
    );
    assert!(
        rotted_of_a_lot(&mut app, band, class, racked - 1) > MOST_OF_THE_LOT,
        "and rots when its age reaches the rack's {racked}"
    );
}

/// The rack dries meat.
#[test]
fn a_band_holding_a_drying_rack_keeps_a_flesh_lot_to_the_racks_life() {
    the_rack_keeps_a_lot_of("flesh");
}

/// **The rack dries greens too** (fruit, berries and leaves were dried on the same racks as meat).
#[test]
fn a_band_holding_a_drying_rack_keeps_a_greens_lot_to_the_racks_life() {
    the_rack_keeps_a_lot_of("fresh_plant");
}

/// **A HALF-BUILT RACK DRIES NOTHING** (`partial_credit: on_completion`).
#[test]
fn a_half_built_rack_preserves_nothing() {
    let (mut app, band) = rot_world();
    let base = shelf_of(&app, "flesh");
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (rack_base, width) = band_rung_span(drying_rack(), &ladder);
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .bands_mut()
        .place(BandId(BAND), camp_stores(), &ladder)
        .set_position(rack_base + width * 0.5, &ladder);
    assert!(
        rotted_of_a_lot(&mut app, band, "flesh", base - 1) > MOST_OF_THE_LOT,
        "a rack the builders have not finished keeps the base life"
    );
}

/// Seat one lot of `class` at `age` as the whole contents of the pit on `tile`, run the store rot
/// pass once and say how much of it rotted (`spoiled_this_turn`) - the pit's own shelf life, read
/// through the real system.
fn rotted_in_the_pit(app: &mut App, tile: UVec2, class: &str, age: u32) -> f32 {
    {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let pit = registry
            .get_mut(tile, food_stores())
            .expect("the fixture dug a pit here");
        pit.contents = core_sim::FoodMix::default();
        pit.contents.add_aged(class, scalar_from_f32(SURPLUS), age);
    }
    app.world.run_system_once(rot_store_contents);
    app.world
        .resource::<TileImprovementRegistry>()
        .get(tile, food_stores())
        .expect("the pit is still there")
        .spoiled_this_turn
}

/// **A BAND NO LONGER KEEPS ITS LARDER LONGER BY STANDING NEAR A PIT (#709); THE FOOD IN THE PIT
/// KEEPS THE PIT'S LIFE.** The band's larder rots dry food at the base life whatever pit stands
/// beside it (at the camp, at the edge of reach, anywhere), while a lot in the pit rots only when it
/// reaches the pit's life.
#[test]
fn a_band_near_a_pit_keeps_its_larder_to_the_base_life_and_food_in_the_pit_to_the_pit_life() {
    let (mut app, band) = rot_world();
    let (base, pitted) = (
        shelf_of(&app, "dry"),
        preserved_shelf(&app, storage_pit(), "dry"),
    );
    assert!(pitted > base, "fixture: the pit lengthens dry food");
    dig_a_pit(&mut app, camp(), FACTION, 1.0);
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .get_mut(camp(), food_stores())
        .expect("the pit")
        .owner = Some(core_sim::tile_improvement::StoreOwner::Band(BandId(BAND)));

    // The larder: the lot that reaches the base life rots even with the band's own finished pit
    // at its camp - with a control one turn younger that keeps.
    assert!(
        rotted_of_a_lot(&mut app, band, "dry", base - 1) > MOST_OF_THE_LOT,
        "a band beside its own pit keeps dry food in the LARDER only to {base}"
    );
    assert_eq!(
        rotted_of_a_lot(&mut app, band, "dry", base - 2),
        0.0,
        "control: one turn younger it keeps"
    );

    // The pit: the same food, inside it, survives the base life and rots at the pit's.
    assert_eq!(
        rotted_in_the_pit(&mut app, camp(), "dry", base - 1),
        0.0,
        "food in the pit outlives the base life"
    );
    assert_eq!(rotted_in_the_pit(&mut app, camp(), "dry", pitted - 2), 0.0);
    assert!(
        rotted_in_the_pit(&mut app, camp(), "dry", pitted - 1) > MOST_OF_THE_LOT,
        "and rots whole when its age reaches the pit's {pitted}"
    );
}

/// **A PIT HOLDS THE CLASSES ITS RUNG PRESERVES AND NO OTHER, AND A HALF-DUG PIT HOLDS NOTHING.**
#[test]
fn a_pit_holds_only_the_classes_it_preserves_and_only_once_dug() {
    let (mut app, _) = rot_world();
    dig_a_pit(&mut app, camp(), FACTION, 1.0);
    assert!(
        rotted_in_the_pit(&mut app, camp(), "flesh", 0) > MOST_OF_THE_LOT,
        "meat cannot be in a pit: the pit loses it"
    );
    assert_eq!(
        rotted_in_the_pit(&mut app, camp(), "dry", 0),
        0.0,
        "control: dry food stays"
    );

    let (mut app, _) = rot_world();
    dig_a_pit(&mut app, camp(), FACTION, 0.5);
    assert!(
        rotted_in_the_pit(&mut app, camp(), "dry", 0) > MOST_OF_THE_LOT,
        "a pit the diggers have not finished is not a store: what is in it is lost"
    );
}

/// **A STORE LENGTHENS THE CLASSES IT NAMES AND NO OTHER.** With a rack held, the rack keeps flesh
/// (and greens, `a_band_holding_a_drying_rack_keeps_a_greens_lot_to_the_racks_life`) and not dry
/// food, and a pit near the band lengthens nothing in the larder.
#[test]
fn a_store_leaves_every_other_class_at_its_base_life() {
    let (mut app, band) = rot_world();
    hold_the_rack(&mut app, BandId(BAND));
    dig_a_pit(&mut app, camp(), FACTION, 1.0);

    let flesh = preserved_shelf(&app, drying_rack(), "flesh");
    assert_eq!(
        rotted_of_a_lot(&mut app, band, "flesh", flesh - 2),
        0.0,
        "control: the rack keeps flesh"
    );
    let dry_base = shelf_of(&app, "dry");
    assert!(
        rotted_of_a_lot(&mut app, band, "dry", dry_base - 1) > MOST_OF_THE_LOT,
        "neither a rack nor a pit keeps grain in the larder"
    );

    // And the pit alone leaves flesh at its base.
    let (mut app, band) = rot_world();
    dig_a_pit(&mut app, camp(), FACTION, 1.0);
    let flesh_base = shelf_of(&app, "flesh");
    assert!(
        rotted_of_a_lot(&mut app, band, "flesh", flesh_base - 1) > MOST_OF_THE_LOT,
        "a pit does not keep meat"
    );
}

/// **A CARAVAN PACK ON THE WALK IS AWAY FROM THE RACK.** The band's shelf life is the rack's, and
/// the transit rot - which takes no preservation at all - still rots a flesh pack at its base life.
#[test]
fn a_caravan_packs_transit_rot_ignores_the_rack() {
    let (app, _) = rot_world();
    let config = app.world.resource::<DemographicsConfigHandle>().get();
    let keeping = &config.keeping;
    let base = shelf_of(&app, "flesh");
    let racked = preserved_shelf(&app, drying_rack(), "flesh");

    let mut held = HeldPreservation::none();
    held.raise("flesh", racked as f32);
    assert_eq!(
        band_shelf_life(keeping, &held, "flesh"),
        Some(racked as f32),
        "the band keeps flesh for the rack's life"
    );
    assert_eq!(
        base_shelf_life(keeping, "flesh"),
        Some(base as f32),
        "the base life is unmoved"
    );
    assert!(
        rots_in_transit("flesh", base, keeping),
        "a pack walking home for {base} turns rots, rack or no rack"
    );
    assert!(
        !rots_in_transit("flesh", base - 1, keeping),
        "control: one turn shorter it keeps"
    );
}

// ---------------------------------------------------------------------------------------------
// The lifecycle: a campaign band raising, keeping and losing the rack and the pit
// ---------------------------------------------------------------------------------------------

const MAP_SEED: u64 = 119_304_647;
/// Hands the fixture band puts on the builders and on the improvement's crew.
const BUILDERS: u32 = 5;
const CREW_HANDS: u32 = 2;
const ALL_HANDS: u32 = BUILDERS + CREW_HANDS;
/// The turn budget for any one phase of a scenario - far above what the fixture needs.
const TURN_BUDGET: usize = 60;
/// Wood in the store when the rack is raised: well over the rung's pile.
const WOOD_STOCK: f32 = 20.0;
const WOOD: &str = "wood";
/// Tolerance on a drawn pile, which is fixed-point.
const PILE_EPSILON: f32 = 1.0e-2;

fn campaign_world() -> App {
    let mut app = build_test_app();
    let mut config = app.world.resource::<SimulationConfig>().clone();
    config.map_preset_id = "earthlike".to_string();
    config.map_seed = MAP_SEED;
    app.world.insert_resource(config);
    app.update();
    app
}

/// The campaign's first resident band: entity, faction, `BandId` and the tile it stands on. The
/// viewer is pinned to its faction.
fn first_band(app: &mut App) -> (Entity, FactionId, BandId, UVec2) {
    let (entity, faction, band, tile) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &PopulationCohort, &BandId), With<ResidentBand>>();
        let (entity, cohort, band) = query
            .iter(&app.world)
            .next()
            .expect("the campaign spawns at least one resident band");
        (entity, cohort.faction, *band, cohort.current_tile)
    };
    let position = app
        .world
        .get::<Tile>(tile)
        .expect("a band stands on a real tile")
        .position;
    app.world.insert_resource(ViewerFaction(faction));
    (entity, faction, band, position)
}

fn rack_row(band: BandId) -> LaborTarget {
    LaborTarget::Band {
        band,
        branch: camp_stores(),
    }
}

fn pit_row(tile: UVec2) -> LaborTarget {
    LaborTarget::Tile {
        tile,
        branch: food_stores(),
    }
}

/// Teach the faction the rot-taught lesson both built rungs unlock on.
fn learn_storage(app: &mut App, faction: FactionId) {
    app.world
        .resource_mut::<DiscoveryProgressLedger>()
        .add_progress(faction, STORAGE_DISCOVERY_ID, scalar_one());
}

/// Put `units` of wood in the band's store, at the opening loadout's reading.
fn stock_wood(app: &mut App, band: Entity, units: f32) {
    let materials = core_sim::MaterialsConfig::builtin();
    let characteristics: std::collections::BTreeMap<String, f32> = materials
        .material(WOOD)
        .expect("the shipped roster carries wood")
        .characteristics
        .iter()
        .map(|axis| (axis.clone(), core_sim::OPENING_MATERIAL_READING))
        .collect();
    let key = materials
        .band_key(WOOD, &characteristics)
        .expect("the shipped roster rates wood");
    // Added beside the larder, never replacing it: a band with nothing to eat starves and sheds the
    // crews this scenario is about.
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
    cohort
        .stores
        .deposit_material(WOOD, key, scalar_from_f32(units), &characteristics);
}

fn wood_held(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .unwrap()
        .stores
        .material_total(WOOD)
        .to_f32()
}

/// Place the band's rack, stand the builders on the queue head and put the crew on the rack.
fn begin_the_rack(app: &mut App, entity: Entity, band: BandId) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .bands_mut()
        .place(band, camp_stores(), &ladder);
    let mut allocation = LaborAllocation::default();
    allocation.set_assignment(rack_row(band), CREW_HANDS, ALL_HANDS, None);
    allocation.declare_build(
        BuildSource::Band {
            band,
            branch: camp_stores(),
        },
        BuildJob::Climb(drying_rack()),
    );
    app.world.entity_mut(entity).insert(allocation);
    core_sim::seat_builders(&mut app.world, entity, BUILDERS);
}

/// Place a pit at `tile`, stand the builders on the queue head and put the tile crew on it.
fn begin_the_pit(app: &mut App, entity: Entity, faction: FactionId, tile: UVec2) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    app.world.resource_mut::<TileImprovementRegistry>().place(
        tile,
        food_stores(),
        faction,
        &ladder,
    );
    let mut allocation = LaborAllocation::default();
    allocation.set_assignment(pit_row(tile), CREW_HANDS, ALL_HANDS, None);
    allocation.declare_build(
        BuildSource::Tile {
            tile,
            branch: food_stores(),
        },
        BuildJob::Climb(storage_pit()),
    );
    app.world.entity_mut(entity).insert(allocation);
    core_sim::seat_builders(&mut app.world, entity, BUILDERS);
}

fn set_crew(app: &mut App, band: Entity, row: LaborTarget, hands: u32) {
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("the band has an allocation")
        .set_assignment(row, hands, ALL_HANDS, None);
}

fn rack_rung_held(app: &App, band: BandId) -> RungId {
    app.world
        .resource::<TileImprovementRegistry>()
        .bands()
        .get(band, camp_stores())
        .expect("the rack was placed")
        .held_rung()
}

fn pit_rung_held(app: &App, tile: UVec2) -> RungId {
    app.world
        .resource::<TileImprovementRegistry>()
        .get(tile, food_stores())
        .expect("the pit was placed")
        .held_rung()
}

/// Run turns until `done` holds, failing with `what` if the budget runs out first.
fn run_until(app: &mut App, what: &str, done: impl Fn(&App) -> bool) -> usize {
    for turn in 0..TURN_BUDGET {
        if done(app) {
            return turn;
        }
        app.update();
    }
    panic!("{what} did not happen within {TURN_BUDGET} turns");
}

/// **THE RACK IS GATED ON WHAT ROT TAUGHT, AND IT EATS ITS WOOD AS THE METER CLIMBS.** Without the
/// `storage` lesson the build banks nothing, draws no wood and says why; with it the rack is raised
/// and exactly the rung's pile has left the store.
#[test]
fn a_rack_waits_on_storage_and_then_eats_its_wood() {
    let mut app = campaign_world();
    // The wood this test counts lies spare in the open, and spare goods weather (#1077); the test is
    // about the build's draw, so the wood is made weatherproof here.
    core_sim::make_weatherproof(&mut app);
    let (entity, faction, band, _) = first_band(&mut app);
    begin_the_rack(&mut app, entity, band);
    stock_wood(&mut app, entity, WOOD_STOCK);

    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let pile = ladder
        .rung(drying_rack())
        .build
        .as_ref()
        .and_then(|build| build.materials.get(WOOD))
        .copied()
        .expect("the rack's build declares a pile of wood");

    for _ in 0..4 {
        app.update();
    }
    assert_eq!(
        rack_rung_held(&app, band),
        RungId::new(camp_stores(), "carried"),
        "without the lesson the rack is not raised"
    );
    assert_eq!(
        app.world
            .resource::<TileImprovementRegistry>()
            .bands()
            .get(band, camp_stores())
            .unwrap()
            .position(),
        0.0,
        "nothing is banked toward it"
    );
    assert!(
        (wood_held(&app, entity) - WOOD_STOCK).abs() < PILE_EPSILON,
        "and no wood is drawn: {}",
        wood_held(&app, entity)
    );

    learn_storage(&mut app, faction);
    run_until(&mut app, "the rack going up", |app| {
        rack_rung_held(app, band) == drying_rack()
    });
    assert!(
        (wood_held(&app, entity) - (WOOD_STOCK - pile)).abs() < PILE_EPSILON,
        "the climb drew the rung's pile of {pile} and nothing else: {} left of {WOOD_STOCK}",
        wood_held(&app, entity)
    );
    assert!(
        app.world
            .get::<LaborAllocation>(entity)
            .unwrap()
            .builds
            .is_empty(),
        "the entry retires at its destination"
    );
}

/// **A KEPT RACK HOLDS; AN UNKEPT ONE DECAYS BACK TO `carried` AFTER ITS GRACE.**
#[test]
fn an_unkept_rack_decays_to_carried_after_its_grace_and_a_kept_one_holds() {
    let mut app = campaign_world();
    let (entity, faction, band, _) = first_band(&mut app);
    begin_the_rack(&mut app, entity, band);
    stock_wood(&mut app, entity, WOOD_STOCK);
    learn_storage(&mut app, faction);
    run_until(&mut app, "the rack going up", |app| {
        rack_rung_held(app, band) == drying_rack()
    });

    // Long enough to outlast the grace several times over: a kept rack holds.
    for _ in 0..8 {
        app.update();
    }
    {
        let registry = app.world.resource::<TileImprovementRegistry>();
        let rack = registry.bands().get(band, camp_stores()).unwrap();
        assert_eq!(rack.held_rung(), drying_rack(), "a kept rack holds");
        assert_eq!(rack.neglect_turns, 0, "its bill is met every turn");
        assert!(rack.upkeep_hands > 0.0, "the crew's hands paid it");
    }

    let grace = app
        .world
        .resource::<LadderConfigHandle>()
        .get()
        .rung(drying_rack())
        .upkeep
        .as_ref()
        .expect("the rack declares a bill")
        .grace_turns;
    set_crew(&mut app, entity, rack_row(band), 0);
    for _ in 0..grace {
        app.update();
    }
    {
        let registry = app.world.resource::<TileImprovementRegistry>();
        let rack = registry.bands().get(band, camp_stores()).unwrap();
        assert_eq!(
            rack.held_rung(),
            drying_rack(),
            "the rack survives its grace"
        );
        assert!(rack.neglect_turns > 0, "the neglect clock is running");
    }
    run_until(&mut app, "the rack decaying to carried", |app| {
        rack_rung_held(app, band) == RungId::new(camp_stores(), "carried")
    });
}

/// **THE PIT IS PLACED AND KEPT BY A TILE CREW, AND DECAYS UNKEPT** - the tile kind's lifecycle on
/// the shipped `food_stores` branch.
#[test]
fn a_tile_crew_digs_and_keeps_a_pit_and_an_unkept_one_fills_in() {
    let mut app = campaign_world();
    let (entity, faction, _, tile) = first_band(&mut app);
    begin_the_pit(&mut app, entity, faction, tile);
    learn_storage(&mut app, faction);
    run_until(&mut app, "the pit being dug", |app| {
        pit_rung_held(app, tile) == storage_pit()
    });

    for _ in 0..8 {
        app.update();
    }
    {
        let registry = app.world.resource::<TileImprovementRegistry>();
        let pit = registry.get(tile, food_stores()).unwrap();
        assert_eq!(pit.held_rung(), storage_pit(), "a kept pit holds");
        assert_eq!(pit.neglect_turns, 0, "its bill is met every turn");
        assert!(pit.upkeep_hands > 0.0, "the tile crew paid it");
    }

    set_crew(&mut app, entity, pit_row(tile), 0);
    run_until(&mut app, "the pit filling in", |app| {
        pit_rung_held(app, tile) == RungId::new(food_stores(), "unstored")
    });
}

// ---------------------------------------------------------------------------------------------
// The identity of a band improvement: split, merge, save, wire
// ---------------------------------------------------------------------------------------------

/// **A SPLIT LEAVES THE RACK ON THE PARENT, AND THE NEW BAND STARTS AT THE ROOT.** The improvement
/// is keyed by the band, so the splinter - a band with a fresh id - has none.
#[test]
fn a_split_keeps_the_rack_on_the_parent_only() {
    let mut app = campaign_world();
    core_sim::run_turn(&mut app);
    let (parent, _, parent_id, _) = first_band(&mut app);
    hold_the_rack(&mut app, parent_id);

    let split = core_sim::split_band_from_parent(
        &mut app.world,
        parent,
        6,
        &core_sim::SettleConfig {
            min_founding_workers: 1,
            parent_min_workers: 0,
        },
    )
    .expect("the split is admitted");

    let registry = app.world.resource::<TileImprovementRegistry>();
    assert_eq!(
        registry
            .bands()
            .get(parent_id, camp_stores())
            .expect("the parent keeps its rack")
            .held_rung(),
        drying_rack()
    );
    assert!(
        registry.bands().get(split.band, camp_stores()).is_none(),
        "the new band holds nothing: it starts at the root"
    );
}

/// **A SAVE AND A CHECKPOINT CARRY A BAND'S RACK.**
#[test]
fn a_save_and_a_checkpoint_carry_a_bands_rack() {
    use core_sim::save::{decode_save, encode_save};
    use core_sim::sim_state::{capture_sim_state, restore_sim_state};

    let mut app = campaign_world();
    let (_, _, band, _) = first_band(&mut app);
    hold_the_rack(&mut app, band);
    let staged_position = app
        .world
        .resource::<TileImprovementRegistry>()
        .bands()
        .get(band, camp_stores())
        .unwrap()
        .position();

    let checkpoint = capture_sim_state(&app.world);
    app.world
        .insert_resource(TileImprovementRegistry::default());
    restore_sim_state(&mut app.world, &checkpoint);
    let restored = app
        .world
        .resource::<TileImprovementRegistry>()
        .bands()
        .get(band, camp_stores())
        .expect("the checkpoint carries the rack");
    assert_eq!(restored.held_rung(), drying_rack());
    assert_eq!(restored.position(), staged_position);

    let blob = encode_save(&app.world).expect("the world encodes");
    let (_, payload) = decode_save(&blob).expect("the save decodes");
    let saved = payload
        .sim
        .tile_improvements
        .bands()
        .get(band, camp_stores())
        .expect("the save carries the rack");
    assert_eq!(saved.held_rung(), drying_rack());
    assert_eq!(saved.position(), staged_position);
}

/// **A DEAD BAND'S CAMP IS FORGOTTEN** - its improvements are dropped rather than left to decay for
/// ever, and a live band's are untouched.
#[test]
fn a_dead_bands_rack_is_forgotten() {
    let mut app = campaign_world();
    let (_, _, band, _) = first_band(&mut app);
    let ghost = BandId(9_999);
    hold_the_rack(&mut app, band);
    hold_the_rack(&mut app, ghost);

    app.update();
    let registry = app.world.resource::<TileImprovementRegistry>();
    assert!(
        registry.bands().get(band, camp_stores()).is_some(),
        "a live band keeps its rack"
    );
    assert!(
        registry.bands().get(ghost, camp_stores()).is_none(),
        "no band carries the ghost's id, so its rack is forgotten"
    );
}

/// **THE WIRE**: a band's rack is published on the band's own row - its branch, the rung it holds, a
/// stamped bill that reconciles verbatim, and no builder's scratch once nothing is queued.
#[test]
fn a_bands_rack_rides_its_own_row_on_the_wire() {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let mut app = campaign_world();
    let (entity, faction, band, _) = first_band(&mut app);
    begin_the_rack(&mut app, entity, band);
    stock_wood(&mut app, entity, WOOD_STOCK);
    learn_storage(&mut app, faction);
    run_until(&mut app, "the rack going up", |app| {
        rack_rung_held(app, band) == drying_rack()
    });
    app.update();
    app.update();

    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .filter(|cohort| cohort.bandId() == band.0)
        .flat_map(|cohort| cohort.bandImprovements().into_iter().flatten())
        .next()
        .expect("the band's own row carries its rack");
    assert_eq!(row.branch().unwrap_or_default(), camp_stores().as_str());
    assert_eq!(
        row.currentRung().unwrap_or_default(),
        drying_rack().wire_key()
    );
    assert!(!row.isQueued(), "nothing is queued once the rack is up");
    assert!(
        row.buildDestinationRung().unwrap_or_default().is_empty(),
        "so no destination is published"
    );
    assert!(row.upkeepDemand() > 0.0, "a built rack owes a bill");
    assert!(
        (row.upkeepDemand() - row.upkeepSupplied() - row.upkeepShortfall()).abs() < 1.0e-4,
        "demand - supplied == shortfall verbatim"
    );
    assert!(
        row.upkeepWorkersNeeded() > 0,
        "the bill calls for whole hands"
    );
}

/// **THE KNOWLEDGE ROSTER ON THE WIRE**: `storage` is taught by rot, not by a rung, so it reaches
/// `ladderKnowledge` through `standalone_knowledges` - on the `stores` row under `food`, and a STEP
/// because it gates both stores. The roaming skills gate no rung and stay capabilities.
#[test]
fn the_published_roster_carries_storage_as_a_step_and_the_roaming_skills_as_capabilities() {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

    let mut app = campaign_world();
    app.update();
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let roster = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .subsistence()
        .and_then(|section| section.ladderKnowledge())
        .expect("the roster is published");
    let row = |id: &str| {
        roster
            .iter()
            .find(|row| row.knowledgeId() == Some(id))
            .unwrap_or_else(|| panic!("the roster carries {id}"))
    };

    let storage = row("storage");
    assert_eq!(storage.branch().unwrap_or_default(), "stores");
    assert_eq!(storage.area().unwrap_or_default(), "food");
    assert!(storage.isStep(), "storage gates the rack and the pit");
    for skill in ["herd_lore", "travois", "drives"] {
        let skill = row(skill);
        assert_eq!(skill.branch().unwrap_or_default(), "roam");
        assert!(!skill.isStep(), "a roaming skill gates no rung");
    }
}

// ---------------------------------------------------------------------------------------------
// The band's spoilage forecast and what storage would save, on the encoded snapshot
// ---------------------------------------------------------------------------------------------

/// What a hunt row's `realized` is set to when the band's meat is far more than it eats a turn.
const MEAT_SURPLUS_INCOME: f32 = 50.0;
/// And when the band eats everything the row brings in.
const MEAT_EATEN_INCOME: f32 = 0.01;
/// The class the fixture's hunt row lands in (the table's kill fallback; no herd stands behind it).
const MEAT_CLASS: &str = "flesh";

/// `(class, food a turn)` spoilage and `(rung, keeping, saved)` rows the fixture band publishes.
struct PublishedSpoilage {
    held: Vec<(String, String, f32)>,
    spoil: Vec<(String, f32)>,
    saves: Vec<(String, String, f32)>,
}

fn spoilage_world(income: f32, rack: bool) -> PublishedSpoilage {
    spoilage_world_ordered(income, rack, None)
}

/// A food order on the fixture band for [`spoilage_world_ordered`].
#[derive(Clone, Copy)]
struct FoodOrderSetup {
    /// The order's target, in turns.
    target: u32,
    owner: core_sim::OrderOwner,
    /// Whether the band has a leader.
    leader: bool,
}

/// A larder far above any small target, in the class that keeps through the whole forecast window.
const A_FULL_LARDER: f32 = 1_000.0;
const A_LARDER_CLASS: &str = "dry";
/// A target the larder above reaches.
const A_TARGET_THE_LARDER_MEETS: u32 = 5;
/// A target no larder reaches.
const A_TARGET_NO_LARDER_MEETS: u32 = 1_000_000;

fn spoilage_world_ordered(
    income: f32,
    rack: bool,
    order: Option<FoodOrderSetup>,
) -> PublishedSpoilage {
    let (mut app, band) = rot_world();
    if let Some(setup) = order {
        app.world
            .get_mut::<PopulationCohort>(band)
            .unwrap()
            .stores
            .add_food_aged(A_LARDER_CLASS, scalar_from_f32(A_FULL_LARDER), 0);
        if setup.leader {
            core_sim::give_band_leader(
                &mut app.world,
                band,
                Some("Ash"),
                core_sim::LeaderKind::Chief,
                0,
            );
        }
    }
    let mut allocation = LaborAllocation::default();
    if let Some(setup) = order {
        allocation.orders.insert(
            "food".to_string(),
            core_sim::BandOrder {
                target: setup.target,
                priority: core_sim::SourcePriority::Normal,
                owner: setup.owner,
            },
        );
    }
    let hunt = LaborTarget::Hunt {
        fauna_id: "the_unseen_herd".to_string(),
        floor: 0.5,
        move_with_herd: false,
        leave_kill: false,
    };
    allocation.set_assignment(hunt.clone(), 1, CREW as u32, None);
    allocation.last_yields[0].realized = income;
    // A chief-owned order lists the row (a chief stops only the rows he lists); a player-owned one
    // leaves it the player's.
    if order.is_some_and(|setup| matches!(setup.owner, core_sim::OrderOwner::Chief)) {
        allocation.order_rows.insert(
            core_sim::keep_on_hand::source_key(&hunt).expect("a hunt row has a key"),
            "food".to_string(),
        );
    }
    app.world.entity_mut(band).insert(allocation);
    if rack {
        hold_the_rack(&mut app, BandId(BAND));
    }
    app.world.insert_resource(ViewerFaction(FACTION));
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        shadow_scale_flatbuffers::generated::shadow_scale::sim::root_as_envelope(bytes.as_ref())
            .expect("the snapshot encodes to a valid envelope");
    let cohort = envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .find(|cohort| cohort.bandId() == BAND)
        .expect("the fixture band is on the wire");
    PublishedSpoilage {
        held: cohort
            .heldStores()
            .into_iter()
            .flatten()
            .map(|row| {
                (
                    row.rung().unwrap_or_default().to_string(),
                    row.keeping().unwrap_or_default().to_string(),
                    row.shelfLifeTurns(),
                )
            })
            .collect(),
        spoil: cohort
            .spoilAhead()
            .into_iter()
            .flatten()
            .map(|row| (row.keeping().unwrap_or_default().to_string(), row.food()))
            .collect(),
        saves: cohort
            .storageSaves()
            .into_iter()
            .flatten()
            .map(|row| {
                (
                    row.rung().unwrap_or_default().to_string(),
                    row.keeping().unwrap_or_default().to_string(),
                    row.foodSaved(),
                )
            })
            .collect(),
    }
}

fn spoiled_of(published: &PublishedSpoilage, class: &str) -> f32 {
    published
        .spoil
        .iter()
        .find(|(keeping, _)| keeping == class)
        .map_or(0.0, |(_, food)| *food)
}

/// The shelf life the shipped keeping table gives the rack for meat.
fn app_rack_life() -> f32 {
    app_rack_life_of(MEAT_CLASS)
}

/// The shelf life the shipped keeping table gives the rack for one class.
fn app_rack_life_of(class: &str) -> f32 {
    let mut app = build_test_app();
    app.update();
    preserved_shelf(&app, drying_rack(), class) as f32
}

/// **A band whose meat income exceeds what it eats spoils the surplus, and says what a drying rack
/// would save; holding the rack removes the row and lowers the spoilage; a band that eats everything
/// spoils nothing.** All three on the encoded snapshot, each beside the others as its control.
#[test]
fn a_meat_surplus_publishes_its_spoilage_and_the_rack_that_would_save_it() {
    let surplus = spoilage_world(MEAT_SURPLUS_INCOME, false);
    let racked = spoilage_world(MEAT_SURPLUS_INCOME, true);
    let eaten = spoilage_world(MEAT_EATEN_INCOME, false);

    let spoiled = spoiled_of(&surplus, MEAT_CLASS);
    assert!(
        spoiled > 0.0,
        "liveness: the surplus meat spoils: {surplus_spoil:?}",
        surplus_spoil = surplus.spoil
    );
    let rack_row = surplus
        .saves
        .iter()
        .find(|(rung, keeping, _)| rung == &drying_rack().wire_key() && keeping == MEAT_CLASS)
        .expect("the unheld rack is offered");
    assert!(rack_row.2 > 0.0, "the rack saves meat a turn: {rack_row:?}");
    assert!(
        rack_row.2 <= spoiled + 1e-3,
        "it cannot save more than spoils: {} vs {spoiled}",
        rack_row.2
    );

    assert!(
        !racked
            .saves
            .iter()
            .any(|(rung, _, _)| rung == &drying_rack().wire_key()),
        "a held rack is not offered again"
    );
    assert!(
        surplus.held.is_empty(),
        "an unbuilt rack is not a held store: {:?}",
        surplus.held
    );
    let rack_life = app_rack_life();
    let greens_life = app_rack_life_of("fresh_plant");
    assert_eq!(
        racked.held,
        vec![
            (drying_rack().wire_key(), MEAT_CLASS.to_string(), rack_life),
            (
                drying_rack().wire_key(),
                "fresh_plant".to_string(),
                greens_life
            ),
        ],
        "the held rack reads each class it keeps and the shelf life the table gives"
    );
    assert!(
        spoiled_of(&racked, MEAT_CLASS) < spoiled,
        "holding the rack lowers the spoilage: {} vs {spoiled}",
        spoiled_of(&racked, MEAT_CLASS)
    );

    assert!(
        eaten.spoil.is_empty(),
        "a band that eats everything spoils nothing: {:?}",
        eaten.spoil
    );
}

/// **A CHIEF STOPS GATHERING EXTRA AT HIS TARGET, AND THE FORECAST KNOWS IT**: a band whose chief-owned
/// food order is already at its target forecasts no rot from an income far above its meal, where the
/// same band with the order released to the player forecasts the rot; below the target the chief
/// still gathers everything, so the forecast is the player's; the rack's `foodSaved` follows the
/// same cut; and a band with no leader is unchanged.
#[test]
fn a_chief_at_his_target_forecasts_no_surplus_rot_and_a_player_owned_order_does() {
    use core_sim::OrderOwner::{Chief, Player};
    let setup = |target, owner, leader| {
        spoilage_world_ordered(
            MEAT_SURPLUS_INCOME,
            false,
            Some(FoodOrderSetup {
                target,
                owner,
                leader,
            }),
        )
    };
    let at_target_chief = setup(A_TARGET_THE_LARDER_MEETS, Chief, true);
    let at_target_player = setup(A_TARGET_THE_LARDER_MEETS, Player, true);
    assert!(
        spoiled_of(&at_target_player, MEAT_CLASS) > 0.0,
        "liveness: with the order the player's the surplus meat rots: {:?}",
        at_target_player.spoil
    );
    assert!(
        spoiled_of(&at_target_chief, MEAT_CLASS) < f32::EPSILON,
        "a chief at his target gathers only the meal: {:?}",
        at_target_chief.spoil
    );
    let rack_saved = |published: &PublishedSpoilage| {
        published
            .saves
            .iter()
            .find(|(rung, keeping, _)| rung == &drying_rack().wire_key() && keeping == MEAT_CLASS)
            .map_or(0.0, |row| row.2)
    };
    assert!(
        rack_saved(&at_target_player) > 0.0,
        "liveness: the rack saves"
    );
    assert!(
        rack_saved(&at_target_chief) < f32::EPSILON,
        "the rack saves nothing the chief would not gather"
    );

    let below_chief = setup(A_TARGET_NO_LARDER_MEETS, Chief, true);
    assert_eq!(
        below_chief.spoil, at_target_player.spoil,
        "below his target the chief gathers everything and the forecast is the full income's"
    );
    assert!((rack_saved(&below_chief) - rack_saved(&at_target_player)).abs() < 1e-3);

    let leaderless = setup(A_TARGET_THE_LARDER_MEETS, Chief, false);
    assert_eq!(
        leaderless.spoil, at_target_player.spoil,
        "a band with no leader has no chief stopping at a target"
    );
}

// ---------------------------------------------------------------------------------------------
// The chief PROPOSES the storage that saves the food his band spoils; the player approves it
// ---------------------------------------------------------------------------------------------

/// What the encoded frame carries for the band's proposal.
#[derive(Debug, Clone, PartialEq)]
struct WireProposal {
    build_key: String,
    rung: String,
    text: String,
    reason: String,
    escalation: u32,
    food_saved: f32,
    keep_raises: Vec<(String, u32, u32)>,
}

/// The band's published proposals and its published storage saves, off the encoded envelope.
fn published_offer(app: &mut App) -> (Vec<WireProposal>, Vec<(String, f32)>) {
    app.world.insert_resource(ViewerFaction(FACTION));
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        shadow_scale_flatbuffers::generated::shadow_scale::sim::root_as_envelope(bytes.as_ref())
            .expect("the snapshot encodes to a valid envelope");
    let cohort = envelope
        .payload_as_snapshot()
        .expect("the envelope carries a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .find(|cohort| cohort.bandId() == BAND)
        .expect("the fixture band is on the wire");
    let proposals = cohort
        .chiefProposals()
        .into_iter()
        .flatten()
        .map(|row| WireProposal {
            build_key: row.buildKey().unwrap_or_default().to_string(),
            rung: row.rung().unwrap_or_default().to_string(),
            text: row.text().unwrap_or_default().to_string(),
            reason: row.reason().unwrap_or_default().to_string(),
            escalation: row.escalation(),
            food_saved: row.foodSaved(),
            keep_raises: row
                .keepRaises()
                .into_iter()
                .flatten()
                .map(|raise| {
                    (
                        raise.material().unwrap_or_default().to_string(),
                        raise.from(),
                        raise.to(),
                    )
                })
                .collect(),
        })
        .collect();
    let saves = cohort
        .storageSaves()
        .into_iter()
        .flatten()
        .map(|row| (row.rung().unwrap_or_default().to_string(), row.foodSaved()))
        .collect();
    (proposals, saves)
}

/// Hands the band holds beyond its hunt crew: the idle hands a chief proposes work for.
const SPARE_HANDS: f32 = 4.0;

/// A band with a meat surplus, with or without a leader, the storage lesson and spare hands; the
/// chief's proposal pass run `runs` times.
fn chief_world(leader: bool, lesson: bool, spare: f32, runs: usize) -> (App, Entity) {
    let (mut app, band) = rot_world();
    let mut allocation = LaborAllocation::default();
    allocation.set_assignment(
        LaborTarget::Hunt {
            fauna_id: "the_unseen_herd".to_string(),
            floor: 0.5,
            move_with_herd: false,
            leave_kill: false,
        },
        1,
        CREW as u32,
        None,
    );
    allocation.last_yields[0].realized = MEAT_SURPLUS_INCOME;
    core_sim::keep_on_hand::set_order(
        &mut allocation,
        core_sim::keep_on_hand::FOOD_KIND,
        20,
        core_sim::SourcePriority::Normal,
    );
    app.world.entity_mut(band).insert(allocation);
    app.world.get_mut::<PopulationCohort>(band).unwrap().working = scalar_from_f32(CREW + spare);
    app.world
        .entity_mut(band)
        .insert(core_sim::BandLeadership::default());
    if leader {
        core_sim::give_band_leader(
            &mut app.world,
            band,
            Some("Orrin"),
            core_sim::LeaderKind::Chief,
            0,
        );
    }
    if lesson {
        app.world
            .resource_mut::<DiscoveryProgressLedger>()
            .add_progress(FACTION, STORAGE_DISCOVERY_ID, scalar_one());
    }
    for _ in 0..runs {
        app.world
            .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    }
    (app, band)
}

fn rack_declared(app: &App, band: Entity) -> bool {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .has_build(&BuildSource::Band {
            band: BandId(BAND),
            branch: camp_stores(),
        })
}

/// **A chief with surplus meat, the storage lesson and idle hands PROPOSES a storage build, and the
/// frame carries it with its words resolved; he declares nothing himself.** Each absence is read off
/// the same encoded frame beside the case that carries one: no chief, no idle hands.
#[test]
fn a_chief_with_idle_hands_proposes_storage_and_declares_nothing() {
    let (mut app, band) = chief_world(true, true, SPARE_HANDS, 1);
    let (proposals, _) = published_offer(&mut app);
    assert_eq!(proposals.len(), 1, "liveness: one proposal is on offer");
    let proposal = &proposals[0];
    assert!(
        proposal
            .text
            .contains(" idle hands \u{b7} Orrin proposes: "),
        "{}",
        proposal.text
    );
    assert!(
        proposal.food_saved > 0.0 && proposal.reason.ends_with("food a turn spoiling"),
        "a storage build states the food it saves: {proposal:?}"
    );
    assert!(
        !rack_declared(&app, band),
        "the chief proposes; nothing is declared until the player approves"
    );

    let (mut app, _) = chief_world(false, true, SPARE_HANDS, 1);
    assert!(
        published_offer(&mut app).0.is_empty(),
        "no chief, no proposal"
    );
    // Every hand at the bench: the same chief, nothing idle.
    let (mut app, band) = chief_world(true, true, SPARE_HANDS, 0);
    app.world.entity_mut(band).insert(core_sim::BandBench {
        orders: vec![every_hand_at_the_bench()],
        ..Default::default()
    });
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    // No idle hands: the idle offer is gone, and the band's rotting meat raises the spoiling one.
    let offers = published_offer(&mut app).0;
    assert!(
        offers
            .iter()
            .all(|offer| offer.text.starts_with("Food spoiling")),
        "no idle hands, no idle-hands proposal: {:?}",
        offers.iter().map(|offer| &offer.text).collect::<Vec<_>>()
    );
}

/// **A MEMBER OF A TRIBE LEAVES ITS TILE STORES TO THE TRIBE** (#1077): with the rack already held, the
/// same chief with the same rotting meat proposes the tile store (a pit) when his band stands alone, and
/// none once the band is in a tribe; his drying rack stays his own proposal.
#[test]
fn a_tribe_members_chief_proposes_no_tile_store_and_a_lone_chief_does() {
    let keys = |app: &mut App| -> Vec<String> {
        published_offer(app)
            .0
            .iter()
            .map(|offer| offer.build_key.clone())
            .collect()
    };
    let in_a_tribe = |app: &mut App| {
        let members: std::collections::BTreeSet<BandId> = [BandId(BAND)].into();
        core_sim::found_scenario_tribe(&mut app.world, FACTION, &members, camp(), None)
            .expect("a tribe of the one band");
    };
    let propose = |app: &mut App| {
        app.world
            .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    };
    // The rack held: only a tile store is left to propose.
    let (mut lone, _) = chief_world(true, true, SPARE_HANDS, 0);
    hold_the_rack(&mut lone, BandId(BAND));
    propose(&mut lone);
    let lone_keys = keys(&mut lone);
    assert!(
        lone_keys
            .iter()
            .any(|key| key.starts_with("food_stores:") || key.starts_with("goods_stores:")),
        "liveness: a lone chief proposes a tile store: {lone_keys:?}"
    );
    let (mut member, _) = chief_world(true, true, SPARE_HANDS, 0);
    hold_the_rack(&mut member, BandId(BAND));
    in_a_tribe(&mut member);
    propose(&mut member);
    let member_keys = keys(&mut member);
    assert!(
        member_keys.is_empty(),
        "a tribe member's chief proposes no tile store: {member_keys:?}"
    );
    // The rack is no tile store: a member's chief still proposes it.
    let (mut racked, _) = chief_world(true, true, SPARE_HANDS, 0);
    in_a_tribe(&mut racked);
    propose(&mut racked);
    assert!(
        keys(&mut racked)
            .iter()
            .any(|key| key.starts_with("camp_stores:")),
        "the drying rack stays the band's own proposal"
    );
}

/// **Crafters making only spares are free for a build**: with every spare hand on a Spare order the
/// chief still offers one, worded as spare hands rather than idle or wasted ones; the same crew on an order
/// somebody needs is busy, and the idle offer is gone.
#[test]
fn hands_making_only_spares_still_draw_a_proposal() {
    let offer_with = |purpose: core_sim::ChiefOrderPurpose| {
        let (mut app, band) = chief_world(true, true, SPARE_HANDS, 0);
        // Every hand the hunt leaves over, so nobody is idle beside the bench.
        let free = core_sim::BandWorkforce::resolve(
            app.world.get::<PopulationCohort>(band),
            app.world.get::<LaborAllocation>(band),
            None,
        )
        .idle();
        let mut order = core_sim::BenchOrder::new("spears", free);
        order.auto = true;
        order.by_chief = true;
        order.purpose = purpose;
        order.priority = core_sim::SourcePriority::Low;
        order.crew = core_sim::BenchCrew {
            at_tool: 0,
            by_hand: free,
        };
        app.world.entity_mut(band).insert(core_sim::BandBench {
            orders: vec![order],
            ..Default::default()
        });
        app.world
            .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
        (free, published_offer(&mut app).0)
    };
    let (free, spare) = offer_with(core_sim::ChiefOrderPurpose::Spare);
    let offer = spare.first().expect("spare crafters are free for a build");
    assert!(
        offer
            .text
            .starts_with(&format!("{} spare hands \u{b7} Orrin proposes: ", free)),
        "{}",
        offer.text
    );
    let (_, needed) = offer_with(core_sim::ChiefOrderPurpose::Need);
    assert!(
        needed
            .iter()
            .all(|offer| offer.text.starts_with("Food spoiling")),
        "the same crew on needed gear is busy: {:?}",
        needed.iter().map(|offer| &offer.text).collect::<Vec<_>>()
    );
}

/// **The ranking puts food first, most food first**, and a build with no food figure follows: with the
/// storage lesson the proposal is the storage rung that saves the most; without it (control) the only
/// candidate is a monument, which names no food.
#[test]
fn the_ranking_puts_food_first() {
    let ritual = |app: &mut App| {
        app.world
            .resource_mut::<DiscoveryProgressLedger>()
            .add_progress(FACTION, core_sim::RITUAL_DISCOVERY_ID, scalar_one());
        app.world.resource_mut::<core_sim::BeliefRegistry>().add(
            camp(),
            core_sim::BeliefSource::Deaths,
            5.0,
        );
    };
    let (mut app, _) = chief_world(true, true, SPARE_HANDS, 0);
    ritual(&mut app);
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    let (proposals, saves) = published_offer(&mut app);
    let top = proposals.first().expect("liveness: a proposal");
    let best = saves
        .iter()
        .map(|(_, saved)| *saved)
        .fold(f32::NEG_INFINITY, f32::max);
    assert!(
        top.reason.contains("food a turn spoiling") && (top.food_saved - best).abs() < 1e-6,
        "food first, and the most food: {top:?} against saves {saves:?}"
    );

    let (mut app, _) = chief_world(true, false, SPARE_HANDS, 0);
    ritual(&mut app);
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    let (proposals, _) = published_offer(&mut app);
    let only = proposals.first().expect("the monument is still proposed");
    assert!(
        only.text.contains("raise a monument") && only.reason.is_empty(),
        "with no food figure on offer a build with none is proposed: {only:?}"
    );
}

/// **A material shortfall rides the proposal as the keep raise**: with the pit already dug the rack is
/// the offer, the band holds no wood, and the wood keep goes from its opening target to that plus the
/// rack's pile. Control: stock the wood and the raise is gone.
#[test]
fn the_material_keep_raise_is_carried() {
    let rack_pile = 8;
    let (mut app, band) = chief_world(true, true, SPARE_HANDS, 0);
    dig_a_pit(&mut app, camp(), FACTION, 1.0);
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    let (proposals, _) = published_offer(&mut app);
    let proposal = proposals.first().expect("liveness: the rack is proposed");
    assert!(
        proposal.rung.ends_with("drying_rack"),
        "the pit is dug, so the offer is the rack: {proposal:?}"
    );
    let opening = {
        let labor = app.world.resource::<core_sim::LaborConfigHandle>().get();
        labor.band_orders.starting_target_for("wood").unwrap()
    };
    assert_eq!(
        proposal.keep_raises,
        vec![("wood".to_string(), opening, opening + rack_pile)]
    );
    assert!(
        proposal
            .text
            .ends_with(&format!("(raises wood keep to {})", opening + rack_pile)),
        "{}",
        proposal.text
    );

    stock_wood(&mut app, band, 50.0);
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    let (proposals, _) = published_offer(&mut app);
    assert!(
        proposals[0].keep_raises.is_empty(),
        "stocked wood needs no raise: {:?}",
        proposals[0]
    );
}

/// **The escalation rung follows the two levers**: the words read "idle" under the notice lever, "idle N
/// turns" from it and "wasted for N turns" (rung 2) from the wasted lever.
#[test]
fn the_escalation_rungs_follow_the_levers() {
    let (mut app, _) = chief_world(true, true, SPARE_HANDS, 0);
    {
        let mut handle = app.world.resource_mut::<core_sim::LaborConfigHandle>();
        let mut config = (*handle.0).clone();
        config.band_orders.proposal_idle_turns_notice = 2;
        config.band_orders.proposal_idle_turns_wasted = 4;
        handle.0 = std::sync::Arc::new(config);
    }
    let mut seen = Vec::new();
    for turn in 1..=4 {
        app.world
            .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
        let (proposals, _) = published_offer(&mut app);
        seen.push((turn, proposals[0].escalation, proposals[0].text.clone()));
    }
    let rung = |turn: usize| seen[turn - 1].1;
    assert_eq!(
        (rung(1), rung(2), rung(3), rung(4)),
        (0, 1, 1, 2),
        "{seen:?}"
    );
    assert!(
        seen[0].2.contains(" idle hands \u{b7} Orrin proposes: "),
        "{}",
        seen[0].2
    );
    assert!(
        seen[1].2.contains(" hands idle 2 turns \u{b7} "),
        "{}",
        seen[1].2
    );
    assert!(
        seen[3].2.contains(" hands wasted for 4 turns \u{b7} "),
        "{}",
        seen[3].2
    );
}

/// **A completed approved build counts ONCE as an order met** for the leader, and an unapproved one
/// (the control) counts for nothing.
#[test]
fn a_completed_approved_build_counts_once_as_an_order_met() {
    let judged = |app: &App, band: Entity, ready: u32| {
        let wellbeing = app
            .world
            .resource::<core_sim::WellbeingConfigHandle>()
            .get();
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        core_sim::judge_leader(&wellbeing.leadership, None, cohort, None, 0.0, ready, 0.0)
            .reading
            .met_orders
    };
    let (mut app, band) = chief_world(true, true, SPARE_HANDS, 1);
    core_sim::chief_proposals::approve_proposal(&mut app.world, FACTION, BandId(BAND))
        .expect("the proposal is approved");
    assert!(
        rack_declared(&app, band) || {
            // The top offer may be the pit: either way a build is declared by the approval.
            !app.world
                .get::<LaborAllocation>(band)
                .unwrap()
                .builds
                .is_empty()
        }
    );
    // The build completes: the rack (or the pit) stands at the top of its rung.
    hold_the_rack(&mut app, BandId(BAND));
    dig_a_pit(&mut app, camp(), FACTION, 1.0);
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    let book = |app: &App| {
        app.world
            .resource::<core_sim::chief_proposals::ChiefProposalBook>()
            .clone()
    };
    assert_eq!(
        book(&app).bands[&BandId(BAND)].met_builds_fresh,
        1,
        "credited when it completes"
    );
    // The leadership pass hands it to the next judgement, once.
    app.world
        .resource_mut::<core_sim::chief_proposals::ChiefProposalBook>()
        .rotate_met_builds();
    let ready = book(&app).met_builds_ready(BandId(BAND));
    assert_eq!(ready, 1);
    assert_eq!(judged(&app, band, ready), 1, "one order met");
    assert_eq!(
        judged(&app, band, 0),
        0,
        "control: no completed approval, none met"
    );
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
    app.world
        .resource_mut::<core_sim::chief_proposals::ChiefProposalBook>()
        .rotate_met_builds();
    assert_eq!(
        book(&app).met_builds_ready(BandId(BAND)),
        0,
        "it is not counted a second time"
    );
}

/// A bench order crewed by more hands than any band has, so no hand is idle.
fn every_hand_at_the_bench() -> core_sim::BenchOrder {
    const MORE_HANDS_THAN_ANY_BAND: u32 = 1_000_000;
    let mut order = core_sim::BenchOrder::new("spear", 1);
    order.crew = core_sim::BenchCrew {
        at_tool: 0,
        by_hand: MORE_HANDS_THAN_ANY_BAND,
    };
    order
}

// ---------------------------------------------------------------------------------------------
// The granary: the store branch's third rung (#176)
// ---------------------------------------------------------------------------------------------

/// The `granaries` lesson's discovery id (`start_profile_knowledge_tags.json`): the pit teaches it,
/// the granary is gated on it.
const GRANARIES_DISCOVERY_ID: u32 = 2026;
/// What a granary holds, in food (`demographics_config.json` -> `keeping.fixed_stores`).
const GRANARY_CAPACITY: f32 = 2_000.0;
/// What a pit holds.
const PIT_CAPACITY: f32 = 400.0;
/// Turns of keeping the pit once it stands, enough for its practice to bank a visible share of the
/// lesson.
const PRACTICE_TURNS: usize = 10;

fn granary() -> RungId {
    RungId::new(food_stores(), "granary")
}

fn granary_progress(app: &App, faction: FactionId) -> f32 {
    app.world
        .resource::<DiscoveryProgressLedger>()
        .progress
        .get(&faction)
        .and_then(|rows| rows.get(&GRANARIES_DISCOVERY_ID))
        .map_or(0.0, |progress| progress.to_f32())
}

fn store_capacity(app: &App, rung: RungId) -> f32 {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    app.world
        .resource::<DemographicsConfigHandle>()
        .get()
        .keeping
        .store_spec(&ladder, rung)
        .expect("the rung is a fixed store")
        .capacity
}

/// **PRACTISING THE PIT TEACHES `granaries`, AND THE GRANARY IS BUILT ONLY ONCE IT IS KNOWN** - and
/// what it holds is the granary's 2,000, not the pit's 400.
#[test]
fn a_kept_pit_teaches_granaries_and_the_granary_is_raised_above_it_and_holds_two_thousand() {
    let mut app = campaign_world();
    let (entity, faction, _, tile) = first_band(&mut app);
    begin_the_pit(&mut app, entity, faction, tile);
    learn_storage(&mut app, faction);
    run_until(&mut app, "the pit being dug", |app| {
        pit_rung_held(app, tile) == storage_pit()
    });
    assert_eq!(store_capacity(&app, storage_pit()), PIT_CAPACITY);

    // Keeping the pit is practising it: the `granaries` lesson accrues.
    let before = granary_progress(&app, faction);
    for _ in 0..PRACTICE_TURNS {
        app.update();
    }
    assert!(
        granary_progress(&app, faction) > before,
        "working the pit teaches granaries"
    );

    // Declare the granary above the held pit. Without the lesson it does not climb.
    app.world
        .get_mut::<LaborAllocation>(entity)
        .expect("the band has an allocation")
        .declare_build(
            BuildSource::Tile {
                tile,
                branch: food_stores(),
            },
            BuildJob::Climb(granary()),
        );
    core_sim::seat_builders(&mut app.world, entity, BUILDERS);
    // A band that would go hungry feeds itself before it builds: a full larder keeps the builders.
    app.world
        .get_mut::<PopulationCohort>(entity)
        .expect("the band has a cohort")
        .stores
        .add_food("dry", scalar_from_f32(SURPLUS));
    app.world
        .resource_mut::<DiscoveryProgressLedger>()
        .progress
        .entry(faction)
        .or_default()
        .remove(&GRANARIES_DISCOVERY_ID);
    for _ in 0..PRACTICE_TURNS {
        app.update();
    }
    assert_eq!(
        pit_rung_held(&app, tile),
        storage_pit(),
        "no granary without the lesson"
    );

    // With it, the granary is raised and the store is the bigger one.
    app.world
        .resource_mut::<DiscoveryProgressLedger>()
        .add_progress(faction, GRANARIES_DISCOVERY_ID, scalar_one());
    run_until(&mut app, "the granary being raised", |app| {
        pit_rung_held(app, tile) == granary()
    });
    assert_eq!(store_capacity(&app, granary()), GRANARY_CAPACITY);
}

// ---------------------------------------------------------------------------------------------
// The storehouse: goods wearing out in the open (#1077 stage 2)
// ---------------------------------------------------------------------------------------------

fn goods_stores() -> BranchId {
    BranchId::new("goods_stores")
}
fn storehouse() -> RungId {
    RungId::new(goods_stores(), "storehouse")
}

/// Move the two storage levers: the food rung's and the storehouse's.
fn set_storage_levers(app: &mut App, food: f32, goods: f32) {
    let mut config = (*app.world.resource::<core_sim::LaborConfigHandle>().get()).clone();
    config.band_orders.storage_build_min_saved = food;
    config.band_orders.storehouse_build_min_saved = goods;
    app.world.resource_mut::<core_sim::LaborConfigHandle>().0 = std::sync::Arc::new(config);
}

/// What a new storehouse would save a turn, off the band's published `storageSaves`.
fn published_goods_saved(app: &mut App) -> f32 {
    app.world.insert_resource(ViewerFaction(FACTION));
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    snapshot
        .populations
        .iter()
        .find(|cohort| cohort.band_id == BAND)
        .expect("the fixture band is on the wire")
        .storage_saves
        .iter()
        .map(|row| row.goods_saved)
        .sum()
}

/// A chief with a meat surplus and gear lying in the open: the weather run once, then the proposal
/// pass. The food rung is off unless `food` is true, so the storehouse is the only candidate.
fn gear_world(food: bool, spare: f32) -> (App, Entity) {
    let (mut app, band) = chief_world(true, true, spare, 0);
    app.world
        .run_system_once(core_sim::weathering::weather_goods);
    if !food {
        set_storage_levers(&mut app, f32::MAX, 0.0);
    } else {
        let food = app
            .world
            .resource::<core_sim::LaborConfigHandle>()
            .get()
            .band_orders
            .storage_build_min_saved;
        set_storage_levers(&mut app, food, 0.0);
    }
    (app, band)
}

fn propose(app: &mut App) {
    app.world
        .run_system_once(core_sim::chief_proposals::advance_chief_proposals);
}

fn storehouse_offer(app: &mut App) -> Option<WireProposal> {
    published_offer(app)
        .0
        .into_iter()
        .find(|offer| offer.rung == storehouse().wire_key())
}

fn storehouse_declared(app: &App, band: Entity) -> bool {
    let at = app
        .world
        .get::<PopulationCohort>(band)
        .map(|cohort| cohort.current_tile)
        .and_then(|tile| app.world.get::<Tile>(tile).map(|t| t.position))
        .unwrap();
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .has_build(&BuildSource::Tile {
            tile: at,
            branch: goods_stores(),
        })
}

/// **A CHIEF PROPOSES A STOREHOUSE WHEN WHAT IT SAVES REACHES THE LEVER, NOT JUST UNDER IT; APPROVING
/// DECLARES THE BUILD; AND ONCE DECLARED IT IS NOT PROPOSED AGAIN.** The lever is set to exactly the
/// published `goodsSaved`, then a hair above it.
#[test]
fn a_chief_proposes_a_storehouse_at_the_lever_and_not_just_under_it() {
    let (mut app, band) = gear_world(false, SPARE_HANDS);
    let saved = published_goods_saved(&mut app);
    assert!(
        saved > 0.0,
        "liveness: gear in the open would be saved: {saved}"
    );
    set_storage_levers(&mut app, f32::MAX, saved + saved * 1.0e-3);
    propose(&mut app);
    assert!(
        storehouse_offer(&mut app).is_none(),
        "just under the lever nothing is proposed"
    );
    set_storage_levers(&mut app, f32::MAX, saved);
    propose(&mut app);
    let offer = storehouse_offer(&mut app).expect("at the lever the storehouse is proposed");
    assert!(offer.text.contains("Goods wearing out") || offer.text.contains("proposes"));
    assert!(
        offer.reason.ends_with("in the open"),
        "the reason names the goods: {}",
        offer.reason
    );
    assert!(
        !storehouse_declared(&app, band),
        "nothing is declared by the offer"
    );
    core_sim::chief_proposals::approve_proposal(&mut app.world, FACTION, BandId(BAND))
        .expect("approving the storehouse");
    assert!(
        storehouse_declared(&app, band),
        "approving declares the build"
    );
    propose(&mut app);
    assert!(
        storehouse_offer(&mut app).is_none(),
        "once declared it is not proposed again"
    );
}

/// Offers to set aside before the storehouse must have come up: the rack, then the pit.
const FOOD_BUILDS_BEFORE_THE_STOREHOUSE: usize = 4;

/// **A FOOD STORAGE BUILD THAT ALSO QUALIFIES IS RANKED AHEAD OF THE STOREHOUSE**: the rack is on offer
/// first; set aside, the storehouse follows.
#[test]
fn a_food_storage_build_is_ranked_ahead_of_the_storehouse() {
    let (mut app, _) = gear_world(true, SPARE_HANDS);
    propose(&mut app);
    let mut order = Vec::new();
    for _ in 0..FOOD_BUILDS_BEFORE_THE_STOREHOUSE {
        let offers = published_offer(&mut app).0;
        let Some(offer) = offers.first() else { break };
        order.push(offer.rung.clone());
        if offer.rung == storehouse().wire_key() {
            break;
        }
        core_sim::chief_proposals::defer_proposal(
            &mut app.world,
            FACTION,
            BandId(BAND),
            &offer.build_key,
        )
        .unwrap();
    }
    assert_eq!(order.first(), Some(&drying_rack().wire_key()), "{order:?}");
    assert_eq!(
        order.last(),
        Some(&storehouse().wire_key()),
        "the storehouse comes only after the food builds: {order:?}"
    );
}

/// **A BAND WHOSE STOREHOUSE HAS ROOM IS OFFERED NO SECOND ONE**, and its `goodsSaved` publishes no row.
#[test]
fn a_band_whose_storehouse_has_room_gets_no_storehouse_proposal() {
    let (mut app, band) = gear_world(false, SPARE_HANDS);
    assert!(
        published_goods_saved(&mut app) > 0.0,
        "liveness: it is wanted without one"
    );
    // The camp holds a finished storehouse, then the weather runs again with the shelter in place.
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = tile_rung_span(storehouse(), &ladder);
    let camp = camp();
    {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let house = registry.place_owned(
            camp,
            goods_stores(),
            FACTION,
            Some(core_sim::tile_improvement::StoreOwner::Band(BandId(BAND))),
            &ladder,
        );
        house.set_position(base + width, &ladder);
    }
    app.world
        .run_system_once(core_sim::weathering::weather_goods);
    assert_eq!(
        published_goods_saved(&mut app),
        0.0,
        "a standing storehouse leaves no row to act on"
    );
    propose(&mut app);
    assert!(storehouse_offer(&mut app).is_none(), "no second storehouse");
    assert!(!storehouse_declared(&app, band));
}
