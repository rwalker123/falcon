//! Shared world harness for The Telling's integration tests (`telling.rs`, `telling_fork.rs`).
//!
//! One real earthlike world on a pinned seed, driven a turn at a time through the same systems the
//! turn pipeline runs, so both suites exercise the engine rather than a mock.

// Justified per `.github/copilot-instructions.md`: this module is compiled WHOLE into each of the
// three Telling test binaries (`telling.rs`, `telling_fork.rs`, `telling_memory.rs`), and each uses
// only the subset of helpers its suite needs — so "dead" here is structural, not an unused-code
// defect. Splitting the harness to satisfy the lint would fragment one deliberately shared world
// fixture into three drifting ones. Same idiom and rationale as
// `integration_tests/tests/biome_speckle.rs`.
#![allow(dead_code)]

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::MinimalPlugins;
use core_sim::shipped;

use core_sim::{
    scalar_one, scalar_zero, sedentarization_tick, spawn_initial_herds, spawn_initial_world,
    telling_tick, BeatCatalogHandle, BeatConfigHandle, BeatLedger, CommandEventEntry,
    CommandEventKind, CommandEventLog, CultureManager, DiscoveredSites, DiscoveryProgressLedger,
    FactionId, FactionInventory, FactionRegistry, FaunaConfigHandle, ForageRegistry, GenerationId,
    GenerationRegistry, HerdDensityMap, HerdRegistry, HerdTelemetry, LocalStore, MapPresets,
    MapPresetsHandle, MoraleCause, PopulationCohort, ResidentBand, Scalar,
    SedentarizationConfigHandle, SedentarizationScore, SimulationConfig, SimulationTick,
    SitesConfigHandle, SnapshotOverlaysConfig, SnapshotOverlaysConfigHandle, StartLocation,
    StartProfileKnowledgeTags, StartProfileKnowledgeTagsHandle,
};

/// Pinned so selection (seeded from `map_seed`) is reproducible run to run.
const MAP_SEED: u64 = 119_304_647;

pub fn spawn_world() -> App {
    let mut app = App::new();
    app.add_plugins(MinimalPlugins);

    let mut config = SimulationConfig::builtin();
    config.map_preset_id = "earthlike".to_string();
    config.map_seed = MAP_SEED;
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

    app.world.insert_resource(HerdRegistry::default());
    app.world.insert_resource(HerdTelemetry::default());
    app.world.insert_resource(HerdDensityMap::default());
    app.world.insert_resource(FaunaConfigHandle::default());
    // The ladder the herd nouns read — `nouns::most_domesticated_species` ranks a herd by the
    // fraction of its **own** branch it has climbed, and a branch's rung prices are the ladder's.
    app.world
        .insert_resource(core_sim::LadderConfigHandle::default());
    app.world.insert_resource(CommandEventLog::default());
    app.world.insert_resource(SedentarizationScore::default());
    app.world
        .insert_resource(core_sim::BeliefRegistry::default());
    app.world
        .insert_resource(SedentarizationConfigHandle::default());
    app.world.insert_resource(ForageRegistry::default());
    app.world.run_system_once(spawn_initial_herds);

    // The Telling's own resources.
    app.world.insert_resource(FactionRegistry::default());
    app.world.insert_resource(SitesConfigHandle::default());
    app.world.insert_resource(DiscoveredSites::default());
    app.world
        .insert_resource(core_sim::GatheringLedger::default());
    app.world
        .insert_resource(core_sim::TribeRegistry::default());
    app.world
        .insert_resource(core_sim::SettlementStages::default());
    // The city layer `advance_settlements` reads: the registry and the link test's world.
    app.world.insert_resource(core_sim::CityRegistry::default());
    app.world
        .insert_resource(core_sim::ConnectionLedger::default());
    app.world
        .insert_resource(core_sim::routes::RoadRegistry::default());
    app.world
        .insert_resource(core_sim::SupplyNetworkConfigHandle::default());
    app.world
        .insert_resource(core_sim::travel::TravelGrounds::default());
    app.world
        .insert_resource(core_sim::MovementConfigHandle::default());
    app.world
        .insert_resource(core_sim::SettlementStageConfigHandle::default());
    app.world
        .insert_resource(core_sim::DemographicsConfigHandle::default());
    app.world.insert_resource(BeatConfigHandle::default());
    app.world.insert_resource(BeatCatalogHandle::default());
    app.world.insert_resource(BeatLedger::default());
    app
}

/// Spawn a resident band of `size` people standing on a real map tile (so
/// `biome.current_dominant` resolves).
pub fn spawn_band(app: &mut App, faction: FactionId, size: u32) {
    let band_id = app
        .world
        .resource_mut::<core_sim::BandIdAllocator>()
        .allocate();
    let tile = app
        .world
        .query::<(bevy::prelude::Entity, &core_sim::Tile)>()
        .iter(&app.world)
        .next()
        .map(|(entity, _)| entity)
        .expect("worldgen produced tiles");
    app.world.spawn((
        PopulationCohort {
            home: tile,
            current_tile: tile,
            size,
            children: scalar_zero(),
            working: scalar_zero(),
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
        // Every band carries a durable id (see `BandId`); a cohort without one is invisible to the
        // band queries that require it, which is how this helper's omission surfaced.
        band_id,
        ResidentBand,
    ));
}

pub fn set_surplus(app: &mut App, faction: FactionId, amount: u32) {
    let mut query = app.world.query::<&mut PopulationCohort>();
    for mut cohort in query.iter_mut(&mut app.world) {
        if cohort.faction == faction {
            cohort.stores.reset_food("dry", Scalar::from_u32(amount));
        }
    }
}

/// Tame `count` herds by running the **real** accrual to completion.
///
/// `claim_domestication` was retired on main: it snapped progress to `1.0` unconditionally and so
/// could fabricate a domesticated `wild`-ceiling species. `accrue_domestication` self-guards on
/// `can_domesticate()`, so the herds must be **filtered** first — taking the first `count`
/// blindly would silently skip every deer/mammoth and leave the fixture short, which here would
/// quietly under-drive the sedentarization score the fork beat rides on. Mirrors the same helper
/// in `core_sim/tests/sedentarization.rs`.
pub fn domesticate(app: &mut App, faction: FactionId, count: usize) {
    let mut registry = app.world.resource_mut::<HerdRegistry>();
    let tameable = registry
        .herds
        .iter_mut()
        .filter(|herd| herd.can_domesticate(shipped::ladder()))
        .take(count);
    for herd in tameable {
        herd.tame_outright(faction, &core_sim::LadderConfig::builtin());
    }
}

/// Advance one full turn: sedentarization then The Telling, then bump the tick (the real
/// pipeline's `advance_tick` lives in the Snapshot stage, after Telling).
pub fn run_turn(app: &mut App) {
    // Mirrors the schedule: recorded fork answers land at the start of resolution (Influence),
    // ahead of the Telling stage's expiry valve.
    app.world.run_system_once(core_sim::resolve_answered_forks);
    app.world.run_system_once(sedentarization_tick);
    app.world.run_system_once(telling_tick);
    app.world.resource_mut::<SimulationTick>().0 += 1;
}

/// Total people across the faction's resident bands — what `band.count` samples. Worldgen
/// already seeds the start profile's bands, so this is never just the one the test spawns.
pub fn resident_people(app: &mut App, faction: FactionId) -> u64 {
    let mut query = app
        .world
        .query_filtered::<&PopulationCohort, bevy::prelude::With<ResidentBand>>();
    query
        .iter(&app.world)
        .filter(|c| c.faction == faction)
        .map(|c| c.size as u64)
        .sum()
}

pub fn beats(app: &App) -> Vec<CommandEventEntry> {
    events_of(app, CommandEventKind::NarrativeBeat)
}

/// The fork-resolution feed lines (a player answer, or the expiry valve's auto-defer).
pub fn fork_events(app: &App) -> Vec<CommandEventEntry> {
    events_of(app, CommandEventKind::NarrativeFork)
}

fn events_of(app: &App, kind: CommandEventKind) -> Vec<CommandEventEntry> {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == kind)
        .cloned()
        .collect()
}

/// Release every herd the faction tamed, so the sedentarization score can fall again.
pub fn undomesticate_all(app: &mut App) {
    let mut registry = app.world.resource_mut::<HerdRegistry>();
    for herd in registry.herds.iter_mut() {
        herd.set_ladder_position(0.0, &core_sim::LadderConfig::builtin());
        herd.owner = None;
    }
}

/// Drive sedentarization up past the soft threshold (40), the trigger the shipped fork rides.
pub fn drive_sedentarization_past_the_soft_threshold(app: &mut App, faction: FactionId) {
    // A few quiet turns first, so the score has a stored sub-threshold `prev` to cross from.
    for _ in 0..3 {
        run_turn(app);
    }
    assert!(
        app.world.resource::<SedentarizationScore>().score(faction) < 40.0,
        "the score must start below the threshold for a rising crossing to exist"
    );
    domesticate(app, faction, 3);
    for _ in 0..20 {
        set_surplus(app, faction, 300);
        run_turn(app);
    }
    let score = app.world.resource::<SedentarizationScore>().score(faction);
    assert!(
        score >= 40.0,
        "the score should have crossed 40, got {score}"
    );
}

/// **Stop driving settlement.** The larders are not replenished, so the sedentarization score falls
/// back off the peak `drive_sedentarization_past_the_soft_threshold` leaves it at (~80 → ~50 within
/// a handful of turns, then stable). The herds stay tamed — this is a people that stopped *pushing*
/// deeper into settlement, not one that renounced it.
///
/// The counterpart the identity beats need: `stance.roam_settle` is
/// `score/50 - 1 + declared_offset`, so a people that declared the trail (offset −0.4) only *reads*
/// as still walking it while the score is under 70. Without this, every post-fork scenario is a
/// settling one and `identity.trail_endures` can never honestly fire.
pub fn let_settlement_lapse(app: &mut App, faction: FactionId, turns: u32) {
    for _ in 0..turns {
        set_surplus(app, faction, 0);
        run_turn(app);
    }
}

/// **Keep driving settlement**, at the same intensity that carried the score across the threshold —
/// a people that said one thing and went on doing another.
pub fn keep_driving_settlement(app: &mut App, faction: FactionId, turns: u32) {
    for _ in 0..turns {
        set_surplus(app, faction, 300);
        run_turn(app);
    }
}

/// The faction's **effective** `roam_settle` stance, as the last `telling_tick` computed it —
/// accreted drift plus whatever the player declared at the fork.
pub fn roam_settle_stance(app: &App, faction: FactionId) -> f32 {
    app.world
        .resource::<core_sim::BeatLedger>()
        .effective_stance_for(faction)
        .and_then(|axes| axes.get("roam_settle").copied())
        .expect("a turn has run, so the stance is computed")
}
