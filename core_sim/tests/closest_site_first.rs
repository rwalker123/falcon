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

const SPEAR: &str = "spear";
/// The crafters one missing spear takes.
const CRAFTERS_PER_SPEAR: u32 = 2;
/// The spears on the shelf, and the hunters of a far party that stand armed with them.
const ARMED_PARTY: u32 = 9;
/// The steady crew the raised goal asks of the far hunt.
const RAISED_HOLD_CREW: u32 = 14;
/// The nearer sites' hands, and the gear orders' crew cap, as in the playtest band.
const NEAR_CREWS: u32 = 11;
const GEAR_CAP: u32 = 11;
/// The hands the band has left for the hunt and the gear once the nearer sites are crewed.
const HANDS_PAST_THE_NEAR_SITES: u32 = 13;

/// A far hunt that no bare hand can work, whose steady crew wants a spear a head.
fn spear_hunt(distance: u32, hold_crew: u32) -> StaffRowInput<'static> {
    StaffRowInput {
        food_site: true,
        bare_can_work: false,
        kit_wants: vec![(Arc::from(SPEAR), 1)],
        kit_items: vec![(Arc::from(SPEAR), 1)],
        hold_take: hold_crew as f32,
        useful_take: hold_crew as f32,
        ..site(distance)
    }
}

/// The bench order making spears, crewed `CRAFTERS_PER_SPEAR` a missing one, up to `GEAR_CAP`.
fn spear_order() -> StaffRowInput<'static> {
    StaffRowInput {
        gear_makes: vec![Arc::from(SPEAR)],
        crafters_per_item: CRAFTERS_PER_SPEAR,
        ..bench_order(GEAR_CAP)
    }
}

/// The band's rows: a near site crewed with `NEAR_CREWS`, the far hunt at the raised hold crew, the spear order.
fn far_hunt_rows() -> [StaffRowInput<'static>; 3] {
    let near = StaffRowInput {
        food_site: true,
        hold_take: NEAR_CREWS as f32,
        useful_take: NEAR_CREWS as f32,
        ..site(2)
    };
    [near, spear_hunt(3, RAISED_HOLD_CREW), spear_order()]
}

fn deal_spears(rows: &[StaffRowInput<'_>], pool: u32) -> Vec<u32> {
    let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    shelf.insert(Arc::from(SPEAR), ARMED_PARTY);
    staff_band_short_of_food(rows, pool, &mut shelf, true)
        .iter()
        .map(|crew| crew.total())
        .collect()
}

/// **A SITE'S GEAR CRAFTERS COME OFF ITS BARE HEADS, NEVER OFF A HEAD THE SHELF ARMS**: a far hunt that
/// stands armed with nine spears has its steady crew raised to fourteen. The five heads it lacks spears for
/// cannot work bare, so they are the crafters' (ten, two a spear); but the nine armed hunters keep their
/// places, and the bench gets what the pool has left past them. No hand is committed twice.
#[test]
fn a_far_hunts_gear_crafters_never_displace_the_hunters_the_shelf_arms() {
    let rows = far_hunt_rows();
    let pool = NEAR_CREWS + HANDS_PAST_THE_NEAR_SITES;
    let crews = deal_spears(&rows, pool);
    assert_eq!(
        crews,
        vec![
            NEAR_CREWS,
            ARMED_PARTY,
            HANDS_PAST_THE_NEAR_SITES - ARMED_PARTY
        ],
        "the near crew, the nine armed hunters, and the crafters the rest allows"
    );
    assert!(crews.iter().sum::<u32>() <= pool, "no hand is dealt twice");
}

/// The same band with hands to spare deals as it always did: the crafters of the missing spears (two a spear,
/// the order's cap), then every hunter the shelf arms.
#[test]
fn an_ample_pool_deals_the_gear_slot_whole_as_before() {
    let rows = far_hunt_rows();
    let missing = RAISED_HOLD_CREW - ARMED_PARTY;
    let pool = NEAR_CREWS + ARMED_PARTY + GEAR_CAP + 5;
    assert_eq!(
        deal_spears(&rows, pool),
        vec![NEAR_CREWS, ARMED_PARTY, GEAR_CAP],
        "ample hands: the {missing} missing spears' crafters up to the cap, and the armed party whole"
    );
}

/// A hunt with no spears at all arms nobody: nothing is held back and its hands craft them (the slot as before).
#[test]
fn a_hunt_the_shelf_arms_for_nobody_holds_nothing_back() {
    let rows = far_hunt_rows();
    let mut shelf: BTreeMap<Arc<str>, u32> = BTreeMap::new();
    shelf.insert(Arc::from(SPEAR), 0);
    let crews: Vec<u32> = staff_band_short_of_food(&rows, NEAR_CREWS + GEAR_CAP, &mut shelf, true)
        .iter()
        .map(|crew| crew.total())
        .collect();
    assert_eq!(crews, vec![NEAR_CREWS, 0, GEAR_CAP]);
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

/// **A REPAIR IS A BUILD LIKE ANY OTHER, SO THE PLAYER'S PRIORITY ORDERS IT AMONG THEM.** The sim
/// declares a slipped rung's repair and marks it; the mark never reaches the deal, so a repair row
/// is the same `is_build` row an ordered build is. With one builder's worth of hands, whichever of
/// the two sits at the higher priority is crewed, and the reverse.
#[test]
fn a_high_priority_build_is_crewed_ahead_of_a_normal_one_and_the_reverse() {
    const ONE_BUILDER: u32 = 1;
    const FAR: u32 = 4;
    const NEAR: u32 = 1;
    let high_far = StaffRowInput {
        priority: SourcePriority::High,
        ..build(FAR, ONE_BUILDER)
    };
    let rows = [build(NEAR, ONE_BUILDER), high_far];
    assert_eq!(
        deal(&rows, ONE_BUILDER),
        vec![0, ONE_BUILDER],
        "the High build is dealt the only hand, though the Normal one is nearer"
    );
    let high_near = StaffRowInput {
        priority: SourcePriority::High,
        ..build(NEAR, ONE_BUILDER)
    };
    let rows = [high_near, build(FAR, ONE_BUILDER)];
    assert_eq!(deal(&rows, ONE_BUILDER), vec![ONE_BUILDER, 0]);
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

// ---------------------------------------------------------------------------------------------
// The command path: a raised food goal never cuts the armed party that already hunts
// ---------------------------------------------------------------------------------------------

const GOAL_BEFORE: u32 = 20;
const GOAL_RAISED: u32 = 26;
/// The working-age hands the chief's band starts with: more than any crew, so the party grows to its steady size.
const MANY_HANDS: f32 = 40.0;
/// Turns the far party takes to stand and settle at its steady crew.
const TURNS_TO_STAND: usize = 3;
/// Hands left past the party when the band is cut to size: enough for a few crafters, not for the gear order's cap.
const HANDS_PAST_THE_PARTY: u32 = 3;
/// The herd the party hunts, the species the playtest band's hunters were sent after.
const FAR_HERD_SPECIES: &str = "Steppe Runners";
/// The band's per-turn need, and the turns of food its larder holds when the goal is raised.
const NEED: f32 = 6.5;
const TURNS_OF_FOOD: f32 = 14.0;

/// A led band hunting one far herd of `FAR_HERD_SPECIES` past the apron: the chief's food order at
/// [`GOAL_BEFORE`], the party standing, the band holding a spear and a sled for every hunter, and the working
/// hands cut to the party and [`HANDS_PAST_THE_PARTY`] more. Returns the world, the band and the party's size.
fn band_with_a_standing_far_party() -> (bevy::prelude::App, bevy::prelude::Entity, u32) {
    use bevy::prelude::{Entity, With};
    use core_sim::{
        scalar_from_f32, BandEquipment, BandLeader, BandLeadership, BandOrder, ForageRegistry,
        HerdRegistry, LaborAllocation, LaborConfigHandle, LeaderKind, OrderOwner, PopulationCohort,
        ResidentBand, SimulationConfig, SupplyNetworkConfigHandle, Tile, TileRegistry,
    };
    let mut app = build_test_app();
    app.update();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    {
        let mut handle = app.world.resource_mut::<LaborConfigHandle>();
        let mut config = (*handle.0).clone();
        config.band_orders.ordered_kinds = vec!["food".to_string()];
        handle.0 = Arc::new(config);
    }
    {
        // The chief only lists a source inside the band's local range.
        let mut handle = app.world.resource_mut::<SupplyNetworkConfigHandle>();
        let mut config = (*handle.0).clone();
        config.reach_tiles = config.reach_tiles.max(WIDE_LOCAL_RANGE);
        config.reach_tiles_with_messengers =
            config.reach_tiles_with_messengers.max(WIDE_LOCAL_RANGE);
        config.reach_tiles_in_tribe = config.reach_tiles_in_tribe.max(WIDE_LOCAL_RANGE);
        handle.0 = Arc::new(config);
    }
    let band = {
        let mut query = app.world.query_filtered::<Entity, With<ResidentBand>>();
        query.iter(&app.world).next().expect("a resident band")
    };
    app.world.entity_mut(band).insert(BandLeadership {
        leader: Some(BandLeader {
            id: core_sim::LeaderId(1),
            name: "Ash".to_string(),
            kind: LeaderKind::Chief,
            since_turn: 0,
        }),
        ..Default::default()
    });
    app.world.resource_mut::<ForageRegistry>().patches.clear();
    // One far herd, one hex past the apron (a walk the flesh survives), full of animals.
    let (camp, width, height, wrap) = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        let camp = app.world.get::<Tile>(cohort.current_tile).unwrap().position;
        let registry = app.world.resource::<TileRegistry>();
        (
            camp,
            registry.width,
            registry.height,
            app.world
                .resource::<SimulationConfig>()
                .map_topology
                .wrap_horizontal,
        )
    };
    let apron = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .band_work_range;
    let far = (0..height)
        .flat_map(|y| (0..width).map(move |x| bevy::math::UVec2::new(x, y)))
        .find(|tile| hex_distance_wrapped(camp, *tile, width, wrap) == apron + 1)
        .expect("a tile one hex past the apron");
    {
        let mut herds = app.world.resource_mut::<HerdRegistry>();
        let mut herd = herds
            .herds
            .iter()
            .find(|herd| herd.species == FAR_HERD_SPECIES)
            .expect("the world carries the species")
            .clone();
        herd.current_pos = far;
        herd.biomass = herd.carrying_capacity;
        herds.herds = vec![herd];
    }
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .orders
        .insert(
            "food".to_string(),
            BandOrder {
                target: GOAL_BEFORE,
                priority: SourcePriority::Normal,
                owner: OrderOwner::Chief,
            },
        );
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.working = scalar_from_f32(MANY_HANDS);
        cohort.last_food_need = NEED;
        cohort
            .stores
            .reset_food("fresh_plant", scalar_from_f32(NEED * TURNS_OF_FOOD));
    }
    let mut stocked = BandEquipment::default();
    stocked.stock("spears", MANY_HANDS as u32, "plain", None);
    stocked.stock("sled", MANY_HANDS as u32, "plain", None);
    *app.world.get_mut::<BandEquipment>(band).unwrap() = stocked;
    core_sim::staffing::restaff_band(&mut app.world, band);
    for _ in 0..TURNS_TO_STAND {
        run_turn(&mut app);
    }
    let party = hunt_row(&app, band).2;
    // The band holds exactly the gear for the party and has hands for it and a few more.
    let mut stocked = BandEquipment::default();
    stocked.stock("spears", party, "plain", None);
    stocked.stock("sled", party, "plain", None);
    *app.world.get_mut::<BandEquipment>(band).unwrap() = stocked;
    app.world.get_mut::<PopulationCohort>(band).unwrap().working =
        scalar_from_f32((party + HANDS_PAST_THE_PARTY) as f32);
    (app, band, party)
}

/// How far out the chief may list a source in these worlds.
const WIDE_LOCAL_RANGE: u32 = 12;

/// The hunt row: `(workers, hold crew, party hands, food income last turn)`.
fn hunt_row(app: &bevy::prelude::App, band: bevy::prelude::Entity) -> (u32, u32, u32, f32) {
    let allocation = app.world.get::<core_sim::LaborAllocation>(band).unwrap();
    let (index, row) = allocation
        .assignments
        .iter()
        .enumerate()
        .find(|(_, row)| matches!(row.target, core_sim::LaborTarget::Hunt { .. }))
        .expect("the band hunts the far herd");
    (
        row.workers,
        row.staffing.hold_crew,
        row.party.as_ref().map_or(0, |party| party.workers),
        allocation.last_yields.get(index).map_or(0.0, |y| y.actual),
    )
}

fn walking_home(app: &bevy::prelude::App, band: bevy::prelude::Entity) -> u32 {
    app.world
        .get::<core_sim::LaborAllocation>(band)
        .unwrap()
        .walking_home()
}

/// **A RAISED FOOD GOAL NEVER CUTS THE ARMED PARTY THAT HUNTS**: the goal asks a bigger steady crew of the far
/// hunt, which lacks spears for the extra heads, so the chief's gear order grows. Its crafters come off the
/// heads the party's own spears do not arm - the armed hunters stay, nobody walks home, no hand is committed
/// twice, and the next turn's food from the hunt is not less than it would have been without the command.
#[test]
fn raising_the_food_goal_leaves_the_armed_far_party_hunting_and_the_food_coming() {
    let (mut control, band, party) = band_with_a_standing_far_party();
    let (mut raised, _, _) = band_with_a_standing_far_party();
    assert!(party > 0, "**LIVENESS**: a far party stands");
    let before_walkers = walking_home(&raised, band);

    core_sim::logistics_commands::apply_band_goal(
        &mut raised.world,
        FactionId(0),
        BandId(1),
        "provisions",
        GOAL_RAISED,
    )
    .expect("the goal is accepted");

    let (workers, hold, _, _) = hunt_row(&raised, band);
    assert!(
        hold > party,
        "**LIVENESS**: the raised goal asks a bigger steady crew ({hold}) than the {party} the spears arm"
    );
    assert!(
        workers >= party,
        "the {party} armed hunters stay on the herd: {workers} do"
    );
    assert_eq!(
        walking_home(&raised, band),
        before_walkers,
        "nobody is sent home by the command"
    );
    let allocation = raised.world.get::<core_sim::LaborAllocation>(band).unwrap();
    let people = party + HANDS_PAST_THE_PARTY;
    assert!(
        allocation.assigned_total() + walking_home(&raised, band) <= people,
        "no hand is committed twice: {} at work + {} walking for {people} people",
        allocation.assigned_total(),
        walking_home(&raised, band)
    );

    run_turn(&mut raised);
    run_turn(&mut control);
    let (_, _, _, income_raised) = hunt_row(&raised, band);
    let (_, _, _, income_control) = hunt_row(&control, band);
    assert!(
        income_raised + f32::EPSILON >= income_control,
        "the hunt brings in {income_raised} after the command, {income_control} without it"
    );
}
