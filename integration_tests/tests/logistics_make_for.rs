//! **A chief short of kit nobody can spare is made it by a neighbour's bench (#1079, part F), on real turns.**
//!
//! The town scenario runs the whole schedule. Its first turn leaves every band with a surplus of spears, so the harness
//! ([`a_town_with_nothing_to_spare`]) rolls back to the checkpoint after turn 1, reads each band's `keep` off a first run
//! of turn 2, and trims every band's spears to exactly that: from then on no band has a spare, and the chief that lacks
//! one (the asker) can only be made it.

use std::collections::BTreeMap;

use bevy::prelude::{App, Entity};
use core_sim::logistics::{LogisticsState, MakeRequest};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{
    build_test_app, run_turn, BandBench, BandEquipment, BandId, BandLeadership, ChiefOrderPurpose,
    EquipmentConfig, EquipmentConfigHandle, FactionId, PopulationCohort, TransferCause,
    TransferDirection,
};

const TOWN: &str = include_str!("../../core_sim/scenarios/settlement_town_playtest.json");
const SPEARS: &str = "spears";
/// Turns the loop gets after the trim: a request is routed, made, delivered and ended well inside them.
const TURNS: usize = 6;
const FACTION: FactionId = FactionId(0);

fn bands(app: &mut App) -> BTreeMap<BandId, Entity> {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query.iter(&app.world).map(|(e, id)| (*id, e)).collect()
}

fn briefs(app: &App) -> BTreeMap<BandId, core_sim::logistics::BenchBrief> {
    app.world.resource::<LogisticsState>().benches.clone()
}

/// The requests standing, as `(maker, request)`.
fn requests(app: &App) -> Vec<(BandId, MakeRequest)> {
    briefs(app)
        .into_iter()
        .flat_map(|(maker, brief)| brief.make_for.into_iter().map(move |r| (maker, r)))
        .collect()
}

/// The town after turn 1, every band's spears trimmed to the `keep` a first run of turn 2 told it. Stands at the start of
/// turn 2.
fn a_town_with_nothing_to_spare() -> App {
    a_town_trimmed_except(None)
}

/// [`a_town_with_nothing_to_spare`], leaving the spears of `except` as they are (the band that will have spares).
fn a_town_trimmed_except(except: Option<usize>) -> App {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(TOWN, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    run_turn(&mut app);
    let checkpoint = capture_sim_state(&app.world);
    run_turn(&mut app);
    let keeps: BTreeMap<BandId, u32> = briefs(&app)
        .into_iter()
        .map(|(band, brief)| (band, brief.keep.get(SPEARS).copied().unwrap_or(0)))
        .collect();
    restore_sim_state(&mut app.world, &checkpoint);
    let config = EquipmentConfig::builtin();
    for (id, entity) in bands(&mut app) {
        if except == Some(id.0 as usize) {
            continue;
        }
        let mut wear = app
            .world
            .get_mut::<BandEquipment>(entity)
            .expect("a ledger");
        let live = wear.live_units(SPEARS, &config);
        let keep = keeps[&id];
        if live > keep {
            wear.take_units(SPEARS, live - keep);
        }
    }
    app
}

fn crossing(app: &mut App, band: BandId, direction: TransferDirection) -> f32 {
    let entity = bands(app)[&band];
    app.world
        .get::<PopulationCohort>(entity)
        .expect("a band")
        .last_turn_transfer_crossings
        .iter()
        .filter(|c| {
            c.cause == TransferCause::Delivered && c.direction == direction && c.commodity == SPEARS
        })
        .map(|c| c.amount)
        .sum()
}

fn orders_of(app: &mut App, band: BandId) -> Vec<(ChiefOrderPurpose, u32)> {
    full_orders_of(app, band)
        .into_iter()
        .map(|(purpose, made, _, _)| (purpose, made))
        .collect()
}

/// `(purpose, made, count, priority)` of an order.
type OrderRow = (ChiefOrderPurpose, u32, u32, core_sim::SourcePriority);

/// `OrderRow` of every order on the band's bench.
fn full_orders_of(app: &mut App, band: BandId) -> Vec<OrderRow> {
    let entity = bands(app)[&band];
    app.world
        .get::<BandBench>(entity)
        .expect("a bench")
        .orders
        .iter()
        .map(|o| (o.purpose, o.made, o.count, o.priority))
        .collect()
}

/// **A neighbour makes the spear, it is delivered, and the request ends**: the maker's order is a Neighbour order that
/// finishes exactly the unit asked, a `Delivered` crossing of spears runs from the maker to the asker the next turn, and
/// the request is gone after it.
#[test]
fn a_neighbour_makes_what_no_one_can_spare_and_it_arrives() {
    let mut app = a_town_with_nothing_to_spare();
    run_turn(&mut app);
    let standing = requests(&app);
    assert_eq!(
        standing.len(),
        1,
        "liveness: one request was routed: {standing:?}"
    );
    let (maker, request) = standing[0].clone();
    assert_ne!(maker, request.for_band);
    assert_eq!(request.item, SPEARS);
    let made: u32 = orders_of(&mut app, maker)
        .iter()
        .filter(|(purpose, _)| *purpose == ChiefOrderPurpose::Neighbour)
        .map(|(_, made)| *made)
        .sum();
    assert_eq!(
        made, request.units,
        "the maker finished under a Neighbour order exactly what was asked"
    );
    run_turn(&mut app);
    assert!(
        crossing(&mut app, maker, TransferDirection::Out) >= request.units as f32,
        "the made spear was delivered out of the maker"
    );
    assert!(
        crossing(&mut app, request.for_band, TransferDirection::In) >= request.units as f32,
        "and into the asker"
    );
    assert!(
        requests(&app)
            .iter()
            .all(|(m, r)| !(*m == maker && r.for_band == request.for_band && r.item == SPEARS)),
        "the request ended once the spear arrived"
    );
    assert!(
        orders_of(&mut app, maker)
            .iter()
            .all(|(purpose, _)| *purpose != ChiefOrderPurpose::Neighbour),
        "no Neighbour order stands for a request that is over"
    );
    for _ in 0..TURNS {
        run_turn(&mut app);
        assert!(
            requests(&app)
                .iter()
                .all(|(_, r)| r.item != SPEARS || r.for_band != request.for_band),
            "nothing is asked again for a unit already delivered"
        );
    }
}

/// **The maker stays the maker** while a closer bench becomes free: with a request already standing on a farther chief's
/// brief, the pass keeps it there. Without the sticky rule the lowest id (the one the first test picks) would win.
#[test]
fn the_maker_is_the_same_while_a_better_bench_is_free() {
    let mut first = a_town_with_nothing_to_spare();
    run_turn(&mut first);
    let (natural, request) = requests(&first)[0].clone();
    let other = *briefs(&first)
        .keys()
        .find(|band| **band != natural && **band != request.for_band)
        .expect("a third band");

    let keep = briefs(&first)[&other]
        .keep
        .get(SPEARS)
        .copied()
        .unwrap_or(0);
    let mut app = a_town_with_nothing_to_spare();
    {
        // What last turn's pass would have left on that bench's brief: the request, and the `keep` it was made against.
        let mut state = app.world.resource_mut::<LogisticsState>();
        let brief = state.benches.entry(other).or_default();
        brief.make_for.push(request.clone());
        brief.keep.insert(SPEARS.to_string(), keep);
    }
    run_turn(&mut app);
    let makers: Vec<BandId> = requests(&app)
        .into_iter()
        .filter(|(_, r)| r.for_band == request.for_band && r.item == SPEARS)
        .map(|(maker, _)| maker)
        .collect();
    assert_eq!(makers, vec![other], "last turn's maker kept the request");
}

/// **A leaderless maker, through real turns.** The other benches are made leaderless too, so the only candidates are
/// leaderless ones.
fn leaderless_town(answer_for_me: bool, auto: bool) -> App {
    let mut app = a_town_with_nothing_to_spare();
    let all = bands(&mut app);
    let asker = {
        let mut probe = a_town_with_nothing_to_spare();
        run_turn(&mut probe);
        requests(&probe)[0].1.for_band
    };
    for (id, entity) in all {
        if id != asker {
            // Removed, not blanked: the leadership system would emerge a chief again at the end of the turn.
            app.world.entity_mut(entity).remove::<BandLeadership>();
            let mut bench = app.world.get_mut::<BandBench>(entity).expect("bench");
            bench.auto = auto;
            // The chief's queued orders go with him: the bench starts empty.
            bench.orders.clear();
        }
    }
    app.world
        .resource_mut::<LogisticsState>()
        .answer_for_me
        .insert(FACTION, answer_for_me);
    app
}

/// The units of spears the asker's open ask names (what the player is asked to answer).
fn open_ask_units(app: &App, asker: BandId) -> u32 {
    app.world
        .resource::<LogisticsState>()
        .open_asks
        .get(&FACTION)
        .map(|asks| {
            asks.iter()
                .filter(|ask| ask.band == asker && ask.good == SPEARS)
                .map(|ask| ask.want)
                .sum()
        })
        .unwrap_or(0)
}

/// **A leaderless maker, answer-for-me on and Auto on**: the order opens as a Neighbour order at Low, the unit is made by
/// a hand with nothing else to do and delivered, and the order is gone when the request has ended.
#[test]
fn a_leaderless_bench_makes_it_at_low_and_the_order_goes_when_it_is_done() {
    let mut app = leaderless_town(true, true);
    run_turn(&mut app);
    let standing = requests(&app);
    assert_eq!(
        standing.len(),
        1,
        "liveness: routed to a leaderless bench: {standing:?}"
    );
    let (maker, request) = standing[0].clone();
    let entity = bands(&mut app)[&maker];
    assert!(
        app.world.get::<BandLeadership>(entity).is_none(),
        "the maker is leaderless"
    );
    let orders = full_orders_of(&mut app, maker);
    assert!(
        orders.iter().any(
            |(purpose, _, count, priority)| *purpose == ChiefOrderPurpose::Neighbour
                && *priority == core_sim::SourcePriority::Low
                && *count == request.units
        ),
        "a Neighbour order at Low, sized to the request: {orders:?}"
    );
    let mut delivered = crossing(&mut app, maker, TransferDirection::Out);
    for _ in 0..TURNS {
        run_turn(&mut app);
        delivered += crossing(&mut app, maker, TransferDirection::Out);
    }
    assert!(
        delivered >= request.units as f32,
        "the made unit was delivered out of the maker"
    );
    assert!(
        orders_of(&mut app, maker)
            .iter()
            .all(|(purpose, _)| *purpose != ChiefOrderPurpose::Neighbour),
        "the order went with the request"
    );
}

/// **Answer-for-me off: nothing is routed to a leaderless bench.**
#[test]
fn nothing_is_routed_to_a_leaderless_bench_without_answer_for_me() {
    let mut app = leaderless_town(false, true);
    for _ in 0..TURNS {
        run_turn(&mut app);
        assert!(
            requests(&app).is_empty(),
            "no request: {:?}",
            requests(&app)
        );
    }
}

/// **Auto off: the request is on the leaderless bench's Make next only**, no order is queued, and the player's open ask is
/// not reduced by it (it is, for a bench that starts by itself).
#[test]
fn a_leaderless_bench_with_auto_off_gets_a_suggestion_not_an_order() {
    let mut off = leaderless_town(true, false);
    let mut on = leaderless_town(true, true);
    run_turn(&mut off);
    run_turn(&mut on);
    let (maker, request) = requests(&off)[0].clone();
    assert!(
        orders_of(&mut off, maker).is_empty(),
        "auto off queues nothing: the request is only on Make next"
    );
    assert!(
        open_ask_units(&off, request.for_band) > open_ask_units(&on, request.for_band),
        "the open ask is reduced only when the bench starts by itself ({} against {})",
        open_ask_units(&off, request.for_band),
        open_ask_units(&on, request.for_band)
    );
}

/// A leaderless town with a Neighbour order standing on the first leaderless bench and no request behind it, the maker's
/// spears set to `live`. Returns the app, the maker, and runs the Auto fill once.
fn a_neighbour_order_with_no_request(strip_spears: bool) -> (App, BandId, Vec<OrderRow>) {
    let mut app = leaderless_town(true, true);
    let (maker, entity) = bands(&mut app)
        .into_iter()
        .find(|(_, e)| app.world.get::<BandLeadership>(*e).is_none())
        .expect("a leaderless bench");
    {
        let config = EquipmentConfig::builtin();
        let mut wear = app
            .world
            .get_mut::<BandEquipment>(entity)
            .expect("a ledger");
        if strip_spears {
            let held = wear.live_units(SPEARS, &config);
            wear.take_units(SPEARS, held);
        }
        let recipe = "spears";
        let mut bench = app.world.get_mut::<BandBench>(entity).expect("a bench");
        bench.enqueue_auto(recipe, 2);
        let order = bench.orders.last_mut().expect("queued");
        order.purpose = ChiefOrderPurpose::Neighbour;
        order.priority = core_sim::SourcePriority::Low;
    }
    core_sim::auto_craft::advance_auto_craft(&mut app.world);
    let orders = full_orders_of(&mut app, maker);
    (app, maker, orders)
}

/// **The band's own shortage of the same item turns the Neighbour order into an ordinary Need order at Normal**; with no
/// shortage and no request the same order is removed.
#[test]
fn a_leaderless_benchs_own_shortage_turns_the_neighbour_order_into_need() {
    let (_, _, orders) = a_neighbour_order_with_no_request(true);
    assert!(
        orders.iter().any(
            |(purpose, _, _, priority)| *purpose == ChiefOrderPurpose::Need
                && *priority == core_sim::SourcePriority::Normal
        ),
        "a Need order at Normal: {orders:?}"
    );
}

/// **A Neighbour order nobody asks for, with nothing in flight and the band not short, is removed.**
#[test]
fn a_leaderless_neighbour_order_with_no_request_is_removed() {
    let (_, _, orders) = a_neighbour_order_with_no_request(false);
    assert!(orders.is_empty(), "{orders:?}");
}

/// The order's count after the Auto fill, with a request for `asked` spears on the maker's brief and `shelf` of the spears
/// it holds beyond what it keeps for its own people.
fn neighbour_order_after_sync(asked: u32, shelf: u32) -> Option<u32> {
    let mut app = leaderless_town(true, true);
    let (maker, entity) = bands(&mut app)
        .into_iter()
        .find(|(_, e)| app.world.get::<BandLeadership>(*e).is_none())
        .expect("a leaderless bench");
    let config = EquipmentConfig::builtin();
    {
        let wear = app.world.get::<BandEquipment>(entity).expect("a ledger");
        // The band holds what its own people need (the harness trimmed it to that): `shelf` of it is beyond `keep`.
        let live = wear.live_units(SPEARS, &config);
        let keep = live - shelf;
        let mut bench = app.world.get_mut::<BandBench>(entity).expect("a bench");
        bench.enqueue_auto(SPEARS, asked);
        let order = bench.orders.last_mut().expect("queued");
        order.purpose = ChiefOrderPurpose::Neighbour;
        order.priority = core_sim::SourcePriority::Low;
        let mut state = app.world.resource_mut::<LogisticsState>();
        let brief = state.benches.entry(maker).or_default();
        brief.keep.insert(SPEARS.to_string(), keep);
        brief.make_for.push(MakeRequest {
            for_band: BandId(3),
            item: SPEARS.to_string(),
            units: asked,
            people_without: 1.0,
            purpose: core_sim::logistics::Purpose::WorkGear,
        });
    }
    core_sim::auto_craft::advance_auto_craft(&mut app.world);
    full_orders_of(&mut app, maker)
        .into_iter()
        .find(|(purpose, ..)| *purpose == ChiefOrderPurpose::Neighbour)
        .map(|(_, _, count, _)| count)
}

/// **Finished units already on the maker's shelf above its `keep` are the asker's already**: they come off what the order
/// still owes (the porters were full, so they were not delivered).
#[test]
fn units_waiting_on_the_makers_shelf_come_off_the_neighbour_order() {
    assert_eq!(
        neighbour_order_after_sync(2, 0),
        Some(2),
        "nothing beyond keep: the order owes both"
    );
    assert_eq!(
        neighbour_order_after_sync(2, 1),
        Some(1),
        "one beyond keep is the asker's"
    );
    assert_eq!(
        neighbour_order_after_sync(2, 3),
        None,
        "both beyond keep: nothing left to make"
    );
}

/// **Items in flight on the chief's bench, then a neighbour's spares arrive: the order is cut to what is in flight.**
/// The asker's bench is made to owe far more than it started; the giver's explicit goal sits below what it holds, so it
/// has spares. The spares arrive and the order owes only its started items, not the whole count it was queued at.
#[test]
fn a_neighbours_spares_cut_the_order_to_what_is_in_flight() {
    const GIVER: usize = 1;
    const ASKER: BandId = BandId(3);
    const GIVERS_GOAL: u32 = 1;
    const OVERSIZED: u32 = 12;
    let mut app = a_town_trimmed_except(Some(GIVER));
    // Turns let the asker's bench draw items; then its order is made to owe far more than it started.
    run_turn(&mut app);
    run_turn(&mut app);
    let all = bands(&mut app);
    {
        let mut allocation = app
            .world
            .get_mut::<core_sim::LaborAllocation>(all[&BandId(GIVER as u64)])
            .expect("allocation");
        allocation.goals.insert(SPEARS.to_string(), GIVERS_GOAL);
    }
    let in_flight = {
        let mut bench = app.world.get_mut::<BandBench>(all[&ASKER]).expect("bench");
        let order = bench
            .orders
            .iter_mut()
            .find(|o| o.recipe_id == SPEARS)
            .expect("the asker has a spears order");
        let started = order.items.len() as u32;
        order.count = order.made + OVERSIZED.max(started);
        started
    };
    run_turn(&mut app);
    let asker = bands(&mut app)[&ASKER];
    let order = app
        .world
        .get::<BandBench>(asker)
        .expect("bench")
        .orders
        .iter()
        .find(|o| o.recipe_id == SPEARS)
        .map(|o| (o.remaining(), o.items.len() as u32));
    assert!(
        crossing(&mut app, ASKER, TransferDirection::In) > 0.0,
        "liveness: the neighbour's spares arrived"
    );
    assert!(
        in_flight > 0,
        "liveness: items were in flight when the spares came"
    );
    let (remaining, flying) = order.expect("the order stands while items are in flight");
    assert_eq!(
        remaining, flying,
        "cut from {OVERSIZED} to exactly the items in flight"
    );
}

fn decoded_frame(app: &mut App) -> sim_schema::world::WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame")
}

/// **The request on an ENCODED, decoded frame**: the asker's row names the maker and the units, the maker's order carries
/// the Neighbour purpose and the asking band, a material row carries `committed`. (The `asked` suggestion source is on the
/// leaderless maker's list, below.)
#[test]
fn the_request_is_on_the_published_frame() {
    let mut app = a_town_with_nothing_to_spare();
    run_turn(&mut app);
    let (maker, request) = requests(&app)[0].clone();
    let frame = decoded_frame(&mut app);
    let cohort = |id: BandId| {
        frame
            .populations
            .iter()
            .find(|cohort| cohort.band_id == id.0)
            .expect("an own band is published")
    };
    let row = cohort(request.for_band)
        .store_rows
        .iter()
        .find(|row| row.good == SPEARS)
        .expect("the asker's spears row");
    assert_eq!(
        (row.making, row.maker_band),
        (request.units, maker.0),
        "{row:?}"
    );
    let order = cohort(maker)
        .bench
        .orders
        .iter()
        .find(|order| order.purpose == ChiefOrderPurpose::Neighbour.wire_code())
        .expect("the maker's Neighbour order");
    assert_eq!(
        order
            .for_bands
            .iter()
            .map(|row| (row.band_id, row.units))
            .collect::<Vec<_>>(),
        vec![(request.for_band.0, request.units)]
    );
    let committed: Vec<_> = frame
        .populations
        .iter()
        .flat_map(|cohort| cohort.store_rows.iter())
        .filter(|row| row.group == "material" && row.committed > 0.0)
        .collect();
    assert!(
        !committed.is_empty(),
        "a material row with a committed pile is published"
    );
}

/// **A leaderless maker's suggestion carries the asking band on the wire**, with the `asked` kind word.
#[test]
fn an_asked_suggestion_source_is_on_the_published_frame() {
    let mut app = leaderless_town(true, false);
    run_turn(&mut app);
    let (maker, request) = requests(&app)[0].clone();
    let frame = decoded_frame(&mut app);
    let cohort = frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == maker.0)
        .expect("the maker is published");
    let source = cohort
        .craft_suggestions
        .iter()
        .filter(|s| s.item_id == SPEARS)
        .flat_map(|s| s.sources.iter())
        .find(|source| source.kind == "asked")
        .expect("an asked line on the spears suggestion");
    assert_eq!(source.asked_band, request.for_band.0);
}
