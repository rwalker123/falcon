//! **One leader pool** (#956, `.claude/rules/core_sim/leadership.md`): the people, the posts they
//! hold, promotion, a tribe leader of its own, and the `assign_leader` command.
//!
//! The band fixtures are those of `tests/tribe.rs`: clones of the world's first band with an id, a
//! shared belief anchor, a flat culture layer and a full tie, driven one system at a time.

use std::collections::BTreeMap;

use bevy::app::App;
use bevy::ecs::system::RunSystemOnce;
use bevy::math::UVec2;
use bevy::prelude::{Entity, With};

use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

use core_sim::leaders::{assign_leader, LeaderNaming, NewLeader};
use core_sim::save::{decode_save, encode_save};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::tribe_levy::tribe_work;
use core_sim::{
    advance_leadership, advance_tribes, check_leader_agreement, leader_threshold,
    publish_baseline_snapshot, reconcile_band_culture_layers, run_turn, BandId, BandLeadership,
    BandName, BeliefRegistry, BeliefSource, BranchId, CommandEventKind, CommandEventLog,
    ConnectionKey, ConnectionLedger, CultureManager, CultureOwner, DiscoveryProgressLedger,
    FactionId, FoundingLines, LaborAllocation, LadderConfigHandle, LeaderHome, LeaderId,
    LeaderKind, LeaderNameCatalogHandle, LeaderPost, LeaderRegistry, LeaderSpecialty,
    LeadershipConfig, LeadershipConfigHandle, MaterialsConfig, PopulationCohort, ResidentBand,
    Sighting, SimulationConfig, SimulationTick, SnapshotHistory, Tile, TileImprovementRegistry,
    Tribe, TribeId, TribeRegistry, CULTURE_TRAIT_AXES, OPENING_MATERIAL_READING,
    RITUAL_DISCOVERY_ID,
};

const TEST_BAND_BASE: u64 = 9_000;
const FIXTURE_TURN: u64 = 20;
/// More fighting experience than any fixture leader has of every kind.
const GENERAL_EXPERIENCE: f64 = 500.0;
const PLACE: UVec2 = UVec2::new(10, 10);
const TURNS_TO_FILL_BANK: usize = 40;
const FACTION: FactionId = FactionId(0);
const OTHERS: FactionId = FactionId(1);
/// A stage index no band reaches, so a banked practice is not topped up by the band's stage.
const NO_STAGE_CREDIT: u32 = u32::MAX;
const MONUMENT_BRANCH: &str = "belief";
const MONUMENT: &str = "belief:monument";
/// Above the monument's `min_belief`.
const BELIEF_ON_THE_PLACE: f32 = 50.0;
const STONE: &str = "stone";
/// The work the monument is left short of finished.
const ONE_WORKER_TURN: f32 = 1.0;
/// Well over the monument's pile.
const STONE_IN_STORE: f32 = 60.0;
/// Turns given to a monument that is one worker-turn short of finished.
const TURNS_TO_FINISH: usize = 10;

fn spawn_world() -> App {
    let mut app = core_sim::build_test_app();
    let mut config = app.world.resource::<SimulationConfig>().clone();
    config.map_preset_id = "earthlike".to_string();
    config.map_seed = core_sim::HARNESS_MAP_SEED;
    app.world.insert_resource(config);
    app.update();
    core_sim::run_turn(&mut app);
    app
}

fn id(n: u64) -> BandId {
    BandId(TEST_BAND_BASE + n)
}

fn config(app: &App) -> std::sync::Arc<LeadershipConfig> {
    app.world.resource::<LeadershipConfigHandle>().get()
}

/// Test band `n`, with no leader.
fn band(app: &mut App, n: u64, size: u32) -> Entity {
    let template = {
        let mut query = app
            .world
            .query_filtered::<(&BandId, &PopulationCohort), With<ResidentBand>>();
        let mut rows: Vec<_> = query.iter(&app.world).collect();
        rows.sort_by_key(|(id, _)| **id);
        rows.first().expect("the world has a band").1.clone()
    };
    let mut cohort = template;
    cohort.faction = FACTION;
    cohort.size = size;
    cohort.belief_anchor = Some(PLACE);
    cohort.founding_lines = FoundingLines::founded(id(1), 2);
    let entity = app
        .world
        .spawn((
            cohort,
            ResidentBand,
            id(n),
            BandName(format!("Test{n}")),
            BandLeadership::default(),
            LaborAllocation::default(),
        ))
        .id();
    app.world.run_system_once(reconcile_band_culture_layers);
    let mut culture = app.world.resource_mut::<CultureManager>();
    let layer = culture
        .band_layer_mut_by_owner(CultureOwner::from_band(id(n)))
        .expect("the band has a culture layer");
    for axis in 0..CULTURE_TRAIT_AXES {
        layer
            .traits
            .update_value(axis, core_sim::scalar_from_f32(0.0));
    }
    entity
}

fn led_band(app: &mut App, n: u64, size: u32) -> (Entity, LeaderId) {
    let entity = band(app, n, size);
    let leader = core_sim::give_band_leader(
        &mut app.world,
        entity,
        Some(&format!("Chief{n}")),
        LeaderKind::Chief,
        1,
    )
    .expect("a leader is given");
    (entity, leader)
}

fn stand_at(app: &mut App, entity: Entity, at: UVec2) {
    let tile = {
        let mut tiles = app.world.query::<(Entity, &Tile)>();
        tiles
            .iter(&app.world)
            .find(|(_, tile)| tile.position == at)
            .map(|(entity, _)| entity)
            .expect("the map has the tile")
    };
    app.world
        .get_mut::<PopulationCohort>(entity)
        .unwrap()
        .current_tile = tile;
}

fn tie_all(app: &mut App, ns: &[u64]) {
    let mut ledger = app.world.resource_mut::<ConnectionLedger>();
    for a in ns {
        for b in ns {
            if a != b {
                ledger.insert_full_tie(
                    ConnectionKey::new(id(*a), id(*b)),
                    &Sighting::new(UVec2::ZERO, 1, "", FACTION),
                    1,
                );
            }
        }
    }
}

/// Put `units` of stone in the band's store: the pile a monument is raised from.
fn stock_stone(app: &mut App, band: Entity, units: f32) {
    let materials = MaterialsConfig::builtin();
    let characteristics: BTreeMap<String, f32> = materials
        .material(STONE)
        .expect("the shipped roster carries stone")
        .characteristics
        .iter()
        .map(|axis| (axis.clone(), OPENING_MATERIAL_READING))
        .collect();
    let key = materials
        .band_key(STONE, &characteristics)
        .expect("the shipped roster rates stone");
    app.world
        .get_mut::<PopulationCohort>(band)
        .unwrap()
        .stores
        .deposit_material(
            STONE,
            key,
            core_sim::scalar_from_f32(units),
            &characteristics,
        );
}

fn turn(app: &mut App) {
    let next = app.world.resource::<SimulationTick>().0.max(FIXTURE_TURN) + 1;
    app.world.resource_mut::<SimulationTick>().0 = next;
    app.world.run_system_once(advance_tribes);
}

fn the_tribe(app: &App) -> Tribe {
    app.world
        .resource::<TribeRegistry>()
        .tribe_of(id(1))
        .expect("the tribe stands")
        .clone()
}

struct Pair {
    app: App,
    one: Entity,
    two: Entity,
    first: LeaderId,
    second: LeaderId,
}

/// Two led kin bands, just formed into a tribe.
fn formed_tribe() -> Pair {
    let mut app = spawn_world();
    let (one, first) = led_band(&mut app, 1, 40);
    let (two, second) = led_band(&mut app, 2, 90);
    stand_at(&mut app, one, PLACE);
    stand_at(&mut app, two, PLACE + UVec2::new(4, 0));
    tie_all(&mut app, &[1, 2]);
    for _ in 0..TURNS_TO_FILL_BANK {
        turn(&mut app);
        if !app.world.resource::<TribeRegistry>().is_empty() {
            return Pair {
                app,
                one,
                two,
                first,
                second,
            };
        }
    }
    panic!("no tribe formed");
}

fn registry(app: &App) -> &LeaderRegistry {
    app.world.resource::<LeaderRegistry>()
}

fn post_of(app: &App, leader: LeaderId) -> Option<LeaderPost> {
    registry(app).get(leader).expect("the leader lives").post
}

fn holder(app: &App, band: Entity) -> Option<LeaderId> {
    app.world
        .get::<BandLeadership>(band)
        .and_then(|l| l.leader.as_ref().map(|leader| leader.id))
}

fn leadership(app: &App, band: Entity) -> BandLeadership {
    app.world.get::<BandLeadership>(band).unwrap().clone()
}

fn labels(app: &App, kind: CommandEventKind) -> Vec<String> {
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.kind == kind)
        .map(|entry| entry.label.clone())
        .collect()
}

fn agree(app: &mut App) {
    check_leader_agreement(&mut app.world).expect("the registry and the posts agree");
}

fn assign(
    app: &mut App,
    leader: LeaderId,
    target: LeaderPost,
    fill: Option<LeaderId>,
) -> Result<(), String> {
    assign_leader(&mut app.world, FACTION, leader, target, fill).map_err(|refusal| refusal.0)
}

/// Bank `practice` for a band and run the leadership turn.
fn earn(app: &mut App, band: Entity, practice: f64) {
    let mut leadership = leadership(app, band);
    leadership.from_builds = practice;
    leadership.stages_paid = NO_STAGE_CREDIT;
    app.world.entity_mut(band).insert(leadership);
    app.world.run_system_once(advance_leadership);
}

/// A second leader for `band`, waiting in the pool.
fn raise_a_pool_leader(app: &mut App, band: Entity) -> LeaderId {
    let earned = leadership(app, band).leaders_earned;
    let price = leader_threshold(&config(app), earned);
    earn(app, band, price);
    registry(app)
        .pool_of(FACTION)
        .map(|leader| leader.id)
        .max()
        .expect("a leader joined the pool")
}

#[test]
fn the_first_leader_takes_the_post_and_the_second_joins_the_pool_at_the_raised_price() {
    let mut app = spawn_world();
    let one = band(&mut app, 1, 30);
    let config = config(&app);
    let base = config.practice_threshold;
    earn(&mut app, one, base);
    let first = holder(&app, one).expect("the first leader takes the post");
    assert_eq!(post_of(&app, first), Some(LeaderPost::Band(id(1))));
    assert_eq!(leadership(&app, one).leaders_earned, 1);
    assert_eq!(leadership(&app, one).practice(), 0.0);
    let person = registry(&app).get(first).unwrap();
    assert_eq!(person.home, LeaderHome::Band(id(1)));
    assert_eq!(person.total_experience(), base);
    assert!(labels(&app, CommandEventKind::LeaderRose).is_empty());

    let second_price = base * (1.0 + config.practice_growth_per_leader);
    earn(&mut app, one, second_price - 0.5);
    assert_eq!(registry(&app).len(), 1, "short of the raised price");
    earn(&mut app, one, second_price);
    assert_eq!(holder(&app, one), Some(first), "the post does not change");
    let pooled: Vec<_> = registry(&app).pool_of(FACTION).cloned().collect();
    assert_eq!(pooled.len(), 1);
    assert_eq!(pooled[0].total_experience(), second_price);
    assert_ne!(pooled[0].name, registry(&app).get(first).unwrap().name);
    assert_eq!(
        labels(&app, CommandEventKind::LeaderRose),
        vec![format!(
            "{}, a Civic Leader, has risen in Band {}",
            pooled[0].name,
            id(1).0
        )]
    );
    agree(&mut app);
}

#[test]
fn a_tribe_opens_with_an_acting_leader_who_is_settled_after_the_wait_and_the_band_is_refilled() {
    let Pair {
        mut app,
        one,
        two,
        first,
        ..
    } = formed_tribe();
    let wait = config(&app).acting_leader_turns;
    let tribe = the_tribe(&app);
    assert!(tribe.leader.acting);
    assert_eq!(tribe.leader.id, first);
    assert_eq!(tribe.seat, id(1));
    assert_eq!(post_of(&app, first), Some(LeaderPost::Band(id(1))));
    agree(&mut app);

    for _ in 1..wait {
        turn(&mut app);
    }
    assert!(the_tribe(&app).leader.acting, "the wait is not over");
    turn(&mut app);
    let tribe = the_tribe(&app);
    assert!(!tribe.leader.acting);
    assert_eq!(tribe.leader.id, first);
    assert_eq!(post_of(&app, first), Some(LeaderPost::Tribe(tribe.id)));
    let refill = holder(&app, one).expect("the vacated band is led at once");
    assert_ne!(refill, first);
    assert_eq!(registry(&app).get(refill).unwrap().total_experience(), 0.0);
    assert_eq!(
        leadership(&app, one).leaders_earned,
        1,
        "a stand-in is not earned"
    );
    assert!(holder(&app, two).is_some());
    agree(&mut app);
}

#[test]
fn a_pool_leader_takes_a_post_and_the_displaced_one_goes_back_to_the_pool() {
    let mut app = spawn_world();
    let (one, first) = led_band(&mut app, 1, 40);
    let pooled = raise_a_pool_leader(&mut app, one);
    let before = labels(&app, CommandEventKind::LeaderPosted).len();
    assign(&mut app, pooled, LeaderPost::Band(id(1)), None).expect("accepted");
    assert_eq!(
        labels(&app, CommandEventKind::LeaderPosted).len(),
        before + 1,
        "one post taken is one line"
    );
    assert_eq!(holder(&app, one), Some(pooled));
    assert_eq!(post_of(&app, first), None);
    assert_eq!(
        leadership(&app, one).leader.unwrap().kind,
        LeaderKind::Chief
    );
    agree(&mut app);
}

#[test]
fn promoting_a_band_leader_to_the_tribe_refills_the_band_by_fill_or_the_best_in_the_pool() {
    // With `fill`.
    let Pair {
        mut app,
        one,
        two,
        second,
        ..
    } = formed_tribe();
    let tribe = the_tribe(&app).id;
    let weak = raise_a_pool_leader(&mut app, one);
    let strong = raise_a_pool_leader(&mut app, one);
    let before = labels(&app, CommandEventKind::LeaderPosted).len();
    assign(&mut app, second, LeaderPost::Tribe(tribe), Some(weak)).expect("accepted");
    assert_eq!(
        labels(&app, CommandEventKind::LeaderPosted).len(),
        before + 2,
        "the tribe's new leader and the band's, once each"
    );
    assert!(!the_tribe(&app).leader.acting);
    assert_eq!(the_tribe(&app).leader.id, second);
    assert_eq!(
        holder(&app, two),
        Some(weak),
        "the named fill takes the band"
    );
    assert_eq!(post_of(&app, strong), None);
    agree(&mut app);

    // Without it: the pool leader with the most Civic experience, before a general.
    let Pair {
        mut app,
        one,
        two,
        second,
        ..
    } = formed_tribe();
    let tribe = the_tribe(&app).id;
    let _weak = raise_a_pool_leader(&mut app, one);
    let strong = raise_a_pool_leader(&mut app, one);
    let names = app.world.resource::<LeaderNameCatalogHandle>().get();
    let map_seed = app.world.resource::<SimulationConfig>().map_seed;
    app.world.resource_mut::<LeaderRegistry>().mint(
        LeaderNaming {
            catalog: &names,
            map_seed,
        },
        NewLeader {
            faction: FACTION,
            specialty: LeaderSpecialty::Military,
            home: LeaderHome::Tribe(tribe),
            experience: GENERAL_EXPERIENCE,
            turn: FIXTURE_TURN,
        },
    );
    assign(&mut app, second, LeaderPost::Tribe(tribe), None).expect("accepted");
    assert_eq!(holder(&app, two), Some(strong));
    agree(&mut app);
}

#[test]
fn the_displaced_tribe_leader_may_fill_the_band_and_a_leader_leaving_the_tribe_leaves_an_acting_one(
) {
    let Pair {
        mut app,
        one,
        two,
        first,
        second,
    } = formed_tribe();
    let tribe = the_tribe(&app).id;
    assign(&mut app, first, LeaderPost::Tribe(tribe), None).expect("choosing the acting leader");
    assert!(!the_tribe(&app).leader.acting);
    assert_eq!(post_of(&app, first), Some(LeaderPost::Tribe(tribe)));
    agree(&mut app);

    assign(&mut app, second, LeaderPost::Tribe(tribe), Some(first))
        .expect("the displaced leader is a legal fill");
    assert_eq!(the_tribe(&app).leader.id, second);
    assert_eq!(holder(&app, two), Some(first));
    agree(&mut app);

    // The tribe's leader takes a band post: the tribe goes back to an acting leader.
    assign(&mut app, second, LeaderPost::Band(id(1)), None).expect("accepted");
    assert_eq!(holder(&app, one), Some(second));
    assert!(the_tribe(&app).leader.acting);
    agree(&mut app);
}

#[test]
fn every_refusal_says_why_and_changes_nothing() {
    let Pair {
        mut app,
        one,
        two,
        first,
        second,
    } = formed_tribe();
    let tribe = the_tribe(&app).id;
    let untried = band(&mut app, 3, 20);
    let (foreign_band, foreigner) = led_band(&mut app, 4, 20);
    app.world
        .get_mut::<PopulationCohort>(foreign_band)
        .unwrap()
        .faction = OTHERS;
    core_sim::leaders::reconcile_world(&mut app.world);

    let before = (
        registry(&app).clone(),
        leadership(&app, one),
        leadership(&app, two),
        the_tribe(&app),
    );
    let refusals: [(LeaderId, LeaderPost, Option<LeaderId>); 9] = [
        (LeaderId(999), LeaderPost::Band(id(1)), None),
        (foreigner, LeaderPost::Band(id(1)), None),
        (first, LeaderPost::Band(id(4)), None),
        (first, LeaderPost::Tribe(TribeId(999)), None),
        (first, LeaderPost::Band(id(3)), None),
        (first, LeaderPost::Band(id(1)), None),
        // A fill who holds another post, a fill who is the mover, and a fill where nothing is left.
        (first, LeaderPost::Tribe(tribe), Some(second)),
        (first, LeaderPost::Tribe(tribe), Some(first)),
        (first, LeaderPost::Band(id(2)), Some(foreigner)),
    ];
    for (leader, target, fill) in refusals {
        let refused = assign(&mut app, leader, target, fill);
        assert!(refused.is_err(), "{leader:?} -> {target:?} fill {fill:?}");
        assert!(refused.unwrap_err().ends_with('.'));
    }
    assert_eq!(
        before,
        (
            registry(&app).clone(),
            leadership(&app, one),
            leadership(&app, two),
            the_tribe(&app),
        )
    );
    assert_eq!(holder(&app, untried), None);
}

#[test]
fn a_band_that_changes_people_takes_its_leader_and_a_band_gone_loses_its() {
    let mut app = spawn_world();
    let (one, first) = led_band(&mut app, 1, 40);
    let (two, second) = led_band(&mut app, 2, 40);
    let pooled = raise_a_pool_leader(&mut app, one);
    app.world.get_mut::<PopulationCohort>(one).unwrap().faction = OTHERS;
    app.world.despawn(two);
    app.world.run_system_once(advance_leadership);
    assert_eq!(registry(&app).get(first).unwrap().faction, OTHERS);
    assert_eq!(registry(&app).get(pooled).unwrap().faction, FACTION);
    assert!(registry(&app).get(second).is_none());
    agree(&mut app);
}

#[test]
fn a_finished_tribe_work_earns_for_the_tribe_and_not_the_carrying_band() {
    let Pair {
        mut app, one, two, ..
    } = formed_tribe();
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    app.world
        .resource_mut::<DiscoveryProgressLedger>()
        .add_progress(
            FACTION,
            RITUAL_DISCOVERY_ID,
            core_sim::scalar_from_f32(ladder.knowledge.completion_threshold),
        );
    app.world.resource_mut::<BeliefRegistry>().add(
        PLACE,
        BeliefSource::Deaths,
        BELIEF_ON_THE_PLACE,
    );
    let branch = BranchId::new(MONUMENT_BRANCH);
    tribe_work(
        &mut app.world,
        FACTION,
        id(1),
        MONUMENT_BRANCH,
        PLACE,
        Some(MONUMENT),
        None,
    )
    .expect("the monument is declared");
    {
        let (base, width) = core_sim::tile_rung_span(MONUMENT.parse().unwrap(), &ladder);
        app.world
            .resource_mut::<TileImprovementRegistry>()
            .get_mut(PLACE, branch)
            .expect("the work placed it")
            .set_position(base + width - ONE_WORKER_TURN, &ladder);
    }
    stock_stone(&mut app, one, STONE_IN_STORE);
    let before = (leadership(&app, one), leadership(&app, two));
    let quantum = config(&app).practice_per_directed_build;
    for _ in 0..TURNS_TO_FINISH {
        run_turn(&mut app);
        if the_tribe(&app).practice > 0.0 {
            break;
        }
    }
    assert!(labels(&app, CommandEventKind::Extraction)
        .iter()
        .any(|label| !label.contains("already built") && label.contains("belief")));
    assert_eq!(
        the_tribe(&app).practice,
        quantum,
        "credited once, to the tribe"
    );
    for (entity, held) in [(one, &before.0), (two, &before.1)] {
        let now = leadership(&app, entity);
        assert_eq!(now.from_builds, held.from_builds, "no band is credited");
        assert_eq!(now.pending_tribe_practice, 0.0);
    }
}

#[test]
fn the_registry_survives_a_rollback_and_a_save() {
    let Pair {
        mut app,
        one,
        first,
        ..
    } = formed_tribe();
    let pooled = raise_a_pool_leader(&mut app, one);
    let tribe = the_tribe(&app);
    let held = registry(&app).clone();
    let checkpoint = capture_sim_state(&app.world);
    let bytes = encode_save(&app.world).expect("the world saves");
    let (_, payload) = decode_save(&bytes).expect("the save decodes");
    assert_eq!(payload.sim.leaders, held);

    assign(&mut app, pooled, LeaderPost::Tribe(tribe.id), None).expect("accepted");
    assert_ne!(*registry(&app), held);
    restore_sim_state(&mut app.world, &checkpoint);
    assert_eq!(*registry(&app), held);
    assert_eq!(the_tribe(&app), tribe);
    assert_eq!(registry(&app).get(first).unwrap().name, tribe.leader.name);
    agree(&mut app);
}

/// The encoded frame, captured as the game does: after the tick has advanced past the turn.
fn frame(app: &mut App) -> Vec<u8> {
    app.world.resource_mut::<SimulationTick>().0 += 1;
    publish_baseline_snapshot(&mut app.world);
    app.world.resource_mut::<SimulationTick>().0 -= 1;
    let snapshot = app
        .world
        .resource::<SnapshotHistory>()
        .latest_entry()
        .expect("a snapshot was captured")
        .snapshot;
    sim_schema::encode_snapshot_flatbuffer(snapshot.as_ref()).to_vec()
}

#[test]
fn the_wire_carries_the_peoples_own_leaders_and_each_bands_posts() {
    let Pair {
        mut app,
        one,
        first,
        second,
        ..
    } = formed_tribe();
    let pooled = raise_a_pool_leader(&mut app, one);
    let (foreign_band, foreigner) = led_band(&mut app, 4, 20);
    app.world
        .get_mut::<PopulationCohort>(foreign_band)
        .unwrap()
        .faction = OTHERS;
    core_sim::leaders::reconcile_world(&mut app.world);
    let wait = config(&app).acting_leader_turns;

    let read = |app: &mut App| {
        let bytes = frame(app);
        let envelope = fb::root_as_envelope(&bytes).expect("a valid envelope");
        let snapshot = envelope.payload_as_snapshot().expect("a snapshot");
        let leaders: BTreeMap<u64, (u8, u64, u8, f32)> = snapshot
            .leaders()
            .and_then(|section| section.leaders())
            .expect("the leader section")
            .iter()
            .map(|row| {
                (
                    row.id(),
                    (
                        row.postKind(),
                        row.postId(),
                        row.homeKind(),
                        row.experience(),
                    ),
                )
            })
            .collect();
        let row = snapshot
            .population()
            .and_then(|section| section.populations())
            .expect("the cohorts")
            .iter()
            .find(|row| row.bandId() == id(1).0)
            .expect("band 1");
        assert_eq!(row.leaderId(), first.0);
        assert_eq!(row.leadersEarned(), 2);
        assert_eq!(row.tribeLeaderId(), first.0);
        assert!(row.tribeLeaderActing());
        assert_eq!(
            f64::from(row.leadershipThreshold()),
            leader_threshold(&config(app), 2)
        );
        assert_eq!(
            f64::from(row.tribeLeadershipThreshold()),
            config(app).practice_threshold
        );
        (leaders, row.tribeLeaderActingTurnsLeft())
    };

    let (leaders, left) = read(&mut app);
    assert_eq!(left, wait);
    assert_eq!(
        leaders.keys().copied().collect::<Vec<_>>(),
        vec![first.0, second.0, pooled.0],
        "our own people only, in id order"
    );
    assert!(!leaders.contains_key(&foreigner.0));
    assert_eq!(leaders[&first.0].0, sim_schema::state::LEADER_POST_BAND);
    assert_eq!(leaders[&first.0].1, id(1).0);
    assert_eq!(leaders[&pooled.0].0, sim_schema::state::LEADER_POST_POOL);
    assert_eq!(leaders[&pooled.0].2, sim_schema::state::LEADER_HOME_BAND);
    assert!(leaders[&pooled.0].3 > 0.0);

    turn(&mut app);
    assert_eq!(read(&mut app).1, wait - 1);
}

#[test]
fn the_same_orders_make_the_same_people() {
    let play = || {
        let Pair {
            mut app,
            one,
            second,
            ..
        } = formed_tribe();
        let tribe = the_tribe(&app).id;
        raise_a_pool_leader(&mut app, one);
        assign(&mut app, second, LeaderPost::Tribe(tribe), None).expect("accepted");
        (registry(&app).clone(), the_tribe(&app))
    };
    assert_eq!(play(), play());
}
