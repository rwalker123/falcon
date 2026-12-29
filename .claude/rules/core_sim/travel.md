---
paths:
  - "core_sim/src/travel/**"
  - "core_sim/src/movement_config.rs"
  - "core_sim/src/data/movement_config.json"
  - "core_sim/src/movement.rs"
  - "core_sim/tests/movers.rs"
  - "core_sim/tests/travel_grounds.rs"
  - "core_sim/tests/travel_cost.rs"
  - "core_sim/tests/movement_override_takes_effect.rs"
---

# Travel time: what a hex costs, and the one path search

Design: `docs/plan_terrain_movement.md`. Engine: `core_sim/src/travel/`. All time is whole
thousandths of an open-ground hex (`TRAVEL_UNITS_PER_HEX`); config floats are converted once, at
load, and no float reaches a search.

Everything that walks goes by it: bands, scouts, every detached party, raids, army marches and
station walks, headquarters, work parties (`work-party.md` → "The walk") and station reports
(`expeditions.md`). The wire's per-cohort `bandMoveTilesPerTurn` is that band's own pace in hexes a
turn; a client or AI estimate of distance over it is approximate (#1194).

A band following a herd it cannot reach keeps its order and is told once
(`BandTravel::told_no_way`); a unit walking to a station it cannot reach turns for home and its
people are told, and so does a headquarters. A system that writes what the grounds read takes them first with
`TravelGrounds::hold` and reads paths through `PathSource`.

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
  ends on it. What a mover does about a destination on water depends on its `Goal` (below).
- `TravelClass` comes from `Traveller::class`, from what the mover was sent to do. Both classes
  travel the `foot` mode.

## Search and walk

- **`Goal` says what counts as getting there.** `Hex` is a hex the player picked (a band's move, a
  scout's waypoint, a muster hex, a headquarters sent to a hex): known water is no way through, and an
  unseen one is walked toward and refused once the mover sees it. `Reach` is a thing (a band, army,
  party, camp, source, herd): the hex itself, or a hex beside it when the thing is on ground nobody can
  stand on, found out on the way included. `Beside` always stops one hex short.
- `find_path` ranks by time, then hexes, and each step back along the result takes the lowest
  direction among equally good predecessors, so a suffix of a path is the path from there.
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

Travel reads `Road::travel_kept`, not `Road::keeping_is_met`: the roads pass clears the turn's
bill before the movers run and stamps the next one after, so the live pair answers differently
between turns and during movement. `RoadRegistry::record_travel_keeping` writes the flag once the
labour pass has paid the bill, and it is saved, so an order's estimate and the walk read one road.

## The movers (`movement.rs`)

- `traveller_for` maps a party's mission to its `Traveller` (no mission is a band; attack is a
  fighting party; envoy and station missions envoys).
- `group_pace` is the slowest member's: an equipment item's optional `pace` (hexes a turn, no
  shipped item has one) holds for its holders. A detached party reads the gear it carries;
  resident bands, station walks and headquarters go at the traveller's own pace.
- `TravelProgress` rides `BandTravel`, `UnitMarch`, `StationWalk` and `Headquarters`. A re-aim of the same errand
  (`BandTravel::heading`) keeps it whole; a fresh order (`BandTravel::ordered`) keeps the leftover
  and forgets the closed hexes met. Arrival and cancel drop it.
- `TurnWalks` is what each mover walked this turn (start, hexes with the time each was entered,
  pace). The movement pass clears it; contact between armies, a party's sight, the visibility
  sweep and road traffic read it. It is never saved.
- A station walk steps once a turn (`StationWalk::moved_turn`), though the order of battle is
  synced on commands too.
- With no way through: a scout counts as arrived at the nearest open hex; a band stops there (one
  following a herd keeps trying, silently); any other party and an army turn home with a feed
  line; a party already homeward keeps its order and tries each turn.
- **Arrival at a thing** (`at_target`) is the same hex, or a neighbour of it when nobody can stand on
  it. Soldiers at a shelf, lake or river source act from the bank. A station or headquarters bound for
  a camp joins it from beside, and stands in the camp from then on.
- A scout following a stranger gives up when it is not in sight and there is no way to where it was
  last seen, and goes back to its own route.
- An order `known_sealed` for its people (asked with the `Goal` its walk uses) is refused at the
  command: move, scout, raid, shipment, envoy, station party, army march and attack, unit station,
  headquarters. Water nobody has seen is not sealed.
- `outpaces` compares the two sides' slowest paces unrounded.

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
| `movement.rs` | `group_pace`, `traveller_for`, `known_sealed`, `outpaces`, `TurnWalks` |

`tests/travel_cost.rs` is the ignored measurement harness (run with `--release --ignored --nocapture`).
