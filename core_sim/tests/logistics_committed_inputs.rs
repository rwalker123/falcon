//! **A bench order's and a build's whole remaining need is what a band is short of** (#1079, part A),
//! on the shipped path: the published stores row, the leaderless band's `supply_fill`, the pass's
//! delivery, and the order that then runs.

use bevy::prelude::*;

use core_sim::logistics_commands::{apply_supply_fill, world_band_goods};
use core_sim::{
    build_test_app, run_turn, split_band_from_parent, BandBench, BandId, MaterialsConfig,
    PopulationCohort, ResidentBand, Scalar, SettleConfig,
};

const CLUBS: &str = "clubs";
const BONE: &str = "bone";
const HIDE: &str = "hide";
/// Clubs ordered: a club's 0.3 bone, so the child's bare-handed bench draws 3 bone.
const CLUBS_ORDERED: u32 = 10;
const BONE_THE_ORDER_DRAWS: f32 = 3.0;
/// What the same order draws at the parent's tier (it holds a bench tool the child lacks).
const BONE_AT_THE_PARENTS_TIER: f32 = 2.0;
const MID_READING: f32 = 0.5;
const PARENT_WORKERS: f32 = 24.0;
const CHILD_WORKERS: u32 = 6;
const PLENTY: f32 = 40.0;

fn deposit(app: &mut App, band: Entity, material: &str, amount: f32) {
    let materials = MaterialsConfig::builtin();
    let readings: std::collections::BTreeMap<String, f32> = materials
        .material(material)
        .expect("the shipped table carries the material")
        .characteristics
        .iter()
        .map(|axis| (axis.clone(), MID_READING))
        .collect();
    let key = materials
        .band_key(material, &readings)
        .expect("a reading on every axis keys");
    app.world
        .get_mut::<PopulationCohort>(band)
        .expect("a band")
        .stores
        .deposit_material(material, key, core_sim::scalar_from_f32(amount), &readings);
}

fn stock(app: &App, band: Entity, material: &str) -> f32 {
    app.world
        .get::<PopulationCohort>(band)
        .expect("a band")
        .stores
        .material_total(material)
        .to_f32()
}

/// A parent holding plenty of bone and hide, and a leaderless child with a clubs order and no bone.
fn parent_and_child() -> (App, Entity, Entity) {
    let mut app = build_test_app();
    app.update();
    let parent = app
        .world
        .query_filtered::<Entity, With<ResidentBand>>()
        .iter(&app.world)
        .next()
        .expect("a band");
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(parent).unwrap();
        cohort.working = Scalar::from_f32(PARENT_WORKERS);
        cohort.sync_size();
    }
    let split = split_band_from_parent(
        &mut app.world,
        parent,
        CHILD_WORKERS,
        &SettleConfig {
            min_founding_workers: 1,
            parent_min_workers: 0,
        },
    )
    .expect("a stocked parent can split");
    let child = app
        .world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, id)| **id == split.band)
        .map(|(entity, _)| entity)
        .expect("the split's band");
    deposit(&mut app, parent, BONE, PLENTY);
    deposit(&mut app, parent, HIDE, PLENTY);
    deposit(&mut app, child, HIDE, PLENTY);
    let mut bench = BandBench::default();
    bench.enqueue(CLUBS, CLUBS_ORDERED);
    app.world.entity_mut(child).insert(bench);
    (app, parent, child)
}

/// **A leaderless band's order short of bone reads short, and `supply_fill` delivers it**: the row says
/// 3 short and 3 committed, the fill queues a move, the bone arrives on the turn, and the order runs.
#[test]
fn a_leaderless_benchs_missing_bone_is_filled_and_the_order_runs() {
    let (mut app, parent, child) = parent_and_child();
    let row = world_band_goods(&app.world, child)
        .remove(BONE)
        .expect("a material with committed need has a row though none is held");
    assert_eq!(row.inputs.committed, BONE_THE_ORDER_DRAWS);
    let held = stock(&app, child, BONE);
    assert_eq!(
        row.short,
        (BONE_THE_ORDER_DRAWS - held).ceil() as u32,
        "short by the whole draw less the {held} bone it already holds"
    );
    let child_id = *app.world.get::<BandId>(child).unwrap();
    let faction = app.world.get::<PopulationCohort>(child).unwrap().faction;
    let queued = apply_supply_fill(&mut app.world, faction, child_id, Some(BONE))
        .expect("the fill is accepted");
    assert!(queued > 0, "liveness: a move was queued");
    let before = stock(&app, parent, BONE);
    run_turn(&mut app);
    assert!(stock(&app, parent, BONE) < before, "the giver's bone left");
    let bench = app.world.get::<BandBench>(child).unwrap();
    let ran = bench
        .orders
        .iter()
        .any(|order| order.made > 0 || !order.items.is_empty())
        || !bench.finished.is_empty();
    assert!(
        ran || stock(&app, child, BONE) > 0.0,
        "the order has its bone"
    );
    assert!(ran, "the order ran once the bone arrived");
}

/// **A giver keeps what its own queue needs**: a leaderless parent with its own clubs order and the
/// bone for exactly it can give nothing of that bone away.
#[test]
fn a_giver_keeps_what_its_own_queue_needs() {
    let (mut app, parent, _child) = parent_and_child();
    let mut bench = BandBench::default();
    bench.enqueue(CLUBS, CLUBS_ORDERED);
    app.world.entity_mut(parent).insert(bench);
    let free = world_band_goods(&app.world, parent)
        .remove(BONE)
        .expect("the parent's bone row")
        .give_slipping;
    assert_eq!(
        free as f32,
        PLENTY - BONE_AT_THE_PARENTS_TIER,
        "the order's bone is held back, the rest can go"
    );
}

/// **A build that is already drawing is not counted twice**: the declared build's whole remaining pile is `committed`, and
/// the draw it made last turn raises only the row's SHOWN use - never `committed`, never the asked figures.
#[test]
fn a_build_already_drawing_is_counted_once() {
    use core_sim::{
        BuildDeclaration, BuildJob, BuildSource, LaborAllocation, LadderConfig, SourceKind,
        TileImprovementRegistry,
    };
    const DRAW: f32 = 1.5;
    let (mut app, _parent, child) = parent_and_child();
    let ladder = LadderConfig::builtin();
    let (branch, rung, material) = ladder
        .branches_of(SourceKind::Tile)
        .find_map(|branch| {
            ladder.rungs_of(branch).into_iter().find_map(|rung| {
                rung.build_materials()
                    .next()
                    .map(|(material, _)| (branch, rung.rung_id(), material.to_string()))
            })
        })
        .expect("a tile rung asks for a material");
    let tile = UVec2::new(3, 3);
    let faction = app.world.get::<PopulationCohort>(child).unwrap().faction;
    app.world
        .resource_mut::<TileImprovementRegistry>()
        .place_owned(tile, branch, faction, None, &ladder);
    app.world
        .get_mut::<LaborAllocation>(child)
        .expect("an allocation")
        .builds = vec![BuildDeclaration {
        source: BuildSource::Tile { tile, branch },
        declared: BuildJob::Climb(rung),
    }];
    let row = |app: &App| {
        world_band_goods(&app.world, child)
            .remove(&material)
            .expect("the build's material has a row")
    };
    let idle = row(&app);
    assert!(
        idle.inputs.committed > 0.0,
        "liveness: the build owes a pile"
    );
    app.world
        .get_mut::<LaborAllocation>(child)
        .unwrap()
        .last_build_material_draw
        .insert(material.clone(), DRAW);
    let drawing = row(&app);
    assert_eq!(
        drawing.inputs.committed, idle.inputs.committed,
        "the draw is not added to the pile it comes out of"
    );
    assert_eq!(drawing.inputs.asked_use, idle.inputs.asked_use);
    assert!(
        drawing.inputs.use_per_turn > idle.inputs.use_per_turn,
        "the row still SHOWS the draw"
    );
}
