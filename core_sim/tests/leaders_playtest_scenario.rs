//! **`core_sim/scenarios/leaders_playtest.json`**: the leader screens with something on them from the
//! first turn. It is `city_forming_playtest.json`'s economy with its people already led. Its
//! acceptance:
//!
//! * at load every chief holds the file's experience, nine leaders, of every kind, wait in the pool and the tribe's
//!   leader is acting;
//! * after one turn one more has joined the pool;
//! * after six turns the acting leader is settled and their old band holds a leader from the pool;
//! * within a few turns the monument raises a Religious Leader and a bench an Engineer;
//! * a ward put on Learning once the city forms raises an Education Leader;
//! * the economy, read off the PUBLISHED snapshot, is sound at load and on turns 1, 3 and 8.

mod common;

use bevy::prelude::*;
use common::war_playtest::{economy_faults, load_world, pen_faults, published};
use core_sim::{
    run_turn, BandId, CityRegistry, CommandEventKind, CommandEventLog, LaborAllocation,
    LaborTarget, LeaderId, LeaderPost, LeaderRegistry, LeaderSpecialty, LeadershipConfigHandle,
    SimulationTick, TribeRegistry,
};
use serde_json::Value;
use sim_runtime::BandOrderAction;

const FILE: &str = include_str!("../scenarios/leaders_playtest.json");
/// The player's faction.
const FACTION: u32 = 0;
/// The bands of the file.
const BAND_COUNT: usize = 5;
/// The leaders the file puts in the pool.
const POOL_AT_LOAD: usize = 9;
/// The west band's place among the file's bands.
const WEST: usize = 2;
/// The corrals the file holds.
const PEN_COUNT: usize = 11;
/// The turns whose frame is judged for a working economy (and the load itself, turn 0).
const CHECKED_TURNS: [u32; 3] = [1, 3, 8];
/// The turn after which the acting leader has been settled by the clock.
const SETTLED_BY: u32 = 6;
/// The turn by which the monument's Religious Leader and the bench's Engineer have risen.
const KINDS_RISEN_BY: u32 = 7;
/// Turns given to the city to form, and then to a Learning ward to raise its Education Leader.
const CITY_BY: u32 = 30;
const TAUGHT_BY: u32 = 12;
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
            assert_eq!(
                pool_len(&app),
                POOL_AT_LOAD + 1,
                "the leader the outlier had paid for has risen"
            );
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

/// The leaders of one kind the faction has, posted or waiting.
fn of_kind(app: &App, specialty: LeaderSpecialty) -> usize {
    app.world
        .resource::<LeaderRegistry>()
        .iter()
        .filter(|leader| leader.specialty == specialty)
        .count()
}

#[test]
fn the_leaders_playtest_raises_each_new_kind_within_a_few_turns() {
    let mut app = load_world(FILE);
    let religious = of_kind(&app, LeaderSpecialty::Religious);
    let engineers = of_kind(&app, LeaderSpecialty::Engineer);
    let educators = of_kind(&app, LeaderSpecialty::Education);
    for _ in 0..KINDS_RISEN_BY {
        run_turn(&mut app);
    }
    assert!(of_kind(&app, LeaderSpecialty::Religious) > religious);
    assert!(of_kind(&app, LeaderSpecialty::Engineer) > engineers);

    for _ in KINDS_RISEN_BY..CITY_BY {
        if !app.world.resource::<CityRegistry>().is_empty() {
            break;
        }
        run_turn(&mut app);
    }
    // The player's act on the ward: Learning, and its wood and stone hands taken off.
    let ward = {
        let mut bands = app.world.query::<&BandId>();
        let mut ids: Vec<BandId> = bands.iter(&app.world).copied().collect();
        ids.sort();
        ids[WEST]
    };
    let faction = core_sim::FactionId(FACTION);
    core_sim::city::city_focus(&mut app.world, faction, ward, "learning").expect("a ward");
    for kind in ["wood", "stone"] {
        core_sim::labor_commands::apply_band_order(
            &mut app.world,
            faction,
            ward.0,
            kind,
            BandOrderAction::Release,
            None,
        )
        .expect("the order is released");
    }
    let mut allocations = app.world.query::<(&BandId, &mut LaborAllocation)>();
    for (id, mut allocation) in allocations.iter_mut(&mut app.world) {
        if *id == ward {
            allocation
                .assignments
                .retain(|row| !matches!(row.target, LaborTarget::Extract { .. }));
        }
    }
    for _ in 0..TAUGHT_BY {
        run_turn(&mut app);
    }
    assert!(of_kind(&app, LeaderSpecialty::Education) > educators);
}

/// The leaders the file means to lose early, by the turns it gives them.
const VERY_OLD_SOON: [u32; 3] = [4, 8, 14];
/// Everyone else the file names lives past this turn.
const OTHERS_LIVE_PAST: u64 = 60;

#[test]
fn the_old_leaders_are_told_of_and_die_on_the_files_turns() {
    let mut app = load_world(FILE);
    let start = app.world.resource::<SimulationTick>().0;
    let registry = app.world.resource::<LeaderRegistry>();
    let mut soon = Vec::new();
    for person in registry.iter() {
        let left = person.turns_left(start);
        if VERY_OLD_SOON.contains(&left) {
            soon.push((left, person.id));
        } else {
            assert!(
                person.dies_turn > OTHERS_LIVE_PAST,
                "{} has {left} turns left",
                person.name
            );
        }
    }
    soon.sort();
    assert_eq!(
        soon.iter().map(|(left, _)| *left).collect::<Vec<_>>(),
        VERY_OLD_SOON
    );
    let notice = app
        .world
        .resource::<LeadershipConfigHandle>()
        .get()
        .leader_old_notice_turns;
    let last = *VERY_OLD_SOON.last().unwrap();
    let mut told = Vec::new();
    let mut died = Vec::new();
    for _ in 0..=last {
        let tick = app.world.resource::<SimulationTick>().0;
        run_turn(&mut app);
        for (left, id) in &soon {
            let about = format!("leader={} ", id.0);
            for entry in app.world.resource::<CommandEventLog>().iter() {
                let seen = match entry.kind {
                    CommandEventKind::LeaderOld => &mut told,
                    CommandEventKind::LeaderDied => &mut died,
                    _ => continue,
                };
                let ours = entry.tick == tick
                    && entry
                        .detail
                        .as_deref()
                        .is_some_and(|d| d.starts_with(&about));
                if ours {
                    seen.push((*left, tick - start));
                }
            }
        }
    }
    let notice = u64::from(notice);
    // The one with fewer turns than the notice is told of at once.
    assert_eq!(told, vec![(4, 0), (8, 8 - notice), (14, 14 - notice)]);
    assert_eq!(died, vec![(4, 4), (8, 8), (14, 14)]);
    core_sim::check_leader_agreement(&mut app.world).expect("the posts agree");
}
