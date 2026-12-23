//! **`core_sim/scenarios/city_forming_playtest.json`**: a tribe filling in toward a city over
//! several turns, so the settlement's progress readout has something to show. Its acceptance, read
//! off the PUBLISHED frame (what the client decodes):
//!
//! * at load the progress table names the city, with the people, granary and food rows short;
//! * the city forms inside [`CROSSING_CAP`] turns, and the table then reads empty on every ward;
//! * the economy is a working one at load and on turns 1 and 3 (no idle hand, no bare-handed row,
//!   no kit short, food income at least need).

use bevy::prelude::*;
use core_sim::city::CityRegistry;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn, EquipmentConfigHandle, SnapshotHistory};
use sim_schema::WorldSnapshot;

const FILE: &str = include_str!("../scenarios/city_forming_playtest.json");
/// The bands of the file, all in the one tribe.
const BAND_COUNT: usize = 5;
/// The bands of the tribe, and so the wards of the city.
const WARD_COUNT: usize = 4;
/// The turns the city may take to form after load.
const CROSSING_CAP: u32 = 25;
/// The turns whose frame is judged for a working economy (and the load itself, turn 0).
const CHECKED_TURNS: [u32; 2] = [1, 3];
/// The turns after formation the table is watched to stay empty.
const HOLD_TURNS: u32 = 3;
/// The fewest criteria of the city row the file must open short of.
const MIN_SHORT_AT_LOAD: usize = 3;

fn load() -> App {
    load_text(FILE)
}

fn load_text(text: &str) -> App {
    let context_app = build_test_app();
    let plan = parse_scenario(text, &ScenarioContext::from_world(&context_app.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world.insert_resource(EquipmentConfigHandle::default());
        build_scenario_world(&mut app, &plan).map(|_| app)
    })
    .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
    .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
}

/// The frame a client would be sent: recaptured, encoded and decoded.
fn published(app: &mut App) -> WorldSnapshot {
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

/// What the published frame says about every band's economy: one line per fault.
fn economy_faults(frame: &WorldSnapshot) -> Vec<String> {
    let mut faults = Vec::new();
    if frame.populations.len() != BAND_COUNT {
        faults.push(format!("{} bands published", frame.populations.len()));
    }
    for band in &frame.populations {
        let who = format!("{} ({}, {})", band.name, band.current_x, band.current_y);
        if band.idle_workers != 0 {
            faults.push(format!("{who}: {} idle workers", band.idle_workers));
        }
        if band.food_income < band.food_need {
            faults.push(format!(
                "{who}: food income {:.1} under need {:.1}",
                band.food_income, band.food_need
            ));
        }
        if band.food_shortfall > 0.0 {
            faults.push(format!("{who}: food shortfall {:.1}", band.food_shortfall));
        }
        for row in &band.labor_assignments {
            if row.bare_staffed > 0 {
                faults.push(format!(
                    "{who}: {} row at ({}, {}) has {} bare hands",
                    row.kind, row.target_x, row.target_y, row.bare_staffed
                ));
            }
        }
        for kit in &band.kit_needs {
            let short: u32 = kit.items.iter().map(|item| item.short).sum();
            if short > 0 {
                faults.push(format!("{who}: kit {} is {short} short", kit.kit_id));
            }
        }
    }
    faults
}

/// The criteria of the progress table that are short: people, the store, food, belief.
fn short_criteria(progress: &sim_schema::state::SettlementProgressState) -> Vec<&'static str> {
    let mut short = Vec::new();
    if progress.people_linked < progress.people_need {
        short.push("people");
    }
    if !progress.store_need_rung.is_empty() && !progress.store_met {
        short.push("store");
    }
    if progress.food < progress.food_need {
        short.push("food");
    }
    if progress.belief < progress.belief_need {
        short.push("belief");
    }
    short
}

#[test]
fn the_forming_playtest_shows_a_city_filling_in_and_then_forms_it() {
    let mut app = load();
    let frame = published(&mut app);
    assert_eq!(frame.populations.len(), BAND_COUNT);
    let tribe_bands: Vec<_> = frame
        .populations
        .iter()
        .filter(|b| b.tribe_id != 0)
        .collect();
    assert_eq!(tribe_bands.len(), WARD_COUNT, "four bands in the tribe");
    for band in tribe_bands.iter().copied() {
        let progress = &band.settlement_progress;
        assert_eq!(progress.stage_id, "city", "{}: next stage", band.name);
        assert!(progress.people_need > 0, "{}: liveness", band.name);
        assert!(progress.food_need > 0.0 && progress.belief_need > 0.0);
        assert_eq!(progress.store_need_rung, "food_stores:granary");
        assert!(!progress.store_need_label.is_empty());
        assert!(
            !progress.store_met,
            "{}: the granary is not built",
            band.name
        );
        assert!(
            !progress.store_have_label.is_empty(),
            "{}: the pit it holds is named",
            band.name
        );
        assert!(
            progress.store_build_fraction > 0.0 && progress.store_build_fraction < 1.0,
            "{}: the granary build is part way ({})",
            band.name,
            progress.store_build_fraction
        );
        assert!(
            short_criteria(progress).len() >= MIN_SHORT_AT_LOAD,
            "{}: short of {:?}",
            band.name,
            short_criteria(progress)
        );
        assert!(progress.people_linked <= progress.people && progress.people_linked > 0);
    }
    let tribe_people: u32 = tribe_bands.iter().map(|band| band.size).sum();
    for band in tribe_bands.iter().copied() {
        assert_eq!(band.settlement_progress.people, tribe_people);
    }

    let config = app
        .world
        .resource::<core_sim::SettlementStageConfigHandle>()
        .get();
    let city = &config.stages[config.city_index()].criteria;
    for band in tribe_bands.iter().copied() {
        let progress = &band.settlement_progress;
        assert_eq!(progress.people_need, city.min_size);
        assert_eq!(Some(progress.food_need), city.min_food);
        assert_eq!(Some(progress.belief_need), city.min_belief);
    }
    let faults = economy_faults(&frame);
    assert!(faults.is_empty(), "load:\n{}", faults.join("\n"));
    let mut formed_on = None;
    for turn in 1..=CROSSING_CAP {
        run_turn(&mut app);
        if CHECKED_TURNS.contains(&turn) {
            let faults = economy_faults(&published(&mut app));
            assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));
        }
        if formed_on.is_none() && !app.world.resource::<CityRegistry>().is_empty() {
            formed_on = Some(turn);
            break;
        }
        let shown = published(&mut app);
        let fraction = shown.populations[0]
            .settlement_progress
            .store_build_fraction;
        println!(
            "turn {turn}: next {} people {}/{} linked {} food {:.0}/{:.0} belief {:.0} store_met {} build {:.2}",
            shown.populations[0].settlement_progress.stage_id,
            shown.populations[0].settlement_progress.people,
            shown.populations[0].settlement_progress.people_need,
            shown.populations[0].settlement_progress.people_linked,
            shown.populations[0].settlement_progress.food,
            shown.populations[0].settlement_progress.food_need,
            shown.populations[0].settlement_progress.belief,
            shown.populations[0].settlement_progress.store_met,
            fraction,
        );
    }
    let formed_on = formed_on.expect("the city forms inside the cap");
    println!("city_forming: formed on turn {formed_on}");
    for _ in 0..HOLD_TURNS {
        run_turn(&mut app);
        let frame = published(&mut app);
        let wards: Vec<_> = frame
            .populations
            .iter()
            .filter(|b| !b.city_name.is_empty())
            .collect();
        assert_eq!(
            wards.len(),
            WARD_COUNT,
            "the tribe's four bands are the wards"
        );
        for band in wards {
            assert!(
                band.settlement_progress.stage_id.is_empty(),
                "{}: a ward publishes no progress",
                band.name
            );
        }
    }
}

/// The food loaded onto the cut-off band: far above anything the linked bands hold.
const CUT_OFF_LARDER: f32 = 1_000_000.0;
/// How far east the cut-off band is moved, in tiles: past every supply link reach.
const CUT_OFF_DISTANCE: u32 = 15;

/// **"Toward City" reads the group the city check reads.** A city forms only from a linked group that
/// meets the whole row, so the store, food and belief the readout shows are the largest linked
/// group's, not the whole tribe's: food held by a band cut off from the others must not count.
#[test]
fn toward_city_reads_the_linked_group_not_a_band_cut_off_from_it() {
    let mut app = load();
    let frame = published(&mut app);
    let cut_off = frame
        .populations
        .iter()
        .filter(|band| band.tribe_id != 0)
        .map(|band| band.band_id)
        .max()
        .expect("a tribe band");
    {
        let width = app
            .world
            .resource::<core_sim::SimulationConfig>()
            .grid_size
            .x;
        let mut query = app
            .world
            .query::<(&core_sim::BandId, &mut core_sim::PopulationCohort)>();
        let target = {
            let (_, cohort) = query
                .iter(&app.world)
                .find(|(id, _)| id.0 == cut_off)
                .expect("the band");
            let here = app
                .world
                .get::<core_sim::Tile>(cohort.current_tile)
                .expect("the band stands on a tile")
                .position;
            app.world
                .resource::<core_sim::TileRegistry>()
                .index((here.x + CUT_OFF_DISTANCE) % width, here.y)
                .expect("a tile")
        };
        for (id, mut cohort) in query.iter_mut(&mut app.world) {
            if id.0 == cut_off {
                cohort.current_tile = target;
                cohort
                    .stores
                    .add_food("dry", core_sim::scalar_from_f32(CUT_OFF_LARDER));
            }
        }
    }
    run_turn(&mut app);
    let frame = published(&mut app);
    let progress = &frame
        .populations
        .iter()
        .find(|band| band.band_id != cut_off && band.tribe_id != 0)
        .expect("a linked band")
        .settlement_progress;
    assert_eq!(
        progress.stage_id, "city",
        "liveness: the tribe is not a city"
    );
    assert!(
        progress.people_linked < progress.people,
        "liveness: the cut-off band is outside the linked group ({} of {})",
        progress.people_linked,
        progress.people
    );
    assert!(
        progress.food < CUT_OFF_LARDER / 2.0,
        "the food the cut-off band holds is not the linked group's: {}",
        progress.food
    );
}

/// The head-count of the lone band below the village row.
const LONE_BAND_PEOPLE: u64 = 60;

/// **A lone band below the village row is shown the village row**, which asks for people alone: the
/// store, food and belief rows read "not asked" (a need of 0, no rung).
#[test]
fn a_lone_band_below_village_is_shown_the_village_row_with_only_people() {
    let mut file: serde_json::Value = serde_json::from_str(FILE).expect("the file parses");
    let faction = &mut file["factions"][0];
    let home = faction["bands"][0].clone();
    faction["bands"] = serde_json::json!([home]);
    faction["bands"][0]["size"] = LONE_BAND_PEOPLE.into();
    faction["tribes"] = serde_json::json!([]);
    faction["labor"] = serde_json::json!([]);
    faction["rungs"] = serde_json::json!([]);
    faction["pens"] = serde_json::json!([]);
    faction["bench"] = serde_json::json!([]);
    file["herds"] = serde_json::json!([]);
    let mut app = load_text(&file.to_string());
    run_turn(&mut app);
    let frame = published(&mut app);
    assert_eq!(frame.populations.len(), 1);
    let progress = &frame.populations[0].settlement_progress;
    assert_eq!(progress.stage_id, "village");
    assert_eq!(progress.people, frame.populations[0].size);
    assert_eq!(progress.people_linked, progress.people);
    assert!(progress.people_need > progress.people, "short of people");
    assert!(progress.store_need_rung.is_empty() && progress.store_need_label.is_empty());
    assert_eq!(progress.food_need, 0.0);
    assert_eq!(progress.belief_need, 0.0);
    assert!(progress.store_met && progress.store_build_fraction == 0.0);
}
