//! **The small-militia playtest scenario** (#1028, `core_sim/scenarios/small_militia_playtest.json`).
//!
//! A freshly split band (a militia of 2, no soldiers) with a wolf pack on its camp. Loads the shipped
//! file through the real loader, runs turns until the battle settles and asserts on the ENCODED
//! frame: the militia's published break point is the floor's (every one of it down), no round shows
//! it broken before `battle.break_min_losses` of it are down, and it fights on with one of it down.
//! The band opens as a working economy.

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, CombatConfigHandle,
    EquipmentConfigHandle, SnapshotHistory,
};
use serde_json::Value;
use sim_schema::WorldSnapshot;

const FILE: &str = include_str!("../scenarios/small_militia_playtest.json");
/// The player's faction.
const PLAYER: u32 = 0;
/// A break point at every body of the group: `loss_share` can reach it only when all are down.
const EVERY_BODY: f32 = 1.0;
const EPSILON: f32 = 1e-6;
/// Turns the battle is given to settle (it carries over while unsettled).
const SETTLE_WINDOW: u32 = 10;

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

/// The militia count the file gives the band.
fn file_militia() -> f32 {
    let file: Value = serde_json::from_str(FILE).expect("the scenario parses");
    file["factions"][0]["bands"][0]["militia"]
        .as_f64()
        .expect("the band's militia") as f32
}

/// **The file's militia meets the pack and does not break on its first wound.** The battle opens on
/// turn 1 and is followed until it settles: on every frame the militia's published break point is the
/// floor's (every one of it down), no round shows it broken before `battle.break_min_losses` of it are
/// down, and at some point it stands with one down and still fights, the case #1028 found breaking.
#[test]
fn a_militia_of_two_meets_the_pack_and_does_not_break_on_its_first_wound() {
    let mut app = load();
    let floor = app
        .world
        .resource::<CombatConfigHandle>()
        .get()
        .battle
        .break_min_losses;
    let mut fought_on_after_one_down = false;
    let mut settled = None;
    for turn in 1..=SETTLE_WINDOW {
        run_turn(&mut app);
        let frame = decoded_frame(&mut app);
        assert_eq!(
            frame.battles.len(),
            1,
            "turn {turn}: the one battle at the camp"
        );
        let battle = &frame.battles[0];
        assert_eq!(battle.attacker, "scenario_near_pack");
        assert!(
            battle
                .groups
                .iter()
                .all(|g| g.kind != "army" || g.start_count == 0.0),
            "the band has no soldiers"
        );
        let militia_index = battle
            .groups
            .iter()
            .position(|g| g.kind == "militia")
            .expect("a militia group");
        let militia = &battle.groups[militia_index];
        assert_eq!(militia.start_count, file_militia());
        assert!(
            militia.start_count <= floor,
            "the file's militia is small enough for the floor to decide its break"
        );
        assert!(
            (militia.break_point - EVERY_BODY).abs() < EPSILON,
            "a militia no bigger than the floor breaks only when all of it is down: {}",
            militia.break_point
        );
        // The log holds the whole battle; this turn's rounds are the ones stamped with the latest turn.
        let this_turn = battle.round_log.last().map_or(0, |round| round.turn);
        for round in battle.round_log.iter().filter(|r| r.turn == this_turn) {
            let group = &round.groups[militia_index];
            let down = group.killed + group.wounded;
            if group.broken {
                assert!(
                    down >= floor.min(militia.start_count),
                    "turn {turn} round {}: broke after {down} down",
                    round.round
                );
            }
            if down > 0.0 && down < militia.start_count && !group.broken {
                fought_on_after_one_down = true;
            }
        }
        if !battle.outcome.is_empty() {
            settled = Some(battle.outcome.clone());
            break;
        }
    }
    assert!(
        fought_on_after_one_down,
        "the militia stood with one of it down and fought on"
    );
    assert!(
        settled.is_some(),
        "the battle settles within {SETTLE_WINDOW} turns"
    );
}

/// **The band opens as a working economy**: no idle hand, food income at or above need.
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
