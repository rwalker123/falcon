//! **The order of battle, as a player's client receives it** (`.claude/rules/core_sim/battles.md` ->
//! "The order of battle").
//!
//! A unit test proves the in-process tree; these drive a real headless world, apply the commands
//! the server's handlers call, encode the snapshot to FlatBuffers, decode it through `sim_schema`
//! and assert on the decoded `army` section, which is the artifact a client reads.

use bevy::prelude::*;
use core_sim::army::orders::{
    apply_unit_disband, apply_unit_move, apply_unit_new, apply_unit_orders, apply_unit_rename,
    apply_unit_request, apply_unit_resize,
};
use core_sim::army::{sync_order_of_battle_world, OrderOfBattle, UnitId};
use core_sim::battle::orders::apply_warrior_settings;
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, BandId, FactionId, PopulationCohort,
    SnapshotHistory, Tile,
};
use sim_schema::{UnitState, WorldSnapshot};

mod common;
use common::army_rig::{found_tribe, raise_squad};

/// The player's faction.
const PLAYER: FactionId = FactionId(0);
/// A rival's faction: a command naming a unit of the player's must be refused for it.
const RIVAL: FactionId = FactionId(1);
/// Soldiers the player's guard is asked for.
const SOLDIERS: u32 = 10;
/// Battles the people has fought, enough to learn the next size up.
const BATTLES_TO_LEARN: u32 = 3;

fn decoded_frame(app: &mut App) -> WorldSnapshot {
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

/// A world whose player is a two-band tribe with a guard asked for [`SOLDIERS`], one turn in.
/// Returns the world, the home band's id and the guard (a size-0 guard is itself the Squad).
fn world_with_a_guard() -> (App, u64, u64) {
    let mut app = build_test_app();
    run_turn(&mut app);
    let (entity, band_id, at) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &BandId, &PopulationCohort), Without<core_sim::Expedition>>(
            );
        let (entity, id, cohort) = query
            .iter(&app.world)
            .find(|(_, _, cohort)| cohort.faction == PLAYER)
            .expect("the player's band");
        let tile = cohort.current_tile;
        (entity, id.0, tile)
    };
    let at = app.world.get::<Tile>(at).unwrap().position;
    found_tribe(&mut app.world, PLAYER, entity, at);
    let guard = raise_squad(&mut app.world, PLAYER, SOLDIERS);
    (app, band_id, guard.0)
}

fn units(frame: &WorldSnapshot) -> &[UnitState] {
    &frame.army
}

fn of_kind<'a>(frame: &'a WorldSnapshot, kind: &str) -> Vec<&'a UnitState> {
    units(frame).iter().filter(|u| u.kind == kind).collect()
}

fn unit_in(frame: &WorldSnapshot, id: u64) -> &UnitState {
    units(frame)
        .iter()
        .find(|u| u.id == id)
        .expect("the unit is on the frame")
}

/// Raise the faction's learned size by the battles its soldiers fought, and sync so the guard grows.
fn learn_a_size(app: &mut App) {
    let config = app
        .world
        .resource::<core_sim::army_config::ArmyConfigHandle>()
        .get();
    for _ in 0..BATTLES_TO_LEARN {
        app.world
            .resource_mut::<OrderOfBattle>()
            .register_battle(PLAYER, &config);
    }
    sync_order_of_battle_world(&mut app.world);
}

/// **A tribe is a people's box over one guard, on the wire.**
#[test]
fn the_tree_follows_the_tribe_and_reaches_the_decoded_frame() {
    let (mut app, band_id, guard_id) = world_with_a_guard();
    let frame = decoded_frame(&mut app);

    let root = of_kind(&frame, "root");
    let guard = of_kind(&frame, "guard");
    assert_eq!((root.len(), guard.len()), (1, 1));
    let (root, guard) = (root[0], guard[0]);
    assert_eq!(guard.id, guard_id);
    assert_eq!(root.parent, 0, "the people's box has no parent");
    assert_eq!(guard.parent, root.id);
    assert!(units(&frame).iter().all(|u| u.id != 0), "an id is never 0");
    assert!(guard.has_home_band && guard.home_band == band_id);
    assert!(!root.has_home_band);
    assert!(guard.has_tribe, "a tribe's guard names its tribe");
    assert_eq!(guard.level, 0, "a fresh guard is one Squad");
    assert_eq!(guard.soldiers_want, SOLDIERS);
    assert_eq!(guard.warriors, SOLDIERS, "the levy stands the want");
    assert_eq!(root.warriors, SOLDIERS, "the box aggregates its guards");
    assert!(!guard.name.is_empty());
    assert!(
        units(&frame).iter().all(|u| u.leader.is_empty()),
        "a fresh band has no chief, so no unit has a leader"
    );
}

/// **Only the viewer's own army rides the frame.**
#[test]
fn an_army_is_the_viewers_own() {
    let (mut app, _, _) = world_with_a_guard();
    let frame = decoded_frame(&mut app);
    let oob = app.world.resource::<OrderOfBattle>();
    assert!(
        units(&frame).iter().all(|u| oob
            .get(UnitId(u.id))
            .is_some_and(|unit| unit.faction == PLAYER)),
        "no other people's unit is on the frame"
    );
}

/// **A Squad is resized, a guard is never disbanded, and the refusals change nothing.**
#[test]
fn resizing_renaming_and_the_refusals_leave_a_guard_whole() {
    let (mut app, _, guard) = world_with_a_guard();

    assert!(apply_unit_resize(&mut app.world, RIVAL, guard, 5).is_err());
    assert!(apply_unit_resize(&mut app.world, PLAYER, guard + 9999, 5).is_err());
    apply_unit_resize(&mut app.world, PLAYER, guard, 4).expect("resizes");
    assert_eq!(unit_in(&decoded_frame(&mut app), guard).soldiers_want, 4);

    apply_unit_rename(&mut app.world, PLAYER, guard, "Old Guard").expect("renames");
    assert_eq!(unit_in(&decoded_frame(&mut app), guard).name, "Old Guard");
    assert!(apply_unit_rename(&mut app.world, PLAYER, guard, &"x".repeat(200)).is_err());
    apply_unit_rename(&mut app.world, PLAYER, guard, "").expect("clears");
    assert_ne!(unit_in(&decoded_frame(&mut app), guard).name, "Old Guard");

    assert!(
        apply_unit_disband(&mut app.world, PLAYER, guard).is_err(),
        "a guard is raised by its tribe and is not disbanded"
    );
    assert!(apply_unit_disband(&mut app.world, RIVAL, guard).is_err());
    assert!(
        apply_unit_new(&mut app.world, PLAYER, guard).is_err(),
        "a Squad holds soldiers; there is no size below it"
    );
    let root = of_kind(&decoded_frame(&mut app), "root")[0].id;
    assert!(
        apply_unit_new(&mut app.world, PLAYER, root).is_err(),
        "units are made inside a guard, not in the people's box"
    );
    assert!(apply_unit_new(&mut app.world, RIVAL, guard).is_err());
    assert_eq!(of_kind(&decoded_frame(&mut app), "guard").len(), 1);
}

/// **A learned size grows the guard one size up; the soldiers, want and home band go to `1st
/// Squad`, and `unit_new` and `unit_move` then work inside it.**
#[test]
fn a_learned_size_grows_the_guard_and_unit_new_and_move_work_inside_it() {
    let (mut app, band_id, guard) = world_with_a_guard();
    learn_a_size(&mut app);
    let frame = decoded_frame(&mut app);
    let grown = unit_in(&frame, guard);
    assert_eq!(grown.level, 1, "the guard is one size up");
    assert!(!grown.has_home_band, "a bigger guard holds no soldiers");
    assert_eq!(
        grown.warriors,
        SOLDIERS - grown.hq_people,
        "the soldiers are aggregated, less the row's headquarters people"
    );
    assert_eq!(grown.hq_people, HQ_PEOPLE);
    let squads = of_kind(&frame, "squad");
    assert_eq!(squads.len(), 1);
    let first = squads[0];
    assert!(first.name.starts_with("1st"), "{}", first.name);
    assert_eq!(first.parent, guard);
    assert!(first.has_home_band && first.home_band == band_id);
    assert_eq!(first.soldiers_want, SOLDIERS, "the want moved with them");

    let made = apply_unit_new(&mut app.world, PLAYER, guard).expect("a second Squad");
    let frame = decoded_frame(&mut app);
    let second = unit_in(&frame, made.unit.0);
    assert_eq!(second.kind, "squad");
    assert_eq!(second.parent, guard);
    assert_eq!(second.soldiers_want, 0, "a new unit asks for nobody");
    assert!(second.name.starts_with("2nd"), "{}", second.name);

    assert!(apply_unit_disband(&mut app.world, RIVAL, made.unit.0).is_err());
    apply_unit_disband(&mut app.world, PLAYER, made.unit.0).expect("disbands");
    assert!(units(&decoded_frame(&mut app))
        .iter()
        .all(|u| u.id != made.unit.0));
    assert!(
        apply_unit_disband(&mut app.world, PLAYER, first.id).is_err(),
        "an only child is not disbanded"
    );
    assert!(
        apply_unit_move(&mut app.world, PLAYER, first.id, first.id).is_err(),
        "a unit moves under a unit one size up, not under itself"
    );
    assert!(
        apply_unit_move(&mut app.world, PLAYER, guard, guard).is_err(),
        "a guard is never moved"
    );
}

/// **Orders are inherited from the nearest unit that has its own, else the levers; `follow` drops
/// them.**
#[test]
fn orders_inherit_down_the_tree_and_follow_drops_a_units_own() {
    let (mut app, _, guard) = world_with_a_guard();
    learn_a_size(&mut app);
    let frame = decoded_frame(&mut app);
    let squad = of_kind(&frame, "squad")[0].id;
    let root = of_kind(&frame, "root")[0].id;
    let opening = core_sim::CombatConfig::builtin().battle.clone();
    let unit = unit_in(&frame, squad);
    assert!(!unit.own_orders);
    assert!((unit.defence_share - opening.opening_defence_share).abs() < 1e-6);
    assert_eq!(unit.orders_from, root, "the levers sit on the root");

    apply_unit_orders(
        &mut app.world,
        PLAYER,
        guard,
        false,
        Some(0.3),
        Some("wear_down"),
        None,
    )
    .expect("orders the guard");
    let frame = decoded_frame(&mut app);
    let u = unit_in(&frame, squad);
    assert!(!u.own_orders);
    assert_eq!(u.orders_from, guard);
    assert!((u.defence_share - 0.3).abs() < 1e-6);
    assert_eq!(u.front_order, "wear_down");

    // A unit's own set is a whole set: it starts from what it followed.
    apply_unit_orders(
        &mut app.world,
        PLAYER,
        squad,
        false,
        None,
        None,
        Some(false),
    )
    .expect("orders the Squad");
    let frame = decoded_frame(&mut app);
    let u = unit_in(&frame, squad);
    assert!(u.own_orders && u.orders_from == squad);
    assert!(!u.pursue);
    assert!(
        (u.defence_share - 0.3).abs() < 1e-6,
        "the rest came from its leader"
    );

    apply_unit_orders(&mut app.world, PLAYER, squad, true, None, None, None).expect("follows");
    let frame = decoded_frame(&mut app);
    let u = unit_in(&frame, squad);
    assert!(!u.own_orders && u.orders_from == guard);

    assert!(
        apply_unit_orders(&mut app.world, PLAYER, root, true, None, None, None).is_err(),
        "the root has nobody to follow"
    );
    assert!(apply_unit_orders(&mut app.world, PLAYER, squad, true, Some(0.5), None, None).is_err());
    assert!(apply_unit_orders(&mut app.world, PLAYER, squad, false, None, None, None).is_err());
    assert!(
        apply_unit_orders(&mut app.world, PLAYER, squad, false, Some(1.5), None, None).is_err()
    );
    assert!(apply_unit_orders(&mut app.world, RIVAL, squad, false, Some(0.5), None, None).is_err());
}

/// **A unit asks for the best weapon by stance unless told otherwise, and only overrides are
/// stored.**
#[test]
fn a_request_defaults_to_the_best_weapon_and_an_override_is_stored() {
    let (mut app, _, guard) = world_with_a_guard();
    let frame = decoded_frame(&mut app);
    let rows = &unit_in(&frame, guard).requested;
    assert!(!rows.is_empty(), "a Squad with soldiers asks for something");
    assert!(rows.iter().all(|row| row.is_default));
    assert_eq!(rows.iter().map(|r| r.requested).sum::<u32>(), SOLDIERS);
    let item = rows[0].item.clone();
    assert!(
        app.world
            .resource::<OrderOfBattle>()
            .units
            .values()
            .all(|u| u.requested.is_empty()),
        "defaults are never stored"
    );

    apply_unit_request(&mut app.world, PLAYER, guard, &item, Some(2)).expect("overrides");
    let frame = decoded_frame(&mut app);
    let row = unit_in(&frame, guard)
        .requested
        .iter()
        .find(|r| r.item == item)
        .expect("the row");
    assert_eq!((row.requested, row.is_default), (2, false));

    apply_unit_request(&mut app.world, PLAYER, guard, &item, None).expect("back to default");
    assert!(app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .all(|u| u.requested.is_empty()));

    assert!(apply_unit_request(&mut app.world, PLAYER, guard, "no_such_item", Some(1)).is_err());
    assert!(apply_unit_request(&mut app.world, RIVAL, guard, &item, Some(1)).is_err());
    let root = of_kind(&frame, "root")[0].id;
    assert!(
        apply_unit_request(&mut app.world, PLAYER, root, &item, Some(1)).is_err(),
        "the people's box holds no request of its own"
    );
}

/// **The Warrior card's militia is a count the player sets** (the muster clamps it), and its
/// stance, front and pursuit are the guard's own orders.
#[test]
fn the_warrior_card_writes_the_militia_count_and_the_guards_orders() {
    let (mut app, band_id, guard) = world_with_a_guard();
    let working = {
        let mut query = app.world.query::<(&BandId, &PopulationCohort)>();
        query
            .iter(&app.world)
            .find(|(id, _)| id.0 == band_id)
            .map(|(_, cohort)| cohort.working.to_f32() as u32)
            .expect("the band")
    };
    apply_warrior_settings(
        &mut app.world,
        PLAYER,
        band_id,
        Some(0.4),
        Some(3),
        Some(false),
        Some("wear_down"),
    )
    .expect("applies");
    let frame = decoded_frame(&mut app);
    let card = frame
        .populations
        .iter()
        .find(|c| c.band_id == band_id && !c.is_expedition)
        .expect("the band's row");
    assert_eq!(card.militia, 3, "the count the player set");
    let unit = unit_in(&frame, guard);
    assert!(unit.own_orders);
    assert!((unit.defence_share - 0.4).abs() < 1e-6);
    assert!(!unit.pursue);
    assert_eq!(unit.front_order, "wear_down");

    // Past the band's working-age workers is clamped, not refused.
    apply_warrior_settings(
        &mut app.world,
        PLAYER,
        band_id,
        None,
        Some(working + 500),
        None,
        None,
    )
    .expect("keeps the count");
    let card = decoded_frame(&mut app)
        .populations
        .iter()
        .find(|c| c.band_id == band_id && !c.is_expedition)
        .map(|c| c.militia)
        .expect("the band's row");
    // The count the player set stands as set; the muster clamps it to the workers in camp.
    assert_eq!(card, working + 500);
    assert!(
        apply_warrior_settings(&mut app.world, RIVAL, band_id, None, Some(1), None, None).is_err()
    );
}

/// **The order of battle survives a save and a load.**
#[test]
fn the_order_of_battle_survives_a_save_and_a_load() {
    use core_sim::save::{encode_save, load_save};
    let (mut app, _, guard) = world_with_a_guard();
    learn_a_size(&mut app);
    apply_unit_rename(&mut app.world, PLAYER, guard, "The Vanguard").expect("renames");
    apply_unit_orders(&mut app.world, PLAYER, guard, false, Some(0.2), None, None).expect("orders");

    let blob = encode_save(&app.world).expect("encodes");
    let (loaded, _) = load_save(&blob).expect("loads");
    let before = app.world.resource::<OrderOfBattle>();
    let after = loaded.world.resource::<OrderOfBattle>();
    assert_eq!(before, after, "the tree is saved whole");
    assert_eq!(after.learned.get(&PLAYER), before.learned.get(&PLAYER));
    assert_eq!(after.battles_fought.get(&PLAYER), Some(&BATTLES_TO_LEARN));
    let kept = after.get(UnitId(guard)).expect("the guard");
    assert_eq!(kept.name.as_deref(), Some("The Vanguard"));
    assert_eq!(kept.orders.map(|o| o.defence_share), Some(0.2));
}

/// **A chief leads the tribe's guard unit and nothing else has a leader.** The people's box and the
/// Squads are leaderless.
#[test]
fn a_fresh_world_has_no_leaders_in_the_tree() {
    let (mut app, _, _) = world_with_a_guard();
    learn_a_size(&mut app);
    let frame = decoded_frame(&mut app);
    for unit in units(&frame) {
        if unit.kind == "squad" || unit.kind == "root" {
            assert!(unit.leader.is_empty(), "{} has no leader", unit.kind);
        }
    }
}

/// The people of a level-1 headquarters (`command_config.json`).
const HQ_PEOPLE: u32 = 2;
/// Soldiers asked of the first and second Squad of a grown guard.
const FIRST_WANT: u32 = 4;
const SECOND_WANT: u32 = 3;
/// A want no band's levy could ever stand.
const IMPOSSIBLE_WANT: u32 = 1_000_000;

/// The Warrior row the home band carries: `(for_tribe set, max_workers, workers)`.
fn warrior_row_of(app: &mut App, band_id: u64) -> Option<(bool, Option<u32>, u32)> {
    let mut query = app
        .world
        .query_filtered::<(&BandId, &core_sim::LaborAllocation), Without<core_sim::Expedition>>();
    let allocation = query
        .iter(&app.world)
        .find(|(id, _)| id.0 == band_id)
        .map(|(_, allocation)| allocation)?;
    allocation
        .assignments
        .iter()
        .find(|row| row.target == core_sim::LaborTarget::Warrior)
        .map(|row| (row.for_tribe.is_some(), row.max_workers, row.workers))
}

/// **The levy row's want is the sum of the band's home Squads' wants; the soldiers actually stood
/// are dealt to the Squads in unit-id order, and never more than the levy gives.**
#[test]
fn the_levy_row_wants_the_sum_of_the_home_squads_and_the_actuals_are_dealt_in_order() {
    let (mut app, band_id, guard) = world_with_a_guard();
    learn_a_size(&mut app);
    let first = of_kind(&decoded_frame(&mut app), "squad")[0].id;
    let second = apply_unit_new(&mut app.world, PLAYER, guard)
        .expect("a second Squad")
        .unit
        .0;
    apply_unit_resize(&mut app.world, PLAYER, first, FIRST_WANT).expect("first");
    apply_unit_resize(&mut app.world, PLAYER, second, SECOND_WANT).expect("second");
    run_turn(&mut app);

    let (levied, want, stood) = warrior_row_of(&mut app, band_id).expect("the levy row");
    assert!(levied, "a levy row, not the player's");
    // The grown guard's headquarters asks for its people on top of the Squads.
    assert_eq!(want, Some(FIRST_WANT + SECOND_WANT + HQ_PEOPLE));
    assert!(stood <= FIRST_WANT + SECOND_WANT + HQ_PEOPLE);

    // The actuals are the row's heads dealt to the Squads in unit-id order, each up to its want.
    let frame = decoded_frame(&mut app);
    let (a, b) = (unit_in(&frame, first), unit_in(&frame, second));
    assert_eq!(a.warriors, stood.min(FIRST_WANT));
    assert_eq!(
        b.warriors,
        stood.saturating_sub(FIRST_WANT).min(SECOND_WANT)
    );
    assert_eq!(
        unit_in(&frame, guard).warriors,
        stood.min(FIRST_WANT + SECOND_WANT),
        "the guard sums them"
    );

    // Asking for more than any levy could stand leaves the want as asked and the actual capped.
    apply_unit_resize(&mut app.world, PLAYER, second, IMPOSSIBLE_WANT).expect("a huge want");
    run_turn(&mut app);
    let (_, want, stood) = warrior_row_of(&mut app, band_id).expect("the levy row");
    assert_eq!(want, Some(FIRST_WANT + IMPOSSIBLE_WANT + HQ_PEOPLE));
    assert!(
        stood < FIRST_WANT + IMPOSSIBLE_WANT,
        "the ceiling caps the actual"
    );
    assert_eq!(
        unit_in(&decoded_frame(&mut app), second).soldiers_want,
        IMPOSSIBLE_WANT
    );

    // Two home Squads on one band are both mustered at its camp.
    let squads = app
        .world
        .resource::<OrderOfBattle>()
        .home_squads(core_sim::BandId(band_id));
    assert_eq!(squads, vec![UnitId(first), UnitId(second)]);

    // With no Squad want only the headquarters is asked for.
    apply_unit_resize(&mut app.world, PLAYER, first, 0).expect("none");
    apply_unit_resize(&mut app.world, PLAYER, second, 0).expect("none");
    run_turn(&mut app);
    assert_eq!(
        warrior_row_of(&mut app, band_id).map(|(_, want, _)| want),
        Some(Some(HQ_PEOPLE)),
        "with no Squad want the row asks for the headquarters alone"
    );
}
