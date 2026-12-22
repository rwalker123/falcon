//! **Armies that meet on the way** (`.claude/rules/core_sim/battles.md` -> "The march fights"):
//! two marching units of different peoples that come within `war.contact_radius` fight in the open.

use bevy::prelude::*;
use core_sim::army::march::apply_war_party;
use core_sim::army::{sync_order_of_battle_world, MarchPhase, OrderOfBattle, UnitId};
use core_sim::battle::{Battle, BattleSite, Battles, GroupKind};
mod common;
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, split_band_from_parent, BandId,
    FactionId, LaborAllocation, LaborConfigHandle, PopulationCohort, ResidentBand, Scalar,
    SettleConfig, SnapshotHistory, Tile, TileRegistry, ViewerFaction,
};
use sim_schema::WorldSnapshot;

const PLAYER: FactionId = FactionId(0);
const RIVAL: FactionId = FactionId(9);
const THIRD: FactionId = FactionId(5);
const HOME_WORKERS: f32 = 60.0;
const WARRIORS: u32 = 40;
const RIVAL_WORKERS: u32 = 10;
const RIVAL_WARRIORS: u32 = 6;
/// The player's big unit and the rival's small one.
const BIG: u32 = 20;
const SMALL: u32 = 3;
const FIELD_FOOD: u32 = 40;
const MAX_TURNS: u32 = 40;
/// Hexes a party walks a turn: `labor_config.json` -> `band_move_tiles_per_turn`, which the rig sets
/// (the shipped 1 is too slow for these geometries and cannot out-run the contact radius).
const STRIDE: u32 = 3;
/// Hexes between the two camps so the parties (`STRIDE` a turn each) end their first marching turn
/// adjacent (a raised unit spends its first turn assembling in camp).
const GAP_ADJACENT: u32 = 7;
/// ... and two hexes apart.
const GAP_TWO_APART: u32 = 8;

struct Rig {
    app: App,
    home: Entity,
    home_id: BandId,
    rival: Entity,
    rival_id: BandId,
    big: UnitId,
    small: UnitId,
}

fn band(app: &mut App, id: BandId) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query
        .iter(&app.world)
        .find(|(_, b)| **b == id)
        .map(|(e, _)| e)
        .unwrap()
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
    let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
    cohort.current_tile = tile;
    cohort.home = tile;
}

/// The band's militia: the people a war party may be raised from.
fn set_militia(app: &mut App, band: Entity, n: u32) {
    app.world.get_mut::<LaborAllocation>(band).unwrap().militia = n;
}

fn stock(app: &mut App, band: Entity, workers: f32) {
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
    cohort.working = Scalar::from_f32(workers);
    cohort.sync_size();
    cohort
        .stores
        .add_food("dry", Scalar::from_f32(workers * 40.0));
}

/// Two peoples' camps `gap` hexes apart on one row, each with a drafted unit, nothing sent yet.
fn rig(gap: u32) -> Rig {
    let mut app = build_test_app();
    run_turn(&mut app);
    let mut query = app
        .world
        .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>();
    let (home, home_id) = query
        .iter(&app.world)
        .find(|(_, _, c)| c.faction == PLAYER)
        .map(|(e, id, _)| (e, *id))
        .unwrap();
    stock(&mut app, home, HOME_WORKERS);
    set_militia(&mut app, home, WARRIORS);
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = split_band_from_parent(&mut app.world, home, RIVAL_WORKERS, &settle)
        .expect("the home band can split");
    let rival_id = split.band;
    let rival = band(&mut app, rival_id);
    app.world
        .get_mut::<PopulationCohort>(rival)
        .unwrap()
        .faction = RIVAL;
    sync_order_of_battle_world(&mut app.world);
    run_turn(&mut app);
    stock(&mut app, home, HOME_WORKERS);
    stock(&mut app, rival, RIVAL_WORKERS as f32);
    set_militia(&mut app, rival, RIVAL_WARRIORS);
    let at = tile_of(&app, home);
    let width = app.world.resource::<TileRegistry>().width;
    move_band(&mut app, rival, UVec2::new((at.x + gap) % width, at.y));
    sync_order_of_battle_world(&mut app.world);
    let mut labor = (*app.world.resource::<LaborConfigHandle>().get()).clone();
    labor.band_move_tiles_per_turn = STRIDE;
    app.world
        .resource_mut::<LaborConfigHandle>()
        .replace(std::sync::Arc::new(labor));
    Rig {
        app,
        home,
        home_id,
        rival,
        rival_id,
        big: UnitId(0),
        small: UnitId(0),
    }
}

/// Raise a war party of `count` from the band against the other people's camp and return its unit.
fn party(app: &mut App, faction: FactionId, band: BandId, count: u32, target: BandId) -> UnitId {
    apply_war_party(
        &mut app.world,
        faction,
        band.0,
        count,
        target.0,
        0,
        Some(FIELD_FOOD),
    )
    .expect("the war party goes out")
    .unit
}

/// Send both units at each other's camp and let the turn they assemble in camp pass: they are
/// still on their own camps, so no battle can have opened.
fn send_both(rig: &mut Rig) {
    rig.big = party(&mut rig.app, PLAYER, rig.home_id, BIG, rig.rival_id);
    rig.small = party(&mut rig.app, RIVAL, rig.rival_id, SMALL, rig.home_id);
    run_turn(&mut rig.app);
    assert!(
        field_battles(&rig.app).is_empty(),
        "assembling is not contact"
    );
}

fn field_battles(app: &App) -> Vec<Battle> {
    app.world
        .resource::<Battles>()
        .by_id
        .values()
        .filter(|b| matches!(b.site, BattleSite::Field { .. }))
        .cloned()
        .collect()
}

fn phase(app: &App, unit: UnitId) -> Option<MarchPhase> {
    app.world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|u| u.march.as_ref())
        .map(|m| m.phase)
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
fn units_that_meet_mid_route_fight_in_the_open() {
    let mut rig = rig(GAP_ADJACENT);
    send_both(&mut rig);
    run_turn(&mut rig.app);
    let battles = field_battles(&rig.app);
    assert_eq!(battles.len(), 1, "adjacent after one step: one battle");
    let battle = &battles[0];
    let BattleSite::Field { tile } = battle.site else {
        unreachable!()
    };
    assert_ne!(tile, tile_of(&rig.app, rig.home));
    assert_ne!(tile, tile_of(&rig.app, rig.rival));
    assert!(
        battle.groups.iter().all(|g| g.kind == GroupKind::Unit),
        "only Unit groups"
    );
    assert_eq!(battle.groups.len(), 2);
    assert_eq!(battle.groups[0].unit, Some(rig.big), "the lower id attacks");
    assert!(!battle.groups[0].holds_side && battle.groups[1].holds_side);
}

/// **One count in the open (#974).** Each people gets one `battle_round` line carrying its own dead
/// and wounded and the other side's, whole; one side's `theirs_*` is the other's own figures, and
/// the lines add up to the battle's group ledgers. A field battle has no hidden people.
#[test]
fn a_field_battle_states_one_count_for_each_people() {
    use core_sim::CommandEventLog;
    let mut rig = rig(GAP_ADJACENT);
    send_both(&mut rig);
    run_turn(&mut rig.app);
    let battle = field_battles(&rig.app).remove(0);
    assert_eq!((battle.hidden_killed, battle.hidden_wounded), (0.0, 0.0));
    let token = |detail: &str, key: &str| -> u32 {
        detail
            .split_whitespace()
            .find_map(|t| t.strip_prefix(&format!("{key}=")))
            .unwrap_or_else(|| panic!("{key}= in {detail}"))
            .parse()
            .unwrap_or_else(|_| panic!("{key}= is whole in {detail}"))
    };
    let lines: Vec<(FactionId, String)> = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind.as_str() == "battle_round" && e.tick == battle.started_turn)
        .map(|e| (e.faction, e.detail.clone().unwrap_or_default()))
        .collect();
    let of = |people: FactionId| -> &String {
        &lines
            .iter()
            .find(|(f, _)| *f == people)
            .unwrap_or_else(|| panic!("a line for {people:?}: {lines:?}"))
            .1
    };
    let (mine, theirs) = (of(PLAYER), of(RIVAL));
    assert_eq!(token(mine, "killed"), token(theirs, "theirs_killed"));
    assert_eq!(token(mine, "wounded"), token(theirs, "theirs_wounded"));
    assert_eq!(token(theirs, "killed"), token(mine, "theirs_killed"));
    assert_eq!(token(theirs, "wounded"), token(mine, "theirs_wounded"));
    let ledger: u32 = battle.groups.iter().map(|g| g.killed).sum::<f32>().round() as u32;
    assert_eq!(token(mine, "killed") + token(theirs, "killed"), ledger);
}

#[test]
fn two_hexes_apart_is_not_contact() {
    let mut rig = rig(GAP_TWO_APART);
    send_both(&mut rig);
    run_turn(&mut rig.app);
    assert!(field_battles(&rig.app).is_empty());
}

#[test]
fn units_of_one_people_never_fight_each_other() {
    let mut rig = rig(GAP_ADJACENT);
    let first = party(&mut rig.app, PLAYER, rig.home_id, BIG, rig.rival_id);
    let second = party(&mut rig.app, PLAYER, rig.home_id, 2, rig.rival_id);
    assert_ne!(first, second);
    run_turn(&mut rig.app);
    run_turn(&mut rig.app);
    assert!(field_battles(&rig.app).is_empty());
}

#[test]
fn a_third_unit_joins_its_own_peoples_side() {
    let mut rig = rig(GAP_ADJACENT);
    let extra = party(&mut rig.app, PLAYER, rig.home_id, 2, rig.rival_id);
    send_both(&mut rig);
    run_turn(&mut rig.app);
    let battles = field_battles(&rig.app);
    assert_eq!(battles.len(), 1);
    let units: Vec<UnitId> = battles[0].groups.iter().filter_map(|g| g.unit).collect();
    assert_eq!(units.len(), 3);
    let joined = battles[0]
        .groups
        .iter()
        .find(|g| g.unit == Some(extra))
        .expect("the third unit is in the battle");
    assert!(!joined.holds_side, "it stands with its own people");
}

#[test]
fn the_loser_goes_home_and_the_winner_marches_on_to_the_camp() {
    let mut rig = rig(GAP_ADJACENT);
    send_both(&mut rig);
    let mut settled = false;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        if field_battles(&rig.app).iter().any(|b| b.outcome.is_some()) {
            settled = true;
            break;
        }
    }
    assert!(settled, "the field battle settles");
    assert_eq!(phase(&rig.app, rig.small), Some(MarchPhase::Returning));
    assert_eq!(phase(&rig.app, rig.big), Some(MarchPhase::Marching));
    // The winner still reaches and fights at its target camp.
    let mut at_camp = false;
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        let rival_id = rig.rival_id;
        if rig
            .app
            .world
            .resource::<Battles>()
            .by_id
            .values()
            .any(|b| b.site.camp() == Some(rival_id))
            || phase(&rig.app, rig.big).is_some_and(|p| p.is_holding())
        {
            at_camp = true;
            break;
        }
    }
    assert!(at_camp, "the winner fights at its target camp later");
}

#[test]
fn a_field_battle_survives_a_checkpoint_and_reaches_both_peoples() {
    let mut rig = rig(GAP_ADJACENT);
    send_both(&mut rig);
    run_turn(&mut rig.app);
    let before = rig.app.world.resource::<Battles>().clone();
    assert_eq!(field_battles(&rig.app).len(), 1);
    let checkpoint = capture_sim_state(&rig.app.world);
    rig.app.world.insert_resource(Battles::default());
    restore_sim_state(&mut rig.app.world, &checkpoint);
    assert_eq!(*rig.app.world.resource::<Battles>(), before);

    for viewer in [PLAYER, RIVAL] {
        let frame = frame_for(&mut rig.app, viewer);
        let state = frame
            .battles
            .iter()
            .find(|b| b.site_kind == "field")
            .unwrap_or_else(|| panic!("{viewer:?} sees the field battle"));
        assert_eq!(state.camp, 0);
        assert!(state.groups.iter().all(|g| g.kind == "unit"));
        let factions: Vec<u32> = state.groups.iter().map(|g| g.unit_faction).collect();
        assert_eq!(
            factions,
            vec![PLAYER.0, RIVAL.0],
            "each group names its people"
        );
        assert!(
            state.groups.iter().all(|g| !g.unit_name.is_empty()),
            "each group names its unit"
        );
    }
    let third = frame_for(&mut rig.app, THIRD);
    assert!(
        third.battles.is_empty(),
        "a third people that cannot see it gets nothing"
    );
}

/// **An onlooker gets a battle in the open (#988)** exactly when the field hex is `Active` on its map;
/// the frame names the fight as a field battle with no camp side.
#[test]
fn a_third_people_that_can_see_the_field_receives_the_battle() {
    let mut rig = rig(GAP_ADJACENT);
    send_both(&mut rig);
    run_turn(&mut rig.app);
    let BattleSite::Field { tile } = field_battles(&rig.app)[0].site else {
        unreachable!()
    };
    assert!(frame_for(&mut rig.app, THIRD).battles.is_empty());

    // A hex beside the field is not the field.
    let (width, height) = {
        let registry = rig.app.world.resource::<TileRegistry>();
        (registry.width, registry.height)
    };
    let beside = UVec2::new((tile.x + 2) % width, tile.y);
    rig.app
        .world
        .resource_mut::<core_sim::VisibilityLedger>()
        .ensure_faction(THIRD, width, height)
        .mark_active(beside.x, beside.y, 0);
    assert!(frame_for(&mut rig.app, THIRD).battles.is_empty());

    rig.app
        .world
        .resource_mut::<core_sim::VisibilityLedger>()
        .ensure_faction(THIRD, width, height)
        .mark_active(tile.x, tile.y, 0);
    let frame = frame_for(&mut rig.app, THIRD);
    let state = frame.battles.first().expect("the lit field's battle");
    assert_eq!(state.site_kind, "field");
    assert_eq!((state.field_x, state.field_y), (tile.x, tile.y));
    assert!(!state.has_camp_faction && state.camp_name.is_empty());
    assert_eq!((state.camp_x, state.camp_y), (0, 0));
    let factions: Vec<u32> = state.groups.iter().map(|g| g.unit_faction).collect();
    assert_eq!(factions, vec![PLAYER.0, RIVAL.0], "both sides are named");
}

/// Camps this far apart would have the parties walk through each other in one turn (3 hexes each).
const GAP_PASSES_THROUGH: u32 = 4;

#[test]
fn units_closing_faster_than_the_radius_still_meet_where_their_routes_cross() {
    for gap in [GAP_PASSES_THROUGH, GAP_PASSES_THROUGH + 1] {
        let mut rig = rig(gap);
        let home_at = tile_of(&rig.app, rig.home);
        send_both(&mut rig);
        run_turn(&mut rig.app);
        let battles = field_battles(&rig.app);
        assert_eq!(battles.len(), 1, "gap {gap}: they meet instead of passing");
        let BattleSite::Field { tile } = battles[0].site else {
            unreachable!()
        };
        assert!(
            tile.x > home_at.x && tile.x < home_at.x + gap,
            "gap {gap}: the fight is between the camps, at {tile:?}"
        );
        let units: Vec<UnitId> = battles[0].groups.iter().filter_map(|g| g.unit).collect();
        assert_eq!(units, vec![rig.big, rig.small]);
    }
}

/// Camps far enough apart that no party meets another before the test sets them up.
const FAR_GAP: u32 = 30;
/// Where along the row (hexes east of the player's camp) the two parties are put before the crossing walk.
const EAST_PARTY: u32 = 12;
const WEST_PARTY: u32 = 10;

fn party_tile_at(rig: &mut Rig, unit: UnitId, x_offset: u32) {
    let party = core_sim::army::march::find_party(&mut rig.app.world, unit).expect("a party");
    let at = tile_of(&rig.app, rig.home);
    let width = rig.app.world.resource::<TileRegistry>().width;
    let tile = rig
        .app
        .world
        .resource::<TileRegistry>()
        .index((at.x + x_offset) % width, at.y)
        .expect("a tile");
    let mut cohort = rig.app.world.get_mut::<PopulationCohort>(party).unwrap();
    cohort.current_tile = tile;
    cohort.home = tile;
}

/// Turns the parties walk out before a recall: far enough that the walk home on the recall turn
/// (a recalled party steps home at once) leaves them still out, short of `FAR_GAP` meeting.
const OUT_TURNS: u32 = 3;

/// Launch both units, let them walk out, recall `recalled` and let the recall settle.
fn walk_and_recall(rig: &mut Rig, recall_big: bool, recall_small: bool) {
    send_both(rig);
    for _ in 0..OUT_TURNS {
        run_turn(&mut rig.app);
    }
    let mut recalled = Vec::new();
    if recall_big {
        recalled.push((PLAYER, rig.big));
    }
    if recall_small {
        recalled.push((RIVAL, rig.small));
    }
    for (faction, unit) in recalled {
        core_sim::army::march::apply_unit_recall(&mut rig.app.world, faction, unit.0)
            .expect("recalled");
    }
    run_turn(&mut rig.app);
}

#[test]
fn two_returning_parties_crossing_in_one_turn_meet() {
    let mut rig = rig(FAR_GAP);
    walk_and_recall(&mut rig, true, true);
    let (big, small) = (rig.big, rig.small);
    assert!(field_battles(&rig.app).is_empty());
    // The player's party is east of the rival's: each walks home, past the other.
    party_tile_at(&mut rig, big, EAST_PARTY);
    party_tile_at(&mut rig, small, WEST_PARTY);
    run_turn(&mut rig.app);
    let battles = field_battles(&rig.app);
    assert_eq!(battles.len(), 1, "they meet instead of passing");
    let BattleSite::Field { tile } = battles[0].site else {
        unreachable!()
    };
    let home_at = tile_of(&rig.app, rig.home);
    assert!(
        tile.x > home_at.x + WEST_PARTY && tile.x < home_at.x + EAST_PARTY + 1,
        "where their routes cross, at {tile:?}"
    );
}

#[test]
fn a_returning_party_and_a_marching_one_crossing_in_one_turn_meet() {
    let mut rig = rig(FAR_GAP);
    walk_and_recall(&mut rig, false, true);
    let (big, small) = (rig.big, rig.small);
    assert!(field_battles(&rig.app).is_empty());
    // The player's unit marches east toward the rival camp; the recalled rival party is east of it,
    // walking west.
    party_tile_at(&mut rig, big, WEST_PARTY);
    party_tile_at(&mut rig, small, EAST_PARTY);
    // The recalled party's home is the west camp, so it walks west (the returning walk aims every
    // returning party at its own home band).
    let party = core_sim::army::march::find_party(&mut rig.app.world, small).unwrap();
    rig.app
        .world
        .get_mut::<core_sim::Expedition>(party)
        .unwrap()
        .home_band = rig.home;
    run_turn(&mut rig.app);
    assert_eq!(
        field_battles(&rig.app).len(),
        1,
        "they meet instead of passing"
    );
}

/// **Two marching armies that start a turn side by side and walk at each other do not swap hexes.**
/// One stride each takes them past one another; a halt at the hexes they would end on is already past.
/// They stop where they stood and fight there. (A recon skirmish can keep an army out of the contact
/// pass for the turn it ends adjacent, so the next turn starts side by side: the war playtest of #1048.)
#[test]
fn two_marching_parties_starting_side_by_side_meet_instead_of_swapping() {
    let mut rig = rig(FAR_GAP);
    walk_and_recall(&mut rig, false, false);
    let (big, small) = (rig.big, rig.small);
    assert!(field_battles(&rig.app).is_empty());
    // The player's unit marches east toward the rival camp; the rival's marches west toward the
    // player's. Put them on neighbouring hexes, each on the side it is coming from.
    party_tile_at(&mut rig, big, WEST_PARTY);
    party_tile_at(&mut rig, small, WEST_PARTY + 1);
    run_turn(&mut rig.app);
    let battles = field_battles(&rig.app);
    assert_eq!(battles.len(), 1, "they meet instead of passing");
    let home_at = tile_of(&rig.app, rig.home);
    let x_of = |rig: &mut Rig, unit: UnitId| {
        let party = core_sim::army::march::find_party(&mut rig.app.world, unit).unwrap();
        let tile = rig
            .app
            .world
            .get::<PopulationCohort>(party)
            .unwrap()
            .current_tile;
        rig.app
            .world
            .get::<core_sim::Tile>(tile)
            .unwrap()
            .position
            .x
            - home_at.x
    };
    assert_eq!(
        (x_of(&mut rig, big), x_of(&mut rig, small)),
        (WEST_PARTY, WEST_PARTY + 1),
        "each stops where it stood, not past the other"
    );
}

/// The hex east of the player's camp a march on it halts at (`war.standoff_radius` 1).
const GATE_HEX: u32 = 1;

/// **An army halted short of the gates by an army it meets on its last step is not at the gates,
/// and no alert says it is.** The rival's step would end at the player's gate, but the player's
/// unit is coming the other way from that gate hex: the swap halts both where they stood.
#[test]
fn an_army_halted_short_of_the_gates_files_no_gates_alert() {
    use core_sim::{CommandEventKind, CommandEventLog};
    let mut rig = rig(FAR_GAP);
    walk_and_recall(&mut rig, false, false);
    let (big, small) = (rig.big, rig.small);
    party_tile_at(&mut rig, big, GATE_HEX);
    party_tile_at(&mut rig, small, GATE_HEX + 1);
    let gates_before = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == CommandEventKind::ArmyAtGates)
        .count();
    run_turn(&mut rig.app);
    assert_eq!(field_battles(&rig.app).len(), 1, "they meet in the open");
    let gates_after = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == CommandEventKind::ArmyAtGates)
        .count();
    assert_eq!(
        gates_after, gates_before,
        "no gates alert for a unit halted short of them"
    );
    assert!(
        !matches!(phase(&rig.app, small), Some(MarchPhase::AtGates { .. })),
        "the rival is in the field battle, not at the gates"
    );
}

/// **A people that could see a battle in the open gets one witness line when it settles; the two
/// peoples fighting it get none.**
#[test]
fn a_field_battle_onlooker_gets_one_witness_line() {
    let mut rig = rig(GAP_ADJACENT);
    rig.app
        .insert_resource(core_sim::FactionRegistry::with_ai_factions(RIVAL.0));
    send_both(&mut rig);
    let home = tile_of(&rig.app, rig.home);
    let width = rig.app.world.resource::<TileRegistry>().width;
    let between = UVec2::new((home.x + GAP_ADJACENT / 2) % width, home.y);
    common::army_rig::plant_camp_of(&mut rig.app, rig.home, THIRD, between);
    let mut witnessed = Vec::new();
    for _ in 0..MAX_TURNS {
        run_turn(&mut rig.app);
        let events = frame_for(&mut rig.app, THIRD).command_events;
        witnessed = events
            .into_iter()
            .filter(|e| e.kind == "battle_witnessed")
            .collect();
        if !witnessed.is_empty() {
            break;
        }
    }
    let to = |faction: FactionId| witnessed.iter().filter(|e| e.faction == faction.0).count();
    assert_eq!(to(THIRD), 1, "the watcher gets one line: {witnessed:?}");
    let row = witnessed.iter().find(|e| e.faction == THIRD.0).unwrap();
    assert!(row.label.contains(" fought at ("), "{}", row.label);
    let detail = row.detail.as_deref().unwrap_or_default();
    assert!(detail.contains("field="), "{detail}");
    assert!(
        detail.contains(&format!("factions={},{}", PLAYER.0, RIVAL.0)),
        "{detail}"
    );
}
