//! **LOGISTICS L1 (#1075), end to end on real turns.**
//!
//! Per-capita pooling is retired: goods move by delivery. These pin the two things the retirement
//! must not cost the opening game, and the published stores rows:
//!
//! - **A leaderless band that is out of food is filled** by `supply_fill` from a fed neighbour, and
//!   ends the turn no hungrier than the retired pooling left it.
//! - **Two chief-led bands: the hungry one is fed automatically** by the other chief, who keeps his
//!   own floor, with no command typed.
//! - **The stores rows are published**: a food row with the band's stock, use and forecast.

use bevy::prelude::Entity;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, scalar_from_f32, split_band_from_parent,
    BandId, EquipmentConfigHandle, PopulationCohort, ResidentBand, Scalar, SettleConfig,
    SimulationConfig, SnapshotHistory, FOOD,
};

const SEED: u64 = 119_304_647;
const TOWN: &str = include_str!("../../core_sim/scenarios/settlement_town_playtest.json");
const PARENT_WORKERS: f32 = 20.0;
const SPLIT_WORKERS: u32 = 5;
const FED_LARDER: f32 = 400.0;
/// The turn-1 band names of the town scenario, by camp: Duskmere is the hungry one.
const HUNGRY_BAND_NAME: &str = "Duskmere";
const CHIEF_LARDER: f32 = 600.0;

fn larder(app: &bevy::prelude::App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .stores
        .get(FOOD)
        .to_f32()
}

fn set_larder(app: &mut bevy::prelude::App, band: Entity, food: f32) {
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("band")
        .stores
        .reset_food("dry", scalar_from_f32(food));
}

fn first_band(app: &mut bevy::prelude::App) -> Entity {
    let mut query = app.world.query_filtered::<Entity, (
        bevy::prelude::With<PopulationCohort>,
        bevy::prelude::With<ResidentBand>,
    )>();
    query.iter(&app.world).next().expect("a resident band")
}

/// Two leaderless bands of one people, one fed and one empty, a published frame between the split and
/// the measurement. Returns `(fed, hungry)`.
fn a_fed_and_an_empty_band(app: &mut bevy::prelude::App) -> (Entity, Entity) {
    let parent = first_band(app);
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(parent).expect("band");
        cohort.working = Scalar::from_f32(PARENT_WORKERS);
        cohort.sync_size();
    }
    let split = split_band_from_parent(
        &mut app.world,
        parent,
        SPLIT_WORKERS,
        &SettleConfig {
            min_founding_workers: 1,
            parent_min_workers: 0,
        },
    )
    .expect("a stocked parent can split");
    let child = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| **id == split.band)
            .map(|(entity, _)| entity)
            .expect("the split's band")
    };
    run_turn(app);
    set_larder(app, parent, FED_LARDER);
    set_larder(app, child, 0.0);
    (parent, child)
}

/// **No early-game regression**: the empty band is filled by `supply_fill`, so it ends the turn better
/// fed than the same band left alone, and the fed band keeps a floor.
#[test]
fn a_fill_feeds_the_empty_band_where_pooling_once_did() {
    let alone = {
        let mut app = build_test_app();
        app.world.resource_mut::<SimulationConfig>().map_seed = SEED;
        app.update();
        let (_, hungry) = a_fed_and_an_empty_band(&mut app);
        run_turn(&mut app);
        larder(&app, hungry)
    };

    let mut app = build_test_app();
    app.world.resource_mut::<SimulationConfig>().map_seed = SEED;
    app.update();
    let (fed, hungry) = a_fed_and_an_empty_band(&mut app);
    let (fed_id, hungry_id) = (
        *app.world.get::<BandId>(fed).expect("id"),
        *app.world.get::<BandId>(hungry).expect("id"),
    );
    let faction = app
        .world
        .get::<PopulationCohort>(fed)
        .expect("band")
        .faction;
    let queued =
        core_sim::logistics_commands::apply_supply_fill(&mut app.world, faction, hungry_id, None)
            .expect("the fill is accepted");
    assert!(
        queued > 0,
        "liveness: the fill queued a move (from {fed_id:?})"
    );
    run_turn(&mut app);

    assert!(
        larder(&app, hungry) > alone,
        "the filled band ends better fed ({} against {alone})",
        larder(&app, hungry)
    );
    assert!(
        larder(&app, fed) > 0.0,
        "the fed band keeps its own floor rather than being emptied"
    );
}

/// **Two chief-led bands: the hungry one is fed with no command**, by a chief who keeps his floor.
#[test]
fn a_hungry_chief_is_fed_by_the_other_chiefs_without_a_command() {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(TOWN, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    let bands: Vec<(Entity, String)> = {
        let mut query = app.world.query::<(Entity, &core_sim::BandName)>();
        query
            .iter(&app.world)
            .map(|(entity, name)| (entity, name.0.clone()))
            .collect()
    };
    let hungry = bands
        .iter()
        .find(|(_, name)| name == HUNGRY_BAND_NAME)
        .expect("the hungry band")
        .0;
    for (entity, name) in &bands {
        set_larder(
            &mut app,
            *entity,
            if name == HUNGRY_BAND_NAME {
                0.0
            } else {
                CHIEF_LARDER
            },
        );
    }
    run_turn(&mut app);
    let delivered_in = app
        .world
        .get::<PopulationCohort>(hungry)
        .expect("a band")
        .last_turn_transfer_crossings
        .iter()
        .any(|crossing| {
            crossing.cause == core_sim::TransferCause::Delivered
                && crossing.direction == core_sim::TransferDirection::In
                && crossing.commodity == FOOD
        });
    assert!(
        delivered_in && larder(&app, hungry) > 0.0,
        "the other chiefs fed the hungry one with no command typed"
    );
    for (entity, name) in &bands {
        if name != HUNGRY_BAND_NAME {
            assert!(
                larder(&app, *entity) > 0.0,
                "{name} kept a floor of its own"
            );
        }
    }
}

/// **The stores rows are published** for an own band: a food row carrying the stock the larder holds.
#[test]
fn the_stores_rows_are_published_for_an_own_band() {
    let mut app = build_test_app();
    app.world.resource_mut::<SimulationConfig>().map_seed = SEED;
    app.update();
    let band = first_band(&mut app);
    set_larder(&mut app, band, FED_LARDER);
    run_turn(&mut app);
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let frame = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    let mine = frame
        .populations
        .iter()
        .find(|cohort| !cohort.store_rows.is_empty())
        .expect("an own band publishes stores rows");
    let food = mine
        .store_rows
        .iter()
        .find(|row| row.group == "food" && row.good == FOOD)
        .expect("the larder's row");
    assert!(food.stock > 0.0, "the row carries the larder: {food:?}");
    assert!(food.use_per_turn > 0.0, "and what the people eat: {food:?}");
}

/// Turns of food the order test asks for through `band_goal`.
const FOOD_GOAL_TURNS: u32 = 20;
/// The fodder order's target in turns.
const FODDER_GOAL_TURNS: u32 = 5;
/// The name the larder's order is filed under, which is not the name of its good.
const FOOD_ORDER: &str = core_sim::keep_on_hand::FOOD_KIND;

/// A leader band of the town holding a food order and a fodder order, a turn run, and its published
/// frame cohort. Returns the app, the band and its id.
fn a_leader_with_food_and_fodder_orders() -> (bevy::prelude::App, Entity, BandId) {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(TOWN, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    run_turn(&mut app);
    let (band, id) = {
        let mut query = app.world.query::<(
            Entity,
            &BandId,
            &core_sim::BandLeadership,
            &core_sim::LaborAllocation,
        )>();
        query
            .iter(&app.world)
            .map(|(entity, id, _, _)| (entity, *id))
            .next()
            .expect("a leader band")
    };
    {
        let mut allocation = app
            .world
            .get_mut::<core_sim::LaborAllocation>(band)
            .expect("an allocation");
        for (kind, target) in [
            (FOOD_ORDER, FOOD_GOAL_TURNS),
            (core_sim::keep_on_hand::FODDER_KIND, FODDER_GOAL_TURNS),
        ] {
            allocation.orders.insert(
                kind.to_string(),
                core_sim::BandOrder {
                    target,
                    priority: core_sim::SourcePriority::Normal,
                    owner: core_sim::OrderOwner::Chief,
                },
            );
        }
    }
    run_turn(&mut app);
    (app, band, id)
}

fn published_cohort(app: &mut bevy::prelude::App, id: BandId) -> sim_schema::PopulationCohortState {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let frame = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    frame
        .populations
        .into_iter()
        .find(|cohort| cohort.band_id == id.0)
        .expect("the band's cohort")
}

/// **One Food row**: a band holding a food order and a fodder order publishes the larder as one
/// `provisions` row, in turns, and no row or ask is called `food` (the order's own name).
#[test]
fn a_food_order_publishes_one_provisions_row_and_no_food_material() {
    let (mut app, _, id) = a_leader_with_food_and_fodder_orders();
    let cohort = published_cohort(&mut app, id);
    let food_rows: Vec<_> = cohort
        .store_rows
        .iter()
        .filter(|row| row.group == "food" && row.good != core_sim::keep_on_hand::FODDER_KIND)
        .collect();
    assert_eq!(food_rows.len(), 1, "one food row: {food_rows:?}");
    assert_eq!(food_rows[0].good, FOOD);
    assert!(food_rows[0].goal_turns, "the goal is in turns");
    assert!(
        cohort.store_rows.iter().all(|row| row.good != FOOD_ORDER),
        "no row is named for the order: {:?}",
        cohort.store_rows
    );
    assert!(
        cohort.open_asks.iter().all(|ask| ask.good != FOOD_ORDER),
        "no ask is named for the order: {:?}",
        cohort.open_asks
    );
}

/// **`band_goal provisions N`**, the name the client sends, sets the food order's target to N turns.
#[test]
fn band_goal_on_provisions_sets_the_food_orders_target() {
    let (mut app, band, id) = a_leader_with_food_and_fodder_orders();
    let faction = app
        .world
        .get::<PopulationCohort>(band)
        .expect("band")
        .faction;
    let turns = FOOD_GOAL_TURNS + 1;
    core_sim::logistics_commands::apply_band_goal(&mut app.world, faction, id, FOOD, turns)
        .expect("the goal is accepted");
    let target = app
        .world
        .get::<core_sim::LaborAllocation>(band)
        .expect("an allocation")
        .order_for(FOOD_ORDER)
        .expect("the food order")
        .target;
    assert_eq!(target, turns);
    assert!(
        !app.world
            .get::<core_sim::LaborAllocation>(band)
            .expect("an allocation")
            .goals
            .contains_key(FOOD),
        "the larder's goal is the order, not a stored goal"
    );
    run_turn(&mut app);
    let cohort = published_cohort(&mut app, id);
    let row = cohort
        .store_rows
        .iter()
        .find(|row| row.good == FOOD)
        .expect("the larder's row");
    assert_eq!(row.goal_value, turns);
    assert!(
        (row.goal - turns as f32 * row.use_per_turn).abs() < 0.01 * row.goal.max(1.0),
        "goal is turns x use: {row:?}"
    );
}
