//! **A staged `movement` tuning override reaches the resource the travel grounds are built from.**
//!
//! Its own test binary: the override registry is process-global, so staging one must not leak into
//! any other test's world.

use core_sim::{
    build_test_app, config_override::clear_config_overrides,
    config_override::install_config_override, MovementConfigHandle,
};
use sim_runtime::commands::ConfigOverrideKind;

#[test]
fn a_staged_movement_override_changes_the_paces_of_a_new_world() {
    let scratch = std::env::temp_dir().join("movement_override_takes_effect");
    for patch in [
        r#"{"pace":{"on_foot":0}}"#,
        r#"{"modes":{"foot":{"closed_tags":["MUD"]}}}"#,
    ] {
        let refused = install_config_override(ConfigOverrideKind::Movement, patch, &scratch);
        assert!(refused.is_err(), "validate rejects {patch}");
    }
    install_config_override(
        ConfigOverrideKind::Movement,
        r#"{"pace":{"on_foot":3.0},"unseen_cost":2.0}"#,
        &scratch,
    )
    .expect("a valid movement patch installs");

    let mut app = build_test_app();
    app.update();
    clear_config_overrides();

    let movement = app.world.resource::<MovementConfigHandle>().get();
    assert_eq!(movement.pace.on_foot, 3000);
    assert_eq!(movement.pace.scouts, 2000);
    assert_eq!(movement.unseen_cost, 2000);
}
