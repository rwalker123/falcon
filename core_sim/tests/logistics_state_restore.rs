//! **The logistics state a player set survives a checkpoint and a save** (Logistics L1, #1075).
//!
//! `LogisticsState` (answer-for-me, snoozes, queued moves, the open asks) and a band's `goals` steer
//! later turns, so both ride `SimState`. **A dead field cannot diverge**: each comparison is paired
//! with a liveness assertion that the state really is non-default, because a default state
//! round-trips to a default state with the resource dropped entirely.

use bevy::prelude::*;

use core_sim::logistics::{BenchBrief, LogisticsState, QueuedKind, QueuedMove, Snooze};
use core_sim::save::{encode_save, load_save};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{build_test_app, run_turn, BandId, FactionId, LaborAllocation};

const PLAYTEST: &str = include_str!("../scenarios/writing_books_playtest.json");

const FACTION: FactionId = FactionId(0);
const SNOOZED_UNTIL_TURN: u64 = 40;
const QUEUED_AMOUNT: u32 = 12;
const GOAL_UNITS: u32 = 9;
const GOAL_KIND: &str = "stone";

/// A world whose logistics state is set by hand: a snooze, a queued move, the faction's answer, and a
/// goal on the first band's allocation.
fn a_world_with_logistics_set() -> App {
    let mut app = build_test_app();
    let plan = parse_scenario(PLAYTEST, &ScenarioContext::from_world(&app.world))
        .expect("the playtest parses");
    build_scenario_world(&mut app, &plan).expect("the playtest builds");
    run_turn(&mut app);
    {
        let mut state = app.world.resource_mut::<LogisticsState>();
        state.answer_for_me.insert(FACTION, true);
        state.snoozes.push(Snooze {
            faction: FACTION,
            band: BandId(1),
            good: "provisions".to_string(),
            until_turn: SNOOZED_UNTIL_TURN,
            urgency: core_sim::logistics::Urgency::Slipping,
            short: 4,
        });
        // What the pass told band 1's bench: saved, because commands between turns restaff from it.
        let mut brief = BenchBrief::default();
        brief.spares.insert("spears".to_string(), 3);
        brief.kit_goals.insert("spears".to_string(), 8);
        brief.hands.insert("spears".to_string(), 6);
        brief.keep.insert("spears".to_string(), 7);
        brief.make_for.push(core_sim::logistics::MakeRequest {
            for_band: BandId(2),
            item: "spears".to_string(),
            units: 2,
            people_without: 8.0,
            purpose: core_sim::logistics::Purpose::WorkGear,
        });
        state.benches.insert(BandId(1), brief);
        state.queued.push(QueuedMove {
            kind: QueuedKind::Move,
            faction: FACTION,
            from: BandId(1),
            to: BandId(2),
            good: "provisions".to_string(),
            amount: QUEUED_AMOUNT,
        });
    }
    let mut query = app.world.query::<&mut LaborAllocation>();
    let mut allocation = query
        .iter_mut(&mut app.world)
        .next()
        .expect("the campaign spawns a band with an allocation");
    allocation.goals.insert(GOAL_KIND.to_string(), GOAL_UNITS);
    app
}

fn goals_of_first_band(app: &mut App) -> std::collections::BTreeMap<String, u32> {
    let mut query = app.world.query::<&LaborAllocation>();
    query
        .iter(&app.world)
        .next()
        .expect("a band with an allocation")
        .goals
        .clone()
}

#[test]
fn a_checkpoint_round_trip_keeps_the_logistics_state_and_the_goals() {
    let mut app = a_world_with_logistics_set();
    let before = app.world.resource::<LogisticsState>().clone();
    assert!(
        before != LogisticsState::default() && !goals_of_first_band(&mut app).is_empty(),
        "liveness: the fixture set something to lose"
    );

    let state = capture_sim_state(&app.world);
    app.world.insert_resource(LogisticsState::default());
    restore_sim_state(&mut app.world, &state);

    assert_eq!(app.world.resource::<LogisticsState>(), &before);
    assert!(
        !app.world.resource::<LogisticsState>().benches.is_empty(),
        "liveness: the briefs came back"
    );
    assert_eq!(
        goals_of_first_band(&mut app).get(GOAL_KIND),
        Some(&GOAL_UNITS)
    );
}

#[test]
fn a_save_round_trip_keeps_the_logistics_state_and_the_goals() {
    let mut original = a_world_with_logistics_set();
    let before = original.world.resource::<LogisticsState>().clone();
    let blob = encode_save(&original.world).expect("the world encodes");
    let (mut loaded, _) = load_save(&blob).expect("the save loads");

    assert_eq!(loaded.world.resource::<LogisticsState>(), &before);
    assert!(
        !loaded.world.resource::<LogisticsState>().benches.is_empty(),
        "liveness: the briefs survived the save"
    );
    assert_eq!(
        goals_of_first_band(&mut loaded).get(GOAL_KIND),
        goals_of_first_band(&mut original).get(GOAL_KIND)
    );
}

/// **A bench order's purpose survives a checkpoint and a save**: a Neighbour order is worked by spare hands only, so losing
/// the tag would turn it into an ordinary order.
#[test]
fn an_orders_purpose_survives_a_checkpoint_and_a_save() {
    let mut app = a_world_with_logistics_set();
    {
        let mut query = app.world.query::<&mut core_sim::BandBench>();
        let mut bench = query.iter_mut(&mut app.world).next().expect("a bench");
        bench.enqueue_by_chief("spears_flint", 2);
        let order = bench.orders.last_mut().expect("queued");
        order.purpose = core_sim::ChiefOrderPurpose::Neighbour;
        order.priority = core_sim::SourcePriority::Low;
    }
    let purposes = |app: &mut App| {
        let mut query = app.world.query::<&core_sim::BandBench>();
        query
            .iter(&app.world)
            .flat_map(|bench| bench.orders.iter().map(|o| o.purpose))
            .collect::<Vec<_>>()
    };
    assert!(
        purposes(&mut app).contains(&core_sim::ChiefOrderPurpose::Neighbour),
        "liveness: the fixture queued a Neighbour order"
    );
    let state = capture_sim_state(&app.world);
    restore_sim_state(&mut app.world, &state);
    assert!(purposes(&mut app).contains(&core_sim::ChiefOrderPurpose::Neighbour));
    let blob = encode_save(&app.world).expect("the world encodes");
    let (mut loaded, _) = load_save(&blob).expect("the save loads");
    assert!(purposes(&mut loaded).contains(&core_sim::ChiefOrderPurpose::Neighbour));
}
