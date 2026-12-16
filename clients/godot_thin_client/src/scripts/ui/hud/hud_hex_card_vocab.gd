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

## A row with no bar.
const NO_BAR := -1.0

const ROW_KIND_BAND := "band"
const ROW_KIND_REMEMBERED := "remembered"
const ROW_KIND_HERD := "herd"
const ROW_KIND_PATCH := "patch"
const ROW_KIND_WORKING := "working"
const ROW_KIND_WORK := "work"

# ---- the hover payload keys `MapView` adds ---------------------------------------------------------
const INFO_WORK_ROWS := "work_rows"
const INFO_HEX_RECT := "hex_screen_rect"
const INFO_AVOID_RECT := "card_avoid_rect"

# ---- words ----------------------------------------------------------------------------------------
const COORDS_FORMAT := "%d, %d"
const TAG_LAST_SEEN := "last seen"
const TAG_WATER := "water"
const TAG_RIVER := "river"
const TAG_TEMPERATURE_FORMAT := "%d°"
const TAG_BAND_FORMAT := "%s · %d hexes"
const TAG_BAND_ONE_HEX_FORMAT := "%s · 1 hex"
const HERD_WILD := "wild"
const HERD_PENNED := "penned"
const HERD_HEADS_FORMAT := "%d"
const HERD_HEADS_OF_FORMAT := "%d / %d"
const PATCH_NAME_FALLBACK := "Forage"
const PERCENT_FORMAT := "%d%%"
const STOCK_OF_FORMAT := "%d of %d"
const RENEWS := "grows back"
const NOT_RENEWS := "does not grow back"
const WORKERS_OF_FORMAT := "%d/%d"
const BUILT_FORMAT := "%d%% built"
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
