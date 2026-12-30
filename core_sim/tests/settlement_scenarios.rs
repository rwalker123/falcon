//! **The two settlement playtest scenarios** (#176, `core_sim/scenarios/settlement_{town,city}_playtest.json`).
//!
//! Each file opens a tribe one build short of a stage (the file's `tribes` section founds it at
//! load), so a playtester watches the crossing instead of playing to it. Driven through the same
//! library path the server's `load_scenario` runs.

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext, ScenarioRefusal};
use core_sim::{
    build_test_app, run_turn, BandBench, BandEquipment, BandId, BranchId, CommandEventKind,
    CommandEventLog, EquipmentConfigHandle, LaborAllocation, PopulationCohort,
    SettlementStageConfigHandle, SettlementStages, StartingLoadout, TileImprovementRegistry,
    TribeRegistry,
};
use serde_json::{json, Value};
use std::collections::BTreeMap;

const TOWN: &str = include_str!("../scenarios/settlement_town_playtest.json");
const CITY: &str = include_str!("../scenarios/settlement_city_playtest.json");
/// The belief the town file stands on its home tile.
const TOWN_BELIEF: f32 = 12.0;
/// The most turns the town crossing may take after load.
const TOWN_CROSSING_CAP: u32 = 6;
/// The most turns the city crossing may take after load (the granary opens part built).
const CITY_CROSSING_CAP: u32 = 6;
/// The fewest turns a city must hold after it is reached (carry and appetite bound it).
const CITY_HOLDS_AT_LEAST: u32 = 30;
/// The beat the city stage fires, as the feed's gloss names it.
const CITY_BEAT_GLOSS: &str = "settlement.city_reached=";

fn try_load(text: &str) -> Result<App, Vec<ScenarioRefusal>> {
    let mut app = build_test_app();
    // The shipped equipment config, not `build_test_app`'s stocked fixture: the real game spawns a
    // band owning no gear, so what these files equip is what a playtester gets.
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(text, &ScenarioContext::from_world(&app.world))?;
    build_scenario_world(&mut app, &plan)?;
    Ok(app)
}

fn load(text: &str) -> App {
    try_load(text).unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
}

fn stage_id(app: &App, index: usize) -> String {
    app.world
        .resource::<SettlementStageConfigHandle>()
        .get()
        .stages[index]
        .id
        .clone()
}

/// The first tribe's stage id, if a tribe stands and has been resolved.
fn tribe_stage(app: &App) -> Option<String> {
    let resolved = app.world.resource::<SettlementStages>();
    app.world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .and_then(|tribe| resolved.of_tribe(tribe.id))
        .map(|index| stage_id(app, index))
}

fn members(app: &App) -> usize {
    app.world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .map_or(0, |tribe| tribe.members.len())
}

fn people(app: &mut App) -> u32 {
    let mut query = app.world.query::<&PopulationCohort>();
    query.iter(&app.world).map(|cohort| cohort.size).sum()
}

fn held_store(app: &App) -> Option<String> {
    let food_stores = BranchId::new("food_stores");
    app.world
        .resource::<TileImprovementRegistry>()
        .iter()
        .find(|improvement| improvement.branch == food_stores)
        .map(|improvement| improvement.held_rung().wire_key())
}

/// Run turns until the tribe's stage is `target`; the turns it took after the call, or `None` past
/// `cap`. A tribe must stand every turn (it is not dissolved by the load).
fn turns_until_tribe_is(app: &mut App, target: &str, cap: u32) -> Option<u32> {
    for turn in 1..=cap {
        run_turn(app);
        assert_eq!(
            app.world.resource::<TribeRegistry>().len(),
            1,
            "turn {turn}"
        );
        if tribe_stage(app).as_deref() == Some(target) {
            return Some(turn);
        }
    }
    None
}

#[test]
fn the_town_scenario_opens_a_village_tribe_and_becomes_a_town_when_the_pit_is_dug() {
    let mut app = load(TOWN);
    assert_eq!(members(&app), 3, "the tribe stands at load");
    assert_eq!(tribe_stage(&app).as_deref(), Some("village"));
    assert_eq!(held_store(&app), Some("food_stores:unstored".to_string()));
    // The `tiles[].belief` setter lands through the registry's one add seam.
    assert!(
        app.world
            .resource::<core_sim::BeliefRegistry>()
            .get(UVec2::new(13, 11))
            >= TOWN_BELIEF,
        "the file's belief stands on its tile"
    );
    let crossing = turns_until_tribe_is(&mut app, "town", TOWN_CROSSING_CAP)
        .expect("the tribe becomes a town within a few turns");
    assert_eq!(
        held_store(&app),
        Some("food_stores:storage_pit".to_string()),
        "it is the dug pit that makes the town"
    );
    println!("town crossing: turn {crossing} after load");
}

#[test]
fn the_city_scenario_opens_a_town_tribe_and_becomes_a_city_when_the_granary_is_built() {
    let mut app = load(CITY);
    assert_eq!(members(&app), 10, "the tribe stands at load");
    assert!(
        people(&mut app) >= 1_000,
        "the people already number a city"
    );
    assert_eq!(tribe_stage(&app).as_deref(), Some("town"));
    assert_eq!(
        held_store(&app),
        Some("food_stores:storage_pit".to_string())
    );

    let crossing = turns_until_tribe_is(&mut app, "city", CITY_CROSSING_CAP)
        .expect("the granary makes a city");
    assert_eq!(
        held_store(&app),
        Some("food_stores:granary".to_string()),
        "it is the finished granary that makes the city"
    );
    let log = app.world.resource::<CommandEventLog>();
    assert!(
        log.iter()
            .any(|entry| entry.kind == CommandEventKind::SettlementStageReached),
        "the stage-reached event is told"
    );
    assert!(
        log.iter().any(|entry| {
            entry.kind == CommandEventKind::NarrativeBeat
                && entry
                    .detail
                    .as_deref()
                    .is_some_and(|detail| detail.contains(CITY_BEAT_GLOSS))
        }),
        "the settlement.city_reached beat fires"
    );
    // The city holds: it keeps its people and its food for a good while after the crossing.
    for turn in 1..=CITY_HOLDS_AT_LEAST {
        run_turn(&mut app);
        assert_eq!(
            tribe_stage(&app).as_deref(),
            Some("city"),
            "still a city {turn} turns on"
        );
    }
    println!("city crossing: turn {crossing} after load, held {CITY_HOLDS_AT_LEAST}+ turns");
}

/// The town file with its `tribes` entry replaced.
fn town_with_tribes(tribes: Value) -> String {
    let mut file: Value = serde_json::from_str(TOWN).unwrap();
    file["factions"][0]["tribes"] = tribes;
    file.to_string()
}

fn refusal_paths(text: &str) -> Vec<String> {
    match try_load(text) {
        Ok(_) => Vec::new(),
        Err(refusals) => refusals.into_iter().map(|r| r.path).collect(),
    }
}

#[test]
fn a_tribe_the_game_could_never_form_is_refused_with_a_path() {
    let fewer = refusal_paths(&town_with_tribes(json!([{ "bands": ["home"] }])));
    assert!(
        fewer.contains(&"factions[0].tribes[0].bands".to_string()),
        "{fewer:?}"
    );

    let unknown = refusal_paths(&town_with_tribes(json!([{ "bands": ["home", "nobody"] }])));
    assert!(
        unknown.contains(&"factions[0].tribes[0].bands[1]".to_string()),
        "{unknown:?}"
    );

    let twice = refusal_paths(&town_with_tribes(json!([{ "bands": ["home", "home"] }])));
    assert!(
        twice.contains(&"factions[0].tribes[0].bands[1]".to_string()),
        "{twice:?}"
    );

    let two_tribes = refusal_paths(&town_with_tribes(
        json!([{ "bands": ["home", "east"] }, { "bands": ["east", "south"] }]),
    ));
    assert!(
        two_tribes.contains(&"factions[0].tribes[1].bands[0]".to_string()),
        "{two_tribes:?}"
    );

    // No chief among the members: two small bands added with no `leader` key are chiefless.
    let mut file: Value = serde_json::from_str(TOWN).unwrap();
    for (id, at) in [("stragglers_a", [13, 8]), ("stragglers_b", [10, 11])] {
        file["factions"][0]["bands"]
            .as_array_mut()
            .unwrap()
            .push(json!({
                "id": id, "at": at, "size": 40,
                "ages": { "children": 0.30, "working": 0.60, "elders": 0.10 },
                "founding_lines": 8, "larder": [{ "class": "dry", "amount": 150.0 }]
            }));
    }
    file["factions"][0]["tribes"] = json!([{ "bands": ["stragglers_a", "stragglers_b"] }]);
    let chiefless = refusal_paths(&file.to_string());
    assert!(
        chiefless.contains(&"factions[0].tribes[0]".to_string()),
        "{chiefless:?}"
    );
}

#[test]
fn a_loaded_tribe_survives_the_turns_and_a_member_is_a_band() {
    let mut app = load(TOWN);
    let mut query = app.world.query::<&BandId>();
    let bands = query.iter(&app.world).count();
    assert_eq!(bands, 3);
    for _ in 0..TOWN_CROSSING_CAP {
        run_turn(&mut app);
    }
    assert_eq!(members(&app), 3, "no member left the tribe");
}

fn city_with_progress(progress: Value) -> Vec<String> {
    let mut file: Value = serde_json::from_str(CITY).unwrap();
    file["factions"][0]["rungs"][1]["build_rung"]["progress"] = progress;
    refusal_paths(&file.to_string())
}

#[test]
fn a_builds_progress_is_refused_where_it_means_nothing() {
    let path = "factions[0].rungs[1].build_rung.progress".to_string();
    // Negative, and the whole rung's work (a finished rung is a held one).
    assert!(city_with_progress(json!(-1.0)).contains(&path));
    assert!(city_with_progress(json!(120.0)).contains(&path));
    assert!(city_with_progress(json!(119.0)).is_empty());
    // A verb that raises a patch is not a tile build.
    let mut file: Value = serde_json::from_str(CITY).unwrap();
    file["factions"][0]["rungs"][1]["build_rung"]["verb"] = json!("cultivate");
    file["factions"][0]["rungs"][1]["build_rung"]["progress"] = json!(5.0);
    assert!(refusal_paths(&file.to_string()).contains(&path));
}

/// Every Telling beat the feed holds, as `(label, gloss)`.
fn narrative_beats(app: &App) -> Vec<(String, String)> {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == CommandEventKind::NarrativeBeat)
        .map(|e| (e.label.clone(), e.detail.clone().unwrap_or_default()))
        .collect()
}

/// The game-opening lines: the walk-out beat (glossed by `turn.index`) and the guidance that ends on
/// the outfitting window.
fn opening_lines(app: &App) -> Vec<String> {
    narrative_beats(app)
        .into_iter()
        .filter(|(label, gloss)| {
            gloss.contains("turn.index=")
                || label.contains("choose what we carry")
                || label.contains("pick what we're taking")
        })
        .map(|(label, _)| label)
        .collect()
}

#[test]
fn a_settlement_scenario_opens_mid_game_with_no_outfitting_window_and_no_opening_beats() {
    for text in [TOWN, CITY] {
        let mut app = load(text);
        for _ in 0..3 {
            run_turn(&mut app);
        }
        assert_eq!(
            app.world.resource::<StartingLoadout>().open_count(),
            0,
            "no band holds an open outfitting window"
        );
        assert!(
            opening_lines(&app).is_empty(),
            "no game-opening beat: {:?}",
            opening_lines(&app)
        );
    }
}

#[test]
fn opening_true_keeps_the_window_and_the_opening_beats() {
    let mut file: Value = serde_json::from_str(TOWN).unwrap();
    file["opening"] = json!(true);
    let mut app = load(&file.to_string());
    assert!(
        app.world.resource::<StartingLoadout>().open_count() > 0,
        "the opening window stands at load"
    );
    run_turn(&mut app);
    assert!(
        !opening_lines(&app).is_empty(),
        "the opening beats tell as in a new game"
    );
}

/// Units of equipment every band holds after loading `file`.
fn held_units(file: &Value) -> u32 {
    let mut app = try_load(&file.to_string()).expect("loads");
    assert_eq!(
        app.world.resource::<StartingLoadout>().open_count(),
        0,
        "a mid-game file leaves no outfitting window open"
    );
    let mut query = app.world.query::<&BandEquipment>();
    query.iter(&app.world).map(|l| l.total_units()).sum()
}

#[test]
fn a_file_that_opens_mid_game_and_states_an_outfit_carries_exactly_that_outfit() {
    let mut file: Value = serde_json::from_str(TOWN).unwrap();
    file["opening"] = json!(false);
    let with_default = held_units(&file);
    file["factions"][0]["bands"][0]["outfit"] = json!({ "kits": {}, "materials": {} });
    let with_empty = held_units(&file);
    assert!(
        with_empty < with_default,
        "an empty stated outfit drops the profile's default gear: {with_empty} vs {with_default}"
    );
}

// ---- the settled stock each band opens with ----

/// What a band holds after load: unit counts per equipment item, and whole material units.
fn holdings(app: &mut App, band: u64) -> (BTreeMap<String, u32>, BTreeMap<String, u32>) {
    let mut query = app
        .world
        .query::<(&BandId, &BandEquipment, &PopulationCohort)>();
    let (_, equipment, cohort) = query
        .iter(&app.world)
        .find(|(id, _, _)| id.0 == band)
        .expect("the band is in the world");
    let items = equipment
        .batches()
        .map(|(item, batches)| (item.to_string(), batches.iter().map(|b| b.count).sum()))
        .collect();
    let materials = cohort
        .stores
        .materials()
        .map(|(material, _)| {
            (
                material.to_string(),
                cohort.stores.material_total(material).to_f32().round() as u32,
            )
        })
        .collect();
    (items, materials)
}

/// The items a kit on the roster is made of.
fn kit_uses(app: &App, kit: &str) -> Vec<String> {
    app.world
        .resource::<EquipmentConfigHandle>()
        .get()
        .kit_definition(kit)
        .expect("a kit on the roster")
        .uses
        .clone()
}

/// The stock the file states for `factions[0].bands[0]`: item -> units (kits expanded) and
/// material -> units.
fn stated_stock(app: &App, text: &str) -> (BTreeMap<String, u32>, BTreeMap<String, u32>) {
    let file: Value = serde_json::from_str(text).unwrap();
    let stock = &file["factions"][0]["bands"][0]["stock"];
    let mut items: BTreeMap<String, u32> = BTreeMap::new();
    for (kit, count) in stock["kits"].as_object().unwrap() {
        for item in kit_uses(app, kit) {
            *items.entry(item).or_default() += count.as_u64().unwrap() as u32;
        }
    }
    for (item, count) in stock["items"].as_object().unwrap() {
        *items.entry(item.clone()).or_default() += count.as_u64().unwrap() as u32;
    }
    let materials = stock["materials"]
        .as_object()
        .unwrap()
        .iter()
        .map(|(m, n)| (m.clone(), n.as_u64().unwrap() as u32))
        .collect();
    (items, materials)
}

fn without_stock(text: &str) -> String {
    let mut file: Value = serde_json::from_str(text).unwrap();
    for band in file["factions"][0]["bands"].as_array_mut().unwrap() {
        band.as_object_mut().unwrap().remove("stock");
    }
    file.to_string()
}

#[test]
fn a_bands_stock_lands_on_top_of_what_it_would_hold_without_it() {
    for text in [TOWN, CITY] {
        let mut with = load(text);
        let mut without = load(&without_stock(text));
        let (stated_items, stated_materials) = stated_stock(&with, text);
        let (items_with, materials_with) = holdings(&mut with, 1);
        let (items_without, materials_without) = holdings(&mut without, 1);
        for (item, units) in &stated_items {
            assert_eq!(
                items_with.get(item).copied().unwrap_or(0),
                items_without.get(item).copied().unwrap_or(0) + units,
                "{item}"
            );
        }
        for (material, units) in &stated_materials {
            assert_eq!(
                materials_with.get(material).copied().unwrap_or(0),
                materials_without.get(material).copied().unwrap_or(0) + units,
                "{material}"
            );
        }
        // Nothing the band would otherwise hold is lost to the stock.
        for (item, units) in &items_without {
            assert!(
                items_with.get(item).copied().unwrap_or(0) >= *units,
                "{item}"
            );
        }
    }
}

#[test]
fn every_band_opens_with_auto_craft_on_and_the_bench_tools_its_crafts_use() {
    for text in [TOWN, CITY] {
        let mut app = load(text);
        let mut query = app.world.query::<(&BandId, &BandBench)>();
        let bands: Vec<(u64, bool)> = query
            .iter(&app.world)
            .map(|(id, bench)| (id.0, bench.auto))
            .collect();
        assert!(!bands.is_empty());
        for (band, auto) in bands {
            assert!(auto, "band {band}: auto craft is on");
            let (items, _) = holdings(&mut app, band);
            for tool in ["loom", "tanning_frame", "bone_awl", "billet"] {
                assert!(
                    items.get(tool).copied().unwrap_or(0) >= 1,
                    "band {band}: {tool}"
                );
            }
        }
    }
}

/// **THE SHELF ARMS THE HEADS IT CAN, NEAREST ROW FIRST**: at load, the heads working a kit job carry as many of the
/// job's kit as the shelf holds units for, and a head is bare only once the shelf has none left to arm it with. So the
/// kitted heads of each job equal the lesser of what its kit rows' heads number and the heads the shelf's live units arm.
#[test]
fn the_shelf_arms_every_head_it_can_on_a_kit_job_at_load() {
    for text in [TOWN, CITY] {
        let mut app = load(text);
        let equipment = app.world.resource::<EquipmentConfigHandle>().get();
        let mut query = app
            .world
            .query::<(&BandId, &LaborAllocation, &BandEquipment)>();
        let mut kit_rows = 0;
        let mut kitted_heads = 0;
        for (id, labor, shelf) in query.iter(&app.world) {
            let mut jobs: BTreeMap<String, (u32, u32, Option<u32>)> = BTreeMap::new();
            for assignment in &labor.assignments {
                let kit = assignment
                    .kit
                    .clone()
                    .unwrap_or_else(|| equipment.default_kit(assignment.target.kit_job()));
                let armed_by_the_shelf = kit
                    .uses()
                    .filter_map(|item| {
                        let per_unit = equipment.item(item)?.workers_per_unit;
                        Some(shelf.live_units(item, &equipment) * per_unit)
                    })
                    .min();
                let Some(armed_by_the_shelf) = armed_by_the_shelf else {
                    continue;
                };
                kit_rows += 1;
                let entry = jobs
                    .entry(format!("{:?}", assignment.target.kit_job()))
                    .or_insert((0, 0, Some(armed_by_the_shelf)));
                entry.0 += assignment.staffing.kitted;
                entry.1 += assignment.staffing.kitted + assignment.staffing.bare;
            }
            for (job, (kitted, heads, armed_by_the_shelf)) in jobs {
                let armed_by_the_shelf = armed_by_the_shelf.unwrap_or(0);
                kitted_heads += kitted;
                assert_eq!(
                    kitted,
                    heads.min(armed_by_the_shelf),
                    "band {}: {job} has {kitted} kitted of {heads} heads with the shelf arming {armed_by_the_shelf}",
                    id.0
                );
            }
        }
        assert!(kit_rows > 0, "the bands work kit rows at load");
        assert!(
            kitted_heads > 0,
            "**LIVENESS**: some head is kitted at load"
        );
    }
}

#[test]
fn a_stock_is_valid_on_a_game_that_opens_like_a_new_one() {
    let mut file: Value = serde_json::from_str(TOWN).unwrap();
    file["opening"] = json!(true);
    let text = file.to_string();
    let mut app = load(&text);
    let (_, stated_materials) = stated_stock(&app, &text);
    let (_, materials) = holdings(&mut app, 1);
    for (material, units) in stated_materials {
        assert!(materials.get(&material).copied().unwrap_or(0) >= units);
    }
}

fn town_with_stock(stock: Value) -> String {
    let mut file: Value = serde_json::from_str(TOWN).unwrap();
    file["factions"][0]["bands"][0]["stock"] = stock;
    file.to_string()
}

#[test]
fn a_stock_naming_nothing_real_is_refused_with_a_path() {
    let paths = refusal_paths(&town_with_stock(json!({
        "kits": { "no_such_kit": 1, "none": 1 },
        "items": { "no_such_item": 1 },
        "materials": { "no_such_material": 1 },
    })));
    for path in [
        "factions[0].bands[0].stock.kits.no_such_kit",
        "factions[0].bands[0].stock.kits.none",
        "factions[0].bands[0].stock.items.no_such_item",
        "factions[0].bands[0].stock.materials.no_such_material",
    ] {
        assert!(paths.contains(&path.to_string()), "{path}: {paths:?}");
    }
}

#[test]
fn a_negative_or_repeated_stock_count_is_refused() {
    let Err(refusals) = try_load(&town_with_stock(json!({
        "kits": {}, "items": { "loom": -1 }, "materials": {},
    }))) else {
        panic!("a negative count must be refused");
    };
    assert!(
        refusals.iter().any(|r| r.reason.contains("line")),
        "{refusals:?}"
    );
    let repeated = town_with_stock(json!({ "kits": {}, "items": {}, "materials": {} }))
        .replace("\"items\":{}", "\"items\":{\"loom\":1,\"loom\":2}");
    assert!(try_load(&repeated).is_err());
}

const FORMING: &str = include_str!("../scenarios/tribe_forming_playtest.json");

/// The turn (turns run after load) the measured tribe forms: three kin chief bands a few tiles apart
/// bank about 5.7 points a turn per pair against the 100-point threshold.
const FORMING_TURN: u32 = 18;
/// The slack the pace is pinned with: formed by `FORMING_TURN + SLACK`, not before `FORMING_TURN - SLACK`.
const FORMING_SLACK: u32 = 3;
/// More storage offers than three bands can bring (a pit, a granary and a storehouse each).
const MOST_STORAGE_OFFERS: usize = 9;

/// The offer the tribe leader has on the book, if any.
fn tribe_offer(app: &App) -> Option<sim_schema::TribeProposalState> {
    app.world
        .resource::<core_sim::tribe_proposals::TribeProposalBook>()
        .tribes
        .values()
        .find_map(|state| state.current.clone())
}

#[test]
fn the_forming_scenario_opens_with_no_tribe_and_three_bands_become_one_that_offers_storage_then_a_monument(
) {
    let mut app = load(FORMING);
    assert_eq!(
        app.world.resource::<TribeRegistry>().len(),
        0,
        "no tribe at load"
    );
    let mut formed_on = None;
    for turn in 1..=FORMING_TURN + FORMING_SLACK {
        run_turn(&mut app);
        if formed_on.is_none() && app.world.resource::<TribeRegistry>().len() == 1 {
            formed_on = Some(turn);
            assert_eq!(members(&app), 3, "all three bands are members");
            // Storage is offered first (`leadership.md`): goods lie in the open until there is a store.
            // Each storage offer put off, the next kind on the list is the monument.
            let mut offered = tribe_offer(&app).expect("an offer the turn the tribe forms");
            assert_eq!(offered.kind, "storage", "storage comes first");
            let (faction, seat) = app
                .world
                .resource::<TribeRegistry>()
                .iter()
                .map(|tribe| (tribe.faction, *tribe.members.iter().next().unwrap()))
                .next()
                .unwrap();
            for _ in 0..MOST_STORAGE_OFFERS {
                if offered.kind != "storage" {
                    break;
                }
                core_sim::tribe_proposals::defer_tribe_proposal(
                    &mut app.world,
                    faction,
                    seat,
                    &offered.key,
                )
                .expect("the offer is put off");
                offered = tribe_offer(&app).expect("another offer follows");
            }
            assert_eq!(offered.kind, "monument", "the monument follows storage");
        }
        if turn < FORMING_TURN - FORMING_SLACK {
            assert_eq!(
                app.world.resource::<TribeRegistry>().len(),
                0,
                "no tribe on turn {turn}: the pairs are still banking"
            );
        }
    }
    let formed_on = formed_on.expect("the tribe forms within the measured window");
    println!("tribe formed on turn {formed_on} after load");
}
