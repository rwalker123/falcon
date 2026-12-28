//! **`core_sim/scenarios/army_leaders_playtest.json`**: `war_city_playtest.json` with Military Leaders
//! in the pool. Its acceptance:
//!
//! * at load three Military Leaders wait, nobody leads the guard or its units, and the guard's
//!   headquarters stands with its people;
//! * a leader put at the headquarters helps the unit in that camp;
//! * the economy, read off the published snapshot, is sound at load and on turns 1 and 3.

mod common;

use common::war_playtest::{economy_faults, load_world, published};
use core_sim::army::UnitId;
use core_sim::leaders::{assign_leader, LeaderPost};
use core_sim::{
    run_turn, FactionId, LeaderId, LeaderRegistry, LeaderSpecialty, LeaderStage, SimulationTick,
};
use sim_schema::WorldSnapshot;

const FILE: &str = include_str!("../scenarios/army_leaders_playtest.json");
const FACTION: u32 = 0;
const WARD_COUNT: usize = 4;
const POOL_AT_LOAD: usize = 3;
/// The people a headquarters one size above the smallest asks for.
const HEADQUARTERS_PEOPLE: u32 = 2;
const CHECKED_TURNS: [u32; 2] = [1, 3];

fn check_economy(frame: &WorldSnapshot, turn: u32) {
    let faults = economy_faults(frame, FACTION, WARD_COUNT);
    assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
}

#[test]
fn the_army_leaders_playtest_opens_with_posts_to_fill_and_keeps_its_economy() {
    let mut app = load_world(FILE);
    let frame = published(&mut app);
    check_economy(&frame, 0);
    let waiting: Vec<u64> = frame
        .leaders
        .iter()
        .filter(|leader| leader.specialty == "military" && leader.post_kind == 0)
        .map(|leader| leader.id)
        .collect();
    assert_eq!(waiting.len(), POOL_AT_LOAD);
    let own = |frame: &WorldSnapshot| -> Vec<_> {
        frame
            .army
            .iter()
            .filter(|unit| unit.kind != "root")
            .cloned()
            .collect()
    };
    assert!(own(&frame).iter().all(|unit| unit.leader_id == 0));
    let guard = own(&frame)
        .into_iter()
        .find(|unit| unit.has_headquarters)
        .expect("the guard's headquarters");
    assert_eq!(guard.hq_people, HEADQUARTERS_PEOPLE);

    assign_leader(
        &mut app.world,
        FactionId(FACTION),
        LeaderId(waiting[0]),
        LeaderPost::Unit(UnitId(guard.id)),
        None,
    )
    .expect("the guard is at home");
    let last = *CHECKED_TURNS.last().unwrap();
    for turn in 1..=last {
        run_turn(&mut app);
        let frame = published(&mut app);
        if CHECKED_TURNS.contains(&turn) {
            check_economy(&frame, turn);
        }
        if turn == 1 {
            assert!(
                own(&frame)
                    .iter()
                    .any(|unit| unit.home_band == guard.hq_goal_band && unit.help_percent > 0.0),
                "the headquarters helps the unit in its camp"
            );
        }
    }
}

/// The turns the file says its most experienced Military Leader has been old.
const OLD_SOLDIER_HAS_BEEN_OLD: i64 = 40;

#[test]
fn the_most_experienced_military_leader_opens_old() {
    let app = load_world(FILE);
    let start = i64::try_from(app.world.resource::<SimulationTick>().0).unwrap();
    let registry = app.world.resource::<LeaderRegistry>();
    let best = registry
        .iter()
        .filter(|person| person.specialty == LeaderSpecialty::Military)
        .max_by(|a, b| a.total_experience().total_cmp(&b.total_experience()))
        .expect("a military leader");
    assert_eq!(best.stage, LeaderStage::Old);
    assert_eq!(start - best.old_turn, OLD_SOLDIER_HAS_BEEN_OLD);
    assert_eq!(
        registry
            .iter()
            .filter(|person| person.stage == LeaderStage::Old)
            .count(),
        1
    );
}
