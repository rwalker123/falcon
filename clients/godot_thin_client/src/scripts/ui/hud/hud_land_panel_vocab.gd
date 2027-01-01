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
const HERE := "here"
const HAND := "hand"
const HANDS := "hands"
const SIDE_JOIN := ", "
## A rate at one decimal, as the panel states every rate.
const RATE := "%+.1f"
const RATE_FOOD := "%s food"
const RATE_GOOD := "%s %s"
const STORED := "%s of %s %s"
const UNIT_FOOD := "food"
const UNIT_GOODS := "goods"
## The one column of the stores not yet built.
const BUILD := "Build"
const BRANCH_FOOD_STORES := "food_stores"
const BUILD_LINKS := {"food_stores": "a food store", "goods_stores": "a goods store"}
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
const A_PEN := "A pen"
const ONCE_TAMED := "once tamed"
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
