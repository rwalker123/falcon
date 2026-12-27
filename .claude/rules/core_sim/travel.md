---
paths:
  - "core_sim/src/travel/**"
  - "core_sim/src/movement_config.rs"
  - "core_sim/src/data/movement_config.json"
  - "core_sim/tests/travel_grounds.rs"
  - "core_sim/tests/travel_cost.rs"
  - "core_sim/tests/movement_override_takes_effect.rs"
---

# Travel time: what a hex costs, and the one path search

Design: `docs/plan_terrain_movement.md`. Engine: `core_sim/src/travel/`. All time is whole
thousandths of an open-ground hex (`TRAVEL_UNITS_PER_HEX`); config floats are converted once, at
load, and no float reaches a search.

No mover reads it yet: bands, parties, armies and station walks still step by
`systems::step_toward`, and turn estimates still divide a hex distance by
`labor_config.json` `band_move_tiles_per_turn`.

## Ground

One `Ground` per (people, `TravelClass`), flat arrays by tile index.

- Entering a hex costs the terrain's time in the mode's cost column, times the road's
  multiplier, plus the river on the side it is entered through. Cost and closure are asked of
  the hex entered, never the one left.
- `routes::road_travel_multiplier` is the road half: nothing while the keeping is unpaid, and on
  another people's built road the `road_reach_for` rule, never slower than a trail. A kept dirt
  road or better on **both** sides removes a river crossing, whoever keeps it.
- A hex the people has not seen is believed to cost `unseen_cost`, is never believed closed and
  shows no river or road. No visibility map for the people, or fog off, means everything is known.
- Water is flagged apart from closure: a path may cross it while nothing closes it, but no mover
  ends on it. A known water destination is no way through; an unseen one is walked toward and
  refused once the mover sees it.
- `TravelClass` comes from `Traveller::class`, from what the mover was sent to do. Both classes
  travel the `foot` mode.

## Search and walk

- `find_path` ranks by time, then hexes, and each step back along the result takes the lowest
  direction among equally good predecessors, so a suffix of a path is the path from there.
- `Ground::steps_between` measures both ways round a wrapping edge. `grid_utils::hex_distance_wrapped`
  alone picks the shorter column delta, which at half the width can be one hex longer than the
  other way, and an overstating estimate would lose the quickest path.
- A failed search returns the known open land hex nearest the goal and the way to it.
  `walk_one_turn` walks there and reads `Walking` until it stands on it.
- `walk_one_turn` looks at the six neighbours at the start and after every hex. A closed hex its
  people had not seen goes into `TravelProgress::met_closed` and is searched round in the same turn.
- `turns_for` is exact for a known path: the walk loses nothing to rounding.

## The cache

`TravelGrounds` is derived and unsaved. A ground is compared against its inputs (every tile's
terrain, tags and river sides; the road facts as that people reads them; what it has seen; the
movement config's `Arc`), not against change ticks, which are relative to one system's last run
and can be equal across two exclusive writes. A system reads it through the `Travel` param, which
checks each ground once per run; a `&World` holder uses `TravelGrounds::in_world`. `Travel` holds
`Tile`, `RoadRegistry` and `VisibilityLedger` read-only, so a system that writes one of them
cannot also take it.

`Road::keeping_is_met` reads the turn's stamped bill, so where a mover's system runs relative to
the keeping's billing and settlement decides what it sees of a kept road.

## Config files

`src/data/movement_config.json` (strict: every field required, unknown keys refused; env
`MOVEMENT_CONFIG_PATH`; Workbench kind `movement`). Every value is in hexes of open ground.

| Key | Meaning | Shipped |
|---|---|---|
| `pace.on_foot` / `pace.scouts` | travel time gained a turn (> 0) | 1.5 / 2.0 |
| `unseen_cost` | believed cost of a hex nobody has seen (> 0) | 1.3 |
| `river_crossing.minor` / `.major` | added on entering across that side (>= 0) | 0.25 / 1.0 |
| `modes.foot.cost_column` | the `terrain.rs` `MovementProfile` column paid | `foot` |
| `modes.foot.closed_tags` / `.closed_terrain` | `TerrainTags` / `TerrainType` names that cannot be entered | both empty |

`intensification_ladder.json` `route_payoff.travel_multiplier` (path 1.0, trail 0.85, dirt road
0.6, paved road 0.35; above 0, at most 1, never higher than the rung below) is the road half.

## Key files

| File | Holds |
|---|---|
| `travel/ground.rs` | `Ground`, the cost and closure reads |
| `travel/search.rs` | `find_path`, `flood`, `hexes_within` |
| `travel/walk.rs` | `TravelProgress`, `turns_for`, `walk_one_turn` |
| `travel/cache.rs` | `TravelGrounds`, `Travel`, `WorldTravel` |

`tests/travel_cost.rs` is the ignored measurement harness (run with `--release --ignored --nocapture`).
