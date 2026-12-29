//! **Everything that walks goes by travel time** (`.claude/rules/core_sim/travel.md`): a re-aim
//! neither costs nor gains ground, an estimate equals the turns taken, a mover sees from the hexes
//! it walked, and a mover with no way through ends its errand the way its mission says.
//!
//! Closures are switched on here; the shipped lists are empty.

use std::{collections::BTreeMap, sync::Arc};

use bevy::prelude::*;
use core_sim::grid_utils::{hex_distance_wrapped, hex_neighbor};
use core_sim::movement::NO_WAY_THROUGH;
use core_sim::sim_state::{capture_sim_state, restore_sim_state};
use core_sim::travel::{Goal, TravelGrounds, Traveller};
use core_sim::work_party::in_apron;
use core_sim::{
    build_test_app, run_turn, split_band_from_parent, BandId, BandIdAllocator, BandTravel,
    CommandEventLog, Expedition, ExpeditionMission, ExpeditionPhase, FactionId, HerdRegistry,
    LaborAllocation, LaborTarget, LocalStore, MovementConfigHandle, PopulationCohort, ResidentBand,
    RoadRegistry, RouteTrafficLog, Scalar, SettleConfig, SimulationConfig, StartingUnit, Tile,
    TileRegistry, VisibilityLedger,
};
use sim_runtime::TerrainType;

mod common;
use common::{flatten_land, set_foot_pace};

/// Hexes east of the camp an order is aimed at, past what the band can see from home.
const FAR: u32 = 12;
/// Turns long enough for any walk here to end.
const PATIENCE: u32 = 40;
/// The six sides of a hex.
const SIDES: usize = 6;
/// Ground anybody walks.
const OPEN: TerrainType = TerrainType::AlluvialPlain;
/// A terrain the tests close, to seal a hex off.
const WALL: TerrainType = TerrainType::AlpineMountain;
/// Hexes a turn for the walk whose middle is only ever passed through.
const FAST_PACE: u32 = 8;
/// Hexes of that walk, long enough that its middle is out of sight of both ends.
const LONG_WALK: u32 = 24;
/// People sent off in a detached party.
const PARTY: u32 = 2;
/// Hexes east of a sealed herd that is reached before the band finds its own leader, who takes the
/// rows over.
const SEALED_NEAR: u32 = 6;
/// Turns watched after a band is first stuck.
const STUCK_TURNS: u32 = 3;
/// Food enough that a hunting band does not starve while a walk is watched.
const LARDER: u32 = 2000;

struct Rig {
    app: App,
    band: Entity,
    faction: FactionId,
    camp: UVec2,
}

fn rig() -> Rig {
    let mut app = build_test_app();
    run_turn(&mut app);
    flatten_land(&mut app.world);
    let (band, faction, tile) = {
        let mut query = app
            .world
            .query_filtered::<(Entity, &PopulationCohort), With<ResidentBand>>();
        let (band, cohort) = query
            .iter(&app.world)
            .next()
            .expect("the campaign spawns a resident band");
        (band, cohort.faction, cohort.current_tile)
    };
    let camp = app.world.get::<Tile>(tile).expect("a tile").position;
    Rig {
        app,
        band,
        faction,
        camp,
    }
}

impl Rig {
    fn east(&self, hexes: u32) -> UVec2 {
        let width = self.app.world.resource::<TileRegistry>().width;
        UVec2::new((self.camp.x + hexes) % width, self.camp.y)
    }

    fn position(&self) -> UVec2 {
        let tile = self
            .app
            .world
            .get::<PopulationCohort>(self.band)
            .expect("the band")
            .current_tile;
        self.app.world.get::<Tile>(tile).expect("a tile").position
    }

    fn distance(&self, a: UVec2, b: UVec2) -> u32 {
        let registry = self.app.world.resource::<TileRegistry>();
        let wrap = self
            .app
            .world
            .resource::<SimulationConfig>()
            .map_topology
            .wrap_horizontal;
        hex_distance_wrapped(a, b, registry.width, wrap)
    }

    fn order(&mut self, to: UVec2) {
        self.app
            .world
            .entity_mut(self.band)
            .insert(BandTravel::to(to));
    }

    /// Send [`PARTY`] of the band's people off on `mission`, aimed at `target`.
    fn send(
        &mut self,
        mission: ExpeditionMission,
        phase: ExpeditionPhase,
        target: UVec2,
    ) -> Entity {
        let mut cohort = {
            let mut home = self
                .app
                .world
                .get_mut::<PopulationCohort>(self.band)
                .expect("the band");
            home.working -= Scalar::from_u32(PARTY);
            home.sync_size();
            home.clone()
        };
        cohort.working = Scalar::from_u32(PARTY);
        cohort.children = Scalar::zero();
        cohort.elders = Scalar::zero();
        cohort.stores = LocalStore::new();
        cohort
            .stores
            .add_food("dry", Scalar::from_u32(PARTY * PATIENCE));
        cohort.sync_size();
        let id: BandId = self.app.world.resource_mut::<BandIdAllocator>().allocate();
        self.app
            .world
            .spawn((
                cohort,
                id,
                LaborAllocation::default(),
                StartingUnit::new("expedition".to_string(), Vec::new()),
                Expedition {
                    home_band: self.band,
                    mission,
                    phase,
                    announced: false,
                    pending_reveal: Vec::new(),
                    pending_contacts: Default::default(),
                    kit: core_sim::EquipmentConfig::builtin()
                        .default_kit(core_sim::KitJob::Expedition),
                    cargo: LocalStore::new(),
                    defection_pull: Scalar::zero(),
                    station_reports: Vec::new(),
                    goodwill_news: Default::default(),
                    exchange_return: Default::default(),
                    unpaid_return: Default::default(),
                    launch_tile: None,
                    scout_pack: Default::default(),
                    aim: Some(target),
                },
                BandTravel::to(target),
            ))
            .id()
    }

    fn walking(&self) -> bool {
        self.app.world.get::<BandTravel>(self.band).is_some()
    }

    /// Close [`WALL`] and ring `centre` with it.
    fn seal(&mut self, centre: UVec2) {
        let mut handle = self.app.world.resource_mut::<MovementConfigHandle>();
        let mut config = (*handle.get()).clone();
        config.modes.foot.closed_terrain = vec![WALL];
        handle.replace(Arc::new(config));
        let registry = self.app.world.resource::<TileRegistry>();
        let (width, height) = (registry.width, registry.height);
        let ring: Vec<Entity> = (0..SIDES)
            .filter_map(|side| hex_neighbor(centre.x, centre.y, side, width, height, true))
            .filter_map(|(x, y)| registry.index(x, y))
            .collect();
        for entity in ring {
            self.app
                .world
                .get_mut::<Tile>(entity)
                .expect("a tile")
                .terrain = WALL;
        }
    }

    /// Ring the hexes beside `centre` at one hex's remove, leaving a pocket a herd wanders in
    /// without ever stepping onto the wall (beside which it could be reached).
    fn seal_pocket(&mut self, centre: UVec2) {
        let (width, height) = {
            let registry = self.app.world.resource::<TileRegistry>();
            (registry.width, registry.height)
        };
        let step = |from: UVec2, side: usize| {
            let (x, y) = hex_neighbor(from.x, from.y, side, width, height, true).expect("a hex");
            UVec2::new(x, y)
        };
        self.seal(centre);
        let inner: Vec<UVec2> = (0..SIDES).map(|side| step(centre, side)).collect();
        for &hex in &inner {
            for side in 0..SIDES {
                let outer = step(hex, side);
                if outer != centre && !inner.contains(&outer) {
                    self.set_terrain(outer, WALL);
                }
            }
        }
        for hex in inner {
            self.set_terrain(hex, OPEN);
        }
    }

    fn set_terrain(&mut self, at: UVec2, terrain: TerrainType) {
        let entity = self
            .app
            .world
            .resource::<TileRegistry>()
            .index(at.x, at.y)
            .expect("a tile");
        self.app
            .world
            .get_mut::<Tile>(entity)
            .expect("a tile")
            .terrain = terrain;
    }

    fn said(&self, words: &str) -> bool {
        self.app
            .world
            .resource::<CommandEventLog>()
            .iter()
            .any(|entry| entry.label.contains(words))
    }
}

#[test]
fn a_chase_re_aimed_every_turn_covers_the_same_ground_as_one_straight_order() {
    let walk = |re_aim: bool| -> Vec<UVec2> {
        let mut rig = rig();
        rig.order(rig.east(FAR));
        (0..FAR / 2)
            .map(|turn| {
                if re_aim {
                    // The quarry shifts a hex along the same line, every turn.
                    let target = rig.east(FAR + turn % 2);
                    let travel =
                        BandTravel::heading(rig.app.world.get::<BandTravel>(rig.band), target);
                    rig.app.world.entity_mut(rig.band).insert(travel);
                }
                run_turn(&mut rig.app);
                rig.position()
            })
            .collect()
    };
    assert_eq!(walk(true), walk(false));
}

#[test]
fn the_turns_quoted_at_the_order_are_the_turns_the_walk_takes() {
    let mut rig = rig();
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    let target = rig.east(FAR);
    let traveller = Traveller::Band;
    let pace = traveller.pace(&rig.app.world.resource::<MovementConfigHandle>().get());
    let quoted = TravelGrounds::in_world(&rig.app.world)
        .turns(
            rig.faction,
            traveller.class(),
            rig.camp,
            Goal::Hex(target),
            pace,
            0,
        )
        .expect("open ground");
    rig.order(target);
    let mut taken = 0;
    while rig.walking() && taken < PATIENCE {
        run_turn(&mut rig.app);
        taken += 1;
    }
    assert_eq!(rig.position(), target);
    assert_eq!(taken, quoted);
}

#[test]
fn a_band_with_no_way_through_stops_at_the_nearest_open_hex_and_says_so() {
    let mut rig = rig();
    let target = rig.east(FAR);
    rig.seal(target);
    rig.order(target);
    for _ in 0..PATIENCE {
        run_turn(&mut rig.app);
        if !rig.walking() {
            break;
        }
    }
    assert!(!rig.walking(), "the order ended");
    assert_eq!(
        rig.distance(rig.position(), target),
        2,
        "the hex just outside the ring"
    );
    assert!(rig.said("There is no way through to there."));
}

#[test]
fn a_mover_sees_from_the_hexes_it_walked() {
    let mut rig = rig();
    set_foot_pace(&mut rig.app.world, FAST_PACE);
    let middle = rig.east(LONG_WALK / 2);
    let seen = |rig: &Rig| {
        rig.app
            .world
            .resource::<VisibilityLedger>()
            .is_discovered(rig.faction, middle.x, middle.y)
    };
    assert!(!seen(&rig), "liveness: unseen from the camp");
    rig.order(rig.east(LONG_WALK));
    for _ in 0..PATIENCE {
        run_turn(&mut rig.app);
    }
    assert!(seen(&rig));
}

#[test]
fn a_scout_with_no_way_through_counts_as_arrived_at_the_nearest_open_hex() {
    let mut rig = rig();
    let target = rig.east(FAR);
    rig.seal(target);
    let scout = rig.send(ExpeditionMission::Scout, ExpeditionPhase::Outbound, target);
    for _ in 0..PATIENCE {
        run_turn(&mut rig.app);
        if rig.app.world.get::<BandTravel>(scout).is_none() {
            break;
        }
    }
    let expedition = rig.app.world.get::<Expedition>(scout).expect("the scout");
    assert_ne!(expedition.phase, ExpeditionPhase::Outbound, "its leg ended");
    assert!(!rig.said("There is no way through to there."));
}

#[test]
fn a_party_with_no_way_through_turns_home_and_a_returning_one_keeps_trying() {
    let mut rig = rig();
    let target = rig.east(FAR);
    rig.seal(target);
    // The host is a second band, standing inside the ring.
    let settle = SettleConfig {
        min_founding_workers: 1,
        parent_min_workers: 0,
    };
    let host = split_band_from_parent(&mut rig.app.world, rig.band, PARTY, &settle)
        .expect("the band can split")
        .band;
    let there = rig
        .app
        .world
        .resource::<TileRegistry>()
        .index(target.x, target.y)
        .expect("on the map");
    let mut query = rig.app.world.query::<(&BandId, &mut PopulationCohort)>();
    for (id, mut cohort) in query.iter_mut(&mut rig.app.world) {
        if *id == host {
            cohort.current_tile = there;
            cohort.home = there;
        }
    }
    let mission = ExpeditionMission::Station {
        host_band: host,
        host_name: String::new(),
    };
    rig.send(mission, ExpeditionPhase::Outbound, target);
    for _ in 0..PATIENCE {
        run_turn(&mut rig.app);
        if rig.said("The party is heading home.") {
            break;
        }
    }
    assert!(rig.said("There is no way through to there. The party is heading home."));

    // Sealed in with its home outside: it stays out, still trying.
    let stuck = rig.send(
        ExpeditionMission::Scout,
        ExpeditionPhase::Returning,
        rig.camp,
    );
    rig.app
        .world
        .get_mut::<PopulationCohort>(stuck)
        .expect("the party")
        .current_tile = there;
    for _ in 0..PATIENCE {
        run_turn(&mut rig.app);
    }
    assert!(
        rig.app.world.get::<Expedition>(stuck).is_some(),
        "never deleted for having no way through"
    );
    assert!(
        rig.app.world.get::<BandTravel>(stuck).is_some(),
        "its order home stands"
    );
}

/// Work each hex took from marches over a walk east of `hexes` at `pace` hexes a turn.
fn march_wear(hexes: u32, pace: u32) -> BTreeMap<(u32, u32), f32> {
    let mut rig = rig();
    set_foot_pace(&mut rig.app.world, pace);
    let target = rig.east(hexes);
    rig.order(target);
    let mut wear = BTreeMap::new();
    for _ in 0..PATIENCE {
        run_turn(&mut rig.app);
        // A march is recorded after the turn's roads pass, so it is all that waits in the log.
        for journey in &rig.app.world.resource::<RouteTrafficLog>().journeys {
            for tile in &journey.walked {
                *wear.entry((tile.x, tile.y)).or_insert(0.0) += journey.work_per_tile;
            }
        }
        if !rig.walking() {
            assert_eq!(rig.position(), target);
            return wear;
        }
    }
    panic!("the walk never ended");
}

#[test]
fn a_walk_wears_every_hex_the_same_at_any_pace() {
    let slow = march_wear(FAR / 2, 1);
    assert_eq!(slow.len() as u32, FAR / 2 + 1);
    assert_eq!(march_wear(FAR / 2, 2), slow);
}

#[test]
fn a_march_waiting_between_turns_survives_the_checkpoint() {
    let mut rig = rig();
    let target = rig.east(FAR);
    rig.order(target);
    run_turn(&mut rig.app);
    assert!(
        !rig.app
            .world
            .resource::<RouteTrafficLog>()
            .journeys
            .is_empty(),
        "fixture: the march is waiting"
    );
    let saved = capture_sim_state(&rig.app.world);
    let roads = |rig: &Rig| -> BTreeMap<(u32, u32), f32> {
        rig.app
            .world
            .resource::<RoadRegistry>()
            .iter()
            .map(|(tile, road)| ((tile.x, tile.y), road.position()))
            .collect()
    };
    run_turn(&mut rig.app);
    let unbroken = roads(&rig);
    assert!(unbroken.values().any(|position| *position > 0.0));
    restore_sim_state(&mut rig.app.world, &saved);
    run_turn(&mut rig.app);
    assert_eq!(roads(&rig), unbroken);
}

impl Rig {
    fn herd_id(&self) -> String {
        self.app
            .world
            .resource::<HerdRegistry>()
            .herds
            .first()
            .expect("the map has herds")
            .id
            .clone()
    }

    /// Keep the herd `id` standing on `at`.
    fn hold_herd(&mut self, id: &str, at: UVec2) {
        let mut registry = self.app.world.resource_mut::<HerdRegistry>();
        let herd = registry
            .herds
            .iter_mut()
            .find(|herd| herd.id == id)
            .expect("the herd");
        herd.current_pos = at;
        herd.route = vec![at];
    }

    fn hunt(&mut self, id: &str, move_with_herd: bool) {
        let workers = {
            let mut cohort = self
                .app
                .world
                .get_mut::<PopulationCohort>(self.band)
                .expect("the band");
            cohort.stores.add_food("dry", Scalar::from_u32(LARDER));
            cohort.working.to_u32()
        };
        self.app
            .world
            .get_mut::<LaborAllocation>(self.band)
            .expect("the allocation")
            .set_assignment(
                LaborTarget::Hunt {
                    fauna_id: id.to_string(),
                    floor: 0.5,
                    move_with_herd,
                    leave_kill: false,
                },
                PARTY,
                workers,
                None,
            );
    }

    fn times_said(&self, words: &str) -> usize {
        self.app
            .world
            .resource::<CommandEventLog>()
            .iter()
            .filter(|entry| entry.label.contains(words))
            .count()
    }
}

#[test]
fn a_band_following_a_herd_it_cannot_reach_says_so_once() {
    let mut rig = rig();
    let (id, target) = (rig.herd_id(), rig.east(SEALED_NEAR));
    rig.seal_pocket(target);
    rig.hunt(&id, true);
    for _ in 0..PATIENCE {
        rig.hold_herd(&id, target);
        run_turn(&mut rig.app);
        if rig.times_said(NO_WAY_THROUGH) > 0 {
            break;
        }
    }
    for _ in 0..STUCK_TURNS {
        rig.hold_herd(&id, target);
        run_turn(&mut rig.app);
    }
    assert!(rig.walking(), "it keeps trying");
    assert_eq!(rig.times_said(NO_WAY_THROUGH), 1);
}

#[test]
fn a_source_with_no_way_there_is_given_up() {
    let mut rig = rig();
    let (id, target) = (rig.herd_id(), rig.east(FAR));
    rig.seal(target);
    rig.hold_herd(&id, target);
    rig.hunt(&id, false);
    // What the people has not seen counts as open ground.
    rig.app.world.resource_mut::<SimulationConfig>().fog_enabled = false;
    run_turn(&mut rig.app);
    let rows = &rig
        .app
        .world
        .get::<LaborAllocation>(rig.band)
        .expect("the allocation")
        .assignments;
    assert!(!rows
        .iter()
        .any(|row| matches!(&row.target, LaborTarget::Hunt { fauna_id, .. } if *fauna_id == id)));
    assert_eq!(rig.times_said(NO_WAY_THROUGH), 1);
}

#[test]
fn the_apron_is_the_hex_disc_while_no_ground_is_closed() {
    let mut app = build_test_app();
    run_turn(&mut app);
    let ground =
        TravelGrounds::in_world(&app.world).ground(FactionId(0), Traveller::WorkParty.class());
    let shape = ground.shape();
    let (width, height) = (shape.width, shape.height);
    for camp in [UVec2::new(0, 0), UVec2::new(width / 2, height / 2)] {
        for y in 0..height {
            for x in 0..width {
                let source = UVec2::new(x, y);
                for range in 0..=3 {
                    assert_eq!(
                        in_apron(&ground, camp, source, range),
                        hex_distance_wrapped(camp, source, width, shape.wrap) <= range,
                        "{camp:?} -> {source:?} at {range}"
                    );
                }
            }
        }
    }
}
