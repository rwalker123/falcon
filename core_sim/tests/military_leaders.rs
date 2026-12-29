//! **Military leaders, unit posts, what a leader gives, and headquarters** (#956,
//! `.claude/rules/core_sim/leadership.md` -> "Military leaders", `battles.md` -> "Headquarters").
//!
//! The battles here are written down as settled `Battle` rows and run through the turn's aftermath,
//! so each ending is exactly the one under test.

use std::sync::Arc;

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::*;
use core_sim::army::headquarters::{
    apply_unit_headquarters, overrun_headquarters, walk_headquarters, FallenGuard,
    HeadquartersGoal, HeadquartersOrder,
};
use core_sim::army::march::apply_war_party;
use core_sim::army::orders::{apply_unit_new, apply_unit_station};
use core_sim::army::{sync_order_of_battle_world, OrderOfBattle, UnitId, UnitKind};
use core_sim::battle::aftermath::advance_command_aftermath;
use core_sim::battle::{
    Attacker, Battle, BattleGroup, BattleId, BattleOutcome, BattleSite, Battles, GroupKind,
    RoundLogEntry, RoundLogGroup,
};
use core_sim::forecast_query::answer_forecast_query;
use core_sim::leader_help::{help_of, view_of_world, Standing};
use core_sim::leaders::{assign_leader, LeaderClock, LeaderMaking, NewLeader};
use core_sim::save::{decode_save, encode_save};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{
    advance_leadership, build_test_app, check_leader_agreement, leader_threshold,
    recapture_snapshot_in_place, run_turn, BandId, BandLeadership, CommandConfig,
    CommandConfigHandle, CommandEventKind, CommandEventLog, Deeds, FactionId, LaborAllocation,
    LaborTarget, LeaderHome, LeaderId, LeaderNameCatalogHandle, LeaderPost, LeaderRegistry,
    LeaderSpecialty, LeadershipConfigHandle, PopulationCohort, Scalar, SimulationConfig,
    SimulationTick, SnapshotHistory, Tile, TileRegistry, ViewerFaction,
};
use sim_runtime::{CommandRangeQuery, QueryPayload, QueryReply};
use sim_schema::{UnitState, WorldSnapshot};

mod common;
use common::army_rig::{found_tribe, raise_squad, set_soldiers};

const PLAYER: FactionId = FactionId(0);
/// Working hands of the rival's camp.
const RIVAL_WORKERS: u32 = 6;
const RIVAL: FactionId = FactionId(9);
/// Soldiers of the player's first Squad.
const SOLDIERS: u32 = 10;
/// The people of a level-1 headquarters.
const HQ_PEOPLE: u32 = 2;
const HOME_WORKERS: f32 = 80.0;
/// The guard size with a headquarters both at its top and under it.
const TWO_HEADQUARTERS_LEVEL: u8 = 2;
const FOOD_PER_WORKER: f32 = 40.0;
/// Hexes east of the home camp the kin camp is moved to.
const KIN_DISTANCE: u32 = 3;
/// Hexes south of the home camp a headquarters or an enemy is set down at.
const FAR: u32 = 12;
/// A battle id no turn opens.
const BATTLE: u64 = 700;
/// Military experience of a test leader.
const SEASONED: f64 = 20.0;
/// Head counts of the written battles' groups.
const FIELDED: f32 = 10.0;

struct Rig {
    app: App,
    guard: UnitId,
    squad: UnitId,
    home: BandId,
    home_entity: Entity,
    kin: BandId,
    at: UVec2,
}

fn band_entity(app: &mut App, id: BandId) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query
        .iter(&app.world)
        .find(|(_, band)| **band == id)
        .map(|(entity, _)| entity)
        .expect("the band exists")
}

fn tile_entity(app: &App, at: UVec2) -> Entity {
    app.world
        .resource::<TileRegistry>()
        .index(at.x, at.y)
        .expect("a tile on the map")
}

fn move_band(app: &mut App, entity: Entity, to: UVec2) {
    let tile = tile_entity(app, to);
    let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
    cohort.current_tile = tile;
    cohort.home = tile;
}

/// A two-band tribe whose guard is one Squad of [`SOLDIERS`] on the home band (no headquarters).
fn squad_rig() -> Rig {
    let mut app = build_test_app();
    run_turn(&mut app);
    common::flatten_land(&mut app.world);
    let (entity, tile) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &PopulationCohort), Without<core_sim::Expedition>>();
        let (entity, cohort) = query
            .iter(&app.world)
            .find(|(_, cohort)| cohort.faction == PLAYER)
            .expect("the player's band");
        (entity, cohort.current_tile)
    };
    let at = app.world.get::<Tile>(tile).unwrap().position;
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
        cohort.working = Scalar::from_f32(HOME_WORKERS);
        cohort.sync_size();
        cohort
            .stores
            .add_food("dry", Scalar::from_f32(HOME_WORKERS * FOOD_PER_WORKER));
    }
    found_tribe(&mut app.world, PLAYER, entity, at);
    let guard = raise_squad(&mut app.world, PLAYER, SOLDIERS);
    let home = app.world.resource::<OrderOfBattle>().units[&guard]
        .band
        .expect("the guard's home band");
    let kin = {
        let mut query = app.world.query::<(&BandId, &PopulationCohort)>();
        query
            .iter(&app.world)
            .find(|(id, cohort)| cohort.faction == PLAYER && **id != home)
            .map(|(id, _)| *id)
            .expect("the kin band")
    };
    let kin_entity = band_entity(&mut app, kin);
    move_band(&mut app, kin_entity, UVec2::new(at.x + KIN_DISTANCE, at.y));
    Rig {
        app,
        guard,
        squad: guard,
        home,
        home_entity: entity,
        kin,
        at,
    }
}

/// [`squad_rig`] grown one size: the guard holds a headquarters over the 1st Squad.
fn rig() -> Rig {
    let mut rig = squad_rig();
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .learned
        .insert(PLAYER, 1);
    sync_order_of_battle_world(&mut rig.app.world);
    rig.squad = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .soldier_units_under(rig.guard)[0];
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    rig
}

fn mint(app: &mut App, faction: FactionId, military: f64) -> LeaderId {
    let names = app.world.resource::<LeaderNameCatalogHandle>().get();
    let map_seed = app.world.resource::<SimulationConfig>().map_seed;
    let clock = LeaderClock::of_world(&app.world).expect("configs");
    app.world.resource_mut::<LeaderRegistry>().mint(
        LeaderMaking {
            catalog: &names,
            map_seed,
            clock,
        },
        NewLeader {
            faction,
            specialty: LeaderSpecialty::Military,
            home: LeaderHome::Band(BandId(0)),
            experience: military,
            turn: 0,
        },
    )
}

fn assign(rig: &mut Rig, leader: LeaderId, unit: UnitId) -> Result<(), String> {
    assign_leader(
        &mut rig.app.world,
        PLAYER,
        leader,
        LeaderPost::Unit(unit),
        None,
    )
    .map_err(|refusal| refusal.0)
}

fn registry(rig: &Rig) -> &LeaderRegistry {
    rig.app.world.resource::<LeaderRegistry>()
}

fn oob(rig: &Rig) -> &OrderOfBattle {
    rig.app.world.resource::<OrderOfBattle>()
}

fn lead_of(rig: &Rig, unit: UnitId) -> f32 {
    let config = CommandConfig::builtin();
    view_of_world(&rig.app.world, &config)
        .expect("a view")
        .lead_of(unit)
        .both
}

fn group(kind: GroupKind, unit: Option<UnitId>, broken: bool) -> BattleGroup {
    BattleGroup {
        kind,
        start_count: FIELDED,
        contingents: Vec::new(),
        killed: 0.0,
        wounded: 0.0,
        killed_carry: 0.0,
        order: Default::default(),
        pursuit: Default::default(),
        broken,
        ledger: Default::default(),
        break_point: None,
        front: Default::default(),
        skill: 0.0,
        lead: Default::default(),
        unit,
        holds_side: false,
    }
}

/// A camp battle at `camp` against the rival's `attacker`, fought this turn: `killed` of the
/// defending army's [`FIELDED`] fell.
fn battle(
    rig: &Rig,
    defender: UnitId,
    outcome: Option<BattleOutcome>,
    broken: bool,
    killed: f32,
) -> Battle {
    let tick = rig.app.world.resource::<SimulationTick>().0;
    let mut army = group(GroupKind::Army, None, broken);
    army.killed = killed;
    Battle {
        id: BattleId(BATTLE),
        site: BattleSite::Camp(rig.home),
        attacker: Attacker::Pack {
            herd: "no_such_pack".to_string(),
        },
        started_turn: tick,
        rounds_fought: 1,
        groups: vec![army],
        outcome,
        surprise: Default::default(),
        round_log: vec![RoundLogEntry {
            round: 1,
            turn: tick,
            groups: vec![RoundLogGroup {
                standing: FIELDED - killed,
                killed,
                wounded: 0.0,
                broken,
            }],
            hidden_killed: 0.0,
            hidden_wounded: 0.0,
        }],
        hidden_killed_carry: 0.0,
        hidden_wounded_carry: 0.0,
        hidden_lost_this_turn: 0.0,
        hidden_killed: 0.0,
        hidden_wounded: 0.0,
        carried: false,
        defenders: vec![(defender, FIELDED as u32)],
        shaken: Default::default(),
    }
}

fn fight(rig: &mut Rig, fought: Battle) {
    let mut battles = rig.app.world.resource_mut::<Battles>();
    battles.by_id.clear();
    battles.by_id.insert(fought.id, fought);
    advance_command_aftermath(&mut rig.app.world);
}

fn events(rig: &Rig, kind: CommandEventKind) -> Vec<String> {
    rig.app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.kind == kind)
        .map(|entry| entry.label.clone())
        .collect()
}

fn details(rig: &Rig, kind: CommandEventKind) -> Vec<String> {
    rig.app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.kind == kind)
        .filter_map(|entry| entry.detail.clone())
        .collect()
}

#[test]
fn each_way_a_battle_ends_banks_its_points_and_the_price_raises_a_leader() {
    let config = CommandConfig::builtin();
    for (outcome, broken, expected) in [
        (BattleOutcome::CampHeld, false, config.military_points_won),
        (BattleOutcome::CampTaken, false, config.military_points_lost),
        (BattleOutcome::CampTaken, true, config.military_points_broke),
    ] {
        let mut rig = squad_rig();
        let fought = battle(&rig, rig.squad, Some(outcome), broken, 0.0);
        fight(&mut rig, fought);
        assert_eq!(oob(&rig).units[&rig.squad].military_points, expected);
    }

    let mut rig = squad_rig();
    let leadership = rig.app.world.resource::<LeadershipConfigHandle>().get();
    let first = leader_threshold(&leadership, 0);
    let second = leader_threshold(&leadership, 1);
    assert!(second > first);
    let won = battle(&rig, rig.squad, Some(BattleOutcome::CampHeld), false, 0.0);
    let needed = (first / config.military_points_won).ceil() as u32;
    for _ in 0..needed {
        fight(&mut rig, won.clone());
    }
    let squad = oob(&rig).units[&rig.squad].clone();
    assert_eq!(squad.military_leaders, 1);
    assert_eq!(
        squad.military_points,
        f64::from(needed) * config.military_points_won - first
    );
    let raised = registry(&rig)
        .iter()
        .find(|leader| leader.home == LeaderHome::Unit(rig.squad))
        .expect("a leader rose in the unit");
    assert_eq!(raised.specialty, LeaderSpecialty::Military);
    assert_eq!(raised.experience_in(LeaderSpecialty::Military), first);
    assert_eq!(raised.post, None, "they join the pool");
    assert_eq!(events(&rig, CommandEventKind::LeaderRose).len(), 1);
}

#[test]
fn the_militia_banks_to_its_band_apart_from_civic_practice() {
    let mut rig = squad_rig();
    let mut fought = battle(&rig, rig.squad, Some(BattleOutcome::CampHeld), false, 0.0);
    fought.groups = vec![group(GroupKind::Militia, None, false)];
    fought.defenders.clear();
    let before = rig
        .app
        .world
        .get::<BandLeadership>(rig.home_entity)
        .unwrap()
        .clone();
    fight(&mut rig, fought);
    let after = rig
        .app
        .world
        .get::<BandLeadership>(rig.home_entity)
        .unwrap();
    assert_eq!(
        after.practice_of(LeaderSpecialty::Military),
        CommandConfig::builtin().military_points_won
    );
    assert_eq!(after.from_builds, before.from_builds);
    assert_eq!(oob(&rig).units[&rig.squad].military_points, 0.0);
    // The militia fought for its own camp.
    assert_eq!(
        after.military_deeds,
        Deeds::fought(CommandConfig::builtin().military_points_won, true)
    );
}

#[test]
fn each_refusal_is_one_sentence_and_changes_nothing() {
    let mut rig = rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let other = mint(&mut rig.app, PLAYER, SEASONED);
    let (squad, guard) = (rig.squad, rig.guard);

    assert!(assign(&mut rig, leader, UnitId(9_999))
        .unwrap_err()
        .contains("not one of your"));
    assign(&mut rig, leader, squad).expect("a squad at home takes a pool leader");
    assert!(assign(&mut rig, leader, squad)
        .unwrap_err()
        .contains("already leads"));

    let fought = battle(&rig, squad, None, false, 0.0);
    rig.app
        .world
        .resource_mut::<Battles>()
        .by_id
        .insert(fought.id, fought);
    assert_eq!(
        assign(&mut rig, other, squad).unwrap_err(),
        "That unit is in a battle."
    );
    assert!(assign(&mut rig, leader, guard)
        .unwrap_err()
        .contains("unit is in a battle"));
    rig.app.world.resource_mut::<Battles>().by_id.clear();

    let kin = rig.kin;
    apply_unit_station(&mut rig.app.world, PLAYER, squad.0, kin.0).expect("the squad walks");
    assert!(assign(&mut rig, other, squad)
        .unwrap_err()
        .contains("on the walk"));
    assert_eq!(registry(&rig).get(other).unwrap().post, None);
    let to_pool = |rig: &mut Rig, leader| {
        assign_leader(&mut rig.app.world, PLAYER, leader, None, None).map_err(|refusal| refusal.0)
    };
    assert!(to_pool(&mut rig, leader).unwrap_err().contains("walk"));
    assert!(to_pool(&mut rig, other).unwrap_err().contains("already"));
    check_leader_agreement(&mut rig.app.world).expect("the registry agrees");

    // At home a unit's leader goes to the pool and the post stays empty; a band's cannot.
    let mut rig = self::rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let squad = rig.squad;
    assign(&mut rig, leader, squad).unwrap();
    to_pool(&mut rig, leader).expect("a unit's leader at home");
    assert_eq!(registry(&rig).get(leader).unwrap().post, None);
    let chief = registry(&rig)
        .iter()
        .find(|person| matches!(person.post, Some(LeaderPost::Band(_))))
        .map(|person| person.id)
        .expect("the band's chief");
    assert!(to_pool(&mut rig, chief).is_err());
    check_leader_agreement(&mut rig.app.world).expect("the registry agrees");
}

#[test]
fn a_unit_away_from_camp_is_taken_only_by_a_leader_standing_with_it() {
    let mut rig = rig();
    let (squad, guard) = (rig.squad, rig.guard);
    let pooled = mint(&mut rig.app, PLAYER, SEASONED);
    let beside = mint(&mut rig.app, PLAYER, SEASONED);
    assign(&mut rig, beside, guard).expect("the guard's post is filled at home");
    // March the Squad out and stand the headquarters beside its party.
    let out = UVec2::new(rig.at.x, rig.at.y + FAR);
    let home = rig.home;
    let kin = rig.kin;
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    let rival = rival_band(&mut rig, out);
    core_sim::army::march::apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        squad.0,
        rival.0,
        None,
        None,
    )
    .expect("the squad marches");
    move_party(&mut rig.app, squad, UVec2::new(out.x, out.y - 1));
    let refused = assign(&mut rig, pooled, squad).unwrap_err();
    assert!(refused.contains("away from your camps"), "{refused}");
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&guard)
        .unwrap()
        .headquarters
        .as_mut()
        .unwrap()
        .tile = UVec2::new(out.x, out.y - 1);
    // It has arrived there: a headquarters on the walk changes no leader.
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&guard)
        .unwrap()
        .headquarters
        .as_mut()
        .unwrap()
        .goal = HeadquartersGoal::Hex(UVec2::new(out.x, out.y - 1));
    assign(&mut rig, beside, squad).expect("the leader standing with it takes it");
    assert_eq!(
        registry(&rig).get(beside).unwrap().post,
        Some(LeaderPost::Unit(squad))
    );
    assert_ne!(home, kin);
}

/// A camp of the rival's at `at`, with working hands.
fn rival_band(rig: &mut Rig, at: UVec2) -> BandId {
    let settle = core_sim::SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = core_sim::split_band_from_parent(
        &mut rig.app.world,
        rig.home_entity,
        RIVAL_WORKERS,
        &settle,
    )
    .expect("a band to hand to the rival");
    let entity = band_entity(&mut rig.app, split.band);
    move_band(&mut rig.app, entity, at);
    rig.app
        .world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .faction = RIVAL;
    sync_order_of_battle_world(&mut rig.app.world);
    split.band
}

fn move_party(app: &mut App, unit: UnitId, to: UVec2) {
    let tile = tile_entity(app, to);
    let mut query = app
        .world
        .query::<(&core_sim::Expedition, &mut PopulationCohort)>();
    for (expedition, mut cohort) in query.iter_mut(&mut app.world) {
        if matches!(
            expedition.mission,
            core_sim::ExpeditionMission::Attack { unit: carried, .. } if carried == unit
        ) {
            cohort.current_tile = tile;
        }
    }
}

#[test]
fn a_death_is_drawn_the_same_every_time_and_shakes_only_that_battle() {
    let run = || {
        let mut rig = squad_rig();
        let leader = mint(&mut rig.app, PLAYER, SEASONED);
        let squad = rig.squad;
        assign(&mut rig, leader, squad).unwrap();
        // Everyone fell, so the draw cannot miss.
        let fought = battle(&rig, squad, None, false, FIELDED);
        fight(&mut rig, fought);
        rig
    };
    let rig = run();
    let config = CommandConfig::builtin();
    let view = view_of_world(&rig.app.world, &config).unwrap();
    assert!(
        view.leader_of(rig.squad).is_none(),
        "the unit's leader is gone"
    );
    assert_eq!(events(&rig, CommandEventKind::LeaderDied).len(), 1);
    let died = details(&rig, CommandEventKind::LeaderDied);
    assert!(died[0].starts_with("hex="), "it says where: {died:?}");
    assert!(died[0].contains("cause=battle"), "{died:?}");
    assert_eq!(
        events(&run(), CommandEventKind::LeaderDied),
        events(&rig, CommandEventKind::LeaderDied)
    );
    let shaken = &rig.app.world.resource::<Battles>().by_id[&BattleId(BATTLE)].shaken;
    assert!(shaken.contains(&rig.squad));
    assert_eq!(lead_of(&rig, rig.squad), -config.shaken_penalty);
    let mut rig = rig;
    rig.app.world.resource_mut::<Battles>().by_id.clear();
    assert_eq!(lead_of(&rig, rig.squad), 0.0);

    // The unit remembers it until somebody takes the post.
    let mut rig = run();
    let squad = rig.squad;
    rig.app.world.resource_mut::<Battles>().by_id.clear();
    assert!(oob(&rig).units[&squad].lost_leader);
    let next = mint(&mut rig.app, PLAYER, SEASONED);
    assign(&mut rig, next, squad).expect("the squad is at home");
    assert!(!oob(&rig).units[&squad].lost_leader);
}

/// `leader_exposure` scales the risk of a leader whose unit lost some of its people, and a unit wiped
/// out loses its leader whatever it says.
#[test]
fn the_leaders_risk_is_a_setting_but_a_unit_wiped_out_always_loses_its_leader() {
    let deaths_at = |exposure: f32, killed: f32| {
        let mut rig = squad_rig();
        let config = CommandConfig {
            leader_exposure: exposure,
            ..CommandConfig::default()
        };
        rig.app
            .world
            .insert_resource(CommandConfigHandle::new(std::sync::Arc::new(config)));
        let leader = mint(&mut rig.app, PLAYER, SEASONED);
        let squad = rig.squad;
        assign(&mut rig, leader, squad).unwrap();
        let fought = battle(&rig, squad, None, false, killed);
        fight(&mut rig, fought);
        events(&rig, CommandEventKind::LeaderDied).len()
    };
    let no_risk = 0.0;
    let certain = FIELDED;
    let one_killed = 1.0;
    assert_eq!(deaths_at(no_risk, one_killed), 0);
    assert_eq!(deaths_at(certain, one_killed), 1);
    assert_eq!(deaths_at(no_risk, FIELDED), 1);
}

#[test]
fn a_unit_with_no_leader_over_it_fights_at_exactly_nothing_extra() {
    let rig = rig();
    assert_eq!(lead_of(&rig, rig.squad), 0.0);
    let config = CommandConfig::builtin();
    let view = view_of_world(&rig.app.world, &config).unwrap();
    assert!(view.leads().0.is_empty());
}

#[test]
fn help_from_headquarters_is_whole_in_range_fading_past_it_and_gone_at_twice() {
    let mut rig = rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let guard = rig.guard;
    assign(&mut rig, leader, guard).unwrap();
    let config = CommandConfig::builtin();
    let range = view_of_world(&rig.app.world, &config)
        .unwrap()
        .range_of(guard, registry(&rig).get(leader));
    let at = rig.at;
    let helped = |rig: &mut Rig, hexes: u32| {
        rig.app
            .world
            .resource_mut::<OrderOfBattle>()
            .units
            .get_mut(&guard)
            .unwrap()
            .headquarters
            .as_mut()
            .unwrap()
            .tile = UVec2::new(at.x, at.y + hexes);
        lead_of(rig, rig.squad)
    };
    let whole = helped(&mut rig, range);
    assert!(whole > 0.0);
    assert_eq!(helped(&mut rig, 0), whole);
    let half = helped(&mut rig, range + range / 2);
    assert!(half > 0.0 && half < whole, "{half} {whole}");
    assert_eq!(helped(&mut rig, range * 2), 0.0);
}

#[test]
fn a_headquarters_states_the_reach_of_every_leader_above_it_and_the_top_one_states_none() {
    let mut rig = squad_rig();
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .learned
        .insert(PLAYER, TWO_HEADQUARTERS_LEVEL);
    sync_order_of_battle_world(&mut rig.app.world);
    set_soldiers(&mut rig.app.world, rig.home_entity, HOME_WORKERS as u32);
    let guard = rig.guard;
    let middle = oob(&rig)
        .units
        .values()
        .find(|unit| unit.parent == Some(guard))
        .map(|unit| unit.id)
        .expect("the headquarters under the guard");
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    assign(&mut rig, leader, guard).unwrap();
    let config = CommandConfig::builtin();
    let range = view_of_world(&rig.app.world, &config)
        .unwrap()
        .range_of(guard, registry(&rig).get(leader));
    let at = rig.at;
    let stated = |rig: &mut Rig, hexes: u32| -> Vec<(u64, u64, f32, String)> {
        rig.app
            .world
            .resource_mut::<OrderOfBattle>()
            .units
            .get_mut(&guard)
            .unwrap()
            .headquarters
            .as_mut()
            .unwrap()
            .tile = UVec2::new(at.x, at.y + hexes);
        let frame = frame_for(&mut rig.app, PLAYER);
        let rows = |id: UnitId| {
            &frame
                .army
                .iter()
                .find(|unit| unit.id == id.0)
                .expect("the unit's row")
                .helpers
        };
        assert!(rows(guard).is_empty(), "nobody is above the guard");
        rows(middle)
            .iter()
            .map(|row| (row.unit, row.leader_id, row.percent, row.reach.clone()))
            .collect()
    };
    let row = |reach: &str| vec![(guard.0, leader.0, 0.0, reach.to_string())];
    assert_eq!(stated(&mut rig, 0), row("in"));
    assert_eq!(stated(&mut rig, range + range / 2), row("fading"));
    assert_eq!(stated(&mut rig, range * 2), row("out"));
}

#[test]
fn headquarters_people_are_asked_of_the_levy_row_and_are_never_soldiers() {
    let mut rig = rig();
    let warrior_row = |rig: &Rig| {
        rig.app
            .world
            .get::<LaborAllocation>(rig.home_entity)
            .unwrap()
            .assignments
            .iter()
            .find(|row| row.target == LaborTarget::Warrior)
            .map(|row| (row.workers, row.max_workers))
            .expect("the levy row")
    };
    // The tribe pass asks the levy for the headquarters on top of the Squad.
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS);
    run_turn(&mut rig.app);
    assert_eq!(warrior_row(&rig).1, Some(SOLDIERS + HQ_PEOPLE));
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    let row = warrior_row(&rig).0;
    assert_eq!(oob(&rig).soldier_row(rig.home, row), SOLDIERS);
    let standing = Standing::of_world(&rig.app.world);
    assert_eq!(
        standing.headquarters_people(oob(&rig), rig.guard),
        HQ_PEOPLE
    );
    let squads = oob(&rig).squad_actuals(&std::collections::BTreeMap::from([(rig.home, row)]));
    assert_eq!(squads[&rig.squad], SOLDIERS);
}

/// A new Squad on a levy with nobody to spare takes soldiers from its sisters, never the
/// headquarters' people, so the help from above goes on.
#[test]
fn a_short_levy_staffs_the_headquarters_before_the_squads() {
    let mut rig = rig();
    let (guard, squad, home) = (rig.guard, rig.squad, rig.home);
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    assign(&mut rig, leader, guard).unwrap();
    let config = CommandConfig::builtin();
    let help = |rig: &Rig| {
        view_of_world(&rig.app.world, &config)
            .expect("a view")
            .lead_of(squad)
            .both
    };
    let staffed = help(&rig);
    assert!(staffed > 0.0);

    let added = apply_unit_new(&mut rig.app.world, PLAYER, guard.0).expect("a new Squad");
    let added = added.unit;
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&added)
        .expect("the new Squad")
        .warriors = SOLDIERS;
    let row = SOLDIERS + HQ_PEOPLE;
    let rows = std::collections::BTreeMap::from([(home, row)]);
    let tree = oob(&rig);
    assert_eq!(tree.want_at(home), SOLDIERS * 2, "the levy is short");
    assert_eq!(tree.headquarters_people(guard, &rows), HQ_PEOPLE);
    assert_eq!(tree.soldier_row(home, row), SOLDIERS);
    assert_eq!(help(&rig), staffed);
    // The rows on screen say so too: the levy is counted once, and the new Squad stands empty.
    let frame = frame_for(&mut rig.app, PLAYER);
    let row_of = |id: UnitId| frame.army.iter().find(|unit| unit.id == id.0).unwrap();
    assert_eq!(row_of(squad).warriors, SOLDIERS);
    assert_eq!(row_of(added).warriors, 0);
    assert_eq!(row_of(guard).warriors, SOLDIERS);
    assert_eq!(row_of(guard).hq_people, HQ_PEOPLE);
    assert_eq!(row_of(guard).hq_units, 1);
    // Fewer than it wants: the headquarters still comes first.
    let one = std::collections::BTreeMap::from([(home, 1)]);
    assert_eq!(oob(&rig).headquarters_people(guard, &one), 1);
    assert_eq!(oob(&rig).soldier_row(home, 1), 0);
}

#[test]
fn a_headquarters_walks_to_each_kind_of_goal_and_follows_it() {
    let mut rig = rig();
    let (guard, squad, kin) = (rig.guard, rig.squad, rig.kin);
    let hq = |rig: &Rig| oob(rig).units[&guard].headquarters.clone().unwrap();
    let walk = |rig: &mut Rig| {
        for _ in 0..(FAR * 3) {
            walk_headquarters(&mut rig.app.world);
        }
    };
    assert_eq!(hq(&rig).tile, rig.at);

    let hex = UVec2::new(rig.at.x + 2, rig.at.y);
    apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        guard.0,
        HeadquartersOrder::At(hex),
    )
    .expect("a hex");
    walk_headquarters(&mut rig.app.world);
    assert_ne!(hq(&rig).tile, rig.at, "it moves by itself");
    assert_ne!(hq(&rig).tile, hex, "one turn's walk at a time");
    walk(&mut rig);
    assert_eq!(hq(&rig).tile, hex);

    apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        guard.0,
        HeadquartersOrder::Band(kin),
    )
    .expect("a member band");
    walk(&mut rig);
    let kin_entity = band_entity(&mut rig.app, kin);
    assert_eq!(hq(&rig).tile, UVec2::new(rig.at.x + KIN_DISTANCE, rig.at.y));
    let moved = UVec2::new(rig.at.x, rig.at.y + 2);
    move_band(&mut rig.app, kin_entity, moved);
    walk(&mut rig);
    assert_eq!(hq(&rig).tile, moved, "the camp goal follows the camp");

    apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        guard.0,
        HeadquartersOrder::With(squad),
    )
    .expect("a squad under it");
    assert_eq!(hq(&rig).goal, HeadquartersGoal::With(squad));
    walk(&mut rig);
    assert_eq!(hq(&rig).tile, rig.at, "the squad stands at home");

    assert!(apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        squad.0,
        HeadquartersOrder::At(hex)
    )
    .is_err());
    assert!(apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        guard.0,
        HeadquartersOrder::With(guard)
    )
    .is_err());
}

/// Rings `at` with high mountain that nobody on foot may cross, and lifts the fog.
fn seal_off(rig: &mut Rig, at: UVec2) {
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
        .replace(Arc::new(movement));
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let ring: Vec<Entity> = {
        let registry = rig.app.world.resource::<TileRegistry>();
        (0..core_sim::grid_utils::HEX_DIRECTION_COUNT)
            .filter_map(|side| {
                core_sim::grid_utils::hex_neighbor(
                    at.x,
                    at.y,
                    side,
                    registry.width,
                    registry.height,
                    true,
                )
            })
            .filter_map(|(x, y)| registry.index(x, y))
            .collect()
    };
    for entity in ring {
        rig.app.world.get_mut::<Tile>(entity).unwrap().terrain =
            sim_runtime::TerrainType::AlpineMountain;
    }
}

/// **A headquarters whose way closes turns for its home camp, its people are told once, and the same
/// hex is then refused as an order and answered as out of reach.**
#[test]
fn a_headquarters_with_no_way_turns_back_and_the_hex_is_then_refused() {
    let mut rig = rig();
    let guard = rig.guard;
    let hex = UVec2::new(rig.at.x, rig.at.y + FAR);
    let order = |rig: &mut Rig| {
        apply_unit_headquarters(
            &mut rig.app.world,
            PLAYER,
            guard.0,
            HeadquartersOrder::At(hex),
        )
    };
    let hq = |rig: &Rig| oob(rig).units[&guard].headquarters.clone().unwrap();
    order(&mut rig).expect("the way is open");
    walk_headquarters(&mut rig.app.world);
    assert_ne!(hq(&rig).tile, rig.at, "it set out");

    seal_off(&mut rig, hex);
    for _ in 0..(FAR * 3) {
        walk_headquarters(&mut rig.app.world);
    }
    assert_eq!(hq(&rig).tile, rig.at, "it is back in its home camp");
    assert_eq!(hq(&rig).goal, HeadquartersGoal::Camp(rig.home));
    let said = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.label.contains(core_sim::movement::NO_WAY_THROUGH))
        .count();
    assert_eq!(said, 1);

    let refusal = order(&mut rig).expect_err("its people know there is no way");
    assert!(format!("{refusal:?}").contains(core_sim::movement::NO_WAY_THROUGH));
    assert_eq!(hq(&rig).goal, HeadquartersGoal::Camp(rig.home));

    let query = QueryPayload::CommandRange(CommandRangeQuery {
        faction_id: PLAYER.0,
        unit_id: guard.0,
        leader_id: 0,
        x: hex.x,
        y: hex.y,
    });
    match answer_forecast_query(&mut rig.app.world, &query) {
        QueryReply::CommandRange(reply) => assert!(reply.no_way),
        other => panic!("{other:?}"),
    }
}

#[test]
fn an_unguarded_headquarters_is_overrun_and_a_guarded_one_holds_until_its_guard_falls() {
    let mut rig = rig();
    let guard = rig.guard;
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    assign(&mut rig, leader, guard).unwrap();
    let out = UVec2::new(rig.at.x, rig.at.y + FAR);
    let home = rig.home;
    let rival = rival_band(&mut rig, out);
    let entity = band_entity(&mut rig.app, rival);
    rig.app
        .world
        .get_mut::<LaborAllocation>(entity)
        .unwrap()
        .militia = 4;
    let party = apply_war_party(&mut rig.app.world, RIVAL, rival.0, 3, home.0, 0, Some(20))
        .expect("the rival's party")
        .unit;
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);

    // Beside the home camp: in the camp of its people, so it holds.
    move_party(&mut rig.app, party, UVec2::new(rig.at.x, rig.at.y + 1));
    overrun_headquarters(&mut rig.app.world, &[]);
    assert!(events(&rig, CommandEventKind::HeadquartersOverrun).is_empty());

    // The camp taken: it falls, to both peoples' feeds.
    let taken = FallenGuard {
        faction: PLAYER,
        tile: rig.at,
        enemy: RIVAL,
        camp_taken: true,
    };
    let people_before = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home_entity)
        .unwrap()
        .working;
    overrun_headquarters(&mut rig.app.world, &[taken]);
    let told = details(&rig, CommandEventKind::HeadquartersOverrun);
    assert_eq!(told.len(), 2);
    assert!(told.iter().any(|line| line.starts_with("side=owner ")));
    assert!(told.iter().any(|line| line.starts_with("side=attacker ")));
    assert!(registry(&rig).get(leader).is_none(), "its leader dies");
    let cohort = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home_entity)
        .unwrap();
    assert!(cohort.working < people_before, "its people die");
    let held = oob(&rig).units[&guard].headquarters.clone().unwrap();
    assert_eq!(held.goal, HeadquartersGoal::Camp(rig.home));

    // Out in the open, unguarded, the enemy beside it.
    let mut rig = self::rig();
    let guard = rig.guard;
    let out = UVec2::new(rig.at.x, rig.at.y + FAR);
    let home = rig.home;
    let rival = rival_band(&mut rig, out);
    let entity = band_entity(&mut rig.app, rival);
    rig.app
        .world
        .get_mut::<LaborAllocation>(entity)
        .unwrap()
        .militia = 4;
    let party = apply_war_party(&mut rig.app.world, RIVAL, rival.0, 3, home.0, 0, Some(20))
        .expect("the rival's party")
        .unit;
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    let open = UVec2::new(rig.at.x + 3, rig.at.y + 3);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&guard)
        .unwrap()
        .headquarters
        .as_mut()
        .unwrap()
        .tile = open;
    move_party(&mut rig.app, party, UVec2::new(open.x, open.y + 1));
    overrun_headquarters(&mut rig.app.world, &[]);
    assert_eq!(events(&rig, CommandEventKind::HeadquartersOverrun).len(), 2);
}

/// The people a second enemy of an overrun headquarters fights for.
const OTHER_RIVAL: FactionId = FactionId(8);

/// Two enemy parties of two peoples set down `first` and `second` hexes south of an unguarded
/// headquarters in the open, and the sweep run. `swapped` hands each party the other's unit, so the
/// one the world holds first carries the higher unit id. Returns the two peoples (the lower unit
/// id's first) and who the overrun is credited to.
fn credited_overrun(first: u32, second: u32, swapped: bool) -> (Vec<FactionId>, FactionId) {
    let mut rig = rig();
    let guard = rig.guard;
    let out = UVec2::new(rig.at.x, rig.at.y + FAR);
    let home = rig.home;
    let rival = rival_band(&mut rig, out);
    let entity = band_entity(&mut rig.app, rival);
    rig.app
        .world
        .get_mut::<LaborAllocation>(entity)
        .unwrap()
        .militia = 4;
    let parties: Vec<UnitId> = (0..2)
        .map(|_| {
            apply_war_party(&mut rig.app.world, RIVAL, rival.0, 2, home.0, 0, Some(20))
                .expect("a rival party")
                .unit
        })
        .collect();
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    let open = UVec2::new(rig.at.x + 3, rig.at.y + 3);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&guard)
        .unwrap()
        .headquarters
        .as_mut()
        .unwrap()
        .tile = open;
    {
        let mut query = rig
            .app
            .world
            .query::<(&mut core_sim::Expedition, &mut PopulationCohort)>();
        for (mut expedition, mut cohort) in query.iter_mut(&mut rig.app.world) {
            let core_sim::ExpeditionMission::Attack { unit, .. } = &mut expedition.mission else {
                continue;
            };
            let spawned_first = *unit == parties[0];
            cohort.faction = if spawned_first { RIVAL } else { OTHER_RIVAL };
            if swapped {
                *unit = parties[usize::from(spawned_first)];
            }
        }
    }
    let mut peoples = vec![RIVAL, OTHER_RIVAL];
    if swapped {
        peoples.reverse();
    }
    for (unit, south) in [(parties[0], first), (parties[1], second)] {
        move_party(&mut rig.app, unit, UVec2::new(open.x, open.y + south));
    }
    overrun_headquarters(&mut rig.app.world, &[]);
    let credited = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.kind == CommandEventKind::HeadquartersOverrun)
        .find(|entry| {
            entry
                .detail
                .as_deref()
                .is_some_and(|detail| detail.starts_with("side=attacker "))
        })
        .expect("the attacker is told")
        .faction;
    (peoples, credited)
}

#[test]
fn an_overrun_is_credited_to_the_nearest_enemy_then_the_lowest_unit_id() {
    for swapped in [false, true] {
        // Level: the lower unit id, whichever the world holds first.
        let (peoples, credited) = credited_overrun(1, 1, swapped);
        assert_eq!(credited, peoples[0], "swapped {swapped}");
        // One nearer: it is credited over the lower id.
        let (peoples, credited) = credited_overrun(1, 0, swapped);
        assert_eq!(credited, peoples[1], "swapped {swapped}");
    }
}

#[test]
fn a_squad_on_its_hex_guards_a_headquarters_until_it_breaks() {
    let mut rig = rig();
    let (guard, squad, home) = (rig.guard, rig.squad, rig.home);
    let out = UVec2::new(rig.at.x, rig.at.y + FAR);
    let rival = rival_band(&mut rig, out);
    let entity = band_entity(&mut rig.app, rival);
    rig.app
        .world
        .get_mut::<LaborAllocation>(entity)
        .unwrap()
        .militia = 4;
    let party = apply_war_party(&mut rig.app.world, RIVAL, rival.0, 3, home.0, 0, Some(20))
        .expect("the rival's party")
        .unit;
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    core_sim::army::march::apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        squad.0,
        rival.0,
        None,
        None,
    )
    .expect("the Squad marches");

    // Out in the open with the Squad on its hex and the enemy beside it: guarded.
    let open = UVec2::new(rig.at.x + 3, rig.at.y + 3);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&guard)
        .unwrap()
        .headquarters
        .as_mut()
        .unwrap()
        .tile = open;
    move_party(&mut rig.app, squad, open);
    move_party(&mut rig.app, party, UVec2::new(open.x, open.y + 1));
    overrun_headquarters(&mut rig.app.world, &[]);
    assert!(events(&rig, CommandEventKind::HeadquartersOverrun).is_empty());

    // The Squad breaks there: the headquarters falls with it.
    let broke = FallenGuard {
        faction: PLAYER,
        tile: open,
        enemy: RIVAL,
        camp_taken: false,
    };
    overrun_headquarters(&mut rig.app.world, &[broke]);
    assert_eq!(events(&rig, CommandEventKind::HeadquartersOverrun).len(), 2);
}

#[test]
fn the_query_answers_what_the_battle_applies() {
    let mut rig = rig();
    // Unseen ground costs more, so the walk is timed over ground its people see.
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let (guard, squad) = (rig.guard, rig.squad);
    assign(&mut rig, leader, guard).unwrap();
    let at = rig.at;
    let ask = |rig: &mut Rig, x: u32, y: u32| {
        let query = QueryPayload::CommandRange(CommandRangeQuery {
            faction_id: PLAYER.0,
            unit_id: guard.0,
            leader_id: 0,
            x,
            y,
        });
        match answer_forecast_query(&mut rig.app.world, &query) {
            QueryReply::CommandRange(reply) => reply,
            other => panic!("{other:?}"),
        }
    };
    let here = ask(&mut rig, at.x, at.y);
    assert_eq!(here.units_in, vec![squad.0]);
    assert!(here.full.contains(&(at.x, at.y)));
    let far_hexes = here.range * 2;
    let far = ask(&mut rig, at.x, at.y + far_hexes);
    assert_eq!(far.units_out, vec![squad.0]);
    let pace = rig
        .app
        .world
        .resource::<core_sim::MovementConfigHandle>()
        .get()
        .pace
        .on_foot;
    assert_eq!(here.turns_away, 0);
    assert_eq!(
        far.turns_away,
        (far_hexes * core_sim::travel::TRAVEL_UNITS_PER_HEX).div_ceil(pace)
    );
    assert!(lead_of(&rig, squad) > 0.0);

    // A Squad's answer is what it would fight at with that leader: what it then does fight at.
    let own = mint(&mut rig.app, PLAYER, SEASONED);
    let asked = |rig: &mut Rig, leader: LeaderId| {
        let query = QueryPayload::CommandRange(CommandRangeQuery {
            faction_id: PLAYER.0,
            unit_id: squad.0,
            leader_id: leader.0,
            x: at.x,
            y: at.y,
        });
        match answer_forecast_query(&mut rig.app.world, &query) {
            QueryReply::CommandRange(reply) => reply.help_percent,
            other => panic!("{other:?}"),
        }
    };
    let moved = asked(&mut rig, leader);
    let added = asked(&mut rig, own);
    assign(&mut rig, own, squad).unwrap();
    assert!((added - lead_of(&rig, squad) * 100.0).abs() < 1e-3);
    // The headquarters' own leader brought down to the Squad no longer helps from above.
    assign(&mut rig, leader, squad).unwrap();
    assert!((moved - lead_of(&rig, squad) * 100.0).abs() < 1e-3);
}

fn frame_for(app: &mut App, viewer: FactionId) -> WorldSnapshot {
    app.world.insert_resource(ViewerFaction(viewer));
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

#[test]
fn the_wire_carries_the_viewers_own_leaders_and_headquarters_only() {
    let mut rig = rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let (guard, squad) = (rig.guard, rig.squad);
    assign(&mut rig, leader, guard).unwrap();
    let own = frame_for(&mut rig.app, PLAYER);
    let row = |id: UnitId| -> &UnitState {
        own.army
            .iter()
            .find(|unit| unit.id == id.0)
            .expect("the unit's row")
    };
    let hq = row(guard);
    assert_eq!(hq.leader_id, leader.0);
    assert!(hq.has_headquarters);
    assert_eq!(hq.hq_people, HQ_PEOPLE);
    assert_eq!(hq.command_medium, "Runners");
    assert!(hq.command_range > 0);
    let under = row(squad);
    assert!(under.help_percent > 0.0);
    assert_eq!(under.helpers.len(), 1);
    assert_eq!(under.helpers[0].reach, "in");
    let posted = own
        .leaders
        .iter()
        .find(|state| state.id == leader.0)
        .expect("the leader row");
    assert_eq!(posted.post_id, guard.0);
    assert!(!posted.post_name.is_empty());
    let military = posted
        .experience_by_kind
        .iter()
        .find(|row| row.specialty == LeaderSpecialty::Military.token())
        .expect("the military experience row");
    assert_eq!(f64::from(military.points), SEASONED);
    let other = frame_for(&mut rig.app, RIVAL);
    assert!(other.army.iter().all(|unit| unit.id != guard.0));
    assert!(other.leaders.iter().all(|state| state.id != leader.0));
}

/// The home band's military figures as `viewer` receives them on the encoded frame.
fn military_figures(rig: &mut Rig, viewer: FactionId) -> Option<(f32, f32)> {
    let home = rig.home.0;
    frame_for(&mut rig.app, viewer)
        .populations
        .iter()
        .find(|row| row.band_id == home)
        .and_then(|row| {
            row.leader_banks
                .iter()
                .find(|bank| bank.specialty == LeaderSpecialty::Military.token())
                .map(|bank| (bank.practice, bank.threshold))
        })
}

fn militia_fight(rig: &mut Rig) {
    let mut fought = battle(rig, rig.squad, Some(BattleOutcome::CampHeld), false, 0.0);
    fought.groups = vec![group(GroupKind::Militia, None, false)];
    fought.defenders.clear();
    fight(rig, fought);
}

#[test]
fn the_wire_carries_the_military_bank_and_the_next_price_to_its_own_people_only() {
    let mut rig = squad_rig();
    let config = rig.app.world.resource::<LeadershipConfigHandle>().get();
    let won = CommandConfig::builtin().military_points_won;
    let first_price = leader_threshold(&config, 0);
    assert!(won < first_price, "one militia fight earns no leader yet");

    assert_eq!(
        military_figures(&mut rig, PLAYER),
        Some((0.0, first_price as f32))
    );

    militia_fight(&mut rig);
    assert_eq!(
        military_figures(&mut rig, PLAYER),
        Some((won as f32, first_price as f32))
    );

    // One fight short of the price, so the next one spends the bank to exactly nothing.
    rig.app
        .world
        .get_mut::<BandLeadership>(rig.home_entity)
        .unwrap()
        .banks
        .entry(LeaderSpecialty::Military)
        .or_default()
        .practice = first_price - won;
    militia_fight(&mut rig);
    assert_eq!(
        military_figures(&mut rig, PLAYER),
        Some((0.0, leader_threshold(&config, 1) as f32))
    );

    // Fog off, so another people is sent a row for the band: the redacted one.
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    assert_eq!(
        military_figures(&mut rig, RIVAL),
        None,
        "a foreign row has no banks"
    );
}

#[test]
fn a_rollback_and_a_save_keep_posts_banks_and_headquarters() {
    let mut rig = rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let guard = rig.guard;
    assign(&mut rig, leader, guard).unwrap();
    rig.app
        .world
        .resource_mut::<LeaderRegistry>()
        .add_deeds(leader, Deeds::commanding(SEASONED));
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.squad)
        .unwrap()
        .deeds = Deeds::fought(SEASONED, true);
    let fought = battle(&rig, rig.squad, None, false, 0.0);
    rig.app
        .world
        .resource_mut::<Battles>()
        .by_id
        .insert(fought.id, fought);
    let tree = oob(&rig).clone();
    let held = registry(&rig).clone();
    let checkpoint = capture_sim_state(&rig.app.world);
    let (_, payload) =
        decode_save(&encode_save(&rig.app.world).expect("the world saves")).expect("it decodes");
    assert_eq!(payload.sim.leaders, held);

    rig.app.world.resource_mut::<LeaderRegistry>().die(leader);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&guard)
        .unwrap()
        .headquarters = None;
    restore_sim_state(&mut rig.app.world, &checkpoint);
    assert_eq!(oob(&rig), &tree);
    assert_eq!(registry(&rig), &held);
}

#[test]
fn a_posted_leader_learns_from_the_battle_and_the_headquarters_a_level_less() {
    let mut rig = rig();
    let at_squad = mint(&mut rig.app, PLAYER, SEASONED);
    let at_headquarters = mint(&mut rig.app, PLAYER, SEASONED);
    let (guard, squad) = (rig.guard, rig.squad);
    assign(&mut rig, at_squad, squad).unwrap();
    assign(&mut rig, at_headquarters, guard).unwrap();
    let fought = battle(&rig, squad, Some(BattleOutcome::CampHeld), false, 0.0);
    fight(&mut rig, fought);
    let config = CommandConfig::builtin();
    let military = |rig: &Rig, id: LeaderId| {
        registry(rig)
            .get(id)
            .unwrap()
            .experience_in(LeaderSpecialty::Military)
    };
    let points = config.military_points_won;
    assert_eq!(military(&rig, at_squad), SEASONED + points);
    let above = SEASONED + points * f64::from(config.level_share);
    assert!((military(&rig, at_headquarters) - above).abs() < f64::EPSILON * above);
    // The Squad's leader defended; the headquarters' commanded.
    let deeds = |id| registry(&rig).get(id).unwrap().deeds;
    assert_eq!(deeds(at_squad), Deeds::fought(points, true));
    assert_eq!(
        deeds(at_headquarters),
        Deeds::commanding(points * f64::from(config.level_share))
    );
}

#[test]
fn a_raised_leader_takes_after_the_unit_and_the_unit_keeps_the_rest() {
    let mut rig = squad_rig();
    let leadership = rig.app.world.resource::<LeadershipConfigHandle>().get();
    let price = leader_threshold(&leadership, 0);
    let won = CommandConfig::builtin().military_points_won;
    let squad = rig.squad;
    {
        let mut tree = rig.app.world.resource_mut::<OrderOfBattle>();
        let unit = tree.units.get_mut(&squad).unwrap();
        unit.military_points = price - 1.0;
        unit.deeds = Deeds::fought(price - 1.0, false);
    }
    let fought = battle(&rig, squad, Some(BattleOutcome::CampHeld), false, 0.0);
    fight(&mut rig, fought);
    let held = price - 1.0 + won;
    let raised = registry(&rig)
        .iter()
        .find(|leader| leader.home == LeaderHome::Unit(squad))
        .expect("the bank raised a leader")
        .deeds;
    let kept = oob(&rig).units[&squad].deeds;
    let near = |a: f64, b: f64| (a - b).abs() < 1e-9;
    assert!(near(raised.attacked, (price - 1.0) * price / held));
    assert!(near(raised.defended, won * price / held));
    assert!(near(raised.attacked + kept.attacked, price - 1.0));
    assert!(near(raised.defended + kept.defended, won));
}

/// A command config with `change` made to the shipped one.
fn command_config(change: impl FnOnce(&mut serde_json::Value)) -> Arc<CommandConfig> {
    let mut json: serde_json::Value =
        serde_json::from_str(core_sim::command_config::BUILTIN_COMMAND_CONFIG).unwrap();
    change(&mut json);
    Arc::new(CommandConfig::from_json_str(&json.to_string()).expect("a legal config"))
}

#[test]
fn a_statistic_added_by_config_alone_reaches_the_battle_the_range_the_limit_and_the_wire() {
    let mut rig = rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let guard = rig.guard;
    assign(&mut rig, leader, guard).unwrap();
    rig.app.world.resource_mut::<LeaderRegistry>().add_deeds(
        leader,
        Deeds {
            attacked: 10.0,
            defended: 10.0,
            commanded: 10.0,
        },
    );
    let zeal = command_config(|json| {
        json["statistics"]["zeal"] = serde_json::json!({
            "name": "Zeal",
            "description": "A made-up one.",
            "grows_from": { "attacked": 1.0, "defended": 1.0, "commanded": 1.0 },
            "gives": {
                "attacking": 0.01, "defending": 0.02, "hold": 0.01,
                "range_hexes": 0.1, "units": 0.1
            }
        });
    });
    let shipped = CommandConfig::builtin();
    let read = |app: &App, config: &CommandConfig| {
        let view = view_of_world(&app.world, config).expect("a view");
        let held = view.registry.get(leader).expect("the leader");
        let squad = view.oob.soldier_units_under(guard)[0];
        (
            view.lead_of(squad),
            view.range_of(guard, Some(held)),
            view.headquarters_limit(guard, Some(held)),
        )
    };
    let (before, range, limit) = read(&rig.app, &shipped);
    let (after, wider, more) = read(&rig.app, &zeal);
    // A value of 30, sent one level down.
    let down = 30.0 * shipped.level_share;
    assert!((after.attacking - before.attacking - 0.01 * down).abs() < 1e-5);
    assert!((after.defending - before.defending - 0.02 * down).abs() < 1e-5);
    assert!((after.hold - before.hold - 0.01 * down).abs() < 1e-5);
    assert_eq!(wider, range + 3);
    assert_eq!(more, limit + 3);

    rig.app
        .world
        .insert_resource(CommandConfigHandle::new(zeal.clone()));
    let frame = frame_for(&mut rig.app, PLAYER);
    let ids: Vec<&str> = frame
        .leader_statistics
        .iter()
        .map(|statistic| statistic.id.as_str())
        .collect();
    assert_eq!(ids, ["command", "daring", "steadiness", "zeal"]);
    let row = frame.leaders.iter().find(|row| row.id == leader.0).unwrap();
    let fill = |id: &str| row.statistics.iter().find(|s| s.id == id).unwrap().fill;
    assert_eq!(fill("zeal"), 30.0 / 50.0);
    assert_eq!(fill("daring"), 10.0 / 50.0);
    assert_eq!(row.army.range_hexes, 3);
    assert_eq!(row.army.units, 3);
    assert!((row.army.attacking - (10.0 * 0.004 + 30.0 * 0.01)).abs() < 1e-6);
    let hq = frame.army.iter().find(|unit| unit.id == guard.0).unwrap();
    assert_eq!((hq.hq_units, hq.hq_units_limit), (1, more));
}

#[test]
fn a_leaders_statistics_travel_down_as_their_help_does() {
    let mut rig = rig();
    let at_squad = mint(&mut rig.app, PLAYER, SEASONED);
    let at_headquarters = mint(&mut rig.app, PLAYER, SEASONED);
    let (guard, squad) = (rig.guard, rig.squad);
    assign(&mut rig, at_squad, squad).unwrap();
    assign(&mut rig, at_headquarters, guard).unwrap();
    let deeds = Deeds {
        attacked: 10.0,
        defended: 20.0,
        commanded: 0.0,
    };
    for leader in [at_squad, at_headquarters] {
        rig.app
            .world
            .resource_mut::<LeaderRegistry>()
            .add_deeds(leader, deeds);
    }
    let config = CommandConfig::builtin();
    let gifts = config.gifts(&deeds);
    let help = (SEASONED * config.help_per_experience) as f32;
    let view = view_of_world(&rig.app.world, &config).expect("a view");
    let helpers = view.helpers_of(squad);
    assert_eq!(helpers.len(), 2);
    for helper in helpers {
        // What the help was multiplied by on the way: home, level and reach.
        let carried = helper.lead.both / help;
        assert!(carried > 0.0);
        assert!((helper.lead.attacking - gifts.attacking as f32 * carried).abs() < 1e-6);
        assert!((helper.lead.defending - gifts.defending as f32 * carried).abs() < 1e-6);
        assert!((helper.lead.hold - gifts.hold as f32 * carried).abs() < 1e-6);
    }
    assert!(view.hold_of(guard) > 0.0, "a container reads its Squads'");
}

/// Units under the guard, each with a headquarters over one Squad of a soldier.
const BRANCHES: u64 = 6;
/// Ids past anything the tree mints.
const MADE_UP_UNITS: u64 = 500;

#[test]
fn past_the_units_it_handles_a_headquarters_sends_less_all_the_way_down() {
    let mut rig = rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let (guard, first) = (rig.guard, rig.squad);
    assign(&mut rig, leader, guard).unwrap();
    // The guard over six units (and an empty seventh), each over its own Squad.
    let squads = {
        let mut tree = rig.app.world.resource_mut::<OrderOfBattle>();
        let soldier = tree.units[&first].clone();
        let container = tree.units[&guard].clone();
        tree.units.remove(&first);
        let mut squads = Vec::new();
        for branch in 0..=BRANCHES {
            let above = UnitId(MADE_UP_UNITS + branch * 2);
            let below = UnitId(MADE_UP_UNITS + branch * 2 + 1);
            let mut middle = container.clone();
            middle.id = above;
            middle.kind = UnitKind::Unit;
            middle.parent = Some(guard);
            middle.level = 1;
            middle.tribe = None;
            let mut squad = soldier.clone();
            squad.id = below;
            squad.parent = Some(above);
            squad.warriors = u32::from(branch < BRANCHES);
            tree.units.insert(above, middle);
            tree.units.insert(below, squad);
            squads.push(below);
        }
        tree.units.get_mut(&guard).unwrap().level = 2;
        squads
    };
    let config = CommandConfig::builtin();
    let people = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .headquarters_want_at(rig.home);
    set_soldiers(
        &mut rig.app.world,
        rig.home_entity,
        BRANCHES as u32 + people,
    );
    let own = help_of(&config, SEASONED, 0.0, false, 2, 1.0);
    let read = |app: &App| {
        let view = view_of_world(&app.world, &config).expect("a view");
        (
            view.headquarters_load(guard),
            view.headquarters_limit(guard, view.leader_of(guard)),
            view.lead_of(squads[0]).both,
        )
    };
    let (load, limit, got) = read(&rig.app);
    assert_eq!((load, limit), (6, 4), "the empty branch is not counted");
    assert!((got - own * 5.0 / 6.0).abs() < 1e-6, "{got} of {own}");
    // A better commander handles all six.
    rig.app
        .world
        .resource_mut::<LeaderRegistry>()
        .add_deeds(leader, Deeds::commanding(40.0));
    let (_, limit, got) = read(&rig.app);
    assert_eq!(limit, 6);
    assert!((got - own).abs() < 1e-6);
}

#[test]
fn a_headquarters_outside_its_camps_is_sighted_and_can_be_sent_at() {
    let mut rig = rig();
    let guard = rig.guard;
    let out = UVec2::new(rig.at.x, rig.at.y + FAR);
    let rival = rival_band(&mut rig, out);
    let entity = band_entity(&mut rig.app, rival);
    rig.app
        .world
        .get_mut::<LaborAllocation>(entity)
        .unwrap()
        .militia = 4;
    // The headquarters stands beside the rival's camp, well away from its own.
    let beside = UVec2::new(out.x, out.y - 1);
    {
        let mut tree = rig.app.world.resource_mut::<OrderOfBattle>();
        let held = tree
            .units
            .get_mut(&guard)
            .unwrap()
            .headquarters
            .as_mut()
            .unwrap();
        held.tile = beside;
        held.goal = HeadquartersGoal::Hex(beside);
    }
    // A turn for the rival's sight to settle, then the sweep with the row staffed.
    run_turn(&mut rig.app);
    set_soldiers(&mut rig.app.world, rig.home_entity, SOLDIERS + HQ_PEOPLE);
    // The rival is a people the sweep looks for.
    rig.app
        .world
        .insert_resource(core_sim::FactionRegistry::with_ai_factions(RIVAL.0));
    rig.app
        .world
        .run_system_once(core_sim::army::sighting::advance_sightings);
    let key = core_sim::army::sighting::hq_key(guard);
    let seen = rig
        .app
        .world
        .resource::<core_sim::army::sighting::SightedArmies>()
        .get(RIVAL, key)
        .cloned()
        .expect("the rival sees the headquarters");
    assert_eq!(seen.kind.as_str(), "headquarters");
    assert_eq!(seen.tile, beside);
}

#[test]
fn a_units_leader_dying_of_old_age_leaves_the_post_empty_and_shakes_nobody() {
    let mut rig = squad_rig();
    let leader = mint(&mut rig.app, PLAYER, SEASONED);
    let squad = rig.squad;
    assign(&mut rig, leader, squad).unwrap();
    // A battle is being fought when the day comes.
    let fought = battle(&rig, squad, None, false, 0.0);
    rig.app
        .world
        .resource_mut::<Battles>()
        .by_id
        .insert(fought.id, fought);
    let now = rig.app.world.resource::<SimulationTick>().0;
    // Long old, and certain to die of it.
    let handle = rig.app.world.resource::<LeadershipConfigHandle>().get();
    rig.app
        .world
        .insert_resource(LeadershipConfigHandle::new(std::sync::Arc::new(
            core_sim::LeadershipConfig {
                leader_death_young: 0.0,
                leader_death_middle: 0.0,
                leader_death_old: 1.0,
                ..(*handle).clone()
            },
        )));
    rig.app
        .world
        .resource_mut::<LeaderRegistry>()
        .set_stages(leader, now, None, Some(-1));
    rig.app.world.resource_mut::<SimulationTick>().0 = now + 1;
    rig.app.world.run_system_once(advance_leadership);

    assert!(registry(&rig).get(leader).is_none());
    assert!(oob(&rig).units[&squad].lost_leader);
    assert!(rig.app.world.resource::<Battles>().by_id[&BattleId(BATTLE)]
        .shaken
        .is_empty());
    assert_eq!(lead_of(&rig, squad), 0.0);
    let died = details(&rig, CommandEventKind::LeaderDied);
    assert_eq!(died.len(), 1);
    assert!(
        died[0].contains("cause=age") && died[0].ends_with(&format!("post=unit unit={}", squad.0)),
        "{died:?}"
    );
    let labels = events(&rig, CommandEventKind::LeaderDied);
    assert!(labels[0].contains(", who led "), "{labels:?}");
    check_leader_agreement(&mut rig.app.world).expect("the posts agree");
}

/// A camp battle at `camp` against which `unit` of the player's marches, opened this turn.
fn attack_on_camp(rig: &Rig, camp: BandId, unit: UnitId) -> Battle {
    let mut fought = battle(rig, unit, None, false, 0.0);
    fought.site = BattleSite::Camp(camp);
    fought.attacker = Attacker::Unit {
        faction: PLAYER,
        unit,
    };
    fought
}

/// **A hostility names the leader posted to the attacking unit** (#956): its own, else the nearest
/// above it in the order of battle; it cools once that leader is dead and the quiet has passed, the
/// chief living on.
#[test]
fn a_hostility_names_the_attacking_units_own_leader_and_cools_when_that_leader_dies() {
    let mut rig = rig();
    let (squad, guard) = (rig.squad, rig.guard);
    let own = mint(&mut rig.app, PLAYER, SEASONED);
    let above = mint(&mut rig.app, PLAYER, SEASONED);
    assign(&mut rig, own, squad).expect("the Squad's own leader");
    assign(&mut rig, above, guard).expect("the guard's leader");
    let far = UVec2::new(rig.at.x, rig.at.y + FAR);
    let rival = rival_band(&mut rig, far);
    let fought = attack_on_camp(&rig, rival, squad);
    rig.app
        .world
        .resource_mut::<Battles>()
        .by_id
        .insert(fought.id, fought);
    core_sim::hostility::open_hostilities_from_battles(&mut rig.app.world);
    let named = |rig: &Rig| {
        rig.app
            .world
            .resource::<core_sim::Hostilities>()
            .get(PLAYER, RIVAL)
            .expect("hostile")
            .war_leader
            .as_ref()
            .map(|leader| leader.id)
    };
    assert_eq!(
        named(&rig),
        Some(own),
        "the unit's own leader, not the guard's"
    );
    rig.app.world.resource_mut::<Battles>().by_id.clear();

    // Their leader dies; the guard's leader (the chief) lives on, and the quiet spell cools it.
    let cool = rig
        .app
        .world
        .resource::<core_sim::DiplomacyConfigHandle>()
        .get()
        .hostility
        .cool_turns;
    for _ in 0..(cool + 2) {
        run_turn(&mut rig.app);
    }
    assert!(
        rig.app
            .world
            .resource::<core_sim::Hostilities>()
            .is_hostile(PLAYER, RIVAL),
        "the named leader still lives"
    );
    rig.app
        .world
        .resource_mut::<LeaderRegistry>()
        .die(own)
        .expect("alive until now");
    for _ in 0..(cool + 2) {
        run_turn(&mut rig.app);
    }
    assert!(
        !rig.app
            .world
            .resource::<core_sim::Hostilities>()
            .is_hostile(PLAYER, RIVAL),
        "the leader who led the attack is dead and the quiet has passed"
    );
}

/// With no leader on the attacking Squad, the nearest unit above it that has one is named.
#[test]
fn a_hostility_names_the_nearest_leader_above_a_squad_with_none() {
    let mut rig = rig();
    let (squad, guard) = (rig.squad, rig.guard);
    let above = mint(&mut rig.app, PLAYER, SEASONED);
    assign(&mut rig, above, guard).expect("the guard's leader");
    let far = UVec2::new(rig.at.x, rig.at.y + FAR);
    let rival = rival_band(&mut rig, far);
    let fought = attack_on_camp(&rig, rival, squad);
    rig.app
        .world
        .resource_mut::<Battles>()
        .by_id
        .insert(fought.id, fought);
    core_sim::hostility::open_hostilities_from_battles(&mut rig.app.world);
    let named = rig
        .app
        .world
        .resource::<core_sim::Hostilities>()
        .get(PLAYER, RIVAL)
        .and_then(|h| h.war_leader.as_ref().map(|l| l.id));
    assert_eq!(named, Some(above));
}
