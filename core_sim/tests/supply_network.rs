//! Supply network integration: bands of one people within `reach_tiles` that hold a **live
//! connection** can deliver goods to one another (Logistics L1, #1075 — the per-capita pooling this
//! file once pinned is retired), so a fed band feeds an empty neighbour when a move is queued — but a
//! band beyond reach, one nobody has met, or one of another people is refused. World setup mirrors
//! `sedentarization.rs`.
//!
//! **Every fixture here seeds its own ties.** The link gate is `ConnectionLedger`, and these
//! tests run `balance_supply_networks` on its own rather than a whole turn, so no sight sweep ever
//! runs to record a contact for them.

use std::sync::atomic::{AtomicU64, Ordering};

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::Entity;
use bevy::MinimalPlugins;

use core_sim::{
    balance_supply_networks, scalar_from_f32, scalar_zero, spawn_initial_world, BandEquipment,
    BandId, BandKey, ConnectionKey, ConnectionLedger, ConnectionsConfig, CultureManager,
    DiscoveryProgressLedger, FactionId, FactionInventory, GenerationId, GenerationRegistry,
    LaborAllocation, LocalStore, MapPresets, MapPresetsHandle, MoraleCause, PopulationCohort,
    ResidentBand, Scalar, Sighting, SimulationConfig, SimulationTick, SnapshotOverlaysConfig,
    SnapshotOverlaysConfigHandle, StartLocation, StartProfileKnowledgeTags,
    StartProfileKnowledgeTagsHandle, SupplyNetworkConfigHandle, SupplyNetworkMembership, Tile,
    TileRegistry, TransferCause, TransferDirection, TransferLedger, TransferLink, FODDER, FOOD,
    FULL_TIE, NO_TIE,
};

/// A distinct faction for the test bands so they never network with the spawned starting bands —
/// which no seeded tie names either, so both halves of the union gate keep them apart.
const TEST_FACTION: FactionId = FactionId(7);
/// **Another people**, for the one fixture about delivering across a faction line.
const FOREIGN_FACTION: FactionId = FactionId(8);
const BAND_POP: u32 = 100;

/// Test bands own ids well clear of anything `spawn_initial_world` allocates, so a seeded tie can
/// never name a starting band by accident.
const TEST_BAND_ID_BASE: u64 = 9_000;
static NEXT_TEST_BAND_ID: AtomicU64 = AtomicU64::new(TEST_BAND_ID_BASE);

/// The material the per-rating half of the pin is measured in — a shipped `materials.json` id with
/// two axes, exactly as `tests/materials.rs` uses it.
const HIDE: &str = "hide";
const TOUGHNESS: &str = "toughness";
const SUPPLENESS: &str = "suppleness";

fn spawn_world() -> App {
    let mut app = App::new();
    app.add_plugins(MinimalPlugins);

    let mut config = SimulationConfig::builtin();
    config.map_preset_id = "earthlike".to_string();
    config.map_seed = core_sim::HARNESS_MAP_SEED;
    app.world.insert_resource(config);

    app.world
        .insert_resource(MapPresetsHandle::new(MapPresets::builtin()));
    app.world
        .insert_resource(GenerationRegistry::with_seed(42, 8));
    app.world.insert_resource(SimulationTick::default());
    app.world.insert_resource(CultureManager::new());
    app.world.insert_resource(StartLocation::default());
    app.world
        .insert_resource(DiscoveryProgressLedger::default());
    app.world
        .insert_resource(core_sim::knowledge_practice::KnowledgePracticeThisTurn::default());
    app.world.insert_resource(FactionInventory::default());
    app.world
        .insert_resource(StartProfileKnowledgeTagsHandle::new(
            StartProfileKnowledgeTags::builtin(),
        ));
    app.world.insert_resource(SnapshotOverlaysConfigHandle::new(
        SnapshotOverlaysConfig::builtin(),
    ));
    app.world
        .insert_resource(SupplyNetworkConfigHandle::default());
    app.world
        .insert_resource(core_sim::travel::TravelGrounds::default());
    app.world
        .insert_resource(core_sim::MovementConfigHandle::default());
    app.world
        .insert_resource(SupplyNetworkMembership::default());
    // The link gate. Empty until a fixture seeds a tie — which is the shipped turn-1 state.
    app.world.insert_resource(ConnectionLedger::default());
    // **The roads and this turn's traffic.** Empty, which is the shipped turn-1 state and the
    // reading that makes every assertion in this file a statement about the UNROUTED network: with
    // no road on the tiles between any two camps, every link reads at the free reach, exactly as it
    // did before the route branch existed.
    app.world.insert_resource(core_sim::RoadRegistry::default());
    app.world
        .insert_resource(core_sim::TileImprovementRegistry::default());
    app.world
        .insert_resource(core_sim::RouteTrafficLog::default());
    // The ladder, for the route payoff's own numbers: the widest reach any rung holds open (which
    // sizes the spatial bins) and the rate a recorded link banks. With the registry empty above, the
    // reach test falls through to `reach_tiles` on every pair, which is what keeps this file's
    // numbers the unrouted ones.
    app.world
        .insert_resource(core_sim::LadderConfigHandle::default());

    // The logistics pass's own levers and books (L1, #1075).
    app.world
        .insert_resource(core_sim::LogisticsConfigHandle::default());
    app.world
        .insert_resource(core_sim::logistics::LogisticsState::default());
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::default());
    app.world
        .insert_resource(core_sim::DemographicsConfigHandle::default());
    app.world
        .insert_resource(core_sim::LaborConfigHandle::default());
    app.world
        .insert_resource(core_sim::ExpeditionConfigHandle::default());
    app.world.init_resource::<core_sim::FactionBooks>();

    app.add_systems(bevy::app::Startup, spawn_initial_world);
    app.update();
    app
}

/// **One logistics turn**: form the links, queue each `(from, to, good, amount)` move as the player's
/// `supply_move` would (a refused move is ignored: the assertions read what moved), then run the pass.
fn settle(app: &mut App, moves: &[(Entity, Entity, &str, u32)]) {
    app.world.run_system_once(balance_supply_networks);
    for (from, to, good, amount) in moves {
        let (from_id, to_id) = (band_id(app, *from), band_id(app, *to));
        let faction = app
            .world
            .get::<PopulationCohort>(*from)
            .expect("the sender")
            .faction;
        let _ = core_sim::logistics_commands::apply_supply_move(
            &mut app.world,
            faction,
            from_id,
            to_id,
            good,
            *amount,
        );
    }
    core_sim::logistics_pass::advance_logistics(&mut app.world);
}

/// What a test fed band sends: a share of its larder.
const SENT_FOOD: u32 = 500;
/// And a share of its hay.
const SENT_HAY: u32 = 300;
/// The chain fixture's deliveries: food down the chain, then hide in both ratings.
const CHAIN_FOOD_TO_MIDDLING: u32 = 400;
const CHAIN_FOOD_TO_POOR: u32 = 200;
const CHAIN_HIDE_TO_MIDDLING: u32 = 30;
const CHAIN_SUPPLE_TO_MIDDLING: u32 = 15;

/// Spawn a test band of `BAND_POP` working-age people on the tile at `(x, y)` carrying `food`.
fn spawn_band(app: &mut App, x: u32, y: u32, food: i64) -> Entity {
    spawn_band_of(app, x, y, food, TEST_FACTION)
}

/// The same, for a named people — the link policy asks which one a band belongs to.
fn spawn_band_of(app: &mut App, x: u32, y: u32, food: i64, faction: FactionId) -> Entity {
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(x, y)
        .expect("tile coords resolve");
    let mut stores = LocalStore::new();
    stores.reset_food("dry", Scalar::from_i64(food));
    app.world
        .spawn((
            PopulationCohort {
                home: tile,
                current_tile: tile,
                size: BAND_POP,
                children: scalar_zero(),
                working: Scalar::from_u32(BAND_POP),
                elders: scalar_zero(),
                stores,
                morale: scalar_zero(),
                last_food_consumption: 0.0,
                last_food_need: 0.0,
                fed_party_workers: Default::default(),
                last_food_spoiled: 0.0,
                last_food_into_store: 0.0,
                last_food_miscounted: 0.0,
                last_food_from_store: 0.0,
                last_food_kept: 0.0,
                last_turn_food_transfers: Default::default(),
                last_turn_fodder_transfers: Default::default(),
                last_turn_transfer_crossings: Vec::new(),
                last_morale_delta: scalar_zero(),
                last_morale_cause: MoraleCause::None,
                last_morale_contributions: Default::default(),
                last_fertility_factors: Default::default(),
                last_breeding: Default::default(),
                discontent_fraction: scalar_zero(),
                grievance: scalar_zero(),
                last_emigrated: 0,
                last_immigrated: 0,
                age_turns: 0,
                generation: 0 as GenerationId,
                faction,
                knowledge: Vec::new(),
                founding_lines: core_sim::FoundingLines::founded(
                    core_sim::BandId(0),
                    core_sim::MIN_BAND_LINES,
                ),
                belief_anchor: None,
                last_belief_relay_hops: 0,
                predators_kept_off: 0,
                last_cohesion: Default::default(),
                pending_war_shock: Default::default(),
                last_camp_battle: None,
                wounds: Default::default(),
                last_leadership: Default::default(),
            },
            // Real bands carry `ResidentBand`; the supply network filters `With<ResidentBand>`.
            ResidentBand,
            // **And a `BandId`** — a node with no id has no identity to tie, so it can never be an
            // endpoint of a logistics link and never joins a network.
            BandId(NEXT_TEST_BAND_ID.fetch_add(1, Ordering::Relaxed)),
        ))
        .id()
}

/// Add `amount` of `HIDE` at `rating` to a band's store, reading `(tough, supple)`.
fn stock_hide(app: &mut App, band: Entity, rating: &BandKey, amount: f32, tough: f32, supple: f32) {
    let readings = std::collections::BTreeMap::from([
        (TOUGHNESS.to_string(), tough),
        (SUPPLENESS.to_string(), supple),
    ]);
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("the band exists")
        .stores
        .deposit_material(HIDE, rating.clone(), scalar_from_f32(amount), &readings);
}

fn band_id(app: &App, band: Entity) -> BandId {
    *app.world
        .get::<BandId>(band)
        .expect("a test band has an id")
}

fn position_of(app: &App, band: Entity) -> UVec2 {
    let tile = app
        .world
        .get::<PopulationCohort>(band)
        .expect("the band exists")
        .current_tile;
    app.world.get::<Tile>(tile).expect("a real tile").position
}

/// Record `observer` finding `subject` until the tie saturates at [`FULL_TIE`].
///
/// `record_contact` is the ledger's only way in, so the fixture climbs the tie the way a band that
/// stands beside another for a few turns does.
fn seed_directed_tie(app: &mut App, observer: Entity, subject: Entity) {
    const SEEDED_ON_TURN: u64 = 0;
    let key = ConnectionKey::new(band_id(app, observer), band_id(app, subject));
    let position = position_of(app, subject);
    let cfg = ConnectionsConfig::default();
    let contacts_to_full = (FULL_TIE.to_f32() / cfg.strength.gain_per_contact).ceil() as u32;
    let mut ledger = app.world.resource_mut::<ConnectionLedger>();
    for _ in 0..contacts_to_full {
        ledger.record_contact(
            key,
            &Sighting::new(position, SEEDED_ON_TURN, "", FactionId(0)),
            SEEDED_ON_TURN,
            &cfg,
        );
    }
}

/// A live tie in **both** directions — two bands that have been standing in sight of each other.
fn seed_mutual_tie(app: &mut App, a: Entity, b: Entity) {
    seed_directed_tie(app, a, b);
    seed_directed_tie(app, b, a);
}

fn food_of(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .map(|c| c.stores.get(FOOD).to_f32())
        .unwrap_or(0.0)
}

fn hide_of(app: &App, band: Entity, rating: &BandKey) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .and_then(|c| {
            c.stores
                .material_batches(HIDE)
                .find(|(key, _)| *key == rating)
                .map(|(_, batch)| batch.amount.to_f32())
        })
        .unwrap_or(0.0)
}

/// Two connected bands two tiles apart (within the default reach of 3) equalize their food.
#[test]
fn nearby_bands_share_food() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let empty = spawn_band(&mut app, cx + 2, cy, 0);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert!(
        food_of(&app, empty) > 0.0,
        "an empty band near a fed one should receive food, got {}",
        food_of(&app, empty)
    );
    assert!(
        food_of(&app, fed) < 1_000.0,
        "the fed band should have shipped some of its surplus"
    );

    // Both bands land in the same multi-band supply network (a shared, non-zero id).
    let membership = app.world.resource::<SupplyNetworkMembership>();
    let fed_net = membership.network_of(fed);
    assert!(fed_net >= 1, "networked band should have a non-zero id");
    assert_eq!(
        fed_net,
        membership.network_of(empty),
        "bands that share food should carry the same supply-network id"
    );
}

/// **Delivered food keeps its keeping classes** (#706). The sender gives the proportional mix of what
/// it holds, the receiver gets that mix, and a delivery takes every class alike — so each class's
/// share of what arrived is its share of what was sent, and the sender's remaining larder keeps its
/// own proportions.
#[test]
fn delivered_food_keeps_its_composition() {
    const FLESH: &str = "flesh";
    const DRY: &str = "dry";
    const FLESH_HELD: i64 = 300;
    const DRY_HELD: i64 = 700;
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, 0);
    let empty = spawn_band(&mut app, cx + 2, cy, 0);
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(fed).expect("band");
        cohort
            .stores
            .reset_food(FLESH, Scalar::from_i64(FLESH_HELD));
        cohort.stores.add_food(DRY, Scalar::from_i64(DRY_HELD));
    }
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    let food = |band: Entity| {
        app.world
            .get::<PopulationCohort>(band)
            .expect("band")
            .stores
            .food()
            .clone()
    };
    let (sent_from, arrived) = (food(fed), food(empty));
    assert!(
        arrived.total() > scalar_zero(),
        "liveness: food must actually pool"
    );
    let share = |mix: &core_sim::FoodMix| mix.get(FLESH).to_f32() / mix.total().to_f32();
    let held_share = FLESH_HELD as f32 / (FLESH_HELD + DRY_HELD) as f32;
    assert!(
        (share(&arrived) - held_share).abs() < 1e-4,
        "the receipt is the sender's mix: {} flesh against {held_share}",
        share(&arrived)
    );
    assert!(
        (share(&sent_from) - held_share).abs() < 1e-4,
        "the sender keeps its own proportions: {}",
        share(&sent_from)
    );
}

/// Two connected bands straddling the horizontal wrap seam (wrapped distance 2 ≤ reach 3) still
/// share — guards the spatial-hash wrap folding (a band at the map's right edge networks with one
/// just past the left edge).
#[test]
fn seam_bands_share_food() {
    let mut app = spawn_world();
    app.world
        .resource_mut::<SimulationConfig>()
        .map_topology
        .wrap_horizontal = true;
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let cy = h / 2;
    let fed = spawn_band(&mut app, w - 1, cy, 1_000);
    let empty = spawn_band(&mut app, 1, cy, 0);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert!(
        food_of(&app, empty) > 0.0,
        "a band just past the seam should receive food, got {}",
        food_of(&app, empty)
    );
    assert!(
        food_of(&app, fed) < 1_000.0,
        "the fed band across the seam should have shipped some of its surplus"
    );
}

/// Beyond-reach control across the seam: wrapped distance 6 > reach 3, so nothing is shared even
/// with wrap on and a full tie between them.
#[test]
fn seam_bands_beyond_reach_do_not_share() {
    let mut app = spawn_world();
    app.world
        .resource_mut::<SimulationConfig>()
        .map_topology
        .wrap_horizontal = true;
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let cy = h / 2;
    let fed = spawn_band(&mut app, w - 1, cy, 1_000);
    let empty = spawn_band(&mut app, 5, cy, 0);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert_eq!(
        food_of(&app, empty),
        0.0,
        "a band beyond reach across the seam should receive nothing"
    );
    assert_eq!(
        food_of(&app, fed),
        1_000.0,
        "the fed band keeps all its food when no one is in reach across the seam"
    );
}

/// The shipped reach, read off the config the fixtures actually run against rather than assumed.
fn reach_tiles(app: &App) -> u32 {
    app.world
        .resource::<SupplyNetworkConfigHandle>()
        .get()
        .reach_tiles
}

/// Whether the fixture's map wraps — the flag both distance helpers below must be handed.
fn wraps(app: &App) -> bool {
    app.world
        .resource::<SimulationConfig>()
        .map_topology
        .wrap_horizontal
}

/// A row of **odd** parity near the equator.
///
/// The offset shape that separates the two metrics only bites on one parity — odd-r shoves odd rows
/// right — so the diagonal fixtures pin the row instead of trusting `h / 2` to land on it.
fn odd_equator_row(h: u32) -> u32 {
    (h / 2) | 1
}

/// `columns` east and one row **north** of `(x, y)`, wrapping the column.
///
/// From an **odd** row this is exactly `columns` hex steps but `columns² + 1` in squared Euclidean —
/// the `(53,15)`/`(56,14)` shape reported from a live game. It is the only shape that tells the two
/// metrics apart at the boundary, which is why every diagonal fixture below is built from it (and
/// asserts the hex distance it expects rather than trusting this comment).
fn diagonal_from(x: u32, y: u32, columns: u32, width: u32) -> (u32, u32) {
    ((x + columns) % width, y - 1)
}

/// Assert a pair sits at `expected` hex steps, **and** that squared Euclidean would have called it
/// further away than the reach. Without the second half the fixture could pass on a pair both
/// metrics already accepted, measuring a coincidence rather than the metric.
fn assert_hex_apart(app: &App, a: Entity, b: Entity, expected: u32) {
    let (pa, pb) = (position_of(app, a), position_of(app, b));
    let width = app.world.resource::<TileRegistry>().width;
    let wrap = wraps(app);
    let hex = core_sim::grid_utils::hex_distance_wrapped(pa, pb, width, wrap);
    assert_eq!(
        hex, expected,
        "fixture must sit at {expected} hex steps: {pa:?} -> {pb:?} is {hex}"
    );
    let reach = reach_tiles(app);
    let euclid_sq = core_sim::grid_utils::wrapped_distance_sq(pa, pb, width, wrap);
    assert!(
        euclid_sq > (reach * reach) as i32,
        "the fixture must be a pair the retired Euclidean test rejected: {euclid_sq} vs reach² {}",
        reach * reach
    );
}

/// **The reported bug, directly.** Two connected bands exactly `reach_tiles` hex steps apart on the
/// offset diagonal pool — even though squared Euclidean on offset coordinates scores them
/// `reach² + 1` and would reject them by one unit. This is the `(53,15)`/`(56,14)` pair a live game
/// found reading `supply_network_id: 0` at the shipped `reach_tiles: 3`.
#[test]
fn bands_a_hex_diagonal_apart_pool_though_euclidean_would_reject() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let reach = reach_tiles(&app);
    let (cx, cy) = (w / 4, odd_equator_row(h));
    let (ex, ey) = diagonal_from(cx, cy, reach, w);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let empty = spawn_band(&mut app, ex, ey, 0);
    assert_hex_apart(&app, fed, empty, reach);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert!(
        food_of(&app, empty) > 0.0,
        "a band exactly `reach_tiles` HEX steps away should receive food, got {}",
        food_of(&app, empty)
    );
    let membership = app.world.resource::<SupplyNetworkMembership>();
    let net = membership.network_of(fed);
    assert!(net >= 1, "the pair must form a real network, not read 0");
    assert_eq!(
        net,
        membership.network_of(empty),
        "a pair at exactly `reach_tiles` hex steps shares one supply-network id"
    );
}

/// **The boundary still bites.** One hex step further out — `reach_tiles + 1` — and the same pair
/// delivers nothing. Paired with the fixture above, because "everything links" also passes that one.
#[test]
fn bands_one_hex_step_beyond_reach_do_not_pool() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let reach = reach_tiles(&app);
    let (cx, cy) = (w / 4, odd_equator_row(h));
    let (ex, ey) = diagonal_from(cx, cy, reach + 1, w);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let empty = spawn_band(&mut app, ex, ey, 0);
    assert_hex_apart(&app, fed, empty, reach + 1);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert_eq!(
        food_of(&app, empty),
        0.0,
        "a band one hex step beyond the reach receives nothing"
    );
    assert_eq!(
        food_of(&app, fed),
        1_000.0,
        "the fed band keeps all its food when the only other band is out of reach"
    );
    let membership = app.world.resource::<SupplyNetworkMembership>();
    assert_eq!(membership.network_of(fed), 0);
    assert_eq!(membership.network_of(empty), 0);
}

/// **The seam is judged by the same metric.** The diagonal pair again, straddling the wrap: exactly
/// `reach_tiles` hex steps apart across the seam, Euclidean-further, and it links. Guards the
/// spatial hash's wrap folding against the widened test — its bins are still a superset.
#[test]
fn seam_bands_a_hex_diagonal_apart_pool() {
    let mut app = spawn_world();
    app.world
        .resource_mut::<SimulationConfig>()
        .map_topology
        .wrap_horizontal = true;
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let reach = reach_tiles(&app);
    let cy = odd_equator_row(h);
    let (ex, ey) = diagonal_from(w - 1, cy, reach, w);
    let fed = spawn_band(&mut app, w - 1, cy, 1_000);
    let empty = spawn_band(&mut app, ex, ey, 0);
    assert_hex_apart(&app, fed, empty, reach);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert!(
        food_of(&app, empty) > 0.0,
        "a diagonal pair across the seam at exactly `reach_tiles` hex steps should pool, got {}",
        food_of(&app, empty)
    );
    let membership = app.world.resource::<SupplyNetworkMembership>();
    assert!(membership.network_of(fed) >= 1);
    assert_eq!(
        membership.network_of(fed),
        membership.network_of(empty),
        "the seam pair shares one supply-network id"
    );
}

/// The seam pair's beyond-reach twin: one hex step further and nothing crosses the seam either.
#[test]
fn seam_bands_one_hex_step_beyond_reach_do_not_pool() {
    let mut app = spawn_world();
    app.world
        .resource_mut::<SimulationConfig>()
        .map_topology
        .wrap_horizontal = true;
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let reach = reach_tiles(&app);
    let cy = odd_equator_row(h);
    let (ex, ey) = diagonal_from(w - 1, cy, reach + 1, w);
    let fed = spawn_band(&mut app, w - 1, cy, 1_000);
    let empty = spawn_band(&mut app, ex, ey, 0);
    assert_hex_apart(&app, fed, empty, reach + 1);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert_eq!(
        food_of(&app, empty),
        0.0,
        "one hex step beyond the reach is out of reach across the seam too"
    );
    assert_eq!(food_of(&app, fed), 1_000.0);
}

/// A band ten tiles away shares nothing even with a full tie — **distance still gates**, which is
/// the whole of a distant splinter needing a shipment rather than a free pool.
#[test]
fn distant_bands_do_not_share() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let empty = spawn_band(&mut app, cx + 10, cy, 0);
    seed_mutual_tie(&mut app, fed, empty);

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert_eq!(
        food_of(&app, empty),
        0.0,
        "a band beyond reach should receive nothing"
    );
    assert_eq!(
        food_of(&app, fed),
        1_000.0,
        "the fed band keeps all its food when no one is in reach"
    );

    // Isolated bands are singletons — no shared network, so both read 0.
    let membership = app.world.resource::<SupplyNetworkMembership>();
    assert_eq!(
        membership.network_of(fed),
        0,
        "a band beyond reach is not in a multi-band network"
    );
    assert_eq!(membership.network_of(empty), 0);
}

/// **Within reach is not enough — the tie is the gate.** Two bands standing two tiles apart that
/// have never met pool nothing, which is what makes the ledger load-bearing rather than decorative.
#[test]
fn bands_within_reach_with_no_tie_do_not_share() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let empty = spawn_band(&mut app, cx + 2, cy, 0);
    // Deliberately no `seed_mutual_tie` — this is the world's first turn, before any sight sweep.

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert_eq!(
        food_of(&app, empty),
        0.0,
        "an unmet neighbour within reach must pool nothing"
    );
    assert_eq!(food_of(&app, fed), 1_000.0, "and the fed band keeps it all");
    let membership = app.world.resource::<SupplyNetworkMembership>();
    assert_eq!(membership.network_of(fed), 0);
    assert_eq!(membership.network_of(empty), 0);
}

/// **A link is not a licence to pool: free equalization is a same-faction affordance.** Two bands of
/// different peoples, standing two tiles apart with a full mutual tie, have a logistics link and
/// still pool nothing — because a stranger's larder draining into yours because they camped nearby
/// is not trade. Crossing that line is a shipment's job (#517) or a priced exchange's (#546).
#[test]
fn bands_of_different_factions_do_not_share() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let stranger = spawn_band_of(&mut app, cx + 2, cy, 0, FOREIGN_FACTION);
    seed_mutual_tie(&mut app, fed, stranger);

    settle(&mut app, &[(fed, stranger, FOOD, SENT_FOOD)]);

    assert_eq!(
        food_of(&app, stranger),
        0.0,
        "another people's band must receive nothing from a free balancing pass"
    );
    assert_eq!(
        food_of(&app, fed),
        1_000.0,
        "and the fed band keeps its whole larder"
    );
    let membership = app.world.resource::<SupplyNetworkMembership>();
    assert_eq!(
        membership.network_of(fed),
        0,
        "two peoples standing together are not one supply network"
    );
    assert_eq!(membership.network_of(stranger), 0);
}

/// **A parked tie does not pool.** The keystone's *"at zero nothing flows"*: an edge drained to
/// [`NO_TIE`] is still in the ledger — we know such a people exist — and it moves nothing.
#[test]
fn a_parked_tie_does_not_share() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let empty = spawn_band(&mut app, cx + 2, cy, 0);
    seed_mutual_tie(&mut app, fed, empty);

    // Drain both edges to zero: quiet turns, but well inside `forget_turns` so the edges survive.
    let cfg = ConnectionsConfig::default();
    let quiet_turns = (FULL_TIE.to_f32() / cfg.strength.decay_per_turn).ceil() as u64;
    assert!(
        quiet_turns < cfg.forget_turns,
        "the fixture must park the edges, not reap them"
    );
    let key = ConnectionKey::new(band_id(&app, fed), band_id(&app, empty));
    {
        let mut ledger = app.world.resource_mut::<ConnectionLedger>();
        for turn in 1..=quiet_turns {
            ledger.decay_all(turn, &cfg);
        }
        assert_eq!(
            ledger.get(&key).expect("a drained edge parks").strength,
            NO_TIE,
            "the fixture must actually reach zero"
        );
    }

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert_eq!(
        food_of(&app, empty),
        0.0,
        "a parked tie moves nothing — at zero nothing flows"
    );
    assert_eq!(food_of(&app, fed), 1_000.0);
}

/// **One live direction is enough.** A link is one undirected thing; requiring both edges
/// would make the commonest traffic in the game wait on two independent sight sweeps agreeing.
#[test]
fn one_live_direction_is_enough_to_share() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, 1_000);
    let empty = spawn_band(&mut app, cx + 2, cy, 0);
    // Only the fed band has seen the other — the scout-on-the-ridge case, one edge deep.
    seed_directed_tie(&mut app, fed, empty);
    assert!(
        app.world
            .resource::<ConnectionLedger>()
            .get(&ConnectionKey::new(
                band_id(&app, empty),
                band_id(&app, fed)
            ))
            .is_none(),
        "the reverse edge must genuinely be absent"
    );

    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    assert!(
        food_of(&app, empty) > 0.0,
        "one live direction must pool, got {}",
        food_of(&app, empty)
    );
    assert!(food_of(&app, fed) < 1_000.0);
}

/// **A chain of ties delivers.** Three connected bands with unequal opening food *and* two ratings of
/// one material: each queued move lands exactly, link by link, over a network the connection
/// primitive founded. (This pinned the per-capita pooling's literals before Logistics L1, #1075.)
///
/// **Paired with a liveness assertion**, because "the two runs agree" is also what a mechanism that
/// has gone entirely dead reports.
#[test]
fn a_connected_network_delivers_exactly_what_was_queued() {
    /// The bands' opening larders. Unequal by design: the balancer has a large move to make.
    const RICH_FOOD: i64 = 1_200;
    const MIDDLING_FOOD: i64 = 300;
    const EMPTY_FOOD: i64 = 0;
    /// And their opening hide piles, across two different ratings of the one material.
    const RICH_HIDE: f32 = 90.0;
    const MIDDLING_HIDE: f32 = 10.0;
    const OTHER_RATING_HIDE: f32 = 40.0;
    /// `f32` sums of `Scalar`-quantised amounts; a few ULPs of slack, no more.
    const EPSILON: f32 = 1e-3;

    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let rich = spawn_band(&mut app, cx, cy, RICH_FOOD);
    let middling = spawn_band(&mut app, cx + 2, cy, MIDDLING_FOOD);
    let poor = spawn_band(&mut app, cx + 1, cy + 1, EMPTY_FOOD);

    // Two ratings — a stiff hide and a supple one — so the per-rating pass is exercised and a
    // scalar pool would show up immediately.
    let stiff = BandKey(vec![3, 0]);
    let supple = BandKey(vec![0, 3]);
    stock_hide(&mut app, rich, &stiff, RICH_HIDE, 0.92, 0.10);
    stock_hide(&mut app, middling, &stiff, MIDDLING_HIDE, 0.92, 0.10);
    stock_hide(&mut app, poor, &supple, OTHER_RATING_HIDE, 0.14, 0.92);

    // A chain of ties, not a clique: the union-find is what makes the third band a member.
    seed_mutual_tie(&mut app, rich, middling);
    seed_mutual_tie(&mut app, middling, poor);

    settle(
        &mut app,
        &[
            (rich, middling, FOOD, CHAIN_FOOD_TO_MIDDLING),
            (middling, poor, FOOD, CHAIN_FOOD_TO_POOR),
            (rich, middling, HIDE, CHAIN_HIDE_TO_MIDDLING),
            (poor, middling, HIDE, CHAIN_SUPPLE_TO_MIDDLING),
        ],
    );

    // Food moves exactly what was queued, link by link (a delivery has no friction: the carry cap
    // is its only cost).
    let expected_food = [
        (rich, RICH_FOOD as f32 - CHAIN_FOOD_TO_MIDDLING as f32),
        (
            middling,
            MIDDLING_FOOD as f32 + CHAIN_FOOD_TO_MIDDLING as f32 - CHAIN_FOOD_TO_POOR as f32,
        ),
        (poor, CHAIN_FOOD_TO_POOR as f32),
    ];
    for (band, expected) in expected_food {
        let held = food_of(&app, band);
        assert!(
            (held - expected).abs() < EPSILON,
            "food must match the queued deliveries: got {held}, expected {expected}"
        );
    }

    // Each hide rating is its own commodity: the stiff pile travels down the chain, the supple one
    // back up it, and the total of each rating is conserved (never averaged into the other).
    let total = |rating: &BandKey| -> f32 {
        [rich, middling, poor]
            .iter()
            .map(|&band| hide_of(&app, band, rating))
            .sum()
    };
    assert!(
        (total(&stiff) - (RICH_HIDE + MIDDLING_HIDE)).abs() < EPSILON,
        "the stiff hide is conserved"
    );
    assert!(
        (total(&supple) - OTHER_RATING_HIDE).abs() < EPSILON,
        "the supple hide is conserved"
    );
    assert!(
        (hide_of(&app, rich, &stiff) - (RICH_HIDE - CHAIN_HIDE_TO_MIDDLING as f32)).abs() < EPSILON,
        "the rich band sent its stiff hide down the chain"
    );
    assert!(
        (hide_of(&app, middling, &supple) - CHAIN_SUPPLE_TO_MIDDLING as f32).abs() < EPSILON,
        "the poor band's supple hide reached the middle band"
    );

    // **Liveness.** Every assertion above also passes on a balancer that has stopped balancing and
    // a fixture whose baseline was captured from the same dead code, so the magnitudes have to be
    // asserted non-zero in their own right.
    assert!(
        (food_of(&app, rich) - RICH_FOOD as f32).abs() > EPSILON
            && food_of(&app, poor) > EPSILON
            && hide_of(&app, middling, &supple) > EPSILON
            && hide_of(&app, middling, &stiff) < MIDDLING_HIDE + RICH_HIDE,
        "the pin must sit on a network that genuinely moved food AND both hide ratings"
    );

    // And all three bands are one network — the chain of ties, unioned.
    let membership = app.world.resource::<SupplyNetworkMembership>();
    let network = membership.network_of(rich);
    assert!(network >= 1);
    assert_eq!(network, membership.network_of(middling));
    assert_eq!(
        network,
        membership.network_of(poor),
        "a chain of ties makes one network, not two pairs"
    );
}

// ---------------------------------------------------------------------------------------------
// WHAT MOVED IT: the ledger this pass writes, on both accounts
// ---------------------------------------------------------------------------------------------

/// Hay a band opens with, so one camp is plainly the source and the other plainly the sink.
const FED_HAY: f32 = 600.0;
/// The food the same pair opens with, in the same shape.
const FED_FOOD: i64 = 900;
const EMPTY: i64 = 0;
/// `f32` sums of `Scalar`-quantised moves; a few ULPs of slack, no more.
const LEDGER_EPSILON: f32 = 1e-3;

/// Give a band the labor allocation the transfer ledgers ride on. A band without one is not skipped
/// by the balancer — it simply has nowhere to book the crossing — so every fixture that asserts on
/// the ledger has to attach it.
fn attach_allocation(app: &mut App, band: Entity) {
    app.world
        .entity_mut(band)
        .insert(LaborAllocation::default());
}

/// Stock a band's `FODDER` store, the account the per-capita pooling once moved and a delivery moves now.
fn stock_hay(app: &mut App, band: Entity, hay: f32) {
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("the band exists")
        .stores
        .set(FODDER, scalar_from_f32(hay));
}

fn hay_of(app: &App, band: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .map(|c| c.stores.get(FODDER).to_f32())
        .unwrap_or(0.0)
}

/// The band's two transfer ledgers, `(food, fodder)`.
fn ledgers_of(app: &App, band: Entity) -> (TransferLedger, TransferLedger) {
    let allocation = app
        .world
        .get::<LaborAllocation>(band)
        .expect("the fixture attached an allocation");
    (
        allocation.last_food_transfers,
        allocation.last_fodder_transfers,
    )
}

/// ⛔ **A DELIVERY IS THE `local` ARM, AND IT COUNTS HAY WHERE IT COUNTS GRAIN.**
///
/// A delivery walks a band's whole store, so `FODDER` crosses exactly as `FOOD` does —
/// and until issue #548 only the food half was booked, which is why a receiving band's hay rose with
/// nothing in the fodder account to say where it had come from.
///
/// One pass, two accounts, and the arms asserted **both ways**: the `local` arm carries the whole
/// move on each side, and the `route` arm is untouched, because nobody carried anything anywhere.
/// The magnitudes are pinned against the stores' own change rather than against a constant, so a
/// booking that counted the wrong side or double-counted fails on the comparison and not on a
/// baseline.
#[test]
fn delivering_books_both_accounts_on_the_local_arm() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(&mut app, cx, cy, FED_FOOD);
    let empty = spawn_band(&mut app, cx + 2, cy, EMPTY);
    stock_hay(&mut app, fed, FED_HAY);
    attach_allocation(&mut app, fed);
    attach_allocation(&mut app, empty);
    seed_mutual_tie(&mut app, fed, empty);

    let (food_before, hay_before) = (food_of(&app, fed), hay_of(&app, fed));

    settle(
        &mut app,
        &[
            (fed, empty, FOOD, SENT_FOOD),
            (fed, empty, FODDER, SENT_HAY),
        ],
    );

    let food_moved = food_before - food_of(&app, fed);
    let hay_moved = hay_before - hay_of(&app, fed);
    assert!(
        food_moved > LEDGER_EPSILON && hay_moved > LEDGER_EPSILON,
        "liveness: the pass must have moved BOTH accounts (food {food_moved}, hay {hay_moved})"
    );

    let (sender_food, sender_hay) = ledgers_of(&app, fed);
    let (receiver_food, receiver_hay) = ledgers_of(&app, empty);
    let (food_held, hay_held) = (food_of(&app, empty), hay_of(&app, empty));

    assert!(
        (sender_food.local_sent - food_moved).abs() < LEDGER_EPSILON
            && (receiver_food.local_received - food_held).abs() < LEDGER_EPSILON,
        "the food that left is the food that arrived, on the local arm: sent {} vs moved \
         {food_moved}, received {} vs held {food_held}",
        sender_food.local_sent,
        receiver_food.local_received,
    );
    assert!(
        (sender_hay.local_sent - hay_moved).abs() < LEDGER_EPSILON
            && (receiver_hay.local_received - hay_held).abs() < LEDGER_EPSILON,
        "and the hay account says the same thing: sent {} vs moved {hay_moved}, received {} vs \
         held {hay_held}",
        sender_hay.local_sent,
        receiver_hay.local_received,
    );

    for (label, ledger) in [
        ("sender food", sender_food),
        ("sender hay", sender_hay),
        ("receiver food", receiver_food),
        ("receiver hay", receiver_hay),
    ] {
        assert_eq!(
            (ledger.route_received, ledger.route_sent),
            (0.0, 0.0),
            "nothing was carried, so {label}'s route arm must be untouched"
        );
        assert!(
            (ledger.received() - ledger.local_received).abs() < LEDGER_EPSILON
                && (ledger.sent() - ledger.local_sent).abs() < LEDGER_EPSILON,
            "and the summed pair is exactly local + route for {label}"
        );
    }
}

// ---------------------------------------------------------------------------------------------
// WHY IT MOVED, PER RATING, AND OVER WHICH LINKS (issue #731)
// ---------------------------------------------------------------------------------------------

/// The chain fixture's opening hide piles, across two ratings of the one material.
const CHAIN_RICH_HIDE: f32 = 90.0;
const CHAIN_MIDDLING_HIDE: f32 = 10.0;
const CHAIN_OTHER_RATING_HIDE: f32 = 40.0;

/// **Three camps of one people in a CHAIN of ties** — rich–middling and middling–poor, never
/// rich–poor — holding a stiff hide at two of them and a supple one at the third, each with an
/// allocation to book into. Returns `(rich, middling, poor, stiff, supple)`.
fn a_chain_holding_two_ratings(app: &mut App) -> (Entity, Entity, Entity, BandKey, BandKey) {
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let rich = spawn_band(app, cx, cy, FED_FOOD);
    let middling = spawn_band(app, cx + 2, cy, EMPTY);
    let poor = spawn_band(app, cx + 1, cy + 1, EMPTY);
    let stiff = BandKey(vec![3, 0]);
    let supple = BandKey(vec![0, 3]);
    stock_hide(app, rich, &stiff, CHAIN_RICH_HIDE, 0.92, 0.10);
    stock_hide(app, middling, &stiff, CHAIN_MIDDLING_HIDE, 0.92, 0.10);
    stock_hide(app, poor, &supple, CHAIN_OTHER_RATING_HIDE, 0.14, 0.92);
    for band in [rich, middling, poor] {
        attach_allocation(app, band);
    }
    seed_mutual_tie(app, rich, middling);
    seed_mutual_tie(app, middling, poor);
    (rich, middling, poor, stiff, supple)
}

/// ⛔ **A DELIVERED MATERIAL IS BOOKED PER RATING, AND A DELIVERED ROW NAMES THE OTHER BAND.**
///
/// A delivery moves once per `(material, rating)`; the crossings list keeps that grain, so
/// each rating's rows net to exactly that rating's change in the band's store and two ratings are
/// never one row. Every row the pass writes is `Delivered`, local, and names the counterparty (and
/// no party) — the retired `Pooled` row's pot was anonymous, and this is the invariant that replaced it.
#[test]
fn delivered_material_crossings_are_booked_per_rating_and_name_the_counterparty() {
    let mut app = spawn_world();
    let (rich, middling, poor, stiff, supple) = a_chain_holding_two_ratings(&mut app);
    let before: Vec<(Entity, f32, f32)> = [rich, middling, poor]
        .iter()
        .map(|&band| {
            (
                band,
                hide_of(&app, band, &stiff),
                hide_of(&app, band, &supple),
            )
        })
        .collect();

    settle(
        &mut app,
        &[
            (rich, middling, HIDE, CHAIN_HIDE_TO_MIDDLING),
            (poor, middling, HIDE, CHAIN_SUPPLE_TO_MIDDLING),
        ],
    );

    let mut rows_seen = 0;
    for (band, stiff_before, supple_before) in before {
        let allocation = app
            .world
            .get::<LaborAllocation>(band)
            .expect("the fixture attached an allocation");
        for crossing in &allocation.last_transfer_crossings {
            rows_seen += 1;
            assert_eq!(
                (crossing.cause, crossing.link, crossing.party),
                (TransferCause::Delivered, TransferLink::Local, None),
                "a delivered row is local and names no party: {crossing:?}"
            );
            assert!(
                crossing.counterparty.is_some(),
                "a delivered row names the other band: {crossing:?}"
            );
        }
        for (rating, held_before) in [(&stiff, stiff_before), (&supple, supple_before)] {
            let rows: Vec<_> = allocation
                .last_transfer_crossings
                .iter()
                .filter(|crossing| crossing.commodity == HIDE && crossing.rating == *rating)
                .collect();
            let net: f32 = rows
                .iter()
                .map(|crossing| match crossing.direction {
                    TransferDirection::In => crossing.amount,
                    TransferDirection::Out => -crossing.amount,
                })
                .sum();
            let change = hide_of(&app, band, rating) - held_before;
            assert!(
                (net - change).abs() < LEDGER_EPSILON,
                "the {rating:?} rows net to that rating's own change: {net} vs {change}"
            );
            for crossing in rows {
                assert!(
                    crossing.readings.contains_key(TOUGHNESS)
                        && crossing.readings.contains_key(SUPPLENESS),
                    "a material row carries the reading it moved at: {crossing:?}"
                );
            }
        }
    }
    // Liveness: the middle band received BOTH ratings (one row per rating, exactly the case a scalar
    // total would have folded into one) and the poor band gave its supple hide up.
    let rows_of = |band: Entity| {
        app.world
            .get::<LaborAllocation>(band)
            .expect("an allocation")
            .last_transfer_crossings
            .clone()
    };
    let middling_rows = rows_of(middling);
    let poor_rows = rows_of(poor);
    for (rows, rating, direction) in [
        (&middling_rows, &stiff, TransferDirection::In),
        (&middling_rows, &supple, TransferDirection::In),
        (&poor_rows, &supple, TransferDirection::Out),
    ] {
        assert!(
            rows.iter().any(|crossing| crossing.commodity == HIDE
                && crossing.rating == *rating
                && crossing.direction == direction
                && crossing.amount > LEDGER_EPSILON),
            "liveness: a {rating:?} hide moved {direction:?}: {rows:?}"
        );
    }
    assert!(rows_seen > 0, "liveness: the pass booked something");
}

/// An equipment item the kit test moves, and how many: a shipped `equipment.json` id and tier.
const AXE: &str = "axe";
const AXE_TIER: &str = "flint";
const AXES_HELD: u32 = 4;
const AXES_SENT: u32 = 3;

/// ⛔ **A DELIVERED KIT IS BOOKED LIKE ANY OTHER GOOD.** Food, fodder and materials book a
/// `Delivered` row on both bands naming the other one; a kit move did not, so the Trade tab and the
/// Stores chip never saw it. Each side's row is keyed by the item id, carries no rating, and nets to
/// that side's change in item count; and neither food ledger arm moves.
#[test]
fn a_delivered_kit_books_a_row_on_both_bands_naming_the_other() {
    let mut app = spawn_world();
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let giver = spawn_band(&mut app, cx, cy, FED_FOOD);
    let taker = spawn_band(&mut app, cx + 2, cy, FED_FOOD);
    attach_allocation(&mut app, giver);
    attach_allocation(&mut app, taker);
    seed_mutual_tie(&mut app, giver, taker);
    let mut kit = BandEquipment::default();
    kit.stock(AXE, AXES_HELD, AXE_TIER, None);
    app.world.entity_mut(giver).insert(kit);
    app.world.entity_mut(taker).insert(BandEquipment::default());

    settle(&mut app, &[(giver, taker, AXE, AXES_SENT)]);

    let count = |band: Entity| {
        app.world
            .get::<BandEquipment>(band)
            .map(|kit| kit.count_of(AXE))
            .unwrap_or(0)
    };
    let received = count(taker);
    assert!(received > 0, "liveness: the pass moved axes");
    assert_eq!(
        count(giver),
        AXES_HELD - received,
        "what left the giver arrived"
    );

    for (band, other, direction) in [
        (giver, taker, TransferDirection::Out),
        (taker, giver, TransferDirection::In),
    ] {
        let allocation = app
            .world
            .get::<LaborAllocation>(band)
            .expect("the fixture attached an allocation");
        let rows: Vec<_> = allocation
            .last_transfer_crossings
            .iter()
            .filter(|crossing| crossing.commodity == AXE)
            .collect();
        assert_eq!(rows.len(), 1, "one axe row per side: {rows:?}");
        let row = rows[0];
        assert_eq!(
            (row.cause, row.link, row.direction, row.party),
            (
                TransferCause::Delivered,
                TransferLink::Local,
                direction,
                None
            ),
            "a delivered kit row: {row:?}"
        );
        assert_eq!(
            row.counterparty.map(|c| c.band),
            Some(band_id(&app, other)),
            "the row names the other band"
        );
        assert!(
            row.rating == BandKey::default() && row.readings.is_empty(),
            "a kit row carries no rating: {row:?}"
        );
        assert!(
            (row.amount - received as f32).abs() < LEDGER_EPSILON,
            "the row is the count moved: {} vs {received}",
            row.amount
        );
        let food = allocation.last_food_transfers;
        assert!(
            food.local_sent.abs() < LEDGER_EPSILON && food.local_received.abs() < LEDGER_EPSILON,
            "a kit move touches no food arm: {food:?}"
        );
    }
}

/// **For food and hay the rows ARE the ledger, split finer.** Summed per direction they equal the
/// local arms of each account exactly, because one call writes both.
#[test]
fn delivered_goods_crossings_sum_to_the_ledger_arms() {
    let mut app = spawn_world();
    let (rich, middling, poor, _, _) = a_chain_holding_two_ratings(&mut app);
    stock_hay(&mut app, rich, FED_HAY);

    settle(
        &mut app,
        &[
            (rich, middling, FOOD, SENT_FOOD),
            (rich, middling, FODDER, SENT_HAY),
            (middling, poor, FOOD, CHAIN_FOOD_TO_POOR),
        ],
    );

    for band in [rich, middling, poor] {
        let allocation = app
            .world
            .get::<LaborAllocation>(band)
            .expect("an allocation");
        for (commodity, ledger) in [
            (FOOD, allocation.last_food_transfers),
            (FODDER, allocation.last_fodder_transfers),
        ] {
            let sum = |direction: TransferDirection| -> f32 {
                allocation
                    .last_transfer_crossings
                    .iter()
                    .filter(|crossing| {
                        crossing.commodity == commodity && crossing.direction == direction
                    })
                    .map(|crossing| crossing.amount)
                    .sum()
            };
            assert!(
                (sum(TransferDirection::In) - ledger.local_received).abs() < LEDGER_EPSILON
                    && (sum(TransferDirection::Out) - ledger.local_sent).abs() < LEDGER_EPSILON,
                "{commodity}: the rows add up to the local arms ({ledger:?})"
            );
        }
    }
    let (rich_food, rich_hay) = ledgers_of(&app, rich);
    assert!(
        rich_food.local_sent > LEDGER_EPSILON && rich_hay.local_sent > LEDGER_EPSILON,
        "liveness: the rich band pooled both accounts away"
    );
}

/// **Each band publishes ITS OWN links, and its network's span.** A chain is not a clique: the ends
/// each hold one link and the middle holds two, and the span — the longest link in the network — is
/// the same figure at every member. A band in no network holds no links and a span of `0`. With no
/// road on any tile, every link's rung is `None`.
#[test]
fn pooling_links_are_per_band_and_the_span_is_the_networks_longest_link() {
    let mut app = spawn_world();
    let (rich, middling, poor, _, _) = a_chain_holding_two_ratings(&mut app);
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let loner = spawn_band(&mut app, (w / 4 + w / 2) % w, h / 2, FED_FOOD);

    app.world.run_system_once(balance_supply_networks);

    let distance = |a: Entity, b: Entity| -> u32 {
        core_sim::grid_utils::hex_distance_wrapped(
            position_of(&app, a),
            position_of(&app, b),
            w,
            wraps(&app),
        )
    };
    let (rich_middling, middling_poor) = (distance(rich, middling), distance(middling, poor));
    let membership = app.world.resource::<SupplyNetworkMembership>();
    let links_of = |band: Entity| -> Vec<(BandId, u32, Option<core_sim::RungId>)> {
        membership
            .pooling_links_of(band)
            .iter()
            .map(|link| (link.band, link.distance_tiles, link.rung))
            .collect()
    };
    assert_eq!(
        links_of(rich),
        vec![(band_id(&app, middling), rich_middling, None)],
        "the rich end holds one link, to the middle"
    );
    assert_eq!(
        links_of(poor),
        vec![(band_id(&app, middling), middling_poor, None)],
        "the poor end holds one link, to the middle"
    );
    let mut expected = vec![
        (band_id(&app, rich), rich_middling, None),
        (band_id(&app, poor), middling_poor, None),
    ];
    expected.sort_by_key(|(band, _, _)| *band);
    assert_eq!(
        links_of(middling),
        expected,
        "the middle holds both links, in band-id order"
    );

    let span = rich_middling.max(middling_poor);
    assert!(span > 0, "liveness: the chain's camps are apart");
    for band in [rich, middling, poor] {
        assert_eq!(
            membership.span_tiles_of(band),
            span,
            "every member reads its network's longest link"
        );
    }
    assert!(
        membership.pooling_links_of(loner).is_empty() && membership.span_tiles_of(loner) == 0,
        "a band in no network holds no links and no span"
    );
}

// ---------------------------------------------------------------------------------------------
// #712 - the books: a supply link is on the books only when a delivery crossed it, and a people over room
// loses a share of what it sends.
// ---------------------------------------------------------------------------------------------

/// Stand the fixture's books at `room` things kept without loss (and `room_with_writing` once the
/// people knows writing), with the books resource present so the pass can write into it.
fn stage_books(app: &mut App, room: u32, room_with_writing: u32) {
    let mut cfg = (*app.world.resource::<SupplyNetworkConfigHandle>().get()).clone();
    cfg.management.books_room = room;
    cfg.management.books_room_with_writing = room_with_writing;
    *app.world.resource_mut::<SupplyNetworkConfigHandle>() =
        SupplyNetworkConfigHandle::new(std::sync::Arc::new(cfg));
    app.world.insert_resource(core_sim::FactionBooks::default());
}

/// Two tied bands two tiles apart, the first fed and the second empty.
fn fed_and_empty(app: &mut App) -> (Entity, Entity) {
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    let fed = spawn_band(app, cx, cy, 1_000);
    let empty = spawn_band(app, cx + 2, cy, 0);
    seed_mutual_tie(app, fed, empty);
    attach_allocation(app, fed);
    attach_allocation(app, empty);
    (fed, empty)
}

#[test]
fn delivered_food_over_room_charges_the_sender_with_the_miscount_and_the_identity_holds() {
    let mut app = spawn_world();
    // Room of nothing: the one shipping route is already over room.
    stage_books(&mut app, 0, 9);
    let (fed, empty) = fed_and_empty(&mut app);
    let before = food_of(&app, fed);

    let (fed, empty) = (fed, empty);
    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);

    let reading = app
        .world
        .resource::<core_sim::FactionBooks>()
        .reading(TEST_FACTION);
    assert_eq!(reading.routes, 1, "the shipping link is on the books");
    assert!(
        reading.miscount_fraction > 0.0,
        "liveness: over room loses a share"
    );
    let sender = app.world.get::<PopulationCohort>(fed).expect("band");
    let miscounted = sender.last_food_miscounted;
    assert!(miscounted > 0.0, "the sender is charged the miscount");
    assert_eq!(
        app.world
            .get::<PopulationCohort>(empty)
            .expect("band")
            .last_food_miscounted,
        0.0,
        "the receiver is charged nothing"
    );
    let sent = ledgers_of(&app, fed).0.sent();
    let delta = food_of(&app, fed) - before;
    assert!(
        (delta + sent + miscounted).abs() < 0.01,
        "larder delta {delta} = -(sent {sent}) - miscounted {miscounted}"
    );
}

#[test]
fn a_link_counts_on_the_books_only_when_something_shipped() {
    let mut app = spawn_world();
    stage_books(&mut app, 0, 9);
    let (w, h) = {
        let reg = app.world.resource::<TileRegistry>();
        (reg.width, reg.height)
    };
    let (cx, cy) = (w / 4, h / 2);
    // Equal larders: linked and tied, but nothing needs to move.
    let a = spawn_band(&mut app, cx, cy, 1_000);
    let b = spawn_band(&mut app, cx + 2, cy, 1_000);
    seed_mutual_tie(&mut app, a, b);

    settle(&mut app, &[]);

    let books = app.world.resource::<core_sim::FactionBooks>();
    assert_eq!(
        books.reading(TEST_FACTION).routes,
        0,
        "an idle link is not on the books"
    );
    assert_eq!(books.miscount_fraction(TEST_FACTION), 0.0);
    assert_eq!(
        app.world
            .get::<PopulationCohort>(a)
            .expect("band")
            .last_food_miscounted,
        0.0
    );
}

#[test]
fn knowing_writing_lifts_the_room_from_three_to_nine() {
    let mut app = spawn_world();
    let shipped = app.world.resource::<SupplyNetworkConfigHandle>().get();
    assert_eq!(shipped.management.books_room, 3);
    assert_eq!(shipped.management.books_room_with_writing, 9);
    // One shipping route, a room of nothing without writing: over room. With writing the same
    // route sits inside room 9.
    stage_books(&mut app, 0, 9);
    let (fed, empty) = fed_and_empty(&mut app);
    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);
    let without = app
        .world
        .resource::<core_sim::FactionBooks>()
        .reading(TEST_FACTION);
    assert_eq!(without.room, 0);
    assert!(without.miscount_fraction > 0.0);

    app.world
        .resource_mut::<DiscoveryProgressLedger>()
        .add_progress(
            TEST_FACTION,
            core_sim::WRITING_DISCOVERY_ID,
            Scalar::from_i64(1),
        );
    settle(&mut app, &[(fed, empty, FOOD, SENT_FOOD)]);
    let with = app
        .world
        .resource::<core_sim::FactionBooks>()
        .reading(TEST_FACTION);
    assert_eq!(with.room, 9, "writing swaps in the larger room");
    assert_eq!(with.miscount_fraction, 0.0, "nothing is over room any more");
}
