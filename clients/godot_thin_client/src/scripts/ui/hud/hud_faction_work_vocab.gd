class_name HudFactionWorkVocab
extends RefCounted

## The faction page's Work zone words and sizes (`.claude/rules/client/band-city-panel.md` -> "THE PAGE IS READ-ONLY"):
## the HANDS block, the NEEDS YOU and BUILDING NOW sections, and the By band / By work switch. A leaf: consts only.

# ---- the two views of the WORK list -------------------------------------------------------------------------
const MODE_BY_BAND := &"by_band"

const FOOD_LINE_META := &"faction_food_line"
const LINE_FONT_SIZE := 12

# ---- the collapsible sections -------------------------------------------------------------------------------
const NEEDS_HEAD := "Needs you"
const NEEDS_META := &"faction_needs_section"
const NEEDS_ROW_META := &"faction_needs_row"
const SECTION_OPEN_TIP := "Hide this list"
const SECTION_CLOSED_TIP := "Show this list"
const ROW_SEPARATION := 6
const ROW_FONT_SIZE := 16
const BAND_JUMP_FORMAT := "%s ›"
## The link alone, where the attention label already names the band ("Teasel starving").
const BAND_JUMP_BARE := "›"
const LAND_BAND_LABEL := "The land"
const NEEDS_ROW_TIP_FORMAT := "Open %s's work list"

## Stamped on every work row the faction page draws: `"<band_id>|<source tail>"`, the handle a jump's highlight finds its row by.
const ROW_KEY_META := &"faction_work_row_key"
const ROW_KEY_ANY_BAND := -1

# ---- The hierarchy: a city / tribe box opens to the level below it ---------------------------------

const GROUP_KIND_CITY := "city"
const GROUP_KIND_TRIBE := "tribe"
