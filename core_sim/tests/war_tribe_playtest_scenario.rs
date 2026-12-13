//! **THE TRIBE WAR PLAYTEST** (#968, `core_sim/scenarios/war_tribe_playtest.json`): the player is a
//! tribe of three chief bands with a guard of soldiers; a `rover` rival tribe raids it.
//!
//! * the load frame is a working economy for BOTH peoples (no idle hand, no bare-handed row, no short
//!   kit, food income over need) and the guard stands: the Squad holds the file's `soldiers` at load
//!   through the game's own levy (`unit_resize`, the tribe pass, a restaff);
//! * over the real sockets the rival's War specialist marches its own guard's Squad and a battle
//!   opens at a player camp within a few ticks (`common::war_playtest`);
//! * the `soldiers` band key: applied on the band that homes the guard's Squad, refused on a band
//!   that is in no tribe and on a band that homes no Squad.

mod common;

use common::war_playtest::{
    economy_faults, guard_faults, load_world, pen_faults, published, soldiers_asked, Run,
};
use core_sim::scenario::{parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn};
use serde_json::Value;

const FILE: &str = include_str!("../scenarios/war_tribe_playtest.json");
const FILE_PATH: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/scenarios/war_tribe_playtest.json"
);
/// This scenario's port block (`war_playtest_scenario.rs` 45700, the city war playtest 45800).
const TEST_PORT_BASE: u16 = 45900;
const HUMAN_BANDS: usize = 3;
const RIVAL_BANDS: usize = 2;
/// The most ticks the rival's Squad may take to march and open a battle.
const MAX_TICKS_TO_BATTLE: u64 = 8;
/// The corrals the file holds: an aurochs and a boar pen for each of the three bands (6) and the rival's five.
const PEN_COUNT: usize = 11;
/// The turns whose published frame is checked for the economy and the guard.
const CHECKED_TURNS: [u32; 3] = [1, 3, 8];

fn file() -> Value {
    serde_json::from_str(FILE).expect("the scenario parses")
}

#[test]
fn the_tribe_opens_a_working_economy_with_its_guard_standing() {
    let asked = soldiers_asked(&file(), 0);
    assert!(asked > 0, "the file seeds soldiers");
    let mut app = load_world(FILE);
    let frame = published(&mut app);
    let faults = economy_faults(&frame, 0, HUMAN_BANDS);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    let faults = pen_faults(&frame, PEN_COUNT, false);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    let faults = guard_faults(&frame, asked);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    for turn in 1..=*CHECKED_TURNS.last().unwrap() {
        run_turn(&mut app);
        if CHECKED_TURNS.contains(&turn) {
            let frame = published(&mut app);
            let faults = economy_faults(&frame, 0, HUMAN_BANDS);
            assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
            let faults = pen_faults(&frame, PEN_COUNT, true);
            assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
            let faults = guard_faults(&frame, asked);
            assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
        }
    }
}

#[test]
fn a_rover_tribe_marches_its_guard_and_a_battle_opens_at_a_player_camp() {
    let ticks = Run {
        case: "war_tribe_playtest_scenario",
        file_text: FILE,
        file_path: FILE_PATH,
        port_base: TEST_PORT_BASE,
        human_bands: HUMAN_BANDS,
        rival_bands: RIVAL_BANDS,
        max_ticks_to_battle: MAX_TICKS_TO_BATTLE,
    }
    .play();
    eprintln!("war_tribe_playtest: battle opened {ticks} ticks after the load");
}

fn refusals_for(file: &Value) -> Vec<String> {
    let app = build_test_app();
    let ctx = ScenarioContext::from_world(&app.world);
    parse_scenario(&file.to_string(), &ctx)
        .err()
        .map(|all| {
            all.into_iter()
                .map(|r| format!("{}: {}", r.path, r.reason))
                .collect()
        })
        .unwrap_or_default()
}

fn load_refusals(file: &Value) -> Vec<String> {
    let text = file.to_string();
    let context_app = build_test_app();
    let plan = match parse_scenario(&text, &ScenarioContext::from_world(&context_app.world)) {
        Ok(plan) => plan,
        Err(all) => {
            return all
                .into_iter()
                .map(|r| format!("{}: {}", r.path, r.reason))
                .collect()
        }
    };
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world
            .insert_resource(core_sim::EquipmentConfigHandle::default());
        core_sim::scenario::build_scenario_world(&mut app, &plan).map(|_| ())
    })
    .expect("the config layer")
    .err()
    .map(|all| {
        all.into_iter()
            .map(|r| format!("{}: {}", r.path, r.reason))
            .collect()
    })
    .unwrap_or_default()
}

#[test]
fn soldiers_on_a_band_in_no_tribe_is_refused_in_pass_one() {
    let mut file = file();
    file["factions"][0]["tribes"] = Value::Null;
    let refusals = refusals_for(&file);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].bands[0].soldiers") && r.contains("tribes")),
        "{refusals:?}"
    );
}

#[test]
fn soldiers_of_zero_is_refused_in_pass_one() {
    let mut file = file();
    file["factions"][0]["bands"][0]["soldiers"] = Value::from(0);
    let refusals = refusals_for(&file);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].bands[0].soldiers")),
        "{refusals:?}"
    );
}

#[test]
fn soldiers_on_a_band_that_homes_no_squad_is_refused_at_load() {
    let mut file = file();
    file["factions"][0]["bands"][1]["soldiers"] = Value::from(4);
    let refusals = load_refusals(&file);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].bands[1].soldiers") && r.contains("Squad")),
        "{refusals:?}"
    );
}

#[test]
fn soldiers_asked_of_the_home_band_are_the_soldiers_that_stand_at_load() {
    let mut more = file();
    more["factions"][0]["bands"][0]["soldiers"] = Value::from(7);
    let mut app = load_world(&more.to_string());
    let frame = published(&mut app);
    assert!(guard_faults(&frame, 7).is_empty(), "7 asked, 7 stand");
}
