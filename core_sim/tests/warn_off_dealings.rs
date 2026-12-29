//! **The warn-off dealings** (`docs/plan_warn_off.md` §1, §2, §4): demand, pay-to-stay and peace,
//! driven through the real answer and the turn loop.

#![allow(dead_code, unused_imports)]

mod common;

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::{Entity, With};

use core_sim::army::march::apply_war_party;
use core_sim::army::sync_order_of_battle_world;
use core_sim::battle::{BattleSite, Battles};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::word::PeoplesWord;
use core_sim::{
    answer_dealing, break_promise_if_any, build_test_app, gate_demand, open_hostility,
    propose_trade, propose_treaty, register_stay_payment, run_turn, scalar_from_f32,
    split_band_from_parent, war_leader_is_gone, works_source, BandId, CommandEventKind,
    CommandEventLog, DealingAnswer, DealingId, DealingKind, DiplomacyConfigHandle, EnvoyErrand,
    FactionId, GoodsLines, Goodwill, Hostilities, Hostility, HostilityCause, LaborAllocation,
    LaborAssignment, LaborConfigHandle, LaborTarget, LeavePromises, PendingDealings,
    PopulationCohort, RefusedDemands, ResidentBand, Scalar, SettleConfig, ShipmentTerms,
    SimulationTick, SourcePriority, SourceRef, StayContract, StayContracts, StayState, StayTerms,
    Treaties, TreatyTerms, WarLeader, DEFAULT_ESCAPEMENT_FLOOR, NOBODY_THERE,
};
use sim_runtime::{TradeCargoItem, TreatyTermsRequest, FOOD_CARGO_KEY};

const PLAYER: FactionId = FactionId(0);
const RIVAL: FactionId = FactionId(9);
const HOME_WORKERS: f32 = 60.0;
const RIVAL_WORKERS: u32 = 10;
const WARRIORS: u32 = 40;
const RAIDERS: u32 = 20;
const GAP: u32 = 4;
const STRIDE: u32 = 3;
const FIELD_FOOD: u32 = 40;
const BATTLE_TURNS: u32 = 12;
/// Turns a stay offer in these tests runs for.
const STAY_OFFER_TURNS: u32 = 5;
const SOURCE_TILE: UVec2 = UVec2::new(3, 3);
const CREW: u32 = 3;

struct Rig {
    app: App,
    home: Entity,
    home_id: BandId,
    rival: Entity,
    rival_id: BandId,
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
    let at = tile_of(&app, home);
    let width = app.world.resource::<core_sim::TileRegistry>().width;
    let to = UVec2::new((at.x + GAP) % width, at.y);
    let tile = app
        .world
        .resource::<core_sim::TileRegistry>()
        .index(to.x, to.y)
        .unwrap();
    {
        let mut cohort = app.world.get_mut::<PopulationCohort>(rival).unwrap();
        cohort.current_tile = tile;
        cohort.home = tile;
    }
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
    }
}

fn tile_of(app: &App, entity: Entity) -> UVec2 {
    let tile = app
        .world
        .get::<PopulationCohort>(entity)
        .unwrap()
        .current_tile;
    app.world.get::<core_sim::Tile>(tile).unwrap().position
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

fn forage(tile: UVec2) -> LaborTarget {
    LaborTarget::Forage {
        tile,
        floor: DEFAULT_ESCAPEMENT_FLOOR,
        species: None,
        take_species: Default::default(),
    }
}

fn hunt(id: &str) -> LaborTarget {
    LaborTarget::Hunt {
        fauna_id: id.to_string(),
        floor: DEFAULT_ESCAPEMENT_FLOOR,
        move_with_herd: false,
    }
}

fn set_rows(rig: &mut Rig, rows: Vec<LaborAssignment>) {
    let mut allocation = rig.app.world.get_mut::<LaborAllocation>(rig.rival).unwrap();
    allocation.assignments = rows;
}

fn tile_source() -> SourceRef {
    SourceRef::tile(SOURCE_TILE)
}

fn hostile(app: &App) -> bool {
    app.world
        .resource::<Hostilities>()
        .is_hostile(PLAYER, RIVAL)
}

/// Spawn a party of `from`'s people walking to the other band, as the trade launch does.
fn spawn_party(
    rig: &mut Rig,
    from: Entity,
    to_id: BandId,
    to_faction: FactionId,
    terms: ShipmentTerms,
    food: f32,
) -> (Entity, BandId) {
    let to = band(&mut rig.app, to_id);
    let destination_pos = tile_of(&rig.app, to);
    let mut cohort = rig.app.world.get::<PopulationCohort>(from).unwrap().clone();
    cohort.working = Scalar::from_u32(CREW);
    cohort.children = Scalar::zero();
    cohort.elders = Scalar::zero();
    cohort.stores = core_sim::LocalStore::new();
    cohort.sync_size();
    let mut cargo = core_sim::LocalStore::new();
    if food > 0.0 {
        cargo.add_food("dry", scalar_from_f32(food));
    }
    let band_id = rig
        .app
        .world
        .resource_mut::<core_sim::BandIdAllocator>()
        .allocate();
    let entity = rig
        .app
        .world
        .spawn((
            cohort,
            band_id,
            LaborAllocation::default(),
            core_sim::StartingUnit::new("expedition".to_string(), Vec::new()),
            core_sim::Expedition {
                home_band: from,
                mission: core_sim::ExpeditionMission::Trade {
                    destination_band: to_id,
                    destination_faction: to_faction,
                    destination_name: String::new(),
                    terms,
                },
                phase: core_sim::ExpeditionPhase::Outbound,
                announced: false,
                pending_reveal: Vec::new(),
                pending_contacts: Default::default(),
                kit: core_sim::EquipmentConfig::builtin().default_kit(core_sim::KitJob::Hunt),
                cargo,
                defection_pull: Scalar::zero(),
                station_reports: Vec::new(),
                goodwill_news: Default::default(),
                exchange_return: Default::default(),
                unpaid_return: Default::default(),
                launch_tile: None,
                scout_pack: Default::default(),
                aim: Some(destination_pos),
            },
            core_sim::BandTravel::to(destination_pos),
        ))
        .id();
    (entity, band_id)
}

fn envoy(rig: &mut Rig, errand: EnvoyErrand) -> Entity {
    let home = rig.home;
    let rival_id = rig.rival_id;
    spawn_party(
        rig,
        home,
        rival_id,
        RIVAL,
        ShipmentTerms::Envoy {
            errand,
            outcome: None,
        },
        0.0,
    )
    .0
}

fn no_fog(rig: &mut Rig) {
    rig.app
        .world
        .resource_mut::<core_sim::SimulationConfig>()
        .fog_enabled = false;
}

fn rival_works_the_source(rig: &mut Rig) {
    set_rows(rig, vec![row(forage(SOURCE_TILE), CREW)]);
}

fn food_pay(amount: f32) -> Vec<TradeCargoItem> {
    vec![TradeCargoItem {
        id: FOOD_CARGO_KEY.to_string(),
        is_material: false,
        amount,
    }]
}

/// Run turns until a dealing of `kind` is pending, and return its id.
fn wait_for(rig: &mut Rig, kind: DealingKind) -> DealingId {
    for _ in 0..BATTLE_TURNS {
        if kind == DealingKind::Demand {
            // The turn loop restaffs rows; the rival keeps working the source for the test.
            rival_works_the_source(rig);
        }
        run_turn(&mut rig.app);
        let found = rig
            .app
            .world
            .resource::<PendingDealings>()
            .iter()
            .find(|d| d.kind == kind)
            .map(|d| d.id);
        if let Some(id) = found {
            if kind == DealingKind::Demand {
                rival_works_the_source(rig);
            }
            return id;
        }
    }
    panic!("no {kind:?} dealing was posted");
}

fn answer(
    rig: &mut Rig,
    who: FactionId,
    id: DealingId,
    a: DealingAnswer,
) -> core_sim::AnswerReport {
    answer_dealing(&mut rig.app.world, who, id, &a).expect("the answer is accepted")
}

/// Make the player's people able to demand here: a tribe (on paper) and its own crew on the source.
fn player_may_demand(rig: &mut Rig) {
    common::tribe_stub::give_tribe(&mut rig.app.world, PLAYER, rig.home_id);
    let mut allocation = rig
        .app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .expect("the home band");
    allocation.assignments = vec![row(forage(SOURCE_TILE), CREW)];
}

fn demand_rig() -> Rig {
    let mut rig = rig();
    no_fog(&mut rig);
    rival_works_the_source(&mut rig);
    rig
}

fn demand_errand() -> EnvoyErrand {
    EnvoyErrand::Demand {
        source: tile_source(),
    }
}

#[test]
fn an_envoys_demand_is_posted_and_accepting_it_leaves_with_a_promise_and_a_cost() {
    let mut rig = demand_rig();
    envoy(&mut rig, demand_errand());
    let id = wait_for(&mut rig, DealingKind::Demand);
    assert!(works_source(&mut rig.app.world, RIVAL, &tile_source()));
    answer(
        &mut rig,
        RIVAL,
        id,
        DealingAnswer::Accept { returned: vec![] },
    );
    assert!(!works_source(&mut rig.app.world, RIVAL, &tile_source()));
    assert!(rig
        .app
        .world
        .resource::<LeavePromises>()
        .contains(RIVAL, PLAYER, &tile_source()));
    assert!(
        rig.app
            .world
            .resource::<Goodwill>()
            .get(RIVAL, PLAYER)
            .demanded
            < 0.0
    );
    assert!(rig.app.world.resource::<RefusedDemands>().is_empty());
}

#[test]
fn refusing_or_ignoring_a_demand_records_a_refusal() {
    let mut rig = demand_rig();
    envoy(&mut rig, demand_errand());
    let id = wait_for(&mut rig, DealingKind::Demand);
    answer(&mut rig, RIVAL, id, DealingAnswer::Refuse);
    assert!(rig
        .app
        .world
        .resource::<RefusedDemands>()
        .contains(PLAYER, RIVAL, &tile_source()));
    // Silence: at the dealing's deadline the real `advance_dealings` system lapses it, the party
    // walks home, and the same pass records the refusal. (A whole turn would also run the labor
    // pass, which drops this test's bare row and prunes the refusal, so only the dealings system
    // runs at the deadline.)
    let mut rig = demand_rig();
    envoy(&mut rig, demand_errand());
    wait_for(&mut rig, DealingKind::Demand);
    let expires = rig
        .app
        .world
        .resource::<PendingDealings>()
        .iter()
        .find(|d| d.kind == DealingKind::Demand)
        .map(|d| d.expires_turn)
        .unwrap();
    assert!(!rig
        .app
        .world
        .resource::<RefusedDemands>()
        .contains(PLAYER, RIVAL, &tile_source()));
    rig.app.world.resource_mut::<SimulationTick>().0 = expires;
    rig.app.world.run_system_once(core_sim::advance_dealings);
    assert!(rig.app.world.resource::<PendingDealings>().is_empty());
    assert!(
        rig.app
            .world
            .resource::<RefusedDemands>()
            .contains(PLAYER, RIVAL, &tile_source()),
        "silence is a refusal"
    );
}

#[test]
fn a_demand_refusal_never_says_why() {
    // Unworked source with the demander in sight, and a worked one out of sight, read the same.
    let mut a = rig();
    no_fog(&mut a);
    player_may_demand(&mut a);
    let home = a.home;
    let unworked = gate_demand(
        &mut a.app.world,
        PLAYER,
        home,
        a.rival_id.0,
        &tile_source(),
        "demand_leave",
    )
    .expect_err("nobody works it");
    let mut b = rig();
    rival_works_the_source(&mut b);
    player_may_demand(&mut b);
    b.app
        .world
        .resource_mut::<core_sim::SimulationConfig>()
        .fog_enabled = true;
    let home = b.home;
    let unseen = gate_demand(
        &mut b.app.world,
        PLAYER,
        home,
        b.rival_id.0,
        &tile_source(),
        "demand_leave",
    )
    .expect_err("nobody sees it");
    assert!(unworked.contains(NOBODY_THERE), "{unworked}");
    assert_eq!(unworked, unseen);
}

#[test]
fn only_a_tribe_that_works_the_place_too_may_demand_or_offer_to_pay_to_stay() {
    // Neither a tribe nor a crew on it.
    let mut rig = demand_rig();
    let home = rig.home;
    let call = |rig: &mut Rig| {
        gate_demand(
            &mut rig.app.world,
            PLAYER,
            home,
            rig.rival_id.0,
            &tile_source(),
            "demand_leave",
        )
    };
    let tribeless = call(&mut rig).expect_err("no tribe");
    assert!(
        tribeless.contains("only a tribe can tell another people to leave"),
        "{tribeless}"
    );
    // A stay offer unasked needs a tribe as well.
    let pay = food_pay(1.0);
    let offer = |rig: &mut Rig| {
        core_sim::gate_stay_offer(
            &mut rig.app.world,
            PLAYER,
            home,
            rig.rival_id.0,
            &tile_source(),
            STAY_OFFER_TURNS,
            &pay,
            "stay_offer",
        )
        .map(|_| ())
    };
    let unasked = offer(&mut rig).expect_err("no tribe");
    assert!(
        unasked.contains("only a tribe can offer to pay to stay"),
        "{unasked}"
    );
    // A tribe, but its people does not work the place.
    common::tribe_stub::give_tribe(&mut rig.app.world, PLAYER, rig.home_id);
    let not_ours = call(&mut rig).expect_err("not worked by us");
    assert!(
        not_ours.contains(core_sim::warn_soldiers::NOT_WORKED_BY_YOU),
        "{not_ours}"
    );
    // A tribe and a crew on it: the demand goes through.
    player_may_demand(&mut rig);
    call(&mut rig).expect("a tribe that works it too");
    offer(&mut rig).expect("a tribe that works it");
}

#[test]
fn a_demand_is_refused_while_hostile_or_already_open() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    let home = rig.home;
    gate_demand(
        &mut rig.app.world,
        PLAYER,
        home,
        rig.rival_id.0,
        &tile_source(),
        "demand_leave",
    )
    .expect("works, seen, not hostile");
    open_hostility(
        &mut rig.app.world,
        PLAYER,
        RIVAL,
        None,
        HostilityCause::Field,
    );
    let refused = gate_demand(
        &mut rig.app.world,
        PLAYER,
        home,
        rig.rival_id.0,
        &tile_source(),
        "demand_leave",
    )
    .expect_err("hostile");
    assert!(refused.contains("hostile"), "{refused}");
}

#[test]
fn a_counter_posts_a_stay_offer_back_and_agreeing_it_pays_and_runs_then_expires() {
    let mut rig = demand_rig();
    envoy(&mut rig, demand_errand());
    let id = wait_for(&mut rig, DealingKind::Demand);
    let report = answer(
        &mut rig,
        RIVAL,
        id,
        DealingAnswer::CounterStay {
            turns: 6,
            pay: food_pay(5.0),
        },
    );
    // The counter rides home with the envoy and is posted when it folds back.
    assert!(report.counter.is_none());
    let offer = wait_for(&mut rig, DealingKind::StayOffer);
    {
        let dealing = rig
            .app
            .world
            .resource::<PendingDealings>()
            .get(offer)
            .unwrap()
            .clone();
        assert_eq!(dealing.kind, DealingKind::StayOffer);
        assert_eq!(dealing.receiver_faction, PLAYER);
    }
    let report = answer(
        &mut rig,
        PLAYER,
        offer,
        DealingAnswer::Accept { returned: vec![] },
    );
    let launch = report
        .stay_launch
        .expect("the payer's band sends the goods");
    let rival = rig.rival;
    let player_band = rig.home_id;
    let (_, party) = spawn_party(
        &mut rig,
        rival,
        player_band,
        PLAYER,
        ShipmentTerms::StayPayment {
            contract: launch.contract,
        },
        5.0,
    );
    register_stay_payment(&mut rig.app.world, &launch, party);
    assert!(matches!(
        rig.app
            .world
            .resource::<StayContracts>()
            .get(launch.contract)
            .unwrap()
            .state,
        StayState::AwaitingPayment { .. }
    ));
    let mut running = false;
    for _ in 0..BATTLE_TURNS {
        run_turn(&mut rig.app);
        if matches!(
            rig.app
                .world
                .resource::<StayContracts>()
                .get(launch.contract)
                .map(|c| c.state.clone()),
            Some(StayState::Running { .. })
        ) {
            running = true;
            break;
        }
    }
    assert!(running, "the payment arrived and the contract runs");
    for _ in 0..12 {
        run_turn(&mut rig.app);
    }
    assert!(
        rig.app.world.resource::<StayContracts>().is_empty(),
        "it expired"
    );
}

#[test]
fn a_lost_payment_party_voids_the_contract_and_costs_the_payers_word() {
    let mut rig = demand_rig();
    envoy(&mut rig, demand_errand());
    let id = wait_for(&mut rig, DealingKind::Demand);
    let report = answer(
        &mut rig,
        RIVAL,
        id,
        DealingAnswer::CounterStay {
            turns: 6,
            pay: food_pay(5.0),
        },
    );
    assert!(report.counter.is_none());
    let offer = wait_for(&mut rig, DealingKind::StayOffer);
    let report = answer(
        &mut rig,
        PLAYER,
        offer,
        DealingAnswer::Accept { returned: vec![] },
    );
    let launch = report.stay_launch.unwrap();
    let rival = rig.rival;
    let player_band = rig.home_id;
    let (entity, party) = spawn_party(
        &mut rig,
        rival,
        player_band,
        PLAYER,
        ShipmentTerms::StayPayment {
            contract: launch.contract,
        },
        5.0,
    );
    register_stay_payment(&mut rig.app.world, &launch, party);
    rig.app.world.despawn(entity);
    run_turn(&mut rig.app);
    assert!(rig.app.world.resource::<StayContracts>().is_empty());
    assert!(
        rig.app
            .world
            .resource::<PeoplesWord>()
            .get(PLAYER, RIVAL)
            .unpaid
            < 0.0
    );
}

#[test]
fn peace_accepted_ends_hostility_and_refused_or_expired_leaves_it() {
    for outcome in ["accept", "refuse", "expire"] {
        let mut rig = rig();
        open_hostility(
            &mut rig.app.world,
            PLAYER,
            RIVAL,
            None,
            HostilityCause::Field,
        );
        envoy(&mut rig, EnvoyErrand::Peace);
        let id = wait_for(&mut rig, DealingKind::Peace);
        match outcome {
            "accept" => {
                answer(
                    &mut rig,
                    RIVAL,
                    id,
                    DealingAnswer::Accept { returned: vec![] },
                );
                assert!(!hostile(&rig.app));
            }
            "refuse" => {
                answer(&mut rig, RIVAL, id, DealingAnswer::Refuse);
                assert!(hostile(&rig.app));
            }
            _ => {
                for _ in 0..4 {
                    run_turn(&mut rig.app);
                }
                assert!(hostile(&rig.app));
                assert!(rig.app.world.resource::<PendingDealings>().is_empty());
            }
        }
    }
}

#[test]
fn a_fresh_attack_withdraws_waiting_peace_but_hostility_alone_does_not() {
    let mut rig = rig();
    open_hostility(
        &mut rig.app.world,
        PLAYER,
        RIVAL,
        None,
        HostilityCause::Field,
    );
    envoy(&mut rig, EnvoyErrand::Peace);
    wait_for(&mut rig, DealingKind::Peace);
    // Time passing under hostility does not withdraw the waiting peace.
    assert!(rig
        .app
        .world
        .resource::<PendingDealings>()
        .iter()
        .any(|d| d.kind == DealingKind::Peace));
    // A second attack while peace waits withdraws it.
    let mut rig = rig_with_waiting_peace();
    open_hostility(
        &mut rig.app.world,
        PLAYER,
        RIVAL,
        None,
        HostilityCause::Field,
    );
    assert!(rig.app.world.resource::<PendingDealings>().is_empty());
}

fn rig_with_waiting_peace() -> Rig {
    let mut rig = rig();
    open_hostility(
        &mut rig.app.world,
        PLAYER,
        RIVAL,
        None,
        HostilityCause::Field,
    );
    envoy(&mut rig, EnvoyErrand::Peace);
    wait_for(&mut rig, DealingKind::Peace);
    rig
}

#[test]
fn a_player_order_on_a_promised_source_breaks_the_promise() {
    let mut rig = rig();
    rig.app
        .world
        .resource_mut::<LeavePromises>()
        .record(RIVAL, PLAYER, tile_source(), 0);
    let broken = break_promise_if_any(&mut rig.app.world, RIVAL, &tile_source());
    assert_eq!(broken, 1);
    assert!(rig.app.world.resource::<LeavePromises>().is_empty());
    assert!(
        rig.app
            .world
            .resource::<PeoplesWord>()
            .get(PLAYER, RIVAL)
            .broken
            < 0.0
    );
    assert!(rig
        .app
        .world
        .resource::<RefusedDemands>()
        .contains(PLAYER, RIVAL, &tile_source()));
}

#[test]
fn a_stay_contract_covers_only_the_demander_payer_direction() {
    let mut contracts = StayContracts::default();
    contracts.add(StayContract {
        payer: RIVAL,
        demander: PLAYER,
        source: tile_source(),
        goods: GoodsLines::default(),
        turns: 5,
        state: StayState::Running { ends_turn: 99 },
    });
    assert!(contracts.covers(PLAYER, RIVAL, &tile_source()));
    assert!(!contracts.covers(RIVAL, PLAYER, &tile_source()));
}

// ------------------------------------------------------------------------------------------------
// A promise breaks only when a player order succeeds, and a leave clears everything that named it.
// ------------------------------------------------------------------------------------------------

const A_FLOOR_OUT_OF_RANGE: f32 = 2.0;

/// A herd the world seeded; the order under test hunts it.
fn a_herd(rig: &Rig) -> String {
    rig.app
        .world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .map(|herd| herd.id.clone())
        .min()
        .expect("the world seeds herds")
}

fn hunt_order(id: &str, floor: Option<f32>) -> core_sim::labor_commands::AssignLaborOrder {
    core_sim::labor_commands::AssignLaborOrder {
        role: "hunt".to_string(),
        workers: CREW,
        fauna_id: Some(id.to_string()),
        floor,
        ..Default::default()
    }
}

#[test]
fn a_refused_order_keeps_the_promise_and_an_accepted_one_breaks_it() {
    let mut rig = rig();
    let id = a_herd(&rig);
    let source = SourceRef::Herd { id: id.clone() };
    rig.app
        .world
        .resource_mut::<LeavePromises>()
        .record(RIVAL, PLAYER, source.clone(), 0);
    let refused = core_sim::labor_commands::apply_assign_labor(
        &mut rig.app.world,
        RIVAL,
        Some(rig.rival_id.0),
        hunt_order(&id, Some(A_FLOOR_OUT_OF_RANGE)),
    );
    assert!(refused.is_err());
    assert!(rig
        .app
        .world
        .resource::<LeavePromises>()
        .promised_by(RIVAL, &source));
    let accepted = core_sim::labor_commands::apply_assign_labor(
        &mut rig.app.world,
        RIVAL,
        Some(rig.rival_id.0),
        hunt_order(&id, None),
    );
    assert!(accepted.is_ok(), "{accepted:?}");
    assert!(!rig
        .app
        .world
        .resource::<LeavePromises>()
        .promised_by(RIVAL, &source));
}

/// A hunt kept by need stands with no hands and musters by itself, so ordering one works the herd.
#[test]
fn a_hunt_by_need_on_a_promised_herd_breaks_the_promise() {
    let mut rig = rig();
    let id = rig
        .app
        .world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .filter(|herd| herd.size_class == core_sim::SizeClass::Migratory)
        .map(|herd| herd.id.clone())
        .min()
        .expect("the world seeds a migratory herd");
    let source = SourceRef::Herd { id: id.clone() };
    rig.app
        .world
        .resource_mut::<LeavePromises>()
        .record(RIVAL, PLAYER, source.clone(), 0);
    let ordered = core_sim::labor_commands::apply_assign_labor(
        &mut rig.app.world,
        RIVAL,
        Some(rig.rival_id.0),
        core_sim::labor_commands::AssignLaborOrder {
            workers: 0,
            move_with_herd: true,
            ..hunt_order(&id, None)
        },
    );
    assert!(ordered.is_ok(), "{ordered:?}");
    assert!(
        rig.app
            .world
            .get::<LaborAllocation>(rig.rival)
            .unwrap()
            .assignments
            .iter()
            .any(|row| row.target.is_need_row()),
        "the order must leave a hunt-by-need row for the case to mean anything"
    );
    assert!(!rig
        .app
        .world
        .resource::<LeavePromises>()
        .promised_by(RIVAL, &source));
}

#[test]
fn leaving_clears_the_rows_and_the_chiefs_rosters_that_named_the_source() {
    let mut rig = rig();
    rival_works_the_source(&mut rig);
    let key = core_sim::keep_on_hand::source_key(&forage(SOURCE_TILE)).unwrap();
    {
        let mut allocation = rig.app.world.get_mut::<LaborAllocation>(rig.rival).unwrap();
        allocation
            .order_rows
            .insert(key.clone(), "food".to_string());
        allocation.handed_rows.insert(key.clone());
    }
    core_sim::warn_dealings::apply_leave(&mut rig.app.world, RIVAL, PLAYER, &tile_source(), 0);
    let allocation = rig.app.world.get::<LaborAllocation>(rig.rival).unwrap();
    assert!(allocation.assignments.is_empty());
    assert!(!allocation.order_rows.contains_key(&key));
    assert!(!allocation.handed_rows.contains(&key));
    assert!(rig
        .app
        .world
        .resource::<LeavePromises>()
        .promised_by(RIVAL, &tile_source()));
}

/// **A road-carried dealing withdrawn by hostility tells its sender**: no envoy walks home with the
/// news, so the sender's line is written at once, beside the receiver's.
#[test]
fn hostility_withdrawing_a_road_carried_demand_tells_the_sender() {
    use core_sim::dealings::DealingEnds;
    use core_sim::warn_dealings::{post_warn_dealing, WarnProposal, WarnTerms};
    use core_sim::TreatyCarrier;
    let mut rig = rig();
    let ends = DealingEnds {
        sender_faction: PLAYER,
        sender_band: rig.home_id,
        receiver_faction: RIVAL,
        receiver_band: rig.rival_id,
    };
    post_warn_dealing(
        &mut rig.app.world,
        &ends,
        None,
        0,
        core_sim::LocalStore::new(),
        WarnProposal {
            terms: WarnTerms::Demand {
                source: tile_source(),
            },
            carrier: TreatyCarrier::Road,
        },
    );
    open_hostility(
        &mut rig.app.world,
        RIVAL,
        PLAYER,
        None,
        HostilityCause::Field,
    );
    assert!(rig.app.world.resource::<PendingDealings>().is_empty());
    let told = |who: FactionId| {
        rig.app
            .world
            .resource::<CommandEventLog>()
            .iter()
            .filter(|e| e.kind == CommandEventKind::Dealing && e.faction == who)
            .filter_map(|e| e.detail.clone())
            .filter(|d| d.contains("status=withdrawn"))
            .count()
    };
    assert_eq!(told(RIVAL), 1, "the receiver is told");
    assert_eq!(told(PLAYER), 1, "the sender is told: no envoy carries it");
}

/// **A demand whose envoy finds the demander bound to leave them alone says nothing**: a stay
/// contract (or a leave promise) agreed while the envoy walked posts no demand, records no refusal
/// and sends the envoy home with the one "nothing said" line.
#[test]
fn an_envoy_arriving_after_a_stay_contract_was_agreed_posts_no_demand() {
    type Agree = fn(&mut Rig);
    let agreed: [(&str, Agree); 2] = [
        ("stay contract", |rig| {
            rig.app
                .world
                .resource_mut::<StayContracts>()
                .add(StayContract {
                    payer: RIVAL,
                    demander: PLAYER,
                    source: tile_source(),
                    goods: GoodsLines::default(),
                    turns: STAY_OFFER_TURNS,
                    state: StayState::Running {
                        ends_turn: u64::MAX,
                    },
                });
        }),
        ("leave promise", |rig| {
            rig.app
                .world
                .resource_mut::<LeavePromises>()
                .record(PLAYER, RIVAL, tile_source(), 0);
        }),
    ];
    for (what, agree) in agreed {
        let mut rig = demand_rig();
        envoy(&mut rig, demand_errand());
        agree(&mut rig);
        for _ in 0..BATTLE_TURNS {
            rival_works_the_source(&mut rig);
            run_turn(&mut rig.app);
        }
        assert!(
            rig.app.world.resource::<PendingDealings>().is_empty(),
            "{what}: no demand was posted"
        );
        assert!(
            !rig.app
                .world
                .resource::<RefusedDemands>()
                .contains(PLAYER, RIVAL, &tile_source()),
            "{what}: no refusal is recorded"
        );
        let nothing_said = rig
            .app
            .world
            .resource::<CommandEventLog>()
            .iter()
            .filter(|e| e.faction == PLAYER && e.label.contains("nothing said"))
            .count();
        assert_eq!(
            nothing_said, 1,
            "{what}: the envoy goes home saying nothing"
        );
    }
}
