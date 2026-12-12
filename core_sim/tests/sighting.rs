//! **Sighting is a decision** (`.claude/rules/core_sim/battles.md` -> "Sighting is a decision").
//!
//! A real headless world with two registered peoples: each has a band and a drafted unit sent
//! against the other. The sighted set, its edge-triggered event, the `unit_attack` verb, the chase
//! and the wire are all read through the same seams the server uses.

use bevy::ecs::system::RunSystemOnce;
use bevy::prelude::*;
use core_sim::army::march::{apply_unit_attack, apply_unit_march, find_party};
use core_sim::army::orders::apply_unit_draft;
use core_sim::army::sighting::{advance_sightings, SightedArmies};
use core_sim::army::{
    sync_order_of_battle_world, MarchPhase, MarchTarget, OrderOfBattle, UnitId, UnitKind,
};
use core_sim::battle::muster::pack_group;
use core_sim::battle::orders::apply_unit_battle_order;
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
    let mine = apply_unit_draft(&mut app.world, PLAYER, home_id.0, DRAFTED, None)
        .expect("the player drafts")
        .unit;
    let theirs = apply_unit_draft(&mut app.world, RIVAL, rival_id.0, DRAFTED, None)
        .expect("the rival drafts")
        .unit;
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

/// The rig with the rival's unit marching out at the player's camp.
fn rival_out() -> Rig {
    let mut rig = rig();
    apply_unit_march(&mut rig.app.world, RIVAL, rig.theirs.0, rig.home_id.0, None)
        .expect("the rival unit marches");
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
        .filter(|e| e.kind == CommandEventKind::ArmySighted && e.faction == people)
        .map(|e| e.detail.clone().unwrap_or_default())
        .collect()
}

fn attack(app: &mut App, unit: UnitId, enemy: UnitId) -> Result<(), String> {
    apply_unit_attack(&mut app.world, PLAYER, unit.0, enemy.0)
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
    apply_unit_march(&mut rig.app.world, PLAYER, rig.mine.0, rig.rival_id.0, None)
        .expect("the player unit marches");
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
    assert!(line.contains("size=8"), "the visible size: {line}");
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
    let second = apply_unit_draft(&mut rig.app.world, PLAYER, rig.home_id.0, 2, None)
        .expect("a second unit")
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
    assert_eq!(march.phase, MarchPhase::Marching);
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

#[test]
fn an_away_unit_is_retargeted_at_a_sighted_army() {
    let mut rig = rival_out();
    apply_unit_march(&mut rig.app.world, PLAYER, rig.mine.0, rig.rival_id.0, None)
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
fn a_home_unit_sent_out_returns_its_warriors() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    let home_unit = {
        let oob = rig.app.world.resource::<OrderOfBattle>();
        oob.units
            .values()
            .find(|u| {
                u.faction == PLAYER && u.kind == UnitKind::Home && u.band == Some(rig.home_id)
            })
            .map(|u| u.id)
            .expect("the band's home guard")
    };
    let row_before = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    attack(&mut rig.app, home_unit, rig.theirs).expect("the home guard sallies");
    let sally = {
        let oob = rig.app.world.resource::<OrderOfBattle>();
        let sally = oob
            .units
            .values()
            .find(|u| u.sally)
            .expect("a sally unit was made");
        assert_eq!(sally.kind, UnitKind::Drafted);
        assert!(sally.name.as_deref().is_some_and(|n| n.ends_with("sally")));
        assert!(sally.is_away());
        sally.id
    };
    let row_out = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    assert!(row_out < row_before, "liveness: the warriors left the row");
    // Call it home and let it fold back.
    core_sim::army::march::send_home(&mut rig.app.world, sally);
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if find_party(&mut rig.app.world, sally).is_none()
            && !rig
                .app
                .world
                .resource::<OrderOfBattle>()
                .units
                .contains_key(&sally)
        {
            break;
        }
    }
    assert!(
        !rig.app
            .world
            .resource::<OrderOfBattle>()
            .units
            .contains_key(&sally),
        "the sally is gone once home"
    );
    let row_home = rig
        .app
        .world
        .get::<LaborAllocation>(rig.home)
        .unwrap()
        .workers_on(&LaborTarget::Warrior);
    assert!(
        row_home >= row_before.saturating_sub(1),
        "the warriors are back on the Warrior row: {row_home} of {row_before}"
    );
}

/// Both armies staged on one row, `GAP` hexes apart, the rival's marching toward a band far east of
/// the pair and the player's marching at the rival army from the east of it, so they close head-on.
fn staged_chase() -> Rig {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("the chase begins");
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
    assert_eq!(unit.march.as_ref().map(|m| m.target), Some(target));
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
    assert_eq!(row.size, DRAFTED);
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
    assert_eq!(row.status, "marching");
    let _ = (rig.rival, rig.rival_id);
}

#[test]
fn the_wire_carries_the_hex_a_unit_stands_on() {
    let mut rig = rival_out();
    sight(&mut rig.app);
    attack(&mut rig.app, rig.mine, rig.theirs).expect("attack");
    let camp = position_of(&rig.app, rig.home);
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
    let home_guard = frame
        .army
        .iter()
        .find(|row| row.kind == "home")
        .expect("the home guard is on the wire");
    assert_eq!(
        (home_guard.x, home_guard.y),
        (camp.x, camp.y),
        "a unit at home: its camp's hex"
    );
    assert_ne!(
        (away.x, away.y),
        (home_guard.x, home_guard.y),
        "liveness: they differ"
    );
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
    apply_unit_march(&mut rig.app.world, PLAYER, rig.mine.0, rig.rival_id.0, None)
        .expect("the player unit marches");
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
