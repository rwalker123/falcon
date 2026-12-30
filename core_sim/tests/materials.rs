//! **Materials — the store, the pool and the yield edge** (`docs/plan_crafting_and_materials.md`).
//!
//! The merge rule and worst-first withdrawal are pinned as unit tests on `LocalStore` itself
//! (`components.rs`); what needs a world is everything the store cannot see on its own: that a real
//! take credits materials off what came **home**, that a delivery between bands never averages one
//! rating into another, and that a checkpoint carries the batches back verbatim.

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::Entity;
use bevy::MinimalPlugins;

use core_sim::{
    advance_labor_allocation, balance_supply_networks, build_test_app, scalar_from_f32, scalar_one,
    scalar_zero, spawn_initial_herds, spawn_initial_world, BandId, BandKey, CommandEventLog,
    ConnectionKey, ConnectionLedger, ConnectionsConfig, CultureManager, DiscoveryProgressLedger,
    FactionId, FactionInventory, FaunaConfigHandle, ForageRegistry, GenerationId,
    GenerationRegistry, HerdDensityMap, HerdRegistry, HerdTelemetry, LaborAllocation,
    LaborAssignment, LaborConfigHandle, LaborTarget, LadderConfigHandle, LocalStore, MapPresets,
    MapPresetsHandle, MaterialsConfigHandle, MoraleCause, PopulationCohort, ResidentBand, Scalar,
    Sighting, SimulationConfig, SimulationTick, SnapshotOverlaysConfig,
    SnapshotOverlaysConfigHandle, SourcePriority, StartLocation, StartProfileKnowledgeTags,
    StartProfileKnowledgeTagsHandle, StartingUnit, SupplyNetworkConfigHandle,
    SupplyNetworkMembership, TileRegistry, WellbeingConfigHandle, FULL_TIE,
};
use std::collections::BTreeMap;

/// A crew big enough that the per-worker carry never binds, so the take is the floor's to decide.
const HUNT_WORKERS: u32 = 5000;
/// Leave the whole herd standing: the escapement room is zero, so nothing is killed and nothing is
/// hauled home. The "no take, no material" half of the yield pairing.
const LEAVE_IT_ALL: f32 = 1.0;
/// Take everything standing. The other half.
const TAKE_IT_ALL: f32 = 0.0;

const HIDE: &str = "hide";
/// The hide each band delivers to the other.
const DELIVERED_HIDE: u32 = 40;
const TOUGHNESS: &str = "toughness";
const SUPPLENESS: &str = "suppleness";

/// The faction the delivering bands belong to. It does **not** isolate them — faction is a property of
/// the endpoint and never a branch in the link pass — what keeps them off the spawned starting bands
/// is that no tie is ever seeded to one.
const TEST_FACTION: FactionId = FactionId(7);
const BAND_POP: u32 = 100;

/// The two delivering bands' ids, well clear of anything `spawn_initial_world` allocates so a seeded
/// tie cannot name a starting band by accident.
const STIFF_BAND: BandId = BandId(9_001);
const SUPPLE_BAND: BandId = BandId(9_002);

fn readings(tough: f32, supple: f32) -> BTreeMap<String, f32> {
    BTreeMap::from([
        (TOUGHNESS.to_string(), tough),
        (SUPPLENESS.to_string(), supple),
    ])
}

fn cohort(tile: Entity, working: f32, stores: LocalStore, faction: FactionId) -> PopulationCohort {
    PopulationCohort {
        home: tile,
        current_tile: tile,
        size: BAND_POP,
        children: scalar_zero(),
        working: scalar_from_f32(working),
        elders: scalar_zero(),
        stores,
        morale: scalar_one(),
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
    }
}

fn base_world() -> App {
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

    app.add_systems(bevy::app::Startup, spawn_initial_world);
    app.update();
    app
}

/// `base_world` plus the herd registry and every config the labor arm reads.
fn hunting_world() -> App {
    let mut app = base_world();
    app.world.insert_resource(HerdRegistry::default());
    app.world.insert_resource(ForageRegistry::default());
    app.world.insert_resource(HerdTelemetry::default());
    app.world.insert_resource(HerdDensityMap::default());
    app.world.insert_resource(FaunaConfigHandle::default());
    app.world.insert_resource(LaborConfigHandle::default());
    app.world
        .insert_resource(core_sim::ExpeditionConfigHandle::default());
    app.world
        .insert_resource(core_sim::SupplyNetworkConfigHandle::default());
    app.world
        .insert_resource(core_sim::travel::TravelGrounds::default());
    app.world
        .insert_resource(core_sim::MovementConfigHandle::default());
    app.world
        .insert_resource(core_sim::FloraConfigHandle::default());
    app.world.insert_resource(LadderConfigHandle::default());
    // **The road ledger `advance_labor_allocation` counts spare road keepers against.** Empty
    // is the shipped turn-1 state — no traffic has worn anything in yet — so this harness's
    // keeping numbers are the roadless reading they have always been.
    app.world.insert_resource(core_sim::RoadRegistry::default());
    app.world
        .insert_resource(core_sim::TileImprovementRegistry::default());
    app.world.insert_resource(WellbeingConfigHandle::default());
    app.world
        .insert_resource(core_sim::CombatConfigHandle::default());
    app.world
        .insert_resource(core_sim::CreaturesConfigHandle::default());
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::for_a_stocked_fixture());
    app.world.insert_resource(MaterialsConfigHandle::default());
    app.world
        .insert_resource(core_sim::RecipesConfigHandle::default());
    app.world
        .insert_resource(core_sim::ExtractionConfigHandle::default());
    // An empty deposit registry is the shipped turn-1 state: a working is opened the
    // first turn a crew stands on it, so a harness with no `extract` row has none.
    app.world
        .insert_resource(core_sim::extraction::DepositRegistry::default());
    // Belief on a place — a hunt or a raid credits its dead to the tile the band stands on.
    app.world
        .insert_resource(core_sim::BeliefRegistry::default());
    app.world
        .insert_resource(core_sim::BeliefConfigHandle::default());
    app.world.insert_resource(CommandEventLog::default());
    app.world.run_system_once(spawn_initial_herds);
    app
}

/// Hunt the first hide-bearing herd on the map at `floor`, and report the hunting band's hide stock
/// plus the material's exact reading on `toughness`.
fn hunt_and_read_hide(floor: f32) -> (Scalar, Option<f32>, f32) {
    let mut app = hunting_world();

    let (herd_id, herd_pos, biomass_before) = {
        let fauna = app.world.resource::<FaunaConfigHandle>().get();
        let registry = app.world.resource::<HerdRegistry>();
        let herd = registry
            .herds
            .iter()
            .find(|herd| {
                herd.id.starts_with("game_")
                    && fauna
                        .hunt_materials_for(&herd.species)
                        .iter()
                        .any(|row| row.material == HIDE)
            })
            .expect("the shipped roster gives hide on short-range game");
        (herd.id.clone(), herd.position(), herd.biomass)
    };

    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(herd_pos.x, herd_pos.y)
        .expect("herd tile resolves");

    let band = app
        .world
        .spawn((
            cohort(tile, HUNT_WORKERS as f32, LocalStore::new(), FactionId(0)),
            StartingUnit {
                kind: "BandHunter".to_string(),
                tags: Vec::new(),
            },
            LaborAllocation {
                assignments: vec![LaborAssignment {
                    party: None,
                    muster_crew: 0,
                    planned_crew: 0,
                    scouting_range: 0,
                    scouting_reach: 0,
                    for_tribe: None,
                    scouting_stretch: 1.0,
                    max_workers: Some(HUNT_WORKERS),
                    staffing: Default::default(),
                    target: LaborTarget::Hunt {
                        fauna_id: herd_id.clone(),
                        floor,
                        move_with_herd: false,
                        leave_kill: false,
                    },
                    workers: HUNT_WORKERS,
                    kit: None,
                    priority: SourcePriority::default(),
                }],
                ..Default::default()
            },
        ))
        .id();

    app.world.run_system_once(advance_labor_allocation);

    let biomass_after = app
        .world
        .resource::<HerdRegistry>()
        .find(&herd_id)
        .map(|herd| herd.biomass)
        .unwrap_or(0.0);
    let store = &app
        .world
        .get::<PopulationCohort>(band)
        .expect("the band survives its own hunt")
        .stores;
    let reading = store
        .material_batches(HIDE)
        .next()
        .and_then(|(_, batch)| batch.characteristics.get(TOUGHNESS).copied());
    (
        store.material_total(HIDE),
        reading,
        biomass_before - biomass_after,
    )
}

/// **A hunt credits the fourth account, and only when something came home.**
///
/// The pairing is the whole test: `floor 0` strips the herd and must bank hide *at the species' own
/// stated reading*, while `floor 1.0` leaves everything standing and must bank none. Asserting only
/// the second half would pass on a sim that never credited materials at all, and asserting only the
/// first would pass on one that credited them off the kill rather than off the haul.
#[test]
fn a_hunt_banks_the_hide_it_hauls_home_and_a_hunt_that_takes_nothing_banks_none() {
    let (taken_hide, reading, biomass_taken) = hunt_and_read_hide(TAKE_IT_ALL);
    assert!(
        biomass_taken > 0.0,
        "the stripping hunt must actually take biomass, or the credit half proves nothing"
    );
    assert!(
        taken_hide > scalar_zero(),
        "a hunt that hauled {biomass_taken} biomass home must bank hide, got {taken_hide:?}"
    );
    let reading = reading.expect("the batch carries the species' reading, not just a band");
    assert!(
        (0.0..=1.0).contains(&reading),
        "the batch reads a real characteristic, got {reading}"
    );

    let (untouched_hide, untouched_reading, untouched_biomass) = hunt_and_read_hide(LEAVE_IT_ALL);
    assert_eq!(
        untouched_biomass, 0.0,
        "leaving the whole herd standing takes nothing"
    );
    assert_eq!(
        untouched_hide,
        scalar_zero(),
        "a take that hauls nothing home yields no material"
    );
    assert!(untouched_reading.is_none());
}

/// Spawn a band at `(x, y)` holding one hide batch at `band_key`, reading `(tough, supple)`.
///
/// `band` is its [`BandId`] — the endpoint identity the link gate reads. A cohort without one
/// never joins a supply network.
#[allow(clippy::too_many_arguments)]
fn spawn_hide_band(
    app: &mut App,
    x: u32,
    y: u32,
    band: BandId,
    band_key: BandKey,
    amount: f32,
    tough: f32,
    supple: f32,
) -> Entity {
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(x, y)
        .expect("tile coords resolve");
    let mut stores = LocalStore::new();
    if amount > 0.0 {
        stores.deposit_material(
            HIDE,
            band_key,
            scalar_from_f32(amount),
            &readings(tough, supple),
        );
    }
    app.world
        .spawn((
            cohort(tile, BAND_POP as f32, stores, TEST_FACTION),
            ResidentBand,
            band,
        ))
        .id()
}

/// A live, mutual, full-strength tie between two bands — what standing beside each other for a few
/// turns leaves behind, and what the link pass requires before a delivery may cross.
fn seed_mutual_tie(app: &mut App, a: BandId, b: BandId) {
    const SEEDED_ON_TURN: u64 = 0;
    /// Clock 1 is not read by the link pass, so the remembered position is immaterial here.
    const SOMEWHERE: bevy::math::UVec2 = bevy::math::UVec2::ZERO;

    let cfg = ConnectionsConfig::default();
    let contacts_to_full = (FULL_TIE.to_f32() / cfg.strength.gain_per_contact).ceil() as u32;
    let mut ledger = app.world.resource_mut::<ConnectionLedger>();
    for key in [ConnectionKey::new(a, b), ConnectionKey::new(b, a)] {
        for _ in 0..contacts_to_full {
            ledger.record_contact(
                key,
                &Sighting::new(SOMEWHERE, SEEDED_ON_TURN, "", FactionId(0)),
                SEEDED_ON_TURN,
                &cfg,
            );
        }
    }
}

fn hide_at(app: &App, band: Entity, key: &BandKey) -> Option<(Scalar, f32, f32)> {
    app.world
        .get::<PopulationCohort>(band)?
        .stores
        .material_batches(HIDE)
        .find(|(band_key, _)| *band_key == key)
        .map(|(_, batch)| {
            (
                batch.amount,
                batch.characteristics[TOUGHNESS],
                batch.characteristics[SUPPLENESS],
            )
        })
}

/// **A delivery moves a material WITH its characteristics, and never averages one rating into
/// another.**
///
/// (Logistics L1, #1075: goods move by delivery; the per-capita pooling this once pinned is retired.)
///
/// Two neighbouring bands, each holding one hide batch of the *opposite* rating: a mammoth-grade
/// hide (`tough` high, `supple` low) and a hare-grade one. A delivery moves per rating, so each
/// band should end up holding **both** batches, each still reading exactly what it read before.
///
/// Three assertions, and each kills a different wrong implementation: the amounts moved at all (a
/// no-op delivery), both ratings survive as separate batches (a scalar pool would leave one), and
/// the readings are unmoved (a delivery that averaged them would land both on the midpoint).
#[test]
fn delivering_a_material_between_bands_preserves_its_characteristics() {
    let mut app = base_world();
    app.world
        .insert_resource(SupplyNetworkConfigHandle::default());
    app.world
        .insert_resource(core_sim::travel::TravelGrounds::default());
    app.world
        .insert_resource(core_sim::MovementConfigHandle::default());
    app.world
        .insert_resource(SupplyNetworkMembership::default());
    // The link gate: bands link only where the ledger holds a live tie between them.
    app.world.insert_resource(ConnectionLedger::default());
    // The route branch's two resources. Both empty, which is the shipped turn-1 state: with no road
    // bound to the component, the link below is the unrouted reading it has always been.
    app.world.insert_resource(core_sim::RoadRegistry::default());
    app.world
        .insert_resource(core_sim::TileImprovementRegistry::default());
    app.world
        .insert_resource(core_sim::RouteTrafficLog::default());
    // And the ladder the link pass reads the route payoff's own numbers off — the widest reach any
    // rung holds open, which sizes the spatial bins, and the rate a recorded link banks.
    app.world.insert_resource(LadderConfigHandle::default());

    let (width, height) = {
        let registry = app.world.resource::<TileRegistry>();
        (registry.width, registry.height)
    };
    let (cx, cy) = (width / 4, height / 2);

    // `excellent toughness / poor suppleness` against its exact reverse — two ratings, so the
    // balancer must treat them as two commodities.
    let tough_key = BandKey(vec![3, 0]);
    let supple_key = BandKey(vec![0, 3]);
    let stiff = spawn_hide_band(
        &mut app,
        cx,
        cy,
        STIFF_BAND,
        tough_key.clone(),
        100.0,
        0.92,
        0.10,
    );
    let soft = spawn_hide_band(
        &mut app,
        cx + 2,
        cy,
        SUPPLE_BAND,
        supple_key.clone(),
        100.0,
        0.14,
        0.92,
    );
    seed_mutual_tie(&mut app, STIFF_BAND, SUPPLE_BAND);

    app.world.run_system_once(balance_supply_networks);
    // Logistics L1 (#1075): goods move by delivery. Each band sends the other a share of
    // its hide (leaderless bands give up to their stock).
    app.world
        .insert_resource(core_sim::LogisticsConfigHandle::default());
    app.world
        .insert_resource(core_sim::logistics::LogisticsState::default());
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::default());
    app.world
        .insert_resource(core_sim::DemographicsConfigHandle::default());
    app.world.insert_resource(LaborConfigHandle::default());
    app.world
        .insert_resource(core_sim::ExpeditionConfigHandle::default());
    app.world.init_resource::<core_sim::writing::FactionBooks>();
    for (from, to) in [(STIFF_BAND, SUPPLE_BAND), (SUPPLE_BAND, STIFF_BAND)] {
        core_sim::logistics_commands::apply_supply_move(
            &mut app.world,
            TEST_FACTION,
            from,
            to,
            HIDE,
            DELIVERED_HIDE,
        )
        .expect("the move is queued");
    }
    core_sim::logistics_pass::advance_logistics(&mut app.world);

    for (holder, name) in [
        (stiff, "the stiff-hide band"),
        (soft, "the supple-hide band"),
    ] {
        let (tough_amount, tough_reading, tough_supple) = hide_at(&app, holder, &tough_key)
            .unwrap_or_else(|| {
                panic!("{name} should hold some of the stiff rating after the delivery")
            });
        let (supple_amount, supple_tough, supple_reading) = hide_at(&app, holder, &supple_key)
            .unwrap_or_else(|| {
                panic!("{name} should hold some of the supple rating after the delivery")
            });
        assert!(
            tough_amount > scalar_zero() && supple_amount > scalar_zero(),
            "{name} must end up holding BOTH ratings, or nothing moved"
        );
        assert!(
            (tough_reading - 0.92).abs() < 1e-4 && (tough_supple - 0.10).abs() < 1e-4,
            "{name}: the stiff hide must still read 0.92/0.10, got {tough_reading}/{tough_supple}"
        );
        assert!(
            (supple_tough - 0.14).abs() < 1e-4 && (supple_reading - 0.92).abs() < 1e-4,
            "{name}: the supple hide must still read 0.14/0.92, got {supple_tough}/{supple_reading}"
        );
    }

    // Liveness: the two bands genuinely traded rather than each keeping only its own pile.
    let (stiff_own, _, _) = hide_at(&app, stiff, &tough_key).expect("the stiff band keeps some");
    assert!(
        stiff_own < scalar_from_f32(100.0),
        "the stiff band must have shipped some of its own rating away, still holds {stiff_own:?}"
    );
}

/// **A checkpoint carries the batch map verbatim, both directions.** A rollback that forgot a
/// batch's characteristics would silently re-grade the band's whole stock.
///
/// The wipe between capture and restore is the liveness half: without it a store that was never
/// touched would pass on any implementation.
#[test]
fn material_batches_survive_a_checkpoint_round_trip() {
    use core_sim::sim_state::{capture_sim_state, restore_sim_state};

    let mut app = build_test_app();
    core_sim::run_turn(&mut app);

    let band = app
        .world
        .query_filtered::<Entity, (
            bevy::prelude::With<PopulationCohort>,
            bevy::prelude::With<core_sim::BandId>,
        )>()
        .iter(&app.world)
        .next()
        .expect("the shipped opening spawns a band");

    let key = BandKey(vec![3, 0]);
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .stores
        .deposit_material(
            HIDE,
            key.clone(),
            scalar_from_f32(37.5),
            &readings(0.91, 0.12),
        );

    let checkpoint = capture_sim_state(&app.world);

    // Wipe it, and prove it is gone before the restore, or the test proves nothing.
    let drawn = app
        .world
        .get_mut::<PopulationCohort>(band)
        .expect("the band has a cohort")
        .stores
        .take_material(HIDE, TOUGHNESS, scalar_from_f32(1_000.0));
    assert!(!drawn.is_empty(), "there was something to wipe");
    assert_eq!(
        app.world
            .get::<PopulationCohort>(band)
            .expect("cohort")
            .stores
            .material_total(HIDE),
        scalar_zero(),
        "the store is empty before the restore"
    );

    restore_sim_state(&mut app.world, &checkpoint);

    let restored = app
        .world
        .query_filtered::<(Entity, &PopulationCohort), bevy::prelude::With<core_sim::BandId>>()
        .iter(&app.world)
        .find_map(|(_, cohort)| {
            cohort
                .stores
                .material_batches(HIDE)
                .find(|(band_key, _)| *band_key == &key)
                .map(|(_, batch)| batch.clone())
        })
        .expect("the batch comes back with the checkpoint");
    assert_eq!(restored.amount, scalar_from_f32(37.5));
    assert!(
        (restored.characteristics[TOUGHNESS] - 0.91).abs() < 1e-6
            && (restored.characteristics[SUPPLENESS] - 0.12).abs() < 1e-6,
        "the EXACT reading must survive, not just the band: got {:?}",
        restored.characteristics
    );
}

/// **EQUIPMENT BATCHES RIDE THE CHECKPOINT — count, tier, grade and wear.**
///
/// A rollback that forgot how many spears a band held would silently re-stock it, and one that
/// forgot a batch's *grade* would re-grade the band's gear — a fine sled quietly becoming standard.
/// The ledger is cloned whole, so this is free; it is pinned because "free" is a property of the
/// current shape and the wipe below is what makes the assertion mean anything.
#[test]
fn equipment_batches_survive_a_checkpoint_round_trip() {
    use core_sim::sim_state::{capture_sim_state, restore_sim_state};

    let mut app = build_test_app();
    core_sim::run_turn(&mut app);

    let band = app
        .world
        .query_filtered::<Entity, (
            bevy::prelude::With<PopulationCohort>,
            bevy::prelude::With<core_sim::BandId>,
        )>()
        .iter(&app.world)
        .next()
        .expect("the shipped opening spawns a band");

    const SPEARS: &str = "spears";
    const FINE: &str = "fine";
    let equipment = core_sim::EquipmentConfig::builtin();
    let graded = core_sim::BatchGrade {
        id: FINE.to_string(),
        effects: Vec::new(),
    };
    // A spawn stocks a party's worth, so the count this fixture asserts on is that stock plus what
    // the bench added — read rather than written, because the stock is sized off the band's own
    // head count.
    let spawned = app
        .world
        .get::<core_sim::BandEquipment>(band)
        .expect("a spawned band carries a ledger")
        .count_of(SPEARS);
    const MADE: u32 = 4;
    {
        let mut ledger = app
            .world
            .get_mut::<core_sim::BandEquipment>(band)
            .expect("a spawned band carries a ledger");
        ledger.stock(SPEARS, MADE, "flint", Some(graded.clone()));
    }
    let before = app
        .world
        .get::<core_sim::BandEquipment>(band)
        .expect("ledger")
        .clone();
    assert!(spawned > 0, "the spawn really stocked spears");
    assert_eq!(
        before.count_of(SPEARS),
        spawned + MADE,
        "the spawned stock plus the four made"
    );

    let checkpoint = capture_sim_state(&app.world);

    // Wipe it, and prove it is gone before the restore, or the test proves nothing.
    app.world
        .get_mut::<core_sim::BandEquipment>(band)
        .expect("ledger")
        .restore_batches(SPEARS, Vec::new());
    assert_eq!(
        app.world
            .get::<core_sim::BandEquipment>(band)
            .expect("ledger")
            .count_of(SPEARS),
        0,
        "the ledger is empty before the restore"
    );

    restore_sim_state(&mut app.world, &checkpoint);

    let band = app
        .world
        .query_filtered::<Entity, (
            bevy::prelude::With<PopulationCohort>,
            bevy::prelude::With<core_sim::BandId>,
        )>()
        .iter(&app.world)
        .next()
        .expect("the restore re-spawns the band");
    let after = app
        .world
        .get::<core_sim::BandEquipment>(band)
        .expect("the restored band carries a ledger");
    assert_eq!(
        after, &before,
        "every batch comes back verbatim — count, tier, grade and wear"
    );
    assert_eq!(
        after.remaining(SPEARS, &equipment),
        before.remaining(SPEARS, &equipment)
    );
}

/// ⛔ **A SPAWNED BAND OWNS EXACTLY ITS DEFAULT OUTFIT — NOTHING ARRIVES FROM ANYWHERE ELSE.**
///
/// `equipment.json` ships `start_stock_fraction: 0.0` (`.claude/rules/core_sim/equipment.md`) and
/// the per-material `start_stock` that seeded `wood` and `stone` beside the kit is **deleted,
/// mechanism and all**. The one source of opening gear and material is the outfitting window — and
/// since `starting-loadout.md` → "A default is applied, never suggested", the sim itself commits
/// that window's default the moment the band exists, so *"owns nothing"* became *"owns the default
/// and only the default"*.
///
/// **The pairing is the test.** Asserting the band holds *something* passes on a resurrected start
/// stock; asserting it holds *nothing* is now simply false. What is asserted is that every material
/// it holds is one `material_defaults` names, in exactly the defaulted quantity — so a second source
/// reappearing shows up as a material it should not have, or a quantity nothing declared.
///
/// The store half is the one this test exists for: an empty `LocalStore` and a store the capture
/// simply failed to publish look identical from the outside, so it asserts on the **cohort's own**
/// store rather than on a wire row.
#[test]
fn a_spawned_band_owns_exactly_its_default_outfit() {
    let mut app = build_test_app();
    // Idle stock weathers (#1077); this fixture counts the opening outfit, not the weather.
    core_sim::make_weatherproof(&mut app);
    // **The SHIPPED equipment config, put back deliberately.** `build_test_app` installs
    // `for_a_stocked_fixture` so a fixture whose subject is something else gets bands that own gear;
    // this fixture's subject IS the shipped opening, so it says so (`equipment.md` -> "A FIXTURE
    // DECLARES THE STOCK").
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::default());
    // One update, so worldgen has run and its spawns are on the ground.
    app.update();
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let mut query = app.world.query::<(
        &PopulationCohort,
        &core_sim::BandEquipment,
        &core_sim::BandId,
        &ResidentBand,
    )>();
    let (cohort, equipment, band_id, _) = query
        .iter(&app.world)
        .next()
        .expect("the campaign spawns at least one resident band");
    // **The default as the band was outfitted with it** — fitted to the goods its carry leaves its
    // fixed larder, materials cut before kits — which is what the window's accepted rows record.
    let accepted: std::collections::BTreeMap<String, u32> = app
        .world
        .resource::<core_sim::StartingLoadout>()
        .window(*band_id)
        .expect("the band has a window")
        .materials
        .iter()
        .map(|row| (row.material_id.clone(), row.units))
        .collect();
    let defaults = app
        .world
        .resource::<core_sim::ActiveStartProfile>()
        .profile()
        .overrides()
        .archetypes[0]
        .opening_loadout
        .material_defaults
        .clone();
    assert!(
        !defaults.is_empty(),
        "**LIVENESS**: the profile must default SOMETHING, or the store assertion below is the \
         old empty-store claim under a new name"
    );
    assert!(
        equipment.batches().count() > 0,
        "the band holds the kit half of its default outfit - it is applied at creation, not \
         suggested"
    );
    let mut held: Vec<(&str, f32)> = Vec::new();
    for (id, _) in materials.materials() {
        let amount = cohort.stores.material_total(id).to_f32();
        if amount > 0.0 {
            held.push((id, amount));
        }
    }
    for (id, amount) in &held {
        let fitted = accepted.get(*id).copied().unwrap_or_default() as f32;
        let declared = defaults.get(*id).copied().unwrap_or_default() as f32;
        assert_eq!(
            *amount, fitted,
            "'{id}' is held at {amount} against its fitted default of {fitted} - `start_stock` \
             is deleted, so the default outfit is the ONLY way material reaches a spawning band"
        );
        assert!(
            fitted <= declared,
            "and the fit never exceeds the declared default"
        );
    }
    assert_eq!(
        held.len(),
        accepted.values().filter(|units| **units > 0).count(),
        "and every fitted material is held, so the check above is not vacuous: {held:?}"
    );
}

/// ⛔ **EVERY MATERIAL AN IMPROVEMENT EATS MUST HAVE A WAY IN** — a recipe that outputs it, or a
/// place on the opening loadout's pick list.
///
/// A rung declaring a pile of something with **no way in at all** is dead content that reports
/// nothing: the build simply stalls for ever with no fault raised anywhere. The pairing used to be
/// producer-or-`start_stock`; with that mechanism gone, the second arm is the player's opening pick,
/// which is how `wood` (the pen's hurdles) and `stone` (a paved tile) stay reachable until forest
/// foraging and quarrying (issue #583) land their producers.
#[test]
fn every_material_a_rung_eats_is_produced_or_pickable_at_the_start() {
    let mut app = build_test_app();
    app.update();
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let recipes = core_sim::RecipesConfig::builtin();
    let produced: Vec<&str> = recipes
        .recipes()
        .flat_map(|(_, recipe)| recipe.outputs.iter())
        .filter_map(|output| output.material_id())
        .collect();
    let pickable: Vec<String> = core_sim::StartProfiles::builtin()
        .iter()
        .flat_map(|profile| {
            profile.overrides().archetypes[0]
                .opening_loadout
                .pickable_materials
                .clone()
        })
        .collect();
    assert!(
        !pickable.is_empty(),
        "**LIVENESS**: some profile must offer a pick list, or the second arm below is vacuous"
    );
    let mut eaten = 0;
    for rung in &ladder.rungs {
        for (id, _) in rung.build_materials().chain(rung.upkeep_materials()) {
            eaten += 1;
            assert!(
                materials.material(id).is_some(),
                "rung '{}' eats '{id}', which the materials table does not carry",
                rung.wire_key()
            );
            assert!(
                produced.contains(&id) || pickable.iter().any(|pick| pick == id),
                "rung '{}' eats '{id}', which no recipe makes and no opening loadout offers - the \
                 rung's builds would stall for ever with nothing reporting why",
                rung.wire_key()
            );
        }
    }
    assert!(
        eaten > 0,
        "**LIVENESS**: some rung must declare a material pile, or the loop above asserts nothing"
    );
}
