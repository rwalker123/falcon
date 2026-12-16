//! Predators Phase 4 - emergent raids (`docs/plan_predators.md`, `.claude/rules/core_sim/fauna.md`).
//!
//! Hunger is what `advance_predation` leaves on a carnivore; the roll sends a pack at a camp; a set-off
//! pack walks in; the people sees it (`SightedPacks`) and is told on each edge. These tests drive the
//! real systems over a real one-faction world.

mod faction_support;

use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::{App, Entity, With};
use core_sim::army::pack_sighting::SightedPacks;
use core_sim::grid_utils::hex_distance_wrapped;
use core_sim::{
    advance_herds, advance_predation, publish_baseline_snapshot, raid_probability, raid_proximity,
    roll_predator_raids, BandId, CommandEventLog, FaunaConfigHandle, Herd, HerdRegistry,
    PopulationCohort, ResidentBand, SimulationConfig, SimulationTick, SizeClass, SnapshotHistory,
    Tile, TileRegistry,
};
use faction_support::{one_faction_world, HOME};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;
use sim_runtime::TerrainTags;

const WOLF: &str = "Grey Wolf Pack";
const DEER: &str = "Red Deer";

fn seat(app: &mut App, id: &str, species: &str, at: UVec2, biomass: f32) {
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .push(Herd::new(
            id.to_string(),
            species.to_string(),
            SizeClass::Small,
            vec![at],
            biomass,
            biomass,
            0.0,
            0.15,
            30.0,
            core_sim::shipped::root_standing(core_sim::shipped::animal()),
        ));
}

/// The home world with its worldgen herds cleared; returns the app, the home band and its camp.
fn arena() -> (App, Entity, BandId, UVec2) {
    let mut app = one_faction_world();
    let (entity, id, tile) = app
        .world
        .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>()
        .iter(&app.world)
        .filter(|(_, _, cohort)| cohort.faction == HOME)
        .map(|(entity, id, cohort)| (entity, *id, cohort.current_tile))
        .next()
        .expect("the home faction has a band");
    let camp = app.world.get::<Tile>(tile).unwrap().position;
    app.world.resource_mut::<HerdRegistry>().herds.clear();
    // Only the home band: a second camp would change which one is nearest.
    (app, entity, id, camp)
}

fn grid(app: &App) -> (u32, u32, bool) {
    let config = app.world.resource::<SimulationConfig>();
    (
        config.grid_size.x,
        config.grid_size.y,
        config.map_topology.wrap_horizontal,
    )
}

fn distance(app: &App, a: UVec2, b: UVec2) -> u32 {
    let (width, _, wrap) = grid(app);
    hex_distance_wrapped(a, b, width, wrap)
}

/// Land tiles exactly `radius` hexes from `from`.
fn land_at(app: &mut App, from: UVec2, radius: u32) -> Vec<UVec2> {
    let (width, height, _) = grid(app);
    let mut found = Vec::new();
    for y in 0..height {
        for x in 0..width {
            let pos = UVec2::new(x, y);
            if distance(app, from, pos) != radius {
                continue;
            }
            let entity = app.world.resource::<TileRegistry>().index(x, y).unwrap();
            let water = app
                .world
                .get::<Tile>(entity)
                .unwrap()
                .terrain_tags
                .contains(TerrainTags::WATER);
            if !water {
                found.push(pos);
            }
        }
    }
    found
}

fn herd<'a>(app: &'a App, id: &str) -> &'a Herd {
    app.world
        .resource::<HerdRegistry>()
        .herds
        .iter()
        .find(|herd| herd.id == id)
        .expect("the herd is on the map")
}

fn set_hunger(app: &mut App, id: &str, hunger: f32) {
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .find(|herd| herd.id == id)
        .unwrap()
        .hunger = hunger;
}

fn pursuit_radius() -> u32 {
    FaunaConfigHandle::default().get().predators.pursuit_radius
}

// --- hunger --------------------------------------------------------------------------------------

/// **Hunger is the share of a pack's demand its reachable prey cannot meet**: `0` with ample prey,
/// `1` with none in reach, and always `0` for a herbivore.
#[test]
fn hunger_is_zero_with_ample_prey_and_one_with_none() {
    let (mut app, _, _, camp) = arena();
    let spots = land_at(&mut app, camp, 3);
    let wolf = spots[0];
    seat(&mut app, "wolf", WOLF, wolf, 120.0);
    seat(&mut app, "deer", DEER, wolf, 100_000.0);
    seat(&mut app, "deer_far", DEER, wolf, 100_000.0);
    app.world.run_system_once(advance_predation);
    assert_eq!(
        herd(&app, "wolf").hunger,
        0.0,
        "ample prey meets the demand"
    );
    assert_eq!(
        herd(&app, "deer").hunger,
        0.0,
        "a herbivore is never hungry"
    );

    app.world.resource_mut::<HerdRegistry>().herds.clear();
    seat(&mut app, "wolf", WOLF, wolf, 120.0);
    set_hunger(&mut app, "wolf", 0.5);
    app.world.run_system_once(advance_predation);
    assert_eq!(
        herd(&app, "wolf").hunger,
        1.0,
        "no prey in reach is starving"
    );
}

// --- the roll ------------------------------------------------------------------------------------

/// How often the real roll sets a pack at `distance` from the camp off, over `seeds` map seeds.
fn fire_rate(distance: u32, hunger: f32, seeds: u64) -> f64 {
    let (mut app, _, _, camp) = arena();
    let spot = land_at(&mut app, camp, distance)[0];
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    set_hunger(&mut app, "wolf", hunger);
    let mut fired = 0u64;
    for seed in 0..seeds {
        app.world.resource_mut::<SimulationConfig>().map_seed = seed;
        app.world
            .resource_mut::<HerdRegistry>()
            .herds
            .iter_mut()
            .for_each(|herd| herd.raid_target = None);
        app.world.run_system_once(roll_predator_raids);
        if herd(&app, "wolf").raid_target.is_some() {
            fired += 1;
        }
    }
    fired as f64 / seeds as f64
}

/// **The roll fires at `P`** at a fixed proximity and hunger, over many seeds.
#[test]
fn the_rolls_fire_rate_matches_its_probability() {
    const SEEDS: u64 = 3000;
    const TOLERANCE: f64 = 0.04;
    let predators = FaunaConfigHandle::default().get().predators.clone();
    for (distance, hunger) in [(2u32, 0.0f32), (4, 0.5), (2, 1.0), (6, 1.0)] {
        let expected = f64::from(raid_probability(
            &predators,
            raid_proximity(distance, predators.pursuit_radius),
            hunger,
        ));
        let rate = fire_rate(distance, hunger, SEEDS);
        assert!(
            (rate - expected).abs() < TOLERANCE,
            "distance {distance} hunger {hunger}: fired {rate:.3}, expected {expected:.3}"
        );
    }
}

/// **A fed pack outside `pursuit_radius` never sets off**, and a starving one there neither (no
/// band is in its reach to roll for).
#[test]
fn a_pack_outside_pursuit_radius_never_sets_off() {
    let (mut app, _, _, camp) = arena();
    let spot = land_at(&mut app, camp, pursuit_radius() + 1)[0];
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    for hunger in [0.0, 1.0] {
        set_hunger(&mut app, "wolf", hunger);
        for seed in 0..200 {
            app.world.resource_mut::<SimulationConfig>().map_seed = seed;
            app.world.run_system_once(roll_predator_raids);
            assert_eq!(herd(&app, "wolf").raid_target, None);
        }
    }
}

/// **A target whose band is gone is cleared, and a herbivore never rolls.**
#[test]
fn a_dead_targets_pack_is_cleared_and_a_herbivore_never_rolls() {
    let (mut app, _, _, camp) = arena();
    let spot = land_at(&mut app, camp, 1)[0];
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    seat(&mut app, "deer", DEER, spot, 120.0);
    set_hunger(&mut app, "deer", 1.0);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .find(|herd| herd.id == "wolf")
        .unwrap()
        .raid_target = Some(BandId(9_999));
    app.world.run_system_once(roll_predator_raids);
    assert_ne!(
        herd(&app, "wolf").raid_target,
        Some(BandId(9_999)),
        "a vanished band is no target"
    );
    assert_eq!(herd(&app, "deer").raid_target, None);
}

// --- walking in ----------------------------------------------------------------------------------

/// **A pack set off for the camp walks to it.**
#[test]
fn a_set_off_pack_walks_to_its_camp() {
    let (mut app, _, band, camp) = arena();
    let spot = land_at(&mut app, camp, 6)[0];
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    // Prey beside it keeps the pack alive (a pack with no prey in its disk has no capacity and
    // disperses); a set-off pack ignores the deer and walks for the camp.
    seat(&mut app, "deer", DEER, spot, 1200.0);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .for_each(|herd| herd.raid_target = Some(band));
    let mut best = 6;
    for _ in 0..8 {
        app.world.run_system_once(advance_herds);
        best = best.min(distance(&app, herd(&app, "wolf").current_pos, camp));
    }
    assert!(best < 6, "it closed on the camp: {best}");
}

/// A set-off wolf (with a deer beside it so it is not dispersed) `hops` hexes from the camp.
fn set_off_wolf(hops: u32, set_off: bool) -> (App, BandId, UVec2) {
    let (mut app, _, band, camp) = arena();
    let spot = if hops == 0 {
        camp
    } else {
        land_at(&mut app, camp, hops)[0]
    };
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    seat(&mut app, "deer", DEER, spot, 1200.0);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .filter(|herd| herd.id == "wolf")
        .for_each(|herd| herd.raid_target = set_off.then_some(band));
    (app, band, camp)
}

/// One turn's worth of the two systems that decide a raid: the herds move, then the battles open.
fn raid_turn(app: &mut App) {
    app.world.run_system_once(advance_herds);
    app.world.run_system_once(core_sim::battle::resolve_battles);
}

fn battles(app: &App) -> usize {
    app.world
        .resource::<core_sim::battle::Battles>()
        .by_id
        .len()
}

/// **A set-off pack 2 hexes out is adjacent after one turn and fights on the next, not before**: its
/// reach is its movement, one hex a turn.
#[test]
fn a_set_off_pack_two_hexes_out_is_beside_the_camp_then_fights_next_turn() {
    let (mut app, _, camp) = set_off_wolf(2, true);
    raid_turn(&mut app);
    assert_eq!(distance(&app, herd(&app, "wolf").current_pos, camp), 1);
    assert_eq!(battles(&app), 0, "beside the camp is not at the camp");
    raid_turn(&mut app);
    assert_eq!(
        battles(&app),
        1,
        "it moved onto the camp and fought the turn it arrived"
    );
}

/// **A pack that has not set off opens no battle even standing on the camp.**
#[test]
fn a_pack_that_has_not_set_off_opens_no_battle_standing_on_the_camp() {
    let (mut app, _, _) = set_off_wolf(0, false);
    raid_turn(&mut app);
    assert_eq!(battles(&app), 0);
}

/// **After a battle the pack stands one move from the camp with no target.**
#[test]
fn after_a_battle_the_pack_stands_one_move_away_with_no_target() {
    let (mut app, _, camp) = set_off_wolf(0, true);
    raid_turn(&mut app);
    let wolf = herd(&app, "wolf");
    assert_eq!(wolf.raid_target, None);
    assert_eq!(distance(&app, wolf.current_pos, camp), 1);
}

// --- awareness -----------------------------------------------------------------------------------

fn kinds(app: &App, kind: &str) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind.as_str() == kind && e.faction == HOME)
        .count()
}

fn sight(app: &mut App) {
    app.world
        .run_system_once(core_sim::army::pack_sighting::advance_pack_sightings);
}

/// **`predator_sighted` fires once on entry and `predator_closing` once when the pack sets off.**
#[test]
fn sightings_tell_once_on_each_edge() {
    let (mut app, _, band, camp) = arena();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let spot = land_at(&mut app, camp, 4)[0];
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    sight(&mut app);
    sight(&mut app);
    assert_eq!(kinds(&app, "predator_sighted"), 1, "once, not every turn");
    assert_eq!(kinds(&app, "predator_closing"), 0);
    let entry = app.world.resource::<SightedPacks>().by_people[&HOME]["wolf"].clone();
    assert_eq!(entry.closing_band, None);
    assert_eq!(entry.tile, spot);

    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .for_each(|herd| herd.raid_target = Some(band));
    app.world.resource_mut::<SimulationTick>().0 += 1;
    sight(&mut app);
    sight(&mut app);
    assert_eq!(kinds(&app, "predator_closing"), 1, "once when it sets off");
    assert_eq!(kinds(&app, "predator_sighted"), 1);
    let entry = app.world.resource::<SightedPacks>().by_people[&HOME]["wolf"].clone();
    assert_eq!(entry.closing_band, Some(band));
    let line = app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .find(|e| e.kind.as_str() == "predator_closing")
        .unwrap()
        .clone();
    assert!(line.label.contains("Grey Wolf Pack"), "{}", line.label);
    let detail = line.detail.unwrap();
    for token in [
        "herd=wolf",
        "species=",
        "x=",
        "y=",
        "band=",
        "band_name=",
        "distance=",
    ] {
        assert!(detail.contains(token), "{token} in {detail}");
    }
    assert_eq!(line.band, band.0);
}

/// **With fog on, a pack on dark ground is not sighted.**
#[test]
fn a_pack_on_dark_ground_is_not_sighted() {
    let (mut app, _, _, camp) = arena();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = true;
    let spot = land_at(&mut app, camp, 12)[0];
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    sight(&mut app);
    assert_eq!(kinds(&app, "predator_sighted"), 0);
    assert!(app.world.resource::<SightedPacks>().by_people.is_empty());
}

// --- the wire ------------------------------------------------------------------------------------

/// **The cohort carries `packsInSight` and `packClosing` on the encoded frame.**
#[test]
fn the_cohort_row_publishes_the_pack_watch_pair() {
    let (mut app, band_entity, band, camp) = arena();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let near = land_at(&mut app, camp, 3)[0];
    seat(&mut app, "wolf", WOLF, near, 120.0);
    let far = land_at(&mut app, camp, pursuit_radius() + 4);
    if let Some(far) = far.first() {
        seat(&mut app, "wolf_far", WOLF, *far, 120.0);
    }
    sight(&mut app);

    let read = |app: &mut App| {
        publish_baseline_snapshot(&mut app.world);
        let snapshot = app
            .world
            .resource::<SnapshotHistory>()
            .latest_entry()
            .expect("a snapshot was captured")
            .snapshot;
        let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
        let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
        let row = envelope
            .payload_as_snapshot()
            .expect("a snapshot payload")
            .population()
            .and_then(|section| section.populations())
            .expect("the cohort list is published")
            .iter()
            .find(|row| row.entity() == band_entity.to_bits())
            .expect("the band is on the wire");
        (row.packsInSight(), row.packClosing())
    };
    assert_eq!(
        read(&mut app),
        (1, false),
        "the near pack counts, the far one does not"
    );

    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .filter(|herd| herd.id == "wolf")
        .for_each(|herd| herd.raid_target = Some(band));
    sight(&mut app);
    assert_eq!(read(&mut app), (1, true));
}

// --- determinism, checkpoint, save ---------------------------------------------------------------

/// **Hunger, the target and the sighted set ride the checkpoint and the save.**
#[test]
fn the_new_state_round_trips_the_checkpoint_and_the_save() {
    use core_sim::save::{decode_save, encode_save};
    use core_sim::sim_state::{capture_sim_state, restore_sim_state};

    let (mut app, _, band, camp) = arena();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let spot = land_at(&mut app, camp, 3)[0];
    seat(&mut app, "wolf", WOLF, spot, 120.0);
    set_hunger(&mut app, "wolf", 0.75);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .for_each(|herd| herd.raid_target = Some(band));
    sight(&mut app);
    let sighted = app.world.resource::<SightedPacks>().clone();
    assert!(!sighted.by_people.is_empty());

    let checkpoint = capture_sim_state(&app.world);
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        registry.herds[0].hunger = 0.0;
        registry.herds[0].raid_target = None;
    }
    *app.world.resource_mut::<SightedPacks>() = SightedPacks::default();
    restore_sim_state(&mut app.world, &checkpoint);
    assert_eq!(herd(&app, "wolf").hunger, 0.75);
    assert_eq!(herd(&app, "wolf").raid_target, Some(band));
    assert_eq!(*app.world.resource::<SightedPacks>(), sighted);

    let blob = encode_save(&app.world).expect("the world encodes");
    let (_, payload) = decode_save(&blob).expect("the save decodes");
    let saved = payload
        .sim
        .herds
        .herds
        .iter()
        .find(|h| h.id == "wolf")
        .expect("the herd is saved");
    assert_eq!(saved.hunger, 0.75);
    assert_eq!(saved.raid_target, Some(band));
    assert_eq!(payload.sim.sighted_packs, sighted);
}

/// **The roll is rollback-stable**: the same world, tick and seed give the same targets.
#[test]
fn the_roll_is_deterministic() {
    let run = || {
        let (mut app, _, _, camp) = arena();
        let spot = land_at(&mut app, camp, 3)[0];
        seat(&mut app, "wolf", WOLF, spot, 120.0);
        set_hunger(&mut app, "wolf", 0.5);
        (0..40)
            .map(|tick| {
                app.world.resource_mut::<SimulationTick>().0 = tick;
                app.world
                    .resource_mut::<HerdRegistry>()
                    .herds
                    .iter_mut()
                    .for_each(|herd| herd.raid_target = None);
                app.world.run_system_once(roll_predator_raids);
                herd(&app, "wolf").raid_target
            })
            .collect::<Vec<_>>()
    };
    assert_eq!(run(), run());
}
