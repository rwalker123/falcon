---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/KnowledgePanel.gd"
  - "clients/godot_thin_client/tools/ui_preview/fixtures_knowledge.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/KnowledgePanelController.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/KnowledgeToken.gd"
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
  **It is NOT "does a recipe of this craft exist in the ledger"**: the Production overlay publishes ONE
  ROW PER RECIPE, ALWAYS, so mere presence is true of every craft on every turn and would answer
  *in use* for all of them forever. The bench arm is what stops a faction building its first loom
  reading unspent for the whole time it is being built.
- **A knowledge that unlocks nothing cannot be unspent at all.** A capability such as `selective_breeding`
  changes what a pen does rather than unlocking a step, so there is no source that could stand on it.
  **The exception is `worked_land`**, a site RELAXATION rather than a step: it unlocks no verb, but it lifts the
  fresh-water requirement on a field, so it has a capability test (`HudKnowledgeVocab.CAPABILITY_TESTS`) -- in
  use when a field the faction owns stands on a tile WITHOUT fresh water (terrain-tag bit 1), count = those
  fields. `selective_breeding` stays untestable: nothing observable on the client stands on it.
- **Only a KNOWN node can be unspent.** A track at 40% has nothing standing on it either, and counting
  that would put every unlearned thing in the launcher's nudge.

**Ownership is `count` / `amount`, never `remaining`** — the Production overlay's own rule: a batch that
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

### Which sources count as the faction's — SIX webs, and one capability test per knowledge the catalog cannot answer

Patches, herds and roads are as before (patch: `owner`; herd: through a band's hunt assignments; road: the
keeper band on the row, read through `rung`). Three more:

**A DEPOSIT carries no owner, so it is attributed as a herd is: through the player's own bands' labor.**
`_worked_deposits` takes each player band's `extract` assignment (`target_x/target_y/material`), joins it on
`(tile, material)` to the LIVE `deposits` row (`HudBandLaborState.find_deposit`), de-duplicated on that pair,
and the row's `rung` is compared at-or-above the verb's rung through the catalog
(`catalog_rung_at_or_above`). Woodcraft (Fell) and Conservationism (Coppice) share the forestry branch, so one
felled working counts for the first and not the second; Quarrying is the extraction branch. A deposit nobody
of ours works is not ours however far it has been raised.

**A TILE IMPROVEMENT (the monument) is attributed the same way, through `tile` assignments.**
`_crewed_tile_improvements` joins a player band's `tile` assignment (`target_x/target_y/branch`) to the live
`tile_improvements` row (`tile_improvement_at`); the row publishes its standing as `current_rung`. There is no
owner on the row; the crew is the attribution, so a monument nobody of ours crews reads as not in use.

**GRANARIES is the faction's own books**: `books_granaries` on the sedentarization row the model already
carries. The count is that number.

`KnowledgeRoster.ladder_in_use_count` handles the catalog-answerable kinds (`_kind_is_countable` now admits
deposit and tile); `capability_in_use_count` answers `worked_land` (the controller's `_dry_fields`) and
`granaries`. **`_dry_fields` counts an owned field (a patch at-or-above `sow`) only on ground that is NOT
fresh-watered, by the sim's own `forage::tile_is_fresh_watered`:** the tile's own FRESHWATER bit, OR a
river on any of its edges, OR a FRESHWATER neighbour hex. `HudBandLaborState.tile_has_fresh_water`
mirrors all three; `Main` forwards `terrain_tags_overlay`, `grid_width` and `tile_river_edges` through
`update_tile_terrain_tags`, and the neighbour walk uses the odd-r table and the grid's horizontal wrap
from `set_grid`. **Before the overlay is ingested** (`has_terrain_tags()` false) water is unknown, so
`_dry_fields` returns nothing -- Worked Land is not "in use" -- rather than counting every field dry. `unspent_testable` comes out of the same derivation for all of them: a capability test marks the
node testable, so there is no hard-coded override list beyond `CAPABILITY_TESTS` itself.

**The consequence worth knowing: a PEN, or a working, whose keepers were all reassigned drops out of its scan**,
so its knowledge can read ready-to-use while the structure stands. That is the present-tense reading doing its
job, and the same blindness every other labor-scoped producer in this HUD has.

### ART: marks for tokens and tabs, used only when the PNG exists

`HudKnowledgeVocab.KNOWLEDGE_MARKS` (knowledge id -> mark id), `AREA_MARKS` (area key -> mark id), `NOW_MARK` and
`UNIT_SIZE_MARK` name the art. `HudSprites.for_mark_optional(mark_id)` returns the texture when
`assets/icons/hud/<mark_id>.png` exists and `null` otherwise, with NO warning (`for_mark` is the shipped-table
contract and warns on a missing file). A token with art draws it centred at `TOKEN_ART_FRACTION` of its
diameter, tinted with the letter's ink for the state (dark on amber, `INK` on the learning fill, faint when not
begun); without it, the first letter as before. A tab shows a small icon left of its name (dim, amber when
open) or none. Dropping a PNG in is the whole change; every mark in the three tables has one, and
`assets/icons/icon_prompts.txt` records each pick and each rejected render.

**The fallback is asserted on a mark that has no PNG by construction** (`ART_ABSENT_MARK` in
`chapters/knowledge_panel.gd`), never on a knowledge that merely has no art yet: that claim was written as
"at least one mark is waiting on art" and failed the day the last knowledge PNG landed.

## TABS AND PILLS — the count and the list are ONE predicate

The screen has three ways in to the same roster, and none of them removes a knowledge from the screen
as a whole:

- **Tabs** (left column): **Now**, then one per subject AREA in the roster's order. A tab is a VIEW,
  not a filter — it shows its area's domains, every node drawn, the not-begun ones dashed.
- **Pills** (header): `N known` · `N learning` · `◇ N ready to use`. Pressing one swaps the middle
  for that pill's knowledges across EVERY area, grouped under area headings with their counts, closest
  first in each; pressing it again, `✕ Clear` or any tab returns to the tab. **A pill at zero is
  disabled** (visibly) rather than opening an empty list.
- **Now** is the default. Its sub-line is `N to look at` (learning + ready + new), and it is three
  sections — LEARNED THIS TURN, COMING ALONG (capped at `COMING_ALONG_CAP`, closest first) and READY TO
  USE — each omitted when empty except COMING ALONG, whose empty state says what to do
  (`COMING_ALONG_EMPTY`).

**`KnowledgeRoster.matches` serves the pill's COUNT, the pill's LIST and the Now sections** (`matching`,
`count_matching`, `pill_groups`, `now_sections`). A count and a list built apart agree on a screenshot and
disagree in play. The filters are `FILTER_KNOWN` / `FILTER_LEARNING` / `FILTER_READY` (the old `unused`,
renamed for what the player reads) and `FILTER_NEW`, which has no pill: it drives the Now tab's first
section and the orb's hand-over.

**`learning` excludes KNOWN.** A known node sits at 1.0, so progress alone cannot say "still being
learned". **"New this turn" implies KNOWN.** The controller's diff is a set of keys that FINISHED during the
turn, but a world boundary or a rehydrated save can hand back a roster in which one of them is no longer
complete, and a node marked new while reading `not begun` is a sentence about nothing. The retired
five-pill row (`all` / `close` / `unused`), the dimming (`FILTERED_OUT_ALPHA`, `CLOSE_FRACTION`) and the
per-area folding are gone with it; nothing on this screen dims or folds.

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

### DOMAINS ARE ROWS INSIDE AN AREA TAB, IT IS NOT A GRAPH, AND AN EMPTY ONE IS NEVER DRAWN

The rung engine models ~4 steps per web and grows by adding BRANCHES, so the screen never needs pan, zoom
or edge routing. An area tab is a one-line blurb (`HudKnowledgeVocab.AREA_BLURBS`, authored per area key;
**no blurb means no line**) and then one row per domain: its label on the left and its tokens along the
path. **Width is a function of ladder DEPTH** (~4 rungs, which the design forbids growing) and a new branch
costs one ROW of height in a scroller, so the fixed card fits any branch count.

**A LADDER domain draws a connector BETWEEN its tokens, amber once the previous step is known; a FAN
draws none.** That is a property of the domain descriptor (`DOMAIN_SHAPE`), not a branch in the renderer:
only the ladder's connector carries `CONNECTOR_META`. The tokens ride in an `HFlowContainer`, so a long
ladder wraps instead of widening the card.

**The shipped ladder teaches TEN, across FIVE branches** — Land: `cultivation`, `seed_selection`.
Herds: `herding`, `penning`, `selective_breeding`. **Roads: `roadbuilding`, `paving`.** **Forestry:
`woodcraft`, `conservationism`. Extraction: `quarrying`.** Craft: whatever `craft_knowledge`
publishes — which is **six domain rows**, the last two arriving with the wood-and-stone branches
(`extraction-workings.md`) and needing no client edit at all, not even a label: `forestry` and
`extraction` are absent from `DOMAIN_BRANCH_LABELS` and take `domain_label`'s capitalized fallback.
**Telling has no ladder branch, so it has no row** — a row appears the turn its first branch
teaches something. An empty row is worse than a missing one: it teaches the player that a whole area of
the game is closed to them when in truth it does not exist yet. **War has one row, and it is not a ladder
branch: Unit sizes**, the second client-built domain (below), built from the snapshot's `army_learning`.

### THE ROWS ARE GATHERED UNDER SUBJECT AREAS, AND THE AREA COMES OFF THE CONFIG

`docs/plan_knowledge_rows.md` §5. **Domains grow without limit; areas do not** — an area answers
*"what part of the game is this"*, and that list is short and stable, which is the whole reason there
is a level above the branch: it bounds the thing that grows. The roster renders
**five** area tabs (Food · Making · Works · Reach · Lore; War appears with `army_learning`), after the Now
tab, because an area with no domains is never drawn — the same rule as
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
`army_learning` builds no domain. The Military tab's learned figure is a link that opens this screen.

### THE CARD IS A FIXED SIZE, AND ONLY ITS TWO SCROLLERS GROW

`KnowledgePanel` is `PANEL_WIDTH x PANEL_HEIGHT` (1180 x 640), narrowed or shortened only when the ROOM is
smaller (`fit_now`, over `AutoSizingPanel`'s `fit_width` + `fit_to_content`, centred in the room). It
**never changes size** when the tab, a pill or a reading changes: the header, the tab column (`TAB_COLUMN_WIDTH`)
and the reading (`READING_WIDTH`) are fixed, and the middle and the reading each scroll INSIDE the card
(`KnowledgeMiddle`, `KnowledgeReadingScroll`). A card that followed its content would lurch from the middle of the
screen on every click, so the size is a constant and the content scrolls; three columns need the width.

**Both scrollers disable the horizontal axis and the labels inside them wrap or trim**
(`text_overrun_behavior = TRIM_ELLIPSIS`, autowrap), so no child's minimum can widen the card. A list
row's one line of text is trimmed with the full text as its tooltip.

Asserted as a consequence, not as a mechanism: `_frame` in the chapter holds EVERY saved frame's
`card().size` to the first frame's.

### TWO FORMS, CHOSEN BY THE CARD'S WIDTH (#1185)

The three columns need `HudKnowledgeVocab.WIDE_MIN_CONTENT_WIDTH` (the tab column, the reading and a
middle of at least `MIDDLE_MIN_WIDTH`) plus the card's own chrome. A 1920x1080 screen with the band
panel docked left leaves the stage 768px, which is less, so there the screen has two columns.
`KnowledgePanel.is_tight()` answers which form the room asks for, from the width alone and never from
the content.

- **WIDE:** tabs, middle, reading.
- **TIGHT:** tabs and ONE pane. The pane holds the list until a knowledge is selected, then its reading
  in the list's place. The "Pick anything" invitation is never drawn, since the list is showing instead.

**The way back is `‹ <list>`** (`BACK_TO_LIST_FORMAT`, found by `BACK_TO_LIST_META`), at the top of the
reading in the tight form only. It names the list it returns to (`‹ Now`, `‹ Food`, `‹ Learning`) and is
never "Back": the stage strip above has its own `‹ Back`, which changes surface. It emits
`back_to_list_requested`, which runs the same `close_detail` as `Esc`.

**A press that names a list has to show that list.** In the tight form an open reading covers it, so a tab,
a pill or `open_on_filter` also clears the selection (`_leave_covering_reading`). The pill that is already on
returns to its own list from a reading and only turns off when its list is in view. In the wide form
both are on screen and the selection is kept.

**The list keeps the player's place.** The body is rebuilt on every render and its scroll is hidden behind a
tight reading, so the offset is held on the panel (`_middle_offset`) and put back once the rebuilt body
has been laid out. It returns to the top only when the view (tab or pill) changes or the screen opens.
The reading's offset returns to the top when the selected knowledge changes.

**Rows are two abreast only where the list is at least `LIST_TWO_COLUMN_MIN_WIDTH` wide**, else one: two
abreast at 768 cut the names off. A header with no room for everything drops the title, which the
stage strip's tab already states, and never the pills or the close.

**`is_detail_open` is true only while Knowledge is the tab in front**: it is what gives Esc its "close the reading" step,
and a reading behind another tab must not take the key.

A room that crosses a threshold while the screen is open re-forms it in place (`fit_now`), keeping the tab,
the pill and the selection. Asserted by `chapters/stage_fit.gd` (`harness-ui-preview.md`).

## A TOKEN IS A `Control` THAT DRAWS ITSELF, A ROW AND A TAB ARE `PanelContainer`s WITH `gui_input`, NEVER `Button`s

A `Button` is not a Container, so a face parented to one is never laid out, and a flat Button ignores its
`normal` stylebox — the selected state was an override reaching nothing the widget draws. The tokens, list
rows, tabs and the area `✕ Clear`-free rows therefore follow `BandCityPanel._make_tab_button`'s finding.
(The three header pills and the close are real `Button`s: they carry text only.)

**`KnowledgeToken`** draws the ~52px circle in `_draw` — it takes the node and sizes and answers one
`pressed(key)`: **known** a solid amber disc with a dark glyph; **learning** a dark disc with a faint track
ring and an amber arc from 12 o'clock to the progress; **not begun** a dashed outline with a dim glyph; a
blue ring when selected; and, when `marks` is on, a teal `◇` corner when the node is ready to use and a blue
`NEW` badge when it was learned this turn. The glyph is the knowledge's `hud/` mark when its PNG
exists, else its first letter (see "ART: marks for tokens and tabs"). A list row hosts a smaller token with `mouse_filter = IGNORE`, so the row is
the hit target.

**Colour mapping (`HudKnowledgeVocab.ink_*`, read at call time so a themed palette applies):** amber =
`HudStyle.WARN` (known, progress), teal = `HudStyle.SIGNAL` (ready to use), blue = `HudStyle.READY`
lightened by `NEW_BLUE_LIGHTEN` (new, and the selection).

### READY TO USE HAS CARRIERS WITHOUT A CLICK

The state the player has not noticed has to be legible on the surface: the `◇` corner on the token, the
`◇` on its area tab and in the header pill, and the READY TO USE section on Now. A tab also carries a small
blue dot when anything in it is new this turn.

## THE READING — nothing to spend, one column

In the wide form the right column (`READING_WIDTH`) says **"Pick anything to read what it does and how your people learn it."**
until something is selected, then reads, top to bottom:

- **Header** — a large token, the name, `Area · Branch` and a state line (`Learned this turn` / `Known` /
  `Learning · 40%` / `Not begun`).
- **LETS YOUR PEOPLE** — verb chips (`NODE_VERB`, an ARRAY, one chip each: the catalog verb, `Make at the bench` for a craft,
  `Store` for granaries) and the unlock note. A knowledge that lets the people build several things lists them in
  `HudKnowledgeVocab.VERB_CHIPS` and that list wins over the catalog's first verb (`KnowledgeRoster.verb_chips`): Storage shows
  `Drying rack`, `Storage pit`, `Storehouse`; it is the only one with several. Storage's in-use count is the catalog's rack count plus every
  own store standing (`CAPABILITY_STORES`: a pit, granary or storehouse, a tribe's too), so a faction with only a storehouse is using it. `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` is READ, not re-authored, so no two
  surfaces describe a discovery differently.
- **LEARNED BY** — a CHECKLIST: `NODE_REQS`, an array of `{label, done, figure, fraction}` lines, each with a mark
  (amber `✓` / an empty ring), its own figure and a bar while partly done. Today the array has one line (the practise
  note; unit sizes read `Fight battles`), so a second requirement (a leader, #1001) is one more entry and no new
  layout. Below it: the **Pace** line (learning only), then the **contact** line (`⇄`, blue).
- **IN USE** — known and askable only (`in_use_line`): in use reads `Used on N of your <noun>.`
  (`IN_USE_NOUNS`; a craft reads the fixed `IN_USE_CRAFT`), unspent reads teal `◇ Ready to use. <hint>`.
  `writing`'s live books reading rides `NODE_WHERE_OVERRIDE` as before and is the one exception to "only
  askable". **KNOWN BY (#959) is not built and draws nothing.**

**PACE is the sim's number, never a client estimate.** `pace_line(node)`: a ladder knowledge reads
`≈ N turns at this pace` with `N = ceil((1 - progress) / practice_per_turn)`, plus ` · N bands doing it now`
(`1 band` singular, no clause at 0); a rate of 0 reads `Paused. Take up the work above to keep learning it.` in the reading and `Paused · <learned-by phrase, lowercased>` in a row (no checklist above a row);
a craft reads `≈ N more things to make` from `items_to_learn`; unit sizes and known nodes have
none. **Wire shape (decoded in `native/src/dict/subsistence.rs`; schema `LadderKnowledgeProgress.practicePerTurn/practitioners`, `CraftKnowledgeState.itemsToLearn/practitioners`):** the ladder PROGRESS row (`FactionReadouts` ingest) carries a sibling dict
`practice: {knowledge_id: {practice_per_turn, practitioners}}`, held as `faction_practice` and handed to the roster
as `MODEL_PRACTICE`; a craft row carries flat `items_to_learn` and `practitioners`. They are read as present, with no
missing-key fallback code. The keys are `HudKnowledgeVocab.PRACTICE_ROW_KEY` / `PRACTICE_PER_TURN_KEY` /
`PRACTITIONERS_KEY` / `CRAFT_ITEMS_TO_LEARN_KEY`.

**HINTS** are authored per real knowledge id (`READY_HINTS`; a craft's is composed from its first recipe,
`craft_hint`), and **every unspent-testable knowledge must have one** — the chapter asserts it over the complete
fixture roster. The same chapter asserts every node has a note and a learned-by line, that every drawn area
has a blurb, and that no line says `rung` or `climb`.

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

## THE ORB'S ROW OPENS THIS SCREEN ON A VIEW, AND `open()` COULD NOT DO IT

`open_on_filter(filter)` exists because **the view is CONTROLLER state that survives a close** (`_tab`,
`_pill`, `_selected`), so the launcher's plain `open()` reopens where the player left. A row that says
*"Penning learned"* has to land them on the discovery.

| Hand-over filter | Lands on |
|---|---|
| `FILTER_NEW` (the orb's freshly-learned row) | the **Now** tab, pill cleared — LEARNED THIS TURN is its first section |
| `FILTER_READY` (the unspent row) | the **Ready to use** pill |
| `FILTER_KNOWN` / `FILTER_LEARNING` | that pill |

- **IT OPENS, IT NEVER TOGGLES.** The launcher glyph toggles; an attention row means *take me to this*, and a press
  that closed the screen because it was already open answers a question nobody asked. It re-renders either way.
- **The SELECTION is left alone in the wide form**: a view is a question about the list, not about the node
  being read. In the tight form the reading covers the list, so the hand-over clears it ("TWO FORMS").
- **Selection is a toggle** — `_selected` is a key whose empty string means nothing, so pressing the open node
  closes its reading and pressing another MOVES it; only one reading is ever open. `Esc` closes the reading
  through `close_detail()` (`Main.escape_claimant`'s `ESC_KNOWLEDGE_DETAIL`), and claims the key only when a
  READING is open, never merely because the screen is. The reading has no `✕` of its own.
- A tab press clears the pill; a pill press toggles it; the controller normalises on render (an unknown tab falls
  back to Now, a pill whose count is 0 to none).

**Asserted PNG-less** (`_assert_interaction`): a screen opened on the wrong view is a perfectly ordinary frame.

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
- **One carrier: the reading.** The contact line sits under the LEARNED BY checklist after the Pace line, as
  `⇄ <sentence> · <rate>` (`CONTACT_MARK`, in the blue `ink_new`), composed by `HudKnowledgeVocab.contact_text`.
- **The rate is TURNS TO LEARN, never a percent a turn** — `contact_rate`: what is left of the track
  (`KNOWLEDGE_COMPLETE` less the node's progress) over the credit, rounded up, as *"~3280 turns at
  this rate"*. Shipped credits run under 0.0005 a turn, which a one-decimal percent printed as `+0.0%`
  beside a row saying the people is learning it. A credit at or below zero draws no rate line.
- **The reading scrolls inside the fixed card**, so the contact line costs no card height.

**The ingest is `FactionReadouts.update_contact_lessons`**, reached from `Main` through
`HudLayer.update_contact_lessons`, which re-runs the knowledge readouts because the list can move on
a turn that moves nobody. Whole-vector on both wire paths: absent on a delta means unchanged, and
`reset_world_state` clears it with the other per-world knowledge.

Asserted in the `knowledge_panel` chapter's `_contact_lessons_on_screen` (the sentence, the four node
states, the unknown channel, the rate, and the line on the open reading); the frame is
`knowledge_reading_contact.png`.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/KnowledgePanel.gd` | The fixed-size card (`AutoSizingPanel`): header with the three pills, the tab column, the middle (Now sections, an area tab's domain rows, or a pill's grouped list) and the reading. Signals `closed`, `node_selected`, `pill_selected`, `pill_cleared`, `tab_selected`, `back_to_list_requested`; `is_tight()`; payload keys `PAYLOAD_AREAS/SELECTED/TAB/PILL` |
| `ui/hud/KnowledgeToken.gd` | The self-drawing token (`class_name KnowledgeToken`): known / learning ring / not begun dashed, the mark art (else the letter), selection ring, `◇` and `NEW` marks |
| `ui/hud/KnowledgeRoster.gd` | All-`static` derivation: `build_domains`, `group_areas`, `matches` / `count_matching` / `now_sections` / `pill_groups` / `area_summary`, the unspent derivation, requirements, hints and Pace inputs |
| `ui/hud/KnowledgePanelController.gd` | Owns `_tab` / `_pill` / `_selected`, the turn diff, the model, `open_on_filter`, `close_detail` |
| `ui/hud/hud_knowledge_vocab.gd` | Vocab leaf: copy, geometry, metas, palette functions and the composed lines `pace_line` / `contact_text` / `row_line` / `in_use_line` / `state_line` |
| `tools/ui_preview/chapters/knowledge_panel.gd` · `fixtures_knowledge.gd` | The chapter and the shared roster fixture |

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

**Tokens, rows, tabs and pills are driven with REAL POINTER INPUT**, never `pressed.emit()` — a token has no signal of its own to fake, and the harness contract's reason applies either way: an
emitted signal passes on a control that is covered, zero-size or filtered out of the hit test, which
is exactly the shape the first chip shipped in.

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

**Frames** (all `knowledge_*`, every one held to the same card size): `now_early` (one learning, nothing known) ·
`now_mid` (a discovery this turn, coming along, one ready) · `area_<key>` per tab (`area_war_sizes`, `area_war_modern`
for unit sizes) · `pill_known` / `pill_learning` / `pill_ready` / `pill_cleared` · `reading_none` and one reading per shape:
`reading_pace_bands`, `reading_paused`, `reading_craft_pace`, `reading_pace_alone`, `reading_ready`, `reading_in_use`,
`reading_contact`, `reading_unit_size` · `launcher_mark{,_rail,_bar}` (the cairn on the launcher's face at all three action
mounts).

**The pace shapes are staged with rates whose quotient lands off a whole number** (`PACE_TURNS_*`), so float rounding
cannot move the ceiling and the test is not a tautology of the formula. `fixtures_knowledge.gd` carries
`progress_row(faction, tracks, practice)` and `practice_entry(per_turn, practitioners)`; the chapter's `_craft` carries
`items_to_learn` / `practitioners` on every craft row.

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

Its **IN USE line is the faction's live books reading**, not the unlockless sentence. The controller adds
the player's sedentarization entry to the model (`KnowledgeRoster.MODEL_SEDENTARIZATION`); for the KNOWN
`writing` node (`HudBooksVocab.WRITING_KNOWLEDGE_ID`) `KnowledgeRoster` stores `HudBooksVocab.where_now`
in `NODE_WHERE_OVERRIDE`, and `HudKnowledgeVocab.in_use_line` prefers a non-empty override. Three shapes,
numbers from the wire (`books_kept` / `books_room` / `books_miscount_share`, percent rounded by the same
`HudBooksVocab.miscount_percent` the Books line's tooltip uses): nothing kept -> `Nothing is on your books
this turn: no granaries, and no routes carried goods.`; kept <= room -> `Your books hold 7 granaries and
routes; your people can keep track of 9, so nothing goes missing.`; kept > room -> `... so 6% of the food
going through them goes missing.` With no sedentarization row or no `books_kept` key the override is `""`
and the reading draws no IN USE block. The Books line's tooltip loss sentence follows the same
current-state split (the published share is THIS turn's miscount, 0 within room): within room `Your people can
keep track of 9, so nothing goes missing.`; over `... keep track of 9, and 6% of the food going through them is
going missing.` No other knowledge has an override. The
`KnowledgeFx.ladder_roster_with_writing()` roster carries the live books reading; all three
shapes and the fallback.

## Which knowledges carry authored text

Every knowledge on the screen has a non-empty unlock note and practise line; the preview chapter's
`_assert_copy_coverage` walks the complete fixture roster (`KnowledgeFx.ladder_roster_complete()` plus
the crafts) and asserts it. Ladder knowledges take them from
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
(4, chosen so the line stays short). A craft with no recipe on the wire keeps
`CRAFT_UNLOCK_NOTE_FORMAT`. The craft practise line is unchanged: the sim credits a craft's lesson per item finished at
a bench, for the recipe's own `craft` (`systems/crafting.rs`, `credit_craft_lesson`).

## Worked Land and Selective breeding (issue #175)

Both lessons are roster rows. Where the hand-written `KNOWLEDGE_UNLOCK_NOTES` has no sentence the node
note comes from the catalog: a lesson in a rung's `site_relaxations` reads "Your people can now sow a farm
on well-watered ground beyond the places they gather", one in `knowledge_gains` reads "Herds in a ranch
regrow 1.25× faster" (`KnowledgeRoster.catalog_lesson_note`); a lesson the catalog states no effect for gets
no note.
