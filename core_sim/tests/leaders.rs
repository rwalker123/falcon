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

use core_sim::leader_work::refresh_leader_work_world;
use core_sim::leaders::{assign_leader, LeaderClock, LeaderMaking, NewLeader};
use core_sim::save::{decode_save, encode_save};
use core_sim::scenario::{parse_scenario, ScenarioContext};
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::tribe_levy::tribe_work;
use core_sim::{
    advance_leadership, advance_tribes, check_leader_agreement, leader_threshold,
    publish_baseline_snapshot, reconcile_band_culture_layers, run_turn, BandId, BandLeadership,
    BandName, BeliefRegistry, BeliefSource, BranchId, CommandEventKind, CommandEventLog,
    ConnectionKey, ConnectionLedger, CultureManager, CultureOwner, DiscoveryProgressLedger,
    FactionId, FoundingLines, LaborAllocation, LaborTarget, LadderConfigHandle, LeaderHome,
    LeaderId, LeaderKind, LeaderNameCatalogHandle, LeaderPost, LeaderRegistry, LeaderSpecialty,
    LeaderStage, LeadershipConfig, LeadershipConfigHandle, MaterialsConfig, PopulationCohort,
    ResidentBand, Sighting, SimulationConfig, SimulationTick, SnapshotHistory, Tile,
    TileImprovementRegistry, Tribe, TribeId, TribeRegistry, CULTURE_TRAIT_AXES,
    OPENING_MATERIAL_READING, RITUAL_DISCOVERY_ID,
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
const MONUMENT_CREW: u32 = 4;
/// Turns a monument is kept for.
const KEPT_TURNS: usize = 4;
/// Work a half-built monument is short of: its whole second half.
const HALF_BUILT_SHORT: f32 = 20.0;
const SEASONED: f64 = 40.0;

fn spawn_world() -> App {
    let mut app = core_sim::build_test_app();
    let mut config = app.world.resource::<SimulationConfig>().clone();
    config.map_preset_id = "earthlike".to_string();
    config.map_seed = core_sim::HARNESS_MAP_SEED;
    app.world.insert_resource(config);
    // Nobody dies of age or suddenly here: the tests about that set their own chances.
    chances(&mut app, 0.0, 0.0);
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
    let clock = LeaderClock::of_world(&app.world).expect("configs");
    app.world.resource_mut::<LeaderRegistry>().mint(
        LeaderMaking {
            catalog: &names,
            map_seed,
            clock,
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
        assert!(now.pending_tribe_practice.is_empty());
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

/// Put a standing monument (short of it by `short` work) at [`PLACE`] and a crew of the band's on it.
fn keep_a_monument(app: &mut App, band: Entity, short: f32) {
    let ladder = app.world.resource::<LadderConfigHandle>().get();
    let branch = BranchId::new(MONUMENT_BRANCH);
    let (base, width) = core_sim::tile_rung_span(MONUMENT.parse().unwrap(), &ladder);
    {
        let mut improvements = app.world.resource_mut::<TileImprovementRegistry>();
        improvements.place(PLACE, branch, FACTION, &ladder);
        improvements
            .get_mut(PLACE, branch)
            .unwrap()
            .set_position(base + width - short, &ladder);
    }
    app.world
        .get_mut::<LaborAllocation>(band)
        .unwrap()
        .set_assignment(
            LaborTarget::Tile {
                tile: PLACE,
                branch,
            },
            MONUMENT_CREW,
            MONUMENT_CREW,
            None,
        );
}

/// A led band of its own on [`PLACE`].
fn a_keeper(app: &mut App) -> Entity {
    let (one, _) = led_band(app, 1, 60);
    stand_at(app, one, PLACE);
    one
}

#[test]
fn a_kept_standing_monument_banks_religious_points_on_the_keeping_band() {
    let mut app = spawn_world();
    let one = a_keeper(&mut app);
    keep_a_monument(&mut app, one, 0.0);
    let before = holder(&app, one).unwrap();
    for _ in 0..KEPT_TURNS {
        run_turn(&mut app);
    }
    let points = leadership(&app, one).practice_of(LeaderSpecialty::Religious);
    assert!(points > 0.0, "keeping earns");
    assert_eq!(
        registry(&app)
            .get(before)
            .unwrap()
            .experience_in(LeaderSpecialty::Religious),
        points,
        "the post's holder gains the same"
    );
}

#[test]
fn a_tribes_monument_banks_to_the_tribe_and_a_half_built_one_earns_nothing() {
    let Pair { mut app, one, .. } = formed_tribe();
    stand_at(&mut app, one, PLACE);
    keep_a_monument(&mut app, one, 0.0);
    app.world.resource_mut::<BeliefRegistry>().add(
        PLACE,
        BeliefSource::Deaths,
        BELIEF_ON_THE_PLACE,
    );
    tribe_work(
        &mut app.world,
        FACTION,
        id(1),
        MONUMENT_BRANCH,
        PLACE,
        None,
        None,
    )
    .expect("the standing monument is taken into the tribe's works");
    for _ in 0..KEPT_TURNS {
        run_turn(&mut app);
    }
    assert!(the_tribe(&app).practice_of(LeaderSpecialty::Religious) > 0.0);
    assert_eq!(
        leadership(&app, one).practice_of(LeaderSpecialty::Religious),
        0.0
    );

    let mut app = spawn_world();
    let half = a_keeper(&mut app);
    keep_a_monument(&mut app, half, HALF_BUILT_SHORT);
    for _ in 0..KEPT_TURNS {
        run_turn(&mut app);
    }
    assert_eq!(
        leadership(&app, half).practice_of(LeaderSpecialty::Religious),
        0.0
    );
}

/// Give `band`'s bank of `specialty` its next price and run the leadership turn.
fn fill_bank(app: &mut App, band: Entity, specialty: LeaderSpecialty) -> f64 {
    let config = config(app);
    let mut held = leadership(app, band);
    let price = leader_threshold(&config, held.earned_of(specialty));
    held.stages_paid = NO_STAGE_CREDIT;
    held.banks.entry(specialty).or_default().practice = price;
    app.world.entity_mut(band).insert(held);
    app.world.run_system_once(advance_leadership);
    price
}

#[test]
fn a_leaderless_band_seats_its_first_engineer_and_each_kind_is_priced_apart() {
    let mut app = spawn_world();
    let one = band(&mut app, 1, 30);
    let base = fill_bank(&mut app, one, LeaderSpecialty::Engineer);
    let first = holder(&app, one).expect("the first leader takes the post");
    let person = registry(&app).get(first).unwrap();
    assert_eq!(person.specialty, LeaderSpecialty::Engineer);
    assert_eq!(person.home, LeaderHome::Band(id(1)));
    assert_eq!(person.experience_in(LeaderSpecialty::Engineer), base);
    let held = leadership(&app, one);
    assert_eq!((held.leaders_earned, held.ever_earned()), (0, 1));

    let next = fill_bank(&mut app, one, LeaderSpecialty::Engineer);
    assert!(next > base, "the second of a kind costs more");
    let religious = fill_bank(&mut app, one, LeaderSpecialty::Religious);
    assert_eq!(religious, base, "another kind starts at the first price");
    let pool: Vec<LeaderSpecialty> = registry(&app)
        .pool_of(FACTION)
        .map(|leader| leader.specialty)
        .collect();
    assert_eq!(
        pool,
        vec![LeaderSpecialty::Engineer, LeaderSpecialty::Religious]
    );
    assert!(labels(&app, CommandEventKind::LeaderRose)
        .iter()
        .any(|label| label.contains("a Religious Leader")));
    agree(&mut app);
}

#[test]
fn the_new_kinds_are_on_the_wire_and_survive_a_save() {
    let Pair { mut app, one, .. } = formed_tribe();
    fill_bank(&mut app, one, LeaderSpecialty::Engineer);
    let mut held = leadership(&app, one);
    held.bank_points(LeaderSpecialty::Religious, 3.0);
    app.world.entity_mut(one).insert(held.clone());

    let bytes = frame(&mut app);
    let snapshot = sim_schema::decode_snapshot_flatbuffer(&bytes).expect("a valid frame");
    let row = snapshot
        .populations
        .iter()
        .find(|row| row.band_id == id(1).0)
        .expect("band 1");
    let kinds = |banks: &[sim_schema::LeaderBankState]| -> Vec<String> {
        banks.iter().map(|bank| bank.specialty.clone()).collect()
    };
    assert_eq!(
        kinds(&row.leader_banks),
        ["civic", "military", "religious", "engineer"]
    );
    assert_eq!(kinds(&row.tribe_leader_banks), ["civic", "religious"]);
    assert_eq!(row.leader_banks[2].practice, 3.0);
    assert_eq!(row.leader_banks[0].threshold, row.leadership_threshold);
    assert_eq!(row.leaders_earned, held.ever_earned());
    let engineer = snapshot
        .leaders
        .iter()
        .find(|leader| leader.specialty == "engineer")
        .expect("the engineer's row");
    assert_eq!(engineer.experience_by_kind.len(), 1);
    assert_eq!(engineer.experience_by_kind[0].specialty_word, "Engineer");

    let saved = encode_save(&app.world).expect("the world saves");
    let (_, payload) = decode_save(&saved).expect("the save decodes");
    let checkpoint = capture_sim_state(&app.world);
    assert_eq!(payload.sim.leaders, *registry(&app));
    app.world.entity_mut(one).insert(BandLeadership::default());
    restore_sim_state(&mut app.world, &checkpoint);
    let restored = app
        .world
        .query::<(&BandId, &BandLeadership)>()
        .iter(&app.world)
        .find(|(band, _)| **band == id(1))
        .map(|(_, leadership)| leadership.clone())
        .expect("band 1");
    assert_eq!(restored.banks, held.banks);
}

#[test]
fn a_scenario_sets_banks_of_every_kind_and_refuses_what_is_not_one() {
    let app = core_sim::build_test_app();
    let context = ScenarioContext::from_world(&app.world);
    let file = include_str!("../scenarios/leaders_playtest.json");
    parse_scenario(file, &context).unwrap_or_else(|refusals| panic!("refused: {refusals:?}"));

    let mut broken: serde_json::Value = serde_json::from_str(file).unwrap();
    broken["factions"][0]["bands"][0]["leader_banks"] =
        serde_json::json!({ "civic": 1.0, "engineer": -1.0 });
    broken["factions"][0]["tribes"][0]["leader_banks"] = serde_json::json!({ "poet": 1.0 });
    let Err(refusals) = parse_scenario(&broken.to_string(), &context) else {
        panic!("the file is refused");
    };
    let paths: Vec<&str> = refusals
        .iter()
        .map(|refusal| refusal.path.as_str())
        .collect();
    assert_eq!(
        paths,
        [
            "factions[0].bands[0].leader_banks.civic",
            "factions[0].bands[0].leader_banks.engineer",
            "factions[0].tribes[0].leader_banks.poet",
        ]
    );
}

#[test]
fn a_tribes_bank_raises_its_kind_to_the_pool_at_home_in_the_tribe() {
    let Pair { mut app, one, .. } = formed_tribe();
    let tribe = the_tribe(&app).id;
    let price = leader_threshold(&config(&app), 0);
    let mut held = leadership(&app, one);
    held.park_for_tribe(LeaderSpecialty::Religious, price);
    app.world.entity_mut(one).insert(held);
    turn(&mut app);

    let raised: Vec<_> = registry(&app)
        .pool_of(FACTION)
        .filter(|leader| leader.specialty == LeaderSpecialty::Religious)
        .collect();
    assert_eq!(raised.len(), 1);
    assert_eq!(raised[0].home, LeaderHome::Tribe(tribe));
    assert_eq!(the_tribe(&app).earned_of(LeaderSpecialty::Religious), 1);
    assert_eq!(the_tribe(&app).practice_of(LeaderSpecialty::Religious), 0.0);
}

/// Give a leader `points` of experience in a kind.
fn season(app: &mut App, leader: LeaderId, specialty: LeaderSpecialty, points: f64) {
    app.world
        .resource_mut::<LeaderRegistry>()
        .add_experience(leader, specialty, points);
}

fn work_help(app: &App, band: Entity, specialty: LeaderSpecialty) -> f64 {
    leadership(app, band).work_help(specialty)
}

/// **A leader helps the work of their own kind where they lead**: more at home, a settled tribe
/// leader's share reaching each member band, an acting one's nothing, and one kind of experience
/// helping no other.
#[test]
fn a_leaders_help_is_by_kind_more_at_home_and_shared_down_from_a_settled_tribe_leader() {
    let Pair {
        mut app,
        one,
        two,
        second,
        ..
    } = formed_tribe();
    let config = config(&app);
    let per = config.work_help_per_experience;
    season(&mut app, second, LeaderSpecialty::Engineer, SEASONED);
    refresh_leader_work_world(&mut app.world);
    let own = SEASONED * per * config.work_home_bonus;
    assert!((work_help(&app, two, LeaderSpecialty::Engineer) - own).abs() < 1e-12);
    assert_eq!(work_help(&app, two, LeaderSpecialty::Religious), 0.0);
    assert!(the_tribe(&app).leader.acting);
    assert_eq!(work_help(&app, one, LeaderSpecialty::Engineer), 0.0);

    // Settled over the tribe (promoted, their old band refilled), they reach both bands.
    let tribe = the_tribe(&app).id;
    assign(&mut app, second, LeaderPost::Tribe(tribe), None).expect("accepted");
    let shared = own * config.work_level_share;
    for band in [one, two] {
        let help = leadership(&app, band).work_help[&LeaderSpecialty::Engineer];
        assert!((help.from_tribe_leader - shared).abs() < 1e-12, "{help:?}");
    }

    // Away from home the bonus is gone.
    let (stranger, _) = led_band(&mut app, 7, 20);
    let pooled = raise_a_pool_leader(&mut app, one);
    season(&mut app, pooled, LeaderSpecialty::Religious, SEASONED);
    assign(&mut app, pooled, LeaderPost::Band(id(7)), None).expect("accepted");
    assert!((work_help(&app, stranger, LeaderSpecialty::Religious) - SEASONED * per).abs() < 1e-12);
}

/// **Civic experience widens the leader's own reach**, and the wire carries the help figures.
#[test]
fn civic_experience_widens_the_reach_and_the_wire_carries_the_help() {
    let mut app = spawn_world();
    let (one, leader) = led_band(&mut app, 1, 40);
    let config = config(&app);
    let read = |app: &mut App| {
        let bytes = frame(app);
        sim_schema::decode_snapshot_flatbuffer(&bytes).expect("a valid frame")
    };
    let base = read(&mut app);
    let row = |snapshot: &sim_schema::WorldSnapshot| {
        snapshot
            .populations
            .iter()
            .find(|row| row.band_id == id(1).0)
            .expect("band 1")
            .clone()
    };
    assert_eq!(
        f64::from(row(&base).leader_reach),
        config.reach_chief_people
    );
    assert!(row(&base).leader_help.is_empty());

    season(&mut app, leader, LeaderSpecialty::Civic, SEASONED);
    season(&mut app, leader, LeaderSpecialty::Engineer, SEASONED);
    refresh_leader_work_world(&mut app.world);
    let after = read(&mut app);
    let help = work_help(&app, one, LeaderSpecialty::Civic);
    assert!(help > 0.0);
    assert_eq!(
        row(&after).leader_reach,
        (config.reach_chief_people * (1.0 + help)) as f32
    );
    let carried = row(&after).leader_help;
    assert_eq!(carried.len(), 1, "{carried:?}");
    assert_eq!(carried[0].specialty, "engineer");
    assert_eq!(carried[0].help, carried[0].from_band_leader);
    let posted = after
        .leaders
        .iter()
        .find(|state| state.id == leader.0)
        .expect("the leader row");
    let kind = posted
        .experience_by_kind
        .iter()
        .find(|kind| kind.specialty == "engineer")
        .expect("engineer experience");
    assert_eq!(
        kind.help,
        (SEASONED * config.work_help_per_experience) as f32
    );
    assert_eq!(
        kind.help_at_home,
        (SEASONED * config.work_help_per_experience * config.work_home_bonus) as f32
    );
}

/// **A monument's belief is multiplied by its keeper's leader**, against an unled twin.
#[test]
fn a_kept_monument_gives_more_belief_under_an_experienced_religious_leader() {
    let belief_after = |experience: f64| {
        let mut app = spawn_world();
        let one = a_keeper(&mut app);
        keep_a_monument(&mut app, one, 0.0);
        let leader = holder(&app, one).unwrap();
        season(&mut app, leader, LeaderSpecialty::Religious, experience);
        refresh_leader_work_world(&mut app.world);
        for _ in 0..KEPT_TURNS {
            run_turn(&mut app);
        }
        app.world.resource::<BeliefRegistry>().get(PLACE)
    };
    assert!(belief_after(SEASONED) > belief_after(0.0));
}

#[test]
fn a_monument_nobody_keeps_earns_nothing() {
    let mut app = spawn_world();
    let one = a_keeper(&mut app);
    keep_a_monument(&mut app, one, 0.0);
    app.world
        .get_mut::<LaborAllocation>(one)
        .unwrap()
        .assignments
        .clear();
    for _ in 0..KEPT_TURNS {
        run_turn(&mut app);
    }
    assert_eq!(
        leadership(&app, one).practice_of(LeaderSpecialty::Religious),
        0.0
    );
}

// ---------------------------------------------------------------------------------------------
// Life stages
// ---------------------------------------------------------------------------------------------

/// Well past the start of old age.
const LONG_OLD: i32 = -200;

/// Chances under which only the old die, and each of them on their next turn.
fn only_the_old_die(app: &mut App) {
    chances(app, 0.0, 1.0);
}

/// Set the chance of dying of everyone not old, and of the old (with no rise).
fn chances(app: &mut App, before_old: f64, old: f64) {
    let levers = LeadershipConfig {
        leader_death_young: before_old,
        leader_death_middle: before_old,
        leader_death_old: old,
        leader_death_old_rise: 0.0,
        ..(*config(app)).clone()
    };
    app.world
        .insert_resource(LeadershipConfigHandle::new(std::sync::Arc::new(levers)));
}

/// One turn's leadership and tribe passes, on the next tick.
fn year(app: &mut App) {
    let next = app.world.resource::<SimulationTick>().0.max(FIXTURE_TURN) + 1;
    app.world.resource_mut::<SimulationTick>().0 = next;
    app.world.run_system_once(advance_leadership);
    app.world.run_system_once(advance_tribes);
}

/// Make `leader` old `old_in` turns from the current tick.
fn ageing(app: &mut App, leader: LeaderId, old_in: i32) {
    let now = app.world.resource::<SimulationTick>().0;
    app.world
        .resource_mut::<LeaderRegistry>()
        .set_stages(leader, now, None, Some(old_in));
}

fn stage_of(app: &App, leader: LeaderId) -> LeaderStage {
    registry(app).get(leader).expect("the leader lives").stage
}

/// `(tick, label, detail)` of the lines of `kind` about `leader`.
fn lines_about(app: &App, kind: CommandEventKind, leader: LeaderId) -> Vec<(u64, String, String)> {
    let key = format!("leader={} ", leader.0);
    app.world
        .resource::<CommandEventLog>()
        .iter()
        .filter(|entry| entry.kind == kind)
        .filter_map(|entry| {
            let detail = entry.detail.clone()?;
            detail
                .starts_with(&key)
                .then(|| (entry.tick, entry.label.clone(), detail))
        })
        .collect()
}

fn tick_of(app: &App) -> u64 {
    app.world.resource::<SimulationTick>().0
}

#[test]
fn a_bands_leader_is_told_of_once_on_growing_old_and_is_succeeded_in_one_line() {
    let mut app = spawn_world();
    only_the_old_die(&mut app);
    let (one, first) = led_band(&mut app, 1, 30);
    year(&mut app);
    ageing(&mut app, first, 2);
    year(&mut app);
    assert_ne!(stage_of(&app, first), LeaderStage::Old);
    assert!(lines_about(&app, CommandEventKind::LeaderOld, first).is_empty());

    // The turn they become old they are told of, and cannot die of it.
    year(&mut app);
    assert_eq!(stage_of(&app, first), LeaderStage::Old);
    assert_eq!(holder(&app, one), Some(first));
    let told = lines_about(&app, CommandEventKind::LeaderOld, first);
    assert_eq!(told.len(), 1);
    assert_eq!(told[0].0, tick_of(&app));
    assert_eq!(told[0].1, "Chief1, chief of Test1, has grown old.");
    assert!(
        told[0].2.contains("name=Chief1 post=band band="),
        "{}",
        told[0].2
    );

    year(&mut app);
    assert!(registry(&app).get(first).is_none());
    let next = holder(&app, one).expect("a lone band is never leaderless");
    let next_name = registry(&app).get(next).unwrap().name.clone();
    let died = lines_about(&app, CommandEventKind::LeaderDied, first);
    assert_eq!(died.len(), 1);
    assert_eq!(
        died[0].1,
        format!("Chief1, chief of Test1, has died of old age. {next_name} leads now.")
    );
    assert!(
        died[0].2.contains("cause=age")
            && died[0]
                .2
                .ends_with(&format!("next={} next_name={next_name}", next.0)),
        "{}",
        died[0].2
    );
    assert!(lines_about(&app, CommandEventKind::LeaderPosted, next).is_empty());
    assert_eq!(leadership(&app, one).leaders_earned, 1);
    agree(&mut app);
    year(&mut app);
    assert_eq!(
        lines_about(&app, CommandEventKind::LeaderDied, first).len(),
        1
    );
}

#[test]
fn an_old_leader_is_told_of_once_and_a_young_one_dies_suddenly() {
    let mut app = spawn_world();
    chances(&mut app, 0.0, 0.0);
    let (one, first) = led_band(&mut app, 1, 30);
    year(&mut app);
    ageing(&mut app, first, 1);
    for _ in 0..5 {
        year(&mut app);
    }
    assert_eq!(
        lines_about(&app, CommandEventKind::LeaderOld, first).len(),
        1
    );
    assert_eq!(holder(&app, one), Some(first), "a chance of 0 kills nobody");

    let mut app = spawn_world();
    chances(&mut app, 1.0, 0.0);
    let (one, first) = led_band(&mut app, 1, 30);
    year(&mut app);
    year(&mut app);
    let died = lines_about(&app, CommandEventKind::LeaderDied, first);
    assert!(
        died[0]
            .1
            .starts_with("Chief1, chief of Test1, has died suddenly. "),
        "{}",
        died[0].1
    );
    assert!(died[0].2.contains("cause=sudden"), "{}", died[0].2);
    assert!(lines_about(&app, CommandEventKind::LeaderOld, first).is_empty());
    assert!(holder(&app, one).is_some_and(|next| next != first));
}

#[test]
fn a_waiting_leader_dies_and_a_dead_one_succeeds_nobody() {
    let mut app = spawn_world();
    only_the_old_die(&mut app);
    let (one, first) = led_band(&mut app, 1, 30);
    let pooled = raise_a_pool_leader(&mut app, one);
    ageing(&mut app, pooled, LONG_OLD);
    ageing(&mut app, first, LONG_OLD);
    year(&mut app);
    assert!(registry(&app).get(pooled).is_none(), "gone");
    let died = lines_about(&app, CommandEventKind::LeaderDied, pooled);
    assert!(died[0]
        .1
        .ends_with(", who had no post, has died of old age."));
    assert!(died[0].2.ends_with("post=pool"), "{}", died[0].2);
    // Both died that turn, so the band's successor is neither of them.
    let next = holder(&app, one).expect("led");
    assert!(next != first && next != pooled);
    agree(&mut app);
}

#[test]
fn a_tribes_leader_dies_acting_or_settled_and_the_tribe_picks_again() {
    // Acting: they hold a band post, so the band is refilled and the tribe picks again.
    let Pair {
        mut app,
        one,
        first,
        ..
    } = formed_tribe();
    only_the_old_die(&mut app);
    assert!(the_tribe(&app).leader.acting);
    ageing(&mut app, first, LONG_OLD);
    year(&mut app);
    let tribe = the_tribe(&app);
    assert!(tribe.leader.acting);
    assert_ne!(tribe.leader.id, first);
    assert!(holder(&app, one).is_some_and(|next| next != first));
    let died = lines_about(&app, CommandEventKind::LeaderDied, first);
    assert_eq!(died.len(), 1);
    assert!(died[0].2.contains("post=band"), "{}", died[0].2);
    agree(&mut app);

    // Settled: the most experienced band leader acts, the same turn.
    let Pair { mut app, first, .. } = formed_tribe();
    only_the_old_die(&mut app);
    for _ in 0..config(&app).acting_leader_turns {
        turn(&mut app);
    }
    let tribe = the_tribe(&app);
    assert!(!tribe.leader.acting);
    assert_eq!(tribe.leader.id, first);
    ageing(&mut app, first, LONG_OLD);
    year(&mut app);
    let after = the_tribe(&app);
    assert!(after.leader.acting);
    assert_ne!(after.leader.id, first);
    assert_eq!(after.leader.since_turn, tick_of(&app));
    let died = lines_about(&app, CommandEventKind::LeaderDied, first);
    let verb = if tribe.leader.kind.is_council() {
        "spoke for"
    } else {
        "led"
    };
    assert!(
        died[0].1.starts_with(&format!(
            "Chief1, who {verb} the {}, has died of old age.",
            tribe.name
        )),
        "{}",
        died[0].1
    );
    assert_eq!(
        lines_about(&app, CommandEventKind::LeaderPosted, after.leader.id)
            .iter()
            .filter(|line| line.0 == tick_of(&app))
            .count(),
        1
    );
    agree(&mut app);
}

#[test]
fn life_stages_survive_a_rollback_and_a_save_and_are_on_the_wire() {
    let mut app = spawn_world();
    only_the_old_die(&mut app);
    let (_, first) = led_band(&mut app, 1, 30);
    year(&mut app);
    let read = |app: &mut App, leader: LeaderId| {
        let bytes = frame(app);
        let envelope = fb::root_as_envelope(&bytes).expect("a valid envelope");
        let rows = envelope
            .payload_as_snapshot()
            .and_then(|snapshot| snapshot.leaders())
            .and_then(|section| section.leaders())
            .expect("the leader section");
        rows.iter()
            .find(|row| row.id() == leader.0)
            .map(|row| row.stage().unwrap_or_default().to_string())
    };
    assert_eq!(
        read(&mut app, first).as_deref(),
        Some(stage_of(&app, first).token())
    );
    ageing(&mut app, first, 1);
    year(&mut app);
    assert_eq!(read(&mut app, first).as_deref(), Some("old"));

    let held = registry(&app).clone();
    let checkpoint = capture_sim_state(&app.world);
    let bytes = encode_save(&app.world).expect("the world saves");
    let (_, payload) = decode_save(&bytes).expect("the save decodes");
    assert_eq!(payload.sim.leaders, held);
    year(&mut app);
    assert!(registry(&app).get(first).is_none());
    let after = registry(&app).clone();
    restore_sim_state(&mut app.world, &checkpoint);
    assert_eq!(*registry(&app), held);
    agree(&mut app);
    // The same turn replays the same.
    year(&mut app);
    assert_eq!(*registry(&app), after);
}
