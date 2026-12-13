//! **THE CITY WAR PLAYTEST** (#968, `core_sim/scenarios/war_city_playtest.json`): the player is a CITY
//! (four wards, the lowered settlement thresholds of `city_playtest.json`) with a City Guard of
//! soldiers; a `rover` rival tribe raids one ward.
//!
//! * the load frame is a working economy for the wards and the rival (no idle hand, no bare-handed
//!   row, no short kit, food income over need), the city forms within a few turns and holds, and
//!   the City Guard's Squad stands the file's `soldiers` from the load on;
//! * over the real sockets the rival's War specialist marches its own guard's Squad and a battle
//!   opens at a ward within a few ticks (`common::war_playtest`).

mod common;

use common::war_playtest::{
    economy_faults, guard_faults, load_world, pen_faults, published, soldiers_asked, Run,
};
use core_sim::city::CityRegistry;
use core_sim::run_turn;
use serde_json::Value;

const FILE: &str = include_str!("../scenarios/war_city_playtest.json");
const FILE_PATH: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/scenarios/war_city_playtest.json"
);
/// This scenario's port block (`war_playtest_scenario.rs` 45700, the tribe war playtest 45900).
const TEST_PORT_BASE: u16 = 45800;
const WARD_COUNT: usize = 4;
const RIVAL_BANDS: usize = 2;
/// The most ticks the rival's Squad may take to march and open a battle.
const MAX_TICKS_TO_BATTLE: u64 = 8;
/// The most turns the city may take to form after load.
const FORMING_CAP: u32 = 5;
/// The corrals the file holds: an aurochs and a boar pen for each ward (8) and the rival's five.
const PEN_COUNT: usize = 13;
/// The turns whose published frame is checked for the economy and the guard.
const CHECKED_TURNS: [u32; 3] = [1, 3, 8];

fn file() -> Value {
    serde_json::from_str(FILE).expect("the scenario parses")
}

#[test]
fn the_city_opens_a_working_economy_forms_and_stands_its_city_guard() {
    let asked = soldiers_asked(&file(), 0);
    assert!(asked > 0, "the file seeds soldiers");
    let mut app = load_world(FILE);
    let frame = published(&mut app);
    let faults = economy_faults(&frame, 0, WARD_COUNT);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    let faults = pen_faults(&frame, PEN_COUNT, false);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    let faults = guard_faults(&frame, asked);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    let mut formed_on = None;
    for turn in 1..=*CHECKED_TURNS.last().unwrap() {
        run_turn(&mut app);
        let standing = !app.world.resource::<CityRegistry>().is_empty();
        match (standing, formed_on) {
            (true, None) => formed_on = Some(turn),
            (false, Some(_)) => panic!("the city fell on turn {turn}"),
            _ => {}
        }
        if CHECKED_TURNS.contains(&turn) {
            let frame = published(&mut app);
            let faults = economy_faults(&frame, 0, WARD_COUNT);
            assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
            let faults = pen_faults(&frame, PEN_COUNT, true);
            assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
            let faults = guard_faults(&frame, asked);
            assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
        }
    }
    let formed_on = formed_on.expect("a city forms");
    assert!(formed_on <= FORMING_CAP, "formed on turn {formed_on}");
    let frame = published(&mut app);
    assert!(
        frame
            .army
            .iter()
            .any(|unit| unit.kind == "guard" && unit.name.contains("City Guard")),
        "the guard is a City Guard once the city stands: {:?}",
        frame
            .army
            .iter()
            .map(|u| u.name.clone())
            .collect::<Vec<_>>()
    );
}

#[test]
fn a_rover_tribe_marches_on_a_ward_and_a_battle_opens_at_a_city_camp() {
    let ticks = Run {
        case: "war_city_playtest_scenario",
        file_text: FILE,
        file_path: FILE_PATH,
        port_base: TEST_PORT_BASE,
        human_bands: WARD_COUNT,
        rival_bands: RIVAL_BANDS,
        max_ticks_to_battle: MAX_TICKS_TO_BATTLE,
    }
    .play();
    eprintln!("war_city_playtest: battle opened {ticks} ticks after the load");
}
