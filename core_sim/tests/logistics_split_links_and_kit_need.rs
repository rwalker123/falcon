//! **Two playtest bugs on Logistics L1 (#1075)**, both asserted on the ENCODED frame.
//!
//! - **A band split off this turn is in reach of its parent at once.** The split writes a full tie
//!   and the two stand on one hex, but the links were rebuilt only in the turn's Logistics stage, so
//!   until End Turn the frame published no link and `supply_move` refused the parent.
//! - **A kit's need is what the work would use against an unlimited shelf**, not the crews the deal
//!   seats bare-handed: a band with no spears seats about one hunter per hunt, and read "short 2"
//!   when its six workers would all take a spear.

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::*;

use core_sim::{
    balance_supply_networks, build_test_app, recapture_snapshot_in_place, run_turn,
    split_band_from_parent, BandBench, BandEquipment, BandId, FactionId, LaborAllocation,
    LaborTarget, PopulationCohort, ResidentBand, Scalar, SettleConfig, SnapshotHistory,
    ViewerFaction,
};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const PLAYER: FactionId = FactionId(0);
/// Workers the parent is set to, and the half that splits off.
const PARENT_WORKERS: f32 = 24.0;
const SPLINTER_WORKERS: u32 = 6;
/// The item a hunt kit is made of, and the good the first test moves.
const SPEARS: &str = "spears";
const FOOD_GOOD: &str = "food";
/// Units of food the move asks for.
const MOVE_AMOUNT: u32 = 1;

fn permissive_settle() -> SettleConfig {
    SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    }
}

fn home_band(app: &mut App) -> (Entity, BandId) {
    app.world
        .query_filtered::<(Entity, &BandId), With<ResidentBand>>()
        .iter(&app.world)
        .min_by_key(|(_, id)| **id)
        .map(|(entity, id)| (entity, *id))
        .expect("the world opens with a band")
}

fn entity_of(app: &mut App, band: BandId) -> Entity {
    app.world
        .query::<(Entity, &BandId)>()
        .iter(&app.world)
        .find(|(_, id)| **id == band)
        .map(|(entity, _)| entity)
        .expect("the band is alive")
}

/// One band's published row, read through `read` off the encoded frame of a fresh recapture.
fn published<R>(app: &mut App, band: BandId, read: impl Fn(fb::PopulationCohortState) -> R) -> R {
    app.world.insert_resource(ViewerFaction(PLAYER));
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let row = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .population()
        .and_then(|section| section.populations())
        .expect("populations are published")
        .iter()
        .find(|row| row.bandId() == band.0)
        .unwrap_or_else(|| panic!("band {} publishes a row", band.0));
    read(row)
}

fn linked_to(app: &mut App, band: BandId, other: BandId) -> bool {
    published(app, band, |row| {
        row.poolingLinks()
            .is_some_and(|links| links.iter().any(|link| link.bandId() == other.0))
    })
}

#[test]
fn a_band_split_this_turn_is_linked_to_its_parent_before_end_turn() {
    let mut app = build_test_app();
    app.update();
    let (parent, parent_id) = home_band(&mut app);
    assert!(
        app.world
            .resource::<core_sim::SupplyNetworkMembership>()
            .pooling_links_of(parent)
            .is_empty(),
        "fixture: a lone band has no link before the split"
    );

    let split = split_band_from_parent(
        &mut app.world,
        parent,
        SPLINTER_WORKERS,
        &permissive_settle(),
    )
    .expect("the split is admitted");
    let child_id = split.band;
    let child = entity_of(&mut app, child_id);

    // The encoded frame, with no turn run since the split: both ends name each other.
    assert!(
        linked_to(&mut app, parent_id, child_id),
        "the parent's published links name the splinter"
    );
    assert!(
        linked_to(&mut app, child_id, parent_id),
        "the splinter's published links name the parent"
    );

    // The verb the sheet offers is accepted before End Turn.
    let moved = core_sim::logistics_commands::apply_supply_move(
        &mut app.world,
        PLAYER,
        parent_id,
        child_id,
        FOOD_GOOD,
        MOVE_AMOUNT,
    );
    assert!(moved.is_ok(), "supply_move parent -> splinter: {moved:?}");

    // **LIVENESS**: the link is real, not a verb that accepts anything. Walk the splinter off to
    // the far side of the map and let the turn's own pass re-form the links: both the published
    // link and the verb go.
    let far = {
        let at = app
            .world
            .get::<PopulationCohort>(parent)
            .expect("cohort")
            .home;
        let at = app.world.get::<core_sim::Tile>(at).expect("tile").position;
        let width = app
            .world
            .resource::<core_sim::SimulationConfig>()
            .grid_size
            .x;
        app.world
            .resource::<core_sim::TileRegistry>()
            .index((at.x + width / 2) % width, at.y)
            .expect("the far tile is on the map")
    };
    {
        let mut cohort = app
            .world
            .get_mut::<PopulationCohort>(child)
            .expect("cohort");
        cohort.current_tile = far;
        cohort.home = far;
    }
    app.world.run_system_once(balance_supply_networks);
    assert!(
        !linked_to(&mut app, parent_id, child_id),
        "far apart, the pair is no longer linked"
    );
    let refused = core_sim::logistics_commands::apply_supply_move(
        &mut app.world,
        PLAYER,
        parent_id,
        child_id,
        FOOD_GOOD,
        MOVE_AMOUNT,
    );
    assert!(refused.is_err(), "out of reach, the move is refused");
}

/// A fill to a band with no pooling link at all is refused, naming the reach; with a link it is
/// taken (even when nobody can spare).
#[test]
fn a_fill_to_an_unlinked_band_is_refused_and_a_linked_one_is_taken() {
    let mut app = build_test_app();
    app.update();
    let (parent, parent_id) = home_band(&mut app);
    let refused =
        core_sim::logistics_commands::apply_supply_fill(&mut app.world, PLAYER, parent_id, None);
    let message = refused.expect_err("a lone band has nobody in reach");
    assert!(message.contains("within reach"), "got: {message}");

    let split = split_band_from_parent(
        &mut app.world,
        parent,
        SPLINTER_WORKERS,
        &permissive_settle(),
    )
    .expect("the split is admitted");
    let taken =
        core_sim::logistics_commands::apply_supply_fill(&mut app.world, PLAYER, split.band, None);
    assert!(taken.is_ok(), "a linked band's fill is taken: {taken:?}");
}

/// The Stillwater shape: a leaderless splinter of six workers on two hunts, with no spears, beside a
/// linked band that holds them. Returns `(parent id, child id)`.
fn stillwater(app: &mut App) -> (BandId, BandId) {
    app.update();
    run_turn(app);
    let (parent, parent_id) = home_band(app);
    {
        let mut cohort = app
            .world
            .get_mut::<PopulationCohort>(parent)
            .expect("cohort");
        cohort.working = Scalar::from_f32(PARENT_WORKERS);
        cohort.sync_size();
    }
    let split = split_band_from_parent(
        &mut app.world,
        parent,
        SPLINTER_WORKERS,
        &permissive_settle(),
    )
    .expect("the split is admitted");
    let child = entity_of(app, split.band);
    // Two hunts on the herds nearest the camp.
    let camp = {
        let tile = app
            .world
            .get::<PopulationCohort>(child)
            .expect("cohort")
            .current_tile;
        app.world
            .get::<core_sim::Tile>(tile)
            .expect("tile")
            .position
    };
    let mut herds: Vec<(u32, String)> = app
        .world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .filter(|herd| !herd.id.starts_with("pred_"))
        .map(|herd| {
            let at = herd.position();
            (
                at.x.abs_diff(camp.x) + at.y.abs_diff(camp.y),
                herd.id.clone(),
            )
        })
        .collect();
    herds.sort();
    assert!(herds.len() >= 2, "fixture: two herds to hunt");
    {
        let mut allocation = app
            .world
            .get_mut::<LaborAllocation>(child)
            .expect("the splinter's allocation");
        for (_, fauna_id) in herds.iter().take(2) {
            allocation.set_assignment(
                LaborTarget::Hunt {
                    fauna_id: fauna_id.clone(),
                    floor: 0.0,
                    move_with_herd: false,
                    leave_kill: false,
                },
                SPLINTER_WORKERS,
                SPLINTER_WORKERS,
                None,
            );
        }
    }
    // No spears on the splinter; the parent holds a full shelf.
    app.world.entity_mut(child).insert(BandEquipment::default());
    app.world.run_system_once(balance_supply_networks);
    core_sim::yield_seed::restaff_and_reseed(&mut app.world, child);
    // A turn settles the rows at the bare-handed crews; then the band is bare again.
    run_turn(app);
    app.world.entity_mut(child).insert(BandEquipment::default());
    (parent_id, split.band)
}

#[test]
fn a_leaderless_bands_kit_short_is_what_its_work_would_use_not_what_is_seated() {
    let mut app = build_test_app();
    let (parent_id, child_id) = stillwater(&mut app);
    let child = entity_of(&mut app, child_id);

    let want = core_sim::staffing::band_work_kit_need(&app.world, child)
        .expect("the splinter has a plan")
        .item_units
        .get(SPEARS)
        .copied()
        .unwrap_or(0);
    // What the crews seated bare-handed would have read: the settled take rows alone.
    let equipment = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get();
    let seated = core_sim::logistics_pass::world_hands_over(
        &app.world,
        child,
        &equipment,
        &Default::default(),
    )
    .hands
    .get(SPEARS)
    .copied()
    .unwrap_or(0.0) as u32;
    assert!(
        want > 0,
        "**LIVENESS**: the plan wants spears for the two hunts"
    );
    let short = published(&mut app, child_id, |row| {
        row.storeRows().and_then(|rows| {
            rows.iter()
                .find(|store| store.good() == Some(SPEARS))
                .map(|store| (store.short(), store.hands(), store.shortBeforeBench()))
        })
    })
    .expect("the sheet has a spears row");
    assert_eq!(
        short.1 as u32, want,
        "the published hands are the plan's spear want"
    );
    assert_eq!(
        short.0, want,
        "with no spears held and none coming, the short is the whole want"
    );
    assert_eq!(
        short.2, short.0,
        "the bench makes nothing here, so the short before it is the short"
    );
    assert!(
        want > seated,
        "the want ({want}) is more than the crews seated now ({seated})"
    );
    assert_ne!(parent_id, child_id);
}

/// **A UNIT THE BENCH FINISHED THIS TURN IS NEITHER STOCK NOR COMING YET.** `advance_crafting` parks
/// it on `BandBench::finished` and `deliver_bench_output` stocks it at the top of the next turn, and the
/// capture falls in between: its order is retired (nothing is `coming`) and the shelf does not hold it.
/// The frame read "short 3" for a band whose three spears were made, and a fill answered it.
#[test]
fn a_unit_finished_this_turn_and_parked_still_covers_the_short() {
    let mut app = build_test_app();
    let (_, child_id) = stillwater(&mut app);
    let child = entity_of(&mut app, child_id);
    let want = core_sim::staffing::band_work_kit_need(&app.world, child)
        .expect("the splinter has a plan")
        .item_units
        .get(SPEARS)
        .copied()
        .unwrap_or(0);
    assert!(want > 0, "**LIVENESS**: the plan wants spears");
    let row = |app: &mut App| {
        published(app, child_id, |row| {
            row.storeRows().and_then(|rows| {
                rows.iter()
                    .find(|store| store.good() == Some(SPEARS))
                    .map(|store| (store.stock(), store.short(), store.shortBeforeBench()))
            })
        })
        .expect("the sheet has a spears row")
    };
    // The frame before anything is made: the whole want is short.
    assert_eq!(row(&mut app), (0.0, want, want));

    // The finishing turn: the order is retired, the units are parked, the shelf is still empty.
    let tier = {
        let equipment = app
            .world
            .resource::<core_sim::EquipmentConfigHandle>()
            .get();
        equipment
            .item(SPEARS)
            .expect("spears are on the roster")
            .default_tier()
            .id
            .clone()
    };
    if app.world.get::<BandBench>(child).is_none() {
        app.world.entity_mut(child).insert(BandBench::default());
    }
    app.world
        .get_mut::<BandBench>(child)
        .expect("the splinter has a bench")
        .finished
        .push(core_sim::FinishedBatch {
            item: SPEARS.to_string(),
            count: want,
            tier,
            grade: None,
        });
    let (stock, short, before_bench) = row(&mut app);
    assert_eq!(stock, 0.0, "the stock shown is the real stock");
    assert_eq!(short, 0, "the parked units cover the short");
    assert_eq!(before_bench, 0, "and the short before the bench");

    // **LIVENESS**: a fill on that frame is refused, not sized to the whole want.
    let filled = core_sim::logistics_commands::apply_supply_fill(
        &mut app.world,
        PLAYER,
        child_id,
        Some(SPEARS),
    );
    assert!(
        matches!(filled, Err(_) | Ok(0)),
        "a fill on the finishing frame is refused or sized 0: {filled:?}"
    );
}
