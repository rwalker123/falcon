# Plan: The production ladder — hand crafters to industry on one engine

Issue: #1108. Status: **first draft for iteration** (2026-12-18).
Parents and neighbours: `docs/plan_crafting_and_materials.md` (materials, recipes, the bench, bench
tools: everything this builds on), `docs/plan_intensification_ladder.md` and
`docs/plan_standing_upkeep.md` (the rung engine a workshop is built on),
`docs/plan_logistics.md` §6.2 (a workshop is a holder that asks and offers),
`docs/plan_labor_at_scale.md` → City orders (full-time crafters, #866),
#326 (minerals: clay and ore have no producer yet).

> **One engine, from the first spear to the last factory.** A band scraping a hide by the fire and
> a mill full of looms are the same machine: people deliver work against a recipe, the recipe
> turns inputs into outputs, and what they work with decides how much work each person delivers,
> how good the result is and how little is wasted. What changes over the game is what each person
> works *with* (bare hands, a tool, a workshop, a powered machine) and what the chain makes. It is
> never a second system.

---

## 1. The rule every rung obeys

**A recipe's work and inputs never change.** Making a sled costs the same work with bare hands,
at a tanning bench, in a tannery and in a factory. Every step up the ladder raises **what one
person delivers per turn**, never the size of the job. This is the rule build kits already follow
(`docs/plan_standing_upkeep.md` §4.8: gear is productivity), carried into production.

Each step adds **one lever** and keeps every lever below it:

| Step | What is new | The lever it adds | Status |
|---|---|---|---|
| **Hand crafter** | anyone free works by hand | the craft line's bare-hand rate and quality ceiling | built |
| **Bench user** | a bench for one craft line (§3.4) | faster work, a higher quality ceiling, less waste | built (P1, per craft line) |
| **Workshop** | a building on a hex holding a few benches | a work bonus for its crafters; heat; room for more benches | §4 |
| **Powered works** | a power source feeds the workshop | machines: benches that deliver work from power, not from muscle | §6 |
| **Factory** | a building holding many benches | room for many machines and their tenders, fed by an engine | §7 |
| **Industry** | factories make parts for other factories | a machine is a bill of parts; output moves in bulk | §8 |

**The rate, as built and as it grows.** Today a bench order advances by
`(at_tool × tool_speed + by_hand × hand_rate) × progress_per_worker_turn`
(`systems/crafting.rs`). The whole ladder is that line with two more terms:

```text
rate = Σ crafters ( speed of what they work with ) × workshop_bonus × progress_per_worker_turn
         where "what they work with" is bare hands, a tool, or a machine with power
```

- **The bench is the unit that scales.** A band carries a few benches, a workshop holds a few, a
  factory holds many. What a place can make is the benches it holds.
- **A machine is a bench that needs power.** It serves one craft line like a bench, wears per item
  like a bench, and declares a speed like a bench. The only new thing is that it draws power, and
  unpowered it gives nothing: its tender falls back to their own bench or bare hands.
- **The workshop bonus is a multiplier on the crafters working there**, 1.0 for a band's benches.
- **Quality stays `min(material reading, ceiling)`**, the ceiling now coming from the bench or
  machine the work is done at.

---

## 2. What the game has today (as built, 2026-12-18)

- **Materials:** hide, fibre, bone, wood, stone, hurdles, and the three cash-crop materials (grape,
  tea, tobacco). Each declares quality axes rather than one score, so there is no best hide.
- **Recipes:** 25. Every one but `hurdles` turns raw materials straight into finished gear.
  Hurdles are the only material a recipe makes.
- **Bench tools:** loom (fibre), tanning frame (hide), bone awl (bone), billet (stone). Each makes
  crafters about four times faster than bare hands and lifts the quality ceiling. Each serves
  exactly one material (`bounds_material`).
- **The queue:** one per band (`BandBench`, called "the bench" in code and on screen). It works every workable order at once, each capped at
  `crafters_per_item` per item in flight, crewed from the band's free hands at distance 0. It
  suggests what to make and can auto-craft.
- **Crafts are knowledge:** tanning, weaving, bone-working and knapping, learned by making things
  (10 items per lesson).
- **Nothing is built for:** in-between materials, a workshop, heat or fuel, non-human power, or
  any reason to make goods other than gear and hurdles.

---

## 3. In-between materials: production chains (slice P1)

**A recipe may output a material, and the next recipe may take it in.** The engine already allows
this (hurdles prove it). What is missing is the content, and one rule for what the new material's
quality is.

### 3.1 The first chains

Every one of these uses materials that have a producer today:

| Made material | From | Craft | What it is for |
|---|---|---|---|
| **leather** | hide | tanning | a leather sled; later harness, bags, clothing |
| **cordage** | fibre | weaving | corded traps, wattle hurdles; later nets, hafting, rigging |
| **timber** | wood | woodworking | wattle hurdles; later a workshop's build pile, boats and carts |

**Charcoal moved to P3** (decided 2026-12-18): nothing burns it until a kiln exists, and an
unused material is visible dead content in the Workbench catalogue, the reason bronze stays out
of config.

Each chain keeps the old one-step recipe. **The two-step path makes a longer-lasting version of
the same item** (decided 2026-12-18): a new tier of the item with a higher
`starting_durability`, its other stats unchanged. It is the tier pattern bone and flint already
follow (durability and performance are separate axes), so both recipes stay craftable and
neither is retired. Tanning first saves no hide, so "cheaper" was never the honest offer; the
extra work buys life.

| Made from it | Item | Replaces nothing; sits beside |
|---|---|---|
| leather + cordage | sled, `leather` tier | the hide sled and the framed sled |
| cordage + wood | traps, `corded` tier | the bone and wood traps |
| timber + cordage | hurdles (wattle) | the wood-and-hide hurdles: needs no hide (#841); copies its timber's quality (stoutness from hardness, span from pliancy, capped by the bench) and the pen counts hurdles by it, so good wattle covers more panels per unit |

### 3.2 What a made material's quality is

**Decided (D1, #1109, 2026-12-18): quality in is quality out.** Each axis of the output is read
from an axis of the input, capped by the ceiling of whatever made it. A recipe that makes a material maps its input's axes to the
output's:

```json
"leather": {
  "craft": "tanning",
  "inputs":  [ { "material": "hide", "amount": 2 } ],
  "outputs": [ { "material": "leather", "amount": 1,
                 "characteristics": { "toughness": "hide.toughness",
                                      "suppleness": "hide.suppleness" } } ]
}
```

- **The output reading is `min(input reading, ceiling)`**, the same rule a graded item uses, per
  axis. Excellent hide tanned by hand comes out as good leather, because the bare hand's ceiling is
  good.
- **The characteristic vector survives the chain.** A mammoth hide still makes tough, stiff
  leather; a hare pelt still makes soft, weak leather. There is still no best leather.
- **The made batch is an ordinary batch.** It merges by band, pools by rating and is spent worst
  first, with no new store code.
- **A material output states a fixed reading or copies one.** The hide `hurdles` writes its axes as
  literals (`stoutness 0.6`, `span 0.6`); `hurdles_wattle` copies them from its timber. Neither has a *grade* (`crafting.md`: "A MATERIAL OUTPUT CARRIES NO
  GRADE"), but it does have a reading. D1 adds the second form, a reading **copied from an input
  axis**, and keeps the first.
- **Every output axis is either copied or fixed.** A recipe names, per output axis, an input axis
  to copy from (`"hide.toughness"`) or a literal number. An axis with neither is refused at load,
  never defaulted: a defaulted axis is a silently wrong reading, the same reason a source must name
  exactly the axes its material declares. The hide hurdles keep their fixed readings; the wattle copies
  `stoutness` from `timber.hardness` and `span` from `timber.pliancy`, and the pen reads both
  (`intensification.md` -> "Counting a material by its quality"), so hurdle quality changes how many
  panels a unit covers.
- **Nothing in the chain improves a material.** A better tool or workshop only raises the cap;
  poor hide makes poor leather at the finest tannery. Garbage in, garbage out.

**Counted things.** A made object such as a hurdle or a plank is counted, not measured: you own 2,
never 1.7. That is #591, and the chains here follow whatever it decides.

### 3.3 New crafts

**`woodworking` joins the four shipped crafts, and wood moves into it** (decided 2026-12-18).
Wood belonged to weaving (withies), which would have put timber on the weaving bench. Wood and
timber now form the woodworking line, with its own bench (§3.4). Withy baskets still go to the
weaving bench, because a recipe's bench comes from the material it reads, and baskets read fibre.
Woodworking is hand-workable and learned by doing, so it needs no bench first: tools are earned,
never a prerequisite. `charcoal_burning` arrives with charcoal in P3.

### 3.4 Benches serve a craft line (decided 2026-12-18)

**What is a bench tool today is a bench: a station for one craft line**, not for one material.
The tanning bench (today's tanning frame) works everything traceable to hide: hide, leather and
what is made from leather. The weaving bench (the loom) works fibre and cordage; the carpenter's
bench works wood and timber.

- **A made material belongs to the craft of what it is made from.** Leather declares `tanning`,
  as hide does; a bench serves every material of its craft (`bounds_craft`, replacing
  `bounds_material`).
- **So quality in is quality out through the whole chain.** Excellent hide makes excellent
  leather at the tanning bench, and the same bench sews it into an excellent sled. By hand both
  steps cap at `good`.
- **A recipe that mixes lines goes to the bench of the material it reads** (decided
  2026-12-18), today's `bench_material` rule unchanged: the leather sled reads leather, so it is
  tanning work, and its cordage is an ingredient.
- **The gating rules carry over a level.** A bench is gated on its own craft, is never made from
  a material of its own craft, and its craft must have a hand-workable material, so the craft is
  learned by hand before the bench exists.
- **P1 adds one bench, the carpenter's bench**, for the new woodworking line.
- **Counting benches is P2's.** Today any number of items can be worked at one tool. Once
  workshops exist, the number of benches caps how many items are worked at a bench at once;
  working by hand stays unlimited, because anyone can scrape a hide on the ground.

---

## 4. The workshop (slice P2)

**A workshop is a rung on the intensification ladder.** It is built with work and a material pile,
kept with work every turn, rots when it is not kept, and is learned by practice. That is the same
engine that builds a pen, a granary and a monument. It is not a new building system.

### 4.1 What a workshop is

- **It sits on a hex, and it stays there.** A smithy, a tannery or a mill does not travel. A band
  that moves away leaves it behind to rot unless someone keeps it, exactly as a farm is left. This
  is what makes settling a real choice: the workshop is something to lose. *Recommended; open as D2.*
- **What it can make is the benches it holds** (D3, decided 2026-12-18). A workshop is a few
  benches under one roof, of any craft lines; a tannery is simply a workshop holding tanning
  benches. There is no per-craft workshop type: the bench (§3.4) already says what can be made.
- **It is a holder in the logistics network** (`docs/plan_logistics.md` §6.2). Its inputs arrive
  by request, its products leave as offers, and its crafters walk to it as any crew walks to its
  site. That is why it waits on logistics L5 (#1079): a workshop with no way to receive hide is a
  building nobody can use.

### 4.2 What a workshop gives

| Gives | How | Shape it reuses |
|---|---|---|
| **More work per crafter** | `workshop_bonus` multiplies the crafters working there | the productivity rule (§1) |
| **Room for benches** | the rung says how many benches it holds; they stay with the building, not the band | the fission rule already says "bench tools stay with the workshop" |
| **Heat**, for heat benches | a temperature ceiling (§5) | `needs_tool { stat, at_least }` |
| **Room for machines**, from the powered rung up | §6 | the bench |

**It does not cut a recipe's work, and it does not raise the per-item crew cap.** A sled still
takes one or two crafters at a time; a workshop makes more sleds at once by holding more tanning
benches, each working one item.

### 4.3 The rungs

The workshop is one branch with three rungs, learned in order by working the one below; each
rung holds more benches:

```text
benches the band carries (built today) → workshop (a few) → works (powered, §6) → factory (many, §7)
```

The carried benches stay rung zero. A band that never settles keeps crafting as it does today.

---

## 5. Heat and fuel (slice P3)

**Some materials cannot be worked without heat.** Metal has no bare-hand rate by design
(`hand_workable: false`), and clay is shaped by hand but fired in heat. Heat comes from a **heat
workshop** (hearth, kiln, furnace) burning **fuel**.

- **Fuel is a material with a `heat` axis.** Wood burns cool; charcoal burns hot. Later coal and
  coke join the same axis.
- **The heat a workshop reaches is `min(structure ceiling, fuel heat)`.** A furnace fed wood
  cannot smelt iron, and charcoal in an open hearth cannot either. That is the same `min` rule as
  quality, applied to temperature.
- **A recipe states the heat it needs**, as `needs_tool` already states a tool stat
  (`{ "stat": "working_temp", "at_least": 0.30 }`), and **burns fuel per item**, as an ordinary
  input. Firing is done per batch, so fuel is a recipe input, not an upkeep.
- **What becomes reachable now:** charcoal (wood exists). **What waits on #326:** pottery (clay)
  and metal (ore), because neither has a producer. Bronze then needs no new mechanism: it is
  `docs/plan_crafting_and_materials.md` §3's alloy recipe at a furnace hot enough for it.

---

## 6. Power: work that does not come from people (slice P4)

**Power is its own branch, under Works**, the area `docs/plan_knowledge_rows.md` already reserves
for "power networks". A power source is a rung on a hex that delivers **power units** each turn
to workshops in its reach:

| Source | Where | Fed by | Era |
|---|---|---|---|
| **Animal gin** | any hex | penned draft animals, kept like a pen's herd | first |
| **Water wheel** | a river hex | the river's flow (a site requirement, as a quarry needs stone) | first |
| **Engine** | any hex | fuel per turn (§5) | late |
| **Grid** | anywhere the grid reaches | a power station | electricity |

- **A machine is a bench that needs power.** A power loom serves the weaving line, declares a speed far
  above the hand loom, and draws power per turn of use. Its tender delivers the machine's speed
  instead of their own.
- **Short power is shared, never refused.** When the machines on a source ask for more than it
  delivers, each runs at the share served, and the rest of the tender's work falls back to their
  own tool or bare hands. It is the same "a shortfall is a fraction, not a wall" rule the store
  split (`settle_scarce_store`) already runs.
- **People still tend every machine.** Power multiplies a worker; it never replaces one. That
  keeps the people bar meaningful into the industrial era and keeps one rate formula.
- **The animal gin is the bridge from husbandry.** Draft animals from a pen are the first power
  source, so the pastoral and the making webs meet here.

---

## 7. The factory (slice P5)

**A factory is the workshop's top rung**, not a new kind of thing. It differs from the works below
it in three numbers, all config:

- **Room:** how many benches and machines, and so tenders, it holds.
- **The bonus:** a higher `workshop_bonus`, for organised work under one roof.
- **The power it needs:** a factory asks more than an animal gin can give, so it needs an engine
  or a large water wheel.

The real step a factory brings is **scale through the network**: it eats inputs faster than one
band can gather them, so it only runs when logistics brings them from many holders. A factory
nobody can supply sits idle, which is the right lesson.

---

## 8. Industry (slice P6)

**Industry is factories making parts for other factories.** A recipe's input may already be a
piece of equipment (`docs/plan_crafting_and_materials.md` §3: "a thing is a material or a piece
of equipment"). So a power loom can be a recipe of gears, frame and belts, each made in a
different workshop, and the bill of materials is just recipes feeding recipes.

- **Machines that make machines:** a machine-tool workshop makes the parts. The first machines
  are made by hand at a workshop, so nothing deadlocks, which is the existing
  tools-are-earned rule one level up.
- **Precision (D6).** Industrial output varies less: a factory's product depends on its machines
  more than on its raw material. Whether that needs any new term, or is fully covered by a high
  machine ceiling and material efficiency, is a question for when the slice opens.
- **Bulk movement** belongs to logistics (rail, ports; `docs/plan_logistics.md` §4, #1084).

---

## 9. What production is for (D4)

**A ladder that makes only gear stays small**, because a band needs only so many spears. The
upper rungs need things that are used up in quantity. Each demand must come from a system that
asks for it, never from a quota:

| Demand | Who asks | Status |
|---|---|---|
| **Gear and its wear** | kits, the bench's suggestions | built |
| **Build piles** | rungs already take a material pile; timber, brick and dressed stone join them | the pile is built |
| **Storage** | pots and sealed jars cut food loss, next to the granary | storage rungs are built; pots are not |
| **Clothing** | cold: a clothed people loses less to a cold biome | needs a climate hook |
| **Trade goods** | other peoples, through standing trade (#1082) | logistics L9 |
| **Comfort** | wellbeing, at town and city size | open |

**Recommendation:** build piles and storage first, because the systems that ask already exist.

---

## 10. Who does the work

- **Free hands** crew the bench today, and keep doing so at every rung.
- **Full-time crafters** (#866) are a city's trade: better at the work than whoever is spare. At
  a workshop their bonus and the workshop's multiply.
- **The AI** gets its crafting from the Craft specialist (#668). Each slice says what the
  specialist does with it.

---

## 11. Slices

| Slice | What | Depends on |
|---|---|---|
| **P1** (#1115) | in-between materials: leather, cordage, timber; made-material quality (D1); benches serve a craft line; the woodworking craft and carpenter's bench | #591 for counted outputs (#1109 decided) |
| **P2** (#1116) | the workshop rung: on a hex, a logistics holder, holding benches; bench count caps items worked at a bench; workshop bonus | #1110, #1079 (#1111 decided) |
| **P3** (#1117) | heat and fuel: the `heat` axis, heat benches, fuel per item; charcoal and the charcoal-burning craft first, pottery and metal once #326 lands | #1115, #1116 |
| **P4** (#1118) | power: the power branch, the animal gin and water wheel, machines as powered tools | #1116, #1113 |
| **P5** (#1119) | the factory rung | #1118, #1079 |
| **P6** (#1120) | industry: parts and machine tools | #1119, #1114 |
| **P7** (#1121) | what production is for: the first consumer demands | #1112 |

**Every slice also means:** the AI half (an `AI:` line, through the Craft specialist #668), saved
with the game and published in the snapshot, every new number a Workbench lever, and the player
manual updated where the player sees it.

## 12. Decisions still to make

| # | Question | Recommendation |
|---|---|---|
| **D1** (#1109) | How does a made material get its quality? | **Decided:** quality in is quality out, per axis, capped by the maker's ceiling (§3.2) |
| **D2** (#1110) | Does a workshop stay on its hex or travel with the band? | stays, and is a logistics holder (§4.1) |
| **D3** (#1111) | One workshop per craft, or one general workshop? | **Decided:** neither; a workshop holds benches, and its benches say what it makes (§4.1) |
| **D4** (#1112) | Which systems ask for made goods first? | build piles and storage (§9) |
| **D5** (#1113) | Is a machine a bench that draws power? | yes (§6) |
| **D6** (#1114) | Does industrial precision need a new term? | decide when P6 opens (§8) |

## 13. Coverage: every part of this design has an issue

Crafting is this system's early-game face, so the Crafting arc (#840) was merged into #1108 on 2026-12-21.

| Section | Issue(s) |
|---|---|
| §1 the rule, the rate | #1108 |
| §3 in-between materials | #1115, #1109, #591 |
| §4 the workshop | #1116, #1110, #1111, #1079 |
| §5 heat and fuel | #1117, #326 |
| §6 power | #1118, #1113 |
| §7 the factory | #1119 |
| §8 industry | #1120, #1114, #1084 |
| §9 what production is for | #1121, #1112, #1082 |
| §10 who does the work | #866, #668 |
| The Production overlay (replaced the crafting panel) and its later slices | #993, #1156, #1157, #1158 |
| Bench readouts and recipe choice (the old Crafting arc #840, merged here) | #838, #839, #584, #932, #841 |

## See also

- `docs/plan_crafting_and_materials.md`: materials, recipes, the bench and bench tools
- `.claude/rules/core_sim/crafting.md`: the bench as built
- `.claude/rules/core_sim/intensification.md`: the rung engine
- `docs/plan_logistics.md` §6.2: production on the network
- `.claude/rules/client/production-overlay.md`: the overlay as built
