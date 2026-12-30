//! **OPEN STORES GIVE TO A SHORT BAND BEFORE ANY NEIGHBOUR IS ASKED (#1077 stage 2).**
//!
//! A store nobody with rights is near, an ownerless one and a tribe's give to a band short of food
//! before a neighbour does, and the player's `supply_move` may name such a store as the source. Each
//! claim runs real turns on a pair of bands (a giver with a full larder, a taker with none) and
//! carries a control run without the store, so the figures are read against what the giver sent.

use bevy::math::UVec2;
use bevy::prelude::{App, Entity, With};
use core_sim::logistics_commands::{apply_supply_fill, apply_supply_move_from_store};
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
const PIT_FOOD: f32 = 12.0;
const BIG_PIT_FOOD: f32 = 5_000.0;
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

/// What the store's lots held, `(age, amount)`, oldest first.
fn pit_lots(app: &App, tile: UVec2) -> Vec<(u32, f32)> {
    app.world
        .resource::<TileImprovementRegistry>()
        .get(tile, food_stores())
        .expect("a pit is here")
        .contents
        .lots()
        .into_iter()
        .map(|(_, lot)| (lot.age, lot.amount.to_f32()))
        .collect()
}

/// The taker's published food row on a freshly recaptured, round-tripped snapshot.
fn taker_row(app: &mut App, band: BandId) -> sim_schema::StoreRowState {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let frame = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == band.0)
        .and_then(|cohort| cohort.store_rows.iter().find(|row| row.good == FOOD))
        .cloned()
        .expect("the band publishes a food row")
}

fn transfer_received_turn(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .last_turn_food_transfers
        .received()
}

/// **AN OWNERLESS PIT GIVES A SHORT BAND ITS SHORTFALL AT THE TURN'S PASS**, with no command and no
/// neighbour asked: the giver's larder is untouched, the pit loses exactly what the taker's ledger
/// says crossed, and the lots that moved kept their age.
#[test]
fn an_ownerless_pit_feeds_a_short_band_and_the_neighbour_is_not_asked() {
    let mut control = a_pair();
    run_turn(&mut control.app);
    let control_received = transfer_received_turn(&control.app, control.taker);
    assert_eq!(
        control_received, 0.0,
        "control: with no store nothing reaches him"
    );

    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    dig_pit(&mut p.app, at, p.faction, None, PIT_FOOD);
    let giver_before = p
        .app
        .world
        .get::<PopulationCohort>(p.giver)
        .unwrap()
        .stores
        .get(FOOD)
        .to_f32();
    run_turn(&mut p.app);
    let fetched = crossed(
        &p.app,
        p.taker,
        TransferCause::FromStore,
        TransferDirection::In,
    );
    assert!(fetched > 0.0, "liveness: the pit gave");
    assert!(
        (pit_food(&p.app, at) - (PIT_FOOD - fetched)).abs() < EPSILON,
        "the pit lost exactly what crossed: {} of {PIT_FOOD}, crossed {fetched}",
        pit_food(&p.app, at)
    );
    assert!(
        (transfer_received_turn(&p.app, p.taker) - fetched).abs() < EPSILON,
        "the taker's food ledger carries it as received"
    );
    assert_eq!(
        crossed(
            &p.app,
            p.giver,
            TransferCause::Delivered,
            TransferDirection::Out
        ),
        0.0,
        "no neighbour was asked"
    );
    let giver_after = p
        .app
        .world
        .get::<PopulationCohort>(p.giver)
        .unwrap()
        .stores
        .get(FOOD)
        .to_f32();
    assert!(
        giver_after <= giver_before,
        "the giver only ate: {giver_before} -> {giver_after}"
    );
    assert!(
        pit_lots(&p.app, at)
            .iter()
            .all(|(age, _)| *age >= PIT_LOT_AGE),
        "what stayed in the pit is still the old lot: {:?}",
        pit_lots(&p.app, at)
    );
    let aged: Vec<u32> = p
        .app
        .world
        .get::<PopulationCohort>(p.taker)
        .unwrap()
        .stores
        .food()
        .lots()
        .into_iter()
        .map(|(_, lot)| lot.age)
        .collect();
    assert!(
        aged.iter().all(|age| *age >= PIT_LOT_AGE),
        "what the taker holds kept the pit's age, not a fresh lot's: {aged:?}"
    );
}

/// **THE OWNER NEAR MAKES IT CLOSED**: a pit its own band has a camp within reach of is not open to
/// anyone else; the same pit with its owner gone is.
#[test]
fn a_pit_whose_owner_is_near_is_closed_and_one_whose_owner_is_gone_is_open() {
    let mut near = a_pair();
    let at = tile_of(&near.app, near.taker);
    dig_pit(
        &mut near.app,
        at,
        near.faction,
        Some(StoreOwner::Band(near.giver_id)),
        PIT_FOOD,
    );
    run_turn(&mut near.app);
    assert_eq!(pit_food(&near.app, at), PIT_FOOD, "owner near: untouched");
    assert_eq!(
        crossed(
            &near.app,
            near.taker,
            TransferCause::FromStore,
            TransferDirection::In
        ),
        0.0
    );

    let mut gone = a_pair();
    let at = tile_of(&gone.app, gone.taker);
    let nobody = BandId(u64::MAX);
    dig_pit(
        &mut gone.app,
        at,
        gone.faction,
        Some(StoreOwner::Band(nobody)),
        PIT_FOOD,
    );
    run_turn(&mut gone.app);
    assert!(
        crossed(
            &gone.app,
            gone.taker,
            TransferCause::FromStore,
            TransferDirection::In
        ) > 0.0,
        "owner gone: open"
    );
}

/// **ANOTHER PEOPLE CANNOT DRAW.**
#[test]
fn another_peoples_open_pit_gives_nothing() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    dig_pit(&mut p.app, at, OTHER_FACTION, None, PIT_FOOD);
    run_turn(&mut p.app);
    assert_eq!(pit_food(&p.app, at), PIT_FOOD);
    assert_eq!(
        crossed(
            &p.app,
            p.taker,
            TransferCause::FromStore,
            TransferDirection::In
        ),
        0.0
    );
}

/// **A TRIBE'S STORE SERVES ITS MEMBERS ALONE**, and a dissolved tribe's opens to every band of the people.
#[test]
fn a_tribe_store_serves_only_its_members_and_a_dissolved_tribe_opens_it_to_all() {
    let seat = |p: &mut Pair, members: Vec<BandId>| -> core_sim::TribeId {
        let anchor = tile_of(&p.app, p.giver);
        let giver = p.giver;
        core_sim::give_band_leader(
            &mut p.app.world,
            giver,
            Some("Chief"),
            core_sim::LeaderKind::Chief,
            1,
        );
        let members: std::collections::BTreeSet<BandId> = members.into_iter().collect();
        core_sim::found_scenario_tribe(&mut p.app.world, p.faction, &members, anchor, None)
            .expect("a tribe is founded")
    };
    // A tribe the taker is not in.
    let mut outsider = a_pair();
    let at = tile_of(&outsider.app, outsider.taker);
    let ids = vec![outsider.giver_id];
    let id = seat(&mut outsider, ids);
    dig_pit(
        &mut outsider.app,
        at,
        outsider.faction,
        Some(StoreOwner::Tribe(id)),
        PIT_FOOD,
    );
    run_turn(&mut outsider.app);
    assert_eq!(
        crossed(
            &outsider.app,
            outsider.taker,
            TransferCause::FromStore,
            TransferDirection::In
        ),
        0.0,
        "not a member: nothing"
    );
    assert!(
        pit_food(&outsider.app, at) > PIT_FOOD,
        "the member giver fills the tribe's store, which is not drawn on"
    );

    // A tribe the taker is in.
    let mut member = a_pair();
    let at = tile_of(&member.app, member.taker);
    let ids = vec![member.giver_id, member.taker_id];
    let id = seat(&mut member, ids);
    dig_pit(
        &mut member.app,
        at,
        member.faction,
        Some(StoreOwner::Tribe(id)),
        PIT_FOOD,
    );
    run_turn(&mut member.app);
    assert!(
        crossed(
            &member.app,
            member.taker,
            TransferCause::FromStore,
            TransferDirection::In
        ) > 0.0,
        "a member draws on it"
    );

    // The tribe dissolved: the store is every band of the people's.
    let mut dissolved = a_pair();
    let at = tile_of(&dissolved.app, dissolved.taker);
    dig_pit(
        &mut dissolved.app,
        at,
        dissolved.faction,
        Some(StoreOwner::Tribe(core_sim::TribeId(u64::MAX))),
        PIT_FOOD,
    );
    run_turn(&mut dissolved.app);
    assert!(
        crossed(
            &dissolved.app,
            dissolved.taker,
            TransferCause::FromStore,
            TransferDirection::In
        ) > 0.0,
        "no such tribe stands: open to all"
    );
}

/// **THE PLAYER NAMES A STORE AS A SOURCE**: the move shows as `coming` at once, the pass books it
/// and tops the shortage up from the same store, and every refusal names its reason.
#[test]
fn a_supply_move_from_a_store_is_shown_coming_and_arrives_and_refuses_in_words() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    dig_pit(&mut p.app, at, p.faction, None, PIT_FOOD);
    let asked = 5;
    let queued = apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        (at.x, at.y, FOOD_STORES),
        FOOD,
        asked,
    )
    .expect("an open store may be named");
    assert_eq!(queued, asked);
    assert_eq!(
        taker_row(&mut p.app, p.taker_id).coming,
        asked,
        "shown coming at once"
    );
    run_turn(&mut p.app);
    assert_eq!(taker_row(&mut p.app, p.taker_id).coming, 0);
    let fetched = crossed(
        &p.app,
        p.taker,
        TransferCause::FromStore,
        TransferDirection::In,
    );
    assert!(
        fetched >= asked as f32,
        "the queued move arrived whole ({fetched})"
    );
    assert!((pit_food(&p.app, at) - (PIT_FOOD - fetched)).abs() < EPSILON);

    // Refusals.
    let nowhere = apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        (at.x + 1, at.y, FOOD_STORES),
        FOOD,
        1,
    );
    assert_eq!(
        nowhere,
        Err(format!(
            "There is no food_stores store at ({}, {}).",
            at.x + 1,
            at.y
        ))
    );
    let wrong_good = apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        (at.x, at.y, FOOD_STORES),
        "stone",
        1,
    );
    assert!(
        wrong_good.is_err(),
        "the pit holds no stone: {wrong_good:?}"
    );
    let not_yours = apply_supply_move_from_store(
        &mut p.app.world,
        OTHER_FACTION,
        p.taker_id,
        (at.x, at.y, FOOD_STORES),
        FOOD,
        1,
    );
    assert!(not_yours.is_err(), "another people's order: {not_yours:?}");

    // A store its owner is near is not open to the player.
    let mut closed = a_pair();
    let at = tile_of(&closed.app, closed.taker);
    dig_pit(
        &mut closed.app,
        at,
        closed.faction,
        Some(StoreOwner::Band(closed.giver_id)),
        PIT_FOOD,
    );
    let refused = apply_supply_move_from_store(
        &mut closed.app.world,
        closed.faction,
        closed.taker_id,
        (at.x, at.y, FOOD_STORES),
        FOOD,
        1,
    );
    assert_eq!(
        refused,
        Err(format!(
            "The store at ({}, {}) is not open to you: someone with a claim to it is near, or it holds nothing.",
            at.x, at.y
        ))
    );
}

/// **`supply_fill` USES OPEN STORES FIRST, THEN A NEIGHBOUR.** A pit smaller than the shortage is
/// drained and the giver sends only the rest; a pit covering it leaves the giver's larder alone.
#[test]
fn supply_fill_draws_the_open_store_before_the_neighbour() {
    let small = 3.0;
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    dig_pit(&mut p.app, at, p.faction, None, small);
    let queued = apply_supply_fill(&mut p.app.world, p.faction, p.taker_id, None).expect("fills");
    assert!(
        queued > small as u32,
        "liveness: the shortage is more than the pit holds ({queued})"
    );
    run_turn(&mut p.app);
    assert_eq!(
        pit_food(&p.app, at),
        0.0,
        "the pit was drawn first, and dry"
    );
    let from_pit = crossed(
        &p.app,
        p.taker,
        TransferCause::FromStore,
        TransferDirection::In,
    );
    let from_giver = crossed(
        &p.app,
        p.taker,
        TransferCause::Delivered,
        TransferDirection::In,
    );
    assert!(
        (from_pit - small).abs() < EPSILON,
        "all the pit held: {from_pit}"
    );
    assert!(from_giver > 0.0, "the neighbour made up the rest");
    assert!(
        (from_pit + from_giver - queued as f32).abs() < 1.0,
        "together they are the shortage: {from_pit} + {from_giver} vs {queued}"
    );

    let mut big = a_pair();
    let at = tile_of(&big.app, big.taker);
    dig_pit(&mut big.app, at, big.faction, None, BIG_PIT_FOOD);
    apply_supply_fill(&mut big.app.world, big.faction, big.taker_id, None).expect("fills");
    run_turn(&mut big.app);
    assert_eq!(
        crossed(
            &big.app,
            big.giver,
            TransferCause::Delivered,
            TransferDirection::Out
        ),
        0.0,
        "a covering pit spares the neighbour"
    );
}

/// **A WORLD WITHOUT A STORE SEES NO FETCH**, and a store-sourced crossing is published with its tile.
#[test]
fn a_fetch_is_published_with_its_store_tile_and_the_row_shows_what_is_in_stores() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    assert_eq!(
        taker_row(&mut p.app, p.taker_id).in_stores,
        0.0,
        "no store: nothing in stores"
    );
    dig_pit(&mut p.app, at, p.faction, None, PIT_FOOD);
    assert!(
        (taker_row(&mut p.app, p.taker_id).in_stores - PIT_FOOD).abs() < EPSILON,
        "the row names what open stores in reach hold"
    );
    run_turn(&mut p.app);
    recapture_snapshot_in_place(&mut p.app.world);
    let snapshot = p
        .app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let frame = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    let cohort = frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == p.taker_id.0)
        .expect("the taker");
    let crossing = cohort
        .transfer_crossings
        .iter()
        .find(|c| c.cause == TransferCause::FromStore.wire_code())
        .expect("the fetch is a crossing");
    assert!(crossing.has_store);
    assert_eq!((crossing.store_x, crossing.store_y), (at.x, at.y));
    let improvement = frame
        .tile_improvements
        .iter()
        .find(|row| (row.tile_x, row.tile_y) == (at.x, at.y))
        .expect("the pit row");
    assert!(
        improvement.open_to_people,
        "an ownerless pit holding food is open"
    );
    assert!(!improvement.has_owner_tribe);
}

const GOODS_STORES: &str = "goods_stores";
const SPEARS: &str = "spears";
const HIDE: &str = "hide";
const FLINT_TIER: &str = "flint";
const WORN: f32 = 33.0;
const STORED_SPEARS: u32 = 3;
const FETCHED_SPEARS: u32 = 2;
const STORED_HIDE: f32 = 9.0;
const FETCHED_HIDE: u32 = 4;
const HIDE_READING: f32 = 0.5;
const HIDE_KEY: [usize; 2] = [0, 0];

fn goods_stores() -> BranchId {
    BranchId::new(GOODS_STORES)
}

/// Raise a finished storehouse on `tile` (ownerless unless `owner`), holding three flint spears worn 33
/// and nine hide read 0.5; `position` is where along the rung it stands (`None`: whole).
fn raise_storehouse(app: &mut App, tile: UVec2, faction: FactionId, position: Option<f32>) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let rung = RungId::new(goods_stores(), "storehouse");
    let (base, width) = tile_rung_span(rung, &ladder);
    let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
    let house = registry.place_owned(tile, goods_stores(), faction, None, &ladder);
    house.set_position(base + width, &ladder);
    house.goods_items.place_batches(
        SPEARS,
        vec![core_sim::EquipmentBatch {
            count: STORED_SPEARS,
            tier: FLINT_TIER.to_string(),
            grade: None,
            wear: WORN,
        }],
    );
    house.goods_materials.deposit_material(
        HIDE,
        core_sim::BandKey(HIDE_KEY.to_vec()),
        scalar_from_f32(STORED_HIDE),
        &std::collections::BTreeMap::from([("toughness".to_string(), HIDE_READING)]),
    );
    if let Some(fraction) = position {
        house.set_position(base + width * fraction, &ladder);
    }
}

fn spears_of(app: &App, band: Entity) -> Vec<(u32, String, f32)> {
    app.world
        .get::<core_sim::BandEquipment>(band)
        .expect("the band keeps a ledger")
        .batches_of(SPEARS)
        .iter()
        .map(|batch| (batch.count, batch.tier.clone(), batch.wear))
        .collect()
}

fn hide_batches(app: &App, band: Entity) -> Vec<f32> {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .stores
        .material_batches(HIDE)
        .filter(|(_, batch)| batch.characteristics.get("toughness") == Some(&HIDE_READING))
        .map(|(_, batch)| batch.amount.to_f32())
        .collect()
}

/// **GEAR AND MATERIALS FETCHED FROM AN OPEN STOREHOUSE ARRIVE AS THEY WERE STORED**: the spears at
/// their tier and wear, the hide at its reading, booked `FromStore` with the storehouse's tile, and
/// the storehouse loses exactly what the taker gained.
#[test]
fn gear_and_materials_from_an_open_storehouse_arrive_with_tier_wear_and_reading() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    raise_storehouse(&mut p.app, at, p.faction, None);
    // Neither band has a militia: one short of weapons would take the store's spears itself.
    set_militia(&mut p.app, p.taker, 0, 0);
    set_militia(&mut p.app, p.giver, 0, 0);
    let before_hide = p
        .app
        .world
        .get::<PopulationCohort>(p.taker)
        .expect("band")
        .stores
        .material_total(HIDE)
        .to_f32();
    let before_spears: u32 = spears_of(&p.app, p.taker).iter().map(|b| b.0).sum();
    for (good, amount) in [(SPEARS, FETCHED_SPEARS), (HIDE, FETCHED_HIDE)] {
        apply_supply_move_from_store(
            &mut p.app.world,
            p.faction,
            p.taker_id,
            (at.x, at.y, GOODS_STORES),
            good,
            amount,
        )
        .expect("an open storehouse may be named");
    }
    run_turn(&mut p.app);
    let arrived = spears_of(&p.app, p.taker);
    // The same turn's weathering of idle gear lands after the fetch, so the wear is the stored wear or more.
    assert!(
        arrived
            .iter()
            .any(|(count, tier, wear)| *count == FETCHED_SPEARS
                && tier == FLINT_TIER
                && *wear >= WORN),
        "two flint spears at their stored tier and wear arrive as one batch: {arrived:?}"
    );
    assert_eq!(
        arrived.iter().map(|b| b.0).sum::<u32>(),
        before_spears + FETCHED_SPEARS
    );
    let after_hide = p
        .app
        .world
        .get::<PopulationCohort>(p.taker)
        .expect("band")
        .stores
        .material_total(HIDE)
        .to_f32();
    assert_eq!(
        (after_hide - before_hide).round(),
        FETCHED_HIDE as f32,
        "four hide arrive"
    );
    assert!(
        !hide_batches(&p.app, p.taker).is_empty(),
        "and they hold the stored reading"
    );
    let registry = p.app.world.resource::<TileImprovementRegistry>();
    let house = registry.get(at, goods_stores()).expect("the storehouse");
    assert_eq!(
        house.goods_items.count_of(SPEARS),
        STORED_SPEARS - FETCHED_SPEARS
    );
    assert_eq!(
        house.goods_materials.material_total(HIDE).to_f32(),
        STORED_HIDE - FETCHED_HIDE as f32
    );
    let booked = p
        .app
        .world
        .get::<PopulationCohort>(p.taker)
        .expect("band")
        .last_turn_transfer_crossings
        .iter()
        .filter(|c| c.cause == TransferCause::FromStore && c.store == Some((at.x, at.y)))
        .count();
    assert!(booked >= 2, "both crossings name the storehouse tile");
}

/// **A STORE THAT IS FALLING IN STILL GIVES, AND GIVES NOTHING ONCE IT HAS FULLY FALLEN.**
#[test]
fn a_falling_store_still_gives_and_a_fallen_one_gives_nothing() {
    let draw_from = |position: f32| -> f32 {
        let mut p = a_pair();
        let at = tile_of(&p.app, p.taker);
        dig_pit(&mut p.app, at, p.faction, None, PIT_FOOD);
        {
            let ladder = p.app.world.resource::<LadderConfigHandle>().get();
            let (base, width) = tile_rung_span(RungId::new(food_stores(), "storage_pit"), &ladder);
            p.app
                .world
                .resource_mut::<TileImprovementRegistry>()
                .get_mut(at, food_stores())
                .expect("the pit")
                .set_position(base + width * position, &ladder);
        }
        run_turn(&mut p.app);
        crossed(
            &p.app,
            p.taker,
            TransferCause::FromStore,
            TransferDirection::In,
        )
    };
    let standing = draw_from(1.0);
    assert!(standing > 0.0, "control: a standing pit gives ({standing})");
    let falling = draw_from(FALLING_FRACTION);
    assert!(falling > 0.0, "a pit falling in still gives ({falling})");
    let fallen = draw_from(0.0);
    assert_eq!(fallen, 0.0, "a fallen pit gives nothing");
}

const FALLING_FRACTION: f32 = 0.5;

/// **A QUEUED `supply_move` FROM A STORE SURVIVES A SAVE AND A LOAD AND ARRIVES.**
#[test]
fn a_queued_move_from_a_store_survives_save_and_load_and_arrives() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    dig_pit(&mut p.app, at, p.faction, None, PIT_FOOD);
    let asked = 5;
    apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        (at.x, at.y, FOOD_STORES),
        FOOD,
        asked,
    )
    .expect("queued");
    let blob = core_sim::save::encode_save(&p.app.world).expect("the world encodes");
    let (mut loaded, _) = core_sim::save::load_save(&blob).expect("the save loads");
    let queued = loaded
        .world
        .resource::<core_sim::logistics::LogisticsState>()
        .queued
        .clone();
    assert_eq!(queued.len(), 1, "liveness: the queued move came back");
    assert_eq!(
        queued[0].store,
        Some((at.x, at.y, food_stores())),
        "with its store"
    );
    run_turn(&mut loaded);
    let mut bands = loaded.world.query::<(Entity, &BandId)>();
    let taker = bands
        .iter(&loaded.world)
        .find(|(_, id)| **id == p.taker_id)
        .map(|(e, _)| e)
        .expect("the taker");
    let fetched = crossed(
        &loaded,
        taker,
        TransferCause::FromStore,
        TransferDirection::In,
    );
    assert!(
        fetched >= asked as f32,
        "the loaded world carried the move ({fetched})"
    );
}

// ---------------------------------------------------------------------------------------------
// The published list of stores a band may fetch from, against the verb
// ---------------------------------------------------------------------------------------------

/// Tiles from the taker the far store stands: past `reach_tiles` whichever way the map wraps.
const FAR_TILES: u32 = 15;
/// The store next door, in reach of both bands.
const NEXT_DOOR: u32 = 1;
/// The store two tiles off, still in reach.
const TWO_OFF: u32 = 2;

/// The taker's published `openStores` and `fetchRoom`, off the encoded frame.
fn published_fetch(app: &mut App, band: BandId) -> (Vec<(u32, u32, String)>, f32) {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let frame = sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("a valid frame");
    let cohort = frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == band.0)
        .expect("the band is on the wire");
    (
        cohort
            .open_stores
            .iter()
            .map(|store| (store.x, store.y, store.branch.clone()))
            .collect(),
        cohort.fetch_room,
    )
}

/// **EVERY STORE `openStores` LISTS IS ACCEPTED BY `supply_move ... store`, EVERY ONE IT DOES NOT IS
/// REFUSED**, over one world holding an abandoned store in reach, one out of reach, one whose owner is
/// still near and a tribe's the band is not a member of.
#[test]
fn every_listed_store_is_accepted_by_the_verb_and_every_unlisted_one_is_refused() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    let (width, _) = p.app.world.resource::<SimulationConfig>().grid_size.into();
    let tribe = {
        let anchor = tile_of(&p.app, p.giver);
        let giver = p.giver;
        core_sim::give_band_leader(
            &mut p.app.world,
            giver,
            Some("Chief"),
            core_sim::LeaderKind::Chief,
            1,
        );
        let members = std::collections::BTreeSet::from([p.giver_id]);
        core_sim::found_scenario_tribe(&mut p.app.world, p.faction, &members, anchor, None)
            .expect("a tribe the taker is not in")
    };
    let nobody = BandId(u64::MAX);
    let abandoned = at;
    let far = UVec2::new((at.x + FAR_TILES) % width, at.y);
    let owner_near = UVec2::new(at.x + NEXT_DOOR, at.y);
    let outsiders = UVec2::new(at.x + TWO_OFF, at.y);
    dig_pit(
        &mut p.app,
        abandoned,
        p.faction,
        Some(StoreOwner::Band(nobody)),
        PIT_FOOD,
    );
    dig_pit(
        &mut p.app,
        far,
        p.faction,
        Some(StoreOwner::Band(nobody)),
        PIT_FOOD,
    );
    dig_pit(
        &mut p.app,
        owner_near,
        p.faction,
        Some(StoreOwner::Band(p.giver_id)),
        PIT_FOOD,
    );
    dig_pit(
        &mut p.app,
        outsiders,
        p.faction,
        Some(StoreOwner::Tribe(tribe)),
        PIT_FOOD,
    );
    let (listed, _) = published_fetch(&mut p.app, p.taker_id);
    let is_listed = |tile: UVec2| {
        listed
            .iter()
            .any(|(x, y, branch)| (*x, *y) == (tile.x, tile.y) && branch == FOOD_STORES)
    };
    assert!(
        is_listed(abandoned),
        "liveness: the abandoned store in reach is listed: {listed:?}"
    );
    for (name, tile, expected) in [
        ("abandoned", abandoned, true),
        ("out of reach", far, false),
        ("owner near", owner_near, false),
        ("another tribe's", outsiders, false),
    ] {
        assert_eq!(is_listed(tile), expected, "{name} listed? {listed:?}");
        let verb = apply_supply_move_from_store(
            &mut p.app.world,
            p.faction,
            p.taker_id,
            (tile.x, tile.y, FOOD_STORES),
            FOOD,
            1,
        );
        assert_eq!(
            verb.is_ok(),
            expected,
            "{name}: the verb agrees with the list: {verb:?}"
        );
    }
}

/// **A FETCH LARGER THAN `fetchRoom` IS CLAMPED TO IT.**
#[test]
fn a_fetch_larger_than_the_published_room_is_clamped_to_it() {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    dig_pit(&mut p.app, at, p.faction, None, BIG_PIT_FOOD);
    let (_, room) = published_fetch(&mut p.app, p.taker_id);
    assert!(
        room > 0.0 && room < BIG_PIT_FOOD,
        "liveness: a real room: {room}"
    );
    let queued = apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        (at.x, at.y, FOOD_STORES),
        FOOD,
        BIG_PIT_FOOD as u32,
    )
    .expect("the store is open") as f32;
    assert!(
        queued > 0.0 && queued <= room,
        "clamped to the room: {queued} of {room}"
    );
    let (_, after) = published_fetch(&mut p.app, p.taker_id);
    assert!(after < 1.0 + EPSILON, "the room is spent: {after}");
}

const CLUBS: &str = "clubs";
const CLUB_TIER: &str = "plain";
/// Militiamen a short band calls (never past its workers in camp).
const MILITIA: u32 = 4;
/// Clubs lying in the storehouse beside the spears.
const STORED_CLUBS: u32 = 5;
/// Spears a store holds for the sharing test: fewer than two short bands want between them.
const SHARED_SPEARS: u32 = 5;

/// Replace `band`'s shelf with `clubs` clubs and set its militia.
fn set_militia(app: &mut App, band: Entity, clubs: u32, militia: u32) {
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

/// Stock the storehouse on `tile` with `spears` flint spears and `clubs` plain clubs.
fn fill_arms(app: &mut App, tile: UVec2, spears: u32, clubs: u32) {
    let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
    let house = registry
        .get_mut(tile, goods_stores())
        .expect("the storehouse");
    for (item, count, tier) in [(SPEARS, spears, FLINT_TIER), (CLUBS, clubs, CLUB_TIER)] {
        house.goods_items.place_batches(
            item,
            vec![core_sim::EquipmentBatch {
                count,
                tier: tier.to_string(),
                grade: None,
                wear: 0.0,
            }],
        );
    }
}

/// Units of `item` a band was handed out of stores over the last turn.
fn fetched(app: &App, band: Entity, item: &str) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("band")
        .last_turn_transfer_crossings
        .iter()
        .filter(|c| c.cause == TransferCause::FromStore && c.commodity == item)
        .map(|c| c.amount)
        .sum()
}

/// A pair with an empty storehouse on the taker's tile, the giver armed and with no militia.
fn pair_with_arms(spears: u32, clubs: u32) -> (Pair, UVec2) {
    let mut p = a_pair();
    let at = tile_of(&p.app, p.taker);
    raise_storehouse(&mut p.app, at, p.faction, None);
    {
        let mut registry = p.app.world.resource_mut::<TileImprovementRegistry>();
        let house = registry
            .get_mut(at, goods_stores())
            .expect("the storehouse");
        house.goods_items = Default::default();
    }
    fill_arms(&mut p.app, at, spears, clubs);
    set_militia(&mut p.app, p.giver, 0, 0);
    (p, at)
}

/// **A SHORT MILITIA TAKES ANY WEAPON IT MAY HOLD FROM AN OPEN STORE, THE BEST FIRST** (#1077): spears
/// before clubs, and the club it would have asked for drops by the spears it took.
#[test]
fn an_unarmed_militia_takes_spears_before_clubs_and_its_club_ask_drops() {
    let (mut p, _) = pair_with_arms(STORED_SPEARS, STORED_CLUBS);
    set_militia(&mut p.app, p.taker, 0, MILITIA);
    run_turn(&mut p.app);
    let spears = fetched(&p.app, p.taker, SPEARS);
    let clubs = fetched(&p.app, p.taker, CLUBS);
    assert_eq!(spears, STORED_SPEARS as f32, "the best weapon first");
    assert_eq!(
        clubs,
        (MILITIA - STORED_SPEARS) as f32,
        "the club ask dropped by the spears fetched: nothing asked twice"
    );
}

/// A band with no militia, or one already armed, takes no weapon for it.
#[test]
fn a_band_with_no_militia_or_an_armed_one_takes_no_weapon() {
    for (clubs, militia) in [(0, 0), (MILITIA, MILITIA)] {
        let (mut p, _) = pair_with_arms(STORED_SPEARS, STORED_CLUBS);
        set_militia(&mut p.app, p.taker, clubs, militia);
        run_turn(&mut p.app);
        assert_eq!(fetched(&p.app, p.taker, SPEARS), 0.0, "{clubs}/{militia}");
        assert_eq!(fetched(&p.app, p.taker, CLUBS), 0.0, "{clubs}/{militia}");
    }
}

/// Two short bands beside one store share it: neither is over-drawn and the store is never below nothing.
#[test]
fn two_short_militias_share_one_store_without_over_drawing_it() {
    let (mut p, at) = pair_with_arms(SHARED_SPEARS, 0);
    set_militia(&mut p.app, p.taker, 0, MILITIA);
    set_militia(&mut p.app, p.giver, 0, MILITIA);
    run_turn(&mut p.app);
    let (a, b) = (
        fetched(&p.app, p.taker, SPEARS),
        fetched(&p.app, p.giver, SPEARS),
    );
    assert_eq!(
        a + b,
        SHARED_SPEARS as f32,
        "liveness: the store is shared out: {a} + {b}"
    );
    assert!(a <= MILITIA as f32 && b <= MILITIA as f32);
    let registry = p.app.world.resource::<TileImprovementRegistry>();
    let house = registry.get(at, goods_stores()).expect("the storehouse");
    assert_eq!(house.goods_items.count_of(SPEARS), 0);
}

/// What `p.taker` was handed from the stores over the last turn, spears and clubs together.
fn weapons_fetched(p: &Pair) -> f32 {
    fetched(&p.app, p.taker, SPEARS) + fetched(&p.app, p.taker, CLUBS)
}

/// **A WEAPON THE PLAYER FETCHES FOR A SHORT MILITIA IS COUNTED AGAINST IT** (#1077): spears queued
/// by hand arm three of the four, so the pass fetches one club, never four - and the militia is
/// armed once, not over-armed.
#[test]
fn a_hand_fetch_of_spears_lowers_the_militia_short_before_the_pass_fetches() {
    let (mut p, at) = pair_with_arms(STORED_SPEARS, STORED_CLUBS);
    set_militia(&mut p.app, p.taker, 0, MILITIA);
    let units = apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        (at.x, at.y, GOODS_STORES),
        SPEARS,
        STORED_SPEARS,
    )
    .expect("the fetch queues");
    assert_eq!(units, STORED_SPEARS, "liveness: all the spears are queued");
    run_turn(&mut p.app);
    assert_eq!(fetched(&p.app, p.taker, SPEARS), STORED_SPEARS as f32);
    assert_eq!(
        fetched(&p.app, p.taker, CLUBS),
        (MILITIA - STORED_SPEARS) as f32,
        "only the one still short is fetched"
    );
}

/// **`supply_fill` COUNTS THE MILITIA WEAPONS IT QUEUES**: fill then turn arms the militia once, and
/// pressing it twice queues nothing twice.
#[test]
fn supply_fill_arms_a_short_militia_once_even_when_pressed_twice() {
    for presses in [1, 2] {
        let (mut p, _) = pair_with_arms(STORED_SPEARS, STORED_CLUBS);
        set_militia(&mut p.app, p.taker, 0, MILITIA);
        for _ in 0..presses {
            let _ = apply_supply_fill(&mut p.app.world, p.faction, p.taker_id, None);
        }
        run_turn(&mut p.app);
        assert_eq!(
            fetched(&p.app, p.taker, SPEARS),
            STORED_SPEARS as f32,
            "{presses} press(es): the best weapons first"
        );
        assert_eq!(
            weapons_fetched(&p),
            MILITIA as f32,
            "{presses} press(es): one weapon per militiaman, no more"
        );
    }
}

/// **TWO FETCHES ARE NEVER PROMISED THE SAME GOODS**: the second fetch of a store's last spears is
/// refused in the usual words.
#[test]
fn a_second_fetch_of_the_same_goods_is_refused() {
    let (mut p, at) = pair_with_arms(STORED_SPEARS, 0);
    let store = (at.x, at.y, GOODS_STORES);
    let first = apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        store,
        SPEARS,
        STORED_SPEARS,
    )
    .expect("the first fetch queues");
    assert_eq!(first, STORED_SPEARS, "liveness");
    let second = apply_supply_move_from_store(
        &mut p.app.world,
        p.faction,
        p.taker_id,
        store,
        SPEARS,
        STORED_SPEARS,
    );
    let words = second.expect_err("nothing is left to promise");
    assert!(words.contains("holds no spears"), "{words}");
}
