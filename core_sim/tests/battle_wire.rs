//! **A battle at the viewer's camp, as the client receives it** (`.claude/rules/core_sim/battles.md`
//! → "The wire").
//!
//! A capture unit test proves the in-process state; this one drives a real headless world through
//! `run_turn` with a wolf pack at a band's camp, encodes the snapshot to FlatBuffers, decodes it
//! through `sim_schema` and asserts on the decoded battle and on the Warrior card's cohort fields —
//! the artifact a client reads, never the resource behind it.

use bevy::math::UVec2;
use bevy::prelude::*;
use core_sim::{
    build_test_app, recapture_snapshot_in_place, run_turn, shipped, BandEquipment, BandId,
    FactionId, Herd, HerdRegistry, PopulationCohort, Scalar, SizeClass, SnapshotHistory,
};
use sim_schema::{PopulationCohortState, UnitState, WorldSnapshot};

mod common;
use common::army_rig::{found_tribe, raise_squad};

/// The shipped carnivore that raids a camp.
const WOLF: &str = "Grey Wolf Pack";
/// The player's faction.
const PLAYER: u32 = 0;
/// The pack's starting biomass and carrying capacity, in the shipped herd constructor's order.
const PACK_BIOMASS: f32 = 120.0;
/// Warriors the camp stands up.
const WARRIORS: u32 = 6;
/// Working hands the camp has, so the levy can stand its Squad.
const HANDS: f32 = 300.0;
/// Clubs the camp holds - one per warrior.
const CLUBS: u32 = 6;
/// A militia count past anything the camp can arm.
const MILITIA_ALL: u32 = 1000;
/// Most turns the onlooker watches the raid for before it must have settled.
const WATCHED_TURNS: u32 = 40;
/// The weapon the army is armed with.
const CLUB_ITEM: &str = "clubs";

/// The frame a client would receive now: recapture, encode, decode.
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

/// The frame `viewer` would receive now.
fn frame_for(app: &mut App, viewer: FactionId) -> WorldSnapshot {
    app.world.insert_resource(core_sim::ViewerFaction(viewer));
    decoded_frame(app)
}

/// Light `tile` for `viewer`: `Active` on that people's map.
fn light(app: &mut App, viewer: FactionId, tile: UVec2) {
    let (width, height) = {
        let registry = app.world.resource::<core_sim::TileRegistry>();
        (registry.width, registry.height)
    };
    app.world
        .resource_mut::<core_sim::VisibilityLedger>()
        .ensure_faction(viewer, width, height)
        .mark_active(tile.x, tile.y, 0);
}

fn player_band(frame: &WorldSnapshot) -> &PopulationCohortState {
    frame
        .populations
        .iter()
        .find(|c| c.faction == PLAYER && !c.is_expedition)
        .expect("the player has a resident band")
}

/// The player's guard on the frame: the Squad whose orders are the Warrior card's.
fn player_guard(frame: &WorldSnapshot) -> &UnitState {
    frame
        .army
        .iter()
        .find(|u| u.kind == "guard")
        .expect("the player's guard")
}

/// A world with the player's band armed with clubs and a Warrior row, and a wolf pack standing on
/// its camp. The turn has not been run yet.
fn camp_with_a_pack() -> (App, u64) {
    let mut app = build_test_app();
    run_turn(&mut app);
    let frame = decoded_frame(&mut app);
    let band = player_band(&frame);
    let (band_id, camp) = (band.band_id, UVec2::new(band.current_x, band.current_y));

    let entity = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| id.0 == band_id)
            .map(|(entity, _)| entity)
            .expect("the band entity")
    };
    let clubs_tier = app
        .world
        .resource::<core_sim::EquipmentConfigHandle>()
        .get()
        .item(CLUB_ITEM)
        .expect("the shipped roster carries clubs")
        .default_tier()
        .id
        .clone();
    // The band is a two-band tribe: its guard is the Squad that defends the camp.
    // Hands enough that the tribe's levy can stand the Squad beside the band's work.
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
        cohort.working = Scalar::from_f32(HANDS);
        cohort.sync_size();
    }
    found_tribe(&mut app.world, FactionId(PLAYER), entity, camp);
    let mut ledger = BandEquipment::default();
    ledger.stock(CLUB_ITEM, CLUBS, &clubs_tier, None);
    app.world.entity_mut(entity).insert(ledger);
    raise_squad(&mut app.world, FactionId(PLAYER), WARRIORS);
    // The pack has set off for this camp and stands on its tile: the only pack that opens a battle.
    let mut pack = Herd::new(
        "pred_wolf".to_string(),
        WOLF.to_string(),
        SizeClass::Small,
        vec![camp],
        PACK_BIOMASS,
        PACK_BIOMASS,
        0.0,
        0.15,
        30.0,
        shipped::root_standing(shipped::animal()),
    );
    pack.raid_target = Some(BandId(band_id));
    app.world.resource_mut::<HerdRegistry>().herds.push(pack);
    (app, band_id)
}

/// **The decoded frame carries the battle at the viewer's camp and the Warrior card's numbers.**
#[test]
fn a_battle_at_the_viewers_camp_reaches_the_decoded_frame() {
    let (mut app, band_id) = camp_with_a_pack();
    run_turn(&mut app);
    let frame = decoded_frame(&mut app);

    assert_eq!(
        frame.battles.len(),
        1,
        "one battle at the viewer's camp is on the wire"
    );
    let battle = &frame.battles[0];
    assert_eq!(battle.camp, band_id);
    assert_eq!(battle.attacker, "pred_wolf");
    assert_eq!(battle.species, WOLF);
    assert!(battle.rounds_fought > 0, "rounds were fought");
    assert!(
        ["", "camp_held", "camp_taken", "spared"].contains(&battle.outcome.as_str()),
        "outcome: {}",
        battle.outcome
    );

    let kinds: Vec<&str> = battle.groups.iter().map(|g| g.kind.as_str()).collect();
    assert!(kinds.contains(&"army"), "groups: {kinds:?}");
    assert!(kinds.contains(&"pack"), "groups: {kinds:?}");
    let army = battle
        .groups
        .iter()
        .find(|g| g.kind == "army")
        .expect("an army group");
    assert!(army.start_count > 0.0);
    assert!(
        army.contingents.iter().any(|c| c.weapon == CLUB_ITEM),
        "the army fights with clubs: {:?}",
        army.contingents
    );
    assert!(army.pursue, "the card's opening pursue setting");
    assert!(
        ["hold", "regroup", "retreat"].contains(&army.order.as_str()),
        "order: {}",
        army.order
    );
    let pack = battle
        .groups
        .iter()
        .find(|g| g.kind == "pack")
        .expect("the pack");
    assert!(pack.start_count > 0.0);
    // Strength: the standing soldiers' worth, a bare person being 1.0 - so a standing group is worth at
    // least its headcount rounded, armed or not, and a group nobody stands in is worth nothing.
    assert!(
        army.strength as f32 >= army.standing.round() - 1.0
            && (army.standing <= 0.0 || army.strength > 0),
        "army strength {} for {} standing",
        army.strength,
        army.standing
    );
    assert!(
        pack.standing <= 0.0 || pack.strength > 0,
        "the pack is worth something while it stands: {} for {} standing",
        pack.strength,
        pack.standing
    );
    assert!(
        pack.killed + pack.wounded > 0.0 || army.killed + army.wounded > 0.0,
        "blows were struck"
    );

    // The break point is the engine's own figure: the pack's is its species' own `break_point`
    // (the wolf sniffs and leaves), the army's a headcount-weighted blend of the two stances'
    // levers; both are raised to the `break_min_losses` floor of their start headcount.
    let battle_levers = core_sim::CombatConfig::builtin().battle.clone();
    let wolf_break_point = core_sim::FaunaConfig::builtin()
        .species_by_display("Grey Wolf Pack")
        .and_then(|def| def.break_point)
        .expect("the wolf authors its own break point");
    let floored =
        |share: f32, start: f32| share.max(battle_levers.break_min_losses / start).min(1.0);
    let wolf_break_point = floored(wolf_break_point, pack.start_count);
    assert!(
        (pack.break_point - wolf_break_point).abs() < f32::EPSILON * 8.0,
        "pack break point {}",
        pack.break_point
    );
    let (low, high) = (
        battle_levers
            .break_point_attack
            .min(battle_levers.break_point_defence),
        battle_levers
            .break_point_attack
            .max(battle_levers.break_point_defence),
    );
    let (low, high) = (
        floored(low, army.start_count),
        floored(high, army.start_count),
    );
    assert!(
        army.break_point >= low && army.break_point <= high && army.break_point > 0.0,
        "army break point {} outside {low}..={high}",
        army.break_point
    );
}

/// **An onlooker gets the battle (#988).** A people with no part in a camp battle receives it exactly
/// when the camp's tile is `Active` on its map, named on both sides; the participants' reach is unchanged.
#[test]
fn a_people_that_can_see_a_camp_battle_receives_it_and_one_that_cannot_does_not() {
    const ONLOOKER: FactionId = FactionId(7);
    let (mut app, band_id) = camp_with_a_pack();
    run_turn(&mut app);
    let frame = decoded_frame(&mut app);
    let own = frame.battles.first().expect("the camp's own battle");
    assert_eq!(own.camp, band_id, "the participant's reach is unchanged");
    assert!(own.has_camp_faction && own.camp_faction == PLAYER);
    assert!(!own.camp_name.is_empty(), "the camp is named");
    let camp = {
        let band = player_band(&frame);
        UVec2::new(band.current_x, band.current_y)
    };

    let blind = frame_for(&mut app, ONLOOKER);
    assert!(blind.battles.is_empty(), "no sight of the camp, no battle");

    light(&mut app, ONLOOKER, camp);
    let seen = frame_for(&mut app, ONLOOKER);
    assert_eq!(
        seen.battles.len(),
        1,
        "the lit camp's battle is on the wire"
    );
    let battle = &seen.battles[0];
    assert_eq!(battle.camp, band_id);
    assert!(battle.has_camp_faction && battle.camp_faction == PLAYER);
    assert_eq!(battle.camp_name, own.camp_name);
    assert_eq!(
        (battle.camp_x, battle.camp_y),
        (camp.x, camp.y),
        "the camp's tile rides so an onlooker can place it"
    );
    assert!(!battle.groups.is_empty(), "the groups ride with it");

    // Sight of some other tile is not sight of the camp.
    let (mut other, _) = camp_with_a_pack();
    run_turn(&mut other);
    let elsewhere = {
        let frame = decoded_frame(&mut other);
        let band = player_band(&frame);
        UVec2::new(band.current_x + 5, band.current_y)
    };
    light(&mut other, ONLOOKER, elsewhere);
    assert!(frame_for(&mut other, ONLOOKER).battles.is_empty());
}

/// **The cohort row carries the Warrior card as a battle would muster it.**
#[test]
fn the_cohort_row_carries_the_warrior_cards_numbers() {
    let (mut app, _band_id) = camp_with_a_pack();
    let frame = decoded_frame(&mut app);
    let band = player_band(&frame);

    let guard = player_guard(&frame);
    assert!(
        guard.defence_share > 0.0 && guard.defence_share <= 1.0,
        "the opening share: {}",
        guard.defence_share
    );
    assert!(guard.pursue);
    assert!(
        band.army_toe.iter().any(|row| row.item == CLUB_ITEM),
        "the army's kit names the clubs: {:?}",
        band.army_toe
    );
    assert!(band.armed_count > 0.0, "armed: {}", band.armed_count);
    assert_eq!(
        band.armed_short, band.militia_short,
        "a club for every warrior: only the called-up workers go short"
    );
}

/// **A card set by the command is what the next frame shows.**
#[test]
fn a_warrior_settings_command_changes_the_card_the_frame_shows() {
    let (mut app, band_id) = camp_with_a_pack();
    core_sim::battle::orders::apply_warrior_settings(
        &mut app.world,
        FactionId(PLAYER),
        band_id,
        Some(0.25),
        Some(2),
        Some(false),
        None,
    )
    .expect("the card is set");
    let frame = decoded_frame(&mut app);
    let band = player_band(&frame);
    let guard = player_guard(&frame);
    assert_eq!(guard.defence_share, 0.25);
    assert_eq!(band.militia, 2);
    assert!(!guard.pursue);
}

/// **The militia's shortfall rides apart from the card's armed-short total.** Every club is in the
/// army's hands, so a call for everyone leaves the called workers bare: `militiaShort` is that
/// part, and `armedShort` is at least it.
#[test]
fn a_militia_call_no_weapon_can_arm_reads_as_militia_short() {
    let (mut app, band_id) = camp_with_a_pack();
    core_sim::battle::orders::apply_warrior_settings(
        &mut app.world,
        FactionId(PLAYER),
        band_id,
        None,
        Some(MILITIA_ALL),
        None,
        None,
    )
    .expect("the card is set");
    let frame = decoded_frame(&mut app);
    let band = player_band(&frame);
    assert!(
        band.militia_short > 0.0,
        "militia short: {}",
        band.militia_short
    );
    assert!(band.armed_short >= band.militia_short);
}

/// **The battle layer's fields reach the decoded frame**: the front order on the card and on each
/// group, the band's skill with its tier word, the group's tiredness and skill, and surprise.
#[test]
fn the_front_order_skill_tiredness_and_surprise_reach_the_decoded_frame() {
    let (mut app, band_id) = camp_with_a_pack();
    core_sim::battle::orders::apply_warrior_settings(
        &mut app.world,
        FactionId(PLAYER),
        band_id,
        None,
        None,
        None,
        Some("wear_down"),
    )
    .expect("the card is set");
    let frame = decoded_frame(&mut app);
    let band = player_band(&frame);
    assert_eq!(player_guard(&frame).front_order, "wear_down");
    assert_eq!(band.army_skill_tier, "raw");
    assert_eq!(band.militia_skill_tier, "raw");

    run_turn(&mut app);
    let frame = decoded_frame(&mut app);
    let battle = &frame.battles[0];
    let army = battle
        .groups
        .iter()
        .find(|g| g.kind == "army")
        .expect("an army");
    let pack = battle
        .groups
        .iter()
        .find(|g| g.kind == "pack")
        .expect("the pack");
    assert_eq!(army.front_order, "wear_down");
    assert!(army.tiredness > 0.0, "a fought army is tired");
    assert!(pack.tiredness > 0.0, "and so is the pack");
    assert!(army.skill > 0.0, "battle taught the army");
    assert_eq!(pack.skill, 0.0);
    assert!(
        army.contingents.iter().any(|c| c.tiredness > 0.0),
        "the contingent rows carry tiredness"
    );
    // The pack stood on a tile the camp's band was watching the turn before: no surprise.
    assert!(!battle.surprised_defence, "the camp had the pack in sight");
    assert!(!battle.surprised_attack);
    let band = player_band(&frame);
    assert!(
        band.army_skill > 0.0,
        "the band keeps what the battle taught"
    );
}

/// **The cohort row carries the band's last camp battle, the very count the battle panel shows, and
/// what the militia could answer with** (#975).
#[test]
fn the_cohort_row_carries_the_last_camp_battle_and_the_militia_that_can_answer() {
    let (mut app, _band_id) = camp_with_a_pack();
    assert!(
        !player_band(&decoded_frame(&mut app)).has_last_battle,
        "no battle fought yet"
    );
    run_turn(&mut app);
    let frame = decoded_frame(&mut app);
    let battle = &frame.battles[0];
    let band = player_band(&frame);
    let ledger = |kind: &str, f: fn(&sim_schema::BattleGroupState) -> f32| -> f32 {
        battle.groups.iter().filter(|g| g.kind == kind).map(f).sum()
    };
    assert!(band.has_last_battle);
    assert_eq!(u64::from(band.last_battle_id), battle.id);
    assert!(u64::from(band.last_battle_turn) >= battle.started_turn);
    assert_eq!(
        band.last_battle_killed,
        (ledger("army", |g| g.killed) + ledger("militia", |g| g.killed) + battle.hidden_killed)
            .round() as u32
    );
    assert_eq!(
        band.last_battle_wounded,
        (ledger("army", |g| g.wounded) + ledger("militia", |g| g.wounded) + battle.hidden_wounded)
            .round() as u32
    );
    assert_eq!(
        band.last_battle_militia_killed,
        ledger("militia", |g| g.killed).round() as u32
    );
}

/// **`militiaCanAnswer` is the muster's own called count**: the card's militia less whoever the
/// wounds took out of the fighting pool, and the number a battle would call.
#[test]
fn militia_can_answer_drops_with_the_wounded_and_is_what_the_muster_calls() {
    let (mut app, band_id) = camp_with_a_pack();
    core_sim::battle::orders::apply_warrior_settings(
        &mut app.world,
        FactionId(PLAYER),
        band_id,
        None,
        Some(MILITIA_ALL),
        None,
        None,
    )
    .expect("the card is set");
    let before = player_band(&decoded_frame(&mut app)).militia_can_answer;
    assert!(
        before > 0 && before < MILITIA_ALL,
        "bounded by the workers in camp, not the setting: {before}"
    );
    const WOUNDED: u32 = 50;
    let entity = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| id.0 == band_id)
            .map(|(entity, _)| entity)
            .expect("the band entity")
    };
    app.world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .apply_wounded(
            Scalar::from_f32(WOUNDED as f32),
            Scalar::from_f32(0.0),
            core_sim::wounds::wound_clock(3),
        );
    let frame = decoded_frame(&mut app);
    let band = player_band(&frame);
    assert_eq!(band.militia_can_answer, before - WOUNDED);
    assert_eq!(band.militia, MILITIA_ALL, "the card's setting is untouched");
    // The same call the muster makes: what a battle would field of the militia.
    let called = band.militia_short + band.militia_toe.iter().map(|r| r.count).sum::<f32>();
    assert_eq!(called, band.militia_can_answer as f32);
}

/// **The last camp battle rides the checkpoint and the save** (#975).
#[test]
fn the_last_camp_battle_round_trips_the_checkpoint_and_the_save() {
    use core_sim::save::{decode_save, encode_save};
    use core_sim::sim_state::{capture_sim_state, restore_sim_state};
    let (mut app, band_id) = camp_with_a_pack();
    run_turn(&mut app);
    let entity = {
        let mut query = app.world.query::<(Entity, &BandId)>();
        query
            .iter(&app.world)
            .find(|(_, id)| id.0 == band_id)
            .map(|(entity, _)| entity)
            .expect("the band entity")
    };
    let record = app
        .world
        .get::<PopulationCohort>(entity)
        .unwrap()
        .last_camp_battle
        .expect("the camp fought");
    let checkpoint = capture_sim_state(&app.world);
    app.world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .last_camp_battle = None;
    restore_sim_state(&mut app.world, &checkpoint);
    let restored = app
        .world
        .query::<(&BandId, &PopulationCohort)>()
        .iter(&app.world)
        .find(|(id, _)| id.0 == band_id)
        .map(|(_, cohort)| cohort.last_camp_battle)
        .expect("the band is restored");
    assert_eq!(restored, Some(record));
    let blob = encode_save(&app.world).expect("the world encodes");
    let (_, payload) = decode_save(&blob).expect("the save decodes");
    let saved = payload
        .sim
        .bands
        .iter()
        .find(|b| b.id.0 == band_id)
        .expect("the band is saved");
    assert_eq!(saved.cohort.last_camp_battle, Some(record));
}

/// **A pack's raid on a camp is no battle between peoples**: an onlooker that can see it gets the
/// battle on the wire but no `battle_witnessed` line.
#[test]
fn a_pack_raid_seen_by_an_onlooker_gives_it_no_witness_line() {
    const ONLOOKER: FactionId = FactionId(1);
    let (mut app, band_id) = camp_with_a_pack();
    app.insert_resource(core_sim::FactionRegistry::with_ai_factions(1));
    let (parent, camp) = {
        let mut query = app.world.query::<(Entity, &BandId, &PopulationCohort)>();
        let (entity, _, cohort) = query
            .iter(&app.world)
            .find(|(_, id, _)| id.0 == band_id)
            .expect("the camp");
        let tile = app
            .world
            .get::<core_sim::Tile>(cohort.current_tile)
            .unwrap();
        (entity, tile.position)
    };
    common::army_rig::plant_camp_of(&mut app, parent, ONLOOKER, camp);
    run_turn(&mut app);
    let seen = frame_for(&mut app, ONLOOKER);
    assert_eq!(
        seen.battles.len(),
        1,
        "the lit camp's battle is on the wire"
    );
    let settled = |app: &App| {
        app.world
            .resource::<core_sim::CommandEventLog>()
            .iter()
            .any(|e| e.kind == core_sim::CommandEventKind::BattleEnded)
    };
    for _ in 0..WATCHED_TURNS {
        if settled(&app) {
            break;
        }
        run_turn(&mut app);
    }
    let frame = frame_for(&mut app, ONLOOKER);
    let log = app.world.resource::<core_sim::CommandEventLog>();
    assert!(
        log.iter()
            .any(|e| e.kind == core_sim::CommandEventKind::BattleEnded),
        "the raid settled, so a witness line was due had a people fought it"
    );
    assert!(
        !log.iter()
            .any(|e| e.kind == core_sim::CommandEventKind::BattleWitnessed),
        "a pack has no people to watch"
    );
    assert!(
        !frame
            .command_events
            .iter()
            .any(|e| e.kind == "battle_witnessed"),
        "a pack has no people to watch"
    );
}
