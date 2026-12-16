//! **The built-in public scenarios** (`core_sim/scenarios/public/*.json`, built into the server by
//! `build.rs`). The guard: every shipped entry must pass pass 1, so a broken scenario cannot ship.
//! (Vacuous while the folder holds no scenarios.)

use core_sim::build_test_app;
use core_sim::scenario::{parse_scenario, public_scenarios, ScenarioContext};

#[test]
fn every_built_in_scenario_passes_pass_one() {
    let app = build_test_app();
    let ctx = ScenarioContext::from_world(&app.world);
    for (file_name, text) in public_scenarios() {
        if let Err(refusals) = parse_scenario(text, &ctx) {
            let lines: Vec<String> = refusals.iter().map(ToString::to_string).collect();
            panic!(
                "built-in scenario '{file_name}' is refused: {}",
                lines.join("; ")
            );
        }
    }
}
