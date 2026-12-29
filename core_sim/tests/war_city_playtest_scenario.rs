//! **THE CITY WAR PLAYTEST** (#968, `core_sim/scenarios/war_city_playtest.json`): the player is a CITY
//! (four wards, the lowered settlement thresholds of `city_playtest.json`) with a City Guard of
//! soldiers; a `rover` rival tribe raids one ward.
//!
//! * the load frame is a working economy for the wards and the rival (no idle hand, no bare-handed
//!   row, no short kit, food income over need), the city STANDS on that first frame (the tribe entry's
//!   `city` key, formed by the game's own `advance_cities`) and holds, and the City Guard is a Hundred
//!   (`army_sizes_learned`) of two Squads, homed at Rushford (10) and Millstone (6), from the load on;
//! * over the real sockets the rival's War specialist marches its own guard's Squad and a battle
//!   opens at a ward within a few ticks (`common::war_playtest`);
//! * the new keys' refusals: `city` and `army_sizes_learned` of `false` / `0`, a second Squad-bearing
//!   band under a guard that has learned only the first size.

mod common;

use common::war_playtest::{
    economy_faults, guard_faults, load_refusals, load_world, pen_faults, published, refusals_for,
    soldiers_asked, Run,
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
/// The most ticks the rival's Squad may take to assemble, march (at the band walking pace) and open a battle.
const MAX_TICKS_TO_BATTLE: u64 = 12;
/// The ward the rival attacks, and the soldiers the file homes there and at the city's seat.
const ATTACKED_WARD: &str = "east";
const SEAT_WARD: &str = "home";
/// The corrals the file holds: an aurochs and a boar pen for each ward (8) and the rival's five.
const PEN_COUNT: usize = 13;
/// The turns whose published frame is checked for the economy and the guard.
const CHECKED_TURNS: [u32; 3] = [1, 3, 8];

fn file() -> Value {
    serde_json::from_str(FILE).expect("the scenario parses")
}

fn band_index(file: &Value, id: &str) -> usize {
    file["factions"][0]["bands"]
        .as_array()
        .expect("bands")
        .iter()
        .position(|band| band["id"] == id)
        .expect("the band")
}

#[test]
fn the_city_stands_on_the_first_frame_with_a_hundred_of_two_squads() {
    let asked = soldiers_asked(&file(), 0);
    assert!(asked > 0, "the file seeds soldiers");
    let mut app = load_world(FILE);
    let standing = |app: &bevy::prelude::App| {
        app.world
            .resource::<CityRegistry>()
            .iter()
            .map(|city| (city.name.clone(), city.wards.len()))
            .collect::<Vec<_>>()
    };
    let cities = standing(&app);
    assert_eq!(cities.len(), 1, "one city stands at load");
    let (city_name, ward_count) = cities[0].clone();
    assert_eq!(
        ward_count, WARD_COUNT,
        "the city stands at load with every ward"
    );
    let frame = published(&mut app);
    for (what, faults) in [
        ("economy", economy_faults(&frame, 0, WARD_COUNT)),
        ("pens", pen_faults(&frame, PEN_COUNT, false)),
        ("guard", guard_faults(&frame, asked)),
    ] {
        assert!(faults.is_empty(), "load {what}:\n{}", faults.join("\n"));
    }
    let wards: Vec<_> = frame
        .populations
        .iter()
        .filter(|band| band.faction == 0)
        .collect();
    assert!(
        wards.iter().all(|band| band.city_name == city_name),
        "every ward publishes its city on the first frame"
    );
    let guard = frame
        .army
        .iter()
        .find(|unit| unit.kind == "guard")
        .expect("the guard");
    assert!(guard.name.contains("City Guard"), "{}", guard.name);
    assert_eq!(guard.level_word, "Hundred");
    let squads: Vec<_> = frame.army.iter().filter(|u| u.kind == "squad").collect();
    let file = file();
    let homes: Vec<(u64, u32)> = squads.iter().map(|u| (u.home_band, u.warriors)).collect();
    assert_eq!(squads.len(), 2, "two Squads: {homes:?}");
    for (ward, soldiers) in [(SEAT_WARD, 10), (ATTACKED_WARD, 6)] {
        let at = band_index(&file, ward);
        let mut ours: Vec<u64> = frame
            .populations
            .iter()
            .filter(|band| band.faction == 0)
            .map(|band| band.band_id)
            .collect();
        ours.sort_unstable();
        let band = ours[at];
        assert!(
            homes.contains(&(band, soldiers)),
            "{ward} homes a Squad of {soldiers}: {homes:?}"
        );
    }
    for turn in 1..=*CHECKED_TURNS.last().unwrap() {
        run_turn(&mut app);
        assert_eq!(standing(&app).len(), 1, "the city holds on turn {turn}");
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
}

#[test]
fn a_tribe_that_stands_no_city_and_an_army_that_learned_nothing_are_refused() {
    let mut no_city = file();
    no_city["factions"][0]["tribes"][0]["city"] = Value::from(false);
    let refusals = refusals_for(&no_city);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].tribes[0].city")),
        "{refusals:?}"
    );
    let mut zero = file();
    zero["factions"][0]["army_sizes_learned"] = Value::from(0);
    let refusals = refusals_for(&zero);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].army_sizes_learned")),
        "{refusals:?}"
    );
    let mut no_tribe = file();
    no_tribe["factions"][0]["tribes"] = Value::Null;
    let refusals = refusals_for(&no_tribe);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].army_sizes_learned")),
        "{refusals:?}"
    );
}

#[test]
fn a_city_the_wards_cannot_make_is_refused_at_load() {
    let mut weak = file();
    weak["config"]["settlement_stage"]["stages"] = weak["config"]["settlement_stage"]["stages"]
        .as_array()
        .expect("stages")
        .iter()
        .cloned()
        .map(|mut stage| {
            if stage["id"] == "city" {
                stage["criteria"]["min_size"] = Value::from(100_000);
            }
            stage
        })
        .collect::<Vec<_>>()
        .into();
    let refusals = load_refusals(&weak);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].tribes[0].city")),
        "{refusals:?}"
    );
}

#[test]
fn a_second_squad_needs_a_guard_that_has_learned_a_bigger_size() {
    let mut unlearned = file();
    unlearned["factions"][0]
        .as_object_mut()
        .expect("faction")
        .remove("army_sizes_learned");
    let refusals = load_refusals(&unlearned);
    assert!(
        refusals.iter().any(|r| {
            r.starts_with("factions[0].bands[1].soldiers") && r.contains("army_sizes_learned")
        }),
        "{refusals:?}"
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
