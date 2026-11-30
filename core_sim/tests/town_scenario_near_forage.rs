//! **THE TOWN SCENARIO'S THIRD BAND DOES NOT SIT IDLE ON GROUND THAT GIVES FOOD** (the Duskmere playtest,
//! `core_sim/scenarios/settlement_town_playtest.json`): the band at (13, 14) is chief-led, short of food
//! and had 83 idle hands three turns in, because the gathering sites near its camp give more hay than
//! food per hand and were filed under a fodder order that has nothing to feed (no pen eats hay), so the
//! food order never listed them. Read off the published frame, on the shipped load path.

use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn, EquipmentConfigHandle};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
/// The camp of the scenario's third band.
const CAMP: (u32, u32) = (13, 14);
/// Turns the playtest advanced.
const TURNS: u32 = 3;
/// The most of the band that may be idle while its food order is short: a tenth.
const IDLE_SHARE_DIVISOR: u32 = 10;
/// The gatherable sites near the camp that give more hay than food per hand: some band must work them.
const NEAR_HAY_RICH_SITES: [(u32, u32); 2] = [(10, 15), (18, 12)];
/// A food row this many tiles of walk or fewer counts as near camp.
const NEAR_WALK: u32 = 8;

#[test]
fn the_third_band_puts_its_hands_on_the_ground_near_camp_that_gives_food() {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    for _ in 0..TURNS {
        run_turn(&mut app);
    }
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let decoded = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    let band = decoded
        .populations
        .iter()
        .find(|cohort| (cohort.current_x, cohort.current_y) == CAMP)
        .expect("the band at the camp is published");
    let rows: Vec<(u32, u32, u32, u32)> = band
        .labor_assignments
        .iter()
        .filter(|row| row.kind == "forage")
        .map(|row| (row.target_x, row.target_y, row.walk_tiles, row.workers))
        .collect();
    eprintln!(
        "band at {CAMP:?}: idle {} rows (x, y, walk, workers) {rows:?}",
        band.idle_workers
    );
    assert!(
        band.idle_workers * IDLE_SHARE_DIVISOR <= band.size,
        "**LIVENESS**: a short band does not sit idle: {} idle of {}",
        band.idle_workers,
        band.size
    );
    assert!(
        rows.iter().any(|row| row.2 <= NEAR_WALK && row.3 > 0),
        "the band works ground near its camp, not only far patches: {rows:?}"
    );
    // The near sites that give more hay than food are worked by SOME band (one band of a people works a
    // source: the band processed first, Rushford, holds them, so Duskmere's own rows are the leftovers).
    for (x, y) in NEAR_HAY_RICH_SITES {
        let crew: u32 = decoded
            .populations
            .iter()
            .flat_map(|cohort| cohort.labor_assignments.iter())
            .filter(|row| row.kind == "forage" && (row.target_x, row.target_y) == (x, y))
            .map(|row| row.workers)
            .sum();
        assert!(crew > 0, "({x}, {y}) is worked by some band");
    }
}
