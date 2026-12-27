//! **`core_sim/scenarios/wonders_playtest.json`**: the file to look at the natural wonders with. Read
//! off the published frame: every wonder its `note` names is found and stands where it says, and the
//! economy works with no command.

use std::collections::BTreeSet;

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn, EquipmentConfigHandle, SnapshotHistory};
use sim_schema::WorldSnapshot;

const FILE: &str = include_str!("../scenarios/wonders_playtest.json");
/// The turns whose published frame is checked for a working economy (0 is the load itself).
const CHECKED_TURNS: [u32; 3] = [0, 1, 10];
const PEAK: (&str, u32, u32) = ("great_peak", 9, 10);
const BASIN_WITH_CAMP: (&str, u32, u32) = ("verdant_basin", 16, 15);
const BASIN_WITH_FARM: (&str, u32, u32) = ("verdant_basin", 12, 14);
const BASINS_ALONE: [(&str, u32, u32); 2] = [("verdant_basin", 13, 8), ("verdant_basin", 7, 17)];

fn load() -> App {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(FILE, &ScenarioContext::from_world(&app.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    build_scenario_world(&mut app, &plan)
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    app
}

fn published(app: &mut App) -> WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let history = app.world.resource::<SnapshotHistory>();
    let entry = history.latest_entry().expect("a snapshot was captured");
    let bytes = sim_schema::encode_snapshot_flatbuffer(entry.snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame")
}

fn economy_faults(frame: &WorldSnapshot) -> Vec<String> {
    let mut faults = Vec::new();
    for band in &frame.populations {
        let who = format!("{} ({}, {})", band.name, band.current_x, band.current_y);
        if band.idle_workers != 0 {
            faults.push(format!("{who}: {} idle", band.idle_workers));
        }
        if band.food_income < band.food_need {
            faults.push(format!(
                "{who}: food income {:.1} under need {:.1}",
                band.food_income, band.food_need
            ));
        }
        for row in band.labor_assignments.iter().filter(|r| r.bare_staffed > 0) {
            faults.push(format!(
                "{who}: {} bare hands on {}",
                row.bare_staffed, row.kind
            ));
        }
    }
    faults
}

#[test]
fn every_wonder_the_note_names_is_found_and_stands_in_the_company_it_says() {
    let mut app = load();
    for turn in 0..=CHECKED_TURNS[CHECKED_TURNS.len() - 1] {
        if turn > 0 {
            run_turn(&mut app);
        }
        if !CHECKED_TURNS.contains(&turn) {
            continue;
        }
        let frame = published(&mut app);
        let faults = economy_faults(&frame);
        assert!(faults.is_empty(), "turn {turn}:\n{}", faults.join("\n"));

        let found: BTreeSet<(&str, u32, u32)> = frame
            .discovered_sites
            .iter()
            .flat_map(|faction| &faction.sites)
            .map(|site| (site.site_id.as_str(), site.x, site.y))
            .collect();
        for wonder in [PEAK, BASIN_WITH_CAMP, BASIN_WITH_FARM]
            .iter()
            .chain(&BASINS_ALONE)
        {
            assert!(
                found.contains(wonder),
                "turn {turn}: {wonder:?} in {found:?}"
            );
        }
        let camp = frame
            .populations
            .iter()
            .any(|band| (band.current_x, band.current_y) == (BASIN_WITH_CAMP.1, BASIN_WITH_CAMP.2));
        assert!(camp, "turn {turn}: a camp stands on the basin");
        let farm = frame
            .populations
            .iter()
            .flat_map(|band| &band.labor_assignments)
            .any(|row| (row.target_x, row.target_y) == (BASIN_WITH_FARM.1, BASIN_WITH_FARM.2));
        assert!(farm, "turn {turn}: the basin's farm is worked");
        if turn == 0 {
            let herd = frame
                .herds
                .iter()
                .any(|herd| (herd.x, herd.y) == (PEAK.1, PEAK.2));
            assert!(herd, "a herd stands on the peak at load");
        }
    }
}
