class_name HudKnowledgeVocab

## The KNOWLEDGE SCREEN's vocabulary leaf (`docs/plan_knowledge_screen.md` §3) — the words it says,
## the domains it groups by, the tabs and pills it counts and the geometry the card is laid out on. A
## DECLARATION BLOCK, the `HudCraftingVocab` shape: a new label or threshold goes HERE rather than as
## a fresh `const` on the panel, which is what keeps a const block from regrowing into a
## merge-conflict surface.
##
## **THE PLAYER-FACING WORD IS *IMPROVE*, NEVER *CLIMB A RUNG*.** "Rung" and "climb" are the
## intensification arc's INTERNAL vocabulary and they do not survive contact with a player. Nothing in
## this file says either word, and that is a rule rather than an accident.
##
## ⛔ **THE DOMAIN ROWS ARE NOT DECLARED HERE — THE WIRE'S OWN ROSTER BUILDS THEM.** What is left here
## is COPY, and only copy: the player-facing name of a BRANCH and of an AREA, the one-line area blurbs,
## and the authored note tables. A knowledge, branch or area this file has never heard of still draws —
## it simply has less to say.
##
## **THE UNLOCK NOTES ARE NOT RE-AUTHORED HERE.** `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` is the
## "what it lets you do" copy, and the panel reads it, so no two surfaces naming a discovery can
## describe it differently. What this file adds is the half that existed nowhere in the client: how a
## knowledge is LEARNED (`PRACTISE_NOTES`), what to do with one that is ready (`READY_HINTS`) and what
## it is used on (`IN_USE_NOUNS`).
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
# the client falls out of the screen. What is below is COPY, plus one constant per domain the
# client itself constructs (the craft fan, unit sizes).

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

## ⛔ **THE CRAFT FAN'S AREA — one of the two areas this client names (with `UNIT_SIZES_AREA`), and it
## is not the `LADDER_DOMAINS` bug returning.** A craft is not a ladder branch, so no row of the config's `branches` table names its
## area and there is nothing on the wire to read. §5's own table puts craft under Making. **It is a
## single constant for a domain the CLIENT ITSELF CONSTRUCTS** (`DOMAIN_KEY_CRAFT`, built off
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
## A size above every guard's cap: what it holds (its own words, so no two sizes read alike), and
## that it is bigger than a city's guard grows. "More than one" sidesteps pluralising a ladder word
## (`Corps`).
const UNIT_SIZE_NOTE_BEYOND_CAP_FORMAT := "A %s holds more than one %s, bigger than a city's guard grows."
## Names no battle count: `battles_per_size` is an opening value, and later sizes are expected to ask
## for more than battles. The progress is a percent, like every other knowledge.
const UNIT_SIZE_PRACTISE_NOTE := "Fight battles"
## The smallest size needs no lesson: every guard starts as one.
const UNIT_SIZE_START_NOTE := "Known from the start"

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

## ⛔ **ONE LINE PER AREA, AND AN AREA WITH NO LINE DRAWS NONE.** What an area is for, said once above its
## domain rows. **COPY ONLY, keyed by the config's area token** — an area the config adds still draws
## its tab and its rows, and simply has no blurb line until somebody writes one (no filler stands in
## for it).
const AREA_BLURBS := {
	&"food": "What feeds your people: the land, the herds, and keeping food.",
	&"making": "Gathering materials, and working them into things.",
	&"works": "Things built once and used by everyone.",
	&"reach": "Moving far, and staying in touch.",
	&"lore": "Belief, memory and record.",
	&"war": "How your people fight, and how big their armies grow.",
}

## The blurb under an area tab, `""` for an area with none.
static func area_blurb(area: StringName) -> String:
	return String(AREA_BLURBS.get(area, ""))

# ---- a node's three states -------------------------------------------------------------------
# **THREE, AND THE THIRD IS DRAWN.** `not_begun` is what the faction page's knowledge block used to
# SKIP (`if progress <= 0.0: continue`), and that skip is what made the whole ladder invisible to a
# new player: a faction that had learned nothing rendered an EMPTY zone, so nothing on screen said
# there was anything to learn at all. A track at `0.0` is SHOWN, as a dashed outline.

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
## Is this knowledge KNOWN with nothing using it — see `KnowledgeRoster`.
const NODE_UNSPENT := "unspent"
## **Can "unspent" even be ASKED of this node?** `false` for a knowledge that unlocks nothing, which
## has no "using it" to be without.
const NODE_UNSPENT_TESTABLE := "unspent_testable"
## Was this knowledge completed THIS turn — see `KnowledgePanelController`.
const NODE_NEW := "new_this_turn"
## What the knowledge lets the faction's hands do, one sentence.
const NODE_NOTE := "note"
## The knowledge's LEARNED BY checklist — `[{label, done, figure, fraction}]` (the `REQ_*` keys). A
## LIST, so a second requirement (a leader, #1001) is one more row and no new layout.
const NODE_REQS := "requirements"
## Optional: the node's own `In use` sentence, when the knowledge states a live reading instead of the
## generic one (`writing` -> the faction's books, `HudBooksVocab.where_now`).
const NODE_WHERE_OVERRIDE := "where_override"
## The improvement verb this knowledge gates (`SourceForecast.IMPROVEMENT_*`), `""` when it gates
## none. The handle the unspent test uses, taken from the ladder catalog rather than restated, so what
## this panel calls "using it" cannot drift from what the compose sheet calls "allowed".
const NODE_UNLOCKS := "unlocks"
## How many of the faction's own sources STAND ON what this knowledge unlocked.
const NODE_IN_USE_COUNT := "in_use_count"
## The verb chip in the reading: the word the compose sheet uses for what this unlocks, `""` for a
## knowledge that unlocks no verb.
const NODE_VERB := "verb"
## One sentence on what to do with this knowledge when it is ready to use, `""` when it has none.
const NODE_HINT := "hint"
## The PACE inputs, and which of the two sims they came from (`PACE_KIND_*`).
const NODE_PACE_KIND := "pace_kind"
const NODE_PRACTICE_PER_TURN := "practice_per_turn"
const NODE_PRACTITIONERS := "practitioners"
const NODE_ITEMS_TO_LEARN := "items_to_learn"

## A knowledge's pace is read off the ladder's progress row, off the craft row, or does not exist
## (unit sizes are learned by fighting battles, which has no per-turn rate).
const PACE_KIND_LADDER := "ladder"
const PACE_KIND_CRAFT := "craft"
const PACE_KIND_NONE := ""

## The progress row's keys, per knowledge, on the wire (`practice` rides beside `knowledges`) and on
## a craft row.
const PRACTICE_ROW_KEY := "practice"
const PRACTICE_PER_TURN_KEY := "practice_per_turn"
const PRACTITIONERS_KEY := "practitioners"
const CRAFT_ITEMS_TO_LEARN_KEY := "items_to_learn"

## A checklist line's keys.
const REQ_LABEL := "label"
const REQ_DONE := "done"
const REQ_FIGURE := "figure"
const REQ_FRACTION := "fraction"

## The mark in front of a done requirement, and the figure a finished one carries.
const REQ_DONE_MARK := "✓"
const REQ_DONE_FIGURE := "done"

## The mark on a token whose knowledge is known and not in use, and on its row.
const READY_MARK := "◇"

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

# ---- the views: tabs and pills ---------------------------------------------------------------
# **TWO INDEPENDENT AXES, AND THE PILL WINS WHILE IT IS ON.** The left list picks a TAB (`Now`, or one
# area); the three pills in the header pick a PILL VIEW that replaces the middle with that pill's
# knowledges across every area. Clearing the pill, or picking any tab, returns to that tab.

## The first tab's key. An area's tab is keyed by the area's own token.
const TAB_NOW := &"now"
## No pill on.
const PILL_NONE := &""

## **THE PILLS' PREDICATES, AND THE COUNT AND THE LIST ARE ONE FUNCTION** (`KnowledgeRoster.matches`).
## `FILTER_NEW` is not a pill: it is the Now tab's first section and the orb's freshly-learned row.
const FILTER_KNOWN := &"known"
const FILTER_LEARNING := &"learning"
const FILTER_READY := &"ready"
const FILTER_NEW := &"new"

const FILTER_SPEC_KEY := "key"
const FILTER_SPEC_LABEL := "label"
const FILTER_SPEC_BLURB := "blurb"

## The three pills, in the order they are drawn.
const PILLS: Array[Dictionary] = [
	{FILTER_SPEC_KEY: FILTER_KNOWN, FILTER_SPEC_LABEL: "%d known",
		FILTER_SPEC_BLURB: "Everything your people know, by area."},
	{FILTER_SPEC_KEY: FILTER_LEARNING, FILTER_SPEC_LABEL: "%d learning",
		FILTER_SPEC_BLURB: "Everything your people are learning, closest first in each area."},
	{FILTER_SPEC_KEY: FILTER_READY, FILTER_SPEC_LABEL: "◇ %d ready to use",
		FILTER_SPEC_BLURB: "Known, and nothing uses it yet. Each says what to do."},
]

const PILL_CLEAR_LABEL := "✕ Clear"

## The tight form's way back from a reading, naming the list it returns to. NOT "Back": the stage
## strip above has its own, which does something else.
const BACK_TO_LIST_FORMAT := "‹ %s"
## What a pill's list is called on that link (the pill's own face carries a count).
const PILL_LIST_NAMES := {
	FILTER_KNOWN: "Known",
	FILTER_LEARNING: "Learning",
	FILTER_READY: "Ready to use",
}

## The Now tab.
const TAB_NOW_LABEL := "Now"
const TAB_NOW_COUNT_FORMAT := "%d to look at"
const TAB_AREA_COUNT_FORMAT := "%d/%d"

## The three Now sections.
const SECTION_NEW_TITLE := "LEARNED THIS TURN"
const SECTION_COMING_TITLE := "COMING ALONG"
const SECTION_COMING_SUB := "closest first"
const SECTION_READY_TITLE := "READY TO USE"
const SECTION_READY_SUB := "known, and nothing uses it yet"
## **Coming along is capped; the Learning pill shows every one.**
const COMING_ALONG_CAP := 6
const COMING_ALONG_EMPTY := "Gather, hunt or build, and your people start learning."

const FIGURE_NEW := "NEW"
const BADGE_NEW := "NEW"
const PERCENT_FORMAT := "%d%%"
## `Name · Area` under a row's token.
const ROW_NAME_FORMAT := "%s · %s"
## `Area · Branch` under the reading's name.
const READING_WHERE_FORMAT := "%s · %s"
## A pill view's area heading: the area, then how many of its knowledges the pill holds.
const PILL_AREA_COUNT_FORMAT := "%d"

# ---- the reading ---------------------------------------------------------------------------------
## Nothing selected. It says what to do next rather than describing the empty slot.
const READING_EMPTY := "Pick anything to read what it does and how your people learn it."
const READING_HEAD_LETS := "LETS YOUR PEOPLE"
const READING_HEAD_LEARNED_BY := "LEARNED BY"
const READING_HEAD_IN_USE := "IN USE"

const STATE_NEW := "Learned this turn"
const STATE_KNOWN := "Known"
const STATE_LEARNING_FORMAT := "Learning · %d%%"
const STATE_NOT_BEGUN := "Not begun"

## The pace line, off the ladder's practice rate: turns left at last turn's rate, then who is doing it.
const PACE_TURNS_FORMAT := "≈ %d turns at this pace"
const PACE_TURNS_ONE := "≈ 1 turn at this pace"
const PACE_BANDS_FORMAT := " · %d bands doing it now"
const PACE_BAND_ONE := " · 1 band doing it now"
const PACE_PAUSED := "Paused. Take up the work above to keep learning it."
## A row has no checklist above it, so its paused line names the work itself: `Paused · <learned-by phrase>`.
const PACE_PAUSED_ROW_FORMAT := "Paused · %s"
const PACE_PAUSED_ROW := "Paused"
## …and a craft's: how many more things have to be finished at the bench.
const PACE_CRAFT_FORMAT := "≈ %d more things to make"
const PACE_CRAFT_ONE := "≈ 1 more thing to make"

## The line a Coming-along row carries when it has no pace to state.
const LEARNED_BY_FORMAT := "Learned by: %s"
## Joins the contact line and its rate.
const CONTACT_JOIN := " · "

const IN_USE_FORMAT := "Used on %d of your %s."
const IN_USE_CRAFT := "Your people have things made of it, or are making them."
const READY_USE_FORMAT := "◇ Ready to use. %s"

# ---- how each knowledge is LEARNED (authored client vocabulary) -----------------------------
## **THE HALF THAT EXISTED NOWHERE IN THE CLIENT.** The rule lived only in a Rust doc comment on
## `intensification_ladder.json`, and a player was never told any of it. **AUTHORED, NOT DERIVED,
## AND THAT IS FORCED**: the ladder's `earns_knowledge` field is not on the wire. Each line is the
## requirement the reading's LEARNED BY checklist shows, and — lowercased — the tail of a row's
## *Learned by:* line, so it is a short imperative phrase rather than a sentence.
##
## The two "leave more standing" clauses are the `learn_multiplier`: practice scales with how much a
## source keeps, and they appear on exactly the two tracks earned by DRAWING from a source. **Re-read
## the config, do not re-word these, if a rung's `earns_knowledge` ever moves.**
const PRACTISE_NOTES := {
	"cultivation": "Gather from wild patches, and leave more standing to learn faster",
	"seed_selection": "Work patches you have cultivated",
	"worked_land": "Work a farm you have sown",
	"herding": "Hunt wild herds, and leave more standing to learn faster",
	"penning": "Keep herds you have tamed",
	"roadbuilding": "Wear a trail in with your own traffic",
	"paving": "Keep a dirt road in good repair",
	"herd_lore": "Walk with a migrating herd",
	"travois": "Make long moves that leave goods behind",
	"drives": "Make camp kills on a herd you follow",
	"storage": "Keep food in store; rot and goods wearing out in the open teach fastest",
	"ritual": "Meet bands you had no tie to, or live near your dead",
	"messengers": "Keep in touch with far kin, and make trade trips",
	"woodcraft": "Gather deadfall from woods",
	"conservationism": "Work woods you have felled",
	"quarrying": "Gather stone lying on the surface",
	"granaries": "Keep a storage pit you have dug",
	"selective_breeding": "Keep a ranch, a pen fenced out to 2 rings",
	"writing": "Move goods through granaries and along routes; faster while your books are over their limit",
}

## The craft half, which needs no table: every craft is learned the same way, and the sim charges the
## lesson per ITEM FINISHED rather than per turn worked, which is the one thing a player has to know to
## make it happen.
const CRAFT_PRACTISE_NOTE := "Finish things made of it at the bench"
## What a craft lets you do, from the recipe catalog the Production overlay already receives: the recipes
## whose `craft` is this craft, by their display names, lowercased as the work strip words a kit.
## The fallback, for a craft with no recipe on the wire.
const CRAFT_UNLOCK_NOTE_FORMAT := "Things made of %s can be worked at a bench."
const CRAFT_MAKES_FORMAT := "Your people can make: %s."
const CRAFT_MAKES_SEPARATOR := ", "
const CRAFT_MAKES_MORE_FORMAT := "+%d more"
const CRAFT_MAKES_NAME_CAP := 4
## What a ready craft says to do: make its first recipe at the bench. The fallback names no recipe.
const CRAFT_HINT_FORMAT := "Make %s at the bench."
const CRAFT_HINT_FALLBACK := "Make something at the bench."
## The verb chip every craft carries.
const CRAFT_VERB := "Make at the bench"

## ⛔ **WHAT TO DO WITH A KNOWLEDGE THAT IS READY, IN THE COMPOSE SHEET'S OWN WORDS.** Keyed by the real
## knowledge id, one sentence each. **Every unspent-testable knowledge must have one** (the harness
## asserts it), and each verb was checked against what the band and tile UI says: `Cultivate`, `Sow`,
## `Tame`, `Corral`, `Fell`, `Coppice`, `Quarry`, `Grade` and `Pave` are the ladder catalog's verbs
## (the policy picker and the compose sheet's own buttons), a drying rack and a storage pit are what
## the camp builds, and *Store* raises a granary on a pit. A craft's hint is composed from its recipes
## (`CRAFT_HINT_FORMAT`).
const READY_HINTS := {
	"cultivation": "Set Cultivate on a Thriving wild patch.",
	"seed_selection": "Sow a field on rich, watered ground.",
	"worked_land": "Sow a field away from water.",
	"herding": "Set Tame on a wild herd that can be kept.",
	"penning": "Corral a tamed herd.",
	"storage": "Build a drying rack, a storage pit or a storehouse.",
	"granaries": "Raise a granary on a storage pit.",
	"woodcraft": "Set Fell on a wood.",
	"conservationism": "Coppice a rich wood.",
	"quarrying": "Quarry rich rock.",
	"roadbuilding": "Grade a trail your traffic has worn in.",
	"paving": "Pave a dirt road you keep.",
	"ritual": "Raise a monument where bands have met.",
}

# ---- ART: which mark stands for which knowledge and area --------------------------------------------

## Knowledge id -> `assets/icons/hud/<mark_id>.png`. Resolved by `HudSprites.for_mark_optional`: a mark
## whose PNG is not made yet draws the first letter instead, with no warning. `worked_land`,
## `selective_breeding`, `granary`, `writing`, `travois` and `roadbuilding` are marks waiting on art.
## Paving reuses `road` (drawn as paving slabs).
const KNOWLEDGE_MARKS := {
	"cultivation": "cultivate",
	"seed_selection": "sow",
	"worked_land": "worked_land",
	"herding": "tame",
	"penning": "corral",
	"selective_breeding": "selective_breeding",
	"storage": "storage_pit",
	"granaries": "granary",
	"woodcraft": "fell",
	"conservationism": "coppice",
	"quarrying": "quarry",
	"ritual": "monument",
	"messengers": "envoy",
	"herd_lore": "follow",
	"travois": "travois",
	"drives": "pursue",
	"writing": "writing",
	"roadbuilding": "roadbuilding",
	"paving": "road",
	"tanning": "hide",
	"weaving": "fibre",
	"bone_working": "bone",
	"knapping": "stone",
	"woodworking": "wood",
}
## Every unit size of the War area shares one mark.
const UNIT_SIZE_MARK := "warrior"
## Area key -> mark; the Now tab's own.
const AREA_MARKS := {
	&"food": "food",
	&"works": "road",
	&"war": "warrior",
	&"making": "area_making",
	&"reach": "area_reach",
	&"lore": "area_lore",
}
const NOW_MARK := "knowledge_now"
## The art's share of a token's diameter, and a tab icon's edge.
const TOKEN_ART_FRACTION := 0.55
const TAB_ICON_SIZE := 18.0

## The mark a node would draw: `""` for a node with no art named (a craft, a knowledge the config adds).
static func mark_for_node(node: Dictionary) -> String:
	if StringName(node.get(NODE_DOMAIN, &"")) == DOMAIN_KEY_UNIT_SIZES:
		return UNIT_SIZE_MARK
	return String(KNOWLEDGE_MARKS.get(String(node.get(NODE_KEY, "")), ""))

## The art for a node, `null` when none is named or the PNG is not made yet.
static func art_for_node(node: Dictionary) -> Texture2D:
	return HudSprites.for_mark_optional(mark_for_node(node))

## ⛔ **THE KNOWLEDGES WHOSE IN-USE TEST IS A CAPABILITY, NOT A RUNG** — the only two the catalog cannot
## answer by "a source of the faction's stands on the step it unlocked":
## - `worked_land` unlocks no verb: it relaxes a site rule (`site_relaxations`), so it is used when a field
##   the faction owns stands on ground WITHOUT fresh water (`CAPABILITY_DRY_FIELDS`);
## - `granaries` is counted off the faction's own books (`books_granaries`, `CAPABILITY_BOOKS_GRANARIES`), the
##   number the sim already publishes for it.
## Every other knowledge asks the catalog (`KnowledgeRoster.ladder_in_use_count`).
const KNOWLEDGE_WORKED_LAND := "worked_land"
const KNOWLEDGE_GRANARIES := "granaries"
const CAPABILITY_DRY_FIELDS := "dry_fields"
const CAPABILITY_BOOKS_GRANARIES := "books_granaries"
## Storage is used by a drying rack (the catalog's own count) AND by any store of ours standing: a pit, a granary, a storehouse, a tribe's too.
const CAPABILITY_STORES := "stores_standing"
const STORAGE_STORE_RUNGS := ["storage_pit", "granary", "storehouse"]
const CAPABILITY_TESTS := {
	KNOWLEDGE_WORKED_LAND: CAPABILITY_DRY_FIELDS,
	KNOWLEDGE_GRANARIES: CAPABILITY_BOOKS_GRANARIES,
	"storage": CAPABILITY_STORES,
}
## The sedentarization row's key for the granary count.
const BOOKS_GRANARIES_KEY := "books_granaries"
## `TileState.terrain_tags` bit 1: Freshwater (`MapView.TERRAIN_TAG_KEYS`).
const TERRAIN_TAG_FRESHWATER := 1 << 1

## What a knowledge is USED ON, for *Used on 3 of your patches.* — keyed by id. A knowledge with no
## entry states no count.
const IN_USE_NOUNS := {
	"cultivation": "patches",
	"seed_selection": "fields",
	"worked_land": "farms",
	"herding": "tamed herds",
	"penning": "pens",
	"storage": "stores",
	"granaries": "granaries",
	"woodcraft": "felling sites",
	"conservationism": "coppices",
	"quarrying": "quarries",
	"roadbuilding": "roads",
	"paving": "paved roads",
	"ritual": "monuments",
}

## The verb chip for a knowledge whose unlock is not a ladder-catalog verb: the word the build or
## order UI uses. A catalog verb is read off the catalog instead (`KnowledgeRoster`), capitalized.
## A list: one chip per thing the knowledge lets the people build. A knowledge listing several (`storage`) shows all of them and wins over
## the catalog's first verb, which would name only one (`Rack`).
const VERB_CHIPS := {
	"storage": ["Drying rack", "Storage pit", "Storehouse"],
	"granaries": ["Store"],
	"ritual": ["Raise a monument"],
	"worked_land": ["Sow anywhere fertile"],
}

## ⛔ **`UNLOCKLESS_TRACKS` IS RETIRED — *step or capability* FALLS OUT OF THE CONFIG NOW.** The roster's
## `is_step` answers it from the ladder itself — *does any rung's `unlock_knowledge` name this*.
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
## returns `null`. `▲` is the cairn's silhouette and is geometric, so it renders reliably where an
## emoji would not.
const LAUNCH_GLYPH := "▲"
const LAUNCH_TOOLTIP := "What your people know"
const CLOSE_GLYPH := "✕"
const CLOSE_TOOLTIP := "Close"

# ---- geometry --------------------------------------------------------------------------------
## ⛔ **THE CARD IS A FIXED SIZE, WIDTH AND HEIGHT, AND NOTHING THE PLAYER DOES CHANGES IT.** Selecting
## a knowledge, switching tab or turning a pill on all change what is INSIDE the card; the card does
## not breathe, because on a card centred in its room that is a lurch from the middle of the screen on
## every click. The middle column scrolls and so does the reading, so no content can outgrow the card.
## It narrows (and shortens) only when the ROOM itself is smaller.
const PANEL_WIDTH := 1180.0
const PANEL_HEIGHT := 640.0
## …and the floors it may shrink to when the ROOM is smaller. Below the width the three columns
## cannot all be shown, and the internal scrolls carry the rest.
const PANEL_MIN_WIDTH := 360.0
const PANEL_MIN_HEIGHT := 260.0
const VIEWPORT_MARGIN := 12.0

const HEADER_SEPARATION := 14
const HEADER_PADDING_H := 20
const HEADER_PADDING_V := 12
const PILL_ROW_SEPARATION := 8
const RULE_THICKNESS := 1.0

## The three columns. The tab list and the reading are fixed; the middle takes what is left.
const TAB_COLUMN_WIDTH := 200.0
const READING_WIDTH := 370.0
## ---- the TIGHT form (the card too narrow for three columns) --------------------------------
## The narrowest the middle may be and still sit beside the reading.
const MIDDLE_MIN_WIDTH := 420.0
## Below this card width (less the card's own chrome, added where the stylebox is in reach) the screen
## is two columns: tabs, then ONE pane holding the list or the reading.
const WIDE_MIN_CONTENT_WIDTH := TAB_COLUMN_WIDTH + READING_WIDTH + MIDDLE_MIN_WIDTH + 2.0 * RULE_THICKNESS
## The narrowest list (inside its padding) that still takes two rows abreast; narrower, one. Below this a
## row's `Name · Area` is cut off. The full-width card's middle is over it, the middle of the real 1920x1080
## room under it.
const LIST_TWO_COLUMN_MIN_WIDTH := 500.0
const COLUMN_PADDING := 14
const MIDDLE_PADDING_H := 24
const MIDDLE_PADDING_V := 18
const READING_PADDING := 20
const READING_SECTION_SEPARATION := 16

## A tab.
const TAB_PADDING_H := 10
const TAB_PADDING_V := 8
const TAB_SEPARATION := 3
const TAB_BAR_HEIGHT := 4.0
const TAB_CORNER_RADIUS := 6
const TAB_SELECTED_BAR_WIDTH := 3
const TAB_DOT_DIAMETER := 7.0

## A domain row in an area tab: its label's width, the gap to the tokens and the row's padding.
const DOMAIN_LABEL_WIDTH := 96.0
const DOMAIN_ROW_SEPARATION := 14
const DOMAIN_ROW_PADDING_V := 10

## A token: the diameter in a domain row, in a list row and in the reading; the cell it sits in; the
## stroke of its ring; the dash pattern of a not-begun outline.
const TOKEN_DIAMETER := 52.0
const TOKEN_DIAMETER_ROW := 40.0
const TOKEN_DIAMETER_READING := 64.0
const TOKEN_CELL_WIDTH := 92.0
const TOKEN_RING_WIDTH := 3.0
const TOKEN_OUTLINE_WIDTH := 1.5
const TOKEN_DASH_COUNT := 16
const TOKEN_SELECTION_GAP := 4.0
const TOKEN_SELECTION_WIDTH := 2.0
const TOKEN_ARC_POINTS := 48
## The connector between two ladder tokens: how far it reaches each way from the cell boundary (the
## gap between two circles is `TOKEN_CELL_WIDTH - TOKEN_DIAMETER`, so it is half of that each side).
const CONNECTOR_REACH := (TOKEN_CELL_WIDTH - TOKEN_DIAMETER) * 0.5
const CONNECTOR_THICKNESS := 2.0
const CELL_SEPARATION := 4
const CELL_ROW_GAP := 14
## The `NEW` badge and the `◇` mark on a token.
const BADGE_HEIGHT := 14.0
const BADGE_PADDING_H := 6.0
const BADGE_RISE := 9.0
const BADGE_CORNER_RADIUS := 7
const READY_MARK_INSET := -6.0

## A row in the Now tab or a pill view.
const LIST_COLUMNS := 2
const LIST_GAP := 8
const LIST_ROW_PADDING_H := 12
const LIST_ROW_PADDING_V := 9
const LIST_ROW_SEPARATION := 12
const LIST_ROW_TEXT_SEPARATION := 2
const LIST_SECTION_SEPARATION := 22
const SECTION_HEAD_SEPARATION := 10
const ROW_BORDER_WIDTH := 1
const ROW_CORNER_RADIUS := 8

## The reading's checklist.
const REQ_MARK_DIAMETER := 18.0
const REQ_BAR_HEIGHT := 6.0
const REQ_BAR_INDENT := 26
const REQ_SEPARATION := 10
const VERB_CHIP_PADDING_H := 10
## The gap between the chips of a knowledge that lets the people build several things.
const VERB_CHIP_SEPARATION := 6
const VERB_CHIP_PADDING_V := 4
const READING_HEAD_SEPARATION := 8
const READING_TOKEN_GAP := 14

## How far the selection / new blue is lightened from the HUD's deep `READY` blue, so it reads as ink
## on the dark card rather than as a fill.
const NEW_BLUE_LIGHTEN := 0.4
## How far the amber is darkened for the ink drawn ON an amber token.
const AMBER_INK_DARKEN := 0.78
## The dark fill of a learning token, as a fraction of the card's own panel colour lightened.
const LEARNING_FILL_LIGHTEN := 0.08

# ---- type scale ------------------------------------------------------------------------------
const TITLE_FONT_SIZE := 14
const PILL_FONT_SIZE := 12
const TAB_NAME_FONT_SIZE := 14
const TAB_COUNT_FONT_SIZE := 11
const BLURB_FONT_SIZE := 13
const DOMAIN_HEAD_FONT_SIZE := 11
const TOKEN_NAME_FONT_SIZE := 12
const TOKEN_FIGURE_FONT_SIZE := 11
const TOKEN_GLYPH_FONT_SIZE := 22
const TOKEN_GLYPH_FONT_SIZE_ROW := 17
const TOKEN_GLYPH_FONT_SIZE_READING := 28
const BADGE_FONT_SIZE := 9
const READY_MARK_FONT_SIZE := 14
const SECTION_TITLE_FONT_SIZE := 12
const SECTION_SUB_FONT_SIZE := 12
const ROW_NAME_FONT_SIZE := 14
## A list row's line wraps to this many lines; anything longer elides, with the full text as the tooltip.
const ROW_LINE_MAX_LINES := 2
const ROW_LINE_FONT_SIZE := 12
const ROW_FIGURE_FONT_SIZE := 13
const READING_NAME_FONT_SIZE := 20
const READING_WHERE_FONT_SIZE := 12
const READING_STATE_FONT_SIZE := 13
const READING_HEAD_FONT_SIZE := 11
const READING_BODY_FONT_SIZE := 14
const READING_PACE_FONT_SIZE := 13
const READING_CONTACT_FONT_SIZE := 13
const REQ_FONT_SIZE := 14
const REQ_FIGURE_FONT_SIZE := 12
const REQ_MARK_FONT_SIZE := 11
const VERB_CHIP_FONT_SIZE := 13

## Identity handles, so a harness finds a control by what it IS rather than by the face it happens to
## wear — the `HudWidgets.POLICY_RUNG_META` idiom. Each carries the thing's own key.
const NODE_META := "knowledge_node"
const TAB_META := "knowledge_tab"
const PILL_META := "knowledge_pill"
const ROW_META := "knowledge_row"
const SECTION_META := "knowledge_section"
const DOMAIN_META := "knowledge_domain"
const CONNECTOR_META := "knowledge_connector"
const READING_META := "knowledge_reading"
const READING_PART_META := "knowledge_reading_part"
const CONTACT_META := "knowledge_contact"
const PACE_META := "knowledge_pace"
const CLEAR_META := "knowledge_clear"
const BACK_TO_LIST_META := "knowledge_back_to_list"
const BLURB_META := "knowledge_blurb"
## What a row or token reports through `META_DONE`: a connector's colour state.
const META_DONE := "done"

# ---- the palette, in the HUD's own roles ----------------------------------------------------
# The POC's three roles mapped onto `HudStyle`: AMBER (known, progress) is `WARN`, TEAL (ready to use)
# is `SIGNAL`, BLUE (new, selection) is `READY` lightened. Read at call time — the palette is themed.

static func ink_amber() -> Color:
	return HudStyle.WARN

static func ink_ready() -> Color:
	return HudStyle.SIGNAL

static func ink_new() -> Color:
	return HudStyle.READY.lightened(NEW_BLUE_LIGHTEN)

## The ink drawn ON an amber token (a known one).
static func ink_on_amber() -> Color:
	return HudStyle.WARN.darkened(AMBER_INK_DARKEN)

## The fill of a learning token.
static func learning_fill() -> Color:
	return HudStyle.PANEL_SOLID.lightened(LEARNING_FILL_LIGHTEN)

## What a lesson the catalog states an effect for does, in the knowledge screen's own voice. The
## hand-written `FactionReadouts.KNOWLEDGE_UNLOCK_NOTES` wins where it has a sentence.
const LESSON_NOTE_SITE_FORMAT := "Your people can now sow a %s on well-watered ground beyond the places they gather."
const LESSON_NOTE_REGROWTH_FORMAT := "Herds in a %s regrow %s× faster."
const LESSON_NOTE_GAIN_DECIMALS := 2

# ---- composed lines (pure, so the harness can assert them without drawing) ------------------

## `"≈ 9 turns at this pace · 2 bands doing it now"`, the Paused sentence, or a craft's finished-things
## count — `""` for a node with no pace to state (not learning, or unit sizes).
static func pace_line(node: Dictionary) -> String:
	if String(node.get(NODE_STATE, "")) != NODE_STATE_LEARNING:
		return ""
	var bands := int(node.get(NODE_PRACTITIONERS, 0))
	var clause := ""
	if bands == 1:
		clause = PACE_BAND_ONE
	elif bands > 1:
		clause = PACE_BANDS_FORMAT % bands
	match String(node.get(NODE_PACE_KIND, PACE_KIND_NONE)):
		PACE_KIND_LADDER:
			var per_turn := float(node.get(NODE_PRACTICE_PER_TURN, 0.0))
			if per_turn <= 0.0:
				return PACE_PAUSED
			var left := maxf(HudConst.KNOWLEDGE_COMPLETE - float(node.get(NODE_PROGRESS, 0.0)), 0.0)
			var turns := maxi(int(ceil(left / per_turn)), 1)
			return (PACE_TURNS_ONE if turns == 1 else PACE_TURNS_FORMAT % turns) + clause
		PACE_KIND_CRAFT:
			var items := int(node.get(NODE_ITEMS_TO_LEARN, 0))
			if items <= 0:
				return ""
			return (PACE_CRAFT_ONE if items == 1 else PACE_CRAFT_FORMAT % items) + clause
	return ""

## The contact line and its rate on one line, `""` when nothing teaches the node by contact.
static func contact_text(node: Dictionary) -> String:
	var line := contact_line(node)
	if line == "":
		return ""
	var rate := contact_rate(node)
	return line if rate == "" else line + CONTACT_JOIN + rate

## The first requirement line, lowercased at its first letter, for `Learned by: …`.
static func learned_by_tail(node: Dictionary) -> String:
	var reqs: Array = node.get(NODE_REQS, [])
	if reqs.is_empty():
		return ""
	var text := String((reqs[0] as Dictionary).get(REQ_LABEL, ""))
	return text.substr(0, 1).to_lower() + text.substr(1)

## **A ROW'S ONE LINE OF TEXT**, by the list it sits in. `new`: its unlock note. `coming`: the pace
## line, or *Learned by: …*. `ready`: the what-to-do hint. `known`: what it is used on, else its note.
static func row_line(node: Dictionary, mode: StringName) -> String:
	match mode:
		FILTER_NEW:
			return String(node.get(NODE_NOTE, ""))
		FILTER_LEARNING:
			var pace := pace_line(node)
			var tail := learned_by_tail(node)
			if pace == PACE_PAUSED:
				return PACE_PAUSED_ROW_FORMAT % tail if tail != "" else PACE_PAUSED_ROW
			if pace != "":
				return pace
			return LEARNED_BY_FORMAT % tail if tail != "" else ""
		FILTER_READY:
			return String(node.get(NODE_HINT, ""))
		FILTER_KNOWN:
			var used := in_use_line(node)
			return used if used != "" else String(node.get(NODE_NOTE, ""))
	return ""

## **THE READING'S IN-USE SENTENCE** — only for a KNOWN knowledge that can be asked (or that states its
## own live reading). In use: *Used on N of your <noun>.*; ready: *◇ Ready to use. <hint>*. `""` otherwise.
static func in_use_line(node: Dictionary) -> String:
	if String(node.get(NODE_STATE, "")) != NODE_STATE_KNOWN:
		return ""
	var override := String(node.get(NODE_WHERE_OVERRIDE, ""))
	if override != "":
		return override
	if not bool(node.get(NODE_UNSPENT_TESTABLE, false)):
		return ""
	if bool(node.get(NODE_UNSPENT, false)):
		return READY_USE_FORMAT % String(node.get(NODE_HINT, ""))
	var noun := String(IN_USE_NOUNS.get(String(node.get(NODE_KEY, "")), ""))
	if noun == "":
		return IN_USE_CRAFT
	return IN_USE_FORMAT % [int(node.get(NODE_IN_USE_COUNT, 0)), noun]

## The reading's state line.
static func state_line(node: Dictionary) -> String:
	match String(node.get(NODE_STATE, "")):
		NODE_STATE_KNOWN:
			return STATE_NEW if bool(node.get(NODE_NEW, false)) else STATE_KNOWN
		NODE_STATE_LEARNING:
			return STATE_LEARNING_FORMAT % int(round(float(node.get(NODE_PROGRESS, 0.0)) * 100.0))
	return STATE_NOT_BEGUN
