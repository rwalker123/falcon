//! **A TRIBE'S STORE TAKES WHAT ITS MEMBERS CAN SPARE (#1077 stage 2, piece B).**
//!
//! At the end of the logistics pass, after every ask, each member of the tribe in reach of one of its
//! standing stores puts in what it can spare: a member with a chief keeps his goal, a leaderless member
//! keeps the default chief food goal in turns, and a store's own goal for a good is the most it takes.
//! Every claim runs real turns on a pair of bands (a chiefed giver with a full larder, a leaderless
//! taker) and reads the crossings and the store's contents, and `store_goal` is exercised with every
//! refusal it has.

use bevy::math::UVec2;
use bevy::prelude::{App, Entity, With};
use core_sim::logistics_commands::apply_store_goal;
use core_sim::tile_improvement::StoreOwner;
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, scalar_from_f32, split_band_from_parent,
    tile_rung_span, BandId, BranchId, FactionId, LadderConfigHandle, PopulationCohort,
    ResidentBand, RungId, Scalar, SettleConfig, SimulationConfig, SnapshotHistory, Tile,
    TileImprovementRegistry, TransferCause, TransferDirection, FOOD,
};

const FOOD_STORES: &str = "food_stores";
const SEED: u64 = 119_304_647;
const PARENT_WORKERS: f32 = 20.0;
const SPLIT_WORKERS: u32 = 5;
const GIVER_LARDER: f32 = 400.0;
const SHELF_CLASS: &str = "dry";
const PIT_LOT_AGE: u32 = 7;
const EPSILON: f32 = 1.0e-3;
const OTHER_FACTION: FactionId = FactionId(7);

fn food_stores() -> BranchId {
    BranchId::new("food_stores")
}

struct Pair {
    app: App,
    giver: Entity,
    taker: Entity,
    giver_id: BandId,
    taker_id: BandId,
    faction: FactionId,
}

fn set_larder(app: &mut App, band: Entity, food: f32) {
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("band")
        .stores
        .reset_food(SHELF_CLASS, scalar_from_f32(food));
}

fn a_pair() -> Pair {
    let mut app = build_test_app();
    app.world.resource_mut::<SimulationConfig>().map_seed = SEED;
    app.update();
    let mut query = app.world.query_filtered::<Entity, With<ResidentBand>>();
    let parent = query.iter(&app.world).next().expect("a resident band");
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(parent).expect("band");
        cohort.working = Scalar::from_f32(PARENT_WORKERS);
        cohort.sync_size();
    }
    let split = split_band_from_parent(
        &mut app.world,
        parent,
        SPLIT_WORKERS,
        &SettleConfig {
            min_founding_workers: 1,
            parent_min_workers: 0,
        },
    )
    .expect("a stocked parent can split");
    let mut ids = app.world.query::<(Entity, &BandId)>();
    let taker = ids
        .iter(&app.world)
        .find(|(_, id)| **id == split.band)
        .map(|(e, _)| e)
        .expect("the split's band");
    run_turn(&mut app);
    set_larder(&mut app, parent, GIVER_LARDER);
    set_larder(&mut app, taker, 0.0);
    let faction = app
        .world
        .get::<PopulationCohort>(parent)
        .expect("band")
        .faction;
    let giver_id = *app.world.get::<BandId>(parent).expect("id");
    Pair {
        app,
        giver: parent,
        taker,
        giver_id,
        taker_id: split.band,
        faction,
    }
}

fn tile_of(app: &App, band: Entity) -> UVec2 {
    let cohort = app.world.get::<PopulationCohort>(band).expect("band");
    app.world
        .get::<Tile>(cohort.current_tile)
        .expect("tile")
        .position
}

/// Dig a finished pit on `tile` and put `food` in it as old dry lots.
fn dig_pit(app: &mut App, tile: UVec2, faction: FactionId, owner: Option<StoreOwner>, food: f32) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = tile_rung_span(RungId::new(food_stores(), "storage_pit"), &ladder);
    let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
    let pit = registry.place_owned(tile, food_stores(), faction, owner, &ladder);
    pit.set_position(base + width, &ladder);
    pit.contents
        .add_aged(SHELF_CLASS, scalar_from_f32(food), PIT_LOT_AGE);
}

fn pit_food(app: &App, tile: UVec2) -> f32 {
    app.world
        .resource::<TileImprovementRegistry>()
        .get(tile, food_stores())
        .expect("a pit is here")
        .contents
        .total()
        .to_f32()
}

fn crossed(app: &App, band: Entity, cause: TransferCause, direction: TransferDirection) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .last_turn_transfer_crossings
        .iter()
        .filter(|c| c.cause == cause && c.direction == direction && c.commodity == FOOD)
        .map(|c| c.amount)
        .sum()
}

/// The worked pair as a tribe of both bands, the giver its chief; the tribe's id.
fn seat_tribe(p: &mut Pair) -> core_sim::TribeId {
    let anchor = tile_of(&p.app, p.giver);
    let giver = p.giver;
    core_sim::give_band_leader(
        &mut p.app.world,
        giver,
        Some("Chief"),
        core_sim::LeaderKind::Chief,
        1,
    );
    let members: std::collections::BTreeSet<BandId> = [p.giver_id, p.taker_id].into();
    core_sim::found_scenario_tribe(&mut p.app.world, p.faction, &members, anchor, None)
        .expect("a tribe is founded")
}

/// A pair seated as a tribe with its pit on their tile, empty or holding `food`.
fn tribe_pair(food: f32) -> (Pair, UVec2) {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    let id = seat_tribe(&mut p);
    dig_pit(&mut p.app, at, p.faction, Some(StoreOwner::Tribe(id)), food);
    (p, at)
}

/// The published row of `good` for `band`, on a freshly recaptured frame.
fn row_of(app: &mut App, band: BandId, good: &str) -> sim_schema::StoreRowState {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    snapshot
        .populations
        .iter()
        .find(|cohort| cohort.band_id == band.0)
        .and_then(|cohort| cohort.store_rows.iter().find(|row| row.good == good))
        .cloned()
        .expect("the band publishes the row")
}

fn larder(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .stores
        .food()
        .total()
        .to_f32()
}

/// The giver's larder for the claims that read what a member keeps: a chief keeps his goal
/// (20 turns of use at the shipped opening target), so 150 leaves a spare under the pack's reach.
const SPARING_LARDER: f32 = 150.0;
/// The turns a run is carried for the no-ping-pong claim.
const LONG_RUN: usize = 20;
const STORE_GOAL: u32 = 20;
/// A leaderless taker's larder: over its twenty turns of use, under what its pack would carry.
const TAKER_LARDER: f32 = 50.0;
const PIT_SEED_FOOD: f32 = 12.0;

/// **MEMBERS PUT IN WHAT THEY SPARE AT THE END OF THE PASS, AND NEVER GO BELOW WHAT THEY KEEP.** The
/// chiefed giver holds 150 against a goal of twenty turns of use: the pit takes exactly what his row
/// published as giveable, the larder is left at his goal, the short leaderless taker puts in nothing,
/// and the same pair with no tribe store moves no food at all.
#[test]
fn a_member_puts_in_exactly_its_spare_and_is_never_taken_below_its_goal() {
    let (mut p, at) = tribe_pair(0.0);
    set_larder(&mut p.app, p.giver, SPARING_LARDER);
    let row = row_of(&mut p.app, p.giver_id, FOOD);
    let spare = row.give_routine;
    assert!(spare > 0, "the chief holds more than he keeps");
    assert!(
        (SPARING_LARDER - spare as f32) >= row.goal - 1.0,
        "what he keeps is his goal"
    );
    run_turn(&mut p.app);
    let put = crossed(
        &p.app,
        p.giver,
        TransferCause::IntoStore,
        TransferDirection::Out,
    );
    assert_eq!(put, spare as f32, "the pit takes exactly the spare");
    assert!((pit_food(&p.app, at) - spare as f32).abs() < EPSILON);
    let crossing = p
        .app
        .world
        .get::<PopulationCohort>(p.giver)
        .expect("band")
        .last_turn_transfer_crossings
        .iter()
        .find(|c| c.cause == TransferCause::IntoStore)
        .cloned()
        .expect("a put-in crossing");
    assert_eq!(
        crossing.store,
        Some((at.x, at.y)),
        "the crossing names the store"
    );
    assert!(
        larder(&p.app, p.giver) >= row.goal - 1.0 - row.use_per_turn,
        "never below his goal, less the turn's meal: {}",
        larder(&p.app, p.giver)
    );
    assert_eq!(
        crossed(
            &p.app,
            p.taker,
            TransferCause::IntoStore,
            TransferDirection::Out
        ),
        0.0,
        "the short taker puts in nothing"
    );

    // The same pair with no tribe store: no food leaves the giver by anyone's leave.
    let mut control = a_pair();
    set_larder(&mut control.app, control.giver, SPARING_LARDER);
    run_turn(&mut control.app);
    assert_eq!(
        crossed(
            &control.app,
            control.giver,
            TransferCause::IntoStore,
            TransferDirection::Out
        ),
        0.0
    );
    assert_eq!(
        control
            .app
            .world
            .get::<PopulationCohort>(control.giver)
            .expect("band")
            .last_turn_food_transfers
            .sent(),
        0.0,
        "a world with no tribe store behaves as before"
    );
}

/// **A LEADERLESS MEMBER KEEPS THE DEFAULT CHIEF FOOD GOAL IN TURNS.** The taker has no chief and the
/// giver is short, so only the taker can put in: it keeps twenty turns of its use, whatever the
/// giveable figure says.
#[test]
fn a_leaderless_member_keeps_the_default_food_goal_in_turns() {
    let (mut p, at) = tribe_pair(0.0);
    set_larder(&mut p.app, p.giver, 0.0);
    set_larder(&mut p.app, p.taker, TAKER_LARDER);
    let row = row_of(&mut p.app, p.taker_id, FOOD);
    let labor = p.app.world.resource::<core_sim::LaborConfigHandle>().get();
    let turns = labor
        .band_orders
        .starting_target_for("food")
        .expect("the chief's default food order") as f32;
    let keeps = turns * row.use_per_turn;
    run_turn(&mut p.app);
    let put = crossed(
        &p.app,
        p.taker,
        TransferCause::IntoStore,
        TransferDirection::Out,
    );
    assert!(
        row.give_routine as f32 > put,
        "the default goal binds, not the giveable figure ({})",
        row.give_routine
    );
    assert_eq!(
        put,
        (TAKER_LARDER - keeps).floor(),
        "it puts in what is over twenty turns of its use"
    );
    assert!(
        larder(&p.app, p.taker) >= keeps - row.use_per_turn - 1.0,
        "the taker keeps its twenty turns"
    );
    assert!((pit_food(&p.app, at) - put).abs() < EPSILON);
}

/// **A STORE'S GOAL IS THE MOST IT TAKES.** A pit holding 12 with a goal of 20 takes 8 more; a goal of
/// 0 takes none; clearing the goal takes what members spare again.
#[test]
fn a_stores_goal_caps_what_it_takes_and_zero_takes_none() {
    let (mut p, at) = tribe_pair(PIT_SEED_FOOD);
    set_larder(&mut p.app, p.giver, SPARING_LARDER);
    set_larder(&mut p.app, p.taker, SPARING_LARDER);
    apply_store_goal(
        &mut p.app.world,
        p.faction,
        at,
        FOOD_STORES,
        FOOD,
        Some(STORE_GOAL),
    )
    .expect("the chief's tribe sets a goal on its store");
    run_turn(&mut p.app);
    assert!(
        (pit_food(&p.app, at) - STORE_GOAL as f32).abs() < EPSILON,
        "12 held, goal 20: the pit holds 20 ({})",
        pit_food(&p.app, at)
    );
    let put: f32 = [p.giver, p.taker]
        .iter()
        .map(|band| {
            crossed(
                &p.app,
                *band,
                TransferCause::IntoStore,
                TransferDirection::Out,
            )
        })
        .sum();
    assert_eq!(
        put,
        STORE_GOAL as f32 - PIT_SEED_FOOD,
        "the two members put in 8 between them"
    );

    // Goal 0: none.
    let (mut none, at) = tribe_pair(PIT_SEED_FOOD);
    set_larder(&mut none.app, none.giver, SPARING_LARDER);
    set_larder(&mut none.app, none.taker, SPARING_LARDER);
    apply_store_goal(
        &mut none.app.world,
        none.faction,
        at,
        FOOD_STORES,
        FOOD,
        Some(0),
    )
    .expect("a goal of nothing");
    run_turn(&mut none.app);
    assert!((pit_food(&none.app, at) - PIT_SEED_FOOD).abs() < EPSILON);

    // Cleared: back to as much as members spare.
    apply_store_goal(
        &mut none.app.world,
        none.faction,
        at,
        FOOD_STORES,
        FOOD,
        None,
    )
    .expect("the goal is cleared");
    run_turn(&mut none.app);
    assert!(pit_food(&none.app, at) > PIT_SEED_FOOD, "it takes again");
}

/// **EVERY REFUSAL OF `store_goal`, IN WORDS.**
#[test]
fn store_goal_refuses_in_words() {
    let (mut p, at) = tribe_pair(PIT_SEED_FOOD);
    let set = |p: &mut Pair, faction: FactionId, x: u32, branch: &str, good: &str, v| {
        apply_store_goal(
            &mut p.app.world,
            faction,
            UVec2::new(x, at.y),
            branch,
            good,
            v,
        )
    };
    let faction = p.faction;
    assert_eq!(
        set(&mut p, faction, at.x + 1, FOOD_STORES, FOOD, Some(5)),
        Err(format!(
            "There is no food_stores store at ({}, {}).",
            at.x + 1,
            at.y
        ))
    );
    assert_eq!(
        set(&mut p, OTHER_FACTION, at.x, FOOD_STORES, FOOD, Some(5)),
        Err(format!(
            "The store at ({}, {}) is not one of your people's.",
            at.x, at.y
        ))
    );
    assert_eq!(
        set(&mut p, faction, at.x, FOOD_STORES, "stone", Some(5)),
        Err(format!(
            "The store at ({}, {}) cannot hold stone - a food store holds provisions, a storehouse holds materials and gear.",
            at.x, at.y
        ))
    );
    // An empty food store may still be told what to take: provisions it holds none of is accepted.
    assert_eq!(
        set(&mut p, faction, at.x, FOOD_STORES, "no_such_good", Some(5)),
        Err(format!(
            "The store at ({}, {}) cannot hold no_such_good - a food store holds provisions, a storehouse holds materials and gear.",
            at.x, at.y
        ))
    );
    assert_eq!(
        set(&mut p, faction, at.x, FOOD_STORES, FOOD, None),
        Err(format!(
            "The store at ({}, {}) has no goal for provisions to clear.",
            at.x, at.y
        ))
    );
    set(&mut p, faction, at.x, FOOD_STORES, FOOD, Some(5)).expect("a goal on a held good");
    set(&mut p, faction, at.x, FOOD_STORES, FOOD, None).expect("and cleared");

    // A band's store, not a tribe's.
    let mut band = a_pair();
    let at = tile_of(&band.app, band.taker);
    dig_pit(
        &mut band.app,
        at,
        band.faction,
        Some(StoreOwner::Band(band.giver_id)),
        PIT_SEED_FOOD,
    );
    assert_eq!(
        apply_store_goal(
            &mut band.app.world,
            band.faction,
            at,
            FOOD_STORES,
            FOOD,
            Some(5)
        ),
        Err(format!(
            "The store at ({}, {}) is not your tribe's - only a tribe's store takes a goal.",
            at.x, at.y
        ))
    );

    // A tribe with no leader at all: its post is empty (acting or settled).
    let (mut leaderless, at) = tribe_pair(PIT_SEED_FOOD);
    vacate_tribe_post(&mut leaderless);
    assert_eq!(
        apply_store_goal(
            &mut leaderless.app.world,
            leaderless.faction,
            at,
            FOOD_STORES,
            FOOD,
            Some(5)
        ),
        Err(
            "The tribe has no leader yet - a store goal needs one; move its goods by hand."
                .to_string()
        )
    );
}

/// Settle the tribe's leader in the tribe's own post.
fn settle_tribe_leader(p: &mut Pair, id: core_sim::TribeId) {
    p.app
        .world
        .resource_scope::<core_sim::TribeRegistry, _>(|world, mut tribes| {
            world.resource_scope::<core_sim::LeaderRegistry, _>(|_, mut registry| {
                let tribe = tribes.get_mut(id).expect("the tribe");
                let leader = tribe.leader.id;
                core_sim::leaders::settle_in_tribe(&mut registry, tribe, leader, 0);
            });
        });
}

/// The tribe in `p` (its one tribe), by id.
fn tribe_id_of(p: &mut Pair) -> core_sim::TribeId {
    p.app
        .world
        .resource::<core_sim::TribeRegistry>()
        .iter()
        .next()
        .map(|tribe| tribe.id)
        .expect("a tribe")
}

/// The tribe's post is empty: its settled leader goes to the pool.
fn vacate_tribe_post(p: &mut Pair) {
    let id = tribe_id_of(p);
    settle_tribe_leader(p, id);
    p.app
        .world
        .resource_scope::<core_sim::LeaderRegistry, _>(|_, mut registry| {
            core_sim::leaders::release_tribe_post(&mut registry, id);
        });
}

/// **WHO MAY SET A TRIBE STORE'S GOALS: THE TRIBE'S LEADER, ACTING OR SETTLED**, wherever the
/// leader's old band post stands - a settled leader leaves the seat band's post empty.
#[test]
fn a_tribe_with_an_acting_or_settled_leader_takes_a_goal_and_one_with_none_does_not() {
    let goal = |p: &mut Pair, at: UVec2| {
        apply_store_goal(&mut p.app.world, p.faction, at, FOOD_STORES, FOOD, Some(5))
    };
    // Acting: a member band's leader stands in, still in the band's post.
    let (mut acting, at) = tribe_pair(PIT_SEED_FOOD);
    let id = tribe_id_of(&mut acting);
    assert!(
        acting
            .app
            .world
            .resource::<core_sim::TribeRegistry>()
            .get(id)
            .expect("tribe")
            .leader
            .acting,
        "liveness: the founding leader acts"
    );
    goal(&mut acting, at).expect("an acting leader sets goals");
    // Settled, with the seat band's own post empty.
    let (mut settled, at) = tribe_pair(PIT_SEED_FOOD);
    let id = tribe_id_of(&mut settled);
    settle_tribe_leader(&mut settled, id);
    let giver = settled.giver;
    settled
        .app
        .world
        .get_mut::<core_sim::BandLeadership>(giver)
        .expect("leadership")
        .leader = None;
    goal(&mut settled, at).expect("a settled leader sets goals with the band post empty");
    // None.
    let (mut none, at) = tribe_pair(PIT_SEED_FOOD);
    vacate_tribe_post(&mut none);
    assert!(goal(&mut none, at)
        .expect_err("no leader")
        .contains("no leader yet"));
}

/// **A STORE'S GOALS GO WITH ITS TRIBE**: another owner, none, or a tribe that is gone, and the store
/// starts clean; the same owner keeps them.
#[test]
fn a_stores_goals_do_not_outlive_its_tribe() {
    let (mut p, at) = tribe_pair(PIT_SEED_FOOD);
    let id = tribe_id_of(&mut p);
    apply_store_goal(&mut p.app.world, p.faction, at, FOOD_STORES, FOOD, Some(5)).expect("goal");
    let goals = |p: &Pair| {
        p.app
            .world
            .resource::<TileImprovementRegistry>()
            .get(at, food_stores())
            .expect("pit")
            .store_goals
            .len()
    };
    assert_eq!(goals(&p), 1, "liveness");
    {
        let mut registry = p.app.world.resource_mut::<TileImprovementRegistry>();
        let pit = registry.get_mut(at, food_stores()).expect("pit");
        pit.set_owner(Some(StoreOwner::Tribe(id)));
    }
    assert_eq!(goals(&p), 1, "the same tribe keeps its goals");
    {
        let mut registry = p.app.world.resource_mut::<TileImprovementRegistry>();
        let pit = registry.get_mut(at, food_stores()).expect("pit");
        pit.set_owner(Some(StoreOwner::Tribe(core_sim::TribeId(u64::MAX))));
    }
    assert_eq!(goals(&p), 0, "another tribe starts clean");

    // A tribe that goes: the sweep drops its owner and its goals together.
    let (mut gone, at) = tribe_pair(PIT_SEED_FOOD);
    apply_store_goal(
        &mut gone.app.world,
        gone.faction,
        at,
        FOOD_STORES,
        FOOD,
        Some(5),
    )
    .expect("goal");
    {
        let mut registry = gone.app.world.resource_mut::<TileImprovementRegistry>();
        let pit = registry.get_mut(at, food_stores()).expect("pit");
        pit.owner = Some(StoreOwner::Tribe(core_sim::TribeId(u64::MAX)));
    }
    run_turn(&mut gone.app);
    let registry = gone.app.world.resource::<TileImprovementRegistry>();
    let pit = registry.get(at, food_stores()).expect("pit");
    assert!(pit.store_goals.is_empty(), "no goals without a tribe");
    assert!(pit.owner_tribe().is_none());
}

/// **NO PING-PONG.** Two members both holding more than they keep, twenty turns: the pit fills from the
/// chiefed giver and the leaderless taker, and no band both puts in and draws out in a turn, and
/// nothing is drawn back out while nobody is short.
#[test]
fn twenty_turns_of_two_members_never_cross_goods_back_and_forth() {
    let (mut p, at) = tribe_pair(0.0);
    set_larder(&mut p.app, p.giver, GIVER_LARDER);
    set_larder(&mut p.app, p.taker, GIVER_LARDER);
    let mut put_total = 0.0;
    for turn in 0..LONG_RUN {
        run_turn(&mut p.app);
        for band in [p.giver, p.taker] {
            let into = crossed(
                &p.app,
                band,
                TransferCause::IntoStore,
                TransferDirection::Out,
            );
            let from = crossed(
                &p.app,
                band,
                TransferCause::FromStore,
                TransferDirection::In,
            );
            put_total += into;
            assert!(
                into == 0.0 || from == 0.0,
                "turn {turn}: a band put in {into} and drew {from}"
            );
            assert_eq!(
                from, 0.0,
                "turn {turn}: nobody is short, nothing comes back"
            );
        }
    }
    assert!(put_total > 0.0, "the run is live: the pit was filled");
    assert!(
        (pit_food(&p.app, at) - put_total).abs() < 1.0,
        "the pit holds what went in, less its own rot ({} of {put_total})",
        pit_food(&p.app, at)
    );
}

/// **A STORE THAT IS FALLING IN TAKES NOTHING, AND A STORE NO TRIBE OWNS TAKES NOTHING.**
#[test]
fn a_falling_store_and_an_ownerless_one_take_no_puts() {
    let (mut falling, at) = tribe_pair(PIT_SEED_FOOD);
    {
        let ladder = falling.app.world.resource::<LadderConfigHandle>().get();
        let (base, width) = tile_rung_span(RungId::new(food_stores(), "storage_pit"), &ladder);
        let mut registry = falling.app.world.resource_mut::<TileImprovementRegistry>();
        registry
            .get_mut(at, food_stores())
            .expect("the pit")
            .set_position(base + width * 0.5, &ladder);
    }
    set_larder(&mut falling.app, falling.giver, SPARING_LARDER);
    run_turn(&mut falling.app);
    assert_eq!(
        crossed(
            &falling.app,
            falling.giver,
            TransferCause::IntoStore,
            TransferDirection::Out
        ),
        0.0,
        "a falling store takes nothing"
    );

    let mut open = a_pair();
    let at = tile_of(&open.app, open.taker);
    dig_pit(&mut open.app, at, open.faction, None, PIT_SEED_FOOD);
    set_larder(&mut open.app, open.giver, SPARING_LARDER);
    run_turn(&mut open.app);
    assert_eq!(
        crossed(
            &open.app,
            open.giver,
            TransferCause::IntoStore,
            TransferDirection::Out
        ),
        0.0,
        "an ownerless pit is nobody's to fill"
    );
}

const GOODS_STORES: &str = "goods_stores";
const HIDE: &str = "hide";
const BONE: &str = "bone";
const STOCKED_UNITS: f32 = 20.0;
/// The storehouse's room, in weight: the giver's spare gear and hide (both wear out in 60 turns) fill it, so
/// bone (240 turns), which sorts before hide by name, finds none.
const ROOM_WEIGHT: f32 = 40.0;
const READING: f32 = 0.5;

/// **WHAT WEARS SOONEST GOES IN FIRST, AND A MATERIAL KEEPS ITS READING.** A tribe's storehouse with room
/// for forty of weight: the chiefed giver holds twenty hide (open life 60) and twenty bone (240) over
/// what he keeps. The hide goes in whole and the room is used up before any bone, though bone sorts first
/// by name. The batch in the store is the giver's own, reading intact.
#[test]
fn what_wears_soonest_goes_in_first_with_its_reading_intact() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    let id = seat_tribe(&mut p);
    {
        let ladder = p.app.world.resource::<LadderConfigHandle>().get();
        let rung = RungId::new(BranchId::new(GOODS_STORES), "storehouse");
        let (base, width) = tile_rung_span(rung, &ladder);
        let mut registry = p.app.world.resource_mut::<TileImprovementRegistry>();
        registry
            .place_owned(
                at,
                BranchId::new(GOODS_STORES),
                p.faction,
                Some(StoreOwner::Tribe(id)),
                &ladder,
            )
            .set_position(base + width, &ladder);
        let mut config = (*p
            .app
            .world
            .resource::<core_sim::DemographicsConfigHandle>()
            .get())
        .clone();
        for store in config.keeping.fixed_stores.iter_mut() {
            if store.rung == rung {
                store.capacity = ROOM_WEIGHT;
            }
        }
        p.app
            .world
            .resource_mut::<core_sim::DemographicsConfigHandle>()
            .replace(std::sync::Arc::new(config));
    }
    for material in [HIDE, BONE] {
        p.app
            .world
            .get_mut::<PopulationCohort>(p.giver)
            .expect("band")
            .stores
            .deposit_material(
                material,
                core_sim::BandKey(vec![0, 0]),
                scalar_from_f32(STOCKED_UNITS),
                &std::collections::BTreeMap::from([("toughness".to_string(), READING)]),
            );
    }
    let hide_spare = row_of(&mut p.app, p.giver_id, HIDE).give_routine;
    let taker_hide_spare = row_of(&mut p.app, p.taker_id, HIDE).give_routine;
    assert!(
        row_of(&mut p.app, p.giver_id, BONE).give_routine > 0,
        "bone is spare too"
    );
    run_turn(&mut p.app);
    let registry = p.app.world.resource::<TileImprovementRegistry>();
    let house = registry
        .get(at, BranchId::new(GOODS_STORES))
        .expect("the storehouse");
    assert_eq!(
        house.goods_materials.material_total(HIDE).to_f32(),
        (hide_spare + taker_hide_spare) as f32,
        "hide wears soonest: all of both members' spare goes in"
    );
    assert_eq!(
        house.goods_materials.material_total(BONE).to_f32(),
        0.0,
        "no room is left for bone"
    );
    let (_, batch) = house
        .goods_materials
        .material_batches(HIDE)
        .next()
        .expect("a hide batch");
    assert_eq!(batch.characteristics.get("toughness"), Some(&READING));
    let giver_put: f32 = p
        .app
        .world
        .get::<PopulationCohort>(p.giver)
        .expect("band")
        .last_turn_transfer_crossings
        .iter()
        .filter(|c| c.commodity == HIDE && c.cause == TransferCause::IntoStore)
        .map(|c| c.amount)
        .sum();
    assert_eq!(
        giver_put, hide_spare as f32,
        "booked IntoStore on the giver"
    );
}

/// **A GOAL FOR A GOOD THE STORE HOLDS NONE OF IS FINE**: a goal of 0 set on an empty tribe storehouse
/// keeps hide out while bone still goes in; a good the kind cannot hold (food) is refused.
#[test]
fn a_zero_goal_on_an_empty_storehouse_keeps_that_good_out() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    let id = seat_tribe(&mut p);
    {
        let ladder = p.app.world.resource::<LadderConfigHandle>().get();
        let rung = RungId::new(BranchId::new(GOODS_STORES), "storehouse");
        let (base, width) = tile_rung_span(rung, &ladder);
        p.app
            .world
            .resource_mut::<TileImprovementRegistry>()
            .place_owned(
                at,
                BranchId::new(GOODS_STORES),
                p.faction,
                Some(StoreOwner::Tribe(id)),
                &ladder,
            )
            .set_position(base + width, &ladder);
    }
    apply_store_goal(&mut p.app.world, p.faction, at, GOODS_STORES, HIDE, Some(0))
        .expect("a goal on an empty store");
    assert!(
        apply_store_goal(&mut p.app.world, p.faction, at, GOODS_STORES, FOOD, Some(5))
            .unwrap_err()
            .contains("cannot hold")
    );
    for material in [HIDE, BONE] {
        p.app
            .world
            .get_mut::<PopulationCohort>(p.giver)
            .expect("band")
            .stores
            .deposit_material(
                material,
                core_sim::BandKey(vec![0, 0]),
                scalar_from_f32(STOCKED_UNITS),
                &std::collections::BTreeMap::from([("toughness".to_string(), READING)]),
            );
    }
    run_turn(&mut p.app);
    let registry = p.app.world.resource::<TileImprovementRegistry>();
    let house = registry
        .get(at, BranchId::new(GOODS_STORES))
        .expect("the storehouse");
    assert_eq!(house.goods_materials.material_total(HIDE).to_f32(), 0.0);
    assert!(house.goods_materials.material_total(BONE).to_f32() > 0.0);
}

const CLUBS: &str = "clubs";
const CLUB_TIER: &str = "plain";
/// Militiamen the chief's band calls in the weapons claims.
const MILITIA_CALLED: u32 = 6;
/// Clubs held over the militia in the second claim.
const SPARE_CLUBS: u32 = 4;
/// Clubs the open air may wear out of an idle shelf over the run (weathering is unchanged).
const WEATHERED_AWAY: u32 = 2;

/// Replace `band`'s shelf with `clubs` clubs and set its militia to `militia`.
fn arm_militia(app: &mut App, band: Entity, clubs: u32, militia: u32) {
    let mut kit = core_sim::BandEquipment::default();
    kit.stock(CLUBS, clubs, CLUB_TIER, None);
    *app.world
        .get_mut::<core_sim::BandEquipment>(band)
        .expect("ledger") = kit;
    app.world
        .get_mut::<core_sim::LaborAllocation>(band)
        .expect("allocation")
        .militia = militia;
}

fn clubs_held(app: &App, band: Entity) -> u32 {
    app.world
        .get::<core_sim::BandEquipment>(band)
        .expect("ledger")
        .live_units(
            CLUBS,
            &app.world
                .resource::<core_sim::EquipmentConfigHandle>()
                .get(),
        )
}

/// A pair seated as a tribe with an empty storehouse on the taker's tile.
fn tribe_with_storehouse() -> Pair {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    let id = seat_tribe(&mut p);
    let ladder = p.app.world.resource::<LadderConfigHandle>().get();
    let rung = RungId::new(BranchId::new(GOODS_STORES), "storehouse");
    let (base, width) = tile_rung_span(rung, &ladder);
    p.app
        .world
        .resource_mut::<TileImprovementRegistry>()
        .place_owned(
            at,
            BranchId::new(GOODS_STORES),
            p.faction,
            Some(StoreOwner::Tribe(id)),
            &ladder,
        )
        .set_position(base + width, &ladder);
    p
}

fn clubs_crossed(app: &App, band: Entity, cause: TransferCause) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .last_turn_transfer_crossings
        .iter()
        .filter(|c| c.cause == cause && c.commodity == CLUBS)
        .map(|c| c.amount)
        .sum()
}

/// **A BAND NEVER STORES A WEAPON ITS MILITIA NEEDS** (#1077): clubs equal to the militia go into no
/// tribe store, and with more only the extra goes in, over 20 turns with no ping-pong. The giver
/// never drops below its militia.
#[test]
fn a_militia_keeps_its_weapons_out_of_the_tribe_store() {
    for (clubs, may_put) in [
        (MILITIA_CALLED, 0.0),
        (MILITIA_CALLED + SPARE_CLUBS, SPARE_CLUBS as f32),
    ] {
        let mut p = tribe_with_storehouse();
        arm_militia(&mut p.app, p.giver, clubs, MILITIA_CALLED);
        arm_militia(&mut p.app, p.taker, 0, 0);
        let mut put = 0.0;
        for turn in 0..LONG_RUN {
            run_turn(&mut p.app);
            let into = clubs_crossed(&p.app, p.giver, TransferCause::IntoStore);
            let from = clubs_crossed(&p.app, p.giver, TransferCause::FromStore);
            put += into;
            assert!(
                into == 0.0 || from == 0.0,
                "turn {turn}: put in {into}, drew {from}"
            );
        }
        assert!(
            clubs == MILITIA_CALLED || put > 0.0,
            "LIVENESS: clubs over the militia's need are put in"
        );
        assert!(
            put <= may_put,
            "{clubs} clubs against a militia of {MILITIA_CALLED}: put in {put}, may put {may_put}"
        );
        // The clubs lying in the open wear as spare gear does (a tail unit breaks in about ten
        // turns), so the band may hold one fewer than it began with, never a put-in's worth fewer.
        assert!(
            clubs_held(&p.app, p.giver) + put as u32 + WEATHERED_AWAY >= clubs,
            "the clubs stay with the band"
        );
    }
}

/// Spears in the tribe store, fewer than the militia it arms.
const TRIBE_SPEARS: u32 = 3;

/// **A MILITIA ARMED FROM A TRIBE STORE NEVER SENDS THE WEAPON BACK** (#1077): over 20 turns no band
/// puts spears into the store while it draws them, and the taker puts none in at all.
#[test]
fn a_militia_armed_from_a_tribe_store_does_not_ping_pong() {
    let mut p = tribe_with_storehouse();
    let at = tile_of(&p.app, p.taker);
    p.app
        .world
        .resource_mut::<TileImprovementRegistry>()
        .get_mut(at, BranchId::new(GOODS_STORES))
        .expect("the storehouse")
        .goods_items
        .place_batches(
            "spears",
            vec![core_sim::EquipmentBatch {
                count: TRIBE_SPEARS,
                tier: "flint".to_string(),
                grade: None,
                wear: 0.0,
            }],
        );
    arm_militia(&mut p.app, p.giver, 0, 0);
    arm_militia(&mut p.app, p.taker, 0, MILITIA_CALLED_SMALL);
    // Fed bands keep their workers, so the militia the store arms stays four strong all run.
    for band in [p.giver, p.taker] {
        set_larder(&mut p.app, band, FED_LARDER);
    }
    let mut drawn = 0.0;
    for turn in 0..LONG_RUN {
        run_turn(&mut p.app);
        for band in [p.giver, p.taker] {
            let crossed = |cause| {
                p.app
                    .world
                    .get::<PopulationCohort>(band)
                    .expect("band")
                    .last_turn_transfer_crossings
                    .iter()
                    .filter(|c| c.cause == cause && c.commodity == "spears")
                    .map(|c| c.amount)
                    .sum::<f32>()
            };
            let (into, from) = (
                crossed(TransferCause::IntoStore),
                crossed(TransferCause::FromStore),
            );
            assert!(
                into == 0.0 || from == 0.0,
                "turn {turn}: put in {into}, drew {from}"
            );
            if band == p.taker {
                drawn += from;
                assert_eq!(into, 0.0, "turn {turn}: the militia's spears go back");
            }
        }
    }
    assert!(drawn > 0.0, "LIVENESS: the militia drew the store's spears");
}

/// Food each band holds in the ping-pong test: more than twenty turns eat.
const FED_LARDER: f32 = 5_000.0;
/// Militiamen of the taker in the ping-pong test.
const MILITIA_CALLED_SMALL: u32 = 4;

const BONE_AWL: &str = "bone_awl";
const AWLS_HELD: u32 = 5;
const AWL_TIER: &str = "plain";

fn awls_held(app: &App, band: Entity) -> u32 {
    app.world
        .get::<core_sim::BandEquipment>(band)
        .expect("ledger")
        .live_units(
            BONE_AWL,
            &app.world
                .resource::<core_sim::EquipmentConfigHandle>()
                .get(),
        )
}

/// **A BENCH TOOL STAYS WITH ITS BAND** (#1077): over 20 turns a member's idle awls go into no tribe
/// store and to no neighbour, while the spare clubs beside them do go in (liveness), and a
/// `store_goal` for one is refused in words (a goal can still be cleared).
#[test]
fn a_members_idle_bench_tools_are_never_put_in_a_tribe_store() {
    let mut p = tribe_with_storehouse();
    arm_militia(&mut p.app, p.giver, SPARE_CLUBS, 0);
    arm_militia(&mut p.app, p.taker, 0, 0);
    for band in [p.giver, p.taker] {
        p.app
            .world
            .get_mut::<core_sim::BandEquipment>(band)
            .expect("ledger")
            .stock(BONE_AWL, AWLS_HELD, AWL_TIER, None);
    }
    let mut clubs_put = 0.0;
    let mut awls_moved = 0.0;
    for _ in 0..LONG_RUN {
        run_turn(&mut p.app);
        for band in [p.giver, p.taker] {
            clubs_put += clubs_crossed(&p.app, band, TransferCause::IntoStore);
            awls_moved += p
                .app
                .world
                .get::<PopulationCohort>(band)
                .expect("band")
                .last_turn_transfer_crossings
                .iter()
                .filter(|c| c.commodity == BONE_AWL)
                .map(|c| c.amount)
                .sum::<f32>();
        }
    }
    assert!(clubs_put > 0.0, "LIVENESS: spare clubs go into the store");
    assert_eq!(awls_moved, 0.0, "no awl crossed to a store or a neighbour");
    assert!(awls_held(&p.app, p.giver) > 0 && awls_held(&p.app, p.taker) > 0);
    let at = tile_of(&p.app, p.taker);
    let refused = apply_store_goal(
        &mut p.app.world,
        p.faction,
        at,
        GOODS_STORES,
        BONE_AWL,
        Some(AWLS_HELD),
    );
    assert_eq!(
        refused,
        Err("A storehouse does not take bench tools.".to_string())
    );
}

/// The shipped reaches: a tribe's store serves a member at `reach_tiles_in_tribe`, every other store at
/// `reach_tiles`.
fn reaches(app: &App) -> core_sim::fixed_store::StoreReach {
    core_sim::fixed_store::StoreReach::of(
        &app.world
            .resource::<core_sim::SupplyNetworkConfigHandle>()
            .get(),
    )
}

/// The pair's pit, dug `steps` tiles east of their camp and owned by the tribe; its tile.
fn tribe_pit_out(steps: u32) -> (Pair, UVec2) {
    let mut p = a_pair();
    let camp = tile_of(&p.app, p.taker);
    let at = UVec2::new(camp.x + steps, camp.y);
    let id = seat_tribe(&mut p);
    dig_pit(&mut p.app, at, p.faction, Some(StoreOwner::Tribe(id)), 0.0);
    (p, at)
}

/// **A MEMBER PUTS INTO ITS TRIBE'S STORE AT THE TRIBE'S REACH, AND NOT PAST IT**: a pit 5 tiles out
/// (`reach_tiles_in_tribe`) takes the chief's spare, past a band's own `reach_tiles` of 3; the same pit
/// one tile further takes nothing.
#[test]
fn a_member_puts_in_at_the_tribes_reach_and_not_one_tile_past_it() {
    let probe = a_pair();
    let reach = reaches(&probe.app);
    assert!(
        reach.tribe > reach.band,
        "liveness: the tribe's reach is wider"
    );
    for (steps, serves) in [(reach.tribe, true), (reach.tribe + 1, false)] {
        let (mut p, at) = tribe_pit_out(steps);
        set_larder(&mut p.app, p.giver, SPARING_LARDER);
        run_turn(&mut p.app);
        let put = crossed(
            &p.app,
            p.giver,
            TransferCause::IntoStore,
            TransferDirection::Out,
        );
        if serves {
            assert!(put > 0.0, "{steps} tiles out the pit takes the spare");
            assert!((pit_food(&p.app, at) - put).abs() < EPSILON);
        } else {
            assert_eq!(put, 0.0, "{steps} tiles out is past the tribe's reach");
            assert_eq!(pit_food(&p.app, at), 0.0);
        }
    }
}

/// **WHO MAY FETCH AT WHAT DISTANCE**: a member fetches from its tribe's store at the tribe's reach and
/// not past it, nearest first; a non-member of that tribe gets none at 4 or 5; a band's own store (and a
/// store nobody's tribe owns) serves at the band's reach alone, so one at 4 does not serve.
#[test]
fn a_tribe_store_is_fetchable_at_the_tribes_reach_by_its_members_alone() {
    use core_sim::fixed_store::{fetchable_over, OpenStore};
    let (p, _) = tribe_pit_out(0);
    let reach = reaches(&p.app);
    let tribes = p.app.world.resource::<core_sim::TribeRegistry>();
    let tribe = tribes.iter().next().expect("a tribe").id;
    let width = p.app.world.resource::<core_sim::TileRegistry>().width;
    let grid = (width, false);
    let camp = UVec2::new(0, 0);
    let store = |steps: u32, owner: Option<core_sim::TribeId>| OpenStore {
        tile: UVec2::new(camp.x + steps, camp.y),
        branch: food_stores(),
        faction: p.faction,
        tribe: owner,
        held: std::collections::BTreeMap::new(),
    };
    let stores = [
        store(reach.tribe + 1, Some(tribe)),
        store(reach.tribe, Some(tribe)),
        store(reach.band, Some(tribe)),
    ];
    let seen = |band: BandId, stores: &[OpenStore]| -> Vec<u32> {
        fetchable_over(stores, Some(tribes), reach, grid, band, p.faction, camp)
            .into_iter()
            .map(|(distance, _)| distance)
            .collect()
    };
    assert_eq!(
        seen(p.taker_id, &stores),
        vec![reach.band, reach.tribe],
        "a member sees its tribe's stores within the tribe's reach, nearest first, and none past it"
    );
    assert!(
        seen(BandId(u64::MAX), &stores).is_empty(),
        "a non-member gets none of a tribe's stores at {} or {}",
        reach.band + 1,
        reach.tribe
    );
    let owned_by_nobody = [
        store(reach.band + 1, None),
        store(reach.tribe, None),
        store(reach.band, None),
    ];
    assert_eq!(
        seen(p.taker_id, &owned_by_nobody),
        vec![reach.band],
        "a store no tribe owns serves at the band's reach: one at {} does not",
        reach.band + 1
    );
}
