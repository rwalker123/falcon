//! **A new-ground offer may retire the poorest chief food sites to free its crew**
//! (`.claude/rules/core_sim/work-party.md` -> "A new-ground offer may retire the poorest food sites").
//!
//! The town scenario with every offer approved before each End Turn: a band whose whole pool is dealt to its committed
//! food rows is offered the planting once the poorest rows (whole, lowest sustainable yield first) are given up,
//! and the field is fully crewed the turn after. A band whose committed rows all yield more than the field is
//! offered nothing, and a build that is not new ground never retires a row.

use bevy::prelude::{App, Entity};
use core_sim::chief_proposals::ChiefProposalBook;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandId, BuildJob, BuildSource, EquipmentConfigHandle, FactionId,
    LaborAllocation,
};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
const PLAYER: FactionId = FactionId(0);
/// The turns the town is run for.
const TURNS: u32 = 25;
/// The key prefix of a new-ground planting offer.
const PLANT_KEY: &str = "plant:tended@";
/// The sustainable and realized yield a poor committed row is given: far below any field's gain.
const POOR_ROW_YIELD: f32 = 0.01;
/// The sustainable yield a rich committed row is given: far above any field's gain.
const RICH_ROW_YIELD: f32 = 1000.0;

fn town() -> App {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    app
}

/// Restate every row's last yield as `yield_each` (the pool is spent on rows that bring in about that much).
/// The town with every patch back at the wild rung: the chief's forage rows are then ordinary wild sites he may give up
/// (a row on an improvement is never retired), so a band's committed rows can be a spent pool of poor ones.
fn wild_town() -> App {
    let mut app = town();
    let ladder = app.world.resource::<core_sim::LadderConfigHandle>().get();
    let mut patches = app.world.resource_mut::<core_sim::ForageRegistry>();
    let tiles: Vec<_> = patches.patches.keys().copied().collect();
    for tile in tiles {
        if let Some(patch) = patches.patch_mut(tile) {
            patch.set_ladder_position(0.0, &ladder);
        }
    }
    // No declared build holds a row (a row under a build is pinned): the pool is spent on forage rows alone.
    for (_, entity) in player_bands(&mut app) {
        if let Some(mut allocation) = app.world.get_mut::<LaborAllocation>(entity) {
            allocation.builds.clear();
            allocation.build_crews.clear();
            allocation.chief_builds.clear();
            allocation.keep_build_sites.clear();
            allocation
                .commit_order
                .retain(|key| !key.starts_with("build:"));
        }
        core_sim::yield_seed::restaff_and_reseed(&mut app.world, entity);
    }
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    app
}

fn state_row_yields(app: &mut App, entity: Entity, yield_each: f32) {
    if let Some(mut allocation) = app.world.get_mut::<LaborAllocation>(entity) {
        for yields in allocation.last_yields.iter_mut() {
            yields.sustainable = yield_each;
            yields.realized = yield_each;
        }
    }
}

fn player_bands(app: &mut App) -> Vec<(BandId, Entity)> {
    let mut bands: Vec<(BandId, Entity)> = app
        .world
        .query::<(Entity, &BandId, &core_sim::PopulationCohort)>()
        .iter(&app.world)
        .filter(|(_, _, cohort)| cohort.faction == PLAYER)
        .map(|(entity, id, _)| (*id, entity))
        .collect();
    bands.sort();
    bands
}

fn approve(app: &mut App, band: BandId, entity: Entity) -> bool {
    let Ok(approval) = core_sim::chief_proposals::prepare_approval(&mut app.world, PLAYER, band)
    else {
        return false;
    };
    let declared = approval.source_build().is_some();
    if let Some((target, dest)) = approval.source_build() {
        let (target, dest) = (target.clone(), dest);
        if core_sim::labor_commands::queue_build_on_working_bands(
            &mut app.world,
            PLAYER,
            &target,
            BuildJob::Climb(dest),
        ) == 0
        {
            return false;
        }
    }
    if core_sim::chief_proposals::commit_approval(&mut app.world, PLAYER, band, &approval, declared)
        .is_err()
    {
        return false;
    }
    core_sim::yield_seed::restaff_and_reseed(&mut app.world, entity);
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    true
}

/// The retirement set and the offer's key standing for `band`.
fn standing(app: &App, band: BandId) -> Option<(String, Vec<String>)> {
    let book = app.world.resource::<ChiefProposalBook>();
    let key = book.current(band)?.build_key.clone();
    let retires = book.bands.get(&band)?.retires.clone();
    Some((key, retires))
}

/// A band whose pool is spent on poor committed rows is offered the planting, approving it retires exactly the set the
/// offer carried (whole rows), and the field is fully crewed on the next staffing.
#[test]
fn a_spent_pool_of_poor_rows_is_offered_the_planting_and_the_field_is_crewed() {
    let mut app = wild_town();
    let mut retiring_offers = 0;
    let mut crewed_checks = 0;
    for _ in 0..TURNS {
        let mut crewed_next: Vec<(BandId, Entity, String, Vec<String>)> = Vec::new();
        for (band, entity) in player_bands(&mut app) {
            state_row_yields(&mut app, entity, POOR_ROW_YIELD);
            core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
            for _ in 0..30 {
                let offer = standing(&app, band);
                let before = app.world.get::<LaborAllocation>(entity).cloned().unwrap();
                if !approve(&mut app, band, entity) {
                    break;
                }
                let Some((key, retires)) = offer else {
                    continue;
                };
                if retires.is_empty() {
                    continue;
                }
                retiring_offers += 1;
                assert!(key.starts_with(PLANT_KEY), "only new ground retires: {key}");
                let after = app.world.get::<LaborAllocation>(entity).unwrap();
                let tile = key.trim_start_matches(PLANT_KEY);
                let build_rank = after
                    .builds
                    .iter()
                    .find_map(|declared| match &declared.source {
                        BuildSource::Patch(at) if format!("{},{}", at.x, at.y) == tile => after
                            .commit_rank_of(&core_sim::staffing::commit_key_of_build(
                                &declared.source,
                            )),
                        _ => None,
                    })
                    .expect("the approved planting is a declared, committed build");
                for retired in &retires {
                    assert!(
                        before.commit_order.contains(retired),
                        "{retired} was a committed job"
                    );
                    // The chief's listing may take the source up again, but as a job newer than the build.
                    assert!(
                        after
                            .commit_rank_of(retired)
                            .is_none_or(|rank| rank > build_rank),
                        "{retired} keeps no place ahead of the build it was retired for"
                    );
                }
                crewed_next.push((band, entity, tile.to_string(), retires));
            }
        }
        run_turn(&mut app);
        for (_, entity, tile, retires) in crewed_next {
            let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
            let crew = allocation.build_crews.iter().find(|(source, _)| {
                matches!(source, BuildSource::Patch(at) if format!("{},{}", at.x, at.y) == tile)
            });
            let Some((_, crew)) = crew else { continue };
            crewed_checks += 1;
            assert!(
                crew.total() >= crew.cap && crew.cap > 0,
                "the field at {tile} is fully crewed after retiring {retires:?}: {} of {}",
                crew.total(),
                crew.cap
            );
        }
    }
    assert!(
        retiring_offers > 0,
        "the town's spent pools were offered a planting that retired rows"
    );
    assert!(
        crewed_checks > 0,
        "a retiring offer's field was declared and crewed"
    );
}

/// With every committed row yielding more than the field, no row is retired and a spent pool gets no planting offer.
#[test]
fn rows_richer_than_the_field_are_never_retired() {
    let mut app = town();
    for _ in 0..TURNS {
        for (band, entity) in player_bands(&mut app) {
            state_row_yields(&mut app, entity, RICH_ROW_YIELD);
            core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
            if let Some((key, retires)) = standing(&app, band) {
                assert!(
                    retires.is_empty(),
                    "{key} retires {retires:?} though every row beats the field"
                );
            }
        }
        run_turn(&mut app);
    }
}

/// Only new ground retires a row: an offer for any other build (a storage pit, a rung on a worked source) is held to
/// the free hands, so it is never made over a retirement, whatever the rows yield.
#[test]
fn only_a_new_ground_offer_ever_retires_a_row() {
    let mut app = town();
    for _ in 0..TURNS {
        for (band, entity) in player_bands(&mut app) {
            state_row_yields(&mut app, entity, POOR_ROW_YIELD);
            core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
            if let Some((key, retires)) = standing(&app, band) {
                assert!(
                    retires.is_empty() || key.starts_with(PLANT_KEY),
                    "{key} retires {retires:?} but is not new ground"
                );
            }
            approve(&mut app, band, entity);
        }
        run_turn(&mut app);
    }
}
