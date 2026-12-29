# Plan: Terrain movement — one answer to "can you cross this hex, and how long does it take"

Issue: [#660](https://github.com/rwalker123/falcon/issues/660), the design step of the terrain
movement arc [#1060](https://github.com/rwalker123/falcon/issues/1060). Status: **agreed with
Ray** (2026-12-27). **Built: §2's rule for foot with nothing closed yet, and §3–§6** (#1059, #282;
as-built facts in `.claude/rules/core_sim/travel.md`). The closed list ships empty until #1193. It answers the contract in `docs/plan_logistics.md` §3.6 → "Movement is a
prerequisite, not part of the network", which logistics lanes (#1076) wait on.

> **The design in one paragraph.** A turn is an amount of travel time, and every hex costs some of it:
> little on a plain, more in a marsh, much less on a road. Water and mountains are closed on foot, and open
> in stages: small parties first, then everyone. One search finds the quickest way over the ground a people
> knows, and everything that moves uses it. Movers search again every turn; only logistics lanes keep a path.

---

## 1. What the game did before

- **Every mover walks a straight line.** `systems::step_toward` moves up to one column and one row
  toward the target and reads no terrain. Its callers are band and party travel
  (`systems/expeditions.rs`), armies (`war.rs`, twice) and station walks (`army/station.rs`).
- **"One tile a turn" is really about 1.2 hexes.** A step of one column and one row is sometimes two
  hexes away. From one start to every tile of an 80×52 map, 22% of steps cover two hexes. Every
  "N turns" the game shows divides the hex distance by 1, so it usually overstates the trip.
- **The terrain costs exist and nothing reads them.** `terrain.rs`'s `MovementProfile` gives every
  terrain a cost for foot, pack, mechanized and naval. A plain is 1.0 on foot, woodland 1.2, marsh
  1.6, an alpine mountain 1.8.
- **The table cannot say "closed".** Deep ocean is 4.5 on foot: slow, not impossible. So whether a
  hex can be crossed has to be a separate rule.
- **Rivers were built for this.** `Tile::river_edges` records the river on each side of a hex, and
  `docs/plan_rivers.md` settled its meaning: minor and major rivers cost time to cross, a navigable
  river is water and blocks.
- **Terrain never changes during play.** Only world generation and scenario setup write it. Roads,
  knowledge and what a people has seen are the only things that can change a path.

## 2. Can you cross this hex

**One rule, one row per mode.** A mode is how something travels. Its row says which terrain is closed
and what opens it. Foot is the only row that ships in this arc.

| Mode | Closed to it | Opened by | Cost column |
|---|---|---|---|
| **foot** | every `WATER` hex (sea, lake, navigable river); `AlpineMountain`; `ActiveVolcanoSlope` | the stages below | `foot` |
| pack | as foot | as foot | `pack` |
| wheeled | as foot | a dirt road or a bridge; no lesson opens it | `mechanized` |
| river | anything but a navigable river or lake | boats | `naval` |
| sea | anything but water | boats, ships | `naval` |
| rail | any hex with no railway | a railway | its own speed |
| air | nothing | — | its own speed |

- **`RiverDelta` is land**, so a river's delta is a natural way round its mouth. Glacier is open and
  slow (1.9).
- **An opening is knowledge or a place.** Knowledge opens a terrain for one people's small parties. A
  place (a pass, a bridge) opens one hex for everyone, rivals included. The rule asks both; no caller does.
- **Wheels can leave the road.** Pulled guns cross open plains slowly; only mountains and water stop them.
- **A closed hex can still be worked, from beside it.** Alpine mountains and volcanoes hold stone, and
  lakes and rivers hold fish. A crew working one walks to the nearest open hex next to it. Without this,
  closing mountains would shut every mountain quarry.
- **Something already standing on a closed hex can leave it.** Cost and closure are asked of the hex
  being entered, never the one being left. That covers scenarios and older worlds.
- **Borders are never read here** (`docs/plan_borders.md`: a claim is not a wall).

### Closed ground opens in stages

| Stage | Who crosses | Mountains | Water |
|---|---|---|---|
| 1. A lesson (#1193) | **Small parties**: scouts, work parties, traders and porters, envoys | learned by working beside them | rafts, learned by working beside a navigable river or the coast: rivers, lakes and shallow shelf |
| 2. A place (#1197) | **Everyone on foot**, whole bands and fighting units included | a pass: a trail on that hex | a bridge, on a navigable river |
| 3. A road (#1197) | **Wheels** | a dirt road on that hex | the same bridge |

- **Who counts as a small party is what it was sent to do, not its head-count.** A band on the move, a party
  sent to fight and a unit posted to a station need the pass, however few they are. Otherwise a people could
  move every band over the mountains at stage 1, and a pass would matter only in war.
- **A runner carrying a report is a small party.** With no way home, the report waits until there is one.
- **A pass is worth holding**, because it opens the range to whoever reaches it. A range several hexes thick
  needs every hex on the way cut.
- **A pass stays open until its trail is gone**, about 44 turns after its last use (4 turns of grace, then 40
  work at 1.0 a turn). An idle trail drops to a path on the fifth turn, so the rule asks whether any wear is
  left on a hex that has been a trail, not which rung it holds now. The hex remembers that it was opened.
- **A work crew can be ordered to cut a pass.** Trails form today only from people walking. At today's rates
  (0.05 work a worker a hex, against a trail's 40) a party of ten would need about 80 crossings.
- **Herds use a pass as a band does.** They have no lessons.
- **A raft is for crossing, not for travel.** It pays the `foot` cost of water (3.5 to 4.6 a hex), so walking
  round a small lake is usually quicker. Lakes and seas open to whole bands with bigger boats (#1084).

## 3. How long a hex takes

```text
time to enter a hex = terrain cost for the mode × the road's multiplier + river crossing
```

Time is a whole number of thousandths, never a float, so a replay and a load find the same path.

| Road on the hex | Multiplier | Plain hexes a turn at pace 1.5 |
|---|---|---|
| none, or a path | 1.0 | 1.5 |
| trail | 0.85 | 1.8 |
| dirt road | 0.6 | 2.5 |
| paved road | 0.35 | 4.3 |

- **The multipliers open at each rung's existing `friction_multiplier`** (`intensification_ladder.json`),
  under their own key, `travel_multiplier`, so speed and loss can be tuned apart.
- **A built road speeds nobody up while its upkeep is unpaid** (`Road::keeping_is_met`), as with every other
  thing a road gives. Its multiplier is 1.0 until it is kept again.
- **Another people's built road gives you a share of its speed**, the share `foreign_road_share` gives for reach
  today, never less than a trail gives, or all of it with road rights (`routes::road_reach_for`). Paths and
  trails belong to nobody and speed everyone up in full.
- **Crossing a river costs 0.25 for a minor one and 1.0 for a major one.** A dirt road or better on both
  sides removes it: the road brings its ford or bridge.

### The turn is a budget

- **Each turn a mover gains its pace in travel time and spends it hex by hex.** What is left over
  carries to the next turn, so nothing is lost to rounding, and a hex that costs more than one turn
  takes several.
- **Turns to arrive is `ceil((time left on the path − leftover) / pace)`, exactly.** That one division
  replaces every "distance ÷ speed" in the game (§7).
- **A group goes at its slowest member's pace** (`movement::group_pace`).
- **The leftover is dropped on arrival or when a move is cancelled.** A new order given on the way keeps
  it, so re-aiming at a moving target never loses ground.

### Pace: 1.5 on foot, with overrides

| Mover | Opening pace | Where it is set |
|---|---|---|
| scouts | 2.0 | the job |
| everyone else on foot | 1.5 | the default |
| anyone pulling a heavy gun | 1.0 | the gear |

- **Pace and mode are two settings.** Pace is how fast a mover goes on open ground. Mode is what ground it can
  use and what that ground costs. A pulled gun is slow in both: pace 1.0, on wheels.
- **An override sits on the gear, not on the unit's name**, so any unit pulling a gun is slow. Scouts are the
  exception, because their speed comes from the job.
- **Guns slow the army they march with**, by the slowest-member rule above. Sent as their own unit, they don't.
- **Pursuit compares paces unrounded.** `movement::outpaces` rounds down to whole hexes today, which would
  make 1.5 and 1.0 equal.

#### Why 1.5

At 1.0 the change would slow the whole game down. Measured on 24,400 random trips of 3 to 30 hexes, on
12 generated Standard worlds with no roads:

| Pace on foot | Average trip against today | Median |
|---|---|---|
| 1.0 | 1.61× as long | 1.55× |
| 1.25 | 1.30× | 1.25× |
| **1.5** | **1.09×** | **1.00×** |
| 2.0 | 0.83× | 0.80× |

There is a second reason. A migrating herd moves a hex at a time whatever the ground, and a band can be
set to walk with it. At 1.5 a band manages at least a hex a turn on 82% of land; at 1.0, on 20%.

The pace replaces `labor_config.json`'s `band_move_tiles_per_turn`. It is a Workbench lever, and so are
the overrides, the road multipliers and the river costs. `mobility_config.json`'s `references.hexes_per_turn`
is pinned equal to the old pace by a test; it follows the new pace on foot.

## 4. One search

**A\* for one destination, the same search without a target (a flood) for many.** It is one function
with an optional target, in `core_sim/src/travel/`:

```rust
find_path(ground: &Ground, from, goal, closed) -> PathOutcome // found, or the nearest open hex
flood(ground: &Ground, from, limit) -> TravelField           // every hex within `limit` time
hexes_within(ground: &Ground, from, hexes) -> Vec<UVec2>     // reach: fewest hexes, time ignored

struct TravelPath { tiles: Vec<UVec2>, reached_at: Vec<u32>, total: u32 }
```

- **`Ground` is the mover's view of the map**: mode, what its people has opened, the roads, and the land
  it knows (§6). It is built per people per turn as a flat array, one for small parties and
  one for everyone else on foot.
- **The estimate is `hex_distance_wrapped` × the cheapest step on the map** (the cheapest open terrain
  times the best road that exists). It never overstates, so the path found is always the quickest, and it
  handles the wrapping edge because `hex_distance_wrapped` already does (#599).
- **Ties break by fewest hexes, then by direction**, so the same world always gives the same path.
- **"Prefer the road" stops being a rule.** Today's `routes::trace_path` follows a road only where it
  lies on a shortest line. With roads costing less, a mover detours to a road exactly when that is
  quicker.

### Who uses it

| Mover | What changes |
|---|---|
| Bands, scouts, trade parties, envoys, raids | `advance_band_movement` walks the path; the straight step is deleted |
| Armies | `advance_war` the same. **`stop_at_contact`** replays the hexes each unit walked at the time it reached them, not one hex per step, because two armies on different ground no longer move in step |
| Units walking to a station | They become ordinary movers with a hex and leftover time, and arrive when they get there. `StationPlan::walk_position` and the stored `arrives_turn` go: a walk replayed from its start would jump when a new road changed the path |
| Work parties | The walk is the path's time beyond the band's work range. **The road bonus comes off `walk_tiles`**, or a road would shorten the same walk twice |
| Road wear-in (#601) | `trace_path` becomes this search. A march wears the hexes it really walked, so no road forms across water |
| Herds (#756) | The same rule and search, limited to hexes with pasture. A herd walks round a range instead of stopping at it, its anchors are picked from land it can walk between, and the game trails follow the same path. **A herd still moves one hex a step**: its speed is tuned with its grazing, and that is not this arc's |
| Scouts (#217) | Any hex can be the target; see §6 |
| Logistics lanes (#1076) | Keep a path; see §5 |

Sight along a march (`visibility_systems.rs`) must read the hexes walked too, because a mover on a road
now passes several in one turn.

### Reach counts hexes you can walk

#601 asks whether two camps can share goods across a lake. **Only if a small party can travel between them.**
Reach keeps its numbers, but counts the fewest hexes a small party of that people could cross to get there, not
hexes in a straight line. **It ignores time**: the quickest path may go round a marsh and pass through more hexes,
and two camps three hexes apart would stop sharing. So on open ground nothing changes, and the count is the same
from either end. A range between two camps stops them sharing until their people learn to
cross it (stage 1), then sharing starts again. That holds for supply links and for the band's own work range.
Sight, contact and belief still use the straight distance. It leaves #1094's own question (how far goods land
the same turn) open.

## 5. What is kept, and when it goes stale

**Movers keep nothing. They search again every turn.** A path already under way stays the quickest one
until something changes, so searching again gives the same answer, and new roads and newly seen ground are
picked up for free. The save holds the target, the leftover time and the closed hexes the party remembers (§6).

**A logistics lane keeps its path**, because goods are strung out along it. It searches again only when:

| What changed | Test |
|---|---|
| Either end moved: a band's camp is an end, and bands move | the end's hex is not the path's |
| A road on the path fell a rung or stopped being kept, or a hex on it was cut | the hex is on the path |
| A road rose a rung or is kept again, or new ground was seen, anywhere | the change could give a quicker way: straight-line time to that hex and on to the end, at the cheapest step, is under the lane's current time |
| The people learned to cross a terrain or gained or lost road rights | every lane of that people |
| A pass or bridge opened | as for a road that rose a rung |
| A pass or bridge closed | the hex is on the path |

The third test is one comparison per lane and never misses a better route. The lane's path is saved,
because goods are part-way along it.

## 6. People path over the land they know

- **Known ground** is anything the people has seen (`VisibilityLedger::is_discovered`), with its roads.
  **Unseen ground counts as crossable at 1.3**, the average cost of land on generated worlds.
- **Nobody is told what they have not seen.** Today a move order onto unseen water is refused as water,
  which gives the map away. An order onto unseen ground is now accepted, and its turns read as *about N*.
- **Seeing more changes the path by itself**, because the next turn searches again.
- **A mover looks at the six hexes around it after every hex, not once a turn**, because it can cover several in
  a turn. If one on its path turns out to be closed, it searches again from where it stands and spends the rest
  of the turn on the new path. So it never steps onto a closed hex.
- **A party remembers the closed hexes it has met until its order ends.** Away from home it reports nothing until
  it returns, so without that it could walk back and forth in front of a wall it keeps forgetting. The list
  is the party's own, laid over its people's `Ground` for its search, and it is saved.
- **If there is no way through**, the mover goes to the known open hex nearest the target and stops. A
  scout has arrived (#217: it pulls back at the water's edge). A band stops and says so in the feed. A
  trade party, envoy or army turns home. An order to a place known to be sealed off is refused, with the
  reason.
- **Rival AIs follow the same rule**, because it lives in the sim. Nothing here reads who is playing.

## 7. What the player and the AI see

- **Choosing where to move draws the path and its turns before confirming**, with a mark where each turn
  ends. A band already walking shows the rest of its path instead of a straight line.
- **The client does not search.** A new query, `TravelQuery { band, to? }`, returns either one path or the
  field around the band: turns and direction for each hex, in a box. With the field in hand the client can
  draw the way to any hex under the pointer with no further asking. The box is limited by turns, because a
  whole 256×192 field does not fit the 64 KB message limit; farther hexes ask for one path.
- **The AI asks the same query.** Its Land specialist compares candidate places by turns in the field, one
  question per band, in place of hex distance ÷ a constant (`sim_ai/src/specialists/land.rs`).
- **Every "N turns" comes from the path**: station, attack and muster walks, an approaching army's
  arrival, food for a march, reports from a posted party, work-party walks, and raid and denial forecasts.
  The client's nearest-band hint divides by its own copy of the pace, which says 3 hexes a turn while the
  sim walks 1; that copy goes.

## 8. What it costs

Measured with a standalone copy of the search (release build, one laptop, generated worlds, water and
mountains closed). The engine's own numbers follow the table.

| Search | 80×52 | 256×192 | 256×192, 40 paved roads |
|---|---|---|---|
| Path of 3–12 hexes | 0.003 ms | 0.005 ms | 0.008 ms |
| Path of 13–40 hexes | 0.010 ms | 0.031 ms | 0.038 ms |
| Path of 41 or more hexes | — | 0.22 ms | 0.16 ms |
| Field out to 20 turns' worth of plain ground | 0.013 ms | 0.028 ms | 0.087 ms |
| The whole landmass | 0.021 ms | 0.57 ms | 0.54 ms |

**In the engine** (`core_sim/tests/travel_cost.rs`, 256×192, same closures) a path of 41 or more hexes takes
0.32 ms and the whole landmass 0.45 ms; with nothing closed they take 0.74 ms and 3.7 ms, because the whole
map is walkable. Building one people's view of the ground takes 0.64 ms.

**A very busy turn on the largest map comes to about 35 ms**, assuming 300 movers (11 ms), 500 far work
parties (4 ms), and all 500 lanes searching again at once (19 ms), which happens only when a people learns to
cross new ground. Without that last part it is about 15 ms. Queries from the client and the AI are extra. For
scale, `turn-profiling.md`'s 4.2 µs per tile, measured up to 17,000 tiles, would put a whole turn at that size
near 200 ms. **So one plain search is enough**: no region graph, no path cache for
movers, no precomputed routes.

## 9. Decisions

Settled with Ray on 2026-12-27.

### 1. Water and mountains open in stages, in this arc (#1193, #1197)

**Closing them with nothing to open them cuts most worlds apart for the whole game.** Boats are the last
logistics slice (#1084). Measured on 12 generated Standard worlds with 4 major rivals each (minor peoples not
counted):

| | Today | Water closed | Water and mountains closed |
|---|---|---|---|
| Major rivals you can walk to | 48 of 48 | 16 of 48 | 9 of 48 |
| Worlds where you can walk to none | 0 | 2 of 12 | 5 of 12 |

Mountain ranges are mostly unbroken walls: closing them alone cuts off about 3 in 10 pairs of places that
share a landmass, and leaves the player's people a quarter of the world's land in the typical
world. (The measurement closed alpine mountains only; the three or so volcano hexes a world has are not in it.)

**Decided: both stay closed, and the stages in §2 are built in this arc**, so the first way across reaches players
together with the closure. The table shows a world before any lesson is learned.

### 2. The pace on foot is 1.5, with overrides

**Decided** (§3). An ordinary trip takes about as long as it does now and roads are pure gain. The numbers are
levers, to be settled in playtest.

### 3. Sharing needs a way to travel (#601)

**Decided** (§4). Two camps share across a lake or a range only if a small party can travel between them.

## 10. For logistics: the contract, answered

| `plan_logistics.md` §3.6 asks for | Answer |
|---|---|
| One traversability rule per mode | §2: one row per mode, opened by a lesson or a place. **Porters are a small party**, so a lane crosses at stage 1 |
| One step cost per tile, mode and route rung | §3 |
| One path search for every mover | §4 |
| A path a lane can keep, and what makes it stale | §5 |
| A people paths over the terrain it believes | §6 |
| Cost at hundreds of lanes on the largest map | §8 |
| Hex distances | §4: `hex_distance_wrapped` is the estimate; #599 fixes the other sites |

**One wording clash to settle in #1076.** `plan_logistics.md` §3.7 gives a porter's speed as 1 tile a turn
"on its best rung", which would mean a road never makes a porter faster. Here a carrier's speed is its pace on
plain ground, and the road multiplies it.

## 11. Build order

| Step | Issue | What lands |
|---|---|---|
| 1 | #282 | The rule (§2) as config rows, and working a closed hex from beside it |
| 2 | #1059 | Step cost, budget and search (§3–§6); every mover and every turn estimate moves onto them; walked reach |
| 3 | #1193 | Stage 1: the lessons that let small parties across |
| 4 | #1197 | Stages 2 and 3: passes and bridges |
| 5 | #1194 | The path and its turns on the map, and the AI's use of the query (§7) |
| 6 | #601, #756, #217 | Road wear-in, herds, scouts. Can run side by side |
| any | #599 | Hex distances |

Steps 1, 2 and 3 should reach players together. The rule alone, over a straight-line step, would leave bands
stuck at the first shore, and without step 3 nothing would open again.

## 12. Coverage: every part of this design has an issue

| Section | Issue |
|---|---|
| §2 the rule, modes, working from beside | #282 (foot); #1084 (later modes) |
| §3 step cost, budget, pace, river crossing | #1059 |
| §4 the search and its movers | #1059; #601 (roads, supply links), #756 (herds) |
| §5 kept paths | #1059 (the path type); #1076 (lanes) |
| §6 known ground, pulling back | #1059; #217 (scouts) |
| §7 player and AI | #1194 |
| §8 measured in the engine | #1059 |
| §2 stage 1, lessons and rafts | #1193 |
| §2 stages 2 and 3, passes and bridges | #1197 |
| §3 pace overrides | #1059 (scouts, and the gear setting); #1084 (pulled guns, when they exist) |
| §4 sharing across closed ground | #601 |

## See also

- `docs/plan_logistics.md` §3.6 — the contract, and the lanes that read a path
- `docs/plan_rivers.md` — which rivers cost time and which block
- `docs/plan_borders.md` — why a path never reads a claim
- `.claude/rules/core_sim/routes.md` — roads, traffic and `trace_path` as built
