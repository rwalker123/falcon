use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::MinimalPlugins;

use core_sim::{
    advance_herds, advance_labor_allocation, scalar_from_f32, scalar_one, scalar_zero,
    spawn_initial_herds, spawn_initial_world, CommandEventLog, CultureManager,
    DiscoveryProgressLedger, FactionId, FactionInventory, FaunaConfigHandle, ForageRegistry,
    GenerationId, HerdDensityMap, HerdRegistry, HerdTelemetry, LaborAllocation, LaborAssignment,
    LaborConfigHandle, LaborTarget, LadderConfigHandle, LocalStore, MapPresets, MapPresetsHandle,
    MoraleCause, PopulationCohort, SimulationConfig, SimulationTick, SnapshotOverlaysConfig,
    SnapshotOverlaysConfigHandle, SourcePriority, StartLocation, StartProfileKnowledgeTags,
    StartProfileKnowledgeTagsHandle, StartingUnit, TileRegistry, WellbeingConfigHandle, FOOD,
};

/// Whole-worker head-count assigned to the hunt — large enough that the per-worker biomass cap
/// never binds, so the take is set by the policy ceiling.
const HUNT_WORKERS: u32 = 5000;

/// Build a land-rich world with herds spawned (mirrors `fauna_spawn.rs` setup).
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
        .insert_resource(core_sim::GenerationRegistry::with_seed(42, 8));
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
    app.world
        .insert_resource(core_sim::MaterialsConfigHandle::default());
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

/// A band adjacent to a herd hunts it: biomass drops and provisions accrue to its larder.
#[test]
fn hunt_assignment_takes_biomass_and_yields() {
    let mut app = spawn_world();

    // Pick a short-range game herd and note its id / tile / biomass.
    let (herd_id, herd_pos, biomass_before) = {
        let registry = app.world.resource::<HerdRegistry>();
        let herd = registry
            .herds
            .iter()
            .find(|h| h.id.starts_with("game_"))
            .expect("expected short-range game to spawn");
        (herd.id.clone(), herd.position(), herd.biomass)
    };

    let tile_entity = app
        .world
        .resource::<TileRegistry>()
        .index(herd_pos.x, herd_pos.y)
        .expect("herd tile should resolve");

    // Spawn a band standing on the herd's tile with an Eradicate Hunt assignment.
    let faction = FactionId(0);
    let band = app
        .world
        .spawn((
            PopulationCohort {
                home: tile_entity,
                current_tile: tile_entity,
                size: 30,
                children: scalar_zero(),
                working: scalar_from_f32(HUNT_WORKERS as f32),
                elders: scalar_zero(),
                stores: LocalStore::new(),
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
            },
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
                        floor: 0.0,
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

    // Herd biomass dropped by the take.
    let biomass_after = app
        .world
        .resource::<HerdRegistry>()
        .find(&herd_id)
        .map(|h| h.biomass)
        .expect("herd should still exist after a single hunt");
    assert!(
        biomass_after < biomass_before,
        "expected biomass to drop (before {biomass_before}, after {biomass_after})"
    );

    // Provisions accrued to the hunting band's local larder (food is band-local now).
    let food_store = app
        .world
        .get::<PopulationCohort>(band)
        .map(|c| c.stores.get(FOOD).to_f32())
        .unwrap_or(0.0);
    assert!(
        food_store > 0.0,
        "expected provisions in the band larder from the hunt, got {food_store}"
    );

    // The Hunt assignment persists (the band keeps hunting while in range).
    let still_hunting = app
        .world
        .get::<LaborAllocation>(band)
        .map(|a| {
            a.assignments
                .iter()
                .any(|x| matches!(x.target, LaborTarget::Hunt { .. }))
        })
        .unwrap_or(false);
    assert!(
        still_hunting,
        "Hunt assignment should persist while in range"
    );
}

/// Biomass regrows toward the carrying cap each turn; a group at zero despawns.
#[test]
fn biomass_regrows_and_extinct_group_despawns() {
    let mut app = spawn_world();

    // Choose two herds: one to draw down (regrowth), one to zero out (extinction).
    // Count only NON-predator herds: a freshly-spawned wolf pack (`pred_`) with no prey in its
    // sensing disk gets `K_pred → 0` and despawns on this same `advance_herds` turn (Predators
    // Phase 1a — idea 6), which is legitimate churn this herbivore-extinction test must ignore.
    let (regrow_id, extinct_id, count_before) = {
        let registry = app.world.resource::<HerdRegistry>();
        assert!(registry.herds.len() >= 2, "need at least two herds");
        (
            registry.herds[0].id.clone(),
            registry.herds[1].id.clone(),
            registry
                .herds
                .iter()
                .filter(|h| !h.id.starts_with("pred_"))
                .count(),
        )
    };

    let low_biomass = {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let cap = registry.herds[0].carrying_capacity;
        let low = (cap * 0.5).max(1.0);
        registry.herds[0].biomass = low;
        registry.herds[1].biomass = 0.0;
        low
    };

    app.world.run_system_once(advance_herds);

    let registry = app.world.resource::<HerdRegistry>();
    let regrown = registry
        .find(&regrow_id)
        .map(|h| h.biomass)
        .expect("regrowing herd should still exist");
    assert!(
        regrown > low_biomass,
        "expected biomass to regrow above {low_biomass}, got {regrown}"
    );
    assert!(
        registry.find(&extinct_id).is_none(),
        "expected the zero-biomass group to despawn (local extinction)"
    );
    assert_eq!(
        registry
            .herds
            .iter()
            .filter(|h| !h.id.starts_with("pred_"))
            .count(),
        count_before - 1,
        "exactly one non-predator herd should have gone extinct"
    );
}
