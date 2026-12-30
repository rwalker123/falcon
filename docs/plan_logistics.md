# Plan: Logistics — one network for every good that moves

Issue: [#955](https://github.com/rwalker123/falcon/issues/955). Status: **first draft for iteration**
(2026-12-17). Parents and neighbours: `docs/plan_battles.md` → Logistics (the agreed shape this
expands), `docs/plan_contact_and_logistics.md` (connections, the route ladder, cargo),
`docs/plan_labor_at_scale.md` (tribe, city and nation orders; tax in kind; aid),
`docs/plan_standing_upkeep.md` (roads and keeping).

> **One system, from the first turn to the last.** A band of thirty sharing food with the camp
> next door and an army group drawing fuel through a railhead are the same machine: holders that
> ask, a chain that decides who gets what, and goods that travel the land. What changes over the
> game is how many holders there are, what carries the goods, and how fast word travels. It is
> never a second system.

---

## 1. What logistics is (the expert's frame)

Every working logistics system, from a Neolithic porter line to a modern retailer's distribution
network, is built from the same six parts. The design below names each one in the game's terms.

| Part | What it is | Real-world examples |
|---|---|---|
| **Demand** | Who needs what, how much, by when | daily ration per soldier, a store's reorder point, a factory's bill of materials |
| **Stock** | Goods held somewhere, waiting | granary, depot, warehouse, a unit's own wagons |
| **Nodes** | Places goods are held or change hands | camps, depots, railheads, ports, distribution centres |
| **Links and carriers** | How goods move between nodes, and what moves them | porters, mules, wagons, barges, trains, trucks, ships, aircraft |
| **Information** | How demand and stock become known | runners, written requisitions, telegraph, radio, computers |
| **Control** | Who decides what goes where when there is not enough | a quartermaster, a priority system, a market |

The lessons that recur in every era, and that this design is built to reproduce:

- **Pull and push.** Goods move because someone asks (pull: requisitions, reorders) or because the
  supplier sends what it expects them to need (push: automatic daily rations, tax collected to a
  store). Real systems use both: armies push food and fuel by consumption rate and pull everything
  else by request.
- **Inventory position, not just stock.** A competent quartermaster orders against
  *on hand + on the way − already promised*. A system that only reads on hand over-orders every
  turn something is in transit (the "bullwhip").
- **Distance costs in time, carriers and loss.** The carrier eats from what it carries. A human
  porter carrying grain on foot exhausts its load in a couple of weeks of walking; this is why
  pre-modern armies foraged, why the Romans moved grain by sea (roughly 1 : 5 : 28 sea : river :
  land in cost), and why the 1944 Red Ball Express trucks burned a large share of the fuel they
  delivered.
- **The bottleneck rules.** Throughput is set by the narrowest point: a port's handling capacity
  (Antwerp in 1944), a single bridge, a change of rail gauge, a mountain pass.
- **Stocks are positioned forward of need.** Depots sit between the source and the user so a
  surge is met from nearby rather than from the far end of the line (Inca roadside storehouses,
  WWII forward supply dumps, a retailer's regional distribution centres).
- **Priority is a command decision.** When there is not enough, someone with authority decides.
  The US military's priority system combines *who the user is* (how important the force) with
  *how urgent the need is*. The Defense Production Act's rated orders let the state put its demand
  ahead of the civil economy's. Conflicts are settled by the lowest commander over both askers.
- **Information speed caps span.** A network can only respond as fast as its requests travel. The
  Inca ran a moneyless empire on roads, storehouses, relay runners and knotted-cord records.
  Telegraph and later radio let a single headquarters steer a continent.
- **Lines of communication are targets.** Cutting supply beats fighting the army: blockades,
  interdiction bombing of railways, raiding wagon trains.
- **Networks connect at interfaces.** Two systems join at a border crossing, port or market, where
  goods change hands or carriers, and where capacity, rules and delay sit (customs, gauge breaks,
  a convoy's arrival).

## 2. What the game has today (as built, 2026-12-17)

The network replaces all of these paths. Verified in code; file references are to `core_sim/src`.

| Path | What it does today | Its limits and quirks |
|---|---|---|
| **Pooling** `supply.rs` `balance_supply_networks` | same-people bands within reach (3, 4 with messengers, 5 in a tribe; a road holds it open to 6/10/16) equalise every commodity **per capita** | instant, costs no carriers or walking, only 5% friction; caps are per commodity per node (50), not by mass; equipment never pools; the same link test defines city wards |
| **Trade** `dealings.rs`, `ExpeditionMission::Trade` | a party walks cargo (food, fodder, materials) to another band; offers, proposals, counters, treaties | items cannot be cargo; no prices (worth feeds goodwill only); terrain- and road-blind movement at 1 tile a turn |
| **Work-party haul** `work_party.rs` | past the apron (2), one hunter walks each full pack home | its pack is the worker's carrier lift (`carry::worker_lift`: the porter 12, a held sled's graded `hunt_carry`, 40 plain; on `carry.rs` since L0); the gather pack stays a hold; stone weighs its `materials.json` 3.0 everywhere |
| **Party packs and kit** `issue_party_kit`, `PartyProvisions` | a party leaves with kit and food from its band | no resupply |
| **Army supply** `army/march.rs` `unit_supply` | a unit lives on the food it carried; starving units desert 25% a turn | the declared seam for #955; `army/requested.rs` computes Requested/Has/Short but nothing ever moves gear to a unit |
| **Split dowry, long-move shed** `fission.rs`, `plan_long_move_shed` | a splinter takes its share; a long move sheds what it cannot carry, **destroying** it | no storage to leave it in |
| **Keep-on-hand** `keep_on_hand.rs`, `food_orders.rs` | a chief's stock target, filled by his own band's labour | a production quota, not a request anyone else answers |
| **Fixed stores** `fixed_store.rs` | pit 400, granary 2000, **food only**, one owner band, usable within reach 3 | not a network node; no goods or equipment storage |
| **Crafting and builds** `crafting.rs`, `tile_improvement.rs` | draw inputs from the band's own store; scarcity split by priority (`settle_scarce_store`) | no way to ask for inputs from elsewhere |
| **Carry** `carry.rs` | one capacity model: 12 per person (the `porter` row), 40 per worker holding a sled (the `sled` row), travois ×1.5 on held sleds and baskets (never the porter), load = food + 0.5 fodder + items + materials | the raid pack and work-party packs are on this model (L0): one weight table (`materials.json`), one carrier table |
| **Roads** `routes.rs` | per-tile rungs path/trail/dirt/paved; widen pooling reach and cut friction | **no capacity; no movement speed**; one keeper band; no depot |
| **Movement** `travel::walk_one_turn` | 1.5 plain hexes a turn on foot, 2 for scouts, by terrain and road | crosses water until #1193; the `pack`, `mechanized` and `naval` costs have no readers |
| **Messengers** `messengers.rs` | scout reports return at walking pace | commands and requests act instantly anywhere |
| **Command** `leadership.rs`, `tribe_levy.rs`, `army/` | chief → tribe → city; `LeaderReach` degrades orders past reach; army orders inherit from the nearest unit above | nation, tax, aid, postures and officials are design only |

What this tells the design: **the pieces exist but none of them is a network.** Pooling is the
largest flow in the game and it ignores carriers and time. No holder can ask another holder for
anything. Roads hold links open but carry no traffic. Storage is food-only and private.

## 3. The model

Five objects and one turn pass. Everything in sections 4–9 is these five objects at a larger size.

### 3.1 Holders (the nodes)

**A holder is anything that holds stock and can ask for or give goods.** Today: a band's camp, a
fixed store (pit, granary), an army unit, a party in the field. Later: a ward, a city store, a
warehouse, a depot, a dump, a railhead, a port, a foreign market.

Every holder has:

- **Stock**, in the classes of §3.3, in the existing `LocalStore` and `BandEquipment` shapes.
- **Capacity** per class (a granary holds dry food; a warehouse holds goods; a camp holds what its
  people carry and what its stores hold).
- **A place** on the map: the tile it stands on. A unit's place moves with it.
- **A supplier**: the holder above it in the command chain (§3.4).
- **Who runs it**: its leader (a band's chief, a unit's commander, a store's owning government),
  or, with no leader anywhere above it, the player directly (§3.4).
- **A goal** per class, **only when it has a leader**: what the leader works toward (a band
  chief's order keep target, a unit's Requested, a store's fill level). A band the player runs
  directly has no goals and cannot set one; it shows stock against its forecast, and kit against
  the hands that carry it. **A goal does not trigger an ask** (§3.2); it is what the leader's own
  work aims at and the line routine asks are given from.
  - **A band chief's goal is his band order's keep target** (#860): food and fodder in turns of
    use, a material in units, stepped by the order's own step. It is set on the band's **Stores**
    tab by dragging the goal line (§9), not on the Work tab; Work keeps the order's crews and
    priority and names the goal it is filling to ("Refilling · back to 10 turns").
  - **Kit has a goal too.** Its floor is the hands that carry it; the goal starts at those hands
    plus the wear expected while the bench makes a replacement
    (`logistics.kit_wear_per_turn` × `logistics.bench_lead_turns`, rounded up), and may be dragged
    below the hands if the leader accepts some workers going without. Below the goal is the
    bench's work (L5, §6.2), never an ask; an ask comes only when hands go without.
- **A forecast** per class: its stock and net flow (made minus used) projected over its
  look-ahead, read as "food runs out in 3 turns, short 12". The player always sees the true
  forecast; a leader acts on as far ahead as its expertise sees (§3.9).

**Decision: a holder's catchment is local.** Inside a holder's catchment (a camp's apron and reach,
a city's wards) goods are distributed the same turn by the holder's own hands, as a band feeds
itself today. The network only sees the holder, never the households inside it. **This is the
scaling rule.** The number of holders grows with settlements, stores and units, not with
population: a nation of a million people is a few hundred holders.

### 3.2 Requests and offers (demand)

**Decision (#1091): a holder asks only when it can't keep up.** Its leader projects stock and net
flow over the look-ahead its expertise allows. It asks only if that path runs out before help
could arrive, and only for the part its own flow can't cover:
`want = shortfall over the look-ahead − on the way + already promised away`. Below its goal with a
positive flow it does not ask: it is catching up on its own. Equipment is the same, with crafting
as the flow. Counting what is on the way is what stops a holder asking again for goods already
walking to it. A holder whose purpose is holding (a store, a depot) has no flow of its own, so it
asks at routine urgency to reach its goal.

**Every ask carries an urgency**, from the asker's forecast:

| Urgency | Means |
|---|---|
| **Going hungry** | runs out of food within `logistics.starving_turns` (the survival floor, §3.5) |
| **Slipping** | runs out within the look-ahead |
| **Routine** | a store or depot filling to its goal; a standing request |

**Decision (#1091): what a holder gives depends on the urgency of the ask.** A giver holds back a
different amount per urgency, counting its own flow over its look-ahead:

- **To a holder going hungry**: everything above a small safety buffer (`logistics.safety_buffer`).
- **To one slipping, or routine**: whatever is above its own goal plus its own decline over the
  look-ahead. A holder with no goal (a band the player runs) holds back its safety buffer for food
  and materials instead.
- **Kit in workers' hands is never given**, at any urgency: a giver keeps the larger of its kit
  goal and its hands.

So a band with 15 food, +4 a turn and a goal of 20 feeds a neighbour at 0 food eating 6 a turn:
6, then 6 again from 13, and so on, until the next gift would cross its safety buffer. Its
shrinking stock is the signal that the arrangement can't last, and its chief says so as advice.

Requests are generated, never typed in one by one:

| Source of demand | Becomes |
|---|---|
| People eating | food and fodder forecasts, in turns of use |
| A chief's keep-on-hand order | the goal (stone, wood, food, fodder today), set from the Stores tab |
| A unit's Requested equipment and turns of food | the unit's goals (`army/requested.rs` already computes them) |
| A bench order or a build's material pile | an input request at the holder doing the work |
| Workers going without the gear their job needs (today's craft-suggestion shortfall lines: pools, site crews, take rows, builds) | the holder's equipment request, **people going without** counted per line (§3.5); what no stock fills becomes a make order (§6.2) |
| A store or depot the player places | its goal ("keep 2,000 grain here") |
| Tax in kind and aid (#853) | the nation's own requests (aid, national works, a step toward its reserve), allowed to reach a member as deep as a going-hungry ask would, under the ceiling (§6.8) |
| A trade agreement | a standing request at the interface holder (§7) |
| Replacements (#957) | a personnel request (§6.5) |

**An offer is what a holder can give at routine urgency.** A work party's take, a harvest, a
workshop's output and a city's grain beyond its reserve are all offers. **Push is an offer with a
named destination**: a holder can be told "send your surplus to the granary", which is how tax,
harvest collection and a factory's output reach a store without anyone asking.

### 3.3 Supply classes

Goods group into classes because each class is asked for, carried and stored differently. The
classes are config, so later eras add rows rather than code.

| Class | Today it holds | Stored in | Example later rows |
|---|---|---|---|
| **Food** | provisions by `FoodMix` class (flesh, fresh plant, dry) | larder, pit, granary, silo | rations, canned food |
| **Fodder** | fodder | camp, pen | hay, feed grain |
| **Materials** | stone, wood, hide, bone, fibre, … with their quality bands | camp, storehouse, warehouse | ore, coal, steel, cement |
| **Equipment** | weapons, tools, kits (`BandEquipment`) | camp, armoury | vehicles, spare parts |
| **Fuel** | — | — | firewood for heat, charcoal, coal, oil |
| **Ammunition** | — (arrows after #501) | — | shells, cartridges |
| **People** | levy, recruits, replacements | — | conscripts, labour drafts |

**Decision: classes are for priority and storage, not for separate machinery.** One request type,
one allocation pass, one carrier model handle all of them. A class only changes which stores can
hold it, how heavy it is (`materials.json` weights become the single weight table), and how it
spoils on the way.

### 3.4 The chain (who asks whom: the control graph)

**Every holder has one supplier: the holder above it in the chain of command.** A band's supplier
is its tribe, the tribe's is its city, the city's is the nation. A unit's supplier is the unit
above it, up to its guard or army, whose supplier is the government that raised it. A store
belongs to the government that built it.

**The chain decides who gives; the land decides how it travels.** Goods never pass through the
headquarters on their way. When the tribe settles that band A's spare grain goes to band B, the
grain walks from A to B by the best route. The chain is only where the decision is made.

**Decision: a request goes up the chain until it is filled.** Each level first looks inside its
own branch (its own stock, then its members' offers, closest first), and passes what is still
short to the level above. Requests are summed at each level, so the nation sees "the northern
tribes are short 400 grain", not 40 separate asks.

**Decision (#1092): you command what you run; you ask the leaders you don't.** Asks and offers
are how leaders deal with each other. They are not a chore for the player:

- **A holder with no leader anywhere above it is the player's** (on turn 1, every band: no band
  starts with a chief). It has no asks and no offers. The player sees every band's forecast and
  moves goods directly, **taking** from one band they run and **giving** to another (push/take).
  There is no separate Auto: the player balances as they see fit.
- **A holder with a leader is asked, never taken from.** The player requests from it like any
  other leader, and its leader answers by the giving rule (§3.2), most urgent first; a partial
  answer is normal. The player is one leader among equals here; a "give it anyway" override is a
  priority lever (L14, #1099).
- **A leader who needs something from a holder the player runs asks the player.** The ask sits in
  the turn orb, re-sized from the leader's forecast each turn, until answered or no longer needed.
  The answers: **Give** (all or part); **Not now**, so it does not ask the player again for
  `logistics.not_now_turns` (the proposals' pattern, `defer_proposal`), broken early if its
  urgency worsens (slipping to going hungry); and **ignoring it**, a no for this turn only. A no
  sends the leader to its next possible giver first. A human people's leaderless bands give nothing away unless the player says
  so; an AI people's leaderless bands answer leaders' asks by themselves.
- **A chiefless band inside a tribe is the tribe chief's**, and he runs it less well: span and
  reach (§3.9) model it.

The AI's people plays the player's part for its own bands the same way. All of this replaces
per-capita pooling, and it lands the same turn between holders within each other's reach (§3.6).

### 3.5 Priority (control: who gets served first)

When there is not enough, the network needs a rule. **Decision: priority is set by command and
broken by need and distance**, in this order:

**Every request carries the same tags**, which is what the order below reads: who asked (band,
unit, store, nation, interface), its class (§3.3), **what it is for** (survival, work gear, army
gear, build, reserve, trade, …), **how many people go without** it, its turns until it runs out,
and the travel turns to each source. *People going without* is the one measure of need that
compares across purposes: a worker without a hoe, a soldier without a spear and each person
without grain count as one. A request that leaves no one without (a store topping up its *keep at
least*) counts zero and is ordered by urgency and closeness.

1. **Survival first, always.** Food for a holder that would starve within
   `logistics.starving_turns` is served before anything else. No store is ever filled while its
   own people go hungry. This is a floor, not a setting. **It is measured at the ration the holder
   chose** (§6.7), so a city on Short rations is not "starving" and the floor never overrides the
   player's ration.
2. **The asker's priority**, one of *Critical, High, Normal, Low* (*the words and the posture
   defaults below are recommended; open in #1093, a player lever for L14*). Until it lands, every
   asker is Normal and urgency decides. It is set by the commander of
   the asker, inherited the way unit orders are: the nearest level above that has set one. A unit's
   default comes from its posture (Attacking and Regrouping above Holding above Resting); a
   band's from the existing `SourcePriority`; a store's from its owner. **Beneath all of them, the
   footing (below) gives each purpose its default tier.**
3. **People going without**: most first. This is today's craft-suggestion score (*workers going
   without*, `craft_suggestions.rs`), widened to every purpose.
4. **Urgency** (§3.2): going hungry, then slipping, then routine; within one, fewest turns until
   it runs out goes first.
5. **Closeness**: a request is filled from the closest source first (the existing staffing rule,
   *closest site filled first*), measured in travel turns, not tiles.

**Decision: the ladder is fixed; what grows is the vocabulary it reads.** A people's priorities
change over the game by adding **purposes** and **footings**, both config rows, never by reordering
the ladder. That keeps every outcome explainable in one line ("High · war footing · 12 soldiers
without spears"), for the player and for whoever debugs it.

**Footings** set the default tier per purpose for a whole branch of the chain. In peace, work gear
is High and army gear Normal. On war footing, army gear rises and work gear falls, so the network
and every bench (§6.2) serve the army first without anyone re-ranking a request by hand. A footing
is set by command and inherited down like every other order; the player and the AI use the same
lever (the AI orchestrator's war stance is its trigger). Later footings (famine relief, siege,
rebuilding) are new rows. **Which footings exist, who switches them, what switching costs, and how
posture and `SourcePriority` combine with the footing's default are open in #1104.**

**Who decides is the lowest commander over both askers.** Two bands of one tribe competing for
the same grain are settled by the tribe's priorities; a band against a unit of the national army
is settled by the nation's. The player sets priorities at the highest level they command and they
flow down as defaults, pinned where set lower, with every number saying where it came from
("High · set by the Nation"), exactly as the levy and guard settings work (`docs/plan_battles.md`
→ "Governments raise soldiers").

**Decision: the player's strategic levers are the footing and a priority order per class at each
level they command**, Auto by default. Auto is the defaults above. The footing moves everything
at once (the people goes to war); the priority order backs one asker over another inside it. Setting it is the WWII choice between
Patton and Montgomery: the theatre had fuel for one thrust, and the commander decided which. The
AI uses the same lever.

**Reserves.** A holder can be marked a reserve: it fills like any other, but it only releases on
its commander's order or for the survival floor. A people's bad-year grain, a strategic petroleum
reserve and a theatre's ammunition reserve are the same thing.

### 3.6 Lanes and carriers (how goods travel: the transport graph)

**Decision: inside reach, goods land the same turn; beyond it they travel in a lane.**

- **Local delivery.** Between holders within each other's reach (the existing
  `reach_tiles` 3/4/5, and what a road holds open; a tribe's own store serves its members at the tribe's
  5 (`reach_tiles_in_tribe`); *the distance is recommended, open in #1094*),
  goods land the turn they are allocated. This is
  today's pooling distance, so a band on turn 1 behaves as it does now. **It is no longer free**: it
  is carried by the sender's carriers (§3.7), so a band of 5 cannot send 500 grain in a turn.
- **A lane** is a standing flow from one holder to another along a fixed path of tiles. It is a
  pipeline with one bucket per turn of travel: each turn every bucket moves one step and the last
  one lands. Many allocations between the same two holders share one lane, so a nation's grain
  flow is a few hundred lanes, not thousands of parties. A lane dissolves when nothing has moved
  on it for `logistics.lane_idle_turns`.
- **The path is the cheapest in travel time**, over the terrain's `MovementProfile` for the
  carrier's mode and the route rungs under it. This is the first reader of `MovementProfile`, and
  the point where a road starts to make travel faster, not only to hold a link open.
- **Each route rung has a capacity per turn** (load units through a tile). A trail carries a
  porter line; a paved road carries carts; a railway carries trains. Where many lanes share a
  tile, the tile's capacity is shared by priority. **The bottleneck rules.**
- **In transit, goods age.** Food rots on the way by the existing `spoilage::rots_in_transit`
  rule, so fresh meat cannot cross a continent on foot and dried grain can.

#### Movement is a prerequisite, not part of the network

Every mover on foot pays each hex its travel time and takes the quickest way its people knows
(`core_sim/src/travel/`, #1059). Bands and parties still cross ocean, slowly, until the closed list is
switched on (#1193), and a supply link's road work wears in across a lake (#601, through
`routes::trace_path`). `terrain.rs`'s `pack`, `mechanized` and `naval` costs have no readers.

**Decision: terrain movement is its own work, the terrain movement arc (#1060), and logistics is
one of its consumers.** Every mover uses it: band moves, scouts, trade and work parties, armies, road
wear-in and lanes. #601 already refuses to fix roads on their own so that the code has one answer
to "can you cross this hex, and how long does it take"; logistics building its own pathing for
lanes would be a third answer. The order, on the existing issues:

1. **#660** is the design step: `docs/plan_terrain_movement.md`, which answers the contract below line
   by line.
2. **#282** (movement through impassable terrain) owns the traversability rule; **#1059** builds
   the step cost and the one path search; then **#601** (road wear-in), **#756** (herds and game
   trails) and **#217** (scout pull-back) move onto them.
3. **#599** (board distances in non-hex metrics): distances are hex distances everywhere, which
   matters because local reach and lane lengths are measured with them.

**What logistics needs from movement (the contract):**

- **One traversability rule per mode** (foot, pack, wheeled, river, sea, later rail and air): can a
  tile be crossed. Mountains start closed to foot and a later knowledge may open them.
- **One step cost per tile, mode and route rung**, in travel time, from the tile's
  `MovementProfile` and the rung under it. This is where a road first makes travel faster.
- **One path search**, used by band moves, parties, road wear-in and lanes alike.
- **Lanes cache their path** and replan only when something could change it
  (`docs/plan_terrain_movement.md` §5 lists what), so the logistics pass stays flat in cost as the
  network grows.
- **A people paths over the terrain it believes**, and replans when it reveals more
  (`docs/plan_terrain_movement.md` §6).

**What waits on it.** L0 and L1 move goods only inside reach, the same turn, and need no path, so
they start alongside the movement work. **L2 (lanes) depends on it**: a lane's travel time and its
tiles come from the path, and without terrain cost a lane would cross water and charge a mountain
the same as a plain, which defeats route speed and bottlenecks (§3.6).

### 3.7 Carriers (what moves the goods)

**Decision: lift is a stock a holder has, like any other good.** A carrier type is a config row:

| Carrier | Mode | Lift (load units) | Speed (tiles a turn on its best rung) | Eats | Needs |
|---|---|---|---|---|---|
| porter | foot | `carry.carriers` porter `lift_per_worker` (12), no travois lift | 1 | food | a worker on the Haul job |
| sled | foot | the held sled's graded `hunt_carry` (40 plain; poor 30 .. excellent 46; the `sled` row has no `lift_per_worker`), ×travois | 1 | food | a worker holding an intact `sled` item (`needs_item`, checked against the equipment roster at boot) |
| pack animal | foot | config | config | fodder | a domesticated pack species |
| cart, wagon | wheeled | config | config | fodder | wheel + dirt road |
| boat, barge | river, coast | config | config | food (crew) | boat-building; a landing at each end |
| ship | sea | config | config | food or fuel | a harbour |
| train | rail | config | config | fuel | railway |
| truck | road | config | config | fuel | paved road |
| aircraft | air | config | config | fuel | airfield |

- **Lift is spent per turn of travel.** A lane bucket ties up its carriers until it lands and the
  carriers walk home (the return trip is half the cost, as the work-party walk already prices it).
  So a far lane costs many carrier-turns: that is distance costing carriers.
- **Carriers eat on the way**, from what they carry if they must. A porter line too long for its
  load delivers nothing, which is the pre-modern range limit appearing by itself.
- **Porters are people.** The Haul job is a staffing row like any other, so moving goods competes
  with working, through the existing deal. Pack animals come from the herds; vehicles are equipment
  built at a bench and kept like any item.
- **This is the one carry system** (`carry.rs`). The raid pack and the work-party packs move onto
  it, and `materials.json` weights become the one weight table.

### 3.8 Information (how far and how fast word travels)

**Decision: a request reaches its supplier at the speed of word, and stock is known as last
reported.**

- Within `comm_range_tiles` a holder's state is known live, as today.
- Beyond it, a request (and a report of stock) takes the walking turns a messenger needs
  (`station_report_delay` already computes it). A far holder is supplied from what its supplier
  last heard. It is the same delay #1051 gives recon reports.
- **Information media are config rows**: runner, mounted courier, relay posts, signal fire,
  telegraph, radio, network. Each sets a speed or a range, unlocked by knowledge, so a later
  people's chain reacts in a turn across a continent.
- **Leader reach caps the chain** (the existing `LeaderReach`, `orders_carried_out`). A supplier
  over its reach allocates worse: requests are answered late and some goods go missing on the way,
  the same "carried out worse, never refused" shape the plan already uses for tax and aid. The
  books cap already in code (`writing.rs` miscount when books are over room) is this rule for food,
  and it widens to every class.

### 3.9 Expertise: who runs the network, and how well

Two armies with the same roads and wagons are not equally supplied: one has a quartermaster who
orders ahead, finds return loads and keeps the books, the other does not. **Decision: every level
of the chain runs the network with an expertise, and everything that makes a people better or
worse at logistics changes that one expertise.**

**One seam.** The pass reads a level's expertise through one function,
`logistics_expertise(level) → Expertise`, as everything asks "is this unit supplied" through
`unit_supply`. Leaders (#956), leader traits (#905), officials (#856), knowledge and practice all
feed it; nothing else in the pass reads them. Before any of them ships, every level returns the
**neutral expertise**, which is exactly the behaviour of §3.1–§3.8, so L1 needs none of them.

**What expertise changes.** Each effect is a bounded multiplier on a stated network value (the
battles rule: stated values stay stated, situations multiply), with every bound a Workbench lever:

| Effect | What a good logistician does | What a poor one does | Where the pass reads it |
|---|---|---|---|
| **Span** | runs more holders and more load well | is over reach sooner | the reach in §3.8 |
| **Foresight** | asks ahead: goal includes the need over the lane's travel time | asks only when short, so goods arrive late (the bullwhip) | step 1, the inventory position |
| **Loss** | little goes missing on the way or in the books | more is miscounted, spoiled or stolen | step 5, and the books cap |
| **Lift use** | finds return loads and full carriers, so fewer carriers move the same goods | carriers walk back empty and half full | step 4, lift spent per load |
| **Reaction** | acts on a report the turn it arrives | adds turns of staff delay | step 2, on top of word delay |

**Where expertise comes from**, stacked in this order:

1. **The people's knowledge** sets what is possible and raises every level at once: the books
   and writing for span, loss and foresight, messengers and relay posts for word, travois and pack
   animals for lift (§3.10). Knowledge is learned by practice, as every rung is: a people that
   moves goods learns to move them better.
2. **The staff** sets how much the level can handle: officials paid from the stores stretch span
   (#856); traders are full-time carriers (§6.6).
3. **The leader running the level** sets how well it is done: a leader's **Logistics** statistic
   (#956) moves every effect above, from poor to good.
4. **The leader's traits** bend it (#905), for better or worse.

**Leaders as quartermasters.** By default a level's own leader runs its logistics: a chief for a
band, the paramount chief for a tribe, the Mayor, the Ruler, a unit's leader for its trains.
**A level can be given a logistics officer instead**: any leader from the pool (#956), assigned to
a level's logistics post, as real armies have a quartermaster beside the commander. The officer's
Logistics statistic is used in place of the commander's, and the commander keeps command. A level
with no leader runs at the neutral expertise.

**Logistics experience comes from running the network.** As leaders come from fighting, a leader
running a level's logistics banks experience for the load the level allocates and moves, and its
Logistics statistic rises with it. A people that runs a long war or a large trade learns to
supply it.

**Traits that hurt, not only help** (#905 picks them; the network only needs the hook). Each is a
bend on the same effects or on the priority order, never a separate mechanism:

- **Hoarder**: keeps its own level's stock above its goal before it passes anything down.
- **Favours home**: serves its own home holder one step ahead of the priority order.
- **Corrupt**: skims a share of what passes through as loss, the design document's leakage and
  ghost shipments (§6, "Leakage & Kickbacks"), and what audits and writing later catch.
- **Cautious / reckless**: routes lanes around contested ground at a cost in travel time, or
  straight through it at a risk of a cut.
- **Thrifty**: low loss and good lift use, slow to react.

**The player sees it on the holder's panel**: who runs this level's logistics, their Logistics
statistic, and the effect in plain words ("orders 2 turns ahead · loses little on the way").

### 3.10 Logistics knowledge: what a people learns about moving goods

Knowledge and leaders do different jobs. **Knowledge gives steps**: a lesson unlocks a holder, a
carrier or an improvement, or raises the expertise of every level of a people's chain at once.
**Leaders give the continuous part** (§3.9): how well one level does what the people knows how to
do. Every lesson below is learned the way every rung is, by practising the thing it improves, and
every cost is a Workbench lever priced on the row rule (40 / 80 / 160 along a row,
`intensification_ladder.json` → `knowledge`).

**Decision: a Logistics row on the knowledge screen gathers what already exists and adds only
what the network lacks.** Seven shipped lessons, in five rows, already serve it:

| Lesson (cost) | Learned today by | What it does on the network |
|---|---|---|
| **Storage** (40) → **Granaries** (80) | watching surplus food rot, and eating food kept in the larder (`spoilage::storage_practice`); practising the pit | stores become holders; less is lost while held |
| **Travois** (80) | practice | held sled and basket lift ×1.5 |
| **Messengers** (80) | ties to far kin, and deliveries between one's own bands per tile walked (`messengers.rs`) | word travels faster; local reach widens |
| **Writing** (40) | keeping books on granaries and pooling links that ship, twice as fast when over room (`writing::writing_practice`) | the books room: span, and less miscounted |
| **Roadbuilding** (200) → **Paving** (400) | standing connections, per tile-turn | route speed and capacity |

Two patterns already run through them, and the network extends both rather than adding lessons
beside them.

#### The books are the network's records (writing, granaries and tallying are one thread)

Today a people keeps **books** on the things that hold goods in nobody's hands: granaries and
pooling links that shipped (`writing.rs`). Over the books' room, a share of the food moving through
them is miscounted, and that same overload is what teaches writing fastest. Granaries are what put
a store on the books in the first place (`management.books_from_rung`). That is already a
records system, historically right: writing began as the accounts of grain stores.

**Decision: the books become the chain's records, and there is no separate tallying lesson.**

- **What is on the books** widens from granaries and pooling links to every store holder on or
  above the books rung, every lane that moved goods this turn and every local delivery between
  holders. Every supply class is counted, not just food.
- **The books are kept per level of the chain**, not per people (agreed with Ray, 2026-12-17; this
  changes the per-people books of `docs/plan_civilization_steps.md` → "Writing: the third ceiling
  caps management", which reads the same on turn 1). Each level keeps the books on what
  it allocates: its own holders and its lanes. On turn 1 there is one level (the people), so the
  reading is exactly today's. A nation of 300 holders is not one overloaded ledger; it is a tribe
  keeping its bands' books, a city its wards', the nation its members'.
- **The room is the level's span** (§3.9). It starts at the existing `books_room` 3 (what a people
  keeps in its head and on tally sticks), and grows with the records rungs, officials (#856) and the
  leader running the level.
- **Over room, the miscount is the level's loss**, for every class: the existing
  `miscount_share` rule, widened.
- **Records give foresight.** A people without writing asks when it is short. **Writing** is the
  first step of foresight: holders ask ahead for their need over the lane's travel time. This is
  the "order ahead" lesson; it is writing, not a new knowledge.
- **The records row climbs**: writing, then later rungs (ledgers and accounting, printed forms,
  punched cards, computers). Each raises the room, cuts the miscount and adds a step of foresight.
  All are config rows.
- **The learning stays as it is.** Writing is still taught by keeping books, fastest when over
  room. More holders and lanes on the books teach it faster, which is a people with a growing
  network outgrowing its tally sticks.

#### Loss teaches storage (rot, shed goods and caches are one thread)

Food that rots teaches storage, and food eaten after it was kept teaches it too
(`spoilage::storage_practice`: `rot_practice + kept_practice`, measured against the band's own
need). A long move that cannot carry everything **destroys** what is left behind today
(`plan_long_move_shed`), because there is nowhere to put it.

**Decision: goods lost on a move teach storage the way rotting food does, and the store you learn
to build is also the cache you leave behind.** No separate caching lesson.

- **One loss input.** The storage practice reads *lost* as food rotted, **plus spare goods worn out
  in the open (§5.1), plus goods shed on a move**, through the one `storage_practice` function. All
  three are the same lesson: what you cannot keep, you lose. Goods count by weight, times a lever.
- **Food storage and goods storage are the two branches the design document already names**:
  pit → granary → silo for dry food, storehouse → warehouse for everything else. **One lesson,
  `storage`, opens both first rungs**, the pit and the **storehouse**, whichever loss taught it: a
  people with plenty of food still learns it from gear left out in the weather.
- **A store left behind is a cache.** A pit or storehouse stays a holder its people owns when the
  band that built it moves away: what it holds can be drawn on by any band of its people in reach
  (§5.2). So a moving people's caches along its migration route are its first depots, and a long move
  with a store to fill destroys only what the store has no room for or does not hold.
- **Goods kept and later used teach too**, as kept food does, so a people that uses its caches
  learns storage even if it never loses a thing.

#### New lessons

| Lesson | Row position (opening cost) | Learned by | What it gives |
|---|---|---|---|
| **Pack animals** | second (80) | hauling goods while the people holds a herd species fit to carry (a fauna roster flag) | the first carrier after porters: more lift a head, eats fodder not food |
| **Provisioning** | second (80) | parties and units that come home hungry or lose people to hunger | parties and units ask ahead like holders, and pack food that keeps (dry first) for long lanes, so less rots on the way |
| **Relay posts** | third (160), after messengers | messengers plus traffic on a long lane | a relay post built on a route: word along it is faster, and porters passing rest, stretching a porter line's reach |

**The Logistics row**, left to right: storage → granaries / storehouses (the two store branches),
travois → pack animals (carriers), messengers → relay posts (word), writing → later records
(the books), roadbuilding → paving (routes), provisioning. The knowledge screen's rows already lay
lessons out this way (#726).

**When each lands**: the books per level and writing's foresight ship with L1 and L7; shed goods
teaching storage, storehouses and caches with L3; provisioning with L4; pack animals with L12;
relay posts with L7.

### 3.11 The turn pass

One stage, `TurnStage::Logistics`, where pooling runs today:

1. **Positions.** Each holder computes its inventory position and its requests and offers.
2. **Up.** Requests and offers are summed up the chain, each level seeing its children's last
   *reported* state (§3.8).
3. **Down.** From the root down, each level allocates by §3.5: what its branch can spare goes to
   what its branch asks, closest source first; the rest passes up.
4. **Dispatch.** Each allocation becomes local delivery or a lane load, limited by the source's
   free lift and the route's capacity. What cannot move this turn stays promised and goes first next
   turn.
5. **Move.** Lanes advance a bucket; arrivals land; goods in transit age; a cut tile (§8) stops what
   is on it.
6. **Book.** Every movement is a transfer-ledger row with its cause, as today.

**Cost.** Steps 1–3 are linear in holders; step 4 in allocations; step 5 in lane buckets. Lane
paths are cached and replanned only when something could change them (§3.6). Nothing in the pass grows
with population.

## 4. How it grows: the same pass from turn 1 to the late game

Nothing below is a new system. Each stage only adds rows: holder types, carriers, route rungs,
information media, supply classes.

| Stage | Holders | Carriers and routes | Word | What the player feels |
|---|---|---|---|---|
| **Turn 1, one band** | the camp | porters, paths | live | the camp feeds itself; the network is invisible |
| **A few bands** | camps under the people | porters, trails worn by traffic | live | a short band is fed by a neighbour; distance matters |
| **Tribe** | camps under the tribe | trails, first dirt roads | messengers | the tribe chooses which band is served first |
| **Storage** | pits, granaries, storehouses as holders | the same | the same | grain is kept for a bad year and sent where it is short |
| **City** | the city (its wards inside it), its granary | dirt and paved roads, pack animals, carts | runners, writing for the books | one store serves many wards; roads decide how far the city's reach runs |
| **Nation** | cities, tribes, bands, national stores | roads, river boats | relay posts | tax in kind fills the national stores; aid goes out by the help-first order |
| **Armies in the field** | units, a depot behind the front | wagons, a forward dump | couriers | an army's reach is its supply line; cutting a line starves a unit |
| **Industrial** | warehouses, railheads, ports | rail, steamships, canals | telegraph | bulk moves by rail and sea; the bottleneck is a port or a railhead |
| **Modern** | regional depots, airfields | trucks, aircraft, containers | radio, networks | a theatre is supplied across an ocean; the fight is over interfaces and priorities |

### 4.1 Worked example: turn 1

*The numbers here are illustrative.* Two bands of one people stand 3 tiles apart, neither with a
chief. Band A has 30 turns of food and a positive flow; band B has 4 turns and a negative one. B's
forecast reads "food runs out in 4 turns". Neither band asks: both are the player's. The player
takes 10 turns of food from A and gives it to B. They are within reach, so it lands this turn,
carried by A's porters: 10 turns of food for 40 people is 64 load, and A's 25 workers carry 175.
Ledger row: `Delivered`, A → B.

Once A has a chief, the player can no longer take from A. B's need goes to A's chief as the
player's request; with B slipping, he gives whatever A holds above its goal. Once B has a chief
too, B asks A itself and the player is not involved.

### 4.2 Worked example: a WWII-scale army group

The same objects, at the size of 1944 northern Europe on this map:

- **Holders**: the national store at the home port, a port of entry across the sea, a base depot,
  a railhead, a forward dump per army, and each army, corps and division unit. Division to platoon
  is inside the division's catchment (§3.1): the network never sees a platoon.
- **Lanes**: a sea lane from the home port to the port of entry (ships, convoy capacity), a rail
  lane from the port to the railhead, truck lanes from the railhead to the dumps and units.
- **The bottleneck**: the port of entry's handling capacity and the rail lane's capacity.
  Advancing past the railhead stretches the truck lanes, whose trucks burn the fuel they carry, so
  the division's supply falls off with distance. This is the autumn-1944 supply crisis, appearing
  from the rules alone.
- **The decision**: the theatre does not have fuel for two thrusts. The theatre commander's
  priority order says which army is *Critical*. That is the player's lever.
- **The interdiction**: an enemy that cuts the rail lane (bombing, a raid on a bridge tile) leaves
  the forward units on what the dumps hold.

### 4.3 Worked example: US-style domestic logistics

- **Holders**: cities (each one holder over its own wards and districts), regional warehouses
  (distribution centres), ports, the national reserve.
- **Flows**: farm regions offer grain upward with a push to the nearest elevator store (a
  warehouse); cities ask; rail lanes carry bulk; truck lanes carry the last stretch.
- **Positioning**: a regional warehouse with a goal is safety stock near demand, so a
  city's surge is met in one turn instead of from the far end of the country.
- **Priority in an emergency**: the nation raises the priority of war production's inputs above
  the civil economy's, the Defense Production Act's rated order in game form.

### 4.4 Connecting peoples (§7 in short)

Two peoples' networks never merge. They meet at **interface holders** (a market, a border
crossing, a port), where goods change owner and the agreement's terms apply. Lend-lease is a
standing one-way agreement; a blockade is cutting the interface or the lanes to it.

## 5. Storage: stores are holders the government owns

- **Decision: fixed stores become holders.** A pit or granary is a holder with capacity for its
  classes, owned by a government (the band that built it, or the tribe, city or nation that has
  taken it over), with a goal per class. Its owner's chain decides what
  goes in and out. This removes the one-owner, food-only limit: a city's granary serves every ward
  by the network, not by a special reach rule. A band's own goals are its stores' goals; a tribe's
  store has goals of its own.
- **Storage ladders are the design doc's**: food storage (pit → granary → silo) and goods storage
  (storehouse → warehouse), with depots and dumps as military variants, ports and railheads as
  interfaces between modes. Each is a tile improvement with a standing upkeep (its keepers), the
  same shape as a road.
- **A depot need not be a settlement.** It can stand anywhere on a route; its keepers are people
  posted there, fed by the network. That is how an army's reach is extended forward.
- **Depots are their own slice** (#1207), after goods can travel beyond reach (#1076): until then a
  store on a route could serve only the bands a few tiles from it.
- **Long moves stop destroying goods.** A band that cannot carry everything on a long move leaves
  it in the stores it can use within reach, each good only in a store that holds its kind and has
  room. The rest is lost, and teaches storage.

### 5.1 Goods left in the open wear out

**Decision: a camp has no storage limit, and what it leaves lying in the open wears out.** This is
food's rule (a larder rots, a pit keeps longer) applied to goods, and it is what a storehouse is for
in a camp that never moves.

- **Gear in use** wears by its work and nothing else. In use means in someone's hands this turn: a
  worker's, a crafter's, a soldier's. Weapons kept for the militia, who take one up only in a fight,
  are spare.
- **Spare gear**, the units beyond what the band's workers, crafters and soldiers hold this turn,
  loses condition every turn it lies in the open. At the opening rate ten spare spears lose about one
  every six turns.
- **Materials** wear out too, each at its own speed: hide, fibre, cordage, leather and the luxury
  crops fastest, wood, timber, hurdles and bone slowly, stone never.
- **Under a storehouse's roof nothing wears.** A storehouse has a capacity in weight. The band that
  owns it puts its spare goods in, what wears fastest first; what does not fit lies in the open.
- The loss shows on the good's row as its own source, `weather`. It is never a shortage: nobody asks
  a neighbour for goods to replace what the weather takes.
- **The chief proposes a storehouse** when the open is costing the band enough, as he proposes a pit
  when food rots.

### 5.2 Who a store serves

| The store | Who may use it | How |
|---|---|---|
| A band's, with its owner in reach | the owner (and its city's wards) | the owner's food and goods are simply kept there |
| A band's, with its owner out of reach or gone | any band of the people in reach | it is a giver on the network. No chief counts it as his own stock, and no band it serves needs its owner's leave |
| A tribe's (a store built as, or taken over as, a tribe work) | every member band in reach | members' chiefs put in what they have above their goals, up to the store's goal for that good, and draw on it before asking a neighbour |

- **A store gives before a neighbour does**: nobody goes without for it.
- **The people who fetch are the carriers.** A store has no porters, so what a band takes from one
  comes off that band's own pack for the turn.
- **A short militia takes any weapon it may hold.** A band whose militia has fewer weapons than
  militiamen fetches up to the shortfall of any weapon a militiaman may hold from the open stores
  in its reach, the best for the militia first and the nearest store first, before it asks a
  neighbour or its bench for clubs. What it fetches comes off its club shortage, and the units stay
  with the band that turn (they are not given away or put back).
- **An owner that comes back into reach has its store back**, with whatever is still in it.
- **A tribe's goods store roofs its members' own idle goods.** They stay in the band's stock and stay the
  band's; what was put in has the room first; members share the room shortest open life first, then nearest
  the store, then band id. A band uses its own store first. A member proposes no tile store of its own: the
  tribe proposes the next one when the first is full.
- **A tribe's store with no goal set** takes whatever its members can spare, until it is full. A goal
  set for a good is the most of it the store takes. No member is taken below what it keeps for
  itself, and what a member puts in counts as the tribe's from then on.
- **An unkept store keeps what it holds until it has fully fallen in** (its rung's grace, then its
  whole meter bled away: about 23 turns for a pit at the opening rates), and then all of it is lost.
  While it is falling in it takes nothing new and shelters nobody's goods.

## 6. Who uses the network

### 6.1 Bands and settlements

Food, fodder and materials move between bands by request and offer. The keep-on-hand orders become
a band's goals; a chief's own labour still fills them first (producing near home is cheaper
than being supplied), and the network fills what labour does not.

### 6.2 Production

*As built: declared builds rank by the builders going without (the build queue is gone), at the `build` purpose tier.*

**A bench order or a build's material pile is a request at the holder doing the work.** Crafting
and building still draw from the holder's own stock, and the network keeps that stock up. A
workshop that is short of iron asks; one with surplus tools offers. Scarcity between a holder's
own jobs is still settled by the existing `settle_scarce_store` priority split.

**A bench is also a supplier: a request no stock fills becomes a make order.** Goods flow both
ways through a workshop, inputs in and products out, and the network drives both. **Stock is
looked for before anything is made**: an equipment request climbs the chain (§3.4) exactly as any
other request does, and only what is still short once it has climbed as far as it can (the root,
or the end of its supplier's reach, §3.8) is answered by a **make order**. The make order goes to
a bench with room in the branch of the highest level the request reached, closest to the asker
first, in the §3.5 order. A band with its own bench therefore still takes a sibling's spare
spears before its bench makes one. Every bench reads the same order, so a change of footing
changes what the benches make.

What today's crafting has becomes the band-scale case of this, nothing replaced
(`docs/plan_crafting_and_materials.md` §7):

- **Craft suggestions are the requests that reached this bench.** Today they are its own band's
  shortfall lines, ranked by workers going without and netted against the queue. On the network
  they are every request the chain sent here, in §3.5 order, netted against the inventory position
  (on the way and already promised as well as queued). At turn 1, one band with one bench, the list
  is what it is today. **That holds because today's three tiers are kept**: the peace footing
  gives *build* a lower default tier than *work gear*, so every non-build shortage comes first,
  and a holder's own build requests keep its build queue's order (a holder orders its own jobs,
  as `settle_scarce_store` does), so the current build comes before later ones.
- **Auto-craft fills the requests that reached the bench.** At city scale (#866's crafters) that is
  the only way a bench runs. **The player's own orders are never gated on a request**: hand-queued
  work stays.
- **Forecast wear is foresight** (§3.9): asking ahead for gear that will wear out is the holder's
  goal over its lead time, read through the expertise seam, not a separate crafting rule. **Until
  that seam lands (L7, #1080), today's forecast lines (#778) stay as they are**, so the bench never
  loses its "coming up" suggestions in between.
- **Bench-tool suggestions stay local.** A bench improving its own tools is the holder's own
  investment, not anyone's request.
- **The army's weapon line stops being a band's row.** Today `army_weapon_line`
  (`craft_suggestions.rs`) puts the warriors' clubs on their home band's list because a unit
  cannot ask. Once units are holders (L4) the unit asks, and its request reaches a bench like any
  other. A detached party is likewise resupplied once it is a holder.

### 6.3 The military

- **A unit is a holder.** Its goals are its Requested equipment (`army/requested.rs`) and its
  turns of food, set by its orders. `unit_supply` (`army/march.rs`) is replaced inside: *in supply*
  means a lane reaches it or its stock covers its need.
- **Consumption by posture.** Attacking units use more food (and later ammunition) and wear gear
  faster than Resting ones. Battle wear already exists (`battle/garrison.rs`) and makes requests.
- **A unit can forage.** Living off the land is a source the unit draws from the tiles it stands
  on, depleting them and angering their people. It is how a pre-modern army moved past its lines,
  and how a modern one does not. **Foraging inside another people's claim is taking without
  asking** (`docs/plan_borders.md` → "What history says"): an offence in their heartland, grounds
  for a demand in held land, and a reason a lane's supply beats living off a neighbour's land.
- **Holding ground costs supply.** A unit stationed to back a claim is a holder like any other: if
  the network cannot reach it, it cannot stay. Depots and forward caches are how a people holds a
  far frontier (§7.1).
- **Trains.** A unit's own wagons and trucks are its lift. Higher units hold more, so a division
  carries days of supply for its units, as real formations did.
- **Out of supply** keeps today's effect (desertion while starving) and adds fighting worse when
  short of equipment, through the existing Has/Short.

### 6.4 Trade

A trade agreement is a standing request at an interface holder, with the return leg as the other
people's request. Each people's own network carries its goods to and from the interface. One-off
trade offers keep working as today's walking parties until they move onto the network.

### 6.5 People: the levy, recruits and replacements

**Decision: people are a supply class.** A unit short of soldiers asks for replacements (#957); a
camp that trains recruits offers them; they walk a lane like any other good. The tribe's levy is
the same thing. **The levy keeps its rule** (it comes first, within its ceiling). #1055's
take-back happens because two parts of staffing disagree about that rule, and the network's single
priority order is the one place it gets settled.

### 6.6 City trades: traders are full-time carriers (#866)

The labor plan takes a share of a city's people out of the pool for good as crafters, builders and
traders, each sized by an Auto (`docs/plan_labor_at_scale.md` → "City orders"). Only the traders
touch the network, but #866 waits on it as a whole so the three trades ship together.

- **A trader is a full-time carrier.** The city's porters made a career: a trader carries more and
  loses less on the way than a spare hand on the Haul job, by the same rule that makes a full-time
  crafter better at the bench (`logistics.trader_lift_multiplier`, a Workbench lever).
- **Traders' Auto is sized to the city's lanes.** The plan's "traders to the trade routes' cargo"
  is the load the city's outgoing lanes need carried each turn, beyond what its spare hands
  already carry. That number exists only once lanes do, so traders need L2.
- **Crafters' inputs come through the network** once L5 ships; until then the bench draws from the
  city's own store as it does today. Builders do not touch the network.

### 6.7 Rations (#868)

A city's ration level (Full, Short, Starvation) sets how fast it eats what it holds. It changes no
movement, but three network rules read it, so #868 lands on top of L1:

- **The request is measured at Full.** A city on Short rations still asks for enough to eat
  fully: a besieged town on half rations still wants relief. Rations decide how slowly it eats
  what it has, never how little it asks for.
- **The survival floor is measured at the chosen ration** (§3.5), so the network never overrides
  the player's choice by treating a rationing city as starving.
- **Withholding from a ward is inside the city.** The labor plan lets the ration policy withhold
  food from one ward at a goodwill cost. A city is one holder and its wards share inside it
  (§3.1), so that is the city's own internal sharing rule; the network never sees it.
- **Aid sees a rationing city as short**, in its normal priority order, never ahead of it as
  starving (§6.8).

### 6.8 Nation tax and aid (#853)

The labor plan's nation tax is Auto and in kind: each turn it collects only what that turn's aid
and national works need plus a step toward a reserve for a bad year, from members' spare, under a
per-member ceiling, at a morale cost, and less than owed past the leader's reach
(`docs/plan_labor_at_scale.md` → "Nation orders"). On the network that is:

- **Tax is the nation's own requests.** Aid to a short member, a national work's material pile and
  the reserve's step are requests at the nation level. The nation fills them from its members.
  **Nothing is collected without a request behind it**, which is the plan's "nothing beyond".
- **Tax reaches deeper than an offer.** An ordinary offer is what a member gives at routine
  urgency, given freely. Tax may reach as deep as a going-hungry ask would (§3.2): everything
  above what the member's own forecast needs, "never from what it needs to eat", and no further.
  A member whose forecast runs out pays nothing.
- **The ceiling caps each member's share** in the allocation step: None, Low, Normal or High, the
  most the nation's requests may take from that member in a turn. Exempt is a ceiling of None.
- **Goods go where they are needed, not through the capital.** Tax for aid walks from the paying
  member straight to the member being helped; tax for a national work walks to the work. Only the
  reserve's step travels to a national store holder (L3). This is the plan's "the stores never
  hand a member back what they just took", and it stops a tax hauling grain to the capital and
  back.
- **The help-first order is the nation's priority order** (§3.5) for food. Aid is the nation
  allocating its members' tax and its reserve to members that are short.
- **Morale is charged per taxed transfer.** The cost scales with the share of the member's spare
  that went, booked as a new `Tax` transfer cause (and `Aid` on the receiving side) in the
  existing ledger, so the morale pass reads one source.
- **Less than owed past the leader's reach** is §3.8's lossy allocation: some of what is taken
  goes missing on the way.
- **Labour tax (a national work handed to the nearest member) is not goods**, and stays on the
  levy and staffing side.

## 7. Connecting peoples

- **Interface holders.** A market, border crossing or port is a holder that belongs to the people
  that built it, and agreements name one. Goods change owner at the interface (`ExchangeOut`,
  `ExchangeIn` already book it).
- **Agreements are standing requests.** A trade agreement says "N of X a turn for M of Y". Each
  side's network fills its own leg to the interface. Lend-lease is the one-way case.
- **Transit: paths never read a claim.** Borders are not walls (`docs/plan_borders.md` → "The
  rule": movement, pathing and reach never read a claim), so a lane's path crosses another people's
  land like any other. What crossing it *means* is diplomacy's: a lane in another people's claim is
  a foreign presence, judged by the hex's state (§7.1). Using their roads is the existing
  road-rights treaty (a foreign built road reads at `foreign_road_share` without one).
- **Interfaces have capacity.** A border crossing or port handles so much a turn. Later eras add
  rules there: customs, tariffs once money exists (#857), and a break of gauge where two rail
  networks meet.
- **Blockade and embargo.** Cutting the interface or the lanes to it stops the flow. An embargo
  is the other people's refusal to fill its leg.

### 7.1 Borders: what a claim means for a lane (agreed with the borders design)

Settled with the borders design session (`docs/plan_borders.md`, #1056, PR #1057), 2026-12-17.
Borders are a claim and a promise to act, never a wall; logistics never reads a claim to decide
where goods can go, and borders never stop a lane. They meet in five places:

- **A lane in another people's claim is a foreign force**, as a standing presence along its tiles,
  judged by the hex's state. In **heartland** it needs permission (#1066); in **held** or
  **frontier** land it can be told to get out (#844), like any other presence. A standing
  permission for a lane is **transit rights**, a treaty term over #1066's permission (what an
  earlier draft here called a transit treaty).
- **Tolls are pay to stay for a lane.** When a lane in held land is told to leave, the third
  answer (#844's pay to stay) becomes a recurring payment: a standing agreed-trade term the lane
  carries at its interface (L9).
- **Logistics builds give control.** Kept roads, depots, caches and relay posts count as **Use** in
  borders' control, for whoever keeps them, even in another people's claim (which only becomes a
  second claim on frontier land, the one state that can be claimed twice). Passing lane traffic
  does not count: it is transit, not holding. A depot or cache built in contested frontier is a way
  to press a claim, and the first thing a rival will demand removed or cut off.
- **The checkpoint is the border-crossing interface holder.** One thing, two readers: logistics
  owns the holder (its capacity and the goods that change owner there); borders owns what it means
  on a claim (it counts toward control, and it is where heartland permission, transit rights and
  tolls are asked and paid). There is no separate checkpoint improvement.
- **Diplomatic news rides the information media** (§3.8): announcements, broken promises and
  dodged answers travel at the same speed as requests, so a relay post speeds both.

And three consequences that fall out of the rules rather than being added:

- **Supply bounds the frontier.** Borders' control counts force, and a stationed unit that cannot
  be supplied cannot stay (§6.3). So the frontier a people can hold is as far as its depots and
  caches reach.
- **Interdiction runs both ways.** A lane routed through a rival's claim, recognised or not, can be
  told to leave or cut by the rival's own enforcement (§8). Routing through an unrecognised claim
  is a risk the player and the logistics officer take knowingly (the cautious and reckless traits
  of §3.9).
- **Watchkeeping from escorts.** A unit escorting a lane counts as "stationed along a trade route",
  so guarding lanes teaches borders' Watchkeeping and its watchtowers (#1068). The watchtower and
  the relay post stay two improvements.

**War and peace (decided by Ray, 2026-12-17).** While two peoples are at war, their standing
agreements and border crossings stop, and transit rights and tolls lapse with the agreements
(recorded in `docs/plan_borders.md` and on #1073, which designs the states between peoples).

## 8. Interdiction: lines can be cut

- **A lane is seen where it runs.** Kept roads are already `Seen` by their keepers; a lane's
  loads are visible to anyone who sees the tile, more visible the larger the flow.
- **An enemy unit on a lane's tile cuts it.** What is in that bucket is taken or destroyed; the lane
  replans around the cut if another path exists, otherwise its holder is out of supply.
- **Cutting a lane is judged like any other act of force.** Inside your own claim it is
  enforcement of the claim; elsewhere it is an attack. Each third people judges it by its own
  recognition of the claim, defence or aggression (`docs/plan_borders.md` → "Enforcement"); no
  separate rule. Starving a trespasser out by cutting its lane is a cheaper "or else" than a
  battle.
- **Escorts and guards** are units ordered to hold a route, later.
- **Raiding parties** use the existing war-party machinery against a lane's tiles. Wagon trains and
  convoys are lanes with a guard.

## 9. Player experience

- **No new chores.** Every goal and priority starts on Auto. Bands the player runs need the
  player to move goods between them, so **every band shows its forecast** ("food runs out in 3
  turns, short 12") and a short band is impossible to miss; leaders' asks wait in the turn orb.
  Once leaders exist, a player who never opens the logistics view still has a people that feeds
  itself, fills its stores and supplies its units.
- **The levers are strategic**: the footing (peace or war), a priority order per class at each
  level they command, reserves, where to build stores and depots, which routes to improve, and push orders ("this band's surplus
  goes to the granary").
- **A map view of the network** (agreed in #955): holders, lanes by load against capacity, goods
  moving, cut lanes and holders short of supply. It is an overlay in the minimap picker that brings
  its own panels, the way Production does (#993, `.claude/rules/client/production-overlay.md`), and
  shares the map and the selection with it (#1076).
- **A band's Stores tab** is its civilian table of equipment: every good it holds, food and
  fodder, materials and kit, as one row each: a bar of stock against its goal (or its hands, for
  kit), the forecast marked on it, and a status ("hungry · short 22", "short 3", "spare 68",
  "lasts 8 turns", "kept up"). Short goods lead the tab, most urgent first. A chief's goals are set
  here by dragging the goal line (arrow keys step it). In the bottom dock it is its own zone,
  flowing in columns; in a side dock it is a tab, badged with the count of short goods. A row
  opens the **Supply** sheet for that good: what the band is short of, which bands can give and
  how much without going short, filled one good at a time or every need at once. A chiefless
  band's goods are moved directly; a chief's band is asked (§3.4).
- **Every holder's panel** shows its stock, goals, forecast, what it asked for, what is on the way and when
  it lands, and why anything is short ("the tribe gave the grain to Rushford first: High").
- **The order of battle's Equipment tab** links "on the way" into the map view (agreed in #955).

## 10. What this design decides (summary)

1. **One network** for every movement of goods and people; every existing path migrates onto it.
2. **Holders** are camps, stores, units and interfaces; **a holder's catchment is local**, so the
   network scales with holders, not people.
3. **A holder asks only when it can't keep up**: its forecast (stock and net flow over its
   look-ahead, counting what is on the way and promised) runs out before help could arrive. A goal
   does not trigger an ask (#1091).
4. **Giving depends on the ask's urgency** (going hungry, slipping, routine); routine giving is the
   offer, and a push names its destination (#1091).
4a. **You command what you run; you ask the leaders you don't.** A leaderless holder is the
   player's: no asks, the player takes and gives. A led holder is asked; a leader asks the player
   through the turn orb, with Give and Not now (#1092).
5. **The chain of command decides who gives; the land decides how it travels.**
6. **Requests go up the chain until filled**, summed at each level.
7. **Priority**: survival floor, then the asker's priority (set by command and inherited; the
   words are open in #1093, an L14 lever), then people going without, then urgency, then closeness.
   **The lowest commander over both askers decides.** The ladder is fixed; **purposes and footings**
   are config rows a people adds over the game, and a footing sets each purpose's default tier (#1104).
8. **Reserves** release only on order or for the survival floor.
9. **Local delivery is same-turn but costs lift** (how far it reaches is open in #1094); **beyond reach, goods travel in lanes**
   (pipelines with a bucket per turn of travel).
10. **Lift is a stock**; carriers are config rows (porter to aircraft) that eat on the way.
11. **Route rungs get a capacity and a speed**, and paths read the terrain's `MovementProfile`.
    **Terrain movement is a prerequisite owned by the terrain movement arc** (#1060),
    one traversability rule, step cost and path search for every mover; lanes (L2) wait on it.
12. **Word travels at a medium's speed**; a supplier acts on its last report; leader reach makes
    allocation lossy, never refused.
13. **Fixed stores become government-owned holders** for any class; depots can stand anywhere.
    **Spare goods in the open wear out and a storehouse stops it** (§5.1); a store whose owner has
    gone serves any band of its people in reach until it has fallen in (§5.2).
14. **Units are holders**, supplied by lanes; they can forage.
15. **People are a supply class** (levy, recruits, replacements).
16. **City traders are full-time carriers**, sized by Auto to the city's lane load (#866).
17. **Rations**: a city asks at Full and is floored at its chosen ration (#868).
18. **Nation tax is the nation's own requests**, reaching a member as deep as a going-hungry ask
    under the ceiling, shipped straight to where it is needed, with a `Tax`/`Aid` ledger cause (#853).
19. **Peoples connect at interface holders** through standing agreements, with interface capacity.
    The border-crossing holder is borders' checkpoint. Paths never read a claim; a lane in another
    people's claim is a foreign presence, with transit rights and tolls by borders' rules (§7.1).
20. **Lanes can be cut** by an enemy on their tiles; inside a claim that is enforcement, judged by
    each third people's recognition. Logistics builds count as Use for control, and supply bounds
    the frontier a people can hold (§7.1).
21. **Expertise runs the network**: each level of the chain has one expertise (span, foresight,
    loss, lift use, reaction) read through one seam; knowledge, staff, the leader's Logistics
    statistic and traits feed it; a level can be given a leader as its logistics officer; experience
    comes from running it (§3.9).
22. **Logistics knowledge** (§3.10): a Logistics row of lessons. **The books become the chain's
    records**, kept per level, counting every store, lane and delivery; writing gives foresight; no
    separate tallying lesson. **Goods shed on a move or worn out in the open teach storage as rot does**; the goods branch
    starts at the storehouse; a store left behind is a cache. New lessons: pack animals,
    provisioning, relay posts.
23. **A bench is a supplier as well as an asker**: an equipment request no stock fills becomes a
    make order at the closest bench with room. Craft suggestions become the requests that reached
    the bench, and auto-craft fills them (§6.2).

## 11. Slices for implementation

Ordered so each slice ships on its own, the game never regresses, and several run in parallel.
Each slice is a sub-issue of #955, except L6 (the terrain movement arc, #1060) and L11 (the
nation tax, #853), which are owned elsewhere and named here because logistics waits on or carries
them.

| # | Issue | Slice | Depends on | Can run beside |
|---|---|---|---|---|
| L0 | #1074 | **One weight table and one carrier model**: `materials.json` weights everywhere; raid and work-party packs onto `carry.rs`; carrier table with porter and sled rows (`carry::worker_lift` resolves a worker's row; the gather pack stays a hold) | — | L1, L6 |
| L1 | #1075 | **Holders, requests, offers and the priority pass**, local delivery only; the band's **Stores** tab with chief goals set on it and the **Supply** sheet (§9); replaces pooling with no early-game regression (a test pins turn-1 outcomes against today's pooling); `Delivered` ledger cause. Then **#868 rations** lands on it (§6.7) | — | L0, L6 |
| L2 | #1076 | **Lanes**: beyond-reach delivery, the Haul job, route capacity, transit spoilage, the map view. Then **#866 city trades** lands on it (§6.6) | L1, L6 | L3, L4 |
| L3 | #1077 | **Stores as holders**: pits and granaries owned by a government, the storehouse, spare goods wearing out in the open, caches left behind, lost goods teaching storage. Depots are #1207, after L2 | L1 | L2, L4 |
| L4 | #1078 | **Units as holders**: the `unit_supply` seam, equipment as cargo, consumption by posture, foraging; the unit's own weapon request replaces `army_weapon_line` | L1, L5 (L2 for supply beyond reach) | L2, L3 |
| L5 | #1079 | **Production on the network**: bench and build inputs ask the network, and an equipment request no stock fills becomes a make order; craft suggestions and auto-craft read the requests that reached the bench (§6.2); today's forecast lines stay until L7 | L1 | L2, L3, L7 |
| L6 | #1060 | **Terrain-aware movement** (a prerequisite owned outside #955: the terrain movement arc #1060 — #660, #282, #1059, #601, #756, #217, #599): one traversability rule and step cost per mode, one path search for every mover, roads give speed (§3.6, the contract) | — | L0, L1 |
| L7 | #1080 | **Word, reach and expertise**: request delay by medium, lossy allocation past leader reach, and the `logistics_expertise` seam (§3.9) with the people's knowledge feeding it. Leaders (#956), traits (#905) and officials (#856) then fill it. Today's craft forecast lines (#778) become foresight here | L1 | L2–L5 |
| L8 | #1081 | **People as a class**: levy and replacements on the network; #957, then #1055 | L1, L2 | L5 |
| L9 | #1082 | **Interfaces and agreements**: standing trade, transit rights and tolls (#1066, #844), the border-crossing holder as borders' checkpoint, interface capacity | L2 | L10 |
| L10 | #1083 | **Interdiction**: cutting lanes, capture, rerouting | L2, L4 | L9 |
| L11 | #853 | **Nation**: tax in kind and aid (#853) as the nation's requests, `Tax`/`Aid` causes (§6.8) | L1, L2, L3 | L9, L10 |
| L12 | #1084 | **Era rows**: pack animals, carts, boats, rail, trucks, information media, later records rungs | L2, L6 | anything |
| L13 | #1098 | **Retire the old movers**: work-party haul, one-off trade offers and shipments, a split's stores onto lanes and holders | L2, L9 (trade half) | L3, L4 |
| L14 | #1099 | **The player's levers**: the footing (its command, inherited down the chain, shown on every "served first" line), priority order per class per level, push orders, reserves, goals; the same for the AI | L1 | L2, L3 |
| L15 | #1100 | **The knowledge screen's Logistics row** (§3.10) | — | anything |

**Every slice's done also means** its AI half (the PR's `AI:` line), saved and loaded with the game,
published in the snapshot, every number a Workbench lever, and the player manual's Logistics chapter
(created by #1075) updated. Each issue says so.

## 12. Decisions still to make

Each is its own issue, with a recommendation, and blocks the slice that needs it.

| Decision | Issue | Blocks |
|---|---|---|
| ~~How much a holder keeps before it asks, and before it offers~~ decided: ask only when you can't keep up, give by urgency (§3.2) | #1091 | — |
| ~~Who settles between a people's bands before any chief or tribe~~ decided: command what you run, ask the leaders you don't (§3.4) | #1092 | — |
| The priority words | #1093 | #1099 (L14) |
| Footings: which exist, who switches them, what switching costs | #1104 | #1093, #1099 (L14) |
| How far goods land the same turn | #1094 | #1076 (L2) |
| Foraging: how much a unit takes and what it costs | #1095 | #1078 (L4) |
| How visible a lane is | #1096 | #1083 (L10) |
| Corruption on the network: skimming, ghost shipments, audits | #1097 | — (after #1080 and #905) |

## 13. Coverage: every part of this design has an issue

| Section | Issue(s) |
|---|---|
| §3.1 holders, catchment | #1075 |
| §3.2 requests, offers, push | #1075, #1099 (push orders), #853 (tax) |
| §3.3 supply classes | #1075 (the table), #1084 (fuel, ammunition) |
| §3.4 the chain | #1075 |
| §3.5 priority, request tags, footings, reserves | #1075, #1099 (the footing and priority levers), #1093, #1104 (which footings) |
| §3.6 lanes, route capacity | #1076; movement contract #1060 (#660, #282, #1059, #601, #756, #217, #599) |
| §3.7 carriers | #1074 (porters, one model), #1076 (Haul job), #1084 (later carriers), #866 (traders) |
| §3.8 word, media, reach | #1080 |
| §3.9 expertise | #1080 (the seam, the officer post), #956 (Logistics statistic, experience), #905 (traits), #856 (officials), #1097 (corruption) |
| §3.10 knowledge | #1075 (books per level), #1080 (writing's foresight, relay posts), #1077 (storehouse, caches, loss teaches storage), #1078 (provisioning), #1084 (pack animals, later records and storage rungs), #1100 (the row), #995 (books wording) |
| §3.11 the turn pass | #1075, #1076 |
| §4 eras | #1084 |
| §5 storage | #1077, #1207 (depots), #1084 (silo, warehouse, dumps) |
| §6.1 bands | #1075 |
| §6.2 production, the bench as supplier | #1079 (make orders, suggestions, auto-craft), #1080 (forecast as foresight), #1078 (the army's weapon line) |
| §6.3 military | #1078, #1095 |
| §6.4 trade | #1082, #1098 |
| §6.5 people | #1081, #957, #1055 |
| §6.6 city trades | #866 |
| §6.7 rations | #868 |
| §6.8 nation tax and aid | #853 |
| §7 connecting peoples | #1082 |
| §7.1 borders | #1082, #1083; borders' own slices #1063, #1066, #844, #1068; war state #1073 |
| §8 interdiction | #1083, #1096 |
| §9 player experience | #1075 (holder panel), #1076 (map view), #1078 (Equipment tab link), #1099 (levers), the manual chapter in every slice |

## See also

- `docs/plan_battles.md` → Logistics, Replacements and training, Governments raise soldiers
- `docs/plan_contact_and_logistics.md` → Q4 (route ladder), Q5 (cargo riders)
- `docs/plan_labor_at_scale.md` → nation orders (tax in kind, aid, leader reach)
- `docs/plan_standing_upkeep.md` → keeping roads and stores
- `.claude/rules/core_sim/campaign.md` (supply network as built), `routes.md`, `band-carry.md`,
  `work-party.md`, `leadership.md`, `battles.md`
