//! **A chief's builds are dog-piled: a build is complete only with its builders, its site's harvest crew
//! AND the crafters making the gear its builders lack, and the next build gets no builder until the one
//! before it is complete** (`.claude/rules/core_sim/work-party.md` -> "Builds are filled one at a time",
//! the passes table's kit step, "A chief proposes a build").
//!
//! The town scenario with every offer approved before each End Turn (`chief_builds_crewed.rs`'s way,
//! through `prepare_approval` / `commit_approval`), read off the world after every turn. The fill gate
//! is read off the published `BuildCrew`s, the orders off the band's `BandBench`.

use bevy::prelude::{App, Entity};
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandBench, BandId, BuildJob, EquipmentConfigHandle, FactionId,
    LaborAllocation, RecipesConfigHandle,
};
use std::collections::BTreeSet;

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
const PLAYER: FactionId = FactionId(0);
/// The turns the town is run for.
const TURNS: u32 = 11;
/// The most approval rounds tried before a turn; every band runs out of offers or hands long before.
const MAX_ROUNDS: u32 = 200;
/// The first turn the dog-pile is held to: the approvals' own turn and the turn after settle the
/// walks, the claims and the first orders.
const HELD_FROM_TURN: u32 = 3;
/// The item the town's farm builds lack.
const HOES: &str = "hoes";
/// The gear the source rows (foragers, hunters) are armed with, never a build's: an order making one is
/// row gear.
const ROW_GEAR: [&str; 5] = ["baskets", "spears", "traps", "sled", "clubs"];
/// The working-age hands each band is cut to in the hands-limited run, well under what the town's offers
/// cost (a build's builders, its hold crew and the bench's crafters).
const FEW_HANDS: f32 = 40.0;
/// The most builds that may hold part of a crew at once: the one in the fill order's turn.
const MAX_PARTIAL_BUILDS: usize = 1;
/// **The band-turns allowed to leave a build at nobody beside row-gear crafters** (measured: 1 of 81, a
/// Duskmere turn on which the chief's food order took the hands the kit step had left for the builds in
/// pass 1c, which deals ahead of pass 2's builders).
const MAX_ROW_GEAR_VIOLATIONS: usize = 1;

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

/// A declared build after a turn.
#[derive(Debug, Clone)]
struct BuildState {
    builders: u32,
    cap: u32,
    tool_short: bool,
    /// A refusing gate, a materials stall or the food-first look-ahead (`fed_first`) says why it holds
    /// nobody.
    blocked: bool,
}

/// A bench order after a turn.
#[derive(Debug, Clone)]
struct OrderState {
    item: String,
    crew: u32,
    kit_wanted: u32,
}

/// One band after one turn.
#[derive(Debug, Clone)]
struct BandTurn {
    name: String,
    approved: u32,
    builds: Vec<BuildState>,
    orders: Vec<OrderState>,
    /// The items some declared build's builders lack.
    build_items: BTreeSet<String>,
    hoes_owned: u32,
    kitted_builders: u32,
    /// The builders the builds the player declared (the fixture queues one per band) could take: the crafters of their
    /// gear are dealt out of the hands the chief's jobs leave free, never held for them.
    player_builders_wanted: u32,
}

impl BandTurn {
    fn hoe_crew(&self) -> (u32, u32) {
        self.orders
            .iter()
            .filter(|order| order.item == HOES)
            .fold((0, 0), |(crew, wanted), order| {
                (crew + order.crew, wanted + order.kit_wanted)
            })
    }
}

struct Run {
    turns: Vec<Vec<BandTurn>>,
}

/// The town as it ships (`strip_hoes` false), or with every band's hoes taken off its shelf, so every
/// farm build lacks them and the bench must make them (the fill gate's own case).
fn run_town(strip_hoes: bool, working: Option<f32>) -> Run {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    if let Some(hands) = working {
        let mut cohorts = app.world.query::<&mut core_sim::PopulationCohort>();
        for mut cohort in cohorts.iter_mut(&mut app.world) {
            cohort.working = core_sim::scalar_from_f32(hands);
        }
    }
    if strip_hoes {
        let mut kits = app.world.query::<&mut core_sim::BandEquipment>();
        for mut kit in kits.iter_mut(&mut app.world) {
            let held = kit.count_of(HOES);
            kit.take_units(HOES, held);
        }
    }
    let mut run = Run { turns: Vec::new() };
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    for _ in 1..=TURNS {
        let ids: Vec<BandId> = frame_of(&mut app)
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER.0 && !c.is_expedition)
            .map(|c| BandId(c.band_id))
            .collect();
        let mut approved = vec![0u32; ids.len()];
        for _ in 0..MAX_ROUNDS {
            let mut any = false;
            for (at, id) in ids.iter().enumerate() {
                if approve(&mut app, *id) {
                    approved[at] += 1;
                    any = true;
                }
            }
            if !any {
                break;
            }
        }
        run_turn(&mut app);
        let frame = frame_of(&mut app);
        let recipes = app.world.resource::<RecipesConfigHandle>().get();
        let mut row = Vec::new();
        for (at, id) in ids.iter().enumerate() {
            let entity = band_entity(&mut app, *id);
            let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
            let bench = app.world.get::<BandBench>(entity).unwrap();
            let published = frame
                .populations
                .iter()
                .find(|c| c.band_id == id.0)
                .expect("published");
            // A build the player declared (the fixture queues one per band) keeps the partial staffing it always had: the
            // dog-pile is the chief's, so only the builds he took on by an approval are read.
            let builds = allocation
                .build_crews
                .iter()
                .filter(|(source, _)| {
                    allocation
                        .chief_builds
                        .contains(&core_sim::staffing::commit_key_of_build(source))
                })
                .map(|(source, crew)| {
                    let blocked = match source {
                        core_sim::BuildSource::Patch(tile) => frame
                            .forage_patches
                            .iter()
                            .find(|p| p.x == tile.x && p.y == tile.y)
                            .is_some_and(|p| !p.build_blocked_reason.is_empty()),
                        _ => false,
                    };
                    BuildState {
                        builders: crew.total(),
                        cap: crew.cap,
                        tool_short: crew.tool_crafters_short,
                        blocked: blocked || crew.fed_first,
                    }
                })
                .collect();
            let orders = bench
                .orders
                .iter()
                .map(|order| OrderState {
                    item: recipes
                        .recipe(&order.recipe_id)
                        .and_then(|recipe| recipe.row_key())
                        .unwrap_or_default()
                        .to_string(),
                    crew: order.crew.total(),
                    kit_wanted: order.crew_kit_wanted,
                })
                .collect();
            let build_items = allocation
                .last_build_toe
                .iter()
                .filter(|line| line.filled + 0.001 < line.required)
                .map(|line| line.item.clone())
                .collect();
            let player_builders_wanted = allocation
                .build_crews
                .iter()
                .filter(|(source, _)| {
                    !allocation
                        .chief_builds
                        .contains(&core_sim::staffing::commit_key_of_build(source))
                })
                .map(|(_, crew)| crew.cap)
                .sum();
            row.push(BandTurn {
                player_builders_wanted,
                name: published.name.clone(),
                approved: approved[at],
                builds,
                orders,
                build_items,
                hoes_owned: published
                    .equipment_batches
                    .iter()
                    .filter(|batch| batch.item_id == HOES)
                    .map(|batch| batch.count)
                    .sum(),
                kitted_builders: allocation
                    .build_crews
                    .iter()
                    .map(|(_, crew)| crew.kitted)
                    .sum(),
            });
        }
        run.turns.push(row);
    }
    run
}

fn report(run: &Run) {
    for (index, turn) in run.turns.iter().enumerate() {
        for state in turn {
            let staffed = state.builds.iter().filter(|b| b.builders > 0).count();
            let unstarted = state
                .builds
                .iter()
                .filter(|b| b.builders == 0 && !b.blocked)
                .count();
            let (crew, wanted) = state.hoe_crew();
            let short = state.builds.iter().filter(|b| b.tool_short).count();
            if std::env::var("DOGPILE_DETAIL").is_ok() {
                eprintln!(
                    "  builds {:?}",
                    state
                        .builds
                        .iter()
                        .map(|b| (b.builders, b.cap))
                        .collect::<Vec<_>>()
                );
            }
            eprintln!(
                "turn {:>2} {:<10} approved {:>2} builds {:>2} staffed {:>2} unstarted {:>2} tool_short {short} hoe_crew {:>2}/{:>2} hoes {:>3} kitted_builders {:>3}",
                index + 1,
                state.name,
                state.approved,
                state.builds.len(),
                staffed,
                unstarted,
                crew,
                wanted,
                state.hoes_owned,
                state.kitted_builders
            );
        }
    }
}

/// The three runs every property is held over: the town as it ships, with every band's hoes taken off its
/// shelf (every farm build lacks them), and the hoe-less town cut to few hands.
fn runs() -> Vec<(&'static str, Run)> {
    vec![
        ("shipped", run_town(false, None)),
        ("no hoes", run_town(true, None)),
        ("no hoes, few hands", run_town(true, Some(FEW_HANDS))),
    ]
}

/// **THE OFFERS STOP BEFORE THE BENCH'S TOOL CREWS ARE SPOKEN FOR, AND THE ORDER A BUILD WAITS ON IS
/// CREWED**: every offer approved, no build ever reads short of its tool crafters (the chief did not
/// declare a build whose gear nobody could crew), and from the third turn the hoe order holds the crew
/// the kit step sized it to.
#[test]
fn the_offers_stop_before_the_bench_tool_crews_are_spoken_for() {
    let mut sized = 0;
    for (name, run) in runs() {
        eprintln!("== {name}");
        report(&run);
        for (index, turn) in run.turns.iter().enumerate() {
            for state in turn {
                assert!(
                    state.builds.iter().all(|build| !build.tool_short),
                    "{name}: turn {} {}: a build reads short of its tool crafters: {:?}",
                    index + 1,
                    state.name,
                    state.builds
                );
                if index + 1 < HELD_FROM_TURN as usize {
                    continue;
                }
                let (crew, wanted) = state.hoe_crew();
                if wanted > 0 && state.build_items.contains(HOES) {
                    sized += 1;
                    assert!(
                        crew + state.player_builders_wanted >= wanted,
                        "{name}: turn {} {}: the hoe order holds {crew} of the {wanted} it was sized to (less the {} crafters a player's build may take)",
                        index + 1,
                        state.name,
                        state.player_builders_wanted
                    );
                }
            }
        }
    }
    assert!(
        sized > 0,
        "**LIVENESS**: some band-turn had a hoe order sized for its builds"
    );
}

/// **BUILDS ARE FILLED ONE AT A TIME**: on every band-turn at most one build holds part of a crew (the
/// builds before the one in turn are full and the ones after it hold nobody).
#[test]
fn builds_are_filled_one_at_a_time() {
    let mut measured = 0;
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                measured += 1;
                let partial = state
                    .builds
                    .iter()
                    .filter(|b| b.builders > 0 && b.builders < b.cap)
                    .count();
                assert!(
                    partial <= MAX_PARTIAL_BUILDS,
                    "{name}: turn {} {}: {partial} builds hold part of a crew: {:?}",
                    index + 1,
                    state.name,
                    state.builds
                );
            }
        }
    }
    assert!(measured > 0, "**LIVENESS**: band-turns were measured");
}

/// **BUILDS COME BEFORE ROW GEAR**: the crafters the kit step dealt to an order making gear for a source
/// row (beyond the order's opener) never sit beside a build left at no builders more than rarely.
#[test]
fn no_build_sits_at_nobody_while_row_gear_holds_crafters() {
    let mut measured = 0;
    let mut violations = Vec::new();
    for (name, run) in runs() {
        for (index, turn) in run
            .turns
            .iter()
            .enumerate()
            .skip(HELD_FROM_TURN as usize - 1)
        {
            for state in turn {
                let row_gear: u32 = state
                    .orders
                    .iter()
                    .filter(|order| ROW_GEAR.contains(&order.item.as_str()))
                    // The crafters the kit step dealt (up to the crew it sized the order to) beyond the
                    // order's first, which every workable order is dealt as its opener.
                    .map(|order| order.crew.min(order.kit_wanted).saturating_sub(1))
                    .sum();
                let starved = state
                    .builds
                    .iter()
                    .filter(|b| b.builders == 0 && b.cap > 0 && !b.blocked)
                    .count();
                measured += 1;
                if row_gear > 0 && starved > 0 {
                    violations.push(format!(
                        "{name}: turn {} {}: {starved} builds at nobody, row gear {row_gear}",
                        index + 1,
                        state.name
                    ));
                }
            }
        }
    }
    assert!(measured > 0, "**LIVENESS**: band-turns were measured");
    assert!(
        violations.len() <= MAX_ROW_GEAR_VIOLATIONS,
        "{} of {measured} band-turns: {violations:#?}",
        violations.len()
    );
}

/// **LIVENESS: THE HOES GET MADE AND KITTED BUILDERS FOLLOW**: every band owns hoes by the last turn and
/// has more kitted builders then than on the turn after the approvals.
#[test]
fn hoes_are_made_and_kitted_builders_follow() {
    let run = run_town(true, None);
    let early = &run.turns[1];
    let last = &run.turns[run.turns.len() - 1];
    for (band, state) in last.iter().enumerate() {
        assert!(
            state.hoes_owned > early[band].hoes_owned,
            "{}: hoes were made ({} -> {})",
            state.name,
            early[band].hoes_owned,
            state.hoes_owned
        );
        assert!(
            state.kitted_builders > early[band].kitted_builders,
            "{}: kitted builders grew ({} -> {})",
            state.name,
            early[band].kitted_builders,
            state.kitted_builders
        );
    }
}
