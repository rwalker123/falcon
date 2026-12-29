//! [`TravelGrounds`]: one [`Ground`] per people and class, rebuilt when what it was built from
//! changes. Freshness is decided by comparing the inputs themselves (terrain, the road facts as
//! that people reads them, what it has seen, the movement config), so a change made by any writer
//! is seen. Nothing here is saved.

use std::{
    collections::{BTreeMap, HashMap},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
};

use bevy::{
    ecs::{
        component::Tick,
        system::{SystemChangeTick, SystemParam},
    },
    prelude::{Entity, Local, Query, Res, Resource, UVec2, World},
};

use super::{
    ground::{Ground, MapShape, RoadFact, TileFacts},
    search::{find_path, Goal, PathOutcome},
    walk::turns_for,
    TravelClass, TRAVEL_UNITS_PER_HEX,
};
use crate::{
    components::Tile,
    diplomacy_config::DiplomacyConfigHandle,
    intensification::LadderConfigHandle,
    movement_config::{MovementConfig, MovementConfigHandle},
    orders::FactionId,
    resources::{SimulationConfig, TileRegistry},
    routes::{
        foreign_roads, road_travel_multiplier, ForeignRoads, RoadAccess, RoadRegistry, RoadRights,
        Walker,
    },
    treaties::{Treaties, NO_TREATIES},
    visibility::{VisibilityLedger, VisibilityState},
};

/// Paths remembered per ground before the memo is emptied and filled again.
const PATH_MEMO_LIMIT: usize = 4096;

type GroundKey = (FactionId, TravelClass);

/// The derived grounds, shared by every system that reads them.
#[derive(Resource, Default)]
pub struct TravelGrounds {
    cache: Mutex<Cache>,
}

#[derive(Default)]
struct Cache {
    tiles: Vec<TileFacts>,
    /// Raised each time `tiles` is replaced.
    terrain_generation: u64,
    grounds: BTreeMap<GroundKey, Entry>,
}

struct Entry {
    terrain_generation: u64,
    shape: MapShape,
    roads: Vec<RoadFact>,
    config: Arc<MovementConfig>,
    known: Option<Vec<bool>>,
    ground: Arc<Ground>,
    /// Looked up by key only, never iterated.
    paths: HashMap<(UVec2, Goal), Arc<PathOutcome>>,
}

/// Everything a ground is built from.
pub(crate) struct Sources<'a> {
    pub(crate) registry: &'a TileRegistry,
    pub(crate) tile: &'a dyn Fn(Entity) -> Option<&'a Tile>,
    pub(crate) simulation: Option<&'a SimulationConfig>,
    pub(crate) movement: &'a MovementConfigHandle,
    pub(crate) roads: Option<&'a RoadRegistry>,
    pub(crate) treaties: &'a Treaties,
    pub(crate) foreign: ForeignRoads,
    pub(crate) visibility: Option<&'a VisibilityLedger>,
}

/// A way to the grounds and the paths over them, whoever holds the world.
pub trait PathSource {
    fn ground(&mut self, faction: FactionId, class: TravelClass) -> Arc<Ground>;

    fn path(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
    ) -> Arc<PathOutcome>;
}

/// Grounds built up front, for a system that goes on to write what they were built from: every
/// answer it asks for is about the world as it stood when they were taken.
pub(crate) struct HeldTravel<'w> {
    cache: &'w TravelGrounds,
    grounds: BTreeMap<GroundKey, Arc<Ground>>,
}

impl PathSource for HeldTravel<'_> {
    fn ground(&mut self, faction: FactionId, class: TravelClass) -> Arc<Ground> {
        let held = self.grounds.get(&(faction, class));
        Arc::clone(held.expect("every ground asked for was held"))
    }

    fn path(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
    ) -> Arc<PathOutcome> {
        let ground = PathSource::ground(self, faction, class);
        self.cache.path((faction, class), &ground, from, goal)
    }
}

impl Sources<'_> {
    fn shape(&self) -> MapShape {
        MapShape {
            width: self.registry.width,
            height: self.registry.height,
            wrap: self
                .simulation
                .is_some_and(|config| config.map_topology.wrap_horizontal),
        }
    }

    fn facts(&self, entity: Entity) -> TileFacts {
        let tile = (self.tile)(entity).expect("the tile registry names live tiles");
        TileFacts {
            terrain: tile.terrain,
            tags: tile.terrain_tags,
            river_edges: tile.river_edges,
        }
    }

    fn roads_for(&self, faction: FactionId, shape: MapShape) -> Vec<RoadFact> {
        let Some(roads) = self.roads else {
            return Vec::new();
        };
        let access = RoadAccess {
            walker: Walker::new(faction, self.treaties),
            foreign: self.foreign,
        };
        roads
            .iter()
            .filter_map(|(tile, road)| {
                if tile.x >= shape.width || tile.y >= shape.height {
                    return None;
                }
                let multiplier = (road_travel_multiplier(road, &access)
                    * TRAVEL_UNITS_PER_HEX as f32)
                    .round() as u32;
                let bridges = road.is_built() && road.travel_kept;
                (bridges || multiplier != TRAVEL_UNITS_PER_HEX).then_some(RoadFact {
                    index: tile.y * shape.width + tile.x,
                    multiplier,
                    bridges,
                })
            })
            .collect()
    }

    /// What the people has seen, or `None` for everything: fog off, or nobody keeping a map.
    fn known_for(&self, faction: FactionId, shape: MapShape) -> Option<Vec<bool>> {
        if self.simulation.is_some_and(|config| !config.fog_enabled) {
            return None;
        }
        let map = self.visibility?.get_faction(faction)?;
        if (map.width, map.height) != (shape.width, shape.height) {
            return None;
        }
        Some(
            map.iter_tiles()
                .map(|(_, tile)| tile.state != VisibilityState::Unexplored)
                .collect(),
        )
    }
}

impl TravelGrounds {
    /// A reader for code that holds a `&World`: commands and the snapshot. The borrow keeps the
    /// world still, so each ground is checked once per reader.
    pub fn in_world(world: &World) -> WorldTravel<'_> {
        WorldTravel {
            world,
            held: BTreeMap::new(),
        }
    }

    /// Build the grounds `keys` names now and hand them out unchanged afterwards.
    pub(crate) fn hold(
        &self,
        keys: impl IntoIterator<Item = (FactionId, TravelClass)>,
        sources: &Sources<'_>,
    ) -> HeldTravel<'_> {
        let mut grounds = BTreeMap::new();
        for key in keys {
            grounds
                .entry(key)
                .or_insert_with(|| self.refresh(key, sources));
        }
        HeldTravel {
            cache: self,
            grounds,
        }
    }

    fn lock(&self) -> MutexGuard<'_, Cache> {
        // Every update leaves the cache whole before anything can panic.
        self.cache.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn refresh(&self, key: GroundKey, sources: &Sources<'_>) -> Arc<Ground> {
        let (faction, class) = key;
        let shape = sources.shape();
        let mut cache = self.lock();
        let entities = &sources.registry.tiles;
        let unchanged = cache.tiles.len() == entities.len()
            && entities
                .iter()
                .zip(&cache.tiles)
                .all(|(&entity, held)| sources.facts(entity) == *held);
        if !unchanged {
            cache.tiles = entities
                .iter()
                .map(|&entity| sources.facts(entity))
                .collect();
            cache.terrain_generation += 1;
        }
        let terrain_generation = cache.terrain_generation;
        let config = sources.movement.get();
        let roads = sources.roads_for(faction, shape);
        let known = sources.known_for(faction, shape);

        if let Some(entry) = cache.grounds.get_mut(&key) {
            let same_base = entry.terrain_generation == terrain_generation
                && entry.shape == shape
                && entry.roads == roads
                && Arc::ptr_eq(&entry.config, &config);
            if same_base {
                if entry.known != known {
                    entry.ground = Arc::new(entry.ground.with_known(known.clone()));
                    entry.known = known;
                    entry.paths.clear();
                }
                return Arc::clone(&entry.ground);
            }
        }
        let ground = Arc::new(Ground::build(
            shape,
            &cache.tiles,
            &roads,
            known.clone(),
            &config,
            class,
        ));
        cache.grounds.insert(
            key,
            Entry {
                terrain_generation,
                shape,
                roads,
                config,
                known,
                ground: Arc::clone(&ground),
                paths: HashMap::new(),
            },
        );
        ground
    }

    /// The path over `ground`, remembered while that ground stands.
    fn path(
        &self,
        key: GroundKey,
        ground: &Arc<Ground>,
        from: UVec2,
        goal: Goal,
    ) -> Arc<PathOutcome> {
        let current = |entry: &&mut Entry| Arc::ptr_eq(&entry.ground, ground);
        if let Some(found) = self
            .lock()
            .grounds
            .get_mut(&key)
            .filter(current)
            .and_then(|entry| entry.paths.get(&(from, goal)).cloned())
        {
            return found;
        }
        let found = Arc::new(find_path(ground, from, goal, &[]));
        if let Some(entry) = self.lock().grounds.get_mut(&key).filter(current) {
            if entry.paths.len() >= PATH_MEMO_LIMIT {
                entry.paths.clear();
            }
            entry.paths.insert((from, goal), Arc::clone(&found));
        }
        found
    }
}

/// Turns to walk a search's result, `None` when there is no way through.
fn turns_of(outcome: &PathOutcome, pace: u32, leftover: u32) -> Option<u32> {
    match outcome {
        PathOutcome::Found(path) => Some(turns_for(path.total, leftover, pace)),
        PathOutcome::NoWayThrough { .. } => None,
    }
}

/// Grounds already checked during one system run.
#[derive(Default)]
pub struct Checked {
    run: Option<Tick>,
    grounds: BTreeMap<GroundKey, Arc<Ground>>,
}

/// A system's way to the grounds. Each is checked against the world once per run of the system,
/// which holds everything it is built from read-only.
#[derive(SystemParam)]
pub struct Travel<'w, 's> {
    cache: Res<'w, TravelGrounds>,
    registry: Res<'w, TileRegistry>,
    tiles: Query<'w, 's, &'static Tile>,
    simulation: Option<Res<'w, SimulationConfig>>,
    movement: Res<'w, MovementConfigHandle>,
    ladder: Option<Res<'w, LadderConfigHandle>>,
    roads: Option<Res<'w, RoadRegistry>>,
    rights: RoadRights<'w>,
    visibility: Option<Res<'w, VisibilityLedger>>,
    tick: SystemChangeTick,
    checked: Local<'s, Checked>,
}

impl Travel<'_, '_> {
    pub fn ground(&mut self, faction: FactionId, class: TravelClass) -> Arc<Ground> {
        let run = self.tick.this_run();
        if self.checked.run != Some(run) {
            self.checked.run = Some(run);
            self.checked.grounds.clear();
        }
        let key = (faction, class);
        if let Some(ground) = self.checked.grounds.get(&key) {
            return Arc::clone(ground);
        }
        let tiles = &self.tiles;
        let tile = |entity| tiles.get(entity).ok();
        let ground = self.cache.refresh(
            key,
            &Sources {
                registry: &self.registry,
                tile: &tile,
                simulation: self.simulation.as_deref(),
                movement: &self.movement,
                roads: self.roads.as_deref(),
                treaties: self.rights.treaties(),
                foreign: self
                    .ladder
                    .as_ref()
                    .map_or(ForeignRoads::NEUTRAL, |ladder| {
                        self.rights.foreign(&ladder.get())
                    }),
                visibility: self.visibility.as_deref(),
            },
        );
        self.checked.grounds.insert(key, Arc::clone(&ground));
        ground
    }

    pub fn path(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
    ) -> Arc<PathOutcome> {
        let ground = self.ground(faction, class);
        self.cache.path((faction, class), &ground, from, goal)
    }

    /// Turns to reach `goal` at `pace`, `None` when there is no way through.
    pub fn turns(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
        pace: u32,
        leftover: u32,
    ) -> Option<u32> {
        turns_of(&self.path(faction, class, from, goal), pace, leftover)
    }
}

/// [`Travel`] for a `&World`; made by [`TravelGrounds::in_world`].
pub struct WorldTravel<'w> {
    world: &'w World,
    held: BTreeMap<GroundKey, Arc<Ground>>,
}

impl WorldTravel<'_> {
    pub fn ground(&mut self, faction: FactionId, class: TravelClass) -> Arc<Ground> {
        let key = (faction, class);
        if let Some(ground) = self.held.get(&key) {
            return Arc::clone(ground);
        }
        let world = self.world;
        let tile = |entity| world.get::<Tile>(entity);
        let ground = world.resource::<TravelGrounds>().refresh(
            key,
            &Sources {
                registry: world.resource::<TileRegistry>(),
                tile: &tile,
                simulation: world.get_resource::<SimulationConfig>(),
                movement: world.resource::<MovementConfigHandle>(),
                roads: world.get_resource::<RoadRegistry>(),
                treaties: world.get_resource::<Treaties>().unwrap_or(&NO_TREATIES),
                foreign: world.get_resource::<LadderConfigHandle>().map_or(
                    ForeignRoads::NEUTRAL,
                    |ladder| {
                        foreign_roads(world.get_resource::<DiplomacyConfigHandle>(), &ladder.get())
                    },
                ),
                visibility: world.get_resource::<VisibilityLedger>(),
            },
        );
        self.held.insert(key, Arc::clone(&ground));
        ground
    }

    pub fn path(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
    ) -> Arc<PathOutcome> {
        let ground = self.ground(faction, class);
        self.world
            .resource::<TravelGrounds>()
            .path((faction, class), &ground, from, goal)
    }

    /// Turns to reach `goal` at `pace`, `None` when there is no way through.
    pub fn turns(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
        pace: u32,
        leftover: u32,
    ) -> Option<u32> {
        turns_of(&self.path(faction, class, from, goal), pace, leftover)
    }
}

impl PathSource for Travel<'_, '_> {
    fn ground(&mut self, faction: FactionId, class: TravelClass) -> Arc<Ground> {
        Travel::ground(self, faction, class)
    }

    fn path(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
    ) -> Arc<PathOutcome> {
        Travel::path(self, faction, class, from, goal)
    }
}

impl PathSource for WorldTravel<'_> {
    fn ground(&mut self, faction: FactionId, class: TravelClass) -> Arc<Ground> {
        WorldTravel::ground(self, faction, class)
    }

    fn path(
        &mut self,
        faction: FactionId,
        class: TravelClass,
        from: UVec2,
        goal: Goal,
    ) -> Arc<PathOutcome> {
        WorldTravel::path(self, faction, class, from, goal)
    }
}
