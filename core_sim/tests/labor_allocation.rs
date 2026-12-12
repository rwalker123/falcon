//! Early-Game Labor slice 3a: per-worker Forage/Hunt yields, the leashed-follow lapse, and the
//! Σ-workers ≤ working-age invariant.

/// **The shipped EQUIPPED haul rate** — what a kitted band drags, off the sled's own tier.
/// `labor_config`'s `hunt.per_worker_biomass_capacity` is the *bare-handed* baseline since quality
/// tiers landed, so a fixture that wants "an ordinary band" asks the item table.
fn equipped_haul_rate() -> f32 {
    core_sim::EquipmentConfig::builtin().equipped_reference(
        core_sim::EquipmentStat::HuntCarry,
        core_sim::LaborConfig::builtin()
            .hunt
            .per_worker_biomass_capacity,
    )
}

/// **A per-worker haul so small a whole crew cannot out-take a herd's regrowth** — the fixture value
/// for "the worker cap binds below the ecology", named because it has to be installed in *two*
/// places at once (the baseline and the sled's tier) and a bare literal in each is how they drift.
const TINY_PER_WORKER_HAUL: f32 = 0.05;

/// The shipped item table with the sled's tier re-tuned to `rate`. Round-tripped through JSON
/// because `EquipmentConfig` is `Serialize` + `Deserialize`, so this cannot fall out of step with
/// the shape of the file the way a hand-built fixture would.
fn equipment_with_hunt_carry(rate: f32) -> Arc<core_sim::EquipmentConfig> {
    let mut json = serde_json::to_value(&*core_sim::EquipmentConfig::builtin())
        .expect("the shipped item table serializes");
    json["items"]["sled"]["tiers"][0]["effects"][0]["equipped"] = serde_json::json!(rate);
    Arc::new(
        core_sim::EquipmentConfig::from_json_str(&json.to_string())
            .expect("a re-tuned haul rate is still a valid item table"),
    )
}

use core_sim::shipped;
use std::sync::Arc;

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::MinimalPlugins;

use core_sim::TakeSelection;
use core_sim::{
    advance_herds, advance_labor_allocation, available_workers, scalar_from_f32, scalar_one,
    scalar_zero, spawn_initial_forage, spawn_initial_herds, spawn_initial_world, CommandEventLog,
    CultureManager, DiscoveryProgressLedger, FactionId, FactionInventory, FaunaConfigHandle,
    FoodModuleTag, ForageRegistry, GenerationId, GenerationRegistry, HerdDensityMap, HerdRegistry,
    HerdTelemetry, LaborAllocation, LaborAssignment, LaborConfig, LaborConfigHandle, LaborTarget,
    LadderConfigHandle, LocalStore, MapPresets, MapPresetsHandle, MoraleCause, PopulationCohort,
    ShedFacts, SimulationConfig, SimulationTick, SnapshotOverlaysConfig,
    SnapshotOverlaysConfigHandle, SourcePriority, StartLocation, StartProfileKnowledgeTags,
    StartProfileKnowledgeTagsHandle, Tile, TileRegistry, WellbeingConfigHandle, FOOD,
};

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
    app.world.insert_resource(ForageRegistry::default());
    app.world.insert_resource(FaunaConfigHandle::default());
    // **This harness is a deterministic pin, so the retreat stage is held at its identity.**
    // Slice 7 authored a non-zero `combat.wariness` across the roster
    // (`docs/plan_hunt_through_combat.md` §3.1); `FaunaConfig::without_retreat` carries the whole
    // reasoning for why the pre-existing suite neutralises it rather than re-baselining.
    app.world
        .resource_mut::<FaunaConfigHandle>()
        .hold_wariness_at_zero();
    app.world
        .insert_resource(core_sim::LaborConfigHandle::default());
    app.world
        .insert_resource(core_sim::SupplyNetworkConfigHandle::default());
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
    // Seed depletable forage patches on every food-module tile (§0-ii).
    app.world.run_system_once(spawn_initial_forage);
    app
}

/// Spawn a content band (morale 1 → output multiplier 1.0) on `tile` with `working` whole workers
/// and the given labor allocation.
fn spawn_band(
    app: &mut App,
    tile: bevy::prelude::Entity,
    working: u32,
    allocation: LaborAllocation,
) -> bevy::prelude::Entity {
    app.world
        .spawn((
            PopulationCohort {
                home: tile,
                current_tile: tile,
                size: 30,
                children: scalar_zero(),
                working: scalar_from_f32(working as f32),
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
                faction: FactionId(0),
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
                wounds: Default::default(),
                last_leadership: Default::default(),
            },
            allocation,
        ))
        .id()
}

/// **A stocked larder to measure a credit against** — the home band opens with it, so food its
/// party lands shows up as a rise above a stated figure rather than above zero. Nothing about a
/// posting depends on it: a party is fed by its band's ordinary consumption.
const A_DEEP_LARDER: f32 = 500.0;

/// Put food in a band's larder.
fn stock_the_larder(app: &mut App, band: bevy::prelude::Entity, food: f32) {
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("the band keeps its cohort")
        .stores
        .add_food("dry", scalar_from_f32(food));
}

/// ⛔ **THE LOCAL IDENTITY — the single most valuable assertion in the work-party slice.**
///
/// Far work only *falls out of* the one model instead of sitting beside it while the zero-distance
/// case is completely untouched. So a source the band's own hands reach must take **no party**, walk
/// **nothing** home and land its whole take in the larder on the turn it was taken — which is exactly
/// what posting no party inside `band_work_range` buys.
///
/// It is asserted as an equality between the row's published `actual` and the larder the turn
/// credited, in fixed point, because that is the one place a silent haircut anywhere in the party
/// path would show up.
#[test]
fn a_local_row_takes_no_party_and_its_whole_take_reaches_the_larder() {
    let mut app = spawn_world();
    let (patch_pos, patch_tile) = food_tile(&mut app);
    let band = spawn_band(&mut app, patch_tile, 10, forage_alloc(patch_pos, 3));

    app.world.run_system_once(advance_labor_allocation);

    let allocation = app
        .world
        .get::<LaborAllocation>(band)
        .expect("the band keeps its allocation");
    assert!(
        allocation.assignments[0].party.is_none(),
        "a source inside band_work_range posts no party at all"
    );
    let actual = allocation.last_yields[0].actual;
    assert!(
        actual > 0.0,
        "liveness: the fixture patch has to pay something for the identity to mean anything"
    );
    let larder = app
        .world
        .get::<PopulationCohort>(band)
        .expect("the band keeps its cohort")
        .stores
        .get(FOOD);
    assert_eq!(
        larder,
        scalar_from_f32(actual),
        "every unit the row reports must reach the larder the same turn: no upkeep, no walk, \
         no pack in transit"
    );
}

/// ⛔ **THE TAKE FLOWS HOME, ALWAYS — never to whichever band the party is standing beside.**
///
/// This is the asymmetry the whole slice turns on: a party is an **extension of its home band**,
/// not a peer node in the supply network. Making it a peer would hand the take to the nearest
/// camp, which is the bug this test exists to prevent. Feeding is the other direction and is the
/// component's business; the cargo is not.
///
/// Both bands are of one faction and both open **empty**, so a credit landing in the wrong larder
/// cannot be mistaken for something either band grew. `balance_supply_networks` is deliberately not
/// run: what is pinned here is where the take is *credited*, before any pooling gets a say.
#[test]
fn a_partys_take_is_credited_to_its_home_band_not_to_the_band_beside_it() {
    let mut app = spawn_world();
    let (patch_pos, patch_tile) = food_tile(&mut app);
    let grid = app.world.resource::<SimulationConfig>().grid_size;
    let far_x = if patch_pos.x + 5 < grid.x {
        patch_pos.x + 5
    } else {
        patch_pos.x.saturating_sub(5)
    };
    let far_tile = app
        .world
        .resource::<TileRegistry>()
        .index(far_x, patch_pos.y)
        .expect("far tile resolves");
    let home = spawn_band(&mut app, far_tile, 10, forage_alloc(patch_pos, 3));
    stock_the_larder(&mut app, home, A_DEEP_LARDER);
    // The neighbour: same faction, standing on the very patch the party is working, staffing
    // nothing of its own.
    let neighbour = spawn_band(&mut app, patch_tile, 10, LaborAllocation::default());

    // Long enough for the party to walk out, fill a pack and walk it home.
    for _ in 0..A_FEW_TURNS_OF_WALKING {
        app.world.run_system_once(advance_labor_allocation);
    }

    let home_larder = app
        .world
        .get::<PopulationCohort>(home)
        .expect("the home band keeps its cohort")
        .stores
        .get(FOOD)
        .to_f32();
    let neighbour_larder = app
        .world
        .get::<PopulationCohort>(neighbour)
        .expect("the neighbour keeps its cohort")
        .stores
        .get(FOOD)
        .to_f32();
    assert!(
        home_larder > A_DEEP_LARDER,
        "the party's take must reach the band that spent the workers ({home_larder} vs the \
         {A_DEEP_LARDER} it opened with)"
    );
    assert_eq!(
        neighbour_larder, 0.0,
        "⛔ a party standing next to another of your bands does NOT hand its take to that band"
    );
}

/// Enough turns for a party five tiles out to walk out, fill a pack and walk it home, at the shipped
/// `band_move_tiles_per_turn` — now that the whole take walks, nothing reaches the larder before a
/// pack does. A bound, not a prediction.
const A_FEW_TURNS_OF_WALKING: usize = 40;

fn forage_alloc(tile: UVec2, workers: u32) -> LaborAllocation {
    forage_alloc_policy(tile, workers, 0.5)
}

fn forage_alloc_policy(tile: UVec2, workers: u32, policy: f32) -> LaborAllocation {
    LaborAllocation {
        assignments: vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(workers),
            staffing: Default::default(),
            target: LaborTarget::Forage {
                tile,
                floor: policy,
                species: None,
                take_species: TakeSelection::EVERYTHING,
            },
            workers,
            kit: None,
            priority: SourcePriority::default(),
        }],
        ..Default::default()
    }
}

/// Find a food-module tile that actually carries a **patch**: its position + entity. A food-module
/// tile on a biome with no human-edible stock at all (`forage.capacity_by_biome` = 0 — a glacier, a
/// salt pan) is deliberately seeded no patch, so "has a `FoodModuleTag`" is no longer the same
/// question as "is a forage source".
fn food_tile(app: &mut App) -> (UVec2, bevy::prelude::Entity) {
    let pos = {
        let seeded: Vec<UVec2> = app
            .world
            .resource::<ForageRegistry>()
            .patches
            .keys()
            .copied()
            .collect();
        let mut q = app.world.query::<(&FoodModuleTag, &Tile)>();
        q.iter(&app.world)
            .map(|(_, tile)| tile.position)
            .find(|pos| seeded.contains(pos))
            .expect("expected at least one food-module tile carrying a forage patch")
    };
    // Wild gathering is site-bound: the staged tile is a gathering site, so its crew takes something.
    core_sim::mark_gathering_site(&mut app.world, pos);
    let entity = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("food tile resolves");
    (pos, entity)
}

/// The **shipped** labor config with a few levers bent for a scenario. The per-biome forage capacity
/// table (`forage.capacity_by_biome`) is validated as *total* over the 37 biomes, so a test can no
/// longer hand-write a partial `{"forage": {...}}` JSON — it starts from the builtin and overrides.
fn tuned_labor_config(mutate: impl FnOnce(&mut LaborConfig)) -> Arc<LaborConfig> {
    let mut config = (*LaborConfig::builtin()).clone();
    mutate(&mut config);
    Arc::new(config)
}

fn larder(app: &App, band: bevy::prelude::Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .map(|c| c.stores.get(FOOD).to_f32())
        .unwrap_or(0.0)
}

/// (a) Forage now draws a **depletable** patch down (§0-ii): a Sustain gather on a below-cap patch
/// yields the regrowth skim (> 0) and reduces the patch's biomass.
#[test]
fn forage_draws_down_depletable_patch() {
    let mut app = spawn_world();
    let (pos, tile) = food_tile(&mut app);
    // Seed the patch above Sustain's escapement floor so the gather has standing stock to take.
    let (cap, before) = {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let patch = registry.patch_mut(pos).expect("patch on the food tile");
        // **Above Sustain's escapement floor** (`K/2`): at the floor exactly there is nothing
        // standing above it and the gather is honestly `0` (`docs/plan_harvest_floor.md` §1).
        patch.biomass = patch.carrying_capacity * STOCKED_STANDING_CROP;
        (patch.carrying_capacity, patch.biomass)
    };
    let band = spawn_band(&mut app, tile, 10, forage_alloc(pos, 5));

    app.world.run_system_once(advance_labor_allocation);

    let food = larder(&app, band);
    assert!(
        food > 0.0,
        "a Sustain gather yields the regrowth skim, got {food}"
    );
    let after = app
        .world
        .resource::<ForageRegistry>()
        .patch(pos)
        .expect("patch present")
        .biomass;
    assert!(
        after < before,
        "forage must draw the patch down: {before} -> {after}"
    );
    assert!(
        (0.0..=cap).contains(&after),
        "biomass stays in [0, cap]: {after}"
    );
}

/// (b) A Sustain hunt whose per-worker cap is below the herd's regrowth leaves the herd growing.
#[test]
fn sustain_hunt_below_regrowth_lets_herd_grow() {
    let mut app = spawn_world();
    // Tiny per-worker biomass cap so `worker_cap < net regrowth` at any sane worker count.
    //
    // **Both homes of the haul rate have to move, not just `labor_config`'s.** Since quality tiers
    // landed, `hunt.per_worker_biomass_capacity` is only the *bare-handed* baseline: a band that
    // owns a sled hauls at the sled tier's own `hunt_carry`, so lowering the config key alone would
    // leave this fixture hunting at the shipped 40 and the test asserting nothing.
    app.world
        .insert_resource(LaborConfigHandle::new(tuned_labor_config(|config| {
            config.hunt.per_worker_biomass_capacity = TINY_PER_WORKER_HAUL;
        })));
    app.world
        .insert_resource(core_sim::SupplyNetworkConfigHandle::default());
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::new(
            equipment_with_hunt_carry(TINY_PER_WORKER_HAUL),
        ));

    // A stationary herd at half its cap → clear positive regrowth.
    let (id, start) = {
        let id = {
            let registry = app.world.resource::<HerdRegistry>();
            registry
                .herds
                .iter()
                .find(|h| h.id.starts_with("game_") && h.route_length() == 1)
                .or_else(|| registry.herds.iter().find(|h| h.id.starts_with("game_")))
                .map(|h| h.id.clone())
                .expect("expected short-range game")
        };
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
        herd.biomass = (herd.carrying_capacity * 0.5).max(1.0);
        (id, herd.biomass)
    };
    let pos = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .unwrap()
        .position();
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("herd tile resolves");
    spawn_band(
        &mut app,
        tile,
        10,
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(1),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: id.clone(),
                    floor: 0.5,
                    move_with_herd: false,
                },
                workers: 1,
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
    );

    for _ in 0..8 {
        app.world.run_system_once(advance_herds);
        app.world.run_system_once(advance_labor_allocation);
    }

    let after = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .map(|h| h.biomass)
        .expect("under-hunted herd survives");
    assert!(
        after > start,
        "under-hunting (worker_cap < regrowth) should let the herd grow: {start} -> {after}"
    );
}

/// **The slack the whole-animal wobble bound allows.** Its two sides are the same quantum reached by
/// different arithmetic — one a difference of two horizon-length averages, the other a single
/// division — so they agree to a few `f32` ULPs rather than bit-for-bit. A thousandth is orders of
/// magnitude below the gap any real regression opens: the biomass sawtooth this guard exists to
/// exclude is the full kill spike, ~40× wider.
const PULSE_WOBBLE_SLACK: f32 = 1.001;

/// **The lumpy `actual` pulses; the forward-projected `realized` reads FLAT.** A whole-animal Sustain
/// hunt on a slow breeder (MSY ≪ `body_mass`) pays nothing for several turns then a whole animal at
/// once — so `actual` swings 0 → spike → 0 — while `realized` (the average food/turn projected over the
/// next N turns, rate-based) holds essentially flat at ≈ MSY every turn, never reaching the spike, and
/// averages to the same long-run mean. This is the regression guard for the whole fix: the headline
/// "Food /turn" is a steady number instead of the jumpy `actual`, and it does NOT sawtooth with the
/// biomass (the instantaneous-rate bug this replaced).
#[test]
fn a_hunt_actual_pulses_while_realized_holds_the_steady_average() {
    let mut app = spawn_world();
    // A stationary game herd (route_len 1 → stays put across the run, so the hunt never lapses).
    let id = {
        let registry = app.world.resource::<HerdRegistry>();
        registry
            .herds
            .iter()
            .find(|h| h.id.starts_with("game_") && h.route_length() == 1)
            .or_else(|| registry.herds.iter().find(|h| h.id.starts_with("game_")))
            .map(|h| h.id.clone())
            .expect("expected short-range game")
    };
    // Force a SLOW-BREEDER profile so the take pulses: MSY = r·K/4 = 10, body_mass = 30 (3× MSY), so a
    // Sustain hunt kills one body every ~3 turns and waits between. Sustain holds the herd near K/2.
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
        herd.carrying_capacity = 200.0;
        herd.regrowth_rate = 0.2;
        herd.body_mass = 30.0;
        herd.biomass = herd.carrying_capacity * 0.5; // K/2 — Sustain's operating point.
        herd.biomass_before_regrowth = herd.biomass;
        herd.hunt_credit = 0.0;
    }
    let pos = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .unwrap()
        .position();
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("herd tile resolves");
    // 2 hunters × 40 per-worker = 80 biomass throughput > body_mass, so a killed body is carried whole
    // (no waste) and `realized` is never worker-bound — it reads the policy ceiling.
    let band = spawn_band(
        &mut app,
        tile,
        10,
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(2),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: id.clone(),
                    floor: 0.5,
                    move_with_herd: false,
                },
                workers: 2,
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
    );

    // Warm up past the first bank fill, then sample enough turns to contain many pulses.
    const WARMUP: usize = 8;
    const SAMPLES: usize = 60;
    let mut actual = Vec::with_capacity(SAMPLES);
    let mut realized = Vec::with_capacity(SAMPLES);
    for turn in 0..(WARMUP + SAMPLES) {
        app.world.run_system_once(advance_herds);
        app.world.run_system_once(advance_labor_allocation);
        if turn >= WARMUP {
            let row = app.world.get::<LaborAllocation>(band).unwrap().last_yields[0].clone();
            actual.push(row.actual);
            realized.push(row.realized);
        }
    }

    // `actual` PULSES — it is 0 on wait turns and > 0 on kill turns.
    assert!(
        actual.contains(&0.0),
        "a slow-breeder hunt must wait (actual == 0) on some turns: {actual:?}"
    );
    assert!(
        actual.iter().any(|&a| a > 0.0),
        "a slow-breeder hunt must kill (actual > 0) on some turns: {actual:?}"
    );

    let realized_mean: f32 = realized.iter().sum::<f32>() / realized.len() as f32;
    let actual_mean: f32 = actual.iter().sum::<f32>() / actual.len() as f32;
    let actual_max = actual.iter().cloned().fold(0.0_f32, f32::max);
    let realized_max = realized.iter().cloned().fold(0.0_f32, f32::max);
    assert!(
        realized_mean > 0.0,
        "realized must be positive: {realized:?}"
    );

    // The pulse really is spiky — a kill turn spikes well above the steady rate.
    assert!(
        actual_max > 2.0 * realized_mean,
        "a kill turn must spike above the steady rate (max {actual_max}, steady {realized_mean})"
    );

    // `realized` is FLAT — a settled Sustain herd sits above K/2, where the projected policy rate is
    // MSY every simulated turn regardless of the biomass sawtooth, so the headline barely moves. It
    // never reaches the kill spike, and its turn-to-turn change is bounded by the **one wobble a
    // whole-animal projection cannot avoid**: as the herd's pulse phase shifts under the window, the
    // horizon catches one more or one fewer body, moving the average by exactly *one animal spread
    // over the window*. On this fixture a kill turn lands exactly one body (the crew out-carries a
    // body and the room above `K/2` never holds two), so `actual_max` **is** one animal's provisions
    // and the quantum can be read straight off the sawtooth this guard exists to exclude — which is
    // ~40× wider. Stating the bound as the quantum rather than as a fraction of the mean says what
    // the wobble IS, and does not have to be re-tuned when the fixture's herd changes.
    let realized_horizon = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .yield_average_horizon_turns as f32;
    let pulse_wobble = actual_max / realized_horizon;
    let max_delta_realized = realized
        .windows(2)
        .map(|w| (w[1] - w[0]).abs())
        .fold(0.0_f32, f32::max);
    assert!(
        max_delta_realized <= pulse_wobble * PULSE_WOBBLE_SLACK,
        "realized must read flat turn-to-turn — at most one animal per window \
         ({pulse_wobble}) — but moved by {max_delta_realized} (steady {realized_mean}): \
         {realized:?}"
    );
    assert!(
        realized_max < 0.7 * actual_max,
        "the steady average must never reach the kill spike (realized max {realized_max}, \
         actual max {actual_max})"
    );

    // The long-run mean of the lumpy `actual` ≈ the (flat) `realized` — the projection is unbiased.
    assert!(
        (actual_mean - realized_mean).abs() < 0.15 * realized_mean,
        "the long-run mean of actual ({actual_mean}) must ≈ realized ({realized_mean})"
    );
}

/// **A herd being drawn down (`B > K/2`) reads `realized` that drifts SMOOTHLY, never sawtooths.** Off
/// the stable operating point — a full herd a Sustain hunt is walking down toward `K/2` — the biomass
/// falls turn by turn *and* sawtooths with every whole-animal kill. The forward projection reads
/// through both: it holds at ≈ MSY with only tiny per-turn steps, where the instantaneous
/// `sustainable_yield(current biomass)` would jitter with the kill sawtooth. This is the draw-down half
/// of the fix.
#[test]
fn a_drawn_down_hunt_realized_drifts_smoothly_never_sawtooths() {
    let mut app = spawn_world();
    let id = {
        let registry = app.world.resource::<HerdRegistry>();
        registry
            .herds
            .iter()
            .find(|h| h.id.starts_with("game_") && h.route_length() == 1)
            .or_else(|| registry.herds.iter().find(|h| h.id.starts_with("game_")))
            .map(|h| h.id.clone())
            .expect("expected short-range game")
    };
    // A big-bodied slow breeder started well ABOVE K/2, so a Sustain hunt walks it *down* toward the
    // K/2 operating point over the run — a genuine draw-down the herd survives (Deplete would drive it
    // extinct and lapse the assignment, which measures nothing about smoothness).
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
        herd.carrying_capacity = 200.0;
        herd.regrowth_rate = 0.2;
        herd.body_mass = 30.0;
        herd.biomass = herd.carrying_capacity * 0.9; // 0.9K — a standing surplus above the K/2 floor.
        herd.biomass_before_regrowth = herd.biomass;
        herd.hunt_credit = 0.0;
    }
    let pos = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .unwrap()
        .position();
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("herd tile resolves");
    let band = spawn_band(
        &mut app,
        tile,
        10,
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(4),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: id.clone(),
                    floor: 0.5,
                    move_with_herd: false,
                },
                workers: 4,
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
    );

    const TURNS: usize = 20;
    let mut realized = Vec::with_capacity(TURNS);
    for _ in 0..TURNS {
        app.world.run_system_once(advance_herds);
        app.world.run_system_once(advance_labor_allocation);
        let allocation = app.world.get::<LaborAllocation>(band).unwrap();
        assert!(
            !allocation.last_yields.is_empty(),
            "the hunt must not lapse during a survivable draw-down"
        );
        realized.push(allocation.last_yields[0].realized);
    }

    let realized_mean: f32 = realized.iter().sum::<f32>() / realized.len() as f32;
    assert!(
        realized_mean > 0.0,
        "realized must be positive: {realized:?}"
    );
    // Every turn-to-turn step is small relative to the level — a smooth drift, never a sawtooth jump.
    let max_delta = realized
        .windows(2)
        .map(|w| (w[1] - w[0]).abs())
        .fold(0.0_f32, f32::max);
    assert!(
        max_delta < 0.2 * realized_mean,
        "a drawn-down realized must drift smoothly, not sawtooth (max Δ {max_delta}, \
         mean {realized_mean}): {realized:?}"
    );
}

/// ⛔ **(c) A HUNT PAST THE LEASH FOLLOWS ITS HERD AS A WORK PARTY, AND ONLY A VANISHED HERD ENDS
/// IT.**
///
/// The leash existed so a herd could not roam out of range once a hunt was set up, and out of leash
/// the row was destroyed. The work party is the other reading of the same situation: *the workers
/// are still the band's, they are just somewhere else*
/// (`docs/plan_civilization_steps.md` §One work party). The hunters follow the herd with no follow
/// order, because a party's position **is** its source's.
///
/// **Both halves are asserted in one run on purpose.** A far posting is kept — by a band with an
/// **empty** larder, because a party is fed by its band's ordinary consumption and nothing about
/// the posting is gated on what the band has put by — while a posting whose herd leaves the
/// registry ends, which is the lapse that survives. Without the second half *"a far hunt is kept"*
/// would pass on a sim that had stopped lapsing anything; without the first, *"a vanished herd ends
/// the row"* would pass on one that lapsed every far posting.
#[test]
fn a_hunt_past_the_leash_follows_its_herd_and_only_a_vanished_herd_ends_it() {
    let mut app = spawn_world();
    let (followed, vanishing) = {
        let registry = app.world.resource::<HerdRegistry>();
        let mut game = registry
            .herds
            .iter()
            .filter(|h| h.id.starts_with("game_"))
            .map(|herd| (herd.id.clone(), herd.position()));
        (
            game.next().expect("expected a game herd"),
            game.next().expect("expected a second game herd"),
        )
    };
    let grid = app.world.resource::<SimulationConfig>().grid_size;
    // A camp seven tiles along X from `at` — well past `band_work_range` (2).
    let seven_out = |app: &App, at: UVec2| {
        let far_x = if at.x + 7 < grid.x {
            at.x + 7
        } else {
            at.x.saturating_sub(7)
        };
        app.world
            .resource::<TileRegistry>()
            .index(far_x, at.y)
            .expect("far tile resolves")
    };
    let hunt_alloc = |fauna_id: &str| LaborAllocation {
        assignments: vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(3),
            staffing: Default::default(),
            target: LaborTarget::Hunt {
                fauna_id: fauna_id.to_string(),
                floor: 0.5,
                move_with_herd: false,
            },
            workers: 3,
            kit: None,
            priority: SourcePriority::default(),
        }],
        ..Default::default()
    };
    let kept_camp = seven_out(&app, followed.1);
    let kept = spawn_band(&mut app, kept_camp, 10, hunt_alloc(&followed.0));
    let ended_camp = seven_out(&app, vanishing.1);
    let ended = spawn_band(&mut app, ended_camp, 10, hunt_alloc(&vanishing.0));

    app.world.run_system_once(advance_labor_allocation);
    assert!(
        app.world
            .get::<LaborAllocation>(ended)
            .and_then(|allocation| allocation.assignments.first())
            .is_some_and(|row| row.party.is_some()),
        "fixture: the second band posted a party before its herd went"
    );
    // The herd the second posting follows leaves the registry.
    app.world
        .resource_mut::<HerdRegistry>()
        .herds
        .retain(|herd| herd.id != vanishing.0);
    app.world.run_system_once(advance_labor_allocation);

    let kept_rows = app
        .world
        .get::<LaborAllocation>(kept)
        .expect("the kept band keeps its allocation");
    assert_eq!(
        kept_rows.assignments.len(),
        1,
        "a hunt past the leash must follow the herd as a work party, not lapse — with an empty larder"
    );
    let party = kept_rows.assignments[0]
        .party
        .as_ref()
        .expect("the far row carries a work party");
    assert_eq!(
        party.position, followed.1,
        "a hunt party stands where its herd stands — no follow order, no pathfinding"
    );
    assert_eq!(
        party.walk_tiles,
        7 - core_sim::LaborConfig::builtin().band_work_range,
        "the walk is measured from the apron, not from the hex"
    );

    assert!(
        app.world
            .get::<LaborAllocation>(ended)
            .expect("the second band keeps its allocation component")
            .assignments
            .is_empty(),
        "a posting whose herd has left the registry ends"
    );
    let told = app.world.resource::<CommandEventLog>().iter().any(|entry| {
        entry
            .detail
            .as_deref()
            .is_some_and(|detail| detail.contains("status=lapsed reason=herd_gone"))
    });
    assert!(
        told,
        "the lapse must say so on the feed rather than the row vanishing silently"
    );
}

/// ⛔ **(c'') A HUNT JUST PAST THE APRON POSTS A PARTY, EXACTLY AS A GATHER DOES.**
///
/// This is the assertion that pins the one apron, and nothing else in the suite can fail in its
/// place. [`a_hunt_past_the_leash_follows_its_herd_and_only_a_vanished_herd_ends_it`] stages its herd
/// seven tiles out, so it would pass whether a Hunt row began its party at 2 or at 5. This one stands
/// the herd **two tiles past** `band_work_range`: hunt and forage must measure distance the same way.
///
/// So the row posts a party, and its walk is measured from the **apron** exactly as a forage row's
/// is. The identity is untouched and asserted elsewhere: it lives inside `band_work_range`, where
/// neither job posts a party.
#[test]
fn a_hunt_just_past_the_apron_posts_a_party_on_the_same_apron_as_forage() {
    let mut app = spawn_world();
    let (id, herd_pos) = {
        let registry = app.world.resource::<HerdRegistry>();
        let herd = registry
            .herds
            .iter()
            .find(|h| h.id.starts_with("game_"))
            .expect("expected game herd");
        (herd.id.clone(), herd.position())
    };
    let labor = core_sim::LaborConfig::builtin();
    // Past `band_work_range` (a party is owed), but close: a hunt-only threshold any wider than the
    // apron would call this an ordinary local row and post nothing.
    let just_past_the_apron = labor.band_work_range + 2;
    assert!(
        just_past_the_apron > labor.band_work_range,
        "the fixture distance must sit past the apron or it proves nothing"
    );
    let grid = app.world.resource::<SimulationConfig>().grid_size;
    let band_x = if herd_pos.x + just_past_the_apron < grid.x {
        herd_pos.x + just_past_the_apron
    } else {
        herd_pos.x.saturating_sub(just_past_the_apron)
    };
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(band_x, herd_pos.y)
        .expect("the tile inside the old leash resolves");
    let band = spawn_band(
        &mut app,
        tile,
        10,
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(3),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: id.clone(),
                    floor: 0.5,
                    move_with_herd: false,
                },
                workers: 3,
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
    );

    app.world.run_system_once(advance_labor_allocation);

    let kept = app
        .world
        .get::<LaborAllocation>(band)
        .expect("the band keeps its allocation");
    assert_eq!(
        kept.assignments.len(),
        1,
        "a hunt inside the old leash is kept, as it always was"
    );
    let party = kept.assignments[0].party.as_ref().expect(
        "⛔ a hunt past the APRON posts a party — hunt gets no longer threshold than forage",
    );
    assert_eq!(
        party.walk_tiles,
        just_past_the_apron - labor.band_work_range,
        "a hunt's walk is measured from the same apron a forage row's is"
    );
}

/// **A far work party's dead credit no belief** (`core_sim::belief`, issue #697). The party fights
/// at its herd, not where the band stands, so — like an expedition's — its casualties are buried
/// nowhere the registry can see: not at the band's camp, not at the herd's tile. People still die.
#[test]
fn a_far_work_partys_hunt_dead_credit_no_belief() {
    /// The shipped megafauna — `attack 8 × ferocity 0.9` clears a person's `defense 1`, so it kills.
    const MAMMOTH: &str = "Thunder Mammoths";
    /// A standing stock far above anything the party can take, so the floor never stops the fight.
    const FAT_HERD: f32 = 4000.0;
    /// Enough hunters to engage a whole mammoth a turn (`engage_rate 0.05`).
    const HUNTERS: u32 = 30;
    /// Two hexes past the apron — a short walk out, so the party reaches its herd quickly.
    const PAST_THE_APRON: u32 = 2;
    /// How many labor passes the fixture waits for a casualty before giving up.
    const MAX_TURNS: usize = 12;

    let mut app = spawn_world();
    let (id, herd_pos) = {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry
            .herds
            .iter_mut()
            .find(|h| h.id.starts_with("game_"))
            .expect("expected game herd");
        herd.species = MAMMOTH.to_string();
        herd.carrying_capacity = FAT_HERD;
        herd.biomass = FAT_HERD;
        (herd.id.clone(), herd.position())
    };
    let labor = core_sim::LaborConfig::builtin();
    let distance = labor.band_work_range + PAST_THE_APRON;
    let grid = app.world.resource::<SimulationConfig>().grid_size;
    let band_x = if herd_pos.x + distance < grid.x {
        herd_pos.x + distance
    } else {
        herd_pos.x.saturating_sub(distance)
    };
    let band_pos = UVec2::new(band_x, herd_pos.y);
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(band_pos.x, band_pos.y)
        .expect("the camp tile resolves");
    let band = spawn_band(
        &mut app,
        tile,
        HUNTERS,
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(HUNTERS),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: id.clone(),
                    floor: 0.5,
                    move_with_herd: false,
                },
                workers: HUNTERS,
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
    );
    stock_the_larder(&mut app, band, A_DEEP_LARDER);

    let working = |app: &App| {
        app.world
            .get::<PopulationCohort>(band)
            .unwrap()
            .working
            .to_f32()
    };
    let before = working(&app);
    for _ in 0..MAX_TURNS {
        app.world.run_system_once(advance_labor_allocation);
        if working(&app) < before {
            break;
        }
    }
    assert!(
        app.world
            .get::<LaborAllocation>(band)
            .and_then(|allocation| allocation.assignments.first())
            .is_some_and(|row| row.party.is_some()),
        "fixture: the hunt past the apron posts a work party"
    );
    assert!(
        working(&app) < before,
        "fixture: the party's mammoth hunt must kill someone, or this proves nothing"
    );
    let belief = app.world.resource::<core_sim::BeliefRegistry>();
    assert_eq!(belief.get(band_pos), core_sim::NO_BELIEF, "not at the camp");
    assert_eq!(belief.get(herd_pos), core_sim::NO_BELIEF, "not at the herd");
    assert!(belief.is_empty(), "nowhere at all");
}

/// ⛔ **(c') THE PLANT TWIN: A FORAGE ROW OUT OF WORK RANGE POSTS A PARTY, AND THE NEAR ROW BESIDE
/// IT IS UNTOUCHED.**
///
/// A patch out of range used to be abandoned on the reading that a fixed source out of reach could
/// only mean the band had walked away from it. It posts a work party now
/// (`docs/plan_civilization_steps.md` §One work party): the gatherers stand on the patch, a share
/// of them carries the take home, and the row states its travel rather than a `+0.00`.
///
/// **The in-range band in the same run is the identity half**, and it is the more important of the
/// two: a source the band's own hands reach must take **no party at all** and behave exactly as it
/// did before any of this existed. See
/// [`a_local_row_takes_no_party_and_its_whole_take_reaches_the_larder`] for the full form of it.
#[test]
fn a_forage_row_out_of_work_range_posts_a_party_and_the_near_row_is_untouched() {
    let mut app = spawn_world();
    let (patch_pos, patch_tile) = food_tile(&mut app);
    let grid = app.world.resource::<SimulationConfig>().grid_size;
    // A camp at least 5 tiles away on X (> band_work_range 2), clamped into the grid.
    let far_x = if patch_pos.x + 5 < grid.x {
        patch_pos.x + 5
    } else {
        patch_pos.x.saturating_sub(5)
    };
    let far_tile = app
        .world
        .resource::<TileRegistry>()
        .index(far_x, patch_pos.y)
        .expect("far tile resolves");
    let walked_away = spawn_band(&mut app, far_tile, 10, forage_alloc(patch_pos, 3));
    // A second band camped on the patch itself — same system run, same source, still in range.
    let still_there = spawn_band(&mut app, patch_tile, 10, forage_alloc(patch_pos, 3));

    app.world.run_system_once(advance_labor_allocation);

    let posted = app
        .world
        .get::<LaborAllocation>(walked_away)
        .expect("the walked-away band keeps its allocation component");
    assert_eq!(
        posted.assignments.len(),
        1,
        "an out-of-range Forage row posts a party rather than returning its workers to the pool"
    );
    let party = posted.assignments[0]
        .party
        .as_ref()
        .expect("the far row carries a work party");
    assert_eq!(
        party.position, patch_pos,
        "a forage party stands on its patch, because the patch does not move"
    );
    assert_eq!(
        party.walk_tiles,
        5 - core_sim::LaborConfig::builtin().band_work_range,
        "the walk is measured from the apron: hex distance less the band's own work range"
    );
    assert!(
        party.walk_out_remaining > 0,
        "a posting that has to be walked to is still walking out after its first turn"
    );

    let kept = app
        .world
        .get::<LaborAllocation>(still_there)
        .expect("the in-range band keeps its allocation component");
    assert_eq!(
        kept.assignments.len(),
        1,
        "an in-range Forage assignment is untouched by any of this"
    );
    assert!(
        kept.assignments[0].party.is_none(),
        "⛔ a source inside band_work_range takes NO party — the local identity"
    );
}

/// **THE DURABLE `BandId` A LOSS LINE'S `band=` TOKEN MUST CARRY** — deliberately a small number no
/// spawned `Entity`'s bits can ever equal (Bevy packs a non-zero generation into the high word), so
/// the `assert_ne!` below is a real comparison and not a coincidence.
const LOSS_LINE_BAND: core_sim::BandId = core_sim::BandId(7);

/// A herd id no registry carries — the source a loss line's hunt row lapses on.
const GONE_HERD: &str = "a_herd_that_has_gone";

/// The value of the `band=` token in `detail`, or `None` when it carries no such token. Read off the
/// space-delimited `key=value` grammar the client's dock parses, so this asserts on the published
/// form rather than on the format string that produced it.
fn band_token(detail: &str) -> Option<u64> {
    detail
        .split_whitespace()
        .find_map(|token| token.strip_prefix("band="))
        .map(|value| value.parse().expect("the band token is a bare id"))
}

/// # ⛔ EVERY ROW THE SIM TAKES AWAY NAMES THE BAND IT TOOK IT FROM
///
/// The event dock offers a *"Work tab"* jump on a `status=trimmed` / `lapsed` / `pruned` row, and the
/// detail's `band=` token is its **only** channel — `CommandEventState` on the wire is
/// `{tick, kind, faction, label, detail, seq}` and carries no band field. Without the token the
/// shipped link renders on nothing.
///
/// **Both shapes of loss are on one band here, on purpose.** A source row lapsing because its herd
/// has gone (`reason=herd_gone`) and the shed **band-wide role** (`kind=scout`) — and neither line
/// carries anything a reader could infer a band from, which is why the token has to be stated
/// rather than derived.
///
/// **It asserts the id is the DURABLE one, not the entity's bits.** Both are `u64` and neither would
/// fail to compile; the client resolves this id through a roster join keyed on `band_id`, so entity
/// bits would name a band that does not exist. A test that only checked the token was *present*
/// would pass on exactly that wrong number.
#[test]
fn every_labor_loss_line_names_the_band_by_its_durable_id() {
    let mut app = spawn_world();
    let (_patch_pos, camp) = food_tile(&mut app);
    // A hunt on a herd the registry does not carry — the surviving source lapse — and three hands
    // committed to four seats: the warrior is a hand-set crew, so the band sheds it, and
    // then the hunt row lapses because its herd is gone.
    let mut allocation = LaborAllocation {
        assignments: vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(3),
            staffing: Default::default(),
            target: LaborTarget::Hunt {
                fauna_id: GONE_HERD.to_string(),
                floor: 0.5,
                move_with_herd: false,
            },
            workers: 3,
            kit: None,
            priority: SourcePriority::default(),
        }],
        ..Default::default()
    };
    // **Four warriors on a band of three** (#871): the hunt's crew is the sim's and never shed, so
    // the shed's line is the player-set role being one hand over.
    allocation.assignments.push(LaborAssignment {
        party: None,
        muster_crew: 0,
        planned_crew: 0,
        scouting_range: 0,
        scouting_reach: 0,
        for_tribe: None,
        scouting_stretch: 1.0,
        max_workers: Some(4),
        staffing: Default::default(),
        target: LaborTarget::Warrior,
        workers: 4,
        kit: None,
        priority: SourcePriority::default(),
    });
    let band = spawn_band(&mut app, camp, 3, allocation);
    app.world.entity_mut(band).insert(LOSS_LINE_BAND);

    app.world.run_system_once(advance_labor_allocation);

    let losses: Vec<String> = app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter_map(|entry| entry.detail.clone())
        .filter(|detail| detail.contains("status=lapsed") || detail.contains("status=trimmed"))
        .collect();
    assert_eq!(
        losses.len(),
        2,
        "fixture: the band must lose its warrior AND the hunt on the vanished herd — {losses:?}"
    );
    assert!(
        losses.iter().any(|detail| detail.contains("kind=warrior")),
        "fixture: one of the two is the band-wide role, which names no source — {losses:?}"
    );
    assert!(
        losses
            .iter()
            .any(|detail| detail.contains("reason=herd_gone")),
        "fixture: the other is the source row's lapse — {losses:?}"
    );
    for detail in &losses {
        assert_eq!(
            band_token(detail),
            Some(LOSS_LINE_BAND.0),
            "every line the dock offers a Work tab on names the band: {detail}"
        );
        assert_ne!(
            band_token(detail),
            Some(band.to_bits()),
            "and it is the durable BandId, never the entity bits the client cannot resolve: {detail}"
        );
    }
}

/// (d) `Σ assignments.workers` is clamped to the band's working-age head-count.
#[test]
fn assignment_sum_clamps_to_working_age() {
    let mut alloc = LaborAllocation::default();
    let available = 5;

    // Warrior 3 workers (fits). A player-set crew; a sim-staffed row would not count against it.
    let applied = alloc.set_assignment(LaborTarget::Warrior, 3, available, None);
    assert_eq!(applied, 3);

    // Scout 4 workers requested, but only 2 headroom left → clamped to 2.
    let applied = alloc.set_assignment(LaborTarget::Scout, 4, available, None);
    assert_eq!(applied, 2, "over-budget assignment clamps to free headroom");
    assert_eq!(alloc.assigned_total(), available);
    alloc.set_assignment(LaborTarget::Warrior, 0, available, None);
    let applied = alloc.set_assignment(
        LaborTarget::Forage {
            tile: UVec2::new(1, 1),
            floor: 0.5,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        },
        3,
        available,
        None,
    );
    assert_eq!(applied, 3);

    // Zero-worker unassign removes the forage source.
    let applied = alloc.set_assignment(
        LaborTarget::Forage {
            tile: UVec2::new(1, 1),
            floor: 0.5,
            species: None,
            take_species: TakeSelection::EVERYTHING,
        },
        0,
        available,
        None,
    );
    assert_eq!(applied, 0);
    assert_eq!(alloc.assigned_total(), 2);

    // Normalize down when working-age shrinks below the assigned total.
    alloc.set_assignment(LaborTarget::Warrior, 2, 4, None);
    assert_eq!(alloc.assigned_total(), 4);
    let shed = alloc.normalize(3, ShedFacts::default());
    assert!(
        alloc.assigned_total() <= 3,
        "normalize should trim Σ workers to the new working-age ceiling"
    );
    assert_eq!(
        shed.len(),
        1,
        "trimming 4 → 3 shrinks one row, and a shrink is reported like any other shed"
    );
    assert_eq!(
        shed[0].subject,
        core_sim::ShedSubject::Row(LaborTarget::Warrior),
        "an unthreatened warrior is step 2 of the shedding order, the first a hand-set crew gives"
    );
    assert!(
        shed[0].row_survived(),
        "a warrior is still posted, so this is a trim rather than a lapse"
    );

    // Sanity: available_workers floors the fractional working scalar.
    assert_eq!(available_workers(scalar_from_f32(5.9)), 5);
}

/// The standing crop these fixtures seat a patch at — Thriving, and **above** Sustain's escapement
/// floor (`K/2`), so a gather has stock standing above it to take.
const STOCKED_STANDING_CROP: f32 = 0.8;

/// Run one turn of forage under `policy` on a Thriving (0.8×cap) patch with ample workers, returning
/// the assignment's yield row and the biomass drawn down this turn.
fn run_forage_yield(policy: f32) -> (core_sim::SourceYield, f32) {
    let mut app = spawn_world();
    let (pos, tile) = food_tile(&mut app);
    let before = {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let patch = registry.patch_mut(pos).expect("patch on the food tile");
        patch.biomass = patch.carrying_capacity * STOCKED_STANDING_CROP;
        patch.biomass
    };
    let band = spawn_band(&mut app, tile, 10, forage_alloc_policy(pos, 10, policy));
    app.world.run_system_once(advance_labor_allocation);
    let yields = app
        .world
        .get::<LaborAllocation>(band)
        .expect("band allocation")
        .last_yields
        .clone();
    let y = yields[0].clone();
    let after = app
        .world
        .resource::<ForageRegistry>()
        .patch(pos)
        .expect("patch present")
        .biomass;
    (y, before - after)
}

/// How many turns a stand is left to settle under a floor.
const FLOOR_SETTLING_TURNS: u32 = 80;

/// **Where a stand SETTLES under `floor`** (#871): the sim staffs the crew that reaches the floor, so
/// the first turn's take is the crew's own and no longer the floor's - the floor decides how far the
/// stand is drawn down in the end. Run it out and read the standing biomass.
fn settled_forage_stock(floor: f32) -> f32 {
    let mut app = spawn_world();
    let (pos, tile) = food_tile(&mut app);
    {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let patch = registry.patch_mut(pos).expect("patch on the food tile");
        patch.biomass = patch.carrying_capacity * STOCKED_STANDING_CROP;
    }
    spawn_band(&mut app, tile, 10, forage_alloc_policy(pos, 10, floor));
    for _ in 0..FLOOR_SETTLING_TURNS {
        app.world.run_system_once(core_sim::advance_forage_regrowth);
        app.world.run_system_once(advance_labor_allocation);
    }
    app.world
        .resource::<ForageRegistry>()
        .patch(pos)
        .expect("patch present")
        .biomass
}

/// **The over-forage ⚠ is a fact about the stance's FLOOR, not about this turn's number.** A gather
/// is an overdraw when it stops below the patch's most productive biomass — which is exactly what
/// `components::floor_overdraws` reads — so a strip trips it and a peak-floor gather never can.
///
/// It is deliberately **not** `actual > sustainable`. Since the harvest floor a take is constant
/// escapement, so the first harvest of a stocked patch is its accumulated stock and legitimately
/// exceeds one turn's regrowth under *every* stance, Sustain included. `sustainable` stays on the
/// row as the MSY reference the player reads beside it, and the draw-down ordering below is what
/// makes the two stances differ in the way the ⚠ claims.
#[test]
fn non_sustain_forage_trips_overdraw_while_sustain_does_not() {
    let (sustain, sustain_drawdown) = run_forage_yield(0.5);
    let (erad, erad_drawdown) = run_forage_yield(0.0);

    assert!(
        !sustain.overdraws,
        "a Sustain gather stops at the MSY point — no ⚠: {sustain:?}"
    );
    assert!(
        erad.overdraws,
        "an Eradicate gather strips past it — the ⚠: {erad:?}"
    );
    assert!(
        sustain.actual > 0.0 && erad.actual > 0.0,
        "both gathers pay: {} and {}",
        erad.actual,
        sustain.actual
    );
    let _ = (erad_drawdown, sustain_drawdown);
    // **The sim staffs the crew that reaches the floor** (#871), so the first turn's take is the
    // crew's own at either floor; the ⚠ is earned in where the stand ends up.
    let (erad_settled, sustain_settled) = (settled_forage_stock(0.0), settled_forage_stock(0.5));
    assert!(
        erad_settled < sustain_settled,
        "…and Eradicate draws the patch down harder: {erad_settled} vs {sustain_settled}"
    );
}

// ---- THE ⚠ IS INTENT **AND** ABILITY (`components::take_overdraws`) -----------------------------
//
// The four tests below are one claim in four positions. A floor below the food peak is an overdraw
// only if the crew can actually draw the source down to it; a crew that settles above the peak and
// holds there is taking less than the source regrows, whatever the dial says. Reported from play as
// a Wild Boar herd at 81% of `K` with four herders and a 39% floor, where the tile card read
// *overdrawing* against a compose sheet reading *settles at 92%*.
//
// **The fixtures the ⚠ already had could not see this**, and that is why these are new rather than
// tightened: every one of them staffs a crew that trivially out-takes its source's regrowth, so they
// pass identically under the old floor-only predicate and under this one. `TINY_PER_WORKER_HAUL` /
// `TINY_PER_WORKER_GATHER` are what make a fixture able to tell the two apart.

/// **A floor below the peak that this crew cannot reach.** The reported case: four hands and a haul
/// rate far under the herd's own regrowth, at a floor well below the food peak.
const UNREACHABLE_FLOOR: f32 = 0.39;
/// The stocked source both webs' fixtures start from — thriving, above the peak, with room to spare.
const THRIVING_STOCK_FRACTION: f32 = 0.8;
/// The crew the play report carried. Its size is not what makes the floor unreachable — the tiny
/// per-worker rate is — but it is deliberately not `1`, so the test is about a *crew* falling short.
const OUTMATCHED_CREW: u32 = 4;
/// The hunt arm's crew. A camp kill is bounded by the party's reach and not by its haul, and the
/// fixture's warren is reached by a hunter at about 28 animals a turn, so four hunters out-take its
/// regrowth where the same four once did not; two do not.
const OUTMATCHED_HUNT_CREW: u32 = 2;
/// Staffed past every bound the source can put on it, so the floor is what binds and the descent is
/// the crew's to make.
const OVERWHELMING_CREW: u32 = 5_000;
/// **A per-worker gather so small a whole crew cannot out-take a patch's regrowth** — the plant twin
/// of [`TINY_PER_WORKER_HAUL`], and installed in the same two places for the same reason.
const TINY_PER_WORKER_GATHER: f32 = 0.05;
/// How long the "it never gets there" arms walk. Long enough for a descent to be well underway if
/// there were one, short enough to stay a unit test.
const SETTLING_TURNS: u32 = 12;

/// The shipped item table with the baskets' tier re-tuned to `rate` — the plant twin of
/// [`equipment_with_hunt_carry`], round-tripped through JSON for the same reason.
fn equipment_with_forage_carry(rate: f32) -> Arc<core_sim::EquipmentConfig> {
    let mut json = serde_json::to_value(&*core_sim::EquipmentConfig::builtin())
        .expect("the shipped item table serializes");
    json["items"]["baskets"]["tiers"][0]["effects"][0]["equipped"] = serde_json::json!(rate);
    Arc::new(
        core_sim::EquipmentConfig::from_json_str(&json.to_string())
            .expect("a re-tuned gather rate is still a valid item table"),
    )
}

/// Install `rate` as the band's per-worker hunt haul in **both** of its homes — the bare-handed
/// baseline and the sled's tier — so a fixture cannot lower one and silently hunt at the other.
fn set_hunt_haul_rate(app: &mut App, rate: f32) {
    app.world
        .insert_resource(LaborConfigHandle::new(tuned_labor_config(|config| {
            config.hunt.per_worker_biomass_capacity = rate;
        })));
    app.world
        .insert_resource(core_sim::SupplyNetworkConfigHandle::default());
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::new(
            equipment_with_hunt_carry(rate),
        ));
}

/// The plant twin of [`set_hunt_haul_rate`] — the gather baseline and the baskets' tier together.
fn set_forage_gather_rate(app: &mut App, rate: f32) {
    app.world
        .insert_resource(LaborConfigHandle::new(tuned_labor_config(|config| {
            config.forage.per_worker_biomass_capacity = rate;
        })));
    app.world
        .insert_resource(core_sim::SupplyNetworkConfigHandle::default());
    app.world
        .insert_resource(core_sim::EquipmentConfigHandle::new(
            equipment_with_forage_carry(rate),
        ));
}

/// Seat a stationary short-range herd at `THRIVING_STOCK_FRACTION` of its capacity and return its
/// id, its tile entity and its capacity.
fn stocked_stationary_herd(app: &mut App) -> (String, bevy::prelude::Entity, f32) {
    let id = {
        let registry = app.world.resource::<HerdRegistry>();
        registry
            .herds
            .iter()
            .find(|h| h.id.starts_with("game_") && h.route_length() == 1)
            .or_else(|| registry.herds.iter().find(|h| h.id.starts_with("game_")))
            .map(|h| h.id.clone())
            .expect("expected short-range game")
    };
    let capacity = {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
        herd.biomass = (herd.carrying_capacity * THRIVING_STOCK_FRACTION).max(1.0);
        herd.carrying_capacity
    };
    let pos = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .unwrap()
        .position();
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("herd tile resolves");
    (id, tile, capacity)
}

fn hunt_alloc(fauna_id: &str, workers: u32, floor: f32) -> LaborAllocation {
    LaborAllocation {
        assignments: vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(workers),
            staffing: Default::default(),
            target: LaborTarget::Hunt {
                fauna_id: fauna_id.to_string(),
                floor,
                move_with_herd: false,
            },
            workers,
            kit: None,
            priority: SourcePriority::default(),
        }],
        ..Default::default()
    }
}

fn first_row(app: &App, band: bevy::prelude::Entity) -> core_sim::SourceYield {
    app.world
        .get::<LaborAllocation>(band)
        .expect("band allocation")
        .last_yields[0]
        .clone()
}

/// **THE REPORTED DEFECT — a floor this crew cannot reach is not an overdraw.** A thriving herd, four
/// hands, and a floor well below the food peak: the take is a fraction of what the herd regrows, so
/// the stock *rises* and settles far above the floor. Nothing is being drawn below what the herd
/// sustains, and the ⚠ must stay dark on every turn of it.
///
/// **The pair is what makes the assertion mean anything.** The mark being off is only correct
/// alongside the crew genuinely falling short, so both are asserted — plus the precondition that the
/// floor really is below the peak, without which the test would pass on a floor that is simply
/// legal.
#[test]
fn a_floor_this_crew_cannot_reach_is_not_an_overdraw() {
    assert!(
        core_sim::floor_overdraws(UNREACHABLE_FLOOR),
        "fixture: the floor must be BELOW the food peak, or this test passes for the wrong reason \
         — {UNREACHABLE_FLOOR} against {}",
        core_sim::MSY_BIOMASS_FRACTION
    );

    let mut app = spawn_world();
    set_hunt_haul_rate(&mut app, TINY_PER_WORKER_HAUL);
    let (id, tile, capacity) = stocked_stationary_herd(&mut app);
    let band = spawn_band(
        &mut app,
        tile,
        OUTMATCHED_HUNT_CREW,
        hunt_alloc(&id, OUTMATCHED_HUNT_CREW, UNREACHABLE_FLOOR),
    );

    for turn in 0..SETTLING_TURNS {
        app.world.run_system_once(advance_herds);
        app.world.run_system_once(advance_labor_allocation);
        let row = first_row(&app, band);
        assert!(
            !row.overdraws,
            "turn {turn}: a crew that cannot reach this floor overdraws nothing: {row:?}"
        );
    }

    // …and the other half of the pair: the herd really did settle out of reach, above the food peak
    // and therefore nowhere near the floor the dial names.
    let settled = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .map(|h| h.biomass)
        .expect("an under-hunted herd survives");
    assert!(
        settled > capacity * core_sim::MSY_BIOMASS_FRACTION,
        "the crew cannot even hold the herd at the food peak, let alone the floor: {settled} \
         against a peak of {} and a floor of {}",
        capacity * core_sim::MSY_BIOMASS_FRACTION,
        capacity * UNREACHABLE_FLOOR
    );
}

/// **…AND A CREW THAT CAN REACH IT STILL WARNS, ON THE FIRST TURN.** The case the ⚠ exists for: the
/// conjunct must not become a way to hide a real overdraw. Same herd, same below-peak floor, a crew
/// big enough to make the descent — the mark is up immediately, before any of it has happened.
#[test]
fn a_crew_that_can_reach_a_below_peak_floor_warns_on_the_first_turn() {
    let mut app = spawn_world();
    let (id, tile, capacity) = stocked_stationary_herd(&mut app);
    let band = spawn_band(
        &mut app,
        tile,
        OVERWHELMING_CREW,
        hunt_alloc(&id, OVERWHELMING_CREW, UNREACHABLE_FLOOR),
    );

    app.world.run_system_once(advance_labor_allocation);
    let row = first_row(&app, band);
    assert!(
        row.overdraws,
        "a crew that can draw this herd to a below-peak floor warns on turn one: {row:?}"
    );

    // The warning is earned: the herd really is taken to its floor.
    // **The sim staffs the crew that reaches the floor** (#871), which takes the herd down at its
    // own pace rather than in a few turns, so the descent is given the time it needs.
    for _ in 1..FLOOR_SETTLING_TURNS {
        app.world.run_system_once(advance_herds);
        app.world.run_system_once(advance_labor_allocation);
    }
    let settled = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .map(|h| h.biomass)
        .unwrap_or(0.0);
    assert!(
        settled < capacity * core_sim::MSY_BIOMASS_FRACTION,
        "…and the herd is drawn below the food peak, as the ⚠ said it would be: {settled} against \
         {}",
        capacity * core_sim::MSY_BIOMASS_FRACTION
    );
}

/// ⛔ **A MANAGED HERD IS SAMPLED ON THE CURVE IT IS ACTUALLY ON.**
///
/// `regrow_biomass` runs a **domesticated** group on the logistic curve — *"a managed group never
/// crosses into the depensation crash"* — while the overdraw ⚠ kept its own copy of that decision and
/// always sampled the wild `net_biomass_delta`. Below `collapse_fraction × K` the two disagree in
/// sign: the wild curve is *losing* biomass there, so the sampled peak clamps to zero, the ability
/// conjunct passes for any positive throughput at all, and the ⚠ lights on a crew that cannot draw
/// the herd down — the exact class of defect the predicate was written to remove.
///
/// **Read through `hunt_take_overdraws` directly**, because it is the one function every surface's
/// verdict is a reading of; the crew's haul is stated as a parameter so the throughput sits
/// unambiguously **under** the herd's real regrowth and the answer turns on the curve alone.
#[test]
fn a_tamed_herd_below_its_collapse_fraction_is_not_overdrawn_by_a_crew_it_out_grows() {
    /// A taming job the fixture pays in full — any positive cost makes `is_domesticated()` turn on
    /// the progress beside it.
    const A_FINISHED_TAMING: f32 = 50.0;
    /// **Well inside the crash band** — the herd stands at this fraction of its own collapse
    /// threshold, so both ends of the reach band are on the wild curve's negative arm.
    const DEEP_INSIDE_THE_CRASH_BAND: f32 = 0.5;
    /// **And the FLOOR is inside it as well**, as a fraction of the collapse threshold. The band a
    /// take has to cross is anchored at `floor × K` (`floor_reach_band`), *not* at the stock standing
    /// today — so a floor above the crash band would have both curves sampled on the logistic arm
    /// they agree on, and the fixture would pass whichever one it read.
    const A_FLOOR_INSIDE_THE_CRASH_BAND: f32 = 0.25;
    /// One hunter, so the crew's own haul is the whole throughput.
    const A_LONE_HUNTER: u32 = 1;
    /// The share of the herd's real (logistic) regrowth this crew can carry home — under it, so the
    /// stock climbs away from any floor whatever the dial says.
    const UNDER_WHAT_IT_REGROWS: f32 = 0.5;

    let mut app = spawn_world();
    let (id, _tile, capacity) = stocked_stationary_herd(&mut app);
    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let (regrowth, standing, floor) = {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
        herd.set_ladder_position(A_FINISHED_TAMING, &core_sim::LadderConfig::builtin());
        assert!(
            herd.is_domesticated(),
            "fixture: the herd must be tamed, or it is on the wild curve legitimately"
        );
        // **The herd's OWN ecology and its OWN curve** — a tamed herd keeps neither the wild `r` nor
        // the wild collapse fraction, so the band is placed off `herd_ecology` and the crew sized
        // off `regrowth_delta_at`, the seam `regrow_biomass` itself applies. The liveness assert
        // below is what keeps that from being circular: on the wild curve this number is negative,
        // and the fixture says so instead of passing quietly.
        let ecology = core_sim::herd_ecology(herd, &fauna);
        herd.biomass = capacity * ecology.collapse_fraction * DEEP_INSIDE_THE_CRASH_BAND;
        (
            core_sim::regrowth_delta_at(herd, herd.biomass, capacity, &ecology),
            herd.biomass,
            ecology.collapse_fraction * A_FLOOR_INSIDE_THE_CRASH_BAND,
        )
    };
    assert!(
        core_sim::floor_overdraws(floor),
        "fixture: the floor must be below the food peak, or the INTENT conjunct answers this and \
         the curve never gets a say — {floor} against {}",
        core_sim::MSY_BIOMASS_FRACTION
    );
    assert!(
        floor * capacity < standing,
        "fixture: the whole reach band must sit inside the crash band — a floor of {floor} of {capacity} \
         against a herd standing at {standing}"
    );
    assert!(
        regrowth > 0.0,
        "fixture: a managed herd regrows even down here — that is the whole claim, and it must be a \
         positive number for the crew to be sized under: {regrowth} at {standing}"
    );

    let herd = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .expect("the fixture herd survives")
        .clone();
    let overdraws = core_sim::hunt_take_overdraws(
        &herd,
        &fauna,
        herd.biomass,
        regrowth * UNDER_WHAT_IT_REGROWS,
        &core_sim::HuntingParty::builtin_equipped(),
        A_LONE_HUNTER as f32,
        floor,
    );
    assert!(
        !overdraws,
        "a crew hauling at most {} a turn cannot draw a herd that regrows {regrowth} a turn down to \
         {floor} of its capacity — the ⚠ is a lie about the curve it sampled",
        regrowth * UNDER_WHAT_IT_REGROWS
    );
}

/// **THE PLANT WEB ANSWERS THE SAME WAY, THROUGH THE SAME PREDICATE.** Both halves at once on one
/// patch: a gathering crew whose carry is far under the stand's regrowth warns at nothing, and an
/// overwhelming one at the same floor warns on its first turn.
#[test]
fn the_plant_web_warns_only_where_the_gatherers_can_reach_the_floor() {
    let stock_a_patch = |app: &mut App, pos: UVec2| {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let patch = registry.patch_mut(pos).expect("patch on the food tile");
        patch.biomass = patch.carrying_capacity * THRIVING_STOCK_FRACTION;
        patch.carrying_capacity
    };

    // The crew that cannot reach — no ⚠, and the stand stays above the peak.
    let mut app = spawn_world();
    set_forage_gather_rate(&mut app, TINY_PER_WORKER_GATHER);
    let (pos, tile) = food_tile(&mut app);
    let capacity = stock_a_patch(&mut app, pos);
    let band = spawn_band(
        &mut app,
        tile,
        OUTMATCHED_CREW,
        forage_alloc_policy(pos, OUTMATCHED_CREW, UNREACHABLE_FLOOR),
    );
    for turn in 0..SETTLING_TURNS {
        app.world.run_system_once(advance_labor_allocation);
        let row = first_row(&app, band);
        assert!(
            !row.overdraws,
            "turn {turn}: gatherers who cannot reach this floor overdraw nothing: {row:?}"
        );
    }
    let settled = app
        .world
        .resource::<ForageRegistry>()
        .patch(pos)
        .expect("patch present")
        .biomass;
    assert!(
        settled > capacity * core_sim::MSY_BIOMASS_FRACTION,
        "the stand settles above the food peak, out of the crew's reach: {settled} against {}",
        capacity * core_sim::MSY_BIOMASS_FRACTION
    );

    // The crew that can — the ⚠ on turn one, at the very same floor.
    let mut app = spawn_world();
    let (pos, tile) = food_tile(&mut app);
    stock_a_patch(&mut app, pos);
    let band = spawn_band(
        &mut app,
        tile,
        OVERWHELMING_CREW,
        forage_alloc_policy(pos, OVERWHELMING_CREW, UNREACHABLE_FLOOR),
    );
    app.world.run_system_once(advance_labor_allocation);
    let row = first_row(&app, band);
    assert!(
        row.overdraws,
        "gatherers who can strip the stand to a below-peak floor warn on turn one: {row:?}"
    );
}

/// **THE FIRST-HARVEST RATIONALE IS UNTOUCHED.** The ⚠ is deliberately not `actual > sustainable`,
/// because the first harvest of a stocked source is *accumulated stock* and exceeds one turn's
/// regrowth at every floor including the peak. Adding the ability conjunct changes only the
/// below-peak half of the predicate, so this must still hold: a crew that could take this patch
/// anywhere, gathering at the peak, out-takes the regrowth several times over and warns at nothing.
#[test]
fn a_stocked_source_taken_at_the_peak_out_takes_its_regrowth_without_warning() {
    let mut app = spawn_world();
    let (pos, tile) = food_tile(&mut app);
    {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let patch = registry.patch_mut(pos).expect("patch on the food tile");
        patch.biomass = patch.carrying_capacity * THRIVING_STOCK_FRACTION;
    }
    let band = spawn_band(
        &mut app,
        tile,
        OVERWHELMING_CREW,
        forage_alloc_policy(pos, OVERWHELMING_CREW, core_sim::MSY_BIOMASS_FRACTION),
    );
    app.world.run_system_once(advance_labor_allocation);
    let row = first_row(&app, band);

    assert!(
        row.actual > row.sustainable,
        "fixture: the first harvest must genuinely exceed one turn's regrowth, or this test is \
         about nothing — {} against {}",
        row.actual,
        row.sustainable
    );
    assert!(
        !row.overdraws,
        "a take AT the food peak is restraint however big its first haul: {row:?}"
    );
}

/// **A DEEPER FLOOR PAYS MORE — because it takes more biomass, and for no other reason.**
///
/// The retired `market.trade_goods_multiplier` paid a `Deplete`-depth draw a 4× *bonus*; §4 of
/// `docs/plan_harvest_floor.md` deleted it, so **no option carries a factor of any kind**. What is
/// left is the intensity ladder doing the work: a deeper floor leaves less standing, so it takes more
/// stock, so it pays more.
///
/// Asserted as an **ordering that tracks the drawdown**, not a ratio against a lever: the payout
/// ordering must match the biomass ordering exactly, which is a statement a bonus would break. It
/// reads the **band's own `FOOD` store** — the fixed-point account the take really credits — so the
/// compared numbers are the unrounded ones the sim banks. (It read `TRADE_GOODS` until arc #527
/// retired that axis; food is the account every basket pays into, so the property is now asserted
/// on a source that cannot be composed away by a tile realizing no cash crop.)
#[test]
fn a_deeper_floor_pays_more_because_it_takes_more() {
    /// A crew large enough that the escapement ceiling is always the binding term. With a small
    /// crew every floor takes the same amount — the worker cap — and the ordering under test would
    /// be about labour rather than about the floor.
    const CEILING_BOUND_CREW: u32 = 5_000;

    let run = |floor: f32| -> (f32, f32) {
        let mut app = spawn_world();
        let (pos, tile) = food_tile(&mut app);
        let before = {
            let mut registry = app.world.resource_mut::<ForageRegistry>();
            let patch = registry.patch_mut(pos).expect("patch on the food tile");
            patch.biomass = patch.carrying_capacity * STOCKED_STANDING_CROP;
            patch.biomass
        };
        // **Staffed past any worker cap**, so the FLOOR is the binding term at every depth — the
        // ordering below is about the floor, and a labour-bound gather takes the same amount at
        // every floor by construction.
        let band = spawn_band(
            &mut app,
            tile,
            CEILING_BOUND_CREW,
            forage_alloc_policy(pos, CEILING_BOUND_CREW, floor),
        );
        app.world.run_system_once(advance_labor_allocation);
        // Read the band's own fixed-point store: the point is the proportionality, and a rounded
        // account would discard it on a thin basket.
        let paid = app
            .world
            .get::<PopulationCohort>(band)
            .expect("the foraging band still exists")
            .stores
            .get(FOOD)
            .to_f32();
        let after = app
            .world
            .resource::<ForageRegistry>()
            .patch(pos)
            .expect("patch present")
            .biomass;
        (paid, before - after)
    };

    let (deep_paid, deep_take) = run(0.15);
    let (peak_paid, peak_take) = run(0.5);
    let (strip_paid, strip_take) = run(0.0);

    assert!(
        peak_paid > 0.0,
        "every harvest pays its basket's food component: {peak_paid}"
    );
    // **The payout tracks the biomass taken, with no factor of its own** - a per-depth bonus would
    // show up here as a payout per unit of biomass that moved with the floor, which is precisely
    // what the retired 4x markup did.
    let per_biomass = |paid: f32, take: f32| paid / take;
    let (strip_rate, deep_rate, peak_rate) = (
        per_biomass(strip_paid, strip_take),
        per_biomass(deep_paid, deep_take),
        per_biomass(peak_paid, peak_take),
    );
    assert!(
        (deep_rate - peak_rate).abs() < 1e-3 && (strip_rate - peak_rate).abs() < 1e-3,
        "the payout per biomass is the same at every depth: strip {strip_rate}, deep {deep_rate}, \
         peak {peak_rate}"
    );
    // **What the floor decides is where the stand settles** (#871): the first turn's take is the
    // staffed crew's own at every depth, so a deeper floor shows in the end, not in turn one.
    let (strip_stock, deep_stock, peak_stock) = (
        settled_forage_stock(0.0),
        settled_forage_stock(0.15),
        settled_forage_stock(0.5),
    );
    assert!(
        strip_stock < deep_stock && deep_stock < peak_stock,
        "…and the drawdown itself is ordered: {strip_stock} < {deep_stock} < {peak_stock}"
    );
}

// ---------------------------------------------------------------------------------------------
// The arrival schedule (`SourceYield::arrivals`) — WHEN the food lands, not how much on average.
// ---------------------------------------------------------------------------------------------

/// Pin a short-range herd's ecology so its lumpiness is a property of the fixture, not of whatever
/// species worldgen happened to place, and staff a band hunting it. Returns `(herd_id, band)`.
///
/// `body` relative to the herd's MSY (`r·K/4`) is the whole dial: a body far heavier than one turn's
/// MSY makes the kill-credit bank wait several turns per animal (lumpy); a body lighter than it clears
/// a carcass every turn (continuous).
fn stage_hunt(
    app: &mut App,
    capacity: f32,
    regrowth: f32,
    body: f32,
    biomass: f32,
    workers: u32,
) -> (String, bevy::prelude::Entity) {
    let id = {
        let registry = app.world.resource::<HerdRegistry>();
        registry
            .herds
            .iter()
            .find(|h| h.id.starts_with("game_") && h.route_length() == 1)
            .or_else(|| registry.herds.iter().find(|h| h.id.starts_with("game_")))
            .map(|h| h.id.clone())
            .expect("expected short-range game")
    };
    {
        let mut registry = app.world.resource_mut::<HerdRegistry>();
        let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
        herd.carrying_capacity = capacity;
        herd.regrowth_rate = regrowth;
        herd.body_mass = body;
        herd.biomass = biomass;
        herd.biomass_before_regrowth = biomass;
        // A fresh bank, so the fixture's first arrival is decided by the fixture's own numbers.
        herd.hunt_credit = 0.0;
    }
    let pos = app
        .world
        .resource::<HerdRegistry>()
        .find(&id)
        .unwrap()
        .position();
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(pos.x, pos.y)
        .expect("herd tile resolves");
    let band = spawn_band(
        app,
        tile,
        workers.max(1) * 4,
        LaborAllocation {
            assignments: vec![LaborAssignment {
                party: None,
                muster_crew: 0,
                planned_crew: 0,
                scouting_range: 0,
                scouting_reach: 0,
                for_tribe: None,
                scouting_stretch: 1.0,
                max_workers: Some(workers),
                staffing: Default::default(),
                target: LaborTarget::Hunt {
                    fauna_id: id.clone(),
                    floor: 0.5,
                    move_with_herd: false,
                },
                workers,
                kit: None,
                priority: SourcePriority::default(),
            }],
            ..Default::default()
        },
    );
    (id, band)
}

/// Run one real turn (Logistics regrow → Population take) and hand back the resolved telemetry row.
fn resolve_turn(app: &mut App, band: bevy::prelude::Entity) -> core_sim::SourceYield {
    app.world.run_system_once(advance_herds);
    app.world.run_system_once(advance_labor_allocation);
    app.world
        .get::<LaborAllocation>(band)
        .expect("band keeps its allocation")
        .last_yields
        .first()
        .expect("the staffed hunt has a telemetry row")
        .clone()
}

/// **THE test: the schedule is pinned to REAL behaviour, not to another forecast.** A big-game Sustain
/// hunt (body 30 against an MSY of 10 — the bank needs three turns per animal) predicts a genuinely
/// lumpy schedule at turn 0; driving the *real* systems forward must then deliver on exactly the turns
/// the schedule named, in exactly the amounts. If the projection ever drifts from `hunt_take`, this
/// fails — which is the point: a schedule agreeing with a sibling forecast proves nothing.
#[test]
fn the_arrival_schedule_matches_a_real_driven_hunt() {
    let mut app = spawn_world();
    // K 200 at r 0.2 → MSY = r·K/4 = 10 biomass/turn against a 30-unit body: one animal per ~3 turns.
    let (_id, band) = stage_hunt(&mut app, 200.0, 0.2, 30.0, 100.0, 4);

    // Turn 0 resolves and publishes the schedule for the turns that follow it.
    let schedule = resolve_turn(&mut app, band).arrivals;
    let horizon = app
        .world
        .resource::<LaborConfigHandle>()
        .get()
        .arrivals_horizon_turns as usize;
    assert_eq!(
        schedule.len(),
        horizon,
        "the schedule is exactly `arrivals_horizon_turns` long: {schedule:?}"
    );

    // Now drive the REAL systems forward and record what each turn actually delivered.
    let delivered: Vec<f32> = (0..horizon)
        .map(|_| resolve_turn(&mut app, band).actual)
        .collect();

    // It must be genuinely lumpy — otherwise the test proves nothing about timing.
    assert!(
        delivered.iter().any(|d| *d <= 0.0) && delivered.iter().any(|d| *d > 0.0),
        "the fixture must produce a lumpy hunt (zeros between hauls): {delivered:?}"
    );
    // The `Scalar` grid the larder accumulates on is coarser than the projection's `f32`, so compare
    // on the arrival *turns* exactly and the amounts to within a grid step.
    let predicted_turns: Vec<usize> = schedule
        .iter()
        .enumerate()
        .filter(|(_, v)| **v > 0.0)
        .map(|(i, _)| i)
        .collect();
    let actual_turns: Vec<usize> = delivered
        .iter()
        .enumerate()
        .filter(|(_, v)| **v > 0.0)
        .map(|(i, _)| i)
        .collect();
    assert_eq!(
        predicted_turns, actual_turns,
        "the schedule must name the turns the sim really delivers on\n  predicted {schedule:?}\n  \
         delivered {delivered:?}"
    );
    for (i, (predicted, actual)) in schedule.iter().zip(delivered.iter()).enumerate() {
        assert!(
            (predicted - actual).abs() < 1e-3,
            "turn {} predicted {predicted} but the sim delivered {actual}\n  predicted {schedule:?}\
             \n  delivered {delivered:?}",
            i + 1
        );
    }
}

/// **A fast/small-game source is CONTINUOUS — every slot positive.** A body lighter than one turn's
/// MSY clears a carcass every turn, so the bank never has to wait and the client draws a solid run.
/// The same code path that produces the mammoth's gaps produces this, with no special case.
#[test]
fn fast_game_arrives_every_turn() {
    let mut app = spawn_world();
    // K 200 at r 0.35 → MSY = 17.5 biomass/turn against a 2-unit body: several rabbits every turn.
    let (_id, band) = stage_hunt(&mut app, 200.0, 0.35, 2.0, 100.0, 4);

    let schedule = resolve_turn(&mut app, band).arrivals;
    assert!(
        schedule.iter().all(|v| *v > 0.0),
        "fast game delivers on every turn — a continuous source, no wait turns: {schedule:?}"
    );
}

/// **The bank moves the TIMING, not the TOTAL.** `realized` deliberately drops the kill-credit bank
/// and the schedule keeps it, so over the same horizon from the same state they must agree:
/// `Σ arrivals ≈ realized × horizon`. The tolerance is the partial body still banked at the end —
/// at most one animal's worth of provisions.
#[test]
fn the_schedule_total_matches_the_realized_average_over_the_horizon() {
    let mut app = spawn_world();
    let (id, _band) = stage_hunt(&mut app, 200.0, 0.2, 30.0, 100.0, 4);

    let fauna = app.world.resource::<FaunaConfigHandle>().get();
    let labor = app.world.resource::<LaborConfigHandle>().get();
    let registry = app.world.resource::<HerdRegistry>();
    let herd = registry.find(&id).expect("the staged herd is live");
    // Both projections from the SAME state over the SAME horizon — the comparison is only meaningful
    // if the only difference is the bank.
    let horizon = labor.arrivals_horizon_turns;
    let per_worker = equipped_haul_rate();
    let realized = core_sim::project_realized_hunt(
        herd,
        &fauna,
        per_worker,
        &core_sim::HuntingParty::builtin_equipped(),
        1.0,
        4.0,
        0.5,
        horizon,
        // The arrivals schedule regrows first, so the realized twin must too for the two to
        // describe the same turns.
        core_sim::ProjectionStart::BeforeRegrowth,
    );
    let schedule = core_sim::project_arrivals_hunt(
        herd,
        &fauna,
        per_worker,
        &core_sim::HuntingParty::builtin_equipped(),
        1.0,
        4.0,
        0.5,
        horizon,
    );

    let total: f32 = schedule.iter().sum();
    let smooth = realized.provisions * horizon as f32;
    // One whole animal's provisions: the most that can still be sitting in the bank, undelivered.
    let one_animal = core_sim::herd_hunt_yield(herd, &fauna)
        .apply(herd.body_mass, 1.0)
        .provisions;
    assert!(
        (total - smooth).abs() <= one_animal,
        "the schedule's total ({total}) must match the smooth average over the horizon ({smooth}) \
         to within the partial body still banked ({one_animal}): {schedule:?}"
    );
}

/// **A spent source schedules nothing — an all-zero run, and no panic.** Two ways to have nothing to
/// take, both of which the client must be able to render as "this source will feed no one": a herd
/// already at the extinction floor, and a herd whose animals are heavier than anything the stock
/// could ever spare (`affordable < 1` forever — the wait that never ends).
#[test]
fn a_spent_source_schedules_nothing() {
    let mut app = spawn_world();
    // **The floor case is projected directly**, not driven: `advance_herds` *despawns* a herd this
    // far gone and the assignment lapses with it, so there would be no telemetry row left to read.
    // The projection still has to answer for that state without dividing by a dead herd.
    let (id, _band) = stage_hunt(&mut app, 200.0, 0.2, 30.0, 0.0, 4);
    let labor = app.world.resource::<LaborConfigHandle>().get();
    let schedule = core_sim::project_arrivals_hunt(
        app.world.resource::<HerdRegistry>().find(&id).unwrap(),
        &app.world.resource::<FaunaConfigHandle>().get(),
        equipped_haul_rate(),
        &core_sim::HuntingParty::builtin_equipped(),
        1.0,
        4.0,
        0.5,
        labor.arrivals_horizon_turns,
    );
    assert_eq!(
        schedule.len(),
        labor.arrivals_horizon_turns as usize,
        "even a dead source reports a full-length, all-zero schedule: {schedule:?}"
    );
    assert!(
        schedule.iter().all(|v| *v == 0.0),
        "a herd at the floor delivers nothing at any point in the horizon: {schedule:?}"
    );

    let mut app = spawn_world();
    // A body 100× the whole standing stock: the bank can never clear one, so the hunt waits forever.
    let (_id, band) = stage_hunt(&mut app, 200.0, 0.2, 20_000.0, 100.0, 4);
    let schedule = resolve_turn(&mut app, band).arrivals;
    assert!(
        schedule.iter().all(|v| *v == 0.0),
        "a herd that can never spare a whole animal delivers nothing: {schedule:?}"
    );
}

/// **A CREW THAT MERELY SHRANK IS ANNOUNCED TOO** — the half of the shedding pass that said
/// nothing at all.
///
/// `LaborAllocation::normalize` handed its caller only the rows it destroyed **outright**, so a band
/// one worker short published a smaller crew on a row it left standing with **no event on any
/// channel**. Measured at the time: a take crew going `6 → 3` produced zero events, and only the
/// full drop a turn later said anything. From the player's side that is a number they had just
/// raised moving on its own — the same class of defect as the silent drop this sits beside, and the
/// reason a raise on a fully-committed band reads as *"the game refused me and did not say so"*.
///
/// **The assertion is on the EVENT.** Its absence is the whole defect: the worker count was already
/// correct, so a test that checked only the crew would have passed throughout.
///
/// The band is sized so the shed row **survives** — that is what separates this from the lapse test
/// below it, and a fixture that dropped the row would be testing that one twice.
#[test]
fn a_crew_that_is_only_trimmed_is_announced_and_says_what_is_left() {
    let mut app = spawn_world();
    let (patch_pos, patch_tile) = food_tile(&mut app);

    // Σ = 6 on a band with 5 hands: one short, so the row is cut from 6 to 5 and survives.
    //
    // **The row that gives is a WARRIOR guard, not a source** (#871): a Forage or Hunt row's crew is
    // the sim's now and is never shed, and neither is the Scout row's, so the shed only ever trims
    // the crews the player set by hand. A Forage or Hunt row can also leave the allocation because
    // it went out of range or past the leash, and a fixture whose shed row could vanish for a reason
    // that is not the shedding pass would be measuring the wrong thing.
    let _ = patch_pos;
    let mut allocation = LaborAllocation::default();
    allocation.assignments.push(LaborAssignment {
        party: None,
        muster_crew: 0,
        planned_crew: 0,
        scouting_range: 0,
        scouting_reach: 0,
        for_tribe: None,
        scouting_stretch: 1.0,
        max_workers: Some(6),
        staffing: Default::default(),
        target: LaborTarget::Warrior,
        workers: 6,
        kit: None,
        priority: SourcePriority::default(),
    });
    let band = spawn_band(&mut app, patch_tile, 5, allocation);

    app.world.run_system_once(advance_labor_allocation);

    let allocation = app
        .world
        .get::<LaborAllocation>(band)
        .expect("band allocation");
    assert_eq!(
        allocation.assignments.len(),
        1,
        "fixture: the shed row must SURVIVE, or this is the lapse test with extra steps"
    );
    assert_eq!(
        allocation.workers_on(&LaborTarget::Warrior),
        5,
        "the warrior is cut by the one hand the band does not have"
    );

    let entry = app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .find(|entry| {
            entry
                .detail
                .as_deref()
                .is_some_and(|detail| detail.contains("status=trimmed"))
        })
        .cloned()
        .expect("a crew the sim cut must push a feed entry, not shrink in silence");
    let detail = entry.detail.clone().unwrap_or_default();
    assert!(
        detail.contains("kind=warrior"),
        "the entry names the row that gave up the hands: {detail}"
    );
    assert!(
        detail.contains("workers=5"),
        "and the crew still standing there, which is the number the row now reads: {detail}"
    );
    assert!(
        detail.contains("lost=1"),
        "and what it cost, so the two lines report the same pair: {detail}"
    );
}

/// **A shed-away assignment is announced, and its DECLARATION goes with it.**
///
/// `LaborAllocation::normalize` ends a row when a band's working-age head-count shrinks below what
/// it has committed, and it did so in **total silence** — the one place in the labor system that
/// abandoned work without telling the player, against the out-of-range Forage lapse a few tests
/// above which has always pushed a feed entry.
///
/// **The lost build is no longer NAMED on the line, and that is the model rather than a regression**
/// (`docs/plan_standing_upkeep.md` §2.5). A build lives in the band's queue, not on the row, so what
/// a shed row costs is exactly the hands the line reports — and the queue entry that required that
/// row is retired by the turn's own prune, which is the half this asserts.
#[test]
fn a_staffed_row_squeezed_to_nobody_is_not_shed_and_keeps_its_declaration() {
    let mut app = spawn_world();
    let (_patch_pos, patch_tile) = food_tile(&mut app);
    let herd_id = app.world.resource::<HerdRegistry>().herds[0].id.clone();

    // **A ROW CARRYING A DECLARATION IS THE LAST SOURCE TO GO** — step 10 of the shedding order,
    // below every row with nothing invested in it. So the fixture leaves it as the only source the
    // band works, one hand short, with a single builder beside it: the builders are step 11, the one
    // step below, which is what keeps a row standing for the turn's prune to run against.
    let mut allocation = LaborAllocation {
        assignments: vec![LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(1),
            staffing: Default::default(),
            target: LaborTarget::Hunt {
                fauna_id: herd_id.clone(),
                floor: 0.5,
                move_with_herd: false,
            },
            workers: 1,
            kit: None,
            priority: SourcePriority::default(),
        }],
        ..Default::default()
    };
    let source = core_sim::BuildSource::Herd(herd_id.clone());
    assert!(
        allocation.declare_build(
            source.clone(),
            core_sim::BuildJob::Climb(shipped::animal_pastoral())
        ),
        "fixture: the band works the herd it declares a Tame on"
    );
    let band = spawn_band(&mut app, patch_tile, 1, allocation);

    app.world.run_system_once(advance_labor_allocation);

    // **A staffed row is never shed** (#871), and a build is not a row of its own: the band's one
    // pair of hands is dealt by the staffing, and the hunt stays the band's holding with its
    // declaration intact, announcing nothing.
    let allocation = app
        .world
        .get::<LaborAllocation>(band)
        .expect("band allocation");
    assert_eq!(
        allocation.assignments.len(),
        1,
        "the hunt row stands rather than being shed"
    );
    assert!(
        allocation.has_build(&source),
        "the row stands, so its declaration stands with it"
    );
    assert!(
        !app.world
            .resource::<CommandEventLog>()
            .iter()
            .any(|entry| entry
                .detail
                .as_deref()
                .is_some_and(|detail| detail.contains("reason=too_few_workers"))),
        "nothing was shed, so nothing is announced"
    );
}

/// **TWO EQUAL WILD PATCHES, FOUR BARE HANDS: THE SIM DEALS THEM ONE AT A TIME, SO THE CREWS SPLIT**
/// (#871). Each priority group's passes deal round-robin, nearest row to camp first, so the same
/// four hands that a fill-one-row-first rule would put 4/0 come out 2/2 through the real turn.
#[test]
fn two_equal_priority_forage_rows_split_the_hands_evenly() {
    const HANDS: u32 = 4;
    let mut app = spawn_world();
    let (first, first_tile) = food_tile(&mut app);
    let seeded: Vec<UVec2> = app
        .world
        .resource::<ForageRegistry>()
        .patches
        .keys()
        .copied()
        .filter(|pos| *pos != first)
        .collect();
    let second = *seeded
        .iter()
        .min_by_key(|pos| {
            (
                pos.x.abs_diff(first.x) + pos.y.abs_diff(first.y),
                pos.x,
                pos.y,
            )
        })
        .expect("a second patch");
    for pos in [first, second] {
        let mut registry = app.world.resource_mut::<ForageRegistry>();
        let patch = registry.patch_mut(pos).expect("patch");
        patch.biomass = patch.carrying_capacity * STOCKED_STANDING_CROP;
    }
    // Wild gathering is site-bound: both staged tiles are gathering sites.
    core_sim::mark_gathering_site(&mut app.world, first);
    core_sim::mark_gathering_site(&mut app.world, second);
    let mut allocation = forage_alloc(first, HANDS);
    let mut other = forage_alloc(second, HANDS).assignments.remove(0);
    other.max_workers = None;
    allocation.assignments[0].max_workers = None;
    allocation.assignments.push(other);
    let band = spawn_band(&mut app, first_tile, HANDS, allocation);

    app.world.run_system_once(advance_labor_allocation);

    let crews: Vec<u32> = app
        .world
        .get::<LaborAllocation>(band)
        .expect("allocation")
        .assignments
        .iter()
        .map(|row| row.workers)
        .collect();
    assert_eq!(
        crews.iter().sum::<u32>(),
        HANDS,
        "liveness: every hand is staffed, or the split proves nothing ({crews:?})"
    );
    assert_eq!(
        crews,
        vec![HANDS / 2, HANDS / 2],
        "the hands are dealt round-robin"
    );
}
