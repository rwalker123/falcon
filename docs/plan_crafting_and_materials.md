# Crafting & Materials

**Status:** design settled, nothing built.
**Realizes:** issue #494 (slice 3 of #491). **Forces:** issue #520.
**See also:** `docs/plan_early_game_labor.md` → "Equipment / TOE" (the depletion cliff this is the
other side of), `.claude/rules/core_sim/equipment.md` (the TOE as built),
`docs/plan_hunt_through_combat.md` §4.8.

Equipment today is **start-stocked and not craftable**, on a two-tier durability cliff — so running a
kit dry is a one-way door and the band steps down to bare hands permanently. `plan_early_game_labor.md`
calls equipment depletion "the pacing dial of the first act", and a dial only reads as one once there
is something on the other side of it. This is that other side.

---

## 1. What a material is

**A material is generic. There is no "deer hide" — there is Hide.**

A material declares its own **characteristic axes**, its **craft**, and whether it can be worked
bare-handed. A *source* — an animal, a plant, later a deposit — states the characteristics of what
*it* yields. Nothing in the model is fauna-shaped or flora-shaped: the same yield edge hangs off all
three.

```json
// materials.json
"characteristic_bands": [ { "name": "poor", "from": 0.00 }, { "name": "fair",      "from": 0.30 },
                          { "name": "good", "from": 0.55 }, { "name": "excellent", "from": 0.80 } ],

"hide":   { "craft": "tanning",       "characteristics": ["toughness", "suppleness"], "hand_workable": true  },
"fibre":  { "craft": "weaving",       "characteristics": ["fineness", "strength"],    "hand_workable": true  },
"bone":   { "craft": "bone_working",  "characteristics": ["density", "length"],       "hand_workable": true  },
"metal":  { "craft": "smithing",      "characteristics": ["hardness", "working_temp"], "hand_workable": false,
            "varieties": {
              "tin":    { "hardness": 0.10, "working_temp": 0.05 },
              "copper": { "hardness": 0.25, "working_temp": 0.20 },
              "bronze": { "hardness": 0.55, "working_temp": 0.30 },
              "iron":   { "hardness": 0.75, "working_temp": 0.70 },
              "steel":  { "hardness": 0.95, "working_temp": 0.85 }
            } }
```

### A characteristic VECTOR, never a quality scalar

Mammoth hide is `toughness: excellent · suppleness: poor`; a hare pelt is the reverse. A sled reads
toughness and cordage reads suppleness, so those are not two rungs of a quality ladder — **there is no
"best" hide**, only the right one for the job, and spending the mammoth hide on a basket is a mistake
the player can make. A single quality scalar would rank them, name a winner and delete that decision.

**The rating belongs to the AXIS, not to the material.** "Excellent toughness" says the toughness is
excellent; it makes no claim about the hide. That is what lets ordinary quality words coexist with
there being no best hide.

### Varieties are NAMING, not materials

If copper and tin are both just *metal*, an alloy recipe cannot name its ingredients. The physics
separates them, but specifying bronze as *"9 parts metal at hardness .20–.35 plus 1 part under .15"*
is unreadable to the author and worse to the player.

So a material may declare **varieties**: named presets over its own axes. The author writes `copper`,
the player reads "Copper", a batch displays as its nearest variety — and the material stays one
generic thing with one craft and one tool axis. It is also what collapses the metal tech ladder into
one mechanism: there is no separate Bronzeworking and Ironworking, only Smithing plus a furnace whose
temperature ceiling decides which varieties are reachable.

### Bands: categories on screen, exact numbers underneath

A source states an **exact** reading (`toughness 0.55`). The panel and the recipes speak in **four
bands** — `poor · fair · good · excellent`. Three consequences, and all three are load-bearing:

1. **It is the merge rule.** Two arrivals landing in the same band become one batch, so a band hunting
   deer for two hundred turns holds one pile of hide rather than two hundred. Without this the store
   grows without bound.
2. **The exact value survives the merge** as the batch's weighted average, and crafting resolves the
   output's quality from it — so two `good` hides are not interchangeable, and a recipe wanting *good
   toughness* pays out differently for `.58` than for `.79`.
3. **The band rates the AXIS, not the material** (see above). `tough: excellent · supple: poor` is a
   mammoth hide: right for a sled, wrong for cordage.

---

## 2. Stock

A band holds a material as **batches** — a quantity plus its characteristics — in `LocalStore`,
alongside provisions, fodder and trade goods. `balance_supply_networks` is commodity-generic, so
materials already pool with same-faction bands inside supply reach and not beyond it.

> **This is a real change to `LocalStore`**, which is `BTreeMap<String, Scalar>` today and is shared
> with the food economy. It is the price of "not all hide is the same": a single pooled average would
> be flat and free, and would silently drag a mammoth hide down to a deer hide the moment the two met.

**Every yield edge carries materials.** A species/plant config is **authored per row and tunable** —
it names a material and states the characteristics *it* gives:

```json
"red_deer": {
  "hunt_yield": {
    "provisions_per_biomass": 0.050,
    "materials": [
      { "material": "hide", "per_biomass": 0.010,
        "characteristics": { "toughness": 0.55, "suppleness": 0.60 } },
      { "material": "bone", "per_biomass": 0.002,
        "characteristics": { "density": 0.80, "length": 0.35 } }
    ]
  }
}
```

The flora edge is the same shape on `flora_config.json`, and a deposit's will be too.

---

## 3. Recipes

**One structure: `inputs → outputs`, both lists of THINGS, where a thing is a material or a piece of
equipment.** Bronze and steel are not special cases.

```json
"bronze": {                                    // material from materials
  "craft": "smithing",
  "inputs":  [ { "material": "metal", "variety": "copper", "amount": 9 },
               { "material": "metal", "variety": "tin",    "amount": 1 } ],
  "outputs": [ { "material": "metal", "variety": "bronze", "amount": 10 } ],
  "needs_tool": { "stat": "working_temp", "at_least": 0.30 }
},

"sled": {                                      // equipment from a material
  "craft": "tanning",
  "inputs":  [ { "material": "hide", "amount": 18, "reads": "toughness" } ],
  "outputs": [ { "equipment": "sled", "amount": 1 } ],
  "grades": {                                  // KEYED BY characteristic_bands, and validated
    "poor":      { "effects": [ { "stat": "hunt_carry", "equipped": 30.0 } ] },
    "fair":      { "effects": [ { "stat": "hunt_carry", "equipped": 34.0 } ] },
    "good":      { "effects": [ { "stat": "hunt_carry", "equipped": 40.0 } ] },
    "excellent": { "effects": [ { "stat": "hunt_carry", "equipped": 46.0 } ] }
  }
}
```

**A recipe reads ONE characteristic** (`reads`), which is what makes "no best hide" real.

### ONE QUALITY LADDER FOR THE WHOLE GAME — the grades ARE the bands

**A grade is named by a `characteristic_bands` entry, and a recipe declares no seams of its own.**
The same four words rate a hide's toughness on the panel's rail and rate the sled you make out of it:
a reading of `.55` is *good* in both places. An earlier cut invented `coarse / standard / fine` for
crafted things, which is a **second vocabulary for one idea** — the player learns quality twice and
each ladder reads as though it measured something else.

**It also deletes a set of numbers, and that is the load-bearing half.** The cut points already exist
in `characteristic_bands`; a per-recipe `when` beside them is a **second authority to drift from**,
which is the mistake this design already records rejecting twice — `dispersion` multiplies a species'
own `wariness` rather than reading a "jumpy" flag, and `max_body_mass` reads `body_mass` rather than a
`size_class`. So the output's grade is simply the band of `min(material reading, tool ceiling)`.

**Enforced at load, never by convention.** `validate` rejects a grade key that is not a declared
band, and a recipe whose lowest declared grade is not the **first** band (something must answer for a
reading of `0.0`). A band a recipe does not declare **inherits the one below it**, so a recipe wanting
three steps writes three. That is the `UnknownItem` rule again: a key is a `String`, so validate is
the only thing between the file and a running sim.

> **The migration is NOT a rename.** The shipped seams (`0.00 / 0.45 / 0.75`) do not line up with the
> band cuts (`0.00 / 0.30 / 0.55 / 0.80`), and today's `standard` grade is pinned to the shipped
> equipped rate so that a standard-grade craft reproduces the current game exactly. Under the band
> cuts that anchor lands on **`good`** — so hold `good` at the shipped number and fan the other three
> around it, or the shipped opening moves.

> **Continuous in, discrete out — and this is a constraint, not a preference.**
> `EquipmentEffect` names the value a stat **takes** and has no representation for a multiplier
> stacking on something else; that is what makes *"flat until expiry, then a step down"* structural
> rather than remembered (`equipment.md` → "The three rules"). So a continuous reading may never
> scale a resolved stat. It selects a grade, and the grade declares absolutes.

Grade is fixed at craft time and never moves, so it is **not a taper**.

---

## 4. Equipment gains a COUNT

Today `BandEquipment` records **condition, not count** — one wear number per item id, with an absent
entry reading as a *full* item. That was correct for exactly as long as nothing could make a second
spear.

Crafting ends it. Equipment stocks in **batches like materials do**: `{count, grade, wear}`. Ten
spears made together from the same hide with the same tool wear together; the next ten are their own
batch.

Three things follow:

- **"You don't own a Loom yet" is count 0.** No invariant to invert, no absent-means-full trap.
- **Work wears the ten that went out, never the spares.** Spares wear only from lying in the open,
  and not at all in a storehouse (`docs/plan_logistics.md` §5.1), so stockpiling ahead of a hard
  season is a real strategy for a people that can store.
- **A party can be PARTLY equipped** — 16 hunters and 10 spears. Capping the party was considered and
  **rejected**: the other six still go, and they hunt bare-handed. That is a take/combat problem
  rather than a crafting one and is tracked as **#520**.

---

## 5. Crafts (knowledge) and tools

**One craft track per material** — Fibre → Weaving, Hide → Tanning, Bone → Bone-working, Metal →
Smithing. They sit in `IntensificationKnowledgeState` beside the ladder's existing five.

| | scope | lifetime | answers |
|---|---|---|---|
| **Knowledge** | faction-wide | permanent | *what can be made at all* |
| **Tools** | band-local | consumable, worn per use | *how well this band makes it* |

That is the ladder's own `"I know how"` versus `"this band can"` split, which `equipment.md` already
states for husbandry.

### Crafting is the fourth teacher

Hunting teaches Herding and Penning, foraging teaches Cultivation and Seed Selection, keeping a pen
teaches Penning — and **crafting teaches its own crafts**. The lesson is charged on the **same
quantum as the wear**: per item completed, so the thing that consumes the tool and the thing that
teaches the craft cannot drift. What is being made decides what is learned.

> **The land decides what a band is good at.** A band that lives by hunting wears out spears and
> learns knapping; a gathering band wears out baskets and learns fibre-work; a band that cannot reach
> bone never advances Bone-working. Specialisation emerges from where you are standing rather than
> from a tech menu.

### Tools are EARNED, never a prerequisite

You cannot make a Loom at the start — Weaving must be learned first, and it is learned *by weaving
bare-handed*. So there is no opening move where everyone builds tools first, and a tool run dry drops
the band back to the rate the game already ships at rather than into a spiral.

- **A tool bounds ONE material** and grants nothing outside it — the shape `max_body_mass` already
  runs on.
- **Its payload is its `effects` list**: quality ceiling, material efficiency, bench speed. Present
  effects apply; absent ones do not. Speed alone is the weak one — no land is better at it, so a
  speed-only tool never touches the move/stay decision.
- **Output grade is the band of `min(material reading, tool ceiling)`.** Excellent flax with no loom
  still makes a `good` basket — the bare hand's ceiling is what the band is capped at.
- **A material's tool is never made from that material.** The bone awl costs fibre and hide, never
  bone, or you would need the scarce material to make the thing that stretches it.
- **A tool is gated on the craft of the material it BOUNDS, and on nothing else.** The loom needs
  Weaving, the tanning frame Tanning, the bone awl Bone-working, the billet Knapping; the crafts of
  what the tool is made from are not required. It cannot deadlock because the bounded material must be
  hand-workable (`hand_working`, enforced at load): the craft is learned by working the material bare-handed
  before the tool exists. Metal, which a bare hand cannot work, is the material this rule refuses to
  gate a tool on until that changes. The ladder then falls out with nothing added: work clay → learn
  Clay-working → ... each tool arrives after the hand-learnable craft it serves.

### Organic degrades; mineral is gated

You can twist cordage by hand and scrape a hide with a sharp rock, so fibre, hide and bone fall back
to a bare-handed rate. **You cannot work metal without heat** — there is no bare rate — so that
material requires its tool outright. It is **one flag on the material** (`hand_workable`), not a
prerequisite on every recipe that touches it.

> **The sim needs no *"you cannot craft that"* branch** — a zero rate refuses it exactly as
> `max(0, attack − defense)` refuses a hunt. **But the panel must say so out loud**, greyed and
> reasoned, never a bench that silently does nothing. That is the same split `KitRoster.kit_offer`
> already makes for a snare against a Red Deer: no branch in the sim, an explicit reasoned refusal in
> the client.

---

## 6. Tiers

Quality tiers moved here from #493 deliberately: a tier is **unobtainable in a game with nothing that
can craft it**.

- **Upgrades nest inside an item; they are not separate items.** A kit's `uses` list keeps naming
  `spears`, never `flint_spears` — the *recipe* ids (`spears` / `spears_flint`) carry that
  distinction, because a recipe is what names the material a tier is made of.
- **What is SHARED stays on the item, what the MATERIAL buys sits on the tier.** A spear is a thrown
  weapon whatever it is tipped with (`dispersion` on the item), while `attack` and
  `starting_durability` are what the material changes.
- **WHICH TIER A CRAFT MAKES IS THE RECIPE'S TO SAY** (`RecipeOutput::tier`), and it is **mandatory
  on any item declaring more than one. That is what lets ONE ITEM HAVE TWO RECIPES** — `spears` from
  bone at `plain` and `spears_flint` from knapped stone at `flint`, different inputs and different
  stats, both craftable at once. This bullet read *"tiers are knowledge-gated, and flint ships
  known"*; knowledge-gating survives as `EquipmentTier::requires_knowledge` and the fallback
  `craftable_tier`, but **nothing shipped uses either** — a faction-wide gate can answer only one
  tier per item, so it could never have expressed the pair.
- **THE OPENING TIER IS `plain`, AND IT IS TODAY'S SPEAR** — `starting_durability 100`, `attack 20`,
  verbatim. The migration was a pure re-homing and not one number changed value, which preserves
  `equipment.md`'s *"the shipped opening is unchanged"* invariant. **It was called `flint` until
  issue #736** and the rename moved no value either: the name was a lie (the tier is bone, hide and
  fibre) and it became unusable the moment a real knapped tier existed.
- **`flint` IS a shipped row now, on `spears` / `clubs` / `hoes`** — harder-hitting and **brittle**
  (`attack` 26 / 9 and `build_work` 0.7, all at `starting_durability` **70** against 100), which is
  the first use of this file's own *durability and performance are orthogonal axes*: a straight
  upgrade retires the bone path one rung up, and a brittle one keeps both alive permanently.
- **Ship no bronze row in the config.** An unreachable tier is the same objection #493 used to defer
  tiers here, and `SubsistenceSection.equipmentConfigJson` publishes the whole config to the Workbench,
  so it would be *visible* dead content — metal has no producer. **`flint` ships because it IS
  reachable**: stone has a producer and the book carries a recipe that makes it. A
  **knowledge-gated** tier is still fixture-only; bronze becomes a config row the day #325 lands.

**This is what forces the equipped rates out of `labor_config.json`.** It owns the equipped haul rates
(`40.0` hunt, `8.0` forage) and several telemetry sites read them as the equipped reference. Once
grades and tiers declare their own values, the equipped side lives on the tier,
`labor_config.json`'s numbers become the **no-equipment baseline**, and every reference-rate reader
resolves through the item table.

---

## 7. The client — a Materials & Crafting panel

> **Replaced by the Production map overlay (#993).** What follows is the panel's original design, kept
> for its reasoning. The overlay as built: `.claude/rules/client/production-overlay.md`.

Prototype: the artifact linked from #494. It is drawn in `HudStyle.gd`'s palette at real proportions.

**Its own panel, launched from the Band/City panel header** — an `_make_icon_button` beside the cycler
and dock chooser, the same builder the collapse toggle uses. The header is subject-independent chrome,
so one button serves a band page and the faction page, and the band zone's 300px budget is untouched.
From a band page it opens on that band; from the faction page it opens on the last band loaded, which
`BandPanelController` already holds (`render_faction` never touches `_panel_band`).

**The band is named by a picker flanked by the shipped cycler** — `HudWidgets.build_field_key` +
`build_option_picker`, plus `BandCityPanel`'s own `◀ n / N ▶`. The arrows walk the roster; the
dropdown jumps. Both are dead today, there being one player band.

**Left rail — what you have.** One group per material, the group header carrying its craft track; one
row per batch, showing the amount and its characteristic bands. Nothing else: no provenance, no
per-turn rate, no catalogue of materials the world does not yet contain.

**Right — the bench and the ledger.** The bench states what is being made, its progress, the crew
stepper and what it is teaching. The ledger is one table in three groups: the band's kit, bench tools,
and recipes that make stock.

### The bench IS the assignment — and you staff it

Pressing **Make** adds that recipe to the bench's **queue** (below) — onto an empty bench it is the
job at once, **with nobody on it**; the bench's `− 2 +` stepper is how the crew is set. The bench
works **one order at a time**, top of the queue first. **Any recipe the band knows may be queued,
short of material or not** — only an unlearned craft is refused; the bench skips a short order and the
queue forecast (`shortToFinish`) says what it will run short of. The wire's `CraftOffer.queueable` is
that gate, distinct from `available` ("a pass can run now").

**The sim never picks the crew.** A crafter is a hunter who is not hunting — the bench spends from
the same pool the labor allocation does — and dividing the band is the decision this game is made of
(`docs/plan_early_game_labor.md`). There is also no correct number to guess: taking every idle hand
wastes them, because a pass finishes **one** item and the overflow above its `work` is dropped, and
any smaller number is the sim inventing an intent the player did not state. So a staged bench reads
*"No one at the bench"* until the stepper moves, and that line is a **prompt, not an error** — the
wire says which (`blockedSeverity`, `neutral` here against `danger` for a shortage), so the panel
colours it as an instruction. Swapping the job on a bench that already has a crew **keeps that crew**:
naming no number is not an order to send anyone home.

**So there is no Crafter role card.** Scout and Warrior are standing roles with nothing to point at;
crafting always has a subject, so it is staffed like a worked source. That also sidesteps a measured
constraint: the WORKFORCE zone reads 326px against a 275px box and its column split sits *exactly* on
`band_panel_preview`'s levelness floor, so a third role card would have to be paid for by re-authoring
that split.

### The queue — one bench works its orders in turn

An **order** is `recipe × count`. The bench holds an ordered list of them and works **one a turn:
the first, in queue order, that holds a pile or can draw one now** — the worked order. An order short
of its inputs keeps its place and is skipped until they are there, and when it can draw again it
takes priority back; an order it then overtakes mid-item pauses with its pile. Each finished item
counts against the worked order, and when the count is met the order leaves and the next worked order
draws its own inputs. **The crew stays with the bench** across orders — a new order is not an order
to send anyone home — and an empty queue leaves the crew standing at an idle bench.

- **Every order has a count.** The repeat-until-cleared job is retired: "keep making cordage" is an
  order with a number on it, which is also what lets a suggestion net out what is already coming.
- **Make adds one**; the queued row's own `− n +` stepper raises it. A suggestion adds its whole
  count.
- **The player edits the queue**: change an order's count, remove it, or move it up. Removing an
  order that has drawn its inputs **loses them**, as clearing the bench always has — a drawn pile
  keeps no batch readings to return. Moving an order above one that has drawn **pauses** that order
  with its pile and progress intact; each order holds its own.
- **A skipped order says why.** Each queued order carries the bench's own refusal for it
  (*"Short 4.9 bone"*), empty when it can be worked; when no order can be worked the bench reads as
  its blocked head.
- **An order that will run dry says so before it stalls** (#777). Each order carries
  `shortToFinish`: what the stock on hand will not cover across every pass it still has to draw.
  The queue spends stock in queue order, so a later order is judged against what the earlier ones
  leave. **One shortage story per order**: a skipped order's `blockedReason` quotes these same
  numbers, and the row reads one muted line (`Short 2.0 bone`) whatever its status. The colour is on
  the status word — WAITING (skipped) red, PAUSED amber, QUEUED plain. The bench also posts one Notable event-dock line per material on the
  crossing (*"Wood will run short at the bench"*), linking to the Work tab where the crew is sent.
- **One bench, one queue.** The bench works every workable order at once (#873), each capped per
  item, and never splits into per-recipe crews (#595, closed for that reason). Growing past one
  bench, into workshops, powered works and factories, is `docs/plan_production_ladder.md` (#1108).

### Suggestions — what to make next, ranked by who is going without

The panel opens with a short ranked list of what to make. It is computed **in `core_sim`**, so the
AI's Craft specialist (#668) and auto-craft (#779) read the same list rather than each deriving one.

**On the logistics network this list becomes the requests that reached the bench**
(`docs/plan_logistics.md` §6.2, #1079): a band's own shortfall lines are one source among every
holder's equipment requests, ordered by the network's priority ladder (§3.5), where *workers going
without* widens to *people going without* and a footing can put army gear first. The rules below
are its turn-1, one-band case.

- **The score is workers going without the tool their job needs.** A missing hoe costs a gardener
  work; a missing spear costs a hunter attack and carry, which is food, not work — so no single unit
  of *output* can rank them against each other. A worker without the tool means the same thing for
  both. Ties break by item id, so the order is stable.
- **Each suggestion says what the shortage costs in its own unit.** Gear that adds build or keeping
  work states it as work a turn (`missing units × the work one unit adds`, the `build_work`
  `equipped` value); gear that does not reads as the people going without (`3 hunters bare`).
- **The count is the WHOLE shortfall**, never capped by what the band can afford to make now. The
  shortfall is what later turns into "go and fetch wood" (#777); capping it to today's stock would
  hide exactly the gap that warning exists to name. A suggestion carries that warning as its own
  `shortfalls`: what the whole count needs, struck against the stock the queue leaves.
- **What is already queued is netted out.** A suggestion asks for `shortfall − queued`, and drops off
  the list at zero — so the click does not keep re-offering the same spears.
- **Its sources are the consumers that draw on the band's stock each turn**: the standing pools
  (`poolToe`), the site crews (their keeping TOE), and the take rows (`kitToe`). A **detached party is
  not a source** — it carries the kit it left with and is never resupplied, so nothing crafted now
  reaches it.
- **The build queue is read whole, in order.** Each job takes the tools it needs from what the band
  holds, in queue order, and a tool an earlier job took is not there for a later one. With 2 crooks
  and two queued jobs that each need 2, the first is covered and the second asks for 2 more. With a
  Cultivate between them, the list reads 2 hoes and then 2 crooks.
- **The list runs in three tiers:** every shortfall outside the build queue first (pools, site crews,
  take rows, ranked by workers going without), then the build being worked now, then later builds in
  queue order. An item short in two tiers is one suggestion for the total, at its earlier place.
- **A spent tool counts; a worn one does not.** A tool performs at full strength until it expires,
  so wear costs nothing today. Tools about to expire are the forecast's subject (#778).
- **Whether it can be made at all is the offer's question**, not the suggestion's: a suggestion
  names an item, and the panel reads the existing `CraftOffer` for that item's refusal and recipe.

### Auto-craft — the bench works down the list on its own (#779)

An opt-in **Auto** switch on the bench, per band. It reads the same suggestion list as the panel, so
the player only steps in to override.

- **It fills an empty queue, and only an empty one.** When the bench has no orders, Auto queues the
  top suggestion for its whole count, as one order tagged `auto`. When that order is met, Auto queues
  the next. Anything the player queues sits in the queue like any order, so overriding is just
  queueing; Auto adds nothing while an order is there.
- **It waits rather than walking down the list.** If the top suggestion is short of materials, the
  bench waits on it with the usual shortage line. Going further down the list unasked would spend
  scarce material on things lower down, which is the decision the ranking exists to make.
- **Skip is the player's say-so to move on.** It appears only on the auto order the bench is waiting
  on. The item is passed over until one of it can be drawn from stock, then it is eligible again.
  It returns the next time the queue is empty and never preempts a running order. Make next keeps
  listing it, dimmed, saying what it is waiting for.
- **The crew stays the player's.** Auto never moves the crafters stepper, as the bench never picks
  its crew (above).
- **An auto order is an ordinary order.** It can be counted, raised or removed like any other.
  Switching Auto off leaves the queue as it is and forgets every skip.
- A suggestion for a craft the band has not learned is passed over, since the queue would refuse it.

### Coming up — the kit that wears out before a new one could be made (#778)

The list above is what the band is short of **today**. Below it, the same list names what will run
out **before the bench could replace it**, so the player crafts ahead of the step-down rather than
after it.

- **The rate is the wear the band was actually charged.** Every wear charge in the game passes
  through one seam (`BandEquipment::wear_item`), so the band records the condition each item lost
  there, per turn, over the last `wear_forecast.window_turns` turns (`equipment.json`, **10**). The
  rate is that sum divided by the turns recorded (never more than the window). A band with no turn
  recorded forecasts nothing.
  - *Why a trailing window, when food is projected forward:* food has a herd model to run forward;
    wear has no model except the ~25 charge sites themselves, and a hunt's strikes come out of the
    combat roll and land in lumps every few turns. Recording the shipped charge is exact, cannot drift
    from it, and averages the lumps honestly. It lags a change of staffing by a few turns, which is
    the price.
- **The horizon is the bench's lead time, so a slow craft is warned earlier.** Per item, with the
  recipe the ledger marks `suggested` for it: the turns the bench needs to finish the work already
  queued ahead, plus one unit of this item, at the bench's current crew — each queued order at its
  own recipe's rate, an order the bench cannot advance adding nothing. **An unstaffed bench is quoted
  at one crafter**, not at never. Rounded up, at least one turn. An item no recipe makes, or whose
  recipe one crafter cannot advance, has no forecast.
- **What runs out is struck by the ledger's own rule.** The rate × the lead time is charged against a
  copy of the band's ledger through the same consumption step `wear_item` uses (most-worn batch
  first, a unit retired at its tier's durability), so the forecast spends units in exactly the order
  the turn will.
- **It counts only what someone is using.** The need for an item is the sum of what its consumers
  require (the same lines the list above reads — the larger of the standing and hunt-turn passes).
  Units coming up = `max(0, need − live after) − max(0, need − live now)`: a spare unit nobody holds
  absorbs a loss before anything is suggested, and a unit already short today is not counted twice.
  Bench tools are not consumers on those lines, so they are not forecast.
- **One suggestion per item.** An item short today and wearing out too is one entry whose count is
  both, netted once against the queue; it ranks where today's shortage puts it. An item that is only
  coming up ranks **below every shortage**, soonest-to-run-out first, ties by item id.
- **Auto-craft reads the same list**, so it reaches a coming-up item only when nothing above it is
  usable — the player's "if there is nothing more urgent to make".
- **A detached party forecasts nothing**, as it suggests nothing. A band split off by fission starts
  with an empty window and measures its own.
- **Not forecast here:** a site's next rung needing a tool the band lacks, and a pool growing past its
  stock. Both turn on choices the player has not made yet.

### Readout rules

- **The ledger carries no condition column.** Its four columns are **Item · Owned · Rebuild costs ·
  action**. How worn a thing is has one home — the Band panel's WORKFORCE role cards, which state the
  condition of the item behind each kit beside the role that kit sets — and that is where a player
  asks *"how worn is my gear"*. This panel answers *"what does it cost to rebuild"*, so a condition
  readout here would be the same fact in two places free to disagree.
- **The OWNED cell is count and grade** — `×3 · good`. It is the question the panel could not
  previously answer at all, and it is what tells a player that the thing they just crafted exists.
  Owning none states the **consequence** rather than the arithmetic (*Bare hands* for a kit, *Not
  made* for a tool): `×0` is the same fact and the worse sentence.
- **A STOCK ROW REPORTS THE BAND'S PILE OF THE MATERIAL IT MAKES, and the pass's yield rides with the
  COST.** This bullet used to read *"a stock recipe, which owns nothing, states what a pass yields
  instead (`→ 6 cordage`)"*, and the premise was false: a crafted material is banked in
  `material_batches` exactly as a gathered one is, so the Owned cell reports the pile: **the band's
  TOTAL of it, summed across every batch, on one line.** It was reported from play as *"the count
  isn't working"*, because a cell under a head reading **Owned** was answering a different question.
  **A material is measured, not counted**, so no `×`: `9.3`, not `×9`.
- **THE PER-RATING BREAKDOWN IS THE MATERIAL RAIL'S, AND THE LEDGER DOES NOT REPEAT IT.** The Owned
  cell splits a kit ONE LINE PER GRADE because two grades are different objects and the grade appears
  nowhere else in the panel; a material's ratings are already drawn in the rail, wider, in the same
  panel, always visible. A per-batch split here was built and then withdrawn — measured, the
  characteristic chips wrap in the 172px column and cost the ledger 29px, which is width and height
  spent on a second copy of the rail's own fact.
  The yield moved to the Rebuild-costs cell — `4 wood · 0.5 hide → 1 hurdles` — where `inputs → output`
  is what an arrow means; alone in a cell it named a relation with nothing on its left.
- **A band may hold one item at two grades, and the cell lists them** — three spears knapped off poor
  bone and two off excellent are genuinely different objects, and the sim already stores them as
  separate batches for that reason. `×5 · excellent` would be a lie. Collapsing to one grade needs a
  rule for *which*, and every candidate misleads: the best flatters, the worst alarms, and the batch
  currently in service is chosen by **wear, not quality** — so it would move for a reason that has
  nothing to do with what the row claims.
- **ONE ROW PER THING MADE, AND NO TIER IS SPOKEN.** The ledger is one short row per item — or per
  material, for a stock recipe — under **Kit · Bench tools · Materials**: name, Owned, Costs, Make.
  An item with more than one recipe carries a **"2 recipes" link** that opens a small read-only table
  (recipe, costs, what it makes, how long it lasts, and how many the band holds where the recipes make
  different tiers), and **Make** on it drops a picker in under the row. **The recipe is fixed once the
  build starts.** A row per recipe was built first and rejected from play — Spears appeared twice —
  and so were three richer single-row layouts (recipe chips, every recipe on its own line, fold-out
  lines), as overloading a row that must stay short.

  **There is no tier column and there are no tier heads.** An item with two recipes holds both of its
  tiers in one row, so there is nothing to sort it under, and a head saying `plain` over most of the
  kit said nothing the player needed. The **Owned cell names no tier** either: it says how many the
  band holds and at what grades, and which tier those units are is answered per recipe in the recipes
  popup (`CraftOffer.ownedAtTier`), where the tier is already the subject. The tier still decides every
  number an offer quotes; it is simply never printed as a word.
- **The life meter is a fuel gauge, not a performance meter** — the rule still governs every surface
  that *does* show condition. A spear at 34% is exactly as deadly as one at 100%, so condition is a
  discrete chip and is read in **turns left**, never as a percentage: a single percentage bar would
  draw the taper the model does not have.
- **A refusal names its number.** *"Short 4.9 bone"*, never *"cannot craft"*; and *"Not needed yet"*
  reads differently from a shortage, because one is a shrug and the other is a problem.
- **Sorted by urgency** — worn first, untouched last, dimmed rather than hidden. The ledger reads
  condition as a RANKING (which rebuild is most urgent) without printing any of it.
- **The card is bounded by the room, not by the window.** A docked panel reserves a strip of one
  screen edge and every other surface lives in what is left; this one is free-floating, so it is
  measured against the HUD's already-inset `LayoutRoot` and scrolls its ledger internally when the
  room is short.

### Ordering a whole kit

A kit is the set of items a job needs (`equipment.json` `kits`), so the ledger carries a **KITS** group
above Gear: one row per kit, and **Make** on it opens a picker for **how many kits to build**. One kit
is one unit of each item the kit uses; the number is the player's, and it is **never netted against
who already has a kit and never refused** — *"We shouldn't prevent a kit from being built. The number
should be the number of new kits to build, it shouldn't matter how many hunters are not kitted."* The
ledger row still shows who is equipped and who is without as information. The picker offers a recipe
per item with its cost, and says whether the recipes' total inputs exceed the band's free materials.
**Start** sends one command — the kit, the count and one recipe per item — and the sim queues that
many of every item. The queue shows the result as one grouped box (status, kit and count, progress, a
collapsed per-item line that unfolds into part rows with their own steppers; the group has one raise
and one remove).

- A kit order is a set of ordinary orders kept **contiguous**; raising or removing the group acts on
  every part, and an item already made stays in the store.
- **`have` counts only the units that serve the kit's own jobs, plus spare units** — a sled held by a
  woodcutter does not equip a hunter. A queued build's forecast never counts as a unit held.
- The picker's shortage is arithmetic over published terms (per-pass inputs with the bench's material
  efficiency applied, and the stock left after the queue's claims), so the sheet and the bench cannot
  disagree. As-built: `.claude/rules/core_sim/crafting.md` → "Kit orders"; the panel:
  `.claude/rules/client/crafting-panel.md`.

### Deferred

Where a batch came from and what it earns per turn belongs in a **popover off the material row**, the
idiom `DisclosureController` already provides for Food / Morale / Growth / Trade / Kit. **It must be a
popover, not an inline expansion** — `.claude/rules/client/band-readouts.md` records that as a
correctness rule: expanding
inline grew a label *after* its zone had picked a height tier, and the `clip_contents` host silently
sliced the rows beneath it.

---

## 8. Open

- **#520** — the hunt take must resolve a partly equipped party. Blocked on counts landing here.
- **#325 / #326** — minerals. Wood, stone, clay and metal have no producer until they land, so this
  arc ships with the three organic materials and bronze stays out of config.
