//! **A scenario's `config` section** (`.claude/rules/core_sim/scenarios.md` -> "The `config` section"):
//! a sparse patch per `ConfigOverrideKind` that reaches the world the file builds and no other.

use bevy::prelude::*;
use core_sim::scenario::{
    build_scenario_world, export_scenario, parse_scenario, ScenarioContext, ScenarioRefusal,
};
use core_sim::{build_test_app, EquipmentConfigHandle, SettlementStageConfigHandle};
use serde_json::{json, Value};

const TOWN: &str = include_str!("../scenarios/settlement_town_playtest.json");
/// The shipped `pull_from_stage` the patches below move.
const SHIPPED_PULL_STAGE: &str = "village";
/// What the patched file sets it to.
const PATCHED_PULL_STAGE: &str = "camp";
/// The kind the tests patch.
const KIND: &str = "settlement_stage";

fn with_config(config: Value) -> String {
    let mut file: Value = serde_json::from_str(TOWN).unwrap();
    file["config"] = config;
    file.to_string()
}

/// The way a test builds a scenario world: pass 1 on a context app, then the candidate built whole
/// inside the scenario's config layer.
fn build(text: &str) -> Result<App, Vec<ScenarioRefusal>> {
    let context_app = build_test_app();
    let plan = parse_scenario(text, &ScenarioContext::from_world(&context_app.world))?;
    plan.with_config_layer(|| {
        let mut app = build_test_app();
        app.world.insert_resource(EquipmentConfigHandle::default());
        build_scenario_world(&mut app, &plan)?;
        Ok(app)
    })?
}

fn pull_stage(app: &App) -> String {
    app.world
        .resource::<SettlementStageConfigHandle>()
        .get()
        .pull_from_stage
        .clone()
}

fn patched() -> String {
    with_config(json!({ KIND: { "pull_from_stage": PATCHED_PULL_STAGE } }))
}

#[test]
fn a_settlement_stage_patch_reaches_the_world_the_file_builds() {
    let app = build(&patched()).expect("loads");
    assert_eq!(pull_stage(&app), PATCHED_PULL_STAGE);
}

#[test]
fn the_layer_does_not_leak_to_a_later_build_on_the_same_thread() {
    let _built = build(&patched()).expect("loads");
    let plain = build_test_app();
    assert_eq!(pull_stage(&plain), SHIPPED_PULL_STAGE);
}

#[test]
fn a_bad_kind_or_patch_is_refused_at_its_config_path_and_nothing_is_built() {
    let app = build_test_app();
    let ctx = ScenarioContext::from_world(&app.world);
    let paths = |config: Value| -> Vec<String> {
        parse_scenario(&with_config(config), &ctx)
            .expect_err("refused")
            .into_iter()
            .map(|refusal| refusal.path)
            .collect()
    };
    assert_eq!(
        paths(json!({ "no_such_kind": {} })),
        ["config.no_such_kind"]
    );
    assert_eq!(paths(json!({ KIND: 3 })), [format!("config.{KIND}")]);
    // A merge the kind's own parse refuses: `stages` must be a list.
    assert_eq!(
        paths(json!({ KIND: { "stages": "x" } })),
        [format!("config.{KIND}")]
    );
    // Every fault is listed in one load.
    assert_eq!(
        paths(json!({ "no_such_kind": {}, KIND: 3 })),
        ["config.no_such_kind".to_string(), format!("config.{KIND}")]
    );
}

#[test]
fn a_world_built_outside_the_layer_is_refused_rather_than_run_on_the_wrong_config() {
    let mut app = build_test_app();
    let plan =
        parse_scenario(&patched(), &ScenarioContext::from_world(&app.world)).expect("pass 1");
    let refusals = build_scenario_world(&mut app, &plan).expect_err("refused");
    assert_eq!(refusals[0].path, "config");
}

#[test]
fn the_export_writes_the_patches_back_and_a_plain_world_writes_none() {
    let mut app = build(&patched()).expect("loads");
    let exported = export_scenario(&mut app.world, "round_trip").file;
    assert_eq!(
        Value::Object(exported.config.into_iter().collect()),
        json!({ KIND: { "pull_from_stage": PATCHED_PULL_STAGE } })
    );
    let mut plain = build(TOWN).expect("loads");
    assert!(export_scenario(&mut plain.world, "plain")
        .file
        .config
        .is_empty());
}

/// A `city_stage` naming no row would let no city ever form, so the kind's own parse refuses it.
#[test]
fn a_city_stage_naming_no_stage_is_refused_at_its_config_path() {
    let app = build_test_app();
    let ctx = ScenarioContext::from_world(&app.world);
    let refusals = parse_scenario(
        &with_config(json!({ KIND: { "city_stage": "citty" } })),
        &ctx,
    )
    .expect_err("a city_stage naming no stage is refused in pass 1");
    let paths: Vec<String> = refusals.into_iter().map(|refusal| refusal.path).collect();
    assert_eq!(paths, [format!("config.{KIND}")]);
}
