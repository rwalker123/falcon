//! **`core_sim/scenarios/city_playtest.json`**: the file a designer loads to playtest the city layer
//! (wards, the Mayor, ward focus, the join offer, decay). Its acceptance: with no player command the
//! four-band tribe becomes a city within a few turns and holds it for 60 turns without a ward losing
//! people to hunger, and the fifth band stands outside it.

use std::collections::BTreeSet;

use bevy::prelude::*;
use core_sim::city::CityRegistry;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandId, CommandEventKind, CommandEventLog, EquipmentConfigHandle,
    PopulationCohort, SettlementStageConfigHandle, TribeRegistry,
};
use serde_json::Value;

const FILE: &str = include_str!("../scenarios/city_playtest.json");
/// The turns the playtest runs with no player command.
const TURNS: u32 = 60;
/// The most turns the city may take to form after load.
const FORMING_CAP: u32 = 5;
/// The share of its head-count at formation the city may dip to (elders age out before the
/// farms' births catch up); a ward that starved would fall far below it.
const WARD_PEOPLE_FLOOR_SHARE: f64 = 0.95;
/// The band the file leaves outside the city and the tribe.
const OUTLIER: &str = "outlier";
/// The bands of the tribe, and so the wards.
const WARD_COUNT: usize = 4;
/// The city row's people threshold the file's `config` sets (shipped: 1000).
const FILE_CITY_MIN_SIZE: u32 = 300;

/// A scenario world built the way the server builds it: the whole build inside the file's `config`.
fn load() -> App {
    let context_app = build_test_app();
    let plan = parse_scenario(FILE, &ScenarioContext::from_world(&context_app.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world.insert_resource(EquipmentConfigHandle::default());
        build_scenario_world(&mut app, &plan).map(|_| app)
    })
    .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
    .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
}

fn people_of(app: &mut App, ids: &BTreeSet<BandId>) -> u32 {
    let mut query = app.world.query::<(&BandId, &PopulationCohort)>();
    query
        .iter(&app.world)
        .filter(|(id, _)| ids.contains(*id))
        .map(|(_, cohort)| cohort.size)
        .sum()
}

fn all_people(app: &mut App) -> u32 {
    let mut query = app.world.query::<&PopulationCohort>();
    query.iter(&app.world).map(|cohort| cohort.size).sum()
}

fn starvation_deaths(app: &App) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| {
            entry.kind == CommandEventKind::Died
                && entry
                    .detail
                    .as_deref()
                    .is_some_and(|detail| detail.contains("cause=hunger"))
        })
        .count()
}

/// Scenario band ids are minted in file order: the band's index in the file is its id's rank.
fn band_id_of(app: &mut App, name: &str) -> BandId {
    let file: Value = serde_json::from_str(FILE).unwrap();
    let index = file["factions"][0]["bands"]
        .as_array()
        .unwrap()
        .iter()
        .position(|band| band["id"] == name)
        .expect("a band of the file");
    let mut query = app.world.query::<&BandId>();
    let mut ids: Vec<BandId> = query.iter(&app.world).copied().collect();
    ids.sort();
    ids[index]
}

#[test]
fn the_city_playtest_forms_a_city_in_a_few_turns_holds_it_and_feeds_it() {
    let mut app = load();
    let city_row = app
        .world
        .resource::<SettlementStageConfigHandle>()
        .get()
        .stages
        .iter()
        .find(|stage| stage.id == "city")
        .map(|stage| stage.criteria.min_size);
    assert_eq!(
        city_row,
        Some(FILE_CITY_MIN_SIZE),
        "the file's own city threshold is the one in force"
    );
    assert_eq!(
        app.world
            .resource::<TribeRegistry>()
            .iter()
            .next()
            .map(|tribe| tribe.members.len()),
        Some(WARD_COUNT),
        "one tribe of four bands stands at load"
    );
    let outlier = band_id_of(&mut app, OUTLIER);
    let at_load = all_people(&mut app);
    let mut formed_on = None;
    let mut wards: BTreeSet<BandId> = BTreeSet::new();
    let mut wards_at_formation = 0;
    let mut lowest = u32::MAX;
    for turn in 1..=TURNS {
        run_turn(&mut app);
        let cities = app.world.resource::<CityRegistry>();
        match (cities.iter().next(), formed_on) {
            (Some(city), None) => {
                formed_on = Some(turn);
                wards = city.wards.clone();
                wards_at_formation = city.people();
            }
            (None, Some(_)) => panic!("the city fell on turn {turn}"),
            (Some(city), Some(_)) => lowest = lowest.min(city.people()),
            _ => {}
        }
    }
    let formed_on = formed_on.expect("a city forms");
    assert!(formed_on <= FORMING_CAP, "formed on turn {formed_on}");
    assert_eq!(
        wards.len(),
        WARD_COUNT,
        "the four tribe bands are the wards"
    );
    assert!(!wards.contains(&outlier), "the outlier is not a ward");
    let ward_people_end = people_of(&mut app, &wards);
    let starved = starvation_deaths(&app);
    println!(
        "city playtest: formed on turn {formed_on}; ward people {wards_at_formation} at formation, {ward_people_end} at turn {TURNS}; all people {at_load} at load, {} at turn {TURNS}; starvation deaths {starved}",
        all_people(&mut app)
    );
    println!("lowest ward head-count after formation: {lowest}");
    assert_eq!(starved, 0, "nobody starves");
    assert!(
        f64::from(lowest) >= f64::from(wards_at_formation) * WARD_PEOPLE_FLOOR_SHARE,
        "the wards fell to {lowest} from {wards_at_formation}"
    );
    assert!(
        ward_people_end >= wards_at_formation,
        "the wards shrank: {wards_at_formation} -> {ward_people_end}"
    );
    assert!(!app.world.resource::<CityRegistry>().is_empty());
}
