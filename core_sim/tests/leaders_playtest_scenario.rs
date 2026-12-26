//! **`core_sim/scenarios/leaders_playtest.json`**: the leader screens with something on them from the
//! first turn. It is `city_forming_playtest.json`'s economy with its people already led. Its
//! acceptance:
//!
//! * at load every chief holds the file's experience, five leaders wait in the pool and the tribe's
//!   leader is acting;
//! * after one turn a sixth leader has joined the pool;
//! * after six turns the acting leader is settled and their old band holds a leader from the pool;
//! * the economy, read off the PUBLISHED snapshot, is sound at load and on turns 1, 3 and 8.

mod common;

use bevy::prelude::*;
use common::war_playtest::{economy_faults, load_world, pen_faults, published};
use core_sim::{
    run_turn, BandId, LeaderId, LeaderPost, LeaderRegistry, LeadershipConfigHandle, TribeRegistry,
};
use serde_json::Value;

const FILE: &str = include_str!("../scenarios/leaders_playtest.json");
/// The player's faction.
const FACTION: u32 = 0;
/// The bands of the file.
const BAND_COUNT: usize = 5;
/// The leaders the file puts in the pool.
const POOL_AT_LOAD: usize = 5;
/// The corrals the file holds.
const PEN_COUNT: usize = 11;
/// The turns whose frame is judged for a working economy (and the load itself, turn 0).
const CHECKED_TURNS: [u32; 3] = [1, 3, 8];
/// The turn after which the acting leader has been settled by the clock.
const SETTLED_BY: u32 = 6;
/// How far short of its next leader the file leaves the east band.
const EAST_SHORT_BY: f32 = 3.0;

fn file() -> Value {
    serde_json::from_str(FILE).expect("the file is JSON")
}

fn pool_len(app: &App) -> usize {
    app.world
        .resource::<LeaderRegistry>()
        .pool_of(core_sim::FactionId(FACTION))
        .count()
}

/// The tribe's leader: its id and whether it is only acting.
fn tribe_leader(app: &App) -> (LeaderId, bool) {
    let tribes = app.world.resource::<TribeRegistry>();
    let tribe = tribes.iter().next().expect("the tribe");
    (tribe.leader.id, tribe.leader.acting)
}

/// The band post `id` holds.
fn band_post(app: &App, id: LeaderId) -> Option<BandId> {
    match app.world.resource::<LeaderRegistry>().get(id)?.post {
        Some(LeaderPost::Band(band)) => Some(band),
        _ => None,
    }
}

fn check_economy(app: &mut App, turn: u32) {
    let frame = published(app);
    let mut faults = economy_faults(&frame, FACTION, BAND_COUNT);
    faults.extend(pen_faults(&frame, PEN_COUNT, turn > 0));
    assert!(
        faults.is_empty(),
        "turn {turn}: the published economy is not working:\n{}",
        faults.join("\n")
    );
}

#[test]
fn the_leaders_playtest_opens_with_leaders_to_look_at_and_keeps_its_economy() {
    let mut app = load_world(FILE);
    check_economy(&mut app, 0);

    let frame = published(&mut app);
    let bands = file()["factions"][0]["bands"].clone();
    let bands = bands.as_array().expect("bands");
    // Band ids are minted in file order.
    let mut own: Vec<_> = frame.populations.iter().collect();
    own.sort_by_key(|band| band.band_id);
    let registry = app.world.resource::<LeaderRegistry>();
    for (band, entry) in own.iter().zip(bands) {
        let held = registry
            .get(LeaderId(band.leader_id))
            .unwrap_or_else(|| panic!("{}: no leader", band.name));
        assert_eq!(
            held.total_experience(),
            entry["leader_experience"].as_f64().expect("experience"),
            "{}: the chief's experience",
            band.name
        );
        if let Some(practice) = entry["leadership_practice"].as_f64() {
            assert_eq!(
                band.leadership_practice, practice as f32,
                "{}: the figure in the file is the figure at load",
                band.name
            );
        }
    }
    let (east, outlier) = (own[1], own[4]);
    assert_eq!(outlier.leadership_practice, outlier.leadership_threshold);
    assert_eq!(
        east.leadership_practice,
        east.leadership_threshold - EAST_SHORT_BY
    );
    assert_eq!(pool_len(&app), POOL_AT_LOAD);
    let (acting, is_acting) = tribe_leader(&app);
    assert!(is_acting, "the tribe opens with an acting leader");
    let acting_band = band_post(&app, acting).expect("the acting leader holds a band");

    let waiting_at_load: Vec<LeaderId> = app
        .world
        .resource::<LeaderRegistry>()
        .pool_of(core_sim::FactionId(FACTION))
        .map(|leader| leader.id)
        .collect();
    assert!(
        app.world
            .resource::<LeadershipConfigHandle>()
            .get()
            .acting_leader_turns
            < SETTLED_BY,
        "the clock runs out inside the checked turns"
    );

    for turn in 1..=CHECKED_TURNS[CHECKED_TURNS.len() - 1] {
        run_turn(&mut app);
        if turn == 1 {
            assert_eq!(pool_len(&app), POOL_AT_LOAD + 1, "a sixth leader has risen");
        }
        if turn == SETTLED_BY {
            let (leader, is_acting) = tribe_leader(&app);
            assert_eq!(leader, acting);
            assert!(!is_acting, "the clock settled the acting leader");
            assert!(band_post(&app, acting).is_none());
            let refill = waiting_at_load
                .iter()
                .find(|id| band_post(&app, **id) == Some(acting_band));
            assert!(refill.is_some(), "their band took a leader from the pool");
        }
        if CHECKED_TURNS.contains(&turn) {
            check_economy(&mut app, turn);
        }
    }
}
