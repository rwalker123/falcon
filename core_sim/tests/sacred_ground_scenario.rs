//! **The sacred-ground playtest scenario** (#703, `core_sim/scenarios/sacred_ground_playtest.json`).
//!
//! Loads the shipped file through the real loader and asserts on the ENCODED frame: tile A (the
//! three sources and a held monument), tile B (an abandoned place no band honours), tile C (short of
//! the adoption line), the home band under its raised cohesion ceiling and the crowded band over the
//! base one. Every expected number comes from the file or the shipped config.

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, publish_baseline_snapshot, run_turn, BeliefConfigHandle, EquipmentConfigHandle,
    SnapshotHistory, WellbeingConfigHandle,
};
use serde_json::Value;
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const FILE: &str = include_str!("../scenarios/sacred_ground_playtest.json");
/// Float tolerance on summed stocks.
const EPSILON: f32 = 1e-3;
/// Turns the held monument is watched for.
const WATCHED_TURNS: u32 = 5;

/// The file's tile entries and the places the test reads, taken from the file itself.
struct Places {
    a: UVec2,
    b: UVec2,
    c: UVec2,
    deaths_a: f32,
    gatherings_a: f32,
    monument_a: f32,
    home: UVec2,
    crowded: UVec2,
}

fn tile_of(entry: &Value) -> UVec2 {
    let at = &entry["at"];
    UVec2::new(
        at[0].as_u64().expect("x") as u32,
        at[1].as_u64().expect("y") as u32,
    )
}

fn places() -> Places {
    let file: Value = serde_json::from_str(FILE).expect("the scenario parses");
    let tiles = file["tiles"].as_array().expect("tiles");
    let a_entry = tiles
        .iter()
        .find(|entry| entry.get("belief_monument").is_some())
        .expect("tile A carries a monument stock");
    let others: Vec<&Value> = tiles.iter().filter(|entry| *entry != a_entry).collect();
    let amount = |entry: &Value| entry["belief"].as_f64().expect("deaths") as f32;
    let b_entry = others
        .iter()
        .copied()
        .max_by(|x, y| amount(x).total_cmp(&amount(y)))
        .expect("tile B");
    let c_entry = others
        .iter()
        .copied()
        .min_by(|x, y| amount(x).total_cmp(&amount(y)))
        .expect("tile C");
    let band = |id: &str| {
        let bands = file["factions"][0]["bands"].as_array().expect("bands");
        tile_of(
            bands
                .iter()
                .find(|band| band["id"] == id)
                .unwrap_or_else(|| panic!("band {id}")),
        )
    };
    Places {
        a: tile_of(a_entry),
        b: tile_of(b_entry),
        c: tile_of(c_entry),
        deaths_a: amount(a_entry),
        gatherings_a: a_entry["belief_gatherings"].as_f64().expect("gatherings") as f32,
        monument_a: a_entry["belief_monument"].as_f64().expect("monument") as f32,
        home: band("home"),
        crowded: band("crowded"),
    }
}

fn load() -> App {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(FILE, &ScenarioContext::from_world(&app.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    build_scenario_world(&mut app, &plan)
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    app
}

/// The encoded frame, decoded: `(x, y) -> (deaths, gatherings, monument, belief, weight)` per tile
/// and the band rows, read through the shipped codec.
fn frame(app: &mut App) -> Vec<u8> {
    publish_baseline_snapshot(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref()).to_vec()
}

struct TileRead {
    deaths: f32,
    gatherings: f32,
    monument: f32,
    belief: f32,
    weight: f32,
}

fn tile_at(bytes: &[u8], at: UVec2) -> TileRead {
    let envelope = fb::root_as_envelope(bytes).expect("a valid envelope");
    let tiles = envelope
        .payload_as_snapshot()
        .expect("a snapshot payload")
        .map()
        .and_then(|map| map.tiles())
        .expect("the tile list is published");
    let tile = tiles
        .iter()
        .find(|tile| tile.x() == at.x && tile.y() == at.y)
        .expect("every tile is published");
    TileRead {
        deaths: tile.beliefFromDeaths(),
        gatherings: tile.beliefFromGatherings(),
        monument: tile.beliefFromMonument(),
        belief: tile.belief(),
        weight: tile.beliefWeight(),
    }
}

struct BandRead {
    headcount: u32,
    ceiling: u32,
    morale_cohesion: i64,
    anchor: Option<UVec2>,
}

fn band_at(bytes: &[u8], at: UVec2) -> BandRead {
    let envelope = fb::root_as_envelope(bytes).expect("a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("a snapshot payload")
        .population()
        .and_then(|section| section.populations())
        .expect("the cohort list is published")
        .iter()
        .find(|row| row.currentX() == at.x && row.currentY() == at.y)
        .expect("a band stands there");
    BandRead {
        headcount: row.cohesionHeadcount(),
        ceiling: row.cohesionCeiling(),
        morale_cohesion: row.moraleCohesion(),
        anchor: row
            .hasBeliefAnchor()
            .then(|| UVec2::new(row.beliefAnchorX(), row.beliefAnchorY())),
    }
}

/// Tile A shows all three sources and is sacred; B is sacred with no band honouring it; C holds
/// belief and is not sacred.
#[test]
fn the_three_places_read_as_the_file_stages_them() {
    let places = places();
    let mut app = load();
    run_turn(&mut app);
    let bytes = frame(&mut app);
    let per_turn = app
        .world
        .resource::<BeliefConfigHandle>()
        .get()
        .improvement_belief
        .first()
        .expect("the monument source is shipped")
        .per_turn;

    let a = tile_at(&bytes, places.a);
    // The band standing here buries its own dead (and the two bands meeting can hold a gathering) on
    // top of the staged stocks, so they only grow.
    assert!(a.deaths >= places.deaths_a - EPSILON);
    assert!(a.gatherings >= places.gatherings_a - EPSILON);
    // The held monument has credited the turn that just ran.
    assert!(a.monument >= places.monument_a - EPSILON);
    assert!(a.monument <= places.monument_a + per_turn * WATCHED_TURNS as f32);
    assert!((a.belief - (a.deaths + a.gatherings + a.monument)).abs() < EPSILON);
    assert!(a.weight > 0.0, "tile A is sacred ground");

    let b = tile_at(&bytes, places.b);
    assert!(b.weight > 0.0, "tile B is sacred ground");
    assert!(
        b.gatherings == 0.0 && b.monument == 0.0,
        "B is the dead alone"
    );
    for at in [places.home, places.crowded] {
        assert_ne!(
            band_at(&bytes, at).anchor,
            Some(places.b),
            "no band honours the abandoned place"
        );
    }

    let c = tile_at(&bytes, places.c);
    assert!(c.belief > 0.0, "tile C holds a little belief");
    assert_eq!(c.weight, 0.0, "and is short of the adoption line");
}

/// The home band stands on the sacred tile and holds together; the crowded band stands on bare
/// ground and does not.
#[test]
fn the_home_band_holds_together_and_the_crowded_band_does_not() {
    let places = places();
    let mut app = load();
    run_turn(&mut app);
    let bytes = frame(&mut app);
    let base = app
        .world
        .resource::<WellbeingConfigHandle>()
        .get()
        .cohesion
        .base_ceiling
        .round() as u32;

    let home = band_at(&bytes, places.home);
    assert!(home.headcount <= home.ceiling);
    assert!(home.ceiling > base, "belief underfoot raises the ceiling");
    assert_eq!(home.morale_cohesion, 0);

    let crowded = band_at(&bytes, places.crowded);
    assert!(crowded.headcount > crowded.ceiling);
    // The ground holds only what the crowd itself has buried since load, so its ceiling sits far
    // under the sacred tile's and never under the base.
    assert!(crowded.ceiling >= base);
    assert!(crowded.ceiling < home.ceiling);
    assert!(crowded.morale_cohesion < 0);
}

/// The held monument adds the configured amount to tile A's monument stock every turn.
#[test]
fn the_held_monument_grows_by_the_configured_amount_each_turn() {
    let places = places();
    let mut app = load();
    let per_turn = app
        .world
        .resource::<BeliefConfigHandle>()
        .get()
        .improvement_belief
        .first()
        .expect("the monument source is shipped")
        .per_turn;
    let before = tile_at(&frame(&mut app), places.a).monument;
    for _ in 0..WATCHED_TURNS {
        run_turn(&mut app);
    }
    let after = tile_at(&frame(&mut app), places.a).monument;
    assert!(
        (after - before - WATCHED_TURNS as f32 * per_turn).abs() < EPSILON,
        "monument stock grew {} over {WATCHED_TURNS} turns, expected {}",
        after - before,
        WATCHED_TURNS as f32 * per_turn
    );
}
