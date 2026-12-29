//! **A message still walking** (`docs/plan_warn_off.md`): a demand or a stay offer carried by an envoy that has
//! not arrived refuses a second one about the same source to the same people, is published to the sender alone,
//! and names a herd by its species in every feed line.

#![allow(dead_code, unused_imports)]

mod common;
mod faction_support;

use bevy::app::App;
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

use core_sim::{recapture_snapshot_in_place, SnapshotHistory, ViewerFaction};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const ALREADY_ON_ITS_WAY: &str = "your message about that is already on its way";
const OTHER_TILE: UVec2 = UVec2::new(4, 3);

fn set_phase(rig: &mut Rig, party: Entity, phase: core_sim::ExpeditionPhase) {
    rig.app
        .world
        .get_mut::<core_sim::Expedition>(party)
        .unwrap()
        .phase = phase;
}

fn demand_gate(rig: &mut Rig, source: &SourceRef) -> Result<(), String> {
    let home = rig.home;
    gate_demand(
        &mut rig.app.world,
        PLAYER,
        home,
        rig.rival_id.0,
        source,
        "demand_leave",
    )
    .map(|_| ())
}

fn stay_gate(rig: &mut Rig, source: &SourceRef) -> Result<(), String> {
    let home = rig.home;
    let pay = food_pay(1.0);
    core_sim::gate_stay_offer(
        &mut rig.app.world,
        PLAYER,
        home,
        rig.rival_id.0,
        source,
        STAY_OFFER_TURNS,
        &pay,
        "stay_offer",
    )
    .map(|_| ())
}

fn both_work_two_tiles(rig: &mut Rig) {
    let rows = vec![
        row(forage(SOURCE_TILE), CREW),
        row(forage(OTHER_TILE), CREW),
    ];
    set_rows(rig, rows.clone());
    player_may_demand(rig);
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .assignments = rows;
}

fn stay_errand() -> EnvoyErrand {
    EnvoyErrand::StayOffer(StayTerms {
        source: tile_source(),
        turns: STAY_OFFER_TURNS,
        goods: GoodsLines::default(),
        payer: PLAYER,
        demander: RIVAL,
        answers_demand: false,
    })
}

#[test]
fn a_second_message_about_one_source_is_refused_while_the_first_envoy_walks() {
    let mut rig = demand_rig();
    both_work_two_tiles(&mut rig);
    demand_gate(&mut rig, &tile_source()).expect("nothing is walking yet");
    let party = envoy(&mut rig, demand_errand());
    let refused = demand_gate(&mut rig, &tile_source()).expect_err("the first is still walking");
    assert!(refused.contains(ALREADY_ON_ITS_WAY), "{refused}");
    let refused = stay_gate(&mut rig, &tile_source()).expect_err("a demand blocks a stay offer");
    assert!(refused.contains(ALREADY_ON_ITS_WAY), "{refused}");
    // Another source to the same people is a different message.
    demand_gate(&mut rig, &SourceRef::tile(OTHER_TILE)).expect("another source");
    stay_gate(&mut rig, &SourceRef::tile(OTHER_TILE)).expect("another source");
    // Delivered (waiting in their camp) or recalled (walking home, no answer): no longer on its way.
    for phase in [
        core_sim::ExpeditionPhase::AwaitingOrders,
        core_sim::ExpeditionPhase::Returning,
    ] {
        set_phase(&mut rig, party, phase);
        demand_gate(&mut rig, &tile_source()).expect("not on its way any more");
    }
}

#[test]
fn a_walking_stay_offer_blocks_a_demand_and_the_envoy_still_delivers() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    envoy(&mut rig, stay_errand());
    let refused = demand_gate(&mut rig, &tile_source()).expect_err("a stay offer blocks a demand");
    assert!(refused.contains(ALREADY_ON_ITS_WAY), "{refused}");
    wait_for(&mut rig, DealingKind::StayOffer);
}

#[test]
fn after_delivery_the_existing_already_told_them_reason_applies() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    envoy(&mut rig, demand_errand());
    wait_for(&mut rig, DealingKind::Demand);
    // A paper tribe is dissolved by a turn; give it back to ask the gate.
    player_may_demand(&mut rig);
    let refused = demand_gate(&mut rig, &tile_source()).expect_err("the demand is open");
    assert!(refused.contains("already told them to leave"), "{refused}");
    assert!(!refused.contains(ALREADY_ON_ITS_WAY), "{refused}");
}

fn frame(app: &mut App, viewer: FactionId) -> Vec<u8> {
    app.world.insert_resource(ViewerFaction(viewer));
    recapture_snapshot_in_place(&mut app.world);
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot")
        .snapshot;
    sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref()).to_vec()
}

/// `(from, to, kind, source tile or herd, party)` of the viewer's published on-the-way rows.
fn on_the_way(app: &mut App, viewer: FactionId) -> Vec<(u32, u32, String, u64)> {
    let bytes = frame(app, viewer);
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let section = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .warnOff()
        .expect("the warn-off section");
    section
        .onTheWay()
        .map(|rows| {
            rows.iter()
                .map(|row| {
                    (
                        row.from(),
                        row.to(),
                        row.kind().unwrap_or_default().to_string(),
                        row.party(),
                    )
                })
                .collect()
        })
        .unwrap_or_default()
}

#[test]
fn only_the_sender_sees_a_walking_message_and_delivery_removes_it() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    let party = envoy(&mut rig, demand_errand());
    let party_id = *rig.app.world.get::<BandId>(party).unwrap();
    assert_eq!(
        on_the_way(&mut rig.app, PLAYER),
        vec![(PLAYER.0, RIVAL.0, "demand".to_string(), party_id.0)]
    );
    assert!(
        on_the_way(&mut rig.app, RIVAL).is_empty(),
        "the receiver learns nothing before arrival"
    );
    set_phase(&mut rig, party, core_sim::ExpeditionPhase::AwaitingOrders);
    assert!(on_the_way(&mut rig.app, PLAYER).is_empty());
}

#[test]
fn a_delta_carries_the_walking_message_and_its_delivery() {
    use core_sim::{FrameSink, SnapshotAudiences};
    use std::sync::{Arc, Mutex};

    #[derive(Default)]
    struct Recorder {
        frames: Mutex<Vec<(FactionId, Arc<Vec<u8>>)>>,
    }
    impl FrameSink for Recorder {
        fn publish_frame(&self, seat: FactionId, frame: &Arc<Vec<u8>>) {
            self.frames.lock().unwrap().push((seat, Arc::clone(frame)));
        }
    }

    let mut app = faction_support::world_with(faction_support::ONE_RIVAL, |_| {});
    let (home_faction, other) = (faction_support::HOME, faction_support::RIVAL);
    app.world
        .resource_mut::<SnapshotAudiences>()
        .set(vec![home_faction, other]);
    for seat in [home_faction, other] {
        app.world
            .resource_mut::<SnapshotHistory>()
            .drop_audience(seat);
    }
    let recorder = Arc::new(Recorder::default());
    app.world
        .resource::<SnapshotHistory>()
        .attach_sink(Arc::clone(&recorder) as Arc<dyn FrameSink>);
    let mut bands = app
        .world
        .query_filtered::<(Entity, &BandId, &PopulationCohort), With<ResidentBand>>();
    let mut find = |app: &mut App, who: FactionId| {
        bands
            .iter(&app.world)
            .find(|(_, _, c)| c.faction == who)
            .map(|(e, id, _)| (e, *id))
            .unwrap()
    };
    let (home, home_id) = find(&mut app, home_faction);
    let (rival, rival_id) = find(&mut app, other);
    let mut rig = Rig {
        app,
        home,
        home_id,
        rival,
        rival_id,
    };
    run_turn(&mut rig.app);
    let _ = rig.app.world.resource::<SnapshotHistory>().audiences();
    let (party, _) = spawn_party(
        &mut rig,
        home,
        rival_id,
        other,
        ShipmentTerms::Envoy {
            errand: demand_errand(),
            outcome: None,
        },
        0.0,
    );
    // Hold the envoy where it is, so only the phase changes between the two frames.
    rig.app
        .world
        .get_mut::<core_sim::Expedition>(party)
        .unwrap()
        .mission = core_sim::ExpeditionMission::Trade {
        destination_band: rival_id,
        destination_faction: other,
        destination_name: String::new(),
        terms: ShipmentTerms::Envoy {
            errand: demand_errand(),
            outcome: None,
        },
    };
    rig.app
        .world
        .entity_mut(party)
        .remove::<core_sim::BandTravel>();
    run_turn(&mut rig.app);
    let _ = rig.app.world.resource::<SnapshotHistory>().audiences();
    set_phase(&mut rig, party, core_sim::ExpeditionPhase::AwaitingOrders);
    run_turn(&mut rig.app);
    let _ = rig.app.world.resource::<SnapshotHistory>().audiences();
    let frames: Vec<_> = recorder
        .frames
        .lock()
        .unwrap()
        .iter()
        .filter(|(seat, _)| *seat == home_faction)
        .map(|(_, frame)| Arc::clone(frame))
        .collect();
    let mut held: Option<sim_schema::WorldSnapshot> = None;
    let (mut saw_it_arrive, mut saw_it_leave) = (false, false);
    for bytes in &frames {
        match sim_schema::decode_frame_flatbuffer(bytes).expect("the frame decodes") {
            sim_schema::FramePayload::Snapshot(snapshot) => held = Some(snapshot),
            sim_schema::FramePayload::Delta(delta) => {
                let held = held.as_mut().expect("the first frame is full");
                if let Some(state) = &delta.warn_off {
                    saw_it_arrive |= !state.on_the_way.is_empty();
                    saw_it_leave |= state.on_the_way.is_empty() && saw_it_arrive;
                }
                held.apply_delta(&delta).expect("the delta applies");
            }
        }
    }
    assert!(saw_it_arrive, "a delta restated the walking message");
    assert!(
        saw_it_leave,
        "a later delta restated the section without it"
    );
    assert!(held.unwrap().warn_off.on_the_way.is_empty());
}

#[test]
fn a_demand_and_a_stay_offer_name_a_herd_by_its_species_never_its_id() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    let (id, species) = {
        let registry = rig.app.world.resource::<core_sim::HerdRegistry>();
        let herd = registry
            .herds
            .iter()
            .min_by(|a, b| a.id.cmp(&b.id))
            .expect("the world seeds herds");
        (herd.id.clone(), herd.species.clone())
    };
    let source = SourceRef::Herd { id: id.clone() };
    let herd_rows = |_: &mut Rig| vec![row(hunt(&id), CREW)];
    let rows = herd_rows(&mut rig);
    set_rows(&mut rig, rows.clone());
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .assignments = rows;
    for errand in [
        EnvoyErrand::Demand {
            source: source.clone(),
        },
        EnvoyErrand::StayOffer(StayTerms {
            source: source.clone(),
            turns: STAY_OFFER_TURNS,
            goods: GoodsLines::default(),
            payer: PLAYER,
            demander: RIVAL,
            answers_demand: false,
        }),
    ] {
        assert!(
            errand
                .describe(&core_sim::HerdNames::of(&rig.app.world))
                .contains(&species),
            "the errand reads the species"
        );
        envoy(&mut rig, errand);
    }
    for _ in 0..BATTLE_TURNS {
        let rows = herd_rows(&mut rig);
        set_rows(&mut rig, rows);
        run_turn(&mut rig.app);
    }
    let lines: Vec<String> = rig
        .app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .flat_map(|e| {
            std::iter::once(e.label.clone()).chain(e.detail.clone().map(|_| e.label.clone()))
        })
        .collect();
    assert!(
        lines.iter().any(|line| line.contains(&species)),
        "some line names the species: {lines:?}"
    );
    assert!(
        lines.iter().all(|line| !line.contains(&id)),
        "no line prints the herd's id {id}: {lines:?}"
    );
}

// ---- who answered and which place: the detail tokens of a dealing's feed lines --------------------

fn details(rig: &Rig, people: FactionId) -> Vec<String> {
    rig.app
        .world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|e| e.kind == CommandEventKind::Dealing && e.faction == people)
        .filter_map(|e| e.detail.clone())
        .collect()
}

fn has(rig: &Rig, people: FactionId, parts: &[&str]) -> bool {
    details(rig, people)
        .iter()
        .any(|d| parts.iter().all(|p| d.contains(p)))
}

fn run_turns(rig: &mut Rig, n: u32) {
    for _ in 0..n {
        rival_works_the_source(rig);
        run_turn(&mut rig.app);
    }
}

#[test]
fn a_demand_accepted_by_an_envoy_names_who_answered_and_the_place_on_every_line() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    envoy(&mut rig, demand_errand());
    let id = wait_for(&mut rig, DealingKind::Demand);
    answer(
        &mut rig,
        RIVAL,
        id,
        DealingAnswer::Accept { returned: vec![] },
    );
    run_turns(&mut rig, BATTLE_TURNS);
    let place = "source=tile:3,3";
    assert!(has(&rig, RIVAL, &["status=offered", "kind=demand", place]));
    assert!(has(
        &rig,
        PLAYER,
        &[
            "status=accepted",
            "carrier=envoy",
            "reported=envoy",
            "with=9",
            place
        ]
    ));
    // The promise line, both copies: who left, the place, the other people.
    assert!(has(&rig, RIVAL, &["status=left", "with=0", place, "by=9"]));
    assert!(has(&rig, PLAYER, &["status=left", "with=9", place, "by=9"]));
}

#[test]
fn a_demand_refused_or_never_answered_names_the_people_and_the_place() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    envoy(&mut rig, demand_errand());
    let id = wait_for(&mut rig, DealingKind::Demand);
    answer(&mut rig, RIVAL, id, DealingAnswer::Refuse);
    run_turns(&mut rig, BATTLE_TURNS);
    let place = "source=tile:3,3";
    assert!(has(&rig, RIVAL, &["status=refused", "kind=demand", place]));
    assert!(has(
        &rig,
        PLAYER,
        &["status=refused", "reported=envoy", "with=9", place]
    ));

    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    envoy(&mut rig, demand_errand());
    for _ in 0..BATTLE_TURNS * 2 {
        run_turns(&mut rig, 1);
        if has(&rig, PLAYER, &["status=expired"]) {
            break;
        }
    }
    assert!(
        has(
            &rig,
            PLAYER,
            &["status=expired", "reported=envoy", "with=9", place]
        ),
        "{:?}",
        details(&rig, PLAYER)
    );
}

#[test]
fn a_herd_demand_names_the_herd_token_and_a_stay_offer_countered_names_its_place() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    let id = rig
        .app
        .world
        .resource::<core_sim::HerdRegistry>()
        .herds
        .iter()
        .map(|herd| herd.id.clone())
        .min()
        .expect("the world seeds herds");
    let rows = vec![row(hunt(&id), CREW)];
    set_rows(&mut rig, rows.clone());
    rig.app
        .world
        .get_mut::<LaborAllocation>(rig.home)
        .unwrap()
        .assignments = rows;
    envoy(
        &mut rig,
        EnvoyErrand::StayOffer(StayTerms {
            source: SourceRef::Herd { id: id.clone() },
            turns: STAY_OFFER_TURNS,
            goods: GoodsLines::default(),
            payer: PLAYER,
            demander: RIVAL,
            answers_demand: false,
        }),
    );
    for _ in 0..BATTLE_TURNS {
        let rows = vec![row(hunt(&id), CREW)];
        set_rows(&mut rig, rows);
        run_turn(&mut rig.app);
    }
    let token = format!("source=herd:{id}");
    assert!(has(
        &rig,
        RIVAL,
        &["status=offered", "kind=stay_offer", &token]
    ));
    assert!(has(&rig, PLAYER, &["with=9", "reported=envoy", &token]));
}

const ENVOY_NOT_HOME_YET: &str = "your envoy about that is not home yet";

/// Writes the answer on the envoy party, as the receiver's answer does.
fn set_outcome(rig: &mut Rig, party: Entity, outcome: Option<core_sim::EnvoyOutcome>) {
    let mut expedition = rig
        .app
        .world
        .get_mut::<core_sim::Expedition>(party)
        .unwrap();
    let core_sim::ExpeditionMission::Trade {
        terms: ShipmentTerms::Envoy { outcome: slot, .. },
        ..
    } = &mut expedition.mission
    else {
        panic!("an envoy");
    };
    *slot = outcome;
}

fn returning_flags(app: &mut App, viewer: FactionId) -> Vec<bool> {
    let bytes = frame(app, viewer);
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let section = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .warnOff()
        .expect("the warn-off section");
    section
        .onTheWay()
        .map(|rows| rows.iter().map(|row| row.returning()).collect())
        .unwrap_or_default()
}

#[test]
fn an_envoy_walking_home_with_an_answer_is_still_a_row_until_it_reports() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    let party = envoy(&mut rig, demand_errand());
    // Walking out: a row, not returning.
    assert_eq!(returning_flags(&mut rig.app, PLAYER), vec![false]);
    // Waiting in their camp: no row (the dealing is pending instead).
    set_phase(&mut rig, party, core_sim::ExpeditionPhase::AwaitingOrders);
    assert!(returning_flags(&mut rig.app, PLAYER).is_empty());
    // Answered, walking home: the row is back, with `returning`, and the resend reads true.
    set_outcome(&mut rig, party, Some(core_sim::EnvoyOutcome::Refused));
    set_phase(&mut rig, party, core_sim::ExpeditionPhase::Returning);
    assert_eq!(returning_flags(&mut rig.app, PLAYER), vec![true]);
    assert!(
        on_the_way(&mut rig.app, RIVAL).is_empty(),
        "the receiver never sees it"
    );
    let refused = demand_gate(&mut rig, &tile_source()).expect_err("the envoy is not home");
    assert!(refused.contains(ENVOY_NOT_HOME_YET), "{refused}");
    let refused = stay_gate(&mut rig, &tile_source()).expect_err("a stay offer waits too");
    assert!(refused.contains(ENVOY_NOT_HOME_YET), "{refused}");
    // The outcome is not on the wire: the row reads the same whatever the answer was.
    set_outcome(&mut rig, party, Some(core_sim::EnvoyOutcome::Accepted));
    assert_eq!(returning_flags(&mut rig.app, PLAYER), vec![true]);
    // Recalled (walking home, no answer): never a row.
    set_outcome(&mut rig, party, None);
    assert!(returning_flags(&mut rig.app, PLAYER).is_empty());
    demand_gate(&mut rig, &tile_source()).expect("a recalled envoy blocks nothing");
}

#[test]
fn the_row_goes_the_turn_the_answer_is_reported() {
    let mut rig = demand_rig();
    player_may_demand(&mut rig);
    let party = envoy(&mut rig, demand_errand());
    let id = wait_for(&mut rig, DealingKind::Demand);
    answer(&mut rig, RIVAL, id, DealingAnswer::Refuse);
    let mut saw_returning = false;
    let mut gone = false;
    for _ in 0..BATTLE_TURNS {
        let _ = party;
        let flags = returning_flags(&mut rig.app, PLAYER);
        if flags == vec![true] {
            saw_returning = true;
        } else if saw_returning && flags.is_empty() {
            gone = true;
            break;
        }
        run_turn(&mut rig.app);
    }
    assert!(saw_returning, "the envoy walked home with the answer");
    assert!(gone, "the row went once the answer was reported");
    assert!(has(&rig, PLAYER, &["status=refused", "reported=envoy"]));
}
