//! **A build is complete only when it has its builders, its site's harvest crew AND the crafters making the
//! gear they lack** (`.claude/rules/core_sim/work-party.md` -> "The chief waits until the builds underway
//! are full", "Builds are filled one at a time", the passes table's kit step; `crafting.md` -> auto-craft's
//! room gate).
//!
//! The town scenario with every offer approved again and again before each End Turn
//! (`chief_builds_crewed.rs`'s way). Every bench reading is off the encoded, decoded frame.

use bevy::prelude::{App, Entity};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandId, BuildJob, EquipmentConfigHandle, FactionId, LaborAllocation,
    RecipesConfigHandle,
};
use std::collections::{BTreeMap, BTreeSet};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
const PLAYER: FactionId = FactionId(0);
/// **The approvals the town's chiefs must earn over the run**: one build at a time, so about one a band a
/// turn (measured: 28).
const MIN_APPROVALS: u32 = 15;
/// The turns the town is run for (Ray's live game read its bench at turn 9).
const TURNS: u32 = 10;
/// The most approval rounds tried before a turn; every band runs out of offers or hands long before.
const MAX_ROUNDS: u32 = 200;
/// A build declared on turn `n` is held to its gear from turn `n + GRACE_TURNS`: its tool claim is
/// first settled by the declaration's own turn, and auto-craft queues one order per fill, so a build
/// whose gear is a second item (an axe behind the hoes) has its order one fill later.
const GRACE_TURNS: u32 = 2;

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

fn band_entity(app: &mut App, band: BandId) -> Entity {
    app.world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
        .expect("band exists")
}

/// Approve `band`'s standing offer the way the server does; whether one was accepted.
fn approve(app: &mut App, band: BandId) -> bool {
    let Ok(approval) = core_sim::chief_proposals::prepare_approval(&mut app.world, PLAYER, band)
    else {
        return false;
    };
    let declared = approval.source_build().is_some();
    if let Some((target, dest)) = approval.source_build() {
        let (target, dest) = (target.clone(), dest);
        let queued = core_sim::labor_commands::queue_build_on_working_bands(
            &mut app.world,
            PLAYER,
            &target,
            BuildJob::Climb(dest),
        );
        if queued == 0 {
            return false;
        }
    }
    if core_sim::chief_proposals::commit_approval(&mut app.world, PLAYER, band, &approval, declared)
        .is_err()
    {
        return false;
    }
    let entity = band_entity(app, band);
    core_sim::yield_seed::restaff_and_reseed(&mut app.world, entity);
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    true
}

/// Whether a declared build of the band holds fewer builders than its cap right now.
fn a_build_is_short_of_builders(app: &mut App, band: BandId) -> bool {
    let entity = band_entity(app, band);
    let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
    allocation
        .build_crews
        .iter()
        .any(|(_, crew)| crew.total() < crew.cap || crew.tool_crafters_short)
}

/// One band after one turn.
#[derive(Debug, Default, Clone)]
struct BandTurn {
    name: String,
    approved: u32,
    declared: u32,
    /// Builds whose builders lack gear the band can make while no crewed order makes it.
    missing_tool_crafters: Vec<String>,
    /// Declared builds old enough to be held to it that lack gear with no crewed order for it.
    overdue: Vec<String>,
    bench_crafters: u32,
    /// Units of every item the band owns.
    gear_owned: u32,
    /// Units of the items the declared builds' builders lack.
    build_gear_owned: u32,
    /// Approvals made while a declared build of the band lacked builders.
    approved_while_short: u32,
    idle: u32,
    /// Builds the sim publishes as short of tool crafters.
    tool_short: usize,
    /// Builders holding the rung's kit, over every declared build.
    kitted_builders: u32,
}

struct Run {
    turns: Vec<Vec<BandTurn>>,
}

fn run_town() -> Run {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    let mut run = Run { turns: Vec::new() };
    // The turn each build was first seen declared, per band.
    let mut first_seen: BTreeMap<(u64, String), u32> = BTreeMap::new();
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    for turn in 1..=TURNS {
        let ids: Vec<BandId> = frame_of(&mut app)
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER.0 && !c.is_expedition)
            .map(|c| BandId(c.band_id))
            .collect();
        let mut approved = vec![0u32; ids.len()];
        let mut approved_short = vec![0u32; ids.len()];
        for _ in 0..MAX_ROUNDS {
            let mut any = false;
            for (at, id) in ids.iter().enumerate() {
                let short = a_build_is_short_of_builders(&mut app, *id);
                if approve(&mut app, *id) {
                    approved[at] += 1;
                    approved_short[at] += u32::from(short);
                    any = true;
                }
            }
            if !any {
                break;
            }
        }
        run_turn(&mut app);
        let frame = frame_of(&mut app);
        let mut row = Vec::new();
        for (at, id) in ids.iter().enumerate() {
            let entity = band_entity(&mut app, *id);
            let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
            let published = frame
                .populations
                .iter()
                .find(|c| c.band_id == id.0)
                .expect("published");
            let recipes = app.world.resource::<RecipesConfigHandle>().get();
            // Items the band's bench has an order for, by output item.
            let mut crewed: BTreeSet<String> = BTreeSet::new();
            for order in &published.bench.orders {
                if let Some(item) = recipes
                    .recipe(&order.recipe_id)
                    .and_then(|recipe| recipe.row_key())
                {
                    crewed.insert(item.to_string());
                }
            }
            let makeable: BTreeSet<String> = published
                .craft_offers
                .iter()
                .filter(|offer| {
                    offer.queueable && offer.available && !offer.output_item_id.is_empty()
                })
                .map(|offer| offer.output_item_id.clone())
                .collect();
            let mut missing = Vec::new();
            let mut overdue = Vec::new();
            let mut lacked_items: BTreeSet<String> = BTreeSet::new();
            let mut lacking_builds: BTreeSet<String> = BTreeSet::new();
            for line in &allocation.last_build_toe {
                if line.filled + 0.001 >= line.required {
                    continue;
                }
                lacked_items.insert(line.item.clone());
                if !makeable.contains(&line.item) || crewed.contains(&line.item) {
                    continue;
                }
                let key = format!("{:?}", line.source);
                lacking_builds.insert(key.clone());
                missing.push(format!("{key}:{}", line.item));
            }
            for declaration in &allocation.builds {
                let key = format!("{:?}", declaration.source);
                let seen = *first_seen.entry((id.0, key.clone())).or_insert(turn);
                if lacking_builds.contains(&key) && turn >= seen + GRACE_TURNS {
                    overdue.push(key);
                }
            }
            let build_gear_owned: u32 = published
                .equipment_batches
                .iter()
                .filter(|batch| lacked_items.contains(&batch.item_id))
                .map(|batch| batch.count)
                .sum();
            let tool_short = allocation
                .build_crews
                .iter()
                .filter(|(_, crew)| crew.tool_crafters_short)
                .count();
            let kitted: u32 = allocation
                .build_crews
                .iter()
                .map(|(_, crew)| crew.kitted)
                .sum();
            row.push(BandTurn {
                tool_short,
                kitted_builders: kitted,
                name: published.name.clone(),
                approved: approved[at],
                declared: allocation.builds.len() as u32,
                missing_tool_crafters: missing,
                overdue,
                bench_crafters: published.bench.workers,
                gear_owned: published.equipment_batches.iter().map(|b| b.count).sum(),
                build_gear_owned,
                approved_while_short: approved_short[at],
                idle: published.idle_workers,
            });
        }
        run.turns.push(row);
    }
    run
}

fn report(run: &Run) {
    for (index, turn) in run.turns.iter().enumerate() {
        for state in turn {
            eprintln!(
                "turn {:>2} {:<12} approved {:>2} declared {:>2} unordered {:>2} overdue {:>2} bench {:>3} gear {:>3} build_gear {:>3} short_approvals {:>2} tool_short {:>2} kitted_builders {:>3} idle {:>3}",
                index + 1,
                state.name,
                state.approved,
                state.declared,
                state.missing_tool_crafters.len(),
                state.overdue.len(),
                state.bench_crafters,
                state.gear_owned,
                state.build_gear_owned,
                state.approved_while_short,
                state.tool_short,
                state.kitted_builders,
                state.idle
            );
        }
    }
}

/// **A DECLARED BUILD'S GEAR HAS AN ORDER ON THE BENCH**: whenever a declared build's builders lack
/// gear the band can make, an order making it stands on the band's bench from the turn after the
/// build's tool claim settles - even though auto-craft's baskets order waited for crafters in
/// Millstone (96 working, 22 builds approved on turn 1), whose hoes order was never queued before.
#[test]
fn a_declared_builds_gear_is_ordered_and_made() {
    let run = run_town();
    report(&run);
    for (index, turn) in run.turns.iter().enumerate() {
        for state in turn {
            assert!(
                state.overdue.is_empty(),
                "turn {} {}: declared builds lack makeable gear with no order for it: {:?}",
                index + 1,
                state.name,
                state.overdue
            );
        }
    }
}

/// **THE CHIEF OFFERS NOTHING WHILE A BUILD LACKS BUILDERS, HARVESTERS OR TOOL CRAFTERS**: every
/// approval the town's player made found every declared build full on the sim's own published
/// crews (`BuildCrew`: builders at the cap, `tool_crafters_short` false).
#[test]
fn the_chief_offers_nothing_while_a_build_is_short() {
    let run = run_town();
    let approved: u32 = run.turns.iter().flatten().map(|state| state.approved).sum();
    assert!(
        approved > MIN_APPROVALS,
        "**LIVENESS**: the town's chiefs offered ({approved})"
    );
    for (index, turn) in run.turns.iter().enumerate() {
        for state in turn {
            assert_eq!(
                state.approved_while_short,
                0,
                "turn {} {}: approvals made while a build was short",
                index + 1,
                state.name
            );
        }
    }
}

/// **LIVENESS: THE BUILDS' GEAR GETS MADE AND KITTED BUILDERS FOLLOW**: every band has crafters on its
/// bench once its builds are declared, owns more of the gear its builds lacked on the last turn than
/// on the first, and has more kitted builders then than on the turn after the approvals.
#[test]
fn the_builds_gear_is_made_and_kitted_builders_follow() {
    let run = run_town();
    let first = &run.turns[0];
    let after = &run.turns[1];
    let last = &run.turns[run.turns.len() - 1];
    for (band, state) in last.iter().enumerate() {
        assert!(
            state.build_gear_owned > first[band].build_gear_owned,
            "{}: the gear the builds lack was made ({} -> {})",
            state.name,
            first[band].build_gear_owned,
            state.build_gear_owned
        );
        assert!(
            state.kitted_builders > after[band].kitted_builders,
            "{}: kitted builders grew ({} -> {})",
            state.name,
            after[band].kitted_builders,
            state.kitted_builders
        );
    }
    // The builds come before the gear for the source rows, so a bench the declared builds' crews have
    // left no hand for holds nobody; it never holds nobody while hands stand idle.
    for (index, turn) in run.turns.iter().enumerate().skip(1) {
        for state in turn {
            assert!(
                state.bench_crafters > 0
                    || state.idle == 0
                    || state.missing_tool_crafters.is_empty(),
                "turn {} {}: declared builds stand and the bench holds nobody beside {} idle hands",
                index + 1,
                state.name,
                state.idle
            );
        }
    }
    assert!(
        run.turns[1].iter().any(|state| state.bench_crafters > 0),
        "**LIVENESS**: some band's bench is crewed on the turn after the approvals"
    );
}
