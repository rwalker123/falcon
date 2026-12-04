//! **The tribe bench playtest scenario** (#864, `core_sim/scenarios/tribe_bench_playtest.json`): a
//! tribe of three chiefed bands with a road and a storage pit among its works, and no builder or road
//! kit anywhere, so the levy crews go short and the Crafting panel marks what is for the tribe.
//! Driven through the library path the server's `load_scenario` runs, and read off the encoded frame.

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext, ScenarioRefusal};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, BandId, EquipmentConfigHandle,
    PopulationCohort, SnapshotHistory, Tile,
};
use serde_json::{json, Value};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const SCENARIO: &str = include_str!("../scenarios/tribe_bench_playtest.json");
/// The camps the file places its bands at.
const HOME_AT: UVec2 = UVec2::new(13, 11);
const EAST_AT: UVec2 = UVec2::new(16, 11);
/// The most turns the auto-craft band may take to show an order marked for the tribe.
const AUTO_ORDER_CAP: u32 = 6;
/// The road kit item the tribe's road builders go without.
const ROAD_KIT_ITEM: &str = "earthmoving";

fn try_load(text: &str) -> Result<App, Vec<ScenarioRefusal>> {
    let mut app = build_test_app();
    // The shipped equipment config: the real game spawns a band owning no gear, so what the file
    // equips is what a playtester gets.
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(text, &ScenarioContext::from_world(&app.world))?;
    build_scenario_world(&mut app, &plan)?;
    Ok(app)
}

fn load(text: &str) -> App {
    try_load(text).unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
}

/// One band's suggestion row: `(itemId, count, forTribeCount, [each source's forTribe])`.
type SuggestionRow = (String, u32, u32, Vec<bool>);
/// One bench order: `(recipeId, count, made, forTribe)`.
type OrderRow = (String, u32, u32, u32);

/// What one band publishes.
#[derive(Debug, Default)]
struct BandFrame {
    suggestions: Vec<SuggestionRow>,
    orders: Vec<OrderRow>,
}

fn band_frame(app: &mut App, at: UVec2) -> BandFrame {
    recapture_snapshot_in_place(&mut app.world);
    let band_id = {
        let mut query = app.world.query::<(&PopulationCohort, &BandId)>();
        query
            .iter(&app.world)
            .find(|(cohort, _)| {
                app.world
                    .get::<Tile>(cohort.current_tile)
                    .is_some_and(|tile| tile.position == at)
            })
            .map(|(_, id)| id.0)
            .expect("a band stands at the camp")
    };
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let cohort = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.population())
        .and_then(|section| section.populations())
        .expect("the population section carries the cohort list")
        .iter()
        .find(|cohort| cohort.bandId() == band_id)
        .expect("the band is published");
    BandFrame {
        suggestions: cohort
            .craftSuggestions()
            .map(|rows| {
                rows.iter()
                    .map(|row| {
                        (
                            row.itemId().unwrap_or_default().to_string(),
                            row.count(),
                            row.forTribeCount(),
                            row.sources()
                                .map(|sources| sources.iter().map(|s| s.forTribe()).collect())
                                .unwrap_or_default(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default(),
        orders: cohort
            .bench()
            .and_then(|bench| bench.orders())
            .map(|rows| {
                rows.iter()
                    .map(|row| {
                        (
                            row.recipeId().unwrap_or_default().to_string(),
                            row.count(),
                            row.made(),
                            row.forTribe(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default(),
    }
}

/// **THE FILE LOADS, AND HOME'S MAKE NEXT MARKS THE ROAD KIT FOR THE TRIBE** once the first turn has
/// settled the levy crews' gear: a suggestion with `forTribeCount > 0` whose sources include levy builds.
#[test]
fn home_lists_the_road_kit_as_for_the_tribe_after_the_first_turn() {
    let mut app = load(SCENARIO);
    run_turn(&mut app);
    let frame = band_frame(&mut app, HOME_AT);
    let (_, count, for_tribe, sources) = frame
        .suggestions
        .iter()
        .find(|(item, ..)| item == ROAD_KIT_ITEM)
        .unwrap_or_else(|| panic!("{ROAD_KIT_ITEM} is suggested: {:?}", frame.suggestions));
    eprintln!("home turn 1: {ROAD_KIT_ITEM} x{count}, {for_tribe} for the tribe");
    assert!(*for_tribe > 0, "some of the {count} are for the tribe");
    assert!(sources.iter().any(|for_tribe| *for_tribe));
    // Auto-craft is off, so the road kit is not queued; the chief's own jobs' gear orders are his and may stand.
    assert!(
        frame
            .orders
            .iter()
            .all(|(recipe, ..)| recipe != ROAD_KIT_ITEM),
        "home has auto-craft off, so the road kit is not queued for it: {:?}",
        frame.orders
    );
}

/// **THE AUTO-CRAFT BAND'S BENCH QUEUE SHOWS AN ORDER MARKED FOR THE TRIBE** within a few turns.
#[test]
fn the_auto_craft_bands_queue_shows_an_order_marked_for_the_tribe() {
    let mut app = load(SCENARIO);
    let mut seen = None;
    for turn in 1..=AUTO_ORDER_CAP {
        run_turn(&mut app);
        let frame = band_frame(&mut app, EAST_AT);
        if let Some(order) = frame.orders.iter().find(|order| order.3 > 0) {
            seen = Some((turn, order.clone()));
            break;
        }
    }
    let (turn, (recipe, count, _, for_tribe)) =
        seen.expect("an order marked for the tribe within a few turns");
    eprintln!("east turn {turn}: {recipe} x{count}, {for_tribe} for the tribe");
    assert!(for_tribe > 0 && for_tribe <= count);
}

/// **EAST CARRIES THE PAVING OF A DIRT ROAD, so its queue also marks the stone dressing for the tribe**
/// (a second marked item beside the earthmoving). The pit south carries builds with no tool at all (the
/// storage pit rung asks for none), so it has nothing to mark.
#[test]
fn the_paving_carrier_queues_stone_dressing_for_the_tribe() {
    let mut app = load(SCENARIO);
    run_turn(&mut app);
    let frame = band_frame(&mut app, EAST_AT);
    eprintln!("east turn 1 orders: {:?}", frame.orders);
    let order = frame
        .orders
        .iter()
        .find(|order| order.0 == "stone_dressing")
        .unwrap_or_else(|| panic!("a stone dressing order: {:?}", frame.orders));
    assert!(order.3 > 0, "{order:?}");
}

/// A file's `works` are checked in pass 1 against the tribe's own members and the ladder's branches.
#[test]
fn a_work_naming_a_band_outside_the_tribe_or_an_unknown_branch_is_refused() {
    let mut file: Value = serde_json::from_str(SCENARIO).unwrap();
    let work = &mut file["factions"][0]["tribes"][0]["works"][0];
    work["band"] = json!("nobody");
    work["branch"] = json!("no_such_branch");
    let refusals = try_load(&file.to_string()).expect_err("both are refused");
    let paths: Vec<&str> = refusals.iter().map(|r| r.path.as_str()).collect();
    assert!(
        paths.contains(&"factions[0].tribes[0].works[0].band"),
        "{paths:?}"
    );
    assert!(
        paths.contains(&"factions[0].tribes[0].works[0].branch"),
        "{paths:?}"
    );
}

/// A refusal the verb makes on replay stops the load at the work, with the verb's own message.
#[test]
fn a_work_the_verb_refuses_stops_the_load_at_the_work() {
    let mut file: Value = serde_json::from_str(SCENARIO).unwrap();
    file["factions"][0]["tribes"][0]["works"][0]["target_rung"] = json!(null);
    let refusals = try_load(&file.to_string()).expect_err("a road work needs its rung");
    assert!(
        refusals
            .iter()
            .any(|r| r.path == "factions[0].tribes[0].works[0]"),
        "{refusals:?}"
    );
}

/// The turns the one-band-per-source reading is taken at.
const BOOKING_TURNS: u32 = 5;

/// No take source is worked by two bands of the tribe on any published frame.
#[test]
fn no_source_is_worked_by_two_bands_on_any_published_frame() {
    let mut app = load(SCENARIO);
    let mut worked_rows = 0;
    for turn in 1..=BOOKING_TURNS {
        run_turn(&mut app);
        recapture_snapshot_in_place(&mut app.world);
        let frame = app
            .world
            .resource::<SnapshotHistory>()
            .latest_entry()
            .expect("a snapshot was captured")
            .snapshot;
        let bytes = sim_schema::encode_snapshot_flatbuffer(frame.as_ref());
        let decoded =
            sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
        let mut seen: std::collections::HashMap<(String, u32, u32), (u32, u32)> =
            Default::default();
        for band in &decoded.populations {
            for row in band
                .labor_assignments
                .iter()
                .filter(|row| matches!(row.kind.as_str(), "forage" | "extract") && row.workers > 0)
            {
                worked_rows += 1;
                let at = (band.current_x, band.current_y);
                if let Some(other) = seen.insert((row.kind.clone(), row.target_x, row.target_y), at)
                {
                    panic!(
                        "turn {turn}: ({}, {}) is worked from {other:?} and {at:?}",
                        row.target_x, row.target_y
                    );
                }
            }
        }
    }
    assert!(worked_rows > 0, "**LIVENESS**: the bands worked sources");
}
