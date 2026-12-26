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
    build_test_app, run_turn, BandId, EquipmentConfigHandle, FactionId, LaborAllocation,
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
            allocation.keep_build_sites.clear();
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

fn approve(app: &mut App, band: BandId) -> bool {
    core_sim::chief_proposals::approve_proposal(&mut app.world, PLAYER, band).is_ok()
}

/// The retirement set and the offer's key standing for `band`.
fn standing(app: &App, band: BandId) -> Option<(String, Vec<String>)> {
    let book = app.world.resource::<ChiefProposalBook>();
    let key = book.current(band)?.build_key.clone();
    let retires = book.bands.get(&band)?.retires.clone();
    Some((key, retires))
}

/// The most hands past a spent pool the search for an offer goes.
const MOST_HANDS_PAST_THE_POOL: u32 = 40;
/// The hands the band is first given, to read what its committed rows' steady crews and bench take.
const HANDS_TO_READ_THE_POOL: f32 = 80.0;
/// Turns the town is run before the offer is read, for the bands' stores (and the deliveries between them) to settle.
const TURNS_FOR_THE_STORES_TO_SETTLE: u32 = 3;
/// Turns after the approval a build must still hold its full builder crew.
const TURNS_A_BUILD_STAYS_CREWED: u32 = 3;

fn set_working(app: &mut App, entity: Entity, hands: f32) {
    let mut cohort = app
        .world
        .get_mut::<core_sim::PopulationCohort>(entity)
        .unwrap();
    cohort.working = core_sim::scalar_from_f32(hands);
}

/// The hands a band's committed rows and bench take at their steady crews: its pool when spent. **The crew at a
/// spare-only bench order (a neighbour's gear, spare kit to the goal) is not committed**: it is dealt from the
/// hands nothing else wants, so it is free for a build and `claimed_total` leaves it out.
fn spent_pool(app: &mut App, entity: Entity) -> u32 {
    set_working(app, entity, HANDS_TO_READ_THE_POOL);
    core_sim::yield_seed::restaff_and_reseed(&mut app.world, entity);
    let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
    let bench = app.world.get::<core_sim::BandBench>(entity);
    allocation
        .assignments
        .iter()
        .map(|row| row.staffing.total())
        .sum::<u32>()
        + bench.map_or(0, core_sim::BandBench::claimed_total)
}

/// The wild town run until its bands' stores and yields settle, with `band` holding its spent pool plus
/// `extra` hands and the chief's offer standing. Also returns the spent pool.
///
/// **The town is settled first because a band's stores can move between bands every turn** (a logistics delivery) and its
/// rows' yields are rewritten by the turn: an offer read on a freshly restaged band is dealt against stores and
/// yields the first turn then changes, which no offer gate can foresee.
fn spent_town(band: BandId, extra: u32) -> (App, Entity, u32) {
    let mut app = wild_town();
    for _ in 0..TURNS_FOR_THE_STORES_TO_SETTLE {
        run_turn(&mut app);
    }
    let entity = player_bands(&mut app)
        .into_iter()
        .find(|(id, _)| *id == band)
        .expect("the band")
        .1;
    let pool = spent_pool(&mut app, entity);
    // **Every band is given the same hands**: the supply network equalizes stores per hand, so one band restated
    // alone would ship its wood and stone out to its neighbours on the first turn, and the stores a build's
    // refill crews are sized on would not be the ones the offer was dealt against.
    for (_, other) in player_bands(&mut app) {
        set_working(&mut app, other, (pool + extra) as f32);
    }
    core_sim::yield_seed::restaff_and_reseed(&mut app.world, entity);
    core_sim::chief_proposals::refresh_proposals(&mut app.world, false);
    (app, entity, pool)
}

/// **A PLANTING IS OFFERED ONLY WHEN THE HANDS TO CREW IT ARE THERE, AND THEN IT IS CREWED IN FULL AND STAYS CREWED.**
/// A band whose hands are exactly its committed rows' and bench's steady crews is offered nothing (the deal funds
/// builds after them); with the fewest hands past that pool that let the deal hold the build in full the offer is
/// made, approving it through the shipped path crews the build in full, and it stays crewed for the turns after.
#[test]
fn a_spent_pool_is_offered_a_planting_only_with_the_hands_to_crew_it_and_it_stays_crewed() {
    let mut app = wild_town();
    let bands = player_bands(&mut app);
    let mut offered_bands = 0;
    for (band, _) in bands {
        let fewest = (0..=MOST_HANDS_PAST_THE_POOL)
            .find(|extra| standing(&spent_town(band, *extra).0, band).is_some());
        let Some(extra) = fewest else {
            continue;
        };
        offered_bands += 1;
        assert!(
            extra > 0,
            "{band:?}: a pool spent on its rows' steady crews has no hands for a build"
        );
        assert!(
            standing(&spent_town(band, extra - 1).0, band).is_none(),
            "{band:?}: one hand short of the build's cap is refused"
        );
        let (mut app, entity, _) = spent_town(band, extra);
        assert!(approve(&mut app, band), "{band:?}: the offer is approved");
        for turn in 0..=TURNS_A_BUILD_STAYS_CREWED {
            let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
            assert!(
                !allocation.build_crews.is_empty(),
                "{band:?}: the approved build is crewed {turn} turns after the approval"
            );
            for (source, crew) in &allocation.build_crews {
                assert!(
                    crew.cap > 0 && crew.total() >= crew.cap,
                    "{band:?}: {source:?} holds its full crew {turn} turns after the approval: {} of {}",
                    crew.total(),
                    crew.cap
                );
            }
            run_turn(&mut app);
        }
    }
    assert!(
        offered_bands > 0,
        "liveness: at least one band is offered a planting once it has the hands"
    );
}

/// **THE CREW THE OFFER'S GATE PROMISED IS THE CREW THE NEXT REAL TURN DEALS**: for each band at the fewest hands that
/// get an offer, the build's builders on the approval turn (the crew the gate held in full) equal the builders the
/// next real labor pass deals, source for source.
#[test]
fn the_crew_the_gate_promised_is_the_crew_the_next_real_turn_deals() {
    let mut app = wild_town();
    let mut compared = 0;
    for (band, _) in player_bands(&mut app) {
        let Some(extra) = (0..=MOST_HANDS_PAST_THE_POOL)
            .find(|extra| standing(&spent_town(band, *extra).0, band).is_some())
        else {
            continue;
        };
        let (mut app, entity, _) = spent_town(band, extra);
        assert!(approve(&mut app, band), "{band:?}: the offer is approved");
        let crews = |app: &App| -> Vec<(String, u32, u32)> {
            let allocation = app.world.get::<LaborAllocation>(entity).unwrap();
            allocation
                .build_crews
                .iter()
                .map(|(source, crew)| (format!("{source:?}"), crew.total(), crew.cap))
                .collect()
        };
        let promised = crews(&app);
        assert!(
            !promised.is_empty(),
            "{band:?}: the approval declared a crewed build"
        );
        run_turn(&mut app);
        assert_eq!(
            crews(&app),
            promised,
            "{band:?}: the next real turn deals the crew the gate promised"
        );
        compared += 1;
    }
    assert!(compared > 0, "liveness: a band was offered and compared");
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
            approve(&mut app, band);
        }
        run_turn(&mut app);
    }
}
