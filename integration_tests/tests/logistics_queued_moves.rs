//! **A QUEUED GOODS MOVE IS SHOWN AT ONCE AND CLAMPED TO WHAT WILL ARRIVE (#1079 playtest).**
//!
//! `supply_move` / `supply_fill` queue for the turn's pass. The published stores rows carry the
//! queue as `coming` (receiver) / `leaving` (giver) before the turn resolves, and the commands
//! clamp at queue time to the giver's stock and pack less what is already queued, so "5 coming"
//! is what arrives.

use bevy::prelude::{App, Entity};
use core_sim::logistics_commands::{apply_supply_fill, apply_supply_move};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, scalar_from_f32, split_band_from_parent,
    BandId, FactionId, PopulationCohort, ResidentBand, Scalar, SettleConfig, SimulationConfig,
    SnapshotHistory, TransferCause, TransferDirection, ViewerFaction, FODDER, FOOD,
};

const SEED: u64 = 119_304_647;
const PARENT_WORKERS: f32 = 20.0;
const SPLIT_WORKERS: u32 = 5;
const GIVER_LARDER: f32 = 400.0;
const MOVED: u32 = 5;
const GIVER_HAYLOFT: f32 = 50.0;
/// A larder far past any pack, so the pack is what stops a move.
const BOTTOMLESS_LARDER: f32 = 1_000_000.0;
/// Asked for far past any pack.
const HUGE_ASK: u32 = 500_000;
const OTHER_FACTION: FactionId = FactionId(7);

fn larder(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .stores
        .get(FOOD)
        .to_f32()
}

/// What the pass delivered to (`In`) or took from (`Out`) the band this turn, off its transfer ledger.
fn delivered(app: &App, band: Entity, direction: TransferDirection) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .last_turn_transfer_crossings
        .iter()
        .filter(|c| {
            c.cause == TransferCause::Delivered && c.direction == direction && c.commodity == FOOD
        })
        .map(|c| c.amount)
        .sum()
}

fn set_larder(app: &mut App, band: Entity, food: f32) {
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("band")
        .stores
        .reset_food("dry", scalar_from_f32(food));
}

struct Pair {
    app: App,
    giver: Entity,
    taker: Entity,
    giver_id: BandId,
    taker_id: BandId,
    faction: FactionId,
}

/// Two leaderless bands of one people in reach, the giver fed and the taker empty, a turn between.
fn a_giver_and_an_empty_taker(giver_larder: f32) -> Pair {
    let mut app = build_test_app();
    app.world.resource_mut::<SimulationConfig>().map_seed = SEED;
    app.update();
    let mut query = app
        .world
        .query_filtered::<Entity, bevy::prelude::With<ResidentBand>>();
    let parent = query.iter(&app.world).next().expect("a resident band");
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
    let mut ids = app.world.query::<(Entity, &BandId)>();
    let taker = ids
        .iter(&app.world)
        .find(|(_, id)| **id == split.band)
        .map(|(e, _)| e)
        .expect("the split's band");
    run_turn(&mut app);
    // **These claims are about food.** A militia wants a weapon each (#1077), a want no giver here
    // can answer; none keeps the fills to the larder.
    for band in [parent, taker] {
        app.world
            .get_mut::<core_sim::LaborAllocation>(band)
            .expect("an allocation")
            .militia = 0;
    }
    set_larder(&mut app, parent, giver_larder);
    set_larder(&mut app, taker, 0.0);
    let faction = app
        .world
        .get::<PopulationCohort>(parent)
        .expect("band")
        .faction;
    let giver_id = *app.world.get::<BandId>(parent).expect("id");
    Pair {
        app,
        giver: parent,
        taker,
        giver_id,
        taker_id: split.band,
        faction,
    }
}

/// `(coming, leaving)` of a band's `good` row on a freshly recaptured, round-tripped snapshot.
fn published(app: &mut App, band: BandId, good: &str) -> Option<(u32, u32)> {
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
        .iter()
        .find(|cohort| cohort.band_id == band.0)
        .and_then(|cohort| cohort.store_rows.iter().find(|row| row.good == good))
        .map(|row| (row.coming, row.leaving))
}

fn queued_total(app: &App) -> u32 {
    app.world
        .resource::<core_sim::logistics::LogisticsState>()
        .queued
        .iter()
        .map(|q| q.amount)
        .sum()
}

#[test]
fn a_queued_move_shows_as_coming_and_leaving_before_the_turn_and_arrives_whole() {
    let mut p = a_giver_and_an_empty_taker(GIVER_LARDER);
    let queued = apply_supply_move(
        &mut p.app.world,
        p.faction,
        p.giver_id,
        p.taker_id,
        FOOD,
        MOVED,
    )
    .expect("accepted");
    assert_eq!(queued, MOVED);
    assert_eq!(
        published(&mut p.app, p.taker_id, FOOD).map(|r| r.0),
        Some(MOVED),
        "the receiver's row says what is coming"
    );
    assert_eq!(
        published(&mut p.app, p.giver_id, FOOD).map(|r| r.1),
        Some(MOVED),
        "the giver's row says what is leaving"
    );
    run_turn(&mut p.app);
    assert_eq!(
        published(&mut p.app, p.taker_id, FOOD).map(|r| r.0),
        Some(0)
    );
    assert_eq!(
        published(&mut p.app, p.giver_id, FOOD).map(|r| r.1),
        Some(0)
    );
    assert_eq!(queued_total(&p.app), 0, "the pass drained the queue");
    assert_eq!(
        delivered(&p.app, p.taker, TransferDirection::In),
        MOVED as f32
    );
    assert_eq!(
        delivered(&p.app, p.giver, TransferDirection::Out),
        MOVED as f32
    );
}

#[test]
fn a_receiver_with_no_row_for_the_good_still_shows_what_is_coming() {
    let mut p = a_giver_and_an_empty_taker(GIVER_LARDER);
    // A good only the giver holds: hay, which the empty taker neither holds nor wants.
    p.app
        .world
        .get_mut::<PopulationCohort>(p.giver)
        .expect("band")
        .stores
        .set(FODDER, scalar_from_f32(GIVER_HAYLOFT));
    let taker_goods = core_sim::logistics_commands::world_band_goods(&p.app.world, p.taker);
    assert!(
        !taker_goods.contains_key(FODDER),
        "liveness: the taker has no row for hay"
    );
    apply_supply_move(
        &mut p.app.world,
        p.faction,
        p.giver_id,
        p.taker_id,
        FODDER,
        1,
    )
    .expect("accepted");
    assert_eq!(
        published(&mut p.app, p.taker_id, FODDER).map(|r| r.0),
        Some(1)
    );
}

#[test]
fn two_moves_of_a_good_never_queue_more_than_the_giver_holds() {
    let mut p = a_giver_and_an_empty_taker(MOVED as f32 + 0.5);
    let first = apply_supply_move(
        &mut p.app.world,
        p.faction,
        p.giver_id,
        p.taker_id,
        FOOD,
        MOVED,
    )
    .expect("the first fits");
    let second = apply_supply_move(
        &mut p.app.world,
        p.faction,
        p.giver_id,
        p.taker_id,
        FOOD,
        MOVED,
    );
    assert!(first <= MOVED);
    let total = first + second.clone().unwrap_or(0);
    assert!(
        total as f32 <= larder(&p.app, p.giver),
        "queued {total} of {}",
        larder(&p.app, p.giver)
    );
    assert_eq!(queued_total(&p.app), total);
}

#[test]
fn a_move_heavier_than_the_pack_queues_only_what_fits_and_that_arrives() {
    let mut p = a_giver_and_an_empty_taker(BOTTOMLESS_LARDER);
    let queued = apply_supply_move(
        &mut p.app.world,
        p.faction,
        p.giver_id,
        p.taker_id,
        FOOD,
        HUGE_ASK,
    )
    .expect("some of it fits");
    assert!(
        queued > 0 && queued < HUGE_ASK,
        "the pack caps it: {queued}"
    );
    let again = apply_supply_move(&mut p.app.world, p.faction, p.giver_id, p.taker_id, FOOD, 1);
    assert_eq!(
        again,
        Err(format!(
            "Band {} can carry no more this turn.",
            p.giver_id.0
        ))
    );
    assert_eq!(
        published(&mut p.app, p.taker_id, FOOD).map(|r| r.0),
        Some(queued)
    );
    run_turn(&mut p.app);
    assert_eq!(
        delivered(&p.app, p.taker, TransferDirection::In),
        queued as f32,
        "what was shown coming arrived"
    );
}

#[test]
fn a_fill_after_a_covering_move_queues_nothing() {
    let mut p = a_giver_and_an_empty_taker(GIVER_LARDER);
    let first = apply_supply_fill(&mut p.app.world, p.faction, p.taker_id, None).expect("fills");
    assert!(first > 0, "liveness: the first fill queued");
    let before = queued_total(&p.app);
    let second = apply_supply_fill(&mut p.app.world, p.faction, p.taker_id, None);
    assert!(second.is_err(), "the need is already coming: {second:?}");
    assert_eq!(queued_total(&p.app), before);
}

#[test]
fn another_factions_viewer_does_not_learn_of_the_queue() {
    let mut p = a_giver_and_an_empty_taker(GIVER_LARDER);
    apply_supply_move(
        &mut p.app.world,
        p.faction,
        p.giver_id,
        p.taker_id,
        FOOD,
        MOVED,
    )
    .expect("accepted");
    p.app.world.insert_resource(ViewerFaction(OTHER_FACTION));
    let seen_taker = published(&mut p.app, p.taker_id, FOOD).unwrap_or((0, 0));
    let seen_giver = published(&mut p.app, p.giver_id, FOOD).unwrap_or((0, 0));
    assert_eq!(seen_taker, (0, 0));
    assert_eq!(seen_giver, (0, 0));
}
