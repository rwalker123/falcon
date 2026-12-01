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
/// Before the rule 56 walked (3-4 from each of 17 far rows); with it one straggler does (the near
/// patch's one extra hand). One hold crew (3, the forage rows' `hold_crew`) is the bound: a single
/// row's worth of walkers is noise, a bench-sized cut (tens of hands) is the defect.
const MAX_WALKERS_WHEN_THE_ORDER_IS_QUEUED: u32 = 3;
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
        far.len() > 10,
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
    let last = duskmere(turns.last().expect("turns ran"));
    assert!(
        last.bench.workers > 0,
        "the last turn: Duskmere's bench has crafters, not the 2 the trim left it"
    );
    assert!(
        last.bench
            .orders
            .iter()
            .any(|order| order.items_in_flight > 0),
        "the last turn: the basket order has items in flight"
    );
}
