//! **The made-materials playtest scenario** (#1115, `core_sim/scenarios/made_materials_playtest.json`)
//! and the two `stock` forms it is written in: a material as batches at stated readings, and an item
//! at a stated tier and wear. Driven through the library path the server's `load_scenario` runs.

use bevy::prelude::*;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext, ScenarioRefusal};
use core_sim::{
    build_test_app, run_turn, BandEquipment, BandId, EquipmentConfigHandle, PopulationCohort,
    StartingLoadout,
};
use serde_json::{json, Value};

const SCENARIO: &str = include_str!("../scenarios/made_materials_playtest.json");
/// A reading just past the top of the reading scale.
const READING_OVER_ONE: f64 = 1.5;
/// How far above a tier's durability a refused wear sits.
const WEAR_OVER_DURABILITY: f64 = 100.0;
/// Where the file's worn plain sled sits, as a share of the plain tier's durability (100).
const FILE_SLED_WEAR: f32 = 80.0;
/// Tolerance for comparing a reading read back from the store.
const READING_EPSILON: f32 = 1e-3;

fn try_load(text: &str) -> Result<App, Vec<ScenarioRefusal>> {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(text, &ScenarioContext::from_world(&app.world))?;
    build_scenario_world(&mut app, &plan)?;
    Ok(app)
}

fn load(text: &str) -> App {
    try_load(text).unwrap_or_else(|refusals| panic!("refused: {refusals:?}"))
}

fn file() -> Value {
    serde_json::from_str(SCENARIO).expect("the scenario is JSON")
}

fn stock_of(file: &mut Value) -> &mut Value {
    &mut file["factions"][0]["bands"][0]["stock"]
}

fn band(app: &mut App) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId, &PopulationCohort)>();
    query
        .iter(&app.world)
        .next()
        .map(|(entity, _, _)| entity)
        .expect("the band exists")
}

/// `(units, [(axis, reading)])` of every batch the band holds of a material, in band-key order.
fn batches(app: &App, entity: Entity, material: &str) -> Vec<(f32, Vec<(String, f32)>)> {
    let cohort = app.world.get::<PopulationCohort>(entity).expect("cohort");
    cohort
        .stores
        .material_batches(material)
        .map(|(_, batch)| {
            (
                batch.amount.to_f32(),
                batch
                    .characteristics
                    .iter()
                    .map(|(axis, reading)| (axis.clone(), *reading))
                    .collect(),
            )
        })
        .collect()
}

fn refusal_paths(text: &Value) -> Vec<String> {
    try_load(&text.to_string())
        .expect_err("the file is refused")
        .into_iter()
        .map(|refusal| refusal.path)
        .collect()
}

#[test]
fn the_playtest_opens_with_graded_batches_and_worn_gear() {
    let mut app = load(SCENARIO);
    let entity = band(&mut app);

    let hide = batches(&app, entity, "hide");
    assert_eq!(
        hide.len(),
        2,
        "good and poor hide are two batches: {hide:?}"
    );
    let totals: Vec<f32> = hide.iter().map(|(units, _)| *units).collect();
    assert_eq!(totals, vec![20.0, 20.0]);
    let fibre = batches(&app, entity, "fibre");
    assert_eq!(fibre.len(), 2);
    let wood = batches(&app, entity, "wood");
    assert_eq!(wood.len(), 1);
    assert!(wood[0]
        .1
        .iter()
        .all(|(_, reading)| (reading - 0.85).abs() < READING_EPSILON));

    let ledger = app.world.get::<BandEquipment>(entity).expect("ledger");
    let sled = ledger.batches_of("sled");
    assert!(
        sled.iter()
            .any(|b| b.tier == "plain" && (b.wear - FILE_SLED_WEAR).abs() < READING_EPSILON),
        "a plain sled worn to 80: {sled:?}"
    );
    assert!(ledger.batches_of("traps").iter().all(|b| b.wear > 0.0));
    assert!(
        ledger.batches_of("carpenters_bench").is_empty(),
        "the file holds no carpenter's bench"
    );
    assert!(!ledger.batches_of("loom").is_empty());
}

/// Plain sleds and traps the file states, at the file's wear.
const FILE_SLED_COUNT: u32 = 6;
const FILE_TRAP_COUNT: u32 = 3;

/// **The file opens mid-game with only its stated stock** (`opening: false`, empty `outfit`): no
/// outfitting window is left open, and the profile's fresh sleds and traps were never added.
#[test]
fn the_playtest_opens_mid_game_with_no_window_and_only_its_stated_gear() {
    let mut app = load(SCENARIO);
    assert_eq!(
        app.world.resource::<StartingLoadout>().open_count(),
        0,
        "no outfitting window is open after load"
    );
    let entity = band(&mut app);
    let ledger = app.world.get::<BandEquipment>(entity).expect("ledger");
    for (item, count) in [("sled", FILE_SLED_COUNT), ("traps", FILE_TRAP_COUNT)] {
        let batches = ledger.batches_of(item);
        assert_eq!(ledger.count_of(item), count, "{item}: {batches:?}");
        assert!(
            batches
                .iter()
                .all(|b| b.tier == "plain" && (b.wear - FILE_SLED_WEAR).abs() < READING_EPSILON),
            "{item} are the worn plain ones: {batches:?}"
        );
    }
}

#[test]
fn a_bare_number_still_deposits_at_the_opening_reading() {
    let mut app = load(SCENARIO);
    let entity = band(&mut app);
    let bone = batches(&app, entity, "bone");
    assert_eq!(bone.len(), 1);
    assert_eq!(bone[0].0, 12.0);
    assert!(bone[0].1.iter().all(
        |(_, reading)| (reading - core_sim::OPENING_MATERIAL_READING).abs() < READING_EPSILON
    ));
}

#[test]
fn an_axis_left_out_keeps_the_opening_reading() {
    let mut text = file();
    stock_of(&mut text)["materials"]["hide"] =
        json!([{ "units": 10, "readings": { "toughness": 0.9 } }]);
    let mut app = load(&text.to_string());
    let entity = band(&mut app);
    let hide = batches(&app, entity, "hide");
    let reading = |axis: &str| hide[0].1.iter().find(|(a, _)| a == axis).unwrap().1;
    assert!((reading("toughness") - 0.9).abs() < READING_EPSILON);
    assert!((reading("suppleness") - core_sim::OPENING_MATERIAL_READING).abs() < READING_EPSILON);
}

#[test]
fn batches_in_one_band_merge_as_a_crafted_one_does() {
    let mut text = file();
    stock_of(&mut text)["materials"]["hide"] = json!([
        { "units": 10, "readings": { "toughness": 0.6, "suppleness": 0.6 } },
        { "units": 10, "readings": { "toughness": 0.7, "suppleness": 0.7 } },
    ]);
    let mut app = load(&text.to_string());
    let entity = band(&mut app);
    let hide = batches(&app, entity, "hide");
    assert_eq!(hide.len(), 1, "both read `good`, so they are one batch");
    assert_eq!(hide[0].0, 20.0);
    assert!(hide[0]
        .1
        .iter()
        .all(|(_, r)| (r - 0.65).abs() < READING_EPSILON));
}

#[test]
fn a_worn_item_is_minted_at_its_tier_and_wear() {
    let mut text = file();
    stock_of(&mut text)["items"]["sled"] = json!({ "count": 3, "tier": "leather", "wear": 12.5 });
    let mut app = load(&text.to_string());
    let entity = band(&mut app);
    let ledger = app.world.get::<BandEquipment>(entity).expect("ledger");
    let sled = ledger.batches_of("sled");
    assert!(sled
        .iter()
        .any(|b| b.count == 3 && b.tier == "leather" && (b.wear - 12.5).abs() < READING_EPSILON));
}

#[test]
fn the_stock_forms_are_refused_with_path_style_messages() {
    let cases: [(&str, &str, Value); 7] = [
        (
            "materials.hide",
            "factions[0].bands[0].stock.materials.hide[0].readings.hue",
            json!([{ "units": 5, "readings": { "hue": 0.5 } }]),
        ),
        (
            "materials.hide",
            "factions[0].bands[0].stock.materials.hide[0].readings.toughness",
            json!([{ "units": 5, "readings": { "toughness": READING_OVER_ONE } }]),
        ),
        (
            "materials.hide",
            "factions[0].bands[0].stock.materials.hide[0].readings.toughness",
            json!([{ "units": 5, "readings": { "toughness": -0.1 } }]),
        ),
        (
            "materials.hide",
            "factions[0].bands[0].stock.materials.hide[0].units",
            json!([{ "units": 0, "readings": {} }]),
        ),
        (
            "items.sled",
            "factions[0].bands[0].stock.items.sled.tier",
            json!({ "count": 1, "tier": "gold", "wear": 0.0 }),
        ),
        (
            "items.sled",
            "factions[0].bands[0].stock.items.sled.wear",
            json!({ "count": 1, "tier": "plain", "wear": -1.0 }),
        ),
        (
            "items.sled",
            "factions[0].bands[0].stock.items.sled.wear",
            json!({ "count": 1, "tier": "plain", "wear": WEAR_OVER_DURABILITY }),
        ),
    ];
    for (key, expected, value) in cases {
        let mut text = file();
        let (section, id) = key.split_once('.').expect("section.id");
        stock_of(&mut text)[section][id] = value;
        let paths = refusal_paths(&text);
        assert!(
            paths.iter().any(|path| path == expected),
            "{key}: expected {expected} in {paths:?}"
        );
    }
}

/// The turns a probe lets the bench run so a handful of units are made.
const CRAFT_TURNS: u32 = 10;
/// What a bare hand can work a material to.
const HAND_CEILING: f32 = 0.6;

/// Load the file with its `stock` edited by `edit`, queue one `recipe` on the load frame and run the
/// bench, then return the readings (first axis) of every batch of `made` the band holds.
fn made_reading(edit: impl FnOnce(&mut Value), recipe: &str, made: &str) -> Vec<f32> {
    let mut text = file();
    edit(stock_of(&mut text));
    text["factions"][0]["bench"] = json!([
        { "bench_enqueue": { "band": "home", "recipe_id": recipe, "count": 1 } }
    ]);
    let mut app = load(&text.to_string());
    for _ in 0..CRAFT_TURNS {
        run_turn(&mut app);
    }
    let entity = band(&mut app);
    batches(&app, entity, made)
        .into_iter()
        .map(|(_, axes)| axes[0].1)
        .collect()
}

/// The ceiling the band's bench works `material` at, with the file's stock as edited.
fn ceiling_of(material: &str, edit: impl FnOnce(&mut Value)) -> f32 {
    let mut text = file();
    edit(stock_of(&mut text));
    let mut app = load(&text.to_string());
    let entity = band(&mut app);
    let materials = app
        .world
        .resource::<core_sim::MaterialsConfigHandle>()
        .get();
    let equipment = app.world.resource::<EquipmentConfigHandle>().get();
    let ledger = app.world.get::<BandEquipment>(entity).expect("ledger");
    core_sim::bench_tiers(material, &materials, &equipment, ledger).quality_ceiling
}

fn only(material: &str, units: u32, reading: f64, axes: [&str; 2]) -> Value {
    json!({ material: [{ "units": units, "readings": { axes[0]: reading, axes[1]: reading } }] })
}

/// How far a made reading may sit from the stocked one: the 6 hunters bank sheep hide into the same
/// band while the bench runs, which nudges the batch's average a little.
const DRIFT: f32 = 0.02;
/// The reading a poor lot stays under (the `poor` band ends at 0.3).
const POOR_BELOW: f32 = 0.3;
/// The hide lot a probe works.
const HIDE_LOT: u32 = 20;
/// Where the `excellent` band opens (`materials.json` `characteristic_bands`).
const EXCELLENT_FROM: f32 = 0.8;

fn close(got: &[f32], want: f32) -> bool {
    !got.is_empty() && got.iter().all(|r| (r - want).abs() < DRIFT)
}

/// Is every reading above what a bare hand can reach, by more than the drift?
fn above_the_hand(got: &[f32]) -> bool {
    !got.is_empty() && got.iter().all(|r| *r > HAND_CEILING + DRIFT)
}

#[test]
fn excellent_hide_makes_excellent_leather_and_poor_makes_poor() {
    let tan = ["toughness", "suppleness"];
    let good = made_reading(
        |stock| stock["materials"]["hide"] = only("hide", HIDE_LOT, 0.85, tan)["hide"].clone(),
        "leather",
        "leather",
    );
    assert!(above_the_hand(&good), "{good:?}");
    let poor = made_reading(
        |stock| stock["materials"]["hide"] = only("hide", 20, 0.2, tan)["hide"].clone(),
        "leather",
        "leather",
    );
    assert!(poor.iter().all(|r| *r < POOR_BELOW), "{poor:?}");
}

#[test]
fn the_frame_and_the_loom_lift_what_a_bare_hand_caps() {
    let tan = ["toughness", "suppleness"];
    let weave = ["fineness", "strength"];
    let hide = |stock: &mut Value| {
        stock["materials"]["hide"] = only("hide", HIDE_LOT, 0.85, tan)["hide"].clone();
    };
    let framed = made_reading(hide, "leather", "leather");
    assert!(above_the_hand(&framed), "framed {framed:?}");
    let by_hand = made_reading(
        |stock| {
            hide(stock);
            stock["items"]
                .as_object_mut()
                .unwrap()
                .remove("tanning_frame");
        },
        "leather",
        "leather",
    );
    assert!(close(&by_hand, HAND_CEILING), "by hand {by_hand:?}");

    let fibre = |stock: &mut Value| {
        stock["materials"]["fibre"] = only("fibre", 40, 0.85, weave)["fibre"].clone();
    };
    let looms = made_reading(fibre, "cordage", "cordage");
    assert!(above_the_hand(&looms), "loom {looms:?}");
    let by_hand = made_reading(
        |stock| {
            fibre(stock);
            stock["items"].as_object_mut().unwrap().remove("loom");
        },
        "cordage",
        "cordage",
    );
    assert!(close(&by_hand, HAND_CEILING), "by hand {by_hand:?}");
}

#[test]
fn timber_is_capped_at_good_until_a_carpenters_bench_is_made() {
    let timber = made_reading(|_| {}, "timber", "timber");
    assert!(close(&timber, HAND_CEILING), "no bench {timber:?}");
    let benched = made_reading(
        |stock| stock["items"]["carpenters_bench"] = json!(1),
        "timber",
        "timber",
    );
    assert!(
        benched.iter().any(|r| *r > HAND_CEILING + DRIFT),
        "benched {benched:?}"
    );
}

/// Every `(axis, reading)` of every batch of `hurdles` a wattle order leaves, with the stock edited.
fn wattle_readings(edit: impl FnOnce(&mut Value)) -> Vec<(String, f32)> {
    let mut text = file();
    edit(stock_of(&mut text));
    text["factions"][0]["bench"] = json!([
        { "bench_enqueue": { "band": "home", "recipe_id": "hurdles_wattle", "count": 1 } }
    ]);
    let mut app = load(&text.to_string());
    for _ in 0..CRAFT_TURNS {
        run_turn(&mut app);
    }
    let entity = band(&mut app);
    batches(&app, entity, "hurdles")
        .into_iter()
        .flat_map(|(_, axes)| axes)
        .map(|(axis, reading)| (axis.to_string(), reading))
        .collect()
}

/// **WATTLE COPIES ITS TIMBER'S QUALITY, CAPPED AT WHAT THE BENCH CAN WORK.** Good timber on a bare
/// hand reads the hand's ceiling; excellent timber on a carpenter's bench keeps its own reading
/// (stoutness from hardness, span from pliancy) under the bench ceiling.
#[test]
fn wattle_copies_its_timbers_readings_capped_by_the_bench() {
    let timber = |stock: &mut Value| {
        stock["materials"]["timber"] =
            only("timber", HIDE_LOT, 0.85, ["hardness", "pliancy"])["timber"].clone();
        stock["materials"]["cordage"] =
            only("cordage", HIDE_LOT, 0.85, ["fineness", "strength"])["cordage"].clone();
    };
    let by_hand = wattle_readings(timber);
    assert!(
        by_hand.iter().any(|(axis, _)| axis == "stoutness"),
        "LIVENESS: the order made wattle {by_hand:?}"
    );
    assert!(
        by_hand
            .iter()
            .all(|(_, reading)| (reading - HAND_CEILING).abs() < DRIFT),
        "a bare hand caps excellent timber's copy at its ceiling: {by_hand:?}"
    );
    let benched = wattle_readings(|stock| {
        timber(stock);
        stock["items"]["carpenters_bench"] = json!(1);
    });
    assert!(
        benched
            .iter()
            .all(|(_, reading)| (reading - 0.85).abs() < DRIFT),
        "a carpenter's bench lets the timber's own 0.85 through on both axes: {benched:?}"
    );
}

#[test]
fn the_carpenters_bench_is_makeable_from_the_file() {
    let text = file();
    let mut app = load(&text.to_string());
    let entity = band(&mut app);
    assert!(app
        .world
        .get::<BandEquipment>(entity)
        .expect("ledger")
        .batches_of("carpenters_bench")
        .is_empty());
    let mut text = file();
    text["factions"][0]["bench"] = json!([
        { "bench_enqueue": { "band": "home", "recipe_id": "carpenters_bench", "count": 1 } }
    ]);
    let mut app = load(&text.to_string());
    for _ in 0..CRAFT_TURNS {
        run_turn(&mut app);
    }
    let entity = band(&mut app);
    assert_eq!(
        app.world
            .get::<BandEquipment>(entity)
            .expect("ledger")
            .batches_of("carpenters_bench")
            .iter()
            .map(|b| b.count)
            .sum::<u32>(),
        1
    );
}

/// Durability of the leather sled and the corded traps against the plain tier's, as the note says.
#[test]
fn the_leather_tier_outlasts_the_plain_one() {
    let equipment = EquipmentConfigHandle::default().get();
    let life = |item: &str, tier: &str| {
        equipment
            .item(item)
            .and_then(|definition| definition.tier(tier))
            .map(|tier| tier.starting_durability)
            .expect("the tier exists")
    };
    assert_eq!(life("sled", "plain"), 100.0);
    assert_eq!(life("sled", "leather"), 140.0);
    assert_eq!(life("traps", "plain"), 100.0);
    assert_eq!(life("traps", "corded"), 140.0);
}

/// The most idle hands the opening may show on its first turns (the load frame's rounding crumb).
const MOST_IDLE_HANDS: u32 = 3;

/// **The file opens as a working economy; Make next offers the pen's hurdles, and the worn sleds are
/// either offered or already on the bench in enough units** (the chief orders the gear his jobs lack,
/// and Make next offers nothing that is being made). Reads the encoded, decoded frame a client would be sent, on the first turns.
#[test]
fn the_file_opens_busy_and_make_next_offers_the_worn_gear() {
    let mut app = load(SCENARIO);
    for turn in 1..=3 {
        run_turn(&mut app);
        core_sim::recapture_snapshot_in_place(&mut app.world);
        let snapshot = app
            .world
            .resource::<core_sim::SnapshotHistory>()
            .latest_entry()
            .expect("a snapshot was captured")
            .snapshot;
        let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
        let frame = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
        let band = &frame.populations[0];
        let suggested: Vec<&str> = band
            .craft_suggestions
            .iter()
            .map(|row| row.item_id.as_str())
            .collect();
        assert!(
            band.idle_workers <= MOST_IDLE_HANDS,
            "turn {turn}: {} idle",
            band.idle_workers
        );
        assert!(
            band.food_income >= band.food_need,
            "turn {turn}: income covers need"
        );
        assert!(
            suggested.contains(&"hurdles"),
            "turn {turn}: hurdles offered: {suggested:?}"
        );
        let still_to_make: u32 = band
            .bench
            .orders
            .iter()
            .filter(|order| order.recipe_id == "sled")
            .map(|order| order.count.saturating_sub(order.made))
            .sum();
        assert!(
            suggested.contains(&"sled") || still_to_make >= FILE_SLED_COUNT,
            "turn {turn}: sled offered {suggested:?} or ordered in full ({still_to_make} still to make)"
        );
    }
}

/// The file's 0.85 hide is excellent, and the frame's ceiling lets it through whole while a bare
/// hand does not: that is what makes the leather it makes excellent.
#[test]
fn the_frame_lets_the_excellent_hide_make_excellent_leather() {
    let frame = ceiling_of("hide", |_| {});
    assert!(frame >= 0.85, "framed ceiling {frame}");
    let by_hand = ceiling_of("hide", |stock| {
        stock["items"]
            .as_object_mut()
            .unwrap()
            .remove("tanning_frame");
    });
    assert_eq!(by_hand, HAND_CEILING);
    let hide_reading = file()["factions"][0]["bands"][0]["stock"]["materials"]["hide"][0]
        ["readings"]["toughness"]
        .as_f64()
        .unwrap() as f32;
    assert!(hide_reading >= EXCELLENT_FROM);
    assert!(hide_reading.min(frame) >= EXCELLENT_FROM);
    assert!(hide_reading.min(by_hand) < EXCELLENT_FROM);
}
