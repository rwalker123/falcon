//! **THE WOUNDED UNIT PLAYTEST** (#1052, `core_sim/scenarios/wounded_unit_playtest.json`): the tribe
//! war playtest with the player's whole guard wounded for 12 turns, and the `wounded_soldiers` band
//! key it uses (`.claude/rules/core_sim/scenarios.md`).

mod common;

use common::war_playtest::{economy_faults, load_refusals, load_world, published, refusals_for};
use core_sim::run_turn;
use serde_json::Value;

const FILE: &str = include_str!("../scenarios/wounded_unit_playtest.json");
const HUMAN_BANDS: usize = 3;
/// The guard's soldiers and the turns they stay wounded, as the file states them.
const GUARD_SOLDIERS: u32 = 10;
const WOUND_TURNS: u32 = 12;
/// A turn inside the wound, when the guard must still read fully wounded.
const TURN_INSIDE_WOUND: u32 = 3;
const _: () = assert!(WOUND_TURNS > TURN_INSIDE_WOUND);

fn file() -> Value {
    serde_json::from_str(FILE).expect("the scenario parses")
}

/// The player's guard Squad row on a frame.
fn guard(frame: &sim_schema::WorldSnapshot) -> sim_schema::UnitState {
    frame
        .army
        .iter()
        .find(|unit| unit.kind == "squad" || (unit.kind == "guard" && unit.level == 0))
        .expect("the guard's Squad")
        .clone()
}

#[test]
fn the_guard_opens_with_every_soldier_wounded_and_the_economy_still_works() {
    let mut app = load_world(FILE);
    let frame = published(&mut app);
    let squad = guard(&frame);
    assert_eq!(squad.warriors, GUARD_SOLDIERS, "the guard stands");
    assert_eq!(
        squad.wounded, GUARD_SOLDIERS,
        "all of it is wounded on the load frame"
    );
    let faults = economy_faults(&frame, 0, HUMAN_BANDS);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    for _ in 0..TURN_INSIDE_WOUND {
        run_turn(&mut app);
    }
    let squad = guard(&published(&mut app));
    assert_eq!(
        squad.wounded, squad.warriors,
        "still all wounded on turn {TURN_INSIDE_WOUND}"
    );
}

#[test]
fn wounded_soldiers_of_zero_or_zero_turns_is_refused() {
    for (count, turns) in [(0, WOUND_TURNS), (GUARD_SOLDIERS, 0)] {
        let mut file = file();
        file["factions"][0]["bands"][0]["wounded_soldiers"] =
            serde_json::json!({ "count": count, "turns": turns });
        let refusals = load_refusals(&file);
        assert!(
            refusals
                .iter()
                .any(|r| r.starts_with("factions[0].bands[0].wounded_soldiers")),
            "{refusals:?}"
        );
    }
}

#[test]
fn more_wounded_than_soldiers_is_refused() {
    let mut file = file();
    file["factions"][0]["bands"][0]["wounded_soldiers"] =
        serde_json::json!({ "count": GUARD_SOLDIERS + 1, "turns": WOUND_TURNS });
    let refusals = load_refusals(&file);
    assert!(
        refusals
            .iter()
            .any(|r| r.starts_with("factions[0].bands[0].wounded_soldiers") && r.contains("only")),
        "{refusals:?}"
    );
}

#[test]
fn an_unknown_key_inside_wounded_soldiers_is_refused_in_pass_one() {
    let mut file = file();
    file["factions"][0]["bands"][0]["wounded_soldiers"] =
        serde_json::json!({ "count": 1, "turns": 1, "heal": 3 });
    assert!(!refusals_for(&file).is_empty());
}
