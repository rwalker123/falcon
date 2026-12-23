class_name HudProductionVocab
extends RefCounted

## **THE PRODUCTION OVERLAY'S VOCABULARY** (`.claude/rules/client/production-overlay.md`): the model's
## dictionary keys, the on-screen words and the geometry of the panel group. Strings are the player's
## words; colours come from `HudStyle` at the call site (the palette is swappable, so none is a `const`
## here).

# ---- the model's own keys ---------------------------------------------------------------------------
const KEY := "key"
const AMOUNT := "amount"
const LINE := "line"
const TOOLTIP := "tooltip"
const COLOR := "color"
const GROUP := "group"
const HEAD := "head"
const GOODS := "goods"
const GRADE := "grade"
const COUNT := "count"
const TOTAL := "total"
const PLACES := "places"
const ENTITY := "entity"
const NAME := "name"
const STATE := "state"
const HELD := "held"
const NEEDED := "needed"

## One good: its ledger row key, the bare id, whether it is an equipment item or a material, its name,
## its ledger group, every offer and the suggested one, then what the scope holds and makes of it.
const GOOD_KEY := "key"
const GOOD_ID := "id"
const GOOD_KIND := "kind"
const GOOD_NAME := "name"
const GOOD_GROUP := "group"
const GOOD_OFFERS := "offers"
const GOOD_OFFER := "offer"
const GOOD_HELD := "held"
const GOOD_PER_TURN := "per_turn"
const KIND_ITEM := "item"
const KIND_MATERIAL := "material"
## A material's key prefix — the ledger's own (`HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT`).
const MATERIAL_KEY_PREFIX := "material:"

## The band's published income rows (`PopulationCohortState.materialUpkeepIncome`).
const BAND_INCOME_KEY := "material_upkeep_income"
const INCOME_MATERIAL_KEY := "material_id"
const INCOME_AMOUNT_KEY := "amount"

## What the detail panel is showing.
const DETAIL_NONE := "none"
const DETAIL_GOOD := "good"
const DETAIL_PLACE := "place"

# ---- the words --------------------------------------------------------------------------------------
const TITLE := "Production"
## The ⚒ every launcher wears (the band header, the tribe page) and its hover.
const LAUNCH_GLYPH := "⚒"
const LAUNCH_TOOLTIP := "Production"
const TITLE_GLYPH := "⚒"
const SCOPE_WHOLE := "Whole people"
const SCOPE_TOOLTIP := "Whose production"
const SCOPE_PREV_GLYPH := "◂"
const SCOPE_NEXT_GLYPH := "▸"
const SCOPE_PREV_TOOLTIP := "Previous"
const SCOPE_NEXT_TOOLTIP := "Next"
const BENCHES_ONE := "%d bench"
const BENCHES_MANY := "%d benches"
const CRAFTERS_ONE := "%d crafter"
const CRAFTERS_MANY := "%d crafters"
const CLOSE_GLYPH := "✕"
const CLOSE_TOOLTIP := "Close production"

## `+1.5` a turn on a tile, and the held figure's trimmed format.
const PER_TURN_FORMAT := "+%s"
const PER_TURN_LONG_FORMAT := "+%s a turn"
const AMOUNT_DECIMALS := 1
const HELD_ZERO := "0"

## A recipe line's owned-at-this-tier figure in the Make picker.
const OWNED_FORMAT := "owned %s"
const SECTION_HELD := "Held"
const SECTION_MADE := "Made per turn"
const SECTION_FROM := "Made from"
const SECTION_BENCHES := "Benches"
const SECTION_MAKE := "Make"
const OUTFIT_LABEL := "Outfit"
## How many of an item a kit order makes, in the picker.
const MAKE_COUNT_FORMAT := "make ×%d"
const MAKE_LABEL := "Make"
const SECTION_SUGGESTED := HudCraftingVocab.SUGGESTIONS_HEAD
## Width kept clear along a scrolling panel's right edge for its scroll bar.
const SCROLL_GUTTER := 14
const SECTION_KITS := HudCraftingVocab.KITS_HEAD
const STATE_IDLE := "Idle"
const STATE_IDLE_FOR_GOOD := "Not making this"
const FOLD_SHOW_ENTRY := "Show bands under their tribes"
const FOLD_HIDE_ENTRY := "Fold bands into their tribes"
const FOR_TRIBE_TAG := "For the tribe"
const FOR_TRIBE_TAG_CITY := "For the city"
const OTHERS_LABEL := "others"
const EACH_FORMAT := "%s each"
const MAKING_NOW_FORMAT := "%s"
const MAKING_NOTHING := ""
const BACK_FORMAT := "◂ %s"
const INPUT_HELD_FORMAT := "%s of %s"
const BENCH_ROW_FORMAT := "%s"
const WITHOUT_NOUN := "crafters"

## The state words — the legend rows and a bench row's chip tooltip.
const STATE_WORKING := "Working"
const STATE_SHORT_INPUT := "Short of material or tool"
const STATE_SHORT_HANDS := "Short of hands"

## The channel's own legend line, and the picker mark for a channel that brings panels.
const LEGEND_DESCRIPTION := "Your benches, outlined by what they are doing."
const PANELS_MARK := "▣"
const PANELS_TOOLTIP := "Opens its panels"
## The legend swatch row's shape on the registry row.
const LEGEND_ROW_COLOR := "color"
const LEGEND_ROW_LABEL := "label"
const LEGEND_ROW_VALUE := "value_text"

# ---- geometry ---------------------------------------------------------------------------------------
## The group's nominal widths — fixed however wide the window is, and shrunk only when the room is short.
const RAIL_WIDTH := 330.0
const DETAIL_WIDTH := 460.0
const RAIL_MIN_WIDTH := 220.0
const DETAIL_MIN_WIDTH := 300.0
const STRIP_HEIGHT := 64.0
const STRIP_MIN_WIDTH := 480.0
const STRIP_MAX_WIDTH := 720.0
## Clear space kept round the group inside its room, and between the strip and a panel.
const EDGE_MARGIN := 12.0
const PANEL_GAP := 12.0
## The least live map left between the two panels while the room can afford it.
const MAP_GAP_MIN := 64.0
## A detail panel is no shorter than this, so a one-line good still reads as a card.
const DETAIL_MIN_HEIGHT := 160.0

## The scope dropdown is as wide as its longest name needs, and no wider.
const SCOPE_PICKER_WIDTH := 260.0
## The split bar names its largest places, then folds the rest into one "others" segment.
const SPLIT_TOP_PLACES := 3
## The split bar's shades run from the signal hue toward the ground; each step darkens by this share.
const SPLIT_SHADE_STEP := 0.3
const KEY_SWATCH_SIZE := 8.0
## A tile's art box, and a bench row's mini state bar.
const TILE_ICON_SIZE := 22.0
const MINI_BAR_WIDTH := 56.0
const ROW_HOVER_ALPHA := 0.16
const ROW_CORNER_RADIUS := 4
const HOLLOW_DOT_BORDER := 1
const TILE_COLUMNS := 3
const TILE_MIN_HEIGHT := 62.0
const TILE_SEPARATION := 6
const TILE_NAME_FONT_SIZE := 11
## Lines a tile's name may take before it is cut.
const TILE_NAME_MAX_LINES := 2
const TILE_HELD_FONT_SIZE := 15
const TILE_RATE_FONT_SIZE := 10
const TILE_CORNER_RADIUS := 6
const TILE_BORDER_WIDTH := 1
const TILE_PICKED_BORDER_WIDTH := 2
const TILE_PADDING_H := 4
const TILE_PADDING_V := 6
const GROUP_HEAD_FONT_SIZE := 10
const GROUP_HEAD_TOP_MARGIN := 10
const PANEL_PADDING := 12
const SECTION_SEPARATION := 14
const ROW_SEPARATION := 6
const TITLE_FONT_SIZE := 18
const NAME_FONT_SIZE := 13
const BODY_FONT_SIZE := 12
const SMALL_FONT_SIZE := 11
const CAP_FONT_SIZE := 10
const STRIP_FONT_SIZE := 13
const STRIP_SEPARATION := 10
const STRIP_BUTTON_SIZE := 24.0
const BAR_HEIGHT := 8.0
const SPLIT_BAR_GAP := 2.0
const STATE_DOT_SIZE := 9.0
const INPUT_TILE_WIDTH := 96.0
const PLACE_ROW_PADDING_V := 5
## No order's rank picker open.
const NO_ORDER := -1
const CHIP_FONT_SIZE := 10
## The faint share a rest-state tile border is drawn at.
const TILE_BORDER_ALPHA := 0.55
const TILE_FILL_ALPHA := 0.45
const PICKED_FILL_ALPHA := 0.22

# ---- the map's marks --------------------------------------------------------------------------------
## A camp outline sits just inside the hex edge; the picked-good ring and the open-bench ring sit outside.
const OUTLINE_INSET := 0.84
## Strokes grow with the hex so they hold their weight zoomed in, and never thin below a floor zoomed out.
const OUTLINE_WIDTH := 3.5
const OUTLINE_RADIUS_SHARE := 0.06
const RING_RADIUS_SHARE := 0.05
const OUTLINE_UNDER_EXTRA := 3.0
const OUTLINE_UNDER_ALPHA := 0.8
const OUTLINE_IDLE_ALPHA := 0.6
const OUTLINE_SEGMENT_GAP := 0.02
const RING_PICKED_INSET := 1.08
const RING_OPEN_INSET := 1.2
const RING_WIDTH := 3.0
const RING_PICKED_ALPHA := 0.8
