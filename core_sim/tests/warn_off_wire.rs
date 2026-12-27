//! **The warn-off wire** (`docs/plan_warn_off.md`, slice 3), asserted on the ENCODED frame: each
//! table round-trips for a viewer that is party to it, a third people sees none of it, a foreign
//! working out of sight is absent, a hidden band's id is `0`, and a delta drops an ended row.

#![allow(dead_code, unused_imports)]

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

mod faction_support;

use core_sim::{recapture_snapshot_in_place, SimulationConfig, SnapshotHistory, ViewerFaction};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

const THIRD: FactionId = FactionId(5);
const STAY_TURNS: u32 = 7;
const ENDS_TURN: u64 = 40;
const REFUSED_TURN: u64 = 3;
const PROMISED_TURN: u64 = 4;
const SINCE_TURN: u64 = 2;
const ATTACK_TURN: u64 = 6;
const LEADER_NAME: &str = "Orrin";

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

/// The warn-off section of `viewer`'s encoded frame, run through `check`.
fn with_section<T>(
    app: &mut App,
    viewer: FactionId,
    check: impl FnOnce(fb::WarnOffSection<'_>) -> T,
) -> T {
    let bytes = frame(app, viewer);
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let section = envelope
        .payload_as_snapshot()
        .expect("a snapshot")
        .warnOff()
        .expect("the warn-off section is published");
    check(section)
}

fn seed_books(app: &mut App) {
    open_hostility(
        &mut app.world,
        PLAYER,
        RIVAL,
        Some(WarLeader {
            name: LEADER_NAME.to_string(),
            kind: core_sim::LeaderKind::Chief,
            band: BandId(1),
            since_turn: SINCE_TURN,
        }),
        HostilityCause::CampAttack,
    );
    app.world.resource_mut::<RefusedDemands>().record(
        RIVAL,
        PLAYER,
        SourceRef::tile(SOURCE_TILE),
        REFUSED_TURN,
    );
    app.world.resource_mut::<LeavePromises>().record(
        PLAYER,
        RIVAL,
        SourceRef::Herd {
            id: "herd_9".to_string(),
        },
        PROMISED_TURN,
    );
    let goods = GoodsLines {
        food: scalar_from_f32(2.5),
        ..Default::default()
    };
    app.world.resource_mut::<StayContracts>().add(StayContract {
        payer: PLAYER,
        demander: RIVAL,
        source: SourceRef::tile(SOURCE_TILE),
        goods,
        turns: STAY_TURNS,
        state: StayState::Running {
            ends_turn: ENDS_TURN,
        },
    });
}

#[test]
fn every_table_round_trips_for_a_party_and_a_third_people_sees_none() {
    let mut rig = rig();
    seed_books(&mut rig.app);
    for viewer in [PLAYER, RIVAL] {
        with_section(&mut rig.app, viewer, |section| {
            let hostility = section.hostilities().expect("hostilities").get(0);
            let other = if viewer == PLAYER { RIVAL } else { PLAYER };
            assert_eq!(hostility.otherFaction(), other.0);
            assert_eq!(hostility.startedBy(), PLAYER.0);
            assert_eq!(hostility.warLeader(), Some(LEADER_NAME));
            let refused = section.refusedDemands().expect("refused").get(0);
            assert_eq!(refused.demander(), RIVAL.0);
            assert_eq!(refused.refuser(), PLAYER.0);
            assert_eq!(refused.turn(), REFUSED_TURN);
            let source = refused.source().expect("source");
            assert_eq!(
                (source.kind(), source.x(), source.y()),
                (1, SOURCE_TILE.x, SOURCE_TILE.y)
            );
            let promise = section.leavePromises().expect("promises").get(0);
            assert_eq!((promise.promiser(), promise.to()), (PLAYER.0, RIVAL.0));
            assert_eq!(promise.source().expect("source").herdId(), Some("herd_9"));
            assert_eq!(promise.source().unwrap().kind(), 2);
            let contract = section.stayContracts().expect("contracts").get(0);
            assert_eq!(contract.payer(), PLAYER.0);
            assert_eq!(contract.demander(), RIVAL.0);
            assert_eq!(contract.turns(), STAY_TURNS);
            assert_eq!(contract.state(), Some("running"));
            assert_eq!(contract.endsTurn(), ENDS_TURN);
            assert!((contract.goods().expect("goods").food() - 2.5).abs() < 1e-3);
        });
    }
    with_section(&mut rig.app, THIRD, |section| {
        assert_eq!(section.hostilities().map_or(0, |rows| rows.len()), 0);
        assert_eq!(section.refusedDemands().map_or(0, |rows| rows.len()), 0);
        assert_eq!(section.leavePromises().map_or(0, |rows| rows.len()), 0);
        assert_eq!(section.stayContracts().map_or(0, |rows| rows.len()), 0);
    });
}

#[test]
fn the_stay_default_turns_echo_is_the_configs() {
    let mut rig = rig();
    let expected = rig
        .app
        .world
        .resource::<DiplomacyConfigHandle>()
        .get()
        .stay
        .default_turns;
    let echoed = with_section(&mut rig.app, PLAYER, |section| section.stayDefaultTurns());
    assert_eq!(echoed, expected);
    assert!(expected > 0);
}

#[test]
fn a_pending_demand_and_stay_offer_carry_their_terms_on_the_dealing_row() {
    use core_sim::dealings::DealingEnds;
    use core_sim::warn_dealings::{post_warn_dealing, WarnProposal, WarnTerms};
    use core_sim::TreatyCarrier;
    let mut rig = rig();
    let ends = DealingEnds {
        sender_faction: RIVAL,
        sender_band: rig.rival_id,
        receiver_faction: PLAYER,
        receiver_band: rig.home_id,
    };
    let pay = GoodsLines {
        food: scalar_from_f32(4.0),
        ..Default::default()
    };
    let source = SourceRef::Herd {
        id: "herd_4".to_string(),
    };
    post_warn_dealing(
        &mut rig.app.world,
        &ends,
        None,
        0,
        core_sim::LocalStore::new(),
        WarnProposal {
            terms: WarnTerms::Demand {
                source: source.clone(),
            },
            carrier: TreatyCarrier::Envoy,
        },
    );
    post_warn_dealing(
        &mut rig.app.world,
        &ends,
        None,
        0,
        core_sim::LocalStore::new(),
        WarnProposal {
            terms: WarnTerms::StayOffer(core_sim::StayTerms {
                source,
                turns: STAY_TURNS,
                goods: pay,
                payer: RIVAL,
                demander: PLAYER,
                answers_demand: true,
            }),
            carrier: TreatyCarrier::Envoy,
        },
    );
    let bytes = frame(&mut rig.app, PLAYER);
    let envelope = fb::root_as_envelope(bytes.as_ref()).expect("a valid envelope");
    let rows = envelope
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.dealings())
        .and_then(|section| section.dealings())
        .expect("the dealings section");
    assert_eq!(rows.len(), 2);
    let demand = rows.get(0);
    assert_eq!(demand.kind(), Some("demand"));
    let demand_source = demand.source().expect("source");
    assert_eq!(
        (demand_source.kind(), demand_source.herdId()),
        (2, Some("herd_4"))
    );
    assert_eq!(demand.stayTurns(), 0);
    assert!(!demand.answersDemand());
    let offer = rows.get(1);
    assert_eq!(offer.kind(), Some("stay_offer"));
    assert_eq!(offer.stayTurns(), STAY_TURNS);
    assert_eq!(offer.payerFaction(), RIVAL.0);
    assert_eq!(offer.demanderFaction(), PLAYER.0);
    assert!(offer.answersDemand());
    assert!((offer.payGoods().expect("pay").food() - 4.0).abs() < 1e-3);
    // A third people is party to neither dealing.
    let third = frame(&mut rig.app, THIRD);
    let third = fb::root_as_envelope(third.as_ref()).unwrap();
    let rows = third
        .payload_as_snapshot()
        .and_then(|snapshot| snapshot.dealings())
        .and_then(|section| section.dealings());
    assert_eq!(rows.map_or(0, |rows| rows.len()), 0);
}

fn rival_works(rig: &mut Rig, tile: UVec2) {
    set_rows(rig, vec![row(forage(tile), CREW)]);
}

fn set_rows(rig: &mut Rig, rows: Vec<LaborAssignment>) {
    let mut allocation = rig.app.world.get_mut::<LaborAllocation>(rig.rival).unwrap();
    allocation.assignments = rows;
}

fn workings(app: &mut App, viewer: FactionId) -> Vec<(u32, u32, u32, u64)> {
    with_section(app, viewer, |section| {
        section
            .foreignWorkings()
            .map(|rows| {
                rows.iter()
                    .map(|row| (row.faction(), row.x(), row.y(), row.band()))
                    .collect()
            })
            .unwrap_or_default()
    })
}

/// A tile `viewer` has no sight of under fog.
fn unseen_tile(app: &App, viewer: FactionId) -> UVec2 {
    let registry = app.world.resource::<core_sim::TileRegistry>();
    let ledger = app.world.resource::<core_sim::VisibilityLedger>();
    for y in 0..registry.height {
        for x in 0..registry.width {
            let tile = UVec2::new(x, y);
            if !ledger.is_in_sight(true, viewer, Some(tile)) {
                return tile;
            }
        }
    }
    panic!("every tile is in sight");
}

#[test]
fn a_foreign_working_in_sight_is_published_with_its_band_only_when_that_band_is_published() {
    let mut rig = rig();
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    rival_works(&mut rig, SOURCE_TILE);
    // Fog off: everything is in sight, so the rival band's own row is published and its id rides.
    let seen = workings(&mut rig.app, PLAYER);
    assert_eq!(
        seen,
        vec![(RIVAL.0, SOURCE_TILE.x, SOURCE_TILE.y, rig.rival_id.0)]
    );
    // A people never sees its own work as a foreign one.
    assert!(workings(&mut rig.app, RIVAL).is_empty());
}

/// `oursToo` per working row: whether the VIEWER's people works or owns that source too.
fn ours_too(app: &mut App, viewer: FactionId) -> Vec<(u32, bool)> {
    with_section(app, viewer, |section| {
        section
            .foreignWorkings()
            .map(|rows| {
                rows.iter()
                    .map(|row| (row.faction(), row.oursToo()))
                    .collect()
            })
            .unwrap_or_default()
    })
}

#[test]
fn a_foreign_working_says_whether_the_viewers_people_works_it_too() {
    let mut rig = rig();
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    rival_works(&mut rig, SOURCE_TILE);
    assert_eq!(
        ours_too(&mut rig.app, PLAYER),
        vec![(RIVAL.0, false)],
        "the viewer does not work it"
    );
    let mut allocation = rig.app.world.get_mut::<LaborAllocation>(rig.home).unwrap();
    allocation.assignments = vec![row(forage(SOURCE_TILE), CREW)];
    assert_eq!(
        ours_too(&mut rig.app, PLAYER),
        vec![(RIVAL.0, true)],
        "the viewer's own crew is on it too"
    );
    assert!(
        ours_too(&mut rig.app, RIVAL)
            .iter()
            .all(|(faction, _)| *faction != RIVAL.0),
        "a people's own work is never a foreign row for it"
    );
}

#[test]
fn a_working_out_of_sight_is_absent_and_a_hidden_bands_id_is_zero() {
    let mut rig = rig();
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = true;
    run_turn(&mut rig.app);
    let far = unseen_tile(&rig.app, PLAYER);
    // The rival band works a tile the viewer cannot see: nothing is published.
    rival_works(&mut rig, far);
    assert!(workings(&mut rig.app, PLAYER).is_empty());
    // The rival band works the viewer's own camp tile (in sight) from a far camp (its row is not
    // published): the working is, with the band id `0`.
    let home_tile = tile_of(&rig.app, rig.home);
    let far_index = rig
        .app
        .world
        .resource::<core_sim::TileRegistry>()
        .index(far.x, far.y)
        .unwrap();
    {
        let mut cohort = rig
            .app
            .world
            .get_mut::<PopulationCohort>(rig.rival)
            .unwrap();
        cohort.current_tile = far_index;
    }
    rival_works(&mut rig, home_tile);
    let seen = workings(&mut rig.app, PLAYER);
    assert_eq!(seen, vec![(RIVAL.0, home_tile.x, home_tile.y, 0)]);
}

#[test]
fn a_delta_drops_an_ended_row() {
    use core_sim::{FrameSink, SnapshotAudiences};
    use faction_support::{world_with, ONE_RIVAL};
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

    let mut app = world_with(ONE_RIVAL, |_| {});
    let (home, other) = (faction_support::HOME, faction_support::RIVAL);
    app.world
        .resource_mut::<SnapshotAudiences>()
        .set(vec![home, other]);
    for seat in [home, other] {
        app.world
            .resource_mut::<SnapshotHistory>()
            .drop_audience(seat);
    }
    let recorder = Arc::new(Recorder::default());
    app.world
        .resource::<SnapshotHistory>()
        .attach_sink(Arc::clone(&recorder) as Arc<dyn FrameSink>);
    let id = app.world.resource_mut::<StayContracts>().add(StayContract {
        payer: home,
        demander: other,
        source: SourceRef::tile(SOURCE_TILE),
        goods: GoodsLines::default(),
        turns: STAY_TURNS,
        state: StayState::Running {
            ends_turn: ENDS_TURN,
        },
    });
    run_turn(&mut app);
    let _ = app.world.resource::<SnapshotHistory>().audiences();
    app.world.resource_mut::<StayContracts>().remove(id);
    run_turn(&mut app);
    let _ = app.world.resource::<SnapshotHistory>().audiences();
    let frames: Vec<_> = recorder
        .frames
        .lock()
        .unwrap()
        .iter()
        .filter(|(seat, _)| *seat == home)
        .map(|(_, frame)| Arc::clone(frame))
        .collect();
    let mut held: Option<sim_schema::WorldSnapshot> = None;
    let mut saw_the_row = false;
    let mut saw_it_dropped = false;
    for bytes in &frames {
        match sim_schema::decode_frame_flatbuffer(bytes).expect("the frame decodes") {
            sim_schema::FramePayload::Snapshot(snapshot) => held = Some(snapshot),
            sim_schema::FramePayload::Delta(delta) => {
                let held = held.as_mut().expect("the first frame is full");
                if let Some(state) = &delta.warn_off {
                    saw_it_dropped |= state.stay_contracts.is_empty();
                }
                held.apply_delta(&delta).expect("the delta applies");
            }
        }
        saw_the_row |= held
            .as_ref()
            .is_some_and(|held| !held.warn_off.stay_contracts.is_empty());
    }
    assert!(saw_the_row, "the contract reached the viewer");
    assert!(saw_it_dropped, "the delta restated the section without it");
    assert!(held.unwrap().warn_off.stay_contracts.is_empty());
}
