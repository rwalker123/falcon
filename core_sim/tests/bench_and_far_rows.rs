//! **The bench never pulls hands off a party already sent to a far patch, and the chief's listing counts
//! the bench** (`.claude/rules/core_sim/work-party.md` -> "The chief lists only as many sources as his
//! hands cover", `crafting.md` -> "Staffing - orders join the passes like builds").
//!
//! The town scenario's Duskmere has 79 idle hands and good ground only far to the south. On turn 2 the
//! chief listed 17 far forage rows (each held a party of 5-7), and auto-craft then queued `baskets x59`;
//! the restaff dealt the bench 58 crafters out of those parties, the cut hands walked home (56 of them)
//! and the settle trim took the crafters back off the bench (58 -> 2). Every assertion reads the encoded
//! and decoded frame, the artifact a client receives.

use bevy::prelude::App;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn, BandId, EquipmentConfigHandle, FactionId};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
/// The band whose only good ground is far south of its camp.
const DUSKMERE: &str = "Duskmere";
/// The player's faction in the scenario.
const PLAYER: u32 = 0;
/// The turns the scenario is run for.
const TURNS: u32 = 6;
/// The turn the bench's `baskets` order is first queued on (auto-craft, after the labor pass).
const FIRST_QUEUE_TURN: u32 = 2;
/// **The most hands that may be walking home from Duskmere on the turn the order is first queued.**
/// Before the rule 56 walked (3-4 from each of 17 far rows); a bench-sized cut (tens of hands) is the
/// defect. The listing prices each patch's gear crafters (a far patch is a party of 3 plus the 6
/// crafters of its baskets), so a hand or two off the pool moves the edge of the listing by a patch or
/// two: two such patches' parties (12 hands) are the edge's noise.
const MAX_WALKERS_WHEN_THE_ORDER_IS_QUEUED: u32 = 12;
/// **The far parties the chief posts on the turn the order is queued** (17 before the listing priced each
/// patch's bare-handed foragers and gear crafters; the listing now lists the patches its hands cover).
const MIN_FAR_PARTIES: usize = 5;
/// The chief's food order, as a row's `order_kind` publishes it.
const FOOD_ORDER: &str = "food";

fn frame_of(app: &mut App) -> sim_schema::WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("frame")
}

/// Every band's published cohort after each of the scenario's turns, every chief proposal approved
/// at the head of the turn (as a player who clicks every proposal would).
fn run_town() -> Vec<Vec<sim_schema::PopulationCohortState>> {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    let mut turns = Vec::new();
    for _ in 1..=TURNS {
        let frame = frame_of(&mut app);
        for cohort in frame
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER && !c.is_expedition)
        {
            if !cohort.chief_proposals.is_empty() {
                let _ = core_sim::chief_proposals::approve_proposal(
                    &mut app.world,
                    FactionId(PLAYER),
                    BandId(cohort.band_id),
                );
            }
        }
        run_turn(&mut app);
        let frame = frame_of(&mut app);
        turns.push(
            frame
                .populations
                .into_iter()
                .filter(|c| c.faction == PLAYER && !c.is_expedition)
                .collect(),
        );
    }
    turns
}

fn duskmere(turn: &[sim_schema::PopulationCohortState]) -> &sim_schema::PopulationCohortState {
    turn.iter()
        .find(|c| c.name == DUSKMERE)
        .expect("the scenario has Duskmere")
}

#[test]
fn the_bench_is_not_crewed_out_of_the_parties_already_sent_far() {
    let turns = run_town();
    let queued = duskmere(&turns[FIRST_QUEUE_TURN as usize - 1]);
    assert!(
        !queued.bench.orders.is_empty(),
        "turn {FIRST_QUEUE_TURN}: auto-craft has queued the basket order"
    );
    let far: Vec<_> = queued
        .labor_assignments
        .iter()
        .filter(|row| row.kind == "forage" && row.party_workers > 0)
        .collect();
    assert!(
        far.len() > MIN_FAR_PARTIES,
        "turn {FIRST_QUEUE_TURN}: the chief posted a crowd of far parties ({} rows)",
        far.len()
    );
    assert!(
        queued.homeward_workers <= MAX_WALKERS_WHEN_THE_ORDER_IS_QUEUED,
        "turn {FIRST_QUEUE_TURN}: {} hands walking home - the bench cut the far parties",
        queued.homeward_workers
    );
    for row in &far {
        assert!(
            row.workers >= row.hold_crew,
            "turn {FIRST_QUEUE_TURN}: the far row at ({},{}) holds {} of its hold crew {}",
            row.target_x,
            row.target_y,
            row.workers,
            row.hold_crew
        );
    }
}

#[test]
fn a_listed_food_row_is_crewed_to_its_hold_crew_on_every_turn_the_bench_has_crafters() {
    let turns = run_town();
    let mut checked = 0;
    for (index, turn) in turns.iter().enumerate() {
        for band in turn {
            if band.bench.workers == 0 {
                continue;
            }
            for row in band
                .labor_assignments
                .iter()
                .filter(|row| row.order_kind == FOOD_ORDER && row.hold_crew > 0)
            {
                checked += 1;
                assert!(
                    row.workers >= row.hold_crew,
                    "turn {} {}: the chief's {} row at ({},{}) holds {} of its hold crew {} with {} crafters",
                    index + 1,
                    band.name,
                    row.kind,
                    row.target_x,
                    row.target_y,
                    row.workers,
                    row.hold_crew,
                    band.bench.workers
                );
            }
        }
    }
    assert!(
        checked > 0,
        "some chief row was checked beside a working bench"
    );
}

#[test]
fn the_bench_still_crafts_baskets_once_the_chief_has_left_it_room() {
    let turns = run_town();
    let crafted = turns.iter().map(|turn| duskmere(turn)).any(|band| {
        band.bench.workers > 1
            && band
                .bench
                .orders
                .iter()
                .any(|order| order.items_in_flight > 0)
    });
    assert!(
        crafted,
        "some turn: Duskmere's bench has crafters (not the 2 the trim left it) and the basket order has items in flight"
    );
}

/// The most food-row heads Duskmere may lose turn on turn as its basket order is queued and sized
/// (a share of the heads the turn before, and one patch's crew besides): the chief working 99 hands
/// across 17 patches saw them fall to 9 by the sixth turn when the order netted every forager's
/// crafters off his head budget.
const FOOD_HEADS_KEPT_SHARE: f32 = 0.6;
/// One patch's hold crew, the slack a single retired patch is allowed.
const ONE_PATCHS_CREW: u32 = 3;

/// **A BASKET ORDER NEVER MAKES THE CHIEF RETIRE THE PATCHES HE WORKS**: Duskmere's chief food rows keep
/// most of their heads turn on turn across the turns the order is queued, sized and crewed.
#[test]
fn a_basket_order_never_walks_the_chiefs_food_rows_home() {
    let turns = run_town();
    let heads = |turn: &[sim_schema::PopulationCohortState]| -> u32 {
        duskmere(turn)
            .labor_assignments
            .iter()
            .filter(|row| row.order_kind == FOOD_ORDER)
            .map(|row| row.workers)
            .sum()
    };
    let mut ordered = 0;
    for index in 1..turns.len() {
        let before = heads(&turns[index - 1]);
        let now = heads(&turns[index]);
        let band = duskmere(&turns[index]);
        eprintln!(
            "turn {} Duskmere: food heads {before} -> {now}, {} walking home, bench {} crafters, orders {}",
            index + 1,
            band.homeward_workers,
            band.bench.workers,
            band.bench.orders.len()
        );
        if band.bench.orders.is_empty() {
            continue;
        }
        ordered += 1;
        let kept = (before as f32 * FOOD_HEADS_KEPT_SHARE) as u32;
        assert!(
            now + ONE_PATCHS_CREW >= kept,
            "turn {}: the food rows fell {before} -> {now} beside a basket order",
            index + 1
        );
    }
    assert!(
        ordered > 0,
        "**LIVENESS**: some turn Duskmere held a basket order"
    );
}
