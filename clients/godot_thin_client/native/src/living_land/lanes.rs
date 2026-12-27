//! The way home. Goods travel along the edges **between** hexes, so nobody wades through a crop, a
//! pen or a herd on the way to the camp.

use std::cmp::Ordering;
use std::collections::{BinaryHeap, HashMap};

use super::{hex_center, HEX_WIDTH};

/// A hex corner, on the half-width by half-radius lattice every corner falls on.
type Corner = (i32, i32);

/// Climbing a straight-up edge is the least readable walk, and a shore the least dry one.
const STEEP_COST: f32 = 2.2;
const SHORE_COST: f32 = 1.35;
/// Setting off from a hex's top corners means crossing it, which costs a little.
const TOP_COST: f32 = 0.4;
/// The camp's door is on its front, this far down and to the side.
const DOOR: (f32, f32) = (0.46, 0.63);
const CORNERS: usize = 6;

fn corners(col: i32, row: i32) -> [Corner; CORNERS] {
    let shift = row & 1;
    let (x, y) = (2 * col + shift, 3 * row);
    [
        (x + 1, y + 1),
        (x, y + 2),
        (x - 1, y + 1),
        (x - 1, y - 1),
        (x, y - 2),
        (x + 1, y - 1),
    ]
}

fn place(c: Corner) -> (f32, f32) {
    (c.0 as f32 * HEX_WIDTH * 0.5, c.1 as f32 * 0.5)
}

/// A smooth path with its length measured, walked by distance.
#[derive(Clone, Debug)]
pub struct Lane {
    points: Vec<(f32, f32)>,
    along: Vec<f32>,
    /// Which side of the camp it comes in on: two carriers never use one door together.
    pub from_left: bool,
}

impl Lane {
    pub fn length(&self) -> f32 {
        *self.along.last().unwrap_or(&0.0)
    }

    pub fn at(&self, distance: f32) -> (f32, f32) {
        let i = self
            .along
            .partition_point(|a| *a < distance)
            .clamp(1, self.points.len() - 1);
        let (a, b) = (self.points[i - 1], self.points[i]);
        let span = (self.along[i] - self.along[i - 1]).max(f32::EPSILON);
        let f = ((distance - self.along[i - 1]) / span).clamp(0.0, 1.0);
        (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
    }
}

#[derive(PartialEq)]
struct Open(f32, Corner);
impl Eq for Open {}
impl Ord for Open {
    fn cmp(&self, other: &Self) -> Ordering {
        other.0.total_cmp(&self.0).then(other.1.cmp(&self.1))
    }
}
impl PartialOrd for Open {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

/// The lane from a worked hex to a camp, or `None` when dry ground does not join them within `reach`
/// hexes. Both are in the same unwrapped columns; `dry` answers for any column.
pub fn lane(
    site: (i32, i32),
    camp: (i32, i32),
    reach: i32,
    dry: impl Fn(i32, i32) -> bool,
) -> Option<Lane> {
    // Which edges can be walked, and what each costs: 1 inland, more along a shore.
    let mut edges: HashMap<Corner, Vec<(Corner, bool)>> = HashMap::new();
    let mut join = |a: Corner, b: Corner| {
        let list = edges.entry(a).or_default();
        match list.iter_mut().find(|e| e.0 == b) {
            Some(e) => e.1 = true,
            None => list.push((b, false)),
        }
    };
    for row in camp.1 - reach..=camp.1 + reach {
        for col in camp.0 - reach..=camp.0 + reach {
            if !dry(col, row) {
                continue;
            }
            let c = corners(col, row);
            for i in 0..CORNERS {
                let (a, b) = (c[i], c[(i + 1) % CORNERS]);
                join(a, b);
                join(b, a);
            }
        }
    }
    let goals = &corners(camp.0, camp.1)[..3];
    let site_row = 3 * site.1;
    let mut cost: HashMap<Corner, f32> = HashMap::new();
    let mut back: HashMap<Corner, Corner> = HashMap::new();
    let mut open = BinaryHeap::new();
    for c in corners(site.0, site.1) {
        if edges.contains_key(&c) {
            let start = if c.1 < site_row { TOP_COST } else { 0.0 };
            cost.insert(c, start);
            open.push(Open(start, c));
        }
    }
    let mut end = None;
    while let Some(Open(d, c)) = open.pop() {
        if d > cost[&c] {
            continue;
        }
        if goals.contains(&c) {
            end = Some(c);
            break;
        }
        for (n, inland) in &edges[&c] {
            let steep = if n.0 == c.0 { STEEP_COST } else { 1.0 };
            let next = d + steep * if *inland { 1.0 } else { SHORE_COST };
            if cost.get(n).is_none_or(|old| next < *old) {
                cost.insert(*n, next);
                back.insert(*n, c);
                open.push(Open(next, *n));
            }
        }
    }
    let mut path = vec![place(end?)];
    let mut at = end?;
    while let Some(prev) = back.get(&at) {
        at = *prev;
        path.push(place(at));
    }
    path.reverse();
    Some(smoothed(
        path,
        hex_center(site.0, site.1),
        hex_center(camp.0, camp.1),
    ))
}

fn mix(a: (f32, f32), b: (f32, f32), f: f32) -> (f32, f32) {
    (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
}

fn smoothed(mut p: Vec<(f32, f32)>, site: (f32, f32), camp: (f32, f32)) -> Lane {
    const INTO_SITE: f32 = 0.12;
    const ROUNDS: usize = 3;
    let last = p[p.len() - 1].0 - camp.0;
    let side = if last.abs() < 0.01 {
        site.0 - camp.0
    } else {
        last
    };
    let from_left = side < 0.0;
    let door = (
        camp.0 + if from_left { -DOOR.0 } else { DOOR.0 },
        camp.1 + DOOR.1,
    );
    p.insert(0, mix(p[0], site, INTO_SITE));
    p.push(door);
    for _ in 0..ROUNDS {
        let mut q = vec![p[0]];
        for w in p.windows(2) {
            q.push(mix(w[0], w[1], 0.25));
            q.push(mix(w[0], w[1], 0.75));
        }
        q.push(p[p.len() - 1]);
        p = q;
    }
    let mut along = vec![0.0];
    for w in p.windows(2) {
        along.push(along[along.len() - 1] + (w[1].0 - w[0].0).hypot(w[1].1 - w[0].1));
    }
    Lane {
        points: p,
        along,
        from_left,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn corners_are_shared_between_neighbours() {
        for row in [4, 5] {
            let own = corners(4, row);
            for side in 0..CORNERS {
                let (c, r) = super::super::neighbour(4, row, side);
                let shared = corners(c, r).iter().filter(|k| own.contains(k)).count();
                assert_eq!(shared, 2);
            }
            let (x, y) = hex_center(4, row);
            for c in own {
                let (cx, cy) = place(c);
                assert!(((cx - x).hypot(cy - y) - 1.0).abs() < 1e-4);
            }
        }
    }

    #[test]
    fn a_lane_keeps_off_the_middle_of_every_hex_it_passes() {
        let lane = lane((10, 4), (6, 7), 7, |_, _| true).expect("dry all the way");
        let steps = 200;
        for i in 10..steps - 30 {
            let (x, y) = lane.at(lane.length() * i as f32 / steps as f32);
            for row in 0..12 {
                for col in 0..14 {
                    let (cx, cy) = hex_center(col, row);
                    assert!((cx - x).hypot(cy - y) > 0.55, "cut through {col},{row}");
                }
            }
        }
    }

    #[test]
    fn water_between_means_no_lane() {
        assert!(lane((10, 5), (5, 5), 7, |col, _| col != 7 && col != 8).is_none());
        assert!(lane((10, 5), (5, 5), 7, |_, _| true).is_some());
    }

    #[test]
    fn it_ends_at_the_door_on_the_side_it_came_from() {
        let right = lane((9, 5), (5, 5), 7, |_, _| true).unwrap();
        let left = lane((1, 5), (5, 5), 7, |_, _| true).unwrap();
        assert!(!right.from_left && left.from_left);
        let camp = hex_center(5, 5);
        assert!(right.at(right.length()).0 > camp.0);
        assert!(left.at(left.length()).0 < camp.0);
    }
}
