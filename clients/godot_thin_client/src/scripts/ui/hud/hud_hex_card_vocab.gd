class_name HudHexCardVocab

## Copy and keys for the HEX CARD — the hover card that replaced the plain tooltip
## (`docs/plan_work_trails.md` §3). The rows are produced by `HexCardRows`, drawn by `HexCard`.

# ---- the model `HexCardRows.build` returns -------------------------------------------------------
const MODEL_HEADER := "header"
const MODEL_COORDS := "coords"
const MODEL_TAGS := "tags"
const MODEL_ROWS := "rows"

# ---- one tag --------------------------------------------------------------------------------------
const TAG_TEXT := "text"
const TAG_ICON := "icon"
const TAG_GLYPH := "glyph"
const TAG_COLOR := "color"

# ---- one row. `action` is the empty slot #1031 fills; `sub_full` keeps the second line whole when the
# card elides it. -----------------------------------------------------------------------------------
const ROW_ICON := "icon"
const ROW_GLYPH := "glyph"
const ROW_NAME := "name"
const ROW_STATE := "state"
const ROW_STATE_COLOR := "state_color"
const ROW_FIGURE := "figure"
const ROW_BAR := "bar"
const ROW_BAR_COLOR := "bar_color"
const ROW_SUB := "sub"
const ROW_SUB_FULL := "sub_full"
const ROW_SUB_COLOR := "sub_color"
const ROW_ACTION := "action"
const ROW_KIND := "kind"
## A small icon drawn right after the name (the rung art of an enclosed herd or a cultivated patch).
const ROW_NAME_ICON := "name_icon"
## What hovering the row says, for #1031 (the card itself takes no pointer, so nothing draws it yet).
const ROW_TIP := "tip"

## A row with no bar.
const NO_BAR := -1.0

const ROW_KIND_BAND := "band"
const ROW_KIND_REMEMBERED := "remembered"
const ROW_KIND_HERD := "herd"
const ROW_KIND_PATCH := "patch"
const ROW_KIND_WORKING := "working"
const ROW_KIND_WORK := "work"
const ROW_KIND_TRADE := "trade"
const ROW_KIND_GROUND := "ground"
const ROW_KIND_STORE := "store"
const ROW_KIND_SACRED := "sacred"
const ROW_KIND_WONDER := "wonder"

# ---- the hover payload keys `MapView` adds ---------------------------------------------------------
const INFO_WORK_ROWS := "work_rows"
const INFO_TRADE_ROWS := "trade_rows"
const INFO_GROUND_HERDS := "ground_herds"
## The stores the map draws on this hex (`LivingLandLayer.store_places()`), whether the hex's sacred site is drawn
## (`MapView.sacred_places()`), and the wonder's id (its name rides `site_name`).
const INFO_STORES := "hex_stores"
const INFO_SACRED := "hex_sacred"
const INFO_WONDER_ID := "wonder_id"
const INFO_WONDER_GLYPH := "wonder_glyph"
const INFO_HEX_RECT := "hex_screen_rect"
const INFO_AVOID_RECT := "card_avoid_rect"

# ---- words ----------------------------------------------------------------------------------------
const COORDS_FORMAT := "%d, %d"
const TAG_LAST_SEEN := "last seen"
## Under the name of a herd whose next seasonal ground this is.
const GROUND_SUB := "goes here next"
const TAG_WATER := "water"
const TAG_RIVER := "river"
const TAG_TEMPERATURE_FORMAT := "%d°"
const TAG_HEIGHT_FORMAT := "height %d"
const PATCH_NAME_FALLBACK := "Forage"
## Every figure states its unit. A herd is counted in head; a work row says how many of its crew.
const HERD_HEADS_FORMAT := "%d head"
const HERD_TIP_FORMAT := "%d of the %d the land holds"
const PATCH_TIP_FORMAT := "Grown back to %d%% of what it can hold"
const WORKING_LEFT_FORMAT := "%d %s left"
const WORKING_TIP_FORMAT := "%d of the %d the seam holds"
## A renewing deposit below capacity states what it regrows each turn, in the dim second line.
const REGROWTH_FORMAT := "+%s a turn"
const REGROWTH_DECIMALS := 1
const REGROWTH_MIN := 0.05
const CREW_OF_FORMAT := "%d of %d %s"
const CREW_NOUN_BUILD := "builders"
## A source worked AND under construction names its staffed builders in the same row: "2 builders".
const BUILD_CREW_CLAUSE_FORMAT := "%d %s"
const CREW_NOUN_FALLBACK := "workers"
const BUILT_FORMAT := "%d%% built"
## A repair of a rung that slipped reads its percent with the state, as the tile card does (`HudSelectionVocab.RUNG_*_REPAIR*`).
const NEEDS_REPAIR_FORMAT := "%d%% · needs repair"
const BEING_REPAIRED_FORMAT := "%d%% · being repaired"
## A build on a source's own row names what is being built: "Woodlot 40% built".
const BUILT_NAMED_FORMAT := "%s %d%% built"
const NAME_WITH_BAND_FORMAT := "%s · %s"
const JOB_NAME_FORMAT := "%s %s"
const JOB_VERBS := {
	"forage": "Foraging",
	"hunt": "Hunting",
	"extract": "Working",
}
const JOB_VERB_FALLBACK := "Working"
## A build row is named for what is being built: "Building woodlot". Without a resolved name: "Building" + the target.
const BUILD_VERB := "Building"
const SUB_JOIN := " · "
## A store's contents read as the Work tab's store row does (`HudWorkVocab.WORK_ROW_STORED_FORMAT`).
const SACRED_NAME := "Sacred site"
const MONUMENT_NAME := "Monument"
const MONUMENT_RUNG := "belief:monument"
