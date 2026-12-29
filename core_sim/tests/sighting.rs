//! **Sighting is a decision** (`.claude/rules/core_sim/battles.md` -> "Sighting is a decision").
//!
//! A real headless world with two registered peoples: each has a band and a drafted unit sent
//! against the other. The sighted set, its edge-triggered event, the `unit_attack` verb, the chase
//! and the wire are all read through the same seams the server uses.

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::*;
use core_sim::army::headquarters::{apply_unit_headquarters, HeadquartersGoal, HeadquartersOrder};
use core_sim::army::march::{apply_unit_attack, apply_unit_march, apply_war_party, find_party};
use core_sim::army::sighting::{advance_sightings, hq_key, SightedArmies};
use core_sim::army::{sync_order_of_battle_world, MarchPhase, MarchTarget, OrderOfBattle, UnitId};
use core_sim::battle::muster::pack_group;
use core_sim::battle::orders::apply_unit_battle_order;
use core_sim::battle::HqHeads;
use core_sim::battle::{Attacker, BattleSite, Battles, GroupKind, GroupOrder};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, split_band_from_parent, BandEquipment,
    BandId, CommandEventKind, CommandEventLog, EquipmentConfig, Expedition, ExpeditionPhase,
    FactionId, FactionRegistry, LaborAllocation, LaborAssignment, LaborTarget, PopulationCohort,
    ResidentBand, Scalar, SettleConfig, SimulationTick, SnapshotHistory, SourcePriority, Tile,
    TileRegistry, TurnQueue, ViewerFaction, VisibilityLedger,
};
use sim_schema::WorldSnapshot;

mod common;
use common::army_rig::{found_tribe, raise_squad};

const PLAYER: FactionId = FactionId(0);
const RIVAL: FactionId = FactionId(1);
/// Warriors each band stands up, and how many of them each unit takes.
const WARRIORS: u32 = 10;
const DRAFTED: u32 = 8;
/// Working-age people each band is stocked with.
const WORKERS: f32 = 30.0;
/// Workers the rival band is founded with before it is stocked up.
const RIVAL_FOUNDERS: u32 = 5;
/// Tiles east of the camp where a test stages an army that must sit in nobody's sight.
const FAR_TILES: u32 = 14;
/// Hexes between two armies staged apart (past the sight lever's opening of 2 and the contact radius).
const GAP: u32 = 6;
/// The weapon item the band is stocked with.
const CLUB: &str = "spears";
const CLUBS: u32 = 12;
/// A bound on the turns any walk below may take.
const MAX_TURNS: u32 = 60;
/// Bodies on each side of a hand-built camp battle: enough that a turn's rounds do not settle it.
const ASSAULT_BODIES: f32 = 400.0;
/// Turns a test wound takes to heal: longer than any test runs.
const WOUND_TURNS: u32 = 1000;

struct Rig {
    app: App,
    home: Entity,
    home_id: BandId,
    rival: Entity,
    rival_id: BandId,
    /// The player's drafted unit and the rival's.
    mine: UnitId,
    theirs: UnitId,
}

fn find_band(app: &mut App, id: BandId) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query
        .iter(&app.world)
        .find(|(_, band)| **band == id)
        .map(|(entity, _)| entity)
        .expect("the band exists")
}

fn first_band(app: &mut App, faction: FactionId) -> (Entity, BandId) {
    let mut query = app
        .world
        .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>();
    let (entity, id, _) = query
        .iter(&app.world)
        .find(|(_, _, cohort)| cohort.faction == faction)
        .expect("a band of that people");
    (entity, *id)
}

fn tile_at(app: &App, x: u32, y: u32) -> Entity {
    app.world
        .resource::<TileRegistry>()
        .index(x, y)
        .expect("a tile on the map")
}

fn position_of(app: &App, entity: Entity) -> UVec2 {
    let tile = app
        .world
        .get::<PopulationCohort>(entity)
        .unwrap()
        .current_tile;
    app.world.get::<Tile>(tile).unwrap().position
}

fn put(app: &mut App, entity: Entity, at: UVec2) {
    let tile = tile_at(app, at.x, at.y);
    let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
    cohort.current_tile = tile;
    cohort.home = tile;
}

fn warrior_row(workers: u32) -> LaborAssignment {
    LaborAssignment {
        party: None,
        muster_crew: 0,
        planned_crew: 0,
        scouting_range: 0,
        scouting_reach: 0,
        for_tribe: None,
        scouting_stretch: 1.0,
        max_workers: Some(workers),
        staffing: Default::default(),
        target: LaborTarget::Warrior,
        workers,
        kit: None,
        priority: SourcePriority::default(),
    }
}

fn stock(app: &mut App, band: Entity) {
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
        cohort.working = Scalar::from_f32(WORKERS);
        cohort.sync_size();
        cohort
            .stores
            .add_food("dry", Scalar::from_f32(WORKERS * 40.0));
    }
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .assignments
        .push(warrior_row(WARRIORS));
}

fn stock_clubs(app: &mut App, band: Entity) {
    let config = EquipmentConfig::builtin();
    let tier = config
        .item(CLUB)
        .expect("the spears item")
        .default_tier()
        .id
        .clone();
    app.world
        .get_mut::<BandEquipment>(band)
        .unwrap()
        .stock(CLUB, CLUBS, &tier, None);
}

/// Two peoples, a band each in one camp, and a drafted unit each. Nothing is sent. The rival's
/// camp is the home camp, so each people has the other's band in its map and knows it.
fn rig() -> Rig {
    let mut app = build_test_app();
    let registry = FactionRegistry::with_ai_factions(1);
    app.world
        .insert_resource(TurnQueue::new(registry.factions().to_vec()));
    app.world.insert_resource(registry);
    run_turn(&mut app);
    common::flatten_land(&mut app.world);
    let (home, home_id) = first_band(&mut app, PLAYER);
    stock(&mut app, home);
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = split_band_from_parent(&mut app.world, home, RIVAL_FOUNDERS, &settle)
        .expect("the home band can split");
    let rival_id = split.band;
    let rival = find_band(&mut app, rival_id);
    app.world
        .get_mut::<PopulationCohort>(rival)
        .unwrap()
        .faction = RIVAL;
    sync_order_of_battle_world(&mut app.world);
    run_turn(&mut app);
    stock(&mut app, rival);
    app.world.get_mut::<PopulationCohort>(home).unwrap().working = Scalar::from_f32(WORKERS);
    stock_clubs(&mut app, home);
    stock_clubs(&mut app, rival);
    // Each people is a two-band tribe: its guard is the Squad that stands at home.
    let at = position_of(&app, home);
    found_tribe(&mut app.world, PLAYER, home, at);
    found_tribe(&mut app.world, RIVAL, rival, at);
    let mine = raise_squad(&mut app.world, PLAYER, DRAFTED);
    let theirs = raise_squad(&mut app.world, RIVAL, DRAFTED);
    Rig {
        app,
        home,
        home_id,
        rival,
        rival_id,
        mine,
        theirs,
    }
}

/// Stage a launched unit as already on the road: a raised unit spends its first turn assembling in
/// camp (`MarchPhase::Assembling`); the tests below hand-place their armies, so they skip it.
fn begin_march(app: &mut App, unit: UnitId) {
    if let Some(march) = app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&unit)
        .and_then(|u| u.march.as_mut())
    {
        march.phase = MarchPhase::Marching;
    }
    if let Some(party) = find_party(&mut app.world, unit) {
        app.world.get_mut::<Expedition>(party).unwrap().phase = ExpeditionPhase::Outbound;
    }
}

/// The rig with the rival's unit marching out at the player's camp.
fn rival_out() -> Rig {
    let mut rig = rig();
    apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        rig.theirs.0,
        rig.home_id.0,
        None,
        None,
    )
    .expect("the rival unit marches");
    begin_march(&mut rig.app, rig.theirs);
    rig
}

fn sight(app: &mut App) {
    app.world.run_system_once(advance_sightings);
}

fn sighted(app: &App, people: FactionId, unit: UnitId) -> bool {
    app.world
        .resource::<SightedArmies>()
        .get(people, unit)
        .is_some()
}

fn sightings_told(app: &App, people: FactionId) -> Vec<String> {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| {
            matches!(
                e.kind,
                CommandEventKind::ArmySighted | CommandEventKind::ArmyClosing
            ) && e.faction == people
        })
        .map(|e| e.detail.clone().unwrap_or_default())
        .collect()
}

fn attack(app: &mut App, unit: UnitId, enemy: UnitId) -> Result<(), String> {
    apply_unit_attack(&mut app.world, PLAYER, unit.0, enemy.0, None)
        .map(|_| ())
        .map_err(|refusal| refusal.to_string())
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

fn put_east(app: &mut App, entity: Entity, from: UVec2, tiles: u32) {
    let at = east_of(app, from, tiles);
    put(app, entity, at);
}

fn east_of(app: &App, from: UVec2, tiles: u32) -> UVec2 {
    let width = app.world.resource::<TileRegistry>().width;
    UVec2::new((from.x + tiles) % width, from.y)
}

/// The player's own away unit sent far from every camp, so nothing it stands beside is Active.
fn own_unit_out_far(rig: &mut Rig) -> Entity {
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches");
    begin_march(&mut rig.app, rig.mine);
    let party = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let camp = position_of(&rig.app, rig.home);
    let far = east_of(&rig.app, camp, FAR_TILES);
    put(&mut rig.app, party, far);
    party
}

#[test]
fn an_enemy_army_on_an_active_tile_is_sighted() {
    let mut rig = rival_out();
    let camp = position_of(&rig.app, rig.home);
    let party = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    assert_eq!(position_of(&rig.app, party), camp);
    assert!(
        rig.app
            .world
            .resource::<VisibilityLedger>()
            .is_visible(PLAYER, camp.x, camp.y),
        "liveness: the camp is Active on the player's map"
    );
    sight(&mut rig.app);
    assert!(sighted(&rig.app, PLAYER, rig.theirs));
    assert!(
        !sighted(&rig.app, RIVAL, rig.theirs),
        "never one's own army"
    );
}

/// **An assembling army is seen in camp a full turn before it leaves** (#969): the people whose map
/// has the camp tile `Active` are told `army_sighted` on the turn the unit is raised, the detail and
/// the wire carry `assembling`, and the unit is still on the camp's tile.
#[test]
fn an_army_assembling_in_camp_is_sighted_a_turn_before_it_leaves() {
    let mut rig = rig();
    apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        rig.theirs.0,
        rig.home_id.0,
        None,
        None,
    )
    .expect("the rival unit marches");
    let camp = position_of(&rig.app, rig.home);
    run_turn(&mut rig.app);
    let party = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    assert_eq!(position_of(&rig.app, party), camp, "still in its own camp");
    let told = sightings_told(&rig.app, PLAYER);
    assert_eq!(
        told.len(),
        1,
        "told once on the turn it is raised: {told:?}"
    );
    assert!(told[0].contains("status=assembling"), "{}", told[0]);
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .sighted_armies
        .iter()
        .find(|row| row.unit == rig.theirs.0)
        .expect("the assembling army is on the wire");
    assert_eq!(row.status, "assembling");
    assert_eq!((row.x, row.y), (camp.x, camp.y));
    // The next turn it leaves (its target camp, which shared its tile, has since moved off): one
    // stride out.
    let away = east_of(&rig.app, camp, GAP);
    put(&mut rig.app, rig.home, away);
    run_turn(&mut rig.app);
    assert_ne!(position_of(&rig.app, party), camp, "liveness: it left");
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .sighted_armies
        .iter()
        .find(|row| row.unit == rig.theirs.0)
        .expect("still sighted");
    assert_eq!(row.status, "marching");
}

#[test]
fn an_own_away_unit_sights_within_the_lever_without_revealing_the_map() {
    let mut rig = rival_out();
    let mine = own_unit_out_far(&mut rig);
    let there = position_of(&rig.app, mine);
    assert!(
        !rig.app
            .world
            .resource::<VisibilityLedger>()
            .is_visible(PLAYER, there.x, there.y),
        "liveness: the far tile is not on the player's map"
    );
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    // Beside the player's unit: in the lever's reach.
    put_east(&mut rig.app, theirs, there, 2);
    sight(&mut rig.app);
    assert!(sighted(&rig.app, PLAYER, rig.theirs), "within the lever");
    // The unit's sight is not the map's: the tile stays dark after the sweep.
    let beside = east_of(&rig.app, there, 2);
    assert!(
        !rig.app
            .world
            .resource::<VisibilityLedger>()
            .is_visible(PLAYER, beside.x, beside.y),
        "a marching unit reveals nothing on the map"
    );
    // One hex past the lever it is out of sight again.
    put_east(&mut rig.app, theirs, there, 3);
    sight(&mut rig.app);
    assert!(!sighted(&rig.app, PLAYER, rig.theirs), "past the lever");
}

#[test]
fn the_event_fires_once_on_entry_and_again_after_leaving_and_re_entering() {
    let mut rig = rival_out();
    let mine = own_unit_out_far(&mut rig);
    let there = position_of(&rig.app, mine);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let near = east_of(&rig.app, there, 1);
    let away = east_of(&rig.app, there, GAP);

    put(&mut rig.app, theirs, near);
    sight(&mut rig.app);
    sight(&mut rig.app);
    let told = sightings_told(&rig.app, PLAYER);
    assert_eq!(told.len(), 1, "once on entry, not every turn: {told:?}");
    let line = &told[0];
    assert!(line.contains(&format!("unit={}", rig.theirs.0)), "{line}");
    assert!(
        line.contains("size_low=") && line.contains("size_high=") && !line.contains(" size="),
        "the visible range, never the true count: {line}"
    );
    assert!(
        line.contains(&format!("near_unit={}", rig.mine.0)),
        "names the player's nearest own away unit: {line}"
    );
    assert!(
        line.contains("distance=1") && line.contains("direction="),
        "{line}"
    );
    assert!(
        sightings_told(&rig.app, RIVAL).len() <= 1,
        "the rival may sight the player's army too, once"
    );

    put(&mut rig.app, theirs, away);
    sight(&mut rig.app);
    assert!(!sighted(&rig.app, PLAYER, rig.theirs));
    put(&mut rig.app, theirs, near);
    sight(&mut rig.app);
    assert_eq!(
        sightings_told(&rig.app, PLAYER).len(),
        2,
        "again after leaving and coming back"
    );
}

#[test]
fn unit_attack_is_refused_unless_the_army_is_sighted_and_not_your_own() {
    let mut rig = rival_out();
    // Nothing has swept yet this turn: not sighted.
    let refusal = attack(&mut rig.app, rig.mine, rig.theirs).unwrap_err();
    assert!(refusal.contains("not_sighted"), "{refusal}");
    sight(&mut rig.app);
    assert!(sighted(&rig.app, PLAYER, rig.theirs));
    // An own unit is refused whether or not it is sighted.
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = 2;
    let second = apply_war_party(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        2,
        rig.rival_id.0,
        0,
        None,
    )
    .expect("a war party goes out")
    .unit;
    let refusal = attack(&mut rig.app, rig.mine, second).unwrap_err();
    assert!(refusal.contains("own_unit"), "{refusal}");
    // An id that is nobody's is not sighted.
    let refusal = attack(&mut rig.app, rig.mine, UnitId(9999)).unwrap_err();
    assert!(refusal.contains("not_sighted"), "{refusal}");
    // Nothing was taken by any refusal.
    assert!(
        find_party(&mut rig.app.world, rig.mine).is_none(),
        "a refusal sends nobody"
    );
}

#[test]
fn a_drafted_unit_at_home_is_sent_at_a_sighted_army() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    let before = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the sighted army is attacked");
    let march = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&rig.mine)
        .and_then(|u| u.march.clone())
        .expect("the unit is away");
    assert_eq!(
        march.target,
        MarchTarget::Army {
            faction: RIVAL,
            unit: rig.theirs
        }
    );
    assert!(
        matches!(march.phase, MarchPhase::Assembling { .. }),
        "a unit launched from home assembles in camp first"
    );
    assert!(find_party(&mut rig.app.world, rig.mine).is_some());
    let after = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    assert_eq!(
        before - after,
        DRAFTED,
        "the launch took its warriors, as unit_march does"
    );
}

/// A unit still assembling takes a new target in place and does not restart its assembly.
#[test]
fn an_assembling_unit_is_retargeted_without_restarting_its_assembly() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the unit is sent");
    let before = unit_phase(&rig);
    assert!(matches!(before, MarchPhase::Assembling { .. }));
    run_turn(&mut rig.app);
    // Retargeted on the next turn's command, the assembly clock is the launch's own.
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("an assembling unit retargets");
    assert_eq!(unit_phase(&rig), before, "the assembly did not restart");
    let party = find_party(&mut rig.app.world, rig.mine).expect("a party");
    assert_eq!(
        rig.app.world.get::<Expedition>(party).unwrap().phase,
        ExpeditionPhase::AwaitingOrders,
        "the party still waits in camp"
    );
}

fn unit_phase(rig: &Rig) -> MarchPhase {
    rig.app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&rig.mine)
        .and_then(|u| u.march.as_ref())
        .map(|m| m.phase)
        .expect("away")
}

#[test]
fn an_away_unit_is_retargeted_at_a_sighted_army() {
    let mut rig = rival_out();
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches at the rival band");
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("retargeted");
    let march = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&rig.mine)
        .and_then(|u| u.march.clone())
        .unwrap();
    assert_eq!(
        march.target,
        MarchTarget::Army {
            faction: RIVAL,
            unit: rig.theirs
        }
    );
    let party = find_party(&mut rig.app.world, rig.mine).expect("the same party walks on");
    let expedition = rig
        .app
        .world
        .get::<core_sim::Expedition>(party)
        .expect("a party");
    assert!(matches!(
        &expedition.mission,
        core_sim::ExpeditionMission::Attack {
            target: MarchTarget::Army { .. },
            ..
        }
    ));
}

#[test]
fn a_squad_sent_out_takes_its_warriors_and_keeps_its_unit_when_it_returns() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    let row_before = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the Squad is sent");
    assert!(rig.app.world.resource::<OrderOfBattle>().units[&rig.mine].is_away());
    let row_out = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    assert!(row_out < row_before, "liveness: the warriors left the row");
    core_sim::army::march::send_home(&mut rig.app.world, rig.mine);
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if !rig.app.world.resource::<OrderOfBattle>().units[&rig.mine].is_away() {
            break;
        }
    }
    let oob = rig.app.world.resource::<OrderOfBattle>();
    let unit = oob.units.get(&rig.mine).expect("a Squad is not temporary");
    assert!(!unit.is_away(), "the Squad is home again");
}

/// Both armies staged on one row, `GAP` hexes apart, the rival's marching toward a band far east of
/// the pair and the player's marching at the rival army from the east of it, so they close head-on.
fn staged_chase() -> Rig {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the chase begins");
    begin_march(&mut rig.app, rig.mine);
    let camp = position_of(&rig.app, rig.home);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let rival_at = east_of(&rig.app, camp, 4);
    put(&mut rig.app, theirs, rival_at);
    put_east(&mut rig.app, mine, rival_at, GAP);
    // The band the rival marches on is far to the east, beyond the chaser: the rival walks toward
    // the chaser while the chaser walks toward the rival's current tile.
    put_east(&mut rig.app, rig.home, rival_at, 3 * GAP);
    rig
}

fn field_battle(app: &App) -> Option<core_sim::battle::Battle> {
    app.world
        .resource::<Battles>()
        .by_id
        .values()
        .find(|b| matches!(b.site, BattleSite::Field { .. }))
        .cloned()
}

#[test]
fn chasing_a_moving_army_reaches_contact_and_fights_in_the_open() {
    let mut rig = staged_chase();
    let start_gap = {
        let a = find_party(&mut rig.app.world, rig.theirs).unwrap();
        let b = find_party(&mut rig.app.world, rig.mine).unwrap();
        position_of(&rig.app, b).x - position_of(&rig.app, a).x
    };
    let mut fought = None;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if let Some(battle) = field_battle(&rig.app) {
            fought = Some(battle);
            break;
        }
    }
    let battle = fought.expect("the chase ends in a battle in the open");
    assert!(start_gap >= GAP, "liveness: they started apart");
    let units: Vec<UnitId> = battle.groups.iter().filter_map(|g| g.unit).collect();
    assert!(
        units.contains(&rig.mine) && units.contains(&rig.theirs),
        "both armies fight: {units:?}"
    );
}

#[test]
fn a_target_that_folds_home_sends_the_chaser_home() {
    let mut rig = staged_chase();
    // The enemy army is gone: its party disbands and its unit no longer marches.
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    rig.app.world.despawn(theirs);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.theirs)
        .unwrap()
        .march = None;
    let mut home = false;
    for _ in 0..3 {
        run_turn(&mut rig.app);
        let phase = rig
            .app
            .world
            .resource::<OrderOfBattle>()
            .units
            .get(&rig.mine)
            .and_then(|u| u.march.as_ref().map(|m| m.phase));
        if phase == Some(MarchPhase::Returning) || phase.is_none() {
            home = true;
            break;
        }
    }
    assert!(home, "the chaser turns for home when its quarry is gone");
}

#[test]
fn an_army_target_and_the_sighted_set_survive_a_checkpoint_and_a_save() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("attack");
    let target = MarchTarget::Army {
        faction: RIVAL,
        unit: rig.theirs,
    };
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.mine)
        .unwrap()
        .march = None;
    rig.app
        .world
        .resource_mut::<SightedArmies>()
        .by_people
        .clear();
    restore_sim_state(&mut rig.app.world, &checkpoint);
    let restored = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&rig.mine)
        .and_then(|u| u.march.clone())
        .expect("the march came back");
    assert_eq!(restored.target, target);
    assert!(sighted(&rig.app, PLAYER, rig.theirs), "the set came back");

    // And the save blob carries both.
    let blob = core_sim::save::encode_save(&rig.app.world).expect("the world encodes");
    let (_, payload) = core_sim::save::decode_save(&blob).expect("the blob decodes");
    let unit = payload
        .sim
        .order_of_battle
        .units
        .get(&rig.mine)
        .expect("the unit is saved");
    assert_eq!(unit.march.as_ref().map(|m| m.target.clone()), Some(target));
    assert!(payload.sim.sighted_armies.get(PLAYER, rig.theirs).is_some());
}

#[test]
fn the_frame_carries_the_sighted_list_only_to_the_sighting_people() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    assert!(sighted(&rig.app, PLAYER, rig.theirs));
    let mine = frame_for(&mut rig.app, PLAYER);
    let row = mine
        .sighted_armies
        .iter()
        .find(|row| row.unit == rig.theirs.0)
        .expect("the player's frame lists the sighted army");
    assert_eq!(row.faction, RIVAL.0);
    assert!(row.size_low <= DRAFTED && DRAFTED <= row.size_high);
    assert!(!row.unit_name.is_empty() && !row.people_name.is_empty());
    let camp = position_of(&rig.app, rig.home);
    assert_eq!((row.x, row.y), (camp.x, camp.y));
    // The rival's frame never lists the rival's own army.
    let theirs = frame_for(&mut rig.app, RIVAL);
    assert!(
        theirs
            .sighted_armies
            .iter()
            .all(|row| row.unit != rig.theirs.0),
        "a people is not shown its own army as sighted"
    );
    // A third viewer reads nothing.
    let third = frame_for(&mut rig.app, FactionId(7));
    assert!(third.sighted_armies.is_empty());
}

#[test]
fn the_wire_carries_a_chasers_target_unit() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("attack");
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .army
        .iter()
        .find(|row| row.id == rig.mine.0)
        .expect("the unit is on the wire");
    assert_eq!(row.target_unit, rig.theirs.0);
    assert!(
        !row.target_name.is_empty(),
        "the army's name rides targetName"
    );
    assert_eq!(row.status, "assembling");
    let _ = (rig.rival, rig.rival_id);
}

#[test]
fn the_wire_carries_the_hex_a_unit_stands_on() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    let camp = position_of(&rig.app, rig.home);
    let at_home = frame_for(&mut rig.app, PLAYER)
        .army
        .iter()
        .find(|row| row.id == rig.mine.0)
        .map(|row| (row.x, row.y))
        .expect("the Squad at home is on the wire");
    attack(&mut rig.app, rig.mine, rig.theirs).expect("attack");
    let party = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let out = east_of(&rig.app, camp, 3);
    put(&mut rig.app, party, out);
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = |unit: UnitId| {
        frame
            .army
            .iter()
            .find(|row| row.id == unit.0)
            .expect("the unit is on the wire")
    };
    let away = row(rig.mine);
    assert_eq!(
        (away.x, away.y),
        (out.x, out.y),
        "an away unit: its party's hex"
    );
    assert_eq!(at_home, (camp.x, camp.y), "a unit at home: its camp's hex");
    assert_ne!((away.x, away.y), at_home, "liveness: they differ");
}

/// The battle a unit has a group in, settled or not, with that group's side.
fn group_of(app: &App, unit: UnitId) -> Option<(core_sim::battle::Battle, bool)> {
    app.world
        .resource::<Battles>()
        .by_id
        .values()
        .find_map(|b| {
            b.groups
                .iter()
                .find(|g| g.unit == Some(unit))
                .map(|g| (b.clone(), g.holds_side))
        })
}

/// A camp battle at the player's camp, hand-built so it is still under way when the relief arrives:
/// the rival's army attacking, both sides large enough that a turn's rounds do not settle it.
fn camp_under_assault(rig: &mut Rig) {
    let party = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let camp = position_of(&rig.app, rig.home);
    put(&mut rig.app, party, camp);
    hold_party(&mut rig.app, rig.theirs, party, MarchPhase::Engaged);
    let mut camp_side = pack_group(ASSAULT_BODIES, Default::default());
    camp_side.kind = GroupKind::Army;
    let mut attackers = pack_group(ASSAULT_BODIES, Default::default());
    attackers.kind = GroupKind::Unit;
    attackers.unit = Some(rig.theirs);
    let tick = rig.app.world.resource::<SimulationTick>().0;
    rig.app.world.resource_mut::<Battles>().begin_with(
        rig.home_id,
        Attacker::Unit {
            faction: RIVAL,
            unit: rig.theirs,
        },
        tick,
        vec![camp_side, attackers],
    );
}

/// Stand a unit and its party still at `phase`, as a battle or an arrival leaves them.
fn hold_party(app: &mut App, unit: UnitId, party: Entity, phase: MarchPhase) {
    app.world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&unit)
        .unwrap()
        .march
        .as_mut()
        .unwrap()
        .phase = phase;
    app.world.get_mut::<Expedition>(party).unwrap().phase = ExpeditionPhase::AwaitingOrders;
}

#[test]
fn a_chaser_relieves_its_own_camp_an_enemy_army_is_fighting_at() {
    let mut rig = rival_out();
    camp_under_assault(&mut rig);
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the relief is sent");
    begin_march(&mut rig.app, rig.mine);
    run_turn(&mut rig.app);
    let (battle, holds_side) =
        group_of(&rig.app, rig.mine).expect("the chaser joined the camp battle");
    assert_eq!(battle.site, BattleSite::Camp(rig.home_id));
    assert!(holds_side, "it stands on the defending side");
    let theirs_holds = battle
        .groups
        .iter()
        .find(|g| g.unit == Some(rig.theirs))
        .map(|g| g.holds_side);
    assert_eq!(theirs_holds, Some(false), "the enemy stays the attacker");
    assert!(
        battle.outcome.is_none(),
        "liveness: the battle is still under way"
    );
    // The relief takes orders from its owner.
    apply_unit_battle_order(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        rig.mine.0,
        "regroup",
        None,
        None,
    )
    .expect("its owner can order the relieving unit");
    let ordered = group_of(&rig.app, rig.mine).unwrap().0;
    let order = ordered
        .groups
        .iter()
        .find(|g| g.unit == Some(rig.mine))
        .unwrap()
        .order;
    assert_eq!(order, GroupOrder::Regroup);
}

#[test]
fn a_chaser_fights_an_army_that_waits_on_its_victory_order() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the chase begins");
    begin_march(&mut rig.app, rig.mine);
    let camp = position_of(&rig.app, rig.home);
    let rival_at = east_of(&rig.app, camp, 4);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    put(&mut rig.app, theirs, rival_at);
    put_east(&mut rig.app, mine, rival_at, 1);
    // The enemy stands halted, waiting on a victory order, with no battle of its own.
    let since_turn = rig.app.world.resource::<core_sim::SimulationTick>().0;
    hold_party(
        &mut rig.app,
        rig.theirs,
        theirs,
        MarchPhase::AwaitingVictory { since_turn },
    );
    run_turn(&mut rig.app);
    let battle = field_battle(&rig.app).expect("contact opens a battle in the open");
    let sides: Vec<(Option<UnitId>, bool)> = battle
        .groups
        .iter()
        .map(|g| (g.unit, g.holds_side))
        .collect();
    assert!(sides.contains(&(Some(rig.mine), false)), "{sides:?}");
    assert!(sides.contains(&(Some(rig.theirs), true)), "{sides:?}");
}

#[test]
fn a_chaser_fights_an_army_arrived_at_a_camp_that_is_not_the_chasers() {
    let mut rig = rival_out();
    // The rival's unit chases the player's, which stands `Arrived` at a camp that is the player's
    // own (not the rival's), so the rival has no camp to relieve and contact is a field battle.
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches");
    begin_march(&mut rig.app, rig.mine);
    let camp = position_of(&rig.app, rig.home);
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    put(&mut rig.app, mine, camp);
    put_east(&mut rig.app, theirs, camp, 1);
    sight(&mut rig.app);
    {
        let mut oob = rig.app.world.resource_mut::<OrderOfBattle>();
        oob.units
            .get_mut(&rig.mine)
            .unwrap()
            .march
            .as_mut()
            .unwrap()
            .target = MarchTarget::Band(rig.home_id);
        oob.units
            .get_mut(&rig.theirs)
            .unwrap()
            .march
            .as_mut()
            .unwrap()
            .target = MarchTarget::Army {
            faction: PLAYER,
            unit: rig.mine,
        };
    }
    hold_party(&mut rig.app, rig.mine, mine, MarchPhase::Arrived);
    run_turn(&mut rig.app);
    let battle = field_battle(&rig.app).expect("contact opens a battle in the open");
    let sides: Vec<(Option<UnitId>, bool)> = battle
        .groups
        .iter()
        .map(|g| (g.unit, g.holds_side))
        .collect();
    assert!(sides.contains(&(Some(rig.theirs), false)), "{sides:?}");
    assert!(sides.contains(&(Some(rig.mine), true)), "{sides:?}");
}

// --- Last seen: the wire fields, the fade, re-entry, and the target rule ------------------------

/// The fade lever as the opening config sets it (`combat_config.json` -> `war.last_seen_fade_turns`).
fn fade_turns() -> u64 {
    u64::from(
        core_sim::CombatConfigHandle::default()
            .get()
            .war
            .last_seen_fade_turns,
    )
}

fn next_turn(app: &mut App) {
    app.world.resource_mut::<SimulationTick>().0 += 1;
}

fn entry(app: &App, unit: UnitId) -> Option<core_sim::army::sighting::SightedArmy> {
    app.world
        .resource::<SightedArmies>()
        .entry(PLAYER, unit)
        .cloned()
}

/// The rival's party staged in sight of the player's far unit: (rig, rival party, near, away).
fn staged_sighting() -> (Rig, Entity, UVec2, UVec2) {
    let mut rig = rival_out();
    let mine = own_unit_out_far(&mut rig);
    let there = position_of(&rig.app, mine);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let near = east_of(&rig.app, there, 1);
    let away = east_of(&rig.app, there, GAP);
    put(&mut rig.app, theirs, near);
    (rig, theirs, near, away)
}

#[test]
fn the_wire_carries_level_status_heading_and_sight() {
    let (mut rig, _, near, _) = staged_sighting();
    sight(&mut rig.app);
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .sighted_armies
        .iter()
        .find(|row| row.unit == rig.theirs.0)
        .expect("listed");
    assert_eq!(row.level, 0, "a drafted unit is a leaf");
    assert!(!row.level_word.is_empty());
    assert_eq!(row.status, "marching");
    assert!(row.in_sight);
    assert_eq!((row.x, row.y), (near.x, near.y));
    assert_eq!(
        (row.prev_x, row.prev_y),
        (near.x, near.y),
        "a unit first seen did not move"
    );
    let tick = rig.app.world.resource::<SimulationTick>().0;
    assert_eq!(row.last_seen_turn, tick);
}

#[test]
fn prev_tile_tracks_one_step() {
    let (mut rig, theirs, near, _) = staged_sighting();
    sight(&mut rig.app);
    next_turn(&mut rig.app);
    let step = east_of(&rig.app, near, 1);
    put(&mut rig.app, theirs, step);
    sight(&mut rig.app);
    let army = entry(&rig.app, rig.theirs).expect("still sighted");
    assert_eq!(army.prev_tile, near);
    assert_eq!(army.tile, step);
}

#[test]
fn a_departed_army_is_kept_last_seen_for_the_fade_then_dropped() {
    let (mut rig, theirs, near, away) = staged_sighting();
    sight(&mut rig.app);
    let seen_at = rig.app.world.resource::<SimulationTick>().0;
    put(&mut rig.app, theirs, away);
    for _ in 0..fade_turns() {
        next_turn(&mut rig.app);
        sight(&mut rig.app);
        let army = entry(&rig.app, rig.theirs).expect("kept while the fade runs");
        assert!(!army.in_sight);
        assert_eq!(army.tile, near, "its last known tile");
        assert_eq!(army.last_seen_turn, seen_at);
        assert!(!sighted(&rig.app, PLAYER, rig.theirs), "not in sight now");
    }
    next_turn(&mut rig.app);
    sight(&mut rig.app);
    assert!(
        entry(&rig.app, rig.theirs).is_none(),
        "dropped after the fade"
    );
}

#[test]
fn a_last_seen_entry_is_not_a_target_and_re_entry_tells_again() {
    let (mut rig, theirs, near, away) = staged_sighting();
    sight(&mut rig.app);
    put(&mut rig.app, theirs, away);
    next_turn(&mut rig.app);
    sight(&mut rig.app);
    assert!(entry(&rig.app, rig.theirs).is_some());
    let refusal = attack(&mut rig.app, rig.mine, rig.theirs).expect_err("refused");
    assert!(refusal.contains("not_sighted"), "{refusal}");
    assert_eq!(sightings_told(&rig.app, PLAYER).len(), 1);
    put(&mut rig.app, theirs, near);
    next_turn(&mut rig.app);
    sight(&mut rig.app);
    assert!(entry(&rig.app, rig.theirs).is_some_and(|a| a.in_sight));
    assert_eq!(sightings_told(&rig.app, PLAYER).len(), 2, "told again");
}

#[test]
fn an_army_that_folds_home_is_dropped_at_once() {
    let (mut rig, theirs, _, away) = staged_sighting();
    sight(&mut rig.app);
    put(&mut rig.app, theirs, away);
    next_turn(&mut rig.app);
    sight(&mut rig.app);
    assert!(entry(&rig.app, rig.theirs).is_some(), "last seen");
    rig.app.world.despawn(theirs);
    next_turn(&mut rig.app);
    sight(&mut rig.app);
    assert!(entry(&rig.app, rig.theirs).is_none(), "gone with its party");
}

// --- Camp under attack: the closing warning and the scouts that follow an army ------------------

/// The scout's follower: a `Scout` party of the player, cloned off the home band, shadowing `unit`.
fn spawn_follower(rig: &mut Rig, at: UVec2, unit: UnitId) -> Entity {
    use core_sim::{BandTravel, ScoutFollow, ScoutPack, StartingUnit};
    let mut cohort = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home)
        .unwrap()
        .clone();
    cohort.working = Scalar::from_u32(2);
    cohort.children = Scalar::from_i64(0);
    cohort.elders = Scalar::from_i64(0);
    cohort.sync_size();
    let band_id = rig
        .app
        .world
        .resource_mut::<core_sim::BandIdAllocator>()
        .allocate();
    let tile = tile_at(&rig.app, at.x, at.y);
    cohort.current_tile = tile;
    let entity = rig
        .app
        .world
        .spawn((
            cohort,
            band_id,
            LaborAllocation::default(),
            StartingUnit::new("expedition".to_string(), Vec::new()),
            Expedition {
                home_band: rig.home,
                mission: core_sim::ExpeditionMission::Scout,
                phase: ExpeditionPhase::Outbound,
                announced: false,
                pending_reveal: Vec::new(),
                pending_contacts: Default::default(),
                kit: EquipmentConfig::builtin().default_kit(core_sim::KitJob::Expedition),
                cargo: Default::default(),
                defection_pull: Scalar::zero(),
                station_reports: Vec::new(),
                goodwill_news: Default::default(),
                exchange_return: Default::default(),
                unpaid_return: Default::default(),
                launch_tile: None,
                scout_pack: ScoutPack {
                    follow: Some(ScoutFollow {
                        unit,
                        lost_turns: 0,
                    }),
                    ..Default::default()
                },
                aim: None,
            },
            BandTravel::to(at),
        ))
        .id();
    entity
}

fn follow_turn(app: &mut App) {
    next_turn(app);
    sight(app);
    app.world.run_system_once(core_sim::war::follow_armies);
}

fn scout_state(app: &App, scout: Entity) -> (ExpeditionPhase, bool, Option<UVec2>) {
    let expedition = app.world.get::<Expedition>(scout).unwrap();
    (
        expedition.phase,
        expedition.scout_pack.follow.is_some(),
        app.world
            .get::<core_sim::BandTravel>(scout)
            .map(|travel| travel.target),
    )
}

#[test]
fn a_scout_follows_an_army_keeps_it_in_sight_and_returns_when_it_goes_home() {
    let mut rig = rival_out();
    let camp = position_of(&rig.app, rig.home);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let army_at = east_of(&rig.app, camp, FAR_TILES);
    put(&mut rig.app, theirs, army_at);
    let scout_at = east_of(&rig.app, camp, FAR_TILES - 1);
    let target = rig.theirs;
    let scout = spawn_follower(&mut rig, scout_at, target);
    sight(&mut rig.app);
    assert!(sighted(&rig.app, PLAYER, rig.theirs), "the scout sights it");
    follow_turn(&mut rig.app);
    let (phase, following, target) = scout_state(&rig.app, scout);
    assert_eq!(phase, ExpeditionPhase::Outbound);
    assert!(following);
    let ring = core_sim::CombatConfigHandle::default()
        .get()
        .war
        .unit_sight_tiles;
    let aim = target.expect("aimed");
    let width = rig
        .app
        .world
        .resource::<core_sim::SimulationConfig>()
        .grid_size
        .x;
    assert!(
        core_sim::grid_utils::hex_distance_wrapped(aim, army_at, width, false) >= ring.max(2),
        "aimed at its own sight range from the army, never adjacent: {aim:?}"
    );
    assert!(aim.x < army_at.x, "on the scout's side of the army");
    // The army moves on; the scout is re-aimed at it and still sees it.
    let moved = east_of(&rig.app, army_at, 1);
    put(&mut rig.app, theirs, moved);
    follow_turn(&mut rig.app);
    let aim = scout_state(&rig.app, scout).2.unwrap_or(scout_at);
    assert!(
        aim.x < moved.x,
        "re-aimed on its own side of the moved army"
    );
    assert!(sighted(&rig.app, PLAYER, rig.theirs));
    // The army goes home: the scout turns for home too.
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.theirs)
        .unwrap()
        .march
        .as_mut()
        .unwrap()
        .phase = MarchPhase::Returning;
    follow_turn(&mut rig.app);
    let (phase, following, _) = scout_state(&rig.app, scout);
    assert_eq!(phase, ExpeditionPhase::Returning);
    assert!(!following);
}

#[test]
fn a_scout_that_loses_the_army_for_the_lever_returns() {
    let mut rig = rival_out();
    let camp = position_of(&rig.app, rig.home);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let army_at = east_of(&rig.app, camp, FAR_TILES);
    put(&mut rig.app, theirs, army_at);
    let scout_at = east_of(&rig.app, camp, FAR_TILES - 1);
    let target = rig.theirs;
    let scout = spawn_follower(&mut rig, scout_at, target);
    sight(&mut rig.app);
    follow_turn(&mut rig.app);
    // The army slips far out of reach of the scout.
    let slipped = east_of(&rig.app, camp, FAR_TILES + 8);
    put(&mut rig.app, theirs, slipped);
    let lose = core_sim::CombatConfigHandle::default()
        .get()
        .war
        .scout_follow_lose_turns;
    for turn in 1..=lose {
        follow_turn(&mut rig.app);
        let (phase, following, _) = scout_state(&rig.app, scout);
        if turn < lose {
            assert!(following, "still following after {turn} turn(s) lost");
        } else {
            assert_eq!(phase, ExpeditionPhase::Returning);
            assert!(!following);
        }
    }
}

#[test]
fn a_closing_army_is_an_alert_kind_and_carries_the_camp_and_the_time_to_reach() {
    let (mut rig, theirs, _near, away) = staged_sighting();
    // First sight: it was not seen moving, so it is the ordinary sighting.
    sight(&mut rig.app);
    let kinds = |app: &App, kind: CommandEventKind| {
        app.world
            .resource::<CommandEventLog>()
            .iter()
            .filter(|e| e.kind == kind && e.faction == PLAYER)
            .count()
    };
    assert_eq!(kinds(&rig.app, CommandEventKind::ArmySighted), 1);
    assert_eq!(kinds(&rig.app, CommandEventKind::ArmyClosing), 0);
    // It leaves sight, then re-enters nearer the home camp: closing.
    next_turn(&mut rig.app);
    put(&mut rig.app, theirs, away);
    sight(&mut rig.app);
    next_turn(&mut rig.app);
    let camp = position_of(&rig.app, rig.home);
    let own = find_party(&mut rig.app.world, rig.mine).expect("own party");
    let there = position_of(&rig.app, own);
    let closer = east_of(&rig.app, camp, FAR_TILES - 1);
    assert_ne!(closer, there);
    put(&mut rig.app, theirs, closer);
    sight(&mut rig.app);
    assert_eq!(kinds(&rig.app, CommandEventKind::ArmyClosing), 1);
    let detail = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .find(|e| e.kind == CommandEventKind::ArmyClosing && e.faction == PLAYER)
        .and_then(|e| e.detail.clone())
        .unwrap_or_default();
    assert!(
        detail.contains(&format!("toward_band={}", rig.home_id.0)),
        "{detail}"
    );
    assert!(detail.contains("hexes_away="), "{detail}");
    assert!(detail.contains("turns_to_reach="), "{detail}");
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .sighted_armies
        .iter()
        .find(|row| row.unit == rig.theirs.0)
        .expect("listed");
    assert_eq!(row.toward_band, rig.home_id.0);
    assert!(row.hexes_away > 0);
    assert!(row.turns_to_reach > 0);
}

// --- Recon: scouts that follow an army --------------------------------------------------------

/// A recon party of the RIVAL, cloned off the player's home band for the fixture, shadowing the
/// player's unit `mine`, standing `tiles` east of the player's camp.
fn rival_recon(rig: &mut Rig, tiles: u32) -> (Entity, BandId) {
    let camp = position_of(&rig.app, rig.home);
    let at = east_of(&rig.app, camp, tiles);
    let mine = rig.mine;
    let scout = spawn_follower(rig, at, mine);
    rig.app
        .world
        .get_mut::<PopulationCohort>(scout)
        .unwrap()
        .faction = RIVAL;
    let id = *rig.app.world.get::<BandId>(scout).unwrap();
    (scout, id)
}

fn recon_entry(app: &App, id: BandId) -> Option<core_sim::army::sighting::SightedArmy> {
    entry(app, core_sim::army::sighting::recon_key(id))
}

#[test]
fn a_follower_stands_at_its_sight_range_never_adjacent() {
    let sight_range = core_sim::CombatConfigHandle::default()
        .get()
        .war
        .unit_sight_tiles;
    let army = UVec2::new(30, 20);
    for dx in -3i32..=3 {
        for dy in -3i32..=3 {
            let follower = UVec2::new((30 + dx) as u32, (20 + dy) as u32);
            let tile = core_sim::war::watch_tile(army, follower, sight_range, 80, false);
            let distance = core_sim::grid_utils::hex_distance_wrapped(tile, army, 80, false);
            assert!(distance >= sight_range.max(2), "{follower:?} -> {tile:?}");
            assert!(distance > 1, "never adjacent");
        }
    }
}

#[test]
fn a_recon_party_is_seen_one_hex_nearer_than_an_army() {
    let mut rig = rival_out();
    let (_, near) = rival_recon(&mut rig, 1);
    sight(&mut rig.app);
    let seen = recon_entry(&rig.app, near).expect("seen from the camp's next hex");
    assert_eq!(seen.kind, core_sim::army::sighting::SightKind::Scouts);
    assert!(
        seen.name.ends_with("recon"),
        "named a recon party: {}",
        seen.name
    );
    // Concealment: at the army's own sight range the party is not seen (the lever cuts it).
    let mut rig = rival_out();
    let (_, far) = rival_recon(&mut rig, 2);
    sight(&mut rig.app);
    assert!(
        recon_entry(&rig.app, far).is_none(),
        "concealed at sight range"
    );
    let war = core_sim::CombatConfigHandle::default().get().war.clone();
    assert!(
        war.scout_conceal_tiles >= 1 && war.unit_sight_tiles >= 2,
        "liveness: the lever bites"
    );
}

#[test]
fn a_seen_recon_party_is_told_once_and_is_on_the_wire() {
    let mut rig = rival_out();
    let (_, id) = rival_recon(&mut rig, 1);
    sight(&mut rig.app);
    sight(&mut rig.app);
    let told: Vec<_> = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == CommandEventKind::ScoutsSighted && e.faction == PLAYER)
        .cloned()
        .collect();
    assert_eq!(told.len(), 1, "told once on entry");
    let detail = told[0].detail.clone().unwrap_or_default();
    assert!(detail.contains("kind=scouts"), "{detail}");
    assert!(told[0].label.contains("recon"), "{}", told[0].label);
    let frame = frame_for(&mut rig.app, PLAYER);
    let key = core_sim::army::sighting::recon_key(id).0;
    let row = frame
        .sighted_armies
        .iter()
        .find(|row| row.unit == key)
        .expect("listed");
    assert_eq!(row.kind, "scouts");
    assert!(row.size_high > 0);
}

#[test]
fn a_sighted_recon_party_is_chased_and_scattered_and_its_follow_ends() {
    let mut rig = rival_out();
    let (scout, id) = rival_recon(&mut rig, 1);
    sight(&mut rig.app);
    let key = core_sim::army::sighting::recon_key(id);
    attack(&mut rig.app, rig.mine, key).expect("a recon party is a target");
    begin_march(&mut rig.app, rig.mine);
    let march = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&rig.mine)
        .and_then(|u| u.march.clone())
        .expect("away");
    assert_eq!(
        march.target,
        MarchTarget::Recon {
            faction: RIVAL,
            party: id
        }
    );
    // The chaser stands beside it.
    let party = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let at = position_of(&rig.app, scout);
    put(&mut rig.app, party, at);
    rig.app
        .world
        .run_system_once(core_sim::battle::resolve_battles);
    let expedition = rig.app.world.get::<Expedition>(scout).unwrap();
    assert!(expedition.scout_pack.follow.is_none(), "the follow ended");
    assert_eq!(expedition.phase, ExpeditionPhase::Returning, "routed home");
    // The scouts' people are told which army the party was following, which need not be the one that
    // caught it; the chaser's people are not.
    let token = format!("followed={}", rig.mine.0);
    let log = rig.app.world.resource::<core_sim::CommandEventLog>();
    let told = |people| {
        log.iter()
            .filter(|e| e.faction == people)
            .filter_map(|e| e.detail.as_deref())
            .filter(|d| d.starts_with("recon=1"))
            .map(|d| d.split(' ').any(|t| t == token))
            .collect::<Vec<_>>()
    };
    assert_eq!(told(RIVAL), vec![true]);
    assert_eq!(told(PLAYER), vec![false]);
}

/// Turns enough for a chase at one hex a turn to have caught a recon party that could be caught.
const CHASE_TURNS: u32 = 4;

/// The player's unit sent at the rival recon party shadowing it, the party one hex away.
fn chasing_its_recon() -> (Rig, Entity) {
    let mut rig = rival_out();
    let (scout, id) = rival_recon(&mut rig, 1);
    // Fed for the whole chase, so nothing but a fight ends the follow.
    rig.app
        .world
        .get_mut::<PopulationCohort>(scout)
        .unwrap()
        .stores
        .add_food("dry", Scalar::from_i64(1_000));
    // The rival unit is not part of this story.
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.theirs)
        .unwrap()
        .march = None;
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    rig.app.world.despawn(theirs);
    sight(&mut rig.app);
    attack(
        &mut rig.app,
        rig.mine,
        core_sim::army::sighting::recon_key(id),
    )
    .expect("a recon party is a target");
    begin_march(&mut rig.app, rig.mine);
    sight(&mut rig.app);
    (rig, scout)
}

fn still_follows(rig: &Rig, scout: Entity) -> bool {
    rig.app
        .world
        .get::<Expedition>(scout)
        .is_some_and(|e| e.scout_pack.follow.is_some())
}

#[test]
fn an_army_that_moved_this_turn_does_not_catch_a_recon_party_stepping_away() {
    let (mut rig, scout) = chasing_its_recon();
    let mut stepped = false;
    for turn in 0..CHASE_TURNS {
        let party = find_party(&mut rig.app.world, rig.mine).expect("still out");
        let before = position_of(&rig.app, party);
        run_turn(&mut rig.app);
        let party = find_party(&mut rig.app.world, rig.mine).expect("still out");
        stepped |= position_of(&rig.app, party) != before;
        assert!(still_follows(&rig, scout), "caught on turn {turn}");
    }
    assert!(stepped, "the army chased it");
}

#[test]
fn a_recon_party_that_stands_still_is_caught_the_turn_after_the_army_reaches_it() {
    let (mut rig, scout) = chasing_its_recon();
    let camp = position_of(&rig.app, rig.home);
    // Hemmed in: put back on the same hex, two from the army, whatever it tried.
    let stand = east_of(&rig.app, camp, 2);
    let walk = |rig: &mut Rig| {
        put(&mut rig.app, scout, stand);
        core_sim::war::advance_war(&mut rig.app.world);
        rig.app
            .world
            .run_system_once(core_sim::battle::resolve_battles);
    };
    walk(&mut rig);
    assert!(still_follows(&rig, scout), "the move spent the army's turn");
    walk(&mut rig);
    assert!(!still_follows(&rig, scout), "beside it, the army attacks");
}

#[test]
fn a_recon_party_low_on_provisions_turns_home() {
    let mut rig = rival_out();
    let camp = position_of(&rig.app, rig.home);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let army_at = east_of(&rig.app, camp, FAR_TILES);
    put(&mut rig.app, theirs, army_at);
    let scout_at = east_of(&rig.app, camp, FAR_TILES - 1);
    let target = rig.theirs;
    let scout = spawn_follower(&mut rig, scout_at, target);
    sight(&mut rig.app);
    // Fed: it keeps following. Empty: it turns home.
    rig.app
        .world
        .get_mut::<PopulationCohort>(scout)
        .unwrap()
        .stores
        .add_food("dry", Scalar::from_u32(500));
    follow_turn(&mut rig.app);
    assert!(scout_state(&rig.app, scout).1, "fed party keeps following");
    rig.app
        .world
        .get_mut::<PopulationCohort>(scout)
        .unwrap()
        .stores = core_sim::LocalStore::new();
    follow_turn(&mut rig.app);
    let (phase, following, _) = scout_state(&rig.app, scout);
    assert_eq!(phase, ExpeditionPhase::Returning);
    assert!(!following);
}

/// A foreign army in sight is published as its sighted entry and never as a band row (a client draws a
/// band row as a camp), while the foreign camp on the same hex keeps its row. Its own people still get
/// the party's full row.
#[test]
fn a_sighted_foreign_army_has_no_band_row_and_the_camp_beside_it_keeps_one() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    assert!(sighted(&rig.app, PLAYER, rig.theirs));
    let party = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let party_id = *rig.app.world.get::<BandId>(party).expect("the party's id");
    let camp = position_of(&rig.app, rig.home);
    assert_eq!(
        position_of(&rig.app, party),
        camp,
        "liveness: the army stands on the hex of a real foreign camp"
    );
    assert_eq!(position_of(&rig.app, rig.rival), camp);

    let mine = frame_for(&mut rig.app, PLAYER);
    assert!(
        mine.populations.iter().all(|row| row.band_id != party_id.0),
        "the rival's army is no band row in the player's frame"
    );
    assert!(
        mine.populations
            .iter()
            .any(|row| row.band_id == rig.rival_id.0),
        "the rival's camp on the same hex keeps its row"
    );
    let theirs = frame_for(&mut rig.app, RIVAL);
    assert!(
        theirs
            .populations
            .iter()
            .any(|row| row.band_id == party_id.0),
        "the rival sees its own party's row"
    );
}

/// Food a war party sets out with in the tests below.
const PARTY_FOOD: u32 = 6;
/// Militia the home band is set to for the war party tests.
const PARTY_MILITIA: u32 = 4;

fn war_party_at_unit(
    app: &mut App,
    band: BandId,
    count: u32,
    target_band: u64,
    target_unit: u64,
) -> Result<UnitId, String> {
    apply_war_party(
        &mut app.world,
        PLAYER,
        band.0,
        count,
        target_band,
        target_unit,
        Some(PARTY_FOOD),
    )
    .map(|applied| applied.unit)
    .map_err(|refusal| refusal.to_string())
}

/// **A war party can go at a sighted army**: it launches assembling, aimed at the army, and the
/// chase ends in a field battle in the open, exactly as a Squad's `unit_attack` does.
#[test]
fn a_war_party_sent_at_a_sighted_army_assembles_chases_and_fights_in_the_open() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = PARTY_MILITIA;
    let unit = war_party_at_unit(&mut rig.app, rig.home_id, PARTY_MILITIA, 0, rig.theirs.0)
        .expect("a war party is sent at the sighted army");
    {
        let oob = rig.app.world.resource::<OrderOfBattle>();
        let march = oob
            .units
            .get(&unit)
            .and_then(|u| u.march.as_ref())
            .expect("the war party is away");
        assert!(
            matches!(march.phase, MarchPhase::Assembling { .. }),
            "{:?}",
            march.phase
        );
        assert!(
            matches!(march.target, MarchTarget::Army { unit: u, .. } if u == rig.theirs),
            "{:?}",
            march.target
        );
    }
    // Stage the two armies head-on, as the Squad's chase is staged.
    begin_march(&mut rig.app, unit);
    let camp = position_of(&rig.app, rig.home);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let mine = find_party(&mut rig.app.world, unit).expect("a party");
    let rival_at = east_of(&rig.app, camp, 4);
    put(&mut rig.app, theirs, rival_at);
    put_east(&mut rig.app, mine, rival_at, GAP);
    put_east(&mut rig.app, rig.home, rival_at, 3 * GAP);
    let mut fought = None;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if let Some(battle) = field_battle(&rig.app) {
            fought = Some(battle);
            break;
        }
    }
    let battle = fought.expect("the chase ends in a battle in the open");
    let units: Vec<UnitId> = battle.groups.iter().filter_map(|g| g.unit).collect();
    assert!(
        units.contains(&unit) && units.contains(&rig.theirs),
        "both armies fight: {units:?}"
    );
}

/// The same gate `unit_attack` runs: an unsighted army, the sender's own unit, and a target that is
/// both or neither a band and a unit are all refused, and nothing is taken.
#[test]
fn a_war_party_at_an_unsighted_or_own_army_or_two_targets_or_none_is_refused() {
    let mut rig = rival_out();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = PARTY_MILITIA;
    let working_before = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home)
        .unwrap()
        .working;
    let refusal = war_party_at_unit(&mut rig.app, rig.home_id, 2, 0, rig.theirs.0).unwrap_err();
    assert!(refusal.contains("not_sighted"), "{refusal}");
    sight(&mut rig.app);
    let both =
        war_party_at_unit(&mut rig.app, rig.home_id, 2, rig.rival_id.0, rig.theirs.0).unwrap_err();
    assert!(both.contains("exactly one target"), "{both}");
    let neither = war_party_at_unit(&mut rig.app, rig.home_id, 2, 0, 0).unwrap_err();
    assert!(neither.contains("exactly one target"), "{neither}");
    assert_eq!(
        rig.app
            .world
            .get::<PopulationCohort>(rig.home)
            .unwrap()
            .working,
        working_before,
        "a refusal takes nobody"
    );
    // The sender's own unit: a first war party out, then one sent at it.
    let first = war_party_at_unit(&mut rig.app, rig.home_id, 2, rig.rival_id.0, 0)
        .expect("a first goes out");
    let own = war_party_at_unit(&mut rig.app, rig.home_id, 1, 0, first.0).unwrap_err();
    assert!(own.contains("own_unit"), "{own}");
}

/// **`warPartyMax` is the most a war party can take**: `min(militia, workers to spare)`. In the
/// playtest the militia was 10 and 6 workers were spare; a count above it is refused naming the
/// binding reason and a count equal to it goes out.
#[test]
fn war_party_max_on_the_frame_is_the_lesser_of_the_militia_and_the_workers_to_spare() {
    let mut rig = rig();
    {
        let mut cohort = rig.app.world.get_mut::<PopulationCohort>(rig.home).unwrap();
        // The Warrior row holds the Squad's DRAFTED (8) of the working age: 14 leaves 6 to spare.
        cohort.working = Scalar::from_f32(14.0);
        cohort.sync_size();
    }
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = 10;
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == rig.home_id.0)
        .expect("the band's row");
    assert_eq!(row.militia, 10);
    assert_eq!(row.war_party_max, 6, "spare (6) is under the militia (10)");
    assert_eq!(row.spare_workers, 6, "spareWorkers is the workers to spare");
    let over = war_party_at_unit(&mut rig.app, rig.home_id, 7, rig.rival_id.0, 0).unwrap_err();
    assert!(
        over.contains("6 workers to spare") && over.contains("7 cannot be sent"),
        "{over}"
    );
    war_party_at_unit(&mut rig.app, rig.home_id, 6, rig.rival_id.0, 0)
        .expect("a party of exactly war_party_max goes out");
}

// ---------------------------------------------------------------------------
// What a sighting tells (#971)
// ---------------------------------------------------------------------------

/// The rival's party staged `distance` hexes east of the player's far away unit (the one eye),
/// with the sight lever raised to cover it.
fn stage_at(distance: u32) -> (Rig, Entity) {
    stage_rig(rival_out(), distance)
}

fn stage_rig(mut rig: Rig, distance: u32) -> (Rig, Entity) {
    let mine = own_unit_out_far(&mut rig);
    let there = position_of(&rig.app, mine);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let at = east_of(&rig.app, there, distance);
    put(&mut rig.app, theirs, at);
    let mut config = (*core_sim::CombatConfigHandle::default().get()).clone();
    config.war.unit_sight_tiles = config.war.unit_sight_tiles.max(distance);
    rig.app
        .world
        .insert_resource(core_sim::CombatConfigHandle::new(std::sync::Arc::new(
            config,
        )));
    (rig, theirs)
}

fn sweep(app: &mut App) {
    next_turn(app);
    sight(app);
}

fn width_of(army: &core_sim::army::sighting::SightedArmy) -> u32 {
    army.size_high - army.size_low
}

#[test]
fn the_count_range_narrows_each_turn_in_sight_and_is_exact_at_full_certainty() {
    let (mut rig, _) = stage_at(1);
    let mut widths = Vec::new();
    for _ in 0..6 {
        sweep(&mut rig.app);
        let army = entry(&rig.app, rig.theirs).expect("sighted");
        assert!(
            army.size_low <= army.size && army.size <= army.size_high,
            "the true size {} is inside {}..{}",
            army.size,
            army.size_low,
            army.size_high
        );
        widths.push((width_of(&army), army.certainty));
    }
    assert!(
        widths
            .windows(2)
            .all(|w| w[1].0 <= w[0].0 && w[1].1 > w[0].1 - 1e-6),
        "never widens as certainty builds: {widths:?}"
    );
    assert!(widths[0].0 > 0, "liveness: the first look is a real range");
    let last = entry(&rig.app, rig.theirs).unwrap();
    assert_eq!(last.certainty, 1.0);
    assert_eq!((last.size_low, last.size_high), (last.size, last.size));
}

#[test]
fn the_range_does_not_flicker_between_turns_at_a_given_certainty() {
    let (mut rig, _) = stage_at(1);
    sweep(&mut rig.app);
    let first = entry(&rig.app, rig.theirs).unwrap();
    // Same certainty again (lever off for gain): rebuild with no gain and compare.
    let mut config = (*core_sim::CombatConfigHandle::default().get()).clone();
    config.war.intel_gain_per_turn = 0.0;
    rig.app
        .world
        .insert_resource(core_sim::CombatConfigHandle::new(std::sync::Arc::new(
            config,
        )));
    sweep(&mut rig.app);
    let second = entry(&rig.app, rig.theirs).unwrap();
    assert_eq!(first.certainty, second.certainty);
    assert_eq!(
        (first.size_low, first.size_high),
        (second.size_low, second.size_high)
    );
}

#[test]
fn a_nearer_eye_gains_certainty_faster() {
    let (mut near, _) = stage_at(1);
    let (mut far, _) = stage_at(2);
    sweep(&mut near.app);
    sweep(&mut far.app);
    let near_certainty = entry(&near.app, near.theirs).unwrap().certainty;
    let far_certainty = entry(&far.app, far.theirs).unwrap().certainty;
    assert!(far_certainty > 0.0, "liveness: a farther eye still learns");
    assert!(near_certainty > far_certainty);
}

#[test]
fn weapons_are_read_from_two_hexes_and_not_from_three() {
    let war = core_sim::CombatConfigHandle::default().get().war.clone();
    assert_eq!((war.intel_weapons_tiles, war.intel_wounded_tiles), (2, 1));
    let (mut two, _) = stage_at(2);
    sweep(&mut two.app);
    let army = entry(&two.app, two.theirs).unwrap();
    assert!(army.weapons_seen_turn.is_some());
    assert!(
        !army.weapons.is_empty(),
        "liveness: the party carries weapons"
    );
    let (mut three, _) = stage_at(3);
    sweep(&mut three.app);
    let army = entry(&three.app, three.theirs).expect("in sight at 3 under the raised lever");
    assert!(army.weapons_seen_turn.is_none());
    assert!(army.weapons.is_empty());
}

#[test]
fn the_wounded_are_read_from_one_hex_only() {
    let wound = |rig: &mut Rig, party: Entity| {
        rig.app
            .world
            .get_mut::<PopulationCohort>(party)
            .unwrap()
            .wounds
            .add(Scalar::from_u32(2), Scalar::from_u32(2), 3);
    };
    let (mut one, party) = stage_at(1);
    wound(&mut one, party);
    sweep(&mut one.app);
    let army = entry(&one.app, one.theirs).unwrap();
    assert_eq!(army.wounded, 2);
    assert!(army.wounded_seen_turn.is_some());
    let (mut two, party) = stage_at(2);
    wound(&mut two, party);
    sweep(&mut two.app);
    let army = entry(&two.app, two.theirs).unwrap();
    assert_eq!(army.wounded, 0);
    assert!(army.wounded_seen_turn.is_none());
}

#[test]
fn orders_appear_only_after_the_follow_turns_of_a_recon_party() {
    let war = core_sim::CombatConfigHandle::default().get().war.clone();
    let mut rig = rival_out();
    let camp = position_of(&rig.app, rig.home);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let army_at = east_of(&rig.app, camp, FAR_TILES);
    put(&mut rig.app, theirs, army_at);
    let scout_at = east_of(&rig.app, camp, FAR_TILES - 2);
    let target = rig.theirs;
    spawn_follower(&mut rig, scout_at, target);
    let battle = core_sim::CombatConfigHandle::default().get().battle.clone();
    let truth = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .effective_orders(rig.theirs, &battle)
        .0;
    let mut seen = Vec::new();
    for _ in 0..war.intel_pursuit_follow_turns + 1 {
        sweep(&mut rig.app);
        let army = entry(&rig.app, rig.theirs).expect("sighted");
        seen.push((
            army.followed_turns,
            army.stance.is_some(),
            army.front.is_some(),
            army.pursue.is_some(),
        ));
        if army.stance.is_some() {
            assert_eq!(army.stance, Some(truth.defence_share));
        }
    }
    for (turns, stance, front, pursue) in seen {
        assert_eq!(
            stance,
            turns >= war.intel_stance_follow_turns,
            "stance at {turns}"
        );
        assert_eq!(
            front,
            turns >= war.intel_front_follow_turns,
            "front at {turns}"
        );
        assert_eq!(
            pursue,
            turns >= war.intel_pursuit_follow_turns,
            "pursuit at {turns}"
        );
    }
}

#[test]
fn orders_are_never_learned_without_a_following_recon_party() {
    let (mut rig, _) = stage_at(1);
    for _ in 0..6 {
        sweep(&mut rig.app);
    }
    let army = entry(&rig.app, rig.theirs).unwrap();
    assert_eq!(army.followed_turns, 0);
    assert!(army.stance.is_none() && army.front.is_none() && army.pursue.is_none());
    assert!(army.orders_seen_turn.is_none());
}

#[test]
fn a_last_seen_entry_keeps_its_facts_and_their_turns_frozen() {
    let (mut rig, theirs) = stage_at(1);
    for _ in 0..2 {
        sweep(&mut rig.app);
    }
    let seen = entry(&rig.app, rig.theirs).unwrap();
    assert!(seen.weapons_seen_turn.is_some() && seen.wounded_seen_turn.is_some());
    let camp = position_of(&rig.app, rig.home);
    let away = east_of(&rig.app, camp, FAR_TILES * 2);
    put(&mut rig.app, theirs, away);
    for _ in 0..2 {
        sweep(&mut rig.app);
        let last = entry(&rig.app, rig.theirs).expect("kept last seen");
        assert!(!last.in_sight);
        assert_eq!(last.certainty, seen.certainty);
        assert_eq!(
            (last.size_low, last.size_high),
            (seen.size_low, seen.size_high)
        );
        assert_eq!(last.weapons, seen.weapons);
        assert_eq!(last.weapons_seen_turn, seen.weapons_seen_turn);
        assert_eq!(last.wounded_seen_turn, seen.wounded_seen_turn);
    }
}

#[test]
fn the_wire_carries_the_range_and_never_the_true_size() {
    let (mut rig, _) = stage_at(2);
    sweep(&mut rig.app);
    let army = entry(&rig.app, rig.theirs).unwrap();
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .sighted_armies
        .iter()
        .find(|row| row.unit == rig.theirs.0)
        .expect("listed");
    assert_eq!(
        (row.size_low, row.size_high),
        (army.size_low, army.size_high)
    );
    assert!(row.size_high > row.size_low, "liveness: an unsure range");
    assert!(row.size_low <= army.size && army.size <= row.size_high);
    assert_eq!(row.certainty, army.certainty);
    assert!(row.has_weapons && !row.weapons.is_empty());
    assert!(!row.weapons[0].name.is_empty());
    assert!(!row.has_wounded && !row.has_stance && !row.has_front && !row.has_pursue);
    // The feed line must not leak the count either: it reads the range.
    let told = sightings_told(&rig.app, PLAYER);
    assert!(told.iter().all(|d| !d.contains(" size=")), "{told:?}");
    assert!(told.iter().any(|d| d.contains("size_low=")), "{told:?}");
}

// --- A chase that loses its quarry resumes the march it turned aside from -------------------------

/// Tiles east of the player's camp the rival's camp is staged, past the halt distance.
const CAMP_TILES: u32 = 12;

fn march_of(app: &App, unit: UnitId) -> Option<core_sim::army::UnitMarch> {
    app.world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|u| u.march.clone())
}

/// The player's unit marching on the rival camp, then turned at a rival recon party standing beside
/// the player's camp. Returns the rig and the recon party.
fn turned_aside() -> (Rig, Entity) {
    let mut rig = rig();
    let camp = position_of(&rig.app, rig.home);
    let rival_at = east_of(&rig.app, camp, CAMP_TILES);
    put(&mut rig.app, rig.rival, rival_at);
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches at the rival camp");
    begin_march(&mut rig.app, rig.mine);
    let (scout, id) = rival_recon(&mut rig, 1);
    sight(&mut rig.app);
    attack(
        &mut rig.app,
        rig.mine,
        core_sim::army::sighting::recon_key(id),
    )
    .expect("turned aside");
    begin_march(&mut rig.app, rig.mine);
    (rig, scout)
}

fn scatter(rig: &mut Rig, scout: Entity) {
    rig.app
        .world
        .get_mut::<Expedition>(scout)
        .unwrap()
        .scout_pack
        .follow = None;
}

#[test]
fn a_chaser_whose_recon_party_scatters_marches_on_to_the_camp_it_left() {
    let (mut rig, scout) = turned_aside();
    let march = march_of(&rig.app, rig.mine).unwrap();
    assert!(matches!(march.target, MarchTarget::Recon { .. }));
    assert_eq!(
        march.resume.as_ref().map(|r| r.0.clone()),
        Some(MarchTarget::Band(rig.rival_id))
    );
    scatter(&mut rig, scout);
    let party = find_party(&mut rig.app.world, rig.mine).unwrap();
    let before = position_of(&rig.app, party);
    run_turn(&mut rig.app);
    let march = march_of(&rig.app, rig.mine).expect("still away");
    assert_eq!(march.phase, MarchPhase::Marching);
    assert_eq!(march.target, MarchTarget::Band(rig.rival_id));
    assert!(march.resume.is_none());
    let party = find_party(&mut rig.app.world, rig.mine).unwrap();
    assert_ne!(position_of(&rig.app, party), before, "stepped this turn");
    let expedition = rig.app.world.get::<Expedition>(party).unwrap();
    assert!(matches!(
        &expedition.mission,
        core_sim::ExpeditionMission::Attack {
            target: MarchTarget::Band(_),
            ..
        }
    ));
}

#[test]
fn a_chaser_goes_home_when_the_camp_it_left_is_its_own_now() {
    let (mut rig, scout) = turned_aside();
    scatter(&mut rig, scout);
    // The camp was conquered: it belongs to the marching people.
    rig.app
        .world
        .get_mut::<PopulationCohort>(rig.rival)
        .unwrap()
        .faction = PLAYER;
    run_turn(&mut rig.app);
    let phase = march_of(&rig.app, rig.mine).map(|m| m.phase);
    assert!(phase == Some(MarchPhase::Returning) || phase.is_none());
}

#[test]
fn a_chaser_launched_at_an_army_has_nothing_to_resume() {
    let mut rig = staged_chase();
    assert!(march_of(&rig.app, rig.mine).unwrap().resume.is_none());
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    rig.app.world.despawn(theirs);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.theirs)
        .unwrap()
        .march = None;
    run_turn(&mut rig.app);
    let phase = march_of(&rig.app, rig.mine).map(|m| m.phase);
    assert!(phase == Some(MarchPhase::Returning) || phase.is_none());
}

#[test]
fn a_recall_sends_the_chaser_home_and_forgets_the_camp() {
    let (mut rig, _) = turned_aside();
    core_sim::army::march::apply_unit_recall(&mut rig.app.world, PLAYER, rig.mine.0)
        .expect("recalled");
    let march = march_of(&rig.app, rig.mine).unwrap();
    assert_eq!(march.phase, MarchPhase::Returning);
    assert!(march.resume.is_none());
}

#[test]
fn the_remembered_camp_survives_a_checkpoint_and_a_save() {
    let (mut rig, _) = turned_aside();
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.mine)
        .unwrap()
        .march = None;
    restore_sim_state(&mut rig.app.world, &checkpoint);
    let want = Some((
        MarchTarget::Band(rig.rival_id),
        march_of(&rig.app, rig.mine).unwrap().resume.unwrap().1,
    ));
    assert_eq!(march_of(&rig.app, rig.mine).unwrap().resume, want);
    let blob = core_sim::save::encode_save(&rig.app.world).expect("encodes");
    let (_, payload) = core_sim::save::decode_save(&blob).expect("decodes");
    let saved = payload.sim.order_of_battle.units.get(&rig.mine).unwrap();
    assert_eq!(saved.march.as_ref().unwrap().resume, want);
}

#[test]
fn a_recalled_unit_sent_at_an_army_has_no_camp_to_resume() {
    let mut rig = rig();
    let camp = position_of(&rig.app, rig.home);
    let rival_at = east_of(&rig.app, camp, CAMP_TILES);
    put(&mut rig.app, rig.rival, rival_at);
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches at the rival camp");
    begin_march(&mut rig.app, rig.mine);
    core_sim::army::march::apply_unit_recall(&mut rig.app.world, PLAYER, rig.mine.0)
        .expect("recalled");
    let (scout, id) = rival_recon(&mut rig, 1);
    sight(&mut rig.app);
    attack(
        &mut rig.app,
        rig.mine,
        core_sim::army::sighting::recon_key(id),
    )
    .expect("a returning unit can be turned at a recon party");
    let march = march_of(&rig.app, rig.mine).unwrap();
    assert!(march.resume.is_none(), "a unit sent home remembers no camp");
    scatter(&mut rig, scout);
    run_turn(&mut rig.app);
    let phase = march_of(&rig.app, rig.mine).map(|m| m.phase);
    assert!(phase == Some(MarchPhase::Returning) || phase.is_none());
}

#[test]
fn guard_strength_is_the_home_squads_alone_and_never_more_than_the_camp() {
    let mut rig = rig();
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == rig.home_id.0)
        .expect("the band's row");
    assert!(row.guard_strength > 0, "{WARRIORS} warriors on the roll");
    assert!(
        row.guard_strength <= row.camp_strength,
        "{} vs {}",
        row.guard_strength,
        row.camp_strength
    );
    let foreign = frame_for(&mut rig.app, RIVAL);
    assert!(foreign
        .populations
        .iter()
        .find(|cohort| cohort.band_id == rig.home_id.0)
        .is_none_or(|row| row.guard_strength == 0));
}

#[test]
fn the_learning_section_publishes_the_war_levers_the_client_words_a_force_with() {
    let mut rig = rig();
    let frame = frame_for(&mut rig.app, PLAYER);
    let war = core_sim::CombatConfigHandle::default().get().war.clone();
    let learning = &frame.army_learning;
    assert_eq!(learning.intel_weapons_tiles, war.intel_weapons_tiles);
    assert_eq!(learning.intel_wounded_tiles, war.intel_wounded_tiles);
    assert_eq!(learning.readiness_fresh_at, war.readiness_fresh_at);
    assert_eq!(learning.readiness_worn_at, war.readiness_worn_at);
    assert_eq!(learning.near_breaking_morale, war.near_breaking_morale);
    assert!(learning.readiness_fresh_at > 0.0, "liveness: the cuts ride");
}

// ---------------------------------------------------------------------------
// Strength, Readiness and the force card (#1003)
// ---------------------------------------------------------------------------

fn sighted_row(rig: &mut Rig) -> sim_schema::SightedArmyState {
    frame_for(&mut rig.app, PLAYER)
        .sighted_armies
        .iter()
        .find(|row| row.unit == rig.theirs.0)
        .expect("listed")
        .clone()
}

#[test]
fn strength_is_published_only_once_weapons_have_been_seen() {
    let (mut far, _) = stage_at(3);
    sweep(&mut far.app);
    let row = sighted_row(&mut far);
    assert!(!row.has_strength, "weapons were not read from 3 hexes");
    assert_eq!((row.strength_low, row.strength_high), (0, 0));
    let (mut near, _) = stage_at(2);
    sweep(&mut near.app);
    let row = sighted_row(&mut near);
    assert!(row.has_strength, "weapons were read from 2 hexes");
    assert!(
        row.strength_low > 0,
        "liveness: an armed party is worth something"
    );
    assert!(row.strength_low <= row.strength_high);
}

#[test]
fn the_strength_range_brackets_the_truth_and_never_widens() {
    let (mut rig, _) = stage_at(1);
    let mut rows = Vec::new();
    for _ in 0..6 {
        sweep(&mut rig.app);
        rows.push(sighted_row(&mut rig));
    }
    let last = rows.last().unwrap();
    let army = entry(&rig.app, rig.theirs).unwrap();
    assert_eq!(army.certainty, 1.0);
    // The wire never carries the true size, and the range holds the final reading throughout.
    for row in &rows {
        assert!(row.has_strength);
        assert!(row.strength_low <= last.strength_low, "{rows:?}");
        assert!(last.strength_high <= row.strength_high, "{rows:?}");
    }
    let widths: Vec<u32> = rows
        .iter()
        .map(|r| r.strength_high - r.strength_low)
        .collect();
    assert!(widths.windows(2).all(|w| w[1] <= w[0]), "{widths:?}");
    assert!(widths[0] > 0, "liveness: the first look is a real range");
    assert_eq!(
        last.strength_low, last.strength_high,
        "a weapons read is the whole stock, so a certain count is one Strength"
    );
}

#[test]
fn readiness_is_read_within_the_wounded_range_and_goes_stale_beyond_it() {
    let (mut one, _) = stage_at(1);
    sweep(&mut one.app);
    let row = sighted_row(&mut one);
    assert!(row.has_readiness);
    assert!(row.readiness > 0.0 && row.readiness <= 1.0);
    assert!(!row.readiness_word.is_empty());
    let (mut two, _) = stage_at(2);
    sweep(&mut two.app);
    let row = sighted_row(&mut two);
    assert!(!row.has_readiness, "readiness shares the wounded range");
    assert_eq!(row.readiness_word, "");
    // Learned at one hex, then the party moves off: the stored reading stays, never updates.
    let (mut rig, party) = stage_at(1);
    sweep(&mut rig.app);
    let before = entry(&rig.app, rig.theirs).unwrap();
    let there = position_of(&rig.app, party);
    let away = east_of(&rig.app, there, 1);
    put(&mut rig.app, party, away);
    rig.app
        .world
        .get_mut::<PopulationCohort>(party)
        .unwrap()
        .wounds
        .add(Scalar::from_u32(2), Scalar::from_u32(2), 3);
    sweep(&mut rig.app);
    let after = entry(&rig.app, rig.theirs).unwrap();
    assert_eq!(after.wounded_seen_turn, before.wounded_seen_turn);
    assert_eq!(after.readiness, before.readiness);
}

/// The rival's guard grown one size (a Hundred over a `1st Squad`), its Squad marching out.
fn rival_grown_out() -> Rig {
    let mut rig = rig();
    let config = rig
        .app
        .world
        .resource::<core_sim::army_config::ArmyConfigHandle>()
        .get();
    for _ in 0..config.battles_per_size {
        rig.app
            .world
            .resource_mut::<OrderOfBattle>()
            .register_battle(RIVAL, &config);
    }
    sync_order_of_battle_world(&mut rig.app.world);
    let squad = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|u| u.faction == RIVAL && u.holds_soldiers() && u.parent.is_some())
        .map(|u| u.id)
        .expect("the grown guard's Squad");
    rig.theirs = squad;
    apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        squad.0,
        rig.home_id.0,
        None,
        None,
    )
    .expect("the rival Squad marches");
    begin_march(&mut rig.app, squad);
    rig
}

#[test]
fn the_chain_of_command_is_published_only_once_made_out() {
    let war = core_sim::CombatConfigHandle::default().get().war.clone();
    let (mut rig, _) = stage_rig(rival_grown_out(), 1);
    let parent = {
        let oob = rig.app.world.resource::<OrderOfBattle>();
        let parent = oob
            .get(rig.theirs)
            .and_then(|u| u.parent)
            .expect("a parent");
        assert_ne!(
            oob.get(parent).unwrap().kind,
            core_sim::army::UnitKind::Root
        );
        parent
    };
    sweep(&mut rig.app);
    let first = entry(&rig.app, rig.theirs).unwrap();
    assert!(
        first.certainty < war.intel_units_certainty,
        "liveness: not yet made out"
    );
    assert!(!first.made_out && first.chain.is_empty());
    let row = sighted_row(&mut rig);
    assert!(!row.made_out && row.chain.is_empty());
    for _ in 0..6 {
        sweep(&mut rig.app);
    }
    let last = entry(&rig.app, rig.theirs).unwrap();
    assert!(last.made_out);
    let row = sighted_row(&mut rig);
    assert!(row.made_out);
    assert_eq!(
        row.chain.len(),
        1,
        "the guard above the Squad, not the root"
    );
    let (level, word, name) = {
        let oob = rig.app.world.resource::<OrderOfBattle>();
        let config = rig
            .app
            .world
            .resource::<core_sim::army_config::ArmyConfigHandle>()
            .get();
        (
            oob.get(parent).unwrap().level,
            oob.level_word(parent, &config).to_string(),
            last.chain[0].name.clone(),
        )
    };
    assert_eq!(row.chain[0].unit, parent.0);
    assert_eq!(row.chain[0].level, u32::from(level));
    assert!(level > 0, "the parent is a bigger unit than a Squad");
    assert_eq!(row.chain[0].level_word, word);
    assert_eq!(row.chain[0].name, name);
    assert!(!name.is_empty());
}

#[test]
fn an_own_unit_publishes_its_strength_and_readiness_and_wounds_lower_the_readiness() {
    let mut rig = rival_out();
    let row_of = |rig: &mut Rig| {
        frame_for(&mut rig.app, PLAYER)
            .army
            .iter()
            .find(|row| row.id == rig.mine.0)
            .expect("the unit is on the wire")
            .clone()
    };
    let healthy = row_of(&mut rig);
    assert!(
        healthy.strength > 0,
        "liveness: the Squad is worth something"
    );
    assert!(healthy.readiness > 0.0 && healthy.readiness <= 1.0);
    assert!(!healthy.readiness_word.is_empty());
    assert!(!healthy.near_breaking, "not in a battle");
    rig.app
        .world
        .get_mut::<PopulationCohort>(rig.home)
        .unwrap()
        .wounds
        .add(Scalar::from_u32(3), Scalar::from_u32(3), 3);
    let hurt = row_of(&mut rig);
    assert_eq!(
        hurt.strength, healthy.strength,
        "the wounded stay on the roll"
    );
    assert!(
        hurt.readiness < healthy.readiness,
        "{hurt:?} vs {healthy:?}"
    );
}

#[test]
fn camp_strength_is_published_for_an_own_band_with_a_guard() {
    let mut rig = rig();
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame
        .populations
        .iter()
        .find(|cohort| cohort.band_id == rig.home_id.0)
        .expect("the band's row");
    assert!(row.camp_strength > 0, "{} warriors on the roll", WARRIORS);
    let foreign = frame_for(&mut rig.app, RIVAL);
    let theirs = foreign
        .populations
        .iter()
        .find(|cohort| cohort.band_id == rig.home_id.0);
    assert!(theirs.is_none_or(|row| row.camp_strength == 0));
}

// --- Relief: a unit sent at an army at the gates of its own people's camp defends that camp ----------

/// Turns the rival's army waits at the gates in the relief tests.
const RELIEF_STANDOFF: u32 = 5;
/// Tiles east of the player's home camp where its second camp (the one besieged) stands, and tiles
/// east of that camp the army halts (the standoff radius).
const BESIEGED_TILES: u32 = 2;
const GATES_TILES: u32 = 1;
/// Soldiers in each war party sent in the relief tests, and the militia the home band is set to.
const RELIEF_PARTY: u32 = 3;
const RELIEF_MILITIA: u32 = 9;
/// Soldiers of the rival army and of the home Squad that relieves the besieged camp, so the camp
/// battle is still under way when the late units arrive.
const SIEGE_BODIES: u32 = 200;
const SIEGE_DEFENDERS: u32 = 150;
/// Tiles east of the besieged camp each war party stands on, "already marching": one gets to the
/// camp before the battle opens, one on the turn it opens, one after.
const RELIEF_NEAR: u32 = 4;
const RELIEF_EDGE: u32 = 5;
const RELIEF_FAR: u32 = 9;

/// The player's second camp (the kin band the tribe split off).
fn kin_band(rig: &mut Rig) -> (Entity, BandId) {
    let home_id = rig.home_id;
    let mut query = rig
        .app
        .world
        .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>();
    let (entity, id, _) = query
        .iter(&rig.app.world)
        .find(|(_, id, cohort)| cohort.faction == PLAYER && **id != home_id)
        .expect("the tribe's second camp");
    (entity, *id)
}

/// The rival's army halted at the gates of the player's second camp, with the standoff lengthened
/// and the sides made large. Returns the rig and that camp.
fn army_at_the_gates() -> (Rig, Entity, BandId) {
    let mut rig = rig();
    let mut cfg = (*rig
        .app
        .world
        .resource::<core_sim::CombatConfigHandle>()
        .get())
    .clone();
    cfg.war.standoff_turns = RELIEF_STANDOFF;
    // One round a turn and a break point no loss share reaches while anyone stands: a camp battle
    // between large sides stays under way for the turns the late units take to arrive.
    cfg.battle.rounds_per_turn = 1;
    cfg.battle.break_point_defence = 1.0;
    cfg.battle.break_point_attack = 1.0;
    rig.app
        .world
        .insert_resource(core_sim::CombatConfigHandle::new(std::sync::Arc::new(cfg)));
    let (kin, kin_id) = kin_band(&mut rig);
    let home_camp = position_of(&rig.app, rig.home);
    put_east(&mut rig.app, kin, home_camp, BESIEGED_TILES);
    {
        let mut cohort = rig.app.world.get_mut::<PopulationCohort>(kin).unwrap();
        cohort.working = Scalar::from_f32(2.0 * SIEGE_BODIES as f32);
        cohort.sync_size();
    }
    {
        let mut cohort = rig
            .app
            .world
            .get_mut::<PopulationCohort>(rig.rival)
            .unwrap();
        cohort.working = Scalar::from_f32(2.0 * SIEGE_BODIES as f32);
        cohort.sync_size();
    }
    {
        let mut cohort = rig.app.world.get_mut::<PopulationCohort>(rig.home).unwrap();
        cohort.working = Scalar::from_f32(2.0 * SIEGE_BODIES as f32);
        cohort.sync_size();
    }
    common::army_rig::raise_squad(&mut rig.app.world, RIVAL, SIEGE_BODIES);
    rig.mine = common::army_rig::raise_squad(&mut rig.app.world, PLAYER, SIEGE_DEFENDERS);
    apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        rig.theirs.0,
        kin_id.0,
        None,
        None,
    )
    .expect("the rival unit marches on the second camp");
    begin_march(&mut rig.app, rig.theirs);
    let kin_at = position_of(&rig.app, kin);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    put_east(&mut rig.app, theirs, kin_at, GATES_TILES);
    run_turn(&mut rig.app);
    let phase = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&rig.theirs)
        .and_then(|u| u.march.as_ref())
        .map(|m| m.phase);
    assert!(
        matches!(phase, Some(MarchPhase::AtGates { .. })),
        "liveness: the army stands at the gates, {phase:?}"
    );
    sight(&mut rig.app);
    (rig, kin, kin_id)
}

/// A war party of `band`, made at the army and stood `tiles` east of `camp`, already on the road.
fn party_marching_at(rig: &mut Rig, band: BandId, camp: Entity, tiles: u32) -> UnitId {
    let unit = war_party_at_unit(&mut rig.app, band, RELIEF_PARTY, 0, rig.theirs.0)
        .expect("a war party is sent");
    begin_march(&mut rig.app, unit);
    let at = position_of(&rig.app, camp);
    let party = find_party(&mut rig.app.world, unit).expect("a party");
    put_east(&mut rig.app, party, at, tiles);
    unit
}

/// What a played turn showed of a unit: the turn it was first in a battle, where, and on which
/// side.
type Joined = std::collections::BTreeMap<UnitId, (u32, BattleSite, bool)>;

/// The staged units (the Squad at home first), and what happened to the sent ones.
type ReliefPlay = (Vec<UnitId>, Joined, Rig);

/// Rig the Squad of the home camp and a war party of it already on the road at each of `distances`
/// tiles east of the besieged camp, send the units `pick` takes at the army and
/// play `turns` turns. A war party is made at the army, so it chases from the moment it exists: a
/// test that needs one not to move early leaves it out of `distances`.
fn play_relief(
    distances: &[u32],
    pick: impl Fn(&[UnitId]) -> Vec<UnitId>,
    turns: u32,
) -> ReliefPlay {
    play_relief_at(army_at_the_gates(), distances, pick, turns)
}

/// [`play_relief`] on a siege already staged.
fn play_relief_at(
    (mut rig, kin, _): (Rig, Entity, BandId),
    distances: &[u32],
    pick: impl Fn(&[UnitId]) -> Vec<UnitId>,
    turns: u32,
) -> ReliefPlay {
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = RELIEF_MILITIA;
    let mut units = vec![rig.mine];
    for tiles in distances {
        let home_id = rig.home_id;
        units.push(party_marching_at(&mut rig, home_id, kin, *tiles));
    }
    sight(&mut rig.app);
    let sent = pick(&units);
    for unit in &sent {
        attack(&mut rig.app, *unit, rig.theirs).expect("the unit is sent");
    }
    let mut joined = Joined::new();
    for turn in 1..=turns {
        run_turn(&mut rig.app);
        for unit in &sent {
            if let Some((battle, holds_side)) = group_of(&rig.app, *unit) {
                joined
                    .entry(*unit)
                    .or_insert((turn, battle.site, holds_side));
            }
        }
    }
    (units, joined, rig)
}

/// **A unit that gets to the besieged camp by the turn the battle opens is in the camp battle from
/// its opening round**, on the defending side: a Squad
/// of the tribe's other camp (it assembles first) and war parties already on the road.
#[test]
fn a_relief_in_place_by_the_opening_is_in_the_camp_battle_from_round_one() {
    let (units, joined, rig) = play_relief(
        &[RELIEF_NEAR, RELIEF_EDGE],
        |u| u.to_vec(),
        RELIEF_STANDOFF + 1,
    );
    let opened = joined.values().map(|(turn, ..)| *turn).min().unwrap();
    let battle_turns: Vec<u32> = units.iter().map(|u| joined[u].0).collect();
    for unit in &units {
        let (turn, site, holds_side) = joined[unit];
        assert_eq!(
            turn, opened,
            "every one is in from the first round {battle_turns:?}"
        );
        assert!(matches!(site, BattleSite::Camp(_)), "{site:?}");
        assert!(holds_side, "it stands with the camp");
        assert!(!rig.app.world.resource::<Battles>().by_id.is_empty());
    }
    let battle = group_of(&rig.app, units[0]).unwrap().0;
    assert_eq!(
        battle.rounds_fought, 2,
        "liveness: the battle has fought on past its first round"
    );
    assert!(
        battle.groups.iter().any(|g| g.kind == GroupKind::Militia),
        "the camp's militia stands in it"
    );
}

/// **A camp on water is relieved from the shore beside it**: nobody can stand on it.
#[test]
fn a_relief_beside_a_camp_on_water_stands_with_it() {
    let mut siege = army_at_the_gates();
    let water = position_of(&siege.0.app, siege.1);
    common::flood_tile(&mut siege.0.app.world, water);
    let (units, joined, mut rig) = play_relief_at(
        siege,
        &[RELIEF_NEAR, RELIEF_EDGE],
        |u| u.to_vec(),
        RELIEF_STANDOFF + 1,
    );
    for unit in &units[1..] {
        let party = find_party(&mut rig.app.world, *unit).expect("a party");
        let at = position_of(&rig.app, party);
        assert_ne!(at, water, "it cannot stand on the camp");
        let (_, site, holds_side) = joined.get(unit).copied().expect("the relief fights");
        assert!(matches!(site, BattleSite::Camp(_)), "{site:?}");
        assert!(holds_side, "it stands with the camp");
    }
}

/// **A unit that is late joins the camp battle under way**, after it opened.
#[test]
fn a_late_relief_joins_the_camp_battle_in_progress() {
    let (units, joined, _) = play_relief(&[RELIEF_FAR], |u| u.to_vec(), 12);
    let late = units[1];
    let (opened, ..) = joined[&units[0]];
    let (turn, site, holds_side) = joined.get(&late).copied().expect("it joined a battle");
    assert!(turn > opened, "after the battle opened: {turn} vs {opened}");
    assert!(matches!(site, BattleSite::Camp(_)), "{site:?}");
    assert!(holds_side);
    assert!(turn > RELIEF_STANDOFF, "after the battle opened");
}

/// **A unit that sets out for the camp and finds the army gone from the gates chases it** as any
/// chaser does: here the army is halted waiting on a victory order, so it fights in the open.
#[test]
fn a_relief_whose_target_leaves_the_gates_resumes_the_chase() {
    let (mut rig, kin, _) = army_at_the_gates();
    let home_id = rig.home_id;
    let unit = party_marching_at(&mut rig, home_id, kin, RELIEF_NEAR);
    run_turn(&mut rig.app);
    assert!(
        group_of(&rig.app, unit).is_none(),
        "liveness: not fighting yet"
    );
    let theirs = find_party(&mut rig.app.world, rig.theirs).unwrap();
    let since_turn = rig.app.world.resource::<SimulationTick>().0;
    hold_party(
        &mut rig.app,
        rig.theirs,
        theirs,
        MarchPhase::AwaitingVictory { since_turn },
    );
    let mut fought = None;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if let Some(found) = group_of(&rig.app, unit) {
            fought = Some(found.0);
            break;
        }
    }
    let battle = fought.expect("the relief fights the army it chased");
    assert!(
        matches!(battle.site, BattleSite::Field { .. }),
        "{:?}",
        battle.site
    );
}

/// **The besieged camp's own unit is the camp's sortie**: sent at the army it marches out and fights
/// it in the open.
#[test]
fn a_sortie_from_the_besieged_camp_fights_the_army_in_the_open() {
    let (mut rig, kin, kin_id) = army_at_the_gates();
    rig.app
        .world
        .get_mut::<LaborAllocation>(kin)
        .unwrap()
        .militia = RELIEF_MILITIA;
    let sortie = party_marching_at(&mut rig, kin_id, kin, RELIEF_NEAR);
    sight(&mut rig.app);
    let mut fought = None;
    for _ in 0..RELIEF_STANDOFF {
        run_turn(&mut rig.app);
        if let Some(found) = group_of(&rig.app, sortie) {
            fought = Some(found.0);
            break;
        }
    }
    let battle = fought.expect("the sortie fights the army");
    assert!(
        matches!(battle.site, BattleSite::Field { .. }),
        "{:?}",
        battle.site
    );
}

/// Station `unit` at `band`, as `unit_station` settles it.
fn station_at(rig: &mut Rig, unit: UnitId, band: BandId) {
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&unit)
        .expect("the unit")
        .station = Some(band);
}

/// **"The camp's own" is who stands there**: a unit stationed at the besieged camp is its garrison
/// wherever its home is, so sent at the army it sorties and fights it in the open.
#[test]
fn a_unit_stationed_at_the_besieged_camp_is_its_garrison_and_sorties() {
    let (mut rig, kin, kin_id) = army_at_the_gates();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = RELIEF_MILITIA;
    let home_id = rig.home_id;
    let stationed = party_marching_at(&mut rig, home_id, kin, RELIEF_NEAR);
    station_at(&mut rig, stationed, kin_id);
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("another camp's Squad is sent");
    let oob = rig.app.world.resource::<OrderOfBattle>();
    assert_eq!(
        oob.camp_besieged_by_target_of(stationed),
        None,
        "the garrison is not sent to defend its own camp"
    );
    assert_eq!(
        oob.camp_besieged_by_target_of(rig.mine),
        Some(kin_id),
        "liveness: a unit from another camp is"
    );
    let mut fought = None;
    for _ in 0..RELIEF_STANDOFF {
        run_turn(&mut rig.app);
        if let Some(found) = group_of(&rig.app, stationed) {
            fought = Some(found.0);
            break;
        }
    }
    let battle = fought.expect("the garrison fights the army");
    assert!(
        matches!(battle.site, BattleSite::Field { .. }),
        "{:?}",
        battle.site
    );
}

/// **A unit stationed at another camp is not the besieged camp's own**: sent at the army it walks to
/// the besieged camp and defends it from round one.
#[test]
fn a_unit_stationed_elsewhere_walks_to_the_besieged_camp_and_defends_it() {
    let (mut rig, kin, kin_id) = army_at_the_gates();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = RELIEF_MILITIA;
    let home_id = rig.home_id;
    let away = party_marching_at(&mut rig, home_id, kin, RELIEF_NEAR);
    station_at(&mut rig, away, home_id);
    sight(&mut rig.app);
    assert_eq!(
        rig.app
            .world
            .resource::<OrderOfBattle>()
            .camp_besieged_by_target_of(away),
        Some(kin_id)
    );
    let mut joined = None;
    for _ in 0..=RELIEF_STANDOFF {
        run_turn(&mut rig.app);
        if let Some((battle, holds_side)) = group_of(&rig.app, away) {
            joined = Some((battle.site, holds_side));
            break;
        }
    }
    let (site, holds_side) = joined.expect("the unit joins a battle");
    assert!(matches!(site, BattleSite::Camp(_)), "{site:?}");
    assert!(holds_side, "it stands with the camp");
}

/// **A unit homed at the besieged camp but stationed at another is not that camp's own**: sent at the
/// army it walks to its home camp and defends it from round one, as any relief does (it is not folded
/// in at home while the army stands at the gates).
#[test]
fn a_unit_homed_at_the_besieged_camp_but_stationed_elsewhere_defends_it() {
    let (mut rig, kin, kin_id) = army_at_the_gates();
    {
        let mut cohort = rig.app.world.get_mut::<PopulationCohort>(kin).unwrap();
        cohort
            .stores
            .add_food("dry", Scalar::from_f32(2.0 * SIEGE_BODIES as f32 * 40.0));
    }
    rig.app
        .world
        .get_mut::<LaborAllocation>(kin)
        .unwrap()
        .militia = RELIEF_MILITIA;
    let home_id = rig.home_id;
    let away = party_marching_at(&mut rig, kin_id, kin, RELIEF_NEAR);
    station_at(&mut rig, away, home_id);
    sight(&mut rig.app);
    assert_eq!(
        rig.app
            .world
            .resource::<OrderOfBattle>()
            .camp_besieged_by_target_of(away),
        Some(kin_id),
        "stationed elsewhere, it is not exempt"
    );
    let mut joined = None;
    for _ in 0..=RELIEF_STANDOFF {
        run_turn(&mut rig.app);
        if let Some((battle, holds_side)) = group_of(&rig.app, away) {
            joined = Some((battle.site, holds_side));
            break;
        }
    }
    let (site, holds_side) = joined.expect("the unit joins a battle");
    assert!(matches!(site, BattleSite::Camp(_)), "{site:?}");
    assert!(holds_side, "it stands with the camp");
}

// ---- muster points and the muster group (#987) -----------------------------------------------------

/// Hexes east of the camp where the group gathers.
const MUSTER_TILES: u32 = 3;
/// Hexes east of the camp where the second unit's party starts, so it arrives after the Squad.
const SECOND_START_TILES: u32 = 8;
/// Heads in the second unit (a war party).
const SECOND_HEADS: u32 = 2;
/// Turns enough for any walk in the muster tests.
const MUSTER_TURNS: u32 = 12;

fn war_step(app: &mut App) {
    app.world.run_system_once(core_sim::war::advance_war);
}

fn muster_attack(app: &mut App, unit: UnitId, enemy: UnitId, hex: UVec2) -> Result<(), String> {
    apply_unit_attack(
        &mut app.world,
        PLAYER,
        unit.0,
        enemy.0,
        Some((hex.x, hex.y)),
    )
    .map(|_| ())
    .map_err(|refusal| refusal.to_string())
}

/// The player's Squad and a war party, both ordered at the rival army with the same muster hex; the
/// Squad stands at camp, the war party's party is further out, and both are on the road.
fn muster_group() -> (Rig, UnitId, UVec2) {
    let mut rig = rival_out();
    sight(&mut rig.app);
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = SECOND_HEADS;
    let second = apply_war_party(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        SECOND_HEADS,
        0,
        rig.theirs.0,
        None,
    )
    .expect("a war party goes out")
    .unit;
    let camp = position_of(&rig.app, rig.home);
    let hex = east_of(&rig.app, camp, MUSTER_TILES);
    muster_attack(&mut rig.app, rig.mine, rig.theirs, hex).expect("the Squad is sent to muster");
    muster_attack(&mut rig.app, second, rig.theirs, hex).expect("the war party is sent to muster");
    begin_march(&mut rig.app, rig.mine);
    begin_march(&mut rig.app, second);
    let party = find_party(&mut rig.app.world, second).expect("a party");
    put_east(&mut rig.app, party, camp, SECOND_START_TILES);
    (rig, second, hex)
}

fn party_at(rig: &mut Rig, unit: UnitId) -> UVec2 {
    let party = find_party(&mut rig.app.world, unit).expect("a party");
    position_of(&rig.app, party)
}

fn status_of(app: &App, unit: UnitId) -> &'static str {
    march_of(app, unit).expect("away").status_word()
}

#[test]
fn the_first_unit_waits_mustering_until_the_second_arrives_then_both_set_off_together() {
    let (mut rig, second, hex) = muster_group();
    let mine = rig.mine;
    assert_eq!(status_of(&rig.app, mine), "mustering");
    let mut waited = false;
    let mut released = false;
    for _ in 0..MUSTER_TURNS {
        let first_there = party_at(&mut rig, mine) == hex;
        let second_there = party_at(&mut rig, second) == hex;
        war_step(&mut rig.app);
        let (a, b) = (
            march_of(&rig.app, mine).expect("away"),
            march_of(&rig.app, second).expect("away"),
        );
        if first_there && !second_there {
            waited = true;
            assert_eq!(a.status_word(), "mustering", "the first waits");
            assert!(a.muster.is_some() && b.muster.is_some());
        }
        if a.muster.is_none() || b.muster.is_none() {
            assert!(
                first_there && second_there,
                "released only once both stood on the hex"
            );
            assert!(a.muster.is_none() && b.muster.is_none(), "together");
            released = true;
            break;
        }
    }
    assert!(waited, "liveness: the first unit stood and waited");
    assert!(released, "liveness: the group set off");
    // The released units stepped off the hex the same turn.
    assert_ne!(party_at(&mut rig, mine), hex, "the first marches on");
    assert_ne!(party_at(&mut rig, second), hex, "the second marches on");
    assert_eq!(status_of(&rig.app, mine), "marching");
}

#[test]
fn a_unit_whose_order_changes_leaves_the_group() {
    let (mut rig, second, hex) = muster_group();
    let mine = rig.mine;
    for _ in 0..MUSTER_TURNS {
        war_step(&mut rig.app);
        if party_at(&mut rig, mine) == hex {
            break;
        }
    }
    assert_eq!(status_of(&rig.app, rig.mine), "mustering");
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame.army.iter().find(|u| u.id == rig.mine.0).expect("row");
    assert!(row.has_muster);
    assert_eq!((row.muster_x, row.muster_y), (hex.x, hex.y));
    assert_eq!((row.muster_in, row.muster_of), (1, 2));
    core_sim::army::march::apply_unit_recall(&mut rig.app.world, PLAYER, second.0)
        .expect("the war party is recalled");
    assert!(march_of(&rig.app, second).unwrap().muster.is_none());
    // The Squad is a group of one now and sets off the next step.
    war_step(&mut rig.app);
    assert!(march_of(&rig.app, rig.mine).unwrap().muster.is_none());
}

#[test]
fn an_army_out_of_sight_at_set_off_is_headed_for_where_it_was_last_reported() {
    let (mut rig, second, hex) = muster_group();
    let mine = rig.mine;
    // The group gathers, then the army walks off to the far east where nobody sees it.
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let camp = position_of(&rig.app, rig.home);
    for _ in 0..MUSTER_TURNS {
        war_step(&mut rig.app);
        if party_at(&mut rig, mine) == hex && party_at(&mut rig, second) == hex {
            break;
        }
    }
    put_east(&mut rig.app, theirs, camp, FAR_TILES);
    sight(&mut rig.app);
    assert!(
        !sighted(&rig.app, PLAYER, rig.theirs),
        "liveness: out of sight"
    );
    let reported = rig
        .app
        .world
        .resource::<SightedArmies>()
        .last_reported_tile(PLAYER, rig.theirs)
        .expect("a last report");
    assert_eq!(reported, camp, "the last report is where it was last seen");
    war_step(&mut rig.app);
    let march = march_of(&rig.app, rig.mine).unwrap();
    assert!(march.muster.is_none() && march.by_report, "{march:?}");
    for _ in 0..MUSTER_TURNS {
        war_step(&mut rig.app);
    }
    assert_eq!(party_at(&mut rig, mine), camp, "it went to the report");
    assert_eq!(status_of(&rig.app, rig.mine), "arrived", "and holds there");
}

#[test]
fn a_muster_hex_off_the_map_is_refused_and_the_order_carries_the_hex_not_the_point() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    let grid = rig
        .app
        .world
        .resource::<core_sim::SimulationConfig>()
        .grid_size;
    let refusal = apply_unit_attack(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.theirs.0,
        Some((grid.x, 0)),
    )
    .unwrap_err()
    .to_string();
    assert!(refusal.contains("off the map"), "{refusal}");
    // A point removed after the order was given does not change the order.
    let camp = position_of(&rig.app, rig.home);
    let hex = east_of(&rig.app, camp, MUSTER_TILES);
    core_sim::army::muster::apply_muster_add(&mut rig.app.world, PLAYER, hex.x, hex.y, "Ford")
        .expect("added");
    muster_attack(&mut rig.app, rig.mine, rig.theirs, hex).expect("sent");
    core_sim::army::muster::apply_muster_remove(&mut rig.app.world, PLAYER, 1).expect("removed");
    assert_eq!(march_of(&rig.app, rig.mine).unwrap().muster, Some(hex));
}

#[test]
fn the_four_muster_verbs_edit_the_list_and_refuse_what_they_should() {
    use core_sim::army::muster::{
        apply_muster_add, apply_muster_default, apply_muster_remove, apply_muster_rename,
    };
    let mut rig = rig();
    let world = &mut rig.app.world;
    let grid = world.resource::<core_sim::SimulationConfig>().grid_size;
    let config = core_sim::army_config::ArmyConfig::builtin();
    apply_muster_add(world, PLAYER, 3, 4, "  Ford camp ").expect("added");
    apply_muster_add(world, PLAYER, 5, 6, "Ridge").expect("added");
    let book = world.resource::<OrderOfBattle>().muster[&PLAYER].clone();
    assert_eq!(book.points[0].name, "Ford camp", "trimmed");
    assert_eq!((book.points[0].id, book.points[1].id), (1, 2));
    assert_eq!(book.default, None, "no default: mustering is off");
    for (x, y, name) in [(grid.x, 0, "Off"), (0, grid.y, "Off"), (1, 1, "   ")] {
        assert!(
            apply_muster_add(world, PLAYER, x, y, name).is_err(),
            "{x},{y},{name}"
        );
    }
    let long = "x".repeat(config.muster_name_max_chars as usize + 1);
    assert!(apply_muster_add(world, PLAYER, 1, 1, &long).is_err());
    apply_muster_default(world, PLAYER, Some(2)).expect("default set");
    assert!(apply_muster_default(world, PLAYER, Some(9)).is_err());
    apply_muster_rename(world, PLAYER, 2, "High ridge").expect("renamed");
    assert!(apply_muster_rename(world, PLAYER, 9, "Nope").is_err());
    assert!(apply_muster_rename(world, PLAYER, 2, "").is_err());
    apply_muster_remove(world, PLAYER, 2).expect("removed the default");
    let book = world.resource::<OrderOfBattle>().muster[&PLAYER].clone();
    assert_eq!(book.default, None, "removing the default clears it");
    assert_eq!(book.points.len(), 1);
    assert!(apply_muster_remove(world, PLAYER, 2).is_err(), "gone");
    // Ids are never reused.
    apply_muster_add(world, PLAYER, 7, 7, "New").expect("added");
    assert_eq!(
        world.resource::<OrderOfBattle>().muster[&PLAYER].points[1].id,
        3
    );
    // The cap.
    for i in 0..config.muster_points_max {
        let _ = apply_muster_add(world, PLAYER, 1, 1, &format!("P{i}"));
    }
    assert_eq!(
        world.resource::<OrderOfBattle>().muster[&PLAYER]
            .points
            .len(),
        config.muster_points_max as usize
    );
    assert!(apply_muster_add(world, PLAYER, 1, 1, "Over").is_err());
    // Another people's list is its own.
    assert!(!world
        .resource::<OrderOfBattle>()
        .muster
        .contains_key(&RIVAL));
}

#[test]
fn muster_points_and_the_default_survive_a_checkpoint_and_reach_the_wire_with_their_walks() {
    use core_sim::army::muster::{apply_muster_add, apply_muster_default};
    let mut rig = rig();
    let camp = position_of(&rig.app, rig.home);
    let hex = east_of(&rig.app, camp, MUSTER_TILES);
    apply_muster_add(&mut rig.app.world, PLAYER, hex.x, hex.y, "Ford").expect("added");
    apply_muster_default(&mut rig.app.world, PLAYER, Some(1)).expect("default");
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app.world.resource_mut::<OrderOfBattle>().muster.clear();
    restore_sim_state(&mut rig.app.world, &checkpoint);
    let book = rig.app.world.resource::<OrderOfBattle>().muster[&PLAYER].clone();
    assert_eq!((book.points.len(), book.default), (1, Some(1)));
    let frame = frame_for(&mut rig.app, PLAYER);
    assert_eq!(frame.muster_points.len(), 1);
    let point = &frame.muster_points[0];
    assert_eq!(
        (point.id, point.name.as_str(), point.x, point.y),
        (1, "Ford", hex.x, hex.y)
    );
    assert!(point.is_default);
    let walk = frame
        .muster_walks
        .iter()
        .find(|w| w.unit == rig.mine.0)
        .expect("a walk row for the Squad");
    let pace = rig
        .app
        .world
        .resource::<core_sim::MovementConfigHandle>()
        .get()
        .pace
        .on_foot;
    let turns = (MUSTER_TILES * core_sim::travel::TRAVEL_UNITS_PER_HEX).div_ceil(pace);
    assert_eq!((walk.point, walk.turns), (1, turns));
    assert!(
        frame_for(&mut rig.app, RIVAL).muster_points.is_empty(),
        "viewer-scoped"
    );
}

// --- A unit with no fit soldier never fights, chases or is sent ---------------------------------

/// Wound `people` of the cohort on `entity`, every one of them a warrior.
fn wound_warriors(app: &mut App, entity: Entity, people: u32) {
    let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
    cohort.apply_wounded(
        Scalar::from_u32(people),
        Scalar::from_u32(people),
        WOUND_TURNS,
    );
}

fn phase_of(app: &App, unit: UnitId) -> Option<MarchPhase> {
    app.world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|u| u.march.as_ref().map(|m| m.phase))
}

#[test]
fn an_all_wounded_chaser_opens_no_battle_and_goes_home() {
    let mut rig = staged_chase();
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    wound_warriors(&mut rig.app, mine, DRAFTED);
    run_turn(&mut rig.app);
    assert_eq!(phase_of(&rig.app, rig.mine), Some(MarchPhase::Returning));
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        let fought_by_mine = rig
            .app
            .world
            .resource::<Battles>()
            .by_id
            .values()
            .any(|b| b.groups.iter().any(|g| g.unit == Some(rig.mine)));
        assert!(!fought_by_mine, "an all-wounded unit never fights");
    }
}

#[test]
fn an_all_wounded_unit_arrived_at_a_camp_opens_no_battle_and_goes_home() {
    let mut rig = rival_out();
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    wound_warriors(&mut rig.app, theirs, DRAFTED);
    hold_party(&mut rig.app, rig.theirs, theirs, MarchPhase::Arrived);
    run_turn(&mut rig.app);
    let home_id = rig.home_id;
    assert!(
        rig.app
            .world
            .resource::<Battles>()
            .by_id
            .values()
            .all(|b| b.site.camp() != Some(home_id)),
        "no camp battle opens with nobody fit to fight"
    );
    assert_eq!(phase_of(&rig.app, rig.theirs), Some(MarchPhase::Returning));
}

#[test]
fn unit_attack_refuses_a_unit_with_every_soldier_wounded() {
    // An away unit being retargeted.
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the chase begins");
    begin_march(&mut rig.app, rig.mine);
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    wound_warriors(&mut rig.app, mine, DRAFTED);
    let refusal = attack(&mut rig.app, rig.mine, rig.theirs).unwrap_err();
    assert!(
        refusal.contains("every soldier in that unit is wounded"),
        "{refusal}"
    );

    // A home Squad whose soldiers are all wounded.
    let mut rig = rival_out();
    sight(&mut rig.app);
    wound_warriors(&mut rig.app, rig.home, DRAFTED);
    let refusal = attack(&mut rig.app, rig.mine, rig.theirs).unwrap_err();
    assert!(
        refusal.contains("every soldier in that unit is wounded"),
        "{refusal}"
    );
    assert!(find_party(&mut rig.app.world, rig.mine).is_none());

    // One fit soldier is enough.
    let mut rig = rival_out();
    sight(&mut rig.app);
    wound_warriors(&mut rig.app, rig.home, DRAFTED - 1);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("a unit with one fit soldier is sent");
}

// --- A march or attack order replaces a station walk ---------------------------------------------

/// Hexes east of the camp the guard's kin band is moved to, so a walk to it takes turns.
const KIN_TILES: u32 = 8;
/// Turns a station walk is left to run before the order replaces it.
const WALK_TURNS_RUN: u32 = 2;

/// The rig with its guard Squad mid-walk to the far kin band; returns the kin band, its pre-walk
/// band and where the guard stands now.
fn rig_mid_walk() -> (Rig, BandId, UVec2) {
    let mut rig = rival_out();
    let kin = {
        let mut query = rig.app.world.query::<(&BandId, &PopulationCohort)>();
        query
            .iter(&rig.app.world)
            .find(|(id, c)| c.faction == PLAYER && **id != rig.home_id && **id != rig.rival_id)
            .map(|(id, _)| *id)
            .expect("the guard's kin band")
    };
    let kin_entity = find_band(&mut rig.app, kin);
    let camp = position_of(&rig.app, rig.home);
    let far = east_of(&rig.app, camp, KIN_TILES);
    put(&mut rig.app, kin_entity, far);
    core_sim::army::orders::apply_unit_station(&mut rig.app.world, PLAYER, rig.mine.0, kin.0)
        .expect("the guard sets out for its kin band");
    for _ in 0..WALK_TURNS_RUN {
        run_turn(&mut rig.app);
    }
    sight(&mut rig.app);
    let walk = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&rig.mine)
        .and_then(|u| u.station_walk.clone())
        .expect("the guard is still walking");
    let at = walk.at;
    assert_ne!(at, camp, "the walk has left the camp");
    assert_ne!(at, far, "the walk has not arrived");
    (rig, kin, at)
}

fn assert_set_out_from_the_walk(rig: &mut Rig, at: UVec2) {
    let unit = rig.app.world.resource::<OrderOfBattle>().units[&rig.mine].clone();
    assert_eq!(unit.station_walk, None, "the order replaced the walk");
    assert_eq!(
        unit.station, None,
        "the unit keeps the station it set out from"
    );
    let party = find_party(&mut rig.app.world, rig.mine).expect("the party set out");
    assert_eq!(
        position_of(&rig.app, party),
        at,
        "it sets out from where the walk had got to"
    );
}

#[test]
fn an_attack_order_replaces_a_station_walk_and_sets_out_from_the_walk_position() {
    let (mut rig, _kin, at) = rig_mid_walk();
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the walking unit is sent at the army");
    assert_set_out_from_the_walk(&mut rig, at);
}

#[test]
fn a_march_order_replaces_a_station_walk_and_sets_out_from_the_walk_position() {
    let (mut rig, _kin, at) = rig_mid_walk();
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the walking unit marches on the camp");
    assert_set_out_from_the_walk(&mut rig, at);
}

// --- A launch takes only the fit soldiers --------------------------------------------------------

/// Soldiers of the drafted Squad wounded before it is sent, and the turns their wounds take to heal.
const LAUNCH_WOUNDED: u32 = 3;
const LAUNCH_WOUND_TURNS: u32 = 4;

/// Squad A's soldiers and wounded, and Squad B's soldiers (all fit), at one band.
const SQUAD_A: u32 = 5;
const SQUAD_A_WOUNDED: u32 = 4;
const SQUAD_B: u32 = 3;

#[test]
fn a_launched_squads_wounded_left_home_are_not_dealt_to_the_squad_still_there() {
    let mut rig = rival_out();
    // Grow the guard one size up so it can hold two Squads.
    let config = rig
        .app
        .world
        .resource::<core_sim::army_config::ArmyConfigHandle>()
        .get();
    for _ in 0..config.battles_per_size {
        rig.app
            .world
            .resource_mut::<OrderOfBattle>()
            .register_battle(PLAYER, &config);
    }
    sync_order_of_battle_world(&mut rig.app.world);
    let guard = rig.mine.0;
    let a = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|u| u.parent == Some(UnitId(guard)) && u.holds_soldiers())
        .expect("the grown guard's 1st Squad")
        .id;
    let b = core_sim::army::orders::apply_unit_new(&mut rig.app.world, PLAYER, guard)
        .expect("a second Squad")
        .unit;
    core_sim::army::orders::apply_unit_resize(&mut rig.app.world, PLAYER, a.0, SQUAD_A)
        .expect("A resized");
    core_sim::army::orders::apply_unit_resize(&mut rig.app.world, PLAYER, b.0, SQUAD_B)
        .expect("B resized");
    // The levy stands both Squads and the guard's headquarters in full.
    let home = rig.app.world.resource::<OrderOfBattle>().units[&a]
        .band
        .expect("A's home band");
    let headquarters = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .headquarters_want_at(home);
    common::army_rig::set_soldiers(
        &mut rig.app.world,
        rig.home,
        SQUAD_A + SQUAD_B + headquarters,
    );
    sight(&mut rig.app);
    rig.app
        .world
        .get_mut::<PopulationCohort>(rig.home)
        .unwrap()
        .apply_wounded(
            Scalar::from_u32(SQUAD_A_WOUNDED),
            Scalar::from_u32(SQUAD_A_WOUNDED),
            LAUNCH_WOUND_TURNS,
        );

    // A's fit soldier goes; its four wounded stay on the band's Warrior row.
    attack(&mut rig.app, a, rig.theirs).expect("A's one fit soldier is sent");
    assert_eq!(
        rig.app.world.resource::<OrderOfBattle>().units[&a].sent,
        SQUAD_A - SQUAD_A_WOUNDED
    );

    // B is all fit: the snapshot reads no wounded and a launch sends its whole want.
    let frame = frame_for(&mut rig.app, PLAYER);
    let row = frame.army.iter().find(|u| u.id == b.0).expect("B's row");
    assert_eq!(row.warriors, SQUAD_B);
    assert_eq!(row.wounded, 0, "A's wounded are not B's");
    attack(&mut rig.app, b, rig.theirs)
        .expect("B is not refused: its wounded share is A's, not its own");
    assert_eq!(
        rig.app.world.resource::<OrderOfBattle>().units[&b].sent,
        SQUAD_B,
        "B sends every soldier it has"
    );
}

#[test]
fn a_launch_takes_the_fit_soldiers_and_the_wounded_stay_home_and_heal() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    {
        let mut cohort = rig.app.world.get_mut::<PopulationCohort>(rig.home).unwrap();
        cohort.apply_wounded(
            Scalar::from_u32(LAUNCH_WOUNDED),
            Scalar::from_u32(LAUNCH_WOUNDED),
            LAUNCH_WOUND_TURNS,
        );
    }
    let before = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home)
        .unwrap()
        .wounds
        .clone();
    let row_before = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the fit soldiers are sent");
    let fit = DRAFTED - LAUNCH_WOUNDED;
    let party = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let party_cohort = rig.app.world.get::<PopulationCohort>(party).unwrap();
    assert_eq!(
        party_cohort.work_pool(),
        fit,
        "the party is the fit soldiers"
    );
    assert!(
        party_cohort.wounds.is_clear(),
        "the party starts with no wounds"
    );
    assert_eq!(
        rig.app.world.resource::<OrderOfBattle>().units[&rig.mine].sent,
        fit
    );
    let home = rig.app.world.get::<PopulationCohort>(rig.home).unwrap();
    assert_eq!(
        home.wounds, before,
        "the home band keeps its wounds and their clocks"
    );
    let row_after = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    assert_eq!(
        row_before - row_after,
        fit,
        "only the fit left the Warrior row"
    );

    // Recalled, folded home and healed, the Squad is whole again through the levy.
    core_sim::army::march::apply_unit_recall(&mut rig.app.world, PLAYER, rig.mine.0)
        .expect("recalled");
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if march_of(&rig.app, rig.mine).is_none() {
            break;
        }
    }
    assert!(march_of(&rig.app, rig.mine).is_none(), "folded home");
    let at_fold = rig.app.world.get::<PopulationCohort>(rig.home).unwrap();
    assert!(
        at_fold.wounds.wounded_warriors().to_f32() >= LAUNCH_WOUNDED as f32 - 0.5,
        "the wounded were not healed in transit: their clock ran at home"
    );
    for _ in 0..(LAUNCH_WOUND_TURNS + 2) {
        run_turn(&mut rig.app);
    }
    sync_order_of_battle_world(&mut rig.app.world);
    let home = rig.app.world.get::<PopulationCohort>(rig.home).unwrap();
    assert!(
        home.wounds.wounded_warriors().to_f32() < 0.5,
        "the wounds healed"
    );
    // The fit heads folded back as workers and the Squad is home with its want unchanged, so the
    // levy row is asked for the whole Squad again (how many of them it staffs on a given turn is
    // the levy budget's call, which this fixture's labor rows move turn to turn).
    assert!(find_party(&mut rig.app.world, rig.mine).is_none());
    let unit = &rig.app.world.resource::<OrderOfBattle>().units[&rig.mine];
    assert_eq!(unit.warriors, DRAFTED, "the Squad's want is unchanged");
    assert_eq!(unit.sent, 0, "nobody of the Squad is out");
    assert!(!unit.is_away());
    let want = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .assignments
        .iter()
        .find(|a| a.target == LaborTarget::Warrior)
        .and_then(|a| a.max_workers);
    assert_eq!(want, Some(DRAFTED), "the levy row asks for the whole Squad");
}

// ---- Headquarters as a target -------------------------------------------------------------------

/// Turns a chaser set down a few hexes from its quarry has to reach it.
const CLOSING_TURNS: u32 = 5;
/// Hexes past the rival camp a headquarters stands before it is ordered back.
const HQ_OUT: u32 = 2;

/// The rig with the rival's guard grown a size: a headquarters over its 1st Squad. The headquarters'
/// unit is `theirs`; the Squad is returned.
fn rival_headquarters() -> (Rig, UnitId) {
    let mut rig = rig();
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .learned
        .insert(RIVAL, 1);
    sync_order_of_battle_world(&mut rig.app.world);
    let squad = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .soldier_units_under(rig.theirs)[0];
    (rig, squad)
}

/// Set the rival's headquarters down at `at`, to stay there.
fn stand_headquarters(rig: &mut Rig, at: UVec2) {
    let mut oob = rig.app.world.resource_mut::<OrderOfBattle>();
    let held = oob
        .units
        .get_mut(&rig.theirs)
        .and_then(|unit| unit.headquarters.as_mut())
        .expect("the rival's headquarters");
    held.tile = at;
    held.goal = HeadquartersGoal::Hex(at);
}

fn overruns(app: &App) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.kind == CommandEventKind::HeadquartersOverrun)
        .count()
}

/// The player's unit sent with `unit_attack` at the rival headquarters it sights, then set down a
/// few hexes short of where the headquarters stands.
fn attack_the_headquarters(rig: &mut Rig) -> UVec2 {
    let camp = position_of(&rig.app, rig.home);
    let at = east_of(&rig.app, camp, FAR_TILES);
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches");
    begin_march(&mut rig.app, rig.mine);
    let party = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let beside = east_of(&rig.app, at, 1);
    put(&mut rig.app, party, beside);
    stand_headquarters(rig, at);
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, hq_key(rig.theirs)).expect("the headquarters is sighted");
    begin_march(&mut rig.app, rig.mine);
    let short = east_of(&rig.app, at, CLOSING_TURNS - 2);
    put(&mut rig.app, party, short);
    at
}

#[test]
fn a_unit_sent_at_a_guarded_headquarters_fights_the_guard() {
    let (mut rig, squad) = rival_headquarters();
    apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        squad.0,
        rig.home_id.0,
        None,
        None,
    )
    .expect("the guard Squad goes out");
    let at = attack_the_headquarters(&mut rig);
    // The guard stands still on the headquarters' hex, holding a camp it took there.
    let guard_party = find_party(&mut rig.app.world, squad).expect("the guard's party");
    put(&mut rig.app, guard_party, at);
    let since_turn = rig.app.world.resource::<SimulationTick>().0;
    hold_party(
        &mut rig.app,
        squad,
        guard_party,
        MarchPhase::AwaitingVictory { since_turn },
    );

    let mut fought = None;
    for _ in 0..CLOSING_TURNS {
        run_turn(&mut rig.app);
        fought = field_battle(&rig.app);
        if fought.is_some() {
            break;
        }
        assert_eq!(overruns(&rig.app), 0, "guarded");
    }
    let battle = fought.expect("a field battle with the guard");
    for unit in [rig.mine, squad] {
        assert!(battle.groups.iter().any(|g| g.unit == Some(unit)));
    }
}

#[test]
fn a_unit_sent_at_an_unguarded_headquarters_overruns_it() {
    let (mut rig, _) = rival_headquarters();
    attack_the_headquarters(&mut rig);
    for _ in 0..CLOSING_TURNS {
        run_turn(&mut rig.app);
        if overruns(&rig.app) > 0 {
            break;
        }
    }
    assert!(overruns(&rig.app) > 0, "the headquarters is overrun");
    assert!(field_battle(&rig.app).is_none(), "nothing guarded it");
    assert!(
        rig.app
            .world
            .resource::<core_sim::Hostilities>()
            .is_hostile(PLAYER, RIVAL),
        "an overrun is an attack, so the two peoples are hostile"
    );
}

/// The player's unit chasing the rival headquarters beyond the rival camp, which is then ordered
/// back into that camp. `from_a_march` sends the chaser off a march on the camp; else it is sent
/// from home. Returns the rig once the headquarters has had time to walk in.
fn chase_back_to_camp(from_a_march: bool) -> Rig {
    let (mut rig, _) = rival_headquarters();
    let camp = position_of(&rig.app, rig.home);
    let rival_at = east_of(&rig.app, camp, CAMP_TILES);
    put(&mut rig.app, rig.rival, rival_at);
    let beside = east_of(&rig.app, camp, 1);
    if from_a_march {
        apply_unit_march(
            &mut rig.app.world,
            PLAYER,
            rig.mine.0,
            rig.rival_id.0,
            None,
            None,
        )
        .expect("the player unit marches at the rival camp");
        begin_march(&mut rig.app, rig.mine);
    }
    stand_headquarters(&mut rig, beside);
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, hq_key(rig.theirs)).expect("the headquarters is sighted");
    begin_march(&mut rig.app, rig.mine);
    let out = east_of(&rig.app, rival_at, HQ_OUT);
    stand_headquarters(&mut rig, out);
    let party = find_party(&mut rig.app.world, rig.mine).expect("a party");
    let behind = east_of(&rig.app, out, CLOSING_TURNS);
    put(&mut rig.app, party, behind);
    apply_unit_headquarters(
        &mut rig.app.world,
        RIVAL,
        rig.theirs.0,
        HeadquartersOrder::Band(rig.rival_id),
    )
    .expect("ordered back to its camp");
    for _ in 0..=HQ_OUT {
        run_turn(&mut rig.app);
    }
    let held = rig.app.world.resource::<OrderOfBattle>().units[&rig.theirs]
        .headquarters
        .clone()
        .expect("the headquarters");
    assert_eq!(held.tile, rival_at, "it walked back in");
    assert_eq!(overruns(&rig.app), 0);
    rig
}

#[test]
fn a_chaser_of_a_headquarters_back_in_its_camp_goes_home() {
    let rig = chase_back_to_camp(false);
    let march = march_of(&rig.app, rig.mine).expect("still away");
    assert_eq!(march.phase, MarchPhase::Returning);
}

#[test]
fn a_chaser_turned_aside_at_a_headquarters_resumes_its_camp_when_that_goes_in() {
    let rig = chase_back_to_camp(true);
    let march = march_of(&rig.app, rig.mine).expect("still away");
    assert_eq!(march.target, MarchTarget::Band(rig.rival_id));
    assert!(march.resume.is_none());
    assert_ne!(march.phase, MarchPhase::Returning);
}

// --- The chased army got away: told the turn it folded -------------------------------------------

/// The `army_got_away` rows a people has, as `(tick, label, detail)`.
fn got_away(app: &App, people: FactionId) -> Vec<(u64, String, String)> {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == CommandEventKind::ArmyGotAway && e.faction == people)
        .map(|e| {
            (
                e.tick,
                e.label.clone(),
                e.detail.clone().unwrap_or_default(),
            )
        })
        .collect()
}

/// The rows a people has of `kind` whose detail carries `needle`.
fn rows_with(app: &App, kind: CommandEventKind, people: FactionId, needle: &str) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| {
            e.kind == kind
                && e.faction == people
                && e.detail.as_deref().is_some_and(|d| d.contains(needle))
        })
        .count()
}

/// The rival's unit marches out and is chased by the player's, then stands on its own camp with a
/// recall waiting for it: the next turn folds it home.
fn enemy_about_to_fold() -> Rig {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the chase begins");
    begin_march(&mut rig.app, rig.mine);
    let camp = position_of(&rig.app, rig.rival);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    put(&mut rig.app, theirs, camp);
    put_east(&mut rig.app, mine, camp, GAP);
    rig
}

fn recall(app: &mut App, unit: UnitId, people: FactionId) {
    core_sim::army::march::apply_unit_recall(&mut app.world, people, unit.0)
        .expect("the unit is recalled");
}

/// **THE PLAYTEST**: the chased unit holds a source, is recalled and folds into its camp the same
/// turn. The chaser's people hear of it that turn, once, and the chaser is already turned for home.
#[test]
fn a_chased_army_that_folds_is_told_the_turn_it_did_and_the_chaser_turns_home() {
    let mut rig = enemy_about_to_fold();
    // The chased unit holds a source of the player's people near its camp.
    {
        let mut order = rig.app.world.resource_mut::<OrderOfBattle>();
        let march = order
            .units
            .get_mut(&rig.theirs)
            .and_then(|u| u.march.as_mut())
            .unwrap();
        march.target = MarchTarget::Source {
            faction: PLAYER,
            source: core_sim::SourceRef::tile(UVec2::new(1, 1)),
        };
        march.phase = MarchPhase::HoldingSource { since_turn: 0 };
    }
    recall(&mut rig.app, rig.theirs, RIVAL);
    let turn = rig.app.world.resource::<SimulationTick>().0;
    run_turn(&mut rig.app);
    let rows = got_away(&rig.app, PLAYER);
    assert_eq!(rows.len(), 1, "exactly one row: {rows:?}");
    let (tick, label, detail) = &rows[0];
    assert!(
        detail.starts_with(&format!(
            "status=fell_back unit={} enemy_unit={} against={} fought=0 next=home",
            rig.mine.0, rig.theirs.0, RIVAL.0
        )),
        "{detail}"
    );
    assert!(detail.contains(" x=") && detail.contains(" y="), "{detail}");
    assert!(
        detail.ends_with(&format!(
            "enemy_name={} unit_name={}",
            label.split(" of Faction").next().unwrap().replace(' ', "_"),
            label.rsplit("before ").next().unwrap().replace(' ', "_")
        )),
        "the two names ride last, spaces as underscores: {detail}"
    );
    assert!(
        label.contains("of Faction 1 fell back before"),
        "label: {label}"
    );
    assert_eq!(*tick, turn, "stamped with the turn the enemy folded");
    assert!(
        got_away(&rig.app, RIVAL).is_empty(),
        "told to the chaser alone"
    );
    assert_eq!(
        march_of(&rig.app, rig.mine).map(|m| m.phase),
        Some(MarchPhase::Returning),
        "the chaser is turned home the same turn"
    );
    run_turn(&mut rig.app);
    assert_eq!(got_away(&rig.app, PLAYER).len(), 1, "no second row");
}

/// **A war party is deleted when it folds**, yet its line still names it.
#[test]
fn a_war_party_that_folds_still_names_itself() {
    let mut rig = rig();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.rival)
        .unwrap()
        .militia = 2;
    let party_unit = apply_war_party(
        &mut rig.app.world,
        RIVAL,
        rig.rival_id.0,
        2,
        rig.home_id.0,
        0,
        None,
    )
    .expect("a war party goes out")
    .unit;
    begin_march(&mut rig.app, party_unit);
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, party_unit).expect("the chase begins");
    begin_march(&mut rig.app, rig.mine);
    let camp = position_of(&rig.app, rig.rival);
    let theirs = find_party(&mut rig.app.world, party_unit).expect("a party");
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    put(&mut rig.app, theirs, camp);
    put_east(&mut rig.app, mine, camp, GAP);
    // The name the sighting publishes is the one every line uses: `<band name> war party`, never the
    // band's number.
    let published = entry(&rig.app, party_unit)
        .expect("the war party is sighted")
        .name;
    let numbered = format!("Band {} war party", rig.rival_id.0);
    assert_ne!(published, numbered, "the band has a real name");
    assert_eq!(
        core_sim::warn_soldiers::unit_label(&rig.app.world, party_unit),
        published,
        "the feed's label is the sighting's name (scatter and hold lines read it)"
    );
    recall(&mut rig.app, party_unit, RIVAL);
    run_turn(&mut rig.app);
    let rows = got_away(&rig.app, PLAYER);
    assert_eq!(rows.len(), 1, "{rows:?}");
    assert!(rows[0].2.starts_with("status=fell_back"), "{}", rows[0].2);
    assert!(rows[0].1.contains(&published), "{}", rows[0].1);
    assert!(
        rows[0]
            .2
            .contains(&format!("enemy_name={}", published.replace(' ', "_"))),
        "{}",
        rows[0].2
    );
    assert!(!rows[0].1.contains(&numbered) && !rows[0].2.contains(&numbered.replace(' ', "_")));
    assert!(
        rows[0].1.contains("war party of Faction 1 fell back"),
        "{}",
        rows[0].1
    );
}

/// **Two chasers of one army are two rows.**
#[test]
fn two_chasers_of_one_army_hear_it_twice() {
    let mut rig = enemy_about_to_fold();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = 2;
    let second = apply_war_party(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        2,
        0,
        rig.theirs.0,
        None,
    )
    .expect("a second chaser")
    .unit;
    begin_march(&mut rig.app, second);
    let camp = position_of(&rig.app, rig.rival);
    let party = find_party(&mut rig.app.world, second).expect("a party");
    put_east(&mut rig.app, party, camp, GAP);
    recall(&mut rig.app, rig.theirs, RIVAL);
    run_turn(&mut rig.app);
    let rows = got_away(&rig.app, PLAYER);
    assert_eq!(rows.len(), 2, "{rows:?}");
    let mut units: Vec<String> = rows
        .iter()
        .map(|row| {
            row.2
                .split_whitespace()
                .find(|t| t.starts_with("unit="))
                .unwrap()
                .to_string()
        })
        .collect();
    units.sort();
    assert_eq!(
        units,
        vec![format!("unit={}", rig.mine.0), format!("unit={}", second.0)]
            .into_iter()
            .collect::<std::collections::BTreeSet<_>>()
            .into_iter()
            .collect::<Vec<_>>()
    );
}

/// **A chaser that remembers a camp takes it back**, and the line says so.
#[test]
fn a_chaser_that_resumes_a_camp_says_which() {
    let mut rig = rig();
    let camp = position_of(&rig.app, rig.home);
    let rival_at = east_of(&rig.app, camp, CAMP_TILES);
    put(&mut rig.app, rig.rival, rival_at);
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches at the rival camp");
    begin_march(&mut rig.app, rig.mine);
    apply_unit_march(
        &mut rig.app.world,
        RIVAL,
        rig.theirs.0,
        rig.home_id.0,
        None,
        None,
    )
    .expect("the rival unit marches");
    begin_march(&mut rig.app, rig.theirs);
    let near = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    put_east(&mut rig.app, near, camp, 2);
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("turned aside at the army");
    begin_march(&mut rig.app, rig.mine);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    put(&mut rig.app, theirs, rival_at);
    let mine = find_party(&mut rig.app.world, rig.mine).expect("a party");
    put_east(&mut rig.app, mine, camp, 1);
    recall(&mut rig.app, rig.theirs, RIVAL);
    run_turn(&mut rig.app);
    let rows = got_away(&rig.app, PLAYER);
    assert_eq!(rows.len(), 1, "{rows:?}");
    assert!(
        rows[0]
            .2
            .contains(&format!("next=camp camp={}", rig.rival_id.0)),
        "{}",
        rows[0].2
    );
    assert_eq!(
        march_of(&rig.app, rig.mine).map(|m| m.target),
        Some(MarchTarget::Band(rig.rival_id))
    );
}

/// **An army destroyed is `gone`**, not `fell_back`.
#[test]
fn a_destroyed_army_is_gone_not_fallen_back() {
    let mut rig = staged_chase();
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("a party");
    rig.app.world.despawn(theirs);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.theirs)
        .unwrap()
        .march = None;
    run_turn(&mut rig.app);
    let rows = got_away(&rig.app, PLAYER);
    assert_eq!(rows.len(), 1, "{rows:?}");
    assert!(rows[0].2.starts_with("status=gone"), "{}", rows[0].2);
    assert!(rows[0].1.contains("is gone;"), "{}", rows[0].1);
    run_turn(&mut rig.app);
    assert_eq!(got_away(&rig.app, PLAYER).len(), 1, "never twice");
}

/// A holding unit staged on a rival source, away from home and walking nowhere.
fn holding_unit() -> Rig {
    let mut rig = rival_out();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .militia = 0;
    apply_unit_march(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        rig.rival_id.0,
        None,
        None,
    )
    .expect("the player unit marches");
    begin_march(&mut rig.app, rig.mine);
    {
        let mut order = rig.app.world.resource_mut::<OrderOfBattle>();
        let march = order
            .units
            .get_mut(&rig.mine)
            .and_then(|u| u.march.as_mut())
            .unwrap();
        march.target = MarchTarget::Source {
            faction: RIVAL,
            source: core_sim::SourceRef::tile(UVec2::new(1, 1)),
        };
        march.phase = MarchPhase::HoldingSource { since_turn: 0 };
    }
    rig
}

fn hold_ended(rig: &Rig, reason: &str) -> (usize, usize) {
    let needle = format!("reason={reason}");
    (
        rows_with(&rig.app, CommandEventKind::SourceHoldEnded, PLAYER, &needle),
        rows_with(&rig.app, CommandEventKind::SourceHoldEnded, RIVAL, &needle),
    )
}

/// **A hold that ends by order is told to both peoples, once, with the order's reason.**
#[test]
fn a_hold_ended_by_recall_or_by_a_new_order_tells_both_peoples() {
    let mut rig = holding_unit();
    recall(&mut rig.app, rig.mine, PLAYER);
    assert_eq!(hold_ended(&rig, "recalled"), (1, 1));
    assert_eq!(hold_ended(&rig, "ordered"), (0, 0));

    let mut rig = holding_unit();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("sent at the army from the hold");
    assert_eq!(hold_ended(&rig, "ordered"), (1, 1));
    assert_eq!(hold_ended(&rig, "recalled"), (0, 0));
}

/// **Sending a holder back at the SAME source is no end; recalling a marching unit tells nothing.**
#[test]
fn the_same_source_is_no_end_and_a_marching_unit_tells_nothing() {
    let mut rig = holding_unit();
    let same = MarchTarget::Source {
        faction: RIVAL,
        source: core_sim::SourceRef::tile(UVec2::new(1, 1)),
    };
    core_sim::warn_soldiers::tell_hold_ended_by_order(
        &mut rig.app.world,
        rig.mine,
        core_sim::warn_soldiers::REASON_ORDERED,
        Some(&same),
    );
    assert_eq!(hold_ended(&rig, "ordered"), (0, 0));

    let mut marching = rival_out();
    apply_unit_march(
        &mut marching.app.world,
        PLAYER,
        marching.mine.0,
        marching.rival_id.0,
        None,
        None,
    )
    .expect("marches");
    begin_march(&mut marching.app, marching.mine);
    recall(&mut marching.app, marching.mine, PLAYER);
    assert_eq!(
        rows_with(
            &marching.app,
            CommandEventKind::SourceHoldEnded,
            PLAYER,
            "status=left"
        ),
        0
    );
}

// --- Armies and units on a river hex ---------------------------------------------------------------

/// Hexes east of the camp the river hex lies: inside the home camp's sight.
const RIVER_TILES: u32 = 2;
/// Turns a chase or a headquarters walk is given to close on a river hex.
const RIVER_TURNS: u32 = 8;
/// A `since_turn` no run reaches, so an assembling army stands where it was put.
const NEVER_SETS_OUT: u64 = u64::MAX / 2;

#[test]
fn a_unit_attacks_an_army_on_a_river_hex_from_beside_it() {
    let mut rig = rival_out();
    let camp = position_of(&rig.app, rig.home);
    let river = east_of(&rig.app, camp, RIVER_TILES);
    common::flood_tile(&mut rig.app.world, river);
    let theirs = find_party(&mut rig.app.world, rig.theirs).expect("the rival party");
    put(&mut rig.app, theirs, river);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&rig.theirs)
        .and_then(|unit| unit.march.as_mut())
        .expect("marching")
        .phase = MarchPhase::Assembling {
        since_turn: NEVER_SETS_OUT,
    };
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("an army on a river hex can be attacked");
    begin_march(&mut rig.app, rig.mine);
    let mut closest = u32::MAX;
    for _ in 0..RIVER_TURNS {
        run_turn(&mut rig.app);
        let Some(mine) = find_party(&mut rig.app.world, rig.mine) else {
            break;
        };
        let width = rig.app.world.resource::<TileRegistry>().width;
        let distance = core_sim::grid_utils::hex_distance_wrapped(
            position_of(&rig.app, mine),
            river,
            width,
            true,
        );
        closest = closest.min(distance);
    }
    assert_eq!(closest, 1, "it reaches the shore beside the army");
}

#[test]
fn a_headquarters_goes_to_a_unit_on_a_river_hex_and_stays_beside_it() {
    let mut rig = rig();
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .learned
        .insert(PLAYER, 1);
    sync_order_of_battle_world(&mut rig.app.world);
    let squad = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .soldier_units_under(rig.mine)[0];
    let kin = {
        let mut query = rig.app.world.query::<(&BandId, &PopulationCohort)>();
        query
            .iter(&rig.app.world)
            .find(|(id, c)| c.faction == PLAYER && **id != rig.home_id && **id != rig.rival_id)
            .map(|(id, _)| *id)
            .expect("the guard's kin band")
    };
    let kin_entity = find_band(&mut rig.app, kin);
    let camp = position_of(&rig.app, rig.home);
    let river = east_of(&rig.app, camp, RIVER_TILES);
    common::flood_tile(&mut rig.app.world, river);
    put(&mut rig.app, kin_entity, river);
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&squad)
        .expect("the squad")
        .station = Some(kin);
    apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        rig.mine.0,
        HeadquartersOrder::With(squad),
    )
    .expect("a headquarters can go with a unit on a river hex");
    for _ in 0..RIVER_TURNS {
        run_turn(&mut rig.app);
    }
    let held = rig.app.world.resource::<OrderOfBattle>().units[&rig.mine]
        .headquarters
        .clone()
        .expect("the headquarters");
    assert_eq!(
        held.goal,
        HeadquartersGoal::With(squad),
        "it did not turn back"
    );
    let width = rig.app.world.resource::<TileRegistry>().width;
    assert_eq!(
        core_sim::grid_utils::hex_distance_wrapped(held.tile, river, width, true),
        1
    );
}

/// Tiles from its camp a headquarters is stood, and sent out to.
const HQ_AWAY_TILES: u32 = 3;
/// A levy row larger than any headquarters asks for.
const HQ_LEVY_ROW: u32 = 100;

#[test]
fn a_headquarters_walking_to_a_camp_on_a_river_hex_joins_it_and_can_leave() {
    let mut rig = rig();
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .learned
        .insert(PLAYER, 1);
    sync_order_of_battle_world(&mut rig.app.world);
    let camp = position_of(&rig.app, rig.home);
    let river = east_of(&rig.app, camp, RIVER_TILES);
    common::flood_tile(&mut rig.app.world, river);
    put(&mut rig.app, rig.home, river);
    let away = east_of(&rig.app, river, HQ_AWAY_TILES);
    let unit = rig.mine;
    rig.app
        .world
        .resource_mut::<OrderOfBattle>()
        .units
        .get_mut(&unit)
        .and_then(|u| u.headquarters.as_mut())
        .expect("a headquarters")
        .tile = away;
    apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        HeadquartersOrder::Band(rig.home_id),
    )
    .expect("a headquarters can go to a camp on a river hex");
    let held = |app: &App| {
        app.world.resource::<OrderOfBattle>().units[&unit]
            .headquarters
            .clone()
            .expect("the headquarters")
    };
    for _ in 0..RIVER_TURNS {
        run_turn(&mut rig.app);
    }
    assert_eq!(held(&rig.app).tile, river, "it stands in the camp");
    let heads = HqHeads::of(
        Some(rig.app.world.resource::<OrderOfBattle>()),
        rig.home_id,
        HQ_LEVY_ROW,
        Some(river),
    );
    assert!(heads.home > 0 && heads.away == 0, "{heads:?}");
    run_turn(&mut rig.app);
    assert_eq!(held(&rig.app).tile, river, "it stays");
    assert_eq!(held(&rig.app).goal, HeadquartersGoal::Camp(rig.home_id));
    apply_unit_headquarters(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        HeadquartersOrder::At(away),
    )
    .expect("it can be sent out of the camp");
    for _ in 0..RIVER_TURNS {
        run_turn(&mut rig.app);
    }
    assert_eq!(held(&rig.app).tile, away);
}
