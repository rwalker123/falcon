# Plan: Contact, Connections & Logistics

**Arc:** #527 · **Slices:** #537 (clear the ground) → #538 (the connection primitive) → #517 (logistics
and cargo) → #532 (the route ladder) → #232 (the overlay)

The substrate that two groups of people need before anything can pass between them: knowing the
other exists, holding a relationship that persists past the meeting, and building something over
which mass can actually move.

---

## Motivation

The manual promises a world of peoples who meet, trade, learn from and change each other. The sim
has solved that three times, in three unrelated ways, each covering one slice and none of them
aware of the others:

| What moves | How it moves today | Where |
|---|---|---|
| **Goods** | proximity — same-faction bands within `reach_tiles` pool their stores | `supply.rs:144` |
| **Knowledge** | tile-adjacency links carrying `openness`/`leak_timer` | `systems/trade.rs:142` |
| **Culture** | layer containment — global → regional → tile → band | `culture.rs` |

Nothing in that table asks *"do these two peoples know each other?"* — proximity does not require
acquaintance, containment does not require contact, and the knowledge path is dead code (§As-built).
So a splinter band that walks ten hexes from its parent is severed the moment it founds; a scouting
party that meets strangers comes home with nothing; and there is no object a second faction could
attach a relationship to when #513 arrives.

This arc builds one stack under all three, with a hard constraint: **the arrival of a second faction
must change almost nothing.** Faction is a property of the endpoints, never a branch in the code.

## The stack, in one line each

**Range** — the land a group can currently see.
**Contact** — the event of finding someone in it.
**Connection** — the relationship that outlives the finding.
**Riders** — the things that use a connection: logistics, culture, knowledge.
**Cargo** — the things that use logistics: anything with mass.

Everything below elaborates one of those five.

---

## Q1 — What is range?

**Range is not a number. A band's range is its currently-seen tile set.**

This is the design's first and most load-bearing decision, and it is a decision *not* to build
something. The fog-of-war ledger already computes, per faction, per turn, exactly the field this arc
needs (`visibility.rs`, `visibility_systems.rs`): `Active` (seen now), `Discovered` (seen once,
remembered, stale), `Unexplored`. That field is already:

- **Dynamic** — it grows with local scouts (a band's scouting reach extends the sight it sweeps),
  with hunting expeditions, and with scouting expeditions, and it shrinks back to `Discovered` when
  the crew comes home.
- **Earned** — you see far because you *spent people on seeing far*, which is what scouts are for.
- **Terrain-shaped**, and about to get more so. Movement today draws a straight line and reveals
  along it; once it follows a navigable path (**#282**) the revealed field bends around the mountain
  instead of through it, and range stops being a circle **with no work in this arc**.

### Why not a radius

A radius would have been the obvious build, and every version of it is wrong here:

- It re-answers a question the map already answers. A band across a range and a band four hexes down
  a river valley are not equally close, and the one system where the land should decide who you can
  know is the last place to flatten it to Euclidean distance.
- It would be the **fifth** radius in the sim, next to `band_work_range` (2), `reach_tiles` (3),
  `migration.base_reach` (4) and the scout vantage — four numbers that already answer four different
  questions, and a fifth would have no way to explain itself to a player.
- A hard cutoff is a cliff the player cannot see. At `reach_tiles` = 3 today, a band three hexes away
  is a full economic partner and one four hexes away is a stranger.

### Why not a separate "presence" stat

An earlier draft gave every group two numbers — *presence* (how far I am felt) and *awareness* (how
far I notice) — to capture the asymmetry between a large settled band and a three-person scouting
party. The asymmetry is real; the second number is not the way to get it. **A scout party is unseen
because it is choosing to be**, not because it is small, and a party that *wants* to be noticed
should be. That is a scouting mechanism and it belongs to the scouting arc; here it is enough that
**scouting is the verb that temporarily extends a band's range**, which is already true.

> **Settled by #533 — a large group is seen from further away.** See §Open items, "Settled by #533".

---

## Q2 — What is contact, and what does it leave behind?

**Contact is an event: a group is standing in a tile you can see.** There is no radius test, no
roll, and no config lever. If it is in your range, you have found it.

What contact *creates* is a **connection**, and the connection is the thing this arc actually adds
to the world.

### A connection is a raw primitive

A connection knows **nothing** about goods, culture, or knowledge. It is not a trade agreement and
not a treaty. It is: *these two groups know each other, this much, right now.* Everything else in the
game builds on top of it and defines its own use of it — the same way `LocalStore` knows nothing
about food.

This is the discipline that keeps the arc honest. The moment a connection carries a `tariff` or an
`openness_to_ideas`, it has stopped being a primitive and has started being one rider's opinion
wearing the primitive's clothes. That is precisely how `TradeLink` ended up carrying
`from_faction`/`to_faction`/`tariff`/`leak_timer` on what should have been an edge (§As-built).

### Connections are directional

A connects to B without B connecting to A. This is not a refinement — it is the scout on the ridge,
watching a settlement that has no idea anyone is there. The direction is *who found whom*, and it is
what lets influence be asymmetric without a second mechanic. A mutual relationship is simply both
edges existing.

Whether a given rider *requires* both directions is the rider's business, not the connection's:
culture needs a two-way tie (§Settled by #530) where a one-way observation is plausibly enough to
carry knowledge home. That is a per-rider property (§Q5).

---

## Q3 — The keystone

> ### Only presence makes something **Seen**. A connection can only ever grant **Discovered**.

Meet a band, exchange maps, and their land becomes `Discovered` — frozen at the moment they told
you. To actually *watch* anything you need presence there, and presence has to be maintained.

Three consequences, all of which the arc leans on:

**A remembered band behaves exactly like a remembered herd.** You know where they *were*. They may
have moved, split, starved, or been killed, and you will not know until you look again. This is not a
new mechanic to build or teach — it is the fauna memory model applied to people, and the player
already understands it because they have already been surprised by a herd that wasn't where they
left it.

**It decides the question the old FOW spec left open.** `plan_trade_fow_integration.md` (deleted with
the demolition — `git log -- docs/plan_trade_fow_integration.md`) planned to mark trade-route tiles
`Active`; its own "Future Enhancements" list floated `Discovered` as a possible balance tweak. It is
not a tweak, it is the rule — with one carve-out below.

**The carve-out is honest.** A *maintained logistics route* does keep its tiles `Seen`, for exactly
as long as it is held (§Q4). That is not an exception to the keystone so much as an instance of it:
those tiles are seen because there are people on them.

---

## Q4 — Logistics: what holds a link open, and what it costs

A **logistics link** is a rider on a connection: a maintained physical path between two groups over
which mass can move. You cannot have one without a connection; having a connection does not give you
one.

### The supply network is already a logistics network

`balance_supply_networks` (`supply.rs:144`) connects same-faction bands within `reach_tiles` and
moves every commodity toward a population-weighted per-capita balance, throughput-limited and
friction-lossy. That is a logistics network whose links are **implicit** (derived from proximity),
**free**, and **equalizing rather than directed**.

So it is not replaced — it is **re-founded on the primitive**: proximity produces a connection,
and over a short distance a logistics link is cheap enough to hold itself. Two bands standing near
each other behave exactly as they do today. **There is no early-game regression, by construction**,
and the same object that carries a splinter's lifeline is the one a foreign trade route will need.

### The route ladder

What holds a link open is a **route**, and routes climb a ladder: **path → trail → dirt road →
paved road**, and later the things that succeed them. Each rung is unlocked by knowledge earned
working the rung below — walking a trail is how you learn to build one — and each rung is **cheaper
to travel and dearer to keep**.

That two-sided movement is the whole point. The ladder is *not* a straight upgrade path: you pave
where the traffic pays for the upkeep, and everywhere else a trail is the right answer forever. It is
the same economy as the pen — a rung you climb only where the land justifies it.

**#215** — *"herd/game trails follow hex centers and become the basis of roads."* — is the origin
the ladder's floor now has: migratory herds bank route work on their `Migrate` legs, so a migration
corridor wears into a trail the way the Buffalo Trace was worn by bison, and a band that camps on it
inherits a road the animals made. The bottom rung stays spelled `path` — it names what reaches it,
traffic of any kind, not an origin. See `.claude/rules/core_sim/routes.md` → "Game trails".

### It is the intensification ladder's shape

`intensification_ladder.json` is a config-driven rung engine, and its fields map onto routes almost
without translation:

| Ladder field | On a patch or herd | On a route |
|---|---|---|
| `branch` | `plant` / `animal` | `route` — a third branch |
| `requires_rung` | can't pen what you haven't tamed | can't pave what isn't a road |
| `unlock_knowledge` / `earns_knowledge` | working a rung teaches the next | walking a trail teaches road-building |
| `build.work_cost` | the size of the job in **work units** | traffic wears the route in — **traffic supplies the work** |
| `build.grace_turns` | *"a weeded patch reverts in a season, a fence stands for years"* | a trail reverts in a season, a paved road stands for years |
| `upkeep.*` | what it costs to **hold** the rung, per turn, forever | a paved road is dearer to keep than a trail |

> **⛔ THREE FIELD NAMES IN THIS TABLE WERE RETIRED AFTER IT WAS WRITTEN, and the rows above are
> corrected.** It read `build.progress_per_turn` (*"a crew clears ground"*), `build.decay_per_turn`
> (*"an unworked patch goes feral"*) and `build.crew_needed` (*"the crew the build wants"*). All
> three are gone: an improvement costs **work**, not turns, so `progress_per_turn` became
> `work_cost`; **shortfall IS the decay** (`docs/plan_standing_upkeep.md` §2.4), so
> `decay_fraction_per_turn` retired into `upkeep.meter_decay`; and no rung declares a crew any more —
> builders are a **band-level pool** working a queue (§2.5). An implementer following the old names
> would be wiring to three fields that no longer parse.

The knowledge pacing is already shared across branches in one file, deliberately — *"every knowledge
pace in the game is tuned in ONE file"* — so a route branch is paced against the same
~20-turns-per-lesson yardstick as cultivation and husbandry, with no new tuning vocabulary.

**One known gap remains. The second is CLOSED, by the standing-upkeep arc:**

1. **A route is not a source.** Every shipped rung sits on a *thing* — a patch, a herd — with a
   `site_requirement` about the tile it stands on. A route spans many tiles. The meter machinery
   ports; the site and behavior primitives are source-shaped and need route-shaped siblings.
   **This is the real work of the slice, and it is designed in `docs/plan_standing_upkeep.md` §4.13.**

> **⛔ AND THE OTHER HALF OF THAT SENTENCE — *"a route is an EDGE… and BELONGS TO A CONNECTION"* — IS
> ALSO WRONG.** §4.13's design pass rejected it on Ray's call. **A road is in the ground.** Ray:
> *"How would a road follow a camp? That makes no sense and is in fact a factor in moving vs staying.
> Roads can't follow camps."*
>
> A route defined as *"the road between band A and band B"* moves when A moves, and **a road that
> follows its camp deletes a decision** — a road you paid to build and pay to hold is one of the
> strongest reasons the game can give you to **stay**, and it can only weigh on move/stay/fork if
> leaving it costs you it.
>
> **So a route is a world object with a fixed tile path and its own identity**; the band pair is who
> *uses* it, never what it *is*. A band is served by a road when it is **standing on one of its
> tiles** — the road's own path is the catchment, so there is no radius constant — and a road nobody
> stands on reverts. **This also makes a road a shared public good**: a band that camps where another
> band left inherits the road, because the road never belonged to the first one.

> **⛔ GAP 2 IS CLOSED — DO NOT REBUILD IT.** This section read: *"**Upkeep is a standing cost, and
> the ladder only has a build cost.** `crew_needed` is the crew that builds; a paved road costing
> more to hold than a trail is a crew that stays. The closest shipped precedent is herding, which the
> campaign rule already calls standing labor."*
>
> **`docs/plan_standing_upkeep.md` §2.4–§2.8 built it, for both webs.** A rung declares an `upkeep`
> block — `work_per_turn`, a `scaled_by` measure, a material rate, `meter_decay` and its own
> `grace_turns` — funded by each site's own crew, which keeps before it collects
> (`docs/plan_site_crews.md`), with the shortfall/shed paths. Roads, which collect nothing, keep a
> band-level Roadwork pool and its fund-mode split. **Routes inherit a
> standing-cost model; the slice's job is to give it a route-shaped scale term, not to invent the
> model.** Herding is no longer the "closest precedent" — it is one of two shipped instances.

### The terrain cost table is already written

`TerrainDefinition` (`terrain.rs:150`) carries, for all 37 terrain types:

| Field | Read by |
|---|---|
| **`movement` profile** | **nobody** — see the correction below |
| `logistics_penalty` | morale hardness (`systems/population.rs`) |
| `attrition_rate` | morale (`systems/population.rs`) |
| **`detection_modifier`** | the sight sweep — the per-target terrain term (#533) |
| **`infrastructure_cost`** | **nobody — until `plan_standing_upkeep.md` §4.13 wires it as the route rung's scale term** |

> **⛔ THE "DEAD LOGISTICS SIM" IS DELETED, so two rows no longer name it.** They read *"the dead
> logistics sim; morale hardness"* and *"the dead logistics sim; morale"*. `LogisticsLink`,
> `simulate_logistics` and the `tile.mass` economy went as this document's own §"What is deleted"
> planned. **Both fields survived the demolition with exactly one live reader each**, and both are
> morale's — so neither is available to a route without giving it a second meaning.

> **⛔ THE `movement` ROW USED TO CREDIT READERS THAT READ THREE DIFFERENT FIELDS SHARING ONE NAME.**
> It read *"fauna's rung `behavior.movement`, the visibility sweep"*. Neither reads this field.
> `TerrainDefinition::movement` is a `MovementProfile`, and `MovementProfile` appears **nowhere in the
> workspace but its own declaration in `terrain.rs` and the `lib.rs` re-export** — it has no readers at
> all. What `fauna.rs` reads is `herd_rung(..).behavior.movement`, the intensification ladder's
> `RungMovement`; what `visibility_systems.rs` reads is `cfg.movement.max_sweep_tiles` off
> `visibility_config.rs`'s `MovementConfig`. Three distinct types, one word.
>
> **The error made the row look half-live and so softened the callout below**, which is the argument
> §4.13's whole payoff choice rests on: the row belongs in the **nobody** class, and the terrain cost
> table's *travel* half is authored but entirely unread.

`detection_modifier` is *how well you see, and are seen, in this terrain* — the range question,
already answered per biome; #533 made the sight sweep read it. `infrastructure_cost` is *what it
costs to hold a route through here* — the route-upkeep question, read by the route rung's scale term.
**This arc's cost model was substantially already authored** before either was wired.

> **⛔ AND THE *OTHER* HALF OF THE LADDER'S CLAIM HAS NO DATA WAITING FOR IT.** A rung is
> *"cheaper to travel and dearer to keep"*, and only the dearer half is authored here. **Band movement
> is terrain-blind**: a band walks a flat `labor_config.band_move_tiles_per_turn` and the `movement`
> profile above has **no reader at all**, let alone one that prices a band's step — so "cheaper to
> travel" cannot mean a faster
> march without first making movement terrain-sensitive, which is its own arc. **§4.13 therefore spends
> the payoff where it is already live** — the supply network's `reach_tiles` and `friction`, which
> `balance_supply_networks` reads every turn on the very edge a route sits on.

---

## Q5 — The riders

Each rider defines its own use of a connection. The connection does not know they exist.

| Rider | Sits on | Its own behaviour |
|---|---|---|
| **Logistics** | a connection | holds a route; climbs the ladder; **its tiles stay `Seen` while the route is kept — confirmed, see below** |
| **Culture** | a **mutual** connection | two bands that know each other grow alike, the lighter one more — §Settled by #530 |
| **Knowledge** | a connection, **one direction is enough** | what another people knows is learned by being around it — slowly by watching, faster through trade and roads — at a rate set by how **observable** the discovery is — §Settled by #531 |
| **Cargo** (food, fodder, materials) | a **logistics link** | mass moves, throughput-limited, friction-lossy |

> **⛔ THAT ROW LOOKS LIKE IT WALKS INTO THE KEYSTONE, AND IT DOES NOT. CONFIRMED 2026-08-29.**
> §Q3 and `connections.rs`'s module doc state the rule as inviolable — *"**Only presence makes a tile
> `Seen`. A connection can only ever grant `Discovered`.**"* — and name **logistics** as the first
> rider that will be tempted to break it. §4.13's design pass first read this row as that temptation
> and proposed granting nothing.
>
> **That was wrong, and the inference ran backwards.** Ray: *"If a road exists and is maintained, the
> assumption is that there is traffic on it and it is seen."* **Maintenance is not free** — a kept
> road bills a band every turn out of the `Roadwork` pool, and what those hands are doing is being on
> the road. **Paying the upkeep IS the presence.** A road nobody walks is a road nobody pays for, and
> it reverts.
>
> **So the keystone stands untouched**: the sight is granted by the **road** — maintained presence on
> specific ground — and **not by the connection**, which still grants `Discovered` and nothing else.
> A live tie to a people you have never travelled to shows you exactly what it shows you today, and
> `core_sim/tests/connections.rs` keeps passing unchanged. **The route's grant must be written as its
> own visibility source beside a band's own presence, never routed through the connection grant** —
> otherwise the test is satisfied by plumbing rather than by the rule.
>
> **The condition is the PAID BILL, not the held rung**: a built rung (2 and up) with its keeping met.
> The `path` floor lights nothing, because nobody maintains a path. A road in shortfall
> goes dark before it decays, which is the honest early warning. Full model in
> `plan_standing_upkeep.md` §4.13.

Two structural properties belong to the rider, not the connection:

- **Directionality requirement** — how many directions the rider needs. A one-way observation is
  enough to carry knowledge home; culture needs a two-way tie (§Settled by #530). Expressed as a
  column on the rider table, not as five special cases.
- **What it does to the world beyond moving its payload** — logistics keeps tiles `Seen`; the others
  are open.

### The cargo is food, fodder and MATERIALS — and the trade scalar was retired rather than given a sink

**An earlier draft of this section had it the other way round**, and the correction is worth keeping
because it is the arc's own reasoning turned against its first premise. That draft argued: the sim
already pays a `TRADE_GOODS` yield nobody spends — there is no `take(TRADE_GOODS)` anywhere in the
workspace — so *"cargo over a logistics link is the sink that has been missing"*.

Both halves of that were true and the conclusion did not follow. **A written-and-never-read account
is not a resource waiting for a use; it is a duplicate.** Beside every one of those credit sites sat
a `credit_material_yield` banking the *same* take's concrete hide, bone and fibre as `MaterialBatch`
es keyed by quality axes — and materials are the real resource model. The trade scalar was the
flattened copy that model made redundant, and it collapsed exactly the distinction the crafting arc
exists to preserve: a mammoth hide and a hare pelt are both `hide`, and they are not the same thing.
Giving it a sink would have built a market on the one representation that cannot tell them apart.

So `TRADE_GOODS`, `trade_goods_per_biomass` and every field that carried them are **retired**
(arc #527, same PR as the demolition above), and **the cargo this arc moves is food, fodder and
materials**. Five flora species paid the trade scalar and nothing else; cotton and flax already
carried fibre rows, and tobacco, tea and grapevine now carry materials of their own.

**What that leaves for #517 to build is a market over batches, not over a number** — a shipment
carries a *rating*, `balance_supply_networks` already pools per `(material id, band key)`, and
`LocalStore::drain_materials_into` already moves a haul batch by batch without averaging. The
substrate is in better shape for it than the scalar ever was.

> **The one surface the retirement really cost, and how it came back.** The crop picker's cash-crop
> row read `sowTradePayoff` / `cultivateTradePayoff`, so for a while a cotton row showed only its
> small rung-2 calories — a cash crop the player could not evaluate is a cash crop nobody sows.
> `forage::commit_material_payoff` replaced it with a **per-material** quote
> (`FloraShareInfo.sowMaterialPayoff` / `cultivateMaterialPayoff`, `[{ materialId, amount }]`), which
> is the same lesson as the retirement itself: the answer is *"0.29 fibre"*, not a number a market
> could total. Nothing may sum those rows back into one figure. See
> `.claude/rules/core_sim/flora.md` → "The crop picker's cash quote is PER MATERIAL".
>
> **The animal web had the identical hole, and it closed the same way.** A wolf paid the trade scalar
> and nothing else, so with it gone its compose sheet quoted no rate at all while the pelts still
> landed in the band's store. `HerdTelemetryState.materialPerBiomass` / `perWorkerMaterial` are the
> per-material rates that replaced it, and `LaborAssignment.materialYield` is what a resolved row
> actually credited — the same `MaterialPayoff` rows, the same three contracts (never summed, empty
> means no row, key always present). See `.claude/rules/core_sim/fauna.md` → "What a hunt is MADE OF
> is on the wire, per material".
>
> **And the EXPEDITION's launch sheet, third and last.** A raid's `delivered_trade` was retired on the
> reasoning that a material cannot be summed into a trip table — right about merging readings, wrong
> about stating a quantity per material id. `HuntTripRow.delivered_material` is what the trip lands,
> per material, projected off the same carried biomass `delivered_food` is. The *in-flight* half
> needed nothing: `materialBatches` is ungated by `ResidentBand`, so a party's carried materials are
> already on the wire with their exact readings.
>
> **And the WILD gather, fourth — which is where the pattern was finally named.** Three surfaces had
> been closed one bug report at a time, each scoped to the reported symptom rather than to the
> *account*. An audit of every retired trade field then found the rest at once:
> `ForagePatchState.materialPerBiomass` / `perWorkerMaterial` (rung 1, which had nothing at all),
> `HerdTelemetryState.corralMaterial` / `pastoralMaterial` (an inedible quarry's Tame and Corral rungs
> quoted nothing), and `DenialRow.deliveredMaterial`. The audit table lives in
> `.claude/rules/core_sim/flora.md` and `fauna.md`; what remains unreplaced is listed there with the
> reason, not left to the next screenshot.

> **The retired `FactionInventory` grant was a different thing that shared the name.** The shipped
> start profile used to hand the faction 40 `trade_goods`, which `apply_trade_goods_bonus` then
> drained into an openness field on a `TradeLink` that never existed — so the grant was deleted at
> startup, every game, for no effect. The grant went with that system; the band-local store went with
> the axis above.

---

## Q6 — Decay: three clocks, not one

Meeting someone is nearly irreversible, but nothing about the meeting stays fresh. Three different
things decay at three genuinely different speeds, and they are three separate levers:

| What decays | Speed | What it means |
|---|---|---|
| **Their location** | immediately on losing sight | you know where they *were*. Same as a herd. |
| **The connection's strength** | over turns without contact, down to zero | trust, route knowledge, currency of what you know. **At zero, nothing flows.** This is the clock that gates gameplay. |
| **The fact of them** | very slowly, but not never | eventually you have simply forgotten there was such a people |

The middle clock is the one to tune first; the outer two are a turn count and a very large turn
count.

---

## As-built — what exists, and what is being demolished (verified 2026-08-10)

### `TradeLink` is never inserted anywhere at runtime

Not once, in the whole workspace. Worldgen stopped attaching it (`plan_trade_route_data_model.md`
Step 1) and nothing ever replaced it. Every consumer therefore runs every turn over an empty set:

| Dead | Where |
|---|---|
| `trade_knowledge_diffusion` | `systems/trade.rs:142` — the openness/tariff/leak model, never executes a body |
| `publish_trade_telemetry` | `systems/trade.rs:239` — counters that count nothing |
| `apply_trade_route_visibility` | `visibility_systems.rs:898` — the FOW stub, waiting on a component nobody creates |
| trade counters | `metrics.rs:48` — always 0 |
| `TradeLinkState` / `tradeLinks` | `snapshot.fbs:2660` — always an empty wire section |
| `SECTION_TRADE_LINKS` | client native cache, for a section that never arrives |
| the map trade overlay | `map_preview.gd` — drawn only from a canned fixture |

A full vertical slice — sim, schema, wire, client cache, map overlay — inert for the whole life of
the band game.

### `LogisticsLink` is live but vestigial

Worldgen spawns one per adjacent tile pair — **~8,200 entities on an 80×52 map**
(`systems/worldgen.rs:454`) — and `simulate_logistics` (`systems/trade.rs:69`) sorts and walks all of
them every turn to move `tile.mass` down gradients. Nothing reads `mass` but the metrics total and
the published snapshot. It is the pre-band material-flow economy; band-local `stores` replaced it
without anyone deleting it.

### What is kept

- **The per-terrain cost table** (`terrain.rs`), all five columns — see §Q4.
- **The knowledge leak model** — a timer that fires more slowly the more closed you are, delivering a
  partial `KnowledgeFragment` with a fidelity. A real mechanism, mounted on the wrong object.
  **Superseded by #531**: the timer became a continuous per-turn rate and `openness` became the
  tie's strength — §Settled by #531. The
  `KnowledgeFragment` type itself stays live regardless: migration already carries fragments between
  bands (`systems/population.rs`), which is the one knowledge-diffusion path that was never dead.
- **`TradeTelemetry` / `TradeDiffusionRecord` / `TradeDiffusionEvent`** — misleadingly named, but
  **not** dead: the migration path writes them with `via_migration: true`. Only the link-driven
  producer dies.

> **The client's link-drawing code is deleted, not kept.** An earlier draft proposed keeping it —
> the cache section, delta handling and the map overlay can already draw a line between two places,
> which is the surface a connection eventually wants. But it is fed by a wire section that will be
> empty for several slices yet, and dead client code is still dead code. What is worth keeping is the
> knowledge that the client *has* drawn links and can again; #232 rebuilds it against a network that
> exists.

### What is deleted

- The tile-pair topology (`LogisticsLink`, its ~8,200 entities, `simulate_logistics`).
- `TradeLink` and every consumer listed above, including the wire sections and the client cache
  section.
- The `tile.mass` economy.
- **The stale specs**: `docs/plan_trade_route_data_model.md` and `docs/plan_trade_fow_integration.md`.
  Both describe a world of settlements joined by explicit tile-adjacency routes; the game moved to
  bands with local stores and no founding step, and neither doc's mechanism ports. This document
  replaces them.

### Not touched

`simulate_materials` (`systems/trade.rs:44`) shares the module and owns `tile.temperature`, which
population cold-morale, sites and power genuinely read. **Its temperature half stays; its mass half
goes with the rest of the mass economy** — `Tile.mass` is written by that system and by
`simulate_logistics`, and read by nothing but the metrics total. Its wire field
(`snapshot.fbs` `TileState.mass`) was already retired from the client stream in #386 and is
deleted from the schema.

---

## Sequencing

1. **Design doc (this document).**
2. **Clear the ground (#537)** — remove the dead trade/logistics slice end to end, delete the two
   stale specs. Separate and first, so the substrate is not built beside its own ruins.
   **It grew a second half this document did not foresee**: the demolition exposed that the
   **`trade_goods` yield axis** was in the same condition one layer up — written on every harvest,
   read by nothing — while the `materials` list beside it already carried the same yield with the
   quality axes that make a mammoth hide and a hare pelt different things. Retiring it belonged with
   the demolition rather than after it, for the reason the step exists: a substrate built over a
   second dead currency would have had to be unbuilt later. See §Q5.
3. **The primitive (#538)** — connections: formation on contact, direction, strength, the three
   clocks, and the map-exchange grant of `Discovered`. **Its open item is connection strength** —
   what raises it, the curve, and what zero means to each rider — which is that slice's to settle
   rather than a question deferred elsewhere.
4. **Logistics + cargo (#517)** — logistics links on connections, the supply network re-founded on
   them, and goods moving between a splinter and its parent across distance. This is the slice that
   proves the substrate by consuming it.
5. **The route ladder (#532)** — the `route` branch, its standing-upkeep term, and #215's game trails.
6. **The overlay (#232)** — the logistics network drawn on the map.
7. **The remaining riders** — #530 (culture), #531 (knowledge). Both settled — see §Open items.
8. **The cross-faction riders** — #546 (priced exchange) and #512 (defection), which waited on #513.
   Both settled — #546 in §Open items. There is no separate proximity case: free pooling is a
   same-people affordance (`pools_freely`), and exchange with a nearby foreign band is a #546 trade
   route at short range.

**#231 (Early Diplomacy)** was narrowed to match: the route-network half moved here, and what remains
there — treaties (#233) and cultural-reach victory metrics (#234) — is a *policy* layer that governs
connections this arc owns.

## Cross-cutting touchpoints

- **Fog of war** is now load-bearing for gameplay, not just presentation. Range *is* the visibility
  field, so anything that changes how visibility is computed changes who can meet whom.
- **#282 (movement ignores impassable terrain)** is what makes range terrain-shaped. Until it lands,
  contact is shaped by straight-line reveals.
- **`reach_tiles`** stops being a first-class lever and becomes "the distance at which a logistics
  link holds itself for free."
- **Checkpoints** — connections are persisted state with their own clocks; they are `SimState`, not
  derived. `SupplyNetworkMembership` is rebuilt each turn but is **not** safely derived: the capture publishes it before any turn runs, so a loaded world must carry it — it rides each band's checkpoint record (`BandRecord::supply`).
- **The event feed and the Telling** — meeting a people for the first time is a beat.

## Open items

None — every item below is settled.

### Settled by #533 — a large group is seen from further away

You no longer find people only by looking hard enough: a big camp is visible from further off than
a small party. **The shape is a per-target sight bonus, not a per-group stat.** The sight sweep
already gave each target tile its own range (base plus a terrain term); a tile holding resident
bands adds a bonus from their combined head count. No group projects a radius of its own, so range
stays one field and the "no fifth radius" rule holds.

- **Only the occupied tile lights.** The ground around a large camp stays fogged. Contact follows
  through the same reveal, so nothing new decides who has met whom.
- **The keystone is untouched.** The observer is standing where they are and looking; the bonus
  changes what that look reaches, it grants nothing through a connection.
- **Line of sight still applies.** A ridge hides a large camp as it hides a small one.
- **Head count alone decides it**, summed over every resident band on the tile, whatever its
  people. Being settled rather than nomadic is not a second input.
- **The scout party's invisibility is still a choice, not a size**: a detached expedition is not a
  subject at all, so this bonus never applies to one.

**`detection_modifier` became the one terrain sight term in the same change.** The sweep's terrain
term used to be keyed on tags: wetland −2 tiles, water +1. Actual forests (Mixed Woodland, Boreal
Taiga) carry no wetland tag, so the "forest penalty" never applied to a forest. The authored
`detection_modifier` already said what the tag rule meant to say — forest −0.15/−0.20, steppe +0.20
— so it replaced the tag rule outright rather than sitting beside it as a second answer. That moves
ordinary sight everywhere: forests hide and open grassland shows more. **Open water now
*shortens* sight** (deep ocean −0.20), the reverse of the old +1 water bonus, because that is what
the table authors.

The levers, the arithmetic and the tests are `.claude/rules/core_sim/connections.md` → "A large
group is seen from further away".

### Settled by #538 — connection strength

It was left here for the slice that builds the primitive, and that slice built it. A tie is a single
`0..=1` scalar per directed edge, raised a fixed step by each **contact turn** and drained a much
smaller fixed step by each turn without one — linear on both sides, and asymmetric by an order of
magnitude: fast to gain, slow to lose. One good meeting is worth something, and forgetting takes a
while. A band living beside another therefore sits pinned at a full tie for free, which is what makes
§Q4's "near bands behave exactly as they do now" fall out with no special case.

**Reading zero does not delete the edge — it parks it.** A parked tie means *"we know such a people
exist and have no current tie"*, and it is what keeps the third clock a genuinely separate lever
instead of a duplicate of the second: delete on zero and `forget_turns` would have nothing left to
reap. What zero means to a rider is still each rider's to define; the primitive only guarantees that
nothing flows across it.

The shipped numbers and the as-built are `.claude/rules/core_sim/connections.md`.

### Settled by #530 — culture over a connection

Culture is the second rider, and it does one thing with a tie: **two bands that know each other grow
alike, a little each turn, and the one with less behind it moves more.** It is the single mechanism
for culture moving between bands — anything else that brings bands together converges them by making
ties, never by a second rule.

**It needs both directions.** Culture crosses only where A→B **and** B→A exist, at the **weaker** of
the two strengths. A scout on a ridge carries a map home, not a way of life; a tie that is full one
way and faint the other moves culture at the faint side's rate, and a parked edge on either side
moves nothing. That is this rider's column in §Q5 — knowledge (#531) is free to choose otherwise.

**It changes each band's own character offset — nothing new.** A band layer resolves toward its
province's values plus its `modifier`, the per-band character seeded by `seeded_modifiers_for_band`,
at the band scope's elasticity. Drift writes the **modifier**, never `value`: a push to `value` is
relaxed straight back out by the next reconcile, while the modifier is the band's persistent
personality and is already checkpointed with the layer. No new layer, no new scope. What follows
from that:

- **Two bands in one province converge on each other** — their offsets close.
- **A band tied to a band from another province is pulled away from its own.** Its divergence rises,
  and the band scope's existing drift-warning and schism thresholds fire on it. Contact is therefore
  what *feeds* the strain; what the strain becomes — absorption, a split, leaving — is #702's, not
  this rider's.
- **Gathering is not a second mechanism.** Bands at a shared sacred place
  (`plan_civilization_steps.md` §Gathering is where culture converges, #702) are in contact, contact
  makes ties, and the ties converge them here.

**The rule — per band, per axis, per turn, for each mutual tie:**

```
pull_A = rate × tie × receptiveness_A × weight_B / (weight_A + weight_B) × (value_B − value_A)
```

- **`tie`** — `min(strength A→B, strength B→A)`.
- **`rate`** — the one new lever, a culture config value; never `connections_config.json`, which has
  no culture vocabulary. Defined as the share of the gap two equal, neutral bands at a full tie
  close per turn. **First guess `0.014`: half the gap in ~50 turns.** A guess on purpose — set so
  the effect is visible, and tuned from what play shows.
- **`weight`** — what stands behind a band's culture; **headcount** today. It is a **ratio**, not a
  rule that the smaller always yields: all else equal the smaller band moves more, but a small band
  can still hold — through receptiveness now, and through whatever later gives a culture strength of
  its own (belief, #701), which joins this term rather than adding a new one.
- **`receptiveness`** — from **Syncretic ↔ Purist**, a continuous value, not a switch:
  `1 − clamp(purist / span, −1, 1)` with `span` the ±2.5 trait range — neutral `1`, fully purist
  `0`, fully syncretic `2`. Positive is Purist, as `compute_effects` already reads it. One axis on
  purpose: *"they are purists, they hold their ways"* is something a player can learn.

- **Read from start-of-turn values and summed across a band's ties**, so the order pairs are visited
  in changes nothing.
- **The feedback is intended.** Syncretic ↔ Purist drifts like every other axis, so a purist band
  living beside an accepting one slowly becomes readier to change.

**Accepting and purist peoples differ in what the strain does, too — and that half is #702's.** An
accepting people absorbs a changed band: the change flows into the whole, the band stays *us*, and
it does not leave. A purist people does not: the changed band stands out, the strain builds, and it
breaks away. So purism is the same trait read twice — hard to change, brittle once changed. This
rider owns only the first reading.

**What the player sees:**

- **The band panel** names the band's strongest pull this turn and the axis it moved most —
  *"Drifting toward the Red Hill band — Open +0.02/turn."* That needs the pull on the wire per band:
  the source band and its per-axis delta.
- **The culture overlay** paints each band's own divergence on the tile it stands on, on the same
  ramp (ratio against the hard threshold) as the tile layers it paints today.
- **The band drift-warning and schism alerts** that exist today, which contact now actually drives.

**What it leaves to the culture arc:** band culture has **no consumer in play** today —
`compute_effects` reads the global layer only — so beyond the alerts and the readouts above, a
drifted band behaves as it did. Giving band culture an effect, what sets a band's culture with
nobody around (#701), what the strain becomes (#702) and how culture meets morale (#699) all belong
to the culture arc.

### Settled by #531 — knowledge over a connection

Knowledge is the third rider, and it does one thing with a tie: **a people learns what another
people knows by being around it.** Meet a people with wheels and you learn wheels far faster than
you would have invented them; never meet them and you invent wheels yourself. Ray: *"If I contact
you and see wheels, I don't have wheels, but by seeing yours, obviously I will learn them quickly."*

**One direction is enough.** The scouts on the ridge come home knowing what they saw, whether or not
anyone saw them. The rider reads the directed edge `observer → subject`: the **observer's** people
learns what the **subject's** people knows. That is this rider's column in §Q5, and the opposite
answer from culture's.

**It needs no faction branch.** A band and the band it watches are often the same people, and then
there is nothing to learn: knowledge is faction-level (`DiscoveryProgressLedger`), so the observer's
people already knows everything the subject's does. Cross-people learning falls out of *"credit what
they know and you don't"*, and the module discipline — faction is a property of the endpoint, never
a branch — holds without a filter.

**Watching is weak; the deeper the channel, the more is learned.** Each way two bands can be together
is a **channel** with its own strength:

| Channel | Present this turn when | Strength |
|---|---|---|
| **Watching** | the observer holds a live tie toward the subject | weakest |
| **Trade** | a shipment between the two bands lands, in either direction | stronger |
| **Their road** | the observer band stands on a road tile the subject band keeps | stronger again |
| **Diplomats** | — not built; a row when they exist | strongest |

**How observable a discovery is, is per-discovery.** A wheel is impossible to miss; seed selection
happens in the ground and in someone's judgment. Each discovery carries:

- **`observability`** (0..1) — how much being around it teaches. Named apart from the fog-of-war's
  `Seen`/`Discovered` vocabulary on purpose: this is about an idea, not a tile.
- **`secret_floor`** (0..1, ≤ `observability`) — what stays observable when its people **keeps it a
  secret**. A cart cannot be hidden; a way of drying fodder can. **It ships with the keep-it-secret
  verb, not before** — a floor nothing reads is a dead field.

**Keeping a secret is a later verb, and the floor is its whole seam:** a people that keeps a
discovery secret has its observability read at the floor instead. **No channel gets past a floor** — diplomats
learn more of what is visible, not what is hidden. Learning what a people is actively hiding is
espionage (`espionage.rs`), not this rider.

**The rule — per observer people, per discovery it does not yet know, per turn:**

```
credit = max over channels( tie × channel_rate × observability_seen ) / lesson_cost
```

- **`tie`** — the strength of the `observer → subject` edge the channel rides.
- **`channel_rate`** — the channel's strength, in the **practice units per turn** that `learn_rate`
  is paid in. One lever per channel and no global multiplier on top: a full tie to a people that
  knows a fully observable discovery, over a channel at `learn_rate`, learns it exactly as fast as
  practising it would.
- **`observability_seen`** — the discovery's `observability`, or its `secret_floor` where the
  subject's people keeps it secret.
- **Only discoveries the subject's people KNOWS teach** — at the ladder's `completion_threshold`, the
  same bar every gate reads. A neighbour halfway to Penning shows you nothing of it.
- **The strongest channel counts, not the sum** — across every band of the observer's people and
  every foreign band they are around. Ten bands that each glimpsed a camp do not learn ten times
  faster than one that trades with it.
- **`/ lesson_cost`** — the cost from `intensification_ladder.json`'s `lesson_costs`, the same divisor
  practice is paid in, so a dear lesson is dear to learn by watching too. Watching and practising
  credit **one** ledger entry, and whichever gets there first wins: contact shortens the road, it
  never replaces it. Every tag contact can teach is priced, and none is defaulted. (#789 retired
  `nomadic_wayfinding` and `portable_forge`, the two start-granted tags that were priced only so
  contact could teach them: nothing read either one.)
- **It is a rate, not a timer.** The ledger is already a continuous `0..1` per discovery, so the old
  leak timer (§As-built) reduces to a per-turn credit with no lump to schedule. `openness` became the
  tie's strength.

**What is retired with it:** `KnowledgeFragment.fidelity`, and the `fidelity` keys in
`start_profile_knowledge_tags.json`. Nothing reads them, and partial transmission is already what a
rate building up over turns *is* — a second "garbled" figure would describe the same thing twice.

**Not this rider:** map exchange. Telling someone your coastline is a different act from them seeing
your wheels; the primitive owns that grant (`Discovered`, never `Seen` — §Q3).

**Config homes:** `observability` sits on each entry of `start_profile_knowledge_tags.json`, the
table that already maps every knowledge tag to its discovery id, and load-time validation requires it
on every entry — a defaulted observability would pace a lesson off a number nobody chose. The
per-channel rates are a knowledge config, never `connections_config.json`, which has no rider
vocabulary. All are first guesses tuned from play.

**What the player sees:** where a discovery is listed, the strongest source this turn and its
channel — *"Learning Wheel from the Red Hill people — by trade"* — which needs, per discovery the
viewer's people is learning by contact, the subject people and the channel on the wire.

### Settled by #546 — exchange: a shipment is an offer, and the stages differ by who prices it

#517 shipped a shipment as a party that walks cargo to another band and drops it. Nothing is priced,
nothing comes back, and nobody can refuse. #546 settles what turns that into trade. It was filed
blocked on #513; #513 has since landed, and so have defection (#512) and independence (#284).

**A shipment becomes an offer, and the gift survives as one kind of offer.** The cargo arrives as a
proposal the receiving people may accept or refuse. An offer that asks nothing back is a gift.

**Gifts from your own people land on arrival, through a standing answer.** Every receiving people
holds a standing answer, **"accept gifts from my own people"**, on by default. An offer a standing
answer covers resolves the turn the party arrives: no pending offer, no turn of waiting. So a parent
supplying a splinter beyond free reach works exactly as it does today, cargo dropped on arrival. The
"always yes" is the receiver's own answer, given in advance, so the shipment path has no same-faction
branch: faction stays a property of the endpoint (§Q2). Turning the answer off is the receiver's
choice, and every offer it does not cover takes the one-turn answer below. There is no
separate proximity system: free pooling stays a same-people affordance (`pools_freely`), and trading
with a nearby foreign band is this same offer, carried a short way.

**Refused cargo goes home.** A refusal sends the party back with what it brought, over the
`ShipmentReturned` path that already books undelivered cargo.

**What comes back rides the same party home.** The exchange is one round trip, never a simultaneous
swap. The payment walks home in the same pack, so it can be lost on the way, which is part of what a
road is for.

**A price is a list of goods, never a number.** Both legs are food, fodder and material batches with
their quality readings, kept per material exactly as the cargo is. Nothing sums them into a value:
that scalar was `trade_goods`, retired in #537 (§Q5). Whether a deal is fair is each side's own
judgement, the player's or the AI's, so the sim decides only accept or refuse on a concrete offer.

#### The four stages

Every stage is the same verb: a party walks the goods over, carrying them in the same pack model as
every other carrier, and the receiver may refuse. **What changes is who sets the return, and when.**

| Stage | Who sets the return | When | What it needs |
|---|---|---|---|
| **1. Scouts at first contact** | the receiver | when the scouts arrive | contact only |
| **2. Blind trade party** | the receiver | when the party arrives | a live connection |
| **3. Diplomat** | both sides | before the party leaves | a diplomat — not in this arc |
| **4. Standing link** | both sides, haggling | any time | a logistics link held by a road |

- **Stage 1 is decided when the scouts leave.** The player does not know contact happened until the
  scouts come home, so a gift or a trade cannot be a choice made at the moment of meeting. The
  scouting launch loads a small pack and sets a standing order for strangers: **give** it,
  **offer it for trade** (the strangers name the return), or **keep** it. The result comes home with
  the scouts, the same way news of the contact does.
- **Stage 2 is the blind party.** You know a people exist but have no way to talk to them, so you
  send goods and see what, if anything, they give back.
- **Stage 3 is not built here.** A diplomat who agrees terms before the party sets out is treaty work
  (#231/#233, `docs/plan_early_diplomacy.md` §3). The offer model leaves room for it: stage 3 is an offer whose return was agreed before
  departure.
- **Stage 4 needs a kept road, on every tile.** Proposing and haggling over a trade at any time needs
  a logistics link whose **every** route tile is at rung `min_route_rung` or above **with its upkeep
  paid**. The rung bar is a config lever starting at 2 — a dirt road, and every rung above it (paved
  road, and rail when it exists). **A trail does not qualify**, and neither does a road in upkeep
  shortfall. This is the condition §Q5 already uses to light a road's tiles `Seen` — the paid bill,
  not the held rung — because a kept road means people are on it, so word travels along it. **Every
  tile** because a link is as good as its weakest tile, which is already how a road's extra reach is
  read.

#### A gift builds goodwill

A gift raises the receiving people's **goodwill** toward the giver. Goodwill is directional, held per
pair of peoples, and is **not** the tie's strength: the connection carries no rider vocabulary
(`connections.rs` module doc). Goodwill is what a receiver weighs when it answers an offer, and what
the treaty layer will later read. A stage 1 gift is the first thing that ever sets it.

#### How a receiver answers: one turn, and AI and human alike

Turns are simultaneous: every faction submits its orders, then one resolution runs (`TurnQueue`,
`core_sim/src/orders.rs`). An AI receiver answers exactly as a human does, by submitting a command on
its turn, so the design has no AI/human split. This is the path for every offer no standing answer
covers.

1. **Turn N resolves:** the party arrives, and a pending offer addressed to the receiving people
   appears in what they see next.
2. **Turn N+1:** the receiver answers with an ordinary command, or does not.
3. **Turn N+1 resolves:** the exchange happens, and the party starts home with whatever it was given,
   or with its own goods if it was refused.

**Silence is a refusal.** The party waits at the destination for `offer_wait_turns` (a config lever,
starting at 1) and then goes home with its goods. It cannot wait forever, because its food runs out.

A pending offer is "an item addressed to a people, answered by a command". That is the shape a
future trade proposal would reuse. A general inbox is not designed here, and an attack does not fit
the shape, because its target does not answer it.

### Settled by #774 — a stationed party: contact now, news later

A band can station some of its people at a band it holds a live tie with. It is the first use of
the keystone's maintained presence that is not a route: the stationed people are there, watching
the host. But a tie is how well the home band *knows* the host, so it rises only when news of the
host reaches home, and news travels at the time a runner takes, not at the fact of their being there.

#### One stream of news, and the tie rides it

- **The tie is raised by landed reports and by nothing else.** Each report that reaches the home
  band is one contact on its `home -> host` edge (`gain_per_contact`), exactly as a returning
  scout's flushed report is. A post far beyond the comm range therefore **holds the tie at full a
  runner's walk late**: from arrival the tie keeps decaying at the ordinary rate until the first
  report lands, then climbs by one contact per landed report (one a turn) to full and holds there
  while a report lands every turn. Inside the comm range the first report lands the turn it leaves,
  so the tie rises from the first turn the party has news. A tie that decayed to nothing is parked,
  not deleted, and a landing report still raises it; nothing ends a post because its tie is parked.
- **The news travels.** What the party sees — the host's position and name, and the ground in its
  sight — goes home as a **report**, one dispatched every turn, landing after the time a runner
  takes to walk it: the hex distance from the party to the home band's live tile, at the walking
  pace a band and a work party already share (`labor_config.json` → `band_move_tiles_per_turn`,
  `work_party::walk_turns`). Inside the effective comm range a report lands the turn it leaves,
  which is the scouts' rule today. So the home band receives a steady stream that runs a walk
  behind, not one lump on return.
- **Better communication shortens the walk.** The comm range is `comm_range_tiles ×
  comm_range_tech_factor`; raising the factor widens the instant zone until a report is instant
  anywhere. Nothing raises the factor yet; that is the hook, not a second mechanism.

A report lands exactly as a returning scout's does: tiles promote to **Discovered**, never Active,
and the sighting enters the ledger with the turn it was **observed** beside the turn it **landed**
(§connections → "A report carries TWO turns"). So the host is drawn where it stood a walk ago, the
same as any remembered band. The issue's first wording, *"that band stays Seen"*, is superseded:
under the keystone it stays **known**, a runner's walk out of date.

#### Why the tie is not credited live (replaced)

The first cut credited the home band's edge toward the host every turn the party stood there,
whether or not any news had come home. Ray's playtest showed the defect: the tie read 25% after the
scout and **100% the moment the post arrived**, with nothing yet known of the host. Strength is how
well the people know the host, and freshness is clock 1 (`last_seen_turn`); a live credit made
strength current while the remembered position was a walk old. The live credit is deleted
(`ConnectionLedger::credit_contact`, `ContactsThisTurn::credit`), and a post raises its tie through
landed reports alone. See `.claude/rules/core_sim/connections.md` -> "A stationed party's reports".

#### The home band feeds them, abstracted

The party carries no larder. Its people's rations are part of the home band's ordinary consumption
every turn, from launch until they rejoin — supplies are assumed to reach them, and nothing walks
them there. This is the work-party rule (`work-party.md` → "The home band feeds its party") applied
to a detached party. **A short larder does not end the post.** Their mouths are in the home band's
meal, so a shortfall falls on the home band by the ordinary demographic rules, and the party stays.
Nothing is gained by walking them home; the player recalls them when they choose.

#### Who may host, and what ends a post

- **Any band the sender's people knows** (its own people, visible on the map, or held by an edge from any of its bands, live or parked), of any people. A splinter of your own is the
  plainest case: it is the band most likely to fade from you.
- **Another people's band requires that people's hospitality** (`FactionHospitality`). Your own
  bands never ask it, the same rule as moving between your own camps (`factions.md`).
- **A post ends**, and the party walks home and folds back, on any of: a recall; the host's people
  withdrawing their hospitality; the host band no longer resolvable; the party standing on the tile it was
  aiming at with the host nowhere in sight (`host_not_found`).
- **A party aims at what its people know.** A traveling party (a stationed party or a shipment)
  sets out toward the target's live tile when the sender knows where it is (the target is the
  sender's own people, or its tile is seen), and otherwise toward the `last_seen_position` of the
  `home -> target` connection. On the way it re-aims at the live tile only while its own people, or
  its own sight, tell it where the target is; it arrives only on a target it can see. A foreign band
  that moved on out of sight is therefore not found, and the trip ends (a shipment brings its cargo
  home) rather than the party homing on a position it could not know.
- **One-way.** The host takes no tie toward the sender from having them in its camp — a party is not
  a contact subject (§connections → "Subjects are resident bands only").

Not in this slice: espionage, improving relations, any other use of a stationed party, and the AI
driver issuing the order.

## See Also

- `docs/plan_early_diplomacy.md` — offers, goodwill and treaties built over this substrate (#233).
- `docs/plan_band_fission.md` — the arc that makes this necessary: a splinter that walks away is
  severed the turn it founds.
- `docs/plan_settlement_population.md` — §Migration and the supply network §Q4 re-founds.
- `.claude/rules/core_sim/campaign.md` — the supply network as built.
- `.claude/rules/core_sim/intensification.md` — the ladder engine §Q4 borrows.
- `shadow_scale_strategy_game_concept_technical_plan_v_0.md` — the peoples who meet and change each
  other.
