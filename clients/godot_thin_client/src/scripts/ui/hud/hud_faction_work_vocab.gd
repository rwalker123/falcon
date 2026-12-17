class_name HudFactionWorkVocab
extends RefCounted

## The faction page's Work zone words and sizes (`.claude/rules/client/band-city-panel.md` -> "THE PAGE IS READ-ONLY"):
## the HANDS block, the NEEDS YOU and BUILDING NOW sections, and the By band / By work switch. A leaf: consts only.

# ---- the two views of the WORK list -------------------------------------------------------------------------
const MODE_BY_BAND := &"by_band"
const MODE_BY_WORK := &"by_work"
const MODE_BY_BAND_LABEL := "By band"
const MODE_BY_WORK_LABEL := "By work"
const MODE_TOGGLE_META := &"faction_work_mode"
const MODE_TOGGLE_TIP := "Group the work list by band, or by what is worked"
const MODE_TOGGLE_FONT_SIZE := 11
const MODE_TOGGLE_PADDING_V := 2
const MODE_TOGGLE_SEPARATION := 2

# ---- the HANDS block ----------------------------------------------------------------------------------------
const HANDS_HEAD := "Hands"
const HANDS_BAR_META := &"faction_hands_bar"
const HANDS_KEY_ROWS_FORMAT := "%d on work rows"
const HANDS_KEY_BUILDING_FORMAT := "%d building"
const HANDS_KEY_IDLE_FORMAT := "%d idle"
const HANDS_BAR_TIP_FORMAT := "%d working-age people across your bands: %d on work rows, %d building, %d idle."
const HANDS_KEY_META := &"faction_hands_key"
const FOOD_LINE_FORMAT := "Food %s /turn · %s"
const FOOD_LINE_META := &"faction_food_line"
const SOURCES_ONE := "1 source"
const SOURCES_FORMAT := "%d sources"
const LINE_FONT_SIZE := 12
const KEY_SEPARATION := 14
const KEY_SWATCH_SEPARATION := 4
const BLOCK_SEPARATION := 4

# ---- the collapsible sections -------------------------------------------------------------------------------
const NEEDS_HEAD := "Needs you"
const BUILDING_HEAD := "Building now"
const NEEDS_META := &"faction_needs_section"
const BUILDING_META := &"faction_building_section"
const NEEDS_ROW_META := &"faction_needs_row"
const BUILDING_ROW_META := &"faction_building_row"
const SECTION_OPEN_TIP := "Hide this list"
const SECTION_CLOSED_TIP := "Show this list"
const NEEDS_GLYPH_FONT_SIZE := 12
const ROW_SEPARATION := 6
const ROW_FONT_SIZE := 12
const ROW_SUB_FONT_SIZE := 11
const BAND_JUMP_FORMAT := "%s ›"
## The link alone, where the attention label already names the band ("Teasel starving").
const BAND_JUMP_BARE := "›"
const LAND_BAND_LABEL := "The land"
const BUILD_NO_HANDS := "Nobody building"
const BUILD_CREW_FORMAT := "%d building"
## `2 building · ~5 turns`: the sim's own estimate, shown only where the source row carries one.
const BUILD_CREW_TURNS_FORMAT := "%d building · ~%d turns"
const BUILD_CREW_TURNS_ONE_FORMAT := "%d building · ~1 turn"
const BUILD_ICON_BOX := 22.0
const BUILD_ROW_TIP_FORMAT := "%s %s: %d%% done. Open %s's work list."
const NEEDS_ROW_TIP_FORMAT := "Open %s's work list"

## Stamped on every work row the faction page draws: `"<band_id>|<source tail>"`, the handle a jump's highlight finds its row by.
const ROW_KEY_META := &"faction_work_row_key"
const ROW_KEY_ANY_BAND := -1

# ---- the By work sections -----------------------------------------------------------------------------------
const SECTION_READOUT_FORMAT := "%s · %d working"
const BAND_TAG_FORMAT := "%s · "
const BAND_TAG_META := &"faction_row_band_tag"
const BUILD_VERB_FALLBACK := "Building"

# ---- The hierarchy: a city / tribe box opens to the level below it ---------------------------------

## A top-level box that is a government (not a lone band) carries `GROUP_BOX_META` = `"<kind>:<id>"`.
const GROUP_BOX_META := &"faction_group_box"
## Fold keys, one prefix per level so a city, its wards, a tribe and its bands can never share one:
## the group box (`fgc<city>` / `fgt<tribe>`), then the member boxes inside it (`fc<city>:<band>` /
## `ft<tribe>:<band>`). A lone band keeps `f0:<band>` (`HudTribeVocab.FACTION_FOLD_KEY_PREFIX`).
const GROUP_FOLD_PREFIX_CITY := "fgc"
const GROUP_FOLD_PREFIX_TRIBE := "fgt"
const MEMBER_FOLD_PREFIX_CITY := "fc"
const MEMBER_FOLD_PREFIX_TRIBE := "ft"
const GROUP_KIND_CITY := "city"
const GROUP_KIND_TRIBE := "tribe"
const GROUP_FOLD_OPEN_CITY_TIP := "Show this city's wards"
const GROUP_FOLD_CLOSED_CITY_TIP := "Hide this city's wards"
const GROUP_FOLD_OPEN_TRIBE_TIP := "Show this tribe's bands"
const GROUP_FOLD_CLOSED_TRIBE_TIP := "Hide this tribe's bands"
const GROUP_OPEN_CITY_TIP := "Open %s's page"
const GROUP_OPEN_TRIBE_TIP := "Open the %s page"
