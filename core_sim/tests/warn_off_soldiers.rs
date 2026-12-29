//! **Soldiers sent at a source** (`docs/plan_warn_off.md` §3, §4; issue #844 slice 4): the reason
//! gate, the scatter on arrival, the hold, raze and take, peace, and the wire - all through the real
//! turn loop.

#![allow(dead_code)]

mod common;

use bevy::app::App;
use bevy::math::UVec2;
use bevy::prelude::{Entity, With};

use core_sim::army::march::{
    apply_unit_march_on, apply_unit_recall, apply_unit_source, apply_war_party_on,
};
use core_sim::army::{sync_order_of_battle_world, MarchPhase, OrderOfBattle, UnitId};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::warn_soldiers::{held_against, NO_REASON};
use core_sim::word::PeoplesWord;
use core_sim::{
    build_test_app, open_hostility, recapture_snapshot_in_place, run_turn, scalar_from_f32,
    split_band_from_parent, BandId, CommandEventKind, CommandEventLog, DiplomacyConfigHandle,
    FactionId, GoodsLines, Goodwill, Hostilities, HostilityCause, LaborAllocation, LaborAssignment,
    LaborTarget, PopulationCohort, RefusedDemands, ResidentBand, Scalar, SettleConfig,
    SimulationConfig, SnapshotHistory, SourcePriority, SourceRef, StayContract, StayContracts,
    StayState, ViewerFaction, DEFAULT_ESCAPEMENT_FLOOR,
};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const PLAYER: FactionId = FactionId(0);
const RIVAL: FactionId = FactionId(9);
const THIRD: FactionId = FactionId(8);
const HOME_WORKERS: f32 = 60.0;
const RIVAL_WORKERS: u32 = 10;
const WARRIORS: u32 = 40;
const RAIDERS: u32 = 8;
const STRIDE: u32 = 3;
/// A war party carries this many turns of food: plenty for every walk in these tests.
const FIELD_FOOD: u32 = 60;
const CREW: u32 = 3;
/// How far (hexes) the soldiers' camp stands from the source.
const HOME_DISTANCE: u32 = 4;
/// Turns a march is given to reach and hold a source.
const MARCH_TURNS: u32 = 12;
/// Turns a herd is kept at the hunters' own camp.
const SHELTER_TURNS: u32 = 8;

struct Rig {
    app: App,
    home_id: BandId,
    rival: Entity,
    rival_id: BandId,
    /// A second band of the rival people.
    rival_b: Entity,
    /// A band of a third people, working the same source.
    third: Entity,
    source: UVec2,
}

fn band(app: &mut App, id: BandId) -> Entity {
    let mut query = app.world.query::<(Entity, &BandId)>();
    query
        .iter(&app.world)
        .find(|(_, b)| **b == id)
        .map(|(e, _)| e)
        .unwrap()
}

fn stock(app: &mut App, band: Entity, workers: f32) {
    let mut cohort = app.world.get_mut::<PopulationCohort>(band).unwrap();
    cohort.working = Scalar::from_f32(workers);
    cohort.sync_size();
    cohort
        .stores
        .add_food("dry", scalar_from_f32(workers * 40.0));
}

fn place(app: &mut App, entity: Entity, at: UVec2) {
    let tile = app
        .world
        .resource::<core_sim::TileRegistry>()
        .index(at.x, at.y)
        .unwrap();
    let mut cohort = app.world.get_mut::<PopulationCohort>(entity).unwrap();
    cohort.current_tile = tile;
    cohort.home = tile;
}

fn split_to(app: &mut App, parent: Entity, faction: FactionId) -> Entity {
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let split = split_band_from_parent(&mut app.world, parent, RIVAL_WORKERS, &settle)
        .expect("the parent can split");
    let entity = band(app, split.band);
    app.world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .faction = faction;
    entity
}

fn id_of(app: &App, entity: Entity) -> BandId {
    *app.world.get::<BandId>(entity).unwrap()
}

fn rig() -> Rig {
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
    app.world.get_mut::<LaborAllocation>(home).unwrap().militia = WARRIORS;
    let rival = split_to(&mut app, home, RIVAL);
    let rival_b = split_to(&mut app, home, RIVAL);
    let third = split_to(&mut app, home, THIRD);
    sync_order_of_battle_world(&mut app.world);
    run_turn(&mut app);
    for entity in [home, rival, rival_b, third] {
        stock(&mut app, entity, HOME_WORKERS);
    }
    // The source: a real forage patch. Both rival bands and the third camp sit beside it; the
    // soldiers' camp stands `HOME_DISTANCE` hexes off.
    let source = {
        let sites = app.world.resource::<core_sim::FoodSiteRegistry>();
        *app.world
            .resource::<core_sim::ForageRegistry>()
            .patches
            .keys()
            .filter(|tile| sites.is_site(**tile))
            // The lowest position: the registry is a hash map, so `find` would pick another each run.
            .min_by_key(|tile| (tile.y, tile.x))
            .expect("the world has a gathering site bearing a patch")
    };
    let width = app.world.resource::<core_sim::TileRegistry>().width;
    let height = app.world.resource::<core_sim::TileRegistry>().height;
    let beside = UVec2::new((source.x + 1) % width, source.y);
    let off = UVec2::new((source.x + HOME_DISTANCE) % width, source.y % height);
    for entity in [rival, rival_b, third] {
        place(&mut app, entity, beside);
    }
    place(&mut app, home, off);
    sync_order_of_battle_world(&mut app.world);
    common::flatten_land(&mut app.world);
    common::set_foot_pace(&mut app.world, STRIDE);
    app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let rival_id = id_of(&app, rival);
    Rig {
        app,
        home_id,
        rival,
        rival_id,
        rival_b,
        third,
        source,
    }
}

fn forage(tile: UVec2) -> LaborTarget {
    LaborTarget::Forage {
        tile,
        floor: DEFAULT_ESCAPEMENT_FLOOR,
        species: None,
        take_species: Default::default(),
    }
}

fn row(target: LaborTarget, workers: u32) -> LaborAssignment {
    LaborAssignment {
        party: None,
        muster_crew: 0,
        planned_crew: 0,
        scouting_range: 0,
        scouting_reach: 0,
        for_tribe: None,
        scouting_stretch: 1.0,
        max_workers: None,
        staffing: Default::default(),
        target,
        workers,
        kit: None,
        priority: SourcePriority::Normal,
    }
}

fn set_rows(app: &mut App, entity: Entity, rows: Vec<LaborAssignment>) {
    app.world
        .get_mut::<LaborAllocation>(entity)
        .unwrap()
        .assignments = rows;
}

fn work(rig: &mut Rig, entities: &[Entity]) {
    for entity in entities {
        set_rows(&mut rig.app, *entity, vec![row(forage(rig.source), CREW)]);
    }
}

fn src(rig: &Rig) -> SourceRef {
    SourceRef::tile(rig.source)
}

fn refuse_demand(rig: &mut Rig) {
    let source = src(rig);
    rig.app
        .world
        .resource_mut::<RefusedDemands>()
        .record(PLAYER, RIVAL, source, 0);
}

fn send(rig: &mut Rig) -> Result<UnitId, String> {
    send_n(rig, RAIDERS)
}

fn send_n(rig: &mut Rig, raiders: u32) -> Result<UnitId, String> {
    let source = src(rig);
    apply_war_party_on(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        raiders,
        rig.rival_id.0,
        0,
        Some(source),
        Some(FIELD_FOOD),
    )
    .map(|applied| applied.unit)
    .map_err(|refusal| format!("{refusal:?}"))
}

fn phase(app: &App, unit: UnitId) -> Option<MarchPhase> {
    app.world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|u| u.march.as_ref())
        .map(|m| m.phase)
}

fn holding(app: &App, unit: UnitId) -> bool {
    matches!(phase(app, unit), Some(MarchPhase::HoldingSource { .. }))
}

fn march_until_holding(rig: &mut Rig, unit: UnitId) {
    for _ in 0..MARCH_TURNS {
        run_turn(&mut rig.app);
        if holding(&rig.app, unit) {
            return;
        }
    }
    panic!(
        "the unit never held the source; phase {:?}",
        phase(&rig.app, unit)
    );
}

/// The rig with a reason standing, both rival bands and the third people working the source, and
/// soldiers sent and holding.
fn holding_rig() -> (Rig, UnitId) {
    holding_rig_of(RAIDERS)
}

fn holding_rig_of(raiders: u32) -> (Rig, UnitId) {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    refuse_demand(&mut rig);
    let unit = send_n(&mut rig, raiders).expect("the soldiers are sent");
    march_until_holding(&mut rig, unit);
    (rig, unit)
}

fn rows_on(app: &App, entity: Entity) -> usize {
    app.world
        .get::<LaborAllocation>(entity)
        .unwrap()
        .assignments
        .iter()
        .filter(|a| a.workers > 0)
        .count()
}

fn event_count(app: &App, kind: CommandEventKind, faction: FactionId, status: &str) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| {
            e.kind == kind
                && e.faction == faction
                && e.detail.as_deref().is_some_and(|d| d.contains(status))
        })
        .count()
}

fn attacked(app: &App) -> f32 {
    app.world.resource::<Goodwill>().get(RIVAL, PLAYER).attacked
}

fn people(app: &App, entity: Entity) -> f32 {
    app.world.get::<PopulationCohort>(entity).unwrap().size as f32
}

// ---- the reason gate -----------------------------------------------------------------------

#[test]
fn no_reason_is_refused() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    // A tribe with no refusal, hostility or contract has no reason (a tribeless people that works
    // the place has one: `a_people_with_no_tribe_scatters_a_place_it_works_too`).
    common::tribe_stub::give_tribe(&mut rig.app.world, PLAYER, rig.home_id);
    let refusal = send(&mut rig).expect_err("no reason, no soldiers");
    assert!(refusal.contains("ask them to leave first"), "{refusal}");
    assert!(refusal.contains(NO_REASON) || refusal.contains("no reason"));
}

#[test]
fn a_people_with_no_tribe_scatters_a_place_it_works_too_and_opens_hostility() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    let home = band(&mut rig.app, rig.home_id);
    work(&mut rig, &[home]);
    assert!(!core_sim::has_tribe(&rig.app.world, PLAYER), "no tribe");
    // No refusal, no hostility, no contract: the one reason is the shared ground.
    let unit = send(&mut rig).expect("a tribeless people fights for a place it works too");
    // The turn loop restaffs rows: keep the sender's crew on the place, as the player would.
    for _ in 0..MARCH_TURNS {
        if holding(&rig.app, unit) {
            break;
        }
        work(&mut rig, &[rival, rival_b, third, home]);
        run_turn(&mut rig.app);
    }
    assert!(holding(&rig.app, unit), "phase {:?}", phase(&rig.app, unit));
    assert!(rig
        .app
        .world
        .resource::<Hostilities>()
        .is_hostile(PLAYER, RIVAL));
}

#[test]
fn a_people_with_no_tribe_that_does_not_work_the_place_is_told_so() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    let refusal = send(&mut rig).expect_err("tribeless and not working it");
    assert!(
        refusal.contains(core_sim::warn_soldiers::NOT_WORKED_BY_YOU),
        "{refusal}"
    );
}

#[test]
fn a_tribe_with_no_refusal_hostility_or_contract_is_still_refused_even_working_the_place() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    let home = band(&mut rig.app, rig.home_id);
    work(&mut rig, &[home]);
    common::tribe_stub::give_tribe(&mut rig.app.world, PLAYER, rig.home_id);
    let refusal = send(&mut rig).expect_err("a tribe must ask first");
    assert!(refusal.contains("ask them to leave first"), "{refusal}");
}

#[test]
fn a_refused_demand_allows_the_order_even_with_nobody_in_sight() {
    let mut rig = rig();
    // Nobody works it, and fog is on: a refused demand on a tile still allows the march.
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = true;
    refuse_demand(&mut rig);
    assert!(send(&mut rig).is_ok());
}

#[test]
fn hostility_allows_the_order_only_with_the_source_worked_and_in_sight() {
    let mut rig = rig();
    open_hostility(
        &mut rig.app.world,
        RIVAL,
        PLAYER,
        None,
        HostilityCause::Field,
    );
    // Nobody of theirs works it: the one refusal, not a leak.
    let refusal = send(&mut rig).expect_err("nobody there");
    assert!(refusal.contains("nobody of theirs"), "{refusal}");
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    assert!(send(&mut rig).is_ok());
}

#[test]
fn a_stay_contract_with_the_sender_allows_the_order() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    let source = src(&rig);
    rig.app
        .world
        .resource_mut::<StayContracts>()
        .add(StayContract {
            payer: RIVAL,
            demander: PLAYER,
            source,
            goods: GoodsLines::default(),
            turns: 5,
            state: StayState::Running { ends_turn: 99 },
        });
    assert!(send(&mut rig).is_ok());
}

#[test]
fn a_source_on_a_camp_hex_is_refused_as_a_march_on_the_camp() {
    let mut rig = rig();
    let camp = {
        let tile = rig
            .app
            .world
            .get::<PopulationCohort>(rig.rival)
            .unwrap()
            .current_tile;
        rig.app.world.get::<core_sim::Tile>(tile).unwrap().position
    };
    rig.source = camp;
    refuse_demand(&mut rig);
    let refusal = send(&mut rig).expect_err("their camp stands there");
    assert!(refusal.contains("march on the camp"), "{refusal}");
}

#[test]
fn an_own_people_target_is_refused() {
    let mut rig = rig();
    let source = src(&rig);
    let refusal = apply_war_party_on(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        RAIDERS,
        rig.home_id.0,
        0,
        Some(source),
        Some(FIELD_FOOD),
    );
    assert!(refusal.is_err());
}

// ---- the scatter ---------------------------------------------------------------------------

#[test]
fn a_scatter_ends_every_row_of_that_people_and_nobody_dies() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    refuse_demand(&mut rig);
    let before = people(&rig.app, rival) + people(&rig.app, rival_b);
    // The crews paid the turn before: the liveness half of the zero-take check.
    run_turn(&mut rig.app);
    let paid: f32 = [rival, rival_b]
        .iter()
        .flat_map(|e| {
            rig.app
                .world
                .get::<LaborAllocation>(*e)
                .unwrap()
                .last_yields
                .iter()
                .map(|y| y.actual)
                .collect::<Vec<_>>()
        })
        .sum();
    assert!(paid > 0.0, "the crews took something the turn before");
    let unit = send(&mut rig).expect("sent");
    march_until_holding(&mut rig, unit);
    // The turn the scatter lands in: both bands' rows end, and that turn's take is lost.
    assert_eq!(rows_on(&rig.app, rival), 0);
    assert_eq!(rows_on(&rig.app, rival_b), 0);
    assert!(
        rig.app
            .world
            .resource::<core_sim::battle::Battles>()
            .by_id
            .is_empty(),
        "no battle: nobody is hurt"
    );
    let after = people(&rig.app, rival) + people(&rig.app, rival_b);
    assert!(
        after >= before,
        "nobody died in the scatter: {before} people before, {after} after"
    );
    // A third people's crew on the same tile is untouched.
    assert_eq!(rows_on(&rig.app, third), 1);
}

#[test]
fn a_scatter_loses_that_turns_take_and_what_is_built_still_stands() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    {
        let source = rig.source;
        let mut patches = rig.app.world.resource_mut::<core_sim::ForageRegistry>();
        patches.patches.get_mut(&source).unwrap().owner = Some(RIVAL);
    }
    refuse_demand(&mut rig);
    let unit = send(&mut rig).expect("sent");
    march_until_holding(&mut rig, unit);
    // Ownership kept, rows gone, no row staffed back (the unit still holds).
    let owner = rig
        .app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .get(&rig.source)
        .unwrap()
        .owner;
    assert_eq!(owner, Some(RIVAL));
    for entity in [rival, rival_b] {
        let take: f32 = rig
            .app
            .world
            .get::<LaborAllocation>(entity)
            .unwrap()
            .last_yields
            .iter()
            .map(|y| y.actual)
            .sum();
        assert_eq!(take, 0.0, "that turn's take is lost");
    }
}

#[test]
fn goodwill_is_charged_once_and_hostility_opens_even_after_a_fight_and_a_return() {
    let (mut rig, unit) = holding_rig();
    let cost = rig
        .app
        .world
        .resource::<DiplomacyConfigHandle>()
        .get()
        .goodwill
        .attack;
    assert!(rig
        .app
        .world
        .resource::<Hostilities>()
        .is_hostile(PLAYER, RIVAL));
    assert!((attacked(&rig.app) + cost).abs() < cost * 0.5);
    let once = attacked(&rig.app);
    for _ in 0..4 {
        run_turn(&mut rig.app);
    }
    assert!(
        attacked(&rig.app) >= once,
        "holding charges nothing more (it only fades): {} then {}",
        once,
        attacked(&rig.app)
    );
    assert_eq!(
        event_count(
            &rig.app,
            CommandEventKind::SourceScattered,
            PLAYER,
            "status=scattered"
        ),
        1
    );
    assert_eq!(
        event_count(
            &rig.app,
            CommandEventKind::SourceScattered,
            RIVAL,
            "status=scattered"
        ),
        1
    );
    let _ = unit;
}

#[test]
fn a_contract_breach_costs_the_senders_word() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    let source = src(&rig);
    rig.app
        .world
        .resource_mut::<StayContracts>()
        .add(StayContract {
            payer: RIVAL,
            demander: PLAYER,
            source,
            goods: GoodsLines::default(),
            turns: 30,
            state: StayState::Running { ends_turn: 999 },
        });
    let unit = send(&mut rig).expect("sent");
    march_until_holding(&mut rig, unit);
    let word = rig.app.world.resource::<PeoplesWord>();
    assert!(
        word.get(RIVAL, PLAYER).broken < 0.0,
        "the sender who scatters a paid-up crew breaks its word with the people it paid"
    );
    assert_eq!(
        word.get(PLAYER, RIVAL).broken,
        0.0,
        "the victim's word is untouched"
    );
    assert!(rig.app.world.resource::<StayContracts>().is_empty());
}

#[test]
fn nobody_there_means_no_hostility_and_the_unit_still_holds() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    // A standing hostility is the reason; the crews have gone home before the soldiers arrive.
    open_hostility(
        &mut rig.app.world,
        RIVAL,
        PLAYER,
        None,
        HostilityCause::Field,
    );
    let unit = send(&mut rig).expect("sent");
    for entity in [rival, rival_b, third] {
        set_rows(&mut rig.app, entity, Vec::new());
    }
    let started = attacked(&rig.app);
    march_until_holding(&mut rig, unit);
    assert!(holding(&rig.app, unit));
    assert_eq!(
        attacked(&rig.app),
        started,
        "nobody there: no goodwill charge"
    );
    assert_eq!(
        event_count(
            &rig.app,
            CommandEventKind::SourceScattered,
            PLAYER,
            "status=empty"
        ),
        1
    );
}

// ---- the hold ------------------------------------------------------------------------------

#[test]
fn the_victim_cannot_put_anyone_back_while_held_and_can_after_a_recall() {
    let (mut rig, unit) = holding_rig();
    let source = src(&rig);
    assert_eq!(held_against(&rig.app.world, RIVAL, &source), Some(PLAYER));
    let order = core_sim::labor_commands::AssignLaborOrder {
        role: "forage".to_string(),
        workers: CREW,
        target_x: Some(rig.source.x),
        target_y: Some(rig.source.y),
        ..Default::default()
    };
    let refused = core_sim::labor_commands::apply_assign_labor(
        &mut rig.app.world,
        RIVAL,
        Some(rig.rival_id.0),
        order.clone(),
    );
    let reason = refused.expect_err("held").to_string();
    assert!(reason.contains("hold"), "{reason}");
    assert!(core_sim::warn_off::promised_or_held(
        &rig.app.world,
        RIVAL,
        &source
    ));
    apply_unit_recall(&mut rig.app.world, PLAYER, unit.0).expect("recalled");
    run_turn(&mut rig.app);
    assert_eq!(held_against(&rig.app.world, RIVAL, &source), None);
    let accepted = core_sim::labor_commands::apply_assign_labor(
        &mut rig.app.world,
        RIVAL,
        Some(rig.rival_id.0),
        order,
    );
    assert!(accepted.is_ok(), "{accepted:?}");
}

#[test]
fn a_holding_unit_runs_out_of_food_and_goes_home_with_no_desertion() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    refuse_demand(&mut rig);
    let source = src(&rig);
    // Just enough food for the walk and a few turns of holding.
    let unit = apply_war_party_on(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        RAIDERS,
        rig.rival_id.0,
        0,
        Some(source),
        Some(HOME_DISTANCE * 2 + 3),
    )
    .expect("sent")
    .unit;
    let mut was_holding = false;
    for _ in 0..(MARCH_TURNS * 3) {
        run_turn(&mut rig.app);
        was_holding |= holding(&rig.app, unit);
        if was_holding && !holding(&rig.app, unit) {
            break;
        }
    }
    assert!(was_holding, "it reached the source");
    assert!(
        !holding(&rig.app, unit),
        "it turned home when the food no longer covered the walk"
    );
    assert!(
        event_count(
            &rig.app,
            CommandEventKind::SourceHoldEnded,
            PLAYER,
            "reason=food"
        ) > 0
    );
}

#[test]
fn peace_sends_a_holding_unit_home() {
    let (mut rig, unit) = holding_rig();
    core_sim::hostility::make_peace(&mut rig.app.world, PLAYER, RIVAL);
    assert!(
        !holding(&rig.app, unit),
        "peace ends the hold: {:?}",
        phase(&rig.app, unit)
    );
    let source = src(&rig);
    assert_eq!(held_against(&rig.app.world, RIVAL, &source), None);
}

#[test]
fn a_unit_already_away_can_be_retargeted_onto_a_source() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    refuse_demand(&mut rig);
    let rival_id = rig.rival_id;
    let unit = apply_war_party_on(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        RAIDERS,
        rival_id.0,
        0,
        None,
        Some(FIELD_FOOD),
    )
    .expect("sent at the camp")
    .unit;
    run_turn(&mut rig.app);
    let source = src(&rig);
    // The war party is a unit away already; a unit_march with a source retargets it in place.
    apply_unit_march_on(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        rival_id.0,
        Some(source),
        None,
        None,
    )
    .expect("retargeted onto the source");
    march_until_holding(&mut rig, unit);
}

// ---- raze and take -------------------------------------------------------------------------

fn own_patch(rig: &mut Rig) {
    let source = rig.source;
    rig.app
        .world
        .resource_mut::<core_sim::ForageRegistry>()
        .patches
        .get_mut(&source)
        .unwrap()
        .owner = Some(RIVAL);
}

#[test]
fn raze_wrecks_a_patch_and_keeps_the_unit_holding() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let applied = apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "raze", None);
    assert!(applied.is_ok(), "{applied:?}");
    let owner = rig
        .app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .get(&rig.source)
        .unwrap()
        .owner;
    assert_eq!(owner, None);
    assert!(holding(&rig.app, unit));
    // Nothing is left to raze.
    let again = apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "raze", None);
    assert!(again.is_err());
    assert!(format!("{again:?}").contains("nothing is built"));
}

#[test]
fn raze_removes_a_tile_improvement() {
    let (mut rig, unit) = holding_rig();
    let ladder = rig
        .app
        .world
        .resource::<core_sim::LadderConfigHandle>()
        .get();
    rig.app
        .world
        .resource_mut::<core_sim::TileImprovementRegistry>()
        .place(
            rig.source,
            core_sim::BranchId::new("belief"),
            RIVAL,
            &ladder,
        );
    apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "raze", None).expect("razed");
    assert!(rig
        .app
        .world
        .resource::<core_sim::TileImprovementRegistry>()
        .iter()
        .all(|found| found.tile != rig.source));
}

#[test]
fn take_makes_the_patch_the_senders_and_opens_a_row_for_the_named_band() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let applied = apply_unit_source(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        "take",
        Some(rig.home_id.0),
    );
    assert!(applied.is_ok(), "{applied:?}");
    let owner = rig
        .app
        .world
        .resource::<core_sim::ForageRegistry>()
        .patches
        .get(&rig.source)
        .unwrap()
        .owner;
    assert_eq!(owner, Some(PLAYER));
    let home = band(&mut rig.app, rig.home_id);
    let works = rig
        .app
        .world
        .get::<LaborAllocation>(home)
        .unwrap()
        .assignments
        .iter()
        .any(|a| matches!(&a.target, LaborTarget::Forage { tile, .. } if *tile == rig.source));
    assert!(works, "the named band works the taken patch");
    assert!(holding(&rig.app, unit));
}

#[test]
fn take_refuses_a_band_that_is_not_the_senders() {
    let (mut rig, unit) = holding_rig();
    let refused = apply_unit_source(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        "take",
        Some(rig.rival_id.0),
    );
    assert!(refused.is_err());
}

#[test]
fn raze_and_take_are_refused_unless_the_unit_holds_a_source() {
    let mut rig = rig();
    refuse_demand(&mut rig);
    let unit = send(&mut rig).expect("sent");
    // Still assembling, not holding.
    assert!(apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "raze", None).is_err());
    assert!(apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "take", None).is_err());
}

// ---- a checkpoint and the wire -------------------------------------------------------------

#[test]
fn a_unit_mid_hold_round_trips_a_checkpoint() {
    let (mut rig, unit) = holding_rig();
    let state = capture_sim_state(&rig.app.world);
    run_turn(&mut rig.app);
    restore_sim_state(&mut rig.app.world, &state);
    assert!(holding(&rig.app, unit));
    let crew = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|u| u.march.as_ref())
        .and_then(|m| m.crew.clone());
    assert!(
        crew.is_some(),
        "the scattered crew's memory survives the checkpoint"
    );
    let source = src(&rig);
    assert_eq!(held_against(&rig.app.world, RIVAL, &source), Some(PLAYER));
}

fn frame_for<T>(
    app: &mut App,
    viewer: FactionId,
    check: impl FnOnce(fb::WorldSnapshot<'_>) -> T,
) -> T {
    app.world.insert_resource(ViewerFaction(viewer));
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    let bytes = sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref()).to_vec();
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    check(envelope.payload_as_snapshot().expect("a snapshot"))
}

#[test]
fn the_wire_publishes_the_hold_to_its_two_peoples_and_the_unit_row_to_its_owner() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let source = rig.source;
    let home_id = rig.home_id.0;
    // The sender's unit row: status, target source, faction, and the verbs it may use.
    frame_for(&mut rig.app, PLAYER, |snapshot| {
        let army = snapshot.army().expect("army");
        let row = army
            .units()
            .expect("units")
            .iter()
            .find(|u| u.id() == unit.0)
            .expect("the unit row");
        assert_eq!(row.status(), Some("holding"));
        let target = row.targetSource().expect("target source");
        assert_eq!(target.kind(), 1);
        assert_eq!((target.x(), target.y()), (source.x, source.y));
        assert!(row.hasTargetSourceFaction());
        assert_eq!(row.targetSourceFaction(), RIVAL.0);
        assert!(row.canRaze());
        assert!(row.canTake());
        assert_eq!(row.takeBand(), home_id, "the nearest of the sender's bands");
        let held = snapshot
            .warnOff()
            .expect("warn-off")
            .heldSources()
            .expect("held");
        assert_eq!(held.len(), 1);
        let held = held.get(0);
        assert_eq!(held.holder(), PLAYER.0);
        assert_eq!(held.against(), RIVAL.0);
        assert_eq!(held.unit(), unit.0);
    });
    // The people held against sees the hold, and no unit row of the sender's.
    frame_for(&mut rig.app, RIVAL, |snapshot| {
        let held = snapshot
            .warnOff()
            .expect("warn-off")
            .heldSources()
            .expect("held");
        assert_eq!(held.len(), 1);
        let army = snapshot.army().expect("army");
        assert!(army
            .units()
            .is_none_or(|units| units.iter().all(|u| u.id() != unit.0)));
    });
    // A third people sees neither.
    frame_for(&mut rig.app, THIRD, |snapshot| {
        let held = snapshot.warnOff().expect("warn-off").heldSources();
        assert!(held.is_none_or(|held| held.is_empty()));
    });
}

/// **A SOURCE A PEOPLE PROMISED TO LEAVE HAS NO ROW ON IT**: the invariant quietly ends one a
/// player left standing; the promise is kept, not broken, and costs no word.
#[test]
fn a_row_on_a_promised_source_is_ended_quietly_and_costs_no_word() {
    let mut rig = rig();
    let rival = rig.rival;
    work(&mut rig, &[rival]);
    run_turn(&mut rig.app);
    assert!(
        rows_on(&rig.app, rival) > 0,
        "**LIVENESS**: the crew works first"
    );
    let source = src(&rig);
    rig.app
        .world
        .resource_mut::<core_sim::warn_off::LeavePromises>()
        .record(RIVAL, PLAYER, source.clone(), 0);
    let before = rig
        .app
        .world
        .resource::<PeoplesWord>()
        .get(PLAYER, RIVAL)
        .broken;
    run_turn(&mut rig.app);
    assert_eq!(
        rows_on(&rig.app, rival),
        0,
        "the row on the promised source ends"
    );
    assert!(rig
        .app
        .world
        .resource::<core_sim::warn_off::LeavePromises>()
        .contains(RIVAL, PLAYER, &source));
    assert_eq!(
        rig.app
            .world
            .resource::<PeoplesWord>()
            .get(PLAYER, RIVAL)
            .broken,
        before,
        "the promise is not broken"
    );
}

// ---- a roaming herd, a field fight, deposits, herds and the take's row -----------------------

fn a_herd_id(rig: &Rig) -> String {
    rig.app
        .world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .map(|herd| herd.id.clone())
        .min()
        .expect("the world seeds herds")
}

fn herd_at(app: &mut App, id: &str, at: UVec2) {
    let mut registry = app.world.resource_mut::<core_sim::HerdRegistry>();
    let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
    herd.current_pos = at;
}

fn herd_pos(app: &App, id: &str) -> UVec2 {
    app.world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .find(|h| h.id == id)
        .map(|h| h.current_pos)
        .expect("the herd lives")
}

fn hunt_row(id: &str) -> LaborAssignment {
    row(
        LaborTarget::Hunt {
            fauna_id: id.to_string(),
            floor: DEFAULT_ESCAPEMENT_FLOOR,
            move_with_herd: false,
            leave_kill: false,
        },
        CREW,
    )
}

/// Soldiers sent at a herd the rival hunts, with hostility the reason. Returns the herd's id, the
/// unit and the herd's source.
fn herd_send(rig: &mut Rig) -> (String, UnitId, SourceRef) {
    let id = a_herd_id(rig);
    let at = rig.source;
    herd_at(&mut rig.app, &id, at);
    let rival = rig.rival;
    set_rows(&mut rig.app, rival, vec![hunt_row(&id)]);
    open_hostility(
        &mut rig.app.world,
        RIVAL,
        PLAYER,
        None,
        HostilityCause::Field,
    );
    let source = SourceRef::Herd { id: id.clone() };
    let unit = apply_war_party_on(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        RAIDERS,
        rig.rival_id.0,
        0,
        Some(source.clone()),
        Some(FIELD_FOOD),
    )
    .map(|applied| applied.unit)
    .expect("the soldiers are sent at the herd");
    (id, unit, source)
}

/// **A ROAMING HERD IS CAUGHT, ITS HUNTERS SCATTERED, AND THE HOLD FOLLOWS IT** with the source
/// held against the rival on every turn.
#[test]
fn a_roaming_herd_is_caught_scattered_and_followed() {
    let mut rig = rig();
    let (id, unit, source) = herd_send(&mut rig);
    let rival = rig.rival;
    let mut moved = 0;
    let mut since = None;
    let mut held_turns = 0;
    for _ in 0..(MARCH_TURNS * 2) {
        // The herd walks a hex every turn, away from the soldiers' camp.
        let at = herd_pos(&rig.app, &id);
        herd_at(&mut rig.app, &id, UVec2::new(at.x, at.y + 1));
        if holding(&rig.app, unit) {
            moved += 1;
        } else {
            let hunt = vec![hunt_row(&id)];
            set_rows(&mut rig.app, rival, hunt);
        }
        run_turn(&mut rig.app);
        if let Some(MarchPhase::HoldingSource { since_turn }) = phase(&rig.app, unit) {
            assert_eq!(
                *since.get_or_insert(since_turn),
                since_turn,
                "following the herd is not a new hold"
            );
            assert_eq!(
                held_against(&rig.app.world, RIVAL, &source),
                Some(PLAYER),
                "the herd is held against the rival on every turn"
            );
            held_turns += 1;
        } else if since.is_some() {
            panic!(
                "the hold broke while following the herd: {:?}",
                phase(&rig.app, unit)
            );
        }
        if held_turns >= 4 {
            break;
        }
    }
    assert!(moved >= 3, "the herd really moved while it was held");
    assert!(held_turns >= 4, "the hold followed the herd");
    assert_eq!(
        event_count(
            &rig.app,
            CommandEventKind::SourceScattered,
            PLAYER,
            "status=scattered"
        ),
        1,
        "caught and scattered once, never again"
    );
    assert_eq!(rows_on(&rig.app, rival), 0, "the hunters are scattered");
}

/// Keep the herd on the rival's camp for `turns` turns, asserting after each that the soldiers have
/// not given up; returns how many of them the herd really ended on the camp.
fn shelter_the_herd(rig: &mut Rig, id: &str, unit: UnitId, turns: u32) -> u32 {
    let camp = camp_of(&rig.app, rig.rival);
    let mut sheltered = 0;
    for _ in 0..turns {
        herd_at(&mut rig.app, id, camp);
        run_turn(&mut rig.app);
        sheltered += u32::from(herd_pos(&rig.app, id) == camp);
        assert!(
            !matches!(phase(&rig.app, unit), None | Some(MarchPhase::Returning)),
            "a herd at a camp of theirs is waited for, never given up"
        );
    }
    sheltered
}

fn camp_of(app: &App, band: Entity) -> UVec2 {
    let tile = app
        .world
        .get::<PopulationCohort>(band)
        .unwrap()
        .current_tile;
    app.world.get::<core_sim::Tile>(tile).unwrap().position
}

fn position_of(app: &mut App, unit: UnitId) -> UVec2 {
    let party = core_sim::army::march::find_party(&mut app.world, unit).expect("the unit is away");
    camp_of(app, party)
}

/// **A HERD THAT WANDERS ONTO THE HUNTERS' OWN CAMP IS WAITED FOR**, on the march and while held:
/// the soldiers stop beside the camp, and scatter the hunters once the herd is off it.
#[test]
fn a_herd_at_their_camp_is_waited_for_and_caught_when_it_leaves() {
    let mut rig = rig();
    let (id, unit, source) = herd_send(&mut rig);
    let rival = rig.rival;
    assert!(shelter_the_herd(&mut rig, &id, unit, SHELTER_TURNS) >= SHELTER_TURNS / 2);
    assert!(!holding(&rig.app, unit), "nothing is held at their camp");
    let camp = camp_of(&rig.app, rival);
    let at = position_of(&mut rig.app, unit);
    assert_eq!(
        at.x.abs_diff(camp.x).max(at.y.abs_diff(camp.y)),
        1,
        "it waits beside the camp, not on it"
    );
    assert_eq!(
        event_count(
            &rig.app,
            CommandEventKind::SourceScattered,
            PLAYER,
            "status=scattered"
        ),
        0
    );
    // Off the camp: caught, scattered and held.
    let off = rig.source;
    for _ in 0..MARCH_TURNS {
        if holding(&rig.app, unit) {
            break;
        }
        herd_at(&mut rig.app, &id, off);
        set_rows(&mut rig.app, rival, vec![hunt_row(&id)]);
        run_turn(&mut rig.app);
    }
    let Some(MarchPhase::HoldingSource { since_turn }) = phase(&rig.app, unit) else {
        panic!("it holds the herd: {:?}", phase(&rig.app, unit));
    };
    // Back onto the camp while held: still held, and the same hold.
    assert!(shelter_the_herd(&mut rig, &id, unit, SHELTER_TURNS) >= SHELTER_TURNS / 2);
    assert_eq!(
        phase(&rig.app, unit),
        Some(MarchPhase::HoldingSource { since_turn })
    );
    assert_eq!(
        held_against(&rig.app.world, RIVAL, &source),
        Some(PLAYER),
        "a herd at their camp is still held against them"
    );
    // The wait lasts as long as the food does.
    let party = core_sim::army::march::find_party(&mut rig.app.world, unit).unwrap();
    rig.app
        .world
        .get_mut::<PopulationCohort>(party)
        .unwrap()
        .stores
        .take_food_mix(Scalar::from_f32(f32::from(u16::MAX)));
    herd_at(&mut rig.app, &id, camp);
    run_turn(&mut rig.app);
    assert_eq!(phase(&rig.app, unit), Some(MarchPhase::Returning));
}

/// A herd that dies sends the holder home.
#[test]
fn a_herd_that_dies_sends_the_unit_home() {
    let mut rig = rig();
    let (id, unit, _source) = herd_send(&mut rig);
    let rival = rig.rival;
    for _ in 0..(MARCH_TURNS * 2) {
        if holding(&rig.app, unit) {
            break;
        }
        set_rows(&mut rig.app, rival, vec![hunt_row(&id)]);
        run_turn(&mut rig.app);
    }
    assert!(holding(&rig.app, unit), "**LIVENESS**: it holds the herd");
    rig.app
        .world
        .resource_mut::<core_sim::HerdRegistry>()
        .herds
        .retain(|h| h.id != id);
    run_turn(&mut rig.app);
    assert_eq!(phase(&rig.app, unit), Some(MarchPhase::Returning));
}

/// A holder that outnumbers the rival's party; the rival's party.
const STRONG_HOLDER: u32 = 36;
const GATE_PARTY: u32 = 2;

/// The rival's war party, `count` strong, marching on the player's home camp: it meets the unit.
fn rival_chases(rig: &mut Rig, _unit: UnitId, count: u32) -> UnitId {
    let rival = rig.rival;
    // The rival's camp stands on the far side of the source, so its march on the home camp runs
    // through the soldiers.
    let width = rig.app.world.resource::<core_sim::TileRegistry>().width;
    let west = UVec2::new(
        (rig.source.x + width - HOME_DISTANCE + 1) % width,
        rig.source.y,
    );
    place(&mut rig.app, rival, west);
    sync_order_of_battle_world(&mut rig.app.world);
    // Bare hands on both sides: the count alone decides the field.
    *rig.app
        .world
        .get_mut::<core_sim::BandEquipment>(rival)
        .unwrap() = core_sim::BandEquipment::default();
    rig.app
        .world
        .get_mut::<LaborAllocation>(rival)
        .unwrap()
        .militia = count;
    core_sim::army::march::apply_war_party(
        &mut rig.app.world,
        RIVAL,
        rig.rival_id.0,
        count,
        rig.home_id.0,
        0,
        Some(FIELD_FOOD),
    )
    .expect("the rival marches on the home camp")
    .unit
}

fn field_battle_of(app: &App, unit: UnitId) -> Option<core_sim::battle::Battle> {
    app.world
        .resource::<core_sim::battle::Battles>()
        .by_id
        .values()
        .find(|b| b.site.camp().is_none() && b.groups.iter().any(|g| g.unit == Some(unit)))
        .cloned()
}

fn attacker_of(rig: &mut Rig, battle: &core_sim::battle::Battle) -> Option<FactionId> {
    let mut bands = rig
        .app
        .world
        .query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>();
    let peoples: std::collections::BTreeMap<BandId, FactionId> = bands
        .iter(&rig.app.world)
        .map(|(id, cohort)| (*id, cohort.faction))
        .collect();
    let oob = rig.app.world.resource::<OrderOfBattle>();
    core_sim::hostility::field_attacker(battle, oob, &peoples).map(|(attacker, _, _)| attacker)
}

/// Turns until a field battle with `unit` has settled; returns its last snapshot.
fn fight_until_settled(rig: &mut Rig, unit: UnitId) -> core_sim::battle::Battle {
    for _ in 0..MARCH_TURNS {
        run_turn(&mut rig.app);
        if let Some(battle) = field_battle_of(&rig.app, unit) {
            if battle.outcome.is_some() {
                return battle;
            }
        }
    }
    panic!("no field battle settled; phase {:?}", phase(&rig.app, unit));
}

/// **AN ATTACKED HOLDER FIGHTS; THE WINNER HOLDS AGAIN**, and the holder is the attacker.
#[test]
fn an_attacked_holder_fights_and_the_winner_holds_again() {
    let (mut rig, unit) = holding_rig_of(STRONG_HOLDER);
    let chaser = rival_chases(&mut rig, unit, GATE_PARTY);
    let mut named = None;
    let mut settled = None;
    for _ in 0..MARCH_TURNS {
        run_turn(&mut rig.app);
        if let Some(battle) = field_battle_of(&rig.app, unit) {
            named.get_or_insert_with(|| attacker_of(&mut rig, &battle));
            if battle.outcome.is_some() {
                settled = Some(battle);
                break;
            }
        }
    }
    assert!(settled.is_some(), "the field battle settles");
    assert_eq!(
        named.flatten(),
        Some(PLAYER),
        "the side holding the other's source is the attacker"
    );
    for _ in 0..MARCH_TURNS {
        if phase(&rig.app, chaser) == Some(MarchPhase::Returning) {
            break;
        }
        run_turn(&mut rig.app);
    }
    assert_eq!(
        phase(&rig.app, chaser),
        Some(MarchPhase::Returning),
        "the beaten side goes home"
    );
    for _ in 0..MARCH_TURNS {
        if holding(&rig.app, unit) {
            return;
        }
        run_turn(&mut rig.app);
    }
    panic!("the winner never held again: {:?}", phase(&rig.app, unit));
}

/// **A BEATEN HOLDER GOES HOME.**
#[test]
fn a_beaten_holder_goes_home() {
    let (mut rig, unit) = holding_rig();
    let big = HOME_WORKERS as u32 / 2;
    rival_chases(&mut rig, unit, big);
    fight_until_settled(&mut rig, unit);
    assert_eq!(phase(&rig.app, unit), Some(MarchPhase::Returning));
}

/// **A UNIT STILL MARCHING ON A SOURCE IS THE ATTACKER TOO.**
#[test]
fn a_unit_marching_on_a_source_is_the_field_attacker() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    refuse_demand(&mut rig);
    let unit = send(&mut rig).expect("sent");
    run_turn(&mut rig.app);
    rival_chases(&mut rig, unit, 1);
    let mut battle = None;
    for _ in 0..MARCH_TURNS {
        run_turn(&mut rig.app);
        if let Some(found) = field_battle_of(&rig.app, unit) {
            battle = Some(found);
            break;
        }
    }
    let battle = battle.expect("the two meet");
    assert_eq!(attacker_of(&mut rig, &battle), Some(PLAYER));
}

fn raised_deposit(rig: &mut Rig) {
    let source = rig.source;
    let tile = rig
        .app
        .world
        .resource::<core_sim::TileRegistry>()
        .index(source.x, source.y)
        .unwrap();
    rig.app
        .world
        .get_mut::<core_sim::Tile>(tile)
        .unwrap()
        .terrain = sim_schema::TerrainType::AlpineMountain;
    let ladder = rig
        .app
        .world
        .resource::<core_sim::LadderConfigHandle>()
        .get();
    let config = rig
        .app
        .world
        .resource::<core_sim::ExtractionConfigHandle>()
        .get();
    let capacity = core_sim::extraction::tile_deposit_capacity(
        &config,
        "stone",
        rig.app.world.get::<core_sim::Tile>(tile).unwrap(),
    );
    let rung = core_sim::shipped::extraction_quarry();
    let mut working = core_sim::extraction::DepositSource::opening(
        source,
        "stone",
        capacity,
        core_sim::shipped::root_standing(rung.branch),
    );
    let (base, width) = core_sim::extraction::deposit_rung_span(rung, &ladder);
    working.set_ladder_position(base + width, &ladder, rung.branch);
    rig.app
        .world
        .resource_mut::<core_sim::extraction::DepositRegistry>()
        .insert(working);
}

fn deposit_raised(app: &App, at: UVec2) -> bool {
    app.world
        .resource::<core_sim::extraction::DepositRegistry>()
        .source(at, "stone")
        .is_some_and(|d| d.ladder_position() > core_sim::RUNG_UNSTARTED)
}

/// Raze wrecks a raised deposit; take opens the extract row for the taking band.
#[test]
fn raze_and_take_work_a_raised_deposit() {
    let (mut rig, unit) = holding_rig();
    raised_deposit(&mut rig);
    apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "raze", None).expect("razed");
    assert!(
        !deposit_raised(&rig.app, rig.source),
        "the deposit is wild again"
    );

    let (mut rig, unit) = holding_rig();
    raised_deposit(&mut rig);
    // The deposit's tile still carries the forage patch; the crew that was scattered worked the patch.
    let applied = apply_unit_source(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        "take",
        Some(rig.home_id.0),
    );
    assert!(applied.is_ok(), "{applied:?}");
    let home = band(&mut rig.app, rig.home_id);
    let rows = &rig
        .app
        .world
        .get::<LaborAllocation>(home)
        .unwrap()
        .assignments;
    assert!(
        rows.iter()
            .any(|a| SourceRef::of_target(&a.target) == Some(src(&rig))),
        "the taking band holds a row on the source"
    );
}

/// **TAKE ON A TILE WITH BOTH A PATCH AND A DEPOSIT OPENS THE ROW THE SCATTERED CREW WORKED.**
#[test]
fn take_opens_the_row_the_scattered_crew_worked() {
    let mut rig = rig();
    raised_deposit(&mut rig);
    let (source, rival) = (rig.source, rig.rival);
    // The rival's crew quarries the stone, though a forage patch stands on the same tile.
    set_rows(
        &mut rig.app,
        rival,
        vec![row(
            LaborTarget::Extract {
                tile: source,
                material: "stone".to_string(),
                floor: DEFAULT_ESCAPEMENT_FLOOR,
            },
            CREW,
        )],
    );
    open_hostility(
        &mut rig.app.world,
        RIVAL,
        PLAYER,
        None,
        HostilityCause::Field,
    );
    let unit = send(&mut rig).expect("sent");
    for _ in 0..MARCH_TURNS {
        let rows = vec![row(
            LaborTarget::Extract {
                tile: source,
                material: "stone".to_string(),
                floor: DEFAULT_ESCAPEMENT_FLOOR,
            },
            CREW,
        )];
        if holding(&rig.app, unit) {
            break;
        }
        set_rows(&mut rig.app, rival, rows);
        run_turn(&mut rig.app);
    }
    assert!(holding(&rig.app, unit));
    let crew = rig
        .app
        .world
        .resource::<OrderOfBattle>()
        .units
        .get(&unit)
        .and_then(|u| u.march.as_ref())
        .and_then(|m| m.crew.clone())
        .expect("the scattered crew is remembered");
    assert_eq!(crew.role, "extract");
    apply_unit_source(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        "take",
        Some(rig.home_id.0),
    )
    .expect("taken");
    let home = band(&mut rig.app, rig.home_id);
    let at_source: Vec<LaborTarget> = rig
        .app
        .world
        .get::<LaborAllocation>(home)
        .unwrap()
        .assignments
        .iter()
        .filter(|a| SourceRef::of_target(&a.target) == Some(src(&rig)))
        .map(|a| a.target.clone())
        .collect();
    assert!(
        at_source
            .iter()
            .any(|t| matches!(t, LaborTarget::Extract { .. })),
        "the row opened is the quarry the crew worked"
    );
    assert!(
        at_source
            .iter()
            .all(|t| !matches!(t, LaborTarget::Forage { .. })),
        "and not the forage patch beside it"
    );
}

/// **A DEPOSIT A THIRD PEOPLE ALSO WORKS** is neither razed nor offered by `canRaze`.
#[test]
fn a_deposit_a_third_people_works_is_neither_razed_nor_offered() {
    let (mut rig, unit) = holding_rig();
    raised_deposit(&mut rig);
    let (source, third) = (rig.source, rig.third);
    set_rows(
        &mut rig.app,
        third,
        vec![row(
            LaborTarget::Extract {
                tile: source,
                material: "stone".to_string(),
                floor: DEFAULT_ESCAPEMENT_FLOOR,
            },
            CREW,
        )],
    );
    let raze = apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "raze", None);
    assert!(raze.is_err(), "the shared deposit is not razed: {raze:?}");
    assert!(deposit_raised(&rig.app, source));
    frame_for(&mut rig.app, PLAYER, |snapshot| {
        let row = snapshot
            .army()
            .expect("army")
            .units()
            .expect("units")
            .iter()
            .find(|u| u.id() == unit.0)
            .expect("the unit row");
        assert!(!row.canRaze(), "the wire gives the verb's own answer");
    });
}

/// **TAKE ON A PENNED HERD**: still tamed and penned a few turns later, under the new owner.
#[test]
fn a_taken_pen_stays_a_working_pen_under_its_new_owner() {
    let mut rig = rig();
    let ladder = core_sim::LadderConfig::builtin();
    let id = rig
        .app
        .world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .filter(|h| h.can_pen(&ladder))
        .map(|h| h.id.clone())
        .min()
        .expect("the world seeds a pennable herd");
    let beside = rig.source;
    herd_at(&mut rig.app, &id, beside);
    {
        let mut registry = rig.app.world.resource_mut::<core_sim::HerdRegistry>();
        let herd = registry.herds.iter_mut().find(|h| h.id == id).unwrap();
        herd.biomass = herd.carrying_capacity;
        herd.tame_outright(RIVAL, &ladder);
        assert!(herd.corral_at(beside, &ladder), "the species can be penned");
    }
    open_hostility(
        &mut rig.app.world,
        RIVAL,
        PLAYER,
        None,
        HostilityCause::Field,
    );
    let source = SourceRef::Herd { id: id.clone() };
    let unit = apply_war_party_on(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        RAIDERS,
        rig.rival_id.0,
        0,
        Some(source),
        Some(FIELD_FOOD),
    )
    .map(|applied| applied.unit)
    .expect("sent at the pen");
    march_until_holding(&mut rig, unit);
    apply_unit_source(
        &mut rig.app.world,
        PLAYER,
        unit.0,
        "take",
        Some(rig.home_id.0),
    )
    .expect("taken");
    for _ in 0..5 {
        run_turn(&mut rig.app);
        let registry = rig.app.world.resource::<core_sim::HerdRegistry>();
        let herd = registry
            .herds
            .iter()
            .find(|h| h.id == id)
            .expect("the herd lives");
        assert_eq!(
            herd.owner,
            Some(PLAYER),
            "the old people does not reclaim it"
        );
        assert!(herd.is_domesticated(), "still tamed");
        assert!(herd.is_corralled(), "still a working pen");
    }
}

/// **`takeBand` is the band the verb's default would use**, a band already working the source
/// included.
#[test]
fn the_wire_take_band_is_the_band_that_already_works_the_source() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let home = band(&mut rig.app, rig.home_id);
    let far = split_to(&mut rig.app, home, PLAYER);
    let (source, far_id) = (rig.source, id_of(&rig.app, far));
    // The far band is not the nearest, but it works the source.
    place(
        &mut rig.app,
        far,
        UVec2::new((source.x + 10) % 64, source.y),
    );
    set_rows(&mut rig.app, far, vec![row(forage(source), CREW)]);
    frame_for(&mut rig.app, PLAYER, |snapshot| {
        let row = snapshot
            .army()
            .expect("army")
            .units()
            .expect("units")
            .iter()
            .find(|u| u.id() == unit.0)
            .expect("the unit row");
        assert_eq!(row.takeBand(), far_id.0);
    });
    apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "take", None).expect("taken");
    let near = &rig
        .app
        .world
        .get::<LaborAllocation>(home)
        .unwrap()
        .assignments;
    assert!(
        near.iter()
            .all(|a| SourceRef::of_target(&a.target) != Some(src(&rig))),
        "no second row opens"
    );
}

// ---------------------------------------------------------------------------------------------
// Take: what counts as "already works it" (the verb and the wire's `takeBand` share one predicate)
// ---------------------------------------------------------------------------------------------

fn dig(tile: UVec2, workers: u32) -> LaborAssignment {
    row(
        LaborTarget::Extract {
            tile,
            material: "stone".to_string(),
            floor: DEFAULT_ESCAPEMENT_FLOOR,
        },
        workers,
    )
}

/// Makes `entity` a chief-run band: a chief, a `food` order, and each `(key, kind)` listed.
fn chief_run(app: &mut App, entity: Entity, listed: &[(String, &str)]) {
    core_sim::give_band_leader(
        &mut app.world,
        entity,
        Some("Ash"),
        core_sim::LeaderKind::Chief,
        0,
    )
    .expect("the band gets a chief");
    let mut allocation = app.world.get_mut::<LaborAllocation>(entity).unwrap();
    for (key, kind) in listed {
        allocation
            .orders
            .entry((*kind).to_string())
            .or_insert(core_sim::BandOrder {
                target: 4,
                priority: SourcePriority::Normal,
                owner: core_sim::OrderOwner::Chief,
            });
        allocation
            .order_rows
            .insert(key.clone(), (*kind).to_string());
    }
}

fn hands_on_patch(app: &App, entity: Entity, source: UVec2) -> u32 {
    app.world
        .get::<LaborAllocation>(entity)
        .unwrap()
        .assignments
        .iter()
        .filter(|a| matches!(a.target, LaborTarget::Forage { tile, .. } if tile == source))
        .map(|a| a.workers)
        .sum()
}

fn take_band_on_wire(rig: &mut Rig, unit: UnitId) -> u64 {
    frame_for(&mut rig.app, PLAYER, |snapshot| {
        snapshot
            .army()
            .expect("army")
            .units()
            .expect("units")
            .iter()
            .find(|u| u.id() == unit.0)
            .expect("the unit row")
            .takeBand()
    })
}

/// **A CHIEF-RUN BAND WITH AN EMPTY DIG ROW ON THE TILE** still takes the farm and works it: the
/// empty row of another kind is no work, and the chief's listing is released for that one row.
#[test]
fn a_chief_run_band_with_an_empty_dig_row_takes_the_farm_and_works_it() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let (source, home) = (rig.source, band(&mut rig.app, rig.home_id));
    set_rows(&mut rig.app, home, vec![dig(source, 0)]);
    let dig_key = core_sim::keep_on_hand::dig_key("stone", source.x, source.y);
    chief_run(&mut rig.app, home, &[(dig_key, "stone")]);
    assert_eq!(take_band_on_wire(&mut rig, unit), rig.home_id.0);
    apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "take", None).expect("taken");
    run_turn(&mut rig.app);
    assert!(
        hands_on_patch(&rig.app, home, source) > 0,
        "the taken farm has hands on the next turn"
    );
}

/// **A STAFFED ROW OF ANOTHER KIND** on the tile does not stand in for the farm.
#[test]
fn a_staffed_dig_row_of_another_kind_does_not_block_a_take() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let (source, home) = (rig.source, band(&mut rig.app, rig.home_id));
    set_rows(&mut rig.app, home, vec![dig(source, CREW)]);
    apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "take", None).expect("taken");
    assert!(
        hands_on_patch(&rig.app, home, source) > 0 || {
            run_turn(&mut rig.app);
            hands_on_patch(&rig.app, home, source) > 0
        }
    );
}

/// **A BAND ALREADY GATHERING THERE** keeps its row and no second one opens; the wire names it.
#[test]
fn a_band_already_gathering_keeps_its_row_and_the_wire_names_it() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let (source, home) = (rig.source, band(&mut rig.app, rig.home_id));
    set_rows(&mut rig.app, home, vec![row(forage(source), CREW)]);
    assert_eq!(take_band_on_wire(&mut rig, unit), rig.home_id.0);
    apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "take", None).expect("taken");
    let rows = &rig
        .app
        .world
        .get::<LaborAllocation>(home)
        .unwrap()
        .assignments;
    assert_eq!(rows.len(), 1, "no second row opens");
    assert_eq!(rows[0].workers, CREW);
}

/// **THE WIRE AGREES WITH THE VERB** when the only row on the tile is an empty one or another
/// kind: the band is not "working" it, so the nearest camp is named, and a far band that really
/// gathers there is named when it exists.
#[test]
fn the_wire_take_band_ignores_an_empty_row_and_a_row_of_another_kind() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let home = band(&mut rig.app, rig.home_id);
    let far = split_to(&mut rig.app, home, PLAYER);
    let (source, far_id) = (rig.source, id_of(&rig.app, far));
    place(
        &mut rig.app,
        far,
        UVec2::new((source.x + 10) % 64, source.y),
    );
    // The far band holds an empty forage row and a dig: neither counts, so the nearest (home) wins.
    set_rows(
        &mut rig.app,
        far,
        vec![row(forage(source), 0), dig(source, CREW)],
    );
    assert_eq!(take_band_on_wire(&mut rig, unit), rig.home_id.0);
    // Staffed, the same forage row makes the far band the one.
    set_rows(&mut rig.app, far, vec![row(forage(source), CREW)]);
    assert_eq!(take_band_on_wire(&mut rig, unit), far_id.0);
}

/// **A ROW THE CHIEF KEEPS** on the taken farm (listed under his food order, no hands on it) is
/// handed over, that one row, and the farm is worked by hand while the order stays his.
#[test]
fn a_take_hands_over_the_one_row_the_chief_keeps() {
    let (mut rig, unit) = holding_rig();
    own_patch(&mut rig);
    let (source, home) = (rig.source, band(&mut rig.app, rig.home_id));
    set_rows(&mut rig.app, home, vec![row(forage(source), 0)]);
    let key = format!("f:{},{}", source.x, source.y);
    chief_run(&mut rig.app, home, &[(key.clone(), "food")]);
    apply_unit_source(&mut rig.app.world, PLAYER, unit.0, "take", None).expect("taken");
    let allocation = rig.app.world.get::<LaborAllocation>(home).unwrap();
    assert!(
        !allocation.order_rows.contains_key(&key),
        "the row is handed over"
    );
    assert!(allocation.chief_owns("food"), "the order stays the chief's");
    run_turn(&mut rig.app);
    assert!(hands_on_patch(&rig.app, home, source) > 0);
}

/// **A soldiers' feed line names the herd by its species**, never by its internal id.
#[test]
fn soldiers_lines_name_a_herd_by_its_species_never_its_id() {
    let mut rig = rig();
    let (id, unit, _) = herd_send(&mut rig);
    let species = rig
        .app
        .world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .find(|herd| herd.id == id)
        .map(|herd| herd.species.clone())
        .expect("the herd lives");
    let rival = rig.rival;
    for _ in 0..(MARCH_TURNS * 2) {
        let hunt = vec![hunt_row(&id)];
        set_rows(&mut rig.app, rival, hunt);
        run_turn(&mut rig.app);
        if holding(&rig.app, unit) {
            break;
        }
    }
    assert!(holding(&rig.app, unit), "the soldiers reached the herd");
    let lines: Vec<String> = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == CommandEventKind::SourceScattered)
        .map(|e| e.label.clone())
        .collect();
    assert!(!lines.is_empty(), "the scatter was reported");
    assert!(
        lines.iter().all(|line| line.contains(&species)),
        "the species is named: {lines:?}"
    );
    assert!(
        lines.iter().all(|line| !line.contains(&id)),
        "the id is not: {lines:?}"
    );
}

/// **A camp of that people standing on the tile when the unit arrives is no source to scatter**:
/// the unit goes home with no scatter, no hold, no hostility and no goodwill cost.
#[test]
fn a_camp_standing_on_the_tile_on_arrival_sends_the_unit_home_unscattered() {
    let mut rig = rig();
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    refuse_demand(&mut rig);
    let unit = send(&mut rig).expect("sent");
    // The rival moves a camp onto the source while the soldiers walk.
    let source = rig.source;
    place(&mut rig.app, rival_b, source);
    let mut returning = false;
    for _ in 0..MARCH_TURNS {
        run_turn(&mut rig.app);
        assert!(!holding(&rig.app, unit), "it must not hold a camp's hex");
        if matches!(phase(&rig.app, unit), Some(MarchPhase::Returning)) {
            returning = true;
            break;
        }
    }
    assert!(
        returning,
        "the unit goes home, phase {:?}",
        phase(&rig.app, unit)
    );
    assert_eq!(
        event_count(
            &rig.app,
            CommandEventKind::SourceScattered,
            RIVAL,
            "status="
        ),
        0
    );
    assert!(!rig
        .app
        .world
        .resource::<Hostilities>()
        .is_hostile(PLAYER, RIVAL));
    assert_eq!(attacked(&rig.app), 0.0);
}

// ---- a source nobody can stand on -----------------------------------------------------------

/// Turns a hold is watched once it has begun.
const HELD_TURNS: u32 = 4;

/// Where the war party of `unit` stands.
fn party_at(rig: &mut Rig, unit: UnitId) -> UVec2 {
    let party = core_sim::army::march::find_party(&mut rig.app.world, unit).expect("the party");
    let tile = rig
        .app
        .world
        .get::<PopulationCohort>(party)
        .unwrap()
        .current_tile;
    rig.app.world.get::<core_sim::Tile>(tile).unwrap().position
}

fn distance_to_source(rig: &mut Rig, unit: UnitId) -> u32 {
    let at = party_at(rig, unit);
    let width = rig.app.world.resource::<core_sim::TileRegistry>().width;
    core_sim::grid_utils::hex_distance_wrapped(at, rig.source, width, true)
}

/// The rig with the source turned to water, a reason standing and both rival bands working it.
fn water_rig() -> Rig {
    let mut rig = rig();
    let source = rig.source;
    common::flood_tile(&mut rig.app.world, source);
    let (rival, rival_b, third) = (rig.rival, rig.rival_b, rig.third);
    work(&mut rig, &[rival, rival_b, third]);
    refuse_demand(&mut rig);
    rig
}

fn assert_holds_from_beside(rig: &mut Rig, unit: UnitId) {
    assert_eq!(
        distance_to_source(rig, unit),
        1,
        "beside the water, not on it"
    );
    for _ in 0..HELD_TURNS {
        run_turn(&mut rig.app);
    }
    assert!(holding(&rig.app, unit), "{:?}", phase(&rig.app, unit));
    assert_eq!(distance_to_source(rig, unit), 1);
    assert_eq!(rows_on(&rig.app, rig.rival), 0, "the crew is scattered");
    let source = src(rig);
    assert_eq!(held_against(&rig.app.world, RIVAL, &source), Some(PLAYER));
}

#[test]
fn soldiers_at_a_source_on_known_water_hold_it_from_beside() {
    let mut rig = water_rig();
    let unit = send(&mut rig).expect("soldiers are sent at a source on water");
    march_until_holding(&mut rig, unit);
    assert_holds_from_beside(&mut rig, unit);
}

#[test]
fn soldiers_at_a_source_on_unseen_water_hold_it_from_beside() {
    let mut rig = water_rig();
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = true;
    let source = rig.source;
    rig.app
        .world
        .resource_mut::<core_sim::VisibilityLedger>()
        .get_faction_mut(PLAYER)
        .expect("the player's map")
        .mark_unexplored(source.x, source.y);
    let unit = send(&mut rig).expect("an unseen source is walked toward");
    march_until_holding(&mut rig, unit);
    assert_holds_from_beside(&mut rig, unit);
}

#[test]
fn soldiers_raze_and_take_a_water_source_from_beside() {
    for order in ["raze", "take"] {
        let mut rig = water_rig();
        let unit = send(&mut rig).expect("sent");
        march_until_holding(&mut rig, unit);
        own_patch(&mut rig);
        let band = (order == "take").then_some(rig.home_id.0);
        let applied = apply_unit_source(&mut rig.app.world, PLAYER, unit.0, order, band);
        assert!(applied.is_ok(), "{order}: {applied:?}");
        assert_eq!(distance_to_source(&mut rig, unit), 1);
    }
}

#[test]
fn soldiers_at_a_source_on_land_stand_on_it() {
    let (mut rig, unit) = holding_rig();
    assert_eq!(distance_to_source(&mut rig, unit), 0);
}
