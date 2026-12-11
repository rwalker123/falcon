//! **A restored world publishes the books the world it restored did** (#712).
//!
//! `FactionBooks` is rebuilt every turn by `balance_supply_networks`, but the capture publishes it
//! (`SedentarizationState.booksKept / booksRoom / booksGranaries / booksRoutes /
//! booksMiscountShare`) and a save load publishes its first frame with no turn in between. Filed as
//! derived, a world over its books loaded reading all zeros until a turn ran. So `readings` and
//! `on_books` ride `SimState`.
//!
//! **A dead field cannot diverge**: every comparison is paired with a liveness assertion that the
//! people really is over its books, because a world with empty books round-trips "no books" to
//! "no books" and would pass with the resource dropped entirely.

use bevy::prelude::*;

use core_sim::save::{encode_save, load_save};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{
    build_test_app, publish_baseline_snapshot, run_turn, FactionBooks, FactionId, SnapshotHistory,
};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const WRITING_BOOKS_PLAYTEST: &str = include_str!("../scenarios/writing_books_playtest.json");

/// The people the playtest scenario is written for.
const HOME: FactionId = FactionId(0);

/// `(kept, room, granaries, routes, miscount share)` as the encoded envelope publishes them.
type WireBooks = (u32, u32, u32, u32, f32);

/// The playtest world after one turn: over its books (kept 7 against a room of 3).
fn a_world_over_its_books() -> App {
    let mut app = build_test_app();
    let plan = parse_scenario(
        WRITING_BOOKS_PLAYTEST,
        &ScenarioContext::from_world(&app.world),
    )
    .expect("the writing playtest parses");
    build_scenario_world(&mut app, &plan).expect("the writing playtest builds");
    run_turn(&mut app);
    app
}

fn wire_books(app: &App) -> WireBooks {
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .last_snapshot()
        .expect("a snapshot was published");
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope =
        fb::root_as_envelope(bytes.as_ref()).expect("the snapshot encodes to a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("the envelope carries a full snapshot")
        .subsistence()
        .and_then(|section| section.sedentarization())
        .expect("the sedentarization rows are published")
        .iter()
        .find(|row| row.faction() == HOME.0)
        .expect("the home people's row");
    (
        row.booksKept(),
        row.booksRoom(),
        row.booksGranaries(),
        row.booksRoutes(),
        row.booksMiscountShare(),
    )
}

/// **The in-process checkpoint** — what a rollback restores from.
#[test]
fn a_checkpoint_round_trip_keeps_the_books() {
    let mut app = a_world_over_its_books();
    let before = app.world.resource::<FactionBooks>().clone();
    assert!(
        before.reading(HOME).over_room(),
        "liveness: the fixture must be over its books: {:?}",
        before.reading(HOME)
    );

    let state = capture_sim_state(&app.world);
    app.world.insert_resource(FactionBooks::default());
    restore_sim_state(&mut app.world, &state);

    assert_eq!(
        app.world.resource::<FactionBooks>(),
        &before,
        "a restored world must read the books the captured one did"
    );
}

/// **The save load, at the published level.** The loaded world's first frame, published with no turn
/// in between, carries the books the live world's frame at the same tick did.
#[test]
fn a_loaded_world_publishes_the_books_the_live_one_did() {
    let original = a_world_over_its_books();
    let live = wire_books(&original);
    assert!(
        live.0 > live.1 && live.0 > 0 && live.4 > 0.0,
        "liveness: the live frame must publish books over their room: {live:?}"
    );

    let blob = encode_save(&original.world).expect("the world encodes");
    let (mut loaded, _) = load_save(&blob).expect("the save loads");
    publish_baseline_snapshot(&mut loaded.world);

    assert_eq!(
        wire_books(&loaded),
        live,
        "the loaded world's first frame must publish the books the live world did"
    );
}
