//! The one search over a [`Ground`]: A* to a goal, Dijkstra to everything within a time, and a
//! breadth-first count of hexes. Ties break by fewest hexes, then by direction order, so a world
//! always gives the same path. Working buffers are per thread and stamped by generation, so a
//! search allocates only its result.

use std::{
    cell::RefCell,
    cmp::Reverse,
    collections::{BinaryHeap, VecDeque},
};

use bevy::prelude::UVec2;

use super::{ground::Ground, TravelPath};
use crate::grid_utils::hex_distance_wrapped;
use crate::grid_utils::HEX_DIRECTION_COUNT;

/// Where a path should end.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Goal {
    /// On this hex.
    Hex(UVec2),
    /// On the nearest open neighbour of this hex: how a closed source is worked.
    Beside(UVec2),
    /// To a thing on this hex: [`Self::Hex`] while the people believes it can be stood on (unseen
    /// counts), [`Self::Beside`] once it is known water or closed, was met closed, or was seen to
    /// be water during this walk.
    Reach(UVec2),
}

impl Goal {
    pub fn tile(self) -> UVec2 {
        match self {
            Self::Hex(tile) | Self::Beside(tile) | Self::Reach(tile) => tile,
        }
    }
}

/// What a search found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PathOutcome {
    Found(TravelPath),
    /// No way to the goal: the known open land hex nearest it among those reachable (the start
    /// hex when there is none), and the way there.
    NoWayThrough {
        nearest_open: UVec2,
        path: TravelPath,
    },
}

/// One hex of a [`TravelField`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FieldHex {
    pub tile: UVec2,
    /// Believed time from the field's origin.
    pub time: u32,
    pub hops: u32,
    /// The direction of the last step into this hex; `None` at the origin.
    pub from_dir: Option<u8>,
}

/// Every hex within a time of an origin, in row-major order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TravelField {
    width: u32,
    pub hexes: Vec<FieldHex>,
}

impl TravelField {
    pub fn get(&self, tile: UVec2) -> Option<&FieldHex> {
        let key = |tile: UVec2| (tile.y, tile.x);
        (tile.x < self.width)
            .then(|| {
                self.hexes
                    .binary_search_by_key(&key(tile), |hex| key(hex.tile))
                    .ok()
            })
            .flatten()
            .map(|at| &self.hexes[at])
    }
}

/// The direction stamp of the origin.
const NO_DIR: u8 = u8::MAX;
/// A score is `time` above `hops`, so comparing scores compares time and then hexes.
const HOP_BITS: u32 = 32;
const ONE_HOP: u64 = 1;

fn score(time: u32, hops: u32) -> u64 {
    (u64::from(time) << HOP_BITS) | u64::from(hops)
}

fn time_of(score: u64) -> u32 {
    (score >> HOP_BITS) as u32
}

#[derive(Default)]
struct Scratch {
    generation: u32,
    seen: Vec<u32>,
    expanded: Vec<u32>,
    extra: Vec<u32>,
    best: Vec<u64>,
    dir: Vec<u8>,
    parent: Vec<u32>,
    touched: Vec<u32>,
    heap: BinaryHeap<Reverse<(u64, u64, u32)>>,
    queue: VecDeque<u32>,
}

impl Scratch {
    fn begin(&mut self, len: usize) {
        if self.seen.len() < len {
            self.seen.resize(len, 0);
            self.expanded.resize(len, 0);
            self.extra.resize(len, 0);
            self.best.resize(len, 0);
            self.dir.resize(len, NO_DIR);
            self.parent.resize(len, 0);
        }
        self.generation = self.generation.wrapping_add(1);
        if self.generation == 0 {
            self.seen.fill(0);
            self.expanded.fill(0);
            self.extra.fill(0);
            self.generation = 1;
        }
        self.heap.clear();
        self.queue.clear();
        self.touched.clear();
    }

    fn seed(&mut self, start: usize) {
        self.seen[start] = self.generation;
        self.best[start] = 0;
        self.dir[start] = NO_DIR;
        self.touched.push(start as u32);
    }

    /// Whether a step is an improvement. An equal score from a lower direction replaces the parent,
    /// which changes no score.
    fn relax(&mut self, to: usize, from: usize, dir: usize, candidate: u64) -> bool {
        let fresh = self.seen[to] != self.generation;
        if fresh || candidate < self.best[to] {
            if fresh {
                self.touched.push(to as u32);
            }
            self.seen[to] = self.generation;
            self.best[to] = candidate;
            self.dir[to] = dir as u8;
            self.parent[to] = from as u32;
            return true;
        }
        if candidate == self.best[to] && (dir as u8) < self.dir[to] && self.dir[to] != NO_DIR {
            self.dir[to] = dir as u8;
            self.parent[to] = from as u32;
        }
        false
    }

    fn path_to(&self, ground: &Ground, end: usize) -> TravelPath {
        let mut path = TravelPath {
            total: time_of(self.best[end]),
            ..TravelPath::default()
        };
        let mut at = end;
        while self.dir[at] != NO_DIR {
            path.tiles.push(ground.tile(at));
            path.reached_at.push(time_of(self.best[at]));
            at = self.parent[at] as usize;
        }
        path.tiles.reverse();
        path.reached_at.reverse();
        path
    }
}

thread_local! {
    static SCRATCH: RefCell<Scratch> = RefCell::new(Scratch::default());
}

fn with_scratch<R>(len: usize, run: impl FnOnce(&mut Scratch) -> R) -> R {
    SCRATCH.with(|scratch| {
        let scratch = &mut scratch.borrow_mut();
        scratch.begin(len);
        run(scratch)
    })
}

/// The quickest believed way from `from` to `goal`, treating `extra_closed` (hexes a party has met
/// and remembers) as closed. The start hex may itself be closed. A goal hex known to be water is
/// no way through unless the mover already stands on it.
pub fn find_path(ground: &Ground, from: UVec2, goal: Goal, extra_closed: &[UVec2]) -> PathOutcome {
    search(ground, from, goal, extra_closed, &[])
}

/// `seen_water` holds the unseen hexes at or beside the goal that the mover has since seen are
/// water.
pub(super) fn search(
    ground: &Ground,
    from: UVec2,
    goal: Goal,
    extra_closed: &[UVec2],
    seen_water: &[UVec2],
) -> PathOutcome {
    with_scratch(ground.len(), |scratch| {
        let generation = scratch.generation;
        for &tile in extra_closed {
            scratch.extra[ground.index(tile)] = generation;
        }
        let start = ground.index(from);
        let target = goal.tile();
        let target_index = ground.index(target);
        // The direction from the target to each hex that ends the search, `NO_DIR` when it is the
        // target itself.
        let mut ends = [(usize::MAX, NO_DIR); HEX_DIRECTION_COUNT];
        let water = |index: usize| {
            (ground.known_at(index) && ground.water_at(index))
                || seen_water.contains(&ground.tile(index))
        };
        let beside = match goal {
            Goal::Hex(_) => false,
            Goal::Beside(_) => true,
            Goal::Reach(_) => {
                start != target_index
                    && (water(target_index)
                        || ground.believed_closed(target_index)
                        || scratch.extra[target_index] == generation)
            }
        };
        if beside {
            for (dir, end) in ends.iter_mut().enumerate() {
                let Some(next) = ground.neighbor(target_index, dir) else {
                    continue;
                };
                let usable = if next == start {
                    // A mover already there stays; one reaching for a thing does not stop on water.
                    !(matches!(goal, Goal::Reach(_)) && ground.water_at(start))
                } else {
                    !(ground.believed_closed(next)
                        || scratch.extra[next] == generation
                        || water(next))
                };
                if usable {
                    *end = (next, dir as u8);
                }
            }
        } else if start == target_index || !water(target_index) {
            ends[0] = (target_index, NO_DIR);
        }
        let cheapest = ground.cheapest_step();
        let estimate = |index: usize| {
            let mut steps = hex_distance_wrapped(
                ground.tile(index),
                target,
                ground.shape().width,
                ground.shape().wrap,
            );
            if beside {
                steps = steps.saturating_sub(1);
            }
            score(steps.saturating_mul(cheapest), steps)
        };

        scratch.seed(start);
        scratch
            .heap
            .push(Reverse((estimate(start), 0, start as u32)));
        let mut reached: Option<(u64, u8, usize)> = None;
        let mut nearest: Option<(u32, u64, usize)> = None;
        while let Some(Reverse((rank, at_score, at))) = scratch.heap.pop() {
            // Every hex ranked level with the goal is expanded, so equal paths are all compared.
            if reached.is_some_and(|(best, ..)| rank > best) {
                break;
            }
            let at = at as usize;
            if at_score != scratch.best[at] || scratch.expanded[at] == generation {
                continue;
            }
            scratch.expanded[at] = generation;
            if let Some(&(_, dir)) = ends.iter().find(|(end, _)| *end == at) {
                if reached.is_none_or(|(best, held, _)| (at_score, dir) < (best, held)) {
                    reached = Some((at_score, dir, at));
                }
                continue;
            }
            if ground.known_at(at) && !ground.closed_at(at) && !ground.water_at(at) {
                let key = (
                    hex_distance_wrapped(
                        ground.tile(at),
                        target,
                        ground.shape().width,
                        ground.shape().wrap,
                    ),
                    at_score,
                    at,
                );
                if nearest.is_none_or(|held| key < held) {
                    nearest = Some(key);
                }
            }
            for dir in 0..HEX_DIRECTION_COUNT {
                let Some(next) = ground.neighbor(at, dir) else {
                    continue;
                };
                if ground.believed_closed(next) || scratch.extra[next] == generation {
                    continue;
                }
                let time = time_of(at_score).saturating_add(ground.believed_cost(at, dir, next));
                let candidate = score(time, at_score as u32) + ONE_HOP;
                if scratch.relax(next, at, dir, candidate) {
                    let rank = candidate.saturating_add(estimate(next));
                    scratch.heap.push(Reverse((rank, candidate, next as u32)));
                }
            }
        }
        match reached {
            Some((.., end)) => PathOutcome::Found(scratch.path_to(ground, end)),
            None => {
                let end = nearest.map_or(start, |(.., index)| index);
                PathOutcome::NoWayThrough {
                    nearest_open: ground.tile(end),
                    path: scratch.path_to(ground, end),
                }
            }
        }
    })
}

/// Every hex whose believed time from `from` is within `limit`.
pub fn flood(ground: &Ground, from: UVec2, limit: u32) -> TravelField {
    with_scratch(ground.len(), |scratch| {
        let generation = scratch.generation;
        let start = ground.index(from);
        scratch.seed(start);
        scratch.heap.push(Reverse((0, 0, start as u32)));
        while let Some(Reverse((_, at_score, at))) = scratch.heap.pop() {
            let at = at as usize;
            if at_score != scratch.best[at] || scratch.expanded[at] == generation {
                continue;
            }
            scratch.expanded[at] = generation;
            for dir in 0..HEX_DIRECTION_COUNT {
                let Some(next) = ground.neighbor(at, dir) else {
                    continue;
                };
                if ground.believed_closed(next) {
                    continue;
                }
                let time = time_of(at_score).saturating_add(ground.believed_cost(at, dir, next));
                if time > limit {
                    continue;
                }
                let candidate = score(time, at_score as u32) + ONE_HOP;
                if scratch.relax(next, at, dir, candidate) {
                    scratch
                        .heap
                        .push(Reverse((candidate, candidate, next as u32)));
                }
            }
        }
        scratch.touched.sort_unstable();
        let hexes = scratch
            .touched
            .iter()
            .map(|&index| {
                let index = index as usize;
                let dir = scratch.dir[index];
                FieldHex {
                    tile: ground.tile(index),
                    time: time_of(scratch.best[index]),
                    hops: scratch.best[index] as u32,
                    from_dir: (dir != NO_DIR).then_some(dir),
                }
            })
            .collect();
        TravelField {
            width: ground.shape().width,
            hexes,
        }
    })
}

/// Every hex reachable from `from` across at most `hexes` believed-open hexes, whatever they cost,
/// nearest first. `from` is included.
pub fn hexes_within(ground: &Ground, from: UVec2, hexes: u32) -> Vec<UVec2> {
    with_scratch(ground.len(), |scratch| {
        let start = ground.index(from);
        scratch.seed(start);
        scratch.queue.push_back(start as u32);
        let mut found = Vec::new();
        while let Some(at) = scratch.queue.pop_front() {
            let at = at as usize;
            found.push(ground.tile(at));
            let hops = scratch.best[at];
            if hops >= u64::from(hexes) {
                continue;
            }
            for dir in 0..HEX_DIRECTION_COUNT {
                let Some(next) = ground.neighbor(at, dir) else {
                    continue;
                };
                if !ground.believed_closed(next) && scratch.seen[next] != scratch.generation {
                    scratch.relax(next, at, dir, hops + ONE_HOP);
                    scratch.queue.push_back(next as u32);
                }
            }
        }
        found
    })
}
