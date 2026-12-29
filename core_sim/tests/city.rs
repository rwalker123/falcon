//! **A city grows out of a tribe** (#865, `docs/plan_city_from_tribe.md`): forming over the linked
//! set, the tribe's split, the join clock, shared stores, decay, wards that stay put, the focuses and
//! the save round trip. Driven through the same library path the server's `load_scenario` runs, on
//! `core_sim/scenarios/settlement_city_playtest.json` (ten chiefed bands, a granary short of a city).

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::*;
use core_sim::army::{OrderOfBattle, UnitKind};
use core_sim::city::{city_focus, city_join, ward_stays_put_refusal, CityRegistry, WardFocus};
use core_sim::save::{decode_save, encode_save};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::tribe_names::{rename_tribe, TribeNameAllocator};
use core_sim::{
    build_test_app, run_turn, BandId, BandName, BranchId, CommandEventKind, CommandEventLog,
    EquipmentConfigHandle, FactionId, LaborAllocation, LeaderSpecialty, LeadershipConfigHandle,
    PopulationCohort, SettlementStages, TileImprovementRegistry, TribeId, TribeRegistry,
};
use serde_json::{json, Value};

const CITY: &str = include_str!("../scenarios/settlement_city_playtest.json");
/// The most turns the city may take to form after load (the granary opens part built).
const FORMING_CAP: u32 = 8;
/// The band the tests leave out of the tribe so it can join the city later.
const STRAGGLER: &str = "farsouthwest";
/// What each band's larder holds in the lean turns of the decay test: a few turns of meals.
const LEAN_LARDER: f32 = 60.0;
/// The most turns the two tribes may take to merge once the city has fallen.
const MERGE_CAP: u32 = 12;
/// A discovery id the scenario does not grant, so its ledger progress can still rise.
const UNPRACTISED_LESSON: u32 = 9_000;

fn load(text: &str) -> App {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(text, &ScenarioContext::from_world(&app.world))
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    build_scenario_world(&mut app, &plan)
        .unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));
    app
}

/// The city file with `STRAGGLER` left out of the tribe (a chiefed band standing by the city).
fn with_a_straggler() -> String {
    // (The straggler's belief anchor is set by `load_with_a_straggler`.)
    let mut file: Value = serde_json::from_str(CITY).unwrap();
    let bands = file["factions"][0]["tribes"][0]["bands"]
        .as_array_mut()
        .unwrap();
    bands.retain(|band| band != STRAGGLER);
    file.to_string()
}

/// A world with the straggler standing by the city on the city's gathering place (a band split off
/// a ward inherits its parent's anchor, which is what this stands in for).
fn load_with_a_straggler() -> App {
    let mut app = load(&with_a_straggler());
    let member = app
        .world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .and_then(|tribe| tribe.members.iter().next().copied())
        .expect("a member");
    let anchor = {
        let mut query = app.world.query::<(&BandId, &PopulationCohort)>();
        let found = query
            .iter(&app.world)
            .find(|(id, _)| **id == member)
            .and_then(|(_, cohort)| cohort.belief_anchor);
        found
    };
    let straggler = id_of(&mut app, STRAGGLER);
    let mut query = app.world.query::<(&BandId, &mut PopulationCohort)>();
    for (id, mut cohort) in query.iter_mut(&mut app.world) {
        if *id == straggler {
            cohort.belief_anchor = anchor;
        }
    }
    app
}

fn turns_until_a_city(app: &mut App, cap: u32) -> u32 {
    for turn in 1..=cap {
        run_turn(app);
        if !app.world.resource::<CityRegistry>().is_empty() {
            return turn;
        }
    }
    panic!("no city formed within {cap} turns");
}

fn id_of(app: &mut App, name: &str) -> BandId {
    // Scenario band ids are minted in file order: the file's index is the id offset.
    let file: Value = serde_json::from_str(CITY).unwrap();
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

fn count(app: &App, kind: CommandEventKind) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.kind == kind)
        .count()
}

fn granary(app: &App) -> (UVec2, BranchId) {
    let improvements = app.world.resource::<TileImprovementRegistry>();
    let store = improvements
        .iter()
        .find(|improvement| improvement.owner.is_some())
        .expect("an owned store");
    (store.tile, store.branch)
}

#[test]
fn a_city_forms_with_every_band_a_ward_and_the_tribe_leader_as_mayor() {
    let mut app = load(CITY);
    assert!(
        app.world.resource::<CityRegistry>().is_empty(),
        "no city at load"
    );
    let turn = turns_until_a_city(&mut app, FORMING_CAP);
    let registry = app.world.resource::<CityRegistry>();
    assert_eq!(registry.len(), 1);
    let city = registry.iter().next().unwrap();
    assert_eq!(
        city.wards.len(),
        10,
        "all ten bands are wards (turn {turn})"
    );
    let tribes = app.world.resource::<TribeRegistry>();
    let tribe = tribes.iter().next().expect("the tribe stands");
    assert_eq!(city.tribe, Some(tribe.id));
    assert_eq!(
        city.mayor.name, tribe.leader.name,
        "the mayor is the tribe's leader"
    );
    assert_eq!(city.seat, tribe.seat);
    assert_eq!(
        format!("{} tribe", city.name),
        tribe.name,
        "the city is named for its tribe"
    );
    let city_name = city.name.clone();
    assert!(
        app.world
            .query::<&BandName>()
            .iter(&app.world)
            .all(|band| band.0 != city_name),
        "{city_name} is a ward's name"
    );
    assert_eq!(count(&app, CommandEventKind::SettlementStageReached), 1);
    // It stays one line however long the city stands.
    for _ in 0..5 {
        run_turn(&mut app);
    }
    assert_eq!(count(&app, CommandEventKind::SettlementStageReached), 1);
    assert_eq!(app.world.resource::<CityRegistry>().len(), 1);
}

/// The six bands that stand together in the file, and the four that are moved away.
const NEAR: [&str; 6] = ["home", "east", "west", "south", "southeast", "southwest"];
const AWAY: [&str; 4] = ["fareast_south", "fareast", "farwest", "farsouthwest"];

/// The city file with the four `AWAY` bands moved onto land `gap` hexes from the near six (the
/// nearest of them exactly), and a trail laid between if `trail`. `None` when the map has no such
/// ground.
fn with_a_far_camp(trail: bool, gap: u32) -> Option<String> {
    let app = load(CITY);
    let width = app.world.resource::<core_sim::TileRegistry>().width;
    let file: Value = serde_json::from_str(CITY).unwrap();
    let at_of = |id: &str| -> UVec2 {
        let band = file["factions"][0]["bands"]
            .as_array()
            .unwrap()
            .iter()
            .find(|b| b["id"] == id)
            .unwrap();
        UVec2::new(
            band["at"][0].as_u64().unwrap() as u32,
            band["at"][1].as_u64().unwrap() as u32,
        )
    };
    let near: Vec<UVec2> = NEAR.iter().map(|id| at_of(id)).collect();
    let distance =
        |a: UVec2, b: UVec2| core_sim::grid_utils::hex_distance_wrapped(a, b, width, false);
    let mut app = app;
    let land: Vec<UVec2> = {
        let mut query = app.world.query::<&core_sim::Tile>();
        query
            .iter(&app.world)
            .filter(|tile| !tile.terrain_tags.contains(sim_runtime::TerrainTags::WATER))
            .map(|tile| tile.position)
            .collect()
    };
    let nearest = |tile: UVec2| near.iter().map(|n| distance(*n, tile)).min().unwrap();
    let t0 = land.iter().copied().find(|t| nearest(*t) == gap)?;
    let mut camp = vec![t0];
    for tile in &land {
        if camp.len() == AWAY.len() {
            break;
        }
        if !camp.contains(tile) && distance(*tile, t0) <= 2 && nearest(*tile) >= gap {
            camp.push(*tile);
        }
    }
    if camp.len() < AWAY.len() {
        return None;
    }
    let mut file = file;
    for band in file["factions"][0]["bands"].as_array_mut().unwrap() {
        if let Some(index) = AWAY.iter().position(|id| band["id"] == *id) {
            band["at"] = json!([camp[index].x, camp[index].y]);
        }
    }
    if trail {
        let from = *near.iter().min_by_key(|n| distance(**n, t0)).unwrap();
        let path = core_sim::routes::trace_path(
            from,
            t0,
            width,
            52,
            false,
            &core_sim::routes::RoadRegistry::default(),
        );
        file["factions"][0]["roads"] = json!(path
            .iter()
            .map(|tile| json!({ "at": [tile.x, tile.y], "rung": "trail" }))
            .collect::<Vec<_>>());
    }
    Some(file.to_string())
}

#[test]
fn the_city_row_counts_only_the_linked_bands_and_a_trail_to_the_far_band_forms_it() {
    // Six bands stand together (900 people) and four stand six hexes off (600): the tribe's total
    // meets the city row, no linked group does, so it reads a town and forms no city. A trail to the
    // far camp links all ten, and the city forms.
    let tribe_gap = 6;
    let Some(apart) = with_a_far_camp(false, tribe_gap) else {
        panic!("the map has no ground {tribe_gap} hexes from the camp");
    };
    let mut app = load(&apart);
    for _ in 0..FORMING_CAP {
        run_turn(&mut app);
    }
    assert!(
        app.world.resource::<CityRegistry>().is_empty(),
        "no linked group meets the row"
    );
    let tribe = app
        .world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .map(|t| t.id);
    if let Some(tribe) = tribe {
        let city = app
            .world
            .resource::<core_sim::SettlementStageConfigHandle>()
            .get()
            .city_index();
        let stage = app
            .world
            .resource::<SettlementStages>()
            .of_tribe(tribe)
            .expect("resolved");
        assert!(
            stage < city,
            "the tribe reads below the city row ({stage} < {city})"
        );
    }
    let linked = with_a_far_camp(true, tribe_gap).expect("the same ground");
    let mut app = load(&linked);
    turns_until_a_city(&mut app, FORMING_CAP);
    assert_eq!(
        app.world
            .resource::<CityRegistry>()
            .iter()
            .next()
            .unwrap()
            .wards
            .len(),
        10
    );
}

#[test]
fn forming_cuts_an_unlinked_camp_off_into_its_own_tribe_and_the_city_side_keeps_the_old_one() {
    // Seven bands stand together (1050 people: a city on their own) and three stand six hexes off.
    let Some(file) = with_a_far_camp(false, 6) else {
        panic!("the map has no ground 6 hexes from the camp");
    };
    let mut value: Value = serde_json::from_str(&file).unwrap();
    // Put the seventh band back with the camp so the near group is seven strong.
    let original: Value = serde_json::from_str(CITY).unwrap();
    let home_at = |id: &str| {
        original["factions"][0]["bands"]
            .as_array()
            .unwrap()
            .iter()
            .find(|b| b["id"] == id)
            .unwrap()["at"]
            .clone()
    };
    for band in value["factions"][0]["bands"].as_array_mut().unwrap() {
        if band["id"] == "fareast_south" {
            band["at"] = home_at("fareast_south");
        }
    }
    let mut app = load(&value.to_string());
    let tribe = app
        .world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .map(|t| (t.id, t.name.clone()))
        .unwrap();
    turns_until_a_city(&mut app, FORMING_CAP);
    for _ in 0..3 {
        run_turn(&mut app);
    }
    let tribes = app.world.resource::<TribeRegistry>();
    let kept = tribes
        .get(tribe.0)
        .expect("the city's side keeps the tribe's id");
    assert_eq!(kept.name, tribe.1, "and its name");
    assert!(kept.members.len() < 10, "the far camp was cut off");
    let city = app.world.resource::<CityRegistry>().iter().next().unwrap();
    assert_eq!(
        kept.members, city.wards,
        "the city and its tribe are the same bands"
    );
    let apart: Vec<_> = tribes.iter().filter(|t| t.id != tribe.0).collect();
    assert_eq!(
        apart.len(),
        1,
        "the far camp (two or more chiefed bands) forms its own tribe"
    );
    assert!(count(&app, CommandEventKind::TribeFormed) >= 2);
}

#[test]
fn a_band_that_stands_by_the_city_and_stays_put_is_offered_and_joins() {
    let mut app = load_with_a_straggler();
    turns_until_a_city(&mut app, FORMING_CAP);
    let band = id_of(&mut app, STRAGGLER);
    assert!(
        !app.world.resource::<CityRegistry>().is_ward(band),
        "left out at forming"
    );
    let config = app.world.resource::<LeadershipConfigHandle>().get();
    let (offer, auto) = (config.city_join_offer_turns, config.city_join_auto_turns);
    // It starts a clock the turn after the city forms and is offered after `offer` turns.
    let mut offered_at = None;
    let mut joined_at = None;
    for turn in 1..=(offer + auto + 3) {
        run_turn(&mut app);
        let registry = app.world.resource::<CityRegistry>();
        if registry.is_ward(band) {
            joined_at = Some(turn);
            break;
        }
        if offered_at.is_none() && registry.join_clock(band).is_some_and(|c| c.turns >= offer) {
            offered_at = Some(turn);
        }
    }
    let joined_at = joined_at.expect("the band joined on its own");
    assert!(offered_at.is_some(), "the offer opened before the join");
    assert!(joined_at >= offer + auto - 1, "joined at {joined_at}");
    assert_eq!(count(&app, CommandEventKind::WardJoined), 1);
    // It is a tribe member a turn later.
    run_turn(&mut app);
    run_turn(&mut app);
    assert!(app
        .world
        .resource::<TribeRegistry>()
        .tribe_of(band)
        .is_some());
}

#[test]
fn city_join_joins_at_once_and_only_on_an_offer() {
    let mut app = load_with_a_straggler();
    turns_until_a_city(&mut app, FORMING_CAP);
    let band = id_of(&mut app, STRAGGLER);
    let faction = app
        .world
        .resource::<CityRegistry>()
        .iter()
        .next()
        .unwrap()
        .faction;
    let offer = app
        .world
        .resource::<LeadershipConfigHandle>()
        .get()
        .city_join_offer_turns;
    let refused = city_join(&mut app.world, faction, band).expect_err("no offer yet");
    assert_eq!(refused.token, "no_join_offer");
    for _ in 0..offer {
        run_turn(&mut app);
    }
    let echo = city_join(&mut app.world, faction, band).expect("the offer is open");
    assert!(echo.contains("becomes a ward of"), "{echo}");
    assert!(app.world.resource::<CityRegistry>().is_ward(band));
}

#[test]
fn moving_or_following_a_herd_resets_the_clock() {
    let mut app = load_with_a_straggler();
    turns_until_a_city(&mut app, FORMING_CAP);
    let band = id_of(&mut app, STRAGGLER);
    for _ in 0..3 {
        run_turn(&mut app);
    }
    let before = app
        .world
        .resource::<CityRegistry>()
        .join_clock(band)
        .map(|clock| clock.turns)
        .expect("a clock is running");
    assert!(before >= 2, "the clock rose: {before}");
    // Taking up a migratory herd drops the clock and keeps the band out for good.
    let entity = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| **id == band)
            .map(|(e, _)| e)
            .unwrap()
    };
    app.world
        .get_mut::<LaborAllocation>(entity)
        .unwrap()
        .assignments
        .push(core_sim::LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: None,
            staffing: Default::default(),
            target: core_sim::LaborTarget::Hunt {
                fauna_id: "a_herd".to_string(),
                floor: 0.5,
                move_with_herd: true,
                leave_kill: false,
            },
            workers: 0,
            kit: None,
            priority: Default::default(),
        });
    // (Run the city pass alone: a whole turn would lapse a row naming a herd that does not exist.)
    app.world.run_system_once(core_sim::city::advance_cities);
    let registry = app.world.resource::<CityRegistry>();
    assert!(
        registry.join_clock(band).is_none(),
        "a band following a herd has no clock"
    );
    for _ in 0..12 {
        app.world.run_system_once(core_sim::city::advance_cities);
    }
    assert!(
        !app.world.resource::<CityRegistry>().is_ward(band),
        "and never joins"
    );
}

#[test]
fn a_ward_stays_put_and_a_lone_band_is_unaffected() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let ward = id_of(&mut app, "south");
    let refusal = ward_stays_put_refusal(&app.world, ward, "Greyfen").expect("a ward is refused");
    assert!(refusal.starts_with("Greyfen is a ward of "), "{refusal}");
    assert!(refusal.ends_with("a city does not move."), "{refusal}");
    assert!(ward_stays_put_refusal(&app.world, BandId(9_999), "Loner").is_none());
}

#[test]
fn a_ward_uses_a_stores_of_another_ward_and_reads_a_headcount_share() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let (tile, branch) = granary(&app);
    // 1200 units sit in the granary of its owner ward; the ten wards are equal in size.
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .get_mut(tile, branch)
        .unwrap()
        .contents
        .add("dry", core_sim::scalar_from_f32(1200.0));
    let south = id_of(&mut app, "south");
    let entity = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| **id == south)
            .map(|(e, _)| e)
            .unwrap()
    };
    let share = core_sim::fixed_store::reachable_food_in_world(&app.world, entity);
    let (owner_id, owner_reads) = {
        let owner = app
            .world
            .resource::<TileImprovementRegistry>()
            .get(tile, branch)
            .unwrap()
            .owner_band()
            .unwrap();
        let mut query = app.world.query::<(Entity, &BandId)>();
        let owner_entity = query
            .iter(&app.world)
            .find(|(_, id)| **id == owner)
            .map(|(e, _)| e)
            .unwrap();
        (
            owner,
            core_sim::fixed_store::reachable_food_in_world(&app.world, owner_entity),
        )
    };
    assert!(
        share > 0.0,
        "a ward with no store of its own reads the city's"
    );
    let total = app
        .world
        .resource::<TileImprovementRegistry>()
        .get(tile, branch)
        .unwrap()
        .contents
        .total()
        .to_f32();
    let city = app.world.resource::<CityRegistry>().iter().next().unwrap();
    assert!(
        (share - total * city.share_of(south) as f32).abs() < 0.5,
        "{share} of {total}"
    );
    // Wards eat from their own larders now (no per-capita pooling, L1 #1075), so their headcounts
    // drift apart; each still reads exactly its own headcount share of the granary.
    assert!(
        (owner_reads - total * city.share_of(owner_id) as f32).abs() < 0.5,
        "the owner ward reads its headcount share"
    );

    // Its meal draws from the granary: empty the larder, run the draw, and the meal ate stored food.
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
        cohort
            .stores
            .reset_food("dry", core_sim::scalar_from_f32(0.0));
    }
    app.world
        .run_system_once(core_sim::fixed_store::draw_from_stores);
    let cohort = app.world.get::<PopulationCohort>(entity).unwrap();
    assert!(
        cohort.last_food_from_store > 0.0,
        "it ate from the city's store"
    );

    // And a new arrival in its larder is deposited into a city store.
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
        cohort
            .stores
            .add_food("dry", core_sim::scalar_from_f32(20.0));
    }
    app.world
        .run_system_once(core_sim::fixed_store::deposit_into_stores);
    let cohort = app.world.get::<PopulationCohort>(entity).unwrap();
    assert!(
        cohort.last_food_into_store > 0.0,
        "it deposited into a city store"
    );
}

#[test]
fn a_city_stands_for_the_grace_then_falls_and_a_recovery_resets_the_clock_silently() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let grace = app
        .world
        .resource::<LeadershipConfigHandle>()
        .get()
        .city_decay_grace_turns;
    let tribe = app
        .world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .map(|t| t.id)
        .unwrap();
    let starve = |app: &mut App| {
        let (tile, branch) = granary(app);
        app.world
            .resource_mut::<TileImprovementRegistry>()
            .get_mut(tile, branch)
            .unwrap()
            .contents = Default::default();
        let mut query = app.world.query::<&mut PopulationCohort>();
        for mut cohort in query.iter_mut(&mut app.world) {
            // Fed, but far short of the city row's food: a famine would also cost it its people.
            cohort
                .stores
                .reset_food("dry", core_sim::scalar_from_f32(LEAN_LARDER));
        }
    };
    // A few failing turns, then the food is back: the clock resets and nothing is said.
    for _ in 0..3 {
        starve(&mut app);
        run_turn(&mut app);
    }
    let failing = app
        .world
        .resource::<CityRegistry>()
        .iter()
        .next()
        .map(|c| c.failing_turns);
    assert!(
        failing.is_some_and(|n| n >= 1),
        "the clock rises: {failing:?}"
    );
    assert!(count(&app, CommandEventKind::CityFell) == 0);
    {
        let mut query = app.world.query::<&mut PopulationCohort>();
        for mut cohort in query.iter_mut(&mut app.world) {
            cohort
                .stores
                .reset_food("dry", core_sim::scalar_from_f32(900.0));
        }
    }
    run_turn(&mut app);
    assert_eq!(
        app.world
            .resource::<CityRegistry>()
            .iter()
            .next()
            .map(|c| c.failing_turns),
        Some(0),
        "a recovery resets the clock"
    );
    assert_eq!(
        count(&app, CommandEventKind::SettlementStageReached),
        1,
        "and says nothing"
    );
    // Starved for the whole grace, the layer comes off; the tribe and its bands remain.
    for _ in 0..(grace + 1) {
        starve(&mut app);
        run_turn(&mut app);
    }
    assert!(
        app.world.resource::<CityRegistry>().is_empty(),
        "the city fell"
    );
    assert_eq!(count(&app, CommandEventKind::CityFell), 1);
    let tribes = app.world.resource::<TribeRegistry>();
    assert_eq!(
        tribes.get(tribe).map(|t| t.members.len()),
        Some(10),
        "the tribe remains whole"
    );
}

#[test]
fn focus_is_set_through_the_command_and_refused_for_a_band_that_is_no_ward() {
    let mut app = load_with_a_straggler();
    turns_until_a_city(&mut app, FORMING_CAP);
    let faction = app
        .world
        .resource::<CityRegistry>()
        .iter()
        .next()
        .unwrap()
        .faction;
    let south = id_of(&mut app, "south");
    let echo =
        city_focus(&mut app.world, faction, south, "learning").expect("a ward takes a focus");
    assert!(echo.contains("learning"), "{echo}");
    assert_eq!(
        app.world
            .resource::<CityRegistry>()
            .city_of(south)
            .unwrap()
            .focus_of(south),
        WardFocus::Learning
    );
    assert_eq!(
        city_focus(&mut app.world, faction, south, "sideways")
            .unwrap_err()
            .token,
        "unknown_focus"
    );
    let straggler = id_of(&mut app, STRAGGLER);
    assert_eq!(
        city_focus(&mut app.world, faction, straggler, "food")
            .unwrap_err()
            .token,
        "band_not_a_ward"
    );
}

#[test]
fn the_registry_and_its_clocks_round_trip_a_checkpoint() {
    let mut app = load_with_a_straggler();
    turns_until_a_city(&mut app, FORMING_CAP);
    for _ in 0..3 {
        run_turn(&mut app);
    }
    let before = app.world.resource::<CityRegistry>().clone();
    assert!(
        before.join_clock(id_of(&mut app, STRAGGLER)).is_some(),
        "a clock is running"
    );
    let state = core_sim::sim_state::capture_sim_state(&app.world);
    let bytes = serde_json::to_vec(&state.cities).expect("serializes");
    let back: CityRegistry = serde_json::from_slice(&bytes).expect("deserializes");
    assert_eq!(back, before);
}

/// `(band, take, draw, on hand)` of every food order on the frame the app last published.
fn wire_food_orders(app: &App) -> Vec<(u64, f32, f32, f32)> {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .last_snapshot()
        .expect("a snapshot was published");
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let section = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .population()
        .expect("the population section");
    let mut rows = Vec::new();
    for row in section.populations().expect("populations").iter() {
        for order in row.bandOrders().into_iter().flatten() {
            if order.kind() == Some("food") {
                rows.push((row.bandId(), order.take(), order.draw(), order.onHand()));
            }
        }
    }
    rows.sort_by_key(|row| row.0);
    rows
}

/// **A food-focus ward keeps its extra turns across a save.** `food_focus_turns` is read by the food
/// order's target (the labor pass's want, the wire's order line) BEFORE `advance_ward_focus`
/// restamps it, so a load that dropped it would read the first frame and the first labor pass 10
/// turns short. Liveness: the stamp is non-zero in the live world.
#[test]
fn a_food_focus_wards_extra_turns_survive_a_save_and_load() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let (faction, wards) = {
        let city = app.world.resource::<CityRegistry>().iter().next().unwrap();
        (city.faction, city.wards.clone())
    };
    let ward = wards
        .iter()
        .copied()
        .find(|band| {
            let entity = entity_of(&mut app, *band);
            app.world
                .get::<LaborAllocation>(entity)
                .is_some_and(|allocation| allocation.order_for("food").is_some())
        })
        .expect("a ward with a food order");
    city_focus(&mut app.world, faction, ward, "food").unwrap();
    run_turn(&mut app);

    let extra = app
        .world
        .resource::<LeadershipConfigHandle>()
        .get()
        .specialization_food_extra_turns;
    let target_of = |app: &mut App| {
        let entity = entity_of(app, ward);
        let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
        let order = allocation.order_for("food").unwrap();
        (
            allocation.food_focus_turns,
            core_sim::food_orders::order_target_turns("food", order, allocation),
        )
    };
    let live = target_of(&mut app);
    assert!(
        live.0 > 0 && live.0 == extra,
        "liveness: the focus ward carries {extra} extra turns: {live:?}"
    );
    let live_wire = wire_food_orders(&app);

    let blob = core_sim::save::encode_save(&app.world).expect("the world encodes");
    let (mut loaded, _) = core_sim::save::load_save(&blob).expect("the save loads");
    core_sim::publish_baseline_snapshot(&mut loaded.world);

    assert_eq!(
        target_of(&mut loaded),
        live,
        "the loaded ward must read the extra turns and the target the live one did"
    );
    assert_eq!(
        wire_food_orders(&loaded),
        live_wire,
        "the first frame after the load publishes the food orders the live frame did"
    );
}

/// The entity of a band.
fn entity_of(app: &mut App, band: BandId) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query
        .iter(&app.world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
        .expect("a band")
}

/// Stand `band` on `tile`.
fn stand_on(app: &mut App, band: BandId, tile: UVec2) {
    let entity = entity_of(app, band);
    let target = {
        let registry = app.world.resource::<core_sim::TileRegistry>();
        registry.index(tile.x, tile.y).expect("a tile")
    };
    app.world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .current_tile = target;
}

#[test]
fn moving_resets_the_clock_and_a_ward_cut_off_leaves_with_a_line() {
    let mut app = load_with_a_straggler();
    turns_until_a_city(&mut app, FORMING_CAP);
    let band = id_of(&mut app, STRAGGLER);
    for _ in 0..3 {
        run_turn(&mut app);
    }
    let was = app
        .world
        .resource::<CityRegistry>()
        .join_clock(band)
        .map(|c| c.turns)
        .unwrap();
    assert!(was >= 2);
    let here = {
        let entity = entity_of(&mut app, band);
        let tile = app
            .world
            .get::<PopulationCohort>(entity)
            .unwrap()
            .current_tile;
        app.world.get::<core_sim::Tile>(tile).unwrap().position
    };
    stand_on(&mut app, band, UVec2::new(here.x, here.y.saturating_sub(1)));
    app.world.run_system_once(core_sim::city::advance_cities);
    assert_eq!(
        app.world
            .resource::<CityRegistry>()
            .join_clock(band)
            .map(|c| c.turns),
        Some(1),
        "a move starts the clock again"
    );

    // A ward carried out of the link's reach is cut off from the city.
    let ward = id_of(&mut app, "farwest");
    assert!(app.world.resource::<CityRegistry>().is_ward(ward));
    stand_on(&mut app, ward, UVec2::new(2, 2));
    app.world.run_system_once(core_sim::city::advance_cities);
    assert!(!app.world.resource::<CityRegistry>().is_ward(ward));
    assert_eq!(count(&app, CommandEventKind::WardLeft), 1);
}

#[test]
fn each_focus_feeds_its_seam() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let faction = app
        .world
        .resource::<CityRegistry>()
        .iter()
        .next()
        .unwrap()
        .faction;
    let config = app.world.resource::<LeadershipConfigHandle>().get();
    // Three wards with spare hands (the focuses spend spare hands, so a ward with none shows nothing).
    let spare_of = |app: &mut App, band: BandId| {
        let entity = entity_of(app, band);
        core_sim::BandWorkforce::resolve(
            app.world.get::<PopulationCohort>(entity),
            app.world.get::<LaborAllocation>(entity),
            app.world.get::<core_sim::BandBench>(entity),
        )
        .idle()
    };
    let mut spare_wards = Vec::new();
    for name in [
        "east",
        "west",
        "south",
        "southeast",
        "southwest",
        "farwest",
        "fareast",
    ] {
        let band = id_of(&mut app, name);
        if spare_of(&mut app, band) > 0 {
            spare_wards.push(band);
        }
    }
    assert!(spare_wards.len() >= 3, "three wards have spare hands");
    let (food, belief, learner) = (spare_wards[0], spare_wards[1], spare_wards[2]);
    city_focus(&mut app.world, faction, food, "food").unwrap();
    city_focus(&mut app.world, faction, belief, "belief").unwrap();
    city_focus(&mut app.world, faction, learner, "learning").unwrap();

    // Food: the ward's order reads more turns; its neighbours do not.
    app.world
        .run_system_once(core_sim::city::advance_ward_focus);
    let (food_entity, other) = (entity_of(&mut app, food), entity_of(&mut app, belief));
    assert_eq!(
        app.world
            .get::<LaborAllocation>(food_entity)
            .unwrap()
            .food_focus_turns,
        config.specialization_food_extra_turns
    );
    assert_eq!(
        app.world
            .get::<LaborAllocation>(other)
            .unwrap()
            .food_focus_turns,
        0
    );

    // Belief: the rites add belief at the ward's gathering place by the curve.
    let belief_entity = entity_of(&mut app, belief);
    let (anchor, spare) = {
        let cohort = app.world.get::<PopulationCohort>(belief_entity).unwrap();
        let spare = core_sim::BandWorkforce::resolve(
            Some(cohort),
            app.world.get::<LaborAllocation>(belief_entity),
            app.world.get::<core_sim::BandBench>(belief_entity),
        )
        .idle();
        (cohort.belief_anchor.unwrap(), spare)
    };
    assert!(spare > 0, "the ward has spare hands");
    let before = app.world.resource::<core_sim::BeliefRegistry>().get(anchor);
    app.world
        .run_system_once(core_sim::city::advance_ward_focus);
    let rose = app.world.resource::<core_sim::BeliefRegistry>().get(anchor) - before;
    let expected = core_sim::city::rites_belief(
        config.rites_belief_per_worker,
        config.rites_half_saturation,
        spare,
    );
    assert!(
        rose >= expected - 1e-4,
        "belief rose by {rose}, the rites alone are {expected}"
    );

    // Learning: practice earned since the mark is taught on, and nothing is taught where none was earned.
    let lesson = UNPRACTISED_LESSON;
    app.world
        .run_system_once(core_sim::city::advance_ward_focus);
    let ledger = |app: &App| {
        app.world
            .resource::<core_sim::DiscoveryProgressLedger>()
            .get_progress(faction, lesson)
            .to_f32()
    };
    let base = ledger(&app);
    app.world
        .resource_mut::<core_sim::DiscoveryProgressLedger>()
        .add_progress(faction, lesson, core_sim::scalar_from_f32(0.1));
    app.world
        .run_system_once(core_sim::city::advance_ward_focus);
    let taught = ledger(&app) - base;
    assert!(
        taught > 0.1 + 1e-4,
        "the earned 0.1 was taught on: {taught}"
    );
    let settled = ledger(&app);
    app.world
        .run_system_once(core_sim::city::advance_ward_focus);
    assert!(
        (ledger(&app) - settled).abs() < 1e-6,
        "nothing is taught where nothing was practised"
    );
}

/// Bank `amount` of a material on a band.
fn bank(app: &mut App, entity: Entity, material: &str, amount: f32, axes: &[(&str, f32)]) {
    let materials = app
        .world
        .resource::<core_sim::MaterialsConfigHandle>()
        .get();
    let readings: std::collections::BTreeMap<String, f32> = axes
        .iter()
        .map(|(axis, value)| ((*axis).to_string(), *value))
        .collect();
    let key = materials
        .band_key(material, &readings)
        .expect("a shipped material");
    app.world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .stores
        .deposit_material(material, key, core_sim::scalar_from_f32(amount), &readings);
}

#[test]
fn a_crafts_ward_keeps_more_than_one_auto_order_queued_and_a_plain_ward_one() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let faction = app
        .world
        .resource::<CityRegistry>()
        .iter()
        .next()
        .unwrap()
        .faction;
    // A ward with no leader of its own (the seat keeps the city's), so no chief queues gear beside auto-craft.
    let ward = id_of(&mut app, "farwest");
    let entity = entity_of(&mut app, ward);
    app.world
        .get_mut::<core_sim::BandLeadership>(entity)
        .unwrap()
        .leader = None;
    // The ward holds no tools and its keepers' sites lack baskets AND clubs, with the materials for both banked.
    *app.world
        .get_mut::<core_sim::BandEquipment>(entity)
        .unwrap() = core_sim::BandEquipment::default();
    app.world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .stores
        .clear_materials();
    for (material, axes) in [
        ("hide", vec![("toughness", 0.6), ("suppleness", 0.5)]),
        ("fibre", vec![("fineness", 0.5), ("strength", 0.5)]),
        ("bone", vec![("density", 0.5), ("length", 0.5)]),
    ] {
        bank(&mut app, entity, material, 40.0, &axes);
    }
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(entity).unwrap();
        allocation.last_pool_toe.clear();
        allocation.last_keeping_issued =
            [("clubs", UVec2::new(2, 3)), ("baskets", UVec2::new(5, 6))]
                .iter()
                .map(|(item, site)| core_sim::KeepingIssue {
                    source: core_sim::BuildSource::Patch(*site),
                    item: (*item).to_string(),
                    units: 0.0,
                    required: 4.0,
                })
                .collect();
    }
    let spare = core_sim::BandWorkforce::resolve(
        app.world.get::<PopulationCohort>(entity),
        app.world.get::<LaborAllocation>(entity),
        app.world.get::<core_sim::BandBench>(entity),
    )
    .idle() as usize;
    let queued = |app: &mut App| {
        {
            let mut bench = app.world.get_mut::<core_sim::BandBench>(entity).unwrap();
            bench.orders.clear();
            bench.auto_skipped.clear();
            bench.auto = true;
        }
        core_sim::auto_craft::auto_craft_fill(&mut app.world, entity);
        app.world
            .get::<core_sim::BandBench>(entity)
            .unwrap()
            .orders
            .len()
    };
    assert!(spare > 2, "the ward has spare hands");
    let plain = queued(&mut app);
    assert_eq!(plain, 1, "a ward with no focus queues one order at a time");
    city_focus(&mut app.world, faction, ward, "crafts").unwrap();
    let focused = queued(&mut app);
    assert!(
        focused > 1,
        "a crafts ward keeps more than one queued: {focused}"
    );
    assert!(
        focused <= spare,
        "bounded by its spare hands: {focused} <= {spare}"
    );
}

/// Seven bands stand together (1050 people: a city on their own) and three stand six hexes off.
fn split_world() -> App {
    let Some(file) = with_a_far_camp(false, 6) else {
        panic!("the map has no ground 6 hexes from the camp");
    };
    let mut value: Value = serde_json::from_str(&file).unwrap();
    let original: Value = serde_json::from_str(CITY).unwrap();
    let home_at = |id: &str| {
        original["factions"][0]["bands"]
            .as_array()
            .unwrap()
            .iter()
            .find(|b| b["id"] == id)
            .unwrap()["at"]
            .clone()
    };
    for band in value["factions"][0]["bands"].as_array_mut().unwrap() {
        if band["id"] == "fareast_south" {
            band["at"] = home_at("fareast_south");
        }
    }
    load(&value.to_string())
}

#[test]
fn when_the_city_falls_the_cut_off_camp_and_the_old_tribe_merge_again() {
    let mut app = split_world();
    turns_until_a_city(&mut app, FORMING_CAP);
    for _ in 0..3 {
        run_turn(&mut app);
    }
    assert_eq!(
        app.world.resource::<TribeRegistry>().len(),
        2,
        "the split made two tribes"
    );
    let grace = app
        .world
        .resource::<LeadershipConfigHandle>()
        .get()
        .city_decay_grace_turns;
    // Lean larders, so the wards miss the city row's food until the grace runs out.
    let mut turns_to_fall = 0;
    while !app.world.resource::<CityRegistry>().is_empty() {
        let mut query = app.world.query::<&mut PopulationCohort>();
        for mut cohort in query.iter_mut(&mut app.world) {
            cohort
                .stores
                .reset_food("dry", core_sim::scalar_from_f32(LEAN_LARDER));
        }
        run_turn(&mut app);
        turns_to_fall += 1;
        assert!(turns_to_fall <= grace + 3, "the city did not fall");
    }
    // Once the cross pairs count again their banks are full (the cut-off kept them), so the two
    // tribes on one gathering place merge under the existing two-tribes rule.
    let mut merged_after = None;
    for turn in 1..=MERGE_CAP {
        run_turn(&mut app);
        if app.world.resource::<TribeRegistry>().len() == 1 {
            merged_after = Some(turn);
            break;
        }
    }
    let merged_after = merged_after.unwrap_or_else(|| {
        let tribes = app.world.resource::<TribeRegistry>();
        panic!(
            "no merge within {MERGE_CAP} turns of the fall: {:?}",
            tribes
                .iter()
                .map(|t| (t.id, t.members.len()))
                .collect::<Vec<_>>()
        )
    });
    println!("MERGED {merged_after} turns after the fall");
}

/// The faction's guard title, and its tribe's and city's names.
fn names_on_screen(app: &App) -> (String, String, String) {
    let guard = app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|unit| unit.kind == UnitKind::Guard)
        .expect("the guard")
        .title
        .clone();
    let tribe = app.world.resource::<TribeRegistry>().iter().next().unwrap();
    let city = app.world.resource::<CityRegistry>().iter().next().unwrap();
    (guard, tribe.name.clone(), city.name.clone())
}

#[test]
fn a_rename_moves_the_tribe_the_city_and_the_guard_and_survives_a_save() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    // The guard takes the city's title on the turn after the city forms.
    run_turn(&mut app);
    let (old_guard, old_tribe, old_city) = names_on_screen(&app);
    assert!(old_guard.starts_with(&old_city), "{old_guard}");
    let (faction, ward) = {
        let city = app.world.resource::<CityRegistry>().iter().next().unwrap();
        (city.faction, *city.wards.iter().next().unwrap())
    };
    let before = capture_sim_state(&app.world);

    let line = rename_tribe(&mut app.world, faction, ward, " Zebulon City ").unwrap();
    assert_eq!(
        line,
        format!("{old_city} City is now Zebulon City"),
        "a typed suffix is dropped"
    );
    let (guard, tribe, city) = names_on_screen(&app);
    assert_eq!(
        (tribe.as_str(), city.as_str()),
        ("Zebulon tribe", "Zebulon")
    );
    assert_eq!(guard, old_guard.replace(&old_city, "Zebulon"));
    run_turn(&mut app);
    assert_eq!(names_on_screen(&app), (guard.clone(), tribe, city));

    let (_, payload) = decode_save(&encode_save(&app.world).expect("saves")).expect("decodes");
    assert_eq!(payload.sim.tribes, *app.world.resource::<TribeRegistry>());
    assert_eq!(payload.sim.cities, *app.world.resource::<CityRegistry>());
    assert_eq!(
        payload.sim.tribe_names,
        *app.world.resource::<TribeNameAllocator>()
    );
    restore_sim_state(&mut app.world, &before);
    assert_eq!(names_on_screen(&app), (old_guard, old_tribe, old_city));
}

#[test]
fn a_rename_is_refused_in_plain_words() {
    let mut app = load_with_a_straggler();
    let straggler = id_of(&mut app, STRAGGLER);
    let tribe = app
        .world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .unwrap()
        .clone();
    let ward = tribe.seat;
    let faction = tribe.faction;
    let mut other = tribe.clone();
    other.id = TribeId(tribe.id.0 + 1);
    other.members.clear();
    other.name = "Quillon tribe".to_string();
    app.world.resource_mut::<TribeRegistry>().insert(other);
    let band_name = app
        .world
        .query::<&BandName>()
        .iter(&app.world)
        .next()
        .unwrap()
        .0
        .clone();
    let long = "a".repeat(
        app.world
            .resource::<LeadershipConfigHandle>()
            .get()
            .tribe_name_max_chars as usize
            + 1,
    );
    let mut refused = |faction: FactionId, band: BandId, name: &str| {
        rename_tribe(&mut app.world, faction, band, name)
            .expect_err("refused")
            .token
    };
    assert_eq!(refused(faction, ward, "  "), "empty_name");
    assert_eq!(refused(faction, ward, " City"), "empty_name");
    assert_eq!(refused(faction, ward, &long), "name_too_long");
    assert_eq!(refused(faction, ward, "quillon"), "name_taken");
    assert_eq!(refused(faction, ward, &band_name), "name_is_a_band");
    assert_eq!(
        refused(FactionId(faction.0 + 1), ward, "Zebulon"),
        "no_such_band"
    );
    assert_eq!(refused(faction, straggler, "Zebulon"), "band_not_in_tribe");
    assert_eq!(
        app.world
            .resource::<TribeRegistry>()
            .get(tribe.id)
            .unwrap()
            .name,
        tribe.name,
        "a refusal changes nothing"
    );
}

#[test]
fn a_scenario_names_its_tribe_and_the_city_keeps_that_name() {
    let mut file: Value = serde_json::from_str(CITY).unwrap();
    file["factions"][0]["tribes"][0]["name"] = json!("Zebulon");
    let mut app = load(&file.to_string());
    turns_until_a_city(&mut app, FORMING_CAP);
    let (_, tribe, city) = names_on_screen(&app);
    assert_eq!(
        (tribe.as_str(), city.as_str()),
        ("Zebulon tribe", "Zebulon")
    );
}

/// Every Religious and Education point parked on a ward for the city's tribe, or banked by the tribe.
fn tribe_points(app: &mut App, specialty: LeaderSpecialty) -> f64 {
    let mut bands = app.world.query::<&core_sim::BandLeadership>();
    let parked: f64 = bands
        .iter(&app.world)
        .filter_map(|band| band.pending_tribe_practice.get(&specialty))
        .sum();
    let tribe = app
        .world
        .resource::<TribeRegistry>()
        .iter()
        .next()
        .map_or(0.0, |tribe| tribe.practice_of(specialty));
    parked + tribe
}

/// **The hands a city puts on Learning and Belief earn for its tribe**: teaching by the lesson
/// progress the teachers added and by nothing where nothing was practised, rites only where the
/// ward's gathering place holds a standing monument.
#[test]
fn a_learning_ward_and_a_monuments_rites_earn_leader_points_for_the_tribe() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let faction = app
        .world
        .resource::<CityRegistry>()
        .iter()
        .next()
        .unwrap()
        .faction;
    let config = app.world.resource::<LeadershipConfigHandle>().get();
    let named: Vec<BandId> = ["east", "west", "south", "southeast", "southwest", "farwest"]
        .into_iter()
        .map(|name| id_of(&mut app, name))
        .collect();
    let spare: Vec<BandId> = named
        .into_iter()
        .filter(|band| {
            let entity = entity_of(&mut app, *band);
            core_sim::BandWorkforce::resolve(
                app.world.get::<PopulationCohort>(entity),
                app.world.get::<LaborAllocation>(entity),
                app.world.get::<core_sim::BandBench>(entity),
            )
            .idle()
                > 0
        })
        .collect();
    let (believer, learner) = (spare[0], spare[1]);
    city_focus(&mut app.world, faction, believer, "belief").unwrap();
    city_focus(&mut app.world, faction, learner, "learning").unwrap();
    let focus = |app: &mut App| {
        app.world
            .run_system_once(core_sim::city::advance_ward_focus)
    };
    focus(&mut app);

    let religious = tribe_points(&mut app, LeaderSpecialty::Religious);
    let education = tribe_points(&mut app, LeaderSpecialty::Education);
    focus(&mut app);
    assert_eq!(
        tribe_points(&mut app, LeaderSpecialty::Religious),
        religious,
        "rites with no monument earn nothing"
    );
    assert_eq!(
        tribe_points(&mut app, LeaderSpecialty::Education),
        education,
        "nothing practised, nothing taught"
    );

    let base = app
        .world
        .resource::<core_sim::DiscoveryProgressLedger>()
        .get_progress(faction, UNPRACTISED_LESSON)
        .to_f32();
    app.world
        .resource_mut::<core_sim::DiscoveryProgressLedger>()
        .add_progress(faction, UNPRACTISED_LESSON, core_sim::scalar_from_f32(0.1));
    focus(&mut app);
    let taught = app
        .world
        .resource::<core_sim::DiscoveryProgressLedger>()
        .get_progress(faction, UNPRACTISED_LESSON)
        .to_f32()
        - base
        - 0.1;
    let earned = tribe_points(&mut app, LeaderSpecialty::Education) - education;
    assert!(taught > 0.0);
    assert!(
        (earned - f64::from(taught) * config.practice_per_lesson_taught).abs() < 1e-3,
        "{earned} points for {taught} of a lesson"
    );

    // A monument at the believer's gathering place: its rites now earn.
    let entity = entity_of(&mut app, believer);
    let (anchor, idle) = {
        let cohort = app.world.get::<PopulationCohort>(entity).unwrap();
        let idle = core_sim::BandWorkforce::resolve(
            Some(cohort),
            app.world.get::<LaborAllocation>(entity),
            app.world.get::<core_sim::BandBench>(entity),
        )
        .idle();
        (cohort.belief_anchor.unwrap(), idle)
    };
    let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
    let branch = BranchId::new("belief");
    let (base, width) = core_sim::tile_rung_span("belief:monument".parse().unwrap(), &ladder);
    {
        let mut improvements = app.world.resource_mut::<TileImprovementRegistry>();
        improvements.place(anchor, branch, faction, &ladder);
        improvements
            .get_mut(anchor, branch)
            .unwrap()
            .set_position(base + width, &ladder);
    }
    focus(&mut app);
    let expected = f64::from(core_sim::city::rites_belief(
        config.rites_belief_per_worker,
        config.rites_half_saturation,
        idle,
    )) * config.practice_per_rites_belief;
    let earned = tribe_points(&mut app, LeaderSpecialty::Religious) - religious;
    assert!(expected > 0.0);
    assert!(
        (earned - expected).abs() < 1e-6,
        "{earned} against {expected}"
    );
}

/// **A ward's leader helps its rites and its teaching**: against the same ward unled, the rites add
/// `1 + help` as much and each teacher counts for `1 + help`.
#[test]
fn a_wards_leader_help_multiplies_its_rites_and_its_teachers() {
    const HELP: f64 = 0.5;
    let outcome = |help: f64| {
        let mut app = load(CITY);
        turns_until_a_city(&mut app, FORMING_CAP);
        let faction = app
            .world
            .resource::<CityRegistry>()
            .iter()
            .next()
            .unwrap()
            .faction;
        let named: Vec<BandId> = ["east", "west", "south", "southeast", "southwest", "farwest"]
            .into_iter()
            .map(|name| id_of(&mut app, name))
            .collect();
        let spare: Vec<BandId> = named
            .into_iter()
            .filter(|band| {
                let entity = entity_of(&mut app, *band);
                core_sim::BandWorkforce::resolve(
                    app.world.get::<PopulationCohort>(entity),
                    app.world.get::<LaborAllocation>(entity),
                    app.world.get::<core_sim::BandBench>(entity),
                )
                .idle()
                    > 0
            })
            .collect();
        let (believer, learner) = (spare[0], spare[1]);
        city_focus(&mut app.world, faction, believer, "belief").unwrap();
        city_focus(&mut app.world, faction, learner, "learning").unwrap();
        for (band, specialty) in [
            (believer, LeaderSpecialty::Religious),
            (learner, LeaderSpecialty::Education),
        ] {
            let entity = entity_of(&mut app, band);
            let mut leadership = app
                .world
                .get_mut::<core_sim::BandLeadership>(entity)
                .unwrap();
            leadership.work_help.clear();
            leadership.work_help.insert(
                specialty,
                core_sim::leader_work::WorkHelp {
                    from_band_leader: help,
                    from_tribe_leader: 0.0,
                },
            );
        }
        let focus = |app: &mut App| {
            app.world
                .run_system_once(core_sim::city::advance_ward_focus)
        };
        focus(&mut app);
        app.world
            .resource_mut::<core_sim::DiscoveryProgressLedger>()
            .add_progress(faction, UNPRACTISED_LESSON, core_sim::scalar_from_f32(0.1));
        let believer_entity = entity_of(&mut app, believer);
        let anchor = app
            .world
            .get::<PopulationCohort>(believer_entity)
            .unwrap()
            .belief_anchor
            .unwrap();
        let before = app.world.resource::<core_sim::BeliefRegistry>().get(anchor);
        focus(&mut app);
        let rose = app.world.resource::<core_sim::BeliefRegistry>().get(anchor) - before;
        let taught = app
            .world
            .resource::<core_sim::DiscoveryProgressLedger>()
            .get_progress(faction, UNPRACTISED_LESSON)
            .to_f32()
            - 0.1;
        (rose, taught)
    };
    let (plain_rites, plain_taught) = outcome(0.0);
    let (led_rites, led_taught) = outcome(HELP);
    assert!((led_rites - plain_rites * (1.0 + HELP as f32)).abs() < 1e-3);
    assert!((led_taught - plain_taught * (1.0 + HELP as f32)).abs() < 1e-5);
}

#[test]
fn the_mayor_follows_a_tribe_leader_who_dies_of_old_age() {
    let mut app = load(CITY);
    turns_until_a_city(&mut app, FORMING_CAP);
    let mayor = |app: &App| {
        let city = app.world.resource::<CityRegistry>().iter().next().unwrap();
        city.mayor.name.clone()
    };
    let tribe_leader = |app: &App| {
        let tribes = app.world.resource::<TribeRegistry>();
        let tribe = tribes.iter().next().unwrap();
        (tribe.leader.id, tribe.leader.name.clone())
    };
    let (old, old_name) = tribe_leader(&app);
    assert_eq!(mayor(&app), old_name);
    let now = app.world.resource::<core_sim::SimulationTick>().0;
    // Only the old die, so it is the tribe's leader who does.
    let handle = app
        .world
        .resource::<core_sim::LeadershipConfigHandle>()
        .get();
    app.world
        .insert_resource(core_sim::LeadershipConfigHandle::new(std::sync::Arc::new(
            core_sim::LeadershipConfig {
                leader_death_young: 0.0,
                leader_death_middle: 0.0,
                leader_death_old: 1.0,
                ..(*handle).clone()
            },
        )));
    app.world
        .resource_mut::<core_sim::LeaderRegistry>()
        .set_stages(old, now, None, Some(-1));
    run_turn(&mut app);
    run_turn(&mut app);
    let (next, next_name) = tribe_leader(&app);
    assert_ne!(next, old);
    assert_eq!(mayor(&app), next_name);
    core_sim::check_leader_agreement(&mut app.world).expect("the posts agree");
}
