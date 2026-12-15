---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/KnowledgePanel.gd"
  - "clients/godot_thin_client/tools/ui_preview/fixtures_knowledge.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/KnowledgePanelController.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/KnowledgeRoster.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_knowledge_vocab.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/knowledge_panel.gd"
---

# The knowledge screen — what your people know

`docs/plan_knowledge_screen.md` §3 and §4. Its own free-floating surface, launched from the Band/City
panel header's action bar beside the `⚒`, showing every knowledge the faction has, is learning, or has
not begun — and the ones it has earned and is not using.

The problem it answers: the intensification ladder's knowledge was earned by practice, announced once
into the event dock's System channel, and otherwise invisible. A player was never told a track
finished, never told what it lets their hands do, and never told they were sitting on a discovery they
had not spent. **The announcement now lands on the TURN ORB instead, and the orb's rows open this
screen** — see `turn-orb.md`, and the entry point below.

## IT IS A READING, NOT A PLANNER — and that is the review question for any change here

No queue, no research order, no pathing, no "next" button, nothing clickable in the tech-tree sense.
A discovery is earned by PRACTICE — you get Penning by keeping tamed herds — so a screen that offered
a plan would teach the exact opposite of how the game works. Selecting a node opens a reading of it
and nothing else.

**The one thing every change to this panel has to be asked: does it read as somewhere you SPEND
something?** If it does, it has taught the wrong thing.

## THE PLAYER-FACING WORD IS *IMPROVE*, NEVER *CLIMB A RUNG*

"Rung" and "climb" are the intensification arc's INTERNAL vocabulary — `RungGates`, `SourceForecast`
and `docs/plan_intensification_ladder.md` keep them, and should. They do not survive contact with a
player: a hex asked to "climb a rung" is a metaphor the game never taught. Nothing in
`HudKnowledgeVocab` says either word, and that is a rule rather than an accident — it is also why the
overlay channel this arc's slice D shipped is `ready_for_improvement` and not the `ready_to_climb` it
was designed under.

## The three node states, and why the third is DRAWN

`known` · `learning` (0..1) · `not begun`. **A track at `0.0` is SHOWN, GREYED.**

`FactionRollup._build_knowledge_block` skipped those outright (`if progress <= 0.0: continue`), and
that skip is what made the whole ladder invisible to a new player: a faction that had learned nothing
rendered an EMPTY zone, so nothing on screen said there was anything to learn at all. Removing it is
half the value of this arc, which is why `KnowledgeRoster` walks the ROSTER — what there *is* to learn
— rather than the faction's progress row, which really does arrive empty on turn one and is absent
altogether for a faction that has learned nothing.

**The craft half takes its `0..1` from the sim's own denominator**, `progress / completion_threshold`,
and a `known` craft reads `1.0` whatever its raw progress says: the sim's `known` flag is the
authority on completion, not an inequality re-derived here.

## "UNSPENT" IS DERIVED, IS NEVER PERSISTED, AND DOES NOT MEAN "NEVER USED"

Nothing in the sim or the client records that a verb was ever exercised, and a persisted latch would
make a claim that cannot survive a reinstall. So the question asked is the one the shipped fields can
answer — **is anything using this RIGHT NOW** — and the label follows the meaning: *"nothing is using
it"*, never *"never used"*. Arguably the better signal anyway: it comes BACK if the player abandons
the thing, where a latch would go quiet forever after one use.

- **A ladder knowledge is in use when one of the faction's sources STANDS ON the step it unlocked** —
  `SourceForecast.improvement_is_done`, i.e. the source's `current_rung` at or above that step.
  **At-or-ABOVE is what kills a per-verb-FLAG test**: a patch reached by `Sow` carries `is_field` and
  no `is_cultivated`, so a flag test reports a faction with a working field as not using its
  Cultivation.
- **A craft knowledge is in use when the faction holds, or is making, something made of it** — any
  recipe of that craft (`RecipeDefState.craft`) whose output the bands carry, or which is on a bench.
  **It is NOT "does a recipe of this craft exist in the ledger"**: the crafting panel publishes ONE
  ROW PER RECIPE, ALWAYS, so mere presence is true of every craft on every turn and would answer
  *in use* for all of them forever. The bench arm is what stops a faction building its first loom
  reading unspent for the whole time it is being built.
- **A knowledge that unlocks nothing cannot be unspent at all.** A capability such as `selective_breeding`
  changes what a pen does rather than unlocking a step, so there is no source that could stand on it.
- **Only a KNOWN node can be unspent.** A track at 40% has nothing standing on it either, and counting
  that would put every unlearned thing in the launcher's nudge.

**Ownership is `count` / `amount`, never `remaining`** — the crafting panel's own rule: a batch that
runs out of units is REMOVED, so a worn-out item and one never made both read `remaining 0`.

### `unspent_testable` IS TWO QUESTIONS, AND THE CONFIG ANSWERS THE FIRST

`unspent_testable` is `is_step` **and** a verb resolved off the catalog (`KnowledgeRoster.unlock_for_track`,
the inverse of each rung's `unlock_knowledge`; `RungGates.RUNG_KNOWLEDGE_TRACKS` is retired)
— that table is what the compose sheet gates on, so reading it backwards is what makes "using it" here
and "allowed" there the same question.

**The two halves catch different faults.** `is_step` comes off the LADDER and is what distinguishes
`selective_breeding` — a capability no rung waits on — from a step. The verb lookup is the client's own table,
and a route rung missing from it would read as a knowledge unlocking nothing at all; that is why
`grade` / `pave` are catalog rungs beside the four food-web verbs.

### Which sources count as the faction's — THREE webs, three answers, and the wire forces each

**A forage patch carries `owner` / `has_owner`, so an ownership scan of every patch is attributable**
— the same test `AttentionController._under_kept_rung_attention` makes, and the reason it can run
outside the band loop. **A herd carries no owner field client-side at all**, so the only way to say
"ours" is through a band's own HUNT ASSIGNMENTS, which is exactly why `_starving_pen_attention` and
`_under_kept_herd_attention` walk assignments instead of `world_herds()`.

**A ROAD IS THE THIRD SHAPE, and the only one where ownership is a BAND.** A road tile carries its
keeper on the row (`has_keeper` / `keeper_band_id`) and has no labor row at all, so
`_kept_roads` joins that id against the player's own band roster — the bool read first, because `0` is
a real `BandId`. A road nobody keeps is not ours whatever rung it holds: the whole free floor has no
keeper, and a worn trail on the doorstep is not evidence anybody learned Roadbuilding.

The road rows reach the HUD through `HudLayer.update_road_network` → `HudBandLaborState.set_roads`, the
road twin of `update_forage_patches`, and `MapView` keeps its own per-tile index for the map draw and
the tile card (those are per-hex questions; this one is a whole-list question).

**A route verb's rung is read through a DIFFERENT FIELD NAME, and that is the one asymmetry.** A patch
and a herd publish their standing as `current_rung`; a road publishes its as `rung`. So
`_roads_standing_on` makes `improvement_is_done`'s own comparison — `HudRouteVocab.catalog_rung_at_or_above(standing, the
rung this verb builds)` — rather than a second rule, which keeps *"is anything using this"* one
question on three webs.

`KnowledgePanelController` resolves all three and hands the arrays to the roster, so the derivation
stays pure. The live herd dict is the authority, never the assignment's launch-time copy: herds
migrate.

**The consequence worth knowing: a PEN whose keepers were all reassigned drops out of the animal
scan**, so Penning can read unspent while the fence still stands. That is the present-tense reading
doing its job — nobody is working it — and it is the same blindness every other herd-scoped producer
in this HUD has.

## THE FILTERS DIM, THEY DO NOT HIDE — and the count and the dimming are ONE predicate

`all` · `learning` · `close` (≥ `CLOSE_FRACTION`, 0.60) · `unused` · `new this turn`, as counts over
one list. A non-matching node keeps its place at `FILTERED_OUT_ALPHA`: the shape of the tree — two
short ladders and a fan — is most of what this screen teaches, and a filter that removed rows would
take that away every time it was used.

**`KnowledgeRoster.matches` serves both the pill's COUNT and the row's DIMMING.** A separate count and
a separate dim both look right on their own while disagreeing, which is the failure that arrangement
produces silently.

**`close` is a subset of LEARNING, not of everything.** A `known` node sits at 1.0 and would pass a
bare `progress >= CLOSE_FRACTION`, putting every finished track into a filter whose whole question is
*what would finish if I kept at it*.

**"New this turn" implies KNOWN.** The controller's diff is a set of keys that FINISHED during the
turn, and within one turn a track cannot un-finish — but a world boundary or a rehydrated save can
hand back a roster in which one of them is no longer complete, and a node marked new while reading
`not begun` is a sentence about nothing. It shipped that way first: an empty tracks row after a
completion rendered `New this turn 1` over a faction that knew nothing.

### The turn diff is ONE diff over BOTH webs, and it is the ONLY one left

The ladder tracks and the craft tracks arrive through different ingests, so a diff per ingest would
make the LAND row's "new" and the CRAFT row's "new" two different rules — and the one that
drifted would be invisible, both rendering as a plausible pill count. One diff over the SAME roster
the panel draws cannot disagree with what is on screen.

**It deliberately did not reuse `FactionReadouts._announce_knowledge_unlock`'s diff**, which answered
a different question: that one was fire-once-EVER per faction+track and survived across turns, because
a nudge repeated is noise. This one is "since the turn ticked" and has to go quiet again next turn.
That other diff is **gone** — the announcement it fed was retired in favour of the turn orb's
freshly-learned row, and the row is built off THIS diff, through the roster. So the client now has one
"a track just completed" detector rather than two, which is the point: two surfaces reporting one
event from two independently-derived diffs is how they come to disagree about which turn it happened
on.

**NO PRIOR VALUE MEANS NO DISCOVERY — and the grain is PER KEY, not per pass.** A fresh connect or a
rehydrated save arrives with tracks already complete and nothing to compare them against, so what has
never been observed seeds the baseline and reports nothing; otherwise every discovery a returning
player ever made lights up as new. (`_announce_knowledge_unlock` guarded the same trap with the same
rule before it was retired.) The empty baseline is distinguished from a faction that knows nothing by
an explicit `UNSEEN_TURN` sentinel rather than by an empty dictionary.

> #### ⛔ "THE FIRST PASS LEARNS NOTHING" WAS THE WRONG GRAIN, AND THE CRAFT HALF PAID FOR IT
>
> **A SECTION CAN ARRIVE LATER THAN THE FIRST PASS.** `Main` dispatches `update_intensification`
> before `update_crafting_catalogues`, and both roll this diff — so the baseline was seeded while
> `_craft_knowledge` was still empty, and the later same-turn refresh early-returned on
> `turn == _diff_turn` and never repaired it. On the next tick every craft the faction had known for
> a hundred turns was in `known_now`, absent from the baseline, and therefore *new*: one
> `"<Craft> learned"` row apiece. It held for the ladder half and failed for the craft half, which is
> the shape a per-pass rule will always have.
>
> `_seen_keys` records every key the roster has EVER carried, and a key not in it cannot be fresh —
> it is folded into the baseline instead, including on the same-turn path, which is the one the
> catalogues actually take. That generalises: any future section that lands after the seeding pass
> gets the same treatment for free.

**HOW THE CURRENT TURN WAS ENTERED DECIDES WHAT A LATER SECTION MEANS** (`_diff_turn_seeded`). On a
SEED turn (the first observation of a world, possibly a load whose sections arrive one by one) a key
that becomes known later on the same turn is a section arriving, and folds into the baseline. On a
TRANSITION turn it is a discovery: the sim resolves discoveries at the boundary and `Main`
dispatches the sections one by one in the same frame, so the ladder and intensification sections
roll the diff first and the crafting catalogues and `army_learning` land after it. A key seen
before the pass, known now and absent from the turn's baseline joins `_learned_this_turn` and the
baseline; a first-seen key still folds silently. That is the single detector for every section,
including the unit sizes, whose `army_learning` is stored by `set_army_learning` and rolled by the
HUD's `_refresh_knowledge_readouts` like any other.

**A second snapshot inside one turn must not re-arm it.** The server re-captures after every command,
and the baseline is the TURN's rather than the frame's — but a key seen for the FIRST time in such a
snapshot still joins the baseline, or it reports as new on the next tick.

## ⛔ THE PANEL BUILDS ITSELF FROM THE CONFIG, AND FIXING THAT MEANT FIXING THE WIRE

Ray, on finding his three new road knowledges missing: *"I would hope that panel would be more dynamic
and be able to create itself from the configuration files of knowledge."*

**The Craft row always worked that way** — its nodes come off `craft_knowledge` in the order the sim
published them, so a fourth craft in `recipes.json` needs no client edit. **Land and Herds were
hard-coded lists, and the reason was that their WIRE was hard-coded too**: the ladder's knowledges rode
as five named `float` fields on `IntensificationKnowledgeState`, so adding a knowledge meant adding a
schema field. That is exactly why the route branch's Roadbuilding and Paving had nowhere to appear and
the header went on saying *"All 8"*.

**So the fix is at the wire, and the panel follows.** The sim publishes a `ladder_knowledge` ROSTER —
one row per knowledge the ladder teaches — and every domain row is built from it:

| | derived from |
|---|---|
| which row | the **branch** of the rung that teaches it (`earns_knowledge`): `plant`→Land, `animal`→Herds, `route`→Roads; crafts ride their own list |
| order within it | that rung's **order**, bottom step first |
| step vs. capability | whether any rung's `unlock_knowledge` names it — `is_step` |

⛔ **`UNLOCKLESS_TRACKS` IS RETIRED, AND THAT IS THE POINT OF `is_step`.** It was a DECLARED set of the
knowledges that gate nothing, and it had to be declared because the client could not tell a knowledge that gates
nothing from one somebody forgot to wire up. The ladder answers that itself now, so a capability hangs
off the end of its ladder because the config says no rung waits on it — and a knowledge that
STOPS gating a rung stops being a step with no second table to remember.

**What is left in the client is COPY, and only copy**: `HudKnowledgeVocab.DOMAIN_BRANCH_LABELS` (the
wire says `plant`, a player reads *Land*) and the two authored note tables. A branch the label table
has never heard of still draws — `domain_label` falls back to the capitalized wire token — because the
panel is built from the roster and a row must never depend on a client table knowing about it.

### DOMAINS ARE ROWS, IT IS NOT A GRAPH, AND AN EMPTY ONE IS NEVER DRAWN

The rung engine models ~4 steps per web and grows by adding BRANCHES, so the screen never needs pan,
zoom or edge routing — and a graph view would spend its whole budget drawing eight nodes' worth of
empty space.

**They were COLUMNS, and the measurement is why they are not** (`docs/plan_knowledge_rows.md` §1):
**domains are the axis that GROWS, and the shipped layout put them on the axis that cannot scroll.**
A column carried a 210px floor and a 20px separation beside a 300px pinned detail pane, so the card's
content minimum was a straight function of the branch count — `230 × domains + 336`. That is ~1,716px
at today's six, and **2,636–3,096 at the ten to twelve `docs/plan_civilization_steps.md` commits**, on
a 1,920 viewport that docked panels have already taken a bite out of. Ten to twelve is the planned
shape, not the stress case.

In rows, **width is a function of ladder DEPTH** — which the design caps at ~4 rungs and forbids
growing — so one fixed card width fits every branch count, and a new branch costs one ROW of height
on an axis that already scrolls. Measured in `knowledge_panel_stress`: **24 branches, 75 knowledges,
card minimum 546 against a fixed 820.**

> ⛔ **THE CLAMP WAS COMPUTED CORRECTLY AND THEN OVERRULED BY THE LAYOUT.** It looks as though `refit`
> already handled this. `KnowledgePanel.refit` raised `max_width` to the room and
> `AutoSizingPanel.fit_width` did clamp the request to it — but `_apply_width` writes that number to
> `size.x`, and **Godot will not render a Control below its `get_combined_minimum_size()`**. The card's
> combined minimum ran straight through `KnowledgeScroll`, whose `horizontal_scroll_mode` was
> `SCROLL_MODE_DISABLED`, and **a ScrollContainer that cannot scroll an axis propagates its child's
> full minimum on that axis rather than absorbing it.** No clamp would have made the columns fit; the
> content minimum itself had to come down. The horizontal axis is `SCROLL_MODE_AUTO` now, which is what
> makes the card genuinely shrinkable — it is required rather than cosmetic, and turning it back off
> restores the defect.

**The shipped ladder teaches TEN, across FIVE branches** — Land: `cultivation`, `seed_selection`.
Herds: `herding`, `penning`, `selective_breeding`. **Roads: `roadbuilding`, `paving`.** **Forestry:
`woodcraft`, `conservationism`. Extraction: `quarrying`.** Craft: whatever `craft_knowledge`
publishes — which is **six domain rows**, the last two arriving with the wood-and-stone branches
(`extraction-workings.md`) and needing no client edit at all, not even a label: `forestry` and
`extraction` are absent from `DOMAIN_BRANCH_LABELS` and take `domain_label`'s capitalized fallback.
**Telling has no ladder branch, so it has no row** — a row appears the turn its first branch
teaches something, which is precisely how Roads got one with no client edit beyond its label. An
empty row is worse than a missing one: it teaches the player that a whole area of the game is closed
to them when in truth it does not exist yet. **War has one row, and it is not a ladder branch:
Unit sizes**, the second client-built domain (below), built from the snapshot's `army_learning`.

### THE ROWS ARE GATHERED UNDER SUBJECT AREAS, AND THE AREA COMES OFF THE CONFIG

`docs/plan_knowledge_rows.md` §5. **Domains grow without limit; areas do not** — an area answers
*"what part of the game is this"*, and that list is short and stable, which is the whole reason there
is a level above the branch: it bounds the thing that grows. Today's six domains render as **three**
headings (Food · Making · Works), because an area with no domains is never drawn — the same rule as
the empty domain row, one level up.

⛔ **WHICH AREA A BRANCH IS IN IS THE CONFIG'S ANSWER.** `intensification_ladder.json` grew a
`branches` table (`"plant": {"area": "food"}`, …), the sim publishes it on every roster row
(`LadderKnowledgeState.area`), and `KnowledgeRoster.build_domains` reads it off the row rather than
off any table in this client. A hard-coded branch→area map would be the retired `LADDER_DOMAINS` bug
one level up: the first branch somebody adds without editing the client would fall out of the screen.
**`HudKnowledgeVocab.AREA_LABELS` holds the WORD and nothing else** — the wire says `food`, a player
reads *Food* — which is the same split `DOMAIN_BRANCH_LABELS` already makes for the branch.

**THE DISPLAY ORDER RIDES TOO, AND IS NOT INFERRED.** `SubsistenceSection.ladderAreas` carries the
config's own `areas` list; areas are PEERS, so first-seen order off the rows would reshuffle the whole
screen whenever a rung was added — the defect that made column order unstable before the roster
carried it. It is a per-world constant, ingested by `FactionReadouts.update_ladder_areas` beside the
roster and cleared with it on a world boundary. **Nothing requires it**: an absent or empty order
still groups, it just orders by first-seen branch, which is what let the client half of this arc land
without waiting on the wire half.

**TWO FALLBACKS, AND BOTH DRAW.** A branch whose descriptor names no area lands under `Other`
(`AREA_KEY_NONE`, always sorted LAST); an area this client has no word for draws under its own
capitalized token, exactly as `domain_label` answers for an unlisted branch. A knowledge that vanishes
because a config edit was incomplete is the worst failure this screen has, and it is one it has
shipped once.

**THE CLIENT PLACES ONLY THE DOMAINS IT BUILDS ITSELF: the craft fan and unit sizes.** The craft fan
(`HudKnowledgeVocab.CRAFT_FAN_AREA`, `making`) is not a ladder branch, so no row of the config's
`branches` table describes it and there is nothing on the wire to read. One constant per domain this
client itself constructs is not the branch→area table above: it names a domain, not a branch.

**UNIT SIZES IS THE SECOND CLIENT-BUILT DOMAIN** (`HudKnowledgeVocab.UNIT_SIZES_AREA`, `war`; built
by `KnowledgeRoster.unit_size_nodes` from `MODEL_ARMY_LEARNING`, the dictionary the order of battle
reads). It is a LADDER (a chain, smallest size first), one node per word of the people's own
`ladder`, key `unit_size_<level>`. **Every label is the faction's own word**, never a typed
"Ten/Hundred/Squad": a modern-ladder people reads Platoon, and the turn orb's `<label> learned` row
comes off the same label. Every level up to and including the learned level is known; the next size is learning,
its progress `(battles_per_size - battles_to_next) / battles_per_size`, shown as a percent like every
other knowledge. **No copy names the battle count**: `battles_per_size` is an opening value, and Ray
expects the bigger sizes to ask for more than battles (a Thousand needing the people's first leader,
for one), so the reading says only *by fighting battles*. A size is learned by fighting, so it
is never unspent-testable, stands under no verb and is never taught by contact; an absent or empty
`army_learning` builds no domain. The Army tab's learned figure is a link that opens this screen.

### FOLDING IS NOT HIDING, AND THAT IS WHY THE DEFAULTS ARE WHAT THEY ARE

A folded heading STAYS ON SCREEN and goes on saying what is inside it — `▸ WORKS   0 known · 0
learning · 2 not begun`. That is what keeps this level's promise the same as the node states' (a `0.0`
track is drawn greyed) and the filters' (they dim, they do not remove): a new player who has learned
nothing is still shown there is something to learn. **The old `_build_knowledge_block` skip drew
nothing at all; that is the difference in kind**, and a heading that stopped carrying its tally would
be that skip wearing a caret.

The rule is one sentence (`KnowledgeRoster.folded_areas`):

> a hand entry wins; otherwise an area is folded exactly when the filter is not `all` and no node in
> it matches that filter.

- **Everything starts open.** An area is never folded for being empty of progress — for a new player
  that would fold the entire screen.
- **`_hand_folds` is `{area_key: bool}`, and the THIRD state is the mechanism**: `true` a hand fold,
  `false` a hand unfold, and ABSENT means *let the filter decide*. That is what makes a hand-made fold
  outlive a filter change while the filter goes on folding and unfolding everything the player has not
  touched.
- **The caret's press negates the EFFECTIVE fold, not the stored one**, which is what makes the first
  press on a filter-folded area open it rather than recording a redundant fold.
- **Fold state dies with the screen** (`close()` and `reset_world_state()` clear it). There is no
  persisted UI state on this screen and this does not invent any.
- **A folded area CLOSES the reading it holds** — one rule, applied in `KnowledgePanelController
  .render()` rather than at each of the three seams that can fold an area, because the toggle already
  says only one reading is ever open and an open reading under a folded heading is the screen lying
  about where it came from. ⛔ **Its claim is made AFTER the area is opened again**, since *"no reading
  is mounted while the area is folded"* is TRUE OF THE DEFECT: a folded area draws no row for the
  block to sit under, so the panel falls back to its empty reserve and the picture looks right while
  `_selected` still names a knowledge. What the player meets is the consequence — the reading
  reappears when the heading comes back, and the next press on that chip CLOSES it.

**THE HEADING'S TALLY IS `_tally_text` OVER THE AREA'S OWN NODES** — the same composition and the same
`TALLY_*_FORMAT` words the header uses over all of them. §5's illustrative *"3 to learn"* is prose, not
a second spelling to author: one home per fact beats matching the phrasing, and a second tally builder
is how a heading comes to disagree with the header above it.

**THE HEADING IS A `PanelContainer` WITH `gui_input`, NOT A `Button`** — the node chip's own rule and
for its reason: a Button is not a Container, so a caret + name + tally face parented to one is never
laid out. It is `FOCUS_NONE`, like the chip and like every other control on this screen (the ✕, the
filter pills, the reading's own ✕): the surface is mouse-driven and the handler reads mouse buttons
alone, so a focus ring here would be reachable by Tab and inert on Enter.

⛔ **THE CARD'S HEIGHT FOLLOWS THE FOLD, AND THE FIXED-SIZE RULE IS ABOUT READINGS.** The detail
block's `DETAIL_BLOCK_MIN_HEIGHT` reserve still holds the card still when a reading opens and closes
(`_assert_card_does_not_breathe`, both axes, both directions). Folding is a change of CONTENT, so the
card shortens: measured at 820x818 with everything open, 820x460 on a zero-match filter that folds all
three headings. That shortening is what folding buys at twenty-four domains — reserving the unfolded
height would leave the card permanently sized for a list it is not showing.

### THE CARD IS A FIXED SIZE, AND THE RESERVED DETAIL BLOCK IS WHAT MAKES IT ONE

A reading is wider and taller than a bare ladder row, so a card fitted to its CONTENT narrows on every
close and widens on every open — and this card is CENTRED in its room, so that is a lurch in both
directions from the middle of the screen on every click. Two mechanisms, and both are load-bearing:

- **`refit` applies `PANEL_WIDTH`, never the content's demand.** `target_width` is the panel's ACTUAL
  width now rather than the nominal floor it was, clamped only by the room
  (`clampf(room.size.x, PANEL_MIN_WIDTH, PANEL_WIDTH)`), so `fit_width(0, 0)` has nothing left to fit.
- **The detail block is mounted in BOTH states at `DETAIL_BLOCK_MIN_HEIGHT`** — open, and empty. The
  body's minimum height therefore does not change when a knowledge is opened or closed; the gap
  simply moves from the bottom of the list to under the open row. That constant is MEASURED against
  the tallest open reading the shipped copy produces, not chosen: a shorter reserve does not break
  the layout, it only lets the card breathe again. **The empty state carries no words at all** — the
  block is a RESERVE, not a prompt, and the sentence that used to stand in it told the player to
  click on the things they were going to click on anyway.

Asserted as the CONSEQUENCE rather than as either mechanism (`_assert_card_does_not_breathe`), so it
survives a different implementation of the same promise: **both axes, on the open AND on the toggle
back**. Width alone passes with the height reserve deleted; opening alone passes with a card that
grows and never comes back. Measured at 1920×1080: **820 × 477 in all three states** at the original 184 reserve; the reserve is now 190 (`writing` is the tallest reading), which lifts the card by those 6px to 820 × 483.

### SELECTION IS A TOGGLE, AND IT NEEDS NO NEW STATE

`PAYLOAD_SELECTED` is a knowledge key whose EMPTY STRING already means *nothing is selected* — the
panel mounts the detail block empty for it — so a toggle is "set the key, or set it back to empty".
Pressing the open chip closes it; pressing a different one MOVES the reading. **Only one is ever
open**, and that is not fussiness: several at once would make the panel's height a function of how much the player
had poked at it, on a card centred in its room.

`Escape` closes it too, and the reading carries a `✕`. The `✕` emits its own `detail_closed` rather
than `node_selected` with the open key — a close routed through the toggle happens to work only
because of what is currently selected. `Main.escape_claimant` gained `ESC_KNOWLEDGE_DETAIL`, ranked
after `work_inspector` (that is a DIALOG; this is a paragraph inside a card, so it is the outermost of
the dismissible surfaces) and ahead of `ESC_PAUSE` (a surface with an explicit dismiss answers ESC
before ESC means "leave the game"). ⛔ **It claims the key only when a READING is open, never merely
because the screen is** — with the screen up and nothing selected ESC still falls through to the pause
menu, which is what `close_detail` returning `false` and `is_knowledge_detail_open` reading the
SELECTION rather than the panel's tree are for.

> ⛔ **THE ORB'S HAND-OVER FORCES OPEN AND MUST NEVER TOGGLE.** `open_on_filter` sets `_open = true`
> and leaves `_selected` alone. Now that selection toggles, an external open routed through
> `_on_node_selected` would **close** the row in the one case where the player already had that exact
> knowledge open — the one case where the orb's row appears to do nothing. It takes no key parameter
> either, the orb handing over a FILTER and nothing else today.
>
> ⛔ **AND IT CLEARS `_hand_folds`, because a hand entry BEATS the filter.** A fold the player left
> standing outlives the hand-over and swallows the discovery the row just named: fold Food, leave the
> screen open, tick a turn, press *Penning learned* — the screen lands on `new` with Food still shut
> and Penning's chip not drawn at all, which is the exact outcome this entry point exists to prevent.
> `close()` already clears them, so the defect bites only while the screen is OPEN — which is the case
> the hand-over was built for. **An external hand-over is a RE-PRESENTATION of the screen**, so it
> starts from §5's own default, everything open, precisely as a freshly opened screen does.

⛔ **THE ROSTER CARRIES NO FACTION, AND THE PROGRESS LIST DOES.** A faction that has learned nothing has
no `intensification_knowledge` row at all — the sim skips it — so a roster carried on that row would
leave a new player's screen EMPTY, which is the exact regression this whole arc exists to have fixed.
Two sections, and the split is load-bearing.

⛔ **THE ROSTER IS ALSO WHAT THE TURN DIFF WALKS.** `_diff_model` carries it for the same reason
`model` does: without it the diff sees no ladder nodes, `_seen_keys` never learns them, and no ladder
discovery can ever be reported as new.

**A LADDER domain draws the rail BETWEEN its rungs; the CRAFT fan draws none.** Its nodes are ORDERED
— each earned by practising the one below — and the connector between two chips is what says so; a
craft is learned by working its material and gates recipes rather than a next step. **That is a
property of the domain descriptor, not a branch in the renderer.** It is the column rail's rule
rotated ninety degrees, and only the ladder's connector carries `RAIL_META`, so *"a ladder draws its
rail and the craft fan draws none"* stays a claim about the TREE rather than about a pixel.

**A chip carries no "gates nothing" tag.** What a lesson does is the reading's job (`NODE_NOTE`, and the
`Where, now` line on click); a tag on the face said less, and was wrong for any knowledge the verb lookup
could not resolve (the deposit branches' Woodcraft, Conservationism and Quarrying). `NODE_UNSPENT_TESTABLE`
survives for one purpose: it decides whether the unspent mark can be asked of a node at all.

## A NODE CHIP IS A `PanelContainer` WITH `gui_input`, NEVER A `Button`

**Both halves of this were shipped wrong first, and both are invisible to a bounds assertion.** A
Button is not a Container, so a `glyph + name` face parented to one is NEVER LAID OUT — the children
pile up at the origin and the chip's height stops being a function of its content — and a `flat`
Button ignores its `normal` stylebox outright, so the SELECTED state was an override reaching nothing
the widget draws. It rendered, at the wrong height, with no visible selection.

`BandCityPanel._make_tab_button` records the identical finding for the identical reason. Follow it.

**The selection is the chip's own stylebox** — the faint wash this HUD gives a live selection inside a
`SIGNAL` border on all four sides, with identical content margins in both states so selecting a chip
never moves the ones beside it. A border rather than the column layout's leading bar: a bar down one
edge said *this row of a column*, and on a horizontal run it reads as a connector to whatever is left
of it.

**The chips ride in an `HFlowContainer`, and that is what keeps the card bounded.** It wraps, so its
own minimum width is only its WIDEST CHILD — one chip — rather than the sum of the ladder. An
`HBoxContainer` would put the whole ladder back into the card's minimum, which is the column layout's
defect on the other axis. The connectors carry the spacing (both flow separations are zero) so a
wrapped chip lands at the same pitch as one that did not wrap.

### THE UNSPENT STATE HAS THREE CARRIERS NOW, AND ALL THREE ARE WIRED

The whole point of the state is that the player has not noticed it, so it has to be legible without a
click — and the clause row that used to sit under the node's name (`◇ nothing is using it`) has
nowhere to go under a chip. So:

- **the `◇` mark ON the chip**, in `WARN`, the tint the tally's unspent clause takes;
- **the chip's own `tooltip_text`** — the unlock note, with the clause APPENDED rather than replacing
  it, the two saying different things;
- **the reading's state line**, `Known · nothing is using it`.

Dropping any one of them is a state the player can only find by opening the reading, which is the
defect the clause row existed to prevent.

### THE EMPTY-FILTER NOTE RIDES ON THE FILTER ROW, AND THAT IS A SIZING RULE

It hung in the pinned detail pane because a banner drawn ACROSS the columns would have read as a
replacement for the list rather than as a note about it. There is no pinned pane to hang in now, and
the filter row answers the same objection better: it is a note about the FILTER, and it sits beside
the pill that earned it. `EMPTY_NOTE_META` and `FILTER_EMPTY_FORMAT` are unchanged.

⛔ **ON the row, not UNDER it, because `_header` is outside the scroll and `_header_height()` feeds
`fit_to_content`.** Mounted as a row of its own, the caption grows the card by its own height the
moment a player presses a pill that matches nothing — measured at **477 → 499** (at the 184 reserve), which is the lurch
the reading's reserve exists to prevent arriving through the other surface. A pill is a `Button`
styled by `HudStyle.apply_pill_toggle`, so its vertical padding is `PILL_PADDING_V` (4) and not the
`BUTTON_PADDING_V` (9) a plain button carries — and a `FILTER_FONT_SIZE` line inside that padding
still clears an `EMPTY_FONT_SIZE` Label. **`PILL_PADDING_V` is the constant this rests on**, so that
is the one to re-measure against if it moves; `BUTTON_PADDING_V` is not. Riding the row therefore
costs NOTHING whether the note is present or not — no reserve, and no permanent dead band under the
pills to pay for a caption that is usually absent.

**The WIDTH it adds is real and is not the binding term**: the header's title row (title + tally +
`✕`) is wider than the pills plus this note, so the card's combined minimum is unmoved — **717
against the fixed 820** with the note up. That is the one way this placement could push the card past
`PANEL_WIDTH`, so the preview chapter asserts it rather than leaving it to a longer clause or a sixth
pill to discover.

## The inline reading uses `FactionReadouts`' copy, and authors only the half that did not exist

Three side-by-side sections, in the prototype's order — **does · where · how**
(`docs/knowledge_rows_ux_proposal.html` → `detailFor`), which is the design. The pinned pane read
does · how · where; laid out as three columns, *where it stands now* belongs beside *what it lets you
do* rather than after the practice note.

- **What it lets you do** — `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES`, READ rather than re-authored, so
  the reading and any other surface naming a discovery cannot describe it differently. **That table
  outlived the announcement it was written for**: the one-shot System note is retired (§5) and the
  table is not, this reading being its reader now. See `band-readouts.md`.
- **Where, now** — a COUNT of the faction's sources standing on it. **Never a jump**: a discovery
  unlocks a verb across the whole map, so there is no one hex for `focus_on_tile` to land on, which is
  why the knowledge rows are non-locating. **A node not yet learned has no "where" at all**, so the
  kicker itself changes to `DETAIL_NEEDS_HEAD`: "0 sources" would read as a shortfall rather than as a
  thing not yet learned. **A known knowledge with no place to point at gets no column** — the roaming
  skills, selective breeding, unit sizes, and `writing` with no books row: `_where_text` answers `""`
  and the reading draws two columns. **A node not begun has no middle column either**: the state line
  already says *Not begun*, and how to begin is the third column's answer. It used to fill the slot with a sentence saying there was nowhere
  to look, which Ray could not parse.

**The reading's copy says what is, in the player's words** (Ray, on #986's PR): no negatives about how
a thing is NOT done ("not researched"), no "stands on it" (the ladder's internal picture; the player
word is *use*), and an empty case leads with what the player can do (`Ready to use …`).
- **How it is learned** — `HudKnowledgeVocab.PRACTISE_NOTES`, which is the half that existed NOWHERE
  in the client. The rule lived only in a Rust doc comment on `intensification_ladder.json`
  (`_comment_earns_knowledge`, one per rung) and a player was never told any of it, which is most of
  why the ladder read as something that happened TO them.

**The state line above them keeps the block METER**, which the chip could not (`METER_CELLS` is still
live for it) — and with it the `progress * HudConst.PROGRESS_PERCENT_SCALE` conversion, `meter_bar`
grading a `0..100` score where every node's progress is `0..1`. Dropping that is how the faction
page's meters shipped EMPTY, indistinguishable from an unstarted track beside a live percent.

**One column's body width is DERIVED, never typed** — `PANEL_WIDTH` less the card's chrome and the
scroll gutter, less the block's indent and right margin, less the bar and its gutter, less the gutters
between the columns, shared out between `DETAIL_SECTION_COUNT`. The chrome and gutter terms are not
optional: a width derived from `PANEL_WIDTH` alone makes the reading's minimum the card's OUTER width,
which is wider than its interior, so the horizontal scrollbar would show on every frame of a card that
fits.

**`PRACTISE_NOTES` IS AUTHORED — but it is COPY now, not structure.** The roster carries the branch and
order of the teaching rung, so the client no longer needs a table to know WHERE a knowledge sits; what
these sentences add is HOW it is practised, which the wire does not carry. They are a transcription of
the config, which is authoritative — `plant:wild` earns `cultivation`, `plant:tended` earns
`seed_selection`, `animal:wild` earns `herding`, `animal:pastoral` earns `penning` (the pen rung teaches nothing), `route:trail` earns `roadbuilding`, `route:dirt_road` earns `paving`. **Re-read the
config, do not re-word them, if a rung's `earns_knowledge` ever moves.**

⛔ **A KNOWLEDGE WITH NO NOTE STILL DRAWS, AND SO DOES ITS SECTION.** Absence leaves the column with
less to say; it never removes the section and never removes the node. That is what keeps the roster wire-driven: if a missing sentence could suppress a row
entry, adding a knowledge would be a client edit again.

**The player-facing NAME is the sim's** (`display_name`, resolved from the knowledge id: underscores to
spaces, each word capitalized), read back through `FactionReadouts.knowledge_label`. The hard-coded
`KNOWLEDGE_TRACK_LABELS` table is **retired** — it doubled as the declared track list, and both of its
jobs are the wire's now.

**The two "leave more standing" clauses are the `learn_multiplier`** and appear on exactly the two
tracks earned by DRAWING from a source. A rung-3 source is tended rather than drawn from, so the floor
axis has collapsed there and the clause would be a lie on the other three.

## THE LAUNCHER, AND THE PIP THAT IS NOT PART OF THE DESCRIPTOR

A second `register_action` entry beside `ACTION_CRAFTING` — the same
`{id, glyph, tooltip, enabled, sprite}` descriptor, the same `action_invoked` edge, the same three
mounts. **The second entry is what proves the registry is one**: it took a descriptor and a relay and
no geometry at all. `knowledge_requested` is its named relay, and unlike the `⚒`'s it resolves NOTHING
— knowledge is per-FACTION, so there is no subject to look up and no empty-subject case to guard.

### THE FACE IS BUNDLED ART, ON THE BUTTON'S OWN `icon` SEAM

The launcher wears the drawn CAIRN (`assets/icons/hud/cairn.png`, resolved by
`HudSprites.for_mark(HudKnowledgeVocab.LAUNCH_MARK)`), and it wears it as the `Button.icon` PROPERTY,
never as a child — a `Button` is not a Container, so a child of one lays out by anchors and would draw
beside the face rather than on it. `ACTION_SPEC_SPRITE` is the descriptor key that carries it, and it
sits INSIDE the descriptor contract rather than beside it like the pip does: the texture is resolved
ONCE by the registrant at wiring time, so the mount rebuild copies a value and never performs a
lookup. Art OR glyph, never both — the sprite branch leaves `text` empty, and `LAUNCH_GLYPH` (`▲`) is
now the FALLBACK face rather than a placeholder, drawn when `for_mark` returns `null`. The `⚒` passes
no sprite, which is what makes the parameter an option on the descriptor rather than a new
requirement.

**`expand_icon` IS OFF here and ON for the compose sheet's quarry picker, and the difference is the
button's WIDTH.** Godot's expanded-icon layout fits the art into the box left after the stylebox
padding *and* after a further subtraction of `icon_max_width`; on a row-wide picker that is
imperceptible, on a 24px face it is a negative number, and the first cut of this rendered the cairn as
a two-pixel speck. `icon_max_width` alone sizes the art exactly, so nothing is lost by turning
expansion off.

**An art face is re-padded, because the ghost chrome pads for a LABEL.**
`HudStyle.BUTTON_PADDING_H/V` are 11 and 9 — a glyph simply overflows that box, an icon does not — so
`_repad_button_for_sprite` re-asks `HudStyle.button_styleboxes` for the same ghost set and changes
only the content margins to `ICON_BUTTON_SPRITE_PADDING`. That constant is DERIVED
(`(ICON_BUTTON_SIZE - ICON_BUTTON_ICON_MAX_WIDTH) / 2`), so an art-bearing action's minimum comes out
at exactly `ICON_BUTTON_SIZE` and it cannot grow the icon family apart from a glyph one. Verified in a
frame at all three mounts, the collapsed rail included, in `knowledge_launcher_mark{,_rail,_bar}.png`
— and with the pip over it, which is the normal case here rather than an edge one.

**The PIP is pushed through its own seam (`set_action_pip`), and that separation is load-bearing.**
`register_action`'s contract is that a descriptor is DECLARED at wiring time and never a function of
snapshot state, which is what keeps the bar's geometry off the render's hot path; a pip is restated
every turn. So:

- it is stored on `_action_pips`, which **survives a mount rebuild** — the buttons are thrown away
  wholesale whenever the panel re-homes its actions (a dock change, a collapse), and a count that
  lived only on the node would vanish on a dock flip and come back on the next turn tick;
- it is drawn as an **anchored, mouse-transparent child INSIDE the button's own rect**. A Button is
  not a Container, so such a child contributes nothing to the parent's minimum size — which is exactly
  the property wanted: a badge that took layout width would make the action bar's minimum a function
  of a snapshot count.

### OPENING THE SCREEN DOES NOT CLEAR THE PIP

§4 says it "clears when the screen is opened". What actually clears an unspent count is USING the
knowledge, and a pip that went quiet on a look would tell the player they had dealt with something
they had not. The count is derived fresh every push (`unspent_count`), so it goes away exactly when a
source starts standing on the discovery — the honest trigger, and the one the state's own definition
already gives.

### …AND IT IS PUSHED FROM THE KNOWLEDGE INGESTS AS WELL AS FROM `update_band_alerts`

`Main` dispatches each snapshot section INDEPENDENTLY and only when it CHANGED, so a delta whose
`populations` are byte-identical skips `update_band_alerts` entirely — and that was the one seam the
pip was pushed from. A turn that finishes a track and moves nobody would leave the count a turn stale
on the one surface that exists to announce it. `update_intensification` and
`update_crafting_catalogues` push it too. Populations move on nearly every turn, and "nearly" is what
made this latent rather than absent.

## THE ORB'S ROW OPENS THIS SCREEN ON A FILTER, AND `open()` COULD NOT DO IT

`open_on_filter(filter)` exists because **the live filter is CONTROLLER state that survives a close**,
deliberately — which node the player is reading and which filter they set outlast a turn tick, exactly
as the crafting ledger's fold state does. So the launcher's plain `open()` reopens on whatever the
player last set, and a row that has just said *"Penning learned"* would land them on a list that need
not contain it.

- **`knowledge_learned` → the `new` filter**, the list holding the discovery the row just named.
  `TurnOrbController` owns that mapping; this controller just takes a filter.
- **IT OPENS, IT NEVER TOGGLES.** The launcher glyph is a toggle because pressing it means *show me /
  hide it*; pressing an attention row means *take me to this*, and a press that closed the screen
  because it happened to be open already would answer a question nobody asked. It re-renders either
  way, so an already-open panel redraws on the new filter.
- **The SELECTION is left alone.** A filter is a question about the list, not about the node being
  read, and throwing a reading away to answer it would lose the one thing the reading is for.

`nodes()` is the other seam slice C added: the flattened roster, exposed rather than re-derived per
reader, because the walk behind it resolves the faction's patches, herds, kit and bench. The rows
draw it, the pip counts it and the orb's row is built off it — one derivation, so no two of the three
can answer differently about one discovery.

**AND ONE WALK PER SNAPSHOT, WHICH IS WHY `unspent_count_of(roster)` EXISTS.**
`HudLayer._refresh_knowledge_readouts` asks two questions of one snapshot — the pip's number and the
orb's row — and building `nodes()` for each is a second walk of the whole player world for one
answer, on a seam that runs on every delta carrying populations, knowledge or catalogues. It shipped
that way first and **the render harness caught it as a flake**: `band_panel_preview`'s queue
auto-scroll gesture is bounded by a frame budget, and the extra per-snapshot walk was enough to leave
it 53px short of the 56px it drives for — two failures in five runs against none in four at `main`,
and none in five once the walk was shared. `unspent_count()` is the same expression over its own
`nodes()`, so the two entry points cannot drift.

**Asserted, never screenshotted** (`_assert_opens_on_filter`): a screen opened on the wrong filter
renders a perfectly ordinary card. The claim is read off the DRAWN chrome — the lit pill is the one
whose `normal` stylebox carries an opaque fill, every quiet pill sitting at `HudStyle.PILL_QUIET_ALPHA`.
**The screen is parked on a DIFFERENT filter first, through the real pill**, which is what makes the
landing falsifiable: the whole job of `open_on_filter` is to override retained view state, so a
fixture that opened a panel already sitting on `new` would pass with the branch deleted. The block
ends by proving the entry point is not redundant — parked on `unused` again, a plain launcher open
comes back on `unused`.

## THE KNOW TAB IS DELETED, AND SETTLING AND DISCOVERIES ARE REHOMED RATHER THAN RETIRED

The faction page drops to three zones — Faction · Work · Parties — so `FactionRollup.build_knowledge_zone`
and `_build_knowledge_block` are gone, along with `ZONE_KNOWLEDGE`, `ZONE_KNOWLEDGE_WIDTH`,
`ZONE_TAB_KNOWLEDGE`, `FACTION_HEADER_KNOWLEDGE` and `FACTION_KNOWLEDGE_KNOWN`.

**Settling and Discoveries move to the `band` zone. Neither is knowledge** — neither is earned by
practice and neither unlocks a verb — which is exactly why they did not follow the craft tracks out.
What they state is what the faction has BECOME and what it has FOUND, and "who is this faction" is
that zone's question, so they belong there on the merits rather than merely being left over.

**The band zone scrolls, so neither block can be dropped for a short box.** The faction page's band
zone sits inside the same sanctioned scroll the band page uses; the full block reads **589px** against a
horizontal dock's 358px box and a scrollbar carries the rest.

**The shell threshold follows by derivation**: it is a sum over the LIVE zone list, so the page's flip
moved from 1569 to the 1190 a band's three cost. The harness's equality claim now pins the SEPARATOR
COUNT — two gaps between three columns — which is the term that was wrong when the page had four.

## LEARNING BY CONTACT IS READ HERE, ON THE NODE IT TEACHES

Issue #531 (`docs/plan_contact_and_logistics.md` §Settled by #531; the sim's as-built is
`connections.md` → "Knowledge is the third rider"). A people learns a discovery it lacks by being
around another people that knows it, and the wire's `contact_lessons` carries one row per discovery
the VIEWER's people is being taught that way: `{discovery_id, knowledge_id, subject_faction,
channel, credit}`, naming the strongest source.

**This screen is its home because it is where the player already reads progress toward a knowledge.**
Every tag contact can teach is a ladder knowledge or a craft, which is to say a node here; the
subsistence rows carry a `knowledge_id` too, but they speak about a SOURCE, and a lesson belongs to the
people rather than to any hex. A tag that is not on the roster has no node and draws nothing.

- **The join is by knowledge id, on the node.** `KnowledgeRoster.contact_lesson_for` attaches the row
  as `NODE_CONTACT_LESSON`; a ladder node keys on its `knowledge_id`, a craft on its craft id, which
  is the same tag. **A KNOWN node never carries one**, whatever the list says: the sim already drops
  a discovery the viewer knows, and the guard covers a frame where progress has landed and the list
  has not.
- **One sentence, composed once** — `HudKnowledgeVocab.contact_line`: *"Learning Penning from the Red
  Hill people — by trade"*. The people's name is `FactionMark.faction_name` over `faction_names`; the
  row carries only the id. The channel tail is `CONTACT_CHANNEL_CLAUSES` (0 watching, 1 trade, 2 their
  road); a code it does not know drops the tail and keeps the who.
- **Three carriers, the unspent state's rule**: the `⇄` mark on the chip (`CONTACT_MARK`, in
  `SIGNAL`), the sentence plus its per-turn rate appended to the chip's tooltip, and the clause on the
  reading's state line, whose own tooltip is the rate.
- **The rate is TURNS TO LEARN, never a percent a turn** — `contact_rate`: what is left of the track
  (`KNOWLEDGE_COMPLETE` less the node's progress) over the credit, rounded up, as *"~3280 turns at
  this rate"*. Shipped credits run under 0.0005 a turn, which a one-decimal percent printed as `+0.0%`
  beside a chip saying the people is learning it. A credit at or below zero draws no rate line.
- **The clause rides ON the state line, never under it.** A row of its own grows the open reading
  past `DETAIL_BLOCK_MIN_HEIGHT` for exactly the nodes that carry one, and the card breathes on open.
  Measured with three lessons staged: 820 × 648 open, closed and for every node on the roster.

**The ingest is `FactionReadouts.update_contact_lessons`**, reached from `Main` through
`HudLayer.update_contact_lessons`, which re-runs the knowledge readouts because the list can move on
a turn that moves nobody. Whole-vector on both wire paths: absent on a delta means unchanged, and
`reset_world_state` clears it with the other per-world knowledge.

Asserted in the `knowledge_panel` chapter's `_contact_lesson_frames` (the sentence, the four node
states, the unknown channel, the marks, the clause's node and tooltip, and the whole-roster
no-breathe walk re-run with the lessons staged); the frame is `knowledge_panel_contact.png`.

## Verification

`tools/ui_preview/chapters/knowledge_panel.gd`, and **most of it is PNG-less on purpose**. Every claim
this screen makes renders as a plausible picture whatever it says — a pill reading `2`, a greyed row,
the clause *"nothing is using it"*, a `3` on the pip — so the derivation is asked of `KnowledgeRoster`
directly with models staged in the chapter, and the frames are for the LAYOUT alone.

**The fixtures derive their standing rung and never state it** (`fixtures_rung.gd`), the whole test
tree's rule: `improvement_is_done` reads one wire field, so a hand-built source that omits
`current_rung` reads as *nothing has been built here* — a plausible frame with every other assertion
green.

**A herd fixture is keyed `id`, not `herd_id`.** `HudBandLaborState.find_world_herd` matches on `id`,
so the other spelling is invisible to the assignment walk and every animal claim reads "nothing is
using it" for a reason that has nothing to do with the code under test. It cost a run.

**The chip and the filter pill are driven with REAL POINTER INPUT**, never `pressed.emit()` — the
chip has no signal of its own to fake, and the harness contract's reason applies either way: an
emitted signal passes on a control that is covered, zero-size or filtered out of the hit test, which
is exactly the shape this chip shipped in first.

**`fixtures_knowledge.gd` is the shared roster fixture**, in the wire's own shapes, used by the
`knowledge_panel` / `turn_orb` / `herd_graze_pen` chapters and by `band_panel_preview`. It is a
TRANSCRIPTION of the shipped ladder and deliberately not derived — a fixture that recomputed the roster
would pass against a producer that had stopped producing one. That the transcription matches the config
is the SIM's claim (`the_published_roster_places_every_knowledge_the_ladder_teaches`); what the fixture
proves is that the client renders whatever roster arrives.

⛔ **SO IT CARRIES ALL TEN KNOWLEDGES AND ALL FIVE BRANCHES, and a SHORT transcription is a defect
rather than a smaller fixture.** It held `plant` / `animal` / `route` alone for one slice, and the
subject-area claims written against it therefore described a FOUR-domain screen no server sends —
`Making == [craft]`, where the shipped answer is `[forestry, extraction, craft]`. A transcription
missing a branch passes against a producer that has stopped producing the rest, which is the one
thing this file exists not to do; **re-read `intensification_ladder.json` rather than deriving or
guessing the orders** when the ladder grows.

⛔ **AND A HARNESS THAT PUSHES NO ROSTER RENDERS NO LADDER ROWS**, which is the honest consequence of
the panel building itself. The `ui_preview` prologue pushes it once so every chapter has one.

**THE FALSIFICATION RUNS IN THE REMOVAL DIRECTION** (`_assert_the_roster_builds_the_rows`, claim 4):
a knowledge dropped from the roster leaves the panel and the tally shrinks with it. It needs no config
file, and nothing in the client names the dropped knowledge — so if the node survives, the panel is
drawing from something other than the wire.

⛔ **TWO SHAPES, AND MIXING THEM IS SILENT.** The wire's per-faction row carries its tracks under
`knowledges`; every GATE in this client (`RungGates`, `RungLadder.track`) takes the flat
`{track: 0..1}` map `faction_tracks` hands back. A gate handed the wire row reads every track as `0`,
which renders a perfectly ordinary frame with every rung honestly refused — so `band_panel_preview`
keeps `_standing_knowledge_row` and `_standing_knowledge_tracks` under separate names.

**Frames:** `knowledge_panel` (the whole screen, mixed states — six domain rows, the rails between
their chips, the craft fan with none) · `knowledge_panel_untouched` (**the frame this arc is about** —
a faction that knows nothing, every node drawn and greyed, where the old faction-page block rendered
an empty zone) · `knowledge_panel_detail` (a node selected, the reading open UNDER ITS OWN ROW, its
three sections and the `SIGNAL` bar) · `knowledge_panel_filtered` (a filter live, so the DIMMING is in
a frame) · **`knowledge_panel_stress`** (24 synthetic ladder branches — §1's own stress figure and
twice the planned shape — with the card still at its fixed width and the list scrolling instead) ·
`knowledge_launcher_mark` / `_rail` / `_bar` (the CAIRN on the launcher's face, one per action mount —
subject row, collapsed rail, bar — with the pip over it on the first two, which is the normal state
for this action rather than an edge one) · **the four AREA states**: `knowledge_panel_areas`
(everything open, the default — three headings over six domain rows, each heading carrying its own
tally), `knowledge_panel_area_filtered` (a filter folding the area it does not match, which still says
what is inside it), `knowledge_panel_area_hand_fold` (a hand-made fold still shut on the way back to
`All`, beside the filter-folded area that has opened again — the state a rule keyed off the filter
alone cannot produce) and `knowledge_panel_area_fallbacks` (both degenerate branches drawing, under
`Husbandry` and `Other`, beside the ordinary headings rather than alone).

**THE GROUPING AND THE FOLD RULE ARE ASSERTED THROUGH `KnowledgeRoster`, not read off a Label** — a
folded heading and an open one are both perfectly ordinary pictures, and only the SET says which is
which. `fixtures_knowledge.gd` carries `ladder_areas()` (the config's whole `areas` list, the three
empty ones included, so *"an area with no domains is never drawn"* is falsifiable) and
`ladder_roster_with_fallbacks()`, which appends one row per fallback: `salvage` naming no area at all
and `dairying` naming a `husbandry` this client has no word for.

⛔ **THE DIM-DON'T-HIDE CLAIM IS SCOPED TO THE OPEN AREAS NOW**, which is this arc's own narrowing
rather than a relaxation: a filter folds what it does not match, so a claim over every node on the
roster would ask whether a folded area's rows are on screen. `_assert_filter_dims_rather_than_hides`
asserts the dimming within the open areas AND that every area the filter folded kept its heading, so
the narrowing cannot become a hole. **And the empty-filter note's size claim moved to
`panel._header_height()`** for the same reason: a zero-match filter folds every area, so the CARD
legitimately shortens on that press, while the term the note could actually break — `_header` sitting
outside the scroll and feeding `fit_to_content` — is unmoved by the fold.

**The stress roster is built in the chapter from `KnowledgeFx.ladder_roster()`'s ROW SHAPE**, not from
a config and not from the sim: the panel builds itself from whatever roster arrives, so a synthetic
one is exactly what tests that. It asserts the card's WIDTH *and* `card().get_combined_minimum_size().x`,
because a card can be SET to 820 while demanding more — which is precisely how the old clamp was
overruled. It restores the shipped roster afterwards; this HUD is long-lived and every later chapter
is written against the real ladder.

## A world that arrives already knowing things must not announce them

`_update_learned_this_turn` answers *"what became known since the turn ticked"* by comparing the
roster's KNOWN set against `_known_at_turn_start`. Three pieces carry it: `_seen_keys` (every key the
roster has ever declared), `_known_at_turn_start` (the baseline) and `_diff_turn` (the turn the
baseline belongs to).

**The baseline is seeded from ONE frame, and `Main` does not deliver a knowledge world in one
frame.** `Main._apply_snapshot` dispatches sections independently and only when they CHANGED, in a
fixed order: the ladder's ROSTER (`update_ladder_knowledge`, a per-world constant) before the
faction's PROGRESS row (`update_intensification`), with `update_crafting_catalogues` later still —
**and all three refresh the readouts**, so the diff can roll against a half-populated model.

**That is what shipped the "learned" storm after a load.** Loading a save reloads `Main.tscn`, so
every controller is a NEW object with `_diff_turn` at `UNSEEN_TURN` — `reset_world_state` is not
even involved, and a partial reset was never the candidate. The first frame of the loaded world then
rolled the diff twice:

| | `_seen_keys` | `_known_at_turn_start` |
|---|---|---|
| after the ROSTER (refresh #1, turn 71) | all 7 knowledges | **empty** — no progress had arrived |
| after the PROGRESS row (refresh #2, same turn) | unchanged | **still empty** |

The second pass is where the repair should have happened, and it could not: the same-turn fold was
over keys seen for the **FIRST time**, and those keys had been spent one refresh earlier. Turn 72
then found three long-finished tracks known and absent from the baseline, and the orb announced
*"Cultivation learned"*, *"Seed Selection learned"* and *"Herding learned"* for knowledge earned
forty turns before the save. Reproduced against the reported save (`thirdsave.shdw`, turn 71) by
driving the real entry points in `Main`'s order.

**A new game hides it completely**, which is why it survived so long: turn one's tracks are all
`0.0`, so an empty baseline is the truth and the bug has nothing to say.

**The rule that actually holds is about the TURN NUMBER, not about novelty.** A discovery is resolved
by the sim at a turn boundary and the frame reporting it carries the NEW turn number, so it goes
through the transition branch and is announced there. **Nothing the client does can make a track
become known while the turn number stands still** — an optimistic reconcile invents no knowledge, and
a load republishes the SAME turn (`recapture_snapshot_in_place`). So anything that becomes known on a
later frame of the baseline's own turn is a SECTION ARRIVING, and the fold is over every known key.
`_learned_this_turn` is still left standing by that branch, so an announcement survives every later
frame of its own turn.

**The craft row takes the identical path** and is the case the narrow fold was written for —
`update_crafting_catalogues` lands after `update_intensification` on the same turn. On a seed turn
the widened fold subsumes it; on a transition turn the same arrival is announced (see the rule
above). Both are guarded, as siblings, in `ui_preview`'s `knowledge_panel` chapter
(`_assert_a_section_arriving_late_on_a_transition_turn_is_learned`).

### Verify

`chapters/knowledge_panel.gd` → `_assert_loaded_world_is_not_learned`, the ladder twin of
`_assert_late_catalogue_is_not_learned`. **It asserts the POSITIVE first**: the roster really is
carrying all three tracks as `known` on the seeded frame — without that leg, "nothing was announced"
passes on a fixture that staged nothing at all. Then no `learned_this_turn` entry, no `new_this_turn`
on the roster node, no row out of `AttentionController.knowledge_attention` (the orb is asked in its
own terms, since the orb is the surface that shouted), and finally a track completing AFTER the load
that must still be announced — a fix that merely went quiet would pass every other leg.

Sabotage-verified: narrowing the fold back to `first_seen` fails 5 of those legs, with the three
non-vacuous legs still passing.


## THE ROAMING SKILLS ARE A STANDALONE FAN UNDER `reach` (#799)

`herd_lore`, `travois` and `drives` ride the roster as branch `roam`, area `reach`, `is_step = false`
(`intensification_ladder.json` `standalone_knowledges`; no rung teaches them). Three client facts:

- **A branch with no step in it is a FAN, not a ladder** (`KnowledgeRoster.build_domains`): a rail
  between three knowledges would claim an order they do not have. The ladder shape is kept for any
  branch with at least one step, so `animal` (with its non-step `selective_breeding`) is unchanged. This is
  the first time `reach` draws; its row label is **Roaming** (`DOMAIN_KEY_ROAM`).
- **Their copy is authored beside the siblings'**: the unlock lines in
  `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` (*See where a migrating herd goes next.* / *Each worker
  carries more on the move.* / *Hunters take more from a big herd.*) and the learning lines in
  `HudKnowledgeVocab.PRACTISE_NOTES`.
- **A step-less branch draws a fan and no rail**, each skill changing play by itself; the roster
  derives that from the same no-step test that picks the fan.

Harness: `fixtures_knowledge.gd` carries the three rows; `knowledge_panel.gd` asserts `reach` gathers
`roam` as a fan of three and saves `knowledge_panel_roam`.

## `storage` IS A STANDALONE STEP ROW UNDER `food` (#707, #708)

`storage` rides the roster after the roaming skills as branch `stores`, area `food`, `is_step = true`
(it gates the drying rack and the storage pit), taught by keeping food rather than by a rung: food
eaten after sitting in the larder pays slowly, and rot (food that spoils while the band has more than
it eats) pays fastest. `stores` has no `DOMAIN_BRANCH_LABELS` entry, so the row reads **Stores**
off `domain_label`'s capitalized fallback. Copy: `KNOWLEDGE_UNLOCK_NOTES["storage"]` and
`PRACTISE_NOTES["storage"]`. Harness: `fixtures_knowledge.gd` carries the row (`BRANCH_STORES`), and
`knowledge_panel.gd` expects FOOD to gather `plant`, `animal`, `stores` (three drawn rows).

## `ritual` IS A STANDALONE STEP ROW UNDER `lore` (#692)

`ritual` rides the roster as branch `rites`, area `lore`, `is_step = true` (it gates the monument),
taught by gatherings: two bands meeting with no live tie between them. Neither `rites` nor `lore` has a
label entry, so the row reads **Rites** under **LORE** off the capitalized fallbacks. Copy:
`KNOWLEDGE_UNLOCK_NOTES["ritual"]` and `PRACTISE_NOTES["ritual"]`. A standalone knowledge with no entry
in those two tables draws with empty "What it lets you do" and "How it is learned" columns, which is how
this one first shipped.

`messengers` (far kin, `docs/plan_far_kin.md`) has the same shape: branch `rites`, area `lore`, order 2,
a step row beside Rites. Its copy is `KNOWLEDGE_UNLOCK_NOTES["messengers"]` (`Bands share food up to 4
tiles apart instead of 3, news passes through one more band, and kin stay in touch about twice as
long.`) and `PRACTISE_NOTES["messengers"]` (`Learned by keeping in touch with kin who live far away, and
by trade trips and envoys between your own bands.`). The numbers are written into the copy, as for the
other entries. The `knowledge_panel_messengers` frame pushes
`KnowledgeFx.ladder_roster_with_messengers()` for that one state, because the area and size assertions
count the shipped roster.

`writing` (#712) is a standalone knowledge: branch `records`, area `lore`. Its copy is
`KNOWLEDGE_UNLOCK_NOTES["writing"]` (`Your people can keep track of 9 granaries and routes instead of 3,
so less food goes missing, and their story can be written down.`) and
`PRACTISE_NOTES["writing"]` (`Learned by moving goods through your granaries and along routes, and
faster while your books are over their limit.`).

Its **`Where, now` is the faction's live books reading**, not the unlockless sentence. The controller adds
the player's sedentarization entry to the model (`KnowledgeRoster.MODEL_SEDENTARIZATION`); for the KNOWN
`writing` node (`HudBooksVocab.WRITING_KNOWLEDGE_ID`) `KnowledgeRoster` stores `HudBooksVocab.where_now`
in `NODE_WHERE_OVERRIDE`, and `KnowledgePanel._where_text` prefers a non-empty override. Three shapes,
numbers from the wire (`books_kept` / `books_room` / `books_miscount_share`, percent rounded by the same
`HudBooksVocab.miscount_percent` the Books line's tooltip uses): nothing kept -> `Nothing is on your books
this turn: no granaries, and no routes carried goods.`; kept <= room -> `Your books hold 7 granaries and
routes; your people can keep track of 9, so nothing goes missing.`; kept > room -> `... so 6% of the food
going through them goes missing.` With no sedentarization row or no `books_kept` key the override is `""`
and the reading drops the `Where, now` column. The Books line's tooltip loss sentence follows the same
current-state split (the published share is THIS turn's miscount, 0 within room): within room `Your people can
keep track of 9, so nothing goes missing.`; over `... keep track of 9, and 6% of the food going through them is
going missing.` No other knowledge has an override. The
`knowledge_panel_writing` frame pushes `KnowledgeFx.ladder_roster_with_writing()` and asserts all three
shapes, the fallback, both note columns, and that the card does not breathe. `writing` sets `DETAIL_BLOCK_MIN_HEIGHT` (190): all three columns wrap to four lines at the card's width.

## Which knowledges carry authored text

Every knowledge on the screen has a non-empty unlock note and practise line; the preview chapter's
`knowledge_panel_help_*` states walk the complete fixture roster (`KnowledgeFx.ladder_roster_complete()` plus
the four crafts) and assert it, and that no reading makes the card grow. Ladder knowledges take them from
`FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` / `HudKnowledgeVocab.PRACTISE_NOTES`: `cultivation`, `seed_selection`,
`worked_land`, `herding`, `penning`, `roadbuilding`, `paving`, `herd_lore`, `travois`, `drives`, `storage`,
`ritual`, `messengers`, `writing`, and the five forestry / extraction / stores / breeding entries below.
Numbers in these notes are the ladder config's: `woodcraft` (Fell: 2 wood per worker a turn against deadfall's 0.3),
`conservationism` (Coppice: 2.5 wood, `regrowth_multiplier` 2), `quarrying` (Quarry: 2.2 stone against surface
gathering's 0.4), `granaries` (the Store order raises a granary, which `books_from_rung` puts on the books),
`selective_breeding` (the pen's `regrowth_gain` 1.25, which lifts every penned herd, not only a ranch; learned
by keeping a ranch, a pen with `min_rings` 2). The authored `selective_breeding` note replaces the catalog-derived
one. Practise lines follow the rung that `earns_knowledge` the lesson: deadfall teaches woodcraft, felling
conservationism, surface gathering quarrying, the storage pit granaries.

A craft's unlock line is built from the recipe catalog `KnowledgePanelController.set_catalogues` receives:
`KnowledgeRoster.craft_unlock_note` lists the de-duplicated lowercased `display_name` of every recipe whose `craft` is
that craft, as `Your people can make: a, b, c, d, +N more.`, capped at `HudKnowledgeVocab.CRAFT_MAKES_NAME_CAP`
(4, chosen so the column stays inside `DETAIL_BLOCK_MIN_HEIGHT`). A craft with no recipe on the wire keeps
`CRAFT_UNLOCK_NOTE_FORMAT`. The craft practise line is unchanged: the sim credits a craft's lesson per item finished at
a bench, for the recipe's own `craft` (`systems/crafting.rs`, `credit_craft_lesson`).

## Worked Land and Selective breeding (issue #175)

Both lessons are roster rows. Where the hand-written `KNOWLEDGE_UNLOCK_NOTES` has no sentence the node
note comes from the catalog: a lesson in a rung's `site_relaxations` reads "Your people can now sow a farm
on well-watered ground beyond the places they gather", one in `knowledge_gains` reads "Herds in a ranch
regrow 1.25× faster" (`KnowledgeRoster.catalog_lesson_note`); a lesson the catalog states no effect for gets
no note.
