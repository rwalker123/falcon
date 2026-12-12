//! **The battles playtest scenario** (#850, `core_sim/scenarios/battles_playtest.json`).
//!
//! Loads the shipped file through the real loader, runs turns, and asserts on the ENCODED frame:
//! a battle at the home camp on turn 1 with the file's warriors against a pack sized from the
//! file's `near_pack`, the Warrior card's armed count, a band with no idle hand and food income at
//! or above its need, and the second pack opening its own battle later. Every expected number comes
//! from the file or the shipped config.

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, BandId, EquipmentConfigHandle,
    FaunaConfigHandle, HerdRegistry, LaborAllocation, SnapshotHistory, StartingLoadout,
};
use serde_json::Value;
use sim_schema::WorldSnapshot;

const FILE: &str = include_str!("../scenarios/battles_playtest.json");
/// The player's faction.
const PLAYER: u32 = 0;
/// The pack's runtime id prefix the herds section's ids get (`scenario_<id>`).
const SCENARIO_HERD_PREFIX: &str = "scenario_";
/// The pack grows (or the prey-limited ecology trims it) between the load and the battle's
/// muster; the muster's head-count stays within this share of the loaded biomass / body mass.
const MUSTER_DRIFT_SHARE: f32 = 0.25;
/// Turns the second pack is given to walk in.
const SECOND_PACK_WINDOW: u32 = 15;

fn load() -> App {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(FILE, &ScenarioContext::from_world(&app.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    build_scenario_world(&mut app, &plan)
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    app
}

/// The frame a client would receive now: recapture, encode, decode.
fn decoded_frame(app: &mut App) -> WorldSnapshot {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a captured snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("the frame decodes")
}

fn file() -> Value {
    serde_json::from_str(FILE).expect("the scenario parses")
}

fn herd_entry(id: &str) -> Value {
    file()["herds"]
        .as_array()
        .expect("herds")
        .iter()
        .find(|herd| herd["id"] == id)
        .unwrap_or_else(|| panic!("herd {id}"))
        .clone()
}

/// Warriors the file's `assign_labor` role `warrior` row stands up.
fn file_warriors() -> f32 {
    file()["factions"][0]["labor"]
        .as_array()
        .expect("labor")
        .iter()
        .find(|entry| entry["assign_labor"]["role"] == "warrior")
        .expect("a warrior row")["assign_labor"]["workers"]
        .as_f64()
        .expect("workers") as f32
}

fn camp_tile() -> (u32, u32) {
    let band = &file()["factions"][0]["bands"][0];
    (
        band["at"][0].as_u64().expect("x") as u32,
        band["at"][1].as_u64().expect("y") as u32,
    )
}

/// A pack's head-count as the muster reads it: biomass over the species' body mass.
fn loaded_headcount(app: &App, id: &str) -> f32 {
    let runtime = format!("{SCENARIO_HERD_PREFIX}{id}");
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let herd = app
        .world
        .resource::<HerdRegistry>()
        .herds
        .iter()
        .find(|herd| herd.id == runtime)
        .unwrap_or_else(|| panic!("herd {runtime}"))
        .clone();
    let species = fauna
        .species_by_display(&herd.species)
        .expect("the shipped species");
    herd.biomass / species.body_mass
}

/// **Turn 1: a battle at the home camp, the file's warriors against `near_pack`.**
#[test]
fn turn_one_opens_a_battle_at_the_camp_with_the_files_warriors_and_pack() {
    let mut app = load();
    let expected_pack = loaded_headcount(&app, "near_pack");
    run_turn(&mut app);
    let frame = decoded_frame(&mut app);

    let band = frame
        .populations
        .iter()
        .find(|c| c.faction == PLAYER && !c.is_expedition)
        .expect("the player's band");
    assert_eq!((band.current_x, band.current_y), camp_tile());

    assert_eq!(frame.battles.len(), 1, "one battle on turn 1");
    let battle = &frame.battles[0];
    assert_eq!(battle.camp, band.band_id);
    assert_eq!(battle.attacker, "scenario_near_pack");
    let army = battle
        .groups
        .iter()
        .find(|g| g.kind == "army")
        .expect("an army group");
    assert_eq!(army.start_count, file_warriors());
    let pack = battle
        .groups
        .iter()
        .find(|g| g.kind == "pack")
        .expect("a pack group");
    assert!(
        (pack.start_count - expected_pack).abs() <= expected_pack * MUSTER_DRIFT_SHARE,
        "pack {} vs loaded {expected_pack}",
        pack.start_count
    );
    assert!(band.armed_count > 0.0, "armed: {}", band.armed_count);
    assert!(
        band.army_toe.len() >= 2,
        "the TOE shows both weapons: {:?}",
        band.army_toe
    );
}

/// **The rest of the band opens as a working economy.**
#[test]
fn the_band_opens_with_no_idle_hand_and_food_income_at_or_above_need() {
    let mut app = load();
    run_turn(&mut app);
    let frame = decoded_frame(&mut app);
    let band = frame
        .populations
        .iter()
        .find(|c| c.faction == PLAYER && !c.is_expedition)
        .expect("the player's band");
    assert_eq!(band.idle_workers, 0, "idle hands");
    assert!(
        band.food_income >= band.food_consumption,
        "income {} vs need {}",
        band.food_income,
        band.food_consumption
    );
}

/// **A second pack walks in and opens its own battle.**
#[test]
fn the_far_pack_walks_in_and_opens_a_second_battle() {
    let mut app = load();
    let far = herd_entry("far_pack");
    assert_eq!(far["species"], "wolf");
    let mut arrived = None;
    for turn in 1..=SECOND_PACK_WINDOW {
        run_turn(&mut app);
        let frame = decoded_frame(&mut app);
        if frame
            .battles
            .iter()
            .any(|b| b.attacker == "scenario_far_pack")
        {
            arrived = Some(turn);
            break;
        }
    }
    let turn = arrived.expect("the far pack opens a battle within the window");
    assert!(turn > 1, "the far pack is not there on turn 1");
}

/// **The file opens mid-game, every kit job kitted**: no band holds an open outfitting window (the
/// player is never asked what to carry), and every head the file puts on a hunt or forage row
/// carries that row's kit from the band's stock, so no hand works bare.
#[test]
fn the_scenario_opens_with_no_outfitting_window_and_every_kit_row_kitted() {
    let mut app = load();
    assert_eq!(
        app.world.resource::<StartingLoadout>().open_count(),
        0,
        "no band holds an open outfitting window"
    );
    let mut query = app.world.query::<(&BandId, &LaborAllocation)>();
    let mut kitted_heads = 0;
    for (id, labor) in query.iter(&app.world) {
        for assignment in &labor.assignments {
            kitted_heads += assignment.staffing.kitted;
            assert_eq!(
                assignment.staffing.bare,
                0,
                "band {}: a {:?} row has {} bare of {} heads",
                id.0,
                assignment.target,
                assignment.staffing.bare,
                assignment.staffing.kitted + assignment.staffing.bare
            );
        }
    }
    assert!(
        kitted_heads > 0,
        "**LIVENESS**: some head is kitted at load"
    );
}
