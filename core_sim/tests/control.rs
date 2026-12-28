//! **Control: how firmly a people holds each hex, recomputed every turn** (#1063,
//! `.claude/rules/core_sim/borders.md`). The shapes of the formula are proved on the pure
//! [`control_grid`]; the gathering of its inputs from the world, the independence of two peoples and
//! the wiring into the turn are proved on built worlds.

mod faction_support;

use std::path::Path;

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::*;

use core_sim::army::{OrderOfBattle, Unit, UnitId, UnitKind};
use core_sim::control::advance_control;
use core_sim::grid_utils::hex_distance_wrapped;
use core_sim::{
    control_grid, run_turn, BandId, ControlConfig, ControlGrid, ControlMap, FactionId, ForagePatch,
    ForageRegistry, Herd, HerdRegistry, LaborAllocation, LaborTarget, LadderConfigHandle,
    PeopleStanding, PopulationCohort, ResidentBand, RoadKeeper, RoadRegistry, SizeClass,
    StandingBand, Tile, TileRegistry,
};
use faction_support::{one_faction_world, two_faction_world, HOME, RIVAL};

const GRID: ControlGrid = ControlGrid {
    width: 40,
    height: 30,
    wrap_horizontal: false,
};
const CAMP: UVec2 = UVec2::new(20, 15);
/// Opening stock, regrowth and body mass of the fixture herd: any sane herd will do, none is read.
const HERD_BIOMASS: f32 = 120.0;
const HERD_REGROWTH: f32 = 0.15;
const HERD_BODY_MASS: f32 = 30.0;
/// Capacity of the fixture forage patches.
const PATCH_CAPACITY: f32 = 100.0;
/// A band of about a hundred and fifty people, past the radius a small camp has.
const BIG_BAND: u32 = 150;
/// How far past the presence radius the worked patch lies.
const BEYOND_PRESENCE: u32 = 3;
const TOLERANCE: f32 = 1.0e-5;
const FULL_SCORE: f32 = 100.0;
/// Every lever far above one, so the five terms sum well past it.
const HUGE_WEIGHT: f32 = 10.0;

fn config() -> ControlConfig {
    ControlConfig::default()
}

/// The shipped config with one JSON pointer replaced.
fn config_with(pointer: &str, value: f32) -> ControlConfig {
    let mut json: serde_json::Value =
        serde_json::from_str(core_sim::control_config_builtin_json()).unwrap();
    *json
        .pointer_mut(pointer)
        .expect("the pointer names a lever") = serde_json::json!(value);
    ControlConfig::from_json_str(&json.to_string()).expect("the patched config is valid")
}

fn at(grid: &[f32], tile: UVec2) -> f32 {
    grid[(tile.y * GRID.width + tile.x) as usize]
}

fn band(size: u32) -> StandingBand {
    StandingBand { tile: CAMP, size }
}

fn standing(size: u32) -> PeopleStanding {
    PeopleStanding {
        bands: vec![band(size)],
        ..Default::default()
    }
}

fn assert_close(actual: f32, expected: f32, what: &str) {
    assert!(
        (actual - expected).abs() <= TOLERANCE,
        "{what}: expected {expected}, got {actual}"
    );
}

/// The presence radius a band of `size` has under `config`, no Influence.
fn radius(config: &ControlConfig, size: u32) -> u32 {
    core_sim::control::presence_radius(config, size, 0.0).floor() as u32
}

#[test]
fn a_heartland_reads_strong_and_a_far_worked_patch_reads_weak() {
    let config = config();
    let reach = radius(&config, BIG_BAND);
    let far = BEYOND_PRESENCE + reach;
    let worked = UVec2::new(CAMP.x + far, CAMP.y);
    let unworked = UVec2::new(CAMP.x - far, CAMP.y);
    let mut people = standing(BIG_BAND);
    people.used.push(worked);
    let grid = control_grid(&config, GRID, &people);

    let heartland = at(&grid, CAMP);
    // The camp's own hex carries presence at its full value, and the camp is watched.
    assert!(heartland >= config.weights.presence);
    assert_close(
        heartland,
        config.weights.presence + config.weights.watch,
        "the heartland",
    );
    // Beyond the presence radius, only use reaches the worked patch.
    assert_close(at(&grid, worked), config.weights.use_, "the worked patch");
    assert!(at(&grid, worked) > 0.0);
    assert!(at(&grid, worked) < heartland);
    // The same distance the other way, nobody works it.
    assert_eq!(at(&grid, unworked), 0.0);
    // Nothing else on the map is held more firmly than the heartland.
    assert!(grid.iter().all(|&value| value <= heartland));
}

#[test]
fn presence_falls_off_with_distance_and_grows_with_the_band() {
    let config = config();
    let grid = control_grid(&config, GRID, &standing(BIG_BAND));
    let r = core_sim::control::presence_radius(&config, BIG_BAND, 0.0);
    let one_out = UVec2::new(CAMP.x + 2, CAMP.y);
    let expected = config.weights.presence * (1.0 - 2.0 / (r + 1.0));
    assert_close(at(&grid, one_out), expected, "presence two hexes out");
    let small = control_grid(&config, GRID, &standing(1));
    assert!(at(&small, one_out) <= at(&grid, one_out));
    let reach = radius(&config, BIG_BAND);
    assert_eq!(
        at(&grid, UVec2::new(CAMP.x + reach + 2, CAMP.y)),
        0.0,
        "past the radius and the watch, nothing"
    );
}

#[test]
fn influence_widens_presence_and_the_radius_is_capped() {
    let config = config();
    let plain = core_sim::control::presence_radius(&config, 0, 0.0);
    let influential = core_sim::control::presence_radius(&config, 0, FULL_SCORE);
    assert_close(
        influential - plain,
        config.influence.radius_bonus,
        "a full-score Influence",
    );
    let huge = core_sim::control::presence_radius(&config, u32::MAX / 2, FULL_SCORE);
    assert_eq!(huge, config.presence.max_radius);
}

#[test]
fn heritage_strengthens_presence_near_home() {
    let config = config();
    let one_out = UVec2::new(CAMP.x + 2, CAMP.y);
    let plain = control_grid(&config, GRID, &standing(BIG_BAND));
    let mut rooted = standing(BIG_BAND);
    rooted.heritage = FULL_SCORE;
    let rooted = control_grid(&config, GRID, &rooted);
    assert!(at(&rooted, one_out) > at(&plain, one_out));
    let gain = 1.0 + config.heritage.near_home_gain;
    let presence = (at(&plain, one_out) - 0.0) / config.weights.presence;
    assert_close(
        at(&rooted, one_out),
        config.weights.presence * (presence * gain).min(1.0),
        "heritage at full score",
    );
}

#[test]
fn a_stationed_unit_raises_its_camp_and_its_neighbours() {
    let config = config();
    let without = control_grid(&config, GRID, &standing(BIG_BAND));
    let mut with = standing(BIG_BAND);
    with.stationed.push(CAMP);
    let with = control_grid(&config, GRID, &with);

    assert_close(
        at(&with, CAMP) - at(&without, CAMP),
        config.weights.force,
        "the camp's own hex",
    );
    let neighbour = UVec2::new(CAMP.x + 1, CAMP.y);
    assert_close(
        at(&with, neighbour) - at(&without, neighbour),
        config.weights.force * config.force.neighbor_share,
        "a neighbouring hex",
    );
    let two_out = UVec2::new(CAMP.x + 2, CAMP.y);
    assert_eq!(at(&with, two_out), at(&without, two_out));
}

#[test]
fn two_units_at_one_camp_do_not_add() {
    let config = config();
    let mut once = standing(BIG_BAND);
    once.stationed.push(CAMP);
    let mut twice = once.clone();
    twice.stationed.push(CAMP);
    assert_eq!(
        control_grid(&config, GRID, &once),
        control_grid(&config, GRID, &twice)
    );
}

#[test]
fn reach_and_work_parties_and_watch_each_have_their_term() {
    let config = config();
    let far = UVec2::new(2, 2);
    let mut people = PeopleStanding::default();
    people.reach.push(far);
    let grid = control_grid(&config, GRID, &people);
    assert_close(at(&grid, far), config.weights.reach, "an ancestors' hex");

    let mut people = PeopleStanding::default();
    people.work_parties.push(far);
    let grid = control_grid(&config, GRID, &people);
    // A party's hex is used and watched, and its neighbours are watched.
    assert_close(
        at(&grid, far),
        config.weights.use_ + config.weights.watch,
        "a work party's hex",
    );
    assert_close(
        at(&grid, UVec2::new(far.x + 1, far.y)),
        config.weights.watch,
        "beside a work party",
    );
}

#[test]
fn a_term_is_the_max_over_its_sources_never_their_sum() {
    let config = config();
    let spot = UVec2::new(3, 3);
    let mut once = PeopleStanding::default();
    once.used.push(spot);
    let mut thrice = once.clone();
    thrice.used.extend([spot, spot]);
    thrice.work_parties.push(spot);
    let grid_once = control_grid(&config, GRID, &once);
    let grid_thrice = control_grid(&config, GRID, &thrice);
    assert_close(at(&grid_once, spot), config.weights.use_, "used once");
    // The party adds its own watch term, but the use term itself stays at one.
    assert_close(
        at(&grid_thrice, spot),
        config.weights.use_ + config.weights.watch,
        "used three ways",
    );
}

#[test]
fn a_lever_at_zero_removes_its_term() {
    let config = config_with("/weights/use", 0.0);
    let far = radius(&config, BIG_BAND) + BEYOND_PRESENCE;
    let worked = UVec2::new(CAMP.x + far, CAMP.y);
    let mut people = standing(BIG_BAND);
    people.used.push(worked);
    let grid = control_grid(&config, GRID, &people);
    assert_eq!(at(&grid, worked), 0.0);

    let config = config_with("/weights/force", 0.0);
    let mut people = standing(BIG_BAND);
    people.stationed.push(CAMP);
    let with = control_grid(&config, GRID, &people);
    let without = control_grid(&config, GRID, &standing(BIG_BAND));
    assert_eq!(with, without);

    let config = config_with("/force/neighbor_share", 0.0);
    let mut people = standing(BIG_BAND);
    people.stationed.push(CAMP);
    let with = control_grid(&config, GRID, &people);
    let without = control_grid(&config, GRID, &standing(BIG_BAND));
    let neighbour = UVec2::new(CAMP.x + 1, CAMP.y);
    assert_eq!(at(&with, neighbour), at(&without, neighbour));
}

#[test]
fn control_never_exceeds_one() {
    let mut config = config();
    config.weights.presence = HUGE_WEIGHT;
    config.weights.reach = HUGE_WEIGHT;
    config.weights.use_ = HUGE_WEIGHT;
    config.weights.force = HUGE_WEIGHT;
    config.weights.watch = HUGE_WEIGHT;
    let mut people = standing(BIG_BAND);
    people.heritage = FULL_SCORE;
    people.influence = FULL_SCORE;
    people.reach.push(CAMP);
    people.used.push(CAMP);
    people.stationed.push(CAMP);
    let grid = control_grid(&config, GRID, &people);
    assert_eq!(at(&grid, CAMP), 1.0);
    assert!(grid.iter().all(|&value| (0.0..=1.0).contains(&value)));
}

#[test]
fn a_people_with_no_band_holds_nothing() {
    let grid = control_grid(&config(), GRID, &PeopleStanding::default());
    assert!(grid.iter().all(|&value| value == 0.0));
}

#[test]
fn a_wrapped_map_radiates_across_the_seam() {
    let config = config();
    let wrapped = ControlGrid {
        wrap_horizontal: true,
        ..GRID
    };
    let people = PeopleStanding {
        bands: vec![StandingBand {
            tile: UVec2::new(0, 15),
            size: BIG_BAND,
        }],
        ..Default::default()
    };
    let across = UVec2::new(GRID.width - 1, 15);
    let flat = control_grid(&config, GRID, &people);
    let wrap = control_grid(&config, wrapped, &people);
    assert_eq!(at(&flat, across), 0.0);
    assert!(at(&wrap, across) > 0.0);
}

#[test]
fn the_shipped_json_is_the_default_and_a_bad_lever_is_refused() {
    let shipped = std::fs::read_to_string(
        Path::new(env!("CARGO_MANIFEST_DIR")).join("src/data/control_config.json"),
    )
    .unwrap();
    assert_eq!(
        ControlConfig::from_json_str(&shipped).expect("the shipped file parses"),
        ControlConfig::default()
    );
    assert_eq!(shipped, core_sim::control_config_builtin_json());

    for (pointer, value) in [
        ("/weights/presence", -0.1),
        ("/weights/use", f32::NAN),
        ("/presence/base_radius", -1.0),
        ("/presence/max_radius", 1.0),
        ("/heritage/near_home_gain", -0.5),
        ("/influence/radius_bonus", -3.0),
        ("/force/neighbor_share", 1.5),
        ("/force/neighbor_share", -0.1),
    ] {
        let mut json: serde_json::Value = serde_json::from_str(&shipped).unwrap();
        *json.pointer_mut(pointer).unwrap() = serde_json::json!(value);
        // A NaN cannot be written as JSON, so it arrives as null and is refused as a parse error.
        assert!(
            ControlConfig::from_json_str(&json.to_string()).is_err(),
            "{pointer} = {value} must be refused"
        );
    }
    assert!(ControlConfig::from_json_str(r#"{"surprise": 1}"#).is_err());
}

// ---- built worlds ----

fn standing_tile(app: &App, entity: Entity) -> UVec2 {
    let cohort = app.world.get::<PopulationCohort>(entity).unwrap();
    app.world.get::<Tile>(cohort.current_tile).unwrap().position
}

fn bands_of(app: &mut App, faction: FactionId) -> Vec<(Entity, BandId)> {
    let mut found: Vec<(Entity, BandId)> = app
        .world
        .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>()
        .iter(&app.world)
        .filter(|(_, _, cohort)| cohort.faction == faction)
        .map(|(entity, id, _)| (entity, *id))
        .collect();
    found.sort_by_key(|(_, id)| *id);
    found
}

/// Every band's anchor cleared, so the reach term is silent and a test reads one term at a time.
fn clear_anchors(app: &mut App) {
    let mut cohorts = app.world.query::<&mut PopulationCohort>();
    for mut cohort in cohorts.iter_mut(&mut app.world) {
        cohort.belief_anchor = None;
    }
}

fn control(app: &mut App) -> ControlMap {
    app.world.run_system_once(advance_control);
    app.world.resource::<ControlMap>().clone()
}

/// A hex no band's presence or watch can reach, so only a deliberate source reads there.
fn quiet_hex(app: &mut App) -> UVec2 {
    let config = ControlConfig::default();
    let (width, height) = {
        let tiles = app.world.resource::<TileRegistry>();
        (tiles.width, tiles.height)
    };
    let wrap = app
        .world
        .resource::<core_sim::SimulationConfig>()
        .map_topology
        .wrap_horizontal;
    let standing: Vec<UVec2> = {
        let mut positions = Vec::new();
        let entities: Vec<Entity> = app
            .world
            .query_filtered::<Entity, With<ResidentBand>>()
            .iter(&app.world)
            .collect();
        for entity in entities {
            positions.push(standing_tile(app, entity));
        }
        positions
    };
    let clear = config.presence.max_radius as u32 + 2;
    for y in 0..height {
        for x in 0..width {
            let hex = UVec2::new(x, y);
            if standing
                .iter()
                .all(|&band| hex_distance_wrapped(band, hex, width, wrap) > clear)
            {
                return hex;
            }
        }
    }
    panic!("the world has no hex clear of every band");
}

#[test]
fn a_kept_road_counts_and_a_keeperless_trail_does_not() {
    let mut app = one_faction_world();
    clear_anchors(&mut app);
    let hex = quiet_hex(&mut app);
    let keeper = bands_of(&mut app, HOME)[0].1;
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let weights = ControlConfig::default().weights;

    app.world
        .resource_mut::<RoadRegistry>()
        .road_or_trail(hex, &ladder);
    let trail = control(&mut app);
    assert_eq!(
        trail.get(HOME, hex.x, hex.y),
        0.0,
        "a trail nobody keeps is transit, not holding"
    );

    app.world
        .resource_mut::<RoadRegistry>()
        .road_or_trail(hex, &ladder)
        .keeper = Some(RoadKeeper {
        faction: HOME,
        band: keeper,
    });
    let kept = control(&mut app);
    assert_close(
        kept.get(HOME, hex.x, hex.y),
        weights.use_,
        "a road its people keep",
    );
}

#[test]
fn a_worked_forage_tile_reads_as_use() {
    let mut app = one_faction_world();
    clear_anchors(&mut app);
    let hex = quiet_hex(&mut app);
    let (band, _) = bands_of(&mut app, HOME)[0];
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .set_assignment(
            LaborTarget::Forage {
                tile: hex,
                floor: 0.5,
                species: None,
                take_species: Default::default(),
            },
            1,
            1,
            None,
        );
    let weights = ControlConfig::default().weights;
    let map = control(&mut app);
    assert_close(map.get(HOME, hex.x, hex.y), weights.use_, "a worked patch");
}

/// A herd at `tile`, wild until a test gives it an owner.
fn herd_at(id: &str, tile: UVec2) -> Herd {
    Herd::new(
        id.to_string(),
        "test".to_string(),
        SizeClass::Small,
        vec![tile],
        HERD_BIOMASS,
        HERD_BIOMASS,
        0.0,
        HERD_REGROWTH,
        HERD_BODY_MASS,
        core_sim::shipped::root_standing(core_sim::shipped::animal()),
    )
}

#[test]
fn a_row_cut_to_zero_workers_is_not_use() {
    let mut app = one_faction_world();
    clear_anchors(&mut app);
    let hex = quiet_hex(&mut app);
    let (band, _) = bands_of(&mut app, HOME)[0];
    let target = LaborTarget::Forage {
        tile: hex,
        floor: 0.5,
        species: None,
        take_species: Default::default(),
    };
    let mut labor = app.world.get_mut::<LaborAllocation>(band).unwrap();
    labor.set_assignment(target.clone(), 1, 1, None);
    labor.set_assignment(target, 0, 1, None);
    assert!(
        labor.assignments.iter().any(|row| row.workers == 0),
        "the cut row is kept at zero hands"
    );
    let map = control(&mut app);
    assert_eq!(map.get(HOME, hex.x, hex.y), 0.0, "a held row is not work");
}

#[test]
fn an_owned_patch_is_use_and_a_wild_one_is_not() {
    let mut app = one_faction_world();
    clear_anchors(&mut app);
    let hex = quiet_hex(&mut app);
    let wild_hex = UVec2::new(
        hex.x,
        (hex.y + 1) % app.world.resource::<TileRegistry>().height,
    );
    let weights = ControlConfig::default().weights;
    {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let mut tended = ForagePatch::new(
            hex,
            PATCH_CAPACITY,
            core_sim::shipped::root_standing(core_sim::shipped::plant()),
        );
        tended.complete_cultivation(HOME, &core_sim::LadderConfig::builtin());
        registry.patches.insert(hex, tended);
        let wild = ForagePatch::new(
            wild_hex,
            PATCH_CAPACITY,
            core_sim::shipped::root_standing(core_sim::shipped::plant()),
        );
        registry.patches.insert(wild_hex, wild);
    }
    let map = control(&mut app);
    assert_close(map.get(HOME, hex.x, hex.y), weights.use_, "a tended patch");
    assert_eq!(map.get(HOME, wild_hex.x, wild_hex.y), 0.0, "a wild patch");
}

#[test]
fn an_owned_herd_is_use_and_a_wild_one_is_not() {
    let mut app = one_faction_world();
    clear_anchors(&mut app);
    let hex = quiet_hex(&mut app);
    let wild_hex = UVec2::new(
        hex.x,
        (hex.y + 1) % app.world.resource::<TileRegistry>().height,
    );
    let weights = ControlConfig::default().weights;
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let mut tamed = herd_at("tamed", hex);
        tamed.owner = Some(HOME);
        registry.herds.push(tamed);
        registry.herds.push(herd_at("wild", wild_hex));
    }
    let map = control(&mut app);
    assert_close(map.get(HOME, hex.x, hex.y), weights.use_, "a tamed herd");
    assert_eq!(map.get(HOME, wild_hex.x, wild_hex.y), 0.0, "a wild herd");
}

#[test]
fn a_stationed_unit_raises_its_bands_camp_in_the_world() {
    let mut app = one_faction_world();
    clear_anchors(&mut app);
    let (band, id) = bands_of(&mut app, HOME)[0];
    let camp = standing_tile(&app, band);
    let weights = ControlConfig::default().weights;
    let before = control(&mut app);

    {
        let mut oob = app.world.resource_mut::<OrderOfBattle>();
        let unit = UnitId(oob.mint().0);
        oob.units.insert(
            unit,
            Unit {
                id: unit,
                faction: HOME,
                parent: None,
                kind: UnitKind::Squad,
                level: 0,
                band: Some(id),
                tribe: None,
                title: String::new(),
                city: false,
                name: None,
                warriors: 1,
                sent: 0,
                orders: None,
                requested: Default::default(),
                march: None,
                last_battle: None,
                left_home_turn: 0,
                station: None,
                station_walk: None,
                headquarters: None,
                military_points: 0.0,
                deeds: Default::default(),
                military_leaders: 0,
                left_behind: 0,
                lost_leader: false,
            },
        );
    }
    let after = control(&mut app);
    let raised = after.get(HOME, camp.x, camp.y) - before.get(HOME, camp.x, camp.y);
    let room = 1.0 - before.get(HOME, camp.x, camp.y);
    assert_close(
        raised,
        weights.force.min(room),
        "the camp with a unit stationed",
    );
}

#[test]
fn two_peoples_hold_independently() {
    let mut app = two_faction_world();
    clear_anchors(&mut app);
    let with_rival = control(&mut app);
    assert!(with_rival.by_faction.contains_key(&HOME));
    assert!(with_rival.by_faction.contains_key(&RIVAL));

    let rival_bands: Vec<Entity> = bands_of(&mut app, RIVAL)
        .into_iter()
        .map(|(e, _)| e)
        .collect();
    assert!(!rival_bands.is_empty());
    for entity in rival_bands {
        app.world.despawn(entity);
    }
    let without_rival = control(&mut app);
    assert_eq!(
        with_rival.by_faction[&HOME], without_rival.by_faction[&HOME],
        "a rival's band moves none of the home people's control"
    );
    assert!(with_rival.by_faction[&RIVAL].iter().any(|&v| v > 0.0));
    assert!(
        without_rival.by_faction[&RIVAL].iter().all(|&v| v == 0.0),
        "a people with no band holds nothing"
    );
}

#[test]
fn the_map_answers_zero_for_an_absent_faction_and_an_off_map_hex() {
    let map = ControlMap {
        width: 2,
        height: 2,
        by_faction: [(HOME, vec![0.5; 4])].into_iter().collect(),
    };
    assert_eq!(map.get(HOME, 1, 1), 0.5);
    assert_eq!(map.get(RIVAL, 1, 1), 0.0);
    assert_eq!(map.get(HOME, 2, 0), 0.0);
    assert_eq!(map.get(HOME, 0, 2), 0.0);
}

#[test]
fn control_is_populated_by_a_turn_of_the_built_app() {
    let mut app = one_faction_world();
    app.world.insert_resource(ControlMap::default());
    run_turn(&mut app);
    let map = app.world.resource::<ControlMap>();
    let grid = map
        .by_faction
        .get(&HOME)
        .expect("the home people has a grid");
    assert_eq!(grid.len(), (map.width * map.height) as usize);
    assert!(grid.iter().any(|&value| value > 0.0));
    assert!(grid.iter().all(|&value| (0.0..=1.0).contains(&value)));
}
