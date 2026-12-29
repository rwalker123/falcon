use bevy::prelude::UVec2;
use sim_runtime::{RiverClass, TerrainTags, TerrainType};

use super::*;
use crate::grid_utils::{hex_distance_wrapped, hex_neighbor, HEX_DIRECTION_COUNT};
use crate::movement_config::MovementConfig;

const PACE: u32 = 1500;
const EAST: usize = 0;
const WEST: usize = 3;

/// A seeded generator, so a failure names a world that can be rebuilt.
struct Rng(u64);

impl Rng {
    fn below(&mut self, bound: u32) -> u32 {
        self.0 = self
            .0
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1);
        ((self.0 >> 33) % u64::from(bound)) as u32
    }
}

struct Map {
    shape: MapShape,
    tiles: Vec<TileFacts>,
    roads: Vec<RoadFact>,
    known: Option<Vec<bool>>,
    config: MovementConfig,
}

impl Map {
    fn plain(width: u32, height: u32, wrap: bool) -> Self {
        let plain = TileFacts {
            terrain: TerrainType::AlluvialPlain,
            tags: TerrainTags::FERTILE,
            river_edges: 0,
        };
        Self {
            shape: MapShape {
                width,
                height,
                wrap,
            },
            tiles: vec![plain; (width * height) as usize],
            roads: Vec::new(),
            known: None,
            config: MovementConfig::default(),
        }
    }

    fn index(&self, x: u32, y: u32) -> usize {
        (y * self.shape.width + x) as usize
    }

    fn set(&mut self, x: u32, y: u32, terrain: TerrainType) {
        let at = self.index(x, y);
        self.tiles[at].terrain = terrain;
        self.tiles[at].tags = crate::terrain::terrain_definition(terrain).tags;
    }

    fn close_water_and_mountains(&mut self) {
        self.config.modes.foot.closed_tags = TerrainTags::WATER;
        self.config.modes.foot.closed_terrain =
            vec![TerrainType::AlpineMountain, TerrainType::ActiveVolcanoSlope];
    }

    fn river(&mut self, x: u32, y: u32, side: usize, class: RiverClass) {
        let at = self.index(x, y);
        self.tiles[at].river_edges |= class.bits() << (side as u32 * RiverClass::BITS_PER_DIR);
    }

    fn road(&mut self, x: u32, y: u32, multiplier: u32, bridges: bool) {
        let index = self.index(x, y) as u32;
        self.roads.push(RoadFact {
            index,
            multiplier,
            bridges,
        });
    }

    fn unseen(&mut self, x: u32, y: u32) {
        let at = self.index(x, y);
        let len = self.tiles.len();
        self.known.get_or_insert_with(|| vec![true; len])[at] = false;
    }

    fn ground(&self) -> Ground {
        Ground::build(
            self.shape,
            &self.tiles,
            &self.roads,
            self.known.clone(),
            &self.config,
            TravelClass::Everyone,
        )
    }
}

fn at(x: u32, y: u32) -> UVec2 {
    UVec2::new(x, y)
}

fn found(outcome: PathOutcome) -> TravelPath {
    match outcome {
        PathOutcome::Found(path) => path,
        other => panic!("expected a path, got {other:?}"),
    }
}

fn path(ground: &Ground, from: UVec2, to: UVec2) -> TravelPath {
    found(find_path(ground, from, Goal::Hex(to), &[]))
}

#[test]
fn a_hex_costs_its_terrain_times_the_road_plus_the_river() {
    let mut map = Map::plain(6, 3, false);
    map.set(1, 1, TerrainType::MixedWoodland);
    assert_eq!(path(&map.ground(), at(0, 1), at(1, 1)).total, 1200);
    map.road(1, 1, 600, true);
    assert_eq!(path(&map.ground(), at(0, 1), at(1, 1)).total, 720);
    // The river is on the west side of the entered hex.
    map.river(1, 1, WEST, RiverClass::Minor);
    map.river(0, 1, EAST, RiverClass::Minor);
    // A road on one side only keeps the crossing.
    assert_eq!(path(&map.ground(), at(0, 1), at(1, 1)).total, 970);
    map.road(0, 1, 600, true);
    assert_eq!(path(&map.ground(), at(0, 1), at(1, 1)).total, 720);
}

#[test]
fn a_major_river_costs_more_and_a_trail_does_not_bridge_it() {
    let mut map = Map::plain(4, 1, false);
    map.river(1, 0, WEST, RiverClass::Major);
    map.road(0, 0, 850, false);
    map.road(1, 0, 850, false);
    assert_eq!(path(&map.ground(), at(0, 0), at(1, 0)).total, 1850);
}

#[test]
fn an_unseen_hex_costs_the_belief_and_shows_nothing() {
    let mut map = Map::plain(4, 1, false);
    map.set(1, 0, TerrainType::AlpineMountain);
    map.close_water_and_mountains();
    map.river(1, 0, WEST, RiverClass::Major);
    map.unseen(1, 0);
    let ground = map.ground();
    let found = path(&ground, at(0, 0), at(1, 0));
    assert_eq!(found.total, 1300);
}

/// Every hex's best `(time, hops)` from `from`, by relaxing until nothing changes.
fn brute(ground: &Ground, from: UVec2, extra: &[UVec2]) -> Vec<Option<(u32, u32)>> {
    let mut best = vec![None; ground.len()];
    best[ground.index(from)] = Some((0u32, 0u32));
    let mut changed = true;
    while changed {
        changed = false;
        for here in 0..ground.len() {
            let Some((time, hops)) = best[here] else {
                continue;
            };
            for dir in 0..HEX_DIRECTION_COUNT {
                let Some(next) = ground.neighbor(here, dir) else {
                    continue;
                };
                if ground.believed_closed(next) || extra.contains(&ground.tile(next)) {
                    continue;
                }
                let candidate = (time + ground.believed_cost(here, dir, next), hops + 1);
                if best[next].is_none_or(|held| candidate < held) {
                    best[next] = Some(candidate);
                    changed = true;
                }
            }
        }
    }
    best
}

fn random_map(rng: &mut Rng) -> Map {
    let (width, height) = (4 + rng.below(9), 3 + rng.below(8));
    let mut map = Map::plain(width, height, rng.below(2) == 0);
    map.close_water_and_mountains();
    for y in 0..height {
        for x in 0..width {
            match rng.below(12) {
                0 => map.set(x, y, TerrainType::InlandSea),
                1 => map.set(x, y, TerrainType::AlpineMountain),
                2 => map.set(x, y, TerrainType::MixedWoodland),
                3 => map.set(x, y, TerrainType::FreshwaterMarsh),
                _ => {}
            }
            match rng.below(8) {
                0 => map.road(x, y, 350, true),
                1 => map.road(x, y, 850, false),
                _ => {}
            }
            if rng.below(6) == 0 {
                let side = rng.below(HEX_DIRECTION_COUNT as u32) as usize;
                map.river(x, y, side, RiverClass::Minor);
            }
            if rng.below(7) == 0 {
                map.unseen(x, y);
            }
        }
    }
    map
}

fn random_hex(rng: &mut Rng, map: &Map) -> UVec2 {
    at(rng.below(map.shape.width), rng.below(map.shape.height))
}

#[test]
fn the_search_agrees_with_brute_force_on_random_wrapped_maps() {
    let mut rng = Rng(7);
    let mut found_paths = 0;
    for _ in 0..600 {
        let map = random_map(&mut rng);
        let ground = map.ground();
        let from = random_hex(&mut rng, &map);
        let to = random_hex(&mut rng, &map);
        let extra: Vec<UVec2> = (0..rng.below(3))
            .map(|_| random_hex(&mut rng, &map))
            .filter(|&tile| tile != from)
            .collect();
        let best = brute(&ground, from, &extra);
        let known_water = ground.is_known(to) && ground.is_water(to) && from != to;
        let expected = best[ground.index(to)].filter(|_| !known_water);
        match find_path(&ground, from, Goal::Hex(to), &extra) {
            PathOutcome::Found(path) => {
                found_paths += 1;
                let (time, hops) = expected.expect("the brute force reaches it too");
                assert_eq!((path.total, path.tiles.len() as u32), (time, hops));
                assert_canonical(&ground, from, &best, &path);
            }
            PathOutcome::NoWayThrough { nearest_open, path } => {
                assert_eq!(expected, None);
                assert_eq!(path.tiles.last().copied().unwrap_or(from), nearest_open);
                let nearest = (0..ground.len())
                    .filter(|&index| {
                        best[index].is_some()
                            && ground.known_at(index)
                            && !ground.closed_at(index)
                            && !ground.water_at(index)
                    })
                    .map(|index| {
                        hex_distance_wrapped(
                            ground.tile(index),
                            to,
                            ground.shape().width,
                            ground.shape().wrap,
                        )
                    })
                    .min();
                if let Some(nearest) = nearest {
                    assert_eq!(
                        hex_distance_wrapped(
                            nearest_open,
                            to,
                            ground.shape().width,
                            ground.shape().wrap
                        ),
                        nearest
                    );
                }
            }
        }
        let field = flood(&ground, from, 4000);
        for (index, held) in brute(&ground, from, &[]).iter().enumerate() {
            let reached = field
                .get(ground.tile(index))
                .map(|hex| (hex.time, hex.hops));
            assert_eq!(reached, held.filter(|&(time, _)| time <= 4000));
        }
    }
    assert!(found_paths > 200, "only {found_paths} paths to check");
}

/// Each step back along a path takes the lowest direction among the equally good predecessors.
fn assert_canonical(ground: &Ground, from: UVec2, best: &[Option<(u32, u32)>], path: &TravelPath) {
    let mut before = from;
    for (&tile, &reached) in path.tiles.iter().zip(&path.reached_at) {
        let index = ground.index(tile);
        let held = best[index].expect("on the path");
        assert_eq!(reached, held.0);
        let into = |from_index: usize| {
            (0..HEX_DIRECTION_COUNT).find(|&dir| ground.neighbor(from_index, dir) == Some(index))
        };
        let lowest = (0..ground.len())
            .filter_map(|prior| {
                let (time, hops) = best[prior]?;
                let dir = into(prior)?;
                let step = (time + ground.believed_cost(prior, dir, index), hops + 1);
                (step == held).then_some((dir, prior))
            })
            .min()
            .expect("a predecessor");
        assert_eq!(ground.tile(lowest.1), before);
        before = tile;
    }
}

#[test]
fn equal_times_take_the_fewest_hexes() {
    let mut map = Map::plain(5, 3, false);
    // Two half-price hexes cost what one plain hex does.
    for x in 0..5 {
        map.road(x, 0, 500, false);
    }
    let straight = path(&map.ground(), at(0, 1), at(2, 1));
    assert_eq!((straight.total, straight.tiles.len()), (2000, 2));
}

#[test]
fn a_closed_wall_is_walked_round_and_a_sealed_goal_is_no_way_through() {
    let mut map = Map::plain(9, 7, false);
    map.close_water_and_mountains();
    for y in 0..6 {
        map.set(4, y, TerrainType::AlpineMountain);
    }
    let ground = map.ground();
    let round = path(&ground, at(1, 1), at(7, 1));
    assert!(round.tiles.iter().all(|&tile| !ground.is_closed(tile)));
    assert!(round.tiles.iter().any(|tile| tile.y == 6));

    map.set(4, 6, TerrainType::AlpineMountain);
    let ground = map.ground();
    let PathOutcome::NoWayThrough { nearest_open, .. } =
        find_path(&ground, at(1, 1), Goal::Hex(at(7, 1)), &[])
    else {
        panic!("the wall seals the goal");
    };
    assert_eq!(nearest_open.x, 3);
    assert_eq!(nearest_open.y, 1);
}

#[test]
fn a_closed_source_is_reached_from_beside_it_and_a_closed_start_can_be_left() {
    let mut map = Map::plain(6, 3, false);
    map.close_water_and_mountains();
    map.set(4, 1, TerrainType::AlpineMountain);
    let ground = map.ground();
    let beside = found(find_path(&ground, at(0, 1), Goal::Beside(at(4, 1)), &[]));
    assert_eq!(beside.tiles.last(), Some(&at(3, 1)));
    assert_eq!(
        found(find_path(&ground, at(3, 1), Goal::Beside(at(4, 1)), &[])).total,
        0
    );
    assert_eq!(path(&ground, at(4, 1), at(2, 1)).total, 2000);
    assert_eq!(path(&ground, at(2, 1), at(2, 1)), TravelPath::default());
}

/// Walk until the walk says something other than walking, returning the turns taken.
fn walk_out(
    ground: &Ground,
    mut from: UVec2,
    goal: Goal,
    pace: u32,
    progress: &mut TravelProgress,
) -> (u32, UVec2, WalkOutcome) {
    for turn in 1..1000 {
        let walk = walk_one_turn(ground, from, goal, pace, progress);
        for hex in &walk.hexes {
            assert!(hex.at <= pace);
            from = hex.tile;
        }
        if walk.outcome != WalkOutcome::Walking {
            return (turn, from, walk.outcome);
        }
    }
    panic!("the walk never ended");
}

#[test]
fn leftover_time_carries_so_a_hex_dearer_than_a_turn_is_still_entered() {
    let mut map = Map::plain(3, 1, false);
    map.river(1, 0, WEST, RiverClass::Major);
    let ground = map.ground();
    let mut progress = TravelProgress::default();
    let first = walk_one_turn(&ground, at(0, 0), Goal::Hex(at(1, 0)), 700, &mut progress);
    assert!(first.hexes.is_empty());
    assert_eq!(progress.leftover, 700);
    let (turns, here, outcome) =
        walk_out(&ground, at(0, 0), Goal::Hex(at(1, 0)), 700, &mut progress);
    assert_eq!((turns, here), (2, at(1, 0)));
    assert_eq!(outcome, WalkOutcome::Arrived);
    assert_eq!(progress.leftover, 0);
}

#[test]
fn turns_for_agrees_with_walking_a_known_path() {
    assert_eq!(turns_for(0, 0, PACE), 0);
    assert_eq!(turns_for(1500, 0, PACE), 1);
    assert_eq!(turns_for(1501, 0, PACE), 2);
    assert_eq!(turns_for(400, 900, PACE), 1);

    let mut rng = Rng(11);
    let mut walked = 0;
    for _ in 0..600 {
        let mut map = random_map(&mut rng);
        map.known = None;
        let ground = map.ground();
        let from = random_hex(&mut rng, &map);
        let to = random_hex(&mut rng, &map);
        let pace = 200 + rng.below(3000);
        let leftover = rng.below(pace);
        let PathOutcome::Found(found) = find_path(&ground, from, Goal::Hex(to), &[]) else {
            continue;
        };
        if found.total == 0 {
            continue;
        }
        walked += 1;
        let mut progress = TravelProgress {
            leftover,
            ..TravelProgress::default()
        };
        let (turns, here, outcome) = walk_out(&ground, from, Goal::Hex(to), pace, &mut progress);
        assert_eq!((here, outcome), (to, WalkOutcome::Arrived));
        assert_eq!(turns, turns_for(found.total, leftover, pace));
    }
    assert!(walked > 200, "only {walked} walks to check");
}

#[test]
fn an_unseen_wall_is_met_remembered_and_walked_round_in_the_same_turn() {
    let mut map = Map::plain(9, 7, false);
    map.close_water_and_mountains();
    for y in 0..6 {
        map.set(4, y, TerrainType::AlpineMountain);
        map.unseen(4, y);
    }
    let ground = map.ground();
    assert_eq!(path(&ground, at(1, 1), at(7, 1)).tiles.len(), 6);
    let mut progress = TravelProgress::default();
    let mut here = at(1, 1);
    let walk = walk_one_turn(&ground, here, Goal::Hex(at(7, 1)), 30_000, &mut progress);
    for hex in &walk.hexes {
        assert!(!ground.is_closed(hex.tile), "stepped onto {:?}", hex.tile);
        here = hex.tile;
    }
    assert_eq!((walk.outcome, here), (WalkOutcome::Arrived, at(7, 1)));
    assert!(progress.met_closed.len() > 1);
    let order: Vec<_> = progress.met_closed.iter().map(|t| (t.y, t.x)).collect();
    assert!(order.windows(2).all(|pair| pair[0] < pair[1]));
}

#[test]
fn a_sealed_party_walks_to_the_nearest_hex_and_stops_there() {
    let mut map = Map::plain(9, 3, false);
    map.close_water_and_mountains();
    for y in 0..3 {
        map.set(5, y, TerrainType::AlpineMountain);
    }
    let ground = map.ground();
    let mut progress = TravelProgress::default();
    let (turns, here, outcome) =
        walk_out(&ground, at(0, 1), Goal::Hex(at(8, 1)), PACE, &mut progress);
    assert_eq!(here, at(4, 1));
    assert_eq!(
        outcome,
        WalkOutcome::NoWayThrough {
            nearest_open: at(4, 1)
        }
    );
    assert!(turns > 1);
    assert_eq!(progress.leftover, 0);
}

#[test]
fn nobody_ends_on_water_though_it_may_be_crossed() {
    let mut map = Map::plain(7, 1, false);
    map.set(2, 0, TerrainType::InlandSea);
    map.set(5, 0, TerrainType::InlandSea);
    let ground = map.ground();
    // Nothing is closed, so the first lake is crossed.
    assert_eq!(path(&ground, at(0, 0), at(4, 0)).tiles.len(), 4);
    let PathOutcome::NoWayThrough { nearest_open, .. } =
        find_path(&ground, at(0, 0), Goal::Hex(at(5, 0)), &[])
    else {
        panic!("a known lake is no destination");
    };
    assert_eq!(nearest_open, at(4, 0));

    map.unseen(5, 0);
    let ground = map.ground();
    assert_eq!(path(&ground, at(0, 0), at(5, 0)).tiles.len(), 5);
    let mut progress = TravelProgress::default();
    let (_, here, outcome) = walk_out(&ground, at(0, 0), Goal::Hex(at(5, 0)), PACE, &mut progress);
    assert_eq!(here, at(4, 0));
    assert!(matches!(outcome, WalkOutcome::NoWayThrough { .. }));
}

#[test]
fn reach_counts_open_hexes_and_ignores_time() {
    let mut map = Map::plain(7, 1, false);
    map.close_water_and_mountains();
    map.set(1, 0, TerrainType::FreshwaterMarsh);
    map.set(5, 0, TerrainType::InlandSea);
    let ground = map.ground();
    assert_eq!(
        hexes_within(&ground, at(3, 0), 2),
        vec![at(3, 0), at(4, 0), at(2, 0), at(1, 0)]
    );
}

#[test]
fn the_estimate_never_overstates_across_the_seam() {
    let map = Map::plain(8, 9, true);
    let ground = map.ground();
    for from in 0..ground.len() {
        let best = brute(&ground, ground.tile(from), &[]);
        for (to, held) in best.iter().enumerate() {
            let hops = held.expect("open map").1;
            assert!(
                hex_distance_wrapped(
                    ground.tile(from),
                    ground.tile(to),
                    ground.shape().width,
                    ground.shape().wrap
                ) <= hops
            );
        }
    }
    // Every step is a hex neighbour, so the maps above are the grid's own.
    assert!(hex_neighbor(0, 0, WEST, 8, 9, true).is_some());
}

#[test]
fn the_class_comes_from_what_the_mover_was_sent_to_do() {
    let config = MovementConfig::default();
    assert_eq!(Traveller::Scout.class(), TravelClass::SmallParty);
    assert_eq!(Traveller::Band.class(), TravelClass::Everyone);
    assert_eq!(Traveller::FightingParty.class(), TravelClass::Everyone);
    assert_eq!(Traveller::Scout.pace(&config), 2000);
    assert_eq!(Traveller::Band.pace(&config), 1500);
}

/// Water on the given hexes of a plain 8x3 strip, all of them unseen when `unseen`.
fn watered(water: &[UVec2], unseen: bool) -> Ground {
    let mut map = Map::plain(8, 3, false);
    for &tile in water {
        map.set(tile.x, tile.y, TerrainType::InlandSea);
        if unseen {
            map.unseen(tile.x, tile.y);
        }
    }
    map.ground()
}

#[test]
fn reaching_a_hex_that_can_be_stood_on_ends_on_it() {
    let ground = watered(&[], false);
    let reached = found(find_path(&ground, at(0, 1), Goal::Reach(at(4, 1)), &[]));
    assert_eq!(reached, path(&ground, at(0, 1), at(4, 1)));
}

#[test]
fn reaching_known_water_ends_beside_it_while_a_picked_hex_is_refused() {
    let ground = watered(&[at(4, 1)], false);
    let reached = found(find_path(&ground, at(0, 1), Goal::Reach(at(4, 1)), &[]));
    assert_eq!(reached.tiles.last(), Some(&at(3, 1)));
    assert!(matches!(
        find_path(&ground, at(0, 1), Goal::Hex(at(4, 1)), &[]),
        PathOutcome::NoWayThrough { .. }
    ));
    // A mover already on the target stays.
    let held = found(find_path(&ground, at(4, 1), Goal::Reach(at(4, 1)), &[]));
    assert_eq!(held, TravelPath::default());
}

#[test]
fn reaching_water_seen_on_the_way_ends_beside_it_in_the_turns_it_takes() {
    let ground = watered(&[at(4, 1)], true);
    // Unseen, it counts as a hex to stand on.
    let believed = found(find_path(&ground, at(0, 1), Goal::Reach(at(4, 1)), &[]));
    assert_eq!(believed.tiles.last(), Some(&at(4, 1)));
    let mut progress = TravelProgress::default();
    let walk = walk_one_turn(
        &ground,
        at(0, 1),
        Goal::Reach(at(4, 1)),
        30_000,
        &mut progress,
    );
    assert_eq!(walk.outcome, WalkOutcome::Arrived);
    assert_eq!(walk.hexes.last().map(|hex| hex.tile), Some(at(3, 1)));
}

#[test]
fn reaching_water_never_stops_on_unseen_water_beside_it() {
    let lake = [at(3, 1), at(4, 1)];
    let ground = watered(&lake, true);
    let mut progress = TravelProgress::default();
    let (_, here, outcome) = walk_out(
        &ground,
        at(0, 1),
        Goal::Reach(at(4, 1)),
        PACE,
        &mut progress,
    );
    assert_eq!(outcome, WalkOutcome::Arrived);
    assert!(!ground.is_water(here), "{here:?}");
    assert_eq!(
        hex_distance_wrapped(here, at(4, 1), ground.shape().width, ground.shape().wrap),
        1
    );
}

#[test]
fn reaching_a_closed_hex_ends_beside_it_whether_or_not_it_was_seen() {
    for unseen in [false, true] {
        let mut map = Map::plain(8, 3, false);
        map.close_water_and_mountains();
        map.set(4, 1, TerrainType::AlpineMountain);
        if unseen {
            map.unseen(4, 1);
        }
        let ground = map.ground();
        let mut progress = TravelProgress::default();
        let (_, here, outcome) = walk_out(
            &ground,
            at(0, 1),
            Goal::Reach(at(4, 1)),
            PACE,
            &mut progress,
        );
        assert_eq!(
            (here, outcome),
            (at(3, 1), WalkOutcome::Arrived),
            "{unseen}"
        );
    }
}
