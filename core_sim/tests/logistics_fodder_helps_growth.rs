//! **FODDER IS SHORT ONLY WHEN A PEN GOES WITHOUT IT.** A tamed herd that roams is never starved by its
//! hay gap, so hay only such herds draw helps them grow and is no shortage: not short, no ask, and it
//! does not hold back what the band can give. A pen's gap counts the whole need (pens and tamed herds
//! eat from one store).

use bevy::prelude::*;

use core_sim::logistics_commands::world_band_goods;
use core_sim::{
    build_test_app, scalar_from_f32, LaborAllocation, PopulationCohort, ResidentBand, FODDER,
};

/// `StoreStatus::HelpsGrowth`'s wire code.
const HELPS_GROWTH: u8 = 7;
/// `StoreStatus::Short`'s wire code.
const SHORT: u8 = 1;
/// The hay the herds draw per turn in every case.
const HAY_DRAWN: f32 = 6.0;
/// The part of it a pen owes where one does.
const PEN_PART: f32 = 4.0;
/// Hay in the store where a giver is wanted.
const STORED: f32 = 100.0;

fn band(app: &mut App) -> Entity {
    app.update();
    app.world
        .query_filtered::<Entity, With<ResidentBand>>()
        .iter(&app.world)
        .next()
        .expect("a band")
}

/// Set the band's hay ledger as the labor pass leaves it, and its store.
fn hay(app: &mut App, band: Entity, need: f32, pen_need: f32, stored: f32) {
    let mut allocation = app
        .world
        .get_mut::<LaborAllocation>(band)
        .expect("a band has an allocation");
    allocation.last_fodder_need = need;
    allocation.last_fodder_drain = need;
    allocation.last_pen_fodder_need = pen_need;
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
    cohort.stores.set(FODDER, scalar_from_f32(stored));
}

fn row(app: &App, band: Entity) -> core_sim::logistics::GoodFigures {
    world_band_goods(&app.world, band)
        .remove(FODDER)
        .expect("a fodder row")
}

#[test]
fn hay_only_a_tamed_herd_draws_is_no_shortage() {
    let mut app = build_test_app();
    let band = band(&mut app);
    hay(&mut app, band, HAY_DRAWN, 0.0, 0.0);
    let empty = row(&app, band);
    assert_eq!(empty.short, 0, "no pen goes without: not short");
    assert_eq!(empty.status.wire_code(), HELPS_GROWTH, "{empty:?}");
    assert!(empty.inputs.use_per_turn > 0.0, "the shown use stays");
    assert!(empty.runout.is_some(), "the shown runout stays");
    assert!(empty.urgency == core_sim::logistics::Urgency::Routine);
    // A band holding hay is not held back from giving it by a draw nothing starves for.
    hay(&mut app, band, HAY_DRAWN, 0.0, STORED);
    let stocked = row(&app, band);
    assert!(
        stocked.give_routine > 0,
        "the giver keeps nothing back for tamed herds: {stocked:?}"
    );
}

/// A small stock and a tamed herd that eats twice that a turn: the stock is being eaten, so it reads
/// `HelpsGrowth`, never `Spare`, yet all of it can still go to a neighbour's pen.
const SMALL_STOCK: f32 = 10.0;
const TAMED_DRAW: f32 = 20.0;

#[test]
fn a_small_stock_a_tamed_herd_eats_reads_helps_growth_not_spare_and_is_all_giveable() {
    let mut app = build_test_app();
    let band = band(&mut app);
    hay(&mut app, band, TAMED_DRAW, 0.0, SMALL_STOCK);
    let figures = row(&app, band);
    assert_eq!(figures.status.wire_code(), HELPS_GROWTH, "{figures:?}");
    assert_eq!(figures.short, 0);
    assert_eq!(figures.give_routine, SMALL_STOCK as u32, "{figures:?}");
}

#[test]
fn a_pen_that_goes_without_makes_the_hay_short_as_before() {
    let mut app = build_test_app();
    let band = band(&mut app);
    hay(&mut app, band, HAY_DRAWN, HAY_DRAWN, 0.0);
    let pens = row(&app, band);
    assert!(pens.short > 0, "{pens:?}");
    assert_eq!(pens.status.wire_code(), SHORT);
}

#[test]
fn pens_and_tamed_herds_together_count_the_whole_need() {
    let mut app = build_test_app();
    let band = band(&mut app);
    // Pens alone owing the whole drawn amount: the control.
    hay(&mut app, band, HAY_DRAWN, HAY_DRAWN, 0.0);
    let whole = row(&app, band).short;
    // A pen owing a part of it, tamed herds the rest: the same short.
    hay(&mut app, band, HAY_DRAWN, PEN_PART, 0.0);
    let mixed = row(&app, band);
    assert_eq!(mixed.short, whole, "the whole need counts: {mixed:?}");
    assert!(mixed.short > 0);
    // The giver is held back by the whole need while a pen is gapped.
    hay(&mut app, band, HAY_DRAWN, PEN_PART, HAY_DRAWN);
    let held = row(&app, band);
    assert!(
        held.give_routine < world_given_when_only_tamed(&mut app, band, HAY_DRAWN, HAY_DRAWN),
        "{held:?}"
    );
}

fn world_given_when_only_tamed(app: &mut App, band: Entity, need: f32, stored: f32) -> u32 {
    hay(app, band, need, 0.0, stored);
    row(app, band).give_routine
}
