//! **What the bench takes out of the store, as a rate** (`systems::bench_input_rate`, issue #1156).
//!
//! The draw is lumpy: a whole item's inputs leave the store the turn it is started. The rate is that
//! draw spread over the turns the crew takes, so every claim here is made against what
//! `advance_crafting` really withdrew.

use std::collections::BTreeMap;

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::{Entity, With};

use core_sim::{
    advance_crafting, bench_input_rate, build_test_app, scalar_from_f32, BandBench, BandEquipment,
    BenchCrew, BenchOrder, EquipmentConfigHandle, MaterialsConfigHandle, PopulationCohort,
    RecipesConfigHandle, ResidentBand,
};

const HIDE: &str = "hide";
const FIBRE: &str = "fibre";
const SLED_RECIPE: &str = "sled";
const TANNING_FRAME_ITEM: &str = "tanning_frame";
const PLAIN_TIER: &str = "plain";
/// Enough of each input that no run below meets a shortage.
const PLENTY: f32 = 100.0;
/// More sleds than any run below can start.
const A_LONG_ORDER: u32 = 50;
/// The hands one sled takes at once, so the crew works one item at a time.
const ONE_ITEMS_CREW: u32 = 2;
/// Turns that hold a whole number of sleds for both crews below: a bare-handed pair takes four turns a
/// sled, a pair at tanning frames one.
const WHOLE_ITEMS_OF_TURNS: u32 = 8;
/// Fixed-point storage against an `f32` rate, over the run.
const TOLERANCE: f32 = 1e-2;

fn by_hand(hands: u32) -> BenchCrew {
    BenchCrew {
        at_tool: 0,
        by_hand: hands,
    }
}

fn at_tool(hands: u32) -> BenchCrew {
    BenchCrew {
        at_tool: hands,
        by_hand: 0,
    }
}

/// A band holding exactly `stock` of each sled input, with one order of `count` sleds worked by `crew`.
fn a_bench_of_sleds(stock: f32, count: u32, crew: BenchCrew) -> (App, Entity) {
    let mut app = build_test_app();
    app.update();
    let band = app
        .world
        .query_filtered::<Entity, With<ResidentBand>>()
        .iter(&app.world)
        .next()
        .expect("the headless world spawns a resident band");
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let mut cohort = app
        .world
        .get_mut::<PopulationCohort>(band)
        .expect("the band has a cohort");
    for (material, axes) in [
        (HIDE, [("toughness", 0.6), ("suppleness", 0.4)]),
        (FIBRE, [("fineness", 0.5), ("strength", 0.5)]),
    ] {
        let held = cohort.stores.material_total(material);
        cohort.stores.take_material(material, axes[0].0, held);
        let readings: BTreeMap<String, f32> = axes
            .iter()
            .map(|(axis, value)| ((*axis).to_string(), *value))
            .collect();
        let key = materials
            .band_key(material, &readings)
            .expect("the shipped table carries this material");
        cohort
            .stores
            .deposit_material(material, key, scalar_from_f32(stock), &readings);
    }
    let mut order = BenchOrder::new(SLED_RECIPE, count);
    order.crew = crew;
    app.world
        .get_mut::<BandBench>(band)
        .expect("a spawned band carries a bench")
        .orders = vec![order];
    (app, band)
}

fn rates(app: &App, band: Entity) -> BTreeMap<String, f32> {
    bench_input_rate(
        app.world.get::<BandBench>(band),
        &[],
        &app.world
            .get::<PopulationCohort>(band)
            .expect("the band has a cohort")
            .stores,
        &app.world.resource::<RecipesConfigHandle>().get(),
        &app.world.resource::<MaterialsConfigHandle>().get(),
        &app.world.resource::<EquipmentConfigHandle>().get(),
        app.world
            .get::<BandEquipment>(band)
            .expect("a spawned band carries an equipment ledger"),
    )
}

fn held(app: &App, band: Entity, material: &str) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .stores
        .material_total(material)
        .to_f32()
}

/// Runs the bench and returns what each sled input lost.
fn lost_over(app: &mut App, band: Entity, turns: u32) -> [f32; 2] {
    let before = [HIDE, FIBRE].map(|material| held(app, band, material));
    for _ in 0..turns {
        app.world.run_system_once(advance_crafting);
    }
    let after = [HIDE, FIBRE].map(|material| held(app, band, material));
    [before[0] - after[0], before[1] - after[1]]
}

fn assert_rate_is_the_draw(app: &mut App, band: Entity) -> [f32; 2] {
    let rate = rates(app, band);
    let lost = lost_over(app, band, WHOLE_ITEMS_OF_TURNS);
    for (material, lost) in [HIDE, FIBRE].into_iter().zip(lost) {
        assert!(lost > 0.0, "fixture: the bench really drew {material}");
        let promised = rate[material] * WHOLE_ITEMS_OF_TURNS as f32;
        assert!(
            (promised - lost).abs() < TOLERANCE,
            "{material}: the rate promises {promised} over {WHOLE_ITEMS_OF_TURNS} turns and the store \
             lost {lost}"
        );
    }
    lost
}

/// The rate over whole items is exactly what the store lost, for a bare-handed crew and for one at
/// tanning frames. The tooled bench draws less a sled, so the book's amount would fail the second half.
#[test]
fn the_rate_is_what_the_store_loses_bare_handed_and_tooled() {
    let (mut app, band) = a_bench_of_sleds(PLENTY, A_LONG_ORDER, by_hand(ONE_ITEMS_CREW));
    let bare = assert_rate_is_the_draw(&mut app, band);

    let (mut app, band) = a_bench_of_sleds(PLENTY, A_LONG_ORDER, at_tool(ONE_ITEMS_CREW));
    app.world
        .get_mut::<BandEquipment>(band)
        .expect("a spawned band carries an equipment ledger")
        .stock(TANNING_FRAME_ITEM, ONE_ITEMS_CREW, PLAIN_TIER, None);
    let tooled = assert_rate_is_the_draw(&mut app, band);
    assert!(
        tooled[0] > bare[0],
        "the tooled crew makes more sleds in the same turns: {tooled:?} against {bare:?}"
    );
}

/// An order whose last item is in hand has set its inputs aside already and takes nothing more; the
/// same order with one more sled to start still does.
#[test]
fn an_order_with_nothing_left_to_start_uses_nothing() {
    for (count, still_draws) in [(1, false), (2, true)] {
        let (mut app, band) = a_bench_of_sleds(PLENTY, count, by_hand(ONE_ITEMS_CREW));
        assert!(rates(&app, band)[HIDE] > 0.0, "before the first draw");
        app.world.run_system_once(advance_crafting);
        assert_eq!(
            app.world
                .get::<BandBench>(band)
                .expect("the bench stands")
                .orders[0]
                .items
                .len(),
            1,
            "fixture: one sled is in flight"
        );
        assert_eq!(
            rates(&app, band).contains_key(HIDE),
            still_draws,
            "an order of {count} with one sled in flight"
        );
    }
}

/// A bench that cannot start an item, or has nobody on it, takes nothing.
#[test]
fn a_bench_that_cannot_run_uses_nothing() {
    let (app, band) = a_bench_of_sleds(0.0, A_LONG_ORDER, by_hand(ONE_ITEMS_CREW));
    assert!(rates(&app, band).is_empty(), "no hide to start with");
    let (app, band) = a_bench_of_sleds(PLENTY, A_LONG_ORDER, BenchCrew::default());
    assert!(rates(&app, band).is_empty(), "nobody at the bench");
}
