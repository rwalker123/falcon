//! **`core_sim/scenarios/city_playtest.json`**: the file a designer loads to playtest the city layer
//! (wards, the Mayor, ward focus, the join offer, decay). Its acceptance, with no player command:
//!
//! * the four-band tribe becomes a city within a few turns and holds it for 60 turns, and nobody
//!   starves;
//! * the fifth band stands outside it;
//! * **the economy works, read off the PUBLISHED snapshot** (what the client sees): at load and on
//!   turns 1, 3 and 60 no band has an idle hand (`idleWorkers`, the quantity the client's "N idle
//!   workers" prompt reads), no staffed row has a bare-handed worker, no kit is short, and every
//!   band's food income covers its food need;
//! * **every corral is kept** (the herds are held as `animal:pen`): on the same frames each of the
//!   pens is fully fed from its fenced grass (`penFedFraction` 1, nothing short for hay), its
//!   keepers' bill is met (`upkeepShortfall` 0), and over the whole run no herd is announced
//!   under-herded after the first turn, starving or lost.

use std::collections::BTreeSet;

use bevy::prelude::*;
use core_sim::city::CityRegistry;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandId, CommandEventKind, CommandEventLog, EquipmentConfigHandle,
    PopulationCohort, SettlementStageConfigHandle, SnapshotHistory, TribeRegistry,
};
use serde_json::Value;
use sim_schema::WorldSnapshot;

const FILE: &str = include_str!("../scenarios/city_playtest.json");
/// The turns the playtest runs with no player command.
const TURNS: u32 = 60;
/// The turns whose published frame is checked for a working economy (and the load itself, turn 0).
const CHECKED_TURNS: [u32; 4] = [0, 1, 3, TURNS];
/// The most turns the city may take to form after load.
const FORMING_CAP: u32 = 5;
/// The share of its head-count at formation the city may dip to (elders age out before the
/// farms' births catch up); a ward that starved would fall far below it.
const WARD_PEOPLE_FLOOR_SHARE: f64 = 0.95;
/// The band the file leaves outside the city and the tribe.
const OUTLIER: &str = "outlier";
/// The bands of the tribe, and so the wards.
const WARD_COUNT: usize = 4;
/// The corrals the file holds (two or three per band, 11 herds in all); a herd's published id is
/// its file id behind the loader's prefix.
const PEN_COUNT: usize = 11;
/// The prefix a scenario herd's id carries on the wire.
const SCENARIO_HERD_PREFIX: &str = "scenario_";
/// The lowest `penFedFraction` that reads as fully fed: the wire carries an `f32` that can sit an
/// ulp under 1.
const FULLY_FED: f32 = 0.999;
/// The most hay a turn a pen may publish as short and still read as fed by its grass: the grass
/// draw is fixed-point, so a fully fed pen can show a rounding crumb.
const HAY_SHORT_ROUNDING: f32 = 0.01;
/// The turns after load whose "too few herders" notice is the load's own (see `pen_trouble`).
const LOAD_LAG_TURNS: u64 = 1;
/// The bands of the file: the wards and the outlier.
const BAND_COUNT: usize = WARD_COUNT + 1;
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

/// **The frame a client would be sent**: the live world recaptured, encoded and decoded.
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

/// What the published frame says about the economy of every band: one line per fault.
fn economy_faults(frame: &WorldSnapshot, keeping_judged: bool) -> Vec<String> {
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
    faults.extend(pen_faults(frame, keeping_judged));
    faults
}

/// What the published frame says about the corrals: one line per fault. `keeping_judged` is false
/// on the load frame, where no turn has yet stamped what the keepers supplied, so a pen's
/// `upkeepShortfall` there is the whole bill rather than a failure.
fn pen_faults(frame: &WorldSnapshot, keeping_judged: bool) -> Vec<String> {
    let pens: Vec<_> = frame
        .herds
        .iter()
        .filter(|herd| herd.id.starts_with(SCENARIO_HERD_PREFIX))
        .collect();
    let mut faults = Vec::new();
    if pens.len() != PEN_COUNT {
        faults.push(format!("{} corrals published", pens.len()));
    }
    for herd in pens {
        let who = format!("{} ({})", herd.id, herd.species);
        if herd.owner.is_none() {
            faults.push(format!("{who}: not held by anyone"));
        }
        if herd.pen_fed_fraction < FULLY_FED {
            faults.push(format!(
                "{who}: fed {:.2}, pasture {:.2}, short {:.2} hay",
                herd.pen_fed_fraction, herd.pen_pasture_fraction, herd.pen_fodder_shortfall
            ));
        }
        if herd.pen_fodder_shortfall > HAY_SHORT_ROUNDING {
            faults.push(format!(
                "{who}: short {:.2} hay a turn",
                herd.pen_fodder_shortfall
            ));
        }
        if keeping_judged && herd.upkeep_shortfall > 0.0 {
            faults.push(format!(
                "{who}: keeping short by {:.3}",
                herd.upkeep_shortfall
            ));
        }
    }
    faults
}

/// The feed lines that say a corral is failing: under-herded (animals drifting off), starving and lost.
/// Collected by sequence number, so a line seen on two turns counts once. The first turn is not
/// judged for the under-herded notice: the load stamped no keepers yet, so the notice fires once
/// for every pen on it (inside the pen rung's grace, nothing sheds), and the published
/// `upkeepShortfall` is what judges the keeping from turn 1 on.
fn pen_trouble(app: &App, seen: &mut BTreeSet<u64>) {
    for entry in app.world.resource::<CommandEventLog>().iter() {
        let failing = match entry.kind {
            CommandEventKind::HerdUnderHerded => entry.tick > LOAD_LAG_TURNS,
            CommandEventKind::Corral => entry.detail.as_deref().is_some_and(|detail| {
                detail.contains("status=starving") || detail.contains("status=escaped")
            }),
            _ => false,
        };
        if failing {
            seen.insert(entry.seq);
        }
    }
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

fn check_economy(app: &mut App, turn: u32) {
    let frame = published(app);
    let faults = economy_faults(&frame, turn > 0);
    for band in &frame.populations {
        println!(
            "turn {turn}: {} idle {} income {:.1} need {:.1} larder {:.0}",
            band.name,
            band.idle_workers,
            band.food_income,
            band.food_need,
            band.stores.iter().map(|s| s.quantity).sum::<i64>() as f64 / 1e6,
        );
    }
    assert!(
        faults.is_empty(),
        "turn {turn}: the published economy is not working:\n{}",
        faults.join("\n")
    );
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
    check_economy(&mut app, 0);
    let mut pen_trouble_seen = BTreeSet::new();
    let mut formed_on = None;
    let mut wards: BTreeSet<BandId> = BTreeSet::new();
    let mut wards_at_formation = 0;
    let mut lowest = u32::MAX;
    for turn in 1..=TURNS {
        run_turn(&mut app);
        pen_trouble(&app, &mut pen_trouble_seen);
        if CHECKED_TURNS.contains(&turn) {
            check_economy(&mut app, turn);
        }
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
        "city playtest: formed on turn {formed_on}; ward people {wards_at_formation} at formation, {ward_people_end} at turn {TURNS}; all people {at_load} at load, {} at turn {TURNS}; starvation deaths {starved}; lowest ward head-count {lowest}",
        all_people(&mut app)
    );
    assert_eq!(starved, 0, "nobody starves");
    assert!(
        pen_trouble_seen.is_empty(),
        "{} feed lines say a corral is under-herded, starving or lost",
        pen_trouble_seen.len()
    );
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

/// The verb that declares a band's drying rack.
const RACK_VERB: &str = "rack";
/// The labor role of a band-improvement crew row.
const RACK_ROLE: &str = "band";
/// The band branch the rack stands on.
const RACK_BRANCH: &str = "camp_stores";
/// The rack row's Max: the player's count, above the rung's two builders.
const RACK_CREW_MAX: u32 = 2;
/// The rung a declared rack climbs to, as the wire names it.
const RACK_RUNG: &str = "camp_stores:drying_rack";

/// **A build the player queues gets its builders.** The file keeps every hand busy with standing
/// wood and stone orders; those orders are Low priority so a queued build (Normal) is crewed ahead
/// of them. At Normal they took every spare hand and no ward's drying rack ever got a builder.
#[test]
fn a_drying_rack_queued_in_every_band_is_crewed_on_the_next_turn() {
    let mut app = load();
    let mut query = app.world.query::<(&BandId, &PopulationCohort)>();
    let bands: Vec<(BandId, core_sim::FactionId)> = query
        .iter(&app.world)
        .map(|(id, cohort)| (*id, cohort.faction))
        .collect();
    assert_eq!(bands.len(), BAND_COUNT);
    for (band, faction) in &bands {
        // The player's order: a crew row on the rack's branch, then the build on it.
        let crew = core_sim::labor_commands::AssignLaborOrder {
            role: RACK_ROLE.to_string(),
            workers: RACK_CREW_MAX,
            target_x: None,
            target_y: None,
            fauna_id: None,
            species: Some(RACK_BRANCH.to_string()),
            floor: None,
            kit_id: None,
            take_species: Vec::new(),
            move_with_herd: false,
            leave_kill: false,
        };
        core_sim::labor_commands::apply_assign_labor(&mut app.world, *faction, Some(band.0), crew)
            .unwrap_or_else(|refusal| {
                panic!("band {}: the rack row is refused: {refusal}", band.0)
            });
        let request = core_sim::command_seam::BuildRungRequest {
            band_id: Some(band.0),
            verb: RACK_VERB.to_string(),
            target_x: None,
            target_y: None,
            herd_id: None,
            material: None,
            branch: None,
        };
        core_sim::command_seam::apply_build_rung(&mut app.world, *faction, &request)
            .unwrap_or_else(|refusal| panic!("band {}: the rack is refused: {refusal:?}", band.0));
    }
    run_turn(&mut app);
    let frame = published(&mut app);
    let mut faults = Vec::new();
    for band in &frame.populations {
        match band
            .band_improvements
            .iter()
            .find(|row| row.build_destination_rung == RACK_RUNG)
        {
            None => faults.push(format!("{}: no rack build on the frame", band.name)),
            Some(row) if row.builders_cap == 0 || row.builders_staffed < row.builders_cap => faults
                .push(format!(
                    "{}: rack builders {} of {}",
                    band.name, row.builders_staffed, row.builders_cap
                )),
            Some(_) => {}
        }
    }
    assert!(
        faults.is_empty(),
        "queued racks short of builders:\n{}",
        faults.join("\n")
    );
}

/// The turns the spoiling offer is given to appear in.
const SPOILING_OFFER_TURNS: u32 = 12;

/// **A busy, fed band whose meat rots is offered the drying rack.** No ward of the file has an idle
/// hand, a falling food order or a hand working for almost nothing, so before the fourth trigger no
/// chief ever proposed a build here, while the published `storageSaves` said a rack would save food.
/// The offer reads `trigger = "spoiling"` and names the rack.
#[test]
fn a_busy_band_whose_meat_rots_is_offered_a_drying_rack() {
    let mut app = load();
    let mut offered = None;
    for turn in 1..=SPOILING_OFFER_TURNS {
        run_turn(&mut app);
        let frame = published(&mut app);
        offered = frame.populations.iter().find_map(|band| {
            band.chief_proposals
                .iter()
                .find(|offer| offer.trigger == core_sim::chief_proposals::TRIGGER_SPOILING)
                .map(|offer| (turn, band.name.clone(), band.idle_workers, offer.clone()))
        });
        if offered.is_some() {
            break;
        }
    }
    let (turn, band, idle, offer) = offered.expect("a band is offered a storage build for its rot");
    println!("turn {turn}: {band} offered: {}", offer.text);
    assert_eq!(idle, 0, "the offer is not the idle-hands one");
    assert_eq!(offer.rung, RACK_RUNG, "the rack is what saves rotting meat");
    assert!(offer.food_saved > 0.0, "it states the food it saves");
    assert!(offer.text.starts_with("Food spoiling"), "{}", offer.text);
}
