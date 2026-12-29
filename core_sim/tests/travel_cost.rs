//! **What a travel search costs inside the engine** (`docs/plan_terrain_movement.md` §8).
//! Printed, never asserted.
//!
//! ```text
//! cargo test -p core_sim --release --test travel_cost -- --ignored --nocapture
//! ```

use std::time::{Duration, Instant};

use bevy::prelude::*;
use core_sim::{
    build_test_app, run_turn,
    travel::{find_path, flood, Goal, Ground, PathOutcome, TravelClass, TravelGrounds},
    FactionId, MovementConfig, MovementConfigHandle, SimulationConfig, Tile, TileRegistry,
};
use sim_runtime::{TerrainTags, TerrainType};

const TURNS: usize = 5;
const PAIRS: usize = 4000;
const GROUND_SAMPLES: usize = 10;
/// The field's reach, in turns at the pace on foot.
const FIELD_TURNS: u32 = 20;
const SHORT_HOPS: usize = 12;
const MEDIUM_HOPS: usize = 40;

fn millis(total: Duration, count: usize) -> f64 {
    total.as_secs_f64() * 1000.0 / count.max(1) as f64
}

fn measure(size: UVec2, closed: bool) {
    let mut app = build_test_app();
    {
        let mut config = app.world.resource_mut::<SimulationConfig>();
        config.grid_size = size;
        config.fog_enabled = false;
    }
    if closed {
        let mut config = (*MovementConfig::builtin()).clone();
        config.modes.foot.closed_tags = TerrainTags::WATER;
        config.modes.foot.closed_terrain =
            vec![TerrainType::AlpineMountain, TerrainType::ActiveVolcanoSlope];
        app.world
            .resource_mut::<MovementConfigHandle>()
            .replace(std::sync::Arc::new(config));
    }
    for _ in 0..TURNS {
        run_turn(&mut app);
    }
    let pace = app
        .world
        .resource::<MovementConfigHandle>()
        .get()
        .pace
        .on_foot;
    let registry = app.world.resource::<TileRegistry>();
    let (width, height) = (registry.width, registry.height);
    let land: Vec<UVec2> = registry
        .tiles
        .iter()
        .filter_map(|&entity| app.world.get::<Tile>(entity))
        .filter(|tile| !tile.terrain_tags.contains(TerrainTags::WATER))
        .map(|tile| tile.position)
        .collect();

    // A first ground per people is a full build; a reader after that only checks it.
    let mut build = Duration::ZERO;
    for faction in 0..GROUND_SAMPLES {
        let started = Instant::now();
        TravelGrounds::in_world(&app.world)
            .ground(FactionId(faction as u32), TravelClass::Everyone);
        build += started.elapsed();
    }
    let mut check = Duration::ZERO;
    for _ in 0..GROUND_SAMPLES {
        let started = Instant::now();
        TravelGrounds::in_world(&app.world).ground(FactionId(0), TravelClass::Everyone);
        check += started.elapsed();
    }
    let ground: std::sync::Arc<Ground> =
        TravelGrounds::in_world(&app.world).ground(FactionId(0), TravelClass::Everyone);

    let mut buckets = [(Duration::ZERO, 0usize); 4];
    for pair in 0..PAIRS {
        // A fixed spread of pairs, every other one close by.
        let from = land[(pair * 7919) % land.len()];
        let to = if pair % 2 == 0 {
            let near = (pair * 31) % 120;
            land[(pair * 7919 + near) % land.len()]
        } else {
            land[(pair * 104_729 + land.len() / 3) % land.len()]
        };
        let started = Instant::now();
        let outcome = find_path(&ground, from, Goal::Hex(to), &[]);
        let spent = started.elapsed();
        let bucket = match outcome {
            PathOutcome::Found(path) if path.tiles.len() <= SHORT_HOPS => 0,
            PathOutcome::Found(path) if path.tiles.len() <= MEDIUM_HOPS => 1,
            PathOutcome::Found(_) => 2,
            PathOutcome::NoWayThrough { .. } => 3,
        };
        buckets[bucket].0 += spent;
        buckets[bucket].1 += 1;
    }

    let mut field = Duration::ZERO;
    let mut field_hexes = 0;
    let mut whole = Duration::ZERO;
    let samples = 100;
    for sample in 0..samples {
        let from = land[(sample * 7919) % land.len()];
        let started = Instant::now();
        field_hexes += flood(&ground, from, pace * FIELD_TURNS).hexes.len();
        field += started.elapsed();
        let started = Instant::now();
        flood(&ground, from, u32::MAX);
        whole += started.elapsed();
    }

    let profile = if cfg!(debug_assertions) {
        "DEBUG build"
    } else {
        "release build"
    };
    println!(
        "\n=== travel cost, {width}x{height}, water and mountains {}, {profile} ===",
        if closed { "closed" } else { "open" }
    );
    println!(
        "ground build      {:>9.4} ms",
        millis(build, GROUND_SAMPLES)
    );
    println!(
        "ground check      {:>9.4} ms",
        millis(check, GROUND_SAMPLES)
    );
    for (label, (total, count)) in ["path <=12", "path 13-40", "path 41+", "no way through"]
        .iter()
        .zip(buckets)
    {
        println!("{label:<17} {:>9.4} ms  ({count})", millis(total, count));
    }
    println!(
        "field {FIELD_TURNS} turns    {:>9.4} ms  (mean {} hexes)",
        millis(field, samples),
        field_hexes / samples
    );
    println!("whole landmass    {:>9.4} ms", millis(whole, samples));
}

#[test]
#[ignore = "measurement harness — run with --ignored --nocapture"]
fn measure_travel_search() {
    let shipped = build_test_app()
        .world
        .resource::<SimulationConfig>()
        .grid_size;
    for size in [shipped, UVec2::new(256, 192)] {
        for closed in [false, true] {
            measure(size, closed);
        }
    }
}
