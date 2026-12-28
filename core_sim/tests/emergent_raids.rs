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
    roll_predator_raids, split_band_from_parent, BandId, CommandEventLog, FaunaConfigHandle, Herd,
    HerdRegistry, HerdTelemetry, LadderConfigHandle, PopulationCohort, ResidentBand, SettleConfig,
    SimulationConfig, SimulationTick, SizeClass, SnapshotHistory, Tile, TileRegistry,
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
    set_off_wolf_nth(hops, set_off, 0)
}

/// [`set_off_wolf`] on the `nth` land tile `hops` out.
fn set_off_wolf_nth(hops: u32, set_off: bool, nth: usize) -> (App, BandId, UVec2) {
    let (mut app, _, band, camp) = arena();
    let spot = if hops == 0 {
        camp
    } else {
        land_at(&mut app, camp, hops)[nth]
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

/// The first land tile `hops` out from which a set-off wolf with no dwell left takes a step: a pack on
/// ground with no way closer (barren all round) cannot walk, and these tests are about the pace.
fn walkable_nth(hops: u32) -> usize {
    let candidates = {
        let (mut app, _, _, camp) = arena();
        land_at(&mut app, camp, hops).len()
    };
    (0..candidates)
        .find(|&nth| {
            let (mut app, _, _) = set_off_wolf_nth(hops, true, nth);
            set_dwell(&mut app, "wolf", 0);
            let start = herd(&app, "wolf").current_pos;
            app.world.run_system_once(advance_herds);
            herd(&app, "wolf").current_pos != start
        })
        .expect("a walkable tile")
}

/// The wolf's own `dwell_turns` - the number of turns it stands between two steps.
fn wolf_dwell() -> u32 {
    FaunaConfigHandle::default()
        .get()
        .species_by_display(WOLF)
        .expect("the wolf is on the roster")
        .dwell_turns
}

fn set_dwell(app: &mut App, id: &str, dwell: u32) {
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .find(|herd| herd.id == id)
        .unwrap()
        .dwell_remaining = dwell;
}

/// **A set-off pack 2 hexes out is beside the camp after its first step, waits out its dwell, then
/// moves onto the camp and fights the turn it arrives**: its reach is its ordinary pace.
#[test]
fn a_set_off_pack_two_hexes_out_is_beside_the_camp_then_fights_when_it_next_moves() {
    let (mut app, _, camp) = set_off_wolf(2, true);
    set_dwell(&mut app, "wolf", 0);
    raid_turn(&mut app);
    assert_eq!(distance(&app, herd(&app, "wolf").current_pos, camp), 1);
    assert_eq!(battles(&app), 0, "beside the camp is not at the camp");
    for _ in 0..wolf_dwell() {
        raid_turn(&mut app);
        assert_eq!(
            distance(&app, herd(&app, "wolf").current_pos, camp),
            1,
            "it waits out its dwell"
        );
        assert_eq!(battles(&app), 0, "a pack that waits does not fight");
    }
    raid_turn(&mut app);
    assert_eq!(
        battles(&app),
        1,
        "it moved onto the camp and fought the turn it arrived"
    );
}

/// **A set-off pack walks at the species' own pace**: a pack with dwell left stands, and the move
/// restarts the dwell.
#[test]
fn a_set_off_pack_with_dwell_left_stands_and_a_move_restarts_it() {
    let (mut app, _, _) = set_off_wolf_nth(4, true, walkable_nth(4));
    set_dwell(&mut app, "wolf", 1);
    let start = herd(&app, "wolf").current_pos;
    app.world.run_system_once(advance_herds);
    assert_eq!(herd(&app, "wolf").current_pos, start, "it stood");
    assert_eq!(herd(&app, "wolf").dwell_remaining, 0);
    app.world.run_system_once(advance_herds);
    assert_ne!(herd(&app, "wolf").current_pos, start, "it stepped");
    assert_eq!(herd(&app, "wolf").dwell_remaining, wolf_dwell());
}

/// Steps a set-off wolf and a wolf pursuing prey, side by side from `start`, take over `turns` turns.
fn paced_steps(nth: usize, turns: u32) -> (u32, u32) {
    let (mut app, _, band, camp) = arena();
    let start = land_at(&mut app, camp, PACE_HOPS)[nth];
    // The pursuer's prey stands a few hexes off, a herd the roll never touches.
    let prey_spot = land_at(&mut app, start, PREY_HOPS)[0];
    seat(&mut app, "wolf_off", WOLF, start, 120.0);
    seat(&mut app, "wolf_hunt", WOLF, start, 120.0);
    seat(&mut app, "deer", DEER, prey_spot, 1200.0);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .filter(|herd| herd.id == "wolf_off")
        .for_each(|herd| herd.raid_target = Some(band));
    set_dwell(&mut app, "wolf_off", 0);
    set_dwell(&mut app, "wolf_hunt", 0);
    let (mut off_steps, mut hunt_steps) = (0, 0);
    let (mut off_at, mut hunt_at) = (start, start);
    for _ in 0..turns {
        app.world.run_system_once(advance_herds);
        // A pack dispersed for want of prey is no pacing fixture.
        let find = |id: &str| {
            app.world
                .resource::<HerdRegistry>()
                .herds
                .iter()
                .find(|herd| herd.id == id)
                .map(|herd| herd.current_pos)
        };
        let (Some(off), Some(hunt)) = (find("wolf_off"), find("wolf_hunt")) else {
            return (0, 0);
        };
        off_steps += u32::from(off != off_at);
        hunt_steps += u32::from(hunt != hunt_at);
        (off_at, hunt_at) = (off, hunt);
    }
    (off_steps, hunt_steps)
}

/// How far from the camp the pace fixtures start, and how far their prey stands from the start.
const PACE_HOPS: u32 = 6;
const PREY_HOPS: u32 = 3;

/// **One speed**: a set-off pack and a pack pursuing prey, of the same species, take the same number
/// of steps over the same turns (fixtures where neither is walled in by barren ground).
#[test]
fn a_set_off_pack_and_a_pursuing_pack_advance_at_the_same_cadence() {
    const TURNS: u32 = 8;
    // Fewer steps than this means the pack was boxed in by terrain, not paced.
    const WALKING: u32 = 2;
    let candidates = {
        let (mut app, _, _, camp) = arena();
        land_at(&mut app, camp, PACE_HOPS).len()
    };
    let mut compared = 0;
    for nth in 0..candidates {
        let (off, hunt) = paced_steps(nth, TURNS);
        if off <= WALKING || hunt <= WALKING {
            continue;
        }
        assert_eq!(off, hunt, "one speed for both (start {nth})");
        assert!(
            off <= TURNS.div_ceil(wolf_dwell() + 1),
            "both keep the dwell cadence (start {nth})"
        );
        compared += 1;
    }
    assert!(compared > 0, "fixture: some start lets both walk");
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
    assert!(line.label.contains("Grey wolves"), "{}", line.label);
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

/// The published `(packsInSight, packClosing)` of `band_entity`'s cohort row, read off the encoded frame.
fn published_watch(app: &mut App, band_entity: Entity) -> (u32, bool) {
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
}

/// Split a second camp of the same people off `band` and stand it on `at`.
fn second_camp(app: &mut App, band: Entity, at: UVec2) -> BandId {
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = split_band_from_parent(&mut app.world, band, 2, &settle).expect("the band splits");
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(at.x, at.y)
        .unwrap();
    app.world
        .query::<(&BandId, &mut PopulationCohort)>()
        .iter_mut(&mut app.world)
        .filter(|(id, _)| **id == split.band)
        .for_each(|(_, mut cohort)| cohort.current_tile = tile);
    split.band
}

/// **A pack in sight of one camp and set off for another names that other camp**, on the first camp's
/// row and on the pack's own; the camp it is after is warned instead, and a rival's camp is not named.
#[test]
fn a_pack_bound_for_another_of_our_camps_names_it() {
    let (mut app, band_entity, band, camp) = arena();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let near = land_at(&mut app, camp, 3)[0];
    let next_door = land_at(&mut app, camp, 5)[0];
    seat(&mut app, "wolf", WOLF, near, 120.0);
    let other = second_camp(&mut app, band_entity, next_door);
    let read = |app: &mut App| {
        sight(app);
        let ladder = app.world.resource::<LadderConfigHandle>().get();
        let entries = app
            .world
            .resource::<HerdRegistry>()
            .snapshot_entries(&ladder);
        app.world.resource_mut::<HerdTelemetry>().entries = entries;
        publish_baseline_snapshot(&mut app.world);
        let snapshot = app
            .world
            .resource::<SnapshotHistory>()
            .latest_entry()
            .expect("a snapshot was captured")
            .snapshot;
        let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
        let decoded = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("decodes");
        let camp_row = decoded
            .populations
            .iter()
            .find(|row| row.entity == band_entity.to_bits())
            .expect("the band is on the wire");
        let pack = decoded
            .herds
            .iter()
            .find(|herd| herd.id == "wolf")
            .expect("the pack is on the wire");
        (
            camp_row.pack_heading_for_band,
            camp_row.pack_closing,
            pack.heading_for_band,
        )
    };
    let aim = |app: &mut App, target: Option<BandId>| {
        app.world.resource_mut::<HerdRegistry>().herds[0].raid_target = target;
    };
    assert_eq!(read(&mut app), (0, false, 0), "a pack bound for nowhere");
    aim(&mut app, Some(other));
    assert_eq!(read(&mut app), (other.0, false, other.0));
    aim(&mut app, Some(band));
    assert_eq!(read(&mut app), (0, true, band.0));
    aim(&mut app, Some(BandId(9_999)));
    assert_eq!(read(&mut app), (0, false, 0), "a camp that is not ours");
}

/// **The heading-for-camp warning ends with the battle.** A pack set off for the camp is published
/// `packClosing` until the fight ends; the turn the battle resolves and clears its `raid_target`, the
/// published cohort row reads `false`, and it reads `true` again only when a new roll sets the pack off.
#[test]
fn the_closing_warning_ends_the_turn_the_battle_does() {
    let (mut app, band_entity, band, camp) = arena();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    seat(&mut app, "wolf", WOLF, camp, 120.0);
    seat(&mut app, "deer", DEER, camp, 1200.0);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .filter(|herd| herd.id == "wolf")
        .for_each(|herd| herd.raid_target = Some(band));
    sight(&mut app);
    assert!(
        published_watch(&mut app, band_entity).1,
        "the pack set off: the camp is warned"
    );

    // The turn's order: the herds move and roll (Logistics), the battle resolves (Population), the
    // sightings are rebuilt (Visibility).
    raid_turn(&mut app);
    assert_eq!(
        herd(&app, "wolf").raid_target,
        None,
        "the battle cleared the target"
    );
    sight(&mut app);
    assert!(
        !published_watch(&mut app, band_entity).1,
        "the warning ended with the battle"
    );

    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .filter(|herd| herd.id == "wolf")
        .for_each(|herd| herd.raid_target = Some(band));
    sight(&mut app);
    assert!(
        published_watch(&mut app, band_entity).1,
        "a new roll sets the pack off again"
    );
}

// --- a raid that cannot land is given up ---------------------------------------------------------

/// Turn every land tile exactly `radius` hexes from `camp` into open water.
fn flood_ring(app: &mut App, camp: UVec2, radius: u32) {
    let (width, height, _) = grid(app);
    for y in 0..height {
        for x in 0..width {
            if distance(app, camp, UVec2::new(x, y)) != radius {
                continue;
            }
            let entity = app.world.resource::<TileRegistry>().index(x, y).unwrap();
            app.world.get_mut::<Tile>(entity).unwrap().terrain_tags |= TerrainTags::WATER;
        }
    }
}

/// **A pack with no step toward its camp gives the raid up.** Water rings the camp, so a pack set off
/// from two hexes out has no closer step: on the turn it is due to move its target is cleared, the
/// camp's warning ends that frame, and the pack is not frozen - it moves by its ordinary roam.
#[test]
fn a_pack_with_no_way_to_its_camp_gives_the_raid_up_and_roams_again() {
    let candidates = {
        let (mut app, _, _, camp) = arena();
        land_at(&mut app, camp, 2).len()
    };
    let mut roamed = 0;
    for nth in 0..candidates {
        let (mut app, band_entity, band, camp) = arena();
        app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
        let spot = land_at(&mut app, camp, 2)[nth];
        flood_ring(&mut app, camp, 1);
        // Prey a couple of hexes off (outside the flooded ring) so the pack is not dispersed.
        let Some(prey) = land_at(&mut app, spot, 2)
            .into_iter()
            .find(|&pos| distance(&app, camp, pos) > 1)
        else {
            continue;
        };
        seat(&mut app, "wolf", WOLF, spot, 120.0);
        seat(&mut app, "deer", DEER, prey, 1200.0);
        app.world
            .resource_mut::<HerdRegistry>()
            .herds
            .iter_mut()
            .filter(|herd| herd.id == "wolf")
            .for_each(|herd| herd.raid_target = Some(band));
        set_dwell(&mut app, "wolf", 0);
        sight(&mut app);
        assert!(published_watch(&mut app, band_entity).1, "set off: warned");

        app.world.run_system_once(advance_herds);
        assert_eq!(herd(&app, "wolf").raid_target, None, "the raid is given up");
        sight(&mut app);
        assert!(
            !published_watch(&mut app, band_entity).1,
            "the warning ended the same frame"
        );

        let mut moved = false;
        for _ in 0..(wolf_dwell() * 4 + 8) {
            app.world.run_system_once(advance_herds);
            moved |= herd(&app, "wolf").current_pos != spot;
        }
        roamed += usize::from(moved);
    }
    assert!(roamed > 0, "a freed pack roams again");
}

/// A set-off pack standing on the camp with no battle opened gives the raid up that turn.
fn stands_on_camp_and_gives_up(biomass: f32, working: bool) {
    let (mut app, band_entity, band, camp) = arena();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    if !working {
        app.world
            .get_mut::<PopulationCohort>(band_entity)
            .unwrap()
            .working = Default::default();
    }
    seat(&mut app, "wolf", WOLF, camp, biomass);
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .iter_mut()
        .for_each(|herd| herd.raid_target = Some(band));
    sight(&mut app);
    assert!(published_watch(&mut app, band_entity).1, "set off: warned");

    app.world.run_system_once(core_sim::battle::resolve_battles);
    assert_eq!(battles(&app), 0, "no battle opened");
    assert_eq!(herd(&app, "wolf").raid_target, None, "the raid is given up");
    sight(&mut app);
    assert!(
        !published_watch(&mut app, band_entity).1,
        "the warning ended the same frame"
    );
}

#[test]
fn a_pack_on_a_camp_with_no_working_people_gives_the_raid_up() {
    stands_on_camp_and_gives_up(120.0, false);
}

#[test]
fn a_pack_below_one_body_on_the_camp_gives_the_raid_up() {
    stands_on_camp_and_gives_up(1.0, true);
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
