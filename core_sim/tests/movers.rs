//! **Everything that walks goes by travel time** (`.claude/rules/core_sim/travel.md`): a re-aim
//! neither costs nor gains ground, an estimate equals the turns taken, a mover sees from the hexes
//! it walked, and a mover with no way through ends its errand the way its mission says.
//!
//! Closures are switched on here; the shipped lists are empty.

use std::sync::Arc;

use bevy::prelude::*;
use core_sim::grid_utils::{hex_distance_wrapped, hex_neighbor};
use core_sim::travel::{Goal, TravelGrounds, Traveller};
use core_sim::{
    build_test_app, run_turn, split_band_from_parent, BandId, BandIdAllocator, BandTravel,
    CommandEventLog, Expedition, ExpeditionMission, ExpeditionPhase, FactionId, LaborAllocation,
    LocalStore, MovementConfigHandle, PopulationCohort, ResidentBand, Scalar, SettleConfig,
    SimulationConfig, StartingUnit, Tile, TileRegistry, VisibilityLedger,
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
/// A terrain the tests close, to seal a hex off.
const WALL: TerrainType = TerrainType::AlpineMountain;
/// Hexes a turn for the walk whose middle is only ever passed through.
const FAST_PACE: u32 = 8;
/// Hexes of that walk, long enough that its middle is out of sight of both ends.
const LONG_WALK: u32 = 24;
/// People sent off in a detached party.
const PARTY: u32 = 2;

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
