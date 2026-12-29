//! **Sending a unit - the march** (`.claude/rules/core_sim/battles.md` -> "War between peoples").
//!
//! These drive a real headless world: a drafted unit is sent against another people's band through
//! the command body the server calls, real turns walk it, and the claims that matter to a client
//! are read off the decoded frame.

use std::collections::BTreeMap;

use bevy::prelude::*;
use core_sim::army::march::{
    apply_unit_march, apply_unit_recall, apply_war_party, find_party, unit_supply,
};
use core_sim::army::orders::apply_unit_resize;
use core_sim::army::{
    sync_order_of_battle_world, MarchPhase, OrderOfBattle, UnitId, UnitKind, UnitOrders,
};
use core_sim::battle::orders::apply_unit_battle_order;
use core_sim::battle::{Attacker, Battle, Battles, FrontOrder, GroupKind, GroupOrder, Pursuit};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, split_band_from_parent, BandEquipment,
    BandId, EquipmentConfig, Expedition, ExpeditionMission, FactionId, LaborAllocation,
    LaborAssignment, LaborTarget, LevyCeiling, PopulationCohort, ResidentBand, Scalar,
    SettleConfig, SnapshotHistory, SourcePriority, Tile, TileRegistry, TribeRegistry,
    ViewerFaction, FOOD,
};
use sim_schema::{UnitState, WorldSnapshot};

mod common;
use common::army_rig::{found_tribe, raise_squad};
use common::{flatten_land, set_foot_pace};

const PLAYER: FactionId = FactionId(0);
/// The people the target band belongs to.
const RIVAL: FactionId = FactionId(9);
/// Warriors the player's band stands up.
const WARRIORS: u32 = 10;
/// Warriors drafted into the marching unit.
const DRAFTED: u32 = 8;
/// Working-age people the home band is stocked with (the carry and the draft need room).
const HOME_WORKERS: f32 = 30.0;
/// Workers the rival band is founded with.
const RIVAL_WORKERS: u32 = 5;
/// How far the rival camp is moved from the home camp once the march is launched. At the band
/// walking pace (1 hex a turn) the walk must fit the food the unit can carry (12 turns for
/// `DRAFTED` warriors), with the assembling turn and the standoff beside it.
const FAR_TILES: u32 = 6;
/// Spears the band holds, one per drafted warrior and a few over.
const CLUBS: u32 = 12;
/// The weapon the default request asks for (the best item warriors may wield).
const CLUB: &str = "spears";
/// A bound on the turns any walk below may take.
const MAX_TURNS: u32 = 60;
/// The turns the camp-battle guard test runs: past the first turns, where the chief's gear orders once
/// over-committed the band and the settle trim cut the guard (turn 10 of this rig).
const SIEGE_TURNS: u32 = 20;

struct Rig {
    app: App,
    home: Entity,
    home_id: BandId,
    rival: Entity,
    rival_id: BandId,
    unit: UnitId,
}

fn band_of(app: &mut App, faction: FactionId) -> (Entity, BandId) {
    let mut query = app
        .world
        .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>();
    let (entity, id, _) = query
        .iter(&app.world)
        .find(|(_, _, cohort)| cohort.faction == faction)
        .expect("a band of that people");
    (entity, *id)
}

fn tile_of(app: &App, entity: Entity) -> UVec2 {
    let tile = app
        .world
        .get::<PopulationCohort>(entity)
        .unwrap()
        .current_tile;
    app.world.get::<Tile>(tile).unwrap().position
}

fn move_band(app: &mut App, entity: Entity, to: UVec2) {
    let tile = app
        .world
        .resource::<TileRegistry>()
        .index(to.x, to.y)
        .expect("a tile on the map");
    // The band's whole people moves with it: a tribe's kin band stands beside it.
    let faction = app.world.get::<PopulationCohort>(entity).unwrap().faction;
    let mut query = app
        .world
        .query_filtered::<&mut PopulationCohort, With<ResidentBand>>();
    for mut cohort in query.iter_mut(&mut app.world) {
        if cohort.faction == faction {
            cohort.current_tile = tile;
            cohort.home = tile;
        }
    }
}

/// A tile `FAR_TILES` east of `from`, wrapping on the map's width.
fn far_from(app: &App, from: UVec2) -> UVec2 {
    let width = app.world.resource::<TileRegistry>().width;
    UVec2::new((from.x + FAR_TILES) % width, from.y)
}

fn warrior_row(app: &App, band: Entity) -> u32 {
    app.world
        .get::<LaborAllocation>(band)
        .unwrap()
        .workers_on(&LaborTarget::Warrior)
}

fn working(app: &App, entity: Entity) -> u32 {
    core_sim::available_workers(app.world.get::<PopulationCohort>(entity).unwrap().working)
}

/// The weapons warriors may wield that a holder has, whatever items they are.
fn clubs(app: &App, holder: Entity) -> u32 {
    core_sim::army::march::weapons_held(
        &EquipmentConfig::builtin(),
        app.world.get::<BandEquipment>(holder).unwrap(),
    )
}

fn food(app: &App, entity: Entity) -> f32 {
    app.world
        .get::<PopulationCohort>(entity)
        .unwrap()
        .stores
        .get(FOOD)
        .to_f32()
}

/// A home band with warriors and clubs, a rival band in its camp (so the people knows it), and a
/// drafted unit of [`DRAFTED`] warriors. Nothing has been sent.
fn rig() -> Rig {
    let mut app = build_test_app();
    run_turn(&mut app);
    flatten_land(&mut app.world);
    set_foot_pace(&mut app.world, STRIDE);
    let (home, home_id) = band_of(&mut app, PLAYER);
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(home).unwrap();
        cohort.working = Scalar::from_f32(HOME_WORKERS);
        cohort.sync_size();
        cohort
            .stores
            .add_food("dry", Scalar::from_f32(HOME_WORKERS * 40.0));
    }
    app.world
        .get_mut::<LaborAllocation>(home)
        .unwrap()
        .assignments
        .push(LaborAssignment {
            party: None,
            muster_crew: 0,
            planned_crew: 0,
            scouting_range: 0,
            scouting_reach: 0,
            for_tribe: None,
            scouting_stretch: 1.0,
            max_workers: Some(WARRIORS),
            staffing: Default::default(),
            target: LaborTarget::Warrior,
            workers: WARRIORS,
            kit: None,
            priority: SourcePriority::default(),
        });
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = split_band_from_parent(&mut app.world, home, RIVAL_WORKERS, &settle)
        .expect("the home band can split");
    let rival_id = split.band;
    let rival = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| **id == rival_id)
            .map(|(entity, _)| entity)
            .unwrap()
    };
    app.world
        .get_mut::<PopulationCohort>(rival)
        .unwrap()
        .faction = RIVAL;
    sync_order_of_battle_world(&mut app.world);
    // A turn so the home people's map has seen the rival camp standing in it.
    run_turn(&mut app);
    // Restore the headcount a turn's demography moved, so every count below is exact.
    app.world.get_mut::<PopulationCohort>(home).unwrap().working = Scalar::from_f32(HOME_WORKERS);
    // Stocked last: the turns above would wear or split what was stocked earlier.
    {
        let config = EquipmentConfig::builtin();
        let tier = config
            .item(CLUB)
            .expect("the spears item")
            .default_tier()
            .id
            .clone();
        app.world
            .get_mut::<BandEquipment>(home)
            .unwrap()
            .stock(CLUB, CLUBS, &tier, None);
    }
    // The player is a two-band tribe: its guard is the Squad that stands at home.
    let at = {
        let tile = app
            .world
            .get::<PopulationCohort>(home)
            .unwrap()
            .current_tile;
        app.world.get::<Tile>(tile).unwrap().position
    };
    found_tribe(&mut app.world, PLAYER, home, at);
    let squad = raise_squad(&mut app.world, PLAYER, DRAFTED);
    Rig {
        app,
        home,
        home_id,
        rival,
        rival_id,
        unit: squad,
    }
}

fn march(rig: &mut Rig, food_turns: Option<u32>) -> Result<(), String> {
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.unit.0,
        rig.rival_id.0,
        food_turns,
        None,
    )
    .map(|_| ())
    .map_err(|refusal| refusal.to_string())
}

fn unit_march(app: &App, unit: UnitId) -> Option<core_sim::army::UnitMarch> {
    app.world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|u| u.march.clone())
}

fn frame(app: &mut App) -> WorldSnapshot {
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a captured snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref());
    sim_schema::decode_snapshot_flatbuffer(bytes.as_ref()).expect("the frame decodes")
}

fn unit_row(frame: &WorldSnapshot, unit: UnitId) -> &UnitState {
    frame
        .army
        .iter()
        .find(|row| row.id == unit.0)
        .expect("the unit is on the wire")
}

fn home_row(frame: &WorldSnapshot) -> &UnitState {
    frame
        .army
        .iter()
        .find(|row| row.kind == "root")
        .expect("the people's box")
}

/// Whether a march has got to the camp: it is waiting there, fighting, or has won it.
fn reached(phase: MarchPhase) -> bool {
    phase == MarchPhase::Arrived || phase.is_holding()
}

fn party_of(rig: &mut Rig) -> Option<Entity> {
    find_party(&mut rig.app.world, rig.unit)
}

#[test]
fn a_march_is_refused_where_it_cannot_be_sent() {
    let mut rig = rig();
    // Not the faction's unit: another people names the player's unit.
    let stranger = apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        rig.unit.0,
        rig.rival_id.0,
        None,
        None,
    );
    assert!(stranger.is_err(), "another people's unit is not yours");
    // Not a Squad: the people's box is not sent.
    let home_unit = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|u| u.kind == UnitKind::Root && u.faction == PLAYER)
        .unwrap()
        .id;
    assert!(
        apply_unit_march(
            &mut rig.app.world,
            PLAYER,
            home_unit.0,
            rig.rival_id.0,
            None,
            None
        )
        .is_err(),
        "the people's box is not sent"
    );
    // The target is unknown.
    assert!(
        apply_unit_march(
            &mut rig.app.world,
            PLAYER,
            rig.unit.0,
            u64::MAX - 1,
            None,
            None
        )
        .is_err(),
        "an unknown band is refused"
    );
    // The target is the marching people's own.
    assert!(
        apply_unit_march(
            &mut rig.app.world,
            PLAYER,
            rig.unit.0,
            rig.home_id.0,
            None,
            None
        )
        .is_err(),
        "your own people's band is not an enemy"
    );
    // No warriors.
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.unit)
        .unwrap()
        .warriors = 0;
    assert!(
        march(&mut rig, None).is_err(),
        "a unit of nobody does not march"
    );
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.unit)
        .unwrap()
        .warriors = DRAFTED;
    // Nothing above took anything.
    assert_eq!(warrior_row(&rig.app, rig.home), DRAFTED);
    assert!(unit_march(&rig.app, rig.unit).is_none());
    // Already away: the second order is refused and takes nothing more.
    march(&mut rig, None).expect("the unit marches");
    let before = (warrior_row(&rig.app, rig.home), clubs(&rig.app, rig.home));
    assert!(
        march(&mut rig, None).is_err(),
        "an away unit is already away"
    );
    assert_eq!(
        before,
        (warrior_row(&rig.app, rig.home), clubs(&rig.app, rig.home))
    );
    // Away units cannot be resized or re-ordered.
    assert!(apply_unit_resize(&mut rig.app.world, PLAYER, rig.unit.0, 3).is_err());
    assert!(apply_unit_recall(&mut rig.app.world, PLAYER, home_unit.0).is_err());
}

#[test]
fn a_launch_moves_people_row_weapons_and_food_out_of_the_band() {
    let mut rig = rig();
    let home_before = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home)
        .unwrap()
        .working;
    let row_before = warrior_row(&rig.app, rig.home);
    let clubs_before = clubs(&rig.app, rig.home);
    let food_before = food(&rig.app, rig.home);
    let home_unit_before = home_row(&frame(&mut rig.app)).warriors;

    march(&mut rig, Some(4)).expect("the unit marches");

    let party = party_of(&mut rig).expect("the unit has a party");
    assert_eq!(working(&rig.app, party), DRAFTED);
    assert_eq!(
        rig.app
            .world
            .get::<PopulationCohort>(rig.home)
            .unwrap()
            .working,
        home_before - Scalar::from_u32(DRAFTED),
        "the warriors leave the band's cohort"
    );
    assert_eq!(warrior_row(&rig.app, rig.home), row_before - DRAFTED);
    assert!(
        clubs(&rig.app, rig.home) < clubs_before,
        "weapons leave with them"
    );
    let carried = clubs(&rig.app, party);
    assert_eq!(clubs_before - clubs(&rig.app, rig.home), carried);
    assert!(carried > 0, "liveness: the unit took weapons");
    let packed = food(&rig.app, party);
    assert!(packed > 0.0, "liveness: the party took food");
    assert!(
        (food_before - food(&rig.app, rig.home) - packed).abs() < 0.05,
        "the food left the band's larder and is in the party's pack"
    );

    let march_state = unit_march(&rig.app, rig.unit).expect("the unit is away");
    assert!(
        matches!(march_state.phase, MarchPhase::Assembling { .. }),
        "a launched unit assembles in camp first: {:?}",
        march_state.phase
    );
    assert_eq!(
        march_state.target,
        core_sim::army::MarchTarget::Band(rig.rival_id)
    );
    let ExpeditionMission::Attack { unit, target, .. } = rig
        .app
        .world
        .get::<Expedition>(party)
        .unwrap()
        .mission
        .clone()
    else {
        panic!("the party carries an Attack mission");
    };
    assert_eq!(
        (unit, target),
        (rig.unit, core_sim::army::MarchTarget::Band(rig.rival_id))
    );

    // The Home unit is not changed by an away unit, and shrink-to-fit leaves the away unit be.
    sync_order_of_battle_world(&mut rig.app.world);
    let after = frame(&mut rig.app);
    assert_eq!(
        home_row(&after).warriors,
        home_unit_before,
        "Home's warriors are the same with the draft away"
    );
    assert_eq!(unit_row(&after, rig.unit).warriors, DRAFTED);
    assert_eq!(
        rig.app.world.resource::<OrderOfBattle>().units[&rig.unit].warriors,
        DRAFTED,
        "the row fell below what the unit holds, and the away unit was not shrunk"
    );
}

#[test]
fn a_party_walks_to_a_band_that_moved_and_halts_within_the_radius() {
    let mut rig = rig();
    // Food for the whole walk: the camp moves farther off after the launch sized its food, and a party that
    // starves to no one ends where it stands.
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let start = tile_of(&rig.app, rig.home);
    let first = far_from(&rig.app, start);
    move_band(&mut rig.app, rig.rival, first);

    let party = party_of(&mut rig).unwrap();
    run_turn(&mut rig.app);
    assert_eq!(
        tile_of(&rig.app, party),
        start,
        "the first turn is spent assembling in camp"
    );
    run_turn(&mut rig.app);
    let after_one = tile_of(&rig.app, party);
    assert_ne!(after_one, start, "liveness: the party stepped");
    // The camp moves mid-march: the party follows its CURRENT tile.
    let second = UVec2::new(first.x, (first.y + 3).min(10));
    move_band(&mut rig.app, rig.rival, second);
    let mut arrived = false;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if unit_march(&rig.app, rig.unit).is_some_and(|m| reached(m.phase)) {
            arrived = true;
            break;
        }
    }
    assert!(arrived, "the party reaches the camp");
    let party = party_of(&mut rig).expect("an arrived party stays out");
    // It stands at the camp's gates (`war.standoff_radius` from it), where it halted.
    let halted = tile_of(&rig.app, party);
    assert_eq!(
        hexes(&rig.app, halted, second),
        war_levers(&rig.app).standoff_radius
    );
    // It halts: another turn leaves it where it is, still holding.
    run_turn(&mut rig.app);
    assert_eq!(tile_of(&rig.app, party), halted);
    assert!(unit_march(&rig.app, rig.unit).is_some_and(|m| m.phase.is_holding()));
}

#[test]
fn a_party_with_no_food_loses_warriors_that_go_home() {
    let mut rig = rig();
    march(&mut rig, Some(0)).expect("the unit marches on no food");
    let party = party_of(&mut rig).unwrap();
    assert_eq!(food(&rig.app, party), 0.0, "liveness: nothing was packed");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    let row_before = warrior_row(&rig.app, rig.home);
    run_turn(&mut rig.app);

    let share = 0.25_f32;
    let deserters = (DRAFTED as f32 * share).ceil() as u32;
    let unit = rig.app.world.resource::<OrderOfBattle>().units[&rig.unit].clone();
    assert_eq!(unit.sent, DRAFTED - deserters);
    assert_eq!(
        unit.warriors, DRAFTED,
        "the want is the Squad's, not the party's"
    );
    assert_eq!(working(&rig.app, party), DRAFTED - deserters);
    assert_eq!(warrior_row(&rig.app, rig.home), row_before);
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!(row.status, "assembling");
    assert!(!row.in_supply, "an unfed unit reads out of supply");
}

#[test]
fn a_recalled_party_brings_survivors_and_weapons_home() {
    let mut rig = rig();
    let clubs_before = clubs(&rig.app, rig.home);
    assert!(clubs_before > 0, "liveness: the band holds weapons to send");
    let row_before = warrior_row(&rig.app, rig.home);
    march(&mut rig, None).expect("the unit marches");
    assert!(
        clubs(&rig.app, rig.home) < clubs_before,
        "liveness: they left"
    );
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    run_turn(&mut rig.app);
    assert!(
        warrior_row(&rig.app, rig.home) < row_before,
        "liveness: it is away"
    );

    apply_unit_recall(&mut rig.app.world, PLAYER, rig.unit.0).expect("an away unit is recalled");
    assert_eq!(
        unit_march(&rig.app, rig.unit).map(|m| m.phase),
        Some(MarchPhase::Returning)
    );
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if unit_march(&rig.app, rig.unit).is_none() {
            break;
        }
    }
    assert!(unit_march(&rig.app, rig.unit).is_none(), "the unit is home");
    assert!(party_of(&mut rig).is_none(), "the party folded back");
    // The levy restaffs the Squad's row on the next turn.
    run_turn(&mut rig.app);
    assert_eq!(
        warrior_row(&rig.app, rig.home),
        row_before,
        "the row rises again"
    );
    assert_eq!(
        clubs(&rig.app, rig.home),
        clubs_before,
        "the weapons came home"
    );
    let unit = rig.app.world.resource::<OrderOfBattle>().units[&rig.unit].clone();
    assert_eq!(unit.warriors, DRAFTED);
}

#[test]
fn a_unit_reports_the_turn_its_current_trip_began() {
    let mut rig = rig();
    assert_eq!(
        unit_row(&frame(&mut rig.app), rig.unit).left_home_turn,
        0,
        "a unit that never left reads 0"
    );
    let first_tick = rig.app.world.resource::<core_sim::SimulationTick>().0;
    march(&mut rig, None).expect("the unit marches");
    assert_eq!(
        unit_row(&frame(&mut rig.app), rig.unit).left_home_turn,
        first_tick,
        "the stamp is the turn it was sent (assembling counts as away)"
    );
    run_turn(&mut rig.app);
    run_turn(&mut rig.app);
    assert_eq!(
        unit_row(&frame(&mut rig.app), rig.unit).left_home_turn,
        first_tick,
        "the stamp holds while it is away"
    );

    apply_unit_recall(&mut rig.app.world, PLAYER, rig.unit.0).expect("an away unit is recalled");
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if unit_march(&rig.app, rig.unit).is_none() {
            break;
        }
    }
    assert!(unit_march(&rig.app, rig.unit).is_none(), "the unit is home");
    // The levy restaffs the Squad's row on the next turn.
    run_turn(&mut rig.app);
    assert_eq!(
        unit_row(&frame(&mut rig.app), rig.unit).left_home_turn,
        first_tick,
        "home, it keeps the old stamp"
    );

    let second_tick = rig.app.world.resource::<core_sim::SimulationTick>().0;
    march(&mut rig, None).expect("the unit marches again");
    let second = unit_row(&frame(&mut rig.app), rig.unit).left_home_turn;
    assert_eq!(second, second_tick);
    assert!(second > first_tick, "the second outing stamps a later turn");
}

/// The levy plan the home band is dealt under, read the way the labor pass reads it.
fn home_levy(rig: &Rig) -> f64 {
    let world = &rig.app.world;
    let own_leader = world
        .get::<core_sim::BandLeadership>(rig.home)
        .is_some_and(|leadership| leadership.leader.is_some());
    let plan = core_sim::tribe_levy::levy_plan(
        world.resource::<TribeRegistry>(),
        &world.resource::<core_sim::LeadershipConfigHandle>().get(),
        &world.resource::<core_sim::LadderConfigHandle>().get(),
        rig.home_id,
        own_leader,
    )
    .expect("the home band is in the tribe");
    plan.share * plan.factor
}

/// Kill `n` of the home band's people through the casualty path a battle uses.
fn kill_soldiers(rig: &mut Rig, n: u32) {
    let died = rig
        .app
        .world
        .get_mut::<PopulationCohort>(rig.home)
        .unwrap()
        .apply_combat_casualties(Scalar::from_f32(n as f32));
    assert_eq!(
        died.to_f32(),
        n as f32,
        "liveness: the dead were there to die"
    );
}

/// The heads the levy ceiling lets the home band's Warrior row hold on the turn just run:
/// `floor(share x factor x hands)` over the band's working-age people, at least one head and never
/// more than the hands there are. The levy is dealt ahead of the band's own work rows.
fn levy_cap(rig: &Rig) -> u32 {
    let hands = working(&rig.app, rig.home);
    (home_levy(rig) * f64::from(hands))
        .floor()
        .max(1.0)
        .min(f64::from(hands)) as u32
}

/// The guard Squad's want and the standing soldiers the exported frame reports for it.
fn guard_on_the_wire(rig: &mut Rig) -> (u32, u32) {
    let frame = frame(&mut rig.app);
    let row = unit_row(&frame, rig.unit);
    (row.soldiers_want, row.warriors)
}

/// The rig after a turn, so the tribe pass has marked the guard's Warrior row as the tribe's levy
/// (the row a test hand-builds starts unmarked) and the soldiers stand as they do in play.
fn guard_in_service() -> Rig {
    let mut rig = rig();
    // Eight more hands than the opening pool, so the pool left after the guard is wiped out is
    // still the opening one and covers the want.
    rig.app
        .world
        .get_mut::<PopulationCohort>(rig.home)
        .unwrap()
        .working = Scalar::from_f32(HOME_WORKERS + DRAFTED as f32);
    run_turn(&mut rig.app);
    assert_eq!(
        warrior_row(&rig.app, rig.home),
        DRAFTED,
        "liveness: it stands"
    );
    rig
}

#[test]
fn a_guard_wiped_out_in_battle_fills_back_up_to_its_want() {
    let mut rig = guard_in_service();
    assert_eq!(guard_on_the_wire(&mut rig), (DRAFTED, DRAFTED));
    let pool_before = working(&rig.app, rig.home);
    kill_soldiers(&mut rig, DRAFTED);
    assert_eq!(
        working(&rig.app, rig.home),
        pool_before - DRAFTED,
        "the dead came out of the band's working-age pool"
    );
    // The loss does not touch the want.
    assert_eq!(
        rig.app.world.resource::<OrderOfBattle>().units[&rig.unit].warriors,
        DRAFTED
    );
    run_turn(&mut rig.app);
    assert!(
        levy_cap(&rig) >= DRAFTED,
        "liveness: the ceiling covers the want on this pool"
    );
    assert_eq!(warrior_row(&rig.app, rig.home), DRAFTED);
    assert_eq!(guard_on_the_wire(&mut rig), (DRAFTED, DRAFTED));
}

#[test]
fn a_guard_the_levy_ceiling_cannot_cover_refills_only_to_the_cap() {
    let mut rig = guard_in_service();
    kill_soldiers(&mut rig, DRAFTED);
    // The tribe's chief tightens the levy to a quarter of the free hands.
    let home_id = rig.home_id;
    rig.app
        .world
        .resource_mut::<TribeRegistry>()
        .tribe_of_mut(home_id)
        .expect("the home band's tribe")
        .levy = LevyCeiling::Low;
    run_turn(&mut rig.app);
    let cap = levy_cap(&rig);
    let pool = working(&rig.app, rig.home);
    let ceiling = home_levy(&rig);
    assert!(cap >= 1, "liveness: the levy deals real heads");
    assert!(cap < DRAFTED, "liveness: the ceiling binds, not the want");
    let (want, standing) = guard_on_the_wire(&mut rig);
    assert_eq!(want, DRAFTED, "the want is never lowered by a loss");
    assert_eq!(
        standing, cap,
        "refilled to floor({ceiling} x {pool}) = {cap} and no further, the want is {DRAFTED}"
    );
    assert_eq!(warrior_row(&rig.app, rig.home), cap);
}

#[test]
fn a_mid_march_party_survives_a_checkpoint() {
    let mut rig = rig();
    march(&mut rig, Some(6)).expect("the unit marches");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    run_turn(&mut rig.app);
    let party_entity = party_of(&mut rig).unwrap();
    let party_band = *rig.app.world.get::<BandId>(party_entity).unwrap();
    let before = unit_march(&rig.app, rig.unit).expect("away");
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.unit)
        .unwrap()
        .march = None;

    restore_sim_state(&mut rig.app.world, &checkpoint);

    assert_eq!(unit_march(&rig.app, rig.unit), Some(before));
    let party = party_of(&mut rig).expect("the party comes back");
    assert_eq!(*rig.app.world.get::<BandId>(party).unwrap(), party_band);
    assert_eq!(working(&rig.app, party), DRAFTED);
    assert!(food(&rig.app, party) > 0.0);
    // And it keeps marching afterwards.
    let at = tile_of(&rig.app, party);
    run_turn(&mut rig.app);
    let party = party_of(&mut rig).expect("still out");
    assert_ne!(tile_of(&rig.app, party), at);
}

#[test]
fn the_wire_carries_the_march() {
    let mut rig = rig();
    let at_home = frame(&mut rig.app);
    let row = unit_row(&at_home, rig.unit);
    assert_eq!(row.status, "home");
    assert_eq!((row.target_band, row.in_supply), (0, false));

    march(&mut rig, Some(5)).expect("the unit marches");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!(row.status, "assembling");
    run_turn(&mut rig.app);
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!(
        row.status, "assembling",
        "a turn in camp before it sets out"
    );
    run_turn(&mut rig.app);
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!(row.status, "marching");
    assert_eq!(row.target_band, rig.rival_id.0);
    assert!(row.in_supply);
    assert!(
        row.food_turns > 0.0 && row.food_turns <= 5.5,
        "{}",
        row.food_turns
    );

    // Arrival is on the wire too: the rival camp has no defenders, so the arrival's battle is lost
    // at once and the unit waits for the victory order.
    let mut status = String::new();
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        let wire = frame(&mut rig.app);
        status = unit_row(&wire, rig.unit).status.clone();
        if status == "awaiting_victory" {
            break;
        }
    }
    assert_eq!(status, "awaiting_victory");
}

/// A default-fed march carries the walk there and back, the assembling turn and the margin.
#[test]
fn a_default_fed_march_carries_the_walk_the_assembling_turn_and_the_margin() {
    const NEAR_TILES: u32 = 4;
    let mut rig = rig();
    let home = tile_of(&rig.app, rig.home);
    let width = rig.app.world.resource::<TileRegistry>().width;
    let near = UVec2::new((home.x + NEAR_TILES) % width, home.y);
    move_band(&mut rig.app, rig.rival, near);
    march(&mut rig, None).expect("the unit marches on the default food");
    let walk = (hexes(&rig.app, home, near) / STRIDE) as f32;
    let margin = war_levers(&rig.app).food_margin_turns;
    let wire = frame(&mut rig.app);
    let carried = unit_row(&wire, rig.unit).food_turns;
    let expected = 2.0 * walk + core_sim::war::ASSEMBLING_TURNS as f32 + margin;
    assert!(
        (carried - expected).abs() < 0.01,
        "carried {carried} turns, wanted {expected}"
    );
}

#[test]
fn the_supply_seam_reads_turns_of_food() {
    let supply = unit_supply(12.0, 3.0, 7);
    assert_eq!(
        (supply.food_turns, supply.in_supply, supply.weapons),
        (4.0, true, 7)
    );
    assert!(!unit_supply(0.0, 3.0, 0).in_supply);
    assert!(
        !unit_supply(5.0, 0.0, 0).in_supply,
        "a unit with no need reads no turns"
    );
}

// ---- A marching unit fights the camp it reached ----

/// Turns of food the unit is sent with: the camp is moved after the launch, so the default (a walk
/// of no distance) would starve it on the way.
const FIELD_FOOD: u32 = 40;
/// Hexes a march covers in a turn on the flat ground the rig lays, which the rig sets on
/// `movement_config.json` -> `pace.on_foot`.
const STRIDE: u32 = 1;

/// The people at the rival camp: a two-band tribe whose guard Squad is `n` bare-handed soldiers.
fn garrison(rig: &mut Rig, n: u32) {
    let rival = rig.rival;
    {
        let mut cohort = rig.app.world.get_mut::<PopulationCohort>(rival).unwrap();
        cohort.working = Scalar::from_f32((n * GARRISON_DEPTH + GARRISON_KIN) as f32);
        cohort.sync_size();
    }
    let at = tile_of(&rig.app, rival);
    let founded = rig
        .app
        .world
        .resource::<TribeRegistry>()
        .iter()
        .any(|tribe| tribe.faction == RIVAL);
    if !founded {
        found_tribe(&mut rig.app.world, RIVAL, rival, at);
    }
    raise_squad(&mut rig.app.world, RIVAL, n);
}

/// Working hands per soldier in the garrison's cohort: the tribe levies only a share of a band's
/// free hands, so a Squad of `n` needs a cohort several times `n`.
const GARRISON_DEPTH: u32 = 30;

/// The soldiers of an armed garrison, each with a spear: enough to break the unit.
const GARRISON_ARMED: u32 = 150;

/// Hands the rival's kin band takes off the garrison's cohort when the tribe is founded.
const GARRISON_KIN: u32 = 10;

/// Put the rival camp within the party's reach and walk until a battle has a marching attacker.
fn fight_at_the_camp(rig: &mut Rig) -> Battle {
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if let Some(battle) = unit_battle(&rig.app, rig.rival_id) {
            return battle;
        }
    }
    panic!("no battle opened at the rival camp");
}

fn unit_battle(app: &App, camp: BandId) -> Option<Battle> {
    app.world
        .resource::<Battles>()
        .by_id
        .values()
        .find(|b| b.site.camp() == Some(camp) && matches!(b.attacker, Attacker::Unit { .. }))
        .cloned()
}

fn phase(rig: &Rig, unit: UnitId) -> MarchPhase {
    unit_march(&rig.app, unit).expect("away").phase
}

/// A second unit (a war party) of the player's people, marched at the rival too.
fn second_unit(rig: &mut Rig) -> UnitId {
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = 2;
    apply_war_party(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        2,
        rig.rival_id.0,
        0,
        Some(FIELD_FOOD),
    )
    .expect("the second unit goes out")
    .unit
}

#[test]
fn arrival_opens_a_battle_with_a_unit_group_under_the_units_own_orders() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    let own = UnitOrders {
        defence_share: 0.5,
        front: FrontOrder::WearThemDown,
        pursue: Pursuit::Hold,
    };
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.unit)
        .unwrap()
        .orders = Some(own);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let battle = fight_at_the_camp(&mut rig);
    assert!(matches!(
        battle.attacker,
        Attacker::Unit { faction, unit } if faction == PLAYER && unit == rig.unit
    ));
    let group = battle
        .groups
        .iter()
        .find(|g| g.kind == GroupKind::Unit)
        .expect("a Unit group");
    assert_eq!(group.unit, Some(rig.unit));
    assert_eq!(group.start_count, DRAFTED as f32);
    assert_eq!(group.front, FrontOrder::WearThemDown);
    assert_eq!(group.pursuit, Pursuit::Hold);
    assert!(
        battle.groups.iter().any(|g| g.kind == GroupKind::Army),
        "the camp's army stands against it"
    );
}

#[test]
fn a_second_unit_of_the_same_people_joins_as_its_own_group() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let second = second_unit(&mut rig);
    let battle = fight_at_the_camp(&mut rig);
    let units: Vec<UnitId> = battle.groups.iter().filter_map(|g| g.unit).collect();
    assert_eq!(units, vec![rig.unit, second], "both join, lowest id first");
    assert_ne!(
        phase(&rig, second),
        MarchPhase::Arrived,
        "it is no longer waiting"
    );
}

#[test]
fn a_unit_of_another_people_waits_while_the_lowest_ids_people_fights() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let second = second_unit(&mut rig);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&second)
        .unwrap()
        .faction = FactionId(5);
    // Two peoples' marching parties that share a hex fight in the open, so the two parties start
    // on either side of the camp, a stride away, and reach it on the same turn.
    let rival_at = far_from(&rig.app, tile_of(&rig.app, rig.home));
    for (unit, dx) in [(rig.unit, -(STRIDE as i32)), (second, STRIDE as i32)] {
        let party = find_party(&mut rig.app.world, unit).expect("a party");
        let width = rig.app.world.resource::<TileRegistry>().width as i32;
        let x = (rival_at.x as i32 + dx).rem_euclid(width) as u32;
        let tile = rig
            .app
            .world
            .resource::<TileRegistry>()
            .index(x, rival_at.y)
            .expect("a tile");
        let mut cohort = rig.app.world.get_mut::<PopulationCohort>(party).unwrap();
        cohort.current_tile = tile;
        cohort.home = tile;
    }
    let battle = fight_at_the_camp(&mut rig);
    let units: Vec<UnitId> = battle.groups.iter().filter_map(|g| g.unit).collect();
    assert_eq!(units, vec![rig.unit], "only the opener's people fights");
    assert_eq!(phase(&rig, second), MarchPhase::Arrived);
}

#[test]
fn a_camp_already_in_a_pack_battle_makes_the_unit_wait() {
    let mut rig = rig();
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    for _ in 0..MAX_TURNS {
        // A pack battle is under way at the camp every turn the unit could arrive.
        let rival_id = rig.rival_id;
        let mut battles = rig.app.world.resource_mut::<Battles>();
        if battles.at_camp(rival_id).is_none() {
            battles.begin(rival_id, "no-such-herd".into(), 1, Vec::new());
        }
        run_turn(&mut rig.app);
        if phase(&rig, rig.unit) == MarchPhase::Arrived {
            break;
        }
    }
    assert_eq!(phase(&rig, rig.unit), MarchPhase::Arrived, "it waits");
    assert!(unit_battle(&rig.app, rig.rival_id).is_none());
}

#[test]
fn a_routed_unit_goes_home_with_its_survivors_and_worn_weapons() {
    let mut rig = rig();
    garrison(&mut rig, GARRISON_ARMED);
    {
        // An armed garrison: the unit cannot out-fight it and breaks first.
        let config = EquipmentConfig::builtin();
        let tier = config
            .item(CLUB)
            .expect("the spears item")
            .default_tier()
            .id
            .clone();
        rig.app
            .world
            .get_mut::<BandEquipment>(rig.rival)
            .unwrap()
            .stock(CLUB, GARRISON_ARMED, &tier, None);
    }
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    fight_at_the_camp(&mut rig);
    // Fight on until the unit breaks and turns for home.
    for _ in 0..MAX_TURNS {
        if phase(&rig, rig.unit) != MarchPhase::Engaged {
            break;
        }
        run_turn(&mut rig.app);
    }
    let battle = unit_battle(&rig.app, rig.rival_id).expect("the battle is on the record");
    assert!(battle.rounds_fought > 0, "liveness: blows were struck");
    assert_ne!(
        battle.outcome,
        Some(core_sim::battle::BattleOutcome::CampTaken)
    );
    assert_eq!(phase(&rig, rig.unit), MarchPhase::Returning);
    let party = party_of(&mut rig).expect("the party is still out, walking home");
    assert_eq!(
        rig.app.world.get::<Expedition>(party).unwrap().phase,
        core_sim::ExpeditionPhase::Returning
    );
    let unit = rig.app.world.resource::<OrderOfBattle>().units[&rig.unit].clone();
    assert!(unit.sent < DRAFTED, "the dead came off the party");
    assert_eq!(unit.sent, working(&rig.app, party));
    let gear = rig.app.world.get::<BandEquipment>(party).unwrap();
    let worn = gear.batches_of(CLUB).iter().any(|batch| batch.wear > 0.0);
    let spent = gear.count_of(CLUB) < DRAFTED;
    assert!(worn || spent, "the weapons that struck wore");
    // And it folds back: the unit reads home again.
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        let tree = rig.app.world.resource::<OrderOfBattle>();
        if tree.units.get(&rig.unit).is_none_or(|u| u.march.is_none()) {
            return;
        }
    }
    panic!("the survivors never came home");
}

/// The hex distance from the unit's party to its home band's camp, and the frame's status word.
fn party_distance_home(rig: &mut Rig) -> Option<u32> {
    let party = party_of(rig)?;
    let tile = rig.app.world.get::<PopulationCohort>(party)?.current_tile;
    let at = rig.app.world.get::<Tile>(tile)?.position;
    let home = tile_of(&rig.app, rig.home);
    Some(hexes(&rig.app, at, home))
}

/// Run turns until the unit reads `returning` on the wire; the distance home at that frame.
fn until_sent_home(rig: &mut Rig) -> u32 {
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        let frame = frame(&mut rig.app);
        if unit_row(&frame, rig.unit).status == "returning" {
            return party_distance_home(rig).expect("the party is out");
        }
    }
    panic!("the unit was never sent home");
}

/// A party sent home by a fight steps toward its home band on the very next turn, and keeps
/// stepping until it folds (#977).
fn assert_walks_home_at_once(rig: &mut Rig, at_fight: u32) {
    let mut last = at_fight;
    let mut folded = false;
    for step in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        match party_distance_home(rig) {
            Some(distance) => {
                assert!(
                    distance < last,
                    "turn {step} after the fight the party is at {distance} hexes, was {last}"
                );
                last = distance;
            }
            None => {
                folded = true;
                break;
            }
        }
    }
    assert!(folded, "the party never folded home");
}

#[test]
fn a_party_whose_camp_battle_broke_it_walks_home_on_the_next_turn() {
    let mut rig = rig();
    garrison(&mut rig, GARRISON_ARMED);
    {
        let config = EquipmentConfig::builtin();
        let tier = config
            .item(CLUB)
            .expect("the spears item")
            .default_tier()
            .id
            .clone();
        rig.app
            .world
            .get_mut::<BandEquipment>(rig.rival)
            .unwrap()
            .stock(CLUB, GARRISON_ARMED, &tier, None);
    }
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    fight_at_the_camp(&mut rig);
    let at_fight = until_sent_home(&mut rig);
    assert!(at_fight > 0);
    assert_walks_home_at_once(&mut rig, at_fight);
}

/// Send the guard Squad out against the rival and kill `n` of the soldiers it sent through the same
/// casualty path a fight uses. Returns the party.
fn send_and_kill(rig: &mut Rig, n: u32) -> Entity {
    march(rig, Some(FIELD_FOOD)).expect("the unit marches");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    let party = party_of(rig).expect("the party is out");
    assert_eq!(
        working(&rig.app, party),
        DRAFTED,
        "liveness: it set out whole"
    );
    let died = rig
        .app
        .world
        .get_mut::<PopulationCohort>(party)
        .unwrap()
        .apply_combat_casualties(Scalar::from_f32(n as f32));
    assert_eq!(
        died.to_f32(),
        n as f32,
        "liveness: the dead were there to die"
    );
    party
}

#[test]
fn a_party_that_loses_every_soldier_ends_where_it_stands_and_the_guard_refills() {
    let mut rig = rig();
    let party = send_and_kill(&mut rig, DRAFTED);
    let clubs_before = clubs(&rig.app, rig.home);
    run_turn(&mut rig.app);
    // The same turn: the empty party is gone, its march is cleared and the Squad reads home.
    assert!(
        rig.app.world.get_entity(party).is_none(),
        "the empty party was despawned"
    );
    assert!(unit_march(&rig.app, rig.unit).is_none(), "the march ended");
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!(row.status, "home", "the Squad is home the same turn");
    assert_eq!(row.soldiers_want, DRAFTED, "the want is never lowered");
    // The spears it carried went back on the home shelf, as the walk home would have returned them.
    assert!(
        clubs(&rig.app, rig.home) > clubs_before,
        "the gear came home with the fold"
    );
    // The levy restaffs it from the home band's hands the next turn.
    run_turn(&mut rig.app);
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!((row.soldiers_want, row.warriors), (DRAFTED, DRAFTED));
    assert_eq!(warrior_row(&rig.app, rig.home), DRAFTED);
}

/// Every number a battle publishes about people is a whole number.
fn assert_whole(value: f32, what: &str) {
    assert_eq!(value, value.floor(), "{what} is a whole number: {value}");
}

/// **A battle kills and wounds whole soldiers** ("we don't deal with fractions of living things").
/// A real unit battle is driven turn by turn, and after every turn the round log (each round's
/// killed and wounded), every cohort's standing, the carries and the unit's warriors are checked
/// whole; the party that walks home is a whole head count, so it is never left with a fraction.
#[test]
fn a_battle_kills_and_wounds_whole_soldiers() {
    let mut rig = rig();
    garrison(&mut rig, GARRISON_ARMED);
    {
        let config = EquipmentConfig::builtin();
        let tier = config
            .item(CLUB)
            .expect("the spears item")
            .default_tier()
            .id
            .clone();
        rig.app
            .world
            .get_mut::<BandEquipment>(rig.rival)
            .unwrap()
            .stock(CLUB, GARRISON_ARMED, &tier, None);
    }
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    fight_at_the_camp(&mut rig);
    let mut rounds_checked = 0;
    let mut lost = 0.0;
    for _ in 0..MAX_TURNS {
        let battle = unit_battle(&rig.app, rig.rival_id).expect("the battle is on the record");
        for entry in &battle.round_log {
            for group in &entry.groups {
                assert_whole(group.standing, "a group's standing");
                assert_whole(group.killed, "a round's killed");
                assert_whole(group.wounded, "a round's wounded");
                lost += group.killed + group.wounded;
            }
            rounds_checked += 1;
        }
        for group in &battle.groups {
            assert_whole(group.killed, "a group's killed");
            assert_whole(group.wounded, "a group's wounded");
            assert_whole(group.start_count, "a group's start count");
            assert!(
                (0.0..1.0).contains(&group.killed_carry),
                "the carry is under one soldier: {}",
                group.killed_carry
            );
            for block in &group.contingents {
                for cohort in &block.cohorts {
                    assert_whole(cohort.standing, "a cohort's standing");
                }
            }
        }
        if phase(&rig, rig.unit) != MarchPhase::Engaged {
            break;
        }
        run_turn(&mut rig.app);
    }
    assert!(
        rounds_checked > 0 && lost > 0.0,
        "liveness: blood was drawn"
    );
    if let Some(party) = party_of(&mut rig) {
        let people = rig
            .app
            .world
            .get::<PopulationCohort>(party)
            .unwrap()
            .working;
        assert_whole(people.to_f32(), "the party's head count");
        let unit = rig.app.world.resource::<OrderOfBattle>().units[&rig.unit].clone();
        assert_whole(unit.sent as f32, "the unit's warriors");
    }
}

#[test]
fn a_party_with_a_survivor_is_still_away() {
    let mut rig = rig();
    let party = send_and_kill(&mut rig, DRAFTED - 1);
    run_turn(&mut rig.app);
    assert!(
        rig.app.world.get_entity(party).is_some(),
        "liveness: a survivor keeps the party"
    );
    assert!(unit_march(&rig.app, rig.unit).is_some());
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_ne!(row.status, "home");
    assert_eq!(row.soldiers_want, DRAFTED);
    assert_eq!(
        row.warriors, 1,
        "the one survivor is the Squad's standing count"
    );
}

/// Soldiers in the rival's garrison: enough to carry the attack to the player's camp and bleed it.
const RAIDERS: u32 = 40;

/// **A camp battle that kills the home band's people does not cut its guard's levy row.** The rival's
/// Squad marches on the player's camp and the real fight kills people there; the pool shrinks, every
/// row is dealt afresh from what is left (`staffing::staffable_pool`), so the settle trim
/// (`staffing::settle_trim`, which gives levy heads first) has nothing to cut and the guard stays at
/// its want turn after turn.
#[test]
fn a_camp_battle_at_home_leaves_the_guards_row_at_its_want() {
    let mut rig = rig();
    run_turn(&mut rig.app);
    garrison(&mut rig, RAIDERS);
    let raiders = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|unit| unit.faction == RIVAL && unit.holds_soldiers())
        .map(|unit| unit.id)
        .expect("the rival's guard");
    apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        raiders.0,
        rig.home_id.0,
        Some(FIELD_FOOD),
        None,
    )
    .expect("the rival marches on the player's camp");
    let pool_before = working(&rig.app, rig.home);
    let mut fought = false;
    let mut cost_someone = false;
    for _ in 0..SIEGE_TURNS {
        run_turn(&mut rig.app);
        fought |= !rig.app.world.resource::<Battles>().by_id.is_empty();
        cost_someone |= fought && working(&rig.app, rig.home) < pool_before;
        assert_eq!(
            warrior_row(&rig.app, rig.home),
            DRAFTED,
            "the guard's row stays at its want after every turn of the siege"
        );
    }
    assert!(
        cost_someone,
        "liveness: the battle never cost the camp anyone"
    );
}

#[test]
fn a_taken_camp_leaves_the_unit_awaiting_victory_at_the_camp() {
    let mut rig = rig();
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let battle = fight_at_the_camp(&mut rig);
    assert_eq!(
        battle.outcome,
        Some(core_sim::battle::BattleOutcome::CampTaken)
    );
    assert!(matches!(
        phase(&rig, rig.unit),
        MarchPhase::AwaitingVictory { .. }
    ));
    let party = party_of(&mut rig).expect("the party stays at the camp");
    assert_eq!(
        hexes(
            &rig.app,
            tile_of(&rig.app, party),
            tile_of(&rig.app, rig.rival)
        ),
        war_levers(&rig.app).standoff_radius,
        "it stands at the gates of the camp"
    );
    run_turn(&mut rig.app);
    assert!(
        matches!(phase(&rig, rig.unit), MarchPhase::AwaitingVictory { .. }),
        "and keeps waiting"
    );
    assert_eq!(
        rig.app
            .world
            .get::<PopulationCohort>(rig.rival)
            .unwrap()
            .faction,
        RIVAL,
        "the camp's people are not touched"
    );
}

/// A unit battle at the rival camp, hand-built so an order can be given before any round.
fn hand_built_battle(rig: &mut Rig) {
    march(rig, Some(FIELD_FOOD)).expect("the unit marches");
    let mut group = core_sim::battle::muster::pack_group(8.0, Default::default());
    group.kind = GroupKind::Unit;
    group.unit = Some(rig.unit);
    let camp = rig.rival_id;
    let attacker = Attacker::Unit {
        faction: PLAYER,
        unit: rig.unit,
    };
    rig.app
        .world
        .resource_mut::<Battles>()
        .begin_with(camp, attacker, 1, vec![group]);
}

#[test]
fn battle_order_unit_is_the_owners_alone() {
    let mut rig = rig();
    hand_built_battle(&mut rig);
    let camp = rig.rival_id.0;
    let unit = rig.unit.0;
    let world = &mut rig.app.world;
    assert!(
        apply_unit_battle_order(world, RIVAL, camp, unit, "retreat", None, None).is_err(),
        "the camp's people cannot order the attackers"
    );
    let applied = apply_unit_battle_order(
        world,
        PLAYER,
        camp,
        unit,
        "regroup",
        Some(false),
        Some("wear_down"),
    )
    .expect("the owner orders its unit");
    assert_eq!(applied.group, GroupKind::Unit);
    let battle = unit_battle(&rig.app, rig.rival_id).unwrap();
    let group = &battle.groups[0];
    assert_eq!(group.order, GroupOrder::Regroup);
    assert_eq!(group.pursuit, Pursuit::Hold);
    assert_eq!(group.front, FrontOrder::WearThemDown);
    // No battle at another camp, and a unit with no group in this one, are refused.
    let home = rig.home_id.0;
    let world = &mut rig.app.world;
    assert!(apply_unit_battle_order(world, PLAYER, home, unit, "hold", None, None).is_err());
    assert!(apply_unit_battle_order(world, PLAYER, camp, unit + 100, "hold", None, None).is_err());
    // A broken group takes no orders.
    for battle in world.resource_mut::<Battles>().by_id.values_mut() {
        battle.groups[0].broken = true;
    }
    assert!(apply_unit_battle_order(world, PLAYER, camp, unit, "hold", None, None).is_err());
}

#[test]
fn a_battle_with_a_marching_attacker_survives_a_checkpoint() {
    let mut rig = rig();
    hand_built_battle(&mut rig);
    let before = rig.app.world.resource::<Battles>().clone();
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app.world.insert_resource(Battles::default());
    restore_sim_state(&mut rig.app.world, &checkpoint);
    let after = rig.app.world.resource::<Battles>();
    assert_eq!(*after, before);
    assert!(after
        .by_id
        .values()
        .any(|b| matches!(b.attacker, Attacker::Unit { .. })));
}

// ---- What a winning unit does (`unit_victory`) --------------------------------------------------

use core_sim::army::victory::apply_unit_victory;
use core_sim::{
    check_leader_agreement, BandLeadership, CommandEventKind, CommandEventLog, LeaderRegistry,
    TransferCause,
};

/// Food the rival camp is stocked with once it has fallen.
const PLUNDER_FOOD: f32 = 500.0;
/// Banked practice far past the price of a band's first leader.
const CHIEF_PRACTICE: f64 = 100.0;

/// March, fight and take the rival camp; the unit is left `AwaitingVictory` and the camp stocked.
fn taken_camp() -> Rig {
    take_the_camp(rig())
}

/// [`taken_camp`] from a rig already set up.
fn take_the_camp(mut rig: Rig) -> Rig {
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let battle = fight_at_the_camp(&mut rig);
    assert_eq!(
        battle.outcome,
        Some(core_sim::battle::BattleOutcome::CampTaken)
    );
    assert!(matches!(
        phase(&rig, rig.unit),
        MarchPhase::AwaitingVictory { .. }
    ));
    {
        let mut cohort = rig
            .app
            .world
            .get_mut::<PopulationCohort>(rig.rival)
            .unwrap();
        cohort.working = Scalar::from_f32(RIVAL_WORKERS as f32);
        cohort.sync_size();
        cohort
            .stores
            .add_food("dry", Scalar::from_f32(PLUNDER_FOOD));
    }
    rig
}

fn order(rig: &mut Rig, who: FactionId, word: &str) -> Result<(), String> {
    apply_unit_victory(&mut rig.app.world, who, rig.unit.0, word)
        .map(|_| ())
        .map_err(|refusal| refusal.to_string())
}

fn feed(app: &App, kind: CommandEventKind) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == kind)
        .count()
}

#[test]
fn a_victory_order_is_refused_unless_the_owners_unit_is_awaiting() {
    let mut rig = rig();
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    assert!(order(&mut rig, PLAYER, "raid").is_err(), "still marching");
    let mut rig = taken_camp();
    assert!(order(&mut rig, RIVAL, "raid").is_err(), "not their unit");
    assert!(order(&mut rig, PLAYER, "pillage").is_err(), "not an order");
}

#[test]
fn the_default_order_raids_after_the_wait() {
    let mut rig = taken_camp();
    let before = food(&rig.app, rig.rival);
    let mut raided = false;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if feed(&rig.app, CommandEventKind::CampRaided) > 0 {
            raided = true;
            break;
        }
    }
    assert!(raided, "the unit raided without an order");
    assert!(food(&rig.app, rig.rival) < before, "the camp lost food");
    assert_eq!(phase(&rig, rig.unit), MarchPhase::Returning);
    assert_eq!(feed(&rig.app, CommandEventKind::CampRaided), 2, "two rows");
}

#[test]
fn a_raid_takes_goods_within_the_free_load_and_captives_within_the_cap() {
    let mut rig = taken_camp();
    let party = party_of(&mut rig).unwrap();
    let camp_food = food(&rig.app, rig.rival);
    let party_food = food(&rig.app, party);
    let standing = working(&rig.app, party);
    let camp_workers = working(&rig.app, rig.rival);
    let home_workers = working(&rig.app, rig.home);
    order(&mut rig, PLAYER, "raid").expect("raid");
    let taken = camp_food - food(&rig.app, rig.rival);
    assert!(taken > 0.0, "liveness: something was taken");
    assert!((food(&rig.app, party) - party_food - taken).abs() < 0.01);
    let cap =
        core_sim::carry::carry_capacity(standing, &core_sim::ExpeditionConfig::builtin().carry)
            .to_f32();
    assert!(taken <= cap + 0.01, "the take fits the one carry");
    let captives = camp_workers - working(&rig.app, rig.rival);
    assert_eq!(
        captives,
        ((standing as f32 * 0.5).floor() as u32).min(camp_workers)
    );
    assert!(captives > 0, "liveness: captives were taken");
    // Ledger: the camp's side booked it as Plunder.
    let booked: f32 = rig
        .app
        .world
        .get::<LaborAllocation>(rig.rival)
        .unwrap()
        .last_transfer_crossings
        .iter()
        .filter(|c| c.cause == TransferCause::Plunder && c.commodity == FOOD)
        .map(|c| c.amount)
        .sum();
    assert!((booked - taken).abs() < 0.01, "plunder booked on the camp");
    assert_eq!(phase(&rig, rig.unit), MarchPhase::Returning);
    // Captives fold into the home band as workers, not warriors.
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if unit_march(&rig.app, rig.unit).is_none() {
            break;
        }
    }
    assert!(unit_march(&rig.app, rig.unit).is_none(), "folded home");
    assert!(working(&rig.app, rig.home) + 1 >= home_workers - DRAFTED + standing + captives);
    assert!(
        warrior_row(&rig.app, rig.home) <= WARRIORS,
        "captives are not warriors"
    );
}

#[test]
fn a_raze_burns_and_the_band_stays() {
    let mut rig = taken_camp();
    let before = food(&rig.app, rig.rival);
    order(&mut rig, PLAYER, "raze").expect("raze");
    let cohort = rig.app.world.get::<PopulationCohort>(rig.rival).unwrap();
    assert_eq!(cohort.faction, RIVAL, "the band stays its people's");
    assert!(cohort.stores.get(FOOD).to_f32() <= before * 0.5 + 1.0);
    let left = rig
        .app
        .world
        .get::<LaborAllocation>(rig.rival)
        .unwrap()
        .last_food_left_behind;
    assert!(left > 0.0, "the burn is booked as a loss");
    assert_eq!(feed(&rig.app, CommandEventKind::CampRazed), 2);
}

#[test]
fn a_conquest_flips_the_people_and_sets_grievance() {
    let mut rig = taken_camp();
    order(&mut rig, PLAYER, "conquer").expect("conquer");
    let cohort = rig.app.world.get::<PopulationCohort>(rig.rival).unwrap();
    assert_eq!(cohort.faction, PLAYER);
    assert_eq!(cohort.grievance.to_f32(), 1.0);
    assert_eq!(feed(&rig.app, CommandEventKind::CampConquered), 2);
    sync_order_of_battle_world(&mut rig.app.world);
    let oob = rig.app.world.resource::<OrderOfBattle>();
    assert!(oob
        .units
        .values()
        .filter(|u| u.band == Some(rig.rival_id))
        .all(|u| u.faction == PLAYER));
    run_turn(&mut rig.app);
}

#[test]
fn a_conquered_bands_leader_changes_people_with_it_at_once() {
    let mut rig = rig();
    // Practice enough for the first turn to raise the camp's chief.
    rig.app.world.entity_mut(rig.rival).insert(BandLeadership {
        from_builds: CHIEF_PRACTICE,
        ..BandLeadership::default()
    });
    let mut rig = take_the_camp(rig);
    let held = |app: &mut App, band: Entity| {
        let leader = app
            .world
            .get::<BandLeadership>(band)
            .and_then(|leadership| leadership.leader.as_ref().map(|l| l.id))
            .expect("the band has a leader");
        app.world
            .resource::<LeaderRegistry>()
            .get(leader)
            .expect("the registry holds them")
            .faction
    };
    assert_eq!(held(&mut rig.app, rig.rival), RIVAL);
    order(&mut rig, PLAYER, "conquer").expect("conquer");
    assert_eq!(held(&mut rig.app, rig.rival), PLAYER);
    check_leader_agreement(&mut rig.app.world).expect("registry and posts agree");
}

#[test]
fn a_withdraw_goes_home_and_takes_nothing() {
    let mut rig = taken_camp();
    let before = food(&rig.app, rig.rival);
    order(&mut rig, PLAYER, "withdraw").expect("withdraw");
    assert_eq!(phase(&rig, rig.unit), MarchPhase::Returning);
    assert_eq!(food(&rig.app, rig.rival), before);
}

#[test]
fn a_second_winning_unit_withdraws_when_the_first_is_ordered() {
    let mut rig = taken_camp();
    let second = second_unit(&mut rig);
    let tick = rig.app.world.resource::<core_sim::SimulationTick>().0;
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&second)
        .unwrap()
        .march
        .as_mut()
        .unwrap()
        .phase = MarchPhase::AwaitingVictory { since_turn: tick };
    order(&mut rig, PLAYER, "raid").expect("raid");
    assert_eq!(phase(&rig, second), MarchPhase::Returning);
}

// ---- The wire of a war between peoples ----------------------------------------------------------

/// A people with no band and no unit in the war.
const THIRD: FactionId = FactionId(5);

/// A frame as `viewer` reads it.
fn frame_for(app: &mut App, viewer: FactionId) -> WorldSnapshot {
    app.world.insert_resource(ViewerFaction(viewer));
    frame(app)
}

/// The rig with a hand-built unit battle at the rival camp, the unit's group worn down and broken.
fn worn_battle() -> Rig {
    let mut rig = rig();
    hand_built_battle(&mut rig);
    let mut battles = rig.app.world.resource_mut::<Battles>();
    let battle = battles.by_id.values_mut().next().unwrap();
    battle.groups[0].killed = battle.groups[0].start_count * 0.1;
    battle.groups[0].broken = true;
    rig
}

#[test]
fn a_battle_reaches_the_attackers_people_and_the_camps_but_not_a_third() {
    let mut rig = worn_battle();
    let unit = rig.unit;
    let attacker = frame_for(&mut rig.app, PLAYER);
    assert_eq!(attacker.battles.len(), 1, "the marching people sees it");
    let battle = &attacker.battles[0];
    assert_eq!(battle.camp, rig.rival_id.0);
    assert_eq!(battle.attacker_kind, "unit");
    assert!(battle.has_attacker_faction);
    assert_eq!(battle.attacker_faction, PLAYER.0);
    assert_eq!(battle.attacker_unit, unit.0);
    assert!(!battle.attacker_name.is_empty(), "the unit's resolved name");
    assert_eq!(battle.groups[0].kind, "unit");
    assert_eq!(battle.groups[0].unit_id, unit.0);

    let row = unit_row(&attacker, unit);
    assert_eq!(row.battle, battle.id);
    assert!(row.routed, "its group broke");
    assert!(
        row.morale < 1.0 && row.morale >= 0.0,
        "morale fell: {}",
        row.morale
    );
    assert!(row.fatigue >= 0.0);
    let home = home_row(&attacker);
    assert_eq!(
        (home.battle, home.morale, home.routed),
        (0, 1.0, false),
        "a unit out of battle is steady"
    );

    let camp = frame_for(&mut rig.app, RIVAL);
    assert_eq!(camp.battles.len(), 1, "the camp's people sees it");
    assert_eq!(camp.battles[0].attacker_kind, "unit");

    let third = frame_for(&mut rig.app, THIRD);
    assert!(third.battles.is_empty(), "a third people does not");
}

#[test]
fn a_pack_battle_reads_as_a_pack() {
    let mut rig = rig();
    let camp = rig.rival_id;
    let group = core_sim::battle::muster::pack_group(4.0, Default::default());
    rig.app
        .world
        .resource_mut::<Battles>()
        .begin(camp, "herd-x".into(), 1, vec![group]);
    let wire = frame_for(&mut rig.app, RIVAL);
    let battle = &wire.battles[0];
    assert_eq!(battle.attacker_kind, "pack");
    assert!(!battle.has_attacker_faction);
    assert_eq!((battle.attacker_unit, battle.groups[0].unit_id), (0, 0));
}

#[test]
fn the_raid_events_and_the_plunder_cause_decode_off_the_frame() {
    let mut rig = taken_camp();
    order(&mut rig, PLAYER, "raid").expect("raid");
    let wire = frame_for(&mut rig.app, PLAYER);
    assert!(wire.command_events.iter().any(|e| e.kind == "camp_raided"));
    run_turn(&mut rig.app);
    let camp = frame_for(&mut rig.app, RIVAL);
    let plunder = camp
        .populations
        .iter()
        .flat_map(|p| &p.transfer_crossings)
        .filter(|c| c.cause == 11)
        .count();
    assert!(
        plunder > 0,
        "the camp's ledger reads the plunder as cause 11"
    );
}

#[test]
fn razed_and_conquered_kinds_decode() {
    let mut rig = taken_camp();
    order(&mut rig, PLAYER, "conquer").expect("conquer");
    let wire = frame_for(&mut rig.app, PLAYER);
    assert!(wire
        .command_events
        .iter()
        .any(|e| e.kind == "camp_conquered"));
    let mut rig = taken_camp();
    order(&mut rig, PLAYER, "raze").expect("raze");
    let wire = frame_for(&mut rig.app, PLAYER);
    assert!(wire.command_events.iter().any(|e| e.kind == "camp_razed"));
}

#[test]
fn a_war_in_progress_survives_a_checkpoint() {
    let mut rig = taken_camp();
    let mut group = core_sim::battle::muster::pack_group(8.0, Default::default());
    group.kind = GroupKind::Unit;
    group.unit = Some(rig.unit);
    let camp = rig.rival_id;
    let attacker = Attacker::Unit {
        faction: PLAYER,
        unit: rig.unit,
    };
    rig.app
        .world
        .resource_mut::<Battles>()
        .begin_with(camp, attacker, 1, vec![group]);
    let battles = rig.app.world.resource::<Battles>().clone();
    let oob = rig.app.world.resource::<OrderOfBattle>().clone();
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app.world.insert_resource(Battles::default());
    rig.app.world.insert_resource(OrderOfBattle::default());
    restore_sim_state(&mut rig.app.world, &checkpoint);
    assert_eq!(*rig.app.world.resource::<Battles>(), battles);
    assert_eq!(*rig.app.world.resource::<OrderOfBattle>(), oob);
    assert!(matches!(
        phase(&rig, rig.unit),
        MarchPhase::AwaitingVictory { .. }
    ));
}

#[test]
fn conquering_a_peoples_last_band_leaves_a_world_that_still_turns() {
    let mut rig = taken_camp();
    order(&mut rig, PLAYER, "conquer").expect("conquer");
    let rival_bands = {
        let mut query = rig.app.world.query::<&PopulationCohort>();
        query
            .iter(&rig.app.world)
            .filter(|c| c.faction == RIVAL)
            .count()
    };
    assert_eq!(rival_bands, 0, "the conquered people has no band left");
    for _ in 0..5 {
        run_turn(&mut rig.app);
    }
    let wire = frame_for(&mut rig.app, PLAYER);
    assert!(!wire.army.is_empty());
    let _ = frame_for(&mut rig.app, RIVAL);
    sync_order_of_battle_world(&mut rig.app.world);
    let oob = rig.app.world.resource::<OrderOfBattle>();
    assert!(
        !oob.units.values().any(|u| u.faction == RIVAL),
        "the bandless people's army is gone from the order of battle"
    );
}

// --- Camp under attack (docs/plan_battles.md "Camp under attack") ---------------------------------

/// Hexes between two tiles on the shipped grid.
fn hexes(app: &App, a: UVec2, b: UVec2) -> u32 {
    let sim = app.world.resource::<core_sim::SimulationConfig>();
    core_sim::grid_utils::hex_distance_wrapped(
        a,
        b,
        sim.grid_size.x,
        sim.map_topology.wrap_horizontal,
    )
}

fn war_levers(app: &App) -> core_sim::WarConfig {
    app.world
        .resource::<core_sim::CombatConfigHandle>()
        .get()
        .war
        .clone()
}

#[test]
fn a_march_halts_at_the_gates_for_the_standoff_then_the_battle_opens() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    let war = war_levers(&rig.app);
    let mut gates_turn = None;
    let mut opened_turn = None;
    for turn in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if gates_turn.is_none() && matches!(phase(&rig, rig.unit), MarchPhase::AtGates { .. }) {
            gates_turn = Some(turn);
            assert!(
                unit_battle(&rig.app, rig.rival_id).is_none(),
                "no battle while the unit stands at the gates"
            );
            let party = party_of(&mut rig).expect("the party");
            let at = rig
                .app
                .world
                .get::<PopulationCohort>(party)
                .unwrap()
                .current_tile;
            let at = rig.app.world.get::<Tile>(at).unwrap().position;
            let camp = tile_of(&rig.app, rig.rival);
            assert_eq!(hexes(&rig.app, at, camp), war.standoff_radius);
            let frame = frame(&mut rig.app);
            assert_eq!(unit_row(&frame, rig.unit).status, "at_gates");
        }
        if unit_battle(&rig.app, rig.rival_id).is_some() {
            opened_turn = Some(turn);
            break;
        }
    }
    let gates = gates_turn.expect("the unit halted at the gates");
    let opened = opened_turn.expect("the battle opened");
    assert!(
        opened >= gates + u64::from(war.standoff_turns) as u32,
        "the battle waits out the standoff ({gates} -> {opened})"
    );
    assert_eq!(
        feed(&rig.app, CommandEventKind::ArmyAtGates),
        2,
        "the camp's people and the attacker's are both told"
    );
}

#[test]
fn the_round_log_matches_the_groups_losses() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let battle = fight_at_the_camp(&mut rig);
    assert!(!battle.round_log.is_empty(), "rounds were fought");
    let last = battle.round_log.last().unwrap();
    assert_eq!(last.round, battle.rounds_fought);
    for (group, ledger) in battle.groups.iter().zip(&last.groups) {
        assert_eq!(ledger.killed, group.killed);
        assert_eq!(ledger.wounded, group.wounded);
        assert_eq!(ledger.standing, group.standing());
        assert_eq!(ledger.broken, group.broken);
    }
    let wire = frame_for(&mut rig.app, PLAYER);
    let _ = wire;
    let wire = frame_for(&mut rig.app, RIVAL);
    let state = wire
        .battles
        .first()
        .expect("the camp's battle is on the wire");
    assert_eq!(state.round_log.len(), battle.round_log.len());
    assert_eq!(state.round_log[0].groups.len(), state.groups.len());
}

#[test]
fn an_occupied_camp_is_listed_with_its_deadline_and_clears() {
    let mut rig = taken_camp();
    let wire = frame_for(&mut rig.app, RIVAL);
    let row = wire.occupations.first().expect("the camp is occupied");
    assert_eq!(row.band, rig.rival_id.0);
    assert_eq!(row.unit, rig.unit.0);
    assert_eq!(row.faction, PLAYER.0);
    let MarchPhase::AwaitingVictory { since_turn } = phase(&rig, rig.unit) else {
        panic!("awaiting");
    };
    assert_eq!(row.since_turn, since_turn);
    assert_eq!(
        row.decide_by_turn,
        since_turn + u64::from(war_levers(&rig.app).victory_order_wait_turns)
    );
    let occupier = frame_for(&mut rig.app, PLAYER);
    assert_eq!(
        occupier.occupations.len(),
        1,
        "the occupier is shown its occupation once, to give the victory order"
    );
    let held = &occupier.occupations[0];
    assert_eq!(held.band, rig.rival_id.0);
    assert_eq!(held.faction, PLAYER.0);
    assert_eq!(held.unit, rig.unit.0);
    let other = frame_for(&mut rig.app, THIRD);
    assert!(other.occupations.is_empty(), "a third people sees nothing");
    order(&mut rig, PLAYER, "withdraw").expect("the order");
    let after = frame_for(&mut rig.app, RIVAL);
    assert!(
        after.occupations.is_empty(),
        "the order ends the occupation"
    );
    assert!(
        frame_for(&mut rig.app, PLAYER).occupations.is_empty(),
        "and the occupier's row too"
    );
}

#[test]
fn a_taken_camp_shocks_the_bands_morale_with_a_war_reason() {
    let mut rig = taken_camp();
    let shock = war_levers(&rig.app).camp_taken_morale_shock;
    assert!(
        rig.app
            .world
            .get::<PopulationCohort>(rig.rival)
            .unwrap()
            .pending_war_shock
            .to_f32()
            >= shock,
        "the shock is waiting to land"
    );
    run_turn(&mut rig.app);
    let cohort = rig.app.world.get::<PopulationCohort>(rig.rival).unwrap();
    assert!(
        cohort.last_morale_contributions.war.to_f32() <= -shock,
        "the war contribution lands"
    );
    let wire = frame_for(&mut rig.app, RIVAL);
    let row = wire
        .populations
        .iter()
        .find(|p| p.band_id == rig.rival_id.0)
        .expect("the rival band");
    assert!(row.morale_war < 0);
}

#[test]
fn the_unit_row_reads_full_strength_the_last_battle_and_its_break_point() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let before = frame(&mut rig.app);
    assert_eq!(unit_row(&before, rig.unit).soldiers_want, DRAFTED);
    assert!(!unit_row(&before, rig.unit).has_battle);
    fight_at_the_camp(&mut rig);
    // The last battle is recorded when the battle settles.
    for _ in 0..MAX_TURNS {
        let tree = rig.app.world.resource::<OrderOfBattle>();
        if tree.units[&rig.unit].last_battle.is_some() {
            break;
        }
        run_turn(&mut rig.app);
    }
    let battle = unit_battle(&rig.app, rig.rival_id).expect("the battle is on the record");
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!(row.soldiers_want, DRAFTED);
    assert!(row.has_battle);
    assert_eq!(
        row.last_battle_turn,
        battle.started_turn.max(row.last_battle_turn)
    );
    let killed = battle
        .groups
        .iter()
        .find(|g| g.unit == Some(rig.unit))
        .map_or(0, |g| g.killed.round() as u32);
    assert_eq!(row.fallen_last_battle, killed);
    assert!(row.break_point > 0.0 && row.break_point < 1.0);
}

/// **The unit row carries what the unit fielded going into its last battle** -- its group's head
/// count before casualties -- and a later raise of the want does not move it.
#[test]
fn the_unit_row_reads_the_strength_it_fielded_and_a_raised_want_does_not_move_it() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    fight_at_the_camp(&mut rig);
    for _ in 0..MAX_TURNS {
        let tree = rig.app.world.resource::<OrderOfBattle>();
        if tree.units[&rig.unit].last_battle.is_some() {
            break;
        }
        run_turn(&mut rig.app);
    }
    let battle = unit_battle(&rig.app, rig.rival_id).expect("the battle is on the record");
    let group = battle
        .groups
        .iter()
        .find(|g| g.unit == Some(rig.unit))
        .expect("the unit's group");
    let fielded = group.start_count.round() as u32;
    let fallen = group.killed.round() as u32;
    assert_eq!(
        fielded, DRAFTED,
        "the Squad fielded every soldier it was sent with"
    );
    // Whole soldiers go down, and a soldier that went down may have been wounded rather than
    // killed, so it is the casualties together that must be non-zero.
    assert!((group.killed + group.wounded) >= 1.0 && fallen <= fielded);
    let wire = frame(&mut rig.app);
    let row = unit_row(&wire, rig.unit);
    assert_eq!(row.strength_last_battle, fielded);
    assert_eq!(row.fallen_last_battle, fallen);
    // Raise the want and let a turn refill: the record is the battle's, not the want's.
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.unit)
        .unwrap()
        .warriors = DRAFTED + RAISED_WANT;
    run_turn(&mut rig.app);
    let later = frame(&mut rig.app);
    let row = unit_row(&later, rig.unit);
    assert_eq!(row.strength_last_battle, fielded);
    assert_eq!(row.fallen_last_battle, fallen);
}

/// How far the want is raised after a battle in the strength-record test.
const RAISED_WANT: u32 = 4;

/// Militia the home band stands up for a war party, and how many of them go out.
const MILITIA: u32 = 6;
const PARTY: u32 = 4;

/// **A war party goes out from the band's militia and comes back as workers**: it is a temporary
/// unit under the people's box, refused past the militia, removed when it folds home, and its
/// survivors return to the band's working hands.
#[test]
fn a_war_party_goes_out_from_the_militia_and_is_removed_when_it_folds_home() {
    let mut rig = rig();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = MILITIA;
    let working_before = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home)
        .unwrap()
        .working;

    // Past the militia, nothing is sent and nothing taken.
    assert!(
        apply_war_party(
            &mut rig.app.world,
            PLAYER,
            rig.home_id.0,
            MILITIA + 1,
            rig.rival_id.0,
            0,
            Some(FIELD_FOOD)
        )
        .is_err(),
        "more than the militia"
    );
    assert!(
        apply_war_party(
            &mut rig.app.world,
            PLAYER,
            rig.home_id.0,
            0,
            rig.rival_id.0,
            0,
            None
        )
        .is_err(),
        "nobody"
    );
    assert_eq!(
        rig.app
            .world
            .get::<PopulationCohort>(rig.home)
            .unwrap()
            .working,
        working_before
    );

    let party = apply_war_party(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        PARTY,
        rig.rival_id.0,
        0,
        Some(FIELD_FOOD),
    )
    .expect("the war party goes out")
    .unit;
    {
        let oob = rig.app.world.resource::<OrderOfBattle>();
        let unit = &oob.units[&party];
        assert_eq!(unit.kind, UnitKind::WarParty);
        assert!(unit.is_away());
        assert_eq!(unit.sent, PARTY);
        assert_eq!(oob.root_of(PLAYER), unit.parent, "it sits under the box");
    }
    assert_eq!(
        rig.app
            .world
            .get::<PopulationCohort>(rig.home)
            .unwrap()
            .working,
        working_before - Scalar::from_u32(PARTY),
        "the party's hands left the band"
    );

    // Out, then called home: it folds, is removed, and its hands are workers again.
    run_turn(&mut rig.app);
    apply_unit_recall(&mut rig.app.world, PLAYER, party.0).expect("recalled");
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if !rig
            .app
            .world
            .resource::<OrderOfBattle>()
            .units
            .contains_key(&party)
        {
            break;
        }
    }
    assert!(
        !rig.app
            .world
            .resource::<OrderOfBattle>()
            .units
            .contains_key(&party),
        "a war party is removed when it folds home"
    );
    assert!(party_of(&mut rig).is_none(), "its party folded back");
    let working_after = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home)
        .unwrap()
        .working;
    assert!(
        working_after > working_before - Scalar::from_u32(PARTY),
        "the survivors are workers again: {working_after:?} of {working_before:?}"
    );
}

// --- The pace a march walks (#969) -----------------------------------------------------------------

/// Hexes a freshly launched unit stands from its camp after its assembling turn and its first step.
fn hexes_out_after_first_step(pace: u32) -> u32 {
    let mut rig = rig();
    set_foot_pace(&mut rig.app.world, pace);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let home = tile_of(&rig.app, rig.home);
    let far = far_from(&rig.app, home);
    move_band(&mut rig.app, rig.rival, far);
    let party = party_of(&mut rig).unwrap();
    run_turn(&mut rig.app);
    assert_eq!(tile_of(&rig.app, party), home, "assembling: not yet out");
    run_turn(&mut rig.app);
    hexes(&rig.app, home, tile_of(&rig.app, party))
}

#[test]
fn the_march_walks_the_band_pace() {
    // Liveness: the lever moves the march.
    assert_eq!(hexes_out_after_first_step(1), 1);
    assert_eq!(hexes_out_after_first_step(2), 2);
}

#[test]
fn an_assembling_unit_that_is_recalled_folds_straight_back() {
    let mut rig = rig();
    march(&mut rig, None).expect("the unit marches");
    run_turn(&mut rig.app);
    assert!(matches!(
        phase(&rig, rig.unit),
        MarchPhase::Assembling { .. }
    ));
    apply_unit_recall(&mut rig.app.world, PLAYER, rig.unit.0).expect("an assembling unit recalls");
    run_turn(&mut rig.app);
    assert!(
        party_of(&mut rig).is_none(),
        "it is at home: it folds at once"
    );
    run_turn(&mut rig.app);
    assert!(
        unit_march(&rig.app, rig.unit).is_none(),
        "the unit reads home again"
    );
}

// --- The camp outcome rows carry what moved (`army/victory.rs` -> `push_camp_events`) -----------

/// Fodder stocked on the camp for the raze test, and the share-rounded whole amount burned.
const CAMP_FODDER: f32 = 40.0;

/// The `key=value` tokens of the detail of the `kind` row filed against `faction`.
fn row_tokens(app: &App, kind: CommandEventKind, faction: FactionId) -> BTreeMap<String, String> {
    let log = app.world.resource::<CommandEventLog>();
    let entry = log
        .iter()
        .find(|e| e.kind == kind && e.faction == faction)
        .expect("the row was filed");
    entry
        .detail
        .as_deref()
        .unwrap_or_default()
        .split(' ')
        .filter_map(|token| token.split_once('='))
        .map(|(k, v)| (k.to_string(), v.to_string()))
        .collect()
}

/// The sum of the `id:n` entries of a list token.
fn list_sum(tokens: &BTreeMap<String, String>, key: &str) -> u32 {
    tokens.get(key).map_or(0, |list| {
        list.split(',')
            .map(|part| {
                part.split_once(':')
                    .expect("id:n")
                    .1
                    .parse::<u32>()
                    .unwrap()
            })
            .sum()
    })
}

#[test]
fn a_raid_row_carries_the_food_and_goods_it_took() {
    let mut rig = taken_camp();
    let camp_food = food(&rig.app, rig.rival);
    order(&mut rig, PLAYER, "raid").expect("raid");
    let taken = camp_food - food(&rig.app, rig.rival);
    assert!(taken > 0.0, "liveness: something was taken");
    for (who, side) in [(RIVAL, "lost"), (PLAYER, "gained")] {
        let tokens = row_tokens(&rig.app, CommandEventKind::CampRaided, who);
        assert_eq!(tokens["side"], side);
        assert_eq!(tokens["food"], (taken.floor() as u32).to_string());
        assert!(tokens.contains_key("captives"), "{tokens:?}");
        assert!(!tokens.contains_key("burned_food"), "a raid burns nothing");
    }
}

#[test]
fn a_raze_row_carries_what_burned() {
    let mut rig = taken_camp();
    rig.app
        .world
        .get_mut::<PopulationCohort>(rig.rival)
        .unwrap()
        .stores
        .add(core_sim::FODDER, Scalar::from_f32(CAMP_FODDER));
    let camp_food = food(&rig.app, rig.rival);
    order(&mut rig, PLAYER, "raze").expect("raze");
    let left = food(&rig.app, rig.rival);
    let fodder_left = rig
        .app
        .world
        .get::<PopulationCohort>(rig.rival)
        .unwrap()
        .stores
        .get(core_sim::FODDER)
        .to_f32();
    let tokens = row_tokens(&rig.app, CommandEventKind::CampRazed, RIVAL);
    let taken_food: u32 = tokens["food"].parse().unwrap();
    let burned_food: u32 = tokens["burned_food"].parse().unwrap();
    // What left the camp's food store is what was carried off plus what burned (whole units each).
    let gone = camp_food - left;
    assert!(
        ((taken_food + burned_food) as f32 - gone).abs() <= 2.0,
        "food {taken_food} + burned {burned_food} vs {gone}"
    );
    assert!(burned_food > 0, "liveness: the burn took food");
    let burned_fodder = list_sum(&tokens, "burned");
    assert_eq!(
        burned_fodder,
        (CAMP_FODDER - fodder_left).floor() as u32,
        "the burned list names the fodder"
    );
    assert!(tokens["burned"].starts_with("fodder:"), "{tokens:?}");
    assert_eq!(
        tokens,
        row_tokens(&rig.app, CommandEventKind::CampRazed, PLAYER)
            .into_iter()
            .map(|(k, v)| if k == "side" {
                (k, "lost".to_string())
            } else {
                (k, v)
            })
            .collect::<BTreeMap<_, _>>(),
        "both rows carry the same goods"
    );
}

#[test]
fn a_withdraw_files_two_camp_withdrawn_rows_with_no_goods() {
    let mut rig = taken_camp();
    order(&mut rig, PLAYER, "withdraw").expect("withdraw");
    assert_eq!(feed(&rig.app, CommandEventKind::CampWithdrawn), 2);
    for who in [RIVAL, PLAYER] {
        let tokens = row_tokens(&rig.app, CommandEventKind::CampWithdrawn, who);
        assert_eq!(tokens["captives"], "0");
        for key in ["food", "took", "burned", "burned_food"] {
            assert!(!tokens.contains_key(key), "{key} on a withdraw");
        }
    }
}

/// The `expedition_phase` word the DECODED wire row of the unit's party publishes.
fn published_party_phase(rig: &mut Rig) -> String {
    let party = party_of(rig).expect("the unit's party is out");
    let wire = frame(&mut rig.app);
    wire.populations
        .iter()
        .find(|cohort| cohort.entity == party.to_bits())
        .expect("the party is on the wire")
        .expedition_phase
        .clone()
}

/// A war party only reads "awaiting" (needs a command) at the one real decision; assembling and
/// standing at the gates are its own march and publish the word a marching party publishes.
#[test]
fn a_war_party_publishes_awaiting_only_when_it_needs_a_victory_order() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    assert!(matches!(
        phase(&rig, rig.unit),
        MarchPhase::Assembling { .. }
    ));
    assert_eq!(published_party_phase(&mut rig), "outbound", "assembling");

    let mut at_gates = false;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if matches!(phase(&rig, rig.unit), MarchPhase::AtGates { .. }) {
            at_gates = true;
            break;
        }
    }
    assert!(at_gates, "the unit reached the gates");
    assert_eq!(published_party_phase(&mut rig), "outbound", "at the gates");

    let mut rig = rig_taken_camp();
    assert!(matches!(
        phase(&rig, rig.unit),
        MarchPhase::AwaitingVictory { .. }
    ));
    assert_eq!(published_party_phase(&mut rig), "awaiting", "victory wait");
}

fn rig_taken_camp() -> Rig {
    let mut rig = rig();
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    fight_at_the_camp(&mut rig);
    rig
}

/// A people that fights nowhere in these worlds and is registered, so it can be an onlooker.
const WATCHER: FactionId = FactionId(5);
/// Registered peoples ids `0..=` this, so the player, the rival and the watcher are all on the roster.
const ROSTER_RIVALS: u32 = 9;

/// `battle_witnessed` rows on the decoded frame, filed to `to`.
fn witness_rows(app: &mut App, to: FactionId) -> Vec<sim_schema::CommandEventState> {
    frame_for(app, to)
        .command_events
        .into_iter()
        .filter(|e| e.kind == "battle_witnessed" && e.faction == to.0)
        .collect()
}

/// Run the player's unit against the rival camp until the battle settles. With `watched` a camp of
/// the watcher's people stands on the rival camp's tile.
fn settle_at_the_camp(watched: bool) -> Rig {
    let mut rig = rig();
    rig.app
        .insert_resource(core_sim::FactionRegistry::with_ai_factions(ROSTER_RIVALS));
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let first = far_from(&rig.app, tile_of(&rig.app, rig.home));
    move_band(&mut rig.app, rig.rival, first);
    if watched {
        common::army_rig::plant_camp_of(&mut rig.app, rig.home, WATCHER, first);
    }
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if feed(&rig.app, CommandEventKind::BattleEnded) > 0 {
            return rig;
        }
    }
    panic!("the camp battle never settled");
}

/// **A people that watched a unit take a camp gets one line for it; the people in it, and a people
/// that could not see the camp, get none.**
#[test]
fn a_lit_onlooker_gets_one_witness_line_naming_both_peoples_and_the_result() {
    let mut rig = settle_at_the_camp(true);
    let rows = witness_rows(&mut rig.app, WATCHER);
    assert_eq!(rows.len(), 1, "one line for the one battle: {rows:?}");
    let row = &rows[0];
    assert_eq!(row.band, 0, "no band on the line");
    let detail = row.detail.as_deref().unwrap_or_default();
    assert!(detail.contains("outcome=CampTaken"), "{detail}");
    assert!(
        detail.contains(&format!("band={}", rig.rival_id.0)),
        "{detail}"
    );
    assert!(
        detail.contains(&format!("attacker={} camp_faction={}", PLAYER.0, RIVAL.0)),
        "{detail}"
    );
    let names = rig.app.world.resource::<core_sim::FactionNames>();
    let called = |faction: FactionId| {
        names
            .name(faction)
            .map_or_else(|| format!("Faction {}", faction.0), str::to_string)
    };
    let (attacker, camp_people) = (called(PLAYER), called(RIVAL));
    assert!(
        row.label.starts_with(&format!("{attacker} attacked ")),
        "{}",
        row.label
    );
    assert!(row.label.ends_with(": the camp fell"), "{}", row.label);
    assert!(
        row.label.contains(&format!("of the {camp_people}")),
        "{}",
        row.label
    );
    for participant in [PLAYER, RIVAL] {
        assert!(
            witness_rows(&mut rig.app, participant).is_empty(),
            "{participant:?} fought it"
        );
    }
}

#[test]
fn a_dark_onlooker_gets_no_witness_line() {
    let mut rig = settle_at_the_camp(false);
    assert!(witness_rows(&mut rig.app, WATCHER).is_empty());
    assert!(feed(&rig.app, CommandEventKind::BattleWitnessed) == 0);
}

// ---- A taken camp's battle stays on the wire while the camp is occupied -------------------------

/// The player's frame battle that sits at the rival camp, if it is on the wire.
fn rival_camp_battle(rig: &mut Rig) -> Option<sim_schema::BattleState> {
    let camp = rig.rival_id.0;
    frame_for(&mut rig.app, PLAYER)
        .battles
        .into_iter()
        .find(|b| b.camp == camp)
}

#[test]
fn a_taken_camps_battle_stays_on_the_wire_as_it_settled_while_the_camp_is_occupied() {
    let mut rig = taken_camp();
    let settled = rival_camp_battle(&mut rig).expect("the settling frame carries the battle");
    assert_eq!(settled.outcome, "camp_taken");
    let credited = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .battles_fought
        .clone();
    run_turn(&mut rig.app);
    assert!(matches!(
        phase(&rig, rig.unit),
        MarchPhase::AwaitingVictory { .. }
    ));
    let kept = rival_camp_battle(&mut rig).expect("the occupied camp's battle is still published");
    assert_eq!(kept, settled, "published as it settled: no new rounds");
    run_turn(&mut rig.app);
    if matches!(
        phase_if_away(&rig),
        Some(MarchPhase::AwaitingVictory { .. })
    ) {
        assert_eq!(
            rival_camp_battle(&mut rig),
            Some(settled),
            "and on every turn of the wait"
        );
    }
    let after = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .battles_fought
        .clone();
    let counted = |ledger: &BTreeMap<FactionId, u32>| ledger.get(&PLAYER).copied().unwrap_or(0);
    assert!(
        counted(&after) <= counted(&credited) + 1,
        "the battle is credited once, not once per turn kept"
    );
}

fn phase_if_away(rig: &Rig) -> Option<MarchPhase> {
    unit_march(&rig.app, rig.unit).map(|m| m.phase)
}

#[test]
fn a_victory_order_lets_the_next_pass_drop_the_kept_battle() {
    let mut rig = taken_camp();
    run_turn(&mut rig.app);
    assert!(rival_camp_battle(&mut rig).is_some(), "kept while occupied");
    order(&mut rig, PLAYER, "withdraw").expect("withdraw");
    run_turn(&mut rig.app);
    assert!(
        rival_camp_battle(&mut rig).is_none(),
        "the occupation resolved, so the battle is gone"
    );
}

#[test]
fn the_default_raid_resolving_the_occupation_drops_the_kept_battle() {
    let mut rig = taken_camp();
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if feed(&rig.app, CommandEventKind::CampRaided) > 0 {
            break;
        }
        assert!(
            rival_camp_battle(&mut rig).is_some(),
            "kept during the wait"
        );
    }
    assert!(feed(&rig.app, CommandEventKind::CampRaided) > 0);
    run_turn(&mut rig.app);
    assert!(rival_camp_battle(&mut rig).is_none());
}

#[test]
fn a_kept_battle_survives_a_checkpoint_mid_wait() {
    let mut rig = taken_camp();
    run_turn(&mut rig.app);
    let before = rig.app.world.resource::<Battles>().clone();
    assert!(before
        .by_id
        .values()
        .any(|b| b.carried && b.outcome.is_some()));
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app.world.insert_resource(Battles::default());
    restore_sim_state(&mut rig.app.world, &checkpoint);
    assert_eq!(*rig.app.world.resource::<Battles>(), before);
    assert!(rival_camp_battle(&mut rig).is_some());
}

/// The rival camp's guard, as the rival's own people see it.
fn rival_guard_row(rig: &mut Rig) -> UnitState {
    frame_for(&mut rig.app, RIVAL)
        .army
        .into_iter()
        .find(|row| row.kind == "guard" || row.kind == "squad")
        .expect("the rival's guard")
}

/// **A guard that defends its own camp shows the battle in the order of battle** (#1049): the fight
/// while it goes on, and what it cost once it ends, though its soldiers fight pooled in the camp's
/// Army group.
#[test]
fn a_guard_defending_its_camp_reads_the_battle_and_its_result() {
    let mut rig = rig();
    garrison(&mut rig, 60);
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let before = rival_guard_row(&mut rig);
    assert!(!before.has_battle && before.battle == 0);
    fight_at_the_camp(&mut rig);
    for _ in 0..MAX_TURNS {
        let battle = unit_battle(&rig.app, rig.rival_id).expect("the battle");
        let army = battle.group(GroupKind::Army).expect("an army group");
        let row = rival_guard_row(&mut rig);
        assert_eq!(row.status, "home");
        assert_eq!(row.battle, battle.id.0, "the guard is in the camp's battle");
        assert_eq!(row.routed, army.broken);
        assert_eq!(row.strength_last_battle, army.start_count as u32);
        assert_eq!(row.fallen_last_battle, army.killed as u32);
        assert_eq!(row.has_battle, battle.outcome.is_some());
        if battle.outcome.is_some() {
            assert_eq!(
                row.last_battle_turn,
                battle.round_log.last().expect("rounds").turn
            );
            return;
        }
        run_turn(&mut rig.app);
    }
    panic!("the battle never settled");
}

// --- Gear sets the pace, and no way through ------------------------------------------------------

/// The pace a test-built gun carries, in hexes a turn, below the pace of the people carrying it.
const GUN_PACE: f32 = 1.0;
/// The pace people walk at in the gun test.
const UNLADEN_PACE: u32 = 2;

/// Hexes the party stands from its camp after its assembling turn and its first step, with a gun
/// for every soldier or none.
fn first_step_with_guns(guns: bool) -> u32 {
    let mut rig = rig();
    set_foot_pace(&mut rig.app.world, UNLADEN_PACE);
    let mut equipment = (*rig
        .app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get())
    .clone();
    let (id, gun) = equipment
        .items
        .iter_mut()
        .next()
        .expect("the roster has items");
    let (id, tier) = (id.clone(), gun.tiers[0].id.clone());
    gun.pace = Some(GUN_PACE);
    rig.app
        .world
        .resource_mut::<core_sim::EquipmentConfigHandle>()
        .replace(std::sync::Arc::new(equipment));
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let home = tile_of(&rig.app, rig.home);
    let far = far_from(&rig.app, home);
    move_band(&mut rig.app, rig.rival, far);
    let party = party_of(&mut rig).unwrap();
    if guns {
        let soldiers = rig
            .app
            .world
            .get::<PopulationCohort>(party)
            .unwrap()
            .work_pool();
        rig.app
            .world
            .get_mut::<BandEquipment>(party)
            .expect("the party's gear")
            .stock(&id, soldiers, &tier, None);
    }
    run_turn(&mut rig.app);
    run_turn(&mut rig.app);
    hexes(&rig.app, home, tile_of(&rig.app, party))
}

#[test]
fn an_army_goes_at_the_pace_of_its_slowest_gear() {
    assert_eq!(first_step_with_guns(false), UNLADEN_PACE);
    assert_eq!(first_step_with_guns(true), GUN_PACE as u32);
}

/// The six sides of a hex.
const SIDES: usize = 6;

#[test]
fn an_army_that_finds_no_way_through_turns_home() {
    let mut rig = rig();
    march(&mut rig, Some(FIELD_FOOD)).expect("the unit marches");
    let home = tile_of(&rig.app, rig.home);
    let far = far_from(&rig.app, home);
    move_band(&mut rig.app, rig.rival, far);
    // Sealed after the order, so the march finds it out on the way.
    let mut movement = (*rig
        .app
        .world
        .resource::<core_sim::MovementConfigHandle>()
        .get())
    .clone();
    movement.modes.foot.closed_terrain = vec![sim_runtime::TerrainType::AlpineMountain];
    rig.app
        .world
        .resource_mut::<core_sim::MovementConfigHandle>()
        .replace(std::sync::Arc::new(movement));
    let registry = rig.app.world.resource::<TileRegistry>();
    let ring: Vec<Entity> = (0..SIDES)
        .filter_map(|side| {
            core_sim::grid_utils::hex_neighbor(
                far.x,
                far.y,
                side,
                registry.width,
                registry.height,
                true,
            )
        })
        .filter_map(|(x, y)| registry.index(x, y))
        .collect();
    for entity in ring {
        rig.app
            .world
            .get_mut::<core_sim::Tile>(entity)
            .expect("a tile")
            .terrain = sim_runtime::TerrainType::AlpineMountain;
    }
    let said = |rig: &Rig| {
        rig.app
            .world
            .resource::<core_sim::CommandEventLog>()
            .iter()
            .any(|entry| {
                entry.label == "There is no way through to there. The army is heading home."
            })
    };
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if said(&rig) {
            break;
        }
    }
    assert!(said(&rig));
}

/// Hexes east of the home camp the river camp stands, inside the home people's sight.
const SEEN_TILES: u32 = 2;

#[test]
fn a_march_on_a_camp_remembered_on_a_river_hex_is_taken() {
    let mut rig = rig();
    let home = tile_of(&rig.app, rig.home);
    let river = UVec2::new(home.x + SEEN_TILES, home.y);
    common::flood_tile(&mut rig.app.world, river);
    move_band(&mut rig.app, rig.rival, river);
    run_turn(&mut rig.app);
    // The camp goes on out of sight; the people remember it on the river.
    let far = far_from(&rig.app, far_from(&rig.app, home));
    move_band(&mut rig.app, rig.rival, far);
    march(&mut rig, Some(FIELD_FOOD)).expect("a march on a camp remembered on a river hex");
}

#[test]
fn a_march_on_a_camp_on_a_river_hex_arrives_beside_it() {
    let mut rig = rig();
    let home = tile_of(&rig.app, rig.home);
    let far = far_from(&rig.app, home);
    common::flood_tile(&mut rig.app.world, far);
    move_band(&mut rig.app, rig.rival, far);
    march(&mut rig, Some(FIELD_FOOD)).expect("a march on a camp on a river hex");
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        let at_gates = matches!(phase(&rig, rig.unit), MarchPhase::AtGates { .. });
        if at_gates {
            break;
        }
    }
    let party = party_of(&mut rig).expect("the party is out");
    assert!(matches!(phase(&rig, rig.unit), MarchPhase::AtGates { .. }));
    assert_eq!(hexes(&rig.app, tile_of(&rig.app, party), far), 1);
}
