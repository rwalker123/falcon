---
paths:
  - "core_sim/src/connections.rs"
  - "core_sim/src/connections_config.rs"
  - "core_sim/src/data/connections_config.json"
  - "core_sim/src/snapshot/connections.rs"
  - "core_sim/src/visibility_systems.rs"
  - "core_sim/src/systems/expeditions.rs"
  - "core_sim/src/components.rs"
  - "core_sim/tests/connections.rs"
  - "core_sim/tests/station_expedition.rs"
  - "core_sim/src/knowledge_contact.rs"
  - "core_sim/src/knowledge_contact_config.rs"
  - "core_sim/src/data/knowledge_contact_config.json"
  - "core_sim/src/data/start_profile_knowledge_tags.json"
  - "core_sim/tests/knowledge_contact.rs"
  - "core_sim/src/visibility_config.rs"
  - "core_sim/src/data/visibility_config.json"
  - "core_sim/tests/large_group_detection.rs"
  - "core_sim/src/messengers.rs"
  - "core_sim/tests/far_kin.rs"
---

# Contact & connections — the tie two groups leave behind

Design of record: `docs/plan_contact_and_logistics.md` (arc #527, this slice #538). **Contact** is an
event — a group is standing in a tile you can see. What it leaves behind is a **connection**: a
directed, persisting, decaying tie. Logistics, culture, knowledge and cargo are all *riders* on one.

## Config files

| File | Purpose |
|------|---------|
| `src/data/connections_config.json` | `strength.gain_per_contact` (0.25 — four turns of contact reach a full tie), `strength.decay_per_turn` (0.02 — a full tie bleeds to nothing over fifty quiet turns), `forget_turns` (200 — how long after the last contact the edge itself is reaped). `kin_relay.max_hops` (2 — longest chain of this turn's direct contacts, within one people, a tie is relayed across; below 2 turns relay off; unsigned, so a negative or fractional value is a boot panic). **Messengers values** (`docs/plan_far_kin.md` §3; the value the stat takes once the observing band's people knows `messengers`, never a multiplier): `kin_relay.max_hops_with_messengers` (**3**, validated `>= max_hops`) and `strength.decay_per_turn_with_messengers` (**0.01**, a full tie bleeds out over about 100 quiet turns; validated finite and `0 <= this <= decay_per_turn`). A file that breaks either is a boot panic (`ConnectionsConfig::validate`, run by `from_file`). Workbench kind `connections` (proto 14, env `CONNECTIONS_CONFIG_PATH`) stages both messengers values; `supply_network_config.json` is kind `supply_network` (proto 13) and the ladder's messengers levers are kind `intensification_ladder` (proto 15), see `config-loading.md`. The `1.0` ceiling is **not** here: strength is a `0..=1` fraction by definition, so its top is the named constant `connections::FULL_TIE`, and tuning it would change the unit rather than the balance. No hot-reload kind (staging for the next New Game only). |
| `src/data/knowledge_contact_config.json` | **The knowledge rider's channel rates**, in practice units per turn (the unit `learn_rate` 1.0 is paid in): `channel_rates.watching` (**0.1**), `.trade` (**0.4**), `.road` (**0.6**). All three required, validated finite and `>= 0` (`0` switches a channel off); no global multiplier on top. Loader `knowledge_contact_config.rs` on the shared boot seam, env override `KNOWLEDGE_CONTACT_CONFIG_PATH`. No hot-reload kind. **Never `connections_config.json`**, which has no rider vocabulary |
| `src/data/start_profile_knowledge_tags.json` | Each knowledge tag's `discovery_id`, its start-profile seed `progress`, and **`observability`** (`0..=1`, required, no default — how much being around the discovery teaches: a pen `1.0`, seed selection `0.2`). `deny_unknown_fields`, so the retired `fidelity` key fails to parse. Every tag must also have an `intensification_ladder.json` `knowledge.lesson_costs` entry — a boot panic otherwise |

## A connection is a RAW primitive, and that is the whole discipline

It knows nothing about goods, culture or knowledge. It says only *these two groups know each other,
this much, right now* — the same way `LocalStore` knows nothing about food. Every rider builds on top
and owns its own state.

**The failure mode this exists to prevent is named and dated.** The retired `TradeLink` carried
`from_faction` / `to_faction` / `tariff` / `leak_timer` on what should have been an edge: four
riders' opinions wearing the primitive's clothes, on a component that was **never inserted anywhere
at runtime** for the whole life of the band game. So there is no rider vocabulary in any field or
method name in `connections.rs`, and a field that belongs to one rider does not belong here.

## Faction is a property of the ENDPOINT

Both endpoints of `ConnectionKey` are a `BandId`. There is deliberately **no faction field on the
key and no same-faction / cross-faction branch anywhere in the module**. The arc is shaped so the
arrival of a second faction (#513) changes almost nothing, and that is only true if the code never
asks. The one place faction is resolved to decide anything is the snapshot filter, which asks whose
ties to *publish* — a viewer question, not a model one.

**The faction a connection DOES carry is memory, not a property of the tie.**
`Connection::subject_faction` is the people the subject belonged to when it was last seen — clock 1,
captured at the moment of sight beside the name and carried exactly as the name is (see "The three
clocks"). It is written, held and published; nothing in this module reads it to decide anything, so
the discipline above is unchanged. A rider that wants a live answer to "whose people is that band
now" asks the subject's own cohort; the remembered one is what the observer last saw.

## Range is the observing BAND's sight, not the faction's

The fog ledger is keyed by faction, but a connection is keyed by band, and reading "range is your
currently-seen tile set" as the faction union would break the arc. Faction-wide sight connects every
band of yours to every other the moment any of them is seen, at full strength, permanently — which
deletes exactly the distance pressure a distant splinter is supposed to feel.

So contact is per observing band. Two of your own bands twenty tiles apart hold no tie: you know
where both are, and neither can *reach* the other.

## Contact is found INSIDE the sight sweep, never beside it

`calculate_visibility` already resolves an effective range per source out of the per-kind config
base, the elevation bonus, terrain modifiers, LOS, the wayfinding kit and posted scout vantages. A
second system that re-derived any of that would drift from this one **silently** — both would keep
producing plausible answers.

So the reveal loop carries the contact half:

- `VisionSource` names what each source is, including `observer_band` — *whose people are standing
  here*. A settlement and a cohort with no `BandId` reveal fog exactly as before and observe nobody.
- `resident_band_occupancy` is built **once** per sweep: which resident bands stand on which tile,
  each beside its `BandName` (borrowed from the query, empty when a band carries none).
- `ContactSink` rides the existing per-tile reveal closure in `reveal_tiles_in_range`. One map probe
  per revealed tile, **no new geometry**.

Two consequences worth holding onto:

- **Contact is presence in a tile you can see, not first sight of it.** A band you have watched for
  ten turns is contacted again on the eleventh — unlike the wayfinding kit's wear quantum beside it,
  which deliberately fires only on a tile's *first* sighting.
- **A worked source observes.** A band's foragers standing on a forage tile are people standing
  there, so they find whoever else is. That is what "presence" means.

**Subjects are resident bands only.** A detached expedition is not a subject: a scout party goes
unseen because it chooses to, which is a scouting mechanism, not a sight term.

## A large group is seen from further away

Design of record: `docs/plan_contact_and_logistics.md` → "Settled by #533". Without this, you only
ever found people by looking, and a smoke-making camp of a hundred was no easier to find than three
people in a wood.

**It is a per-TARGET bonus, not a per-group radius.** `for_each_visible_tile_in_range` already
gave each target tile its own effective range, and the bonus is one more term in it:

```text
effective_range(tile) = max(MIN_EFFECTIVE_SIGHT_RANGE,
                            base + terrain_sight_modifier(tile) + size_sight_bonus_tiles(people on tile))
```

- **`people`** is the sum of `PopulationCohort.size` over every `ResidentBand` on the tile, of any
  faction. `resident_band_occupancy` totals it in the same pass that builds the contact occupancy,
  into `TilePeople` (a `BTreeMap` keyed `(y, x)`, so iteration is row-major).
- **`size_sight_bonus_tiles`** = `min(max_tiles, floor(max(0, people − threshold_people) /
  people_per_tile))`. At the shipped levers a 30-person start band earns nothing, 75 earns 1 tile,
  100 earns 2, 150 reaches the cap of 4.
- **`terrain_sight_modifier`** = `trunc(detection_modifier × tiles_per_unit)`, toward zero, so a
  small modifier is no modifier: Mixed Woodland −1, Boreal Taiga −2, Prairie Steppe +2, Alluvial
  Plain +1, deep ocean −2. **It replaced the tag rule** (`forest_penalty` / `water_bonus`, deleted),
  which never applied to an actual forest because forests carry no `WETLAND` tag. One terrain
  answer to *"how hard is this tile to see into"*, not two.

**`SightModifiers` is built once per sweep and read by BOTH sight paths** — `calculate_visibility`
and the expedition observe pass in `systems/expeditions.rs`. It holds the per-tile terrain grid, its
largest positive entry and the size-bonus map. A second copy of effective range in either path would
drift silently, the same reason contact rides the sweep at all.

**Only the occupied tile lights.** The empty ground around a big camp at the same distance stays
fogged. Lighting the tile is not optional, though: a foreign band has a wire row only on a tile the
viewer sees as `Active` (`factions.md` → "THREE TIERS"), so contact without the reveal would be a tie
to a band the map cannot draw. Contact then follows through `ContactSink`, unchanged.

**The keystone is untouched.** The observer is present and looking; the bonus changes what that look
reaches. Nothing is granted through a connection. **LOS still applies**, so a ridge hides a large
camp too.

### The bounding box excludes the size bonus, and a second pass covers it

Widening every source's box by `max_tiles` would grow the sweep of every source for a handful of
crowded tiles. So the box is `base + max_terrain_bonus`, which is a superset for terrain alone, and
the tiles inside it take their size bonus in the loop. Then a **second pass** walks the bonus map's
entries that lie **outside** the box and runs the identical `try_tile` test on each. The in-box
predicate that excludes a tile from the second pass is the box loop's own bounds (wrap-aware through
`shortest_delta_x`), so no tile is tested twice.

### Config — `visibility_config.json`

| Key | Shipped | Meaning |
|---|---|---|
| `terrain_detection.tiles_per_unit` | **10.0** | tiles per unit of `detection_modifier`. Validated finite, `>= 0`; `0` switches the terrain term off. Chosen so a −0.20 forest matches the retired `forest_penalty` of −2 |
| `size_sight_bonus.threshold_people` | **50** | head count before a tile earns any bonus — the settlement `camp` stage's `min_size`. Finite, `>= 0` |
| `size_sight_bonus.people_per_tile` | **25** | people per extra tile above the threshold. Finite, `> 0` |
| `size_sight_bonus.max_tiles` | **4** | the cap |

All four are opening values, here to be tuned in playtest.

### Tests

`visibility_systems`' unit module pins the two arithmetic functions, forest-versus-steppe reach, a
crowded tile seen from beyond the box while its empty neighbour stays dark (and tested exactly once,
inside or outside the box), the second pass across the wrap seam, and a ridge hiding a crowded tile
beside a no-ridge control. `core_sim/tests/large_group_detection.rs` runs whole turns on a
two-faction world and reads the **encoded** frame: 30 people at `base + 1` give no `Active` tile, no
contact and no row; 110 on the same tile give all three, with the row redacted to tier 2; an empty
tile at that distance stays dark; and a ridge stops it, with a control. `tests/expedition_sight.rs`'s
`an_expedition_observes_a_large_band_beyond_its_normal_reach` pins the party path.

**Hex-geometry fixtures pin `SemiAridScrub`** (`detection_modifier` 0.00), because the `Tile`
default is Alluvial Plain, which reads +1 tile now and would bend every disc.

## An expedition reports a people the way it reports the map

A scouting party extends its home band's range, and it reports through the same comm gate its map
reveals already use: `Expedition::pending_contacts` accumulates alongside `pending_reveal`, and both
drain when the party comes within comm range of home. The connection is credited to the party's
**`home_band`**.

**One contact event per subject per flush**, however many turns the party watched them. What came
home is one report, and crediting a march's worth of retroactive contact would let a stale sighting
peg a tie to full.

**A report carries TWO turns, and they are not the same turn.** `record_contact` takes both: the turn
the subject was *observed* stamps clock 1, and the turn the report *landed* drives clocks 2 and 3. A
party that saw a band on turn 40 and walked home until turn 60 leaves `last_seen_turn = 40` beside
`last_contact_turn = 60` — which is why **`last_seen_turn < first_contact_turn` is reachable and
correct** on a tie a report founded: you learned of them on turn 60, and what you learned was where
they stood on turn 40.

Collapsing the two into one parameter is how this first shipped, and it made the observation turn a
dead field at its only consumption point while `lastSeenTurn` published the flush turn on the wire.
For a live sighting the two turns are equal, so direct sight is unaffected either way — which is
exactly why the expedition path is the one that has to be tested for it.

What a party buffers per subject is a `connections::Sighting` — position, observed turn, **the
subject's `BandName` and its faction, both read at the moment of sight**. `advance_expeditions` reads
names and factions off the resident-band query it already walks (`ExpeditionHomeBands` carries
`Option<&BandName>` and the cohort), cloning them into per-turn maps because `bands` is re-borrowed
mutably later in the system. The name and the people are captured on the march, not at the flush, so
a report says what the party saw.

The buffer rides the existing checkpoint path unchanged — `capture_sim_state` clones the whole
`Expedition` into `ExpeditionRecord` and restore clones it back.

## A stationed party's reports

Design of record: `docs/plan_contact_and_logistics.md` -> "Settled by #774";
`expeditions.md` -> "A stationed party" has the party's side.

**A post raises its tie only through landed reports, one contact per landed report.** A stationed
party's observe-pass output is bundled once a turn into a `StationReport` that lands after the
runner's walk (`station_report_delay`). A landed report enters `ContactsThisTurn::record` with its
**observed** turn, exactly as a returning scout's does, so `record_contact` adds `gain_per_contact`,
stamps `last_contact_turn` with the landed turn, and moves clock 1 (`last_seen_turn`) to the observed
turn: `last_seen_turn` trails `last_contact_turn` by the walk (zero inside the effective comm range).
Reports in transit are `Expedition` state and ride the checkpoint with it.

**A report also carries who the host knows**: the host's live, freshly contacted outgoing ties, one hop, landed as
news by the same `record_report` path (`expeditions.md` -> "A stationed party", "The runner also
carries who the host knows"). They form or refresh `home -> X` edges at the host's remembered
position and turn, fire no gathering, and feed the knowledge rider's watching channel.

**There is no live credit, and that is the point.** Strength is how well the people know the host,
and freshness is clock 1 (`last_seen_turn`). A credit with no news home would make the strength
current while the remembered position is a walk old: the tie read 100% the moment a post arrived
although nothing had been learned (Ray's playtest: 25% after the scout, 100% on arrival). So the
ledger has no presence-credit seam, and `ContactsThisTurn` carries sightings only.

What follows from it, all intended:

- A post far beyond comm range: the tie keeps decaying on the ordinary clock from arrival until the
  first runner's report lands, then rises by `gain_per_contact` per landed report (one a turn) to
  `FULL_TIE` and holds there while a report lands each turn.
- Inside comm range a report lands the turn it leaves, so the tie rises from the first turn the
  party has news.
- A tie that decayed to `NO_TIE` is parked, never deleted, and a landing report still raises it;
  nothing in the post's phases or gates reads the tie's strength after launch, so a parked tie ends
  no post.
- A posted edge is reaped on the ordinary third clock (`forget_turns` from the last landed report)
  and only if reports stop landing for that long.
- **`last_seen_turn` trails `last_contact_turn` by the runner's walk, and the walk is not constant.**
  The delay is `station_report_delay` of the party's distance to the home band's LIVE tile at
  dispatch, so a home band that walks away stretches it. A reading of `contact 203, seen 194` is a
  nine-turn walk, not a stuck clock; a stuck clock is `seen` not rising across landed reports.
- **A landed report is a contact only when it is NEWS**: its observed turn is strictly greater than
  the `last_seen_turn` home already holds for that subject. The stationed landing loop
  (`advance_expeditions`) drops a sighting that is not. A direct sighting is news every turn (one
  turn newer than the last); the case it exists for is a CARRIED tie, which re-delivers the host's
  one remembered observation every turn the host's edge stays freshly contacted. Without the test
  that re-delivery raised strength by `gain_per_contact` and refreshed clock 3 each turn, holding
  home's tie full beside a clock 1 that never moved. A scout's returning flush is not filtered
  (`record_contact` still raises strength on a stale report, as its guard above states).

## A traveling party aims at what its people know

The keystone applied to a walk. A stationed party and a shipment (`expeditions.md`) never home on a
band's live tile for free: `Expedition::aim` is the tile the party is walking toward, set at launch
by `ConnectionLedger::launch_aim` (the target's live tile when the sender's people know it — the
target is the sender's own people, or its tile is `Active` on the sender's map — otherwise the
freshest `last_seen_position` across every edge from any resident band of the sender's people to the
target, live or parked) and refreshed each `Outbound` turn only
when the target is the sender's own people or the party itself sees it that turn. Where the target
cannot be seen, the party walks to the remembered tile and, finding nothing there, turns home (a
shipment with its cargo). **Knowing where a band is belongs to the PEOPLE; tie strength stays per
band**: a launch is refused only when the people has never met the target (see "The question a rider
asks the ledger"). A `Stationed` party is standing with its host, which is presence, so it follows the host's live tile.

## The three clocks

They decay at genuinely different speeds and are three separate levers.

| What decays | Speed | What it means |
|---|---|---|
| `last_seen_position` / `last_seen_turn` / `subject_name` / `subject_faction` | immediately on losing sight | you know where they *were*, what they were called and whose people they belonged to. Same as a remembered herd. |
| `strength` | over turns without contact, down to zero | the currency of what you know. **At zero nothing flows.** |
| the edge itself | very slowly, but not never | eventually you have forgotten there was such a people |

**Zero parks the edge; it does not delete it.** A parked edge means *"we know such a people exist and
have no current tie"*. That is what keeps the third clock a genuinely separate lever instead of a
duplicate of the second — delete on zero and `forget_turns` would have nothing left to reap.

**The name and the people are part of clock 1, not a live lookup.** A connection remembers what its
subject was called, and whose people it belonged to, when last seen, the same way it remembers
where. Two cases make that necessary rather than convenient: a **foreign** subject (#513) is never
in the viewer's own roster, so a client has nothing to resolve its id against; and a subject that **died or split** drops out of every roster
while the tie lingers up to `forget_turns`. It also fixes what a rename means: a band renamed (#635)
since you last saw it is still known to you by the old name until you see it again — a connection
never grants live knowledge, which is the keystone below applied to identity. Empty means unknown;
it is only reachable for a subject that carries no `BandName`, which no founding site produces.

The remembered people is the same case with a worse failure. A band known only by a past sighting has
no live row the observer may read (a foreign band outside sight publishes nothing — `factions.md` →
"THREE TIERS"), so without `subject_faction` a client cannot say which people it was, and an envoy
cannot be addressed to it. A band that has **defected since you last saw it is still remembered under
its old people until it is seen again**; that is the keystone applied to allegiance, not a defect to
correct from the live roster. Every `Sighting` producer states the faction at the moment of sight:
the sight sweep's `Occupancy` carries `(BandId, name, faction)` per resident band, a party reads the
subject's `PopulationCohort.faction` in the same pass that reads its name, and a split fills both
halves of its full ties with the parent's faction (the two were one people).

**Clock 1 is untouched by decay, and its being untouched is the whole feature.** `decay_all` moves
`strength` and nothing else, so where they were survives a tie bleeding out entirely.

**Clock 1 also never moves BACKWARDS.** `record_contact` advances `last_seen_position` /
`last_seen_turn` / `subject_name` / `subject_faction` only when the incoming
`observed_turn >= last_seen_turn`; a contact that loses that test still raises strength and refreshes
`last_contact_turn`, it simply does not rewrite the memory — so a stale report cannot rename a band
back to what it used to be called, or move it back to the people it used to belong to.
The guard is not decoration: `ContactsThisTurn`'s fresher-wins rule resolves collisions *within* one
turn and never compares an incoming report against the ledger, so without it a party flushing an old
sighting would drag a band's remembered position back to where it used to be **and stamp it as the
more recent reading** — clock 1 regressing while claiming to be fresh.

**Clock 3 measures from the last CONTACT, not from the strength.** A parked edge is still a memory,
and only time erases it.

**"Saw contact this turn" is read off `last_contact_turn`**, which `record_contact` has already
stamped — so `decay_all` needs no second copy of the turn's contact set and cannot disagree with one.

## `ContactsThisTurn` is derived; `ConnectionLedger` is `SimState`

The ledger is persisted state with its own clocks, so it is checkpointed and restored whole. The
turn's contact set is rebuilt from scratch every turn and is not — it is drained inside its own
stage, so nothing publishes it. Contrast `SupplyNetworkMembership`, also rebuilt every turn but
**published** by the capture and therefore carried per band; see `checkpoints.md` for why the
distinction is load-bearing.

`ConnectionLedger` and `ContactsThisTurn` are both **`BTreeMap`, not `HashMap`** — the iteration
order is observed by the snapshot and the checkpoint, so it has to be an order and not an accident.
The occupancy index inside the sweep is a `HashMap` because it is *probed and never iterated*.

`ContactsThisTurn` is keyed by the edge rather than a set of triples: a subject stands in exactly one
place, so its `Sighting` is a value and not part of the identity. The sighting's turn is **when the
subject was observed**, which is not always this turn — an expedition's report is what the party saw
on the march — and when two reports name the same edge the **fresher observation wins, whole**:
position, name and people are one observation, so they never come from two different reports.

**A first or revived edge is a gathering's trigger.** `ContactsThisTurn` also remembers which edges
a live band-to-band sighting found (`record`), as against a contact only an expedition's report
carried (`record_report`). `advance_connections` reads, before folding the turn in, which pairs
were live-sighted **both ways** and had not already met (not in `ConnectionLedger::met`, not tied in
both directions) and treats each as a gathering —
`belief.md` → "The gatherings source". The set is derived and cleared with the sightings, never
checkpointed; `record_contact` and `connections_formed` are unchanged.

## THE KEYSTONE — a connection can only ever grant `Discovered`

> **Only presence makes a tile `Seen` (`VisibilityState::Active`). A connection can only ever grant
> `Discovered`.**

Meet a band, exchange maps, and their land becomes `Discovered` — frozen at the moment they told you.
To *watch* anything you need presence there, maintained. A remembered band therefore behaves exactly
like a remembered herd: you know where they were, and they may have moved, split or starved since.
Nothing new to teach, because the player has already been surprised by a herd that wasn't where they
left it.

This is the rule every rider will be tempted to break, so it is stated in the module docs where a
rider author has to read it, and asserted in `core_sim/tests/connections.rs`: two identical worlds,
one seeded with full ties, produce the same `Active` set — paired with a liveness half, because "the
sets match" also passes when contact has quietly stopped firing.

The one carve-out the arc allows is a **maintained logistics route**, whose tiles stay `Seen` for as
long as it is held. That is not an exception so much as an instance of the rule: those tiles are seen
because there are people walking them.

## The wire

`ConnectionState` / `ConnectionSection`, appended last on **both** `WorldSnapshot` and `WorldDelta`.
A section with no delta twin is permanently stale on a delta-fed client — the defect
`campaign_profiles` actually was, and the one `core_sim/tests/delta_streaming.rs` exists to catch.

**Filtered to the viewer by the OBSERVER's faction**: you see who *you* know, not who other peoples
know. The subject is published whatever faction it belongs to — that is the point of a contact. The
row carries one faction, `subjectFaction`, and it is **what the subject's people were when last
seen** (clock 1, not the subject's live faction), so the client can file a remembered band under a
people even when the band is known only by a past sighting and has no row of its own. An observer band
that cannot be resolved to a faction (despawned this turn) is skipped rather than published against a
guess.

Order is the ledger's `BTreeMap` order, so the section is stable frame to frame and diffs out when
nothing moved.

`subjectFaction:uint` is appended after `subjectName` on `ConnectionState` and always written, from
`snapshot/connections.rs`: every producer knows the faction, so there is no unknown sentinel and `0`
is a real people. It is the same `uint` the schema uses for faction ids elsewhere
(`PopulationCohortState.faction`).

`subjectName` is appended before it on `ConnectionState` and always written: it is clock 1's name, what
the subject was called at `lastSeenTurn`. The native decoder publishes it as the dict key
`subject_name` beside `subject_band_id`; empty is "unknown". The client names a subject by its
own roster label, else `subject_name`, else `Band near (x, y)` at the last-seen position
(`ConnectionsRoster.subject_label`, `.claude/rules/client/band-city-panel.md` → "The Peoples tab").
A raw `BandId` never reaches a player-facing label.

**The tests assert on the encoded envelope**, through `root_as_envelope` and the accessor chain a
client uses — not on the in-process ledger. A section that never reaches the codec still passes an
in-process assertion, and a client reader only notices a missing field once it renders the tab.

## The first rider exists, and it is an expedition

**Cargo (#517)** is the first thing built on top of this primitive. A shipment is a **party that
walks it** — `ExpeditionMission::Trade`, gated at launch on the sender's PEOPLE
knowing the destination (`ConnectionLedger::launch_aim` answers; a band of the people holding an
edge to it, live or parked, is enough) and on nothing about either endpoint's faction. There is no `LogisticsLink` component: what
maintains a link is a route, and the route ladder is what will hold that state.

Two things the rider does that this module deliberately does not know about: it carries its own
state (`Expedition::cargo`), and it re-reads the ledger **only at launch** — a tie that decays while
the party walks does not stop the delivery, because the party is standing there. See
`.claude/rules/core_sim/expeditions.md` → "A shipment is a party that WALKS IT".

## The supply network is the second reader, and it takes EITHER direction

`balance_supply_networks` (`supply.rs`, arc #527 §Q4) treats a band pair as **linked** only where they
are within `supply_network_config.reach_tiles` **hex steps** (`hex_distance_wrapped`, as every
other radius in the sim is measured — see `campaign.md` → "The link is a rider on a CONNECTION")
**and** the ledger holds a live tie between their
`BandId`s. Before that it derived its edges from proximity alone, which made it a second independent
implementation of the thing a shipment already gates on; now both riders sit on one object, which is
what gives the route ladder an edge to attach a route to. Over that short distance a link is cheap
enough to hold itself for free — that is what `reach_tiles` means — and a distant splinter still
needs a party to walk goods to it. The link carries goods only when a delivery uses it
(`logistics.md`); it moves nothing by itself.

**It requires a live tie in either direction, not both**, which is the module's *"whether a rider
requires mutuality is the rider's business"* being exercised for the first time: a supply link is
undirected, and demanding both edges would make every delivery between two camps depend on two
independent sight sweeps agreeing on the same turn. A **parked** tie (`NO_TIE`) forms no link,
and a cohort with no `BandId` is not an endpoint at all.

**It reads the ledger one stage early.** Supply runs in `TurnStage::Logistics` and
`advance_connections` in `TurnStage::Visibility`, so the link pass sees the *previous* turn's
contacts and no link forms on the world's very first turn. That is accepted rather than fixed: bands
open with their own food, and two bands inside `reach_tiles` see each other every turn, so the tie is
pinned at `FULL_TIE` from turn 2. Supply must not seed the ledger — the whole point of finding
contact inside the sight sweep is that there is only one producer of it.

**The connection it reads is faction-blind; the supply link it forms is not.** A supply link joins
two bands of one people only (`supply::pools_freely`), because a stranger's larder draining into
yours because they camped nearby is not trade — that is a shipment's job, or a priced exchange's.
This module's discipline is about the *edge*: no faction field on `ConnectionKey`, no faction branch
in `connections.rs`. A rider's policy is the rider's.
`.claude/rules/core_sim/campaign.md` → "Supply Network" has the as-built detail.

## Kin relay a tie, within one people

A tie used to refresh only when the observing band itself sighted the subject. Three bands of one
people strung in a chain (A sees B, B sees C, A cannot see C) therefore left A to C parked while
independence, which groups a people's bands by tie *chains* (`lineage.rs`), already counted all
three as one group. A Trade shipment gates on the sender to target edge, so A could not ship to its
own kin. Relay makes the two consistent.

**What it is.** `relay_among_kin`, called from `advance_connections` after this turn's direct
contacts are folded in and before `decay_all`. The graph is exactly this turn's DIRECT contacts: the
keys of `ContactsThisTurn` (sightings and landed reports), taken before the record loop, DIRECTED
observer to subject, between resident bands of one people. Band `a` learns of `b` when a directed
path `a to m to ... to b` of length `2..=kin_relay.max_hops` runs over those edges: kin `m` saw `b`
this turn and told `a`; `a to b` is then refreshed with `record_contact` at `b`'s live position,
name and people. A length-one path is `a`'s own contact and is never relayed, so relay cannot create
a reverse edge and a band that sees nobody hears nothing. A relayed write is never a graph edge,
this turn or later: a tie with no fresh direct news anywhere along its chain drains on the ordinary
clock. Walks are in `BandId` order, and a relay that forms a missing edge counts in
`connections_formed`.

**It is news, never a sighting.** Relay writes the ledger directly and never goes through
`ContactsThisTurn::record`, and the gathering's `meetings` set is read before it runs. So a relayed
write never fires a gathering, and gives no belief and no ritual lesson. It refreshes strength,
clock 1 and clock 3 exactly as an expedition's report does, which leaves the kin tie **live both
ways** when the chain was seen both ways: a later direct meeting between relayed kin is therefore
not a gathering, because a pair tied in both directions has not been apart (a relay down a one-way
chain leaves a one-way tie, which — like a glimpse — does not block the meeting). Kin who stay in touch through news have not been apart
(`tests/kin_relay.rs`).

**Within one people only.** A chain through another people's band relays nothing, and a detached
party (no `ResidentBand`) is neither a node nor a relayer. A cross-people chain would tie you to
strangers you never met, and the knowledge rider reads the ledger, so it would teach through that
tie. This is the one place `advance_connections` branches on faction; the edge itself still carries
none.

`kin_relay.max_hops` below 2 (`0` or `1`) turns relay off, since the shortest relayed path is
two. Pinned by `tests/kin_relay.rs`.

## The question a rider asks the ledger

It lives on `ConnectionLedger` rather than in a rider, because a second copy of *"what counts as a
live tie"* is a second answer free to drift.

- **`tie_is_live(a, b)`** — is there a live tie (`strength > NO_TIE`) between two bands, in **either**
  direction. `supply.rs` owned the only copy until defection needed the same question; its private
  `tie_is_live` survives as a one-line delegation, because that is where the logistics link rule is
  written down. **Defection asks it of the two BANDS** — a cross-people destination must be tied to
  the source band itself, because contact is band-to-band and one scout meeting one rival camp does
  not make every band of both peoples eligible (`factions.md` → "Defection is the unhappy trickle
  with the same-people filter lifted").

- **`launch_aim(visibility, sender_faction, people, target, target_faction, target_live_tile) ->
  Option<UVec2>`** — *does the sender's PEOPLE know this band, and where does it go to find it?*
  `people` is every resident band of the sender's people (`dealings::sender_people_bands`; the edge
  carries no faction). The target's live tile when it is the sender's own people or `Active` on the
  faction's map; otherwise the position of the FRESHEST edge (max `last_seen_turn`, a tie to the lower
  observer `BandId`) from any of `people` to the target, live or parked (any edge not yet forgotten);
  `None` when none holds — the launch gate's refusal, *"your people has never met band <id>"* — the id the command carried, never the band's name,
  which a people that never met it does not know. It is the
  one launch-knowledge question (`check_destination`, the station post). **It does not widen tie
  strength**: the gatherings, the knowledge rider, the supply links, defection, independence, station
  reports and culture pressure keep reading the band's own edge.

- **`edges_between(a, b)`** — the two directed edges as they stand, for a reader that folds them
  itself. Independence reads the strongest strength and the latest `last_contact_turn` between a band
  and its people's heart off it (`independence.md`), and groups a people's bands with `tie_is_live`.

**One writer outside the sight sweep: a split.** `insert_full_tie` forms parent ↔ splinter at
`FULL_TIE` — kinship, not contact; the two were one band — so a splinter is never read as out of touch
before the next sweep sees it. Every other tie is formed by contact. `tests/connections.rs` forgets
the split's ties in its fixture, because every arm there is about ties contact forms.

There is deliberately **no faction-level contact question** (*"has any band of ours met any band of
theirs"*): a people-to-people contact test is exactly the widening defection must not make.

## Knowledge is the third rider

Design of record: `docs/plan_contact_and_logistics.md` §Settled by #531. **A people learns what
another people knows by being around it**: per observer people, per discovery it does not know, per
turn,

```text
credit = max over channel instances( tie × channel_rate × observability ) / lesson_cost
```

credited to the observer people's `DiscoveryProgressLedger` entry through `add_progress`, the same
entry practice credits. `knowledge_contact::contact_lessons` is the rule; `learn_over_connections`
applies it.

| Term | As built |
|---|---|
| channel instance | an `(observer band, subject band, channel)` triple present this turn. **Watching** — every ledger edge. **Trade** — a `TransferCause::ShipmentIn` crossing on a band's own `last_transfer_crossings` this window, whose counterparty is the sender; it yields an instance **each way**, so both bands are observer of the other. **Road** — the band's tile holds a road whose `grants_sight()` is true (built rung, keeping met — the `light_kept_routes` predicate itself, not a copy) and whose keeper is the subject |
| `tie` | `ConnectionLedger::get(observer → subject).strength`, on **every** channel. Absent or parked (`NO_TIE`) and the instance teaches nothing — one direction is enough, but it must be the observer's |
| "knows" | `intensification::knows` at the ladder's `completion_threshold`, read off the **subject band's** faction. A people halfway to a discovery teaches nothing of it |
| `observability` | the tag's own, `start_profile_knowledge_tags.json` |
| `/ lesson_cost` | `LadderKnowledge::ledger_credit` — the one place practice units become ledger progress, shared with rungs and benches |

**What contact can teach is the tag table.** `TeachableLessons::resolve` joins every tag in
`start_profile_knowledge_tags.json` (its discovery id and observability) to the ladder's price for
it, and refuses an unpriced tag; boot panics on the refusal. A ledger entry with no tag — a great
discovery, an espionage fragment — has no observability and is not taught by contact.

**There is no faction branch, and none is needed.** A band watching a band of its own people
already knows everything that people knows, so *"credit what they know and you don't"* credits
nothing. Faction is read off each endpoint band for the one question the rule asks of it — whose
ledger row — which is this module's discipline above applied to a rider.

**Max, never sum, and the max is per `(observer people, discovery)`** — across every band of the
observer's people, every subject band and every channel. Ties between equal credits go to the
first instance in `(observer, subject, channel)` order; they teach the same amount either way and
the order only picks which source the readout names.

**All credits are computed off one ledger state, then applied.** Nothing learned in a pass can
teach onward in the same pass, and iteration order changes nothing.

**It runs in `TurnStage::Visibility`, behind the stage's chain.** The tie it multiplies by is the one
this turn's sight sweep just refreshed (`advance_connections`); a shipment lands in
`advance_expeditions` and a road's keeping is paid inside `advance_labor_allocation`, both in
`Population`, so all three channels' inputs are final. The edge is declared against
`sites::discover_sites`, the chain's last system, because that system takes `PopulationCohort`
mutably and the ambiguity gate requires the order stated.

**`KnowledgeFragment.fidelity` is retired with this rider**, end to end: the component field, the
schema field (`KnownTechFragment.fidelity`, deleted rather than deprecated), the native dict key,
the tag-table key, `migration_fidelity_floor` (it floored nothing else), and the unmounted
`sim_runtime::TradeLeakCurve` whose timer this rider's rate replaced. Partial transmission is what a
rate building up over turns already is.

### The readout, and why the first frame after a load is right

`KnowledgeSection.contactLessons` (`ContactLessonState`, appended last; `WorldSnapshot` /
`WorldDelta` field `contact_lessons`, diffed whole): per discovery the **viewer's** people is
learning by contact, `discoveryId`, `knowledgeId` (the tag), `subjectFaction`, `channel`
(`0` watching, `1` trade, `2` road — `ContactChannel::wire_code`) and `credit` (ledger progress per
turn). Filtered on the **observer** people, the connection section's own rule; the subject people is
named whatever it is. Its display name is the `factionNames` row for `subjectFaction` — the frame
already carries every faction's name, so the row does not carry a second copy.

**The capture calls the same pure function the system does** (`snapshot::knowledge::
contact_lesson_states`) rather than publishing a resource the system filled. Every input is
checkpointed — both ledgers, the road registry, and each band's cohort, whose
`last_turn_transfer_crossings` is the published copy of the trade record — so a loaded world's
first frame needs nothing carried for it, which is the trap `SupplyNetworkMembership` fell into
(`checkpoints.md`). The capture reads the cohort's copy rather than `LaborAllocation`'s accumulator
because the accumulator is cleared behind the capture, and a recapture after a command must publish
the same rows.

**The capture reads the ledger after this turn's credit**, so the readout is the rule evaluated
against the world as published: a discovery the viewer completed this turn has left the list, and
one a subject people completed this turn is already on it — the credit the next turn will pay.

Pinned: the rule's arithmetic and every edge case by `knowledge_contact`'s unit tests; the
scheduled system and the encoded readout by `core_sim/tests/knowledge_contact.rs`, which asserts
the exact ledger rise off a real turn's tie and reads the row through `root_as_envelope`.

## Messengers — far kin in touch teach it, and it keeps them in touch

Design: `docs/plan_far_kin.md` §3. Code: `messengers.rs`. A knowledge (`messengers`, discovery id
**2025**, `lesson_costs.messengers` **80**, `start_profile_knowledge_tags.json` observability **0.5**)
filed beside `ritual` on the knowledge screen (standalone branch `rites`, area `lore`). Both
credits go through `LadderKnowledge::ledger_credit`, **once per people**, never scaled by hands, and
both levers sit in `intensification_ladder.json` -> `knowledge`:

| Practice | Credit | Seam |
|---|---|---|
| Each turn a people has ANY resident band holding a live two-way tie (`ConnectionLedger::tied_both_ways`) with a same-people resident band standing farther (hex distance) than the shipped `supply_network_config.reach_tiles` | `messengers_lesson_per_turn` (**0.25**), once per people per turn, not per pair | `messengers::credit_far_kin_contact`, Visibility stage after `learn_over_connections` (`peoples_in_far_touch` is the pure rule) |
| A `Trade` shipment or envoy arrives at a band of the SAME people as its home band | `messengers_lesson_per_tile` (**0.5**) x hex distance from the party's `Expedition::launch_tile` to the arrival tile | the `TargetStep::Arrived` arm of `advance_expeditions`, before the cargo is settled |

`Expedition::launch_tile` is stamped by the server's two party spawns (`launch_tile_of`: the home
band's tile at launch) and rides the checkpoint with the `Expedition` (`SAVE_FORMAT_VERSION` 69); a
hand-built party with `None` earns no trip credit. Both levers validate finite and `>= 0` (`0`
switches the source off).

**What it unlocks**, each a value the stat takes, read through `messengers::knows_messengers`:

- **Kin relay depth**: `relay_among_kin` walks from band `a` to depth
  `KinRelayConfig::depth(people of a knows messengers)` (`max_hops_with_messengers`, 3, else
  `max_hops`, 2).
- **Tie decay**: `ConnectionLedger::decay_all_with` drains an edge at
  `decay_per_turn_with_messengers` when the edge's OBSERVER band's people knows it (the edge carries
  no faction; `advance_connections` resolves the observer off the resident bands, an observer that is
  gone drains at the shipped rate). `decay_all` is the same with nobody knowing it.
- **Free supply link reach** (`supply_network_config.json` -> `reach_tiles_with_messengers`, **4**), read
  ONLY by `balance_supply_networks`' link test for a pair of that people: `campaign.md` -> Supply
  Network. Validated at load `reach_tiles <= reach_tiles_with_messengers` and, at boot where the
  ladder is in scope (`lib.rs`), `reach_tiles_with_messengers < routes::trail_reach_tiles(ladder)`
  (the trail rung's `holds_link_to_tiles`, 6), so messengers never gives every far pair a trail's
  link for free.

A tribe's free supply link reach (`reach_tiles_in_tribe`, **5**) is the next rung up and is read by the same link
test only, for a pair of bands in one tribe: it is validated `reach_tiles_with_messengers <=
reach_tiles_in_tribe` and `reach_tiles_in_tribe < routes::trail_reach_tiles(ladder)` beside messengers' own
(`leadership.md` -> "A tribe levies its bands").

All three are on the Workbench: `supply_network`, `connections` and `intensification_ladder` are
stageable override kinds (proto 13 / 14 / 15, `config-loading.md`), with rows in the tuning
manifest. Tests: `core_sim/tests/far_kin.rs` (both credits, the
three-hop relay, the slower drain), `tests/route_traffic.rs`
(`a_pair_just_past_the_free_reach_pools_only_with_messengers`), the config modules' unit tests.

## Metrics

`SimulationMetrics` carries `connections_live` / `connections_formed` / `connections_reaped`, written
by `advance_connections` (not by `collect_metrics` — only that system knows which edges *formed* and
which were *reaped*, and both are differences that cannot be re-derived from the ledger afterwards).

**They ride the `turn.completed` log line**, which is what makes them an observer rather than three
numbers nobody reads: until a client consumes the `connections` section, a tie forming or being
reaped is otherwise invisible in a running game, and a subsystem you cannot watch is one you cannot
play-test.

The other live surface is **`export_map`**, whose JSON carries the whole `WorldSnapshot` — including
`snapshot.connections` for the viewer faction, with each edge's strength, remembered position and
name, and three turn stamps.

## See Also

- `docs/plan_contact_and_logistics.md` — the arc: range, contact, the riders, the route ladder
- `.claude/rules/core_sim/fission.md` — band fission, the arc that first makes a connection necessary
- `.claude/rules/core_sim/checkpoints.md` — why the ledger is `SimState` and the contact set is not
- `.claude/rules/core_sim/ecs-systems.md` — fog of war, whose sweep carries the contact half
- `.claude/rules/core_sim/expeditions.md` — the comm-range flush a party's contact report rides
