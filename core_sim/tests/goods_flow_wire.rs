//! **What each good is made and used by, per turn** (`StoreRowState.made` / `used`, issue #1156),
//! read off the encoded frame.
//!
//! The shown figures (`usePerTurn`, `net`, run-out) count what the bench takes in and makes; what the
//! logistics pass asks for and moves does not.

use std::collections::BTreeMap;

use bevy::app::App;
use bevy::prelude::{Entity, With};

use core_sim::{
    build_test_app, logistics::LogisticsState, recapture_snapshot_in_place, run_turn,
    save::encode_save, save::load_save, scalar_from_f32, split_band_from_parent, BandBench,
    BandEquipment, BandId, BandLeader, BandLeadership, BenchCrew, BenchOrder,
    EquipmentConfigHandle, LeaderKind, MaterialsConfigHandle, PopulationCohort, ResidentBand,
    SettleConfig, SnapshotHistory, ViewerFaction, WearQuantum,
};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const HIDE: &str = "hide";
const WOOD: &str = "wood";
const FIBRE: &str = "fibre";
const HURDLES: &str = "hurdles";
const SLED_RECIPE: &str = "sled";
const HURDLES_RECIPE: &str = "hurdles";
const SPEARS: &str = "spears";

const BENCH: &str = "bench";
const WORK: &str = "work";
const FIGHTING: &str = "fighting";
const MADE_SOURCES: [&str; 2] = [WORK, BENCH];
const USED_SOURCES: [&str; 9] = [
    "people", "herds", BENCH, "upkeep", "roads", "builds", WORK, FIGHTING, "weather",
];

/// Enough of each input that no run below meets a shortage.
const PLENTY: f32 = 100.0;
const A_FEW: f32 = 5.0;
const NEIGHBOURS_SHARE: f32 = 3.0;
const PARENT_WORKERS: f32 = 24.0;
const CHILD_WORKERS: u32 = 6;
const MID_READING: f32 = 0.5;
/// More units than any run below finishes.
const A_LONG_ORDER: u32 = 50;
const CREW: u32 = 2;
/// Turns a real world is run before its rows are checked.
const TURNS: u32 = 4;
/// `f32` sums of published figures.
const TOLERANCE: f32 = 1e-3;
/// Strikes charged by hunting and by battle.
const HUNT_STRIKES: f32 = 3.0;
const BATTLE_STRIKES: f32 = 5.0;
const SPEARS_HELD: u32 = 6;

#[derive(Debug, Clone, PartialEq)]
struct Row {
    group: String,
    stock: f32,
    used_per_turn: f32,
    net: f32,
    runout: f32,
    made: Vec<(String, f32)>,
    used: Vec<(String, f32)>,
    asked: Asked,
}

/// The figures the pass acts on.
#[derive(Debug, Clone, PartialEq)]
struct Asked {
    short: u32,
    short_before_bench: u32,
    urgency: u8,
    give: (u32, u32, u32),
    committed: f32,
}

impl Row {
    fn made_by(&self, source: &str) -> f32 {
        part(&self.made, source)
    }

    fn used_by(&self, source: &str) -> f32 {
        part(&self.used, source)
    }
}

fn part(flows: &[(String, f32)], source: &str) -> f32 {
    flows
        .iter()
        .filter(|(name, _)| name == source)
        .map(|(_, amount)| amount)
        .sum()
}

struct Frame {
    /// Every band's stores rows, by band id then good.
    rows: BTreeMap<(u64, String), Row>,
    /// Every band's open asks as `(band, good, want, urgency, runout bits)`.
    asks: Vec<(u64, String, u32, u8, u32)>,
    stock_warning: (f32, f32, f32),
}

fn flow(flow: fb::GoodFlowState<'_>) -> (String, f32) {
    (flow.source().unwrap_or("").to_string(), flow.amount())
}

/// A fresh recapture, read back off the encoded bytes.
fn frame(app: &mut App) -> Frame {
    let faction = app
        .world
        .query_filtered::<&PopulationCohort, With<ResidentBand>>()
        .iter(&app.world)
        .next()
        .expect("a band")
        .faction;
    app.world.insert_resource(ViewerFaction(faction));
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let world = envelope.payload_as_snapshot().expect("a snapshot");
    let mut rows = BTreeMap::new();
    let mut asks = Vec::new();
    for band in world
        .population()
        .and_then(|section| section.populations())
        .expect("populations are published")
    {
        for row in band.storeRows().into_iter().flatten() {
            rows.insert(
                (band.bandId(), row.good().unwrap_or("").to_string()),
                Row {
                    group: row.group().unwrap_or("").to_string(),
                    stock: row.stock(),
                    used_per_turn: row.usePerTurn(),
                    net: row.net(),
                    runout: row.runout(),
                    made: row.made().into_iter().flatten().map(flow).collect(),
                    used: row.used().into_iter().flatten().map(flow).collect(),
                    asked: Asked {
                        short: row.short(),
                        short_before_bench: row.shortBeforeBench(),
                        urgency: row.urgency(),
                        give: (row.giveHungry(), row.giveSlipping(), row.giveRoutine()),
                        committed: row.committed(),
                    },
                },
            );
        }
        for ask in band.openAsks().into_iter().flatten() {
            asks.push((
                band.bandId(),
                ask.good().unwrap_or("").to_string(),
                ask.want(),
                ask.urgency(),
                ask.runout().to_bits(),
            ));
        }
    }
    let warning = world
        .subsistence()
        .and_then(|section| section.stockWarning())
        .expect("the thresholds are published");
    Frame {
        rows,
        asks,
        stock_warning: (
            warning.dangerTurns(),
            warning.warnTurns(),
            warning.ringTurns(),
        ),
    }
}

fn band_of(app: &mut App) -> (Entity, u64) {
    app.world
        .query_filtered::<(Entity, &BandId), With<ResidentBand>>()
        .iter(&app.world)
        .min_by_key(|(_, id)| **id)
        .map(|(entity, id)| (entity, id.0))
        .expect("the world opens with a band")
}

/// Sets the band's stock of `material` to exactly `amount`.
fn hold(app: &mut App, band: Entity, material: &str, amount: f32) {
    let materials = app.world.resource::<MaterialsConfigHandle>().get();
    let axes = materials
        .material(material)
        .expect("the shipped table carries the material")
        .characteristics
        .clone();
    let readings: BTreeMap<String, f32> = axes
        .iter()
        .map(|axis| (axis.clone(), MID_READING))
        .collect();
    let key = materials
        .band_key(material, &readings)
        .expect("a reading on every axis keys");
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).expect("a band");
    let held = cohort.stores.material_total(material);
    cohort.stores.take_material(material, &axes[0], held);
    if amount > 0.0 {
        cohort
            .stores
            .deposit_material(material, key, scalar_from_f32(amount), &readings);
    }
}

/// A one-turn world whose first band holds every input and works one order of `recipe` with `crew`
/// bare hands.
fn a_bench_of(recipe: &str, crew: u32) -> (App, Entity, u64) {
    let mut app = build_test_app();
    app.update();
    let (band, id) = band_of(&mut app);
    for material in [HIDE, WOOD, FIBRE] {
        hold(&mut app, band, material, PLENTY);
    }
    hold(&mut app, band, HURDLES, 0.0);
    let mut order = BenchOrder::new(recipe, A_LONG_ORDER);
    order.crew = BenchCrew {
        at_tool: 0,
        by_hand: crew,
    };
    app.world
        .get_mut::<BandBench>(band)
        .expect("a spawned band carries a bench")
        .orders = vec![order];
    (app, band, id)
}

fn assert_flows_add_up(frame: &Frame) {
    assert!(!frame.rows.is_empty(), "liveness: the frame has rows");
    for ((band, good), row) in &frame.rows {
        let used: f32 = row.used.iter().map(|(_, amount)| amount).sum();
        let made: f32 = row.made.iter().map(|(_, amount)| amount).sum();
        assert!(
            (used - row.used_per_turn).abs() < TOLERANCE,
            "band {band} {good}: used {:?} sums to {used}, the row says {}",
            row.used,
            row.used_per_turn
        );
        assert!(
            (made - used - row.net).abs() < TOLERANCE,
            "band {band} {good} ({}): made {:?} less used {:?} is not the net {}",
            row.group,
            row.made,
            row.used,
            row.net
        );
        for (sources, known) in [
            (&row.made, MADE_SOURCES.as_slice()),
            (&row.used, USED_SOURCES.as_slice()),
        ] {
            for (source, amount) in sources {
                assert!(known.contains(&source.as_str()), "{good}: {source}");
                assert!(*amount > 0.0, "{good}: only moving sources are listed");
            }
        }
    }
}

#[test]
fn every_row_of_a_worked_world_adds_up() {
    let (mut app, _, id) = a_bench_of(SLED_RECIPE, CREW);
    for _ in 0..TURNS {
        run_turn(&mut app);
    }
    let frame = frame(&mut app);
    assert_flows_add_up(&frame);
    assert!(
        frame.rows[&(id, "provisions".to_string())].used_by("people") > 0.0,
        "liveness: the people eat"
    );
}

#[test]
fn a_bench_of_sleds_uses_hide_and_shortens_its_runout() {
    let (mut app, _, id) = a_bench_of(SLED_RECIPE, 0);
    let idle = frame(&mut app).rows[&(id, HIDE.to_string())].clone();
    let (mut app, _, id) = a_bench_of(SLED_RECIPE, CREW);
    let worked = frame(&mut app);
    assert_flows_add_up(&worked);
    let hide = &worked.rows[&(id, HIDE.to_string())];
    assert_eq!(idle.used_by(BENCH), 0.0);
    assert!(hide.used_by(BENCH) > 0.0, "the bench takes hide: {hide:?}");
    assert_eq!(idle.runout, -1.0, "nothing drains the hide without a crew");
    assert!(
        hide.runout > 0.0,
        "the worked bench runs the hide out: {hide:?}"
    );
}

#[test]
fn hurdles_off_the_bench_show_as_made() {
    let (mut app, _, id) = a_bench_of(HURDLES_RECIPE, CREW);
    let frame = frame(&mut app);
    assert_flows_add_up(&frame);
    let hurdles = &frame.rows[&(id, HURDLES.to_string())];
    assert_eq!(
        hurdles.stock, 0.0,
        "a material only the bench makes has a row"
    );
    assert!(hurdles.made_by(BENCH) > 0.0, "{hurdles:?}");
    assert!(
        (hurdles.net - (hurdles.made_by(BENCH) + hurdles.made_by(WORK) - hurdles.used_per_turn))
            .abs()
            < TOLERANCE
    );
    assert!(hurdles.net > 0.0);
}

/// A chief with a hurdles order, and a second chiefed band split off beside it that can spare a
/// little of the inputs.
fn a_chief_and_a_neighbour(crew: u32) -> (App, Entity, u64) {
    let (mut app, band, id) = a_bench_of(HURDLES_RECIPE, crew);
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("a band")
        .working = scalar_from_f32(PARENT_WORKERS);
    let split = split_band_from_parent(
        &mut app.world,
        band,
        CHILD_WORKERS,
        &SettleConfig {
            min_founding_workers: 1,
            parent_min_workers: 0,
        },
    )
    .expect("the split is admitted");
    let neighbour = app
        .world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, other)| **other == split.band)
        .map(|(entity, _)| entity)
        .expect("the split's band");
    for (led, id) in [(band, 1), (neighbour, 2)] {
        app.world.entity_mut(led).insert(BandLeadership {
            leader: Some(BandLeader {
                id: core_sim::LeaderId(id),
                name: "Orrin".to_string(),
                kind: LeaderKind::Chief,
                since_turn: 0,
            }),
            ..BandLeadership::default()
        });
    }
    // Enough to start an item, far short of the order: the neighbour's little covers only part.
    for material in [HIDE, WOOD] {
        hold(&mut app, band, material, A_FEW);
        hold(&mut app, neighbour, material, NEIGHBOURS_SHARE);
    }
    (app, neighbour, id)
}

/// Crewing the bench changes what the rows show and nothing the pass acts on.
#[test]
fn a_crewed_bench_changes_no_ask_move_or_chiefs_order() {
    let run = |crew: u32| {
        let (mut app, neighbour, id) = a_chief_and_a_neighbour(crew);
        core_sim::logistics_pass::advance_logistics(&mut app.world);
        let neighbour_hide = app
            .world
            .get::<PopulationCohort>(neighbour)
            .expect("a band")
            .stores
            .material_total(HIDE);
        let frame = frame(&mut app);
        let state = app.world.resource::<LogisticsState>().clone();
        (frame, state, neighbour_hide, id)
    };
    let (idle, idle_state, idle_hide, id) = run(0);
    let (worked, worked_state, worked_hide, _) = run(CREW);
    assert!(
        worked.rows[&(id, HIDE.to_string())].used_by(BENCH) > 0.0,
        "liveness: the crew is at work"
    );
    assert!(
        worked_hide < scalar_from_f32(NEIGHBOURS_SHARE),
        "liveness: the pass moved hide"
    );
    assert!(
        worked.asks.iter().any(|ask| ask.1 == HIDE),
        "liveness: an ask stays open"
    );
    for (key, row) in &worked.rows {
        match idle.rows.get(key) {
            Some(before) => {
                assert_eq!(before.asked, row.asked, "{key:?}");
                assert_eq!(before.stock, row.stock, "{key:?}");
            }
            None => assert_eq!(
                (row.asked.short, row.asked.give, row.asked.committed),
                (0, (0, 0, 0), 0.0),
                "a row only the bench makes asks for and gives nothing: {key:?}"
            ),
        }
    }
    assert_eq!(idle_hide, worked_hide);
    assert_eq!(idle.asks, worked.asks);
    assert_eq!(idle_state.open_asks, worked_state.open_asks);
    assert_eq!(idle_state.benches, worked_state.benches);
}

#[test]
fn battle_wear_is_fighting_and_hunting_wear_is_work() {
    let mut app = build_test_app();
    app.update();
    let (band, id) = band_of(&mut app);
    let equipment = app.world.resource::<EquipmentConfigHandle>().get();
    let tier = equipment
        .item(SPEARS)
        .expect("the roster carries spears")
        .default_tier()
        .id
        .clone();
    let mut ledger = BandEquipment::default();
    ledger.stock(SPEARS, SPEARS_HELD, &tier, None);
    ledger.wear_item(&equipment, SPEARS, WearQuantum::Strike, HUNT_STRIKES);
    ledger.wear_item_in_battle(&equipment, SPEARS, WearQuantum::Strike, BATTLE_STRIKES);
    app.world.entity_mut(band).insert(ledger);

    let frame = frame(&mut app);
    assert_flows_add_up(&frame);
    let spears = &frame.rows[&(id, SPEARS.to_string())];
    let fighting = spears.used_by(FIGHTING);
    let work = spears.used_by(WORK);
    assert!(fighting > 0.0 && work > 0.0, "{spears:?}");
    assert!(
        (fighting / work - BATTLE_STRIKES / HUNT_STRIKES).abs() < TOLERANCE,
        "each share is its own strikes: {spears:?}"
    );

    // The split survives a save.
    let ledger = |app: &mut App| {
        let (band, _) = band_of(app);
        let ledger = app.world.get::<BandEquipment>(band).expect("a ledger");
        (ledger.battle_wear_rate(SPEARS), ledger.wear_rate(SPEARS))
    };
    let before = ledger(&mut app);
    assert!(before.0 > 0.0);
    let blob = encode_save(&app.world).expect("the world encodes");
    let (mut loaded, _) = load_save(&blob).expect("the save loads");
    assert_eq!(ledger(&mut loaded), before);
}

#[test]
fn the_stock_warning_levers_are_published() {
    let mut app = build_test_app();
    app.update();
    let levers = core_sim::LogisticsConfig::builtin().stock_warning;
    assert_eq!(
        frame(&mut app).stock_warning,
        (levers.danger_turns, levers.warn_turns, levers.ring_turns)
    );
}
