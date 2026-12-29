# Plan: Roaming Bands — the band that migrates with its herd

Status: **design, manual-first.** The authoritative spec for
[#251](https://github.com/rwalker123/falcon/issues/251). Manual entry: §2a "Start of Game — Nomadic
Default", the **Follow the migration** bullet.

## Why this doc exists

The design pillar says *move*, *stay* and *fork* must all be live choices with real advantages
([`docs/plan_band_fission.md`](plan_band_fission.md) owns *fork*). The rooted column is built with
care — scarce river ground for Fields, pens fixed at the fence, a granary that stays where it was dug,
belief that pins a people to its dead. The roaming column had no payoff. Moving only cost: a long move
sheds what the packs cannot hold, a Field left behind goes wild, a pen left behind empties. Staying
nomadic read as a phase you had not grown out of, not a strategy you chose.

The arc was opened from a playtest observation: **a mammoth is food too big to carry.** Nobody hauled
one home; they moved to the kill.

## Decided

### A kill within the band's reach is made in camp — shipped

`band_work_range` (2 tiles) is the camp. A hunt inside it behaves exactly like a far hunt with a walk
of zero: the crew keeps the **whole carcass**, it lands in the larder the same turn, and nothing is
hauled, so no sled wear. Beyond 2 tiles the work-party path is unchanged: porters ferry the carcass
home and the sled carries it. **Locality is decided per kill**, from where the herd stands that turn —
herds move, so a hunt that started local is not local forever. As-built:
`.claude/rules/core_sim/fauna.md` → "EVERY HUNT KEEPS THE WHOLE KILL".

### Larder rot applies

Meat in the larder rots when its shelf life runs out (`flesh` keeps 4 turns): a kill is eaten from
for 4 turns and whatever is left then rots, whole (`docs/plan_civilization_steps.md` §Step 5). That
is permanent, not a stopgap.

### Migration mode is for MIGRATORY herds only

Every hunt already follows its herd — the hunters go where the animals are. That is not this. This is
the **whole band relocating with a migrating herd**, physically, across the map. A resident herd
(deer, boar) never leaves its few tiles, so there is nothing to relocate for; only a herd that
migrates (`migratory: true` in `fauna_config.json` — mammoths, steppe runners, marsh grazers,
reindeer, wild horses) can be followed.

Two phases, both the herd's own (`RoamState` in `fauna.rs`):

- **The herd is in its seasonal grounds** (`Loiter`, 14–26 turns within `loiter_radius` 2 of an
  anchor). The band **camps in the middle of the herd** and is an ordinary band — it forages, works
  other hunts, does whatever local work it would do anywhere. The only difference is where it stands:
  every hunt of that herd is a camp kill.
- **The herd migrates** (`Migrate`, one hex a turn to the next anchor). **The band moves with it.** A
  band walks by travel time (`movement_config.json` → `pace.on_foot`, 1.5 plain hexes a turn), so it
  keeps pace on all but the roughest ground.

**The band keeps up independently of hunting.** Staying near the herd is the mode's own movement, not
a side effect of a kill: the herd moves, the band moves.

### A band in the herd never makes a far kill

The herd moves first each turn and the band moves right after it, both one hex, so a band camped in
the herd stays in the herd, through migration too, and **every kill is a camp kill**. The only far
case is the start: a band that turns the mode on while several hexes off has to catch up, and a
migrating herd moves as fast as it does, so it closes the gap when the herd stops at its next
grounds. **While it catches up the band does not hunt that herd**: hunting by need (below) sends a
crew for one turn at a time, and a one-turn crew cannot run a caravan with porters on the road, so
only a camp kill is ever mustered. The band forages and works its other rows on the way; the first
hunt goes out once the herd is within the band's reach. No carcass waits on a tile and the band never
walks to a kill.

### Band movement rules are unchanged

A migration leg is a long move, and a long move sheds what the packs cannot hold, exactly as any long
move does (`.claude/rules/core_sim/band-carry.md`). **No new movement mechanism**: migration mode
issues the same movement the band already has. Food is first in the packs, so a band that just killed
loses nothing of the meat by leaving; what a long migration costs is the heavy goods.

### When a kill coincides with the herd leaving: go immediately

A camp kill is already in the larder, and the larder walks with the band (food first in the packs), so
leaving at once costs no meat. **The band follows immediately.**

### Migration mode is a choice on the hunt, not its own order

Following a herd only makes sense while hunting it: a band that follows without hunters walks across
the map and never eats from it. So migration mode is **one box on the hunt order**, never a band verb.
Prototype: `docs/migration_mode_ux_proposal.html`.

- **Turning it on.** The Assign hunters sheet of a **migratory** herd carries a **Move camp with the
  herd** box; a resident herd's sheet has no box. Ticking it replaces the hunter stepper (§Hunting by
  need).
- **Turning it off.** The hunt row on the Work tab carries the same toggle: off, the band stays where
  it is and the herd is worked as an ordinary hunt, staffed from idle hands. Cancelling the hunt ends
  the following with it.
- **The hunt row** says where the band stands, one line: *Camped in the herd. Kills land in camp.* /
  *Moving with it · next (x, y)* / *Catching up · N hexes behind*. The herd card's worked line adds
  *moving with the herd*.
- **The map.** The band token wears a 👣 badge and the followed herd a dashed ring; the herd's
  next-step arrow stays drawn while the band follows it; the band's own travel line shows its next
  step.
- **A Move order ends it.** Moving the band clears the box on its hunt, or the next turn would pull it
  straight back to the herd. A band follows one herd at a time: ticking the box on one hunt clears it
  on the band's others.

### Hunting by need

A band in migration mode hunts **when it needs meat**, not at its policy's fixed rate: it kills when
the larder will run short of food before another kill could land. Between kills the band's workers do
other work. A mammoth is indivisible and a whole one at once is the point — need-pacing decides
*when*, never *how much of one*. Prototype: `docs/hunting_by_need_ux_proposal.html`.

- **No hunters sit on the hunt.** Ticking **Move camp with the herd** replaces the sheet's hunter
  stepper: the row holds no standing workers, and every hand works the band's other rows.
- **The band musters a crew when it is time.** The crew is the smallest that brings down what the
  band can eat before the meat spoils — at least one animal (an animal is indivisible), never more
  than the useful crew, the most hands that still add to the kill. Where no crew lands that many in a
  turn (a mammoth) it is the useful crew. The meal is the people's food over the turns that kind of
  meat keeps, less their income and what the larder already holds. Preservation lengthens that
  window, so a band that can dry meat sends a bigger crew for a bigger haul. The crew is taken for
  one turn: idle hands first, then from the band's other work, lowest Priority first - except that when the hunt's gear is short, the work already holding that
  gear lends first, so the crew takes the gear with the hands instead of stripping it from hunters
  who keep their hands. Priority is
  the player's control over which work gives up hands. The hands are back on their rows the next
  turn.
- **When it goes out:** when the **meat on hand** runs down to the turns this crew needs to bring an
  animal down, plus a margin (a config lever). The clock counts only the food that keeps no longer
  than the kill does - today the `flesh` in the larder. A dried reserve keeps longer, so it is a
  reserve the kill does not stand in for: a band that arrives with plenty of dried food and no meat
  hunts at once, and after each kill it hunts again as the meat runs low, rather than burning the
  reserve down to its last turn. When drying lengthens meat's shelf life the longer classes join the
  count and hunts come further apart. A mammoth takes several turns of a crew's work and the
  wounds carry on the herd, so once an animal is partly down the crew keeps going until it falls.
- **A small band can hunt without pause.** If its whole workforce needs longer to bring an animal
  down than the meat keeps, the next hunt is always due. That is the setup working, not a defect:
  below a certain size a mammoth herd does not carry a band until it can dry meat.
- **Turning the box off** makes it an ordinary hunt again, staffed from idle hands.

### Drying is learned, and it is what makes a herd growth-sustaining

**The numbers.** A mammoth is 800 biomass × `hunt.provisions_per_biomass` 0.06 = **48 food**. A
30-person band eats 30 × 0.16 = **4.8 a turn**, so a mammoth is 10 turns of food if nothing rots. But
`flesh` keeps 4 turns, so the band eats about 19 of the 48 and the other 29 rot on the fourth turn:
**today a mammoth feeds a 30-person band for about 4 turns**, and a smaller band for the same 4.

**That is the intended opening, not a dead end.** A band following a migration is not living on
mammoths alone — it forages and hunts other game like any band. The rot is the lesson: the storage
rule already designed in `docs/plan_civilization_steps.md` §Step 5 ("Rot teaches storage") makes
**food lost to spoilage while a surplus sat** the practice signal that teaches the drying rack, and a
mammoth kill is the biggest such signal in the game. So the loop is:

1. The band kills a mammoth, eats what it can, and most of it rots — while its workers do other
   things.
2. That rot teaches drying, on the knowledge ledger, by practice.
3. After a few kills the band can dry meat. The rack lengthens `flesh`'s shelf life, so a mammoth becomes
   many turns of food, and a migrating herd becomes **growth-sustaining**.

**Drying is learned, never granted at start.** The rack is #708's (the storage branch); this arc
consumes it. A mammoth herd taken at *Sustain* pays one animal every ~7 turns (MSY 120 ÷ body 800) —
about 7.2 food a turn, enough for ~45 people — so once drying lets the band keep what it kills, one
herd carries a band well past its starting size.

### Why a roaming band forks

When a band outgrows what its herd renews at *Sustain*, it either pushes the herd harder (and watches
it decline) or **splits** and sends the new band after a second migrating herd — the fission verb
(#508). How large a band one herd carries depends on the herd: a mammoth herd with drying carries a lot.

### The mobility score

Roaming has to achieve something, or nobody will do it. Two layers:

**1. Skills learned by doing.** Migrating with a herd is practice on the same knowledge ledger the
intensification ladder uses (learn a thing by doing the thing below it):

| Skill | What it does | Built on |
|---|---|---|
| **Herd lore** | see a migrating herd's next seasonal ground, so the band can pre-position | the herd's `route` anchors |
| **Travois / pack animals** | more carry per worker, so a long migration sheds less | the existing carry model (`carry.rs`) |
| **Drying** | lengthens `flesh`'s shelf life | #708 |
| **Drives** (e.g. a bison jump) | more kills at once from a large herd | the hunt fight |

#### The roaming skills — decided (#799)

Herd lore, travois and drives are faction knowledges on the discovery ledger, each with a lesson
cost like every other lesson. They are not rungs: nothing is built or upkept, so each has its own
practice signal, the way `storage` is taught by rot. They draw as their own **roaming** branch in the
Knowledge panel's *reach* area.

- **Herd lore — taught by walking with a migrating herd.** Each hex a band steps while following a
  herd that is on a `Migrate` leg is practice. Knowing it, the viewer sees the **next seasonal
  ground** (the herd's next route anchor) of every visible migratory herd, not only its next step —
  so a band can be waiting at the grounds before the herd arrives. The anchor is gated like the
  next step: fog on the herd, and the viewer's knowledge.
- **Travois — taught by what a long move sheds.** The goods a long move leaves behind are the
  practice, in proportion to the share of the load shed — loss teaches, as rot teaches storage. A
  band that never overloads never learns it. Knowing it multiplies per-worker carry (a lever), at
  the one carry seam, so capacity, ferry load and the long-move shed all read it.
- **Drives — taught by camp kills on a followed herd.** Each turn a crew works a herd the band is
  camped in is practice. Knowing it, hunters engage more animals from a large herd: an engage-rate
  gain that grows with the herd's head count up to a full-drive head count (both levers), on the
  same arm the pastoral and pen rungs use, so the forecast and the crew curves read it too.

**2. The score.** It reads the band's standing on that roaming track and how far it has travelled with
its herds — the roaming counterpart to `SedentarizationScore`. It becomes **Influence**, with a
ladder of bonuses and a part in the Cultural, Diplomatic and Legacy victories
([`docs/plan_heritage_and_influence.md`](plan_heritage_and_influence.md)). That link is real, not decorative: range is the
observing band's sight and contact is found inside the sight sweep (`.claude/rules/core_sim/connections.md`),
so a band that walks long migrations meets more peoples, holds more ties, and culture spreads over
ties (`docs/plan_contact_and_logistics.md` §Settled by #530). Moving well is how a nomadic people wins.

**The formula (#800).** `raw = 100 x (weights.skills x skills_norm + weights.distance x
distance_norm)`, then an EMA (`smoothing`, as the Sedentarization Score smooths). *Skills* is the mean
progress of herd lore, travois and drives on the ledger. *Distance* is a **rate**: the hexes a
resident band stepped this turn while following a herd, whatever the herd's roam state, over
`references.hexes_per_turn`, population-weighted across the faction's bands. Herd lore is stricter and
learns only on a `Migrate` leg. All four numbers are Workbench levers
(`mobility_config.json`; the `mobility` kind), settled by playtest.

## Open items

- **What the score feeds** — its ladder, bonuses and victories are
  [`docs/plan_heritage_and_influence.md`](plan_heritage_and_influence.md)'s.

## Slices

Sub-issues of the arc, #251.

1. **Camp kill** — shipped with this doc (#796).
2. **Migration mode** (#797) — the band's standing order on a migratory herd: camp in the herd while
   it loiters, move with it while it migrates, catch up when it starts far off. The wire field and the
   box on the hunt order (§Migration mode is a choice on the hunt).
3. **Hunting by need** (#798) — the need-paced trigger for a band in migration mode.
4. **The roaming skills** (#799) — Herd lore, travois, drives, on the knowledge ledger. Drying is
   #708's.
5. **The mobility score** (#800) — the readout; it becomes Influence (`docs/plan_heritage_and_influence.md`).

## See Also

- `docs/plan_band_fission.md` — *fork*; the split a roaming band reaches for when one herd is not
  enough.
- `docs/plan_civilization_steps.md` — spoilage, "Rot teaches storage", the drying rack; belief as a
  place.
- `docs/plan_contact_and_logistics.md` — contact, ties, and culture over them.
- `docs/plan_hunt_through_combat.md` — what it takes to bring a mammoth down at all.
- `docs/plan_settlement_population.md` — the rooted column and `SedentarizationScore`.
- `.claude/rules/core_sim/work-party.md` — the far hunt, the porters, the load at the source.
- `.claude/rules/core_sim/band-carry.md` — the ferry reach and the long-move shed.
