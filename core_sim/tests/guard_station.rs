//! **A guard's Squads stand at any member band of their government** (`.claude/rules/core_sim/battles.md`
//! -> "The order of battle", issue #983).
//!
//! A Squad's HOME band pays for it (its levy row) and its STATION is the band whose camp it
//! defends. These drive a real headless world: `unit_station` through the command body the server
//! calls, real turns for the walk, the checkpoint and the save for the round trip, and the decoded
//! frame for what a client reads.

use bevy::prelude::*;
use core_sim::army::orders::{apply_unit_new, apply_unit_station};
use core_sim::army::{sync_order_of_battle_world, OrderOfBattle, UnitId, UnitKind};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::travel::{Goal, TravelGrounds, Traveller};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, BandId, FactionId, LaborAllocation,
    LaborTarget, PopulationCohort, Scalar, SnapshotHistory, Tile,
};
use sim_schema::{UnitState, WorldSnapshot};

mod common;
use common::army_rig::{found_tribe, raise_squad};

/// The player's faction.
const PLAYER: FactionId = FactionId(0);
/// A rival: a command naming the player's unit must be refused for it.
const RIVAL: FactionId = FactionId(1);
/// Soldiers the player's guard is asked for.
const SOLDIERS: u32 = 10;
/// How many hexes east of the home camp the kin band is moved to, so a walk takes turns.
const KIN_DISTANCE: u32 = 3;
/// A band id no world holds.
const NO_SUCH_BAND: u64 = 9_999;
/// Turns to run past a walk's length so it has certainly landed.
const SLACK_TURNS: u32 = 2;
/// Working-age people on the home band: enough that its levy deals [`SOLDIERS`].
const HOME_WORKERS: f32 = 80.0;
/// Food each of them is stocked with, so no turn of the test starves the band.
const FOOD_PER_WORKER: f32 = 40.0;
/// Soldiers the kin band raises for its own Squad in the mixed-garrison test.
const KIN_SOLDIERS: u32 = 6;
/// A skill level above the trained level, so peace never raises it and a change is a real one.
const SKILL_ABOVE_TRAINED: f32 = 0.1;
/// A band's skill level well below the other's in the mixed-garrison test.
const LOW_SKILL: f32 = 0.1;
/// The higher skill level in the mixed-garrison test.
const HIGH_SKILL: f32 = 0.4;

struct Rig {
    app: App,
    guard: UnitId,
    home: BandId,
    kin: BandId,
}

fn band_entity(app: &mut App, id: BandId) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query
        .iter(&app.world)
        .find(|(_, band)| **band == id)
        .map(|(entity, _)| entity)
        .expect("the band exists")
}

fn tile_of(app: &mut App, id: BandId) -> UVec2 {
    let entity = band_entity(app, id);
    let tile = app
        .world
        .get::<PopulationCohort>(entity)
        .unwrap()
        .current_tile;
    app.world.get::<Tile>(tile).unwrap().position
}

/// A two-band tribe with a guard of [`SOLDIERS`] on the home band, the kin band moved [`KIN_DISTANCE`]
/// hexes away so a walk between the two camps takes turns.
fn rig() -> Rig {
    let mut app = build_test_app();
    run_turn(&mut app);
    let (entity, at) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &PopulationCohort), Without<core_sim::Expedition>>();
        let (entity, cohort) = query
            .iter(&app.world)
            .find(|(_, cohort)| cohort.faction == PLAYER)
            .expect("the player's band");
        (entity, cohort.current_tile)
    };
    let at = app.world.get::<Tile>(at).unwrap().position;
    {
        // A band big and fed enough that the levy deals real heads.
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
    // Move the kin camp east.
    let target = UVec2::new(at.x + KIN_DISTANCE, at.y);
    let tile = {
        let mut query = app.world.query::<(Entity, &Tile)>();
        query
            .iter(&app.world)
            .find(|(_, tile)| tile.position == target)
            .map(|(entity, _)| entity)
            .expect("a tile east of the camp")
    };
    let kin_entity = band_entity(&mut app, kin);
    app.world
        .get_mut::<PopulationCohort>(kin_entity)
        .unwrap()
        .current_tile = tile;
    Rig {
        app,
        guard,
        home,
        kin,
    }
}

/// The turns the sim says a walk between two camps takes: the path between them at a station
/// walk's pace.
fn walk_between(rig: &mut Rig) -> u32 {
    let from = tile_of(&mut rig.app, rig.home);
    let to = tile_of(&mut rig.app, rig.kin);
    let traveller = Traveller::StationedUnit;
    let pace = traveller.pace(
        &rig.app
            .world
            .resource::<core_sim::MovementConfigHandle>()
            .get(),
    );
    TravelGrounds::in_world(&rig.app.world)
        .turns(PLAYER, traveller.class(), from, Goal::Hex(to), pace, 0)
        .expect("there is a way between the camps")
}

fn unit_of(rig: &Rig) -> &core_sim::army::Unit {
    &rig.app.world.resource::<OrderOfBattle>().units[&rig.guard]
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

fn wire_unit(app: &mut App, id: UnitId) -> UnitState {
    frame(app)
        .army
        .into_iter()
        .find(|unit| unit.id == id.0)
        .expect("the unit rides the frame")
}

fn run_turns(rig: &mut Rig, turns: u32) {
    for _ in 0..turns {
        run_turn(&mut rig.app);
    }
}

#[test]
fn the_command_refuses_what_it_cannot_do() {
    let mut rig = rig();
    let root = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|unit| unit.kind == UnitKind::Root)
        .map(|unit| unit.id)
        .expect("the people's box");
    let world = &mut rig.app.world;
    assert!(
        apply_unit_station(world, PLAYER, rig.guard.0, NO_SUCH_BAND).is_err(),
        "a band that is not in the tribe is refused"
    );
    assert!(
        apply_unit_station(world, PLAYER, root.0, rig.kin.0).is_err(),
        "the people's box is not stationed"
    );
    assert!(
        apply_unit_station(world, RIVAL, rig.guard.0, rig.kin.0).is_err(),
        "another people's unit reads as not yours"
    );
    assert_eq!(unit_of(&rig).station, None, "a refusal changes nothing");
    assert_eq!(unit_of(&rig).station_walk, None);
}

#[test]
fn a_walk_takes_its_turns_and_lands() {
    let mut rig = rig();
    let turns = walk_between(&mut rig);
    assert!(turns > 0, "the rig places the camps apart");
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).unwrap();
    assert_eq!(
        unit_of(&rig).band,
        Some(rig.home),
        "the home band never changes"
    );
    assert_eq!(
        unit_of(&rig).stands_at(),
        None,
        "a walking unit stands nowhere"
    );
    let walking = wire_unit(&mut rig.app, rig.guard);
    assert_eq!(walking.walking_to, rig.kin.0);
    assert_eq!(walking.walk_turns_left, turns);
    assert_eq!(walking.station_band, rig.home.0);

    run_turns(&mut rig, turns + SLACK_TURNS);
    assert_eq!(unit_of(&rig).station, Some(rig.kin));
    assert_eq!(unit_of(&rig).station_walk, None);
    let landed = wire_unit(&mut rig.app, rig.guard);
    assert_eq!((landed.walking_to, landed.walk_turns_left), (0, 0));
    assert_eq!(landed.station_band, rig.kin.0);
    let kin_tile = tile_of(&mut rig.app, rig.kin);
    assert_eq!(
        (landed.x, landed.y),
        (kin_tile.x, kin_tile.y),
        "a stationed unit is drawn at its station"
    );
}

#[test]
fn the_levy_stays_on_the_home_band() {
    let mut rig = rig();
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).unwrap();
    let turns = walk_between(&mut rig) + SLACK_TURNS;
    run_turns(&mut rig, turns);
    let home = band_entity(&mut rig.app, rig.home);
    let kin = band_entity(&mut rig.app, rig.kin);
    let want = |app: &App, entity: Entity| {
        app.world
            .get::<LaborAllocation>(entity)
            .unwrap()
            .assignments
            .iter()
            .find(|row| row.target == LaborTarget::Warrior)
            .and_then(|row| row.max_workers)
    };
    assert_eq!(
        want(&rig.app, home),
        Some(SOLDIERS),
        "the home band still pays"
    );
    assert_eq!(
        want(&rig.app, kin),
        None,
        "the station band is asked for nothing"
    );
}

#[test]
fn a_walk_steps_once_a_turn_however_often_the_order_of_battle_is_synced() {
    let mut rig = rig();
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).unwrap();
    run_turns(&mut rig, 1);
    let after_the_turn = unit_of(&rig).station_walk.clone().expect("still walking");
    for _ in 0..SLACK_TURNS {
        sync_order_of_battle_world(&mut rig.app.world);
    }
    assert_eq!(unit_of(&rig).station_walk, Some(after_the_turn));
}

#[test]
fn re_picking_the_old_station_cancels_the_walk() {
    let mut rig = rig();
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).unwrap();
    assert!(unit_of(&rig).station_walk.is_some());
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.home.0).unwrap();
    assert_eq!(unit_of(&rig).station_walk, None, "the walk is cancelled");
    assert_eq!(unit_of(&rig).station, None);
    assert_eq!(unit_of(&rig).stands_at(), Some(rig.home));
}

#[test]
fn a_container_stations_every_squad_under_it() {
    let mut rig = rig();
    // The guard grows into a bigger unit over its `1st Squad` once its people has learned a size.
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
    let container = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|unit| unit.kind == UnitKind::Guard && !unit.holds_soldiers())
        .map(|unit| unit.id)
        .expect("the guard grew a size");
    let second = apply_unit_new(&mut rig.app.world, PLAYER, container.0)
        .expect("a second Squad is drafted")
        .unit;
    apply_unit_station(&mut rig.app.world, PLAYER, container.0, rig.kin.0).unwrap();
    let oob = rig.app.world.resource::<OrderOfBattle>();
    let squads = oob.soldier_units_under(container);
    assert!(squads.len() >= 2, "both Squads are under the container");
    assert!(squads.contains(&second));
    for squad in squads {
        let unit = &oob.units[&squad];
        assert_eq!(
            unit.station_walk.as_ref().map(|walk| walk.to),
            Some(rig.kin),
            "every Squad walks to the station band"
        );
    }
}

#[test]
fn a_station_and_its_walk_survive_the_checkpoint() {
    let mut rig = rig();
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).unwrap();
    let before = unit_of(&rig).clone();
    let state = capture_sim_state(&rig.app.world);
    restore_sim_state(&mut rig.app.world, &state);
    let after = unit_of(&rig);
    assert_eq!(after.station, before.station);
    assert_eq!(after.station_walk, before.station_walk);
}

#[test]
fn the_frame_carries_every_walk_between_the_tribes_bands() {
    let mut rig = rig();
    let turns = walk_between(&mut rig);
    let walks = frame(&mut rig.app).station_walks;
    let find = |from: BandId, to: BandId| {
        walks
            .iter()
            .find(|walk| walk.from_band == from.0 && walk.to_band == to.0)
            .map(|walk| walk.turns)
    };
    assert_eq!(find(rig.home, rig.kin), Some(turns));
    assert_eq!(find(rig.kin, rig.home), Some(turns));
    assert_eq!(
        find(rig.home, rig.home),
        None,
        "a band does not walk to itself"
    );
}

#[test]
fn a_walking_unit_defends_no_camp() {
    let mut rig = rig();
    let home = rig.home;
    let at_home = |rig: &Rig| {
        rig.app
            .world
            .resource::<OrderOfBattle>()
            .stationed_squads(home)
    };
    assert_eq!(at_home(&rig), vec![rig.guard]);
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).unwrap();
    assert!(at_home(&rig).is_empty(), "it left the home camp");
    assert!(
        rig.app
            .world
            .resource::<OrderOfBattle>()
            .stationed_squads(rig.kin)
            .is_empty(),
        "and has not reached the station camp"
    );
}

/// **The per-band counts a client reads follow the station**: the home band still pays for
/// (`leviedSoldiers`) the Squad, and the band whose camp it stands in is credited the soldiers
/// (`stationedSoldiers`); a Squad on the road is in neither camp. The Warrior card's preview reads
/// the same garrison the battle muster does.
#[test]
fn the_wire_counts_soldiers_by_station_and_the_levy_by_home() {
    let mut rig = rig();
    let counts = |rig: &mut Rig| {
        let populations = frame(&mut rig.app).populations;
        let of = |band: BandId| {
            populations
                .iter()
                .find(|row| row.band_id == band.0)
                .map(|row| (row.levied_soldiers, row.stationed_soldiers))
                .expect("the band rides the frame")
        };
        (of(rig.home), of(rig.kin))
    };
    let (home, kin) = counts(&mut rig);
    assert_eq!(
        home,
        (SOLDIERS, SOLDIERS),
        "at home: paid and standing at home"
    );
    assert_eq!(kin.1, 0);

    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).unwrap();
    let (home, kin) = counts(&mut rig);
    assert_eq!(home, (SOLDIERS, 0), "a walking Squad defends no camp");
    assert_eq!(kin.1, 0);

    // The walk lands (as the sync lands it, without a turn that would restaff the row).
    let (guard, kin_band) = (rig.guard, rig.kin);
    {
        let mut oob = rig.app.world.resource_mut::<OrderOfBattle>();
        let unit = oob.units.get_mut(&guard).unwrap();
        unit.station = Some(kin_band);
        unit.station_walk = None;
    }
    let (home, kin) = counts(&mut rig);
    assert_eq!(
        home,
        (SOLDIERS, 0),
        "the home band still pays, and no longer stands them"
    );
    assert_eq!(kin, (0, SOLDIERS), "the station camp fields them");
}

/// **A battle at the station camp fields the stationed soldiers**, and the home camp, left with
/// none, fields none of them. The pack is a wolf pack standing on the station band's tile.
#[test]
fn a_battle_at_the_station_camp_fields_the_stationed_soldiers() {
    use core_sim::battle::{Battles, GroupKind};
    use core_sim::{Herd, HerdRegistry, SizeClass};
    let mut rig = rig();
    let (guard, kin_band) = (rig.guard, rig.kin);
    {
        let mut oob = rig.app.world.resource_mut::<OrderOfBattle>();
        let unit = oob.units.get_mut(&guard).unwrap();
        unit.station = Some(kin_band);
    }
    let at = tile_of(&mut rig.app, rig.kin);
    rig.app
        .world
        .resource_mut::<HerdRegistry>()
        .herds
        .push(Herd::new(
            "pred_wolf".to_string(),
            "Grey Wolf Pack".to_string(),
            SizeClass::Small,
            vec![at],
            120.0,
            120.0,
            0.0,
            0.15,
            30.0,
            core_sim::shipped::root_standing(core_sim::shipped::animal()),
        ));
    // The pack has set off for the station camp (Predators Phase 4): only a set-off pack fights.
    rig.app
        .world
        .resource_mut::<HerdRegistry>()
        .herds
        .last_mut()
        .expect("the pack was just placed")
        .raid_target = Some(kin_band);
    run_turn(&mut rig.app);
    let battles = rig.app.world.resource::<Battles>();
    let battle = battles
        .by_id
        .values()
        .find(|battle| battle.site.camp() == Some(rig.kin))
        .expect("the pack raids the station camp");
    let army = battle
        .groups
        .iter()
        .find(|group| group.kind == GroupKind::Army)
        .expect("the stationed soldiers form the army group");
    assert_eq!(
        army.start_count, SOLDIERS as f32,
        "the station camp fields the Squad's soldiers"
    );
    let hurt = army.wounded;
    let (home, kin) = (rig.home, rig.kin);
    let wounded_on = |app: &mut App, band: BandId| {
        let entity = band_entity(app, band);
        app.world
            .get::<PopulationCohort>(entity)
            .unwrap()
            .wounds
            .wounded_warriors()
            .to_f32()
    };
    assert_eq!(
        wounded_on(&mut rig.app, kin),
        0.0,
        "the station band owns none of the stationed soldiers"
    );
    if hurt > 0.0 {
        assert!(
            wounded_on(&mut rig.app, home) > 0.0,
            "the wounded come off the home band's cohort"
        );
    }
}

fn army_skill(app: &mut App, band: BandId) -> f32 {
    let entity = band_entity(app, band);
    app.world.get::<LaborAllocation>(entity).unwrap().skill.army
}

/// Give a band its army skill `level`, settled against `heads` soldiers so nothing dilutes it.
fn set_skill(app: &mut App, band: BandId, level: f32, heads: u32) {
    let entity = band_entity(app, band);
    let mut alloc = app.world.get_mut::<LaborAllocation>(entity).unwrap();
    alloc.skill.army = level;
    alloc.skill.army_headcount = heads as f32;
}

/// Run `turns` turns with the home band's Warrior row put back to [`SOLDIERS`] before each, the
/// way a steady levy keeps it (the test world's labor planner does not).
fn hold_levy(rig: &mut Rig, turns: u32) {
    for _ in 0..turns {
        let home = band_entity(&mut rig.app, rig.home);
        common::army_rig::set_soldiers(&mut rig.app.world, home, SOLDIERS);
        run_turn(&mut rig.app);
    }
}

/// **A band's skill follows the soldiers it raised, not the camp's headcount**: stationing the
/// Squad away and bringing it home again leaves the home band's skill where it was.
#[test]
fn stationing_a_squad_away_and_home_leaves_the_home_skill_alone() {
    let mut rig = rig();
    let trained = core_sim::CombatConfig::builtin().battle.skill_trained;
    let level = trained + SKILL_ABOVE_TRAINED;
    set_skill(&mut rig.app, rig.home, level, SOLDIERS);
    let (guard, home, kin) = (rig.guard, rig.home, rig.kin);
    let station = |rig: &mut Rig, at: Option<BandId>| {
        let mut oob = rig.app.world.resource_mut::<OrderOfBattle>();
        oob.units.get_mut(&guard).unwrap().station = at;
    };
    station(&mut rig, Some(kin));
    hold_levy(&mut rig, SLACK_TURNS);
    assert_eq!(
        army_skill(&mut rig.app, home),
        level,
        "an emptied home camp does not wipe the skill"
    );
    station(&mut rig, None);
    hold_levy(&mut rig, SLACK_TURNS);
    assert_eq!(army_skill(&mut rig.app, home), level);
}

/// **A mixed garrison trains both homes and dilutes neither**: the station band's own Squad and
/// the guest Squad fight a pack together, each origin's soldiers at its home band's skill, and the
/// fight's teaching goes back to both bands.
#[test]
fn a_mixed_garrison_battle_trains_both_origin_bands() {
    use core_sim::{Herd, HerdRegistry, SizeClass};
    let mut rig = rig();
    let (guard, home, kin) = (rig.guard, rig.home, rig.kin);
    let kin_entity = band_entity(&mut rig.app, kin);
    {
        let mut cohort = rig
            .app
            .world
            .get_mut::<PopulationCohort>(kin_entity)
            .unwrap();
        cohort.working = Scalar::from_f32(HOME_WORKERS);
        cohort.sync_size();
        cohort
            .stores
            .add_food("dry", Scalar::from_f32(HOME_WORKERS * FOOD_PER_WORKER));
    }
    core_sim::give_band_leader(
        &mut rig.app.world,
        kin_entity,
        Some("Tamsin"),
        core_sim::LeaderKind::Chief,
        0,
    );
    let kin_squad = {
        let mut oob = rig.app.world.resource_mut::<OrderOfBattle>();
        let mut squad = oob.units[&guard].clone();
        squad.id = UnitId(oob.units.keys().map(|id| id.0).max().unwrap() + 1);
        squad.band = Some(kin);
        squad.station = None;
        squad.warriors = KIN_SOLDIERS;
        let id = squad.id;
        oob.units.insert(id, squad);
        oob.units.get_mut(&guard).unwrap().station = Some(kin);
        id
    };
    core_sim::army::orders::apply_unit_resize(
        &mut rig.app.world,
        PLAYER,
        kin_squad.0,
        KIN_SOLDIERS,
    )
    .expect("the kin Squad is resized");
    common::army_rig::set_soldiers(&mut rig.app.world, kin_entity, KIN_SOLDIERS);
    set_skill(&mut rig.app, home, LOW_SKILL, SOLDIERS);
    set_skill(&mut rig.app, kin, HIGH_SKILL, KIN_SOLDIERS);
    let at = tile_of(&mut rig.app, kin);
    rig.app
        .world
        .resource_mut::<HerdRegistry>()
        .herds
        .push(Herd::new(
            "pred_wolf".to_string(),
            "Grey Wolf Pack".to_string(),
            SizeClass::Small,
            vec![at],
            120.0,
            120.0,
            0.0,
            0.15,
            30.0,
            core_sim::shipped::root_standing(core_sim::shipped::animal()),
        ));
    // The pack has set off for the station camp (Predators Phase 4): only a set-off pack fights.
    rig.app
        .world
        .resource_mut::<HerdRegistry>()
        .herds
        .last_mut()
        .expect("the pack was just placed")
        .raid_target = Some(kin);
    run_turn(&mut rig.app);
    let oob = rig.app.world.resource::<OrderOfBattle>();
    assert_eq!(
        oob.units[&kin_squad].stands_at(),
        Some(kin),
        "the kin band's own Squad stands at home"
    );
    let battles = rig.app.world.resource::<core_sim::battle::Battles>();
    assert!(
        battles
            .by_id
            .values()
            .any(|battle| battle.site.camp() == Some(kin)),
        "the pack raids the station camp"
    );
    assert!(
        army_skill(&mut rig.app, home) > LOW_SKILL,
        "the guests' home band is taught"
    );
    assert!(
        army_skill(&mut rig.app, kin) > HIGH_SKILL,
        "the station band's skill is not diluted by the guests, and it is taught too"
    );
}

/// **Only the soldiers who fought are taught**: a home band with two Squads sends one to fight at a
/// station, and its skill moves by that Squad's share of its army, not the fighting group's whole
/// gain.
#[test]
fn only_the_squad_that_fought_earns_the_home_bands_skill() {
    use core_sim::{Herd, HerdRegistry, SizeClass};
    let mut rig = rig();
    let (guard, home, kin) = (rig.guard, rig.home, rig.kin);
    let half = SOLDIERS / 2;
    {
        let mut oob = rig.app.world.resource_mut::<OrderOfBattle>();
        let mut second = oob.units[&guard].clone();
        second.id = UnitId(oob.units.keys().map(|id| id.0).max().unwrap() + 1);
        second.station = None;
        second.warriors = half;
        let id = second.id;
        oob.units.insert(id, second);
        let sent = oob.units.get_mut(&guard).unwrap();
        sent.warriors = half;
        sent.station = Some(kin);
    }
    let start = core_sim::CombatConfig::builtin().battle.skill_trained + SKILL_ABOVE_TRAINED;
    set_skill(&mut rig.app, home, start, SOLDIERS);
    let at = tile_of(&mut rig.app, kin);
    rig.app
        .world
        .resource_mut::<HerdRegistry>()
        .herds
        .push(Herd::new(
            "pred_wolf".to_string(),
            "Grey Wolf Pack".to_string(),
            SizeClass::Small,
            vec![at],
            120.0,
            120.0,
            0.0,
            0.15,
            30.0,
            core_sim::shipped::root_standing(core_sim::shipped::animal()),
        ));
    // The pack has set off for the station camp (Predators Phase 4): only a set-off pack fights.
    rig.app
        .world
        .resource_mut::<HerdRegistry>()
        .herds
        .last_mut()
        .expect("the pack was just placed")
        .raid_target = Some(kin);
    run_turn(&mut rig.app);
    let group_skill = {
        let battles = rig.app.world.resource::<core_sim::battle::Battles>();
        battles
            .by_id
            .values()
            .find(|battle| battle.site.camp() == Some(kin))
            .and_then(|battle| battle.group(core_sim::battle::GroupKind::Army))
            .map(|group| (group.start_count, group.skill))
            .expect("the stationed Squad fights at the station camp")
    };
    assert_eq!(group_skill.0, half as f32, "only one Squad fought");
    let group_gain = group_skill.1 - start;
    let home_gain = army_skill(&mut rig.app, home) - start;
    assert!(group_gain > 0.0, "the fight taught its group");
    let expected = group_gain * half as f32 / SOLDIERS as f32;
    assert!(
        (home_gain - expected).abs() < group_gain * 0.01,
        "the home band earns its fighting Squad's half: gain {home_gain}, group {group_gain}"
    );
}

/// **A station walk with no way there turns for home, and its people are told once.**
#[test]
fn a_walk_with_no_way_turns_back_and_says_so_once() {
    let mut rig = rig();
    apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0).expect("it sets out");
    let camp = tile_of(&mut rig.app, rig.kin);

    // Close high mountain to walkers, ring the station with it, and lift the fog.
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
    rig.app
        .world
        .resource_mut::<core_sim::SimulationConfig>()
        .fog_enabled = false;
    let ring: Vec<Entity> = {
        let registry = rig.app.world.resource::<core_sim::TileRegistry>();
        (0..core_sim::grid_utils::HEX_DIRECTION_COUNT)
            .filter_map(|side| {
                core_sim::grid_utils::hex_neighbor(
                    camp.x,
                    camp.y,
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

    run_turns(&mut rig, KIN_DISTANCE + 4);
    assert_eq!(unit_of(&rig).station, None, "it is back at home");
    let said = rig
        .app
        .world
        .resource::<core_sim::CommandEventLog>()
        .iter()
        .filter(|entry| entry.label.contains(core_sim::movement::NO_WAY_THROUGH))
        .count();
    assert_eq!(said, 1);
}

#[test]
fn a_squad_stations_with_a_camp_on_a_river_hex() {
    let mut rig = rig();
    let camp = tile_of(&mut rig.app, rig.kin);
    common::flood_tile(&mut rig.app.world, camp);
    let ordered = apply_unit_station(&mut rig.app.world, PLAYER, rig.guard.0, rig.kin.0);
    assert!(ordered.is_ok(), "{ordered:?}");
    run_turns(&mut rig, KIN_DISTANCE + SLACK_TURNS);
    assert_eq!(unit_of(&rig).station_walk, None, "the walk has landed");
    assert_eq!(unit_of(&rig).station, Some(rig.kin));
}
