//! **The order of battle, as a player's client receives it** (`.claude/rules/core_sim/battles.md` ->
//! "The order of battle").
//!
//! A unit test proves the in-process tree; these drive a real headless world, apply the commands
//! the server's handlers call, encode the snapshot to FlatBuffers, decode it through `sim_schema`
//! and assert on the decoded `army` section, which is the artifact a client reads.

use bevy::prelude::*;
use core_sim::army::orders::{
    apply_unit_disband, apply_unit_draft, apply_unit_move, apply_unit_orders, apply_unit_rename,
    apply_unit_request, apply_unit_resize,
};
use core_sim::army::{sync_order_of_battle_world, OrderOfBattle, UnitId, UnitKind};
use core_sim::battle::orders::apply_warrior_settings;
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, BandId, FactionId, LaborAllocation,
    LaborAssignment, LaborTarget, SnapshotHistory, SourcePriority,
};
use sim_schema::{UnitState, WorldSnapshot};

/// The player's faction.
const PLAYER: FactionId = FactionId(0);
/// The warriors the player's band stands up.
const WARRIORS: u32 = 10;
/// A rival's faction: a command naming a unit of the player's must be refused for it.
const RIVAL: FactionId = FactionId(1);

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

/// A world whose player band holds [`WARRIORS`] warriors, one turn in.
fn world_with_an_army() -> (App, u64) {
    let mut app = build_test_app();
    run_turn(&mut app);
    let (entity, band_id) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &BandId, &core_sim::PopulationCohort), Without<core_sim::Expedition>>();
        let (entity, id, _) = query
            .iter(&app.world)
            .find(|(_, _, cohort)| cohort.faction == PLAYER)
            .expect("the player's band");
        (entity, id.0)
    };
    app.world
        .get_mut::<LaborAllocation>(entity)
        .expect("a labor card")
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
    sync_order_of_battle_world(&mut app.world);
    (app, band_id)
}

fn units(frame: &WorldSnapshot) -> &[UnitState] {
    &frame.army
}

fn of_kind<'a>(frame: &'a WorldSnapshot, kind: &str) -> Vec<&'a UnitState> {
    units(frame).iter().filter(|u| u.kind == kind).collect()
}

fn home_of(frame: &WorldSnapshot) -> &UnitState {
    of_kind(frame, "home")
        .into_iter()
        .next()
        .expect("the band's home guard")
}

fn drafted_id(app: &App) -> u64 {
    app.world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .find(|unit| unit.kind == UnitKind::Drafted)
        .expect("a drafted unit")
        .id
        .0
}

/// **A band is an army, a band unit and a home guard, on the wire.**
#[test]
fn the_tree_follows_the_bands_and_reaches_the_decoded_frame() {
    let (mut app, band_id) = world_with_an_army();
    let frame = decoded_frame(&mut app);

    let army = of_kind(&frame, "army");
    let band = of_kind(&frame, "band");
    let home = of_kind(&frame, "home");
    assert_eq!((army.len(), band.len(), home.len()), (1, 1, 1));
    let (army, band, home) = (army[0], band[0], home[0]);

    assert_eq!(army.parent, 0, "the root has no parent");
    assert_eq!(band.parent, army.id);
    assert_eq!(home.parent, band.id);
    assert!(units(&frame).iter().all(|u| u.id != 0), "an id is never 0");
    assert!(band.has_band && band.band == band_id);
    assert!(!army.has_band);

    // Levels are derived from the shape, and the words come off the major archetype's ladder.
    assert_eq!((home.level, band.level, army.level), (0, 1, 2));
    assert_eq!(home.level_word, "Ten");
    assert_eq!(band.level_word, "Hundred");
    assert_eq!(army.level_word, "Thousand");

    assert_eq!(home.warriors, WARRIORS);
    assert_eq!(band.warriors, WARRIORS);
    assert_eq!(army.warriors, WARRIORS);
    assert!(
        units(&frame).iter().all(|u| u.leader.is_empty()),
        "a fresh band has no chief, so no unit has a leader"
    );
    assert!(!home.name.is_empty());
}

/// **Only the viewer's own army rides the frame.**
#[test]
fn an_army_is_the_viewers_own() {
    let (mut app, _) = world_with_an_army();
    let frame = decoded_frame(&mut app);
    let oob = app.world.resource::<OrderOfBattle>();
    assert!(
        units(&frame).iter().all(|u| oob
            .get(UnitId(u.id))
            .is_some_and(|unit| unit.faction == PLAYER)),
        "no other people's unit is on the frame"
    );
}

/// **Drafting takes warriors from home, and the refusals change nothing.**
#[test]
fn drafting_resizing_and_disbanding_move_warriors_between_home_and_the_unit() {
    let (mut app, band_id) = world_with_an_army();

    let draft = |app: &mut App, faction, band, warriors, name: Option<&str>| {
        apply_unit_draft(&mut app.world, faction, band, warriors, name)
    };
    assert!(
        draft(&mut app, PLAYER, band_id, 0, None).is_err(),
        "0 warriors"
    );
    assert!(
        draft(&mut app, PLAYER, band_id, WARRIORS + 1, None).is_err(),
        "more than home holds"
    );
    assert!(
        draft(&mut app, RIVAL, band_id, 2, None).is_err(),
        "another people's band"
    );
    assert!(
        draft(&mut app, PLAYER, band_id + 999, 2, None).is_err(),
        "no such band"
    );
    assert!(
        apply_unit_draft(&mut app.world, PLAYER, band_id, 3, Some(&"x".repeat(200))).is_err(),
        "a name too long"
    );
    assert!(
        of_kind(&decoded_frame(&mut app), "drafted").is_empty(),
        "a refused draft left nothing"
    );

    draft(&mut app, PLAYER, band_id, 4, Some("The Vanguard")).expect("drafts");
    let frame = decoded_frame(&mut app);
    let drafted = of_kind(&frame, "drafted");
    assert_eq!(drafted.len(), 1);
    assert_eq!(drafted[0].name, "The Vanguard");
    assert_eq!(drafted[0].warriors, 4);
    assert_eq!(drafted[0].level, 0);
    assert_eq!(home_of(&frame).warriors, WARRIORS - 4, "home gave them up");
    assert_eq!(
        of_kind(&frame, "band")[0].level,
        1,
        "the drafted unit is a sibling leaf of the home guard"
    );
    let id = drafted[0].id;

    assert!(apply_unit_resize(&mut app.world, PLAYER, id, 0).is_err());
    assert!(apply_unit_resize(&mut app.world, PLAYER, id, WARRIORS + 1).is_err());
    assert!(apply_unit_resize(&mut app.world, RIVAL, id, 5).is_err());
    let home_id = home_of(&frame).id;
    assert!(
        apply_unit_resize(&mut app.world, PLAYER, home_id, 5).is_err(),
        "a home guard is not resized"
    );
    apply_unit_resize(&mut app.world, PLAYER, id, 7).expect("grows");
    let frame = decoded_frame(&mut app);
    assert_eq!(of_kind(&frame, "drafted")[0].warriors, 7);
    assert_eq!(home_of(&frame).warriors, WARRIORS - 7);

    apply_unit_rename(&mut app.world, PLAYER, id, "Old Guard").expect("renames");
    assert_eq!(
        of_kind(&decoded_frame(&mut app), "drafted")[0].name,
        "Old Guard"
    );
    assert!(
        apply_unit_rename(&mut app.world, PLAYER, home_id, "Nope").is_err(),
        "the home guard keeps its name"
    );
    apply_unit_rename(&mut app.world, PLAYER, id, "").expect("clears");
    assert!(
        of_kind(&decoded_frame(&mut app), "drafted")[0]
            .name
            .ends_with("Ten"),
        "a cleared name is the derived one"
    );

    assert!(apply_unit_disband(&mut app.world, RIVAL, id).is_err());
    assert!(apply_unit_disband(&mut app.world, PLAYER, home_id).is_err());
    apply_unit_disband(&mut app.world, PLAYER, id).expect("disbands");
    let frame = decoded_frame(&mut app);
    assert!(of_kind(&frame, "drafted").is_empty());
    assert_eq!(home_of(&frame).warriors, WARRIORS, "they went home");
}

/// **A unit is re-parented by `unit_move`, never under itself.**
#[test]
fn moving_a_unit_never_makes_a_loop_and_stays_inside_the_band() {
    let (mut app, band_id) = world_with_an_army();
    apply_unit_draft(&mut app.world, PLAYER, band_id, 3, None).expect("first");
    apply_unit_draft(&mut app.world, PLAYER, band_id, 2, None).expect("second");
    let frame = decoded_frame(&mut app);
    let drafted: Vec<u64> = of_kind(&frame, "drafted").iter().map(|u| u.id).collect();
    let (first, second) = (drafted[0], drafted[1]);

    apply_unit_move(&mut app.world, PLAYER, second, first).expect("moves under the first");
    let frame = decoded_frame(&mut app);
    let moved = units(&frame).iter().find(|u| u.id == second).unwrap();
    assert_eq!(moved.parent, first);
    let leader = units(&frame).iter().find(|u| u.id == first).unwrap();
    assert_eq!(leader.level, 1);
    assert_eq!(leader.warriors, 5, "a leader's men and its sub-units'");

    assert!(
        apply_unit_move(&mut app.world, PLAYER, first, second).is_err(),
        "under its own sub-unit"
    );
    assert!(apply_unit_move(&mut app.world, PLAYER, first, first).is_err());
    let home = home_of(&frame).id;
    assert!(
        apply_unit_move(&mut app.world, PLAYER, second, home).is_err(),
        "under a home guard"
    );
    assert!(apply_unit_move(&mut app.world, RIVAL, second, first).is_err());

    // Disbanding the leader brings its sub-unit up to the band's unit.
    apply_unit_disband(&mut app.world, PLAYER, first).expect("disbands");
    let frame = decoded_frame(&mut app);
    let band = of_kind(&frame, "band")[0].id;
    let sub = units(&frame).iter().find(|u| u.id == second).unwrap();
    assert_eq!(sub.parent, band);
}

/// **Orders are inherited from the nearest unit that has its own, else the levers; `follow` drops
/// them.**
#[test]
fn orders_inherit_down_the_tree_and_follow_drops_a_units_own() {
    let (mut app, band_id) = world_with_an_army();
    apply_unit_draft(&mut app.world, PLAYER, band_id, 4, None).expect("drafts");
    let frame = decoded_frame(&mut app);
    let unit = of_kind(&frame, "drafted")[0].id;
    let home = home_of(&frame);
    let opening = core_sim::CombatConfig::builtin().battle.clone();
    assert!(!home.own_orders);
    assert!((home.defence_share - opening.opening_defence_share).abs() < 1e-6);
    assert_eq!(
        home.orders_from,
        of_kind(&frame, "army")[0].id,
        "the levers sit on the root"
    );

    // Orders given to the band's unit reach the home guard and the drafted unit.
    let band = of_kind(&frame, "band")[0].id;
    apply_unit_orders(
        &mut app.world,
        PLAYER,
        band,
        false,
        Some(0.3),
        Some("wear_down"),
        None,
    )
    .expect("orders the band unit");
    let frame = decoded_frame(&mut app);
    for u in [unit, home.id] {
        let u = units(&frame).iter().find(|x| x.id == u).unwrap();
        assert!(!u.own_orders);
        assert_eq!(u.orders_from, band);
        assert!((u.defence_share - 0.3).abs() < 1e-6);
        assert_eq!(u.front_order, "wear_down");
    }

    // A unit's own set is a whole set: it starts from what it followed.
    apply_unit_orders(&mut app.world, PLAYER, unit, false, None, None, Some(false))
        .expect("orders the unit");
    let frame = decoded_frame(&mut app);
    let u = units(&frame).iter().find(|x| x.id == unit).unwrap();
    assert!(u.own_orders && u.orders_from == unit);
    assert!(!u.pursue);
    assert!(
        (u.defence_share - 0.3).abs() < 1e-6,
        "the rest came from its leader"
    );
    assert_eq!(u.front_order, "wear_down");

    apply_unit_orders(&mut app.world, PLAYER, unit, true, None, None, None).expect("follows");
    let frame = decoded_frame(&mut app);
    let u = units(&frame).iter().find(|x| x.id == unit).unwrap();
    assert!(!u.own_orders && u.orders_from == band);

    let root = of_kind(&frame, "army")[0].id;
    assert!(
        apply_unit_orders(&mut app.world, PLAYER, root, true, None, None, None).is_err(),
        "the root has nobody to follow"
    );
    assert!(apply_unit_orders(&mut app.world, PLAYER, unit, true, Some(0.5), None, None).is_err());
    assert!(apply_unit_orders(&mut app.world, PLAYER, unit, false, None, None, None).is_err());
    assert!(apply_unit_orders(&mut app.world, PLAYER, unit, false, Some(1.5), None, None).is_err());
    assert!(apply_unit_orders(
        &mut app.world,
        PLAYER,
        unit,
        false,
        None,
        Some("charge"),
        None
    )
    .is_err());
    assert!(apply_unit_orders(&mut app.world, RIVAL, unit, false, Some(0.5), None, None).is_err());
}

/// **A unit asks for the best weapon by stance unless told otherwise, and only overrides are
/// stored.**
#[test]
fn a_request_defaults_to_the_best_weapon_and_an_override_is_stored() {
    let (mut app, band_id) = world_with_an_army();
    apply_unit_draft(&mut app.world, PLAYER, band_id, 4, None).expect("drafts");
    let frame = decoded_frame(&mut app);
    let unit = of_kind(&frame, "drafted")[0].id;

    let rows = &units(&frame)
        .iter()
        .find(|u| u.id == unit)
        .unwrap()
        .requested;
    assert!(!rows.is_empty(), "a unit with warriors asks for something");
    assert!(rows.iter().all(|row| row.is_default));
    assert_eq!(rows.iter().map(|r| r.requested).sum::<u32>(), 4);
    let item = rows[0].item.clone();
    assert!(
        app.world
            .resource::<OrderOfBattle>()
            .units
            .values()
            .all(|u| u.requested.is_empty()),
        "defaults are never stored"
    );

    apply_unit_request(&mut app.world, PLAYER, unit, &item, Some(2)).expect("overrides");
    let frame = decoded_frame(&mut app);
    let row = units(&frame)
        .iter()
        .find(|u| u.id == unit)
        .unwrap()
        .requested
        .iter()
        .find(|r| r.item == item)
        .expect("the row");
    assert_eq!((row.requested, row.is_default), (2, false));

    apply_unit_request(&mut app.world, PLAYER, unit, &item, None).expect("back to default");
    assert!(app
        .world
        .resource::<OrderOfBattle>()
        .units
        .values()
        .all(|u| u.requested.is_empty()));

    assert!(apply_unit_request(&mut app.world, PLAYER, unit, "no_such_item", Some(1)).is_err());
    assert!(apply_unit_request(&mut app.world, RIVAL, unit, &item, Some(1)).is_err());
    let band = of_kind(&frame, "band")[0].id;
    assert!(
        apply_unit_request(&mut app.world, PLAYER, band, &item, Some(1)).is_err(),
        "a band unit holds no request of its own"
    );
}

/// **The Warrior card's stance, front and pursuit are the Home unit's own orders**, and the card's
/// published fields read them back.
#[test]
fn the_warrior_card_writes_the_home_guards_orders() {
    let (mut app, band_id) = world_with_an_army();
    apply_warrior_settings(
        &mut app.world,
        PLAYER,
        band_id,
        Some(0.4),
        Some("half"),
        Some(false),
        Some("wear_down"),
    )
    .expect("applies");

    let frame = decoded_frame(&mut app);
    let home = home_of(&frame);
    assert!(home.own_orders);
    assert!((home.defence_share - 0.4).abs() < 1e-6);
    assert!(!home.pursue);
    assert_eq!(home.front_order, "wear_down");

    let card = frame
        .populations
        .iter()
        .find(|c| c.band_id == band_id && !c.is_expedition)
        .expect("the band's row");
    assert!((card.army_defence_share - 0.4).abs() < 1e-6);
    assert!(!card.pursue_broken);
    assert_eq!(card.front_order, "wear_down");
    assert_eq!(card.militia_call, "half");

    // A unit that follows the home guard's leader is not affected; one under the band unit is not
    // either - the card is the Home unit's own.
    apply_unit_draft(&mut app.world, PLAYER, band_id, 2, None).expect("drafts");
    let frame = decoded_frame(&mut app);
    let drafted = of_kind(&frame, "drafted")[0];
    assert!(
        (drafted.defence_share - 0.4).abs() > 1e-3,
        "a drafted unit sits beside the home guard, not under it"
    );
}

/// **A unit with no band is dropped with its band's units' leaders intact across a save and load.**
#[test]
fn the_order_of_battle_survives_a_save_and_a_load() {
    use core_sim::save::{encode_save, load_save};
    let (mut app, band_id) = world_with_an_army();
    apply_unit_draft(&mut app.world, PLAYER, band_id, 4, Some("The Vanguard")).expect("drafts");
    let unit = drafted_id(&app);
    apply_unit_orders(&mut app.world, PLAYER, unit, false, Some(0.2), None, None).expect("orders");

    let blob = encode_save(&app.world).expect("encodes");
    let (loaded, _) = load_save(&blob).expect("loads");
    let before = app.world.resource::<OrderOfBattle>();
    let after = loaded.world.resource::<OrderOfBattle>();
    assert_eq!(before, after, "the tree is saved whole");
    let kept = after.get(UnitId(unit)).expect("the drafted unit");
    assert_eq!(kept.name.as_deref(), Some("The Vanguard"));
    assert_eq!(kept.orders.map(|o| o.defence_share), Some(0.2));
}

/// **A band's chief leads its band's top unit, and nothing else has a leader.**
#[test]
fn a_chief_leads_the_band_unit_and_no_other_unit_has_a_leader() {
    let (mut app, band_id) = world_with_an_army();
    let entity = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| id.0 == band_id)
            .map(|(e, _)| e)
            .expect("the band")
    };
    let drafted = apply_unit_draft(&mut app.world, PLAYER, band_id, 2, None)
        .expect("a drafted unit")
        .unit;
    let frame = decoded_frame(&mut app);
    assert!(units(&frame).iter().all(|u| u.leader.is_empty()));

    app.world
        .get_mut::<core_sim::BandLeadership>(entity)
        .expect("a leadership record")
        .appoint(0.0, 1, "Orrin".to_string());
    sync_order_of_battle_world(&mut app.world);
    let frame = decoded_frame(&mut app);
    for unit in units(&frame) {
        if unit.kind == "band" {
            assert_eq!(unit.leader, "Orrin", "the chief leads the band's unit");
        } else {
            assert!(unit.leader.is_empty(), "{} has no leader", unit.kind);
        }
    }
    let row = units(&frame).iter().find(|u| u.id == drafted.0).unwrap();
    assert!(row.leader.is_empty(), "a drafted unit is leaderless");
}
