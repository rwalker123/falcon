//! **A SITE'S KEEPERS STAY AT THE SITE** (`work-party.md` -> "A site's keepers are never porters").
//! A far row whose crew is its keepers sends no porter home below them, so the keeping is paid on
//! every turn and the rung does not revert. Read off the published frame, on the town scenario with
//! far patches already tended.

use bevy::prelude::{App, UVec2};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn, EquipmentConfigHandle, LaborTarget};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
/// The turn the town scenario is read at.
const TOWN_TURNS: u32 = 10;
/// The tended patch held at turn 1, six tiles of walk from its band.
const FAR_PATCH: (u32, u32) = (20, 14);
/// The turns the walk out takes (the patch's six-tile walk), after which its keeper is posted.
const WALK_OUT_TURNS: u32 = 7;
/// Turns a keeper-only row is watched.
const KEEPER_ONLY_TURNS: u32 = 8;
/// The Max a player states to leave the row only its keeper.
const KEEPER_ONLY_MAX: u32 = 1;

/// The town scenario with `FAR_PATCH` already tended, loaded into an app.
fn town_with_a_held_patch() -> App {
    let mut json: serde_json::Value = serde_json::from_str(SCENARIO).expect("the scenario parses");
    json["factions"][0]["rungs"]
        .as_array_mut()
        .expect("rungs")
        .push(serde_json::json!({
            "held": { "rung": "plant:tended", "at": [FAR_PATCH.0, FAR_PATCH.1] }
        }));
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(&json.to_string(), &ScenarioContext::from_world(&app.world))
        .expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    app
}

fn frame_of(app: &mut App) -> sim_schema::WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame")
}

/// The published forage row on `patch`.
fn row_at(
    frame: &sim_schema::WorldSnapshot,
    patch: (u32, u32),
) -> sim_schema::LaborAssignmentState {
    frame
        .populations
        .iter()
        .flat_map(|cohort| cohort.labor_assignments.iter())
        .find(|row| row.kind == "forage" && (row.target_x, row.target_y) == patch)
        .cloned()
        .expect("a row works the patch")
}

fn ladder_position(app: &App, patch: (u32, u32)) -> f32 {
    app.world
        .resource::<core_sim::ForageRegistry>()
        .patch(UVec2::new(patch.0, patch.1))
        .expect("the patch")
        .ladder_position()
}

/// Cap the Max of the row on `patch` at `max`, as a player's stated Max would.
fn cap_the_row(app: &mut App, patch: (u32, u32), max: u32) {
    let mut query = app.world.query::<&mut core_sim::LaborAllocation>();
    let mut capped = false;
    for mut allocation in query.iter_mut(&mut app.world) {
        // The chief owns the food order and stamps its rows' crews; the player's Max is stated on a
        // row the player crews, so the band's food order is released first.
        let works_it = allocation.assignments.iter().any(|row| {
            matches!(&row.target, LaborTarget::Forage { tile, .. } if (tile.x, tile.y) == patch)
        });
        if works_it {
            core_sim::keep_on_hand::release_order(&mut allocation, "food");
        }
        for row in allocation.assignments.iter_mut() {
            if let LaborTarget::Forage { tile, .. } = &row.target {
                if (tile.x, tile.y) == patch {
                    row.max_workers = Some(max);
                    capped = true;
                }
            }
        }
    }
    assert!(capped, "fixture: a row works {patch:?}");
}

/// ⛔ A far improved patch whose row is its single keeper: the keeper is at the source every turn,
/// no porter leaves, the keeping is paid, and the rung does not revert.
#[test]
fn a_far_patchs_lone_keeper_stays_and_the_rung_holds() {
    let mut app = town_with_a_held_patch();
    for _ in 0..WALK_OUT_TURNS {
        run_turn(&mut app);
    }
    cap_the_row(&mut app, FAR_PATCH, KEEPER_ONLY_MAX);
    // One turn to restaff down to the keeper; the rung is then read from the position it holds.
    run_turn(&mut app);
    let held = ladder_position(&app, FAR_PATCH);
    for _ in 0..KEEPER_ONLY_TURNS {
        run_turn(&mut app);
        let row = row_at(&frame_of(&mut app), FAR_PATCH);
        assert_eq!(row.party_workers, KEEPER_ONLY_MAX, "the row is its keeper");
        assert_eq!(
            row.hunters_on_the_road, 0,
            "the keeper is at the source, not walking a load home"
        );
        assert!(row.keep_hands > 0.0, "liveness: the row keeps something");
        assert!(
            ladder_position(&app, FAR_PATCH) >= held,
            "the keeping is paid every turn, so the rung does not revert"
        );
    }
}

/// A keeper with gatherers beside it: gatherers walk loads home, the keeper never leaves.
#[test]
fn gatherers_carry_loads_and_the_keeper_never_leaves() {
    let mut app = town_with_a_held_patch();
    let mut carried = false;
    for turn in 1..=TOWN_TURNS {
        run_turn(&mut app);
        let row = row_at(&frame_of(&mut app), FAR_PATCH);
        if turn > WALK_OUT_TURNS && row.keep_hands > 0.0 {
            let keepers = core_sim::WorkParty::keeping_heads_of(row.keep_hands);
            assert!(
                row.party_workers - row.hunters_on_the_road >= keepers,
                "turn {turn}: {} hands, {} on the road, {keepers} keeping",
                row.party_workers,
                row.hunters_on_the_road
            );
            carried |= row.hunters_on_the_road > 0;
        }
    }
    assert!(carried, "liveness: the gatherers walked a load");
}

/// A row with no keeping sends porters as it always did: its far rows still post parties whose
/// whole crew may walk (the town's unimproved patches).
#[test]
fn a_row_with_no_keeping_still_sends_its_porters() {
    let mut app = town_with_a_held_patch();
    let mut walked = false;
    for _ in 0..TOWN_TURNS {
        run_turn(&mut app);
        let frame = frame_of(&mut app);
        walked |= frame
            .populations
            .iter()
            .flat_map(|cohort| cohort.labor_assignments.iter())
            .any(|row| {
                row.party_workers > 0 && row.keep_hands == 0.0 && row.hunters_on_the_road > 0
            });
    }
    assert!(walked, "an unkept far row sends porters");
}

/// The forecast agrees with the turn: a keeper-only far row publishes no load coming home.
#[test]
fn a_keeper_only_rows_forecast_has_no_load_arriving() {
    let mut app = town_with_a_held_patch();
    for _ in 0..WALK_OUT_TURNS {
        run_turn(&mut app);
    }
    cap_the_row(&mut app, FAR_PATCH, KEEPER_ONLY_MAX);
    run_turn(&mut app);
    run_turn(&mut app);
    let row = row_at(&frame_of(&mut app), FAR_PATCH);
    assert_eq!(
        row.party_workers, KEEPER_ONLY_MAX,
        "fixture: the row is its keeper"
    );
    assert_eq!(row.hunters_on_the_road, 0);
    assert_eq!(row.load_home_in, 0, "no load lands within the horizon");
    assert_eq!(row.net_rate_home, 0.0, "nothing arrives home");
}
