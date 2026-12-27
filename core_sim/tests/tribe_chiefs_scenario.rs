//! **The tribe-chiefs playtest** (`core_sim/scenarios/tribe_chiefs_playtest.json`): a chief band and
//! two small leaderless bands open with no tribe; the tribe forms and each small band banks the
//! once-ever 5 practice points toward a chief of its own.

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandId, BandLeadership, EquipmentConfigHandle,
    LeadershipConfigHandle, SnapshotHistory, TribeRegistry,
};
use std::collections::BTreeMap;

const SCENARIO: &str = include_str!("../scenarios/tribe_chiefs_playtest.json");
/// The turn the tribe forms, measured with the file's lowered `tribe_score_threshold`.
const FORMING_TURN: u32 = 4;
/// The turn each small band's Cultivate finishes (a build pays 3 practice).
const FIRST_CULTIVATE_TURN: u32 = 12;
/// The turn the second Cultivate finishes and the later band has its chief (the other, a turn sooner).
const LAST_CHIEF_TURN: u32 = 14;
/// The turns run, to see nothing pays again and no band shrinks.
const RUN_TURNS: u32 = 25;
/// The turns whose frame must read as a working economy (load included, until the chiefs take over).
const ECONOMY_TURNS: u32 = 3;

fn load() -> App {
    let context = build_test_app();
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&context.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world.insert_resource(EquipmentConfigHandle::default());
        build_scenario_world(&mut app, &plan).unwrap_or_else(|r| panic!("refused: {r:?}"));
        app
    })
    .expect("the config layer")
}

/// Each band's (has leader, practice from the tribe, total practice), by id.
fn bands(app: &mut App) -> Vec<(u64, bool, f64, f64)> {
    let mut query = app.world.query::<(&BandId, &BandLeadership)>();
    let mut rows: Vec<_> = query
        .iter(&app.world)
        .map(|(id, l)| (id.0, l.leader.is_some(), l.from_tribe, l.practice()))
        .collect();
    rows.sort_by_key(|row| row.0);
    rows
}

#[test]
fn the_tribe_forms_and_pays_each_chiefless_member_once_and_two_cultivates_make_each_a_chief() {
    let mut app = load();
    let paid = app
        .world
        .resource::<LeadershipConfigHandle>()
        .get()
        .practice_per_tribe_joined;
    assert_eq!(paid, 5.0);
    let at_load: Vec<(String, u32)> = published(&mut app)
        .populations
        .iter()
        .map(|band| (band.name.clone(), band.size))
        .collect();
    let mut formed = None;
    let mut first_cultivate = None;
    let mut chief_on: BTreeMap<u64, u32> = BTreeMap::new();
    for turn in 1..=RUN_TURNS {
        run_turn(&mut app);
        let tribes = app.world.resource::<TribeRegistry>().len();
        let rows = bands(&mut app);
        if formed.is_none() && tribes == 1 {
            formed = Some(turn);
            let chiefless: Vec<_> = rows.iter().filter(|row| !row.1).collect();
            assert_eq!(chiefless.len(), 2, "two small bands have no leader");
            for row in chiefless {
                assert_eq!(row.2, paid, "band {} is paid for joining", row.0);
                assert_eq!(row.3, paid, "and holds nothing else yet");
            }
            let chief = rows.iter().find(|row| row.1).expect("the chief band");
            assert_eq!(chief.2, 0.0, "the band with a leader is paid nothing");
        }
        if first_cultivate.is_none() && rows.iter().any(|row| !row.1 && row.3 == paid + 3.0) {
            first_cultivate = Some(turn);
        }
        for row in rows.iter().filter(|row| row.1 && row.2 > 0.0) {
            chief_on.entry(row.0).or_insert(turn);
        }
    }
    let formed = formed.expect("the tribe forms");
    assert!(
        (FORMING_TURN - 1..=FORMING_TURN + 1).contains(&formed),
        "formed on turn {formed}"
    );
    let first_cultivate = first_cultivate.expect("a first Cultivate finishes");
    assert_eq!(first_cultivate, FIRST_CULTIVATE_TURN);
    assert_eq!(
        chief_on.len(),
        2,
        "both small bands get a chief: {chief_on:?}"
    );
    for (band, turn) in &chief_on {
        assert!(
            (LAST_CHIEF_TURN - 1..=LAST_CHIEF_TURN).contains(turn),
            "band {band} has its chief on turn {turn}"
        );
    }
    println!("tribe on turn {formed}; first Cultivate {first_cultivate}; chiefs {chief_on:?}");
    // 5 from the tribe and 3 + 3 from the builds, the tribe credit paid once; the leader's price
    // came out of the bank, each source keeping its share of what was left.
    let price = app
        .world
        .resource::<LeadershipConfigHandle>()
        .get()
        .practice_threshold;
    let earned = paid + 6.0;
    let left = earned - price;
    let mut query = app.world.query::<(&BandId, &BandLeadership)>();
    let small: Vec<_> = query
        .iter(&app.world)
        .filter(|(_, leadership)| leadership.tribe_paid)
        .collect();
    assert_eq!(small.len(), 2, "each small band was paid for joining");
    for (band, leadership) in small {
        assert_eq!(leadership.leaders_earned, 1, "band {} earned one", band.0);
        assert!(
            (leadership.practice() - left).abs() < 1e-9,
            "band {} holds {} at the end",
            band.0,
            leadership.practice()
        );
        assert!((leadership.from_tribe - paid * left / earned).abs() < 1e-9);
    }
    let at_end: Vec<(String, u32)> = published(&mut app)
        .populations
        .iter()
        .map(|band| (band.name.clone(), band.size))
        .collect();
    for ((name, before), (_, after)) in at_load.iter().zip(&at_end) {
        assert!(after >= before, "{name} shrank from {before} to {after}");
    }
}

#[test]
fn every_band_opens_as_a_working_economy() {
    let mut app = load();
    for turn in 0..=ECONOMY_TURNS {
        if turn > 0 {
            run_turn(&mut app);
        }
        let frame = published(&mut app);
        assert_eq!(frame.populations.len(), 3);
        for band in &frame.populations {
            let who = format!("turn {turn}: {}", band.name);
            assert_eq!(band.idle_workers, 0, "{who} has idle hands");
            assert!(
                band.food_income >= band.food_need,
                "{who}: income {} under need {}",
                band.food_income,
                band.food_need
            );
            assert_eq!(band.food_shortfall, 0.0, "{who} is short of food");
            for row in &band.labor_assignments {
                assert_eq!(row.bare_staffed, 0, "{who}: a row works bare-handed");
            }
            for kit in &band.kit_needs {
                let short: u32 = kit.items.iter().map(|item| item.short).sum();
                assert_eq!(short, 0, "{who}: kit {} is short", kit.kit_id);
            }
        }
    }
}

/// The frame a client would be sent: recaptured, encoded and decoded.
fn published(app: &mut App) -> sim_schema::WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame")
}

fn load_with(text: &str) -> App {
    let context = build_test_app();
    let plan = parse_scenario(text, &ScenarioContext::from_world(&context.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world.insert_resource(EquipmentConfigHandle::default());
        build_scenario_world(&mut app, &plan).unwrap_or_else(|r| panic!("refused: {r:?}"));
        app
    })
    .expect("the config layer")
}

#[test]
fn with_the_lever_at_zero_joining_pays_nothing() {
    let mut value: serde_json::Value = serde_json::from_str(SCENARIO).unwrap();
    value["config"]["leadership"]["practice_per_tribe_joined"] = 0.0.into();
    let mut app = load_with(&value.to_string());
    for _ in 0..FORMING_TURN + 1 {
        run_turn(&mut app);
    }
    assert_eq!(app.world.resource::<TribeRegistry>().len(), 1);
    for row in bands(&mut app) {
        assert_eq!(row.2, 0.0, "band {} is paid nothing", row.0);
    }
}

#[test]
fn six_points_of_work_and_the_five_for_joining_make_a_chief() {
    let mut app = load();
    // One small band already holds 6 points from its own work.
    let mut query = app.world.query::<(&BandId, &mut BandLeadership)>();
    let target = {
        let rows: Vec<_> = query
            .iter(&app.world)
            .filter(|(_, l)| l.leader.is_none())
            .map(|(id, _)| id.0)
            .collect();
        rows[0]
    };
    for (id, mut leadership) in query.iter_mut(&mut app.world) {
        if id.0 == target {
            leadership.from_builds = 6.0;
        }
    }
    for _ in 0..FORMING_TURN + 2 {
        run_turn(&mut app);
    }
    let rows = bands(&mut app);
    let made = rows.iter().find(|row| row.0 == target).unwrap();
    assert!(made.1, "the band with 6 + 5 has its leader");
    let other = rows
        .iter()
        .find(|row| !row.1)
        .expect("one band still without");
    assert_eq!(other.2, 5.0);
}
