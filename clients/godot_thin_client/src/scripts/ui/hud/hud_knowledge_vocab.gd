class_name HudKnowledgeVocab

## The KNOWLEDGE SCREEN's vocabulary leaf (`docs/plan_knowledge_screen.md` §3) — the words it says,
## the domains it groups by, the filters it counts and the geometry the card is laid out on. A
## DECLARATION BLOCK, the `HudCraftingVocab` shape: a new label or threshold goes HERE rather than as
## a fresh `const` on the panel, which is what keeps a const block from regrowing into a
## merge-conflict surface.
##
## **THE PLAYER-FACING WORD IS *IMPROVE*, NEVER *CLIMB A RUNG*.** "Rung" and "climb" are the
## intensification arc's INTERNAL vocabulary — `RungGates`, `SourceForecast` and
## `docs/plan_intensification_ladder.md` keep them — and they do not survive contact with a player: a
## hex asked to "climb a rung" is a metaphor the game never taught. Nothing in this file says either
## word, and that is a rule rather than an accident.
##
## ⛔ **THE DOMAIN ROWS ARE NOT DECLARED HERE EITHER — THE WIRE'S OWN ROSTER BUILDS THEM.** Land and Herds
## used to be hard-coded node lists (`DOMAIN_NODES: ["cultivation", "seed_selection"]`), and the
## reason was that their WIRE was hard-coded too: the ladder's knowledges rode as named float fields,
## so adding one meant adding a schema field. That is why the route branch's Roadbuilding and Paving
## had nowhere to appear and the header went on saying *"All 8"*. The sim publishes a
## `ladder_knowledge` roster now — one row per knowledge, carrying the branch of the rung that TEACHES
## it, that rung's ORDER, and whether any rung's `unlock_knowledge` names it — so **a knowledge added
## to `intensification_ladder.json` reaches this panel with no client edit at all**, exactly as a
## fourth craft in `recipes.json` already did.
##
## What is left here is COPY, and only copy: the player-facing name of a BRANCH (the wire says
## `plant`, a player reads *Land*), and the two authored note tables. A knowledge whose branch or note
## this file has never heard of still draws — it simply has less to say.
##
## **THE UNLOCK NOTES ARE NOT RE-AUTHORED HERE.** `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` is already
## the "what it lets you do" copy for the five ladder tracks and the panel reads it, so no two
## surfaces naming a discovery can describe it differently. That table outlived the one-shot unlock
## announcement it was written for — retired in favour of the turn orb's freshly-learned row
## (`docs/plan_knowledge_screen.md` §5) — and this panel's detail pane is its reader now. What this
## file adds is the half that existed nowhere in the client: **how a knowledge is LEARNED**
## (`PRACTISE_NOTES`), which lived only in a Rust doc comment on `intensification_ladder.json`.
##
## DEPENDENCY DIRECTION: a vocab leaf reads nothing (`HudConst` is the model) — `HudStyle` is the one
## exception the family already makes, and it is a leaf too, so the pair stays acyclic.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

# ---- the domains -----------------------------------------------------------------------------
# **A DOMAIN IS A ROW, AND ITS SHAPE IS A PROPERTY OF THE DESCRIPTOR RATHER THAN A BRANCH IN THE
# RENDERER.** A LADDER domain draws the rail BETWEEN its rungs because its nodes are ORDERED — each
# one is earned by practising the one below it — and a FAN domain draws none, because a craft is
# learned by working its material and gates recipes rather than a next step. That is the shipped
# rule rotated ninety degrees (`docs/plan_knowledge_rows.md` §3): the rail used to run down a
# column's left edge, and it is the connector between chips now.

## A row's key IS the wire's own branch token for a ladder domain, so nothing has to be mapped
## back and forth; `craft` is the one that is not a ladder branch at all.
const DOMAIN_KEY_LAND := &"plant"
const DOMAIN_KEY_HERDS := &"animal"
const DOMAIN_KEY_ROUTES := &"route"
const DOMAIN_KEY_ROAM := &"roam"
const DOMAIN_KEY_CRAFT := &"craft"
## The second client-built domain: the people's unit sizes (see `UNIT_SIZES_AREA`).
const DOMAIN_KEY_UNIT_SIZES := &"unit_sizes"

const DOMAIN_SHAPE_LADDER := "ladder"
const DOMAIN_SHAPE_FAN := "fan"

## Descriptor keys (`KnowledgeRoster` builds them; nothing else writes one).
const DOMAIN_KEY := "key"
const DOMAIN_LABEL := "label"
const DOMAIN_SHAPE := "shape"
const DOMAIN_NODES := "nodes"

## ⛔ **WHAT A PLAYER CALLS EACH LADDER BRANCH.** The wire says `plant` / `animal` / `route`, which is
## the SIM's vocabulary; these are the words in each row's name gutter. **A LABEL TABLE AND NOTHING ELSE** —
## it declares no nodes, so a knowledge added to a branch already listed here needs no edit, and one
## added to a branch that is NOT listed still draws (see `domain_label`).
const DOMAIN_BRANCH_LABELS := {
	DOMAIN_KEY_LAND: "Land",
	DOMAIN_KEY_HERDS: "Herds",
	DOMAIN_KEY_ROUTES: "Roads",
	DOMAIN_KEY_ROAM: "Roaming",
}

## The CRAFT row's label. Its nodes are not declared either: they come off the wire's own
## `craft_knowledge` vector in the order the sim published it, so a fourth craft appearing in
## `recipes.json` needs no client edit.
const DOMAIN_CRAFT_LABEL := "Craft"

## **A ROW APPEARS THE TURN ITS FIRST KNOWLEDGE DOES, AND AN EMPTY ONE IS NEVER DRAWN**
## (`KnowledgeRoster` drops it). An empty row is worse than a missing one: it teaches the player
## that a whole area of the game is closed to them when in truth it does not exist yet. War and
## Telling have no ladder branch at all, so they have no row; **Roads gained one the moment the
## route branch started teaching something**, with no edit beyond the label above.

## What a branch this file has no word for reads as — the wire's own token, capitalized. It is the
## honest answer rather than a blank gutter, and it is what keeps an unlisted branch DRAWABLE: the
## panel is built from the roster, so a row must never depend on a client table having heard of it.
static func domain_label(branch: StringName) -> String:
	return String(DOMAIN_BRANCH_LABELS.get(branch, String(branch).capitalize()))

# ---- the SUBJECT AREA a domain is gathered under ------------------------------------------------
# **DOMAINS GROW WITHOUT LIMIT; AREAS DO NOT** (`docs/plan_knowledge_rows.md` §5). An area answers
# *"what part of the game is this"*, and that list is short and stable — which is the whole reason
# there is a level above the branch at all: it puts a bound on the thing that grows.
#
# ⛔ **WHICH AREA A BRANCH IS IN IS THE CONFIG'S ANSWER, AND IT IS NOT DECLARED HERE.** It rides on
# the roster row (`ROSTER_AREA`), off `intensification_ladder.json`'s `branches` table, for exactly
# the reason the node lists stopped being declared here: a hard-coded branch→area table is the
# retired `LADDER_DOMAINS` bug one level up, where the first branch somebody adds without editing
# the client falls out of the screen. What is below is COPY, plus one constant for the single domain
# the client itself constructs.

## ⛔ **WHAT A PLAYER CALLS EACH SUBJECT AREA.** The wire says `food` / `making` / `works`, which is
## the config's vocabulary; these are the words in each heading. **A LABEL TABLE AND NOTHING ELSE** —
## it declares no branches and no order, so an area the config adds still draws (see `area_label`)
## and the order is the wire's own (`FactionReadouts.ladder_areas`).
const AREA_LABELS := {
	&"food": "Food",
	&"making": "Making",
	&"works": "Works",
	&"reach": "Reach",
	&"lore": "Lore",
	&"war": "War",
}

## ⛔ **FALLBACK 1: THE BUCKET FOR A BRANCH WHOSE DESCRIPTOR NAMES NO AREA.** The wire's own `""`,
## kept as a real key rather than turned into an absence, because the knowledge still has to DRAW —
## under the `Other` heading, which always sorts LAST. A knowledge that vanishes because a config
## edit was incomplete is the worst failure this screen has, and it is one it has actually shipped.
const AREA_KEY_NONE := &""
## …and the word that bucket wears. Not a wire token, so it has no entry in `AREA_LABELS`.
const AREA_FALLBACK_LABEL := "Other"

## ⛔ **THE CRAFT FAN'S AREA — the ONE area this client names, and it is not the `LADDER_DOMAINS` bug
## returning.** A craft is not a ladder branch, so no row of the config's `branches` table names its
## area and there is nothing on the wire to read. §5's own table puts craft under Making. **It is a
## single constant for the one domain the CLIENT ITSELF CONSTRUCTS** (`DOMAIN_KEY_CRAFT`, built off
## the `craft_knowledge` vector rather than off the roster) — not a branch→area table, which is the
## thing that would put a config-driven branch's heading back in this file.
const CRAFT_FAN_AREA := &"making"

## ⛔ **THE UNIT SIZES' AREA — the SECOND domain the client itself constructs, for the craft fan's
## reason.** Unit sizes are not a ladder branch: they are learned by fighting, and arrive on the
## `army_learning` section rather than the roster, so no row of the config's `branches` table names
## their area. The config's `areas` list already ends in `war`, so the heading's place in the order
## comes off the wire; this constant only says which heading the client-built row belongs under.
const UNIT_SIZES_AREA := &"war"
const DOMAIN_UNIT_SIZES_LABEL := "Unit sizes"
## Node key of the size at ladder index `i`. Stable across ladders (the LABEL is the people's own
## word), and clear of every ladder and craft key.
const UNIT_SIZE_KEY_FORMAT := "unit_size_%d"
## The reading's three sentences, every size word taken off the people's own ladder.
const UNIT_SIZE_NOTE_SMALLEST_FORMAT := "Your people's smallest unit. Every guard starts as one %s."
const UNIT_SIZE_NOTE_GROWN_FORMAT := "A guard can grow to a %s and hold more than one %s."
const UNIT_SIZE_NOTE_BEYOND_CAP := "No guard grows this big yet."
const UNIT_SIZE_PRACTISE_FORMAT := "Learned by fighting, not researched: every %d battles your people fight in teaches the next size."
## A learning size's progress, in place of a percent: battles fought toward the next of the whole.
const UNIT_SIZE_PROGRESS_FORMAT := "%d of %d battles"
## `NODE_PROGRESS_TEXT`'s absence means the usual whole percent.

## What an area this file has no word for reads as — the wire's own token, capitalized, exactly as
## `domain_label` answers for an unlisted branch. **FALLBACK 2, and it is load-bearing for the same
## reason**: the screen is built from the config, so a heading must never depend on a client table
## having heard of it.
static func area_label(area: StringName) -> String:
	if area == AREA_KEY_NONE:
		return AREA_FALLBACK_LABEL
	return String(AREA_LABELS.get(area, String(area).capitalize()))

## The AREA descriptor's keys (`KnowledgeRoster.group_areas` builds them; nothing else writes one),
## and the key a DOMAIN descriptor carries its own area under.
const AREA_KEY := "key"
const AREA_LABEL := "label"
const AREA_DOMAINS := "domains"
const DOMAIN_AREA := "area"

# ---- a node's three states -------------------------------------------------------------------
# **THREE, AND THE THIRD IS DRAWN.** `not_begun` is what the faction page's knowledge block used to
# SKIP (`if progress <= 0.0: continue`), and that skip is what made the whole ladder invisible to a
# new player: a faction that has learned nothing rendered an EMPTY zone, so nothing on screen said
# there was anything to learn at all. A track at `0.0` is SHOWN, GREYED.

const NODE_STATE_KNOWN := "known"
const NODE_STATE_LEARNING := "learning"
const NODE_STATE_NOT_BEGUN := "not_begun"

## Node keys (`KnowledgeRoster` builds them).
const NODE_KEY := "key"
const NODE_LABEL := "label"
const NODE_DOMAIN := "domain"
const NODE_STATE := "state"
## `0..1`. For a craft track that is the wire's `progress / completion_threshold`, so the client draws
## no scale of its own — a meter whose denominator was guessed would disagree with the sim's own
## reading of the same track.
const NODE_PROGRESS := "progress"
## Optional: the words a learning node's progress reads as INSTEAD of a percent (a unit size is
## learned in whole battles, so `1 of 3 battles` says more than `33%`). Absent means the percent.
const NODE_PROGRESS_TEXT := "progress_text"
## Is this knowledge KNOWN with nothing using it — see `KnowledgeRoster`.
const NODE_UNSPENT := "unspent"
## **Can "unspent" even be ASKED of this node?** `false` for a knowledge that unlocks nothing, which
## has no "using it" to be without. Carried explicitly rather than folded into `NODE_UNSPENT` so the
## filter's count and the detail pane's line can tell *"nothing is using it"* apart from *"there is
## nothing for anything to use"*.
const NODE_UNSPENT_TESTABLE := "unspent_testable"
## Was this knowledge completed THIS turn — see `KnowledgePanelController`.
const NODE_NEW := "new_this_turn"
## What the knowledge lets the faction's hands do, one sentence.
## `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` for a ladder track; `CRAFT_UNLOCK_NOTE_FORMAT` for a craft.
const NODE_NOTE := "note"
## How it is learned — `PRACTISE_NOTES` / `CRAFT_PRACTISE_NOTE`.
const NODE_PRACTISE := "practise"
## Optional: the node's own `Where, now` sentence, when the knowledge states a live reading instead of
## the generic one (`writing` -> the faction's books, `HudBooksVocab.where_now`). Absent or `""` means
## the panel's usual shapes apply.
const NODE_WHERE_OVERRIDE := "where_override"
## The improvement verb this knowledge gates (`SourceForecast.IMPROVEMENT_*`), `""` when it gates
## none. The handle the unspent test uses, and it is taken from `RungGates.RUNG_KNOWLEDGE_TRACKS`
## rather than restated, so what this panel calls "using it" cannot drift from what the compose sheet
## calls "allowed".
const NODE_UNLOCKS := "unlocks"
## How many of the faction's own sources STAND ON what this knowledge unlocked. **A COUNT, NEVER A
## JUMP**: a discovery unlocks a verb across the whole map, so there is no one hex for a jump to land
## on — which is why the knowledge rows are non-locating (§1).
##
## **THERE IS DELIBERATELY NO "…AND N MORE COULD" COUNT BESIDE IT.** The obvious candidate — every
## source NOT already standing on the rung — is not what "could" means: a patch on ground that will
## never take seed cannot take a Sow, and answering that needs each source's own site gates. A number
## the panel cannot back is worse than no number, so the unspent line states the verdict alone.
const NODE_IN_USE_COUNT := "in_use_count"

## The glyph in front of a node's name. Geometric, not emoji, for the reason every other glyph in
## this HUD is (`BandCityPanel` → "chrome glyphs"): they render reliably at any font.
const NODE_GLYPHS := {
	NODE_STATE_KNOWN: "●",
	NODE_STATE_LEARNING: "◐",
	NODE_STATE_NOT_BEGUN: "○",
}

## What the DETAIL's state line reads in each state. **Sentence case, because there is no cell any
## more**: these used to be the right-hand column of a node ROW, which was a cell in a table; the
## chip that replaced the row has no room for a word beside the name, so the two settled states say
## themselves in the reading instead (`docs/plan_knowledge_rows.md` §3).
const NODE_VALUE_KNOWN := "Known"
const NODE_VALUE_NOT_BEGUN := "Not begun"
## The `learning` state line — `HudFormat.meter_bar` plus the whole percent. **THE METER SURVIVES THE
## CHIP'S LOSS HERE**: a block meter does not fit a chip (the chip states the percent alone), and
## this is where a player still sees how far along the bar really is.
const LEARNING_VALUE_FORMAT := "%s %s"
## The percent ON A CHIP, which carries no meter beside it.
const CHIP_PERCENT_FORMAT := "%d%%"

## The progress a learning node states: its own words, or the whole percent.
static func progress_text(node: Dictionary) -> String:
	var words := String(node.get(NODE_PROGRESS_TEXT, ""))
	if words != "":
		return words
	return CHIP_PERCENT_FORMAT % HudFormat.progress_percent(float(node.get(NODE_PROGRESS, 0.0)))

## The meter beside a learning node's percent, in `HudFormat.meter_bar` cells. It reads
## `FactionReadouts.KNOWLEDGE_METER_CELLS` rather than declaring a second one: this panel and the
## faction page draw the SAME track, and two constants is how they come to disagree about what
## half-learned looks like.
const METER_CELLS := FactionReadouts.KNOWLEDGE_METER_CELLS

## The clause a KNOWN node wears when nothing is using it. **NOT "never used"** — nothing in the sim
## or the client records that a verb was ever exercised, and a persisted latch would make a claim
## that cannot survive a reinstall. What IS derivable is the present tense, and the label says
## exactly that much (`docs/plan_knowledge_screen.md` §2).
##
## ⛔ **IT NO LONGER RIDES AS A ROW OF ITS OWN, AND THE STATE STILL HAS TO BE LEGIBLE WITHOUT A
## CLICK.** There is no room for a clause under a chip, so the clause now has THREE carriers and all
## three are wired: the `◇` mark ON the chip, the chip's own `tooltip_text` (the unlock note with
## this clause appended), and the detail's state line.
const UNSPENT_CLAUSE := "nothing is using it"
const UNSPENT_MARK := "◇"


# ---- learning by contact (#531) ------------------------------------------------------------------
# A people learns a discovery it lacks by being around another people that knows it
# (`docs/plan_contact_and_logistics.md` §Settled by #531). The wire's `contact_lessons` list carries
# one row per discovery the VIEWER'S people is being taught this way, naming the strongest source.
# Like the unspent state it has THREE carriers: the `CONTACT_MARK` on the chip, a line appended to
# the chip's tooltip, and the clause on the reading's state line.

## The `contact_lessons` row keys, as the native decoder emits them.
const CONTACT_LESSON_KNOWLEDGE_ID := "knowledge_id"
const CONTACT_LESSON_SUBJECT_FACTION := "subject_faction"
const CONTACT_LESSON_CHANNEL := "channel"
const CONTACT_LESSON_CREDIT := "credit"
## A node's contact lesson — the wire row, `{}` when nothing teaches it by contact.
const NODE_CONTACT_LESSON := "contact_lesson"

## The wire's channel codes (`ContactLessonState.channel`, `ContactChannel::wire_code`).
const CONTACT_CHANNEL_WATCHING := 0
const CONTACT_CHANNEL_TRADE := 1
const CONTACT_CHANNEL_ROAD := 2
## How each channel reads as the tail of the line. A code this table has never heard of drops the
## tail rather than the line: the who is still true when the how is unknown.
const CONTACT_CHANNEL_CLAUSES := {
	CONTACT_CHANNEL_WATCHING: "by watching",
	CONTACT_CHANNEL_TRADE: "by trade",
	CONTACT_CHANNEL_ROAD: "by their road",
}
## *"Learning Penning from the Red Hill people"* — discovery name, then the people's name.
const CONTACT_LINE_FORMAT := "Learning %s from the %s people"
## Joins the channel clause onto the line.
const CONTACT_CLAUSE_SEPARATOR := " — "
## The tooltip's rate, said as TURNS TO LEARN at it — what is left of the track (`KNOWLEDGE_COMPLETE`
## less the node's progress) over the per-turn credit, rounded UP.
##
## ⛔ **NOT A PERCENT A TURN.** Shipped credits run well under 0.0005 a turn (Seed Selection by
## watching at a tie of 0.25 is 0.00025), which a one-decimal percent prints as `+0.0%` beside a chip
## saying the people IS learning it — the screen contradicting itself. A turn count stays legible at
## any rate, and rounding up means it can never read 0 while something is still left to learn.
const CONTACT_RATE_FORMAT := "~%d turns at this rate"
## The chip's mark. `⇄` is the glyph this HUD already draws for goods passing between two bands
## (`DetailFormat.TRANSFER_GLYPH`, in the Arrows block the carets come from), and a lesson is knowledge
## passing between two peoples. Typed rather than aliased so this leaf takes no load-time dependency.
const CONTACT_MARK := "⇄"

## The one sentence, composed in one place so the chip's tooltip and the reading cannot word it
## differently. `""` for a node nothing teaches by contact.
static func contact_line(node: Dictionary) -> String:
	var lesson: Dictionary = node.get(NODE_CONTACT_LESSON, {})
	if lesson.is_empty():
		return ""
	var line := CONTACT_LINE_FORMAT % [String(node.get(NODE_LABEL, "")),
		FactionMark.faction_name(int(lesson.get(CONTACT_LESSON_SUBJECT_FACTION, 0)))]
	var clause := String(CONTACT_CHANNEL_CLAUSES.get(
		int(lesson.get(CONTACT_LESSON_CHANNEL, -1)), ""))
	return line if clause == "" else line + CONTACT_CLAUSE_SEPARATOR + clause

## The rate line for a node's tooltip — `CONTACT_RATE_FORMAT`. `""` for a node nothing teaches by
## contact, AND for a credit at or below zero: no rate line at all rather than a division by it.
static func contact_rate(node: Dictionary) -> String:
	var lesson: Dictionary = node.get(NODE_CONTACT_LESSON, {})
	if lesson.is_empty():
		return ""
	var credit := float(lesson.get(CONTACT_LESSON_CREDIT, 0.0))
	if credit <= 0.0:
		return ""
	var remaining := maxf(HudConst.KNOWLEDGE_COMPLETE - float(node.get(NODE_PROGRESS, 0.0)), 0.0)
	return CONTACT_RATE_FORMAT % int(ceil(remaining / credit))

# ---- the filters -----------------------------------------------------------------------------
# **COUNTS OVER ONE LIST, AND A NON-MATCHING NODE DIMS RATHER THAN DISAPPEARS.** The shape of the
# tree is most of what the screen teaches — two short ladders and a fan — and a filter that removed
# rows would take that away every time it was used, leaving the player reading a list whose length
# they cannot place.

const FILTER_ALL := &"all"
const FILTER_LEARNING := &"learning"
const FILTER_CLOSE := &"close"
const FILTER_UNUSED := &"unused"
const FILTER_NEW := &"new"

const FILTER_SPEC_KEY := "key"
const FILTER_SPEC_LABEL := "label"

## The five, in the order they are drawn: the whole list, then the three questions a player asks of
## it, then what just happened.
const FILTERS: Array[Dictionary] = [
	{FILTER_SPEC_KEY: FILTER_ALL, FILTER_SPEC_LABEL: "All"},
	{FILTER_SPEC_KEY: FILTER_LEARNING, FILTER_SPEC_LABEL: "Learning now"},
	{FILTER_SPEC_KEY: FILTER_CLOSE, FILTER_SPEC_LABEL: "Close"},
	{FILTER_SPEC_KEY: FILTER_UNUSED, FILTER_SPEC_LABEL: "Ready · unused"},
	{FILTER_SPEC_KEY: FILTER_NEW, FILTER_SPEC_LABEL: "New this turn"},
]

## What `close` means: a LEARNING track at or past this fraction. A **threshold on the same 0..1
## scale every node carries**, so a craft's `progress / completion_threshold` and a ladder track's
## raw meter are asked the same question. 0.60 is the prototype's, and it is deliberately well short
## of complete: "close" answers *what would finish if I kept at it*, which a 0.9 bar answers for
## almost nothing.
const CLOSE_FRACTION := 0.60

## `[label] n` on a filter pill. The count rides ON the pill rather than beside it because the pills
## ARE the counts — a player reads the row to find out how many of each there are, and a pill whose
## number was elsewhere would have to be pressed to answer that.
const FILTER_PILL_FORMAT := "%s %d"
const FILTER_ROW_LABEL := "Show"

## What the body says under a filter that matches nothing. It is not an error — a faction with
## nothing close to finished is the ordinary early state — so it names the filter rather than
## apologising. **The nodes are still drawn** (dimmed); this line is a caption over them, which is
## what stops a zero-match filter reading as a broken screen.
const FILTER_EMPTY_FORMAT := "Nothing is %s right now."
const FILTER_EMPTY_CLAUSES := {
	FILTER_LEARNING: "being learned",
	FILTER_CLOSE: "close to finished",
	FILTER_UNUSED: "known and unused",
	FILTER_NEW: "newly learned",
}

# ---- the header's tally ----------------------------------------------------------------------
## The counts the title bar states, in the order it states them: what you have, what is in hand,
## what is untouched, and the one that is a nudge rather than a fact.
const TALLY_KNOWN_FORMAT := "%d known"
const TALLY_LEARNING_FORMAT := "%d learning"
const TALLY_NOT_BEGUN_FORMAT := "%d not begun"
const TALLY_UNSPENT_FORMAT := "%d unspent"
const TALLY_SEPARATOR := " · "

# ---- the inline detail -----------------------------------------------------------------------
## **IT IS A READING, NOT A PLANNER.** No queue, no research order, no pathing, and the only button
## in it is the `✕`. If the block reads as somewhere you SPEND something it has taught the wrong
## thing: a discovery is earned by practice, so the only way to get one is to go and do the work.
##
## **THERE IS NO "LEFT" ANY MORE** — the pinned pane is gone and the reading opens INLINE, beneath
## the row whose chip was pressed (`docs/plan_knowledge_rows.md` §4), rather than sideways in a
## column that no longer exists.

## The three kickers, and they are drawn in the order **does · where · how** — the prototype's
## (`docs/knowledge_rows_ux_proposal.html` → `detailFor`), which is the design. The pinned pane read
## does · how · where; side by side in three columns, *where it stands now* belongs next to *what it
## lets you do* rather than after the practice note.
const DETAIL_HEAD_UNLOCKS := "What it lets you do"
const DETAIL_HEAD_PRACTISE := "How it is learned"
const DETAIL_HEAD_WHERE := "Where, now"

## The `Where, now` lines for a KNOWN ladder track — how many of the faction's own sources stand on
## what it unlocked, and, when none do, how many could.
const DETAIL_WHERE_IN_USE_FORMAT := "%d of your sources stand on it."
const DETAIL_WHERE_IN_USE_ONE := "1 of your sources stands on it."
const DETAIL_WHERE_UNSPENT_NONE := "None of your sources use it yet."
const DETAIL_WHERE_CRAFT_IN_USE := "Your people are holding or making things that are made of it."
const DETAIL_WHERE_CRAFT_UNSPENT := "Nothing your people hold or are making is made of it."
## What `Where, now` says about a knowledge that unlocks nothing to stand on. It is not an absence —
## the knowledge is working — so the line states the effect rather than a count of zero.
const DETAIL_WHERE_UNLOCKLESS := "It works wherever the thing it changes happens; there is nothing to stand on it."
## A node that is not known yet has no "where" at all, and saying "0 sources" about one would read as
## a shortfall rather than as a thing not yet learned.
const DETAIL_NEEDS_HEAD := "Not learned yet"
const DETAIL_NEEDS_LEARNING_FORMAT := "Learned %s of the way."
## The same line for a node whose progress is stated in words (`NODE_PROGRESS_TEXT`).
const DETAIL_NEEDS_LEARNING_TEXT_FORMAT := "Learned: %s."
const DETAIL_NEEDS_NOT_BEGUN := "Your people have not started on this."

# ---- how each knowledge is LEARNED (authored client vocabulary) -----------------------------
## **THE HALF THAT EXISTED NOWHERE IN THE CLIENT.** The rule lived only in a Rust doc comment on
## `intensification_ladder.json` (`_comment_earns_knowledge`, one per rung), and a player was never
## told any of it — which is most of why the ladder read as something that happened TO them.
##
## **IT IS AUTHORED, NOT DERIVED, AND THAT IS FORCED.** The ladder's `earns_knowledge` field is not
## on the wire: the client sees a faction's PROGRESS on a track and the verb each track gates
## (`RungGates.RUNG_KNOWLEDGE_TRACKS`), but nothing that says which step TEACHES it. So these five
## sentences are a transcription of the config, which is authoritative — `plant:wild` earns
## `cultivation`, `plant:tended` earns `seed_selection`, `animal:wild` earns `herding`,
## `animal:pastoral` earns `penning`; the pen rung teaches nothing. **Re-read the config, do not
## re-word these, if a rung's `earns_knowledge` ever moves.**
##
## The two "leave more standing" clauses are the `learn_multiplier` (`_comment_knowledge`: practice
## scales with `floor / MSY_BIOMASS_FRACTION`, and a crew that strips a source to nothing learns
## nothing) — and they appear on exactly the two tracks earned by DRAWING from a source. A rung-3
## source is tended rather than drawn from, so the floor axis has collapsed there
## (`intensification::MANAGED_SOURCE_FLOOR`) and the clause would be a lie on `penning` /
## `seed_selection`.
##
## The voice is the unlock notes' — what your people do, in the second person — so the two lines of
## the detail pane read as one paragraph rather than as two data fields.
const PRACTISE_NOTES := {
	"cultivation": "Your people learn it by gathering from wild patches — leave more standing and they learn faster.",
	"seed_selection": "Your people learn it by working patches they have already cultivated.",
	"worked_land": "Your people learn it by working a farm they have already sown.",
	"herding": "Your people learn it by hunting wild herds — leave more standing and they learn faster.",
	"penning": "Your people learn it by keeping herds they have already tamed.",
	# **THE ROUTE BRANCH'S TWO.** Neither carries a "leave more standing" clause: a road is not drawn
	# from, so there is no floor axis for practice to scale with — what teaches these is the road
	# being USED and being HELD. `route:trail` earns `roadbuilding`, `route:dirt_road` earns `paving`.
	"roadbuilding": "Your people learn it from a trail their own traffic keeps wearing in.",
	"paving": "Your people learn it by keeping a dirt road in good repair.",
	# **THE ROAMING SKILLS** (#799) — standalone knowledges, no rung teaches them.
	"herd_lore": "Learned walking with a migrating herd.",
	"travois": "Learned from goods left behind on long moves.",
	"drives": "Learned from camp kills on a herd you follow.",
	# Storage (#707, #708) — taught by keeping food, fastest when it rots; not by a rung.
	"storage": "Learned by keeping food your people don't eat right away, and fastest when it rots.",
	# Ritual (#692) — taught by gatherings, two bands meeting with no live tie between them, and
	# slowly by a band living near its dead (the ancestor tie, `belief.md`).
	"ritual": "Learned each time your bands meet a band they had no tie to, and slowly by living near your dead.",
	# Messengers (docs/plan_far_kin.md) — taught by staying in touch with far kin and by trade
	# expeditions between your own bands.
	"messengers": "Learned by keeping in touch with kin who live far away, and by trade trips and envoys between your own bands.",
	# Forestry / extraction: each is earned by working the rung beneath the one it unlocks
	# (`earns_knowledge` on deadfall, felling, surface gathering, storage pit; the pen's ranch size tier).
	"woodcraft": "Your people learn it by gathering deadfall from woods.",
	"conservationism": "Your people learn it by working woods they have already felled.",
	"quarrying": "Your people learn it by gathering stone lying on the surface.",
	"granaries": "Your people learn it by keeping a storage pit they have dug.",
	"selective_breeding": "Your people learn it by keeping a ranch, a pen you have fenced out to 2 rings.",
	# Writing (#712) — taught by traffic through the books, faster while the books are over room.
	"writing": "Learned by moving goods through your granaries and along routes, and faster while your books are over their limit.",
}

## The craft half, which needs no table: every craft is learned the same way, and the sim charges the
## lesson per ITEM FINISHED rather than per turn worked (`intensification_ladder.json` →
## `_comment_knowledge_crafting`), which is the one thing a player has to know to make it happen.
const CRAFT_PRACTISE_NOTE := "Your people learn it by finishing things at the bench that are made of it."
## What a craft lets you do. The sim resolves the craft's DISPLAY NAME; this is the only sentence the
## client composes about one, and it says the thing a craft actually buys.
## The fallback, for a craft with no recipe on the wire.
const CRAFT_UNLOCK_NOTE_FORMAT := "Things made of %s can be worked at a bench."
## **WHAT A CRAFT LETS YOU MAKE, FROM THE RECIPE CATALOG** the crafting panel already receives: the
## recipes whose `craft` is this craft, by their display names, lowercased as the work strip words a kit.
const CRAFT_MAKES_FORMAT := "Your people can make: %s."
const CRAFT_MAKES_SEPARATOR := ", "
const CRAFT_MAKES_MORE_FORMAT := "+%d more"
## How many recipe names the line lists before "+N more". Chosen so the unlock column stays inside
## `DETAIL_BLOCK_MIN_HEIGHT` at the card's width (the harness opens every craft to prove it).
const CRAFT_MAKES_NAME_CAP := 4

## ⛔ **`UNLOCKLESS_TRACKS` IS RETIRED — *step or capability* FALLS OUT OF THE CONFIG NOW.**
##
## It was a declared set of the knowledges that gate nothing, and it had to be declared because the client
## could not tell a knowledge that gates nothing from one somebody forgot to wire up. The roster's
## `is_step` answers that from the ladder itself — *does any rung's `unlock_knowledge` name this* —
## so a capability hangs off the end of its ladder because the config says no rung waits on
## it, rather than because this file says so. A knowledge that stops gating a rung stops being a step
## with no second table to remember.
##
## The key the roster row carries it under.
const ROSTER_IS_STEP := "is_step"
## …and the rest of a roster row, which `KnowledgeRoster` reads and nothing else writes.
const ROSTER_KNOWLEDGE_ID := "knowledge_id"
const ROSTER_DISPLAY_NAME := "display_name"
const ROSTER_BRANCH := "branch"
## …and the SUBJECT AREA of the branch that teaches it, one level above `ROSTER_BRANCH`. Read off
## the config's `branches` table sim-side, and `""` when the descriptor names none (`AREA_KEY_NONE`).
const ROSTER_AREA := "area"
const ROSTER_ORDER := "order"

# ---- the words -------------------------------------------------------------------------------
const PANEL_TITLE := "What your people know"
## The launcher's MARK — the key `HudSprites.for_mark` resolves to the drawn CAIRN
## (`docs/plan_knowledge_screen.md` §1, `assets/icons/hud/cairn.png`). ONE key for BOTH surfaces
## that wear it, because the mechanisms differ and the art must not: the action-bar launcher takes it
## as a `Button.icon` and the turn orb's `knowledge_learned` row as a `TextureRect` swapped in for its
## `Label`.
const LAUNCH_MARK := "cairn"
## The launcher's FALLBACK face — what both of those surfaces render when `HudSprites.for_mark`
## returns `null`, which is the same contract every other art family has with its emoji. `▲` is the
## cairn's silhouette and is geometric, so it renders reliably where an emoji would not; it is also
## the text-glyph seam `ACTION_CRAFTING`'s `⚒` still ships on, that one having no art.
const LAUNCH_GLYPH := "▲"
const LAUNCH_TOOLTIP := "What your people know"
const CLOSE_GLYPH := "✕"
## ⛔ **FOLDING IS NOT HIDING, AND THE CARET IS THE ONLY PART OF THAT A PLAYER CAN PRESS.** A folded
## heading stays on screen and goes on saying what is inside it, which is how this level keeps the
## promises the node states already make — a `0.0` track is drawn greyed, and the filters dim rather
## than remove. The old `_build_knowledge_block` skip drew nothing at all; that is the difference in
## kind, and a heading that stopped carrying its tally would be that skip wearing a caret.
const FOLD_GLYPH_OPEN := "▾"
const FOLD_GLYPH_FOLDED := "▸"
const CLOSE_TOOLTIP := "Close"

# ---- geometry --------------------------------------------------------------------------------
## ⛔ **THE CARD'S WIDTH IS FIXED — this is not a nominal floor any more.** It was, and that is what
## `docs/plan_knowledge_rows.md` §1 measured: a column layout's content minimum was
## `230 × domains + 336`, so six domains wanted ~1,716px and the ten to twelve the civilization-steps
## plan commits want 2,636–3,096 on a 1,920 viewport that docked panels have already bitten into.
## Rows put the growth on HEIGHT, which scrolls, and leave width a function of ladder DEPTH — capped
## at ~4 rungs by design — so one number fits every domain count. 820 is the prototype's
## `.card { max-width: 820px }`.
##
## **`refit` applies exactly this, never the content's demand**, so opening and closing a reading
## cannot move the card (§4).
const PANEL_WIDTH := 820.0
## …and the floor it may shrink to when the ROOM is narrower than `PANEL_WIDTH`. Below this the card
## would be narrower than one chip plus its name gutter, and the internal horizontal scroll carries
## the rest.
const PANEL_MIN_WIDTH := 360.0
const PANEL_MIN_HEIGHT := 260.0
const VIEWPORT_MARGIN := 12.0

## The hairline between two domain rows (and under the header). It was the seam between the columns
## and the detail pane; it is the rule between rows now.
const COLUMN_SEPARATOR_THICKNESS := 1.0
const HEADER_SEPARATION := 14
const HEADER_PADDING_H := 18
const HEADER_PADDING_V := 14
const FILTER_ROW_SEPARATION := 6

# ---- a domain ROW ------------------------------------------------------------------------------
## The row's own padding, inside the card's content box.
const ROW_PADDING_H := 16
const ROW_PADDING_V := 7
## The domain NAME's gutter, right-aligned against the chips — a fixed width so every row's first
## chip starts on the same vertical, which is what makes a stack of rows read as a list of ladders
## rather than as ragged text. The gutter's own width, then the gap to the first chip.
const ROW_NAME_WIDTH := 88.0
const ROW_NAME_GUTTER := 12

# ---- an AREA HEADING ---------------------------------------------------------------------------
## The heading's own box. **The horizontal padding is the domain row's**, deliberately the same const
## rather than a twin, so a heading and the rows it gathers share one left edge.
const AREA_HEAD_PADDING_H := ROW_PADDING_H
const AREA_HEAD_PADDING_V := 6
## Between the caret, the area's name and its tally.
const AREA_HEAD_SEPARATION := 10

## **THE RAIL, ROTATED.** A LADDER draws this hairline BETWEEN two chips; the craft FAN draws
## `FAN_GAP` of nothing instead. One `if` on the domain's `shape` descriptor, never on its name.
const CONNECTOR_LENGTH := 14.0
const FAN_GAP := 5.0
## The connector's thickness. Deliberately the SAME const the column rail used rather than a twin:
## it is the same hairline, drawn along the other axis.
const RAIL_THICKNESS := 1.0

# ---- a node CHIP -------------------------------------------------------------------------------
## The chip's box. **Identical in both selection states** — the selected chip's border is drawn
## inside these margins — so selecting a knowledge never reflows its row.
const CHIP_PADDING_H := 9
const CHIP_PADDING_V := 5
## Between the chip's own parts: glyph, name, percent, unspent mark, contact mark — and between
## the reading's state line and its contact clause.
const CHIP_SEPARATION := 6
const CHIP_BORDER_THICKNESS := 1


# ---- the INLINE detail --------------------------------------------------------------------------
## **DERIVED, so the reading lines up under the row's first chip** rather than under the card's edge:
## the row's own padding, plus the name gutter, plus the gap to that chip.
const DETAIL_INDENT := ROW_PADDING_H + int(ROW_NAME_WIDTH) + ROW_NAME_GUTTER
## The `SIGNAL` bar down the reading's leading edge, and the gap between it and the text.
const DETAIL_BAR_THICKNESS := 2
const DETAIL_BAR_GUTTER := 14
const DETAIL_SECTION_SEPARATION := 12
## The three kicker/body columns, and the gutter between them.
const DETAIL_SECTION_GUTTER := 22
const DETAIL_SECTION_COUNT := 3
## The FLOOR on one reading column's share (`KnowledgePanel._detail_section_width`, which derives the
## share from the width the card was actually fitted to). The fixed terms — the indent, the right
## margin, the leading bar and the two gutters — are most of the card at `PANEL_MIN_WIDTH`, so the
## share genuinely can be driven small there; below this it is not a narrow column but a broken one,
## and at zero or less it stops being a wrap width at all (a `custom_minimum_size.x` of 0 on an
## autowrapping Label wraps at nothing). It does NOT bind at any width the card can take today — the
## derivation answers around 200 at `PANEL_WIDTH` and still comfortably above this at
## `PANEL_MIN_WIDTH` — so it is the guard against a future chrome or indent change rather than a term
## in the ordinary layout.
const DETAIL_SECTION_MIN_WIDTH := 40.0

## ⛔ **THE RESERVE THAT STOPS THE CARD BREATHING** (`docs/plan_knowledge_rows.md` §4). The detail
## block is mounted in BOTH states — open, and empty — at this minimum height, so the body's
## minimum does not change when a knowledge is opened or closed: the gap simply moves from
## the bottom of the list to under the open row. A card fitted to its content instead would narrow on
## every close and widen on every open, and on a card centred in its room that is a visible lurch in
## both directions from the middle of the screen, on every click.
##
## **MEASURED, not chosen.** Set to `0.0` and walked over every node the shipped roster carries, the
## card reads 324 closed and 463 open at its widest reading (`cultivation`, whose three sections are
## the longest copy in the table) — so the open block wants 169. **`writing` is now the tallest reading**
## (its three columns each wrap to four lines, and the over-limit Where sentence carries two numbers that
## cannot be cut): its open block measures 190 (the card grew 6px at the old 184 reserve), which is what
## this is set to, with no slack. A shorter reserve does not break the layout, it only lets the card breathe again for
## whichever node overflows it, which is why the preview chapter opens EVERY node rather than one.
const DETAIL_BLOCK_MIN_HEIGHT := 190.0

## How much a node dimmed by the filter keeps. Non-matching chips DIM rather than disappear, and this
## is how far — far enough to read as "not this" at a glance, not so far as to be unreadable, since
## the point of dimming instead of hiding is that the whole tree stays legible.
const FILTERED_OUT_ALPHA := 0.35

const TITLE_FONT_SIZE := 12
const TALLY_FONT_SIZE := 11
const FILTER_FONT_SIZE := 10
const DOMAIN_HEAD_FONT_SIZE := 10
## The AREA heading is set a rung ABOVE the domain names it gathers, so the two levels are told apart
## by their weight on the page rather than by a second colour doing the work; its tally matches the
## header's own `TALLY_FONT_SIZE` relationship to the title, one size down from the name beside it.
const AREA_HEAD_FONT_SIZE := 11
const AREA_TALLY_FONT_SIZE := 10
const NODE_NAME_FONT_SIZE := 13
## The percent on a learning chip.
const NODE_VALUE_FONT_SIZE := 11
const DETAIL_TITLE_FONT_SIZE := 15
const DETAIL_HEAD_FONT_SIZE := 9
const DETAIL_BODY_FONT_SIZE := 12
const EMPTY_FONT_SIZE := 11

## Identity handles, so a harness finds a control by what it IS rather than by the face it happens to
## wear — the `HudWidgets.POLICY_RUNG_META` idiom. Each carries the thing's own key.
const NODE_META := "knowledge_node"
const FILTER_META := "knowledge_filter"
const DOMAIN_META := "knowledge_domain"
const RAIL_META := "knowledge_rail"
const TALLY_META := "knowledge_tally"
const EMPTY_NOTE_META := "knowledge_empty_note"
## An AREA HEADING, carrying the area's own key — so a harness finds a heading by the area it IS
## rather than by the word it happens to be wearing, and can ask whether a FOLDED one is still drawn.
const AREA_META := "knowledge_area"
## The INLINE detail block. It carries the key of the node it is reading, or `""` when it is mounted
## with nothing selected — so a harness can ask both *how many are mounted* (exactly one, always)
## and *which row is it sitting under*, which is the pair of claims the toggle rests on.
const DETAIL_META := "knowledge_detail"
## The reading's contact clause, carrying the node's key — so a harness asks which reading says
## *"Learning … from …"* rather than reading the sentence back.
const CONTACT_META := "knowledge_contact"

## The tint each state's name and glyph take. `not_begun` is `INK_FAINT` — GREYED, not hidden.
##
## A `static var` rather than a `const` because `HudStyle`'s palette is THEMED and is assigned at
## `apply_palette` time — the same contract `HudCraftingVocab` has, and `HudPalette` calls both.
static var NODE_INKS := {
	NODE_STATE_KNOWN: HudStyle.SIGNAL,
	NODE_STATE_LEARNING: HudStyle.INK,
	NODE_STATE_NOT_BEGUN: HudStyle.INK_FAINT,
}

static func apply_palette() -> void:
	NODE_INKS = {
		NODE_STATE_KNOWN: HudStyle.SIGNAL,
		NODE_STATE_LEARNING: HudStyle.INK,
		NODE_STATE_NOT_BEGUN: HudStyle.INK_FAINT,
	}

## What a lesson the catalog states an effect for does, in the knowledge screen's own voice. The
## hand-written `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` wins where it has a sentence.
const LESSON_NOTE_SITE_FORMAT := "Your people can now sow a %s on well-watered ground beyond the places they gather."
const LESSON_NOTE_REGROWTH_FORMAT := "Herds in a %s regrow %s× faster."
const LESSON_NOTE_GAIN_DECIMALS := 2
