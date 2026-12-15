//! **THE FULL SNAPSHOT FRAME'S SIZE** (#1015): the frame a client is sent on join, resync, load or
//! rollback, for the `war_city_playtest` world (80×52). A full frame that grows past the socket's
//! write timeout drops the client (#1012), so its size is held under a ceiling here.
//!
//! The encoder writes every repeated string ONCE per frame (`FbBuilder::shared_string` in
//! `sim_schema/src/codec/mod.rs`): a forage patch's composition names the same plants, roles and
//! rung keys thousands of times, and before that the frame was 3.5 MB, 64% of it forage patches.

mod common;

use common::war_playtest::load_world;

const FILE: &str = include_str!("../scenarios/war_city_playtest.json");
/// The most bytes the war_city_playtest full frame may encode to. Measured 2,561,176 with each
/// string written once (3,527,320 before); the ~9% headroom absorbs ordinary schema growth, not a
/// return of per-occurrence strings, which would put it back near 3.5 MB.
const MAX_FULL_FRAME_BYTES: usize = 2_800_000;

#[test]
fn the_war_city_full_frame_stays_under_its_ceiling_and_decodes_whole() {
    let mut app = load_world(FILE);
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());

    let mut without_patches = snapshot.as_ref().clone();
    without_patches.forage_patches.clear();
    let patch_bytes = bytes.len() - sim_schema::encode_snapshot_flatbuffer(&without_patches).len();
    eprintln!(
        "full frame {} bytes, forage patches {} bytes ({} rows)",
        bytes.len(),
        patch_bytes,
        snapshot.forage_patches.len()
    );

    assert!(
        bytes.len() <= MAX_FULL_FRAME_BYTES,
        "the full frame is {} bytes, over the {MAX_FULL_FRAME_BYTES} ceiling",
        bytes.len()
    );
    // A shared string is an ordinary offset, so what the frame decodes to encodes back to the same
    // bytes: an offset handed to the wrong string would decode as that string and re-encode
    // differently. (The decoded struct is not compared to the captured one: a few capture-only
    // fields, the culture layers' thresholds among them, never ride the wire.)
    let decoded = sim_schema::decode_snapshot_flatbuffer(&bytes).expect("a valid frame");
    assert!(
        sim_schema::encode_snapshot_flatbuffer(&decoded) == bytes,
        "the decoded frame re-encodes to different bytes"
    );
}
