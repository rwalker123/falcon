//! **The bench runs several orders at once, sim-staffed, capped per item, materials set aside per
//! item** (#873, `.claude/rules/core_sim/crafting.md` -> "The queue" and "Staffing").
//!
//! Every fixture states the hands the band has (`working`) and the stock it holds, queues orders on
//! the bench component, restaffs the band (the same call every bench command makes) and reads what the
//! staffing dealt off the orders. The wire claims read the ENCODED frame.

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::{App, Entity, With};

use core_sim::auto_craft::auto_craft_fill;
use core_sim::staffing::restaff_band;
use core_sim::{
    advance_crafting, build_test_app, recapture_snapshot_in_place, scalar_from_f32, BandBench,
    BandEquipment, BenchOrder, BuildSource, KeepingIssue, LaborAllocation, LeaderKind, LocalStore,
    MaterialsConfigHandle, PopulationCohort, ResidentBand, SimulationTick, SnapshotHistory,
    SourcePriority,
};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;
use std::collections::BTreeMap;

const SLED: &str = "sled";
const BASKETS: &str = "baskets";
const SPEARS: &str = "spears";
const HIDE: &str = "hide";
const FIBRE: &str = "fibre";
const BONE: &str = "bone";
/// The bench tool that bounds hide.
const TANNING_FRAME: &str = "tanning_frame";
const PLAIN_TIER: &str = "plain";
/// Stock enough for any number of items used here.
const PLENTY: f32 = 400.0;
/// One sled's fibre (the recipe's stated amount, the bare hand's efficiency being 1.0).
const FIBRE_PER_SLED: f32 = 2.0;
const HIDE_PER_SLED: f32 = 2.0;
const HIDE_AXES: [(&str, f32); 2] = [("toughness", 0.6), ("suppleness", 0.5)];
const FIBRE_AXES: [(&str, f32); 2] = [("fineness", 0.5), ("strength", 0.5)];
const BONE_AXES: [(&str, f32); 2] = [("density", 0.5), ("length", 0.5)];

fn bank(app: &mut App, band: Entity, material: &str, amount: f32, axes: &[(&str, f32)]) {
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let readings: BTreeMap<String, f32> = axes
        .iter()
        .map(|(axis, value)| ((*axis).to_string(), *value))
        .collect();
    let key = materials
        .band_key(material, &readings)
        .expect("the shipped table carries this material");
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .stores
        .deposit_material(material, key, scalar_from_f32(amount), &readings);
}

/// A band with exactly `hands` working-age people, no rows, no gear, no stock and an empty bench.
fn world(hands: u32) -> (App, Entity) {
    let mut app = build_test_app();
    app.update();
    let band = app
        .world
        .query_filtered::<Entity, With<ResidentBand>>()
        .iter(&app.world)
        .next()
        .expect("the headless world spawns a resident band");
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.working = scalar_from_f32(hands as f32);
        cohort.children = scalar_from_f32(0.0);
        cohort.elders = scalar_from_f32(0.0);
        cohort.stores.clear_materials();
    }
    *app.world.get_mut::<BandEquipment>(band).unwrap() = BandEquipment::default();
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .clear();
    *app.world.get_mut::<BandBench>(band).unwrap() = BandBench::default();
    (app, band)
}

fn queue(app: &mut App, band: Entity, recipe: &str, count: u32, priority: SourcePriority) {
    let mut bench = app.world.get_mut::<BandBench>(band).unwrap();
    let mut order = BenchOrder::new(recipe, count);
    order.priority = priority;
    bench.orders.push(order);
}

fn staff(app: &mut App, band: Entity) {
    restaff_band(&mut app.world, band);
}

fn bench(app: &App, band: Entity) -> &BandBench {
    app.world.get::<BandBench>(band).unwrap()
}

fn total(app: &App, band: Entity, material: &str) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .unwrap()
        .stores
        .material_total(material)
        .to_f32()
}

fn work_the_bench(app: &mut App) {
    app.world.run_system_once(advance_crafting);
}

/// **1. Every workable order runs at once, and a High order is filled to its cap before a Normal order
/// gets anyone.**
#[test]
fn a_high_order_is_filled_before_a_normal_order_gets_a_crafter() {
    // The High order's cap is eight (four items at two each); one hand more opens the Normal order.
    let (mut app, band) = world(9);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    queue(&mut app, band, SLED, 4, SourcePriority::Normal);
    queue(&mut app, band, BASKETS, 4, SourcePriority::High);
    staff(&mut app, band);
    let orders = &bench(&app, band).orders;
    assert_eq!(
        orders[0].crew.total(),
        1,
        "the Normal order has its first crafter and no more"
    );
    assert_eq!(orders[1].crew.total(), 8, "the High order is at its cap");
    // Liveness: both really work in one turn.
    work_the_bench(&mut app);
    let orders = &bench(&app, band).orders;
    assert!(
        orders.iter().all(|order| !order.items.is_empty()),
        "both orders started an item the same turn"
    );
}

/// **2. The cap: Baskets x2 (2 per item) with 6 spare hands takes 4 and works 2 items side by side;
/// a Spears x1 order never takes more than 1 however many hands are idle.**
#[test]
fn an_order_takes_at_most_crafters_per_item_times_its_items() {
    let (mut app, band) = world(6);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    queue(&mut app, band, BASKETS, 2, SourcePriority::Normal);
    staff(&mut app, band);
    let order = &bench(&app, band).orders[0];
    assert_eq!(
        (order.crew.total(), order.crew_cap),
        (4, 4),
        "2 per item x 2 items"
    );
    work_the_bench(&mut app);
    assert_eq!(
        bench(&app, band).orders[0].items.len(),
        2,
        "two items side by side"
    );

    let (mut app, band) = world(9);
    bank(&mut app, band, BONE, PLENTY, &BONE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    queue(&mut app, band, SPEARS, 1, SourcePriority::Normal);
    staff(&mut app, band);
    assert_eq!(
        bench(&app, band).orders[0].crew.total(),
        1,
        "one spear, one crafter, however many hands are idle"
    );
}

/// **3. Set-aside is all or nothing**: an order short of one input starts nothing, sets nothing aside
/// and takes nobody; a batch whose stock covers 1 of 3 items starts 1 and its cap is
/// `crafters_per_item x 1`.
#[test]
fn an_item_is_set_aside_whole_or_not_at_all() {
    let (mut app, band) = world(10);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    queue(&mut app, band, SLED, 3, SourcePriority::Normal);
    staff(&mut app, band);
    work_the_bench(&mut app);
    let order = &bench(&app, band).orders[0];
    assert_eq!(
        (order.crew.total(), order.crew_cap, order.items.len()),
        (0, 0, 0)
    );
    assert_eq!(
        total(&app, band, HIDE),
        PLENTY,
        "the hide it had was not touched"
    );

    // Fibre for exactly one sled of three.
    let (mut app, band) = world(10);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, FIBRE_PER_SLED + 0.5, &FIBRE_AXES);
    queue(&mut app, band, SLED, 3, SourcePriority::Normal);
    staff(&mut app, band);
    assert_eq!(
        bench(&app, band).orders[0].crew_cap,
        2,
        "crafters per item x one item"
    );
    work_the_bench(&mut app);
    assert_eq!(bench(&app, band).orders[0].items.len(), 1);
    assert_eq!(total(&app, band, HIDE), PLENTY - HIDE_PER_SLED);
    assert_eq!(
        total(&app, band, FIBRE),
        0.5,
        "exactly one item's fibre left the store"
    );
}

/// **4. No deadlock**: two orders that both need hide + fibre with stock for exactly one item - the
/// higher-ranked order starts one, the other holds nothing and takes nobody, and the next turn is
/// consistent.
#[test]
fn two_orders_short_of_one_pile_do_not_both_claim_it() {
    let (mut app, band) = world(10);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, FIBRE_PER_SLED, &FIBRE_AXES);
    queue(&mut app, band, SLED, 2, SourcePriority::Normal);
    queue(&mut app, band, SLED, 2, SourcePriority::High);
    staff(&mut app, band);
    let orders = &bench(&app, band).orders;
    assert_eq!(
        orders[1].crew_cap, 2,
        "the High order is credited the one item"
    );
    assert_eq!(
        orders[0].crew_cap, 0,
        "the Normal order is not credited the same fibre"
    );
    assert_eq!(orders[0].crew.total(), 0);
    work_the_bench(&mut app);
    let orders = &bench(&app, band).orders;
    assert_eq!((orders[1].items.len(), orders[0].items.len()), (1, 0));
    // Next turn: restaff and work again - nothing new is claimed, nothing deadlocks.
    staff(&mut app, band);
    work_the_bench(&mut app);
    let orders = &bench(&app, band).orders;
    assert_eq!((orders[1].items.len(), orders[0].items.len()), (1, 0));
    assert_eq!(orders[0].crew.total(), 0);
}

/// **5. Cancelling returns what the order holds**: the store's totals and batch readings are exactly
/// what they were before the set-aside.
#[test]
fn removing_an_order_returns_its_set_aside_exactly() {
    let (mut app, band) = world(6);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    let before: LocalStore = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .stores
        .clone();
    queue(&mut app, band, SLED, 2, SourcePriority::Normal);
    staff(&mut app, band);
    work_the_bench(&mut app);
    assert!(
        total(&app, band, HIDE) < PLENTY,
        "liveness: items were set aside"
    );
    let mut removed = app
        .world
        .get_mut::<BandBench>(band)
        .unwrap()
        .remove_order(0)
        .expect("the order is on the queue");
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
    removed.return_set_aside(&mut cohort.stores);
    assert_eq!(
        cohort.stores, before,
        "the store is what it was, to the bit"
    );
}

/// **6. One tool, two orders**: the High order's crafter holds the tanning frame (the tool's rate and
/// grade ceiling, one wear on completion); the other works by hand at the material's bare rate.
#[test]
fn one_tool_goes_to_the_higher_order_and_the_other_works_by_hand() {
    let (mut app, band) = world(3);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    app.world
        .get_mut::<BandEquipment>(band)
        .unwrap()
        .stock(TANNING_FRAME, 1, PLAIN_TIER, None);
    queue(&mut app, band, SLED, 4, SourcePriority::Normal);
    queue(&mut app, band, SLED, 1, SourcePriority::High);
    staff(&mut app, band);
    let orders = &bench(&app, band).orders;
    assert_eq!(
        (orders[1].crew.at_tool, orders[1].crew.by_hand),
        (1, 1),
        "one of the High order's two crafters holds the frame"
    );
    assert_eq!(
        (orders[0].crew.at_tool, orders[0].crew.by_hand),
        (0, 1),
        "the other works by hand"
    );
    work_the_bench(&mut app);
    let orders = &bench(&app, band).orders;
    assert!(
        orders[1].items[0].drawn.at_tool,
        "set aside with the tool in hand"
    );
    assert!(!orders[0].items[0].drawn.at_tool, "set aside by hand");
    assert!(
        orders[1].items[0].progress > orders[0].items[0].progress,
        "the tool's craft speed beats the bare hand's: {:?} vs {:?}",
        orders[1].items[0].progress,
        orders[0].items[0].progress
    );
}

/// **7. A paused order keeps its items' progress and piles, and resumes.**
#[test]
fn an_order_with_no_crew_keeps_its_items_and_resumes() {
    let (mut app, band) = world(2);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    queue(&mut app, band, SLED, 4, SourcePriority::Normal);
    staff(&mut app, band);
    work_the_bench(&mut app);
    let progress = bench(&app, band).orders[0].progress_total();
    let hide = total(&app, band, HIDE);
    assert!(
        progress > scalar_from_f32(0.0),
        "liveness: an item is in flight and worked"
    );
    // Nobody is on it this turn.
    let crew = bench(&app, band).orders[0].crew;
    app.world.get_mut::<BandBench>(band).unwrap().orders[0].crew = Default::default();
    work_the_bench(&mut app);
    assert_eq!(
        bench(&app, band).orders[0].progress_total(),
        progress,
        "progress paused"
    );
    assert_eq!(total(&app, band, HIDE), hide, "no new pile was cut");
    assert_eq!(bench(&app, band).orders[0].items.len(), 1);
    // Staffed again: it resumes.
    app.world.get_mut::<BandBench>(band).unwrap().orders[0].crew = crew;
    work_the_bench(&mut app);
    assert!(bench(&app, band).orders[0].progress_total() > progress);
}

/// **10. Auto-craft adds no order while a workable order is below its cap; with room it adds one
/// even when no hand is idle** (the labor passes decide who crews it).
#[test]
fn auto_craft_adds_nothing_while_an_order_is_below_its_cap() {
    // One hand, an order that could take six: it is below its cap, so the bench has no room.
    let (mut app, band) = world(1);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    queue(&mut app, band, SLED, 3, SourcePriority::Normal);
    app.world.get_mut::<BandBench>(band).unwrap().auto = true;
    staff(&mut app, band);
    assert!(!auto_craft_fill(&mut app.world, band));
    assert_eq!(bench(&app, band).orders.len(), 1);
    // Plenty of hands but the order's crew cleared by hand: still below its cap, still no room.
    let (mut app, band) = world(20);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    queue(&mut app, band, SLED, 3, SourcePriority::Normal);
    app.world.get_mut::<BandBench>(band).unwrap().auto = true;
    staff(&mut app, band);
    app.world.get_mut::<BandBench>(band).unwrap().orders[0].crew = Default::default();
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "an order below its cap means the bench has no room for another"
    );
    assert_eq!(bench(&app, band).orders.len(), 1);
}

/// **12. The encoded frame carries each order's priority, crew, cap, per-item crew, items in flight,
/// rate and set-aside, and the bench's `workers` and `setAside` agree with the sim.**
#[test]
fn the_encoded_frame_carries_the_staffed_orders() {
    let (mut app, band) = world(8);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    queue(&mut app, band, SLED, 3, SourcePriority::Low);
    queue(&mut app, band, BASKETS, 3, SourcePriority::High);
    staff(&mut app, band);
    work_the_bench(&mut app);
    recapture_snapshot_in_place(&mut app.world);
    let tick = app.world.resource::<SimulationTick>().0;
    let _ = tick;
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let band_id = app.world.get::<core_sim::BandId>(band).unwrap().0;
    let cohort = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.population())
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .find(|cohort| cohort.bandId() == band_id)
        .expect("the band is published");
    let published = cohort.bench().expect("the bench row");
    let sim = bench(&app, band);
    assert_eq!(published.workers(), sim.crew_total());
    assert!(
        published.workers() > 0,
        "liveness: somebody is at the bench"
    );
    let rows = published.orders().expect("the orders ride the bench");
    assert_eq!(rows.len(), sim.orders.len());
    for (index, row) in rows.iter().enumerate() {
        let order = &sim.orders[index];
        assert_eq!(row.crewAtTool(), order.crew.at_tool);
        assert_eq!(row.crewByHand(), order.crew.by_hand);
        assert_eq!(row.crewCap(), order.crew_cap);
        assert_eq!(
            row.crewPerItem(),
            2,
            "sled and baskets both take two per item"
        );
        assert_eq!(row.itemsInFlight() as usize, order.items.len());
        assert!(row.ratePerTurn() > 0.0, "a crewed order publishes its rate");
        assert!(row.drawnInputs().is_some_and(|rows| !rows.is_empty()));
    }
    assert_eq!(rows.get(0).priority(), fb::SourcePriority::Low);
    assert_eq!(rows.get(1).priority(), fb::SourcePriority::High);
    let set_aside_hide: f32 = published
        .setAside()
        .expect("setAside")
        .iter()
        .filter(|row| row.materialId() == Some(HIDE))
        .map(|row| row.amount())
        .sum();
    assert!(
        (set_aside_hide - (PLENTY - total(&app, band, HIDE))).abs() < 1e-3,
        "setAside is what left the store: {set_aside_hide}"
    );
}

/// **10 (positive half). With idle hands and every workable order at its cap (here: none workable),
/// auto-craft adds exactly ONE order, and the band is restaffed so it takes the idle hands at once.**
#[test]
fn auto_craft_adds_exactly_one_order_when_crafters_are_free() {
    const HOES: &str = "hoes";
    let (mut app, band) = world(20);
    bank(&mut app, band, BONE, PLENTY, &BONE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.last_pool_toe.clear();
        allocation.last_keeping_issued = vec![KeepingIssue {
            source: BuildSource::Patch(bevy::prelude::UVec2::new(2, 3)),
            item: HOES.to_string(),
            units: 0.0,
            required: 3.0,
        }];
    }
    app.world.get_mut::<BandBench>(band).unwrap().auto = true;
    staff(&mut app, band);
    assert!(
        auto_craft_fill(&mut app.world, band),
        "idle hands and nothing to work: one order"
    );
    assert_eq!(bench(&app, band).orders.len(), 1);
    assert!(
        bench(&app, band).orders[0].crew.total() > 0,
        "the band was restaffed: the new order took hands this turn"
    );
    // The one order is at its cap and the item is already queued: nothing more is added.
    assert!(!auto_craft_fill(&mut app.world, band));
    assert_eq!(bench(&app, band).orders.len(), 1);
}

// ---------------------------------------------------------------------------------------------
// WHY AUTO-CRAFT HAS NOT STARTED THE TOP SUGGESTION (`BenchState.autoWaitReason`)
// ---------------------------------------------------------------------------------------------

const HOES: &str = "hoes";
/// The lead of the reason a crewless order publishes when every staffable hand was dealt first.
const EVERY_HAND_NEEDED_FIRST: &str = "Every hand is needed first";
/// The scouting range the fixture states: more tiles than the band has hands, so every staffable
/// hand scouts.
const SCOUTING_RANGE_WANTING_EVERY_HAND: u32 = 9;
/// A scouting range the band's hands more than cover.
const SCOUTING_RANGE_LEAVING_HANDS: u32 = 2;
/// The keeping line the fixture leaves short, which makes `hoes` the top suggestion.
const HOES_REQUIRED: f32 = 3.0;

/// What the encoded frame says about one band's auto bench.
struct WaitFrame {
    reason: String,
    idle_workers: u32,
    /// `(itemId, displayName)` of the published suggestions, in rank order.
    suggestions: Vec<(String, String)>,
    /// `(outputItemId, suggested, reason)` of every published offer.
    offers: Vec<(String, bool, String)>,
    orders: usize,
    /// `(blockedReason, crewAtTool + crewByHand)` of each published order.
    order_rows: Vec<(String, u32)>,
}

fn read_wait_frame(app: &mut App, band: Entity) -> WaitFrame {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let band_id = app.world.get::<core_sim::BandId>(band).unwrap().0;
    let cohort = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.population())
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .find(|cohort| cohort.bandId() == band_id)
        .expect("the band is published");
    let bench = cohort.bench().expect("the bench row");
    WaitFrame {
        reason: bench.autoWaitReason().unwrap_or_default().to_string(),
        idle_workers: cohort.idleWorkers(),
        suggestions: cohort
            .craftSuggestions()
            .map(|rows| {
                rows.iter()
                    .map(|row| {
                        (
                            row.itemId().unwrap_or_default().to_string(),
                            row.displayName().unwrap_or_default().to_string(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default(),
        offers: cohort
            .craftOffers()
            .map(|rows| {
                rows.iter()
                    .map(|row| {
                        (
                            row.outputItemId().unwrap_or_default().to_string(),
                            row.suggested(),
                            row.reason().unwrap_or_default().to_string(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default(),
        orders: bench.orders().map_or(0, |rows| rows.len()),
        order_rows: bench
            .orders()
            .map(|rows| {
                rows.iter()
                    .map(|row| {
                        (
                            row.blockedReason().unwrap_or_default().to_string(),
                            row.crewAtTool() + row.crewByHand(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default(),
    }
}

/// An auto band whose top suggestion is `hoes` (a short keeping line), `hands` working-age people,
/// and a scouting range of `scouting_range` tiles (0 = none), which the staffing deals first.
fn auto_band(hands: u32, scouting_range: u32, stocked: bool) -> (App, Entity) {
    let (mut app, band) = world(hands);
    if stocked {
        bank(&mut app, band, BONE, PLENTY, &BONE_AXES);
        bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    }
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.last_pool_toe.clear();
        allocation.last_keeping_issued = vec![KeepingIssue {
            source: BuildSource::Patch(bevy::prelude::UVec2::new(2, 3)),
            item: HOES.to_string(),
            units: 0.0,
            required: HOES_REQUIRED,
        }];
        allocation.set_scouting_range(scouting_range, None);
    }
    app.world.get_mut::<BandBench>(band).unwrap().auto = true;
    staff(&mut app, band);
    (app, band)
}

/// **Ray's case: every hand is taken before the bench is dealt any.** Auto still queues the top
/// suggestion; the order has no crafter and its `blockedReason` names what took the hands.
#[test]
fn auto_queues_with_no_hand_to_spare_and_the_order_names_what_took_the_hands() {
    let (mut app, band) = auto_band(6, SCOUTING_RANGE_WANTING_EVERY_HAND, true);
    assert!(
        auto_craft_fill(&mut app.world, band),
        "no idle hand is not a reason to hold the order back"
    );
    let frame = read_wait_frame(&mut app, band);
    assert_eq!(frame.idle_workers, 0, "liveness: every hand is spoken for");
    assert_eq!(frame.orders, 1, "the auto order is on the bench");
    let (reason, crew) = frame.order_rows[0].clone();
    assert_eq!(crew, 0, "it got no crafter");
    let scouts = app
        .world
        .get::<BandBench>(band)
        .unwrap()
        .first_call
        .scouting;
    assert!(scouts > 0, "liveness: the scouts took hands");
    assert_eq!(
        reason,
        format!("{EVERY_HAND_NEEDED_FIRST}: {scouts} scouting")
    );
    assert_eq!(frame.reason, "", "auto is not blocked on a suggestion");
}

/// **Control: with hands to spare the same auto order is queued and crewed**, and says nothing.
#[test]
fn auto_with_hands_to_spare_queues_a_crewed_order() {
    let (mut app, band) = auto_band(6, SCOUTING_RANGE_LEAVING_HANDS, true);
    assert!(auto_craft_fill(&mut app.world, band));
    let frame = read_wait_frame(&mut app, band);
    assert_eq!(frame.orders, 1);
    let (reason, crew) = frame.order_rows[0].clone();
    assert!(crew > 0, "the order took a crafter");
    assert_eq!(reason, "");
}

/// **Anti-flood: an auto order that got no crafter blocks a second one.**
#[test]
fn an_uncrewed_auto_order_blocks_another() {
    let (mut app, band) = auto_band(6, SCOUTING_RANGE_WANTING_EVERY_HAND, true);
    assert!(auto_craft_fill(&mut app.world, band));
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "the uncrewed order is below its cap: the bench has no room"
    );
    assert_eq!(bench(&app, band).orders.len(), 1);
}

/// **A top suggestion short of a material reads `<Name>: <that offer's own reason>`.**
#[test]
fn auto_blocked_on_a_short_suggestion_publishes_the_offers_own_reason() {
    let (mut app, band) = auto_band(6, 0, false);
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "nothing drawable: no order"
    );
    let frame = read_wait_frame(&mut app, band);
    let (item, name) = frame
        .suggestions
        .first()
        .cloned()
        .expect("liveness: a suggestion is published");
    let offer_reason = frame
        .offers
        .iter()
        .find(|(output, suggested, _)| output == &item && *suggested)
        .map(|(_, _, reason)| reason.clone())
        .expect("the suggested offer of the item");
    assert!(
        offer_reason.starts_with("Short") || offer_reason.starts_with("Needs"),
        "liveness: the top suggestion's offer is refused, got {offer_reason:?}"
    );
    assert_eq!(frame.reason, format!("{name}: {offer_reason}"));
}

/// **With auto off the reason is empty, whatever the band is short of.**
#[test]
fn auto_off_publishes_no_wait_reason() {
    let (mut app, band) = auto_band(6, SCOUTING_RANGE_WANTING_EVERY_HAND, true);
    app.world.get_mut::<BandBench>(band).unwrap().auto = false;
    let frame = read_wait_frame(&mut app, band);
    assert!(
        !frame.suggestions.is_empty(),
        "liveness: the same band has a suggestion"
    );
    assert_eq!(frame.reason, "");
}

/// The forage kit item: kitted hold heads are dealt in pass 1b, ahead of the bench's first crafter.
const BASKETS_ITEM: &str = "baskets";
/// More baskets than any fixture band has hands, so the shelf never limits a kitted head.
const BASKETS_ON_THE_SHELF: u32 = 40;
/// Extra hands past a hold crew in the control band.
const HANDS_BEYOND_THE_HOLD_CREW: u32 = 4;

/// An auto band (top suggestion `hoes`) with `hands` people, a shelf of baskets and ONE forage row on
/// the nearest patch, staffed. Returns the row's hold crew (the heads pass 1b deals it).
fn auto_band_with_a_kitted_forage_row(hands: u32) -> (App, Entity, u32) {
    let (mut app, band) = auto_band(hands, 0, true);
    let band_tile = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .current_tile;
    let band_pos = app.world.get::<core_sim::Tile>(band_tile).unwrap().position;
    let patch = app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .keys()
        .copied()
        .min_by_key(|tile| {
            (
                tile.x.abs_diff(band_pos.x) + tile.y.abs_diff(band_pos.y),
                tile.x,
                tile.y,
            )
        })
        .expect("the world has forage patches");
    app.world.get_mut::<BandEquipment>(band).unwrap().stock(
        BASKETS_ITEM,
        BASKETS_ON_THE_SHELF,
        PLAIN_TIER,
        None,
    );
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .set_assignment(
            core_sim::LaborTarget::Forage {
                tile: patch,
                floor: 0.5,
                species: None,
                take_species: core_sim::TakeSelection::EVERYTHING,
            },
            hands,
            hands,
            None,
        );
    staff(&mut app, band);
    let hold = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .map(|row| row.staffing.hold_crew)
        .sum();
    (app, band, hold)
}

/// **Ray's case: kitted hold crews take every staffable hand.** Auto still queues the top suggestion;
/// the order has no crafter and its `blockedReason` names the hold crews, counted off the staffing.
#[test]
fn a_hold_crew_that_takes_every_hand_is_named_on_the_uncrewed_auto_order() {
    // Learn the row's hold crew on a roomy band, then give a band exactly that many hands.
    let (_, _, hold) = auto_band_with_a_kitted_forage_row(HANDS_BEYOND_THE_HOLD_CREW * 4);
    assert!(hold > 0, "liveness: a kitted row holds a crew");
    let (mut app, band, same_hold) = auto_band_with_a_kitted_forage_row(hold);
    assert_eq!(
        same_hold, hold,
        "the hold crew does not depend on the pool here"
    );
    assert!(auto_craft_fill(&mut app.world, band), "auto queues anyway");
    let frame = read_wait_frame(&mut app, band);
    assert_eq!(frame.idle_workers, 0, "liveness: no hand is idle");
    assert_eq!(frame.orders, 1, "the auto order is on the bench");
    let (reason, crew) = frame.order_rows[0].clone();
    assert_eq!(crew, 0, "the hold crew took every hand before the bench");
    assert_eq!(
        reason,
        format!("{EVERY_HAND_NEEDED_FIRST}: {hold} holding rows")
    );
}

/// **Control: the same row with hands to spare leaves the order a crafter**, and nothing is blocked.
#[test]
fn a_hold_crew_that_leaves_a_hand_leaves_the_auto_order_a_crafter() {
    let (_, _, hold) = auto_band_with_a_kitted_forage_row(HANDS_BEYOND_THE_HOLD_CREW * 4);
    let (mut app, band, _) = auto_band_with_a_kitted_forage_row(hold + HANDS_BEYOND_THE_HOLD_CREW);
    assert!(auto_craft_fill(&mut app.world, band));
    let frame = read_wait_frame(&mut app, band);
    assert_eq!(frame.orders, 1);
    let (reason, crew) = frame.order_rows[0].clone();
    assert!(crew > 0, "the order took a crafter");
    assert_eq!(reason, "");
}

// ---------------------------------------------------------------------------------------------
// A High bench order takes its FIRST crafter ahead of the hold crews, and the row that paid says so.
// ---------------------------------------------------------------------------------------------

/// The recipes the High-order fixtures queue; both draw only bone, fibre and hide, which the band banks.
const FIRST_ORDER_RECIPE: &str = "hoes";
const SECOND_ORDER_RECIPE: &str = "traps";
/// Items per fixture order: enough that no order's cap is one crafter.
const ITEMS_PER_ORDER: u32 = 3;
/// The kind the encoded forage row publishes.
const FORAGE_KIND: &str = "forage";
/// The reason's name for a High opener's hands.
const HIGH_CRAFTING_WORD: &str = "crafting";

/// What the encoded frame says about the forage row and the bench orders.
struct FirstFrame {
    /// `(workers, handsToBench)` of the forage row.
    forage: (u32, String),
    /// `handsToBench` of every published row.
    every_hands_to_bench: Vec<String>,
    /// `(displayName, crew, blockedReason)` per order, queue order.
    orders: Vec<(String, u32, String)>,
}

fn read_first_frame(app: &mut App, band: Entity) -> FirstFrame {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let band_id = app.world.get::<core_sim::BandId>(band).unwrap().0;
    let cohort = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.population())
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .find(|cohort| cohort.bandId() == band_id)
        .expect("the band is published");
    let rows = cohort.laborAssignments().expect("the labor rows");
    let forage = rows
        .iter()
        .find(|row| row.kind() == Some(FORAGE_KIND))
        .map(|row| {
            (
                row.workers(),
                row.handsToBench().unwrap_or_default().to_string(),
            )
        })
        .unwrap_or_default();
    let bench = cohort.bench().expect("the bench row");
    FirstFrame {
        forage,
        every_hands_to_bench: rows
            .iter()
            .map(|row| row.handsToBench().unwrap_or_default().to_string())
            .collect(),
        orders: bench
            .orders()
            .map(|rows| {
                rows.iter()
                    .map(|row| {
                        (
                            row.displayName().unwrap_or_default().to_string(),
                            row.crewAtTool() + row.crewByHand(),
                            row.blockedReason().unwrap_or_default().to_string(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default(),
    }
}

/// A hold-crew band (exactly `hold` hands plus `spare`) with the given orders queued and staffed.
fn hold_band_with_orders(spare: u32, orders: &[(&str, SourcePriority)]) -> (App, Entity, u32) {
    let (_, _, hold) = auto_band_with_a_kitted_forage_row(HANDS_BEYOND_THE_HOLD_CREW * 4);
    assert!(hold > 0, "liveness: a kitted row holds a crew");
    let (mut app, band, _) = auto_band_with_a_kitted_forage_row(hold + spare);
    app.world.get_mut::<BandBench>(band).unwrap().auto = false;
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    for (recipe, priority) in orders {
        queue(&mut app, band, recipe, ITEMS_PER_ORDER, *priority);
    }
    staff(&mut app, band);
    (app, band, hold)
}

/// **1. A High order takes its crafters off the hold crew, and the row names the order.**
#[test]
fn a_high_order_takes_a_hand_from_the_hold_crew_and_the_row_names_it() {
    let (mut app, band, hold) =
        hold_band_with_orders(0, &[(FIRST_ORDER_RECIPE, SourcePriority::High)]);
    let frame = read_first_frame(&mut app, band);
    let (name, crew, reason) = frame.orders[0].clone();
    assert_eq!(crew, 2, "the High order is filled to its cap");
    assert_eq!(reason, "");
    assert_eq!(frame.forage.0, hold - 2, "the hold crew gave up two hands");
    assert_eq!(frame.forage.1, format!("2 to the {name} order"));
}

/// **2. Control: the same band with the order at Normal gives it nobody.**
#[test]
fn a_normal_order_takes_no_hand_from_the_hold_crew() {
    let (mut app, band, hold) =
        hold_band_with_orders(0, &[(FIRST_ORDER_RECIPE, SourcePriority::Normal)]);
    let frame = read_first_frame(&mut app, band);
    let (_, crew, reason) = frame.orders[0].clone();
    assert_eq!(crew, 0, "a Normal order waits behind the hold crew");
    assert!(
        reason.starts_with(EVERY_HAND_NEEDED_FIRST),
        "got {reason:?}"
    );
    assert_eq!(frame.forage.0, hold);
    assert_eq!(frame.forage.1, "");
}

/// **3. Two High orders each take one hand, and the row names both in bench order.**
#[test]
fn two_high_orders_each_take_one_hand_and_the_row_names_both() {
    let (mut app, band, hold) = hold_band_with_orders(
        0,
        &[
            (FIRST_ORDER_RECIPE, SourcePriority::High),
            (SECOND_ORDER_RECIPE, SourcePriority::High),
        ],
    );
    let frame = read_first_frame(&mut app, band);
    assert_eq!(frame.orders[0].1, 1, "the first order has one crafter");
    assert_eq!(frame.orders[1].1, 1, "the second order has one crafter");
    assert_eq!(frame.forage.0, hold - 2);
    assert_eq!(
        frame.forage.1,
        format!(
            "1 to the {} order, 1 to the {} order",
            frame.orders[0].0, frame.orders[1].0
        )
    );
}

/// **3b. A band that gains a leader leaves the leaderless bench state behind.** The leaderless
/// passes write `first_call` and `hold_losses`; the leader's deal writes neither, so they must be
/// cleared when it restaffs, or the wire keeps publishing the last leaderless values.
#[test]
fn a_band_that_gains_a_leader_publishes_no_leaderless_bench_state() {
    let (mut app, band, _) = hold_band_with_orders(
        0,
        &[
            (FIRST_ORDER_RECIPE, SourcePriority::High),
            (SECOND_ORDER_RECIPE, SourcePriority::High),
        ],
    );
    let before = read_first_frame(&mut app, band);
    assert!(
        before
            .every_hands_to_bench
            .iter()
            .any(|text| !text.is_empty()),
        "liveness: the leaderless deal published a hands-to-bench line"
    );
    assert!(
        !bench(&app, band).hold_losses.is_empty() && bench(&app, band).first_call.pool > 0,
        "liveness: the leaderless deal wrote first_call and hold_losses"
    );
    core_sim::give_band_leader(&mut app.world, band, Some("Orrin"), LeaderKind::Chief, 1);
    staff(&mut app, band);
    assert!(
        bench(&app, band).hold_losses.is_empty(),
        "the leader's deal leaves no hold losses"
    );
    assert_eq!(bench(&app, band).first_call, Default::default());
    let after = read_first_frame(&mut app, band);
    assert!(
        after.every_hands_to_bench.iter().all(String::is_empty),
        "no hands-to-bench text for a led band: {:?}",
        after.every_hands_to_bench
    );
}

/// **4. A High order with hands to spare is crewed and no row paid for it.**
#[test]
fn a_high_order_with_hands_to_spare_costs_no_row_anything() {
    let (mut app, band, hold) = hold_band_with_orders(
        HANDS_BEYOND_THE_HOLD_CREW,
        &[(FIRST_ORDER_RECIPE, SourcePriority::High)],
    );
    let frame = read_first_frame(&mut app, band);
    assert!(frame.orders[0].1 >= 1, "the High order is crewed");
    assert!(frame.forage.0 >= hold, "the hold crew is whole");
    assert!(
        frame.every_hands_to_bench.iter().all(String::is_empty),
        "no row gave a hand up: {:?}",
        frame.every_hands_to_bench
    );
}

/// **5. A crewless Normal order behind a High opener names the opener in its reason.**
#[test]
fn a_crewless_normal_order_names_the_high_crafting_ahead_of_it() {
    let (mut app, band, _) = hold_band_with_orders(
        0,
        &[
            (FIRST_ORDER_RECIPE, SourcePriority::High),
            (SECOND_ORDER_RECIPE, SourcePriority::Normal),
        ],
    );
    let frame = read_first_frame(&mut app, band);
    assert_eq!(frame.orders[1].1, 0, "the Normal order has no crafter");
    let first_call = app.world.get::<BandBench>(band).unwrap().first_call;
    assert_eq!(first_call.crafting, 2, "the High order is filled");
    assert!(
        frame.orders[1].2.ends_with(HIGH_CRAFTING_WORD),
        "got {:?}",
        frame.orders[1].2
    );
}

// ---------------------------------------------------------------------------------------------
// THE END-OF-TURN RESTAFF (`systems::restaff_freed_hands`)
// ---------------------------------------------------------------------------------------------

/// The forage row's Max when it has room for a freed hand: the whole band.
const ROW_MAX_WITH_ROOM: u32 = 6;
/// The band's hands: one crafter on the order, the rest on the row.
const END_OF_TURN_HANDS: u32 = 6;
/// Turns the fixture may run before the one order must have finished (`spears` work 6 at 1 a turn).
const TURNS_TO_FINISH_ORDER: u32 = 20;
/// The forage row's escapement floor.
const END_OF_TURN_FLOOR: f32 = 0.5;

/// What the turn's own published frame says about the band: idle hands and the forage row's crew.
fn published_idle_and_row(app: &App, band: Entity) -> (u32, u32) {
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let band_id = app.world.get::<core_sim::BandId>(band).unwrap().0;
    let cohort = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.population())
        .and_then(|section| section.populations())
        .expect("the population section")
        .iter()
        .find(|cohort| cohort.bandId() == band_id)
        .expect("the band is published");
    let row_workers = cohort
        .laborAssignments()
        .into_iter()
        .flatten()
        .map(|row| row.workers())
        .sum();
    (cohort.idleWorkers(), row_workers)
}

/// The band's forage row on the nearest patch with a Max of `row_max`: a bare hand works it, and it
/// has room for a freed hand exactly when `row_max` exceeds the hands it holds.
fn add_a_forage_row(app: &mut App, band: Entity, row_max: u32) {
    let band_tile = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .current_tile;
    let band_pos = app.world.get::<core_sim::Tile>(band_tile).unwrap().position;
    let patch = app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .keys()
        .copied()
        .min_by_key(|tile| {
            (
                tile.x.abs_diff(band_pos.x) + tile.y.abs_diff(band_pos.y),
                tile.x,
                tile.y,
            )
        })
        .expect("the world has forage patches");
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .set_assignment(
            core_sim::LaborTarget::Forage {
                tile: patch,
                floor: END_OF_TURN_FLOOR,
                species: None,
                take_species: core_sim::TakeSelection::EVERYTHING,
            },
            row_max,
            END_OF_TURN_HANDS,
            None,
        );
}

/// A band holding one Spears order and one forage row of `row_max`, run turn by turn until the order
/// is retired. Returns `(frame before the retiring turn, frame after it)` as `(idle, row workers)`.
fn run_until_the_order_retires(row_max: u32) -> ((u32, u32), (u32, u32)) {
    let (mut app, band) = world(END_OF_TURN_HANDS);
    bank(&mut app, band, BONE, PLENTY, &BONE_AXES);
    bank(&mut app, band, FIBRE, PLENTY, &FIBRE_AXES);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    add_a_forage_row(&mut app, band, row_max);
    queue(&mut app, band, SPEARS, 1, SourcePriority::Normal);
    staff(&mut app, band);
    // The first frame predates the fixture; the turn after it is the first one the staffing shapes.
    app.update();
    let mut before = published_idle_and_row(&app, band);
    for _ in 0..TURNS_TO_FINISH_ORDER {
        app.update();
        if bench(&app, band).orders.is_empty() {
            return (before, published_idle_and_row(&app, band));
        }
        before = published_idle_and_row(&app, band);
    }
    panic!("liveness: the order never finished");
}

/// **A bench order that finishes and is retired this turn frees its crafter; the band is restaffed at
/// the end of the turn, so the frame shows the hand on the row with room and `idleWorkers` 0.**
/// Control: a row already at its Max has no room, so the freed hand stays idle (idle 1) - the
/// restaff does not conjure work.
#[test]
fn a_hand_freed_by_a_retired_order_is_dealt_before_the_frame_is_cut() {
    let ((idle_before, row_before), (idle_after, row_after)) =
        run_until_the_order_retires(ROW_MAX_WITH_ROOM);
    assert_eq!(idle_before, 0, "liveness: the crafter was working");
    assert_eq!(idle_after, 0, "the freed hand was dealt in the same turn");
    assert_eq!(row_after, row_before + 1, "it went onto the row with room");

    // Control: the row's Max is the crew it already holds, so it has no room for the freed hand.
    let (_, (idle_full, row_full)) = run_until_the_order_retires(row_before);
    assert_eq!(
        (idle_full, row_full),
        (1, row_before),
        "control: no row has room, so the hand stays idle"
    );
}

// ---------------------------------------------------------------------------------------------
// AUTO-CRAFT TOPS UP ITS OWN ORDER INSTEAD OF SKIPPING THE ROW
// ---------------------------------------------------------------------------------------------

/// The keeping line's new requirement after the first order is queued: more hoes wanted than the
/// order makes, so the row is still suggested.
const HOES_REQUIRED_AFTER: f32 = 9.0;

/// Queue the hoes order through one fill (tagged `auto` or not), raise what the keeping line wants,
/// restaff, and return the app with `(count, crew_cap, idle)` of the order before the second fill.
fn hoes_order_then_a_larger_need(auto: bool) -> (App, Entity, (u32, u32, u32)) {
    let (mut app, band) = auto_band(20, 0, true);
    assert!(
        auto_craft_fill(&mut app.world, band),
        "the first fill queues"
    );
    app.world.get_mut::<BandBench>(band).unwrap().orders[0].auto = auto;
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .last_keeping_issued[0]
        .required = HOES_REQUIRED_AFTER;
    staff(&mut app, band);
    let frame = read_wait_frame(&mut app, band);
    assert!(
        frame.suggestions.iter().any(|(item, _)| item == HOES),
        "liveness: hoes are still suggested"
    );
    let order = &bench(&app, band).orders[0];
    let before = (order.count, order.crew_cap, frame.idle_workers);
    (app, band, before)
}

/// **An auto order at its cap whose row is still suggested is raised by the suggestion's count**, its
/// crew cap rises and the extra hands are dealt; the same order placed by the player is not raised.
#[test]
fn auto_tops_up_its_own_order_when_the_row_is_still_suggested() {
    let (mut app, band, (count, cap, idle)) = hoes_order_then_a_larger_need(true);
    assert!(idle > 0, "liveness: hands are idle before the top-up");
    assert_eq!(
        read_wait_frame(&mut app, band).reason,
        "",
        "a pick that would top up reads no wait reason"
    );
    assert!(auto_craft_fill(&mut app.world, band), "the fill tops up");
    let bench = bench(&app, band);
    assert_eq!(bench.orders.len(), 1, "no second order");
    assert!(bench.orders[0].count > count, "the count was raised");
    assert!(bench.orders[0].crew_cap > cap, "the cap rose with it");
    let after = read_wait_frame(&mut app, band);
    assert!(after.idle_workers < idle, "the extra hands were dealt");
}

/// **Control: the player's order on the row is never edited by auto-craft.**
#[test]
fn auto_never_raises_a_players_order() {
    let (mut app, band, (count, _, _)) = hoes_order_then_a_larger_need(false);
    assert!(!auto_craft_fill(&mut app.world, band));
    assert_eq!(bench(&app, band).orders.len(), 1);
    assert_eq!(bench(&app, band).orders[0].count, count);
}

// ---------------------------------------------------------------------------------------------
// THE KIT STEP: missing kit is made before anyone works bare
// ---------------------------------------------------------------------------------------------

/// A band of fourteen hands with one basket and a forage row crewed from them, a basket order queued
/// and fibre and hide in store: the row is short of baskets.
const KIT_STEP_HANDS: u32 = 14;
const KIT_STEP_BASKETS_HELD: u32 = 1;
const KIT_STEP_BASKETS_ORDERED: u32 = 6;
/// Turns the fixture may run before the order must have made a basket.
const TURNS_TO_MAKE_A_BASKET: u32 = 12;

/// `(forage row workers, kittedStaffed, basket order crew)` off the encoded frame.
fn read_kit_frame(app: &mut App, band: Entity) -> (u32, u32, u32) {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let band_id = app.world.get::<core_sim::BandId>(band).unwrap().0;
    let cohort = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.population())
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .find(|cohort| cohort.bandId() == band_id)
        .expect("the band is published");
    let row = cohort
        .laborAssignments()
        .expect("the labor rows")
        .iter()
        .find(|row| row.kind() == Some(FORAGE_KIND))
        .expect("the forage row is published");
    // The order retires once its last basket is made, so a late frame has none.
    let crafters = cohort
        .bench()
        .and_then(|bench| bench.orders())
        .and_then(|orders| orders.iter().next())
        .map_or(0, |order| order.crewAtTool() + order.crewByHand());
    (row.workers(), row.kittedStaffed(), crafters)
}

/// The kit-step fixture with `held` baskets on the shelf at the start (0 = the band's baskets have
/// all worn out, or it never had any).
fn run_the_basket_kit_case(held_at_start: u32) {
    let (mut app, band, _) = auto_band_with_a_kitted_forage_row(KIT_STEP_HANDS);
    {
        let mut kit = app.world.get_mut::<BandEquipment>(band).unwrap();
        *kit = BandEquipment::default();
        if held_at_start > 0 {
            kit.stock(BASKETS_ITEM, held_at_start, PLAIN_TIER, None);
        }
    }
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    app.world.get_mut::<BandBench>(band).unwrap().auto = false;
    queue(
        &mut app,
        band,
        BASKETS,
        KIT_STEP_BASKETS_ORDERED,
        SourcePriority::Normal,
    );
    staff(&mut app, band);
    let (workers, kitted_before, crafters) = read_kit_frame(&mut app, band);
    assert!(crafters > 0, "the basket order is crewed");
    assert!(
        bench(&app, band).first_call.crafting > 0,
        "the kit step's crafters are counted in the first call"
    );
    assert!(workers > kitted_before, "liveness: bare hands work the row");
    for _ in 0..TURNS_TO_MAKE_A_BASKET {
        app.update();
    }
    let held = app
        .world
        .get::<BandEquipment>(band)
        .unwrap()
        .count_of(BASKETS_ITEM);
    assert!(held > held_at_start, "baskets were made: {held} held");
    let (_, kitted_after, _) = read_kit_frame(&mut app, band);
    assert!(
        kitted_after > kitted_before,
        "the row's armed heads rose: {kitted_before} -> {kitted_after}"
    );
}

/// **A ROW SHORT OF BASKETS HAS THEM MADE BEFORE ANYONE WORKS BARE**: the basket order holds
/// crafters the moment the band is staffed (the kit step, counted in the first call), the baskets
/// land within a few turns and the row's armed heads rise.
#[test]
fn a_forage_row_short_of_baskets_has_them_made_and_its_armed_heads_rise() {
    run_the_basket_kit_case(KIT_STEP_BASKETS_HELD);
}

/// **THE SAME WITH NOT ONE BASKET HELD**: the band has no live basket line, and the kit is still made
/// first.
#[test]
fn a_band_with_no_baskets_at_all_has_them_made_and_its_armed_heads_rise() {
    run_the_basket_kit_case(0);
}

// ---------------------------------------------------------------------------------------------
// WHAT AUTO WAITS FOR IS A NEED (#1077): the item's inputs read as `committed`
// ---------------------------------------------------------------------------------------------

/// The fibre one bone awl needs (the recipe's own amount), and the sliver the band holds of it.
const FIBRE_PER_HOES: f32 = 2.0;
const FIBRE_ON_HAND: f32 = 0.5;
/// What an open store beside the band holds of it.
const FIBRE_IN_STORE: f32 = 21.0;
const STORE_TURNS: usize = 10;

/// A finished ownerless storehouse on the band's own tile holding `FIBRE_IN_STORE` fibre: open to any
/// band of its people in reach.
fn open_store_with_fibre(app: &mut App, band: Entity) {
    let (faction, tile) = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        let position = app
            .world
            .get::<core_sim::Tile>(cohort.current_tile)
            .unwrap()
            .position;
        (cohort.faction, position)
    };
    let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let rung = core_sim::RungId::new(core_sim::BranchId::new("goods_stores"), "storehouse");
    let (base, width) = core_sim::tile_rung_span(rung, &ladder);
    let readings: BTreeMap<String, f32> = FIBRE_AXES
        .iter()
        .map(|(axis, value)| ((*axis).to_string(), *value))
        .collect();
    let key = materials.band_key(FIBRE, &readings).expect("fibre");
    let mut registry = app
        .world
        .resource_mut::<core_sim::TileImprovementRegistry>();
    let store = registry.place_owned(
        tile,
        core_sim::BranchId::new("goods_stores"),
        faction,
        None,
        &ladder,
    );
    store.set_position(base + width, &ladder);
    store
        .goods_materials
        .deposit_material(FIBRE, key, scalar_from_f32(FIBRE_IN_STORE), &readings);
}

/// The Rushford case: a band whose next Auto item (hoes) needs 1.0 fibre holds 0.9995 of it.
fn rushford() -> (App, Entity) {
    rushford_holding(FIBRE_ON_HAND)
}

/// [`rushford`] with `fibre` of fibre banked.
fn rushford_holding(fibre: f32) -> (App, Entity) {
    let (mut app, band) = auto_band(6, 0, false);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, FIBRE, fibre, &FIBRE_AXES);
    // The band knows bone-working: the awl's craft is no reason to wait.
    let faction = app.world.get::<PopulationCohort>(band).unwrap().faction;
    let threshold = app
        .world
        .resource::<core_sim::LadderConfigHandle>()
        .get()
        .knowledge
        .completion_threshold;
    app.world
        .resource_mut::<core_sim::DiscoveryProgressLedger>()
        .add_progress(
            faction,
            core_sim::crafting::BONE_WORKING_DISCOVERY_ID,
            scalar_from_f32(threshold),
        );
    (app, band)
}

/// **AUTO'S WAIT IS A NEED**: the one item Auto waits for reads as one item's inputs, so the band is
/// short of the 1.0 fibre it lacks and the next pass fetches it from the open store; the order is then
/// started, nothing is put back over ten turns, and the wait is no need once the order stands.
#[test]
fn what_auto_waits_for_is_fetched_from_an_open_store_and_the_awl_gets_started() {
    let (mut app, band) = rushford();
    let queued = auto_craft_fill(&mut app.world, band);
    assert!(
        !queued,
        "liveness: nothing is drawable, Auto waits: {:?}",
        bench(&app, band)
            .orders
            .iter()
            .map(|o| o.recipe_id.clone())
            .collect::<Vec<_>>()
    );
    let need = core_sim::auto_craft::auto_wait_need(&app.world, band);
    let waiting = read_wait_frame(&mut app, band).reason;
    assert_eq!(
        need.get(FIBRE).copied(),
        Some(FIBRE_PER_HOES),
        "one item's fibre: {need:?} (waiting: {waiting:?})"
    );
    open_store_with_fibre(&mut app, band);
    core_sim::logistics_pass::advance_logistics(&mut app.world);
    assert!(
        total(&app, band, FIBRE) >= FIBRE_PER_HOES,
        "the fibre was fetched: {}",
        total(&app, band, FIBRE)
    );
    assert!(
        auto_craft_fill(&mut app.world, band),
        "the order is started"
    );
    let after = core_sim::auto_craft::auto_wait_need(&app.world, band);
    assert!(
        !after.contains_key(HIDE) && after.get(FIBRE) != Some(&FIBRE_PER_HOES),
        "the awl is queued: its inputs are no longer a wait (only the next item's): {after:?}"
    );
    let held = total(&app, band, FIBRE);
    let in_store = |app: &App| {
        app.world
            .resource::<core_sim::TileImprovementRegistry>()
            .iter()
            .map(|improvement| improvement.goods_materials.material_total(FIBRE).to_f32())
            .sum::<f32>()
    };
    let store_before = in_store(&app);
    for _ in 0..STORE_TURNS {
        core_sim::logistics_pass::advance_logistics(&mut app.world);
    }
    assert!(
        in_store(&app) <= store_before + f32::EPSILON,
        "no return trip: the store holds {} after holding {store_before}",
        in_store(&app)
    );
    assert!(total(&app, band, FIBRE) >= held - f32::EPSILON);
}

/// **AUTO OFF, NOTHING**: the same band with Auto off counts no need and fetches nothing.
#[test]
fn with_auto_off_nothing_is_counted_or_fetched() {
    let (mut app, band) = rushford();
    app.world.get_mut::<BandBench>(band).unwrap().auto = false;
    assert!(core_sim::auto_craft::auto_wait_need(&app.world, band).is_empty());
    open_store_with_fibre(&mut app, band);
    core_sim::logistics_pass::advance_logistics(&mut app.world);
    assert!(total(&app, band, FIBRE) < FIBRE_PER_HOES, "nothing fetched");
}

/// Workers the neighbour is split off with.
const NEIGHBOUR_WORKERS: u32 = 2;

/// [`rushford_holding`] short of the awl's fibre, and a neighbour band beside it holding
/// `FIBRE_IN_STORE` fibre. Returns the app, the Auto band and the neighbour.
fn rushford_with_a_neighbour() -> (App, Entity, Entity) {
    let (mut app, band) = rushford_holding(FIBRE_ON_HAND);
    let split = core_sim::split_band_from_parent(
        &mut app.world,
        band,
        NEIGHBOUR_WORKERS,
        &core_sim::SettleConfig {
            min_founding_workers: 1,
            parent_min_workers: 0,
        },
    )
    .expect("the band can split");
    let neighbour = app
        .world
        .query::<(Entity, &core_sim::BandId)>()
        .iter(&app.world)
        .find(|(_, id)| **id == split.band)
        .map(|(entity, _)| entity)
        .expect("the split's band");
    app.world
        .get_mut::<PopulationCohort>(neighbour)
        .unwrap()
        .stores
        .clear_materials();
    bank(&mut app, neighbour, FIBRE, FIBRE_IN_STORE, &FIBRE_AXES);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    // The split halves the parent's fibre: put the band's own figure back exactly.
    let held = total(&app, band, FIBRE);
    bank(&mut app, band, FIBRE, FIBRE_ON_HAND - held, &FIBRE_AXES);
    assert!(
        total(&app, band, FIBRE) < FIBRE_PER_HOES,
        "liveness: the band is short of fibre"
    );
    (app, band, neighbour)
}

/// **A CHIEF-LED BAND ASKS A NEIGHBOUR FOR THE SLIVER**: Auto waits for 0.0005 more fibre and only a
/// chief-led neighbour holds spare, so the pass fetches it, the awl is queued, and the wait is no
/// need once it stands (no double count), with nothing handed back over ten turns.
#[test]
fn a_chief_led_band_short_of_fibre_asks_the_neighbour_and_starts_the_awl() {
    let (mut app, band, neighbour) = rushford_with_a_neighbour();
    core_sim::give_band_leader(&mut app.world, band, Some("Orrin"), LeaderKind::Chief, 1);
    core_sim::give_band_leader(
        &mut app.world,
        neighbour,
        Some("Brisa"),
        LeaderKind::Chief,
        1,
    );
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "liveness: Auto waits on the fibre"
    );
    let need = core_sim::auto_craft::auto_wait_need(&app.world, band);
    assert_eq!(
        need.get(FIBRE).copied(),
        Some(FIBRE_PER_HOES),
        "one item's fibre: {need:?}"
    );
    core_sim::logistics_pass::advance_logistics(&mut app.world);
    assert!(
        total(&app, band, FIBRE) >= FIBRE_PER_HOES,
        "the neighbour's fibre arrived: {}",
        total(&app, band, FIBRE)
    );
    let filled = auto_craft_fill(&mut app.world, band);
    assert!(
        filled,
        "the awl is started: fibre {} hide {} need {:?} reason {:?} orders {:?}",
        total(&app, band, FIBRE),
        total(&app, band, HIDE),
        core_sim::auto_craft::auto_wait_need(&app.world, band),
        read_wait_frame(&mut app, band).reason,
        bench(&app, band)
            .orders
            .iter()
            .map(|o| o.recipe_id.clone())
            .collect::<Vec<_>>()
    );
    let after = core_sim::auto_craft::auto_wait_need(&app.world, band);
    assert!(
        !after.contains_key(HIDE) && after.get(FIBRE) != Some(&FIBRE_PER_HOES),
        "queued: its inputs are no longer a wait: {after:?}"
    );
    let neighbour_held = total(&app, neighbour, FIBRE);
    let held = total(&app, band, FIBRE);
    for _ in 0..STORE_TURNS {
        core_sim::logistics_pass::advance_logistics(&mut app.world);
    }
    assert!(
        total(&app, neighbour, FIBRE) <= neighbour_held + f32::EPSILON,
        "no return trip"
    );
    assert!(total(&app, band, FIBRE) >= held - f32::EPSILON);
}

/// **A HUMAN PEOPLE'S LEADERLESS BAND ASKS NOBODY BY ITSELF, BUT SHOWS THE SHORTAGE AND `supply_fill`
/// COVERS IT**: the pass moves nothing on its own, the row reads short with the item's inputs
/// committed, and the player's fill brings the fibre.
#[test]
fn a_leaderless_band_short_of_fibre_shows_it_and_supply_fill_covers_it() {
    let (mut app, band, neighbour) = rushford_with_a_neighbour();
    core_sim::give_band_leader(
        &mut app.world,
        neighbour,
        Some("Brisa"),
        LeaderKind::Chief,
        1,
    );
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "liveness: Auto waits on the fibre"
    );
    for _ in 0..STORE_TURNS {
        core_sim::logistics_pass::advance_logistics(&mut app.world);
    }
    assert!(
        total(&app, band, FIBRE) < FIBRE_PER_HOES,
        "a leaderless band of a human people asks nobody by itself: {}",
        total(&app, band, FIBRE)
    );
    let row = core_sim::logistics_commands::world_band_goods(&app.world, band)
        .remove(FIBRE)
        .expect("the shortage shows as a row");
    assert!(
        row.inputs.committed >= FIBRE_PER_HOES,
        "the item's inputs are committed: {}",
        row.inputs.committed
    );
    assert!(row.short > 0, "short: {}", row.short);
    let faction = app.world.get::<PopulationCohort>(band).unwrap().faction;
    let id = *app.world.get::<core_sim::BandId>(band).unwrap();
    let queued =
        core_sim::logistics_commands::apply_supply_fill(&mut app.world, faction, id, Some(FIBRE))
            .expect("the fill is accepted");
    assert!(queued > 0, "liveness: a move was queued");
    core_sim::logistics_pass::advance_logistics(&mut app.world);
    assert!(
        total(&app, band, FIBRE) >= FIBRE_PER_HOES,
        "the fill covered it: {}",
        total(&app, band, FIBRE)
    );
    assert!(auto_craft_fill(&mut app.world, band), "the awl is started");
}

/// Hundredths under the need that still count as enough: half a hundredth rounds the figure up.
const ENOUGH_UNDER: [f32; 2] = [0.0005, 0.005];
/// A hundredth and a bit under the need: the rounded figure is a whole hundredth short.
const SHORT_UNDER: f32 = 0.006;

/// **DO I HAVE ENOUGH IS JUDGED AT TWO DECIMALS** (a queued order): a band holding 0.0005 or 0.005
/// under what one sled's fibre asks starts the item and its pile ends at zero, never below; one
/// holding 0.006 under (0.994 of a unit short of whole) does not start, and does once it is topped up.
#[test]
fn a_queued_order_draws_at_two_decimals() {
    for under in ENOUGH_UNDER {
        let (mut app, band) = world(4);
        bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
        bank(&mut app, band, FIBRE, FIBRE_PER_SLED - under, &FIBRE_AXES);
        queue(&mut app, band, SLED, 1, SourcePriority::Normal);
        staff(&mut app, band);
        work_the_bench(&mut app);
        let order = &bench(&app, band).orders[0];
        assert!(
            !order.items.is_empty() || order.made > 0,
            "{under} under still makes the item"
        );
        let left = total(&app, band, FIBRE);
        assert!(
            (0.0..=f32::EPSILON).contains(&left),
            "the pile ends at nothing, never below: {left}"
        );
    }
    let (mut app, band) = world(4);
    bank(&mut app, band, HIDE, PLENTY, &HIDE_AXES);
    bank(
        &mut app,
        band,
        FIBRE,
        FIBRE_PER_SLED - SHORT_UNDER,
        &FIBRE_AXES,
    );
    queue(&mut app, band, SLED, 1, SourcePriority::Normal);
    staff(&mut app, band);
    work_the_bench(&mut app);
    let order = &bench(&app, band).orders[0];
    assert!(
        order.items.is_empty() && order.made == 0,
        "{SHORT_UNDER} under is short: nothing starts"
    );
    bank(&mut app, band, FIBRE, SHORT_UNDER, &FIBRE_AXES);
    staff(&mut app, band);
    work_the_bench(&mut app);
    let order = &bench(&app, band).orders[0];
    assert!(
        !order.items.is_empty() || order.made > 0,
        "topped up, it is made"
    );
}

/// **THE SAME FOR AUTO**: 0.0005 and 0.005 under starts the awl; 0.006 under waits, is fetched from
/// an open store, and is then started.
#[test]
fn auto_starts_at_two_decimals_and_fetches_what_is_really_short() {
    for under in ENOUGH_UNDER {
        let (mut app, band) = rushford_holding(FIBRE_PER_HOES - under);
        assert!(
            auto_craft_fill(&mut app.world, band),
            "Auto starts the awl from {under} less fibre than one needs"
        );
        staff(&mut app, band);
        work_the_bench(&mut app);
        let left = total(&app, band, FIBRE);
        assert!(
            (0.0..=f32::EPSILON).contains(&left) || left > 0.0,
            "never below zero: {left}"
        );
    }
    let (mut app, band) = rushford_holding(FIBRE_PER_HOES - SHORT_UNDER);
    assert!(
        !auto_craft_fill(&mut app.world, band),
        "{SHORT_UNDER} under is short: Auto waits"
    );
    let need = core_sim::auto_craft::auto_wait_need(&app.world, band);
    assert!(
        need.contains_key(FIBRE),
        "the wait names the fibre: {need:?}"
    );
    open_store_with_fibre(&mut app, band);
    core_sim::logistics_pass::advance_logistics(&mut app.world);
    assert!(
        total(&app, band, FIBRE) >= FIBRE_PER_HOES,
        "fetched: {}",
        total(&app, band, FIBRE)
    );
    assert!(auto_craft_fill(&mut app.world, band), "then it is started");
}
