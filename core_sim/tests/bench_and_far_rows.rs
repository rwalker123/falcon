//! **The bench stands at camp, so its crafters are dealt before any work site** (`.claude/rules/core_sim/work-party.md`
//! -> "Closest site first, each fully funded"; `crafting.md` -> "Staffing - orders join the deal like builds").
//!
//! The town scenario's Duskmere has 79 idle hands and good ground only far to the south. On turn 2 the
//! chief listed far forage rows and auto-craft queued a `baskets` order. The bench is distance 0, so it is
//! funded to its crew cap before any far patch gets a hand; the far parties take what the bench leaves.
//! Every assertion reads the encoded and decoded frame, the artifact a client receives.

use bevy::prelude::App;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{build_test_app, run_turn, BandId, EquipmentConfigHandle, FactionId};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
/// The band whose only good ground is far south of its camp.
const DUSKMERE: &str = "Duskmere";
/// The player's faction in the scenario.
const PLAYER: u32 = 0;
/// How far the band's local range reaches in the far-rows case (the chief only picks sites inside it).
const A_RANGE_THAT_REACHES_THE_FAR_ROWS: u32 = 12;
/// The turns the scenario is run for.
const TURNS: u32 = 6;

fn frame_of(app: &mut App) -> sim_schema::WorldSnapshot {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("frame")
}

/// Every band's published cohort after each of the scenario's turns, every chief proposal approved
/// at the head of the turn (as a player who clicks every proposal would).
fn run_town(local_range: Option<u32>) -> Vec<Vec<sim_schema::PopulationCohortState>> {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    if let Some(range) = local_range {
        let mut handle = app
            .world
            .resource_mut::<core_sim::SupplyNetworkConfigHandle>();
        let mut config = (*handle.0).clone();
        config.reach_tiles = range;
        config.reach_tiles_with_messengers = range;
        config.reach_tiles_in_tribe = range;
        handle.0 = std::sync::Arc::new(config);
    }
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    let mut turns = Vec::new();
    for _ in 1..=TURNS {
        let frame = frame_of(&mut app);
        for cohort in frame
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER && !c.is_expedition)
        {
            if !cohort.chief_proposals.is_empty() {
                // An earlier band's approval this turn can leave a later band's offer stale ("no longer possible"):
                // the shipped path refuses it and the click does nothing. Any other refusal is a defect.
                if let Err(reason) = core_sim::chief_proposals::approve_proposal(
                    &mut app.world,
                    FactionId(PLAYER),
                    BandId(cohort.band_id),
                ) {
                    assert!(
                        reason.contains("no longer possible"),
                        "the shipped approval refused band {}: {reason}",
                        cohort.band_id
                    );
                }
            }
        }
        run_turn(&mut app);
        let frame = frame_of(&mut app);
        turns.push(
            frame
                .populations
                .into_iter()
                .filter(|c| c.faction == PLAYER && !c.is_expedition)
                .collect(),
        );
    }
    turns
}

fn duskmere(turn: &[sim_schema::PopulationCohortState]) -> &sim_schema::PopulationCohortState {
    turn.iter()
        .find(|c| c.name == DUSKMERE)
        .expect("the scenario has Duskmere")
}

/// **A BENCH ORDER AT CAMP IS CREWED IN FULL BEFORE ANY WORK SITE GETS A HAND**: on every turn a workable order
/// holds fewer crafters than its cap, the band has no idle hand (the hands it had were all spent on the bench and
/// on sites funded after it, never left over beside a short order).
#[test]
fn a_workable_bench_order_is_crewed_to_its_cap_while_the_band_has_hands() {
    let turns = run_town(None);
    let mut checked = 0;
    for (index, turn) in turns.iter().enumerate() {
        let band = duskmere(turn);
        for order in &band.bench.orders {
            if order.crew_cap == 0 {
                continue;
            }
            checked += 1;
            let crew = order.crew_at_tool + order.crew_by_hand;
            assert!(
                crew >= order.crew_cap || band.idle_workers == 0,
                "turn {}: the order {} holds {} of its cap {} beside {} idle hands",
                index + 1,
                order.display_name,
                crew,
                order.crew_cap,
                band.idle_workers
            );
        }
    }
    assert!(
        checked > 0,
        "**LIVENESS**: some turn Duskmere held a workable bench order"
    );
}

#[test]
fn the_bench_still_crafts_baskets_once_the_chief_has_left_it_room() {
    // The town's own ground is inside the band's range (a tribe reaches 5), so its foragers need no baskets
    // on turn 2. The far forage rows that did are what this test is about: stage the band with a range that
    // reaches them.
    let turns = run_town(Some(A_RANGE_THAT_REACHES_THE_FAR_ROWS));

    let crafted = turns.iter().map(|turn| duskmere(turn)).any(|band| {
        band.bench.workers > 1
            && band
                .bench
                .orders
                .iter()
                .any(|order| order.items_in_flight > 0)
    });
    assert!(
        crafted,
        "some turn: Duskmere's bench has crafters and the basket order has items in flight"
    );
}
