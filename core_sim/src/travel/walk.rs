//! A turn as a budget of travel time: what a mover carries between turns, how many turns a path
//! takes, and the walk itself.

use bevy::prelude::UVec2;
use serde::{Deserialize, Serialize};

use super::{
    ground::Ground,
    search::{search, Goal, PathOutcome},
};
use crate::grid_utils::HEX_DIRECTION_COUNT;

/// What a mover under way carries from turn to turn.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TravelProgress {
    /// Travel time gained and not yet spent.
    pub leftover: u32,
    /// Closed hexes this party has met that its people had not seen, row-major and unique. Kept
    /// until the order ends; the owner of the order clears it.
    pub met_closed: Vec<UVec2>,
}

impl TravelProgress {
    /// Remember a closed hex. Returns whether it was new.
    fn meet(&mut self, tile: UVec2) -> bool {
        match self
            .met_closed
            .binary_search_by_key(&(tile.y, tile.x), |held| (held.y, held.x))
        {
            Ok(_) => false,
            Err(at) => {
                self.met_closed.insert(at, tile);
                true
            }
        }
    }
}

/// A hex entered during a walk.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct WalkedHex {
    pub tile: UVec2,
    /// Travel time into this turn at which it was entered, `0..=pace`.
    pub at: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WalkOutcome {
    Arrived,
    Walking,
    /// There is no way to the goal and the mover stands at the known open hex nearest it. While it
    /// is still on its way there the walk reads [`Self::Walking`].
    NoWayThrough {
        nearest_open: UVec2,
    },
}

/// One turn of walking: the hexes entered in order, and how it ended.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TurnWalk {
    pub hexes: Vec<WalkedHex>,
    pub outcome: WalkOutcome,
}

/// Turns to spend `time_left` at `pace` with `leftover` already in hand: `0` when nothing remains,
/// otherwise at least one.
pub fn turns_for(time_left: u32, leftover: u32, pace: u32) -> u32 {
    if time_left == 0 {
        return 0;
    }
    time_left
        .saturating_sub(leftover)
        .div_ceil(pace.max(1))
        .max(1)
}

/// What a mover learns by looking at the six hexes around it: closed ones it did not know of, and
/// whether an unseen hex it could stop on is water (the destination, or for a [`Goal::Reach`] a hex
/// beside it). Returns the closed hexes met and whether new water was seen.
fn look(
    ground: &Ground,
    here: UVec2,
    goal: Goal,
    progress: &mut TravelProgress,
    seen_water: &mut Vec<UVec2>,
) -> (Vec<UVec2>, bool) {
    let mut met = Vec::new();
    let mut water_found = false;
    let at = ground.index(here);
    for dir in 0..HEX_DIRECTION_COUNT {
        let Some(next) = ground.neighbor(at, dir) else {
            continue;
        };
        if ground.known_at(next) {
            continue;
        }
        let tile = ground.tile(next);
        if ground.closed_at(next) && progress.meet(tile) {
            met.push(tile);
        }
        let may_end_here = match goal {
            Goal::Hex(target) => target == tile,
            Goal::Reach(target) => target == tile || adjacent(ground, target, next),
            Goal::Beside(_) => false,
        };
        if may_end_here && ground.water_at(next) && !seen_water.contains(&tile) {
            seen_water.push(tile);
            water_found = true;
        }
    }
    (met, water_found)
}

/// Whether the hex at `index` is one of the six around `tile`.
fn adjacent(ground: &Ground, tile: UVec2, index: usize) -> bool {
    let centre = ground.index(tile);
    (0..HEX_DIRECTION_COUNT).any(|dir| ground.neighbor(centre, dir) == Some(index))
}

/// Walk one turn from `from` toward `goal` with `pace` added to what is left over. Each hex is
/// paid at its real time; the walk stops at the first it cannot pay for and keeps the rest.
/// After every hex the mover looks around and searches again if what it sees is on its way, so it
/// never enters a closed hex. Arriving (or stopping with no way through) drops the leftover.
pub fn walk_one_turn(
    ground: &Ground,
    from: UVec2,
    goal: Goal,
    pace: u32,
    progress: &mut TravelProgress,
) -> TurnWalk {
    let carried = progress.leftover;
    let budget = carried.saturating_add(pace);
    let mut spent = 0u32;
    let mut here = from;
    let mut hexes = Vec::new();
    let mut seen_water = Vec::new();
    look(ground, here, goal, progress, &mut seen_water);
    // Ends: every pass either returns, or has learnt something new (finitely many hexes), and each
    // hex entered spends time from a fixed budget.
    let outcome = 'search: loop {
        let (path, stopped_at) = match search(ground, here, goal, &progress.met_closed, &seen_water)
        {
            PathOutcome::Found(path) => (path, None),
            PathOutcome::NoWayThrough { nearest_open, path } => (path, Some(nearest_open)),
        };
        for (at, &tile) in path.tiles.iter().enumerate() {
            let index = ground.index(here);
            let next = ground.index(tile);
            let dir = (0..HEX_DIRECTION_COUNT)
                .find(|&dir| ground.neighbor(index, dir) == Some(next))
                .expect("a path steps between neighbours");
            let cost = ground.true_cost(index, dir, next);
            if cost > budget - spent {
                progress.leftover = budget - spent;
                break 'search WalkOutcome::Walking;
            }
            spent += cost;
            here = tile;
            hexes.push(WalkedHex {
                tile,
                at: spent.saturating_sub(carried).min(pace),
            });
            let (met, water_found) = look(ground, here, goal, progress, &mut seen_water);
            let ahead = &path.tiles[at + 1..];
            if water_found || met.iter().any(|closed| ahead.contains(closed)) {
                continue 'search;
            }
        }
        progress.leftover = 0;
        break match stopped_at {
            Some(nearest_open) => WalkOutcome::NoWayThrough { nearest_open },
            None => WalkOutcome::Arrived,
        };
    };
    TurnWalk { hexes, outcome }
}
