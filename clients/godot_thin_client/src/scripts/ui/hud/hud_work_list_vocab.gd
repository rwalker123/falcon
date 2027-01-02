class_name HudWorkListVocab
extends RefCounted

## **The Work page's words and measures.** `WorkListModel` words rows with it; `WorkListView` draws with it.

const Reads := preload("res://src/scripts/ui/hud/WorkListReads.gd")

# ---- names -----------------------------------------------------------------------------------------
const FOOD_NAME := "Food"
const MORALE_NAME := "Morale"
const OUTPUT_NAME := "Output"
const HANDS_NAME := "Hands"
const BUILDING_NAME := "Building"
const KIND_NAMES := {
	"farms": "Farms", "gathering": "Gathering", "pens": "Pens", "herds": "Herds", "hunts": "Hunts",
	"wood": "Wood", "stone": "Stone", "fodder": "Fodder", "roads": "Roads", "food": "Food",
}
## One place of a kind, where it has no name of its own.
const PLACE_NAMES := {
	"farms": "Farm", "gathering": "Patch", "pens": "Pen", "herds": "Herd", "hunts": "Hunt",
	"wood": "Wood", "stone": "Stone", "fodder": "Hay", "roads": "Road",
}

# ---- the quiet lines -------------------------------------------------------------------------------
const PLACES_ONE := "1 place"
const PLACES_MANY := "%s places"
const ROADS_ONE := "1 road"
const ROADS_MANY := "%s roads"
const ROADS_UNSEEN := "out of sight"
const NOT_BUILT_IN := "not built in %s"
## A count of the page's bands, `1 ward`, `3 bands`.
const COUNTED := "%d %s"
const BUILDERS := "%d building"
const ABOUT_TURN_ONE := "about 1 turn"
const ABOUT_TURNS := "about %d turns"
## Where a build with no count stands among builds sorted by the turns they have left.
const TURNS_UNKNOWN_LAST := 1 << 30
const NOT_BUILT := "not built"
const OF_FORMAT := "%s of %s"
const TURNS_OF_FORMAT := "%s turns of %s"
const IN_EATEN := "%s in, %s eaten"
const TURNS_ONE := "1 turn"
const TURNS_MANY := "%s turns"
## A runway with no end.
const FOOD_PLENTY := "plenty"
const STORED := "stored"
const GAIN := "+%s %s"
const BUILDING_PERCENT := "building, %d%%"
const UP_TO_PERCENT := "up to %d%%"
const FALLING := "falling"

# ---- warnings on a row: `count` places, or an amount -----------------------------------------------
const LOST_NOW := "%s being lost"
const LOST_ONE := "%s lost in 1 turn"
const LOST_MANY := "%s lost in %d turns"
const STARVING := "%s starving"
const SHORT_OF := "short of %s"
const SLIPPING := "%s slipping"
const NEEDS := "needs %s %s"
const OVERWORKED := "%s overworked"
const SHORT_ITEMS := "short %s %s"
const SHORT_KIT := "%s short of kit"
const HANDS_SHORT_ONE := "1 hand short"
const HANDS_SHORT_MANY := "%s hands short"
const SHORT_OF_HANDS := "short of hands"
const ROTTING := "food rotting"
const PAYS_NOTHING := "pen feeds no one"
const NOBODY_BUILDING := "nobody building"
const CANT_MAKE := "can't make %s"
const CANT_MAKE_WHY := "can't make %s yet: %s"
const TOO_MANY_ONE := "1 hand too many"
const TOO_MANY := "%s hands too many"
const OTHERS_BUILD := "another band is building"

# ---- the place names of a hover --------------------------------------------------------------------
const HEX_ONE := "1 hex %s"
const HEXES := "%d hexes %s"
const IN_CAMP := "in camp"
const PLACE_AT := "%s, %s"
const HOVER_LINE := "%s: %s"
const HOVER_JOIN := ", "
const OUTPUT_HOVER := "Every hand brings %d%% of full. Low morale does this."

# ---- the big heading --------------------------------------------------------------------------------
const STATUS_HUNGRY := "people hungry"
const STATUS_GONE_NOW := "gone this turn"
const STATUS_GONE_ONE := "gone in 1 turn"
const STATUS_GONE := "gone in %d turns"
const STATUS_LOW := "low"
const STATUS_LOW_RISING := "low, rising"
const STATUS_LOW_FALLING := "low, falling"
const STATUS_LOST_NOW := "lost now"
const STATUS_LOST_ONE := "lost in 1 turn"
const STATUS_LOST := "lost in %d turns"
## Several places about to be lost, not all in the same number of turns.
const STATUS_LOST_SEVERAL := "%d at risk, first %s"
const PLACES_NAME := "Places"
const BUILDS_NAME := "Builds"
const ORDERS_NAME := "Orders"
const STATUS_RUNNING_DOWN := "running down"
const STATUS_BELOW_FULL := "below full"
const STATUS_HANDS_FREE := "many free"
const GROUP_STATUS := "%d of %d %s %s"
## What `4 of 12 wards …` says, by `WorkTrouble.Rule`.
const GROUP_WORDS: Array[String] = ["going hungry", "low", "losing a place", "running down",
	"below full", "short", "short",
	"with nobody building", "with hands free", ""]
const PROMISE_FOOD := "%s of food"
const LAND_TOO_LITTLE := "the land gives too little"
const WARDS := "wards"
const BANDS := "bands"

const FODDER_HOVER := "Feeds pens, not people."
const FACT_OUTPUT := "output"
## `47% morale, Duskmere`.
const NO_FODDER := "no fodder"
const NOBODY_TENDS := "nobody tends it"
const SHORT_OF_GOOD := "short of %s"
const FACT_MORALE_OF := "morale, %s"
const FACT_MORALE := "morale"
const FACT_STORED := "stored"
const FACT_IN := "in"
const FACT_EATEN := "eaten"
const FACT_HANDS := "hands"
const FACT_PLACES := "places"
const FACT_FREE := "free"
const FACT_SHORT := "hands short"
const FACT_OF := "of %s"
const FACT_BUILT := "built"
const FACT_BUILDS := "builds"
const FACT_PLACE := "place"
const FACT_HAND := "hand"
const FACT_BUILD := "build"
const PERCENT := "%d%%"

# ---- the orders' group ------------------------------------------------------------------------------
const GROUP_ORDERS_TITLE := "The leaders' orders"
const GROUP_HANDS_ONE := "1 hand"
const GROUP_HANDS := "%s hands"
const FACES_MOST := 3

# ---- pictures ---------------------------------------------------------------------------------------
## The roads' rungs, worst first: the row shows the best one standing.
const ROUTE_RUNGS: Array[String] = ["path", "trail", "dirt_road", "paved_road"]
## Branches in the order their rows stand.
const BRANCH_ORDER: Array[String] = ["food_stores", "goods_stores", "camp_stores", "belief"]
## By-products lead the small stores, in this order.
const SMALL_FIRST: Array[String] = ["hide", "bone", "fibre"]
const SMALL_LEAST := 1.0
const SMALL_HOVER := "%s %s, %s"

# ---- measures, canvas px -----------------------------------------------------------------------------
const NARROW_WIDTH := 412.0
const FULL_WIDTH := 468.0
const EDGE := 28.0
const ROW_HEIGHT := 64.0
const ROW_ART := Vector2(92, 60)
const ROW_ART_FOOT := 62.0
const ROW_TEXT_X := 116.0
const ROW_NAME_Y := 5.0
const ROW_SUB_Y := 35.0
const ROW_NAME_SIZE := 22
const ROW_SUB_SIZE := 18
const ROW_FIGURE_SIZE := 23
## The right column's share of a row: a note is cut to it.
const ROW_NOTE_SHARE := 0.48
const ROW_COLUMN_GAP := 8.0

## The heading keeps one height, one size and one baseline whatever it says; the status stands beside the name,
## on two lines where it is long. A short window takes the smaller set.
const HEADING_HEIGHT := 160.0
const HEADING_NAME_SIZE := 64
const HEADING_NAME_LEAST := 34
const HEADING_NAME_BASELINE := 68.0
const HEADING_NAME_SHARE := 0.64
const HEADING_STATUS_SIZE := 20
const HEADING_STATUS_LINES := 2
const HEADING_STATUS_GAP := 10.0
const HEADING_BAR := Rect2(0, 90, 0, 24)
const HEADING_FACT_Y := 120.0
## Below this height for the whole page, the heading is the small one.
const HEADING_SHORT_ROOM := 640.0
const HEADING_HEIGHT_SHORT := 124.0
const HEADING_NAME_SIZE_SHORT := 44
const HEADING_NAME_BASELINE_SHORT := 46.0
const HEADING_BAR_SHORT := Rect2(0, 62, 0, 18)
const HEADING_FACT_Y_SHORT := 84.0
const HEADING_CELL_GAP := 4.0
const HEADING_BIG_SIZE := 30
const HEADING_RIGHT_SIZE := 24
const HEADING_SMALL_SIZE := 20
const HEADING_FACT_GAP := 5.0

const HEAD_HEIGHT := 52.0
const HEAD_SIZE := 30
const HEAD_SIDE_SIZE := 18
const FACE_SIDE := 40.0
const FACE_STEP := 30.0
const FACE_GAP := 8.0

const SMALL_HEIGHT := 40.0
const SMALL_SIZE := 18
const SMALL_GAP := 18.0
const SMALL_PAIR_GAP := 4.0

const PAGER_HEIGHT := 44.0
const PAGE_FORMAT := "%d of %d"
