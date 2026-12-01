//! **THE TOWN SCENARIO'S BANDS WORK THE GROUND NEAREST TO THEM** (the Duskmere playtest,
//! `core_sim/scenarios/settlement_town_playtest.json`): three chief-led bands of one people share the
//! land around (13, 11), (16, 11) and (13, 14). A source two of them could work goes to the nearer band
//! (`source_holders`: wrap-aware hex distance from the camp, ties to the lower band number), a nearer band
//! that does not list it leaves it to the next, and no band sits idle on ground that gives food. Read off
//! the published frame, on the shipped load path.

use core_sim::grid_utils::hex_distance_wrapped;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn, EquipmentConfigHandle};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
/// The camps of the scenario's three bands: Rushford, the east band and Duskmere.
const CAMPS: [(u32, u32); 3] = [(13, 11), (16, 11), (13, 14)];
const DUSKMERE: (u32, u32) = (13, 14);
const RUSHFORD: (u32, u32) = (13, 11);
/// Turns the playtest advanced.
const TURNS: u32 = 3;
/// The turns the no-double-booking rule is read at.
const BOOKING_TURNS: u32 = 5;
const EAST: (u32, u32) = (16, 11);
/// The grid width of the scenario's map.
const WIDTH: u32 = 80;
/// The most of a band that may be idle while its food order is short: a tenth.
const IDLE_SHARE_DIVISOR: u32 = 10;
/// A food row this many tiles of walk or fewer counts as near camp.
const NEAR_WALK: u32 = 2;
/// The gatherable patches within about 6 hexes of Duskmere's camp.
const NEAR_PATCHES: [(u32, u32); 5] = [(9, 11), (18, 14), (12, 13), (10, 15), (18, 12)];

#[test]
fn each_band_works_the_near_ground_it_is_nearest_to_and_none_sits_idle() {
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
    let band_at = |camp: (u32, u32)| {
        decoded
            .populations
            .iter()
            .find(|cohort| (cohort.current_x, cohort.current_y) == camp)
            .expect("the band at the camp is published")
    };
    // `(x, y, walk, workers)` of a band's forage rows.
    let rows = |camp: (u32, u32)| -> Vec<(u32, u32, u32, u32)> {
        band_at(camp)
            .labor_assignments
            .iter()
            .filter(|row| row.kind == "forage")
            .map(|row| (row.target_x, row.target_y, row.walk_tiles, row.workers))
            .collect()
    };
    let workers_on = |camp: (u32, u32), patch: (u32, u32)| -> u32 {
        rows(camp)
            .iter()
            .filter(|row| (row.0, row.1) == patch)
            .map(|row| row.3)
            .sum()
    };
    // Every near patch is worked by the band nearest to it (ties to the lower band number, which the
    // scenario's camps never reach), and by no other band.
    for patch in NEAR_PATCHES {
        let nearest = *CAMPS
            .iter()
            .min_by_key(|camp| {
                hex_distance_wrapped(bevy_uvec(**camp), bevy_uvec(patch), WIDTH, true)
            })
            .expect("a camp");
        assert!(
            workers_on(nearest, patch) > 0,
            "{patch:?} is worked by the band nearest to it at {nearest:?}"
        );
        for camp in CAMPS.into_iter().filter(|camp| *camp != nearest) {
            assert_eq!(
                workers_on(camp, patch),
                0,
                "{patch:?} is not also worked from {camp:?}"
            );
        }
    }
    // Duskmere's nearest row is next to its camp, and neither it nor Rushford sits idle.
    let duskmere = band_at(DUSKMERE);
    let nearest_walk = rows(DUSKMERE)
        .iter()
        .filter(|row| row.3 > 0)
        .map(|row| row.2)
        .min()
        .expect("Duskmere works forage");
    assert!(
        nearest_walk <= NEAR_WALK,
        "Duskmere's nearest row is a short walk: {nearest_walk}"
    );
    for band in [duskmere, band_at(RUSHFORD)] {
        // Idle hands are the land's limit: the food order reads `land` with every wanted head staffed.
        if band.idle_workers * IDLE_SHARE_DIVISOR > band.size {
            let food = band
                .band_orders
                .iter()
                .find(|order| order.kind == "food")
                .expect("a food order");
            assert_eq!(food.limit, "land", "idle hands are the land's limit");
            assert_eq!(food.hold_heads, food.hold_wanted);
        }
    }
}

fn bevy_uvec(at: (u32, u32)) -> bevy::math::UVec2 {
    bevy::math::UVec2::new(at.0, at.1)
}

/// One published forage row: `(x, y, workers)`.
type Worked = (u32, u32, u32);

/// What one band publishes after a turn.
#[derive(Debug, Clone)]
struct BandRead {
    camp: (u32, u32),
    size: u32,
    idle: u32,
    rows: Vec<Worked>,
    /// The food order's `(holdHeads, holdWanted, limit)`.
    food: (u32, u32, String),
}

/// Run the scenario and read every band off the published frame after each of `turns` turns. With
/// `swap`, Rushford and Duskmere trade band numbers first, so band order is the only thing that changes.
fn run_and_read(swap: bool, turns: u32) -> Vec<Vec<BandRead>> {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    if swap {
        let tiles: std::collections::HashMap<_, _> = app
            .world
            .query::<(bevy::prelude::Entity, &core_sim::Tile)>()
            .iter(&app.world)
            .map(|(entity, tile)| (entity, (tile.position.x, tile.position.y)))
            .collect();
        let mut query = app
            .world
            .query::<(&core_sim::PopulationCohort, &mut core_sim::BandId)>();
        let held: Vec<(core_sim::BandId, (u32, u32))> = query
            .iter(&app.world)
            .map(|(cohort, id)| (*id, tiles[&cohort.current_tile]))
            .filter(|(_, at)| *at == RUSHFORD || *at == DUSKMERE)
            .collect();
        assert_eq!(held.len(), 2, "both bands found");
        for (cohort, mut id) in query.iter_mut(&mut app.world) {
            let at = tiles[&cohort.current_tile];
            if at == RUSHFORD || at == DUSKMERE {
                let other = held
                    .iter()
                    .find(|(_, held_at)| *held_at != at)
                    .expect("other");
                *id = other.0;
            }
        }
    }
    let mut out = Vec::new();
    for _ in 0..turns {
        run_turn(&mut app);
        core_sim::recapture_snapshot_in_place(&mut app.world);
        let snapshot = app
            .world
            .resource::<core_sim::SnapshotHistory>()
            .latest_entry()
            .expect("a snapshot was captured")
            .snapshot;
        let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
        let decoded =
            sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
        out.push(
            CAMPS
                .iter()
                .map(|camp| {
                    let band = decoded
                        .populations
                        .iter()
                        .find(|cohort| (cohort.current_x, cohort.current_y) == *camp)
                        .expect("band");
                    let mut rows: Vec<Worked> = band
                        .labor_assignments
                        .iter()
                        .filter(|row| row.kind == "forage" && row.workers > 0)
                        .map(|row| (row.target_x, row.target_y, row.workers))
                        .collect();
                    rows.sort_unstable();
                    let food = band
                        .band_orders
                        .iter()
                        .find(|order| order.kind == "food")
                        .map(|order| (order.hold_heads, order.hold_wanted, order.limit.clone()))
                        .expect("a led band holds a food order");
                    BandRead {
                        camp: *camp,
                        size: band.size,
                        idle: band.idle_workers,
                        rows,
                        food,
                    }
                })
                .collect(),
        );
    }
    out
}

#[test]
fn no_source_is_worked_by_two_bands_on_any_published_frame() {
    for (turn, bands) in run_and_read(false, BOOKING_TURNS).iter().enumerate() {
        let mut seen: std::collections::HashMap<(u32, u32), (u32, u32)> = Default::default();
        for band in bands {
            for (x, y, _) in &band.rows {
                if let Some(other) = seen.insert((*x, *y), band.camp) {
                    panic!(
                        "turn {}: ({x}, {y}) is worked by {other:?} and {:?}",
                        turn + 1,
                        band.camp
                    );
                }
            }
        }
    }
}

#[test]
fn the_nearest_band_takes_a_source_whatever_the_band_numbers() {
    let plain = run_and_read(false, TURNS);
    let swapped = run_and_read(true, TURNS);
    // A source two camps stand equally far from goes to the lower band number, which the swap moves:
    // only the sources one camp is strictly nearest to are compared.
    let strictly_nearest = |x: u32, y: u32| -> Option<(u32, u32)> {
        let mut by_distance: Vec<(u32, (u32, u32))> = CAMPS
            .iter()
            .map(|camp| {
                (
                    hex_distance_wrapped(bevy_uvec(*camp), bevy_uvec((x, y)), WIDTH, true),
                    *camp,
                )
            })
            .collect();
        by_distance.sort_unstable();
        (by_distance[0].0 < by_distance[1].0).then_some(by_distance[0].1)
    };
    let held = |bands: &Vec<BandRead>| {
        bands
            .iter()
            .flat_map(|band| band.rows.iter().map(move |(x, y, _)| (band.camp, *x, *y)))
            // Only a source worked by the camp strictly nearest it: where that camp's chief has left the
            // source (it listed fewer rows beside the bench), the next camp to list it is a tie the
            // band numbers break, which is exactly what the swap moves.
            .filter(|(camp, x, y)| strictly_nearest(*x, *y) == Some(*camp))
            .collect::<std::collections::BTreeSet<_>>()
    };
    let mut compared = 0;
    for (turn, (a, b)) in plain.iter().zip(&swapped).enumerate() {
        assert_eq!(
            held(a),
            held(b),
            "turn {}: swapping two band numbers moves who works what",
            turn + 1
        );
        compared += held(a).len();
    }
    assert!(compared > 0, "**LIVENESS**: some sources were compared");
}

#[test]
fn a_band_whose_hands_sit_idle_is_held_by_the_land_not_by_the_nearest_rule() {
    // The east band's camp is boxed in by two nearer-to-the-rest camps; the sources it is nearest to are all
    // it lists, and when its hands outnumber what that land gives, the order says so (`land`) with every
    // wanted head already staffed.
    let last = run_and_read(false, TURNS).pop().expect("a turn");
    let east = last.iter().find(|band| band.camp == EAST).expect("east");
    assert!(!east.rows.is_empty(), "**LIVENESS**: east works its land");
    if east.idle * IDLE_SHARE_DIVISOR > east.size {
        let (hold_heads, hold_wanted, limit) = &east.food;
        assert_eq!(limit, "land", "idle hands are explained by the land");
        assert_eq!(
            hold_heads, hold_wanted,
            "every head the order wanted is staffed"
        );
    }
}
