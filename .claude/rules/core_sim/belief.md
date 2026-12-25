---
paths:
  - "core_sim/src/belief.rs"
  - "core_sim/src/belief_config.rs"
  - "core_sim/src/connections.rs"
  - "core_sim/tests/gathering.rs"
  - "core_sim/src/data/belief_config.json"
  - "core_sim/src/systems/population.rs"
  - "core_sim/src/systems/labor.rs"
  - "core_sim/src/systems/fission.rs"
  - "core_sim/src/snapshot/capture.rs"
  - "core_sim/src/snapshot/population.rs"
  - "core_sim/src/wellbeing_config.rs"
  - "core_sim/src/data/wellbeing_config.json"
  - "core_sim/src/culture.rs"
  - "core_sim/src/sedentarization.rs"
  - "core_sim/src/sedentarization_config.rs"
  - "core_sim/src/data/sedentarization_config.json"
  - "core_sim/tests/belief.rs"
  - "core_sim/tests/belief_monument.rs"
  - "core_sim/tests/ritual_trickle.rs"
  - "core_sim/src/tile_improvement.rs"
  - "core_sim/tests/belief_culture.rs"
---

# Belief on a tile — a per-PLACE stock that never decays

Design of record: `docs/plan_civilization_steps.md` §"Belief is a property of a place" and §"The
first pulls are not productive" (issue #697). Engine: `core_sim/src/belief.rs` (the store),
`core_sim/src/belief_config.rs` (the lever), the deaths source in `systems/population.rs` and the
combat sites in `systems/labor.rs`. What belief DOES — the culture morale term (issue #699,
§"What belief does, through seams that exist") — is "The culture morale term" below; the other two
consumers (issue #701) are "The ancestor pull" and "Belief feeds the tether".

## Config files

| File | Purpose |
|------|---------|
| `src/data/wellbeing_config.json` → `culture` | `near_bonus` (**0.01**) — morale per turn a band gains at full strength (`r = 1`, within its own walking reach) of a saturated anchor; scaled by `r` through kin. PLAYTEST DIAL; validated finite and `>= 0` at parse |
| | `away_drag` (**0.02**) — morale per turn a band loses when nothing ties it to a saturated anchor (`r = 0`); scaled by `1 − r` through kin. PLAYTEST DIAL; validated finite and `>= 0` |
| | `belief_half_saturation` (**10.0**) — the belief at which the anchor weighs one half, in dead-equivalents: ten people's worth of ancestors. PLAYTEST DIAL; validated finite and `> 0` (it is the weight's denominator at zero belief). Loader `wellbeing_config.rs` (`CultureConfig`), env override `WELLBEING_CONFIG_PATH` |
| | `min_anchor_belief` (**1.0**) — the least belief a place must hold before a band adopts it as its anchor: one whole death's worth. Gates adoption only. PLAYTEST DIAL; validated finite and `>= 0` |
| | `relay_per_hop` (**0.5**) — how much of the reach each hop of kin relays: a band tied in through `n` bands of its own people is near at `relay_per_hop ^ n`. PLAYTEST DIAL; validated finite and in `[0, 1]`; `0` turns relaying off and reproduces the unrelayed term exactly |
| `src/data/belief_config.json` | `belief_per_death` (**1.0**) — belief added to the tile a band stands on, per person who dies there. At `1.0` the unit of belief **is** the dead-equivalent: a place reading `12` holds twelve people's worth of ancestors, and later sources are priced in that unit. Loader `belief_config.rs` on the shared boot seam (`config-loading.md`), env override `BELIEF_CONFIG_PATH`. No hot-reload kind. **There is deliberately no decay lever** |
| | `belief_per_gathering` (**1.0**) — belief added to the tile a gathering is held on, in the same dead-equivalents: one gathering is worth one death's ancestors. Validated finite and `>= 0` at parse (`0` switches the source off). PLAYTEST DIAL |
| | `improvement_belief` (**`[{ rung: "belief:monument", per_turn: 0.1 }]`**) — the belief a HELD tile improvement of each named rung credits to its own tile each turn, in dead-equivalents. A strict row (`deny_unknown_fields`, both keys required); `per_turn` finite and `> 0`; each `rung` is reconciled against the ladder at boot (`BeliefConfig::validate_improvement_belief`: it must exist, stand on a `tile` branch, be a rung something raises, and appear once). The engine names no rung, so any tile rung can be a source with a JSON edit. An empty list switches the source off (and is the serde default, since the engine cannot name the shipped rung). OPENING VALUE, PLAYTEST DIAL |
| | `ancestor_pull` (**`{ secular_devout: 0.3, traditionalist_revisionist: -0.3 }`**) — the signed offset each named culture axis takes at full tie (`s → 1`, `r = 1`). Keys are the `culture.axis.*` snake_case keys (`culture::culture_axis_key`, the one mapping); an unknown key or a non-finite value is a parse error; an axis not named takes no pull, so `{}` turns the pull off. PLAYTEST DIAL: at `0.3` a band stays under the `0.6` band soft divergence threshold on the pull alone |
| `src/data/intensification_ladder.json` → `knowledge` | `ritual_lesson_per_turn_at_full_tie` (**0.4**) — practice a people is credited per turn at full ancestor tie (`s x r = 1`), scaled by its strongest resident band's tie; `0` switches it off. PLAYTEST DIAL; validated finite and `>= 0`. Sibling of `ritual_lesson_per_gathering` (**4.0**) |
| `src/data/sedentarization_config.json` | `weights.belief` (**0.10**) and `references.belief` (**20.0** dead-equivalents) — the tether's belief input (see "Belief feeds the tether"); `weights.resource_density` went `0.20 → 0.10` to keep the weights summing to `1.0` |

## The store: `BeliefRegistry`

A resource keyed by tile, `RoadRegistry`'s shape: a `BTreeMap<(y, x), BeliefSources>`, so iteration is
row-major and the checkpoint observes an order rather than an accident. **Sparse** — only a tile
holding belief has an entry, so an untouched map checkpoints an empty map.

- **Belief is a PLACE's, not a faction's.** Nothing on the registry names a people. Whose dead lie
  there is not recorded; that they lie there is.
- **It is monotone.** Nothing subtracts from it and nothing decays it: an abandoned place keeps its
  dead, and a band that walks away leaves the stock where it accrued. The registry has no `remove` or
  `set`.
- **A tile holds three monotone stocks, one per source** — `BeliefSources { deaths, gatherings,
  improvements }`, each in dead-equivalents; the tile's belief is their sum (`BeliefSources::total`).
  The split exists so a client can say WHERE a place's belief came from.
- **`add(position, source, amount)` is THE seam every source writes through** — `BeliefSource::Deaths`,
  `Gatherings` and `Improvement` (the held monument, #692), all on the same seam. An `amount <= 0` is
  ignored, which is what keeps every stock monotone and the map sparse. `get(position)` answers the
  TOTAL (`NO_BELIEF`, `0.0`, where nothing has accrued), so every reader of belief is unchanged;
  `sources(position)` answers the three stocks, and `iter()` yields the total. A scenario's staged
  `belief` is credited to `Deaths` (a standing cemetery); its `belief_gatherings` and
  `belief_monument` keys credit the other two stocks through the same seam.
- **`credit_deaths(position, deaths, config)`** is the deaths source's one expression,
  `deaths × belief_per_death`, so no call site restates it.
- **`credit_gathering(position, config)`** is the gatherings source's, `belief_per_gathering`
  once, for the same reason.
- **`credit_improvement(position, per_turn)`** is the monument's, see "The monument source" below.

## The monument source: a held improvement adds belief to its own tile

Design of record: `docs/plan_civilization_steps.md` §"Belief is a property of a place" (#692).
`belief::advance_improvement_belief` runs in the Logistics chain right after
`advance_tile_improvements` (and the band pass, which shares the registry), so the turn's decay has
settled. For every tile improvement, in the registry's `(y, x, branch)` order, whose **held** rung
`belief_config.json` -> `improvement_belief` lists, it credits `per_turn` to the improvement's own tile
through `BeliefRegistry::credit_improvement` (-> `add`). Consequences, all falling out of the registry
rather than a rule: a half-built monument pays nothing (`partial_credit: on_completion` holds the rung
beneath until the meter tops out), a decayed one pays nothing, and the belief it already added stays
because the stock is monotone.

**The monument is an ordinary tile rung** (`belief:monument`, verb `raise`, `intensification.md` ->
"The tile kind"): built by builders joining the site's crew (`max_builders` 3) with 20 stone drawn from the band's own store as the meter
climbs, kept by a tile crew, decaying to `belief:gathering_ground` after its grace when unkept. Two
things are specific to it, both config: `site_requirement.min_belief` (**1.0**) - the tile must hold
belief, judged through `forage::rung_site_refusal` with the `BeliefRegistry` reading threaded in beside
the deposit capacity - and `unlock_knowledge: ritual`.

**Ritual is learned by gatherings.** `advance_connections` pays `knowledge.ritual_lesson_per_gathering`
(**4.0**, `intensification_ladder.json`) practice toward the `ritual` lesson (`lesson_costs.ritual`
**40.0**, so ten gatherings) to the people of EACH band in the gathering pair - a pair of one people
pays it once - through `LadderKnowledge::ledger_credit`, the seam the crafts' per-item lesson and the
rot-taught `storage` use (`belief::credit_ritual_lesson`; discovery id **2024**,
`start_profile_knowledge_tags.json`). `ritual` is filed on the knowledge screen under the standalone
branch `rites` in area `lore`. Tests: `core_sim/tests/belief_monument.rs`.

**Ritual is also learned, slowly, by living near the dead.** Gatherings dry up after the opening, so
`belief::advance_ritual_trickle` (Population stage, `.after(simulate_population)`, which stores the
turn's `last_belief_relay_hops`; `rot_band_larders` and the rest of the stage follow it) credits each
people `knowledge.ritual_lesson_per_turn_at_full_tie` (**0.4**, `intensification_ladder.json`; `0`
switches it off; validated finite and `>= 0`) x the strongest ancestor tie among its RESIDENT bands,
through `belief::credit_ritual_practice` -> `ledger_credit`, the seam a gathering uses. The tie is
`CultureConfig::ancestor_tie` (`s x r`, read as `culture::band_ancestor_pulls` reads it); a band
with no anchor, or none reached by kin, ties at 0. **MAX across a people's bands, never the sum**:
parking more bands by one grave does not multiply the lesson. The ledger clamps, so a people that
already knows ritual is credited harmlessly. **Why the saturating curve**: `s = b / (b + half)`
means one famine's burials barely move the tie, so no single catastrophe teaches ritual in a turn;
ten dead at the anchor with the band on it (tie 0.5) pays 0.2 practice a turn (100 turns of the
20-practice cost), a deep cemetery approaches 0.4. Tests: `core_sim/tests/ritual_trickle.rs` (credit
proportional to tie, unreached and anchorless pay nothing, max not sum, lever 0).

**Messengers is ritual's sibling**: the same standalone branch `rites` / area `lore`, the same
`ledger_credit` seam and `lesson_costs` entry (`messengers` **80**, discovery id **2025**,
`messengers::MESSENGERS_DISCOVERY_ID`), learned by keeping far kin in touch and by deliveries between
kin rather than by gatherings or the dead. It gates nothing here; what it unlocks (a longer kin
relay, a slower tie drain, a wider free supply link reach) is `connections.md` -> "Messengers".

## The deaths source: where the band STANDS, never its home

The dead are buried where the band is, so every credit goes to `cohort.current_tile`'s position, not
`cohort.home`. The two differ whenever a band is travelling, and crediting home would let a band
accrue a cemetery at a place it has left.

| Site | Counts? | What is credited |
|---|---|---|
| `simulate_population` — starvation, temperature and old age | **yes** | `DemographicFlows::total_deaths()`, the turn's **fractional** death total — not the whole-person `died` events. Belief is a continuous stock, so a third of a person three turns running is one death's worth, and a band with no `BandId` or flow carry still buries its dead |
| `settle_hunt_band_side` — a resident band's own hunt, both rungs (range arm and pen tend), worked from the band's own range | **yes** | the people actually lost, at the band's tile |
| `settle_hunt_band_side` — the same hunt or tend carried out by a far **work party** (`work-party.md`) | **no** | the party fights at the herd, away from where the band stands — the expedition's reason. Its workers stay the band's; only where they died decides the credit |
| `battle::resolve_battles` — a raid on a resident band | **yes** | the people actually lost, at the band's tile; the pack came to the band, so the band's tile is where they died |
| `advance_expeditions` — a detached party's raid (`Deny`) or a scout's roadside kill | **no** | those people died at the party's position, not where the band stands |

**"Actually lost" is `apply_combat_casualties`' return value**: the removal floored at the working
bracket that was there. A fight asking for more dead than the band holds credits only the bracket.
The two labor sites pass `systems::labor::BeliefSink` — the band's position, the registry and the
config — so the hunt seam names one place its dead go rather than taking three loose arguments.

## The gatherings source: two bands meeting after having been apart

Design of record: `docs/plan_civilization_steps.md` §"The gathering is detected, not commanded"
(issue #698). Nobody commands a gathering; `connections::advance_connections` detects one and the
place it happened on gains belief.

**What a gathering is.** A **mutual** band-to-band sighting this turn — `a→b` AND `b→a` both live
sightings — between two bands that have **not met since their tie last parked**. Two things make a
pair "already met", both read **before** any of the turn's contacts is folded in, so the first
directed edge of a pair to be refreshed cannot make the pair look tied to the second:
- **`ConnectionLedger::met`** holds the pair (unordered, low id first): a gathering fired for it and
  its tie has not parked (strength at or below `NO_TIE`) since. Each turn first prunes every pair
  whose tie is no longer live, so bands that drifted apart and found each other again gather again.
- **The tie is live in BOTH directions** — each band already holds the other through news (kin
  relay, an expedition's report), so they have not been apart.

A tie live in only **one** direction blocks nothing: that is a one-way glimpse, and it must not
swallow the meeting that follows it. Edges are directed, so the pair is deduplicated on its UNORDERED
bands: one pair is at most one gathering a turn, and a pair that camps together is in `met` and never
re-fires. Bands of one people count as well as bands of different peoples.
`metrics.connections_formed` is untouched.

> **One-way sight is watching, not meeting.** Sight is asymmetric — a large camp is seen from
> further away, terrain and elevation differ per observer — so one band can see another that does
> not see it back. That still forms or refreshes the seer's tie, but it is **no gathering**: no
> belief, no ritual lesson, no `GatheringLedger` count, no line. It used to count, and both peoples
> were told: in playtest a foreign band watched a fresh splinter from eleven tiles off and the
> player's Telling narrated *"we sat with them"* about a people its band had never seen. And a glimpse
> must not swallow the meeting it precedes: the band that is seen first usually comes close enough
> to see back a turn later, which is why a one-way edge never counts as "already met"
> (`a_glimpse_does_not_swallow_the_mutual_meeting_that_follows`).

**The world's opening sightings are a gathering; a later-founded band sees only where it started.**
Bands in sight of each other when the game starts met "at turn 0": on the world's first resolved turn
(`SimulationTick` reads `0`, the `OPENING_TURN` constant in `connections.rs`; `advance_tick` runs in
`Snapshot`, behind the turn) the founding-turn skip does not apply, so those pairs hold a gathering.
On any later turn a band in its first turn (`age_turns <= 1` at the Visibility pass, since
`simulate_population` bumps it first) holds no gathering with a band **its people already knew**:
another resident band of its people (the parent it split from, a sibling) held a live tie to that band
before this turn's contacts were folded in (`connections::saw_where_it_started`). That is the camp it
was born into. **A band its people had never met is a meeting**, founding turn or not: a split's child
that is first to see a stranger people announces it. The ties still form that turn, so they are live
afterwards and do not fire later while the bands stay in contact; a re-meeting after the tie parks
fires as usual. `age_turns` is existing cohort state, so no new checkpoint field.

> **Why the skip was narrowed.** It used to skip every pair with a founding-turn band. In a playtest
> two turn-1 splits were a people's first bands to see three other peoples, on their founding turn,
> and the skip swallowed all three first contacts. With the tie formed they could never fire later,
> so the player was never told.

**Only a live sighting counts.** `ContactsThisTurn::record` is the sight sweep's entry and marks the
edge as a live sighting; an expedition's report goes through `record_report`, which refreshes the tie
the same way but never marks it. A report can be about a band nowhere near the reader, so it is
never two bands meeting.

**Where it is credited: the larger band's standing tile.** The gathering is held at the
`current_tile` — never `home` — of the band with the greater `cohort.size`; equal sizes go to the
lower `BandId` (a stable id, never entity order). The larger band is the one the smaller came to: a
big camp is a place people can gather, and the smaller band walking up to it is the visit. The
credit is `BeliefRegistry::credit_gathering`, `belief_per_gathering` once, through the same `add`
seam as the dead.

**Who is told.** One `CommandEventKind::GatheringHeld` (`"gathering_held"`) line per participating
people — one line when both bands are of one people — filed under that people, tagged `.with_band`
with the OTHER band, the one the reader met (a same-people pair, told once from its lower band, names the
higher), because that is the band the turn orb's row jumps to; label `A gathering`, detail
`<own band's name> met <other band's name> at (x, y).` for a same-people pair and
`<own band's name> met <other band's name> of the <other people's name> at (x, y).` across peoples
(the pair is named from each people's own side; a band with no `BandName` reads as `Band <id>`; the
people name is `FactionNames`', falling back to `Faction N`). **The people is named because band
names are unique only within a people** (`band-names.md`): a foreign band can share a name with one
of the reader's own, and the bare line then read as the player's own two bands meeting. Both sides
saw each other, so each is told; fog does not gate it.

**The Telling.** `GatheringLedger` (`connections.rs`) holds a cumulative per-people count of
gatherings; it is checkpoint state (`SimState::gatherings`, `SAVE_FORMAT_VERSION` 52, classified in
`sim_state_coverage.rs`). The signal `gatherings.held_this_turn` is its diff against last turn's total
(`telling.md`), and the `belief.gathering_held` beat rides it.

Pinned by `tests/gathering.rs`: a first meeting credits the larger band's tile once; bands in sight
at world start hold a gathering on the opening turn (tick `0`, founding ages and all); a band
founded after the opening turn holds none on its founding turn with a band its people already knew,
and does hold one with a people its own had never met; a gathering is held where the band
stands, not its home; a pair that stays in contact does not re-fire; a pair whose
tie parked and re-meets fires again; a glimpse followed by a mutual sighting fires once, on the
mutual turn; a same-people pair fires and is told once; an expedition report
does not fire; a size tie goes to the lower band id; each people's line carries the band it met and its
own wording; `belief_per_gathering` scales the credit; the Telling's beat lands once; a one-way
sighting forms the tie but holds no gathering, on the opening turn too; a cross-people line names
the other people and a same-people line does not.

## The culture morale term — near / far from the ancestors

Belief's first consumer: a Layer-1 morale contributor (`MoraleContributions::culture`,
`MoraleFactor::Culture`) computed in `simulate_population` beside terrain, climate and unrest.

### Each band remembers ONE place: its anchor

`PopulationCohort::belief_anchor: Option<UVec2>` — the strongest belief tile the band has stood
within walking reach of. **The band holds it, not the registry**: belief stays ownerless (nothing on
the registry names a people), and which place a band counts as its ancestors' is a fact about the
band. It is a tile **position**, not an `Entity`, so the checkpoint carries it inside the cohort with
no remap (`BandRecord::cohort`; `SAVE_FORMAT_VERSION` 24). It is published, with the ground near it,
so a player told "far from the ancestors" can find where they are — see "On the wire and in the
checkpoint".

Each turn, before morale is computed, `refresh_belief_anchor` (`systems/population.rs`) walks the
sparse registry and takes every tile within walking reach of where the band **stands**
(`current_tile`, never `home` — the deaths source's reason) that holds at least
`culture.min_anchor_belief` (one whole death's worth). The strongest such tile replaces the
anchor only when it holds **strictly more** belief than the anchor holds now (`registry.get(anchor)`;
no anchor holds `NO_BELIEF`). Ties keep the existing anchor; among equal candidates the first in the
registry's row-major order wins. Because belief is monotone, the anchor's own value never falls, so
an anchor only ever moves to a stronger place.

**A place qualifies only once it holds one whole death's worth.** The deaths source credits the
turn's FRACTIONAL deaths every turn, old age included, so the tile a band stands on reads above zero
after its first turn. Without the line, "strictly more than the anchor holds" against a band holding
nothing adopted that tile at once — every band carried an anchor, and the map an urn, on its start
tile after two quiet turns. The line gates **adoption only**: accrual is unchanged, so a tile can
still read under one dead on its card, and the reach region and the anchor on the wire follow the
anchor (no anchor, no region).

**A stranger's cemetery is not yours.** A band that has never stood within reach of any belief has
no anchor and no term, however much belief lies elsewhere on the map.

### "Within reach" is the migration walk test, road-aware

`supply::WalkReach::within` is the one test of how far a band's people walk:
`hex_distance − road_bonus <= migration.base_reach`, the road bonus being
`supply::free_pooling_reach_tiles − reach_tiles` (the work party's walk seam). It has two readers —
`advance_population_migration` (is a destination near enough to move camp to) and the culture term
(is the band near enough to its dead) — so a paved road lengthens how far a band can stand from its
ancestors exactly as it lengthens how far its people will move. One lever, `base_reach`; there is no
second radius. A pair inside plain reach is never traced, and a pair past
`base_reach + (max_route_reach_tiles − reach_tiles)` is out without a trace. `simulate_population`
builds it from `WalkReachInputs` (roads, supply config, route ladder, tile registry), and every
reader constructs it through the one `WalkReach::for_people`.

### Kin relay the reach

A band of the SAME people standing within walking reach of a band that is near is itself near, at
`relay_per_hop` (0.5) per hop; each further hop multiplies by it again, with no cap — the strength
dies out. The relay strength `r` toward a band's OWN anchor is `relay_per_hop ^ hops`: `1` direct,
`0.5` one hop, `0` unreached.

**`core_sim/src/belief_relay.rs` is the one search**, `resolve_belief_relay`. For each people and
each distinct anchor any of its bands holds, a breadth-first search over that people's resident
bands: hop 0 is every band with `walk.within(roads, its standing, anchor)` — the direct test — and a
band joins at hop `h + 1` when `walk.within(roads, its standing, a hop-h band's standing)` (standing
tile first, the term's argument order). A relayer need not hold that anchor itself. The input is
ordered by `relay_order_key` (`BandId`, then entity), and `simulate_population` and the capture both
call it.

**What is guaranteed to agree, and what is not.** The hop count and the term come from ONE search on
the same turn: `simulate_population` stores the count it priced the term from on the cohort
(`PopulationCohort::last_belief_relay_hops`, beside `last_morale_contributions`), and the frame
publishes that stored count. It runs before `advance_band_movement` and
`advance_population_migration`, so a recount at capture on the moved positions would contradict
`moraleCulture` on any turn a band or its kin walk — which is why nothing recounts it. The drawn
regions answer a different question — where could this band walk NOW and be near or tied in — so
they are the same test applied to the frame's positions, struck at capture.

- **Same people only.** Another people's band beside you is not kin. Crossing between peoples belongs
  to the single neighbour-mixing system #765 calls for — culture, belief and later quantities
  spreading between neighbouring bands through one sim system — and `belief_relay.rs` is its first
  special case.
- **Resident bands only.** A detached party (no `ResidentBand`) is not a camp a band is tied in
  through — `simulate_population`'s own filter, and the capture's `resident_bands` query.
- **Relaying is never adoption.** A band reaches only toward an anchor it already holds; adoption
  stays direct (`refresh_belief_anchor`). A band with no anchor has no term, however near its kin.

`simulate_population` runs it in a pre-pass (`resolve_culture_terms`, beside
`resolve_breeding_ceilings`): refresh every band's anchor, then one relay search, then price every
band's term — all before any of the turn's deaths are credited, so no band's term depends on query
order.

### The formula

With `b = registry.get(anchor)`, `s = b / (b + belief_half_saturation)`
(`CultureConfig::anchor_weight`, a saturating `[0, 1)` weight: one death's worth barely registers, a
great cemetery approaches the full term) and `r` the relay strength:

```text
culture = s × (r × near_bonus − (1 − r) × away_drag)
```

| Band | `r` | `culture` |
|---|---|---|
| anchor within walking reach of where it stands | `1` | `+near_bonus × s` |
| tied in through `n` bands of kin | `relay_per_hop ^ n` | the blend |
| reached by no chain | `0` | `−away_drag × s` |
| no anchor | — | `0` |

The blend softens the drag as well as the bonus: a band one hop out is half near and half away. At
`r = 1` and `r = 0` it is exactly the two unrelayed values, and `relay_per_hop = 0` reproduces the
unrelayed term. The drag does not grow with distance. A band whose standing tile cannot be resolved
keeps its anchor, relays nothing and contributes `0`.

`MoraleCause::Culture` (wire `4`) names it when it is the dominant negative contributor; the
tie-break order is Terrain ≥ Climate ≥ Unrest ≥ Culture (`MoraleContributions::contributions`).

### Who inherits the anchor

- **A fission daughter inherits its parent's anchor** — the same people, the same dead. The split's
  `cohort.clone()` carries it and `split_band_from_parent` deliberately does not reset it.
- **Migration into an existing band leaves the destination's anchor unchanged**: the people join a
  band, and the band's memory is the band's.
- **Every other cohort starts `None`**: the opening bands at worldgen, and a detached party
  (`belief_anchor` cleared at launch — a party keeps no morale of its own).

## The cohesion morale term — a band too big to hold together

**A band can only hold together at about 150 people** — past that, not everyone knows everyone
(Dunbar). Above its ceiling its morale falls and unhappy people drift off to a smaller band of their
own people; with no such band, splitting it is the player's remedy. **Belief on the tile it stands
on lets it grow bigger and still hold together** — shared dead and a sacred place give people a
reason to stay one group. That is the step from band to tribe (issue #700,
`docs/plan_civilization_steps.md` §"Cohesion is a property of a group").

**What it is NOT: a limit on how many people a tile holds.** Two bands of one people on one tile
each answer to their own ceiling and never add together; a tile's capacity (housing, sanitation) is
#277's per-hex cap, a different lever on a different unit.

Belief's second morale consumer: a Layer-1 contributor (`MoraleContributions::cohesion`,
`MoraleFactor::Cohesion`) computed in `simulate_population` beside culture.

- **The unit is one RESIDENT band** (`ResidentBand`, the filter `simulate_population` uses); a
  detached party reads `0`.
- **Head-count** is the band's fixed-point total at the turn's OPENING rounded once
  (`Scalar::to_u32`, the `size` rounding), read in the pre-pass `resolve_cohesion_terms` before any
  death, birth or belief write — so no band's term depends on query order.
- **Ceiling** `= base_ceiling + belief_lift × s`, `s = b / (b + belief_half_saturation)` with `b` the
  belief on the tile the band STANDS on (`current_tile`, never `home`) — `CohesionConfig::ceiling`.
  Cohesion's half-saturation is its own lever, not culture's.
- **Term** `= −drag × max(0, headcount − ceiling) / ceiling` (`CohesionConfig::term`); `0` at or
  under the ceiling; no cap (morale already clamps to `[0, 1]`).
- **There is no hard cap and no migration rule of its own**: the term lowers morale, and
  discontent-driven migration (`advance_population_migration`) carries the leavers. Births are not
  stopped (that is the inbreeding ceiling's job), and the breeding shed is untouched.
- `MoraleCause::Cohesion` (wire `5`) names it when it is the dominant negative contributor;
  tie-break order Terrain ≥ Climate ≥ Unrest ≥ Culture ≥ Cohesion.
- **Parked for publication** on `PopulationCohort::last_cohesion` (`CohesionReading { headcount,
  ceiling }`, ceiling rounded), the way `last_belief_relay_hops` is; reset on a fresh splinter and a
  party launch. The frame publishes what was priced and never recounts — the published `size` is
  END-of-turn, so the readout quotes `headcount`, not `size`, to reproduce the term.
- **Wire** (appended last on `PopulationCohortState`): `moraleCohesion:long` (fixed point),
  `cohesionHeadcount:uint`, `cohesionCeiling:uint`. Not on the redaction allow-list, so a foreign
  row reads `0`. Native dict keys `morale_cohesion`, `cohesion_headcount`, `cohesion_ceiling`.
  `SAVE_FORMAT_VERSION` 58.

| Lever (`wellbeing_config.json` → `cohesion`) | Opening value | Validated |
|---|---|---|
| `base_ceiling` | **150.0** — the band size that holds together with no belief underfoot (Dunbar) | finite, `> 0` |
| `belief_lift` | **150.0** — people a saturated tile adds | finite, `>= 0` (`0`: belief lifts nothing) |
| `belief_half_saturation` | **20.0** — dead-equivalents at which the lift is half | finite, `> 0` |
| `drag` | **0.2** — morale per turn lost per 100% over the ceiling | finite, `>= 0` |

`base_ceiling` sits beside the inbreeding ceiling (`demographics_config.json` → `lineage`,
`founding_lines` 8 × `people_per_line` 19 = 152) on purpose — both are the video's ~150, on two
units (a people vs one band) — but the two are separate levers and retuning one does not move the
other. All four are OPENING VALUES and PLAYTEST DIALS, each a row under Wellbeing in the client's
`tuning_manifest.json` (a lever reaches the Workbench only through a manifest row). Tests: `core_sim/tests/cohesion.rs`.

## The ancestor pull — belief moves the culture axes

Honouring the dead pulls a band's OWN culture layer toward **Devout** (`SecularDevout`, positive is
devout) and **Traditionalist** (`TraditionalistRevisionist`, NEGATIVE is traditionalist). Issue #701;
design in `docs/plan_civilization_steps.md` §"What belief does, through seams that exist".

**The tie.** `tie = s × r` — the two factors the culture morale term already prices. `s` is
`CultureConfig::anchor_weight` of the belief on the band's anchor; `r = relay_per_hop ^ hops`, `0`
when no chain reaches the band. Both come from what the band already stores
(`PopulationCohort::belief_anchor`, `last_belief_relay_hops` decoded by
`belief_relay::hops_from_wire`): no new search and no new cohort field. `r`
is computed in ONE place, `CultureConfig::relay_strength`, and `CultureConfig::ancestor_tie` is `s × r`
on top of it; the morale term and the pull both call them, so the formula is not stated twice. With
no anchor the tie is `0`. The hop count is the one `simulate_population` priced the morale term from
(it runs after the culture pass in the same turn), so the pull lags the relay by the one turn the
cohort field holds.

**The pull.** `pull[axis] = tie × ancestor_pull[axis]`, built per resident band by
`culture::band_ancestor_pulls` inside `reconcile_culture_layers` and handed to
`CultureManager::reconcile` as a `BTreeMap<u64, [Scalar; 15]>` keyed by the band's culture owner key.
A band absent from the map takes no pull (a band with no tie, or whose lever names no axis, is left
out rather than given zeros). `reconcile` passes the entry through the same extra-offset
slot `resolve_against` gives influencer resonance — it is NOT influencer resonance (bands still have
no channel of their own for that) — so the band layer's target is `parent + modifier + pull`.

**Why a stateless target offset.** The band's elasticity already supplies the lag, so nothing
accumulates: a band that walks away from its dead (`r → 0`) relaxes back to its province at the band
scope's elasticity, and a band that returns is pulled again. An accumulating drift would need its own
state, its own checkpoint, and its own decay lever. (What IS stored is only the map the last reconcile
applied, `CultureManager::applied_band_pull` — a record for the wire, never read back into the layer.) Gatherings and a held monument add
belief through `BeliefRegistry::add`; they raise `s`, and so the pull, with no further code.

**Where it shows.** The faction's `culture.axis.secular_devout` / `…traditionalist_revisionist`
Telling signals read the population-weighted rollup of the band layers
(`CultureManager::faction_trait_average`), so a people tied to its dead reads more devout and more
traditionalist to The Telling's `when` / `gloss` / stance calls with no further wiring.

## Belief feeds the tether

`sedentarization_tick` takes a fifth input, **belief**: per faction, the population-weighted mean over
its resident bands of `clamp(belief at the band's STANDING tile / references.belief, 0, 1)`. The
standing tile is `current_tile`, never `home` — the same rule as the deaths source — so a band
beside its dead (not on them) adds nothing and a band that walks off loses the term. `weights.belief`
(**0.10**) and `references.belief` (**20** dead-equivalents) are in `sedentarization_config.json`;
the weights sum to `1.0` after `resource_density` fell `0.20 → 0.10` (the map-wide baseline, identical
across factions, so the input that differentiates least). `SedentarizationEntry::belief_points` keeps
the input's raw points this turn (`100 × weights.belief × belief_norm`, before the EMA) so the client
can show how much of the tether is the dead; it is checkpointed with the score. The rest of the score
is in `campaign.md` §Sedentarization.

## On the wire and in the checkpoint

- **`TileState.belief:float`** (appended on `snapshot.fbs`'s `TileState`) carries the registry's
  total for every tile, read in the capture's one tile sweep beside graze. It is in
  `TileState::same_published_state` at the hundredths every other float uses, so a tile whose belief
  moved rides the next delta. Belief is not fog-gated, which is graze's arrangement.
- **Per-source and sacred-ground fields**, appended last on `TileState`: `beliefFromDeaths`,
  `beliefFromGatherings` and `beliefFromMonument` (the three stocks; their sum is `belief`), and
  `beliefWeight` — `CultureConfig::sacred_weight(belief)`: the band's own saturating `anchor_weight`
  when the tile's belief reaches `culture.min_anchor_belief`, else `0`. It is the client's gate for
  "is this sacred site" and its strength-bar value, so the client restates neither the formula nor
  the adoption line. It is derived at capture from live config and is not checkpointed. All four are
  in `same_published_state` at hundredths and are not fog-gated.
- **`SimState::belief`** carries the registry whole (per-source); a restore inserts it back. It is
  state, not derived, for the road's reason: nothing can rebuild it. The per-source shape is
  `SAVE_FORMAT_VERSION` 78.
- Classified in `sim_state_coverage.rs` — `BeliefRegistry` as sim state, the config handle and
  metadata as config resources.
- **`PopulationCohortState.moraleCulture:long`** (appended last on the table, fixed-point like its
  `moraleSettling/Terrain/Climate/Unrest` siblings) carries the band's culture contribution;
  `moraleCause` `4` is Culture.
- **The band's own culture and the pull on it** (issue #701), appended last on
  `PopulationCohortState`: `cultureTraits:[float]` — the band's own culture layer's resolved values,
  15 entries in `CultureTraitAxis::index()` order (Rust `culture_traits: Vec<f32>`); and
  `cultureAncestorPull:[float]` — `tie × ancestor_pull[axis]`, the offset the last reconcile applied
  to that layer, same order (`culture_ancestor_pull: Vec<f32>`). Each is empty when absent (no layer;
  no pull). Own bands only: a foreign redacted row takes the defaults. **The pull is read from
  `CultureManager::applied_band_pull`, not recomputed at capture**: `simulate_population` moves
  anchors, hop counts and belief AFTER the reconcile, so a recompute off the cohort would be NEXT
  turn's pull, not the one the layer was given. The map is therefore checkpointed
  (`CultureManagerCheckpoint::applied_band_pull`), so a restored world publishes the frame an
  uninterrupted one would. A changed pull rides the delta by `PopulationCohortState`'s derived
  `PartialEq`.
- **`SedentarizationState.beliefPoints:float`** (appended last) — `SedentarizationEntry::belief_points`,
  the belief input's raw pre-EMA points, `0` when no band stands on belief. `SedentarizationEntry`
  is in `SimState`, so adding it bumped `SAVE_FORMAT_VERSION` to 27. The table's other four inputs
  ride beside it as `domesticationPoints`, `surplusPoints`, `landPoints` and `populationPoints`
  (`campaign.md` §Sedentarization); the five sum to the raw score.
- **The anchor**: `hasBeliefAnchor:bool` gating `beliefAnchorX` / `beliefAnchorY:uint` (`0,0` with no
  anchor — the `isTraveling` / `travelTargetX/Y` idiom on the same table).
- **The anchor's strength**: `beliefAnchorWeight:float` — `CultureConfig::anchor_weight` of the belief
  at the anchor, the saturating `b / (b + belief_half_saturation)` in `[0, 1)`; `0` with no anchor.
  Derived at capture from the live config and registry (not checkpointed), own bands only (the
  redacted foreign row leaves it at default), so the client draws a strength bar without restating
  the formula.
- **The reach region**: `beliefReachX` / `beliefReachY:[uint]`, zipped and row-major (the
  `pendingRevealX/Y` idiom) — every tile a band could stand on and still count as near its anchor.
  **It is the same test the term runs, not a second rule**: `WalkReach::region_around(roads, anchor)`
  keeps exactly the tiles `t` for which `within(roads, t, anchor)` holds, standing tile first, and
  scans only the hex disk of `WalkReach::max_reach_tiles` (`base_reach` plus the widest road bonus,
  the same bound `within` refuses past). Standing inside it a band is direct (`r = 1`,
  `+near_bonus × s`); outside it the band reads the blend if its kin tie it in (the relayed region
  below) and `−away_drag × s` if nothing reaches it. Empty with no anchor.
- The anchor and both regions are **derived at capture** (`snapshot/capture.rs` builds one
  `WalkReach` per capture from the
  live configs and the live roads) and never checkpointed — the anchor itself rides the cohort. Both
  live on `PopulationCohortState`, whose delta comparison is its derived `PartialEq`, so a road built
  or an anchor moved rides the next delta. A foreign band's redacted row publishes neither (the
  allow-list redaction defaults them).
- **The relay**: `beliefRelayHops:ubyte` — the hop count `moraleCulture` was priced from, published
  off `PopulationCohort::last_belief_relay_hops` (per-turn derived telemetry like the morale
  contributions; it rides the cohort into the checkpoint, `SAVE_FORMAT_VERSION` 25). `0` direct (and
  `0` with no anchor; read `hasBeliefAnchor`), `n` reached through `n` bands of kin, **`255`
  unreached** (`sim_schema::BELIEF_RELAY_UNREACHED`: an anchor is held and no chain reaches it); a
  chain longer than `254` publishes `254` (`BELIEF_RELAY_MAX_HOPS`). One encoding,
  `belief_relay::wire_hops`. A split's daughter and a launched party start at `0`.
- **The relayed region**: `beliefRelayReachX` / `beliefRelayReachY:[uint]`, zipped and row-major —
  every tile NOT in the direct region from which this band would be tied in through its OTHER kin:
  the union of `region_around(relayer)` over every band the anchor's reach gets to **with this band
  left out of the search** (`BeliefRelay::relayers_without`). Leaving the band out is what makes the
  region a statement about where it could walk: a band cannot relay to itself, nor through bands
  reached only through it. Derived at capture from the same search on the frame's positions, never
  saved; own bands only.

## Tests

| Test | Claim |
|---|---|
| `belief::deaths_on_a_band_away_from_home_credit_the_tile_it_stands_on` | a starving band off its home credits the tile it stands on and leaves home's belief unchanged |
| `belief::belief_never_decays_after_the_band_walks_away` | five full turns after the band leaves, the place reads exactly what it held |
| `belief::belief_per_death_scales_the_accrual` | the same deaths at a doubled lever credit twice the belief |
| `belief::a_tiles_belief_is_on_the_frame_and_a_change_produces_a_tile_delta` | on the encoded envelope and on the stream's tile delta |
| `belief::belief_round_trips_the_checkpoint_and_the_save` | `SimState` capture → restore, and the save payload |
| `belief::deaths_a_gathering_and_a_monument_land_in_their_own_stocks_and_sum_to_the_total` | the three credit seams each fill their own stock, and `get` is their sum |
| `belief::the_frame_carries_each_source_and_the_sacred_ground_weight` | on the encoded envelope: the three source fields sum to `belief`; `beliefWeight` equals `anchor_weight` at/above `min_anchor_belief` and is `0` below it |
| `belief::per_source_belief_round_trips_the_checkpoint_and_the_save` | each stock survives checkpoint restore and the save payload |
| `battle_camp::a_battles_dead_credit_belief_to_the_tile_the_band_stands_on` | a battle credits the lost head-count at the band's tile, not its home |
| `raiding_party::a_raiding_partys_dead_credit_no_belief` | a lethal raid by a detached `Deny` party leaves the registry untouched (with a liveness assertion that people died) |
| `labor_yield_tests::a_resident_hunts_dead_credit_belief_to_the_tile_the_band_stands_on` | the hunt seam credits the band's tile, and only the people actually lost |
| `belief_culture::a_band_within_reach_of_belief_gains_near_bonus_times_its_weight` | a band standing within reach of a belief tile anchors to it and gains exactly `near_bonus × s` |
| `belief_culture::a_band_beyond_reach_of_its_anchor_loses_away_drag_and_names_culture` | walked beyond reach with no kin to tie it in (`r = 0`) it keeps the anchor and gains `−away_drag × s`; with the drag dominant the turn's cause is Culture, wire `4` |
| `belief_culture::a_band_that_never_stood_near_belief_has_no_anchor_and_no_term` | the stranger's-cemetery guard: belief out of reach leaves no anchor and a zero term |
| `belief_culture::a_road_brings_a_just_out_of_reach_anchor_into_reach` | a tile one step past `base_reach` is out of reach with no road and in reach over a laid trail |
| `belief_culture::the_anchor_moves_to_a_stronger_tile_but_not_an_equal_one` | an equal tile earlier in row-major order does not take the anchor; a stronger one does |
| `belief_culture::a_fission_daughter_inherits_the_anchor` | the splinter carries its parent's anchor |
| `belief_culture::the_anchor_round_trips_the_checkpoint_and_the_save` | `SimState` capture → restore, and the save payload's `BandRecord` |
| `belief_culture::the_culture_contribution_is_on_the_encoded_snapshot` | `moraleCulture` on the encoded envelope equals the cohort's contribution |
| `belief_culture::fractional_deaths_on_the_start_tile_do_not_anchor_the_band` | the reported bug: two quiet turns leave the start tile holding a fraction of a death, and the band has no anchor, no term, no anchor on the wire and no region |
| `belief_culture::a_place_is_adopted_only_once_it_holds_one_whole_death` | a place at 0.9 in reach gives no anchor and a zero term; at 1.0 it is adopted |
| `belief_culture::min_anchor_belief_scales_the_adoption_line` | at a lever of 3.0, a place holding 2.0 is refused and one holding 3.0 is adopted |
| `belief_culture::the_anchor_and_its_reach_region_are_on_the_encoded_snapshot` | the anchor's tile and its gate on the envelope; the region holds the anchor and the band's own tile and not a tile past `base_reach` |
| `belief_culture::a_band_with_no_anchor_publishes_an_empty_region` | no anchor: the gate is off, `0,0`, and the region is empty |
| `belief_culture::a_road_brings_a_just_out_of_reach_tile_into_the_published_region` | a tile one step past `base_reach` joins the region only once a road connects it, and the change rides the delta |
| `belief_culture::the_published_region_agrees_with_the_term_at_every_tile` | with a road bending the region, a band on every published tile reads near and on every bordering tile reads away |
| `belief_culture::a_band_within_reach_of_a_near_kin_band_is_near_at_half_strength` | A direct reads `w × near`; B, beyond the anchor but within A's reach, reads `w × (0.5 × near − 0.5 × away)` |
| `belief_culture::a_three_band_chain_reads_a_quarter_at_its_end` | the third band of a chain reads `r = 0.25` |
| `belief_culture::another_peoples_band_relays_nothing_either_way` | a rival band beside A is not reached through A, and a home band beyond the rival is not reached through it |
| `belief_culture::a_detached_party_does_not_relay` | a cohort with no `ResidentBand` between A and a kin band ties it in to nothing |
| `belief_culture::relay_per_hop_zero_reproduces_the_unrelayed_term` | at `relay_per_hop = 0` the direct band reads `w × near` and the kin band `−w × away` |
| `belief_culture::a_band_does_not_adopt_a_place_through_kin` | an anchorless band within reach of a near kin band gains no anchor and no term |
| `belief_culture::the_relay_hops_and_region_are_on_the_encoded_snapshot` | on the envelope: A `0`, B `1` with its own tile in a relayed region disjoint from the direct one, a far kin band `255` |
| `belief_culture::the_published_hop_count_is_the_one_the_term_was_priced_from` | B, one hop out, walks into direct reach during the turn: the encoded frame publishes hops `1` beside the one-hop blend in `moraleCulture`, not the `0` a recount on its new tile would give |
| `belief_culture::the_published_relayed_region_agrees_with_the_term_at_every_tile` | a kin band on every published relayed tile reads `r > 0`, and on every bordering tile outside both regions `r == 0` |
| `belief_relay::tests::*` | the search on its own: a chain halves per hop, another people relays nothing, an anchorless band reaches nothing, a band is not its own relayer |
| `labor_allocation::a_far_work_partys_hunt_dead_credit_no_belief` | a party posted past `band_work_range` loses people and the registry stays empty — neither the camp nor the herd tile gains belief |
| `belief_culture::a_band_tied_to_its_dead_sits_more_devout_and_more_traditionalist` | a band tied to a saturated anchor, after 60 culture turns, is above its unanchored twin on Devout and below it on `TraditionalistRevisionist` by more than a named floor |
| `belief_culture::an_anchored_band_reached_by_no_chain_gets_no_pull` | a band holding an anchor no chain reaches (`r = 0`) reads exactly its unanchored twin |
| `belief_culture::one_hop_of_kin_gets_half_the_pull_of_a_direct_band` | the one-hop band's gap over the pull-off world is `relay_per_hop` times the direct band's |
| `belief_culture::an_empty_ancestor_pull_reproduces_the_unpulled_culture` | `ancestor_pull: {}` with an anchor held equals the no-anchor culture exactly |
| `belief_culture::the_secular_devout_signal_rises_for_a_faction_tied_to_its_dead` | the `culture.axis.secular_devout` sample The Telling records rises when every band is tied to its dead |
| `belief_culture::belief_underfoot_raises_the_sedentarization_score_and_belief_beside_does_not` | belief on every band's standing tile adds exactly `(1 − smoothing) × 100 × weights.belief` on the first tick; belief on a tile beside adds nothing |
| `belief_culture::the_belief_contribution_saturates_at_the_reference` | five times `references.belief` scores the same as `references.belief`; half scores half |
| `ritual_trickle::*` | a band on ten dead is credited `lever x tie` through the ledger seam (derived from config); unreached (`r = 0`), anchorless and lever-0 pay nothing; two bands of one people pay the stronger tie alone (max, not sum) |
| `belief_config::tests::*` | an unknown `ancestor_pull` key and a non-finite value are parse errors; the vector places each value on its axis; the shipped JSON equals the default |
| `belief_culture::a_tied_bands_ancestor_pull_and_traits_are_on_the_encoded_snapshot` | on the envelope, `cultureAncestorPull` equals `applied_band_pull` and `tie × ancestor_pull` on Devout/Traditionalist, and `cultureTraits[SecularDevout]` is the layer's value |
| `belief_culture::an_untied_bands_pull_is_empty_on_the_encoded_snapshot` | a band with no anchor publishes 15 traits and an empty pull |
| `belief_culture::a_change_in_the_pull_rides_the_delta` | switching `ancestor_pull` off empties a band's published pull and its row is in the next delta |
| `belief_culture::belief_points_are_on_the_encoded_snapshot` | `beliefPoints` is `100 × weights.belief` on the reference, half at half, `0` beside the belief tile |
| `foreign_band_redaction::*` | the redacted-row pin counts `cultureTraits` and `cultureAncestorPull` and requires `0` on a foreign band |
