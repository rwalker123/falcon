//! **The travel grounds follow the world** (`docs/plan_terrain_movement.md` §5): a road built, a
//! hex discovered, a terrain edited and a config reloaded each change the next answer, with no one
//! telling the cache.

use std::sync::Arc;

use bevy::{ecs::system::SystemState, prelude::*};
use core_sim::{
    build_test_app,
    travel::{Goal, PathOutcome, Travel, TravelClass, TravelGrounds},
    FactionId, LadderConfigHandle, MovementConfig, MovementConfigHandle, RoadRegistry,
    SimulationConfig, Tile, TileRegistry, VisibilityLedger,
};
use sim_runtime::{TerrainTags, TerrainType};

const PEOPLE: FactionId = FactionId(0);
const CLASS: TravelClass = TravelClass::Everyone;
/// Far enough up the route branch to hold a paved road.
const PAVED_POSITION: f32 = 10_000.0;
const HEXES: u32 = 4;

/// A generated world with a flat run of `HEXES` plain hexes to walk east along.
fn world_with_a_run() -> (App, UVec2, UVec2) {
    let mut app = build_test_app();
    app.update();
    let from = UVec2::new(10, 10);
    let to = UVec2::new(from.x + HEXES, from.y);
    for x in from.x..=to.x {
        set_terrain(&mut app, UVec2::new(x, from.y), TerrainType::AlluvialPlain);
    }
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    (app, from, to)
}

fn set_terrain(app: &mut App, at: UVec2, terrain: TerrainType) {
    let entity = app
        .world
        .resource::<TileRegistry>()
        .index(at.x, at.y)
        .expect("on the map");
    let mut tile = app.world.get_mut::<Tile>(entity).expect("a tile");
    tile.terrain = terrain;
    tile.terrain_tags = TerrainTags::FERTILE;
    tile.river_edges = 0;
}

fn time(app: &App, from: UVec2, to: UVec2) -> u32 {
    let mut travel = TravelGrounds::in_world(&app.world);
    match &*travel.path(PEOPLE, CLASS, from, Goal::Hex(to)) {
        PathOutcome::Found(path) => path.total,
        other => panic!("no way: {other:?}"),
    }
}

#[test]
fn a_terrain_edit_a_road_and_a_config_reload_each_change_the_next_answer() {
    let (mut app, from, to) = world_with_a_run();
    let plain = time(&app, from, to);
    assert!(plain <= HEXES * 1000);
    assert_eq!(time(&app, from, to), plain);

    for x in from.x..=to.x {
        set_terrain(&mut app, UVec2::new(x, from.y), TerrainType::Floodplain);
    }
    let flooded = time(&app, from, to);
    assert_ne!(flooded, plain);

    let ladder = app.world.resource::<LadderConfigHandle>().get();
    for x in from.x..=to.x {
        app.world
            .resource_mut::<RoadRegistry>()
            .road_or_trail(UVec2::new(x, from.y), &ladder)
            .set_position(PAVED_POSITION, &ladder);
    }
    let paved = time(&app, from, to);
    assert!(paved < flooded, "{paved} against {flooded}");

    let mut config = (*MovementConfig::builtin()).clone();
    config.modes.foot.closed_terrain = vec![TerrainType::Floodplain];
    app.world
        .resource_mut::<MovementConfigHandle>()
        .replace(Arc::new(config));
    let mut travel = TravelGrounds::in_world(&app.world);
    assert!(travel
        .ground(PEOPLE, CLASS)
        .is_closed(UVec2::new(from.x + 1, from.y)));
}

#[test]
fn a_discovered_hex_changes_the_next_answer() {
    let (mut app, from, to) = world_with_a_run();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = true;
    let (width, height) = {
        let registry = app.world.resource::<TileRegistry>();
        (registry.width, registry.height)
    };
    {
        let mut ledger = app.world.resource_mut::<VisibilityLedger>();
        let map = ledger.ensure_faction(PEOPLE, width, height);
        for y in 0..height {
            for x in 0..width {
                map.mark_unexplored(x, y);
            }
        }
    }
    let unseen = MovementConfig::builtin().unseen_cost;
    assert_eq!(time(&app, from, to), HEXES * unseen);

    let next = UVec2::new(from.x + 1, from.y);
    app.world
        .resource_mut::<VisibilityLedger>()
        .ensure_faction(PEOPLE, width, height)
        .discover(next.x, next.y, 1);
    let mut travel = TravelGrounds::in_world(&app.world);
    assert!(travel.ground(PEOPLE, CLASS).is_known(next));
    assert!(time(&app, from, to) < HEXES * unseen);
}

#[test]
fn a_system_reads_the_world_as_it_stands_on_each_run() {
    let (mut app, from, to) = world_with_a_run();
    let mut state: SystemState<Travel> = SystemState::new(&mut app.world);
    let turns = |app: &mut App, state: &mut SystemState<Travel>| {
        state
            .get_mut(&mut app.world)
            .turns(PEOPLE, CLASS, from, Goal::Hex(to), 100, 0)
            .expect("open")
    };
    let before = turns(&mut app, &mut state);
    for x in from.x..=to.x {
        set_terrain(&mut app, UVec2::new(x, from.y), TerrainType::Floodplain);
    }
    // A run of a system has its own change tick.
    app.world.increment_change_tick();
    assert!(turns(&mut app, &mut state) > before);
}
