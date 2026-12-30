---
paths:
  - "core_sim/src/{intensification,knowledge_ledger,knowledge_practice,ladder_ids}.rs"
  - "core_sim/src/data/intensification_ladder.json"
  - "core_sim/src/scenario/rungs.rs"
---

<!-- Extracted verbatim from lines 43-43;2063-2198 of core_sim/CLAUDE.md at blob dcc757587f8c9308590997ee600abc64a34e6712
     (the PRE-SPLIT original — read it with `git cat-file blob dcc757587f8c9308590997ee600abc64a34e6712`;
     core_sim/CLAUDE.md itself is now the hub, where the routing table lives).
     Regenerate with scripts/split_claude_md.sh -->

# The intensification ladder

## Config files

| File | Purpose |
|------|---------|
| `src/data/intensification_ladder.json` → `rungs[].directed_work` | `bool`, default `false`. **Directed work**: a finished build of this rung banks a quantum of leadership practice on the building band (`leadership.md`). `true` on the `cultivate`, `sow`, `tame` and `corral` rungs (every plant/animal intensification build; roads and extraction rungs stay `false`). A rung field rather than a test of the rung's identity |
| `src/data/intensification_ladder.json` -> `rungs[].build.max_builders` | `u32`, required on every rung with a `build`, validated `> 0`: how many hands can work the rung at once (shipped 2-4, see "Builds join the site's crew"). A playtest dial |
| `src/data/intensification_ladder.json` | **THE INTENSIFICATION LADDER** — one grammar for both food webs (`intensification.rs`, env override **`INTENSIFICATION_LADDER_PATH`**; design `docs/plan_intensification_ladder.md` §5). A `knowledge` block (**`learn_rate` 1.0 / `lesson_costs` (a map: 40 / 80 / 160 by position in the knowledge-screen row, and the two road lessons that price in tile-turns, `roadbuilding` 200 and `paving` 400) / `completion_threshold` 1.0 / `craft_lesson_per_item` 4.0 / `ritual_lesson_per_gathering` 4.0 (what one gathering pays toward the `ritual` lesson; see `belief.md`) / `storage_lesson_rot_turns` 1.0 / `storage_kept_age_turns` 2 / `storage_kept_weight` 0.25** — **A LESSON COSTS PRACTICE, AND PRACTICE IS NOT WORK**: `learn_rate` is what ONE TURN of practice at the food peak is worth, charged **once per source per turn** and scaled by the assignment's floor (`intensification::learn_multiplier`), and `lesson_costs[name]` is what that knowledge costs in those units, so `40` reads as *forty worked turns at the food peak*. **It must NOT scale with hands** — knowledge is faction-level and credited once per source per turn, so a per-worker rate would let a faction learn ten times faster by piling hands onto one patch; *you learn by watching the practice, not by counting the hands doing it*, which is why `knowledge_accrual` takes no `workers` where `build_accrual` does. **The ledger stays normalized and the cost is a divisor at the seam** (`LadderKnowledge::ledger_credit` — `DiscoveryProgressLedger` clamps to `1.0` and is shared with great discoveries, espionage and the start profiles, so `completion_threshold` stays the ledger bar and the wire's `IntensificationKnowledgeState` fields stay `0..1`). `1.0 / 20` reproduces the retired `progress_per_turn` of `0.05` exactly — the inversion ships **pacing-neutral**. The map is keyed by the **knowledge**, not by the rung that teaches it, because a knowledge can be taught by more than one rung and a **craft by none**; `craft_lesson_per_item` is the crafting arc's dial and a *sibling* rather than a reading, because the quantum differs (per **item completed at a bench**, on the same quantum as that bench tool's wear), so `lesson_costs[craft] / craft_lesson_per_item` is a craft's length in **items** (`40 / 4` → 10). It lives here rather than in `recipes.json` so every knowledge pace in the game is tuned in one file — the same reason the ladder's own moved here in slice 4 — and it **moved with the currency** from `lesson_per_crafted_item` `0.2` rather than being left as a fraction of a normalized threshold, which is exactly the drift the consolidation existed to prevent. See `.claude/rules/core_sim/crafting.md`; **moved here in slice 4 from the two identical per-web copies** in `labor_config`'s `forage.cultivation` and `fauna_config`'s `husbandry`, once the earn path became one rung-driven seam — the number paces *both* webs, so it belongs to the ladder, exactly like the build dials) plus a flat `rungs` list; each record is one rung of one branch (`plant` = forage patches, `animal` = herds): `id`/`branch`/`order`, `verb` (the **`Improvement`** — `cultivate`/`sow`/`tame`/`corral` — that fills this rung's per-source build meter — **`null` = no verb drives this rung today, and the engine skips it**), `unlock_knowledge`/`earns_knowledge` (knowledge ids the rung gates on / **teaches when practised** — `null` = ungated / teaches nothing; **both are LIVE**: `unlock_knowledge` is what every gate resolves through, and `earns_knowledge` drives `RungDef::knowledge_accrual`, the one earn seam), `requires_rung` (the rung directly below on the ladder — the ladder is strictly sequential; **a claim about the ladder's SHAPE, not a per-source precondition** — no code reads it as one, and the per-source rule differs per branch: `corral` demands a herd you already tamed, `sow` demands a gathering site and fresh water — it used to demand no prior patch at all, which #464 reversed), `ceiling_required` (the per-species `husbandry_ceiling` gate, animal branch only), **`site_requirement`** (`{ requires_gathering_site, min_forage_capacity, requires_fresh_water }` — **what the LAND must be** for the rung to be placed on a tile; the plant twin of `ceiling_required`, keyed on the ground instead of the species. `null` = the rung asks nothing of the site, i.e. **every ANIMAL rung** — a herd carries its own site with it. **All three PLANT rungs state one** (issue #464): rungs 1–3 each `requires_gathering_site`, and rung 3 adds `requires_fresh_water` on top. `min_forage_capacity` is **0 on every shipped rung** — it carried rung 3's scarcity at 195 until the gathering-site rule took that job, and stacking both demanded a curated site that also landed on one of three biomes; it is a live dial because the Farm's Worked Land relaxation uses it (80). **Worked Land is not a fourth rung**: the Farm (`plant:farm`) carries **`site_relaxations`** (`[{ knowledge, site_requirement }]`; the last relaxation whose lesson the faction holds replaces the rung's own rule) and `worked_land` drops `requires_gathering_site` and asks `min_forage_capacity` 80 plus fresh water — see "Site relaxations" below), `build` (**`work_cost`**/**`grace_turns`**/**`materials`** — **THE SIZE OF THE JOB IN WORK UNITS** (one unit = one worker-turn at the food peak with no gear; turns are the *output*, see "An improvement costs WORK, not turns") and the **un-worked-build neglect grace**, which **no shipped rung declares** any more: every one of them counts turns of upkeep SHORTFALL instead, so its grace lives in `upkeep.grace_turns` and a second number here would be a dial nothing reads. **`decay_fraction_per_turn`, `crew_needed` and `yield_fraction_while_building` are all RETIRED** — shortfall *is* the decay (`docs/plan_standing_upkeep.md` §2.4), and see "ONE allocation per source: the take row, and a crew per declared build" below; `null` on a rung with nothing to build. **`materials` IS THE SECOND TERM OF BOTH BLOCKS** — a `BTreeMap` of material id to amount, **absent ⇒ empty** with no `null` spelling and no parked `0.0`: the build's is the **pile** raising the rung swallows, drawn in proportion to the work banked; the upkeep's is the **rate** holding it swallows per turn, scaled by the same `scaled_by` the work term reads. **Only `animal:pen` declares either** — `hurdles` `6.0` on the pile and `0.05` per keeper-load on the rate, opening values chosen for shape rather than balance — so every plant reading is byte-identical. See "THE MATERIAL HALF"), **`partial_credit`** (`continuous` | `on_completion` — **whether the rung is worth anything before it is finished**; a bounded coded primitive on the `behavior` idiom, **absent ⇒ `continuous`**, which is why the field is an `Option` in `RungDef`: `validate` rejects the key on a rung with no `build`, and stating the default explicitly is as meaningless there as stating the exception. **`animal:pen` is the one shipped `on_completion` rung** — a half-built fence is not a fence, so until it is up the animals are on the open range at the open-range escape rate, and there is no fraction of a pen to pay or charge for. **It is a RUNG property, and no code may ask "is this the pen rung"**: `RungStanding` honours it once, at the seam that resolves a position, so nothing downstream ever tests it), **`upkeep`** (**`work_per_turn`**/**`scaled_by`**/**`meter_decay`**/**`grace_turns`**/**`materials`** — **WHAT IT COSTS TO HOLD THE RUNG, PER TURN, FOREVER** (`docs/plan_standing_upkeep.md` §2): the *rate* half of the ladder beside `build`'s *pile*, in the **same work units**, so *"what does it cost to hold this"* has one answer in one unit whichever rung is asked. `scaled_by` is a bounded coded primitive — the `behavior` idiom — and **every shipped rung declares `source_load`**: × the source's own load reading, in whatever unit the rung quotes its rate in. The animal rungs quote per **keeper-load** (`head count / animals_per_herder`), which is what lets one rate say *a shepherd minds 300 sheep and a cowherd 80 cattle*; the plant rungs quote per **tender-load** (`tile forage capacity / capacity_per_tender`, `labor_config.json` → `forage.cultivation`), which is what lets one rate say *a tender minds this much standing crop*. Both are deliberately NOT per-**head** / per-**patch** rates: a per-head rate invents a 45-herder steppe megaherd out of the unit alone, and a per-patch rate charges a thin steppe stand what a river delta costs. **The plant load reads the TILE's K and never `ForagePatch::carrying_capacity`** — see `cultivation.md` → "THE UPKEEP SCALE READS THE **TILE's** K". **`flat` is DELETED** with the plant rungs' move onto the load: it stated the rate as declared, on the grounds that a patch is one tile, and one tile is exactly what the load measures now; with nothing declaring it, it was an unexercised path the monotonicity check skips by design; `grace_turns` is consecutive turns of **shortfall** forgiven before the decay starts, and it is the rung's own number rather than a reading of `build.grace_turns` because a rung may be forgiving about an unworked build and strict about an unpaid bill. **`meter_decay` (`per_turn`) IS THE THIRD DIAL, and it is what decoupled the rot from the demand**: `per_turn` is what a WHOLLY unmaintained rung loses off its meter each turn (the loss is proportional — `(shortfall / demand) × per_turn` — so half the hands means half the rot). Before the split the shortfall *was* the decay, so raising a demand made the improvement rot faster in exact proportion. **`retain_fraction` was a fourth dial and is DELETED** — it was a stamped bar below the rung's own cost at which the rung was revoked, patching the cliff a `progress >= cost` predicate made of the first bleed; the one-position ladder removes that cliff instead, because the payout interpolates (see "`retain_fraction` AND THE RETENTION BAR ARE DELETED"). **`meter_decay` is NULL on both animal rungs** — an under-kept flock sheds animals at `fauna_config`'s own escape fractions, which are already the rate, and a second one here would be two numbers for one mechanic. **ALL FOUR BUILT RUNGS DECLARE AN `upkeep`.** The plant RATES are whole numbers (`2` and `4`) **per tender-load**, and `capacity_per_tender` is the reference tile's own K (`AlluvialPlain`, 195), so the move onto the scale is provably pacing-neutral *there* and nowhere else — which is the point. **They are no longer demands a player can staff on the nose**: the same rung on `PrairieSteppe` (K 70) owes `0.718` / `1.436` and on `RiverDelta` (K 210) owes `2.154` / `4.308`, so *"two hands hold a tended patch"* is true of one biome rather than of the ladder; their ROT RATES are the pacing-neutral inversion of the retired `decay_fraction_per_turn` (`0.01 × 50` and `0.01 × 90`), so the retune is provably neutral on the decay axis; the animal rates invert the retired `herders_needed` head count (`1.0` per keeper-load, so `ceil(demand)` is the count every species always asked for); and every `upkeep.grace_turns` is that rung's own former `build.grace_turns` moved across unchanged), and `behavior` (**one** bounded coded primitive: `movement` ∈ `fixed|roam|drift_to_owner|pursue` — **read by `fauna::advance_herds`**; `pursue` (Predators Phase 2) is currently **diet-resolved** for a wild carnivore in `fauna::movement_primitive`, not assigned by a rung record, because the husbandry rungs are diet-orthogonal. **`feeding` and `harvest` are DELETED** — parsed and validated for slices with no consumer, and read by a designer as the seam that would carry a fix; see "Behavior primitives"). **Shipped rungs** (`build` quoted as `work_cost`/`grace`, `upkeep` as `work_per_turn`/`scaled_by`/`grace`): plant `wild`(1, earns `cultivation`)/`tended`(2, verb `cultivate`, gate `cultivation`, **earns `seed_selection`**, build `50`/**`null`**, **upkeep `2.0`/`source_load`/rot `0.5`/grace `2`** — a completed tended patch is lost on the first bleeding turn past its grace, having paid nearly a whole tended patch all the way down)/**`farm`(3, formerly `field`; verb `sow`, gate `seed_selection`, **earns `worked_land`**, `site_relaxations` `worked_land`, build `90`/**`null`**, **upkeep `0.85`/`source_load`/rot `0.9`/grace `1`** — likewise, and the Farm is consumed before the ground beneath it moves at all, `fixed`, site `{ requires_gathering_site true, min_forage_capacity 0, requires_fresh_water true }` → **174 of 4160 tiles clear the water rule** on the standard map, of which the **130–134 curated gathering markers** are what a band can actually reach — see "Placed, not conjured" in `cultivation.md`, and note the **49** this row carried until #466 came from a partial-chain test harness)**; animal `wild`(1, earns `herding`, `roam`)/`pastoral`(2, verb `tame`, gate `herding`, ceiling `pastoral`, **earns `penning`**, build `50`/**`null`**, **upkeep `1.0`/`source_load`/`2`**, **`drift_to_owner`**)/`pen`(3, verb `corral`, gate **`penning`** (slice 4's §4.3 reshuffle — was `herding`), ceiling `pen`, **earns nothing** (`earns_knowledge: null`; the Ranch size tier teaches `selective_breeding`), build `75`/**`null`**, **upkeep `1.0`/`source_load`/`6`** — the same rate as pastoral, because a penned animal is not less work to mind, and a LONGER grace, which is what the fence buys (the turns-side statement of `pen_escape_fraction < pastoral_escape_fraction`), `fixed`, **`size_tiers`** `[ranch: min_rings 2, keeper_ratio_gain 1.5, earns selective_breeding]` (a derived size tier of the Pen read off the extended fence, not a rung; the gain divides the keeping's WORK term only) and **`knowledge_gains`** `[selective_breeding: regrowth_gain 1.25]` (multiplies the managed regrowth rate of every penned herd of the knowing people) — see "Size tiers and knowledge gains" below). **The two webs' graces are not monotone in the same direction, and that is why the dial is per-rung**: on plants the NEWEST rung is the most fragile (a standing crop wants hands every turn; the cleared ground under it keeps its clearing longer), on animals the HIGHEST is the most forgiving (the fence does the holding). All four are playtest anchors. **The file describes what the sim does TODAY, deliberately** — later slices change behaviour by *editing it*. **Validated** — `LadderConfig::validate()` runs inside `from_json_str` (every load path, the `fauna_config.rs` convention): unique `(branch, id)` and `(branch, order)`, exactly one order-1 rung per branch, `requires_rung` resolving to a real same-branch rung at `order - 1` (and `null` iff `order == 1`), `verb` parsing to a real `Improvement`, `unlock_knowledge`/`earns_knowledge` resolving to a known discovery id, `0 < work_cost` finite, **`grace_turns < work_cost / reference_output` when present** — and the identical bound on **`upkeep.grace_turns`**, since either trigger's grace outlasting its own build makes the penalty evaporate — where `reference_output = SOLE_BUILDER × PER_WORKER_OUTPUT` (a grace that outlasts its own build makes walking away free for the whole span it took to build — a penalty evaporating silently, the time-axis twin of the site rule that requires nothing; one builder is the LONGEST the build can take and therefore the loosest the bound can be, which is the safe direction for a guard, and it replaced a `crew_needed` divisor when the rung stopped declaring a crew), **`upkeep.work_per_turn > 0`** finite **when the block is present** (a parked `0` is rejected because it means *"no upkeep"* while reading like a live dial; say `upkeep: null` — the same rule the retired `decay_fraction_per_turn` followed), **`upkeep.meter_decay.per_turn > 0`** finite when that block is present (a rate of `0` says *"this never rots"*, which the config already says by declaring no `meter_decay` at all), and **`upkeep.scaled_by` parsing to a real variant** (the `behavior` idiom: an unknown token fails the *parse* rather than resolving to a default nobody chose), **`upkeep.work_per_turn >=` the rung below's on the same branch** (the demand is interpolated over a source's standing, so a rung declaring *less* than the one under it gives a **negative derived delta** — a half-raised rung cheaper to hold than the finished rung beneath it. **Only adjacent rungs sharing a `scaled_by` are compared**, because two scales are two units and the bare numbers would not be comparable; with `source_load` the only variant, **every adjacent pair is now checked** — plant `2.0 → 4.0` and animal `1.0 → 1.0` both hold. The rule stays stated rather than simplified away, because it is what makes adding the route branch's scale safe), **`partial_credit` only on a rung with a `build`** (a rung that is never raised has no part-filled meter for the dial to describe — the presence of the key is what is rejected, `continuous` included), a `site_requirement`'s `min_forage_capacity` finite & `>= 0` **and the requirement actually requiring something** (a floor of `0` with `requires_fresh_water: false` **and `requires_gathering_site: false`** admits every tile — a placement rule that places no rule, which is how a rung's scarcity evaporates silently; say `null` instead), **`knowledge.learn_rate > 0`** finite (else nothing is ever learned and the ladder silently freezes at rung 1), **every `lesson_cost > 0`** finite (a free lesson is known before it is learned, so every gate it holds is open on turn 1), **every knowledge the sim can teach PRICED** — each rung's `earns_knowledge`, every craft (`crafting::CRAFTS_WITH_A_DISCOVERY`) and the rot-taught `storage` (`spoilage::STORAGE_KNOWLEDGE`); a missing entry is a load failure rather than a silent default, because a defaulted pace is a number nobody chose — **`craft_lesson_per_item > 0`** finite, **`storage_lesson_rot_turns > 0`** finite (at `0` any rot at all pays a full turn of practice), **`storage_kept_age_turns >= 1`** and **`0 < storage_kept_weight <= 1`** finite (kept food never teaches faster than rot), and **`0 < knowledge.completion_threshold <= 1`** (at `0` every gate opens on turn 1; above `1` no gate can ever open, since the ledger clamps accrual to `1.0`) — all **stated once, for both webs**, having moved from each web's own config — and **every kind-level trait the engine pays by present (`managed` / `sown` on the patch branch; `managed` / `domesticated` / `enclosed` on the herd branch; `managed` on the road branch)** (so a broken override cannot silently no-op a shipped rung); a broken invariant is logged at **error** level (`intensification_ladder.invalid_rejected`) and the builtin is used. See "The Intensification Ladder" |
| `src/data/intensification_ladder.json` -> Workbench kind | Kind `intensification_ladder` (proto `CONFIG_OVERRIDE_KIND_INTENSIFICATION_LADDER = 15`, env `INTENSIFICATION_LADDER_PATH`) stages `knowledge.messengers_lesson_per_turn` (**0.25**), `knowledge.messengers_lesson_per_tile` (**0.5**) and `knowledge.lesson_costs.messengers` (**80**) for the next New Game. The validate runs `LadderConfig::from_json_str` and then checks the trail rung's `holds_link_to_tiles` against the supply network's current effective `reach_tiles_with_messengers` (`config-loading.md`). `tests/ladder_override_takes_effect.rs` |
## The Intensification Ladder

**One grammar for both food webs** (`intensification.rs`, config `src/data/intensification_ladder.json`;
authoritative design: `docs/plan_intensification_ladder.md`). Plants and animals climb the *same*
three-rung ladder — rung 1 you take what's there, rung 2 you manage the wild source in place, rung 3 you
control its reproduction — and every rung-transition is the same **Cultivate-shaped verb**: pick it → the
source pays a **reduced** yield while the crew prepares rather than harvests → a **per-source build
meter** climbs → it decays if you walk away → at the job's declared cost the source steps up a rung.

### An improvement costs WORK, not turns

**A rung declares a fixed [`RungBuild::work_cost`] in WORK UNITS; a crew produces work units per
turn; TURNS ARE THE OUTPUT** (`docs/plan_unit_costed_work.md`).

```text
work_this_turn = workers × PER_WORKER_OUTPUT × learn_multiplier(floor)
progress      += work_this_turn                       // absolute units on the source's own meter
cost           = rung.work_cost × source_cost_multiplier          // the RAW job — what is stamped
t              = Σ over the crew (EquipmentStat::BuildWork)       // what the TOOLS take off it
effective_cost = cost − t
complete when  progress >= effective_cost             // …and the meter is then set to `cost`
```

**One unit is one worker-turn at the food peak with no gear** (`intensification::PER_WORKER_OUTPUT`
= 1.0), so `work_cost: 50` reads itself and needs no second dial to interpret. It is deliberately
**not** a config lever: a tunable worker output would be a second authority over the same pacing, and
the cost side is the one this arc exists to expose. Worker output is written as a **sum of terms**
with exactly one term today — knowledge does **not** feed throughput, it reaches it through the tools
it unlocks — so a future buff mechanic has somewhere to land.

**What the normalized `0..1` meter made unreachable**, and this is why it was inverted rather than
retuned: every improvement on both webs was literally the same 25-turn job (all four rungs declared
`progress_per_turn: 0.04` against a `RUNG_COMPLETE` of `1.0`), a rung up the ladder could only be a
*bigger* job by declaring the crew *worse at it*, a tool could only be a multiplier and a multiplier
cannot be scale-sensitive, and gear cost was size-blind because every build totalled `1.0`.

- **`RUNG_COMPLETE` is RETIRED. Each rung has its own completion value**, and — because
  `is_cultivated()` / `is_field()` / `is_domesticated()` have ~a hundred call sites all over both
  webs and cannot each take a config — **every meter carries a stored companion cost**:
  `ForagePatch::cultivation_cost` / `field_cost`, `Herd::domestication_cost` / `corral_cost` /
  `pen_extend_cost`. The accrual seam **stamps** the live resolved cost while the meter is incomplete
  and **never re-stamps once complete**, so a later config retune that raises a price cannot silently
  *un*-cultivate ground the player already paid for; decay floors the meter at `RUNG_UNSTARTED` and
  resets the companion with it. Every predicate is `cost > RUNG_UNSTARTED && progress >= cost` — the
  positive-cost half is load-bearing, since `0 >= 0` would read every wild source on the map as
  finished. The costs ride the checkpoint for free (`SimState` clones the whole
  `ForageRegistry`/`HerdRegistry`).
- **THERE IS NO CREW CAP.** `crew_scale` (`min(workers / crew_needed, 1)`) and `FULL_CREW_SCALE` are
  **deleted**: fifty workers finish a Cultivate in a turn, and that is allowed. The constraint is
  opportunity cost across systems, not a rule forbidding a play style — today only food pushes back;
  crafting throughput, defence and trade arrive as those systems land. **`crew_needed` itself is gone
  too**: the player states a build's crew outright (`docs/plan_standing_upkeep.md` §2.2), so there is
  no rung-level staffing left to floor a blended head count with — see "Three allocations per
  source".
- **The ANIMAL web's turn counts MOVED, and that is the point.** Both animal rungs were once
  crew-**BLIND** — a `Tame` took 25 turns whether two hands or twenty worked the herd. Every build is
  crew-scaled now, and the crew is **the player's own number** on the verb rather than a reading of
  the herd's keepers, so animal pacing is a staffing decision like the plant web's. The wild→pen
  climb is **knowledge-paced**: the two lessons (40 and 80 turns) dominate the two build legs.
- **The plant web is PACING-NEUTRAL at the reference crew**, which is this slice's own proof:
  `50 / crew 2 = 25` turns for a Cultivate and `90 / crew 3 = 30` for a Sow, so the Sow is the longer build. The
  animal costs (50, 75) are a **reference-crew choice** — 2 keepers and 3 — rather than a derivation,
  because those rungs had no crew to multiply by.
- **THE GEAR LANDS ON THE JOB, NOT ON THE CREW** (`docs/plan_unit_costed_work.md` §6). A tool takes
  a fixed number of work units off the *cost*; it does **not** multiply the accrual. A multiplier
  cancels the cost (`turns_geared / turns_bare = w / (w + h)` for any job), so it would save the same
  *percentage* of turns on a garden and on a farm alike — the shape the arc exists to escape.
  Subtracted, the job's own size decides, and **the tool never names an improvement**. See
  `equipment.md` → "The build axis".
  - **The STAMPED companion cost stays the RAW job**, un-tooled and stable, because that is what the
    four completion predicates compare against — a bar that moved with the crew's kit would
    *un*-complete a rung when a tool wore out. The offset applies at the **completion comparison
    only**, and `forage::banked_or_paid_off` then sets the meter to the raw cost: the jump is the
    units the tool pre-paid, which keeps the published fraction at exactly `1.0` and makes the gear's
    wear charge (billed off the meter's own delta) come to the whole job.
  - **`build_turns_remaining` reads the EFFECTIVE bar**, or the estimate lies to a geared crew;
    **the upkeep reads neither.** Better tools make a build arrive sooner; they do not make an
    unkept one forget more slowly, because what it forgets is what its keepers did not supply.
- **On the wire the meter is still a `0..1` fraction.** `intensification::build_fraction` divides at
  **capture**, against the source's *own stamped* cost, so `rungQuotes[plant:tended].progress` / `rungQuotes[plant:farm].progress` /
  `rungQuotes[animal:pen].progress` / `domestication` and `rungQuotes[plant:tended].reached` / `rungQuotes[plant:farm].reached` / `corralled` are unchanged in
  type, meaning and range and every shipped readout keeps working. See "The build on the wire".

**The ladder is DATA over a bounded set of coded primitives.** A rung is a [`RungDef`] record, the ladder
is a list, and adding a rung that recombines existing primitives is a one-record edit. See the
`intensification_ladder.json` row in Configuration Files for the record shape and the shipped rungs.

### An assignment has TWO axes: a floor and an improvement

**The rung-transition verbs are not a fifth, sixth, seventh and eighth harvest policy** (issue #442,
`docs/plan_investment_rung_toggle.md`). A labor assignment carries two independent facts, and they
live in two slots:

| Axis | Question | Type | Values | Where |
|---|---|---|---|---|
| **Pressure** | how hard do I pull? | one continuous `f32` | the **escapement floor**, a fraction of `K` in `0.0..=1.0` | `LaborTarget::{Forage,Hunt}.floor` |
| **Improvement** | what am I building? | optional, at most one | plant `Cultivate` → `Sow`; animal `Tame` → `Corral` | `LaborAssignment.improvement` |

- **The floor is never written by the sim.** Completion clears `improvement`; the floor stays exactly
  as the player set it (see "Completion CLEARS the improvement" below).
- **A deep floor beside a running build is LEGAL**, and it is not gated. It is *priced*.
  > **THE PRICE IS THE BUILD'S OWN SPEED** (`docs/plan_harvest_floor.md` §3, slice 3). Both the build
  > accrual and the knowledge accrual are multiplied by
  > **`intensification::learn_multiplier(floor) = floor / MSY_BIOMASS_FRACTION`** — normalised so the
  > food peak is ×1.0, which is why nothing needed retuning at the floor a fresh assignment carries.
  > A crew pulling hard on the source it is improving builds *slowly*, in proportion; a crew stripping
  > it builds nothing at all.
  >
  > **This closes the balance question this callout used to leave OPEN**, and the two halves of the
  > fix are separate. The old justification was that the ecology would discipline a harsh builder —
  > the meter accrued only while the source was `Thriving`, and the dip rode the harsher stance's
  > larger ceiling — and `core_sim/src/forage/stance_probe.rs` (`#[ignore]`d; run with
  > `cargo test -p core_sim --lib stance_probe -- --ignored --nocapture --test-threads=1`) measured it
  > failing. Dipped ×0.25, **every plant floor stayed Thriving for the whole build and all four
  > completed in exactly 25 turns**, with the harshest paying **3.8× the food** for it; on animals the
  > stall was real only for a fast breeder primed to `K/2` and did not generalise from a full herd;
  > and rung 3 had no health gate at all, so every floor finished on schedule on both webs.
  >
  > **Two things changed, and neither is a retune.** (1) The `Thriving` gate is **deleted** on both
  > webs and replaced by the rate above — a slope where there was a cliff, with no lapse state left to
  > hold progress across. (2) **The dip moved off the ceiling and onto crew throughput** (§3.1), and
  > has since **retired entirely** — see "ONE allocation per source: the take row, and a crew
  > per declared build". **The build is staffed in its own right, with its own builders**, so a deep draw
  > cannot build with a crew it is not paying for: §0.3's defect cannot recur for the stronger reason
  > that there is no shared crew at all.
  >
  > **(3) And the FLOOR then came off the build rate.** The rate above described people pulling on the
  > source; a build crew is not pulling, and a build crew on a source nobody is harvesting has no
  > floor to read. `learn_multiplier` is a knowledge term now, and the two tests that pinned the
  > build's floor sensitivity
  > (`fauna_husbandry::a_low_floor_tame_takes_materially_longer_than_a_food_peak_one` and its plant
  > twin) retired with it. Pacing at the default floor is unchanged, which
  > `taking_the_floor_off_the_build_rate_is_pacing_neutral_at_the_food_peak` proves.
  >
  > **Rung 3's "missing" health gate is now correct by uniformity** — no rung has one; every rung has
  > a rate.
- **Kind-exclusivity is exhaustive, not a complement.** the forage / hunt validators
  `valid_for_hunt` are two exhaustive matches, so a new verb fails to compile until someone states its
  web; the retired `valid_for_*` stance predicates were hand-written `!matches!` complements that would
  have defaulted a new verb to legal on **both**.
- **The stance-set predicates `EXTRACTIVE` / `is_investment()` are deleted.** A set-membership predicate over one
  enum is unnecessary once the sets are different types. Its doc recorded two hand-written lists that
  had rotted (a raid launch gate that silently accepted `tame`, and a `matches!` that was missing it
  too); **the guarantee is now type-level** — no `ExpeditionMission` variant can *name* a build verb.
- **Commands.** `assign_labor … [floor] <workers>` sets the FLOOR — a `0.0..=1.0` fraction of `K`, not
  a stance word (the four are refused at parse with `CommandParseError::RetiredStanceToken`) — and
  **never touches the improvement** — which is what makes a *paused* build re-staffable (`validate_labor_policy` no longer
  sees the verb, so the `Cultivate` start gate is not re-asserted). The improvement is set by its own
  verb: `cultivate` / `sow` / `tame` / `corral`, all four routing through
  `queue_build_on_working_bands` + `validate_improvement`. **None of them names a crew** — see
  "Builds join the site's crew" below.

> #### THE BUILD VERB IS **DERIVED FROM THE METER**, and the stored one is only a declaration
>
> `forage::patch_build_verb` / `fauna::herd_build_verb` are the one seam
> (`docs/plan_standing_upkeep.md` §2.4). Per **meter**, not per source:
>
> | meter | state | who declares |
> |---|---|---|
> | **zero** | nothing banked | **the player**, by declaring a build — a wild patch could climb to tended *or* be sown, and the sim cannot guess |
> | **between zero and its cost** | building that rung, **implied** | nobody — the progress banked on it *is* the answer |
> | **at its cost** | nothing left to raise | nobody — the declaration ends |
>
> **Newest meter first**, exactly as `patch_unwinding_rung` resolves: a Field with any progress on it
> governs the tended ground beneath, so a `Cultivate` declared on a Field is **dead** rather than
> stalled, and a slipping Field can never re-imply a Cultivate.
>
> `RungDef::build_accrual` banks nothing unless the rung's verb is in flight, and completion ends the
> declaration — so a completed rung that erodes back below its cost has nothing declared until the
> sim declares the repair (below); the derivation is what names **which** job the repair is.
>
> ⛔ **A SLIPPED RUNG IS DECLARED AGAIN BY THE SIM** (`docs/plan_standing_upkeep.md` §2.4). Deriving
> the verb says *what* the repair is; `repair::declare_repairs` declares it, and it is a build like any
> other. A finished rung that falls below its top (`peak_rung` names the highest rung ever completed, raised on completion and
> lowered by a loss) is declared as a climb back by `repair::declare_repairs`, every turn while it
> stays slipped, and staffing treats the entry as any declared build: the same site priority, the same
> one-builder step, the rung's `max_builders`, tools, materials, blocked reasons and countdown. The
> declaration carries a mark, `LaborAllocation::repairs`, that changes only how the build is drawn
> (`isRepair` on the six source rows, viewer-scoped like `isQueued`) and denies a repair the
> directed-work leader credit a player's build earns. A player's own order on the source clears the
> mark. `unqueue` stops the repair and holds it (`repairs_stopped`) until the rung is finished and slips
> again. A rung that was never finished (no `peak_rung`) is never adopted, a store whose owner left is
> repaired by nobody, and a repair may ask a bench or a neighbour for inputs like any build. The
> repair ends on its own: the slipped rung's `standing.held` has dropped and `raising` names it, so the
> climb to the peak rung brings it back, and completion retires the declaration.
> A repair is declared only on a turn the site's keeping was met in full (the decay pass's own
> `keeping_is_short` verdict, work and materials alike); while the keeping is short none is declared and
> a standing one is withdrawn, so upkeep stays the price of holding and an unkept rung rots as it would
> without the pass
> (`forage_cultivation::an_unkept_rung_is_lost_on_the_same_turn_with_or_without_the_repair_rule`).
> `forage_cultivation::a_rung_completes_erodes_and_is_repaired_by_the_sim_with_no_order` and
> `an_unqueued_repair_stays_stopped_until_the_rung_is_finished_and_slips_again` pin it.
>
> There is no `abandon_improvement` (proto field 46 is reserved, never reused): a command that
> cleared a *derived* value would either do nothing or fight the derivation, and the commitment is
> the **hands**, not the verb.
>
> > #### THE UNDO IS `unqueue`, AND `abandon` PUTS THE WHOLE SOURCE DOWN
> >
> > A declaration carries no crew, so withdrawing it is an ordinary edit:
> > `unqueue <faction> <x> <y>` / `unqueue <faction> <herd_id>` stops that build — it drops the
> > declaration and leaves the row, its take crew, its kit and the meter exactly as they are.
> > `abandon`, on the same source grammar, is the heavier one — it drops the band's whole **holding**,
> > row and declaration together, and leaves the meter to rot back down at the rung's own rate.
> > Neither destroys anything on the spot, which is why neither asks for a confirmation.
>
> A stale declaration on a finished meter derives to `None` on its own; no separate "nothing left to
> build" test clears it.

- **On the wire:** `LaborAssignment.improvement:string` (`""` = a pure harvest) beside the
  now-retired `policy`; the per-source ceiling lists have since gone entirely (a continuous floor
  cannot be enumerated), and so have the two build fractions that replaced them — a building crew
  takes nothing, so there is no factor left to publish. See "The standing upkeep on the wire" for
  what rides those tables now.

### The build engine — THE seam both tracks call

`RungDef::build_accrual(improvement, eligible, workers)` / `build_cost(cost_multiplier)`, plus
`LadderConfig::effective_build_cost(cost, gear_work)`, are the **single** source of a rung's build
math, and `upkeep_demand` / `upkeep_decay` / `upkeep_grace_turns` of its standing cost. Both food webs
call them instead of reaching for their own bespoke accrue/cost/decay levers, so the two ladders
**cannot drift apart numerically** — that is the whole reason the dials moved out of
`labor_config`/`fauna_config` and into the ladder. (`build_decay` is **retired** with the
`decay_fraction_per_turn` it read: shortfall is the decay.)

- **`build_accrual`** returns **the WORK UNITS A BUILD'S BUILDERS PRODUCE this turn** —
  `builders × (PER_WORKER_OUTPUT + gear per worker)`, the crew staffing dealt that build and no floor
  term — **only** when
  `improvement` **is** the rung's own `verb` *and* the caller's rung-specific gates hold (`eligible` —
  knows the unlock knowledge, **the crew took something**, species ceiling allows, faction owns it);
  otherwise `0`. **A rung with `verb: null` is never driven** — which is what keeps the two `wild`
  rungs (nothing to build) out of the engine.
- **`build_cost` — the completion target**, `work_cost × cost_multiplier`, `None` for a rung with
  nothing to build. The caller stamps it onto the source's companion cost field and completes the
  rung when the meter reaches it.
- **`build_turns_remaining(cost, done, work_this_turn)`** is the one place `ceil((cost − done) /
  work)` lives, so the wire's `buildTurnsRemaining` cannot drift from the meter it describes. `None`
  means **no estimate**, and only a **stall** earns it — a crew producing nothing has no finite
  answer, and a huge number would read as a promise.
  > **A cost the meter is already at or past is `1`, not `None`** (`BUILD_FINISHES_IN_ONE_TURN`) —
  > the work is already banked, so one more turn finishes it. **Answering `-1` there would break the
  > arc's headline claim**, and it is pinned at the seam and on the exported snapshot
  > (`build_turns_closed_form.rs`), in both the projection and the live stamp.
  >
  > **The OTHER state that used to reach this branch is gone with the subtraction**: a crew whose gear
  > "paid the job off outright" drove the bar below zero and completed on turn one having banked
  > almost nothing. A job is only finished by work someone did now, so the sole route to one turn is
  > out-producing what remains.
- **`LadderConfig::projected_build_turns` — the same question asked of a rung nobody has started.**
  It assembles exactly the four calls the in-flight stamp makes (`build_cost` →
  `build_work_from_gear` → `effective_build_cost` → `build_accrual`, then `build_turns_remaining`)
  against a stated `banked` and the caller's composed `eligible`, so a quote for an unstarted job
  cannot be arithmetic the running build would disagree with. It is what makes `buildTurnsRemaining`
  a **projection** rather than a `-1` — see "The build on the wire".
> #### ⛔ RETIRED — `effective_build_cost`, and with it the idea that a tool shrinks a job
>
> **A KIT RAISES WHAT A WORKER DELIVERS PER TURN. A JOB'S WORK REQUIREMENT NEVER CHANGES.** A 50-work
> Cultivate costs 50 work with hoes, without hoes, and with any tool that ever ships; gear decides how
> fast the pile is worked off and never how big it is (`docs/plan_standing_upkeep.md` §4.8).
>
> The retired form was `effective_build_cost(cost, gear_work) = cost − workers × gear`, with nothing
> under it. **Two things were wrong with it, and neither is the degenerate case** — that a large enough
> gear value finishes a job outright is a CONFIG problem and never an argument about the model:
>
> - **It granted the kit's help as a LUMP, once, against the target** — however long the job ran. A
>   tool is used every turn it is held, so its help belongs on the rate.
> - **It has nothing to subtract from on an UPKEEP**, which is a rate rather than a pile. So gear could
>   only ever touch builds, and making a hoe matter to *keeping* a Field would have needed a second,
>   unrelated mechanism beside it.
>
> **One supply expression now feeds both accounts** — `pool_work_supply(workers, gear_per_worker)` =
> `workers × (PER_WORKER_OUTPUT + gear)`. A build divides its pile by it to get turns; an upkeep
> compares its demand against it to see whether it is covered. What that gives up is scale-sensitivity:
> a multiple saves the same *percentage* of turns on a garden and a farm alike, where a subtraction
> nearly freed a small job and barely dented a large one. That is accepted.
>
> **THE CONSTANT WAS A UNIT CONVERSION AND AN EXACT ROUND TRIP, NOT A TUNING CHOICE.** `build_work`
> shipped at `8.5` meaning *units off the job, per worker* — and that 8.5 was itself minted from a
> still earlier `build_rate` **×1.5** multiplier on the crew's output. This model is a per-worker
> output term again, so inverting the mint needs no reference crew and no reference job:
> `PER_WORKER_OUTPUT + build_work = 1.5` → **`build_work = 0.5`**. **Hoes are +0.5 build work per
> worker per turn; hurdles are +0.5** — the same tools they always were, and an equipped worker is
> 1.5× a bare one. Carrying 8.5 across unchanged would have meant a worker delivering **nine and a
> half times** a bare one, which is why the old number is meaningless in the new units. Every number
> here is provisional until the arc's tuning spread (§4.14).
>
> **A NUMBER TRAVELS WITH THE ITEM THAT OWNS IT.** Write "hoes are +0.5 build work per worker per
> turn", never "`build_work` is 0.5" — the bare value names no owner and no per-what, and that
> ambiguity has already cost one detour.

- **`gear_work_supply` — what the CREW BROUGHT, as a RATE** (issue #515, `equipment.md` → "The build
  axis"). It sums `EquipmentConfig::build_work_per_worker` over the crew through the coverage seam and
  is a **readout** of what the pool's kits add per turn. `intensification::NO_BUILD_GEAR` (**`0.0`**)
  for a crew carrying nothing that helps.
  **THE GEAR TERM IS QUOTED AT THE BUILD'S OWN CREW**, and so is the coverage behind it
  (`docs/plan_standing_upkeep.md` §2.2). `build_work_per_worker` is a **rate per worker**, so the
  count it multiplies has to be the workers actually doing the job — which means
  `systems::labor` resolves a **second `KitCoverage`** over the builders, beside the take crew's.
  Every other tier that coverage answers (the animal carry, the gather carry) is a
  *take* rate and is rightly averaged over the take crew; this one is a **sum off the job**, so the
  average and the count must be over the same people or the product is neither. Averaged over six
  gatherers and multiplied by two builders, one set of hurdles takes a third of what those two
  builders are carrying — and since `effective_build_cost` is unfloored, the mirror-image error (a
  band-wide count on a one-hand build) lets a lone builder beside a large party pay a whole rung off
  outright. `the_gear_offset_scales_with_the_build_crew_and_ignores_the_take_crew` pins all three
  readings: it scales with the builders, it saturates at the units held, and it does **not** move
  when only the gathering crew does.
  **A kit may not shrink a job at all** — how much faster it is worked off is the tools' own dial, and
  later work being *impractical* bare-handed is expressed by the multiple, never by the pile getting
  smaller. `build_fraction` and `build_turns_remaining` both read the raw stamped cost, because there
  is no longer a second cost for them to disagree about.

  **AND THE SAME SUPPLY REACHES KEEPING NOW.** An equipped keeper covers more of a rung's demand,
  where the demand itself is untouched — the build rule's mirror one account over. `tillage` lists
  the `agriculture` job and `hurdling` the `husbandry` one — the keeping vocabulary of each web —
  and **`default_kits` for both is `none`**.

  > ⛔ **THE KEEPING'S TOOLS ARE PER WORK SITE, AND SO IS THE WEAR THEY SPEND**
  > (`docs/plan_site_crews.md` §2.3). A site's keeping claims the tools its **rung** requires, one
  > of each per planned keeping hand, at the site row's own priority — see "KEEPING IS THE SITE'S
  > OWN CREW'S FIRST JOB" below. Sites sharing a tool share its scarcity through the one settlement
  > (`settle_scarce_tools`, each site its own group), so three hoes cannot arm two keepers on one
  > patch and three on another. **The wear follows the site**: `WearQuantum::UpkeepWork` is charged
  > against the tools that site's keeping was issued, on the work it kept and never on the rung's
  > demand.
- **NO `learn_multiplier(floor)` TERM** — see "THE FLOOR CAME OFF THE BUILD RATE". `build_accrual`
  takes no floor at all, and neither does the upkeep: what an improvement loses is the work its
  keepers did not supply, which is a fact about a crew and a rung rather than about how hard anyone
  is pulling on the source.
  `accrue_field` and the `Corral` arm still omit the *work predicate* from `eligible` — rung 3 never
  had the `Thriving` gate it replaced, and bare ground stands below every floor by construction.
- **`ExtendPen` is a build kind on the four verbs' own grammar** (`extend_pen <faction> <x> <y>`).
  It rides the same `animal:pen` rung as the pen it widens, so it is staffed like the pen it widens,
  draws the same pile and reads the same gear — a ring cannot drift from the initial build. **It is
  the one declaration that names no rung verb**: a built pen carries no meter for `herd_build_verb`
  to answer from, so `BuildJob::ExtendPen` states it instead.
- **THE GRACE — the consecutive turns a rung forgives** before its penalty starts. Both webs count on
  a `neglect_turns: u16` (on `ForagePatch`/`Herd`) and gate different penalties on it: the plant
  meters bleed (`forage::advance_cultivation`), the animal flock sheds (`fauna::advance_husbandry`).
  **Both count the same thing** — consecutive turns of **upkeep shortfall**, read through
  `upkeep_grace_turns()`. `RungBuild::grace_turns` (the *un-worked-build* trigger) is `null` on all
  four shipped rungs precisely so there is no second number nothing reads. **The rung is resolved
  through one seam per web** — `forage::patch_unwinding_rung` and `fauna::herd_keeping_rung`, both
  *"the newest meter with progress on it"* (the plant web unwinds newest-first, and a half-raised pen
  is already the thing at risk; neither is `herd_rung`/`patch_rung`, which answer which rung is
  *completed* and would give a source mid-investment the least forgiveness on the ladder) — and **the
  wire's countdown reads the same seam**, so a published "lapses in N turns" cannot describe a rung
  the sim is not acting on.
  ⛔ **A COMPLETED RUNG RESETS THE COUNTER.** The keeping is billed while a meter is still being
  raised, so a build staffed short of its bill used to finish with its grace already spent and lose
  the rung on the very next turn (a Field sown on tick 133 went feral on 134). Every branch's one
  position mutator — `ForagePatch::set_ladder_position`, `Herd::set_ladder_position`,
  `DepositSource::set_ladder_position`, `Road::set_position` — now resets `neglect_turns` to
  `NEGLECT_NONE` when the held rung rises (`intensification::rung_rose`), so a just-finished rung
  starts with its full grace. A fall, or a move inside one rung, resets nothing. A pen RING is not a
  rung and does not reset it. Pinned by
  `forage_field::a_field_finished_short_of_its_bill_keeps_the_rung_for_its_full_grace` and
  `fauna::tests::a_completed_tame_resets_the_neglect_counter`.
  `intensification::neglect_grace_remaining` owns the arithmetic: `(grace + 1) − neglect`, floored at
  zero, so **`0` means the penalty is biting now** and the client subtracts nothing.
- **The COST MULTIPLIER — the rung owns the mechanic, the source is priced.** It prices the **job**
  and nothing else: `build_cost` reads it, and the upkeep deliberately does not. A rung's bleed used
  to be a fraction of its own `work_cost`, so it rode the multiplier and the build:decay ratio stayed
  invariant per source for free; **shortfall is the decay now**, and what an improvement loses is what
  its keepers did not supply — a fact about the crew and the rung, not about how big the job was. A
  Steppe Runner is five times the work to tame and forgets at whatever rate its own upkeep names; the
  two are simply different questions. Today the only multiplier is a species' **`taming_cost_multiplier`** on
  `animal:pastoral` (`FaunaConfig::taming_cost_multiplier_for`, resolved live by display name); every
  other caller passes **`RUNG_COST_UNSCALED`** (the plant `tended` patch and `field`, the `pen` and
  its `ExtendPen` rings — penning is a flat job for every species: a fence is a fence). See "The
  `Tame` verb" for the inversion from the retired `taming_rate`.
- **The per-source state does not move.** Each source owns its own progress —
  `ForagePatch::ladder_position` and `Herd::ladder_position`, each beside its **stamped `standing`**
  — and the engine supplies the *amount*, while the source owns the position, the clamp to the
  rung's cost, and the side-effects of completing it (ownership, `corralled_at`, the feed
  line).
- **Callers.** Accrual: the `Cultivate`, **`Tame`** and `Corral` arms of `advance_labor_allocation`
  (Population) — the *same* call, once per rung. Decay: `forage::advance_cultivation` and
  `fauna::advance_husbandry` (both Logistics; **the one-turn lag is deliberate** — each reads what the
  labor arm wrote *last* turn: `ForagePatch::upkeep_supplied` on the plant side, and the surviving
  `Herd::corralled_tended_this_turn` flag on the animal side until its own slice lands); a pen is
  lost outright with its herd rather than bleeding a meter.
  The take reads its crew off the row (`LaborAssignment::workers`), a build reads its crew off
  `LaborAllocation::build_crews` — the keeping is the row's own crew, first
  (`take_hands_after_keeping`) — and the take path is read by
  `forage::forage_take`, `systems::hunt_take`, both forward projections and
  `fauna::forecast_expected_take` alike, and the improvement axis moves none of them — so
  **forecast == actual** for free (see "Pre-commit Yield Forecast"). **Extending** a pen (2d-β) reads
  the *same* `animal:pen` rung, so a ring can never drift from the initial build.
- **THE BUILD IS NOT IN THE TAKE AT ALL** — see "ONE allocation per source: the take row, and a crew per
  declared build", which is where the retired `yield_fraction_while_building` went. Neither the ceiling nor the crew carries a build
  term, which is what makes `SourceYieldForecast::ceiling_at` linear in terms already on the wire and
  so composable by the client — see "THE CEILING LISTS ARE RETIRED" in `yield-forecast.md`.
- **Completion CLEARS the improvement — ONE seam for all four rungs.** A build verb only means "the
  crew is preparing, not harvesting", so once a meter fills it names a rung that can never accomplish
  anything more on that source and the crew's whole budget would be spent on it forever, for nothing. Each of the four
  accrual arms records the completing assignment's index, and a single post-loop pass in
  `advance_labor_allocation` sets that assignment's `improvement` back to `None`, preserving the
  source, the committed species, the worker count **and the floor**. **The completing turn still
  pays the build's whole price** (accrual is after the take), so the crew starts gathering again the
  next turn; the
  pass runs **before** the lapsed-assignment removal, which invalidates indices. A rung whose gate
  merely **lapses mid-build** is untouched — nothing completed, so the source keeps its verb and its
  progress.
  - **It announces ONCE, and it no longer has to clear anybody's verb.** The four verb commands set
    the declaration on *every* band working the source, so a completion is always a many-bands event
    even though only one crew's accrual crosses the bar — which is why each build arm's **feed line**
    rides the *transition* (`accrue_cultivation` / `accrue_field` / `accrue_domestication` all answer
    *"did this call finish it"*, `accrue_corral`'s long-standing convention). The **clearing** half is
    gone: a stale declaration on a finished meter derives to `None`, so the second crew's `Sow` that
    used to be permanent, and the `cultivate` on a wild-sown Field that used to stall forever, are
    both unreachable by construction rather than by a test that had to be asked in the right place.
  > **It used to rewrite `policy` onto a module constant `HARVEST_POLICY_AFTER_BUILD`
  > (the food peak)**, because the build verb had occupied the pressure slot and completion had
  > to hand *something* back — so the sim silently replaced the player's stated policy on a turn they
  > could not predict, and each completion event carried a `retired_policy=sustain` detail. The
  > constant, its ten call sites and that detail token are all deleted (issue #442): the stance was
  > never vacated, so there is nothing to restore.

### ONE allocation per source: the take row, and a crew per declared build

**A source row states the TAKE, and nothing else** (`docs/plan_standing_upkeep.md` §2.5):

| Activity | Where the hands are | Set by | On the wire |
|---|---|---|---|
| **keeping, then take** | `LaborAssignment::workers` on the source's row — it keeps first and takes with the rest (`docs/plan_site_crews.md` §2.1) | `assign_labor <faction> <band> forage\|hunt\|extract …` | `workers`, and `upkeepHands` on the source |
| **building** | `LaborAllocation::build_crews`, one crew per declared build, dealt by staffing | `cultivate` / `sow` / `tame` / `corral` / … declare the build | `buildersStaffed` / `buildersKitted` / `buildersCap` on the source |

**A build is a job and a keeping is a standing charge**, so the builders do not stand on the source
row: they are the hands staffing deals to the build beside it ("Builds join the site's crew"). **An approved chief proposal** (`work-party.md` -> "A chief proposes a build") declares its build through the same `declare_build` a player's declaration uses, on a player-owned row, so its builders are dealt exactly as any declared build's. **The
keeping is the site's** (`docs/plan_site_crews.md`): the site's own crew keeps first, and a fractional
`keep_hands` removes the leftover a band-level pool existed to avoid.

> #### A VERB DECLARES A BUILD, and names no crew
>
> `cultivate` / `sow` / `tame` / `corral` / `extend_pen` add a `BuildDeclaration` to
> `LaborAllocation::builds` and staff nobody; staffing deals the declared build its own builders
> every turn.
>
> | type | is | why not a `LaborTarget` |
> |---|---|---|
> | `BuildSource::{Patch, Herd, Road, Deposit, Tile, Band}` | which source a declaration names | a target carries the take crew's **floor** and **species**, which are facts about gathering rather than about building |
> | `BuildJob::Climb(RungId)` | the player's declaration (the rung it raises), answering only for a meter at zero | — |
> | `BuildJob::ExtendPen` | the pen ring, which names no rung | a built pen has no meter for the derived verb to answer from |
>
> - **At most ONE declaration per source per band**, and re-issuing a verb **replaces `declared` in
>   place** — correcting `cultivate` → `sow` costs nothing. **A herd job it displaces is cancelled
>   as a drop cancels it**: `queue_build_on_working_bands` hands the displaced entry to
>   `fauna::cancel_replaced_job`, which clears the old kind's herd state (a ring's `pen_extending`, a
>   commitment's target, a Corral's `pen_site`) and nothing for a restated kind.
> - **A declaration requires a ROW** (a road: its keeper). A verb reaches only bands that already work
>   the source, and a row that dies takes its declaration with it — enforced at the seams
>   (`drop_source_row`, `clear_kinds`) and swept per turn by `LaborAllocation::prune_builds`.
> - **Nothing enrols itself**, and completion ends the declaration.
> - **A declaration whose job is ALREADY STANDING is retired too**, on the finished verb's own feed
>   channel (`status=already_built action=build_retired`) — see the callout below.
> - **⛔ `builds` is part of `LaborAllocation`'s hand-written `PartialEq`.** Equality is *intent*, and
>   what the player has declared is as much intent as the head counts: left out, two allocations
>   with different declarations compare equal, so the rollback record and the command no-op guard
>   would both report *nothing changed* about an input the staffing reads.

> #### ⛔ A DECLARATION WHOSE JOB IS ALREADY STANDING IS RETIRED, AND ANNOUNCED
>
> **Two bands of one faction on one source is the ordinary result of a single command**, not an
> edge: `queue_build_on_working_bands` declares on **every** band with workers on that source. When
> one of them finishes the rung, the other's declaration names a job that no longer exists.
> `systems::labor::retire_entries_already_built` runs post-loop beside the completion pass and
> removes it, pushing the completion line's twin on the verb's own channel — *"… is already built"*,
> `status=already_built action=build_retired job=<verb>` — because the player is owed the reason a
> build left their list.
>
> **The test is "this rung is already achieved", NEVER "the derived verb is `None`"**
> (`forage::patch_rung_already_built` / `fauna::herd_rung_already_built`; a ring's is
> `!Herd::pen_extending`, since a ring has no rung of its own to complete). A verb also derives
> `None` for a source with nothing banked and nothing declared, which is a live declaration that has
> simply not started.
>
> **And the predicate is the METER'S OWN FULLNESS, not the retain bar.** It asks exactly what
> `patch_build_verb` / `herd_build_verb` ask, so the two can never disagree about whether there is
> work left; a rung that has eroded between the bar and the cost is one the builders are
> legitimately repairing, and retiring its declaration would cancel the repair.

> #### THE WIRE STILL SAYS WHAT IS BEING RAISED HERE — derived, not stored
>
> `LaborAssignmentState.improvement` is **resolved at capture** from that band's declaration: the
> derived verb (`cultivate`/`sow`/`tame`/`corral`) or the literal `"extend_pen"` for a ring, `""`
> when the band has declared nothing there. So a client reads *what is being raised* off the row and
> does **no arithmetic** to get it, while there is exactly one authority for the fact.
>
> `improvementWorkers` is not on the wire. Where the crews are is the **rows** above and the
> source's `buildersStaffed`; the finish date is the **source's** own `buildTurnsRemaining`.
>
> **`species` is the same class of field** and rides on: the player states a crop on `assign_labor`
> and could not read it back. It is **not** the patch's `ForagePatchState.committedSpecies` — that is
> what the *ground* is committed to and is set only once a crew has worked it, while this is the
> selection the player made, which exists from the moment they make it and rides the rollback record.
> Pinned on the **encoded envelope** (not the capture) by
> `core_sim/tests/source_crews_on_the_wire.rs`, at counts that all differ — rows wired to one source
> would pass a fixture that staffed the same number everywhere.

Each crew's work is `intensification::activity_work(workers)` = `workers × PER_WORKER_OUTPUT`:

```text
upkeep_supplied  = keep_hands × keep_rate, summed over the bands on the source   // site_crews §2.1
upkeep_shortfall = max(0, upkeep_demand − upkeep_supplied)     // → decay, at the rung's rate
build_work       = (a build is declared here) ? its staffed builders × PER_WORKER_OUTPUT : 0
                                                                // − the crew's gear, off the JOB
take             = min((crew − keep_hands) × per_worker_capacity, source_offer)
```

> #### A SOURCE ROW IS THE BAND'S **HOLDING**, so it survives losing its crew
>
> `LaborAllocation::set_assignment` used to drop the row outright at `workers == 0`, so a band that
> took its crew off a finished Field lost the row and with it any way to put hands back on that
> ground. A row at zero now survives as the holding: it keeps nothing (the site's crew is its
> keeping, `docs/plan_site_crews.md` §2.1), the meter rots past its grace, and the remedy is that
> row's own crew stepper — a crew no larger than the bill keeps and takes nothing.
>
> **The rule, in one sentence: a source row lasts as long as the band still has something there.**
>
> - **`is_source()` splits the two kinds of row.** A band-wide **role** *is* its head count, so
>   `assign_labor … scout|roadwork 0` still removes it. A **Forage/Hunt** row is the band's
>   holding of that patch or herd, so zero gatherers only unstaffs the take: the row survives with its
>   improvement, its build crew and its kit. **A row is never created at zero** — unassigning ground
>   the band never worked still says nothing.
> - **What "something there" means is the GROUND's answer, not the row's**:
>   `systems::source_has_a_meter_at_risk` — a meter carrying progress
>   (`forage::patch_unwinding_rung` / `fauna::herd_keeping_rung`), which is exactly what the crew
>   keeps and what the decay pass bleeds. A wild stand and an unowned herd answer `false`.
> - **Asked at two moments, deliberately the same question at both.** The **command** asks it the
>   instant the take goes to zero, so unstaffing a wild patch clears the row on the spot instead of
>   leaving a `+0.00` row to age out; the **turn** asks it again in each source arm of
>   `advance_labor_allocation`, so a holding whose meter finally rots away is retired without the
>   player touching it. **A DECLARED BUILD IS A HOLDING TOO**, and is part of both tests: a `Sow`
>   declared on bare ground has no meter yet and may have no gatherers either — the create-from-
>   nothing case the rung exists for — so the ground's answer alone would abandon a build just
>   ordered.
> - **Rows cannot accumulate for the life of a game**: a holding is retired the turn it empties, and
>   the ordinary out-of-range / past-the-leash lapses reach a zero-crew row like any other, because
>   the loop now visits it.
> - **Deriving the demand from OWNERSHIP was the alternative and was rejected.** `ForagePatch::owner`
>   / `Herd::owner` are **factions**, not bands, so ownership cannot say *which* band keeps a patch —
>   every band in range would claim it and the `+=` stamp would double-supply it. The assignment list
>   is the only thing in the sim that answers *"whose"*, which is why the fix is to stop throwing the
>   row away rather than to look somewhere else.
> - **A zero-take row takes nothing, is raised only when the band's builders reach it, and learns
>   NOTHING.** The
>   takes and the wear quanta fall out to zero on their own; the **lesson** does not, because it is
>   credited once per assignment rather than per worker, so `systems::labor` gates all four earn sites
>   on the take crew being present (`credit_managed_rung_lesson` takes it as its `eligible`). Free
>   knowledge from a patch nobody works is the defect that gate exists to prevent.
> - **Unstaffing the crew no longer abandons the build beside them.** The row survives, so the
>   `Cultivate` and its declaration do too — `assign_labor … 0` is *"stop working this ground"*, and
>   `unqueue` / `abandon` are how you walk away from a build. Pinned by
>   `forage_cultivation::a_crew_sized_to_the_bill_keeps_a_patch_while_gathering_nothing` (kept, and
>   the liveness half that an empty row still rots) and
>   `components::tests::a_role_row_still_goes_at_zero_and_an_unworked_source_is_never_created`.

- **Every row draws on one finite band, and that IS the opportunity cost.**
  `LaborAssignment::staffed_total` is a row's take, `LaborAllocation::assigned_total` sums it over
  every row — **the standing roles included, because they are rows** — and
  `BandWorkforce::assigned` reports it, so `idleWorkers` nets out builders and keepers like anyone
  else. **"No cap" means no cap on ONE ROLE** (fifty builders may finish a Cultivate in a turn),
  never a licence to exceed the pool.
- **`assign_labor` IS THE ONE ENFORCEMENT, and it CLAMPS.** A role's stepper clamps against the
  band's idle hands exactly as scout's and warrior's do.
  - **RETIRED: `server::crew_is_affordable` / `emit_crew_unaffordable` / `ActivityCrew` /
    `LaborAllocation::idle_for`.** They existed only for the five build verbs' affordability gate,
    and that gate went with the crew it refused: a verb states *what* to raise and never *who* raises
    it, so there is no number left to refuse and no "which of this row's crews am I overwriting"
    question to answer.
- **`LaborAllocation::normalize` answers the other question — the band SHRANK** — and it trims
  **tail-first**, one crew per row, dropping a row that empties. **There is no within-row shedding
  order any more**: the build→take order existed while a row carried two crews, and the building and
  the keeping are rows of their own now, so where each falls in the shedding order is where the
  player put it in the list — which is a statement the player can make and the old rule was not.
- **A declared build survives a re-staffing BY CONSTRUCTION** (`LaborAllocation::set_assignment`
  does not touch `builds` at all).

#### `yield_fraction_while_building` IS RETIRED, and so is `crew_needed`

- **The dip.** It said *"this crew is preparing ground, not gathering"* — true of a **shared** crew
  and of nothing else. With the allocations separate, what a Cultivate costs is *the people who are
  clearing instead of gathering*, and the gatherers beside them carry exactly what they carried
  before. Four config numbers went with it, along with a term nobody chose (the plant rungs sat at
  `0.25` for years purely because that was the pre-move `cultivating_yield_fraction`).
  `LadderConfig::build_dip`, `BuildDips` and the four `*BuildFraction` wire fields are gone.
- **The cost stopped depending on a regime the player cannot see.** Under the dip a crew big enough
  to saturate the source's standing stock paid *nothing* for its build (the ceiling bound it either
  way) while a thin crew paid the full fraction.
- **`crew_needed`** was a staffing *floor* under the source's published `workers_needed`, needed only
  because that count was inverted out of a **dipped take**. With each activity stating its own crew
  there is no blended count for a floor to raise. `RungDef::build_crew_needed`,
  `LadderConfig::build_crew`, `source_crew_needed`, `NO_CREW`, `NO_BUILD_CREW` and the
  `cultivateCrewNeeded` / `sowCrewNeeded` wire slots all retired with it.
- **`workers_needed` STAYS, per activity.** `SourceYield::workers_needed` is the **take**'s own count
  — hands to haul the offer; `upkeepWorkersNeeded` (`RungDef::upkeep_crew_needed`) is the
  **keeping**'s — hands to meet *this source's* demand, in its own unit. A `max` across units was always the
  compromise a single allocation forced, and it is what made a row read `workersNeeded: 1` beside
  `wastedYield: 0.80`. `herdersNeeded` keeps its own field and no longer folds in.

#### THE FLOOR CAME OFF THE BUILD RATE

`learn_multiplier(floor)` no longer scales `RungDef::build_accrual`; the seam does not take a floor at
all.

- **The shipped rule was written for a shared crew.** *"A crew pulling hard on the source it is
  improving builds slowly"* describes people who are pulling. A build crew is not — and a build crew
  on a source **nobody is harvesting** has no floor to read, so the term would have to be invented
  from a default nobody chose.
- **`learn_multiplier` keeps scaling knowledge accrual**, where *how much you leave standing shapes
  what you learn* still holds. Its name stops lying.
- **`MANAGED_SOURCE_FLOOR` and `MANAGED_SOURCE_IS_TENDED` are gone.** They existed because rung-3
  builds had no real floor to pass; the one thing they still meant — a managed rung's *lesson* runs at
  the food peak and its keeper is always working — is stated once by
  `systems::labor::credit_managed_rung_lesson`.
- **Upkeep never reads the floor either.** It is charged against raw worker-turns: a route has no
  escapement floor at all, and an upkeep that read one could not be applied to this arc's own target.
- **PACING IS UNCHANGED at the default floor**, because `learn_multiplier` is exactly `×1.0` at the
  food peak — the floor a fresh assignment carries. Only sub-peak floors build faster.
  `taking_the_floor_off_the_build_rate_is_pacing_neutral_at_the_food_peak` is the proof, asserted
  against the retired arithmetic rather than a remembered number.
- **The grace bound loosened with it.** `grace_turns < work_cost / reference_output` lost its
  `crew_needed` divisor, so the reference is [`SOLE_BUILDER`] — the longest the build can take, and
  therefore the loosest the bound can be, which is the safe direction for a guard. Every shipped rung
  still clears it by an order of magnitude (`the_shipped_graces_clear_the_loosened_bound`).

#### Completion ENDS THE DECLARATION — and frees nobody, because nobody was standing there

The turn a meter fills, the post-loop pass in `advance_labor_allocation` removes that source's
declaration from `LaborAllocation::builds`; the next turn's staffing deals those hands to the other
builds and rows. The **row is untouched** — the take crew, the tile, its committed species and the
stance all stay as they are. It is **announced** on the finished verb's own feed channel
(`improvement_feed_channel`), so a rung's whole life reads on one line.

- **There is no carry-over onto a keeping role** (`docs/plan_standing_upkeep.md` §2.3): the keeping
  bill starts at the **first work banked**, not at completion, so a player who built the thing at
  all was already paying to hold it.
- **And there is no crew to free** (§2.5): the builders never stood on the source, so completion
  moves nobody anywhere.

**`RungDef::declares_upkeep`** is the predicate the keeping seams read; it is not a fork at
completion.

### Standing upkeep — what it costs to HOLD a rung

**Every cost on the ladder used to be a *job* — a fixed pile of work you finish once. `upkeep` is the
first *rate*** (`docs/plan_standing_upkeep.md`).

> #### THREE DIALS, NOT ONE — the decay is DECOUPLED from the demand
>
> `upkeep` answers **three different questions**, and welding any two of them together is what made
> the term unretunable:
>
> | | question | seam |
> |---|---|---|
> | **demand** | how much work per turn does *holding* this want | `RungUpkeep::work_per_turn` → `RungDef::upkeep_demand` |
> | **decay rate** | once rotting, *how fast* | `RungMeterDecay::per_turn` → `RungDef::upkeep_decay` |
> | **grace** | how long under-supplied before rot begins | `RungUpkeep::grace_turns` |
>
> ```text
> rot = (shortfall / demand) × decay_per_turn, past the grace   // the KEEPING came up short
> net = build_work − rot
>   net > 0  →  the meter CLIMBS
>   net = 0  →  the meter HOLDS exactly where it is
>   net < 0  →  it LOSES GROUND — work already bought, bleeding
> ```
>
> **THE RATE IS OWED ALWAYS, AND ALWAYS BY THE SAME HANDS** (`docs/plan_standing_upkeep.md` §4.6a).
> The site's own crew owes it for **every meter carrying work, at any fullness** — from the first
> work banked until the last (`docs/plan_site_crews.md` §2.1) — and a **build crew supplies nothing
> toward it**: its whole output is progress, so the pace is `work_cost / crew` again.
>
> **The meter's FULLNESS used to be the who-pays test** (`forage::patch_is_maintaining` /
> `fauna::herd_is_maintaining`, both deleted), and §2.4 carries the two autopsies. A **half-built**
> meter whose builders left could not be held at all — it was billed to a crew that was not there and
> bled its full rate with keepers idle in the role and no command that could aim them at it; and a
> **held** rung eroding to 99% flipped into *building*, so it stopped being the keepers' business at
> the moment it started needing it, and would have drawn builders away from the player's real build. There is no third concept either: an earlier cut gave an unfinished meter
> its own demand (`meter_raising_demand`), the same rate under a second name.
>
> **`shortfall` used to BE the decay**, so raising a demand made the improvement rot faster in exact
> proportion and neither number could move. Splitting them is what let the plant demands become whole
> numbers a player can staff exactly (`2` and `4`) while the rot rates stayed precisely where they
> were (`0.5` and `0.75`, the Field's since `0.9` with its 90-unit cost) — provably pacing-neutral on the decay axis
> (`forage::tests::the_plant_rot_rates_are_exactly_what_the_retired_decay_fraction_bled`).
>
> **`meter_decay` is NULL on both animal rungs, and that is not an omission**: an under-kept flock
> **sheds animals** at `fauna_config`'s own `pen_escape_fraction` / `pastoral_escape_fraction`, which
> are already the rate. A second one on the rung would be two numbers for one mechanic, free to
> disagree. Only the shortfall **fraction** is shared — `intensification::upkeep_shortfall_fraction`,
> stated once, applied at each web's own rate.

> #### THE COUNTDOWN HAS SIX ANSWERS, AND FIVE OF THEM ARE NEGATIVE
>
> `intensification::BuildTurns` is what a source stores;
> `build_turns_estimate(cost, done, balance, gate_holds, builders)` fills the first four, the band's
> **estimate pass** (`systems::labor::publish_build_chain`) mints the fifth for a build that holds no
> builders, and the **capture** mints the sixth by splitting the stored `None` in two
> (`yield-forecast.md` → "Two ways of having no countdown"):
>
> | stored | wire | meaning |
> |---|---|---|
> | `Some(Turns(n))` | `n` | a real finish date — this build's **own** span at the crew staffing dealt it |
> | `Some(Holding)` | `BUILD_METER_HOLDS` (**`-2`**) | **the meter holds exactly where it is** — `build_work − rot` is exactly `0` |
> | `Some(Rotting)` | `BUILD_METER_ROTS` (**`-3`**) | **the meter is going backwards** — that balance is negative |
> | `Some(Blocked)` | `BUILD_QUEUE_BLOCKED` (**`-4`**) | **this build holds no builders** — its own gate refuses it, or the store holds none of what it eats; the cause rides `buildBlockedReason` |
> | `None`, pass ran | `NO_BUILD_TURNS_ESTIMATE` (**`-1`**) | the sim looked and there is genuinely no answer |
> | `None`, no pass yet | `BUILD_NOT_YET_ESTIMATED` (**`-5`**) | the sim has not looked — the build was declared since the last turn resolved |
>
> **All five negatives are ANSWERS or the absence of one, never a mix**, and the three the player can
> act on are the middle group.
>
> > #### ⛔ `-5` IS NOT `-1` EITHER, AND THE DIFFERENCE IS *"HAS THE SIM LOOKED"*
> >
> > `-1` means **the estimate pass ran and had no number**, which includes a running build that
> > banked nothing — a genuine **stall**. `-5` means no pass has run for this build at all. The
> > client renders `-1` as `⚠ Stalled 0%`, so folding the two together put that warning on a
> > `Cultivate` the player had declared a second ago and cleared it on the next turn. **A warning
> > that appears from a correct action and withdraws itself is the worst shape a warning can have.**
> >
> > **THE METER CANNOT TELL THEM APART.** A genuinely stalled build sits at `0%` too, so any rule
> > reading progress reproduces the bug. The distinguishing fact is the **pass**: the estimate pass
> > stamps every declared build it dates with the internal place `ESTIMATE_PASS_RAN` (the source's
> > `build_queue_position` scratch field), while the Logistics decay passes clear that stamp to
> > `NOT_IN_ANY_BUILD_QUEUE` every turn. A reader renders `-5` **"starts next turn"**, never as a
> > warning and never as `-1`'s silence.
>
> > #### ⛔ `-4` IS NOT `-1`, AND THE DIFFERENCE IS WHAT THE PLAYER IS BEING TOLD
> >
> > `-1` is the **absence** of an answer and renders as no line — which is exactly the silence a
> > build that holds no builders must not be read as. The cause rides beside it (`BuildGate`):
> > `knowledge`, `escapement`, `materials`, …
> >
> > **THE REMEDY CAN BE OFF THE BUILD LINE ENTIRELY.** The measured case is the animal web's own:
> > a half-tamed herd with nobody on its own row stands on its floor and freezes, because the
> > unmet keeping suppresses its regrowth and the `Tame`'s escapement gate never reopens. **More
> > builders do nothing.** A surface showing `-4` must pair it with that source's own
> > `upkeepShortfall` / `neglectGraceRemaining`, because the sentence is *staff the keeping* —
> > raise the herd's own row (`docs/plan_site_crews.md` §2.1).
>
> > #### EACH BUILD IS DATED ON ITS OWN, AND A LEG CHAINS ONLY WITHIN ITS BUILD
> >
> > Every declared build is worked this turn by the builders staffing dealt it, so its turns are
> > its own span at that crew — nothing above it to wait for. The legs of one climb (a `sow` on
> > untended ground is two) are dated on a running sum from `0`, so the last leg's number is exactly
> > the build's.
> >
> > **A source with NO declared build is quoted at a FULL crew** — the rung's `max_builders` — which
> > is what a build declared now would be dealt on an otherwise idle band, so the compose sheet reads
> > the date a full crew would meet.
> >
> > **The estimate stamp, the countdown and the destination ride the SAME WINNER** (two bands on one
> > source is ordinary): the sooner answer wins, through `BuildEstimateClaims`.
>
> > #### ⛔ EVERY DECLARED BUILD RECORDS A `BuildQuote`, THE PEN RING INCLUDED
> >
> > `publish_build_chain` mints `-4` for a build it has **no quote for**, so a build kind that forgets
> > to record one tells the player its builders are standing on a refused gate while it accrues
> > perfectly normally. The pen ring is resolved in the Hunt arm's corralled-herd **tend branch**,
> > which `continue`s before the four rung arms, so the tend branch records the ring's own terms —
> > the pen rung's bar at the crew's gear, the ring meter, the balance, and `Herd::pen_extending` as
> > its `gate_holds`.
> >
> > **The quote reads the bar the ring just cleared on the turn it completes**, not the live meter:
> > `accrue_pen_extension` resets `pen_extend_progress` to `RUNG_UNSTARTED` at completion, so quoting
> > the field there would publish the span of a whole *new* ring on the very turn the old one
> > finished.
>
> **AND THE TWO NON-FINISHING STATES COST THE PLAYER DIFFERENTLY, so they are two values.** At the
> rot exactly the meter stands still — which is **not always a failure**: with no builders and the
> keeping met it is a player **parking** a half-built improvement, held indefinitely at no risk,
> which §2.4 exists to make possible. Below it the decay pass takes back work the player already
> bought, and *that* is unambiguously bad. One `-2` for both said *"never finishes"* about a build
> treading water and one losing ground alike — and a client rendering them yellow and red cannot
> derive the difference, because the difference is a **sign**.
>
> **The split is a SIGN, so the estimate reads the unfloored net.** `RungDef::build_accrual` is
> the crew's own output — a meter may only ever be *added* to, since the bleed is the decay pass's
> off the same meter. `RungDef::build_balance` is that output **less the rot**
> (`RungDef::meter_rot`), off the same `RungDef::build_supply` gate, and it is what every countdown
> site passes. The meter takes the accrual, the countdown takes the balance; one gate, two readings.
>
> **The rot does not vary with the build crew**, which is what lets a compose sheet re-price a
> *proposed* crew against it and land on the sim's own answer for the committed one — and it is
> published as `meterRotPerTurn` because the client can derive neither the grace state nor the rung's
> decay rate.
>
> > #### ⛔ THE ROT IS WHAT THE **NEXT** PASS WILL BLEED — and reading it backwards withheld a fact
> >
> > Logistics runs before Population, so within one turn `T`:
> >
> > ```text
> > Logistics(T):   bleeds  decay(fraction(supplied(T−1)), neglect(T−1) + 1)   ← LAST turn's supply
> > Population(T):  stamps  supplied(T);  publishes  decay(fraction(supplied(T)), neglect(T) + 1)
> > ```
> >
> > Two lines, **one expression, one turn apart** — so what is published at `T` is exactly what
> > `Logistics(T+1)` bleeds. Measured on `plant:tended` (grace `2`), on a half-built meter with nobody
> > on it, the published rot at each turn against the movement of the **next**:
> >
> > | turn | published rot | `neglectGraceRemaining` | `buildTurnsRemaining` | meter moved that turn | meter moved NEXT turn |
> > |---|---|---|---|---|---|
> > | 1 | `0.00` | 2 | `-2` | `+0.00` | `+0.00` |
> > | 2 | `0.50` | 1 | `-3` | `+0.00` | `−0.50` |
> > | 3 | `0.50` | 0 | `-3` | `−0.50` | `−0.50` |
> > | 4+ | `0.50` | 0 | `-3` | `−0.50` | `−0.50` |
> >
> > **THE BLEED IS ALREADY DETERMINED WHEN IT IS PUBLISHED, and that is the non-obvious part a future
> > reader will re-derive incorrectly.** The next pass judges the supply *this* turn has just stamped,
> > so a shortfall standing at `T` cannot be undone by anything the player does at `T+1`. The backward
> > reading therefore **withheld a fact** rather than declining to predict one — it published `0.00`
> > and `-2` on turn 2, *the meter holds*, about a meter that was already going to lose `0.50`. It
> > looks like the cautious reading; it is the wrong one.
> >
> > **It cannot over-warn**: a positive rot needs a shortfall in the just-stamped supply, which is
> > exactly the condition the next pass tests. Restore the keeping and both go to `0` on the same turn.
> >
> > **What it gives up, deliberately**: it is not *"what the meter just did"*. On a turn the keeping is
> > **restored** the meter still loses the previous turn's shortfall while this reads `0` — correct,
> > because that loss is already spent and the next pass takes nothing. A surface wanting the turn's
> > realised cost reads the meter, not this.
> >
> > Pinned on the encoded snapshot by
> > `build_turns_on_the_wire.rs::the_published_rot_is_exactly_what_the_next_decay_pass_bleeds`, whose
> > **rescue arm** is what makes the other two mean anything: a form that always predicted a bleed
> > would pass the boundary and the steady state alike.
>
> #### ⛔ THE NO-ANSWER BOUNDARY IS **WORK BANKED**, NOT HANDS ON THE JOB
>
> | state | answer |
> |---|---|
> | no build in flight, or the rung's own gate refuses it | `None` |
> | a build in flight, meter at **zero**, no builders | `None` — nobody has promised anything yet |
> | otherwise | the sign of `build_work − rot` |
>
> **A meter carrying work has promised something — the player paid for it.** The rule used to be
> *"an **unstaffed** source reads `None`, because nobody has promised anything"*, which was written
> when unstaffed meant *nobody has declared anything*. Since §4.6a a half-built meter with nobody on
> it is exactly *the meter holds* (the keeping covers it) or *the meter is losing ground* (it does
> not) — which is what the two sentinels mean.
>
> **That is not a nicety: on the shipped ladder ZERO BUILDERS IS WHERE THE TWO STATES LIVE.** Both
> plant rot rates (`0.5`, `0.9`) are **below one worker-turn**, so a *staffed* plant build always
> out-runs its own rot; and neither animal rung declares a `meter_decay` at all, so nothing eats an
> animal build. Under the old boundary the pair was unreachable in ordinary play, and the only way to
> exercise them was a fixture rung with an invented `meter_decay` — a fixture bent until the
> assertion passed. **A refused GATE still reads `None`**, at any staffing and any meter: a build
> that is not running has promised nothing. The **projection** answers on the same rule.
>
> Pinned on the encoded snapshot, four states pairwise distinct, by
> `core_sim/tests/build_turns_on_the_wire.rs`, **on the shipped ladder**: a half-built `plant:tended`
> meter with no builders and the patch's own row staffed past its bill → `-2`, the same meter with
> nobody on its row and the grace spent → `-3`, and a refused gate → `-1`. **The exact-equality arm
> is the one that carries the test**: rotting is reached by a `< 0` comparison and holding by
> falling through it, so a suite staged only *below* the line passes with both wired to the same
> branch.

- **THE MAINTENANCE RATE IS NOT A TAX ON BUILDING — `work_cost / crew` IS the pace** (§4.6a). A build
  crew supplies nothing toward the rate, so `RungDef::build_accrual` is `activity_work(workers)` and
  a lone builder banks a whole worker-turn on the dearest rung on the ladder. **There is no
  minimum-viable-crew threshold**; the only no-estimate state a staffed build can reach is the
  countdown's, and its term is the **rot**. `LadderConfig::projected_build_turns` nets the same rot,
  and on ground nobody has started there is nothing banked and therefore nothing to rot — which is how
  issue #545's repro (one builder against `plant:tended`'s demand of `2.0`, quoted `-3`) resolves to
  an honest 50 turns. **`<rung>UpkeepDemand` still answers what holding the quoted rung will cost the
  site's crew** — a real cost the player must see before committing — it is simply not netted off
  the build; see "A price without the rate that eats it is not a quote".
- **ALL FOUR MANAGED RUNGS DECLARE ONE.** `upkeep_demand` is an honest `0` on the two `wild` rungs
  rather than a sentinel — `rungQuotes[animal:pen].foodYield`'s rule.
- **THE DECAY IS PROPORTIONAL, continuously** (§2.4). Meet the demand and the net is zero and the
  improvement holds; fall short and the meter loses `shortfall_fraction × the rung's own rate`, past
  the upkeep's own `grace_turns`. Half the hands a meter needs means it slides at half rate — not at
  the full neglect rate and not at nothing, which the binary `tended_this_turn` /
  `tamed_this_turn` flags could not express.
  - **THE HANDS ARE ALWAYS THE SITE'S OWN CREW** (`forage::patch_upkeep_supply` /
    `fauna::herd_upkeep_supply`, one rule and two seams of the same shape,
    `docs/plan_site_crews.md`), from the **first work banked** until the last. An **abandoned**
    part-build still owes, and can now still be *held*. **The verb names the meter** on both webs,
    so a `Sow` or a `Corral` answers for the rung it is starting from its first turn — the supply is
    stamped in Population and read by the next Logistics pass, so it has to describe the meter that
    pass will judge. (Since the fullness test went, the resolved meter's *identity* no longer
    changes what is supplied; what it still decides is that ground with **nothing** on it is billed
    nothing.)
  - **NEITHER WHAT IS OWED NOR WHO PAYS IT MOVES.** The rate is the same on both sides of completion
    and on both webs, and so is the payer. *"You cannot be billed to hold something you have not
    finished building"* is **deleted** — you can, and that is what makes a half-built meter holdable
    at all. A tended patch eroded to 99% is short of its cost, still tended, and still its crew's to
    keep: three facts, none of them each other.
  - **THE PENALTY DIFFERS BY WEB, and only the penalty does.** A plant meter **bleeds** the shortfall
    (`forage::advance_cultivation`); an animal flock **sheds** the animals the missing hands cannot
    hold (`fauna::advance_husbandry`, `uncontained_overage` = `shortfall_in_loads ×
    animals_per_herder`). One trigger, one grace, two currencies. **`ForagePatch::tended_this_turn`,
    `Herd::herded_fraction` and `RungBuild::decay_fraction_per_turn` are all RETIRED** with the two
    webs' moves onto the term (`cultivation.md` → "SHORTFALL IS THE DECAY"; `husbandry.md` → "THE
    KEEPER DEMAND IS AN UPKEEP RATE"). `Herd::corralled_tended_this_turn` survives, because it gates
    the pen's **feed** rather than its keeping — a separate account with a separate currency.
- **The scale term is the generic piece** (§2.6), and **every shipped rung is scaled**.
  `UpkeepScale::SourceLoad` multiplies the rung's rate by the source's own **load** reading, in
  whatever unit that rung quotes its rate in. Both webs read it, each through its own divisor:
  - the animal rungs quote **per keeper-load** (`fauna::herd_keeper_loads` =
    `head count / animals_per_herder`), which is what lets one rate say *a shepherd minds 300 sheep
    and a cowherd 80 cattle*. Deliberately not a per-**head** rate: that says *"one keeper per 100
    fowl but one per 2 boar"* and invents a 45-herder steppe megaherd that is a pure artifact of the
    unit — the measurement error `animals_per_herder` exists to prevent, one level up;
  - the plant rungs quote **per tender-load** (`forage::patch_tender_loads` =
    `tile forage capacity / capacity_per_tender`), which is what lets one rate say *a tender minds
    this much standing crop*, so a rich alluvial patch costs more to hold than a thin steppe one.

  **`UpkeepScale::Flat` and `UNSCALED_UPKEEP` are DELETED.** `flat` said *the cost of the thing
  existing*, and it was on both plant rungs on the grounds that *"a patch is one tile"* — but one
  tile is exactly what the load now measures, and the tiles are not the same size. With no rung
  declaring it, the variant was an unexercised path the rung-monotonicity check skips by design (it
  only compares adjacent rungs **sharing** a `scaled_by`), so leaving it in was a way for a rung to
  opt out of that check silently. The `scaled_by` key stays: the route branch's `length × terrain` is
  the next primitive to land in it. Adding one is coding one thing once, after which using it is a
  config edit.

#### ⛔ `retain_fraction` AND THE RETENTION BAR ARE **DELETED** — the cliff they patched is gone

A completed meter sits *exactly* at its own cost, so a `progress >= cost` predicate made the first
bleed of any size revoke the rung: finish a Cultivate and the patch could be out of *tended* before
its keepers were assigned. The fix was a **stamped retention bar** below the cost, and it was a real
fix to a real bug.

**The one-position ladder removes the cliff instead of patching it** (§2.8/§4.10), so the bar,
`RungMeterDecay::retain_fraction`, `RungDef::retention_bar`, its validation, its two JSON
declarations and the four stamp sites all retire together. A rung is achieved at `position >= the top
of its span` and lost the instant the position dips — which is where this started.

> **THAT IS SAFE BECAUSE THE PAYOUT INTERPOLATES — AT BOTH BOUNDARIES.** Everything a patch is worth
> is a per-biomass rate (`patch_provisions_per_biomass` and its fodder/material twins), a production
> gain on the land (`rung_capacity_gain` / `rung_regrowth_gain`) or the keeping demand — and all of
> them interpolate on the position. So a patch a hair below a rung's top pays and owes a hair under
> that rung, and the predicate flipping there is a **rounding**, not a value cliff: it changes only
> which job the next-rung offer names. **Do not re-add a bar without first re-adding the cliff.**
>
> Pinned at **wild ↔ tended** by
> `forage_cultivation::losing_the_tended_rung_to_a_dip_costs_almost_nothing_because_the_rung_interpolates`
> and at **tended ↔ Field** by `an_abandoned_field_goes_feral_and_fully_lapses`, each asserting the
> loss *and* that crossing it costs under 5% of the rung's worth.
>
> **This held at one boundary only until the Field's model was fixed.** Rung 3 used to pay a flat
> managed rate on a crop that was never drawn down, which is a different *kind* of harvest from the
> MSY draw-down below it — nothing lerps those, so `tended ↔ Field` stayed a food cliff. Retiring the
> managed harvest is what closed it; `cultivation.md` → "What a Field buys" has the model.

- **What it cost, measured**: a completed tended patch survived **28** wholly unmaintained turns and a
  Field **27**; both now go on the **first bleeding turn past their own grace** (3 and 2). The ground
  keeps paying nearly the whole way down, which is the trade.
- **The building/maintaining state test went with it.** `ForagePatch::cultivation_meter_full` /
  `field_meter_full` existed only to distinguish *achieved* from *its meter is full*, and there is no
  gap left between them.
- **The animal rungs needed no bar and still do not**: a herd's `ladder_position` is monotone-up and
  a pen is held by `corralled_at`, a stored flag rather than a meter.
- **A rung's BENEFIT is no longer binary on the achieved state** — which is the sentence this section
  used to end with as a deferred proposal. It is the arc.

### Builds join the site's crew - there is no build queue and no Builders role

Design: `docs/plan_labor_at_scale.md` -> "Builds join the site's crew". There is no build queue and
no `builders` pool: a build is staffed like a source row, and several run at once.

- **A declaration is `LaborAllocation::builds: Vec<BuildDeclaration { source, declared }>`** - at
  most one per source per band, with no rank and no position. `declare_build` / `stop_build` /
  `has_build` / `build_declaration` are the mutators; `unqueue` is "stop this build". A declaration
  requires a row (`prune_builds` drops one whose row is gone).
- **A build is staffed like a source row**, from the same pool and shelf, every turn
  (`staffing.rs`, `StaffRowInput::is_build`): after pass 1 (keepers, then kitted hold crews) every
  build that can progress gets ONE builder at any priority; in passes 2 and 3, within each priority
  group, the group's builds are dealt before its sources reach toward their floor, round-robin up to
  their cap. A bare-handed builder builds, so a build is a pass-3 destination; "kitted" means
  holding the rung's build kit. The result is `LaborAllocation::build_crews` (per-turn, outside
  equality, not saved). **On a small band the keepers and hold crews fill the pool before the
  one-builder step**, so a build there waits for hands.
- **Builds run in parallel**, each with its own crew, accrual and countdown. A build's priority is
  its **site row's** Priority; a road build (no row) ranks `Normal`. There is no per-build mark.
- **A rung caps its builders**: `rungs[].build.max_builders` in `intensification_ladder.json`
  (required, `> 0`; tended 3, farm 4, pastoral 2, pen 3, trail 2, dirt road 3, paved road 4, felling
  3, coppice 3, quarry 4, drying rack 2, storage pit 3). **A hex has no worker cap**: a hex's limit is
  a population limit and has nothing to do with how workers are assigned, so a build's crew is its
  rung's `max_builders` and the hands the deal has, never a room the tile has left.
- **A build that cannot progress holds no builders** (`declared_build_can_progress`: its rung gate
  refuses it, its job already stands, or the store holds none of what it eats —
  `build_is_stalled_on_materials`). It publishes `BuildTurns::Blocked` (wire `-4`) with the refusing
  `BuildGate` (`Materials` for an empty store), or `-1` where nothing blocks it.
- **Tools are per build.** A build claims its rung's `pool_toe` per builder at its site's Priority
  (`ToolClaimStage::Building`); `LaborAllocation::last_build_toe: Vec<BuildToeLine>` is the settled
  claim, published as `buildToe` on the source row; `craft_suggestions` ranks a short build as a
  `SupplySource::Build` line (suggestion kind `"build"`).
- **Gear is the build's own, resolved from its rung.** `tillage` carries the hoes and `hurdling` the
  hurdles; a `build_work` effect names the branch it serves, so a hoe takes nothing off a `Tame` and
  hurdles take nothing off a Cultivate. `BuildersGear::for_source` resolves the kit per source and
  rung in flight (`equipment.md` -> "THE BUILDERS' KIT IS DERIVED PER BUILD").
- **The verbs on one source grammar** - two integer tokens name a tile, one token a herd id, the tile
  form parsed first:

  | verb | drops | leaves alone |
  |---|---|---|
  | `abandon <faction> <source…>` | the band's **holding**: the row *and* its declaration, on every band working it | the **meters** — the ground rots back down at the rung's own rate, so nothing is destroyed on the spot and nothing is confirmed |
  | `unqueue <faction> <source…>` | the declaration only | the row, its take crew, its kit and the meter |
  | `work_priority <faction> <band> <source…> high\|normal\|low` | — | sets the **site row's** Priority, which ranks both its crew and its builds |

  **`abandon` is one bit per source, never a number** — disposal rather than a smaller share. It
  exists because §2.4 bills a meter from the first work banked, so a half-built patch the player has
  lost interest in otherwise draws keepers forever.
- **Wire** (`snapshot.fbs`): the six source rows (patch, herd, deposit, route, tile improvement,
  band improvement) carry `buildersStaffed`, `buildersKitted`, `buildersCap` and `buildToe`, scoped to
  the viewer's own bands; rung rows carry `maxBuilders`. `isQueued` means "a build is declared here".
  `SAVE_FORMAT_VERSION` 55 carries the allocation shape.
- **Pinned by** `staffing::tests` (one builder per progressable build before any second, the rung
  cap, builds dealt before a source's reach in their group, a stalled build
  taking nobody), `forage_cultivation::{a_build_crew_is_capped_at_the_rungs_max_builders,
  the_build_pace_is_the_cost_over_the_crew}`, `fauna_husbandry::a_crew_past_the_rungs_builder_cap_tames_no_faster`,
  `forage_field` (the two-leg Sow at each leg's own cap), `route_wire` (a stalled road states its
  bill), `components::tests` and `systems::labor::labor_yield_tests`.
- **Fixtures state their builders as idle hands**: `core_sim::seat_builders(world, band, idle)` sets
  the band to its committed rows (each at its Max) plus `idle`, and `reseat_builders` restates it
  between turns. A build is dealt its hands before a source's reach in the same priority group, so a
  fixture pins a count below the rung's cap only by leaving no other row (`staff_builders_alone`
  in `forage_cultivation.rs`).

#### KEEPING IS THE SITE'S OWN CREW'S FIRST JOB

**Spec: `docs/plan_site_crews.md`.** The forage, hunt or extract row on a source is that source's
crew, and it keeps the source **before** it takes from it. The band-level keeping pools
(`agriculture`, `husbandry`, `quarrywork`) are retired; **only roads keep a band-level pool**
(`LaborTarget::Roadwork`, `.claude/rules/core_sim/routes.md` → "The keeping"), because a road is
owned by nobody and has no row to carry a crew.

```text
keep_hands = min(crew, bill ÷ keep_rate)          // f32 — a hand may be part-keeping
take_hands = crew − keep_hands                     // systems::labor::take_hands_after_keeping
upkeep_supplied += keep_hands × keep_rate          // stamped on the source, summed across bands
```

`keep_rate` there is shorthand: the hands are **walked best-equipped first**
(`systems::labor::KeepingSplit`). Each hand holding a unit the settlement issued keeps at that
tool's rate, **every other hand bare**, until the bill is met or the crew runs out. So `kept` is the
work actually delivered, and `armed_kept` (the tool-holding hands' share) is the only work the
keeping tools wear on. It replaced a coverage-mixed rate over the planned hands, which paid every
extra unarmed hand that mixed rate. With hoe rate 2, bare 1, bill 4 and one hoe, it is **3 hands**
(1 armed + 2 bare), not 2.67. A crew of 2.67 keeps 3.67 and the site reads short. Pinned by
`systems::labor::keeping_split_tests::a_tool_short_site_keeps_with_its_armed_hands_at_the_tool_rate_and_the_rest_bare`.

- **Zero crew is unkept.** A row at `0` workers survives as the band's holding (see "A SOURCE ROW IS
  THE BAND'S HOLDING"), but it keeps nothing: the meter rots past its grace, and the remedy is the
  row's own crew stepper. The builders pay none of the bill (§4.6a), so a build fixture that wants a
  kept meter staffs the row, not the builders.
- **Several bands on one source split the ONE bill pro-rata by crew** (`systems::labor::SiteCrews`,
  counted over every band before the loop): each band's claim is `bill × its crew ÷ the source's
  total crew`, so the source is kept exactly once. The denominator is the staffed crews before the
  shed.
- **The claim** is `systems::labor::site_keeping_claims` — every worked source that
  `forage::patch_claims_keeping` / `fauna::herd_claims_keeping` / the deposit's own gate says owes,
  priced off the **stamped** bill (`patch_keeping_basis` / `herd_keeping_basis` / the deposit's
  `upkeep_demanded`), skipping a row at `0` crew or a bill at `0`, sorted so the settlement is
  order-independent.
- **The tools, in order** (`docs/plan_site_crews.md` §2.3): the crew plans **as if equipped** —
  `keep_hands` at the rung's `fully_equipped_keeper_rate` — and claims one of each tool the rung
  requires per planned keeping hand, as a `ToolClaimStage::Keeping` claim at the **row's** priority.
  `settle_scarce_tools` settles it with each site as its own group, beside the roadwork and builders
  pools; the units it issues arm that many hands, and `keep_hands` is re-struck from the walk above
  (`systems::labor::site_keeping`). A site short of its tools keeps with **more** hands and takes
  with fewer — `upkeepToolsShort` says so on the wire. What was issued is parked on
  `LaborAllocation::last_keeping_issued` (`KeepingIssue { source, item, units }`) so a seed or a
  quote reserves it exactly as the turn did (`LaborAllocation::issued_excluding_site`).
- **Wear is charged on the ARMED work kept** (`charge_keeping_wear` on `SiteKeeping::armed_kept`,
  `upkeep_work`), from the tools the keeping was issued. Bare hands wear nothing.
- **A forecast reads the same split** — `systems::prospective_keep_hands(equipment, band_kit, rung,
  demand, crew)` is the pre-settlement reading the seed and the previews use, so a quote on the
  hands the keeping leaves is the take the turn pays. ⛔ **A quote prices the LIVE bill at the state
  the next turn will find, never the stamp.** `forage::patch_crew_keeping`,
  `fauna::herd_crew_keeping` and `extraction::crew_keep_hands` / `crew_keeping_issue` read
  `patch_upkeep_demand` / `herd_upkeep_demand` / `deposit_upkeep_demand`. The stamp is struck
  before a turn's build accrual and stands until the next Logistics clears it, so between turns it
  is the LAST turn's starting position: a Cultivate in flight, or a pen just completed, was quoted
  the old bill while the turn billed the new one. A herd's bill rides its head count, so a
  between-turns quote reads the herd after the next turn's regrowth:
  `fauna::herd_crew_keeping_next_turn` (`next_turns_quarry`). The take claims read
  `ClaimSources::patch` / `herd`, which step the source the same way when the reading is between
  turns. Pinned by
  `forage_cultivation::a_between_turns_quote_on_a_cultivate_in_flight_keeps_with_the_hands_the_next_turn_settles`
  and `build_turns_closed_form::a_between_turns_quote_keeps_with_the_hands_the_next_turn_settles`
  (a Tame in flight, and the turn after the pen completes).
  The published shortfall and rot still read the stamp (`*_keeping_basis`), because they judge the
  turn that ran. ⛔ **It is the turn's own split, uncontended**:
  the hands planned as if equipped, issued the tools the band holds for them
  (`prospective_keeping_issue`), the keeping struck at the rate those units give
  (`keeping_rate_from`). It was the shed's all-or-nothing reading (`keeping_need_the_band_can_arm`),
  which prices every keeper bare when the band holds fewer tools than the plan, while the turn issues
  what it has and arms that many. Reported on a lapsed Field with one hoe against a 3.9 bill: the
  sheet quoted 0.15 food at crew 4 (3.9 keeping) and the turn paid 0.32 (3.2 keeping) — and the
  take-kit claim, which reads this same function, left the turn's spare gatherers basketless; it
  pays 1.00 now and the quote says 1.00. The SHED keeps the all-or-nothing reading on purpose (it
  must never thin a hand the keeping needs). Pinned by `server::tests::
  a_lapsed_fields_quote_is_what_the_turn_pays_and_once_sown_nets_the_fields_keeping`. `fauna::herd_crew_keeping` /
  `forage::patch_crew_keeping` resolve a site's `(rung, bill)` once for every reader, and
  `fauna::crew_keep_hands` turns a crew into its keeping hands. **Every compose-sheet quote nets it**:
  the hunt crew curve's row `w` takes with `w − keep_hands(w)` (`HuntCrewCurveInputs::keeping`, which
  also moves the board's `huntUsefulWorkers`), the work-party query's local rate is struck on the
  take hands on all three webs, and the deposit curve always did (`deposit_crew_quote`). Pinned by
  `forecast_query::tests::a_kept_herds_curve_nets_the_hands_its_crew_keeps_with` and
  `work_party_caravan::a_kept_herd_inside_the_apron_is_quoted_what_its_crew_takes_after_keeping`.
- **Only the hands AT THE SOURCE keep it.** A far row's party walks out and sends porters home, so
  the arm's crew is the hands present; `SiteKeeping::at_the_source` caps the keeping at them and
  scales the work (and its wear) with it — a party still walking out keeps nothing. Found on bench
  seed 22, where a walking party paid a tended patch's whole bill with nobody there; pinned by
  `work_party_caravan::a_party_walking_out_keeps_nothing_at_the_source`. **The keepers are never the
  porters**: a party sends no porter while the hands present are no more than the row's keeping heads
  (`work-party.md` -> "A site's keepers are never porters").
- **The caravan forecast nets it the same way.** `work_party::forecast_*_caravan` take a
  `keep_hands` — the site's keeping at the row's staffed crew, read off the site as it stands
  (`fauna::crew_keep_hands` / `extraction::crew_keep_hands`, the declared climb included) — and
  every stepped turn takes with `work_party::take_hands_present`: the hands present less
  `min(present, keep_hands)`, the forecast twin of `at_the_source`. The turn, the seed and the query
  pass the one reading, so a far kept site's `netRateHome` is what its party lands after keeping.
  Pinned by
  `work_party_caravan::a_far_kept_herds_caravan_forecast_is_what_its_party_lands_after_keeping`.
- **The stamped bill and the double-pass guard are unchanged.** `upkeep_supplied` **accumulates**
  across the bands on a source and `upkeep_demanded` is stamped **first-write-wins**; a driver that
  runs `advance_labor_allocation` twice with no Logistics pass between measures a doubled supply
  against one bill, and a debug assertion panics on it. A labour-only fixture loop runs
  `forage::advance_cultivation` + `fauna::advance_husbandry` (or clears the scratch) between passes.
- **The claim's verb term** (`source_banking_its_first_work`) survives: a source about to bank its
  first work claims its keeping on the turn it has banked nothing, restricted to a build that can
  progress (`declared_build_can_progress`, which asks the rung's `head_rung_gate` fresh, pre-loop) —
  so a refused build claims no keeping.

**THE SHED** (`LaborAllocation::normalize`, `ShedFacts` / `SourceShedFacts::keeping_need`):

- **Step 3** sheds spare **Roadwork** keepers only; the retired pools have no row to shed.
- **Step 5** thins a site row only **above its keeping line** — a hand is taken only while
  `workers − 1 ≥ keeping_need` (`components::hands_above_keeping`), so a shrinking band gives up
  gatherers before it gives up keepers.
- **Step 8** (a hand below the need) takes **Roadwork** first, then a keeping hand off the least
  productive improved site row that still has two or more hands — a row's last hand is never shed
  as a keeping hand. The keeping need is priced at the bare rate when the band cannot arm it.

`LaborAllocation::upkeep_fund_mode` (`spread` / `priority`, `upkeep_mode`) now splits the
**roadwork** pool alone — `distribute_upkeep_pool` is its only caller. Retired with the food webs'
pools: `LaborTarget::{Agriculture, Husbandry, Quarrywork}`, `maintenance_shares`, the per-pool shed
facts, `settle_bands_extraction`, and the `assign_labor … agriculture|husbandry|quarrywork` tokens.
The `KitJob`s of those names stay in the equipment vocabulary (`default_kits`, the kits' `jobs`
lists).

#### The standing upkeep on the wire

`ForagePatchState` / `HerdTelemetryState` / `DepositState` each carry **`upkeepDemand`**,
**`upkeepSupplied`**, **`upkeepShortfall`**, **`upkeepWorkersNeeded`**, and — appended by
`docs/plan_site_crews.md` §4 — **`upkeepHands`** (`float`, the hands the crew spent keeping, summed
across bands) and **`upkeepToolsShort`** (`bool`, the keeping held fewer tools than it planned for).

**A row carries its OWN share: `LaborAssignment.keepHands`** (`float`, appended last). The source's
`upkeepHands` sums every band keeping the site, so a row's crew-split marks read the row's figure:
the hands **this row's** crew spent keeping this turn, written per row by the keeping fold after the
arms (`SourceYield::keep_hands`, from `site_keeping`), and the prospective split on a pre-commit seed
(`fauna::forecast_source_yield`: `workers − take_hands`). `0` on a row that keeps nothing. Viewer
scoping is the row's own. The rows on one site sum to its `upkeepHands`. Pinned by
`server::tests::two_bands_on_one_site_publish_each_rows_own_keep_hands`. **The crew curves carry the
same figure per asked crew** — `ForageCrewTakeRow.keep_hands`, `HuntCrewTakeRow.keep_hands` (proto
7) and `DepositCrewTakeRow.keep_hands` (proto 5) — pinned by
`forecast_query::tests::a_hunt_curves_keep_hands_rise_with_the_bill` and
`server::tests::a_deposit_curves_keep_hands_rise_with_the_bill`.

**`upkeepToe:[KitToeLine{itemId, required, filled}]` names which tools** — one line per tool the
site's keeping claimed this turn, the take row's `kitToe` shape. The source stamps the lines
(`upkeep_toe`, cleared on `upkeep_supplied`'s cycle) through `components::merge_keeping_tool_lines`,
**per `(faction, item)`**, summed over one people's crews. Absent where the keeping claimed no tool.
A patch whose band holds no hoes publishes `hoes required 1.8 filled 0`; the paid control reads
filled.

> ⛔ **BOTH ARE VIEWER-SCOPED — EACH VIEWER GETS ITS OWN PEOPLE'S LINES, AND THE FLAG IS READ OFF
> THEM.** A rival's lines would publish its tool stock, and the mark is a statement about the
> viewer's own crew. The capture filters on the line's `faction` (`snapshot::subsistence::
> upkeep_toe_lines`) and derives `upkeepToolsShort` from the same filtered lines
> (`viewer_keeping_tools_short`), so the two cannot disagree. **The flag used to be a per-source bool
> OR-ed across every band**, which marked a viewer short because a rival's crew was — the same leak;
> the source no longer stores a flag at all. A patch carrying lines is never a viewer-invariant row
> (`patch_row_is_viewer_invariant`), so a multi-seat memo cannot share one viewer's lines with
> another. Pinned on the encoded frame for both viewers by
> `frame_is_viewer_scoped::a_site_kept_by_two_peoples_publishes_each_viewer_only_its_own_keeping_tools`.

- **`upkeepDemand` follows `rungQuotes[animal:pen].foodYield`'s rule: always meaningful, never a sentinel.** A rung with no
  upkeep publishes an honest `0`.
- **IT ANSWERS FOR THE RUNG THE SOURCE IS ON, WHICH IS WHY A QUOTE CANNOT READ IT** — see "A price
  without the rate that eats it is not a quote" below, the pair that closes that gap.
- **`upkeepWorkersNeeded`** is `ceil(demand / PER_WORKER_OUTPUT)`, in bare keepers — the keeping's
  own count. The row's `SourceYield::workersNeeded` counts the **whole** crew needed, keeping hands
  plus take hands (`yield-forecast.md` → "`workers_needed` IS THE ROW'S WHOLE CREW").
- **The keeping line's two forecasts** (appended, `docs/plan_site_crews.md`), both in
  `upkeepWorkersNeeded`'s unit so the three read as one line (`intensification::keeping_forecast`):
  - **`upkeepWorkersAtCompletion`** (`uint`) — whole keepers once the rung **in flight** is
    finished: the same keeping basis on a clone of the source set to that rung's top. Equal to
    `upkeepWorkersNeeded` where nothing is in flight.
  - **`upkeepNextWorkerTurn`** (`int`, a **game turn**, the capture tick plus the forecast) — the
    first turn whose bill takes one more whole keeper than today's, projecting the meter along the
    in-flight leg's own pace (`BuildPace`: the leg's `starts_after` on the build's running sum and
    the build's `balance`). A turn's bill is
    struck in Logistics off the position the **previous** turn's accrual left, so the step lands
    one turn after the accrual that crosses it. **`-1`** = never within the build: nothing in
    flight, the entry is not dated (stalled, rotting, blocked), or no whole-keeper step before it
    completes.
  - The pace is the **builder's** state: a patch or herd reads it off its `build_legs` (withheld
    for a rival's build like every other leg), and a working off `DepositSource::build_pace`, which
    the chain pass stamps beside its countdown and the row reads only where the viewer's band has a
    build declared on it.
- **All six are transient per-turn scratch on the source**, stamped by `advance_labor_allocation`
  and cleared by the Logistics decay pass (`advance_cultivation` / `advance_husbandry` /
  `advance_deposits`) — exactly `buildTurnsRemaining`'s cycle, and for its reason: they describe
  *this* turn's keepers.
- **`poolCrew` / `poolToe` state `roadwork` only**, and `PopulationCohortState` carries no
  `quarrywork*` triple.
- **The four `*BuildFraction` fields and the two `*CrewNeeded` fields are off the wire.**

### THE MATERIAL HALF — a rung costs WORK **and** GOODS, on both terms

**Work was never the whole price** (`docs/plan_standing_upkeep.md` §2.7 / §4.9 item 12). `RungBuild`
gains a **material pile** beside `work_cost` and `RungUpkeep` a **material rate** beside
`work_per_turn`, both `BTreeMap<String, f32>` and both **absent ⇒ empty** — there is no `null`
spelling and no parked `0.0`, on the same rule every other dial on those records follows.

⛔ **Both records lost `Copy` for it**, and the ripple was **zero call sites**: `RungDef::build_cost`
already read `self.build.as_ref()` and every other reader was already borrowing.

- **THE PILE IS DRAWN AS THE METER CLIMBS, NEVER ON COMPLETION.** For a turn banking `accrual` into a
  leg of width `leg_width`, `wanted = pile × (accrual_in_this_leg / leg_width)` — so a rung a third
  raised has swallowed a third of its pile, and a **two-leg entry draws each leg's own rung's pile**
  over that leg's own width (`systems::labor::build_material_wants`, and the `owed` cap is what makes
  a completing turn draw only the remainder). **Decay refunds nothing**: the position falls, the rate
  falls with it, and an abandoned thing decays toward costing nothing rather than bleeding a store for
  ever.
- **THE RATE READS THE SAME `scaled_by` THE WORK TERM READS** (`RungDef::upkeep_material_demand`) —
  one rule, two currencies: a pen holding twice the herd mends twice the fence, exactly as it takes
  twice the hands. The keepers' bill interpolates on the work **built**
  (`intensification::interpolate_built`, `RungStanding::built`) on every rung, so a part-raised fence
  owes a part of its hurdles from the first panel and the whole rate the instant it closes, exactly
  as a plant rung's bill climbs with its Cultivate or Sow.
- **A SHORT STORE STALLS THE BUILD PROPORTIONALLY AND NEVER REFUSES IT.** `s = min(1, min over the
  declared goods of settled / wanted)` scales **both** the work banked and the pile drawn; the
  unbanked `(1 − s)` of the crew's output is **wasted**, which is §2.5's stated rule for an
  indivisible supplier and needs no new machinery. ⛔ **There is no affordability gate anywhere** —
  the five verbs' own was deliberately retired in §2.5, and a build the store cannot cover **stalls**,
  which is what a build whose builders walked away already does.
- ⛔ **AND THE COUNTDOWN SCALES WITH IT — a forecast and a take must not disagree.** `s` scales
  the *pace*, not just the accrual (`RungDef::build_balance` = `supply × s − rot`), so a half-covered
  build honestly reads about **twice** the turns. **A coverage of zero publishes the blocked
  sentinel** (`BuildTurns::Blocked` / `BUILD_QUEUE_BLOCKED`), because a zero-coverage *balance* is
  `−rot`, which reads `Holding` on the animal web and `Rotting` on the plant web, two different wrong
  answers for one state. **The cause it carries is `BuildGate::Materials`**
  (`BuildQuote::blocking_gate`), which exists because a store-blocked build's **rung gate still
  holds** — reading `gate` directly would publish a block with no cause, and *"staff the builders"*
  is wrong advice when the missing thing is stone. ⛔ **The coverage is the one the settlement HANDED
  the build**, never a fresh availability probe.
- **A STORE HOLDING DUST IS EMPTY** (`components::MATERIAL_DUST_UNITS`, `0.00001`). A material store is
  fixed-point micro-units, and a debit rounded through `f32` can leave one micro-unit (`0.000001`)
  that a later move then parks on a band. Read as stock it paid a build a sliver: coverage `1e-6 / wanted`
  and a countdown of millions of turns (2,101,109 on a live pen) in place of "no hurdles". Two seams
  close it: every `LocalStore` debit (`take_material`, `take_material_batches`, `take_material_batch`)
  removes a batch it leaves under the line, and `settle_scarce_material_store` (the only entry to the
  material settlement, upkeep and build alike) settles a holding or a payment under the line to
  nothing, so the coverage is exactly zero and `BuildQuote::turns` / `blocking_gate` publish
  `Blocked` / `materials`. A deposit is never swept: a rate below the line accumulates toward a whole
  unit. A build whose store holds only dust is blocked for materials rather than dated in millions of turns.
- **THE STORE IS SPLIT BY `settle_scarce_store`, AND `SourcePriority` IS THE ONLY ORDERING.** One pass
  per band per material id, before the assignment loop, with **both accounts bidding at once**: every
  source's upkeep rate and every declared build's pile — **whether it climbs a rung or widens a
  pen**, since a ring is a pen build and draws `animal:pen`'s own pile through the same
  `build_material_wants` (`husbandry.md` → "THE PEN COSTS HURDLES TOO"). `upkeep_mode` is **not read** — the rank is the
  player's per-row answer, the mode exists for a *pool* that has none, and reading both would let a
  row marked `High` starve with nothing on screen saying why. `core_sim/tests/pen_material_priority.rs`
  sweeps the three arrangements `pen_feed_priority.rs` does, and for its reason: a positional draw
  passes the first one.
- ⛔ **AND THE `⌃` TRACK NEEDS A PER-RUNG QUOTE, WHICH THE STAMP CANNOT GIVE IT.** The track's third
  aside prices the rung it is **offering** — *"then 1.00 work · 0.05 hurdles a turn to hold"* — so it
  reads the material twin of the existing `*UpkeepDemand` pre-commit pair:
  `rungQuotes[plant:tended].upkeepMaterialDemand` / `rungQuotes[plant:farm].upkeepMaterialDemand` on the patch row,
  `rungQuotes[animal:pastoral].upkeepMaterialDemand` / `rungQuotes[animal:pen].upkeepMaterialDemand` on the herd row.
  **It is the rung's own rate at the source's own scale, resolved LIVE — never the stamp.** The two
  answer different questions and *disagree* on a source mid-climb, exactly as the work pair does: one
  says what you were **billed**, the other what this **rung** costs. **Without it the material half of
  that aside is unreachable in play**: `animal:pen` is the top of its branch so no track opens on a
  penned herd, and a **pastoral** herd — the only source the Pen rung is ever offered from — stands on
  a rung declaring no material, so its stamped bill is empty on exactly the row the player is
  deciding on. `core_sim/tests/rung_material_quote.rs` drives that case.
- ⛔ **A ROW THE ASSIGNMENT LOOP WILL NOT REACH BIDS FOR NOTHING.** An arm that `continue`s skips
  **past** `apply_material_keeping`, so a claim settled for that row reserves goods nothing ever
  spends and the source that *is* worked is judged short by the difference: the neglect counter, the
  decay fraction and the shed, for a shortage it did not cause. `settle_material_upkeep` and
  `settle_pen_hay` read one rule, `systems::labor::BandReach`, because two copies of it are two
  rules. **Distance is no longer one of its questions** — a far source posts a work party and is
  worked wherever it stands (`.claude/rules/core_sim/work-party.md`), so the surviving case is a
  herd the registry no longer carries, which is what
  `a_pen_whose_herd_is_gone_reserves_nothing_from_the_store` drives.
- ⛔ **THE COUNTDOWN SCALES BY THE *BUILD'S* COVERAGE, NEVER THE BAND'S.** The settlement strikes
  each build's material want against that build alone, so a build's span is untouched by what
  another build's shelf holds. Every rung arm passes `entry_material_coverage`, `accrue_field`'s
  included: handing a `sow` — a rung declaring no material at all — the band-wide figure doubled its
  span behind a half-stocked pen.
- **THE BAND'S LEDGER IS `need` / `income` / `store`, and the income has TWO HALVES.**
  `LaborAllocation::last_material_need` is the summed bill (the sim sums it, because herd rows are
  fog-filtered and a client-side total would silently drop a pen out of sight); `last_material_income`
  is only the **credited take**. A bench is not a source row and deposits nothing until its meter
  crosses, so its forward rate joins through **`LaborAllocation::material_income`** — the one producer
  the wire's `materialUpkeepIncome` row and `announce_material_shortfall`'s *"X is running out"* Alert
  both read. On the shipped roster `hurdles` have **no producer but a bench**, so an Alert struck on
  the take alone sees zero income for ever, calls the whole pen bill a gap, and fires for every band
  that keeps a pen — including one whose bench out-produces its pens. The gate on the bench half is
  `crafting.md` → "A bench that can draw nothing promises nothing".
- **THE BILL IS STAMPED, on `ForagePatch::upkeep_materials_demanded` / `Herd::upkeep_materials_demanded`.**
  The material demand interpolates on the same moving position and crosses the same
  Population→Logistics carry, so a re-derived live value judges a settled supply against a bill nobody
  was handed — the *"a fully-staffed band bleeds ~0.03 work/turn for ever while re-arming its grace
  every turn"* defect, restated in a second currency. **The turn a fence closes is where the two part
  company**, and it is what
  `the_turn_a_fence_closes_is_judged_against_the_bill_the_keepers_were_handed` pins.

> #### ⛔ ONE COUNTER, ONE GRACE, AND THE **WORST** FRACTION — the amounts are never summed
>
> A shortfall of *either* kind trips the rung's **existing** `upkeep.grace_turns` and the **same**
> `neglect_turns`. There is no second counter and no second grace: a second dial is one free to
> disagree with the first.
>
> ```text
> fraction = max( shortfall_fraction(work),  max over the declared goods of shortfall_fraction(goodᵢ) )
> ```
>
> **Summing the two demands into one pair is the papering-over this rule exists to forbid**: a full
> store would cover a band's missing hands and a fully-staffed keeping would cover an empty store.
> Taking the **worst** keeps them separate and needs **no new dial** — fully staffed with no hurdles
> rots at the hurdles' rate, hurdles in hand with no hands rots at the hands' rate, short of both rots
> at the worse. `intensification::keeping_shortfall_fraction` / `keeping_is_short` are the one home of
> both, read by `forage::advance_cultivation` and by `fauna::uncontained_overage` — so **no new
> penalty**: `upkeep_decay`, the position drop and `shed_uncontained_animals` are all reached exactly
> as they are today, with a fraction that can now come from a good.

**Validated** — `validate_build` / `validate_upkeep` bound every declared amount finite and `> 0`
through the one `validate_material_amounts` (a parked `0.0` reads like a live dial while meaning
*"none"*, and the config already says *"none"* by saying nothing); `validate_upkeep_climbs` applies
the **same monotonicity rule per material id**, comparing only adjacent rungs that share a `scaled_by`
and treating an absent id as `0.0` — **in both directions**, because dropping an id the rung below
names is that negative delta written by omission. And **`LadderConfig::validate_against_materials`**
resolves every named id against the materials table at boot, on
`EquipmentConfig::validate_against_materials`' own pattern: `validate` runs inside `from_json_str` and
a `LadderConfig` holds no materials table, so a rung naming `hurdels` would otherwise parse, validate,
and then be raised and held for free for ever.

**Shipped declarers: `animal:pen`, and nothing else** — `hurdles` `6.0` on the pile and `0.05` per
keeper-load on the rate. Both plant rungs and `animal:pastoral` name none, so every plant reading is
byte-identical; the two `wild` rungs have no block to put one on.


### Counting a material by its quality — `counts_by` and `material_counting`

A rung's `build` / `upkeep` may carry `counts_by: { material: axis }` beside `materials`. A material
named there is owed and drawn in **standard panels**: one unit reading `r` on the axis covers
`max(r, floor_reading) / standard_reading` panels of the declared amount. **Absent means a plain
count**, so only the pen's hurdles use it (build: `span`, upkeep: `stoutness`).

- **Settlement:** claims are panels, the store is units. `settle_material_upkeep` splits the store
  with the average cover on each claim's own axis (`counted_average`, `panels_of`), then **settles
  on what a draw actually takes**: on a mixed-quality pile it replays the turn's own draw order
  (every build, then each source's keeping in assignment order) against a copy of the store with
  `take_material_cover` and pays each claim the panels that drew (a claim drawn in full is paid
  exactly what it asked). The real spend repeats the same draw, so published paid equals what left
  the store. A plain pile (cover equals count) skips the replay and is bit-identical.
- **On hand:** `LadderConfig::on_hand_for_want(store, id, build)` is the one way to compare a store
  to a want (panels for a counted id, units otherwise).
- **Spend:** `LocalStore::take_material_cover` takes panels worst-first on the counting axis,
  partial on the last batch, with `take_material`'s dust rule. A plain-count material still takes
  `take_material_batches`.
- **Bit-identical at the reference:** the cover is `scalar(reading) / scalar(standard)` in fixed
  point, so a store reading the standard is exactly one panel a unit.
- **Validation:** `standard_reading` finite `> 0`; `floor_reading` finite, `> 0` and `<= standard`
  (a zero floor would make a worthless unit cost infinitely many); `validate_against_materials`
  requires each `counts_by` id to be in the same block's `materials` and the axis to be one the
  material declares. `validate` refuses two rungs counting one material by different axes on the same side.

| Config | Default | Meaning |
|---|---|---|
| `material_counting.standard_reading` | 0.6 | the reading the declared amounts are priced at (a hide hurdle's fixed pair) |
| `material_counting.floor_reading` | 0.05 | the lowest a unit counts at |
| `rungs[].build.counts_by` / `upkeep.counts_by` | pen: `span` / `stoutness` | axis a material is counted by |

### The knowledge pattern — practise rung N, unlock rung N+1

**The one rule** (`docs/plan_intensification_ladder.md` §4, slice 4): **working a source teaches the
knowledge of its *lesson rung*, which is the rung it is RAISING once work is banked on it and the rung
it HOLDS otherwise** (`RungStanding::lesson_rung`, the one producer; it asks `banked`, never `credit`,
because `animal:pen` is `on_completion` and its credit is pinned at zero). "Practising rung N" means
*working a source that stands on rung N* — **not** *"using rung N's verb"* — and a source mid-climb
has already started practising the rung it is climbing. So the **same hunt** teaches **Herding** on a
wild herd and **Penning** on a tamed one, **and on a herd mid-`Tame`** (work banked on
`animal:pastoral`): *you learn herding by managing wild herds, penning by managing tamed ones*. The
rule is uniform across every branch (a patch mid-`Cultivate` teaches Seed Selection, a working
mid-climb the next lesson). Nothing is lost by it: a rung can only be raised once its
`unlock_knowledge` is known, and that is exactly what the held rung teaches. The shedding order's
*"is this row still teaching"* test and the deposit arm's site gate read the same seam, so no reading
names a lesson the turn does not credit.

**`RungDef::knowledge_accrual(floor, eligible, knowledge)` is THE earn seam** — the twin of
`build_accrual`: the rung names the lesson **and how much of it**, the caller credits the ledger. It
replaced the two hard-coded per-web `Sustain && Thriving → <ID>` branches, so `earns_knowledge` went
from declarative (slice 2) to live, for **every** rung including the wild ones. Callers resolve the
rung via `RungStanding::lesson_rung` (off `Herd::standing` / `ForagePatch::standing`), read once per source in
`advance_labor_allocation`'s Hunt/Forage arms and credited through the one
`systems::labor::credit_rung_lesson` helper **inside each rung branch** — the amount is only knowable
once the source's own branch is reached — a Field and a pen answer `eligible` differently from a wild
stand — so the single pre-branch call the slice-4 shape used could not survive.

#### A LESSON COSTS PRACTICE — and practice is NOT work

**The build half prices a job in work units; the lesson half is the same inversion in a deliberately
SEPARATE currency** (`docs/plan_unit_costed_work.md` §2), and **naming them apart is what stops anyone
adding them**:

```text
practice_this_turn = learn_rate × learn_multiplier(floor)   // per SOURCE per turn, NOT per worker
ledger_credit      = practice_this_turn / lesson_cost        // the ledger stays 0..1
```

| | **work units** | **practice units** |
|---|---|---|
| earned by | a **worker-turn** on the source | a **turn** the source is worked |
| scales with hands? | **yes** — that is what the build arc is for | **no** |
| scaled by the floor? | yes (`learn_multiplier`) | yes (`learn_multiplier`) |
| tools contribute? | yes | no |
| spent on | a per-source build meter | the faction knowledge ledger |

> **LEARNING MUST NOT SCALE WITH HANDS, and that is a rule rather than an omission.** Knowledge is
> faction-level and credited **once per source per turn** (`credit_rung_lesson`), so a per-worker rate
> would let a faction learn ten times faster by piling hands onto one patch — the build arc's no-cap
> decision *without* the opportunity-cost brake that justifies it, since a second lesson costs nothing
> extra. **You learn by watching the practice, not by counting the hands doing it.**
> `RungDef::knowledge_accrual` therefore takes no `workers` argument at all, where
> `build_accrual` does; the asymmetry is pinned by
> `a_lesson_is_paid_per_worked_turn_while_a_build_is_paid_per_worker`.

- **THE LEDGER STAYS NORMALIZED — the cost is a DIVISOR at the seam.**
  `DiscoveryProgressLedger::add_progress` clamps to `1.0` and is shared with great discoveries,
  espionage and the start profiles, so widening its unit would be a large blast radius for no gain.
  `knowledge.completion_threshold` stays the ledger bar, the wire's `IntensificationKnowledgeState`
  fields stay `0..1`, and the per-knowledge cost divides inside
  **`LadderKnowledge::ledger_credit`** — the one place `practice / lesson_cost` lives, so a bench and a
  rung cannot come to disagree about what a lesson costs.
- **`lesson_costs` is keyed by the KNOWLEDGE, not by the rung that teaches it**, because that is
  whose property the cost is: a knowledge can in principle be taught by more than one rung, and a
  **craft is taught by no rung at all**, so hanging the number off a rung record would make the same
  lesson cost two different things depending on where it was practised.

Three rules ride the seam:
- **Restraint is a RATE, not a predicate** (§4.2 as amended by `docs/plan_harvest_floor.md` §3). The
  practice is `knowledge.learn_rate × learn_multiplier(floor)`, so a crew that leaves more
  standing learns faster *in proportion*, with the food peak at ×1.0. It replaced a **step** at the
  peak (`components::floor_teaches`, now deleted): "teaches / does not teach" is not a question the
  model can answer any more. Non-degenerate at both ends — `floor = 0` strips the source and learns
  nothing because the rate is zero; `floor = 1.0` leaves it all standing and learns nothing because
  nothing is above the floor. A floor just *under* `1.0` on a full source therefore learns at nearly
  **×2 while taking almost nothing**: that is the trade the dial exists to offer taken to its limit,
  it self-limits (the source has to stand above the floor at all), and it is not a defect.
- **`eligible` is the caller's composed gate, and it carries the WORK PREDICATE** —
  `systems::labor::crew_is_working_the_source`, which asks whether anything stands above this
  assignment's floor. That replaced the `EcologyPhase::Thriving` term both earn sites used to carry.
  > **It is the escapement ROOM, in biomass, read pre-take and pre-quantisation — not `take > 0`.**
  > On plants the two coincide (a gather is continuous). On animals they do not, and the difference is
  > an artifact: `quantise_animal_take` rounds to whole animals, so a herd whose room is 60 biomass
  > against an 80-unit body hands over nothing this turn while the crew tracks, culls and handles it
  > exactly as before. Reading `AnimalTake::killed == 0` as *"not working"* would make the learning and
  > build rates depend on **`body_mass`** — big-bodied species pacing several times slower for a reason
  > nobody designed. The room still separates the two cases the gate exists for: *at or below your
  > floor, you are watching* (room `0`) from *surplus not yet banked into a whole body* (room `> 0`).
  **A rung-3 managed source is the exception**: a Field and a pen are *tended* and are never drawn
  down, so there is no escapement room to ask about and no floor the keeper chose. Both go through
  `systems::labor::credit_managed_rung_lesson`, which states that fact once — the lesson runs at the
  food peak (where `learn_multiplier` is `×1.0`) and the keeper is always working — instead of two
  named constants passed positionally at four call sites.
- **The two webs learn separately** (§4.2) — free, not enforced: the lesson is read off the source's
  own rung, and a rung belongs to exactly one branch, so a hunt can only ever reach an `animal`
  knowledge. A master rancher isn't automatically a farmer.

**The gate.** `intensification::knows(ledger, faction, discovery, threshold)` is **THE** knowledge
check — it retired the five inlined `get_progress(faction, ID) >= threshold` spellings (both labor
arms, the `cultivate`/`corral` assignment validators, and `extend_pen`), and the `tame` validator + the
`Tame` labor arm were built on it from the start. `threshold` stays a parameter to keep the helper a
pure comparison, but **there is now exactly one value any caller passes**: the ladder's
`knowledge.completion_threshold`. Every gate resolves its discovery off the **rung record**
(`unlock_discovery_id()`), never a hard-coded id, so a gate cannot drift from the rung the labor arm
accrues against.

**The dials are the ladder's** (`knowledge.learn_rate` **1.0** / per-knowledge `lesson_costs`
**40 / 80 / 160** by position in the knowledge-screen row / `completion_threshold` **1.0** → 40, 80 or
160 turns per lesson, each step up a row twice the practice of the one before; the two road lessons
are that price in tile-turns, `roadbuilding` 200 and `paving` 400, because a connection is credited
per tile — `routes.md` → "WHAT CREDITS THE LESSON"). They **moved here
from the two identical per-web copies** (`labor_config`'s `forage.cultivation`, `fauna_config`'s
`husbandry`) once the earn path became one seam: a number that paces *both* webs belongs to the
ladder, exactly like the build dials. `LadderConfig::validate` states each bound **once** for both
webs — `learn_rate > 0` and finite (else the ladder silently freezes at rung 1), every `lesson_cost`
`> 0` and finite (a free lesson is known before it is learned, so every gate it holds is open on turn
1), and `0 < completion_threshold <= 1` (at `0` every gate is open on turn 1, above `1` no gate can
ever open since the ledger clamps to `1.0`).

> **EVERY LESSON THE SIM CAN TEACH MUST BE PRICED, and a missing entry is a LOAD FAILURE.**
> `validate_lesson_cost_coverage` walks every rung's `earns_knowledge` *and*
> `crafting::CRAFTS_WITH_A_DISCOVERY`, so a knowledge with no `lesson_costs` entry refuses to load
> rather than being paced by whatever a fallback happened to be — a number nobody chose, on a
> knowledge nobody could find the dial for, which is the parked-`0` failure mode in a new costume.
> Both readers (`knowledge_accrual`, `credit_craft_lesson`) therefore treat the map as total.
>
> **Contact is the third teacher, and its coverage is checked at boot, not by `validate`.** The
> knowledge rider (`knowledge_contact.rs`, `connections.md` → "Knowledge is the third rider") can
> teach **every tag in `start_profile_knowledge_tags.json`**, so `TeachableLessons::resolve` refuses a
> tag the ladder does not price and `build_headless_app` panics on it — a cross-file check, because
> the ladder's own `validate` cannot see the tag table. So a tag no rung and no bench teaches still
> carries a cost: contact can teach it, and it is priced like every other lesson rather than
> defaulted.
>
> **Rot is the fourth teacher, and `validate` checks it too.** Larder rot teaches `storage`, paced by
> the sibling dial `storage_lesson_rot_turns`: rot equal to that many turns of the band's own need
> is one full turn of practice, capped there. Food eaten after it had been kept at least
> `storage_kept_age_turns` (2) turns teaches it too, at `storage_kept_weight` (0.25) of rot's pace
> against the same full turn; the two sum, capped at one full turn. `validate` requires the age to
> be at least 1 and the weight finite, above 0 and at most 1. `validate_lesson_cost_coverage` requires its price
> beside the rung and craft names. `campaign.md` → "Rot teaches storage" owns the mechanism.
>
> **The spread (issue #556):** the first knowledge in a row costs 40, the second 80, the third 160; the two road lessons are that price in tile-turns (`roadbuilding` 200, `paving` 400).

**A fourth dial sits beside them, and it is a sibling rather than a reading**:
`craft_lesson_per_item` (**4.0** practice units, so `40 / 4` → 10 items per craft) paces the **crafts**
(`crafting.md`), which are earned per *item completed at a bench* rather than per turn worked. It is
here for the same reason the others are — every knowledge pace in the game is tuned in one file — and
it is a separate number because there is no floor to scale it by and no turn to charge it on. **It
moved with the currency rather than being left alone**: as `lesson_per_crafted_item` `0.2` it was a
fraction of a normalized threshold, and leaving it that way while its sibling became a cost is
precisely the drift the slice-4 consolidation existed to prevent. The three **crafts** are not rungs:
nothing in this file earns them, and `discovery_id_for` reaches them only by delegating to
`crafting::craft_discovery_id`, so a knowledge with no rung is still nameable by a start profile and
by a config — and, since this slice, is still **priced** by one.

**The pacing consequence — measured** (`fauna_husbandry::the_full_wild_to_pen_climb_is_paced_by_practising_each_rung`,
Wild Boar, on that fixture's herd): a pen is **Herding** (40) → `Tame` (21, with **Penning learned
during it**) → Penning's remaining 60 → `Corral` (17) = **138 turns**. The Penning lesson (80)
**overlaps** the Tame instead of following it: run serially (Penning only once the Tame is finished)
the same fixture is 158 turns, the Tame's 21 turns longer. Penning is still a full lesson of practice and still gates `Corral`; what
moved is when its clock starts. **Intended** — one knowledge per transition, and you cannot skip a
rung you have not practised, but the practice of rung N+1 begins as soon as work is banked on it.

> **The two BUILD legs collapsed from ~32 and ~25 turns once improvements were priced in work**
> (`docs/plan_unit_costed_work.md` §1.2), and the climb is now emphatically **knowledge-paced**: the
> lessons are crew-blind (credited once per source per turn) while a build's turns are
> `work_cost / crew output`, and an animal build's crew is the herd's own `herders_needed` — a real
> boar herd wants enough keepers to clear a 62.5-unit `Tame` in a handful of turns. **Under-crewing
> it to slow the build down is not available**: an under-herded flock *sheds*, so the keeper crew
> belongs to the herd rather than to the player. That is the accepted consequence of removing the
> crew cap, not a regression — the rung was **crew-blind** before, taking 25 turns whether two hands
> or twenty worked the herd.

### ONE POSITION ON THE LADDER — `RungStanding` is the sole producer of "where is this source"

**A source's place on its branch is one number, in cumulative work units** (`docs/plan_standing_upkeep.md`
§2.8/§4.10): `plant:tended` runs 0 → 50 and `plant:farm` 50 → 140, each rung's span being its own
`build.work_cost`. `intensification::RungStanding::at(ladder, branch, position)` resolves it by walking
the coded climb (the branch root then `LadderConfig::above_id`, which
`the_coded_climb_matches_the_shipped_ladders_own_order` pins against the records' own `order`) and
answers three fields: `held` (the highest rung whose meter is **full** — what the source is entitled to
in full), `raising` (the rung being worked, `None` at the top of a branch), and `credit` (how far into
it, `0.0..=1.0`).

- **`RungStanding::arrived_at(rung)` is the LADDER-FREE standing a QUOTE is struck at** — `held = rung`,
  no credit, so `interpolate` answers exactly that rung's value. It exists so a build can advertise
  what it is heading for **through the same expression that computes the live reading**, rather than a
  second formula that agrees today: `patch_capacity_at` and `ecological_carrying_capacity` are each
  called twice, once at the source's live standing and once at `arrived_at(destination)`, and the
  answer is published as `buildDestinationCapacity`. A test runs the build to completion and asserts
  the delivered capacity **is** the number that was advertised, which makes it a promise rather than
  an estimate. See `graze.md` → the one `K` seam.
- **⛔ NO CALL SITE MAY RE-DERIVE A STANDING FROM A METER.** Two seams answering one question is the
  shape that has already produced three "the two disagree" defects in this arc; the resolution has one
  home so it can have one answer.
- **THE POSITION IS SNAPPED ONTO A RUNG BOUNDARY IT IS WITHIN `f32` ROUND-OFF OF.** The position is one
  `f32` that accruals add to and decays subtract from, and a rot that does not divide a span evenly
  (any partial keeping makes the bleed `shortfall_fraction × per_turn`) leaves the last step a few ULPs
  under the rung it was rotting back to; `RungStanding::at` holds a rung at `position >= boundary`, so
  that would flip `is_cultivated()` / the herd's held rung and announce a loss. Every position mutator
  (`ForagePatch`, `Herd`, `WorkingSource::set_ladder_position`) passes the candidate through
  `intensification::snap_to_rung_boundary(ladder, branch, position, cost_at)` first, with the source's
  own `cost_at` resolver (a Sow's per-patch multiplier, a species' taming multiplier). The window is
  `boundary × f32::EPSILON × BOUNDARY_ROUND_OFF_ULPS` (**16** ULPs; a 50-turn bleed through a Field was
  measured 7 ULPs short), in both directions, never below `RUNG_UNSTARTED`. The guard against swallowing
  a real loss is a test: the window is at least 10× below `SMALLEST_REAL_BLEED_FRACTION` (1%) of the
  smallest shipped `meter_decay.per_turn` at every plant boundary.
- **A full rung is never reported as `credit == 1.0`** — the walk moves it into `held` and starts the
  next one at `NO_RUNG_CREDIT`. That is what makes *"a rung is offered only when the one below is at
  100%"* a statement about `held` rather than a float comparison somebody has to get right.
- **A rung with no `build` is the FLOOR, not a step.** Both `wild` rungs cost nothing to reach, so a
  position of `RUNG_UNSTARTED` **holds** `wild` and is raising the rung above it at zero credit.
- **`partial_credit` is honoured exactly once, here.** An `on_completion` rung in flight reports
  `NO_RUNG_CREDIT` at every position short of full, so no consumer of a standing ever learns that
  rung is different — which is what keeps the flag from becoming a special case scattered across the
  payout sites.
- **`RungStanding::banked` is how you ask *"is there work on this rung"* — `credit` CANNOT answer it.**
  The two questions look identical and are not: `credit` is *what the part-built rung is worth*, which
  `on_completion` pins to `NO_RUNG_CREDIT` by construction, while `banked` is *how much work has been
  put into it*, which is true of a half-raised pen and a half-sown Field alike. Testing
  `standing.credit > NO_RUNG_CREDIT_HELD` on an `on_completion` rung is therefore **dead code that
  reads as live** — `herd_build_verb`'s `AnimalPen` arm was exactly that, and its stated invariant
  (*"a pen with work on it governs"*) was unenforced: a herd with real work on `animal:pen` and no
  declared build fell through and reported **no verb at all**, where the retired
  `corral_progress > RUNG_UNSTARTED` walk answered `Corral`. `NO_RUNG_WORK_BANKED` is the sentinel.

#### ⛔ A RUNG'S METER IS A **PUBLICATION** OF THE STANDING, NOT A SECOND READING OF IT

`intensification::rung_work_done(standing, rung, position, span)` is the one expression both webs'
meters come from (`forage::patch_rung_work_done`, `Herd::rung_work_done`), and every `0..1` fraction
on the wire is `build_fraction` of it. **A rung the standing HOLDS reads its full `width`, full
stop**; below that it is `position − base` clamped into the span.

**Asking `held` is the fix; a tolerance is not.** The accrual caps the position at `base + width`
and `RungStanding::at` calls the rung complete at that same sum — but `fl(base + width) − base` is
**not** `width` whenever that addition rounds, so a meter derived by subtraction is a rival answer to
`is_field()` and can contradict it. It did: a completed Field published `0.99999994`, the client's
percent readout **floors**, and the tile card read *"Field 99%"* beside a `⌃` offering to build the
Field the patch was already standing on. **Roughly two prices in five round**, in *both* directions
(measured over the legal Sow multiplier span: 37 773 low, 37 766 high, of 200 001 samples) — so a
one-sided epsilon would be both a second tolerance to keep in sync and wrong half the time. The clamp
to `width` had been quietly absorbing the *high* half all along, which is why only one direction ever
shipped.

- **It bites where `base` is non-zero AND the price is per-source** — `plant:farm` (base = the
  tended rung's width, width = this patch's quoted Sow price) and `animal:pen` (base = this herd's
  taming price). A branch's **first** investment rung has `base == 0`, where `fl(0 + w) − 0` is `w`
  exactly, so `rungQuotes[plant:tended].progress` and `domestication` were never affected.
- **The animal twin is LATENT, not live.** Every `taming_cost_multiplier` in the shipped roster
  (`1.0`, `1.25`, `2.0`, `5.0`) makes `50 × m` exactly representable, so no pen has ever mis-read —
  but the dial is validated only as *positive and finite*, and 29% of the values in the roster's own
  `1.0 … 5.0` span would trigger it. Retune one species to `1.06` and a closed pen reads 99%.
- **`RungStanding::credit` and `::banked` are safe and stay as they are.** Both are read only on the
  rung being **raised**, where `position < base + width` holds by construction; nothing in the sim
  compares either against a full rung (`credit` feeds `interpolate`; `banked` is tested against
  `NO_RUNG_WORK_BANKED`), so neither is a completion verdict that could disagree with one.
- **`build_turns_remaining` and the `-1 … -4` sentinels were never affected** — a `0` remainder and
  a one-ULP remainder both answer *finishes in one turn*, and *no estimate* comes from a stalled
  crew rather than from the meter.
- **`head_build_legs` WAS affected and is fixed by the same seam** — it lays `owed = width − done`
  per leg, so a held rung owing one ULP entered the material draw as a live leg. `patch_build_legs`
  was already safe: it spells `base + width − position`, the *same* expression the cap and the
  completion test use.
- **The client's repair path loses its only live trigger.** `SourceForecast.rung_needs_repair` is
  *achieved AND `0 < meter < 1`*, which "THE GAP THIS FIXED IS GONE RATHER THAN BRIDGED" (below)
  already made unreachable in the sim — a position below a rung's top simply is not that rung. The
  float artifact was manufacturing that state anyway. With the meter published from the verdict it
  answers `false` for every state the sim can emit, on both webs.

#### The delta form: `interpolate` states it, and validation guards it

`intensification::interpolate(&standing, value_at)` is `held + credit × (value_at(raising) − held)`.
**The config keeps stating ABSOLUTES** — *a Field pays 3.50, a Tended patch 1.20* — and the delta is
derived in this one function, so the numbers stay readable and nothing is restated in a second form. A
Field at 40% is a whole Tended patch plus 40% of the Field's own extra.

- **The result is deliberately NOT clamped to the held rung's value.** That ordering is wanted for
  payouts and upkeep demands — and it is enforced in `LadderConfig::validate` where a violation is a
  *config* fault — but some interpolated quantities are **better when lower** (the animal escape
  fraction runs pen `0.10` below pastoral `0.25`), and a runtime clamp would break those silently.
> #### `animal:pen` IS `on_completion` ON PURPOSE, AND IT IS NOT AN INCONSISTENCY
>
> The payouts that need a closed fence — the regrowth gain, the density gain on `K`, the escape
> fraction, hay, fixed movement, the unbounded carry — and **the pen's own keeping bill** all read
> `is_corralled()`, a stored fact set when the fence closes, so `credit` is pinned to zero until then.
> A half-sown Field genuinely has half a crop in the ground, so `plant:farm` is `continuous`. Two
> different facts, one grammar.
>
> **Handling is the exception, and it reads `RungStanding::built`, not `credit`.** `built` is the share
> of the raising rung's job banked whatever the rung's mode (`banked ÷ width`, stamped in
> `RungStanding::at`, `SAVE_FORMAT_VERSION` 67), and a herd's reach, retreat, the fight's softness and
> the share of what stays that is slaughtered all grow with it on both animal rungs - the Tame and the
> pen. A flag that switched `partial_credit` would also have interpolated `K`, hay and movement, so the
> handling terms read the banked work directly. `husbandry.md` → "HANDLING GROWS WITH THE BUILD" owns
> the animal half.

- **BOTH WEBS ARE ON IT.** `ForagePatch` and `Herd` each carry one `ladder_position` and a stamped
  `standing` (below); the retired per-rung meters — `cultivation_progress` / `field_progress` on the
  plant side, `domestication_progress` / `corral_progress` on the animal one, each with its own
  stamped `*_cost` — are **gone**, and `animal:pen`'s `on_completion` is live. `retain_fraction` is
  **deleted on both webs** — the animal rungs never declared one.

#### The storage: ONE position, and a STAMPED standing beside it

`ForagePatch::ladder_position` and `Herd::ladder_position` are authoritative and **private**; the
`standing` beside each is derived from it and re-stamped on every write. `cultivation_progress` /
`field_progress` and `domestication_progress` / `corral_progress`, with their stamped companions
(`*_cost`, `*_retain_bar`), are **gone**.

- **⛔ THE ONLY WAY TO MOVE THE POSITION IS `set_ladder_position(position, ladder)`**, which writes
  both fields together. There is no public mutator for the position alone, so the pair cannot be
  half-written — this arc has shipped three "two seams answered one question and drifted" defects and
  a hand-updatable cache would have been the fourth.
- **The standing is STORED rather than resolved on demand because the readers hold no config.**
  `is_cultivated()` has ~a hundred call sites and the rate seams run on paths that carry no
  `LadderConfig` — which is exactly why the retired `standing_rung` was written ladder-free. Stamping
  is what lets the predicates keep their signatures while the *boundaries* come from live config.
- **`is_cultivated()` is `held >= plant:tended`, `is_field()` is `held == plant:farm`.** Same
  signatures, same call sites. `cultivation_meter_full` / `field_meter_full` are **retired**: they
  differed from these only by the retention bar, and with the bar gone *achieved* and *its meter is
  full* are one fact again. `validate_cultivate` / `validate_sow` ask `is_cultivated()` /
  `is_field()` accordingly.
- **The accrual is capped at the rung being raised, in BOTH directions** — `ForagePatch::accrue_rung`
  and the two verb-specific arms bank only while that verb's rung is the one in flight. A Cultivate
  crew's surplus may not run on into the Field, and a Sow may not implicitly finish the tended ground
  beneath: §2.8 rule 1, which is what keeps every unit of work priced at the kit that did it.
- **The decay is one call and the unwind is arithmetic.** `decay_ladder` drops the position; because
  the Field's range sits above the tended rung's, the Field is consumed first and the ground beneath
  is untouched until it is gone. The newest-first rule `advance_cultivation` used to spell out is now
  a property of the number, and `decay_ladder` returns *the rung this call took the patch out of* so
  the feed line still rides the edge.
- **`patch_at_risk_cost` IS the position** — *"what did this cost me"* answered directly. It used to
  read the at-risk meter's *stamped* cost so a rotting source would not slide down the `Priority`
  order as it started needing hands; that hazard is accepted, because a rotted source really is worth
  less and there is no stamped cost left to prefer.
- **The wire is unchanged in shape.** `rungQuotes[plant:tended].progress` / `rungQuotes[plant:farm].progress` and the `*WorkDone`
  pair are the position clamped into each rung's own span (`forage::patch_rung_work_done`) over that
  rung's live cost. **`patch_rung_work_done` is a READOUT** — nothing in the sim branches on it.

#### Two seams collapsed, and one was ADDED for the carry

- **`forage::patch_keeping_meter` is retired.** It answered *which of the two meters* this turn's
  keeping spoke for, and there is one meter now. Its two jobs split: **how much** is
  `patch_upkeep_demand`, which interpolates and takes no verb, and **does this claim at all** is
  `forage::patch_claims_keeping`, which keeps the verb term for the one-turn carry.
- **`ForagePatch::upkeep_demanded` is the new one, and it closes a defect the interpolation created.**
  The supply is stamped in Population and judged by the next Logistics pass; while the demand was the
  rung's flat rate that carry was exact, but an interpolated demand is a **moving target** — the build
  banks work between the stamp and the judgement, so the pass reads a bill above the one the keepers
  were handed. Measured on a band with three builds declared and its keeping fully staffed, that gap bled
  **~0.03 work a turn** off the very meter it was funding: a permanent shortfall on a correctly-played
  band, which also re-armed `neglect_turns` every turn so the wire counted down a grace that could
  never reset. `forage::patch_keeping_basis` is the one seam the decay pass, the published shortfall,
  the published rot **and the published worker count** all read — the stamped bill where a band
  answered, the live demand where none did (an abandoned patch, whose whole bill is genuinely unmet).
  > **⛔ THE FIRST BAND TO REACH THE SOURCE WRITES THE BILL, AND THE REST ARE JUDGED AGAINST IT.**
  > The stamp is `if upkeep_demanded.is_none()` rather than an assignment, because *"the demand is
  > per-source, so every band writes the same number"* is **false**: the build accrual runs inside
  > each band's own arm, so the position — and therefore the interpolated demand — moves **between**
  > band visits. Last-write-wins reopened the very defect this field closes, in band-visit order. The
  > reproducing case is not two bands but a **third band reached after the accrual that supplies
  > nothing** — a band merely holding the ground — which overwrote the bill with the risen demand
  > while the keeper had been billed at the earlier position. Pinned in both visit orders by
  > `forage_cultivation::every_band_on_one_patch_is_judged_against_one_bill_in_either_visit_order`.
- **`RungDef::meter_rot_against(demand, ..)` exists for the same reason**: `meter_rot` computes the
  demand from the rung's own rate, which is not what an interpolated web was billed.
- **`upkeepDemand` on the wire is the BILL** (`patch_keeping_basis`), so the published trio satisfies
  `demand − supplied == shortfall`. The *live* cost of holding a rung a player is composing against
  is the `<rung>UpkeepDemand` quote pair, which is what that pair is for.
  > **THE QUOTE RESOLVES THROUGH THE SAME TILE THE BILL DOES.** `rungQuotes[plant:tended].upkeepDemand` /
  > `rungQuotes[plant:farm].upkeepDemand` were the bare ladder rates, identical on every patch in the game, back when
  > the plant rungs were `flat`. Scaled, that pair and `patch_upkeep_demand` become **two producers
  > of one verdict** — the compose sheet quoting `4.0` for a Field its crew will be billed `4.31`
  > — so both quotes take the patch's own tile capacity. Pinned by
  > `the_quoted_price_is_the_price_the_patch_will_be_billed`, deliberately on a **non-reference**
  > tile, since on `AlluvialPlain` the scaled and unscaled answers agree and the test would pass
  > against the defect.

#### ⛔ A DECLARATION NAMES A **DESTINATION**, NOT A RUNG

**The player picks where the land should end up.** The build then climbs every rung between where the
source stands and that destination, in order, and **stays declared until it arrives**.

**The four verbs always were destinations** — `cultivate` means *take it to Cultivated*, `sow` means
*take it to Field* — so this is the existing grammar read literally, with no new command and no
refusal. `BuildJob::destination()` is the one producer of the verdict; it is **derived, not stored**,
because the verb→rung map is total and exhaustive and a stored copy could only agree or drift.

| where the source stands | `sow` costs | legs |
|---|---|---|
| untouched ground | **140** | `plant:tended` 50, then `plant:farm` 90 |
| already tended | **90** | `plant:farm` 90 |
| 30 units into a Cultivate | **110** | `plant:tended` **20**, then `plant:farm` 90 |

That third row is the property the shape exists for: **a previous improvement is a receipt, not a
discount.** The player is never asked to buy work already paid for, and never handed work they have
not.

- **The accrual's cap is the DESTINATION, never the leg** (`ForagePatch::accrue_to`). Capping each
  leg at its own top would discard whatever a turn's work overshot a boundary by — up to a turn per
  leg, charged exactly when a climb crosses a rung — and it would make the published legs a lie,
  since they sum to what the climb costs.
- **Each intermediate rung completing is still ANNOUNCED**, on its **own verb's** channel
  (`announce_plant_rung_built`): a player who ordered *"take it to Field"* wants to see the ground
  become Cultivated on the way. Only the **declaration's end** waits for the destination
  (`arrived_at_destination`). `ForagePatch::accrue_to` returns every rung the call crossed, which is
  what a bool could not carry — and is why `accrue_field` is retired while `accrue_cultivate`
  survives (a Cultivate's destination *is* one rung).
- **The kit stays PER WEB.** `KitJob::Builders` is one job across both webs and the shipped roster
  has two build kits (`tillage`, `hurdling`), so per-leg kit *selection* has nothing to select
  between. Each leg's kit resolves through `BuildersGear::for_source`, the one seam that answers per
  web — which is where to make it finer if kits ever gain finer jobs. **Do not add
  `clearing`/`sowing`/`enclosing` variants**: three categories with one member each guard nothing.
- **The verb the arm runs under is the DESTINATION's**, so both legs of a plant climb use the Sow
  arm's gate and kit. Deriving `Cultivate` for the first leg — which is what pricing each leg at its
  own verb would mean — **dead-ends the rung**: `Sow` is the create-from-nothing verb, its accrual
  deliberately carries no work predicate (bare ground stands below every floor), and the Cultivate
  arm's gate does. Measured: eight `forage_field` tests dead-ended on exactly that. Since the kit is
  per-web the two readings are observationally identical today; the question reopens only when a kit
  distinguishes them.

##### The legs are the sim's answer, published — the client must not re-derive them

`ForagePatchState.buildDestinationRung` (`<branch>:<id>`, `""` = no build declared) and
`buildLegs:[BuildLegState{ rung, workRemaining, turnsRemaining }]`, with the animal twins on
`HerdTelemetryState`. The rung spans are the sim's config, the position is the sim's state, and the
dates are struck against the crew staffing dealt, which the client cannot see.

- **`workRemaining` is from the current position**, never the rung's span.
- **`turnsRemaining` is CHAINED within the build, on its own running sum** — every leg above this one
  plus its own span at the build's crew — so the last leg's number *is* the build's
  `buildTurnsRemaining` by construction. `leg_chain` continues `publish_build_chain`'s own
  `cumulative` rather than recomputing it, which is what stops the two readouts drifting.
- **The destination and the legs ride the SAME WINNER** as the countdown (`BuildEstimateSlots`): a
  climb quoted against a date from another band's build would be two answers pretending to be one.
- **The animal web publishes ONE leg** — it still carries per-rung meters, so an entry there is the
  rung its verb names, owing that meter's remainder. The field is on the wire now so moving that web
  onto one position costs the schema nothing.
- **BOTH FIELDS ARE CONSUMED CLIENT-SIDE** — `native/src/dict/subsistence.rs` folds them onto the
  herd and patch rows alike, and `SourceForecast` / `RungLadder.track` / `BandPanelController`'s
  rung track read them. `.claude/rules/client/labor-ui.md` owns that half.

##### …and the rung the source is standing on ships beside it

`ForagePatchState.currentRung` / `HerdTelemetryState.currentRung` — the **standing** rung in the same
`<branch>:<id>` spelling the destination uses. The destination says where a declared climb is *headed*
and is `""` when nothing is declared; this says where the source *is*, and every source has one (the
bottom rung is `plant:wild` / `animal:wild`, never `""`).

- **It exists so a consumer stops needing each web's private booleans.** "Has this been improved, and
  what is above it" reads `rungQuotes[plant:tended].reached` + `rungQuotes[plant:farm].reached` on a patch and `domestication`-over-a-threshold
  + `corralled` on a herd, so every consumer hand-writes one reader per web and a third source type
  costs a third. One branch-qualified token is the same read on both, and on the branch that does not
  exist yet.
- **ONE DERIVATION, the one the sim itself resolves through** — `forage::patch_rung_key` /
  `fauna::herd_rung_key`, the single home of each web's *"sown → field, cultivated → tended, else
  wild"* test, struck at capture off the source's own meters. It cannot disagree with the rung the
  sim stands the source on, because it is not a second reading of it.
- **The fog rule is the client's**, as it already is for `rungQuotes[plant:tended].reached` / `rungQuotes[plant:farm].reached`: this token
  carries the same ladder position those bools do, so whatever redacts them on a merely-remembered
  hex redacts this with them.

#### A DECLARATION MAY NAME A RUNG ABOVE THE ONE IN FLIGHT

`forage::patch_build_verb` reads the standing **and** the declaration: a live declaration naming the rung
being raised **or one above it** is the job; with no usable declaration the meter answers for itself
(work banked on the rung in flight *is* the statement that it is being raised); a declaration naming
a rung **below** it is dead. `ForagePatch::accrue_toward` caps at the **declared** rung's top, so the
two agree by construction.

> #### ⛔ A BARE-GROUND `sow` NOW COSTS THE WHOLE BRANCH — 140 work units, not 90
>
> There is no position at which the Field carries work and the tended rung beneath it does not, so a
> `sow` on untended ground climbs the tended range on the way up. **Rule 1's outcome holds**: a
> Field's work cannot exist without that ground under it.
>
> **What is deliberately NOT honoured is rule 1's KIT argument, and the reason is a dead end.** Rule
> 1 reasons that a Sow's work must not implicitly finish the clearing beneath, because the two jobs
> want different tools — which argues for deriving `Cultivate` in that range. Doing so **makes rung 3
> unusable**: `Sow` is the create-from-nothing verb, its accrual deliberately carries no work
> predicate (bare ground stands below every floor by construction), and the Cultivate arm's gate does
> carry one. A bare-ground Sow would derive `Cultivate`, fail that gate, and bank nothing for ever
> with the build declared. Measured: eight `forage_field` tests dead-ended on exactly that.
>
> So the crew works at the Sow's kit for the whole climb, and **whether that is right is an open
> tuning question rather than something this slice answered.** The alternative that honours the kit
> is to refuse `sow` on untended ground outright, which is a command-legality change and a separate
> decision.
>
> The command's legality is untouched (`validate_sow` still judges the land), and the
> create-from-nothing case survives: a `sow` on a gathering site carrying no patch still places one,
> it simply starts at the bottom of the branch. `cultivation.md` → "The `Sow` verb + the Field" owns
> that path.

### Behavior primitives — `movement` is the only one, and that is now the whole set

`behavior` is config over **coded** primitives (bounded enums). Today it holds exactly one:
`movement` ∈ `fixed | roam | drift_to_owner | pursue`. A rung that recombines existing primitives is
pure config; a rung needing a *new* primitive codes that one primitive once, after which it too is
config.

- **`movement` IS READ** (slice 3b — the first primitive the engine applies): `fauna::advance_herds`
  resolves each herd's rung and dispatches on it, which is what makes §3's proximity spine
  (`roam` → `drift_to_owner` → `fixed`) a **config diff** rather than a code branch. `drift_to_owner`
  is the primitive slice 3b coded; see "Herd movement is a rung primitive" under Fauna & Wild Game for
  its ordering, its fallbacks, and the overgrazing tension it creates.
- **`pursue` is diet-resolved, not rung-assigned** (Predators Phase 2): `advance_herds` overlays it via
  `fauna::movement_primitive` on a **wild carnivore** (the trophic transpose of `drift_to_owner`, over
  the same shared `relocate_toward_resource` step). It is a first-class named primitive in the
  vocabulary, but **no rung record carries it today** — the husbandry rungs are diet-orthogonal
  (`animal:wild` is one rung shared by a deer and a wolf), so a carnivore's food-seeking movement can't
  be a husbandry-rung field yet. See "Herd movement is a rung primitive" under Fauna & Wild Game.
- **⛔ `feeding` AND `harvest` ARE DELETED — the enums, the fields, the JSON keys and their
  validation.** They were parsed and validated for several slices with **zero consumers**, described
  here as *"the seam later slices switch on"*. That is what a dead lever costs: while designing
  §4.11's husbandry half, `harvest: worker_take` on `animal:pastoral` read as the seam that would make
  a domesticated herd handled rather than hunted, and an hour went into a fix built on it before a
  grep showed nothing reads it. **`movement` waiting was free** — nobody was looking to it to explain
  a behaviour; `harvest` sat exactly where a reader debugging the animal draw would look.
  > **Deleting the FIELDS alone would not have kept them out.** `RungBehavior` carries no
  > `deny_unknown_fields`, so a re-added JSON key parses silently and is dropped on the floor — the
  > same trap wearing a config hat. `every_behavior_key_on_every_rung_is_one_the_engine_reads` asserts
  > on the shipped JSON's **own key set**, both directions, because asking the struct would be asking
  > the defect to report itself. **Do not re-add either key until a system reads it.**

### The config states TODAY's truth, deliberately

The whole thesis is that **later slices change behaviour by editing the JSON**, so the shipped file
describes the sim as it is, not as it will be:

| | rung 1 | rung 2 | rung 3 |
|---|---|---|---|
| **plant** | `wild` — no verb; **earns `cultivation`**; **`site_requirement` { requires_gathering_site }** (the branch's scarcity starts at rung 1 — gathering itself is site-bound) | `tended` — verb **`cultivate`**, gate `cultivation`, **earns `seed_selection`** (slice 4), **site rule inherited from rung 1** (Cultivate improves ground you already gather) | `farm` (was `field`) — verb **`sow`**, gate **`seed_selection`** (slice 5 — the consumer that knowledge was earned for), **`site_requirement` { requires_gathering_site }** (a gathering site, watered or not - sites are already the rich ground; water matters only for the `worked_land` relaxation's new ground; the 195 fertility floor went when the site rule took over its scarcity job, #464), earns **`worked_land`**, whose `site_relaxations` entry opens off-site fertile watered ground (no rung 4: Worked Land is a lesson on the Farm); `movement: fixed` |
| **animal** | `wild` — no verb; **earns `herding`**; `movement: roam` | `pastoral` — verb **`tame`**, gate `herding`, ceiling `pastoral`, **earns `penning`** (slice 4); **`movement: drift_to_owner`** (slice 3b — was `roam`) | `pen` — verb **`corral`**, gate **`penning`** (slice 4 — was `herding`), ceiling `pen`, **earns nothing** (the Ranch size tier teaches `selective_breeding`); `movement: fixed` |

Three consequences to keep straight, **all settled by slice 4**: `earns_knowledge` is **live, not
declarative** — every rung's lesson is read through `RungDef::knowledge_accrual` off the rung the source
stands on, and the per-web `knowledge_progress_per_turn` copies that used to drive it are gone (see
"The knowledge pattern"); **one knowledge per transition** — Herding gates `tame` **only**, `penning`
gates `corral` + `extend_pen` (the §4.3 reshuffle; pinned by `builtin_ladder_describes_todays_rungs`,
which asserts no two rungs share an unlock gate); and **both the build dials *and* the knowledge dials
now live here**, so the two webs can only be tuned — and paced — together.

### A RUNG ACHIEVED BUT SHORT IS REPAIRABLE — the gate tests the METER, not the rung (§4.7)

Reported from play: a Tended patch decayed to 99% and **there was no way to get it back to 100%**.
Four gates composed into a deadlock — completion ends the declaration; no declaration means no
builders can be aimed at it; `cultivate` refused; and the client offered no `⌃`. With keeping paid
there is no decay either, so the meter could not even fall out of the trap. The only escape was to
*stop* paying keeping, bleed to the retention bar, lose the rung, and re-buy it.

**§2.4 says it should be repairable** — *"repairing it is a fresh decision the player makes by
declaring it again"* — and the sim already agreed in two places whose comments were written to
protect exactly this: the accrue guard is *"the METER, not the rung… refusing it here would make
erosion a one-way ratchet"*, and `patch_rung_already_built` uses meter fullness *"because a meter that
has eroded between the two is a rung the builders are legitimately repairing."*

**The command's refusal now tests the meter, matching what the accrue path always did.** Declaring the
build again recreates the declaration and the declaration brings the builders — verified rather than
assumed.

| verb | gate before | verdict |
|---|---|---|
| `cultivate` | `is_cultivated()` — the **retention bar** (37.5 of 50) | **the bug** → `cultivation_meter_full()`, and since §2.8 **back to `is_cultivated()`** |
| `sow` | `is_field()` — the retention bar | **the same bug on rung 3**, found by the sweep → `field_meter_full()`, likewise back to `is_field()` |
| `corral` | `is_corralled()` — the fence flag | wrong SHAPE, no behaviour change (flag and meter always agree); aligned anyway so a pen meter that ever learns to erode is repairable by the same rule |
| `tame` | `is_domesticated()` | already correct — that predicate **is** `progress >= cost` |
| `extend_pen` | `pen_extending` / `at_max` | no deadlock; the meter resets on completion and three paths clear the flag |

**A FULL meter must still refuse** — that is the pair, and the case the *"already cultivated — forage
it to tend it"* message exists for. Weakening the refusal into nothing would be the other bug.

> #### ⛔ THE GAP THIS FIXED IS GONE RATHER THAN BRIDGED (§2.8)
>
> The whole deadlock lived in the **band between the retention bar and the cost** — a rung that was
> *achieved* and still *building*. Deleting the bar collapses that band: a position below a rung's top
> simply is not that rung, so `is_cultivated()` now means exactly what `cultivation_meter_full()`
> meant and the two plant gates read it again. `cultivation_meter_full` / `field_meter_full` are
> retired with the distinction.
>
> **What §4.7 bought survives and is still pinned**: an eroded rung can be declared again, the declaration
> brings the builders, and a **full** meter is still refused. What changed is the sentence describing the
> state — a patch being repaired is honestly *untended* while the repair runs, and what makes that
> cost almost nothing is that the payout fades with the position instead of cliffing.

**One reporting rule rides along.** A running quote is pushed only for a source that carries a
declared rung build, so a source with no declaration reads `-1` (or the full-crew quote) rather than a
confident countdown for a build nobody has declared. **`-1` here means the gate refused, at any
staffing** — `eligible` takes no crew count — which is why the client must not render it as a crew
problem.

**The animal half is untestable and the fixture says so**: a herd's `ladder_position` is monotone and no
animal rung declares a `meter_decay`, so "eroded but achieved" cannot be produced there. The refusal is
asserted on both webs; the accept only on the plant one.

### A KEEPING TOOL WEARS NOW, ON THE WORK IT SUPPLIED

Once gear fed the keeping (§4.8's upkeep half), a hoe raised what a keeper supplied **forever,
free** — `WearQuantum` had `BuildProgress` and no upkeep quantum. `UpkeepWork` closes it.

- **Charged on work SUPPLIED, not demand and not head count** — the work the site's keeping hands
  put on the ground, which `keep_hands = min(crew, bill ÷ keep_rate)` already caps at the bill. So
  an over-large crew spends only what it was asked for, and a site with nothing at risk keeps
  nothing and wears nothing.
- **Against THIS SITE'S OWN kit** (§2.7), which travels beside the share it pays for (`KeepingAward`).
  Two patches one band keeps with two different tools wear two different tools; the retired per-band
  wear kit billed both against one, so a bare-handed site ran the hoes down beside it.
- **`0.16` per work unit, and there is NO conversion to invert** — unlike `build_work`'s `0.5` (an exact
  round trip) this quantum never existed. What the model does supply is that **both quanta count the
  same unit**, so a tool holds one life measured in work whichever account spends it: `100 / 0.16 = 625`
  work units, identical to the build reading. Keeper-vs-builder life then matches by construction rather
  than by a target. **Provisional; §4.14 owns the balance.**
- **No item's headline gauge changed** — both entries are appended and `headline_wear` is the first, so
  hoes still lead with the build quantum and hurdles with the slaughter.

### A BLOCKED BUILD PUBLISHES **WHICH CONJUNCT REFUSED** (`docs/plan_standing_upkeep.md` §4.7)

`BUILD_QUEUE_BLOCKED` (`-4`) is minted in exactly one place — `publish_build_chain` — for a
declared build that holds no builders because its own gate refused it or the store holds none of what
it eats. Reported from play: a Tame sat at `Blocked 32%` with no cause on any surface, the player
fixed the only thing the UI named — the keeping shortfall — and it stayed blocked. The real cause was
an empty escapement room.

**So the sentinel now travels with a CAUSE.** `BuildGate` replaces the old `BuildQuote::gate_holds`
bool — deliberately, because a bool beside an enum is two producers of one verdict — and its `key()`
is published as `buildBlockedReason` on the source rows, `""` when the build is not blocked.

| key | the conjunct that refused |
|---|---|
| `knowledge` | the rung's `unlock_discovery_id()` is not known |
| `escapement` | `crew_is_working_the_source(biomass − floor × K)` — no room above the floor |
| `predators_ate_growth` | the `escapement` term, when predators drew biomass off the herd this turn (`Herd::predator_eaten_this_turn > 0`) — animal `Tame` only, nothing preys on a patch. See "Who emptied the room" below |
| `no_crop` | no committed species (Cultivate) / no commitment (Sow) |
| `species_ceiling` | `can_domesticate()` / `can_pen()` — one fact about the animal, two rungs |
| `rung_below` | Corral on a herd that is not tamed |
| `owned_by_other` | the source is another faction's. **Never *nobody's*** — see `no_keeper` |
| `no_keeper` | **nobody holds the source at all.** Route-only today: a road's keeper is released the moment decay or disuse takes the tile below the free floor's top. The remedy is the opposite of `owned_by_other`'s — take it on, by re-issuing `grade`/`pave` |
| `site` | the land does not admit the rung |
| `ring_idle` | a pen-ring entry with no extension running |
| `undeclared` | the meter's rung is not the one this entry declared — a DEAD entry |
| `materials` | **not a conjunct** — the rung's gate HOLDS and the stores are what stopped it, minted by the countdown off a coverage of zero |
| `unworked` | **not a conjunct** — no quote at all, the band's row on the source having lapsed |

**Who emptied the room (`predators_ate_growth`).** The animal Tame's room term is the take room
(`fauna::herd_take_room`): the escapement room, or the share of this turn's growth the floor leaves
takeable. `Herd::growth_this_turn()` is `biomass − biomass_before_regrowth`, so anything that draws the
herd down between `regrow_biomass` and the band's gate (`advance_predation`, Logistics) shrinks it —
and a wolf pack can take all of a small herd's growth. The old single `escapement` reason then blamed
the player's floor for a room that wolves emptied, and nobody could tell why the build was blocked. So
`systems::labor::herd_room_gate` returns `Open` when the room is workable, else
`PredatorsAteGrowth` only if predation is what emptied it — `predator_eaten_this_turn > 0` AND the
room **with the predation added back** (`hunt_take_room` at `biomass + eaten`, growth
`biomass + eaten − biomass_before_regrowth`) would have been workable — else `Escapement`. The
counterfactual keeps `floor = 1.0` (growth share `× 0`) and a herd that grew nothing for another
reason (below Allee, husbandry shed) from blaming a wolf that took a sliver. **One helper at all three
sites that state this verdict** (the Tame arm, the wire gate, `head_rung_gate`), so the cause cannot
differ between what is acted on and what is published. Corral has no escapement conjunct and plant
gates are unchanged. The herd row also carries `predatorEatenBy` / `predatorEaten`
(`.claude/rules/core_sim/fauna.md` → "The predation stamp").

**THE KEY SET IS READ OFF THE ARMS, NOT AUTHORED.** Each is a term of some rung's own `eligible`, and
two of them (`site`, `undeclared`) are terms of `sow_permitted` assembled OUTSIDE `accrue_field` — a
reader who only traced the Tame arm would have missed both. `species_ceiling` is the one deliberate
merge: the player's response to *this beast climbs no further* does not differ by rung, and the caller
already knows which rung it asked about.

**IT IS A CAUSE, NEVER A SENTENCE.** No player-facing prose lives in Rust; the client owns wording and
its table carries a fallback, so a key this sim adds later renders honestly rather than blankly.

> **THE KEEPING SHORTFALL IS NOT ONE OF THESE, and the client rule that said it was is corrected.**
> It is not a conjunct of any `eligible`; it reaches a build only by suppressing regrowth until the
> stock falls under the floor, which is the `escapement` key one step later. `selection-card.md` →
> "THE BLOCKED ROW NAMES THE REMEDY" carries the autopsy.

### The build on the wire — the fraction stays, the WORK is appended

**The meter stores absolute work units; the wire keeps publishing a `0..1` fraction, and the sim
divides at capture** (`docs/plan_unit_costed_work.md` §8 — the client does zero arithmetic, the
sim-answers discipline). `rungQuotes[plant:tended].progress` / `rungQuotes[plant:farm].progress`,
`rungQuotes[animal:pen].progress` / `domestication` and the `rungQuotes[plant:tended].reached` / `rungQuotes[plant:farm].reached` /
`corralled` bools are **unchanged in type, meaning and range**, so every shipped readout keeps
working untouched. `intensification::build_fraction` is the one divisor, and it divides by the
source's **own stamped** cost so a finished rung reads exactly `1.0` beside a predicate that already
says so.

**THE FRACTION AND THE WORK PAIR MUST BE CAPTURED FROM THE SAME FRAME.** A build meter accrues in
`advance_labor_allocation`, at **Population**, so anything the capture reads out of a display cache
written *earlier in the turn* is a turn behind the `*WorkDone` beside it. On the animal web that
cache is `HerdTelemetry` (Logistics), and `domestication` / `corralled` / `rungQuotes[animal:pen].progress` were taken
from it: a finished Tame shipped as *"50 / 50 work (99%)"* — the same meter stated twice, from two
turns, in one sentence. All three now read the live `Herd`; `husbandry.md` → "A herd row is assembled
from TWO frames" owns the provenance table. The plant web never had the defect — `ForagePatch` is
captured straight from the registry — and the guard against a recurrence on either web is the
equality itself: **`<rung>Progress == build_fraction(<rung>WorkDone, <rung>WorkCost)` in the frame it
ships in**, asserted on a real resolved turn in `core_sim/tests/build_turns_closed_form.rs`, on the
turn each build completes.

Appended (append-only) on both tables:

| Field | Answers |
|---|---|
| `rungQuotes[plant:tended].workDone` / `rungQuotes[plant:tended].workCost`, `rungQuotes[plant:farm].workDone` / `rungQuotes[plant:farm].workCost` | the plant meters in **work units**, and what each job costs |
| `rungQuotes[animal:pastoral].workDone` / `rungQuotes[animal:pastoral].workCost`, `rungQuotes[animal:pen].workDone` / `rungQuotes[animal:pen].workCost` | the animal pair, the Tame carrying the species' own cost multiplier |
| `buildTurnsRemaining` | how many more turns at the crew staffing dealt this build, and, with nothing declared here, the same question asked at a **full crew** for the rung it would climb next. Five states: a count, `-2` the meter holds, `-3` the meter rots, `-4` this build holds no builders, `-1` no answer |
| `buildWorkFromGear` | what that crew's **tools** took off the job, in work units — the `t` above |
| `buildWorkPerWorkerTurn` | what **one** worker banks per turn on this source at the food peak, before the floor multiplier and before gear — `intensification::build_work_per_worker_turn`, today `PER_WORKER_OUTPUT` |
| `rungQuotes[plant:tended].upkeepDemand` / `rungQuotes[plant:farm].upkeepDemand`, `rungQuotes[animal:pastoral].upkeepDemand` / `rungQuotes[animal:pen].upkeepDemand` | what **that rung** costs to hold, per turn — the **rate** half of the same quote the `*WorkCost` beside it gives the **pile** half of |

- **`workCost` is the LADDER's price, not the source's stamped one.** It is resolved at capture off
  the rung (and, for a Tame, the species) and published **whether or not a build is in flight** — the
  compose sheet has to quote a rung's price *before* the player commits, and a source nobody has
  started carries a stamped cost of `0`.

> #### A PRICE WITHOUT THE RATE THAT EATS IT IS NOT A QUOTE
>
> **`<rung>UpkeepDemand` is `workCost`'s rule applied to the second term of the same quote**: the
> LADDER's `upkeep.work_per_turn` for that rung, resolved at capture, published whether or not a
> build is in flight. Four slots, one per built rung, read by the **same rung-picking rule** as the
> `*WorkCost` they sit beside (the assignment's `improvement`, else the rung above the one the
> source's published state stands on) — so the price, the meter and the rate always name one rung.
>
> **`upkeepDemand` cannot be that number, and appending rather than widening it is deliberate.** That
> field answers *"what is this source billed right now"* and resolves through the rung the source
> **stands on or is raising** (`forage::patch_unwinding_rung` / `fauna::herd_keeping_rung`) — which is
> what the decay pass bleeds and what the keeping readouts count down. On a source with no progress on
> any meter there is no such rung, so it publishes an honest `0`, and **that is exactly the source a
> compose sheet is looking at**. Netting a quote against it subtracts nothing, so the sheet promised
> `workCost / crew` turns for a build whose crew is under the rate: a wild patch, `Cultivate`, one
> builder, *"≈50 turns"* — and a meter that sits at `0 / 50` forever, because `plant:tended` demands
> `2.0` a turn and `1 − 2` is negative. **The price and the outcome were computed against different
> rungs.**
>
> The two coincide the moment a build is in flight and differ only before it starts, which is why the
> guard is a **no-progress** fixture on the encoded envelope
> (`build_turns_on_the_wire.rs::an_unstarted_patch_publishes_the_quoted_rungs_upkeep_where_the_billed_one_is_zero`)
> — a mid-build fixture passes with the gap wide open. The *agreement* is pinned too, on both webs,
> because two seams for one rate will otherwise drift.
>
> **The animal web hid it**, and that is the tell rather than an exemption: `herd_keeping_rung`
> answers for any **owned** herd, so a part-tamed herd's demand was published and its quote was right.
> A **wild** herd — the one a Tame is composed against — had the same hole. `rungQuotes[animal:pastoral].upkeepDemand` /
> `rungQuotes[animal:pen].upkeepDemand` carry the herd's own **keeper load**, ownership-independent, for
> `herdersNeededIfManaged`'s reason: a quote has to exist before the herd is anyone's.
>
> **`buildTurnsRemaining` WAS wrong, and §4.6a is what fixed it.** The projection netted the quoted
> rung's *rate* off the crew, so one builder against a demand of `2.0` published `-3` **the meter
> rots** about a build that finishes perfectly well in 50 turns (issue #545). The rate is the keeping
> pool's bill; what the projection nets now is the **rot**, which is `0` on ground nobody has started.
> The client's closed form nets the published `meterRotPerTurn` for the same reason and lands on the
> same number.
- **`buildWorkFromGear` is quoted BESIDE the raw price, never folded into it.** `workCost` stays
  the job as the ladder prices it, so a readout can say *"your hurdles: −17 work"* against a number
  that does not move under the crew's kit — and the estimate beside it already reflects the tooled
  bar. `0` = no build in flight, or nothing in the crew's hands that helps — which since the hoes
  shipped means a pool the player deliberately sent out bare, or one carrying the *other* web's tool.
- **`buildWorkPerWorkerTurn` IS THE CREW-OUTPUT TERM OF THE TURN ESTIMATE'S CLOSED FORM**, and it
  exists because `buildTurnsRemaining` beside it answers for the **committed** crew: a compose sheet
  drags a crew stepper and needs the answer for a crew the player is *proposing*.

  ```text
  gear(w)  = min(w, buildWorkSaturatingCrew) × buildWorkPerWorker      ← the band's kitTiers row
  turns(w) = ceil((workCost − workDone − gear(w))
                  / (w × buildWorkPerWorkerTurn − meterRotPerTurn))
  ```

  **The divisor's second term is the ROT, and there is no floor factor.** `<rung>UpkeepDemand` is the
  site crew's bill and is never netted off a build (§4.6a); `learn_multiplier(floor)` came off the
  build accrual with the crews' separation, so the crew term is the head count and nothing else. Both
  producers must carry the same expression or the sheet and the card disagree at every floor.

  - **The GEAR pair rides `PopulationCohortState.kitTiers[]`, not a source row**, because both of its
    terms — units held, and each unit's reach — are facts about the **band's ledger**. That is what
    lets a rung nobody has started be quoted at all, and what makes the sheet's **kit picker**
    re-price the estimate: picking a different kit reads a different row. The gear term
    saturates because coverage arms a **prefix** of a party (`EquipmentConfig::build_work_saturating_crew`),
    so an eleventh keeper with ten sets of hurdles between them takes nothing further off the job.
  - **The per-worker term is published rather than left a client `1.0`** because
    `intensification::build_work_per_worker_turn` is deliberately a **sum of terms** with exactly one
    term today (`docs/plan_unit_costed_work.md` §5) — the day a buff mechanic adds a second, the
    client tracks it with no change of its own.
  - **`buildTurnsRemaining` is unchanged and still required.** The tile card and the herd drawer have
    no stepper and go on rendering it; the sheet draws the curve, the card states the answer. At the
    committed crew and floor the two agree **exactly**, and so do the gear term and
    `buildWorkFromGear` — which is the whole safety argument for letting the client evaluate any of
    it. Pinned on the exported snapshot by `core_sim/tests/build_turns_closed_form.rs`, in both
    places, across the saturated and the linear gear regime.
  - **The food peak is NOT published.** The client holds `SourceForecast.FLOOR_FOOD_PEAK`, which must
    equal `fauna::MSY_BIOMASS_FRACTION` (`learn_multiplier(floor) = floor / MSY_BIOMASS_FRACTION`);
    the two are separate literals in separate languages, and the same test pins them together by
    **parsing `SourceForecast.gd` for its own `const`** — the `tuning_manifest_drift.rs` shape. It
    read a third Rust transcription of the client's value until PR #544's review: that asserted the
    sim against itself, so an edit to the GDScript fired nothing while this sentence claimed a guard.
- **`buildTurnsRemaining` IS A PROJECTION, never `-1`-because-nothing-is-being-built.** It is stamped
  by the labor arm (the only place the crew, the floor and the kit are all in hand) as transient
  per-turn scratch on `tended_this_turn`'s cycle, and cleared by the next turn's Logistics decay pass
  so an abandoned build stops publishing a finish date. With a verb in flight it is
  `build_turns_remaining` counting down the running meter; with **none** it is
  `LadderConfig::projected_build_turns` on the rung the source would climb next, at that same crew,
  floor and kit, from the work already banked on that rung.
  > **The compose sheet is BY DEFINITION looking at a source nobody has started**, so a sentinel there
  > withheld the one readout that makes this arc legible — *turns are an output; add hands and watch
  > them fall* — at the exact moment the player is deciding. That is the same defect
  > `rungQuotes[animal:pen].foodYield` already states on the animal web (`husbandry.md`: *"a
  > **projection** for an unpenned herd, the **live** payoff for a penned one… always meaningful,
  > never `0`-because-unpenned"*), and it takes the same remedy. The client still cannot compute it — it
  > holds neither the crew's output, nor the floor multiplier, nor the kit's coverage-weighted
  > contribution — so the sim answers.
- **IT IS A PER-SOURCE FIELD WRITTEN PER ASSIGNMENT, so several bands can answer for one source** —
  and the rule that decides between them is `systems::labor::BuildEstimateClaims`, not the order the
  labor loop happens to visit bands in. **A running build beats a projection** (a band merely
  gathering a patch another band is Cultivating published its quote of the *next* rung over the
  running build's countdown); **among running builds the soonest finish wins**, since every crew
  fills the same meter and each quote counts only its own output, so the smallest is the least wrong;
  and **a stall never displaces a moving crew, but still claims the source** — *"no estimate"* is the
  running build's own answer. **`buildWorkFromGear` rides the same winner**, because the two are read
  as one pair by the client's closed form.
  > **THE ORDER IS ONE STATEMENT: MORE NET SUPPLY IS BETTER NEWS** — `Turns(n)` (smaller `n` sooner)
  > → `Holding` → `Rotting` → silence. It is a `#[derive(Ord)]` on the private
  > `systems::labor::EstimateStanding`, so it is **total** and equal standings never displace one
  > another, which is what makes the published answer independent of the order the labor loop visits
  > bands in.
  >
  > **Holding above rotting is derived, not a taste call.** Among running builds the soonest finish
  > wins, and for one source a sooner finish *is* a larger net supply; the three non-count states
  > continue that same line past zero rather than starting a second rule. A crew holding the meter is
  > strictly closer to a finish than one destroying the work banked on it. Silence sits last because
  > it is the absence of an answer — which is also why the standing is its own enum rather than an
  > `Ord` on `Option<BuildTurns>`, whose derived order puts `None` **first** and would let silence
  > beat every answer.
  Guards:
  `forage_cultivation::{a_running_build_outranks_a_bystanders_projection_on_the_same_patch,
  the_soonest_of_two_building_crews_is_the_one_published}`, the second asserted under **both** spawn
  orders — a rule that holds for one order is last-writer-wins with a nicer number.
- **The projection resolves the next rung through the ladder's OWN order** — `LadderConfig::above_id`, an
  exhaustive match, composed onto the two seams that already answer *where does this source stand*
  (`forage::patch_rung_key`, `fauna::herd_rung_key`, the key-shaped halves of `patch_rung`/`herd_rung`).
  A new rung fails to compile until someone states its place in the climb, and
  `the_coded_climb_matches_the_shipped_ladders_own_order` pins the coded climb against the shipped
  records' `order` **in both directions**, so a `above` that answered `None` for everything — which
  would silently turn every projection back into "no estimate" — cannot pass.
- **A PROJECTION MUST NEVER QUOTE A RUNG THE COMMAND WOULD REFUSE.** Turns for a Sow on ground
  `validate_sow` rejects is the `rungQuotes[plant:farm].siteRefusal` failure mode in a new costume, so the quote carries
  the gates the verb would be judged by: the rung's `unlock_knowledge`, its `site_requirement` (through
  the same `rung_site_refusal` closure the running `Sow` is gated by), the tile's basket through
  `resolve_committed_species`, the species' `ceiling_required`, and **ownership** — which the live
  arms leave to `accrue_cultivation`/`accrue_domestication`, because a quote for a source another
  people are improving is a job this faction cannot take. Where it cannot answer a term it publishes
  `-1`: under-promising beats quoting a job the gates would refuse.
  - **It is the RUNG-2 arms that carry the work predicate**, exactly as the live ones do — rung 3's
    `eligible` omits `crew_is_working_the_source` on both webs (`accrue_field`'s reason: bare ground
    stands below every floor), so requiring escapement room would make the create-from-nothing rung
    unquotable.
- **`-1` now means there is genuinely NO ANSWER** (`sim_schema::NO_BUILD_TURNS_ESTIMATE`): the source
  is at the top of its ladder (a Field, a penned herd), one of the gates above refuses it for this
  faction, or **the rung's meter is at zero and nobody is building it** — nothing banked and nobody on
  it has promised nothing. A source with **work already banked** is otherwise never this, staffed or
  not: it publishes `-2` or `-3`, per "THE NO-ANSWER BOUNDARY IS WORK BANKED".
  > **A source nobody is standing on is NOT one of those.** The gate's work term
  > (`systems::labor::crew_is_working_the_source`) reads the **escapement room** — `max(0, B −
  > floor·K)`, a fact about the *stock against the assignment's floor* — and not about crew presence.
  > A patch nobody gathers regrows toward `K`, so its room is large, its gate is open, and an
  > abandoned half-built meter publishes an honest `-3`. **Only the animal web can lose that room and
  > not get it back**, because the hunters' draw and the suppressed regrowth of an unkept flock pin it
  > at the floor together — an *eligibility* stall no term the countdown is struck from can see. See
  > `.claude/rules/core_sim/husbandry.md` → "THE REGROWTH SUPPRESSION CLOSES A LOOP".
- **`workCost` and the turns must name ONE rung**, because they are read as a pair (*"50 work, ≈25
  turns"*). Both rungs' costs ship per source, so the client picks: the verb on
  `LaborAssignment.improvement`, or — when that is empty — the rung above the one the source's own
  published state says it stands on (`rungQuotes[plant:tended].reached`/`rungQuotes[plant:farm].reached`, `domestication`/`corralled`). That is
  the same rung the projection resolved, derived from the same wire fields.
- **The projection reads the work already BANKED on that rung**, not a fresh `0`. On an unstarted
  source the two coincide; on one whose build the player abandoned, quoting the whole job again would
  contradict the `workDone`/`workCost` pair published beside it.

See Also: "Cultivation (Intensification Phase 1a)" (the plant rung 2), "Corral (Intensification Rung 1c)"
(the animal rung 3), "The husbandry yield ladder" (what each rung *pays*, which this arc does **not**
unify — animals pay flow-MSY against `r`, plants pay a flat rate without draw-down).

---

## The practice record - the PACE a knowledge is being learned at (`knowledge_practice.rs`)

The ledger says how far a knowledge has come and cannot say how fast. `KnowledgePracticeThisTurn`
(`knowledge_practice.rs`) is the rate: per `(people, discovery id)`, the ledger progress (`0..1`
units, after `LadderKnowledge::ledger_credit`) that **practice** credited during the turn just
resolved, and the distinct bands whose practice produced it. It feeds the knowledge screen's Pace
line (*about N turns at this pace, N bands doing it now*): `LadderKnowledgeProgress.practicePerTurn`
and `.practitioners`, and `CraftKnowledgeState.practitioners`.

- **One writer**: `record_practice(faction, band, discovery_id, amount)`, called beside every place
  practice credits the ledger, with the amount actually credited. A site with no band in hand passes
  `None` and the credit counts without naming a practitioner.
- **Practice only.** Contact lessons (`knowledge_contact`) are computed live and published on their
  own `contactLessons` list with their channel, so they are not here (a contact credit would
  otherwise be paid twice on the screen). Start profiles, migrated knowledge, great discoveries,
  independence and the server's debug/scenario grants are not a band doing the thing and are not
  here either.
- **Cleared at the top of every turn** (`clear_practice_record`, before `TurnStage::Influence`), so at
  capture it holds exactly the turn just resolved; a turn nobody practiced reads no pace.
- **Checkpointed** (`SimState::knowledge_practice`, `SIM_STATE_RESOURCES`): a restored world is
  captured before it runs a turn, and a dropped record would publish a pace of zero on every load.
- A credit to a knowledge already known is recorded like any other; the client reads pace on
  learning knowledges only.

| Site | Records | Band |
|------|---------|------|
| `systems/labor.rs` `credit_rung_lesson` / `credit_tier_lesson` / `credit_managed_rung_lesson` (take, field, pen, hunt, deposit and tile rows) | yes | the working band |
| `roaming_skills::credit` (drives in `labor.rs`; herd lore and travois in `systems/expeditions.rs`) | yes | the walking / working band |
| `spoilage::rot_band_larders` (storage) | yes | the band whose larder rotted |
| `systems/crafting.rs` `credit_craft_lesson` (per finished bench item) | yes | the bench's band |
| `belief::credit_ritual_lesson` (a gathering, `connections.rs`) | yes | each band at the gathering |
| `belief::advance_ritual_trickle` (living near the dead) | yes | the resident band with the strongest tie |
| `messengers::credit_trip_lesson` (a kin delivery, `expeditions.rs`) | yes | the sending band |
| `routes::credit_route_lessons` (a standing connection) | yes | the camps at the two ends |
| `city::advance_ward_focus` teaching boost | yes | the wards with hands on teaching (`join_practice`) |
| `writing::credit_writing_practice` (the books) | yes | none - the books are the people's |
| `messengers::credit_far_kin_contact` (far kin in touch) | yes | none - a fact about two peoples' ties |
| `knowledge_contact` | no | contact has its own wire list |
| start profiles, `credit_migrated_knowledge`, great discoveries, `independence`, `worldgen`, `bin/server.rs` grants | no | not practice |

The city teaching boost multiplies the rise since the last reading, which can include a contact
credit, so a teaching city's pace carries a share of contact it did not earn by practice.

**`itemsToLearn` on the craft rows** (`snapshot/crafting.rs::items_to_learn`) is counted by repeating
the bench's own per-item credit in the ledger's fixed-point `Scalar` until the bar `knows` tests is
reached, never by a float division that could round the other way on a boundary. A bench that
finishes several items in the turn that crosses the bar can overshoot it; the count is the items
the craft needs, not the items that turn finishes.

## The branch descriptor and the subject areas

The knowledge screen groups domains under **subject areas** — *Food*, *Making*, *Works* — and the
area a domain sits under comes off `intensification_ladder.json`, never a client table
(`docs/plan_knowledge_rows.md` §5).

**`branches` is the first record a branch has ever had.** Until it, `branch` was a string repeated
on each rung and nothing anywhere described the branch itself. It is a table keyed by the branch
token, and each entry is a **record** rather than a bare area string, so a second per-branch fact
needs no second table beside it. Serde keys the map on [`BranchId`], the same config-identity
discipline the `behavior` block follows: a misspelt branch name fails the **parse** rather than
resolving to a default nobody chose.

**The area is a string, not a coded enum**, and that is the whole point of the level. An enum would
force a Rust edit for every area added, which is the retired client-side `LADDER_DOMAINS` list one
rung up the hierarchy: the first branch somebody added without the matching code edit would fall out
of the screen. What bounds the vocabulary instead is `areas` plus validation — a typo is caught
because it names no declared area, not because the compiler knows the word.

**`areas` is the display order, and it is not optional.** Areas are peers, so first-seen order read
off the rungs would reshuffle the whole screen whenever a rung was added — the same defect that made
column order unstable before the roster carried it. `lore` and `war` have no branch today (`reach`
holds the roaming skills, see "Knowledge no rung teaches") and are listed anyway, because the order
has to already be right on the day a branch lands in one; an area with no domains is never drawn. Areas answer *"what part of the game is this"*, which is a
short, stable list, while domains grow without limit — that bound is why the level exists at all.
The token is wire vocabulary and never player copy: the client spells `food` as *Food*.

**Read it through [`LadderConfig::branch_area`], never off the map.** One accessor means one body
changes the day an area is derived rather than declared; it answers `""` — [`NO_SUBJECT_AREA`] — for
a branch with no descriptor. [`LadderConfig::knowledge_roster`] fills `LadderKnowledgeEntry::area`
from it, and the snapshot publishes that on each `ladderKnowledge` row beside the display order in
`SubsistenceSection.ladderAreas`.

**Both fields are REQUIRED — no `#[serde(default)]`.** A config omitting either is a broken
override, which the boot loader already answers by logging at error and using the builtin; a serde
default would instead ship a knowledge screen with no headings on it, silently. `validate` adds four
rules: `areas` is non-empty, every entry is non-empty, no entry repeats, and every `branches`
value's `area` names a member of `areas` — an area with no place in the display order has nowhere
to be drawn.

**A branch with NO descriptor is deliberately legal.** It draws under the client's fallback heading,
and requiring an entry would make that fallback dead code — while catching nothing, since the
realistic typo is a misspelt *key* and serde already refuses that at the parse. A knowledge that
vanishes because a config edit was incomplete is the worst failure this screen has, and it is one it
has shipped once.

**The craft fan is not a ladder branch**, so no descriptor here names its area; the crafts are
taught by a bench rather than by a rung, and their area is named where their nodes are built.

## Identities, source kinds and rung properties (`ladder_ids.rs`)

**A branch, a rung and a verb are config strings, interned** (`ladder_ids::{Sym, BranchId, VerbId,
RungId}`), so a new branch is a JSON edit. `RungId` serialises as the `branch:id` wire key and every id
serialises as its **string**, never its number — a save written by one process reads in another whose
interner filled in a different order. **Every `Ord` compares the strings**: the interning order depends
on which test or load touched a name first, so nothing deterministic may iterate in `Sym` order.
**There is no coded view of the ladder.** `RungKey` / `RungBranch` / `Improvement` and their bridges are
deleted: code holds `RungId` / `BranchId` / `VerbId` and asks the `LadderConfig`. `ladder_ids::shipped::*`
names the shipped rungs for tests (plus `ladder()`, `root_standing(branch)` and `rung_of_verb(verb)`) and
appears in no non-test source (`no_non_test_source_names_the_shipped_ladder` guards it).

**Source kind is code; the branch declares it.** `branches.<id>.source` is one of `patch | herd | road
| deposit | tile` (`SourceKind`), and `LadderConfig::validate` **counts kinds and never recognises a
branch name**: exactly one `patch`, one `herd` and one `road` branch, at least one `deposit` branch
(`LadderConfig::validate_against_extraction` requires every `extraction.json` deposit to name one, at
boot), any number of `tile` branches. `route_payoff` is required on a `road` branch's rungs and refused
elsewhere, `extraction_payoff` likewise on a `deposit` branch's, and a `deposit` rung may declare no
`upkeep.materials` — each decided by the branch's kind. A branch descriptor is also `keeping_job` (the
`KitJob` equipping a keeper) and `label`; **every branch a rung names must have a descriptor**, because
the descriptor is where the kind is declared. `LadderConfig::branches_in_config_order` is the order the
config's rung list first names the branches, and the order a published catalog keeps.

**A rung's properties are what code reads instead of its name.** `traits` (`managed | sown |
domesticated | enclosed`) are stamped onto `RungStanding` with the held rung's id and `order`, and
`is_cultivated` / `is_field` / `is_domesticated` read them; `Herd::is_corralled` still reads the stored
`corralled_at`, which carries the fence tile. `cost_scale` (`unscaled | species_taming | replaced_share
| remoteness`) names which measure of the source prices the rung, and the standing walk's price
resolvers read it; it must belong to the branch's source kind. The gate flags `requires_work_room`,
`requires_crop`, `requires_held_rung_below`, `requires_ownership` and `places_source` state the refusal
a rung's verb is judged by (only on a rung a verb raises; `requires_crop` and `places_source` on a
`patch` branch only). `label` / `label_fallback` are the feed's words for the rung, articles included.
The shipped values restate what the identity sites assume
(`the_shipped_properties_state_what_the_identity_sites_assume`).

**A verb is a config identity.** Verbs are unique across the ladder (`LadderConfig::rung_for_verb`);
nothing in code names one, so a configured rung's verb is free.

**The standing walk reads the config.** `RungStanding::at` / `unstarted_on` / `arrived_at` walk
`LadderConfig::rungs_of(branch)` in the config's `order`; `rung_span` takes a `&RungDef` and the
resolvers read `cost_scale`, so a branch the code has never named has a standing. The ladder-free
`RungStanding::unstarted(branch)` that constructors without a config in scope use answers for the
coded branches only, with no traits.

## Gates, feed channels and the one `build` verb (#175 slices 4-5)

**The build gate is composed from the rung's properties, in a declared order**
(`systems::labor::rung_build_gate`, fed by a `GateFacts` the arm gathers): `places_source` (a site
may be absent), knowledge, the site requirement (only where the rung places a source), the species
ceiling, work room, crop, the held rung below, then ownership. No term names a rung; a configured
rung with the flags set is gated identically. **Ownership is a real fact in the tended and pastoral
arms**, so another people's source reads `OwnedByOther` there too.

**`feed_channel` is on the RUNG** (`RUNG_FEED_CHANNELS`: cultivate, sow, tame, corral, road,
extraction). It is required on a rung with a `build` and refused without one, and it is the channel a
declaration, a refusal, a completion and a decay all ride (`announce_rung_decay` reads it with the
rung's `label` / `label_fallback`). There is no verb-to-channel match.

**The route branch's free floor is derived, not named**: `routes::first_built_rung` is the lowest
road rung that declares a verb and `free_floor_top_rung` the rung below it. `Road::is_built` reads
the `managed` trait the two built rungs carry.

**Knowledge names resolve through the tags file**: `discovery_id_for` reads
`start_profile_knowledge_tags.json`, and `LadderConfig::validate_against_knowledge_tags` (boot)
refuses a name the table does not carry. `EquipmentConfig::validate_against_ladder` (boot) requires
each `build_work` / `deposit_take` effect's branch to be declared (a `deposit_take` tool on a
`deposit` branch) and its `rung` to be defined.

**Ceilings are rung ids; payoff tables dispatch on traits.** Flora `cultivation_ceiling`, fauna
`husbandry_ceiling` and a rung's `ceiling_required` are `Option<RungId>` written as `branch:id`
(`"plant:tended"`, `"animal:pen"`); an omitted ceiling is the whole ladder.
`FloraConfig::validate_against_ladder` / `FaunaConfig::validate_against_ladder` (boot) refuse a ceiling
naming an unknown rung, and a rung's `ceiling_required` must name a defined rung on its own branch
(`LadderConfig::ceiling_reaches` answers the gate). The payoff blocks keep their names but are chosen by
a rung's **traits**: `managed` -> the tended gains and weeded composition, `sown` -> the field gains
and planted composition (`PlantPayoff::of`), `domesticated` -> the pastoral ecology and density,
`enclosed` -> the pen block (`HerdPayoff::of`). `LadderConfig::validate` requires each source kind to
carry the traits its blocks are read by. A patch or herd rung with a `build` also states
`completed_line` (the feed line when it completes; `{x}` `{y}` `{species}` `{id}` fill in).
Constructors that seed a source's standing (`ForagePatch::new`, `Herd::new`, `DepositSource::opening`)
take the branch's root `RungStanding`; there is no ladder-free `unstarted`.

### One command builds every rung

`build <verb> <faction> [band] <source...>` is the only build command on the wire
(`CommandPayload::BuildRung`, proto `BuildRungCommand` = envelope field 85; the nine per-verb
messages' field numbers and names are reserved). `sim_runtime` is config-free: it carries the verb as
text and reads the source by token shape - two numbers a tile, a leading run of three numbers a band
and a tile, one token a herd, `<x> <y> <material>` a working, an optional trailing `branch=<id>`.
`handle_build_rung` (server) resolves the verb through `LadderConfig::rung_for_verb`, reads the source
kind off the rung's branch and requires from it: a tile for a `patch`; a herd id or the tile one stands
on for a `herd`; a tile **and** a material for a `deposit`; a tile **and a band** for a `road` (it has no
work row to read a keeper off). A band on any other kind, an unknown verb, a `branch` that disagrees
with the verb's, or a kind the server cannot place yet is refused with a feed line on the rung's
channel (the `CancelOrder` channel for an unknown verb). A declaration stores `BuildJob::Climb(RungId)` and the build arms dispatch on the rung's traits and properties.

The source-addressed verbs (`abandon`, `unqueue`, `work_priority`) name a road
by its **branch**: `BuildSourceRef.branch` replaces the old `road` bool (proto fields reserved, new
`branch` string), is resolved against the ladder (`is_road` = the branch's source kind is `road`) and
an unknown or non-per-tile branch is refused by name rather than read as the tile's patch.

## The tile kind — an improvement on ONE TILE of a branch the config declares

`SourceKind::Tile` is a source that **yields nothing**: a **standing** on the ladder, a **standing
bill**, a **neglect clock** and a **grace**, kept by a **crew row** exactly as a deposit's working is.
**Two tile branches ship: `food_stores`** (`unstored` -> `storage_pit` -> `granary`, the storage pit and the granary above it (verb `store`, gated on the `granaries` lesson the pit teaches, 2000 capacity; `campaign.md` -> "Settlements: derived clusters") - a pit holds its owner band's dry food on the tile;
see `campaign.md` -> "A storage pit is its band's second larder") **and `belief`** (`gathering_ground` -> `monument`, verb `raise`, the
first rung with no yield; what it buys is `belief_config.json` -> `improvement_belief`, see `belief.md`
-> "The monument source"). A tile branch is a JSON edit, and the engine never names one:
`core_sim/tests/tile_improvement.rs` proves it on a test-only two-rung branch (`orchard`, overlay
`core_sim/tests/fixtures/orchard_tile_branch.json`) merged onto the builtin ladder, and
`core_sim/tests/storage_branches.rs` drives the shipped pit. Engine: `core_sim/src/tile_improvement.rs`.

**The registry is its own, keyed `(tile, branch)`.** `TileImprovementRegistry` is modelled on
`RoadRegistry` and deliberately **not merged with it**: a road is one per tile and its position is
worn in by traffic; an improvement is one per `(tile, branch)` and its position is raised **only** by a
band's builders. It rides `SimState` (`tile_improvements`, classified in `sim_state_coverage`); the
save version is unchanged.

**The crew is the keeper - there is no reach rule and no pool.** A band assigns hands to the
improvement with `assign_labor <faction> <band> tile <branch> <x> <y> <workers>`
(`LaborTarget::Tile { tile, branch }`, role key `tile`; the branch rides the command's `species` slot
as a deposit's material does). The first crew **places** it at the branch's root. The row is the
Extract arm's twin in `advance_labor_allocation`: the crew **keeps the improvement first** -
`keep_hands = min(crew, bill / keep_rate)` through the same `site_keeping_claims` / `SiteCrews`
machinery a working's crew uses - and the keeping tools follow from the rung it stands on
(`EquipmentConfig::pool_toe(branch, rung)`). A `kit` token on a tile row is refused, as on a pool: the
row says how many hands. `tile_keeping_claims`, `assign_tile_keepers` and the Roadwork-pool merge are
gone; roads keep their pool unchanged.

**Surplus hands do nothing.** A tile has no take, so hands beyond the bill have nothing to collect -
the deposit arm's rule when its stock offers nothing more. **A build is not the site crew's work on
any kind**: the declared build's own builders raise the improvement (inside the tile arm, with
`tile_head_gate`, `head_build_legs`, a `BuildQuote` and `charge_build_wear`), exactly as it does a
working.

**Distance is nothing special.** A crew past `band_work_range` is a work party by the path every
source row takes (`party_source_position` names the tile; the party carries no cargo). Nothing here
forks it.

**A tile crew row on a bare tile IS the order for the branch's first build.** When
`assign_labor ... tile <branch> <x> <y> <n>` creates or raises a row (any n, **including 0**: a
player builds without naming a crew, and the 0 row carries no Max) and the tile stands at
the branch's root rung with no build declared on it by any band of the faction, the sim declares the
rung above the root - `food_stores` -> `storage_pit` (`dig`), `belief` -> `monument` (`raise`) - read
off the catalog (`LadderConfig::root_of` / `above_rung`), never a branch name
(`declare_the_branchs_first_build` in `bin/server.rs`). It goes through the same gate
(`validate_improvement`: the lesson, a site term such as `min_belief`) and the same
`queue_build_on_working_bands` as the explicit verb; a refusing gate leaves the row assigned and
declares nothing, with no error. A tile already holding the improvement declares nothing and the
crew keeps it, and the climb never passes the first rung above the root. An explicit `build` verb
afterwards replaces the declaration in place, so it is a harmless repeat. Pinned by the
`a_tile_crew_row_*` (the zero-crew line among them) / `an_explicit_dig_*` tests in `server.rs`.

**Building**: `build <verb> <faction> <x> <y>` with a tile-kind verb - no band token, the deposit
grammar. It resolves to `LaborTarget::Tile`, gates on the knowledge and on the rung beneath being held
(or the root where nothing stands), and then declares on every band of the faction that crews the
tile (`queue_build_on_working_bands`): **a declaration requires a row**, so "No band of yours works
(x, y). Assign a crew first" is the refusal with no crew. The source-addressed verbs (`unqueue`,
`work_priority`) address it as `<branch> <x> <y>` / `branch=<id>`; `abandon` on a tile branch drops the
crews' rows and their declarations and leaves the meter to decay.

**Unkept means decay.** Nobody crewing it means the bill goes unpaid and the improvement **decays after
its at-risk rung's grace** (`advance_tile_improvements`, the working's phases 1-3, announced on the
rung's feed channel). The bill is re-stamped at the end of that system for every improvement, crewed or
not, so an unkept one cannot read as met. A row at zero hands survives as the band's holding while the
improvement is above its root (`source_has_a_meter_at_risk`); at the root with no declared build it
lapses. The record persists at the root after a full decay; nothing prunes it.

**Refusals that are the point.** `LadderConfig::validate` refuses a standing material RATE
(`upkeep.materials`) on a tile rung: the keeping crew settles work only, and a stone-eating standing
bill would be a demand nothing pays. **A tile rung may carry a BUILD pile** (`build.materials`, the
monument's 20 stone): the build settlement is source-kind blind, so the build's crew (the band's builders joined to the site) draws
the pile from that band's own store as the meter climbs, exactly as a pen's hurdles and the rack's wood
are drawn, and a dry store stalls the build (`BuildGate::Materials`, no builders held).

**The ground a tile rung needs is its `site_requirement`, on the one seam.** `build <verb> <f> <x> <y>`
(`validate_tile_verb`) and the labor arm's `tile_head_gate` (`BuildGate::Site`) both judge a rung that
states a `site_requirement` through `forage::rung_site_refusal`, which is also what the capture's
refusal sweep and every other source's gate call. `min_belief` is the term the belief branch uses: the
belief standing on the tile (`BeliefRegistry::get`, threaded into `rung_site_refusal` beside the
deposit capacity as its `belief` argument) must reach it, else `SiteRefusal::NoBelief`
(`"no_belief"`). It defaults to `NO_BELIEF` (0.0) on every other rung, so their records are byte-
identical; it counts toward the "a requirement must ask SOMETHING" check, is validated finite and
`>= 0`, and rides the wire as `LadderRungState.minBelief` (appended last). A rung with no
`site_requirement` is admitted whatever the ground is.

**On the wire**: `RouteSection.tileImprovements` (`TileImprovementState`) - current rung, stamped bill
(`upkeepDemand - upkeepSupplied == upkeepShortfall`), neglect and grace, the working's keeping block
(`upkeepWorkersNeeded`, `upkeepHands`, `upkeepToolsShort`, `upkeepToe`, viewer-only tool lines) and
`isQueued`, plus the builder's scratch (`buildDestinationRung`, `buildLegs`, `buildTurnsRemaining`,
`buildBlockedReason`, `buildersStaffed` / `buildersKitted` / `buildersCap` / `buildToe`), which
publishes only where one of the **viewer's own bands** has the build declared. Fog-gated on `Discovered`, the road's rule. **Who keeps it is the crews:** the
band's `LaborAssignment` row for it has `kind = "tile"`, `targetX` / `targetY` and the new `branch`
(the join key to the improvement row), and carries `partyWorkers` and the rest of the party block like
any far row. The rungs above the one a row holds are priced by `ladderRungs` filtered to the branch.

## The band kind — an improvement a BAND holds at its camp and carries with it

`SourceKind::Band` (`"band"` on the wire) is the tile kind with the tile taken away: a **standing**
on the ladder, a **standing bill**, a **neglect clock** and a **grace**, kept by a **crew row**, but
keyed by the BAND - `(BandId, branch)` - so it moves with the band, is visible to and usable by no
other band, and survives a save. **One band branch ships: `camp_stores`** (`carried` ->
`drying_rack`). Engine: `core_sim/src/band_improvement.rs`; proof: `core_sim/tests/storage_branches.rs`.
Validation counts kinds, so any number of band branches is a JSON edit.

**The registry rides the tile registry.** `BandImprovementRegistry` is a field of
`TileImprovementRegistry` (`bands()` / `bands_mut()`), so every pass that reads the per-tile
improvements reads these beside them and the whole thing is one `SimState` field
(`tile_improvements`), one coverage row and one build-scratch reset. `SAVE_FORMAT_VERSION` 48.

**The crew is the keeper, and distance is always zero.** The sim staffs those keepers from the band's pool under the player's Max, as it does a tile row's (`work-party.md` -> "The sim staffs every source"). `assign_labor <faction> <band> band <branch>
<workers>` (`LaborTarget::Band { band, branch }`, role key `band`; the branch rides the command's
`species` slot as a tile row's does; the band is the one the command is addressed to). The improvement
stands at the camp, so the row is never a work party: `party_source_position` names no tile. The first
crew places it at the branch's root. The arm in `advance_labor_allocation` is the tile arm's twin
(`band_head_gate`, `head_build_legs`, a `BuildQuote`, `charge_build_wear`). A `kit` token is refused.

**Upkeep is a fixed amount of work per turn whatever the band's size**: `scaled_by: source_load`
with the kind's load the constant `band_improvement::BAND_KEEPING_LOAD` (1.0), as the tile kind's is
`TILE_KEEPING_LOAD`. An unkept rack is billed all the same (the bill is re-stamped at the end of
`advance_band_improvements` for every record) and **decays back to `carried` after its at-risk rung's
grace**, announced to the band's own people on the rung's feed channel. A record of a band that no
longer exists is dropped at the top of the same system.

**A band rung may carry a build pile** (the rack's 8 wood), drawn from the band's own store as the
meter climbs exactly as the pen's hurdles are - the build settlement is source-kind blind, and
`head_build_legs` lays a band improvement's legs off the ladder's own unpriced span. A tile rung may
carry one too (the monument's stone); `LadderConfig::validate` refuses only a standing material RATE
(`upkeep.materials`) on a tile or band rung, because the keeping settles work alone.

**Building**: `build <verb> <faction> <band>` with a band-kind verb (`rack`) - the band is the
improvement, so no tile and no second token. The text grammar cannot tell a band verb from a herd verb
(a lone number parses as a herd id), so `handle_build_rung` reads the lone number as the band for a
band-kind verb. It resolves to `LaborTarget::Band`, gates on the knowledge and on the rung beneath
being held (`validate_band_verb`), then declares on every band of the faction that crews it
(`queue_build_on_working_bands`): **a declaration requires a row**, so with no crew the refusal is "No
band of yours works ...". `BuildSource::Band { band, branch }` is the declaration's source.

**Fission.** The registry is keyed by the band, so a split leaves the improvement on the parent and
the new band - a fresh id - starts at the root with nothing placed. Bands do not merge today, so no
merge rule exists.

**The source-addressed verbs.** A band improvement is named `branch=<id>` (the `build` line's own spelling; a
bare word would read as a herd id). `abandon` and `unqueue` name the band beside it - `abandon <f>
<band> branch=<id>` - because they take no band of their own; `work_priority` already carries
the band, so its source is `branch=<id>` alone (a second band naming
a different one is refused). The parser puts the band in `herd_id` and the branch in `branch`, as
`build rack <f> <band>` does; `BuildSourceRef::target` resolves them to `LaborTarget::Band`.
`unqueue` drops the declaration and keeps the crew; `abandon` drops the crew row and the declaration through the
same `drop_holding_and_cancel_ring` the tile kind uses and leaves the meter to decay.

**What it buys is a shelf life, and it lives in the SPOILAGE config, not here.**
`demographics_config.json` -> `keeping.preservation` names the value a food class's shelf life takes
while a rung is held - see `campaign.md` -> "What a store buys". Neither shipped storage rung declares
a payoff block: the ladder file says what a rung costs and what it needs, never what it keeps.

**On the wire**: `PopulationCohortState.bandImprovements` (`BandImprovementState`, appended last) -
`TileImprovementState`'s fields with the tile taken away: branch, the rung held, the stamped bill
(`upkeepDemand - upkeepSupplied == upkeepShortfall`), neglect and grace, the keeping block
(`upkeepWorkersNeeded`, `upkeepHands`, `upkeepToolsShort`, `upkeepToe`) and `isQueued`, plus the
builder's scratch (`buildDestinationRung`, `buildLegs`, `buildTurnsRemaining`, `buildBlockedReason`),
which publishes only while the band's own declaration holds the build. **Own bands only**: a foreign band's
redacted row carries the default (empty). `ladderBranches` publishes `sourceKind` `"band"` - the
native decoder passes `sourceKind` through as a string, so nothing breaks, but the client's
`build_track` / command shaping (`HudRouteVocab.source_kind_of_verb`, `Main.format_improvement`) knows
no `band` kind and shapes such a verb as a patch tile; the client half is its own issue (#711).

## The ladder catalog on the wire — `ladderRungs` / `ladderBranches`

`SubsistenceSection.ladderRungs` is **one row per rung of every branch**, grouped by branch in the
config's order and climbing within it; `ladderBranches` is each branch's `area`, `sourceKind` and
heading. Both are derived from `intensification_ladder.json` and nothing else, per-world constants
diffed whole like `kits`. A row carries identity (`rungKey`, `branch`, `order`, `displayName`,
`label`, `labelFallback`), the verb, the `sourceKind`, the `traits`, the knowledge gate and remedy,
the chain (`requiresRung`), the rung's gate properties straight from its record
(`requiresHeldRungBelow`, `requiresCrop`, `requiresWorkRoom`, `requiresOwnership`, `placesSource`;
native keys the snake_case twins), the unscaled price (`workCost`, `upkeepWorkPerTurn`, the flat build pile
and its material), the sim's bare work rate, and the payoff blocks for the kinds that have one (a
road's `frictionMultiplier` / `holdsLinkToTiles` / `grantsSight`; a deposit's `yieldPerWorkerTurn` /
`recoveryFraction` / `regrowthMultiplier` / `minDepositCapacity`) at the wire's neutral value
elsewhere. Field-by-field contracts are `routes.md` -> "The rung CATALOG" and `extraction.md` -> "The
rung catalog". A per-tile source names its `branch`.

## Rung quotes on the patch and herd rows - `rungQuotes`

`ForagePatchState` and `HerdTelemetryState` carry **one `RungQuoteState` per rung of the source's
branch above the root** (`rungQuotes`, appended last) and **no field named after a step**. The
per-step families (`cultivation*`, `tended*`, `field*`, `sow*`, `tame*`, `corral*`, `pastoral*`,
`isCultivated` / `isField` / `corralled`, `domestication`) are deleted, so a fourth plant or animal
rung is a JSON edit that appears on the wire with no schema or code change.
`core_sim/tests/rung_quotes_generic.rs` proves it on a test-only `plant:farm` (traits `managed` +
`sown`, built to from a Field) and `animal:ranch` (traits `domesticated` + `enclosed`).

**Producers iterate the ladder.** `snapshot::subsistence::patch_rung_quotes` / `herd_rung_quotes`
walk `ladder.rungs_of(branch_of_kind(..))` past the root and price each rung by its own record and
its **traits** (`PlantPayoff::of_rung`, `HerdPayoff::of`) - nothing names a rung. Every figure comes
from the seam the sim pays or gates with: `forage::plant_rung_cost` (a `replaced_share` rung is
priced per patch), `patch_rung_work_done` / `Herd::rung_work_done`, `rung_payoff` /
`rung_fodder_payoff`, the forecast's `managed_yield` / `pastoral_yield` for the animal blocks, and
the capture's per-`(tile, rung)` `RungSiteRequirement::refusal` sweep (`rung_site_refusals`, built
over every plant rung that declares a `site_requirement`).

| Retired field | Now (`RungQuoteState` of the rung, keyed `branch:id`) |
|---|---|
| `isCultivated` / `isField` / `corralled` | `reached` - the source stands at or above the rung |
| `cultivationProgress` / `fieldProgress` / `domestication` / `corralProgress` | `progress` - the raw meter, `workDone / workCost`, `1.0` once reached |
| `cultivationWorkDone` / `fieldWorkDone` / `tameWorkDone` / `corralWorkDone` | `workDone` |
| `cultivationWorkCost` / `fieldWorkCost` / `tameWorkCost` / `corralWorkCost` | `workCost` - the ladder's price on THIS source |
| `cultivationUpkeepDemand` / `fieldUpkeepDemand` / `tameUpkeepDemand` / `corralUpkeepDemand` | `upkeepDemand` - at the source's own tender- or keeper-load |
| `*UpkeepMaterialDemand` (plant and animal) | `upkeepMaterialDemand` |
| `corralBuildMaterialCost` (and `buildMaterialCost` generalised) | `buildMaterialCost` - the rung's whole pile |
| `tendedYield` / `fieldYield` / `corralYield` / `pastoralYield` | `foodYield` |
| `tendedFodder` / `fieldFodder` | `fodder` (`0` on an animal) |
| `corralMaterial` / `pastoralMaterial` | `materialPayoff` (empty on a patch row) |
| `sowSiteRefusal` | `siteRefusal` - `""` when the ground takes the rung |

**Kept, because they describe a behaviour and not a step** (the `enclosed` trait's state and the
keeping machinery, which a rung of any name can switch on): `penFedFraction`, `penPastureFraction`,
`penFodderShortfall`, `penRadius`, `penFootprintTiles`, `penExtendProgress` / `penExtendCost`,
`fodderDraw`, `herdersNeeded` / `herdersNeededIfManaged` / `herdedFraction`, `standingOutput*` /
`outputRecommit*`, `husbandryCeiling`, `currentRung`, `buildDestinationRung`, `buildLegs`, `upkeep*`
(the stamped bill) and `meterRotPerTurn`.

**`FloraShareInfo` (the crop picker) is generic the same way**: its per-plant quote is
`FloraShareInfo.rungQuotes`, one `RungShareQuoteState` per rung of the plant branch above the root
(`snapshot::flora_quotes` walks the ladder; every figure is the `forage::commit_*` seam for that rung,
resolved off traits). A species' reach is still its roster `cultivation_ceiling`, so a crop climbs to a
fourth step by that JSON edit (`rung_quotes_generic.rs` lifts the roster to `plant:farm`).

| Retired `FloraShareInfo` field | Now (`RungShareQuoteState` of the rung) |
|---|---|
| `canCultivate` / `canSow` | `canClimb` on `plant:tended` / `plant:farm` |
| `cultivatePayoff` / `sowPayoff` | `foodPayoff` |
| `cultivateYieldRatio` / `sowYieldRatio` | `yieldRatio` |
| `cultivateFodderPayoff` / `sowFodderPayoff` | `fodderPayoff` |
| `cultivateMaterialPayoff` / `sowMaterialPayoff` | `materialPayoff` |
| `sowWorkCost` | `workCost` (now published for every rung; `0` = the plant cannot climb to it here) |

`role` stays: it is a fact about the plant, not a rung.

## Knowledge no rung teaches — `standalone_knowledges`

Every knowledge the ladder teaches (each rung's `earns_knowledge` plus every `standalone_knowledges` entry) needs authored client copy: an unlock note in `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` and a practise note in `HudKnowledgeVocab.PRACTISE_NOTES`, both keyed by the knowledge id. A standalone knowledge has no catalog-derived fallback at all; a rung-taught lesson has one but still carries authored text. `tests/knowledge_copy.rs` fails the build when either table lacks a non-empty entry for one (`ritual` and `writing` each shipped blank once).

`knowledge_roster()` derives from the rungs' `earns_knowledge`, so a knowledge taught by a practice
signal instead of a rung (`storage` by rot, the roaming skills by what a band does) is absent from it
unless the config files it. The three roaming skills (`herd_lore`, `travois`, `drives`;
`work-party.md` → "The roaming skills") and `storage` are on the wire, so the config files them:
**`standalone_knowledges`** is a required list of `{ knowledge, branch, area, order }` records. (The
crafts are a bench's, and ride their own `craftKnowledge`, not this roster.)

- `branch` is a **wire token, not a ladder branch** (`roam`, and `stores` under `food` for `storage`,
  which gates both the drying rack and the storage pit and so belongs to neither branch) — no rung sits on it, so it needs no
  enum variant and no ladder machinery to draw as a column. `LadderKnowledgeEntry::branch` is a `&str`
  for this reason (a rung-taught entry's is its branch id).
- `area` must name a member of `areas` (`reach` for the roaming branch, which is why that area is no
  longer empty); `order` is the position in the column, bottom first.
- The roster appends them after the rung-taught knowledges in the config's order, with the
  `discovery_id` that `discovery_id_for` resolves. **`is_step` is read off the rungs exactly as for a
  rung-taught knowledge** (`knowledge_gates_a_rung`): `storage` is a step (it gates `drying_rack` and
  `storage_pit`), the roaming skills are not (no rung waits on them). Pinned on the encoded
  `ladderKnowledge` by `storage_branches::the_published_roster_carries_storage_as_a_step_and_the_roaming_skills_as_capabilities`.
- `validate` rejects a knowledge priced in `knowledge.lesson_costs` that is placed nowhere on the
  roster (no rung teaches it and no standalone entry lists it; the crafts, which ride their own
  `CraftKnowledgeState` list, are exempt), naming it in the load error.
- `validate` rejects an entry whose name resolves to no discovery id, an empty branch, or an area
  outside `areas`; `validate_lesson_cost_coverage` requires a `lesson_costs` entry for every name in
  `roaming_skills::ROAMING_SKILLS`.

A client therefore reads the roaming branch exactly as it reads any other column: the
`LadderKnowledgeState` row's `branch` / `area` / `order`, and progress from
`IntensificationKnowledgeState.knowledges`.


---

## Site relaxations - two lessons open fertile ground beyond the gathering sites

Design: `docs/plan_intensification_ladder.md` rung 3. **Foraging is site-bound**: `plant:wild` asks a gathering
site and nothing relaxes it (no `site_relaxations`). **Cultivate (`plant:tended`) and Sow (`plant:farm`) stand on a
gathering site** (their own rule: Tended as foraging, the Farm with no water rule), and two lessons loosen where:

| lesson | opens | rule (both entries `min_forage_capacity` **80**, separate levers) |
|---|---|---|
| `seed_selection` (earned by working a tended patch) | ground that is already very fertile and near fresh water, ANYWHERE | not a gathering site, `requires_fresh_water` true |
| `worked_land` (earned by working a Farm: plows and irrigation) | fertile ground away from water too | not a gathering site, `requires_fresh_water` false |

A rung declares `site_relaxations: [{ knowledge, site_requirement }]` beside its own `site_requirement`; Tended and
the Farm carry the same two entries, in that order. The rule a faction is judged by is the LAST relaxation whose
lesson it holds (`RungDef::effective_site_requirement`), so a people holding both gets the looser `worked_land`
rule. **A lesson only loosens** - `forage::rung_site_refusal` admits whatever the rung's own rule admits before it
consults a relaxation, so a dry gathering site never loses the Farm. A relaxation needs a base rule to loosen and a
knowledge `discovery_id_for` resolves; both are refused at boot. Cultivate still unlocks on `cultivation`: the
lessons only widen WHERE.

**A refusal the lesson would lift is its own refusal, and it names the NEAREST lesson the faction lacks.**
`SiteRefusal::NeedsLesson` (wire key `needs_lesson`) wins over the ordinary refusal when an unlearned relaxation
would admit the ground; `RungDef::lesson_that_would_admit` returns the first relaxation not yet held whose rule
admits the readings: `seed_selection` for watered ground, `worked_land` for dry. `build_gates::plant_rung_nearest_lesson`
is the one reading the command's message uses (`needs_lesson_message` takes the lesson). A tile no lesson admits
(too thin) keeps its ordinary refusal, and a people holding the lesson reads the ordinary `too_poor` / `too_dry`.
The per-viewer capture sweep keys its cache on the viewer's held lesson set (`held_site_lessons`).
`forage::rung_site_refusal` takes the `knows` predicate as its last argument.
**The wire states that lesson** (`RungQuoteState.needsLesson`, appended beside `siteRefusal`; native dict key `needs_lesson`): `forage::rung_site_verdict` returns the refusal and the lesson `lesson_that_would_admit` picked together (`rung_site_refusal` is its refusal half), and the capture sweep publishes it, so a client never guesses which lesson a refused tile waits on. Empty when the quote is admitted or no lesson would admit the tile; a herd's rung quote carries none. Pinned on the encoded frame by `worked_land::the_quotes_name_a_lesson_until_the_people_hold_the_one_that_opens_the_ground`.

**The lessons open farming and cultivating, never gathering.** A build is declared on a tile a crew already works,
so an off-site tile needs a crew first. `assign_labor forage` admits a crew on ground the root (gathering) rule
refuses only when the highest `places_source` rung admits it for this faction AND the crew is a farming crew: it
names a crop, or the patch already holds the Farm or is being raised to it (`off_site_placing_rung`). A bare gather
on off-site ground is refused whatever the faction knows.

**On off-site ground still at the wild rung a crew takes NOTHING.** The gather season is the one input the take, its
forecast, the assign-time seed, the staffing and the snapshot share, so `forage::gather_season(season, patch,
wild_refused)` zeroes it where `forage::wild_ground_refuses_gathering` (the wild rung through `rung_site_refusal`)
refuses the ground and the patch is not cultivated. Every reader (the labor arm, `take_claims`, the staffing
closures, the work-party forecast query, the assign-time seed, the capture's `seasonal_weights`) goes through it, so
forecast equals actual. A Tended or Farm patch the band holds off-site keeps its season. The build is unaffected: a
declared Cultivate on off-site ground is raised by builders and needs no take.

The catalog row carries `siteRule` (`requiresGatheringSite`, `minForageCapacity`, `requiresFreshWater`) and
`siteRelaxations` (`knowledge` + nested `rule`), in rung-config order, so a client words the hint and draws the
opened ground from data (native dict keys `site_rule`, `site_relaxations`).

## Size tiers and knowledge gains - the Ranch is a big Pen, not a fourth rung

An `enclosed` rung may declare `size_tiers: [{ id, label, label_fallback, min_rings, keeper_ratio_gain,
earns_knowledge }]` (ascending `min_rings` from 1; refused on any other rung). The tier a source stands in is
derived from its footprint every time it is asked (`RungDef::size_tier_for`, `fauna::herd_size_tier`) and
never stored. A fence only grows (`accrue_pen_extension` is the sole mutator of `Herd::pen_radius`), so a herd
never leaves a tier it reached. Shipped: `ranch`, `min_rings` **2**, which is `husbandry.pen_radius_max`, i.e.
the full extension: each ring costs the pen's own 75 work + 6 hurdles, so a Ranch is two deliberate extensions
past the closed fence. Raise `pen_radius_max` before raising `min_rings` past it.

**`keeper_ratio_gain` (1.5) divides the WORK term only.** `fauna::herd_work_keeper_load` feeds
`raw_herders_needed`, `would_be_herders_needed`, `herd_meter_rot`, `herd_upkeep_demand` and the quote's
`upkeepDemand`; the hurdles term keeps `herd_keeper_load` (a fence mends in proportion to the herd it holds).

**`knowledge_gains: [{ knowledge, regrowth_gain }]`** (herd rungs) multiply a herd's managed `r` for each lesson
its owner holds. `Herd::breeding_gain` is stamped at the head of the fauna chain by `stamp_breeding_gains`
(`herd_breeding_gain` folds the gains of the rungs the herd holds or passed) and read by the one managed-rate
function (`rung_regrowth_rate`'s Pen arm and `pen_ecology_for`), on top of the per-species `pen_gain`. A tamed,
unpenned herd holds no rung that names the gain, so it is unaffected. Shipped: `selective_breeding` (discovery
**2023**, cost 20) x **1.25**, applying to a small pen as well as a Ranch.

**The tier teaches.** Keeping a herd whose tier has `earns_knowledge` credits that lesson beside the rung's own
(`credit_tier_lesson`, `SizeTier::knowledge_accrual`); crossing into a tier announces it once on the Corral
channel (`status=tier action=extend_pen tier=<id>`). `RungDef::taught_lessons` is the single list the roster,
the lesson-cost check and the knowledge-tag check walk.

Wire: `LadderRungState.sizeTiers` (`SizeTierState`) and `knowledgeGains` (`KnowledgeGainState`);
`HerdTelemetryState.sizeTier` (the current tier id, empty in none).

## Scenario section

The **rungs** section of a scenario file (`core_sim/src/scenario/rungs.rs`; the loader is
`scenarios.md`). `factions[].rungs` is required (`[]` for none). Each entry is one of two kinds.

**`held`: a rung the source already holds, a setter.** It climbs the branch from the first rung
above the root to the named rung, and each rung passes `build_gates::validate_improvement`, the gate
`build <verb>` runs, before the source is written as that rung's completion leaves it: the position at
the top of the rung in the source's own span, the owner, the committed crop where the rung
`requires_crop`, the neglect counter reset. A rung the source already holds is skipped. Held rungs
apply before the outfit replay, so a later command entry finds them in place. A held pen is fenced
where a Corral queued by the faction's band nearest the herd (hex distance, ties to the lowest
`BandId`) would fence it, through `fauna::pen_site_in_world`, so pens written earlier in the load are
in its taken list; the herd's own tile is the fallback only where that pick finds nothing or the
faction has no band. A held rung is kept by
its crew like any other: with no labor row on it, it rots after its grace.

| key | meaning | refused when |
|---|---|---|
| `held.rung` | The rung id, `branch:rung` (`plant:farm`) | not on the ladder; a branch root; a road or band branch. A **tile** branch (`food_stores`) is held at `at`: the store is placed owned by the faction's band nearest the tile and seated at the rung's top (a pit or granary, so `settlement_stage_config.json`'s store criterion reads it; it needs a crew row to be kept) |
| `held.at` | `[x, y]` of the patch, or of the working | absent for a patch or working; given for a herd; no patch or working there |
| `held.herd` | The herd's scenario id (the `herds` section's `id`) | absent for a herd; given for a patch or working; an id the file's `herds` section does not declare |
| `held.material` | The deposit material of a working | absent for a working; given for anything else; not a deposit on this rung's branch |
| `held.species` | Optional: the crop a `requires_crop` rung commits to; absent takes the rung's default pick | not a flora species; given for a herd or a working |
| `held.store` | Optional, on a tile store rung only (`food_stores` / `goods_stores`): `left_behind` (bool, default false; true leaves the store with no owner, so it is open to every band of its people in reach), `food` (`{ class, amount }`, the band `larder` shape, on a food store), `materials` and `items` (the band `stock.materials` / `stock.items` shapes, on a goods store). Written after the build turn, so nothing is aged, worn or spoiled; a `tribes[].works` entry with no `target_rung` on the held store makes it that tribe's | `store` on a rung that is not a tile store; food in a goods store, goods in a food store; an unknown class, material or item (the stock section's own checks); a class the store does not keep; contents over the room (food capacity, or carry weight for goods) |
| (the entry) | | the same source held twice in one faction; any rung of the climb refused by its gate (the gate's own text, prefixed with the rung id) |

**`build_rung`: a declared build, a command entry.** `CommandPayload::BuildRung` in snake_case, with no
`faction_id` and `band` (the band's scenario id, `null` where `build <verb>` names no band, as on a source verb) in
place of `band_id`. Replayed after the outfit
through `command_seam::apply_build_rung`, the same body the server's `build` handler calls, so it is
refused exactly where `build <verb>` is: a source no band of the faction works, a gate, a pen another
band already holds. `herd_id` is a scenario herd id, mapped to the runtime id at replay. Refused in
pass 1 when `band` names no band in the file, `verb` is not a ladder verb, or `herd_id` is not an id
the file's `herds` section declares.

`progress` is optional: the work already done on the rung the build raises, **in work units of that rung** (the unit its `build.work_cost` is quoted in; the improvement's one position is the rung's base plus it), applied right after the build is declared (`rungs::bank_progress`, through `TileImprovement::set_position`). **A tile build (a store) only.** Refused when it is not finite and zero or more, when the verb is not a tile build, and at or above the rung's whole work (a finished rung is a `held` rung, so hold it instead). The held-rung climb applies first, so a granary build opens on a held pit. Export does not write progress (build progress toward the next rung is not exported).

**Export** writes `held` rungs for the patches and herds the faction owns above their branch's root (a patch with its committed crop) and the workings it has an `extract` row on, and a `build_rung` for each declared climb (deduplicated across the bands it is queued on; a road or band improvement names the declaring band, and one whose band has no scenario id is noted). Build progress toward the next rung is not written.

## The goods_stores branch (#1077)

`goods_stores` is a tile branch beside `food_stores`: root `unhoused` ("No roof") and `storehouse`
(verb `stow`, unlocked by `storage`, `on_completion`, build work 60, upkeep 0.5 work a turn, decay 2
a turn after 3 grace turns). Its capacity and `holds: goods` live in `demographics_config.json` ->
`keeping.fixed_stores`; what shelters under it and how an unkept one falls is
`logistics.md` -> "Goods left in the open wear out". `knowledge.storage_lesson_goods_weight`
(**5.0**) is the food-equivalent of one unit of carry weight of goods lost to the weather or a long
move, fed to the `storage` lesson beside rot. Workbench rows address the storehouse rung by array
index (`/rungs/21/...`).
