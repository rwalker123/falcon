//! [`Ground`]: one people's view of the map for one travel class, as flat arrays by tile index.

use std::sync::Arc;

use bevy::prelude::UVec2;
use sim_runtime::{RiverClass, TerrainTags, TerrainType};

use super::{TravelClass, TRAVEL_UNITS_PER_HEX};
use crate::grid_utils::{hex_distance_wrapped, hex_neighbor, HEX_DIRECTION_COUNT};
use crate::movement_config::MovementConfig;
use crate::terrain::terrain_definition;

/// The map's size and topology.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MapShape {
    pub width: u32,
    pub height: u32,
    pub wrap: bool,
}

/// What a tile says about crossing it. Listed row-major.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TileFacts {
    pub terrain: TerrainType,
    pub tags: TerrainTags,
    /// `Tile::river_edges`.
    pub river_edges: u16,
}

/// What the road on a tile does for one people.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RoadFact {
    pub index: u32,
    /// Multiplier on the terrain's time, in thousandths.
    pub multiplier: u32,
    /// A kept dirt road or better: with one on both sides of a river there is no crossing to pay.
    pub bridges: bool,
}

/// No neighbour in this direction.
pub(super) const NO_HEX: u32 = u32::MAX;
/// The cheapest a hex may ever cost to enter, so that every step spends time.
const MIN_ENTRY: u32 = 1;

/// The parts of a ground that knowledge does not change.
#[derive(Debug)]
struct GroundBase {
    shape: MapShape,
    neighbors: Vec<[u32; HEX_DIRECTION_COUNT]>,
    /// Terrain time times the road's multiplier.
    entry: Vec<u32>,
    /// Crossing time on each side of a hex, before any road is considered.
    crossing: Vec<[u32; HEX_DIRECTION_COUNT]>,
    bridges: Vec<bool>,
    closed: Vec<bool>,
    water: Vec<bool>,
    unseen_cost: u32,
}

/// One people's map for one travel class.
#[derive(Debug, Clone)]
pub struct Ground {
    base: Arc<GroundBase>,
    known: Vec<bool>,
    cheapest: u32,
}

impl Ground {
    /// `tiles` is row-major and `shape`-sized; `known` `None` means the people knows everything.
    pub fn build(
        shape: MapShape,
        tiles: &[TileFacts],
        roads: &[RoadFact],
        known: Option<Vec<bool>>,
        config: &MovementConfig,
        class: TravelClass,
    ) -> Self {
        // Both classes travel on foot and are closed to the same hexes.
        let mode = match class {
            TravelClass::SmallParty | TravelClass::Everyone => &config.modes.foot,
        };
        let count = tiles.len();
        debug_assert_eq!(count, (shape.width * shape.height) as usize);
        let terrain_time = TerrainType::VALUES.map(|terrain| {
            let cost = mode.cost_column.read(&terrain_definition(terrain).movement);
            (cost * TRAVEL_UNITS_PER_HEX as f32).round() as u32
        });
        let mut entry = Vec::with_capacity(count);
        let mut crossing = Vec::with_capacity(count);
        let mut closed = Vec::with_capacity(count);
        let mut water = Vec::with_capacity(count);
        let mut neighbors = Vec::with_capacity(count);
        for (index, tile) in tiles.iter().enumerate() {
            let (x, y) = (index as u32 % shape.width, index as u32 / shape.width);
            entry.push(terrain_time[tile.terrain as usize].max(MIN_ENTRY));
            crossing.push(std::array::from_fn(|side| {
                let bits = tile.river_edges >> (side as u32 * RiverClass::BITS_PER_DIR);
                match RiverClass::from_bits(bits) {
                    RiverClass::None => 0,
                    RiverClass::Minor => config.river_crossing.minor,
                    RiverClass::Major => config.river_crossing.major,
                }
            }));
            closed.push(mode.closes(tile.terrain, tile.tags));
            water.push(tile.tags.contains(TerrainTags::WATER));
            neighbors.push(std::array::from_fn(|dir| {
                hex_neighbor(x, y, dir, shape.width, shape.height, shape.wrap)
                    .map_or(NO_HEX, |(nx, ny)| ny * shape.width + nx)
            }));
        }
        let mut bridges = vec![false; count];
        for road in roads {
            let index = road.index as usize;
            let scaled = (u64::from(entry[index]) * u64::from(road.multiplier)
                + u64::from(TRAVEL_UNITS_PER_HEX / 2))
                / u64::from(TRAVEL_UNITS_PER_HEX);
            entry[index] = (scaled as u32).max(MIN_ENTRY);
            bridges[index] = road.bridges;
        }
        let base = Arc::new(GroundBase {
            shape,
            neighbors,
            entry,
            crossing,
            bridges,
            closed,
            water,
            unseen_cost: config.unseen_cost,
        });
        Self::over(base, known)
    }

    fn over(base: Arc<GroundBase>, known: Option<Vec<bool>>) -> Self {
        let known = known.unwrap_or_else(|| vec![true; base.entry.len()]);
        debug_assert_eq!(known.len(), base.entry.len());
        let cheapest = known
            .iter()
            .enumerate()
            .filter_map(|(index, &known)| match known {
                false => Some(base.unseen_cost),
                true => (!base.closed[index]).then(|| base.entry[index]),
            })
            .min()
            .unwrap_or(MIN_ENTRY);
        Self {
            base,
            known,
            cheapest,
        }
    }

    /// The same map seen with different knowledge of it.
    pub(super) fn with_known(&self, known: Option<Vec<bool>>) -> Self {
        Self::over(Arc::clone(&self.base), known)
    }

    pub fn shape(&self) -> MapShape {
        self.base.shape
    }

    pub(super) fn len(&self) -> usize {
        self.base.entry.len()
    }

    pub(super) fn index(&self, tile: UVec2) -> usize {
        debug_assert!(tile.x < self.base.shape.width && tile.y < self.base.shape.height);
        (tile.y * self.base.shape.width + tile.x) as usize
    }

    pub(super) fn tile(&self, index: usize) -> UVec2 {
        let width = self.base.shape.width;
        UVec2::new(index as u32 % width, index as u32 / width)
    }

    pub(super) fn neighbor(&self, index: usize, dir: usize) -> Option<usize> {
        let next = self.base.neighbors[index][dir];
        (next != NO_HEX).then_some(next as usize)
    }

    /// Whether the people has seen this hex.
    pub fn is_known(&self, tile: UVec2) -> bool {
        self.known[self.index(tile)]
    }

    /// Whether the hex is closed to this class, seen or not.
    pub fn is_closed(&self, tile: UVec2) -> bool {
        self.base.closed[self.index(tile)]
    }

    pub fn is_water(&self, tile: UVec2) -> bool {
        self.base.water[self.index(tile)]
    }

    pub(super) fn closed_at(&self, index: usize) -> bool {
        self.base.closed[index]
    }

    pub(super) fn water_at(&self, index: usize) -> bool {
        self.base.water[index]
    }

    pub(super) fn known_at(&self, index: usize) -> bool {
        self.known[index]
    }

    /// The least any step can be believed to cost.
    pub(super) fn cheapest_step(&self) -> u32 {
        self.cheapest
    }

    /// The fewest steps between two hexes on an open map. Across a wrapping edge both ways round
    /// are measured, so it never overstates.
    pub(super) fn steps_between(&self, a: UVec2, b: UVec2) -> u32 {
        let MapShape { width, wrap, .. } = self.base.shape;
        let flat = |a: UVec2, b: UVec2| hex_distance_wrapped(a, b, width, false);
        let direct = flat(a, b);
        if !wrap {
            return direct;
        }
        let shift = UVec2::new(width, 0);
        direct.min(flat(a + shift, b)).min(flat(a, b + shift))
    }

    /// The side of the entered hex a step in direction `dir` comes in through.
    fn entry_side(dir: usize) -> usize {
        (dir + HEX_DIRECTION_COUNT / 2) % HEX_DIRECTION_COUNT
    }

    /// The real time to step from `from` in direction `dir` into `to`.
    pub(super) fn true_cost(&self, from: usize, dir: usize, to: usize) -> u32 {
        let base = &*self.base;
        let crossing = match base.bridges[from] && base.bridges[to] {
            true => 0,
            false => base.crossing[to][Self::entry_side(dir)],
        };
        base.entry[to].saturating_add(crossing)
    }

    /// The time the people expects that step to take.
    pub(super) fn believed_cost(&self, from: usize, dir: usize, to: usize) -> u32 {
        let base = &*self.base;
        if !self.known[to] {
            return base.unseen_cost;
        }
        let bridged = base.bridges[to] && base.bridges[from] && self.known[from];
        let crossing = match bridged {
            true => 0,
            false => base.crossing[to][Self::entry_side(dir)],
        };
        base.entry[to].saturating_add(crossing)
    }

    /// Whether the people believes this hex cannot be entered.
    pub(super) fn believed_closed(&self, index: usize) -> bool {
        self.known[index] && self.base.closed[index]
    }
}
