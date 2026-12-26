//! **CLOSEST SITE FIRST, EACH FULLY FUNDED** (`.claude/rules/core_sim/work-party.md` -> "Closest site
//! first, each fully funded"): the band's hands go to the work site nearest camp until it holds every hand
//! it can use, then to the next; when the hands run out the farther sites get nothing.
//!
//! The unit-level cases drive the one deal ([`core_sim::staffing::staff_band`]) over hand-built inputs;
//! the town case runs the shipped scenario and reads the published frame.

use std::collections::BTreeMap;
use std::sync::Arc;

use core_sim::grid_utils::hex_distance_wrapped;
use core_sim::scenario::{build_scenario_world, parse_scenario, ScenarioContext};
use core_sim::staffing::{staff_band, staff_band_short_of_food, ReachTarget, StaffRowInput};
use core_sim::{
    build_test_app, run_turn, BandId, EquipmentConfigHandle, FactionId, SourcePriority,
};

/// What one bare hand takes from a forage site in a turn.
const TAKE_PER_HAND: f32 = 1.0;
/// The take a site gives at most (its useful take): five hands' worth.
const USEFUL_TAKE: f32 = 5.0;
/// The take that holds a site (its steady crew): three hands' worth, short of what it could use.
const STEADY_TAKE: f32 = 3.0;
/// The hands a forage site's steady crew is (`STEADY_TAKE / TAKE_PER_HAND`).
const STEADY_CREW: u32 = 3;
/// The hands a forage site can use (`USEFUL_TAKE / TAKE_PER_HAND`).
const SITE_CREW: u32 = 5;
/// A bench order's crew cap in the bench case.
const BENCH_CAP: u32 = 3;
/// A build's builder cap in the build cases.
const BUILD_CAP: u32 = 4;

fn site(distance: u32) -> StaffRowInput<'static> {
    StaffRowInput {
        new_site: false,
        food_site: false,
        kit_wants: Vec::new(),
        gear_makes: Vec::new(),
        crafters_per_item: 0,
        draws_down: false,
        priority: SourcePriority::Normal,
        max: None,
        keep_hands: 0.0,
        hold_take: STEADY_TAKE,
        reach: ReachTarget::Nothing,
        useful_take: USEFUL_TAKE,
        kit_items: Vec::new(),
        hands: Box::new(|target, _| Some(target / TAKE_PER_HAND)),
        bare_can_work: true,
        distance,
        is_build: false,
        is_bench: false,
        spare_hands_only: false,
        kitless: false,
        tile: None,
        whole_hands: false,
        sustained: None,
        levy: false,
    }
}

fn build(distance: u32, cap: u32) -> StaffRowInput<'static> {
    StaffRowInput {
        max: Some(cap),
        useful_take: 0.0,
        hold_take: 0.0,
        is_build: true,
        kitless: true,
        ..site(distance)
    }
}

fn bench_order(cap: u32) -> StaffRowInput<'static> {
    StaffRowInput {
        max: Some(cap),
        useful_take: 0.0,
        hold_take: 0.0,
        is_bench: true,
        ..site(0)
    }
}

fn deal(rows: &[StaffRowInput<'_>], pool: u32) -> Vec<u32> {
    let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    staff_band(rows, pool, &mut shelf)
        .iter()
        .map(|crew| crew.total())
        .collect()
}

#[test]
fn the_nearest_site_is_at_its_steady_crew_and_no_site_goes_past_it_while_hands_idle() {
    // Listed far to near, so row order cannot explain the result.
    let rows = [site(4), site(2), site(1)];
    // Too few hands for all three steady crews: d1 full, d2 the rest, d4 nothing.
    assert_eq!(deal(&rows, STEADY_CREW + 2), vec![0, 2, STEADY_CREW]);
    // Hands to spare: every site stops at its steady crew and the rest stay idle.
    assert_eq!(
        deal(&rows, 4 * SITE_CREW),
        vec![STEADY_CREW, STEADY_CREW, STEADY_CREW]
    );
}

#[test]
fn the_farthest_site_gets_nothing_when_the_hands_run_out() {
    let rows = [site(1), site(2), site(4)];
    assert_eq!(
        deal(&rows, 2 * STEADY_CREW),
        vec![STEADY_CREW, STEADY_CREW, 0]
    );
}

#[test]
fn a_bench_order_at_camp_is_crewed_in_full_before_any_work_site() {
    let rows = [site(1), bench_order(BENCH_CAP)];
    assert_eq!(deal(&rows, BENCH_CAP + 2), vec![2, BENCH_CAP]);
}

/// **A SPARE-ONLY BENCH ORDER IS DEALT LAST** (#1079): at camp and Low it would be dealt ahead of the band's other
/// Low sites; as a neighbour's or spare order it takes only the hands every site left.
#[test]
fn a_spare_only_bench_order_is_dealt_after_every_site() {
    let low = |row: StaffRowInput<'static>| StaffRowInput {
        priority: SourcePriority::Low,
        ..row
    };
    let order = |spare| StaffRowInput {
        spare_hands_only: spare,
        ..low(bench_order(BENCH_CAP))
    };
    let rows = |spare| [low(site(1)), order(spare)];
    assert_eq!(
        deal(&rows(false), STEADY_CREW),
        vec![0, BENCH_CAP.min(STEADY_CREW)],
        "liveness: an ordinary Low order takes the camp hands first"
    );
    assert_eq!(deal(&rows(true), STEADY_CREW), vec![STEADY_CREW, 0]);
    assert_eq!(
        deal(&rows(true), STEADY_CREW + 2),
        vec![STEADY_CREW, 2],
        "it works with the hands left over"
    );
}

#[test]
fn a_build_that_cannot_progress_gets_nobody_and_the_next_site_is_funded() {
    let stalled = StaffRowInput {
        max: Some(0),
        ..build(1, BUILD_CAP)
    };
    let rows = [stalled, build(2, BUILD_CAP), site(3)];
    // Steady crews first (the site, 3), then the live build with what is left.
    assert_eq!(
        deal(&rows, STEADY_CREW + BUILD_CAP),
        vec![0, BUILD_CAP, STEADY_CREW]
    );
}

#[test]
fn a_worked_row_and_a_build_on_the_same_hex_are_each_funded_in_full() {
    let tile = glam::UVec2::new(3, 3);
    let row = StaffRowInput {
        tile: Some(tile),
        ..site(1)
    };
    let digging = StaffRowInput {
        tile: Some(tile),
        ..build(1, BUILD_CAP)
    };
    assert_eq!(
        deal(&[row, digging], STEADY_CREW + BUILD_CAP),
        vec![STEADY_CREW, BUILD_CAP]
    );
}

#[test]
fn a_hunt_with_no_spears_has_no_bare_hunters_and_its_steady_hands_craft_the_spears() {
    const SPEAR: &str = "spear";
    let hunt = || StaffRowInput {
        bare_can_work: false,
        kit_items: vec![(Arc::from(SPEAR), 1)],
        ..site(2)
    };
    let rows = [hunt(), bench_order(BENCH_CAP)];
    let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    shelf.insert(Arc::from(SPEAR), 0);
    let out = staff_band(&rows, STEADY_CREW + BENCH_CAP, &mut shelf);
    assert_eq!(out[0].total(), 0, "no bare hunters");
    assert_eq!(out[1].total(), BENCH_CAP, "the crafters take the hands");
    // Spears made: the hunters are on the hunt, armed.
    shelf.insert(Arc::from(SPEAR), STEADY_CREW);
    let out = staff_band(&rows[..1], STEADY_CREW + BENCH_CAP, &mut shelf);
    assert_eq!((out[0].kitted, out[0].bare), (STEADY_CREW, 0));
}

#[test]
fn a_fed_band_deals_a_build_before_a_new_food_site_and_a_short_band_the_reverse() {
    let new_food = StaffRowInput {
        new_site: true,
        draws_down: false,
        ..site(1)
    };
    let rows = [new_food, build(2, BUILD_CAP)];
    let deal_with = |short: bool| -> Vec<u32> {
        let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
        staff_band_short_of_food(&rows, BUILD_CAP, &mut shelf, short)
            .iter()
            .map(|crew| crew.total())
            .collect()
    };
    assert_eq!(deal_with(false), vec![0, BUILD_CAP]);
    assert_eq!(deal_with(true), vec![STEADY_CREW, BUILD_CAP - STEADY_CREW]);
}

const BASKET: &str = "basket";
/// The crafters one missing basket takes.
const CRAFTERS_PER_BASKET: u32 = 2;

/// A food site whose steady crew wants one basket a head.
fn basket_site(distance: u32) -> StaffRowInput<'static> {
    StaffRowInput {
        food_site: true,
        kit_wants: vec![(Arc::from(BASKET), 1)],
        ..site(distance)
    }
}

/// The bench order making baskets, crewed `CRAFTERS_PER_BASKET` a missing one.
fn basket_order(baskets: u32) -> StaffRowInput<'static> {
    StaffRowInput {
        gear_makes: vec![Arc::from(BASKET)],
        crafters_per_item: CRAFTERS_PER_BASKET,
        ..bench_order(baskets * CRAFTERS_PER_BASKET)
    }
}

fn deal_with_shelf(
    rows: &[StaffRowInput<'_>],
    pool: u32,
    baskets_on_shelf: u32,
    food_short: bool,
) -> Vec<u32> {
    let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    shelf.insert(Arc::from(BASKET), baskets_on_shelf);
    staff_band_short_of_food(rows, pool, &mut shelf, food_short)
        .iter()
        .map(|crew| crew.total())
        .collect()
}

#[test]
fn a_short_band_funds_its_far_food_site_whole_before_the_store_and_the_loom() {
    // Rows: the far food site, a stone store and a loom order at camp, the basket order the site's crew lacks.
    let store = StaffRowInput {
        food_site: false,
        ..site(0)
    };
    let rows = [
        basket_site(2),
        store,
        bench_order(BENCH_CAP),
        basket_order(STEADY_CREW),
    ];
    let kit_crafters = STEADY_CREW * CRAFTERS_PER_BASKET;
    // The hands cover the site's kit crafters and its steady crew and nothing else.
    assert_eq!(
        deal_with_shelf(&rows, kit_crafters + STEADY_CREW, 0, true),
        vec![STEADY_CREW, 0, 0, kit_crafters]
    );
    // Not short: the store and the loom stand at camp, so they come first and the site waits.
    assert_eq!(
        deal_with_shelf(&rows, STEADY_CREW + BENCH_CAP, 0, false),
        vec![0, STEADY_CREW, BENCH_CAP, 0]
    );
}

#[test]
fn a_far_food_sites_basket_crafters_are_dealt_in_its_slot_after_a_nearer_sites_crew() {
    // The near site takes the baskets on the shelf; the far one lacks its own, so its crafters follow the near crew.
    let near = StaffRowInput {
        kit_items: vec![(Arc::from(BASKET), 1)],
        ..basket_site(1)
    };
    let rows = [near, basket_site(3), basket_order(STEADY_CREW)];
    let kit_crafters = STEADY_CREW * CRAFTERS_PER_BASKET;
    // Too few hands: the near crew first (armed), then the far site's crafters, the far crew not at all.
    assert_eq!(
        deal_with_shelf(&rows, STEADY_CREW + 2, STEADY_CREW, false),
        vec![STEADY_CREW, 0, 2]
    );
    // Enough: the far site's crafters, then its crew.
    assert_eq!(
        deal_with_shelf(&rows, 2 * STEADY_CREW + kit_crafters, STEADY_CREW, false),
        vec![STEADY_CREW, STEADY_CREW, kit_crafters]
    );
}

#[test]
fn the_players_priority_group_comes_before_distance() {
    let high = StaffRowInput {
        priority: SourcePriority::High,
        ..site(4)
    };
    let rows = [site(1), high];
    assert_eq!(deal(&rows, STEADY_CREW), vec![0, STEADY_CREW]);
}

// ---------------------------------------------------------------------------------------------
// The town scenario
// ---------------------------------------------------------------------------------------------

const SCENARIO: &str = include_str!("../scenarios/settlement_town_playtest.json");
const PLAYER: u32 = 0;
/// Turns the town runs with every offer approved.
const TURNS: u32 = 10;
/// The map width of the scenario.
const WIDTH: u32 = 80;
/// Duskmere's camp, and the river garden one hex out it works by turn 5.
const DUSKMERE_CAMP: (u32, u32) = (13, 14);
const RIVER_GARDEN: (u32, u32) = (12, 13);
const GARDEN_BY_TURN: usize = 5;

fn frame_of(app: &mut bevy::prelude::App) -> sim_schema::WorldSnapshot {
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

fn uvec(x: u32, y: u32) -> bevy::math::UVec2 {
    bevy::math::UVec2::new(x, y)
}

#[test]
fn in_the_town_no_site_has_hands_while_a_closer_one_is_short() {
    let mut app = build_test_app();
    app.world.insert_resource(EquipmentConfigHandle::default());
    let plan = parse_scenario(SCENARIO, &ScenarioContext::from_world(&app.world)).expect("parses");
    build_scenario_world(&mut app, &plan).expect("loads");
    let mut garden_worked_by_turn = false;
    let mut checked = 0;
    let mut held: std::collections::BTreeMap<(u64, u32, u32), u32> = Default::default();
    for turn in 1..=TURNS as usize {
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
        let mut now_held = std::collections::BTreeMap::new();
        for cohort in frame
            .populations
            .iter()
            .filter(|c| c.faction == PLAYER && !c.is_expedition)
        {
            let camp = uvec(cohort.current_x, cohort.current_y);
            // Source rows with a standing site: forage and hunt rows (a hunt row's x,y is its herd's tile).
            let rows: Vec<_> = cohort
                .labor_assignments
                .iter()
                .filter(|row| row.kind == "forage" || row.kind == "hunt")
                .filter(|row| row.useful_crew > 0)
                // A row bare hands cannot work, waiting on gear, is not short of hands.
                .filter(|row| !row.bare_idle)
                // A hunt row's own x,y is not its herd's tile; only a posted party names where the
                // herd stands (`party_x`, `party_y`), so a hunt row with no party is not compared.
                .filter(|row| row.kind == "forage" || row.party_workers > 0)
                .map(|row| {
                    let site = if row.kind == "hunt" {
                        uvec(row.party_x, row.party_y)
                    } else {
                        uvec(row.target_x, row.target_y)
                    };
                    (row, hex_distance_wrapped(camp, site, WIDTH, true))
                })
                .collect();
            if turn <= GARDEN_BY_TURN
                && (cohort.current_x, cohort.current_y) == DUSKMERE_CAMP
                && rows
                    .iter()
                    .any(|(row, _)| (row.target_x, row.target_y) == RIVER_GARDEN && row.workers > 0)
            {
                garden_worked_by_turn = true;
            }
            for (far, far_distance) in &rows {
                for (near, near_distance) in &rows {
                    if near_distance < far_distance && near.priority == far.priority {
                        checked += 1;
                        let shortfall = near.useful_crew.saturating_sub(near.workers);
                        if shortfall == 0 || far.workers == 0 {
                            continue;
                        }
                        // A closer site may be short only by the hands physically away (walking
                        // home): they are in nobody's pool this turn.
                        assert!(
                            shortfall <= cohort.homeward_workers,
                            "turn {turn} {}: the site at ({},{}) distance {near_distance} is short \
                             {shortfall} of its crew {} with only {} hands away, while the site at \
                             ({},{}) distance {far_distance} holds {}",
                            cohort.name,
                            near.target_x,
                            near.target_y,
                            near.useful_crew,
                            cohort.homeward_workers,
                            far.target_x,
                            far.target_y,
                            far.workers
                        );
                        // And no farther site gains hands while the closer one is short.
                        let before = held.get(&(cohort.band_id, far.target_x, far.target_y));
                        assert!(
                            far.workers <= before.copied().unwrap_or(0),
                            "turn {turn} {}: the site at ({},{}) distance {far_distance} gained hands \
                             ({} -> {}) while the closer site at ({},{}) is short",
                            cohort.name,
                            far.target_x,
                            far.target_y,
                            before.copied().unwrap_or(0),
                            far.workers,
                            near.target_x,
                            near.target_y
                        );
                    }
                }
            }
            for (row, _) in &rows {
                now_held.insert((cohort.band_id, row.target_x, row.target_y), row.workers);
            }
        }
        held = now_held;
    }
    assert!(checked > 0, "**LIVENESS**: some near/far pair was compared");
    assert!(
        garden_worked_by_turn,
        "Duskmere works the river garden one hex out by turn {GARDEN_BY_TURN}"
    );
}
