//! A band's chief keeps an ordered material on hand (#860 / #874, `.claude/rules/core_sim/work-party.md`
//! -> "A chief keeps an ordered material on hand"). An order belongs to a band that has a leader: the
//! chief takes over every ordered kind when he arrives, the player can take a kind back ("Crew it
//! yourself") and hand it to him again.

use std::collections::BTreeMap;

use bevy::prelude::{App, Entity, UVec2, With};
use core_sim::extraction::{
    deposit_rung_span, tile_deposit_capacity, DepositRegistry, DepositSource,
};
use core_sim::keep_on_hand::{claim_order, release_order};
use core_sim::shipped;
use core_sim::work_party::HomewardWalk;
use core_sim::{
    build_test_app, scalar_from_f32, BandLeadership, BandOrder, CommandEventLog,
    ExtractionConfigHandle, LaborAllocation, LaborConfigHandle, LaborTarget, LadderConfigHandle,
    LeaderKind, MaterialsConfigHandle, OrderOwner, PopulationCohort, ResidentBand,
    SimulationConfig, SourcePriority, Tile, TileRegistry,
};
use sim_schema::TerrainType;

const STONE: &str = "stone";
const WOOD: &str = "wood";
/// Rock that holds a body of stone and no timber.
const ROCK: TerrainType = TerrainType::AlpineMountain;
/// A target well above anything the fixture band stores.
/// Ground that holds no stone, so the camp itself is no candidate.
const BARREN: TerrainType = TerrainType::DeepOcean;
const A_BIG_TARGET: u32 = 500;

/// **The target whose deficit asks `want` units a turn of a store at nothing on hand** - the want is
/// `deficit x store_refill_aggressiveness` (`work-party.md`, "Closest site first").
fn deficit_for(want: f32) -> u32 {
    let aggressiveness = core_sim::LaborConfig::builtin().store_refill_aggressiveness;
    (want / aggressiveness).ceil() as u32
}

/// A world whose band has a chief already: the first managing pass is his arrival.
fn world() -> (App, Entity, UVec2) {
    let (mut app, band, camp) = leaderless_world();
    give_a_leader(&mut app, band);
    (app, band, camp)
}

/// Name the kinds a chief takes orders for; the stone tests run on a stone-only config so the timber
/// the same rock may hold does not add rows to what they count.
fn ordered(app: &mut App, kinds: &[&str]) {
    let mut handle = app.world.resource_mut::<LaborConfigHandle>();
    let mut config = (*handle.0).clone();
    config.band_orders.ordered_kinds = kinds.iter().map(|kind| kind.to_string()).collect();
    handle.0 = std::sync::Arc::new(config);
}

/// A world whose band crews by hand: no leader, so no order exists and nothing is managed.
fn leaderless_world() -> (App, Entity, UVec2) {
    let mut app = build_test_app();
    app.update();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let (band, tile) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &PopulationCohort), With<ResidentBand>>();
        let (band, cohort) = query.iter(&app.world).next().expect("a resident band");
        (band, cohort.current_tile)
    };
    let camp = app.world.get::<Tile>(tile).expect("camp tile").position;
    app.world.entity_mut(band).remove::<BandLeadership>();
    ordered(&mut app, &[STONE]);
    (app, band, camp)
}

fn give_a_leader(app: &mut App, band: Entity) {
    core_sim::give_band_leader(&mut app.world, band, Some("Ash"), LeaderKind::Chief, 0);
}

fn reground(app: &mut App, at: UVec2, terrain: TerrainType) {
    let entity = app
        .world
        .resource::<TileRegistry>()
        .index(at.x, at.y)
        .expect("on the map");
    app.world.get_mut::<Tile>(entity).expect("tile").terrain = terrain;
}

/// Every tile holds no stone, so only the tiles a test regrounds are candidates.
fn bare_the_map(app: &mut App) {
    let mut tiles = app.world.query::<&mut Tile>();
    for mut tile in tiles.iter_mut(&mut app.world) {
        tile.terrain = BARREN;
    }
}

/// The chief's stone order at `target`, then a restaff (the managing pass).
fn keep(app: &mut App, band: Entity, target: u32) {
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("allocation")
        .orders
        .insert(
            STONE.to_string(),
            BandOrder {
                target,
                priority: SourcePriority::Normal,
                owner: OrderOwner::Chief,
            },
        );
    core_sim::staffing::restaff_band(&mut app.world, band);
}

fn stone_order(app: &App, band: Entity) -> BandOrder {
    *app.world
        .get::<LaborAllocation>(band)
        .expect("allocation")
        .order_for(STONE)
        .expect("a stone order")
}

fn stone_rows(app: &App, band: Entity) -> Vec<(UVec2, u32)> {
    app.world
        .get::<LaborAllocation>(band)
        .expect("allocation")
        .assignments
        .iter()
        .filter_map(|row| match &row.target {
            LaborTarget::Extract { tile, material, .. } if material == STONE => {
                Some((*tile, row.staffing.total()))
            }
            _ => None,
        })
        .collect()
}

fn bank_stone(app: &mut App, band: Entity, amount: f32) {
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let config = app.world.resource::<ExtractionConfigHandle>().get();
    let readings: BTreeMap<String, f32> = config
        .deposit(STONE)
        .and_then(|def| def.terrain(ROCK))
        .expect("stone on rock")
        .characteristics
        .clone();
    let key = materials
        .band_key(STONE, &readings)
        .expect("stone is rated");
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("cohort")
        .stores
        .deposit_material(STONE, key, scalar_from_f32(amount), &readings);
}

/// Seat a working on `tile` at the top of `rung`.
fn seat(app: &mut App, tile: UVec2, rung: core_sim::RungId) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let config = app.world.resource::<ExtractionConfigHandle>().get();
    let entity = app
        .world
        .resource::<TileRegistry>()
        .index(tile.x, tile.y)
        .expect("tile");
    let capacity = tile_deposit_capacity(&config, STONE, app.world.get::<Tile>(entity).expect("t"));
    let mut working =
        DepositSource::opening(tile, STONE, capacity, shipped::root_standing(rung.branch));
    let (base, width) = deposit_rung_span(rung, &ladder);
    working.set_ladder_position(base + width, &ladder, rung.branch);
    app.world.resource_mut::<DepositRegistry>().insert(working);
}

#[test]
fn below_the_target_a_dig_row_is_placed_and_staffed_and_at_target_nobody_digs() {
    let (mut app, band, camp) = world();
    reground(&mut app, camp, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    let rows = stone_rows(&app, band);
    assert_eq!(rows.len(), 1, "one dig row per band per mined material");
    assert!(
        rows[0].1 > 0,
        "**LIVENESS**: a deficit sends diggers: {rows:?}"
    );

    bank_stone(&mut app, band, A_BIG_TARGET as f32);
    core_sim::staffing::restaff_band(&mut app.world, band);
    let rows = stone_rows(&app, band);
    assert_eq!(rows.len(), 1, "the row stands at target");
    assert_eq!(rows[0].1, 0, "at target nobody digs: {rows:?}");
}

/// **ARRIVAL**: the first managing pass over a band with a leader gives it the stone order at the
/// configured starting target, owned by the chief, and queues the announcement.
#[test]
fn a_chiefs_arrival_creates_the_stone_order_at_the_starting_target() {
    let (mut app, band, camp) = leaderless_world();
    ordered(&mut app, &[STONE, WOOD]);
    reground(&mut app, camp, ROCK);
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(
        app.world
            .get::<LaborAllocation>(band)
            .unwrap()
            .orders
            .is_empty(),
        "no leader, no order"
    );
    give_a_leader(&mut app, band);
    core_sim::staffing::restaff_band(&mut app.world, band);
    let order = stone_order(&app, band);
    let opening = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .band_orders
        .starting_target_for(STONE)
        .expect("stone opens at a target");
    assert_eq!(order.target, opening);
    assert_eq!(order.owner, OrderOwner::Chief);
    assert_eq!(order.priority, SourcePriority::Normal);
    assert_eq!(
        app.world
            .get::<LaborAllocation>(band)
            .unwrap()
            .unannounced_takeover,
        vec![STONE.to_string(), WOOD.to_string()],
        "the chief takes over every ordered kind, in config order"
    );
}

/// **THE ARRIVAL IS TOLD ONCE, PER BAND**, through a real turn.
#[test]
fn the_arrival_is_one_feed_line_naming_the_chief_and_the_band() {
    let (mut app, band, camp) = leaderless_world();
    ordered(&mut app, &[STONE, WOOD]);
    reground(&mut app, camp, ROCK);
    give_a_leader(&mut app, band);
    for _ in 0..2 {
        core_sim::run_turn(&mut app);
    }
    let opening = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .band_orders
        .starting_target_for(STONE)
        .unwrap();
    let wanted = format!(
        "he takes over the band's work: he keeps {opening} stone and {opening} wood on hand"
    );
    let lines: Vec<String> = app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.label.contains(&wanted))
        .map(|entry| entry.label.clone())
        .collect();
    assert_eq!(lines.len(), 1, "one line, once: {lines:?}");
    assert!(lines[0].starts_with("Ash is chief of "), "{lines:?}");
    assert!(
        app.world
            .get::<LaborAllocation>(band)
            .unwrap()
            .unannounced_takeover
            .is_empty(),
        "the queue drained"
    );
}

/// **CREW IT YOURSELF**: the chief's row stays where it is with its crew as the Max and the priority
/// kept; the kind is the player's, and later passes leave it alone.
#[test]
fn releasing_keeps_the_row_in_place_with_the_crew_as_its_max() {
    let (mut app, band, camp) = world();
    bare_the_map(&mut app);
    reground(&mut app, camp, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    let before = stone_rows(&app, band);
    assert_eq!(before.len(), 1);
    assert!(before[0].1 > 0, "**LIVENESS**: the chief sends diggers");
    let crew = app.world.get::<LaborAllocation>(band).unwrap().assignments[0].workers;
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.assignments[0].priority = SourcePriority::High;
        release_order(&mut allocation, STONE);
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(stone_order(&app, band).owner, OrderOwner::Player);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(allocation.assignments.len(), 1, "no row removed");
    assert_eq!(
        allocation.assignments[0].max_workers,
        Some(crew.max(1)),
        "the Max is the crew it was staffed with"
    );
    assert_eq!(allocation.assignments[0].priority, SourcePriority::High);
    assert_eq!(stone_rows(&app, band)[0].0, before[0].0, "same site");
    assert!(
        stone_rows(&app, band)[0].1 > 0,
        "the hand crew is staffed to its Max"
    );
}

/// A row that was staffed to nobody (stone at target) is released with a Max of one, so a
/// never-renewing dig keeps the count the hand-crew rule needs.
#[test]
fn a_released_row_staffed_to_nobody_gets_a_max_of_one() {
    let (mut app, band, camp) = world();
    reground(&mut app, camp, ROCK);
    bank_stone(&mut app, band, A_BIG_TARGET as f32);
    keep(&mut app, band, A_BIG_TARGET);
    assert_eq!(stone_rows(&app, band)[0].1, 0, "at target nobody digs");
    release_order(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        STONE,
    );
    assert_eq!(
        app.world.get::<LaborAllocation>(band).unwrap().assignments[0].max_workers,
        Some(1)
    );
}

/// **HAND IT TO THE CHIEF**: a player-owned kind goes back to the chief at its current target, and the
/// managing pass takes the rows over as on arrival (Max cleared).
#[test]
fn claiming_takes_the_kind_back_at_its_target_and_clears_the_max() {
    let (mut app, band, camp) = world();
    bare_the_map(&mut app);
    reground(&mut app, camp, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    release_order(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        STONE,
    );
    core_sim::staffing::restaff_band(&mut app.world, band);
    claim_order(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        STONE,
        1,
    );
    core_sim::staffing::restaff_band(&mut app.world, band);
    let order = stone_order(&app, band);
    assert_eq!(order.owner, OrderOwner::Chief);
    assert_eq!(
        order.target, A_BIG_TARGET,
        "its current target, not the opening one"
    );
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(allocation.assignments.len(), 1);
    assert!(allocation.assignments[0].max_workers.is_none());
}

/// A kind the player owns is crewed exactly as a leaderless band crews it: the managing pass leaves
/// a hand-made row alone, whoever leads the band.
#[test]
fn a_player_owned_kind_is_crewed_by_hand_under_a_chief() {
    const MAX: u32 = 2;
    let (mut app, band, camp) = world();
    bare_the_map(&mut app);
    reground(&mut app, camp, ROCK);
    core_sim::staffing::restaff_band(&mut app.world, band);
    release_order(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        STONE,
    );
    hand_row(&mut app, band, camp, MAX);
    let rows = stone_rows(&app, band);
    assert_eq!(rows.len(), 1, "the hand-made row stands");
    assert_eq!(rows[0].1, MAX, "its Max is the crew: {rows:?}");
    assert_eq!(stone_order(&app, band).owner, OrderOwner::Player);
}

#[test]
fn the_draw_sums_the_three_seams_and_sets_the_hold_crew() {
    let (mut app, band, camp) = world();
    reground(&mut app, camp, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    let hold_without = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .find(|row| matches!(row.target, LaborTarget::Extract { .. }))
        .map(|row| row.staffing.hold_crew)
        .expect("row");
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        allocation.last_material_need.insert(STONE.into(), 1.0);
        allocation.last_road_material_bill.insert(STONE.into(), 2.0);
        allocation
            .last_build_material_draw
            .insert(STONE.into(), 3.0);
        assert!((allocation.material_draw(STONE) - 6.0).abs() < 1e-6);
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    let hold_with = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .find(|row| matches!(row.target, LaborTarget::Extract { .. }))
        .map(|row| row.staffing.hold_crew)
        .expect("row");
    assert!(
        hold_with > hold_without,
        "a draw of 6 a turn needs a bigger hold crew: {hold_without} -> {hold_with}"
    );
}

#[test]
fn a_site_that_can_hold_a_quarry_beats_a_nearer_scatter_and_a_tie_goes_to_the_nearer() {
    let (mut app, band, camp) = world();
    let width = app.world.resource::<TileRegistry>().width;
    let near = UVec2::new((camp.x + 1) % width, camp.y);
    let far = UVec2::new((camp.x + 3) % width, camp.y);
    bare_the_map(&mut app);
    reground(&mut app, near, ROCK);
    reground(&mut app, far, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    assert_eq!(
        stone_rows(&app, band)
            .iter()
            .map(|r| r.0)
            .collect::<Vec<_>>(),
        vec![near],
        "on a tie the nearer wins"
    );

    // The nearer ground is a loose scatter no quarry could go on: it is never a store's site, so the
    // farther rock (inside the fence) is.
    reground(&mut app, near, TerrainType::PrairieSteppe);
    seat(&mut app, far, shipped::extraction_quarry());
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(
        stone_rows(&app, band)
            .iter()
            .map(|r| r.0)
            .collect::<Vec<_>>(),
        vec![far],
        "a site a quarry can go on beats a nearer scatter that cannot hold one"
    );
}

#[test]
fn a_row_with_cargo_walking_home_does_not_go_until_the_cargo_lands() {
    let (mut app, band, camp) = world();
    bare_the_map(&mut app);
    reground(&mut app, camp, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    let target = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .find(|row| matches!(row.target, LaborTarget::Extract { .. }))
        .map(|row| row.target.clone())
        .expect("row");
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .homeward
        .push(HomewardWalk {
            target,
            workers: 1,
            turns_left: 2,
            walk_turns: 2,
            cargo: 5.0,
            aged: Default::default(),
            goods: Default::default(),
            rejoins_row: false,
        });
    // The best site moves (the camp's rock is worked out) but a load is walking home from the row.
    let config = app.world.resource::<ExtractionConfigHandle>().get();
    let entity = app
        .world
        .resource::<TileRegistry>()
        .index(camp.x, camp.y)
        .unwrap();
    let capacity = tile_deposit_capacity(&config, STONE, app.world.get::<Tile>(entity).unwrap());
    let mut empty = DepositSource::opening(
        camp,
        STONE,
        capacity,
        shipped::root_standing(shipped::extraction()),
    );
    empty.stock = 0.0;
    app.world.resource_mut::<DepositRegistry>().insert(empty);
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(
        stone_rows(&app, band).len(),
        1,
        "a load is walking home: the row stays"
    );
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .homeward
        .clear();
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(
        stone_rows(&app, band).is_empty(),
        "once the cargo lands the worked-out row goes"
    );
}

#[test]
fn a_row_moves_off_a_site_that_is_worked_out() {
    let (mut app, band, camp) = world();
    let width = app.world.resource::<TileRegistry>().width;
    let near = UVec2::new((camp.x + 1) % width, camp.y);
    let far = UVec2::new((camp.x + 3) % width, camp.y);
    bare_the_map(&mut app);
    reground(&mut app, near, ROCK);
    reground(&mut app, far, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    assert_eq!(stone_rows(&app, band)[0].0, near);
    // Work the near body out.
    let config = app.world.resource::<ExtractionConfigHandle>().get();
    let entity = app
        .world
        .resource::<TileRegistry>()
        .index(near.x, near.y)
        .unwrap();
    let capacity = tile_deposit_capacity(&config, STONE, app.world.get::<Tile>(entity).unwrap());
    let mut empty = DepositSource::opening(
        near,
        STONE,
        capacity,
        shipped::root_standing(shipped::extraction()),
    );
    empty.stock = 0.0;
    app.world.resource_mut::<DepositRegistry>().insert(empty);
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(
        stone_rows(&app, band)[0].0,
        far,
        "the row moved to the rock that is left"
    );
}

/// **THROUGH REAL TURNS**: with no order a band digs nothing; told to keep stone it digs it home and
/// the dig stops near the target (overshooting by at most a pack).
#[test]
fn real_turns_dig_stone_home_up_to_the_target_and_not_without_one() {
    const TARGET: u32 = 12;
    const TURNS: u32 = 6;
    const OVERSHOOT_PACKS: f32 = 20.0;
    let stone_in_store = |app: &App, band: Entity| {
        app.world
            .get::<PopulationCohort>(band)
            .expect("cohort")
            .stores
            .material_total(STONE)
            .to_f32()
    };
    let (mut app, band, camp) = leaderless_world();
    reground(&mut app, camp, ROCK);
    for _ in 0..TURNS {
        core_sim::run_turn(&mut app);
    }
    assert_eq!(stone_in_store(&app, band), 0.0, "no order, no stone is dug");

    give_a_leader(&mut app, band);
    keep(&mut app, band, TARGET);
    for _ in 0..TURNS {
        core_sim::run_turn(&mut app);
    }
    let held = stone_in_store(&app, band);
    assert!(
        held >= TARGET as f32 * 0.5,
        "**LIVENESS**: the band dug stone home: {held}"
    );
    assert!(
        held < TARGET as f32 * OVERSHOOT_PACKS,
        "the dig stopped near the target instead of running on: {held}"
    );
}

/// A hand-made stone row at `tile`, staffed with a Max, as the player makes one on main.
fn hand_row(app: &mut App, band: Entity, tile: UVec2, max: u32) {
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("allocation")
        .set_staffed_row(
            LaborTarget::Extract {
                tile,
                material: STONE.to_string(),
                floor: 0.0,
            },
            Some(max),
            None,
        );
    core_sim::staffing::restaff_band(&mut app.world, band);
}

/// **A LEADERLESS BAND'S HAND ROW STANDS**, and an order set on it without a leader places nothing.
#[test]
fn a_leaderless_hand_row_is_left_alone() {
    const MAX: u32 = 2;
    let (mut app, band, camp) = leaderless_world();
    bare_the_map(&mut app);
    reground(&mut app, camp, ROCK);
    hand_row(&mut app, band, camp, MAX);
    let rows = stone_rows(&app, band);
    assert_eq!(rows.len(), 1, "the hand-made row stands");
    assert_eq!(rows[0].1, MAX, "its Max is the crew: {rows:?}");
    assert!(app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .orders
        .is_empty());
}

/// **THE TAKEOVER**: on his arrival the chief keeps the hand row at the best site (Max cleared) and
/// retires the others.
#[test]
fn an_arrival_takes_over_a_hand_row_and_retires_the_others() {
    const MAX: u32 = 2;
    let (mut app, band, camp) = leaderless_world();
    bare_the_map(&mut app);
    let width = app.world.resource::<TileRegistry>().width;
    let far = UVec2::new((camp.x + 3) % width, camp.y);
    reground(&mut app, camp, ROCK);
    reground(&mut app, far, ROCK);
    hand_row(&mut app, band, far, MAX);
    give_a_leader(&mut app, band);
    core_sim::staffing::restaff_band(&mut app.world, band);
    let rows = stone_rows(&app, band);
    assert_eq!(rows.len(), 1, "one row: the order's");
    assert_eq!(
        rows[0].0, camp,
        "the hand row at the farther site was retired for the best one"
    );
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(allocation.chief_owns(STONE));
    assert!(allocation.assignments[0].max_workers.is_none());
}

#[test]
fn a_pinned_hand_row_survives_a_takeover_until_its_cargo_lands() {
    let (mut app, band, camp) = leaderless_world();
    bare_the_map(&mut app);
    let width = app.world.resource::<TileRegistry>().width;
    let far = UVec2::new((camp.x + 3) % width, camp.y);
    reground(&mut app, camp, ROCK);
    reground(&mut app, far, ROCK);
    hand_row(&mut app, band, far, 2);
    let target = app.world.get::<LaborAllocation>(band).unwrap().assignments[0]
        .target
        .clone();
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .homeward
        .push(HomewardWalk {
            target,
            workers: 1,
            turns_left: 2,
            walk_turns: 2,
            cargo: 5.0,
            aged: Default::default(),
            goods: Default::default(),
            rejoins_row: false,
        });
    give_a_leader(&mut app, band);
    core_sim::staffing::restaff_band(&mut app.world, band);
    let rows = stone_rows(&app, band);
    assert_eq!(
        rows.iter().map(|r| r.0).collect::<Vec<_>>(),
        vec![far, camp],
        "cargo is walking home from the hand row: it stays, and the best site gets its row"
    );
    assert_eq!(
        rows[0].1, 0,
        "the pinned row off the set is staffed to nobody"
    );
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .homeward
        .clear();
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(
        stone_rows(&app, band)
            .iter()
            .map(|r| r.0)
            .collect::<Vec<_>>(),
        vec![camp],
        "once it lands the order moves the row to the best site"
    );
}

#[test]
fn a_leaderless_band_is_never_owned_by_an_order() {
    let (mut app, band, camp) = leaderless_world();
    bare_the_map(&mut app);
    reground(&mut app, camp, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    assert!(
        stone_rows(&app, band).is_empty(),
        "an order without a leader places no row"
    );
    hand_row(&mut app, band, camp, 2);
    assert_eq!(stone_rows(&app, band).len(), 1, "the hand row stands");
}

// ---------------------------------------------------------------------------------------------
// Wood: the chief works as many stands as the want needs, each at the Best floor (#860 step 2).
// ---------------------------------------------------------------------------------------------

/// Standing timber.
const WOODLAND: TerrainType = TerrainType::MixedWoodland;
/// How many woodland stands the wood fixtures lay down.
const STANDS: usize = 3;

/// A leader world on bare ground with `STANDS` woodland tiles beside the camp, the chief's order for
/// wood only.
fn timber_world() -> (App, Entity, Vec<UVec2>) {
    let (mut app, band, camp) = world();
    ordered(&mut app, &[WOOD]);
    bare_the_map(&mut app);
    let width = app.world.resource::<TileRegistry>().width;
    let stands: Vec<UVec2> = (0..STANDS as u32)
        .map(|step| UVec2::new((camp.x + step) % width, camp.y))
        .collect();
    for stand in &stands {
        reground(&mut app, *stand, WOODLAND);
    }
    (app, band, stands)
}

fn keep_wood(app: &mut App, band: Entity, target: u32) {
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("allocation")
        .orders
        .insert(
            WOOD.to_string(),
            BandOrder {
                target,
                priority: SourcePriority::Normal,
                owner: OrderOwner::Chief,
            },
        );
    core_sim::staffing::restaff_band(&mut app.world, band);
}

/// `(tile, floor, crew)` of every wood row.
fn wood_rows(app: &App, band: Entity) -> Vec<(UVec2, f32, u32)> {
    app.world
        .get::<LaborAllocation>(band)
        .expect("allocation")
        .assignments
        .iter()
        .filter_map(|row| match &row.target {
            LaborTarget::Extract {
                tile,
                material,
                floor,
            } if material == WOOD => Some((*tile, *floor, row.staffing.total())),
            _ => None,
        })
        .collect()
}

fn sustainable(app: &App, band: Entity) -> f32 {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .keep_sustainable[WOOD]
}

/// What one stand gives a turn at Best, read off the published total of an order that wants more
/// than every stand together.
fn one_stands_give(app: &mut App, band: Entity) -> f32 {
    keep_wood(app, band, A_BIG_TARGET * 20);
    sustainable(app, band) / STANDS as f32
}

/// What one stand can be asked for a turn: its regrowth at Best plus the stock standing above the
/// floor over the refill turns, read off the order's published reach when the want exceeds every
/// stand together (the sites' caps in the order's units).
fn one_stands_cap(app: &mut App, band: Entity) -> f32 {
    keep_wood(app, band, A_BIG_TARGET * 20);
    let reach = app.world.get::<LaborAllocation>(band).unwrap().keep_reach[WOOD];
    reach
        .gives
        .expect("wood regrows, so its sites give a bounded amount")
        / STANDS as f32
}

fn is_wood_row(row: &core_sim::LaborAssignment) -> bool {
    matches!(&row.target, LaborTarget::Extract { material, .. } if material == WOOD)
}

/// **A WANT BIGGER THAN ONE STAND GIVES TAKES SEVERAL**, nearest first, each at the Best floor, and
/// the diggers are really sent.
#[test]
fn a_wood_order_takes_several_stands_when_one_gives_too_little() {
    let (mut app, band, stands) = timber_world();
    let each = one_stands_cap(&mut app, band);
    assert!(each > 0.0, "**LIVENESS**: a woodland stand regrows");
    // A want of one and a half stands' regrowth, with nothing on hand and no draw.
    keep_wood(&mut app, band, deficit_for(each * 1.5));
    let rows = wood_rows(&app, band);
    assert_eq!(
        rows.iter().map(|row| row.0).collect::<Vec<_>>(),
        stands[..2].to_vec(),
        "two stands cover the want, the nearest two"
    );
    for (tile, floor, _) in &rows {
        assert_eq!(
            *floor,
            core_sim::DEFAULT_ESCAPEMENT_FLOOR,
            "the chief works {tile:?} at Best"
        );
    }
    assert!(
        rows.iter().map(|row| row.2).sum::<u32>() > 0,
        "**LIVENESS**: diggers are sent"
    );
}

/// **THE STAND LIST SHRINKS WHEN THE WANT FALLS**, and a stand with cargo walking home from it is
/// kept (staffed to nobody) until the cargo lands.
#[test]
fn the_stand_list_shrinks_when_the_want_falls_and_a_pinned_row_stays() {
    let (mut app, band, stands) = timber_world();
    let each = one_stands_cap(&mut app, band);
    keep_wood(&mut app, band, deficit_for(each * 2.5));
    assert_eq!(
        wood_rows(&app, band).len(),
        STANDS,
        "a big want works every stand"
    );

    // Cargo is walking home from the farthest stand.
    let far = *stands.last().unwrap();
    let target = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .find(|row| {
            matches!(&row.target, LaborTarget::Extract { tile, material, .. }
                if *tile == far && material == WOOD)
        })
        .map(|row| row.target.clone())
        .expect("a row on the far stand");
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .homeward
        .push(HomewardWalk {
            target,
            workers: 1,
            turns_left: 2,
            walk_turns: 2,
            cargo: 5.0,
            aged: Default::default(),
            goods: Default::default(),
            rejoins_row: false,
        });
    keep_wood(&mut app, band, deficit_for(each * 0.5));
    let rows = wood_rows(&app, band);
    assert_eq!(
        rows.iter().map(|row| row.0).collect::<Vec<_>>(),
        vec![stands[0], far],
        "half a stand's want: the best stand and the pinned one"
    );
    assert_eq!(
        rows[1].2, 0,
        "the pinned row is off the set, staffed to nobody"
    );

    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .homeward
        .clear();
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(
        wood_rows(&app, band)
            .iter()
            .map(|row| row.0)
            .collect::<Vec<_>>(),
        vec![stands[0]],
        "once the cargo lands the list is the set"
    );
}

/// **WHEN THE LAND GIVES TOO LITTLE THE CHIEF STILL NEVER OVERDRAWS**: every stand is worked at
/// Best, and the order publishes that the stands give less than the band uses.
#[test]
fn stands_that_regrow_less_than_the_draw_are_all_worked_at_best_and_publish_the_shortfall() {
    let (mut app, band, _) = timber_world();
    let regrowth = one_stands_give(&mut app, band);
    let each = one_stands_cap(&mut app, band);
    let draw = each * STANDS as f32 * 2.0;
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .last_material_need
        .insert(WOOD.to_string(), draw);
    keep_wood(&mut app, band, A_BIG_TARGET);
    let rows = wood_rows(&app, band);
    assert_eq!(rows.len(), STANDS, "every stand is worked");
    assert!(
        rows.iter()
            .all(|row| row.1 == core_sim::DEFAULT_ESCAPEMENT_FLOOR),
        "all at Best: {rows:?}"
    );
    let published = sustainable(&app, band);
    assert!(
        (published - regrowth * STANDS as f32).abs() < 1e-3,
        "the published `sustainable` stays what the stands regrow at Best ({regrowth} each), the stock above the floor is not folded in: {published}"
    );
    assert!(
        published < draw,
        "the order says the stands give {published} a turn against a draw of {draw}"
    );
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    for (_, share) in allocation.keep_shares.iter() {
        assert!(
            share.take <= each * 1.001,
            "no row is staffed past what its stand can be asked: {share:?} vs {each}"
        );
    }
}

/// **RELEASE KEEPS EVERY WOOD ROW** with its crew as the Max, and a claim hands them back with the
/// Max cleared.
#[test]
fn releasing_wood_keeps_every_row_with_its_crew_as_the_max() {
    let (mut app, band, _) = timber_world();
    let each = one_stands_cap(&mut app, band);
    keep_wood(&mut app, band, deficit_for(each * 2.5));
    let before = app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .filter(|row| is_wood_row(row))
        .map(|row| (row.target.clone(), row.workers))
        .collect::<Vec<_>>();
    assert_eq!(before.len(), STANDS);
    release_order(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        WOOD,
    );
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    for (target, crew) in &before {
        let row = allocation
            .assignments
            .iter()
            .find(|row| &row.target == target)
            .expect("the row is still there, floor and all");
        assert_eq!(row.max_workers, Some((*crew).max(1)));
    }
    claim_order(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        WOOD,
        1,
    );
    core_sim::staffing::restaff_band(&mut app.world, band);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(allocation
        .assignments
        .iter()
        .filter(|row| is_wood_row(row))
        .all(|row| row.max_workers.is_none()));
}

/// **STONE STILL ENDS WITH ONE ROW** however much rock is in reach: it never regrows, so its share
/// is unbounded and the best site covers the want.
#[test]
fn stone_ends_with_exactly_one_row_among_many_rock_sites() {
    let (mut app, band, camp) = world();
    bare_the_map(&mut app);
    let width = app.world.resource::<TileRegistry>().width;
    for step in 0..STANDS as u32 {
        reground(&mut app, UVec2::new((camp.x + step) % width, camp.y), ROCK);
    }
    keep(&mut app, band, A_BIG_TARGET);
    assert_eq!(stone_rows(&app, band).len(), 1);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert!(
        allocation.keep_sustainable[STONE] >= allocation.material_draw(STONE),
        "stone never reads short"
    );
}

/// **THE ORDER'S CREW IS THE STAFFING'S OWN NUMBER**: a band short of hands staffs the High order's
/// keep-up crew in full and the Low order's short, and the order reports both from the passes.
#[test]
fn a_band_short_of_hands_reports_the_low_orders_hold_crew_short_while_the_high_one_is_full() {
    let (mut app, band, camp) = world();
    ordered(&mut app, &[STONE, WOOD]);
    bare_the_map(&mut app);
    let width = app.world.resource::<TileRegistry>().width;
    reground(&mut app, camp, ROCK);
    for step in 1..=STANDS as u32 {
        reground(
            &mut app,
            UVec2::new((camp.x + step) % width, camp.y),
            WOODLAND,
        );
    }
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        for kind in [STONE, WOOD] {
            allocation.last_material_need.insert(kind.to_string(), 2.0);
        }
        for (kind, priority) in [(STONE, SourcePriority::High), (WOOD, SourcePriority::Low)] {
            allocation.orders.insert(
                kind.to_string(),
                BandOrder {
                    target: A_SMALL_WOOD_TARGET,
                    priority,
                    owner: OrderOwner::Chief,
                },
            );
        }
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    let crew = |app: &App, kind: &str| {
        app.world
            .get::<LaborAllocation>(band)
            .unwrap()
            .order_crew(kind)
    };
    let (stone_heads, stone_wanted, ..) = crew(&app, STONE);
    let (wood_heads, wood_wanted, ..) = crew(&app, WOOD);
    assert!(
        stone_wanted > 0 && wood_wanted > 0,
        "**LIVENESS**: both orders want a keep-up crew"
    );
    assert_eq!(
        stone_heads, stone_wanted,
        "with hands to spare both are full"
    );
    assert_eq!(wood_heads, wood_wanted);

    // Only the hands the High order's keep-up crew needs.
    app.world.get_mut::<PopulationCohort>(band).unwrap().working =
        scalar_from_f32(stone_wanted as f32);
    core_sim::staffing::restaff_band(&mut app.world, band);
    let (stone_heads, stone_wanted, ..) = crew(&app, STONE);
    let (wood_heads, wood_wanted, ..) = crew(&app, WOOD);
    assert_eq!(stone_heads, stone_wanted, "the High order is full");
    assert!(
        wood_heads < wood_wanted,
        "the Low order is short: {wood_heads} of {wood_wanted}"
    );
}

/// **THE ORDER'S TAKE IS WHAT ITS ROWS BROUGHT IN LAST TURN**, in the order's own units.
#[test]
fn an_orders_take_is_what_its_rows_brought_in_last_turn() {
    let (mut app, band, camp) = world();
    bare_the_map(&mut app);
    reground(&mut app, camp, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
    assert_eq!(allocation.order_take(STONE), 0.0, "nothing brought in yet");
    let index = allocation
        .assignments
        .iter()
        .position(
            |row| matches!(&row.target, LaborTarget::Extract { material, .. } if material == STONE),
        )
        .expect("the dig row");
    allocation.last_yields[index].materials = vec![core_sim::MaterialPayoff {
        material: STONE.to_string(),
        amount: 2.5,
    }];
    assert_eq!(allocation.order_take(STONE), 2.5);
}

// ---------------------------------------------------------------------------------------------
// Orders are PER STAND: the chief's rows are the ones he lists, a stand the player crews is the
// player's whoever owns the order.
// ---------------------------------------------------------------------------------------------

/// A hand-made wood row at `tile`, staffed with a Max.
fn hand_wood(app: &mut App, band: Entity, tile: UVec2, max: u32) {
    app.world
        .get_mut::<LaborAllocation>(band)
        .expect("allocation")
        .set_staffed_row(
            LaborTarget::Extract {
                tile,
                material: WOOD.to_string(),
                floor: 0.0,
            },
            Some(max),
            None,
        );
    core_sim::staffing::restaff_band(&mut app.world, band);
}

/// The tiles of every wood row the chief lists under the wood order.
fn listed_wood(app: &App, band: Entity) -> Vec<UVec2> {
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let mut tiles: Vec<UVec2> = allocation
        .assignments
        .iter()
        .filter(|row| allocation.row_order(&row.target) == Some(WOOD))
        .filter_map(|row| match &row.target {
            LaborTarget::Extract { tile, .. } => Some(*tile),
            _ => None,
        })
        .collect();
    tiles.sort_by_key(|tile| (tile.y, tile.x));
    tiles
}

fn wood_max(app: &App, band: Entity, tile: UVec2) -> Option<u32> {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .iter()
        .find(|row| {
            matches!(&row.target, LaborTarget::Extract { tile: at, material, .. } if *at == tile && material == WOOD)
        })
        .expect("a wood row there")
        .max_workers
}

/// `(orderKind, chiefOwned)` of the extract row at `tile` read off the ENCODED snapshot.
fn published_dig_row(app: &mut App, tile: UVec2) -> (String, bool) {
    use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("cohorts")
        .iter()
        .flat_map(|cohort| cohort.laborAssignments().into_iter().flatten())
        .find(|row| {
            row.kind().unwrap_or_default() == "extract"
                && row.targetX() == tile.x
                && row.targetY() == tile.y
        })
        .expect("the dig row is published");
    (
        row.orderKind().unwrap_or_default().to_string(),
        row.chiefOwned(),
    )
}

fn total_take(app: &App, band: Entity) -> f32 {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .keep_shares
        .iter()
        .map(|(_, share)| share.take)
        .sum()
}

/// **A STAND THE PLAYER CREWS UNDER A CHIEF-OWNED ORDER IS THE PLAYER'S**: it is not listed, the
/// chief neither retires nor re-floors it nor clears its Max across turns, he deals his rows on the
/// other stands, the wire says `chiefOwned: false`, and what it brought in last turn shrinks his want.
#[test]
fn a_player_stand_under_a_chiefs_wood_order_stays_the_players() {
    let (mut app, band, stands) = timber_world();
    let each = one_stands_cap(&mut app, band);
    // The player takes the nearest stand over (release), then crews it himself.
    core_sim::keep_on_hand::release_row(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        &core_sim::keep_on_hand::dig_key(WOOD, stands[0].x, stands[0].y),
    );
    hand_wood(&mut app, band, stands[0], 2);
    keep_wood(&mut app, band, deficit_for(each * 1.5));
    assert_eq!(
        listed_wood(&app, band),
        stands[1..].to_vec(),
        "**LIVENESS**: the chief lists the other two, not the player's stand"
    );
    for _ in 0..3 {
        app.update();
        assert_eq!(wood_max(&app, band, stands[0]), Some(2), "his Max stands");
        assert!(
            !listed_wood(&app, band).contains(&stands[0]),
            "never taken over"
        );
    }
    let (kind, chief_owned) = published_dig_row(&mut app, stands[0]);
    assert_eq!((kind.as_str(), chief_owned), ("", false));
    let (kind, chief_owned) = published_dig_row(&mut app, stands[1]);
    assert_eq!((kind.as_str(), chief_owned), (WOOD, true));

    // What the player's stand brought in last turn comes off the chief's want.
    let before = total_take(&app, band);
    assert!(before > 0.0, "**LIVENESS**: the chief wants something");
    {
        let mut allocation = app.world.get_mut::<LaborAllocation>(band).unwrap();
        let index = allocation
            .assignments
            .iter()
            .position(|row| {
                matches!(&row.target, LaborTarget::Extract { tile, .. } if *tile == stands[0])
            })
            .unwrap();
        allocation.last_yields[index].materials = vec![core_sim::MaterialPayoff {
            material: WOOD.to_string(),
            amount: before / 2.0,
        }];
    }
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(
        total_take(&app, band) < before,
        "the want shrinks by the player's stand: {} against {before}",
        total_take(&app, band)
    );
}

/// **ONE STAND RELEASED**: the order stays the chief's, the other stands stay listed, and the released
/// stand is the player's with its crew as the Max. `claim` of that stand lists it and the next pass
/// clears the Max.
#[test]
fn releasing_one_stand_leaves_the_order_the_chiefs_and_claiming_it_back_clears_the_max() {
    use core_sim::keep_on_hand::{claim_row, dig_key, release_row};
    let (mut app, band, _stands) = timber_world();
    let each = one_stands_cap(&mut app, band);
    keep_wood(&mut app, band, deficit_for(each * 1.5));
    let listed = listed_wood(&app, band);
    assert_eq!(listed.len(), 2, "**LIVENESS**: two chief stands");
    let key = dig_key(WOOD, listed[0].x, listed[0].y);
    release_row(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        &key,
    );
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(app
        .world
        .get::<LaborAllocation>(band)
        .unwrap()
        .chief_owns(WOOD));
    assert!(
        wood_max(&app, band, listed[0]).is_some_and(|max| max >= 1),
        "Max = crew"
    );
    assert!(
        listed_wood(&app, band).contains(&listed[1]),
        "the other stand stays listed"
    );
    assert!(
        !listed_wood(&app, band).contains(&listed[0]),
        "the released stand is the player's"
    );

    claim_row(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        &key,
        WOOD,
    );
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(listed_wood(&app, band).contains(&listed[0]), "listed again");
    assert_eq!(wood_max(&app, band, listed[0]), None, "the Max is cleared");
}

/// **A STAND THE PLAYER HANDS OVER THAT RANKS BELOW THE CHIEF'S SET IS NEVER DELETED** (#904): with a
/// want one stand covers, the handed stand stays listed under the order at zero hands for several
/// passes, and a release returns it to the player.
#[test]
fn a_stand_handed_over_below_the_chiefs_set_stays_listed_in_reserve() {
    use core_sim::keep_on_hand::{claim_row, dig_key, release_row};
    let (mut app, band, stands) = timber_world();
    let each = one_stands_cap(&mut app, band);
    keep_wood(&mut app, band, deficit_for(each * 0.05));
    assert_eq!(
        listed_wood(&app, band).len(),
        1,
        "**LIVENESS**: the want is covered by one stand, so the set is only the best"
    );
    let handed = *stands.last().unwrap();
    assert!(!listed_wood(&app, band).contains(&handed));
    hand_wood(&mut app, band, handed, 2);
    let key = dig_key(WOOD, handed.x, handed.y);
    claim_row(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        &key,
        WOOD,
    );
    for _ in 0..4 {
        core_sim::staffing::restaff_band(&mut app.world, band);
        assert!(
            listed_wood(&app, band).contains(&handed),
            "the handed stand survives and stays listed"
        );
        let crew = wood_rows(&app, band)
            .into_iter()
            .find(|row| row.0 == handed)
            .expect("the handed row exists")
            .2;
        assert_eq!(crew, 0, "in reserve at zero hands");
    }
    release_row(
        &mut app.world.get_mut::<LaborAllocation>(band).unwrap(),
        &key,
    );
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(!listed_wood(&app, band).contains(&handed));
    assert!(wood_max(&app, band, handed).is_some_and(|max| max >= 1));
}

/// **A LISTED STAND REFUSES A HAND COMMAND; A PLAYER STAND TAKES ONE** (the keeper sentence is the
/// refusal on the listed row only).
#[test]
fn a_hand_command_is_refused_on_a_listed_stand_and_taken_on_a_players() {
    let (mut app, band, stands) = timber_world();
    let each = one_stands_cap(&mut app, band);
    keep_wood(&mut app, band, deficit_for(each * 1.5));
    hand_wood(&mut app, band, stands[2], 2);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    let keeper = core_sim::keep_on_hand::Keeper::of(app.world.get::<BandLeadership>(band), "Camp");
    let refusal = |tile: UVec2| {
        let target = LaborTarget::Extract {
            tile,
            material: WOOD.to_string(),
            floor: 0.5,
        };
        allocation.row_order(&target).and_then(|kind| {
            core_sim::keep_on_hand::order_refusal(allocation, kind, keeper.as_ref())
        })
    };
    assert!(refusal(stands[0]).is_some(), "a listed stand is refused");
    assert!(refusal(stands[2]).is_none(), "a player stand is accepted");
}

/// **ARRIVAL LISTS THE BAND'S EXISTING DIG ROWS OF EACH ORDERED MATERIAL** (and clears their Max).
#[test]
fn arrival_lists_the_hand_rows_of_each_ordered_material() {
    let (mut app, band, camp) = leaderless_world();
    ordered(&mut app, &[WOOD]);
    bare_the_map(&mut app);
    reground(&mut app, camp, WOODLAND);
    hand_wood(&mut app, band, camp, 2);
    assert!(
        listed_wood(&app, band).is_empty(),
        "a hand row is nobody's order"
    );
    give_a_leader(&mut app, band);
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(
        listed_wood(&app, band),
        vec![camp],
        "the arrival lists the hand row"
    );
    assert_eq!(wood_max(&app, band, camp), None, "and clears its Max");
}

// ---------------------------------------------------------------------------------------------
// A stand's share includes its stock above the floor (#860).
// ---------------------------------------------------------------------------------------------

/// The `bandOrders` row for `kind` as the capture publishes it, round-tripped through the encoded
/// frame (the shipped representation).
fn published_order(app: &mut App, kind: &str) -> sim_schema::BandOrderState {
    core_sim::recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<core_sim::SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let decoded = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    decoded
        .populations
        .iter()
        .flat_map(|cohort| cohort.band_orders.iter())
        .find(|order| order.kind == kind)
        .cloned()
        .unwrap_or_else(|| panic!("no {kind} order on the wire"))
}

/// **A FULL STAND IS ASKED FOR ITS STOCK ABOVE THE FLOOR, NOT ONLY ITS REGROWTH**: a want bigger than
/// what one stand regrows at Best but within what it can be asked (regrowth plus the stock above the
/// floor over the refill turns) is one stand's work, so the order lists one row and wants the heads
/// that one row takes - never a head per stand - and the published `sustainable` stays what the
/// stands regrow.
#[test]
fn a_full_stand_gives_its_stock_above_the_floor_so_one_row_covers_a_want_past_its_regrowth() {
    let (mut app, band, stands) = timber_world();
    let regrowth = one_stands_give(&mut app, band);
    let cap = one_stands_cap(&mut app, band);
    assert!(
        cap > regrowth * 1.5,
        "**LIVENESS**: the stock above the floor adds to the share: {cap} vs {regrowth}"
    );
    // A want past what one stand regrows, inside what one full stand can be asked.
    let want = regrowth * 1.5;
    assert!(want < cap, "the fixture's want fits one stand");
    keep_wood(&mut app, band, deficit_for(want));
    let rows = wood_rows(&app, band);
    assert_eq!(
        rows.iter().map(|row| row.0).collect::<Vec<_>>(),
        stands[..1].to_vec(),
        "one stand covers the want"
    );
    let order = published_order(&mut app, WOOD);
    let allocation = app.world.get::<LaborAllocation>(band).unwrap();
    assert_eq!(
        order.hold_wanted,
        allocation.order_crew(WOOD).1,
        "the published hands wanted are the one row's, with no head per stand left over"
    );
    assert!(order.hold_wanted > 0, "**LIVENESS**: the row wants hands");
    assert!(
        (order.sustainable - regrowth * STANDS as f32).abs() < 1e-3,
        "sustainable stays regrowth only: {} vs {}",
        order.sustainable,
        regrowth * STANDS as f32
    );
}

/// **THE CHIEF NEVER DRAWS A STAND BELOW ITS FLOOR**, however much the order asks of its stock.
#[test]
fn a_stand_worked_through_real_turns_is_never_drawn_below_its_floor() {
    const TURNS: u32 = 25;
    /// Stock left standing above the floor when the stands are set up.
    const JUST_ABOVE_THE_FLOOR: f32 = 5.0;
    let (mut app, band, stands) = timber_world();
    // A want past every stand together, so every stand is asked as much as it can be.
    keep_wood(&mut app, band, A_BIG_TARGET * 20);
    let capacity = {
        let config = app.world.resource::<ExtractionConfigHandle>().get();
        let tile = app
            .world
            .resource::<TileRegistry>()
            .index(stands[0].x, stands[0].y)
            .unwrap();
        tile_deposit_capacity(&config, WOOD, app.world.get::<Tile>(tile).unwrap())
    };
    let floor_stock = core_sim::DEFAULT_ESCAPEMENT_FLOOR * capacity;
    // One turn opens the workings; then every stand is stood just above its floor, so the want can
    // only be met by drawing below it.
    core_sim::run_turn(&mut app);
    for stand in &stands {
        if let Some(source) = app
            .world
            .resource_mut::<DepositRegistry>()
            .source_mut(*stand, WOOD)
        {
            source.stock = floor_stock + JUST_ABOVE_THE_FLOOR;
        }
    }
    for _ in 0..TURNS {
        core_sim::run_turn(&mut app);
        for stand in &stands {
            if let Some(source) = app.world.resource::<DepositRegistry>().source(*stand, WOOD) {
                assert!(
                    source.stock >= floor_stock - 1e-3,
                    "{stand:?} was drawn below its floor: {} < {floor_stock}",
                    source.stock
                );
            }
        }
    }
    let wood_home = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .stores
        .material_total(WOOD)
        .to_f32();
    assert!(
        wood_home > 0.0,
        "**LIVENESS**: the chief drew wood from the stands: {wood_home}"
    );
}

// ---------------------------------------------------------------------------------------------
// The chief's site choice: inside the fence, on ground that can hold the branch's working, nearest first.
// ---------------------------------------------------------------------------------------------

/// A small standing order: one stand covers it, so only the first-ranked stand is listed.
const A_SMALL_WOOD_TARGET: u32 = 10;
/// Thin ground: a stand too small for the forestry branch's working rung (the shipped wood table holds
/// 60 here against the rung's 70), so it is never a store's site.
const THIN_STAND: TerrainType = TerrainType::PeatHeath;
/// How far out the far face stands, in tiles from camp (past the chief's fence).
const FAR_FACE: u32 = 8;
/// Sleds and axes the band holds in the kitted case.
const KIT_UNITS: u32 = 4;

/// A leader world on bare ground, wood the only ordered kind; returns the camp and the map width.
fn wood_ranking_world() -> (App, Entity, UVec2, u32) {
    let (mut app, band, camp) = world();
    ordered(&mut app, &[WOOD]);
    bare_the_map(&mut app);
    let width = app.world.resource::<TileRegistry>().width;
    (app, band, camp, width)
}

/// Seat a wood working on `tile` at the top of `rung`.
fn seat_wood(app: &mut App, tile: UVec2, rung: core_sim::RungId) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let config = app.world.resource::<ExtractionConfigHandle>().get();
    let entity = app
        .world
        .resource::<TileRegistry>()
        .index(tile.x, tile.y)
        .expect("tile");
    let capacity = tile_deposit_capacity(&config, WOOD, app.world.get::<Tile>(entity).expect("t"));
    let mut working =
        DepositSource::opening(tile, WOOD, capacity, shipped::root_standing(rung.branch));
    let (base, width) = deposit_rung_span(rung, &ladder);
    working.set_ladder_position(base + width, &ladder, rung.branch);
    app.world.resource_mut::<DepositRegistry>().insert(working);
}

/// The band holds `units` sleds and `units` axes and nothing else: a cutting kit when `units > 0`
/// (the axe lifts a felling cut, the sled hauls it), no gear at all at zero.
fn hold_cutting_kit(app: &mut App, band: Entity, units: u32) {
    let config = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get();
    let mut kit = core_sim::BandEquipment::default();
    for item in ["sled", "axe"] {
        let tier = config
            .item(item)
            .expect("a shipped item")
            .default_tier()
            .id
            .clone();
        kit.stock(item, units, &tier, None);
    }
    app.world.entity_mut(band).insert(kit);
}

fn chosen_wood(app: &App, band: Entity) -> Vec<UVec2> {
    wood_rows(app, band).iter().map(|row| row.0).collect()
}

/// **A THIN STAND NEARER THAN A BIG FOREST IS NEVER A STORE'S SITE.** The stand cannot hold the
/// forestry branch's working rung, so the chief takes the nearest ground that can.
#[test]
fn a_thin_stand_nearer_than_a_big_forest_is_never_the_stores_site() {
    let (mut app, band, camp, width) = wood_ranking_world();
    let thin = UVec2::new((camp.x + 1) % width, camp.y);
    let big = UVec2::new((camp.x + 2) % width, camp.y);
    reground(&mut app, thin, THIN_STAND);
    seat_wood(&mut app, thin, shipped::forestry_felling());
    reground(&mut app, big, WOODLAND);
    seat_wood(&mut app, big, shipped::forestry_felling());
    keep_wood(&mut app, band, A_SMALL_WOOD_TARGET);
    assert_eq!(
        chosen_wood(&app, band),
        vec![big],
        "the thin stand cannot hold the working rung, so the nearest stand that can is the site"
    );
}

/// **THE FENCE HOLDS WHATEVER THE KIT.** A felling face past the chief's fence is never his store's
/// site, with sleds in hand or without: the nearer stand inside the fence is.
#[test]
fn a_far_face_past_the_fence_is_never_picked_whatever_the_kit() {
    let (mut app, band, camp, width) = wood_ranking_world();
    let near = UVec2::new((camp.x + 1) % width, camp.y);
    let far = UVec2::new((camp.x + FAR_FACE) % width, camp.y);
    reground(&mut app, near, WOODLAND);
    reground(&mut app, far, WOODLAND);
    seat_wood(&mut app, far, shipped::forestry_felling());
    hold_cutting_kit(&mut app, band, 0);
    keep_wood(&mut app, band, A_SMALL_WOOD_TARGET);
    assert_eq!(
        chosen_wood(&app, band),
        vec![near],
        "without a sled the far face is past the fence"
    );
    hold_cutting_kit(&mut app, band, KIT_UNITS);
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert_eq!(
        chosen_wood(&app, band),
        vec![near],
        "with sleds the far face is still past the fence"
    );
}

/// **A SCATTER TOO THIN FOR A QUARRY IS NEVER A STORE'S SITE.** Two sites inside the fence, the
/// nearer a loose scatter: the chief digs the body a quarry can go on.
#[test]
fn a_scatter_too_thin_for_a_quarry_is_never_a_store_site() {
    let (mut app, band, camp) = world();
    let width = app.world.resource::<TileRegistry>().width;
    let near = UVec2::new((camp.x + 1) % width, camp.y);
    let far = UVec2::new((camp.x + 2) % width, camp.y);
    bare_the_map(&mut app);
    reground(&mut app, near, TerrainType::PrairieSteppe);
    reground(&mut app, far, ROCK);
    keep(&mut app, band, A_BIG_TARGET);
    assert_eq!(
        stone_rows(&app, band)
            .iter()
            .map(|r| r.0)
            .collect::<Vec<_>>(),
        vec![far],
        "the scatter is no site, so the body a quarry can go on is picked"
    );
}

/// **A CHIEF NEVER LISTS A WORKING ANOTHER BAND OF HIS PEOPLE HOLDS** (`source_holders`): the only
/// stone is on the camp's tile, and a second band of the people holds a player row on it, so the
/// chief digs none; with the other band gone he digs it.
#[test]
fn a_chief_never_lists_a_working_another_band_of_his_people_holds() {
    let (mut app, band, camp) = world();
    reground(&mut app, camp, ROCK);
    let settle = core_sim::SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = core_sim::split_band_from_parent(&mut app.world, band, 3, &settle)
        .expect("the split is admitted");
    let other = {
        let mut query = app.world.query::<(Entity, &core_sim::BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| **id == split.band)
            .map(|(entity, _)| entity)
            .expect("the second band")
    };
    app.world
        .get_mut::<LaborAllocation>(other)
        .unwrap()
        .set_staffed_row(
            LaborTarget::Extract {
                tile: camp,
                material: STONE.to_string(),
                floor: 0.0,
            },
            Some(1),
            None,
        );
    keep(&mut app, band, A_BIG_TARGET);
    assert!(
        !stone_rows(&app, band).iter().any(|(tile, _)| *tile == camp),
        "the chief digs no working another band of his people holds: {:?}",
        stone_rows(&app, band)
    );
    // The control: the other band lets go, and the chief takes the working.
    app.world.get_mut::<LaborAllocation>(other).unwrap().clear();
    core_sim::staffing::restaff_band(&mut app.world, band);
    assert!(
        stone_rows(&app, band).iter().any(|(tile, _)| *tile == camp),
        "**LIVENESS**: the same chief digs it once the other band is gone: {:?}",
        stone_rows(&app, band)
    );
}

// ---------------------------------------------------------------------------------------------
// The chief stays with the stand he is already working among equally close ones.
// ---------------------------------------------------------------------------------------------

/// How many equally close stands the stickiness fixtures lay down.
const EQUAL_STANDS: usize = 5;
/// Turns a steady order is run for, long enough for an untouched neighbour to overtake a worked stand
/// on what it can give.
const STEADY_TURNS: usize = 8;
/// The share of one stand's cap a steady order asks a turn at its start: well inside one stand, so a
/// second stand is never needed.
const WITHIN_ONE_STAND: f32 = 0.5;
/// How far under its target a store may read and still count as at it: the order's last turns close on
/// the target without crossing it.
const AT_TARGET_SLACK: f32 = 1.0;
/// The share of one stand's cap a heavy order asks: past one stand, inside two.
const PAST_ONE_STAND: f32 = 1.5;

/// A leader world whose camp is ringed by `EQUAL_STANDS` woodland tiles all one hex away.
fn ring_world() -> (App, Entity, UVec2, Vec<UVec2>) {
    let (mut app, band, camp, width) = wood_ranking_world();
    let mut ring = Vec::new();
    for dy in 0..3u32 {
        for dx in 0..3u32 {
            let tile = UVec2::new((camp.x + width + dx - 1) % width, camp.y + dy - 1);
            if app
                .world
                .resource::<TileRegistry>()
                .index(tile.x, tile.y)
                .is_some()
                && core_sim::grid_utils::hex_distance_wrapped(camp, tile, width, true) == 1
            {
                ring.push(tile);
            }
        }
    }
    ring.truncate(EQUAL_STANDS);
    assert_eq!(ring.len(), EQUAL_STANDS, "the camp has the neighbours");
    for tile in &ring {
        reground(&mut app, *tile, WOODLAND);
    }
    (app, band, camp, ring)
}

/// The stand the managing pass ranked first this turn.
fn first_ranked(app: &App, band: Entity) -> Option<UVec2> {
    app.world
        .get::<LaborAllocation>(band)
        .expect("allocation")
        .last_keep_site
        .get(WOOD)
        .copied()
}

/// What one stand can be asked for a turn, read the way the other wood fixtures read it, with the
/// order then cleared back to nothing so a test sets its own.
fn one_stand_cap(app: &mut App, band: Entity, stands: usize) -> f32 {
    keep_wood(app, band, A_BIG_TARGET * 20);
    let reach = app.world.get::<LaborAllocation>(band).unwrap().keep_reach[WOOD];
    reach.gives.expect("wood regrows") / stands as f32
}

/// Run one real turn and return `(first ranked, listed stands, hands on them)`.
fn turn_and_read(app: &mut App, band: Entity) -> (Option<UVec2>, Vec<UVec2>, u32) {
    core_sim::run_turn(app);
    let rows = wood_rows(app, band);
    (
        first_ranked(app, band),
        rows.iter().map(|row| row.0).collect(),
        rows.iter().map(|row| row.2).sum(),
    )
}

/// **FIVE EQUAL STANDS, A STEADY WANT ONE STAND COVERS: THE SAME STAND EVERY TURN.** The worked
/// stand's cap falls as it is cut, so on what a tile can give alone it lost to its untouched
/// neighbours and the chief cut a different hex each turn.
#[test]
fn a_chief_keeps_cutting_the_stand_he_works_among_equally_close_ones() {
    let (mut app, band, _camp, _ring) = ring_world();
    let cap = one_stand_cap(&mut app, band, EQUAL_STANDS);
    assert!(cap > 0.0, "**LIVENESS**: a stand gives something");
    keep_wood(&mut app, band, deficit_for(cap * WITHIN_ONE_STAND));
    let mut seen = Vec::new();
    let mut cut = 0;
    for _ in 0..STEADY_TURNS {
        let (first, listed, hands) = turn_and_read(&mut app, band);
        assert_eq!(listed.len(), 1, "one stand covers the want: {listed:?}");
        assert_eq!(
            first,
            listed.first().copied(),
            "the first ranked is the row"
        );
        seen.push(first.expect("a stand is ranked"));
        cut += hands;
    }
    assert!(cut > 0, "**LIVENESS**: hands cut the stand");
    assert!(
        seen.iter().all(|tile| *tile == seen[0]),
        "the chief hopped between stands: {seen:?}"
    );
}

/// **WHEN THE WORKED STAND CANNOT GIVE THE WHOLE WANT A SECOND IS ADDED AND THE FIRST IS KEPT.**
#[test]
fn a_second_stand_is_added_beside_the_worked_one_and_the_first_is_kept() {
    let (mut app, band, _camp, _ring) = ring_world();
    let cap = one_stand_cap(&mut app, band, EQUAL_STANDS);
    keep_wood(&mut app, band, deficit_for(cap * WITHIN_ONE_STAND));
    let mut worked = None;
    for _ in 0..3 {
        let (first, listed, _) = turn_and_read(&mut app, band);
        assert_eq!(listed.len(), 1);
        worked = first;
    }
    let worked = worked.expect("a stand is worked");
    keep_wood(&mut app, band, deficit_for(cap * PAST_ONE_STAND));
    for _ in 0..2 {
        let (first, listed, _) = turn_and_read(&mut app, band);
        assert_eq!(first, Some(worked), "the worked stand stays first");
        assert!(
            listed.len() >= 2 && listed.contains(&worked),
            "a second stand joins and the first stays: {listed:?}"
        );
    }
}

/// **A CLOSER STAND STILL WINS OVER THE WORKED ONE.** Distance stays the first key.
#[test]
fn a_closer_stand_still_wins_over_the_one_he_works() {
    let (mut app, band, camp, width) = wood_ranking_world();
    let near = UVec2::new((camp.x + 1) % width, camp.y);
    let far = UVec2::new((camp.x + 2) % width, camp.y);
    reground(&mut app, far, WOODLAND);
    keep_wood(&mut app, band, A_BIG_TARGET);
    for _ in 0..3 {
        turn_and_read(&mut app, band);
    }
    assert_eq!(
        first_ranked(&app, band),
        Some(far),
        "**LIVENESS**: the far stand is worked"
    );
    reground(&mut app, near, WOODLAND);
    let (first, _, _) = turn_and_read(&mut app, band);
    assert_eq!(
        first,
        Some(near),
        "the closer stand is ranked ahead of the worked one"
    );
}

/// **AN EQUALLY CLOSE STAND WITH A BETTER NET PER HAND STILL WINS.** Net per hand stays ahead of the
/// worked rank.
#[test]
fn an_equally_close_stand_with_a_better_net_per_hand_still_wins() {
    let (mut app, band, _camp, ring) = ring_world();
    // Only the last stand is wood to begin with.
    for tile in &ring[..EQUAL_STANDS - 1] {
        reground(&mut app, *tile, BARREN);
    }
    let worked = ring[EQUAL_STANDS - 1];
    keep_wood(&mut app, band, A_BIG_TARGET);
    for _ in 0..3 {
        turn_and_read(&mut app, band);
    }
    assert_eq!(
        first_ranked(&app, band),
        Some(worked),
        "**LIVENESS**: it is worked"
    );
    let better = ring[0];
    reground(&mut app, better, WOODLAND);
    seat_wood(&mut app, better, shipped::forestry_felling());
    let (first, _, _) = turn_and_read(&mut app, band);
    assert_eq!(
        first,
        Some(better),
        "the better rung wins at the same distance"
    );
}

/// **A STORE AT ITS TARGET FOR A TURN, WHERE NOBODY CUTS, KEEPS ITS STAND WHEN IT FALLS BELOW AGAIN.**
#[test]
fn a_store_at_target_for_a_turn_keeps_its_stand_when_it_falls_below_again() {
    let (mut app, band, _camp, _ring) = ring_world();
    let cap = one_stand_cap(&mut app, band, EQUAL_STANDS);
    keep_wood(&mut app, band, deficit_for(cap * WITHIN_ONE_STAND));
    let mut seen = Vec::new();
    let mut idle_at_target = false;
    for _ in 0..STEADY_TURNS * 3 {
        let (first, _, hands) = turn_and_read(&mut app, band);
        seen.extend(first);
        let home = app
            .world
            .get::<PopulationCohort>(band)
            .unwrap()
            .stores
            .material_total(WOOD)
            .to_f32();
        let target = app
            .world
            .get::<LaborAllocation>(band)
            .unwrap()
            .order_for(WOOD)
            .unwrap()
            .target as f32;
        idle_at_target |= home >= target - AT_TARGET_SLACK && hands == 0;
    }
    assert!(
        idle_at_target,
        "**LIVENESS**: the store reached its target and nobody cut"
    );
    let home = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .stores
        .material_total(WOOD)
        .to_f32();
    keep_wood(
        &mut app,
        band,
        home as u32 + deficit_for(cap * WITHIN_ONE_STAND),
    );
    for _ in 0..STEADY_TURNS {
        seen.extend(turn_and_read(&mut app, band).0);
    }
    assert!(
        seen.iter().all(|tile| *tile == seen[0]),
        "the chief changed stands across the pause: {seen:?}"
    );
}
