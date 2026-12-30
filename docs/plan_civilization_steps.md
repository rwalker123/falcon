# Plan: The steps to a civilization — resistance to settling, the pulls that beat it, and one work party

Status: **design dialogue captured, not a spec.** Filed under arc #682 (early steps) and placeholder arcs #693, #695, #696; nothing is built. Decisions marked
*leaning* are where the discussion landed; *open* is where it did not.

Source: *How Did Humans Invent Countries?* (Neon Rush, 29 min, published 2026-07-31,
https://youtu.be/vh2TNc7ASiw). Timestamps below refer to its captions. Discussion 2026-09-17 to 19.

## Why this doc exists

The video lays out how countries formed as a ladder of layers, each one solving a scale problem the
previous one created. Steps 1–5 of that ladder are all pre-city and mostly pre-farming, which is the
stretch our game currently plays. The game starts at roughly step 4 (the verge of farming) and has
no reason to walk around: moving was a design goal early on, but in play it never paid. The point of
this doc is to record how steps 2–5 supply what the early game is missing — a **push** that makes
staying costly and **pulls** that are not economic — and the hunting change that fell out of the
same conversation.

## The video's ladder

| # | Step | The video's mechanism | Game translation |
|---|---|---|---|
| 1 | The band | 20–50 related people, no territory; you belong to people, not ground. Cohesion runs on everyone knowing everyone. Ceiling ≈150 stable relationships (Dunbar, 1992). Above it gossip and reputation stop working. [01:05–02:21] | Our start state: one ~30-person band. The cap is the reason the first hard decision exists. |
| 2 | Shared belief before settlement | Göbekli Tepe, ~9500 BC: scattered hunter-gatherer bands gathered to build a monument, with no farming and no village. "First the temple, then the city." Belief is the first technology that lets strangers cooperate past the cap. [04:51–06:33] | A gathering place several bands contribute to before anyone settles. The first thing that belongs to more than one band. |
| 3 | Settling, and burying the dead | Natufians, ~12,500 BC: year-round villages with storage pits and cemeteries, still hunter-gatherers. Settling turns land from a thing you pass through into a thing you invest in. Graves are the first territorial markers. [02:59–04:38] | Settlement is already an emergent label of place-bound improvements. The video adds a tether that is not an improvement: the ancestors in the ground. |
| 4 | Grain, because it can be counted | Scott, *Against the Grain*: first states formed around wheat and barley because grain ripens at once, stands visible, and can be measured, stored, moved — taxed. Tubers cannot be assessed. [06:41–08:20] | Legibility is a property of the food source. We are judged to have this right: food is the currency and the early economy is built on it. |
| 5 | The granary, and who holds it | Dhra, ~9300 BC: a raised-floor granary. Control of stored surplus is the first real power; it is what lets an ambitious individual override the leveling mechanisms (ridicule, gossip, ostracism) that kept bands egalitarian. Temporary prestige → hereditary rank → king. [09:39–11:01] | The larder exists as a stock. The political step is *who controls it*, and the band's egalitarian pressure resists until the surplus is large enough to win. |
| 6 | Walls | Jericho, ~8000 BC: ~11,000 person-days of directed, fed labor. Administration is "the skeleton of a country." [08:22–09:33] | A work-costed improvement so large it needs a coordinated workforce. Unit-costed work already prices this. |
| 7 | Writing as accounting | Uruk, ~3400 BC, 40–80k people: >85% of the earliest tablets are ration lists and inventories. Standard ration bowls are a payroll. [11:08–13:31] | The second cap-raiser after belief: record-keeping as a knowledge unlock that lifts how many one polity can administer. |
| 8 | Formal borders | Lagash vs Umma, ~2500 BC: a surveyed, inscribed, cursed boundary, and a war when it was crossed. [13:32–14:34] | A claimed boundary another polity can recognise or contest; the first step that is a relationship between polities. |
| 9 | Circumscription | Carneiro, 1970: where fertile land is hemmed in, war's losers cannot leave and are absorbed. Village absorbs village; a state results. Where land is open, losers walk. [14:51–15:58] | Our scarcity pillar as a state-formation theory. Geography decides whether escape exists. |
| 10 | Violence before borders | Jebel Sahaba, Nataruk: repeated killing over rich shores millennia before any border. [16:00–17:20] | Contact and denial-raid plans already exist. Fighting over a food-rich tile precedes any claim. |
| 11 | Two routes | Egypt unified by conquest. The Indus Valley possibly by standard bricks, weights and guilds, with no palaces or armies. [17:20–19:30] | A confederation path (shared standards) beside a conquest path. |
| 12 | Status → contract → nation | Everything after: sovereignty, print, conscription, lines drawn on maps. A nation is a story enough people believe for long enough (Renan, Anderson, Gellner). [19:31–29:09] | Beyond our horizon, but its framing is The Telling. |

All twelve are in scope eventually. The rest of this doc is about steps 1–5, with one exception
decided early because the nation level of orders needs it:

**Step 11 for your own people: confederation by writing (decided).** Your own people become a nation
by the confederation route, not by conquest: once your members — at least a city and one other city,
tribe or band — share writing (the lesson in "Writing: the third ceiling caps management") under a
faction leader, they are a nation, and the nation's orders open (`docs/plan_labor_at_scale.md` →
"Leaders: four levels of orders"). Writing is the shared standard because it is already the lesson
that lets one polity administer more than one place; no new lesson is needed. The conquest route —
absorbing peoples you defeat, step 9's circumscription — stays with #695 and the battles design
(#850).

## Where the game stands, in the ladder's terms

- **The tether is real but one-sided.** `docs/plan_settlement_population.md` already defines
  sedentarization as accumulated *tether*: the cost of walking away from built improvements and
  stored surplus, with decay making the sunk cost bite. Every tether we have is economic, and nothing
  pushes back. There is no resistance to settling, only a pull — which is why moving never paid.
- **"Local bands" are not separate bands.** A split that stays within the supply-network reach
  (`supply_network_config.json` → `reach_tiles`, currently 3 hexes) is part of your band hunting or
  foraging "over there"; it did not leave. `docs/plan_band_fission.md` already says the rest:
  independence is earned by **disconnection + grievance over time, never distance alone**, with the
  supply network's connected components as the disconnection signal. A band that drops off the
  network and stews is the one that drifts. (Worth stating in the fission doc in these plain terms.)
- **Food is the keeper today, and it is a keeper with no edge.** The larder has no cap and nothing
  spoils, so a surplus is free to hold forever and moving costs it nothing. The video does not
  contradict food as the keeper; it adds a second keeper, and step 5 below gives the first one its
  edge.

## The loop for steps 1–5 (leaning)

**A band alone cannot grow, so it walks to meet others. Where bands keep meeting, belief accrues
and the dead go into the ground. Standing still depletes the patch, but the partners and the
ancestors tether you anyway, and neither feeds anyone. Each ceiling stops growth until the next
lifter — contact, belief, writing — raises it. The ladder turns the patch into fields, the surplus
becomes a place, and controlling it is the first act of politics.** Every step is a reason to stay
fighting a reason to go.

### The push is depletion, and we already own it

A band that stands still eats its patch down. The intensification arc models this as actual vs
sustainable income on every source row. The resistance to settling is therefore not a new system: it
is the existing overdraw made to bite on a stationary band *before* the tether forms.

**Measured (issue #705, `core_sim/tests/stationary_push_probe.rs`).** A shipped `late_forager_tribe`
band (30 people, 17 working hands) stood still for 100 turns on five start biomes — PrairieSteppe,
MixedWoodland, RiverDelta, Floodplain, OasisBasin — staffed two ways (the apron's best gathering site
plus the nearest herd; every apron site plus the largest herd in reach), half gathering, half hunting,
at the default floor. The guess that depletion is *slow* was wrong; the guess that land is *uniform*
was right:

- **Depletion is a cliff, not a thinning.** A gathering site under nine gatherers falls to
  `floor · K` in 3–4 turns (2.87 → 0.92 food/turn on the delta, 2.65 → 0.62 on the steppe) and holds
  there for the rest of the run.
- **Every patch is the same patch.** Every apron gathering site carries `K ≈ 150–210`, so each settles
  at 0.6–0.9 food/turn. The next patch over offers a few turns of the pre-cliff rate, not a better
  place.
- **The cliff is invisible.** The Food/turn headline reads each row's forward-projected `realized`,
  which quotes the post-cliff rate from turn 1, and `overdraws` never fires, because the default floor
  sits exactly on the food peak. What a player sees is the larder shrinking, not a source thinning.
- **A starting band runs no surplus.** Income is ≈2.5–4.5 food/turn against 4.07 eaten. The band
  lives off its starting larder (≈74), grows by birth to 35–41 while it lasts, crashes when it empties
  (turns 25–56), and settles at 3–22 people where income equals consumption. Net over turns 51–100 is
  ≈0 in every run. This is the start's intended friction: the starting tiles do not carry the starting
  band.

So why moving did not pay is less that the patch thins too slowly than that the thinning cannot be
seen, and the patch a band would move to is no better than the one it left.

### The first pulls are not productive

The Natufians and the Göbekli Tepe builders stayed for reasons that produced no food. Our tether
list (improvements + stored surplus) is all labor. Two tethers accrue from **time and events**
instead, which is exactly why they can come before farming:

- **Ancestors in the ground.** Every death while the band stands on a place adds to that tile's
  claim. Costs nothing, cannot be moved, invisible to the economy.
- **A gathering place.** A site several bands walk to and contribute labor to. It is a cultural pull
  where the "local bands" cluster is a food pull.

### Gamifying belief: a property of a place, on two existing channels

Belief is not a resource you spend. It is a value a **tile** accrues (from deaths buried there, from
gatherings held there) that changes what the band will tolerate. It needs no new subsystem because
two channels already move people:

- **Leaving costs morale.** A band that walks away from its dead carries a negative morale term
  scaled by how much is in the ground. The numbers say go; the people say stay. Morale already
  drives discontent, productivity, migration and grievance, so one lever does every job.
- **Standing on it raises the cap.** Above the cohesion cap (150 in the video; a config lever for
  us) a band loses people to the surroundings. Belief on the tile you stand on lifts that cap. That
  is how a cluster of local bands around a site becomes a settlement larger than any one band,
  instead of a band with satellites. Writing (step 7) is the second cap-raiser, much later.

The mechanism for both is in "Belief and cohesion" below.

Food stays the keeper of whether you *can* stay. Belief becomes the keeper of whether you *want*
to, and of whether the place can hold you once you do.

### The contact chain: what comes before belief (leaning)

The video's two early examples are three thousand years apart in the wrong order for its own
thesis: the Natufian cemeteries (~12,500 BC) come *before* the Göbekli Tepe gathering (~9500 BC).
Its claim is causal, not chronological — the desire to gather pulled people into staying — and the
claim holds once the burial half is corrected.

**Burial did not start with settling.** People buried their dead long before any village. A nomadic
band buries someone where they die and walks on. What is new with the Natufians is the *cemetery*:
the same dead in the same ground, under or beside the houses, again and again. A cemetery is
evidence of **returning**, not of grief. So the chain runs:

1. **Foragers return to the same rich spots on a circuit.** Neither nomadic nor settled.
2. **Bands aggregate at those spots**, for things a band of ~30 cannot supply itself: mates above
   all (a band that size is not viable alone over generations), alliances for bad years,
   information, goods from far away. Seasonal aggregation is documented among foragers everywhere.
3. **Ritual is what makes the aggregation work.** Strangers who share no kin need something else to
   trust each other — a feast, a rite, a monument built together (Göbekli Tepe shows heavy
   feasting). Belief is a *consequence* of gathering, not its cause.
4. **The dead go into the ground where everyone is together.** The aggregation site becomes where
   the ancestors are. That is the tether.
5. **The circuit shrinks around it, then stops.** The Natufians got there first because their site
   also had the wild cereal stands.

Lack of movement is the *last* link. Belief comes before it, and before belief comes a **need a
band cannot meet alone**. That is the thing our sim lacks: a single band is completely
self-sufficient, so it has no reason to walk, gather, or split.

#### The mechanism: an isolated people cannot grow past its lines

**A completely isolated band of 30 can grow only so big — about 150 — before inbreeding stops its
growth. Contact with *other* peoples breaks the cap:** as people intermingle they bring the genetic
diversity that lets both sides grow. Around **500** a population is large enough that inbreeding no
longer matters. The point of the mechanic is to push a player toward other factions.

The sim has three age brackets, no individuals, no sexes and no kinship, so relatedness cannot be
read from state. It is a proxy, and the proxy is **founding lines**: how many unrelated families a
group descends from.

- **Each starting band carries `L` lines** (config), standing for its unrelated families.
- **A split divides its parent's lines; it never adds any.** Every band of a faction descends from
  the same starting band, so a faction's bands together hold exactly the `L` lines it started with.
  Splitting spreads a people out; it does not make it more diverse.
- **The capped unit is the breeding population** — your bands in touch with each other: the
  connected component over the connection ledger's live ties (strength above zero, either
  direction) between bands of one people. **In touch is one rule for your own bands and for other
  peoples' alike** — the same ledger tie, fading over ~50 quiet turns — so a band of yours out of
  sight keeps counting until its tie bleeds out, exactly as a stranger would. Its ceiling is the
  **union of its members' lines × a per-line cap `K`**, and births stop there. A band that has lost
  touch is its own breeding population, holding only the lines it took. A trade route keeps two
  distant bands in touch only through the parties that walk it and are seen.
- **Another people's lines count only while you are in touch with them.** A breeding population's
  union is its members' own lines plus the own lines of every other-people band one of its members
  holds a live tie with in the connection ledger. That is what lifts a faction past ~150 (#689).
  A sighting is not intermarriage: nothing is copied into a band's own set, so when the tie bleeds
  out (~50 quiet turns) those lines leave the union and the ceiling falls back. Not transitive —
  the lines another people is itself borrowing do not pass on to you. Contact with your own split
  bands adds nothing — they hold your lines already.
- **A band's own lines do not decay.** Only a split moves them.
- **A line held by several separate groups of one people splits its `K` between them**, so
  splitting never raises a people's total ceiling — even a one-line band, whose split gives both
  halves a copy of its line. Only holders of the same people divide it: two peoples in touch both
  count each other's lines whole, or meeting would leave neither any higher than before.
- **The ceiling lifts for good when a breeding population reaches ~500 PEOPLE**
  (`lineage.free_breeding_at`) — a head-count, not lines × `K`. ~500 is the forager mating-network
  size (Birdsell's dialect tribe; Wobst's 175–475) at which a people finds mates without outside
  contact. Lines × `K` above 500 does not lift it; it lets births run to 500, where the
  intermingling is done. The lift belongs to the **people** (the faction): once any of its breeding
  populations reaches 500, none of its bands is capped again, whoever it later loses touch with or
  however it splits.

**The numbers.** `K` is chosen so an isolated starting band ceilings near 150. Each other people a
faction stays in touch with adds its lines, so touch with two or three others carries the union to
~500; growing to 500 people while that touch holds lifts the inbreeding ceiling for good, and the
next ceiling takes over.

| Breeding population | Lines | Ceiling |
|---|---|---|
| An isolated starting band of 30, and every band it splits into while they stay connected | `L` | ~150 |
| A splinter whose tie with home has bled out | its share of `L` | proportionally lower |
| A people in touch with two or three others | the union, while the ties hold | ~500 — reaching 500 people lifts the ceiling for good |
| The same people after the ties bleed out, short of 500 | its own `L` again | ~150 — births stop until it is back in touch |

**Our own clock.** `maturation_rate` 0.05 makes a generation ~20 turns; a well-fed band doubles in
~35 turns at the reserve and trend bonuses (`demographics_config.json`). A starting band of 30
reaches its ~150 ceiling in about three generations.

**Two ceilings on two different units.** The inbreeding ceiling caps a *people*; cohesion caps
*one band*. For a lone band they land on the same ~150:

| Ceiling | Unit | Lifted by | Video step |
|---|---|---|---|
| Lines × `K` (inbreeding) | the **breeding population** — bands linked by live ties | staying in touch with other peoples | 1 → 2 |
| Cohesion (~150) | **one band** — how many people can keep track of each other | belief on the tile it stands on | 2 → 3 |
| Management (a count of stores and routes) | the **things that hold goods** — stores and trade routes | writing / record-keeping | 7 |

**Shedding goes along routes, not into the void.** Births stop at the ceiling; a group pushed above
it sheds people. A group goes above its ceiling only when a lifter lapses — it walked away from its
partners, or off the tile that held its belief — and then it leaks back down. The people who leave
**walk the network** to a connected band and join it (#690): a band within walking reach, outside
their own breeding population, with room under its own ceiling. They carry no lines. When no band
can take them, the excess breaks off as one group and becomes a new people. **The break-off copies
enough lines to hold its own people** (its head-count ÷ `K`, rounded up), **and the group it leaves
keeps all of its own.** A new people needs enough families to be viable: a group that holds too few
lines to carry its excess does not break off — it stays, bears nobody, and shrinks by its ordinary
deaths. Without that, a small break-off that grew on its parent's lines while in touch and then
drifted away would break off again and again off the one line it owned. Two different peoples each
count a shared line whole, so copying is the existing rule. While the two stay in touch each counts the other's
lines anyway; the copy matters once they drift apart, when dividing would leave the group behind
over its ceiling (its ceiling falls by less than its headcount did) and shedding again. The new
people is itself the next destination: tied, beside them, with room, so a later excess joins it
rather than breaking off a second time.

What falls out without further rules:

- **Other peoples are worth finding.** A lone faction caps at ~150; growth past it comes only from
  meeting someone else.
- **Splitting off costs, once touch is lost.** A splinter that walks away keeps counting while its
  tie with home holds; when it bleeds out, it takes its lines with it and lowers both ceilings. Keep
  new bands in touch — near enough to see, or visited.
- **The gathering reuses contact.** The connection ledger (`.claude/rules/core_sim/connections.md`)
  gains a tie from presence in sight range and bleeds it over ~50 quiet turns; the ceiling reads the
  live ties rather than adding a second notion of contact.
- **Staying in touch matters, not just meeting.** A people met once and left behind stops counting
  once the tie bleeds out. Growth past ~150 needs neighbors kept until the people reaches 500.
- **Contact, not exchange.** Trade is a thing you can do with another people, not the gate. Gating
  growth on trade would make a food good stand in for a social need.
- **Scouting gets teeth.** The thing a scout finds is a **partner**: another faction's band.

Levers: `L` (starting lines), `K` (people per line), contact range, and what belief adds to the
cohesion ceiling. `L × K` must sit above the start size, or the game opens capped.

### Step 5 is a seam — see below

Once the pulls hold a band through enough depletion that it climbs to fields, stored surplus is fixed
to a tile for the first time; how that surplus comes to exist, sit, and be spent is "Step 5:
spoilage, storage, and the granary" below.

## Belief and cohesion (leaning)

How belief becomes something the player feels. Three facts about the existing code and manual
shape it:

- **Religion is already a trait, not a system.** The manual (§7c) puts it on the culture axes —
  Secular↔Devout, Rationalist↔Mystical, Syncretic↔Purist — with sect mechanics as event packs.
  That stands. Belief is not a faith bar.
- **Morale has empty slots waiting.** `docs/plan_civ_wellbeing.md` reserved `culture`, `crowding`
  and `leadership` as morale contributors; nothing fills them. Morale already flows into
  productivity, migration and grievance, and the contributor list *is* the itemized breakdown the
  player sees.
- **Shedding along routes already exists.** `advance_population_migration` sends discontented
  people to the best same-faction band within reach (`.claude/rules/core_sim/campaign.md`,
  Layer 3b). The lineage and cohesion work feeds it; it does not build it.

### Belief is a property of a place

A tile accrues belief from three sources, in the order the contact chain gives them:

1. **Deaths** while a band stands there (the cemetery — evidence of returning).
2. **Gatherings** held there — the contact event from the lineage model.
3. **A monument** — a work-costed improvement whose output is belief, not food. The Göbekli Tepe
   move: it comes *before* walls (step 6), and it is the first improvement in the catalog with no
   yield, which is a new kind of thing for the catalog.

Belief does not decay. An abandoned place keeps its dead.

### Cohesion is a property of a group

**A band can only hold together at about 150 people** (the video's ~150; config) — past that, not
everyone knows everyone. Above that its morale falls and unhappy people drift off to a smaller band
of their own people; with no such band, splitting it is the player's remedy. **Belief on the tile it
stands on lets it grow bigger and still hold together** — shared dead and a sacred place give people
a reason to stay one group. That is the step from band to tribe. This is the second row of the
ceiling ladder, and it is soft: nothing stops at 150, the leak starts there.

**It is not a limit on how many people a tile holds.** Two bands sharing a tile each answer to their
own ceiling. A tile's capacity — housing, sanitation — is a civilization lever on a different unit
(#277, the per-hex cap that improvements raise).

### What belief does, through seams that exist

| Effect | Seam | What the player sees |
|---|---|---|
| Standing on or within reach of your belief is a positive morale term; being away is a negative one, scaled by how much is there | the reserved `culture` morale contributor | "far from the ancestors" on the morale breakdown |
| Above the cohesion ceiling, morale falls; belief on the tile raises the ceiling | the reserved `crowding` slot, built as the `cohesion` morale contributor | "too many to hold together" on the breakdown; people leaving for a connected band |
| Honouring the dead and gathering push Devout and Traditionalist (the manual already names memorialization and ritual authority on those axes) | culture trait vector | The Telling's `sacred_secular` stance reads that axis today |
| Belief is an input to the tether beside stored food and improvements | `SedentarizationScore` | the `roam_settle` stance, the settle prompts |

Nothing new reaches the player directly. Belief changes morale, morale does what it already does,
and the breakdown names the cause.

### The gathering is detected, not commanded

**The sim detects bands meeting.** When bands come within contact range, that is a gathering: lines
merge when the bands are of different peoples, the tile gains belief, and the event goes to The Telling
and the event log, with a turn-orb message the way a discovery is announced. There is no gather
command. The player causes it by moving bands, and learns it happened the way they learn anything
else the world did.

**A gathering place is where a tribe forms.** Bands linked by the supply network that share a
gathering place become a tribe, with a paramount chief or a council of chiefs who take tribe orders
— shared workers, a tribe bench, shared works (`docs/plan_labor_at_scale.md` → "Leaders: four levels
of orders"). Migratory bands form one at a gathering place on their round, without settling.

### Gathering is where culture converges

The culture module already has layer-drift meters, tension and schism (`culture.rs`;
manual §7c "Divergence & Conflict"). Two bands sharing a sacred place **converge** their local
layers. A far band that stops gathering **diverges**, and hard divergence is already defined as
splitting into a new faction. That is the cultural drift a far band undergoes, and it is the same
machinery as the fission rule's independence, fed by the same missing contact.

**Settled by #702.** Convergence is not a gathering-specific rule: bands at a shared place are in
contact, contact makes ties, and #530's contact drift (`docs/plan_contact_and_logistics.md`
§Settled by #530) converges tied bands — #702 built it. What the strain becomes reads the band's
own Syncretic ↔ Purist value:

- **A purist band splits.** When its band layer raises the existing schism risk (past the hard
  threshold for the band scope's trigger ticks) and its people has another band, it alone breaks
  away as a new people, through independence's break-away path, announced with a culture cause.
- **An accepting band never splits.** Its kin are tied to it and, being receptive, drift toward it —
  that is the absorption; no second rule.
- **A people of one band does not split from itself**, which also keeps a fresh splinter from
  splitting again.
- **Any band may split, the home band included.** The amber *may break away* warning is the
  player's guard; a home band that drifts away anyway is a consequence, not something the rules
  forbid.

Levers: `culture.contact_drift.rate` and `culture.split_min_purist` in
`culture_corruption_config.json`. As-built: `.claude/rules/core_sim/ecs-systems.md` (contact drift)
and `.claude/rules/core_sim/independence.md` (the split).

### The decisions it creates

- **Where to stand** — the belief tile or the richer patch; morale against food.
- **Whether to walk to the gathering** — turns and depletion for contact, belief and convergence.
- **Whether to spend labor on a monument** that feeds nobody.
- **Whether a splinter keeps returning.**

### Left out on purpose

A separate religion subsystem; prophets or priests as units; any hard cap on cohesion.

## Step 5: spoilage, storage, and the granary (leaning)

The video's step 5 is that control of stored surplus is the first real power. Before anything can be
controlled it has to exist, sit, and be worth keeping. This section is the order in which that
happens, and where the game stands against it.

**Where the game stands.** The larder has no cap and nothing spoils. No bound on the food stock was
found in the population or labor systems, and `population_cap` in simulation config is a clamp on
*people*, not food. A surplus today is free to hold forever, so the player never feels the need that
storage answers. `docs/plan_early_game_labor.md` decision 7 — carry capacity as the nomad's
population cap, storage the way past it — is **stale**: this doc replaced what caps population with
the lineage/cohesion ladder, and the carry capacity that shipped is what a *worker carries back*
(`forage_carry`), not a bound on the larder.

**Spoilage comes first.** Food that sits past its shelf life rots; storage lengthens the shelf life.
Spoilage is what turns a surplus into a problem instead of a number going up, and nothing below works
without it.

**Food rots when its shelf life runs out (decided, #706; revised #797).** Every unit of food carries
its age: each turn's take lands as a batch, the band eats the fastest-rotting class first and the
oldest batch first within it, and a batch still uneaten when it reaches its class's shelf life rots
then, whole. Nothing rots before its time, so a birth, a party coming home or a band joining in the
meantime eats from it, and the larder shows food that really exists until it goes off. *(The first
version tracked no age and cut the larder each turn to a line, need × shelf life — a mammoth on a
small band lost most of its meat the turn after the kill, food nobody had had a chance to eat. Ray:
that is wrong; it should drop at the end.)*

- Each **keeping class** (config) has one property, `shelf_life_turns`. The first classes are
  `flesh` (meat and fish — short), `fresh_plant` (greens, roots, fruit — longer) and `dry` (nuts,
  seeds, later grain — long). Every fauna and flora species names the class its yield goes into, so
  a gathered shellfish bed and a hunted catfish are both `flesh`.
- The band **eats the fastest-rotting class first**, oldest batch first within a class.
- A band that eats its surplus before it expires never sees rot. How much a band keeps is still
  emergent: sixty people eat twice what thirty eat before a kill expires.
- **Preservation is a longer shelf life, nothing else.** A drying rack lengthens `flesh`'s, a pit
  `dry`'s; "build storage" means exactly "food keeps longer before it rots".
- **A work party's pack rots by its walk.** Cargo whose walk home is longer than its class's shelf
  life rots on the way, which gives a far hunt a natural range; a pack that arrives lands already
  as old as its walk. The rack is at the camp, so it does not dry a pack on the road.
- The rot is its own term on the Food line (`Spoiled`) and in the larder ledger identity.

**Keeping food teaches storage, and rot teaches it fastest (decided, #708).** The intensification
ladder's knowledge ledger already teaches the next rung by practice, over ~20-turn lessons
(`.claude/rules/core_sim/intensification.md`). The storage lesson reads the larder's aged batches. Two
signals feed one accrual:
- **Rot is the fast teacher.** Food lost to spoilage while a surplus sat pays full practice.
- **Kept food is the slow teacher.** Food eaten after it sat a few turns (`storage_kept_age_turns`)
  pays a fraction of rot's practice (`storage_kept_weight`).

A band living hand to mouth never learns storage; a band that keeps food learns it slowly; a band whose
excess rots learns it fast. *(The first version taught by rot alone. Playtesting showed a band can
easily never rot anything, so it never reached storage. Ray: spoilage should be by far the biggest
contributor, but a band should get there without it, just more slowly.)*

**Workers build storage, and storage is two ladder branches (decided, #708).** The improvement
catalog is the intensification ladder (see "The improvement catalog is the intensification ladder"
below). **Camp stores** (carried → drying rack) is held by the band: the rack stands at the camp
and moves with it, so a split leaves it with the parent band and a merge keeps the better one.
**Food stores** (storage pit, then the granary and silo) is held on a tile. Neither is a step up
from the other — they keep different food — so the one rot-taught `storage` lesson unlocks both. The
rack lengthens the shelf life of the band's own meat, which never leaves the band. The pit holds its
food itself, on the tile, and belongs to the band that dug it — "The storage pit is its band's second
larder" below.

**Split by how food keeps, not plant vs animal.** The video's step 4 property is the one that
matters: grain is legible because it keeps dry and can be counted. A food kind carries one property —
how fast it spoils and which method saves it — the way the crafting arc gives a material
characteristic axes (`docs/plan_crafting_and_materials.md`). Not a per-species table.

**The first storage improvements:**

| Improvement | Where it lives | Holds | What it is |
|---|---|---|---|
| Drying rack | at the camp, moves with the band | cures meat and fish | a nomad's storage — slows rot without rooting anyone |
| Storage pit | fixed to a tile, owned by the band that dug it | dry goods only, up to its capacity | its contents are on the ground, not on your backs, so leaving means leaving them — the stored-surplus tether `docs/plan_settlement_population.md` describes, finally existing |
| Sealed pottery | later | everything | a crafting-arc material, not a storage rung |

**Fixed storage is two branches, by what they hold.** Food storage holds dry food only and climbs
**Storage pit → Granary → Silo**; goods storage holds everything else — hide, wood, gear — and climbs
**Storehouse → Warehouse**. They are separate because a granary is the food tether this arc is about
and a storehouse is not; folding them into one ladder would make "raise the granary" also mean "store
hide". (Named with Ray; rung costs and capacities are not set.)

**Directed labor and consent.** The band's leader is not what this adds — a chief (or an elders'
council) comes earlier, from work that needs an organiser (the last bullet below). What it models is
the **band's consent to directed labor**:

- **The band sets how much direction it tolerates.** The manual's Hierarchical↔Egalitarian axis
  (§7c: acceptance of stratification, ease of command-chain mobilization) is exactly this. An
  egalitarian band bears a short stretch of directed labor and then grievance climbs — the leveling
  mechanism in our vocabulary. A hierarchical band bears far more.
- **Each completion pushes the axis toward Hierarchical.** Temporary prestige becoming rank is the
  axis drifting until direction is simply accepted — the band's leader ruling more and consulting
  less. The axis decides which kind of leader the band has; The Telling narrates it, then a line of
  them. No king button, the same emergent shape as the settlement label.
- **The reserved `leadership` morale contributor** is positive while directed work is completing —
  a chief who delivers is followed.
- **The chief comes first.** A band gains a chief (or, Egalitarian, an elders'
  council) once it has done enough that needs an organiser — finished Cultivates and Tames, a split,
  the hexes it walks following a herd, reaching a settlement stage — so migratory peoples get one
  too. The axis above
  decides which kind of leader the band has, never whether it has one. What the chief does is take
  band orders from the player: `docs/plan_labor_at_scale.md` → "Leaders: four levels of orders".

**Order for the arc (leaning):** spoilage with the storage lesson → the tile-source seam
(settlement arc) with storage as its first branch → the granary as a tether. Directed labor and the
`leadership` term do not wait on the granary. The chief itself is not on this line: it arrives once a band has done enough work
that needs an organiser (#859), before any of it.
**Measured (#705):** a starting band on its starting tiles runs **no** surplus — net ≈0 once its
starting larder is spent, on every biome measured (see "The push is depletion" above). The storage
lesson's pace therefore cannot be set against a starting band; it has to be set against whatever
first raises a band's income past its consumption.

**There is no carry cap (decided).** The stale plan decision above argued for a hard bound on what
a band carries, so that a fixed store would be the only way to hold more. Spoilage is enough: food
carried spoils at the base rate, food in a fixed store spoils slower, and walking away from your
store leaves its contents behind. The bound on a nomad's larder is **emergent** — what the band can
eat of each batch before its shelf life runs out — and no separate carry rule exists. It
moves with band size and with technique, which is what makes it not a carry cap.

**"Away from your storage" needs no distance rule.** Food spoils at the rate of *where it is*
(carried, or in a store), and a band draws on its store only while it is within `reach_tiles` of it.
A band beyond reach is cut off, and the contents stay on the tile spoiling slowly. With no carry cap,
the first turns differ from today only in that food above a class's line rots — which is the signal
that teaches the storage lesson — while a well-fed band's runway still grows up to its shelf lives,
and the rot shows on the Food line as its own term.

### The storage pit is its band's second larder (decided, #709)

*(This replaced "the granary is a supply-network node with no people in it". Two things killed it.
Pooling evens food out per person, so a node with no people has a fair share of zero and would be
emptied into the nearest bands every turn. And every level of organisation above the band —
`docs/plan_labor_at_scale.md` → "Leaders: four levels of orders" — needs a store to have an owner:
a chief's "keep N turns of food" order counts its band's food; a tribe's shared works are the
tribe's while "a work that belongs to one band's camp is that band's"; a tribe replaces automatic
pooling with "who comes first when the network runs short"; a city begins with "its first
administered store … and the rations drawn from it"; a nation keeps stores filled by tax. An unowned
pit shared by every band of a people would be counted by two chiefs at once and would have no
place in any of those.)*

**A store belongs to whoever built it.** At this step that is a band; a tribe's granary (a shared
work) will be the tribe's, a city's the city's. Sharing between bands goes through what already
exists — automatic pooling today, the paramount chief's order once there is a tribe — and never
through the store itself while its owner stands in reach of it. **A store whose owner has walked out
of reach, and a tribe's store, are holders on the network** (`docs/plan_logistics.md` §5.2): neither
has the fault above, because no chief counts the first as his own and the second has an owner.

- **The owner is the band whose crew dug it.** It is set when the first crew places the pit. A split
  leaves it with the parent band, as it leaves the rack. Bands do not merge.
- **An owner that is gone hands the pit to the next crew.** When the owner no longer exists or is no
  longer of the pit's people (it broke away), the pit has no owner until a band of the pit's people
  crews it, and that band becomes the owner — the way a road with no keeper is adopted by re-issuing
  its build. While it has no owner nothing goes in, its contents keep rotting, and any band of the
  people in reach may draw on it (`docs/plan_logistics.md` §5.2).
- **Food goes in as it is gathered.** The dry food that came into the owner's larder this turn — its
  takes, the packs that landed — goes into its pits within `reach_tiles`, up to each pit's capacity;
  what does not fit stays in the larder. Only the classes the pit preserves go in (dry). The opening
  reserve and food that pooled in stay in the larder.
- **The meal eats whatever is closest to rotting first, wherever it sits.** Across the band's
  larder and the pits it owns within reach, the food eaten this turn is chosen by the shelf life it
  has LEFT where it is kept (the class's shelf life there, less the lot's age), least first: a
  larder lot against the larder's life, a pit lot against the pit's life for that class. Before the
  meal the pit-held lots among them move into the larder, keeping their ages, and the meal eats
  them in full that turn, so food moved out of a pit never sits in the larder to rot. A pit lot
  that is not eaten this turn stays in the pit. On equal time left the larder comes before a pit,
  the nearer pit before a farther one, then the class that rots fastest, the older lot and the
  longer-stored lot. Deposits are unchanged: they fill the nearest pit first, up to its room, and
  food is never moved out of a pit to make room.
- **Food in the pit keeps the pit's shelf life.** Dry food in a pit keeps 120 turns against 60 in the
  larder, and rots at the end of it, whole, as larder food does. The pit's rot is the pit's own; it
  is not on any band's Food line. A band no longer lengthens its larder's shelf life by standing near
  a pit — the food that keeps longer is the food in it.
- **A pit has a capacity, in food units, per rung** (`demographics_config.json` →
  `keeping.fixed_stores`, opening value **400** for the storage pit). 400 is about 150 people for 20
  turns at the shipped eating rate; a 30-person band eats about 4 a turn, so one full pit feeds it for
  about 100 turns. The cap bounds what one pit holds; what bounds a people's storage is the work to
  dig and keep more pits. Later rungs (granary, silo) are larger capacities on the same rule.
- **A pit that has fully filled in loses its contents.** An unkept pit takes nothing new from the turn
  its meter drops below full, keeps what it holds while any of it still stands, and loses the lot
  when its meter reaches the branch root (`docs/plan_logistics.md` §5.2).
- **The food a band can reach counts as its food.** Its runway (`turnsOfFood`) and its fertility
  reserve count the larder plus its pits within reach, so a band with an empty larder and a full pit
  does not read as starving.
- **The pull to stay.** The pit's contents count in the people's surplus on the `SedentarizationScore`
  beside the larders. Walking out of reach does not move them off the score — the food is still the
  people's — it moves them out of the band's reach, which is what the player loses by leaving.

## The improvement catalog is the intensification ladder (decided)

**The finding.** `docs/plan_settlement_population.md` §"Improvements — the atom; a config catalog
by class" specifies a catalog: class/type, footprint, occupancy, `labor_draw`, `build_cost`,
`yield`, `decay_rate`, `prerequisite`. It was written before the ladder shipped. The intensification
ladder (`.claude/rules/core_sim/intensification.md`, `core_sim/src/data/intensification_ladder.json`)
*is* that catalog: a rung has a branch, an order, a verb, `unlock_knowledge`, `earns_knowledge`,
`requires_rung`, a `site_requirement`, `build.work_cost`, `upkeep.{work_per_turn, scaled_by,
meter_decay, grace_turns}`, and a materials half. The catalog's fields are the ladder's under older
names:

| Catalog field | Ladder field |
|---|---|
| `labor_draw` | `upkeep.work_per_turn` |
| `decay_rate` | `upkeep.meter_decay` |
| `prerequisite` | `unlock_knowledge` |
| `build_cost` | `build.work_cost` + the materials half |
| `yield` | the branch's payoff config — as cultivation's payoffs live in `labor_config` and pastoral gains in `fauna_config`, never in the ladder file |
| `occupancy` | a dwelling branch's payoff |
| `footprint` | not carried over (see below) |

**The ladder is already generic.** Five branches ship — plant, animal, route, forestry, extraction —
each keyed to one position per source (`RungStanding`), built and held through the one build engine
("the seam both tracks call"), learned by practice. A sixth branch is config.

**What is genuinely new: a branch whose source is a tile.** Every shipped branch climbs a patch, a
herd, a route link, a stand or a deposit. Storage, belief (the monument), defense (walls) and
dwellings have no source under them; their source is the ground. The one prerequisite slice is: let
a branch key its standing to a tile. Then:

| Branch | Rungs | Learned by | Payoff lives in |
|---|---|---|---|
| Camp stores (on the band) | carried → drying rack | rot teaches `storage` | the spoilage config: the shelf life a rung gives a class |
| Food stores | storage pit → granary → silo | rot teaches `storage` | the spoilage config: the shelf life a rung gives a class |
| Belief | gathering ground → monument | gatherings | the belief config |
| Defense | walls (arc #693, later) | — | — |
| Dwellings | settlement arc | — | occupancy |

**Whoever gets the yield keeps the rung (decided).** A food or extraction site is kept by its own
crew before that crew collects (`docs/plan_site_crews.md`); a road by the band's Roadwork pool. For a
tile branch the rule is: **the band that draws the rung's yield contributes its keeping workers** — the band drawing food from a field, drawing from a store, standing
on a monument's belief. A store within reach of two bands is kept by the one drawing on it; a rung
nobody draws from decays after its grace. Drawing on a store already means being within
`reach_tiles` of it, so this is the network-node rule stated as who pays.

**What comes free.**

- **Keeping by reach gives "walk away and your granary rots"** with no new code: no band within reach
  draws on it, so nobody keeps it, so it decays after its grace.
- **Materials are already a rung cost.** A rack wants wood from the forestry branch and a wall wants
  stone from extraction, priced the way a pen's hurdles are.
- **The client already renders a ladder** — its meter, turns remaining and blocked reason — so a tile
  branch appears on the tile panel the way a patch's rungs do.

**Left out on purpose: footprint and multiple improvements per tile.** One position per tile per
branch. The ladder's argument is that one position cannot express a contradictory state — the
Field-99%-Cultivation defect in `docs/plan_standing_upkeep.md` §2.8 — and a footprint budget
reintroduces exactly the many-meters-per-place shape it retired. Footprint is the arcology problem.

**What this changes on the board.** The settlement arc's catalog phase becomes the tile-source seam
and is small. Storage, the monument and walls become branch configs plus a payoff each, blocked only
on that seam and never on a catalog engine.

## Writing: the third ceiling caps management, not people (decided)

> **Widened by the logistics design (2026-12-17):** the books are kept **per level of the chain**
> (band, tribe, city, nation), not per people, and count every store, lane and delivery for every
> supply class; writing also gives foresight. Turn 1 reads the same. See
> `docs/plan_logistics.md` §3.10 "The books are the network's records".

### What exists

- **The Telling already has writing as a medium.** `voice.mediums` climbs oral → painted → written
  (`beat_config.json`, `telling/medium.rs`), gated on `discovery.progress.writing >= 1.0` (it was
  `sedentarization.score >= 70` and `discovery.progress.cultivation >= 1.0` before #712), never
  regressing. It is **presentational only**, by rule:
  it changes how the telling is shown and selects no copy. The concept's fourth rung, `archive`,
  was deliberately not shipped because no sim state could gate it.
- **The knowledge ledger** teaches lessons by practice (~20 work each). Writing has no lesson.
- **Tallies and marked staves** are wayfinding-kit flavor (`equipment.json`). Nothing counts.
- **Nothing keeps records**: no store knows its contents beyond a number, no polity knows what it
  is owed, nothing caps how many things one faction can run.

### The unit: things that hold goods

The video's claim is that writing was invented to track *things* — ration lists, inventories,
payments — not people. A field or a pen needs no books: the band that eats from it keeps it. A
**store** and a **route** are different: they hold goods that are in nobody's hands right now.
**Writing tracks goods in storage or in transit, and nothing else.**

- **A store counts** once it is a fixed rung (a pit or granary). A rack at the camp is watched by
  the people who live beside it.
- **A route counts** once traffic runs on it (a trail or better with hauls moving). A path nobody
  sends anything along is walked, not managed.
- **A faction has a management capacity** — a small number to start, a config lever like `K` and
  the cohesion ceiling — and writing lifts it. It is also how far a city's ruler and a faction
  leader reach: over it, their orders are carried out worse, the same lossy shape
  (`docs/plan_labor_at_scale.md` → "A leader can only run so much well").

### Above the ceiling: lossy, never a refusal

Over capacity, the excess stores and routes are **unaccounted**: a share of what moves through them
is lost to miscount, shown on the Food line as its own term the way rot is. The player can still
build a fourth granary and haul along a fifth route; they lose some of it, visibly, and the loss
says why. Three reasons for lossy over hard:

- **The same shape as the other ceilings.** Cohesion is a morale slope, spoilage bounds a larder
  without a cap. A refusal would be the ladder's first hard wall.
- **The loss is the practice signal.** Rot teaches storage; **miscount teaches writing.** Each
  ceiling's cost is what lifts it.
- **It reads as history.** The tablets were invented because grain went missing between the field
  and the ration bowl.

### The lesson, and the medium

Writing is a knowledge-ledger lesson whose practice signal is **traffic through managed things** —
pooling and hauls between stores — with miscount making it urgent. A lone band on one patch never
learns it and never needs to; a faction running three granaries and two routes learns it quickly,
faster once it is over capacity and bleeding. **The Telling's written medium follows the lesson**,
replacing the two unrelated signals that gate it today, so there is one truth about whether a
people can write; `archive` becomes reachable later for the same reason.

### Left out on purpose

Payments between factions — what one polity owes another — is the same idea one step later and
waits on multi-faction (#513). Capacity counts only your own stores and routes; the cross-faction
ledger is its natural extension.

Levers: management capacity at start, what the writing lesson adds to it, the miscount share, and
the lesson's pace.

### As built (#712)

- **A store on the books is a granary or better**, not a pit. The pit is its band's second larder
  (#709): one band fills it and draws on it, so it is watched the way the rack is. The granary is the
  first store sized for a people, the one the city stage reads, and the first that holds enough
  surplus to move around. The cut is a config rung (`books_from_rung`), the shape of the city stage's
  `min_store_rung`.
- **A route on the books is a pooling link of a network that shipped goods this turn.** A road is a
  tile, not a path; the object goods travel over is the logistics link between two bands. Every
  link of a network that shipped counts, since the shared pot does not say which link carried what. A work party's haul is
  not on the books: its own band carries it home, the way a field is kept by the band that eats it.
- **The loss is spread, not aimed.** Over capacity, every thing on the books loses
  `miscount share × (kept − room) ÷ kept` of the food moving through it — into a granary, or shipped
  along a link (charged to the sending band). Naming *which* granary is the excess would need an
  ordering the player cannot see; the shipped leader-reach loss (#870) has the same even shape. Food
  only: the loss is a Food line term, and a material loss would show nowhere.
- **The lesson is practised by each thing on the books that carried traffic this turn**, credited
  once per people per turn, faster while over room. A people with no granary and no link never
  practises it.
- **The player-facing word is "Books"** — "Books: 5 kept, room for 3" — because "capacity" read as
  carry capacity. A tooltip says what is on the books: granaries and the routes goods moved along.
- **A ruler's and a faction leader's reach** reading this number waits on the levels that have them
  (#856, #858).

## One work party: hunt and forage are the same thing (decided)

### Why the current shape exists

- A **local hunt** is a labor assignment on a resident band. Its leash is `band_work_range` +
  `hunt_leash_tiles` (2 + 3 = 5, `LaborConfig::hunt_reach()`); out of leash, the assignment lapses.
  The 5 was set so the herd did not roam out of range once a hunt was set up — in hindsight, a patch
  over the wrong model.
- A **hunt expedition** is a detached party (a `StartingUnit` cohort with the `Expedition` component
  and deliberately no `ResidentBand`) that retargets to the herd's live tile each turn, lives off its
  kills, and **drops off** to the home band whenever the herd is within `drop_off_within_tiles`
  (3, `expedition_config.json`). Otherwise it hunts until the pack fills or the surplus is spent,
  then walks home and folds back. See `.claude/rules/core_sim/expeditions.md`.
- **Forage** is a labor assignment on a resident band, range `band_work_range` (2), into that
  band's own larder. It has no far mode and no carry-back of any kind. A band split off with
  `split_band` and walked to a far patch forages it into its own larder with no way to send food
  home, because a shipment launch is gated on a connection tie and two bands beyond sight range
  hold none (`.claude/rules/core_sim/connections.md`).

Two hunt commands and one forage command, three mechanisms, for one activity: workers go where the
food is and the food comes back.

### The model

**Assigning workers to hunt or forage is the only command. The workers are still the band's; they
are just somewhere else.**

- **The sim places the party at the source.** No split, no move order, no follow order. A hunt
  party follows the herd on its own, because that is where the source is; a forage party stands on
  the patch, because the patch does not move.
- **The party is an EXTENSION of its home band, not a peer in the network.** The asymmetry is the
  whole rule, and it is what keeps the band that spent the workers the band that gets the food:
  - **Its take flows home, always** — to the band that sent it, exactly as a local assignment's
    take does. A party working near another of your bands does *not* hand its take to that band.
    What the home band then does with the food is the ordinary band-to-band network's business:
    `balance_supply_networks` may well redistribute it per capita across the component, but that is
    the home band's connectivity spending the home band's food.
  - **Its home band feeds it, always** — the same owner as the take, which is the point. The
    party's people never left the home band's cohort, so that band's ordinary population
    consumption covers them wherever they stand, and **no other band ever pays for a party it did
    not post**. A band standing beside a stranger's party may have no food to spare, and acquiring
    somebody else's obligation is not a thing proximity should be able to do to you.

    An earlier draft had feeding come from *whichever component the party stood in*, on the
    reasoning that proximity makes keeping people alive cheap. It was wrong twice over. It splits
    the owner of the cost from the owner of the benefit — the very thing the take's rule exists to
    prevent — and it lets any nearby camp quietly subsidise a far posting, which drains the
    provisioning pressure that makes distance a decision at all. Proximity already pays for itself
    in the right place: a shorter walk is what it buys.

    **The settling pull survives in a better form.** Founding a camp near good ground still extends
    your working reach — that camp posts its own short-run party, rather than feeding someone
    else's long-run one.
- **There is no haul command and no destination to choose.** The party is wired to its home band at
  creation and the flow runs both ways along that one tie — supplies out, cargo back. Assigning
  workers stays the only command. (This retires the earlier "a shipment to any band the player
  chooses", which was a second command in all but name.)
- **Unassigning brings them home.** The existing fold-back (`fold_party_into_band`) settles workers,
  pack and materials into the band. There is no merge, because they never stopped being the band.
- **Hunters and foragers stay labor.** The party earns per-turn income into its larder the way the
  assignment does today. The lumpy raid model, its forecast and its completion rules go away with
  the expedition.
- **Distance is paid in WALKING, and the party runs as a CARAVAN (decided).** The party hunts or
  gathers exactly as any hunt or forage does. When the take fills **one worker's pack**, that worker
  carries it home, delivers it, walks back and rejoins; the rest keep working meanwhile. Nothing is
  drawn on the map — it is only how the sim resolves the turn.

  This replaced an earlier model that paid distance with two tuned terms — a fixed share of the
  party permanently "carrying", and friction on what arrived. Both were numbers somebody picked.
  Under the caravan the share on the road **falls out** of carry, kill rate and distance: with a
  per-worker take `r`, a pack `L` and a one-way walk of `w` turns, the share working is
  `L / (L + 2·w·r)`. That gets the economics right where the fixed share could not — game that fills
  a pack slowly loses almost nobody to walking, game that fills one fast loses a lot — and more
  workers land the first load sooner, because the first pack fills at the whole party's rate.

  **The ceiling it implies is worth knowing when tuning.** As the take rate grows, what a worker can
  deliver home tends to `L / (2·w)` — one pack per round trip. At a distance, *carry and the road*
  bound a far posting, not how fast the source gives. Far enough out a posting delivers almost
  nothing: **a range cap nobody had to pick a number for.**

  **Friction is not charged on the party.** The walk already is the cost of distance, so a loss term
  on top would count it twice. Food going off on a long walk is spoilage's business (#706).
- **The walk is measured to the APRON, not to the hex.** A source inside `band_work_range` (2)
  posts no party at all; beyond it the walk each way is `hex_distance − band_work_range` — so an
  8-hex source walks 6 out and 6 back, 12 for the round trip, never 16. This is what makes today's
  local hunt and forage fall out of the one model rather than sit beside it.
- **The work row states the AMORTIZED rate**, averaged over the whole cycle including travel — six
  food arriving after a six-turn round trip reads `1.0 /turn`, never `0.0 · in transit`. That is
  what makes a near row and a far row comparable numbers on one board.
- **Trails come free, and they PROMOTE a far posting into a near one.** `reach_tiles` is widened by
  whatever road runs between the endpoints, and automatic pooling is the only road traffic there is.
  The road's widening comes off the walk, so a distant posting starts expensive — workers spending
  their turns on the road — and if it is worked steadily the trail it wears shortens the walk until
  the road covers the run, every pack is delivered the turn it fills, and nobody walks at all. The
  distance bite and its escape hatch are one mechanism, and the player discovers it by doing. Roads
  should also raise what a worker carries, which lifts the far-posting ceiling above; that is the
  route ladder's to build.

What the earlier "treat the party as a split-off band" idea was buying — network pooling and the
ability to send food along a trade route — comes from the party being an **extension of its band**,
not from it being a separate band. A separate band would have needed a merge verb and a move order
per turn; a peer network node would have handed the take to whichever band happened to be nearest.

### What goes

- The local-hunt leash: a party that follows the herd never goes out of range.
- `drop_off_within_tiles`: redundant with `reach_tiles` once the party flows along its home tie.
- The hunt expedition path, its forecast, and the second hunt command.

The launch-time provision draw scaled by distance (`provision_draw_per_worker_per_tile`) stays:
it is the larder a **scout** or **trade** party carries out, and the hunt expedition never read it.
A work party draws no provisions — its home band feeds it (see "Who eats what" below).

### Who eats what (decided)

**The home band feeds its party, and nothing about feeding is modelled at the source.** The party's
people never left the band's cohort, so the band's ordinary consumption already feeds them wherever
they stand. **The whole take goes into the load and walks home.** Supplies need no mechanism of
their own: the porters carrying the take home carry supplies back out on the return leg.

So a party's food is the band's food, exactly as a local hunter's is. A fibre or stone party costs
the band what those workers would cost at home; a hunt that catches less than its hunters eat costs
the band the difference, near or far, and that is the hunt's own balance to tune rather than a
warning for each sheet to issue. What distance does cost, honestly, is the pipeline: during the walk
out and the first pack's fill the band feeds the party and receives nothing yet. A party still has
no store of its own — its larder is a pack in transit, never a place, so nothing about it tethers
anyone.

**It replaced an eat-first rule, and the reason is worth keeping.** The first cut had the party eat
from its own take before anything walked home, with any shortfall a deficit the home larder had to
cover or the posting folded back. It was bookkeeping — the band's consumption already fed those
people, so the eaten share had to be credited home again to avoid charging them twice — and the only
physical thing it changed was which food walked. What it produced was a deficit, a supply gate, a
fold-back, an event and four readouts, which together told a player looking at a thin hunt that food
was "arriving home" while no load ever did. Abstracting it out removed all of it and lost nothing
the model needed.

*When* a far party's cargo is delivered was the decision this slice owed, and it is answered above:
there is no launch gate to rethink, because there is no launch and no shipment to gate. The party is
wired to its home band at creation, goods flow along that tie every turn, and what distance costs is
the walking rather than permission.

### In the anthropology

Binford's forager/collector distinction: foragers move the whole camp to the food; collectors send
task groups out from a base camp and bring the food back. The shift from the first to the second is
the recognised step toward sedentism. The base camp is the gathering point; the trails are the
routes.

### Tasks

Three, and the first is built **UX prototype first** — the hunt and forage panel, with the far
case and the party reading as part of the band, before any sim code. *Done: three shapes were
rendered and the WORK ROW shape was chosen — a far party's state hangs off the same board row that
staffed it, so there is one place to look for every work item.*

1. **The work party** — hunt and forage share one model, in one PR: placement at the source, herd
   following for hunt, the home-band tie, the caravan beyond the apron, fold-back on unassign.
2. **Retire the expedition hunt path and the leash** once the work party covers everything they
   did.
3. **Client: the hunt and forage panel**, prototype first.

## Nothing is open outside a task

Every decision this doc leaves unmade is owned by an issue, so it cannot be lost:

- **The founding-family levers** — `L` and `K` — are set in the ceiling slice (#688): an isolated
  starting band ceilings near 150. ~~The contact range~~ is **decided** on the line-merge slice
  (#689): contact is the connection ledger's own contact-this-turn stamp (the sight sweep and an
  expedition's flush), with no range of its own. See `.claude/rules/core_sim/campaign.md`
  "Another people's lines count only while in touch".
- ~~**When a far party's haul is delivered, and what gates its launch**~~ — **decided** on the
  work-party slice (#684), before implementation, and it dissolved rather than resolved: a standing
  posting has no launch and no shipment, so there is nothing to gate. See "The model" above.
- ~~**The storage lesson's pace**~~ — **set** on the lesson slice (#707): a lesson cost of 20, the
  same as the other rung-2 lessons, and a band earns one full turn of practice on any turn its larder
  rots at least one turn of its own need (`storage_lesson_rot_turns`), in proportion below that.
  Playtesting adjusts both dials. See `.claude/rules/core_sim/campaign.md` → "Rot teaches storage".
- **Why moving never paid** — the measurement (#705).
- **Writing, the third ceiling** — the design task (#712).

Decided since first listed: **belief is per place** (it exists to promote settling *there*; whose
dead are in the ground is The Telling's to narrate). **People shed with no route stay** — they leave
only when there is somewhere to go; when no practical band can take them, the second choice is to
break off *as a group* and form their own faction (#690, copying enough lines to hold its own people, or not breaking off
at all if the parent holds fewer — see "Shedding goes along routes"). **Everyone in a
work party eats** — the party feeds itself from its own take, and what is left goes to the connected
band or rots; a party has no store, so nothing of its own to tether it. The monument's upkeep and
decay are a rung's, like any other (see the catalog section).

## Related

- `docs/plan_settlement_population.md` — tether, decay, emergent settlement label
- `docs/plan_band_fission.md` — the split verb; independence = disconnection + grievance
- `docs/plan_early_game_labor.md` — the first-act labor model; its carry-cap decision (7) is superseded here
- `docs/plan_intensification.md` — actual vs sustainable income (the push)
- `docs/plan_exploration_and_sites.md` — scout/hunt expeditions, wondrous sites
- `docs/plan_the_telling.md` — stance vectors, the story that binds
