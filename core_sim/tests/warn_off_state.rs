//! **Warn-off state and hostility** (`docs/plan_warn_off.md`, slice 1): the "works a source" test,
//! the four books, `open_hostility` and what it does, the gates while hostile, cooling and the drops.

use bevy::app::App;
use bevy::math::UVec2;
use bevy::prelude::{Entity, With};

use core_sim::army::march::apply_war_party;
use core_sim::army::sync_order_of_battle_world;
use core_sim::battle::{BattleSite, Battles};
use core_sim::leaders::{LeaderClock, LeaderMaking, NewLeader};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::{
    build_test_app, open_hostility, propose_trade, propose_treaty, run_turn, scalar_from_f32,
    split_band_from_parent, war_leader_is_gone, works_source, BandId, CommandEventKind,
    CommandEventLog, DiplomacyConfigHandle, FactionId, Goodwill, Hostilities, Hostility,
    HostilityCause, LaborAllocation, LaborAssignment, LaborConfigHandle, LaborTarget, LeaderHome,
    LeaderNameCatalogHandle, LeaderRegistry, LeaderSpecialty, LeavePromises, PendingDealings,
    PopulationCohort, RefusedDemands, ResidentBand, Scalar, SettleConfig, SimulationConfig,
    SimulationTick, SourcePriority, SourceRef, StayContract, StayContracts, StayState, Treaties,
    TreatyTerms, WarLeader, DEFAULT_ESCAPEMENT_FLOOR,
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
const SOURCE_TILE: UVec2 = UVec2::new(3, 3);
const CREW: u32 = 3;
const LEADER_EXPERIENCE: f64 = 10.0;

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

fn lines(app: &App, faction: FactionId, status: &str) -> usize {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| {
            e.kind == CommandEventKind::Hostility
                && e.faction == faction
                && e.detail.as_deref().is_some_and(|d| d.contains(status))
        })
        .count()
}

fn attacked(app: &App, holder: FactionId, about: FactionId) -> f32 {
    app.world.resource::<Goodwill>().get(holder, about).attacked
}

fn hostile(app: &App) -> bool {
    app.world
        .resource::<Hostilities>()
        .is_hostile(PLAYER, RIVAL)
}

fn open(app: &mut App, leader: Option<WarLeader>, cause: HostilityCause) {
    open_hostility(&mut app.world, PLAYER, RIVAL, leader, cause);
}

// ---- works_source -------------------------------------------------------------------------

#[test]
fn a_staffed_row_works_its_source() {
    let mut rig = rig();
    set_rows(&mut rig, vec![row(forage(SOURCE_TILE), CREW)]);
    assert!(works_source(&mut rig.app.world, RIVAL, &tile_source()));
    assert!(!works_source(&mut rig.app.world, PLAYER, &tile_source()));
}

#[test]
fn a_zero_hand_row_does_not_work_its_source() {
    let mut rig = rig();
    set_rows(&mut rig, vec![row(forage(SOURCE_TILE), 0)]);
    assert!(!works_source(&mut rig.app.world, RIVAL, &tile_source()));
}

#[test]
fn owning_an_improvement_works_it_with_no_hands() {
    let mut rig = rig();
    let tile = {
        let mut patches = rig.app.world.resource_mut::<core_sim::ForageRegistry>();
        let (tile, patch) = patches
            .patches
            .iter_mut()
            .next()
            .map(|(t, p)| (*t, p))
            .expect("the world has a forage patch");
        patch.owner = Some(RIVAL);
        tile
    };
    let source = SourceRef::tile(tile);
    set_rows(&mut rig, Vec::new());
    assert!(works_source(&mut rig.app.world, RIVAL, &source));
    assert!(!works_source(&mut rig.app.world, PLAYER, &source));
}

#[test]
fn a_herd_is_worked_by_a_hunt_row_or_an_owner() {
    let mut rig = rig();
    let id = "wolf_pack_x".to_string();
    set_rows(&mut rig, vec![row(hunt(&id), CREW)]);
    assert!(works_source(
        &mut rig.app.world,
        RIVAL,
        &SourceRef::Herd { id: id.clone() }
    ));
    set_rows(&mut rig, Vec::new());
    assert!(!works_source(
        &mut rig.app.world,
        RIVAL,
        &SourceRef::Herd { id }
    ));
    let owned = {
        let mut herds = rig.app.world.resource_mut::<core_sim::HerdRegistry>();
        let herd = herds.herds.first_mut().expect("the world has a herd");
        herd.owner = Some(RIVAL);
        herd.id.clone()
    };
    assert!(works_source(
        &mut rig.app.world,
        RIVAL,
        &SourceRef::Herd { id: owned }
    ));
}

#[test]
fn a_tile_improvement_is_worked_by_its_owning_people() {
    let mut rig = rig();
    let ladder = rig
        .app
        .world
        .resource::<core_sim::LadderConfigHandle>()
        .get();
    rig.app
        .world
        .resource_mut::<core_sim::TileImprovementRegistry>()
        .place(
            SOURCE_TILE,
            core_sim::BranchId::new("belief"),
            RIVAL,
            &ladder,
        );
    set_rows(&mut rig, Vec::new());
    assert!(works_source(&mut rig.app.world, RIVAL, &tile_source()));
    assert!(!works_source(&mut rig.app.world, PLAYER, &tile_source()));
}

// ---- open_hostility -----------------------------------------------------------------------

fn treaty_in_force(rig: &mut Rig) {
    rig.app.world.resource_mut::<Treaties>().set(
        PLAYER,
        RIVAL,
        TreatyTerms {
            road_rights: true,
            hospitality: true,
            agreed_trade: Vec::new(),
        },
        0,
    );
}

#[test]
fn opening_hostility_ends_the_treaty_with_the_attacker_the_breaker_and_tells_both() {
    let mut rig = rig();
    treaty_in_force(&mut rig);
    open(&mut rig.app, None, HostilityCause::Field);
    assert!(hostile(&rig.app));
    assert!(rig
        .app
        .world
        .resource::<Treaties>()
        .get(PLAYER, RIVAL)
        .is_none());
    let broken = rig
        .app
        .world
        .resource::<Goodwill>()
        .get(RIVAL, PLAYER)
        .breach;
    assert!(
        broken < 0.0,
        "the victim holds the breach against the attacker"
    );
    assert_eq!(
        rig.app
            .world
            .resource::<Goodwill>()
            .get(PLAYER, RIVAL)
            .breach,
        0.0
    );
    assert_eq!(lines(&rig.app, PLAYER, "status=opened"), 1);
    assert_eq!(lines(&rig.app, RIVAL, "status=opened"), 1);
}

#[test]
fn a_camp_attack_charges_goodwill_and_a_field_fight_does_not() {
    let mut rig = rig();
    let cost = rig
        .app
        .world
        .resource::<DiplomacyConfigHandle>()
        .get()
        .goodwill
        .attack;
    open(&mut rig.app, None, HostilityCause::Field);
    assert_eq!(attacked(&rig.app, RIVAL, PLAYER), 0.0);
    open(&mut rig.app, None, HostilityCause::CampAttack);
    assert!((attacked(&rig.app, RIVAL, PLAYER) + cost).abs() < 1e-6);
}

#[test]
fn opening_withdraws_pending_dealings_and_drops_promises_and_contracts_between_the_two() {
    let mut rig = rig();
    rig.app
        .world
        .resource_mut::<LeavePromises>()
        .record(PLAYER, RIVAL, tile_source(), 0);
    rig.app
        .world
        .resource_mut::<LeavePromises>()
        .record(PLAYER, FactionId(5), tile_source(), 0);
    rig.app
        .world
        .resource_mut::<StayContracts>()
        .add(StayContract {
            payer: RIVAL,
            demander: PLAYER,
            source: tile_source(),
            goods: Default::default(),
            turns: 5,
            state: StayState::Running { ends_turn: 99 },
        });
    open(&mut rig.app, None, HostilityCause::Field);
    let promises = rig.app.world.resource::<LeavePromises>();
    assert!(!promises.contains(PLAYER, RIVAL, &tile_source()));
    assert!(promises.contains(PLAYER, FactionId(5), &tile_source()));
    assert!(rig.app.world.resource::<StayContracts>().is_empty());
    assert!(rig.app.world.resource::<PendingDealings>().is_empty());
}

#[test]
fn while_hostile_trades_and_treaties_are_refused_with_a_reason() {
    let mut rig = rig();
    open(&mut rig.app, None, HostilityCause::Field);
    let trade = propose_trade(
        &mut rig.app.world,
        PLAYER,
        rig.home_id,
        1,
        rig.rival_id,
        &[food_line()],
        &[],
    );
    let reason = trade.expect_err("a trade is refused while hostile");
    assert!(reason.contains("hostile"), "{reason}");
    let treaty = propose_treaty(
        &mut rig.app.world,
        PLAYER,
        rig.home_id,
        rig.rival_id,
        &TreatyTermsRequest {
            road_rights: true,
            hospitality: false,
            bundles: Vec::new(),
        },
    );
    let reason = treaty.expect_err("a treaty is refused while hostile");
    assert!(reason.contains("hostile"), "{reason}");
    assert!(core_sim::refusal_while_hostile(&rig.app.world, PLAYER, RIVAL).is_some());
    assert!(core_sim::refusal_while_hostile(&rig.app.world, PLAYER, FactionId(5)).is_none());
}

// ---- cooling and drops --------------------------------------------------------------------

fn food_line() -> TradeCargoItem {
    TradeCargoItem {
        id: FOOD_CARGO_KEY.to_string(),
        is_material: false,
        amount: 1.0,
    }
}

/// A living leader of `faction`, minted into the registry.
fn living_leader(app: &mut App, faction: FactionId) -> WarLeader {
    let names = app.world.resource::<LeaderNameCatalogHandle>().get();
    let map_seed = app.world.resource::<SimulationConfig>().map_seed;
    let clock = LeaderClock::of_world(&app.world).expect("configs");
    let mut registry = app.world.resource_mut::<LeaderRegistry>();
    let id = registry.mint(
        LeaderMaking {
            catalog: &names,
            map_seed,
            clock,
        },
        NewLeader {
            faction,
            specialty: LeaderSpecialty::Military,
            home: LeaderHome::Band(BandId(0)),
            experience: LEADER_EXPERIENCE,
            turn: 0,
        },
    );
    let name = registry.get(id).expect("minted").name.clone();
    WarLeader { id, name }
}

fn leader_is_gone(app: &App) -> bool {
    let found = app.world.resource::<Hostilities>().get(PLAYER, RIVAL);
    war_leader_is_gone(
        found.expect("hostile"),
        app.world.resource::<LeaderRegistry>(),
    )
}

#[test]
fn a_hostility_cools_after_the_quiet_only_once_its_war_leader_is_dead() {
    let mut rig = rig();
    let cool = rig
        .app
        .world
        .resource::<DiplomacyConfigHandle>()
        .get()
        .hostility
        .cool_turns;
    open(&mut rig.app, None, HostilityCause::Field);
    assert!(leader_is_gone(&rig.app));
    for _ in 0..(cool + 2) {
        run_turn(&mut rig.app);
    }
    assert!(!hostile(&rig.app), "cooled with no leader to outlive");
    assert_eq!(lines(&rig.app, PLAYER, "status=cooled"), 1);
    assert_eq!(lines(&rig.app, RIVAL, "status=cooled"), 1);

    let leader = living_leader(&mut rig.app, PLAYER);
    let id = leader.id;
    open(&mut rig.app, Some(leader), HostilityCause::Field);
    assert!(!leader_is_gone(&rig.app));
    for _ in 0..(cool + 2) {
        run_turn(&mut rig.app);
    }
    assert!(
        hostile(&rig.app),
        "a war leader still stands, so it does not cool"
    );

    rig.app
        .world
        .resource_mut::<LeaderRegistry>()
        .die(id)
        .expect("alive until now");
    assert!(leader_is_gone(&rig.app));
    for _ in 0..(cool + 2) {
        run_turn(&mut rig.app);
    }
    assert!(!hostile(&rig.app), "the one who started it is dead");
}

#[test]
fn an_attack_renews_the_quiet_clock() {
    let mut rig = rig();
    open(&mut rig.app, None, HostilityCause::Field);
    run_turn(&mut rig.app);
    let tick = rig.app.world.resource::<SimulationTick>().0;
    open(&mut rig.app, None, HostilityCause::Field);
    let found: Hostility = rig
        .app
        .world
        .resource::<Hostilities>()
        .get(PLAYER, RIVAL)
        .cloned()
        .unwrap();
    assert_eq!(found.last_attack_turn, tick);
    assert!(found.since_turn < tick);
}

#[test]
fn a_refused_demand_stands_only_while_the_refuser_works_the_source() {
    let mut rig = rig();
    set_rows(&mut rig, vec![row(forage(SOURCE_TILE), CREW)]);
    rig.app
        .world
        .resource_mut::<RefusedDemands>()
        .record(PLAYER, RIVAL, tile_source(), 0);
    run_turn(&mut rig.app);
    set_rows(&mut rig, vec![row(forage(SOURCE_TILE), CREW)]);
    rig.app
        .world
        .resource_mut::<RefusedDemands>()
        .record(PLAYER, RIVAL, tile_source(), 0);
    assert!(rig
        .app
        .world
        .resource::<RefusedDemands>()
        .contains(PLAYER, RIVAL, &tile_source()));
    set_rows(&mut rig, Vec::new());
    run_turn(&mut rig.app);
    assert!(rig.app.world.resource::<RefusedDemands>().is_empty());
}

#[test]
fn an_extinct_people_drops_out_of_every_book() {
    let mut rig = rig();
    open(&mut rig.app, None, HostilityCause::Field);
    rig.app
        .world
        .resource_mut::<RefusedDemands>()
        .record(PLAYER, RIVAL, tile_source(), 0);
    rig.app
        .world
        .resource_mut::<LeavePromises>()
        .record(RIVAL, PLAYER, tile_source(), 0);
    rig.app.world.despawn(rig.rival);
    run_turn(&mut rig.app);
    assert!(rig.app.world.resource::<Hostilities>().is_empty());
    assert!(rig.app.world.resource::<RefusedDemands>().is_empty());
    assert!(rig.app.world.resource::<LeavePromises>().is_empty());
}

#[test]
fn a_stay_contract_expires_with_a_line_to_both() {
    let mut rig = rig();
    let now = rig.app.world.resource::<SimulationTick>().0;
    rig.app
        .world
        .resource_mut::<StayContracts>()
        .add(StayContract {
            payer: RIVAL,
            demander: PLAYER,
            source: tile_source(),
            goods: Default::default(),
            turns: 1,
            state: StayState::Running { ends_turn: now + 1 },
        });
    for _ in 0..3 {
        run_turn(&mut rig.app);
    }
    assert!(rig.app.world.resource::<StayContracts>().is_empty());
    assert_eq!(lines(&rig.app, PLAYER, "status=stay_ended"), 1);
    assert_eq!(lines(&rig.app, RIVAL, "status=stay_ended"), 1);
}

// ---- battles open it ----------------------------------------------------------------------

#[test]
fn a_camp_attack_over_many_turns_opens_hostility_and_charges_goodwill_once() {
    let mut rig = rig();
    let cost = rig
        .app
        .world
        .resource::<DiplomacyConfigHandle>()
        .get()
        .goodwill
        .attack;
    treaty_in_force(&mut rig);
    apply_war_party(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        RAIDERS,
        rig.rival_id.0,
        0,
        Some(FIELD_FOOD),
    )
    .expect("the war party goes out");
    let mut camp_battle_turns = 0;
    for _ in 0..BATTLE_TURNS {
        run_turn(&mut rig.app);
        let battles = rig.app.world.resource::<Battles>();
        if battles
            .by_id
            .values()
            .any(|b| matches!(b.site, BattleSite::Camp(c) if c == rig.rival_id))
        {
            camp_battle_turns += 1;
        }
    }
    assert!(camp_battle_turns >= 1, "the party reached the camp");
    assert!(hostile(&rig.app));
    assert!(rig
        .app
        .world
        .resource::<Treaties>()
        .get(PLAYER, RIVAL)
        .is_none());
    assert_eq!(
        rig.app
            .world
            .resource::<Hostilities>()
            .get(PLAYER, RIVAL)
            .unwrap()
            .started_by,
        PLAYER
    );
    assert!(
        (attacked(&rig.app, RIVAL, PLAYER) + cost).abs() < cost * 0.5,
        "charged once, not per turn of the fight (got {})",
        attacked(&rig.app, RIVAL, PLAYER)
    );
    let _ = rig.home;
}

// ---- checkpoints --------------------------------------------------------------------------

#[test]
fn the_four_books_round_trip_a_checkpoint() {
    let mut rig = rig();
    let leader = living_leader(&mut rig.app, PLAYER);
    open(&mut rig.app, Some(leader), HostilityCause::Field);
    rig.app
        .world
        .resource_mut::<RefusedDemands>()
        .record(PLAYER, RIVAL, tile_source(), 3);
    rig.app.world.resource_mut::<LeavePromises>().record(
        RIVAL,
        FactionId(5),
        SourceRef::Herd {
            id: "h1".to_string(),
        },
        4,
    );
    rig.app
        .world
        .resource_mut::<StayContracts>()
        .add(StayContract {
            payer: RIVAL,
            demander: FactionId(5),
            source: tile_source(),
            goods: Default::default(),
            turns: 7,
            state: StayState::AwaitingPayment { party: BandId(2) },
        });
    let state = capture_sim_state(&rig.app.world);
    let hostilities = rig.app.world.resource::<Hostilities>().clone();
    let refused = rig.app.world.resource::<RefusedDemands>().clone();
    let promises = rig.app.world.resource::<LeavePromises>().clone();
    let contracts = rig.app.world.resource::<StayContracts>().clone();
    *rig.app.world.resource_mut::<Hostilities>() = Hostilities::default();
    *rig.app.world.resource_mut::<RefusedDemands>() = RefusedDemands::default();
    *rig.app.world.resource_mut::<LeavePromises>() = LeavePromises::default();
    *rig.app.world.resource_mut::<StayContracts>() = StayContracts::default();
    restore_sim_state(&mut rig.app.world, &state);
    assert_eq!(*rig.app.world.resource::<Hostilities>(), hostilities);
    assert_eq!(*rig.app.world.resource::<RefusedDemands>(), refused);
    assert_eq!(*rig.app.world.resource::<LeavePromises>(), promises);
    assert_eq!(*rig.app.world.resource::<StayContracts>(), contracts);
}

// ---- a party already walking ----------------------------------------------------------------

/// Spawn an offer party from the home band toward the rival camp, on its way.
fn launch_offer(rig: &mut Rig) -> Entity {
    let destination_pos = tile_of(&rig.app, rig.rival);
    let mut cohort = rig
        .app
        .world
        .get::<PopulationCohort>(rig.home)
        .expect("the home band")
        .clone();
    cohort.working = Scalar::from_u32(CREW);
    cohort.children = Scalar::zero();
    cohort.elders = Scalar::zero();
    cohort.stores = core_sim::LocalStore::new();
    cohort.sync_size();
    let band_id = rig
        .app
        .world
        .resource_mut::<core_sim::BandIdAllocator>()
        .allocate();
    rig.app
        .world
        .spawn((
            cohort,
            band_id,
            LaborAllocation::default(),
            core_sim::StartingUnit::new("expedition".to_string(), Vec::new()),
            core_sim::Expedition {
                home_band: rig.home,
                mission: core_sim::ExpeditionMission::Trade {
                    destination_band: rig.rival_id,
                    destination_faction: RIVAL,
                    destination_name: String::new(),
                    terms: core_sim::ShipmentTerms::Offer,
                },
                phase: core_sim::ExpeditionPhase::Outbound,
                announced: false,
                pending_reveal: Vec::new(),
                pending_contacts: Default::default(),
                kit: core_sim::EquipmentConfig::builtin().default_kit(core_sim::KitJob::Hunt),
                cargo: core_sim::LocalStore::new(),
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
        .id()
}

#[test]
fn an_offer_party_that_arrives_at_a_hostile_people_goes_home_and_posts_nothing() {
    let mut rig = rig();
    let party = launch_offer(&mut rig);
    open(&mut rig.app, None, HostilityCause::Field);
    let mut turned_home = false;
    for _ in 0..BATTLE_TURNS {
        run_turn(&mut rig.app);
        assert!(
            rig.app.world.resource::<PendingDealings>().is_empty(),
            "nothing is ever posted at a hostile camp"
        );
        if rig
            .app
            .world
            .get::<core_sim::Expedition>(party)
            .is_some_and(|e| e.phase == core_sim::ExpeditionPhase::Returning)
        {
            turned_home = true;
            break;
        }
    }
    assert!(turned_home, "the party walks home on arrival");
}

// ---- Part A: the turn a camp attack settles, and parties meeting hostility ----------------------

#[test]
fn a_camp_attack_opens_hostility_the_turn_it_lands_and_charges_goodwill_once() {
    let mut rig = rig();
    let cost = rig
        .app
        .world
        .resource::<DiplomacyConfigHandle>()
        .get()
        .goodwill
        .attack;
    apply_war_party(
        &mut rig.app.world,
        PLAYER,
        rig.home_id.0,
        RAIDERS,
        rig.rival_id.0,
        0,
        Some(FIELD_FOOD),
    )
    .expect("the war party goes out");
    let mut opened = None;
    for _ in 0..BATTLE_TURNS {
        run_turn(&mut rig.app);
        if hostile(&rig.app) {
            opened = Some(rig.app.world.resource::<SimulationTick>().0);
            break;
        }
    }
    let opened = opened.expect("the first blow opens hostility the turn it lands");
    let charged = attacked(&rig.app, RIVAL, PLAYER);
    assert!(
        (charged + cost).abs() < cost * 0.5,
        "charged on the opening turn {opened}, got {charged}"
    );
    for _ in 0..3 {
        run_turn(&mut rig.app);
    }
    assert!(attacked(&rig.app, RIVAL, PLAYER) >= charged - cost * 0.1);
    assert!(
        attacked(&rig.app, RIVAL, PLAYER) > -cost * 1.5,
        "once, not per turn"
    );
}

fn peoples_word(app: &App) -> (core_sim::word::WordEntry, core_sim::word::WordEntry) {
    let word = app.world.resource::<core_sim::word::PeoplesWord>();
    (word.get(PLAYER, RIVAL), word.get(RIVAL, PLAYER))
}

#[test]
fn an_offer_party_arriving_at_a_friendly_camp_posts_but_a_hostile_one_goes_home_with_its_cargo() {
    // Control: the same arrival, not hostile, posts the offer.
    let mut rig = rig();
    launch_offer(&mut rig);
    let mut posted = false;
    for _ in 0..BATTLE_TURNS {
        run_turn(&mut rig.app);
        if !rig.app.world.resource::<PendingDealings>().is_empty() {
            posted = true;
            break;
        }
    }
    assert!(
        posted,
        "a party arriving at a camp that is not hostile posts"
    );

    // Hostile: it goes home and nothing is posted.
    let mut rig = rig_();
    let party = launch_offer(&mut rig);
    rig.app
        .world
        .get_mut::<core_sim::Expedition>(party)
        .unwrap()
        .cargo
        .add_food("dry", scalar_from_f32(5.0));
    open(&mut rig.app, None, HostilityCause::Field);
    let before = peoples_word(&rig.app);
    for _ in 0..BATTLE_TURNS {
        run_turn(&mut rig.app);
        assert!(rig.app.world.resource::<PendingDealings>().is_empty());
    }
    assert_eq!(peoples_word(&rig.app).0.unpaid, before.0.unpaid);
}

fn rig_() -> Rig {
    rig()
}

#[test]
fn an_agreed_trade_already_walking_when_hostility_opens_costs_neither_word() {
    let mut rig = rig();
    let party = launch_offer(&mut rig);
    {
        let mut expedition = rig
            .app
            .world
            .get_mut::<core_sim::Expedition>(party)
            .unwrap();
        expedition.cargo.add_food("dry", scalar_from_f32(5.0));
        if let core_sim::ExpeditionMission::Trade { terms, .. } = &mut expedition.mission {
            *terms = core_sim::ShipmentTerms::Agreed {
                agreed_return: core_sim::GoodsLines::default(),
                dealing: core_sim::DealingId(1),
            };
        }
    }
    open(&mut rig.app, None, HostilityCause::Field);
    let before = peoples_word(&rig.app);
    for _ in 0..BATTLE_TURNS {
        run_turn(&mut rig.app);
    }
    let after = peoples_word(&rig.app);
    assert_eq!(after.0.unpaid, before.0.unpaid);
    assert_eq!(after.1.unpaid, before.1.unpaid);
    assert_eq!(after.0.broken, before.0.broken);
    assert_eq!(after.1.broken, before.1.broken);
}
