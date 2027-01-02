class_name HudLandPanelVocab
extends RefCounted

## Every word and number of the land panel (`LandPanelModel`, `LandPanel`, `LandPanelController`).

const PANE := &"land_panel"

# ---- model kinds -------------------------------------------------------------
const KIND_LAND := "land"
const KIND_REMEMBERED := "remembered"
const KIND_UNEXPLORED := "unexplored"
const KIND_BAND := "band"
const KIND_PARTY := "party"
const KIND_FOREIGN := "foreign"
const KIND_OWN_ARMY := "own_army"
const KIND_RIVAL := "rival_army"
const KIND_FORCE := "force"
const KIND_BATTLE := "battle"
const KIND_HERD := "herd"

# ---- actions (`{ACTION: <one of these>, ...}`) --------------------------------
const ACTION := "type"
const ACT_DOOR := "door"
const ACT_ROAD := "road"
const ACT_HERD := "herd"
const ACT_PEOPLE := "people"
const ACT_SELECT := "select"
const ACT_PAGE := "page"
const ACT_JOB := "job"
const ACT_MORE := "more"
const ACT_VERB := "verb"
const ACT_PARTY_MOVE := "party_move"
const ACT_RECALL := "recall"
const ACT_ATTACK := "attack"
const ACT_RECON := "recon"
const ACT_RECON_RECALL := "recon_recall"
const ACT_BATTLE := "see_battle"
const ACT_STEP := "step"
const ACT_KIND := "kind"

# ---- column order: lower first ------------------------------------------------
const RANK_DANGER := 0
## Something amiss that is not yet danger: said first after it, in plain ink.
const RANK_WARNING := 1
const RANK_WORKED := 2
const RANK_BUILDABLE := 3
const RANK_PLAIN := 4
## The stores not yet built, last.
const RANK_BUILD := 5

const MAX_COLUMNS := 5
const MAX_COLUMNS_SMALL := 4
## A column narrower than this is not drawn; the rest stand behind "N more".
const MIN_COLUMN_WIDTH := 170.0
const MAX_COLUMN_PITCH := 267.24
const COLUMN_GAP := 10.0
## Kept clear at a column's right edge by a control that would reach the next one.
const PICK_AIR := 12.0

# ---- layout, px inside the panel (Job.dc.html) --------------------------------
## The text block's top in a full panel, which the words' own heights are written against.
const CONTENT_TEXT_TOP := ScreenLayout.PANEL_HEIGHT - ScreenLayout.TEXT_HEIGHT
const HEADING_TOP := 164.0
const HEADING_HEIGHT := 40.0
const HEADING_GAP := 26
## Between one quiet word's comma and the next word.
const QUIET_GAP := 6
const VERB_TOP := 160.0
const VERB_HEIGHT := 48.0
const VERB_GAP := 24
const CLOSE_TOP := 158.0
const CLOSE_GAP := 8.0
const COLUMN_TOP := 208.0
const NAME_ROW := 28.0
const FIGURE_ROW := 36.0
const EXTRA_ROW := 15.0
const BAR_PAD := 4.0
const BAR_INSET := 24.0
const FIGURE_SIDE_GAP := 6
const COLUMN_ROW_GAP := 0
const UNDER_TUCK_TOP := -5
const UNDER_TUCK_FOOT := -10
const PIP_ROW := 18.0
const STEPPER_ROW := 44.0
const STEPPER_TOP_PULL := -3
const STEPPER_WORD_GAP := 4
const ACTIVE_UNDERLINE := 4.0

# ---- the painting (Job.dc.html) ------------------------------------------------
const PAINTING_BOX := Rect2(40, 16, 1260, 320)
const PAINTING_SIZE := Vector2(1260, 840)
const PAINTING_FADE_X := Vector4(0.0, 0.09, 0.84, 1.0)
const PAINTING_FADE_Y := Vector4(0.0, 0.16, 0.40, 0.70)
const PAINTING_FADE_ALPHAS := Vector4(0.0, 1.0, 1.0, 0.0)
const BAND_TOP := 116.0
const BAND_FADE_X := Vector4(0.0, 0.07, 0.86, 1.0)
const BAND_Y_STOPS := Vector4(0.0, 0.30, 1.0, 1.0)
const BAND_Y_ALPHAS := Vector4(0.0, 0.66, 0.52, 0.52)
const PAINTING_FADE_SECONDS := 0.2

# ---- words --------------------------------------------------------------------
const UNEXPLORED := "Unexplored"
const REMEMBERED := "remembered"
const UP_TO := "up to %s"
const OF := "of %s"
## The hex view's stock words: `90 of 100 standing`, `412 of 600 here`.
const STANDING := "%s standing"
const STOCK_LEFT := "%s of %s here"
const HERE := "here"
const HAND := "hand"
const HANDS := "hands"
const SIDE_JOIN := ", "
## A rate at one decimal, as the panel states every rate.
const RATE := "%+.1f"
## The least rate `RATE` shows as other than nothing.
const RATE_LEAST := 0.05
const RATE_FOOD := "%s food"
## What a higher rung pays a turn with the source held steady; a job's "with these hands" figure is the
## crew's own take.
const KEPT_A_TURN := "a turn, for good"
const RATE_GOOD := "%s %s"
const STORED := "%s of %s %s"
const UNIT_FOOD := "food"
const UNIT_GOODS := "goods"
## The one column of the stores not yet built.
const BUILD := "Build"
const BRANCH_FOOD_STORES := "food_stores"
## Habitability ratings that are not words for ground by themselves.
const HABITABILITY_WORDS := {"harsh": "harsh land", "hostile": "hostile land"}
const AT_WAR := "at war with you"
## The site category that names the hex.
const LANDMARK := "landmark"
const LOST_IN_ONE := "lost in 1 turn"
const LOST_IN := "lost in %d turns"
const LOST_NOW := "lost this turn"
const THING_LOST := "%s %s"
const THING_PATCH := "patch"
const DRIFTS_NOW := "Animals drift off from this turn."
const DRIFTS_IN_ONE := "Animals drift off in 1 turn."
const DRIFTS_IN := "Animals drift off in %d turns."
const SHORT := "%s short"
const BUILDING_TURNS := "building, %d turns"
const BUILDING_TURN := "building, 1 turn"
const BUILDING := "building"
const BUILDERS := "%d building"
const FOOD_A_TURN := "%s food a turn"
const SENDS_THEM := "%s them"
const SENDS := "sends"
const AT_MOST := "at most"
const BY_A_RIVER := "by a river"
## The stone floor rung is named for what lies there, not for the act.
const CLIMATE_JOIN := ", "
## What stands between the band and the degrees in the climate chip's words.
const CLIMATE_SEPARATOR := " · "
const PLANTS_JOIN := "%s and %s"
const NO_MAX := "no limit"
const NAME_GRAZING := "Grazing"
const NAME_PLANTS := "Plants"
const NAME_ROAD := "Road"
const NAME_SACRED := "Sacred ground"
const MORE := "%d more"
const WIDTH_MIN_SCALE := 0.78

## A job column's `FORM` says which column it is; the widths are the view's. No form takes an even share.
const FORM := "form"
const FORM_LADDER := "ladder"
const FORM_KIND_HANDS := "kind_hands"
const FORM_NEW_CROP := "new_crop"
## Panel column widths, as the boards space them. A herd's rung names are long, with their cost beside them
## (`FORM_LADDER`), and the new crop's is wide enough for `Wild Tubers` between its arrows.
const COLUMN_WIDTHS := {"hands": 228.0, "stand": 268.0, "kit": 196.0, "priority": 196.0, "improve": 196.0,
	"crop": 196.0, "keep": 260.0, "places": 150.0, "holds": 268.0, "needs": 300.0, "keeper": 228.0, "who": 228.0,
	"condition": 228.0, FORM_LADDER: 290.0, FORM_KIND_HANDS: 300.0, FORM_NEW_CROP: 240.0}
## …and what a column's own controls need, below which the next column goes to the next page.
const COLUMN_MIN_WIDTHS := {"hands": 208.0, "stand": 208.0, "kit": 176.0, "crop": 176.0, "keep": 208.0,
	"needs": 208.0, FORM_KIND_HANDS: 208.0, FORM_NEW_CROP: 224.0}


static func column_width(column: Dictionary) -> float:
	return COLUMN_WIDTHS.get(String(column.get(FORM, "")), 0.0)


static func column_min_width(column: Dictionary) -> float:
	return COLUMN_MIN_WIDTHS.get(String(column.get(FORM, "")), 0.0)
const PAGE_OF := "%d of %d"
const LOWER_WHY := "No lower"
const RAISE_WHY := "Every working hand"

# band / party
const PEOPLE := "People"
const HANDS_FREE := "Hands free"
const FREE_OF := "of %d"
const FOOD := "Food"
const FOOD_PLENTY := "plenty"
const MORALE := "Morale"
const PERCENT := "%d%%"
const RISING := "rising"
const FALLING := "falling"
const OUTPUT := "Output"
const LOW_MORALE := "low morale"
const DESTINATION := "Bound for"
const PHASE := "Doing"
const PROVISIONS := "Provisions"
const CARGO := "Cargo"
const HOST := "With"

# army
const SOLDIERS := "Soldiers"
const UNITS := "Units"
const STRENGTH := "Strength"
const RIVAL_STRENGTH := "our %s %s"
const RIVAL_STRENGTH_GUARD := "Guard"
const RIVAL_STRENGTH_CAMP := "camp"
const UNKNOWN := "unknown"
const STATE := "State"
const WOUNDED := "some wounded"
const HOW_SURE := "How sure"
const SEEN_NOW := "seen this turn"
const SEEN := "seen on turn %d"
const ATTACK := "Attack"
const SEE_BATTLE := "See the battle"
const MOVE := "Move"

# herd
const HERD := "Herd"
## The ecology phase that is said quietly; any other is said in danger ink.
const PHASE_COLLAPSING := "collapsing"
const PHASE_THRIVING := "thriving"
## Said of a predator hunting the herd, by its own name.
const EATING := "%s are eating them"
const PACK_SUFFIX := " Pack"
const LAND_FEEDS := "of %s the land feeds"
const LAND_FEEDS_SHORT := "of %s"
const COULD_GIVE := "Could give"
const GIVES := "Gives"
const FIGHTS_BACK := "Fights back"
const OF_THE_TIME := "of the time"
const COULD_BECOME := "Could become"
const ONCE_TAMED := "once a tamed herd"
## `DetailFormat.pen_feed_value` reads "<percent> — <sources> · <shortfall>"; the panel sets the parts apart.
const PEN_FEED := "Feed"
const FED := "fed"
## The hex, beside the detail card's heading.
const HEX := "(%d, %d)"
## Where a pen's feed came from, and what it lacks to mind it.
const FROM_PASTURE := "all from pasture"
const FROM_STORES := "all from stores"
const FROM_BOTH := "%d%% pasture, %d%% stores"
const NOTHING_TO_EAT := "nothing to eat"
## A hunt by need: the hands out next turn, or that none are yet.
## Said beside a herd's hands when none of them hunt or herd.
const CREW_BUILDING := "building"
## A column's data beside its words: hands where it states no count, what its hands are doing, and what
## its alert is about.
const NO_HANDS := -1
const STATE_NONE := &""
const STATE_BUILDING := &"building"
const ALERT_OTHER := &""
const ALERT_KIT := &"kit"
const NEED_OUT := "out"
const NEED_WAITING := "hunts when needed"
const NEEDS_KEEPERS := "needs %d"
const HUNT := "Hunt"
const HERDERS := "Herders"
## …of a pen going hungry.
const SEND_HERDERS := "Send herders"

## A state line too long for one line.
const WRAPPED_NOTE_LINES := 2

## How sure, written out where there are no pips to draw.
const PIPS_WORDS := "%d of %d"

# ---- things: the hex's pictures ------------------------------------------------
const LAYOUT := "layout"
## What the panel shows and in what state, carried with its facts: see `HeldSlots`.
const HELD_KEY := "held_key"
const LAYOUT_THINGS := "things"
const LAYOUT_JOB := "job"
## Our own band: a person for each kind of work.
const LAYOUT_CREW := "crew"
const GROUPS := "groups"
const STATS := "stats"
## The one word under a group.
const FOOD_WORD := "food"
const FOOD_JOB_WORDS := {"forage": "gathering", "hunt": "hunting"}
const CREW_WORDS := {"craft": "crafting", "build": "building", "roads": "roads", "scout": "scouting",
	"trade": "trading", "idle": "idle"}
## A panel of things whose quiet words read as a list.
const JOINED := "joined"
const OF_FOOD := "of food"
const MORALE_SIDE := "morale"
const MORALE_TREND := "morale, %s"
## Between the last group and food.
## On a model: the screen is the small layout.
const SMALL := "small"
## Our own band's verbs and captions, at the large layout and the small.
const BAND_WORD_SIZE := 22
const BAND_WORD_SIZE_SMALL := 18
const BAND_STAT_GAP := 44.0
## Between food and morale, between food's picture and its words, and the figure's own line.
const BAND_STATS_BETWEEN := 40.0
const BAND_STAT_ART_GAP := 14.0
const BAND_STAT_FIGURE_ROW := 34.0
## A text width under this puts the heading on its own line, the things under it.
const THINGS_WIDE_FROM := 1000.0
## The picture's box: its top and height, wide and narrow. Every picture stands on the box's foot.
const THING_ART_TOP := 162.0
const THING_ART_HEIGHT := 110.0
const THING_ART_TOP_NARROW := 212.0
const THING_ART_HEIGHT_NARROW := 72.0
const THING_ART_MOST := 170.0
## How much of a picture shows before the next of its stack covers the rest.
const THING_STACK_STEP := 0.55
const THING_CAPTION_ROW := 28.0
const THING_WARN_ROW := 24.0
const THING_CAPTION_SIZE := 20
const THING_WARN_SIZE := 18
const THING_CAPTION_GAP := 6
const THING_GAP := 22.0
const THING_MIN_WIDTH := 88.0
## The most a thing's name takes of its line: a longer one takes the short name, and then an ellipsis.
const THING_NAME_MOST := 190.0
## The wide heading's column: the ground's name and the idle hands under it.
const THINGS_HEAD_MIN := 230.0
const THINGS_HEAD_MAX := 360.0
const THINGS_HEAD_GAP := 24.0
const THINGS_NAME_TOP := 190.0
const THINGS_IDLE_TOP := 240.0
const THINGS_IDLE_ROW := 28.0
const THINGS_PAGER_TOP := 232.0
const THINGS_PAGER_TOP_NARROW := 236.0
## What the pager takes off the things' room.
const THINGS_PAGER_WIDTH := 150.0
## A press that brings a thing's action tag up: where it stands over the picture.
const TAG_HEIGHT := 30.0
const TAG_PAD := Vector2(10, 3)
const TAG_LIFT := 2.0
const TAG_COLOUR := Color(0.07, 0.05, 0.03, 0.92)
const GLOW_OFFSETS: Array[Vector2] = [Vector2(-3, 0), Vector2(3, 0), Vector2(0, -3), Vector2(0, 3),
	Vector2(-2, -2), Vector2(2, -2), Vector2(-2, 2), Vector2(2, 2)]
const GLOW_ALPHA := 0.75
const LIT_MODULATE := Color(1.18, 1.14, 1.06)
const FADED_ALPHA := 0.45
const MISSING_ALPHA := 0.25

const ITEMS := "items"
## Why nobody can be sent to a picked herd.
const HERD_NOT_HUNTED := "cannot be hunted"
const HERD_NO_BAND := "no band to send"
const HERD_HERE := "%s here"
const HERD_OF_FEEDS := "%s of the %s this land feeds"
const ACT_BUILDINGS := "buildings"
const IDLE_ONE := "idle hand"
const IDLE_MANY := "idle hands"
## Whose they are, where more than one band is near enough to work the hex.
const IDLE_OF := "%s in %s"
const AT_WORK := "at work"
const BUILDING_WORD := "building"
const BACK := "‹ Back"
const BUILD_ID := "build"
const MATERIAL_WOOD := "wood"
const MATERIAL_STONE := "stone"
const AT_WORK_COUNT := "%d at work"
const NAMES_RANK := -1
const TIP_GATHER := "Gather %s"
const TIP_CUT := "Cut %s"
const TIP_DIG := "Dig %s"
const TIP_HUNT := "Hunt %s"
const TIP_LOOK_AFTER := "Look after the %s"
const TIP_CHANGE := "Change this job"
const TIP_LOOK := "Look at %s"
const TIP_BUILD := "Build %s"
const OR_JOIN := "%s or %s"
## A thing to build, as the `Build` hover names it: by the rung's own name.
const A_THING := "a %s"
const AN_THING := "an %s"
const VOWELS := "aeiou"
## The branches whose first build the land's `Build` row links to.
const STORE_BRANCHES: Array[String] = ["food_stores", "goods_stores"]


## `a storage pit`, `a monument`: one thing to build, by its rung's own name.
static func a_thing(rung_name: String) -> String:
	var word := rung_name.to_lower()
	return (AN_THING if VOWELS.contains(word.left(1)) else A_THING) % word

## From this many buildings of ours the row shows them as one thing.
const BUNDLE_FROM := 3
const BUNDLE_ID := "buildings"
const BUILDINGS_WORD := "buildings"
const BUILDINGS_COUNT := "%d buildings"
