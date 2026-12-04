//! **The bench never pulls hands off a party already sent to a far patch, and the chief's listing counts
//! the bench** (`.claude/rules/core_sim/work-party.md` -> "The chief lists only as many sources as his
//! hands cover", `crafting.md` -> "Staffing - orders join the passes like builds").
//!
//! The town scenario's Duskmere has 79 idle hands and good ground only far to the south. On turn 2 the
//! chief listed 17 far forage rows (each held a party of 5-7), and auto-craft then queued `baskets x59`;
//! the restaff dealt the bench 58 crafters out of those parties, the cut hands walked home (56 of them)
//! and the settle trim took the crafters back off the bench (58 -> 2). Every assertion reads the encoded
//! and decoded frame, the artifact a client receives.

use bevy::prelude::App;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::{
    build_test_app, run_turn, BandId, EquipmentConfigHandle, FactionId, LaborAllocation,
};

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
/// The band whose only good ground is far south of its camp.
const DUSKMERE: &str = "Duskmere";
/// The player's faction in the scenario.
const PLAYER: u32 = 0;
/// The turns the scenario is run for.
const TURNS: u32 = 6;
/// The turn the bench's `baskets` order is first queued on (auto-craft, after the labor pass).
const FIRST_QUEUE_TURN: u32 = 2;
/// **The most hands that may be walking home from Duskmere on the turn the order is first queued.**
/// Before the rule 56 walked (3-4 from each of 17 far rows); a bench-sized cut (tens of hands) is the
/// defect. The listing prices each patch's gear crafters (a far patch is a party of 3 plus the 6
/// crafters of its baskets), so a hand or two off the pool moves the edge of the listing by a patch or
/// two: two such patches' parties (12 hands) are the edge's noise.
const MAX_WALKERS_WHEN_THE_ORDER_IS_QUEUED: u32 = 12;
/// **The far parties the chief posts on the turn the order is queued** (17 before the listing priced each
/// patch's bare-handed foragers and gear crafters; the listing now lists the patches its hands cover).
const MIN_FAR_PARTIES: usize = 5;
/// The chief's food order, as a row's `order_kind` publishes it.
const FOOD_ORDER: &str = "food";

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

/// Each band's crossing row (the one food row the deal held partly) after a turn, by band id: read off the real
/// allocation, which the frame does not carry.
type Crossings = std::collections::BTreeMap<u64, String>;

/// The source key a published food row stands for (the key `LaborAllocation::crossing_row` names).
fn row_key(row: &sim_schema::LaborAssignmentState) -> String {
    if row.kind == "hunt" {
        format!("h:{}", row.fauna_id)
    } else {
        format!("f:{},{}", row.target_x, row.target_y)
    }
}

/// **A food row holds its full hold crew, except its band's single crossing row** (the last job the deal reached,
/// which takes the leftover hands). Returns the rows short of it that are not that row, and the count of short rows
/// the band has - a band with any has no free hands (a short row beside free hands is unexcused).
fn short_rows<'a>(
    crossing: Option<&String>,
    free_hands: u32,
    rows: impl Iterator<Item = &'a sim_schema::LaborAssignmentState>,
) -> (Vec<&'a sim_schema::LaborAssignmentState>, usize) {
    // A row bare hands cannot work, whose kit the shelf cannot arm, is waiting on gear, not short of hands.
    let waits_on_gear = |row: &sim_schema::LaborAssignmentState| {
        row.bare_idle && row.kit_toe.iter().any(|line| line.filled < line.required)
    };
    let short: Vec<_> = rows
        .filter(|row| row.workers < row.hold_crew && !waits_on_gear(row))
        .collect();
    let count = short.len();
    let unexcused = short
        .into_iter()
        .filter(|row| free_hands > 0 && Some(&row_key(row)) != crossing)
        .collect();
    (unexcused, count)
}

/// Every band's published cohort after each of the scenario's turns, every chief proposal approved
/// at the head of the turn (as a player who clicks every proposal would).
fn run_town() -> Vec<Vec<sim_schema::PopulationCohortState>> {
    run_town_with_crossings().0
}

/// [`run_town`] and, per turn, each band's [`Crossings`] entry.
fn run_town_with_crossings() -> (Vec<Vec<sim_schema::PopulationCohortState>>, Vec<Crossings>) {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    let mut turns = Vec::new();
    let mut crossings = Vec::new();
    for _ in 1..=TURNS {
        let frame = frame_of(&mut app);
        for cohort in frame
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER && !c.is_expedition)
        {
            if !cohort.chief_proposals.is_empty() {
                let _ = core_sim::chief_proposals::approve_proposal(
                    &mut app.world,
                    FactionId(PLAYER),
                    BandId(cohort.band_id),
                );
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
        crossings.push(
            app.world
                .query::<(&BandId, &LaborAllocation)>()
                .iter(&app.world)
                .filter_map(|(id, allocation)| {
                    allocation.crossing_row.clone().map(|key| (id.0, key))
                })
                .collect(),
        );
    }
    (turns, crossings)
}

fn duskmere(turn: &[sim_schema::PopulationCohortState]) -> &sim_schema::PopulationCohortState {
    turn.iter()
        .find(|c| c.name == DUSKMERE)
        .expect("the scenario has Duskmere")
}

#[test]
fn the_bench_is_not_crewed_out_of_the_parties_already_sent_far() {
    let (turns, crossings) = run_town_with_crossings();
    let queued = duskmere(&turns[FIRST_QUEUE_TURN as usize - 1]);
    assert!(
        !queued.bench.orders.is_empty(),
        "turn {FIRST_QUEUE_TURN}: auto-craft has queued the basket order"
    );
    let far: Vec<_> = queued
        .labor_assignments
        .iter()
        .filter(|row| row.kind == "forage" && row.party_workers > 0)
        .collect();
    assert!(
        far.len() > MIN_FAR_PARTIES,
        "turn {FIRST_QUEUE_TURN}: the chief posted a crowd of far parties ({} rows)",
        far.len()
    );
    assert!(
        queued.homeward_workers <= MAX_WALKERS_WHEN_THE_ORDER_IS_QUEUED,
        "turn {FIRST_QUEUE_TURN}: {} hands walking home - the bench cut the far parties",
        queued.homeward_workers
    );
    let crossing = crossings[FIRST_QUEUE_TURN as usize - 1].get(&queued.band_id);
    let (unexcused, partly_staffed) =
        short_rows(crossing, queued.idle_workers, far.iter().copied());
    assert!(
        partly_staffed == 0 || queued.idle_workers == 0,
        "turn {FIRST_QUEUE_TURN}: {partly_staffed} far rows are partly staffed with {} free hands",
        queued.idle_workers
    );
    if let Some(row) = unexcused.first() {
        panic!(
            "turn {FIRST_QUEUE_TURN}: the far row at ({},{}) holds {} of its hold crew {}",
            row.target_x, row.target_y, row.workers, row.hold_crew
        );
    }
}

#[test]
fn a_listed_food_row_is_crewed_to_its_hold_crew_on_every_turn_the_bench_has_crafters() {
    let (turns, crossings) = run_town_with_crossings();
    let mut checked = 0;
    for (index, turn) in turns.iter().enumerate() {
        for band in turn {
            if band.bench.workers == 0 {
                continue;
            }
            let rows: Vec<_> = band
                .labor_assignments
                .iter()
                .filter(|row| row.order_kind == FOOD_ORDER && row.hold_crew > 0)
                .collect();
            checked += rows.len();
            let (unexcused, partly_staffed) = short_rows(
                crossings[index].get(&band.band_id),
                band.idle_workers,
                rows.iter().copied(),
            );
            assert!(
                partly_staffed == 0 || band.idle_workers == 0,
                "turn {} {}: {partly_staffed} chief rows are partly staffed with {} free hands",
                index + 1,
                band.name,
                band.idle_workers
            );
            if let Some(row) = unexcused.first() {
                panic!(
                    "turn {} {}: the chief's {} row at ({},{}) holds {} of its hold crew {} with {} crafters",
                    index + 1,
                    band.name,
                    row.kind,
                    row.target_x,
                    row.target_y,
                    row.workers,
                    row.hold_crew,
                    band.bench.workers
                );
            }
        }
    }
    assert!(
        checked > 0,
        "some chief row was checked beside a working bench"
    );
}

#[test]
fn the_bench_still_crafts_baskets_once_the_chief_has_left_it_room() {
    let turns = run_town();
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
        "some turn: Duskmere's bench has crafters (not the 2 the trim left it) and the basket order has items in flight"
    );
}

/// The most food-row heads Duskmere may lose turn on turn as its basket order is queued and sized
/// (a share of the heads the turn before, and one patch's crew besides): the chief working 99 hands
/// across 17 patches saw them fall to 9 by the sixth turn when the order netted every forager's
/// crafters off his head budget.
const FOOD_HEADS_KEPT_SHARE: f32 = 0.6;
/// One patch's hold crew, the slack a single retired patch is allowed.
const ONE_PATCHS_CREW: u32 = 3;

/// **A BASKET ORDER NEVER MAKES THE CHIEF RETIRE THE PATCHES HE WORKS**: Duskmere's chief food rows keep
/// most of their heads turn on turn across the turns the order is queued, sized and crewed.
#[test]
fn a_basket_order_never_walks_the_chiefs_food_rows_home() {
    let turns = run_town();
    let heads = |turn: &[sim_schema::PopulationCohortState]| -> u32 {
        duskmere(turn)
            .labor_assignments
            .iter()
            .filter(|row| row.order_kind == FOOD_ORDER)
            .map(|row| row.workers)
            .sum()
    };
    let mut ordered = 0;
    for index in 1..turns.len() {
        let before = heads(&turns[index - 1]);
        let now = heads(&turns[index]);
        let band = duskmere(&turns[index]);
        eprintln!(
            "turn {} Duskmere: food heads {before} -> {now}, {} walking home, bench {} crafters, orders {}",
            index + 1,
            band.homeward_workers,
            band.bench.workers,
            band.bench.orders.len()
        );
        if band.bench.orders.is_empty() {
            continue;
        }
        ordered += 1;
        let kept = (before as f32 * FOOD_HEADS_KEPT_SHARE) as u32;
        assert!(
            now + ONE_PATCHS_CREW >= kept,
            "turn {}: the food rows fell {before} -> {now} beside a basket order",
            index + 1
        );
    }
    assert!(
        ordered > 0,
        "**LIVENESS**: some turn Duskmere held a basket order"
    );
}
