# Plan: Labor at Scale — the player sets the floor, the sim staffs the crew

Status: **design.** The spec for [#842](https://github.com/rwalker123/falcon/issues/842). Parent arc:
[#179](https://github.com/rwalker123/falcon/issues/179) (Early-Game Labor).

It amends two earlier specs, and where they disagree this doc wins: `docs/plan_harvest_floor.md`
(the crew stepper is retired — a source takes a floor and an optional max, and the sim staffs it) and
`docs/plan_site_crews.md` §2.4 (the build queue and its Build mark are retired — builds join the
site's crew and rank by the site's one Priority).

## Why this doc exists

Every worker is placed by hand. Early that is the game: ~50 workers, a new one every few turns, and
each placement is a real choice. Once population takes off, new workers arrive every turn and placing
each one is a chore. At a million workers it is impossible.

**The rule this design is held to: the player's work must not grow with population.** If doubling the
people doubles the clicks, the design fails eventually, however good the automation.

## Decided

### The player sets the floor; the sim sets the crew

The compose sheet already has two independent inputs: the **floor** (how much to leave standing — the
`Everything` / `Best` / `Learning` presets over the draggable chart) and the **crew** (the stepper).
The floor is the real decision. The crew's two useful sizes already follow from it, and the sheet
already names them:

- **hold it after** — the crew that takes what regrows at the floor each turn (the *keep* rate);
- **reach the floor** — the crew that draws the source down to the floor (the verdict's
  *"N gatherers would reach the floor"*; *clear it now* is its one-turn form).

So the player stops choosing a headcount. They choose the floor, and the sim staffs the crew from it,
every turn, out of the band's working-age people.

### The crew stepper is retired; a MAX replaces it

There is no hand-placed crew and no per-row override. A source carries an optional **max**: the most
workers the sim may put on it. It exists for the case where the player wants fewer hands on a source
than would help — *"only 2 here"* — to spare the herd or save hands for something else. No max means
the sim staffs to whatever the passes below allow.

### Staffing runs in three passes over the band's priority list

Each source's existing **Priority** (`High` / `Normal` / `Low`) orders the band's sources. Each turn,
working-age people are assigned in three passes:

1. **Hold, kitted.** In priority order, staff every source up to its *hold it after* crew, using only
   workers who can be kitted for that source.
2. **Reach, kitted.** If kitted workers remain, staff sources further, up to the crew that reaches the
   floor, again in priority order.
3. **Bare hands, where they help.** Workers who cannot be kitted are assigned, in priority order, only
   to jobs where a bare-handed worker actually adds value — see "Pass 3, and what is left over".

**Scouts come off the top.** The scouting range (see "Scouts: a range, not a count") is an explicit
player order, so it is staffed before pass 1 — scouts with wayfinding gear before bare-handed ones —
and every pass staffs from what is left. When people are short, the sources go short, not the range.

**Within a priority, sources take turns, nearest first.** Each pass deals one worker at a time to
every source in the priority group that still wants one, in order of distance from camp (ties keep
the order they were added), until the group is full or the people run out; only then does the next
priority get that pass. Two equal sources split the band evenly, and an odd worker goes to the nearer
one. Distance never drops a source: the player asked for it, so a far source is dealt every round,
just after the nearer ones. Each source's Max and each pass's crew still bound what it gets.

**High jobs fill first, then Normal, then Low.** Each priority group gets its full crew, armed or not,
before a lower group gets anyone. A full crew is the hold crew, or the crew that reaches the floor where
the player set one below Best. Keepers still come first on every site. What is left is then shared out by
the passes. Within one priority, a worker with gear is placed before one without.

**"Kitted" means kitted for that source's job.** A worker is kitted for a source when the band's pooled
items can arm them under the source's kit — the same coverage the sim already resolves per row, with
scarce items settled by Priority as they are today (`settle_scarce_store`).

**"Can contribute" is the sim's own answer.** A bare hand contributes where the crew-take curve still
rises when one more unarmed worker is added: a forager without a basket still gathers, a bare-handed
hunter against an animal whose `defense` they cannot clear adds nothing. No new rule — the take model
already answers it.

**A source's MAX caps every pass.** No pass puts more workers on a source than its max.

**A source below its floor gets no takers.** It takes nothing until it regrows past the floor, so its
take is skipped until there is something above the floor to take. Staffing is re-evaluated every turn,
so it is picked up the turn it crosses.

**Its keepers are still sent.** An improved source (a tended patch, a farm, a tamed herd, a pen)
owes its keeping every turn, whether or not anything is harvested. Without keepers it rots back down
the ladder and never grows back, so pass 1 staffs a below-floor source's keeping crew and nobody else.

**Crews are re-evaluated every turn, and workers move freely.** A worker may be on a different source
each turn; no smoothing holds a crew in place.

**A pen is hold work** — staffed in pass 1 at its hold count. **Roadwork is hold work** — staffed in
pass 1 at the crew its keeping bill needs.

### Per-source settings are the bottom layer, and leaders add the layers above

The floors, priorities, maxes and rung builds above are what the player sets on each source. As the
people grow they gain leaders — a band's chief, a tribe's paramount chief, a city's Mayor, a nation's Ruler — and each
leader takes goals from the player and sets the layer below it. See "Leaders: four levels of
orders". Nothing is taken away as the game grows: a lower layer stays reachable, a click or two
deeper.

## Decided — builds, the bench, and what each kind of work takes

### Builds join the site's crew — there is no build queue

A site's crew already keeps it and harvests it (`docs/plan_site_crews.md`). It builds it too: when
the player starts an improvement on a site, its builders and their build kit join that site's crew.
There is no separate build queue and no Builders role, so **builds on different sites run in
parallel**.

- **The player starts a build from the site's rung control** — the row's existing `⌃` button and the
  "Take it to…" rung card it opens. The site's sheet shows the **same control**, not a second one: one
  widget — the **work strip**: the rung mark, the `⌃` button and its card, the floor glyph, `⚠`, then
  the crew number and its crew bar — so the row and the sheet can never disagree. While a build runs the button becomes its
  in-flight chip, filling with progress, with the builders and turns left in its tooltip.
- **A rung caps its builders.** Each rung states how many hands can work on it at once (a per-rung
  config value beside its work cost — e.g. a farm takes up to 4 sowers). A build never takes more,
  however much work is left.
- **A tile caps everyone working it.** Keepers, builders and harvesters together never exceed what the
  tile can hold.
- **A build ranks by its site's Priority.** There is no separate Build mark; the site's one Priority
  covers its keeping, its build and its harvest (this retires `docs/plan_site_crews.md` §2.4's Build
  mark).
- **One builder on every build, ranked by its site's priority group.** Keepers come first on every
  row at every priority (keeping an improvement from sliding down its ladder is the claim that
  never rots to pay for new ground). Then, per priority group High to Low, each of the group's
  builds that can make progress gets one builder, then the group's hold crews. A hold crew is a
  food take, not rot protection, so a Normal row's hold crew does not beat a High build, and a
  Low build still gets its builder before the Low hold crews.
- **A crew rounds once.** The keeper keeps first and gathers with what is left, so a row's heads
  are `ceil(keep_hands + gather hands)`, not `ceil(keep) + ceil(gather)`; the fraction of a hand
  of keeping rides inside a gatherer's head. A row with nothing to take (a tile or band
  improvement, a source at its floor) gets `ceil(keep_hands)` heads. `keepersStaffed` counts the
  heads whose turn is entirely keeping (`floor(keep_hands)`, plus one when the row has no other
  head).
- **Then builders round-robin within a priority.** High builds each take one more
  builder in turn until every High build is at its cap; only then do Normal jobs get anyone, then Low. Within a priority
  group, builds are staffed before sources reach toward their floor.
- **A bare-handed builder builds**: build gear adds to what each builder delivers, it is not required
  to deliver anything. So builds are pass-3 destinations too, and "kitted" for a build means holding
  the build kit its rung uses.
- **A half-built rung nobody works rots**, as it does today.
- **Roads are built the same way**: a road build's builders join the road's own row, beside its
  keeping.

### The bench: several orders at once, each with a crafter limit

The bench is not a site, so it keeps its orders. The player adds them, as today. What changes is that
**several orders run at once** and the sim staffs them; the player no longer sets `bench_crew`, and
the Crafters stepper is retired like the Builders one.

- **A recipe caps its crafters per item.** Each recipe states how many hands can work one item at once
  (a spear 1, a sled 2 — a per-recipe config value). An order may take that many per item it still
  has to make, so a batch (*Baskets ×2*) works its items side by side, and twenty crafters never land
  on one spear. The value is each recipe's `crafters_per_item` in `core_sim/src/data/recipes.json`
  (#852): 1 for a thing one person holds and shapes (spears, clubs, hoes, snares, the awl), 2 for a
  thing a second pair of hands holds while the first lashes or weaves (the sled, baskets, hurdles, the
  tanning frame, the loom, the road tool sets).
- **Orders are staffed the way builds are.** A High order is filled to its cap ahead of every Normal and
  Low job. Within one priority, an order's first crafter waits for the hold crews, then the orders fill
  round-robin up to their caps.
- **Each order carries a priority**, and it ranks against sources on the one priority list. So a High
  craft order can take kitted workers ahead of a Normal source's reach crew — some kitted workers are
  spared for the crafting the player asked for.
- **Materials are set aside per item, all or nothing.** An item's inputs are set aside the turn a
  crafter starts it, and only when every one of them is on hand — never part of an item. A batch
  starts the items it can supply and sets aside the next item's inputs when that item starts, so a
  large order never waits on materials for items nobody is working yet. Because nothing is ever held
  half-supplied, two orders can never each hold what the other needs and deadlock; an item that cannot
  be supplied holds nothing and waits, showing what it is short of. Cancelling an order returns what
  it holds. The pile shows how much of it is set aside for the bench.
- **An order short of an input is not workable and takes nobody**, exactly as the bench skips it
  today.
- **A bench tool is held by one crafter.** One loom means one weaver works at the loom's quality; a
  second weaving order works by hand, at the material's hand-working rate and its lower result. The
  loom goes to the higher priority.
- **The bench fills itself only when crafters are free**, and only with the gear the band is shortest
  of — `auto_craft_fill` must not flood a bench that can run several orders.
- **The bench has no hold crew, but a High order goes ahead of the hold crews.** The
  player's way to say "work this one" is the order's Priority = High: that order is filled to its cap
  after the keepers and before any Normal or Low hold crew; the row whose hold crew came up short names
  the order. A Normal order waits behind its own group's hold crews. A bare-handed crafter crafts.
- **"Kitted" for the bench means holding its bench tool** (the tanning frame, the awl, the billet).
- **On screen, each running order shows the work strip's crew bar**: crafters at the bench tool, by
  hand, and the room left under the order's cap. The work figures move into tooltips.

### Pass 3, and what is left over

Pass 3 is one pass, in priority order, over **every job where a bare-handed worker adds value** — the
bench, the builds and bare-handed sources (foraging is the main one), each up to its useful crew.
"Adds value" is the sim's own answer for each job, the same test passes 1 and 2 use.

**Workers left after pass 3 are idle, and the game must say so clearly.** Idle people are not waste:
they are the band's spare capacity, and later they become traders, diplomats and other roles that
need no gear. So the band's idle count is a first-class readout — on the band, on the faction page,
and in the existing `N idle workers` alert — not a remainder the player has to work out.

### Two interfaces: what grows back, and what is mined

**Anything that grows back is worked like a food source**: a floor per site, and the hold and reach
passes. That covers foraging, hunting, pens — and **wood**, whose stands regrow. One interface for
every living resource, whatever it pays.

**Anything mined — it runs out and does not come back — is crewed by hand per site until the band
has a chief**: stone today, ore and gold later. Each dig is a row on the Work tab, and its Max is
the crew, since a seam that never renews has no floor to staff toward. Before a leader the player
deals with workers directly.

**With a chief, a mined material takes a keep-on-hand order** (e.g. *keep 60 stone*), set on the
material's sheet — see "Band orders — the chief" below:

- **Hold** (pass 1): the crew whose take matches what the band draws on that material per turn — its
  builds' and its upkeep's draw.
- **Reach** (pass 2): the extra crew that refills the pile toward the target.
- **At or above the target**: no workers.
- **Which sites**: the most each worker brings home (the best-geared rung, less the hands a walk
  past the apron puts on the road, so sleds count), then the most the site can give, then tile
  order. Inside the apron distance does not count.

A deposit's current "useful crew" (the crew that cuts everything above the floor in one turn — 958
cutters on the Firbrook deadfall) is not a target anywhere in this design.

**No separate food-first rule is needed.** The closest-first deal already orders the work (the sites nearest camp are funded first; see `.claude/rules/core_sim/work-party.md` -> "Closest site first"); in the original passes: every food source's hold
crew is in pass 1, and a mine's pass-1 share is only what the band draws each turn. Refilling a
stockpile is pass 2, so it never takes hands from food that is merely holding. Beyond that, priority
decides.

### Scouts: a range, not a count

The player sets the band's **scouting range** — how far it sees — on the band side of the Band panel;
the sim staffs the scouts that reach it. That is what adding
scouts does today, and a range stays right as gear improves — a better wayfinding kit extends each
scout's vantage, so fewer scouts are needed for the same range.

**The range is counted from the edge of the band's local range, not from the camp.** The local range
is the band's own neighbourhood — `reach_tiles` in `supply_network_config.json`, 3 today, the reach
within which nearby bands already pool — so a range counted from the camp spends its first tiles on
ground the band already holds. The setting reads **+N tiles past the local range**: +0 is no scouts,
+2 is two tiles beyond it. The local range is a fixed edge read from that one setting, so the number
means the same distance every turn — unlike the band's own sight, which moves with elevation, line of
sight and size. A tribe counts from the outer edge of all its bands' local ranges together (below).

### Warriors: a count the player sets — they are never put to work

The band's **army** is the Warrior count the player sets, as from the start of the game. Fighting is
the warriors' job: they are never put to work, and staffing hands out only the band's workers.
Training and equipment for warriors come later; the army grows into a professional one over time.

In a battle, the defender can also call up the **militia** — workers in camp, fighting beside the army.
The militia leave their work for as long as the battle runs and go back to their jobs afterwards. A
work party past the camp's range is not in camp and cannot join the militia.

How a battle runs — who chooses, when it resolves, how it ends — is `docs/plan_battles.md`.

### What #465 becomes

[#465](https://github.com/rwalker123/falcon/issues/465) proposed a min/max worker range per source,
staffed by the sim. This design absorbs it: its *min* and *max* are the floor's two crews, computed by
the sim rather than set by the player, and its open question — *which source gets a newly-freed worker
first* — is the priority list. The player-facing **max** above is the surviving half of its range.

## Leaders: four levels of orders (decided)

Per-source settings stop the player's work growing with each new worker, but not with each new band
or settlement. Leaders do that. Each level of the people's organisation gets a leader, the player
gives that leader goals, and the leader turns them into the settings one level down. The levels are
the ones the civilization ladder (`docs/plan_civilization_steps.md`) already climbs, so each milestone
that today only changes a label or an icon now changes what the player manages.

### The four levels

| Level | What it is | How it starts | Who leads it |
|---|---|---|---|
| **1. Band** | One band, as today | The band does enough work that needs an organiser (below) | a **chief** (Hierarchical) or an **elders' council** (Egalitarian) |
| **2. Tribe** | Bands of one people that share a belief anchor and stay in touch | The linked bands share a **gathering place** they walk to and work on | a **paramount chief** or a **council of chiefs** |
| **3. City** | A tribe (or a lone band) whose settlement stage reaches *city* (#176), still independent | The first turn it meets the city row — people, a granary, a food stock and belief | a **Mayor** or a **city assembly** |
| **4. Nation** | Cities, tribes and bands united as one faction | Union by conquest or confederation (civilization steps 8–11, #695) | a **faction leader** — a king or a high council |

- **Every people reaches every level.** Hierarchical or Egalitarian changes the kind of leader, not
  whether there is one. A Hierarchical leader carries orders out fully and tolerates long stretches
  of directed work; an Egalitarian council carries out the same orders and grows restless sooner
  under directed work — the consent rule (`docs/plan_civilization_steps.md` → "Directed labor and
  consent"). So there is no dead end, and
  the culture still costs something.
- **A leader is a named person.** The Telling narrates them (*a chief, then a line of chiefs*).
  Where leaders come from, the pool and the posts are #956; what a leader is like (their traits) is
  #905.
- **Before a nation, the player commands each city and tribe directly.** There are no orders above
  them until level 4 exists.

### How a chief emerges: work that needs an organiser

A band comes to need a chief by doing things no one can keep in their head alone. Each such thing
adds points to the band's own count; when the count reaches the threshold the band has a chief or a
council, for good. Success is not what counts: a band that spears a horse it happened to spawn
beside has organised nothing.

| What the band does | Why it needs an organiser | Points |
|---|---|---|
| Finishes a Cultivate, a Farm, a Tame or a Corral | someone sets who works the patch or the herd, and when | **3** each |
| Splits — the player orders it | someone decides who goes and what they take; the leavers need someone to lead them away | **3**, to **both** bands |
| Walks with a followed herd | moving the whole band and its gear after a herd — every hex counts, the walk to reach the herd included | **1** per hex |
| Reaches a settlement stage (Seasonal camp at 50, Village at 100) | more people, more to manage | **5**, the first time each stage is reached |
| Becomes a member of a tribe | someone has to speak for the band in the tribe | **5**, once ever, to a band with no leader yet |

The threshold is **10**. Every number is a lever in `leadership_config.json`, tunable in the
Workbench; these are opening values for playtest.

- **No single act makes a chief.** The largest single award is a stage, at 5.
- **The count is the band's own, not the people's.** Leadership as a learned skill belongs to the
  nation level, where it is a people's knowledge; a band's chief comes from what that band does.
- **Every finished intensification build counts, Farm and Corral included.** A pen's extension ring is
  fencing, not a new rung, and pays nothing; roads, felling, coppicing and quarrying are not directed
  work and pay nothing.
- **Joining a tribe pays once.** A band that leaves and rejoins, or joins another tribe, is not paid again; a band that already has a chief is paid nothing.
- **A stage pays once.** A band that shrinks below a stage and grows back is not paid again.
- **What it takes in play** (opening values): a band that splits twice on its first turn holds 6 and
  needs two builds; a leaderless band in a new tribe holds 5 and needs two builds (or one build and a stage); each splinter holds 3 and needs three builds or seven hexes of herd. A band that
  never splits needs four builds, or three and a stage. A migratory band that never splits needs
  about two legs of its herd's round.
- **A band that does none of it never gets a leader.** It is doing nothing a leader is for.

A migratory people needs no settling for either level: its chief comes from following its herds, and
its tribe forms at a gathering place on its round — which is what the gathering place was for
foragers in the first place (`docs/plan_civilization_steps.md` → "The contact chain").

### How a tribe forms: one network, one gathering place (#861)

The gathering place is the band's **belief anchor** — the urn on the map, the strongest belief tile
the band has stood within reach of (`.claude/rules/core_sim/belief.md`). Deaths and gatherings both
raise it.

**The conditions.** Bands can only be a tribe when they are of one people, hold the same anchor,
and keep a live tie both ways — and at least one of them has a chief. These are conditions, not a
score: they are what "local" means. The supply network plays no part; the shared anchor is what
keeps a tribe's bands close (`.claude/rules/core_sim/leadership.md` → "A tribe is earned").

**The points bank.** How close two bands are is a bank of points, the way a chief's practice is. Each
input reads 0 to 1 and carries a weight; the pair's **rate** is the sum, and a local pair with a
chief on at least one side adds the rate to its bank each turn. Every weight is a lever in
`leadership_config.json`, tunable in the Workbench; these are opening values, in points per turn.

| Input | What it is | Weight |
|---|---|---|
| Shared origin | the two descend from the same starting band — split from one another or from a common ancestor | 3 |
| Culture likeness | how alike their cultures are now; bands in touch drift together (#702), bands apart drift apart | 3 |
| Knowing each other | the existing tie between them, which fills with contact and is forgotten over about 50 quiet turns | 2 |
| Belief on the shared urn | a stronger sacred place pulls harder | 1 |
| Acting as a tribe | work done at the tribe level — the hands the tribe levies from its bands for its works and its scouts (#862), against a fifth of its members' working hands; only a tribe has it, so a working tribe holds together | 3 |
| A kept monument at the urn | the plainest case of a place they walk to and work on (#692); 1 while it stands kept, 0 half-raised or decayed | 2 |

- **A tribe forms at 100 banked points and dissolves below it.** A band joins when its bank with a
  member reaches the line, and leaves when it falls under.
- **What it takes in play** (opening values): a fresh split earns about 8 a turn — one people,
  identical, well known to each other — so it is a tribe about 13 turns after a chief exists, and the
  bank only fills while one of the two has a chief: until then nothing counts toward a tribe.
  Unrelated bands earn less (5 a turn with a full tie, 20 turns; 3 with none, 34) and a kept
  monument adds 2. Bands that part lose a hundredth of a full bank each turn apart, so a short
  parting is re-earned quickly and a long one has to be rebuilt.
- **A band needs no chief of its own to join.** A member without one carries the tribe's orders out
  worse — the lossy shape of "A leader can only run so much well" below.
- **The tribe has a leader of its own, and the player chooses who** (#956,
  `.claude/rules/core_sim/leadership.md`): from the pool or from one of its bands, whose post is then
  filled again. Until the player chooses, the most experienced of its bands' leaders stands in, and
  after five turns takes the post for good. The kind follows the people: a paramount chief or a council
  of chiefs. A tribe with no led band left dissolves.
- **Identity survives a split.** When a network splits, the side holding most of the old members
  keeps the tribe; any other side that meets the conditions and the line is a new tribe. When two
  tribes come together, the one with more of its members there keeps it.
- **The tribe is named for its largest band** at formation ("Reedwater tribe").

These are opening rules for playtest.

### What each level's orders are

The player gives orders at the highest level they have. A change made by hand at a lower level stays
pinned until the player releases it.

**Each level owns its own work, and levies the level below for it.** Nothing is borrowed.

- **What a level owns:** its works and what it takes for them. What it needs from the level below
  it takes as a **levy**: people for its work, and the materials that work uses.
- **The level below keeps running itself.** A band keeps its sources, larder, bench and people, and
  its own leader runs them with what the levy leaves. A higher leader never staffs a band's sources
  and never sets a band's targets.
- **Who pays is what climbs the ladder.** A tribe takes hands, and the band still feeds and equips
  them: a levied worker lives at home, eats at home and carries the band's own gear. A city is the
  first level that pays its own way — rations from its granary, tools from its full-time crafters.
  A nation taxes in kind and hands its works to members.
- **A levy has no cost of its own beyond what it takes.** If the hands it takes leave a band's own
  orders falling, the band's judgement of its leader turns, as it already does: strain comes from a
  leader failing to deliver, not from how much he directs (`docs/plan_civilization_steps.md` →
  "Directed labor and consent").
- **How much a level may take is a ceiling.** Who sets that ceiling, and how, is where kinds of
  government will come from (see "Open questions").

**1. Band orders — the chief.** The player sets how much of each store to keep; the chief decides
who works where, at what setting, to keep it. Prototype: `docs/prototypes/band_orders/`.

**The chief runs operations; the player makes the investments.** Choosing among the sources that
already exist — which hunt, which stand, how many hands, at what floor — is bookkeeping, and it is
the chief's. What gets built, and where, is strategy: a pen pays sooner and a farm pays more later, a
hay field is only worth what the herds it feeds are worth, and every finished improvement owes its
keepers for good. So the chief never starts a build. The player starts every build from the row's
`⌃` button as before — on a row the chief runs too — and the chief sends its keepers and builders and
works it once it is finished. There is no *improve the land* order, and the scouting range stays the
player's band setting (see "Scouts" above), not a chief's order.

**As built: the chief works one site at a time.** A forageable site with a build underway gets its full builder
crew and its full harvest crew (what the land gives at the order's floor, the stock above it drawn only over
the refill turns) before any new site is started or any thin row is added elsewhere; the next build is
proposed only when every build underway has its builders and, on a forageable site, its harvesters; and the
next site is the one that would bring home the most after the walk. Which order holds a source never caps its
crew: the order is re-read from what the land gives every pass, and a fodder order with no hay eaters lists
nothing. Rules and code: `.claude/rules/core_sim/work-party.md` (the food and fodder orders, "A chief proposes a build").

The orders:

- **Food:** *keep N turns of food* — food on hand over what the band eats in a turn.
- **Fodder:** *keep N turns of fodder* — hay on hand over what the band's tamed and penned herds eat beyond their grazing in a turn: each
  herd's need less what its own pasture or range covers. The order exists only while the band keeps a
  tamed or penned herd that its grazing does not fully feed.
- **Stone and wood:** *keep N on hand* — the keep-on-hand order of "Two interfaces" above. Wood is cut
  across as many stands as it takes.
- **Weapons:** *keep N on hand* for every weapon — clubs and spears today — so a band has them before
  a fight rather than finding them worn out in one. The self-filling bench crafts toward it. Why:
  `docs/plan_battles.md` → "The chief keeps weapons on hand".
- **No other material takes an order.** Hide and bone come only from hunting and fibre only from
  gathering, so they arrive with the food work; a target for them could only be met by hunting or
  gathering more, which is the food order's business. Crops come from the fields the player sows.
- The self-filling bench (`auto_craft_fill`, which ships today).

How every order is carried out:

- **One shape, every order.** Hold (pass 1) is the crew that keeps up with what the band uses each
  turn; reach (pass 2) is the extra crew that refills toward the target, over
  `keep_on_hand_refill_turns`; at or above the target, no refill crew. Each order carries a Priority
  that places it on the band's one priority list, so a short band refills its Low orders slowest and
  never takes the crew that keeps food coming in: the food order's hold crew is filled with bare
  hands (where a bare hand takes something) after every row's kitted hold heads and before any row's
  kitted reach, so a stone or wood refill never beats it to the hands. Only the chief's food order
  has this step; fodder, the materials, player-crewed rows and leaderless bands keep "kitted first,
  across priorities".
- **The chief picks the sources**: the most a hand brings home first (what one hand lands after the
  walk past the apron, at the band's best carry gear, so baskets and sleds count; inside the apron
  distance drops out), then the most the source gives a turn, filling one up to what it gives at its
  setting before starting the next.
- **The chief never overdraws.** Below the target he adds hands and sources, all at Best; above it he
  eases his rows to Learning, so spare food buys knowledge. Cutting a stand or a herd harder is the
  player's to do on a row they crew themselves — or, later, a bolder chief's (leader traits, #905).
- **On a patch the chief runs, every plant is carried home**, so one gathering row fills every store
  its plants feed. The player chooses plants only on a row they crew themselves. A sown Field is one
  crop, the one the player sowed.
- **The chief takes over everything when he arrives.** Every row of an ordered kind becomes his, the
  order starting at his suggested target; the event dock says so. The starting targets are playtest
  levers.
- **Rows are the chief's one by one, for every order.** The rows the chief lists under an order are
  his; any other row of the kind (a stand the player crews, whoever owns the order) is the player's —
  the chief never moves, re-floors or retires it, hand commands on it work, and what it brought in
  last turn comes off the order's want before the chief deals his sites. A site the player crews is not
  a candidate for the chief. A hand command on a row the chief lists is refused, naming him.

Setting it and seeing it:

- **Each order is set on its own sheet**, with the chief's name and portrait over it: stone and wood
  on the material's sheet opened from any of its sites, food and fodder on a Food and a Fodder sheet.
  The number is set with the game's ordinary − / + stepper. There is no "None": a material is the
  chief's or the player's.
- **The Work tab groups the chief's rows under his orders.** An *Orrin's orders* group at the top holds
  one line per order, Food first, then Fodder, Stone, Wood and Weapons — what is on hand, the target,
  its state (*Refilling*, *Refilling slowly*, *Holding — no hands to refill*, *Falling — N hands short
  of keeping up*, *Falling — the land / patches / stands give too little*), its Priority and a crew
  bar split into keep-up, refill and short. **Each order starts folded to that one line**: the player
  sets goals, and opens an order (▸) only to look at its sites — today's rows, with their `⌃`, less
  the Priority chip the order already states. The sites the chief sends nobody to fold into one *+N
  sites in reserve* line that opens the same way. A summary line says how many workers the orders
  take, or names the orders there are not enough hands for.
- **A mixed patch is listed once**, under the order it mostly serves. Its row names every store it
  fills (*+2.40 food · +0.25 hay · +0.05 fibre /turn*), and each other order it fills names it in one
  *↳ Also* line under that order's rows.
- **Hide, bone and fibre** show read-only under the group, with what they gain a turn and from what.
- **Crew it yourself / Hand it to the chief.** A material's sheet carries *Crew it yourself*; it turns
  the chief's rows into the player's, each with its Max set to the crew he had there, and the rows move
  under a *Yours* heading. Any single row's own sheet — a food or fodder row, a stand of stone or wood —
  carries the same button for that one row: the order stays the chief's, and it counts what the
  player's row brings in and fills the rest. Cutting one stand yourself never costs the whole order.
  *Hand it to the chief* gives a row, or the whole kind, back.
- **A band without a chief** shows today's Work tab, and a leaderless band's sheets are today's.

Before a chief, the band runs on the per-source settings in "Decided" above.

**2. Tribe orders — the paramount chief.**

- **What the tribe owns.** Its works — the shared works (a road between member bands, storage that
  serves several) and what is built at its gathering place (the monument) — and the watch on its
  edge (the scouting range, below). It owns no store, no bench and no gear.
- **The tribe's work arrives as rows on a member band's own list, marked *for the tribe*.** Each
  work is handed to the member band nearest it, and what that band cannot staff goes to the next
  nearest — the way the nation hands a national work to its nearest member. The band staffs those
  rows in its own passes, at the Priority the tribe gives each work, so its kit, materials, craft
  suggestions and auto-craft count them like any other row.
- **A road work is carried by the band that keeps the tile.** Only one band keeps a road tile, so a
  tribe road is not split across an overflow chain: the carrier is the keeping band when it is a member,
  else the nearest member. It declares the grade or pave as its own verb would; the builders are the
  tribe's levy and the keeping stays the keeper's Roadwork pool. A keeper that leaves the tribe stops
  keeping the tile, and the nearest member picks it up.
- **The levy is worked out again every turn.** There is no standing posting. A band that keeps the
  same job keeps its crew there; a job that moves to another band is walked to by that band's people.
- **The levy never takes the hands a band needs to keep up.** Tribe rows are dealt after every one
  of the band's own rows has its keepers and hold crew (pass 1), so a band's sources stay held at
  their floors. What the levy reaches is the hands the band would spend refilling toward its targets
  and beyond. How far it reaches is the tribe's **levy ceiling** — *None*, *Low*, *Normal* or *High*,
  a share of the hands left after pass 1, set by the player on the tribe (opening shares 0, 0.25,
  0.5, 1.0; the default is *Normal*). It is the nation tax's shape, in hands.
- **Travel is paid once.** A tribe row is priced exactly as the band's own row at the same distance:
  a far crew walks out once, and after that only someone carrying a load home walks. Builders walk
  nothing, as on any build.
- **The band feeds and equips its levied hands.** They are its people, living at home.
- **No band refuses.** A band never withholds its levy; refusing outright is a band leaving the tribe.
- **A band's own orders stay the band's.** A member band's food, fodder, stone, wood and weapon targets
  are its own chief's, or the player's on a band with no chief. The tribe never sets or overrides them.
  The tribe and the band reach for the same hands, and the ceiling settles how far the tribe reaches.
- **Pooling reaches further inside a tribe.** Two bands of one tribe pool for free out to
  `reach_tiles_in_tribe` (**5**) instead of `reach_tiles` (**3**) — the shape messengers already has
  (`reach_tiles_with_messengers`, 4), and below a trail's 6, so a tribe never gets a road's link for
  free. Roads widen it as they do today; a member past it is out of reach. This is how food and
  goods move to a short member: the ordinary supply network, a little further.
- **Acting as a tribe reads the levy.** The closeness input (above) reads the share of the tribe's
  working hands staffed on its rows, its scouts included, at 1 when that share reaches
  `tribe_acting_full_share` (**0.2**), so a tribe that works together holds together.

**The tribe on screen.** The tribe *replaces* its bands in the Band panel's band switcher and in
Materials & Crafting's picker — one entry, "Reedwater tribe · 3 bands", so a grown people does not
list every band. It is the same panel, rows and work strip, rolled up:

- **Work tab:** one collapsed line per member band — its name, crew bar and idle count — then the
  tribe's works, each naming the band it is handed to this turn. Opening a band's line shows its
  rows exactly as on the Band panel, its tribe rows marked *for the tribe*.
- **Drilling into a band is one click.** A band's name on its line (or the band on the map) opens that
  band's own panel, with a breadcrumb back (*Reedwater tribe › Greyfen*); while drilled in, the
  switcher's ◀ ▶ step through the tribe's member bands.
- **Crafting:** the tribe has no bench. Each band's own bench marks what it is making or holding for
  the tribe (*Spears ×2 — for the tribe*), and the tribe's entry lists those items across its
  members (#864).
- **People bar:** the one bar, totalled across the tribe, idle included.
- **Starting a shared work uses the card that already exists.** The tile card's branch actions
  (`Road ▸`, and each storage branch the same way) open the same rung card with the same `Band:`
  picker; once there is a tribe, the tribe stands in that picker in place of its member bands, as it
  does in the band switcher, and is the default. A rung the tribe starts lands in its Shared works.
- **A member band can still be picked**, folded under the tribe (`Reedwater tribe ▸`) so the list stays
  one line per tribe until the player opens it. The default is the tribe, unless the card was opened
  from one of its bands' own panel, which defaults to that band. A work started for one band is that
  band's own row and its people's alone. Assigning harvesters uses the same picker with the member
  bands only: a source is always a band's.
- **One scouting range for the whole tribe**, counted out from the outer edge of all its bands' local
  ranges together — the scouts ride the tribe's whole border, not a ring round each camp. It is set
  on the tribe's panel; a member band's own panel shows it read-only ("set by the tribe").
  - **Each band scouts its own stretch of that edge:** the edge hexes nearer its camp than any other
    member's, against the edge of one lone band's local range. A lone band's stretch is 1, so its
    scouting is unchanged; a band inside the others has none. A longer border needs more scouts for
    the same range.
  - **The tribe's scouts are levied like its other work:** dealt after the band's pass 1, ahead of
    the tribe's other rows, within the levy ceiling. A band short of scouts for its stretch sees
    less far along it, and the tribe's panel says which stretch. (A band in no tribe still deals its
    own scouts off the top, before pass 1: its range is the player's own order.)
  - **When a tribe forms** it takes the largest range among its bands; a band that joins takes the
    tribe's; when a tribe dissolves each band keeps the tribe's range as its own.

**3. City orders — the Mayor.**

- **A city grows out of a tribe** — a city-state, one thing, focused on logistics and the work only a
  city can do. It is a **layer on top of its tribe**, as the tribe is on its bands: every band keeps
  its larder, bench and leader, and the tribe its works and levy. On the first turn a linked group of
  the tribe's bands meets the city row — the row includes a granary
  (`docs/plan_settlement_population.md` → "Settlements — derived clusters, never founded") — the city
  takes the tribe's place in the band switcher, its bands one click down. A lone band can grow into a
  city the same way. Build spec: `docs/plan_city_from_tribe.md`.
- **Inside a city a band is a ward** (*Greyfen ward*, *3 wards*), led by its **Alderman** (a ward
  council for an Egalitarian people). The city's head is its **Mayor** (or a **city assembly**): the
  tribe's paramount chief, promoted. Leaders stay in place as the levels grow; only the title changes.
  **Ruler** is the nation's head, and **Governor** a province's (#947).
- **A ward is linked to the city** by trail or road — the same link test food sharing uses — so a
  city grows with its roads. The city and its tribe are always the same bands: the bands left out when
  it forms are cut off and may form their own tribe. A band that settles linked to the city is offered
  to join and joins on its own a few turns later; moving says no, and a band following a migratory herd
  never joins. **Wards do not move.**
- **The city's stores are every ward's.** Each ward's pits and the granary serve every ward; a ward
  counts its head-count share of them as its food. How much each ward actually gets is the city's
  ration policy (#868), which may withhold food from a ward at the cost of that ward's goodwill.
- **Each ward has a focus** for its spare hands: food, crafts, learning (teaching lessons its people
  already practise) or belief (rites at the gathering place).
- **A city can fall.** Short of its row for a grace of turns, the city layer comes off; the tribe and
  its bands remain, and its buildings decay under their own upkeep.
- **Trades:** the player sets a share of working-age people (crafters, builders, traders) taken out of
  the pool for good. A full-time trade is better at its work than whoever is spare — a full-time
  crafter works faster and to a better result — and that is what pays for the hands the pool loses,
  since they never forage. Full-time builders go to great works first, then to the city's other builds.
  The people bar gains a Trades part.
- **Each trade has an Auto, on by default.** Auto sizes the trade to what the city needs — crafters
  to the bench's workable orders up to their crafter caps, builders to the great works' caps, traders to the trade routes' cargo — but only from people the food does
  not need: the hold crews and the scouts are taken first, so a great work never pulls the harvesters
  off the fields. **It moves each trade by at most one person a turn** toward that need, so a
  full-time trade stays a career rather than a turn's posting. Switching Auto off keeps the share the
  player sets.
- **Great works** — walls, palisades — are ordinary builds with a far larger builder cap, started from
  the same rung card. (The monument is not one: it is a band's tile rung, `belief:monument`, built by
  a crew of three — `docs/plan_civilization_steps.md`.)
- **Rations:** a ration level on the city's food — Full, Short, Starvation. Short stretches the
  granary at a cost in morale; Starvation stretches it further and costs health too. It is the choice
  before a hard winter or during a great work.

**4. Nation orders — the faction leader.** The work #598 describes:

- **Your people become a nation by confederation:** once your members — at least a city and one other
  member — share writing under a faction leader (`docs/plan_civilization_steps.md` → "Step 11 for
  your own people"). Conquest of other peoples is a later route (#695).
- **The Faction page becomes the nation page.** Its rows are the nation's members — cities, tribes,
  bands — each opening its own panel. The band switchers below it are unchanged.
- **The nation does not pool people.** Each member keeps its own pool; the nation moves goods, not
  people. **A national work** — a road between cities — is handed to the nearest member and shows in
  that member's works marked *for the nation*: the forced labour early states ran on.
- **Tax is in kind, and Auto.** There is no money; the first states taxed grain, goods and labour, and
  so does this one. Each turn the nation collects only what that turn's aid and national works need,
  plus a step toward a reserve for a bad year — nothing beyond, so its stores never pile up unused. It
  takes from each member's **spare** goods (food, hide, wood, stone — what the member has beyond its
  own needs), never from what it needs to eat, so a member that only just feeds itself pays nothing
  and the stores never hand a member back what they just took. The player's one control is a
  **ceiling** (None / Low / Normal / High): the most it may take from any one member. A low ceiling is
  easy on morale and may leave aid and works short, which the page says. A member can be exempted.
  Tax costs morale in the members it is taken from, in proportion to how much of their spare it takes.
  Labour is taxed too: that is the national works handed to members. Issue #853 builds it.
- **What will raise what tax collects** are each their own design, filed: trade with other peoples
  (#854), arming the defenders a battle calls up (#855), officials who stretch the leader's reach
  (#856), and money, which enters the game later and may replace tax in kind (#857).
- **Aid between members:** Auto by default — the nation sends from its stores to members whose own
  food falls short. The one setting is a **help-first order** for when there is not enough for all.
- **The leader's reach is on the page** (*Queen Asha runs 4 of 5 members well*). Past it, orders are
  carried out worse, never refused: less of what tax takes reaches the stores, and aid loses some on
  the way.
  Writing raises the reach.
- **Not in the first nation page:** trade terms, tariffs, diplomacy and calling defenders. They wait on
  other peoples existing (#513) and on the battles design (#850).

### A leader can only run so much well

- A chief runs one band, up to the cohesion ceiling (~150 people).
- A paramount chief runs so many bands — a config lever.
- A tribe member band with no chief of its own carries the paramount chief's orders out worse, the
  same lossy shape as over-reach (#870). For the levy that is its reach: the member's levy takes only
  that share of what the ceiling allows (rounded down, never below one hand while the ceiling allows
  any), and what the tribe's works still need goes to the next nearest member — less exact, never
  refused.
- A Mayor's and a faction leader's reach is the **management capacity** writing lifts
  (`docs/plan_civilization_steps.md` → "Writing: the third ceiling caps management").

Over its capacity a leader carries orders out worse — lossy, never a refusal — the same shape as
writing's miscount and the other ceilings.

## Open questions

- **Kinds of government.** How much an upper level may take is a ceiling; who sets it — a
  hierarchical leader alone, or an egalitarian council only with the bands' consent — and what each
  combination is called is not designed yet. The tribe's levy ceiling is the first such setting.

The battle flow that decides how many militia fight beside the army is `docs/plan_battles.md`'s;
whether a tile's cap also counts the people living on it is the settlement design's.

## Related

- [#465](https://github.com/rwalker123/falcon/issues/465) — labor standing orders (absorbed, above)
- [#709](https://github.com/rwalker123/falcon/issues/709) — the granary as a network node
- [#858](https://github.com/rwalker123/falcon/issues/858) — the arc that builds "Leaders: four levels of orders" (#859–#870)
- [#598](https://github.com/rwalker123/falcon/issues/598) — the faction as central government (the nation level; its tax is #853)
- [#176](https://github.com/rwalker123/falcon/issues/176) — settlements as derived clusters (the city label)
- [#695](https://github.com/rwalker123/falcon/issues/695) — borders, absorption and the two routes to one polity (how a nation forms)
- `docs/plan_civilization_steps.md` — the ladder the four levels follow: consent to direction, the
  gathering place, writing's management capacity
- [#798](https://github.com/rwalker123/falcon/issues/798) — hunting by need: the one row type where the
  sim already sizes the crew itself
- `docs/plan_harvest_floor.md` — the floor and the two crew targets
- `docs/plan_pool_toe.md` — the band's pooled gear and how scarce items are settled by Priority
