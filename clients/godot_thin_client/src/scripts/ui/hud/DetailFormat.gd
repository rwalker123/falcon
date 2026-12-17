class_name DetailFormat

## THE SHARED DETAIL-RENDER LAYER (docs/plan_hud_decomposition.md).
##
## WHAT THIS IS. Everything that turns a list of `"Key: value"` detail LINES into the BBCode the HUD's
## detail surfaces actually show — the renderer (`detail_bbcode`), the per-row key→tint registry it
## consults, and the ~20 label / `*_value_hex` leaves those tints and the line PRODUCERS share. Plus
## the pure band-dict arithmetic behind the Food row (`band_net_food` and friends) and behind the Band
## panel's food-outlook chart, which reads the same family (`band_provisions` = the larder the
## projection starts from, `merged_arrival_schedule` = every source's arrivals summed slot-by-slot).
##
## WHY IT IS ITS OWN FILE. Four clusters render detail rows through one formatter — the selection
## card's land drawer, its occupant drawer, the Band/City panel's vitals label and the disclosure
## popover — and the coming `BandPanelController` split would otherwise have to carry the formatter
## with it or inject it as a Callable. Same measurement that produced `SourceForecast` / `HudWidgets`.
##
## EVERYTHING HERE IS `static`, STATELESS AND PURE — no node, no `_hud` back-ref, no snapshot cache.
## The two pieces of HUD state the formatter used to reach sideways for are threaded as EXPLICIT
## PARAMETERS instead:
##   * the per-render TINT CONTEXT (`Context` below) — the selected band's food runway / morale /
##     fertility plus the disclosure carets. These were `HudLayer` members written by the line
##     producers, reset by four different hosts and read ONLY here; a value passed down cannot be
##     stale, and cannot be reset in the wrong order.
##   * `world_herds` for the Attack/Defense reference bars (`append_danger_component_lines`), the same
##     thread-it-in treatment `SourceForecast` gave the grid-wrap pair.
##
## CONSTS. The rule is: a const lives HERE iff every one of its readers moved here. The herd-drawer
## vocabulary came with `herd_summary_lines` (the pen/husbandry/range/size rows, `OVERGRAZING_WARNING`,
## `FULLY_HERDED`, `CORRAL_PROGRESS_COMPLETE`, `PEN_STARVING_LABEL`) and the expedition
## delivery/tooltip vocabulary with the tooltip trio, plus the recovery-guidance PAIR (the tint
## registry matches the glyph, the producer emits the text — splitting them across files would put a
## one-string invariant in two). The rest of that vocabulary now lives HERE too (the morale-breakdown
## indent + sign glyphs, `MORALE_CAUSE_*`, `CORRAL_GLYPH`, the `FOOD_LABEL_*` table), except the
## `Food`/`Morale` row keys, which live in `HudDisclosureVocab` (`DETAIL_ROW_*`) — each read as
## `Module.X`, so there is exactly one place each phrase is typed.
##
## The one thing this module deliberately does NOT own is the POPOVER those disclosure carets open:
## that half needs a Node to `add_child` into, so it lives in `DisclosureController`. The two are
## bidirectionally coupled by the `[url]` meta this file emits and that one parses — split by node
## ownership, not by "formatter vs popover".

# ---- Detail-row carets (the disclosure affordance this file RENDERS; the popover it opens is
# `DisclosureController`'s). The meta PREFIX (`BREAKDOWN_TOGGLE_META_PREFIX`) lives in
# `HudDisclosureVocab` — both modules and both harnesses read it, so it is shared vocabulary rather
# than either half's own.
# ---- Consts absorbed from HudLayer (const/vocabulary extraction) ----
const FOOD_ACTION_FORAGE := "forage"

const FOOD_ACTION_HUNT := "hunt"

# Per-cohort morale cause (snapshot PopulationCohortState.moraleCause; 0 = None).
const MORALE_CAUSE_NONE := 0

const MORALE_CAUSE_TERRAIN := 1

const MORALE_CAUSE_COLD := 2

const MORALE_CAUSE_UNREST := 3

# The band stands beyond walking reach of the belief place it remembers (where its dead lie).
const MORALE_CAUSE_CULTURE := 4

# The band's head-count exceeds its cohesion ceiling (about 150; belief on its tile lifts it).
const MORALE_CAUSE_COHESION := 5

# The band's leader is failing it: orders Falling or the people hungry at the meal (a band with no leader never reads this).
const MORALE_CAUSE_LEADERSHIP := 6

# A camp taken or warriors lost (`moraleWar`, the wire's cause 7): the war shock, a one-off.
const MORALE_CAUSE_WAR := 7
const MORALE_CAUSE_LABEL_WAR := "the camp was taken or warriors lost"
## The breakdown row's wording of the same term: "The camp was taken" / "Warriors lost" (the wire carries the sum, not the reason).
const MORALE_CAUSE_LABEL_WAR_CAPITAL := "The camp was taken / warriors lost"

# Plain-language cause labels, shared by the drawer morale line and the alert reason.
# Cold reads "harsh climate" because the server penalty fires on hot OR cold deviation.
const MORALE_CAUSE_LABEL_TERRAIN := "harsh terrain"

# The plain wordings, used when the band's tile does NOT rate Harsh/Hostile (or has no rating): the sim
# drains a little morale on almost every terrain, so "harsh" is claimed only where `TileHabitability`
# says so — the same authority the tile card's Habitability row reads.
const MORALE_CAUSE_LABEL_TERRAIN_PLAIN := "terrain"

const MORALE_CAUSE_LABEL_COLD_PLAIN := "climate"

const MORALE_CAUSE_LABEL_COLD := "harsh climate"

const MORALE_CAUSE_LABEL_UNREST := "unrest"

# Deliberately not "culture": the positive-unrest breakdown row already reads "culture" (cohesion).
const MORALE_CAUSE_LABEL_CULTURE := "far from its sacred ground"

const MORALE_CAUSE_LABEL_COHESION := "too many to hold together"

const MORALE_CAUSE_LABEL_LEADERSHIP := "the leader is failing"

# |morale_delta| below this (0.5%/turn) reads as flat (no arrow), so trivial drift — nearly every tile
# bleeds a hair today — isn't shown as a decline. (The ▲/▼ ARROWS are `BandDetailLines`', the only
# thing that draws them.)
const MORALE_TREND_EPSILON := 0.005

# Itemized morale breakdown — the seven signed Layer-1 contributions (their sum IS
# morale_delta) rendered as indented sub-lines under the Morale headline when morale is
# concerning or declining. Tinted by sign (▲ positive = healthy, ▼ negative = amber).
const MORALE_BREAKDOWN_INDENT := "    "

# (The two CONTRIBUTION LABELS `settling`/`culture` are `BandDetailLines`', and the recovery-guidance
# pair `DetailFormat`'s — each moved with every one of its readers.)
const MORALE_CONTRIB_POSITIVE_GLYPH := "▲"

const MORALE_CONTRIB_NEGATIVE_GLYPH := "▼"

# Positive-lever morale hints on the action buttons (tooltip suffixes).
const MORALE_HINT_SCOUT := "Scout unknown ground — reveals nearby tiles and lifts the band's spirits (+morale)."

const MORALE_HINT_PERSISTENT := "  Hunting a herd also lifts morale each turn (+morale/turn)."

const CORRAL_GLYPH := "🐄"

# ---- The four LADDER RUNG glyphs, glyph-ONLY -----------------------------------------------------
# The rung BADGES below (`cultivation_built_label` / `field_built_label` / `corral_built_label`) weld
# the glyph to its
# words — "🌾 Tended Patch" — which a one-glyph column cannot take. These are the same marks with the
# words stripped, so a mark column reads the glyph and a detail row reads the label WITHOUT either
# slicing the other's string. One home per glyph, and every one of them is REUSED, never minted here:
#   plants:  wild → 🌾 Tended Patch → ▦ Field       animals: wild → ◎ pastoral → 🐄 penned
# The two FIELD/PASTORAL marks come from `FoodIcons.POLICY_ICONS` — the ladder's own table, where each
# verb wears the glyph of THE RUNG IT BUILDS, so `sow`'s ▦ IS the Field's mark and `tame`'s ◎ IS the
# pastoral herd's. **The animal side has no rung glyph of its own and must borrow**:
# `husbandry_built_label` (Domesticated) and `corral_built_label` (Corralled) BOTH wear 🐄, so reusing
# it for the pastoral rung would
# make pastoral and penned indistinguishable — the one distinction a rung mark exists to draw.
const CULTIVATION_GLYPH := "🌾"

## The pixel side of a rung badge's art inside a detail row (`rung_badge_markup`); the door mark's size,
## since both sit in the same rows and a badge drawn bigger than the figure beside it reads as emphasis.
const RUNG_BADGE_IMG_PX := HudDisclosureVocab.DOOR_MARK_ICON_PX

## **A RUNG BADGE'S GLYPH BECOMES ITS VERB'S ART, AT RENDER TIME.** The `*_built_label` helpers keep
## returning glyph-led strings (harness needles, `rung_value_hex`'s word needles and every plain-text
## consumer read them), and the detail renderer — whose host is a `RichTextLabel` — swaps the lead for
## `[img]` here, the `door_mark` mechanism. The colour emoji 🐄 / 🌾 render differently per platform;
## the art does not. A verb with no bundled art leaves the glyph in place (the null fallback).
## Order matters: `Domesticated` (the TAME rung) is matched before the generic corral lead.
static func rung_badge_markup(text: String) -> String:
    var pairs := [
        [husbandry_built_label(), HudConst.LABOR_POLICY_TAME, HUSBANDRY_BUILT_WORD],
        [cultivation_built_label(), SourceForecast.IMPROVEMENT_CULTIVATE, CULTIVATION_BUILT_WORD],
        [field_built_label(), HudConst.LABOR_POLICY_SOW, FIELD_BADGE_LABEL],
        [CORRAL_GLYPH + " ", "corral", ""],
    ]
    for pair in pairs:
        var label := String(pair[0])
        if not text.contains(label):
            continue
        var verb := String(pair[1])
        var path := String(HudSprites.SPRITE_PATHS.get(verb, ""))
        if path == "" or HudSprites.for_policy(verb) == null:
            continue
        var img := "[img=%dx%d]%s[/img] " % [RUNG_BADGE_IMG_PX, RUNG_BADGE_IMG_PX, path]
        return text.replace(label, img + String(pair[2]))
    return text

static func field_glyph() -> String:
    return FoodIcons.for_policy(HudConst.LABOR_POLICY_SOW)

static func pastoral_glyph() -> String:
    return FoodIcons.for_policy(HudConst.LABOR_POLICY_TAME)

# ---- Band/City panel identity grid ---------------------------------------------------------------
# The panel's own header already states the band's name + settlement stage, so the summary rows there
# drop the `Unit: <name>` row (a THIRD copy of the same name) and replace `Size: <n>` (population
# under another name) with the labor line — same numbers, one row, in the identity grid where they
# belong. The Occupants-card drawer (FOREIGN bands, and the no-panel ui_preview fallback) keeps
# Unit/Size: it has no panel header naming the band, and a foreign band exposes no worker breakdown.
# The population/workers LINE is gone from the summary entirely: the band zone's People and
# Workforce bars state the same numbers as two readable charts, and a text restatement above them
# was the third telling of one fact.
# Category breakdown rows under Food reuse the morale breakdown's indent + ▲/▼ glyphs, so they flow
# through the SAME `DetailFormat.detail_bbcode` indented-sub-line path (sign-tinted: ▲ income green, ▼
# eaten amber) — no inline color tags, which mis-layout between the KV table segments.
const FOOD_LABEL_GATHERED := "Gathered"

const FOOD_LABEL_HUNTED := "Hunted"

# THE CONSUMPTION DEBIT — what the band's PEOPLE ate. It has no animal counterpart: the `🐄 Pen feed
# (animals)` row that stood beside it is retired with `penFeedUpkeep`, because human food is not
# animal feed. A pen eats the grass its fenced footprint grows and the hay its keeper carries in, and
# what those two leave uncovered starves the herd (`pen_fed_fraction` < 1) instead of draining the
# people's larder — so a pen has nothing to report on THIS ledger at all. The bare word is therefore
# unambiguous again; the "(people)" qualifier only ever existed to contrast with the animals' row.
const FOOD_LABEL_CONSUMED := "Consumed"

# THE HUNGER ROW — the part of the people's NEED the larder could not cover this turn, because the
# meal is eaten before the take lands. It sits under `Consumed` (what was eaten, the larder identity's
# term) and names the need itself, so `Consumed` + this row = what the band needed, and the rows sum
# to the headline rate (income − need).
const FOOD_LABEL_WENT_HUNGRY_FORMAT := "Went hungry — needed %s"

# The SPOILAGE debit (#706): food that rotted this turn — the larder's food past its keeping class's
# shelf life plus any caravan pack that rotted on the walk home. The sim answers it as
# `PopulationCohortState.foodSpoiled` (the client never re-derives it), and it is a loss term of the
# larder identity:
# `larder_delta == income − consumption − food_spoiled − food_miscounted − food_left_behind + received − sent`.
const FOOD_LABEL_SPOILED := "Spoiled"

# The MISCOUNT debit (#712): food that went missing because the people kept more books (granaries +
# pooling routes) than they have room to keep track of. Its own subtracted term in the larder identity
# beside `food_spoiled`, read off `PopulationCohortState.foodMiscounted` (never re-derived); the readout
# that explains it is `HudBooksVocab`.
const FOOD_LABEL_MISCOUNTED := "Lost to miscount"

# The LEFT-BEHIND debit (#732): food a long move dropped — the band moved farther than its ferry reach
# and the sim shed it down to what its workers can carry. The sim answers it as
# `PopulationCohortState.foodLeftBehind` (the client never re-derives it), accumulated from the move
# command to the next turn frame like the transfer pair, and it is a loss term of the identity:
# `larder_delta == income − consumption − food_spoiled − food_miscounted − food_left_behind + received − sent`.
const FOOD_LABEL_LEFT_BEHIND := "Left behind"

# The TRANSFER glyph (arc #527): food that crossed between bands, in or out. Those crossings are the
# fifth and sixth terms of the larder identity
#   larder_delta == income − consumption − food_spoiled − food_miscounted − food_left_behind
#                   + received − sent
# and they close a hole that was NEVER about trade alone: `balance_supply_networks` has been pooling
# food between neighbouring larders every turn since turn one, so any two co-networked bands had a
# Food line that silently did not add up — by the whole transfer, not a rounding drift.
#
# **THE GENERIC `From other bands` / `To other bands` PAIR THIS GLYPH WAS INTRODUCED FOR IS RETIRED**
# (issue #548), and with it the rows that stated a direction without stating a link. Every crossing
# now renders under one of the two LINK KINDS below, netted per kind — see the block that follows for
# why the readout names the link instead. The glyph outlived the pair because both kinds wear it.
#
# **A PLAIN ARROW, NOT A HANDSHAKE OR A CART**, for two reasons. What these rows report is a
# neighboring camp being handed some of this one's stores as often as it is a shipment arriving, so a
# trade glyph would promise a deal the supply network never made. And the emoji that says "deal" (🤝) is not in this client's fallback
# font: it renders as an INVISIBLE gap — no tofu box, just a wider indent — which is the silent
# failure mode `Typography.gd` is retired for. ⇄ is in the Arrows block the ▸/◀/▲▼ carets already
# come from, so it draws everywhere they do. **One glyph for both rows**, unlike Consumed and Lost to
# raids: these two are ONE fact in two directions, and the row's own words say which way.
const TRANSFER_GLYPH := "⇄"

# ---- THE LINK THE GOODS MOVED OVER (issue #548) --------------------------------------------------
# The retired pair said a transfer happened and nothing about HOW, which is the one thing a player can
# act on: one of these two links they built, and the other happens whether they look or not. So the
# row names the KIND OF LINK, and there are exactly two of them today:
#
#   * **Local exchange** — `balance_supply_networks`, the automatic balancing between camps standing
#     within reach of one another. Nobody orders it and nobody built it.
#   * **Trade route** — a shipment: a party arriving with cargo, or the draw a party takes when it
#     launches. This one the player did.
#
# ⛔ **IT NAMES THE LINK AND NEVER THE COUNTERPARTY — in a POPOVER ROW.** Bands carry real names (issue
# #615 shipped the curated list), but a variable-length name wraps a 354px vitals row and dragged a
# whole pixel-fitting apparatus behind it when it was tried; a link kind is two fixed phrases and
# cannot wrap. The counterparty IS named where there is room for it: the band dock's Trade tab
# (issue #731), one line per shipment.
#
# ⛔ **AND NOTHING SAYS "POOLED".** One anonymous pot is how `balance_commodity` is implemented, not
# what happens in the world: each camp holds its own stores and hands some of them to a short
# neighbor.
#
# **DIRECTION IS THE SIGN'S JOB, exactly as it is on every other row of these breakdowns** — ▲ green
# for what came in, ▼ amber for what went out, decided by `food_breakdown_row` from the number it is
# handed. That is why one phrase serves both directions and there is no `From` / `To` pair here.
#
# **ONE CONSTANT EACH, READ BY BOTH LEDGERS.** The fodder popover uses these very strings rather than
# a copy: two accounts wording one event two ways is a drift that has already had to be undone once.
const TRANSFER_LABEL_LOCAL := "%s Local exchange" % TRANSFER_GLYPH
const TRANSFER_LABEL_ROUTE := "%s Trade route" % TRANSFER_GLYPH

## **THE THIN RULE BETWEEN THE ROWS THAT SUM TO THE FOOD HEADLINE AND THE `⇄` TRANSFER ROWS BELOW IT.**
## A popover line, not a word: `detail_bbcode` draws it as a dim dashed rule. It leads with a control
## character (the lineage sentinels' idiom) so no row text can collide with it, and it carries no digit,
## so a reader summing the rows' figures skips it.
const BREAKDOWN_DIVIDER_LINE := "\u001c"
## The rule is a run of box-drawing dashes, indented like the rows it separates (an `[hr]` was tried: the
## engine draws it inline, so it either vanished or pushed the next row's text to its right). The count
## spans the rows' text within the 300px breakdown popover.
const BREAKDOWN_DIVIDER_GLYPH := "─"
const BREAKDOWN_DIVIDER_LENGTH := 26
## Small, so the rule's line stays a hairline of space between the two groups rather than a blank row.
const BREAKDOWN_DIVIDER_FONT_SIZE := 6
# ---- WHAT A BAND'S OWN PARTIES MOVED (issue #731) --------------------------------------------------
# The Route arm carries more than trade: a hunt's haul dropped off, a party folding home, and the
# larder a party takes when it launches all book there because a party CARRIED them. To a player they
# are the band's own hunting and foraging, not a trade route, so the popovers split them out by the
# crossing's CAUSE and state them beside Hunted / Gathered — and `⇄ Trade route` keeps shipments alone.
# Direction is the sign's job here as on every other row, so each is one phrase.
const TRANSFER_LABEL_BROUGHT_HOME := "Brought home"
const TRANSFER_LABEL_PARTY_RATIONS := "Party rations"
## What ANOTHER people's party brought when it joined this band (cause `party_defected`, issue #512).
## Beside the band's own party rows because it books on the same Route arm and for the same reason —
## a party carried it — but it is neither this band's haul nor trade.
const TRANSFER_LABEL_PARTY_DEFECTED := "Joined from another people"

# ---- THE FODDER LEDGER'S TWO FLOWS, the labels of the `Fodder:` row's own breakdown. The larder has
# exactly two: what the band's fodder Fields GREW this turn (`fodder_income`) and what its pens ATE
# (`fodder_need`, the sim's sum over the pens it keeps). They are named for the THING at each end —
# the harvest and the animals — because the row above states neither and the popover has to answer
# *why is this draining*.
#
# **`Pens`, not `Fed to pens` or `Consumed`**: the food ledger's `Consumed` is the PEOPLE's, and a fodder
# larder that also said "Consumed" would read as the same account twice. One noun per debit.
const FODDER_LABEL_GROWN := "Grown"
const FODDER_LABEL_PENS := "Pens"

# ---- THE THREE KITS (`docs/plan_hunt_through_combat.md` §4.8) ------------------------------------
# ONE KIT, ONE JOB: spears raise a hunter's `attack`, a SLED is the HUNT's carry (a carcass is one
# lumpy object you drag out whole), BASKETS are the FORAGE web's (berries are loose and bounded by
# what you can hold). The three names are typed once, here, because the Kit ROW lists them and the Kit
# BREAKDOWN explains them — and the pairing of a kit with its role is the whole readout: a sled line
# quoting the forage carry, or a basket line quoting the hunt's, is exactly the defect slice 5
# corrected in the sim and the one this client must not reintroduce.
const KIT_LABEL_SPEARS := "Spears"
const KIT_LABEL_SLED := "Sled"
const KIT_LABEL_BASKETS := "Baskets"

# The item ids the labels belong to, and the list the conditions arrive in. The wire carries ONE ROW
# PER ITEM (`{item_id, remaining}`) rather than three fixed floats, because the item table is server
# config — a fixed field set could not have carried the trapping kit's `traps`. A cohort from a
# snapshot that predates the TOE carries an empty list, which is what the Kit row's presence gate
# reads.
const KIT_ITEM_CONDITIONS_KEY := "kit_item_conditions"
const KIT_ITEM_ID_KEY := "item_id"
const KIT_ITEM_REMAINING_KEY := "remaining"

# **UNITS THE BAND OWNS** (`KitItemCondition.count`) — the ownership statement, so nothing has to
# infer it from a condition of zero: a worn-out item and one the band never had both read
# `remaining 0`, and `count > 0` is what separates them.
#
# **IT IS UNITS, AND `KIT_ITEM_WORKERS_HOLDING_KEY` BESIDE IT IS PEOPLE.** The two are the same
# number only while every item is held by one person, which is true of the whole shipped roster and
# is not a rule — see `kit_units_owned` for the one place that distinction is deliberately spent.
const KIT_ITEM_COUNT_KEY := "count"

# **THE BAND HAS NOT STATED HOW MANY IT OWNS** — an item with no published row, or a row from a
# fixture that predates the field. Distinct from `0`, which is the real and sharp answer *it owns
# none*, and every reader must withhold rather than render on it.
const KIT_UNITS_UNSTATED := -1

## **UNITS OF ONE ITEM THE BAND OWNS**, or `KIT_UNITS_UNSTATED` where it states none.
##
## > #### ⛔ THIS IS UNITS. `kit_coverage`'s `holding` IS PEOPLE, AND THEY ARE NOT INTERCHANGEABLE
## >
## > A unit arms `workers_per_unit` people — a per-item config number the wire does not carry — and a
## > unit needs its FULL crew or it is not used at all. So this may never stand in for
## > `workers_holding`, which is the sim's own answer for a STAFFED job and is what every
## > coverage readout on a worked row reads.
##
## **The one thing it may answer is a PRE-COMMIT question**, which the sim's people-counts cannot:
## `workers_on_quoted_job` is summed over the STAFFED rows that carry the item, so on a compose sheet
## where nobody is assigned yet both published counts are `0` and say nothing about the crew being
## composed. Counting UNITS against that composed crew is the only honest reading left, and it is
## exact for every item the game ships (`workers_per_unit` defaults to 1 and no shipped item
## overrides it).
##
## ⛔ **THE STOCK IS NOT ALL FREE, AND A PRE-COMMIT READING MUST NET IT.** Units already reaching the
## band's committed rows are `KIT_ITEM_WORKERS_HOLDING_KEY`, and a sheet quoting the whole store
## against its own crew tells a player a second trapping party is covered by the traps the first one
## is carrying. `KitRoster.shortfall_line` is where that subtraction lives; this accessor stays the
## raw ledger, which is what the netting is done FROM.
static func kit_units_owned(band: Dictionary, item_id: String) -> int:
    if item_id.is_empty():
        return KIT_UNITS_UNSTATED
    for row in band.get(KIT_ITEM_CONDITIONS_KEY, []):
        if String(row.get(KIT_ITEM_ID_KEY, "")) != item_id:
            continue
        if not (row as Dictionary).has(KIT_ITEM_COUNT_KEY):
            return KIT_UNITS_UNSTATED
        return maxi(int(row[KIT_ITEM_COUNT_KEY]), 0)
    return KIT_UNITS_UNSTATED

# **HOW MANY PEOPLE AN ITEM ACTUALLY REACHES** (issue #520) — the sim's own answer, resolved through
# the same `coverage` seam the take runs through. A unit ARMS A PERSON, so owning one is not arming
# the band: `count` is UNITS and this is PEOPLE, and the two part company the moment the band is
# short of an item (or holds the spawn's reserve above its head count).
#
# ⛔ **IT IS SUMMED OVER EVERY LABOR ROW WHOSE RESOLVED KIT CARRIES THE ITEM — not a job's default
# kit** (`snapshot.fbs` → `KitItemCondition.workersHolding`). The field kept its name when its
# meaning changed: it used to be quoted at `default_kits.<job>`, which on a band running anything
# else lied in BOTH directions at once — two staffed `trapping` rows published a `spears` shortfall
# over the whole hunt job's head count, gear no row was using, while `traps`, the thing the band was
# actually short of, read the *"nobody is staffed"* `0 of 0`. An item no row carries reads `0`, and
# that reading is correct and silent.
#
# **IT CANNOT BE COMPUTED HERE** and must never be inferred from `count` — `workers_per_unit` is a
# per-item config number the wire does not carry (a four-worker net is the first item that is not
# `1`, and a unit needs its FULL crew), and which rows are staffed on which kit is sim-side too.
const KIT_ITEM_WORKERS_HOLDING_KEY := "workers_holding"

# **ITS DENOMINATOR, AND THE PAIR IS ONE SENTENCE** — *"`workers_holding` of `workers_on_quoted_job`"*.
# The head count of the ROWS the item is quoted over — `Σ workers` across exactly the assignments
# whose resolved kit carries it — folded out of the same per-row coverages the numerator is, so the
# two can never describe two different sets of rows. It is what lets a BASKET, a CLUB or a WAYFINDING
# shortfall be stated at all: before it, `Σ hunt_crews.workers` was the only job head count on the
# wire and the other three jobs were silent.
#
# **A ZERO HERE IS "NOBODY IS STAFFED", NOT A SHORTFALL** — see `kit_coverage`, which is the one place
# this is read and the one place the guard lives.
const KIT_ITEM_ON_QUOTED_JOB_KEY := "workers_on_quoted_job"

# **THE HUNT PARTY'S OWN DIVISION** (`PopulationCohortState.huntCrews`) — one row per run of hunters
# holding identical gear, best-equipped FIRST, `workers` summing to the band's hunt head count.
#
# **A UNIFORM BAND PUBLISHES EXACTLY ONE ROW, never an empty list**, so no reader has to tell "no
# crews" from "one crew holding nothing" — and a band with nobody on the hunt job publishes one row
# at `workers 0`, which is the state every reader here has to treat as *nothing to say* rather than
# as a shortfall of zero out of zero.
#
# Each row's `hunter_attack` is that run's own FLAT tier — the gate's left-hand side for those
# workers, and the reason a band-level `hunter_attack` states only the reassuring half.
const HUNT_CREWS_KEY := "hunt_crews"
const HUNT_CREW_WORKERS_KEY := "workers"
const HUNT_CREW_ATTACK_KEY := "hunter_attack"
const HUNT_CREW_ITEM_IDS_KEY := "item_ids"

# **WHICH KIT THE COHORT'S HUNT ANSWERS ARE QUOTED AT** (`PopulationCohortState.kitId`) — the hunt
# JOB's default on a resident band, an in-flight party's own kit. It is what `hunt_crews` divides the
# party against, so a readout quoting the crews under a DIFFERENT kit describes a division that does
# not exist for that choice. Named here, distinct from `KitRoster.KIT_ID_KEY` (a ROSTER entry's own
# id), because the two are different questions that happen to share a spelling on the wire.
const BAND_QUOTED_KIT_ID_KEY := "kit_id"

# Below this many workers a crew (or a coverage) is treated as EMPTY rather than as a fraction of a
# person. The wire counts workers in fractions because a forecast does, so a band with nobody on the
# hunt publishes `workers 0` and a rounding artefact must not read as somebody standing there.
const HUNT_CREW_WORKER_EPSILON := 0.005
const KIT_DURABILITY_KEY_SPEARS := "spears"
const KIT_DURABILITY_KEY_SLED := "sled"
const KIT_DURABILITY_KEY_BASKETS := "baskets"
const KIT_DURABILITY_KEY_TRAPS := "traps"
const KIT_LABEL_TRAPS := "Traps"

# The three items the expanded roster added, and **they have breakdown rows of their own now**. They
# were label-only for exactly one reason — the popover pairs each item with the resolved tier it
# sets, and the cohort published `hunterAttack` / `huntCarry…` / `forageCarry…` and nothing for a
# scout's vantage or a warrior — so a row could only have quoted a number the sim never sent. The
# wire carries them now (see `KIT_TIER_KEY_SCOUT_VANTAGE` and `KIT_TIER_KEY_WARRIOR_ATTACK`), so the
# player can finally see a scout kit and the clubs dying instead of only its consequences.
# A pen keeper was the third of that set and is not one any more: a pen is collected on
# `KIT_TIER_KEY_HUNT_CARRY`, which the popover already states (issue #543).
## **THE ANIMAL WEB'S ITEM IS THE `crook`** (`docs/plan_standing_upkeep.md` §4.9 item 12) — a long
## bone staff with the halters a keeper works a beast with. It was `hurdles`, and before that
## `husbandry_gear`; **hurdles are a crafted MATERIAL now** and no item of that id is on the roster at
## all. The test the reclassification turned on is whether the thing comes home with you: a crook goes
## to the next herd, so it is kit, while a fence panel stays in the ground and is spent into the
## improvement. An id keyed here that the roster no longer ships is not a missing row — `kit_is_equipped`
## answers false for it, so the ledger drew `— bare hands` in WARN over an item every band carries.
const KIT_LABEL_CROOK := "Crook"
const KIT_LABEL_WAYFINDING := "Wayfinding"
const KIT_LABEL_CLUBS := "Clubs"
const KIT_DURABILITY_KEY_CROOK := "crook"
const KIT_DURABILITY_KEY_WAYFINDING := "wayfinding"
const KIT_DURABILITY_KEY_CLUBS := "clubs"

## **WHAT THE CROOK IS FOR, IN WORDS** — `KIT_ROLE_TRAPS`' precedent, and for its reason: a row pairs
## an item with the resolved tier it sets, and the crook's ONE effect is `build_work`, which has no
## flat per-band field to quote (it rides the `kit_tiers` row of whichever kit is selected). So the
## row states the job and lets `KIT_ROLE_BUILD_WORK_SUFFIX` add the figure when this band's own gear
## is live enough to earn one.
const KIT_ROLE_CROOK := "keeping and raising animals"

## **THE PLANT WEB'S BUILD TOOL** — a bone blade hafted with fibre, and the second item in the game to
## declare `build_work`. It carries the `tillage` kit and nothing else, so a band that wants both
## webs' tools holds both items.
##
const KIT_LABEL_HOES := "Hoes"
const KIT_DURABILITY_KEY_HOES := "hoes"

## **THE ROUTE BRANCH'S TWO BUILD TOOLS**, keyed here for the reason the table exists: wherever a
## band's items are listed they are named, and both of these are POOL tools — `earthmoving` serves
## `route:dirt_road`, `stone_dressing` serves `route:paved_road` and `extraction:quarry`, which is the
## shared stock the whole TOE settlement exists to ration.
##
## ⛔ **WITHOUT A ROW HERE THE FALLBACK PUTS A WIRE ID ON SCREEN.** `kit_item_label` answers the id
## itself for an item it has no name for, which reads as a leaked database key (`stone_dressing`).
##
## ⛔ **NEITHER IS ONE TOOL, AND THE CONFIG SAYS SO IN ITS OWN WORDS.**
## `equipment.json._comment_road_tools`: *"`earthmoving` is the PICK AND SPADE a GRADE is cut with …
## `stone_dressing` is the maul, wedges and dressing hammer that dress and set stone."* So a label
## naming ONE of the three narrows the item, and the phrasing taken is the one
## `.claude/rules/core_sim/routes.md` already uses for exactly these two ids — *"`roadbuilding`
## (earthmoving tools) … `paving` (stone-dressing tools)"*.
##
const KIT_LABEL_EARTHMOVING := "Earthmoving tools"
const KIT_LABEL_STONE_DRESSING := "Stone-dressing tools"

# What a trap line is FOR, on the disclosure row. It sets no tier the cohort publishes — reach and
# stand-off are properties of the kit, not of the band — so unlike the other three this row states
# its role in words rather than quoting a resolved number.
const KIT_ROLE_TRAPS := "reach on small game, no risk to the trapper"

# Item id → the label the two kit surfaces print. **An id with no entry falls back to the id itself**
# rather than being skipped: the item table is server config, so a client build can legitimately be
# older than the roster it is handed, and showing `bows 62` is honest where showing nothing would
# hide a whole item the band is carrying.
const KIT_ITEM_LABELS := {
    "spears": KIT_LABEL_SPEARS,
    "sled": KIT_LABEL_SLED,
    "baskets": KIT_LABEL_BASKETS,
    "traps": KIT_LABEL_TRAPS,
    KIT_DURABILITY_KEY_CROOK: KIT_LABEL_CROOK,
    KIT_DURABILITY_KEY_HOES: KIT_LABEL_HOES,
    "wayfinding": KIT_LABEL_WAYFINDING,
    "clubs": KIT_LABEL_CLUBS,
    "earthmoving": KIT_LABEL_EARTHMOVING,
    "stone_dressing": KIT_LABEL_STONE_DRESSING,
}

## The display label for an item id — the id itself when this build has no name for it.
static func kit_item_label(item_id: String) -> String:
    return String(KIT_ITEM_LABELS.get(item_id, item_id))

## ⛔ **RETIRED — `kit_item_word`, `KIT_ITEM_COUNTED_NAMES` and `kit_item_count_word`** (issue #716).
## They inflected an item label against a count for the pool card's `N of M <item>` tool line, their
## one reader. That line is gone — a tool count under a worker stepper read as a head count, and a list
## of tool names cannot scale with the roster — so the pool card names no item and counts none.

# The RESOLVED tiers each kit sets. **`hunt_carry_per_worker_biomass` and
# `forage_carry_per_worker_biomass` ARE NOT TWO READINGS OF ONE NUMBER** — a band can be out of
# baskets with its sled untouched — so each is named beside its own kit and neither is ever read for
# the other's row.
const KIT_TIER_KEY_ATTACK := "hunter_attack"
const KIT_TIER_KEY_HUNT_CARRY := "hunt_carry_per_worker_biomass"
const KIT_TIER_KEY_FORAGE_CARRY := "forage_carry_per_worker_biomass"

# The two the expanded roster added, resolved off this band's own wear exactly like the three
# above. **EACH IS QUOTED AT A DIFFERENT KIT, AND THE COHORT'S `kit_id` ANSWERS FOR ONLY ONE OF
# THEM** (`snapshot.fbs`, `PopulationCohortState.kitId`): on a resident band `kit_id` names the HUNT
# job's default, so it answers for `hunter_attack` and `hunt_carry…` (a pen is worked from a Hunt row
# and is collected on that same haul) — while the vantage and the warrior's attack resolve through
# the SCOUT and WARRIOR defaults, the same asymmetry `forage_carry…` already has with the FORAGE
# default. Nothing in this readout may look one of them up against `kit_id`: the sim has already
# resolved every tier here, so a row states the number the band GETS and never re-derives it from a
# kit id.
#
# ⛔ A `KIT_TIER_KEY_PEN_CARRY := "pen_carry_per_worker_biomass"` led this group and is GONE
# (issue #543): `EquipmentStat::PenCarry` and all three of its wire fields were deleted, because what
# a worker can carry is a fact about the people and their gear and never about the ground they stand
# on. It was *"the three the expanded roster added"* while it lived.
const KIT_TIER_KEY_SCOUT_VANTAGE := "scout_vantage_range"
const KIT_TIER_KEY_WARRIOR_ATTACK := "warrior_attack"

# **A KIT IS EQUIPPED WHILE ITS CONDITION IS ABOVE ZERO** — the schema's own rule, and the only test
# there is: at 0 the role steps down to its unequipped tier and STAYS there, because nothing
# replenishes kit yet. Not a threshold of the client's choosing.
const KIT_DRY := 0.0

# What a dry kit reads as on the row. A WORD, not a `0`, because the number is not the point: the
# point is which SIDE OF THE CLIFF the role is on.
const KIT_DRY_FACE := "dry"

# The condition's own rounding — it is a 0-100 scale, so a whole number is its full resolution.
const KIT_CONDITION_DECIMALS := 0

# The carry tiers are biomass per worker per turn; one decimal, because the bare-handed forage
# tier is `1.6` and an integer would print it as `2` beside an equipped `8`.
const KIT_CARRY_DECIMALS := 1

# **THE VANTAGE IS A DISTANCE, NOT A RATE, AND IT MUST NOT INHERIT `KIT_CARRY_DECIMALS`.** The wire
# carries it as a float because the effects axis is continuous and a designer must be able to tune it
# so, but the sim ROUNDS it to whole tiles when a posted vantage actually reveals — so a `1.5` that
# reveals at 2 is stated as 2 here rather than as a fractional tile the map cannot draw.
const KIT_VANTAGE_DECIMALS := 0

# The role each kit sets, as the breakdown's own phrasing. The tier is stated FLAT — never scaled by
# the remaining condition — because durability and performance are orthogonal axes: a kit at 3
# performs exactly as one at 97, and then stops.
#
# **THE TWO ATTACK ROWS SAY WHICH FIGHT THEY ARE FOR.** Spears and clubs set the same `attack` stat
# off different items, and a band really does hold two different numbers for it — 20 on the hunt and
# 6 defending the camp — so a bare `attack 6` beside a bare `attack 20` would read as one of them
# being wrong rather than as two answers to two questions.
## **THE JOINER BETWEEN TWO CLAUSES ON ONE ROW**, typed once. Two items on this ledger state more
## than one thing — the crook's job and its build rate — and a second spelling of the separator is
## how one row comes to punctuate differently from the other. It read *"the sled's two carries, the
## crook's job and its build rate"* while the sled stated a pen collection rate beside its haul.
const KIT_ROLE_CLAUSE_SEPARATOR := " · "
const KIT_ROLE_ATTACK_FORMAT := "attack %s"
const KIT_ROLE_HUNT_CARRY_FORMAT := "hunt carry %s per hunter"
const KIT_ROLE_FORAGE_CARRY_FORMAT := "gathering %s per forager"
## ⛔ **THE SLED'S ROW STATES ONE CARRY, NOT TWO** (issue #543). A
## `KIT_ROLE_PEN_CARRY_SUFFIX := " · pen collection %s per keeper"` hung off the hunt-carry clause,
## on the argument that *"`equipment.json` puts BOTH sides of `pen_carry` on the sled … so this is a
## SECOND CLAUSE on one row rather than a row of its own: two tiers, one item."* Two tiers on one item
## is exactly what made the axis redundant: with `EquipmentStat::PenCarry` deleted a pen is collected
## on `KIT_ROLE_HUNT_CARRY_FORMAT`'s own number, so the suffix was printing the SAME figure a second
## time under a second name. One item, one clause.
# **THE HANDLING GEAR DOES TWO JOBS, AND ITS ROW HAS TO SAY BOTH** (issue #515). Hurdles, halters and
# a butchering stone bound a slaughter at a pen *and* speed the `Tame` and `Corral` builds — so a row
# quoting only the pen rate describes the gear's payoff at the top of the ladder and says nothing
# about the climb that produces it, which is the whole complaint the build axis was added to answer.
#
# **APPENDED ONLY ABOVE NEUTRAL, and its absence is a real reading.** A contribution of `0` means the
# gear is doing nothing to a build — because it is spent, or because this band's hunt job is on a kit
# that does not carry it — and `0 work` is a clause that costs a line's width to say *no*. The row's
# own condition and its stepped-down pen rate already carry that news.
#
# **IT READS IN WORK UNITS PER TURN, NOT AS A MULTIPLIER AND NOT AS A DISCOUNT**
# (`docs/plan_standing_upkeep.md` §4.8). It said `work off a tame or a pen` while the gear was
# subtracted from the job; a kit raises what an equipped worker DELIVERS each turn, so the clause
# states a rate and the job's size never moves. `×1.5` was the reading before that, and this is the
# same fact in the units the meter is quoted in — which is what lets it sit beside a work cost.
# A kit whose gear is spent adds nothing and the clause disappears, exactly as the neutral
# multiplier's did.
const KIT_ROLE_BUILD_WORK_SUFFIX := KIT_ROLE_CLAUSE_SEPARATOR \
        + "+%s work a turn per keeper on a tame or a pen"
# The contribution reads to one place: the shipped 0.5 is a playtest dial and a second decimal would
# imply a precision the number does not have.
const KIT_BUILD_WORK_DECIMALS := 1
# **The value that means "this gear changes no build"** — the schema's own default and what every kit
# carrying no build tool resolves to, which is every kit but `hurdling` (the crook) and `tillage` (the
# hoes). Named so the suffix's suppression reads as a stated rule rather than a comparison against a
# bare literal.
const KIT_BUILD_WORK_NEUTRAL := 0.0
# Written as `2-tile sight`, not `sight 2 tiles`, because the tier is a small whole number and the
# unit would otherwise have to be pluralized: a bare-handed scout sees `1`, and `sight 1 tiles` is
# the row every value-plus-unit phrasing prints at the bottom of this axis.
const KIT_ROLE_SCOUT_VANTAGE_FORMAT := "%s-tile sight per vantage"
const KIT_ROLE_WARRIOR_ATTACK_FORMAT := "attack %s defending the camp"

# The bare-handed tag on a dry kit's breakdown row — the state worth saying plainly, since there is no
# replenishment path and the role stays there.
const KIT_BARE_HANDS_SUFFIX := " — bare hands"

# **THE SHORTFALL, IN THE POPOVER** (issue #520). A band with ten spears among seventeen hunters used
# to render byte-identically to a fully armed one — the condition says how much life is left, and
# nothing said how many people the item ever reached. `only` is doing real work here: `4 of 17` alone
# reads as a fact, and the shortfall is the point.
#
# **THE ROW'S OWN BARE-FRACTION FORM IS RETIRED WITH THE `Gear` ROW**
# (`docs/plan_standing_upkeep.md` §4.9 item 12). It was `KIT_COVERAGE_ROW_FORMAT`, a height-capped
# summary's `Spears (10/17)`, and the row that printed it is gone from the band drawer and the faction
# page alike — the popover below is where a coverage reading lives now, and it is the only one. The
# leaves beside it are NOT orphaned with it: `kit_condition_face`, `KIT_DRY_FACE`,
# `KIT_CONDITION_DECIMALS` and `kit_coverage` are each read by live surfaces still.
#
# **THE NOUN IS `workers`, NOT `hunters`, and that is the four-job wording.** Every job's coverage
# comes through one path, so a basket's clause is this same string — and it cannot name the job,
# because the reading does not carry one: `workersOnQuotedJob` is a head count and the job behind it
# is resolved sim-side. `workers` is the one noun true of a gatherer, a keeper, a scout and a warrior.
# **SPELLED STRUCTURALLY, the `RECOVERY_GUIDANCE_PREFIX` idiom** — the two clauses below share a tail and
# a harness needs a needle that finds EITHER, so the tail is written once and both formats are built
# from it. Two literals would let a reworded clause slip past an assertion still matching the other.
const KIT_COVERAGE_SHORT_NEEDLE := "workers carry one"
const KIT_COVERAGE_BREAKDOWN_FORMAT := " · only %d of %d " + KIT_COVERAGE_SHORT_NEEDLE

# **NOBODY AT ALL, ON A STAFFED JOB** — the sharpest reading the pair produces, and it takes its own
# sentence because `only 0 of 4` is the arithmetic where *"none of your 4"* is the fact. It is
# reachable with the item LIVE, not just dry: an item needing a full crew (`workers_per_unit > 1`)
# equips nobody until the job is staffed to it, so a band can own a good net and hold it with no one.
const KIT_COVERAGE_BREAKDOWN_NONE_FORMAT := " · none of your %d " + KIT_COVERAGE_SHORT_NEEDLE

# One `    ▲ Spears 87 — attack 20`-style breakdown row, and the sentence beneath the whole set.
const KIT_BREAKDOWN_ROW_FORMAT := "%s%s %s %s — %s"

# **THE CLIFF, IN ONE SENTENCE.** Without it a player reads the conditions as a performance gradient
# and paces their hunting against a number that does not move anything — which is the exact
# misreading the flat-until-expiry model invites.
const KIT_BREAKDOWN_CLIFF_NOTE := "Full strength until worn out"

const BREAKDOWN_CARET_OPEN := "▾"
const BREAKDOWN_CARET_CLOSED := "▸"

# ---- Larder-runway vocabulary. The UNIT is spelled in exactly one place (`food_turns_text`) and the
# Food/Provisions/Carried threshold tint recognizes its row by looking for that same word — never a
# bare literal, which is how the guard silently went dead once when the unit changed from days.
const FOOD_UNLIMITED_GLYPH := "∞"
const FOOD_RUNWAY_UNIT := "turn"
## A runway under one meal — the band goes hungry on the coming turn. Carries the unit word, so the
## runway tint (which keys on `FOOD_RUNWAY_UNIT`) still recognises the row.
const FOOD_RUNWAY_UNDER_ONE_FORMAT := "<1 %s"

## **THE SAME GLYPH ON A BUILD ESTIMATE, AND ITS MEANING IS INVERTED.** On the Food line `∞` is good
## news — the larder never empties; on a build it is the worst news the sheet can carry — this crew
## never finishes, because it banks no more per turn than the meter is rotting by.
## So it takes a WARNING treatment rather than the neutral ink the runway gets: the one readout that
## should stop the player must not read as reassurance. The glyph is shared deliberately — a player
## who has learned it on the food line reads it here without being taught twice — and the ink is what
## says which way it points.
##
## **BOTH never-finishing sentinels draw it, and the INK is what separates THEM too**: amber for
## `SourceForecast.BUILD_TURNS_HOLDS` (the meter stands still) and red for `BUILD_TURNS_ROTS` (it is
## going backwards). One glyph, three meanings, three colours — see `rung_value_hex`.
const BUILD_TURNS_NEVER_GLYPH := FOOD_UNLIMITED_GLYPH

# ---- Predators Phase 0 — the four RAW combat components (strength ≠ danger). Keys ≤ 16 chars so
# `_split_kv` aligns them as table rows. Attack/Defense are open-ended (bar relative to the roster
# max); Fights back / Aggressive are native 0..1 (bar + %).
const DANGER_ATTACK_ROW := "Attack"
const DANGER_DEFENSE_ROW := "Defense"
const DANGER_FEROCITY_ROW := "Fights back"
const DANGER_AGGRESSION_ROW := "Aggressive"
const DANGER_BAR_CELLS := 5
## The compact derived line the player reasons about: hunt cost vs unprovoked menace.
const DANGER_DERIVED_ROW := "Danger"
const DANGER_DERIVED_FORMAT := "Hunt %s · Threat %s"
## **THE THREE ROWS `Danger` IS MADE OF SIT UNDER IT; `Defense` DOES NOT.** `Hunt` is
## `attack × ferocity` and `Threat` is `attack × aggression` — three of the four components, and
## Defense appears in neither. It answers a different question (how hard the herd is to kill, and on
## the predator side whether something else eats it), so indenting it under Danger would assert a
## contribution it does not make. It rises to sit with Size / Herd / Range, the other facts about what
## this herd IS, where it also stops reading as Attack's natural pair — which is what made it look
## like a fourth input in the first place.
##
## **THE INDENT MUST NOT BEGIN WITH `MORALE_BREAKDOWN_INDENT`.** `detail_bbcode` routes any line
## starting with that 4-space prefix to the FULL-WIDTH sub-line branch, and these rows have to stay
## KV table rows or their bars stop sharing a column — which is the whole point of a bar. Three spaces
## indents inside the key cell and still falls through to `_split_kv`. Guarded in `ui_preview`.
const DANGER_COMPONENT_INDENT := "   "

# ---- Keeper staffing. RETIRED — **the `Keepers:` row is gone** (issue #545): it stated a standing
# demand every turn on a herd where nothing was wrong, read as noise beside the `Keeping:` row saying
# the same number again, and what a player needed from it — the head count — only matters when the
# pool is SHORT, which `HERDERS_SHED_FORMAT` below states and the rung row's own ⚠ marks. `KEEPERS_ROW`,
# `HERDERS_STAFFED_FORMAT`, `HERDERS_UNDER_FORMAT` and `herders_label` / `herders_value_hex` went with
# it. `FULLY_HERDED` is the `herded_fraction` wire default (1.0 = fully staffed, also
# unmanaged/vanished herds) — treated as "no problem". The `under-herded` word survives on the shed
# sentence: it names the HERD's state (the sim's own), not a crew.
const FULLY_HERDED := 1.0

# ---- RETIRED — the per-rung BUILD VERBS (issue #545). `Building` / `Sowing` / `Domesticating` /
# `Preparing` each headlined a card row stating that rung's meter in work units; the row leads with
# the TURN COUNT now (`HudSelectionVocab.RUNG_TURNS_FORMAT`), which is what a glance wants off a build
# and which no verb can say. The compose sheet keeps its own participles
# (`HudComposeVocab.IMPROVEMENT_RUNNING_LABELS`) because a sheet is composing that verb, not reporting
# it. Each rung's "the meter is full" mark stays its own const (progress arrives as 0..1 per rung),
# and the badge word a BUILT rung wears lives beside its `*_built_label`.
const CORRAL_PROGRESS_COMPLETE := 1.0
const HUSBANDRY_PROGRESS_COMPLETE := 1.0
const CULTIVATION_PROGRESS_COMPLETE := 1.0
const FIELD_PROGRESS_COMPLETE := 1.0
const FIELD_BADGE_LABEL := "Farm"

# ---- RETIRED — **`PEN_STARVING_LABEL`** (`⚠ Starving — %d%% fed`), the Corral row's starving face.
# It welded two unrelated percentages into one row: a built rung row renders `<label> <meter %>`, so a
# starving pen read `Corral: ⚠ Starving — 47% fed 100%` — how FED the herd is beside how BUILT the pen
# is, with no separator between them. The Corral row means the rung again (`🐄 Corralled 100%`), and
# the whole feed story — including the hazard mark and the tint — is the `Fed:` row below.

# ---- The penned herd's own rows: the fenced footprint, and the `Fed:` row that carries the WHOLE
# feed story. Every reader is `herd_summary_lines` below, so the whole block lives here.
const PEN_FOOTPRINT_ROW := "Pen"
const PEN_FOOTPRINT_FORMAT := "radius %d · %d tiles"

# **A PEN FENCED PAST A THRESHOLD IS A DIFFERENT KIND OF PEN, and the catalog names the tiers** (the
# pen rung's `size_tiers`: the id, its label, the rings it takes, what it does for the keepers). A herd
# standing in one reads its row by the tier's own label and states the bonus; a pen short of the first
# tier states how many more rings would reach it. Both lines are DATA -- no tier is named here.
const PEN_TIER_BONUS_FORMAT := "each keeper minds %s× the head"
const PEN_TIER_RINGS_FORMAT := "%d more %s — %s× the head"
const PEN_TIER_RING_ONE := "ring"
const PEN_TIER_RING_MANY := "rings"
const PEN_TIER_BONUS_DECIMALS := 2

## The pen's size-tier rows: the held tier's bonus, else the next tier's rings-to-go. `[]` for a pen
## whose catalog states no tiers. Pure over the herd dict (the quotes carry the catalog's tiers).
static func pen_tier_lines(herd_data: Dictionary, prefix: String) -> Array[String]:
    var out: Array[String] = []
    if not RungQuotes.is_enclosed(herd_data, prefix):
        return out
    var current := RungQuotes.current_size_tier(herd_data, prefix)
    if not current.is_empty():
        out.append("%s: %s" % [String(current.get("label", "")), PEN_TIER_BONUS_FORMAT
            % format_trimmed(float(current.get("keeper_ratio_gain", 1.0)), PEN_TIER_BONUS_DECIMALS)])
        return out
    var upcoming := RungQuotes.next_size_tier(herd_data, prefix)
    if upcoming.is_empty():
        return out
    var to_go := int(upcoming.get("min_rings", 0)) - int(herd_data.get("pen_radius", 0))
    if to_go <= 0:
        return out
    out.append("%s: %s" % [String(upcoming.get("label", "")), PEN_TIER_RINGS_FORMAT % [
        to_go, PEN_TIER_RING_ONE if to_go == 1 else PEN_TIER_RING_MANY,
        format_trimmed(float(upcoming.get("keeper_ratio_gain", 1.0)), PEN_TIER_BONUS_DECIMALS)]])
    return out

# **THE ROW IS NAMED FOR WHAT IT MEASURES, NOT FOR ONE OF ITS TERMS.** It read `Fed by pasture` and
# then listed hay, naming one feed source in the label and the other in the value. `Fed:` leads with
# `pen_fed_fraction` — how much of its demand the pen actually got — and the terms beneath it say
# where that came from:
#
#     Fed:  100% — all pasture
#     Fed:  100% — 88% pasture · 12% fodder
#     Fed:  ⚠ 47% — 40% pasture · 7% fodder · needs 11.3 more/turn
#     Fed:  ⚠ 40% — 40% pasture · no fodder · needs 12.0 /turn
#
# **THE WORD IS `fodder`, NEVER `hay`.** Fodder is the category (food for livestock, dried hay or
# straw among it) and hay is one instance of it; the band's own store row already says `Fodder`, and
# the sim's fields and units are fodder throughout. One word for one thing.
const PEN_FEED_ROW := "Fed"
const PEN_FEED_VALUE_FORMAT := "%s%d%% — %s%s"

# The hazard mark LEADS the value on a starving pen (`PenStatus.is_starving`, the one test the map
# badge and the turn orb also ask), which is both the mark the player sees and — via
# `pen_feed_value_hex` — what puts the row in DANGER ink. That tint is the one the Corral row's
# retired `contains("starving")` special case used to carry.
const PEN_FEED_HAZARD_PREFIX := "%s " % HudSelectionVocab.RUNG_HAZARD_GLYPH

# **THE TWO SHARES ARE ONE SUBTRACTION, NEVER A DIVISION.** `pen_pasture_fraction` is the share the
# fenced footprint grazed and `pen_fed_fraction` is the share that arrived in total, so the fodder
# share is the DIFFERENCE of two published ratios over the same denominator. The gross demand those
# ratios are shares OF is **not on the wire** — `fodder_draw` is an absolute in fodder units — so
# dividing the draw by a ratio to synthesize a total, or to price the fodder share, is the one thing
# this row must not do. The subtraction is taken on the ROUNDED percentages so the two terms visibly
# add up to the headline, and clamped at zero because `pen_fed_fraction` is clamped at 1.0 and the
# pair can round-cross.
const PEN_FEED_PASTURE_SEGMENT := "%d%% pasture"
const PEN_FEED_FODDER_SEGMENT := " · %d%% fodder"

# **NOTHING CARRIED IN IS A DIFFERENT FACT FROM A LITTLE CARRIED IN**, so a pen whose draw is under
# `SourceForecast.FODDER_FLOW_MIN` says `no fodder` in the share's place rather than `0% fodder`: the
# keeper brought none — because the band has none — which is a
# different problem from a ration that fell short.
const PEN_FEED_NO_FODDER_SEGMENT := " · no fodder"

# The share the land covers outright: no second term and, by construction, no shortfall. A pen whose
# own fenced footprint feeds it is the one state where the split has nothing to split.
const PEN_FEED_ALL_PASTURE_SEGMENT := "all pasture"

# The pasture share at which the footprint covers the whole feed. `PenStatus.FED_EPSILON` is the slack
# either side of it — the same rounding slack the fed fraction takes, for the same reason: a share
# that lands at 0.998 is a covered pen, not a 99.8% one.
const PEN_PASTURE_COVERS_ALL := 1.0

# **HOW MUCH MORE FODDER A TURN WOULD FIX IT** — `pen_fodder_shortfall`, the sim's own
# `max(0, hay gap − fodderDraw)`, where the gap is what the pen's fenced footprint leaves uncovered.
# It is struck on the same pass as both its terms, so it can never describe a different turn from
# them, and it is the ONLY term of that subtraction on the wire: the gap has no per-pen field, so
# there is no second figure here to difference or to cross-check against.
# It appears ONLY above `SourceForecast.FODDER_FLOW_MIN`:
# a fed pen owes nothing and must not read `needs 0.0`, the false precision that floor exists to stop.
#
# **`more` IS ONLY TRUE WHEN SOMETHING ARRIVED.** A pen drawing nothing is not short of MORE fodder,
# it is short of fodder, so the `no fodder` state takes the plain form. The "/turn" is spelled tight
# in the compact spelling `SourceForecast.POLICY_CAP_FODDER_FORMAT` uses, not `YIELD_PER_TURN_SUFFIX`'s
# spaced standalone form.
const PEN_FEED_SHORTFALL_SEGMENT := " · short %s feed/turn"

## **THE REMEDIES, AS THE SIM SUPPORTS THEM — and only those.** A pen is fed by its fenced footprint's
## grass and the keeper band's FODDER store (`graze.md` → "The pasture offset", "FODDER is a STOCK"): a
## fodder Field the band sows credits that store, and a pen or a tamed herd draws on it.
## A wider fence grazes more land (`pen_pasture_fraction` is the footprint's intake over the herd's
## demand, and `hex_range_tiles(corralled_at, pen_radius)` grows with each ring), so a ring raises the
## pasture share wherever the new ground carries grass. Shared by the tile card's `Fed` row and the Work
## row's hover so the two cannot word one fix differently.
const PEN_FEED_FIX_LINE := "Fix: fodder field · extend pen"
const PEN_FEED_ROW_HOVER_SHORT_FORMAT := "Short %s feed/turn"
const PEN_FEED_ROW_HOVER_FED_FORMAT := "Only %d%% fed"
## The Work row's two hover lines for the same state: the hazard and the fix, the fix indented under it.
const PEN_UNDERFED_HOVER_SHORT_FORMAT := "⚠ Underfed: short %s feed/turn"
const PEN_UNDERFED_HOVER_FED_FORMAT := "⚠ Underfed: only %d%% fed"
const PEN_UNDERFED_FIX_INDENT := "   "

## The Work row's one-line note for the same state. The shortfall is the sim's `pen_fodder_shortfall`
## (the gap the footprint leaves, less the fodder drawn); with none published the fed share says it.
const PEN_UNDERFED_NOTE_SHORT_FORMAT := "Underfed — short %s feed/turn"
const PEN_UNDERFED_NOTE_FED_FORMAT := "Underfed — only %d%% fed"

## The tile card's `Fed` row hover: what is missing, then the fix. Only called for a starving pen.
static func pen_fed_row_hover(herd_data: Dictionary) -> String:
    var shortfall := float(herd_data.get("pen_fodder_shortfall", 0.0))
    var first := PEN_FEED_ROW_HOVER_SHORT_FORMAT % SourceForecast.format_fodder(shortfall) \
        if shortfall >= SourceForecast.FODDER_FLOW_MIN \
        else PEN_FEED_ROW_HOVER_FED_FORMAT % int(round(
            PenStatus.fed_fraction(herd_data) * HudConst.PROGRESS_PERCENT_SCALE))
    return first + SourceForecast.TOOLTIP_LINE_SEPARATOR + PEN_FEED_FIX_LINE

## The Work row's hover lines for an underfed pen (`⚠ Underfed: …` and its indented Fix line).
static func pen_underfed_hover(herd_data: Dictionary) -> String:
    var shortfall := float(herd_data.get("pen_fodder_shortfall", 0.0))
    var first := PEN_UNDERFED_HOVER_SHORT_FORMAT % SourceForecast.format_fodder(shortfall) \
        if shortfall >= SourceForecast.FODDER_FLOW_MIN \
        else PEN_UNDERFED_HOVER_FED_FORMAT % int(round(
            PenStatus.fed_fraction(herd_data) * HudConst.PROGRESS_PERCENT_SCALE))
    return first + SourceForecast.TOOLTIP_LINE_SEPARATOR + PEN_UNDERFED_FIX_INDENT + PEN_FEED_FIX_LINE

static func pen_underfed_note(herd_data: Dictionary) -> String:
    var shortfall := float(herd_data.get("pen_fodder_shortfall", 0.0))
    if shortfall >= SourceForecast.FODDER_FLOW_MIN:
        return PEN_UNDERFED_NOTE_SHORT_FORMAT % SourceForecast.format_fodder(shortfall)
    return PEN_UNDERFED_NOTE_FED_FORMAT % int(round(
        PenStatus.fed_fraction(herd_data) * HudConst.PROGRESS_PERCENT_SCALE))

# ---- Husbandry-ceiling stand-ins. Rendered in place of the whole husbandry section on a wild-ceiling
# herd, and where the corral affordance would sit on a pastoral one — so the missing controls read as
# intentional, not a bug. Colon-free, so `detail_bbcode` renders them as dim informational sentences
# (the `kv.is_empty()` path).
const HUSBANDRY_WILD_HINT := "Wild game — hunt only"
# A predator is a hunter, not quarry — "game" is a category error for a wolf pack. "hunt only" stays
# correct (you CAN hunt/eradicate a predator); only the "game" noun is wrong. Branched on
# `is_predator` (`prey_sense_radius > 0`) in `herd_summary_lines`.
const HUSBANDRY_WILD_PREDATOR_HINT := "Wild predator — hunt only"
const HUSBANDRY_PASTORAL_HINT := "Herdable, not pennable"

# ---- The under-herded CONSEQUENCE line (fauna neglect-escape arc). Neglect no longer decays a
# managed herd's tameness — an under-herded herd SHEDS whole animals over its labor capacity into a
# nearby wild herd (the animals drift off, tameness leaves with them). So the drawer states the shed,
# its live cost, and the one lever that stops it — never the retired "tameness slipping" story.
#
# **THE LEVER IS THE BAND'S HUSBANDRY ROLE, AND IT IS NAMED AS SUCH** (`docs/plan_standing_upkeep.md`
# §2.5). It read *"Staff all N herders"* while one crew both hunted a herd and held it, then *"Staff
# N KEEPERS"* while the keeping was a stepper on this herd's compose sheet. **Maintenance has since
# left the tile**: a managed herd is held out of the band's `husbandry` pool, so the sentence names
# the role card that moves it and quotes what THIS herd is worth in hands (`upkeepWorkersNeeded`,
# which equals `herdersNeeded` on a held rung — the two differ only while the rung is still being
# BUILT, where the row above states in words that the build's crew holds it). A remedy that named a
# control the player cannot find is the failure this wording exists to avoid.
#
# **IT LEADS WITH THE HAZARD MARK NOW** (issue #545), which is what routes it through
# `detail_bbcode`'s full-width WARN branch. It rendered in the muted INK_DIM a descriptive sentence
# gets, because that branch tested one known sentence by equality — so the one line in the client that
# says animals are drifting off was quieter than the rows around it.
const HERDERS_SHED_FORMAT := "%s Under-herded — animals are drifting off. This herd wants %%d hands on its own crew." % HudSelectionVocab.RUNG_HAZARD_GLYPH

# ---- THE STANDING-STOCK ROW, AND ITS KEY NAMES ITS UNIT. `Herd: 6 / 11` counts ANIMALS — the unit
# the hunt sheet already delivers in — so the card and the sheet finally read in one currency. It
# falls back to `Biomass: 821 / 1442` for a species the wire published no `body_mass` for, and the
# label switches WITH the unit rather than staying put: `Herd 821` invites reading 821 as a head
# count, which is wrong by the body mass. The two keys are the honest labels for the two readings.
const HERD_STOCK_ROW := "Herd"
const HERD_STOCK_BIOMASS_ROW := "Biomass"
# ---- Herd drawer grazing range (Grazing Phase 2b-iii): the ground the herd grazes — a SEPARATE fact
# from the stock/cap pair the `Herd` row carries. Key ≤ `DETAIL_KEY_MAX_LENGTH` so it aligns as a
# table row beside it.
const HERD_RANGE_ROW := "Range"
# ---- Herd drawer size class: the `<size> game` class the roster row used to carry as its meta. The
# row's meta slot now states the herd's STAFFING, so the size class moved to the drawer.
const HERD_SIZE_ROW := "Size"
const HERD_SIZE_CLASS_FORMAT := "%s game"
# A predator's size class reads "Big predator", not "Big game" — a carnivore is a hunter, not quarry.
# Branched on `is_predator` (`prey_sense_radius > 0`) in `herd_summary_lines`.
const HERD_SIZE_CLASS_PREDATOR_FORMAT := "%s predator"

# ---- Overgrazing: a TRIVIAL honest comparison of two sim-provided numbers (the ecology model is the
# sim's). The epsilon keeps a herd sitting exactly at K from flickering the warning; the warning SENTENCE
# is emitted by the producer below and matched verbatim by `detail_bbcode`'s WARN branch.
const OVERGRAZE_EPSILON := 0.05
const OVERGRAZING_WARNING := "%s Overgrazing — range can't sustain this herd" \
    % HudSelectionVocab.RUNG_HAZARD_GLYPH

# ---- Recovery guidance — a dim line naming the real levers (NOT harvest) when morale is concerning.
# The GLYPH is how `detail_bbcode` recognizes the line; the TEXT is what the morale-breakdown producer
# emits. They are one invariant ("the text begins with the glyph"), so it is spelled structurally here
# rather than as two literals that could drift.
const RECOVERY_GUIDANCE_GLYPH := "↑"
const RECOVERY_GUIDANCE_PREFIX := RECOVERY_GUIDANCE_GLYPH + " Recover: "
const RECOVERY_GUIDANCE_TAIL := "Scout · Hunt"
const RECOVERY_GUIDANCE_MOVE := "move to Hospitable ground"
const RECOVERY_GUIDANCE_SPLIT := "split the band"
const RECOVERY_GUIDANCE_ANCESTORS := "return to your sacred ground"
const RECOVERY_GUIDANCE_ORDERS := "meet the band's orders: feed the band first"

## The recovery line for the band's DOMINANT cause (`morale_cause`): the lever that REMOVES that cause,
## and only it — a band crowded past its cohesion ceiling is told to split, never to move, and a band
## already on Hospitable ground is never told to go there. Scout and Hunt lift morale for a while but fix
## no cause (they shed no people and move no band), so they are named only where no cause-specific lever
## exists: Unrest / None / unknown, or terrain/climate on ground that is already Hospitable.
## Always begins with `RECOVERY_GUIDANCE_GLYPH` (the tint registry keys on it).
static func recovery_guidance_text(cause: int, terrain_rating: String = "") -> String:
    var lever := ""
    match cause:
        MORALE_CAUSE_COHESION:
            lever = RECOVERY_GUIDANCE_SPLIT
        MORALE_CAUSE_TERRAIN, MORALE_CAUSE_COLD:
            if terrain_rating != TileHabitability.RATING_HOSPITABLE:
                lever = RECOVERY_GUIDANCE_MOVE
        MORALE_CAUSE_CULTURE:
            lever = RECOVERY_GUIDANCE_ANCESTORS
        MORALE_CAUSE_LEADERSHIP:
            lever = RECOVERY_GUIDANCE_ORDERS
    return RECOVERY_GUIDANCE_PREFIX + (lever if lever != "" else RECOVERY_GUIDANCE_TAIL)

## Whether a `TileHabitability` rating justifies the word "harsh". Unknown ("") is NOT harsh.
static func rating_is_harsh(terrain_rating: String) -> bool:
    return terrain_rating == TileHabitability.RATING_HARSH or terrain_rating == TileHabitability.RATING_HOSTILE

# ---- Expedition row vocabulary (the `expedition_*` producers below are the only readers).
# The click affordance on an Active-expeditions row (the whole row is the button there).
const EXPEDITION_ROW_FOCUS_HINT := "Click to show this expedition on the map."
# **THE DENIAL PARTY'S ROW KEY** (`docs/plan_denial_raid.md`). One word, so `_split_kv` lays it out as a table row beside the others; the VALUE
# carries its own tint, since a verdict's severity is a fact about the forecast and not about the key.
const DENIAL_COLLAPSE_ROW := "Collapse:"
# The quoted-party clause this row used to carry is gone with the sampled ladder that made a nearby
# row the best a launched party could be told about. A query answers the party that was sent, so the
# row states the verdict and nothing about whose numbers they are.

# ---- The tile card's BASKET rows — what the `Foraging` stock above them is MADE OF (flora roster
# F1/F5). Each realized plant reads on its OWN indented row: a role icon, the plant's display name,
# its share of the patch (`HudFloraVocab.FLORA_SHARE_FORMAT`) and the standing biomass that share
# amounts to. Rows reuse the food/morale breakdown's 4-space `MORALE_BREAKDOWN_INDENT`, and the
# indent is doing REAL WORK here — it is what says these rows decompose the row above them rather
# than listing three more resources beside it.
#
# THE ROLE ICON REPLACED ONE GENERIC 🌿 SPRIG ON EVERY ROW, and that is why the tint branch in
# `detail_bbcode` no longer sniffs for a glyph: the leading mark is now `FoodIcons.for_crop_role`,
# which is one of three marks OR nothing at all (an unstated role renders no icon, never a defaulted
# one), so no literal could identify these rows. The renderer tells a descriptive sub-row from a
# SIGNED one by the ▲/▼ the signed families all carry — see `detail_bbcode`.
const FLORA_COMPOSITION_SUBLINE_FORMAT := "%s%s %s"

# ---- The Growth row + its itemized fertility breakdown (the birth path's parallel of the morale
# contributions). The headline states the band's birth rate as a share of NORMAL, which can exceed
# 100% — a well-provisioned band out-breeds its base rate — so the value spells its anchor out rather
# than leaving a bare "150%" to read as a cap. The sub-rows are MULTIPLIERS (`×0.60`), not signed
# deltas: these factors combine by product, and three percentages that refuse to sum to the headline
# would invite arithmetic they cannot support. See `fertility_breakdown_row`.
const GROWTH_ROW_FORMAT := "Growth: %d%% of normal"
# A fraction -> whole percent.
const GROWTH_PERCENT_SCALE := 100.0
# The value half of the Growth reading, before its anchor.
const GROWTH_VALUE_SHORT_FORMAT := "%d%%"
# The anchor itself, so a reader asserting the row KEPT it has a needle that cannot drift from the format above.
const GROWTH_ROW_ANCHOR_SUFFIX := " of normal"
const FERTILITY_BREAKDOWN_ROW_FORMAT := "%s%s ×%.2f  %s"
# The three factor labels, in the display order of `docs/plan_population_growth_model.md` §2:
# hunger (the gate) → reserve (stock) → trend (flow). `hunger` is only ever ≤ 1 and `reserve` only
# ever ≥ 1, so each of those labels states its one direction outright; `trend` is two-sided, so it
# forks on sign the way the morale breakdown's culture/unrest row does.
#
# **THE WORD IS `storage`, NOT `larder`.** A breakdown row is read at a glance, beside a multiplier,
# by a player who opened it to answer "why is growth slow?" — a word half of them have to stop and
# translate is a worse label than the plain one, whatever it costs in flavour. The stock and the flow
# rows share it so the two read as one account seen twice.
const FERTILITY_LABEL_HUNGER := "short rations"
const FERTILITY_LABEL_RESERVE := "storage reserve"
const FERTILITY_LABEL_TREND_GROWING := "storage growing"
const FERTILITY_LABEL_TREND_SHRINKING := "storage shrinking"
# The FOURTH factor (issue #691): the breeding population's room for the births. Always a deficit when
# it lists, so it has the one direction and the one word.
const FERTILITY_LABEL_CEILING := "too few families"
# The Growth value when the product rounds to nothing (the shown precision is whole percent): a stopped
# birth rate reads as the fact, not as `0% of normal`. In DANGER ink.
const GROWTH_STOPPED_TEXT := "Births stopped"

## The longest `Key` `_split_kv` will align into a table row; anything wider reads as a sentence.
const DETAIL_KEY_MAX_LENGTH := 16
## The separator a data line puts between its key and its value.
const DETAIL_KV_SEPARATOR := ": "


## THE PER-RENDER TINT CONTEXT — what `detail_bbcode` needs to know about the band whose rows it is
## rendering, and nothing else. Built fresh by whichever host is about to render, filled by the line
## PRODUCERS as they emit the rows, and handed to the renderer. It replaced three `HudLayer` members
## (`_selected_band_food_turns` / `_selected_band_morale` / `_selected_band_output`) plus
## `_disclosure_state`, all of which were per-render out-parameters reached sideways. The output
## scalar has since gone with the row it tinted: productivity reads on the WORK zone's head now
## (`BandPanelController._build_work_head`), which is Labels rather than BBCode and needs no context.
##
## NAN means "no band" for each scalar: the corresponding row then renders in neutral ink, exactly as
## the old `is_nan` guards decided. `disclosures` is row-label → `{key, open, concerning}` (see
## `DisclosureController.state`); empty means no row wears a caret.
class Context extends RefCounted:
    ## ⛔ **WHICH OF THIS CARD'S KEYS ARE DEPOSIT MATERIAL ROWS** (issue #650) — `{key: true}`, filled by
    ## `HudDepositVocab.deposit_lines` as it emits them.
    ##
    ## **It exists because a material NAMES ITSELF.** Every other arm of `_value_hex` dispatches on a
    ## literal row key (`Road`, `Upkeep`, `Foraging`); a working's row key is `Wood` or `Stone` —
    ## `materials.json`'s ids, which are config and may not be spelled in this client — so there is no
    ## literal to compare against and the producer has to say which keys it wrote. `row_tooltips` one
    ## field up is the same shape for the same reason: only the producer knows.
    var deposit_rows: Dictionary = {}
    ## Row keys whose VALUE reads WARN ink -- `{key: true}`, filled by the producer that knows (the tile
    ## card's fixed-store row: a loss this turn or an owner out of reach, #711).
    var warn_rows: Dictionary = {}
    var food_turns: float = NAN
    ## The FODDER larder's runway, for the `Fodder:` row's value tint — the food field's twin, filled
    ## by `BandDetailLines._band_fodder_line` and read by `_value_hex` through the same
    ## `BandFoodStatus.hex_for_turns` map. NAN when no fodder row was emitted (a band with no fodder
    ## economy).
    var fodder_turns: float = NAN
    ## The STANDING MATERIAL BILL's runway — the worst good's shelf against the gap its arrivals leave,
    ## for the `Upkeep:` row's value tint, through the same `BandFoodStatus.hex_for_turns` map both
    ## larders read. NAN when no bill row was emitted (a band holding nothing that eats a good), which
    ## is what stops the previous band's tint reaching a row that is not there.
    var material_turns: float = NAN
    ## **A VITALS ROW'S SEVERITY MARK** (#1008) -- `{row key: {tone, count, show_count}}`, filled by the
    ## producer that judged the row (`VitalsIssues.mark_of`). `_key_cell` draws it right after the label;
    ## a row with no entry draws none. The faction page, which has no context of its own, carries its
    ## marks on the disclosure state instead (`DisclosureController.register_faction`).
    var row_marks: Dictionary = {}
    var morale: float = NAN
    ## The band's fertility MULTIPLIER (`hunger x reserve x trend`), 1.0 = its normal birth rate.
    ## NAN when there is no band, or when the sim published no reading yet (the not-projected
    ## sentinel) — in which case no Growth row was emitted to tint.
    var fertility: float = NAN
    ## The `Family limit` row's value reads amber while the ceiling is biting (`fertility_ceiling < 1`).
    var family_limit_amber: bool = false
    var disclosures: Dictionary = {}
    ## **THE PER-ROW HOVER, keyed by the row's own KEY** — `{"Cultivation": "This ground is
    ## slipping — …"}`. A detail surface is ONE `RichTextLabel`, so a row cannot carry a
    ## `tooltip_text` of its own; `[hint=…]` is the per-run equivalent and this is what fills it.
    ##
    ## **IT IS A CONTEXT FIELD RATHER THAN A GUESS AT THE RENDERER**, for `_value_hex`'s own reason
    ## one field up: the producer that knows a row is in trouble is the one that wrote the row, and a
    ## renderer sniffing the value for a hazard word would need a new guess per hazard. A key with no
    ## entry renders exactly the BBCode it always did.
    var row_tooltips: Dictionary = {}
    ## ⛔ **WHICH LINES ARE DOORS** (the tile card's rows that open a sheet) — `{line index: door meta}`,
    ## filled by the producer as it emits them. **KEYED BY THE LINE'S INDEX, NEVER BY THE ROW KEY**: keys
    ## repeat (a hex with two roads carries two `Road` rows) and a door is one row, not every row that
    ## shares its name. The meta (`HudDisclosureVocab.door_meta`) is unique per door.
    var door_metas: Dictionary = {}
    ## The crew each door row carries on its trailing mark -- `{line index: {"crew": int, "warn": bool}}`,
    ## filled by the producer beside `door_metas`. A door with no entry (or a crew of 0) draws the dim
    ## figure alone; a crew draws the full-ink figure and its count, plus the `warn` mark where the source's
    ## standing summary warns it is over-taken. A READOUT row (no door) wears the mark only where its entry
    ## states a crew above zero -- a stated fact outside any url, so a refused tile branch still shows its crew.
    var door_crews: Dictionary = {}
    ## A row's VALUE as ready-made BBCode -- `{line index: bbcode}` -- for the one row whose value is
    ## several inks at once (the sacred-ground sources bar). The line's own text still says the value
    ## plainly (a harness and a plain-text reader see it); the renderer swaps this in over it.
    var value_runs: Dictionary = {}
    ## The door the pointer is over and the door whose sheet is open (metas, `""` for none). The renderer
    ## washes BOTH cells of the row: `HudStyle.DOOR_HOVER_WASH_HEX` for the first, the stronger
    ## `DOOR_SELECTED_WASH_HEX` for the second, and the second wins where both hold.
    var hovered_door: String = ""
    var selected_door: String = ""
    ## ⛔ **THE LAND CARD'S WASH SPANS THE LABEL** (`fill_width` > 0 turns it on). `[cell expand=N]` was
    ## measured and does NOT widen a table in this Godot (4.7.2) -- it only squeezes the other column -- so
    ## a door row's value cell is padded with non-breaking spaces up to the label's inner width instead,
    ## from the label's own font (`fill_font` / `fill_font_size`), its `table_h_separation`, and the widest
    ## key of the SAME table (a basket sub-row closes a table and the next one has its own key column).
    ## `0.0` (the default) leaves every other surface exactly as it was.
    var fill_width: float = 0.0
    var fill_font: Font = null
    var fill_font_size: int = 0
    var fill_h_separation: float = 0.0
    ## The label's on-screen scale (canvas stretch). Glyph advances are hinted to whole DEVICE pixels, so a run is
    ## wider on screen than `get_string_size` at the unscaled size says; `0.0` (the default) skips that correction.
    var fill_scale: float = 0.0
    ## Pixels added to every table's pad (negative shrinks it): the host's measured correction, so the mark column ends
    ## flush with the label whatever the font hinting does to the estimate.
    var fill_correction: float = 0.0
    ## The host's own layout of a BBCode run, in px (`Callable(String) -> float`): how wide a value really draws.
    var measure_width: Callable = Callable()
    ## The no-break space's drawn width at the label's size and at `DOOR_FINE_PAD_FONT_SIZE`, as the host measured them
    ## (`0.0` = estimate from the glyph advance): a pad built from the estimate came out 15% short in a key cell.
    var pad_unit: float = 0.0
    var fine_pad_unit: float = 0.0
    ## OUT-PARAMETER of the render: each door's hover sentence (`row_tooltips` of its row, which the door's
    ## url replaced the `hover:` run of). `wire_row_hovers` cannot answer a door, so the host reads this.
    var door_tooltips: Dictionary = {}


# =====================================================================================
#  THE RENDERER
# =====================================================================================

## Render selection detail lines as BBCode: consecutive "Key: value" rows become a 2-column table
## (dim key, bright value, per-row value tint) so the data aligns into columns, while sentences and
## section lines stay full-width and muted. Matches the mockup's Tile Banner body.
##
## `ctx` carries everything band-specific (see `Context`); pass nothing for a surface with no band
## behind it — the popover's own restate, the tile card, the unknown-contents note.
static func detail_bbcode(lines: Array, ctx: Context = null) -> String:
    var context := ctx if ctx != null else Context.new()
    var out := ""
    var table_open := false
    # The wash-spanning pad (see `Context.fill_width`): the table a row sits in, each table's widest key,
    # and a token per door value that the pad replaces once every table's key column is known.
    var table_index := -1
    var table_key_widths: Array[float] = []
    var table_widest_marked: Array[float] = []
    var fills := context.fill_width > 0.0 and context.fill_font != null
    # The widest count text any mark on the card carries (` 4 ⚠`): every figure reserves it after itself, so the
    # figures of crewed and uncrewed rows sit on one x and the counts trail them out to the right edge.
    var max_count_width := 0.0
    var max_readout_width := 0.0
    for line_index in range(lines.size()):
        var line := String(lines[line_index])
        if line == "":
            if table_open:
                out += "[/table]"
                table_open = false
            out += "\n"
            continue
        if line == BREAKDOWN_DIVIDER_LINE:
            if table_open:
                out += "[/table]\n"
                table_open = false
            out += "[font_size=%d][color=#%s]%s%s[/color][/font_size]\n" % [BREAKDOWN_DIVIDER_FONT_SIZE,
                HudStyle.INK_FAINT.to_html(false), MORALE_BREAKDOWN_INDENT,
                BREAKDOWN_DIVIDER_GLYPH.repeat(BREAKDOWN_DIVIDER_LENGTH)]
            continue
        # THE BREEDING CEILING'S LINES (issue #691): popover table rows and the faint notes. They ride behind
        # control-character sentinels (`HudLineageVocab`) because the
        # popover payload is a list of strings and a plain `Key: value` carries one ink per row.
        if HudLineageVocab.is_lineage_line(line):
            var rendered := HudLineageVocab.line_bbcode(line, table_open)
            out += String(rendered["bbcode"])
            table_open = bool(rendered["table_open"])
            continue
        # INDENTED SUB-ROWS — ONE branch for every family that hangs rows beneath a headline row.
        # They render full-width (never as a lopsided table row), and THE SIGN GLYPH DECIDES THE TINT:
        #   • ▲ → HEALTHY green, ▼ → WARN amber. The itemized morale / food / fertility breakdowns,
        #     kept deliberately two-tone rather than a rainbow.
        #   • NEITHER → neutral ink. The tile card's basket rows, which are DESCRIPTIVE — a plant's
        #     share of the ground is not a good or a bad thing — so they must not borrow the two-tone.
        # **The neutral case is matched by the ABSENCE of a sign, not by a mark of its own**, and that
        # is why this is one branch instead of the two it used to be: the basket rows now lead with a
        # crop ROLE icon that is one of three marks or nothing at all (an unstated role renders no
        # icon), so no literal can identify them. The old pair keyed its neutral branch off the single
        # 🌿 sprig every basket row then wore, and had to be tested first because both matched the
        # same indent. Any future indented family is neutral until it carries a sign, which is the
        # safe default — the old fallthrough tinted it WARN.
        # The `\n` after `[/table]` forces a block break: a RichTextLabel `[table]` is inline, so text
        # emitted right after it otherwise floats onto the table's top-right when there's room.
        if line.begins_with(DetailFormat.MORALE_BREAKDOWN_INDENT):
            if table_open:
                out += "[/table]\n"
                table_open = false
            var row_hex := HudStyle.INK_HEX
            if line.contains(DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH):
                row_hex = HudStyle.HEALTHY_HEX
            elif line.contains(DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH):
                row_hex = HudStyle.WARN_HEX
            # **THE BUILD'S `∞` IS THE THIRD SIGN THIS BRANCH RECOGNISES**, and it takes the same amber
            # a negative contribution does: a crew that never finishes is the one reading on a source
            # card that should stop the player. The larder runway draws the
            # identical glyph for the OPPOSITE news and never lands here — it is a `Key: value` row,
            # tinted by `_value_hex` — so the mark can be shared while the ink stays disjoint.
            elif line.contains(DetailFormat.BUILD_TURNS_NEVER_GLYPH):
                row_hex = HudStyle.WARN_HEX
            # **A MISSING GOOD IS RED WHERE MISSING HANDS ARE AMBER**
            # (`docs/plan_standing_upkeep.md` §2.7), and the fork is the one NAMED lead-in that means
            # it: `Short of …`. Twelve keepers do not mend a fence with no hurdles, so the two
            # shortfalls must not read alike — a stalled build and an under-kept source both draw an
            # indented sentence here, and until this arm they drew it in the same ink.
            # ⛔ **THE INK IS THE RENDERER'S BECAUSE THE SENTENCE CANNOT CARRY IT.** The same string
            # goes verbatim into the Work row's plain-text `tooltip_text`, where a `[color=…]` run
            # would print its own markup. Keyed on the lead rather than on a list of known sentences,
            # which is the rule the hazard-glyph branch below already states.
            elif line.strip_edges().begins_with(
                    HudSelectionVocab.BUILD_BLOCKED_MATERIAL_SHORT_LEAD):
                row_hex = HudStyle.DANGER_HEX
            out += "[color=#%s]%s[/color]\n" % [row_hex, SymbolSprites.swap_glyph_hex(line, row_hex)]
            continue
        # **A FULL-WIDTH SENTENCE THAT LEADS WITH THE HAZARD MARK IS A WARNING, and that is now the
        # rule rather than a list of known sentences.** It tested `line == OVERGRAZING_WARNING`
        # exactly, so every other hazard sentence in the game rendered in the muted INK_DIM a
        # descriptive line gets — including the under-herded shed, which is the one line in the client
        # that says animals are drifting off. `HudSelectionVocab.RUNG_HAZARD_GLYPH` is the same mark
        # the rung rows carry, so one needle covers both shapes.
        if line.begins_with(HudSelectionVocab.RUNG_HAZARD_GLYPH):
            if table_open:
                out += "[/table]\n"
                table_open = false
            out += "[color=#%s]%s[/color]\n" % [HudStyle.WARN_HEX,
                SymbolSprites.swap_glyph_hex(line, HudStyle.WARN_HEX)]
            continue
        var kv := _split_kv(line)
        if kv.is_empty():
            if table_open:
                out += "[/table]\n"
                table_open = false
            out += "[color=#%s]%s[/color]\n" % [HudStyle.INK_DIM_HEX,
                SymbolSprites.swap_glyph_hex(line, HudStyle.INK_DIM_HEX)]
        else:
            if not table_open:
                out += "[table=3]" if fills else "[table=2]"
                table_open = true
                table_index += 1
                table_key_widths.append(0.0)
                table_widest_marked.append(0.0)
            var row_key := String(kv[0])
            if fills:
                table_key_widths[table_index] = maxf(table_key_widths[table_index],
                    _run_width(context, _key_cell(row_key, context), row_key))
            var value_hex := _value_hex(row_key, String(kv[1]), context)
            var value_run := "[color=#%s]%s[/color]" % [value_hex,
                SymbolSprites.swap_glyph_hex(rung_badge_markup(String(kv[1])), value_hex)]
            if context.value_runs.has(line_index):
                value_run = String(context.value_runs[line_index])
            var key_run := _key_cell(row_key, context)
            var natural_value_run := value_run
            var cell_open := "[cell]"
            var value_cell_open := "[cell]"
            var door := String(context.door_metas.get(line_index, ""))
            var crew_entry: Dictionary = context.door_crews.get(line_index, {})
            # ⛔ **THE WORKERS MARK LIVES IN ITS OWN THIRD COLUMN** (`[table=3]`, land card only): a door row, and a
            # readout that states a crew. The column's left edge is where EVERY figure sits, so figures align exactly
            # whatever each value's rendered width (a pad measured in the label's font is off by a pixel per glyph
            # under the canvas stretch's hinting, which spread the figures 7px). Only the table's WIDEST marked value
            # is padded, up to the label's right edge less the mark column; every other value rides the column.
            var mark_cell := ""
            var has_mark := door != "" or int(crew_entry.get("crew", 0)) > 0
            # A bar's pips shrink to the room beside the key rather than wrap (an unmarked row only; see `FILL_BAR_OPEN`).
            if fills and not has_mark:
                value_run = _tokenize_meter_bar(value_run, String(kv[1]), context, table_index)
            var mark := door_mark(crew_entry, door != "", door == context.hovered_door and door != "",
                door == context.selected_door and door != "", context) if has_mark else {}
            if has_mark and fills:
                var value_width := _rendered_width(context, String(kv[1]))
                var lead_width := _rendered_width(context, String(mark["lead_plain"]))
                table_widest_marked[table_index] = maxf(table_widest_marked[table_index], value_width)
                value_run += "%s%d|%f%s" % [FILL_TOKEN, table_index, value_width, FILL_TOKEN]
                if door != "":
                    # The pills differ in width (a crewed one carries its count), so the column is as wide as the widest
                    # warning-plus-pill and each row's filler tops its own up to that, ending every pill on one x.
                    var mark_width := lead_width + float(mark["pill_width"])
                    max_count_width = maxf(max_count_width, mark_width)
                    mark_cell = "%s%f%s" % [FILL_COUNT_TOKEN, mark_width, FILL_COUNT_TOKEN] + String(mark["bbcode"])
                else:
                    max_readout_width = maxf(max_readout_width, lead_width + float(mark["readout_width_extra"]))
                    mark_cell = String(mark["bbcode"])
            elif has_mark:
                # The inline fallback: a no-break gap separates the value from its mark, never flush.
                value_run += HudDisclosureVocab.DOOR_MARK_INLINE_GAP + String(mark["bbcode"])
            if door != "":
                # ⛔ **A DOOR ROW: ONE `[url]` OVER EACH CELL, AND IT REPLACES THE `hover:` RUN** — the
                # engine has no nested metas, so the door's own meta answers the click AND the hover (its
                # sentence is `row_tooltips[row_key]`, handed to the host through `door_tooltips`). The
                # workers mark closes the row so it reads as something that opens.
                context.door_tooltips[door] = String(context.row_tooltips.get(row_key, ""))
                value_run = door_wrap(door, value_run)
                key_run = door_wrap(door, key_run)
                if mark_cell != "":
                    mark_cell = door_wrap(door, mark_cell)
                # **THE WASH IS A `[cell bg=…]` ON EVERY CELL** (measured: it paints one continuous band
                # across the pair, no seam), the selected wash outranking the hover wash.
                if door == context.selected_door:
                    cell_open = "[cell bg=#%s]" % HudStyle.DOOR_SELECTED_WASH_HEX
                    value_cell_open = cell_open
                elif door == context.hovered_door:
                    cell_open = "[cell bg=#%s]" % HudStyle.DOOR_HOVER_WASH_HEX
                    value_cell_open = cell_open
            else:
                # A value already carrying a clickable run (a merged disclosure clause) is not wrapped: the
                # engine has no nested metas, and that clause states its own hover where it needs one.
                if not String(kv[1]).contains(DISCLOSURE_URL_OPEN):
                    value_run = hover_wrap(row_key, value_run, context)
                if not context.disclosures.has(row_key):
                    key_run = hover_wrap(row_key, key_run, context)
            if not fills:
                out += "%s%s[/cell]%s%s[/cell]" % [cell_open, key_run, value_cell_open, value_run]
                continue
            # The key cell is topped up (outside any url) to the widest key of its table, so a table split in two
            # below keeps its keys and its values on one x.
            var key_pad := "%s%d|%f%s" % [FILL_KEY_TOKEN, table_index,
                _run_width(context, _key_cell(row_key, context), row_key), FILL_KEY_TOKEN]
            var row_core := "%s%s%s[/cell]%s%s[/cell]" % [cell_open, key_run, key_pad, value_cell_open, value_run]
            var third_cell := "%s%s[/cell]" % [value_cell_open, mark_cell]
            if has_mark:
                out += row_core + third_cell
            else:
                # ⛔ An UNMARKED row can be wider than the value column the marked rows leave room for (a meter bar):
                # `_split_wide_rows` lifts it out into a table of its own once the widths are known.
                out += "%s%d|%f%s%s%s%s%s" % [FILL_ROW_OPEN, table_index,
                    _run_width(context, natural_value_run, String(kv[1])), FILL_ROW_OPEN, row_core, FILL_ROW_MID, third_cell, FILL_ROW_END]
    if table_open:
        out += "[/table]"
    if fills:
        out = _fill_door_values(out, context, table_key_widths, table_widest_marked,
            max_count_width, max_readout_width)
    return out

## Marks where a marked value's pad goes (`<table>|<value width>` between two of them) until every table's
## widest key is known. A control character, so no row's own text can collide with it.
const FILL_TOKEN := "\u0001"
## Marks where the mark column's filler goes (`<own count width>` between two of them): it tops every row's count up to the
## card's widest, so the mark column is one width and the figures share its left edge.
const FILL_COUNT_TOKEN := "\u0002"
## Brackets an UNMARKED row of the padded table: `OPEN <table>|<value width> OPEN <the two cells> MID <the empty mark
## cell> END`. `_split_wide_rows` keeps the row in the table, or lifts it out when its value is wider than the column.
const FILL_ROW_OPEN := "\u0004"
const FILL_ROW_MID := "\u0005"
const FILL_ROW_END := "\u0006"
## Marks where a key cell's top-up goes: `<table>|<own key width>` between two of them.
const FILL_KEY_TOKEN := "\u0007"
## Marks where a table was split: the rows either side are separate pieces, each padding its own widest marked value.
const FILL_PIECE := "\u0008"
## Brackets a meter bar's pips until every table's key width is known: `OPEN <table>|<bar width>|<the rest of the value's
## width> OPEN <the pips> CLOSE`. `_fit_meter_bars` shrinks the pips' font size to the room left beside the key, or leaves them.
const FILL_BAR_OPEN := "\u000b"
const FILL_BAR_CLOSE := "\u000c"
## Slack left at the right edge so font rounding can never push the table past the label and wrap a value. The
## glyph advances are measured the way the label draws them (`_rendered_width`), so this only absorbs sub-pixel layout.
const FILL_SAFETY_MARGIN := 6.0

static func _fill_door_values(markup: String, context: Context, key_widths: Array[float],
        widest_marked: Array[float], max_count_width: float, max_readout_width: float) -> String:
    # The mark column's width: the widest count then the pill (every pill shares one left edge and one width), or the
    # widest readout figure + count, whichever is wider.
    var mark_col_width := maxf(max_count_width, max_readout_width)
    markup = _split_wide_rows(markup, context, key_widths, widest_marked, mark_col_width)
    markup = _pad_keys(markup, context, key_widths)
    # Each piece of a split table pads its OWN widest marked value, so every piece reaches the label's right edge and the
    # pills of all of them share one x.
    var out := ""
    for piece in markup.split(FILL_PIECE):
        out += _pad_piece(piece, context, key_widths, mark_col_width)
    out = _fit_meter_bars(out, context, key_widths)
    var finished := ""
    var counts := out.split(FILL_COUNT_TOKEN)
    for j in range(counts.size()):
        if j % 2 == 0:
            finished += counts[j]
        else:
            finished += _pad_run(context, max_count_width - float(counts[j]))
    # A half left empty by a lifted first or last row is no table at all.
    return finished.replace("\n[table=3][/table]", "").replace("[table=3][/table]\n", "")

static func _pad_piece(piece: String, context: Context, key_widths: Array[float], mark_col_width: float) -> String:
    var parts := piece.split(FILL_TOKEN)
    var widest := 0.0
    for i in range(1, parts.size(), 2):
        widest = maxf(widest, float(parts[i].split("|")[1]))
    var out := ""
    for i in range(parts.size()):
        if i % 2 == 0:
            out += parts[i]
            continue
        var spec := parts[i].split("|")
        # Only the widest marked value of a piece is padded: it sets the value column's width for every row.
        if absf(float(spec[1]) - widest) < 0.01:
            # key | value | mark column: two gutters.
            var room := context.fill_width - key_widths[int(spec[0])] - 2.0 * context.fill_h_separation \
                - float(spec[1]) - mark_col_width - FILL_SAFETY_MARGIN + context.fill_correction
            out += _pad_run(context, room)
    return out

## Wrap the first bar of `value_run` in the fit tokens (see `FILL_BAR_OPEN`), or return the run untouched when it has none.
## `plain` is the value as text; the widths are the host's own layout of each part, and the last spec field is the pip count.
static func _tokenize_meter_bar(value_run: String, plain: String, context: Context, table: int) -> String:
    var found := RegEx.create_from_string(HudDisclosureVocab.METER_BAR_PIP_PATTERN).search(value_run)
    if found == null:
        return value_run
    var bar := found.get_string()
    var pips_only := ""
    for i in range(bar.length()):
        if HudDisclosureVocab.METER_BAR_PIPS.contains(bar.substr(i, 1)):
            pips_only += bar.substr(i, 1)
    var pips := pips_only.length()
    var bar_width := _run_width(context, pips_only, pips_only)
    var rest_width := _run_width(context, value_run, plain) - bar_width
    # What a three-column row's CELLS add to their contents (the key's, the value's and the empty mark cell), as the host lays
    # a table out: the glyph advances do not describe it, so it is measured. 0 where the host supplied no measure.
    var cells_extra := 0.0
    if context.measure_width.is_valid():
        var cell := "[table=1][cell]%s[/cell][/table]"
        cells_extra = 2.0 * (float(context.measure_width.call(cell % value_run)) - _run_width(context, value_run, plain)) \
            + float(context.measure_width.call(cell % ""))
    return value_run.replace(bar, "%s%d|%f|%f|%f|%d%s%s%s" % [FILL_BAR_OPEN, table, bar_width, rest_width, cells_extra, pips,
        FILL_BAR_OPEN, bar, FILL_BAR_CLOSE])

## ⛔ **EVERY BAR IS DRAWN THE SAME LENGTH** (`HudDisclosureVocab.METER_BAR_*`). Once every table's key width is known, the
## common length is `METER_BAR_REFERENCE_PIPS` of the row font's pips, cut to the least room any bar has beside its key; each
## bar is then drawn at the font size that makes ITS pip count span that length, so no bar wraps and the bars match.
static func _fit_meter_bars(markup: String, context: Context, key_widths: Array[float]) -> String:
    var parts := markup.split(FILL_BAR_OPEN)
    if parts.size() == 1:
        return markup
    var pip_width := 0.0
    var length := 0.0
    var bars: Array[Dictionary] = []
    var i := 1
    while i + 1 < parts.size():
        var spec := parts[i].split("|")
        var tail := parts[i + 1]
        var close := tail.find(FILL_BAR_CLOSE)
        var room := context.fill_width - key_widths[int(spec[0])] - 2.0 * context.fill_h_separation \
            - float(spec[2]) - float(spec[3]) - FILL_SAFETY_MARGIN
        var pips := int(spec[4])
        var per_pip := float(spec[1]) / float(maxi(pips, 1))
        pip_width = maxf(pip_width, per_pip)
        bars.append({"bar": tail.substr(0, close), "after": tail.substr(close + 1), "pips": pips, "room": room})
        i += 2
    length = pip_width * float(HudDisclosureVocab.METER_BAR_REFERENCE_PIPS)
    for entry in bars:
        if float(entry["room"]) > 0.0:
            length = minf(length, float(entry["room"]))
    # The size a widest-pip-count bar is drawn at to span `length`; every other bar is that size scaled by its pip count.
    var unit := maxi(int(floor(float(context.fill_font_size) * length \
        / (pip_width * float(HudDisclosureVocab.METER_BAR_WIDEST_PIPS)))), HudDisclosureVocab.METER_BAR_MIN_FONT_SIZE)
    var out := parts[0]
    for entry in bars:
        var size := maxi(unit * HudDisclosureVocab.METER_BAR_WIDEST_PIPS / maxi(int(entry["pips"]), 1),
            HudDisclosureVocab.METER_BAR_MIN_FONT_SIZE)
        # The size wraps each run of PIPS, never the colour tags between them (they would straddle the tags unbalanced).
        var sized := RegEx.create_from_string("[%s]+" % HudDisclosureVocab.METER_BAR_PIPS).sub(
            String(entry["bar"]), "[font_size=%d]$0[/font_size]" % size, true)
        out += sized + String(entry["after"])
    return out

## The room a table's value column has beside its key and the mark column.
static func _value_room(context: Context, key_width: float, mark_col_width: float) -> float:
    return context.fill_width - key_width - 2.0 * context.fill_h_separation - mark_col_width - FILL_SAFETY_MARGIN

## An unmarked value's width: the host's own layout of the run when it supplied one (a meter bar's glyphs are art the
## font's advances do not describe), else the plain text measured.
static func _run_width(context: Context, run: String, plain: String) -> float:
    if context.measure_width.is_valid():
        return float(context.measure_width.call(run))
    return _rendered_width(context, plain)

## ⛔ **A TABLE'S VALUE COLUMN IS AS WIDE AS ITS WIDEST VALUE, MARKED OR NOT.** The pad only widens the widest MARKED value,
## so an unmarked value wider than the room the marked rows leave (a 12-cell meter bar) made key + value + mark column
## wider than the label: the table overflowed, its key wrapped, and the whole card fell back to the inline marks. Such a row
## is lifted out into a `[table=2]` of its own, between two halves of the `[table=3]`, so it can never decide where the
## pills go; `_pad_keys` pins every piece to the run's widest key so keys and values keep one x.
static func _split_wide_rows(markup: String, context: Context, key_widths: Array[float],
        widest_marked: Array[float], mark_col_width: float) -> String:
    var out := ""
    var rest := markup
    while true:
        var a := rest.find(FILL_ROW_OPEN)
        if a < 0:
            out += rest
            break
        out += rest.substr(0, a)
        var b := rest.find(FILL_ROW_OPEN, a + 1)
        var mid := rest.find(FILL_ROW_MID, b)
        var end := rest.find(FILL_ROW_END, mid)
        if b < 0 or mid < 0 or end < 0:
            out += rest
            break
        var spec := rest.substr(a + 1, b - a - 1).split("|")
        var core := rest.substr(b + 1, mid - b - 1)
        var third := rest.substr(mid + 1, end - mid - 1)
        var table := int(spec[0])
        var wide: bool = widest_marked[table] > 0.0 \
            and float(spec[1]) > _value_room(context, key_widths[table], mark_col_width)
        if wide:
            out += FILL_PIECE + "[/table]\n[table=2]" + core + "[/table]\n[table=3]" + FILL_PIECE
        else:
            out += core + third
        rest = rest.substr(end + 1)
    return out

static func _pad_keys(markup: String, context: Context, key_widths: Array[float]) -> String:
    var parts := markup.split(FILL_KEY_TOKEN)
    var out := ""
    for i in range(parts.size()):
        if i % 2 == 0:
            out += parts[i]
            continue
        var spec := parts[i].split("|")
        out += _pad_run(context, key_widths[int(spec[0])] - float(spec[1]))
    return out

## A run's width as the label draws it: each glyph's advance rounded to whole device pixels at `fill_scale` (the
## engine hints small text that way), which `get_string_size` alone does not do.
static func _rendered_width(context: Context, text: String) -> float:
    var total := 0.0
    for i in range(text.length()):
        total += _glyph_advance(context, text.substr(i, 1), context.fill_font_size)
    return total

## One glyph's advance at `size`, rounded to whole device pixels at `fill_scale` the way the label draws it.
static func _glyph_advance(context: Context, glyph: String, size: int) -> float:
    var advance := context.fill_font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
    if context.fill_scale <= 0.0:
        return advance
    return round(advance * context.fill_scale) / context.fill_scale

## No-break filler `width` px wide: whole NBSPs, then NBSPs at a tiny font size for the remainder (each a fraction of
## a pixel wide, so the width lands within about a pixel and the tail never splits).
static func _pad_run(context: Context, width: float) -> String:
    var pad_unit := context.pad_unit if context.pad_unit > 0.0 \
        else _glyph_advance(context, "\u00a0", context.fill_font_size)
    var fine_unit := context.fine_pad_unit if context.fine_pad_unit > 0.0 \
        else _glyph_advance(context, "\u00a0", HudDisclosureVocab.DOOR_FINE_PAD_FONT_SIZE)
    if pad_unit <= 0.0 or width < fine_unit:
        return ""
    var whole := int(floor(width / pad_unit))
    var out := "\u00a0".repeat(whole)
    var fine := int(floor((width - float(whole) * pad_unit) / fine_unit)) if fine_unit > 0.0 else 0
    if fine > 0:
        out += "[font_size=%d]%s[/font_size]" % [HudDisclosureVocab.DOOR_FINE_PAD_FONT_SIZE, "\u00a0".repeat(fine)]
    return out

## **THE HOVER A ROW CARRIES SHOWS ONLY OVER THAT ROW** — `ctx.row_tooltips` (keyed by the row's own
## key) is the one source of the text, and a detail surface is ONE `RichTextLabel`, so the row cannot
## carry a `tooltip_text` of its own.
##
## ⛔ **`[hint=…]` IS NOT PARSED BY THIS GODOT BUILD, AND IT FAILS LOUDLY IN THE MIDDLE OF A TABLE.**
## It was tried first, being the documented BBCode for a per-run tooltip: the tag rendered LITERALLY,
## and the parser did not recover — every tag after it in that cell (`[color=…]`, `[/cell]`,
## `[/table]`) printed as text too. Rendered and looked at, not reasoned about. Do not re-add it
## without rendering it first.
##
## So a row that registered a hover wears a `[url=hover:<key>]` run over its key and its value
## (`hover_wrap`), and `wire_row_hovers` answers the label's `meta_hover_started` by setting that
## row's sentence as the `tooltip_text` and `meta_hover_ended` by clearing it. The tooltip is
## therefore EMPTY everywhere but over a row that has something to say. This replaced a block-wide
## `block_tooltip` that joined every row's sentence into one string, which put the Carry sentence
## under a cursor resting on Beliefs.
##
## **THE RUN IS NOT UNDERLINED, because the wired label turns `meta_underlined` off** — a hover
## region is not a link. A run that IS a link underlines itself with `[u]` (`_key_cell`,
## `HudFormat.clickable_run`, `FactionRollup._band_row`).
static func hover_wrap(key: String, inner: String, ctx: Context) -> String:
    if ctx == null or String(ctx.row_tooltips.get(key, "")) == "":
        return inner
    return "[url=%s%s]%s[/url]" % [HudDisclosureVocab.ROW_HOVER_META_PREFIX, key, inner]

## ⛔ **THE DOOR MARK -- the worker figure and the crew count, right-aligned at the end of a door row's value.**
## `crew_info` is the row's `Context.door_crews` entry (`{}` for none). Returns `bbcode` (the run to append
## AFTER the fill pad), and `plain` (the text beside the image, for measuring). A crewed door wears the full-ink figure, the count in `INK`, and the `WARN` suffix where the
## standing summary warns; an uncrewed door wears the figure alone in `INK_DIM` -- the dim figure is the
## "nobody is on this" read. The image is `HudSprites`' `workers` mark, resolved through its path table.
static func door_mark(crew_info: Dictionary, is_door: bool = true, hovered: bool = false, selected: bool = false,
        ctx: Context = null) -> Dictionary:
    var crew := int(crew_info.get("crew", 0))
    var lit := hovered or selected
    # A DOOR: the crew count (and its `⚠`) as plain text, then the pill image (`DoorChipArt`). A READOUT that states a
    # crew keeps the plain figure and count, with no pill.
    var ink_hex := HudStyle.INK_HEX
    if is_door and lit:
        ink_hex = HudStyle.SIGNAL_HEX
    var count_plain := ""
    var count_text := ""
    if crew > 0 and not is_door:
        count_plain = HudDisclosureVocab.DOOR_MARK_COUNT_FORMAT % crew
        count_text = "[color=#%s]%s[/color]" % [ink_hex, count_plain]
    # A DOOR's crew count is drawn INSIDE its pill (`DoorChipArt`); only the standing summary's warning stays as text
    # (after the count on a readout, ahead of the pill on a door).
    if crew > 0 and bool(crew_info.get("warn", false)):
        var warn := HudSelectionVocab.DOOR_WARN_SUFFIX.replace(" ", HudDisclosureVocab.DOOR_MARK_NBSP)
        count_plain += warn
        count_text += "[color=#%s]%s[/color]" % [HudStyle.WARN_HEX, SymbolSprites.swap_glyph_hex(warn, HudStyle.WARN_HEX)]
    if not is_door:
        var px := HudDisclosureVocab.DOOR_MARK_ICON_PX
        var path := String(HudSprites.SPRITE_PATHS.get(HudDisclosureVocab.DOOR_MARK_ICON_ID, ""))
        var img := ""
        if path != "":
            img = HudDisclosureVocab.DOOR_MARK_IMG_FORMAT % [px, px, ink_hex + HudDisclosureVocab.DOOR_MARK_OPAQUE_ALPHA_HEX, path]
        return {"bbcode": img + count_text, "lead": img + count_text, "lead_plain": count_plain, "pill": "",
            "readout_width_extra": float(px)}
    var font: Font = ctx.fill_font if ctx != null else null
    var font_size := ctx.fill_font_size if ctx != null else 0
    var pill_width := DoorChipArt.width_for(crew, font, font_size)
    var pill := HudDisclosureVocab.DOOR_PILL_IMG_FORMAT % [pill_width, DoorChipArt.PILL_HEIGHT_PX,
        DoorChipArt.path_for(crew > 0, hovered, selected, crew, font, font_size)]
    return {"bbcode": count_text + pill, "lead": count_text, "lead_plain": count_plain,
        "pill": pill, "pill_width": float(pill_width), "readout_width_extra": 0.0}

## A door row's cell content under its `door:` meta (see `Context.door_metas`).
static func door_wrap(meta: String, inner: String) -> String:
    return "[url=%s]%s[/url]" % [meta, inner]

## Make a detail label answer a row's hover with that row's sentence alone. Safe to call on every
## render: the signals are connected once and the sentences are re-stored each time.
static func wire_row_hovers(label: RichTextLabel, ctx: Context) -> void:
    if label == null:
        return
    label.meta_underlined = false
    label.tooltip_text = ""
    label.set_meta(ROW_HOVERS_META, {} if ctx == null else ctx.row_tooltips.duplicate())
    if label.has_meta(ROW_HOVERS_WIRED_META):
        return
    label.set_meta(ROW_HOVERS_WIRED_META, true)
    label.meta_hover_started.connect(_on_row_hover_started.bind(label))
    label.meta_hover_ended.connect(_on_row_hover_ended.bind(label))

const ROW_HOVERS_META := "row_hovers"
const ROW_HOVERS_WIRED_META := "row_hovers_wired"

static func _on_row_hover_started(meta: Variant, label: RichTextLabel) -> void:
    var payload := String(meta)
    if not payload.begins_with(HudDisclosureVocab.ROW_HOVER_META_PREFIX):
        return
    var hovers: Dictionary = label.get_meta(ROW_HOVERS_META, {})
    label.tooltip_text = String(hovers.get(
        payload.substr(HudDisclosureVocab.ROW_HOVER_META_PREFIX.length()), ""))

static func _on_row_hover_ended(meta: Variant, label: RichTextLabel) -> void:
    if String(meta).begins_with(HudDisclosureVocab.ROW_HOVER_META_PREFIX):
        label.tooltip_text = ""

## THE KEY→TINT REGISTRY: which hex a row's VALUE renders in, keyed on the row's own label. Every
## detail surface in the game consults this one table, which is why the tile card's Sight /
## Habitability / Ecology cases live beside the band's Food / Morale / Growth ones.
static func _value_hex(key: String, value: String, ctx: Context) -> String:
    if key == HudDisclosureVocab.DETAIL_ROW_FOOD or key == "Provisions" or key == "Carried":
        # The band larder / expedition provisions / party carried-food row tints by the
        # larder-runway thresholds. It recognizes the row by the SHARED `FOOD_RUNWAY_UNIT` the one
        # renderer (`food_turns_text`) spells the runway with — never a bare literal, which is how
        # this guard silently went dead when the unit changed — or by the ∞ glyph for a band that is
        # not food-limited.
        if not is_nan(ctx.food_turns) and (value.contains(FOOD_RUNWAY_UNIT) or value.contains(FOOD_UNLIMITED_GLYPH)):
            return BandFoodStatus.hex_for_turns(ctx.food_turns)
    elif key == HudDisclosureVocab.DETAIL_ROW_FODDER:
        # The fodder larder's row, tinted by ITS runway through the same threshold map the Food row
        # uses — one severity rule for both larders, which is what lets the row's own amber `need`
        # clause be retired rather than replaced. Recognized by the SHARED runway spelling, exactly as
        # the food case above is, so a re-worded runway cannot leave this reading a stale tint.
        if not is_nan(ctx.fodder_turns) and (value.contains(FOOD_RUNWAY_UNIT) or value.contains(FOOD_UNLIMITED_GLYPH)):
            return BandFoodStatus.hex_for_turns(ctx.fodder_turns)
    elif key == HudDisclosureVocab.DETAIL_ROW_UPKEEP:
        # The standing material bill's row, tinted by the WORST good's runway through the same
        # threshold map both larders use — one severity rule for every account that can run out, which
        # is what lets a short good take the danger ink without a second grading beside it.
        # Recognized by the SHARED runway spelling, exactly as the two cases above are, so a re-worded
        # runway cannot leave this reading a stale tint.
        if not is_nan(ctx.material_turns) and (value.contains(FOOD_RUNWAY_UNIT) \
                or value.contains(FOOD_UNLIMITED_GLYPH)):
            return BandFoodStatus.hex_for_turns(ctx.material_turns)
        # ⛔ **THE ROAD'S BILL SHARES THIS KEY, AND THAT IS DELIBERATE** (arc #532). One concept —
        # a standing cost in work or goods — carries one word everywhere in the client, so the tile
        # card's road row is labelled `Upkeep` exactly as the band's material bill is, and both
        # arrive here. The band's row is recognized ABOVE by the shared runway spelling and never
        # falls through; the road's carries no runway and no material context, and its own fork
        # answers WARN only on the hazard mark its composer put there — so a band bill that declines
        # the runway tint reads the same plain ink it always did.
        return HudRouteVocab.upkeep_value_hex(value)
    elif key == HudDisclosureVocab.DETAIL_ROW_MORALE:
        # The player band's morale row tints by the morale thresholds.
        if not is_nan(ctx.morale):
            return BandFoodStatus.hex_for_morale(ctx.morale)
    elif key == HudDisclosureVocab.DETAIL_ROW_FAMILY_LIMIT:
        return HudStyle.WARN_HEX if ctx.family_limit_amber else HudStyle.INK_HEX
    elif key == HudDisclosureVocab.DETAIL_ROW_GROWTH:
        # A stopped birth rate is the one reading that is not a percentage: the danger ink, always.
        if value.begins_with(GROWTH_STOPPED_TEXT):
            return HudStyle.DANGER_HEX
        # The band's birth rate as a share of normal, tinted by the fertility buckets. Same
        # ink → amber → red grading as `BandFoodStatus.color_for_output` and for the same reason: normal
        # growth is normal, not a "good", so the top bucket is neutral ink even when the band
        # out-breeds its base rate.
        if not is_nan(ctx.fertility):
            return BandFoodStatus.hex_for_fertility(ctx.fertility)
    elif key == "Habitability":
        # The tile's habitability rating tints by its bucket (green→red).
        return TileHabitability.hex_for_rating(value)
    elif key == HudConst.TILE_SIGHT_KEY:
        # The tile's sight state: live cyan when in sight, dim when only remembered/unknown.
        return sight_value_hex(value)
    elif key == HERD_STOCK_ROW or key == HERD_STOCK_BIOMASS_ROW \
            or key == HudFloraVocab.FORAGING_KEY or key == HudFloraVocab.GRAZING_KEY:
        # ONE phase tint (neutral/amber/red) for every ecology in the game — the herd's own stock row
        # and the tile card's two food-web stock rows, all of which carry their phase INLINE after the
        # stock (`205 / 205 · ⚠ Stressed`) instead of on a standalone `Ecology` row beneath them.
        # `ecology_value_hex` matches the phase WORD wherever it sits in the value, so folding the
        # rows in forked nothing: the styling path is still the single shared one.
        return ecology_value_hex(value)
    elif key == HUSBANDRY_ROW:
        return husbandry_value_hex(value)
    elif key == CULTIVATION_ROW:
        return cultivation_value_hex(value)
    elif key == HudRouteVocab.ROAD_ROW:
        # The road's rung row (arc #532) — the route twin of the two lines above, and the same two
        # readings: signal for a rung being held, amber for one washing out. `HudRouteVocab` owns the
        # fork, keyed on the hazard mark its own composer put there.
        return HudRouteVocab.road_value_hex(value)
    elif key == HudRouteVocab.ROAD_REVERTING_ROW:
        # The road's countdown, tinted by the same fork its `Upkeep` row takes above — they are one
        # state, the countdown rendering only while the bill is short, so they cannot disagree.
        return HudRouteVocab.upkeep_value_hex(value)
    elif key == HudRouteVocab.ROAD_BONUS_ROW:
        # ⛔ **THE PAYOFF ROW, AND IT IS TINTED ON PURPOSE.** It is the only row on the card that
        # states what a standing cost BUYS; left in plain ink beside the amber bill below it, the
        # branch reads as pure cost, which is exactly the *"a tax, not a ladder"* failure the payoff
        # was shipped to prevent. It carries no LABEL — the value already reads as a benefit — so
        # the ink is the only thing marking it out, and it takes no value: the row is emitted solely
        # where the rung buys something.
        return HudRouteVocab.bonus_value_hex()
    elif ctx.deposit_rows.has(key):
        # ⛔ **THE WORKING'S MATERIAL ROW (issue #650), AND IT IS THE ONE ARM KEYED ON MEMBERSHIP
        # RATHER THAN ON A LITERAL** — see `Context.deposit_rows` for why a material row's key cannot
        # be a constant here. The fork itself is the branch's own, keyed on the hazard mark its
        # composer put there rather than on a second reading of the working.
        return HudDepositVocab.deposit_land_value_hex(value)
    elif key == HudBooksVocab.BOOKS_HOVER_KEY:
        # The Food popover's Books row (#1008) is a plain reading; the over-room verdict is the issue card's.
        return HudStyle.INK_DIM_HEX
    elif ctx.warn_rows.has(key):
        return HudStyle.WARN_HEX
    elif key == HudFloraVocab.FIELD_ROW:
        # Plant rung 3 — the patch twin of the Corral row's tint (ink while building, signal once
        # complete). Same shape as Cultivation's; kept its own case because a Field is a different
        # rung with its own badge word, not a Tended Patch at a higher percentage.
        return field_value_hex(value)
    elif key == CORRAL_ROW:
        return corral_value_hex(value)
    elif key == PEN_FEED_ROW:
        # The penned herd's feed row: red while the pen is starving. This is the case the Corral row
        # above used to carry, and it belongs to the row that states the fed fraction.
        return pen_feed_value_hex(value)
    return HudStyle.INK_HEX

## The BBCode a clickable disclosure run OPENS with. Named because it is the needle that tells a
## disclosure rendered as its OWN table row (`detail_bbcode` emits `[cell]` immediately before it)
## from one MERGED into another row's value cell (where a separator precedes it) — a structural
## difference the parsed text cannot show, and the only thing that can catch a tier merge leaking into
## the tier above it.
const DISCLOSURE_URL_OPEN := "[url="
## A non-breaking space: the gap after a row's severity mark (`HudVitalsVocab.MARK_TRAILING_GAP_SPACES` of them).
const MARK_GAP_FILL := "\u00A0"

## **THE SAME CLICKABLE RUN, FOR A ROW MERGED INTO ANOTHER ROW'S VALUE CELL.** A merged row is still a
## disclosure — the vitals block is ONE `RichTextLabel`, so both `[url]` metas live on the same label
## and both popovers keep working — and it must wear the identical label + caret + tint a standalone
## row wears, so this delegates rather than re-spelling the run. `""` when the row registered no
## disclosure, which is the caller's cue to state the label plainly.
static func inline_disclosure_label(key: String, ctx: Context) -> String:
    if ctx == null or not ctx.disclosures.has(key):
        return ""
    return _key_cell(key, ctx)

## A disclosure row (Food/Morale) renders its key as a clickable `[url]` + ▸/▾ caret, which opens its
## breakdown in the shared POPOVER via `meta_clicked` → `DisclosureController` (never inline — see the
## BREAKDOWN_* consts). The caret is ▾ only while THIS row's popover is up. A CONCERNING row wears the
## caret in WARN rather than SIGNAL: the breakdown no longer opens itself, so the invitation to read
## it has to be visible.
static func _key_cell(key: String, ctx: Context) -> String:
    var st: Dictionary = ctx.disclosures.get(key, {})
    # **THE ROW'S SEVERITY MARK** (#1008): after the label's own run, so the two never nest. With a
    # disclosure it is a SIBLING url run carrying the same toggle meta (a click on the mark opens the
    # popover too); without one it is plain.
    var mark: Dictionary = ctx.row_marks.get(key, st.get("mark", {}))
    var mark_run := ""
    if not mark.is_empty():
        mark_run = " " + VitalsIssues.mark_bbcode(mark)
        if not st.is_empty():
            mark_run = " " + DISCLOSURE_URL_OPEN + "%s%s]%s[/url]" % [
                HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX, String(st.get("key", "")),
                VitalsIssues.mark_bbcode(mark)]
        # A real gap AFTER the mark (outside the url), so a count never abuts the value cell.
        mark_run += MARK_GAP_FILL.repeat(HudVitalsVocab.MARK_TRAILING_GAP_SPACES)
    if st.is_empty():
        return "[color=#%s]%s[/color]%s" % [HudStyle.INK_DIM_HEX, key, mark_run]
    var caret := BREAKDOWN_CARET_OPEN if bool(st.get("open", false)) else BREAKDOWN_CARET_CLOSED
    # A marked row's caret is SIGNAL: the mark is the concern signal now.
    var caret_hex := HudStyle.WARN_HEX if bool(st.get("concerning", false)) and mark.is_empty() \
        else HudStyle.SIGNAL_HEX
    return DISCLOSURE_URL_OPEN + "%s%s][color=#%s][u]%s %s[/u][/color][/url]%s" % [
        HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX, String(st.get("key", "")),
        caret_hex, key, caret, mark_run,
    ]

## Split a "Key: value" data line into [key, value]; returns [] for sentence lines (trailing period),
## long keys, or non-matching text so those stay full-width rather than becoming a lopsided table row.
static func _split_kv(line: String) -> Array:
    if line.ends_with("."):
        return []
    # The recovery-guidance line reads as a dim sentence, not a lopsided table row.
    if line.begins_with(RECOVERY_GUIDANCE_GLYPH):
        return []
    var idx := line.find(DETAIL_KV_SEPARATOR)
    if idx <= 0:
        return []
    var key := line.substr(0, idx)
    if key.length() > DETAIL_KEY_MAX_LENGTH:
        return []
    var value := line.substr(idx + DETAIL_KV_SEPARATOR.length())
    if value.strip_edges() == "":
        return []
    return [key, value]


# =====================================================================================
#  ROW LABELS + THEIR VALUE TINTS
#  Each pair is "how the row READS" beside "what colour that reading is", so a label tweak and its
#  tint guard can never drift apart.
# =====================================================================================

## **IS THIS GROUND A GATHERING SITE — i.e. can anyone work it at all?** The sim's plant rungs 1–3
## all carry `requires_gathering_site` (`intensification_ladder.json`), so this one predicate answers
## whether Forage, Cultivate and Sow are available here, and therefore whether the card may speak in
## the human-food vocabulary at all.
##
## **Gated on the module KEY, never its label** — a tile with no site still ships the label `"None"`,
## which would read as a site called "None". Same test `SelectionCardController._land_row_meta` uses
## for its `No forage` meta and `DrawerComposeController._forage_compose_available` for the Assign
## button; it lives here so the three cannot drift, which is exactly how issue #464 happened — the
## drawer rendered a full stand on ground the other two had already declared unworkable.
##
## **The wire only ever carries the curated sites** (`foodModules` ← `FoodSiteRegistry`), so presence
## IS the answer; there is no "has a module but is not a site" case to distinguish client-side.
static func tile_is_gathering_site(tile_info: Dictionary) -> bool:
    return String(tile_info.get("food_module", "")).strip_edges() != ""

## **CAN A CREW WORK THIS GROUND?** A gathering site, OR ground the server's own verdict lets a source be
## placed on now (`RungQuotes.placement_admitted`: a placing rung stands there, or its `site_refusal` is
## empty -- which is how a lesson like Worked Land opens ground that is not a gathering site).
##
## **THE CLIENT DECIDES NO SITE RULE HERE.** Whether a tile is thin, dry or off the sites is the sim's
## to say and arrives as the quote's `site_refusal`; this reads that verdict and nothing else. It is the
## one predicate the land row, the card's forage block and the compose sheet's availability share, so
## the three cannot disagree about whether this ground can be worked.
static func tile_is_workable(tile_info: Dictionary) -> bool:
    return tile_is_gathering_site(tile_info) \
        or RungQuotes.placement_admitted(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)

## **DOES A CREW HERE HAVE TO NAME A CROP?** Ground that is not a gathering site, which the server admits
## a placing rung on: the only assignment it takes there is a farm-raising one, so the sheet sends a crop
## and offers no plain gather. `""` where a plain gather is allowed (a gathering site, or a patch that
## already stands at the placing rung).
static func offsite_crop_verb(tile_info: Dictionary) -> String:
    if tile_is_gathering_site(tile_info):
        return ""
    return RungQuotes.offsite_placing_verb(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)

## The placing rung's own name, lowercased (`farm`), for the off-site sheet's words; `""` where
## `offsite_crop_verb` is.
static func offsite_crop_label(tile_info: Dictionary) -> String:
    if offsite_crop_verb(tile_info) == "":
        return ""
    return RungQuotes.name_of(RungQuotes.offsite_placing_quote(
        tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)).to_lower()

## **THE `Farming` ROW'S VALUE, FOR GROUND A LESSON WOULD OPEN**, `""` unless it is USEFUL: the server
## answered `needs_lesson` for a placing rung AND this people can already raise that rung today -- the
## rung's own gate (the catalog's `unlock_knowledge` on the quote) is met in `knowledge`
## (`{knowledge_id: progress}`), so working one would really teach the lesson. Before that the row is
## absent: it would tell a people that cannot farm anywhere yet to go and farm. It names the lesson alone
## (off the roster, `labels`): the people already farm, so the row says only what they still lack, and the
## hover says what teaches it.
static func site_lesson_line(tile_info: Dictionary, labels: Dictionary, knowledge: Dictionary) -> String:
    var parts := _site_lesson_parts(tile_info, labels, knowledge)
    if parts.is_empty():
        return ""
    return HudFloraVocab.SITE_LESSON_FORMAT % String(parts["lesson"])

## The row's hover, `""` exactly where the row is absent.
static func site_lesson_tooltip(tile_info: Dictionary, labels: Dictionary, knowledge: Dictionary) -> String:
    var parts := _site_lesson_parts(tile_info, labels, knowledge)
    if parts.is_empty():
        return ""
    if String(parts["teacher"]) == "":
        return HudFloraVocab.SITE_LESSON_TOOLTIP_BARE
    return HudFloraVocab.SITE_LESSON_TOOLTIP_FORMAT % [String(parts["teacher"]), String(parts["lesson"])]

static func _site_lesson_parts(tile_info: Dictionary, labels: Dictionary, knowledge: Dictionary) -> Dictionary:
    var prefix: String = HudComposeVocab.FORAGE_FORECAST_PREFIX
    var lesson := RungQuotes.lesson_to_place(tile_info, prefix)
    if lesson == "":
        return {}
    if RungGates.knowledge_gate_unmet(RungQuotes.lesson_placing_quote(tile_info, prefix), knowledge):
        return {}
    return {
        "lesson": String(labels.get(lesson, lesson.capitalize())),
        "teacher": RungQuotes.rung_teaching(tile_info, prefix, lesson).to_lower(),
    }

## **THE ONE ANSWER TO "WHAT FORAGE CAPACITY DOES THIS CARD SHOW"** — the patch's live ceiling where
## the player can see it, the tile's own ground `K` where they only remember it. `0.0` where the
## ground carries no patch at all, which is every caller's "print no row" test.
##
## **The two keys are not interchangeable and the pick is the fog rule** (`MapView.FOW_DISCOVERED_HIDDEN_KEYS`
## header). `patch_carrying_capacity` is the tile's `K` times the interpolated `field_capacity_gain`,
## so it carries the ladder position and is REDACTED on a Discovered hex; `patch_tile_capacity` is
## terrain and survives. Presence therefore IS the visibility here — a card that gets the ceiling is
## looking at the patch, one that does not falls back to the ground beneath it.
##
## **NOBODY ELSE MAY WRITE THIS `or`.** The stock row and the basket's capacity guard both need it,
## one level apart, and two sites answering one question is precisely how this card ends up stating a
## ceiling its own decomposition disagrees with. It is a ROW reader only: the harvest-floor arithmetic
## takes `patch_carrying_capacity` straight, because a floor is a fraction of the stand ACTUALLY
## standing here and that instrument does not render on a hex the player cannot see.
static func patch_capacity(tile_info: Dictionary) -> float:
    if tile_info.has("patch_carrying_capacity"):
        return float(tile_info["patch_carrying_capacity"])
    return float(tile_info.get("patch_tile_capacity", 0.0))

## In-sight reads LIVE, both unseen states read remembered. The one test behind both the row's BBCode
## hex and the chip's Color, so the two forms cannot drift apart.
static func sight_is_live(value: String) -> bool:
    return value == HudConst.TILE_SIGHT_ACTIVE

## Value tint for the Sight row: in-sight reads live (SIGNAL cyan — the HUD's "this is current"
## color), while both unseen states read dim (INK_DIM). The row states what you KNOW, not what is
## wrong, so it never borrows the WARN/DANGER palette.
static func sight_value_hex(value: String) -> String:
    return HudStyle.SIGNAL_HEX if sight_is_live(value) else HudStyle.INK_DIM_HEX

## Player-facing label for a herd's / patch's / pasture's ecology phase. Stressed/Collapsing carry a
## warning glyph; `detail_bbcode` additionally tints the value (see `ecology_value_hex`).
static func ecology_phase_label(phase: String) -> String:
    match phase:
        "collapsing":
            return "⚠ Collapsing"
        "stressed":
            return "⚠ Stressed"
        "thriving":
            return "Thriving"
        _:
            return phase.capitalize()

## BBCode hex for an "Ecology" value: red for a collapsing group, amber for stressed, normal ink
## otherwise. Matched on the lowercased phase stems ("collaps"/"stress" from `EcologyPhase::as_str`)
## so tinting survives glyph/capitalization tweaks to the label.
static func ecology_value_hex(value: String) -> String:
    var normalized := value.to_lower()
    if normalized.contains("collaps"):
        return HudStyle.DANGER_HEX
    if normalized.contains("stress"):
        return HudStyle.WARN_HEX
    return HudStyle.INK_HEX

## The same phase as a green/amber/red TIER COLOR, for a surface that paints rather than tints text:
## the roster's vitality dot and the harvest-floor chart's standing-stock band. It differs from
## `ecology_value_hex` in exactly one place and deliberately — a healthy phase reads HEALTHY here
## (a dot/band says "how is it doing?") where a detail VALUE reads plain ink (nothing is wrong).
static func ecology_tier_color(phase: String) -> Color:
    var normalized := phase.strip_edges().to_lower()
    if normalized.contains("collaps"):
        return HudStyle.DANGER
    if normalized.contains("stress"):
        return HudStyle.WARN
    return HudStyle.HEALTHY

## Append the Predators combat-component rows (Attack / Defense / Fights back / Aggressive) plus the
## compact derived-danger summary. Attack + Defense are open-ended, so their bars normalize against
## the max across the KNOWN herds, Elevation-style — a herd reads relative to the roster, and falls
## back to a full bar if it IS the reference (no other herds, or it holds the max). Ferocity +
## Aggression are native 0..1 → bar + %, using the readable behaviour labels the player parses.
##
## `world_herds` is THREADED IN rather than reached for: this layer holds no snapshot state, so the
## roster it normalizes against must be the caller's (`HudBandLaborState.world_herds()` today).
static func append_danger_component_lines(lines: Array[String], herd_data: Dictionary, world_herds: Array) -> void:
    var attack := float(herd_data.get("attack", 0.0))
    var defense := float(herd_data.get("defense", 0.0))
    var ferocity := clampf(float(herd_data.get("ferocity", 0.0)), 0.0, 1.0)
    var aggression := clampf(float(herd_data.get("aggression", 0.0)), 0.0, 1.0)
    # Defense LEADS and stands flat: it is not in either product below. See `DANGER_COMPONENT_INDENT`.
    lines.append("%s: %s" % [DANGER_DEFENSE_ROW, _danger_open_row(defense, "defense", world_herds)])
    # THE ANSWER, THEN ITS WORKING. The derived line used to sit LAST, under four rows of equal
    # weight, so a card stated four inputs and a conclusion in one undifferentiated column. Leading
    # with it and indenting its factors also makes the arithmetic nearly readable off the page: attack
    # is in both terms, and the other two split them.
    lines.append("%s: %s" % [DANGER_DERIVED_ROW, DANGER_DERIVED_FORMAT % [
        _format_danger_scalar(attack * ferocity), _format_danger_scalar(attack * aggression),
    ]])
    lines.append("%s%s: %s" % [DANGER_COMPONENT_INDENT, DANGER_ATTACK_ROW,
        _danger_open_row(attack, "attack", world_herds)])
    lines.append("%s%s: %s" % [DANGER_COMPONENT_INDENT, DANGER_FEROCITY_ROW,
        _danger_unit_row(ferocity)])
    lines.append("%s%s: %s" % [DANGER_COMPONENT_INDENT, DANGER_AGGRESSION_ROW,
        _danger_unit_row(aggression)])

## An OPEN-ENDED component (attack/defense): a bar relative to the roster max + the raw value. The bar
## normalizes against the biggest value of that component across `world_herds`; with no reference (max
## 0 / no herds) it degrades to the bare value with no bar, since a lone herd has nothing to compare to.
static func _danger_open_row(value: float, key: String, world_herds: Array) -> String:
    var reference := _world_herd_component_max(key, world_herds)
    var raw := _format_danger_scalar(value)
    if reference <= 0.0:
        return raw
    return "%s %s" % [HudFormat.meter_bar(value / reference * 100.0, DANGER_BAR_CELLS), raw]

## A NATIVE 0..1 component (ferocity/aggression): a bar + percent.
static func _danger_unit_row(value: float) -> String:
    return "%s %d%%" % [
        HudFormat.meter_bar(value * HudConst.PROGRESS_PERCENT_SCALE, DANGER_BAR_CELLS),
        int(round(value * HudConst.PROGRESS_PERCENT_SCALE)),
    ]

## The largest value of an open-ended combat component across the known herds — the reference the
## Attack/Defense bars normalize against (the Elevation-view idiom for an unbounded field).
static func _world_herd_component_max(key: String, world_herds: Array) -> float:
    var reference := 0.0
    for herd in world_herds:
        if herd is Dictionary:
            reference = maxf(reference, float((herd as Dictionary).get(key, 0.0)))
    return reference

## Format a combat scalar for display: whole numbers bare (`8`), fractions to one decimal (`0.5`),
## trailing zero stripped — the components read against the human-strength anchor of 1.0.
static func _format_danger_scalar(value: float) -> String:
    if is_equal_approx(value, round(value)):
        return "%d" % int(round(value))
    return String.num(value, 1)

## Tile-count label for a herd's grazing range from its hex radius — "the ground this herd grazes".
## The hex-disk count `1 + 3r(r+1)`: radius 0 → 1 tile (small game, its own hex), 1 → 7, 2 → 19. Same
## count the map ring draws, so the readout and the ring can never disagree. Singular for a lone tile.
static func graze_range_label(range_radius: int) -> String:
    var tiles := 1 + 3 * range_radius * (range_radius + 1)
    if tiles == 1:
        return "1 tile"
    return "%d tiles" % tiles


## **THE RUNG ROW'S WHOLE VALUE — one composer, four rungs, both webs** (issue #545). The tile card's
## plant rungs and the herd drawer's animal ones render through this and nothing else, so a rung's
## state cannot be worded one way on a patch and another on a herd.
##
## **IT IS ONE ROW, AND THAT IS THE POINT.** A rung used to cost four lines here — the meter in work
## units, an indented turn estimate, a `Keepers` head count and a `Keeping` sentence — and the last
## two were reported from play as unreadable: both existed to say *there is nothing to do*, and both
## said the same number twice. What a glance wants is how long, or how much is at stake.
##
## **THE ABSENCE OF A HAZARD IS NOW THE ONLY SIGNAL THAT THINGS ARE FINE**, so every failure state
## below carries `RUNG_HAZARD_GLYPH` and none may render bare. Four of them, in the order they are
## tested:
##
## | state | reads | why it is not the one above it |
## |---|---|---|
## | built | `🌾 Tended 100%` (+ `⚠` when the keeping is short) | achievement is the stamped retention bar, not the meter's fullness |
## | declared, nobody on it, nothing banked | `⚠ Not started — no builders assigned` | there is no meter to state — `0 / 50 (0%)` is that zero written three ways |
## | **work banked, nobody on it, keeping COVERS it** | **`Held at 42%` — NO MARK, NEUTRAL INK** | **it is a player's decision, not a failure** |
## | banked work on a rung that is NOT the one in flight | `Held at 42%`, or `⚠ Reverting 42%` if the keeping is short | the source's ONE countdown is about the OTHER rung |
## | a crew on it banking exactly the ROT | `⚠ ∞ turns (42%)` | somebody IS on it and their turn is being wasted; the remedy is MORE of them |
## | under the rot, staffed or not | `⚠ ∞ turns, losing ground (42%)` | work already bought is going back — so it is RED, not amber |
## | the builders standing on it, its gate refusing | `⚠ Blocked 42% — your builders are held here` | the whole QUEUE is stuck, not just this rung, and the remedy is off the build line entirely (`build_blocked_lines`) |
## | staffed, and nothing accrues anyway | `⚠ Stalled 42%` | a gate or an empty escapement room, which no crew size fixes |
## | otherwise | `≈11 turns (42%)` | the healthy reading, and the only one with no mark |
##
## **THE HELD ROW IS THE ONE STATE HERE THAT IS NOT A FAILURE, AND THAT IS WHY IT MATTERS**
## (`docs/plan_standing_upkeep.md` §4.6a). Parking a half-built improvement — take the builders off a
## Cultivate at 50%, leave the keeping staffed — holds it there indefinitely, and marking it teaches
## the player to ignore the mark, which costs every other row above its meaning. It says `Held` in
## WORDS rather than `∞ turns`, because `∞` is a statement about a crew and there is no crew here.
##
## **IT REPLACED `⚠ Reverting 42%` ON THE RUNG IN FLIGHT.** That row fired on *work banked and nobody
## on it* — a client-side inference that a parked meter must be bleeding, true only while an unbuilt
## rung was billed to its build crew. The wire answers it now for the meter it is about (`-2` held,
## `-3` losing), so the rotting row covers the half that really is a loss and this covers the half that
## is not. **`build_crew` is not a second opinion about that**: it is the one fact `BUILD_METER_HOLDS`
## cannot carry, and it chooses only between two wordings of one sentinel.
##
## > #### ⛔ THE COUNTDOWN IS PER SOURCE AND THE CARD HAS TWO ROWS
## >
## > `buildTurnsRemaining` describes **one** rung — whichever `build_verb` names — and so does
## > `meterRotPerTurn`, and the two need not even be the same rung: a Cultivate abandoned at 60% with a
## > `Sow` declared over it puts the ROT on the Cultivate and the COUNTDOWN on the Field. A row that is
## > not the rung in flight therefore has no countdown of its own, and printing the source's would put
## > the Field's `≈30 turns` on a Cultivation meter nobody is touching — **reported by review, and the
## > same routing mistake the built row's `⚠` had**.
## >
## > So such a row states what it IS rather than a number that is not its own: `Held at 42%` where the
## > keeping covers it, and **`RUNG_REVERTING_FORMAT`'s `⚠ Reverting 42%` where it does not**. That
## > format was retired with the client-side sliding inference and had to come back for exactly this:
## > the sim's `-3` replaced it **for the at-risk meter only**, and nothing replaced it for the other
## > row. The fork is `rung_is_at_risk` — a published shortfall in EITHER currency, routed through
## > `at_risk_rung` — which is the same seam the built row's mark uses and derives no number of its own.
## >
## > **`declared_rung` is a STRING rather than the bool it replaced** so both facts a row needs come
## > from one place: *is this the rung the player declared* (the unstarted row) and *is this the rung
## > in flight* (`build_verb`'s own answer, which honours a declaration only at a zero meter). Two
## > separately-passed bools could disagree; one string cannot.
##
## **`built` IS THE STANDING'S VERDICT, NEVER `progress >= 1`.** The caller passes what the source
## STANDS on; this row never reconstructs it from the float. The two now agree by construction — the
## sim publishes a held rung's meter as exactly full — and that is precisely why the float must not be
## the test: an equality against `1.0` is a reading of arithmetic, and it was one ULP of `f32` that
## made a finished Field publish `0.99999994` and read as 99%.
##
## ⛔ **RETIRED JUSTIFICATION — *"the two genuinely differ: a rung eroded to 92% is still tended AND
## is being repaired"*.** A rung short of its cost is a rung the source no longer holds; the decay
## re-derives the standing on the same call that moves the position, so the erosion story is told on
## the rung ABOVE the one being stood on, never on a built row wearing a partial number.
##
## **THE BUILT ROW'S `⚠` IS ROUTED TO THE AT-RISK RUNG, NOT PAINTED ON EVERY BUILT ONE** (§4.6a).
## The shortfalls answer for the SOURCE — one pool, one work shortfall, one stamped material bill —
## and `rung_is_at_risk` is what puts that answer on the row it belongs to: **only one meter on a
## source is ever at risk**, the newest one carrying work, which is what both published shortfalls are
## resolved through (`SourceForecast.at_risk_rung`). A patch mid-Sow is billed for the FIELD, so a mark
## on the tended row beneath would point the player at ground that is fine.
##
## `built_label` is the rung's own badge, glyph included, and is the caller's because one of them
## forks on something no rung shares — a penned herd that is starving states that instead.
static func rung_row_value(src: Dictionary, prefix: String, improvement: String, kind: String,
        built_label: String, built: bool, progress: float, build_crew: int,
        declared_rung: String) -> String:
    var percent := HudFormat.progress_percent(progress)
    if built:
        var face := HudSelectionVocab.RUNG_BUILT_FORMAT % [built_label, percent]
        if rung_is_at_risk(src, prefix, kind, improvement):
            # **A BARE `⚠` WAS A MARK WITH NO WORD, and the three lines that used to explain it are
            # gone** (the `At risk:` retirement above). So the state joins the meter: `slipping` on the
            # plant web, `drifting` on the animal one — the two webs' own consequence, in the same
            # words the work board's note has always used, and a STATE rather than a sentence because
            # the sentence is the row's hover.
            return HudSelectionVocab.RUNG_UNDER_KEPT_FORMAT % [face,
                HudSelectionVocab.RUNG_HAZARD_GLYPH, rung_under_kept_word(kind)]
        return face
    if declared_rung == improvement and progress <= BUILD_METER_EMPTY:
        return BUILD_UNSTARTED_VALUE
    # **A ROW THAT IS NOT THE RUNG IN FLIGHT MAY NOT PRINT THE COUNTDOWN**, because there is exactly
    # ONE of those per source and the card has two rows. See the note above.
    if SourceForecast.build_verb(src, prefix, kind, declared_rung) != improvement:
        if rung_is_at_risk(src, prefix, kind, improvement):
            return HudSelectionVocab.RUNG_REVERTING_FORMAT % [
                HudSelectionVocab.RUNG_HAZARD_GLYPH, percent]
        return HudSelectionVocab.RUNG_HELD_FORMAT % percent
    return unqueued_rung_value(src, prefix, kind, improvement, percent,
        build_countdown_value(SourceForecast.build_turns_remaining(src, prefix),
            build_crew, percent, SourceForecast.build_is_declared(src, prefix)))

## **THE UNQUEUED RUNG'S MARK, WHERE IT IS EARNED.** `value` is the countdown face; on the unqueued
## state it is swapped for the rotting twin when the source's meter is losing work AND that meter is
## this rung's (`at_risk_rung`, newest first — the rung the published rot is about). Every other value
## passes through. The rot is the sim's (`meterRotPerTurn`), never derived here.
static func unqueued_rung_value(src: Dictionary, prefix: String, kind: String, improvement: String,
        percent: int, value: String) -> String:
    if value != HudSelectionVocab.RUNG_UNQUEUED_FORMAT % percent:
        return value
    if SourceForecast.meter_rot_per_turn(src, prefix) <= SourceForecast.NO_METER_ROT \
            or SourceForecast.at_risk_rung(src, prefix, kind) != improvement:
        return value
    return HudSelectionVocab.RUNG_UNQUEUED_ROTTING_FORMAT % [HudSelectionVocab.RUNG_HAZARD_GLYPH,
        percent, HudSelectionVocab.RUNG_ROTTING_PHRASE]

## **THE BADGE OF ONE RUNG, BY ITS IMPROVEMENT KEY** — the four `*_built_label` helpers behind one
## lookup, so a caller holding a rung key rather than a row can ask for its face without re-spelling
## the fork. `""` for `IMPROVEMENT_NONE` and for any verb that builds no rung.
##
## **THEY STAY SEPARATE FUNCTIONS.** Each is called by name from the row that owns it and each carries
## its own note (`corral_built_label`'s records that it stopped speaking for the feed); this is a
## dispatcher over them, not a replacement.
static func rung_built_label(improvement: String, src: Dictionary = {},
        prefix: String = "") -> String:
    match improvement:
        SourceForecast.IMPROVEMENT_CULTIVATE:
            return cultivation_built_label()
        SourceForecast.IMPROVEMENT_SOW:
            return field_built_label()
        SourceForecast.IMPROVEMENT_TAME:
            return husbandry_built_label()
        SourceForecast.IMPROVEMENT_CORRAL:
            return corral_built_label()
    if improvement == SourceForecast.IMPROVEMENT_NONE:
        return ""
    # A rung the hand-written badges do not know reads as the catalog's own name behind a plain mark.
    return "%s %s" % [GENERIC_RUNG_GLYPH, rung_badge_word(improvement, src, prefix)]

## The mark a rung with no hand-written badge wears.
const GENERIC_RUNG_GLYPH := FoodIcons.GENERIC_POLICY

## **THE FACE OF THE RUNG A SOURCE STANDS ON — `▦ Field 100%`, `🐄 Corralled 100%`, and the hazard
## states with them** (`docs/plan_standing_upkeep.md` §4.9 item 12c). `""` on a source standing on its
## branch's floor, which is every wild patch and every wild herd.
##
## ⛔ **IT COMPOSES NOTHING ITSELF — it ASKS `rung_row_value`.** The work inspector's head line and the
## tile card's rung row state the same verdict about the same rung, and two producers of one verdict is
## the failure this client has shipped twice (`tile_meter_stalled`'s note, where the sheet said *held*
## and the card said `⚠ Stalled`). Routing through that one fork is what makes it impossible for the
## strip and the card to word a rung differently — the hazard mark, `slipping`/`drifting`, `Lapsed`,
## `Held`, `Reverting` and the floored percent all arrive already decided.
##
## **`built` IS TRUE BY CONSTRUCTION HERE**, because standing on a rung is what being built means; the
## caller does not get to say otherwise, which is what keeps this from becoming a second answer to
## `rung_row_value`'s own `built`-vs-`progress >= 1` distinction.
##
## **A METER THE WIRE DOES NOT STATE READS FULL, NOT ZERO.** `improvement_progress` answers `0.0` for
## an unstated key — indistinguishable from a meter eroded to nothing — and a built corral states no
## meter at all, which is why the tile card's own built-corral row passes `CORRAL_PROGRESS_COMPLETE` by
## hand. The `> BUILD_METER_UNSTARTED` test is what separates the two: a stated meter is the erosion
## story (`🌾 Tended 92%`) and an unstated one is simply complete. (It was inherited from the
## retired `SourceForecast.rung_needs_repair`; the distinction outlived that test, which asked whether
## a full meter and a held rung could disagree — they cannot.)
## **IT TAKES NO `declared_rung` AND NO `build_crew`, and that is a statement about `rung_row_value`
## rather than an omission.** Both are countdown terms, and a rung that is STANDING never reaches the
## countdown: `built` returns on the first branch. Accepting them would advertise a dependency this
## face does not have and invite a caller to pass a rung in flight, which is the other row's story.
static func standing_rung_face(src: Dictionary, prefix: String, kind: String) -> String:
    var improvement := SourceForecast.standing_improvement(src, prefix)
    var label := rung_built_label(improvement, src, prefix)
    if label == "":
        return ""
    var progress := SourceForecast.improvement_progress(src, prefix, improvement)
    if progress <= SourceForecast.BUILD_METER_UNSTARTED:
        progress = SourceForecast.BUILD_METER_FULL
    return rung_row_value(src, prefix, improvement, kind, label, true, progress,
        SourceForecast.BUILD_CREW_NONE, SourceForecast.IMPROVEMENT_NONE)

## ⛔ **IT TAKES THE COMPOSED VALUE, NEVER THE SOURCE, so the verdict is reached exactly once.**
## `build_sentinel_value` already forked on the countdown, the meter and the declaration; a hover that
## asked those three questions again would be a second producer for one state, which is the defect
## this family has shipped twice (`tile_meter_stalled`'s note, where the sheet said *held* and the
## card said `⚠ Stalled`). The row's own word is the seam — the same shape `rung_value_hex` uses to
## pick its ink off `RUNG_ROTTING_PHRASE`.
##
## **THE UNQUEUED ROW'S OWN SENTENCE, on the hover of the row carrying a rung nobody is building.**
## `99% built · not queued` is short and the state needs three facts — what the state IS,
## that the banked work survives, and the one click that resumes it — so the words go where there is
## room for them (`lapsed_hover_text`, which names no CAUSE).
##
## **IT IS REGISTERED BEFORE `note_under_kept_hover` SO THE KEEPING WINS WHERE BOTH APPLY.** A rung
## can be lapsed and under-kept at once, and then the shortfall is the more urgent remedy: re-queuing
## a job whose keeping is unpaid buys the player a second lapse.
##
## Silent on every value that is not lapsed, and silent for a caller passing no context.
static func note_lapsed_hover(ctx: Context, row_key: String, value: String,
        progress: float = SourceForecast.BUILD_METER_UNSTARTED, rot: float = SourceForecast.NO_METER_ROT) -> void:
    if ctx == null or not value.contains(HudSelectionVocab.RUNG_UNQUEUED_PHRASE):
        return
    ctx.row_tooltips[row_key] = lapsed_hover_text(progress,
        value.contains(HudSelectionVocab.RUNG_ROTTING_PHRASE), rot)

## The unqueued rung's hover, two lines: `99% built · not queued` (plus ` · losing 0.5/turn` while the
## meter is rotting and the source publishes its rot) over `Fix: re-queue from Work row`.
static func lapsed_hover_text(progress: float, rotting: bool, rot: float) -> String:
    var first := HudSelectionVocab.RUNG_UNQUEUED_TOOLTIP_FORMAT % HudFormat.progress_percent(progress)
    if rotting and rot >= SourceForecast.MATERIAL_FLOW_MIN:
        first += HudSelectionVocab.RUNG_UNQUEUED_ROTTING_CLAUSE_FORMAT % rot
    return first + SourceForecast.TOOLTIP_LINE_SEPARATOR + HudSelectionVocab.RUNG_UNQUEUED_FIX_LINE

## **THE REMEDY, ON THE HOVER OF THE ROW THAT IS SLIPPING** — the whole of what replaced the `At risk:`
## row and its indented instruction. Registers `HudWorkVocab.under_kept_tooltip_for_source` against the
## rung row's own key and NOTHING else: no shortfall, no countdown, because a card cannot act on either
## (the work board takes the countdown — see that producer's flag).
##
## Silent on a rung whose keeping is paid, which is every rung on every calm card in the game, and
## silent for a caller that passes no context — so a host that renders these lines without one gets
## exactly the BBCode it always did.
static func note_under_kept_hover(ctx: Context, row_key: String, src: Dictionary, prefix: String,
        kind: String, improvement: String) -> void:
    if ctx == null or not rung_is_at_risk(src, prefix, kind, improvement):
        return
    # ⛔ **THE GOOD-SHORTFALL SENTENCE IS THE WORK BOARD'S AND IS NOT SERVED HERE**
    # (`docs/plan_standing_upkeep.md` §4.9 item 12c). This hover passed
    # `rung_material_short_note(src, prefix, kind)` as a second argument, on the reasoning that *"the
    # remedy differs in kind, so the sentence must: no staffing stepper mends a fence with no
    # hurdles"* — true, and an argument for stating it where it can be acted on. §4.7 already settled
    # where that is: it pulled the `At risk:` block off this card for being *"way too wordy"* and kept
    # the countdown on the work board **and nowhere else**, because *"the board is where staffing is
    # decided this turn … on the tile card it is a number you cannot act on."* Item 12 shipped the
    # sentence to both entry points and regressed against that. The card keeps the ⚠ and the short
    # state word `rung_row_value` already draws; what a player presses against a scarce good is the
    # row's `SourcePriority` rank, which lives in the work row's own strip.
    ctx.row_tooltips[row_key] = HudWorkVocab.under_kept_tooltip_for_source(kind)

## ⛔ **THE CARD'S ⚠ IS GATED ON BOTH CURRENCIES, and reading only the work account hid half of it.**
## `SourceForecast.rung_is_under_kept` answers about HANDS — `crew > 0` and a work shortfall over
## `UPKEEP_WORK_MIN` — so a corralled herd whose keepers are paid in full and whose hurdles are not
## came back `false`: no `⚠` on the rung row, no hover, and nothing on the card saying the pen was
## being lost. `BandPanelController._work_source_models` had already taken the disjunction
## (`at_risk = under_kept or material_note != ""`) for the work board's row, so the two surfaces
## stated opposite things about one source.
##
## **The two currencies are billed and judged SEPARATELY** — the wire's own rule — but one shortfall
## of EITHER kind trips the same grace and drives the same decay, so it earns the same mark. The
## material arm is routed to `at_risk_rung` exactly as the work arm is: a source publishes ONE stamped
## material bill and can carry two meters, so the rung that owns the work shortfall owns the good
## shortfall too.
static func rung_is_at_risk(src: Dictionary, prefix: String, kind: String,
        improvement: String) -> bool:
    if SourceForecast.at_risk_rung(src, prefix, kind) != improvement:
        return false
    return SourceForecast.is_under_kept(src, prefix) \
        or rung_material_is_short(src, prefix)

## **IS THIS SOURCE SHORT OF A GOOD** — the card's own material arm, off the SOURCE's published pair
## rather than a labor row's copy, because a card has no assignment in hand. `false` on every rung that
## eats no material.
##
## ⛔ **IT WAS `rung_material_short_note(src, prefix, kind)`, A SENTENCE THE GATE TESTED FOR
## EMPTINESS**, described as *"BOTH the gate above and the clause the hover carries"*. The hover
## stopped carrying it (§4.9 item 12c — see `note_under_kept_hover`), and a gate that composes prose in
## order to ask a yes/no question is the coupling that would hold the retired readout in place. The
## MARK is what survives, and it must: `rung_is_at_risk`'s own ⛔ records that reading only the work
## account left a pen whose hurdles had run out wearing no `⚠` at all while the work board's row
## already said it was being lost.
static func rung_material_is_short(src: Dictionary, prefix: String) -> bool:
    return HudWorkVocab.has_material_shortfall(
        SourceForecast.upkeep_material_demand(src, prefix),
        SourceForecast.upkeep_material_supplied(src, prefix))

## **WHAT TAMING IS BUYING, ON THE HUSBANDRY ROW ITSELF** — the ceiling, the best breeding rate and the
## sustainable yield, the three things a rung on this ladder actually moves.
##
## **IT BELONGS HERE AND NOT ON THE ASSIGN-HERDERS SHEET.** That panel answers *how many hands, at what
## floor, for what this turn*; what the LADDER buys is a property of the herd, true whether or not
## anybody is composing an assignment against it, and the sheet's Work zone has neither the height nor
## the width to carry three more readings. Collapsed into the row's hover it costs the card nothing.
##
## **ALL THREE CLIMB WHILE THE TAME RUNS**, which is the point of stating them together: the take falls
## during a build because the floor beneath it is rising, and a player reading the take alone reads
## that as the herd being poor. The rising CLAUSE is stated only while `buildTurnsRemaining` says the
## climb is under way; no magnitude, the wire publishing no next-turn capacity to quote.
##
## `""` — and no hover — for a herd whose curve or body the wire did not describe, which is the same
## silence every other derived reading on this card keeps.
const HUSBANDRY_PAYOFF_HEADING := "What taming is buying"
const HUSBANDRY_PAYOFF_CEILING_FORMAT := "Ceiling %s"
## **THE BREEDING LINE IS A RATE, AND IT IS ROUNDED AS ONE** (`DetailFormat.animal_rate_face`), which
## is what the two `%s` are: the fractional head count and the species. It read
## `HUSBANDRY_PAYOFF_BREEDING_FORMAT % SourceForecast.stock_face(...)` and was wrong twice over —
## `stock_face` carries its own `≈`, so every herd this hover has ever appeared on rendered
## `Breeds back up to ≈≈3 Red Deer a turn`; and `stock_face` floors the count at one body, which is
## right for a STANDING herd and a lie about a per-turn curve (a mammoth on a range peaking at 50
## biomass a turn read `≈1 Mammoth`, eight times the truth). The sustainable line below rounds the
## same curve at the same two decimals, so one hover no longer states one curve two ways.
const HUSBANDRY_PAYOFF_BREEDING_FORMAT := "Breeds back up to ≈%s %s a turn"
## **AND ITS RATE IS `format_signed`, NOT `format_yield`** — the rule `SourceForecast`'s own
## `YIELD_TOOLTIP_RATES_FORMAT` states: the unit is carried by the WORDS (*a turn*), so the `/turn`
## suffix printed it twice in four words (`Sustainable +1.74 /turn a turn at the best-harvest floor`).
## The MAGNITUDE is untouched — both formatters round at `YIELD_DECIMALS`, which is the half of
## `format_yield` this line was reaching for.
const HUSBANDRY_PAYOFF_SUSTAINABLE_FORMAT := "Sustainable %s a turn at the best-harvest floor"
const HUSBANDRY_PAYOFF_CLIMBING := "All three are climbing while the taming runs."
## **…AND WHERE THE CEILING STOPS CLIMBING**, on a herd whose destination the wire states — the line
## above with the number the player is actually buying folded into it, rather than a second line
## beneath it repeating its subject.
##
## **IT NAMES THE CEILING, THE RUNG AND THE GROUND, in that order, because all three are the reading.**
## `buildDestinationCapacity` is this range's `K` at the rung the build was sent to, and it is struck
## on the land AS IT STANDS TODAY (the rung moves, the land does not) — so it drifts turn to turn
## exactly as the live `Ceiling` two lines above it does. *"would carry"* and *"as it stands today"*
## are what keep it a reading of the present rather than a promise about the future; the sim quotes
## no date and neither may this.
##
## **NOTHING IS SAID ABOUT THE OTHER TWO.** The breeding rate and the sustainable yield climb with the
## ceiling, but the wire quotes a destination for the ceiling ALONE, so the sentence names the one
## figure it has and leaves the others to the clause they already share.
const HUSBANDRY_PAYOFF_DESTINATION_FORMAT := \
        "All three are climbing while the taming runs: %s would carry %s on this ground as it stands today."
static func husbandry_payoff_hover(herd_data: Dictionary, prefix: String) -> String:
    var body_mass := float(herd_data.get(prefix + SourceForecast.FORECAST_BODY_MASS_KEY, 0.0))
    var capacity := float(herd_data.get(prefix + SourceForecast.FORECAST_CAPACITY_KEY, 0.0))
    var samples := SourceForecast.regrowth_samples(herd_data, prefix)
    if body_mass <= 0.0 or capacity <= 0.0 or not SourceForecast.has_growth_curve(samples):
        return ""
    var quarry := SourceForecast.herd_display_name(herd_data)
    # The BEST the curve ever pays, at the stock fraction it pays it at — the herd's own peak, not the
    # rate at whatever floor a sheet happens to be composing. That is what a rung raises.
    var peak_biomass := maxf(SourceForecast.regrowth_at(samples,
        SourceForecast.growth_peak_fraction(samples)), 0.0)
    var lines: Array[String] = [
        HUSBANDRY_PAYOFF_HEADING,
        HUSBANDRY_PAYOFF_CEILING_FORMAT % SourceForecast.stock_face(capacity, body_mass, quarry),
        HUSBANDRY_PAYOFF_BREEDING_FORMAT % [animal_rate_face(peak_biomass / body_mass), quarry],
    ]
    # …and what that regrowth is worth in the store, at the floor the ladder is actually run at. A
    # species that pays no food states no such line rather than a zero.
    var provisions := float(herd_data.get(
        prefix + SourceForecast.FORECAST_PROVISIONS_PER_BIOMASS_KEY, 0.0))
    if provisions > 0.0:
        lines.append(HUSBANDRY_PAYOFF_SUSTAINABLE_FORMAT % SourceForecast.format_signed(
            maxf(SourceForecast.regrowth_at(samples, SourceForecast.FLOOR_FOOD_PEAK), 0.0)
                * provisions))
    if int(herd_data.get(prefix + SourceForecast.FORECAST_BUILD_TURNS_KEY,
            SourceForecast.BUILD_TURNS_NONE_TO_STATE)) > SourceForecast.BUILD_TURNS_NONE_TO_STATE:
        lines.append(husbandry_payoff_climbing_line(herd_data, prefix, body_mass, quarry))
    return "\n".join(lines)

## The climbing line's two faces — with the destination ceiling where the wire states one, without it
## where it does not. **A source no band has queued renders NO CLAUSE AT ALL rather than a zero**: a
## range really can carry nothing, so the sentinel is the only thing that can say *there is nowhere
## this is heading*, and `states_destination_capacity` is the one test that reads it.
##
## The rung is named through `rung_badge_word`, the same table the card's own badges use, so the
## sentence and the badge beneath it cannot call one rung two things. An unnameable rung falls back to
## the bare climbing line for the same reason the chart's flag does: a figure with nothing to anchor
## it to is the bare second number this arc keeps refusing to print.
static func husbandry_payoff_climbing_line(herd_data: Dictionary, prefix: String, body_mass: float,
        quarry: String) -> String:
    var destination := SourceForecast.build_destination_capacity(herd_data, prefix)
    var rung := rung_badge_word(SourceForecast.build_destination_rung(herd_data, prefix),
        herd_data, prefix)
    if not SourceForecast.states_destination_capacity(destination) or rung.is_empty():
        return HUSBANDRY_PAYOFF_CLIMBING
    return HUSBANDRY_PAYOFF_DESTINATION_FORMAT % [rung,
        SourceForecast.stock_face(destination, body_mass, quarry)]

## **THE STATE A FINISHED RUNG LEAVES A SOURCE IN, AS A NOUN** (`Tended Patch`, `Field`, `Pastoral`,
## `Penned` for the shipped verbs): the hand-written word where `IMPROVEMENT_DONE_LABELS` has one, else
## the catalog's own name off the source's quote (or the verb capitalised where no quote is in hand) --
## so a rung the config adds reads as English, never blank and never `Wild`.
static func improvement_done_noun(verb: String, src: Dictionary = {}, prefix: String = "") -> String:
    if HudComposeVocab.IMPROVEMENT_DONE_LABELS.has(verb):
        return String(HudComposeVocab.IMPROVEMENT_DONE_LABELS[verb])
    if verb == SourceForecast.IMPROVEMENT_NONE:
        return ""
    return rung_badge_word(verb, src, prefix)

## **THE ROW KEY A PATCH'S RUNG IS STATED UNDER**: the two shipped words (`Cultivation`, `Field`) for the
## verbs that have them, and the catalog's own name for any other rung the config adds.
static func patch_rung_row_key(quote: Dictionary) -> String:
    match RungQuotes.verb_of(quote):
        SourceForecast.IMPROVEMENT_CULTIVATE:
            return CULTIVATION_ROW
        SourceForecast.IMPROVEMENT_SOW:
            return HudFloraVocab.FIELD_ROW
    return RungQuotes.name_of(quote)

## **THE ROW KEY A HERD'S RUNG IS STATED UNDER**: the two shipped words for a domesticated and an
## enclosed rung (`Husbandry`, `Corral`), keyed off the rung's TRAITS rather than its verb, and the
## catalog's own name for any other -- so a rung the config adds reads as English, never blank.
static func herd_rung_row_key(quote: Dictionary) -> String:
    if RungQuotes.has_trait(quote, RungQuotes.TRAIT_ENCLOSED):
        return CORRAL_ROW
    if RungQuotes.has_trait(quote, RungQuotes.TRAIT_DOMESTICATED):
        return HUSBANDRY_ROW
    return RungQuotes.name_of(quote)

## Where the species stops: the hand-written sentence for a species that goes no further than the
## pastoral rung, and a catalog-driven one for any other ceiling.
static func herd_ceiling_hint(herd_data: Dictionary, prefix: String) -> String:
    var ceiling := SourceForecast.husbandry_ceiling(herd_data)
    if ceiling == SourceForecast.HUSBANDRY_CEILING_PASTORAL:
        return HUSBANDRY_PASTORAL_HINT
    var ceiling_quote := RungQuotes.quote_of_rung(herd_data, prefix,
        RungQuotes.branch_prefix(herd_data, prefix) + ceiling)
    return HUSBANDRY_CEILING_FALLBACK_FORMAT % (RungQuotes.name_of(ceiling_quote).to_lower() \
        if not ceiling_quote.is_empty() else ceiling)

const HUSBANDRY_CEILING_FALLBACK_FORMAT := "This animal goes no further than a %s."

## **WHAT AN UNDER-KEPT RUNG IS DOING, IN ONE WORD, PER WEB** — the state that rides the built row's
## `⚠`. The pair is the work board's two notes reduced to their verb (`WORK_ROW_UNDER_KEPT_NOTE` says
## *this ground is slipping*, `WORK_ROW_UNDER_HERDED_NOTE` *animals drifting off*), so the card's word
## and the board's sentence cannot describe two different failures.
static func rung_under_kept_word(kind: String) -> String:
    return HudSelectionVocab.RUNG_UNDER_KEPT_ANIMAL_WORD \
        if kind == SourceForecast.SOURCE_KIND_HERD \
        else HudSelectionVocab.RUNG_UNDER_KEPT_PLANT_WORD

## **A RUNG'S BADGE WORD, KEYED BY ITS IMPROVEMENT** — `Tended`, `Field`, `Domesticated`, `Corralled`,
## the four `*_built_label` words with their glyphs stripped. The countdown sentence names the rung it
## is counting down (`Tended is lost in 3 turns.`) and a glyph in a sentence reads as a typo, so this
## is the badges' own words rather than a fifth spelling of them. `""` for a rung with no badge —
## `IMPROVEMENT_NONE`, and anything the ladder gains before this table does — which is the caller's cue
## to state the remedy without a countdown rather than to count down an unnamed thing.
static func rung_badge_word(improvement: String, src: Dictionary = {},
        prefix: String = "") -> String:
    match improvement:
        SourceForecast.IMPROVEMENT_CULTIVATE: return CULTIVATION_BUILT_WORD
        SourceForecast.IMPROVEMENT_SOW: return FIELD_BADGE_LABEL
        SourceForecast.IMPROVEMENT_TAME: return HUSBANDRY_BUILT_WORD
        SourceForecast.IMPROVEMENT_CORRAL: return CORRAL_BUILT_WORD
    if improvement == SourceForecast.IMPROVEMENT_NONE:
        return ""
    # Any other rung: the catalog's own name off the source's quote, else the verb capitalised.
    var quote := RungQuotes.quote_of_verb(src, prefix, improvement)
    return RungQuotes.name_of(quote) if not quote.is_empty() else improvement.capitalize()

## **THE SENTINEL FORK, ON ITS OWN — the countdown half of `rung_row_value`.** Everything above it in
## that function is ROUTING (which of a card's two rows may print the source's one countdown, and
## whether this row is a built badge or a bare declaration); this is the part that reads the wire's
## `buildTurnsRemaining` and answers for every value it can carry — a positive count, `-2` holding,
## `-3` rotting, `-4` blocked, `-5` declared and not yet estimated, `-1` no answer.
##
## **IT IS EXTRACTED RATHER THAN COPIED, and that is the whole point.** The Work row's date column asks
## exactly this question and has none of the routing problem — a declared build IS the rung, so there
## is no second row to misattribute a number to. A second fork there would be a second place for a
## newly-spelled sentinel to be missed, which is the mistake this family has already made twice (`-3`
## split out of `-2`, then `-4` added beside them, each time with a reader left behind).
##
## `percent` is the meter's own fullness, supplied by the caller because the two callers read it from
## different places — a rung row from its own meter, a Work row from the build's.
##
## **IT TAKES THE COUNTDOWN, NOT THE SOURCE**, so a caller that has already read the wire's value —
## the work board's models do, once per render — hands it straight over rather than reaching into the
## dict again. `SourceForecast.build_turns_remaining` is still the ONE reader of the field and still
## the one place an unrecognised negative is normalised.
static func build_countdown_value(turns: int, build_crew: int, percent: int,
        build_declared: bool) -> String:
    var sentinel := build_sentinel_value(turns, build_crew, percent, build_declared)
    if sentinel != "":
        return sentinel
    if turns == BUILD_TURNS_SINGULAR:
        return HudSelectionVocab.RUNG_TURNS_ONE_FORMAT % percent
    return HudSelectionVocab.RUNG_TURNS_FORMAT % [turns, percent]

## **THE SAME VALUE AS A COMPLETION DATE — the turn this build is estimated to LAND on**
## (`docs/plan_standing_upkeep.md` §4.7). `turn 82 (0%)` rather than `≈42 turns (0%)`.
##
## **IT IS THE WORK ROW'S ALONE, AND THAT IS THE WHOLE DISTINCTION.** The sim's counts are CHAINED, so
## `≈42` / `≈61` / `≈98` down a list read as three independent spans when they are cumulative, which
## is what made them ambiguous in play. A rung row and a compose sheet answer *what does this cost
## me*, which is a DURATION and has no chain to be misread, so both keep `build_countdown_value`.
##
## **NO SINGULAR FORK.** `turn 41 (0%)` is correct at one turn out, so `BUILD_TURNS_SINGULAR` — which
## exists to keep `≈1 turns` off a countdown — has nothing to do here.
##
## `current_turn` is `HudBandLaborState.current_turn()`, threaded in because this layer holds no
## snapshot.
##
## **`leg` NAMES THE RUNG THE PERCENTAGE IS ABOUT, and on a two-leg entry that is NOT the row's
## title** (`docs/plan_standing_upkeep.md` §2.8). `percent` is the leg in flight's fullness, so the
## face leads with that leg's participle — `Cultivating 18% · turn 83` under a row titled `Sow`.
## Without the verb the same number is worse than the `0%` it replaces: the reader attributes it to
## the destination the title names.
##
## **THE SENTINELS TAKE NO VERB, and that is not an oversight.** Each names a STATE of the ENTRY —
## blocked, stalled, holding, rotting — which is a fact about the whole climb rather than about one
## leg, and a hazard face that also carried a participle would put two subjects on a 118px column.
## They still state the leg's `percent`, which is the half of this fix that applies to every face.
##
## `""` — or a rung with no participle — renders the bare dated face, which is what every caller
## emitted before a leg was in the question.
static func build_completion_value(turns: int, build_crew: int, percent: int,
        current_turn: int, build_declared: bool, leg: String = "") -> String:
    var sentinel := build_sentinel_value(turns, build_crew, percent, build_declared)
    if sentinel != "":
        return sentinel
    # **THE PARTICIPLE COMES THROUGH THE SEAM, NOT OFF THE TABLE** — `improvement_running_label`
    # gerunds a verb the table does not name, which is what lets a ROUTE rung (`grade` / `pave`, and
    # whatever `intensification_ladder.json` grows next) render its own word here with no client edit.
    var verb := HudComposeVocab.improvement_running_label(leg)
    if verb == "":
        return HudSelectionVocab.RUNG_COMPLETES_FORMAT % [current_turn + turns, percent]
    return HudSelectionVocab.RUNG_COMPLETES_LEG_FORMAT % [verb, percent, current_turn + turns]

## **THE SENTINEL BRANCHES ON THEIR OWN, so the two faces above cannot fork twice.** It answers `""`
## for a real positive count — the one case the two callers word differently — and every sentinel the
## wire can put on `buildTurnsRemaining` otherwise. **A second fork is how this client has twice been
## left behind by a newly-spelled sentinel** (`-3` split out of `-2`, then `-4` added beside them), so
## a caller that wants a new rendering of a COUNT writes it in terms of this rather than beside it.
## **`-5` IS THE THIRD TIME**, and it landed INSIDE this fork for exactly that reason.
static func build_sentinel_value(turns: int, build_crew: int, percent: int,
        build_declared: bool) -> String:
    if turns == SourceForecast.BUILD_TURNS_HOLDS:
        if build_crew <= SourceForecast.BUILD_CREW_NONE:
            return HudSelectionVocab.RUNG_HELD_FORMAT % percent
        return HudSelectionVocab.RUNG_HOLDING_FORMAT % [
            HudSelectionVocab.RUNG_HAZARD_GLYPH, BUILD_TURNS_NEVER_GLYPH, percent]
    if turns == SourceForecast.BUILD_TURNS_ROTS:
        return HudSelectionVocab.RUNG_ROTTING_FORMAT % [
            HudSelectionVocab.RUNG_HAZARD_GLYPH, BUILD_TURNS_NEVER_GLYPH,
            HudSelectionVocab.RUNG_ROTTING_PHRASE, percent]
    # **THE BUILD IS STUCK** (`docs/plan_standing_upkeep.md` §4.6b) — the site's crew is staffed and
    # standing on it and this rung's own gate refuses them, so nothing banks. It wears NO `∞`: that
    # mark is a statement about a crew's arithmetic, and no crew size is the remedy here. The remedy
    # is `build_blocked_lines`' sub-row beneath, paired with the shortfall this same row already
    # publishes.
    if turns == SourceForecast.BUILD_TURNS_QUEUE_BLOCKED:
        return HudSelectionVocab.RUNG_BLOCKED_FORMAT % [
            HudSelectionVocab.RUNG_HAZARD_GLYPH, percent]
    # **THE SIM HAS NOT LOOKED AT THIS BUILD YET** (`SourceForecast.BUILD_TURNS_NOT_YET_ESTIMATED`,
    # `docs/plan_standing_upkeep.md` §4.9). Declared since the last turn resolved, so no estimate pass
    # has run over it — which is a different fact from `-1`'s *the pass ran and had no number*, and it
    # is the one the branch below used to swallow.
    #
    # ⛔ **NO HAZARD GLYPH AND NO CREW FORK.** Nothing is wrong: a build one command old is not a stall,
    # and folding it into `-1` put `⚠ Stalled 0%` on a fresh `Cultivate` until the next turn cleared
    # it. The crew is irrelevant for the same reason it is on `-1` — this says what the SIM has done,
    # not what a crew is doing — so a staffed and an unstaffed fresh build read alike here.
    #
    # **IT IS TESTED BEFORE `-1`** so the two cannot be read as one by a future edit that widens either
    # test, and it is written HERE rather than beside this function: a caller wanting a new rendering
    # of a count writes it in terms of this fork, which is what stopped `-3` and `-4` being missed a
    # third time.
    if turns == SourceForecast.BUILD_TURNS_NOT_YET_ESTIMATED:
        return HudSelectionVocab.RUNG_QUEUED_FORMAT % percent
    # ⛔ **AND `-1` TAKES NO CREW FORK, unlike `BUILD_TURNS_HOLDS` above.** It is the tempting symmetry
    # and it is wrong twice over: `RungDef::build_accrual`'s `eligible` reads the STOCK against the
    # floor and takes no crew count at all, so the sim answers `-1` on a refused gate at ANY staffing —
    # and gating the client's own answer on a crew is a defect this client already shipped once and
    # fixed (`chapters/improvements.gd`'s `tile_meter_stalled`, where the sheet answered the neutral
    # *held* while the card said `⚠ Stalled`: two producers disagreeing about one meter).
    #
    # **`-1` FORKS ONCE, ON WHETHER ANY BAND STILL HAS A BUILD DECLARED ON THE SOURCE** — the lapsed
    # rung (`HudSelectionVocab.RUNG_UNQUEUED_FORMAT`). A declared build retires the turn its
    # destination rung completes, so a rung that then goes feral loses its meter's last sliver with
    # nothing left to carry it: work banked, `-1` on the countdown, and no declared build. Measured on
    # the patch at (78, 20) — sown on tick 88, feral on tick 89, still at 49.612 of 49.624 work on
    # tick 93 — where it rendered `⚠ Stalled`. This forks on a field the WIRE publishes about the same
    # source `build_crew` is (`SourceForecast.build_is_declared`) — so nothing here is derived and no
    # caller re-computes the verdict beside it, and it is not a crew fork by another name.
    #
    # **AN EMPTY METER IS NOT LAPSED, and that is the third conjunct.** A rung nobody has ever
    # started sits at `0%` with nothing declared too; calling it *Lapsed* would announce the loss of a
    # payoff the player never had. Only a meter carrying work has something to have lost.
    if turns == SourceForecast.BUILD_TURNS_NO_ESTIMATE:
        if percent > BUILD_PERCENT_EMPTY \
                and not build_declared:
            # ⛔ **NO MARK HERE.** Nothing in these four terms says the meter is moving, and a stable
            # part-built rung is not going wrong — `rung_row_value` adds the mark where the source's
            # own `meterRotPerTurn` says it is losing work (`unqueued_rung_value`).
            return HudSelectionVocab.RUNG_UNQUEUED_FORMAT % percent
        return HudSelectionVocab.RUNG_STALLED_FORMAT % [
            HudSelectionVocab.RUNG_HAZARD_GLYPH, percent]
    return ""

## A meter with nothing banked on it at all — the boundary between *declared* and *under way*, and the
## one value at which a rung row states a sentence rather than a number.
const BUILD_METER_EMPTY := 0.0

## The same boundary **as the whole percent a row actually prints** — the value `build_sentinel_value`
## tests, that function holding the rendered percentage and no fraction. It is deliberately the
## displayed number rather than a second reading of the meter: a rung the card shows as `0%` has
## nothing visible to have lost, so *Lapsed* would be announcing a loss the row cannot evidence.
const BUILD_PERCENT_EMPTY := 0

## **THE ONE TINT RULE FOR ALL FOUR RUNG ROWS.** A value that says the meter is going BACKWARDS under a
## crew is red, any other value carrying the hazard mark is amber, a value carrying its rung's BUILT
## badge is signal green, and everything else is neutral ink — so the four `*_value_hex` leaves are one
## shape and a new hazard state cannot ship without its colour.
##
## **THE RULE IS WHY A NON-HAZARD STATE NEEDS NO LEAF OF ITS OWN.** `RUNG_QUEUED_FORMAT` (`-5`, queued
## and not yet estimated) carries neither needle, so it falls through to `INK_HEX` — the neutral it
## wants — without a branch. That is the rule working rather than a coincidence: a face that MEANT to
## be amber would have to earn it by wearing the hazard mark, which is the property this test exists
## to enforce in both directions.
##
## **THE ROTTING TEST RUNS FIRST BECAUSE THAT ROW WEARS BOTH NEEDLES.** It leads with the hazard mark
## like every other failure state — it must, or the mark stops meaning *something is wrong here* — so
## an amber branch tested first would swallow it and the schema's promised red/yellow split would exist
## in the wire and nowhere on screen.
##
## `built_needle` is the rung's own badge word, lowercased by the caller's own const, and
## `RUNG_ROTTING_PHRASE` is the same idea for the red: the row PRINTS the phrase this tests, so the
## words and the test cannot drift. The starving pen is the single case that outranks the mark, and it
## says so in its own leaf rather than here.
## **AN EMPTY `built_needle` MEANS THE CALLER HAS NO BUILT BADGE TO MATCH**, and it must be guarded
## rather than left to `contains`: every string contains the empty one, so an unguarded call would
## paint every value signal green. The Work row's date column is that caller — a declared build is by
## construction a rung that is NOT built, the sim retiring the build when its meter fills — so it has
## no badge word and must not invent one.
static func rung_value_hex(value: String, built_needle: String) -> String:
    if value.contains(HudSelectionVocab.RUNG_ROTTING_PHRASE):
        return HudStyle.DANGER_HEX
    if value.contains(HudSelectionVocab.RUNG_FOREIGN_MARK):
        return HudStyle.WARN_HEX
    if value.contains(HudSelectionVocab.RUNG_HAZARD_GLYPH):
        return HudStyle.WARN_HEX
    if built_needle != "" and value.to_lower().contains(built_needle):
        return HudStyle.SIGNAL_HEX
    return HudStyle.INK_HEX

## **A METER ANOTHER PEOPLE OWNS**: `⚑ Lothari · 20%`. Only the owner's work moves it, so a bare percent
## would read as the viewer's own build.
static func foreign_rung_value(owner_faction: int, progress: float, builder_name: String = "") -> String:
    return HudSelectionVocab.RUNG_FOREIGN_FORMAT % [HudFormat.band_with_people(builder_name, owner_faction),
        HudFormat.progress_percent(progress)]

## A quantity of WORK UNITS: whole numbers bare (`50`), fractions to one place (`17.6`). One unit is
## one worker-turn at the food peak with no gear, so a cost reads itself — and the shipped costs are
## integers, which a trailing `.0` would dress up as a measured figure.
static func format_work_units(value: float) -> String:
    if is_equal_approx(value, round(value)):
        return "%d" % int(round(value))
    return String.num(value, HudSelectionVocab.BUILD_WORK_DECIMALS)

## Fixed-decimal, then trailing zeros AND a trailing dot stripped. `String.num` keeps a lone ".0", so
## format fixed and strip the tail ourselves (rstrip stops at the first non-matching char, so integer
## zeros survive).
static func format_trimmed(value: float, decimals: int) -> String:
    var text := ("%." + str(decimals) + "f") % value
    if "." in text:
        text = text.rstrip("0")
        if text.ends_with("."):
            text = text.rstrip(".")
    return text

## **A RATE IN ANIMALS PER TURN, AND THE ONE PLACE ONE IS ROUNDED** — `2.3`, `0.13`, `<0.01`. The
## compose sheet's take sentence, its band and its binding-limit line all read through here, and so
## does the herd card's payoff hover, so a fractional take and a fractional breeding rate cannot be
## rounded two different ways on two surfaces describing the same curve.
##
## **A POSITIVE RATE NEVER COMES BACK AS `0`** (`HudComposeVocab.HUNT_ANIMAL_RATE_MIN_SHOWN`). Two
## decimals cannot state a rate of `0.004`, and printing the rounded figure told a player that a crew
## which does eventually bring an animal down brings down none — the reported `≈0 WILD AUROCHS/TURN`.
## Under the floor the face becomes `<0.01`, which is a small number rather than an absence.
##
## **IT IS NOT `SourceForecast.stock_face`, and the difference is the whole reason it exists.** That
## one counts a STANDING herd and floors at one body, because a fifth of a body is still an animal on
## the map; a RATE has no such floor — a range that regrows a fifth of a mammoth a turn regrows a
## fifth of a mammoth, and rounding it up to one overstates the herd eightfold.
static func animal_rate_face(value: float) -> String:
    if value > 0.0 and value < HudComposeVocab.HUNT_ANIMAL_RATE_MIN_SHOWN:
        return HudComposeVocab.HUNT_ANIMAL_RATE_BELOW_MIN_FORMAT % format_trimmed(
            HudComposeVocab.HUNT_ANIMAL_RATE_MIN_SHOWN,
            HudComposeVocab.HUNT_ANIMAL_RATE_DECIMALS)
    return format_trimmed(value, HudComposeVocab.HUNT_ANIMAL_RATE_DECIMALS)

## **WHAT THE JOB COSTS, WHAT IT WOULD TAKE, AND WHAT HOLDING IT COSTS FOREVER — the compose sheet's
## pre-commit quote**, as `50 work, ≈25 turns · 2 work a turn from Agriculture to hold` (or `50 work`
## alone where there
## is neither an estimate nor a standing bill to state). The caller resolves the turns half; on the
## compose sheet that is `SourceForecast.build_turns_at`, evaluated against the crew and floor the
## player is proposing, because a quote for a job nobody has started is precisely what the sim's own
## `buildTurnsRemaining` cannot answer.
##
## **THE STANDING PRICE IS A PRICE AND NOT A THRESHOLD** (`docs/plan_standing_upkeep.md` §2.4). The
## keeping pool owes it at every fullness now, so it buys the player nothing to compare against a
## build crew — what it answers is *and this much every turn, forever*, which is the half of the
## commitment the one-off price beside it cannot state. **In WORK, never in hands**: the model is
## denominated in work units end to end, and how many hands the rate takes depends on what they
## carry.
##
## A rung the wire prices no rate on states no standing clause — a `0 work a turn` bill reads as a
## defect, and a rung that is free to hold should say nothing rather than say nothing twice.
## `""` for a rung the wire prices nothing on at all, which renders as no clause rather than a bare
## verb wearing an em-dash.
##
## **THE CLAUSE NAMES THE POOL THAT PAYS, so `kind` is required.** `… · 2 work a turn to hold` said
## what the rate was and never who owed it, and reported from play it read on the compose sheet as a
## demand on the crew under the stepper — which it is not. The role word is
## `HudWorkVocab.keeping_role_name`, the same per-web pair the work row's under-kept note keys on, so
## the two surfaces cannot send the player to two different cards. `kind` is a SOURCE kind
## (`SOURCE_KIND_*`).
static func build_price_clause(work_cost: float, turns: int, upkeep: float,
        kind: String) -> String:
    if work_cost <= SourceForecast.BUILD_WORK_COST_NONE:
        return ""
    var price := HudComposeVocab.BUILD_PRICE_WORK_FORMAT % format_work_units(work_cost)
    # **THE SENTINEL TEST IS THE CLAUSE PRODUCER'S** — this asks whether it was given words, rather
    # than re-listing which values have none. A second list is how one of them comes to be missed.
    var turns_clause := build_turns_clause(turns)
    if turns_clause != "":
        price = HudComposeVocab.BUILD_PRICE_TURNS_FORMAT % [price, turns_clause]
    if upkeep < SourceForecast.UPKEEP_WORK_MIN:
        return price
    return HudComposeVocab.BUILD_PRICE_UPKEEP_FORMAT % [price, format_work_units(upkeep),
        HudWorkVocab.keeping_role_name(kind)]

## RETIRED — **`build_turns_never(turns)`**, which answered *"is this the estimate that has to STOP the
## player?"*. Its doc called it the single test both compose faces gate their warning ink on, and it had
## been reached by nobody since `SourceForecast.build_pace` took that job: the pace CLASSIFIES the
## sentinel and the ink follows from the class (`HudWidgets.improvement_pace_color`), which is what lets
## the same fork carry three colours where a bool can only carry two. A live-looking test with no
## callers is the worst kind of stale — it went on special-casing `-2` alone, so a reader checking
## whether this client had followed the sentinel split would have found a *yes* that meant nothing.

## **THE COMPOSE SHEET'S TURN CLAUSE — `≈20 turns`, or `≈1 turn`** — the count and its noun, decided in
## ONE place for both compose faces (the offered face's price and the running face's tail). They quote
## one estimate about one job, so a build one turn out that read `≈1 turns` on the sheet beside the
## tile card's `≈1 turn at this crew` would be the same number worded two ways on one screen.
## `HudSelectionVocab.BUILD_TURNS_ROW_ONE` is that card's half of the same pair.
##
## **TWO NON-FINISHING SENTINELS READ `∞ turns` AND THE THIRD STATE READS `held`** — a crew banking
## exactly the meter's own rot (`BUILD_TURNS_HOLDS` **with a crew**) and one under it
## (`BUILD_TURNS_ROTS`) take the `∞`, because neither ever reaches a turn count. **What tells those two
## apart on this surface is the INK, which is not this function's** — the face is one Control and takes
## one colour, applied by the host from `SourceForecast.build_pace` (amber holding, red losing). The
## tile card, which has a whole row to spend, additionally says *losing ground* in words
## (`rung_row_value`); a compose face has one line already carrying the meter and the price.
##
## **THE `∞` MAY NOT BE SPENT ON A BENIGN STATE, WHICH IS WHY THE CREW REACHES THIS FUNCTION**
## (`docs/plan_standing_upkeep.md` §4.6a). `BUILD_METER_HOLDS` with NOBODY on it is a build parked on
## purpose, and the glyph is `BUILD_TURNS_NEVER_GLYPH` — the larder runway's own `∞`, whose entire
## justification is that a player learns a mark once and reads it everywhere. Spending it on a state
## where nothing is wrong teaches that `∞` sometimes means nothing is wrong, which costs the two states
## where it means a great deal. So the parked reading says **`held`**, in the neutral ink
## `BUILD_PACE_HELD` already takes, and the sheet and the card then say the SAME WORD about the same
## state — the property that makes a two-producer pair trustworthy.
##
## `build_crew` is the proposal's own stepper. `BUILD_CREW_ANY` for a caller with no staffing in hand,
## which reads as *somebody is on it* and keeps the `∞` — the conservative arm, since a warning wrongly
## withheld is the failure this whole family exists to prevent.
static func build_turns_clause(turns: int,
        build_crew: int = SourceForecast.BUILD_CREW_ANY) -> String:
    if turns == SourceForecast.BUILD_TURNS_HOLDS \
            and build_crew <= SourceForecast.BUILD_CREW_NONE:
        return HudComposeVocab.BUILD_TURNS_HELD
    if turns == SourceForecast.BUILD_TURNS_HOLDS or turns == SourceForecast.BUILD_TURNS_ROTS:
        return HudComposeVocab.BUILD_TURNS_NEVER_FORMAT % BUILD_TURNS_NEVER_GLYPH
    # ⛔ **NO FINITE COUNT MEANS NO CLAUSE, AND THAT TEST IS THE PRODUCER'S NOW.** Every sentinel with
    # a face is answered above; anything else — `BUILD_TURNS_NO_ESTIMATE`, a `0`, whatever the wire
    # spells next — has no number to state, and this fell THROUGH to `"≈%d turns" % turns` and would
    # have rendered `≈-1 turns` on the first caller that forgot to filter. Both callers did filter,
    # so nothing shipped it; a format that CAN render a missing number will, on the next sentinel,
    # which is why the guard is here rather than repeated at each call site. **Callers ask whether
    # they were given a clause** (`build_price_clause`, `DrawerComposeController`'s running face),
    # so there is exactly one test and a new sentinel cannot outrun it.
    if turns <= SourceForecast.BUILD_TURNS_NONE_TO_STATE:
        return ""
    if turns == BUILD_TURNS_SINGULAR:
        return HudComposeVocab.BUILD_TURNS_COUNT_ONE
    return HudComposeVocab.BUILD_TURNS_COUNT_FORMAT % turns

## **THE BUILD CREW CHIP'S TOOLTIP** - what a declared build's own crew is doing: `N building (up to M),
## done in ≈T`, or `Nobody is building — every worker is busy on a work row. Lower a row's Max or stop working a row to free a builder.` when the sim staffed nobody; then the build's OWN tool
## shortfall (its `build_toe` lines, the same `pool_toe_row_is_short` test the keeping rows ask) and what
## a press does (`with_stop_hint`: a surface whose press opens the rung card, the work strip's chip, omits
## it). `item_names` is `{item_id: display name}` off the equipment roster.
static func build_crew_tooltip(src: Dictionary, prefix: String, item_names: Dictionary,
        with_stop_hint: bool = true) -> String:
    var staffed := SourceForecast.build_crew_staffed(src, prefix)
    var lines: Array[String] = []
    if staffed <= SourceForecast.BUILD_CREW_NONE:
        lines.append(HudWorkVocab.BUILD_CREW_NO_HANDS)
    else:
        var head := HudWorkVocab.BUILD_CREW_STAFFED_FORMAT % [staffed,
            maxi(SourceForecast.build_crew_cap(src, prefix), staffed)]
        var turns := SourceForecast.build_turns_remaining(src, prefix)
        if turns > SourceForecast.BUILD_TURNS_NONE_TO_STATE:
            head = HudWorkVocab.BUILD_CREW_DONE_FORMAT % [head, build_turns_clause(turns, staffed)]
        lines.append(head)
    var toe := SourceForecast.build_toe(src, prefix)
    if HudWorkVocab.pool_toe_is_short(toe):
        var named := HudWorkVocab.toe_short_item_names(toe, item_names)
        lines.append(HudWorkVocab.BUILD_CREW_SHORT_FORMAT % named if named != "" \
            else HudWorkVocab.BUILD_CREW_SHORT_GENERIC)
    if with_stop_hint:
        lines.append(HudWorkVocab.BUILD_CREW_STOP_HINT)
    return "\n".join(PackedStringArray(lines))

## Is this build's own kit short? (`build_toe` carries a line the settlement filled less than required.)
static func build_toe_is_short(src: Dictionary, prefix: String) -> bool:
    return HudWorkVocab.pool_toe_is_short(SourceForecast.build_toe(src, prefix))

## RETIRED — **THE `At risk:` ROW, ITS SHORTFALL AND ITS COUNTDOWN, AND THE REMEDY LINE UNDER IT.**
## An under-kept Tended patch used to spend three lines of the card on one fact: the rung row, an
## `At risk: short 2 work — this rung is lost in 3 turns` beneath it, and an indented
## *"This ground is slipping — raise this band's Agriculture role."* under that. Reported from play as
## the card SHOUTING — three lines and two figures for a state whose whole content is *this is
## slipping, staff the role*.
##
## **IT IS ONE ROW NOW, AND THE REMEDY IS THE ROW'S HOVER.** `rung_row_value` says
## `🌾 Tended 100% ⚠ slipping` (`🐄 Domesticated 100% ⚠ drifting` on the animal web) and the row's
## `[hint=…]` carries `HudWorkVocab.under_kept_tooltip_for_source` — the same sentence, one hover
## away, with nothing else in it.
##
## **NO FIGURE SURVIVES ON THIS SURFACE, and the countdown's absence is the deliberate half.** The
## work board carries it (`HudWorkVocab.under_kept_tooltip` takes a rung and a grace), because that is
## where staffing is decided this turn and *how long you have* is actionable there. A card is where
## you look at the ground, and a number you cannot act on from it is noise. **ONE producer with a
## flag** — a second sentence-builder for the card is how the two surfaces come to phrase one hazard
## differently.
##
## `UPKEEP_RISK_ROW`, `UPKEEP_LOST_SOON_FORMAT` and `UPKEEP_LOST_NOW_FORMAT` went with the row, as did
## `at_risk_lines` itself and the WARN case the tint registry kept for its key.

## **THE ONE SUB-ROW A RUNNING BUILD STILL HANGS BENEATH ITSELF** — what the crew's tools ADD to what
## it banks each turn, indented so it reads as an expansion of the meter row above it.
##
## **THE TURN ESTIMATE LEFT THIS PRODUCER AND BECAME THE ROW ITSELF** (issue #545). It was an indented
## `≈11 turns at this crew` under a meter stating the same build in work units — two lines for one
## fact — and the rung row now LEADS with the count (`rung_row_value`), which is what a glance wants
## off a build. The `at this crew` tail went with it: the row is the crew's answer, and the estimate
## and the state can no longer disagree because they are one string.
##
## **THE GEAR LINE STAYED, and it renders only above zero** (a `+0 work` advertises a tool that did
## nothing). It is the only way a player can tell a tool is worth carrying at all, it is conditional
## rather than permanent chrome, and it was no part of the four-line block that made a rung unreadable.
##
## **WHAT IT STATES TURNED OVER WITH THE MODEL** (`docs/plan_standing_upkeep.md` §4.8):
## `buildWorkFromGear` is *what the pool's kits add per turn*, not *units taken off the job*, so the
## row is a rate with a `+` rather than a discount with a `−`. The line that would once have read
## `−17 work off this job` reads `+1.0 work a turn`.
##
## `prefix` spells the keys, so one call serves a `patch_`-prefixed `tile_info` and a bare herd dict.
static func build_gear_lines(source: Dictionary, prefix: String) -> Array[String]:
    var lines: Array[String] = []
    var gear := SourceForecast.build_work_from_gear(source, prefix)
    if gear > BUILD_GEAR_WORK_NONE:
        lines.append("%s%s" % [MORALE_BREAKDOWN_INDENT,
            HudSelectionVocab.BUILD_GEAR_WORK_ROW_FORMAT % format_work_units(gear)])
    return lines

## **WHY THE SITE'S CREW IS HELD HERE, AND WHAT WOULD FREE IT** — the sub-row(s) beneath
## `RUNG_BLOCKED_FORMAT`, whose headline says the build is stuck and deliberately states no cause
## (`docs/plan_standing_upkeep.md` §4.6b).
##
## **BOTH SURFACES THAT SHOW A BLOCKED BUILD CALL THIS** — the source's own card (the tile card and the
## herd drawer, indented under the rung row) and the Work row's tooltip, which passes an empty
## `indent` because a tooltip has no rung row to hang beneath. One producer, so the two cannot come to
## disagree about a refusal, which is this arc's most repeated failure.
##
## > ### ⛔ THE BLOCK IS TWO LINES — THE HEADLINE AND ONE SHORT CAUSE. NOTHING ELSE RENDERS.
## >
## > **THREE LINES OF PROSE UNDER A HAZARD ROW IS NOT A READOUT.** It drew a headline that spelled out
## > what *Blocked* means, then a cause, then a remedy, then — where the keeping was short — a second
## > remedy, in a ~245px column standing between the rung row and an `At risk:` countdown. Rejected on
## > sight: *"You don't need 'your builders are stuck here', that's what Blocked means. You also don't
## > need the 2nd and 3rd sentence."*
## >
## > **THE CUT SENTENCES ARE DELETED, NOT PARKED.** A tooltip carrying them was built and put to Ray;
## > the answer was *"delete them"*. So this row emits exactly one line, and the causes themselves are
## > one sentence each in `HudSelectionVocab.BUILD_BLOCKED_REASONS` — which is where a new key's
## > wording rule lives. **Nothing here trims a string at render time**: the table says what the card
## > shows, so this producer and the Work row's tooltip cannot come to show different halves of one
## > refusal.
## >
## > **WHAT THE PLAYER STILL GETS INSTEAD OF THE REMEDY** is the rung row above: an under-kept source
## > says `⚠ slipping` beside its meter and carries the role that pays on the row's own hover. Do NOT
## > re-add a remedy here as one the block is missing.
##
## **IT USED TO RENDER ONLY WHERE THE KEEPING WAS SHORT, AND THAT GATE WAS THE BUG.** The build
## surface could not see WHY the gate refused, so it paired the block with the one fact the same row
## already published — a shortfall — and said nothing at all when there was none. Reported from play:
## a Tame sat at `⚠ Blocked 32%`, the player staffed the keeping the sub-row named, and the block
## stayed with the row now silent. The real refusal was the herd standing below its escapement floor,
## which nothing on any surface said. **The sim publishes the cause now** (`buildBlockedReason`), so
## this states it for every key and invents nothing: the wording table is
## `HudSelectionVocab.BUILD_BLOCKED_REASONS` and an unrecognised key — or a `-4` carrying no key —
## takes `BUILD_BLOCKED_FALLBACK` rather than an empty line, which on a marked row would read as
## *there is no cause*.
##
## `prefix` spells the keys, so one call serves a `patch_`-prefixed `tile_info` and a bare herd dict.
##
## `leave_floor` is the escapement floor (0..1) of the assignment working this source —
## `BLOCKED_FLOOR_UNKNOWN` where the caller has none — and with `src` it is what lets the escapement
## reason quote its numbers (`escapement_reason_numbers`).
const BLOCKED_FLOOR_UNKNOWN := -1.0
static func build_blocked_lines(src: Dictionary, prefix: String, kind: String,
        indent: String = MORALE_BREAKDOWN_INDENT,
        leave_floor: float = BLOCKED_FLOOR_UNKNOWN, world_herds: Array = []) -> Array[String]:
    var lines: Array[String] = []
    if SourceForecast.build_turns_remaining(src, prefix) \
            != SourceForecast.BUILD_TURNS_QUEUE_BLOCKED:
        return lines
    lines.append("%s%s" % [indent, build_blocked_reason_text(
        SourceForecast.build_blocked_reason(src, prefix), kind,
        SourceForecast.build_material_cost(src, prefix),
        escapement_reason_numbers(src, prefix, kind, leave_floor),
        predator_display_name(src, prefix, world_herds))])
    return lines

## **THE BAND'S SHELF AS `{material_id: amount}`** — public twin of the private lookup, for a reader
## that weighs a pile against what is held. One term per good; never a total.
static func band_material_stock(band: Dictionary) -> Dictionary:
    return _material_amounts(band.get(BAND_MATERIAL_STORE_KEY, []))

## The keys `build_material_shortfall` answers with.
const MATERIAL_SHORT_ID_KEY := "material_id"
const MATERIAL_SHORT_HELD_KEY := "held"
const MATERIAL_SHORT_MISSING_KEY := "missing"

## **WHAT A BUILD STILL NEEDS IN GOODS THAT THE SHELF DOES NOT HOLD** — `{material_id, held, missing}` for
## the good the shelf is shortest of, `{}` when the pile is covered or the rung eats nothing.
##
## **THE PILE IS DRAWN AS THE METER CLIMBS** (`snapshot.fbs` `buildMaterialCost`: the whole pile at full
## coverage, work banked and goods drawn scaling together), so what is still to be drawn is
## `pile × (1 − progress)`; a build at 65% needs 35% of its pile more. The shelf is weighed against that,
## good by good, and the answer names the good with the largest uncovered share — never a summed figure.
##
## **IT DOES NOT WAIT FOR THE SIM'S `materials` CAUSE**: that key rides `-4` and only fires on a shelf
## covering NOTHING, so a shelf with some of the good — which stalls the build in proportion — never
## carries it. The pair compared here is two things the wire already states (the pile and the band's
## `material_store`); the sim's own cause, where it arrives, goes through `build_blocked_lines`.
static func build_material_shortfalls(pile: Array[Dictionary], store: Dictionary,
        progress: float) -> Array[Dictionary]:
    var left := SourceForecast.BUILD_METER_FULL - clampf(progress, 0.0, SourceForecast.BUILD_METER_FULL)
    var shorts: Array[Dictionary] = []
    for row in pile:
        var id := String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))
        var needed := float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0)) * left
        if id == "" or needed < SourceForecast.MATERIAL_FLOW_MIN:
            continue
        var held := float(store.get(id, 0.0))
        var missing := needed - held
        if missing < SourceForecast.MATERIAL_FLOW_MIN:
            continue
        shorts.append({MATERIAL_SHORT_ID_KEY: id, MATERIAL_SHORT_HELD_KEY: held,
            MATERIAL_SHORT_MISSING_KEY: missing})
    return shorts

## **THE PREDATOR THAT ATE THE GROWTH, IN THE PLAYER'S WORDS.** The wire names it by its fauna_config
## species KEY (`predator_eaten_by`, `"wolf"`) and the client holds no fauna roster, so the name comes
## from the vocabulary the herd cards already use: a visible herd of that species, whose own `species`
## display name (`Grey Wolf Pack`) is used as-is — matched through `FoodIcons.species_key_for`, the ONE
## species matcher. With no such herd in view the key itself is humanized (`wolf` → `Wolf`). `""` where
## the wire names no predator.
static func predator_display_name(src: Dictionary, prefix: String, world_herds: Array) -> String:
    var key := String(src.get(prefix + "predator_eaten_by", "")).strip_edges()
    if key == "":
        return ""
    for herd_variant in world_herds:
        if not (herd_variant is Dictionary):
            continue
        var herd: Dictionary = herd_variant
        var label := String(herd.get("label", herd.get("species", "")))
        if FoodIcons.species_key_for(label) == key and String(herd.get("species", "")) != "":
            return String(herd["species"])
    var spaced := key.replace("_", " ")
    return spaced.substr(0, 1).to_upper() + spaced.substr(1)

## **THE THREE NUMBERS THE ESCAPEMENT REASON QUOTES**, `[stock, leave, percent]`, or `[]` where any is
## unreachable (the numberless sentence then stands). In the units and rounding the card's own stock
## row prints: a herd counts bodies (`SourceForecast.animal_count`, as `Herd 61 / 133` does) and a
## patch is whole biomass (`Foraging 12 / 30`); `leave` is `ceil(floor × ceiling)` in those units and
## the percent is the floor the gate used. Nothing here re-derives the ecology — the sim's gate decided
## the block; this only states where the stock stands against the line the player's floor draws.
static func escapement_reason_numbers(src: Dictionary, prefix: String, kind: String,
        leave_floor: float) -> Array:
    if leave_floor < 0.0:
        return []
    var biomass := float(src.get(prefix + "biomass", 0.0))
    var capacity := float(src.get(prefix + "carrying_capacity", src.get(prefix + "tile_capacity", 0.0)))
    if capacity <= 0.0:
        return []
    var stock: int
    var ceiling: int
    if kind == SourceForecast.SOURCE_KIND_HERD:
        var body_mass := float(src.get(prefix + "body_mass", 0.0))
        var head := SourceForecast.animal_count(biomass, body_mass)
        if head == SourceForecast.ANIMAL_COUNT_NONE:
            stock = int(round(biomass))
            ceiling = int(round(capacity))
        else:
            stock = head
            ceiling = SourceForecast.animal_count(capacity, body_mass)
    else:
        stock = int(round(biomass))
        ceiling = int(round(capacity))
    return [stock, int(ceil(leave_floor * float(ceiling))), int(round(leave_floor * 100.0))]

## The sim's cause key in the player's own words. An unknown key — and the empty one, which a `-4`
## should never carry — answers the fallback: we still know the builders are stuck, and saying so is
## honest where guessing at a cause or rendering nothing is not.
##
## **ONE CAUSE IS WORDED PER WEB, AND `kind` IS WHAT FORKS IT.** The escapement sentence has to say
## *animals* on one web and *growing* on the other; every other cause reads identically on a patch and
## on a herd and is stated once. It was the same argument the retired keeping line forked on, which is
## why the parameter is still `kind` and not a bool: `HudWorkVocab.keeping_role_name` asks it the same
## way, so there is no second way of asking which web this source is.
## **AND ONE CAUSE NAMES A GOOD, WHICH IS WHY `pile` IS A PARAMETER** (`docs/plan_standing_upkeep.md`
## §2.7). The wire's key is only `materials`; WHICH good ran out is the rung's own build pile, so the
## sentence is composed rather than looked up. `[]` — a wire this client is behind on — takes the
## unnamed form rather than inventing a material.
static func build_blocked_reason_text(key: String, kind: String,
        pile: Array[Dictionary] = [] as Array[Dictionary], escapement: Array = [],
        predator: String = "") -> String:
    if key == HudSelectionVocab.BUILD_BLOCKED_REASON_PREDATORS:
        var subject := predator if predator != "" else HudSelectionVocab.BUILD_BLOCKED_PREDATORS_UNNAMED
        if escapement.size() == 3:
            return HudSelectionVocab.BUILD_BLOCKED_PREDATORS_FORMAT % [
                subject, escapement[0], escapement[1]]
        return HudSelectionVocab.BUILD_BLOCKED_PREDATORS_UNNUMBERED_FORMAT % subject
    if key == HudSelectionVocab.BUILD_BLOCKED_REASON_ESCAPEMENT:
        var herd := kind == SourceForecast.SOURCE_KIND_HERD
        if escapement.size() == 3:
            return (HudSelectionVocab.BUILD_BLOCKED_ESCAPEMENT_HERD_FORMAT if herd \
                else HudSelectionVocab.BUILD_BLOCKED_ESCAPEMENT_PLANT_FORMAT) % escapement
        return HudSelectionVocab.BUILD_BLOCKED_ESCAPEMENT_HERD if herd \
            else HudSelectionVocab.BUILD_BLOCKED_ESCAPEMENT_PLANT
    if key == HudSelectionVocab.BUILD_BLOCKED_REASON_MATERIALS:
        # **EVERY GOOD IN THE PILE, JOINED — never a sum and never the first of them.** A rung eating
        # two goods is blocked on whichever the store cannot cover, and the wire does not say which,
        # so naming one would name a winner the sim did not.
        var goods: Array[String] = []
        for row in pile:
            var id := String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))
            if id != "":
                goods.append(id)
        if goods.is_empty():
            return HudSelectionVocab.BUILD_BLOCKED_MATERIALS_UNNAMED
        return HudSelectionVocab.BUILD_BLOCKED_MATERIALS_FORMAT % HudWorkVocab \
            .RUNG_TRACK_PRICE_SEPARATOR.join(goods)
    return String(HudSelectionVocab.BUILD_BLOCKED_REASONS.get(
        key, HudSelectionVocab.BUILD_BLOCKED_FALLBACK))

# RETIRED — `build_blocked_states_keeping`, which answered *"is the blocked sub-row already stating
# the keeping?"* over the `escapement`-and-actually-short pairing. It existed for ONE consumer, the
# retired `at_risk_lines`, and for one reason: to stop that row printing the under-kept remedy while
# the blocked row one line above was printing it too.
#
# **THE QUESTION STOPPED HAVING AN ANSWER when the blocked row's remedy was cut**
# (`HudSelectionVocab`, above `BUILD_BLOCKED_REASONS`). A predicate kept past that is not a harmless
# leftover: it went on suppressing, so on exactly that pairing the card named a shortfall and a
# countdown with **no role that pays them** — the only statement of who pays, removed by a guard
# against a duplicate that no longer exists.
#
# **DO NOT RE-ADD IT AS A CONDITION ANYWHERE.** If a future row states the keeping again, the two
# rows are what disagree, and one of them is the one to change.

## The one turn count that takes the singular row — a build one turn from done.
const BUILD_TURNS_SINGULAR := 1

## Below this the pool's kits ADD nothing to what it banks this turn (no build in flight, or nothing
## carried that serves this web), and the gear row is not rendered at all — a `+0 work a turn`
## advertises a tool that did nothing.
const BUILD_GEAR_WORK_NONE := 0.0

## **A RUNG DECLARED WITH NOBODY ON IT AND NOTHING BUILT YET, AS A ROW VALUE** —
## `SourceForecast.BUILD_UNSTAFFED_UNSTARTED` on whichever rung row would otherwise say nothing at
## all. It is a SENTENCE rather than a meter because there is no meter to state: the job has not
## moved, so `0 / 50 work (0%)` would be three ways of writing the same zero, and that zero beside a
## verb is exactly the *"it looks like it is working"* reading this row exists to remove.
##
## **THE ROW APPEARS AT A METER OF ZERO, which is the whole point.** Every rung row is gated on
## `progress > 0`, so a declared build nobody has staffed printed nothing on the tile card and nothing
## in the herd drawer, while the map drew a `0%` badge over it — a standing commitment that said
## *fine* on all three surfaces. The sim is not withholding anything here: it publishes the
## declaration and the crew, and the absence of a `buildTurnsRemaining` for an unstaffed source is
## correct (`SourceForecast.unstaffed_build_state` carries the full autopsy).
##
## **The OTHER unstaffed state keeps the words it already had.** A meter above zero with nobody on it
## is `RUNG_REVERTING_LABEL` in the same WARN ink, because a rung sliding back is losing work off the
## same job and the existing three-state rows already say so.
## The needle every rung row's tint registry matches this value on, so the amber is decided once for
## four rows rather than by four independent substring guesses. The value is BUILT FROM it
## (`RECOVERY_GUIDANCE_PREFIX`'s idiom) so the words and the test cannot drift apart.
const BUILD_UNSTAFFED_NEEDLE := "no builders"

const BUILD_UNSTARTED_VALUE := "%s Not started — %s assigned" % [
    HudSelectionVocab.RUNG_HAZARD_GLYPH, BUILD_UNSTAFFED_NEEDLE]

## **THE THREE RUNG ROWS' OWN KEYS** (the fourth, the Field's, is `HudFloraVocab.FIELD_ROW`). They were
## bare literals at both ends — the producer that writes the row and `_value_hex`'s registry that inks
## it — and a THIRD reader arrived with the row hovers, which are keyed by exactly this string: a
## tooltip filed under a key no row carries attaches to nothing, silently. One spelling, three readers.
const HUSBANDRY_ROW := "Husbandry"

const CULTIVATION_ROW := "Cultivation"

const CORRAL_ROW := "Corral"

## The Husbandry rung's BUILT badge — the word a fully-tamed herd wears, glyph included, handed to
## `rung_row_value` as the face its percentage follows. `HUSBANDRY_BUILT_NEEDLE` is the same word
## lowercased, so the tint and the label cannot drift.
const HUSBANDRY_BUILT_WORD := "Domesticated"

const HUSBANDRY_BUILT_NEEDLE := "domesticated"

static func husbandry_built_label() -> String:
    return "%s %s" % [DetailFormat.CORRAL_GLYPH, HUSBANDRY_BUILT_WORD]

## BBCode hex for a "Husbandry" value — the shared rung rule: amber on the hazard mark, signal green
## on the built badge, neutral ink for a build under way.
static func husbandry_value_hex(value: String) -> String:
    return rung_value_hex(value, HUSBANDRY_BUILT_NEEDLE)

## The Cultivation rung's BUILT badge. **`Tended`, not `Tended Patch`** — the word now carries a
## percentage behind it (`🌾 Tended 92%`), and a noun-phrase plus a number read as two facts jammed
## into one cell. The row's own key already says which rung this is.
const CULTIVATION_BUILT_WORD := "Tended"

const CULTIVATION_BUILT_NEEDLE := "tended"

static func cultivation_built_label() -> String:
    return "%s %s" % [CULTIVATION_GLYPH, CULTIVATION_BUILT_WORD]

## BBCode hex for a "Cultivation" value — the shared rung rule (`rung_value_hex`): amber on the hazard
## mark, signal green on the built badge, neutral ink for a build under way.
##
## **THE THREE WARN CASES COLLAPSED INTO ONE TEST.** It matched `no builders`, then the word
## `Reverting`, and each new hazard state needed its own substring guess — which is how a state ships
## without its colour. The mark is now the needle, and `rung_row_value` puts it on every hazard.
static func cultivation_value_hex(value: String) -> String:
    return rung_value_hex(value, CULTIVATION_BUILT_NEEDLE)

## The plant RUNG-3 badge — a completed **Field**, wearing its own glyph so it reads as a DIFFERENT
## THING from a 🌾 Tended patch rather than as a bigger number, which is the whole point of rung 3.
static func field_built_label() -> String:
    return "%s %s" % [field_glyph(), FIELD_BADGE_LABEL]

## BBCode hex for a "Field" value — the shared rung rule, needled on this rung's own badge word.
static func field_value_hex(value: String) -> String:
    return rung_value_hex(value, FIELD_BADGE_LABEL.to_lower())

## The tile card's BASKET — one indented row per realized plant, sitting directly under the `Foraging`
## stock they DECOMPOSE (`🌾 Wild Tubers 38%  (78)` / `⇄ Cotton Fields 31%  (63)` / …).
##
## **THERE IS NO HEADER ROW AND NO DISCLOSURE.** A `What grows here` heading made the list read as a
## fourth resource standing beside the stocks rather than as the composition of one of them; the
## indent under `Foraging` says the same thing without a word, and always-visible is what lets a
## player see at a glance that (say) 62% of what grows on this ground is not food.
##
## The wire list is ALREADY sorted (share descending, then species key ascending) and its shares sum
## to 1, so this only formats: the order is the sim's and is rendered VERBATIM, never re-derived here.
##
## THE DISPLAYED PERCENTAGES ALWAYS SUM TO 100. `SourceForecast.flora_basket_entries` folds the
## rounding remainder into the LARGEST share (the first entry), so a basket that naively rounds to
## 99/101 still decomposes to 100. Returns [] for a tile with no composition (a biome that carries no
## forage), so no row renders.
##
## **`stock` IS THE PATCH'S STANDING BIOMASS, and it is what makes the decomposition checkable.**
## A share is a ratio and cannot be added to anything, so each row also states the biomass it amounts
## to — `percent × stock`, off the ALREADY-ROUNDED percent so the two columns of a row can never
## disagree, with the same largest-share remainder fold applied again so the biomasses sum to the
## STANDING half of the `Foraging` row above them EXACTLY. Pass `0` (the default) for a surface with
## no stock in hand and the rows render shares alone.
##
## **It is the STANDING STOCK, never the carrying capacity** (`_flora_biomass_split` states the same
## rule where the arithmetic lives, and `SubjectDrawerController` passes `patch_biomass`). On a
## drawn-down patch reading `90 / 100` these rows sum to **90**, not 100: they say what the stand
## the player is looking at is made of, and splitting the ceiling would decompose a full patch that
## is not there. A reader who expects 100 is reading the wrong half of that row.
##
## `committed_species` is the patch's committed crop KEY (not its display name) — "" for an
## uncommitted patch. That one member's row is marked in `HudStyle.SIGNAL`, the tint this HUD already
## spends on a standing investment (`cultivation_value_hex` / `field_value_hex`, the work board's rung
## mark), so the eye joins the `Crop:` row to the share it currently holds in the basket. It is a
## MARK, not a filter: every member still lists, because a commitment REWEIGHTS the basket over the
## build rather than emptying it, and watching the other shares fall is the feedback. The tint rides
## the row as inline BBCode, nested inside the neutral wrap `detail_bbcode` puts on every indented
## row — so it covers the NAME, SHARE AND BIOMASS only, leaving the indent and the role icon outside
## the tag, because that branch recognizes the row by `begins_with(MORALE_BREAKDOWN_INDENT)`.
##
## `icon_px` is the box the role mark's bundled art is drawn in, threaded from the HOST LABEL's font
## size (`SubjectDrawerController._tile_terrain_lines`) rather than written here — a static layer
## cannot ask a label how big its text is, and a literal would be exactly the hardcoded pixel size
## the HUD's other sprite-in-text surface already refuses to write (`Hud.update_discoveries`). `0`
## yields the emoji fallback, which is what every non-drawer caller gets.
static func flora_composition_lines(
    composition: Variant, committed_species: String = "", stock: float = 0.0, icon_px: int = 0
) -> Array[String]:
    var entries := SourceForecast.flora_basket_entries(composition)
    var lines: Array[String] = []
    if entries.is_empty():
        return lines
    var committed := committed_species.strip_edges()
    var biomass := _flora_biomass_split(entries, stock)
    for index in entries.size():
        var entry: Dictionary = entries[index]
        var face := HudFloraVocab.FLORA_SHARE_FORMAT % [String(entry["display_name"]), int(entry["percent"])]
        # A STRIPPED patch prints shares alone rather than three zeros: 38% of nothing is a
        # true statement about the stand, `(0)` three times is noise about the same fact.
        if stock > 0.0:
            face += HudFloraVocab.FLORA_SHARE_BIOMASS_CLAUSE_FORMAT % biomass[index]
        if committed != "" and String(entry["species"]) == committed:
            face = "[color=#%s]%s[/color]" % [HudStyle.SIGNAL_HEX, face]
        # An UNSTATED role renders the blank slot, never a defaulted icon — see `FoodIcons.for_crop_role`.
        # FOUR STEPS, EACH WITH ONE JOB, and the order is the fallback chain: this plant's own
        # SPECIES art, else the role mark (bundled art at `icon_px`, else its emoji), else the
        # transparent slot boxed to the SAME width as a mark, else the text spacer for when there is
        # no art to match the width of at all.
        #
        # **SPECIES OUTRANKS ROLE BECAUSE IT IS THE MORE SPECIFIC FACT.** An icon's job on this list
        # is to make a row findable at a glance, and "this is Wild Emmer" locates a row that "this is
        # a staple" cannot — three marks cannot separate five rows. The role is not demoted to
        # decoration by that: it remains the reading on every row with no species art — `hay_grass`
        # today, the roster's one permanent gap (`FloraSprites` covers 32 of 33), and any plant whose
        # art has not been drawn yet.
        #
        # **THE TWO NEVER RENDER TOGETHER**, deliberately: species art REPLACES the role mark rather
        # than sitting beside it, because two glyph families adjacent at one weight is the axis
        # collision `.claude/rules/client/labor-ui.md` records twice.
        #
        # The `[img]` box is the SAME `icon_px` in both tiers, so a row with species art and a row
        # with a role mark occupy identical width and the name column cannot go ragged.
        var icon := FoodIcons.for_flora_species(String(entry.get("species", "")), icon_px)
        if icon == "":
            icon = FoodIcons.for_crop_role(String(entry.get("role", "")), icon_px)
        if icon == "":
            icon = FoodIcons.crop_role_spacer(icon_px)
        if icon == "":
            icon = HudFloraVocab.FLORA_ROLE_ICON_UNSTATED
        lines.append(FLORA_COMPOSITION_SUBLINE_FORMAT % [MORALE_BREAKDOWN_INDENT, icon, face])
    return lines

## Each basket entry's share of the STANDING stock, as whole units summing EXACTLY to `round(stock)`.
##
## **It decomposes what is STANDING, not the capacity.** The row above reads `90 / 100`, and these
## rows say what those 90 are made of — splitting the capacity instead would describe a full patch
## the player is not looking at, and the two numbers on one card would disagree about which stand is
## being talked about.
##
## **THE QUANTITY IS THE WIRE'S OWN** — `ForagePatchState.compositionStandingBiomass`, folded onto each
## entry by the decoder and read here through `standing_biomass`. It used to be re-derived as
## `percent × stock`, which agreed with the wire in production and is exactly the shape this arc has
## shipped three defects of: two seams answering one question, drifting the first time either moves.
## The compose sheet's species chips read the same key, so the card and the sheet cannot come to spell
## one stand two ways.
##
## **THE ROUNDING RECONCILIATION STAYS, and it is display-only.** A decomposition that visibly fails to
## add up is worse than a ±1, so each figure is rounded and the remainder folded into the FIRST
## (largest) entry — the same fold `flora_basket_entries` applies to the percentages. That adjusts
## PRESENTATION of the wire's numbers; it does not produce them.
##
## **A BASKET THE WIRE QUOTED NO QUANTITY FOR FALLS BACK TO THE SHARE SPLIT**, all-or-nothing rather
## than per row: a column mixing stated and derived figures would be two producers inside one list. It
## is the "the server stated nothing" case, not a second opinion about a stand it did state.
##
## Returns zeros for a stripped or stockless surface; those rows print no biomass at all.
static func _flora_biomass_split(entries: Array[Dictionary], stock: float) -> Array[int]:
    var split: Array[int] = []
    if stock <= 0.0:
        split.resize(entries.size())
        split.fill(0)
        return split
    var stated := true
    for entry in entries:
        if not bool(entry.get("has_standing_biomass", false)):
            stated = false
            break
    var total := 0
    for entry in entries:
        var value := int(round(float(entry["standing_biomass"]))) if stated else int(round(
            float(entry["percent"]) / float(SourceForecast.FLORA_SHARE_PERCENT_TOTAL) * stock))
        total += value
        split.append(value)
    split[0] = split[0] + int(round(stock)) - total
    return split

## Player-facing corral label — the herd twin of `cultivation_built_label`. A finished pen shows the
## livestock glyph; an in-progress one is the rung row's own meter, so this states only the badge.
##
## **IT NO LONGER SPEAKS FOR THE FEED.** It took the fed fraction and returned a STARVING face, which
## a built rung row then rendered beside its own build meter — `⚠ Starving — 47% fed 100%`, two
## unrelated percentages with nothing between them. The feed story is the `Fed:` row's whole job now,
## warning mark and DANGER tint included, and this rung means the rung again. `detail_bbcode` tints
## via `corral_value_hex`.
static func corral_built_label() -> String:
    return "%s %s" % [DetailFormat.CORRAL_GLYPH, CORRAL_BUILT_WORD]

## The Corral rung's BUILT badge word and its lowercased needle.
const CORRAL_BUILT_WORD := "Corralled"

const CORRAL_BUILT_NEEDLE := "corralled"

## BBCode hex for a "Corral" value — **the shared rung rule and nothing else**. The starving special
## case above it (`value.contains("starving")` → DANGER) is deleted with the label that produced that
## string: a pen's feed is not a fact about how built its fence is, and the `Fed:` row carries both
## the mark and the red now.
static func corral_value_hex(value: String) -> String:
    return rung_value_hex(value, CORRAL_BUILT_NEEDLE)

## BBCode hex for the penned herd's `Fed:` value — DANGER while the pen is starving, ordinary ink
## otherwise. It reads the hazard prefix the value was BUILT with (`PEN_FEED_HAZARD_PREFIX`) rather
## than re-deriving `PenStatus.is_starving` from a fraction this layer no longer holds, which is the
## same idiom the full-width WARN branch of `detail_bbcode` uses to find a hazard sentence.
static func pen_feed_value_hex(value: String) -> String:
    if value.begins_with(PEN_FEED_HAZARD_PREFIX):
        return HudStyle.DANGER_HEX
    return HudStyle.INK_HEX

## The penned herd's `Fed:` value — the WHOLE feed story in one line: how much of its demand arrived,
## which of its two sources it came from, and how much more fodder a turn would close the gap.
##
##     100% — all pasture
##     100% — 88% pasture · 12% fodder
##     ⚠ 47% — 40% pasture · 7% fodder · needs 11.3 more/turn
##     ⚠ 40% — 40% pasture · no fodder · needs 12.0 /turn
##
## **THE FODDER SHARE IS `fed − pasture`.** Both are published shares of the same (unpublished) gross
## demand, so their difference is the share fodder covered — arithmetic the wire supports. What it
## does NOT support is dividing `fodder_draw` (an absolute) by a ratio to reconstruct that gross; the
## gross is not on the wire and may not be synthesized. The subtraction runs on the rounded
## percentages so the terms add up to the headline on screen, and clamps at zero because
## `pen_fed_fraction` is clamped at 1.0 and the two can round-cross.
##
## **`no fodder` IS NOT `0% fodder`.** Below `SourceForecast.FODDER_FLOW_MIN` the keeper carried
## nothing in at all — no store — which is a different problem from a short ration,
## and the shortfall clause drops its `more` to match: there is no "more" than nothing.
static func pen_feed_value(herd_data: Dictionary) -> String:
    var fed_fraction := PenStatus.fed_fraction(herd_data)
    var fed_percent := int(round(fed_fraction * HudConst.PROGRESS_PERCENT_SCALE))
    var pasture_percent := int(round(
        float(herd_data.get("pen_pasture_fraction", 0.0)) * HudConst.PROGRESS_PERCENT_SCALE))
    var hazard := PEN_FEED_HAZARD_PREFIX if PenStatus.is_starving(fed_fraction) else ""
    # Where the feed came from. A footprint that covers the whole demand has nothing to split.
    var sources := PEN_FEED_ALL_PASTURE_SEGMENT
    if float(herd_data.get("pen_pasture_fraction", 0.0)) \
            < PEN_PASTURE_COVERS_ALL - PenStatus.FED_EPSILON:
        sources = PEN_FEED_PASTURE_SEGMENT % pasture_percent
        if float(herd_data.get("fodder_draw", 0.0)) >= SourceForecast.FODDER_FLOW_MIN:
            sources += PEN_FEED_FODDER_SEGMENT % maxi(0, fed_percent - pasture_percent)
        else:
            sources += PEN_FEED_NO_FODDER_SEGMENT
    # …and what would close the gap: the sim's own `max(0, need − draw)`, silent when the pen is fed.
    var shortfall := float(herd_data.get("pen_fodder_shortfall", 0.0))
    var shortfall_segment := ""
    if shortfall >= SourceForecast.FODDER_FLOW_MIN:
        shortfall_segment = PEN_FEED_SHORTFALL_SEGMENT % SourceForecast.format_fodder(shortfall)
    return PEN_FEED_VALUE_FORMAT % [hazard, fed_percent, sources, shortfall_segment]


# =====================================================================================
#  PURE LEAVES THE LINE PRODUCERS SHARE
# =====================================================================================

## Humanize an expedition mission id ("scout" → "Scouting expedition"); falls back to a capitalized
## token for a mission the label table does not name.
static func expedition_mission_label(mission: String) -> String:
    var key := mission.strip_edges().to_lower()
    if HudExpeditionVocab.EXPEDITION_MISSION_LABELS.has(key):
        return HudExpeditionVocab.EXPEDITION_MISSION_LABELS[key]
    return key.capitalize() if key != "" else "Expedition"

## A party's mission line: `expedition_mission_label`, except a scout party that follows an army, which is
## "Recon" (naming the army when the caller knows it: `followed_name`).
static func party_mission_label(party: Dictionary, followed_name: String = "") -> String:
    var mission := String(party.get("expedition_mission", ""))
    if HudFormat.is_recon_party(party):
        if followed_name.strip_edges() == "":
            return HudExpeditionVocab.PARTY_RECON_LABEL
        return HudExpeditionVocab.PARTY_RECON_FOLLOWING_FORMAT % followed_name
    return expedition_mission_label(mission)

# The tile card's SACRED GROUND row (#870, widened by #703): shown on ANY tile the sim calls sacred ground
# (`belief_weight` > 0 -- the sim zeroes it below its adoption line, so the client states no line of its
# own) -- the same strength bar and word the Beliefs pull-down draws, off the tile's own `belief_weight`
# (equal to the holder's `belief_anchor_weight` where one of the player's bands holds it). The hover names
# who honours it, or says none of the player's bands does. The bar's FILLED blocks are coloured by source
# (the dead / gatherings / monument stocks, three violet shades) and the hover's last line states them.
const SACRED_GROUND_ROW := "Sacred ground"
const SACRED_GROUND_UNHELD_HOVER := "None of your bands honours it."
## The three sources' pip shades, off `HudStyle.BELIEF` (the middle one IS the violet): the dead darker, the
## monument lighter, so the three read apart without leaving the family.
const SACRED_SOURCES_DEAD_DARKEN := 0.4
const SACRED_SOURCES_MONUMENT_LIGHTEN := 0.45
## Source order is the sentence's and the bar's: key into tile_info, clause format.
const SACRED_SOURCES: Array[Dictionary] = [
    {"key": "belief_from_deaths", "format": "from the dead %d"},
    {"key": "belief_from_gatherings", "format": "from gatherings %d"},
    {"key": "belief_from_monument", "format": "from the monument %d"},
]
const SACRED_SOURCES_SEPARATOR := " · "
const SACRED_GROUND_HONOURED_ONE_FORMAT := "Honoured by %s"
const SACRED_GROUND_HONOURED_MANY_FORMAT := "%s and %d other bands"
const SACRED_GROUND_HONOURED_ONE_OTHER_FORMAT := "%s and 1 other band"

## `▰▰▰▱▱ hallowed` -- the strength bar and its word, off an anchor's weight `w` in (0, 1): step
## `clamp(ceil(w * pips), 1, pips)`. No raw number ever reaches the screen. The ONE implementation the
## Beliefs pull-down and the tile card share.
static func sacred_ground_bar(weight: float) -> String:
    var pips := HudDisclosureVocab.BELIEFS_BAR_PIPS
    var step := clampi(int(ceil(weight * float(pips))), 1, pips)
    return HudDisclosureVocab.BELIEFS_BAR_FORMAT % [
        HudDisclosureVocab.BELIEFS_BAR_FILLED.repeat(step) + HudDisclosureVocab.BELIEFS_BAR_EMPTY.repeat(pips - step),
        HudDisclosureVocab.BELIEFS_BAR_WORDS[step - 1]]

## The player's bands (non-expedition) whose sacred ground is the tile `(x, y)`.
static func sacred_ground_holders(bands: Array, x: int, y: int) -> Array:
    var holders: Array = []
    for band in bands:
        if not (band is Dictionary) or bool(band.get("is_expedition", false)):
            continue
        if bool(band.get(HudDisclosureVocab.BELIEFS_PLACE_ANCHOR_KEY, false)) \
                and int(band.get(HudDisclosureVocab.BELIEFS_PLACE_X_KEY, -1)) == x \
                and int(band.get(HudDisclosureVocab.BELIEFS_PLACE_Y_KEY, -1)) == y:
            holders.append(band)
    return holders

## The tile card's `Sacred ground: ▰▰▰▱▱ hallowed` row, or `""` where the tile is not sacred ground
## (`belief_weight` 0). `bands` is unused by the line itself -- the tile's weight IS the holder's anchor
## weight on a held tile -- and stays so the producer's call shape is one for line and hover.
static func sacred_ground_line(tile_info: Dictionary, _bands: Array) -> String:
    var weight := float(tile_info.get("belief_weight", 0.0))
    if weight <= 0.0:
        return ""
    return "%s%s%s" % [SACRED_GROUND_ROW, DETAIL_KV_SEPARATOR, sacred_ground_bar(weight)]

## The whole-number stock each source holds on the tile, `[deaths, gatherings, monument]` (the
## dead-equivalent unit), a source that rounds to nothing reading 0.
static func sacred_source_counts(tile_info: Dictionary) -> Array[int]:
    var counts: Array[int] = []
    for source in SACRED_SOURCES:
        counts.append(maxi(0, roundi(float(tile_info.get(String(source["key"]), 0.0)))))
    return counts

## `From the dead 12 · from gatherings 3 · from the monument 2`: the sources' sentence, a zero source
## omitted, or `""` where none holds anything.
static func sacred_sources_sentence(tile_info: Dictionary) -> String:
    var counts := sacred_source_counts(tile_info)
    var parts: Array[String] = []
    for i in range(SACRED_SOURCES.size()):
        if counts[i] > 0:
            parts.append(String(SACRED_SOURCES[i]["format"]) % counts[i])
    if parts.is_empty():
        return ""
    var sentence := SACRED_SOURCES_SEPARATOR.join(parts)
    return sentence.substr(0, 1).to_upper() + sentence.substr(1)

## The filled blocks' split per source, `[dead, gatherings, monument]`, summing to `filled`: apportioned by stock
## (largest remainder), every stocked source keeping at least one block when `filled` allows. `[]` where the tile
## holds no stock to split.
static func sacred_sources_pips(counts: Array[int], filled: int) -> Array[int]:
    var total := 0
    var stocked := 0
    for count in counts:
        total += count
        if count > 0:
            stocked += 1
    var pips: Array[int] = []
    if total <= 0:
        return pips
    var remainders: Array[float] = []
    var assigned := 0
    for count in counts:
        var exact := float(filled) * float(count) / float(total)
        var whole := int(floor(exact))
        if count > 0 and filled >= stocked:
            whole = maxi(whole, 1)
        pips.append(whole)
        remainders.append(exact - floor(exact) if count > 0 else -1.0)
        assigned += whole
    while assigned < filled:
        var best := 0
        for i in range(pips.size()):
            if remainders[i] > remainders[best]:
                best = i
        pips[best] += 1
        remainders[best] = -1.0
        assigned += 1
    while assigned > filled:
        var widest := 0
        for i in range(pips.size()):
            if pips[i] > pips[widest]:
                widest = i
        pips[widest] -= 1
        assigned -= 1
    return pips

static func sacred_source_color(index: int) -> Color:
    match index:
        0:
            return HudStyle.BELIEF.darkened(SACRED_SOURCES_DEAD_DARKEN)
        2:
            return HudStyle.BELIEF.lightened(SACRED_SOURCES_MONUMENT_LIGHTEN)
        _:
            return HudStyle.BELIEF

## The Sacred ground row's value as BBCode: the bar's FILLED blocks coloured by source (dead, gatherings, monument),
## the empty blocks and the word in the row's value ink. `""` where the tile holds no stock to split (the row then
## draws its plain single-ink value). The same blocks and word `sacred_ground_bar` draws.
static func sacred_ground_run(tile_info: Dictionary) -> String:
    var weight := float(tile_info.get("belief_weight", 0.0))
    if weight <= 0.0:
        return ""
    var pips := HudDisclosureVocab.BELIEFS_BAR_PIPS
    var step := clampi(int(ceil(weight * float(pips))), 1, pips)
    var split := sacred_sources_pips(sacred_source_counts(tile_info), step)
    if split.is_empty():
        return ""
    var run := ""
    for i in range(split.size()):
        if split[i] > 0:
            run += "[color=#%s]%s[/color]" % [sacred_source_color(i).to_html(false),
                HudDisclosureVocab.BELIEFS_BAR_FILLED.repeat(split[i])]
    var rest := HudDisclosureVocab.BELIEFS_BAR_EMPTY.repeat(pips - step) + " " + HudDisclosureVocab.BELIEFS_BAR_WORDS[step - 1]
    return run + "[color=#%s]%s[/color]" % [HudStyle.INK_HEX, rest]

## The row's hover: who honours the ground, or that none of the player's bands does.
static func sacred_ground_hover(tile_info: Dictionary, bands: Array) -> String:
    var holders := sacred_ground_holders(bands, int(tile_info.get("x", -1)), int(tile_info.get("y", -1)))
    if holders.is_empty():
        return SACRED_GROUND_UNHELD_HOVER if float(tile_info.get("belief_weight", 0.0)) > 0.0 else ""
    var first := HudFormat.band_name(holders[0])
    match holders.size():
        1:
            return SACRED_GROUND_HONOURED_ONE_FORMAT % first
        2:
            return SACRED_GROUND_HONOURED_ONE_OTHER_FORMAT % first
        _:
            return SACRED_GROUND_HONOURED_MANY_FORMAT % [first, holders.size() - 1]

## Plain-language label for a morale cause (0=None,1=Terrain,2=Cold,3=Unrest,4=Culture,5=Cohesion,6=Leadership); "" for None or
## unknown. Shared by the drawer morale line and the losing-population alert reason.
## `terrain_rating` is the `TileHabitability` rating of the tile the band stands on; "harsh" is claimed
## only for Harsh/Hostile, and the default "" (unknown) reads plain.
static func morale_cause_label(cause: int, terrain_rating: String = "") -> String:
    match cause:
        DetailFormat.MORALE_CAUSE_TERRAIN:
            return DetailFormat.MORALE_CAUSE_LABEL_TERRAIN if rating_is_harsh(terrain_rating) \
                else DetailFormat.MORALE_CAUSE_LABEL_TERRAIN_PLAIN
        DetailFormat.MORALE_CAUSE_COLD:
            return DetailFormat.MORALE_CAUSE_LABEL_COLD if rating_is_harsh(terrain_rating) \
                else DetailFormat.MORALE_CAUSE_LABEL_COLD_PLAIN
        DetailFormat.MORALE_CAUSE_UNREST:
            return DetailFormat.MORALE_CAUSE_LABEL_UNREST
        DetailFormat.MORALE_CAUSE_CULTURE:
            return DetailFormat.MORALE_CAUSE_LABEL_CULTURE
        DetailFormat.MORALE_CAUSE_COHESION:
            return DetailFormat.MORALE_CAUSE_LABEL_COHESION
        DetailFormat.MORALE_CAUSE_WAR:
            return DetailFormat.MORALE_CAUSE_LABEL_WAR
        DetailFormat.MORALE_CAUSE_LEADERSHIP:
            return DetailFormat.MORALE_CAUSE_LABEL_LEADERSHIP
        _:
            return ""

## Human-readable food runway: the ∞ glyph when the source is not food-limited, otherwise a whole
## count of TURNS — spelled from the shared `FOOD_RUNWAY_UNIT`, which the Food-row tint guard in
## `_value_hex` also keys on, so the two can never disagree about the unit. One helper feeds every
## surface that shows it (the band Food line, the expedition Carried/Provisions rows, and the turn-orb
## starving alert), so the unit is stated in exactly one place.
static func food_turns_text(runway: float) -> String:
    if not BandFoodStatus.is_limited(runway):
        return FOOD_UNLIMITED_GLYPH
    # **UNDER ONE MEAL IS ITS OWN READING.** The sim's runway eats before the take lands, so a larder
    # below one meal answers the fraction of it the store covers (`0.83`) — the band goes hungry THIS
    # coming turn. Rounded, that read `1 turn`, which is a promise of a meal the band will not get.
    if runway < 1.0:
        return FOOD_RUNWAY_UNDER_ONE_FORMAT % FOOD_RUNWAY_UNIT
    var turns := int(round(runway))
    if turns == 1:
        return "%d %s" % [turns, FOOD_RUNWAY_UNIT]
    return "%d %ss" % [turns, FOOD_RUNWAY_UNIT]

## True when the band's morale warrants surfacing the itemized breakdown + recovery guidance: below
## the warn threshold, or falling by more than the trend epsilon.
static func morale_is_concerning(unit_data: Dictionary) -> bool:
    var morale := float(unit_data.get("morale", 1.0))
    var delta := float(unit_data.get("morale_delta", 0.0))
    return morale < BandFoodStatus.warn_morale() or delta <= -DetailFormat.MORALE_TREND_EPSILON


# =====================================================================================
#  BAND FOOD ARITHMETIC
#  Pure `band`-dict math, shared by the Food summary row, its breakdown, and the Band panel's
#  FOOD OUTLOOK chart — which is why it lives here rather than travelling with either one.
# =====================================================================================

## Net per-turn food flow: income − what the PEOPLE eat − what PREDATORS raided off the larder this
## turn. **The band's penned ANIMALS are not a term** — a pen is fed by its fenced footprint's grass
## and by hay, never from the food larder, so it cannot move this number.
##
## **THE TRANSFER TERMS ARE DELIBERATELY NOT TERMS HERE** (arc #527). Transfers are what CROSSED
## between larders — a past event, not a
## rate — and they are itemized as their own breakdown rows, one per link kind (`⇄ Local exchange` /
## `⇄ Trade route`), where a past event belongs. Folding them into this headline made it a different quantity
## from the runway printed BESIDE IT on the same row: the sim's `turnsOfFood` is computed from
## per-source income and excludes transfers entirely, so `-39.0/turn (20 turns)` would be two numbers
## on one line computing on different bases. Matching the sim's basis is the point.
##
## A shipment is also bounded only by the manifest the player builds — up to the whole larder —
## so a band with income 6
## and consumption 5 that sent 40 read `-39.0` in DANGER red with a WARN caret on an economy that had
## not changed, and `+1.0` again the next frame. **Closing the real gap is sim-side work** (issues
## #547 / #548 — the sim projecting a steady transfer forward), so until then this headline does NOT
## reflect a neighbour's recurring supply-network contribution, and no client-side fold-in may fake
## one.
##
## Positive → the larder is growing. The loss terms are the sim's own answers; the
## client must NOT re-derive them, and the full identity
## `larder_delta == income − consumption − food_spoiled − food_miscounted − food_left_behind + transfers`
## is pinned sim-side
## (`integration_tests/tests/{pen_food_ledger,spoilage_food_ledger,transfer_food_ledger}.rs`) — the
## BREAKDOWN is what states it in full, this headline being the steady rate rather than the ledger.
##
## ⛔ **THE DEBIT IS WHAT THE BAND NEEDED, NOT WHAT IT ATE** (the hand-to-mouth fix). The sim eats
## `min(need, larder)` BEFORE the turn's take lands, so a band whose larder is below its need goes
## hungry every turn while its income beats its need on average — and `income − eaten` then read
## `+0.64/turn` over a band that was starving. `food_consumption` is still what was EATEN and is still
## the larder identity's term (the breakdown's `Eaten` row); the RATE is income against the band's
## need, which is what says whether the band is feeding itself.
static func band_net_food(band: Dictionary) -> float:
    return band_food_income(band) \
        - band_food_need(band) \
        - band_food_spoiled(band) \
        - band_food_miscounted(band) \
        - band_food_left_behind(band)

## What the band NEEDED to eat this turn (`food_need`). Its `food_consumption` is what it ATE —
## `min(need, larder)` — and the gap between them is `band_food_shortfall`.
static func band_food_need(band: Dictionary) -> float:
    return float(band.get("food_need", 0.0))

## How far short of its need the band came this turn (`food_shortfall` = need − eaten, never
## negative). People die of it. The sim's answer, read — never recomposed from need and consumption.
static func band_food_shortfall(band: Dictionary) -> float:
    return maxf(float(band.get("food_shortfall", 0.0)), 0.0)

## Is the band going hungry? A shortfall the display can state (above the food-flow floor).
static func band_is_starving(band: Dictionary) -> bool:
    return band_food_shortfall(band) >= SourceForecast.FOOD_FLOW_MIN

## This turn's POOLED food, in minus out — the `pooled` crossings on `provisions`, off the per-cause
## list (`TradeLedger.cause_net`). The Local arm's four terms also carry a split's dowry; this does not.
static func band_pooled_food_net(band: Dictionary) -> float:
    return TradeLedger.cause_net(band, HudConst.STORE_ITEM_PROVISIONS, [HudTradeVocab.CAUSE_POOLED])

## The band's STEADY pooling term, food per turn, signed (`PopulationCohortState.poolingSteadyNet`): its
## share of its supply network's steady net minus its own steady net, `0` in no network. This — not
## this turn's lumpy crossings (`band_pooled_food_net`) — is the standing rate the sim's runway
## (`turnsOfFood`) walks, so the FOOD OUTLOOK chart reads it.
static func band_pooling_steady_net(band: Dictionary) -> float:
    return float(band.get("pooling_steady_net", 0.0))

## The STEADY total food income = Gathered + Hunted (Σ per-source realized average across the band's
## forage + hunt assignments). Summed from the SAME per-source realized values as the breakdown rows, so
## it equals Gathered + Hunted exactly — the honest long-run average of the lumpy per-turn take, so it
## does NOT swing. It feeds the headline net (`band_net_food` = income − Consumed −
## Spoiled − Left behind) and the `food_is_concerning` gate. **Deliberately summed from the rows rather than read off a band-level
## wire field** — a separately-computed total could drift from the Gathered/Hunted rows it sits above,
## and this way the headline equals them by construction. (A cohort-level `foodIncomeAverage` existed
## for one commit and was retired as redundant; do not reintroduce it.)
static func band_food_income(band: Dictionary) -> float:
    return sum_realized_yield(band, SourceForecast.LABOR_KIND_FORAGE) \
        + sum_realized_yield(band, SourceForecast.LABOR_KIND_HUNT)

## What rotted off this band this turn (food, `PopulationCohortState.foodSpoiled`) — larder food past
## its shelf life plus caravan packs that spoiled on the walk home. 0 when nothing rotted — the
## ledger then omits the row entirely.
static func band_food_spoiled(band: Dictionary) -> float:
    return float(band.get("food_spoiled", 0.0))

## What this band's food lost to miscount this turn (`PopulationCohortState.foodMiscounted`, #712) —
## the share of food moving through granaries and routes past the people's management room. 0 within
## room — the ledger then omits the row entirely.
static func band_food_miscounted(band: Dictionary) -> float:
    return float(band.get("food_miscounted", 0.0))

## What a long move left behind of this band's food (`PopulationCohortState.foodLeftBehind`, #732) —
## accumulated from the move command to the next turn frame, as the transfer pair is. 0 on a frame no
## long move preceded — the ledger then omits the row entirely.
static func band_food_left_behind(band: Dictionary) -> float:
    return float(band.get("food_left_behind", 0.0))

## Food that CROSSED IN from another band over the snapshot window
## (`PopulationCohortState.transferReceived`) — a supply-network pooling, a shipment landing, a
## party's pack coming home. 0 for a band nobody sent to.
##
## **THE WINDOW IS THE SNAPSHOT WINDOW, NOT THE TURN**, because a launch draw happens when a command
## is applied, between two published frames. The sim accumulates across exactly the interval a
## client's own `larder_delta` measures and clears after the capture.
##
## **NOTHING RENDERS THIS PAIR — the breakdown reads the per-turn twins below.** It is the term that
## closes the larder identity between two TURN frames, and it is legitimately `0.0` on any frame a
## command refreshed. A readout reading it shows a transfer for exactly as long as the player does
## nothing, then loses it.
static func band_transfer_received(band: Dictionary) -> float:
    return float(band.get("transfer_received", 0.0))

## …and what crossed OUT (`PopulationCohortState.transferSent`). Its own magnitude rather than a
## signed net with the term above: a band that both sends and receives in one window is doing
## something, and a net would render that as nothing having happened.
static func band_transfer_sent(band: Dictionary) -> float:
    return float(band.get("transfer_sent", 0.0))

## What crossed IN **on the turn** (`PopulationCohortState.transferReceivedTurn`) — the SUM across both
## link kinds, which is what `band_has_food_flow` gates the whole Food readout on. **No row is made of
## it any more**: the rows are the per-kind figures below, and this pair's remaining job is to answer
## *did any food cross at all this turn* in one read rather than four.
##
## **PER-TURN STATE ON THE COHORT, so a recapture re-reads it unchanged** — which is the whole
## difference from the accumulating twin above, and the reason the flow gate and the rows it protects
## go true and false together. On the turn's own frame the two agree exactly.
static func band_transfer_received_turn(band: Dictionary) -> float:
    return float(band.get("transfer_received_turn", 0.0))

## …and what left for them on the turn (`PopulationCohortState.transferSentTurn`). Two named
## magnitudes here as well, for the same reason the pair above are two.
static func band_transfer_sent_turn(band: Dictionary) -> float:
    return float(band.get("transfer_sent_turn", 0.0))

## ---- THE LINK EACH TRANSFER CROSSED (issue #548) ------------------------------------------------
##
## The turn's movement, split by the KIND OF LINK it crossed rather than by who was at the other end.
## **Four terms per account on the wire — each link kind, each direction, as its own magnitude — and
## ONE ROW PER KIND on the glass.** `DisclosureController._link_transfer_lines` nets each pair
## (received less sent) and emits a single signed row, so a camp that took three in and sent two out
## down its routes reads `+1.00`.
##
## **THE PAIRS STAY ON THE WIRE, and that is the point of splitting the two decisions.** The sim
## publishes what it counted; the readout decides what to show. Netting in the client costs nothing
## and keeps both figures available to any surface that later wants the gross pair.
##
## ⛔ **ONE ROW PER KIND IS THE DECIDED BEHAVIOUR, AND IT IS THE OPPOSITE OF THE RETIRED GENERIC
## PAIR'S RULE** — that pair was two rows on purpose, a direction each, and it is gone. **The
## consequence of netting is that a turn whose arrivals and departures cancel exactly shows no row for
## that kind**: the net falls under the account's floor and is omitted, like every other flow here.
##
## **THE LOCAL PAIR NEVER CANCELS ANYWAY.** `balance_commodity` puts a node in `sends` or in `wants`
## for a given commodity, never both, so at most one of that pair is non-zero on a turn. Nothing here
## special-cases it: a shape that holds because of an invariant one module away breaks silently when
## that invariant moves, and the cost of not exploiting it is a subtraction against zero.
const TRANSFER_LOCAL_RECEIVED_TURN_KEY := "transfer_local_received_turn"
const TRANSFER_LOCAL_SENT_TURN_KEY := "transfer_local_sent_turn"
const TRANSFER_ROUTE_RECEIVED_TURN_KEY := "transfer_route_received_turn"
const TRANSFER_ROUTE_SENT_TURN_KEY := "transfer_route_sent_turn"

## …and the FODDER larder's own four. Separate keys rather than one shared set: hay and grain cross
## the same links on the same turn in different amounts, and a ledger reading the other account's
## figure would be plausible on every frame.
const FODDER_TRANSFER_LOCAL_RECEIVED_TURN_KEY := "fodder_transfer_local_received_turn"
const FODDER_TRANSFER_LOCAL_SENT_TURN_KEY := "fodder_transfer_local_sent_turn"
const FODDER_TRANSFER_ROUTE_RECEIVED_TURN_KEY := "fodder_transfer_route_received_turn"
const FODDER_TRANSFER_ROUTE_SENT_TURN_KEY := "fodder_transfer_route_sent_turn"

## **THERE IS NO PRESENCE CHECK AND NO FALLBACK FORK.** `band_has_link_transfers` guarded a generic
## `From other bands` / `To other bands` pair for frames carrying none of the four keys; the decoder
## (`native/src/dict/population.rs::population_to_dict`) inserts all four unconditionally, so that arm
## was unreachable on any real snapshot and the only thing keeping it alive was a fixture that staged
## a state no server can send. Both ledgers now simply render the rows whose figures they were given.

## The LOCAL arm's four figures, on the per-turn basis every other row of both breakdowns is on. A row
## read off an accumulator vanishes the instant a dispatched command re-captures the frame — the defect
## issue #517 fixed on the food account, not to be reintroduced one ledger over.
##
## **THE ROUTE ARM HAS NO READER HERE ANY MORE** (issue #731). Its rows are split by the crossing's
## CAUSE — shipments, a party home, a party's rations — off `transfer_crossings`
## (`TradeLedger.cause_net`), so no surface reads the arm as one figure; the four `*_ROUTE_*_KEY`
## names above stay only as the spelling fixtures stage the wire shape with.
static func band_transfer_local_received_turn(band: Dictionary) -> float:
    return float(band.get(TRANSFER_LOCAL_RECEIVED_TURN_KEY, 0.0))

static func band_transfer_local_sent_turn(band: Dictionary) -> float:
    return float(band.get(TRANSFER_LOCAL_SENT_TURN_KEY, 0.0))

static func band_fodder_transfer_local_received_turn(band: Dictionary) -> float:
    return float(band.get(FODDER_TRANSFER_LOCAL_RECEIVED_TURN_KEY, 0.0))

static func band_fodder_transfer_local_sent_turn(band: Dictionary) -> float:
    return float(band.get(FODDER_TRANSFER_LOCAL_SENT_TURN_KEY, 0.0))

## The band's larder (provisions) as a float — the starting point of the food-outlook projection and
## the number the Food summary row prints (rounded there). Here beside the rest of the band food
## arithmetic the chart and the Food line share.
static func band_provisions(band: Dictionary) -> float:
    var stores_variant: Variant = band.get("stores", {})
    if stores_variant is Dictionary:
        return float((stores_variant as Dictionary).get(HudConst.STORE_ITEM_PROVISIONS, 0.0))
    return 0.0

## The band-wide merged arrival schedule: element-wise sum of every source's `arrival_schedule`, so
## slot i is ALL the food landing i+1 turns from now. Length = the longest schedule present (they are
## all `arrivals_horizon_turns` long in practice); empty when no source was projected, which is the
## signal to omit the Food-outlook block entirely rather than draw a flat starving line.
static func merged_arrival_schedule(band: Dictionary) -> PackedFloat32Array:
    var merged := PackedFloat32Array()
    for a in HudBandLaborState.labor_assignments_of(band):
        if not (a is Dictionary):
            continue
        var schedule := HudBandLaborState.as_schedule((a as Dictionary).get("arrival_schedule", null))
        if schedule.is_empty():
            continue
        if merged.size() < schedule.size():
            merged.resize(schedule.size())
        for i in range(schedule.size()):
            merged[i] += schedule[i]
    return merged

## True when the band carries a meaningful food flow (income, consumption, or pen feed above the
## floor) — so a decode miss reads as "no flow" (net readout + breakdown omitted, not zeroed).
##
## **The income term MUST be the same `band_food_income` the headline sums, not the wire's lumpy
## `food_income`.** They diverged once and it hid the readout exactly when it was needed: a starving
## band has `food_consumption` 0 (an empty larder debits nothing) and a whole-animal hunt pays 0 on a
## wait turn, so a band with a perfectly good STEADY income failed all three tests and lost its net
## line and breakdown entirely. Gate on the same number you display.
##
## **The transfer terms are the PER-TURN pair for that same reason** — they are what the two `⇄` rows
## render, and a gate on the accumulating pair goes false on a command-refreshed frame while the rows
## it protects still have values.
static func band_has_food_flow(band: Dictionary) -> bool:
    return band_food_income(band) >= SourceForecast.FOOD_FLOW_MIN \
        or float(band.get("food_consumption", 0.0)) >= SourceForecast.FOOD_FLOW_MIN \
        or band_food_need(band) >= SourceForecast.FOOD_FLOW_MIN \
        or band_food_spoiled(band) >= SourceForecast.FOOD_FLOW_MIN \
        or band_food_miscounted(band) >= SourceForecast.FOOD_FLOW_MIN \
        or band_food_left_behind(band) >= SourceForecast.FOOD_FLOW_MIN \
        or band_transfer_received_turn(band) >= SourceForecast.FOOD_FLOW_MIN \
        or band_transfer_sent_turn(band) >= SourceForecast.FOOD_FLOW_MIN

## Sum of per-source `realized_yield` (the STEADY per-source average, food/turn) across this band's
## labor assignments of one kind — the category total behind the Food breakdown (Gathered = forage,
## Hunted = hunt). Reads the steady average (not the lumpy `actual_yield`) so the rows don't swing AND
## sum to the steady headline income (`band_food_income`); falls back to `actual_yield` if absent.
static func sum_realized_yield(band: Dictionary, kind: String) -> float:
    var total := 0.0
    for a in HudBandLaborState.labor_assignments_of(band):
        if a is Dictionary and String((a as Dictionary).get("kind", "")).strip_edges().to_lower() == kind:
            var d := a as Dictionary
            total += float(d["realized_yield"]) if d.has("realized_yield") else float(d.get("actual_yield", 0.0))
    return total

# =====================================================================================
#  SHIPMENT ARITHMETIC (arc #527, issue #517)
#  What a trade party's packs are carrying, in the ONE expression the sim checks a manifest with.
#  Two surfaces ask it about the same pack — the compose sheet's live mass meter, which prices a
#  manifest before it is sent (`BandPanelController._trade_manifest_mass`), and the in-flight
#  `Carrying:` row, which reports one already walking (`BandDetailLines._shipment_summary_lines`) —
#  so it lives here, beside the band food arithmetic, for the reason that family does: two copies of
#  a formula are two answers about one pack.
# =====================================================================================

## **THE SIM'S OWN MASS EXPRESSION, HELD VERBATIM** — food counts as itself, every unit of hay costs
## `carry_fodder_weight` of pack space, and every unit of every material costs
## `carry_material_weight`. Both levers are per-cohort echoes of the sim's config, so
## a tuning change moves both surfaces and the server's refusal together.
##
## **THREE TERMS, ONE PER ACCOUNT** (issue #590). The accounts do not convert — a shipment's hay and
## its bread are two larders at the destination — so this is the ONLY place they meet, and they meet
## as PACK SPACE rather than as a quantity of anything. Nothing on screen may sum them.
##
## **NO TERM ALONE IS THE MASS**, and reading one as the whole is what this exists to stop: a party
## carrying 2 food and 10 hide against a cap of 12 is FULL, and a row dividing the 2 by the 12 renders
## a full pack as one-sixth full. Dropping the HAY term is the same defect with the opposite sign — it
## under-prices the manifest, so this client's own meter says a load fits that the server refuses.
static func shipment_mass(food: float, fodder: float, fodder_carry_weight: float,
        material_total: float, material_carry_weight: float) -> float:
    return food + fodder * fodder_carry_weight + material_total * material_carry_weight

## Σ of an IN-FLIGHT party's per-material cargo amounts (`expedition_cargo_materials`, the wire's
## per-material total across the batches it holds). **A pack-space input, never a readout** — the
## materials are rendered one term per material and are never summed on screen, a total of hide and
## bone being the retired trade axis under a new name.
static func shipment_cargo_material_total(unit_data: Dictionary) -> float:
    var total := 0.0
    for row_variant in unit_data.get("expedition_cargo_materials", []):
        if row_variant is Dictionary:
            total += float((row_variant as Dictionary).get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
    return total

## The mass an in-flight party's cargo store weighs — `shipment_mass` over the THREE wire accounts and
## the cohort's own two carry-weight levers, so the `Carrying:` row's numerator is the number the
## compose sheet's meter showed for the same manifest.
static func shipment_cargo_mass(unit_data: Dictionary) -> float:
    return shipment_mass(
        float(unit_data.get("expedition_cargo_food", 0.0)),
        shipment_cargo_fodder(unit_data),
        float(unit_data.get("carry_fodder_weight", 0.0)),
        shipment_cargo_material_total(unit_data),
        float(unit_data.get("carry_material_weight", 0.0)))

## The HAY an in-flight party is carrying (`expedition_cargo_fodder`, issue #590) — the third cargo
## account, in FODDER units against the destination's fodder larder. **Never added to
## `expedition_cargo_food`**: a herd cannot eat its keepers' bread, so the two are quoted as separate
## terms wherever they are shown and meet only inside `shipment_mass`, as pack space.
static func shipment_cargo_fodder(unit_data: Dictionary) -> float:
    return float(unit_data.get("expedition_cargo_fodder", 0.0))

# =====================================================================================
#  **THE BAND TRADE ARITHMETIC IS RETIRED** (arc #527)
#  `band_trade_stock` / `sum_realized_trade` / `band_trade_income` / `band_has_trade_flow` went with
#  the `TRADE_GOODS` commodity and the `trade_yield` wire fields they read. There is no scalar to put
#  in their place and there must not be one: a harvest's non-food product is MATERIALS, which the band
#  holds as `material_batches` (one pile per material per rating) and which the Crafting panel reads
#  as such. Summing them into a band-wide "goods" figure would be this family back under a new noun.
# =====================================================================================

## Food is "concerning" when the larder is net-draining OR the runway is below the warn threshold —
## mirroring `morale_is_concerning`'s below-warn / falling gate. It no longer auto-EXPANDS anything
## (a popover that pops itself open on a snapshot would be worse than the clipping it replaced); it
## marks the row's caret WARN, so a row with something worth reading still says so at a glance.
static func food_is_concerning(band: Dictionary) -> bool:
    var turns := float(band.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
    return band_net_food(band) < 0.0 \
        or band_is_starving(band) \
        or (BandFoodStatus.is_limited(turns) and turns < BandFoodStatus.warn_turns())

## Is the band's FODDER larder worth opening right now — **the food test, on the fodder account**.
## Draining at all, or a runway inside the shared warn line, exactly as `food_is_concerning` reads it,
## through the SAME `BandFoodStatus` thresholds the runway is tinted by. That sameness is the point:
## the `Fodder:` row's own amber `need` clause is retired, so "worrying" is one rule for both larders
## and the two cannot disagree about what it looks like.
static func fodder_is_concerning(band: Dictionary) -> bool:
    var turns := float(band.get("turns_of_fodder", BandFoodStatus.UNLIMITED_TURNS))
    return band_net_fodder(band) < 0.0 \
        or (BandFoodStatus.is_limited(turns) and turns < BandFoodStatus.warn_turns())

## What the band's fodder larder is doing per turn: grown, less eaten, plus the hay LOCAL crossings
## bring in on net. The ONE subtraction of those terms in the client, so the caret's verdict and the
## popover's rows cannot describe different turns.
##
## ⛔ **LOCAL ONLY, NEVER ROUTE — the crossing term is `turns_of_fodder`'s and must stay there.** The
## sim's runway reads `fodder_store ÷ (last_fodder_drain − income − net local crossings)`, so a rate
## omitting the local net puts the two on different bases: a band whose hay is rising because a
## neighbour feeds it shows a lengthening runway beside a negative rate, on the same row.
## `fodder_is_concerning` tints the `Fodder:` caret from this and `FactionRollup` PRINTS it as a
## signed per-turn figure, so the disagreement is on screen twice.
##
## ⛔ **THE RUNWAY COUNTS DOWN THE DRAIN; THIS RATE SUBTRACTS THE NEED, AND THEY ARE NOT THE SAME
## TERM.** `last_fodder_drain` is what the herds actually drew, while `fodder_need` is the bill the
## row states. So the two agree on every band whose store covers its herds, and diverge where it does
## not: the sim publishes the no-drain sentinel (∞ turns) for a band with no herd eating fodder while
## this reads the bill. **The need is deliberate on this side**: it is the term
## that carries the alarm, and it is the figure every `Fodder:` reader — row, caret and rollup —
## states.
##
## The rule the sim states and this matches exactly: **local crossings are a rate and count; route
## crossings are events and do not.** Two camps within reach pool every turn for as long as they stay
## there, so projecting that forward is what a forecast is for; a shipment lands once, and annualising
## one delivery into a standing per-turn rate is the mistake arc #527 refused. There is deliberately
## no sim-side method netting both arms, and none here.
##
## **THE FOOD ACCOUNT IS NOT ON THIS BASIS AND IS NOT BEING BROUGHT ONTO IT.** `band_net_food`
## excludes transfers by arc #527's decision; the two larders answering the same question differently
## is that decision's consequence, not a drift to be tidied away.
static func band_net_fodder(band: Dictionary) -> float:
    return float(band.get("fodder_income", 0.0)) \
        - float(band.get("fodder_need", 0.0)) \
        + band_fodder_transfer_local_received_turn(band) \
        - band_fodder_transfer_local_sent_turn(band)

## The band's standing FODDER stock — the fodder twin of `band_provisions`, and here for the same
## reason: the band's own `Fodder:` row, its gate and the faction page's rollup all state this stock,
## and three `band.get("fodder_store", …)` calls are three chances to read a renamed key in two of
## them. **A stock, not a rate** — render it through `SourceForecast.format_fodder`.
static func band_fodder_store(band: Dictionary) -> float:
    return float(band.get("fodder_store", 0.0))

## ---- THE DORMANT FODDER ROW, AT BOTH SCALES ------------------------------------------------------
##
## `Fodder: —`, dim, and that is the whole row. The band's own page renders it for a band with no
## fodder economy (`BandDetailLines.unit_summary_lines`) and the FACTION page renders
## it when NO band on the roster has one (`FactionRollup._fodder_line`) — one builder, because two
## surfaces spelling "there is no fodder here" two ways is the disagreement this state was added to
## remove. A faction reading `Fodder: 0.0 · +0.0 /turn` in full ink while every one of its bands read
## a dim dash is what it looked like before, and it read as a defect.
##
## **THE VALUE IS A DASH AND NEVER A ZERO.** The live format on an empty larder renders
## `Fodder: 0.0  (∞)`, and a full-ink zero beside a healthy infinity reads as *this has fodder and is
## fine* — the opposite of what the state means. The em-dash is the glyph this HUD already uses for an
## account with no quantity to state (`HudComposeVocab.YIELD_LOCKED_GLYPH`, the wild patch's
## unbankable hay; `HudFloraVocab.STOCK_UNKNOWN_GLYPH`, a fogged stock), read from that const rather
## than typed again.
##
## **THE DIM IS A SELF-TINTED RUN INSIDE THE VALUE CELL**: `_value_hex`'s `Fodder` case keys on the RUNWAY spelling
## and leaves anything else in neutral ink, so the row has to carry its own colour.
const FODDER_DORMANT_ROW_FORMAT := HudDisclosureVocab.DETAIL_ROW_FODDER + ": [color=#%s]%s[/color]"

const FODDER_DORMANT_VALUE := HudComposeVocab.YIELD_LOCKED_GLYPH

## The dormant row's hover, per surface.
const FODDER_DORMANT_HOVER_FACTION := "Fodder for tamed and penned herds. None of your bands holds or uses any yet."
const FODDER_DORMANT_HOVER_BAND := "This band holds no fodder and keeps no herd that eats it."

## The dormant row, and the WHOLE of that state: a dim dash, and nothing a caller can add to it. It
## takes no arguments for that reason — there is no per-faction, per-band or per-render fact left in
## the row to vary.
##
## **IT CARRIES A ROW-SCOPED HOVER, filed by the CALLER.** The old pair of hovers (a lock and
## a calm *no fodder yet*) answered for the whole block, so a paragraph about HAY popped out from under a
## cursor resting on Growth, Morale or Food. Hovers are per-row now (`Context.row_tooltips`, keyed by the
## row's own key, worn through `hover_wrap` / `wire_row_hovers`), so the row states what it is on hover
## alone. This builder stays argument-free and returns the row; the caller files the sentence under
## `HudDisclosureVocab.DETAIL_ROW_FODDER`: `FODDER_DORMANT_HOVER_FACTION` on the faction page,
## `FODDER_DORMANT_HOVER_BAND` on a band's page.
##
## **THE RUNWAY CONTEXT IS DELIBERATELY LEFT ALONE.** Callers reset `Context.fodder_turns` to `NAN`
## per render; writing a real `turns_of_fodder` for this row (999 for anything that drains nothing)
## would tint the dash HEALTHY green through `_value_hex`'s runway branch — a calm reading of an
## account that does not exist.
##
## **IT REGISTERS NO DISCLOSURE AND MUST NOT**, which is the caller's half of the contract: there is
## no flow to put behind a caret, and a caret over an empty pull-down is worse than no pull-down.
static func fodder_dormant_row() -> String:
    return FODDER_DORMANT_ROW_FORMAT % [HudStyle.INK_DIM_HEX, FODDER_DORMANT_VALUE]

## Does this band have a FODDER ECONOMY at all — **does it HOLD hay, or does it OWE a hay bill?**
##
## **THE ROW NO LONGER HANGS ON THIS, AND THAT IS THE WHOLE OF THE CHANGE.** It was the gate on
## whether the `Fodder:` row rendered at all; the row is unconditional now (a band that cannot do
## fodder yet renders it DORMANT, so the account is discoverable before there is one), and this test
## says which of the two the row is. Its other readers are unmoved: `BandDetailLines` still refuses to register a disclosure without it.
##
## It lives here, beside the fodder arithmetic, because the faction rollup asks it too — one test
## behind every spelling of "this band has a fodder larder", so no two surfaces can disagree about
## when one exists.
##
## Each term takes `FODDER_FLOW_MIN` rather than the food-scale `FOOD_FLOW_MIN`: this account renders
## at ONE decimal, so the finer floor admits a store that then prints as `Fodder: 0.0`.
static func band_has_fodder_economy(band: Dictionary) -> bool:
    return band_fodder_store(band) >= SourceForecast.FODDER_FLOW_MIN \
        or float(band.get("fodder_need", 0.0)) >= SourceForecast.FODDER_FLOW_MIN

## ---- THE BAND'S STANDING MATERIAL BILL (`docs/plan_standing_upkeep.md` §2.7) ---------------------
##
## **WORK WAS NEVER THE WHOLE PRICE.** A pen frays its fence every turn it stands; a road washes out.
## The band's holdings therefore owe a rate in GOODS beside the rate in hands, and this is the ledger
## that answers it: what is wanted, what arrives, and what is on the shelf — per good.
##
## ⛔ **THE SIM SUMS `material_upkeep_need` AND THIS CLIENT MUST NOT.** It is `fodder_need`'s own rule
## for `fodder_need`'s own reason: herd rows are FOG-FILTERED, so a total rebuilt here from the pens
## on screen silently drops one out of sight the band still owes for. Every accessor below reads the
## published band figure and folds nothing.
##
## ⛔ **AND NOTHING IS EVER SUMMED ACROSS GOODS.** Six hurdles and two rope are not eight of anything —
## that total is the retired trade axis under a new name, and it is the flattening the whole materials
## model exists to refuse. The row's headline names ONE good; the popover states them all, one block
## each.
const BAND_MATERIAL_UPKEEP_NEED_KEY := "material_upkeep_need"
const BAND_MATERIAL_UPKEEP_INCOME_KEY := "material_upkeep_income"
const BAND_MATERIAL_STORE_KEY := "material_store"

## The keys one bill ROW carries, beside `SourceForecast.MATERIAL_PAYOFF_ID_KEY`. Named because the
## row is produced here and read by three surfaces (the band row, its popover, the faction rollup).
const MATERIAL_BILL_NEED_KEY := "need"
const MATERIAL_BILL_INCOME_KEY := "income"
const MATERIAL_BILL_STORE_KEY := "store"
const MATERIAL_BILL_RUNWAY_KEY := "turns"

## **THIS BAND'S BILL, ONE ROW PER GOOD IT OWES** — `[{material_id, need, income, store, turns}]`, in
## the wire's own order, `[]` for a band holding nothing that eats a good.
##
## **THE GOODS ARE THE ONES `need` NAMES, and no others.** A band may hold a store of flint it owes
## nothing for; that is the Crafting panel's rail to state, not a standing bill. Income and store are
## looked up per good against the need — an ABSENT entry in either is a real ZERO (the sim drops a
## ledger row holding nothing), which is the worst reading there is and exactly what a `has()` gate
## would skip.
##
## **THE RUNWAY IS THE FOOD ROW'S IDEA ON THIS ACCOUNT**: the shelf against the gap the arrivals do
## not cover, `BandFoodStatus.UNLIMITED_TURNS` where the goods arrive at least as fast as they are
## eaten — the same `∞` the two larders spell, so a player learns the mark once.
static func band_material_bill(band: Dictionary) -> Array[Dictionary]:
    var income := _material_amounts(band.get(BAND_MATERIAL_UPKEEP_INCOME_KEY, []))
    var store := _material_amounts(band.get(BAND_MATERIAL_STORE_KEY, []))
    var rows: Array[Dictionary] = []
    for row in SourceForecast.material_payoff_rows(band.get(BAND_MATERIAL_UPKEEP_NEED_KEY, [])):
        var id := String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))
        var need := float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))
        if need < SourceForecast.MATERIAL_FLOW_MIN:
            continue
        var arriving := float(income.get(id, 0.0))
        var held := float(store.get(id, 0.0))
        rows.append({
            SourceForecast.MATERIAL_PAYOFF_ID_KEY: id,
            MATERIAL_BILL_NEED_KEY: need,
            MATERIAL_BILL_INCOME_KEY: arriving,
            MATERIAL_BILL_STORE_KEY: held,
            MATERIAL_BILL_RUNWAY_KEY: material_runway(held, need, arriving),
        })
    return rows

## **THE GOOD IN THE WORST STATE — the one the row headlines**, `{}` when the band owes nothing. The
## shortest runway wins, because that is which good runs out first and therefore which one a player
## has to act on; ties keep the wire's order, which is the sim's own id order.
static func band_material_worst(band: Dictionary) -> Dictionary:
    var worst := {}
    for row in band_material_bill(band):
        if worst.is_empty() or float(row[MATERIAL_BILL_RUNWAY_KEY]) \
                < float(worst[MATERIAL_BILL_RUNWAY_KEY]):
            worst = row
    return worst

## Does this band hold anything that eats a good? The ONE gate behind every spelling of "there is a
## standing bill here", so the band row, its popover and the faction rollup cannot disagree.
static func band_has_material_upkeep(band: Dictionary) -> bool:
    return not band_material_bill(band).is_empty()

## One good's runway: the shelf against the gap the arrivals leave. `UNLIMITED_TURNS` — the `∞` both
## larders already spell — where nothing is draining, which is a band whose bench and fields keep up.
static func material_runway(store: float, need: float, income: float) -> float:
    var gap := need - income
    if gap < SourceForecast.MATERIAL_FLOW_MIN:
        return BandFoodStatus.UNLIMITED_TURNS
    return store / gap

## A `MaterialPayoff` list as `{material_id: amount}`. Private because a LOOKUP is a reading aid and
## never a payload: nothing outside this file may iterate it, or the per-good rows stop being the
## contract.
static func _material_amounts(raw: Variant) -> Dictionary:
    var amounts := {}
    for row in SourceForecast.material_payoff_rows(raw):
        amounts[String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))] = float(
            row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))
    return amounts

## Per-row-per-band disclosure key — also the `[url]` meta payload and the popover's identity.
static func breakdown_key(kind: String, band: Dictionary) -> String:
    return "%s:%d" % [kind, int(band.get("entity", -1))]

## True when the band's growth warrants surfacing the itemized breakdown: its birth rate has fallen
## below the warn bucket. Mirrors `food_is_concerning` / `morale_is_concerning` — it EXPANDS nothing
## (the popover never pops itself open), it only tints the row's caret WARN so a row worth reading
## says so at a glance. A band with no reading yet is never "concerning": no data is not a famine.
static func growth_is_concerning(band: Dictionary) -> bool:
    if not BandFoodStatus.fertility_is_projected(band):
        return false
    return band_fertility(band) < BandFoodStatus.warn_fertility()

## The band's fertility MULTIPLIER — the product of the three exported factors, i.e. its birth rate as
## a share of the base `birth_rate` the sim would otherwise apply. The factors combine by PRODUCT, not
## by sum (unlike the morale contributions), which is the whole reason the breakdown rows below are
## spelled as `x0.60` multipliers rather than signed percentages: read down the disclosure and they
## multiply out to this headline. Returns the neutral 1.0 when the sim published no reading.
static func band_fertility(band: Dictionary) -> float:
    if not BandFoodStatus.fertility_is_projected(band):
        return BandFoodStatus.FERTILITY_NEUTRAL
    return float(band.get("fertility_hunger", BandFoodStatus.FERTILITY_NEUTRAL)) \
        * float(band.get("fertility_reserve", BandFoodStatus.FERTILITY_NEUTRAL)) \
        * float(band.get("fertility_trend", BandFoodStatus.FERTILITY_NEUTRAL)) \
        * HudLineageVocab.ceiling_factor(band)

## Does the Growth multiplier read as nothing at the shown precision (whole percent)? Then the row says
## `Births stopped`. Starvation (hunger 0) and a full breeding ceiling (ceiling 0) both land here.
static func growth_is_stopped(band: Dictionary) -> bool:
    return fertility_is_stopped(band_fertility(band))

## The same test on a bare multiplier - the faction page's weighted mean goes through it too.
static func fertility_is_stopped(fertility: float) -> bool:
    return int(round(fertility * GROWTH_PERCENT_SCALE)) == 0

## The Growth value for a bare multiplier: `150% of normal`, or `Births stopped`.
static func growth_text_for(fertility: float) -> String:
    if fertility_is_stopped(fertility):
        return GROWTH_STOPPED_TEXT
    return (GROWTH_VALUE_SHORT_FORMAT + GROWTH_ROW_ANCHOR_SUFFIX) % int(round(fertility * GROWTH_PERCENT_SCALE))

## The Growth VALUE for the full row: `150% of normal`, or `Births stopped`.
static func growth_value_text(band: Dictionary) -> String:
    if growth_is_stopped(band):
        return GROWTH_STOPPED_TEXT
    return (GROWTH_VALUE_SHORT_FORMAT + GROWTH_ROW_ANCHOR_SUFFIX) % int(round(band_fertility(band) * GROWTH_PERCENT_SCALE))

## One `    ▼ ×0.60  short rations`-style fertility breakdown row. It reuses the morale breakdown's
## indent + ▲/▼ sign glyph so `detail_bbcode`'s shared indented-sub-line branch tints it (▲ above
## neutral = healthy green, ▼ below = amber) with no parallel styling path — but the VALUE is a
## multiplier, not a signed delta, because these factors multiply. Three signed percentages that
## refuse to add up to the headline would invite exactly the arithmetic they cannot support.
static func fertility_breakdown_row(factor: float, label: String) -> String:
    var glyph := DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH if factor > BandFoodStatus.FERTILITY_NEUTRAL \
        else DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH
    return FERTILITY_BREAKDOWN_ROW_FORMAT % [DetailFormat.MORALE_BREAKDOWN_INDENT, glyph, factor, label]

## **DOES THIS BAND STATE ITS KIT AT ALL?** — `has()`, never `> 0`, because a dry kit is a real and
## important reading and only an ABSENT field means "not stated". One test behind the Kit row and its
## disclosure, so a band cannot show one without the other.
static func band_states_kit(band: Dictionary) -> bool:
    return not (band.get(KIT_ITEM_CONDITIONS_KEY, []) as Array).is_empty()

## The band's hunt crews, best-equipped first. Empty for a cohort that publishes none (a snapshot
## predating the field), which every reader below treats as *nothing to say*.
static func band_hunt_crews(band: Dictionary) -> Array:
    return band.get(HUNT_CREWS_KEY, []) as Array

## **THE BAND'S HUNT HEAD COUNT** — `Σ` the crews' workers, which is the sim's own denominator and the
## only one on the wire. Never re-derived from a labor assignment: the crews are what the take was
## resolved against, so a second count could disagree with the split it is the denominator for.
static func band_hunt_headcount(band: Dictionary) -> float:
    var total := 0.0
    for crew in band_hunt_crews(band):
        total += maxf(float(crew.get(HUNT_CREW_WORKERS_KEY, 0.0)), 0.0)
    return total

# **RETIRED: `kit_workers_holding(band, item_id)`** — the bare per-item people count, `0` where the
# band published no row. It had no caller at any point this file has been under review, and its own
# doc said why it could never have one: *"a `0` is three different sentences — nobody staffed on the
# job, the band owns none, or no quoted kit carries the item — so this number alone never states a
# shortfall"*. [`kit_coverage`] is what states one, and it reads
# [`KIT_ITEM_WORKERS_HOLDING_KEY`] itself against a published denominator, which is the only reading
# that separates those three sentences. The KEY is live and stays; only this accessor went.

## **HOW FAR AN ITEM REACHES INTO THE ROWS THAT USE IT** — `{stated, holding, short, headcount}`, all
## three counts WHOLE PEOPLE, `stated` false when there is nothing to say.
##
## **THE DENOMINATOR IS PUBLISHED, NOT DERIVED — AND EVERY JOB COMES THROUGH HERE.**
## `workers_on_quoted_job` is the head count of the rows the item is quoted over — every assignment
## whose RESOLVED kit carries it — folded out of the SAME per-row coverages that produced
## `workers_holding`, so the pair provably describes ONE set of rows and a basket's shortfall is
## stated exactly the way a spears shortfall is. The hunt had a private path while
## `Σ hunt_crews.workers` was the only job head count on the wire; it does not any more, and it must
## not grow one back — a second denominator is a second answer.
##
## ⛔ **THE PAIR IS NO LONGER QUOTED AT A JOB'S DEFAULT KIT, AND THE NAMES DID NOT CHANGE WITH IT.**
## Both fields used to be resolved against `default_kits.<job>` and tie-broken by the cohort's
## `kit_id`. A band running two `trapping` hunt rows therefore read `4 of 8` on SPEARS — gear no row
## was carrying — and `0 of 0` on TRAPS, which this very contract defines as *nobody is staffed*. The
## same band reads `traps 4 of 8` and a silent `spears 0 of 0` now, and nothing here had to change to
## get it: the fields are summed over the carrying rows sim-side.
##
## **THE ZEROS ARE A RENDERING CONTRACT** (`.claude/rules/core_sim/equipment.md`):
## - `workers_on_quoted_job == 0` → **NOBODY IS STAFFED on a row that carries it.** `0 of 0` is not a
##   shortfall — a band with no gatherers needed no basket and none went unheld — so it must not tint
##   anything, and **nothing may divide by it**. That is this function's early return, and it is also
##   what an item NO row carries (a bench tool; `spears` on a band with no big-game row) reads.
## - a POSITIVE denominator with `workers_holding == 0` → the real shortfall, and the sharpest one:
##   those rows are staffed and every worker on them is at the unequipped tier. It renders `0 of 4`.
##
## **THE THREE COUNTS ARE APPORTIONED, NOT ROUNDED INDEPENDENTLY.** Both halves are fractional, and
## rounding each on its own gives a `4 of 17` whose remainder is 13 — the largest-remainder split is
## the same reason the PEOPLE brackets sum to the band's own size.
static func kit_coverage(band: Dictionary, item_id: String) -> Dictionary:
    var blank := {"stated": false, "holding": 0, "short": 0, "headcount": 0}
    for row in band.get(KIT_ITEM_CONDITIONS_KEY, []):
        if String(row.get(KIT_ITEM_ID_KEY, "")) != item_id:
            continue
        var staffed := maxf(float(row.get(KIT_ITEM_ON_QUOTED_JOB_KEY, 0.0)), 0.0)
        if staffed <= HUNT_CREW_WORKER_EPSILON:
            return blank
        var holding := minf(maxf(float(row.get(KIT_ITEM_WORKERS_HOLDING_KEY, 0.0)), 0.0), staffed)
        # The two halves partition those rows' own head count, so that is the target they must sum to.
        var parts := HudFormat.apportion_people_to(
            [holding, staffed - holding], int(round(staffed)))
        return {"stated": true, "holding": parts[0], "short": parts[1],
            "headcount": parts[0] + parts[1]}
    return blank

## Is this item still equipped? The schema's own rule and the only test there is (see `KIT_DRY`).
##
## **An item with no published row reads as DRY, not as equipped.** A missing row means the server
## never confirmed the gear; promising a kitted tier on that silence is the failure this whole model
## exists to prevent, so it errs toward the unequipped answer.
## ⛔ **OWNERSHIP IS `count`, NOT A NON-ZERO CONDITION.** This asked `kit_condition(...) > KIT_DRY`,
## which reports an item the band owns NONE of as one it owns and has worn out — so a role card for a
## band with no clubs read `Clubs dry`. `snapshot.fbs` is explicit: *`remaining == 0` means owns none,
## never "owns one that is dry" — a batch with no units left is removed*, and `count` is the field
## published beside it precisely so a client need not infer ownership from a condition.
##
## The condition is still the answer where the band states no `count` at all: that is a ledger this
## client has not been given rather than a claim of ownership either way, and the old reading is the
## conservative one there.
static func kit_is_equipped(band: Dictionary, item_id: String) -> bool:
    var owned := kit_units_owned(band, item_id)
    if owned != KIT_UNITS_UNSTATED:
        return owned > 0
    return kit_condition(band, item_id) > KIT_DRY

## One item's remaining condition, `KIT_DRY` when the band publishes no row for it.
static func kit_condition(band: Dictionary, item_id: String) -> float:
    for row in band.get(KIT_ITEM_CONDITIONS_KEY, []):
        if String(row.get(KIT_ITEM_ID_KEY, "")) == item_id:
            return float(row.get(KIT_ITEM_REMAINING_KEY, KIT_DRY))
    return KIT_DRY

## One kit's condition as the Kit ROW says it — the whole number, or the word for a kit that has run
## out. **Never a bar, never a fraction of a maximum**: performance is flat until expiry, so a filled
## gauge would draw a taper the model does not have.
static func kit_condition_face(band: Dictionary, item_id: String) -> String:
    return String.num(kit_condition(band, item_id), KIT_CONDITION_DECIMALS) \
        if kit_is_equipped(band, item_id) else KIT_DRY_FACE

## One `    ▲ Spears 87 — attack 20` breakdown row. Through the SAME ▲/▼ sign glyphs the food and
## morale breakdowns tint by, so the popover has one two-tone rule rather than a per-family one.
##
## **THE GLYPH ASKS WHETHER THE ITEM IS SOUND, NOT WHETHER IT EXISTS.** It used to be a bare
## `equipped` test; a partly-armed band's spears are equipped and are *also* the band's biggest
## problem, so a shortfall takes ▼ (WARN ink over the whole row) exactly as a dry item does. The two
## states then say WHICH they are in words — `— bare hands` for the cliff, the coverage clause for the
## shortfall — rather than being told apart by the glyph.
##
## `role` is composed by the caller from THAT KIT's own tier. It is a parameter rather than a lookup
## here on purpose: the wrong pairing (a sled quoting the forage carry) is the defect this arc keeps
## reproducing, so the pairing is written once per kit at the one call site and is assertable there.
static func kit_breakdown_row(band: Dictionary, item_id: String, label: String,
        role: String) -> String:
    var equipped := kit_is_equipped(band, item_id)
    var coverage := kit_coverage(band, item_id)
    var short := int(coverage["short"]) > 0
    var glyph := MORALE_CONTRIB_NEGATIVE_GLYPH if (not equipped or short) \
        else MORALE_CONTRIB_POSITIVE_GLYPH
    var suffix := "" if equipped else KIT_BARE_HANDS_SUFFIX
    if short:
        # **NOBODY HOLDING IT GETS ITS OWN SENTENCE.** `only 0 of 4 workers carry one` is arithmetic
        # where "none of your 4" is the fact, and this is the reading the pair exists to make sayable.
        suffix += KIT_COVERAGE_BREAKDOWN_NONE_FORMAT % coverage["headcount"] \
            if int(coverage["holding"]) <= 0 \
            else KIT_COVERAGE_BREAKDOWN_FORMAT % [coverage["holding"], coverage["headcount"]]
    return KIT_BREAKDOWN_ROW_FORMAT % [MORALE_BREAKDOWN_INDENT, glyph, label,
        kit_condition_face(band, item_id), role + suffix]

## One `    ▲ +0.48  Gathered`-style breakdown row (morale-indent + sign glyph → shared tint path).
static func food_breakdown_row(value: float, label: String) -> String:
    return _breakdown_row(value, SourceForecast.format_signed(value), label)

## The FODDER larder's breakdown row — the same indent, the same ▲/▼ and the same tint as the food
## row above, with the number at the FODDER account's own resolution (`format_fodder`, one decimal).
##
## **THE SHAPE IS SHARED AND THE RESOLUTION IS NOT.** Every convention that makes a breakdown row
## READ as one is common (`_breakdown_row`), so the two ledgers cannot drift apart on the glyph, the
## indent or the sign; but a fodder rate is a one-decimal quantity wherever the client prints it
## (`SourceForecast.format_fodder` — its stock and its rate share that renderer), and printing
## `+5.00 Grown` under a `100.0` stock would state the same account at two precisions.
static func fodder_breakdown_row(value: float, label: String) -> String:
    return _breakdown_row(value, SourceForecast.format_signed_fodder(value), label)

## ---- THE STANDING MATERIAL BILL'S BREAKDOWN ROWS -------------------------------------------------
##
## The `Upkeep:` popover's shape, one block per good: the good's NAME, then what is wanted, then what
## arrives, then what is on the shelf. Three producers because the three lines are three kinds of
## statement — a heading, a signed flow, a stock — and the renderer tells them apart by exactly that.

## The block's heading — the good, capitalised, on its own full-width line. **NOT indented**, which is
## what keeps it out of `detail_bbcode`'s signed-sub-line branch and reading as the thing the rows
## under it are about. **A material names itself**: the catalogue ships no display word, so the id IS
## the noun (`SourceForecast.PICKER_MATERIAL_PRODUCT_FORMAT`'s rule).
static func material_bill_heading(material_id: String) -> String:
    return material_id.substr(0, 1).to_upper() + material_id.substr(1)

## One SIGNED term of the block — `    ▼ -0.05  Wanted`. The shared indent and the ▲/▼ the sign picks,
## exactly as the food and fodder ledgers' rows, so the three accounts cannot drift apart on the
## glyph. Materials print at `MATERIAL_BILL_DECIMALS` and are trimmed, which is finer than either
## larder because a fence's mending bill is `0.05` a turn and a one-decimal rendering would read `0.1`.
##
## **ZERO IS A CREDIT, NOT A DEBIT** — `SourceForecast._rate_sign`'s rule, spelled the same way here
## because it is the same question. Material income is EMPTY on the shipped default, so a band that
## owes hurdles and finishes none renders this row at exactly `0.0`; on the strict test that read
## `▼ −0  Arriving` in amber, which states the opposite of what is happening on all three of sign,
## glyph and ink. The glyph comes from `_breakdown_row` and the ink from the glyph, so the boundary
## has to be the same `>=` in both places or the row disagrees with itself.
static func material_bill_row(value: float, label: String) -> String:
    return _breakdown_row(value, MATERIAL_BILL_SIGNED_FORMAT % [
        SourceForecast.RATE_SIGN_POSITIVE if value >= 0.0 else SourceForecast.RATE_SIGN_NEGATIVE,
        format_trimmed(absf(value), MATERIAL_BILL_DECIMALS)], label)

## The block's STOCK line — `    2  On the shelf`. It carries the shared indent and **NO SIGN**, which
## is what routes it to the neutral ink: a stock is neither good news nor bad, and the runway on the
## summary row above already said which. Deliberately not `_breakdown_row`, whose whole job is to pick
## a ▲/▼ — a stock has no direction to pick one from.
static func material_bill_stock_row(value: float) -> String:
    return "%s%s  %s" % [MORALE_BREAKDOWN_INDENT,
        format_trimmed(value, MATERIAL_BILL_DECIMALS), MATERIAL_LABEL_STORE]

## The three labels, in the order a player asks them: what the band's holdings want, what its sources
## and its bench bring in, and what is left on the shelf between the two.
const MATERIAL_LABEL_WANTED := "Wanted"
const MATERIAL_LABEL_ARRIVING := "Arriving"
const MATERIAL_LABEL_STORE := "On the shelf"

## A material figure's precision, and the sign it wears. Two decimals is what every material readout in
## this client prints at, and one step finer than the shipped pen's 0.05-a-turn fence bill — a coarser
## rendering would show that whole rate as a rounding artefact.
const MATERIAL_BILL_DECIMALS := 2
const MATERIAL_BILL_SIGNED_FORMAT := "%s%s"

## ⛔ **THE SIGNS ARE `SourceForecast.RATE_SIGN_*` AND ARE NOT RE-SPELLED HERE.** They used to be a
## local pair, and the minus in it was the TYPOGRAPHIC U+2212 while `format_signed` writes the ASCII
## hyphen — so the band popover printed `−0.05` for the very account the faction page's Upkeep row
## printed `-0.08` for, one glyph apart in the character a player reads first. A material bill is the
## third account on the convention those two consts already exist to hold, not a fourth spelling of it.

## Is this band's standing bill worth opening — **the food test, on the material account**. A good
## arriving slower than it is eaten, or a shelf inside the shared warn line, read through the SAME
## `BandFoodStatus` thresholds both larders' carets read. One rule for every account that can run out,
## which is what stops three surfaces disagreeing about what worrying looks like.
static func material_upkeep_is_concerning(band: Dictionary) -> bool:
    var worst := band_material_worst(band)
    if worst.is_empty():
        return false
    var turns := float(worst[MATERIAL_BILL_RUNWAY_KEY])
    return BandFoodStatus.is_limited(turns) and turns < BandFoodStatus.warn_turns()

## The shape BOTH ledgers' breakdown rows have: the shared indent, the ▲/▼ the sign picks, the
## already-formatted magnitude and the label. It takes the number as TEXT because the two accounts
## round differently and nothing else about the row does.
##
## **ZERO TAKES THE ▲**, matching the `+` that `SourceForecast._rate_sign` and `material_bill_row`
## both put in front of it — a zero income is not a debit. It is decided HERE for every account
## because `detail_bbcode`'s indented branch reads the GLYPH to pick the ink, so a row whose sign and
## glyph disagreed would also be tinted against its own number.
static func _breakdown_row(value: float, magnitude: String, label: String) -> String:
    var glyph := DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH if value >= 0.0 else DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH
    return "%s%s %s  %s" % [DetailFormat.MORALE_BREAKDOWN_INDENT, glyph, magnitude, label]


# =====================================================================================
#  PURE LINE PRODUCERS
#
#  The detail-line producers that turned out to hold no HUD state at all once their single
#  reach-out was threaded in as a parameter (`world_herds` for the herd drawer's danger bars,
#  the already-resolved `target_herd` for the expedition delivery lines). The STATEFUL producers
#  — the band summary rows, which read the labor model and register disclosures — live in
#  `BandDetailLines` instead.
# =====================================================================================

## The HERD drawer's rows. The split with the roster row above this drawer: the ROW carries identity
## (species glyph + name) and STAFFING (`1 🏹`) — so no `Herd` / `Species` row here, which would be
## the same name a second time. The SIZE class lives here because the row's one meta slot now belongs
## to the staffing count, and the drawer is where the facts that don't fit the row live. Everything
## below it is what the row can't show anyway: the herd's state.
##
## `world_herds` is THREADED IN (it is only ever forwarded to `append_danger_component_lines`, whose
## Attack/Defense bars normalize against the roster) — the same treatment the tint `Context` gets, and
## what makes this producer pure. Callers pass `HudBandLaborState.world_herds()`.
##
## **THE `assigned_keepers` PARAMETER IS GONE** (`docs/plan_standing_upkeep.md` §2.5). It carried the
## `maintain` crews summed across the player's bands, and maintenance left the tile: a managed herd
## is held out of its band's `husbandry` pool, so the drawer's own `Keeping:` row states this herd's
## share of it and the `Keepers:` row states the demand alone. Nothing in this producer needs a
## caller-supplied head count any more.
## **`unstaffed_build` IS THREADED IN FOR THE SAME REASON `world_herds` IS** — it is a fact about the
## player's LABOR ROW, which a pure producer over one herd dict cannot see, and it is the herd drawer's
## half of the declared-but-unstaffed readout: the rung a band has promised here and put nobody on
## (`HudBandLaborState.unstaffed_build_hunt`, `IMPROVEMENT_NONE` for none). It renders the Husbandry or
## Corral row that a meter of zero would otherwise suppress entirely; see `BUILD_UNSTARTED_VALUE`.
## `build_crew` is the SECOND labor fact this pure producer cannot see, threaded in for the same
## reason `unstaffed_build` is: `BUILD_METER_HOLDS` is a crew treading water with a crew on it and a
## build **parked on purpose** without one, and only the first is a hazard
## (`docs/plan_standing_upkeep.md` §4.6a). `BUILD_CREW_NONE` is the safe default and the honest one for
## a caller that was not told — on this web the wire cannot publish `HOLDS` with a crew on it at all,
## no animal rung declaring a `meter_decay`, so a staffed herd never reaches the fork.
##
## **`ctx` IS AN OUT-PARAMETER FOR THE ROW HOVERS AND NOTHING ELSE** — the `Context` the host is about
## to render this list through, filled here because the producer that knows a rung is slipping is the
## one that wrote its row (`Context.row_tooltips`). A caller with no host context passes none, and
## every line comes back exactly as before.
static func herd_summary_lines(herd_data: Dictionary, world_herds: Array,
        unstaffed_build: String = SourceForecast.IMPROVEMENT_NONE,
        build_crew: int = SourceForecast.BUILD_CREW_NONE,
        ctx: Context = null, blocked_floor: float = BLOCKED_FLOOR_UNKNOWN,
        builder_name: String = "") -> Array[String]:
    var lines: Array[String] = []
    # A predator is a hunter, not quarry — the SAME `prey_sense_radius > 0` signal the map's prey-sense
    # ring keys on (carnivore == 4, herbivore == 0). A herbivore's drawer is byte-for-byte unchanged.
    var is_predator := int(herd_data.get("prey_sense_radius", 0)) > 0
    var size_class := String(herd_data.get("size_class", "")).strip_edges()
    if size_class != "":
        var size_format := HERD_SIZE_CLASS_PREDATOR_FORMAT if is_predator else HERD_SIZE_CLASS_FORMAT
        lines.append("%s: %s" % [HERD_SIZE_ROW, size_format % size_class.capitalize()])
    # The stock row carries what is standing vs the K its range supports as a `current / max` pair —
    # the convention the tile card's own `Foraging` / `Grazing` rows use, and now in the same unit the
    # hunt sheet answers in (see `HERD_STOCK_ROW`). K is derived each turn from the graze on the
    # herd's range; an overgrazed herd has `biomass > K`, so the pair honestly reads `current > max`
    # (e.g. `15 / 11`) — a FEATURE that makes the overshoot visible in the numbers (the ⚠ row below
    # spells out the consequence), and the reason this is a PAIR rather than a fill percentage. Guard:
    # a herd momentarily on barren range derives K = 0, so `carrying_capacity <= 0` falls back to the
    # bare `X` (never `X / 0`) and suppresses the overgrazing test below.
    #
    # **THE ECOLOGY PHASE RIDES THIS ROW** rather than standing as one of its own, exactly as it does
    # on the two food-web stock rows above it (`HudFloraVocab.STOCK_PHASE_CLAUSE_FORMAT`, whose
    # comment carries the reasoning): the phase is a condition OF the stock, and `_value_hex` keys
    # both row names to `ecology_value_hex`, which matches the phase word wherever in the value it
    # sits. So folding costs no styling fork.
    var corralled := RungQuotes.is_enclosed(herd_data)
    var carrying_capacity := float(herd_data.get("carrying_capacity", 0.0))
    var biomass: float = float(herd_data.get("biomass", 0.0))
    var phase := String(herd_data.get("ecology_phase", "")).strip_edges().to_lower()
    if biomass > 0.0:
        var body_mass := float(herd_data.get("body_mass", 0.0))
        var head := SourceForecast.animal_count(biomass, body_mass)
        var stock_row := HERD_STOCK_ROW if head != SourceForecast.ANIMAL_COUNT_NONE \
            else HERD_STOCK_BIOMASS_ROW
        var current := head if head != SourceForecast.ANIMAL_COUNT_NONE else int(round(biomass))
        var value := str(current)
        if carrying_capacity > 0.0:
            # The ceiling counts in the SAME unit as the stock above it, or the pair states a ratio
            # between two different things. `animal_count`'s floor-at-one applies to it too: a range
            # that supports less than one body still supports one.
            var ceiling := SourceForecast.animal_count(carrying_capacity, body_mass) \
                if head != SourceForecast.ANIMAL_COUNT_NONE else int(round(carrying_capacity))
            value = "%d / %d" % [current, ceiling]
        if phase != "":
            value = HudFloraVocab.STOCK_PHASE_CLAUSE_FORMAT % [value, ecology_phase_label(phase)]
        lines.append("%s: %s" % [stock_row, value])
    # The grazing range — WHY the herd is this size (the tiles it grazes / derives K over). A CORRALLED
    # herd doesn't roam-graze a range, so its Range row + overgrazing test are meaningless (its K is a
    # frozen pen-time value); the penned herd keeps the merged `Biomass: X / Y` pair, plainly.
    if not corralled:
        var range_radius := int(herd_data.get("graze_range_radius", 0))
        lines.append("%s: %s" % [HERD_RANGE_ROW, graze_range_label(range_radius)])
    # Overgrazing: biomass exceeds what the range can sustainably feed (both numbers sim-provided — the
    # client compares, it does NOT re-derive the ecology). Suppressed for a corralled herd and when K is
    # unknown. The `X / Y` pair above already shows X > Y; this row states the consequence.
    if not corralled and carrying_capacity > 0.0 and biomass > carrying_capacity * (1.0 + OVERGRAZE_EPSILON):
        lines.append(OVERGRAZING_WARNING)
    # Predators Phase 0 — the four RAW combat components (strength ≠ danger), shown for EVERY herd
    # (a rabbit reads all-empty, a mammoth reads high-attack/high-fights-back/zero-aggressive — the
    # "deadly to hunt, no camp threat" story at a glance). No verdict word; each row is a relative bar
    # + the raw value, Elevation-style.
    append_danger_component_lines(lines, herd_data, world_herds)
    # Grazing 2d-δ — how far up the husbandry ladder THIS species can climb gates the whole section.
    # A WILD-ceiling herd shows NO husbandry track at all (just the hunt-only hint); a PASTORAL one
    # keeps the domestication track but can never be penned (hint where Corral would sit); a PEN one
    # (or empty/absent) shows the full ladder, exactly as before.
    # **THE LADDER IS THE HERD'S OWN `rung_quotes`** (issue #175): one row per rung above the root that
    # the species' husbandry ceiling admits, in climb order, so a fourth step the config adds draws a row
    # here with no edit. A WILD-ceiling herd admits no rung and shows NO husbandry track (just the
    # hunt-only hint); a ceiling short of the top keeps the rows below it and states where the species
    # stops; a herd with no ceiling shows the full ladder.
    var herd_prefix: String = HudComposeVocab.BARE_FORECAST_PREFIX
    var herd_quotes := RungQuotes.quotes(herd_data, herd_prefix)
    var admitted_quotes: Array[Dictionary] = []
    for herd_quote in herd_quotes:
        if RungQuotes.admits(herd_data, herd_prefix, herd_quote):
            admitted_quotes.append(herd_quote)
    if admitted_quotes.is_empty():
        lines.append(HUSBANDRY_WILD_PREDATOR_HINT if is_predator else HUSBANDRY_WILD_HINT)
    else:
        # **ONE ROW PER LIVE METER, AND THE TURNS LEAD IT** (issue #545) -- the animal twin of the tile
        # card's rows, through the same `rung_row_value` fork, so a rung's four hazard states cannot be
        # worded one way on a patch and another on a herd. **BOTH ROWS RENDER WHEN BOTH METERS ARE
        # LIVE**: a herd holding a finished Tame while its pen goes up states `Husbandry: Domesticated
        # 100%` over `Corral: ~40 turns (8%)` -- one row would silently drop either the rung you hold or
        # the build in flight.
        for quote in admitted_quotes:
            var verb := RungQuotes.verb_of(quote)
            var reached := bool(quote.get(RungQuotes.KEY_REACHED, false))
            var progress := clampf(float(quote.get(RungQuotes.KEY_PROGRESS, 0.0)), 0.0, 1.0)
            var declared := verb != "" and unstaffed_build == verb
            var enclosed := RungQuotes.has_trait(quote, RungQuotes.TRAIT_ENCLOSED)
            var row_key := herd_rung_row_key(quote)
            # Another people's taming in progress: the row names whose it is, in warn ink -- the patch
            # card's rule, asked through the same predicate.
            var foreign_owner := RungQuotes.foreign_owner(herd_data, herd_prefix)
            if foreign_owner != RungQuotes.NO_FOREIGN_OWNER and not reached:
                if progress > BUILD_METER_EMPTY:
                    lines.append("%s: %s" % [row_key, foreign_rung_value(foreign_owner, progress, builder_name)])
                continue
            var rung_label := rung_built_label(verb, herd_data, herd_prefix)
            if reached and enclosed:
                # A PENNED herd is a managed population: it eats its fenced footprint's grass plus
                # whatever fodder its keeper carries in. The rung row states the RUNG and nothing else
                # (it wore the starving face beside its own build meter, which read as two unrelated
                # percentages); the pen is fenced LAND, so its footprint and the `Fed:` row follow.
                # A pen fenced to a size tier is named by that tier (`Ranch 100%`), not as a plain pen.
                var tier_row := RungQuotes.current_size_tier(herd_data, herd_prefix)
                var built_enclosed_value := rung_row_value(herd_data, herd_prefix, verb,
                    SourceForecast.SOURCE_KIND_HERD,
                    ("%s %s" % [CORRAL_GLYPH, String(tier_row.get("label", ""))]) if not tier_row.is_empty() else rung_label,
                    true, CORRAL_PROGRESS_COMPLETE,
                    SourceForecast.BUILD_CREW_NONE, SourceForecast.IMPROVEMENT_NONE)
                lines.append("%s: %s" % [row_key, built_enclosed_value])
                note_lapsed_hover(ctx, row_key, built_enclosed_value, CORRAL_PROGRESS_COMPLETE,
                    SourceForecast.meter_rot_per_turn(herd_data, herd_prefix))
                note_under_kept_hover(ctx, row_key, herd_data, herd_prefix,
                    SourceForecast.SOURCE_KIND_HERD, verb)
                var pen_radius := int(herd_data.get("pen_radius", 0))
                var footprint_tiles := int(herd_data.get("pen_footprint_tiles", 0))
                lines.append("%s: %s" % [PEN_FOOTPRINT_ROW, PEN_FOOTPRINT_FORMAT % [pen_radius, footprint_tiles]])
                lines.append_array(pen_tier_lines(herd_data, herd_prefix))
                lines.append("%s: %s" % [PEN_FEED_ROW, pen_feed_value(herd_data)])
                if ctx != null and PenStatus.is_starving(PenStatus.fed_fraction(herd_data)):
                    ctx.row_tooltips[PEN_FEED_ROW] = pen_fed_row_hover(herd_data)
            elif reached or progress > BUILD_METER_EMPTY or declared:
                # **A HERD NOBODY IS ON READS AS *HELD* HERE, and that is the sim's own `-2`**
                # (`docs/plan_standing_upkeep.md` section 4.6a): no animal rung declares a `meter_decay`,
                # so an animal meter never goes backwards and an abandoned build is parked where it was
                # left, which is a decision rather than a failure and takes no mark.
                var rung_value := rung_row_value(herd_data, herd_prefix, verb,
                    SourceForecast.SOURCE_KIND_HERD, rung_label, reached, progress,
                    build_crew if not reached else SourceForecast.BUILD_CREW_NONE,
                    unstaffed_build if not reached else SourceForecast.IMPROVEMENT_NONE)
                lines.append("%s: %s" % [row_key, rung_value])
                note_lapsed_hover(ctx, row_key, rung_value, progress,
                    SourceForecast.meter_rot_per_turn(herd_data, herd_prefix))
                note_under_kept_hover(ctx, row_key, herd_data, herd_prefix,
                    SourceForecast.SOURCE_KIND_HERD, verb)
                # …and, on a row with no REMEDY to state, what the ladder is buying. The remedy wins the
                # slot outright when both apply: a herd shedding animals is not asking what a finished
                # rung would be worth.
                if not enclosed and RungQuotes.has_trait(quote, RungQuotes.TRAIT_DOMESTICATED) \
                        and ctx != null and not ctx.row_tooltips.has(row_key):
                    var payoff := husbandry_payoff_hover(herd_data, herd_prefix)
                    if payoff != "":
                        ctx.row_tooltips[row_key] = payoff
                if not reached:
                    lines.append_array(build_gear_lines(herd_data, herd_prefix))
                    # …and, on a BLOCKED queue alone, what frees it.
                    lines.append_array(build_blocked_lines(herd_data, herd_prefix,
                        SourceForecast.SOURCE_KIND_HERD, MORALE_BREAKDOWN_INDENT, blocked_floor,
                        world_herds))
        # **THE CONSEQUENCE OF AN UNDER-KEPT HERD IS THE ONE KEEPER FACT THAT SURVIVED THE `Keepers:`
        # ROW** (issue #545): this fires ONLY when the herd's own crew failed to keep it
        # (`SourceForecast.is_under_kept`, the same test the work board's warning makes), and it is the
        # only place in the client that says animals are drifting off. It carries the head count
        # because a head count only matters when it is short.
        if int(herd_data.get("herders_needed", 0)) > 0 \
                and RungQuotes.domestication_progress(herd_data, herd_prefix) > BUILD_METER_EMPTY \
                and SourceForecast.is_under_kept(herd_data, herd_prefix):
            lines.append(HERDERS_SHED_FORMAT % SourceForecast.keepers_wanted(
                herd_data, herd_prefix))
        # A ceiling short of the top of the ladder says where the species stops -- those rungs are
        # withheld outright, not gated, because no work or craft will ever raise them.
        if admitted_quotes.size() < herd_quotes.size():
            lines.append(herd_ceiling_hint(herd_data, herd_prefix))
    # **NO `Position` ROW.** These lines render in ONE place — the tile card's subject drawer — and
    # the card's own header states the hex two rows above them (`TILE (34, 24)`), so a herd stating
    # it again was the same coordinate pair twice on one card. `Next waypoint` below is a different
    # fact — where it is HEADING, which nothing else on the card says — and stays.
    # **WHAT THIS HERD IS ABOUT TO LOSE IS ON THE RUNG ROW ITSELF NOW** — `⚠ drifting` beside the
    # meter, with the role that pays it on that row's hover. The `At risk:` row that used to stand
    # here, its shortfall and its countdown are retired; `HERDERS_SHED_FORMAT` above is what still
    # states the consequence in a sentence, and it states it once.
    var next_x := int(herd_data.get("next_x", -1))
    var next_y := int(herd_data.get("next_y", -1))
    if next_x >= 0 and next_y >= 0:
        lines.append("Next waypoint: (%d, %d)" % [next_x, next_y])
    return lines

## An Active-expeditions row's hover text: everything the glyphs encode, in words — the mission, the
## phase + what it means, and the click affordance.
##
## `target_herd` is the party's OWN target resolved from the snapshot herd list ({} when it has none
## or the herd is gone) — threaded in for the same reason `world_herds` is: this layer holds no
## snapshot state. Callers pass `HudBandLaborState.expedition_target_herd(exp)`.
##
## `denial_view` is the same already-answered forecast the parties strip's `Collapse:` row renders,
## handed in for the same reason (`expedition_collapse_line`). A DENIAL party's orders are just "this
## herd, these hands", so what its hover adds is the one thing the row cannot show: the collapse
## verdict. `join_tooltip_lines` drops the `""` a scout or a shipment answers here, so neither gains a
## line.
static func expedition_row_tooltip(exp: Dictionary, phase: String, target_herd: Dictionary,
		denial_view: Dictionary = {}) -> String:
    var mission := String(exp.get("expedition_mission", "")).strip_edges().to_lower()
    var collapse_line := expedition_collapse_line(exp, target_herd, denial_view) \
        if mission == HudExpeditionVocab.EXPEDITION_MISSION_DENY else ""
    # An envoy's hover states the proposal it carries, whole.
    var envoy_line := HudDealingsVocab.ENVOY_TERMS_FORMAT % HudDealingsVocab.terms_text(
        Dictionary(exp.get("envoy_terms", {}))) \
        if mission == HudExpeditionVocab.EXPEDITION_MISSION_ENVOY else ""
    return HudFormat.join_tooltip_lines([
        expedition_mission_label(mission), envoy_line, HudFormat.status_tooltip_line(phase, mission), collapse_line,
        EXPEDITION_ROW_FOCUS_HINT])

## **THE IN-FLIGHT DENIAL READOUT** (`docs/plan_denial_raid.md` §3) — the collapse verdict. A denial
## party publishes no delivery forecast, deliberately: its question is not when food arrives, it is
## whether the herd goes past the point of no return.
##
## **THE ANSWER IS HANDED IN, AND THAT IS WHAT KEEPS THIS LAYER STATIC.** The sim publishes no
## per-party collapse field and the pre-launch denial TABLE this row used to read is gone — the
## forecast is a request/response on the command socket now (`ForecastQuery`). A query needs a request
## id, a staleness rule and a socket, and a formatter that held any of the three would be a controller;
## so the PARTIES STRIP asks on the launched party's own behalf (a detached party is a band, so
## `DenialRaidForecastQuery` takes it unchanged) and passes the answer down. It is the treatment
## `target_herd` already gets one argument to the left, for the same reason.
##
## `view` is `ForecastQuery.view()`'s `{state, answer, error}`. Every state renders SOMETHING once the
## party is a denial party with a live target: the verdict when it is ready, and otherwise the row
## saying whether the answer is still coming or has failed — a row that appeared only on success would
## pop into the strip a frame after it opens and change its height under the player.
##
## `""` when the target is gone from telemetry (the `Target:` row above already says the herd is not
## there), for a ready answer the sim priced at no party at all, and for an EMPTY `view` — which is a
## caller with no query seam to ask through (the Occupants drawer, a preview harness), not a question
## awaiting an answer. Rendering the pending row for one would promise a number nothing will deliver.
##
## The value carries its OWN `[color]`, the `_band_food_line` precedent: the verdict's severity is a
## fact about the forecast and not about the row KEY, so it cannot come from `_value_hex`'s key registry.
##
## **IT PASSES NO BAND TO THE FORECAST, SO THE VERDICT READS "…of raiding" RATHER THAN "…from launch"**
## — and that is the honest span here, not an omission. The launch sheet adds the OUTBOUND WALK because
## it knows where the party is starting from; this party has already left, its remaining walk is not on
## the wire, and adding the walk from the HOME
## BAND's tile would quote a leg the party may have finished turns ago. `denial_forecast` names the span
## it is quoting either way, so the two surfaces cannot be read as the same clock.
static func expedition_collapse_line(exp: Dictionary, target_herd: Dictionary,
        view: Dictionary) -> String:
    if target_herd.is_empty() or view.is_empty():
        return ""
    var state := String(view.get("state", ForecastQuery.STATE_PENDING))
    if state == ForecastQuery.STATE_PENDING:
        return "%s %s" % [DENIAL_COLLAPSE_ROW, HudComposeVocab.DENIAL_FORECAST_PENDING]
    if state == ForecastQuery.STATE_FAILED:
        return "%s %s" % [DENIAL_COLLAPSE_ROW,
            HudComposeVocab.FORECAST_FAILED_FORMAT % String(view.get("error", ""))]
    var answer: Dictionary = view.get("answer", {})
    # **THE PARTY IS HANDED IN FOR THE FORECAST HORIZON AND FOR NOTHING ELSE** — still no band, so still
    # no travel term and still the "…of raiding" span. The horizon is a global lever echoed onto every
    # cohort, so this launched party answers it exactly as its home band would; without it the verdict
    # falls back to naming a clock the player cannot see.
    var forecast := SourceForecast.denial_forecast(target_herd,
        answer.get("at_composed", {}), {}, 0, false, exp)
    var verdict := SourceForecast.denial_verdict_bbcode(forecast,
        SourceForecast.herd_display_name(target_herd))
    if verdict == "":
        return ""
    return "%s %s" % [DENIAL_COLLAPSE_ROW, verdict]
