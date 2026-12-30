//! **GOODS LEFT IN THE OPEN WEAR OUT** (#1077, `.claude/rules/core_sim/logistics.md`). Each claim is
//! driven through the real systems against the SHIPPED config, in the Population chain's order, and
//! carries a liveness conjunct beside its negative. A band is spawned by hand with exactly the stock a
//! claim needs, so every number is arithmetic on the shipped levers.

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::Entity;
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

use core_sim::fixed_store::{rot_store_contents, turns_until_lost};
use core_sim::weathering::{weather_goods, GoodsWeather};
use core_sim::{
    advance_band_movement, build_test_app, make_weatherproof, recapture_snapshot_in_place,
    rot_band_larders, scalar_from_f32, scalar_one, scalar_zero, tile_rung_span, BandEquipment,
    BandId, BranchId, DemographicsConfigHandle, EquipmentConfig, FactionId, GenerationId,
    LadderConfigHandle, LocalStore, LogisticsConfigHandle, MoraleCause, PopulationCohort,
    ResidentBand, RungId, SimulationConfig, SnapshotHistory, TileImprovementRegistry, TileRegistry,
    ViewerFaction,
};

const OWNER: u64 = 41;
const NEIGHBOUR: u64 = 42;
const FACTION: FactionId = FactionId(79);
const CAMP: (u32, u32) = (17, 24);
const CREW: f32 = 6.0;
const BAND_SIZE: u32 = 30;
const SPEARS: &str = "spears";
const SPEAR_TIER: &str = "plain";
const STONE: &str = "stone";
const WOOD: &str = "wood";
/// Ten spares: the claim's headline arithmetic (10 x 100 / 60 = 16.67 condition a turn).
const TEN: u32 = 10;
/// Turns run for the open-air claims.
const SIX_TURNS: usize = 6;
const EPSILON: f32 = 1.0e-3;

fn goods_stores() -> BranchId {
    BranchId::new("goods_stores")
}
fn food_stores() -> BranchId {
    BranchId::new("food_stores")
}
fn storehouse() -> RungId {
    RungId::new(goods_stores(), "storehouse")
}
fn camp() -> UVec2 {
    UVec2::new(CAMP.0, CAMP.1)
}

fn spawn_band(app: &mut App, id: u64, faction: FactionId, at: UVec2) -> Entity {
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(at.x, at.y)
        .expect("the harness map carries the tile");
    app.world
        .spawn((
            ResidentBand,
            BandId(id),
            BandEquipment::start_stocked_for(&EquipmentConfig::for_a_stocked_fixture(), CREW),
            PopulationCohort {
                home: tile,
                current_tile: tile,
                size: BAND_SIZE,
                children: scalar_zero(),
                working: scalar_from_f32(CREW),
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
                last_cohesion: Default::default(),
                pending_war_shock: Default::default(),
                last_camp_battle: None,
                wounds: Default::default(),
                last_leadership: Default::default(),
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
            },
        ))
        .id()
}

/// A world with one idle band (`OWNER`) at the camp holding `TEN` spare spears and nothing else.
fn world() -> (App, Entity) {
    let mut app = build_test_app();
    app.update();
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    app.world.insert_resource(ViewerFaction(FACTION));
    let band = spawn_band(&mut app, OWNER, FACTION, camp());
    let mut kit = BandEquipment::default();
    kit.stock(SPEARS, TEN, SPEAR_TIER, None);
    app.world.entity_mut(band).insert(kit);
    (app, band)
}

/// Raise a finished storehouse on `tile`, owned by `owner`.
fn raise_storehouse(app: &mut App, tile: UVec2, owner: Option<BandId>) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = tile_rung_span(storehouse(), &ladder);
    let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
    let house = registry.place_owned(
        tile,
        goods_stores(),
        FACTION,
        owner.map(core_sim::tile_improvement::StoreOwner::Band),
        &ladder,
    );
    house.set_position(base + width, &ladder);
}

/// Resize the shipped storehouse's capacity for one claim.
fn set_storehouse_capacity(app: &mut App, capacity: f32) {
    let mut config = (*app.world.resource::<DemographicsConfigHandle>().get()).clone();
    for store in config.keeping.fixed_stores.iter_mut() {
        if store.rung == storehouse() {
            store.capacity = capacity;
        }
    }
    app.world
        .resource_mut::<DemographicsConfigHandle>()
        .replace(std::sync::Arc::new(config));
}

fn stock_material(app: &mut App, band: Entity, material: &str, amount: f32) {
    let readings = std::collections::BTreeMap::from([("toughness".to_string(), 0.5_f32)]);
    app.world
        .get_mut::<PopulationCohort>(band)
        .unwrap()
        .stores
        .deposit_material(
            material,
            core_sim::BandKey(vec![0, 0]),
            scalar_from_f32(amount),
            &readings,
        );
}

fn weather(app: &mut App) {
    app.world.run_system_once(weather_goods);
}

fn spears_held(app: &App, band: Entity) -> f32 {
    let config = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get();
    let wear = app.world.get::<BandEquipment>(band).unwrap();
    // Whole live units less the fraction worn off the unit in hand.
    wear.live_units(SPEARS, &config) as f32
}

fn line(app: &App, id: u64, good: &str) -> core_sim::weathering::WeatherLine {
    app.world
        .resource::<GoodsWeather>()
        .lines_of(BandId(id))
        .get(good)
        .copied()
        .unwrap_or_default()
}

// ---------------------------------------------------------------------------------------------
// The open air and the storehouse
// ---------------------------------------------------------------------------------------------

/// **TEN IDLE SPEARS LOSE ABOUT ONE UNIT EVERY SIX TURNS; UNDER A STOREHOUSE NONE.**
/// `10 x 100 / 60 = 16.7` condition a turn is one 100-point spear in six turns.
#[test]
fn ten_idle_spears_lose_a_unit_in_six_turns_and_none_under_a_storehouse() {
    let (mut app, band) = world();
    for _ in 0..SIX_TURNS - 1 {
        weather(&mut app);
    }
    assert_eq!(
        spears_held(&app, band),
        TEN as f32,
        "five turns is not yet a spear"
    );
    weather(&mut app);
    weather(&mut app);
    let open = line(&app, OWNER, SPEARS);
    assert!(
        open.open >= (TEN - 1) as f32 && (open.lost - 1.0 / 6.0).abs() < EPSILON,
        "liveness: the spears lay open: {open:?}"
    );
    assert_eq!(
        spears_held(&app, band),
        (TEN - 1) as f32,
        "one spear gone in six turns of ten idle ones (the crossing lands on the sixth charge)"
    );

    let (mut app, band) = world();
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    for _ in 0..SIX_TURNS {
        weather(&mut app);
    }
    let roofed = line(&app, OWNER, SPEARS);
    assert_eq!(roofed.sheltered, TEN as f32, "liveness: the roof took them");
    assert_eq!(roofed.open, 0.0);
    assert_eq!(
        spears_held(&app, band),
        TEN as f32,
        "none lost under a roof"
    );
}

/// **STONE NEVER WEATHERS AND TAKES NO SHELTER ROOM.**
#[test]
fn stone_never_weathers_and_takes_no_room() {
    let (mut app, band) = world();
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    set_storehouse_capacity(&mut app, TEN as f32);
    stock_material(&mut app, band, STONE, 500.0);
    for _ in 0..SIX_TURNS {
        weather(&mut app);
    }
    let stone = line(&app, OWNER, STONE);
    assert_eq!(stone.lost, 0.0, "stone loses nothing");
    assert_eq!(stone.sheltered, 0.0, "and takes no room");
    let spears = line(&app, OWNER, SPEARS);
    assert_eq!(
        spears.sheltered, TEN as f32,
        "liveness: the ten spears still filled the roof the stone did not touch"
    );
}

/// A pile far under a unit: the wear must act on its exact figure, never a two-decimal rounding.
const SMALL_PILE: f32 = 0.3;

/// **NOTHING STORED IS ROUNDED**: the two-decimal rule judges "enough", it never rounds a pile, so a
/// stock of 0.3 wood left in the open still wears turn after turn.
#[test]
fn a_pile_under_a_unit_in_the_open_still_wears() {
    let (mut app, band) = world();
    stock_material(&mut app, band, WOOD, SMALL_PILE);
    let mut previous = SMALL_PILE;
    for _ in 0..SIX_TURNS {
        weather(&mut app);
        let held = app
            .world
            .get::<core_sim::PopulationCohort>(band)
            .unwrap()
            .stores
            .material_total(WOOD)
            .to_f32();
        assert!(held < previous, "the pile wore: {previous} -> {held}");
        previous = held;
    }
    assert!(line(&app, OWNER, WOOD).lost > 0.0, "and the loss is booked");
}

/// **A STOREHOUSE TOO SMALL SHELTERS THE SHORTEST-LIVED GOODS FIRST** and the rest wears;
/// sheltered + open is the spare stock.
#[test]
fn a_small_storehouse_shelters_the_shortest_lived_first() {
    let (mut app, band) = world();
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    set_storehouse_capacity(&mut app, TEN as f32);
    stock_material(&mut app, band, WOOD, 40.0);
    weather(&mut app);
    let spears = line(&app, OWNER, SPEARS);
    let wood = line(&app, OWNER, WOOD);
    assert_eq!(
        spears.sheltered, TEN as f32,
        "gear (60 turns) is roofed first"
    );
    assert_eq!(wood.sheltered, 0.0, "wood (240 turns) finds no room");
    assert!(
        wood.open > 0.0 && wood.lost > 0.0,
        "liveness: the wood wears"
    );
    assert!(
        (wood.sheltered + wood.open - 40.0).abs() < EPSILON,
        "sheltered + open is the spare stock"
    );
}

/// **ONE BAND'S STORE DOES NOT SHELTER ANOTHER'S GOODS.**
#[test]
fn a_neighbours_storehouse_shelters_nothing_of_mine() {
    let (mut app, _band) = world();
    let other = spawn_band(&mut app, NEIGHBOUR, FACTION, camp());
    let mut kit = BandEquipment::default();
    kit.stock(SPEARS, TEN, SPEAR_TIER, None);
    app.world.entity_mut(other).insert(kit);
    raise_storehouse(&mut app, camp(), Some(BandId(NEIGHBOUR)));
    weather(&mut app);
    assert_eq!(
        line(&app, NEIGHBOUR, SPEARS).sheltered,
        TEN as f32,
        "liveness: the owner is roofed"
    );
    assert_eq!(
        line(&app, OWNER, SPEARS).sheltered,
        0.0,
        "the other band's spears lie in the open"
    );
}

/// **A WEATHERPROOF TWIN LOSES NOTHING.**
#[test]
fn a_weatherproof_twin_keeps_every_spear() {
    let (mut app, band) = world();
    make_weatherproof(&mut app);
    for _ in 0..SIX_TURNS {
        weather(&mut app);
    }
    assert_eq!(spears_held(&app, band), TEN as f32);
    assert_eq!(line(&app, OWNER, SPEARS).lost, 0.0);
}

/// **IDLE GEAR ALONE TEACHES `storage`; A WEATHERPROOF TWIN LEARNS NOTHING.**
#[test]
fn idle_gear_teaches_storage_and_a_weatherproof_twin_does_not() {
    fn learned(proof: bool) -> f32 {
        let (mut app, band) = world();
        app.world
            .get_mut::<PopulationCohort>(band)
            .unwrap()
            .last_food_need = 10.0;
        if proof {
            make_weatherproof(&mut app);
        }
        weather(&mut app);
        app.world.run_system_once(rot_band_larders);
        app.world
            .resource::<core_sim::DiscoveryProgressLedger>()
            .get_progress(FACTION, core_sim::spoilage::STORAGE_DISCOVERY_ID)
            .to_f32()
    }
    assert!(learned(false) > 0.0, "gear wearing out taught storage");
    assert_eq!(learned(true), 0.0, "nothing worn, nothing taught");
}

// ---------------------------------------------------------------------------------------------
// The storehouse as a falling-in store
// ---------------------------------------------------------------------------------------------

/// **AN UNKEPT STOREHOUSE HOLDS ITS GOODS UNTIL THE PREDICTED TURN AND LOSES ALL OF IT THEN**, with one
/// feed line; `turnsUntilLost` counts down by one a turn to the real loss.
#[test]
fn an_unkept_storehouse_loses_its_goods_on_the_predicted_turn() {
    let (mut app, band) = world();
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    weather(&mut app);
    // Real contents: cache the spears under the roof.
    {
        let mut taken = app.world.get_mut::<BandEquipment>(band).unwrap();
        let batches = taken.shed_units(SPEARS, TEN);
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let house = registry.get_mut(camp(), goods_stores()).unwrap();
        house.goods_items.place_batches(SPEARS, batches);
    }
    // Unkept: the bill is stamped and nothing pays it.
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let house = registry.get_mut(camp(), goods_stores()).unwrap();
        house.upkeep_demanded = Some(house.upkeep_demand(&ladder));
    }
    let keeping = app
        .world
        .resource::<DemographicsConfigHandle>()
        .get()
        .keeping
        .clone();
    let predicted = turns_until_lost(
        &keeping,
        &ladder,
        app.world
            .resource::<TileImprovementRegistry>()
            .get(camp(), goods_stores())
            .unwrap(),
    )
    .expect("an unkept store with contents has a countdown");
    assert!(predicted > 1, "liveness: it takes more than a turn");
    let mut lost_on = None;
    for turn in 1..=predicted + 2 {
        app.world
            .run_system_once(core_sim::tile_improvement::advance_tile_improvements);
        app.world.run_system_once(rot_store_contents);
        let held = app
            .world
            .resource::<TileImprovementRegistry>()
            .get(camp(), goods_stores())
            .unwrap()
            .holds_goods();
        if !held && lost_on.is_none() {
            lost_on = Some(turn);
        }
        if lost_on.is_none() {
            let house = app
                .world
                .resource::<TileImprovementRegistry>()
                .get(camp(), goods_stores())
                .unwrap();
            let left = turns_until_lost(&keeping, &ladder, house);
            assert_eq!(left, Some(predicted - turn), "counts down a turn at a time");
        }
    }
    assert_eq!(
        lost_on,
        Some(predicted),
        "lost on exactly the predicted turn"
    );
    let lines = app
        .world
        .resource::<core_sim::CommandEventLog>()
        .iter()
        .filter(|entry| {
            entry
                .detail
                .as_deref()
                .is_some_and(|d| d.contains("status=store_lost"))
        })
        .count();
    assert_eq!(lines, 1, "one feed line");
}

// ---------------------------------------------------------------------------------------------
// What weather does not touch
// ---------------------------------------------------------------------------------------------

/// **WEATHER IS A FLOW, NOT A SHORTAGE**: idle spears still read Unused, nothing is short, the used
/// sources sum to the use and made - used is the net, and the weather never enters the battle/work
/// wear the forecasts read.
#[test]
fn weather_makes_nothing_short_and_the_row_still_adds_up() {
    let (mut app, band) = world();
    weather(&mut app);
    let rows = core_sim::logistics_commands::world_band_goods(&app.world, band);
    let spears = rows.get(SPEARS).expect("the spears have a row");
    let weather_flow: f32 = spears
        .inputs
        .used
        .iter()
        .filter(|flow| flow.source.wire_word() == "weather")
        .map(|flow| flow.amount)
        .sum();
    assert!(
        weather_flow > 0.0,
        "liveness: the spears weather: {spears:?}"
    );
    let used: f32 = spears.inputs.used.iter().map(|flow| flow.amount).sum();
    let made: f32 = spears.inputs.made.iter().map(|flow| flow.amount).sum();
    assert!(
        (used - spears.inputs.use_per_turn).abs() < EPSILON,
        "sum(used) = use"
    );
    assert!(
        (made - used - spears.inputs.net).abs() < EPSILON,
        "made - used = net"
    );
    assert_eq!(spears.short, 0, "weather makes nothing short");
    // Ten idle spears read what they read with no weather at all (Spare: nobody wants them).
    let (mut twin, twin_band) = world();
    make_weatherproof(&mut twin);
    weather(&mut twin);
    let proof = core_sim::logistics_commands::world_band_goods(&twin.world, twin_band);
    assert_eq!(
        spears.status,
        proof.get(SPEARS).expect("the twin has a row").status,
        "weather leaves the status the idle spears had without it"
    );
    let wear = app.world.get::<BandEquipment>(band).unwrap();
    assert_eq!(
        wear.battle_wear_rate(SPEARS),
        0.0,
        "weather is no battle wear"
    );
}

/// **THE CHECKPOINT KEEPS THE WEATHER**: a restored world publishes the same lines before any turn runs.
#[test]
fn the_weather_survives_a_checkpoint() {
    let (mut app, _band) = world();
    weather(&mut app);
    let before = app.world.resource::<GoodsWeather>().clone();
    assert!(
        !before.lines_of(BandId(OWNER)).is_empty(),
        "liveness: lines exist"
    );
    let state = core_sim::sim_state::capture_sim_state(&app.world);
    app.world.insert_resource(GoodsWeather::default());
    core_sim::sim_state::restore_sim_state(&mut app.world, &state);
    assert_eq!(*app.world.resource::<GoodsWeather>(), before);
}

/// **A LONG MOVE'S CACHE IS ITS OUTCOME**: the pure plan the forecast reads, applied to the real
/// stores, puts away exactly the planned goods (over-capacity goods are not put away), books a
/// crossing for each, and the band coming home holds the same units and wear it left with.
#[test]
fn a_long_moves_cache_matches_its_plan_and_comes_home_whole() {
    let (mut app, band) = world();
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    set_storehouse_capacity(&mut app, 4.0);
    stock_material(&mut app, band, WOOD, 100.0);
    let equipment = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get();
    let carry = app
        .world
        .resource::<core_sim::ExpeditionConfigHandle>()
        .get()
        .carry
        .clone();
    let materials = app
        .world
        .resource::<core_sim::MaterialsConfigHandle>()
        .get();
    let weathering = app
        .world
        .resource::<LogisticsConfigHandle>()
        .get()
        .weathering
        .clone();
    let _ = equipment;
    let held_before = spears_held(&app, band);

    let sites = core_sim::fixed_store::store_sites_in_world(&app.world, band);
    assert_eq!(sites.len(), 1, "liveness: the storehouse is in reach");
    let shed = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        let wear = app.world.get::<BandEquipment>(band).unwrap();
        core_sim::carry::plan_long_move_shed(
            &cohort.stores,
            Some(wear),
            scalar_zero(),
            &carry,
            &materials,
        )
    };
    assert!(
        shed.item_units() > 0 || shed.material_units() > scalar_zero(),
        "liveness: a shed"
    );
    let rooms = core_sim::goods_cache::rooms_of(
        &sites,
        app.world.resource::<TileImprovementRegistry>(),
        &carry,
        &materials,
    );
    let plan = {
        let cohort = app.world.get::<PopulationCohort>(band).unwrap();
        core_sim::goods_cache::plan_cache(
            &shed,
            &cohort.stores,
            &rooms,
            &carry,
            &materials,
            &weathering,
        )
    };
    assert!(
        plan.item_units() + plan.material_units() as u32 > 0,
        "liveness: something fits"
    );
    assert!(
        (plan.item_units() as f32 * carry.item_carry_weight + plan.material_units())
            <= 4.0 + EPSILON,
        "no more than the roof holds"
    );
    // Apply it.
    let mut taken = {
        let mut wear = app.world.entity_mut(band).take::<BandEquipment>().unwrap();
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        let taken = core_sim::goods_cache::take_shed(&mut cohort.stores, Some(&mut wear), &shed);
        app.world.entity_mut(band).insert(wear);
        taken
    };
    let (_, crossings) = {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        core_sim::goods_cache::apply_cache(&plan, &rooms, &mut taken, &mut registry)
    };
    assert!(!crossings.is_empty(), "crossings are booked");
    assert!(crossings
        .iter()
        .all(|c| c.cause == core_sim::TransferCause::IntoStore));
    let stored_items = app
        .world
        .resource::<TileImprovementRegistry>()
        .get(camp(), goods_stores())
        .unwrap()
        .goods_items
        .count_of(SPEARS);
    assert_eq!(
        stored_items,
        plan.items_of(SPEARS),
        "the store holds what the plan said"
    );

    // Home again: the owner takes everything back, units identical.
    let before_return = spears_held(&app, band) + stored_items as f32;
    weather(&mut app);
    let after = spears_held(&app, band);
    assert!(
        (after - before_return).abs() <= 1.0,
        "the band holds the units it left with ({after} vs {before_return}, one weathering turn allowed)"
    );
    assert!(before_return >= held_before - shed.item_units() as f32);
    assert_eq!(
        app.world
            .resource::<TileImprovementRegistry>()
            .get(camp(), goods_stores())
            .unwrap()
            .goods_items
            .count_of(SPEARS),
        0,
        "the store is emptied"
    );
}

/// **AN UNKEPT FULL PIT HOLDS ITS FOOD UNTIL TURN 3 + 20 AND LOSES ALL OF IT THEN**, with one feed
/// line; `turnsUntilLost` reads 23 on the first unkept turn and counts down a turn at a time.
#[test]
fn an_unkept_pit_is_lost_on_turn_three_plus_twenty() {
    let (mut app, _band) = world();
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let pit = RungId::new(food_stores(), "storage_pit");
    let (base, width) = tile_rung_span(pit, &ladder);
    {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let built = registry.place_owned(
            camp(),
            food_stores(),
            FACTION,
            Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
            &ladder,
        );
        built.set_position(base + width, &ladder);
        built.contents.add_aged("dry", scalar_from_f32(120.0), 0);
        built.upkeep_demanded = Some(built.upkeep_demand(&ladder));
    }
    let keeping = app
        .world
        .resource::<DemographicsConfigHandle>()
        .get()
        .keeping
        .clone();
    let read = |app: &App| {
        turns_until_lost(
            &keeping,
            &ladder,
            app.world
                .resource::<TileImprovementRegistry>()
                .get(camp(), food_stores())
                .unwrap(),
        )
    };
    // Grace 3 turns, then the pit's 40-point span at 2 a turn.
    let expected = 3 + (width / 2.0).ceil() as u32;
    assert_eq!(
        read(&app),
        Some(expected),
        "the first unkept turn reads grace plus decay"
    );
    let mut lost_on = None;
    for turn in 1..=expected + 2 {
        app.world
            .run_system_once(core_sim::tile_improvement::advance_tile_improvements);
        app.world.run_system_once(rot_store_contents);
        let food = app
            .world
            .resource::<TileImprovementRegistry>()
            .get(camp(), food_stores())
            .unwrap()
            .contents
            .total()
            .to_f32();
        if food <= EPSILON && lost_on.is_none() {
            lost_on = Some(turn);
        }
        if lost_on.is_none() {
            assert!(
                (food - 120.0).abs() < 20.0,
                "the food is held while it falls"
            );
            assert_eq!(
                read(&app),
                Some(expected - turn),
                "counts down by one a turn"
            );
        }
    }
    assert_eq!(
        lost_on,
        Some(expected),
        "lost on exactly the predicted turn"
    );
    let lines = app
        .world
        .resource::<core_sim::CommandEventLog>()
        .iter()
        .filter(|entry| {
            entry
                .detail
                .as_deref()
                .is_some_and(|d| d.contains("status=store_lost"))
        })
        .count();
    assert_eq!(lines, 1, "one feed line");
}

/// **ONLY THE OWNER TAKES A STORE'S GOODS HOME**: another band standing in reach of the storehouse
/// leaves its cache where it is.
#[test]
fn only_the_owner_takes_cached_goods_home() {
    let (mut app, owner) = world();
    let other = spawn_band(&mut app, NEIGHBOUR, FACTION, camp());
    app.world.entity_mut(other).insert(BandEquipment::default());
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    {
        let mut wear = app.world.get_mut::<BandEquipment>(owner).unwrap();
        let batches = wear.shed_units(SPEARS, TEN);
        app.world
            .resource_mut::<TileImprovementRegistry>()
            .get_mut(camp(), goods_stores())
            .unwrap()
            .goods_items
            .place_batches(SPEARS, batches);
    }
    // Run the neighbour alone through the pass: park the owner as travelling.
    app.world
        .entity_mut(owner)
        .insert(core_sim::BandTravel::to(UVec2::new(1, 1)));
    weather(&mut app);
    let stored = app
        .world
        .resource::<TileImprovementRegistry>()
        .get(camp(), goods_stores())
        .unwrap()
        .goods_items
        .count_of(SPEARS);
    assert_eq!(
        stored, TEN,
        "a travelling owner and a stranger leave the cache alone"
    );
    app.world.entity_mut(owner).remove::<core_sim::BandTravel>();
    weather(&mut app);
    assert_eq!(
        spears_held(&app, owner),
        TEN as f32,
        "the owner took them home"
    );
}

// ---------------------------------------------------------------------------------------------
// What is in use
// ---------------------------------------------------------------------------------------------

fn warrior_row(workers: u32) -> core_sim::LaborAssignment {
    core_sim::LaborAssignment {
        party: None,
        muster_crew: 0,
        planned_crew: 0,
        scouting_range: 0,
        scouting_reach: 0,
        for_tribe: None,
        scouting_stretch: 1.0,
        max_workers: Some(workers),
        staffing: Default::default(),
        target: core_sim::LaborTarget::Warrior,
        workers,
        kit: None,
        priority: core_sim::SourcePriority::default(),
    }
}

/// **SOLDIERS ARM FROM THE SHELF'S BEST WEAPON AND KEEP IT FROM THE WEATHER**; the spare spears and
/// the clubs lie open; a militia count protects none.
#[test]
fn soldiers_keep_the_best_weapon_from_the_weather_and_militia_protect_none() {
    let (mut app, band) = world();
    {
        let mut kit = BandEquipment::default();
        kit.stock(SPEARS, 6, SPEAR_TIER, None);
        kit.stock("clubs", 6, "plain", None);
        app.world.entity_mut(band).insert(kit);
        let mut allocation = core_sim::LaborAllocation::default();
        allocation.assignments.push(warrior_row(4));
        allocation.militia = 5;
        app.world.entity_mut(band).insert(allocation);
    }
    weather(&mut app);
    let spears = line(&app, OWNER, SPEARS);
    let clubs = line(&app, OWNER, "clubs");
    assert_eq!(
        spears.open, 2.0,
        "four of six spears arm the four warriors: {spears:?}"
    );
    assert!(spears.lost > 0.0, "liveness: the spare spears wear");
    assert_eq!(
        clubs.open, 6.0,
        "the army never draws the clubs; the militia protect none: {clubs:?}"
    );
}

/// **A KEEPER'S SETTLED SPEARS ARE IN HANDS; THE SPARE BESIDE THEM WEATHER.**
#[test]
fn issued_spears_are_in_use_and_the_spare_ones_beside_them_weather() {
    let (mut app, band) = world();
    let mut allocation = core_sim::LaborAllocation::default();
    allocation.last_keeping_issued.push(core_sim::KeepingIssue {
        source: core_sim::BuildSource::Road(UVec2::new(1, 1)),
        item: SPEARS.to_string(),
        units: 4.0,
        required: 4.0,
    });
    app.world.entity_mut(band).insert(allocation);
    weather(&mut app);
    let spears = line(&app, OWNER, SPEARS);
    assert_eq!(spears.open, 6.0, "four issued, six lie spare: {spears:?}");
    assert!(spears.lost > 0.0, "liveness: the spare six weather");
}

/// **IDLE PEOPLE, SPEARS ON THE SHELF AND NOBODY HUNTING: THEY WEATHER**, in a world that ran real
/// turns (the plan would like hunters; nobody holds a spear).
#[test]
fn idle_hands_and_a_shelf_of_spears_weather_in_a_world_that_ran_real_turns() {
    let mut app = build_test_app();
    app.update();
    let band = app
        .world
        .query_filtered::<Entity, bevy::prelude::With<ResidentBand>>()
        .iter(&app.world)
        .next()
        .unwrap();
    let mut kit = BandEquipment::default();
    kit.stock(SPEARS, TEN, SPEAR_TIER, None);
    app.world.entity_mut(band).insert(kit);
    app.world
        .get_mut::<core_sim::LaborAllocation>(band)
        .unwrap()
        .assignments
        .clear();
    let id = *app.world.get::<BandId>(band).unwrap();
    let mut lost = 0.0;
    for _ in 0..4 {
        app.update();
        lost += app
            .world
            .resource::<GoodsWeather>()
            .lines_of(id)
            .get(SPEARS)
            .map_or(0.0, |line| line.lost);
    }
    assert!(
        lost > 0.0,
        "the shelf's spears weathered through real turns"
    );
}

// ---------------------------------------------------------------------------------------------
// A falling store, and a save
// ---------------------------------------------------------------------------------------------

/// **A FALLING STORE SHELTERS NOTHING AND THE OWNER STILL EATS FROM IT.**
#[test]
fn a_falling_store_shelters_nothing_and_still_feeds_its_owner() {
    let (mut app, band) = world();
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let pit = RungId::new(food_stores(), "storage_pit");
    let (base, width) = tile_rung_span(pit, &ladder);
    {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let house = registry.get_mut(camp(), goods_stores()).unwrap();
        let (house_base, house_width) = tile_rung_span(storehouse(), &ladder);
        house.set_position(house_base + house_width - 2.0, &ladder);
        let built = registry.place_owned(
            UVec2::new(CAMP.0 + 1, CAMP.1),
            food_stores(),
            FACTION,
            Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
            &ladder,
        );
        built.set_position(base + width, &ladder);
        built.contents.add_aged("dry", scalar_from_f32(120.0), 0);
        built.set_position(base + width - 2.0, &ladder);
    }
    let sites = core_sim::fixed_store::store_sites_in_world(&app.world, band);
    assert_eq!(
        sites.len(),
        2,
        "liveness: both stores are in the owner's reach"
    );
    assert!(
        sites.iter().all(|site| !site.standing),
        "both are falling: {sites:?}"
    );
    weather(&mut app);
    assert_eq!(
        line(&app, OWNER, SPEARS).sheltered,
        0.0,
        "a falling storehouse shelters nothing"
    );
    app.world
        .get_mut::<PopulationCohort>(band)
        .unwrap()
        .last_food_need = 5.0;
    app.world
        .run_system_once(core_sim::fixed_store::draw_from_stores);
    let left = app
        .world
        .resource::<TileImprovementRegistry>()
        .get(UVec2::new(CAMP.0 + 1, CAMP.1), food_stores())
        .unwrap()
        .contents
        .total()
        .to_f32();
    assert!(
        left < 120.0 - EPSILON,
        "the owner ate from the falling pit: {left} left"
    );
}

/// **SAVE, LOAD, ONE MORE TURN EQUALS THE UNINTERRUPTED RUN**, with real contents in a store and
/// weather in play.
#[test]
fn a_loaded_world_weathers_one_more_turn_as_the_uninterrupted_one_does() {
    fn prepared() -> (App, Entity) {
        let (mut app, band) = world();
        raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
        stock_material(&mut app, band, WOOD, 30.0);
        let mut wear = app.world.get_mut::<BandEquipment>(band).unwrap();
        let batches = wear.shed_units(SPEARS, 3);
        app.world
            .resource_mut::<TileImprovementRegistry>()
            .get_mut(camp(), goods_stores())
            .unwrap()
            .goods_items
            .place_batches(SPEARS, batches);
        weather(&mut app);
        (app, band)
    }
    let snapshot = |app: &App, band: Entity| {
        (
            spears_held(app, band),
            app.world
                .get::<PopulationCohort>(band)
                .unwrap()
                .stores
                .material_total(WOOD),
            app.world.resource::<GoodsWeather>().clone(),
            app.world
                .resource::<TileImprovementRegistry>()
                .get(camp(), goods_stores())
                .unwrap()
                .goods_items
                .count_of(SPEARS),
        )
    };
    let (mut straight, a) = prepared();
    weather(&mut straight);
    let (mut loaded, _) = prepared();
    let state = core_sim::sim_state::capture_sim_state(&loaded.world);
    core_sim::sim_state::restore_sim_state(&mut loaded.world, &state);
    // A restore re-spawns the bands: find ours again by its durable id.
    let b = loaded
        .world
        .query::<(Entity, &BandId)>()
        .iter(&loaded.world)
        .find(|(_, id)| id.0 == OWNER)
        .map(|(entity, _)| entity)
        .expect("the saved band is back");
    weather(&mut loaded);
    assert_eq!(snapshot(&straight, a), snapshot(&loaded, b));
    assert!(
        snapshot(&loaded, b)
            .2
            .lines_of(BandId(OWNER))
            .contains_key(WOOD),
        "liveness: wood is in play"
    );
}

// ---------------------------------------------------------------------------------------------
// The keeping bill of a rung that once stood
// ---------------------------------------------------------------------------------------------

/// Run the decay pass `turns` times on the improvement at `(tile, branch)` and return its position.
fn unkept_for(app: &mut App, tile: UVec2, branch: BranchId, turns: usize) -> f32 {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let site = registry.get_mut(tile, branch).unwrap();
        site.upkeep_demanded = Some(site.upkeep_demand(&ladder));
    }
    for _ in 0..turns {
        app.world
            .run_system_once(core_sim::tile_improvement::advance_tile_improvements);
    }
    app.world
        .resource::<TileImprovementRegistry>()
        .get(tile, branch)
        .unwrap()
        .position()
}

/// **A FIRST-TIME BUILD PAUSED HALF WAY DOES NOT DECAY; A PIT AND A MONUMENT THAT STOOD ONCE FALL TO
/// THE BASE WHEN UNKEPT.**
#[test]
fn only_a_rung_that_stood_once_keeps_falling_when_unkept() {
    let (mut app, _) = world();
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    for (branch, rung, at) in [
        (food_stores(), "storage_pit", camp()),
        (
            BranchId::new("belief"),
            "monument",
            UVec2::new(CAMP.0 + 2, CAMP.1),
        ),
    ] {
        let id = RungId::new(branch, rung);
        let (base, width) = tile_rung_span(id, &ladder);
        // First-time, half built: nothing is owed and nothing falls.
        {
            let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
            let site = registry.place_owned(
                at,
                branch,
                FACTION,
                Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
                &ladder,
            );
            site.set_position(base + width / 2.0, &ladder);
        }
        let paused = unkept_for(&mut app, at, branch, 40);
        assert_eq!(
            paused,
            base + width / 2.0,
            "{rung}: a paused first build does not decay"
        );
        // Stood once, then slipped: falls to its base.
        let at_two = at + UVec2::new(0, 3);
        {
            let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
            let site = registry.place_owned(
                at_two,
                branch,
                FACTION,
                Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
                &ladder,
            );
            site.set_position(base + width, &ladder);
            site.set_position(base + width - 1.0, &ladder);
        }
        let fallen = unkept_for(&mut app, at_two, branch, 200);
        assert!(
            fallen <= base + 1.0e-3,
            "{rung}: it fell to its base, at {fallen}"
        );
    }
}

/// **`slipped` TELLS AN EMPTY FALLING-IN STORE FROM ONE BEING BUILT** on the encoded envelope: a
/// storehouse finished once and holding less now is slipped (and publishes no turns, being empty); a
/// first build part way and a finished storehouse are not.
#[test]
fn slipped_is_published_for_an_empty_falling_store_and_not_for_a_building_or_finished_one() {
    let (mut app, _) = world();
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = tile_rung_span(storehouse(), &ladder);
    let tiles = [
        (UVec2::new(CAMP.0, CAMP.1), base + width, true),
        (UVec2::new(CAMP.0 + 2, CAMP.1), base + width / 2.0, false),
        (UVec2::new(CAMP.0 + 4, CAMP.1), base + width - 1.0, true),
    ];
    for (at, position, slips_first) in tiles {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let site = registry.place_owned(
            at,
            goods_stores(),
            FACTION,
            Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
            &ladder,
        );
        if slips_first {
            site.set_position(base + width, &ladder);
        }
        site.set_position(position, &ladder);
    }
    let read = |app: &mut App, at: UVec2| {
        with_envelope(app, |snapshot| {
            let row = snapshot
                .routes()
                .and_then(|section| section.tileImprovements())
                .expect("the improvement section")
                .iter()
                .find(|row| row.tileX() == at.x && row.tileY() == at.y)
                .expect("the row is published");
            (row.slipped(), row.turnsUntilLost())
        })
    };
    // The first tile stays finished (the slip needs a lower position afterwards): lower the third only.
    let (finished, _) = read(&mut app, tiles[0].0);
    let (building, _) = read(&mut app, tiles[1].0);
    let (slipped, turns) = read(&mut app, tiles[2].0);
    assert!(!finished, "a finished storehouse is not slipped");
    assert!(!building, "a first build part way is not slipped");
    assert!(
        slipped,
        "a storehouse that stood once and holds less is slipped"
    );
    assert_eq!(turns, -1, "liveness: it is empty, so it publishes no turns");
}

// ---------------------------------------------------------------------------------------------
// A long move, through the real movement system
// ---------------------------------------------------------------------------------------------

/// **A LONG MOVE STORES WHAT FITS AND LOSES THE REST, AS THE FRAME BEFORE FORECAST IT**, with a pit
/// and a storehouse in reach and more than either holds; the larder identity closes on the turn.
#[test]
fn a_long_move_does_what_the_published_forecast_said() {
    let (mut app, band) = world();
    app.world
        .entity_mut(band)
        .insert(core_sim::LaborAllocation::default());
    dig_pit_here(&mut app);
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    set_storehouse_capacity(&mut app, 4.0);
    stock_material(&mut app, band, WOOD, 100.0);
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort
            .stores
            .add_food_aged("dry", scalar_from_f32(900.0), 0);
        cohort.working = scalar_from_f32(2.0);
    }
    let larder_before = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .stores
        .food()
        .total()
        .to_f32();
    let forecast = with_envelope(&mut app, |snapshot| {
        let row = snapshot
            .population()
            .and_then(|section| section.populations())
            .expect("population")
            .iter()
            .find(|cohort| cohort.bandId() == OWNER)
            .expect("the band's row");
        (
            row.longMoveStoresFood(),
            row.longMoveStoresItems(),
            row.longMoveStoresMaterials(),
            row.longMoveLeavesFood(),
            row.longMoveLeavesItems(),
            row.longMoveLeavesMaterials(),
        )
    });
    assert!(
        forecast.0 > 0.0 && forecast.3 > 0.0,
        "liveness: some food is put away and some lost: {forecast:?}"
    );
    app.world
        .entity_mut(band)
        .insert(core_sim::BandTravel::to(UVec2::new(CAMP.0 + 40, CAMP.1)));
    app.world.run_system_once(advance_band_movement);
    let cohort = app.world.get::<PopulationCohort>(band).unwrap();
    let larder_after = cohort.stores.food().total().to_f32();
    let allocation = app.world.get::<core_sim::LaborAllocation>(band).unwrap();
    assert!(
        (cohort.last_food_into_store - forecast.0).abs() < 0.5,
        "food put away as forecast"
    );
    assert!(
        (allocation.last_food_left_behind - forecast.3).abs() < 0.5,
        "food lost as forecast"
    );
    assert!(
        (larder_before
            - larder_after
            - cohort.last_food_into_store
            - allocation.last_food_left_behind)
            .abs()
            < 0.5,
        "the larder identity closes on the move's turn"
    );
    let house = app
        .world
        .resource::<TileImprovementRegistry>()
        .get(camp(), goods_stores())
        .unwrap();
    assert_eq!(
        house.goods_items.total_units(),
        forecast.1,
        "gear put away as forecast"
    );
    let wood_stored: f32 = house.goods_materials.material_total(WOOD).to_f32();
    assert!(
        wood_stored <= forecast.2 + 0.5,
        "materials put away as forecast"
    );
    assert!(
        allocation
            .last_transfer_crossings
            .iter()
            .any(|c| c.cause == core_sim::TransferCause::IntoStore)
            || (forecast.1 == 0 && forecast.2 == 0.0),
        "crossings are booked"
    );
}

/// **WHAT A LONG MOVE LOST TEACHES STORAGE THE NEXT TURN, ONCE** (#1077): the departure writes the
/// loss after the turn's rot pass, `weather_goods` carries it over, and the next rot pass credits and
/// empties it - against a control run whose loss is dropped, and across a second turn.
#[test]
fn a_long_moves_loss_teaches_storage_the_next_turn_and_only_once() {
    fn run(drop_the_loss: bool) -> (f32, f32, bool, bool, bool) {
        let (mut app, band) = world();
        app.world
            .entity_mut(band)
            .insert(core_sim::LaborAllocation::default());
        dig_pit_here(&mut app);
        raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
        set_storehouse_capacity(&mut app, 4.0);
        stock_material(&mut app, band, WOOD, 100.0);
        make_weatherproof(&mut app);
        {
            let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
            cohort
                .stores
                .add_food_aged("dry", scalar_from_f32(900.0), 0);
            cohort.working = scalar_from_f32(2.0);
            cohort.last_food_need = 10.0;
        }
        app.world
            .entity_mut(band)
            .insert(core_sim::BandTravel::to(UVec2::new(CAMP.0 + 40, CAMP.1)));
        app.world.run_system_once(advance_band_movement);
        let wrote = app
            .world
            .resource::<GoodsWeather>()
            .moved
            .get(&BandId(OWNER))
            .is_some_and(|loss| loss.food > 0.0 && loss.goods_weight > 0.0);
        let learned = |app: &App| {
            app.world
                .resource::<core_sim::DiscoveryProgressLedger>()
                .get_progress(FACTION, core_sim::spoilage::STORAGE_DISCOVERY_ID)
                .to_f32()
        };
        let start = learned(&app);
        weather(&mut app);
        let carried = app
            .world
            .resource::<GoodsWeather>()
            .moved
            .contains_key(&BandId(OWNER));
        if drop_the_loss {
            app.world.resource_mut::<GoodsWeather>().moved.clear();
        }
        app.world.run_system_once(rot_band_larders);
        let first = learned(&app) - start;
        let emptied = app.world.resource::<GoodsWeather>().moved.is_empty();
        let mid = learned(&app);
        weather(&mut app);
        app.world.run_system_once(rot_band_larders);
        let second = learned(&app) - mid;
        (first, second, wrote, carried || drop_the_loss, emptied)
    }
    let (first, second, wrote, carried, emptied) = run(false);
    let (control_first, control_second, ..) = run(true);
    assert!(wrote, "liveness: the move lost food and goods");
    assert!(carried, "weather_goods carries the loss over");
    assert!(emptied, "the rot pass takes it");
    assert!(
        first > control_first + EPSILON,
        "the loss taught storage the next turn ({first} vs {control_first})"
    );
    assert!(
        (second - control_second).abs() < EPSILON,
        "and once: the turn after teaches no more than the control ({second} vs {control_second})"
    );
}

fn dig_pit_here(app: &mut App) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let pit = RungId::new(food_stores(), "storage_pit");
    let (base, width) = tile_rung_span(pit, &ladder);
    let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
    let built = registry.place_owned(
        camp(),
        food_stores(),
        FACTION,
        Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
        &ladder,
    );
    built.set_position(base + width, &ladder);
}

fn with_envelope<R>(app: &mut App, f: impl FnOnce(fb::WorldSnapshot<'_>) -> R) -> R {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    f(envelope.payload_as_snapshot().expect("a snapshot"))
}

// ---------------------------------------------------------------------------------------------
// A tribe's storehouse shelters its members' own idle goods (#1077)
// ---------------------------------------------------------------------------------------------

/// A hex beside the camp: one step from it, inside the supply reach.
fn beside_camp() -> UVec2 {
    UVec2::new(CAMP.0 + 1, CAMP.1)
}

/// Move `band` onto `at`.
fn stand_on(app: &mut App, band: Entity, at: UVec2) {
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(at.x, at.y)
        .expect("the harness map carries the tile");
    app.world
        .get_mut::<PopulationCohort>(band)
        .unwrap()
        .current_tile = tile;
}

/// Give band `id` (a new band at `at`) `TEN` spare spears.
fn spear_band(app: &mut App, id: u64, at: UVec2) -> Entity {
    let band = spawn_band(app, id, FACTION, at);
    let mut kit = BandEquipment::default();
    kit.stock(SPEARS, TEN, SPEAR_TIER, None);
    app.world.entity_mut(band).insert(kit);
    band
}

/// The bands `ids` as one tribe (the first has a chief); the tribe's id.
fn found_tribe(app: &mut App, chief: Entity, ids: &[u64]) -> core_sim::TribeId {
    core_sim::give_band_leader(
        &mut app.world,
        chief,
        Some("Chief"),
        core_sim::LeaderKind::Chief,
        1,
    );
    let members: std::collections::BTreeSet<BandId> = ids.iter().map(|id| BandId(*id)).collect();
    core_sim::found_scenario_tribe(&mut app.world, FACTION, &members, camp(), None)
        .expect("a tribe is founded")
}

/// A finished storehouse on `tile`, the tribe's.
fn raise_tribe_storehouse(app: &mut App, tile: UVec2, tribe: core_sim::TribeId) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = tile_rung_span(storehouse(), &ladder);
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .place_owned(
            tile,
            goods_stores(),
            FACTION,
            Some(core_sim::tile_improvement::StoreOwner::Tribe(tribe)),
            &ladder,
        )
        .set_position(base + width, &ladder);
}

/// What the weather says the store at `tile` shelters of `good`.
fn sheltered_in(app: &App, tile: UVec2, good: &str) -> f32 {
    app.world
        .resource::<GoodsWeather>()
        .stores
        .get(&(tile.y, tile.x, goods_stores()))
        .and_then(|goods| goods.get(good))
        .copied()
        .unwrap_or(0.0)
}

/// A tribe of two spear bands on the camp with the tribe's storehouse on it.
fn tribe_with_two_spear_bands() -> (App, Entity, Entity, core_sim::TribeId) {
    let (mut app, one) = world();
    let two = spear_band(&mut app, NEIGHBOUR, camp());
    let tribe = found_tribe(&mut app, one, &[OWNER, NEIGHBOUR]);
    raise_tribe_storehouse(&mut app, camp(), tribe);
    (app, one, two, tribe)
}

/// **A TRIBE'S STOREHOUSE ROOFS ITS MEMBERS' IDLE GEAR, AND THE GEAR STAYS THEIR OWN.**
#[test]
fn a_tribe_storehouse_shelters_its_members_idle_spears_and_they_stay_the_bands() {
    let (mut app, one, two, _) = tribe_with_two_spear_bands();
    weather(&mut app);
    for id in [OWNER, NEIGHBOUR] {
        let spears = line(&app, id, SPEARS);
        assert_eq!(spears.sheltered, TEN as f32, "band {id} is roofed");
        assert_eq!(spears.open, 0.0);
        assert_eq!(spears.lost, 0.0, "nothing wears under the roof");
    }
    assert_eq!(sheltered_in(&app, camp(), SPEARS), (2 * TEN) as f32);
    assert_eq!(spears_held(&app, one), TEN as f32, "still the band's stock");
    assert_eq!(spears_held(&app, two), TEN as f32);
    let store = app
        .world
        .resource::<TileImprovementRegistry>()
        .get(camp(), goods_stores())
        .unwrap();
    assert_eq!(store.goods_items.count_of(SPEARS), 0, "nothing moved");
}

/// **WHAT WAS PUT INTO THE STORE HAS THE ROOM FIRST**: the room for members' goods is the capacity
/// less the real contents, and sheltering never changes what the next put-in finds.
#[test]
fn what_was_put_in_has_the_room_first_and_shelter_never_takes_it_from_a_put_in() {
    const CAPACITY: f32 = 15.0;
    const PUT_IN: u32 = 5;
    let (mut app, _, _, _) = tribe_with_two_spear_bands();
    set_storehouse_capacity(&mut app, CAPACITY);
    {
        let (_, kit) = {
            let mut put = BandEquipment::default();
            put.stock(SPEARS, PUT_IN, SPEAR_TIER, None);
            let batches = put.shed_units(SPEARS, PUT_IN);
            (put, batches)
        };
        app.world
            .resource_mut::<TileImprovementRegistry>()
            .get_mut(camp(), goods_stores())
            .unwrap()
            .goods_items
            .place_batches(SPEARS, kit);
    }
    let room = |app: &App| {
        core_sim::fixed_store::tribe_store_sites_in_world(&app.world)
            .iter()
            .find(|site| site.tile == camp())
            .map(|site| site.room)
            .expect("the tribe's store stands")
    };
    let before = room(&app);
    assert_eq!(before, CAPACITY - PUT_IN as f32);
    weather(&mut app);
    assert_eq!(
        sheltered_in(&app, camp(), SPEARS),
        before,
        "members' goods take what room the contents left, and no more"
    );
    assert_eq!(room(&app), before, "a put-in is offered the same room");
    let open: f32 = [OWNER, NEIGHBOUR]
        .iter()
        .map(|id| line(&app, *id, SPEARS).open)
        .sum();
    assert_eq!(open, (2 * TEN) as f32 - before, "the rest lies in the open");
}

/// **MEMBERS SHARE THE ROOM IN ONE ORDER**: the shortest open life, then the nearest to the store,
/// then the lower band id - and no band id counts for more than that last tie.
#[test]
fn members_share_the_last_room_nearest_first_then_by_id_and_swapping_ids_changes_nothing_else() {
    let sheltered_by = |near_id: u64, far_id: u64| {
        let (mut app, near) = world();
        // `world()` made OWNER; reuse it as whichever band the claim names by moving it.
        let far = spear_band(&mut app, NEIGHBOUR, camp());
        let (near_band, far_band) = if near_id == OWNER {
            (near, far)
        } else {
            (far, near)
        };
        stand_on(&mut app, near_band, camp());
        stand_on(&mut app, far_band, beside_camp());
        let chief = near_band;
        let tribe = found_tribe(&mut app, chief, &[OWNER, NEIGHBOUR]);
        raise_tribe_storehouse(&mut app, camp(), tribe);
        set_storehouse_capacity(&mut app, TEN as f32);
        weather(&mut app);
        (
            line(&app, near_id, SPEARS).sheltered,
            line(&app, far_id, SPEARS).sheltered,
        )
    };
    assert_eq!(
        sheltered_by(OWNER, NEIGHBOUR),
        (TEN as f32, 0.0),
        "the nearer band is roofed, the lower id"
    );
    assert_eq!(
        sheltered_by(NEIGHBOUR, OWNER),
        (TEN as f32, 0.0),
        "the nearer band is roofed, the higher id: ids do not decide"
    );
    // Equal distance: the lower band id.
    let (mut app, one, two, _) = tribe_with_two_spear_bands();
    set_storehouse_capacity(&mut app, TEN as f32);
    weather(&mut app);
    assert_eq!(line(&app, OWNER, SPEARS).sheltered, TEN as f32);
    assert_eq!(line(&app, NEIGHBOUR, SPEARS).sheltered, 0.0);
    let _ = (one, two);
}

/// **THE SHORTEST OPEN LIFE COMES FIRST, WHOSEVER IT IS**: a higher-id band's spears (60 turns) are
/// roofed before a lower-id band's wood (240).
#[test]
fn the_goods_that_wear_soonest_are_roofed_first_across_members() {
    let (mut app, one, _two, _) = tribe_with_two_spear_bands();
    stock_material(&mut app, one, WOOD, 40.0);
    app.world
        .get_mut::<BandEquipment>(one)
        .unwrap()
        .shed_units(SPEARS, TEN);
    set_storehouse_capacity(&mut app, TEN as f32);
    weather(&mut app);
    assert_eq!(line(&app, NEIGHBOUR, SPEARS).sheltered, TEN as f32);
    assert_eq!(
        line(&app, OWNER, WOOD).sheltered,
        0.0,
        "no room left for wood"
    );
    assert!(
        line(&app, OWNER, WOOD).lost > 0.0,
        "liveness: the wood wears"
    );
}

/// **A STORE FALLING IN SHELTERS NOTHING, AND A BAND OUTSIDE THE TRIBE GETS NONE.**
#[test]
fn a_falling_tribe_store_and_a_non_member_shelter_nothing() {
    let (mut app, _, _, tribe) = tribe_with_two_spear_bands();
    app.world
        .resource_mut::<core_sim::TribeRegistry>()
        .get_mut(tribe)
        .unwrap()
        .members
        .remove(&BandId(NEIGHBOUR));
    weather(&mut app);
    assert_eq!(line(&app, OWNER, SPEARS).sheltered, TEN as f32, "liveness");
    assert_eq!(
        line(&app, NEIGHBOUR, SPEARS).sheltered,
        0.0,
        "a band outside the tribe is not roofed"
    );
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let (base, width) = tile_rung_span(storehouse(), &ladder);
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .get_mut(camp(), goods_stores())
        .unwrap()
        .set_position(base + width - 2.0, &ladder);
    weather(&mut app);
    assert_eq!(
        line(&app, OWNER, SPEARS).sheltered,
        0.0,
        "a falling store shelters nothing"
    );
}

/// **A BAND USES ITS OWN STORE FIRST, THEN THE TRIBE'S.**
#[test]
fn a_band_fills_its_own_store_before_its_tribes() {
    let (mut app, _, _, _) = tribe_with_two_spear_bands();
    let own = beside_camp();
    raise_storehouse(&mut app, own, Some(BandId(OWNER)));
    set_storehouse_capacity(&mut app, TEN as f32);
    weather(&mut app);
    assert_eq!(
        sheltered_in(&app, own, SPEARS),
        TEN as f32,
        "own store first"
    );
    assert_eq!(
        sheltered_in(&app, camp(), SPEARS),
        TEN as f32,
        "the tribe's store roofs the other band, not the one already roofed"
    );
    assert_eq!(line(&app, OWNER, SPEARS).sheltered, TEN as f32);
}

/// **A LOADED WORLD'S FIRST FRAME SHOWS THE SAME SHELTERED WEIGHT AS THE SAVED ONE.**
#[test]
fn a_tribe_stores_sheltered_weight_is_published_and_survives_a_save() {
    let (mut app, _, _, _) = tribe_with_two_spear_bands();
    weather(&mut app);
    let sheltered_weight = |app: &mut App| {
        with_envelope(app, |snapshot| {
            let rows = snapshot
                .routes()
                .and_then(|section| section.tileImprovements())
                .expect("improvement rows");
            let row = rows
                .iter()
                .find(|row| row.tileX() == CAMP.0 && row.tileY() == CAMP.1)
                .expect("the storehouse row");
            (row.shelteredWeight(), row.storedWeight())
        })
    };
    let saved = sheltered_weight(&mut app);
    let carry = app
        .world
        .resource::<core_sim::ExpeditionConfigHandle>()
        .get()
        .carry
        .item_carry_weight;
    assert_eq!(saved.0, 2.0 * TEN as f32 * carry, "published");
    assert_eq!(
        saved.1, saved.0,
        "the stored weight counts it with the contents"
    );
    let state = core_sim::sim_state::capture_sim_state(&app.world);
    core_sim::sim_state::restore_sim_state(&mut app.world, &state);
    assert_eq!(
        sheltered_weight(&mut app),
        saved,
        "first frame of a loaded world"
    );
}

/// A store row's goods as `(good, amount, sheltered)` and its `shelteredWeight`, read off the frame.
fn stored_goods_row(app: &mut App, at: UVec2) -> (Vec<(String, f32, f32)>, f32) {
    with_envelope(app, |snapshot| {
        let row = snapshot
            .routes()
            .and_then(|section| section.tileImprovements())
            .expect("improvement rows")
            .iter()
            .find(|row| row.tileX() == at.x && row.tileY() == at.y)
            .expect("the storehouse row");
        let goods = row
            .storedGoods()
            .map(|goods| {
                goods
                    .iter()
                    .map(|good| {
                        (
                            good.good().unwrap_or_default().to_string(),
                            good.amount(),
                            good.sheltered(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default();
        (goods, row.shelteredWeight())
    })
}

/// **A TRIBE STORE'S ROW SPLITS WHAT IT HOLDS FROM WHAT IT ONLY ROOFS**: each good's `sheltered` is
/// the part of its `amount` that is the bands' own, `amount - sheltered` is exactly the store's real
/// contents, and the sheltered amounts weigh `shelteredWeight`. **A BAND'S OWN STORE READS 0 FOR
/// BOTH**: everything in it is its owner's, and the client lists `amount - sheltered`.
#[test]
fn a_stored_goods_row_splits_the_roofed_part_from_the_real_contents() {
    const PUT_IN: u32 = 3;
    let (mut app, one, _two, _) = tribe_with_two_spear_bands();
    let own = beside_camp();
    raise_storehouse(&mut app, own, Some(BandId(OWNER)));
    weather(&mut app);
    {
        let batches = app
            .world
            .get_mut::<BandEquipment>(one)
            .unwrap()
            .shed_units(SPEARS, PUT_IN);
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let house = registry.get_mut(camp(), goods_stores()).unwrap();
        house.goods_items.place_batches(SPEARS, batches);
    }
    let held = {
        let registry = app.world.resource::<TileImprovementRegistry>();
        registry
            .get(camp(), goods_stores())
            .unwrap()
            .goods_items
            .total_units() as f32
    };
    assert!(held > 0.0, "liveness: the store holds something real");
    let carry = app
        .world
        .resource::<core_sim::ExpeditionConfigHandle>()
        .get()
        .carry
        .item_carry_weight;
    let (rows, sheltered_weight) = stored_goods_row(&mut app, camp());
    let spears = rows
        .iter()
        .find(|(good, _, _)| good == SPEARS)
        .expect("spears row");
    assert!(spears.2 > 0.0, "liveness: some of it is only roofed");
    assert_eq!(
        spears.1 - spears.2,
        held,
        "amount - sheltered is the contents"
    );
    let roofed: f32 = rows.iter().map(|(_, _, sheltered)| sheltered * carry).sum();
    assert_eq!(
        roofed, sheltered_weight,
        "the sheltered amounts weigh shelteredWeight"
    );
    // The band's own store beside it.
    let (own_rows, own_weight) = stored_goods_row(&mut app, own);
    let own_spears = own_rows
        .iter()
        .find(|(good, _, _)| good == SPEARS)
        .expect("liveness: the band's store roofs its spears");
    assert!(own_spears.1 > 0.0);
    assert_eq!(own_spears.2, 0.0, "a band's own store shelters nothing");
    assert_eq!(own_weight, 0.0, "and weighs no sheltered goods");
}

/// **WHAT AN UNKEPT IMPROVEMENT WOULD LAST IS PUBLISHED FOR THE VIEWER'S OWN PEOPLE**: a kept storehouse
/// reads 33 turns (3 of grace and the decay through its span), a pit 23, and the figure is the one
/// `turnsUntilLost` counts down from on the first unkept turn. Another people's reads -1 and not ours.
#[test]
fn an_improvements_unkept_lifetime_is_published_for_its_own_people_only() {
    const STOREHOUSE_UNKEPT: u32 = 33;
    const PIT_UNKEPT: u32 = 23;
    let (mut app, _band) = world();
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    dig_pit_here(&mut app);
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let keeping = app.world.resource::<DemographicsConfigHandle>().get();
    let unkept = |app: &App, tile: UVec2, branch: BranchId| {
        let registry = app.world.resource::<TileImprovementRegistry>();
        core_sim::fixed_store::turns_if_unkept(
            &keeping.keeping,
            &ladder,
            registry.get(tile, branch).unwrap(),
        )
    };
    assert_eq!(
        unkept(&app, camp(), goods_stores()),
        Some(STOREHOUSE_UNKEPT)
    );
    assert_eq!(unkept(&app, camp(), food_stores()), Some(PIT_UNKEPT));
    // The same walk as the countdown: a full store left unkept from its first turn reads the same.
    {
        let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
        let house = registry.get_mut(camp(), goods_stores()).unwrap();
        let basis = house.keeping_basis(&ladder);
        house.upkeep_demanded = Some(basis);
        house.upkeep_supplied = 0.0;
        house.goods_materials.deposit_material(
            WOOD,
            core_sim::BandKey(vec![0, 0]),
            scalar_from_f32(1.0),
            &Default::default(),
        );
    }
    let registry = app.world.resource::<TileImprovementRegistry>();
    assert_eq!(
        core_sim::fixed_store::turns_until_lost(
            &keeping.keeping,
            &ladder,
            registry.get(camp(), goods_stores()).unwrap()
        ),
        Some(STOREHOUSE_UNKEPT)
    );
    let read = |app: &mut App| {
        with_envelope(app, |snapshot| {
            snapshot
                .routes()
                .and_then(|section| section.tileImprovements())
                .expect("rows")
                .iter()
                .find(|row| {
                    row.tileX() == CAMP.0
                        && row.tileY() == CAMP.1
                        && row.branch().unwrap_or_default() == goods_stores().as_str()
                })
                .map(|row| (row.turnsIfUnkept(), row.ownPeople(), row.storeLifeLeft()))
                .expect("the row")
        })
    };
    // Unkept from its first turn, the store has all its life left.
    assert_eq!(
        read(&mut app),
        (STOREHOUSE_UNKEPT as i32, true, WHOLE_LIFE_LEFT)
    );
    app.world
        .insert_resource(ViewerFaction(FactionId(FACTION.0 + 1)));
    assert_eq!(
        read(&mut app),
        (-1, false, NO_LIFE_LEFT_READING),
        "another people's is not ours"
    );
}

// ---------------------------------------------------------------------------------------------
// Bench tools stay with their band (#1077)
// ---------------------------------------------------------------------------------------------

const BONE_AWL: &str = "bone_awl";
/// The opening life of an idle bench tool in the open (`weathering.bench_tool_open_life_turns`).
const BENCH_TOOL_LIFE: f32 = 120.0;

/// **AN IDLE BENCH TOOL WEARS 1/120 OF A UNIT A TURN, AND NO STOREHOUSE ROOFS IT**: the band's own
/// store, with room, shelters the spears beside it and not the awl; a tribe's store likewise.
#[test]
fn an_idle_bench_tool_wears_at_its_own_life_and_no_storehouse_roofs_it() {
    let (mut app, band) = world();
    app.world
        .get_mut::<BandEquipment>(band)
        .unwrap()
        .stock(BONE_AWL, 1, SPEAR_TIER, None);
    raise_storehouse(&mut app, camp(), Some(BandId(OWNER)));
    weather(&mut app);
    let awl = line(&app, OWNER, BONE_AWL);
    assert_eq!(awl.sheltered, 0.0, "the store beside it takes no tool");
    assert_eq!(awl.open, 1.0);
    assert!(
        (awl.lost - 1.0 / BENCH_TOOL_LIFE).abs() < EPSILON * 0.1,
        "one unit loses 1/120 a turn: {}",
        awl.lost
    );
    assert_eq!(
        line(&app, OWNER, SPEARS).sheltered,
        TEN as f32,
        "liveness: the same store roofs the spears"
    );
    assert_eq!(sheltered_in(&app, camp(), BONE_AWL), 0.0);
}

/// The same for a tribe's storehouse.
#[test]
fn a_tribe_storehouse_roofs_no_bench_tool() {
    let (mut app, one, _two, _) = tribe_with_two_spear_bands();
    app.world
        .get_mut::<BandEquipment>(one)
        .unwrap()
        .stock(BONE_AWL, 2, SPEAR_TIER, None);
    weather(&mut app);
    assert_eq!(line(&app, OWNER, BONE_AWL).sheltered, 0.0);
    assert_eq!(line(&app, OWNER, BONE_AWL).open, 2.0);
    assert_eq!(sheltered_in(&app, camp(), BONE_AWL), 0.0);
    assert_eq!(line(&app, OWNER, SPEARS).sheltered, TEN as f32, "liveness");
}

/// A hex `steps` east of the camp.
fn east_of_camp(steps: u32) -> UVec2 {
    UVec2::new(CAMP.0 + steps, CAMP.1)
}

/// **A TRIBE'S STOREHOUSE ROOFS A MEMBER AT THE TRIBE'S REACH, NOT PAST IT**: a member 5 tiles out
/// (`reach_tiles_in_tribe`) is roofed, past a band's own 3; one tile further is not.
#[test]
fn a_tribe_storehouse_roofs_a_member_at_the_tribes_reach_and_not_past_it() {
    let supply = {
        let (app, _) = world();
        app.world
            .resource::<core_sim::SupplyNetworkConfigHandle>()
            .get()
    };
    let (band_reach, tribe_reach) = (supply.reach_tiles, supply.tribe_store_reach());
    assert!(tribe_reach > band_reach, "liveness: the tribe's is wider");
    for (steps, roofed) in [
        (band_reach + 1, true),
        (tribe_reach, true),
        (tribe_reach + 1, false),
    ] {
        let (mut app, one) = world();
        let two = spear_band(&mut app, NEIGHBOUR, camp());
        let tribe = found_tribe(&mut app, one, &[OWNER, NEIGHBOUR]);
        raise_tribe_storehouse(&mut app, camp(), tribe);
        stand_on(&mut app, two, east_of_camp(steps));
        weather(&mut app);
        let sheltered = line(&app, NEIGHBOUR, SPEARS).sheltered;
        if roofed {
            assert_eq!(sheltered, TEN as f32, "{steps} tiles out is roofed");
        } else {
            assert_eq!(
                sheltered, 0.0,
                "{steps} tiles out is past the tribe's reach"
            );
        }
    }
}

// ---------------------------------------------------------------------------------------------
// How much of its life a falling-in store has left (`storeLifeLeft`)
// ---------------------------------------------------------------------------------------------

/// The shares of the keeping bill paid in the claim below: none (the whole bill unpaid) and half.
const PAID_SHARES: [f32; 2] = [0.0, 0.5];
/// What `storeLifeLeft` reads for the claim's half-way mark.
const HALF_LIFE: f32 = 0.5;

/// **A STORE'S LIFE LEFT FALLS MONOTONICALLY TO NOTHING OVER ITS WHOLE FALL**, a pit, a granary (through
/// its own rung and then the pit's) and a storehouse alike, at the whole bill unpaid and half paid. The
/// build fraction at the half-way mark is printed for the record.
#[test]
fn a_stores_life_left_falls_monotonically_over_its_whole_fall() {
    let cases: [(BranchId, &str); 3] = [
        (food_stores(), "storage_pit"),
        (food_stores(), "granary"),
        (goods_stores(), "storehouse"),
    ];
    for (branch, rung_name) in cases {
        for paid in PAID_SHARES {
            let (mut app, _band) = world();
            let ladder = app.world.resource::<LadderConfigHandle>().get();
            let keeping = app
                .world
                .resource::<DemographicsConfigHandle>()
                .get()
                .keeping
                .clone();
            let rung = RungId::new(branch, rung_name);
            let (base, width) = tile_rung_span(rung, &ladder);
            {
                let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
                let store = registry.place_owned(
                    camp(),
                    branch,
                    FACTION,
                    Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
                    &ladder,
                );
                store.set_position(base + width, &ladder);
                let basis = store.keeping_basis(&ladder);
                store.upkeep_demanded = Some(basis);
                store.upkeep_supplied = basis * paid;
                if branch == goods_stores() {
                    store.goods_materials.deposit_material(
                        WOOD,
                        core_sim::BandKey(vec![0, 0]),
                        scalar_from_f32(1.0),
                        &Default::default(),
                    );
                } else {
                    store.contents.add_aged("dry", scalar_from_f32(1.0), 0);
                }
            }
            let mut reads = Vec::new();
            let mut half_at = None;
            for _ in 0..MAX_FALL_TURNS {
                let store = app
                    .world
                    .resource::<TileImprovementRegistry>()
                    .get(camp(), branch)
                    .unwrap();
                let Some(life) = core_sim::fixed_store::store_life_left(&keeping, &ladder, store)
                else {
                    break;
                };
                if half_at.is_none() && life <= HALF_LIFE {
                    half_at = Some(store.build_fraction(&ladder));
                }
                reads.push(life);
                app.world
                    .run_system_once(core_sim::tile_improvement::advance_tile_improvements);
            }
            assert!(reads.len() > 2, "{rung_name}: liveness: a fall takes turns");
            assert!(
                reads.windows(2).all(|pair| pair[1] <= pair[0]),
                "{rung_name} at {paid} paid: never rises: {reads:?}"
            );
            assert!(
                reads.iter().all(|life| (0.0..=1.0).contains(life)),
                "{rung_name}: inside 0..1: {reads:?}"
            );
            assert!(
                reads.last().copied().unwrap() < HALF_LIFE / 2.0,
                "{rung_name} at {paid} paid: the last read is near nothing: {reads:?}"
            );
            assert!(
                reads.first().copied().unwrap() > reads.last().copied().unwrap(),
                "{rung_name}: it falls"
            );
            println!("HALF {rung_name} paid={paid}: build_fraction at life 0.5 = {half_at:?}");
        }
    }
}

/// More turns than any shipped store takes to fall in.
const MAX_FALL_TURNS: usize = 400;

/// `storeLifeLeft` of a store unkept from its first turn, and of one with no countdown.
const WHOLE_LIFE_LEFT: f32 = 1.0;
const NO_LIFE_LEFT_READING: f32 = -1.0;

/// A store of `rung` on the camp holding a little, owned by the band, unpaid by `1 - paid`.
fn falling_store(app: &mut App, branch: BranchId, rung_name: &str) -> RungId {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let rung = RungId::new(branch, rung_name);
    let (base, width) = tile_rung_span(rung, &ladder);
    let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
    let store = registry.place_owned(
        camp(),
        branch,
        FACTION,
        Some(core_sim::tile_improvement::StoreOwner::Band(BandId(OWNER))),
        &ladder,
    );
    store.set_position(base + width, &ladder);
    let basis = store.keeping_basis(&ladder);
    store.upkeep_demanded = Some(basis);
    store.upkeep_supplied = 0.0;
    if branch == goods_stores() {
        store.goods_materials.deposit_material(
            WOOD,
            core_sim::BandKey(vec![0, 0]),
            scalar_from_f32(1.0),
            &Default::default(),
        );
    } else {
        store.contents.add_aged("dry", scalar_from_f32(1.0), 0);
    }
    rung
}

/// Pay the store's whole keeping bill (`kept`) or none of it for the coming turn.
fn pay_keeping(app: &mut App, branch: BranchId, kept: bool) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let mut registry = app.world.resource_mut::<TileImprovementRegistry>();
    let store = registry.get_mut(camp(), branch).unwrap();
    let basis = store.keeping_basis(&ladder);
    store.upkeep_demanded = Some(basis);
    store.upkeep_supplied = if kept { basis } else { 0.0 };
}

/// What `storeLifeLeft` reads for the store on the camp now.
fn life_left(app: &App, branch: BranchId) -> Option<f32> {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let keeping = app.world.resource::<DemographicsConfigHandle>().get();
    core_sim::fixed_store::store_life_left(
        &keeping.keeping,
        &ladder,
        app.world
            .resource::<TileImprovementRegistry>()
            .get(camp(), branch)
            .unwrap(),
    )
}

fn decay_one_turn(app: &mut App) {
    app.world
        .run_system_once(core_sim::tile_improvement::advance_tile_improvements);
}

/// The life left the claim below runs a storehouse down to, and how far a kept turn may move it.
const RUN_DOWN_TO: f32 = 0.4;
const RUN_DOWN_SLACK: f32 = 0.05;

/// **KEPT ONE TURN AND ABANDONED AGAIN, A STORE READS WHERE IT STOOD**, not as a fresh fall: a
/// storehouse run down to about 40%, paid in full for a turn (its neglect resets, it stays half
/// fallen), then unpaid again reads about 0.4 and never jumps up.
#[test]
fn a_store_kept_for_a_turn_and_abandoned_again_reads_where_it_stood() {
    let (mut app, _band) = world();
    falling_store(&mut app, goods_stores(), "storehouse");
    let mut life = 1.0;
    while life > RUN_DOWN_TO {
        decay_one_turn(&mut app);
        life = life_left(&app, goods_stores()).expect("a falling store reads");
    }
    let before = life;
    pay_keeping(&mut app, goods_stores(), true);
    decay_one_turn(&mut app);
    pay_keeping(&mut app, goods_stores(), false);
    // The turn it is kept it owes nothing: no countdown, and no reading.
    let mut reads = Vec::new();
    for _ in 0..MAX_FALL_TURNS {
        let Some(read) = life_left(&app, goods_stores()) else {
            break;
        };
        reads.push(read);
        decay_one_turn(&mut app);
    }
    assert!(
        (reads[0] - before).abs() < RUN_DOWN_SLACK,
        "abandoned again it reads where it stood ({before}): {reads:?}"
    );
    assert!(
        reads[0] < RUN_DOWN_TO + RUN_DOWN_SLACK,
        "never jumps up: {reads:?}"
    );
    assert!(
        reads.windows(2).all(|pair| pair[1] <= pair[0]),
        "and keeps falling: {reads:?}"
    );
}

/// **A PIT REPAIRED TO WHOLE AFTER FALLING FROM A GRANARY IS A WHOLE PIT**: once the granary's rung is
/// lost and the pit is raised back to its top, the origin is cleared, so abandoned again it reads 1.
#[test]
fn a_pit_repaired_after_falling_from_a_granary_reads_whole_when_abandoned_again() {
    let (mut app, _band) = world();
    let granary = falling_store(&mut app, food_stores(), "granary");
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let pit = RungId::new(food_stores(), "storage_pit");
    let mut fell = false;
    for _ in 0..MAX_FALL_TURNS {
        decay_one_turn(&mut app);
        let store = app
            .world
            .resource::<TileImprovementRegistry>()
            .get(camp(), food_stores())
            .unwrap();
        if store.peak_rung == Some(pit) {
            assert_eq!(
                store.fell_from,
                Some(granary),
                "the fall remembers where it began though the peak is lowered"
            );
            fell = true;
            break;
        }
    }
    assert!(
        fell,
        "liveness: the granary's rung is lost and the peak lowered to the pit"
    );
    let (base, width) = tile_rung_span(pit, &ladder);
    // The pit decays a little further, then the crew raises it back to its top.
    for _ in 0..PIT_RUN_DOWN_TURNS {
        decay_one_turn(&mut app);
    }
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .get_mut(camp(), food_stores())
        .unwrap()
        .set_position(base + width, &ladder);
    pay_keeping(&mut app, food_stores(), false);
    assert_eq!(
        life_left(&app, food_stores()),
        Some(1.0),
        "a repaired pit abandoned again is whole"
    );
}

/// Turns the fallen pit decays before its repair finishes.
const PIT_RUN_DOWN_TURNS: usize = 5;
